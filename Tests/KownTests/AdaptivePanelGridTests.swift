import XCTest
import SwiftUI
@testable import Kown

/// 覆盖 AdaptivePanelGrid 列数解析:自动档保持 minColumnWidth,固定档按 220pt 下限封顶。
final class AdaptivePanelGridTests: XCTestCase {
    /// 220pt 下限 + 14pt 间距:500pt 聊天列最多放下 2 列。
    func testMaxColumnsFittingUses220PointFloor() {
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.maxColumnsFitting(width: 500, spacing: 14),
            2
        )
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.maxColumnsFitting(width: 800, spacing: 14),
            3
        )
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.maxColumnsFitting(width: 200, spacing: 14),
            1
        )
        // 宽度尚未测到时先按单列处理,避免算出 0 列。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.maxColumnsFitting(width: 0, spacing: 14),
            1
        )
    }

    /// 自动档继续用 minColumnWidth,不会因为 220pt 下限而多开列。
    func testAutoModeKeepsMinColumnWidthBehavior() { // pragma: allowlist secret
        // (800 + 14) / (540 + 14) = 1.46 → 1 列;若误用 220pt 会算出 3 列。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnCount(
                panelsPerRow: 0,
                measuredWidth: 800,
                minColumnWidth: 540,
                spacing: 14,
                panelCount: 4
            ),
            1
        )
        // 够宽时按 minColumnWidth 开 2 列,再被面板数封顶。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnCount(
                panelsPerRow: 0,
                measuredWidth: 1200,
                minColumnWidth: 540,
                spacing: 14,
                panelCount: 2
            ),
            2
        )
        // 首帧宽度未知时仍先单列。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnCount(
                panelsPerRow: 0,
                measuredWidth: 0,
                minColumnWidth: 540,
                spacing: 14,
                panelCount: 4
            ),
            1
        )
    }

    /// 固定档在 Duo 内屏被侧栏收窄后,不能继续硬塞用户选的列数。
    func testFixedPanelsPerRowIsCappedByMeasuredWidth() {
        // 用户选了 3 列,但 500pt 只够 220pt 下限的 2 列。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnCount(
                panelsPerRow: 3,
                measuredWidth: 500,
                minColumnWidth: 540,
                spacing: 14,
                panelCount: 4
            ),
            2
        )
        // 宽度够放下 3 列时,仍尊重用户固定档。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnCount(
                panelsPerRow: 3,
                measuredWidth: 800,
                minColumnWidth: 540,
                spacing: 14,
                panelCount: 4
            ),
            3
        )
        // 聊天列比单列下限还窄时,固定档也收到 1 列。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnCount(
                panelsPerRow: 2,
                measuredWidth: 180,
                minColumnWidth: 540,
                spacing: 14,
                panelCount: 2
            ),
            1
        )
        // 宽度还没测到时先保留用户档,测到后再封顶。
        // 宽度为 0 时固定档也不能继续用用户的多列:Duo 上测量曾一直报 0,若保留 3 列会把窄聊天列挤扁。先单列,测到宽度后再封顶,与自动档一致。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnCount(
                panelsPerRow: 3,
                measuredWidth: 0,
                minColumnWidth: 540,
                spacing: 14,
                panelCount: 4
            ),
            1
        )
    }
}
