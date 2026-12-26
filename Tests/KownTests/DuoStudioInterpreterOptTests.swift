import XCTest
import SwiftUI
import PDFKit
@testable import Kown

/// 覆盖 iPhone Duo 专项优化 Track 2：
/// 1. `DuoInterpreterView` 折痕方向判定（7.6" 横屏纵向折痕 vs 竖屏横向折痕）、180° 顶缘安全避让与 44pt 触控规范；
/// 2. `PDFWorkbenchView` & `DuoWorkbenchHostView` 手势捏合缩放同步防弹回、延迟首次跳页（bounds.width > 0）、后台异步 PDF 加载与 323pt 窄半屏阈值；
/// 3. `FoldEscalationBannerView` & `AppViewModel+DuoEscalation` 8 秒自动收起竞态修复（升舱中 / 报错时不消失，空闲时正常收起）。
final class DuoStudioInterpreterOptTests: XCTestCase {

    // MARK: - 1. 同传折痕方向、180° 顶缘安全避让与 44pt 热区规范

    func testInterpreterSplitAxisResolvesVerticalCreaseOnlyForUnfoldedLandscape() {
        XCTAssertEqual(DuoInterpreterSessionState.centralCreaseHeight, 24)
        XCTAssertEqual(DuoInterpreterSessionState.centralCreaseWidth, 24)

        // 7.6" 内屏横屏（951×669, width > height）→ 左右并排 + 24pt 纵向折痕安全槽。
        XCTAssertEqual(
            DuoInterpreterSessionState.resolveSplitAxis(
                posture: .innerUnfolded,
                containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize
            ),
            .verticalCrease
        )

        // 7.6" 内屏竖屏（669×951, height > width）→ 上下半屏 + 24pt 横向折痕安全槽。
        XCTAssertEqual(
            DuoInterpreterSessionState.resolveSplitAxis(
                posture: .innerUnfolded,
                containerSize: iPhoneDuoSpec.innerLogicalPortraitSize
            ),
            .horizontalCrease
        )

        // 正方形或非法尺寸安全回退为上下横向折痕。
        XCTAssertEqual(
            DuoInterpreterSessionState.resolveSplitAxis(
                posture: .innerUnfolded,
                containerSize: CGSize(width: 700, height: 700)
            ),
            .horizontalCrease
        )
        XCTAssertEqual(
            DuoInterpreterSessionState.resolveSplitAxis(
                posture: .innerUnfolded,
                containerSize: .zero
            ),
            .horizontalCrease
        )
        XCTAssertEqual(
            DuoInterpreterSessionState.resolveSplitAxis(
                posture: .innerUnfolded,
                containerSize: CGSize(width: CGFloat.nan, height: 600)
            ),
            .horizontalCrease
        )

        // 5.4" 外屏（无论竖屏还是横屏）与桌面宽屏保持上下横向折痕。
        XCTAssertEqual(
            DuoInterpreterSessionState.resolveSplitAxis(
                posture: .outerCompact,
                containerSize: CGSize(width: 678, height: 466)
            ),
            .horizontalCrease
        )
        XCTAssertEqual(
            DuoInterpreterSessionState.resolveSplitAxis(
                posture: .desktopWide,
                containerSize: CGSize(width: 1280, height: 800)
            ),
            .horizontalCrease
        )
    }

    func testInterpreterPartnerTopEdgeAvoidanceAndTouchTargetMetrics() {
        let rotatedIOS = DuoInterpreterSessionState.partnerTopEdgeSafePadding(isRotated180: true, isIOS: true)
        let uprightIOS = DuoInterpreterSessionState.partnerTopEdgeSafePadding(isRotated180: false, isIOS: true)
        let rotatedMac = DuoInterpreterSessionState.partnerTopEdgeSafePadding(isRotated180: true, isIOS: false)
        let uprightMac = DuoInterpreterSessionState.partnerTopEdgeSafePadding(isRotated180: false, isIOS: false)

        // 180° 倒置后靠近屏幕顶缘（灵动岛 / Sheet 顶部拖动条）一侧必须留出更充裕的安全避让内边距。
        XCTAssertGreaterThan(rotatedIOS, uprightIOS)
        XCTAssertGreaterThanOrEqual(rotatedIOS, 28)
        XCTAssertGreaterThan(rotatedMac, uprightMac)

        // 我方 5 颗控制按钮与对方内联语种切换项最小触控热区 ≥ 44pt。
        XCTAssertGreaterThanOrEqual(DuoInterpreterSessionState.minimumControlTouchTarget, 44)
    }

