import XCTest
import SwiftUI
@testable import Kown

/// 覆盖 iPhone Duo 外屏（5.4" 紧凑单列）与内屏（7.6" 展开双列 + 中央折痕呼吸间距）
/// 在多模型面板网格与各对话模式下的布局策略。
final class DuoPanelGridUITests: XCTestCase {

    // MARK: - Round 05/20: AdaptivePanelGrid 双列并排与折痕间距

    /// iPhone Duo 7.6" 内屏（560–900pt 区间，覆盖竖屏 626/669pt 与横屏 760/890pt）自动展开为 2 列并排。
    func testDuoInnerScreenAutoUpgradesToTwoColumns() {
        for width: CGFloat in [560, 626, 669, 760, 840, 890] {
            let metrics = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
                panelsPerRow: 0,
                measuredWidth: width,
                minColumnWidth: 540,
                dualColumnThreshold: AdaptivePanelGrid<EmptyView>.duoDualColumnMinWidth,
                spacing: 14,
                panelCount: 2
            )
            XCTAssertEqual(metrics.columnCount, 2, "Duo 内屏宽度 \(width) 应自动进入 2 列并排")
            XCTAssertTrue(metrics.usesDualColumnCreaseGutter, "宽度 \(width) 双列应启用中央折痕呼吸间距")
            XCTAssertGreaterThanOrEqual(metrics.columnSpacing, 20, "双列中央折痕间距应至少 20pt")
            XCTAssertGreaterThanOrEqual(
                metrics.estimatedColumnWidth,
                AdaptivePanelGrid<EmptyView>.panelMinimumWidth,
                "宽度 \(width) 双列每列仍需不低于 220pt 下限"
            )
        }
    }

    /// 外屏（~466pt）或窄分栏（< 560pt）在自动档保持单列，避免卡片被挤扁。
    func testDuoOuterAndNarrowSplitStaySingleColumn() {
        for width: CGFloat in [0, 320, 390, 466, 510, 559] {
            let metrics = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
                panelsPerRow: 0,
                measuredWidth: width,
                minColumnWidth: 540,
                dualColumnThreshold: AdaptivePanelGrid<EmptyView>.duoDualColumnMinWidth,
                spacing: 14,
                panelCount: 3
            )
            XCTAssertEqual(metrics.columnCount, 1, "窄宽 \(width) 自动档应保持单列")
            XCTAssertEqual(metrics.columnSpacing, 14, "单列模式不应放大列间距")
            XCTAssertFalse(metrics.usesDualColumnCreaseGutter)
        }
    }

    /// 桌面端宽屏仍保持既有舒适列宽（1200pt 为 2 列，1680pt 为 3 列），且 560–1200pt 单调不回退。
    func testDesktopWideScreenPreservesComfortAndMonotonicity() {
        // 中间过渡带 950pt / 1050pt 保持 2 列，不会在 900→1094 之间回落到 1 列。
        for width: CGFloat in [900, 951, 1050, 1200] {
            let metrics = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
                panelsPerRow: 0,
                measuredWidth: width,
                minColumnWidth: 540,
                dualColumnThreshold: AdaptivePanelGrid<EmptyView>.duoDualColumnMinWidth,
                spacing: 14,
                panelCount: 4
            )
            XCTAssertEqual(metrics.columnCount, 2, "宽度 \(width) 应稳定保持 2 列")
        }

        // 桌面超宽屏按 minColumnWidth=540 升至 3 列，列间距回归基础 14pt（无双列中央折痕）。
        let ultrawide = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
            panelsPerRow: 0,
            measuredWidth: 1680,
            minColumnWidth: 540,
            dualColumnThreshold: AdaptivePanelGrid<EmptyView>.duoDualColumnMinWidth,
            spacing: 14,
            panelCount: 4
        )
        XCTAssertEqual(ultrawide.columnCount, 3)
        XCTAssertEqual(ultrawide.columnSpacing, 14)
        XCTAssertFalse(ultrawide.usesDualColumnCreaseGutter)
    }

    /// Compare（540pt 阈值）与 Structured（520pt 阈值）在对应 Duo 宽度下即可进入双列。
    func testModeSpecificDualColumnThresholds() {
        let compare = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
            panelsPerRow: 0,
            measuredWidth: 544,
            minColumnWidth: 520,
            dualColumnThreshold: 540,
            spacing: 14,
            panelCount: 2
        )
        XCTAssertEqual(compare.columnCount, 2)
        XCTAssertEqual(compare.columnSpacing, 20)

        let structured = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
            panelsPerRow: 0,
            measuredWidth: 524,
            minColumnWidth: 460,
            dualColumnThreshold: 520,
            spacing: 14,
            panelCount: 2
        )
        XCTAssertEqual(structured.columnCount, 2)
        XCTAssertEqual(structured.columnSpacing, 20)
    }

    /// 只有 1 个面板时即使在 Duo 内屏宽幅也收束为 1 列占满整宽；固定 1 列设置同样被尊重。
    func testSinglePanelAndFixedOneColumnAreRespected() {
        let singlePanel = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
            panelsPerRow: 0,
            measuredWidth: 800,
            minColumnWidth: 540,
            dualColumnThreshold: 560,
            spacing: 14,
            panelCount: 1
        )
        XCTAssertEqual(singlePanel.columnCount, 1)
        XCTAssertEqual(singlePanel.estimatedColumnWidth, 800, accuracy: 0.5)

        let fixedOne = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
            panelsPerRow: 1,
            measuredWidth: 800,
            minColumnWidth: 540,
            dualColumnThreshold: 560,
            spacing: 14,
            panelCount: 4
        )
        XCTAssertEqual(fixedOne.columnCount, 1)
    }

    /// 中央折痕呼吸间距分档验证：560pt → 20pt，626pt → 22pt，760/890pt → 24pt。
    func testDualColumnCreaseGutterTiers() {
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnSpacing(columnCount: 2, measuredWidth: 560, baseSpacing: 14),
            20
        )
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnSpacing(columnCount: 2, measuredWidth: 626, baseSpacing: 14),
            22
        )
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnSpacing(columnCount: 2, measuredWidth: 760, baseSpacing: 14),
            24
        )
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnSpacing(columnCount: 2, measuredWidth: 890, baseSpacing: 14),
            24
        )
        // 极窄固定双列（456pt）时，折痕间距自动收缩以守住 220pt 单列下限。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.resolvedColumnSpacing(columnCount: 2, measuredWidth: 456, baseSpacing: 14),
            14
        )
    }

    // MARK: - Round 06/20: Compare / Council 折叠摘要胶囊与综合裁决卡辅助

    /// 折叠态摘要胶囊应准确拼装模型数、附图数与综合/裁决标签。
    func testTurnFoldSummaryMetaFormatting() {
        XCTAssertEqual(
            TurnFold.summaryMeta(panelCount: 2, imageCount: 0, badge: "已裁决"),
            "2 模型 · 已裁决"
        )
        XCTAssertEqual(
            TurnFold.summaryMeta(panelCount: 3, imageCount: 2, badge: "主席综合"),
            "3 模型 · 2 附图 · 主席综合"
        )
        XCTAssertEqual(
            TurnFold.summaryMeta(panelCount: 4, imageCount: 0, badge: nil),
            "4 模型"
        )
        XCTAssertEqual(
            TurnFold.summaryMeta(panelCount: 0, imageCount: 1, badge: nil),
            "1 附图"
        )
    }

    // MARK: - Round 07/20: Debate / Tournament / Structured 多轮竞技视图策略

    /// Debate 轮次阶段标签按轮次区分立论、反驳与终局修正。
    func testDebateRoundPhaseTags() {
        XCTAssertEqual(DebateTurnsView.phaseTag(for: 1), "正反立论")
        XCTAssertEqual(DebateTurnsView.phaseTag(for: 2), "交锋反驳")
        XCTAssertEqual(DebateTurnsView.phaseTag(for: 3), "终局修正")
    }

    /// Tournament 对阵卡片在 Duo 内屏宽幅且多场对决时启用 2 列网格，外屏单列或决赛单场保持全宽。
    func testTournamentBracketTwoColumnGridPolicy() {
        // Duo 内屏（626 / 890pt）且至少 2 场对决 → 双列赛程网格。
        XCTAssertTrue(TournamentTurnsView.usesTwoColumnBracketGrid(matchCount: 2, availableWidth: 626, stacksVertically: false))
        XCTAssertTrue(TournamentTurnsView.usesTwoColumnBracketGrid(matchCount: 4, availableWidth: 890, stacksVertically: false))
        // 决赛只有 1 场对决 → 保持全宽居中感。
        XCTAssertFalse(TournamentTurnsView.usesTwoColumnBracketGrid(matchCount: 1, availableWidth: 890, stacksVertically: false))
        // Duo 外屏单列堆叠或窄分栏 → 单列展示，避免挤压。
        XCTAssertFalse(TournamentTurnsView.usesTwoColumnBracketGrid(matchCount: 2, availableWidth: 466, stacksVertically: true))
        XCTAssertFalse(TournamentTurnsView.usesTwoColumnBracketGrid(matchCount: 2, availableWidth: 540, stacksVertically: false))
    }

    // MARK: - Round 08/20: AnswerFooterBar 与双列窄卡底部操作区触控策略

    /// Duo 内屏双列窄面板（~280–360pt）识别为 dualColumnNarrow，独立 Sources 行并收短重答标题。
    func testAnswerFooterDensityForDuoNarrowDualColumn() {
        for panelWidth: CGFloat in [270, 302, 323.5, 360] {
            let density = AnswerFooterLayout.density(
                panelColumnWidth: panelWidth,
                chatColumnWidth: 669,
                isCompactEnvironment: false
            )
            XCTAssertEqual(density, .dualColumnNarrow, "双列窄卡宽度 \(panelWidth) 应命中 dualColumnNarrow")
            XCTAssertTrue(AnswerFooterLayout.separatesSourcesRow(for: density))
            XCTAssertEqual(AnswerFooterLayout.regenerateTitle(for: density), "重答")
            XCTAssertEqual(AnswerFooterLayout.horizontalSpacing(for: density), 6)
        }
    }

    /// Duo 外屏紧凑单列与桌面宽屏分别命中 compactOuter / regular，且保持完整操作标题。
    func testAnswerFooterDensityForOuterScreenAndDesktop() {
        let outer = AnswerFooterLayout.density(
            panelColumnWidth: 0,
            chatColumnWidth: 420,
            isCompactEnvironment: true
        )
        XCTAssertEqual(outer, .compactOuter)
        XCTAssertFalse(AnswerFooterLayout.separatesSourcesRow(for: outer))
        XCTAssertEqual(AnswerFooterLayout.regenerateTitle(for: outer), "换模型")

        let desktop = AnswerFooterLayout.density(
            panelColumnWidth: 580,
            chatColumnWidth: 1200,
            isCompactEnvironment: false
        )
        XCTAssertEqual(desktop, .regular)
        XCTAssertFalse(AnswerFooterLayout.separatesSourcesRow(for: desktop))
        XCTAssertEqual(AnswerFooterLayout.regenerateTitle(for: desktop), "换模型")
    }

    /// 触控最小尺寸保证：iOS（touchHeight = 44）下所有操作胶囊最小宽度 ≥44pt；macOS（nil）保持紧凑。
    func testAnswerFooterTouchTargetMinimums() {
        XCTAssertEqual(
            AnswerFooterLayout.chipMinimumWidth(for: .dualColumnNarrow, touchHeight: 44),
            44
        )
        XCTAssertEqual(
            AnswerFooterLayout.chipMinimumWidth(for: .compactOuter, touchHeight: 44),
            44
        )
        XCTAssertEqual(
            AnswerFooterLayout.chipMinimumWidth(for: .dualColumnNarrow, touchHeight: 36),
            44
        )
        XCTAssertNil(
            AnswerFooterLayout.chipMinimumWidth(for: .regular, touchHeight: nil)
        )
    }
}
