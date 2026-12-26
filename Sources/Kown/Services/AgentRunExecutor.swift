import Foundation
import Observation

// MARK: - 工具风险分级与审批策略

/// 高危工具调用的风险等级（低 → 极高）。
enum ToolRiskLevel: String, Codable, CaseIterable, Sendable, Comparable {
    case safe
    case medium
    case high
    case critical

    private var rank: Int {
        switch self {
        case .safe: return 0
        case .medium: return 1
        case .high: return 2
        case .critical: return 3
        }
    }

    static func < (lhs: ToolRiskLevel, rhs: ToolRiskLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    var displayName: String {
        switch self {
        case .safe: return "低风险"
        case .medium: return "中风险"
        case .high: return "高风险"
        case .critical: return "极高风险"
        }
    }
}

/// 审批放行策略：决定哪个风险等级起需要挂起等待人工批准。
enum ToolApprovalPolicy: String, Codable, CaseIterable, Sendable {
    /// 默认：高风险与极高风险需要人工审批。
    case highAndCritical
    /// 严格：中风险及以上均需审批（含写提醒/日历/写本地文件）。
    case mediumAndAbove
    /// 全部审批。
    case always
    /// 自动放行（仅在显式关闭审批或受信任沙箱中使用）。
    case never

    func requiresApproval(for level: ToolRiskLevel) -> Bool {
        switch self {
        case .highAndCritical: return level >= .high
        case .mediumAndAbove: return level >= .medium
        case .always: return true
        case .never: return false
        }
    }
}

/// 单次工具调用的风险评估结论。
struct ToolRiskAssessment: Sendable, Equatable {
    let toolName: String
    let level: ToolRiskLevel
    let requiresApproval: Bool
    let reason: String
}

/// 统一的工具风险分级评估器：结合工具名与参数内容判定风险级别。
enum ToolRiskClassifier {
    /// 只读 / 检索类安全工具。
    private static let safeTools: Set<String> = [
        "web_search",
        "list_reminders",
        "list_events",
        "github_read_file",
        "local_read_file",
        "local_list_dir"
    ]

    /// 可逆 / 本地常规写入类工具。
    private static let mediumTools: Set<String> = [
        "create_reminder",
        "create_event",
        "create_note",
        "local_write_file"
    ]

    /// 极高危参数关键字（命令破坏、提权、敏感凭据访问、强制覆盖远端）。
    private static let criticalArgumentPatterns: [String] = [
        "rm -rf",
        "rm -fr",
        "sudo ",
        "drop table",
        "drop database",
        "truncate table",
        "reset --hard",
        "push --force",
        "push -f",
        "curl ",
        "| sh",
        "| bash",
        "chmod 777",
        "/.ssh/",
        ".ssh/id_",
        "keychain",
        "/etc/passwd",
        ".env",
        "secrets"
    ]

    /// 高危工具名特征（代码执行、Shell、删除、外部写/发送）。
    private static let highToolTokens: [String] = [
        "run_code",
        "exec",
        "shell",
        "bash",
        "terminal",
        "command",
        "delete",
        "remove",
        "destroy",
        "drop",
        "push",
        "publish",
        "deploy",
        "send_email",
        "send_message",
        "http_post",
        "http_delete",
        "payment",
        "transfer"
    ]

    /// 敏感路径/文件模式：即使是 `local_write_file`，命中此类目标也升级为高风险。
    private static let sensitiveWritePatterns: [String] = [
        ".zshrc",
        ".bashrc",
        ".profile",
        ".gitconfig",
        ".env",
        ".ssh",
        "launchagents",
        "package.swift",
        "info.plist",
        "entitlements"
    ]

