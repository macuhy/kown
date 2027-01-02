import SwiftUI

// MARK: - Duo 屏幕形态布局策略（纯函数，便于单测）

/// 热点雷达视图针对 iPhone Duo 5.4" 外屏 / 7.6" 内屏 / 桌面宽屏的纯布局策略。
enum SocialHotTopicRadarLayout {
    /// 是否启用「左列表 + 右详情对照」双栏布局：
    /// - 5.4" 外屏（`.outerCompact`）：单列沉浸流 + 详情页内切换；
    /// - 7.6" 内屏（`.innerUnfolded`）与桌面宽屏（`.desktopWide`）：双栏实时对照。
    static func usesDualPaneComparison(for context: iPhoneDuoLayoutContext) -> Bool {
        context.posture != .outerCompact
    }

    /// 双栏中央安全间距：7.6" 内屏强制采用 `iPhoneDuoSpec.innerHingeSafeGutter`（24pt）避开中央折痕。
    static func paneSpacing(for context: iPhoneDuoLayoutContext) -> CGFloat {
        switch context.posture {
        case .outerCompact:  return 0
        case .innerUnfolded: return iPhoneDuoSpec.innerHingeSafeGutter
        case .desktopWide:   return 18
        }
    }

    /// 双栏模式下左侧热点列表占总可用宽度的比例：
    /// 7.6" 内屏采用对称 0.50 分配，保证 24pt 中央折痕安全槽精准落于物理铰链之上。
    static func leftPaneWidthRatio(for context: iPhoneDuoLayoutContext) -> CGFloat {
        switch context.posture {
        case .outerCompact:  return 1.0
        case .innerUnfolded: return 0.50
        case .desktopWide:   return 0.40
        }
    }

    /// 折痕轴向感知分屏：951×669 严格 50/50 避让 24pt 竖折痕，669×951 上下 24pt 横折痕分屏。
    static func resolveSplitMode(
        context: iPhoneDuoLayoutContext,
        viewport: DuoViewportMetrics,
        containerFrameInGlobal: CGRect
    ) -> SocialWorkshopSplitMode {
        let desktopRight = max(360, (containerFrameInGlobal.width * 0.58).rounded())
        return SocialStudioSheetChromeSpec.resolveSplitMode(
            context: context,
            viewport: viewport,
            containerFrameInGlobal: containerFrameInGlobal,
            desktopInspectorWidth: desktopRight
        )
    }
}

// MARK: - 颜色语义映射

extension SocialCreatorTrack {
    var themeColor: Color {
        let rgb = accentRGB
        return Color(red: rgb.red, green: rgb.green, blue: rgb.blue)
    }
}

extension SocialAngleArchetype {
    var themeColor: Color {
        switch self {
        case .contrarianBreakthrough: return Color(red: 0.88, green: 0.34, blue: 0.24)
        case .hardcoreBenchmark:      return Color(red: 0.14, green: 0.52, blue: 0.92)
        case .pitfallChecklist:       return Color(red: 0.12, green: 0.64, blue: 0.48)
        case .sharpPrediction:        return Color(red: 0.56, green: 0.36, blue: 0.88)
        }
    }
}

extension ViralPotentialTier {
    var themeColor: Color {
        switch self {
        case .sPlus: return Color(red: 0.90, green: 0.26, blue: 0.26)
        case .s:     return Color(red: 0.92, green: 0.52, blue: 0.14)
        case .a:     return Color(red: 0.14, green: 0.56, blue: 0.90)
        case .b:     return Color(red: 0.44, green: 0.50, blue: 0.58)
        }
    }
}

// MARK: - 热点雷达交互看板与选题收藏夹主视图

/// 社媒热点选题雷达与四维爆款切入风暴交互看板。
/// - 适配 iPhone Duo 5.4" 外屏（单列流 + 详情切换）与 7.6" 内屏（双栏折痕安全对照）；
/// - 严守 iOS 1MB 主线程栈安全红线：单个连续修饰符链不超过 5 层，每个区块以 `AnyView` 截断泛型嵌套。
struct SocialHotTopicRadarView: View {
    enum BoardTab: String, CaseIterable, Identifiable {
        case radar
        case bookmarks

        var id: String { rawValue }

        var title: String {
            switch self {
            case .radar:     return "热点雷达"
            case .bookmarks: return "选题收藏夹"
            }
        }
    }

    let service: SocialHotTopicRadarService
    let bookmarkStore: SocialTopicBookmarkStore
    let providers: [ProviderConfig]
    let webSearchConfig: WebSearchConfig
    /// 一键将选定选题与四维大纲送入主对话多模型议会深聊的回调。
    let onLaunchInCouncil: ((String) -> Void)?
    let onClose: (() -> Void)?

    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var duoViewport
    @Environment(\.socialWorkshopChromeHost) private var chromeHost
    @Environment(\.dismiss) private var dismiss

    @State private var activeTab: BoardTab = .radar
    @State private var selectedTrack: SocialCreatorTrack = .aiFrontier
    @State private var customKeyword: String = ""
    @State private var oneLineIdea: String = ""

