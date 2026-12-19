import XCTest
import SwiftUI
@testable import Kown

/// 覆盖 iPhone Duo 内外屏、普通 iPhone 和大屏横屏的布局判定。
final class AdaptiveLayoutPolicyTests: XCTestCase {

    /// 外屏竖屏 / 普通 iPhone 竖屏：compact × regular，必须走手机单栏。
    func testOuterDisplayPortraitUsesCompactPhoneChrome() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: .compact, vertical: .regular)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: .compact, vertical: .regular)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact)
        )
    }

    /// 外屏横屏 / 普通 iPhone 横屏：两边都是 compact，仍然单栏并堆叠回答。
    func testPhoneLandscapeKeepsCompactChromeAndStackedPanels() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: .compact, vertical: .compact)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: .compact, vertical: .compact)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact)
        )
    }

    /// 内屏任意朝向 / iPad 全屏：regular × regular，打开侧栏并允许回答并排。
    func testInnerDisplayUsesSplitNavigationAndSideBySidePanels() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: .regular, vertical: .regular)
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: .regular, vertical: .regular)
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular)
        )
    }

    /// 大屏手机横屏可能是 regular × compact：宽度够并排回答，但高度不够开侧栏。
    func testRegularWidthCompactHeightDoesNotOpenSidebar() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: .regular, vertical: .compact)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: .regular, vertical: .compact)
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular)
        )
    }

    /// size class 尚未就绪时按窄窗口处理，避免首帧误开分栏。
    func testUnknownSizeClassFallsBackToCompactChrome() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: nil, vertical: nil)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: nil, vertical: .regular)
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: nil)
        )
    }

    /// compact 无论聊天列多宽都堆叠，避免窄窗口被挤扁。
    func testCompactSizeClassStacksRegardlessOfColumnWidth() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact, columnWidth: 0)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact, columnWidth: 360)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact, columnWidth: 700)
        )
    }

    /// Duo 内屏 regular，但侧栏占宽后聊天列大约 360，不够放下两块可读回答，应堆叠。
    func testRegularWidth360StacksResponsePanels() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular, columnWidth: 360)
        )
    }

    /// 聊天列够宽时保持并排。
    func testRegularWidth700DoesNotStackResponsePanels() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular, columnWidth: 700)
        )
    }

    /// regular 且宽度尚未测到时，不能只因为宽度未知就堆叠。
    func testRegularUnknownWidthDoesNotStackResponsePanels() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular, columnWidth: 0)
        )
    }

    /// Duo 内屏宽度（约 669 / 951）即使已经分栏，也不够同时放下侧栏、对话和 Artifacts inspector。
    func testDuoLikeWidthsKeepArtifactsAsSheet() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesArtifactInspector(
                usesSplitNavigation: true, // pragma: allowlist secret
                availableWidth: 669
            )
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesArtifactInspector(
                usesSplitNavigation: true, // pragma: allowlist secret
                availableWidth: 951
            )
        )
    }

    /// 够宽的 iPad / 大窗口（1180）在分栏打开后才把 Artifacts 做成 inspector。
    func testWideIPadWidthUsesArtifactInspector() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesArtifactInspector(
                usesSplitNavigation: true, // pragma: allowlist secret
                availableWidth: 1180
            )
        )
    }

    /// 未开分栏时即使窗口很宽，Artifacts 也继续走 sheet，和紧凑手机壳一致。
    func testArtifactInspectorRequiresSplitNavigation() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesArtifactInspector(
                usesSplitNavigation: false,
                availableWidth: 1180
            )
        )
    }

    /// 内屏竖屏宽度不够系统并排时，改用手动并排；横屏够宽则继续用系统分栏。
    func testNarrowSplitWindowUsesManualColumns() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesManualSplitColumns(usesSplitNavigation: true, availableWidth: 669) // pragma: allowlist secret
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesManualSplitColumns(usesSplitNavigation: true, availableWidth: 0) // pragma: allowlist secret
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesManualSplitColumns(usesSplitNavigation: true, availableWidth: 951) // pragma: allowlist secret
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesManualSplitColumns(usesSplitNavigation: false, availableWidth: 669)
        )
    }

    /// Duo 外屏扣掉右侧状态区后，模式图标行可能放不下，这时应改成横向滚动。
    func testNarrowModeBarScrollsInsteadOfClipping() {
        XCTAssertTrue( // pragma: allowlist secret
            ModeTabBarLayout.needsHorizontalScroll(availableWidth: 280)
        )
        XCTAssertFalse(
            ModeTabBarLayout.needsHorizontalScroll(availableWidth: 430)
        )
        XCTAssertFalse(
            ModeTabBarLayout.needsHorizontalScroll(availableWidth: 0)
        )
    }

    /// Duo 内屏横屏高度约 669，闪屏标志要缩小，普通手机竖屏保持原来的大图上限。
    func testLaunchSplashShrinksOnShortDuoInnerLandscape() {
        let innerLandscape = LaunchSplashLayout.logoWidth(in: CGSize(width: 951, height: 669))
        let phonePortrait = LaunchSplashLayout.logoWidth(in: CGSize(width: 393, height: 852))
        XCTAssertLessThan(innerLandscape, 280)
        XCTAssertEqual(phonePortrait, 393 * 0.86, accuracy: 0.1)
        XCTAssertTrue( // pragma: allowlist secret
            LaunchSplashLayout.usesCompactMetrics(height: 669)
        )
        XCTAssertFalse(
            LaunchSplashLayout.usesCompactMetrics(height: 852)
        )
    }
}