    static func assess(
        toolName: String,
        arguments: String = "",
        policy: ToolApprovalPolicy = .highAndCritical
    ) -> ToolRiskAssessment {
        let normalizedTool = toolName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normalizedArgs = arguments.lowercased()

        // 1) 参数命中极高危特征（破坏性命令/敏感凭据）→ 直接判 critical。
        if let hit = criticalArgumentPatterns.first(where: { normalizedArgs.contains($0) }) {
            let level: ToolRiskLevel = .critical
            return ToolRiskAssessment(
                toolName: toolName,
                level: level,
                requiresApproval: policy.requiresApproval(for: level),
                reason: "参数命中高危破坏或敏感特征「\(hit)」，需人工审批确认。"
            )
        }

        // 2) 工具名直接命中破坏/删除/强制类 → critical。
        if normalizedTool.contains("delete") || normalizedTool.contains("destroy") || normalizedTool.contains("drop") {
            let level: ToolRiskLevel = .critical
            return ToolRiskAssessment(
                toolName: toolName,
                level: level,
                requiresApproval: policy.requiresApproval(for: level),
                reason: "工具「\(toolName)」属于删除/破坏型操作，不可逆风险高。"
            )
        }

        // 3) 本地写文件：写入敏感配置文件时升级为 high，否则 medium。
        if normalizedTool == "local_write_file" {
            if let sensitive = sensitiveWritePatterns.first(where: { normalizedArgs.contains($0) }) {
                let level: ToolRiskLevel = .high
                return ToolRiskAssessment(
                    toolName: toolName,
                    level: level,
                    requiresApproval: policy.requiresApproval(for: level),
                    reason: "写入目标涉及敏感配置/系统文件「\(sensitive)」。"
                )
            }
            let level: ToolRiskLevel = .medium
            return ToolRiskAssessment(
                toolName: toolName,
                level: level,
                requiresApproval: policy.requiresApproval(for: level),
                reason: "将修改本地工作区文件。"
            )
        }

        // 4) 已知只读安全工具。
        if safeTools.contains(normalizedTool) {
            let level: ToolRiskLevel = .safe
            return ToolRiskAssessment(
                toolName: toolName,
                level: level,
                requiresApproval: policy.requiresApproval(for: level),
                reason: "只读查询类工具，无副作用。"
            )
        }

        // 5) 已知高危工具（代码执行、Shell、外部发布/发送等）。
        if highToolTokens.contains(where: { normalizedTool.contains($0) }) {
            let level: ToolRiskLevel = .high
            return ToolRiskAssessment(
                toolName: toolName,
                level: level,
                requiresApproval: policy.requiresApproval(for: level),
                reason: "工具「\(toolName)」具备代码执行或外部状态变更能力。"
            )
        }

        // 6) 已知中等可逆写入工具。
        if mediumTools.contains(normalizedTool) {
            let level: ToolRiskLevel = .medium
            return ToolRiskAssessment(
                toolName: toolName,
                level: level,
                requiresApproval: policy.requiresApproval(for: level),
                reason: "将向本地应用写入可逆条目。"
            )
        }

        // 7) 外部 MCP 工具按名称启发式判断（只读类降为 safe，写/变更类升为 high，其余 medium）。
        if normalizedTool.hasPrefix("mcp") || normalizedTool.contains("__") {
            let readTokens = ["get", "list", "read", "search", "query", "fetch", "find", "describe"]
            if readTokens.contains(where: { normalizedTool.contains($0) }) {
                let level: ToolRiskLevel = .safe
                return ToolRiskAssessment(
                    toolName: toolName,
                    level: level,
                    requiresApproval: policy.requiresApproval(for: level),
                    reason: "外部 MCP 只读查询工具。"
                )
            }
            let writeTokens = ["write", "create", "update", "post", "put", "patch", "mutate", "run", "send"]
            if writeTokens.contains(where: { normalizedTool.contains($0) }) {
                let level: ToolRiskLevel = .high
                return ToolRiskAssessment(
                    toolName: toolName,
                    level: level,
                    requiresApproval: policy.requiresApproval(for: level),
                    reason: "外部 MCP 写操作工具，可能产生外部副作用。"
                )
            }
        }

        let level: ToolRiskLevel = .medium
        return ToolRiskAssessment(
            toolName: toolName,
            level: level,
            requiresApproval: policy.requiresApproval(for: level),
            reason: "未分类工具，默认按中等风险治理。"
        )
    }
}

// MARK: - 执行错误与审批决议

enum AgentRunExecutionError: Error, LocalizedError, Equatable {
    case approvalRejected(String)
    case runNotFound
    case noExecutorHandler(AgentRun.Kind)
    case costBudgetExceeded(limitUSD: Double, actualUSD: Double)

