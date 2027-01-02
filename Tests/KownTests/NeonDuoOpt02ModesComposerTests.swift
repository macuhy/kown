import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// Neon 第 02/05 路回归与能力验证单测：
/// 覆盖 Markdown 窄列感知/流式前缀冻结/缓存隔离、SyntaxHighlighter 空分组修复、
/// 5 大模式与分析卡折痕双栏、并发思考尾窗策略、双拇指输入坞与外屏键盘拓宽、附属弹窗及 Direct/Translate 布局策略。
@MainActor
final class NeonDuoOpt02ModesComposerTests: XCTestCase {

    // MARK: - 夹具

    private var outerCompactContext: iPhoneDuoLayoutContext {
        iPhoneDuoLayoutContext(
            posture: .outerCompact,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.outerLogicalSize,
            isSimulatedPreview: false
        )
    }

    private var innerLandscapeBookContext: iPhoneDuoLayoutContext {
        iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize, // 951×669, vertical hinge
            isSimulatedPreview: false
        )
    }

    private var innerPortraitRotatedContext: iPhoneDuoLayoutContext {
        iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize, // 669×951, horizontal hinge
            isSimulatedPreview: false
        )
    }

    private var desktopWideContext: iPhoneDuoLayoutContext {
        .defaultDesktop
    }

    // MARK: - 1. MarkdownText panelColumnWidth 窄列感知 & 代码顶栏精简

    func testMarkdownLayoutMetricsPrioritizesPanelColumnWidthOverChatColumnWidth() {
        // 7.6" 书本展开双列单卡：chatColumnWidth=879 且 regular，但 panelColumnWidth=360 < 420 -> 必须判定为窄列
        XCTAssertEqual(
            MarkdownLayoutMetrics.effectiveColumnWidth(panelColumnWidth: 360, chatColumnWidth: 879),
            360
        )
        XCTAssertTrue(
            MarkdownLayoutMetrics.isNarrowColumn(
                panelColumnWidth: 360,
                chatColumnWidth: 879,
                horizontalSizeClass: .regular
            )
        )

        // 非网格（panelColumnWidth=0）回退到 chatColumnWidth
        XCTAssertEqual(
            MarkdownLayoutMetrics.effectiveColumnWidth(panelColumnWidth: 0, chatColumnWidth: 879),
            879
        )
        XCTAssertFalse(
            MarkdownLayoutMetrics.isNarrowColumn(
                panelColumnWidth: 0,
                chatColumnWidth: 879,
                horizontalSizeClass: .regular
            )
        )

        // 窄卡多按钮自动图标化 & 复制文案缩短
        XCTAssertTrue(MarkdownLayoutMetrics.usesCompactCodeHeaderButtons(isNarrow: true, actionButtonCount: 2))
        XCTAssertFalse(MarkdownLayoutMetrics.usesCompactCodeHeaderButtons(isNarrow: true, actionButtonCount: 1))
        XCTAssertFalse(MarkdownLayoutMetrics.usesCompactCodeHeaderButtons(isNarrow: false, actionButtonCount: 3))
        XCTAssertEqual(MarkdownLayoutMetrics.codeCopyTitle(copied: false, isFormula: true, isCompact: true), "复制")
        XCTAssertEqual(MarkdownLayoutMetrics.codeCopyTitle(copied: false, isFormula: true, isCompact: false), "复制公式")
        XCTAssertEqual(MarkdownLayoutMetrics.codeCopyTitle(copied: true, isFormula: true, isCompact: true), "已复制")
    }

    // MARK: - 2. 流式 Markdown 前缀块冻结切分与缓存隔离

    func testStreamingMarkdownPrefixSplitFreezesCompletedBlocksAndProtectsOpenFences() {
        // 无空行时不切分
        let singlePara = "正在流式生成的单段正文"
        let s0 = MD.splitStreamingPrefix(singlePara)
        XCTAssertEqual(s0.frozenPrefix, "")
        XCTAssertEqual(s0.activeTail, singlePara)

        // 已闭合段落 + 已闭合代码块后遇到 \n\n -> 冻结稳定前缀，尾部仅保留增长段落
        let completedAndTail = """
        第一段总结。

        ```swift
        let x = 42
        ```

        正在流式生成的最后一段…
        """
        let s1 = MD.splitStreamingPrefix(completedAndTail)
        XCTAssertTrue(s1.frozenPrefix.contains("第一段总结。"))
        XCTAssertTrue(s1.frozenPrefix.contains("let x = 42"))
        XCTAssertEqual(s1.activeTail, "正在流式生成的最后一段…")

        // 未闭合代码围栏内含 \n\n -> 绝不在围栏内部切裂，保持整个未闭合块留在 activeTail
        let openFence = """
        前置已完成段落。

        ```python
        def foo():
            x = 1

            return x
        """
        let s2 = MD.splitStreamingPrefix(openFence)
        XCTAssertEqual(s2.frozenPrefix, "前置已完成段落。")
        XCTAssertTrue(s2.activeTail.hasPrefix("```python"))
        XCTAssertTrue(s2.activeTail.contains("return x"))

        // 未闭合 $$ 公式块含 \n\n -> 不在公式块内切分
        let openMath = "说明段落。\n\n$$\na + b\n\n= c"
        let s3 = MD.splitStreamingPrefix(openMath)
        XCTAssertEqual(s3.frozenPrefix, "说明段落。")
        XCTAssertTrue(s3.activeTail.hasPrefix("$$"))
    }

    func testStreamingMarkdownSkipsGlobalMemoPollution() {
        MD.resetMemoCachesForTesting()
        XCTAssertEqual(MD.blockExtrasMemoCountForTesting, 0)
        XCTAssertEqual(MD.linkifiedMarkdownMemoCountForTesting, 0)

        // 流式态 cacheResult: false 不写入全局缓存表
        let streamingSample = "流式前缀 https://example.com/streaming-chunk"
        let linkedStreaming = MD.linkifiedMarkdownCached(streamingSample, cacheResult: false)
        XCTAssertTrue(linkedStreaming.contains("[https://example.com/streaming-chunk]"))
        XCTAssertEqual(MD.blockExtrasMemoCountForTesting, 0)
        XCTAssertEqual(MD.linkifiedMarkdownMemoCountForTesting, 0)

        // 静态完成态 cacheResult: true 正常写入缓存
        _ = MD.linkifiedMarkdownCached("历史稳定卡 https://example.com/static", cacheResult: true)
        XCTAssertGreaterThan(MD.blockExtrasMemoCountForTesting, 0)
        XCTAssertGreaterThan(MD.linkifiedMarkdownMemoCountForTesting, 0)
    }

    // MARK: - 3. SyntaxHighlighter 空分组正则修复与性能保护

    func testSyntaxHighlighterUnknownLanguageNeverEmitsEmptyCaptureGroupAndHighlightsFast() {
        for lang in [nil, "", "sql", "unknown_lang_xyz"] as [String?] {
            let pattern = SyntaxHighlighter.compiledPattern(forLanguage: lang) ?? ""
            XCTAssertFalse(pattern.isEmpty)
            XCTAssertFalse(pattern.contains("|()"), "未知/无关键字语言 \(lang ?? "nil") 绝不可追加空捕获组 ()")
            XCTAssertFalse(pattern.hasSuffix("()"))
        }

        // 5,000 字未知语言代码块应快速完成高亮且不丢字
        let line = "SELECT user_id, 'hello' AS greeting, 42 AS answer FROM orders -- comment\n"
        let bigSQL = String(repeating: line, count: 75) // ~5,475 chars
        let start = CFAbsoluteTimeGetCurrent()
        let attributed = SyntaxHighlighter.highlight(bigSQL, language: "sql")
        let elapsed = CFAbsoluteTimeGetCurrent() - start

        XCTAssertEqual(String(attributed.characters), bigSQL)
        XCTAssertLessThan(elapsed, 1.0, "未知语言 5000+ 字高亮不应退化为 O(N²) 卡顿，实际耗时 \(elapsed)s")
    }

    // MARK: - 4. Tournament & Debate 折痕适配与收敛缓存

    func testTournamentBracketLayoutRespectsHorizontalVsVerticalHinge() {
        // 669×951 横向折痕旋转态：不进 2 列强行堆叠
        XCTAssertFalse(
            TournamentTurnsView.usesTwoColumnBracketGrid(
                matchCount: 2,
                availableWidth: 597,
                stacksVertically: false,
                duoContext: innerPortraitRotatedContext
            )
        )
        // 951×669 书本展开态：允许 2 列折痕网格
        XCTAssertTrue(
            TournamentTurnsView.usesTwoColumnBracketGrid(
                matchCount: 2,
                availableWidth: 860,
                stacksVertically: false,
                duoContext: innerLandscapeBookContext
            )
        )
        // 决赛单场选手左右沿 24pt 折痕分栏 + 冠军横幅对称双翼
        XCTAssertTrue(
            TournamentTurnsView.usesHingeSplitParticipants(
                duoContext: innerLandscapeBookContext,
                availableWidth: 860,
                preferStacked: false
            )
        )
        XCTAssertFalse(
            TournamentTurnsView.usesHingeSplitParticipants(
                duoContext: outerCompactContext,
                availableWidth: 382,
                preferStacked: false
            )
        )
        XCTAssertTrue(
            TournamentTurnsView.usesSplitChampionBanner(
                duoContext: innerLandscapeBookContext,
                availableWidth: 860
            )
        )
        XCTAssertFalse(
            TournamentTurnsView.usesSplitChampionBanner(
                duoContext: innerPortraitRotatedContext,
                availableWidth: 669
            )
        )
    }

    func testDebateSteeringTitleAndConvergenceAnalyzerMemoization() {
        XCTAssertEqual(DebateTurnsView.steeringHeaderTitle(isCompact: true), "主持人引导下一轮")
        XCTAssertEqual(DebateTurnsView.steeringHeaderTitle(isCompact: false), "主持人追问 / 焦点引导")

        DebateConvergenceAnalyzer.resetConvergenceCacheForTesting()
        let p1 = UUID().uuidString
        let p2 = UUID().uuidString
        let r1 = DebateRound(
            index: 1,
            title: "立论",
            responses: [p1: "采用缓存与限流方案降低延迟并提升稳定性", p2: "建议采用缓存与限流策略保障系统稳定"],
            errors: [:],
            panelOrder: [p1, p2]
        )
        let r2 = DebateRound(
            index: 2,
            title: "反驳",
            responses: [p1: "同意缓存与限流方案，同时补充监控告警", p2: "共识采用缓存与限流方案并加上监控告警"],
            errors: [:],
            panelOrder: [p1, p2]
        )

        let first = DebateConvergenceAnalyzer.analyzeCached(rounds: [r1, r2])
        XCTAssertEqual(DebateConvergenceAnalyzer.convergenceCacheCountForTesting, 1)
        let second = DebateConvergenceAnalyzer.analyzeCached(rounds: [r1, r2])
        XCTAssertEqual(DebateConvergenceAnalyzer.convergenceCacheCountForTesting, 1, "相同轮次应命中记忆化缓存")
        XCTAssertEqual(first.count, second.count)
        XCTAssertEqual(first.first?.overlapPercentage, second.first?.overlapPercentage)

        // 修改内容后应产生新缓存条目
        let r2Modified = DebateRound(
            index: 2,
            title: "反驳",
            responses: [p1: "完全改用异步队列与批量落盘架构", p2: "改用流式事件总线处理高并发"],
            errors: [:],
            panelOrder: [p1, p2]
        )
        _ = DebateConvergenceAnalyzer.analyzeCached(rounds: [r1, r2Modified])
        XCTAssertEqual(DebateConvergenceAnalyzer.convergenceCacheCountForTesting, 2)
    }

    // MARK: - 5. Structured / Vote / Consensus / Radar / Relay 布局策略

    func testStructuredSchemaDefaultCollapseAndFieldFirstMatrixPolicy() {
        XCTAssertFalse(StructuredTurnsView.shouldCollapseSchemaByDefault(turnCount: 0))
        XCTAssertTrue(StructuredTurnsView.shouldCollapseSchemaByDefault(turnCount: 1))
        XCTAssertTrue(StructuredTurnsView.shouldCollapseSchemaByDefault(turnCount: 5))

        XCTAssertTrue(StructuredTurnsView.usesFieldFirstCardLayout(columnWidth: 338, horizontalSizeClass: .compact))
        XCTAssertTrue(StructuredTurnsView.usesFieldFirstCardLayout(columnWidth: 420, horizontalSizeClass: .regular))
        XCTAssertFalse(StructuredTurnsView.usesFieldFirstCardLayout(columnWidth: 680, horizontalSizeClass: .regular))
    }

    func testVoteResultsCardTwoByTwoAndHingeRankingPolicy() {
        XCTAssertTrue(VoteResultsCard.usesTwoByTwoDimensionGrid(columnWidth: 338, horizontalSizeClass: .compact))
        XCTAssertTrue(VoteResultsCard.usesTwoByTwoDimensionGrid(columnWidth: 390, horizontalSizeClass: .regular))
        XCTAssertFalse(VoteResultsCard.usesTwoByTwoDimensionGrid(columnWidth: 520, horizontalSizeClass: .regular))

        XCTAssertTrue(VoteResultsCard.usesTwoColumnRankingGrid(duoContext: innerLandscapeBookContext, itemCount: 3))
        XCTAssertFalse(VoteResultsCard.usesTwoColumnRankingGrid(duoContext: innerLandscapeBookContext, itemCount: 1))
        XCTAssertFalse(VoteResultsCard.usesTwoColumnRankingGrid(duoContext: outerCompactContext, itemCount: 4))
    }

    func testConsensusRadarAndRelayHingeSplitPolicies() {
        XCTAssertTrue(
            ConsensusPanel.usesHingeTwoColumnLayout(
                duoContext: innerLandscapeBookContext,
                hasAgreements: true,
                hasDisagreements: true,
                availableWidth: 860
            )
        )
        XCTAssertFalse(
            ConsensusPanel.usesHingeTwoColumnLayout(
                duoContext: innerLandscapeBookContext,
                hasAgreements: true,
                hasDisagreements: false,
                availableWidth: 860
            )
        )
        XCTAssertFalse(
            ConsensusPanel.usesHingeTwoColumnLayout(
                duoContext: innerPortraitRotatedContext,
                hasAgreements: true,
                hasDisagreements: true,
                availableWidth: 669
            )
        )

        XCTAssertTrue(DisagreementRadarView.usesTwoColumnRadarGrid(duoContext: innerLandscapeBookContext, pointCount: 2))
        XCTAssertFalse(DisagreementRadarView.usesTwoColumnRadarGrid(duoContext: innerLandscapeBookContext, pointCount: 1))
        XCTAssertFalse(DisagreementRadarView.usesTwoColumnRadarGrid(duoContext: outerCompactContext, pointCount: 4))

        XCTAssertTrue(
            RelayStagesView.usesHingeSplitLayout(
                duoContext: innerLandscapeBookContext,
                stageCount: 3,
                hasFinalStage: true,
                availableWidth: 860
            )
        )
        XCTAssertFalse(
            RelayStagesView.usesHingeSplitLayout(
                duoContext: outerCompactContext,
                stageCount: 3,
                hasFinalStage: true,
                availableWidth: 382
            )
        )
    }

    // MARK: - 6. 并发深度思考尾窗策略（ReasoningDisplayPolicy）

    func testReasoningDisplayPolicyUsesLiveTickerForConcurrentAndShortLandscape() {
        // 多模型双列窄卡（panelColumnWidth = 370 < 500）-> 实时尾窗，零嵌套 ScrollView
        XCTAssertEqual(
            ReasoningDisplayPolicy.resolve(
                isThinkingActive: true,
                userExpanded: nil,
                panelColumnWidth: 370,
                viewportHeight: 669
            ),
            .liveTicker(maxLines: 4)
        )

        // 5.4" 外屏横屏矮窗（viewportHeight = 466 < 520）-> 实时尾窗
        XCTAssertEqual(
            ReasoningDisplayPolicy.resolve(
                isThinkingActive: true,
                userExpanded: nil,
                panelColumnWidth: 0,
                viewportHeight: 466
            ),
            .liveTicker(maxLines: 4)
        )

        // 单模型正常竖屏/宽屏（panelColumnWidth = 0, viewportHeight = 800）-> 自动展开并动态封顶高度
        XCTAssertEqual(
            ReasoningDisplayPolicy.resolve(
                isThinkingActive: true,
                userExpanded: nil,
                panelColumnWidth: 0,
                viewportHeight: 800,
                concurrentPanelCount: 1,
                isNarrow: false
            ),
            .expandedScrollable(maxHeight: 240)
        )

        // 用户主动点击展开全文 -> 尊重用户覆盖
        XCTAssertEqual(
            ReasoningDisplayPolicy.resolve(
                isThinkingActive: true,
                userExpanded: true,
                panelColumnWidth: 370,
                viewportHeight: 669,
                isNarrow: true
            ),
            .expandedScrollable(maxHeight: 200)
        )

        // 思考结束后默认折叠
        XCTAssertEqual(
            ReasoningDisplayPolicy.resolve(
                isThinkingActive: false,
                userExpanded: nil,
                panelColumnWidth: 370,
                viewportHeight: 669
            ),
            .collapsed
        )

        // 尾窗抽取仅保留最后 N 行非空文本
        let rawReasoning = "步骤 1\n\n步骤 2\n步骤 3\n步骤 4\n   \n步骤 5\n步骤 6"
        XCTAssertEqual(
            ReasoningDisplayPolicy.liveTailExcerpt(from: rawReasoning, maxLines: 3),
            "步骤 4\n步骤 5\n步骤 6"
        )
    }

    // MARK: - 7. 双拇指折痕分翼输入坞、外屏软键盘拓宽与 44pt 矮横屏热区

    func testDuoComposerSplitThumbToolbarAndOuterKeyboardMicMigration() {
        // 7.6" 书本展开且未收紧为 compactToolRow -> 启用左右双拇指折痕分翼工具栏
        XCTAssertTrue(
            DuoComposerDockMetrics.usesSplitThumbToolBar(
                duoContext: innerLandscapeBookContext,
                usesCompactToolRow: false,
                measuredShellWidth: 760
            )
        )
        XCTAssertFalse(
            DuoComposerDockMetrics.usesSplitThumbToolBar(
                duoContext: innerPortraitRotatedContext,
                usesCompactToolRow: false,
                measuredShellWidth: 669
            )
        )
        XCTAssertFalse(
            DuoComposerDockMetrics.usesSplitThumbToolBar(
                duoContext: innerLandscapeBookContext,
                usesCompactToolRow: true,
                measuredShellWidth: 760
            )
        )

        // 5.4" 外屏竖屏软键盘弹起 -> 将听写键迁入键盘工具栏，拓宽输入区
        XCTAssertTrue(
            DuoComposerDockMetrics.movesMicToKeyboardToolbar(isKeyboardCompact: true, mode: .outerCompact)
        )
        XCTAssertFalse(
            DuoComposerDockMetrics.movesMicToKeyboardToolbar(isKeyboardCompact: false, mode: .outerCompact)
        )
        XCTAssertFalse(
            DuoComposerDockMetrics.movesMicToKeyboardToolbar(isKeyboardCompact: true, mode: .innerExpanded)
        )

        // 0.5pt 几何容差过滤亚像素抖动
        XCTAssertFalse(DuoComposerDockMetrics.shouldUpdateMeasuredWidth(previous: 466.0, next: 466.3))
        XCTAssertTrue(DuoComposerDockMetrics.shouldUpdateMeasuredWidth(previous: 466.0, next: 466.6))
        XCTAssertFalse(DuoComposerDockMetrics.shouldUpdateMeasuredWidth(previous: 466.0, next: .nan))

        // 外屏横屏（678×466）快捷操作按钮热区严格恢复至 44pt
        XCTAssertEqual(ActiveProviderBarLayout.actionHitTargetHeight(for: .outerShortLandscape), 44)
        XCTAssertEqual(ActiveProviderBarLayout.actionVisualCapsuleHeight(for: .outerShortLandscape), 30)
    }

    // MARK: - 8. 附属弹窗与专业工具卡策略

    func testAccessorySheetsAndToolCardPolicies() {
        // QuoteReplySheet 按段落快选
        let paragraphs = QuoteReplySheet.quickParagraphs(from: "第一段结论。\n\n第二段论证。\n\n第三段建议。")
        XCTAssertEqual(paragraphs, ["第一段结论。", "第二段论证。", "第三段建议。"])

        // MiniAppFormLauncherView 7.6" 书本展开左表单右预览分栏
        XCTAssertTrue(MiniAppFormLauncherView.usesHingeSplitPreview(duoContext: innerLandscapeBookContext))
        XCTAssertFalse(MiniAppFormLauncherView.usesHingeSplitPreview(duoContext: outerCompactContext))

        // SourcesChip 外屏走 Sheet，内屏与桌面走 Popover
        XCTAssertTrue(SourcesChip.usesSheetPresentation(duoContext: outerCompactContext))
        XCTAssertFalse(SourcesChip.usesSheetPresentation(duoContext: innerLandscapeBookContext))
        XCTAssertFalse(SourcesChip.usesSheetPresentation(duoContext: desktopWideContext))

        // AgentStepsView 历史已完成态或 >4 步默认折叠；≤4 步运行中展开
        let doneSteps = [
            ToolStep(id: "d1", round: 0, toolName: "web_search", argsSummary: "q", status: .done),
            ToolStep(id: "d2", round: 0, toolName: "read_url", argsSummary: "u", status: .done)
        ]
        XCTAssertTrue(AgentStepsView.shouldCollapseByDefault(steps: doneSteps))

        let runningFew = [
            ToolStep(id: "r1", round: 0, toolName: "web_search", argsSummary: "q", status: .running),
            ToolStep(id: "r2", round: 0, toolName: "read_url", argsSummary: "u", status: .done)
        ]
        XCTAssertFalse(AgentStepsView.shouldCollapseByDefault(steps: runningFew))

        let runningMany = (0..<5).map { idx in
            ToolStep(id: "m\(idx)", round: idx, toolName: "web_search", argsSummary: "q\(idx)", status: idx == 4 ? .running : .done)
        }
        XCTAssertTrue(AgentStepsView.shouldCollapseByDefault(steps: runningMany))

        // TurnDiffAndClipWorkspace 7.6" 书本展开 2 列对照
        XCTAssertTrue(
            TurnDiffAndClipWorkspace.usesTwoColumnComparisonGrid(
                duoContext: innerLandscapeBookContext,
                groupCount: 2,
                availableWidth: 860
            )
        )
        XCTAssertFalse(
            TurnDiffAndClipWorkspace.usesTwoColumnComparisonGrid(
                duoContext: outerCompactContext,
                groupCount: 2,
                availableWidth: 382
            )
        )
    }

    // MARK: - 9. Direct / Translate 布局策略与源码静态护栏

    func testDirectAndTranslateLayoutPolicies() {
        XCTAssertTrue(DirectTurnsView.usesInlineCompactAvatar(usesCompactChatLayout: true))
        XCTAssertFalse(DirectTurnsView.usesInlineCompactAvatar(usesCompactChatLayout: false))

        // Translate 模式 7.6" 书本展开 -> 左页原文 + 24pt 折痕槽 + 右页译文
        XCTAssertTrue(
            DirectTurnsView.usesBookSplitTranslateLayout(
                mode: .translate,
                duoContext: innerLandscapeBookContext,
                availableWidth: 860
            )
        )
        XCTAssertFalse(
            DirectTurnsView.usesBookSplitTranslateLayout(
                mode: .direct,
                duoContext: innerLandscapeBookContext,
                availableWidth: 860
            )
        )
        XCTAssertFalse(
            DirectTurnsView.usesBookSplitTranslateLayout(
                mode: .translate,
                duoContext: innerPortraitRotatedContext,
                availableWidth: 669
            )
        )

        // Direct 模式含工具步骤或自动升级卡 -> 书本展开双栏
        XCTAssertTrue(
            DirectTurnsView.usesBookSplitAuxiliaryLayout(
                mode: .direct,
                duoContext: innerLandscapeBookContext,
                availableWidth: 860,
                hasAuxiliaryCard: true
            )
        )
        XCTAssertFalse(
            DirectTurnsView.usesBookSplitAuxiliaryLayout(
                mode: .direct,
                duoContext: innerLandscapeBookContext,
                availableWidth: 860,
                hasAuxiliaryCard: false
            )
        )
    }

    func testSourceLevelGuardsForStreamingIsolationAndNoHardcodedOverflow() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let directSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Sources/Kown/Views/Modes/DirectTurnsView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(directSource.contains("private struct LiveDirectTurnRow: View"))

        let codeRunSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Sources/Kown/Views/CodeRunPanel.swift"),
            encoding: .utf8
        )
        XCTAssertFalse(codeRunSource.contains("maxWidth: 360"), "CodeRunPanel 不得硬编码 maxWidth: 360 撑破 5.4\" 外屏卡片")

        let mathSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Sources/Kown/Views/MathFormulaView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(mathSource.contains(".onTapGesture(count: 2)"))
    }

    // MARK: - 10. 补充细粒度边界单测（总计 ≥ 16 项）

    func testMarkdownLayoutMetricsHandlesNaNAndCompactSizeClassGracefully() {
        // panelColumnWidth 为 NaN 或负值时回退到 chatColumnWidth
        XCTAssertEqual(
            MarkdownLayoutMetrics.effectiveColumnWidth(panelColumnWidth: .nan, chatColumnWidth: 640),
            640
        )
        XCTAssertEqual(
            MarkdownLayoutMetrics.effectiveColumnWidth(panelColumnWidth: -10, chatColumnWidth: 380),
            380
        )
        // compact sizeClass 下即使 chatColumnWidth 较大仍判为窄列
        XCTAssertTrue(
            MarkdownLayoutMetrics.isNarrowColumn(
                panelColumnWidth: 0,
                chatColumnWidth: 600,
                horizontalSizeClass: .compact
            )
        )
    }

    func testSyntaxHighlighterKnownLanguagesKeepKeywordGroupAndCacheSpec() {
        let swiftPattern = SyntaxHighlighter.compiledPattern(forLanguage: "swift") ?? ""
        XCTAssertTrue(swiftPattern.contains("func"))
        XCTAssertFalse(swiftPattern.contains("|()"))

        let sample = "let answer = 42 // hi\nlet text = \"ok\""
        let first = SyntaxHighlighter.highlight(sample, language: "swift")
        let second = SyntaxHighlighter.highlight(sample, language: "swift")
        XCTAssertEqual(String(first.characters), sample)
        XCTAssertEqual(first, second)
    }

    func testReasoningDisplayPolicyCapsHeightAndHandlesEmptyAndHugeTail() {
        // 矮视口高度按 30% 动态封顶且不低于 120pt
        XCTAssertEqual(ReasoningDisplayPolicy.maxExpandedHeight(viewportHeight: 466, isNarrow: true), 140)
        XCTAssertEqual(ReasoningDisplayPolicy.maxExpandedHeight(viewportHeight: 300, isNarrow: true), 120)
        XCTAssertEqual(ReasoningDisplayPolicy.maxExpandedHeight(viewportHeight: 1200, isNarrow: false), 260)
        XCTAssertEqual(ReasoningDisplayPolicy.maxExpandedHeight(viewportHeight: 0, isNarrow: true), 200)

        // 空文本与超大思考文本安全截取末尾非空行
        XCTAssertEqual(ReasoningDisplayPolicy.liveTailExcerpt(from: "", maxLines: 4), "")
        let huge = (1...300).map { "推理第 \($0) 步：验证边界条件" }.joined(separator: "\n")
        let tail = ReasoningDisplayPolicy.liveTailExcerpt(from: huge, maxLines: 3)
        XCTAssertEqual(
            tail,
            "推理第 298 步：验证边界条件\n推理第 299 步：验证边界条件\n推理第 300 步：验证边界条件"
        )
    }

    func testQuoteReplyQuickParagraphsFallsBackToSingleNewlinesAndCapsCount() {
        let singleLineBlocks = (1...12).map { "第 \($0) 行结论" }.joined(separator: "\n")
        let picked = QuoteReplySheet.quickParagraphs(from: singleLineBlocks, maxCount: 6)
        XCTAssertEqual(picked.count, 6)
        XCTAssertEqual(picked.first, "第 1 行结论")
        XCTAssertEqual(picked.last, "第 6 行结论")
        XCTAssertTrue(QuoteReplySheet.quickParagraphs(from: "   \n\n  ").isEmpty)
    }
}
