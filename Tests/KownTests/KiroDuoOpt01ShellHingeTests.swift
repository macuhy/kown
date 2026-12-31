import XCTest
import SwiftUI
@testable import Kown

/// 第 01 路：iPhone Duo 主壳层折痕几何真源与折展交互优化回归测试。
final class KiroDuoOpt01ShellHingeTests: XCTestCase {

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KownTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private func readSource(_ relativePath: String) throws -> String {
        let url = Self.repoRootURL.appendingPathComponent(relativePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing expected file: \(relativePath)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - 1. 折痕几何真源

    func testHingeAxisAndRectForInnerLandscapePortraitAndOuter() {
        let landscape = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: CGSize(width: 951, height: 669),
            isSimulatedPreview: false
        )
        XCTAssertEqual(landscape.hingeAxis, .vertical)
        XCTAssertTrue(landscape.hasVerticalHinge)
        XCTAssertEqual(landscape.hingeRect, CGRect(x: 951 * 0.5 - 12, y: 0, width: 24, height: 669))

        let portrait = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: CGSize(width: 669, height: 951),
            isSimulatedPreview: false
        )
        XCTAssertEqual(portrait.hingeAxis, .horizontal)
        XCTAssertFalse(portrait.hasVerticalHinge)
        XCTAssertEqual(portrait.hingeRect, CGRect(x: 0, y: 951 * 0.5 - 12, width: 669, height: 24))

        // 正方形边界按「高 ≥ 宽」归为水平折痕。
        let square = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: CGSize(width: 700, height: 700),
            isSimulatedPreview: false
        )
        XCTAssertEqual(square.hingeAxis, .horizontal)

        XCTAssertNil(iPhoneDuoLayoutContext.defaultOuterCompact.hingeAxis)
        XCTAssertNil(iPhoneDuoLayoutContext.defaultOuterCompact.hingeRect)
        XCTAssertNil(iPhoneDuoLayoutContext.defaultDesktop.hingeAxis)
        XCTAssertNil(iPhoneDuoLayoutContext.defaultDesktop.hingeRect)

