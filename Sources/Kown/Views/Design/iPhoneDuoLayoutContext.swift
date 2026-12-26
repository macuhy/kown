import SwiftUI

/// iPhone Duo 硬件规格常量，统一服务于布局判定、折痕避让与内置形态预览。
enum iPhoneDuoSpec {
    /// 外屏（折叠态）：5.4 英寸 Super Retina XDR OLED，1398 × 2034 px @ 460 ppi（@3x ≈ 466 × 678 pt）。
    static let outerDiagonalInches: Double = 5.4
    static let outerPixelSize = CGSize(width: 1398, height: 2034)
    static let outerPPI: Int = 460
    static let outerLogicalSize = CGSize(width: 466, height: 678)

    /// 内屏（展开态）：7.6 英寸可折叠 Super Retina XDR OLED，1878 × 2670 px @ 430 ppi（约 669 × 951 pt / 横屏 951 × 669 pt）。
    static let innerDiagonalInches: Double = 7.6
    static let innerPixelSize = CGSize(width: 1878, height: 2670)
    static let innerPPI: Int = 430
    static let innerLogicalPortraitSize = CGSize(width: 669, height: 951)
    static let innerLogicalLandscapeSize = CGSize(width: 951, height: 669)

    /// 展开态中央铰链折痕区安全间距（左栏与右栏卡片之间留出 24pt，避免文字/卡片跨越中央折痕）。
    static let innerHingeSafeGutter: CGFloat = 24
    /// 展开态允许双栏（2-up）并排对比的最小聊天列宽度。
    static let innerDualPaneMinimumWidth: CGFloat = 460
    /// 展开态允许「折痕双栏 Studio」（左对话 + 右实时画布/PDF）的最小窗口宽度。
    static let innerWorkbenchMinimumWidth: CGFloat = AdaptiveLayoutPolicy.duoSplitWorkbenchMinimumWidth
    /// 桌面宽屏态阈值（与 `AdaptiveLayoutPolicy.artifactInspectorMinimumWidth` 对齐）。
    static let desktopWideMinimumWidth: CGFloat = 1100
    /// RootView / DuoPreviewStage 视口容器的命名坐标空间，统一替代子视图盲读 `UIWindow.bounds`。
    static let viewportCoordinateSpaceName = "kown.duoViewport"
}

/// 由 DuoPreviewStage / RootView 注入的视口实时度量，供 MainContentView 在命名坐标空间 `kown.duoViewport` 内做几何换算。
struct DuoViewportMetrics: Equatable, Sendable {
    /// 完整视口尺寸（`.auto` 含安全区；模拟预览态为模拟设备框实际尺寸）。
    let size: CGSize
    let safeAreaTop: CGFloat
    let safeAreaLeading: CGFloat
    let safeAreaBottom: CGFloat
    let safeAreaTrailing: CGFloat
    /// 命名坐标空间 `kown.duoViewport` 原点相对窗口 `.global` 的垂直偏移（用于键盘坐标换算）。
    let globalOriginY: CGFloat

    static let zero = DuoViewportMetrics(
        size: .zero,
        safeAreaTop: 0,
        safeAreaLeading: 0,
        safeAreaBottom: 0,
        safeAreaTrailing: 0,
        globalOriginY: 0
    )

    /// 视口左上角（含顶部安全区之前的满屏顶边）相对窗口 `.global` 的垂直偏移。
    var fullViewportGlobalOriginY: CGFloat {
        globalOriginY - safeAreaTop
    }

    /// 把 `kown.duoViewport` 坐标空间内的矩形换算到以完整视口左上角为原点的坐标系。
    func fullViewportRect(from localFrame: CGRect) -> CGRect {
        localFrame.offsetBy(dx: safeAreaLeading, dy: safeAreaTop)
    }

    /// 把窗口 `.global` 坐标系里的键盘顶边换算到完整视口坐标系。
    func keyboardMinYInFullViewport(windowKeyboardMinY: CGFloat) -> CGFloat {
        windowKeyboardMinY - fullViewportGlobalOriginY
    }
}

