import Foundation

/// 全模式实时活动类型（灵动岛 / 锁屏实时活动 / macOS 状态广播共享）。
enum MultiModeActivityKind: String, Codable, CaseIterable, Hashable, Sendable {
    case council
    case debate
    case tournament
    case deepResearch
    case meetingTranscription

    /// 中文模式标签（展示于灵动岛展开态、锁屏卡片头标等）。
    var displayName: String {
        switch self {
        case .council:              return "议会并发"
        case .debate:               return "多轮辩论"
        case .tournament:           return "擂台淘汰赛"
        case .deepResearch:         return "深入研究"
        case .meetingTranscription: return "实时会议纪要"
        }
    }

    /// 紧凑场景短标签（灵动岛窄区 / 锁屏角标）。
    var shortLabel: String {
        switch self {
        case .council:              return "议会"
        case .debate:               return "辩论"
        case .tournament:           return "擂台"
        case .deepResearch:         return "深入"
        case .meetingTranscription: return "会议"
        }
    }

    /// SF Symbol 图标名。
    var symbolName: String {
        switch self {
        case .council:              return "person.3.fill"
        case .debate:               return "quote.bubble.fill"
        case .tournament:           return "trophy.fill"
        case .deepResearch:         return "brain.head.profile"
        case .meetingTranscription: return "waveform.and.mic"
        }
    }

    /// 默认初始阶段文案。
    var defaultPhase: String {
        switch self {
        case .council:              return "多模型并发思考中…"
        case .debate:               return "多轮观点交锋中…"
        case .tournament:           return "擂台淘汰赛进行中…"
        case .deepResearch:         return "规划检索路径…"
        case .meetingTranscription: return "实时转写与纪要提炼中…"
        }
    }

    /// 兼容解析字符串（含历史 `"deep"` / `"arena"` / `"meeting"` 等别名）。
    static func resolve(_ rawValue: String?) -> MultiModeActivityKind {
        let normalized = (rawValue ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
        switch normalized {
        case "council", "compare", "议会", "议会并发":
            return .council
        case "debate", "辩论", "多轮辩论":
            return .debate
        case "tournament", "arena", "擂台", "擂台淘汰赛":
            return .tournament
        case "meeting", "meetingtranscription", "meeting_transcription", "会议", "实时会议纪要":
            return .meetingTranscription
        case "deep", "deepresearch", "deep_research", "深入", "深入研究", "深入模式":
            return .deepResearch
        default:
            return .deepResearch
        }
    }

    /// 由现有会话模式映射至实时活动类型。
    static func from(conversationMode: ConversationMode, isDeepAgent: Bool = false) -> MultiModeActivityKind {
        if isDeepAgent { return .deepResearch }
        switch conversationMode {
        case .council, .compare:
            return .council
        case .debate:
            return .debate
        case .tournament:
            return .tournament
        case .direct, .structured, .translate:
            return .deepResearch
        }
    }
}

/// 实时活动与桌面/锁屏小组件统一深链构造器（`kown://`）。
enum MultiModeActivityDeepLink {
    static let scheme = "kown"

    /// 精准会话深链：`kown://open?id=<conversationID>`；无会话 ID 时回退到 `kown://ask`。
    static func openConversationURL(id: UUID?) -> URL {
        openConversationURL(idString: id?.uuidString)
    }

    /// 字符串版精准会话深链构造，自动清理空白并进行安全 query 编码。
    static func openConversationURL(idString: String?) -> URL {
        let trimmed = (idString ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return URL(string: "\(scheme)://ask")!
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "id", value: trimmed)]
        return components.url ?? URL(string: "\(scheme)://ask")!
    }

