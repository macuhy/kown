import Foundation
import Observation
import UserNotifications
#if os(iOS)
import BackgroundTasks
#endif

/// Swift 6 StrictConcurrency 兼容盒：仅用于把系统回调传入的非 Sendable 句柄（如 `BGAppRefreshTask`）
/// 立即单向交接给 `@MainActor`，不在并发上下文间共享可变状态。
private struct UncheckedSendableBox<Value>: @unchecked Sendable {
    let value: Value
}

/// iOS 后台定时任务调度桥接引擎（基于 `BackgroundTasks` 框架）。
///
/// 职责：
/// 1. 声明后台刷新标识 `com.xiaobo.kown.scheduler.refresh`；
/// 2. 根据已启用的 `ScheduledTask` 列表自动计算最优 `earliestBeginDate` 并提交 `BGAppRefreshTaskRequest`；
/// 3. 系统后台唤醒后在低功耗、有界超时约束内静默执行到期简报/定时任务，推送本地通知并刷新桌面小组件快照；
/// 4. macOS 下提供轻量、空安全的兼容 API（仍支持时间窗口规划与无 UI 后台刷新自检，不依赖 `BackgroundTasks`）。
@Observable
@MainActor
final class BackgroundSchedulerBridge {
    static let shared = BackgroundSchedulerBridge()

    /// Info.plist `BGTaskSchedulerPermittedIdentifiers` 需声明的后台刷新任务标识。
    nonisolated static let refreshTaskIdentifier = "com.xiaobo.kown.scheduler.refresh"

    // MARK: - 策略与结果模型

    /// 后台刷新调度窗口与低功耗有界执行策略（纯值类型，方便单元测试覆盖）。
    struct SchedulePolicy: Equatable, Sendable {
        /// 距当前时刻的最短提前量（秒），防止向 `BGAppRefreshTaskRequest` 提交已过期的 `earliestBeginDate`。
        var minimumLeadInterval: TimeInterval
        /// 低功耗模式下的最短唤醒间隔下限（秒），减少频繁唤醒耗电。
        var lowPowerModeLeadFloor: TimeInterval
        /// 最大前瞻调度窗口（秒），默认 7 天（覆盖每周周期任务）。
        var maxLookaheadInterval: TimeInterval
        /// 单次后台唤醒允许的最大执行时长（秒；iOS `BGAppRefreshTask` 总预算约 30s，留 5s 收尾余量）。
        var executionTimeoutSeconds: TimeInterval
        /// 低功耗模式下收紧的单次执行超时（秒）。
        var lowPowerTimeoutSeconds: TimeInterval
        /// 单次后台唤醒最多串行执行的到期任务数（有界保护）。
        var maxTasksPerWakeup: Int

        init(
            minimumLeadInterval: TimeInterval = 60,
            lowPowerModeLeadFloor: TimeInterval = 15 * 60,
            maxLookaheadInterval: TimeInterval = 7 * 86_400,
            executionTimeoutSeconds: TimeInterval = 25,
            lowPowerTimeoutSeconds: TimeInterval = 18,
            maxTasksPerWakeup: Int = 2
        ) {
            self.minimumLeadInterval = max(1, minimumLeadInterval)
            self.lowPowerModeLeadFloor = max(self.minimumLeadInterval, lowPowerModeLeadFloor)
            self.maxLookaheadInterval = max(self.lowPowerModeLeadFloor, maxLookaheadInterval)
            self.executionTimeoutSeconds = max(1, executionTimeoutSeconds)
            self.lowPowerTimeoutSeconds = max(1, min(self.executionTimeoutSeconds, lowPowerTimeoutSeconds))
            self.maxTasksPerWakeup = max(1, maxTasksPerWakeup)
        }

        static let `default` = SchedulePolicy()
    }