/// iPhone Duo 与跨平台当前所处的屏幕形态。
enum DuoDisplayPosture: String, CaseIterable, Identifiable, Sendable {
    /// 5.4" 外屏紧凑单列态（单手拇指热区、顶部快速切换模型胶囊）。
    case outerCompact
    /// 7.6" 内屏展开双栏态（避开中央折痕安全间距，适合 2-up 或 2×2 并发对比）。
    case innerUnfolded
    /// 桌面端 / 大屏 iPad 宽屏画布态。
    case desktopWide

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .outerCompact: return "外屏 5.4\""
        case .innerUnfolded: return "内屏 7.6\""
        case .desktopWide: return "宽屏画布"
        }
    }

    var shortLabel: String {
        switch self {
        case .outerCompact: return "外屏单列"
        case .innerUnfolded: return "内屏双栏"
        case .desktopWide: return "桌面宽屏"
        }
    }

    var symbol: String {
        switch self {
        case .outerCompact: return "iphone"
        case .innerUnfolded: return "rectangle.split.2x1"
        case .desktopWide: return "macwindow"
        }
    }

    var specBadge: String {
        switch self {
        case .outerCompact: return "5.4\" · 1398×2034 · 460ppi"
        case .innerUnfolded: return "7.6\" · 1878×2670 · 430ppi"
        case .desktopWide: return "Desktop Wide"
        }
    }

    /// 是否发生了「5.4" 外屏 → 7.6" 内屏展开」跃迁（用于触发外屏速查一键升舱横幅）。
    static func isFoldEscalationTransition(from previous: DuoDisplayPosture, to next: DuoDisplayPosture) -> Bool {
        previous == .outerCompact && next == .innerUnfolded
    }
}

/// 内置设备形态预览切换模式：支持自动响应真实窗口尺寸，或手动模拟 iPhone Duo 外屏 / 内屏形态。
enum DuoPreviewMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case outer54
    case inner76

    static let storageKey = "kown.duo.previewMode.v1"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动响应"
        case .outer54: return "外屏 5.4\""
        case .inner76: return "内屏 7.6\""
        }
    }

    var detailSubtitle: String {
        switch self {
        case .auto: return "跟随当前窗口/屏幕尺寸"
        case .outer54: return "466×678 pt · 1398×2034 @ 460ppi · 紧凑单列"
        case .inner76: return "951×669 pt · 1878×2670 @ 430ppi · 双栏折痕避让"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "arrow.up.left.and.arrow.down.right"
        case .outer54: return "iphone"
        case .inner76: return "rectangle.split.2x1.fill"
        }
    }

    /// 预览模式目标逻辑视口尺寸（auto 返回 nil 表示铺满真实容器）。
    var simulatedViewportSize: CGSize? {
        switch self {
        case .auto: return nil
        case .outer54: return iPhoneDuoSpec.outerLogicalSize
        case .inner76: return iPhoneDuoSpec.innerLogicalLandscapeSize
        }
    }
}

/// iPhone Duo 屏幕形态与折痕安全感知上下文，通过 SwiftUI Environment 全树共享。
struct iPhoneDuoLayoutContext: Equatable, Sendable {
    let posture: DuoDisplayPosture
    let previewMode: DuoPreviewMode
    let containerSize: CGSize
    let isSimulatedPreview: Bool

    static let defaultDesktop = iPhoneDuoLayoutContext(
        posture: .desktopWide,
        previewMode: .auto,
        containerSize: CGSize(width: 1280, height: 800),
        isSimulatedPreview: false
    )

    static let defaultOuterCompact = iPhoneDuoLayoutContext(
        posture: .outerCompact,
        previewMode: .auto,
        containerSize: iPhoneDuoSpec.outerLogicalSize,
        isSimulatedPreview: false
    )

    /// 是否处于 5.4" 外屏紧凑单列形态。
    var isOuterCompact: Bool { posture == .outerCompact }

    /// 是否处于 7.6" 内屏展开双栏形态。
    var isInnerUnfolded: Bool { posture == .innerUnfolded }

    /// 是否处于宽屏桌面形态。
    var isDesktopWide: Bool { posture == .desktopWide }

    /// 是否显示中央折痕安全间距（内屏展开态启用 24pt 折痕安全槽）。
    var showsHingeGutter: Bool { posture == .innerUnfolded }

    /// 中央铰链折痕区安全间距（单位 pt）。
    /// - 内屏展开态：24 pt，保证左右两栏模型卡片与中央折痕保持舒适间距。
    /// - 桌面宽屏态：16 pt，维持宽松双栏/多栏视觉节奏。
    /// - 外屏紧凑态：0 pt，单列满宽排版。
    var hingeGutter: CGFloat {
        switch posture {
        case .outerCompact: return 0
        case .innerUnfolded: return iPhoneDuoSpec.innerHingeSafeGutter
        case .desktopWide: return 16
        }
    }

