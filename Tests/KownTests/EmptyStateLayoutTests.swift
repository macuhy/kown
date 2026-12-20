import XCTest
@testable import Kown

/// 覆盖空会话页矮窗口顺序：只根据可用高度判断，不看设备型号。
final class EmptyStateLayoutTests: XCTestCase {

    /// 高度还是 0 时首帧尚未测到，必须保持原来的高窗口顺序。
    func testZeroHeightKeepsDefaultOrder() {
        XCTAssertFalse(
            EmptyStateLayout.usesShortWindowOrder(availableHeight: 0)
        )
    }

    /// Duo 内屏横屏高度约 669，应把示例提问提前。
    func testInnerLandscapeHeightUsesShortOrder() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesShortWindowOrder(availableHeight: 669)
        )
    }

    /// Duo 内屏竖屏高度约 951，继续用原来的顺序。
    func testInnerPortraitHeightKeepsDefaultOrder() {
        XCTAssertFalse(
            EmptyStateLayout.usesShortWindowOrder(availableHeight: 951)
        )
    }

    /// 边界在 760：小于 760 走矮窗口顺序，760 本身仍保持默认顺序。
    func testBoundaryAt760() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesShortWindowOrder(availableHeight: 759)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesShortWindowOrder(availableHeight: 760)
        )
        XCTAssertEqual(EmptyStateLayout.shortWindowMaximumHeight, 760)
    }

    /// Duo 外屏横屏高度约 466，介绍卡要再收紧，否则示例提问会落到输入坞下面。
    func testOuterLandscapeHeightUsesDenseLayout() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesDenseShortWindow(availableHeight: 466)
        )
    }

    /// Duo 内屏横屏约 669，继续用普通矮窗口排版，不走最紧的介绍卡。
    func testInnerLandscapeHeightDoesNotUseDenseLayout() {
        XCTAssertFalse(
            EmptyStateLayout.usesDenseShortWindow(availableHeight: 669)
        )
    }

    /// 高度还是 0 时先不要收紧，等测到高度再改排版。
    func testZeroHeightDoesNotUseDenseLayout() {
        XCTAssertFalse(
            EmptyStateLayout.usesDenseShortWindow(availableHeight: 0)
        )
    }

    /// 边界在 520：小于 520 收紧，520 本身仍用普通矮窗口排版。
    func testDenseBoundaryAt520() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesDenseShortWindow(availableHeight: 519)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesDenseShortWindow(availableHeight: 520)
        )
        XCTAssertEqual(EmptyStateLayout.denseShortWindowMaximumHeight, 520)
    }

    /// 滚动区矮到放不下介绍卡时，先把介绍卡收起，示例提问才能留在首屏。
    func testShortViewportHidesEmptyStateHero() {
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 0)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 90)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 150)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 176)
        )
        XCTAssertEqual(EmptyStateLayout.heroHiddenMaximumHeight, 150)
    }

    /// 高度还是 0 时先保留「试试这些提问」，等滚动区测到高度再决定。
    func testZeroHeightKeepsSamplePromptHeader() {
        XCTAssertFalse(
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 0)
        )
    }

    /// 普通 iPhone 横屏翻译模式的滚动区大约九十多点，标题要让给两条示例提问。
    func testVeryShortViewportHidesSamplePromptHeader() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 92)
        )
    }

    /// Duo 外屏横屏收起介绍卡后，滚动区仍放得下标题，继续显示「试试这些提问」。
    func testOuterLandscapeViewportKeepsSamplePromptHeader() {
        XCTAssertFalse(
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 150)
        )
    }

    /// 边界在 128：小于 128 收起标题，128 本身仍显示标题。
    func testSampleHeaderBoundaryAt128() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 127)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 128)
        )
        XCTAssertEqual(EmptyStateLayout.sampleHeaderHiddenMaximumHeight, 128)
    }
}