    var errorDescription: String? {
        switch self {
        case .approvalRejected(let reason):
            return reason.isEmpty ? "人工审批已拒绝" : reason
        case .runNotFound:
            return "未找到对应的 Agent 运行记录"
        case .noExecutorHandler(let kind):
            return "未注册「\(kind.displayName)」类型的可执行处理器"
        case .costBudgetExceeded(let limit, let actual):
            return String(format: "运行费用（$%.4f）超出上限（$%.4f），已自动中止。", actual, limit)
        }
    }
}

enum AgentApprovalDecision: Sendable, Equatable {
    case approved
    case rejected(String)
}

// MARK: - 运行期上下文（注入真实执行的 Task 中）

/// 传递给每个运行中 Agent `Task` 的协同控制上下文：
/// 负责暂停挂起屏障、取消检查、高危工具审批挂起、步骤检查点持久化与费用累计。
@MainActor
final class AgentRunContext {
    let runID: UUID
    let prompt: String
    let checkpointJSON: String?
    let previousSteps: [AgentRun.Step]
    private weak var executor: AgentRunExecutor?

    init(
        runID: UUID,
        prompt: String,
        checkpointJSON: String?,
        previousSteps: [AgentRun.Step],
        executor: AgentRunExecutor
    ) {
        self.runID = runID
        self.prompt = prompt
        self.checkpointJSON = checkpointJSON
        self.previousSteps = previousSteps
        self.executor = executor
    }

    /// 协同控制点：检查 Task 取消状态，并在用户点击「暂停」时真正挂起等待恢复。
    func checkControlPoint() async throws {
        try Task.checkCancellation()
        guard let executor else { return }
        try await executor.waitIfPaused(runID: runID)
        try Task.checkCancellation()
    }

    /// 评估工具风险并在需要审批时真正挂起当前 `Task`，直到用户批准或拒绝。
    @discardableResult
    func requestToolApprovalIfNeeded(
        toolName: String,
        displayName: String? = nil,
        argumentsSummary: String = "",
        policyOverride: ToolApprovalPolicy? = nil
    ) async throws -> ToolRiskAssessment {
        try await checkControlPoint()
        guard let executor else {
            return ToolRiskClassifier.assess(toolName: toolName, arguments: argumentsSummary)
        }
        return try await executor.gateToolCall(
            runID: runID,
            toolName: toolName,
            displayName: displayName,
            argumentsSummary: argumentsSummary,
            policyOverride: policyOverride
        )
    }

    @discardableResult
    func recordStep(
        title: String,
        detail: String = "",
        status: AgentRun.StepStatus = .running,
        resultSummary: String? = nil,
        checkpointJSON: String? = nil,
        metadata: [String: String] = [:]
    ) -> AgentRun.Step? {
        guard let executor else { return nil }
        var step = AgentRun.Step(
            title: title,
            detail: detail,
            status: status,
            resultSummary: resultSummary,
            checkpointJSON: checkpointJSON,
            metadata: metadata
        )
        if status == .running { step.startedAt = Date() }
        if status.isTerminal { step.finishedAt = Date() }
        return executor.store.appendStep(to: runID, step)
    }

    func updateStep(
        stepID: UUID,
        status: AgentRun.StepStatus? = nil,
        detail: String? = nil,
        resultSummary: String? = nil,
        errorMessage: String? = nil,
        checkpointJSON: String? = nil
    ) {
        executor?.store.updateStep(
            runID: runID,
            stepID: stepID,
            status: status,
            detail: detail,
            resultSummary: resultSummary,
            errorMessage: errorMessage,
            checkpointJSON: checkpointJSON
        )
    }

