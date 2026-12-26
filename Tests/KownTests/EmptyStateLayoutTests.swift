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
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 150)
        )
        // 普通 iPhone 横屏议会滚动区大约 166，介绍卡要让位，最后一条提问才不会被输入坞切开。
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 166)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 176)
        )
        XCTAssertEqual(EmptyStateLayout.heroHiddenMaximumHeight, 180)
    }

    /// Duo 外屏横屏议会滚动区大约 216，介绍卡还能留下。边界 180 本身也继续显示介绍卡。
    func testOuterLandscapeViewportKeepsEmptyStateHero() {
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 180)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateHero(availableHeight: 216)
        )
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

    /// Duo 外屏横屏大约 175 到 216，标题会把最后一条提问推进输入坞，要先收起。
    func testOuterLandscapeViewportHidesSamplePromptHeader() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 175)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 216)
        )
    }

    /// 内屏横屏议会的滚动区大约 400，标题收起后，44 点高的场景芯片才能整排停在输入坞上方。
    func testInnerLandscapeViewportHidesSamplePromptHeader() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 309)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 342)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 400)
        )
    }

    /// 外屏竖屏滚动区大约 482，标题继续显示。
    func testOuterPortraitViewportKeepsSamplePromptHeader() {
        XCTAssertFalse(
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 482)
        )
    }

    /// 边界在 430：小于 430 收起标题，430 本身仍显示标题。
    func testSampleHeaderBoundaryAt430() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 429)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesSamplePromptHeader(availableHeight: 430)
        )
        XCTAssertEqual(EmptyStateLayout.sampleHeaderHiddenMaximumHeight, 430)
    }

    /// 高度还是 0 时先保留区块说明，等滚动区测到高度再决定。
    func testZeroHeightKeepsEmptyStateSectionSubtitle() {
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateSectionSubtitle(availableHeight: 0)
        )
    }

    /// Duo 内屏竖屏的滚动区会落到 760 下面。说明行要收起，场景芯片才不会被输入坞切开。
    func testShortViewportHidesEmptyStateSectionSubtitle() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateSectionSubtitle(availableHeight: 669)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateSectionSubtitle(availableHeight: 759)
        )
    }

    /// 滚动区达到 760 时继续显示说明，高窗口首屏放得下。
    func testTallViewportKeepsEmptyStateSectionSubtitle() {
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateSectionSubtitle(availableHeight: 760)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateSectionSubtitle(availableHeight: 951)
        )
    }

    /// 高度还是 0 时先不收介绍卡，等滚动区测到高度再决定。
    func testZeroHeightKeepsFullSplitHero() {
        XCTAssertFalse(
            EmptyStateLayout.usesShortSplitHero(availableHeight: 0, compactChrome: false)
        )
    }

    /// 分栏滚动区落到矮窗口后，介绍卡收成标题行，折行提问下面的场景芯片才能露全。
    func testSplitShortViewportUsesShortHero() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesShortSplitHero(availableHeight: 600, compactChrome: false)
        )
    }

    /// 普通 iPhone 竖屏滚动区大约 541，也要收起介绍说明，快速开始标题才不会被输入坞切开。
    func testCompactChromeUsesShortHeroOnShortViewport() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesShortSplitHero(availableHeight: 541, compactChrome: true) // pragma: allowlist secret
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesShortSplitHero(availableHeight: 600, compactChrome: true) // pragma: allowlist secret
        )
    }

    /// 紧凑壳滚动区达到 760 时，继续用完整介绍卡。
    func testCompactChromeKeepsFullHeroOnTallViewport() {
        XCTAssertFalse(
            EmptyStateLayout.usesShortSplitHero(availableHeight: 760, compactChrome: true) // pragma: allowlist secret
        )
    }

    /// 高窗口继续用完整介绍卡。
    func testTallSplitViewportKeepsFullHero() {
        XCTAssertFalse(
            EmptyStateLayout.usesShortSplitHero(availableHeight: 800, compactChrome: false)
        )
    }

    /// 外屏横屏已经低于最紧排版线，紧凑壳也要收起介绍说明。
    /// 高度还是 0 时先保留快速开始，等滚动区测到高度再决定。
    func testZeroHeightKeepsEmptyStateQuickStart() {
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 0)
        )
    }

    /// 内屏竖屏直接模式大约 513，外屏竖屏大约 482，快速开始都要先收起。
    func testShortViewportHidesEmptyStateQuickStart() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 347)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 513)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateProviderSummary(availableHeight: 482)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateProviderSummary(availableHeight: 541)
        )
    }

    /// 单参数判断仍按紧凑壳高度线。内屏竖屏分栏是否收起，改看带 compactChrome 的判断。
    func testTallerViewportKeepsEmptyStateQuickStart() {
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 520)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 601)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateProviderSummary(availableHeight: 601)
        )
        XCTAssertEqual(EmptyStateLayout.providerSummaryHiddenMaximumHeight, 580)
        XCTAssertEqual(EmptyStateLayout.quickStartHiddenMaximumHeight, 520)
    }

    /// 高度还是 0 时，模型状态卡也先留着，等滚动区测到高度再决定。
    func testZeroHeightKeepsEmptyStateProviderSummary() {
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateProviderSummary(availableHeight: 0)
        )
    }

    func testDenseViewportUsesShortHeroEvenOnCompactChrome() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesShortSplitHero(availableHeight: 466, compactChrome: true) // pragma: allowlist secret
        )
    }

    /// 高度还是 0 时先显示三条提示，等滚动区测到高度再收。
    func testZeroHeightShowsThreeQuickStartTips() {
        XCTAssertEqual(EmptyStateLayout.emptyStateQuickStartTipCount(availableHeight: 0), 3)
    }

    /// 普通 iPhone 和内屏竖屏都只留第一条提示，卡片底边才能离开输入坞。
    func testPhonePortraitShowsTwoQuickStartTips() {
        XCTAssertEqual(EmptyStateLayout.emptyStateQuickStartTipCount(availableHeight: 541), 1)
        XCTAssertEqual(EmptyStateLayout.emptyStateQuickStartTipCount(availableHeight: 601), 1)
        XCTAssertEqual(EmptyStateLayout.quickStartTwoTipMaximumHeight, 700)
    }

    /// 滚动区到 700 以后，三条提示都留下。
    func testTallViewportShowsThreeQuickStartTips() {
        XCTAssertEqual(EmptyStateLayout.emptyStateQuickStartTipCount(availableHeight: 700), 3)
    }

    /// 高度还是 0 时，场景模板和结构化编辑器都先保持原样。
    func testZeroHeightKeepsScenariosAndStructuredEditor() {
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateScenarios(availableHeight: 0)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesCompactStructuredEditor(availableHeight: 0)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 0, compactChrome: false)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateProviderSummary(availableHeight: 0, compactChrome: false)
        )
    }

    /// 外屏横屏辩论滚动区大约 216，场景模板标题会露出来，这时整块收起。
    /// 内屏横屏大约 309，场景芯片还能整排留下。
    func testShortLandscapeHidesScenarios() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateScenarios(availableHeight: 216)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateScenarios(availableHeight: 176)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateScenarios(availableHeight: 280)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateScenarios(availableHeight: 309)
        )
        XCTAssertEqual(EmptyStateLayout.scenarioHiddenMaximumHeight, 280)
    }

    /// 分栏窄列在 601 时收起快速开始和模型状态。普通 iPhone 竖屏 541 仍留下快速开始。
    func testSplitPortraitHidesClippedQuickStartAndProvider() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 601, compactChrome: false)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateProviderSummary(availableHeight: 601, compactChrome: false)
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 541, compactChrome: true) // pragma: allowlist secret
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.hidesEmptyStateProviderSummary(availableHeight: 541, compactChrome: true) // pragma: allowlist secret
        )
        XCTAssertFalse(
            EmptyStateLayout.hidesEmptyStateQuickStart(availableHeight: 640, compactChrome: false)
        )
        XCTAssertEqual(EmptyStateLayout.splitQuickStartHiddenMaximumHeight, 640)
        XCTAssertEqual(EmptyStateLayout.splitProviderSummaryHiddenMaximumHeight, 640)
    }

    /// 外屏横屏结构化滚动区大约 176，编辑器要收紧。内屏横屏大约 309，继续用原来的高度。
    func testShortViewportCompactsStructuredEditor() {
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesCompactStructuredEditor(availableHeight: 176)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesCompactStructuredEditor(availableHeight: 280)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesCompactStructuredEditor(availableHeight: 309)
        )
        XCTAssertEqual(EmptyStateLayout.structuredEditorCompactMaximumHeight, 280)
    }

    /// 普通 iPhone 横屏结构化滚动区大约 126，编辑器要再收一档。Duo 外屏横屏大约 176，继续用紧凑高度。
    func testPhoneLandscapeTightensStructuredEditor() {
        XCTAssertFalse(
            EmptyStateLayout.usesTightStructuredEditor(availableHeight: 0)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesTightStructuredEditor(availableHeight: 126)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesTightStructuredEditor(availableHeight: 150)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesTightStructuredEditor(availableHeight: 176)
        )
        XCTAssertEqual(EmptyStateLayout.structuredEditorTightMaximumHeight, 150)
    }

    /// 竖屏滚动区够高时加高编辑器。内屏横屏大约 309，继续用原来的 120，避免校验行靠近输入坞。
    func testTallViewportRaisesStructuredEditor() {
        XCTAssertFalse(
            EmptyStateLayout.usesTallStructuredEditor(availableHeight: 0)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesTallStructuredEditor(availableHeight: 309)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesTallStructuredEditor(availableHeight: 419)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesTallStructuredEditor(availableHeight: 420)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesTallStructuredEditor(availableHeight: 482)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesTallStructuredEditor(availableHeight: 541)
        )
        XCTAssertEqual(EmptyStateLayout.structuredEditorTallMinimumHeight, 420)
    }

    /// 内屏竖屏窄列要再加高一截。列宽还没测到时先按宽列，避免首帧过高。
    func testNarrowColumnUsesTallerStructuredEditor() {
        XCTAssertFalse(
            EmptyStateLayout.usesNarrowStructuredEditorColumn(columnWidth: 0)
        )
        XCTAssertTrue( // pragma: allowlist secret
            EmptyStateLayout.usesNarrowStructuredEditorColumn(columnWidth: 280)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesNarrowStructuredEditorColumn(columnWidth: 300)
        )
        XCTAssertFalse(
            EmptyStateLayout.usesNarrowStructuredEditorColumn(columnWidth: 342)
        )
        XCTAssertEqual(EmptyStateLayout.structuredEditorNarrowColumnMaximumWidth, 300)
    }
}
