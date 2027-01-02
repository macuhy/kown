import SwiftUI

/// 界面显示密度与渐进体验开关：轻量（Lite）隐藏低频高级运维项，专业（Pro）呈现完整控制面。
enum KownExperienceMode: String, CaseIterable, Identifiable, Sendable {
    case lite
    case pro

    static let storageKey = "kown.ui.experienceMode"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .lite: return "轻量 (Lite)"
        case .pro:  return "专业 (Pro)"
        }
    }

    var shortLabel: String {
        switch self {
        case .lite: return "Lite"
        case .pro:  return "Pro"
        }
    }

    var subtitle: String {
        switch self {
        case .lite: return "聚焦模型、Persona、技能与隐私同步，界面更清爽"
        case .pro:  return "展示全部 42 项工作台、评测、路由与高阶安全配置"
        }
    }

    /// 轻量模式下默认保留的高频设置页签（搜索时始终全量命中，不隐藏任何项）。
    static let liteSettingsTabs: Set<SettingsView.Tab> = [
        .providers, .modelDoctor, .webSearch,
        .prompts, .personas, .skills, .tts,
        .projectLaunchpad, .deliverables,
        .memory, .sync, .backup, .usage,
        .performance, .privacy, .updates
    ]
}

/// Workspace Hub 透传的活跃会话上下文快照（纯值类型，便于测试与跨工具复用）。
struct WorkspaceHubContext: Equatable, Sendable {
    let conversationID: UUID?
    let title: String
    let mode: ConversationMode?
    let turnCount: Int
    let isLiveContext: Bool
    let sourceText: String
    let deliverableSourceKind: DeliverableSourceKind
    let meetingTranscript: String
    let extractedTableCount: Int
    let supportsInteractiveBattle: Bool

    static func build(from conversation: Conversation?) -> WorkspaceHubContext {
        guard let conversation, !conversation.turns.isEmpty else {
            return WorkspaceHubContext(
                conversationID: conversation?.id,
                title: conversation?.title ?? MeetingWorkflowExampleCopy.title,
                mode: conversation?.mode,
                turnCount: 0,
                isLiveContext: false,
                sourceText: "# 结论\n当前会话暂无问答内容。开始任意对话后，Workspace Hub 会自动将活跃会话上下文透传至会议闭环与交付物工作台。",
                deliverableSourceKind: .research,
                meetingTranscript: MeetingWorkflowExampleCopy.transcript,
                extractedTableCount: 0,
                supportsInteractiveBattle: false
            )
        }

        let cleanTitle = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanTitle.isEmpty ? "当前会话" : cleanTitle
        let markdown = ConversationExporter.markdown(for: conversation, sanitization: .disabled)
        let tables = TableDataExporter.extractTables(from: conversation, sanitization: .disabled).tables

        let transcriptLines = conversation.turns.enumerated().map { idx, turn -> String in
            let q = turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = turn.chairSummary
                ?? turn.summaryText
                ?? turn.synthesizedConclusion?.text
                ?? turn.responses.values.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                ?? ""
            return "第\(idx + 1)轮 议题：\(q)\n结论要点：\(String(answer.prefix(600)))"
        }.joined(separator: "\n\n")

        let sourceKind: DeliverableSourceKind
        switch conversation.mode {
        case .council, .debate, .compare, .tournament:
            sourceKind = .research
        case .direct, .structured, .translate:
            sourceKind = .answer
        }

        let battleCapable: Bool
        switch conversation.mode {
        case .compare, .council, .debate, .tournament:
            battleCapable = true
        default:
            battleCapable = conversation.turns.contains { $0.responses.count >= 2 }
        }

        return WorkspaceHubContext(
            conversationID: conversation.id,
            title: title,
            mode: conversation.mode,
            turnCount: conversation.turns.count,
            isLiveContext: true,
            sourceText: markdown,
            deliverableSourceKind: sourceKind,
            meetingTranscript: transcriptLines,
            extractedTableCount: tables.count,
            supportsInteractiveBattle: battleCapable
        )
    }
}

/// 独立一级「AI 工作台中心（Workspace Hub）」四大业务分区。
enum WorkspaceHubSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case inboxAndAutonomous
    case meetingAndDeliverables
    case modelInsightsAndEval
    case skillsAndAutomation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inboxAndAutonomous:     return "收件箱与自主运行"
        case .meetingAndDeliverables: return "会议与交付创作"
        case .modelInsightsAndEval:   return "模型洞察与评测"
        case .skillsAndAutomation:    return "技能与自动化模板"
        }
    }

    var shortTitle: String {
        switch self {
        case .inboxAndAutonomous:     return "自主运行"
        case .meetingAndDeliverables: return "会议交付"
        case .modelInsightsAndEval:   return "洞察评测"
        case .skillsAndAutomation:    return "技能模板"
        }
    }

    var subtitle: String {
        switch self {
        case .inboxAndAutonomous:     return "项目启动台、AI 待办、Agent 运行审批、连接器与跨设备配对"
        case .meetingAndDeliverables: return "社媒创作中心、会议闭环、交付物、SafeShare、画廊盲测、双人播客与同传"
        case .modelInsightsAndEval:   return "模型体检、胜率榜、回归评测、用量与成本预算"
        case .skillsAndAutomation:    return "技能库、技能包市场、流程模板、自动化与定时任务"
        }
    }

    var symbol: String {
        switch self {
        case .inboxAndAutonomous:     return "tray.full.fill"
        case .meetingAndDeliverables: return "doc.text.magnifyingglass"
        case .modelInsightsAndEval:   return "chart.bar.xaxis"
        case .skillsAndAutomation:    return "wand.and.stars"
        }
    }

    var tint: Color {
        switch self {
        case .inboxAndAutonomous:     return Color(red: 0.18, green: 0.52, blue: 0.84)
        case .meetingAndDeliverables: return Color(red: 0.88, green: 0.46, blue: 0.18)
        case .modelInsightsAndEval:   return Color(red: 0.10, green: 0.66, blue: 0.56)
        case .skillsAndAutomation:    return Color(red: 0.56, green: 0.40, blue: 0.86)
        }
    }

    var tools: [WorkspaceHubTool] {
        switch self {
        case .inboxAndAutonomous:
            return [.projectLaunchpad, .taskInbox, .agentRuns, .connectorHub, .devicePairing]
        case .meetingAndDeliverables:
            return [
                .socialMediaHub, .socialXhsCarousel, .socialWechatStudio, .socialThreadComposer,
                .socialVideoTeleprompter, .socialAudiogramQuote, .socialHotTopicRadar,
                .meetingWorkflow, .deliverables, .safeShareStudio, .storePreviewStage,
                .imageArena, .podcastStudio, .duoInterpreter
            ]
        case .modelInsightsAndEval:
            return [.modelDoctor, .leaderboard, .eval, .usageDashboard, .costBudget, .evidenceCoverage]
        case .skillsAndAutomation:
            return [.skillsLibrary, .skillPackages, .workflowTemplates, .automationTemplates, .scheduler, .chains]
        }
    }
}

/// Workspace Hub 顶部四大旗舰新功能一键直达入口（点击直接弹出对应工作台 Sheet）。
enum WorkspaceHubFlagshipLauncher: String, CaseIterable, Identifiable, Hashable, Sendable {
    case imageArena
    case podcastStudio
    case duoInterpreter
    case devicePairing

    var id: String { rawValue }

    var tool: WorkspaceHubTool {
        switch self {
        case .imageArena:     return .imageArena
        case .podcastStudio:  return .podcastStudio
        case .duoInterpreter: return .duoInterpreter
        case .devicePairing:  return .devicePairing
        }
    }

    var title: String {
        switch self {
        case .imageArena:     return "多模型画廊盲测工坊"
        case .podcastStudio:  return "双人播客音频简报"
        case .duoInterpreter: return "面对面双屏实时同传"
        case .devicePairing:  return "跨设备扫码加密配对"
        }
    }

    var shortTitle: String {
        switch self {
        case .imageArena:     return "画廊盲测"
        case .podcastStudio:  return "双人播客"
        case .duoInterpreter: return "双屏同传"
        case .devicePairing:  return "扫码配对"
        }
    }