    // MARK: - 2. 升舱横幅 8 秒自动收起竞态修复

    @MainActor
    func testEscalationAutoDismissCancelsWhenEscalatingCompareStarts() async {
        let coordinator = DuoWorkbenchCoordinator()
        let candidate = makeSampleEscalationCandidate()

        coordinator.presentFoldEscalation(candidate, autoDismissAfter: 0.08)
        XCTAssertNotNil(coordinator.escalationCandidate)
        XCTAssertTrue(coordinator.hasScheduledAutoDismissTask)
        XCTAssertTrue(coordinator.shouldAllowEscalationAutoDismiss)

        // 模拟进入升舱执行（如慢速推理模型耗时 > 8 秒）：立即取消自动收起任务。
        coordinator.isEscalatingCompare = true
        XCTAssertFalse(coordinator.hasScheduledAutoDismissTask)
        XCTAssertFalse(coordinator.shouldAllowEscalationAutoDismiss)

        // 超过原定自动收起时间后，横幅与加载态依然保留，不会突然消失。
        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(coordinator.escalationCandidate?.id, candidate.id)
        XCTAssertTrue(coordinator.isEscalatingCompare)

        coordinator.isEscalatingCompare = false
        coordinator.clearEscalationBanner()
    }

    @MainActor
    func testEscalationAutoDismissCancelsOnErrorFromEscalateDirectTurnToCompare() async {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        let primary = ProviderConfig(
            id: UUID(),
            displayName: "DeepSeek-R1-Long-Reasoning-Model",
            kind: .openAICompatible,
            model: "deepseek-r1",
            enabled: true,
            vendor: "deepseek"
        )
        vm.providers = [primary]

        let turn = Turn(
            prompt: "请分析分布式锁的租约续期边界",
            systemPrompt: "",
            responses: [primary.id.uuidString: "可通过独立看门狗协程续期。"],
            providerSnapshot: [primary.id.uuidString: primary],
            panelOrder: [primary.id.uuidString]
        )
        let conv = Conversation(title: "分布式锁", mode: .direct, turns: [turn])
        vm.conversations = [conv]
        vm.selectedConversationID = conv.id
        vm.activeMode = .direct

        let candidate = DuoFoldEscalationCandidate(
            id: turn.id,
            conversationID: conv.id,
            turnID: turn.id,
            prompt: turn.prompt,
            primaryProvider: primary,
            secondaryProvider: nil,
            hasCompletedPrimaryAnswer: true,
            canEscalateToCouncil: false
        )
        coordinator.presentFoldEscalation(candidate, autoDismissAfter: 0.08)
        XCTAssertTrue(coordinator.hasScheduledAutoDismissTask)

        // 仅 1 个启用模型触发升舱报错：应立即取消自动收起任务并保留横幅与错误信息。
        let escalatedID = vm.escalateDirectTurnToCompare(turnID: turn.id, coordinator: coordinator)
        XCTAssertNil(escalatedID)
        XCTAssertNotNil(coordinator.escalationError)
        XCTAssertFalse(coordinator.hasScheduledAutoDismissTask)
        XCTAssertFalse(coordinator.shouldAllowEscalationAutoDismiss)

        try? await Task.sleep(nanoseconds: 180_000_000)
        XCTAssertEqual(coordinator.escalationCandidate?.id, candidate.id)
        XCTAssertNotNil(coordinator.escalationError)

        coordinator.clearEscalationBanner()
    }

    @MainActor
    func testEscalationAutoDismissCompletesWhenIdleAndErrorFree() async {
        let coordinator = DuoWorkbenchCoordinator()
        let candidate = makeSampleEscalationCandidate()

        coordinator.presentFoldEscalation(candidate, autoDismissAfter: 0.06)
        XCTAssertNotNil(coordinator.escalationCandidate)
        XCTAssertTrue(coordinator.hasScheduledAutoDismissTask)

        try? await Task.sleep(nanoseconds: 160_000_000)
        XCTAssertNil(coordinator.escalationCandidate)
        XCTAssertFalse(coordinator.hasScheduledAutoDismissTask)
    }

