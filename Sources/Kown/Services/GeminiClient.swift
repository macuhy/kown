import Foundation

struct GeminiClient: ResilientGatewayUnwrappable {
    /// 是否默认经由 `ResilientLLMGateway` 执行首包前退避重试、熔断故障转移与遥测记录。
    let usesResilientGateway: Bool

    init(usesResilientGateway: Bool = true) {
        self.usesResilientGateway = usesResilientGateway
    }

    func unwrappedDirectClient() -> LLMClient {
        GeminiClient(usesResilientGateway: false)
    }

    /// 构造当前轮 user content。带原生文档（如 PDF）或图片时 parts 里加 `inline_data`(base64)，文本 part 在后。
    static func makeUserContent(
        prompt: String,
        images: [Attachment.ImagePayload],
        nativeDocuments: [NativeDocumentPayload] = []
    ) -> [String: Any] {
        var parts: [[String: Any]] = []
        for doc in nativeDocuments {
            parts.append([
                "inline_data": [
                    "mime_type": doc.mimeType,
                    "data": doc.base64
                ]
            ])
        }
        for img in images {
            parts.append([
                "inline_data": [
                    "mime_type": img.mimeType,
                    "data": img.base64
                ]
            ])
        }
        parts.append(["text": prompt])
        return ["role": "user", "parts": parts]
    }

    /// 构造 `generationConfig.thinkingConfig`（补齐 `includeThoughts` 与 `thinkingBudget`）。
    static func thinkingConfig(for level: ThinkingLevel, model: String) -> [String: Any]? {
        switch level {
        case .off:
            return ["includeThoughts": false, "thinkingBudget": 0]
        case .low, .medium, .high:
            var cfg: [String: Any] = ["includeThoughts": true]
            if let budget = level.geminiThinkingBudget {
                cfg["thinkingBudget"] = budget
            }
            return cfg
        case .auto:
            let lower = model.lowercased()
            let supportsThinking = lower.contains("gemini-2.5")
                || lower.contains("gemini-3")
                || lower.contains("thinking")
            return supportsThinking ? ["includeThoughts": true] : nil
        }
    }

    static func buildRequestBody(
        model: String,
        contents: [[String: Any]],
        systemPrompt: String?,
        tools: [LLMTool] = [],
        temperature: Double? = nil,
        topP: Double? = nil,
        maxTokens: Int? = nil,
        thinkingLevel: ThinkingLevel = .auto
    ) -> [String: Any] {
        var body: [String: Any] = ["contents": contents]
        if let sys = systemPrompt, !sys.isEmpty {
            body["systemInstruction"] = ["parts": [["text": sys]]]
        }
        var gen: [String: Any] = [:]
        if let temperature { gen["temperature"] = temperature }
        if let topP { gen["topP"] = topP }
        if let maxTokens { gen["maxOutputTokens"] = maxTokens }
        if let tc = thinkingConfig(for: thinkingLevel, model: model) {
            gen["thinkingConfig"] = tc
        }
        if !gen.isEmpty { body["generationConfig"] = gen }
        if !tools.isEmpty {
            body["tools"] = [["functionDeclarations": tools.map(serializeTool)]]
        }
        return body
    }

