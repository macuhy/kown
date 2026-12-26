import Foundation

/// OpenAI Realtime WebSocket 协议纯函数编解码层（可单测，不触碰网络）。
/// 规范对接 `wss://api.openai.com/v1/realtime?model=...`（`OpenAI-Beta: realtime=v1`），
/// 双向音频格式为 24kHz PCM16 mono LE。
enum OpenAIRealtimeProtocol {
    static let officialBase = "wss://api.openai.com/v1/realtime"

    /// 构造 OpenAI Realtime WebSocket 地址。
    /// 支持 `https://` / `wss://` / 裸 host / 已含 `/realtime` 的中转地址。
    static func endpointURL(model: String, customBase: String?) -> URL? {
        var base = (customBase ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if base.isEmpty {
            base = officialBase
        } else {
            if base.hasPrefix("https://") {
                base = "wss://" + base.dropFirst("https://".count)
            } else if base.hasPrefix("http://") {
                base = "ws://" + base.dropFirst("http://".count)
            } else if !base.hasPrefix("ws://") && !base.hasPrefix("wss://") {
                base = "wss://" + base
            }
            while base.hasSuffix("/") { base.removeLast() }
            if !base.contains("/realtime") {
                if base.hasSuffix("/v1") {
                    base += "/realtime"
                } else {
                    base += "/v1/realtime"
                }
            }
        }

        guard var comps = URLComponents(string: base) else { return nil }
        var items = comps.queryItems ?? []
        if !items.contains(where: { $0.name == "model" }) {
            items.append(URLQueryItem(name: "model", value: model))
        }
        comps.queryItems = items
        return comps.url
    }

    /// 构造带鉴权与 Beta 头的 WebSocket 握手请求。
    static func makeWebSocketRequest(apiKey: String, model: String, customBase: String?) -> URLRequest? {
        guard let url = endpointURL(model: model, customBase: customBase) else { return nil }
        var req = URLRequest(url: url)
        req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        req.setValue("realtime=v1", forHTTPHeaderField: "OpenAI-Beta")
        return req
    }

    /// 编码 `session.update` 帧：下发系统指令（含置顶个人记忆）、音色、24kHz PCM16、服务端 VAD 与工具声明。
    static func encodeSessionUpdate(instructions: String?,
                                    voice: String,
                                    tools: [LLMTool]) throws -> String {
        var session: [String: Any] = [
            "modalities": ["audio", "text"],
            "voice": voice,
            "input_audio_format": "pcm16",
            "output_audio_format": "pcm16",
            "input_audio_transcription": [
                "model": "whisper-1"
            ],
            "turn_detection": [
                "type": "server_vad",
                "create_response": true,
                "interrupt_response": true
            ]
        ]
        if let instructions {
            let trimmed = instructions.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                session["instructions"] = trimmed
            }
        }
        if !tools.isEmpty {
            session["tools"] = tools.map(serializeTool)
            session["tool_choice"] = "auto"
        }
        let payload: [String: Any] = [
            "type": "session.update",
            "session": session
        ]
        return try encodeJSONString(payload)
    }

    /// 编码 24kHz PCM16 上行音频块（`input_audio_buffer.append`）。
    static func encodeAudioAppend(_ pcm16: Data) -> String {
        let payload: [String: Any] = [
            "type": "input_audio_buffer.append",
            "audio": pcm16.base64EncodedString()
        ]
        return (try? encodeJSONString(payload)) ?? "{}"
    }

    /// 静音或结束一段上行音频时提交缓冲。
    static func encodeAudioCommit() -> String {
        #"{"type":"input_audio_buffer.commit"}"#
    }

    /// 上行一帧实时共享画面（JPEG data URL 作为 user content `input_image`）。
    static func encodeImageFrame(_ jpegData: Data, mimeType: String = "image/jpeg") throws -> String {
        let dataURL = "data:\(mimeType);base64,\(jpegData.base64EncodedString())"
        let payload: [String: Any] = [
            "type": "conversation.item.create",
            "item": [
                "type": "message",
                "role": "user",
                "content": [
                    [
                        "type": "input_image",
                        "image_url": dataURL
                    ]
                ]
            ]
        ]
        return try encodeJSONString(payload)
    }

    /// 上行文本补充消息。
    static func encodeUserText(_ text: String) throws -> String {
        let payload: [String: Any] = [
            "type": "conversation.item.create",
            "item": [
                "type": "message",
                "role": "user",
                "content": [
                    [
                        "type": "input_text",
                        "text": text
                    ]
                ]
            ]
        ]
        return try encodeJSONString(payload)
    }

    /// 触发模型生成新一轮回复（发送文本或回传工具输出后调用）。
    static func encodeResponseCreate() -> String {
        #"{"type":"response.create"}"#
    }

    /// 将 `ToolResult` 编码为 OpenAI Realtime `function_call_output` 条目。
    static func encodeToolResponse(_ result: ToolResult) throws -> String {
        let payload: [String: Any] = [
            "type": "conversation.item.create",
            "item": [
                "type": "function_call_output",
                "call_id": result.callID,
                "output": result.content
            ]
        ]
        return try encodeJSONString(payload)
    }