    var subtitle: String {
        switch self {
        case .imageArena:     return "多厂商并发出图 · 参考图微调 · 盲测投票"
        case .podcastStudio:  return "会话/知识库一键转双主播 .m4a 试听导出"
        case .duoInterpreter: return "180° 面对面分屏 · 自动切语种实时语音翻译"
        case .devicePairing:  return "60 秒 AES-256-GCM 离线二维码同步密钥"
        }
    }

    var badge: String {
        switch self {
        case .imageArena:     return "Image Arena"
        case .podcastStudio:  return "Podcast Studio"
        case .duoInterpreter: return "Duo 180°"
        case .devicePairing:  return "E2E 密钥"
        }
    }

    var symbol: String {
        tool.symbol
    }

    var tint: Color {
        switch self {
        case .imageArena:     return Color(red: 0.86, green: 0.42, blue: 0.22)
        case .podcastStudio:  return Color(red: 0.56, green: 0.36, blue: 0.88)
        case .duoInterpreter: return Color(red: 0.16, green: 0.50, blue: 0.88)
        case .devicePairing:  return Color(red: 0.08, green: 0.62, blue: 0.56)
        }
    }
}

/// Workspace Hub 内的具体生产力工作台工具。
enum WorkspaceHubTool: String, CaseIterable, Identifiable, Hashable, Sendable {
    // 1. 收件箱与自主运行
    case projectLaunchpad
    case taskInbox
    case agentRuns
    case connectorHub
    case devicePairing
    // 2. 会议与交付创作（含社媒创作中心与核心工坊直达）
    case socialMediaHub
    case socialXhsCarousel
    case socialWechatStudio
    case socialThreadComposer
    case socialVideoTeleprompter
    case socialAudiogramQuote
    case socialHotTopicRadar
    case meetingWorkflow
    case deliverables
    case safeShareStudio
    case storePreviewStage
    case imageArena
    case podcastStudio
    case duoInterpreter
    // 3. 模型洞察与评测
    case modelDoctor
    case leaderboard
    case eval
    case usageDashboard
    case costBudget
    case evidenceCoverage
    // 4. 技能与自动化模板
    case skillsLibrary
    case skillPackages
    case workflowTemplates
    case automationTemplates
    case scheduler
    case chains

    var id: String { rawValue }

    var title: String {
        switch self {
        case .projectLaunchpad:    return "项目启动台"
        case .taskInbox:           return "AI 待办收件箱"
        case .agentRuns:           return "Agent 运行中心"
        case .connectorHub:        return "连接器总览"
        case .devicePairing:           return "跨设备扫码加密配对"
        case .socialMediaHub:          return "社媒创作中心"
        case .socialXhsCarousel:       return "小红书轮播工坊"
        case .socialWechatStudio:      return "公众号与朋友圈"
        case .socialThreadComposer:    return "X 串推 / 微博拆楼"
        case .socialVideoTeleprompter: return "短视频提词器"
        case .socialAudiogramQuote:    return "声波视频与金句"
        case .socialHotTopicRadar:     return "社媒热点雷达"
        case .meetingWorkflow:         return "会议闭环工作台"
        case .deliverables:        return "交付物工作室"
        case .safeShareStudio:     return "SafeShare 对战分享 & 表格导出"
        case .storePreviewStage:   return "宣传预览舞台"
        case .imageArena:          return "多模型画廊盲测工坊"
        case .podcastStudio:       return "双人播客音频简报"
        case .duoInterpreter:      return "面对面双屏实时同传"
        case .modelDoctor:         return "模型体检"
        case .leaderboard:         return "模型胜率榜"
        case .eval:                return "回归评测台"
        case .usageDashboard:      return "用量仪表盘"
        case .costBudget:          return "成本预算中心"
        case .evidenceCoverage:    return "证据覆盖审计"
        case .skillsLibrary:       return "技能库"
        case .skillPackages:       return "技能包市场"
        case .workflowTemplates:   return "流程模板市场"
        case .automationTemplates: return "自动化模板"
        case .scheduler:           return "定时任务"
        case .chains:              return "Prompt 流水线"
        }
    }

    var symbol: String {
        switch self {
        case .projectLaunchpad:    return "rectangle.3.group.bubble.left.fill"
        case .taskInbox:           return "tray.full.fill"
        case .agentRuns:           return "list.bullet.rectangle.portrait"
        case .connectorHub:        return "point.3.connected.trianglepath.dotted"
        case .devicePairing:           return "qrcode.viewfinder"
        case .socialMediaHub:          return "megaphone.fill"
        case .socialXhsCarousel:       return "square.stack.3d.up.fill"
        case .socialWechatStudio:      return "doc.richtext.fill"
        case .socialThreadComposer:    return "text.bubble.fill"
        case .socialVideoTeleprompter: return "video.fill"
        case .socialAudiogramQuote:    return "waveform.circle.fill"
        case .socialHotTopicRadar:     return "flame.fill"
        case .meetingWorkflow:         return "person.2.wave.2"
        case .deliverables:        return "shippingbox.and.arrow.backward.fill"
        case .safeShareStudio:     return "shield.checkered"
        case .storePreviewStage:   return "rectangle.grid.2x2.fill"
        case .imageArena:          return "photo.stack.fill"
        case .podcastStudio:       return "headphones.circle.fill"
        case .duoInterpreter:      return "character.bubble.fill"
        case .modelDoctor:         return "stethoscope"
        case .leaderboard:         return "trophy.fill"
        case .eval:                return "checklist"
        case .usageDashboard:      return "chart.line.uptrend.xyaxis"
        case .costBudget:          return "chart.pie.fill"
        case .evidenceCoverage:    return "checkmark.shield.fill"
        case .skillsLibrary:       return "wand.and.stars"
        case .skillPackages:       return "shippingbox.fill"
        case .workflowTemplates:   return "square.stack.3d.up.badge.plus"
        case .automationTemplates: return "calendar.badge.plus"
        case .scheduler:           return "clock.badge"
        case .chains:              return "arrow.triangle.branch"
        }
    }

    var section: WorkspaceHubSection {
        switch self {
        case .projectLaunchpad, .taskInbox, .agentRuns, .connectorHub, .devicePairing:
            return .inboxAndAutonomous
        case .socialMediaHub, .socialXhsCarousel, .socialWechatStudio, .socialThreadComposer,
             .socialVideoTeleprompter, .socialAudiogramQuote, .socialHotTopicRadar,
             .meetingWorkflow, .deliverables, .safeShareStudio, .storePreviewStage,
             .imageArena, .podcastStudio, .duoInterpreter:
            return .meetingAndDeliverables
        case .modelDoctor, .leaderboard, .eval, .usageDashboard, .costBudget, .evidenceCoverage:
            return .modelInsightsAndEval
        case .skillsLibrary, .skillPackages, .workflowTemplates, .automationTemplates, .scheduler, .chains:
            return .skillsAndAutomation
        }
    }

    /// 是否属于 0.39.0 社媒创作工坊分组（用于在工作台侧栏与移动端清晰区分社媒与交付/多模态）。
    var isSocialStudioTool: Bool {
        switch self {
        case .socialMediaHub, .socialXhsCarousel, .socialWechatStudio, .socialThreadComposer,
             .socialVideoTeleprompter, .socialAudiogramQuote, .socialHotTopicRadar:
            return true
        default:
            return false
        }
    }

    /// 快捷社媒工坊对应的 `SocialWorkshopSlot`（`socialMediaHub` 为总控台本身，返回 nil）。
    var mappedSocialWorkshopSlot: SocialWorkshopSlot? {
        switch self {
        case .socialXhsCarousel:       return .xhsCarousel
        case .socialWechatStudio:      return .wechatMoments
        case .socialThreadComposer:    return .xThreadWeibo
        case .socialVideoTeleprompter: return .videoTeleprompter
        case .socialAudiogramQuote:    return .podcastAudiogram
        case .socialHotTopicRadar:     return .hotTopicRadar
        default:                       return nil
        }
    }

    /// 关键词检索匹配（支持中英文标题、分类与社媒别名）。
    func matches(query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map(String.init)
        let extraKeywords: String = isSocialStudioTool ? "社媒 social 创作 运营 自媒体" : ""
        let haystack = "\(title) \(rawValue) \(section.title) \(section.shortTitle) \(extraKeywords)"
        return tokens.allSatisfy { haystack.localizedCaseInsensitiveContains($0) }
    }