    /// 外屏紧凑单列态留更克制的水平内边距，内屏展开与宽屏留更舒展的呼吸边距。
    var contentHorizontalInset: CGFloat {
        switch posture {
        case .outerCompact: return 12
        case .innerUnfolded: return 16
        case .desktopWide: return 18
        }
    }

    /// 内屏展开态侧栏宽度（黄金比例 38.2% : 61.8% 约束）：
    /// - 保证主聊天列始终占据 ≥60% 可用宽度，同时侧栏列表卡片保持舒适可读（252pt ~ 336pt）。
    /// - 竖屏内屏（~669pt）：约 264pt（主聊天列 ~405pt，约 60.5%）。
    /// - 横屏内屏（~951pt）：约 312pt（主聊天列 ~639pt，约 67.2%，适合双栏模型并排对比）。
    static func innerSplitSidebarWidth(availableWidth: CGFloat) -> CGFloat {
        guard availableWidth.isFinite, availableWidth > 0 else { return 264 }
        if availableWidth >= 880 {
            return min(336, max(296, (availableWidth * 0.328).rounded()))
        }
        // 黄金比例收窄，给竖屏内屏主聊天列多释放 ~36pt 呼吸空间。
        let goldenSidebar = (availableWidth * 0.382).rounded()
        return min(292, max(252, goldenSidebar))
    }

    /// 当前上下文对应的推荐侧栏宽度。
    var preferredSidebarWidth: CGFloat {
        Self.innerSplitSidebarWidth(availableWidth: containerSize.width)
    }

    /// 当前形态与容器宽度是否支持 iPhone Duo 内屏「折痕双栏 Studio」。
    var supportsDuoSplitWorkbench: Bool {
        AdaptiveLayoutPolicy.usesDuoSplitWorkbench(
            posture: posture,
            availableWidth: containerSize.width
        )
    }

    /// 折痕双栏 Studio 下左对话列与右工作台列的推荐宽度（对称 50/50 分布，中央留出 `hingeGutter` 安全槽）。
    static func duoWorkbenchPaneWidths(
        totalWidth: CGFloat,
        hingeGutter: CGFloat
    ) -> (chatWidth: CGFloat, workbenchWidth: CGFloat) {
        guard totalWidth.isFinite, totalWidth > 0 else { return (0, 0) }
        let safeGutter = hingeGutter.isFinite ? max(0, hingeGutter) : 0
        let usable = max(0, totalWidth - safeGutter)
        let chatWidth = (usable / 2).rounded(.down)
        let workbenchWidth = max(0, usable - chatWidth)
        return (chatWidth, workbenchWidth)
    }

    /// 根据当前形态与实测聊天列宽度，计算并发模型卡片的推荐列数。
    /// - 外屏 5.4" 紧凑态：始终 1 列（顶部胶囊快切模型或纵向堆叠）。
    /// - 内屏 7.6" 展开态：聊天列宽 ≥ 460pt 时使用 2 列（2-up 或 2×2 网格，确保中央折痕落在两列之间而非穿过卡片）。
    /// - 桌面宽屏态：按列宽自适应（最少 1 列，最多不超过模型数）。
    func recommendedComparisonColumns(
        modelCount: Int,
        availableWidth: CGFloat,
        minDesktopColumnWidth: CGFloat = 480
    ) -> Int {
        guard modelCount > 1 else { return 1 }
        switch posture {
        case .outerCompact:
            return 1
        case .innerUnfolded:
            if availableWidth > 0 && availableWidth < iPhoneDuoSpec.innerDualPaneMinimumWidth {
                return 1
            }
            return 2
        case .desktopWide:
            guard availableWidth > 0 else { return min(2, modelCount) }
            let spacing = hingeGutter
            let fitted = max(1, Int((availableWidth + spacing) / (minDesktopColumnWidth + spacing)))
            return min(fitted, modelCount)
        }
    }

