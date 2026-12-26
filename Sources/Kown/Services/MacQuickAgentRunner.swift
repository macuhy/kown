import Foundation
import Observation

// MARK: - 菜单栏快捷工具装配（纯静态，便于单测）

/// macOS 菜单栏快问（`MacQuickAsk`）工具集装配器与议会深挖交接构造器。
/// 打破菜单栏快问 `tools = []` 只能裸聊的限制，统一复用：
/// - `MultiSearchClient`（经 `ToolCatalog.webSearch`）
/// - `LocalWebFetcher`（经 `ToolCatalog.fetchURL`）
/// - `EventKitService`（日程 / 提醒 / 备忘录）
/// - 已连接的 MCP 工具（经 `MCPSession` / `MCPConnectionPool.shared`）
enum MacQuickAgentToolkit {
    struct CapabilityBadge: Identifiable, Equatable, Sendable {
        let id: String
        let title: String
        let symbol: String
    }

    struct AssemblyResult: Sendable {
        let tools: [LLMTool]
        let toolContext: ToolContext?
        let capabilities: [CapabilityBadge]

        var toolNames: [String] {
            tools.map(\.name)
        }
    }

    /// 按「联网/工具增强模式」开关装配本次快捷提问的工具列表与执行上下文。
    /// - Parameter toolEnhanced: false 时严格返回空工具集（裸聊模式）；true 时装配联网/网页精读/EventKit/MCP。
    /// - Parameter webSearchSession: 已就绪的多引擎搜索快照（nil 时仍保留 `fetch_url` 本地网页精读）。
    /// - Parameter includeEventKit: 是否注入系统提醒/日历/备忘录工具（默认 true）。
    /// - Parameter mcpSession: 已连接的 MCP 会话快照。
    /// - Parameter mcpToolsOverride: 仅供单测注入虚拟 MCP 工具列表；为 nil 时取 `mcpSession?.tools`。
    static func assemble(
        toolEnhanced: Bool,
        webSearchSession: WebSearchSession?,
        includeEventKit: Bool = true,
        mcpSession: MCPSession? = nil,
        mcpToolsOverride: [LLMTool]? = nil
    ) -> AssemblyResult {
        guard toolEnhanced else {
            return AssemblyResult(tools: [], toolContext: nil, capabilities: [])
        }

        let mcpTools = mcpToolsOverride ?? mcpSession?.tools ?? []
        let tools = ToolCatalog.enabledTools(
            webSearch: webSearchSession,
            deviceTools: includeEventKit,
            extraToolNames: [ToolCatalog.fetchURL.name],
            gitHub: false,
            fileSystem: false,
            codeExec: false,
            mcpTools: mcpTools
        )

        var badges: [CapabilityBadge] = []
        if let web = webSearchSession {
            badges.append(CapabilityBadge(
                id: "web_search",
                title: "联网·\(web.config.engine.shortName)",
                symbol: "globe"
            ))
        }
        if tools.contains(where: { $0.name == ToolCatalog.fetchURL.name }) {
            badges.append(CapabilityBadge(
                id: "fetch_url",
                title: "网页精读",
                symbol: "doc.text.magnifyingglass"
            ))
        }
        if includeEventKit {
            badges.append(CapabilityBadge(
                id: "eventkit",
                title: "日程提醒",
                symbol: "calendar.badge.clock"
            ))
        }
        if !mcpTools.isEmpty {
            badges.append(CapabilityBadge(
                id: "mcp",
                title: "MCP(\(mcpTools.count))",
                symbol: "powerplug"
            ))
        }

        let context: ToolContext? = tools.isEmpty
            ? nil
            : ToolContext(
                webSearch: webSearchSession,
                github: nil,
                localFileBookmark: nil,
                mcp: mcpSession,
                codeExec: false
            )

        return AssemblyResult(tools: tools, toolContext: context, capabilities: badges)
    }

    /// 菜单栏浮窗预览用能力胶囊（同步，不触发网络/子进程连接）。
    @MainActor
    static func previewCapabilities(
        toolEnhanced: Bool,
        webSearchSession: WebSearchSession?,
        includeEventKit: Bool = true,
        enabledMCPServerCount: Int
    ) -> [CapabilityBadge] {
        guard toolEnhanced else { return [] }
        var badges: [CapabilityBadge] = []
        if let web = webSearchSession {
            badges.append(CapabilityBadge(
                id: "web_search",
                title: "联网·\(web.config.engine.shortName)",
                symbol: "globe"
            ))
        }
        badges.append(CapabilityBadge(
            id: "fetch_url",
            title: "网页精读",
            symbol: "doc.text.magnifyingglass"
        ))
        if includeEventKit {
            badges.append(CapabilityBadge(
                id: "eventkit",
                title: "日程提醒",
                symbol: "calendar.badge.clock"
            ))
        }
        if enabledMCPServerCount > 0 {
            badges.append(CapabilityBadge(
                id: "mcp",
                title: "MCP·\(enabledMCPServerCount)台",
                symbol: "powerplug"
            ))
        }
        return badges
    }

    /// 解析当前可用的多引擎联网搜索会话。
    /// - Parameter allowWhenGlobalSwitchOff: 用户显式在菜单栏开启增强或点击「联网查证」时，
    ///   即使主聊天全局联网总开关未开，只要搜索引擎配置和 Key 就绪也允许直接检索。
    @MainActor
    static func resolveWebSearchSession(allowWhenGlobalSwitchOff: Bool = true) -> WebSearchSession? {
        if let ready = WebSearchSession.makeIfReady(userToggle: true) {
            return ready
        }
        guard allowWhenGlobalSwitchOff else { return nil }
        let cfg = WebSearchConfigStore.load()
        guard WebSearchKey.isReady(config: cfg) else { return nil }
        let keys = WebSearchKey.loadAllKeys()
        let primaryKey = keys[cfg.engine] ?? keys[.firecrawl] ?? ""
        return WebSearchSession(config: cfg, apiKey: primaryKey, apiKeys: keys)
    }

