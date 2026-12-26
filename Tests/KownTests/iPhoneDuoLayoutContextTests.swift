import XCTest
import SwiftUI
@testable import Kown

/// 验证 iPhone Duo 屏幕形态感知基座（5.4" 外屏 / 7.6" 内屏 / 宽屏画布、铰链安全间距与形态预览）。
final class iPhoneDuoLayoutContextTests: XCTestCase {

    func testOuter54AutoResolvesToOuterCompactWithZeroHinge() {
        let ctx = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.outerLogicalSize,
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(ctx.posture, .outerCompact)
        XCTAssertTrue(ctx.isOuterCompact)
        XCTAssertFalse(ctx.showsHingeGutter)
        XCTAssertEqual(ctx.hingeGutter, 0)
        XCTAssertEqual(ctx.recommendedComparisonColumns(modelCount: 4, availableWidth: 440), 1)
    }

    func testInner76AutoResolvesToInnerUnfoldedWithHingeGutter() {
        let portrait = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(portrait.posture, .innerUnfolded)
        XCTAssertTrue(portrait.isInnerUnfolded)
        XCTAssertTrue(portrait.showsHingeGutter)
        XCTAssertEqual(portrait.hingeGutter, iPhoneDuoSpec.innerHingeSafeGutter)
        // 内屏展开态下，聊天列够宽时固定 2 列（2-up 或 2×2），避开中央折痕。
        XCTAssertEqual(portrait.recommendedComparisonColumns(modelCount: 2, availableWidth: 620), 2)
        XCTAssertEqual(portrait.recommendedComparisonColumns(modelCount: 4, availableWidth: 620), 2)
        // 若被侧栏挤到窄于阈值，自动退回 1 列避免卡片被压扁。
        XCTAssertEqual(portrait.recommendedComparisonColumns(modelCount: 2, availableWidth: 360), 1)

        let landscape = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(landscape.posture, .innerUnfolded)
        XCTAssertEqual(landscape.hingeGutter, 24)
        XCTAssertEqual(landscape.recommendedComparisonColumns(modelCount: 3, availableWidth: 600), 2)
    }

    func testWideIPadAndDesktopResolveToDesktopWide() {
        let iPad = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1180, height: 820),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(iPad.posture, .desktopWide)
        XCTAssertFalse(iPad.showsHingeGutter)