    /// 供单元测试与 RootView 共享的纯函数形态解析器。
    static func resolve(
        containerSize: CGSize,
        horizontalSizeClass: UserInterfaceSizeClass?,
        verticalSizeClass: UserInterfaceSizeClass?,
        previewMode: DuoPreviewMode,
        isMacOS: Bool
    ) -> iPhoneDuoLayoutContext {
        switch previewMode {
        case .outer54:
            let size = containerSize.width > 0
                ? CGSize(width: min(containerSize.width, iPhoneDuoSpec.outerLogicalSize.width),
                         height: min(containerSize.height, iPhoneDuoSpec.outerLogicalSize.height))
                : iPhoneDuoSpec.outerLogicalSize
            return iPhoneDuoLayoutContext(
                posture: .outerCompact,
                previewMode: .outer54,
                containerSize: size,
                isSimulatedPreview: true
            )
        case .inner76:
            let target = iPhoneDuoSpec.innerLogicalLandscapeSize
            let size = containerSize.width > 0
                ? CGSize(width: min(containerSize.width, target.width),
                         height: min(containerSize.height, target.height))
                : target
            return iPhoneDuoLayoutContext(
                posture: .innerUnfolded,
                previewMode: .inner76,
                containerSize: size,
                isSimulatedPreview: true
            )
        case .auto:
            break
        }

        let width = containerSize.width
        let posture: DuoDisplayPosture
        if isMacOS {
            if width > 0 && width < 560 {
                posture = .outerCompact
            } else if width > 0 && width < iPhoneDuoSpec.desktopWideMinimumWidth {
                posture = .innerUnfolded
            } else {
                posture = .desktopWide
            }
        } else {
            let isSplit = AdaptiveLayoutPolicy.usesSplitNavigation(
                horizontal: horizontalSizeClass,
                vertical: verticalSizeClass
            )
            if !isSplit {
                // 外屏竖屏/横屏或普通 iPhone：当宽度明显达到内屏展开态（且未受 compact size class 约束）才升格。
                if horizontalSizeClass == .regular && width >= 620 {
                    posture = width >= iPhoneDuoSpec.desktopWideMinimumWidth ? .desktopWide : .innerUnfolded
                } else {
                    posture = .outerCompact
                }
            } else if width >= iPhoneDuoSpec.desktopWideMinimumWidth {
                posture = .desktopWide
            } else {
                // iPhone Duo 7.6" 内屏（竖屏 ~669pt / 横屏 ~951pt）及紧凑 iPad 分栏。
                posture = .innerUnfolded
            }
        }

        return iPhoneDuoLayoutContext(
            posture: posture,
            previewMode: .auto,
            containerSize: containerSize,
            isSimulatedPreview: false
        )
    }
}

private struct iPhoneDuoLayoutContextKey: EnvironmentKey {
    static let defaultValue: iPhoneDuoLayoutContext = {
        #if os(macOS)
        return .defaultDesktop
        #else
        return .defaultOuterCompact
        #endif
    }()
}

extension EnvironmentValues {
    /// 当前窗口的 iPhone Duo 形态与折痕安全上下文。
    var duoLayoutContext: iPhoneDuoLayoutContext {
        get { self[iPhoneDuoLayoutContextKey.self] }
        set { self[iPhoneDuoLayoutContextKey.self] = newValue }
    }

    /// 当前是否激活 7.6" 内屏「折痕双栏 Studio」工作台（由 RootView 注入，供 MainContentView 收起右侧模式轨）。
    @Entry var isDuoWorkbenchSplitActive: Bool = false

    /// 视口容器在 `kown.duoViewport` 命名坐标空间下的尺寸与安全区度量。
    @Entry var duoViewportMetrics: DuoViewportMetrics = .zero
}

extension View {
    /// 类型擦除并禁止 Release 跨层内联：截断超深 SwiftUI `ModifiedContent<...>` 泛型元数据链，
    /// 防止 iOS 真机主线程 1MB 栈在首次实例化深层视图树时溢出崩溃。
    @inline(never)
    func kownEraseToAnyView() -> AnyView { AnyView(self) }

    /// 注入 iPhone Duo 形态上下文到视图子树。
    func duoLayoutContext(_ context: iPhoneDuoLayoutContext) -> some View {
        environment(\.duoLayoutContext, context)
    }
}

/// iPhone Duo 顶栏与导航控件的触控热区度量规范（iOS 强制 ≥44pt，macOS 保持紧凑桌面比例）。
enum iPhoneDuoChromeMetrics {
    /// iOS / iPhone Duo 最小触控目标尺寸（Apple HIG 44×44pt）。
    static let minimumTouchTarget: CGFloat = 44

    /// 跨平台工具按钮边长：iOS 统一 44pt，macOS 32pt。
    static var headerButtonSide: CGFloat {
        #if os(iOS)
        return minimumTouchTarget
        #else
        return 32
        #endif
    }