    @MainActor
    func testPresentFoldEscalationDoesNotScheduleAutoDismissWhileEscalating() async {
        let coordinator = DuoWorkbenchCoordinator()
        let candidate = makeSampleEscalationCandidate()

        coordinator.isEscalatingCompare = true
        coordinator.presentFoldEscalation(candidate, autoDismissAfter: 0.06)
        XCTAssertFalse(coordinator.hasScheduledAutoDismissTask)

        try? await Task.sleep(nanoseconds: 140_000_000)
        XCTAssertEqual(coordinator.escalationCandidate?.id, candidate.id)

        coordinator.isEscalatingCompare = false
        coordinator.clearEscalationBanner()
    }

    // MARK: - 3. PDF 缩放状态同步、防回环与延迟首次跳页

    @MainActor
    func testPDFZoomGestureSyncTurnsOffAutoScalesAndClampsBounds() {
        let coordinator = DuoWorkbenchCoordinator()
        XCTAssertTrue(coordinator.pdfAutoScales)
        XCTAssertEqual(coordinator.pdfZoomScale, 1.0, accuracy: 0.001)

        // 用户捏合缩放到 1.75x：自动关闭 autoScales 并持久化倍率，避免左侧流式刷新弹回。
        coordinator.syncPDFZoomFromUserGesture(scale: 1.75)
        XCTAssertFalse(coordinator.pdfAutoScales)
        XCTAssertEqual(coordinator.pdfZoomScale, 1.75, accuracy: 0.001)

        // 边界钳制：[0.25, 4.0]，忽略非法值。
        coordinator.syncPDFZoomFromUserGesture(scale: 0.05)
        XCTAssertEqual(coordinator.pdfZoomScale, DuoPDFWorkbenchPolicy.minZoomScale, accuracy: 0.001)

        coordinator.syncPDFZoomFromUserGesture(scale: 9.5)
        XCTAssertEqual(coordinator.pdfZoomScale, DuoPDFWorkbenchPolicy.maxZoomScale, accuracy: 0.001)

        coordinator.syncPDFZoomFromUserGesture(scale: .nan)
        XCTAssertEqual(coordinator.pdfZoomScale, DuoPDFWorkbenchPolicy.maxZoomScale, accuracy: 0.001)

        // 重置适配与精确倍率设置。
        coordinator.resetPDFAutoScale()
        XCTAssertTrue(coordinator.pdfAutoScales)
        XCTAssertEqual(coordinator.pdfZoomScale, 1.0, accuracy: 0.001)

        coordinator.setPDFZoomScale(1.25)
        XCTAssertFalse(coordinator.pdfAutoScales)
        XCTAssertEqual(coordinator.pdfZoomScale, 1.25, accuracy: 0.001)
    }

    func testPDFScaleNotificationHeuristicFiltersAutoScaleResizeNoise() {
        // autoScales 下系统按视口宽度自适应重算（reported ≈ fit）不视为用户捏合。
        XCTAssertFalse(
            DuoPDFWorkbenchPolicy.shouldTreatScaleNotificationAsUserGesture(
                reportedScale: 0.525,
                scaleFactorForSizeToFit: 0.520,
                isCurrentlyAutoScaling: true
            )
        )

        // 用户明显捏合偏离 fit → 识别为用户手势缩放。
        XCTAssertTrue(
            DuoPDFWorkbenchPolicy.shouldTreatScaleNotificationAsUserGesture(
                reportedScale: 1.35,
                scaleFactorForSizeToFit: 0.520,
                isCurrentlyAutoScaling: true
            )
        )

        // 已处于手动缩放模式时，任意有效倍率变化均回写。
        XCTAssertTrue(
            DuoPDFWorkbenchPolicy.shouldTreatScaleNotificationAsUserGesture(
                reportedScale: 0.525,
                scaleFactorForSizeToFit: 0.520,
                isCurrentlyAutoScaling: false
            )
        )

        // 无效缩放值忽略。
        XCTAssertFalse(
            DuoPDFWorkbenchPolicy.shouldTreatScaleNotificationAsUserGesture(
                reportedScale: 0,
                scaleFactorForSizeToFit: 1.0,
                isCurrentlyAutoScaling: false
            )
        )
    }

