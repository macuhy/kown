import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

// MARK: - 4K 上下文预算与离线工具输出紧凑格式化（跨平台 / 纯函数可单测）

/// Apple 端侧 FoundationModels 上下文窗口仅约 4096 token。
/// 所有离线工具回传给模型的文本都经过紧凑裁剪，避免单次工具返回吃光上下文。
enum AppleFMToolBudget {
    /// 单次工具调用返回给端侧模型的字符上限。
    static let maxOutputCharsPerTool = 700
    /// 单条日程 / 提醒 / 知识片段 / 记忆的字符上限。
    static let maxItemTextChars = 160
    /// 默认返回条数上限（比云端更克制，给后续推理留足 token）。
    static let maxEvents = 6
    static let maxReminders = 8
    static let maxRAGChunks = 3
    static let maxMemories = 5

    /// 端侧原生支持的离线工具名集合。
    static let supportedOfflineToolNames: Set<String> = [
        ToolCatalog.listEvents.name,
        ToolCatalog.createEvent.name,
        ToolCatalog.listReminders.name,
        ToolCatalog.createReminder.name,
        "search_knowledge",
        "search_memory"
    ]

    /// 将上层请求的工具列表切分为「端侧可离线执行」与「需云端/外部跳过」两部分。
    static func partitionTools(_ requestedTools: [LLMTool]) -> (offlineNames: [String], skippedNames: [String]) {
        var offline: [String] = []
        var skipped: [String] = []
        var seenOffline = Set<String>()
        var seenSkipped = Set<String>()
        for tool in requestedTools {
            if supportedOfflineToolNames.contains(tool.name) {
                if seenOffline.insert(tool.name).inserted {
                    offline.append(tool.name)
                }
            } else if seenSkipped.insert(tool.name).inserted {
                skipped.append(tool.name)
            }
        }
        return (offline, skipped)
    }

    /// 压缩多余空行并按字符上限截断，超限时追加简短省略提示。
    static func compact(_ text: String, maxChars: Int = maxOutputCharsPerTool) -> String {
        guard maxChars > 0 else { return "" }
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard normalized.count > maxChars else { return normalized }
        let suffix = "…(已截断)"
        if maxChars <= suffix.count {
            return String(normalized.prefix(maxChars))
        }
        return String(normalized.prefix(maxChars - suffix.count)) + suffix
    }

    /// 格式化待办提醒列表，紧凑适配 4K 窗口。
    static func formatReminders(
        _ items: [(title: String, due: Date?)],
        maxChars: Int = maxOutputCharsPerTool,
        timeZone: TimeZone = .current
    ) -> String {
        guard !items.isEmpty else { return "暂无未完成的提醒事项。" }
        let df = shortDateFormatter(timeZone: timeZone)
        var lines: [String] = ["未完成提醒(\(items.count)条):"]
        for (idx, item) in items.prefix(maxReminders).enumerated() {
            let title = compact(item.title, maxChars: maxItemTextChars)
            if let due = item.due {
                lines.append("\(idx + 1). \(title) [截止 \(df.string(from: due))]")
            } else {
                lines.append("\(idx + 1). \(title)")
            }
        }
        return compact(lines.joined(separator: "\n"), maxChars: maxChars)
    }

    /// 格式化日历日程列表，紧凑适配 4K 窗口。
    static func formatEvents(
        _ items: [(title: String, start: Date?, end: Date?, location: String?)],
        maxChars: Int = maxOutputCharsPerTool,
        timeZone: TimeZone = .current
    ) -> String {
        guard !items.isEmpty else { return "所选时间范围内暂无日程安排。" }
        let df = shortDateFormatter(timeZone: timeZone)
        var lines: [String] = ["近期日程(\(items.count)条):"]
        for (idx, item) in items.prefix(maxEvents).enumerated() {
            let title = compact(item.title, maxChars: maxItemTextChars)
            var detailParts: [String] = []
            if let start = item.start {
                detailParts.append(df.string(from: start))
            }
            if let loc = item.location?.trimmingCharacters(in: .whitespacesAndNewlines), !loc.isEmpty {
                detailParts.append("@\(compact(loc, maxChars: 40))")
            }
            let suffix = detailParts.isEmpty ? "" : " (\(detailParts.joined(separator: " ")))"
            lines.append("\(idx + 1). \(title)\(suffix)")
        }
        return compact(lines.joined(separator: "\n"), maxChars: maxChars)
    }

