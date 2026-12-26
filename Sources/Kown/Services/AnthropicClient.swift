import Foundation

struct AnthropicClient: ResilientGatewayUnwrappable {
    /// 是否默认经由 `ResilientLLMGateway` 执行首包前退避重试、熔断故障转移与遥测记录。
    let usesResilientGateway: Bool

    init(usesResilientGateway: Bool = true) {
        self.usesResilientGateway = usesResilientGateway
    }

    func unwrappedDirectClient() -> LLMClient {
        AnthropicClient(usesResilientGateway: false)
    }

    /// 默认 output token 预算 — 32k 在多轮工具循环里太奢侈。
    private static let defaultMaxTokens = 8192
    /// 自动档下扩展思考的默认 token 预算。
    private static let defaultThinkingBudget = 2048
    /// 「Claude 扩展思考」开关(设置 ▸ 性能)。与 PerformanceSettingsView 的 @AppStorage 同 key。
    static var claudeThinkingEnabled: Bool {
        UserDefaults.standard.bool(forKey: "kown.claudeThinking.v1")
    }

    /// 按统一思考深度档位解析 Anthropic `thinking.budget_tokens`（带工具轮暂不开 thinking 以避免跨轮 echo 复杂度）。
    static func resolvedThinkingBudget(
        level: ThinkingLevel,
        toolsEmpty: Bool,
        globalDefaultEnabled: Bool = claudeThinkingEnabled
    ) -> Int? {
        guard toolsEmpty else { return nil }
        switch level {
        case .off:    return nil
        case .auto:   return globalDefaultEnabled ? defaultThinkingBudget : nil
        case .low:    return ThinkingLevel.low.anthropicBudgetTokens
        case .medium: return ThinkingLevel.medium.anthropicBudgetTokens
        case .high:   return ThinkingLevel.high.anthropicBudgetTokens
        }
    }

    /// 构造当前轮 user 消息。带原生文档（如 PDF）或图片时使用 content blocks（文档/图片在前、文本在后，Anthropic 推荐顺序）。
    /// `media_type` 需为 image/jpeg|png|gif|webp 或 application/pdf。
    static func makeUserMessage(
        prompt: String,
        images: [Attachment.ImagePayload],
        nativeDocuments: [NativeDocumentPayload] = []
    ) -> [String: Any] {
        guard !images.isEmpty || !nativeDocuments.isEmpty else {
            return ["role": "user", "content": prompt]
        }
        var content: [[String: Any]] = []
        for doc in nativeDocuments {
            var docBlock: [String: Any] = [
                "type": "document",
                "source": [
                    "type": "base64",
                    "media_type": doc.mimeType,
                    "data": doc.base64
                ]
            ]
            if !doc.fileName.isEmpty {
                docBlock["title"] = doc.fileName
            }
            content.append(docBlock)
        }
        for img in images {
            content.append([
                "type": "image",
                "source": [
                    "type": "base64",
                    "media_type": img.mimeType,
                    "data": img.base64
                ]
            ])
        }
        content.append(["type": "text", "text": prompt])
        return ["role": "user", "content": content]
    }