    /// 会话内查找条辅助按钮（上/下/清除/关闭）触控边长：iOS 44pt，macOS 28pt。
    static var findControlButtonSide: CGFloat {
        #if os(iOS)
        return minimumTouchTarget
        #else
        return 28
        #endif
    }

    /// 给定目标平台，返回保证满足最小热区的按钮边长（供单测与视图共用）。
    static func resolvedTouchTarget(isIOS: Bool, desktopSize: CGFloat = 32) -> CGFloat {
        isIOS ? minimumTouchTarget : desktopSize
    }
}

/// 内置 iPhone Duo 形态预览快捷切换菜单，支持在自动响应、外屏 5.4" 与内屏 7.6" 之间一键切换。
struct DuoPreviewSwitcherMenu: View {
    let tint: Color
    var compactIconOnly: Bool = false

    @AppStorage(DuoPreviewMode.storageKey) private var previewModeRaw: String = DuoPreviewMode.auto.rawValue

    private var currentMode: DuoPreviewMode {
        DuoPreviewMode(rawValue: previewModeRaw) ?? .auto
    }

    var body: some View {
        Menu {
            Section("iPhone Duo 形态预览") {
                ForEach(DuoPreviewMode.allCases) { mode in
                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            previewModeRaw = mode.rawValue
                        }
                    } label: {
                        if currentMode == mode {
                            Label("\(mode.displayName) · \(shortSpec(mode))", systemImage: "checkmark")
                        } else {
                            Label("\(mode.displayName) · \(shortSpec(mode))", systemImage: mode.symbol)
                        }
                    }
                }
            }
        } label: {
            if compactIconOnly {
                Image(systemName: currentMode == .auto ? "rectangle.split.2x1" : currentMode.symbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(currentMode == .auto ? Color.primary : tint)
                    .frame(width: iPhoneDuoChromeMetrics.headerButtonSide, height: iPhoneDuoChromeMetrics.headerButtonSide)
                    .background(
                        currentMode == .auto
                            ? Color.platformControlBackground.opacity(0.62)
                            : tint.opacity(0.14),
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(
                                currentMode == .auto ? Color.primary.opacity(0.08) : tint.opacity(0.32),
                                lineWidth: 1
                            )
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                HStack(spacing: 6) {
                    Image(systemName: currentMode == .auto ? "rectangle.split.2x1" : currentMode.symbol)
                        .font(.system(size: 12, weight: .bold))
                    Text(currentMode == .auto ? "Duo 视图" : currentMode.displayName)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(currentMode == .auto ? tint : Color.white)
                .padding(.horizontal, 10)
                .frame(height: iPhoneDuoChromeMetrics.headerButtonSide)
                .background {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(currentMode == .auto ? Color.platformControlBackground.opacity(0.58) : tint)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(
                            currentMode == .auto ? tint.opacity(0.16) : Color.white.opacity(0.24),
                            lineWidth: 1
                        )
                }
                .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
            }
        }
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        #else
        .buttonStyle(.plain)
        #endif
        .fixedSize()
        .accessibilityLabel("切换 iPhone Duo 形态预览")
        .accessibilityValue(currentMode.displayName)
        .accessibilityIdentifier("kown.duoPreviewSwitcher")
        .help("切换 iPhone Duo 外屏 5.4\" / 内屏 7.6\" 形态预览")
    }

    private func shortSpec(_ mode: DuoPreviewMode) -> String {
        switch mode {
        case .auto: return "自适应"
        case .outer54: return "5.4\" 单列"
        case .inner76: return "7.6\" 双栏"
        }
    }
}

/// 折展切换（外屏单栏 ↔ 内屏分栏）时的侧栏、抽屉、工作台与升舱连续性纯状态机。
/// 保证：
/// 1. 在内屏手动收起侧栏后，折叠到外屏再展开，仍恢复用户收起偏好；
/// 2. 若在外屏正打开「会话列表」抽屉时展开到内屏，自动无缝承接为内嵌侧栏并收起抽屉；
/// 3. 内屏工作台（Canvas / PDF Studio）在折叠回 5.4" 外屏时自动收纳为顶栏可恢复胶囊，再次展开即恢复工作台并自动收起侧栏；
/// 4. 工具弹窗（会议纪要 / 语音随手记 / 设置 / 命令面板）由最外层持有，折展全程不中断。
struct DuoFoldContinuityTransition: Equatable, Sendable {
    let showConversationsSheet: Bool
    let showInlineSidebar: Bool
    let rememberedInnerSidebarVisible: Bool
    /// 折展后工作台（Canvas / PDF Studio）是否处于可见状态。
    let showWorkbench: Bool
    /// 折叠回外屏时工作台是否自动收纳为顶栏可恢复胶囊。
    let collapsedWorkbenchToPill: Bool
    /// 是否发生了 `.outerCompact -> .innerUnfolded` 展开跃迁（用于触发一键升舱检查）。
    let didUnfoldFromOuterCompact: Bool

    init(
        showConversationsSheet: Bool,
        showInlineSidebar: Bool,
        rememberedInnerSidebarVisible: Bool,
        showWorkbench: Bool = false,
        collapsedWorkbenchToPill: Bool = false,
        didUnfoldFromOuterCompact: Bool = false
    ) {
        self.showConversationsSheet = showConversationsSheet
        self.showInlineSidebar = showInlineSidebar
        self.rememberedInnerSidebarVisible = rememberedInnerSidebarVisible
        self.showWorkbench = showWorkbench
        self.collapsedWorkbenchToPill = collapsedWorkbenchToPill
        self.didUnfoldFromOuterCompact = didUnfoldFromOuterCompact
    }

    static func resolve(
        movingToSplit: Bool,
        wasShowingConversationsSheet: Bool,
        wasShowingInlineSidebar: Bool,
        rememberedInnerSidebarVisible: Bool,
        wasWorkbenchActive: Bool = false,
        wasWorkbenchCollapsedToPill: Bool = false,
        previousPosture: DuoDisplayPosture? = nil,
        nextPosture: DuoDisplayPosture? = nil
    ) -> DuoFoldContinuityTransition {
        let didUnfold: Bool
        if let prev = previousPosture, let next = nextPosture {
            didUnfold = DuoDisplayPosture.isFoldEscalationTransition(from: prev, to: next)
        } else {
            didUnfold = movingToSplit
        }

        if movingToSplit {
            let nextWorkbenchVisible = wasWorkbenchActive || wasWorkbenchCollapsedToPill
            let rememberedSidebar = wasShowingConversationsSheet ? true : rememberedInnerSidebarVisible
            // 内屏工作台处于激活/待恢复状态时自动收起左侧会话侧栏，把左右两半留给对话与画布/PDF。
            let nextSidebarVisible = nextWorkbenchVisible ? false : rememberedSidebar
            return DuoFoldContinuityTransition(
                showConversationsSheet: false,
                showInlineSidebar: nextSidebarVisible,
                rememberedInnerSidebarVisible: rememberedSidebar,
                showWorkbench: nextWorkbenchVisible,
                collapsedWorkbenchToPill: false,
                didUnfoldFromOuterCompact: didUnfold
            )
        } else {
            // 折叠回外屏单栏：若工作台正处于激活态，侧栏是被工作台自动临时隐藏的，保留用户原本的侧栏偏好不被覆盖；
            // 若内屏正开着工作台，自动收纳为顶栏可恢复胶囊，避免全屏 Sheet 盖死外屏。
            let shouldCollapseToPill = wasWorkbenchActive || wasWorkbenchCollapsedToPill
            let preservedSidebarPreference = shouldCollapseToPill
                ? rememberedInnerSidebarVisible
                : wasShowingInlineSidebar
            return DuoFoldContinuityTransition(
                showConversationsSheet: false,
                showInlineSidebar: false,
                rememberedInnerSidebarVisible: preservedSidebarPreference,
                showWorkbench: false,
                collapsedWorkbenchToPill: shouldCollapseToPill,
                didUnfoldFromOuterCompact: false
            )
        }
    }

    /// 在内屏分栏下开/关双栏工作台时的侧栏联动策略：
    /// - 打开工作台：临时自动收起侧栏，但不覆盖用户的 `rememberedInnerSidebarVisible`；
    /// - 关闭工作台：自动恢复到用户的 `rememberedInnerSidebarVisible` 偏好。
    static func sidebarVisibilityForWorkbenchToggle(
        isWorkbenchActive: Bool,
        rememberedInnerSidebarVisible: Bool
    ) -> Bool {
        isWorkbenchActive ? false : rememberedInnerSidebarVisible
    }

    /// 判定当前是否应以 Sheet 形态展示 Artifacts 工作台。
    /// 折展瞬态（`isFoldTransitioning == true` 或 `usesSplitNavigation` 与 `posture` 尚未同步的 1 帧）严格返回 `false`，
    /// 杜绝折叠回 5.4" 外屏或展开到 7.6" 内屏瞬间闪弹 Sheet。
    static func shouldPresentArtifactSheet(
        showArtifactPanel: Bool,
        usesArtifactInspector: Bool,
        usesDuoSplitWorkbench: Bool,
        isFoldTransitioning: Bool,
        isWorkbenchCollapsedToPill: Bool,
        posture: DuoDisplayPosture,
        usesSplitNavigation: Bool
    ) -> Bool {
        guard showArtifactPanel else { return false }
        guard !usesArtifactInspector, !usesDuoSplitWorkbench else { return false }
        guard !isFoldTransitioning, !isWorkbenchCollapsedToPill else { return false }
        if usesSplitNavigation && posture == .outerCompact { return false }
        if !usesSplitNavigation && posture == .innerUnfolded { return false }
        return true
    }
}

/// `DuoPreviewStage` 宿主容器尺寸与安全区快照（独立于泛型视图之外，满足 Swift 6 SendableMetatypes 严格检查）。
private struct DuoStageHostGeometry: Equatable, Sendable {
    let size: CGSize
    let safeTop: CGFloat
    let safeLeading: CGFloat
    let safeBottom: CGFloat
    let safeTrailing: CGFloat
}

/// 预览视口裁切形状：模拟态按设备圆角裁切，`.auto` 态放大外扩避免裁掉安全区外的背景渐变。
private struct DuoPreviewViewportClipShape: Shape {
    let isSimulated: Bool
    let cornerRadius: CGFloat

    func path(in rect: CGRect) -> Path {
        if isSimulated {
            return RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).path(in: rect)
        }
        return Path(rect.insetBy(dx: -240, dy: -240))
    }
}

