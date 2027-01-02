import SwiftUI

/// 第 1～9 路社媒专项工坊插槽标识，供总集成阶段一键挂接对应子工坊视图。
enum SocialWorkshopSlot: String, CaseIterable, Identifiable, Hashable, Sendable {
    case xhsCarousel
    case xThreadWeibo
    case wechatMoments
    case videoTeleprompter
    case glanceViralSkins
    case hotTopicRadar
    case voiceCloneRewriter
    case podcastAudiogram
    case battleLandingOG

    var id: String { rawValue }

    var title: String {
        switch self {
        case .xhsCarousel:        return "小红书轮播工坊"
        case .xThreadWeibo:       return "X 串推 / 微博拆条"
        case .wechatMoments:      return "公众号与朋友圈"
        case .videoTeleprompter:  return "短视频口播提词"
        case .glanceViralSkins:   return "爆款视觉皮肤卡"
        case .hotTopicRadar:      return "全网热点雷达"
        case .voiceCloneRewriter: return "人设声线改写"
        case .podcastAudiogram:   return "播客声波金句卡"
        case .battleLandingOG:    return "盲测网页与 OG 卡"
        }
    }

    var shortTitle: String {
        switch self {
        case .xhsCarousel:        return "小红书图"
        case .xThreadWeibo:       return "X 串推"
        case .wechatMoments:      return "微信文案"
        case .videoTeleprompter:  return "口播提词"
        case .glanceViralSkins:   return "爆款皮肤"
        case .hotTopicRadar:      return "热点雷达"
        case .voiceCloneRewriter: return "声线改写"
        case .podcastAudiogram:   return "声波卡"
        case .battleLandingOG:    return "盲测网页"
        }
    }

    var subtitle: String {
        switch self {
        case .xhsCarousel:        return "3:4 干货图文分页与封面排版"
        case .xThreadWeibo:       return "观点编号串推与争议引爆结构"
        case .wechatMoments:      return "深度复盘长文与朋友圈短评"
        case .videoTeleprompter:  return "分镜口播脚本与滚动提词录制"
        case .glanceViralSkins:   return "多模型结论一键套用社媒海报皮肤"
        case .hotTopicRadar:      return "追踪趋势话题与反差切入角度"
        case .voiceCloneRewriter: return "按创作者口吻批量跨平台转写"
        case .podcastAudiogram:   return "双人音频切片与动态声波字幕"
        case .battleLandingOG:    return "匿名投票对比 H5 与社交分享卡片"
        }
    }

    var symbol: String {
        switch self {
        case .xhsCarousel:        return "square.stack.3d.up.fill"
        case .xThreadWeibo:       return "text.bubble.fill"
        case .wechatMoments:      return "doc.richtext.fill"
        case .videoTeleprompter:  return "video.fill"
        case .glanceViralSkins:   return "sparkles.rectangle.stack.fill"
        case .hotTopicRadar:      return "flame.fill"
        case .voiceCloneRewriter: return "waveform.badge.mic"
        case .podcastAudiogram:   return "waveform.circle.fill"
        case .battleLandingOG:    return "safari.fill"
        }
    }

    var mappedPlatform: SocialPlatform {
        switch self {
        case .xhsCarousel:        return .xiaohongshu
        case .xThreadWeibo:       return .xThread
        case .wechatMoments:      return .wechatArticle
        case .videoTeleprompter:  return .shortVideo
        case .glanceViralSkins:   return .xiaohongshu
        case .hotTopicRadar:      return .xThread
        case .voiceCloneRewriter: return .wechatMoments
        case .podcastAudiogram:   return .podcastAudiogram
        case .battleLandingOG:    return .battleLanding
        }
    }

    var tint: Color {
        switch self {
        case .xhsCarousel:        return Color(red: 0.94, green: 0.25, blue: 0.34)
        case .xThreadWeibo:       return Color(red: 0.14, green: 0.54, blue: 0.92)
        case .wechatMoments:      return Color(red: 0.12, green: 0.68, blue: 0.42)
        case .videoTeleprompter:  return Color(red: 0.92, green: 0.46, blue: 0.18)
        case .glanceViralSkins:   return Color(red: 0.62, green: 0.36, blue: 0.92)
        case .hotTopicRadar:      return Color(red: 0.92, green: 0.32, blue: 0.22)
        case .voiceCloneRewriter: return Color(red: 0.22, green: 0.56, blue: 0.84)
        case .podcastAudiogram:   return Color(red: 0.48, green: 0.38, blue: 0.88)
        case .battleLandingOG:    return Color(red: 0.10, green: 0.64, blue: 0.62)
        }
    }
}

/// 打开专项工坊时透传的当前上下文与草稿载荷。
struct SocialWorkshopLaunchPayload: Equatable, Sendable {
    let slot: SocialWorkshopSlot
    let sourceTitle: String
    let sourceText: String
    let sourceConversationID: UUID?
    let draft: SocialPublishDraft?
}

/// 第 1～9 路专项工坊可选回调插槽集合（支持按工坊单独绑定或统一路由）。
@MainActor
struct SocialWorkshopLaunchHandlers {
    var onOpenXHSCarousel: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenXThreadWeibo: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenWechatMoments: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenVideoTeleprompter: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenGlanceViralSkins: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenHotTopicRadar: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenVoiceCloneRewriter: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenPodcastAudiogram: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenBattleLandingOG: ((SocialWorkshopLaunchPayload) -> Void)? = nil
    var onOpenWorkshop: ((SocialWorkshopLaunchPayload) -> Void)? = nil

    static let empty = SocialWorkshopLaunchHandlers()

    func canLaunch(_ slot: SocialWorkshopSlot) -> Bool {
        specificHandler(for: slot) != nil || onOpenWorkshop != nil
    }

    @discardableResult
    func launch(_ payload: SocialWorkshopLaunchPayload) -> Bool {
        if let specific = specificHandler(for: payload.slot) {
            specific(payload)
            return true
        }
        if let generic = onOpenWorkshop {
            generic(payload)
            return true
        }
        return false
    }

    private func specificHandler(for slot: SocialWorkshopSlot) -> ((SocialWorkshopLaunchPayload) -> Void)? {
        switch slot {
        case .xhsCarousel:        return onOpenXHSCarousel
        case .xThreadWeibo:       return onOpenXThreadWeibo
        case .wechatMoments:      return onOpenWechatMoments
        case .videoTeleprompter:  return onOpenVideoTeleprompter
        case .glanceViralSkins:   return onOpenGlanceViralSkins
        case .hotTopicRadar:      return onOpenHotTopicRadar
        case .voiceCloneRewriter: return onOpenVoiceCloneRewriter
        case .podcastAudiogram:   return onOpenPodcastAudiogram
        case .battleLandingOG:    return onOpenBattleLandingOG
        }
    }
}

