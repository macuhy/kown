import XCTest
import SwiftUI
import PDFKit
@testable import Kown

/// 覆盖 iPhone Duo 折痕双栏 Studio（宽度/姿态阈值、折展恢复、PDF 页码边界与引用）
/// 与外屏展开一键升舱（Fold-to-Escalate 候选判定、第 2 模型挑选、首模型回答复用）。
final class DuoStudioAndEscalationTests: XCTestCase {

    // MARK: - 1. 双栏 Studio 宽度与姿态阈值

    func testDuoSplitWorkbenchThresholdMatchesInnerUnfoldedAndPreservesInspectorPolicy() {
        // 仅 `.innerUnfolded` 且宽 ≥ 640pt 时启用双栏 Studio。
        XCTAssertTrue(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 640))
        XCTAssertTrue(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 669))
        XCTAssertTrue(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 951))

        // 低于 640pt 或无效宽度（0 / NaN / Infinity）不启用。
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 639))
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 0))
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: .nan))
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: .infinity))

        // 外屏紧凑态（即便横屏 678pt）与桌面宽屏态（走系统 .inspector）不启用双栏 Studio。
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .outerCompact, availableWidth: 466))
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .outerCompact, availableWidth: 678))
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .desktopWide, availableWidth: 1180))

        // 既有常规 inspector 阈值（1100pt）保持 100% 向后兼容。
        XCTAssertEqual(AdaptiveLayoutPolicy.artifactInspectorMinimumWidth, 1100)
        XCTAssertFalse(AdaptiveLayoutPolicy.usesArtifactInspector(usesSplitNavigation: true, availableWidth: 669))
        XCTAssertFalse(AdaptiveLayoutPolicy.usesArtifactInspector(usesSplitNavigation: true, availableWidth: 951))
        XCTAssertTrue(AdaptiveLayoutPolicy.usesArtifactInspector(usesSplitNavigation: true, availableWidth: 1100))
    }

    func testDuoLayoutContextWorkbenchSupportAndHingePaneWidths() {
        let innerPortrait = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertTrue(innerPortrait.supportsDuoSplitWorkbench)
        XCTAssertEqual(innerPortrait.hingeGutter, 24)

        // 669pt 竖屏内屏：扣掉 24pt 中央折痕槽，剩余 645pt 对称分为 322pt + 323pt。
        let portraitPanes = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(
            totalWidth: innerPortrait.containerSize.width,
            hingeGutter: innerPortrait.hingeGutter
        )
        XCTAssertEqual(portraitPanes.chatWidth, 322)
        XCTAssertEqual(portraitPanes.workbenchWidth, 323)
        XCTAssertEqual(portraitPanes.chatWidth + portraitPanes.workbenchWidth + innerPortrait.hingeGutter, 669)

        // 951pt 横屏内屏：扣掉 24pt 中央折痕槽，剩余 927pt 对称分为 463pt + 464pt。
        let landscapePanes = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(
            totalWidth: iPhoneDuoSpec.innerLogicalLandscapeSize.width,
            hingeGutter: iPhoneDuoSpec.innerHingeSafeGutter
        )
        XCTAssertEqual(landscapePanes.chatWidth, 463)
        XCTAssertEqual(landscapePanes.workbenchWidth, 464)

        // 无效宽度安全回退为 (0, 0)。
        let invalid = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(totalWidth: .nan, hingeGutter: 24)
        XCTAssertEqual(invalid.chatWidth, 0)
        XCTAssertEqual(invalid.workbenchWidth, 0)
    }

    // MARK: - 2. 折展状态机与工作台胶囊恢复

    func testFoldContinuityCollapsesWorkbenchToPillAndRestoresWithAutoCollapsedSidebar() {
        // 1. 内屏正开着工作台 → 折叠回 5.4" 外屏：收起工作台并收纳为顶栏胶囊，不强弹会话抽屉。
        let folded = DuoFoldContinuityTransition.resolve(
            movingToSplit: false,
            wasShowingConversationsSheet: false,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: true,
            wasWorkbenchActive: true,
            wasWorkbenchCollapsedToPill: false,
            previousPosture: .innerUnfolded,
            nextPosture: .outerCompact
        )
        XCTAssertFalse(folded.showWorkbench)
        XCTAssertTrue(folded.collapsedWorkbenchToPill)
        XCTAssertFalse(folded.showConversationsSheet)
        XCTAssertFalse(folded.showInlineSidebar)
        XCTAssertFalse(folded.didUnfoldFromOuterCompact)

        // 2. 再次展开到 7.6" 内屏：自动恢复工作台，自动收起左侧会话侧栏，并标记发生外屏展开跃迁。
        let unfolded = DuoFoldContinuityTransition.resolve(
            movingToSplit: true,
            wasShowingConversationsSheet: false,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: true,
            wasWorkbenchActive: false,
            wasWorkbenchCollapsedToPill: folded.collapsedWorkbenchToPill,
            previousPosture: .outerCompact,
            nextPosture: .innerUnfolded
        )
        XCTAssertTrue(unfolded.showWorkbench)
        XCTAssertFalse(unfolded.collapsedWorkbenchToPill)
        XCTAssertFalse(unfolded.showInlineSidebar)
        XCTAssertTrue(unfolded.didUnfoldFromOuterCompact)

        // 3. 仅 `.outerCompact -> .innerUnfolded` 计为外屏展开升舱跃迁。
        XCTAssertTrue(DuoDisplayPosture.isFoldEscalationTransition(from: .outerCompact, to: .innerUnfolded))
        XCTAssertFalse(DuoDisplayPosture.isFoldEscalationTransition(from: .innerUnfolded, to: .outerCompact))
        XCTAssertFalse(DuoDisplayPosture.isFoldEscalationTransition(from: .desktopWide, to: .innerUnfolded))
        XCTAssertFalse(DuoDisplayPosture.isFoldEscalationTransition(from: .outerCompact, to: .desktopWide))
    }

    @MainActor
    func testWorkbenchCoordinatorRestoresPDFTabAndPageAcrossFoldAndUnfold() {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        let pdfURL = URL(fileURLWithPath: "/tmp/duo-studio-spec-test.pdf")
        let pdfTarget = DuoPDFDocumentTarget(title: "ArchitectureSpec.pdf", url: pdfURL, totalPages: 12)

        // 打开 PDF 工作台并翻到第 7 页。
        coordinator.openPDF(pdfTarget, page: 7, on: vm)
        XCTAssertTrue(vm.showArtifactPanel)
        XCTAssertEqual(coordinator.activeTab, .pdf)
        XCTAssertEqual(coordinator.currentPDFPage, 7)
        XCTAssertFalse(coordinator.isCollapsedToPill)

        // 折叠到 5.4" 外屏：收纳为可恢复胶囊，关闭面板，记住第 7 页。
        coordinator.collapseToOuterPill(on: vm)
        XCTAssertFalse(vm.showArtifactPanel)
        XCTAssertTrue(coordinator.isCollapsedToPill)
        XCTAssertTrue(coordinator.collapsedPillLabel.contains("P.7"))

        // 再次展开到 7.6" 内屏：自动恢复 PDF 工作台与第 7 页。
        coordinator.restoreFromOuterPill(on: vm)
        XCTAssertTrue(vm.showArtifactPanel)
        XCTAssertFalse(coordinator.isCollapsedToPill)
        XCTAssertEqual(coordinator.activeTab, .pdf)
        XCTAssertEqual(coordinator.activePDF?.url, pdfURL)
        XCTAssertEqual(coordinator.currentPDFPage, 7)

        // 主动关闭工作台：不残留折叠胶囊。
        coordinator.closeWorkbench(on: vm)
        XCTAssertFalse(vm.showArtifactPanel)
        XCTAssertFalse(coordinator.isCollapsedToPill)
    }

    // MARK: - 3. PDF 页码边界与引用追问

    func testPDFPageClampingHandlesAllBoundaries() {
        XCTAssertEqual(DuoFoldEscalationPlanner.clampedPDFPage(-10, pageCount: 8), 1)
        XCTAssertEqual(DuoFoldEscalationPlanner.clampedPDFPage(0, pageCount: 8), 1)
        XCTAssertEqual(DuoFoldEscalationPlanner.clampedPDFPage(1, pageCount: 8), 1)
        XCTAssertEqual(DuoFoldEscalationPlanner.clampedPDFPage(5, pageCount: 8), 5)
        XCTAssertEqual(DuoFoldEscalationPlanner.clampedPDFPage(8, pageCount: 8), 8)
        XCTAssertEqual(DuoFoldEscalationPlanner.clampedPDFPage(99, pageCount: 8), 8)
        // 空文档或非法页数安全钳制为第 1 页。
        XCTAssertEqual(DuoFoldEscalationPlanner.clampedPDFPage(4, pageCount: 0), 1)
        XCTAssertEqual(DuoFoldEscalationPlanner.clampedPDFPage(-2, pageCount: -3), 1)
    }

    @MainActor
    func testPDFStepNavigationAndQuoteInsertion() {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        let target = DuoPDFDocumentTarget(
            title: "DesignDoc.pdf",
            url: URL(fileURLWithPath: "/tmp/design-doc.pdf"),
            totalPages: 3
        )
        coordinator.selectPDF(target, page: 1)

        // 在第 1 页往前翻不越界。
        coordinator.stepPDFPage(by: -1)
        XCTAssertEqual(coordinator.currentPDFPage, 1)

        // 翻到末尾页再往后翻不越界。
        coordinator.stepPDFPage(by: 2)
        XCTAssertEqual(coordinator.currentPDFPage, 3)
        coordinator.stepPDFPage(by: 5)
        XCTAssertEqual(coordinator.currentPDFPage, 3)

        // 引用选中文本到输入框追问。
        let beforeFocus = vm.focusInputRequest
        vm.prompt = ""
        vm.insertPDFQuoteIntoComposer(
            documentTitle: "DesignDoc.pdf",
            page: 3,
            selectedText: "折痕安全槽宽度为 24pt",
            pageExcerpt: "忽略的整页摘录"
        )
        XCTAssertTrue(vm.prompt.contains("DesignDoc.pdf · 第 3 页选中内容"))
        XCTAssertTrue(vm.prompt.contains("折痕安全槽宽度为 24pt"))
        XCTAssertFalse(vm.prompt.contains("忽略的整页摘录"))
        XCTAssertEqual(vm.focusInputRequest, beforeFocus + 1)

        // 无选中文本时回退到当前页摘录。
        let excerptQuote = DuoFoldEscalationPlanner.formatPDFQuoteForPrompt(
            documentTitle: "DesignDoc.pdf",
            page: 2,
            selectedText: "   ",
            pageExcerpt: "第二页正文摘要"
        )
        XCTAssertTrue(excerptQuote.contains("第 2 页摘录"))
        XCTAssertTrue(excerptQuote.contains("第二页正文摘要"))

        // 两者均为空时给出页码引导句。
        let bareQuote = DuoFoldEscalationPlanner.formatPDFQuoteForPrompt(
            documentTitle: "DesignDoc.pdf",
            page: 1,
            selectedText: nil,
            pageExcerpt: nil
        )
        XCTAssertTrue(bareQuote.contains("第 1 页"))
    }

    // MARK: - 4. 外屏展开一键升舱候选模型挑选与首模型回答复用

    func testSecondaryProviderSelectionPrefersCrossVendorNonCLIAndSkipsPrimaryAndDisabled() {
        let openai = ProviderConfig(
            id: UUID(),
            displayName: "OpenAI GPT-4o",
            kind: .openAICompatible,
            model: "gpt-4o",
            enabled: true,
            vendor: "openai"
        )
        let disabledClaude = ProviderConfig(
            id: UUID(),
            displayName: "Disabled Claude",
            kind: .anthropic,
            model: "claude-sonnet-4-6",
            enabled: false
        )
        let sameVendorMini = ProviderConfig(
            id: UUID(),
            displayName: "OpenAI Mini",
            kind: .openAICompatible,
            model: "gpt-4o-mini",
            enabled: true,
            vendor: "openai"
        )
        let gemini = ProviderConfig(
            id: UUID(),
            displayName: "Google Gemini",
            kind: .gemini,
            model: "gemini-2.5-pro",
            enabled: true
        )
        let cli = ProviderConfig(
            id: UUID(),
            displayName: "Claude CLI",
            kind: .cliCommand,
            enabled: true
        )

        // 优先跨厂商非 CLI（跳过已禁用 Claude，跨过同厂商 OpenAI Mini，选中 Gemini）。
        let picked = DuoFoldEscalationPlanner.selectSecondaryProvider(
            primary: openai,
            availableProviders: [openai, disabledClaude, sameVendorMini, cli, gemini]
        )
        XCTAssertEqual(picked?.id, gemini.id)

        // 若无跨厂商，回退到同厂商不同 ID 的非 CLI 模型。
        let sameVendorFallback = DuoFoldEscalationPlanner.selectSecondaryProvider(
            primary: openai,
            availableProviders: [openai, sameVendorMini, cli]
        )
        XCTAssertEqual(sameVendorFallback?.id, sameVendorMini.id)

        // 仅剩 CLI 模型时兜底选 CLI。
        let cliFallback = DuoFoldEscalationPlanner.selectSecondaryProvider(
            primary: openai,
            availableProviders: [openai, cli]
        )
        XCTAssertEqual(cliFallback?.id, cli.id)

        // 只有 1 个启用模型时返回 nil。
        let none = DuoFoldEscalationPlanner.selectSecondaryProvider(
            primary: openai,
            availableProviders: [openai, disabledClaude]
        )
        XCTAssertNil(none)
    }

    func testFoldEscalationCandidateEvaluationRespectsModeCompletionAndDismissal() {
        let primary = ProviderConfig(
            id: UUID(),
            displayName: "DeepSeek V4 Flash",
            kind: .openAICompatible,
            model: "deepseek-v4-flash",
            enabled: true,
            vendor: "deepseek"
        )
        let secondary = ProviderConfig(
            id: UUID(),
            displayName: "Anthropic Claude",
            kind: .anthropic,
            model: "claude-sonnet-4-6",
            enabled: true
        )

        let turn = Turn(
            prompt: "请总结 Swift 6 严格并发迁移的 3 个关键坑点",
            systemPrompt: "",
            responses: [primary.id.uuidString: "1. Sendable 约束；2. @MainActor 隔离；3. 非隔离闭包捕获。"],
            providerSnapshot: [primary.id.uuidString: primary],
            panelOrder: [primary.id.uuidString]
        )
        let directConv = Conversation(title: "并发迁移", mode: .direct, turns: [turn])

        // Direct 模式 + 已完成回答 + ≥2 模型 → 成功命中候选。
        let candidate = DuoFoldEscalationPlanner.evaluateCandidate(
            conversation: directConv,
            providers: [primary, secondary],
            isRunning: false,
            runningConvID: nil,
            dismissedTurnIDs: []
        )
        XCTAssertNotNil(candidate)
        XCTAssertEqual(candidate?.turnID, turn.id)
        XCTAssertEqual(candidate?.primaryProvider.id, primary.id)
        XCTAssertEqual(candidate?.secondaryProvider?.id, secondary.id)
        XCTAssertTrue(candidate?.canEscalateToCouncil == true)

        // 已忽略该轮 → 不再重复弹出。
        let dismissed = DuoFoldEscalationPlanner.evaluateCandidate(
            conversation: directConv,
            providers: [primary, secondary],
            isRunning: false,
            runningConvID: nil,
            dismissedTurnIDs: [turn.id]
        )
        XCTAssertNil(dismissed)

        // 正在当前会话流式输出 → 暂不弹出。
        let whileRunning = DuoFoldEscalationPlanner.evaluateCandidate(
            conversation: directConv,
            providers: [primary, secondary],
            isRunning: true,
            runningConvID: directConv.id,
            dismissedTurnIDs: []
        )
        XCTAssertNil(whileRunning)

        // 非 Direct 模式（如 Compare / Council）→ 不弹出。
        var compareConv = directConv
        compareConv.mode = .compare
        let nonDirect = DuoFoldEscalationPlanner.evaluateCandidate(
            conversation: compareConv,
            providers: [primary, secondary],
            isRunning: false,
            runningConvID: nil,
            dismissedTurnIDs: []
        )
        XCTAssertNil(nonDirect)
    }

    func testEscalatedCompareTurnAndConversationReusePrimaryAnswerAndStatsWithoutRequery() {
        let primary = ProviderConfig(
            id: UUID(),
            displayName: "DeepSeek V4 Flash",
            kind: .openAICompatible,
            model: "deepseek-v4-flash",
            enabled: true,
            vendor: "deepseek"
        )
        let secondary = ProviderConfig(
            id: UUID(),
            displayName: "Anthropic Claude",
            kind: .anthropic,
            model: "claude-sonnet-4-6",
            enabled: true
        )
        let pKey = primary.id.uuidString
        let sKey = secondary.id.uuidString

        let priorTurn = Turn(
            prompt: "前置背景问题",
            systemPrompt: "sys",
            responses: [pKey: "前置回答"],
            providerSnapshot: [pKey: primary],
            panelOrder: [pKey]
        )
        let primaryUsage = TurnTokenUsage(input: 420, output: 185, cachedInput: 100)
        let primarySource = SourceRef(title: "Swift Evolution", url: "https://swift.org/evolution", snippet: "SE-0414")
        let sourceTurn = Turn(
            prompt: "如何设计零冲突的 SwiftUI 分栏布局？",
            systemPrompt: "资深架构师",
            responses: [pKey: "使用纯函数策略层与环境上下文分离。"],
            providerSnapshot: [pKey: primary],
            panelOrder: [pKey],
            sources: [primarySource],
            reasoningByProvider: [pKey: "先拆分策略与视图状态"],
            tokenUsage: [pKey: primaryUsage],
            sourcesByProvider: [pKey: [primarySource]]
        )

        let sourceConv = Conversation(
            title: "布局重构",
            mode: .direct,
            turns: [priorTurn, sourceTurn],
            systemPrompt: "资深架构师"
        )

        // 1. 构造 Compare 会话骨架：继承前置轮、锁定双模型、保留分支血缘。
        let compareConv = DuoFoldEscalationPlanner.makeCompareEscalationConversation(
            from: sourceConv,
            upToTurnIndex: 1,
            primary: primary,
            secondary: secondary
        )
        XCTAssertEqual(compareConv.mode, .compare)
        XCTAssertEqual(compareConv.turns.count, 1)
        XCTAssertEqual(compareConv.turns.first?.id, priorTurn.id)
        XCTAssertEqual(compareConv.activeProviderIDs, [primary.id, secondary.id])
        XCTAssertEqual(compareConv.activeModelChoices.count, 2)
        XCTAssertEqual(compareConv.parentConversationID, sourceConv.id)
        XCTAssertEqual(compareConv.forkedFromTurnID, sourceTurn.id)

        // 2. 构造合并 Compare Turn：左栏原封不动复用首模型回答、思考过程、token 用量与引用，右栏填入第 2 模型。
        let secondaryUsage = TurnTokenUsage(input: 410, output: 230, cachedInput: 0)
        let merged = DuoFoldEscalationPlanner.makeEscalatedCompareTurn(
            from: sourceTurn,
            primary: primary,
            secondary: secondary,
            secondaryText: "建议以 GeometryReader / onGeometryChange 测量可用宽度并统一驱动状态机。",
            secondaryReasoning: "分析折叠屏尺寸变化",
            secondaryError: nil,
            secondaryUsage: secondaryUsage,
            secondarySources: []
        )

        XCTAssertEqual(merged.panelOrder, [pKey, sKey])
        XCTAssertEqual(merged.responses[pKey], "使用纯函数策略层与环境上下文分离。")
        XCTAssertEqual(merged.responses[sKey], "建议以 GeometryReader / onGeometryChange 测量可用宽度并统一驱动状态机。")
        XCTAssertEqual(merged.reasoningByProvider?[pKey], "先拆分策略与视图状态")
        XCTAssertEqual(merged.reasoningByProvider?[sKey], "分析折叠屏尺寸变化")
        XCTAssertEqual(merged.tokenUsage?[pKey], primaryUsage)
        XCTAssertEqual(merged.tokenUsage?[sKey], secondaryUsage)
        XCTAssertEqual(merged.sourcesByProvider?[pKey], [primarySource])
        XCTAssertEqual(merged.providerSnapshot[pKey]?.id, primary.id)
        XCTAssertEqual(merged.providerSnapshot[sKey]?.id, secondary.id)
    }
}
