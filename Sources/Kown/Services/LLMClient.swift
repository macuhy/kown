import Foundation

/// 多轮历史中的一条消息(用 user/assistant 显式分角色,模型才会按"对话"对待,
/// 而不是把它当作 prompt 里的一段背景文字)。
struct PriorTurn: Sendable, Hashable {
    let userText: String
    let assistantText: String
}

/// 原生文档块（如 PDF）直传载荷，供 Anthropic (`type: "document"`) 与 Gemini (`inline_data`) 原生视觉解析。
struct NativeDocumentPayload: Sendable, Hashable, Codable {
    let fileName: String
    let mimeType: String
    let data: Data

    var base64: String {
        data.base64EncodedString()
    }

    init(fileName: String, mimeType: String = "application/pdf", data: Data) {
        self.fileName = fileName
        self.mimeType = mimeType
        self.data = data
    }
}

struct ChatOptions: Sendable {
    var systemPrompt: String?
    var temperature: Double?
    var topP: Double?
    var maxTokens: Int?
    /// 图片附件（仅部分 provider 支持；其他 provider 会忽略）
    var images: [Attachment.ImagePayload] = []
    /// 滚动摘要 — 把过早的历史压缩成一段,放进 system prompt。
    var contextSummary: String? = nil
    /// 最近若干轮原文(以 user/assistant pair 形式注入 messages 数组),保留细节。
    var priorTurns: [PriorTurn] = []
    /// 暴露给模型的工具集 + 执行入口。`toolContext == nil` 表示本次不带工具。
    /// 客户端通过 `toolContext` 在工具被调用时本地执行并回灌结果。
    var tools: [LLMTool] = []
    var toolContext: ToolContext? = nil
    /// 工具循环最多轮数。默认 6;Direct「深入模式」抬高到更大值,支持长链多步 Agent。
    var maxToolRounds: Int = 6
    /// Agent 指令:非空时拼到 system prompt 最前面(规划→执行→自检→交付)。仅深入模式注入。
    var agentInstruction: String? = nil
    /// 统一思考深度档位（nil 表示继承 `ProviderConfig.thinkingLevel`）。
    var thinkingLevel: ThinkingLevel? = nil
    /// 原生文档块直传（如 PDF），供 Anthropic / Gemini / OpenAI 原生解析。
    var nativeDocuments: [NativeDocumentPayload] = []

    static let `default` = ChatOptions()
}

protocol LLMClient: Sendable {
    /// 流式响应：客户端可能多次发请求(tool-use loop),返回的事件流交错 text 与 toolEvent。
    func stream(prompt: String,
                options: ChatOptions,
                config: ProviderConfig,
                apiKey: String) -> AsyncThrowingStream<LLMStreamChunk, Error>
}

enum LLMError: Error, LocalizedError {
    case badURL(String)
    case httpError(status: Int, body: String)
    case httpErrorWithRetryAfter(status: Int, body: String, retryAfter: TimeInterval?)
    case decoding(String)

    var httpStatusCode: Int? {
        switch self {
        case .httpError(let status, _): return status
        case .httpErrorWithRetryAfter(let status, _, _): return status
        case .badURL, .decoding: return nil
        }
    }

    var httpBody: String? {
        switch self {
        case .httpError(_, let body): return body
        case .httpErrorWithRetryAfter(_, let body, _): return body
        case .badURL, .decoding: return nil
        }
    }

    var retryAfterSeconds: TimeInterval? {
        switch self {
        case .httpErrorWithRetryAfter(_, _, let retryAfter): return retryAfter
        default: return nil
        }
    }

    /// 根据 HTTPURLResponse 构造错误，自动解析 `Retry-After` 响应头（支持秒数或 HTTP-Date）。
    static func fromHTTPResponse(_ response: HTTPURLResponse, body: String, now: Date = Date()) -> LLMError {
        let headerValue = response.value(forHTTPHeaderField: "Retry-After")
        if let retryAfter = parseRetryAfter(headerValue, now: now) {
            return .httpErrorWithRetryAfter(status: response.statusCode, body: body, retryAfter: retryAfter)
        }
        return .httpError(status: response.statusCode, body: body)
    }

    /// 解析 HTTP `Retry-After` 头（支持纯秒数如 `"2"` / `"1.5"`，或 RFC 1123 HTTP-Date）。
    static func parseRetryAfter(_ rawValue: String?, now: Date = Date()) -> TimeInterval? {
        guard let rawValue else { return nil }
        let trimmed = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if let seconds = Double(trimmed), seconds.isFinite {
            return max(0, seconds)
        }
        let formats = [
            "EEE, dd MMM yyyy HH:mm:ss zzz",
            "EEEE, dd-MMM-yy HH:mm:ss zzz",
            "EEE MMM d HH:mm:ss yyyy"
        ]
        for format in formats {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = format
            if let date = formatter.date(from: trimmed) {
                return max(0, date.timeIntervalSince(now))
            }
        }
        return nil
    }