    /// 生成「转入主窗口议会深挖」的完整提示词。
    /// 若菜单栏已有初步回答，自动携带原问题、初答与检索来源，让多模型议会交叉质疑与深挖。
    static func buildCouncilHandoffPrompt(
        question: String,
        quickAnswer: String = "",
        sources: [SourceRef] = []
    ) -> String {
        let q = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let a = quickAnswer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return a }
        guard !a.isEmpty else { return q }

        let clippedAnswer = a.count > 2400 ? String(a.prefix(2400)) + "…（已截断）" : a
        var lines: [String] = [
            "请围绕以下问题展开多模型议会深度剖析，并对菜单栏快答的初步结论进行交叉验证、纠偏与补充：",
            "",
            "【原始问题】",
            q,
            "",
            "【菜单栏快答初稿】",
            clippedAnswer
        ]
        let validSources = sources.prefix(6)
        if !validSources.isEmpty {
            lines.append("")
            lines.append("【已检索参考来源】")
            for (idx, src) in validSources.enumerated() {
                lines.append("[\(idx + 1)] \(src.title) — \(src.url)")
            }
        }
        lines.append("")
        lines.append("请各位委员分别指出初稿中的盲点、潜在风险与更优方案，并给出可执行建议。")
        return lines.joined(separator: "\n")
    }
}

// MARK: - 待人工审批任务摘要渲染（供菜单栏迷你提醒条使用）

/// 菜单栏顶部「待人工审批」迷你提醒条的紧凑摘要模型。
struct PendingApprovalSummary: Identifiable, Equatable, Sendable {
    var id: UUID { runID }
    let runID: UUID
    let runTitle: String
    let runKind: AgentRun.Kind
    let toolName: String
    let toolDisplayName: String
    let argumentsPreview: String
    let riskLevel: ToolRiskLevel
    let riskReason: String
    let updatedAt: Date

    /// 单行紧凑摘要，用于菜单栏迷你条渲染与日志展示。
    var compactBannerLine: String {
        let base = "[\(riskLevel.displayName)] \(toolDisplayName)"
        if argumentsPreview.isEmpty {
            return base
        }
        return "\(base) · \(argumentsPreview)"
    }
}

/// 从 `AgentRun` / `AgentRunExecutor` 提取待人工审批任务摘要的纯函数构造器。
enum PendingApprovalSummaryBuilder {
    /// 将单条 `AgentRun` 转为待审批摘要；若非待审批态（或已终态）返回 nil。
    static func summarize(run: AgentRun, forceInclude: Bool = false) -> PendingApprovalSummary? {
        guard !run.status.isTerminal else { return nil }
        let isPending = forceInclude
            || run.status == .waitingForApproval
            || run.approvalStatus == .pending
            || run.toolCalls.contains(where: { $0.approvalStatus == .pending || $0.status == .waitingForApproval })
            || run.steps.contains(where: { $0.approvalStatus == .pending || $0.status == .waitingForApproval })
        guard isPending else { return nil }

        let pendingCall = run.toolCalls.last(where: { $0.approvalStatus == .pending || $0.status == .waitingForApproval })
            ?? run.toolCalls.last
        let pendingStep = run.steps.last(where: { $0.approvalStatus == .pending || $0.status == .waitingForApproval })

        let toolName = pendingCall?.name.trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? extractToolName(fromStepTitle: pendingStep?.title) ?? "high_risk_tool"
        let toolDisplayName = pendingCall?.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            .nonEmpty ?? friendlyToolName(toolName)
        let rawArgs = pendingCall?.argumentsSummary ?? ""
        let argumentsPreview = compactSingleLine(rawArgs, maxLength: 80)

        let assessed = ToolRiskClassifier.assess(toolName: toolName, arguments: rawArgs)
        let riskLevel = pendingCall?.metadata["riskLevel"].flatMap(ToolRiskLevel.init(rawValue:))
            ?? pendingStep?.metadata["riskLevel"].flatMap(ToolRiskLevel.init(rawValue:))
            ?? assessed.level
        let riskReason = pendingCall?.metadata["riskReason"]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? pendingStep?.metadata["riskReason"]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? pendingStep?.detail.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            ?? assessed.reason

        let cleanTitle = run.title.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty ?? run.kind.displayName

        return PendingApprovalSummary(
            runID: run.id,
            runTitle: cleanTitle,
            runKind: run.kind,
            toolName: toolName,
            toolDisplayName: toolDisplayName,
            argumentsPreview: argumentsPreview,
            riskLevel: riskLevel,
            riskReason: riskReason,
            updatedAt: run.updatedAt
        )
    }

    /// 从一组 `AgentRun` 及可选实时 `pendingRunIDs` 集合批量构建待审批摘要列表（按更新时间降序）。
    static func summaries(
        from runs: [AgentRun],
        pendingRunIDs: Set<UUID> = []
    ) -> [PendingApprovalSummary] {
        runs.compactMap { run in
            summarize(run: run, forceInclude: pendingRunIDs.contains(run.id))
        }
        .sorted { $0.updatedAt > $1.updatedAt }
    }

    /// 便捷入口：直接读取 `AgentRunExecutor`（默认 `.shared`）当前挂起等待人工审批的任务。
    @MainActor
    static func pendingSummaries(from executor: AgentRunExecutor = .shared) -> [PendingApprovalSummary] {
        summaries(from: executor.store.runs, pendingRunIDs: executor.pendingApprovalRunIDs)
    }