    @MainActor
    func testPDFKitCoordinatorDefersInitialPageNavigationUntilBoundsWidthPositive() {
        let doc = makeInMemoryMultiPagePDF(pageCount: 4)
        let pdfView = DuoLayoutAwarePDFView(frame: .zero)
        let coordinator = PDFKitCanvasView.Coordinator(
            onDocumentLoaded: nil,
            onPageChanged: nil,
            onSelectionChanged: nil,
            onScaleChanged: nil
        )
        coordinator.attach(to: pdfView)
        coordinator.withProgrammaticState {
            pdfView.document = doc
        }

        // 视口宽度为 0 时：暂缓跳页，不锁定 lastAppliedPage，防止折展恢复漂回第 1 页。
        coordinator.applyTargetPage(3, to: pdfView)
        XCTAssertNil(coordinator.lastAppliedPage)
        XCTAssertEqual(coordinator.pendingTargetPage, 3)

        // 布局完成获得非零宽度（模拟 7.6" 竖屏半宽 323pt）：自动执行 pending 跳页并锁定第 3 页。
        pdfView.frame = CGRect(x: 0, y: 0, width: 323, height: 680)
        coordinator.handleLayoutReady(size: pdfView.bounds.size)
        XCTAssertEqual(coordinator.lastAppliedPage, 3)
        XCTAssertNil(coordinator.pendingTargetPage)
        if let currentPage = pdfView.currentPage {
            XCTAssertEqual(doc.index(for: currentPage) + 1, 3)
        }
    }

    @MainActor
    func testPDFKitCoordinatorScaleNotificationRespectsProgrammaticGuard() async {
        let doc = makeInMemoryMultiPagePDF(pageCount: 2)
        let pdfView = DuoLayoutAwarePDFView(frame: CGRect(x: 0, y: 0, width: 464, height: 680))
        var reportedScales: [CGFloat] = []

        let coordinator = PDFKitCanvasView.Coordinator(
            onDocumentLoaded: nil,
            onPageChanged: nil,
            onSelectionChanged: nil,
            onScaleChanged: { scale in
                reportedScales.append(scale)
            }
        )
        coordinator.attach(to: pdfView)
        coordinator.desiredAutoScales = false
        coordinator.withProgrammaticState {
            pdfView.document = doc
            pdfView.autoScales = false
            pdfView.scaleFactor = 1.6
            // 程序化改写护栏激活期间的通知不应回传，彻底防止回环。
            NotificationCenter.default.post(name: .PDFViewScaleChanged, object: pdfView)
        }

        try? await Task.sleep(nanoseconds: 40_000_000)
        XCTAssertTrue(reportedScales.isEmpty)

        // 护栏解除后模拟用户手势缩放（PDFView 自身及通知去重）：应成功回写最新 scaleFactor 且不重复刷写。
        pdfView.scaleFactor = 1.85
        NotificationCenter.default.post(name: .PDFViewScaleChanged, object: pdfView)
        try? await Task.sleep(nanoseconds: 60_000_000)
        XCTAssertEqual(reportedScales.count, 1)
        XCTAssertEqual(reportedScales[0], 1.85, accuracy: 0.02)
    }

    // MARK: - 4. PDF 后台异步加载与 7.6" 竖屏半宽（323pt）响应式阈值

    func testPDFAsyncDocumentLoaderLoadsValidTempPDFAndHandlesMissingFile() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-pdf-opt-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let pdfURL = tempDir.appendingPathComponent("sample-3p.pdf")
        let generated = makeInMemoryMultiPagePDF(pageCount: 3)
        XCTAssertTrue(generated.write(to: pdfURL))

        let loaded = await DuoPDFDocumentLoader.load(url: pdfURL)
        XCTAssertEqual(loaded.url, pdfURL)
        XCTAssertNotNil(loaded.document)
        XCTAssertEqual(loaded.pageCount, 3)
        XCTAssertFalse(loaded.isLocked)