    /// 根据当前任务列表计算出的后台唤醒计划。
    struct SchedulePlan: Equatable, Sendable {
        /// 建议提交给 `BGAppRefreshTaskRequest.earliestBeginDate` 的最佳唤醒时刻；无待调度任务时为 `nil`。
        let earliestBeginDate: Date?
        /// 当前已经到点且尚未执行的任务（按晨间简报优先、计划时刻由早到晚排序）。
        let dueTasks: [ScheduledTask]
        /// 下一个最早触发的任务（若存在到期任务则指向最优先的到期任务）。
        let nextUpcomingTask: ScheduledTask?
        /// `nextUpcomingTask` 原始理论触发时刻（未叠加 `minimumLeadInterval` 钳制）。
        let nextUpcomingFireDate: Date?
        /// 本次唤醒受电量模式约束后的实际任务数上限。
        let effectiveMaxTasks: Int
        /// 本次唤醒受电量模式约束后的实际超时上限（秒）。
        let effectiveTimeoutSeconds: TimeInterval
        /// 是否处于低功耗约束。
        let isLowPowerMode: Bool
    }

    /// 调度提交状态。
    enum SubmissionResult: Equatable, Sendable {
        case scheduled(Date)
        case cancelledNoTasks
        case unsupportedPlatform(plannedDate: Date?)
        case failed(String)
    }

    /// 单次后台唤醒执行摘要。
    struct RefreshReport: Equatable, Sendable {
        let startedAt: Date
        let finishedAt: Date
        let executedCount: Int
        let succeededCount: Int
        let failedCount: Int
        let briefingSnapshotsRefreshed: Int
        let notificationsPosted: Int
        let timedOut: Bool
        let nextScheduledDate: Date?

        var completedWithoutTimeout: Bool {
            !timedOut && (executedCount == 0 || succeededCount > 0)
        }
    }

    // MARK: - 可观测诊断状态

    private(set) var isRegistered: Bool = false
    private(set) var lastPlan: SchedulePlan?
    private(set) var lastSubmission: SubmissionResult?
    private(set) var lastRefreshReport: RefreshReport?

    private init() {}

    // MARK: - 纯时间窗口计算（跨平台、无副作用、可供纯单测直接验证）

    /// 计算单个任务在 `now` 之后的理论触发时间：
    /// - 禁用任务返回 `nil`；
    /// - 一次性任务（`repeatsDaily == false`）若已运行过（`lastRun != nil`）返回 `nil`；
    /// - 若任务当前已到点且未跑过（`SchedulerService.isTaskDue`），返回今天对应的计划触发点（`<= now`）；
    /// - 否则返回下一次尚未到达的触发时刻（今天稍后、明天或下个目标星期几）。
    nonisolated static func nextFireDate(
        for task: ScheduledTask,
        now: Date,
        calendar: Calendar = .current
    ) -> Date? {
        guard task.enabled else { return nil }

        let safeHour = min(max(0, task.hour), 23)
        let safeMinute = min(max(0, task.minute), 59)

        let todayStart = calendar.startOfDay(for: now)
        var todayComps = calendar.dateComponents([.year, .month, .day], from: todayStart)
        todayComps.hour = safeHour
        todayComps.minute = safeMinute
        todayComps.second = 0
        guard let todayFire = calendar.date(from: todayComps) else { return nil }

        let alreadyRanToday: Bool = {
            guard let last = task.lastRun else { return false }
            return last >= todayFire
        }()

        // 一次性任务跑过即结束，不再预约未来唤醒。
        if !task.repeatsDaily, task.lastRun != nil {
            return nil
        }

        if let targetWeekday = task.weekday, (1...7).contains(targetWeekday) {
            let currentWeekday = calendar.component(.weekday, from: now)
            if currentWeekday == targetWeekday {
                if !alreadyRanToday {
                    return todayFire
                }
                guard task.repeatsDaily else { return nil }
                return dateByAddingDays(7, from: todayStart, hour: safeHour, minute: safeMinute, calendar: calendar)
            }
            let delta = (targetWeekday - currentWeekday + 7) % 7
            let daysAhead = delta == 0 ? 7 : delta
            return dateByAddingDays(daysAhead, from: todayStart, hour: safeHour, minute: safeMinute, calendar: calendar)
        }

        // 每日任务
        if !alreadyRanToday {
            return todayFire
        }
        guard task.repeatsDaily else { return nil }
        return dateByAddingDays(1, from: todayStart, hour: safeHour, minute: safeMinute, calendar: calendar)
    }