/// iPhone Duo 社媒中心双屏折痕布局策略（纯函数，便于单测验证）。
enum SocialMediaHubLayoutPolicy {
    static let minimumDualPaneWidth: CGFloat = 620

    /// 5.4" 外屏始终走单列清爽卡片流；7.6" 内屏与宽屏桌面在宽度满足阈值时启用双栏。
    static func usesDualPane(
        for context: iPhoneDuoLayoutContext,
        availableWidth: CGFloat
    ) -> Bool {
        switch context.posture {
        case .outerCompact:
            return false
        case .innerUnfolded, .desktopWide:
            guard availableWidth.isFinite, availableWidth > 0 else { return true }
            return availableWidth >= minimumDualPaneWidth
        }
    }

    /// 中央折痕安全槽宽度：7.6" 内屏严格对齐 `iPhoneDuoSpec.innerHingeSafeGutter` (24pt)。
    static func centralGutterWidth(for context: iPhoneDuoLayoutContext) -> CGFloat {
        switch context.posture {
        case .outerCompact:  return 0
        case .innerUnfolded: return iPhoneDuoSpec.innerHingeSafeGutter
        case .desktopWide:   return 16
        }
    }

    /// 计算双栏左右宽度与中央安全槽宽度，确保 7.6" 内屏左右栏严格对称避让 24pt 中央折痕。
    static func dualPaneWidths(
        totalWidth: CGFloat,
        context: iPhoneDuoLayoutContext
    ) -> (leftWidth: CGFloat, gutterWidth: CGFloat, rightWidth: CGFloat) {
        guard totalWidth.isFinite, totalWidth > 0 else { return (0, 0, 0) }
        let gutter = centralGutterWidth(for: context)
        let usable = max(0, totalWidth - gutter)
        switch context.posture {
        case .outerCompact:
            return (totalWidth, 0, 0)
        case .innerUnfolded:
            let left = (usable / 2).rounded(.down)
            let right = max(0, usable - left)
            return (left, gutter, right)
        case .desktopWide:
            let idealLeft = min(460, max(340, (usable * 0.44).rounded(.down)))
            let left = min(idealLeft, max(0, usable - 320))
            let right = max(0, usable - left)
            return (left, gutter, right)
        }
    }

    /// 统一折痕轴向决策：951×669 左右双栏避让 24pt 竖折痕，669×951 上下分屏避让 24pt 横折痕，外屏单列。
    static func resolveSplitMode(
        context: iPhoneDuoLayoutContext,
        viewport: DuoViewportMetrics,
        containerFrameInGlobal: CGRect
    ) -> SocialWorkshopSplitMode {
        SocialStudioSheetChromeSpec.resolveSplitMode(
            context: context,
            viewport: viewport,
            containerFrameInGlobal: containerFrameInGlobal,
            desktopInspectorWidth: 420
        )
    }
}

/// 社媒总控台左侧/外屏分区导航页签。
enum SocialMediaHubSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case kanban
    case planner
    case workshops

    var id: String { rawValue }

    var title: String {
        switch self {
        case .kanban:    return "草稿看板"
        case .planner:   return "7天排期"
        case .workshops: return "专项工坊"
        }
    }

    var symbol: String {
        switch self {
        case .kanban:    return "rectangle.3.group.fill"
        case .planner:   return "calendar.badge.clock"
        case .workshops: return "wand.and.stars"
        }
    }
}

/// 平台强调色映射。
extension SocialPlatform {
    var hubTint: Color {
        switch self {
        case .xiaohongshu:      return Color(red: 0.94, green: 0.25, blue: 0.34)
        case .xThread:          return Color(red: 0.14, green: 0.54, blue: 0.92)
        case .wechatArticle:    return Color(red: 0.10, green: 0.66, blue: 0.44)
        case .wechatMoments:    return Color(red: 0.16, green: 0.72, blue: 0.54)
        case .shortVideo:       return Color(red: 0.92, green: 0.46, blue: 0.18)
        case .battleLanding:    return Color(red: 0.12, green: 0.60, blue: 0.66)
        case .podcastAudiogram: return Color(red: 0.54, green: 0.38, blue: 0.88)
        }
    }
}

extension SocialDraftStatus {
    var hubTint: Color {
        switch self {
        case .idea:           return Color(red: 0.88, green: 0.58, blue: 0.16)
        case .inProgress:     return Color(red: 0.20, green: 0.54, blue: 0.92)
        case .readyToPublish: return Color(red: 0.56, green: 0.38, blue: 0.88)
        case .published:      return Color(red: 0.12, green: 0.68, blue: 0.46)
        }
    }
}

extension SocialAuditGrade {
    var hubTint: Color {
        switch self {
        case .s: return Color(red: 0.10, green: 0.68, blue: 0.46)
        case .a: return Color(red: 0.16, green: 0.54, blue: 0.92)
        case .b: return Color(red: 0.90, green: 0.56, blue: 0.16)
        case .c: return Color(red: 0.88, green: 0.26, blue: 0.26)
        }
    }
}

/// 一体化「社媒创作与排期中心（Social Media Hub）」一级总控台。
///
/// 布局与栈安全设计：
/// - 5.4" 外屏（`.outerCompact`）：清爽单列分区卡片、四态草稿流与弹层编辑自检；
/// - 7.6" 内屏（`.innerUnfolded`）：严格避开 `24pt` 中央折痕安全槽，左导航看板 + 右编辑自检双栏；
/// - 全视图严守 iOS 1MB 主线程栈红线：单条连续修饰符链 ≤ 5 层，并在各分区边界用 `kownEraseToAnyView()` 截断泛型树。
struct SocialMediaHubView: View {
    @Bindable var store: SocialPublishDraftStore
    var sourceTitle: String = ""
    var sourceText: String = ""
    var sourceConversationID: UUID? = nil
    var workshopHandlers: SocialWorkshopLaunchHandlers = .empty
    var onClose: (() -> Void)? = nil

    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var duoViewport
    @Environment(\.socialWorkshopChromeHost) private var chromeHost

    @State private var activeSection: SocialMediaHubSection = .kanban
    @State private var filter: SocialPublishDraftFilter = .all
    @State private var selectedDraftID: UUID?
    @State private var showingCompactEditorSheet: Bool = false

    @State private var plannerTopic: String = ""
    @State private var plannerStrategy: SocialCampaignStrategy = .sevenDayCrossPlatform
    @State private var plannerStartDate: Date = Date()
    @State private var previewPlan: SocialCampaignPlan?

