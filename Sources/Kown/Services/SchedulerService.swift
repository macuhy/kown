import Foundation
import Observation
import UserNotifications
#if os(macOS)
import AppKit
#endif

/// 简易定时任务调度器。**仅在 app 运行(前台或被系统短暂保活)期间发火**:
/// 后台常驻定时受 OS 限制(macOS 可后台跑,iOS 被 suspend 后定时器停摆),
/// 所以本服务定位为「app 运行时每 60 秒检查一次,补跑当天到点且未跑过的任务」。
///
/// 发火 = 用任务里的 prompt + mode 新建一个会话并发送(走 `AppViewModel` 既有发送流程),
/// 更新该任务的 `lastRun`,并发一条本地通知提醒用户。
@Observable
@MainActor
final class SchedulerService {
    static let shared = SchedulerService()

    /// 任务列表(最新添加的在最前)。设置页与本服务共享(同 `MemoryStore.shared` 模式)。
    private(set) var tasks: [ScheduledTask]

    /// 绑定的 AppViewModel(start 时注入)。发火时用它新建会话 + 发送。
    private weak var viewModel: AppViewModel?

    /// 检查定时器(每 60 秒一次)。
    private var timer: Timer?

    /// 是否已申请过通知权限(惰性,首次设置任务时申请)。
    private var permissionAsked = false

    /// [增量记忆] 待采收的运行结果:会话 ID → 任务 ID。
    /// 普通 / 简报任务走 `vm.send()` 既有管线,本服务拿不到完成回调 —— 发火时登记,
    /// 之后每个巡检 tick 检查该会话是否已落盘第一轮,完成后把答案摘要写回任务。
    /// 仅存内存:app 中途退出最多丢一次摘要,下次运行退化为全量,无害。
    private var pendingDigestHarvests: [UUID: UUID] = [:]

    /// 普通 / 简报任务会话 ID → 对应的 `AgentRun.id`，用于回答落盘后自动把 AgentRun 标记为 `.succeeded`。
    private var pendingConversationAgentRuns: [UUID: UUID] = [:]

    /// 当前正在执行「立即试跑」的任务 ID 集合（用于 UI 展示试跑中状态）。
    private(set) var runningTestTaskIDs: Set<UUID> = []

    /// 依赖的 AgentRunStore 与 AgentRunExecutor（默认指向全局 `.shared`，测试可替换）。
    private var runStore: AgentRunStore = .shared
    private var runExecutor: AgentRunExecutor = .shared

    private init() {
        self.tasks = ScheduledTaskStore.load()
    }

    // MARK: - 生命周期