    private static func extractToolName(fromStepTitle title: String?) -> String? {
        guard let title else { return nil }
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        for prefix in ["等待审批：", "等待审批:", "待审批：", "待审批:"] {
            if trimmed.hasPrefix(prefix) {
                let rest = String(trimmed.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rest.isEmpty { return rest }
            }
        }
        return nil
    }

    private static func friendlyToolName(_ toolName: String) -> String {
        switch toolName {
        case "run_code": return "执行代码"
        case "local_write_file": return "写入本地文件"
        case "create_reminder": return "创建提醒"
        case "create_event": return "创建日程"
        case "fetch_url": return "抓取网页"
        case "web_search": return "联网搜索"
        default:
            if toolName.hasPrefix("mcp__") {
                let rest = String(toolName.dropFirst("mcp__".count))
                if let sep = rest.range(of: "__") {
                    return "\(String(rest[sep.upperBound...])) · \(String(rest[..<sep.lowerBound]))"
                }
            }
            return toolName
        }
    }

    private static func compactSingleLine(_ text: String, maxLength: Int) -> String {
        let collapsed = text
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard collapsed.count > maxLength else { return collapsed }
        return String(collapsed.prefix(maxLength)) + "…"
    }
}

// MARK: - 划词 URL 识别器（供「抓取划选链接全文总结」使用）

/// 从划选文本中精准提取公开 `http` / `https` 链接（支持中英文混排、Markdown 链接与裸 `www.` 域名）。
enum SelectionURLDetector {
    /// 提取文本中的所有不重复 `http` / `https` URL（保留出现顺序）。
    static func extractAllURLs(from text: String) -> [URL] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        var results: [URL] = []
        var seen = Set<String>()

        func appendIfValid(_ raw: String) {
            let cleaned = stripTrailingNoise(raw)
            guard !cleaned.isEmpty else { return }
            let normalized: String
            if cleaned.lowercased().hasPrefix("http://") || cleaned.lowercased().hasPrefix("https://") {
                normalized = cleaned
            } else if cleaned.lowercased().hasPrefix("www.") {
                normalized = "https://" + cleaned
            } else {
                return
            }
            guard let url = URL(string: normalized),
                  let scheme = url.scheme?.lowercased(),
                  (scheme == "http" || scheme == "https"),
                  let host = url.host,
                  !host.isEmpty,
                  host.contains(".") || host.lowercased() == "localhost" else {
                return
            }
            if seen.insert(url.absoluteString).inserted {
                results.append(url)
            }
        }

        // 1) Markdown 链接: [标题](https://...)
        if let mdRegex = try? NSRegularExpression(pattern: #"\[[^\]]+\]\((https?://[^\s)]+)\)"#, options: [.caseInsensitive]) {
            let ns = trimmed as NSString
            let matches = mdRegex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            for match in matches where match.numberOfRanges >= 2 {
                appendIfValid(ns.substring(with: match.range(at: 1)))
            }
        }

        // 2) 文本中的显式 http(s):// URL（遇到空白或中文/全角标点终止）
        if let urlRegex = try? NSRegularExpression(
            pattern: #"https?://[^\s<>"'“”‘’\u3000-\u303F\uFF00-\uFFEF\u4E00-\u9FFF]+"#,
            options: [.caseInsensitive]
        ) {
            let ns = trimmed as NSString
            let matches = urlRegex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                appendIfValid(ns.substring(with: match.range))
            }
        }

        // 3) 裸 www.example.com/path 链接（兜底）
        if results.isEmpty,
           let wwwRegex = try? NSRegularExpression(
            pattern: #"(?<![/@\w])www\.[A-Za-z0-9.-]+\.[A-Za-z]{2,}(?:/[^\s<>"'“”‘’\u3000-\u303F\uFF00-\uFFEF\u4E00-\u9FFF]*)?"#,
            options: [.caseInsensitive]
           ) {
            let ns = trimmed as NSString
            let matches = wwwRegex.matches(in: trimmed, range: NSRange(location: 0, length: ns.length))
            for match in matches {
                appendIfValid(ns.substring(with: match.range))
            }
        }

        return results
    }

    /// 提取文本中的首个有效 `http` / `https` URL。
    static func extractFirstURL(from text: String) -> URL? {
        extractAllURLs(from: text).first
    }

    /// 去除 URL 末尾常见的中英文标点，同时保留 Wikipedia 等链接中的成对括号。
    private static func stripTrailingNoise(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let trailingSimple = CharacterSet(charactersIn: ".,;:!?\"'<>[]{}，。；：！？、）】》」』")
        while let last = s.unicodeScalars.last {
            if last == ")" {
                let openCount = s.filter { $0 == "(" }.count
                let closeCount = s.filter { $0 == ")" }.count
                if closeCount > openCount {
                    s.removeLast()
                    continue
                } else {
                    break
                }
            }
            if trailingSimple.contains(last) {
                s.removeLast()
            } else {
                break
            }
        }
        return s
    }
}

// MARK: - 划词待办提醒提取与时间解析（供「提取为系统待办提醒」使用）

/// 从划选文本提取出的系统提醒草稿。
struct ExtractedReminderDraft: Equatable, Sendable {
    let title: String
    let due: Date?
    let notes: String?
    let matchedTimeExpression: String?
}

/// 纯本地 + LLM 结构化融合的待办提醒提取解析器（支持中文/英文相对时间、具体日期与周期表达）。
enum ReminderDraftParser {
    /// 构造给小模型做结构化待办提取的严格 JSON 提示词。
    static func buildExtractionPrompt(for text: String) -> String {
        """
        \(currentTimeContextLine())

        请从下面的划选文本中提取 1 条最核心的待办提醒事项（标题、截止/提醒时间、备注）。
        规则：
        - title 必须简洁、动作导向（不超过 40 字），去掉「提醒我」「明天下午3点」等时间前缀。
        - 若文本包含明确或相对时间（如「明天上午9点」「本周五」「2小时后」「12月30日14:30」），请换算为本地 ISO 8601 时间（格式 YYYY-MM-DDTHH:mm:ss）填入 due；若无任何时间信息，due 填空字符串 ""。
        - notes 仅在原文有额外关键上下文时填写，否则填空字符串 ""。
        - 只输出一个 JSON 对象，不要解释、不要加代码围栏：
        {"title":"提交季度预算报告","due":"2026-12-27T15:00:00","notes":""}

        划选文本：
        \(text)
        """
    }