    private static let knownIgnorableTypes: Set<String> = [
        "session.created",
        "input_audio_buffer.committed",
        "input_audio_buffer.cleared",
        "input_audio_buffer.speech_stopped",
        "conversation.created",
        "conversation.item.created",
        "conversation.item.truncated",
        "conversation.item.deleted",
        "response.created",
        "response.output_item.added",
        "response.output_item.done",
        "response.content_part.added",
        "response.content_part.done",
        "response.audio.done",
        "response.audio_transcript.done",
        "response.text.delta",
        "response.text.done",
        "response.function_call_arguments.delta",
        "rate_limits.updated"
    ]

    /// 解析一条 OpenAI Realtime 服务端 JSON 帧 → 统一 `RealtimeVoiceEvent` 列表。
    static func decodeServerEvents(_ data: Data) -> (events: [RealtimeVoiceEvent], unrecognizedRaw: String?) {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let type = obj["type"] as? String else {
            return ([], String(data: data, encoding: .utf8) ?? "(无法解码的 OpenAI Realtime 二进制帧 \(data.count)B)")
        }

        switch type {
        case "session.updated":
            return ([.setupComplete], nil)

        case "response.audio.delta":
            if let b64 = obj["delta"] as? String,
               let pcm = Data(base64Encoded: b64), !pcm.isEmpty {
                return ([.audioChunk(pcm)], nil)
            }
            return ([], nil)

        case "response.audio_transcript.delta":
            if let delta = obj["delta"] as? String, !delta.isEmpty {
                return ([.outputTranscript(delta)], nil)
            }
            return ([], nil)

        case "conversation.item.input_audio_transcription.completed":
            if let transcript = obj["transcript"] as? String {
                let trimmed = transcript.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty {
                    return ([.inputTranscript(trimmed)], nil)
                }
            }
            return ([], nil)

        case "input_audio_buffer.speech_started":
            return ([.interrupted], nil)

        case "response.function_call_arguments.done":
            let callID = (obj["call_id"] as? String) ?? "call_\(UUID().uuidString.prefix(8))"
            let name = (obj["name"] as? String) ?? ""
            let args = (obj["arguments"] as? String) ?? "{}"
            guard !name.isEmpty else { return ([], nil) }
            return ([.toolCall([RealtimeToolCallRequest(id: callID, name: name, argumentsJSON: args)])], nil)

        case "response.done":
            return ([.turnComplete], nil)

        case "error":
            if let err = obj["error"] as? [String: Any] {
                let code = err["code"].map { "\($0)" }
                let errType = err["type"] as? String
                let msg = (err["message"] as? String) ?? "OpenAI Realtime 错误"
                let detail = [code, errType, msg].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " ")
                return ([.serverError(detail)], nil)
            } else if let msg = obj["error"] as? String {
                return ([.serverError(msg)], nil)
            }
            return ([.serverError("OpenAI Realtime 未知错误")], nil)

        default:
            if knownIgnorableTypes.contains(type) {
                return ([], nil)
            }
            return ([], String(data: data, encoding: .utf8))
        }
    }

    static func parse(_ message: URLSessionWebSocketTask.Message)
        -> (events: [RealtimeVoiceEvent], unrecognizedRaw: String?) {
        switch message {
        case .string(let s): return decodeServerEvents(Data(s.utf8))
        case .data(let d):   return decodeServerEvents(d)
        @unknown default:    return ([], "(未知 WS 帧类型)")
        }
    }

    private static func serializeTool(_ tool: LLMTool) -> [String: Any] {
        var props: [String: Any] = [:]
        for (name, schema) in tool.parameters.properties {
            props[name] = [
                "type": schema.type,
                "description": schema.description
            ]
        }
        return [
            "type": "function",
            "name": tool.name,
            "description": tool.description,
            "parameters": [
                "type": "object",
                "properties": props,
                "required": tool.parameters.required
            ]
        ]
    }

    private static func encodeJSONString(_ obj: [String: Any]) throws -> String {
        let data = try JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys])
        return String(data: data, encoding: .utf8) ?? "{}"
    }
}

/// OpenAI Realtime 全双工 WebSocket 会话（24kHz PCM16 双向 + 工具调用 + 视觉画面帧）。
@MainActor
final class OpenAIRealtimeSession: RealtimeSessionTransport {
    let engine: RealtimeVoiceEngine = .openai
    var requiredInputSampleRate: Double { 24_000 }
    var outputSampleRate: Double { 24_000 }

    private var ws: URLSessionWebSocketTask?
    private var receiveTask: Task<Void, Never>?
    private var modelForLog = ""
    private(set) var isClosed = false

    var onEvent: ((RealtimeVoiceEvent) -> Void)?

