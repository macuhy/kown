#if os(iOS) && canImport(ActivityKit)
import ActivityKit
import Foundation

/// 全模式任务 → Live Activity(灵动岛 / 锁屏卡片)控制器。
///
/// **只编进 iOS 主 app target**(ios/project.yml 把本文件加进 Kown 的 sources;
/// KownWidgets 用 excludes 排除它)。Sources/Kown(SwiftPM / mac 也编)不能 import ActivityKit,
/// 所以那边通过 `DeepTaskEvents`(兼容旧深入模式)和 `MultiModeActivityBridge`(全模式)
/// 发 NotificationCenter 事件 + 启动时经 `NSClassFromString("KownLiveActivityController")`
/// 调用 `activate()` 激活本类 — 编译期零依赖,运行期单向桥接。
@objc(KownLiveActivityController)
@MainActor
final class LiveActivityController: NSObject {
    static let shared = LiveActivityController()

    private enum BridgeNotifications {
        static let started = Notification.Name("kown.multiModeActivity.started")
        static let updated = Notification.Name("kown.multiModeActivity.updated")
        static let ended = Notification.Name("kown.multiModeActivity.ended")
        static let cancelRequested = LiveActivityCancelSignalBridge.cancelRequestedNotification
        static let conversationOpened = Notification.Name("kown.liveActivity.didOpenConversation")
    }

    private var installed = false
    /// 进行中的 Activity 的 id。`Activity` 非 Sendable,不能跨 Task 捕获;
    /// 这里只存 id(String,Sendable),更新/结束时在 detached Task 里按 id 查回实例。
    private var activityID: String?
    private var activeMode: DeepTaskActivityMode = .deepResearch
    private var activeTaskID: String = ""
    private var activeConversationID: String?
    /// 最近一张已完成并处于 10 分钟驻留窗口的 Live Activity（便于用户在主 App 打开目标会话时秒清卡片）。
    private var lingeringCompletedActivityID: String?
    private var lingeringCompletedConversationID: String?
    private var currentRound = 0
    private var totalRounds = 12
    private var completedModels = 0
    private var totalModels = 0
    private var currentPhase = "规划中…"
    /// Activity 远端操作(update / end)的串行链尾:每个新操作先 await 前一个,保证按发出顺序落到系统,
    /// 不再出现并发 `Task.detached` 下「第 3 轮先到、第 2 轮后到」的进度倒退。
    private var operationChain: Task<Void, Never>?
    /// 过期中间帧闸门:排队中的 update 若已被更新的帧或 end 取代,执行时直接跳过。
    private let frameGate = LiveActivityFrameGate()

    /// 运行中内容的 staleDate 窗口:超过该时间没有新帧(App 被挂起 / 被杀),系统把卡片标成 stale,
    /// UI 显示「后台已暂停 · 轻点返回继续」温和提示,而不是永远停在一个假的进行中进度。
    nonisolated static let staleInterval: TimeInterval = 120
    /// 正常完成态的驻留时长（10 分钟），让用户合盖稍后看外屏仍能从容点击回 App 查看结果。
    nonisolated static let completedDismissAfterSeconds: Double = 600
    /// 手动取消/停止态的驻留时长（5 秒）。
    nonisolated static let cancelledDismissAfterSeconds: Double = 5

    nonisolated static func runningStaleDate(now: Date = Date()) -> Date {
        now.addingTimeInterval(staleInterval)
    }

    /// Sources/Kown 在 app 启动时经 ObjC runtime 调用(KownApp.task → DeepTaskEvents / MultiModeActivityBridge)。
    /// 启动 .task 在主线程上跑,这里直接 assumeIsolated 安装观察者。
    @objc static func activate() {
        MainActor.assumeIsolated {
            shared.installIfNeeded()
        }
    }