    @State private var feedbackBanner: String?
    @State private var isSyncingReminders: Bool = false
    @State private var containerWidth: CGFloat = 0
    @State private var bodyFrameInGlobal: CGRect = .zero
    @State private var shareAnchor = DuoShareAnchorBox()

    private let hubAccent = Color(red: 0.88, green: 0.36, blue: 0.30)

    private var selectedDraft: SocialPublishDraft? {
        if let id = selectedDraftID, let match = store.draft(id: id) {
            return match
        }
        return store.drafts.first
    }

    private var resolvedSplitMode: SocialWorkshopSplitMode {
        let frame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: bodyFrameInGlobal,
            fallbackContext: duoContext
        )
        return SocialMediaHubLayoutPolicy.resolveSplitMode(
            context: duoContext,
            viewport: duoViewport,
            containerFrameInGlobal: frame
        )
    }

    var body: some View {
        let isMultiPane = !resolvedSplitMode.isSingleColumn
        return VStack(spacing: 0) {
            topHeaderBar
            Divider()
            contentBody
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    if frame.width > 100, abs(containerWidth - frame.width) > 1 {
                        containerWidth = frame.width
                    }
                    if frame.width > 100, frame.height > 100,
                       abs(bodyFrameInGlobal.width - frame.width) > 1
                        || abs(bodyFrameInGlobal.height - frame.height) > 1
                        || abs(bodyFrameInGlobal.minX - frame.minX) > 1
                        || abs(bodyFrameInGlobal.minY - frame.minY) > 1 {
                        bodyFrameInGlobal = frame
                    }
                }
                .kownEraseToAnyView()
        }
        .kownSocialFullBleedWindowBackground()
        .onAppear(perform: bootstrapInitialState)
        .onChange(of: isMultiPane) { _, expandedToMultiPane in
            if expandedToMultiPane && showingCompactEditorSheet {
                showingCompactEditorSheet = false
            }
        }
        .sheet(isPresented: $showingCompactEditorSheet) {
            compactEditorSheetContent
        }
        .kownEraseToAnyView()
    }

    // MARK: - 顶栏

    private var isCompactHeader: Bool {
        SocialStudioSheetChromeSpec.usesCompactHeader(
            posture: duoContext.posture,
            containerWidth: containerWidth
        )
    }

    private var topHeaderBar: AnyView {
        let inset = duoContext.contentHorizontalInset
        let btnSide = iPhoneDuoChromeMetrics.headerButtonSide
        let newDraftButton = Button(action: createNewDraftAction) {
            Label(isCompactHeader ? "新建草稿" : "新建草稿", systemImage: "plus")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 10)
                .frame(minHeight: btnSide)
        }
        .buttonStyle(.borderedProminent)
        .tint(hubAccent)
        .fixedSize()
        .kownEraseToAnyView()

        let embeddedHost = chromeHost.isEmbedded
        let closeBtn: AnyView = {
            guard !embeddedHost, let onClose else { return EmptyView().kownEraseToAnyView() }
            return Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.caption.weight(.bold))
                    .frame(width: btnSide, height: btnSide)
            }
            .buttonStyle(.bordered)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭社媒创作与排期中心")
            .kownEraseToAnyView()
        }()

        let headerRows: AnyView = {
            if isCompactHeader {
                return VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        headerIdentity
                        Spacer(minLength: 6)
                        closeBtn
                    }
                    HStack(spacing: 8) {
                        archiveExportMenu(buttonHeight: btnSide)
                        newDraftButton
                        Spacer(minLength: 0)
                    }
                }
                .kownEraseToAnyView()
            }
            return HStack(spacing: 10) {
                headerIdentity
                Spacer(minLength: 8)
                archiveExportMenu(buttonHeight: btnSide)
                newDraftButton
                closeBtn
            }
            .kownEraseToAnyView()
        }()

        return VStack(alignment: .leading, spacing: 8) {
            headerRows

            if let feedbackBanner, !feedbackBanner.isEmpty {
                feedbackPill(feedbackBanner)
            }
        }
        .padding(.horizontal, inset)
        .padding(.vertical, 10)
        .background(Color.platformControlBackground.opacity(0.45))
        .kownEraseToAnyView()
    }

    private func archiveExportMenu(buttonHeight: CGFloat) -> AnyView {
        Menu {
            Button("复制 Markdown 宣发手册") {
                exportArchiveToClipboard(format: .markdown)
            }
            Button("复制 JSON 资产包") {
                exportArchiveToClipboard(format: .json)
            }
            Divider()
            #if os(iOS)
            Button("导出并系统分享归档包") {
                exportArchiveBundleToDisk()
            }
            #else
            Button("保存 Markdown + JSON 到文档目录") {
                exportArchiveBundleToDisk()
            }
            #endif
        } label: {
            Label(duoContext.isOuterCompact ? "导出" : "归档导出", systemImage: "square.and.arrow.up")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .frame(minHeight: buttonHeight)
        }
        .buttonStyle(.bordered)
        .disabled(store.drafts.isEmpty)
        .kownDuoShareAnchor(shareAnchor)
    }

    private var headerIdentity: AnyView {
        let embeddedHost = chromeHost.isEmbedded
        return HStack(spacing: 10) {
            Image(systemName: "megaphone.fill")
                .font(.headline.weight(.semibold))
                .foregroundStyle(.white)
                .frame(width: embeddedHost ? 28 : 34, height: embeddedHost ? 28 : 34)
                .background(hubAccent, in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            VStack(alignment: .leading, spacing: 2) {
                Text("社媒创作与排期中心")
                    .font(embeddedHost ? .subheadline.weight(.bold) : .headline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                if !embeddedHost {
                    Text(headerSubtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var headerSubtitle: String {
        let counts = store.statusCounts()
        let ready = counts[.readyToPublish] ?? 0
        let published = counts[.published] ?? 0
        let postureTag = duoContext.posture.shortLabel
        if !sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return "\(postureTag) · 已衔接「\(String(sourceTitle.prefix(16)))」· 待发 \(ready) · 已发 \(published)"
        }
        return "\(postureTag) · 资产 \(store.drafts.count) · 待发 \(ready) · 已发 \(published)"
    }

    private func feedbackPill(_ text: String) -> AnyView {
        HStack(spacing: 6) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(Color(red: 0.10, green: 0.66, blue: 0.46))
            Text(text)
                .font(.caption)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button("收起") { feedbackBanner = nil }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.platformControlBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - 形态自适应主体

    private var contentBody: AnyView {
        let mode = resolvedSplitMode
        if mode.isSingleColumn {
            return outerCompactBody
        }
        return multiPaneBody(splitMode: mode)
    }

    private var outerCompactBody: AnyView {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                sourceContextBannerIfNeeded
                sectionTabBar
                activeLeftSectionView
                if let current = selectedDraft, activeSection == .kanban {
                    compactQuickAuditSummaryCard(for: current)
                }
            }
            .padding(duoContext.contentHorizontalInset)
        }
        .kownSocialReclaimOuterStatusColumn()
    }

    private func multiPaneBody(splitMode: SocialWorkshopSplitMode) -> AnyView {
        let isHorizontalCrease = splitMode.isHorizontalHingeSplit
        let stackLayout = isHorizontalCrease
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))

        let leftW: CGFloat? = {
            if case .verticalHingeSideBySide(let w, _, _) = splitMode { return w }
            return nil
        }()
        let upperH: CGFloat? = {
            if case .horizontalHingeTopBottom(let h, _, _) = splitMode { return h }
            return nil
        }()
        let rightW: CGFloat? = {
            switch splitMode {
            case .verticalHingeSideBySide(_, _, let w): return w
            case .desktopAsymmetric(_, let inspectorW): return inspectorW
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let lowerH: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let h) = splitMode { return h }
            return nil
        }()

        return stackLayout {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    sourceContextBannerIfNeeded
                    sectionTabBar
                    activeLeftSectionView
                }
                .padding(duoContext.contentHorizontalInset)
            }
            .frame(width: leftW, height: upperH)
            .frame(
                maxWidth: leftW == nil ? .infinity : nil,
                maxHeight: upperH == nil ? .infinity : nil
            )
            .kownEraseToAnyView()

            switch splitMode {
            case .verticalHingeSideBySide(_, let gutterWidth, _):
                DuoHingeGutterDivider(width: gutterWidth, axis: .verticalCrease)
            case .horizontalHingeTopBottom(_, let gutterHeight, _):
                DuoHingeGutterDivider(width: gutterHeight, axis: .horizontalCrease)
            case .desktopAsymmetric:
                Divider()
            case .singleColumn:
                EmptyView()
            }

            ScrollView {
                rightInspectorPane
                    .padding(duoContext.contentHorizontalInset)
            }
            .kownSocialScrollKeyboardDismiss()
            .frame(width: rightW, height: lowerH)
            .frame(
                maxWidth: rightW == nil ? .infinity : nil,
                maxHeight: lowerH == nil ? .infinity : nil
            )
            .kownEraseToAnyView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kownEraseToAnyView()
    }

    /// 中央 24pt 折痕安全槽：严格纯视觉占位，禁止放置任何交互控件。
    private func centralCreaseGutter(width: CGFloat) -> AnyView {
        ZStack {
            Color.clear
            Rectangle()
                .fill(KownTheme.hairline)
                .frame(width: 1)
                .padding(.vertical, 12)
        }
        .frame(width: max(1, width))
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .kownEraseToAnyView()
    }

    // MARK: - 活跃会话来源横幅 & 分区切换条

    private var sourceContextBannerIfNeeded: AnyView {
        let cleanTitle = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanTitle.isEmpty || !cleanSource.isEmpty else {
            return EmptyView().kownEraseToAnyView()
        }
        return HStack(spacing: 10) {
            Image(systemName: "link.circle.fill")
                .foregroundStyle(hubAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(cleanTitle.isEmpty ? "已读取当前活跃会话结论" : "来源会话：\(cleanTitle)")
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Text("可一键生成 7 天跨平台排期或直达专项工坊")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            Button("生成7天波次") {
                activeSection = .planner
                generateCampaignPreviewAction()
            }
            .font(.caption2.weight(.semibold))
            .buttonStyle(.bordered)
            .tint(hubAccent)
        }
        .padding(10)
        .background(hubAccent.opacity(0.08), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private var sectionTabBar: AnyView {
        let btnHeight = max(36, iPhoneDuoChromeMetrics.headerButtonSide)
        return HStack(spacing: 8) {
            ForEach(SocialMediaHubSection.allCases) { section in
                let isSelected = activeSection == section
                Button {
                    activeSection = section
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: section.symbol)
                            .font(.caption.weight(.semibold))
                        Text(section.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, minHeight: btnHeight)
                    .foregroundStyle(isSelected ? Color.white : Color.primary)
                    .background(
                        isSelected ? hubAccent : Color.platformControlBackground.opacity(0.65),
                        in: RoundedRectangle(cornerRadius: KownTheme.Radius.sm, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换到\(section.title)分区")
            }
        }
        .kownEraseToAnyView()
    }

    private var activeLeftSectionView: AnyView {
        switch activeSection {
        case .kanban:
            return kanbanAndDraftListSection
        case .planner:
            return campaignPlannerSection
        case .workshops:
            return workshopsLauncherSection
        }
    }

    // MARK: - 分区 1：四态看板与草稿流

    private var kanbanAndDraftListSection: AnyView {
        let counts = store.statusCounts(filter: filter)
        let drafts = store.filteredDrafts(using: filter)
        return VStack(alignment: .leading, spacing: 12) {
            statusKanbanBar(counts: counts)
            searchAndFilterStrip
            if drafts.isEmpty {
                emptyDraftsCard
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(drafts) { draft in
                        draftRowCard(draft)
                    }
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func statusKanbanBar(counts: [SocialDraftStatus: Int]) -> AnyView {
        let columns = [GridItem(.adaptive(minimum: 74), spacing: 8)]
        return LazyVGrid(columns: columns, spacing: 8) {
            ForEach(SocialDraftStatus.allCases) { status in
                let selected = filter.status == status
                let count = counts[status] ?? 0
                Button {
                    filter.status = selected ? nil : status
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 4) {
                            Image(systemName: status.symbol)
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(selected ? .white : status.hubTint)
                            Text(status.displayName)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                        }
                        Text("\(count)")
                            .font(.title3.weight(.bold))
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .foregroundStyle(selected ? Color.white : Color.primary)
                    .background(
                        selected ? status.hubTint : Color.platformControlBackground.opacity(0.60),
                        in: RoundedRectangle(cornerRadius: KownTheme.Radius.sm, style: .continuous)
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("筛选\(status.displayName)草稿，当前共 \(count) 条")
            }
        }
        .kownEraseToAnyView()
    }

    private var searchAndFilterStrip: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索标题、钩子、正文或 #标签...", text: $filter.searchQuery)
                    .textFieldStyle(.plain)
                    .accessibilityLabel("搜索社媒排期草稿")
                if filter.isActive {
                    Button("重置") { filter = .all }
                        .font(.caption2.weight(.semibold))
                        .buttonStyle(.plain)
                        .accessibilityLabel("重置草稿筛选条件")
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    platformChip(title: "全平台", platform: nil)
                    ForEach(SocialPlatform.allCases) { platform in
                        platformChip(title: platform.shortName, platform: platform)
                    }
                }
            }

            if !store.allTags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(Array(store.allTags.prefix(10)), id: \.self) { tag in
                            tagFilterChip(tag)
                        }
                    }
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func platformChip(title: String, platform: SocialPlatform?) -> AnyView {
        let isSelected = filter.platform == platform
        let tint = platform?.hubTint ?? hubAccent
        return Button {
            filter.platform = platform
        } label: {
            Text(title)
                .font(.caption2.weight(.semibold))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .background(isSelected ? tint : Color.platformControlBackground.opacity(0.60), in: Capsule())
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private func tagFilterChip(_ tag: String) -> AnyView {
        let isSelected = filter.tag?.lowercased() == tag.lowercased()
        return Button {
            filter.tag = isSelected ? nil : tag
        } label: {
            Text("#\(tag)")
                .font(.caption2)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .foregroundStyle(isSelected ? Color.white : Color.secondary)
                .background(isSelected ? hubAccent : Color.platformControlBackground.opacity(0.45), in: Capsule())
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var emptyDraftsCard: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            Text("暂无匹配的社媒草稿")
                .font(.subheadline.weight(.semibold))
            Text("可点击顶部「新建」创建单篇草稿，或切换到「7天排期」基于当前会话一键生成 7 天跨平台宣发波次。")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button("立即规划 7 天波次") {
                    activeSection = .planner
                    generateCampaignPreviewAction()
                }
                .buttonStyle(.borderedProminent)
                .tint(hubAccent)

                Button("新建空白草稿", action: createNewDraftAction)
                    .buttonStyle(.bordered)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private func draftRowCard(_ draft: SocialPublishDraft) -> AnyView {
        let isSelected = selectedDraft?.id == draft.id
        let audit = SocialPrePublishAuditEngine.audit(draft: draft)
        return Button {
            selectedDraftID = draft.id
            if !SocialMediaHubLayoutPolicy.usesDualPane(for: duoContext, availableWidth: containerWidth) {
                showingCompactEditorSheet = true
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                draftCardTopRow(draft: draft, audit: audit)
                Text(draft.title)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if !draft.effectiveOpeningLine.isEmpty {
                    Text(draft.effectiveOpeningLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
                draftCardFooterRow(draft: draft, audit: audit)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
            .background(
                isSelected ? draft.platform.hubTint.opacity(0.11) : Color.platformControlBackground.opacity(0.55),
                in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                    .strokeBorder(isSelected ? draft.platform.hubTint.opacity(0.55) : KownTheme.quietStroke, lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private func draftCardTopRow(draft: SocialPublishDraft, audit: SocialPrePublishAuditReport) -> AnyView {
        HStack(spacing: 6) {
            Label(draft.platform.shortName, systemImage: draft.platform.symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(draft.platform.hubTint)
            Text("·")
                .foregroundStyle(.secondary)
            Text(draft.status.displayName)
                .font(.caption2.weight(.medium))
                .foregroundStyle(draft.status.hubTint)
            Spacer(minLength: 4)
            Text("\(audit.viralPotentialScore)分 \(audit.grade.rawValue)")
                .font(.caption2.weight(.bold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .foregroundStyle(audit.grade.hubTint)
                .background(audit.grade.hubTint.opacity(0.12), in: Capsule())
        }
        .kownEraseToAnyView()
    }

    private func draftCardFooterRow(draft: SocialPublishDraft, audit: SocialPrePublishAuditReport) -> AnyView {
        HStack(spacing: 8) {
            if let scheduledAt = draft.scheduledAt {
                Label(Self.shortDateFormatter.string(from: scheduledAt), systemImage: "clock")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            } else {
                Text("未排期")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            if draft.reminderScheduled {
                Image(systemName: "bell.badge.fill")
                    .font(.caption2)
                    .foregroundStyle(Color(red: 0.12, green: 0.68, blue: 0.46))
            }
            if !audit.canPublishDirectly {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.caption2)
                    .foregroundStyle(Color(red: 0.88, green: 0.26, blue: 0.26))
            }
            Spacer(minLength: 4)
            if let role = draft.campaignWaveRole {
                Text(role)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .kownEraseToAnyView()
    }

    private func compactQuickAuditSummaryCard(for draft: SocialPublishDraft) -> AnyView {
        let audit = SocialPrePublishAuditEngine.audit(draft: draft)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("当前选中草稿发前速览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button("打开编辑与自检") {
                    showingCompactEditorSheet = true
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(hubAccent)
            }
            Text(audit.headlineSummary)
                .font(.caption)
                .foregroundStyle(.primary)
        }
        .padding(12)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - 分区 2：7 天跨平台宣发排期规划器

    private var campaignPlannerSection: AnyView {
        VStack(alignment: .leading, spacing: 12) {
            plannerConfigurationCard
            if let plan = previewPlan {
                plannerPreviewCard(plan)
            }
        }
        .kownEraseToAnyView()
    }

    private var plannerConfigurationCard: AnyView {
        VStack(alignment: .leading, spacing: 10) {
            Text("7 天跨平台宣发战役规划器")
                .font(.subheadline.weight(.bold))
            TextField("输入核心主题或直接复用当前会话结论...", text: $plannerTopic)
                .textFieldStyle(.roundedBorder)

            Picker("宣发节奏", selection: $plannerStrategy) {
                ForEach(SocialCampaignStrategy.allCases) { strategy in
                    Text(strategy.displayName).tag(strategy)
                }
            }
            .pickerStyle(.segmented)

            Text(plannerStrategy.summary)
                .font(.caption)
                .foregroundStyle(.secondary)

            DatePicker("首发起始日", selection: $plannerStartDate, displayedComponents: [.date])
                .font(.caption)

            HStack(spacing: 8) {
                Button("生成错峰排期波次", action: generateCampaignPreviewAction)
                    .buttonStyle(.borderedProminent)
                    .tint(hubAccent)

                if let plan = previewPlan {
                    Button("一键入库（\(plan.waves.count) 篇）") {
                        materializePreviewPlanAction(plan)
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
        .padding(12)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private func plannerPreviewCard(_ plan: SocialCampaignPlan) -> AnyView {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("规划预览：\(plan.topic)")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(plan.waves.count) 个波次")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            ForEach(plan.waves) { wave in
                wavePreviewRow(wave)
            }
        }
        .padding(12)
        .background(Color.platformControlBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private func wavePreviewRow(_ wave: SocialCampaignWaveItem) -> AnyView {
        HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 2) {
                Text(wave.dayLabel)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(wave.platform.hubTint)
                Image(systemName: wave.platform.symbol)
                    .font(.caption)
                    .foregroundStyle(wave.platform.hubTint)
            }
            .frame(width: 44)

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(wave.platform.shortName)
                        .font(.caption.weight(.bold))
                    Text(wave.waveRole)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text(Self.shortDateFormatter.string(from: wave.scheduledAt))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Text(wave.hookLine)
                    .font(.caption)
                    .lineLimit(2)
                Text(wave.suggestedAction)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(8)
        .background(Color.platformWindowBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - 分区 3：第 1～9 路专项工坊插槽入口

    private var workshopsLauncherSection: AnyView {
        let columns = [GridItem(.adaptive(minimum: duoContext.isOuterCompact ? 148 : 170), spacing: 10)]
        return VStack(alignment: .leading, spacing: 10) {
            Text("社媒专项工坊矩阵（1~9 路直达插槽）")
                .font(.subheadline.weight(.bold))
            Text("点击任意工坊自动透传当前活跃会话上下文与选中草稿；未挂接自定义工坊时自动创建对应平台草稿。")
                .font(.caption)
                .foregroundStyle(.secondary)

            LazyVGrid(columns: columns, spacing: 10) {
                ForEach(SocialWorkshopSlot.allCases) { slot in
                    workshopTile(slot)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func workshopTile(_ slot: SocialWorkshopSlot) -> AnyView {
        let wired = workshopHandlers.canLaunch(slot)
        return Button {
            launchWorkshopAction(slot)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Image(systemName: slot.symbol)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(slot.tint)
                    Spacer()
                    Text(wired ? "直达" : "新建草稿")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
                Text(slot.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(slot.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, minHeight: 82, alignment: .topLeading)
            .padding(10)
            .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                    .strokeBorder(slot.tint.opacity(0.22), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    // MARK: - 右栏（双栏） / Sheet（外屏）：草稿编辑 + 发前合规与爆款自检面板

    private var compactEditorSheetContent: AnyView {
        NavigationStack {
            ScrollView {
                rightInspectorPane
                    .padding(14)
            }
            .kownSocialScrollKeyboardDismiss()
            .kownSocialReclaimOuterStatusColumn()
            .kownSocialFullBleedWindowBackground()
            .navigationTitle("草稿编辑与发前自检")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { showingCompactEditorSheet = false }
                        .keyboardShortcut(.cancelAction)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var rightInspectorPane: AnyView {
        guard let draft = selectedDraft else {
            return VStack(spacing: 10) {
                Image(systemName: "square.and.pencil")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("在左侧选择或新建一篇社媒草稿")
                    .font(.subheadline.weight(.semibold))
                Text("右侧将实时展示多平台编辑区、黄金时段排期、EventKit 提醒与发前合规爆款自检报告。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, minHeight: 280)
            .padding(20)
            .kownEraseToAnyView()
        }

        let audit = SocialPrePublishAuditEngine.audit(draft: draft)
        return VStack(alignment: .leading, spacing: 14) {
            draftEditorCard(for: draft, audit: audit)
            prePublishAuditCard(for: draft, audit: audit)
        }
        .kownEraseToAnyView()
    }

    private func draftEditorCard(for draft: SocialPublishDraft, audit: SocialPrePublishAuditReport) -> AnyView {
        VStack(alignment: .leading, spacing: 10) {
            editorHeaderControls(for: draft)
            editorTextInputs(for: draft)
            editorScheduleAndActions(for: draft, audit: audit)
        }
        .padding(12)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private func editorHeaderControls(for draft: SocialPublishDraft) -> AnyView {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Picker("平台", selection: binding(for: draft.id, keyPath: \.platform)) {
                    ForEach(SocialPlatform.allCases) { p in
                        Text(p.displayName).tag(p)
                    }
                }
                .labelsHidden()

                Picker("状态", selection: statusBinding(for: draft.id)) {
                    ForEach(SocialDraftStatus.allCases) { s in
                        Text(s.displayName).tag(s)
                    }
                }
                .labelsHidden()

                Spacer(minLength: 4)

                Button(role: .destructive) {
                    deleteDraftAction(draft.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(.bordered)
            }

            if let source = draft.source {
                Label("溯源会话：\(source.conversationTitle)", systemImage: "arrow.triangle.branch")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .kownEraseToAnyView()
    }

    private func editorTextInputs(for draft: SocialPublishDraft) -> AnyView {
        VStack(alignment: .leading, spacing: 8) {
            TextField("草稿标题", text: binding(for: draft.id, keyPath: \.title))
                .textFieldStyle(.roundedBorder)

            TextField("首行钩子（建议 12~36 字，含痛点/数字/反差）", text: binding(for: draft.id, keyPath: \.hookLine))
                .textFieldStyle(.roundedBorder)

            TextEditor(text: binding(for: draft.id, keyPath: \.body))
                .font(.body)
                .frame(minHeight: 140)
                .padding(6)
                .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .kownSocialTextEditorKeyboardAccessory()

            TextField("话题标签（空格或逗号分隔）", text: tagsBinding(for: draft.id))
                .textFieldStyle(.roundedBorder)
        }
        .kownEraseToAnyView()
    }

    private func editorScheduleAndActions(
        for draft: SocialPublishDraft,
        audit: SocialPrePublishAuditReport
    ) -> AnyView {
        let minTouch = iPhoneDuoChromeMetrics.findControlButtonSide
        let datePicker = DatePicker(
            "计划发布",
            selection: scheduleBinding(for: draft.id, fallback: audit.goldenWindow.nextRecommendedSlot),
            displayedComponents: [.date, .hourAndMinute]
        )
        .font(.caption)
        .kownEraseToAnyView()

        let alignBtn = Button("对齐黄金窗") {
            store.scheduleDraft(id: draft.id, at: audit.goldenWindow.nextRecommendedSlot)
            feedbackBanner = "已对齐至 \(draft.platform.shortName) 下一个高活跃黄金窗"
        }
        .font(.caption2.weight(.semibold))
        .buttonStyle(.bordered)
        .frame(minHeight: minTouch)
        .kownEraseToAnyView()

        let copyBtn = Button {
            Platform.copyText(draft.combinedPublishText)
            feedbackBanner = "已复制完整发布文案到剪贴板（共 \(draft.characterCount) 字）"
        } label: {
            Label("复制发布正文", systemImage: "doc.on.doc")
                .font(.caption.weight(.semibold))
                .frame(minHeight: minTouch)
        }
        .buttonStyle(.borderedProminent)
        .tint(draft.platform.hubTint)
        .kownEraseToAnyView()

        let reminderBtn = Button {
            syncReminderAction(for: draft)
        } label: {
            Label(draft.reminderScheduled ? "已设系统提醒" : "写入提醒事项", systemImage: "bell.badge")
                .font(.caption.weight(.semibold))
                .frame(minHeight: minTouch)
        }
        .buttonStyle(.bordered)
        .disabled(isSyncingReminders)
        .kownEraseToAnyView()

        let advanceBtn: AnyView = {
            guard let next = draft.status.nextStatus else { return EmptyView().kownEraseToAnyView() }
            return Button {
                _ = store.advanceDraftStatus(id: draft.id)
            } label: {
                Text("推进至\(next.displayName)")
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: minTouch)
            }
            .buttonStyle(.bordered)
            .kownEraseToAnyView()
        }()

        return VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    datePicker
                    alignBtn
                }
                VStack(alignment: .leading, spacing: 6) {
                    datePicker
                    alignBtn
                }
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    copyBtn
                    reminderBtn
                    advanceBtn
                }
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        copyBtn
                        reminderBtn
                    }
                    advanceBtn
                }
            }
        }
        .kownEraseToAnyView()
    }

    // MARK: - 发前合规与爆款潜力自检面板

    private func prePublishAuditCard(
        for draft: SocialPublishDraft,
        audit: SocialPrePublishAuditReport
    ) -> AnyView {
        VStack(alignment: .leading, spacing: 10) {
            auditScoreHeader(audit)
            auditFourDimensionBars(audit)
            auditQuickFixBar(for: draft, audit: audit)
            auditChecklistRows(audit)
            if !audit.sensitiveWordHits.isEmpty {
                sensitiveWordHitsBox(audit.sensitiveWordHits)
            }
        }
        .padding(12)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private func auditScoreHeader(_ audit: SocialPrePublishAuditReport) -> AnyView {
        HStack(spacing: 12) {
            VStack(spacing: 2) {
                Text("\(audit.viralPotentialScore)")
                    .font(.title2.weight(.heavy))
                    .foregroundStyle(audit.grade.hubTint)
                Text("\(audit.grade.rawValue) 级")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(audit.grade.hubTint)
            }
            .frame(width: 58, height: 54)
            .background(audit.grade.hubTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                Text("发前合规与爆款潜力自检")
                    .font(.subheadline.weight(.bold))
                Text(audit.headlineSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .kownEraseToAnyView()
    }

    private func auditFourDimensionBars(_ audit: SocialPrePublishAuditReport) -> AnyView {
        let items: [(String, Int)] = [
            ("隐私安检", audit.privacySafetyScore),
            ("极限词合规", audit.complianceScore),
            ("首行钩子", audit.hookStrengthScore),
            ("结构与时段", audit.structureAndTimingScore)
        ]
        return HStack(spacing: 8) {
            ForEach(items, id: \.0) { label, score in
                VStack(alignment: .leading, spacing: 4) {
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    ProgressView(value: Double(score), total: 25)
                        .tint(score >= 18 ? Color(red: 0.10, green: 0.68, blue: 0.46) : Color(red: 0.90, green: 0.56, blue: 0.16))
                    Text("\(score)/25")
                        .font(.caption2.weight(.semibold))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .kownEraseToAnyView()
    }

    private func auditQuickFixBar(for draft: SocialPublishDraft, audit: SocialPrePublishAuditReport) -> AnyView {
        let needsPrivacyFix = audit.privacyReport.hasSensitiveContent
        let needsWordFix = !audit.sensitiveWordHits.isEmpty
        guard needsPrivacyFix || needsWordFix else {
            return EmptyView().kownEraseToAnyView()
        }
        return HStack(spacing: 8) {
            if needsPrivacyFix {
                Button("一键脱敏隐私/密钥") {
                    let result = SocialPrePublishAuditEngine.sanitizeDraft(draft)
                    _ = store.upsertDraft(result.draft)
                    feedbackBanner = result.report.summaryText
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.88, green: 0.26, blue: 0.26))
            }

            if needsWordFix {
                Button("一键温和替换极限词") {
                    let result = SocialPrePublishAuditEngine.applyMildReplacements(to: draft)
                    _ = store.upsertDraft(result.draft)
                    feedbackBanner = "已将 \(result.replacedCount) 处极限/限流词替换为温和合规表达"
                }
                .font(.caption.weight(.semibold))
                .buttonStyle(.borderedProminent)
                .tint(Color(red: 0.90, green: 0.52, blue: 0.16))
            }
        }
        .kownEraseToAnyView()
    }

    private func auditChecklistRows(_ audit: SocialPrePublishAuditReport) -> AnyView {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(audit.checklist) { item in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: iconName(for: item.status))
                        .font(.caption)
                        .foregroundStyle(iconColor(for: item.status))
                    VStack(alignment: .leading, spacing: 1) {
                        Text(item.title)
                            .font(.caption.weight(.semibold))
                        Text(item.detail)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func sensitiveWordHitsBox(_ hits: [SocialComplianceWordHit]) -> AnyView {
        VStack(alignment: .leading, spacing: 6) {
            Text("敏感词替换建议")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color(red: 0.88, green: 0.32, blue: 0.22))
            ForEach(hits) { hit in
                HStack(alignment: .top, spacing: 6) {
                    Text("「\(hit.term)」×\(hit.occurrences)")
                        .font(.caption2.weight(.bold))
                    Text("→ 建议：\(hit.suggestedReplacements.joined(separator: " / "))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(red: 0.92, green: 0.34, blue: 0.24).opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - Bindings 与交互动作

    private func bootstrapInitialState() {
        if plannerTopic.isEmpty {
            let trimmed = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            plannerTopic = trimmed.isEmpty ? "多模型实测与效率方法论" : trimmed
        }
        if selectedDraftID == nil {
            selectedDraftID = store.drafts.first?.id
        }
    }

    private func createNewDraftAction() {
        let provenance: SocialDraftSourceProvenance? = sourceTitle.isEmpty && sourceText.isEmpty
            ? nil
            : SocialDraftSourceProvenance(
                conversationID: sourceConversationID,
                conversationTitle: sourceTitle.isEmpty ? "当前会话" : sourceTitle,
                excerpt: String(sourceText.prefix(120))
            )
        let platform = filter.platform ?? .xiaohongshu
        let draft = store.createDraft(
            title: sourceTitle.isEmpty ? "\(platform.shortName)新草稿" : "\(sourceTitle) · \(platform.shortName)",
            platform: platform,
            status: .idea,
            hookLine: "",
            body: sourceText.isEmpty ? "" : String(sourceText.prefix(800)),
            tags: ["AI工作流"],
            scheduledAt: SocialPrePublishAuditEngine.recommendedNextSlot(for: platform),
            source: provenance
        )
        selectedDraftID = draft.id
        activeSection = .kanban
        if !SocialMediaHubLayoutPolicy.usesDualPane(for: duoContext, availableWidth: containerWidth) {
            showingCompactEditorSheet = true
        }
    }

    private func deleteDraftAction(_ id: UUID) {
        store.deleteDraft(id: id)
        if selectedDraftID == id {
            selectedDraftID = store.drafts.first?.id
        }
        showingCompactEditorSheet = false
    }

    private func generateCampaignPreviewAction() {
        previewPlan = SocialCampaignPlannerService.generatePlan(
            topic: plannerTopic,
            sourceText: sourceText,
            sourceTitle: sourceTitle.isEmpty ? nil : sourceTitle,
            sourceConversationID: sourceConversationID,
            startDate: plannerStartDate,
            strategy: plannerStrategy
        )
    }

    private func materializePreviewPlanAction(_ plan: SocialCampaignPlan) {
        let created = SocialCampaignPlannerService.materializePlan(plan, into: store)
        selectedDraftID = created.first?.id
        activeSection = .kanban
        feedbackBanner = "已将「\(plan.topic)」的 \(created.count) 条错峰波次排入待发布看板"
    }

    private func launchWorkshopAction(_ slot: SocialWorkshopSlot) {
        let payload = SocialWorkshopLaunchPayload(
            slot: slot,
            sourceTitle: sourceTitle,
            sourceText: sourceText,
            sourceConversationID: sourceConversationID,
            draft: selectedDraft
        )
        if workshopHandlers.launch(payload) {
            return
        }
        let created = store.createDraft(
            title: "\(slot.title) · \(sourceTitle.isEmpty ? "新企划" : sourceTitle)",
            platform: slot.mappedPlatform,
            status: .inProgress,
            body: String(sourceText.prefix(600)),
            tags: [slot.shortTitle]
        )
        selectedDraftID = created.id
        activeSection = .kanban
        feedbackBanner = "已为「\(slot.title)」新建配套草稿"
    }

    private func syncReminderAction(for draft: SocialPublishDraft) {
        isSyncingReminders = true
        Task {
            let result = await SocialCampaignPlannerService.syncReminders(for: [draft], in: store)
            await MainActor.run {
                isSyncingReminders = false
                feedbackBanner = result.summaryText
            }
        }
    }

    private func exportArchiveToClipboard(format: SocialArchiveFormat) {
        let targetDrafts = store.filteredDrafts(using: filter)
        let draftsToExport = targetDrafts.isEmpty ? store.drafts : targetDrafts
        guard !draftsToExport.isEmpty else {
            feedbackBanner = "暂无可导出的社媒草稿"
            return
        }
        let packTitle = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Kown 社媒宣发归档包"
            : "\(sourceTitle) · 宣发归档包"
        do {
            let result: SocialCampaignArchiveExportResult
            switch format {
            case .markdown:
                result = SocialCampaignArchiveExporter.exportMarkdown(drafts: draftsToExport, title: packTitle)
            case .json:
                result = try SocialCampaignArchiveExporter.exportJSON(drafts: draftsToExport, title: packTitle)
            }
            Platform.copyText(result.content)
            feedbackBanner = "已复制 \(result.draftCount) 篇草稿的 \(format.displayName)（\(result.sanitizationReport.summaryText)）"
        } catch {
            feedbackBanner = "归档导出失败：\(error.localizedDescription)"
        }
    }

    private func exportArchiveBundleToDisk() {
        let targetDrafts = store.filteredDrafts(using: filter)
        let draftsToExport = targetDrafts.isEmpty ? store.drafts : targetDrafts
        guard !draftsToExport.isEmpty else {
            feedbackBanner = "暂无可导出的社媒草稿"
            return
        }
        let dir = Platform.userDocumentsDir.appendingPathComponent("KownSocialArchives", isDirectory: true)
        let packTitle = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "Kown 社媒宣发归档包"
            : "\(sourceTitle) · 宣发归档包"
        do {
            let written = try SocialCampaignArchiveExporter.writeBundle(
                drafts: draftsToExport,
                to: dir,
                title: packTitle
            )
            #if os(iOS)
            DuoAnchoredSharePresenter.present(
                items: [written.markdownURL, written.jsonURL],
                from: shareAnchor,
                hingeRectInWindow: duoViewport.hingeRectInViewport
            )
            feedbackBanner = "已导出并调起系统分享：\(written.markdownURL.lastPathComponent) 与 \(written.jsonURL.lastPathComponent)"
            #else
            Platform.revealInExplorer(written.markdownURL)
            feedbackBanner = "已保存归档包至 \(written.markdownURL.lastPathComponent) 与 \(written.jsonURL.lastPathComponent)"
            #endif
        } catch {
            feedbackBanner = "写入归档文件失败：\(error.localizedDescription)"
        }
    }

    private func binding<Value>(
        for draftID: UUID,
        keyPath: WritableKeyPath<SocialPublishDraft, Value>
    ) -> Binding<Value> where Value: Equatable {
        Binding(
            get: {
                store.draft(id: draftID)?[keyPath: keyPath] ?? SocialPublishDraft(title: "", platform: .xiaohongshu)[keyPath: keyPath]
            },
            set: { newValue in
                store.updateDraft(id: draftID) { draft in
                    draft[keyPath: keyPath] = newValue
                }
            }
        )
    }

    private func statusBinding(for draftID: UUID) -> Binding<SocialDraftStatus> {
        Binding(
            get: { store.draft(id: draftID)?.status ?? .idea },
            set: { newStatus in _ = store.moveDraft(id: draftID, to: newStatus) }
        )
    }

    private func tagsBinding(for draftID: UUID) -> Binding<String> {
        Binding(
            get: { (store.draft(id: draftID)?.tags ?? []).joined(separator: " ") },
            set: { raw in
                let separators = CharacterSet(charactersIn: ",， \t\n")
                let parsed = raw.components(separatedBy: separators).filter { !$0.isEmpty }
                store.updateDraft(id: draftID) { draft in
                    draft.tags = parsed
                }
            }
        )
    }

    private func scheduleBinding(for draftID: UUID, fallback: Date) -> Binding<Date> {
        Binding(
            get: { store.draft(id: draftID)?.scheduledAt ?? fallback },
            set: { newDate in store.scheduleDraft(id: draftID, at: newDate) }
        )
    }

    private func iconName(for status: SocialAuditCheckStatus) -> String {
        switch status {
        case .pass:    return "checkmark.circle.fill"
        case .warning: return "exclamationmark.triangle.fill"
        case .fail:    return "xmark.octagon.fill"
        }
    }

    private func iconColor(for status: SocialAuditCheckStatus) -> Color {
        switch status {
        case .pass:    return Color(red: 0.10, green: 0.68, blue: 0.46)
        case .warning: return Color(red: 0.90, green: 0.56, blue: 0.16)
        case .fail:    return Color(red: 0.88, green: 0.26, blue: 0.26)
        }
    }

    private static let shortDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "MM/dd HH:mm"
        return df
    }()
}