    static func buildRequestBody(
        model: String,
        messages: [[String: Any]],
        systemPrompt: String?,
        tools: [LLMTool] = [],
        maxTokens: Int = defaultMaxTokens,
        thinkingBudgetTokens: Int? = nil
    ) -> [String: Any] {
        var body: [String: Any] = [
            "model": model,
            "max_tokens": maxTokens,
            "stream": true,
            "messages": messages
        ]
        if let sys = systemPrompt, !sys.isEmpty {
            // system 作为 block 数组并打缓存断点 → 命中提示缓存(否则 Anthropic 不缓存)。
            body["system"] = [["type": "text", "text": sys, "cache_control": ["type": "ephemeral"]]]
        }
        if let budget = thinkingBudgetTokens, budget > 0 {
            // 扩展思考:max_tokens 必须 > budget。
            body["thinking"] = ["type": "enabled", "budget_tokens": budget]
            body["max_tokens"] = max(maxTokens, budget + 1024)
        }
        // 不发送 temperature / top_p:新版 Claude(opus 4.6/4.7/4.8 等)已弃用采样参数,带上会被
        // 模型/中转以「`temperature` is deprecated」400 掉(有的中转还把真错误包进 details 里)。
        // Claude 用提示词控制风格即可,不依赖 temperature。
        if !tools.isEmpty {
            body["tools"] = tools.map(serializeTool)
        }
        return body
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
                    var messages: [[String: Any]] = []
                    for turn in options.priorTurns {
                        messages.append(["role": "user", "content": turn.userText])
                        if !turn.assistantText.isEmpty {
                            messages.append(["role": "assistant", "content": turn.assistantText])
                        }
                    }
                    // 在最后一条历史消息上打缓存断点 → 缓存覆盖 system + 全部历史,新问题是未缓存增量。
                    if var last = messages.last, let textContent = last["content"] as? String {
                        last["content"] = [["type": "text", "text": textContent,
                                            "cache_control": ["type": "ephemeral"]]]
                        messages[messages.count - 1] = last
                    }
                    messages.append(Self.makeUserMessage(
                        prompt: prompt,
                        images: options.images,
                        nativeDocuments: options.nativeDocuments
                    ))

                    var cumulativeInput = 0
                    var cumulativeOutput = 0
                    var cumulativeCached = 0
                    let effectiveThinking = options.thinkingLevel ?? config.thinkingLevel
                    let thinkingBudgetTokens = Self.resolvedThinkingBudget(
                        level: effectiveThinking,
                        toolsEmpty: options.tools.isEmpty
                    )

                    // 新版 Claude 模型已弃用 temperature / top_p,带上会报 invalid_request。
                    // 这两个值用 var 持有:一旦某轮因此报错,去掉后重试,并对后续轮次同样省略。
                    var effTemperature = options.temperature
                    var effTopP = options.topP
                    func runStreamOnce(messages: [[String: Any]], tools: [LLMTool],
                                       temperature: Double?, topP: Double?) async throws -> RoundResult {
                        try await Self.streamOnce(
                            url: try Self.makeURL(config: config),
                            apiKey: apiKey,
                            model: config.model,
                            messages: messages,
                            systemPrompt: combineSystem(
                                userSystem: options.systemPrompt,
                                summary: options.contextSummary,
                                includeCurrentTime: options.toolContext != nil,
                                agentInstruction: options.agentInstruction
                            ),
                            tools: tools,
                            temperature: temperature,
                            topP: topP,
                            maxTokens: options.maxTokens ?? Self.defaultMaxTokens,
                            thinkingBudgetTokens: thinkingBudgetTokens,
                            yieldText: { continuation.yield(.text($0)) },
                            yieldReasoning: { continuation.yield(.reasoning($0)) }
                        )
                    }

                    let maxRounds = max(1, options.maxToolRounds)
                    for round in 0..<maxRounds {
                        let isLast = round == maxRounds - 1
                        if isLast, options.toolContext != nil, !options.tools.isEmpty {
                            messages.append([
                                "role": "user",
                                "content": "工具调用次数已达上限,请基于以上工具结果直接给出完整答案,本轮不要再调用工具。"
                            ])
                        }
                        let toolsForThisRound: [LLMTool] = isLast ? [] : options.tools
                        let result: RoundResult
                        do {
                            result = try await runStreamOnce(messages: messages, tools: toolsForThisRound,
                                                             temperature: effTemperature, topP: effTopP)
                        } catch let e as LLMError where Self.isDeprecatedSamplingParam(e)
                                && (effTemperature != nil || effTopP != nil) {
                            // 模型不接受 temperature / top_p —— 去掉后重试一次(错误在出文前发生,无半截内容)。
                            effTemperature = nil
                            effTopP = nil
                            result = try await runStreamOnce(messages: messages, tools: toolsForThisRound,
                                                             temperature: nil, topP: nil)
                        }

                        cumulativeInput += result.inputTokens
                        cumulativeOutput += result.outputTokens
                        cumulativeCached += result.cachedInputTokens

                        if Task.isCancelled { break }

                        if result.toolCalls.isEmpty {
                            break
                        }

                        // assistant 消息: 把 text 块 + tool_use 块完整 echo 回去
                        var assistantBlocks: [[String: Any]] = []
                        if !result.text.isEmpty {
                            assistantBlocks.append(["type": "text", "text": result.text])
                        }
                        for call in result.toolCalls {
                            let argsObj = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8))) ?? [:]
                            assistantBlocks.append([
                                "type": "tool_use",
                                "id": call.id,
                                "name": call.name,
                                "input": argsObj
                            ])
                        }
                        messages.append([
                            "role": "assistant",
                            "content": assistantBlocks
                        ])

                        guard let ctx = options.toolContext else { break }
                        let router = ToolRouter(context: ctx)
                        var toolResultBlocks: [[String: Any]] = []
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
                            var block: [String: Any] = [
                                "type": "tool_result",
                                "tool_use_id": tr.callID,
                                "content": tr.content
                            ]
                            if tr.isError { block["is_error"] = true }
                            toolResultBlocks.append(block)
                        }
                        messages.append([
                            "role": "user",
                            "content": toolResultBlocks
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

    /// 命中「该模型已弃用 / 不支持 temperature 或 top_p」类报错 → 调用方去掉采样参数重试。
    /// 兼容直连 Anthropic 与中转代理(代理常把 400 包成 HTTP 200 + JSON 信封,文案里仍含原始 message)。
    private static func isDeprecatedSamplingParam(_ error: LLMError) -> Bool {
        guard let body = error.httpBody else { return false }
        let b = body.lowercased()
        let mentionsParam = b.contains("temperature") || b.contains("top_p") || b.contains("top-p")
        let mentionsReject = b.contains("deprecated") || b.contains("not supported")
            || b.contains("unsupported") || b.contains("not allowed") || b.contains("does not support")
        return mentionsParam && mentionsReject
    }

    /// 从 SSE error 事件的 JSON 里抽出尽量具体的错误文案。兼容三种形态:
    /// ① 标准 Anthropic:`{error:{type,message}}`;② error 为字符串;
    /// ③ 中转把真错误字符串化塞进 details:`{error:"Claude API error", details:"{...真错误...}"}`。
    /// details 一并带出,既显示真因、也让上层「弃用采样参数自动去参重试」能命中。
    private static func errorBody(from json: [String: Any], fallback: String) -> String {
        var parts: [String] = []
        if let errObj = json["error"] as? [String: Any] {
            let type = errObj["type"] as? String ?? "error"
            let msg = errObj["message"] as? String ?? ""
            parts.append(msg.isEmpty ? type : "\(type): \(msg)")
        } else if let errStr = json["error"] as? String, !errStr.isEmpty {
            parts.append(errStr)
        }
        if let details = json["details"] as? String, !details.isEmpty {
            parts.append(details)
        } else if let detailsObj = json["details"], !(detailsObj is NSNull) {
            parts.append("\(detailsObj)")
        }
        let combined = parts.joined(separator: " | ")
        return combined.isEmpty ? fallback : combined
    }

    private static func makeURL(config: ProviderConfig) throws -> URL {
        let urlString = joinURL(config.baseURL, "/messages")
        guard let url = URL(string: urlString) else {
            throw LLMError.badURL(urlString)
        }
        return url
    }

    private struct RoundResult {
        var text: String = ""
        var toolCalls: [ToolCall] = []
        /// inputTokens 已归一为「含缓存的 prompt 总数」= input_tokens + cache_read + cache_creation;
        /// cachedInputTokens = cache_read(命中缓存读取)。
        var inputTokens: Int = 0
        var outputTokens: Int = 0
        var cachedInputTokens: Int = 0
    }

    private static func streamOnce(
        url: URL,
        apiKey: String,
        model: String,
        messages: [[String: Any]],
        systemPrompt: String?,
        tools: [LLMTool],
        temperature: Double?,
        topP: Double?,
        maxTokens: Int,
        thinkingBudgetTokens: Int? = nil,
        yieldText: (String) -> Void,
        yieldReasoning: (String) -> Void = { _ in }
    ) async throws -> RoundResult {
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue("text/event-stream", forHTTPHeaderField: "Accept")
        req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")

        let body = buildRequestBody(
            model: model,
            messages: messages,
            systemPrompt: systemPrompt,
            tools: tools,
            maxTokens: maxTokens,
            thinkingBudgetTokens: thinkingBudgetTokens
        )
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        // 调试日志(默认关):一个 HTTP 请求一条,含完整请求体 + 原始 SSE 返回。
        let dbg = DebugLogStore.isEnabled
        let dbgStart = Date()
        var dbgRaw = ""
        func dbgRecord(status: Int?, raw: String, error: String?) {
            guard dbg else { return }
            DebugLogStore.record(model: model, method: "POST", url: url.absoluteString,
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
        /// content_block index → in-progress block data
        var blockType: [Int: String] = [:]
        var blockToolID: [Int: String] = [:]
        var blockToolName: [Int: String] = [:]
        var blockToolArgs: [Int: String] = [:]

        let stream = SSELineStream(bytes: bytes)
        for try await event in stream {
            if dbg { dbgRaw += "event: \(event.event ?? "-")\ndata: \(event.data)\n\n" }
            if event.event == "message_stop" { break }
            guard let data = event.data.data(using: .utf8) else { continue }
            guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }

            // 错误识别:Anthropic 标准是 `event: error` + data.error 为 {type,message} 对象。
            // 但部分中转把错误塞进 data 里({"type":"error","error":"..."})且**不带 `event: error` 行**,
            // 且 error 可能是纯字符串。两种都要认,否则错误被静默吞掉 → 整条流空手收尾、不抛异常,
            // 上层只看到「(空响应)」(且「弃用 temperature 自动去参重试」因为没拿到错误也无从触发)。
            if event.event == "error" || (json["type"] as? String) == "error" {
                let body = Self.errorBody(from: json, fallback: event.data)
                // 出错也要留痕:否则一 throw 就跳过了函数末尾的 dbgRecord,出错的请求反而不记日志。
                dbgRecord(status: 200, raw: dbgRaw, error: body)
                throw LLMError.httpError(status: 200, body: body)
            }

            switch event.event {
            case "message_start":
                // message.usage.input_tokens 是 prompt 用量
                if let msg = json["message"] as? [String: Any],
                   let usage = msg["usage"] as? [String: Any] {
                    let input = usage["input_tokens"] as? Int ?? 0
                    let cacheRead = usage["cache_read_input_tokens"] as? Int ?? 0
                    let cacheCreate = usage["cache_creation_input_tokens"] as? Int ?? 0
                    // 归一:input 含缓存读取 + 缓存写入,缓存比 = cacheRead / input。
                    result.inputTokens = input + cacheRead + cacheCreate
                    result.cachedInputTokens = cacheRead
                    if let output = usage["output_tokens"] as? Int { result.outputTokens = output }
                }
            case "message_delta":
                // 末段 usage.output_tokens 是累计 completion tokens(覆盖 message_start 的初值)
                if let usage = json["usage"] as? [String: Any],
                   let output = usage["output_tokens"] as? Int {
                    result.outputTokens = output
                }
            case "content_block_start":
                let index = (json["index"] as? Int) ?? 0
                if let block = json["content_block"] as? [String: Any],
                   let type = block["type"] as? String {
                    blockType[index] = type
                    if type == "tool_use" {
                        if let id = block["id"] as? String { blockToolID[index] = id }
                        if let name = block["name"] as? String { blockToolName[index] = name }
                        blockToolArgs[index] = ""
                    }
                }
            case "content_block_delta":
                let index = (json["index"] as? Int) ?? 0
                guard let delta = json["delta"] as? [String: Any],
                      let type = delta["type"] as? String else { continue }
                if type == "text_delta", let text = delta["text"] as? String, !text.isEmpty {
                    result.text += text
                    yieldText(text)
                } else if type == "thinking_delta", let thinking = delta["thinking"] as? String, !thinking.isEmpty {
                    // extended thinking 的思考增量(需在请求侧显式开启 thinking 才会收到)。
                    yieldReasoning(thinking)
                } else if type == "input_json_delta", let partial = delta["partial_json"] as? String {
                    blockToolArgs[index, default: ""] += partial
                }
            case "content_block_stop":
                let index = (json["index"] as? Int) ?? 0
                if blockType[index] == "tool_use",
                   let id = blockToolID[index],
                   let name = blockToolName[index] {
                    let args = blockToolArgs[index] ?? ""
                    result.toolCalls.append(ToolCall(
                        id: id, name: name,
                        argumentsJSON: args.isEmpty ? "{}" : args
                    ))
                }
            default:
                break
            }
        }

        dbgRecord(status: 200, raw: dbgRaw, error: nil)
        return result
    }

    private static func serializeTool(_ tool: LLMTool) -> [String: Any] {
        var properties: [String: Any] = [:]
        for (name, schema) in tool.parameters.properties {
            properties[name] = [
                "type": schema.type,
                "description": schema.description
            ]
        }
        return [
            "name": tool.name,
            "description": tool.description,
            "input_schema": [
                "type": "object",
                "properties": properties,
                "required": tool.parameters.required
            ]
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