    private func installIfNeeded() {
        guard !installed else { return }
        installed = true
        // 冷启动:此刻内存里没有任何进行中任务,系统里残留的 DeepTaskActivityAttributes 实例
        // 都是上次进程被杀 / 崩溃留下的孤儿(灵动岛僵尸),同步取 id 后排进串行链统一 end 掉。
        // 只取「此刻」已存在的 id,之后本进程新 request 的 Activity 不受影响。
        reclaimOrphanActivities()
        let center = NotificationCenter.default

        // 1) 向后兼容：原有深入模式 DeepTaskEvents 订阅
        center.addObserver(forName: DeepTaskEvents.started, object: nil, queue: .main) { note in
            let title = note.userInfo?["title"] as? String ?? ""
            let total = note.userInfo?["totalRounds"] as? Int ?? 12
            let conversationID = note.userInfo?["conversationID"] as? String
            let taskID = note.userInfo?["taskID"] as? String ?? ""
            MainActor.assumeIsolated {
                LiveActivityController.shared.start(
                    mode: .deepResearch,
                    title: title,
                    conversationID: conversationID,
                    taskID: taskID,
                    totalModels: 0,
                    totalRounds: total,
                    phase: "规划中…"
                )
            }
        }
        center.addObserver(forName: DeepTaskEvents.toolStep, object: nil, queue: .main) { note in
            let round = note.userInfo?["round"] as? Int ?? 0
            let name = note.userInfo?["displayName"] as? String ?? ""
            let status = note.userInfo?["status"] as? String ?? ""
            MainActor.assumeIsolated {
                LiveActivityController.shared.updateLegacyToolStep(
                    round: round,
                    displayName: name,
                    status: status
                )
            }
        }
        center.addObserver(forName: DeepTaskEvents.ended, object: nil, queue: .main) { note in
            let success = note.userInfo?["success"] as? Bool ?? true
            let cancelled = note.userInfo?["cancelled"] as? Bool ?? false
            MainActor.assumeIsolated {
                LiveActivityController.shared.end(success: success, cancelled: cancelled, phase: nil)
            }
        }

        // 2) 全模式 MultiModeActivityBridge 订阅（议会并发 / 多轮辩论 / 擂台淘汰赛 / 深入研究 / 实时会议纪要）
        center.addObserver(forName: BridgeNotifications.started, object: nil, queue: .main) { note in
            let mode = DeepTaskActivityMode.resolve(note.userInfo?["mode"] as? String)
            let title = note.userInfo?["title"] as? String ?? ""
            let conversationID = note.userInfo?["conversationID"] as? String
            let taskID = note.userInfo?["taskID"] as? String ?? ""
            let totalModels = note.userInfo?["totalModels"] as? Int ?? 0
            let totalRounds = note.userInfo?["totalRounds"] as? Int ?? 1
            let phase = note.userInfo?["phase"] as? String
            MainActor.assumeIsolated {
                LiveActivityController.shared.start(
                    mode: mode,
                    title: title,
                    conversationID: conversationID,
                    taskID: taskID,
                    totalModels: totalModels,
                    totalRounds: totalRounds,
                    phase: phase
                )
            }
        }
        center.addObserver(forName: BridgeNotifications.updated, object: nil, queue: .main) { note in
            let modeRaw = note.userInfo?["mode"] as? String
            let phase = note.userInfo?["phase"] as? String
            let completedModels = note.userInfo?["completedModels"] as? Int
            let totalModels = note.userInfo?["totalModels"] as? Int
            let currentRound = note.userInfo?["currentRound"] as? Int
            let totalRounds = note.userInfo?["totalRounds"] as? Int
            MainActor.assumeIsolated {
                LiveActivityController.shared.update(
                    mode: modeRaw.map { DeepTaskActivityMode.resolve($0) },
                    completedModels: completedModels,
                    totalModels: totalModels,
                    round: currentRound,
                    totalRounds: totalRounds,
                    phase: phase
                )
            }
        }
        center.addObserver(forName: BridgeNotifications.ended, object: nil, queue: .main) { note in
            let success = note.userInfo?["success"] as? Bool ?? true
            let cancelled = note.userInfo?["cancelled"] as? Bool ?? false
            let phase = note.userInfo?["phase"] as? String
            let completedModels = note.userInfo?["completedModels"] as? Int
            let totalModels = note.userInfo?["totalModels"] as? Int
            let currentRound = note.userInfo?["currentRound"] as? Int
            let totalRounds = note.userInfo?["totalRounds"] as? Int
            MainActor.assumeIsolated {
                LiveActivityController.shared.end(
                    success: success,
                    cancelled: cancelled,
                    phase: phase,
                    completedModels: completedModels,
                    totalModels: totalModels,
                    round: currentRound,
                    totalRounds: totalRounds
                )
            }
        }

        // 3) 锁屏 / 灵动岛「停止任务」AppIntent 取消信号
        center.addObserver(forName: BridgeNotifications.cancelRequested, object: nil, queue: .main) { note in
            let taskID = note.userInfo?["taskID"] as? String
            let conversationID = note.userInfo?["conversationID"] as? String
            MainActor.assumeIsolated {
                LiveActivityController.shared.handleExternalCancel(
                    taskID: taskID,
                    conversationID: conversationID
                )
            }
        }

        // 4) 主 App 打开已完工会话时主动清理对应已完成 Live Activity 卡片（不打断进行中的活动）
        center.addObserver(forName: BridgeNotifications.conversationOpened, object: nil, queue: .main) { note in
            let conversationID = note.userInfo?["conversationID"] as? String
            MainActor.assumeIsolated {
                LiveActivityController.shared.dismissCompletedActivities(forConversationID: conversationID)
            }
        }
    }