/// iPhone Duo 形态预览舞台。
/// - 始终保持 `content` 位于同一结构身份（无 `if/else` 分支切换），切 `.auto` ⇄ `.outer54/.inner76` 时不销毁重建子视图树，完整保留输入草稿与滚动状态；
/// - 统一挂载 `.coordinateSpace(name: "kown.duoViewport")` 并注入 `duoViewportMetrics`，消除子视图盲读 `UIWindow.bounds` 导致的偏移。
struct DuoPreviewStage<Content: View>: View {
    let context: iPhoneDuoLayoutContext
    var onResetAuto: () -> Void
    @ViewBuilder var content: Content

    @Environment(\.colorScheme) private var colorScheme
    @State private var hostSize: CGSize = .zero
    @State private var hostSafeTop: CGFloat = 0
    @State private var hostSafeLeading: CGFloat = 0
    @State private var hostSafeBottom: CGFloat = 0
    @State private var hostSafeTrailing: CGFloat = 0
    @State private var viewportGlobalOriginY: CGFloat = 0

    private var simulatedSize: CGSize? {
        context.previewMode.simulatedViewportSize
    }

    private var resolvedSimulatedViewportSize: CGSize {
        guard let simulated = simulatedSize else { return .zero }
        guard hostSize.width > 0, hostSize.height > 0 else { return simulated }
        let maxW = max(320, hostSize.width - 28)
        let maxH = max(420, hostSize.height - 64)
        return CGSize(width: min(simulated.width, maxW), height: min(simulated.height, maxH))
    }