    func recordCost(_ cost: AgentRun.Cost) {
        executor?.store.setCost(runID: runID, cost: cost)
    }
}

// MARK: - 真实 AgentRunExecutor 统一执行与审批内核

/// 真实 Agent 运行执行与审批内核：
/// - 维护运行期 `Task` 注册表，支持真取消（`Task.cancel()`）
/// - 维护暂停挂起屏障（`CheckedContinuation`），支持真暂停/恢复
/// - 维护高危工具风险评估与人工审批等待队列（`CheckedContinuation`），支持真批准放行 / 真拒绝中断
/// - 维护基于步骤 `checkpointJSON` 的重跑与修改指令分叉续跑队列消费
@MainActor
@Observable
final class AgentRunExecutor {
    typealias RunHandler = @MainActor (AgentRunContext) async throws -> String

    static let shared = AgentRunExecutor(store: .shared)

    let store: AgentRunStore
    var approvalPolicy: ToolApprovalPolicy

    /// 当前有真实运行中 `Task` 的 runID 集合（用于 UI 展示实时状态）。
    private(set) var activeRunIDs: Set<UUID> = []
    /// 当前被请求暂停（或已挂起在暂停屏障上）的 runID 集合。
    private(set) var pausedRunIDs: Set<UUID> = []
    /// 当前正挂起等待人工审批的 runID 集合。
    private(set) var pendingApprovalRunIDs: Set<UUID> = []
    /// 待消费队列中的 runID（按入队顺序）。
    private(set) var queuedRunIDs: [UUID] = []

    /// 运行期真实 Swift `Task` 注册表。
    @ObservationIgnored private var runningTasks: [UUID: Task<Void, Never>] = [:]
    /// 暂停挂起屏障：每个暂停中的 run 可以挂起一个或多个 continuation，resume/cancel 时唤醒。
    @ObservationIgnored private var pauseWaiters: [UUID: [CheckedContinuation<Void, Error>]] = [:]
    /// 人工审批等待队列：approve/reject/cancel 时唤醒。
    @ObservationIgnored private var approvalWaiters: [UUID: [CheckedContinuation<AgentApprovalDecision, Error>]] = [:]
    /// 按 runID 记忆的执行闭包（重跑 / 分叉时沿用原任务处理器，保留上限防止内存增长）。
    @ObservationIgnored private var runHandlers: [UUID: RunHandler] = [:]
    /// 按任务类型注册的默认执行器（如 `.scheduledTask` 由 SchedulerService 注册）。
    @ObservationIgnored private var kindHandlers: [AgentRun.Kind: RunHandler] = [:]
    /// 是否正在消费排队任务。
    @ObservationIgnored private var isDrainingQueue = false

    init(store: AgentRunStore = .shared, approvalPolicy: ToolApprovalPolicy = .highAndCritical) {
        self.store = store
        self.approvalPolicy = approvalPolicy
    }

    // MARK: - 查询辅助

    func hasActiveTask(_ runID: UUID) -> Bool {
        runningTasks[runID] != nil
    }

    func isPaused(_ runID: UUID) -> Bool {
        pausedRunIDs.contains(runID)
    }

    func isWaitingForApproval(_ runID: UUID) -> Bool {
        pendingApprovalRunIDs.contains(runID)
    }

    // MARK: - 处理器注册

    /// 为某类 `AgentRun.Kind` 注册默认执行器（用于重跑、分叉续跑或跨重启恢复队列）。
    func registerHandler(for kind: AgentRun.Kind, handler: @escaping RunHandler) {
        kindHandlers[kind] = handler
    }

    /// 为指定 runID 绑定执行器（通常在启动前或测试中显式绑定）。
    func bindHandler(_ handler: @escaping RunHandler, for runID: UUID) {
        runHandlers[runID] = handler
    }

    // MARK: - 启动与队列消费

