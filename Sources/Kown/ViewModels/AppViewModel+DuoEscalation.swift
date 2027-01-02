import Foundation
import Observation
import PDFKit

// MARK: - iPhone Duo 工作台与外屏一键升舱模型

/// Duo 折痕双栏 Studio 右侧工作台承载的子视图类型。
enum DuoWorkbenchTab: String, CaseIterable, Identifiable, Sendable {
    case canvas
    case pdf
    case tool

    var id: String { rawValue }

    var title: String {
        switch self {
        case .canvas: return "画布"
        case .pdf: return "PDF 对照"
        case .tool: return "交互工具"
        }
    }

    var symbol: String {
        switch self {
        case .canvas: return "rectangle.righthalf.inset.filled"
        case .pdf: return "doc.richtext"
        case .tool: return "wand.and.stars"
        }
    }
}

/// PDF 对照工作台的文档目标。
struct DuoPDFDocumentTarget: Equatable, Identifiable, Sendable {
    let id: UUID
    let title: String
    let url: URL
    let totalPages: Int

    init(id: UUID = UUID(), title: String, url: URL, totalPages: Int = 1) {
        self.id = id
        self.title = title
        self.url = url
        self.totalPages = max(1, totalPages)
    }
}

/// 外屏速查展开到 7.6" 内屏时的「一键升舱」候选上下文。
struct DuoFoldEscalationCandidate: Equatable, Identifiable, Sendable {
    let id: UUID
    let conversationID: UUID
    let turnID: UUID
    let prompt: String
    let primaryProvider: ProviderConfig
    let secondaryProvider: ProviderConfig?
    let hasCompletedPrimaryAnswer: Bool
    let canEscalateToCouncil: Bool
}

// MARK: - 纯函数规划器（供 ViewModel 与单元测试共用）

/// iPhone Duo Studio 工作台（Canvas / PDF）响应式布局与缩放策略（纯函数，可直接单测）。
enum DuoPDFWorkbenchPolicy {
    /// 窄半屏阈值（pt）：7.6" 竖屏内屏半宽为 323pt（< 360pt），横屏内屏半宽为 464pt（>= 360pt）。
    static let compactToolbarThresholdWidth: CGFloat = 360
    /// 允许的 PDF 缩放倍率下限。
    static let minZoomScale: CGFloat = 0.25
    /// 允许的 PDF 缩放倍率上限。
    static let maxZoomScale: CGFloat = 4.0
    /// 按钮单步缩放增量。
    static let zoomStep: CGFloat = 0.2
    /// 缩放变化视为有意义的最小误差阈值（用于过滤自动适配重排引起的微小浮点抖动）。
    static let scaleSyncEpsilon: CGFloat = 0.02

    /// 判断当前工作台列宽是否应进入窄半屏紧凑排版（< 360pt）。
    static func usesCompactToolbar(availableWidth: CGFloat) -> Bool {
        guard availableWidth.isFinite, availableWidth > 0 else { return false }
        return availableWidth < compactToolbarThresholdWidth
    }

    /// 窄半屏（< 360pt）隐藏次级 "Duo Studio" 徽章，保证 Canvas/PDF 切换标签与关闭按钮零挤压。
    static func showsStudioBadge(isInnerUnfolded: Bool, availableWidth: CGFloat) -> Bool {
        isInnerUnfolded && !usesCompactToolbar(availableWidth: availableWidth)
    }

    /// 窄半屏（< 360pt）将 `- / 适配 / +` 缩放按钮组收敛为单颗缩放百分比菜单。
    static func usesCompactZoomMenu(availableWidth: CGFloat) -> Bool {
        usesCompactToolbar(availableWidth: availableWidth)
    }

    /// 将缩放倍率钳制在 `[0.25, 4.0]` 安全区间内。
    static func clampedZoomScale(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite, scale > 0 else { return 1.0 }
        return min(max(scale, minZoomScale), maxZoomScale)
    }

    /// 判断 `PDFViewScaleChanged` 是否来自用户手势缩放（而非 `autoScales` 下视口重排导致的自动适配回写）。
    static func shouldTreatScaleNotificationAsUserGesture(
        reportedScale: CGFloat,
        scaleFactorForSizeToFit: CGFloat,
        isCurrentlyAutoScaling: Bool
    ) -> Bool {
        guard reportedScale.isFinite, reportedScale > 0 else { return false }
        if isCurrentlyAutoScaling, scaleFactorForSizeToFit.isFinite, scaleFactorForSizeToFit > 0 {
            if abs(reportedScale - scaleFactorForSizeToFit) <= scaleSyncEpsilon {
                return false
            }
        }
        return true
    }

    /// 笔记本上半屏（669×463.5pt）紧凑布局高度阈值（pt）。
    static let clamshellCompactMaximumHeight: CGFloat = 500

    /// 判断当前工作台是否应启用笔记本上半屏紧凑模式（收起冗余文档栏、仅在有选区时浮现引用栏，释放 ~140pt 可视高度）。
    static func usesClamshellCompactLayout(
        isExplicitClamshellTopPane: Bool,
        isInnerUnfolded: Bool,
        hingeAxis: DuoHingeAxis?,
        containerHeight: CGFloat
    ) -> Bool {
        if isExplicitClamshellTopPane { return true }
        if isInnerUnfolded && hingeAxis == .horizontal { return true }
        if containerHeight.isFinite, containerHeight > 0, containerHeight < clamshellCompactMaximumHeight {
            return true
        }
        return false
    }

    /// 判断 `PDFView` 视口是否已完成有效布局，可用于安全执行首次 `go(to: targetPage)` 并锁定页码。
    static func canCommitInitialPageNavigation(boundsWidth: CGFloat) -> Bool {
        boundsWidth.isFinite && boundsWidth > 0
    }
}

/// 外屏展开一键升舱（Fold-to-Escalate）的纯逻辑规划器：
/// 负责评估候选轮次、挑选第 2 个启用对比模型、构造复用首模型回答的对比轮次以及 PDF 页码/引用格式化。
enum DuoFoldEscalationPlanner {

    /// 将 1-based 页码钳制在 `[1, max(1, pageCount)]` 合法边界内。
    static func clampedPDFPage(_ page: Int, pageCount: Int) -> Int {
        guard pageCount > 0 else { return 1 }
        return min(max(1, page), pageCount)
    }

