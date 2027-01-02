import XCTest
import SwiftUI
@testable import Kown

/// Neon 优化第 01/05 路回归单测：
/// 覆盖 951×669 侧栏与模式轨挤压修复、84pt 状态列回收引擎与分带回收、物理折痕安全区真源、
/// 669×951 笔记本上下分屏壳层、预览舞台窄屏缩放、空会话 520..759pt 盲区与折展连续性 2.0。
final class NeonDuoOpt01ShellHingeTests: XCTestCase {

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KownTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private func readSource(_ relativePath: String) throws -> String {
        let url = Self.repoRootURL.appendingPathComponent(relativePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing expected file: \(relativePath)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - 1. P0-3 物理折痕安全区真源 & 669×951 侧栏防溢出

    func testPhysicalHingePaneWidthsAnchorsToPhysicalCenterWithAsymmetricSafeAreas() {
        // 951×669 书本横展，右侧存在 72pt 状态区安全空位：物理折痕仍位于 x = 463.5..487.5pt。
        let asymmetric = iPhoneDuoLayoutContext.physicalHingePaneWidths(
            fullWindowWidth: 951,
            safeLeading: 0,
            safeTrailing: 72,
            hingeGutter: 24
        )
        XCTAssertEqual(asymmetric.leadingPaneWidth, 463)
        XCTAssertEqual(asymmetric.trailingPaneWidth, 391)
        // 左栏右缘（0 + 463）紧贴物理折痕左缘（463.5），右栏左缘（951 - 72 - 391 = 488）紧贴物理折痕右缘（487.5）。
        XCTAssertLessThanOrEqual(asymmetric.leadingPaneWidth, 463.5)
        XCTAssertGreaterThanOrEqual(951 - 72 - asymmetric.trailingPaneWidth, 487.5)

        // 左侧存在 84pt 状态区时，左栏自动扣减 84pt 保持折痕中线不漂移。
        let leadingSafe = iPhoneDuoLayoutContext.physicalHingePaneWidths(
            fullWindowWidth: 951,
            safeLeading: 84,
            safeTrailing: 0,
            hingeGutter: 24
        )
        XCTAssertEqual(leadingSafe.leadingPaneWidth, 379) // floor(463.5 - 84)
        XCTAssertEqual(leadingSafe.trailingPaneWidth, 463)

        // 异常值安全兜底。
        let invalid = iPhoneDuoLayoutContext.physicalHingePaneWidths(
            fullWindowWidth: 0,
            safeLeading: 0,
            safeTrailing: 0,
            hingeGutter: 24
        )
        XCTAssertEqual(invalid.leadingPaneWidth, 0)
        XCTAssertEqual(invalid.trailingPaneWidth, 0)
    }

    func testHingeAwareSidebarLayoutWithSafeAreasNeverDriftsFromPhysicalHinge() throws {
        // 含右侧 72pt 安全区时，侧栏宽度仍严格落在物理折痕左缘 463pt，不再左偏 36.5pt 到 427pt。
        let layout = DuoFoldContinuityTransition.hingeAwareSidebarLayout(
            availableWidth: 951,
            hingeAxis: .vertical,
            hingeGutter: 24,
            safeLeading: 0,
            safeTrailing: 72
        )
        XCTAssertEqual(layout.sidebarWidth, 463)
        XCTAssertEqual(layout.dividerWidth, 25, accuracy: 1)

        // 669×951 内屏竖屏侧栏 256pt 必须 ≥ SidebarView iOS 最小宽度（248pt）且 RootView 加 .clipped()。
        let portraitSidebar = iPhoneDuoLayoutContext.innerSplitSidebarWidth(availableWidth: 669)
        XCTAssertEqual(portraitSidebar, 256)
        let sidebarSource = try readSource("Sources/Kown/Views/Sidebar/SidebarView.swift")
        XCTAssertTrue(sidebarSource.contains("return 248"), "iOS sidebarMinWidth 应下调至 248pt 消除 256 vs 280 溢出")
        let rootSource = try readSource("Sources/Kown/Views/RootView.swift")
        XCTAssertTrue(rootSource.contains(".frame(width: sidebarWidth)\n                .clipped()"))
    }

    // MARK: - 2. P0-1 951×669 展开态侧栏 + 模式轨挤压修复 & 宽侧栏呈现

    func testTrailingModeRailCollapsesWhenVerticalHingeSidebarIsActive() {
        let innerLandscape = iPhoneDuoSpec.innerLogicalLandscapeSize

        // 默认签名（未开竖直折痕侧栏）保持 100% 向后兼容：右侧模式轨正常显示并留 72pt。
        XCTAssertTrue(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: innerLandscape,
                trailingReservedWidth: 0
            )
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: innerLandscape,
                currentTrailingReserved: 0
            ),
            72
        )

        // 竖直折痕展开且侧栏可见时，自动收起右侧 72pt 常驻模式轨，释放右半屏回 464pt。
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: innerLandscape,
                trailingReservedWidth: 0,
                isWorkbenchSplitActive: false,
                isVerticalHingeSidebarActive: true
            )
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: innerLandscape,
                currentTrailingReserved: 0,
                isWorkbenchSplitActive: false,
                isVerticalHingeSidebarActive: true
            ),
            0
        )
    }

    func testConversationRowWideSidebarPresentationPolicy() {
        // 463pt 宽侧栏：2 行摘要、最多 4 个标签、轮次 > 0 时显示轮次徽章。
        XCTAssertEqual(
            ConversationRowPresentationPolicy.summaryLineLimit(isDrawerPresentation: false, isWideSidebar: true),
            2
        )
        XCTAssertEqual(ConversationRowPresentationPolicy.maxVisibleTags(isWideSidebar: true), 4)
        XCTAssertTrue(ConversationRowPresentationPolicy.showsTurnCountBadge(isWideSidebar: true, turnCount: 3))
        XCTAssertFalse(ConversationRowPresentationPolicy.showsTurnCountBadge(isWideSidebar: true, turnCount: 0))

        // 窄侧栏：1 行摘要、最多 2 个标签、不展示轮次徽章。
        XCTAssertEqual(
            ConversationRowPresentationPolicy.summaryLineLimit(isDrawerPresentation: false, isWideSidebar: false),
            1
        )
        XCTAssertEqual(ConversationRowPresentationPolicy.maxVisibleTags(isWideSidebar: false), 2)
        XCTAssertFalse(ConversationRowPresentationPolicy.showsTurnCountBadge(isWideSidebar: false, turnCount: 5))

        // 外屏抽屉保持 2 行摘要。
        XCTAssertEqual(
            ConversationRowPresentationPolicy.summaryLineLimit(isDrawerPresentation: true, isWideSidebar: false),
            2
        )
    }

    func testSplitHeaderAndModeStatusRowBackdropExtendsFullWidthWithout72ptGap() throws {
        let main = try readSource("Sources/Kown/Views/MainContentView.swift")
        // 顶栏内容内部避让右侧模式轨，背景和分割线连续铺满全宽。
        XCTAssertTrue(main.contains(".padding(.trailing, splitModeRailTrailingPadding)\n        .frame(height: AdaptiveLayoutPolicy.splitHeaderHeight)"))
        XCTAssertTrue(main.contains(".padding(.trailing, splitModeRailTrailingPadding)\n        .frame(height: AdaptiveLayoutPolicy.splitControlHeight)"))
        XCTAssertTrue(main.contains("isVerticalHingeSidebarActive: isVerticalHingeSidebarActive"))
    }

    // MARK: - 3. 669×951 笔记本上下分屏壳层（Clamshell Top-Bottom Split）

    func testDuoWorkbenchSplitLayoutSupportsClamshellTopBottomAt669x951AndPreservesLegacyAPI() {
        // 951×669 书本横展 → 左右分屏。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoWorkbenchSplitLayout(posture: .innerUnfolded, availableWidth: 951, availableHeight: 669),
            .sideBySide
        )
        // 669×951 笔记本竖持 → 上下分屏。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoWorkbenchSplitLayout(posture: .innerUnfolded, availableWidth: 669, availableHeight: 951),
            .clamshellTopBottom
        )
        // 外屏与宽屏桌面均返回 .none。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoWorkbenchSplitLayout(posture: .outerCompact, availableWidth: 466, availableHeight: 678),
            .none
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.duoWorkbenchSplitLayout(posture: .desktopWide, availableWidth: 1280, availableHeight: 800),
            .none
        )
        // 旧版 usesDuoSplitWorkbench 语义 100% 保持不变（669×951 仍为 false）。
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 669, availableHeight: 951))
        XCTAssertTrue(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 951, availableHeight: 669))
    }

    func testDuoWorkbenchPaneExtentsAndRatioPresetsForClamshellAndSideBySide() {
        // 669×951 笔记本 50/50 锁定物理折痕（含顶部 59pt 与底部 34pt 安全区）。
        let balanced = iPhoneDuoLayoutContext.duoWorkbenchPaneExtents(
            layout: .clamshellTopBottom,
            fullWindowSize: CGSize(width: 669, height: 951),
            safeTop: 59,
            safeBottom: 34,
            hingeGutter: 24,
            ratioPreset: .balanced
        )
        // 物理折痕 y = 463.5..487.5 -> 上工作台 = floor(463.5 - 59) = 404，下对话 = floor(951 - 34 - 487.5) = 429。
        XCTAssertEqual(balanced.primaryExtent, 404)
        XCTAssertEqual(balanced.secondaryExtent, 429)
        XCTAssertGreaterThanOrEqual(balanced.dividerExtent, 24)

        // 60/40 与 40/60 预设按可用高度切换。
        let topHeavy = iPhoneDuoLayoutContext.duoWorkbenchPaneExtents(
            layout: .clamshellTopBottom,
            fullWindowSize: CGSize(width: 669, height: 951),
            hingeGutter: 24,
            ratioPreset: .topHeavy
        )
        let bottomHeavy = iPhoneDuoLayoutContext.duoWorkbenchPaneExtents(
            layout: .clamshellTopBottom,
            fullWindowSize: CGSize(width: 669, height: 951),
            hingeGutter: 24,
            ratioPreset: .bottomHeavy
        )
        XCTAssertGreaterThan(topHeavy.primaryExtent, topHeavy.secondaryExtent)
        XCTAssertLessThan(bottomHeavy.primaryExtent, bottomHeavy.secondaryExtent)
        XCTAssertEqual(topHeavy.primaryExtent + topHeavy.secondaryExtent + topHeavy.dividerExtent, 951)
        XCTAssertEqual(bottomHeavy.primaryExtent + bottomHeavy.secondaryExtent + bottomHeavy.dividerExtent, 951)

        // 预设轮换闭环 & 环境变量默认值。
        XCTAssertEqual(DuoWorkbenchSplitRatioPreset.balanced.nextPreset, .topHeavy)
        XCTAssertEqual(DuoWorkbenchSplitRatioPreset.topHeavy.nextPreset, .bottomHeavy)
        XCTAssertEqual(DuoWorkbenchSplitRatioPreset.bottomHeavy.nextPreset, .balanced)
        XCTAssertEqual(EnvironmentValues().duoWorkbenchSplitLayout, .none)
    }

    func testDuoPreviewModeInner76LaptopResolvesToHorizontalHinge() throws {
        XCTAssertEqual(DuoPreviewMode.inner76Laptop.simulatedViewportSize, CGSize(width: 669, height: 951))
        let ctx = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1440, height: 1000),
            horizontalSizeClass: nil,
            verticalSizeClass: nil,
            previewMode: .inner76Laptop,
            isMacOS: true
        )
        XCTAssertEqual(ctx.posture, .innerUnfolded)
        XCTAssertEqual(ctx.previewMode, .inner76Laptop)
        XCTAssertTrue(ctx.isSimulatedPreview)
        XCTAssertEqual(ctx.containerSize, CGSize(width: 669, height: 951))
        XCTAssertEqual(ctx.hingeAxis, .horizontal)
        XCTAssertFalse(ctx.hasVerticalHinge)

        let contextSource = try readSource("Sources/Kown/Views/Design/iPhoneDuoLayoutContext.swift")
        XCTAssertTrue(contextSource.contains("else if isSimulated && context.hingeAxis == .horizontal"))
    }

    func testCollapsesChromeForKeyboardInClamshellBottomPane() {
        let laptopSize = CGSize(width: 669, height: 951)

        // 笔记本下半屏弹软键盘（高 300pt）：自动折叠顶栏释放 124pt。
        XCTAssertTrue(
            AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
                compactChrome: false,
                windowSize: laptopSize,
                keyboardMinY: 651,
                isClamshellBottomPane: true
            )
        )
        // 外接键盘 56pt 快捷栏不算弹软键盘。
        XCTAssertFalse(
            AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
                compactChrome: false,
                windowSize: laptopSize,
                keyboardMinY: 895,
                isClamshellBottomPane: true
            )
        )
        // 非笔记本下半屏时，669×951 高窗弹键盘不折叠（保持既有语义）。
        XCTAssertFalse(
            AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
                compactChrome: false,
                windowSize: laptopSize,
                keyboardMinY: 651
            )
        )
        // 外屏横屏 678×466 紧凑矮窗弹键盘仍正常折叠。
        XCTAssertTrue(
            AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
                compactChrome: true,
                windowSize: CGSize(width: 678, height: 466),
                keyboardMinY: 220
            )
        )
    }

    // MARK: - 4. P0-2 & P1-3 状态列回收引擎升级与弹窗滞回

    func testStatusColumnTrailingInsetZerosImmediatelyOnUnfoldToInnerPortrait() {
        // 关键回归修复：外屏竖屏（trailing = 84pt）展开到 669×951 内屏竖屏（系统真实 safeAreaTrailing = 0）时，
        // 必须立刻归零，绝不再永久滞留 84pt。
        let unfolded = AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
            windowSize: CGSize(width: 669, height: 951),
            windowSafeAreaTrailing: 0,
            previousLocal: 84,
            measuredLocal: 0,
            contentSize: CGSize(width: 669, height: 700)
        )
        XCTAssertEqual(unfolded, 0)

        // 外屏竖屏窗口级安全区仍为 84pt，即使子节点忽略安全区导致 measuredLocal == 0 也保持 84pt。
        let outerPortrait = AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
            windowSize: CGSize(width: 466, height: 678),
            windowSafeAreaTrailing: 84,
            previousLocal: 84,
            measuredLocal: 0,
            contentSize: CGSize(width: 466, height: 500)
        )
        XCTAssertEqual(outerPortrait, 84)

        // 窗口尺寸尚未测到时降级使用局部滞回保护。
        let fallback = AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
            windowSize: .zero,
            windowSafeAreaTrailing: 0,
            previousLocal: 84,
            measuredLocal: 0,
            contentSize: CGSize(width: 382, height: 500)
        )
        XCTAssertEqual(fallback, 84)
    }

    func testTopBandStatusColumnTrailingAvoidanceOnlyActiveInOuterPortraitWithWideSafeArea() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.topBandStatusColumnTrailingAvoidance(
                viewportSize: CGSize(width: 466, height: 678),
                trailingSafeArea: 84
            ),
            84
        )
        // 内屏竖屏安全区归零 → 0。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.topBandStatusColumnTrailingAvoidance(
                viewportSize: CGSize(width: 669, height: 951),
                trailingSafeArea: 0
            ),
            0
        )
        // 横屏 → 0。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.topBandStatusColumnTrailingAvoidance(
                viewportSize: CGSize(width: 678, height: 466),
                trailingSafeArea: 84
            ),
            0
        )
    }

    func testSheetStatusColumnReclaimHeaderHysteresisPreventsFlickerAt156pt() {
        let baseWidth: CGFloat = 382
        // 首次拉起：minY = 156 打开，minY = 155 不打开。
        XCTAssertTrue(
            AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
                frame: CGRect(x: 0, y: 156, width: baseWidth, height: 522),
                trailingSafeArea: 84,
                previouslyReclaimingHeader: false
            ).header
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
                frame: CGRect(x: 0, y: 155, width: baseWidth, height: 523),
                trailingSafeArea: 84,
                previouslyReclaimingHeader: false
            ).header
        )

        // 已打开状态下拖动经过 156..144pt 滞回带保持打开，消除临界点闪烁。
        XCTAssertTrue(
            AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
                frame: CGRect(x: 0, y: 150, width: baseWidth, height: 528),
                trailingSafeArea: 84,
                previouslyReclaimingHeader: true
            ).header
        )
        XCTAssertTrue(
            AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
                frame: CGRect(x: 0, y: 144, width: baseWidth, height: 534),
                trailingSafeArea: 84,
                previouslyReclaimingHeader: true
            ).header
        )
        // 越过 144pt 收回线后才关闭。
        XCTAssertFalse(
            AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
                frame: CGRect(x: 0, y: 143, width: baseWidth, height: 535),
                trailingSafeArea: 84,
                previouslyReclaimingHeader: true
            ).header
        )
    }

    func testSharePopoverAnchorRectAvoidsCenterVerticalHinge() throws {
        let bounds = CGRect(x: 0, y: 0, width: 951, height: 669)
        let hinge = CGRect(x: 463.5, y: 0, width: 24, height: 669)
        let anchor = AdaptiveLayoutPolicy.sharePopoverAnchorRect(
            in: bounds,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 16),
            hingeRect: hinge
        )
        XCTAssertTrue(anchor.minX > hinge.maxX || anchor.minX < hinge.minX, "分享锚点不得压在中央 24pt 折痕上")
        XCTAssertLessThanOrEqual(anchor.minX, bounds.maxX - 16)
        XCTAssertLessThanOrEqual(anchor.minY, bounds.maxY - 20)

        // 若安全区过宽把默认锚点推入折痕带，必须自动推离折痕。
        let pushedAnchor = AdaptiveLayoutPolicy.sharePopoverAnchorRect(
            in: bounds,
            safeAreaInsets: EdgeInsets(top: 0, leading: 0, bottom: 20, trailing: 452),
            hingeRect: hinge
        )
        XCTAssertFalse(pushedAnchor.minX >= hinge.minX && pushedAnchor.minX <= hinge.maxX)

        // 验证三处 UIActivityViewController 封装均接入安全锚点配置。
        for path in [
            "Sources/Kown/Views/MainContentView.swift",
            "Sources/Kown/Views/BatchView.swift",
            "Sources/Kown/Views/EvalView.swift"
        ] {
            let src = try readSource(path)
            XCTAssertTrue(src.contains("configureDuoSharePopover("), "\(path) 缺少 UIActivityViewController popover 锚点保护")
        }
    }

    // MARK: - 5. P1-1 预览舞台缩放 & P2-1 空会话 520..759pt 盲区

    func testStorePreviewStageLayoutClampsMacOSLandscapeAndScalesGlanceCardOnOuterScreen() {
        // 5.4" 外屏 382pt 未回收宽度与 466pt 回收宽度下，.macOS 16:10 预览绝不爆出 448pt。
        let narrow = StorePreviewStageLayout.exportPreviewSize(stageWidth: 382, isLandscape: true, aspectRatio: 1.6)
        XCTAssertLessThanOrEqual(narrow.width, 382 - 68 + 0.01)
        XCTAssertEqual(narrow.width / narrow.height, 1.6, accuracy: 0.01)

        let outerFull = StorePreviewStageLayout.exportPreviewSize(stageWidth: 466, isLandscape: true, aspectRatio: 1.6)
        XCTAssertLessThanOrEqual(outerFull.width, 466 - 68 + 0.01)

        // 宽屏 951pt 仍保持原生 280 × 1.6 = 448pt。
        let wide = StorePreviewStageLayout.exportPreviewSize(stageWidth: 951, isLandscape: true, aspectRatio: 1.6)
        XCTAssertEqual(wide.width, 448, accuracy: 0.5)
        XCTAssertEqual(wide.height, 280, accuracy: 0.5)

        // StageGlanceCard 在外屏 350pt 下自动缩放到 ~0.77（钳制在 [0.72, 1.0]）。
        let outerScale = StorePreviewStageLayout.glanceCardScaleFactor(stageWidth: 350)
        XCTAssertGreaterThanOrEqual(outerScale, 0.72)
        XCTAssertLessThan(outerScale, 0.85)
        XCTAssertEqual(StorePreviewStageLayout.glanceCardScaleFactor(stageWidth: 200), 0.72, accuracy: 0.001)
        XCTAssertEqual(StorePreviewStageLayout.glanceCardScaleFactor(stageWidth: 600), 1.0, accuracy: 0.001)
    }

    func testEmptyStateHeroPreviewSlotNeverDisappearsAt520To759pt() throws {
        // 关键回归修复：520..<760pt（含 600pt）且 dense == true（usesShortHero == true）时，
        // 必须渲染 .inlineCapsule 入口，彻底消灭此前的入口盲区。
        for height: CGFloat in [520, 541, 600, 669, 678, 759] {
            XCTAssertEqual(
                EmptyStateLayout.heroStorePreviewSlot(availableHeight: height, dense: true),
                .inlineCapsule,
                "height=\(height) dense=true 不得吞掉预览舞台入口"
            )
            XCTAssertEqual(
                EmptyStateLayout.heroStorePreviewSlot(availableHeight: height, dense: false),
                .inlineCapsule
            )
        }
        // < 520pt → 标题行尾部图标；>= 760pt 非 dense → 完整大卡片。
        XCTAssertEqual(EmptyStateLayout.heroStorePreviewSlot(availableHeight: 466, dense: true), .headerIcon)
        XCTAssertEqual(EmptyStateLayout.heroStorePreviewSlot(availableHeight: 951, dense: false), .fullCard)

        let emptySource = try readSource("Sources/Kown/Views/EmptyStateCard.swift")
        XCTAssertTrue(emptySource.contains("duoContext.isSimulatedPreview"), "EmptyStateCard 需对齐模拟预览紧凑边距")
        XCTAssertTrue(emptySource.contains("if dense && heroPreviewSlot(dense: true) == .inlineCapsule"))
    }

    // MARK: - 6. P1-2 & P2-2 折展连续性 2.0 & 弹窗宿主收敛

    @MainActor
    func testSidebarFilterStatePendingSearchFocusRestoreConsumesOnce() {
        let state = SidebarFilterState()
        XCTAssertFalse(state.pendingSearchFocusRestore)
        XCTAssertFalse(state.consumePendingSearchFocusRestore())

        state.isSearchFieldFocused = true
        state.pendingSearchFocusRestore = true
        XCTAssertTrue(state.consumePendingSearchFocusRestore())
        XCTAssertFalse(state.pendingSearchFocusRestore)
        XCTAssertFalse(state.consumePendingSearchFocusRestore(), "二次消费必须为 false，避免重复弹键盘")
    }

    func testModalContinuityAndSessionActionsStabilitySourceGuards() throws {
        let main = try readSource("Sources/Kown/Views/MainContentView.swift")
        let root = try readSource("Sources/Kown/Views/RootView.swift")

        // runSessionAction 改走 SheetTransitionCoordinator.dismissThenRun，杜绝 0ms 竞态吞弹窗。
        XCTAssertTrue(main.contains("SheetTransitionCoordinator.dismissThenRun(\n                dismiss: { showSessionActionsSheet = false }"))
        // 播客迷你播放条在 MainContentView 输入坞上方按需展示（跨路胶水已接入 Track 03 紧凑悬浮迷你条参数）。
        XCTAssertTrue(main.contains("PodcastPlayerBarView("))
        XCTAssertTrue(main.contains("compactFloating: true"))
        // 阅读锚点恢复合并单一去抖函数，且键盘折叠时隐藏跳到底部按钮。
        XCTAssertTrue(main.contains("scheduleReadingAnchorRestore(proxy: proxy)"))
        XCTAssertTrue(main.contains("guard !collapsesChromeForKeyboard else { return false }"))
        // RootView 稳定承载空会话页弹窗路由与 669×951 AnyLayout 旋转不销毁身份。
        XCTAssertTrue(root.contains(".sheet(item: $emptyStateModalRoute)"))
        XCTAssertTrue(root.contains("AnyLayout(DuoClamshellTopWorkbenchLayout())"))
        XCTAssertTrue(root.contains("AnyLayout(HStackLayout(spacing: 0))"))
        XCTAssertTrue(root.contains("kown.clamshellSplitRatioToggle"))
    }

    // MARK: - 7. 84pt 覆盖与栈深红线门禁

    func testWhitelistedViewsReclaimStatusColumnAndKeepShallowModifierStacks() throws {
        let statusReclaim = try readSource("Sources/Kown/Views/Design/StatusColumnReclaim.swift")
        XCTAssertTrue(statusReclaim.contains("@Environment(\\.duoViewportMetrics)"))
        XCTAssertTrue(statusReclaim.contains("debounceMilliseconds: Int = 120"))
        XCTAssertTrue(statusReclaim.contains("transitionDuration: Double = 0.16"))
        XCTAssertTrue(statusReclaim.contains("func reclaimsStatusColumnBelowTopBand(topBandHeight: CGFloat = 96)"))

        let onboarding = try readSource("Sources/Kown/Views/OnboardingWizardView.swift")
        XCTAssertTrue(onboarding.contains(".reclaimsStatusColumnBelowTopBand(topBandHeight: 96)"))
        XCTAssertTrue(onboarding.contains(".background(Color.platformWindowBackground.ignoresSafeArea())"))

        let settings = try readSource("Sources/Kown/Views/SettingsView.swift")
        XCTAssertTrue(settings.contains(".reclaimsStatusColumnBelowTopBand(topBandHeight: 96)"))
        XCTAssertTrue(settings.contains(".ignoresSafeArea(.container, edges: .horizontal)"))

        let palette = try readSource("Sources/Kown/Views/CommandPaletteView.swift")
        XCTAssertTrue(palette.contains(".reclaimsStatusColumn()"))

        let batch = try readSource("Sources/Kown/Views/BatchView.swift")
        XCTAssertTrue(batch.contains(".reclaimsStatusColumnBelowTopBand(topBandHeight: 96)"))
        XCTAssertTrue(batch.contains(".reclaimsStatusColumn()"))

        // 栈深红线扫描：确保本路所有触及视图文件满足全仓栈深守卫。
        let touchedViews = [
            "Sources/Kown/Views/RootView.swift",
            "Sources/Kown/Views/MainContentView.swift",
            "Sources/Kown/Views/Sidebar/SidebarView.swift",
            "Sources/Kown/Views/Sidebar/ConversationRowView.swift",
            "Sources/Kown/Views/EmptyStateCard.swift",
            "Sources/Kown/Views/OnboardingWizardView.swift",
            "Sources/Kown/Views/StorePreviewStageView.swift",
            "Sources/Kown/Views/SettingsView.swift",
            "Sources/Kown/Views/CommandPaletteView.swift",
            "Sources/Kown/Views/BatchView.swift",
            "Sources/Kown/Views/EvalView.swift"
        ]
        var violations: [String] = []
        for path in touchedViews {
            let source = try readSource(path)
            let report = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.scan(source: source, relativePath: path)
            if let longest = report.maxChain, longest.count > 12 {
                violations.append("[\(path):L\(longest.startLine)] chain=\(longest.count) > 12: \(longest.summary)")
            }
            if let pres = report.maxPresentationChain, pres.presentationModifiers.count > 4 {
                violations.append("[\(path):L\(pres.startLine)] presentation=\(pres.presentationModifiers.count) > 4")
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }
}