        // 尚未测到尺寸时不给出折痕。
        XCTAssertNil(DuoHingeGeometry.rect(posture: .innerUnfolded, containerSize: .zero))
    }

    func testViewportMetricsCarryHingeRectWithBackwardCompatibleDefault() {
        // 旧构造调用（不传 hingeRectInViewport）仍可编译且默认无折痕。
        let legacy = DuoViewportMetrics(
            size: CGSize(width: 466, height: 678),
            safeAreaTop: 0,
            safeAreaLeading: 0,
            safeAreaBottom: 0,
            safeAreaTrailing: 0,
            globalOriginY: 0
        )
        XCTAssertNil(legacy.hingeRectInViewport)
        XCTAssertNil(legacy.hingeAxis)
        XCTAssertNil(DuoViewportMetrics.zero.hingeAxis)

        let vertical = DuoViewportMetrics(
            size: CGSize(width: 951, height: 669),
            safeAreaTop: 0,
            safeAreaLeading: 0,
            safeAreaBottom: 0,
            safeAreaTrailing: 0,
            globalOriginY: 0,
            hingeRectInViewport: DuoHingeGeometry.rect(posture: .innerUnfolded, containerSize: CGSize(width: 951, height: 669))
        )
        XCTAssertEqual(vertical.hingeAxis, .vertical)

        let horizontal = DuoViewportMetrics(
            size: CGSize(width: 669, height: 951),
            safeAreaTop: 0,
            safeAreaLeading: 0,
            safeAreaBottom: 0,
            safeAreaTrailing: 0,
            globalOriginY: 0,
            hingeRectInViewport: DuoHingeGeometry.rect(posture: .innerUnfolded, containerSize: CGSize(width: 669, height: 951))
        )
        XCTAssertEqual(horizontal.hingeAxis, .horizontal)
        XCTAssertEqual(DuoHingeAxis(rawValue: "vertical"), .vertical)
    }

    func testDuoSplitWorkbenchOnlySideBySideForVerticalHinge() {
        // 横向展开 951×669：竖直折痕，左右 50/50 并排。
        XCTAssertTrue(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 951, availableHeight: 669))
        // 旋转态 669×951：水平折痕，不再切 322pt 超窄左右双栏。
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 669, availableHeight: 951))
        // 宽度不足 640 仍拒绝。
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 600, availableHeight: 400))
        // 超出 Duo 内屏尺寸范围（≥ 1100）时不按朝向限制。
        XCTAssertTrue(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 1180, availableHeight: 1400))
        // 高度未测到时退回旧版仅看宽度的判定。
        XCTAssertTrue(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 669, availableHeight: 0))
        // 旧签名保持兼容。
        XCTAssertTrue(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .innerUnfolded, availableWidth: 669))
        XCTAssertFalse(AdaptiveLayoutPolicy.usesDuoSplitWorkbench(posture: .outerCompact, availableWidth: 951, availableHeight: 669))

        let portrait = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize,
            isSimulatedPreview: false
        )
        XCTAssertTrue(portrait.supportsDuoSplitWorkbench, "旧属性语义保持不变")
        XCTAssertFalse(portrait.supportsHingeAlignedDuoSplitWorkbench)

        let landscape = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            isSimulatedPreview: false
        )
        XCTAssertTrue(landscape.supportsHingeAlignedDuoSplitWorkbench)
    }

    func testHingeAwareSidebarNeverStraddlesVerticalHinge() {
        let layout = DuoFoldContinuityTransition.hingeAwareSidebarLayout(
            availableWidth: 951,
            hingeAxis: .vertical,
            hingeGutter: 24
        )
        guard let hinge = DuoHingeGeometry.rect(posture: .innerUnfolded, containerSize: CGSize(width: 951, height: 669)) else {
            return XCTFail("expected hinge rect")
        }
        // 侧栏右缘不越过折痕槽左缘，对话列左缘不早于折痕槽右缘。
        XCTAssertLessThanOrEqual(layout.sidebarWidth, hinge.minX + 0.5)
        XCTAssertGreaterThanOrEqual(layout.sidebarWidth + layout.dividerWidth, hinge.maxX - 0.5)
        XCTAssertEqual(layout.dividerWidth, 24, accuracy: 1)

        // 无竖直折痕时沿用黄金比例侧栏与 1pt 分隔线。
        let portrait = DuoFoldContinuityTransition.hingeAwareSidebarLayout(
            availableWidth: 669,
            hingeAxis: .horizontal,
            hingeGutter: 24
        )
        XCTAssertEqual(portrait.sidebarWidth, iPhoneDuoLayoutContext.innerSplitSidebarWidth(availableWidth: 669))
        XCTAssertEqual(portrait.dividerWidth, 1)
    }

    // MARK: - 2. 侧栏偏好与折展承接

    func testProgrammaticColumnVisibilityDoesNotOverwriteRememberedPreference() {
        // 程序编排写入的目标值：不记为用户偏好。
        XCTAssertFalse(DuoFoldContinuityTransition.shouldRecordSidebarPreference(
            nextSidebarVisible: false,
            programmaticTargetVisible: false,
            usesSplitNavigation: true,
            isWorkbenchActive: false,
            isFoldTransitionPending: false
        ))
        // 用户 / 系统手势改动：记为偏好。
        XCTAssertTrue(DuoFoldContinuityTransition.shouldRecordSidebarPreference(
            nextSidebarVisible: false,
            programmaticTargetVisible: nil,
            usesSplitNavigation: true,
            isWorkbenchActive: false,
            isFoldTransitionPending: false
        ))
        // 工作台激活或折展瞬态：不记。
        XCTAssertFalse(DuoFoldContinuityTransition.shouldRecordSidebarPreference(
            nextSidebarVisible: true,
            programmaticTargetVisible: nil,
            usesSplitNavigation: true,
            isWorkbenchActive: true,
            isFoldTransitionPending: false
        ))
        XCTAssertFalse(DuoFoldContinuityTransition.shouldRecordSidebarPreference(
            nextSidebarVisible: true,
            programmaticTargetVisible: nil,
            usesSplitNavigation: true,
            isWorkbenchActive: false,
            isFoldTransitionPending: true
        ))
    }

    func testUnfoldingWithConversationDrawerPrefersSidebarOverStaleWorkbench() {
        let transition = DuoFoldContinuityTransition.resolve(
            movingToSplit: true,
            wasShowingConversationsSheet: true,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: false,
            wasWorkbenchActive: false,
            wasWorkbenchCollapsedToPill: true,
            previousPosture: .outerCompact,
            nextPosture: .innerUnfolded
        )
        XCTAssertTrue(transition.showInlineSidebar)
        XCTAssertFalse(transition.showWorkbench)
        XCTAssertTrue(transition.collapsedWorkbenchToPill, "工作台继续留在胶囊里待恢复")
        XCTAssertTrue(transition.rememberedInnerSidebarVisible)

        // 未开抽屉时仍恢复工作台并收起侧栏（原行为）。
        let restore = DuoFoldContinuityTransition.resolve(
            movingToSplit: true,
            wasShowingConversationsSheet: false,
            wasShowingInlineSidebar: false,
            rememberedInnerSidebarVisible: true,
            wasWorkbenchActive: false,
            wasWorkbenchCollapsedToPill: true,
            previousPosture: .outerCompact,
            nextPosture: .innerUnfolded
        )
        XCTAssertTrue(restore.showWorkbench)
        XCTAssertFalse(restore.showInlineSidebar)
        XCTAssertFalse(restore.collapsedWorkbenchToPill)
    }

    @MainActor
    func testSidebarFilterStateIsSharedAcrossSidebarInstances() {
        let shared = SidebarFilterState()
        shared.searchText = "  折痕 "
        shared.selectedTag = "研究"
        shared.isViewingTrash = true
        let folder = UUID()
        shared.toggleFolderCollapsed(folder)
        XCTAssertTrue(shared.isSearching)
        XCTAssertTrue(shared.collapsedFolders.contains(folder))
        shared.toggleFolderCollapsed(folder)
        XCTAssertFalse(shared.collapsedFolders.contains(folder))

        let source = try? readSource("Sources/Kown/Views/RootView.swift")
        let occurrences = source?.components(separatedBy: "sharedFilterState: sidebarFilterState").count ?? 1
        XCTAssertGreaterThanOrEqual(occurrences - 1, 4, "内外屏、抽屉与桌面侧栏都注入同一份筛选状态")
    }

    func testSidebarGeometryToleranceIgnoresSubpixelJitter() {
        let base = CGRect(x: 0, y: 0, width: 300, height: 600)
        XCTAssertFalse(SidebarGeometryTolerance.rectChanged(base, base.offsetBy(dx: 0.2, dy: 0.3)))
        XCTAssertTrue(SidebarGeometryTolerance.rectChanged(base, base.insetBy(dx: 1, dy: 0)))
        XCTAssertFalse(SidebarGeometryTolerance.rectChanged(base, CGRect(x: CGFloat.nan, y: 0, width: 1, height: 1)))
    }

    // MARK: - 3. 形态预览防护

    func testPreviewModeResetsToAutoOnRealFoldTransitionOnly() {
        XCTAssertEqual(
            DuoPreviewMode.resolvedAfterRealSizeClassChange(current: .inner76, oldHorizontal: .compact, newHorizontal: .regular, isPhysicalDevice: true),
            .auto
        )
        XCTAssertEqual(
            DuoPreviewMode.resolvedAfterRealSizeClassChange(current: .outer54, oldHorizontal: .regular, newHorizontal: .compact, isPhysicalDevice: true),
            .auto
        )
        // 模拟器 / 未跃迁 / 已是 auto：保持。
        XCTAssertEqual(
            DuoPreviewMode.resolvedAfterRealSizeClassChange(current: .inner76, oldHorizontal: .compact, newHorizontal: .regular, isPhysicalDevice: false),
            .inner76
        )
        XCTAssertEqual(
            DuoPreviewMode.resolvedAfterRealSizeClassChange(current: .inner76, oldHorizontal: .compact, newHorizontal: .compact, isPhysicalDevice: true),
            .inner76
        )
        XCTAssertEqual(
            DuoPreviewMode.resolvedAfterRealSizeClassChange(current: .auto, oldHorizontal: .compact, newHorizontal: .regular, isPhysicalDevice: true),
            .auto
        )
    }

    func testSplitHeaderPreviewSwitcherIsGatedAndExitPillMeetsTouchTarget() throws {
        let main = try readSource("Sources/Kown/Views/MainContentView.swift")
        XCTAssertTrue(main.contains("if DuoPreviewMode.isSwitcherAvailable {\n                    DuoPreviewSwitcherMenu(tint: modeTint, compactIconOnly: true)"))
        let context = try readSource("Sources/Kown/Views/Design/iPhoneDuoLayoutContext.swift")
        XCTAssertTrue(context.contains("#if DEBUG || targetEnvironment(simulator)"))
        XCTAssertTrue(context.contains(".frame(minWidth: iPhoneDuoChromeMetrics.minimumTouchTarget, minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)"))
    }

    // MARK: - 4. 模式栏翻页

    func testModeTabsPagingCyclesBackToCouncil() {
        let total = 7
        for capacity in 1..<total {
            var start = 0
            var visited: [Int] = [start]
            // 单按钮连续点击必须在有限步内回到 index 0（Council）。
            for _ in 0..<(total + 2) {
                start = DuoModeTabPagination.nextPageStart(currentStart: start, capacity: capacity, totalCount: total)
                visited.append(start)
                if start == 0 { break }
            }
            XCTAssertEqual(start, 0, "capacity=\(capacity) 永远回不到 Council：\(visited)")
            // 途中必然到达末页（最后一个模式可见）。
            XCTAssertTrue(visited.contains(total - capacity), "capacity=\(capacity) 未到达末页：\(visited)")
        }

        // capacity 4：0 → 3（末页）→ 0。
        XCTAssertEqual(DuoModeTabPagination.nextPageStart(currentStart: 0, capacity: 4, totalCount: 7), 3)
        XCTAssertTrue(DuoModeTabPagination.pagingButtonWrapsToStart(startIndex: 3, capacity: 4, totalCount: 7))
        XCTAssertEqual(DuoModeTabPagination.nextPageStart(currentStart: 3, capacity: 4, totalCount: 7), 0)
        XCTAssertFalse(DuoModeTabPagination.pagingButtonWrapsToStart(startIndex: 0, capacity: 4, totalCount: 7))

        // 后退按页、到首页停住。
        XCTAssertEqual(DuoModeTabPagination.previousPageStart(currentStart: 3, capacity: 4, totalCount: 7), 0)
        XCTAssertEqual(DuoModeTabPagination.previousPageStart(currentStart: 0, capacity: 3, totalCount: 7), 0)
        XCTAssertEqual(DuoModeTabPagination.previousPageStart(currentStart: 4, capacity: 3, totalCount: 7), 1)

        // 全部放得下时不分页。
        XCTAssertEqual(DuoModeTabPagination.nextPageStart(currentStart: 2, capacity: 7, totalCount: 7), 0)
    }

    func testModeTabsAllModesMenuAndLocalDragDirection() {
        XCTAssertTrue(DuoModeTabPagination.offersAllModesMenu(capacity: 3, totalCount: 7))
        XCTAssertTrue(DuoModeTabPagination.offersAllModesMenu(capacity: 1, totalCount: 7))
        XCTAssertFalse(DuoModeTabPagination.offersAllModesMenu(capacity: 4, totalCount: 7))
        XCTAssertFalse(DuoModeTabPagination.offersAllModesMenu(capacity: 7, totalCount: 7))

        XCTAssertEqual(DuoModeTabPagination.localDragPageDelta(translation: CGSize(width: -60, height: 4)), 1)
        XCTAssertEqual(DuoModeTabPagination.localDragPageDelta(translation: CGSize(width: 60, height: 4)), -1)
        // 纵向主导：忽略。
        XCTAssertEqual(DuoModeTabPagination.localDragPageDelta(translation: CGSize(width: 30, height: 40)), 0)
    }

    // MARK: - 5. 升舱横幅非侵入化

    private func makeCandidate(turnID: UUID = UUID()) -> DuoFoldEscalationCandidate {
        let primary = ProviderConfig(
            id: UUID(),
            displayName: "DeepSeek",
            kind: .openAICompatible,
            model: "deepseek-chat",
            enabled: true
        )
        return DuoFoldEscalationCandidate(
            id: turnID,
            conversationID: UUID(),
            turnID: turnID,
            prompt: "问题",
            primaryProvider: primary,
            secondaryProvider: nil,
            hasCompletedPrimaryAnswer: true,
            canEscalateToCouncil: true
        )
    }

    @MainActor
    func testAutoDismissRecordsTurnAsDismissedAndPersists() async throws {
        let suite = "kown.tests.kiroOpt01.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }

        let coordinator = DuoWorkbenchCoordinator(persistence: defaults)
        let candidate = makeCandidate()
        coordinator.presentFoldEscalation(candidate, autoDismissAfter: 0.05)
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertNil(coordinator.escalationCandidate)
        XCTAssertTrue(coordinator.dismissedEscalationTurnIDs.contains(candidate.turnID), "自动消失也记入忽略列表")

        // 新实例从 UserDefaults 恢复。
        let restored = DuoWorkbenchCoordinator(persistence: defaults)
        XCTAssertTrue(restored.dismissedEscalationTurnIDs.contains(candidate.turnID))

        // 无持久化实例不落盘。
        let ephemeral = DuoWorkbenchCoordinator()
        ephemeral.dismissEscalation(turnID: UUID())
        XCTAssertEqual(ephemeral.dismissedEscalationTurnIDs.count, 1)
    }

    func testDismissalStoreKeepsMostRecentFifty() {
        var ordered: [UUID] = []
        var all: [UUID] = []
        for _ in 0..<60 {
            let id = UUID()
            all.append(id)
            ordered = DuoEscalationDismissalStore.appending(id, to: ordered)
        }
        XCTAssertEqual(ordered.count, 50)
        XCTAssertEqual(ordered, Array(all.suffix(50)))
        // 重复插入移到最新且不重复。
        let first = ordered[0]
        ordered = DuoEscalationDismissalStore.appending(first, to: ordered)
        XCTAssertEqual(ordered.count, 50)
        XCTAssertEqual(ordered.last, first)
    }

    @MainActor
    func testPauseAndResumeAutoDismissCountdown() async throws {
        let coordinator = DuoWorkbenchCoordinator()
        let candidate = makeCandidate()
        coordinator.presentFoldEscalation(candidate, autoDismissAfter: 0.6)
        XCTAssertTrue(coordinator.hasScheduledAutoDismissTask)

        coordinator.pauseAutoDismiss()
        XCTAssertFalse(coordinator.hasScheduledAutoDismissTask)
        XCTAssertNotNil(coordinator.pausedAutoDismissRemaining)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(coordinator.escalationCandidate?.id, candidate.id, "暂停期间不自动消失")

        coordinator.resumeAutoDismiss()
        XCTAssertNil(coordinator.pausedAutoDismissRemaining)
        XCTAssertTrue(coordinator.hasScheduledAutoDismissTask)
        coordinator.clearEscalationBanner()
        XCTAssertFalse(coordinator.hasScheduledAutoDismissTask)
    }

    func testEscalationCandidateRequiresRecentActivity() {
        let primary = ProviderConfig(
            id: UUID(),
            displayName: "DeepSeek",
            kind: .openAICompatible,
            model: "deepseek-chat",
            enabled: true,
            vendor: "deepseek"
        )
        let secondary = ProviderConfig(
            id: UUID(),
            displayName: "Claude",
            kind: .anthropic,
            model: "claude-sonnet-4-6",
            enabled: true
        )
        let now = Date()
        let stale = now.addingTimeInterval(-3600)
        let oldTurn = Turn(
            timestamp: stale,
            prompt: "旧问题",
            systemPrompt: "",
            responses: [primary.id.uuidString: "旧回答"],
            providerSnapshot: [primary.id.uuidString: primary],
            panelOrder: [primary.id.uuidString]
        )
        let staleConv = Conversation(title: "旧会话", mode: .direct, createdAt: stale, updatedAt: stale, turns: [oldTurn])
        XCTAssertNil(DuoFoldEscalationPlanner.evaluateCandidate(
            conversation: staleConv,
            providers: [primary, secondary],
            isRunning: false,
            runningConvID: nil,
            dismissedTurnIDs: [],
            now: now
        ), "1 小时前的轮次不再提示升舱")

        // 会话近期仍活跃时按较晚时间计算。
        let activeConv = Conversation(title: "活跃", mode: .direct, createdAt: stale, updatedAt: now.addingTimeInterval(-60), turns: [oldTurn])
        XCTAssertNotNil(DuoFoldEscalationPlanner.evaluateCandidate(
            conversation: activeConv,
            providers: [primary, secondary],
            isRunning: false,
            runningConvID: nil,
            dismissedTurnIDs: [],
            now: now
        ))

        XCTAssertTrue(DuoFoldEscalationPlanner.isFreshForEscalation(
            turnTimestamp: now.addingTimeInterval(-14 * 60), conversationUpdatedAt: nil, now: now, freshnessWindow: 15 * 60))
        XCTAssertFalse(DuoFoldEscalationPlanner.isFreshForEscalation(
            turnTimestamp: now.addingTimeInterval(-16 * 60), conversationUpdatedAt: nil, now: now, freshnessWindow: 15 * 60))
        XCTAssertTrue(DuoFoldEscalationPlanner.isFreshForEscalation(
            turnTimestamp: stale, conversationUpdatedAt: nil, now: now, freshnessWindow: 0), "窗口 ≤ 0 表示不限时效")
    }

    func testEscalationBannerIsTopOverlayInsteadOfInlineRow() throws {
        let main = try readSource("Sources/Kown/Views/MainContentView.swift")
        XCTAssertFalse(main.contains("                foldEscalationBanner.kownEraseToAnyView()\n                content"), "横幅不再作为 VStack 行推挤正文")
        XCTAssertEqual(main.components(separatedBy: ".overlay(alignment: .top) { foldEscalationBanner.kownEraseToAnyView() }").count - 1, 2)
        XCTAssertTrue(main.contains("duoWorkbench.pauseAutoDismiss()"))
        XCTAssertTrue(main.contains("duoWorkbench.resumeAutoDismiss()"))
    }

    // MARK: - 6. kown-pdf:// 反向跳页

    func testPDFQuoteLinkRoundTrip() throws {
        let url = try XCTUnwrap(DuoPDFQuoteLink.url(page: 7, documentTitle: "Design Doc #2.pdf"))
        XCTAssertEqual(url.scheme, "kown-pdf")
        XCTAssertTrue(url.absoluteString.hasPrefix("kown-pdf://open?page=7"))
        let parsed = try XCTUnwrap(DuoPDFQuoteLink.parse(url))
        XCTAssertEqual(parsed.page, 7)
        XCTAssertEqual(parsed.documentTitle, "Design Doc #2.pdf")

        XCTAssertEqual(DuoPDFQuoteLink.parse(URL(string: "kown-pdf://open?page=3")!)?.page, 3)
        XCTAssertNil(DuoPDFQuoteLink.parse(URL(string: "kown-pdf://open?page=0")!))
        XCTAssertNil(DuoPDFQuoteLink.parse(URL(string: "kown-pdf://open?page=abc")!))
        XCTAssertNil(DuoPDFQuoteLink.parse(URL(string: "https://example.com/open?page=3")!))
        XCTAssertNil(DuoPDFQuoteLink.parse(URL(string: "kown-pdf://close?page=3")!))
        XCTAssertEqual(DuoPDFQuoteLink.url(page: -4)?.absoluteString, "kown-pdf://open?page=1")
    }

    func testFormatPDFQuoteKeepsReadableHeaderAndAddsJumpLink() throws {
        let selection = DuoFoldEscalationPlanner.formatPDFQuoteForPrompt(
            documentTitle: "DesignDoc.pdf",
            page: 3,
            selectedText: "折痕安全槽宽度为 24pt",
            pageExcerpt: nil
        )
        XCTAssertTrue(selection.contains("DesignDoc.pdf · 第 3 页选中内容"))
        XCTAssertTrue(selection.contains("(kown-pdf://open?page=3&doc=DesignDoc.pdf)"))
        XCTAssertTrue(selection.contains("> 折痕安全槽宽度为 24pt"))

        let excerpt = DuoFoldEscalationPlanner.formatPDFQuoteForPrompt(
            documentTitle: "DesignDoc.pdf",
            page: 2,
            selectedText: nil,
            pageExcerpt: "第二页正文"
        )
        XCTAssertTrue(excerpt.contains("第 2 页摘录"))
        XCTAssertTrue(excerpt.contains("kown-pdf://open?page=2"))

        let bare = DuoFoldEscalationPlanner.formatPDFQuoteForPrompt(
            documentTitle: "",
            page: 1,
            selectedText: nil,
            pageExcerpt: nil
        )
        XCTAssertTrue(bare.contains("关于《PDF 文档》第 1 页"))
        XCTAssertTrue(bare.contains("(kown-pdf://open?page=1)"))

        let plain = DuoFoldEscalationPlanner.formatPDFQuoteForPrompt(
            documentTitle: "DesignDoc.pdf",
            page: 1,
            selectedText: nil,
            pageExcerpt: nil,
            includesJumpLink: false
        )
        XCTAssertFalse(plain.contains("kown-pdf://"))

        // 生成的链接能用 Markdown 解析出来并回到同一页。
        let attributed = try AttributedString(markdown: selection, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))
        let links = attributed.runs.compactMap(\.link)
        XCTAssertEqual(links.compactMap { DuoPDFQuoteLink.parse($0)?.page }, [3])
    }

    @MainActor
    func testHandlePDFQuoteLinkRestoresWorkbenchAndJumpsToPage() throws {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        let doc = DuoPDFDocumentTarget(title: "DesignDoc.pdf", url: URL(fileURLWithPath: "/tmp/DesignDoc.pdf"), totalPages: 10)
        coordinator.openPDF(doc, page: 1, on: vm)
        // 折叠回外屏收为胶囊。
        coordinator.collapseToOuterPill(on: vm)
        XCTAssertTrue(coordinator.isCollapsedToPill)
        XCTAssertFalse(vm.showArtifactPanel)

        let link = try XCTUnwrap(DuoPDFQuoteLink.url(page: 6, documentTitle: "DesignDoc.pdf"))
        XCTAssertTrue(coordinator.handlePDFQuoteLink(link, on: vm))
        XCTAssertTrue(vm.showArtifactPanel)
        XCTAssertFalse(coordinator.isCollapsedToPill)
        XCTAssertEqual(coordinator.activeTab, .pdf)
        XCTAssertEqual(coordinator.activePDF?.title, "DesignDoc.pdf")
        XCTAssertEqual(coordinator.currentPDFPage, 6)

        // 页码超出范围时钳到末页；非本协议链接不处理。
        _ = coordinator.handlePDFQuoteLink(try XCTUnwrap(DuoPDFQuoteLink.url(page: 99)), on: vm)
        XCTAssertEqual(coordinator.currentPDFPage, 10)
        XCTAssertFalse(coordinator.handlePDFQuoteLink(URL(string: "https://example.com")!, on: vm))

        let main = try readSource("Sources/Kown/Views/MainContentView.swift")
        XCTAssertTrue(main.contains(".environment(\\.openURL, OpenURLAction { url in"))
        XCTAssertTrue(main.contains("duoWorkbench.handlePDFQuoteLink(url, on: viewModel)"))
    }

    // MARK: - 7. MainContentView 按键重绘隔离与锚点

    /// 截取 `struct MainContentView` 到下一个顶层声明之间的源码。
    private func mainContentViewStructSource() throws -> String {
        let source = try readSource("Sources/Kown/Views/MainContentView.swift")
        let lines = source.components(separatedBy: "\n")
        guard let start = lines.firstIndex(where: { $0.hasPrefix("struct MainContentView") }) else {
            XCTFail("missing struct MainContentView")
            return ""
        }
        var end = lines.count
        for index in (start + 1)..<lines.count {
            let line = lines[index]
            if line.hasPrefix("struct ") || line.hasPrefix("private struct ") || line.hasPrefix("extension ")
                || line.hasPrefix("enum ") || line.hasPrefix("final class ") {
                end = index
                break
            }
        }
        return lines[start..<end].joined(separator: "\n")
    }

    func testMainContentViewBodyNeverReadsPromptDirectly() throws {
        let structSource = try mainContentViewStructSource()
        XCTAssertFalse(structSource.isEmpty)
        let readLines = structSource
            .components(separatedBy: "\n")
            .filter { $0.contains("viewModel.prompt") }
            .filter { line in
                // 仅允许赋值写入（如示例提问填入草稿），任何读取都会让 body 订阅每次按键。
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                return !(trimmed.hasPrefix("viewModel.prompt =") && !trimmed.hasPrefix("viewModel.prompt =="))
            }
        XCTAssertEqual(readLines, [], "MainContentView 不得直接读取 viewModel.prompt")
        XCTAssertFalse(structSource.contains("draftPrompt: viewModel.prompt"))
        XCTAssertTrue(structSource.contains("HandoffDraftBroadcasterView(viewModel: viewModel)"))

        let source = try readSource("Sources/Kown/Views/MainContentView.swift")
        XCTAssertTrue(source.contains("struct HandoffDraftBroadcasterView: View"))
        XCTAssertTrue(source.contains(".task(id: viewModel.prompt)"))
        XCTAssertEqual(HandoffDraftBroadcasterView.debounceNanoseconds, 600_000_000)
    }

    func testConversationBottomAnchorIsUnique() throws {
        let source = try readSource("Sources/Kown/Views/MainContentView.swift")
        XCTAssertEqual(MainContentView.conversationBottomAnchorID, "kown.conversation.bottom")
        XCTAssertFalse(source.contains(".id(\"bottom\")"))
        XCTAssertFalse(source.contains("scrollTo(\"bottom\""))
        XCTAssertTrue(source.contains(".id(Self.conversationBottomAnchorID)"))
    }

    func testChatColumnWidthBucketsAndAnchorRestore() {
        XCTAssertEqual(ChatColumnWidthBucket(width: 0), .unmeasured)
        XCTAssertEqual(ChatColumnWidthBucket(width: .nan), .unmeasured)
        XCTAssertEqual(ChatColumnWidthBucket(width: 442), .regular)
        XCTAssertEqual(ChatColumnWidthBucket(width: 380), .narrow)
        XCTAssertEqual(ChatColumnWidthBucket(width: 463), .regular)
        XCTAssertEqual(ChatColumnWidthBucket(width: 638), .wide)
        XCTAssertEqual(ChatColumnWidthBucket(width: 951), .extraWide)
        // 档内亚像素抖动不触发。
        XCTAssertEqual(ChatColumnWidthBucket(width: 638.2), ChatColumnWidthBucket(width: 640.7))
        XCTAssertTrue(ChatColumnWidthBucket.shouldRestoreReadingAnchor(from: .extraWide, to: .regular))
        XCTAssertFalse(ChatColumnWidthBucket.shouldRestoreReadingAnchor(from: .unmeasured, to: .wide))
        XCTAssertFalse(ChatColumnWidthBucket.shouldRestoreReadingAnchor(from: .wide, to: .wide))
    }

    // MARK: - 8. 冷启动空态与快配向导

    func testStorePreviewStageEntryReachableAtAllHeights() {
        XCTAssertEqual(EmptyStateLayout.storePreviewStageEntryStyle(availableHeight: 0), .card)
        XCTAssertEqual(EmptyStateLayout.storePreviewStageEntryStyle(availableHeight: 951), .card)
        // Duo 内屏横屏 ~669 / 外屏竖屏 ~678：矮窗口胶囊入口。
        XCTAssertEqual(EmptyStateLayout.storePreviewStageEntryStyle(availableHeight: 669), .capsule)
        XCTAssertEqual(EmptyStateLayout.storePreviewStageEntryStyle(availableHeight: 600), .capsule)
        // 外屏横屏 ~466：图标入口。
        XCTAssertEqual(EmptyStateLayout.storePreviewStageEntryStyle(availableHeight: 466), .icon)
    }

    func testOnboardingStageLaunchPicksModeByEnabledModelCount() {
        XCTAssertEqual(OnboardingStageLaunchPolicy.plan(enabledProvidersCount: 1), .init(mode: .direct, sendsImmediately: true))
        XCTAssertEqual(OnboardingStageLaunchPolicy.plan(enabledProvidersCount: 2), .init(mode: .council, sendsImmediately: true))
        XCTAssertEqual(OnboardingStageLaunchPolicy.plan(enabledProvidersCount: 5).mode, .council)
        XCTAssertFalse(OnboardingStageLaunchPolicy.plan(enabledProvidersCount: 0).sendsImmediately)

        XCTAssertTrue(EmptyStateSamplePromptPolicy.shouldPresentOnboarding(enabledProvidersCount: 0))
        XCTAssertFalse(EmptyStateSamplePromptPolicy.shouldPresentOnboarding(enabledProvidersCount: 1))
    }

    // MARK: - 9. 栈深红线

    func testTouchedShellViewsKeepPresentationStacksShallow() throws {
        let paths = [
            "Sources/Kown/Views/RootView.swift",
            "Sources/Kown/Views/Sidebar/SidebarView.swift",
            "Sources/Kown/Views/ModeTabsView.swift",
            "Sources/Kown/Views/FoldEscalationBannerView.swift",
            "Sources/Kown/Views/MainContentView.swift",
            "Sources/Kown/Views/EmptyStateCard.swift",
            "Sources/Kown/Views/OnboardingWizardView.swift"
        ]
        var violations: [String] = []
        for path in paths {
            let source = try readSource(path)
            let report = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.scan(source: source, relativePath: path)
            XCTAssertTrue(report.hasTypeErasureBoundary, "\(path) 缺少类型擦除边界")
            // 纯排版叶子链（font / padding / frame）沿用全仓 ≤ 12 门禁；生命周期 / 浮层 / 弹窗等重型修饰符单段 ≤ 4。
            if let heavy = report.maxHeavyChain, heavy.heavyModifiers.count > 4 {
                violations.append("[\(path):L\(heavy.startLine)-L\(heavy.endLine)] 连续 \(heavy.heavyModifiers.count) 个重型修饰符：\(heavy.summary)")
            }
            if let deepest = report.maxPresentationChain, deepest.presentationModifiers.count > 2 {
                violations.append("[\(path):L\(deepest.startLine)] 连续 \(deepest.presentationModifiers.count) 个弹窗修饰符")
            }
        }
        XCTAssertTrue(violations.isEmpty, violations.joined(separator: "\n"))
    }
}
