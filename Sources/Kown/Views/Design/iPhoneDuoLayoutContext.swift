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

/// 主壳层与对话转场统一动效曲线常量：消除各处 0.24/0.26/0.28/0.30/0.32 零散硬编码，保持交互手感一致。
enum DuoMotionCurve {
    static let layoutSpringResponse: Double = 0.28
    static let stageSpringResponse: Double = 0.30
    static let quickRevealSpringResponse: Double = 0.24
    static let springDamping: Double = 0.86
    static let quickScrollDuration: Double = 0.18
    static let panelFadeDuration: Double = 0.16

    static var layoutSpring: Animation {
        .spring(response: layoutSpringResponse, dampingFraction: springDamping)
    }

    static var stageSpring: Animation {
        .spring(response: stageSpringResponse, dampingFraction: springDamping)
    }

    static var quickRevealSpring: Animation {
        .spring(response: quickRevealSpringResponse, dampingFraction: springDamping)
    }

    static var quickScroll: Animation {
        .easeOut(duration: quickScrollDuration)
    }

    static var panelFade: Animation {
        .easeOut(duration: panelFadeDuration)
    }
}

/// iPhone Duo 7.6" 内屏物理折痕的走向。
/// - `.vertical`：书本式横向展开（如 951×669），折痕竖直穿过视口中线，左右两半各自成栏；
/// - `.horizontal`：内屏旋转 90°（如 669×951），折痕水平穿过视口中线，上下两半各自成区。
enum DuoHingeAxis: String, Codable, Equatable, Sendable {
    case vertical
    case horizontal
}

/// 窗口级统一折痕几何真源：所有需要避让折痕的视图都从这里取轴向与矩形，不再各自估算。
enum DuoHingeGeometry {
    /// 仅内屏展开态存在物理折痕；宽 > 高为竖直折痕，高 ≥ 宽为水平折痕。外屏 / 普通手机 / 桌面返回 nil。
    static func axis(posture: DuoDisplayPosture, containerSize: CGSize) -> DuoHingeAxis? {
        guard posture == .innerUnfolded else { return nil }
        let width = containerSize.width
        let height = containerSize.height
        guard width.isFinite, height.isFinite, width > 0, height > 0 else { return nil }
        return width > height ? .vertical : .horizontal
    }

    /// 折痕安全槽在视口坐标系（以视口左上角为原点）中的矩形；无物理折痕时为 nil。
    static func rect(
        posture: DuoDisplayPosture,
        containerSize: CGSize,
        hingeGutter: CGFloat = iPhoneDuoSpec.innerHingeSafeGutter
    ) -> CGRect? {
        guard let axis = axis(posture: posture, containerSize: containerSize) else { return nil }
        let gutter = hingeGutter.isFinite ? max(0, hingeGutter) : 0
        let width = containerSize.width
        let height = containerSize.height
        switch axis {
        case .vertical:
            return CGRect(x: width * 0.5 - gutter * 0.5, y: 0, width: gutter, height: height)
        case .horizontal:
            return CGRect(x: 0, y: height * 0.5 - gutter * 0.5, width: width, height: gutter)
        }
    }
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
    /// 物理折痕安全槽在完整视口坐标系中的矩形（仅内屏展开态非 nil）。带默认值，既有构造调用无需改动。
    var hingeRectInViewport: CGRect? = nil

    /// 折痕走向：由 `hingeRectInViewport` 的长边方向推出（竖长条 = 竖直折痕）。
    var hingeAxis: DuoHingeAxis? {
        guard let rect = hingeRectInViewport else { return nil }
        return rect.height >= rect.width ? .vertical : .horizontal
    }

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

/// iPhone Duo 7.6" 内屏工作台分屏壳层形态。
/// - `.none`：不启用内屏分屏（外屏走顶栏胶囊/整页 Sheet，宽屏走系统 `.inspector`）；
/// - `.sideBySide`：书本式横向展开（如 951×669，竖直折痕），左对话 + 24pt 竖直折痕槽 + 右工作台；
/// - `.clamshellTopBottom`：笔记本式竖向展开（如 669×951，水平折痕），上工作台 + 24pt 水平折痕槽 + 下对话。
enum DuoWorkbenchSplitLayout: String, Equatable, Sendable {
    case none
    case sideBySide
    case clamshellTopBottom