    func connect(apiKey: String,
                 model: String,
                 voiceName: String,
                 systemInstruction: String?,
                 customBaseURL: String?,
                 tools: [LLMTool] = []) {
        closeTransportOnly()
        isClosed = false
        modelForLog = model

        guard let request = OpenAIRealtimeProtocol.makeWebSocketRequest(
            apiKey: apiKey, model: model, customBase: customBaseURL
        ) else {
            onEvent?(.serverError("OpenAI Realtime WS 地址构造失败，请检查自定义中转地址"))
            return
        }

        let task = URLSession.shared.webSocketTask(with: request)
        ws = task
        task.resume()

        do {
            let updateJSON = try OpenAIRealtimeProtocol.encodeSessionUpdate(
                instructions: systemInstruction,
                voice: voiceName,
                tools: tools
            )
            if DebugLogStore.isEnabled,
               let data = updateJSON.data(using: .utf8),
               let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] {
                DebugLogStore.record(
                    model: model,
                    method: "WS",
                    url: request.url?.absoluteString ?? "",
                    body: dict,
                    status: nil,
                    responseRaw: "(已发送 session.update，等待 session.updated)",
                    error: nil,
                    startedAt: Date()
                )
            }
            sendRaw(updateJSON)
        } catch {
            onEvent?(.serverError("OpenAI session.update 编码失败：\(error.localizedDescription)"))
            return
        }

        startReceiveLoop(task)
    }

    func sendAudioChunk(_ pcm16: Data) {
        guard !pcm16.isEmpty else { return }
        sendRaw(OpenAIRealtimeProtocol.encodeAudioAppend(pcm16))
    }

    func sendAudioStreamEnd() {
        sendRaw(OpenAIRealtimeProtocol.encodeAudioCommit())
    }

    func sendText(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let itemJSON = try? OpenAIRealtimeProtocol.encodeUserText(trimmed) else { return }
        sendRaw(itemJSON)
        sendRaw(OpenAIRealtimeProtocol.encodeResponseCreate())
    }

    func sendVideoFrame(_ jpegData: Data, mimeType: String = "image/jpeg") {
        guard !jpegData.isEmpty,
              let frameJSON = try? OpenAIRealtimeProtocol.encodeImageFrame(jpegData, mimeType: mimeType) else { return }
        sendRaw(frameJSON)
    }

    func sendToolResponses(_ results: [ToolResult]) {
        guard !results.isEmpty else { return }
        for result in results {
            if let itemJSON = try? OpenAIRealtimeProtocol.encodeToolResponse(result) {
                sendRaw(itemJSON)
            }
        }
        sendRaw(OpenAIRealtimeProtocol.encodeResponseCreate())
    }

    func close() {
        isClosed = true
        closeTransportOnly()
    }

    private func closeTransportOnly() {
        receiveTask?.cancel()
        receiveTask = nil
        ws?.cancel(with: .goingAway, reason: nil)
        ws = nil
    }

    private func sendRaw(_ json: String) {
        ws?.send(.string(json)) { _ in }
    }

    private func startReceiveLoop(_ task: URLSessionWebSocketTask) {
        let model = modelForLog
        let urlStr = task.originalRequest?.url?.absoluteString ?? ""
        receiveTask = Task.detached { [weak self, task] in
            while !Task.isCancelled {
                do {
                    let message = try await task.receive()
                    let (events, unrecognized) = OpenAIRealtimeProtocol.parse(message)
                    if let unrecognized {
                        DebugLogStore.record(
                            model: model, method: "WS", url: urlStr, body: [:],
                            status: nil, responseRaw: unrecognized,
                            error: "未识别的 OpenAI Realtime 帧(原文见下,已忽略)",
                            startedAt: Date()
                        )
                    }
                    guard !events.isEmpty else { continue }
                    for e in events {
                        if case .serverError(let msg) = e {
                            DebugLogStore.record(
                                model: model, method: "WS", url: urlStr, body: [:],
                                status: nil, responseRaw: msg,
                                error: "OpenAI Realtime 错误帧:\(msg)",
                                startedAt: Date()
                            )
                        }
                    }
                    await MainActor.run { [weak self] in
                        guard let self, !self.isClosed else { return }
                        for e in events { self.onEvent?(e) }
                    }
                } catch {
                    if Task.isCancelled { break }
                    let code = task.closeCode.rawValue
                    let reason = task.closeReason.flatMap { String(data: $0, encoding: .utf8) }
                    DebugLogStore.record(
                        model: model, method: "WS", url: urlStr, body: [:],
                        status: nil, responseRaw: reason ?? "",
                        error: "OpenAI Realtime WS 断开 closeCode=\(code) \(error.localizedDescription)",
                        startedAt: Date()
                    )
                    let fallback = reason ?? (error.localizedDescription.isEmpty ? nil : error.localizedDescription)
                    await MainActor.run { [weak self] in
                        guard let self, !self.isClosed else { return }
                        self.onEvent?(.closed(code: code, reason: fallback))
                    }
                    break
                }
            }
        }
    }
}