    /// 格式化本地知识库 RAG 检索命中，紧凑适配 4K 窗口。
    static func formatKnowledgeHits(
        _ hits: [(docName: String, text: String, page: Int?)],
        maxChars: Int = maxOutputCharsPerTool
    ) -> String {
        guard !hits.isEmpty else { return "本地知识库中未检索到相关内容。" }
        var lines: [String] = ["知识库命中(\(hits.count)条):"]
        let perHitBudget = max(80, (maxChars - 40) / max(1, min(hits.count, maxRAGChunks)))
        for (idx, hit) in hits.prefix(maxRAGChunks).enumerated() {
            let pageTag = hit.page.map { " 第\($0)页" } ?? ""
            let snippet = compact(hit.text, maxChars: min(maxItemTextChars, perHitBudget))
            lines.append("[\(idx + 1)] 《\(compact(hit.docName, maxChars: 36))\(pageTag)》: \(snippet)")
        }
        return compact(lines.joined(separator: "\n"), maxChars: maxChars)
    }

    /// 格式化个人长期记忆检索命中，紧凑适配 4K 窗口。
    static func formatMemories(
        _ items: [MemoryItem],
        maxChars: Int = maxOutputCharsPerTool
    ) -> String {
        guard !items.isEmpty else { return "未找到相关的个人记忆。" }
        var lines: [String] = ["相关记忆(\(items.count)条):"]
        for (idx, item) in items.prefix(maxMemories).enumerated() {
            let pin = item.pinned ? "[置顶] " : ""
            lines.append("\(idx + 1). \(pin)\(compact(item.text, maxChars: maxItemTextChars))")
        }
        return compact(lines.joined(separator: "\n"), maxChars: maxChars)
    }

    private static func shortDateFormatter(timeZone: TimeZone) -> DateFormatter {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.timeZone = timeZone
        df.dateFormat = "M/d HH:mm"
        return df
    }
}

// MARK: - Apple FoundationModels 原生离线工具桥接

#if canImport(FoundationModels)
@available(macOS 26.0, iOS 26.0, *)
struct AppleFMToolEventSink: Sendable {
    private let emitChunk: @Sendable (LLMStreamChunk) -> Void

    init(_ emitChunk: @escaping @Sendable (LLMStreamChunk) -> Void) {
        self.emitChunk = emitChunk
    }

    func emitEvent(_ message: String) {
        emitChunk(.toolEvent(message))
    }

    func emitStep(
        id: String,
        toolName: String,
        argsSummary: String,
        status: ToolStep.Status,
        resultSummary: String? = nil
    ) {
        emitChunk(.toolStep(ToolStep(
            id: id,
            round: 0,
            toolName: toolName,
            argsSummary: argsSummary,
            status: status,
            resultSummary: resultSummary
        )))
    }
}

