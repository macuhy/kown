#if canImport(ActivityKit)
import ActivityKit
import Foundation
#if canImport(AppIntents)
import AppIntents
#endif

/// 全模式 Live Activity 的任务模式定义（与 `MultiModeActivityKind` 原始值一一对应）。
///
/// 保留于 `ios/Widgets/Shared/` 供主 App（`Kown`）与小组件扩展（`KownWidgets`）共享编译。
enum DeepTaskActivityMode: String, Codable, Hashable, CaseIterable, Sendable {
    case council
    case debate
    case tournament
    case deepResearch
    case meetingTranscription

    var displayName: String {
        switch self {
        case .council:              return "议会并发"
        case .debate:               return "多轮辩论"
        case .tournament:           return "擂台淘汰赛"
        case .deepResearch:         return "深入研究"
        case .meetingTranscription: return "实时会议纪要"
        }
    }

    var shortLabel: String {
        switch self {
        case .council:              return "议会"
        case .debate:               return "辩论"
        case .tournament:           return "擂台"
        case .deepResearch:         return "深入"
        case .meetingTranscription: return "会议"
        }
    }

    var symbolName: String {
        switch self {
        case .council:              return "person.3.fill"
        case .debate:               return "quote.bubble.fill"
        case .tournament:           return "trophy.fill"
        case .deepResearch:         return "brain.head.profile"
        case .meetingTranscription: return "waveform.and.mic"
        }
    }

    var defaultPhase: String {
        switch self {
        case .council:              return "多模型并发思考中…"
        case .debate:               return "多轮观点交锋中…"
        case .tournament:           return "擂台淘汰赛进行中…"
        case .deepResearch:         return "规划检索路径…"
        case .meetingTranscription: return "实时转写与纪要提炼中…"
        }
    }

    static func resolve(_ rawValue: String?) -> DeepTaskActivityMode {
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
}

/// 全模式 Live Activity 的属性定义（向后兼容原深入模式字段）。
///
/// 本文件被 **主 app target(Kown)** 和 **widget 扩展(KownWidgets)** 同时编译
/// (见 ios/project.yml 两个 target 的 sources),双方对同一 attributes 类型工作:
/// - 主 app:`LiveActivityController` 负责 start / update / end / cancel;
/// - 扩展:`DeepTaskLiveActivity` 负责锁屏卡片 + 灵动岛 UI 与交互式停止按钮。
///
/// 不要挪进 Sources/Kown — 那里同时被 SwiftPM / mac 编译,不该带 ActivityKit 依赖。
struct DeepTaskActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        /// 当前阶段文案(如「规划中…」「联网搜索…」「已完成」)。
        var phase: String
        /// 当前轮次(1 起;0 = 尚未进入轮次 / 开放式流)。
        var round: Int
        /// 总轮次上限(深入模式 12,多轮辩论/擂台按轮数,实时会议可为 0)。
        var totalRounds: Int
        /// 任务是否已结束。
        var completed: Bool
        /// 已回复模型数（议会/辩论/擂台并发进度）。
        var completedModels: Int
        /// 总参与模型数（0 表示非多模型计数模式）。
        var totalModels: Int
        /// 是否由用户从锁屏/灵动岛或 App 内手动停止。
        var cancelled: Bool
        /// 可选运行期模式覆盖值（兼容模式动态切换）。
        var modeRawValue: String?

        init(
            phase: String,
            round: Int,
            totalRounds: Int,
            completed: Bool,
            completedModels: Int = 0,
            totalModels: Int = 0,
            cancelled: Bool = false,
            modeRawValue: String? = nil
        ) {
            self.phase = phase
            self.round = max(0, round)
            self.totalRounds = max(0, totalRounds)
            self.completed = completed
            self.totalModels = max(0, totalModels)
            self.completedModels = min(max(0, completedModels), max(0, totalModels))
            self.cancelled = cancelled
            self.modeRawValue = modeRawValue
        }

        private enum CodingKeys: String, CodingKey {
            case phase
            case round
            case totalRounds
            case completed
            case completedModels
            case totalModels
            case cancelled
            case modeRawValue
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            self.phase = try container.decode(String.self, forKey: .phase)
            self.round = try container.decode(Int.self, forKey: .round)
            self.totalRounds = try container.decode(Int.self, forKey: .totalRounds)
            self.completed = try container.decode(Bool.self, forKey: .completed)
            self.completedModels = try container.decodeIfPresent(Int.self, forKey: .completedModels) ?? 0
            self.totalModels = try container.decodeIfPresent(Int.self, forKey: .totalModels) ?? 0
            self.cancelled = try container.decodeIfPresent(Bool.self, forKey: .cancelled) ?? false
            self.modeRawValue = try container.decodeIfPresent(String.self, forKey: .modeRawValue)
        }

        func resolvedMode(fallback: DeepTaskActivityMode) -> DeepTaskActivityMode {
            guard let modeRawValue, !modeRawValue.isEmpty else { return fallback }
            return DeepTaskActivityMode.resolve(modeRawValue)
        }

        var normalizedCompletedModels: Int {
            min(max(0, completedModels), max(0, totalModels))
        }

        /// 归一化进度比例（0...1），与 `MultiModeActivityProgress.progressFraction` 一致。
        var progressFraction: Double {
            if completed && !cancelled { return 1.0 }
            if totalModels > 0 {
                let modelRatio = Double(normalizedCompletedModels) / Double(totalModels)
                if totalRounds > 1 {
                    let effectiveRound = min(max(round, 1), totalRounds)
                    let priorRounds = round > 0 ? Double(effectiveRound - 1) : 0.0
                    return min(1.0, max(0.0, (priorRounds + modelRatio) / Double(totalRounds)))
                }
                return min(1.0, max(0.0, modelRatio))
            }
            if totalRounds > 0 {
                return min(1.0, max(0.0, Double(min(max(round, 0), totalRounds)) / Double(totalRounds)))
            }
            return 0.0
        }