    /// 纯跨线程「是否到点」判定（与 `SchedulerService.isTaskDue` 语义完全一致，但 `nonisolated` 方便并发调度与纯单测）。
    nonisolated static func isTaskDue(
        _ task: ScheduledTask,
        now: Date,
        calendar cal: Calendar = .current
    ) -> Bool {
        guard task.enabled else { return false }
        var comps = cal.dateComponents([.year, .month, .day], from: now)
        comps.hour = min(max(0, task.hour), 23)
        comps.minute = min(max(0, task.minute), 59)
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

    /// 按任务列表、当前时间、电量模式与策略计算最佳后台唤醒计划与 `earliestBeginDate`。
    nonisolated static func computeSchedulePlan(
        tasks: [ScheduledTask],
        now: Date = Date(),
        calendar: Calendar = .current,
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        policy: SchedulePolicy = .default
    ) -> SchedulePlan {
        let effectiveMaxTasks = isLowPowerMode ? 1 : policy.maxTasksPerWakeup
        let effectiveTimeout = isLowPowerMode ? policy.lowPowerTimeoutSeconds : policy.executionTimeoutSeconds

        let enabledTasks = tasks.filter(\.enabled)
        guard !enabledTasks.isEmpty else {
            return SchedulePlan(
                earliestBeginDate: nil,
                dueTasks: [],
                nextUpcomingTask: nil,
                nextUpcomingFireDate: nil,
                effectiveMaxTasks: effectiveMaxTasks,
                effectiveTimeoutSeconds: effectiveTimeout,
                isLowPowerMode: isLowPowerMode
            )
        }

        var scheduledCandidates: [(task: ScheduledTask, fireDate: Date)] = []
        var dueList: [(task: ScheduledTask, fireDate: Date)] = []

        for task in enabledTasks {
            guard let fireDate = nextFireDate(for: task, now: now, calendar: calendar) else { continue }
            scheduledCandidates.append((task, fireDate))
            if isTaskDue(task, now: now, calendar: calendar) {
                dueList.append((task, fireDate))
            }
        }

        // 到期任务排序：晨间简报优先，其次按计划时刻从早到晚，最后按标题稳定排序。
        dueList.sort { lhs, rhs in
            if lhs.task.isBriefing != rhs.task.isBriefing {
                return lhs.task.isBriefing && !rhs.task.isBriefing
            }
            if lhs.fireDate != rhs.fireDate {
                return lhs.fireDate < rhs.fireDate
            }
            return lhs.task.title < rhs.task.title
        }

        // 下一次唤醒候选排序：最早触发时刻优先，同时刻时简报优先。
        scheduledCandidates.sort { lhs, rhs in
            if lhs.fireDate != rhs.fireDate {
                return lhs.fireDate < rhs.fireDate
            }
            if lhs.task.isBriefing != rhs.task.isBriefing {
                return lhs.task.isBriefing && !rhs.task.isBriefing
            }
            return lhs.task.title < rhs.task.title
        }

        guard let earliest = scheduledCandidates.first else {
            return SchedulePlan(
                earliestBeginDate: nil,
                dueTasks: dueList.map(\.task),
                nextUpcomingTask: nil,
                nextUpcomingFireDate: nil,
                effectiveMaxTasks: effectiveMaxTasks,
                effectiveTimeoutSeconds: effectiveTimeout,
                isLowPowerMode: isLowPowerMode
            )
        }

        let leadFloor = isLowPowerMode
            ? max(policy.minimumLeadInterval, policy.lowPowerModeLeadFloor)
            : policy.minimumLeadInterval
        let minAllowed = now.addingTimeInterval(leadFloor)
        let maxAllowed = now.addingTimeInterval(policy.maxLookaheadInterval)
        let clamped = min(max(earliest.fireDate, minAllowed), maxAllowed)

        return SchedulePlan(
            earliestBeginDate: clamped,
            dueTasks: dueList.map(\.task),
            nextUpcomingTask: earliest.task,
            nextUpcomingFireDate: earliest.fireDate,
            effectiveMaxTasks: effectiveMaxTasks,
            effectiveTimeoutSeconds: effectiveTimeout,
            isLowPowerMode: isLowPowerMode
        )
    }

    private nonisolated static func dateByAddingDays(
        _ days: Int,
        from startOfDay: Date,
        hour: Int,
        minute: Int,
        calendar: Calendar
    ) -> Date? {
        guard let targetDay = calendar.date(byAdding: .day, value: days, to: startOfDay) else { return nil }
        var comps = calendar.dateComponents([.year, .month, .day], from: targetDay)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps)
    }