        let missingURL = tempDir.appendingPathComponent("does-not-exist.pdf")
        let missing = await DuoPDFDocumentLoader.load(url: missingURL)
        XCTAssertNil(missing.document)
        XCTAssertEqual(missing.pageCount, 0)
    }

    func testDuoWorkbenchNarrowHalfScreen323ptToolbarAndBadgeThresholds() {
        // 7.6" 竖屏内屏半宽 323pt (< 360pt)：收敛缩放按钮为单颗 Menu，隐藏 "Duo Studio" 徽章。
        XCTAssertEqual(DuoPDFWorkbenchPolicy.compactToolbarThresholdWidth, 360)
        XCTAssertTrue(DuoPDFWorkbenchPolicy.usesCompactToolbar(availableWidth: 323))
        XCTAssertTrue(DuoPDFWorkbenchPolicy.usesCompactZoomMenu(availableWidth: 323))
        XCTAssertFalse(DuoPDFWorkbenchPolicy.showsStudioBadge(isInnerUnfolded: true, availableWidth: 323))

        // 边界 359pt vs 360pt。
        XCTAssertTrue(DuoPDFWorkbenchPolicy.usesCompactToolbar(availableWidth: 359))
        XCTAssertFalse(DuoPDFWorkbenchPolicy.usesCompactToolbar(availableWidth: 360))
        XCTAssertTrue(DuoPDFWorkbenchPolicy.showsStudioBadge(isInnerUnfolded: true, availableWidth: 360))

        // 7.6" 横屏内屏半宽 464pt (>= 360pt)：完整显示 - / 适配 / + 与 "Duo Studio" 徽章。
        XCTAssertFalse(DuoPDFWorkbenchPolicy.usesCompactZoomMenu(availableWidth: 464))
        XCTAssertTrue(DuoPDFWorkbenchPolicy.showsStudioBadge(isInnerUnfolded: true, availableWidth: 464))
        XCTAssertFalse(DuoPDFWorkbenchPolicy.showsStudioBadge(isInnerUnfolded: false, availableWidth: 464))

        // 无效宽度安全回退。
        XCTAssertFalse(DuoPDFWorkbenchPolicy.usesCompactToolbar(availableWidth: 0))
        XCTAssertFalse(DuoPDFWorkbenchPolicy.usesCompactToolbar(availableWidth: .nan))
        XCTAssertFalse(DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: 0))
        XCTAssertFalse(DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: .nan))
        XCTAssertTrue(DuoPDFWorkbenchPolicy.canCommitInitialPageNavigation(boundsWidth: 323))

        // iOS 最小触控热区标准仍为 44pt。
        XCTAssertEqual(iPhoneDuoChromeMetrics.resolvedTouchTarget(isIOS: true), 44)
    }

    // MARK: - 辅助工厂

    private func makeSampleEscalationCandidate() -> DuoFoldEscalationCandidate {
        let primary = ProviderConfig(
            id: UUID(),
            displayName: "DeepSeek-R1-Distill-Qwen-32B",
            kind: .openAICompatible,
            model: "deepseek-r1",
            enabled: true,
            vendor: "deepseek"
        )
        let secondary = ProviderConfig(
            id: UUID(),
            displayName: "Anthropic Claude Sonnet 4.6 Extended Thinking",
            kind: .anthropic,
            model: "claude-sonnet-4-6",
            enabled: true
        )
        let turnID = UUID()
        return DuoFoldEscalationCandidate(
            id: turnID,
            conversationID: UUID(),
            turnID: turnID,
            prompt: "对比两种状态机方案的并发安全性",
            primaryProvider: primary,
            secondaryProvider: secondary,
            hasCompletedPrimaryAnswer: true,
            canEscalateToCouncil: true
        )
    }

    private func makeInMemoryMultiPagePDF(pageCount: Int) -> PDFDocument {
        let doc = PDFDocument()
        for index in 0..<max(1, pageCount) {
            let page = PDFPage()
            doc.insert(page, at: index)
        }
        return doc
    }
}