    // MARK: - Activity 生命周期

    private func start(
        mode: DeepTaskActivityMode,
        title: String,
        conversationID: String?,
        taskID: String,
        totalModels: Int,
        totalRounds: Int,
        phase: String?
    ) {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        // 防重:上一个还挂着就先立即收掉。
        if let oldID = activityID {
            activityID = nil
            enqueueEnd(id: oldID, state: nil, dismissAfterSeconds: nil)
        }

        self.activeMode = mode
        self.activeConversationID = (conversationID?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? conversationID?.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
        let cleanTask = taskID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.activeTaskID = cleanTask.isEmpty ? (self.activeConversationID ?? UUID().uuidString) : cleanTask
        self.totalModels = max(0, totalModels)
        self.completedModels = 0
        self.totalRounds = max(0, totalRounds)
        self.currentRound = self.totalRounds > 0 ? 1 : 0
        let cleanPhase = (phase ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.currentPhase = cleanPhase.isEmpty ? mode.defaultPhase : cleanPhase

        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let attrs = DeepTaskActivityAttributes(
            title: cleanTitle.isEmpty ? mode.displayName : String(cleanTitle.prefix(48)),
            mode: mode,
            conversationID: self.activeConversationID,
            taskID: self.activeTaskID
        )
        let state = DeepTaskActivityAttributes.ContentState(
            phase: self.currentPhase,
            round: self.currentRound,
            totalRounds: self.totalRounds,
            completed: false,
            completedModels: self.completedModels,
            totalModels: self.totalModels,
            cancelled: false,
            modeRawValue: mode.rawValue
        )
        let activity = try? Activity.request(
            attributes: attrs,
            content: ActivityContent(state: state, staleDate: Self.runningStaleDate())
        )
        activityID = activity?.id
    }

    private func reclaimOrphanActivities() {
        let orphanIDs = Activity<DeepTaskActivityAttributes>.activities.map(\.id)
        guard !orphanIDs.isEmpty else { return }
        for id in orphanIDs {
            enqueueEnd(id: id, state: nil, dismissAfterSeconds: nil)
        }
    }

    private func updateLegacyToolStep(round: Int, displayName: String, status: String) {
        let phase: String
        switch status {
        case "running": phase = "\(displayName)…"
        case "error":   phase = "\(displayName) 失败，继续推进"
        default:        phase = "\(displayName) ✓"
        }
        update(
            mode: nil,
            completedModels: nil,
            totalModels: nil,
            round: max(round, 0),
            totalRounds: nil,
            phase: phase
        )
    }

    private func update(
        mode: DeepTaskActivityMode?,
        completedModels: Int?,
        totalModels: Int?,
        round: Int?,
        totalRounds: Int?,
        phase: String?
    ) {
        guard let activityID else { return }
        if let mode { self.activeMode = mode }
        if let totalModels { self.totalModels = max(0, totalModels) }
        if let completedModels {
            self.completedModels = min(max(0, completedModels), self.totalModels)
        }
        if let totalRounds { self.totalRounds = max(0, totalRounds) }
        if let round { self.currentRound = max(0, round) }
        if let phase {
            let trimmed = phase.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { self.currentPhase = trimmed }
        }
        let state = DeepTaskActivityAttributes.ContentState(
            phase: self.currentPhase,
            round: self.currentRound,
            totalRounds: self.totalRounds,
            completed: false,
            completedModels: self.completedModels,
            totalModels: self.totalModels,
            cancelled: false,
            modeRawValue: self.activeMode.rawValue
        )
        enqueueUpdate(id: activityID, state: state)
    }

    private func end(
        success: Bool,
        cancelled: Bool,
        phase: String?,
        completedModels: Int? = nil,
        totalModels: Int? = nil,
        round: Int? = nil,
        totalRounds: Int? = nil
    ) {
        guard let activityID else { return }
        self.activityID = nil
        if let totalModels { self.totalModels = max(0, totalModels) }
        if let totalRounds { self.totalRounds = max(0, totalRounds) }
        let finalCompletedModels: Int
        let finalRound: Int
        if success && !cancelled {
            finalCompletedModels = completedModels ?? (self.totalModels > 0 ? self.totalModels : self.completedModels)
            finalRound = round ?? (self.totalRounds > 0 ? self.totalRounds : self.currentRound)
        } else {
            finalCompletedModels = completedModels ?? self.completedModels
            finalRound = round ?? self.currentRound
        }
        let defaultPhase = cancelled
            ? "已停止"
            : (success ? "已完成，轻点回 App 查看结果" : "已停止")
        let cleanPhase = (phase ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let state = DeepTaskActivityAttributes.ContentState(
            phase: cleanPhase.isEmpty ? defaultPhase : cleanPhase,
            round: finalRound,
            totalRounds: self.totalRounds,
            completed: true,
            completedModels: finalCompletedModels,
            totalModels: self.totalModels,
            cancelled: cancelled || !success,
            modeRawValue: self.activeMode.rawValue
        )
        let dismissAfter = (cancelled || !success)
            ? Self.cancelledDismissAfterSeconds
            : Self.completedDismissAfterSeconds
        if success && !cancelled {
            lingeringCompletedActivityID = activityID
            lingeringCompletedConversationID = activeConversationID
        } else {
            lingeringCompletedActivityID = nil
            lingeringCompletedConversationID = nil
        }
        enqueueEnd(id: activityID, state: state, dismissAfterSeconds: dismissAfter)
    }

    /// 当用户在主 App 打开目标会话时，立即清理该会话所有已完成驻留中的 Live Activity 卡片；
    /// 进行中的 Live Activity 不受影响。
    func dismissCompletedActivities(forConversationID conversationID: String?) {
        let targetConv = (conversationID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !targetConv.isEmpty else { return }

        if let lingeringID = lingeringCompletedActivityID,
           let lingeringConv = lingeringCompletedConversationID,
           lingeringConv.caseInsensitiveCompare(targetConv) == .orderedSame {
            lingeringCompletedActivityID = nil
            lingeringCompletedConversationID = nil
            enqueueEnd(id: lingeringID, state: nil, dismissAfterSeconds: nil)
        }

        // 同时兜底扫描系统 ActivityKit 中仍驻留的该会话已完成卡片（例如跨冷启动残留的已完成卡片）。
        appendOperation {
            await Self.performDismissCompleted(forConversationID: targetConv)
        }
    }

    private func handleExternalCancel(taskID: String?, conversationID: String?) {
        guard let activityID else { return }
        let targetTask = (taskID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let targetConv = (conversationID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let matchesTarget: Bool
        if targetTask.isEmpty && targetConv.isEmpty {
            matchesTarget = true
        } else if !targetTask.isEmpty && targetTask == activeTaskID {
            matchesTarget = true
        } else if !targetConv.isEmpty,
                  let activeConv = activeConversationID,
                  targetConv.caseInsensitiveCompare(activeConv) == .orderedSame {
            matchesTarget = true
        } else {
            matchesTarget = false
        }
        guard matchesTarget else { return }

        self.activityID = nil
        let state = DeepTaskActivityAttributes.ContentState(
            phase: "已停止任务",
            round: self.currentRound,
            totalRounds: self.totalRounds,
            completed: true,
            completedModels: self.completedModels,
            totalModels: self.totalModels,
            cancelled: true,
            modeRawValue: self.activeMode.rawValue
        )
        enqueueEnd(id: activityID, state: state, dismissAfterSeconds: 4)
    }

    // MARK: - 串行 Activity 操作链(按 id 查回实例,绕开 Activity 非 Sendable)

    /// 排入一帧 update:先登记帧序号,执行时若已有更新的帧 / end 排在后面就跳过(丢弃过期中间帧)。
    private func enqueueUpdate(id: String, state: DeepTaskActivityAttributes.ContentState) {
        let gate = frameGate
        let ticket = gate.issueTicket()
        appendOperation { [gate] in
            guard gate.isLatest(ticket) else { return }
            await Self.performUpdate(id: id, state: state, staleDate: Self.runningStaleDate())
        }
    }

    /// 排入 end:作废所有尚未执行的中间帧,保证终态不会被迟到的进度帧覆盖。
    /// `state == nil` → 直接立即移除(防重 / 孤儿回收);否则按 `dismissAfterSeconds` 延迟消失。
    private func enqueueEnd(
        id: String, state: DeepTaskActivityAttributes.ContentState?, dismissAfterSeconds: Double?
    ) {
        frameGate.invalidatePending()
        appendOperation {
            await Self.performEnd(id: id, state: state, dismissAfterSeconds: dismissAfterSeconds)
        }
    }

    /// 串行链:新操作 await 前一个操作完成后再执行。闭包只捕获 Sendable 局部值,不捕获 MainActor 的 self。
    private func appendOperation(_ operation: @escaping @Sendable () async -> Void) {
        let previous = operationChain
        operationChain = Task.detached(priority: .userInitiated) {
            await previous?.value
            await operation()
        }
    }

    private nonisolated static func performUpdate(
        id: String, state: DeepTaskActivityAttributes.ContentState, staleDate: Date
    ) async {
        for act in Activity<DeepTaskActivityAttributes>.activities where act.id == id {
            await act.update(ActivityContent(state: state, staleDate: staleDate))
        }
    }

    private nonisolated static func performEnd(
        id: String, state: DeepTaskActivityAttributes.ContentState?, dismissAfterSeconds: Double?
    ) async {
        for act in Activity<DeepTaskActivityAttributes>.activities where act.id == id {
            let content = state.map { ActivityContent(state: $0, staleDate: nil) }
            let policy: ActivityUIDismissalPolicy =
                dismissAfterSeconds.map { .after(.now + $0) } ?? .immediate
            await act.end(content, dismissalPolicy: policy)
        }
    }

    private nonisolated static func performDismissCompleted(forConversationID conversationID: String) async {
        for act in Activity<DeepTaskActivityAttributes>.activities {
            guard let actConv = act.attributes.conversationID,
                  actConv.caseInsensitiveCompare(conversationID) == .orderedSame else {
                continue
            }
            // 只清理已完成/已停止的驻留卡片，绝不误杀进行中的任务卡片。
            guard act.content.state.completed || act.content.state.cancelled else { continue }
            await act.end(nil, dismissalPolicy: .immediate)
        }
    }
}

/// 帧序号闸门(线程安全,可在 detached Task 里读):每次 update 领一个递增 ticket,
/// 执行时只有最新 ticket 才真正下发;end 会把水位抬到「所有已发 ticket 之后」,作废排队中的中间帧。
final class LiveActivityFrameGate: @unchecked Sendable {
    private let lock = NSLock()
    private var latestTicket: UInt64 = 0

    func issueTicket() -> UInt64 {
        lock.lock(); defer { lock.unlock() }
        latestTicket &+= 1
        return latestTicket
    }

    func isLatest(_ ticket: UInt64) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return ticket == latestTicket
    }

    func invalidatePending() {
        lock.lock(); defer { lock.unlock() }
        latestTicket &+= 1
    }
}
#endif