    var isActive: Bool { self != .none }
}

/// iPhone Duo 7.6" 内屏工作台分屏比例预设。
/// 默认 `.balanced`（50/50）严格对齐物理 24pt 折痕中线；用户也可在笔记本上下分屏中轻点切换 60/40 或 40/60。
enum DuoWorkbenchSplitRatioPreset: String, CaseIterable, Identifiable, Equatable, Sendable {
    case balanced
    case topHeavy
    case bottomHeavy

    var id: String { rawValue }

    var label: String {
        switch self {
        case .balanced: return "50/50"
        case .topHeavy: return "60/40"
        case .bottomHeavy: return "40/60"
        }
    }

    var primaryFraction: CGFloat {
        switch self {
        case .balanced: return 0.50
        case .topHeavy: return 0.60
        case .bottomHeavy: return 0.40
        }
    }

    var locksPhysicalHinge: Bool {
        self == .balanced
    }

    var nextPreset: DuoWorkbenchSplitRatioPreset {
        switch self {
        case .balanced: return .topHeavy
        case .topHeavy: return .bottomHeavy
        case .bottomHeavy: return .balanced
        }
    }
}

/// 内置设备形态预览切换模式：支持自动响应真实窗口尺寸，或手动模拟 iPhone Duo 外屏 / 内屏书本 / 内屏笔记本形态。
enum DuoPreviewMode: String, CaseIterable, Identifiable, Sendable {
    case auto
    case outer54
    case inner76
    case inner76Laptop