    var errorDescription: String? {
        switch self {
        case .badURL(let u): return "URL 无效: \(u)"
        case .httpError(let s, let b), .httpErrorWithRetryAfter(let s, let b, _):
            // 4000 字符 — Google 完整 error.details 数组 + Anthropic safety reasons 都能装下。
            // UI 端有复制按钮,长一点没关系,保留完整 debug 信息。
            let preview = b.count > 4000 ? String(b.prefix(4000)) + "…" : b
            return "HTTP \(s): \(preview)"
        case .decoding(let m): return "解码失败: \(m)"
        }
    }
}

/// 拼 baseURL 与 path,处理结尾斜杠
func joinURL(_ base: String, _ path: String) -> String {
    let b = base.hasSuffix("/") ? String(base.dropLast()) : base
    let p = path.hasPrefix("/") ? path : "/" + path
    return b + p
}

/// 把 systemPrompt 和 contextSummary 合成最终 system 段。
/// `includeCurrentTime` 为 true 时在最前面注入当前日期/星期/时区
/// — 当前只在 🌐 web search 启用时这么干,因为搜来的结果天然带时效性。
/// 摘要单独成块,带 [对话回顾] 标签,提示模型这是"以前的事"。
func combineSystem(userSystem: String?, summary: String?, includeCurrentTime: Bool = false,
                   agentInstruction: String? = nil) -> String? {
    let sys = (userSystem ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let sum = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    let agent = (agentInstruction ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var parts: [String] = []
    if !agent.isEmpty { parts.append(agent) }
    if includeCurrentTime {
        parts.append(currentTimeContextLine())
        // 联网检索开启时(includeCurrentTime == 本次带工具),要求行内标注引用,
        // 供 UI 把正文里的 [n] 渲染成可点角标(n 对应 web_search 返回结果的顺序)。
        parts.append("当你引用网页搜索结果时,在相关句末用方括号标注来源序号,如 [1]、[2],"
                     + "序号对应 web_search 返回结果的先后顺序;不要编造未检索到的来源序号。")
    }
    if !sys.isEmpty { parts.append(sys) }
    if !sum.isEmpty {
        parts.append("""
        [对话回顾 — 这是当前会话之前的内容,请记住并基于它继续与用户对话]
        \(sum)
        """)
    }
    return parts.isEmpty ? nil : parts.joined(separator: "\n\n")
}

/// 生成"现在是 …"的一行,塞进 system / CLI prompt 头部。
/// 用系统本地时区,中文星期名;附 ISO 形式给模型一个稳定锚点。
func currentTimeContextLine() -> String {
    let now = Date()
    let isoFormatter = ISO8601DateFormatter()
    isoFormatter.formatOptions = [.withInternetDateTime, .withTimeZone]
    isoFormatter.timeZone = TimeZone.current

    let zh = DateFormatter()
    zh.locale = Locale(identifier: "zh_CN")
    zh.timeZone = TimeZone.current
    zh.dateFormat = "yyyy 年 M 月 d 日 EEEE HH:mm"

    let iso = isoFormatter.string(from: now)
    let human = zh.string(from: now)
    let tz = TimeZone.current.identifier
    return "[当前时间] \(human) (\(tz),ISO \(iso))。回答涉及今天 / 现在 / 最近等相对时间时请以此为准。"
}

/// CLI 等没法发 messages[] 的客户端,用这个把多轮 + 摘要 + 当前问题平铺成单段 prompt。
func flattenPromptForCLI(prompt: String, summary: String?, priorTurns: [PriorTurn], includeCurrentTime: Bool = false) -> String {
    let sum = (summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
    var lines: [String] = []
    if includeCurrentTime {
        lines.append(currentTimeContextLine())
        lines.append("")
    }
    if !sum.isEmpty {
        lines.append("<对话回顾>")
        lines.append(sum)
        lines.append("</对话回顾>")
        lines.append("")
    }
    for (i, turn) in priorTurns.enumerated() {
        lines.append("<历史第\(i+1)轮>")
        lines.append("用户: \(turn.userText)")
        if !turn.assistantText.isEmpty {
            lines.append("助手: \(turn.assistantText)")
        }
        lines.append("</历史第\(i+1)轮>")
        lines.append("")
    }
    lines.append("<当前问题>")
    lines.append(prompt)
    lines.append("</当前问题>")
    return lines.joined(separator: "\n")
}