    private var currentViewportMetrics: DuoViewportMetrics {
        if let _ = simulatedSize {
            let fitted = resolvedSimulatedViewportSize
            return DuoViewportMetrics(
                size: fitted,
                safeAreaTop: 0,
                safeAreaLeading: 0,
                safeAreaBottom: 0,
                safeAreaTrailing: 0,
                globalOriginY: viewportGlobalOriginY
            )
        }
        let fullW = hostSize.width > 0
            ? hostSize.width + hostSafeLeading + hostSafeTrailing
            : context.containerSize.width
        let fullH = hostSize.height > 0
            ? hostSize.height + hostSafeTop + hostSafeBottom
            : context.containerSize.height
        return DuoViewportMetrics(
            size: CGSize(width: fullW, height: fullH),
            safeAreaTop: hostSafeTop,
            safeAreaLeading: hostSafeLeading,
            safeAreaBottom: hostSafeBottom,
            safeAreaTrailing: hostSafeTrailing,
            globalOriginY: viewportGlobalOriginY
        )
    }

    var body: some View {
        let isSimulated = simulatedSize != nil
        let fitted = resolvedSimulatedViewportSize
        let cornerRadius: CGFloat = isSimulated ? (context.isOuterCompact ? 34 : 26) : 0
        let metrics = currentViewportMetrics

        ZStack {
            if isSimulated {
                stageBackdrop
            }
            VStack(spacing: isSimulated ? 10 : 0) {
                if isSimulated {
                    stageHeader(fittedWidth: fitted.width, fittedHeight: fitted.height)
                }
                ZStack {
                    content
                        .environment(\.duoViewportMetrics, metrics)
                        .coordinateSpace(name: iPhoneDuoSpec.viewportCoordinateSpaceName)
                        .onGeometryChange(for: CGFloat.self) { proxy in
                            proxy.frame(in: .global).minY
                        } action: { minY in
                            if minY.isFinite, abs(viewportGlobalOriginY - minY) >= 0.5 {
                                viewportGlobalOriginY = minY
                            }
                        }
                        .kownEraseToAnyView()
                    if isSimulated && context.isInnerUnfolded {
                        LinearGradient(
                            colors: [
                                Color.clear,
                                (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.09)),
                                Color.clear
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                        .frame(width: 1)
                        .padding(.vertical, 14)
                        .allowsHitTesting(false)
                    }
                }
                .frame(
                    width: isSimulated ? fitted.width : nil,
                    height: isSimulated ? fitted.height : nil
                )
                .frame(
                    maxWidth: isSimulated ? nil : .infinity,
                    maxHeight: isSimulated ? nil : .infinity
                )
                .clipShape(DuoPreviewViewportClipShape(isSimulated: isSimulated, cornerRadius: cornerRadius))
                .kownEraseToAnyView()
                .overlay {
                    if isSimulated {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.24 : 0.65),
                                        Color.primary.opacity(0.14)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 2
                            )
                    }
                }
                .shadow(
                    color: isSimulated ? Color.black.opacity(colorScheme == .dark ? 0.55 : 0.18) : .clear,
                    radius: isSimulated ? 26 : 0,
                    x: 0,
                    y: isSimulated ? 14 : 0
                )
                .kownEraseToAnyView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onGeometryChange(for: DuoStageHostGeometry.self) { proxy in
            DuoStageHostGeometry(
                size: proxy.size,
                safeTop: proxy.safeAreaInsets.top,
                safeLeading: proxy.safeAreaInsets.leading,
                safeBottom: proxy.safeAreaInsets.bottom,
                safeTrailing: proxy.safeAreaInsets.trailing
            )
        } action: { geo in
            if abs(hostSize.width - geo.size.width) >= 0.5 || abs(hostSize.height - geo.size.height) >= 0.5 {
                hostSize = geo.size
            }
            if abs(hostSafeTop - geo.safeTop) >= 0.5 { hostSafeTop = geo.safeTop }
            if abs(hostSafeLeading - geo.safeLeading) >= 0.5 { hostSafeLeading = geo.safeLeading }
            if abs(hostSafeBottom - geo.safeBottom) >= 0.5 { hostSafeBottom = geo.safeBottom }
            if abs(hostSafeTrailing - geo.safeTrailing) >= 0.5 { hostSafeTrailing = geo.safeTrailing }
        }
        .kownEraseToAnyView()
    }

    private var stageBackdrop: some View {
        ZStack {
            (colorScheme == .dark
                ? Color(red: 0.05, green: 0.06, blue: 0.08)
                : Color(red: 0.92, green: 0.94, blue: 0.97))
                .ignoresSafeArea()
            RadialGradient(
                colors: [Color.accentColor.opacity(colorScheme == .dark ? 0.14 : 0.08), Color.clear],
                center: .top,
                startRadius: 20,
                endRadius: 540
            )
            .ignoresSafeArea()
        }
    }

    private func stageHeader(fittedWidth: CGFloat, fittedHeight: CGFloat) -> some View {
        HStack(spacing: 10) {
            Label(context.posture.displayName, systemImage: context.posture.symbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
            Text(context.posture.specBadge)
                .font(.system(.caption2, design: .monospaced).weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text("· \(Int(fittedWidth.rounded()))×\(Int(fittedHeight.rounded()))pt")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Button {
                onResetAuto()
            } label: {
                Label("退出预览", systemImage: "xmark.circle.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.08), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("退出 iPhone Duo 形态预览")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.regularMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
    }
}