    static let storageKey = "kown.duo.previewMode.v1"

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .auto: return "自动响应"
        case .outer54: return "外屏 5.4\""
        case .inner76: return "内屏 7.6\""
        case .inner76Laptop: return "内屏 7.6\" 笔记本"
        }
    }

    var detailSubtitle: String {
        switch self {
        case .auto: return "跟随当前窗口/屏幕尺寸"
        case .outer54: return "466×678 pt · 1398×2034 @ 460ppi · 紧凑单列"
        case .inner76: return "951×669 pt · 1878×2670 @ 430ppi · 双栏折痕避让"
        case .inner76Laptop: return "669×951 pt · 1878×2670 @ 430ppi · 笔记本上下分屏"
        }
    }

    var symbol: String {
        switch self {
        case .auto: return "arrow.up.left.and.arrow.down.right"
        case .outer54: return "iphone"
        case .inner76: return "rectangle.split.2x1.fill"
        case .inner76Laptop: return "rectangle.split.1x2.fill"
        }
    }

    /// 形态预览切换菜单是否对用户可见：仅 DEBUG 构建或模拟器显示，Release 真机隐藏，避免误触锁死在模拟视口。
    static var isSwitcherAvailable: Bool {
        #if DEBUG || targetEnvironment(simulator)
        return true
        #else
        return false
        #endif
    }

    /// 当前进程是否运行在真机（非模拟器）上。
    static var isRunningOnPhysicalDevice: Bool {
        #if targetEnvironment(simulator)
        return false
        #else
        return true
        #endif
    }

    /// 真机检测到真实 `horizontalSizeClass` 折展跃迁（compact ⇄ regular）时，自动把模拟态重置回 `.auto`，
    /// 防止用户在外屏误开「内屏 7.6"」预览后物理展开 / 折叠却被锁死在模拟视口里。
    static func resolvedAfterRealSizeClassChange(
        current: DuoPreviewMode,
        oldHorizontal: UserInterfaceSizeClass?,
        newHorizontal: UserInterfaceSizeClass?,
        isPhysicalDevice: Bool
    ) -> DuoPreviewMode {
        guard current != .auto, isPhysicalDevice else { return current }
        guard let oldHorizontal, let newHorizontal, oldHorizontal != newHorizontal else { return current }
        return .auto
    }

    /// 预览模式目标逻辑视口尺寸（auto 返回 nil 表示铺满真实容器）。
    var simulatedViewportSize: CGSize? {
        switch self {
        case .auto: return nil
        case .outer54: return iPhoneDuoSpec.outerLogicalSize
        case .inner76: return iPhoneDuoSpec.innerLogicalLandscapeSize
        case .inner76Laptop: return iPhoneDuoSpec.innerLogicalPortraitSize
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

    /// 物理折痕走向：内屏横向展开（宽 > 高）为 `.vertical`，旋转 90°（高 ≥ 宽）为 `.horizontal`，其余形态 nil。
    var hingeAxis: DuoHingeAxis? {
        DuoHingeGeometry.axis(posture: posture, containerSize: containerSize)
    }

    /// 物理折痕安全槽在视口坐标系中的矩形（宽/高 = `hingeGutter`），无折痕时 nil。
    var hingeRect: CGRect? {
        DuoHingeGeometry.rect(posture: posture, containerSize: containerSize, hingeGutter: hingeGutter)
    }

    /// 折痕是否竖直穿过视口（此时左右并排的两栏应以折痕为界，不得有栏位横跨中线）。
    var hasVerticalHinge: Bool { hingeAxis == .vertical }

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

    /// 结合物理折痕走向的折痕双栏 Studio 判定：仅横向展开（竖直折痕）时并排 50/50，
    /// 669×951 旋转态（水平折痕）退回 Sheet / 顶栏胶囊。RootView 壳层以此为准。
    var supportsHingeAlignedDuoSplitWorkbench: Bool {
        AdaptiveLayoutPolicy.usesDuoSplitWorkbench(
            posture: posture,
            availableWidth: containerSize.width,
            availableHeight: containerSize.height
        )
    }

    /// 依据含安全区的完整窗口宽度定位物理折痕中心，再换算为安全区内部的左/右栏宽度。
    /// 保证在非零水平安全区（如内屏横屏右侧 72pt 状态区）下，24pt 物理折痕槽中线严格锚定在物理屏幕中线。
    static func physicalHingePaneWidths(
        fullWindowWidth: CGFloat,
        safeLeading: CGFloat,
        safeTrailing: CGFloat,
        hingeGutter: CGFloat
    ) -> (leadingPaneWidth: CGFloat, trailingPaneWidth: CGFloat) {
        guard fullWindowWidth.isFinite, fullWindowWidth > 0 else { return (0, 0) }
        let gutter = max(0, hingeGutter.isFinite ? hingeGutter : 0)
        let leadingSafe = max(0, safeLeading.isFinite ? safeLeading : 0)
        let trailingSafe = max(0, safeTrailing.isFinite ? safeTrailing : 0)
        let hingeMinX = fullWindowWidth * 0.5 - gutter * 0.5
        let hingeMaxX = hingeMinX + gutter
        let leadingPane = max(0, (hingeMinX - leadingSafe).rounded(.down))
        let trailingPane = max(0, (fullWindowWidth - trailingSafe - hingeMaxX).rounded(.down))
        return (leadingPane, trailingPane)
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

    /// 统一计算左右分屏（`.sideBySide`）与笔记本上下分屏（`.clamshellTopBottom`）两栏主轴尺寸。
    /// - `.sideBySide`：`primaryExtent` = 左对话宽，`secondaryExtent` = 右工作台宽；
    /// - `.clamshellTopBottom`：`primaryExtent` = 上工作台高，`secondaryExtent` = 下对话高；
    /// - `.balanced`（50/50）严格对齐物理折痕中心（扣减对应方向安全区）；`60/40` / `40/60` 按可用空间切分。
    static func duoWorkbenchPaneExtents(
        layout: DuoWorkbenchSplitLayout,
        fullWindowSize: CGSize,
        safeLeading: CGFloat = 0,
        safeTrailing: CGFloat = 0,
        safeTop: CGFloat = 0,
        safeBottom: CGFloat = 0,
        hingeGutter: CGFloat,
        ratioPreset: DuoWorkbenchSplitRatioPreset = .balanced
    ) -> (primaryExtent: CGFloat, secondaryExtent: CGFloat, dividerExtent: CGFloat) {
        guard fullWindowSize.width.isFinite, fullWindowSize.height.isFinite,
              fullWindowSize.width > 0, fullWindowSize.height > 0 else {
            return (0, 0, 0)
        }
        let gutter = max(0, hingeGutter.isFinite ? hingeGutter : 0)
        switch layout {
        case .none:
            return (0, 0, 0)
        case .sideBySide:
            let sLeading = max(0, safeLeading.isFinite ? safeLeading : 0)
            let sTrailing = max(0, safeTrailing.isFinite ? safeTrailing : 0)
            let usableW = max(0, fullWindowSize.width - sLeading - sTrailing)
            if ratioPreset.locksPhysicalHinge {
                if sLeading == 0 && sTrailing == 0 {
                    let panes = duoWorkbenchPaneWidths(totalWidth: fullWindowSize.width, hingeGutter: gutter)
                    return (panes.chatWidth, panes.workbenchWidth, max(gutter, usableW - panes.chatWidth - panes.workbenchWidth))
                }
                let panes = physicalHingePaneWidths(
                    fullWindowWidth: fullWindowSize.width,
                    safeLeading: sLeading,
                    safeTrailing: sTrailing,
                    hingeGutter: gutter
                )
                let divider = max(gutter, usableW - panes.leadingPaneWidth - panes.trailingPaneWidth)
                return (panes.leadingPaneWidth, panes.trailingPaneWidth, divider)
            }
            let contentW = max(0, usableW - gutter)
            let rawPrimary = (contentW * ratioPreset.primaryFraction).rounded(.down)
            let primary = clampedNonBalancedPaneExtent(rawPrimary, totalContent: contentW)
            let secondary = max(0, contentW - primary)
            return (primary, secondary, gutter)
        case .clamshellTopBottom:
            let sTop = max(0, safeTop.isFinite ? safeTop : 0)
            let sBottom = max(0, safeBottom.isFinite ? safeBottom : 0)
            let usableH = max(0, fullWindowSize.height - sTop - sBottom)
            if ratioPreset.locksPhysicalHinge {
                let hingeMinY = fullWindowSize.height * 0.5 - gutter * 0.5
                let hingeMaxY = hingeMinY + gutter
                let topExtent = max(0, (hingeMinY - sTop).rounded(.down))
                let bottomExtent = max(0, (fullWindowSize.height - sBottom - hingeMaxY).rounded(.down))
                let divider = max(gutter, usableH - topExtent - bottomExtent)
                return (topExtent, bottomExtent, divider)
            }
            let contentH = max(0, usableH - gutter)
            let rawTop = (contentH * ratioPreset.primaryFraction).rounded(.down)
            let topExtent = clampedNonBalancedPaneExtent(rawTop, totalContent: contentH)
            let bottomExtent = max(0, contentH - topExtent)
            return (topExtent, bottomExtent, gutter)
        }
    }

    /// 非对称分屏比例（60/40、40/60）在极端小分屏窗口下保证两栏均不低于最小可读宽度/高度（160pt），
    /// 避免某侧工作台或对话被压成不可交互的细条。
    static func clampedNonBalancedPaneExtent(
        _ rawPrimary: CGFloat,
        totalContent: CGFloat,
        minimumPaneExtent: CGFloat = 160
    ) -> CGFloat {
        guard totalContent.isFinite, totalContent > 0 else { return 0 }
        let safeRaw = rawPrimary.isFinite ? max(0, min(totalContent, rawPrimary)) : 0
        let safeMin = minimumPaneExtent.isFinite ? max(0, minimumPaneExtent) : 0
        guard totalContent >= safeMin * 2 else {
            return (totalContent * 0.5).rounded(.down)
        }
        return min(max(safeRaw, safeMin), totalContent - safeMin)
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

    /// 模拟预览态视口尺寸净化：宽高分别校验有限且 > 0，避免单边为 0/NaN 时把预览框压塌。
    static func sanitizedSimulatedSize(containerSize: CGSize, target: CGSize) -> CGSize {
        let w = (containerSize.width.isFinite && containerSize.width > 0)
            ? min(containerSize.width, target.width)
            : target.width
        let h = (containerSize.height.isFinite && containerSize.height > 0)
            ? min(containerSize.height, target.height)
            : target.height
        return CGSize(width: w, height: h)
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
            let size = sanitizedSimulatedSize(containerSize: containerSize, target: iPhoneDuoSpec.outerLogicalSize)
            return iPhoneDuoLayoutContext(
                posture: .outerCompact,
                previewMode: .outer54,
                containerSize: size,
                isSimulatedPreview: true
            )
        case .inner76:
            let size = sanitizedSimulatedSize(containerSize: containerSize, target: iPhoneDuoSpec.innerLogicalLandscapeSize)
            return iPhoneDuoLayoutContext(
                posture: .innerUnfolded,
                previewMode: .inner76,
                containerSize: size,
                isSimulatedPreview: true
            )
        case .inner76Laptop:
            let size = sanitizedSimulatedSize(containerSize: containerSize, target: iPhoneDuoSpec.innerLogicalPortraitSize)
            return iPhoneDuoLayoutContext(
                posture: .innerUnfolded,
                previewMode: .inner76Laptop,
                containerSize: size,
                isSimulatedPreview: true
            )
        case .auto:
            break
        }

        let safeWidth = (containerSize.width.isFinite && containerSize.width > 0) ? containerSize.width : 0
        let safeHeight = (containerSize.height.isFinite && containerSize.height > 0) ? containerSize.height : 0
        let sanitizedContainer = CGSize(width: safeWidth, height: safeHeight)
        let width = safeWidth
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
            containerSize: sanitizedContainer,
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

    /// 当前 7.6" 内屏工作台分屏壳层形态（`.none` / `.sideBySide` / `.clamshellTopBottom`），由 RootView 注入。
    @Entry var duoWorkbenchSplitLayout: DuoWorkbenchSplitLayout = .none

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
        case .inner76Laptop: return "7.6\" 上下屏"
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
            let hadWorkbench = wasWorkbenchActive || wasWorkbenchCollapsedToPill
            let rememberedSidebar = wasShowingConversationsSheet ? true : rememberedInnerSidebarVisible
            // 用户在外屏正打开会话列表抽屉时展开：说明此刻关注的是会话，优先承接为内嵌侧栏，
            // 旧工作台保持顶栏胶囊待恢复，不再把刚承接的侧栏顶掉。
            let sidebarTakesPriority = wasShowingConversationsSheet && hadWorkbench
            let nextWorkbenchVisible = hadWorkbench && !sidebarTakesPriority
            // 内屏工作台处于激活/待恢复状态时自动收起左侧会话侧栏，把左右两半留给对话与画布/PDF。
            let nextSidebarVisible = nextWorkbenchVisible ? false : rememberedSidebar
            return DuoFoldContinuityTransition(
                showConversationsSheet: false,
                showInlineSidebar: nextSidebarVisible,
                rememberedInnerSidebarVisible: rememberedSidebar,
                showWorkbench: nextWorkbenchVisible,
                collapsedWorkbenchToPill: sidebarTakesPriority,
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

    /// `columnVisibility` 变化时是否应把它记为用户的内屏侧栏偏好。
    /// 程序编排（折展事务 / 工作台联动）写入的目标值不算用户偏好，避免把 `rememberedInnerSidebarVisible` 误覆盖。
    static func shouldRecordSidebarPreference(
        nextSidebarVisible: Bool,
        programmaticTargetVisible: Bool?,
        usesSplitNavigation: Bool,
        isWorkbenchActive: Bool,
        isFoldTransitionPending: Bool
    ) -> Bool {
        guard usesSplitNavigation, !isWorkbenchActive, !isFoldTransitionPending else { return false }
        if let programmaticTargetVisible, programmaticTargetVisible == nextSidebarVisible { return false }
        return true
    }

    /// 内屏分栏侧栏与对话列的宽度分配。
    /// - 竖直折痕（951×669 书本展开）：侧栏恰好占满折痕左半，分隔线即折痕安全槽，对话列完整落在右半，
    ///   任何卡片与文字都不会横跨物理折痕；传入非零水平安全区时按含安全区的完整窗口宽定位物理折痕中线；
    /// - 其余情况沿用黄金比例侧栏宽度与 1pt 细分隔线。
    static func hingeAwareSidebarLayout(
        availableWidth: CGFloat,
        hingeAxis: DuoHingeAxis?,
        hingeGutter: CGFloat,
        safeLeading: CGFloat = 0,
        safeTrailing: CGFloat = 0
    ) -> (sidebarWidth: CGFloat, dividerWidth: CGFloat) {
        let sLeading = max(0, safeLeading.isFinite ? safeLeading : 0)
        let sTrailing = max(0, safeTrailing.isFinite ? safeTrailing : 0)
        let usableWidth = max(0, availableWidth - sLeading - sTrailing)
        let fallback = iPhoneDuoLayoutContext.innerSplitSidebarWidth(availableWidth: usableWidth > 0 ? usableWidth : availableWidth)
        guard hingeAxis == .vertical, availableWidth.isFinite, availableWidth > 0 else {
            return (fallback, 1)
        }
        if sLeading > 0 || sTrailing > 0 {
            let panes = iPhoneDuoLayoutContext.physicalHingePaneWidths(
                fullWindowWidth: availableWidth,
                safeLeading: sLeading,
                safeTrailing: sTrailing,
                hingeGutter: hingeGutter
            )
            guard panes.leadingPaneWidth > 0 else { return (fallback, 1) }
            let divider = max(1, usableWidth - panes.leadingPaneWidth - panes.trailingPaneWidth)
            return (panes.leadingPaneWidth, divider)
        }
        let panes = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(totalWidth: availableWidth, hingeGutter: hingeGutter)
        guard panes.chatWidth > 0 else { return (fallback, 1) }
        return (panes.chatWidth, max(1, availableWidth - panes.chatWidth - panes.workbenchWidth))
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
                globalOriginY: viewportGlobalOriginY,
                hingeRectInViewport: DuoHingeGeometry.rect(
                    posture: context.posture,
                    containerSize: fitted,
                    hingeGutter: context.hingeGutter
                )
            )
        }
        let fullW = hostSize.width > 0
            ? hostSize.width + hostSafeLeading + hostSafeTrailing
            : context.containerSize.width
        let fullH = hostSize.height > 0
            ? hostSize.height + hostSafeTop + hostSafeBottom
            : context.containerSize.height
        let fullSize = CGSize(width: fullW, height: fullH)
        return DuoViewportMetrics(
            size: fullSize,
            safeAreaTop: hostSafeTop,
            safeAreaLeading: hostSafeLeading,
            safeAreaBottom: hostSafeBottom,
            safeAreaTrailing: hostSafeTrailing,
            globalOriginY: viewportGlobalOriginY,
            hingeRectInViewport: DuoHingeGeometry.rect(
                posture: context.posture,
                containerSize: fullSize,
                hingeGutter: context.hingeGutter
            )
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
                    if isSimulated && context.hingeAxis == .vertical {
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
                    } else if isSimulated && context.hingeAxis == .horizontal {
                        LinearGradient(
                            colors: [
                                Color.clear,
                                (colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.09)),
                                Color.clear
                            ],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(height: 1)
                        .padding(.horizontal, 14)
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
                    // 视觉胶囊保持小巧，热区扩到 HIG 44pt，避免模拟态下点不中「退出预览」。
                    .frame(minWidth: iPhoneDuoChromeMetrics.minimumTouchTarget, minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
                    .contentShape(Rectangle())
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
