import AppIntents
import Foundation

/// 定时任务在 Apple「快捷指令」App 中的实体表示，便于在个人自动化里下拉选择。
struct ScheduledTaskEntity: AppEntity, Sendable {
    static var typeDisplayRepresentation: TypeDisplayRepresentation { "Kown 定时任务" }
    static var defaultQuery: ScheduledTaskEntityQuery { ScheduledTaskEntityQuery() }

    let id: UUID
    let title: String
    let scheduleText: String
    let kindLabel: String

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(
            title: LocalizedStringResource(stringLiteral: title),
            subtitle: LocalizedStringResource(stringLiteral: "\(kindLabel) · \(scheduleText)")
        )
    }

    init(from task: ScheduledTask) {
        self.id = task.id
        let trimmed = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            self.title = trimmed
        } else if task.isBriefing {
            self.title = "晨间简报"
        } else if task.isAgent {
            self.title = "Agent 任务"
        } else {
            self.title = "未命名定时任务"
        }
        self.scheduleText = task.scheduleText
        switch task.kind {
        case .plainPrompt: self.kindLabel = "普通提问"
        case .morningBriefing: self.kindLabel = "晨间简报"
        case .agentTask: self.kindLabel = "Agent 任务"
        }
    }
}

struct ScheduledTaskEntityQuery: EntityQuery {
    @MainActor
    func entities(for identifiers: [UUID]) async throws -> [ScheduledTaskEntity] {
        let idSet = Set(identifiers)
        return ScheduledTaskStore.load()
            .filter { idSet.contains($0.id) }
            .map(ScheduledTaskEntity.init(from:))
    }

    @MainActor
    func suggestedEntities() async throws -> [ScheduledTaskEntity] {
        ScheduledTaskStore.load().map(ScheduledTaskEntity.init(from:))
    }

    @MainActor
    func defaultResult() async -> ScheduledTaskEntity? {
        ScheduledTaskStore.load().first.map(ScheduledTaskEntity.init(from:))
    }
}

/// 「运行 Kown 定时任务」App Intent：
/// 支持 iOS / macOS「快捷指令 → 个人自动化」按时间/事件在后台静默触发指定定时任务（或全部已到点任务），
/// 结果自动归档到会话、增量记忆与 Agent 运行中心，不拉起前台 UI。
struct RunScheduledTaskIntent: AppIntent {
    static var title: LocalizedStringResource { "运行 Kown 定时任务" }
    static var description: IntentDescription {
        IntentDescription("在后台静默执行指定的 Kown 定时任务（或全部已到点任务），结果自动写入会话与 Agent 运行中心。配合「快捷指令 → 个人自动化」可实现准点后台触发。")
    }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "定时任务")
    var task: ScheduledTaskEntity?

    @Parameter(title: "按名称匹配（可选）")
    var taskTitle: String?

    @Parameter(title: "仅执行已到点任务", default: false)
    var onlyDueTasks: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("运行 Kown 定时任务 \(\.$task)") {
            \.$taskTitle
            \.$onlyDueTasks
        }
    }

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let outcome = try await SchedulerService.runTaskHeadless(
            taskID: task?.id,
            taskTitle: taskTitle,
            onlyDueTasks: onlyDueTasks
        )
        return .result(value: outcome.summary, dialog: IntentDialog("\(outcome.summary)"))
    }
}