    // MARK: - iOS BGTaskScheduler 注册与提交（macOS 下为空安全兼容实现）

    /// 在应用启动阶段注册后台刷新处理器（幂等调用，多次调用仅注册一次）。
    func register() {
        guard !isRegistered else { return }
        #if os(iOS)
        let ok = BGTaskScheduler.shared.register(
            forTaskWithIdentifier: Self.refreshTaskIdentifier,
            using: nil
        ) { task in
            guard let refreshTask = task as? BGAppRefreshTask else {
                task.setTaskCompleted(success: false)
                return
            }
            let boxed = UncheckedSendableBox(value: refreshTask)
            Task { @MainActor in
                BackgroundSchedulerBridge.shared.handleAppRefreshTask(boxed.value)
            }
        }
        isRegistered = ok
        #else
        isRegistered = true
        #endif
    }

    /// 取消已提交的后台刷新任务。
    func cancelPendingRefresh() {
        #if os(iOS)
        BGTaskScheduler.shared.cancel(taskRequestWithIdentifier: Self.refreshTaskIdentifier)
        #endif
        lastSubmission = .cancelledNoTasks
    }

    /// 根据任务列表计算最佳 `earliestBeginDate` 并向系统提交后台刷新请求。
    @discardableResult
    func scheduleNextRefresh(
        tasks: [ScheduledTask]? = nil,
        now: Date = Date(),
        calendar: Calendar = .current,
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        policy: SchedulePolicy = .default
    ) -> SubmissionResult {
        let sourceTasks = tasks ?? ScheduledTaskStore.load()
        let plan = Self.computeSchedulePlan(
            tasks: sourceTasks,
            now: now,
            calendar: calendar,
            isLowPowerMode: isLowPowerMode,
            policy: policy
        )
        lastPlan = plan

        guard let beginDate = plan.earliestBeginDate else {
            cancelPendingRefresh()
            return .cancelledNoTasks
        }

        #if os(iOS)
        let request = BGAppRefreshTaskRequest(identifier: Self.refreshTaskIdentifier)
        request.earliestBeginDate = beginDate
        do {
            try BGTaskScheduler.shared.submit(request)
            let result: SubmissionResult = .scheduled(beginDate)
            lastSubmission = result
            return result
        } catch {
            let result: SubmissionResult = .failed(error.localizedDescription)
            lastSubmission = result
            return result
        }
        #else
        let result: SubmissionResult = .unsupportedPlatform(plannedDate: beginDate)
        lastSubmission = result
        return result
        #endif
    }

    // MARK: - 唤醒后低功耗有界超时执行