@available(macOS 26.0, iOS 26.0, *)
enum AppleFMToolSet {
    /// 根据本次发送上下文构建端侧可执行的原生 `FoundationModels.Tool` 列表。
    /// 仅在存在对应数据时挂载知识库 / 记忆检索工具，节约 4K 上下文里的 tool schema 预算。
    static func makeTools(
        for options: ChatOptions,
        hasKnowledge: Bool,
        hasMemories: Bool,
        sink: AppleFMToolEventSink
    ) -> (tools: [any FoundationModels.Tool], skippedNames: [String]) {
        guard options.toolContext != nil else { return ([], []) }

        let partitioned = AppleFMToolBudget.partitionTools(options.tools)
        var requestedOffline = Set(partitioned.offlineNames)
        if hasKnowledge { requestedOffline.insert("search_knowledge") }
        if hasMemories { requestedOffline.insert("search_memory") }

        var tools: [any FoundationModels.Tool] = []
        if requestedOffline.contains(ToolCatalog.listEvents.name) {
            tools.append(AppleFMListEventsTool(sink: sink))
        }
        if requestedOffline.contains(ToolCatalog.createEvent.name) {
            tools.append(AppleFMCreateEventTool(sink: sink))
        }
        if requestedOffline.contains(ToolCatalog.listReminders.name) {
            tools.append(AppleFMListRemindersTool(sink: sink))
        }
        if requestedOffline.contains(ToolCatalog.createReminder.name) {
            tools.append(AppleFMCreateReminderTool(sink: sink))
        }
        if requestedOffline.contains("search_knowledge") {
            tools.append(AppleFMSearchKnowledgeTool(sink: sink))
        }
        if requestedOffline.contains("search_memory") {
            tools.append(AppleFMSearchMemoryTool(sink: sink))
        }

        return (tools, partitioned.skippedNames)
    }
}

// MARK: - 日历日程工具

@available(macOS 26.0, iOS 26.0, *)
struct AppleFMListEventsTool: FoundationModels.Tool {
    let name = ToolCatalog.listEvents.name
    let description = "查看用户接下来若干天内的本地日历日程安排。"
    let sink: AppleFMToolEventSink

    @Generable
    struct Arguments: Sendable {
        @Guide(description: "向后查询的天数，默认 7 天，范围 1 到 30。")
        var days: Int?
        @Guide(description: "最多返回的日程条数，默认 6 条。")
        var limit: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let stepID = UUID().uuidString
        let days = min(30, max(1, arguments.days ?? 7))
        let limit = min(AppleFMToolBudget.maxEvents, max(1, arguments.limit ?? AppleFMToolBudget.maxEvents))
        let argsDesc = "未来 \(days) 天"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .running)
        sink.emitEvent("📅 端侧查询日历日程（\(argsDesc)）…")

        #if canImport(EventKit)
        let events = await EventKitService.shared.listEvents(daysAhead: days, limit: limit)
        let output = AppleFMToolBudget.formatEvents(
            events.map { ($0.title, $0.start, $0.end, $0.location) }
        )
        let summary = "✓ 找到 \(events.count) 条日程"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .done, resultSummary: summary)
        sink.emitEvent(summary)
        return output
        #else
        let summary = "⚠ 当前平台不支持日历"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .error, resultSummary: summary)
        sink.emitEvent(summary)
        return summary
        #endif
    }
}

@available(macOS 26.0, iOS 26.0, *)
struct AppleFMCreateEventTool: FoundationModels.Tool {
    let name = ToolCatalog.createEvent.name
    let description = "在用户本地系统日历中创建一个新的日程事件。"
    let sink: AppleFMToolEventSink

    @Generable
    struct Arguments: Sendable {
        @Guide(description: "简洁的日程标题。")
        var title: String
        @Guide(description: "开始时间，ISO 8601 本地时间格式，例如 2026-12-27T15:00:00。")
        var start: String
        @Guide(description: "可选的结束时间，ISO 8601 本地时间格式；省略则默认 1 小时。")
        var end: String?
        @Guide(description: "可选地点。")
        var location: String?
        @Guide(description: "可选备注。")
        var notes: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let stepID = UUID().uuidString
        let argsDesc = AppleFMToolBudget.compact(arguments.title, maxChars: 48)
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .running)
        sink.emitEvent("📅 端侧添加日历日程：\(argsDesc)…")