    /// 解析模型返回的 JSON，并与本地解析结果互补合并（保证即使模型漏掉时间也能兜底识别）。
    static func parseLLMJSON(
        _ rawOutput: String,
        originalText: String,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> ExtractedReminderDraft? {
        let local = parseLocal(originalText, referenceDate: referenceDate, calendar: calendar)
        guard let jsonString = PromptBuilders.extractJSONObject(from: rawOutput),
              let data = jsonString.data(using: .utf8) else {
            return local
        }
        struct DTO: Decodable {
            let title: String?
            let due: String?
            let notes: String?
        }
        guard let dto = try? JSONDecoder().decode(DTO.self, from: data) else {
            return local
        }
        let llmTitle = dto.title?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
        let llmDue = dto.due.flatMap { ToolRouter.parseDate($0) }
        let llmNotes = dto.notes?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty

        let finalTitle = llmTitle ?? local?.title ?? fallbackTitle(from: originalText)
        guard !finalTitle.isEmpty else { return nil }
        let finalDue = llmDue ?? local?.due
        let finalNotes = llmNotes ?? local?.notes
        return ExtractedReminderDraft(
            title: finalTitle,
            due: finalDue,
            notes: finalNotes,
            matchedTimeExpression: local?.matchedTimeExpression
        )
    }

    /// 纯本地规则提取待办事项与提醒时间（零网络、毫秒级、100% 可单测）。
    static func parseLocal(
        _ text: String,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> ExtractedReminderDraft? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let extractedTime = extractDueDate(from: trimmed, referenceDate: referenceDate, calendar: calendar)
        var titleSource = trimmed
        if let matched = extractedTime?.matchedText, let range = titleSource.range(of: matched) {
            titleSource.removeSubrange(range)
        }
        let cleanedTitle = cleanTitle(titleSource, fallbackOriginal: trimmed)
        guard !cleanedTitle.isEmpty else { return nil }

        let normalizedOriginal = trimmed.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        let notes: String? = (normalizedOriginal.count > cleanedTitle.count + 8 || trimmed.contains("\n"))
            ? trimmed
            : nil

        return ExtractedReminderDraft(
            title: cleanedTitle,
            due: extractedTime?.date,
            notes: notes,
            matchedTimeExpression: extractedTime?.matchedText
        )
    }

    // MARK: - 本地时间提取实现

    private struct TimeMatch {
        let date: Date
        let matchedText: String
    }

    private static func extractDueDate(
        from text: String,
        referenceDate: Date,
        calendar: Calendar
    ) -> TimeMatch? {
        // 1) 相对偏移：「半小时后」「30分钟后」「2小时后」「3天后」「in 2 hours」
        if let match = matchRelativeOffset(in: text, referenceDate: referenceDate, calendar: calendar) {
            return match
        }
        // 2) 完整年月日 + 可选时刻：「2026-12-30 14:30」「2026年12月30日下午3点半」
        if let match = matchExplicitFullDate(in: text, calendar: calendar) {
            return match
        }
        // 3) 月日 + 可选时刻：「12月30日 15:00」「12月30号上午9点」
        if let match = matchMonthDay(in: text, referenceDate: referenceDate, calendar: calendar) {
            return match
        }
        // 4) 相对天 + 可选时刻：「今天」「今晚」「明天上午9点半」「明早」「后天14:00」「tomorrow 3pm」
        if let match = matchRelativeDay(in: text, referenceDate: referenceDate, calendar: calendar) {
            return match
        }
        // 5) 星期/周 + 可选时刻：「下周一上午10点」「本周五18:00」「周三下午3点」
        if let match = matchWeekday(in: text, referenceDate: referenceDate, calendar: calendar) {
            return match
        }
        // 6) 纯时刻：「下午3点半」「19:30」「9am」（默认今天；若已过则推到明天）
        if let match = matchStandaloneTimeOfDay(in: text, referenceDate: referenceDate, calendar: calendar) {
            return match
        }
        return nil
    }

    private static func matchRelativeOffset(in text: String, referenceDate: Date, calendar: Calendar) -> TimeMatch? {
        if let range = text.range(of: "半小时后") ?? text.range(of: "半个小时后") {
            let date = calendar.date(byAdding: .minute, value: 30, to: referenceDate) ?? referenceDate
            return TimeMatch(date: date, matchedText: String(text[range]))
        }
        let zhPattern = #"(\d+)\s*(?:个)?\s*(分钟|小时|天)(?:之)?后"#
        if let (full, groups) = firstRegexMatch(zhPattern, in: text),
           let value = Int(groups[1]) {
            let unit = groups[2]
            let component: Calendar.Component = unit == "分钟" ? .minute : (unit == "小时" ? .hour : .day)
            if let date = calendar.date(byAdding: component, value: value, to: referenceDate) {
                return TimeMatch(date: date, matchedText: full)
            }
        }
        let enPattern = #"(?i)\bin\s+(\d+)\s+(minutes?|mins?|hours?|hrs?|days?)\b"#
        if let (full, groups) = firstRegexMatch(enPattern, in: text),
           let value = Int(groups[1]) {
            let unit = groups[2].lowercased()
            let component: Calendar.Component = unit.hasPrefix("min") ? .minute : (unit.hasPrefix("h") ? .hour : .day)
            if let date = calendar.date(byAdding: component, value: value, to: referenceDate) {
                return TimeMatch(date: date, matchedText: full)
            }
        }
        return nil
    }

    private static func matchExplicitFullDate(in text: String, calendar: Calendar) -> TimeMatch? {
        let pattern = #"(\d{4})[-/年](\d{1,2})[-/月](\d{1,2})[日号]?(?:\s*(?:[T\s])?([^\n，。,；;！？!?]{0,16}))?"#
        guard let (full, groups) = firstRegexMatch(pattern, in: text),
              let year = Int(groups[1]),
              let month = Int(groups[2]), (1...12).contains(month),
              let day = Int(groups[3]), (1...31).contains(day) else {
            return nil
        }
        let tail = groups.count > 4 ? groups[4] : ""
        let timeParsed = parseClockComponent(from: tail)
        let matched = matchedPrefix(full: full, basePattern: #"^\d{4}[-/年]\d{1,2}[-/月]\d{1,2}[日号]?"#, tail: tail, timeMatch: timeParsed)
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = timeParsed?.hour ?? 9
        comps.minute = timeParsed?.minute ?? 0
        comps.second = 0
        guard let date = calendar.date(from: comps) else { return nil }
        return TimeMatch(date: date, matchedText: matched)
    }

    private static func matchMonthDay(in text: String, referenceDate: Date, calendar: Calendar) -> TimeMatch? {
        let pattern = #"(\d{1,2})月(\d{1,2})[日号](?:\s*([^\n，。,；;！？!?]{0,16}))?"#
        guard let (full, groups) = firstRegexMatch(pattern, in: text),
              let month = Int(groups[1]), (1...12).contains(month),
              let day = Int(groups[2]), (1...31).contains(day) else {
            return nil
        }
        let tail = groups.count > 3 ? groups[3] : ""
        let timeParsed = parseClockComponent(from: tail)
        let matched = matchedPrefix(full: full, basePattern: #"^\d{1,2}月\d{1,2}[日号]"#, tail: tail, timeMatch: timeParsed)
        let currentYear = calendar.component(.year, from: referenceDate)
        var comps = DateComponents()
        comps.year = currentYear
        comps.month = month
        comps.day = day
        comps.hour = timeParsed?.hour ?? 9
        comps.minute = timeParsed?.minute ?? 0
        comps.second = 0
        guard var date = calendar.date(from: comps) else { return nil }
        if date < referenceDate.addingTimeInterval(-86_400) {
            comps.year = currentYear + 1
            if let nextYearDate = calendar.date(from: comps) {
                date = nextYearDate
            }
        }
        return TimeMatch(date: date, matchedText: matched)
    }

    private static func matchRelativeDay(in text: String, referenceDate: Date, calendar: Calendar) -> TimeMatch? {
        let pattern = #"(?i)(大后天|后天|明早|明晚|明天|明日|今晚|今天|今日|\btomorrow\b|\btoday\b)(?:\s*([^\n，。,；;！？!?]{0,16}))?"#
        guard let (full, groups) = firstRegexMatch(pattern, in: text) else { return nil }
        let token = groups[1].lowercased()
        let tail = groups.count > 2 ? groups[2] : ""
        let timeParsed = parseClockComponent(from: tail)

        let dayOffset: Int
        let defaultHour: Int
        switch token {
        case "今天", "今日", "today":
            dayOffset = 0
            defaultHour = 18
        case "今晚":
            dayOffset = 0
            defaultHour = 20
        case "明早":
            dayOffset = 1
            defaultHour = 9
        case "明晚":
            dayOffset = 1
            defaultHour = 20
        case "明天", "明日", "tomorrow":
            dayOffset = 1
            defaultHour = 9
        case "后天":
            dayOffset = 2
            defaultHour = 9
        case "大后天":
            dayOffset = 3
            defaultHour = 9
        default:
            return nil
        }

        guard let baseDay = calendar.date(byAdding: .day, value: dayOffset, to: referenceDate) else { return nil }
        var comps = calendar.dateComponents([.year, .month, .day], from: baseDay)
        var resolvedHour = timeParsed?.hour ?? defaultHour
        // 处理「今晚8点」或「明晚7点」没有写“晚上”但在关键词里自带“晚”的场景
        if (token == "今晚" || token == "明晚"), let parsed = timeParsed, parsed.period == nil, resolvedHour < 12 {
            resolvedHour += 12
        }
        comps.hour = resolvedHour
        comps.minute = timeParsed?.minute ?? 0
        comps.second = 0

        guard let date = calendar.date(from: comps) else { return nil }
        let matched = matchedPrefix(
            full: full,
            basePattern: #"(?i)^(?:大后天|后天|明早|明晚|明天|明日|今晚|今天|今日|tomorrow|today)"#,
            tail: tail,
            timeMatch: timeParsed
        )
        return TimeMatch(date: date, matchedText: matched)
    }

    private static func matchWeekday(in text: String, referenceDate: Date, calendar: Calendar) -> TimeMatch? {
        let pattern = #"(下周|下星期|本周|这周|这星期|周|星期)([一二三四五六日天])(?:\s*([^\n，。,；;！？!?]{0,16}))?"#
        guard let (full, groups) = firstRegexMatch(pattern, in: text) else { return nil }
        let prefix = groups[1]
        let dayChar = groups[2]
        let tail = groups.count > 3 ? groups[3] : ""
        let timeParsed = parseClockComponent(from: tail)

        // Calendar weekday: Sunday = 1, Monday = 2, ..., Saturday = 7
        let targetWeekday: Int
        switch dayChar {
        case "日", "天": targetWeekday = 1
        case "一": targetWeekday = 2
        case "二": targetWeekday = 3
        case "三": targetWeekday = 4
        case "四": targetWeekday = 5
        case "五": targetWeekday = 6
        case "六": targetWeekday = 7
        default: return nil
        }

        let currentWeekday = calendar.component(.weekday, from: referenceDate)
        // 把周一视作一周起点（1...7）
        let currentMonIndex = (currentWeekday + 5) % 7 // Mon=0 ... Sun=6
        let targetMonIndex = (targetWeekday + 5) % 7
        var deltaDays: Int
        if prefix.hasPrefix("下") {
            deltaDays = (7 - currentMonIndex) + targetMonIndex
        } else if prefix.hasPrefix("本") || prefix.hasPrefix("这") {
            deltaDays = targetMonIndex - currentMonIndex
            if deltaDays < 0 { deltaDays += 7 }
        } else {
            deltaDays = targetMonIndex - currentMonIndex
            if deltaDays <= 0 { deltaDays += 7 }
        }

        guard let targetDay = calendar.date(byAdding: .day, value: deltaDays, to: referenceDate) else { return nil }
        var comps = calendar.dateComponents([.year, .month, .day], from: targetDay)
        comps.hour = timeParsed?.hour ?? 9
        comps.minute = timeParsed?.minute ?? 0
        comps.second = 0
        guard let date = calendar.date(from: comps) else { return nil }

        let matched = matchedPrefix(
            full: full,
            basePattern: #"^(?:下周|下星期|本周|这周|这星期|周|星期)[一二三四五六日天]"#,
            tail: tail,
            timeMatch: timeParsed
        )
        return TimeMatch(date: date, matchedText: matched)
    }

    private static func matchStandaloneTimeOfDay(in text: String, referenceDate: Date, calendar: Calendar) -> TimeMatch? {
        guard let parsed = parseClockComponent(from: text) else { return nil }
        var comps = calendar.dateComponents([.year, .month, .day], from: referenceDate)
        comps.hour = parsed.hour
        comps.minute = parsed.minute
        comps.second = 0
        guard var date = calendar.date(from: comps) else { return nil }
        if date <= referenceDate {
            date = calendar.date(byAdding: .day, value: 1, to: date) ?? date
        }
        return TimeMatch(date: date, matchedText: parsed.matchedText)
    }

    private struct ClockParse {
        let hour: Int
        let minute: Int
        let period: String?
        let matchedText: String
    }

    private static func parseClockComponent(from text: String) -> ClockParse? {
        guard !text.isEmpty else { return nil }

        // 1) 英文 am/pm 优先（避免 3:30pm 被 24 小时制冒号正则截断成 3:30 遗留 pm）
        let enClock = #"(?i)\b(\d{1,2})(?::(\d{2}))?\s*(am|pm)\b"#
        if let (full, groups) = firstRegexMatch(enClock, in: text),
           var hour = Int(groups[1]), (1...12).contains(hour) {
            let minute = Int(groups[2]) ?? 0
            let meridiem = groups[3].lowercased()
            if meridiem == "pm", hour < 12 { hour += 12 }
            if meridiem == "am", hour == 12 { hour = 0 }
            if (0...59).contains(minute) {
                return ClockParse(hour: hour, minute: minute, period: meridiem, matchedText: full)
            }
        }

        // 2) 中文「上午/下午/晚上 + 3点半 / 3点15分 / 15:30」
        let zhClock = #"(凌晨|早上|早晨|上午|中午|下午|傍晚|晚上|晚间)?\s*(\d{1,2})\s*(?:[:：](\d{2})|[点时](半|(\d{1,2})分?)?)"#
        if let (full, groups) = firstRegexMatch(zhClock, in: text),
           let rawHour = Int(groups[2]), (0...23).contains(rawHour) {
            let period = groups[1].nonEmpty
            let hasColonMin = !groups[3].isEmpty
            let hasDian = full.contains("点") || full.contains("时")
            // 防止把纯数字误判为时刻
            if hasColonMin || hasDian {
                var hour = rawHour
                var minute = 0
                if let colonMin = Int(groups[3]) {
                    minute = colonMin
                } else if groups[4] == "半" {
                    minute = 30
                } else if groups.count > 5, let m = Int(groups[5]) {
                    minute = m
                }
                if let period {
                    if (period == "下午" || period == "傍晚" || period == "晚上" || period == "晚间"), hour < 12 {
                        hour += 12
                    } else if period == "中午", hour < 11 {
                        hour += 12
                    } else if period == "凌晨", hour == 12 {
                        hour = 0
                    }
                }
                if (0...23).contains(hour), (0...59).contains(minute) {
                    return ClockParse(hour: hour, minute: minute, period: period, matchedText: full)
                }
            }
        }

        // 3) 仅时段词（如「下午」「晚上」）：仅在紧贴前缀开头时采用，避免误伤普通正文
        let periodOnly = #"^(早上|早晨|上午|中午|下午|傍晚|晚上)"#
        if let (full, groups) = firstRegexMatch(periodOnly, in: text) {
            let p = groups[1]
            let hour: Int
            switch p {
            case "早上", "早晨", "上午": hour = 9
            case "中午": hour = 12
            case "下午": hour = 14
            case "傍晚": hour = 18
            default: hour = 20
            }
            return ClockParse(hour: hour, minute: 0, period: p, matchedText: full)
        }

        return nil
    }

    private static func matchedPrefix(full: String, basePattern: String, tail: String, timeMatch: ClockParse?) -> String {
        guard let (baseOnly, _) = firstRegexMatch(basePattern, in: full) else { return full }
        guard let timeMatch,
              let range = tail.range(of: timeMatch.matchedText),
              tail.distance(from: tail.startIndex, to: range.lowerBound) <= 2 else {
            return baseOnly
        }
        let endIdx = range.upperBound
        let tailPart = String(tail[..<endIdx])
        // 保留 base 与 tailPart 在 full 中的原始连接
        let prefixWithSep = baseOnly + (full.dropFirst(baseOnly.count).prefix(1) == " " && !tailPart.hasPrefix(" ") ? " " : "") + tailPart
        return prefixWithSep
    }

    private static func cleanTitle(_ candidate: String, fallbackOriginal: String) -> String {
        var s = candidate
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，。、：；！？,.:;!?-—•·")))

        let prefixes = [
            "请提醒我", "提醒我", "别忘了", "不要忘记", "记得", "帮我记一下", "帮我记", "安排一下",
            "待办事项", "待办", "TODO", "todo", "To-Do", "Remind me to", "remind me to",
            "Please remind me to", "please remind me to", "Don't forget to", "don't forget to"
        ]
        var changed = true
        while changed {
            changed = false
            for p in prefixes {
                if s.hasPrefix(p) {
                    s = String(s.dropFirst(p.count))
                        .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，。、：；！？,.:;!?-— ")))
                    changed = true
                }
            }
        }

        if s.isEmpty {
            return fallbackTitle(from: fallbackOriginal)
        }
        if s.count > 80 {
            return String(s.prefix(80))
        }
        return s
    }

    private static func fallbackTitle(from original: String) -> String {
        let firstLine = original
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? original.trimmingCharacters(in: .whitespacesAndNewlines)
        return String(firstLine.prefix(80))
    }

    private static func firstRegexMatch(_ pattern: String, in text: String) -> (String, [String])? {
        guard let re = try? NSRegularExpression(pattern: pattern) else { return nil }
        let ns = text as NSString
        guard let m = re.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        let full = ns.substring(with: m.range)
        var groups: [String] = [full]
        for i in 1..<m.numberOfRanges {
            let r = m.range(at: i)
            groups.append(r.location == NSNotFound ? "" : ns.substring(with: r))
        }
        return (full, groups)
    }
}

// MARK: - 划词助手生产力提示词构造器（纯函数，便于单测）

enum MacSelectionProductivityHelpers {
    /// 从划选论断提取简洁的联网检索关键词（去除换行与外层引号，截断至 140 字以内）。
    static func buildFactCheckQuery(from selection: String) -> String {
        let collapsed = selection
            .replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"'“”‘’「」『』")))
        guard collapsed.count > 140 else { return collapsed }
        return String(collapsed.prefix(140))
    }