    @State private var snapshot: SocialTopicRadarSnapshot?
    @State private var radarTopics: [SocialTopicBrief] = []
    @State private var bookmarkedTopics: [SocialTopicBrief] = []
    @State private var selectedTopicID: UUID?
    @State private var selectedArchetype: SocialAngleArchetype = .contrarianBreakthrough

    @State private var isScanning: Bool = false
    @State private var isStorming: Bool = false
    @State private var showingCompactDetail: Bool = false
    @State private var toastMessage: String?
    @State private var containerWidth: CGFloat = 0
    @State private var bodyFrameInGlobal: CGRect = .zero
    @State private var shareAnchor = DuoShareAnchorBox()

    @MainActor
    init(
        service: SocialHotTopicRadarService = .shared,
        bookmarkStore: SocialTopicBookmarkStore = .shared,
        providers: [ProviderConfig] = [],
        webSearchConfig: WebSearchConfig = .defaultConfig,
        initialTopics: [SocialTopicBrief] = [],
        onLaunchInCouncil: ((String) -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.service = service
        self.bookmarkStore = bookmarkStore
        self.providers = providers
        self.webSearchConfig = webSearchConfig
        self.onLaunchInCouncil = onLaunchInCouncil
        self.onClose = onClose
        _radarTopics = State(initialValue: initialTopics)
        _bookmarkedTopics = State(initialValue: bookmarkStore.items)
        _selectedTopicID = State(initialValue: initialTopics.first?.id ?? bookmarkStore.items.first?.id)
    }

    @MainActor
    init(
        viewModel: AppViewModel,
        service: SocialHotTopicRadarService = .shared,
        bookmarkStore: SocialTopicBookmarkStore = .shared,
        onLaunchInCouncil: ((String) -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.init(
            service: service,
            bookmarkStore: bookmarkStore,
            providers: viewModel.providers,
            webSearchConfig: viewModel.webSearchConfig,
            onLaunchInCouncil: onLaunchInCouncil,
            onClose: onClose
        )
    }

    private var activeTint: Color {
        selectedTrack.themeColor
    }

    private var displayedTopics: [SocialTopicBrief] {
        activeTab == .radar ? radarTopics : bookmarkedTopics
    }

    private var selectedTopic: SocialTopicBrief? {
        if let id = selectedTopicID {
            if let hit = displayedTopics.first(where: { $0.id == id }) {
                return hit
            }
            if let hit = radarTopics.first(where: { $0.id == id }) {
                return hit
            }
            if let hit = bookmarkedTopics.first(where: { $0.id == id }) {
                return hit
            }
        }
        return displayedTopics.first
    }

    private var resolvedSplitMode: SocialWorkshopSplitMode {
        let frame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: bodyFrameInGlobal,
            fallbackContext: duoContext
        )
        return SocialHotTopicRadarLayout.resolveSplitMode(
            context: duoContext,
            viewport: duoViewport,
            containerFrameInGlobal: frame
        )
    }

    private var usesDualPane: Bool {
        !resolvedSplitMode.isSingleColumn
    }

    private var isCompactHeader: Bool {
        SocialStudioSheetChromeSpec.usesCompactHeader(
            posture: duoContext.posture,
            containerWidth: containerWidth
        )
    }

    // MARK: - 主体视图树（AnyView 浅栈隔离）

    var body: some View {
        let root = VStack(spacing: 0) {
            topHeaderBar
            Rectangle()
                .fill(KownTheme.hairline)
                .frame(height: 1)
            mainWorkspaceBody
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    if frame.width > 120, abs(containerWidth - frame.width) > 2 {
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
        .background(backdropLayer)
        .kownEraseToAnyView()

        let sized: AnyView = {
            #if os(macOS)
            return root
                .frame(
                    minWidth: SocialStudioSheetChromeSpec.macWorkshopMinSize.width,
                    idealWidth: SocialStudioSheetChromeSpec.macWorkshopIdealSize.width,
                    minHeight: SocialStudioSheetChromeSpec.macWorkshopMinSize.height,
                    idealHeight: SocialStudioSheetChromeSpec.macWorkshopIdealSize.height
                )
                .kownEraseToAnyView()
            #else
            return root
            #endif
        }()

        return sized
            .overlay(alignment: .bottom) { toastBannerOverlay }
            .task {
                if radarTopics.isEmpty {
                    await triggerScan()
                }
            }
            .kownEraseToAnyView()
    }

    // MARK: - 顶栏

    private var topHeaderBar: AnyView {
        let embeddedHost = chromeHost.isEmbedded
        let leftGroup = HStack(spacing: 10) {
            headerIconBadge
            VStack(alignment: .leading, spacing: 2) {
                Text("社媒热点雷达")
                    .font(embeddedHost ? .subheadline.weight(.black) : .headline.weight(.black))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                if !embeddedHost {
                    Text(duoContext.isOuterCompact ? "5.4\" 紧凑单列 · 四维风暴" : "多引擎聚合 · 四维切入 · 议会深聊")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .kownEraseToAnyView()

        let content: AnyView = {
            if isCompactHeader {
                return VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        leftGroup
                        Spacer(minLength: 6)
                        rescanHeaderButton
                        if !embeddedHost {
                            closeButton
                        }
                    }
                    tabTogglePill
                }
                .kownEraseToAnyView()
            }
            return HStack(spacing: 10) {
                leftGroup
                Spacer(minLength: 8)
                HStack(spacing: 8) {
                    tabTogglePill
                    rescanHeaderButton
                    if !embeddedHost {
                        closeButton
                    }
                }
            }
            .kownEraseToAnyView()
        }()

        return content
            .padding(.horizontal, duoContext.contentHorizontalInset)
            .padding(.vertical, embeddedHost ? 6 : 10)
            .background(.ultraThinMaterial)
            .kownEraseToAnyView()
    }

    private var headerIconBadge: AnyView {
        Image(systemName: "dot.radiowaves.left.and.right")
            .font(.system(size: 16, weight: .bold))
            .foregroundStyle(activeTint)
            .frame(width: 34, height: 34)
            .background(activeTint.opacity(0.14), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .kownEraseToAnyView()
    }

    private var tabTogglePill: AnyView {
        let inner = HStack(spacing: 4) {
            tabButton(.radar, badgeCount: radarTopics.count)
            tabButton(.bookmarks, badgeCount: bookmarkedTopics.count)
        }
        .padding(3)
        .background(Color.platformControlBackground.opacity(0.68), in: Capsule(style: .continuous))
        .kownEraseToAnyView()
        return inner
    }

    private func tabButton(_ tab: BoardTab, badgeCount: Int) -> AnyView {
        let isSelected = activeTab == tab
        let labelText = badgeCount > 0 ? "\(tab.title) \(badgeCount)" : tab.title
        return Button {
            activeTab = tab
            showingCompactDetail = false
            if let first = (tab == .radar ? radarTopics.first : bookmarkedTopics.first) {
                selectedTopicID = first.id
            }
        } label: {
            Text(labelText)
                .font(.caption2.weight(.bold))
                .foregroundStyle(isSelected ? Color.white : Color.primary)
                .padding(.horizontal, 10)
                .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                .background(
                    isSelected ? activeTint : Color.clear,
                    in: Capsule(style: .continuous)
                )
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var rescanHeaderButton: AnyView {
        let side = iPhoneDuoChromeMetrics.headerButtonSide
        return Button {
            Task { await triggerScan() }
        } label: {
            Group {
                if isScanning {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(activeTint)
                }
            }
            .frame(width: side, height: side)
            .background(activeTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isScanning)
        .accessibilityLabel("刷新热点雷达")
        .kownEraseToAnyView()
    }

    private var closeButton: AnyView {
        let side = iPhoneDuoChromeMetrics.headerButtonSide
        return Button {
            if let onClose {
                onClose()
            } else {
                dismiss()
            }
        } label: {
            Image(systemName: "xmark")
                .font(.caption.weight(.black))
                .foregroundStyle(.secondary)
                .frame(width: side, height: side)
                .background(Color.platformControlBackground.opacity(0.65), in: Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("关闭社媒热点雷达")
        .kownEraseToAnyView()
    }

    // MARK: - 主工作区（外屏单列 vs 内屏折痕轴向双栏对照）

    private var mainWorkspaceBody: AnyView {
        let mode = resolvedSplitMode
        if mode.isSingleColumn {
            return compactSingleColumnBody
        }
        return multiPaneComparisonBody(splitMode: mode)
    }

    /// 7.6" 内屏（951×669 竖折痕左右 / 669×951 横折痕上下）与桌面宽屏：严格避让 24pt 物理折痕。
    private func multiPaneComparisonBody(splitMode: SocialWorkshopSplitMode) -> AnyView {
        let inset = duoContext.contentHorizontalInset
        let isHorizontalCrease = splitMode.isHorizontalHingeSplit
        let stackLayout = isHorizontalCrease
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))

        let leftW: CGFloat? = {
            if case .verticalHingeSideBySide(let w, _, _) = splitMode { return w }
            return nil
        }()
        let rightW: CGFloat? = {
            switch splitMode {
            case .verticalHingeSideBySide(_, _, let w): return w
            case .desktopAsymmetric(_, let inspectorW): return inspectorW
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let upperH: CGFloat? = {
            if case .horizontalHingeTopBottom(let h, _, _) = splitMode { return h }
            return nil
        }()
        let lowerH: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let h) = splitMode { return h }
            return nil
        }()

        return stackLayout {
            leftRadarColumn
                .padding(.horizontal, inset)
                .padding(.vertical, 10)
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

            rightDetailColumn
                .padding(.horizontal, inset)
                .padding(.vertical, 10)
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

    /// 5.4" 外屏紧凑单列态：列表与详情页内丝滑切换，并回收右侧 84pt 状态列空间。
    private var compactSingleColumnBody: AnyView {
        if showingCompactDetail, let topic = selectedTopic {
            return VStack(spacing: 0) {
                compactDetailBackBar(topic: topic)
                detailScrollContent(for: topic)
            }
            .padding(.horizontal, duoContext.contentHorizontalInset)
            .padding(.vertical, 8)
            .kownSocialReclaimOuterStatusColumn()
        }
        return leftRadarColumn
            .padding(.horizontal, duoContext.contentHorizontalInset)
            .padding(.vertical, 10)
            .kownSocialReclaimOuterStatusColumn()
    }

    private func compactDetailBackBar(topic: SocialTopicBrief) -> AnyView {
        let backBtn = Button {
            showingCompactDetail = false
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "chevron.left")
                    .font(.caption.weight(.bold))
                Text("返回列表")
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(activeTint)
            .frame(minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()

        return HStack(spacing: 8) {
            backBtn
            Spacer(minLength: 4)
            bookmarkIconButton(for: topic)
        }
        .padding(.bottom, 6)
        .kownEraseToAnyView()
    }

    // MARK: - 左栏：赛道切换、一句话灵感风暴与选题列表

    private var leftRadarColumn: AnyView {
        VStack(alignment: .leading, spacing: 10) {
            if activeTab == .radar {
                trackSelectorStrip
                if selectedTrack == .customKeyword {
                    customKeywordSearchRow
                }
                ideaStormInputCard
                radarStatusStrip
            } else {
                bookmarksHeaderBanner
            }
            topicListScrollArea
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .kownEraseToAnyView()
    }

    private var trackSelectorStrip: AnyView {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                ForEach(SocialCreatorTrack.allCases) { track in
                    trackChipButton(track)
                }
            }
            .padding(.vertical, 2)
        }
        .kownEraseToAnyView()
    }

    private func trackChipButton(_ track: SocialCreatorTrack) -> AnyView {
        let selected = selectedTrack == track
        let tint = track.themeColor
        return Button {
            selectedTrack = track
            if track != .customKeyword {
                Task { await triggerScan() }
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: track.symbol)
                    .font(.system(size: 11, weight: .bold))
                Text(track.shortName)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 11)
            .frame(minHeight: 34)
            .background(
                selected ? tint : Color.platformControlBackground.opacity(0.62),
                in: Capsule(style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var customKeywordSearchRow: AnyView {
        let field = TextField("输入垂类关键词（如：人形机器人、独立开发）", text: $customKeyword)
            .textFieldStyle(.plain)
            .font(.caption)
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .kownEraseToAnyView()

        let goButton = Button {
            Task { await triggerScan() }
        } label: {
            Text("扫描")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: 36)
                .background(activeTint, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isScanning)
        .kownEraseToAnyView()

        return HStack(spacing: 8) {
            field
            goButton
        }
        .padding(5)
        .background(Color.platformControlBackground.opacity(0.64), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .kownEraseToAnyView()
    }

    private var ideaStormInputCard: AnyView {
        let inputField = TextField("输入一句话想法，立即四维爆款风暴…", text: $oneLineIdea)
            .textFieldStyle(.plain)
            .font(.caption)
            .padding(.horizontal, 8)
            .frame(minHeight: 36)
            .kownEraseToAnyView()

        let stormButton = Button {
            Task { await triggerOneLineIdeaStorm() }
        } label: {
            HStack(spacing: 4) {
                if isStorming {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "wand.and.stars")
                        .font(.system(size: 11, weight: .bold))
                }
                Text("四维风暴")
                    .font(.caption2.weight(.black))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .frame(minHeight: 36)
            .background(Color(red: 0.56, green: 0.34, blue: 0.90), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(isStorming || oneLineIdea.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .kownEraseToAnyView()

        return HStack(spacing: 8) {
            inputField
            stormButton
        }
        .padding(6)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(red: 0.56, green: 0.34, blue: 0.90).opacity(0.24), lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    private var radarStatusStrip: AnyView {
        let message = snapshot?.statusMessage ?? "准备扫描「\(selectedTrack.displayName)」赛道高争议热点"
        let origin = snapshot?.origin ?? .offlineFissionEngine
        return HStack(spacing: 6) {
            Image(systemName: origin.symbol)
                .font(.caption2.weight(.bold))
                .foregroundStyle(activeTint)
            Text(message)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(activeTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .kownEraseToAnyView()
    }

    private var bookmarksHeaderBanner: AnyView {
        let exportAllBtn = Button {
            exportAllBookmarksBrief()
        } label: {
            Label("导出简报", systemImage: "square.and.arrow.up")
                .font(.caption2.weight(.bold))
                .foregroundStyle(activeTint)
                .padding(EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 9))
                .background(activeTint.opacity(0.12), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(bookmarkedTopics.isEmpty)
        .kownEraseToAnyView()

        return HStack(spacing: 8) {
            Image(systemName: "bookmark.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(Color(red: 0.90, green: 0.56, blue: 0.14))
            Text("选题灵感库（\(bookmarkedTopics.count) 条已落盘）")
                .font(.caption.weight(.bold))
            Spacer(minLength: 4)
            exportAllBtn
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .kownEraseToAnyView()
    }

    private var topicListScrollArea: AnyView {
        if displayedTopics.isEmpty {
            return emptyTopicListPlaceholder
        }
        return ScrollView {
            LazyVStack(spacing: 10) {
                ForEach(displayedTopics) { topic in
                    topicListRowCard(topic)
                }
            }
            .padding(.bottom, 16)
        }
        .scrollIndicators(.hidden)
        .kownEraseToAnyView()
    }

    private var emptyTopicListPlaceholder: AnyView {
        VStack(spacing: 8) {
            Image(systemName: activeTab == .bookmarks ? "bookmark.slash" : "dot.radiowaves.left.and.right")
                .font(.title2.weight(.bold))
                .foregroundStyle(.secondary)
            Text(activeTab == .bookmarks ? "还没有收藏的选题" : "点击刷新开始雷达扫描")
                .font(.subheadline.weight(.bold))
            Text(activeTab == .bookmarks ? "在热点雷达中点击书签图标，即可把高潜选题存入灵感收藏夹。" : "支持多引擎实时热议抓取与无网灵感裂变兜底。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(24)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .kownEraseToAnyView()
    }

    private func topicListRowCard(_ topic: SocialTopicBrief) -> AnyView {
        let isSelected = selectedTopic?.id == topic.id
        let tierColor = topic.potential.tier.themeColor

        let topMetaRow = HStack(spacing: 6) {
            Text("\(topic.potential.tier.shortBadge) · \(topic.potential.overallScore)")
                .font(.caption2.weight(.black))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(EdgeInsets(top: 3, leading: 7, bottom: 3, trailing: 7))
                .background(tierColor, in: Capsule(style: .continuous))

            Text("争议 \(topic.controversyIndex)")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color(red: 0.88, green: 0.34, blue: 0.24))

            Spacer(minLength: 4)
            bookmarkIconButton(for: topic)
        }
        .kownEraseToAnyView()

        let cardBody = VStack(alignment: .leading, spacing: 6) {
            topMetaRow
            Text(topic.title)
                .font(.subheadline.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(2)
            Text(topic.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
            topicRowFooter(topic)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .kownEraseToAnyView()

        return Button {
            selectedTopicID = topic.id
            if let firstArchetype = topic.angles.first?.archetype {
                selectedArchetype = firstArchetype
            }
            if !usesDualPane {
                showingCompactDetail = true
            }
        } label: {
            cardBody
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(isSelected ? activeTint : KownTheme.hairline, lineWidth: isSelected ? 1.8 : 1)
                }
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private func topicRowFooter(_ topic: SocialTopicBrief) -> AnyView {
        HStack(spacing: 6) {
            Label(topic.origin.badgeLabel, systemImage: topic.origin.symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("CTR \(topic.bestCTRScore)")
                .font(.caption2.weight(.black))
                .monospacedDigit()
                .foregroundStyle(activeTint)
        }
        .kownEraseToAnyView()
    }

    private func bookmarkIconButton(for topic: SocialTopicBrief) -> AnyView {
        let saved = isTopicBookmarked(topic)
        return Button {
            toggleBookmark(topic)
        } label: {
            Image(systemName: saved ? "bookmark.fill" : "bookmark")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(saved ? Color(red: 0.92, green: 0.56, blue: 0.14) : Color.secondary)
                .frame(width: 30, height: 30)
                .background(Color.platformControlBackground.opacity(0.5), in: Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(saved ? "取消收藏选题" : "收藏选题")
        .kownEraseToAnyView()
    }

    // MARK: - 右栏：选题详情、情绪极性、四维切入风暴与 A/B 标题竞技台

    private var rightDetailColumn: AnyView {
        guard let topic = selectedTopic else {
            return VStack(spacing: 10) {
                Image(systemName: "sparkles.rectangle.stack")
                    .font(.largeTitle)
                    .foregroundStyle(.secondary)
                Text("选择左侧任意热点选题")
                    .font(.headline.weight(.bold))
                Text("右侧将实时展开争议评分、情绪分布、四维切入提纲与爆款标题 A/B 竞技对比。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(24)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .kownEraseToAnyView()
        }
        return detailScrollContent(for: topic)
    }

    private func detailScrollContent(for topic: SocialTopicBrief) -> AnyView {
        let activeAngle = topic.angles.first(where: { $0.archetype == selectedArchetype }) ?? topic.topAngle

        return ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                detailOverviewCard(topic)
                detailSentimentCard(topic)
                fourDimensionAngleSection(topic: topic, activeAngle: activeAngle)
                if !topic.sources.isEmpty {
                    detailSourcesCard(topic.sources)
                }
                councilLaunchActionBar(topic: topic, activeAngle: activeAngle)
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .kownEraseToAnyView()
    }

    private func detailOverviewCard(_ topic: SocialTopicBrief) -> AnyView {
        let headerRow = HStack(spacing: 8) {
            Text(topic.potential.tier.label)
                .font(.caption2.weight(.black))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(topic.potential.tier.themeColor, in: Capsule(style: .continuous))

            Text(topic.track.displayName)
                .font(.caption2.weight(.bold))
                .foregroundStyle(topic.track.themeColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(topic.track.themeColor.opacity(0.12), in: Capsule(style: .continuous))

            Spacer(minLength: 4)
            bookmarkIconButton(for: topic)
        }
        .kownEraseToAnyView()

        let metricsRow = HStack(spacing: 8) {
            metricTile(label: "综合潜力", value: "\(topic.potential.overallScore)", tint: topic.potential.tier.themeColor)
            metricTile(label: "争议指数", value: "\(topic.controversyIndex)", tint: Color(red: 0.88, green: 0.34, blue: 0.24))
            metricTile(label: "情绪张力", value: "\(topic.potential.emotionalTensionScore)", tint: Color(red: 0.56, green: 0.36, blue: 0.88))
            metricTile(label: "实操收藏", value: "\(topic.potential.actionabilityScore)", tint: Color(red: 0.12, green: 0.64, blue: 0.48))
        }
        .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 10) {
            headerRow
            Text(topic.title)
                .font(.title3.weight(.black))
                .fixedSize(horizontal: false, vertical: true)
            Text(topic.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            metricsRow
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(activeTint.opacity(0.18), lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    private func metricTile(label: String, value: String, tint: Color) -> AnyView {
        VStack(spacing: 3) {
            Text(value)
                .font(.headline.weight(.black))
                .monospacedDigit()
                .foregroundStyle(tint)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 8)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .kownEraseToAnyView()
    }

    private func detailSentimentCard(_ topic: SocialTopicBrief) -> AnyView {
        let s = topic.sentiment
        let bar = GeometryReader { geo in
            let w = max(1, geo.size.width)
            HStack(spacing: 2) {
                Rectangle()
                    .fill(Color(red: 0.14, green: 0.68, blue: 0.46))
                    .frame(width: w * CGFloat(s.positivePercent) / 100.0)
                Rectangle()
                    .fill(Color.secondary.opacity(0.45))
                    .frame(width: w * CGFloat(s.neutralPercent) / 100.0)
                Rectangle()
                    .fill(Color(red: 0.90, green: 0.32, blue: 0.26))
                    .frame(maxWidth: .infinity)
            }
            .clipShape(Capsule(style: .continuous))
        }
        .frame(height: 9)
        .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("情绪极性分布", systemImage: s.dominantTone.symbol)
                    .font(.caption.weight(.bold))
                Spacer(minLength: 4)
                Text("\(s.dominantTone.displayName) · 极化 \(s.polarizationScore)")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            bar
            Text(s.summaryLine)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - 四维爆款切入风暴与 A/B 标题竞技台

    private func fourDimensionAngleSection(
        topic: SocialTopicBrief,
        activeAngle: SocialTopicAngle?
    ) -> AnyView {
        let picker = ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(SocialAngleArchetype.allCases) { archetype in
                    archetypeTabChip(archetype)
                }
            }
        }
        .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "bolt.circle.fill")
                    .foregroundStyle(activeTint)
                Text("四维爆款切入风暴")
                    .font(.headline.weight(.black))
                Spacer(minLength: 4)
                Text("4 派差异化提纲")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            picker
            if let angle = activeAngle {
                angleDetailPanel(angle)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .kownEraseToAnyView()
    }

    private func archetypeTabChip(_ archetype: SocialAngleArchetype) -> AnyView {
        let isSelected = selectedArchetype == archetype
        let tint = archetype.themeColor
        return Button {
            selectedArchetype = archetype
        } label: {
            HStack(spacing: 5) {
                Image(systemName: archetype.symbol)
                    .font(.system(size: 11, weight: .bold))
                Text(archetype.shortLabel)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? Color.white : tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 34)
            .background(
                isSelected ? tint : tint.opacity(0.11),
                in: Capsule(style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private func angleDetailPanel(_ angle: SocialTopicAngle) -> AnyView {
        let tint = angle.archetype.themeColor
        let thesisBlock = VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                Text(angle.archetype.displayName)
                    .font(.subheadline.weight(.black))
                    .foregroundStyle(tint)
                Spacer(minLength: 4)
                Text("预计互动 \(angle.estimatedEngagementScore)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Text(angle.thesis)
                .font(.caption.weight(.medium))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .kownEraseToAnyView()

        let outlineList = VStack(alignment: .leading, spacing: 6) {
            Text("差异化创作提纲")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            ForEach(Array(angle.outlinePoints.enumerated()), id: \.offset) { idx, point in
                HStack(alignment: .top, spacing: 7) {
                    Text("\(idx + 1)")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(tint, in: Circle())
                    Text(point)
                        .font(.caption)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .kownEraseToAnyView()

        let abArena = titleABBattleSection(pair: angle.titlePair, tint: tint)

        return VStack(alignment: .leading, spacing: 10) {
            thesisBlock
            outlineList
            abArena
            platformPillsRow(angle.targetPlatforms)
        }
        .kownEraseToAnyView()
    }

    private func titleABBattleSection(pair: ViralTitleABPair, tint: Color) -> AnyView {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("爆款标题 A/B 竞技场", systemImage: "trophy.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(red: 0.90, green: 0.56, blue: 0.14))
                Spacer(minLength: 4)
                Text("\(pair.winnerVariant) 版胜出 · 领先 +\(pair.scoreDelta) 分")
                    .font(.caption2.weight(.black))
                    .monospacedDigit()
                    .foregroundStyle(tint)
            }
            titleCandidateRow(pair.variantA, accent: tint)
            titleCandidateRow(pair.variantB, accent: tint)
        }
        .kownEraseToAnyView()
    }

    private func titleCandidateRow(_ candidate: ViralTitleCandidate, accent: Color) -> AnyView {
        let winner = candidate.isRecommendedWinner
        let topLine = HStack(spacing: 6) {
            Text("方案 \(candidate.variantLabel)")
                .font(.caption2.weight(.black))
                .foregroundStyle(winner ? Color.white : Color.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(winner ? accent : Color.platformControlBackground, in: Capsule(style: .continuous))
            if winner {
                Text("CTR 胜出")
                    .font(.caption2.weight(.black))
                    .foregroundStyle(Color(red: 0.90, green: 0.52, blue: 0.12))
            }
            Spacer(minLength: 4)
            Text("CTR \(candidate.ctrScore)")
                .font(.caption.weight(.black))
                .monospacedDigit()
                .foregroundStyle(winner ? accent : Color.secondary)
        }
        .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 5) {
            topLine
            Text(candidate.headline)
                .font(.caption.weight(.bold))
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 5) {
                ForEach(candidate.hookTags, id: \.self) { tag in
                    Text(tag)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.platformControlBackground.opacity(0.72), in: Capsule(style: .continuous))
                }
                Spacer(minLength: 0)
            }
            if !candidate.rationale.isEmpty {
                Text(candidate.rationale)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
        }
        .padding(10)
        .background(
            winner ? accent.opacity(0.08) : Color.platformControlBackground.opacity(0.45),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(winner ? accent.opacity(0.42) : KownTheme.hairline, lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    private func platformPillsRow(_ platforms: [String]) -> AnyView {
        HStack(spacing: 6) {
            Text("适配分发：")
                .font(.caption2)
                .foregroundStyle(.secondary)
            ForEach(platforms, id: \.self) { platform in
                Text(platform)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.platformControlBackground.opacity(0.65), in: Capsule(style: .continuous))
            }
            Spacer(minLength: 0)
        }
        .kownEraseToAnyView()
    }

    private func detailSourcesCard(_ sources: [SocialTopicSourceRef]) -> AnyView {
        VStack(alignment: .leading, spacing: 6) {
            Text("实时聚合参考来源（\(sources.count)）")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            ForEach(sources.prefix(4)) { src in
                HStack(spacing: 6) {
                    Text(src.engineName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(activeTint)
                    Text(src.title)
                        .font(.caption2)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - 底部操作区：一键送入多模型议会深聊

    private func councilLaunchActionBar(
        topic: SocialTopicBrief,
        activeAngle: SocialTopicAngle?
    ) -> AnyView {
        let prompt = topic.buildCouncilLaunchPrompt(selectedAngle: activeAngle)
        let launchBtn = Button {
            if let onLaunchInCouncil {
                onLaunchInCouncil(prompt)
                showToast("已将选题与四维大纲送入多模型议会")
            } else {
                Platform.copyText(prompt)
                showToast("已复制议会深聊指令，可直接粘贴发送")
            }
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "person.3.sequence.fill")
                    .font(.caption.weight(.bold))
                Text("一键送入多模型议会深聊")
                    .font(.caption.weight(.black))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
            .background(
                LinearGradient(
                    colors: [ConversationMode.council.kownTint, activeTint],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()

        let exportBriefBtn = Button {
            exportSingleTopicBrief(topic, activeAngle: activeAngle)
        } label: {
            Label("导出简报", systemImage: "doc.text")
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
                .background(Color.platformControlBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .kownDuoShareAnchor(shareAnchor)

        let enqueueBtn = Button {
            enqueueTopicToPublishHub(topic, activeAngle: activeAngle)
        } label: {
            Label("入排期库", systemImage: "calendar.badge.plus")
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 12)
                .frame(minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
                .background(Color.platformControlBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("将当前热点选题与爆款切角送入社媒排期总控台")

        return HStack(spacing: 8) {
            exportBriefBtn
            enqueueBtn
            launchBtn
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - 背景与 Toast

    private var backdropLayer: AnyView {
        ZStack {
            Color.platformWindowBackground
            RadialGradient(
                colors: [activeTint.opacity(0.12), Color.clear],
                center: .topLeading,
                startRadius: 20,
                endRadius: 460
            )
        }
        .ignoresSafeArea()
        .kownEraseToAnyView()
    }

    private var toastBannerOverlay: AnyView {
        guard let toastMessage else {
            return EmptyView().kownEraseToAnyView()
        }
        let pill = Text(toastMessage)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(EdgeInsets(top: 8, leading: 14, bottom: 8, trailing: 14))
            .background(Color.black.opacity(0.78), in: Capsule(style: .continuous))
            .kownEraseToAnyView()
        return pill
            .padding(.bottom, 16)
            .kownEraseToAnyView()
    }

    // MARK: - 交互逻辑

    @MainActor
    private func triggerScan() async {
        guard !isScanning else { return }
        isScanning = true
        defer { isScanning = false }

        let keys = WebSearchKey.loadAllKeys()
        let keySnapshot = Dictionary(uniqueKeysWithValues: providers.compactMap { cfg -> (UUID, String)? in
            guard cfg.kind.needsAPIKey, let key = try? KeychainStore.load(id: cfg.id), !key.isEmpty else {
                return nil
            }
            return (cfg.id, key)
        })

        let result = await service.scanHotTopics(
            track: selectedTrack,
            customKeyword: selectedTrack == .customKeyword ? customKeyword : nil,
            webSearchConfig: webSearchConfig,
            searchAPIKeys: keys,
            providers: providers,
            providerAPIKeyLoader: { id in keySnapshot[id] },
            limit: 6
        )
        snapshot = result
        radarTopics = result.topics.map { topic in
            var copy = topic
            copy.isBookmarked = isTopicBookmarked(copy)
            return copy
        }
        if activeTab == .radar {
            selectedTopicID = radarTopics.first?.id
        }
    }

    @MainActor
    private func triggerOneLineIdeaStorm() async {
        let idea = oneLineIdea.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !idea.isEmpty, !isStorming else { return }
        isStorming = true
        defer { isStorming = false }

        let keySnapshot = Dictionary(uniqueKeysWithValues: providers.compactMap { cfg -> (UUID, String)? in
            guard cfg.kind.needsAPIKey, let key = try? KeychainStore.load(id: cfg.id), !key.isEmpty else {
                return nil
            }
            return (cfg.id, key)
        })

        let brief = await service.brainstormFromOneLineIdea(
            idea,
            track: selectedTrack,
            providers: providers,
            providerAPIKeyLoader: { id in keySnapshot[id] }
        )
        radarTopics.insert(brief, at: 0)
        activeTab = .radar
        selectedTopicID = brief.id
        selectedArchetype = brief.topAngle?.archetype ?? .contrarianBreakthrough
        oneLineIdea = ""
        if !usesDualPane {
            showingCompactDetail = true
        }
        showToast("已完成四维爆款切入风暴与 A/B 标题评分")
    }

    private func isTopicBookmarked(_ topic: SocialTopicBrief) -> Bool {
        bookmarkStore.contains(topic)
    }

    private func toggleBookmark(_ topic: SocialTopicBrief) {
        let saved = bookmarkStore.toggle(topic)
        bookmarkedTopics = bookmarkStore.items
        radarTopics = radarTopics.map { item in
            var copy = item
            copy.isBookmarked = bookmarkStore.contains(copy)
            return copy
        }
        showToast(saved ? "已收藏到本地选题灵感库（JSON）" : "已从选题灵感库移除")
    }

    private func enqueueTopicToPublishHub(_ topic: SocialTopicBrief, activeAngle: SocialTopicAngle?) {
        let angle = activeAngle ?? topic.topAngle
        let winningTitle = angle?.titlePair.winner.headline ?? topic.title
        let outlineBody = angle.map { a in
            let bullets = a.outlinePoints.enumerated().map { "\($0.offset + 1). \($0.element)" }.joined(separator: "\n")
            return "\(a.thesis)\n\n\(bullets)"
        } ?? topic.summary
        let targetPlatform: SocialPlatform = {
            let joined = (angle?.targetPlatforms ?? []).joined(separator: " ").lowercased()
            if joined.contains("x") || joined.contains("twitter") { return .xThread }
            if joined.contains("公众号") { return .wechatArticle }
            if joined.contains("抖音") || joined.contains("视频") || joined.contains("b 站") { return .shortVideo }
            return .xiaohongshu
        }()
        let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
            title: winningTitle,
            platform: targetPlatform,
            hookLine: winningTitle,
            body: outlineBody,
            tags: [topic.track.displayName, angle?.archetype.displayName ?? "热点选题"],
            notes: "来源：全网热点雷达（爆款潜力 \(topic.potential.overallScore) · 争议 \(topic.controversyIndex)）",
            sourceTitle: topic.title,
            sourceExcerpt: topic.summary
        )
        showToast(receipt.feedbackMessage)
    }

    private func exportSingleTopicBrief(_ topic: SocialTopicBrief, activeAngle: SocialTopicAngle?) {
        let markdown = SocialTopicBriefExporter.renderMarkdownBrief(for: topic, selectedAngle: activeAngle)
        Platform.copyText(markdown)
        if let fileURL = try? SocialTopicBriefExporter.exportMarkdownFile(for: topic, selectedAngle: activeAngle) {
            #if os(iOS)
            DuoAnchoredSharePresenter.present(
                items: [fileURL],
                from: shareAnchor,
                hingeRectInWindow: duoViewport.hingeRectInViewport
            )
            showToast("已复制简报并调起系统分享：\(fileURL.lastPathComponent)")
            #else
            showToast("已复制简报并导出 \(fileURL.lastPathComponent)")
            #endif
        } else {
            showToast("已复制 Markdown 选题简报到剪贴板")
        }
    }

    private func exportAllBookmarksBrief() {
        guard !bookmarkedTopics.isEmpty else { return }
        let markdown = SocialTopicBriefExporter.renderMarkdownCollection(bookmarkedTopics)
        Platform.copyText(markdown)
        if let fileURL = try? SocialTopicBriefExporter.exportMarkdownCollectionFile(bookmarkedTopics) {
            #if os(iOS)
            DuoAnchoredSharePresenter.present(
                items: [fileURL],
                from: shareAnchor,
                hingeRectInWindow: duoViewport.hingeRectInViewport
            )
            showToast("已导出并调起分享：\(fileURL.lastPathComponent)")
            #else
            showToast("已导出 \(bookmarkedTopics.count) 条选题至 \(fileURL.lastPathComponent)")
            #endif
        } else {
            showToast("已复制 \(bookmarkedTopics.count) 条选题汇总简报")
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}