    /// 创建一个新 run 并立即在真实 `Task` 中执行。
    @discardableResult
    func launch(
        kind: AgentRun.Kind,
        title: String,
        prompt: String = "",
        sourceID: String? = nil,
        tags: [String] = [],
        metadata: [String: String] = [:],
        operation: @escaping RunHandler
    ) -> (run: AgentRun, task: Task<Void, Never>) {
        let run = store.create(
            kind: kind,
            title: title,
            prompt: prompt,
            status: .queued,
            sourceID: sourceID,
            tags: tags,
            metadata: metadata
        )
        let task = start(runID: run.id, operation: operation)
        return (run, task)
    }

    /// 启动已有 `runID` 的真实执行 `Task`，并纳入运行期注册表管理。
    @discardableResult
    func start(runID: UUID, operation: @escaping RunHandler) -> Task<Void, Never> {
        // 若已有旧 Task，先安全取消再替换。
        if let existing = runningTasks[runID] {
            existing.cancel()
            resumePauseWaiters(for: runID, with: .failure(CancellationError()))
            resumeApprovalWaiters(for: runID, with: .failure(CancellationError()))
        }

        runHandlers[runID] = operation
        pausedRunIDs.remove(runID)
        pendingApprovalRunIDs.remove(runID)
        queuedRunIDs.removeAll { $0 == runID }

        let snapshot = store.run(id: runID)
        let checkpoint = Self.extractCheckpoint(from: snapshot)
        let context = AgentRunContext(
            runID: runID,
            prompt: snapshot?.prompt ?? "",
            checkpointJSON: checkpoint,
            previousSteps: snapshot?.steps ?? [],
            executor: self
        )

        if snapshot?.status == .queued || snapshot?.status == .paused {
            store.transition(runID, to: .running)
        }
        activeRunIDs.insert(runID)

        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.runningTasks.removeValue(forKey: runID)
                self.activeRunIDs.remove(runID)
                self.pausedRunIDs.remove(runID)
                self.pendingApprovalRunIDs.remove(runID)
                self.drainQueue()
            }

            do {
                try await context.checkControlPoint()
                let summary = try await operation(context)
                try Task.checkCancellation()
                if let current = self.store.run(id: runID), !current.status.isTerminal {
                    let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
                    self.store.transition(
                        runID,
                        to: .succeeded,
                        reason: cleanSummary.isEmpty ? "执行完成" : cleanSummary
                    )
                }
            } catch is CancellationError {
                if let current = self.store.run(id: runID), !current.status.isTerminal {
                    self.store.cancel(runID, reason: "任务已取消")
                }
            } catch let execError as AgentRunExecutionError {
                if let current = self.store.run(id: runID), !current.status.isTerminal {
                    switch execError {
                    case .approvalRejected(let reason):
                        self.store.reject(runID, reason: reason)
                    default:
                        self.store.transition(runID, to: .failed, reason: execError.localizedDescription)
                    }
                }
            } catch {
                if let current = self.store.run(id: runID), !current.status.isTerminal {
                    self.store.transition(runID, to: .failed, reason: error.localizedDescription)
                }
            }
        }