    /// 基于多引擎检索命中片段构造「联网查证真伪」提示词。
    static func buildFactCheckPrompt(
        claim: String,
        hits: [WebSearchHit],
        usedEngine: WebSearchEngine,
        didFallback: Bool
    ) -> String {
        let engineLabel = didFallback ? "\(usedEngine.shortName)（故障回退）" : usedEngine.shortName
        var lines: [String] = [
            currentTimeContextLine(),
            "",
            "你是一位严谨的事实核查员。请依据下方来自 \(engineLabel) 的实时检索结果，核查划选论断的真实性。",
            "",
            "【待查证论断】",
            claim,
            "",
            "【联网检索资料】"
        ]
        if hits.isEmpty {
            lines.append("（未检索到直接相关网页资料）")
        } else {
            for (idx, hit) in hits.enumerated() {
                let snippet = String(hit.snippet.trimmingCharacters(in: .whitespacesAndNewlines).prefix(320))
                lines.append("[\(idx + 1)] \(hit.title)")
                lines.append("URL: \(hit.url)")
                if !snippet.isEmpty {
                    lines.append("摘要: \(snippet)")
                }
            }
        }
        lines.append("")
        lines.append("""
        请用简体中文按以下结构输出（简洁直观、不要废话）：
        1. **查证结论**：明确给出 `✅ 基本属实` / `⚠️ 存疑或存在出入` / `❌ 与事实不符` / `❓ 证据不足` 之一，并用一句话概括原因。
        2. **核查依据**：列出 2-4 条关键核对点，句末用 `[1]`、`[2]` 标注来源序号。
        3. **偏差/补充说明**：如有时间过时、数据偏差或语境缺失，一并点出。
        """)
        return lines.joined(separator: "\n")
    }