    /// 有界超时执行到期任务、推送本地通知并刷新桌面小组件快照。
    /// 支持在单元测试中通过闭包注入无网络执行器、通知接收器和小组件快照钩子。
    @discardableResult
    func executeBackgroundRefresh(
        now: Date = Date(),
        calendar: Calendar = .current,
        tasksOverride: [ScheduledTask]? = nil,
        providersOverride: [ProviderConfig]? = nil,
        isLowPowerMode: Bool = ProcessInfo.processInfo.isLowPowerModeEnabled,
        policy: SchedulePolicy = .default,
        taskExecutor: (@Sendable (ScheduledTask) async throws -> SchedulerService.HeadlessTaskOutcome)? = nil,
        notificationPoster: (@MainActor (ScheduledTask, SchedulerService.HeadlessTaskOutcome) -> Void)? = nil,
        briefingPublisher: (@MainActor (UUID, String) -> Void)? = nil
    ) async -> RefreshReport {
        let wallStart = Date()
        let startedAt = now
        let allTasks = tasksOverride ?? ScheduledTaskStore.load()
        let plan = Self.computeSchedulePlan(
            tasks: allTasks,
            now: now,
            calendar: calendar,
            isLowPowerMode: isLowPowerMode,
            policy: policy
        )
        lastPlan = plan

        let batch = Array(plan.dueTasks.prefix(plan.effectiveMaxTasks))
        guard !batch.isEmpty else {
            let report = RefreshReport(
                startedAt: startedAt,
                finishedAt: Date(),
                executedCount: 0,
                succeededCount: 0,
                failedCount: 0,
                briefingSnapshotsRefreshed: 0,
                notificationsPosted: 0,
                timedOut: false,
                nextScheduledDate: plan.earliestBeginDate
            )
            lastRefreshReport = report
            return report
        }

        let timeoutSeconds = plan.effectiveTimeoutSeconds
        let persistTasks = (tasksOverride == nil)
        var executed = 0
        var succeeded = 0
        var failed = 0
        var refreshedWidgets = 0
        var postedNotifications = 0
        var didTimeout = false
        var executedTaskIDs = Set<UUID>()

        for task in batch {
            if Task.isCancelled {
                didTimeout = true
                break
            }
            let elapsed = Date().timeIntervalSince(wallStart)
            let remaining = timeoutSeconds - elapsed
            if remaining <= 0.05 {
                didTimeout = true
                break
            }

            let executionOutcome = await Self.runWithTimeout(seconds: remaining) {
                if let taskExecutor {
                    return try await taskExecutor(task)
                }
                let batchOutcome = try await SchedulerService.runTaskHeadless(
                    taskID: task.id,
                    onlyDueTasks: false,
                    now: now,
                    tasksOverride: tasksOverride,
                    providersOverride: providersOverride,
                    persistTasks: persistTasks
                )
                guard let single = batchOutcome.executed.first else {
                    throw SchedulerService.HeadlessRunError.noMatchingTasks
                }
                return single
            }

            switch executionOutcome {
            case .completed(let outcome):
                executed += 1
                executedTaskIDs.insert(task.id)
                if outcome.succeeded {
                    succeeded += 1
                    if task.isBriefing, !outcome.fullOutput.isEmpty {
                        let convID = outcome.conversationID ?? UUID()
                        if let briefingPublisher {
                            briefingPublisher(convID, outcome.fullOutput)
                        } else {
                            Self.publishBriefingSnapshot(conversationID: convID, markdown: outcome.fullOutput)
                        }
                        refreshedWidgets += 1
                    }
                } else {
                    failed += 1
                }
                if let notificationPoster {
                    notificationPoster(task, outcome)
                    postedNotifications += 1
                } else if Self.postBackgroundNotification(task: task, outcome: outcome) {
                    postedNotifications += 1
                }

            case .timedOut:
                didTimeout = true

            case .failed(let message):
                executed += 1
                failed += 1
                let fallbackOutcome = SchedulerService.HeadlessTaskOutcome(
                    taskID: task.id,
                    taskTitle: task.title.isEmpty ? (task.isBriefing ? "晨间简报" : "定时任务") : task.title,
                    succeeded: false,
                    summary: message,
                    fullOutput: "",
                    agentRunID: UUID(),
                    conversationID: nil,
                    attemptsUsed: 1,
                    estimatedUSD: 0
                )
                if let notificationPoster {
                    notificationPoster(task, fallbackOutcome)
                    postedNotifications += 1
                } else if Self.postBackgroundNotification(task: task, outcome: fallbackOutcome) {
                    postedNotifications += 1
                }
            }

            if didTimeout { break }
        }

        // 计算下一轮调度时间（将本次已执行任务的 lastRun 视为 now，防止死循环重复预约当前时刻）。
        let updatedTasks: [ScheduledTask] = allTasks.map { item in
            guard executedTaskIDs.contains(item.id) else { return item }
            var copy = item
            copy.lastRun = now
            return copy
        }
        let nextPlan = Self.computeSchedulePlan(
            tasks: updatedTasks,
            now: now,
            calendar: calendar,
            isLowPowerMode: isLowPowerMode,
            policy: policy
        )
        if tasksOverride == nil {
            _ = scheduleNextRefresh(
                tasks: updatedTasks,
                now: now,
                calendar: calendar,
                isLowPowerMode: isLowPowerMode,
                policy: policy
            )
        } else {
            lastPlan = nextPlan
        }

        let report = RefreshReport(
            startedAt: startedAt,
            finishedAt: Date(),
            executedCount: executed,
            succeededCount: succeeded,
            failedCount: failed,
            briefingSnapshotsRefreshed: refreshedWidgets,
            notificationsPosted: postedNotifications,
            timedOut: didTimeout,
            nextScheduledDate: nextPlan.earliestBeginDate
        )
        lastRefreshReport = report
        return report
    }