        #if canImport(EventKit)
        guard let startDate = ToolRouter.parseDate(arguments.start) else {
            let summary = "⚠ 无法解析开始时间：\(arguments.start)"
            sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .error, resultSummary: summary)
            sink.emitEvent(summary)
            return summary
        }
        let endDate = arguments.end.flatMap(ToolRouter.parseDate)
        do {
            let created = try await EventKitService.shared.createEvent(
                title: arguments.title,
                notes: arguments.notes,
                start: startDate,
                end: endDate,
                location: arguments.location
            )
            let summary = "✓ 已添加日程：\(created.title)"
            sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .done, resultSummary: summary)
            sink.emitEvent(summary)
            return AppleFMToolBudget.compact("\(summary)（开始时间 \(arguments.start)）")
        } catch {
            let summary = "⚠ 添加日程失败：\(error.localizedDescription)"
            sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .error, resultSummary: summary)
            sink.emitEvent(summary)
            return AppleFMToolBudget.compact(summary)
        }
        #else
        let summary = "⚠ 当前平台不支持日历"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .error, resultSummary: summary)
        sink.emitEvent(summary)
        return summary
        #endif
    }
}

// MARK: - 提醒事项工具

@available(macOS 26.0, iOS 26.0, *)
struct AppleFMListRemindersTool: FoundationModels.Tool {
    let name = ToolCatalog.listReminders.name
    let description = "查看用户本地提醒事项中尚未完成的待办提醒。"
    let sink: AppleFMToolEventSink

    @Generable
    struct Arguments: Sendable {
        @Guide(description: "最多返回的提醒条数，默认 8 条。")
        var limit: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let stepID = UUID().uuidString
        let limit = min(AppleFMToolBudget.maxReminders, max(1, arguments.limit ?? AppleFMToolBudget.maxReminders))
        let argsDesc = "最多 \(limit) 条"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .running)
        sink.emitEvent("☑️ 端侧查询待办提醒…")

        #if canImport(EventKit)
        let reminders = await EventKitService.shared.listReminders(limit: limit)
        let output = AppleFMToolBudget.formatReminders(reminders.map { ($0.title, $0.due) })
        let summary = "✓ 找到 \(reminders.count) 条未完成提醒"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .done, resultSummary: summary)
        sink.emitEvent(summary)
        return output
        #else
        let summary = "⚠ 当前平台不支持提醒事项"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .error, resultSummary: summary)
        sink.emitEvent(summary)
        return summary
        #endif
    }
}

@available(macOS 26.0, iOS 26.0, *)
struct AppleFMCreateReminderTool: FoundationModels.Tool {
    let name = ToolCatalog.createReminder.name
    let description = "在用户本地系统「提醒事项」中新建一条待办提醒。"
    let sink: AppleFMToolEventSink

    @Generable
    struct Arguments: Sendable {
        @Guide(description: "简洁的动宾结构提醒标题。")
        var title: String
        @Guide(description: "可选截止时间，ISO 8601 本地时间格式，例如 2026-12-27T09:00:00。")
        var due: String?
        @Guide(description: "可选补充说明。")
        var notes: String?
    }

    func call(arguments: Arguments) async throws -> String {
        let stepID = UUID().uuidString
        let argsDesc = AppleFMToolBudget.compact(arguments.title, maxChars: 48)
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .running)
        sink.emitEvent("☑️ 端侧创建提醒：\(argsDesc)…")

        #if canImport(EventKit)
        let dueDate = arguments.due.flatMap(ToolRouter.parseDate)
        do {
            let created = try await EventKitService.shared.createReminder(
                title: arguments.title,
                notes: arguments.notes,
                due: dueDate
            )
            let summary = "✓ 已创建提醒：\(created.title)"
            sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .done, resultSummary: summary)
            sink.emitEvent(summary)
            return AppleFMToolBudget.compact(summary)
        } catch {
            let summary = "⚠ 创建提醒失败：\(error.localizedDescription)"
            sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .error, resultSummary: summary)
            sink.emitEvent(summary)
            return AppleFMToolBudget.compact(summary)
        }
        #else
        let summary = "⚠ 当前平台不支持提醒事项"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .error, resultSummary: summary)
        sink.emitEvent(summary)
        return summary
        #endif
    }
}