    /// 基于 `LocalWebFetcher` 抓取结果构造「链接全文总结」提示词。
    static func buildWebSummaryPrompt(page: FetchedWebPage) -> String {
        let sourceTag = page.source == "firecrawl" ? "Firecrawl" : "本机精读"
        let truncatedNote = page.truncated ? "（正文较长，已截取前段核心内容）" : ""
        return """
        下面是从网页抓取的正文内容（抓取通道：\(sourceTag)）\(truncatedNote)。
        请用简体中文输出高质量全文总结：
        1. **一句话核心结论**
        2. **3-5 条关键要点**（保留具体数字、时间、结论与方法）
        3. **值得关注的细节或行动建议**（如适用）

        【网页标题】\(page.title)
        【网页链接】\(page.url)

        【网页正文】
        \(page.markdown)
        """
    }
}

// MARK: - 菜单栏智能体快问运行时

/// 菜单栏快问（`QuickAskView`）的智能体化运行时：
/// 支持一键开启「联网/工具增强模式」，在菜单栏浮窗内直接驱动
/// `MultiSearchClient` / `fetch_url` / `EventKit` / 已连接 MCP 工具的多轮工具调用与流式回答。
@MainActor
@Observable
final class MacQuickAgentRunner {
    private static let toolEnhancedKey = "kown.macQuickAsk.toolEnhanced.v1"