    /// 组装「将当前页 / 选中文本引用到输入框追问」的引用文案。
    /// 引用头保留原可读文案，并追加 `kown-pdf://open?page=<N>` 跳页链接：
    /// 左栏对话里点一下即可让右栏 PDF 工作台跳回第 N 页（折叠态 / 胶囊态自动展开恢复）。
    static func formatPDFQuoteForPrompt(
        documentTitle: String,
        page: Int,
        selectedText: String?,
        pageExcerpt: String?,
        includesJumpLink: Bool = true
    ) -> String {
        let safePage = max(1, page)
        let title = documentTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let displayTitle = title.isEmpty ? "PDF 文档" : title
        let jumpSuffix: String
        if includesJumpLink, let link = DuoPDFQuoteLink.url(page: safePage, documentTitle: title.isEmpty ? nil : title) {
            jumpSuffix = " [↗ 跳到第 \(safePage) 页](\(link.absoluteString))"
        } else {
            jumpSuffix = ""
        }

        let trimmedSelection = (selectedText ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedSelection.isEmpty {
            let clipped = trimmedSelection.count > 600
                ? String(trimmedSelection.prefix(600)) + "…"
                : trimmedSelection
            let quotedLines = clipped
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { "> \($0)" }
                .joined(separator: "\n")
            return "> [\(displayTitle) · 第 \(safePage) 页选中内容]\(jumpSuffix)\n\(quotedLines)\n\n请结合这段内容进一步分析："
        }

        let trimmedExcerpt = (pageExcerpt ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedExcerpt.isEmpty {
            let clipped = trimmedExcerpt.count > 420
                ? String(trimmedExcerpt.prefix(420)) + "…"
                : trimmedExcerpt
            let quotedLines = clipped
                .split(separator: "\n", omittingEmptySubsequences: false)
                .map { "> \($0)" }
                .joined(separator: "\n")
            return "> [\(displayTitle) · 第 \(safePage) 页摘录]\(jumpSuffix)\n\(quotedLines)\n\n请针对第 \(safePage) 页内容解释："
        }

        return "关于《\(displayTitle)》第 \(safePage) 页\(jumpSuffix)，请进一步说明："
    }

    /// 升舱横幅时效窗口：只对最近 15 分钟内活跃的轮次提示。
    static let escalationFreshnessWindow: TimeInterval = 15 * 60

    /// 轮次是否仍在升舱时效窗口内（取轮次时间与会话更新时间的较晚者）。窗口 ≤ 0 表示不限时效。
    static func isFreshForEscalation(
        turnTimestamp: Date,
        conversationUpdatedAt: Date?,
        now: Date,
        freshnessWindow: TimeInterval
    ) -> Bool {
        guard freshnessWindow > 0 else { return true }
        let lastActive = max(turnTimestamp, conversationUpdatedAt ?? turnTimestamp)
        return now.timeIntervalSince(lastActive) <= freshnessWindow
    }

    /// 从最近一轮 Direct 回答中解析首模型配置。
    static func primaryProvider(
        for turn: Turn,
        fallbackProviders: [ProviderConfig]
    ) -> ProviderConfig? {
        if let first = turn.orderedPanelConfigs.first {
            return first
        }
        if let firstKey = turn.responses.keys.sorted().first,
           let snap = turn.providerSnapshot[firstKey] {
            return snap
        }
        return fallbackProviders.first(where: \.enabled)
    }

    /// 挑选第 2 个启用模型用于并排对比：
    /// - 排除与首模型相同的 `id`（避免 `Turn.responses[key]` 键冲突）；
    /// - 若传入 `hasAPIKey` 判断器，优先选已配好 Key（或免 Key）的候选；
    /// - 优先不同厂商 / 不同协议的非 CLI 模型，其次同厂商不同配置非 CLI 模型，最后回退到已启用的 CLI 模型。
    static func selectSecondaryProvider(
        primary: ProviderConfig,
        availableProviders: [ProviderConfig],
        hasAPIKey: ((ProviderConfig) -> Bool)? = nil
    ) -> ProviderConfig? {
        let enabledOthers = availableProviders.filter { $0.enabled && $0.id != primary.id }
        guard !enabledOthers.isEmpty else { return nil }

        let prioritizedPool: [ProviderConfig]
        if let hasAPIKey {
            let ready = enabledOthers.filter { !$0.kind.needsAPIKey || hasAPIKey($0) }
            prioritizedPool = ready.isEmpty ? enabledOthers : ready
        } else {
            prioritizedPool = enabledOthers
        }

        if let crossVendor = prioritizedPool.first(where: {
            !$0.kind.isCLI && ($0.kind != primary.kind || $0.vendor != primary.vendor)
        }) {
            return crossVendor
        }
        if let nonCLI = prioritizedPool.first(where: { !$0.kind.isCLI }) {
            return nonCLI
        }
        return prioritizedPool.first
    }

    /// 评估当前会话是否应在 `.outerCompact -> .innerUnfolded` 时弹出「一键升舱」横幅。
    static func evaluateCandidate(
        conversation: Conversation?,
        providers: [ProviderConfig],
        isRunning: Bool,
        runningConvID: UUID?,
        dismissedTurnIDs: Set<UUID>,
        hasAPIKey: ((ProviderConfig) -> Bool)? = nil,
        now: Date = Date(),
        freshnessWindow: TimeInterval = DuoFoldEscalationPlanner.escalationFreshnessWindow
    ) -> DuoFoldEscalationCandidate? {
        guard let conv = conversation, conv.mode == .direct else { return nil }
        guard let latestTurn = conv.turns.last else { return nil }
        guard !dismissedTurnIDs.contains(latestTurn.id) else { return nil }
        // 只对最近活跃（默认 15 分钟内生成 / 更新）的轮次提示升舱，翻出几天前的旧会话展开时不再打扰。
        guard isFreshForEscalation(
            turnTimestamp: latestTurn.timestamp,
            conversationUpdatedAt: conv.updatedAt,
            now: now,
            freshnessWindow: freshnessWindow
        ) else { return nil }

        let trimmedPrompt = latestTurn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedPrompt.isEmpty else { return nil }

        // 当前会话仍在流式输出中时暂不弹，待完成后再评估（避免半截回答被误判）。
        if isRunning && runningConvID == conv.id {
            return nil
        }

        guard let primary = primaryProvider(for: latestTurn, fallbackProviders: providers) else {
            return nil
        }

        let primaryKey = primary.id.uuidString
        let primaryText = (latestTurn.responses[primaryKey] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !primaryText.isEmpty else { return nil }

        let secondary = selectSecondaryProvider(
            primary: primary,
            availableProviders: providers,
            hasAPIKey: hasAPIKey
        )
        let enabledCount = providers.filter(\.enabled).count
        let canCouncil = enabledCount >= 2

        guard secondary != nil || canCouncil else { return nil }

        return DuoFoldEscalationCandidate(
            id: latestTurn.id,
            conversationID: conv.id,
            turnID: latestTurn.id,
            prompt: latestTurn.prompt,
            primaryProvider: primary,
            secondaryProvider: secondary,
            hasCompletedPrimaryAnswer: true,
            canEscalateToCouncil: canCouncil
        )
    }

    /// 构造「复用外屏首模型回答 + 右栏填入第 2 模型回答」的 Compare Turn。
    /// 完整保留首模型的回答正文、思考过程、token 统计、引用来源与快照，仅追加右栏第 2 模型结果。
    static func makeEscalatedCompareTurn(
        from sourceTurn: Turn,
        primary: ProviderConfig,
        secondary: ProviderConfig,
        secondaryText: String = "",
        secondaryReasoning: String = "",
        secondaryError: String? = nil,
        secondaryUsage: TurnTokenUsage? = nil,
        secondarySources: [SourceRef] = []
    ) -> Turn {
        let primaryKey = primary.id.uuidString
        let secondaryKey = secondary.id.uuidString

        var responses: [String: String] = [:]
        responses[primaryKey] = sourceTurn.responses[primaryKey] ?? ""
        responses[secondaryKey] = secondaryText

        var errors: [String: String] = [:]
        if let primaryErr = sourceTurn.errors[primaryKey] {
            errors[primaryKey] = primaryErr
        }
        if let secondaryError, !secondaryError.isEmpty {
            errors[secondaryKey] = secondaryError
        }

        var snapshot: [String: ProviderConfig] = [:]
        snapshot[primaryKey] = sourceTurn.providerSnapshot[primaryKey] ?? primary
        snapshot[secondaryKey] = secondary

        var reasoningByProvider: [String: String] = [:]
        if let primaryReasoning = sourceTurn.reasoningByProvider?[primaryKey], !primaryReasoning.isEmpty {
            reasoningByProvider[primaryKey] = primaryReasoning
        }
        if !secondaryReasoning.isEmpty {
            reasoningByProvider[secondaryKey] = secondaryReasoning
        }

        var tokenUsage: [String: TurnTokenUsage] = [:]
        if let primaryUsage = sourceTurn.tokenUsage?[primaryKey] {
            tokenUsage[primaryKey] = primaryUsage
        }
        if let secondaryUsage {
            tokenUsage[secondaryKey] = secondaryUsage
        }

        var sourcesByProvider: [String: [SourceRef]] = [:]
        if let primarySources = sourceTurn.sourcesByProvider?[primaryKey], !primarySources.isEmpty {
            sourcesByProvider[primaryKey] = primarySources
        }
        if !secondarySources.isEmpty {
            sourcesByProvider[secondaryKey] = secondarySources
        }

        var mergedSources: [SourceRef] = sourceTurn.sources ?? []
        var seenURLs = Set(mergedSources.map(\.url))
        for src in secondarySources where seenURLs.insert(src.url).inserted {
            mergedSources.append(src)
        }

        return Turn(
            prompt: sourceTurn.prompt,
            systemPrompt: sourceTurn.systemPrompt,
            responses: responses,
            errors: errors,
            providerSnapshot: snapshot,
            panelOrder: [primaryKey, secondaryKey],
            images: sourceTurn.images,
            sources: mergedSources.isEmpty ? nil : mergedSources,
            reasoningByProvider: reasoningByProvider.isEmpty ? nil : reasoningByProvider,
            tokenUsage: tokenUsage.isEmpty ? nil : tokenUsage,
            sourcesByProvider: sourcesByProvider.isEmpty ? nil : sourcesByProvider,
            knowledgeSources: sourceTurn.knowledgeSources
        )
    }

    /// 基于源 Direct 会话构造升级后的 `.compare` 会话骨架（保留前置上下文与项目绑定，锁定双模型面板）。
    static func makeCompareEscalationConversation(
        from sourceConversation: Conversation,
        upToTurnIndex turnIndex: Int,
        primary: ProviderConfig,
        secondary: ProviderConfig
    ) -> Conversation {
        let priorTurns: [Turn]
        if turnIndex > 0 && turnIndex <= sourceConversation.turns.count {
            priorTurns = Array(sourceConversation.turns[..<turnIndex])
        } else {
            priorTurns = []
        }

        let baseTitle = sourceConversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title: String
        if baseTitle.isEmpty || baseTitle == "New Conversation" {
            title = "双模型对比"
        } else if baseTitle.hasSuffix("· 双模型对比") {
            title = baseTitle
        } else {
            title = "\(baseTitle) · 双模型对比"
        }

        let primaryChoice = ProviderModelChoice(providerID: primary.id, model: primary.model)
        let secondaryChoice = ProviderModelChoice(providerID: secondary.id, model: secondary.model)
        let forkedTurnID = sourceConversation.turns.indices.contains(turnIndex)
            ? sourceConversation.turns[turnIndex].id
            : sourceConversation.turns.last?.id

        return Conversation(
            title: title,
            mode: .compare,
            turns: priorTurns,
            contextSummary: nil,
            summarizedThroughTurnCount: 0,
            activeProviderIDs: [primary.id, secondary.id],
            activeModelChoices: [primaryChoice, secondaryChoice],
            workspaceBookmark: sourceConversation.workspaceBookmark,
            workspaceDisplayPath: sourceConversation.workspaceDisplayPath,
            systemPrompt: sourceConversation.systemPrompt,
            conversationTemperature: sourceConversation.conversationTemperature,
            conversationTopP: sourceConversation.conversationTopP,
            conversationMaxTokens: sourceConversation.conversationMaxTokens,
            knowledgeFolderID: sourceConversation.knowledgeFolderID,
            folderID: sourceConversation.folderID,
            selectedSkillID: sourceConversation.selectedSkillID,
            personaID: sourceConversation.personaID,
            gitHubRepo: sourceConversation.gitHubRepo,
            gitHubBranch: sourceConversation.gitHubBranch,
            parentConversationID: sourceConversation.id,
            forkedFromTurnID: forkedTurnID
        )
    }
}

// MARK: - 轻量跨视图状态协调器（零入侵 AppViewModel.swift）

/// 统一承载 iPhone Duo 折痕双栏 Studio 工作台状态（Canvas / PDF 页码记忆 / 折叠胶囊恢复）
/// 与外屏展开一键升舱横幅状态，避免修改 `AppViewModel.swift`。
/// `kown-pdf://open?page=<N>[&doc=<标题>]` 左对话 → 右 PDF 反向跳页链接协议。
enum DuoPDFQuoteLink {
    static let scheme = "kown-pdf"
    static let host = "open"

    /// 解析结果：1-based 页码与可选文档标题。
    struct Target: Equatable, Sendable {
        let page: Int
        let documentTitle: String?
    }

    /// 生成跳页链接；页码 < 1 时钳到 1。
    static func url(page: Int, documentTitle: String? = nil) -> URL? {
        var components = URLComponents()
        components.scheme = scheme
        components.host = host
        var items = [URLQueryItem(name: "page", value: String(max(1, page)))]
        if let documentTitle, !documentTitle.isEmpty {
            items.append(URLQueryItem(name: "doc", value: documentTitle))
        }
        components.queryItems = items
        return components.url
    }

    /// 解析跳页链接；非 `kown-pdf://open` 或页码非法时返回 nil。
    static func parse(_ url: URL) -> Target? {
        guard url.scheme?.lowercased() == scheme,
              url.host?.lowercased() == host,
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let items = components.queryItems ?? []
        guard let rawPage = items.first(where: { $0.name == "page" })?.value,
              let page = Int(rawPage.trimmingCharacters(in: .whitespaces)), page >= 1 else { return nil }
        let doc = items.first(where: { $0.name == "doc" })?.value?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return Target(page: page, documentTitle: (doc?.isEmpty ?? true) ? nil : doc)
    }
}

/// 已忽略 / 已自动收起的升舱轮次 ID 持久化（仅保留最近 50 条，按插入先后淘汰）。
enum DuoEscalationDismissalStore {
    static let storageKey = "kown.duo.dismissedEscalationTurnIDs.v1"
    static let maximumCount = 50

    /// 把新 ID 追加到有序列表尾部（去重后移到最新），超出上限时丢弃最旧的。
    static func appending(_ id: UUID, to ordered: [UUID], limit: Int = maximumCount) -> [UUID] {
        var next = ordered.filter { $0 != id }
        next.append(id)
        let cap = max(1, limit)
        if next.count > cap {
            next.removeFirst(next.count - cap)
        }
        return next
    }

    static func load(from defaults: UserDefaults) -> [UUID] {
        let raw = defaults.stringArray(forKey: storageKey) ?? []
        return Array(raw.compactMap(UUID.init(uuidString:)).suffix(maximumCount))
    }

    static func save(_ ordered: [UUID], to defaults: UserDefaults) {
        defaults.set(ordered.suffix(maximumCount).map(\.uuidString), forKey: storageKey)
    }
}

@Observable
@MainActor
final class DuoWorkbenchCoordinator {
    static let shared = DuoWorkbenchCoordinator(persistence: .standard)

    /// 工作台自动轻收默认时长（秒）。
    static let defaultEscalationAutoDismissSeconds: TimeInterval = 8.0

    // MARK: - Studio 工作台状态

    var activeTab: DuoWorkbenchTab = .canvas
    var activePDF: DuoPDFDocumentTarget? = nil
    /// 当前 PDF 1-based 页码。
    var currentPDFPage: Int = 1
    /// 按文档路径记忆上次阅读的 1-based 页码，折展往返或切换文件后自动还原。
    var pdfPageMemoryByPath: [String: Int] = [:]
    /// 当前 PDF 缩放倍率（1.0 = 适配宽度/标准倍率）。
    var pdfZoomScale: CGFloat = 1.0
    /// 是否处于自动适配视口缩放。
    var pdfAutoScales: Bool = true
    /// 当前 PDF 中用户选中的文本（由 PDFView 通知实时同步）。
    var pdfSelectedText: String = ""
    /// 最近在当前会话中打开过的 PDF 列表（便于快速切换）。
    var recentPDFs: [DuoPDFDocumentTarget] = []
    /// 工作台内部是否存在已聚焦的文本输入框（Canvas 修改栏/源码编辑、交互工具修改栏、PDF 页码跳转框）。
    /// 供外层 `RootView` 按焦点归属动态切换 `.ignoresSafeArea(.keyboard)`，避免软键盘盖住右栏/上半屏输入框。
    var hasFocusedInputInWorkbench: Bool = false
    @ObservationIgnored private var focusedInputSources: Set<String> = []

    /// 折叠回 5.4" 外屏时自动收纳为顶栏可恢复胶囊。
    var isCollapsedToPill: Bool = false
    /// 折叠前记录的工作台快照，再次展开即刻恢复。
    private(set) var rememberedTabBeforeFold: DuoWorkbenchTab = .canvas
    private(set) var rememberedPDFBeforeFold: DuoPDFDocumentTarget? = nil
    private(set) var rememberedPDFPageBeforeFold: Int = 1

    // MARK: - Fold-to-Escalate 一键升舱状态

    var escalationCandidate: DuoFoldEscalationCandidate? = nil
    /// 外屏刚提问、流式尚未结束就物理展开时，记录等待该会话完成后触发升舱横幅。
    var pendingEscalationConversationID: UUID? = nil
    var isEscalatingCompare: Bool = false {
        didSet {
            if isEscalatingCompare {
                cancelAutoDismiss()
            }
        }
    }
    var escalationError: String? = nil {
        didSet {
            if let err = escalationError, !err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                cancelAutoDismiss()
            }
        }
    }
    var dismissedEscalationTurnIDs: Set<UUID> = []
    /// 已忽略轮次的插入顺序（用于最近 50 条淘汰与持久化）。
    @ObservationIgnored private var dismissedEscalationOrder: [UUID] = []
    /// 忽略记录的持久化目标；nil 表示仅内存（单测与临时实例）。
    @ObservationIgnored private let persistence: UserDefaults?
    /// 横幅被触摸 / 聚焦时暂停的自动倒计时剩余秒数（nil = 未暂停）。
    private(set) var pausedAutoDismissRemaining: TimeInterval? = nil
    /// 当前自动倒计时的截止时间。
    @ObservationIgnored private var autoDismissDeadline: Date?

    @ObservationIgnored private var autoDismissTask: Task<Void, Never>?

    /// 仅在空闲未点击升舱且无报错提示时允许 8 秒自动轻收。
    var shouldAllowEscalationAutoDismiss: Bool {
        !isEscalatingCompare && (escalationError?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    /// 当前是否挂有待触发的自动轻收计时任务（供单测验证竞态取消）。
    var hasScheduledAutoDismissTask: Bool {
        autoDismissTask != nil && !(autoDismissTask?.isCancelled ?? true)
    }

    init() {
        self.persistence = nil
    }

    /// 带持久化的构造：从 `UserDefaults` 恢复最近 50 条已忽略升舱轮次。
    init(persistence: UserDefaults?) {
        self.persistence = persistence
        if let persistence {
            let restored = DuoEscalationDismissalStore.load(from: persistence)
            dismissedEscalationOrder = restored
            dismissedEscalationTurnIDs = Set(restored)
        }
    }

    /// 记一条已忽略 / 已自动收起的升舱轮次（去重、最近 50 条淘汰并持久化）。
    func recordDismissedEscalation(turnID: UUID) {
        dismissedEscalationOrder = DuoEscalationDismissalStore.appending(turnID, to: dismissedEscalationOrder)
        dismissedEscalationTurnIDs = Set(dismissedEscalationOrder)
        if let persistence {
            DuoEscalationDismissalStore.save(dismissedEscalationOrder, to: persistence)
        }
    }

    // MARK: - 工作台动作

    func openCanvas(on viewModel: AppViewModel) {
        activeTab = .canvas
        isCollapsedToPill = false
        viewModel.showArtifactPanel = true
    }

    func openToolWorkbench(on viewModel: AppViewModel) {
        activeTab = .tool
        isCollapsedToPill = false
        viewModel.showArtifactPanel = true
    }

    /// 同步工作台内某个输入源的焦点状态（按 source 令牌引用计数，避免不同输入框切换焦点时误清空）。
    func setWorkbenchInputFocused(_ focused: Bool, source: String) {
        if focused {
            focusedInputSources.insert(source)
        } else {
            focusedInputSources.remove(source)
        }
        let next = !focusedInputSources.isEmpty
        if hasFocusedInputInWorkbench != next {
            hasFocusedInputInWorkbench = next
        }
    }

    /// 清空工作台全部输入焦点状态（工作台关闭或视图卸载时调用）。
    func clearWorkbenchInputFocus() {
        focusedInputSources.removeAll()
        if hasFocusedInputInWorkbench {
            hasFocusedInputInWorkbench = false
        }
    }

    func openPDFWorkbench(on viewModel: AppViewModel) {
        activeTab = .pdf
        isCollapsedToPill = false
        if activePDF == nil, let attached = viewModel.latestAttachedPDFTarget() {
            selectPDF(attached, page: nil)
        }
        viewModel.showArtifactPanel = true
    }

    func openPDF(
        _ target: DuoPDFDocumentTarget,
        page: Int? = nil,
        on viewModel: AppViewModel
    ) {
        selectPDF(target, page: page)
        activeTab = .pdf
        isCollapsedToPill = false
        viewModel.showArtifactPanel = true
    }

    func selectPDF(_ target: DuoPDFDocumentTarget, page: Int? = nil) {
        activePDF = target
        let remembered = pdfPageMemoryByPath[target.url.path] ?? 1
        let resolvedPage = DuoFoldEscalationPlanner.clampedPDFPage(
            page ?? remembered,
            pageCount: target.totalPages
        )
        currentPDFPage = resolvedPage
        pdfPageMemoryByPath[target.url.path] = resolvedPage
        pdfSelectedText = ""
        pdfAutoScales = true
        pdfZoomScale = 1.0

        recentPDFs.removeAll { $0.url == target.url }
        recentPDFs.insert(target, at: 0)
        if recentPDFs.count > 8 {
            recentPDFs = Array(recentPDFs.prefix(8))
        }
    }

    /// 跳转到指定 1-based 页码，自动做边界钳制并写入页码记忆。
    func setPDFPage(_ page: Int, totalPages: Int? = nil) {
        let count = totalPages ?? activePDF?.totalPages ?? 1
        let clamped = DuoFoldEscalationPlanner.clampedPDFPage(page, pageCount: count)
        if currentPDFPage != clamped {
            currentPDFPage = clamped
        }
        if let activePDF {
            pdfPageMemoryByPath[activePDF.url.path] = clamped
        }
    }

    func stepPDFPage(by delta: Int) {
        let count = activePDF?.totalPages ?? 1
        setPDFPage(currentPDFPage + delta, totalPages: count)
    }

    /// 响应用户捏合/手势缩放：关闭自动适配并回写最新缩放倍率，避免左侧流式刷新触发重绘时弹回。
    func syncPDFZoomFromUserGesture(scale: CGFloat) {
        guard scale.isFinite, scale > 0 else { return }
        let clamped = DuoPDFWorkbenchPolicy.clampedZoomScale(scale)
        if pdfAutoScales {
            pdfAutoScales = false
        }
        if abs(pdfZoomScale - clamped) > 0.005 {
            pdfZoomScale = clamped
        }
    }

    /// 按步长手动调节 PDF 缩放倍率（自动关闭 `pdfAutoScales`）。
    func adjustPDFZoom(by delta: CGFloat) {
        pdfAutoScales = false
        pdfZoomScale = DuoPDFWorkbenchPolicy.clampedZoomScale(pdfZoomScale + delta)
    }

    /// 指定精确缩放倍率（用于窄宽缩放百分比菜单选择）。
    func setPDFZoomScale(_ scale: CGFloat) {
        pdfAutoScales = false
        pdfZoomScale = DuoPDFWorkbenchPolicy.clampedZoomScale(scale)
    }

    /// 重置为视口自适应缩放。
    func resetPDFAutoScale() {
        pdfAutoScales = true
        pdfZoomScale = 1.0
    }

    /// 折叠回 5.4" 外屏：收纳工作台为顶栏胶囊并记住当前 Tab 与 PDF 页码。
    func collapseToOuterPill(on viewModel: AppViewModel) {
        guard viewModel.showArtifactPanel || isCollapsedToPill else { return }
        rememberedTabBeforeFold = activeTab
        rememberedPDFBeforeFold = activePDF
        rememberedPDFPageBeforeFold = currentPDFPage
        if let activePDF {
            pdfPageMemoryByPath[activePDF.url.path] = currentPDFPage
        }
        isCollapsedToPill = true
        viewModel.showArtifactPanel = false
    }

    /// 从外屏顶栏胶囊或再次展开内屏时恢复工作台与上次页码。
    func restoreFromOuterPill(on viewModel: AppViewModel) {
        guard isCollapsedToPill else { return }
        activeTab = rememberedTabBeforeFold
        if let pdf = rememberedPDFBeforeFold {
            activePDF = pdf
            let restoredPage = DuoFoldEscalationPlanner.clampedPDFPage(
                rememberedPDFPageBeforeFold,
                pageCount: pdf.totalPages
            )
            currentPDFPage = restoredPage
            pdfPageMemoryByPath[pdf.url.path] = restoredPage
        }
        isCollapsedToPill = false
        viewModel.showArtifactPanel = true
    }

    /// 用户主动关闭工作台（同时清除外屏折叠胶囊，不自动复现）。
    func closeWorkbench(on viewModel: AppViewModel) {
        isCollapsedToPill = false
        viewModel.showArtifactPanel = false
    }

    /// 外屏顶栏可恢复胶囊的简短文案。
    var collapsedPillLabel: String {
        switch rememberedTabBeforeFold {
        case .canvas:
            return "恢复画布"
        case .pdf:
            if let pdf = rememberedPDFBeforeFold {
                let name = pdf.title.count > 10 ? String(pdf.title.prefix(10)) + "…" : pdf.title
                return "\(name) · P.\(rememberedPDFPageBeforeFold)"
            }
            return "PDF · P.\(rememberedPDFPageBeforeFold)"
        case .tool:
            return "恢复工具"
        }
    }

    var collapsedPillSymbol: String {
        rememberedTabBeforeFold.symbol
    }

    // MARK: - 一键升舱横幅控制

    func cancelAutoDismiss() {
        autoDismissTask?.cancel()
        autoDismissTask = nil
        autoDismissDeadline = nil
        pausedAutoDismissRemaining = nil
    }

    /// 横幅被触摸 / 获得焦点时暂停自动倒计时，记下剩余时长。
    func pauseAutoDismiss(now: Date = Date()) {
        guard let deadline = autoDismissDeadline, autoDismissTask != nil else { return }
        let remaining = max(0.5, deadline.timeIntervalSince(now))
        autoDismissTask?.cancel()
        autoDismissTask = nil
        autoDismissDeadline = nil
        pausedAutoDismissRemaining = remaining
    }

    /// 触摸结束 / 失去焦点后按剩余时长恢复自动倒计时。
    func resumeAutoDismiss() {
        guard let remaining = pausedAutoDismissRemaining else { return }
        pausedAutoDismissRemaining = nil
        guard let candidate = escalationCandidate else { return }
        scheduleAutoDismiss(for: candidate, after: remaining)
    }

    private func scheduleAutoDismiss(for candidate: DuoFoldEscalationCandidate, after seconds: TimeInterval) {
        guard seconds > 0, shouldAllowEscalationAutoDismiss else { return }
        let targetID = candidate.id
        let turnID = candidate.turnID
        autoDismissDeadline = Date().addingTimeInterval(seconds)
        autoDismissTask = Task { @MainActor [weak self] in
            let nanos = UInt64(seconds * 1_000_000_000)
            try? await Task.sleep(nanoseconds: nanos)
            guard !Task.isCancelled, let self else { return }
            self.autoDismissDeadline = nil
            guard self.shouldAllowEscalationAutoDismiss else {
                self.autoDismissTask = nil
                return
            }
            if self.escalationCandidate?.id == targetID {
                self.escalationCandidate = nil
                // 自动收起同样记入忽略列表：同一轮次再折展不会反复弹出。
                self.recordDismissedEscalation(turnID: turnID)
            }
            self.autoDismissTask = nil
        }
    }

    func presentFoldEscalation(
        _ candidate: DuoFoldEscalationCandidate,
        autoDismissAfter seconds: TimeInterval = DuoWorkbenchCoordinator.defaultEscalationAutoDismissSeconds
    ) {
        cancelAutoDismiss()
        escalationError = nil
        escalationCandidate = candidate
        pendingEscalationConversationID = nil

        scheduleAutoDismiss(for: candidate, after: seconds)
    }

    func dismissEscalation(turnID: UUID? = nil) {
        cancelAutoDismiss()
        if let id = turnID ?? escalationCandidate?.turnID {
            recordDismissedEscalation(turnID: id)
        }
        escalationCandidate = nil
        escalationError = nil
        pendingEscalationConversationID = nil
    }

    func clearEscalationBanner() {
        cancelAutoDismiss()
        escalationCandidate = nil
        escalationError = nil
    }

    // MARK: - 左对话 → 右 PDF 反向跳页

    /// 按链接里的文档标题挑选目标 PDF：先精确匹配当前 / 最近 / 折叠前 / 输入栏附件，找不到时回退到当前或折叠前文档。
    func resolvePDFTarget(
        documentTitle: String?,
        attachedTargets: [DuoPDFDocumentTarget] = []
    ) -> DuoPDFDocumentTarget? {
        var pool: [DuoPDFDocumentTarget] = []
        if let activePDF { pool.append(activePDF) }
        if let rememberedPDFBeforeFold { pool.append(rememberedPDFBeforeFold) }
        pool.append(contentsOf: recentPDFs)
        pool.append(contentsOf: attachedTargets)
        if let documentTitle, !documentTitle.isEmpty,
           let matched = pool.first(where: { $0.title == documentTitle }) {
            return matched
        }
        return activePDF ?? rememberedPDFBeforeFold ?? recentPDFs.first ?? attachedTargets.last
    }

    /// 处理 `kown-pdf://open?page=N`：展开 / 恢复 PDF 工作台并跳到第 N 页。返回是否已处理。
    @discardableResult
    func handlePDFQuoteLink(_ url: URL, on viewModel: AppViewModel) -> Bool {
        guard let link = DuoPDFQuoteLink.parse(url) else { return false }
        guard let target = resolvePDFTarget(
            documentTitle: link.documentTitle,
            attachedTargets: viewModel.attachedPDFTargets()
        ) else {
            // 没有可用文档时仍打开 PDF 工作台，让用户选择文件。
            openPDFWorkbench(on: viewModel)
            return true
        }
        openPDF(target, page: link.page, on: viewModel)
        return true
    }
}

// MARK: - AppViewModel 扩展（外屏展开一键升舱 + PDF 追问联动）

extension AppViewModel {

    /// 读取当前输入栏附件中最新的 PDF 文档目标（供 PDF 工作台默认加载）。
    func latestAttachedPDFTarget() -> DuoPDFDocumentTarget? {
        for att in attachments.reversed() {
            if case .pdf(let payload) = att {
                return DuoPDFDocumentTarget(
                    id: payload.id,
                    title: payload.name,
                    url: payload.url,
                    totalPages: max(1, payload.pageCount)
                )
            }
        }
        return nil
    }

    /// 列出当前输入栏附带的所有 PDF 目标。
    func attachedPDFTargets() -> [DuoPDFDocumentTarget] {
        attachments.compactMap { att in
            guard case .pdf(let payload) = att else { return nil }
            return DuoPDFDocumentTarget(
                id: payload.id,
                title: payload.name,
                url: payload.url,
                totalPages: max(1, payload.pageCount)
            )
        }
    }

    /// 将 PDF 当前页或选中文本插入输入框并请求聚焦，方便围绕当前页直接追问。
    func insertPDFQuoteIntoComposer(
        documentTitle: String,
        page: Int,
        selectedText: String?,
        pageExcerpt: String?
    ) {
        let snippet = DuoFoldEscalationPlanner.formatPDFQuoteForPrompt(
            documentTitle: documentTitle,
            page: page,
            selectedText: selectedText,
            pageExcerpt: pageExcerpt
        )
        let existing = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if existing.isEmpty {
            prompt = snippet
        } else {
            prompt = existing + "\n\n" + snippet
        }
        focusInputRequest &+= 1
    }

    /// 监测到 `.outerCompact -> .innerUnfolded` 展开跃迁时调用：
    /// 若当前为 `.direct` 会话且有最近一轮已完成回答，滑出 `FoldEscalationBannerView`；
    /// 若用户刚在外屏提问且仍在流式生成，先挂起等待本轮落盘后自动触发。
    func evaluateFoldEscalationOnUnfold(coordinator: DuoWorkbenchCoordinator = .shared) {
        guard let conv = selectedConversation, conv.mode == .direct else {
            coordinator.clearEscalationBanner()
            coordinator.pendingEscalationConversationID = nil
            return
        }

        if isRunning && runningConvID == conv.id {
            coordinator.pendingEscalationConversationID = conv.id
            return
        }

        let candidate = DuoFoldEscalationPlanner.evaluateCandidate(
            conversation: conv,
            providers: providers,
            isRunning: isRunning,
            runningConvID: runningConvID,
            dismissedTurnIDs: coordinator.dismissedEscalationTurnIDs,
            hasAPIKey: { KeychainStore.hasKey(id: $0.id) }
        )
        if let candidate {
            coordinator.presentFoldEscalation(candidate)
        } else {
            coordinator.clearEscalationBanner()
        }
    }

    /// 一键动作 ①：「升舱双模型并排对比」
    /// 新建关联 `.compare` 会话并**直接复用外屏已生成的首模型回答与统计作为左栏**，
    /// 仅向第 2 个启用模型发起单路流式请求填入右栏，省 50% Token 与等待时间。
    @discardableResult
    func escalateDirectTurnToCompare(
        turnID: UUID? = nil,
        secondaryProviderID: UUID? = nil,
        coordinator: DuoWorkbenchCoordinator = .shared
    ) -> UUID? {
        guard !isRunning else { return nil }
        guard let sourceConv = selectedConversation,
              sourceConv.mode == .direct else { return nil }

        let targetTurnIdx: Int
        if let turnID, let idx = sourceConv.turns.firstIndex(where: { $0.id == turnID }) {
            targetTurnIdx = idx
        } else if !sourceConv.turns.isEmpty {
            targetTurnIdx = sourceConv.turns.count - 1
        } else {
            return nil
        }
        let sourceTurn = sourceConv.turns[targetTurnIdx]

        guard let primary = DuoFoldEscalationPlanner.primaryProvider(
            for: sourceTurn,
            fallbackProviders: providers
        ) else { return nil }

        let secondary: ProviderConfig?
        if let secondaryProviderID,
           let explicit = providers.first(where: { $0.id == secondaryProviderID && $0.enabled && $0.id != primary.id }) {
            secondary = explicit
        } else {
            secondary = DuoFoldEscalationPlanner.selectSecondaryProvider(
                primary: primary,
                availableProviders: providers,
                hasAPIKey: { KeychainStore.hasKey(id: $0.id) }
            )
        }
        guard let secondary else {
            coordinator.cancelAutoDismiss()
            coordinator.escalationError = "需要至少启用 2 个模型才能开启双模型并排对比。"
            return nil
        }

        // 开始升舱执行：立即取消 8 秒自动收起计时，避免推理模型耗时超过 8 秒时误清状态。
        coordinator.cancelAutoDismiss()
        coordinator.isEscalatingCompare = true
        coordinator.escalationError = nil
        coordinator.dismissedEscalationTurnIDs.insert(sourceTurn.id)
        coordinator.pendingEscalationConversationID = nil
        coordinator.escalationCandidate = nil

        // 构造目标 Compare 会话（继承前置上下文、系统提示与项目归属，锁定双模型面板）。
        let compareConv = DuoFoldEscalationPlanner.makeCompareEscalationConversation(
            from: sourceConv,
            upToTurnIndex: targetTurnIdx,
            primary: primary,
            secondary: secondary
        )
        let compareConvID = compareConv.id

        conversations.insert(compareConv, at: 0)
        selectedConversationID = compareConvID
        activeMode = .compare
        followUpSuggestions = []
        followUpError = nil
        ConversationStore.save(compareConv)

        // 重建历史上下文（仅包含被升舱轮之前的 turns）。
        let contextSummary = ConversationSummarizer.summaryForNextSend(compareConv)
        let priorTurns = ConversationSummarizer.priorTurnsForReplay(compareConv)

        // 左栏：直接复用外屏已生成的首模型回答与统计（0 Token、0 等待）。
        let primaryKey = primary.id.uuidString
        let primaryState = ResponseState.historical(
            id: primary.id,
            text: sourceTurn.responses[primaryKey] ?? "",
            error: sourceTurn.errors[primaryKey],
            reasoning: sourceTurn.reasoningByProvider?[primaryKey] ?? ""
        )
        if let usage = sourceTurn.tokenUsage?[primaryKey] {
            primaryState.inputTokens = usage.input
            primaryState.outputTokens = usage.output
            primaryState.cachedInputTokens = usage.cachedInput
        }
        if let sources = sourceTurn.sourcesByProvider?[primaryKey] {
            primaryState.sources = sources
        }

        // 右栏：仅向第 2 个启用模型发起单路流式请求。
        let secondaryState = ResponseState(id: secondary.id)
        secondaryState.reset()

        liveStates = [
            primary.id: primaryState,
            secondary.id: secondaryState
        ]
        liveChairState = nil
        liveSummaryState = nil
        liveDebateRounds = []
        liveTournamentRounds = []
        liveTurnPrompt = sourceTurn.prompt
        liveTurnImages = sourceTurn.images ?? []
        liveSources = sourceTurn.sources ?? []

        runningTask?.cancel()
        isRunning = true
        runningConvID = compareConvID

        let promptToSend = sourceTurn.prompt
        let sysPrompt = sourceTurn.systemPrompt
        let convTitle = compareConv.title
        let convTemp = compareConv.conversationTemperature
        let convTopP = compareConv.conversationTopP
        let convMaxTokens = compareConv.conversationMaxTokens
        let roundDate = Date()
        let roundID = "duo-escalate-\(String(UUID().uuidString.prefix(8)))"

        runningTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                self.isRunning = false
                self.runningConvID = nil
                self.runningTask = nil
                self.liveTurnPrompt = nil
                self.liveTurnImages = []
                self.liveStates = [:]
                self.liveSources = []
                coordinator.isEscalatingCompare = false
            }

            var collected = ""
            var collectedReasoning = ""
            var usage: TurnTokenUsage? = nil
            var failure: String? = nil
            var collectedSources: [SourceRef] = []
            var seenSourceURLs = Set<String>()

            do {
                let apiKey = secondary.kind.needsAPIKey ? (try KeychainStore.load(id: secondary.id)) : ""
                let client = ProviderRegistry.client(for: secondary.kind)
                let trimmedSys = sysPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
                var options = ChatOptions(
                    systemPrompt: trimmedSys.isEmpty ? nil : trimmedSys,
                    temperature: convTemp ?? secondary.temperature,
                    topP: convTopP,
                    maxTokens: convMaxTokens ?? secondary.maxTokens
                )
                options.contextSummary = contextSummary
                options.priorTurns = priorTurns

                for try await chunk in client.stream(
                    prompt: promptToSend,
                    options: options,
                    config: secondary,
                    apiKey: apiKey
                ) {
                    if Task.isCancelled { throw CancellationError() }
                    switch chunk {
                    case .text(let chunkText):
                        collected += chunkText
                        secondaryState.append(chunkText)
                    case .reasoning(let reasoningChunk):
                        collectedReasoning += reasoningChunk
                        secondaryState.appendReasoning(reasoningChunk)
                    case .toolEvent(let msg):
                        secondaryState.logEvent(msg)
                    case .toolStep(let step):
                        secondaryState.upsertToolStep(step)
                    case .sources(let refs):
                        for ref in refs where seenSourceURLs.insert(ref.url).inserted {
                            collectedSources.append(ref)
                            secondaryState.sources.append(ref)
                        }
                    case .usage(let input, let output, let cached):
                        let nextInput = max(usage?.input ?? 0, input)
                        let nextOutput = (usage?.output ?? 0) + output
                        let nextCached = max(usage?.cachedInput ?? 0, cached)
                        usage = TurnTokenUsage(input: nextInput, output: nextOutput, cachedInput: nextCached)
                        secondaryState.inputTokens = nextInput
                        secondaryState.outputTokens = nextOutput
                        secondaryState.cachedInputTokens = nextCached
                        UsageStore.shared.record(
                            providerKind: secondary.kind,
                            model: secondary.model,
                            inputTokens: input,
                            outputTokens: output,
                            cachedTokens: cached
                        )
                    }
                }
                secondaryState.finish()
            } catch is CancellationError {
                failure = "已取消"
                secondaryState.fail("已取消")
            } catch {
                failure = error.localizedDescription
                secondaryState.fail(error.localizedDescription)
            }

            ResponseLogger.writeAsync(.init(
                roundID: roundID,
                timestamp: roundDate,
                providerName: secondary.displayName,
                providerKind: secondary.kind.rawValue,
                baseURL: secondary.baseURL,
                model: secondary.model,
                prompt: promptToSend,
                systemPrompt: sysPrompt,
                response: collected,
                elapsedSeconds: secondaryState.elapsedSeconds,
                error: failure,
                conversationTitle: convTitle,
                conversationID: compareConvID.uuidString
            ))

            let mergedTurn = DuoFoldEscalationPlanner.makeEscalatedCompareTurn(
                from: sourceTurn,
                primary: primary,
                secondary: secondary,
                secondaryText: collected,
                secondaryReasoning: collectedReasoning,
                secondaryError: failure,
                secondaryUsage: usage,
                secondarySources: collectedSources
            )

            if let idx = self.conversations.firstIndex(where: { $0.id == compareConvID }) {
                self.conversations[idx].turns.append(mergedTurn)
                self.conversations[idx].updatedAt = Date()
                ConversationStore.save(self.conversations[idx])
            }
        }

        return compareConvID
    }

    /// 一键动作 ②：「转议会多模型裁决」
    /// 带入原问题一键开启 Council 并发探讨并收起升舱横幅。
    func escalateDirectTurnToCouncil(
        turnID: UUID? = nil,
        coordinator: DuoWorkbenchCoordinator = .shared
    ) {
        guard !isRunning, let conv = selectedConversation else { return }
        let targetID = turnID ?? conv.turns.last?.id
        guard let targetID else { return }
        coordinator.dismissEscalation(turnID: targetID)
        escalateToCouncil(turnID: targetID)
    }
}