    /// 过滤某个分区下匹配检索词的工具列表。
    static func filteredTools(in section: WorkspaceHubSection, query: String) -> [WorkspaceHubTool] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return section.tools }
        return section.tools.filter { $0.matches(query: trimmed) }
    }

    /// 跨全部分区检索匹配工具。
    static func filteredToolsAcrossAllSections(query: String) -> [WorkspaceHubTool] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return allCases }
        return allCases.filter { $0.matches(query: trimmed) }
    }
}

/// Workspace Hub 顶部 Chrome 与内嵌社媒工坊身份策略（纯值，便于单测）。
enum WorkspaceHubChromePolicy {
    /// 选中内嵌社媒工坊（且未在检索、未手动展开）时，把冗长横幅 / 旗舰卡 / 分类头折叠为紧凑单行工具栏。
    static func usesCompactSocialChrome(
        selectedTool: WorkspaceHubTool,
        searchQuery: String,
        userExpandedChrome: Bool
    ) -> Bool {
        guard selectedTool.isSocialStudioTool, !userExpandedChrome else { return false }
        return searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 紧凑单行工具栏高度（≥ 44pt 触控热区 + 上下 4pt）。
    static let compactSocialChromeHeight: CGFloat = 52

    /// 内嵌社媒工坊的视图身份：只绑定会话与工坊类型，后台新增轮次不再重建工坊、清空用户正在编辑的 `@State` 草稿。
    static func embeddedSocialWorkshopIdentity(slot: SocialWorkshopSlot?, conversationID: UUID?) -> String {
        let conv = conversationID?.uuidString ?? "empty"
        guard let slot else { return "hub-social-\(conv)" }
        return "hub-social-slot-\(slot.rawValue)-\(conv)"
    }

    /// 7.6" 内屏书本展开态（951×669 纵向物理折痕）且未选中社媒子工坊时，启用「左目录 + 24pt 折痕槽 + 右工具」50/50 双栏；
    /// 选中社媒子工坊时自动交还整幅 951pt 双屏给子工坊的 50/50 预览+编辑双栏。
    static func usesDuoInnerSplitLayout(
        context: iPhoneDuoLayoutContext,
        selectedTool: WorkspaceHubTool
    ) -> Bool {
        context.posture == .innerUnfolded && context.hasVerticalHinge && !selectedTool.isSocialStudioTool
    }
}

/// AI 工作台中心「收藏置顶 & 最近使用」持久化快捷访问存储（支持独立 `UserDefaults` 注入单测）。
@MainActor
@Observable
final class WorkspaceHubQuickAccessStore {
    static let shared = WorkspaceHubQuickAccessStore()
    static let maxPinnedCount = 8
    static let maxRecentCount = 6

    struct QuickAccessEntry: Identifiable, Equatable, Sendable {
        var id: String { tool.rawValue }
        let tool: WorkspaceHubTool
        let isPinned: Bool
    }

    private(set) var pinnedTools: [WorkspaceHubTool] = []
    private(set) var recentTools: [WorkspaceHubTool] = []

    private let defaults: UserDefaults
    private let pinnedKey: String
    private let recentKey: String

    init(
        userDefaults: UserDefaults = .standard,
        keyPrefix: String = "kown.workspaceHub.quickAccess"
    ) {
        self.defaults = userDefaults
        self.pinnedKey = "\(keyPrefix).pinned"
        self.recentKey = "\(keyPrefix).recent"
        reload()
    }

    func reload() {
        let savedPinned = (defaults.stringArray(forKey: pinnedKey) ?? [])
            .compactMap(WorkspaceHubTool.init(rawValue:))
        let savedRecent = (defaults.stringArray(forKey: recentKey) ?? [])
            .compactMap(WorkspaceHubTool.init(rawValue:))
        pinnedTools = Array(Self.deduped(savedPinned).prefix(Self.maxPinnedCount))
        recentTools = Array(Self.deduped(savedRecent).prefix(Self.maxRecentCount))
    }

    func isPinned(_ tool: WorkspaceHubTool) -> Bool {
        pinnedTools.contains(tool)
    }

    /// 切换工具置顶状态；返回切换后是否处于置顶状态。
    @discardableResult
    func togglePin(_ tool: WorkspaceHubTool) -> Bool {
        if let idx = pinnedTools.firstIndex(of: tool) {
            pinnedTools.remove(at: idx)
            persist()
            return false
        }
        pinnedTools.insert(tool, at: 0)
        if pinnedTools.count > Self.maxPinnedCount {
            pinnedTools = Array(pinnedTools.prefix(Self.maxPinnedCount))
        }
        persist()
        return true
    }

    /// 记录一次工具访问（置顶到最近使用队列首位并自动去重）。
    func recordVisit(_ tool: WorkspaceHubTool) {
        recentTools.removeAll { $0 == tool }
        recentTools.insert(tool, at: 0)
        if recentTools.count > Self.maxRecentCount {
            recentTools = Array(recentTools.prefix(Self.maxRecentCount))
        }
        persist()
    }

    func clearRecents() {
        recentTools.removeAll()
        persist()
    }

    /// 合并后的快捷访问队列：收藏置顶优先，其余最近访问紧随其后（零重复）。
    var quickAccessEntries: [QuickAccessEntry] {
        var result: [QuickAccessEntry] = pinnedTools.map {
            QuickAccessEntry(tool: $0, isPinned: true)
        }
        let pinnedSet = Set(pinnedTools)
        for tool in recentTools where !pinnedSet.contains(tool) {
            result.append(QuickAccessEntry(tool: tool, isPinned: false))
        }
        return result
    }

    private func persist() {
        defaults.set(pinnedTools.map(\.rawValue), forKey: pinnedKey)
        defaults.set(recentTools.map(\.rawValue), forKey: recentKey)
    }

    private static func deduped(_ tools: [WorkspaceHubTool]) -> [WorkspaceHubTool] {
        var seen = Set<WorkspaceHubTool>()
        return tools.filter { seen.insert($0).inserted }
    }
}

/// 独立一级「AI 工作台中心（Workspace Hub）」。
/// 以四大业务分区整合全部高频生产力工作台，并自动将当前活跃会话上下文透传给会议、交付物与安全分享模块。
struct WorkspaceHubView: View {
    @Bindable var viewModel: AppViewModel
    var initialSection: WorkspaceHubSection = .inboxAndAutonomous
    var initialTool: WorkspaceHubTool? = nil
    var onOpenSettings: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var duoViewport
    @State private var selectedSection: WorkspaceHubSection
    @State private var selectedTool: WorkspaceHubTool
    @State private var toolSearchQuery: String = ""
    @State private var showOnboarding = false
    @State private var showStorePreviewStage = false
    @State private var storeStageInitialStoreMode = false
    @State private var activeFlagshipSheet: WorkspaceHubFlagshipLauncher?
    @State private var activeSocialRequest: SocialStudioTurnRequest?
    @State private var safeShareStatus: String?
    @State private var safeShareSanitizeEnabled: Bool = ExportSanitizer.isDefaultEnabled
    @State private var battleBlindDefault: Bool = true
    @State private var expandsSocialHubChrome = false
    @State private var hubBodyFrameInGlobal: CGRect = .zero
    @State private var podcastShareAnchor = DuoShareAnchorBox()
    @State private var quickAccess = WorkspaceHubQuickAccessStore.shared
    @ObservedObject private var podcastController = PodcastPlayerController.shared

    init(
        viewModel: AppViewModel,
        initialSection: WorkspaceHubSection = .inboxAndAutonomous,
        initialTool: WorkspaceHubTool? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.initialSection = initialSection
        self.initialTool = initialTool
        self.onOpenSettings = onOpenSettings
        let resolvedTool = initialTool ?? initialSection.tools.first ?? .projectLaunchpad
        _selectedSection = State(initialValue: resolvedTool.section)
        _selectedTool = State(initialValue: resolvedTool)
    }

    private var hubContext: WorkspaceHubContext {
        WorkspaceHubContext.build(from: viewModel.selectedConversation)
    }