        /// 锁屏卡片与展开灵动岛主进度摘要（如 `3/4 模型已回复 · 第 2 轮`）。
        var statusSummaryText: String {
            if cancelled { return "已停止" }
            if completed { return "已完成" }
            if totalModels > 0 {
                let base = "\(normalizedCompletedModels)/\(totalModels) 模型已回复"
                if totalRounds > 1 || round > 1 {
                    return "\(base) · 第 \(max(round, 1)) 轮"
                }
                return base
            }
            if totalRounds > 0 {
                return "第 \(min(max(round, 1), totalRounds))/\(totalRounds) 轮"
            }
            return phase
        }

        /// 灵动岛紧凑尾标（2-5 字符）。
        var compactTrailingText: String {
            if cancelled { return "已停" }
            if completed { return "完成" }
            if totalModels > 0 {
                return "\(normalizedCompletedModels)/\(totalModels)"
            }
            if totalRounds > 0 {
                return "\(min(max(round, 1), totalRounds))/\(totalRounds)"
            }
            return "实时"
        }
    }

    /// 任务标题(用户问题或会议标题截断)。
    var title: String
    /// 模式原始值（向后兼容旧版，默认 `deepResearch`）。
    var modeRawValue: String
    /// 关联会话 UUID 字符串，用于精准深链 `kown://open?id=<conversationID>`。
    var conversationID: String?
    /// 任务唯一标识，用于锁屏/灵动岛交互式停止按钮精准定位。
    var taskID: String

    init(
        title: String,
        mode: DeepTaskActivityMode = .deepResearch,
        conversationID: String? = nil,
        taskID: String = ""
    ) {
        self.title = title
        self.modeRawValue = mode.rawValue
        let cleanConv = conversationID?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.conversationID = (cleanConv?.isEmpty == false) ? cleanConv : nil
        let cleanTask = taskID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.taskID = cleanTask.isEmpty ? (self.conversationID ?? "") : cleanTask
    }

    var mode: DeepTaskActivityMode {
        DeepTaskActivityMode.resolve(modeRawValue)
    }

    /// 精准会话深链：`kown://open?id=<conversationID>`，缺省回退 `kown://ask`。
    var deepLinkURL: URL {
        guard let conversationID, !conversationID.isEmpty else {
            return URL(string: "kown://ask")!
        }
        var components = URLComponents()
        components.scheme = "kown"
        components.host = "open"
        components.queryItems = [URLQueryItem(name: "id", value: conversationID)]
        return components.url ?? URL(string: "kown://ask")!
    }
}

/// 锁屏 / 灵动岛「停止任务」取消信号共享写入器（与 `MultiModeActivityCancelSignalStore` 契约一致）。
enum LiveActivityCancelSignalBridge {
    static let appGroupID = "group.com.xiaobo.kown"
    static let storageKey = "kown.liveActivity.cancelSignal.v1"
    static let cancelRequestedNotification = Notification.Name("kown.multiModeActivity.cancelRequested")

    private struct CancelSignalPayload: Codable {
        var taskID: String?
        var conversationID: String?
        var requestedAtTimestamp: TimeInterval
    }

    static func recordAndNotify(taskID: String?, conversationID: String?) {
        let cleanTaskID = taskID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanConvID = conversationID?.trimmingCharacters(in: .whitespacesAndNewlines)
        let now = Date().timeIntervalSince1970
        let payload = CancelSignalPayload(
            taskID: (cleanTaskID?.isEmpty == false) ? cleanTaskID : nil,
            conversationID: (cleanConvID?.isEmpty == false) ? cleanConvID : nil,
            requestedAtTimestamp: now
        )
        if let data = try? JSONEncoder().encode(payload) {
            let defaults = UserDefaults(suiteName: appGroupID) ?? UserDefaults.standard
            defaults.set(data, forKey: storageKey)
        }
        var userInfo: [String: Any] = ["requestedAtTimestamp": now]
        if let tid = payload.taskID { userInfo["taskID"] = tid }
        if let cid = payload.conversationID { userInfo["conversationID"] = cid }
        NotificationCenter.default.post(
            name: cancelRequestedNotification,
            object: nil,
            userInfo: userInfo
        )
    }
}

#if canImport(AppIntents)
/// 锁屏 / 灵动岛交互式「停止任务」LiveActivityIntent。
///
/// 在主 App 进程后台静默执行（`openAppWhenRun = false`），写入共享取消信号并广播
/// `kown.multiModeActivity.cancelRequested`，同时由 `LiveActivityController` 立即刷新灵动岛状态。
@available(iOS 17.0, *)
struct StopLiveActivityTaskIntent: LiveActivityIntent {
    static var title: LocalizedStringResource { "停止任务" }
    static var description: IntentDescription {
        IntentDescription("从锁屏或灵动岛发送停止信号，中止当前正在执行的 Kown 任务。")
    }
    static var openAppWhenRun: Bool { false }

    @Parameter(title: "任务 ID")
    var taskID: String

    @Parameter(title: "会话 ID")
    var conversationID: String

    init() {
        self.taskID = ""
        self.conversationID = ""
    }

    init(taskID: String, conversationID: String? = nil) {
        self.taskID = taskID
        self.conversationID = conversationID ?? ""
    }

    func perform() async throws -> some IntentResult {
        LiveActivityCancelSignalBridge.recordAndNotify(
            taskID: taskID.isEmpty ? nil : taskID,
            conversationID: conversationID.isEmpty ? nil : conversationID
        )
        return .result()
    }
}
#endif
#endif
