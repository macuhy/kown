import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 第 02 路回归：双列折痕网格、一眼看结论速览引擎、流式零跳变、窄卡底栏收纳与输入坞键盘协同。
@MainActor
final class KiroDuoOpt02ChatGlanceComposerTests: XCTestCase {

    private typealias Grid = AdaptivePanelGrid<EmptyView>

    // MARK: - 夹具

    private func provider(_ name: String, kind: ProviderKind = .openAICompatible, model: String) -> ProviderConfig {
        ProviderConfig(displayName: name, kind: kind, model: model, enabled: true)
    }

    private func makeTurn(prompt: String, pairs: [(ProviderConfig, String)]) -> Turn {
        var responses: [String: String] = [:]
        var snapshot: [String: ProviderConfig] = [:]
        var order: [String] = []
        for (cfg, text) in pairs {
            responses[cfg.id.uuidString] = text
            snapshot[cfg.id.uuidString] = cfg
            order.append(cfg.id.uuidString)
        }
        return Turn(prompt: prompt, systemPrompt: "", responses: responses, providerSnapshot: snapshot, panelOrder: order)
    }

    private func dualMetrics(width: CGFloat) -> Grid.GridMetrics {
        Grid.resolvedMetrics(panelsPerRow: 0, measuredWidth: width, minColumnWidth: 520, dualColumnThreshold: 540, panelCount: 2)
    }

    // MARK: - 1. 物理折痕对齐

    func testLandscapeBookPostureAlignsGutterExactlyOnPhysicalHinge() throws {
        // 951×669 书本展开：网格左缘距视口 18pt，右侧让出 72pt 模式轨 → 网格宽 861。
        let gridMinX: CGFloat = 18
        let gridWidth: CGFloat = 951 - 18 - 72
        let base = dualMetrics(width: gridWidth)
        XCTAssertEqual(base.columnCount, 2)

        let plan = Grid.hingeLayoutPlan(
            base: base,
            gridWidth: gridWidth,
            gridMinXInViewport: gridMinX,
            viewportSize: CGSize(width: 951, height: 669),
            isInnerUnfolded: true
        )
        XCTAssertEqual(plan.kind, .hingeAlignedColumns)
        XCTAssertEqual(plan.columnSpacing, 24)
        let local = try XCTUnwrap(plan.localHingeMidX)
        XCTAssertEqual(local, 951 * 0.5 - gridMinX, accuracy: 0.01)
        // 中缝中点（左列宽 + 12）与物理折痕本地 X 误差 < 1pt，不再出现 36pt 偏移。
        XCTAssertEqual(plan.columnWidths[0] + 12, local, accuracy: 1)
        XCTAssertGreaterThanOrEqual(plan.columnWidths[1], 250)
        XCTAssertLessThanOrEqual(plan.columnWidths.reduce(0, +) + 24, gridWidth + 0.5)

        let items = try XCTUnwrap(Grid.hingeAlignedGridItems(for: plan))
        XCTAssertEqual(items.count, 2)
        XCTAssertEqual(items[0].spacing, 24)
        XCTAssertEqual(items[1].spacing, 0)
    }

