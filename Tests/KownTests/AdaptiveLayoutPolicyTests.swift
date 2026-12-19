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
}