        runningTasks[runID] = task
        return task
    }

    /// 把一个已排队的 run 加入执行队列并触发消费。
    func enqueue(_ runID: UUID) {
        guard !queuedRunIDs.contains(runID), runningTasks[runID] == nil else { return }
        queuedRunIDs.append(runID)
        drainQueue()
    }

    /// 消费排队中的重跑 / 分叉任务（逐一或并发拉起已解析到处理器的 queued run）。
    func drainQueue() {
        guard !isDrainingQueue else { return }
        isDrainingQueue = true
        defer { isDrainingQueue = false }

        while !queuedRunIDs.isEmpty {
            let nextID = queuedRunIDs.removeFirst()
            guard let run = store.run(id: nextID), run.status == .queued else { continue }
            let handler = resolveHandler(for: run)
            _ = start(runID: nextID, operation: handler)
        }
    }

    // MARK: - 真实运行期控制（暂停 / 恢复 / 取消 / 审批 / 重跑 / 分叉）

    /// 真正暂停正在运行的任务：标记暂停屏障并更新持久化状态。
    @discardableResult
    func pause(_ runID: UUID, reason: String? = "用户暂停") -> Bool {
        guard let run = store.run(id: runID), run.canPause else { return false }
        pausedRunIDs.insert(runID)
        return store.pause(runID, reason: reason)
    }

    /// 恢复已暂停的任务：唤醒暂停屏障上的 `CheckedContinuation`（若无活跃 Task 且为 queued 则入队启动）。
    @discardableResult
    func resume(_ runID: UUID) -> Bool {
        guard let run = store.run(id: runID) else { return false }
        pausedRunIDs.remove(runID)
        if run.canResume {
            let transitioned = store.resume(runID)
            resumePauseWaiters(for: runID, with: .success(()))
            if transitioned && runningTasks[runID] == nil {
                // 持久化的已暂停任务（例如跨重启后恢复）：重新按处理器续跑。
                let handler = resolveHandler(for: run)
                _ = start(runID: runID, operation: handler)
            }
            return transitioned
        }
        if run.status == .queued {
            enqueue(runID)
            return true
        }
        return false
    }

    /// 真正取消正在运行/暂停/待审批的任务：调用 `Task.cancel()` 并释放所有挂起中的 continuation。
    @discardableResult
    func cancel(_ runID: UUID, reason: String? = "用户取消") -> Bool {
        queuedRunIDs.removeAll { $0 == runID }
        pausedRunIDs.remove(runID)
        pendingApprovalRunIDs.remove(runID)

        let task = runningTasks.removeValue(forKey: runID)
        activeRunIDs.remove(runID)
        task?.cancel()

        resumePauseWaiters(for: runID, with: .failure(CancellationError()))
        resumeApprovalWaiters(for: runID, with: .failure(CancellationError()))

        return store.cancel(runID, reason: reason)
    }

    /// 批准高危工具调用：放行审批等待队列里的 `CheckedContinuation`，让 `Task` 立即继续执行。
    @discardableResult
    func approve(_ runID: UUID) -> Bool {
        pendingApprovalRunIDs.remove(runID)
        let ok = store.approve(runID)
        resumeApprovalWaiters(for: runID, with: .success(.approved))
        return ok
    }

    /// 拒绝高危工具调用：向等待中的 `Task` 投递拒绝决议并取消任务。
    @discardableResult
    func reject(_ runID: UUID, reason: String = "用户拒绝审批") -> Bool {
        pendingApprovalRunIDs.remove(runID)
        pausedRunIDs.remove(runID)
        queuedRunIDs.removeAll { $0 == runID }

        let ok = store.reject(runID, reason: reason)
        resumeApprovalWaiters(for: runID, with: .success(.rejected(reason)))
        resumePauseWaiters(for: runID, with: .failure(CancellationError()))
        runningTasks[runID]?.cancel()
        return ok
    }

    /// 重跑：创建新的重跑记录，继承原任务的处理器并入队消费执行。
    @discardableResult
    func rerun(_ runID: UUID, autoExecute: Bool = true) -> AgentRun? {
        guard let retry = store.rerun(runID) else { return nil }
        if let inherited = runHandlers[runID] {
            runHandlers[retry.id] = inherited
        }
        if autoExecute {
            enqueue(retry.id)
        }
        return retry
    }

    /// 基于步骤 `checkpointJSON` 的真实分叉：可选修改指令后入队消费续跑。
    @discardableResult
    func forkFromStep(
        runID: UUID,
        stepID: UUID,
        updatedPrompt: String? = nil,
        autoExecute: Bool = true
    ) -> AgentRun? {
        guard let fork = store.forkFromStep(runID: runID, stepID: stepID, updatedPrompt: updatedPrompt) else {
            return nil
        }
        if let inherited = runHandlers[runID] {
            runHandlers[fork.id] = inherited
        }
        if autoExecute {
            enqueue(fork.id)
        }
        return fork
    }

    /// 等待某个 run 的活跃 `Task` 结束（用于测试与串行协调）。
    func waitForCompletion(of runID: UUID) async {
        await runningTasks[runID]?.value
    }

    // MARK: - 内部挂起屏障与审批门控

    fileprivate func waitIfPaused(runID: UUID) async throws {
        while pausedRunIDs.contains(runID) || store.run(id: runID)?.status == .paused {
            try Task.checkCancellation()
            try await withTaskCancellationHandler {
                try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
                    if !pausedRunIDs.contains(runID) && store.run(id: runID)?.status != .paused {
                        cont.resume(returning: ())
                        return
                    }
                    pauseWaiters[runID, default: []].append(cont)
                }
            } onCancel: {
                Task { @MainActor [weak self] in
                    self?.resumePauseWaiters(for: runID, with: .failure(CancellationError()))
                }
            }
        }
    }

    fileprivate func gateToolCall(
        runID: UUID,
        toolName: String,
        displayName: String?,
        argumentsSummary: String,
        policyOverride: ToolApprovalPolicy?
    ) async throws -> ToolRiskAssessment {
        let policy = policyOverride ?? approvalPolicy
        let assessment = ToolRiskClassifier.assess(
            toolName: toolName,
            arguments: argumentsSummary,
            policy: policy
        )

        let initialStatus: AgentRun.StepStatus = assessment.requiresApproval ? .waitingForApproval : .running
        let initialApproval: AgentRun.ApprovalStatus = assessment.requiresApproval ? .pending : .notRequired
        let callMeta: [String: String] = [
            "riskLevel": assessment.level.rawValue,
            "riskLabel": assessment.level.displayName,
            "riskReason": assessment.reason
        ]

        let recordedCall = store.appendToolCall(
            to: runID,
            name: toolName,
            displayName: displayName,
            argumentsSummary: argumentsSummary,
            status: initialStatus,
            approvalStatus: initialApproval,
            metadata: callMeta
        )

        guard assessment.requiresApproval else {
            return assessment
        }

        let approvalStep = store.appendStep(
            to: runID,
            title: "等待审批：\(displayName ?? toolName)",
            detail: "\(assessment.level.displayName) · \(assessment.reason)",
            status: .waitingForApproval,
            approvalStatus: .pending,
            metadata: callMeta
        )
        store.setApprovalStatus(runID, .pending)
        store.transition(runID, to: .waitingForApproval, reason: "高危工具「\(displayName ?? toolName)」等待人工审批")
        pendingApprovalRunIDs.insert(runID)

        let decision = try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<AgentApprovalDecision, Error>) in
                approvalWaiters[runID, default: []].append(cont)
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.pendingApprovalRunIDs.remove(runID)
                self?.resumeApprovalWaiters(for: runID, with: .failure(CancellationError()))
            }
        }

        pendingApprovalRunIDs.remove(runID)

        switch decision {
        case .approved:
            if let callID = recordedCall?.id {
                store.updateToolCall(runID: runID, callID: callID, status: .running, approvalStatus: .approved)
            }
            if let stepID = approvalStep?.id {
                store.updateStep(runID: runID, stepID: stepID, status: .done, resultSummary: "审批已通过", approvalStatus: .approved)
            }
            return assessment
        case .rejected(let reason):
            if let callID = recordedCall?.id {
                store.updateToolCall(runID: runID, callID: callID, status: .skipped, errorMessage: reason, approvalStatus: .rejected)
            }
            if let stepID = approvalStep?.id {
                store.updateStep(runID: runID, stepID: stepID, status: .skipped, errorMessage: reason, approvalStatus: .rejected)
            }
            throw AgentRunExecutionError.approvalRejected(reason)
        }
    }

    private func resumePauseWaiters(for runID: UUID, with result: Result<Void, Error>) {
        let waiters = pauseWaiters.removeValue(forKey: runID) ?? []
        for cont in waiters {
            cont.resume(with: result)
        }
    }

    private func resumeApprovalWaiters(for runID: UUID, with result: Result<AgentApprovalDecision, Error>) {
        let waiters = approvalWaiters.removeValue(forKey: runID) ?? []
        for cont in waiters {
            cont.resume(with: result)
        }
    }

    private func resolveHandler(for run: AgentRun) -> RunHandler {
        if let specific = runHandlers[run.id] { return specific }
        if let parentID = run.retryOf, let inherited = runHandlers[parentID] { return inherited }
        if let byKind = kindHandlers[run.kind] { return byKind }
        return Self.defaultLLMHandler()
    }

    /// 兜底真实 LLM 执行器：当重跑/分叉一个持久化旧任务（原闭包已不在内存）时，
    /// 直接读取已配置的云端 Provider 结合 `checkpointJSON` 续跑。
    private static func defaultLLMHandler() -> RunHandler {
        { context in
            try await context.checkControlPoint()
            let (cfg, apiKey) = try IntentLLMRunner.resolveProvider()

            let step = context.recordStep(
                title: "模型续跑（\(cfg.displayName)）",
                detail: context.checkpointJSON != nil ? "携带步骤检查点上下文继续执行" : "按最新指令重新执行",
                status: .running,
                checkpointJSON: context.checkpointJSON
            )

            var fullPrompt = context.prompt
            if let cp = context.checkpointJSON, !cp.isEmpty {
                fullPrompt += "\n\n【上一步检查点状态(JSON)】\n\(cp)\n\n请基于以上检查点继续完成任务。"
            }

            let client = ProviderRegistry.client(for: cfg.kind)
            let options = ChatOptions(
                systemPrompt: "你是 Kown 的任务执行代理。请根据任务目标和已有检查点（如有）给出清晰、可执行的中文结果。",
                temperature: cfg.temperature ?? 0.3,
                maxTokens: cfg.maxTokens ?? 2048
            )

            var collected = ""
            var inputTokens = 0
            var outputTokens = 0
            var cachedTokens = 0

            for try await chunk in client.stream(prompt: fullPrompt, options: options, config: cfg, apiKey: apiKey) {
                try await context.checkControlPoint()
                switch chunk {
                case .text(let t):
                    if collected.count < 200_000 { collected += t }
                case .usage(let i, let o, let c):
                    inputTokens = max(inputTokens, i)
                    outputTokens = max(outputTokens, o)
                    cachedTokens = max(cachedTokens, c)
                default:
                    break
                }
            }

            let estCost = ProviderModelCatalog.estimatedCost(
                model: cfg.model,
                providerKind: cfg.kind,
                input: inputTokens,
                output: outputTokens
            ) ?? 0
            if inputTokens > 0 || outputTokens > 0 {
                context.recordCost(AgentRun.Cost(
                    inputTokens: inputTokens,
                    outputTokens: outputTokens,
                    cachedInputTokens: cachedTokens,
                    estimatedUSD: estCost
                ))
            }

            let summary = collected.trimmingCharacters(in: .whitespacesAndNewlines)
            let nextCheckpoint = Self.encodeCheckpoint([
                "provider": cfg.displayName,
                "model": cfg.model,
                "outputPreview": String(summary.prefix(400))
            ])
            if let stepID = step?.id {
                context.updateStep(
                    stepID: stepID,
                    status: .done,
                    resultSummary: String(summary.prefix(240)),
                    checkpointJSON: nextCheckpoint
                )
            }
            return summary.isEmpty ? "续跑完成（模型返回空文本）" : summary
        }
    }

    nonisolated static func extractCheckpoint(from run: AgentRun?) -> String? {
        guard let run else { return nil }
        if let metaCP = run.metadata["forkCheckpointJSON"]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !metaCP.isEmpty {
            return metaCP
        }
        return run.steps.reversed().compactMap { step -> String? in
            guard let cp = step.checkpointJSON?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !cp.isEmpty else { return nil }
            return cp
        }.first
    }

    nonisolated static func encodeCheckpoint(_ payload: [String: String]) -> String? {
        guard let data = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else {
            return nil
        }
        return text
    }
}