    /// 「联网/工具增强模式」持久化开关（默认开启，让菜单栏不再局限于 `tools = []` 裸聊）。
    var toolEnhancedEnabled: Bool {
        didSet { UserDefaults.standard.set(toolEnhancedEnabled, forKey: Self.toolEnhancedKey) }
    }

    private(set) var isRunning = false
    private(set) var isConnectingMCP = false
    private(set) var isThinking = false
    private(set) var lastQuestion = ""
    private(set) var answer = ""
    private(set) var errorText: String?
    private(set) var providerName = ""
    private(set) var toolSteps: [ToolStep] = []
    private(set) var sources: [SourceRef] = []
    private(set) var activeCapabilities: [MacQuickAgentToolkit.CapabilityBadge] = []

    var hasOutput: Bool {
        !answer.isEmpty || errorText != nil || !toolSteps.isEmpty
    }

    @ObservationIgnored private var task: Task<Void, Never>?

    init() {
        let defaults = UserDefaults.standard
        if defaults.object(forKey: Self.toolEnhancedKey) == nil {
            self.toolEnhancedEnabled = true
        } else {
            self.toolEnhancedEnabled = defaults.bool(forKey: Self.toolEnhancedKey)
        }
    }

    /// 同步计算当前浮窗可展示的能力徽章快照（供界面顶部即时显示）。
    func previewCapabilities(viewModel: AppViewModel) -> [MacQuickAgentToolkit.CapabilityBadge] {
        let web = MacQuickAgentToolkit.resolveWebSearchSession(allowWhenGlobalSwitchOff: true)
        return MacQuickAgentToolkit.previewCapabilities(
            toolEnhanced: toolEnhancedEnabled,
            webSearchSession: web,
            includeEventKit: true,
            enabledMCPServerCount: viewModel.mcpStore.enabledServers.count
        )
    }