    func testPortraitRotatedFoldFallsBackToSingleFullWidthColumn() {
        let gridWidth: CGFloat = 669 - 32
        let base = dualMetrics(width: gridWidth)
        XCTAssertEqual(base.columnCount, 2, "旧逻辑会切成 2×~300pt 窄列")
        let plan = Grid.hingeLayoutPlan(
            base: base,
            gridWidth: gridWidth,
            gridMinXInViewport: 16,
            viewportSize: CGSize(width: 669, height: 951),
            isInnerUnfolded: true
        )
        XCTAssertEqual(plan.kind, .portraitFoldSingleColumn)
        XCTAssertEqual(plan.columnCount, 1)
        XCTAssertEqual(plan.estimatedColumnWidth, gridWidth)

        // iPad 等更宽竖屏（>= 900pt）与外屏 / 桌面不受影响。
        let wide = Grid.hingeLayoutPlan(base: dualMetrics(width: 1000), gridWidth: 1000, gridMinXInViewport: 12,
                                        viewportSize: CGSize(width: 1024, height: 1366), isInnerUnfolded: true)
        XCTAssertEqual(wide.kind, .standard)
        let outer = Grid.hingeLayoutPlan(base: base, gridWidth: gridWidth, gridMinXInViewport: 16,
                                         viewportSize: CGSize(width: 669, height: 951), isInnerUnfolded: false)
        XCTAssertEqual(outer.kind, .standard)
        // 用户固定每行列数时尊重设置。
        let fixed = Grid.hingeLayoutPlan(base: base, gridWidth: gridWidth, gridMinXInViewport: 16,
                                         viewportSize: CGSize(width: 669, height: 951), isInnerUnfolded: true, panelsPerRow: 2)
        XCTAssertEqual(fixed.kind, .standard)
    }

    func testSidebarOpenHingeNearEdgeAddsSafeInsetOrKeepsEvenColumns() {
        // 侧栏展开：网格从 x=312 开始，宽 567 → 折痕本地 X = 163.5，左列 < 250 无法双列对齐。
        let base = dualMetrics(width: 567)
        let crosses = Grid.hingeLayoutPlan(base: base, gridWidth: 567, gridMinXInViewport: 312,
                                           viewportSize: CGSize(width: 951, height: 669), isInnerUnfolded: true)
        XCTAssertEqual(crosses.kind, .hingeCrossesCard)
        XCTAssertEqual(crosses.columnCount, base.columnCount)

        // 折痕贴近网格左缘（本地 X = 10）：补安全内边距让卡片离开折痕区。
        let nearEdge = Grid.hingeLayoutPlan(base: base, gridWidth: 567, gridMinXInViewport: 465.5,
                                            viewportSize: CGSize(width: 951, height: 669), isInnerUnfolded: true)
        XCTAssertEqual(nearEdge.kind, .hingeSafeInsets)
        XCTAssertGreaterThan(nearEdge.leadingInset, 10 + 12 - 0.5)
        XCTAssertEqual(nearEdge.trailingInset, 0)
    }

    func testPanelGridRowLayoutHonoursFixedWidthsAndFallsBackToEvenSplit() {
        let fixed = PanelGridRowLayout.resolvedColumnWidths(totalWidth: 861, columnCount: 2, columnWidths: [445, 392], columnSpacing: 24)
        XCTAssertEqual(fixed, [445, 392])
        // 精确列宽塞不下时均分，避免溢出。
        let fallback = PanelGridRowLayout.resolvedColumnWidths(totalWidth: 600, columnCount: 2, columnWidths: [445, 392], columnSpacing: 24)
        XCTAssertEqual(fallback[0], 288, accuracy: 0.01)
        XCTAssertEqual(fallback[1], 288, accuracy: 0.01)
    }

    func testGlanceGridHingeAlignmentOnlyInsideInnerPosture() {
        XCTAssertFalse(InlineGlanceLayout.appliesHingeAlignment(isInnerUnfolded: false, isSimulatedPreview: true))
        #if os(macOS)
        XCTAssertTrue(InlineGlanceLayout.appliesHingeAlignment(isInnerUnfolded: true, isSimulatedPreview: true))
        XCTAssertFalse(InlineGlanceLayout.appliesHingeAlignment(isInnerUnfolded: true, isSimulatedPreview: false))
        #endif
    }

    // MARK: - 2. 速览无假分歧 + 开场白过滤