// MARK: - 本地知识库检索工具

@available(macOS 26.0, iOS 26.0, *)
struct AppleFMSearchKnowledgeTool: FoundationModels.Tool {
    let name = "search_knowledge"
    let description = "离线检索用户本地 Kown 知识库文档，返回最相关的精简片段。"
    let sink: AppleFMToolEventSink

    @Generable
    struct Arguments: Sendable {
        @Guide(description: "用于检索本地知识库的关键词或短句。")
        var query: String
        @Guide(description: "返回片段数量上限，默认 3。")
        var topK: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let stepID = UUID().uuidString
        let query = arguments.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let topK = min(AppleFMToolBudget.maxRAGChunks, max(1, arguments.topK ?? AppleFMToolBudget.maxRAGChunks))
        let argsDesc = AppleFMToolBudget.compact(query, maxChars: 48)
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .running)
        sink.emitEvent("📚 端侧检索本地知识库：\(argsDesc)…")

        guard !query.isEmpty else {
            let summary = "⚠ 知识库检索词为空"
            sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .error, resultSummary: summary)
            sink.emitEvent(summary)
            return summary
        }

        let docs = await MainActor.run {
            KnowledgeStore.loadAll().flatMap(\.docs)
        }
        guard !docs.isEmpty else {
            let summary = "✓ 本地知识库为空"
            sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .done, resultSummary: summary)
            sink.emitEvent(summary)
            return "本地知识库暂无文档。"
        }

        let mergedFolder = KnowledgeFolder(name: "全部知识库", docs: docs)
        let hits = await LocalRAG.retrieveDetailed(query: query, folder: mergedFolder, topK: topK)
        let output = AppleFMToolBudget.formatKnowledgeHits(
            hits.map { ($0.docName, $0.text, $0.page) }
        )
        let summary = "✓ 知识库命中 \(hits.count) 段"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .done, resultSummary: summary)
        sink.emitEvent(summary)
        return output
    }
}

// MARK: - 个人长期记忆检索工具

@available(macOS 26.0, iOS 26.0, *)
struct AppleFMSearchMemoryTool: FoundationModels.Tool {
    let name = "search_memory"
    let description = "离线检索用户的个人长期记忆（偏好、事实与历史约定）。"
    let sink: AppleFMToolEventSink

    @Generable
    struct Arguments: Sendable {
        @Guide(description: "用于检索个人记忆的关键词或主题。")
        var query: String
        @Guide(description: "返回条数上限，默认 5。")
        var limit: Int?
    }

    func call(arguments: Arguments) async throws -> String {
        let stepID = UUID().uuidString
        let query = arguments.query.trimmingCharacters(in: .whitespacesAndNewlines)
        let limit = min(AppleFMToolBudget.maxMemories, max(1, arguments.limit ?? AppleFMToolBudget.maxMemories))
        let argsDesc = AppleFMToolBudget.compact(query, maxChars: 48)
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .running)
        sink.emitEvent("🧠 端侧检索个人记忆：\(argsDesc)…")

        let snapshot = await MainActor.run { MemoryStore.shared.items }
        let matched = MemoryStore.selectForInjection(items: snapshot, query: query, topK: limit)
        let output = AppleFMToolBudget.formatMemories(matched)
        let summary = "✓ 检索到 \(matched.count) 条个人记忆"
        sink.emitStep(id: stepID, toolName: name, argsSummary: argsDesc, status: .done, resultSummary: summary)
        sink.emitEvent(summary)
        return output
    }
}
#endif
