import XCTest
import SwiftUI
@testable import Kown

/// Track 1（Duo 主壳层、折展事务状态机、双栏 Studio 模式轨避让与 ModeTabsView 48pt 步进）专项单测。
final class DuoShellAndFoldContinuityOptTests: XCTestCase {

    // MARK: - 1. 双栏 Studio 激活态右侧模式轨自动收起与避让

    func testTrailingModeRailDisablesWhenDuoWorkbenchSplitIsActive() {
        let innerPortrait = iPhoneDuoSpec.innerLogicalPortraitSize
        let innerLandscape = iPhoneDuoSpec.innerLogicalLandscapeSize
        let outerPortrait = iPhoneDuoSpec.outerLogicalSize

        // 未激活双栏工作台时，7.6" 内屏竖屏/横屏继续展示右侧模式轨。
        XCTAssertTrue(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: innerPortrait,
                trailingReservedWidth: 16,
                isWorkbenchSplitActive: false
            )
        )
        XCTAssertTrue(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: innerLandscape,
                trailingReservedWidth: 84,
                isWorkbenchSplitActive: false
            )
        )

        // 激活双栏工作台后，右侧模式轨必须立即收起，回退到左栏顶部紧凑模式条，防止压死左栏对话。
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: innerPortrait,
                trailingReservedWidth: 16,
                isWorkbenchSplitActive: true
            )
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: innerLandscape,
                trailingReservedWidth: 84,
                isWorkbenchSplitActive: true
            )
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: true,
                windowSize: outerPortrait,
                trailingReservedWidth: 96,
                isWorkbenchSplitActive: true
            )
        )

        // 双栏工作台激活时，左对话列右侧不再额外补 72pt 模式轨留白。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: innerPortrait,
                currentTrailingReserved: 0,
                isWorkbenchSplitActive: true
            ),
            0
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: innerPortrait,
                currentTrailingReserved: 0,
                isWorkbenchSplitActive: false
            ),
            AdaptiveLayoutPolicy.trailingModeRailWidth
        )
    }

    // MARK: - 2. 模式轨最小内容高度（480pt）与 5.4" 外屏底部安全区避让

    func testModeRailMinimumContentHeightAndOuterPortraitBottomSafeArea() {
        XCTAssertEqual(AdaptiveLayoutPolicy.modeRailMinimumContentHeight, 480)

        // 172 + 480 + 16 = 668：低于 668 时键盘不再挤压模式轨，达到 668 时允许正常跟随。
        XCTAssertTrue(AdaptiveLayoutPolicy.modeRailIgnoresKeyboard(topInset: 172, visibleHeight: 667))
        XCTAssertFalse(AdaptiveLayoutPolicy.modeRailIgnoresKeyboard(topInset: 172, visibleHeight: 668))

        // 5.4" 外屏竖屏存在 Home Indicator 安全区时，底部附加留白收束为 8pt，避免把模式轨顶回顶部状态图标区。
        XCTAssertEqual(AdaptiveLayoutPolicy.modeRailBottomPadding(compactChrome: true, bottomSafeArea: 34), 8)
        XCTAssertEqual(AdaptiveLayoutPolicy.modeRailBottomPadding(compactChrome: true, bottomSafeArea: 21), 8)
        XCTAssertEqual(AdaptiveLayoutPolicy.modeRailBottomPadding(compactChrome: true, bottomSafeArea: 0), 16)
        XCTAssertEqual(AdaptiveLayoutPolicy.modeRailBottomPadding(compactChrome: true, bottomSafeArea: .nan), 16)
        // 分栏大屏保持 16pt 标准底距。
        XCTAssertEqual(AdaptiveLayoutPolicy.modeRailBottomPadding(compactChrome: false, bottomSafeArea: 34), 16)
    }

    // MARK: - 3. 折展状态机与双栏工作台开关不覆盖 rememberedInnerSidebarVisible

    func testWorkbenchToggleAndFoldPreserveRememberedInnerSidebarPreference() {
        // 打开双栏工作台临时隐藏侧栏；关闭后按用户记忆值自动恢复。
        XCTAssertFalse(
            DuoFoldContinuityTransition.sidebarVisibilityForWorkbenchToggle(
                isWorkbenchActive: true,
                rememberedInnerSidebarVisible: true
            )
        )
        XCTAssertTrue(
            DuoFoldContinuityTransition.sidebarVisibilityForWorkbenchToggle(
                isWorkbenchActive: false,
                rememberedInnerSidebarVisible: true
            )
        )
        XCTAssertFalse(
            DuoFoldContinuityTransition.sidebarVisibilityForWorkbenchToggle(
                isWorkbenchActive: false,
                rememberedInnerSidebarVisible: false
            )
        )

        // 内屏正开着双栏工作台（侧栏被工作台临时自动隐藏，但用户原本记忆偏好为 true）时折叠回外屏：
        // 不得把 rememberedInnerSidebarVisible 覆盖成 false。
        let foldedWhileWorkbenchOpen = DuoFoldContinuityTransition.resolve(
            movingToSplit: false,
            wasShowingConversationsSheet: false,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: true,
            wasWorkbenchActive: true,
            wasWorkbenchCollapsedToPill: false,
            previousPosture: .innerUnfolded,
            nextPosture: .outerCompact
        )
        XCTAssertTrue(foldedWhileWorkbenchOpen.rememberedInnerSidebarVisible)
        XCTAssertTrue(foldedWhileWorkbenchOpen.collapsedWorkbenchToPill)
        XCTAssertFalse(foldedWhileWorkbenchOpen.showWorkbench)

        // 即使折展跨两帧完成（第二帧工作台已收纳为胶囊），仍保留 rememberedInnerSidebarVisible == true。
        let secondFrameSettled = DuoFoldContinuityTransition.resolve(
            movingToSplit: false,
            wasShowingConversationsSheet: false,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: foldedWhileWorkbenchOpen.rememberedInnerSidebarVisible,
            wasWorkbenchActive: false,
            wasWorkbenchCollapsedToPill: foldedWhileWorkbenchOpen.collapsedWorkbenchToPill,
            previousPosture: .innerUnfolded,
            nextPosture: .outerCompact
        )
        XCTAssertTrue(secondFrameSettled.rememberedInnerSidebarVisible)

        // 再次展开到内屏：恢复工作台、临时收起侧栏，同时 rememberedInnerSidebarVisible 仍为 true，
        // 以便用户关掉工作台后自动把侧栏恢复出来。
        let unfoldedBack = DuoFoldContinuityTransition.resolve(
            movingToSplit: true,
            wasShowingConversationsSheet: false,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: secondFrameSettled.rememberedInnerSidebarVisible,
            wasWorkbenchActive: false,
            wasWorkbenchCollapsedToPill: true,
            previousPosture: .outerCompact,
            nextPosture: .innerUnfolded
        )
        XCTAssertTrue(unfoldedBack.showWorkbench)
        XCTAssertFalse(unfoldedBack.showInlineSidebar)
        XCTAssertTrue(unfoldedBack.rememberedInnerSidebarVisible)
    }

    // MARK: - 4. 折展瞬态 1 帧屏蔽 Artifact Sheet 闪弹

    func testArtifactSheetSuppressedDuringFoldTransitionAndTransientMismatch() {
        // 外屏稳定态主动打开工作台 → 允许以 Sheet 展示。
        XCTAssertTrue(
            DuoFoldContinuityTransition.shouldPresentArtifactSheet(
                showArtifactPanel: true,
                usesArtifactInspector: false,
                usesDuoSplitWorkbench: false,
                isFoldTransitioning: false,
                isWorkbenchCollapsedToPill: false,
                posture: .outerCompact,
                usesSplitNavigation: false
            )
        )

        // 折展瞬态 1 帧（isFoldTransitioning == true）→ 严禁闪弹 Sheet。
        XCTAssertFalse(
            DuoFoldContinuityTransition.shouldPresentArtifactSheet(
                showArtifactPanel: true,
                usesArtifactInspector: false,
                usesDuoSplitWorkbench: false,
                isFoldTransitioning: true,
                isWorkbenchCollapsedToPill: false,
                posture: .outerCompact,
                usesSplitNavigation: false
            )
        )

        // split 标志与 posture 不同步的瞬态帧 → 严禁闪弹 Sheet。
        XCTAssertFalse(
            DuoFoldContinuityTransition.shouldPresentArtifactSheet(
                showArtifactPanel: true,
                usesArtifactInspector: false,
                usesDuoSplitWorkbench: false,
                isFoldTransitioning: false,
                isWorkbenchCollapsedToPill: false,
                posture: .outerCompact,
                usesSplitNavigation: true
            )
        )
        XCTAssertFalse(
            DuoFoldContinuityTransition.shouldPresentArtifactSheet(
                showArtifactPanel: true,
                usesArtifactInspector: false,
                usesDuoSplitWorkbench: false,
                isFoldTransitioning: false,
                isWorkbenchCollapsedToPill: false,
                posture: .innerUnfolded,
                usesSplitNavigation: false
            )
        )

        // 已启用双栏工作台 / inspector / 已收纳胶囊 → 不走 Sheet。
        XCTAssertFalse(
            DuoFoldContinuityTransition.shouldPresentArtifactSheet(
                showArtifactPanel: true,
                usesArtifactInspector: false,
                usesDuoSplitWorkbench: true,
                isFoldTransitioning: false,
                isWorkbenchCollapsedToPill: false,
                posture: .innerUnfolded,
                usesSplitNavigation: true
            )
        )
        XCTAssertFalse(
            DuoFoldContinuityTransition.shouldPresentArtifactSheet(
                showArtifactPanel: true,
                usesArtifactInspector: false,
                usesDuoSplitWorkbench: false,
                isFoldTransitioning: false,
                isWorkbenchCollapsedToPill: true,
                posture: .outerCompact,
                usesSplitNavigation: false
            )
        )
    }

    // MARK: - 5. 命名坐标空间 kown.duoViewport 与键盘坐标换算

    func testDuoViewportMetricsCoordinateAndKeyboardConversion() {
        XCTAssertEqual(iPhoneDuoSpec.viewportCoordinateSpaceName, "kown.duoViewport")

        // 真机 .auto 态：安全区顶 59、左 84，坐标空间原点在窗口 (84, 59) 处，完整视口顶边对应窗口 y = 0。
        let autoMetrics = DuoViewportMetrics(
            size: CGSize(width: 678, height: 466),
            safeAreaTop: 59,
            safeAreaLeading: 84,
            safeAreaBottom: 0,
            safeAreaTrailing: 0,
            globalOriginY: 59
        )
        XCTAssertEqual(autoMetrics.fullViewportGlobalOriginY, 0)
        XCTAssertEqual(
            autoMetrics.fullViewportRect(from: CGRect(x: 0, y: 0, width: 594, height: 407)),
            CGRect(x: 84, y: 59, width: 594, height: 407)
        )
        XCTAssertEqual(autoMetrics.keyboardMinYInFullViewport(windowKeyboardMinY: 238), 238)

        // 内置 5.4" 模拟预览居中于大屏窗口（y = 90 处）：窗口内键盘顶边 500 映射到视口内 410，精准算出 268pt 重叠。
        let simulatedMetrics = DuoViewportMetrics(
            size: CGSize(width: 466, height: 678),
            safeAreaTop: 0,
            safeAreaLeading: 0,
            safeAreaBottom: 0,
            safeAreaTrailing: 0,
            globalOriginY: 90
        )
        let kbMinY = simulatedMetrics.keyboardMinYInFullViewport(windowKeyboardMinY: 500)
        XCTAssertEqual(kbMinY, 410)
        let composerMaxY = simulatedMetrics.fullViewportRect(from: CGRect(x: 0, y: 0, width: 466, height: 678)).maxY
        XCTAssertEqual(
            AdaptiveLayoutPolicy.keyboardBottomInset(
                containerMaxY: composerMaxY,
                appliedInset: 0,
                keyboardMinY: kbMinY,
                keyboardHeight: 320
            ),
            268
        )
    }

    // MARK: - 6. ModeTabBarLayout 48pt 步进与 44pt 翻页热区精确容量边界

    func testModeTabBarLayout48ptStrideAnd44ptPagingHotzoneBoundaries() {
        XCTAssertEqual(ModeTabBarLayout.iconButtonWidth, 44)
        XCTAssertEqual(ModeTabBarLayout.iconSpacing, 4)
        XCTAssertEqual(ModeTabBarLayout.iconStride, 48)
        XCTAssertEqual(ModeTabBarLayout.pagingButtonWidth, 44)
        XCTAssertEqual(ModeTabBarLayout.minimumIconRowWidth, 340)

        // 340pt 是 7 图标完整显示临界点（7×44 + 6×4 + 8 = 340）。
        XCTAssertTrue(ModeTabBarLayout.needsHorizontalScroll(availableWidth: 339))
        XCTAssertFalse(ModeTabBarLayout.needsHorizontalScroll(availableWidth: 340))

        // 未知或非法宽度回退为 4。
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 0), 4)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 44), 4)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: .nan), 4)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: .infinity), 4)

        // 分页模式精确边界：k 颗 44pt 按钮 + k 段 4pt 间距 + 44pt 翻页按钮 + 8pt 左右内边距 = 48k + 52。
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 100), 1)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 147), 1)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 148), 2)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 195), 2)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 196), 3)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 243), 3)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 244), 4)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 250), 4)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 291), 4)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 292), 5)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 339), 5)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 340), 7)
    }

    // MARK: - 7. 特大辅助字号（>= .xxxLarge）自动降级为图标分页

    func testModeTabBarLayoutAccessibilityDynamicTypeFallsBackToIcons() {
        XCTAssertTrue(ModeTabBarLayout.showsLabels(availableWidth: 560, dynamicTypeSize: .large))
        XCTAssertTrue(ModeTabBarLayout.showsLabels(availableWidth: 560, dynamicTypeSize: .xxLarge))
        XCTAssertFalse(ModeTabBarLayout.showsLabels(availableWidth: 560, dynamicTypeSize: .xxxLarge))
        XCTAssertFalse(ModeTabBarLayout.showsLabels(availableWidth: 560, dynamicTypeSize: .accessibility1))
        XCTAssertFalse(ModeTabBarLayout.showsLabels(availableWidth: 560, dynamicTypeSize: .accessibility5))
        XCTAssertFalse(ModeTabBarLayout.showsLabels(availableWidth: 420, dynamicTypeSize: .medium))
    }

    // MARK: - 8. ModeTabsView 拖拽翻页水平主导判定与左侧 20pt 系统边缘避让

    func testModeTabDragGestureRequiresHorizontalDominanceAndSkipsLeadingEdge() {
        // 左侧 20pt 系统返回边缘内起手一律忽略。
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: 0, translation: CGSize(width: -60, height: 0)), 0)
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: 19.5, translation: CGSize(width: 60, height: 0)), 0)

        // 有效区域内水平左滑翻下一页（+1）、右滑翻上一页（-1）。
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: 20, translation: CGSize(width: -25, height: 0)), 1)
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: 64, translation: CGSize(width: 30, height: 5)), -1)

        // 位移不足（<= 24pt）或纵向占比过高（abs(dx) <= abs(dy) * 1.6）一律忽略防误触。
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: 64, translation: CGSize(width: -24, height: 0)), 0)
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: 64, translation: CGSize(width: -32, height: 25)), 0)
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: 64, translation: CGSize(width: -41, height: 25)), 1)

        // 非法浮点值安全返回 0。
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: .nan, translation: CGSize(width: -50, height: 0)), 0)
        XCTAssertEqual(DuoModeTabPagination.dragPageDelta(startX: 40, translation: CGSize(width: CGFloat.infinity, height: 0)), 0)
    }

    // MARK: - 9. EnvironmentValues 新增默认值稳定性

    func testDuoWorkbenchAndViewportEnvironmentDefaults() {
        let env = EnvironmentValues()
        XCTAssertFalse(env.isDuoWorkbenchSplitActive)
        XCTAssertEqual(env.duoViewportMetrics, .zero)
    }
}