        let mac = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1440, height: 900),
            horizontalSizeClass: nil,
            verticalSizeClass: nil,
            previewMode: .auto,
            isMacOS: true
        )
        XCTAssertEqual(mac.posture, .desktopWide)
        XCTAssertEqual(mac.recommendedComparisonColumns(modelCount: 3, availableWidth: 1500), 3)
    }

    func testPreviewModesOverrideAutoDetection() {
        let outerPreview = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1440, height: 900),
            horizontalSizeClass: nil,
            verticalSizeClass: nil,
            previewMode: .outer54,
            isMacOS: true
        )
        XCTAssertEqual(outerPreview.posture, .outerCompact)
        XCTAssertTrue(outerPreview.isSimulatedPreview)
        XCTAssertEqual(outerPreview.containerSize, iPhoneDuoSpec.outerLogicalSize)
        XCTAssertEqual(outerPreview.hingeGutter, 0)

        let innerPreview = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1440, height: 900),
            horizontalSizeClass: nil,
            verticalSizeClass: nil,
            previewMode: .inner76,
            isMacOS: true
        )
        XCTAssertEqual(innerPreview.posture, .innerUnfolded)
        XCTAssertTrue(innerPreview.isSimulatedPreview)
        XCTAssertEqual(innerPreview.containerSize, iPhoneDuoSpec.innerLogicalLandscapeSize)
        XCTAssertEqual(innerPreview.hingeGutter, 24)
    }

    func testInnerSplitSidebarWidthKeepsGoldenChatProportion() {
        // 7.6" 内屏竖屏（669pt）：侧栏收束在黄金比例附近，保证聊天列至少占 60% 宽度。
        let portraitSidebar = iPhoneDuoLayoutContext.innerSplitSidebarWidth(availableWidth: 669)
        XCTAssertGreaterThanOrEqual(portraitSidebar, 252)
        XCTAssertLessThanOrEqual(portraitSidebar, 270)
        XCTAssertGreaterThanOrEqual(669 - portraitSidebar, 669 * 0.60)

        // 7.6" 内屏横屏（951pt）：侧栏 312pt，主聊天列 639pt（>66%）。
        let landscapeSidebar = iPhoneDuoLayoutContext.innerSplitSidebarWidth(availableWidth: 951)
        XCTAssertEqual(landscapeSidebar, 312)
        XCTAssertGreaterThanOrEqual(951 - landscapeSidebar, 600)

        // 宽度未知或异常值时安全回退。
        XCTAssertEqual(iPhoneDuoLayoutContext.innerSplitSidebarWidth(availableWidth: 0), 264)
        XCTAssertEqual(iPhoneDuoLayoutContext.innerSplitSidebarWidth(availableWidth: .nan), 264)
    }

    func testFoldContinuityPreservesSidebarPreferenceAndHandsOffDrawer() {
        // 场景 1：外屏正打开会话列表抽屉时展开到内屏 → 收起抽屉并无缝承接为内嵌侧栏。
        let fromOpenDrawer = DuoFoldContinuityTransition.resolve(
            movingToSplit: true,
            wasShowingConversationsSheet: true,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: false
        )
        XCTAssertFalse(fromOpenDrawer.showConversationsSheet)
        XCTAssertTrue(fromOpenDrawer.showInlineSidebar)
        XCTAssertTrue(fromOpenDrawer.rememberedInnerSidebarVisible)

        // 场景 2：用户在内屏手动收起侧栏后折叠回外屏，再展开 → 尊重用户收起偏好。
        let folded = DuoFoldContinuityTransition.resolve(
            movingToSplit: false,
            wasShowingConversationsSheet: false,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: true
        )
        XCTAssertFalse(folded.rememberedInnerSidebarVisible)
        XCTAssertFalse(folded.showConversationsSheet)

        let unfoldedBack = DuoFoldContinuityTransition.resolve(
            movingToSplit: true,
            wasShowingConversationsSheet: false,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: folded.rememberedInnerSidebarVisible
        )
        XCTAssertFalse(unfoldedBack.showInlineSidebar)
        XCTAssertFalse(unfoldedBack.showConversationsSheet)
    }

    func testChromeMetricsEnforce44ptTouchTargetsOnIOS() {
        XCTAssertEqual(iPhoneDuoChromeMetrics.minimumTouchTarget, 44)
        XCTAssertEqual(iPhoneDuoChromeMetrics.resolvedTouchTarget(isIOS: true), 44)
        XCTAssertEqual(iPhoneDuoChromeMetrics.resolvedTouchTarget(isIOS: true, desktopSize: 28), 44)
        XCTAssertEqual(iPhoneDuoChromeMetrics.resolvedTouchTarget(isIOS: false, desktopSize: 32), 32)
        XCTAssertEqual(iPhoneDuoChromeMetrics.resolvedTouchTarget(isIOS: false, desktopSize: 28), 28)
        #if os(iOS)
        XCTAssertGreaterThanOrEqual(iPhoneDuoChromeMetrics.headerButtonSide, 44)
        XCTAssertGreaterThanOrEqual(iPhoneDuoChromeMetrics.findControlButtonSide, 44)
        #else
        XCTAssertEqual(iPhoneDuoChromeMetrics.headerButtonSide, 32)
        XCTAssertEqual(iPhoneDuoChromeMetrics.findControlButtonSide, 28)
        #endif
    }

    func testModeTabPaginationKeepsActiveModeVisibleAcrossWidthChanges() {
        // 激活第 7 个模式（index 6）时，若容量仅 4，自动滚动窗口到起点 3（显示 3..6）。
        XCTAssertEqual(
            DuoModeTabPagination.adjustedStartIndex(currentStart: 0, activeIndex: 6, capacity: 4, totalCount: 7),
            3
        )
        // 激活模式已在可见窗口内（1..<5 包含 2），保持原起点避免抖动。
        XCTAssertEqual(
            DuoModeTabPagination.adjustedStartIndex(currentStart: 1, activeIndex: 2, capacity: 4, totalCount: 7),
            1
        )
        // 激活模式落在窗口左侧外时，自动回卷。
        XCTAssertEqual(
            DuoModeTabPagination.adjustedStartIndex(currentStart: 3, activeIndex: 0, capacity: 4, totalCount: 7),
            0
        )
        // 侧栏收起或展开宽屏能放下全部 7 个模式时，复位起点为 0。
        XCTAssertEqual(
            DuoModeTabPagination.adjustedStartIndex(currentStart: 3, activeIndex: 6, capacity: 7, totalCount: 7),
            0
        )

        let startState = DuoModeTabPagination.indicatorState(startIndex: 0, capacity: 4, totalCount: 7)
        XCTAssertFalse(startState.canGoBack)
        XCTAssertTrue(startState.canGoForward)
        XCTAssertEqual(startState.pageIndex, 0)
        XCTAssertEqual(startState.pageCount, 2)

        let endState = DuoModeTabPagination.indicatorState(startIndex: 3, capacity: 4, totalCount: 7)
        XCTAssertTrue(endState.canGoBack)
        XCTAssertFalse(endState.canGoForward)
        XCTAssertEqual(endState.pageIndex, 1)
        XCTAssertEqual(endState.pageCount, 2)

        let fullState = DuoModeTabPagination.indicatorState(startIndex: 0, capacity: 7, totalCount: 7)
        XCTAssertFalse(fullState.canGoBack)
        XCTAssertFalse(fullState.canGoForward)
        XCTAssertEqual(fullState.pageCount, 1)
    }
}