    var body: some View {
        NavigationStack {
            #if os(macOS)
            desktopLayout
                .frame(minWidth: 820, idealWidth: 1020, minHeight: 620, idealHeight: 720)
            #else
            mobileLayout
                .navigationTitle("AI 工作台中心")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar(usesCompactSocialChrome ? .hidden : .visible, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { dismiss() }
                    }
                    ToolbarItem(placement: .automatic) {
                        Button {
                            showOnboarding = true
                        } label: {
                            Label("配 Key", systemImage: "key.fill")
                        }
                    }
                }
            #endif
        }
        .onAppear {
            quickAccess.recordVisit(selectedTool)
        }
        .onChange(of: selectedTool) { _, newTool in
            quickAccess.recordVisit(newTool)
        }
        .kownEraseToAnyView()
        .sheet(isPresented: $showOnboarding) {
            OnboardingWizardView(
                viewModel: viewModel,
                onOpenSettings: onOpenSettings.map { openSettings in
                    {
                        SheetTransitionCoordinator.dismissThenRun(
                            dismiss: { dismiss() },
                            followUp: openSettings
                        )
                    }
                }
            )
        }
        .kownEraseToAnyView()
        .sheet(item: $activeFlagshipSheet) { launcher in
            flagshipSheetView(for: launcher)
        }
        .sheet(isPresented: $showStorePreviewStage) {
            StorePreviewStageView(
                initialStoreMode: storeStageInitialStoreMode,
                onAskQuestion: { question in
                    launchStageQuestion(question)
                }
            )
        }
        .kownEraseToAnyView()
        .sheet(item: $activeSocialRequest) { req in
            SocialStudioRouterSheet(
                viewModel: viewModel,
                request: req,
                onDismissParent: {
                    activeSocialRequest = nil
                    dismiss()
                }
            )
            #if os(iOS)
            .presentationDetents([.large])
            .presentationSizing(.page)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationContentInteraction(.scrolls)
            #endif
        }
        .kownEraseToAnyView()
    }

    @ViewBuilder
    private func flagshipSheetView(for launcher: WorkspaceHubFlagshipLauncher) -> some View {
        switch launcher {
        case .imageArena:
            ImageArenaStudioSheetView(viewModel: viewModel)
        case .podcastStudio:
            PodcastStudioSheet(controller: podcastController, viewModel: viewModel)
        case .duoInterpreter:
            // 同传进行中禁止系统下拉手势关闭：防对面访客滑动语种条时误触把整场同传关掉，仅可经工具栏「关闭」退出。
            DuoInterpreterView(viewModel: viewModel, onClose: {
                activeFlagshipSheet = nil
            })
            .interactiveDismissDisabled(true)
            #if os(macOS)
            .frame(minWidth: 560, minHeight: 680)
            #endif
        case .devicePairing:
            DevicePairingSheetView(viewModel: viewModel)
        }
    }

    // MARK: - Desktop Split Layout