    // MARK: - iOS 系统唤醒处理器

    #if os(iOS)
    private func handleAppRefreshTask(_ task: BGAppRefreshTask) {
        let worker = Task { @MainActor [weak self] in
            guard let self else { return false }
            let report = await self.executeBackgroundRefresh()
            return report.completedWithoutTimeout
        }

        task.expirationHandler = {
            worker.cancel()
        }

        let boxedTask = UncheckedSendableBox(value: task)
        Task { @MainActor in
            let success = await worker.value
            boxedTask.value.setTaskCompleted(success: success)
        }
    }
    #endif

    // MARK: - 有界超时与通知 / 小组件辅助

    private enum TimedExecutionResult: Sendable {
        case completed(SchedulerService.HeadlessTaskOutcome)
        case timedOut
        case failed(String)
    }

    private nonisolated static func runWithTimeout(
        seconds: TimeInterval,
        operation: @escaping @Sendable () async throws -> SchedulerService.HeadlessTaskOutcome
    ) async -> TimedExecutionResult {
        let clampedSeconds = max(0.05, seconds)
        return await withTaskGroup(of: TimedExecutionResult.self) { group in
            group.addTask {
                do {
                    let outcome = try await operation()
                    return .completed(outcome)
                } catch is CancellationError {
                    return .timedOut
                } catch {
                    return .failed(error.localizedDescription)
                }
            }
            group.addTask {
                let nanos = UInt64(clampedSeconds * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
                return .timedOut
            }

            let first = await group.next() ?? .timedOut
            group.cancelAll()
            return first
        }
    }

    /// 复用 `WidgetBridge` 既有晨报提取与时间线刷新管线，不改动 `WidgetBridge.swift`。
    private static func publishBriefingSnapshot(conversationID: UUID, markdown: String) {
        WidgetBridge.pendingBriefingConversationID = conversationID
        WidgetBridge.publishBriefingIfPending(conversationID: conversationID, answerMarkdown: markdown)
    }

    /// 推送后台执行完成通知（XCTest 无主 bundle 环境下自动跳过，防止 `UNUserNotificationCenter` 断言崩溃）。
    @discardableResult
    private static func postBackgroundNotification(
        task: ScheduledTask,
        outcome: SchedulerService.HeadlessTaskOutcome
    ) -> Bool {
        guard !isRunningUnderXCTest else { return false }
        let content = UNMutableNotificationContent()
        if task.isBriefing {
            content.title = outcome.succeeded ? "后台晨间简报已就绪" : "后台晨间简报执行失败"
        } else {
            content.title = outcome.succeeded ? "后台定时任务已完成" : "后台定时任务执行失败"
        }
        let bodyLine = outcome.summary.isEmpty
            ? (outcome.succeeded ? "点击查看最新结果" : "请打开 Kown 查看详情")
            : outcome.summary
        content.body = "「\(outcome.taskTitle)」\(bodyLine)"
        content.sound = .default
        if let convID = outcome.conversationID {
            content.userInfo = [SchedulerNotificationDelegate.conversationIDKey: convID.uuidString]
        }
        let request = UNNotificationRequest(
            identifier: "kown.bg.\(task.id.uuidString).\(Int(Date().timeIntervalSince1970))",
            content: content,
            trigger: nil
        )
        UNUserNotificationCenter.current().add(request) { @Sendable _ in }
        return true
    }
}
