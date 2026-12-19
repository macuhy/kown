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
}