    #if os(macOS)
    private var desktopLayout: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(selectedSection.tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI 工作台中心")
                            .font(.headline.weight(.bold))
                        Text("4 大业务分区 · 透传会话上下文")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                hubSearchField

                if toolSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   !quickAccess.quickAccessEntries.isEmpty {
                    quickAccessCompactSection
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        let visibleSections = WorkspaceHubSection.allCases.compactMap { section -> (WorkspaceHubSection, [WorkspaceHubTool])? in
                            let tools = WorkspaceHubTool.filteredTools(in: section, query: toolSearchQuery)
                            return tools.isEmpty ? nil : (section, tools)
                        }
                        if visibleSections.isEmpty {
                            VStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                    .font(.title3)
                                    .foregroundStyle(.secondary)
                                Text("未找到匹配的工作台工具")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(.secondary)
                                Button("清空搜索") { toolSearchQuery = "" }
                                    .buttonStyle(.bordered)
                                    .controlSize(.small)
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                        } else {
                            ForEach(visibleSections, id: \.0.id) { section, tools in
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        Image(systemName: section.symbol)
                                            .font(.caption2.weight(.bold))
                                            .foregroundStyle(section.tint)
                                        Text(section.title)
                                            .font(.caption.weight(.bold))
                                            .foregroundStyle(.secondary)
                                        Spacer(minLength: 4)
                                        Text("\(tools.count)")
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(.tertiary)
                                    }
                                    .padding(.horizontal, 6)

                                    ForEach(tools) { tool in
                                        let active = selectedTool == tool
                                        let pinned = quickAccess.isPinned(tool)
                                        HStack(spacing: 4) {
                                            Button {
                                                selectedSection = section
                                                selectedTool = tool
                                            } label: {
                                                HStack(spacing: 8) {
                                                    Image(systemName: tool.symbol)
                                                        .font(.caption.weight(.bold))
                                                        .foregroundStyle(active ? .white : section.tint)
                                                        .frame(width: 24, height: 24)
                                                        .background(active ? section.tint : section.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                                    Text(tool.title)
                                                        .font(.callout.weight(active ? .semibold : .regular))
                                                        .foregroundStyle(active ? .primary : .secondary)
                                                        .lineLimit(1)
                                                    Spacer(minLength: 0)
                                                    if tool.isSocialStudioTool {
                                                        Text("社媒")
                                                            .font(.system(size: 9, weight: .bold))
                                                            .foregroundStyle(colorScheme == .dark ? Color(red: 1.0, green: 0.62, blue: 0.64) : Color(red: 0.84, green: 0.20, blue: 0.26))
                                                            .padding(.horizontal, 5)
                                                            .padding(.vertical, 1.5)
                                                            .background(Color(red: 0.94, green: 0.25, blue: 0.34).opacity(colorScheme == .dark ? 0.24 : 0.12), in: Capsule())
                                                    }
                                                }
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 6)
                                                .background(active ? section.tint.opacity(colorScheme == .dark ? 0.22 : 0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel("切换到\(tool.title)")

                                            Button {
                                                _ = quickAccess.togglePin(tool)
                                            } label: {
                                                Image(systemName: pinned ? "pin.fill" : "pin")
                                                    .font(.system(size: 10, weight: .semibold))
                                                    .foregroundStyle(pinned ? section.tint : Color.secondary.opacity(0.45))
                                                    .frame(width: 22, height: 22)
                                                    .contentShape(Rectangle())
                                            }
                                            .buttonStyle(.plain)
                                            .accessibilityLabel(pinned ? "取消置顶\(tool.title)" : "置顶收藏\(tool.title)")
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                Divider()

                HStack(spacing: 8) {
                    Button {
                        showOnboarding = true
                    } label: {
                        Label("粘贴 Key", systemImage: "bolt.shield.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    if let onOpenSettings {
                        Button {
                            SheetTransitionCoordinator.dismissThenRun(
                                dismiss: { dismiss() },
                                followUp: onOpenSettings
                            )
                        } label: {
                            Label("设置", systemImage: "gearshape")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(16)
            .frame(width: 256)
            .background(.ultraThinMaterial)

            Divider()

            VStack(spacing: 0) {
                let compactSocial = usesCompactSocialChrome
                HStack(spacing: 12) {
                    contextBanner
                    if selectedTool.isSocialStudioTool {
                        socialChromeToggleButton(compact: compactSocial)
                    }
                    // 内嵌社媒工坊激活时把 Esc 让给工坊自身「完成」（返回社媒中心），避免一键关掉整个工作台。
                    if selectedTool.isSocialStudioTool {
                        Button("完成") { dismiss() }
                            .buttonStyle(.borderedProminent)
                            .tint(selectedSection.tint)
                            .accessibilityLabel("完成并关闭 AI 工作台中心")
                    } else {
                        Button("完成") { dismiss() }
                            .buttonStyle(.borderedProminent)
                            .tint(selectedSection.tint)
                            .keyboardShortcut(.cancelAction)
                            .accessibilityLabel("完成并关闭 AI 工作台中心")
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, compactSocial ? 6 : 12)
                .background(.thinMaterial)

                if !compactSocial {
                    flagshipQuickLaunchStrip
                        .padding(.horizontal, 18)
                        .padding(.bottom, 10)
                        .background(.thinMaterial)
                }

                Divider()

                toolContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.platformWindowBackground)
        }
    }
    #endif

    // MARK: - Mobile Layout

    #if os(iOS)
    private var mobileLayout: some View {
        let usesInnerSplit = WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(
            context: duoContext,
            selectedTool: selectedTool
        )
        return Group {
            if usesInnerSplit {
                duoInnerVerticalHingeSplitLayout
            } else {
                VStack(spacing: 0) {
                    if usesCompactSocialChrome {
                        compactSocialChromeBar
                    } else {
                        mobileFullChrome
                    }

                    Divider()

                    toolContent
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .kownSocialReclaimOuterStatusColumn()
                }
                .kownEraseToAnyView()
            }
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            if frame.width > 100, frame.height > 100,
               abs(hubBodyFrameInGlobal.width - frame.width) > 1
                || abs(hubBodyFrameInGlobal.height - frame.height) > 1
                || abs(hubBodyFrameInGlobal.minX - frame.minX) > 1 {
                hubBodyFrameInGlobal = frame
            }
        }
        .kownSocialFullBleedWindowBackground()
    }

    /// 7.6" 内屏书本展开态（951×669 竖折痕）：左目录列表 + 24pt 物理折痕安全槽 + 右工具内容，零卡片压折痕。
    private var duoInnerVerticalHingeSplitLayout: some View {
        let effectiveFrame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: hubBodyFrameInGlobal,
            fallbackContext: duoContext
        )
        let splitMode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: duoContext,
            viewport: duoViewport,
            containerFrameInGlobal: effectiveFrame
        )
        let panes: (left: CGFloat, gutter: CGFloat, right: CGFloat) = {
            if case .verticalHingeSideBySide(let l, let g, let r) = splitMode {
                return (l, g, r)
            }
            let fallback = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(
                totalWidth: max(600, effectiveFrame.width),
                hingeGutter: iPhoneDuoSpec.innerHingeSafeGutter
            )
            return (fallback.chatWidth, iPhoneDuoSpec.innerHingeSafeGutter, fallback.workbenchWidth)
        }()

        return HStack(spacing: 0) {
            duoInnerDirectoryPane
                .frame(width: panes.left)
                .background(.ultraThinMaterial)
                .kownEraseToAnyView()

            DuoHingeGutterDivider(width: panes.gutter, axis: .verticalCrease)

            toolContent
                .frame(width: panes.right)
                .frame(maxHeight: .infinity)
                .background(Color.platformWindowBackground)
                .kownEraseToAnyView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kownEraseToAnyView()
    }

    private var duoInnerDirectoryPane: some View {
        let visibleSections = WorkspaceHubSection.allCases.compactMap { section -> (WorkspaceHubSection, [WorkspaceHubTool])? in
            let tools = WorkspaceHubTool.filteredTools(in: section, query: toolSearchQuery)
            return tools.isEmpty ? nil : (section, tools)
        }
        return VStack(alignment: .leading, spacing: 10) {
            contextBanner
            hubSearchField
            if toolSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
               !quickAccess.quickAccessEntries.isEmpty {
                quickAccessCompactSection
            }
            flagshipQuickLaunchStrip

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    if visibleSections.isEmpty {
                        VStack(spacing: 8) {
                            Text("未找到匹配的工作台工具")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Button("清空搜索") { toolSearchQuery = "" }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 20)
                    } else {
                        ForEach(visibleSections, id: \.0.id) { section, tools in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Image(systemName: section.symbol)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(section.tint)
                                    Text(section.title)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                    Text("\(tools.count)")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 6)

                                ForEach(tools) { tool in
                                    let active = selectedTool == tool
                                    Button {
                                        selectedSection = section
                                        selectedTool = tool
                                        if tool.isSocialStudioTool {
                                            expandsSocialHubChrome = false
                                        }
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: tool.symbol)
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(active ? .white : section.tint)
                                                .frame(width: 24, height: 24)
                                                .background(active ? section.tint : section.tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                            Text(tool.title)
                                                .font(.callout.weight(active ? .semibold : .regular))
                                                .foregroundStyle(active ? .primary : .secondary)
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 8)
                                        .frame(minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
                                        .background(active ? section.tint.opacity(colorScheme == .dark ? 0.22 : 0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("切换到\(tool.title)")
                                }
                            }
                        }
                    }
                }
            }
        }
        .padding(14)
        .kownEraseToAnyView()
    }

    /// 选中内嵌社媒工坊时的紧凑单行工具栏：关闭工作台 + 展开目录 + 社媒工坊快切胶囊 + 独立弹窗入口，消除 3~4 层叠栈 Chrome。
    private var compactSocialChromeBar: some View {
        let socialTools = WorkspaceHubTool.allCases.filter(\.isSocialStudioTool)
        return HStack(spacing: 6) {
            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .frame(width: iPhoneDuoChromeMetrics.minimumTouchTarget, height: iPhoneDuoChromeMetrics.minimumTouchTarget)
                    .background(Color.platformControlBackground.opacity(0.75), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭 AI 工作台中心")

            socialChromeToggleButton(compact: true)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(socialTools) { tool in
                        let active = selectedTool == tool
                        Button {
                            selectedTool = tool
                        } label: {
                            Label(tool.title, systemImage: tool.symbol)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(active ? .white : .primary)
                                .padding(.horizontal, 10)
                                .frame(minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
                                .background(active ? tool.section.tint : Color.platformControlBackground.opacity(0.78), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("切换到\(tool.title)")
                    }
                }
            }

            if let slot = selectedTool.mappedSocialWorkshopSlot {
                Menu {
                    Button {
                        activeSocialRequest = SocialStudioTurnRequest(
                            conversation: viewModel.selectedConversation,
                            initialWorkshop: slot
                        )
                    } label: {
                        Label("独立弹窗打开", systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                    Button {
                        selectedTool = .socialMediaHub
                    } label: {
                        Label("返回全部 9 大工坊", systemImage: "megaphone.fill")
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: iPhoneDuoChromeMetrics.minimumTouchTarget, height: iPhoneDuoChromeMetrics.minimumTouchTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多工坊视图选项")
            }
        }
        .padding(.horizontal, 10)
        .frame(height: WorkspaceHubChromePolicy.compactSocialChromeHeight)
        .background(.ultraThinMaterial)
        .accessibilityIdentifier("kown.workspaceHub.compactSocialChrome")
        .kownEraseToAnyView()
    }

    private var mobileFullChrome: some View {
        let trimmedQuery = toolSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayedTools = trimmedQuery.isEmpty
            ? selectedSection.tools
            : WorkspaceHubTool.filteredToolsAcrossAllSections(query: trimmedQuery)

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if selectedTool.isSocialStudioTool {
                    HStack {
                        Spacer(minLength: 0)
                        socialChromeToggleButton(compact: false)
                    }
                }
                contextBanner
                hubSearchField
                if trimmedQuery.isEmpty, !quickAccess.quickAccessEntries.isEmpty {
                    quickAccessCompactSection
                }
                flagshipQuickLaunchStrip

                if trimmedQuery.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(WorkspaceHubSection.allCases) { section in
                                let active = selectedSection == section
                                Button {
                                    selectedSection = section
                                    if !section.tools.contains(selectedTool), let first = section.tools.first {
                                        selectedTool = first
                                    }
                                } label: {
                                    Label(section.shortTitle, systemImage: section.symbol)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(active ? .white : section.tint)
                                        .padding(.horizontal, 12)
                                        .frame(minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
                                        .background(active ? section.tint : section.tint.opacity(colorScheme == .dark ? 0.22 : 0.12), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("工作台分区 \(section.title)")
                            }
                        }
                        .padding(.horizontal, 14)
                    }
                    .padding(.horizontal, -14)
                }

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if displayedTools.isEmpty {
                            Text("未找到匹配工具")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 8)
                        } else {
                            ForEach(displayedTools) { tool in
                                let active = selectedTool == tool
                                Button {
                                    selectedSection = tool.section
                                    selectedTool = tool
                                    if tool.isSocialStudioTool {
                                        expandsSocialHubChrome = false
                                    }
                                } label: {
                                    Label(tool.title, systemImage: tool.symbol)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(active ? .white : .primary)
                                        .padding(.horizontal, 11)
                                        .frame(minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
                                        .background(active ? tool.section.tint : Color.platformControlBackground.opacity(0.78), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("切换到\(tool.title)")
                            }
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .padding(.horizontal, -14)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)
        }
        .kownEraseToAnyView()
    }
    #endif

    private var usesCompactSocialChrome: Bool {
        WorkspaceHubChromePolicy.usesCompactSocialChrome(
            selectedTool: selectedTool,
            searchQuery: toolSearchQuery,
            userExpandedChrome: expandsSocialHubChrome
        )
    }

    /// 社媒工坊顶部 Chrome 展开 / 折叠切换（折叠后仅保留单行工具栏）。
    private func socialChromeToggleButton(compact: Bool) -> some View {
        Button {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                expandsSocialHubChrome = compact
            }
        } label: {
            Image(systemName: compact ? "chevron.down.circle.fill" : "chevron.up.circle.fill")
                .font(.title3.weight(.semibold))
                .foregroundStyle(WorkspaceHubSection.meetingAndDeliverables.tint)
                .frame(width: iPhoneDuoChromeMetrics.minimumTouchTarget, height: iPhoneDuoChromeMetrics.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(compact ? "展开工作台导航" : "折叠工作台导航，留出编辑空间")
        .accessibilityIdentifier("kown.workspaceHub.socialChromeToggle")
    }

    private var hubSearchField: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField("搜索 31 项工作台（社媒 / 播客 / 评测…）", text: $toolSearchQuery)
                .textFieldStyle(.plain)
                .font(.caption)
                .accessibilityLabel("搜索工作台工具")
            if !toolSearchQuery.isEmpty {
                Button {
                    toolSearchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空工作台搜索")
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.platformControlBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    // MARK: - 收藏置顶 & 最近使用快捷访问条

    private var quickAccessCompactSection: some View {
        let entries = quickAccess.quickAccessEntries
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 5) {
                Image(systemName: "pin.fill")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(.orange)
                Text("常用置顶与最近")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if !quickAccess.pinnedTools.isEmpty {
                    Text("\(quickAccess.pinnedTools.count) 置顶")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 2)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(entries) { entry in
                        quickAccessChip(entry)
                    }
                }
            }
        }
        .accessibilityIdentifier("kown.workspaceHub.quickAccessStrip")
        .kownEraseToAnyView()
    }

    private func quickAccessChip(_ entry: WorkspaceHubQuickAccessStore.QuickAccessEntry) -> AnyView {
        let tool = entry.tool
        let active = selectedTool == tool
        let tint = tool.section.tint
        return Button {
            selectedSection = tool.section
            selectedTool = tool
            if tool.isSocialStudioTool {
                expandsSocialHubChrome = false
            }
        } label: {
            HStack(spacing: 4) {
                if entry.isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(active ? Color.white : Color.orange)
                }
                Image(systemName: tool.symbol)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(active ? Color.white : tint)
                Text(tool.title)
                    .font(.caption2.weight(active ? .bold : .semibold))
                    .foregroundStyle(active ? Color.white : Color.primary)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(active ? tint : tint.opacity(colorScheme == .dark ? 0.20 : 0.10), in: Capsule())
        }
        .buttonStyle(.plain)
        .contextMenu {
            Button {
                _ = quickAccess.togglePin(tool)
            } label: {
                Label(entry.isPinned ? "取消置顶" : "置顶收藏", systemImage: entry.isPinned ? "pin.slash" : "pin.fill")
            }
        }
        .accessibilityLabel("\(entry.isPinned ? "已置顶" : "最近使用")：\(tool.title)")
        .kownEraseToAnyView()
    }

    // MARK: - 四大旗舰新功能直达卡片条

    private var flagshipQuickLaunchStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                // 社媒创作中心（Social Studio）旗舰启动卡
                Button {
                    selectedSection = .meetingAndDeliverables
                    selectedTool = .socialMediaHub
                    activeSocialRequest = SocialStudioTurnRequest(conversation: viewModel.selectedConversation)
                } label: {
                    HStack(spacing: 9) {
                        Image(systemName: "sparkles.rectangle.stack.fill")
                            .font(.callout.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 32, height: 32)
                            .background(
                                LinearGradient(
                                    colors: [
                                        Color(red: 0.94, green: 0.25, blue: 0.34),
                                        Color(red: 0.92, green: 0.48, blue: 0.20)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text("社媒创作中心")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("Social Studio")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(Color(red: 0.92, green: 0.30, blue: 0.32), in: Capsule())
                            }
                            Text("小红书轮播 · 公众号排版 · X串推 · 提词器 · 声波视频 · 热点雷达")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(Color(red: 0.94, green: 0.30, blue: 0.32).opacity(0.42), lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开社媒创作中心（Social Studio）")

                // 宣传预览舞台直达卡片（四个 AI，一眼看结论 + App Store 多尺寸 PNG 导出）
                Button {
                    selectedSection = .meetingAndDeliverables
                    selectedTool = .storePreviewStage
                    storeStageInitialStoreMode = false
                    showStorePreviewStage = true
                } label: {
                    HStack(spacing: 9) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .fill(StageGlancePalette.stageNavy)
                            StageGlanceMicroGridIcon(size: 16)
                        }
                        .frame(width: 32, height: 32)
                        .overlay {
                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                .strokeBorder(StageGlancePalette.divergenceAmber.opacity(0.65), lineWidth: 1)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 5) {
                                Text("宣传预览舞台")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text("四个 AI 一眼看结论")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(StageGlancePalette.inkPrimary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1.5)
                                    .background(StageGlancePalette.divergenceAmber, in: Capsule())
                            }
                            Text("1:1 决策样板互动轮播 · App Store 4 尺寸高清导出")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(StageGlancePalette.divergenceAmber.opacity(0.45), lineWidth: 1)
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开宣传预览舞台（四个 AI 一眼看结论）")

                ForEach(WorkspaceHubFlagshipLauncher.allCases) { launcher in
                    Button {
                        selectedSection = launcher.tool.section
                        selectedTool = launcher.tool
                        activeFlagshipSheet = launcher
                    } label: {
                        HStack(spacing: 9) {
                            Image(systemName: launcher.symbol)
                                .font(.callout.weight(.bold))
                                .foregroundStyle(.white)
                                .frame(width: 32, height: 32)
                                .background(launcher.tint.gradient, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 5) {
                                    Text(launcher.shortTitle)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Text(launcher.badge)
                                        .font(.system(size: 9, weight: .bold))
                                        .foregroundStyle(colorScheme == .dark ? Color.white : launcher.tint)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(launcher.tint.opacity(colorScheme == .dark ? 0.34 : 0.12), in: Capsule())
                                }
                                Text(launcher.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 8)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 13, style: .continuous)
                                .strokeBorder(launcher.tint.opacity(0.24), lineWidth: 1)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开\(launcher.title)")
                }
            }
        }
    }

    // MARK: - Active Conversation Context Banner

    private var contextBanner: some View {
        let ctx = hubContext
        return HStack(spacing: 10) {
            Image(systemName: ctx.isLiveContext ? "link.circle.fill" : "sparkles")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ctx.isLiveContext ? .green : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ctx.isLiveContext ? "已绑定活跃会话：\(ctx.title)" : "尚未选中含问答的会话")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    if let mode = ctx.mode {
                        Text(mode.localizedDisplayName)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(mode.kownTint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(mode.kownTint.opacity(0.12), in: Capsule())
                    }
                }
                Text(ctx.isLiveContext
                     ? "\(ctx.turnCount) 轮问答 · 检出 \(ctx.extractedTableCount) 张可导出表格 · 已自动透传至会议与交付工作台"
                     : "会议与交付工作台将暂以示例展示；开始对话后即可直接操作实时上下文。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.platformControlBackground.opacity(0.60), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Tool Detail Router

    @ViewBuilder
    private var toolContent: some View {
        let ctx = hubContext
        switch selectedTool {
        case .projectLaunchpad:
            ProjectLaunchpadView(viewModel: viewModel)
        case .taskInbox:
            TaskInboxView()
        case .agentRuns:
            AgentRunCenterView(embeddedInSettings: true)
        case .connectorHub:
            ConnectorHubView()
        case .devicePairing:
            devicePairingHubView
        case .socialMediaHub:
            SocialStudioRouterSheet(
                viewModel: viewModel,
                request: SocialStudioTurnRequest(conversation: viewModel.selectedConversation),
                embedded: true,
                onDismissParent: { dismiss() }
            )
            .id(WorkspaceHubChromePolicy.embeddedSocialWorkshopIdentity(slot: nil, conversationID: ctx.conversationID))
            .kownEraseToAnyView()
        case .socialXhsCarousel:
            socialShortcutToolView(slot: .xhsCarousel, ctx: ctx)
        case .socialWechatStudio:
            socialShortcutToolView(slot: .wechatMoments, ctx: ctx)
        case .socialThreadComposer:
            socialShortcutToolView(slot: .xThreadWeibo, ctx: ctx)
        case .socialVideoTeleprompter:
            socialShortcutToolView(slot: .videoTeleprompter, ctx: ctx)
        case .socialAudiogramQuote:
            socialShortcutToolView(slot: .podcastAudiogram, ctx: ctx)
        case .socialHotTopicRadar:
            socialShortcutToolView(slot: .hotTopicRadar, ctx: ctx)
        case .meetingWorkflow:
            MeetingWorkflowView(
                title: ctx.isLiveContext ? ctx.title : MeetingWorkflowExampleCopy.title,
                attendees: ctx.isLiveContext ? ["当前会话参与者"] : MeetingWorkflowExampleCopy.attendees,
                transcript: ctx.meetingTranscript,
                embeddedInSettings: true,
                isExample: !ctx.isLiveContext
            )
            .id("hub-meeting-\(ctx.conversationID?.uuidString ?? "example")-\(ctx.turnCount)")
        case .deliverables:
            DeliverableStudioView(
                request: DeliverableRequest(
                    title: ctx.title,
                    sourceKind: ctx.deliverableSourceKind,
                    sourceText: ctx.sourceText
                )
            )
            .id("hub-deliverable-\(ctx.conversationID?.uuidString ?? "example")-\(ctx.turnCount)")
        case .safeShareStudio:
            safeShareStudioView
        case .storePreviewStage:
            storePreviewStageHubView
        case .imageArena:
            VStack(spacing: 0) {
                HStack {
                    Label("内嵌画廊盲测工坊", systemImage: "photo.stack.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button {
                        activeFlagshipSheet = .imageArena
                    } label: {
                        Label("独立弹窗打开", systemImage: "arrow.up.left.and.arrow.down.right")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                }
                .padding(.horizontal, 20)
                .padding(.top, 12)
                ImageArenaStudioSheetView(viewModel: viewModel, embedded: true)
            }
        case .podcastStudio:
            podcastStudioHubView
        case .duoInterpreter:
            duoInterpreterHubView
        case .modelDoctor:
            ModelDoctorView(viewModel: viewModel)
        case .leaderboard:
            LeaderboardView(viewModel: viewModel)
        case .eval:
            EvalView(viewModel: viewModel)
        case .usageDashboard:
            UsageDashboardView()
        case .costBudget:
            CostBudgetCenterView(viewModel: viewModel)
        case .evidenceCoverage:
            EvidenceCoverageView(viewModel: viewModel)
        case .skillsLibrary:
            SkillsLibraryView(store: viewModel.skillsStore, viewModel: viewModel)
        case .skillPackages:
            SkillPackageMarketView(onInstallPackage: { pkg in
                viewModel.skillsStore.upsert(pkg.makeSkill(enabled: true, isPreset: false))
            })
        case .workflowTemplates:
            WorkflowTemplateMarketView()
        case .automationTemplates:
            AutomationTemplateHubView(viewModel: viewModel)
        case .scheduler:
            SchedulerView(viewModel: viewModel)
        case .chains:
            ChainView()
        }
    }

    // MARK: - SafeShare 对战分享 & 表格导出工作台

    private var safeShareStudioView: some View {
        let conv = viewModel.selectedConversation
        let opts = safeShareSanitizeEnabled ? ExportSanitizer.defaultOptions : .disabled
        let scanReport: ExportSanitizationReport = {
            guard let conv else { return .clean }
            return SocialExportRedactor.sanitizeConversation(conv, options: opts).report
        }()
        let extractedTables: [TableDataExporter.ExtractedTable] = {
            guard let conv else { return [] }
            return TableDataExporter.extractTables(from: conv, sanitization: opts).tables
        }()

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("SafeShare 导出脱敏安检阀", systemImage: "shield.checkered")
                            .font(.headline.weight(.bold))
                        Spacer()
                        Toggle("自动脱敏保护", isOn: $safeShareSanitizeEnabled)
                            .labelsHidden()
                            .onChange(of: safeShareSanitizeEnabled) { _, newValue in
                                ExportSanitizer.isDefaultEnabled = newValue
                            }
                    }
                    Text(scanReport.summaryText)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(scanReport.hasSensitiveContent ? .orange : .green)
                    Text("导出 Markdown / HTML / JSON / 互动对战页 / CSV / TSV 以及公开 GitHub Pages 发布前，均自动拦截手机号、邮箱、身份证、银行卡、人名与 API 密钥。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("互动多模型对战分享页 (单文件 HTML)", systemImage: "trophy.fill")
                            .font(.headline.weight(.bold))
                        Spacer()
                        Toggle("默认盲测猜模型", isOn: $battleBlindDefault)
                            .font(.caption)
                    }
                    Text("零外部依赖单文件 HTML：读者可先在匿名「模型 A / B / C」盲测下投票，再点击揭晓模型身份、四维评分条与淘汰赛对阵图。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        guard let conv else { return }
                        let res = InteractiveBattleHTMLExporter.export(
                            conversation: conv,
                            options: InteractiveBattleExportOptions(
                                startInBlindMode: battleBlindDefault,
                                sanitization: opts
                            )
                        )
                        Platform.copyText(res.html)
                        safeShareStatus = "已复制互动对战 HTML（\(res.modelCount) 个模型 · \(res.sanitizationReport.summaryText)）"
                    } label: {
                        Label("复制互动对战 HTML 源码", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(WorkspaceHubSection.meetingAndDeliverables.tint)
                    .disabled(conv == nil)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 10) {
                    Label("表格一键导出（UTF-8 BOM CSV / TSV）", systemImage: "tablecells")
                        .font(.headline.weight(.bold))
                    Text(extractedTables.isEmpty
                         ? "当前会话暂未检出 Markdown 表格或 Structured JSON 数据。"
                         : "已在当前会话检出 \(extractedTables.count) 张表格，支持 Excel 直开零乱码 CSV 与直贴飞书/Numbers 的 TSV。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Button {
                            guard let conv else { return }
                            let csv = ConversationExporter.text(for: conv, format: .csv, sanitization: opts)
                            Platform.copyText(csv)
                            safeShareStatus = "已复制 UTF-8 BOM CSV（共 \(extractedTables.count) 张表）"
                        } label: {
                            Label("复制 CSV (UTF-8 BOM)", systemImage: "tablecells")
                        }
                        .buttonStyle(.bordered)
                        .disabled(conv == nil)

                        Button {
                            guard let conv else { return }
                            let tsv = ConversationExporter.text(for: conv, format: .tsv, sanitization: opts)
                            Platform.copyText(tsv)
                            safeShareStatus = "已复制 TSV，可直接粘贴到 Excel / Numbers / 飞书表格"
                        } label: {
                            Label("复制 TSV（直贴表格）", systemImage: "list.bullet.rectangle")
                        }
                        .buttonStyle(.bordered)
                        .disabled(conv == nil)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if let safeShareStatus {
                    Label(safeShareStatus, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            .padding(20)
            .frame(maxWidth: 880, alignment: .leading)
        }
    }

    // MARK: - 双人播客音频简报工作台（Podcast Studio）

    private var podcastStudioHubView: some View {
        let tint = WorkspaceHubFlagshipLauncher.podcastStudio.tint
        let activeConv = viewModel.selectedConversation
        let hasLiveTurns = !(activeConv?.turns.isEmpty ?? true)

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "headphones.circle.fill")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("双人播客音频简报（Podcast Studio）")
                                .font(.headline.weight(.bold))
                            Text("一键将当前对话或任意知识库资料夹改编为一捧一逗双主播对谈脚本，双音色并发合成并无损拼接导出 .m4a。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        Button {
                            activeFlagshipSheet = .podcastStudio
                        } label: {
                            Label("打开文稿工作台", systemImage: "text.alignleft")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }

                    HStack(spacing: 10) {
                        Button {
                            if let conv = activeConv, !conv.turns.isEmpty {
                                podcastController.generate(from: conv, using: viewModel)
                            }
                        } label: {
                            Label(
                                podcastController.isGenerating ? "正在制作播客…" : "从当前会话生成 .m4a",
                                systemImage: "sparkles"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(tint)
                        .disabled(!hasLiveTurns || podcastController.isGenerating)

                        if !viewModel.knowledgeFolders.isEmpty {
                            Menu {
                                ForEach(viewModel.knowledgeFolders) { folder in
                                    Button("\(folder.name)（\(folder.docs.count) 份文档）") {
                                        podcastController.generate(from: folder, using: viewModel)
                                    }
                                    .disabled(folder.docs.isEmpty)
                                }
                            } label: {
                                Label("选择知识库资料夹生成", systemImage: "books.vertical")
                            }
                            .disabled(podcastController.isGenerating)
                        }
                    }

                    if let err = podcastController.errorMessage {
                        Label(err, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if podcastController.isGenerating || podcastController.currentEpisode != nil {
                    PodcastPlayerBarView(controller: podcastController) {
                        activeFlagshipSheet = .podcastStudio
                    }
                }

                if !podcastController.episodes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("已生成播客库（\(podcastController.episodes.count) 期）", systemImage: "waveform")
                            .font(.subheadline.weight(.bold))
                        ForEach(podcastController.episodes) { ep in
                            HStack(spacing: 10) {
                                Button {
                                    podcastController.loadEpisode(ep, autoPlay: true)
                                } label: {
                                    Image(systemName: podcastController.currentEpisode?.id == ep.id && podcastController.isPlaying
                                          ? "pause.circle.fill" : "play.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(tint)
                                }
                                .buttonStyle(.plain)

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ep.title)
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)
                                    Text("\(ep.chapters.count) 章节 · \(Int(ep.duration.rounded()))s · \(ep.createdAt.formatted(date: .abbreviated, time: .shortened))")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                                Button {
                                    let audioURL = PodcastStudioService.audioURL(for: ep)
                                    #if os(iOS)
                                    DuoAnchoredSharePresenter.present(
                                        items: [audioURL],
                                        from: podcastShareAnchor,
                                        hingeRectInWindow: duoViewport.hingeRectInViewport
                                    )
                                    #else
                                    Platform.revealInExplorer(audioURL)
                                    #endif
                                } label: {
                                    #if os(iOS)
                                    Label("分享 .m4a", systemImage: "square.and.arrow.up")
                                        .font(.caption.weight(.semibold))
                                    #else
                                    Label("导出 .m4a", systemImage: "folder")
                                        .font(.caption.weight(.semibold))
                                    #endif
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                                .kownDuoShareAnchor(podcastShareAnchor)
                            }
                            .padding(10)
                            .background(Color.platformControlBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
            .padding(20)
            .frame(maxWidth: 880, alignment: .leading)
        }
    }

    // MARK: - 面对面双屏实时同传台（Duo Interpreter）

    private var duoInterpreterHubView: some View {
        let tint = WorkspaceHubFlagshipLauncher.duoInterpreter.tint
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "character.bubble.fill")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("面对面双屏实时同传（Duo Interpreter）")
                                .font(.headline.weight(.bold))
                            Text("以中央 24pt 折痕安全槽分界：上半屏 180° 倒置面向对方，下半屏正向面向自己，按下麦克风自动切换对应语种 Locale 并实时双屏流式翻译与语音播报。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(InterpreterLanguage.presets) { lang in
                            Text("\(lang.flag) \(lang.displayName)")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(tint.opacity(0.10), in: Capsule())
                        }
                    }

                    Button {
                        activeFlagshipSheet = .duoInterpreter
                    } label: {
                        Label("启动 180° 面对面双屏同传台", systemImage: "mic.fill")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(20)
            .frame(maxWidth: 880, alignment: .leading)
        }
    }

    // MARK: - 跨设备扫码加密配对密钥（Device Pairing）

    private var devicePairingHubView: some View {
        let tint = WorkspaceHubFlagshipLauncher.devicePairing.tint
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(alignment: .top, spacing: 12) {
                        Image(systemName: "qrcode.viewfinder")
                            .font(.title2.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(width: 44, height: 44)
                            .background(tint.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                        VStack(alignment: .leading, spacing: 4) {
                            Text("跨设备扫码加密配对密钥")
                                .font(.headline.weight(.bold))
                            Text("使用 AES-256-GCM 与一次性 256-bit 随机密钥生成 60 秒有效离线二维码 / 配对串，可选叠加 6 位 HKDF-SHA256 口令，零明文上云完成 Mac ↔ iPhone 密钥同步。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }

                    Button {
                        activeFlagshipSheet = .devicePairing
                    } label: {
                        Label("打开跨设备加密配对弹窗", systemImage: "qrcode.viewfinder")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(20)
            .frame(maxWidth: 880, alignment: .leading)
        }
    }

    // MARK: - 宣传预览舞台工作台（四个 AI，一眼看结论 & App Store 多尺寸导出）

    private var storePreviewStageHubView: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                StageGlanceMiniPreviewCard(
                    slide: .primary,
                    compact: false,
                    onOpenFullStage: {
                        storeStageInitialStoreMode = false
                        showStorePreviewStage = true
                    },
                    onOpenStoreExport: {
                        storeStageInitialStoreMode = true
                        showStorePreviewStage = true
                    }
                )

                VStack(alignment: .leading, spacing: 12) {
                    Label("App Store 宣传图预设画布", systemImage: "photo.on.rectangle.angled")
                        .font(.headline.weight(.bold))
                    Text("内置 4 套精选生活/科技/职场/装备决策样板，点击「看对比」翻转四模型详评，点击「再问一次」一键带入真实会话，并支持以下 4 套官方分辨率一键渲染高清 PNG：")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    WrappingHStack(horizontalSpacing: 8, verticalSpacing: 8) {
                        ForEach(StageGlanceCanvasPreset.allCases) { preset in
                            HStack(spacing: 6) {
                                Image(systemName: preset.symbol)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(StageGlancePalette.stageNavy)
                                Text("\(preset.displayName) · \(preset.resolutionLabel)")
                                    .font(.caption.weight(.semibold))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(StageGlancePalette.dissenterYellow.opacity(0.55), in: Capsule())
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            storeStageInitialStoreMode = false
                            showStorePreviewStage = true
                        } label: {
                            Label("打开全屏预览舞台", systemImage: "sparkles.rectangle.stack.fill")
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(StageGlancePalette.stageNavy)

                        Button {
                            storeStageInitialStoreMode = true
                            showStorePreviewStage = true
                        } label: {
                            Label("进入商店宣传图批量导出", systemImage: "square.and.arrow.down.on.square")
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(18)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            }
            .padding(20)
            .frame(maxWidth: 880, alignment: .leading)
        }
    }

    private func socialShortcutToolView(slot: SocialWorkshopSlot, ctx: WorkspaceHubContext) -> AnyView {
        let snapshot = SocialStudioContextSnapshot.build(from: viewModel)
        #if os(iOS)
        return SocialStudioWorkshopContainer(
            slot: slot,
            context: snapshot,
            onLaunchInCouncil: { prompt in
                launchStageQuestion(prompt)
            },
            onDismiss: {
                selectedTool = .socialMediaHub
            }
        )
        .environment(\.socialWorkshopChromeHost, .workspaceHubEmbedded)
        .id(WorkspaceHubChromePolicy.embeddedSocialWorkshopIdentity(slot: slot, conversationID: ctx.conversationID))
        .kownEraseToAnyView()
        #else
        return VStack(spacing: 0) {
            HStack(spacing: 10) {
                Label(slot.title, systemImage: slot.symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(slot.tint)
                Spacer(minLength: 8)
                Button {
                    activeSocialRequest = SocialStudioTurnRequest(
                        conversation: viewModel.selectedConversation,
                        initialWorkshop: slot
                    )
                } label: {
                    Label("独立弹窗打开", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    selectedTool = .socialMediaHub
                } label: {
                    Label("全部 9 大工坊", systemImage: "megaphone.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color.platformControlBackground.opacity(0.45))

            Divider()

            SocialStudioWorkshopContainer(
                slot: slot,
                context: snapshot,
                onLaunchInCouncil: { prompt in
                    launchStageQuestion(prompt)
                },
                onDismiss: {
                    selectedTool = .socialMediaHub
                }
            )
            .environment(\.socialWorkshopChromeHost, .workspaceHubEmbedded)
            .id(WorkspaceHubChromePolicy.embeddedSocialWorkshopIdentity(slot: slot, conversationID: ctx.conversationID))
        }
        .kownEraseToAnyView()
        #endif
    }

    private func launchStageQuestion(_ question: String) {
        viewModel.newConversation(mode: .council)
        viewModel.prompt = question
        if viewModel.providers.contains(where: \.enabled) {
            viewModel.send()
        }
        dismiss()
    }
}