    /// 在菜单栏浮窗中直接发起快问（支持完整工具循环与流式步骤可视化）。
    func run(question: String, viewModel: AppViewModel) {
        let trimmed = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        task?.cancel()
        guard let cfg = resolveProvider(from: viewModel) else {
            errorText = "没有可用的模型，请先在设置中启用一个非 CLI 模型。"
            return
        }

        let enhancedSnapshot = toolEnhancedEnabled
        let webSession = enhancedSnapshot
            ? MacQuickAgentToolkit.resolveWebSearchSession(allowWhenGlobalSwitchOff: true)
            : nil
        let mcpServers: [MCPServerConfig] = enhancedSnapshot ? viewModel.mcpStore.enabledServers : []
        let apiKey = (try? KeychainStore.load(id: cfg.id)) ?? ""

        lastQuestion = trimmed
        answer = ""
        errorText = nil
        providerName = cfg.displayName
        toolSteps = []
        sources = []
        isThinking = false
        isRunning = true
        isConnectingMCP = !mcpServers.isEmpty
        activeCapabilities = MacQuickAgentToolkit.previewCapabilities(
            toolEnhanced: enhancedSnapshot,
            webSearchSession: webSession,
            includeEventKit: true,
            enabledMCPServerCount: mcpServers.count
        )

        task = Task { @MainActor [weak self] in
            guard let self else { return }
            var mcpSession: MCPSession? = nil
            defer {
                if let mcp = mcpSession {
                    Task { await mcp.closeAll() }
                }
                self.isConnectingMCP = false
                self.isThinking = false
                self.isRunning = false
            }

            if !mcpServers.isEmpty {
                mcpSession = await MCPSession.connect(servers: mcpServers)
                self.isConnectingMCP = false
            }
            guard !Task.isCancelled else { return }

            let assembly = MacQuickAgentToolkit.assemble(
                toolEnhanced: enhancedSnapshot,
                webSearchSession: webSession,
                includeEventKit: true,
                mcpSession: mcpSession
            )
            self.activeCapabilities = assembly.capabilities

            var options = ChatOptions(
                systemPrompt: enhancedSnapshot
                    ? "你是 Kown 菜单栏智能体快问助手。请用简洁清晰的中文回答；涉及实时信息、网页链接、日程提醒或外部 MCP 服务时主动调用工具获取真实数据，引用来源时标注 [1]、[2]。"
                    : "你是 Kown 菜单栏快问助手。请用简洁清晰的中文直接回答用户问题。",
                temperature: 0.4,
                maxTokens: 4096
            )
            options.tools = assembly.tools
            options.toolContext = assembly.toolContext
            options.maxToolRounds = enhancedSnapshot ? 6 : 1

            let client = ProviderRegistry.client(for: cfg.kind)
            var collected = ""
            var sawReasoning = false
            var seenSourceURLs = Set<String>()

            do {
                for try await chunk in client.stream(prompt: trimmed, options: options, config: cfg, apiKey: apiKey) {
                    if Task.isCancelled { break }
                    switch chunk {
                    case .text(let delta):
                        collected += delta
                        self.answer = collected
                        self.isThinking = false
                    case .reasoning:
                        sawReasoning = true
                        self.isThinking = self.answer.isEmpty
                    case .toolStep(let step):
                        if let idx = self.toolSteps.firstIndex(where: { $0.id == step.id }) {
                            self.toolSteps[idx] = step
                        } else {
                            self.toolSteps.append(step)
                        }
                    case .sources(let refs):
                        for ref in refs where seenSourceURLs.insert(ref.url).inserted {
                            self.sources.append(ref)
                        }
                    case .toolEvent, .usage:
                        break
                    }
                }
            } catch {
                if !Task.isCancelled {
                    self.errorText = error.localizedDescription
                }
            }

            if !Task.isCancelled, self.errorText == nil,
               collected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                self.errorText = sawReasoning
                    ? "模型只输出了思考过程，没有生成正文，请重试或换用非思考模型。"
                    : "模型未返回正文内容，请稍后再试。"
            }

            ResponseLogger.writeAsync(ResponseLogger.Entry(
                roundID: UUID().uuidString,
                timestamp: Date(),
                providerName: cfg.displayName,
                providerKind: cfg.kind.rawValue,
                baseURL: cfg.baseURL,
                model: cfg.model,
                prompt: trimmed,
                systemPrompt: options.systemPrompt ?? "",
                response: collected,
                elapsedSeconds: nil,
                error: self.errorText,
                conversationTitle: "菜单栏快问",
                conversationID: "mac-quick-ask"
            ))
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
        isConnectingMCP = false
        isThinking = false
    }

    func clear() {
        cancel()
        lastQuestion = ""
        answer = ""
        errorText = nil
        providerName = ""
        toolSteps = []
        sources = []
    }

    private func resolveProvider(from viewModel: AppViewModel) -> ProviderConfig? {
        if let chair = viewModel.chairProvider, !chair.kind.isCLI { return chair }
        return viewModel.providers.first { $0.enabled && !$0.kind.isCLI }
    }
}

private extension String {
    var nonEmpty: String? {
        isEmpty ? nil : self
    }
}