    /// 解析 `kown://open?id=<UUID>` 或 `kown://open?convId=<UUID>` 中的会话 UUID。
    static func extractConversationID(from url: URL) -> UUID? {
        guard url.scheme?.lowercased() == scheme,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              (url.host ?? components.host ?? "").lowercased() == "open",
              let raw = components.queryItems?.first(where: { $0.name == "id" || $0.name == "convId" })?.value
        else { return nil }
        return UUID(uuidString: raw.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// 一键「新建议会对比」深链。
    static func newCouncilURL() -> URL {
        URL(string: "\(scheme)://new?mode=council")!
    }

    /// 一键「新建模型对比」深链。
    static func newCompareURL() -> URL {
        URL(string: "\(scheme)://new?mode=compare")!
    }

    /// 一键「新建多轮辩论」深链。
    static func newDebateURL() -> URL {
        URL(string: "\(scheme)://new?mode=debate")!
    }

    /// 一键「语音速问」深链。
    static func voiceChatURL() -> URL {
        URL(string: "\(scheme)://voice")!
    }

    /// 一键「打开工作台」深链（支持可选分区参数）。
    static func workspaceHubURL(section: String? = nil) -> URL {
        let trimmed = (section ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return URL(string: "\(scheme)://workspace")!
        }
        var components = URLComponents()
        components.scheme = scheme
        components.host = "workspace"
        components.queryItems = [URLQueryItem(name: "section", value: trimmed)]
        return components.url ?? URL(string: "\(scheme)://workspace")!
    }

    /// 快捷提问深链，支持可选模式、预填问题与自动发送标记。
    static func quickAskURL(
        mode: ConversationMode? = nil,
        prompt: String? = nil,
        autoSend: Bool = false
    ) -> URL {
        var components = URLComponents()
        components.scheme = scheme
        components.host = "ask"
        var items: [URLQueryItem] = []
        if let mode {
            items.append(URLQueryItem(name: "mode", value: mode.rawValue))
        }
        if let prompt {
            let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                items.append(URLQueryItem(name: "q", value: trimmed))
            }
        }
        if autoSend {
            items.append(URLQueryItem(name: "send", value: "1"))
        }
        if !items.isEmpty {
            components.queryItems = items
        }
        return components.url ?? URL(string: "\(scheme)://ask")!
    }
}

/// 全模式任务实时进度快照模型（纯值类型，可直接用于单测与跨模块传递）。
struct MultiModeActivityProgress: Codable, Equatable, Hashable, Sendable {
    var mode: MultiModeActivityKind
    var title: String
    var conversationID: UUID?
    var taskID: String
    var phase: String
    var completedModels: Int
    var totalModels: Int
    var currentRound: Int
    var totalRounds: Int
    var completed: Bool
    var cancelled: Bool