    /// 构造 Gemini SSE 请求：通过 `x-goog-api-key` 请求头安全传递 API Key，避免 Key 暴露在 URL query 与代理日志中。
    static func buildURLRequest(
        baseURL: String,
        model: String,
        apiKey: String,
        body: [String: Any]
    ) throws -> URLRequest {
        let path = "/models/\(model):streamGenerateContent"
        var components = URLComponents(string: joinURL(baseURL, path))
        components?.queryItems = [
            URLQueryItem(name: "alt", value: "sse")
        ]
        guard let url = components?.url else {
            throw LLMError.badURL(joinURL(baseURL, path))
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        return req
    }

    func stream(prompt: String,
                options: ChatOptions,
                config: ProviderConfig,
                apiKey: String) -> AsyncThrowingStream<LLMStreamChunk, Error> {
        if usesResilientGateway {
            return ResilientLLMGateway(base: unwrappedDirectClient())
                .stream(prompt: prompt, options: options, config: config, apiKey: apiKey)
        }
        return directStream(prompt: prompt, options: options, config: config, apiKey: apiKey)
    }

    private func directStream(prompt: String,
                              options: ChatOptions,
                              config: ProviderConfig,
                              apiKey: String) -> AsyncThrowingStream<LLMStreamChunk, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    var contents: [[String: Any]] = []
                    for turn in options.priorTurns {
                        contents.append([
                            "role": "user",
                            "parts": [["text": turn.userText]]
                        ])
                        if !turn.assistantText.isEmpty {
                            contents.append([
                                "role": "model",
                                "parts": [["text": turn.assistantText]]
                            ])
                        }
                    }
                    contents.append(Self.makeUserContent(
                        prompt: prompt,
                        images: options.images,
                        nativeDocuments: options.nativeDocuments
                    ))

                    var cumulativeInput = 0
                    var cumulativeOutput = 0
                    var cumulativeCached = 0
                    let effectiveThinking = options.thinkingLevel ?? config.thinkingLevel

                    let maxRounds = max(1, options.maxToolRounds)
                    for round in 0..<maxRounds {
                        let isLast = round == maxRounds - 1
                        if isLast, options.toolContext != nil, !options.tools.isEmpty {
                            contents.append([
                                "role": "user",
                                "parts": [["text": "工具调用次数已达上限,请基于以上工具结果直接给出完整答案,本轮不要再调用工具。"]]
                            ])
                        }
                        let toolsForThisRound: [LLMTool] = isLast ? [] : options.tools

                        let result = try await Self.streamOnce(
                            baseURL: config.baseURL,
                            model: config.model,
                            apiKey: apiKey,
                            contents: contents,
                            systemPrompt: combineSystem(
                                userSystem: options.systemPrompt,
                                summary: options.contextSummary,
                                includeCurrentTime: options.toolContext != nil,
                                agentInstruction: options.agentInstruction
                            ),
                            tools: toolsForThisRound,
                            temperature: options.temperature,
                            topP: options.topP,
                            maxTokens: options.maxTokens,
                            thinkingLevel: effectiveThinking,
                            yieldText: { continuation.yield(.text($0)) },
                            yieldReasoning: { continuation.yield(.reasoning($0)) }
                        )

                        cumulativeInput += result.inputTokens
                        cumulativeOutput += result.outputTokens
                        cumulativeCached += result.cachedTokens

                        if Task.isCancelled { break }

                        if result.toolCalls.isEmpty {
                            break
                        }

                        // Echo assistant turn(包含 text + functionCall parts)
                        // **关键**:Gemini 2.5+ 思考模型在 functionCall part 上挂 `thoughtSignature`,
                        // 下一轮回传时必须把它原样带上,否则 400 "Function call is missing a thought_signature"。
                        var assistantParts: [[String: Any]] = []
                        if !result.text.isEmpty {
                            var textPart: [String: Any] = ["text": result.text]
                            if let sig = result.standaloneThoughtSignature {
                                textPart["thoughtSignature"] = sig
                            }
                            assistantParts.append(textPart)
                        }
                        for (idx, call) in result.toolCalls.enumerated() {
                            let argsObj = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8))) ?? [:]
                            var part: [String: Any] = [
                                "functionCall": [
                                    "name": call.name,
                                    "args": argsObj
                                ]
                            ]
                            if idx < result.toolCallSignatures.count,
                               let sig = result.toolCallSignatures[idx] {
                                part["thoughtSignature"] = sig
                            }
                            assistantParts.append(part)
                        }
                        contents.append([
                            "role": "model",
                            "parts": assistantParts
                        ])

                        guard let ctx = options.toolContext else { break }
                        let router = ToolRouter(context: ctx)
                        var functionResponseParts: [[String: Any]] = []
                        for call in result.toolCalls {
                            let argsSummary = ToolStep.summarizeArgs(argumentsJSON: call.argumentsJSON)
                            continuation.yield(.toolStep(ToolStep(id: call.id, round: round,
                                toolName: call.name, argsSummary: argsSummary, status: .running)))
                            continuation.yield(.toolEvent(Self.eventLineForCall(call)))
                            let tr = await router.execute(call)
                            continuation.yield(.toolStep(ToolStep(id: call.id, round: round,
                                toolName: call.name, argsSummary: argsSummary,
                                status: tr.isError ? .error : .done, resultSummary: tr.summary)))
                            continuation.yield(.toolEvent(tr.summary))
                            let refs = ToolRouter.sources(from: tr)
                            if !refs.isEmpty { continuation.yield(.sources(refs)) }
                            let contentObj: Any = (try? JSONSerialization.jsonObject(with: Data(tr.content.utf8))) ?? ["raw": tr.content]
                            functionResponseParts.append([
                                "functionResponse": [
                                    "name": tr.name,
                                    "response": ["content": contentObj]
                                ]
                            ])
                        }
                        contents.append([
                            "role": "function",
                            "parts": functionResponseParts
                        ])
                    }

                    if cumulativeInput > 0 || cumulativeOutput > 0 {
                        continuation.yield(.usage(inputTokens: cumulativeInput,
                                                  outputTokens: cumulativeOutput,
                                                  cachedInputTokens: cumulativeCached))
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    // MARK: - Helpers

    private struct RoundResult {
        var text: String = ""
        var toolCalls: [ToolCall] = []
        /// 每个 functionCall 对应的 `thoughtSignature`(如果模型给了的话)。
        /// Gemini 2.5+ 思考模型在 functionCall part 里附 thoughtSignature,
        /// 下一轮 echo assistant turn 时**必须**原样回传,否则 400 "missing thought_signature"。
        /// 跟 `toolCalls` 同序号,nil 表示这一次没拿到 signature。
        var toolCallSignatures: [String?] = []
        /// 模型纯思考部分的 thoughtSignature(text part 上的、无 functionCall)。
        /// 没 tool 但有 thinking 的 round 用得到。echo 时附在 text part 上。
        var standaloneThoughtSignature: String?
        var inputTokens: Int = 0
        var outputTokens: Int = 0
        /// promptTokenCount 本就含缓存;cachedTokens = cachedContentTokenCount。
        var cachedTokens: Int = 0
    }

    private static func streamOnce(
        baseURL: String,
        model: String,
        apiKey: String,
        contents: [[String: Any]],
        systemPrompt: String?,
        tools: [LLMTool],
        temperature: Double?,
        topP: Double?,
        maxTokens: Int?,
        thinkingLevel: ThinkingLevel = .auto,
        yieldText: (String) -> Void,
        yieldReasoning: (String) -> Void = { _ in }
    ) async throws -> RoundResult {
        // 走 SSE 流式 `streamGenerateContent?alt=sse`,字一段段实时显。
        // CRLF 解析问题已经在 SSELineStream 修了(0.6.6),thoughtSignature 也带回去了(0.6.7)。
        let body = buildRequestBody(
            model: model,
            contents: contents,
            systemPrompt: systemPrompt,
            tools: tools,
            temperature: temperature,
            topP: topP,
            maxTokens: maxTokens,
            thinkingLevel: thinkingLevel
        )
        let req = try buildURLRequest(baseURL: baseURL, model: model, apiKey: apiKey, body: body)
        let urlString = req.url?.absoluteString ?? joinURL(baseURL, "/models/\(model):streamGenerateContent")

        // 调试日志(默认关):一个 HTTP 请求一条,含完整请求体 + 原始 SSE 返回。API Key 仅走 x-goog-api-key 头。
        let dbg = DebugLogStore.isEnabled
        let dbgStart = Date()
        var dbgRaw = ""
        func dbgRecord(status: Int?, raw: String, error: String?) {
            guard dbg else { return }
            DebugLogStore.record(model: model, method: "POST", url: urlString,
                                 body: body, status: status, responseRaw: raw,
                                 error: error, startedAt: dbgStart)
        }

        let bytes: URLSession.AsyncBytes
        let response: URLResponse
        do {
            (bytes, response) = try await URLSession.shared.bytes(for: req)
        } catch {
            dbgRecord(status: nil, raw: "", error: "\(error)")
            throw error
        }
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            var errBody = ""
            for try await line in bytes.lines { errBody += line + "\n" }
            dbgRecord(status: http.statusCode, raw: errBody, error: nil)
            throw LLMError.fromHTTPResponse(http, body: errBody)
        }

        var result = RoundResult()
        let stream = SSELineStream(bytes: bytes)
        for try await event in stream {
            if dbg { dbgRaw += "data: \(event.data)\n" }
            guard let data = event.data.data(using: .utf8) else { continue }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            // 每个 chunk 可能都带 usageMetadata,以最后一次为准(累计值)
            if let usage = json["usageMetadata"] as? [String: Any] {
                if let pt = usage["promptTokenCount"] as? Int { result.inputTokens = pt }
                if let ct = usage["candidatesTokenCount"] as? Int { result.outputTokens = ct }
                if let cached = usage["cachedContentTokenCount"] as? Int { result.cachedTokens = cached }
            }
            guard let candidates = json["candidates"] as? [[String: Any]],
                  let first = candidates.first,
                  let content = first["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { continue }

            for part in parts {
                let signature = part["thoughtSignature"] as? String
                let isThought = (part["thought"] as? Bool) ?? false
                if let text = part["text"] as? String, !text.isEmpty {
                    if isThought {
                        // thought summary(需 generationConfig.thinkingConfig.includeThoughts 才会收到):
                        // 走思考流,不计入正文。
                        yieldReasoning(text)
                    } else {
                        result.text += text
                        yieldText(text)
                    }
                }
                if let call = part["functionCall"] as? [String: Any],
                   let name = call["name"] as? String {
                    let args = call["args"] as? [String: Any] ?? [:]
                    let argsData = (try? JSONSerialization.data(withJSONObject: args)) ?? Data("{}".utf8)
                    let argsJSON = String(data: argsData, encoding: .utf8) ?? "{}"
                    result.toolCalls.append(ToolCall(
                        id: "call_\(UUID().uuidString.prefix(8))",
                        name: name,
                        argumentsJSON: argsJSON
                    ))
                    // 跟 toolCalls 数组同步追加(可能是 nil)
                    result.toolCallSignatures.append(signature)
                } else if let signature, result.standaloneThoughtSignature == nil {
                    // 纯思考 part(text 可能为空 + thoughtSignature)。记一份给 text echo 用。
                    result.standaloneThoughtSignature = signature
                }
            }
        }
        dbgRecord(status: 200, raw: dbgRaw, error: nil)
        return result
    }

    private static let unsupportedSchemaKeys: Set<String> = [
        "$schema", "additionalProperties", "$id"
    ]

    /// 递归清理 Gemini FunctionDeclaration 不支持的 JSON Schema 元字段（如 `$schema` / `additionalProperties`），
    /// 同时保留 `properties` 中真实属性名以及完整嵌套对象/数组/枚举定义。
    static func sanitizeSchemaForGemini(_ schema: [String: Any], isRoot: Bool = false) -> [String: Any] {
        var out: [String: Any] = [:]
        for (key, value) in schema {
            if unsupportedSchemaKeys.contains(key) {
                continue
            }
            if key == "properties", let props = value as? [String: Any] {
                var cleanProps: [String: Any] = [:]
                for (propName, propVal) in props {
                    if let propDict = propVal as? [String: Any] {
                        cleanProps[propName] = sanitizeSchemaForGemini(propDict, isRoot: false)
                    } else {
                        cleanProps[propName] = propVal
                    }
                }
                out[key] = cleanProps
            } else if key == "items", let itemDict = value as? [String: Any] {
                out[key] = sanitizeSchemaForGemini(itemDict, isRoot: false)
            } else if (key == "anyOf" || key == "oneOf" || key == "allOf"),
                      let list = value as? [[String: Any]] {
                out[key] = list.map { sanitizeSchemaForGemini($0, isRoot: false) }
            } else {
                out[key] = value
            }
        }
        if isRoot && out["type"] == nil {
            out["type"] = "object"
        }
        return out
    }

    static func serializeTool(_ tool: LLMTool) -> [String: Any] {
        let rawSchema = tool.parameters.effectiveJSONSchemaObject()
        let sanitized = sanitizeSchemaForGemini(rawSchema, isRoot: true)
        return [
            "name": tool.name,
            "description": tool.description,
            "parameters": sanitized
        ]
    }

    private static func eventLineForCall(_ call: ToolCall) -> String {
        let data = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]
        if call.name == ToolCatalog.webSearch.name, let q = data["query"] as? String, !q.isEmpty {
            return "🔍 搜索: \(q)"
        }
        return "🔧 调用工具: \(call.name)"
    }
}