    func testNeutralPolarityNeverCountsAsDisagreement() {
        let groups = InlineGlanceBuilder.resolveStanceGroups([.negative, .neutral, .negative, .neutral])
        XCTAssertFalse(groups.hasDisagreement)
        XCTAssertFalse(groups.isNeutralOverview)
        XCTAssertEqual(groups.majorityIndices, [0, 2])
        XCTAssertTrue(groups.minorityIndices.isEmpty)
        XCTAssertEqual(groups.neutralIndices, [1, 3])

        let allNeutral = InlineGlanceBuilder.resolveStanceGroups([.neutral, .neutral])
        XCTAssertTrue(allNeutral.isNeutralOverview)
        XCTAssertFalse(allNeutral.hasDisagreement)

        let real = InlineGlanceBuilder.resolveStanceGroups([.negative, .affirmative, .neutral])
        XCTAssertTrue(real.hasDisagreement)
        XCTAssertEqual(real.minorityIndices, [1])
    }

    func testOpenEndedCreativePromptUsesNeutralOverviewWithoutAmberDisagreement() throws {
        let a = provider("GPT", model: "gpt-4o")
        let b = provider("Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(prompt: "写一首关于秋天的诗", pairs: [
            (a, "好的，这是一首关于秋天的诗：\n落叶不语风自凉，\n不必问归期。"),
            (b, "当然可以！以下是一首秋日短诗。\n枫红满山径，可以寄相思。")
        ])
        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertTrue(data.isNeutralOverview)
        XCTAssertFalse(data.hasDisagreement)
        XCTAssertTrue(data.minorityCells.isEmpty)
        XCTAssertTrue(data.prefersFullCompare)
        XCTAssertEqual(data.headline(anonymous: false), "2 个模型方案速览")
        XCTAssertFalse(data.headline(anonymous: false).contains("观点不同"))
        XCTAssertFalse(data.divergenceTopic.hasPrefix("分歧"))
        for cell in data.cells {
            XCTAssertFalse(cell.verdictWord.hasPrefix("好的"), cell.verdictWord)
            XCTAssertFalse(cell.verdictWord.hasPrefix("当然"), cell.verdictWord)
            XCTAssertFalse(cell.verdictWord.hasPrefix("以下"), cell.verdictWord)
            XCTAssertFalse(cell.verdictWord.hasPrefix("这是"), cell.verdictWord)
        }
    }

    func testCodeHeavyAnswersWithBriefIntroCountAsCodeVerdict() throws {
        let a = provider("GPT", model: "gpt-4o")
        let b = provider("Claude", kind: .anthropic, model: "claude-4")
        let code = """
        好的，下面给出实现：
        ```swift
        func debounce(_ delay: Duration, _ action: @escaping () -> Void) -> () -> Void {
            var task: Task<Void, Never>?
            return { task?.cancel(); task = Task { try? await Task.sleep(for: delay); action() } }
        }
        ```
        """
        XCTAssertGreaterThanOrEqual(InlineGlanceBuilder.fencedCodeCharacterRatio(in: code), InlineGlanceBuilder.codeHeavyFenceRatio)
        let turn = makeTurn(prompt: "实现一个 Swift 防抖函数", pairs: [(a, code), (b, "不建议手写，可以用 Combine：\n```swift\npublisher.debounce(for: .seconds(1), scheduler: RunLoop.main)\n```")])
        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertFalse(data.hasDisagreement)
        XCTAssertTrue(data.cells.allSatisfy { $0.polarity == .neutral })
        XCTAssertEqual(data.cells[0].verdictWord, InlineGlanceBuilder.codeVerdictWord)
        XCTAssertTrue(data.cells[0].rationale.contains("Swift"))
        XCTAssertTrue(data.isNeutralOverview)
    }

    func testPleasantryOpenersAreStrippedBeforeHeadlineExtraction() {
        XCTAssertEqual(InlineGlanceBuilder.stripPleasantryOpeners("好的，以下是详细的对比分析。"), "详细的对比分析")
        XCTAssertEqual(InlineGlanceBuilder.stripPleasantryOpeners("Sure, here is the plan."), "the plan")
        XCTAssertEqual(InlineGlanceBuilder.stripPleasantryOpeners("好用的工具"), "好用的工具")

        let head1 = InlineGlanceBuilder.extractNeutralHeadline(from: "好的，这是为您整理的完整学习计划：第一周……", intent: .general)
        XCTAssertNotEqual(head1, "好的这是")
        XCTAssertFalse(head1.hasPrefix("好的"))
        XCTAssertEqual(head1, "完整学习计划")

        let head2 = InlineGlanceBuilder.extractNeutralHeadline(from: "以下是一些建议，供参考。", intent: .analysis)
        XCTAssertNotEqual(head2, "以下是一")
        XCTAssertEqual(head2, "建议")
        XCTAssertEqual(InlineGlanceBuilder.extractNeutralHeadline(from: "以下是如下内容。", intent: .analysis), "详细分析")

        XCTAssertEqual(InlineGlanceBuilder.extractNeutralHeadline(from: "Here is the code:", intent: .code), "code")
        XCTAssertEqual(InlineGlanceBuilder.extractNeutralHeadline(from: "Certainly!", intent: .code), "代码实现")
    }

    func testPromptIntentClassificationAndDecisionCues() {
        XCTAssertEqual(InlineGlanceBuilder.classifyPromptIntent("帮我写一个 Python 函数解析 CSV"), .code)
        XCTAssertEqual(InlineGlanceBuilder.classifyPromptIntent("把这段翻译成英文"), .translate)
        XCTAssertEqual(InlineGlanceBuilder.classifyPromptIntent("润色一下这封邮件"), .rewrite)
        XCTAssertEqual(InlineGlanceBuilder.classifyPromptIntent("写一首诗"), .creative)
        XCTAssertTrue(InlineGlanceBuilder.promptHasDecisionCue("隔夜饭还能吃吗？"))
        XCTAssertTrue(InlineGlanceBuilder.promptHasDecisionCue("React 还是 Vue？"))
        XCTAssertFalse(InlineGlanceBuilder.promptHasDecisionCue("写一首关于秋天的诗"))
    }

    func testDecisionPromptsKeepRealDisagreement() throws {
        let a = provider("GPT", model: "gpt-4o")
        let b = provider("Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(prompt: "米饭放了一整晚还能吃吗？", pairs: [(a, "不能。常温过夜细菌繁殖。"), (b, "能。彻底加热就行。")])
        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertTrue(data.hasDisagreement)
        XCTAssertFalse(data.isNeutralOverview)
        XCTAssertFalse(data.prefersFullCompare)
    }

    // MARK: - 3. 速览与海报同源

    func testPosterVerdictsMatchInlineGlanceForSameTurn() throws {
        let a = provider("OpenAI", model: "gpt-4o")
        let b = provider("Anthropic", kind: .anthropic, model: "claude-sonnet-4-6")
        let c = provider("DeepSeek", model: "deepseek-chat")
        // 海报旧规则会把「谨慎」开头误判为条件立场「看情况」，速览判为否定「不能」。
        let turn = makeTurn(prompt: "感冒药和酒能一起吃吗？", pairs: [
            (a, "不能。酒精会加重肝脏负担。"),
            (b, "虽然少量饮酒看似无碍，但不能同服，风险很高。"),
            (c, "能。间隔足够时间即可。")
        ])
        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        let poster = PosterGlanceBuilder.build(from: turn, mode: .council, labelMode: .anonymous)
        XCTAssertEqual(inline.cells.map(\.verdictWord), poster.cards.map(\.verdict))
        XCTAssertEqual(inline.cells.map(\.isMinority), poster.cards.map(\.isDissenting))
        XCTAssertEqual(poster.cards.map(\.polarity), inline.cells.map { PosterGlanceBuilder.posterPolarity(from: $0.polarity) })
    }

    func testPosterNeutralOverviewDoesNotFabricateDissent() {
        let a = provider("GPT", model: "gpt-4o")
        let b = provider("Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(prompt: "写一首关于秋天的诗", pairs: [(a, "好的，这是一首诗：落叶纷飞。"), (b, "当然！枫红满山。")])
        let poster = PosterGlanceBuilder.build(from: turn, mode: .compare, labelMode: .anonymous)
        XCTAssertTrue(poster.cards.allSatisfy { !$0.isDissenting })
        XCTAssertEqual(poster.bannerSummary, "2 个 AI 方案速览")
        XCTAssertFalse(poster.bannerDivergence.hasPrefix("分歧"))
    }

    // MARK: - 4. 流式零跳变与新完成轮次

    func testLongAnswerFoldPolicyIsSharedByLiveAndHistoricalCards() {
        XCTAssertEqual(LongAnswerFoldPolicy.collapseThreshold, 3_200)
        XCTAssertEqual(LongAnswerFoldPolicy.collapsedMaxHeight, 360)
        XCTAssertFalse(LongAnswerFoldPolicy.isLong(charCount: 1_500))
        XCTAssertTrue(LongAnswerFoldPolicy.isLong(charCount: 3_201))
    }

    func testResponseColumnBottomAnchorIsUniquePerColumn() {
        let a = UUID(), b = UUID()
        let idA = ResponseBodyScrollAnchor.id(for: a)
        XCTAssertEqual(idA, "kown.response.bottom.\(a)")
        XCTAssertNotEqual(idA, ResponseBodyScrollAnchor.id(for: b))
        XCTAssertNotEqual(idA, "bottom")
    }

    func testFreshlyCompletedTurnStaysExpandedWhileColdTurnsShowGlance() {
        let old = UUID(), fresh = UUID()
        XCTAssertEqual(
            InlineGlanceTogglePolicy.freshlyCompletedTurnID(previousLastTurnID: old, newLastTurnID: fresh, observedLiveTurn: true),
            fresh
        )
        XCTAssertNil(InlineGlanceTogglePolicy.freshlyCompletedTurnID(previousLastTurnID: old, newLastTurnID: fresh, observedLiveTurn: false))
        XCTAssertNil(InlineGlanceTogglePolicy.freshlyCompletedTurnID(previousLastTurnID: fresh, newLastTurnID: fresh, observedLiveTurn: true))

        XCTAssertFalse(InlineGlanceTogglePolicy.resolvedDefaultGlanceMode(defaultGlanceMode: true, isFreshlyCompleted: true, prefersFullCompare: false))
        XCTAssertTrue(InlineGlanceTogglePolicy.resolvedDefaultGlanceMode(defaultGlanceMode: true, isFreshlyCompleted: false, prefersFullCompare: false))
        XCTAssertFalse(InlineGlanceTogglePolicy.resolvedDefaultGlanceMode(defaultGlanceMode: true, isFreshlyCompleted: false, prefersFullCompare: true))

        // 手动收起覆写优先于「刚完成」默认展开。
        var overrides: [UUID: Bool] = [:]
        InlineGlanceTogglePolicy.collapseToGlance(turnID: fresh, in: &overrides)
        XCTAssertTrue(InlineGlanceTogglePolicy.showsGlancePreview(
            for: fresh, eligible: true,
            defaultGlanceMode: InlineGlanceTogglePolicy.resolvedDefaultGlanceMode(defaultGlanceMode: true, isFreshlyCompleted: true, prefersFullCompare: false),
            overrides: overrides
        ))

        let memory = InlineGlanceSessionMemory()
        memory.mergeOverrides(overrides)
        memory.markFresh(fresh)
        XCTAssertEqual(memory.overridesSnapshot()[fresh], true)
        XCTAssertTrue(memory.freshTurnIDsSnapshot().contains(fresh))
    }

    // MARK: - 5. 窄卡底栏二级收纳

    func testNarrowDualColumnFooterKeepsThreePrimaryActionsAndOverflowsRest() {
        let narrow = AnswerFooterLayout.density(panelColumnWidth: 300, chatColumnWidth: 669, isCompactEnvironment: false)
        XCTAssertTrue(AnswerFooterLayout.usesOverflowMenu(density: narrow, panelColumnWidth: 300))
        XCTAssertEqual(AnswerFooterLayout.primaryActions(usesOverflowMenu: true), [.copy, .favorite, .regenerate])
        let overflow = Set(AnswerFooterLayout.overflowActions(usesOverflowMenu: true))
        XCTAssertEqual(overflow, [.social, .image, .safeShare, .deliverable, .speech, .podcast, .quote, .save])
        XCTAssertTrue(overflow.isDisjoint(with: AnswerFooterLayout.primaryActions(usesOverflowMenu: true)))

        let regular = AnswerFooterLayout.density(panelColumnWidth: 520, chatColumnWidth: 1100, isCompactEnvironment: false)
        XCTAssertFalse(AnswerFooterLayout.usesOverflowMenu(density: regular, panelColumnWidth: 520))
        XCTAssertTrue(AnswerFooterLayout.overflowActions(usesOverflowMenu: false).isEmpty)
        XCTAssertEqual(AnswerFooterLayout.overflowMenuPanelMaxWidth, 360)
    }

    // MARK: - 6. 软 / 外接键盘紧凑态

    func testSoftKeyboardVersusExternalKeyboardCompactDockDecision() {
        // Duo 内屏横屏 669pt 高，软键盘 320pt 贴底。
        let soft = DuoKeyboardDockPolicy.softKeyboardOverlap(keyboardMinY: 349, keyboardHeight: 320, viewportHeight: 669)
        XCTAssertEqual(soft, 320, accuracy: 0.01)
        XCTAssertTrue(DuoKeyboardDockPolicy.usesKeyboardCompactDock(inputFocused: true, softKeyboardOverlap: soft))
        XCTAssertFalse(DuoKeyboardDockPolicy.usesKeyboardCompactDock(inputFocused: false, softKeyboardOverlap: soft))
        XCTAssertTrue(DuoKeyboardDockPolicy.collapsesProviderBar(softKeyboardOverlap: soft, viewportHeight: 669))

        // 外接蓝牙键盘：只剩 55pt 快捷栏 → 保留完整工具栏与 Context Chips。
        let external = DuoKeyboardDockPolicy.softKeyboardOverlap(keyboardMinY: 614, keyboardHeight: 55, viewportHeight: 669)
        XCTAssertFalse(DuoKeyboardDockPolicy.usesKeyboardCompactDock(inputFocused: true, softKeyboardOverlap: external))
        XCTAssertFalse(DuoKeyboardDockPolicy.isSoftKeyboardDockOverlapping(keyboardMinY: 614, keyboardHeight: 55, viewportHeight: 669))

        // 浮动键盘不贴底。
        XCTAssertEqual(DuoKeyboardDockPolicy.softKeyboardOverlap(keyboardMinY: 300, keyboardHeight: 250, viewportHeight: 951), 0)

        // 内屏竖屏 951pt 高，软键盘 320pt：剩余可视高度充足，模型条不收敛。
        XCTAssertFalse(DuoKeyboardDockPolicy.collapsesProviderBar(softKeyboardOverlap: 320, viewportHeight: 951))
        XCTAssertGreaterThanOrEqual(DuoKeyboardDockPolicy.voiceButtonSeparation, 10)
    }

    // MARK: - 7. 拼接栏撤销移除

    func testClipRemovalSnapshotRestoresAtOriginalIndexOnce() {
        let turnID = UUID()
        func clip(_ id: String) -> ClippedSnippet {
            ClippedSnippet(id: id, turnID: turnID, providerID: "p", modelName: "GPT", text: id, isCodeBlock: false)
        }
        let removed = clip("b")
        let snapshot = ClipRemovalSnapshot(clip: removed, index: 1, turnID: turnID)
        let restored = snapshot.restoring(into: [clip("a"), clip("c")])
        XCTAssertEqual(restored.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(snapshot.restoring(into: restored).map(\.id), ["a", "b", "c"])
        XCTAssertEqual(ClipRemovalSnapshot(clip: removed, index: 9, turnID: turnID).restoring(into: [clip("a")]).map(\.id), ["a", "b"])
        XCTAssertGreaterThanOrEqual(ClipRowActionLayout.removeButtonSeparation, 12)
    }
}