    init(
        mode: MultiModeActivityKind,
        title: String,
        conversationID: UUID? = nil,
        taskID: String? = nil,
        phase: String? = nil,
        completedModels: Int = 0,
        totalModels: Int = 0,
        currentRound: Int = 0,
        totalRounds: Int = 1,
        completed: Bool = false,
        cancelled: Bool = false
    ) {
        self.mode = mode
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.title = cleanTitle.isEmpty ? mode.displayName : String(cleanTitle.prefix(48))
        self.conversationID = conversationID
        let fallbackTaskID = conversationID?.uuidString ?? UUID().uuidString
        let cleanTaskID = (taskID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.taskID = cleanTaskID.isEmpty ? fallbackTaskID : cleanTaskID
        let cleanPhase = (phase ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        self.phase = cleanPhase.isEmpty ? mode.defaultPhase : cleanPhase
        self.totalModels = max(0, totalModels)
        self.completedModels = Self.clamp(completedModels, min: 0, max: max(0, totalModels))
        self.totalRounds = max(0, totalRounds)
        self.currentRound = max(0, currentRound)
        self.completed = completed
        self.cancelled = cancelled
    }

    /// 归一化后的已完成模型数（始终处于 `0...totalModels`）。
    var normalizedCompletedModels: Int {
        Self.clamp(completedModels, min: 0, max: max(0, totalModels))
    }

    /// 归一化后的总进度比例（`0.0...1.0`）：
    /// - 正常完成返回 `1.0`；
    /// - 多模型 + 多轮次模式按「已完成整轮 + 当前轮已完成模型占比」平滑推进；
    /// - 单轮多模型模式按 `completedModels / totalModels`；
    /// - 仅轮次模式（如深入研究）按 `currentRound / totalRounds`；
    /// - 开放式实时流（如会议转写 `totalModels == 0 && totalRounds == 0`）保持 `0.0` 直至结束。
    var progressFraction: Double {
        if completed && !cancelled { return 1.0 }
        if totalModels > 0 {
            let modelRatio = Double(normalizedCompletedModels) / Double(totalModels)
            if totalRounds > 1 {
                let effectiveRound = Self.clamp(currentRound, min: 1, max: totalRounds)
                let priorRounds = currentRound > 0 ? Double(effectiveRound - 1) : 0.0
                return min(1.0, max(0.0, (priorRounds + modelRatio) / Double(totalRounds)))
            }
            return min(1.0, max(0.0, modelRatio))
        }
        if totalRounds > 0 {
            let boundedRound = min(max(0, currentRound), totalRounds)
            return min(1.0, max(0.0, Double(boundedRound) / Double(totalRounds)))
        }
        return 0.0
    }

    /// 进度主摘要文案（如 `3/4 模型已回复 · 第 2 轮`、`2/4 模型已回复`、`第 3/12 轮`）。
    var statusSummaryText: String {
        if cancelled { return "已停止" }
        if completed { return "已完成" }
        if totalModels > 0 {
            let base = "\(normalizedCompletedModels)/\(totalModels) 模型已回复"
            if totalRounds > 1 || currentRound > 1 {
                let displayRound = max(currentRound, 1)
                return "\(base) · 第 \(displayRound) 轮"
            }
            return base
        }
        if totalRounds > 0 {
            let displayRound = min(max(currentRound, 1), totalRounds)
            return "第 \(displayRound)/\(totalRounds) 轮"
        }
        return phase.isEmpty ? mode.defaultPhase : phase
    }

    /// 灵动岛紧凑尾标文案（尽量 2-5 字符，避免挤压灵动岛胶囊）。
    var compactBadgeText: String {
        if cancelled { return "已停" }
        if completed { return "完成" }
        if totalModels > 0 {
            return "\(normalizedCompletedModels)/\(totalModels)"
        }
        if totalRounds > 0 {
            let displayRound = min(max(currentRound, 1), totalRounds)
            return "\(displayRound)/\(totalRounds)"
        }
        return "实时"
    }

    /// 点击锁屏卡片或灵动岛直达对应会话的深链 URL。
    var deepLinkURL: URL {
        MultiModeActivityDeepLink.openConversationURL(id: conversationID)
    }

    /// 序列化为 `NotificationCenter` 的 `userInfo` 字典。
    var userInfo: [String: Any] {
        var info: [String: Any] = [
            "mode": mode.rawValue,
            "title": title,
            "taskID": taskID,
            "phase": phase,
            "completedModels": normalizedCompletedModels,
            "totalModels": totalModels,
            "currentRound": currentRound,
            "totalRounds": totalRounds,
            "completed": completed,
            "cancelled": cancelled,
            "success": completed && !cancelled,
            "deepLinkURL": deepLinkURL.absoluteString
        ]
        if let conversationID {
            info["conversationID"] = conversationID.uuidString
        }
        return info
    }

    private static func clamp(_ value: Int, min lower: Int, max upper: Int) -> Int {
        guard upper >= lower else { return lower }
        return Swift.min(Swift.max(value, lower), upper)
    }
}

/// 锁屏 / 灵动岛「停止任务」取消信号共享状态存储。
///
/// 使用 App Group `UserDefaults`（与 `StopLiveActivityTaskIntent` 同一 suite + key + JSON 格式）
/// 配合 `NotificationCenter` 双通道同步，既支持进程内即时响应，也支持扩展/后台 Intent 写入后的状态轮询消费。
final class MultiModeActivityCancelSignalStore: @unchecked Sendable {
    static let appGroupID = "group.com.xiaobo.kown"
    static let storageKey = "kown.liveActivity.cancelSignal.v1"
    static let defaultTTL: TimeInterval = 300

    struct CancelSignalRecord: Codable, Equatable, Hashable, Sendable {
        var taskID: String?
        var conversationID: String?
        var requestedAtTimestamp: TimeInterval

        var requestedAt: Date {
            Date(timeIntervalSince1970: requestedAtTimestamp)
        }

        var conversationUUID: UUID? {
            guard let conversationID else { return nil }
            return UUID(uuidString: conversationID)
        }

        func matches(taskID targetTaskID: String?, conversationID targetConversationID: UUID?) -> Bool {
            let recordTask = (taskID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let recordConv = (conversationID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            // 无特定目标时作为全局停止当前活跃任务的通配信号。
            if recordTask.isEmpty && recordConv.isEmpty { return true }
            if let targetTaskID, !targetTaskID.isEmpty, !recordTask.isEmpty, recordTask == targetTaskID {
                return true
            }
            if let targetConversationID, !recordConv.isEmpty,
               recordConv.caseInsensitiveCompare(targetConversationID.uuidString) == .orderedSame {
                return true
            }
            // 调用方未传入过滤条件时，匹配任意待消费信号。
            if (targetTaskID == nil || targetTaskID?.isEmpty == true) && targetConversationID == nil {
                return true
            }
            return false
        }
    }

    private let lock = NSLock()
    private let defaultsProvider: () -> UserDefaults?
    private let storageKey: String
    private let ttl: TimeInterval

    init(
        userDefaults: UserDefaults? = nil,
        storageKey: String = MultiModeActivityCancelSignalStore.storageKey,
        ttl: TimeInterval = MultiModeActivityCancelSignalStore.defaultTTL
    ) {
        if let userDefaults {
            self.defaultsProvider = { userDefaults }
        } else {
            self.defaultsProvider = {
                UserDefaults(suiteName: Self.appGroupID) ?? UserDefaults.standard
            }
        }
        self.storageKey = storageKey
        self.ttl = max(1, ttl)
    }

    @discardableResult
    func writeCancelSignal(
        taskID: String?,
        conversationID: UUID?,
        now: Date = Date()
    ) -> CancelSignalRecord {
        let cleanTaskID = taskID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let record = CancelSignalRecord(
            taskID: (cleanTaskID?.isEmpty == false) ? cleanTaskID : nil,
            conversationID: conversationID?.uuidString,
            requestedAtTimestamp: now.timeIntervalSince1970
        )
        lock.lock()
        defer { lock.unlock() }
        if let data = try? JSONEncoder().encode(record) {
            defaultsProvider()?.set(data, forKey: storageKey)
        }
        return record
    }

    func pendingCancelSignal(now: Date = Date()) -> CancelSignalRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard let defaults = defaultsProvider(),
              let data = defaults.data(forKey: storageKey),
              let record = try? JSONDecoder().decode(CancelSignalRecord.self, from: data)
        else { return nil }
        if now.timeIntervalSince1970 - record.requestedAtTimestamp > ttl {
            defaults.removeObject(forKey: storageKey)
            return nil
        }
        return record
    }

    func isCancelRequested(
        forTaskID taskID: String? = nil,
        conversationID: UUID? = nil,
        now: Date = Date()
    ) -> Bool {
        guard let record = pendingCancelSignal(now: now) else { return false }
        return record.matches(taskID: taskID, conversationID: conversationID)
    }

    @discardableResult
    func consumeCancelSignal(
        forTaskID taskID: String? = nil,
        conversationID: UUID? = nil,
        now: Date = Date()
    ) -> CancelSignalRecord? {
        lock.lock()
        defer { lock.unlock() }
        guard let defaults = defaultsProvider(),
              let data = defaults.data(forKey: storageKey),
              let record = try? JSONDecoder().decode(CancelSignalRecord.self, from: data)
        else { return nil }
        if now.timeIntervalSince1970 - record.requestedAtTimestamp > ttl {
            defaults.removeObject(forKey: storageKey)
            return nil
        }
        guard record.matches(taskID: taskID, conversationID: conversationID) else {
            return nil
        }
        defaults.removeObject(forKey: storageKey)
        return record
    }

    func clear() {
        lock.lock()
        defer { lock.unlock() }
        defaultsProvider()?.removeObject(forKey: storageKey)
    }
}

/// 跨平台安全的全模式实时活动事件桥接器。
///
/// - **iOS**：通过 ObjC runtime 激活 `KownLiveActivityController`（零编译期 ActivityKit 依赖），
///   并通过 `NotificationCenter` 驱动灵动岛与锁屏实时活动；同时接收 `StopLiveActivityTaskIntent` 发出的取消信号。
/// - **macOS / SwiftPM**：安全运行为状态广播与取消信号同步中心，不依赖 ActivityKit。
@MainActor
final class MultiModeActivityBridge {
    static let startedNotification = Notification.Name("kown.multiModeActivity.started")
    static let updatedNotification = Notification.Name("kown.multiModeActivity.updated")
    static let endedNotification = Notification.Name("kown.multiModeActivity.ended")
    static let cancelRequestedNotification = Notification.Name("kown.multiModeActivity.cancelRequested")

    static let shared = MultiModeActivityBridge()

    private let notificationCenter: NotificationCenter
    private let cancelStore: MultiModeActivityCancelSignalStore
    private nonisolated(unsafe) var cancelObserver: NSObjectProtocol?

    private(set) var currentProgress: MultiModeActivityProgress?
    private(set) var lastCancelSignal: MultiModeActivityCancelSignalStore.CancelSignalRecord?

    /// 外部调用方（如任务协调器）可注册的取消回调，在收到锁屏/灵动岛「停止任务」信号时立即触发。
    var onCancelRequested: ((MultiModeActivityCancelSignalStore.CancelSignalRecord) -> Void)?

    init(
        notificationCenter: NotificationCenter = .default,
        cancelStore: MultiModeActivityCancelSignalStore = MultiModeActivityCancelSignalStore()
    ) {
        self.notificationCenter = notificationCenter
        self.cancelStore = cancelStore
        installCancelObserverIfNeeded()
    }

    deinit {
        if let observer = cancelObserver {
            notificationCenter.removeObserver(observer)
        }
    }

    /// 激活平台侧实时活动控制器（iOS 激活 `KownLiveActivityController`，macOS 为安全无操作）。
    func activateIfAvailable() {
        installCancelObserverIfNeeded()
        #if os(iOS)
        guard let cls = NSClassFromString("KownLiveActivityController") as? NSObject.Type else { return }
        _ = (cls as AnyObject).perform(NSSelectorFromString("activate"))
        #endif
    }

    // MARK: - 生命周期广播

    @discardableResult
    func start(
        mode: MultiModeActivityKind,
        title: String,
        conversationID: UUID? = nil,
        totalModels: Int = 0,
        totalRounds: Int = 1,
        phase: String? = nil,
        taskID: String? = nil
    ) -> MultiModeActivityProgress {
        activateIfAvailable()
        cancelStore.clear()
        let progress = MultiModeActivityProgress(
            mode: mode,
            title: title,
            conversationID: conversationID,
            taskID: taskID,
            phase: phase ?? mode.defaultPhase,
            completedModels: 0,
            totalModels: totalModels,
            currentRound: totalRounds > 0 ? 1 : 0,
            totalRounds: totalRounds,
            completed: false,
            cancelled: false
        )
        currentProgress = progress
        notificationCenter.post(
            name: Self.startedNotification,
            object: nil,
            userInfo: progress.userInfo
        )
        return progress
    }

    /// 只登记、不广播的任务跟踪入口:深入模式的灵动岛由 `DeepTaskEvents.started` 驱动,
    /// 这里只把同一份 `conversationID` / `taskID` 记进 `currentProgress`,
    /// 让「停止任务」取消信号能在桥接层与 `onCancelRequested` 里命中同一条记录,
    /// 又不会让 `LiveActivityController` 重复 request 第二个 Activity。
    @discardableResult
    func track(
        mode: MultiModeActivityKind,
        title: String,
        conversationID: UUID?,
        taskID: String?,
        totalRounds: Int = 1,
        phase: String? = nil
    ) -> MultiModeActivityProgress {
        installCancelObserverIfNeeded()
        cancelStore.clear()
        let progress = MultiModeActivityProgress(
            mode: mode,
            title: title,
            conversationID: conversationID,
            taskID: taskID,
            phase: phase ?? mode.defaultPhase,
            completedModels: 0,
            totalModels: 0,
            currentRound: totalRounds > 0 ? 1 : 0,
            totalRounds: totalRounds,
            completed: false,
            cancelled: false
        )
        currentProgress = progress
        return progress
    }

    @discardableResult
    func update(
        completedModels: Int? = nil,
        totalModels: Int? = nil,
        currentRound: Int? = nil,
        totalRounds: Int? = nil,
        phase: String? = nil,
        mode: MultiModeActivityKind? = nil
    ) -> MultiModeActivityProgress? {
        guard var progress = currentProgress else { return nil }
        if let mode { progress.mode = mode }
        if let totalModels { progress.totalModels = max(0, totalModels) }
        if let completedModels {
            progress.completedModels = min(max(0, completedModels), progress.totalModels)
        } else {
            progress.completedModels = min(progress.completedModels, progress.totalModels)
        }
        if let totalRounds { progress.totalRounds = max(0, totalRounds) }
        if let currentRound { progress.currentRound = max(0, currentRound) }
        if let phase {
            let trimmed = phase.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { progress.phase = trimmed }
        }
        progress.completed = false
        currentProgress = progress
        notificationCenter.post(
            name: Self.updatedNotification,
            object: nil,
            userInfo: progress.userInfo
        )
        return progress
    }

    // MARK: - 分模式快捷更新入口

    /// 议会并发模式进度更新。
    @discardableResult
    func updateCouncilProgress(
        completedModels: Int,
        totalModels: Int,
        phase: String? = nil
    ) -> MultiModeActivityProgress? {
        let resolvedPhase = phase ?? (
            completedModels >= totalModels && totalModels > 0
                ? "正在汇总主席结论…"
                : "等待其余模型回复…"
        )
        return update(
            completedModels: completedModels,
            totalModels: totalModels,
            currentRound: 1,
            totalRounds: 1,
            phase: resolvedPhase,
            mode: .council
        )
    }

    /// 多轮辩论模式进度更新。
    @discardableResult
    func updateDebateProgress(
        completedModels: Int,
        totalModels: Int,
        round: Int,
        totalRounds: Int,
        phase: String? = nil
    ) -> MultiModeActivityProgress? {
        let resolvedPhase = phase ?? "第 \(max(round, 1)) 轮辩论进行中…"
        return update(
            completedModels: completedModels,
            totalModels: totalModels,
            currentRound: max(round, 1),
            totalRounds: max(totalRounds, 1),
            phase: resolvedPhase,
            mode: .debate
        )
    }

    /// 擂台淘汰赛模式进度更新。
    @discardableResult
    func updateTournamentProgress(
        completedModels: Int,
        totalModels: Int,
        round: Int,
        totalRounds: Int,
        phase: String? = nil
    ) -> MultiModeActivityProgress? {
        let resolvedPhase = phase ?? "擂台第 \(max(round, 1)) 轮对决中…"
        return update(
            completedModels: completedModels,
            totalModels: totalModels,
            currentRound: max(round, 1),
            totalRounds: max(totalRounds, 1),
            phase: resolvedPhase,
            mode: .tournament
        )
    }

    /// 深入研究工具步骤更新。
    @discardableResult
    func updateDeepResearchStep(
        round: Int,
        totalRounds: Int? = nil,
        displayName: String,
        status: String
    ) -> MultiModeActivityProgress? {
        let phase: String
        switch status {
        case "running": phase = "\(displayName)…"
        case "error":   phase = "\(displayName) 失败，继续推进"
        default:        phase = "\(displayName) ✓"
        }
        return update(
            currentRound: max(round, 0),
            totalRounds: totalRounds,
            phase: phase,
            mode: .deepResearch
        )
    }

    /// 实时会议纪要转写进度更新。
    @discardableResult
    func updateMeetingTranscription(
        segmentCount: Int,
        speakerLabel: String? = nil,
        phase: String? = nil
    ) -> MultiModeActivityProgress? {
        let speakerPrefix = speakerLabel.flatMap { s -> String? in
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : "\(trimmed) · "
        } ?? ""
        let resolvedPhase = phase ?? "\(speakerPrefix)已转写 \(max(segmentCount, 0)) 条发言"
        return update(
            completedModels: 0,
            totalModels: 0,
            currentRound: max(segmentCount, 0),
            totalRounds: 0,
            phase: resolvedPhase,
            mode: .meetingTranscription
        )
    }

    /// 结束当前实时活动。
    @discardableResult
    func end(
        success: Bool,
        cancelled: Bool = false,
        finalPhase: String? = nil,
        broadcast: Bool = true
    ) -> MultiModeActivityProgress? {
        guard var progress = currentProgress else { return nil }
        progress.completed = true
        progress.cancelled = cancelled
        if success && !cancelled {
            if progress.totalModels > 0 { progress.completedModels = progress.totalModels }
            if progress.totalRounds > 0 { progress.currentRound = progress.totalRounds }
        }
        if let finalPhase, !finalPhase.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            progress.phase = finalPhase
        } else if cancelled {
            progress.phase = "已停止"
        } else if success {
            progress.phase = "已完成，轻点回 App 查看结果"
        } else {
            progress.phase = "任务已中断"
        }
        currentProgress = progress
        if broadcast {
            notificationCenter.post(
                name: Self.endedNotification,
                object: nil,
                userInfo: progress.userInfo
            )
        }
        return progress
    }

    // MARK: - 取消信号同步（锁屏 / 灵动岛 AppIntent ↔ 主 App）

    /// 写入共享取消信号并广播通知（同时可供单测模拟锁屏「停止任务」点击）。
    @discardableResult
    func requestCancel(
        taskID: String? = nil,
        conversationID: UUID? = nil,
        now: Date = Date()
    ) -> MultiModeActivityCancelSignalStore.CancelSignalRecord {
        let resolvedTaskID = taskID ?? currentProgress?.taskID
        let resolvedConversationID = conversationID ?? currentProgress?.conversationID
        let record = cancelStore.writeCancelSignal(
            taskID: resolvedTaskID,
            conversationID: resolvedConversationID,
            now: now
        )
        var userInfo: [String: Any] = [
            "requestedAtTimestamp": record.requestedAtTimestamp
        ]
        if let tid = record.taskID { userInfo["taskID"] = tid }
        if let cid = record.conversationID { userInfo["conversationID"] = cid }
        notificationCenter.post(
            name: Self.cancelRequestedNotification,
            object: nil,
            userInfo: userInfo
        )
        return record
    }

    /// 检查当前是否存在匹配且未过期的取消信号。
    func hasPendingCancel(
        taskID: String? = nil,
        conversationID: UUID? = nil,
        now: Date = Date()
    ) -> Bool {
        cancelStore.isCancelRequested(
            forTaskID: taskID ?? currentProgress?.taskID,
            conversationID: conversationID ?? currentProgress?.conversationID,
            now: now
        )
    }

    /// 消费并清除匹配的取消信号。
    @discardableResult
    func consumePendingCancel(
        taskID: String? = nil,
        conversationID: UUID? = nil,
        now: Date = Date()
    ) -> MultiModeActivityCancelSignalStore.CancelSignalRecord? {
        cancelStore.consumeCancelSignal(
            forTaskID: taskID ?? currentProgress?.taskID,
            conversationID: conversationID ?? currentProgress?.conversationID,
            now: now
        )
    }

    /// 当前共享存储里未过期的取消信号(冷启动 / 回前台补偿检查用),不消费。
    func pendingCancelSignal(now: Date = Date()) -> MultiModeActivityCancelSignalStore.CancelSignalRecord? {
        cancelStore.pendingCancelSignal(now: now)
    }

    /// 已处理完取消后清掉共享信号,避免 5 分钟 TTL 内误伤同会话的下一轮任务。
    func clearPendingCancelSignal() {
        cancelStore.clear()
    }

    /// 灵动岛 / 锁屏「停止任务」信号是否命中 App 当前正在跑的这一轮。
    ///
    /// 与 `CancelSignalRecord.matches` 的宽松语义不同,这里是**严格匹配**:
    /// - 没有任务在跑 → 不取消;
    /// - 信号不带任何 ID(通配)→ 取消当前任务;
    /// - 信号 taskID 与当前轮 taskID 相同,或 conversationID 与当前会话相同(忽略大小写)→ 取消;
    /// - 其余(陈旧 Activity 的旧 taskID、别的会话)→ 不取消,防止误停新任务。
    nonisolated static func shouldCancelActiveRun(
        record: MultiModeActivityCancelSignalStore.CancelSignalRecord,
        activeTaskID: String?,
        activeConversationID: UUID?,
        isRunning: Bool
    ) -> Bool {
        guard isRunning else { return false }
        let recordTask = (record.taskID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let recordConv = (record.conversationID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if recordTask.isEmpty && recordConv.isEmpty { return true }
        let activeTask = (activeTaskID ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if !recordTask.isEmpty, !activeTask.isEmpty, recordTask == activeTask {
            return true
        }
        if !recordConv.isEmpty, let activeConversationID,
           recordConv.caseInsensitiveCompare(activeConversationID.uuidString) == .orderedSame {
            return true
        }
        return false
    }

    private func installCancelObserverIfNeeded() {
        guard cancelObserver == nil else { return }
        cancelObserver = notificationCenter.addObserver(
            forName: Self.cancelRequestedNotification,
            object: nil,
            queue: nil
        ) { [weak self] note in
            let taskID = note.userInfo?["taskID"] as? String
            let conversationID = note.userInfo?["conversationID"] as? String
            let timestamp = note.userInfo?["requestedAtTimestamp"] as? TimeInterval ?? Date().timeIntervalSince1970
            let record = MultiModeActivityCancelSignalStore.CancelSignalRecord(
                taskID: (taskID?.isEmpty == false) ? taskID : nil,
                conversationID: (conversationID?.isEmpty == false) ? conversationID : nil,
                requestedAtTimestamp: timestamp
            )
            if Thread.isMainThread {
                MainActor.assumeIsolated {
                    self?.handleCancelSignal(record)
                }
            } else {
                Task { @MainActor [weak self] in
                    self?.handleCancelSignal(record)
                }
            }
        }
    }

    private func handleCancelSignal(_ record: MultiModeActivityCancelSignalStore.CancelSignalRecord) {
        lastCancelSignal = record
        if var progress = currentProgress,
           !progress.completed,
           record.matches(taskID: progress.taskID, conversationID: progress.conversationID) {
            progress.cancelled = true
            progress.phase = "正在停止任务…"
            currentProgress = progress
        }
        onCancelRequested?(record)
    }
}