    /// 启动调度:注入 viewModel,跑一次即时检查,并起每 60 秒的定时器。重复调用安全(先停旧定时器)。
    func start(viewModel: AppViewModel) {
        self.viewModel = viewModel
        // 通知点按路由:点开「Agent 任务完成」通知时定位到结果会话。
        UNUserNotificationCenter.current().delegate = SchedulerNotificationDelegate.shared
        // 注册 `.scheduledTask` 处理器到 AgentRunExecutor，支持在运行中心一键重跑定时任务。
        runExecutor.registerHandler(for: .scheduledTask) { [weak self] context in
            guard let self else { return "调度器已释放" }
            if let run = self.runStore.run(id: context.runID),
               let sourceID = run.sourceID,
               let taskID = UUID(uuidString: sourceID),
               let task = self.tasks.first(where: { $0.id == taskID }) {
                let outcome = try await Self.executeHeadlessSingleTask(
                    task,
                    now: Date(),
                    providers: self.viewModel?.providers ?? ProviderConfigStore.load(),
                    runStore: self.runStore,
                    existingRunID: context.runID,
                    context: context
                )
                self.applyHeadlessOutcome(outcome)
                return outcome.summary
            }
            let outcome = try await Self.runTaskHeadless(
                taskID: nil,
                taskTitle: nil,
                onlyDueTasks: false
            )
            return outcome.summary
        }
        // 上次 app 退出时还在跑的 Agent 任务永远等不到结果了:把滞留的「运行中」改判为失败留痕,
        // 否则列表会永远显示「运行中」误导用户。
        var staleFixed = false
        for idx in tasks.indices where tasks[idx].lastRunStatus == .running {
            tasks[idx].lastRunStatus = .failure
            tasks[idx].lastRunSummary = "上次运行中断(app 中途退出),未拿到结果"
            staleFixed = true
        }
        if staleFixed { persist() }
        timer?.invalidate()
        // 启动即检查一次(补跑「app 没开着时错过、但今天还没跑」的到点任务)。
        checkAndFire()
        let t = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.checkAndFire() }
        }
        timer = t
        RunLoop.main.add(t, forMode: .common)
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    // MARK: - CRUD(设置页用)

    /// 重新从磁盘载入(iCloud 同步拉到新文件后调用)。
    func reload() {
        tasks = ScheduledTaskStore.load()
    }

    private func persist() {
        ScheduledTaskStore.save(tasks)
    }

    /// 添加一条任务(最新在前)。首次添加时申请通知权限。
    func add(_ task: ScheduledTask) {
        ensureNotificationPermission()
        tasks.insert(task, at: 0)
        persist()
    }

    /// 整条覆盖更新(编辑保存用)。
    func update(_ task: ScheduledTask) {
        guard let idx = tasks.firstIndex(where: { $0.id == task.id }) else { return }
        tasks[idx] = task
        persist()
    }

    func remove(_ id: UUID) {
        tasks.removeAll { $0.id == id }
        persist()
    }

    /// 切换启用状态。
    func setEnabled(_ id: UUID, enabled: Bool) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].enabled = enabled
        persist()
    }

    // MARK: - 调度核心

    /// 检查所有任务,把「启用 + 已到今天的触发时刻 + 当天还没跑过」的逐个发火。
    /// 顺带采收上一轮已完成的运行结果摘要(增量记忆)。
    func checkAndFire() {
        harvestPendingDigests()
        let now = Date()
        let cal = Calendar.current
        for task in tasks where task.enabled {
            guard isDue(task, now: now, calendar: cal) else { continue }
            _ = fire(task, now: now, isManualTestRun: false)
        }
    }

    /// 立即试跑一条定时任务（无视启用状态与触发时间，立即纳入 AgentRunStore 全生命周期追踪）。
    @discardableResult
    func runNow(_ taskID: UUID, now: Date = Date()) -> AgentRun? {
        guard let task = tasks.first(where: { $0.id == taskID }) else { return nil }
        return runNow(task, now: now)
    }

    @discardableResult
    func runNow(_ task: ScheduledTask, now: Date = Date()) -> AgentRun? {
        fire(task, now: now, isManualTestRun: true)
    }

    /// 公开的「是否到点」判断，供 `RunScheduledTaskIntent` 与单元测试复用。
    static func isTaskDue(_ task: ScheduledTask, now: Date, calendar cal: Calendar = .current) -> Bool {
        var comps = cal.dateComponents([.year, .month, .day], from: now)
        comps.hour = task.hour
        comps.minute = task.minute
        comps.second = 0
        guard let fireToday = cal.date(from: comps) else { return false }
        if let wd = task.weekday {
            let today = cal.component(.weekday, from: now)
            guard today == wd else { return false }
        }
        guard now >= fireToday else { return false }
        if let last = task.lastRun, last >= fireToday { return false }
        return true
    }

    /// 是否到点该发火:当前时间 >= 今天的 HH:mm,且 lastRun 不是今天(或 lastRun 早于今天的触发点)。
    private func isDue(_ task: ScheduledTask, now: Date, calendar cal: Calendar) -> Bool {
        Self.isTaskDue(task, now: now, calendar: cal)
    }

    /// 真正发火:用任务的 prompt + mode 新建会话并发送;更新 lastRun;纳入 AgentRunStore 追踪;发本地通知。
    /// 简报任务(`morningBriefing`)需异步组装(读日历是 async),故整段发送放进 `Task`。
    /// Agent 任务(`agentTask`)走独立的后台执行管线并由 `AgentRunExecutor` 托管真实 `Task`。
    @discardableResult
    private func fire(_ task: ScheduledTask, now: Date, isManualTestRun: Bool) -> AgentRun? {
        // 任务可能来自 iCloud 同步(本机从未走过 add()),发火前兜底申请一次通知权限(已授权时是无感 no-op)。
        ensureNotificationPermission()
        // 先标记 lastRun,避免同一分钟内定时器再次触发重复发(即便发送失败也算「今天已尝试」)。
        if let idx = tasks.firstIndex(where: { $0.id == task.id }) {
            tasks[idx].lastRun = now
            persist()
        }

        if task.kind == .agentTask {
            return fireAgentTask(task, now: now, isManualTestRun: isManualTestRun)
        }

        let displayTitle = task.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? (task.isBriefing ? "晨间简报" : "定时提问")
            : task.title.trimmingCharacters(in: .whitespacesAndNewlines)

        var tags = ["定时任务", task.isBriefing ? "晨间简报" : "普通提问"]
        if isManualTestRun { tags.append("立即试跑") }
        var meta: [String: String] = [
            "taskID": task.id.uuidString,
            "taskKind": task.kind.rawValue,
            "trigger": isManualTestRun ? "manualTestRun" : "scheduled"
        ]
        if let modelName = task.preferredModelName, !modelName.isEmpty {
            meta["preferredModel"] = modelName
        }

        let agentRun = runStore.create(
            kind: .scheduledTask,
            title: isManualTestRun ? "\(displayTitle)（试跑）" : displayTitle,
            prompt: task.prompt,
            status: .running,
            sourceID: task.id.uuidString,
            tags: tags,
            metadata: meta,
            at: now
        )
        setLastAgentRunID(task.id, runID: agentRun.id)
        if isManualTestRun {
            runningTestTaskIDs.insert(task.id)
        }

        let vm = viewModel
        Task { @MainActor [weak self] in
            defer {
                if isManualTestRun {
                    self?.runningTestTaskIDs.remove(task.id)
                }
            }
            let promptText: String
            switch task.kind {
            case .morningBriefing:
                _ = self?.runStore.appendStep(to: agentRun.id, title: "组装晨间简报上下文", status: .running)
                promptText = await Self.buildBriefingPrompt(task: task)
            case .plainPrompt, .agentTask:
                // [增量记忆] 固定 prompt 后附「上次运行回顾」,引导只报新增与变化。
                let base = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                if base.isEmpty {
                    promptText = ""
                } else if let inc = task.incrementalPromptBlock {
                    promptText = base + "\n\n" + inc
                } else {
                    promptText = base
                }
            }
            if let vm, !promptText.isEmpty {
                // 新建该模式会话 → 填 prompt → 走既有发送流程。
                vm.newConversation(mode: task.mode)
                // 晨报会话登记:回答完成后由 WidgetBridge 提取要点发布到 iOS 桌面小组件。
                if task.kind == .morningBriefing {
                    WidgetBridge.pendingBriefingConversationID = vm.selectedConversationID
                }
                vm.prompt = promptText
                vm.send()
                _ = self?.runStore.appendStep(
                    to: agentRun.id,
                    AgentRun.Step(
                        title: "已派发对话会话",
                        detail: "模式：\(task.mode.rawValue)",
                        status: .done,
                        resultSummary: "已提交至对话管线等待回复"
                    )
                )
                // [增量记忆] 登记结果采收:回答落盘后(下个巡检 tick)把答案摘要写回任务并完结 AgentRun。
                if let self, let convID = vm.selectedConversationID {
                    self.pendingDigestHarvests[convID] = task.id
                    self.pendingConversationAgentRuns[convID] = agentRun.id
                }
            } else {
                self?.runStore.transition(
                    agentRun.id,
                    to: .failed,
                    reason: promptText.isEmpty ? "任务指令为空，未触发" : "未绑定主窗口 ViewModel"
                )
            }
        }

        notify(task: task)
        return agentRun
    }

    // MARK: - 晨间简报组装

    /// 把今日日程 + 长期关注点 + 订阅话题拼成一份简报 prompt。各部分缺失时优雅跳过。
    /// 纯组装,不直接调模型 —— 拼好后交给 `vm.send()` 走既有发送流程。
    static func buildBriefingPrompt(task: ScheduledTask) async -> String {
        var sections: [String] = []

        // 1) 今日日程(读系统日历;未授权/无日程则跳过)。
        #if canImport(EventKit)
        let events = await EventKitService.shared.listEvents(daysAhead: 1, limit: 20)
        if !events.isEmpty {
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_CN")
            df.dateFormat = "HH:mm"
            let lines = events.map { e -> String in
                let t = e.start.map { df.string(from: $0) } ?? "全天"
                let loc = (e.location?.isEmpty == false) ? " @ \(e.location!)" : ""
                return "- \(t) \(e.title)\(loc)"
            }
            sections.append("【今日日程】\n" + lines.joined(separator: "\n"))
        }
        #endif

        // 2) 长期关注点 / 偏好(来自跨会话沉淀的记忆)。
        let mem = MemoryStore.shared.items.prefix(12).map { "- " + $0.text }
        if !mem.isEmpty {
            sections.append("【我的长期关注点 / 偏好】\n" + mem.joined(separator: "\n"))
        }

        // 3) 订阅话题。
        let topics = task.briefingTopics
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if !topics.isEmpty {
            sections.append("【我订阅的话题(请逐条简报最新进展)】\n"
                + topics.map { "- " + $0 }.joined(separator: "\n"))
        }

        // 4) 用户的额外指示(可选)。
        let extra = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty {
            sections.append("【额外指示】\n" + extra)
        }

        // 5) [增量记忆] 上次简报回顾:订阅话题只报新增与变化,不重复昨天已讲过的。
        if let inc = task.incrementalPromptBlock {
            sections.append(inc)
        }

        let context = sections.isEmpty
            ? "(暂无日程 / 关注点 / 话题数据)"
            : sections.joined(separator: "\n\n")

        return """
        你是我的私人晨间助理。请基于下面的资料,给我写一份简短、可执行的「今日晨报」:
        1. 先用一句话概括今天的重点;
        2. 若有日程,按时间梳理并提醒可能的冲突或需提前准备的事项;
        3. 若有订阅话题,逐条给最新进展 / 值得关注的点(可联网核实);
        4. 结尾给 1-3 条今天的小建议。
        语气简洁友好,用中文,控制在合理篇幅,不要复述原始资料。

        ===== 今日资料 =====
        \(context)
        """
    }

    // MARK: - Agent 任务执行

    /// 一次 Agent 运行收集到的全部产物(在后台流式循环里累积,完成后整体带回主线程归档)。
    struct AgentRunResult: Sendable {
        var text = ""
        var reasoning = ""
        var toolSteps: [ToolStep] = []
        var sources: [SourceRef] = []
        var inputTokens = 0
        var outputTokens = 0
        var cachedInputTokens = 0
        var error: String? = nil
    }

    /// 按任务级首选模型配置解析 Provider：优先 `task.preferredProviderID`，再优先非 CLI，最后兜底任意启用项。
    static func selectProvider(for task: ScheduledTask, from providers: [ProviderConfig]) -> ProviderConfig? {
        if let preferredID = task.preferredProviderID,
           let matched = providers.first(where: { $0.id == preferredID && $0.enabled }) {
            return matched
        }
        if let chair = providers.first(where: { $0.isChair && $0.enabled && !$0.kind.isCLI }) {
            return chair
        }
        return providers.first(where: { $0.enabled && !$0.kind.isCLI })
            ?? providers.first(where: \.enabled)
    }

    /// 到点执行一个 Agent 任务:按任务勾选的工具组装工具集,通过 `AgentRunExecutor` 在后台跑「深入模式」工具循环,
    /// 支持失败自动重试(`maxRetries`)、费用上限拦截(`maxCostUSD`)、以及运行中心真暂停/真取消;
    /// 结果落成一个新会话 + AgentRun 全生命周期留痕 + 本地通知。
    @discardableResult
    private func fireAgentTask(_ task: ScheduledTask, now: Date, isManualTestRun: Bool) -> AgentRun? {
        let taskID = task.id
        let taskTitle = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = taskTitle.isEmpty ? "Agent 任务" : taskTitle
        let promptText = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)

        var tags = ["定时任务", "Agent"]
        if isManualTestRun { tags.append("立即试跑") }
        var meta: [String: String] = [
            "taskID": taskID.uuidString,
            "taskKind": task.kind.rawValue,
            "trigger": isManualTestRun ? "manualTestRun" : "scheduled",
            "maxRetries": "\(task.maxRetries)"
        ]
        if let cap = task.maxCostUSD {
            meta["maxCostUSD"] = String(format: "%.4f", cap)
        }

        let agentRun = runStore.create(
            kind: .scheduledTask,
            title: isManualTestRun ? "\(displayTitle)（试跑）" : displayTitle,
            prompt: promptText,
            status: .queued,
            sourceID: taskID.uuidString,
            tags: tags,
            metadata: meta,
            at: now
        )
        setLastAgentRunID(taskID, runID: agentRun.id)

        guard !promptText.isEmpty else {
            setRunResult(taskID, status: .failure, summary: "任务没有填写指令,无法执行")
            runStore.transition(agentRun.id, to: .failed, reason: "任务没有填写指令,无法执行")
            notifyAgentResult(taskTitle: displayTitle, success: false,
                              summary: "任务没有填写指令,请编辑任务补上要做的事", conversationID: nil)
            return agentRun
        }
        // [增量记忆] 目标后附「上次运行回顾」,Agent 聚焦上次之后的新增与变化。
        let fullPrompt = task.incrementalPromptBlock.map { promptText + "\n\n" + $0 } ?? promptText
        let providers = viewModel?.providers ?? ProviderConfigStore.load()
        guard let provider = Self.selectProvider(for: task, from: providers) else {
            setRunResult(taskID, status: .failure, summary: "没有可用的模型(请先启用一个 Provider)")
            runStore.transition(agentRun.id, to: .failed, reason: "没有可用的模型(请先启用一个 Provider)")
            notifyAgentResult(taskTitle: displayTitle, success: false,
                              summary: "没有可用的模型,请先在设置里启用一个 Provider", conversationID: nil)
            return agentRun
        }

        // 主线程只做轻量快照:API key / 联网会话 / MCP server 配置 / 工具集。
        let apiKey = provider.kind.isCLI ? "" : ((try? KeychainStore.load(id: provider.id)) ?? "")
        let webSession: WebSearchSession? = task.agentWebSearch
            ? WebSearchSession.makeIfReady(userToggle: true) : nil
        let mcpServers: [MCPServerConfig] = task.agentMCP ? (viewModel?.mcpStore.enabledServers ?? []) : []
        let baseTools = ToolCatalog.enabledTools(
            webSearch: webSession,
            deviceTools: task.agentDeviceTools,
            extraToolNames: [])
        let deep = task.agentDeepMode
        let providerSnapshot = provider
        let maxRetries = task.maxRetries
        let maxCostUSD = task.maxCostUSD

        setRunResult(taskID, status: .running, summary: nil)
        if isManualTestRun {
            runningTestTaskIDs.insert(taskID)
        }

        _ = runExecutor.start(runID: agentRun.id) { [weak self] context in
            defer {
                if isManualTestRun {
                    self?.runningTestTaskIDs.remove(taskID)
                }
            }
            // MCP 连接(网络 / 子进程)与流式循环都是 async,await 期间不占主线程。
            try await context.checkControlPoint()
            var tools = baseTools
            var ctx = ToolContext(webSearch: webSession)
            var mcpSession: MCPSession? = nil
            if !mcpServers.isEmpty, let mcp = await MCPSession.connect(servers: mcpServers) {
                mcpSession = mcp
                tools.append(contentsOf: mcp.tools)
                ctx.mcp = mcp
            }
            defer {
                if let mcp = mcpSession {
                    Task { await mcp.closeAll() }
                }
            }

            var options = ChatOptions(
                systemPrompt: nil,
                temperature: providerSnapshot.temperature,
                maxTokens: providerSnapshot.maxTokens)
            options.tools = tools
            options.toolContext = tools.isEmpty ? nil : ctx
            options.maxToolRounds = deep ? 12 : 6
            options.agentInstruction = deep ? AppViewModel.deepAgentInstruction : nil

            let totalAttempts = max(1, maxRetries + 1)
            var finalResult = AgentRunResult()

            for attempt in 1...totalAttempts {
                try await context.checkControlPoint()
                let attemptStep = context.recordStep(
                    title: totalAttempts > 1 ? "第 \(attempt)/\(totalAttempts) 次执行（\(providerSnapshot.displayName)）" : "调用 \(providerSnapshot.displayName)",
                    detail: "模型：\(providerSnapshot.model)",
                    status: .running
                )

                let attemptResult = await Self.collectAgentRun(
                    prompt: fullPrompt,
                    provider: providerSnapshot,
                    apiKey: apiKey,
                    options: options,
                    maxCostUSD: maxCostUSD
                )
                try await context.checkControlPoint()
                finalResult = attemptResult

                let estUSD = ProviderModelCatalog.estimatedCost(
                    model: providerSnapshot.model,
                    providerKind: providerSnapshot.kind,
                    input: attemptResult.inputTokens,
                    output: attemptResult.outputTokens
                ) ?? 0
                context.recordCost(AgentRun.Cost(
                    inputTokens: attemptResult.inputTokens,
                    outputTokens: attemptResult.outputTokens,
                    cachedInputTokens: attemptResult.cachedInputTokens,
                    estimatedUSD: estUSD
                ))

                let succeeded = attemptResult.error == nil && !attemptResult.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let cpJSON = AgentRunExecutor.encodeCheckpoint([
                    "attempt": "\(attempt)",
                    "provider": providerSnapshot.displayName,
                    "model": providerSnapshot.model,
                    "preview": String(attemptResult.text.prefix(300))
                ])

                if let stepID = attemptStep?.id {
                    context.updateStep(
                        stepID: stepID,
                        status: succeeded ? .done : .error,
                        resultSummary: succeeded ? Self.oneLineSummary(attemptResult.text) : nil,
                        errorMessage: succeeded ? nil : (attemptResult.error ?? "空响应"),
                        checkpointJSON: cpJSON
                    )
                }

                if succeeded { break }
                // 费用超限不重试。
                if let err = attemptResult.error, err.contains("超出上限") { break }
                if attempt < totalAttempts {
                    _ = context.recordStep(
                        title: "准备自动重试（第 \(attempt + 1) 次）",
                        detail: "上次失败原因：\(attemptResult.error ?? "空响应")",
                        status: .done
                    )
                    try? await Task.sleep(for: .milliseconds(600))
                }
            }

            self?.archiveAgentRun(
                taskID: taskID, taskTitle: displayTitle, prompt: fullPrompt,
                provider: providerSnapshot, result: finalResult, firedAt: now)

            if let err = finalResult.error {
                throw NSError(domain: "Kown.Scheduler", code: 1, userInfo: [NSLocalizedDescriptionKey: err])
            }
            let trimmed = finalResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
            if trimmed.isEmpty {
                throw NSError(domain: "Kown.Scheduler", code: 2, userInfo: [NSLocalizedDescriptionKey: "模型返回了空响应"])
            }
            return Self.oneLineSummary(trimmed)
        }
        return agentRun
    }

    /// 在后台 executor 跑一次带工具循环的流式调用,把文本 / 思考 / 工具步骤 / 来源 / 用量全部收集回来。
    /// 支持费用上限保护(`maxCostUSD`)，超限时主动停止流并写明原因。
    nonisolated private static func collectAgentRun(
        prompt: String,
        provider: ProviderConfig,
        apiKey: String,
        options: ChatOptions,
        maxCostUSD: Double? = nil
    ) async -> AgentRunResult {
        var result = AgentRunResult()
        let client = ProviderRegistry.client(for: provider.kind)
        do {
            for try await chunk in client.stream(prompt: prompt, options: options, config: provider, apiKey: apiKey) {
                try Task.checkCancellation()
                switch chunk {
                case .text(let t):
                    // 封顶(CPU / 内存不变量):异常超长输出直接截断,避免后续归档 / 渲染被拖死。
                    if result.text.count < 400_000 { result.text += t }
                case .reasoning(let r):
                    if result.reasoning.count < 80_000 { result.reasoning += r }
                case .toolEvent:
                    break
                case .toolStep(let step):
                    // 按 id upsert:running → done/error 更新到同一步(与 ResponseState.upsertToolStep 同语义)。
                    if let idx = result.toolSteps.firstIndex(where: { $0.id == step.id }) {
                        result.toolSteps[idx] = step
                    } else {
                        result.toolSteps.append(step)
                    }
                case .sources(let refs):
                    let known = Set(result.sources.map(\.url))
                    result.sources.append(contentsOf: refs.filter { !known.contains($0.url) })
                case .usage(let input, let output, let cached):
                    result.inputTokens = max(result.inputTokens, input)
                    result.outputTokens = max(result.outputTokens, output)
                    result.cachedInputTokens = max(result.cachedInputTokens, cached)
                    if let limit = maxCostUSD, limit > 0,
                       let est = ProviderModelCatalog.estimatedCost(
                            model: provider.model,
                            providerKind: provider.kind,
                            input: result.inputTokens,
                            output: result.outputTokens
                       ),
                       est > limit {
                        result.error = AgentRunExecutionError.costBudgetExceeded(limitUSD: limit, actualUSD: est).localizedDescription
                        return result
                    }
                }
            }
        } catch is CancellationError {
            result.error = "任务已取消"
        } catch {
            result.error = error.localizedDescription
        }
        return result
    }

    /// 把一次 Agent 运行归档:建会话(含工具步骤树 / 来源 / 思考 / 用量)插进侧栏 + 落盘,
    /// 更新任务的运行状态,并发带摘要的本地通知(点开定位到该会话)。失败也走同一条路留痕。
    private func archiveAgentRun(
        taskID: UUID,
        taskTitle: String,
        prompt: String,
        provider: ProviderConfig,
        result: AgentRunResult,
        firedAt: Date
    ) {
        let pid = provider.id.uuidString
        let text = result.text.trimmingCharacters(in: .whitespacesAndNewlines)
        var responses: [String: String] = [:]
        var errors: [String: String] = [:]
        if !text.isEmpty { responses[pid] = result.text }
        if let err = result.error {
            errors[pid] = err
        } else if text.isEmpty {
            errors[pid] = "(空响应)"
        }

        let turn = Turn(
            timestamp: firedAt,
            prompt: prompt,
            systemPrompt: "",
            responses: responses,
            errors: errors,
            providerSnapshot: [pid: provider],
            panelOrder: [pid],
            sources: result.sources.isEmpty ? nil : result.sources,
            reasoningByProvider: result.reasoning.isEmpty ? nil : [pid: result.reasoning],
            tokenUsage: (result.inputTokens > 0 || result.outputTokens > 0)
                ? [pid: TurnTokenUsage(input: result.inputTokens, output: result.outputTokens,
                                       cachedInput: result.cachedInputTokens)]
                : nil,
            toolSteps: result.toolSteps.isEmpty ? nil : result.toolSteps
        )

        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd"
        var conv = Conversation(
            title: "\(taskTitle) \(df.string(from: firedAt))",
            mode: .direct,
            turns: [turn]
        )
        conv.updatedAt = Date()
        // 插进侧栏但不抢焦点(用户可能正在别的会话里工作);通知点开时再跳转。
        viewModel?.conversations.insert(conv, at: 0)
        ConversationStore.save(conv)

        // 记一笔用量(成本面板);UsageStore 是 @MainActor,在这里(主线程)记。
        if result.inputTokens > 0 || result.outputTokens > 0 {
            UsageStore.shared.record(
                providerKind: provider.kind,
                model: provider.model,
                inputTokens: result.inputTokens,
                outputTokens: result.outputTokens,
                cachedTokens: result.cachedInputTokens)
        }

        let success = (result.error == nil) && !text.isEmpty
        let summary = success
            ? Self.oneLineSummary(text)
            : (result.error ?? "模型返回了空响应")
        setRunResult(taskID, status: success ? .success : .failure, summary: summary)
        // [增量记忆] 成功的运行写回「完成时间 + 结果摘要(~800 字)」;失败不覆盖上次有效摘要。
        if success {
            setLastRunDigest(taskID, digest: Self.makeDigest(text), date: Date())
        }
        notifyAgentResult(taskTitle: taskTitle, success: success, summary: summary, conversationID: conv.id)
    }

    /// 更新任务的「上次运行状态 + 一句话摘要」(列表展示用)并落盘。
    private func setRunResult(_ id: UUID, status: ScheduledTask.RunStatus, summary: String?) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].lastRunStatus = status
        tasks[idx].lastRunSummary = summary
        persist()
    }

    private func setLastAgentRunID(_ id: UUID, runID: UUID) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].lastAgentRunID = runID
        persist()
    }

    // MARK: - 无 UI 后台静默执行（供快捷指令 RunScheduledTaskIntent 与自动化调用）

    struct HeadlessTaskOutcome: Sendable, Equatable {
        let taskID: UUID
        let taskTitle: String
        let succeeded: Bool
        let summary: String
        let fullOutput: String
        let agentRunID: UUID
        let conversationID: UUID?
        let attemptsUsed: Int
        let estimatedUSD: Double
    }

    struct HeadlessBatchOutcome: Sendable, Equatable {
        let executed: [HeadlessTaskOutcome]
        let summary: String
    }

    enum HeadlessRunError: Error, LocalizedError {
        case taskNotFound(String)
        case noMatchingTasks
        case noProvider

        var errorDescription: String? {
            switch self {
            case .taskNotFound(let name): return "未找到定时任务「\(name)」。"
            case .noMatchingTasks: return "当前没有需要执行的定时任务。"
            case .noProvider: return "没有可用的云端模型，请先打开 Kown 设置启用一个 Provider。"
            }
        }
    }

    /// 供 `RunScheduledTaskIntent` 调用的无 UI 静默执行入口：
    /// 不依赖 `AppViewModel`，直接读盘执行任务、记录 `AgentRunStore`、保存会话并回写增量记忆。
    static func runTaskHeadless(
        taskID: UUID? = nil,
        taskTitle: String? = nil,
        onlyDueTasks: Bool = false,
        now: Date = Date(),
        tasksOverride: [ScheduledTask]? = nil,
        providersOverride: [ProviderConfig]? = nil,
        runStore: AgentRunStore = .shared,
        persistTasks: Bool = true,
        customRunner: (@Sendable (String, ProviderConfig) async throws -> AgentRunResult)? = nil
    ) async throws -> HeadlessBatchOutcome {
        var allTasks = tasksOverride ?? ScheduledTaskStore.load()
        let providers = providersOverride ?? ProviderConfigStore.load()

        let targets: [ScheduledTask]
        if let taskID {
            guard let found = allTasks.first(where: { $0.id == taskID }) else {
                throw HeadlessRunError.taskNotFound(taskID.uuidString)
            }
            targets = [found]
        } else if let rawTitle = taskTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !rawTitle.isEmpty {
            let matched = allTasks.filter {
                $0.title.localizedCaseInsensitiveContains(rawTitle)
            }
            guard !matched.isEmpty else { throw HeadlessRunError.taskNotFound(rawTitle) }
            targets = [matched[0]]
        } else if onlyDueTasks {
            targets = allTasks.filter { $0.enabled && isTaskDue($0, now: now) }
            guard !targets.isEmpty else {
                return HeadlessBatchOutcome(executed: [], summary: "当前没有已到点待执行的定时任务。")
            }
        } else {
            let enabled = allTasks.filter(\.enabled)
            guard !enabled.isEmpty else { throw HeadlessRunError.noMatchingTasks }
            targets = enabled
        }

        var outcomes: [HeadlessTaskOutcome] = []
        for task in targets {
            let outcome = try await executeHeadlessSingleTask(
                task,
                now: now,
                providers: providers,
                runStore: runStore,
                existingRunID: nil,
                context: nil,
                persistConversation: persistTasks,
                customRunner: customRunner
            )
            outcomes.append(outcome)

            if let idx = allTasks.firstIndex(where: { $0.id == task.id }) {
                allTasks[idx].lastRun = now
                allTasks[idx].lastRunStatus = outcome.succeeded ? .success : .failure
                allTasks[idx].lastRunSummary = outcome.summary
                allTasks[idx].lastAgentRunID = outcome.agentRunID
                if outcome.succeeded && !outcome.fullOutput.isEmpty {
                    let digest = makeDigest(outcome.fullOutput)
                    allTasks[idx].lastRunDate = now
                    allTasks[idx].lastRunDigest = digest
                    var history = allTasks[idx].runDigestHistory ?? []
                    history.insert(DatedDigest(date: now, digest: digest), at: 0)
                    if history.count > ScheduledTask.maxRunDigestHistory {
                        history.removeLast(history.count - ScheduledTask.maxRunDigestHistory)
                    }
                    allTasks[idx].runDigestHistory = history
                }
            }
        }

        if persistTasks {
            ScheduledTaskStore.save(allTasks)
            runStore.flushPendingWrites()
            // 若主 app 进程存活，同步刷新内存中的任务列表。
            if tasksOverride == nil {
                SchedulerService.shared.reload()
            }
        }

        let summary: String
        if outcomes.count == 1, let only = outcomes.first {
            summary = "「\(only.taskTitle)」\(only.succeeded ? "执行完成" : "执行失败")：\(only.summary)"
        } else {
            let okCount = outcomes.filter(\.succeeded).count
            summary = "已静默执行 \(outcomes.count) 条定时任务（成功 \(okCount) 条）。"
        }
        return HeadlessBatchOutcome(executed: outcomes, summary: summary)
    }

    private static func executeHeadlessSingleTask(
        _ task: ScheduledTask,
        now: Date,
        providers: [ProviderConfig],
        runStore: AgentRunStore,
        existingRunID: UUID?,
        context: AgentRunContext?,
        persistConversation: Bool = true,
        customRunner: (@Sendable (String, ProviderConfig) async throws -> AgentRunResult)? = nil
    ) async throws -> HeadlessTaskOutcome {
        let trimmedTitle = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = trimmedTitle.isEmpty ? (task.isBriefing ? "晨间简报" : "定时任务") : trimmedTitle

        let fullPrompt: String
        switch task.kind {
        case .morningBriefing:
            fullPrompt = await buildBriefingPrompt(task: task)
        case .plainPrompt, .agentTask:
            let base = task.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            fullPrompt = task.incrementalPromptBlock.map { base + "\n\n" + $0 } ?? base
        }

        let runID: UUID
        if let existingRunID {
            runID = existingRunID
        } else {
            let created = runStore.create(
                kind: .scheduledTask,
                title: "\(displayTitle)（后台静默）",
                prompt: fullPrompt,
                status: .running,
                sourceID: task.id.uuidString,
                tags: ["定时任务", "快捷指令"],
                metadata: [
                    "taskID": task.id.uuidString,
                    "taskKind": task.kind.rawValue,
                    "trigger": "shortcutsIntent",
                    "maxRetries": "\(task.maxRetries)"
                ],
                at: now
            )
            runID = created.id
        }

        guard !fullPrompt.isEmpty else {
            if existingRunID == nil {
                runStore.transition(runID, to: .failed, reason: "任务指令为空")
            }
            return HeadlessTaskOutcome(
                taskID: task.id, taskTitle: displayTitle, succeeded: false,
                summary: "任务指令为空", fullOutput: "", agentRunID: runID,
                conversationID: nil, attemptsUsed: 0, estimatedUSD: 0
            )
        }

        guard let provider = selectProvider(for: task, from: providers) else {
            if existingRunID == nil {
                runStore.transition(runID, to: .failed, reason: HeadlessRunError.noProvider.localizedDescription)
            }
            throw HeadlessRunError.noProvider
        }

        let apiKey = (customRunner != nil || provider.kind.isCLI)
            ? ""
            : ((try? KeychainStore.load(id: provider.id)) ?? "")

        let totalAttempts = max(1, task.maxRetries + 1)
        var lastResult = AgentRunResult()
        var attemptsUsed = 0
        var totalEstimatedUSD: Double = 0

        for attempt in 1...totalAttempts {
            if let context { try await context.checkControlPoint() }
            attemptsUsed = attempt
            let step = runStore.appendStep(
                to: runID,
                title: totalAttempts > 1 ? "静默执行第 \(attempt)/\(totalAttempts) 次" : "静默调用 \(provider.displayName)",
                detail: "模型：\(provider.model)",
                status: .running
            )

            let attemptResult: AgentRunResult
            if let customRunner {
                do {
                    attemptResult = try await customRunner(fullPrompt, provider)
                } catch {
                    var failed = AgentRunResult()
                    failed.error = error.localizedDescription
                    attemptResult = failed
                }
            } else {
                var options = ChatOptions(
                    systemPrompt: nil,
                    temperature: provider.temperature ?? 0.3,
                    maxTokens: provider.maxTokens ?? 2048
                )
                if task.isAgent {
                    let webSession: WebSearchSession? = task.agentWebSearch
                        ? WebSearchSession.makeIfReady(userToggle: true) : nil
                    let tools = ToolCatalog.enabledTools(
                        webSearch: webSession,
                        deviceTools: task.agentDeviceTools,
                        extraToolNames: []
                    )
                    options.tools = tools
                    options.toolContext = tools.isEmpty ? nil : ToolContext(webSearch: webSession)
                    options.maxToolRounds = task.agentDeepMode ? 12 : 6
                    options.agentInstruction = task.agentDeepMode ? AppViewModel.deepAgentInstruction : nil
                }
                attemptResult = await collectAgentRun(
                    prompt: fullPrompt,
                    provider: provider,
                    apiKey: apiKey,
                    options: options,
                    maxCostUSD: task.maxCostUSD
                )
            }

            lastResult = attemptResult
            let estUSD = ProviderModelCatalog.estimatedCost(
                model: provider.model,
                providerKind: provider.kind,
                input: attemptResult.inputTokens,
                output: attemptResult.outputTokens
            ) ?? 0
            totalEstimatedUSD = estUSD
            runStore.setCost(runID: runID, cost: AgentRun.Cost(
                inputTokens: attemptResult.inputTokens,
                outputTokens: attemptResult.outputTokens,
                cachedInputTokens: attemptResult.cachedInputTokens,
                estimatedUSD: estUSD
            ))

            if let cap = task.maxCostUSD, cap > 0, estUSD > cap, lastResult.error == nil {
                lastResult.error = AgentRunExecutionError.costBudgetExceeded(limitUSD: cap, actualUSD: estUSD).localizedDescription
            }

            let trimmed = lastResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let ok = lastResult.error == nil && !trimmed.isEmpty
            if let stepID = step?.id {
                runStore.updateStep(
                    runID: runID,
                    stepID: stepID,
                    status: ok ? .done : .error,
                    resultSummary: ok ? oneLineSummary(trimmed) : nil,
                    errorMessage: ok ? nil : (lastResult.error ?? "空响应")
                )
            }
            if ok { break }
            if let err = lastResult.error, err.contains("超出上限") { break }
        }

        let cleanText = lastResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let succeeded = lastResult.error == nil && !cleanText.isEmpty
        let summary = succeeded ? oneLineSummary(cleanText) : (lastResult.error ?? "模型返回了空响应")

        var savedConvID: UUID? = nil
        if persistConversation {
            let pid = provider.id.uuidString
            let turn = Turn(
                timestamp: now,
                prompt: fullPrompt,
                systemPrompt: "",
                responses: cleanText.isEmpty ? [:] : [pid: cleanText],
                errors: succeeded ? [:] : [pid: summary],
                providerSnapshot: [pid: provider],
                panelOrder: [pid],
                sources: lastResult.sources.isEmpty ? nil : lastResult.sources,
                reasoningByProvider: lastResult.reasoning.isEmpty ? nil : [pid: lastResult.reasoning],
                tokenUsage: (lastResult.inputTokens > 0 || lastResult.outputTokens > 0)
                    ? [pid: TurnTokenUsage(input: lastResult.inputTokens, output: lastResult.outputTokens, cachedInput: lastResult.cachedInputTokens)]
                    : nil,
                toolSteps: lastResult.toolSteps.isEmpty ? nil : lastResult.toolSteps
            )
            let df = DateFormatter()
            df.locale = Locale(identifier: "zh_CN")
            df.dateFormat = "yyyy-MM-dd"
            var conv = Conversation(title: "\(displayTitle) \(df.string(from: now))", mode: .direct, turns: [turn])
            conv.updatedAt = Date()
            ConversationStore.save(conv)
            savedConvID = conv.id
        }

        if existingRunID == nil {
            runStore.transition(runID, to: succeeded ? .succeeded : .failed, reason: summary)
        }

        return HeadlessTaskOutcome(
            taskID: task.id,
            taskTitle: displayTitle,
            succeeded: succeeded,
            summary: summary,
            fullOutput: cleanText,
            agentRunID: runID,
            conversationID: savedConvID,
            attemptsUsed: attemptsUsed,
            estimatedUSD: totalEstimatedUSD
        )
    }

    private func applyHeadlessOutcome(_ outcome: HeadlessTaskOutcome) {
        setRunResult(outcome.taskID, status: outcome.succeeded ? .success : .failure, summary: outcome.summary)
        setLastAgentRunID(outcome.taskID, runID: outcome.agentRunID)
        if outcome.succeeded && !outcome.fullOutput.isEmpty {
            setLastRunDigest(outcome.taskID, digest: Self.makeDigest(outcome.fullOutput), date: Date())
        }
    }

    // MARK: - 增量记忆(结果摘要写回 + 采收)

    /// 写回一次运行的「完成时间 + 结果摘要」(增量模式下注入下次运行)并落盘。
    /// [趋势洞察] 同时把 (时间, 摘要) 追到历史序列(最新在前,封顶 `maxRunDigestHistory` 条),
    /// 供 `TrendDigestService` 产出走势报告。空摘要不入历史(失败轮已在上游被挡)。
    private func setLastRunDigest(_ id: UUID, digest: String, date: Date) {
        guard let idx = tasks.firstIndex(where: { $0.id == id }) else { return }
        tasks[idx].lastRunDate = date
        tasks[idx].lastRunDigest = digest
        let trimmed = digest.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmed.isEmpty {
            var history = tasks[idx].runDigestHistory ?? []
            history.insert(DatedDigest(date: date, digest: digest), at: 0)
            if history.count > ScheduledTask.maxRunDigestHistory {
                history.removeLast(history.count - ScheduledTask.maxRunDigestHistory)
            }
            tasks[idx].runDigestHistory = history
        }
        persist()
    }

    /// 采收普通 / 简报任务的运行结果:发火时登记的会话一旦落盘了第一轮,
    /// 就把最佳答案截成摘要写回任务。失败轮(没有任何答案文本)不覆盖上次有效摘要。
    private func harvestPendingDigests() {
        guard !pendingDigestHarvests.isEmpty, let vm = viewModel else { return }
        for (convID, taskID) in pendingDigestHarvests {
            guard let conv = vm.conversations.first(where: { $0.id == convID }) else {
                pendingDigestHarvests.removeValue(forKey: convID)   // 会话被删 → 放弃采收
                pendingConversationAgentRuns.removeValue(forKey: convID)
                continue
            }
            // 任务发火时新建的会话,第一轮即任务结果;还没落盘说明仍在跑,下个 tick 再看。
            guard let turn = conv.turns.first else { continue }
            pendingDigestHarvests.removeValue(forKey: convID)
            let linkedRunID = pendingConversationAgentRuns.removeValue(forKey: convID)
            let answer = Self.bestAnswerText(turn)
            if let linkedRunID {
                if answer.isEmpty {
                    runStore.transition(linkedRunID, to: .failed, reason: "未收到有效回答")
                } else {
                    runStore.transition(linkedRunID, to: .succeeded, reason: Self.oneLineSummary(answer))
                }
            }
            guard !answer.isEmpty else { continue }
            setLastRunDigest(taskID, digest: Self.makeDigest(answer), date: turn.timestamp)
        }
    }

    /// 一轮的最佳答案文本:主持人综合 > 总结列 > 第一个非空回答。全空(失败轮)返回 ""。
    private static func bestAnswerText(_ turn: Turn) -> String {
        if let s = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        if let s = turn.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        for key in turn.panelOrder {
            if let t = turn.responses[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !t.isEmpty {
                return t
            }
        }
        return ""
    }

    /// 把运行结果截成可注入的摘要:保留段落结构,截断到约 `maxChars` 字。
    nonisolated static func makeDigest(_ text: String, maxChars: Int = 800) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.count > maxChars else { return t }
        return String(t.prefix(maxChars)) + "…"
    }

    /// 把多行回答压成一行摘要(通知正文 / 列表用):合并空白、去掉常见 Markdown 记号、截断到 100 字。
    nonisolated static func oneLineSummary(_ text: String) -> String {
        let collapsed = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
            .replacingOccurrences(of: "#", with: "")
            .replacingOccurrences(of: "**", with: "")
            .trimmingCharacters(in: .whitespaces)
        return collapsed.count > 100 ? String(collapsed.prefix(100)) + "…" : collapsed
    }

    /// 发 Agent 任务的结果通知:正文带一句结果摘要;userInfo 带会话 ID,点开跳转到该会话。
    private func notifyAgentResult(taskTitle: String, success: Bool, summary: String, conversationID: UUID?) {
        let content = UNMutableNotificationContent()
        content.title = success ? "Agent 任务完成" : "Agent 任务失败"
        let line = summary.isEmpty ? (success ? "已生成结果" : "运行失败") : summary
        content.body = "「\(taskTitle)」\(line)"
        content.sound = .default
        if let id = conversationID {
            content.userInfo = [SchedulerNotificationDelegate.conversationIDKey: id.uuidString]
        }
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }

    /// 通知点开后跳转到结果会话(由 `SchedulerNotificationDelegate` 调用)。
    func openConversationFromNotification(_ id: UUID) {
        guard let vm = viewModel, vm.conversations.contains(where: { $0.id == id }) else { return }
        vm.selectConversation(id)
        #if os(macOS)
        NSApp.activate(ignoringOtherApps: true)
        #endif
    }

    // MARK: - 本地通知

    /// 首次需要时申请通知权限(惰性,跨平台)。
    func ensureNotificationPermission() {
        guard !permissionAsked else { return }
        permissionAsked = true
        // @Sendable:本类是 @MainActor,裸闭包会继承隔离,通知中心在后台队列回调时会执行器断言崩溃。
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { @Sendable _, _ in }
    }

    /// 发一条本地通知,告知该定时任务已触发。
    private func notify(task: ScheduledTask) {
        let content = UNMutableNotificationContent()
        content.title = task.isBriefing ? "晨间简报已生成" : "定时任务已触发"
        let name = task.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if task.isBriefing {
            content.body = name.isEmpty
                ? "今日晨报已为你准备好(\(task.timeText))"
                : "「\(name)」已生成(\(task.timeText))"
        } else {
            content.body = name.isEmpty
                ? "已自动发送一条定时提问(\(task.timeText))"
                : "「\(name)」已自动发送(\(task.timeText))"
        }
        content.sound = .default
        let req = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(req) { _ in }
    }
}

/// 本地通知的点按路由:Agent 任务结果通知 userInfo 里带会话 ID,点开后跳转到该会话。
/// 同时让通知在 app 前台时也能以横幅形式展示(否则前台默认不显示)。
final class SchedulerNotificationDelegate: NSObject, UNUserNotificationCenterDelegate, @unchecked Sendable {
    // 无任何可变状态(@unchecked Sendable 安全):跳转逻辑全部 hop 回 MainActor 执行。
    static let shared = SchedulerNotificationDelegate()
    /// 通知 userInfo 里携带目标会话 ID 的 key。
    static let conversationIDKey = "kownConversationID"

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        let idString = response.notification.request.content
            .userInfo[Self.conversationIDKey] as? String
        if let idString, let id = UUID(uuidString: idString) {
            Task { @MainActor in
                SchedulerService.shared.openConversationFromNotification(id)
            }
        }
        completionHandler()
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
