import Foundation
import CoreGraphics
import XCTest
@testable import Kown

/// Neon 第 03/05 路专项单元测试：
/// 覆盖 Duo Studio 上下半屏工作台、第 3 标签页 `.tool` 与焦点追踪、多模型 `ArtifactSourceCandidate` 与
/// Mermaid WebView 壳增量更新、实时音视频 Duo 分屏与镜头切换、双人播客锁屏/保活解耦、生图竞技场/盲测折痕双栏、
/// 知识图谱折痕排斥与缩放、CSV 首列冻结策略以及交付物 `951×669` 双栏判定。
final class NeonDuoOpt03StudioMultimodalTests: XCTestCase {

    // MARK: - Helpers

    private static var innerLandscapeContext: iPhoneDuoLayoutContext {
        iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize, // 951×669
            isSimulatedPreview: false
        )
    }

    private static var innerClamshellPortraitContext: iPhoneDuoLayoutContext {
        iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize, // 669×951
            isSimulatedPreview: false
        )
    }

    private static var outerCompactContext: iPhoneDuoLayoutContext {
        iPhoneDuoLayoutContext(
            posture: .outerCompact,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.outerLogicalSize, // 466×678
            isSimulatedPreview: false
        )
    }

    // MARK: - 1. Studio Workbench Tabs, Clamshell Compact & Focus Tracking

    @MainActor
    func testDuoWorkbenchTabIncludesToolTabAndFoldPillContinuity() {
        XCTAssertEqual(DuoWorkbenchTab.allCases, [.canvas, .pdf, .tool])
        XCTAssertEqual(DuoWorkbenchTab.tool.title, "交互工具")
        XCTAssertEqual(DuoWorkbenchTab.tool.symbol, "wand.and.stars")

        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        coordinator.openToolWorkbench(on: vm)

        XCTAssertEqual(coordinator.activeTab, .tool)
        XCTAssertTrue(vm.showArtifactPanel)
        XCTAssertFalse(coordinator.isCollapsedToPill)

        coordinator.collapseToOuterPill(on: vm)
        XCTAssertTrue(coordinator.isCollapsedToPill)
        XCTAssertFalse(vm.showArtifactPanel)
        XCTAssertEqual(coordinator.collapsedPillLabel, "恢复工具")
        XCTAssertEqual(coordinator.collapsedPillSymbol, "wand.and.stars")

        coordinator.restoreFromOuterPill(on: vm)
        XCTAssertFalse(coordinator.isCollapsedToPill)
        XCTAssertTrue(vm.showArtifactPanel)
        XCTAssertEqual(coordinator.activeTab, .tool)
    }

    @MainActor
    func testDuoWorkbenchCoordinatorTracksFocusedInputAcrossSources() {
        let coordinator = DuoWorkbenchCoordinator()
        XCTAssertFalse(coordinator.hasFocusedInputInWorkbench)

        coordinator.setWorkbenchInputFocused(true, source: "artifactPreview")
        XCTAssertTrue(coordinator.hasFocusedInputInWorkbench)

        coordinator.setWorkbenchInputFocused(true, source: "pdfJump")
        XCTAssertTrue(coordinator.hasFocusedInputInWorkbench)

        // 单个来源失焦但另一来源仍聚焦时，不应误关键盘避让
        coordinator.setWorkbenchInputFocused(false, source: "artifactPreview")
        XCTAssertTrue(coordinator.hasFocusedInputInWorkbench)

        coordinator.setWorkbenchInputFocused(false, source: "pdfJump")
        XCTAssertFalse(coordinator.hasFocusedInputInWorkbench)

        coordinator.setWorkbenchInputFocused(true, source: "generativeTool")
        XCTAssertTrue(coordinator.hasFocusedInputInWorkbench)
        coordinator.clearWorkbenchInputFocus()
        XCTAssertFalse(coordinator.hasFocusedInputInWorkbench)
    }

    func testClamshellCompactLayoutDetectionFor669x951And951x669() {
        // 显式指定上半屏
        XCTAssertTrue(DuoPDFWorkbenchPolicy.usesClamshellCompactLayout(
            isExplicitClamshellTopPane: true,
            isInnerUnfolded: true,
            hingeAxis: .vertical,
            containerHeight: 669
        ))
        // 669×951 横向折痕态自动识别
        XCTAssertTrue(DuoPDFWorkbenchPolicy.usesClamshellCompactLayout(
            isExplicitClamshellTopPane: false,
            isInnerUnfolded: true,
            hingeAxis: .horizontal,
            containerHeight: 463.5
        ))
        // 高度 < 500pt 自动收敛
        XCTAssertTrue(DuoPDFWorkbenchPolicy.usesClamshellCompactLayout(
            isExplicitClamshellTopPane: false,
            isInnerUnfolded: false,
            hingeAxis: nil,
            containerHeight: 463
        ))
        // 951×669 书本竖直折痕（高度 669pt）保持标准完整工具栏
        XCTAssertFalse(DuoPDFWorkbenchPolicy.usesClamshellCompactLayout(
            isExplicitClamshellTopPane: false,
            isInnerUnfolded: true,
            hingeAxis: .vertical,
            containerHeight: 669
        ))
    }

    // MARK: - 2. Single-Pass ArtifactExtractor & Multi-Model ArtifactSourceCandidate

    func testArtifactExtractorSinglePassExtractsRenderableAndDataTogether() {
        let markdown = """
        下面给出架构图、交互网页与数据表：

        ```mermaid
        graph TD
            A[外屏 5.4] --> B[内屏 7.6]
        ```

        ```csv
        指标,数值
        Q1,120
        Q2,185
        ```

        ```html
        <div>Live preview
        """

        let result = ArtifactExtractor.extractAllArtifacts(markdown)
        XCTAssertEqual(result.renderable.count, 2)
        XCTAssertEqual(result.renderable[0].kind, .mermaid)
        XCTAssertTrue(result.renderable[0].isClosed)
        XCTAssertEqual(result.renderable[1].kind, .html)
        XCTAssertFalse(result.renderable[1].isClosed)

        XCTAssertEqual(result.data.count, 1)
        XCTAssertEqual(result.data[0].kind, .csvTable)
        XCTAssertEqual(result.data[0].csvTable?.rowCount, 2)
    }

    func testArtifactSourceCandidateAutoSelectsModel2WhenModel1HasNoCodeBlock() {
        let model1 = ArtifactSourceCandidate(
            id: "turn:1:panel:m1",
            label: "GPT-5",
            text: "这是一段纯文字架构分析，没有输出代码块。"
        )
        let model2 = ArtifactSourceCandidate(
            id: "turn:1:panel:m2",
            label: "Claude",
            text: "```mermaid\ngraph LR\nA-->B\n```"
        )
        let chair = ArtifactSourceCandidate(
            id: "turn:1:chair",
            label: "主席综合",
            text: "```html\n<h1>综合结论</h1>\n```"
        )

        XCTAssertFalse(model1.hasArtifacts)
        XCTAssertTrue(model2.hasArtifacts)
        XCTAssertEqual(model2.pillLabel, "Claude · 1")

        let resolved = ArtifactSourceCandidate.resolveSelectedID(
            from: [model1, model2, chair],
            preferredID: nil
        )
        XCTAssertEqual(resolved, model2.id)

        // 用户手动切换到主席综合后保持选择
        let sticky = ArtifactSourceCandidate.resolveSelectedID(
            from: [model1, model2, chair],
            preferredID: chair.id
        )
        XCTAssertEqual(sticky, chair.id)

        // 若之前选中的 Model 1 无产物但 Model 2 刚流出了产物，自动切到 Model 2
        let promoted = ArtifactSourceCandidate.resolveSelectedID(
            from: [model1, model2],
            preferredID: model1.id
        )
        XCTAssertEqual(promoted, model2.id)
    }

    func testArtifactSourceCandidateDataResolverPicksDataBearingModel() {
        let htmlOnly = ArtifactSourceCandidate(
            id: "m1",
            label: "Model 1",
            text: "```html\n<p>Hi</p>\n```"
        )
        let csvModel = ArtifactSourceCandidate(
            id: "m2",
            label: "Model 2",
            text: "```csv\n项目,营收\nA,10\nB,20\n```"
        )

        let picked = ArtifactSourceCandidate.resolveDataArtifactCandidate(from: [htmlOnly, csvModel])
        XCTAssertEqual(picked?.id, csvModel.id)
        XCTAssertEqual(picked?.dataCount, 1)
    }

    // MARK: - 3. SVG Viewport & Mermaid Shell Incremental JS Protocol

    func testArtifactHTMLBuilderSVGDocumentIncludesViewportMeta() {
        let block = ArtifactBlock(id: 0, kind: .svg, source: "<svg viewBox=\"0 0 100 100\"></svg>", isClosed: true)
        let html = ArtifactHTMLBuilder.document(for: block, dark: true)

        XCTAssertTrue(html.contains("<meta name=\"viewport\" content=\"width=device-width, initial-scale=1, maximum-scale=5\">"))
        XCTAssertTrue(html.contains("#1c1c1e"))
        XCTAssertTrue(html.contains("<svg viewBox=\"0 0 100 100\"></svg>"))
    }

    func testArtifactHTMLBuilderMermaidShellAndIncrementalScriptProtocol() {
        let shell = ArtifactHTMLBuilder.mermaidShellDocument(scriptBody: "window.mermaid = {};", dark: false)
        XCTAssertTrue(shell.contains("window.__kownRenderMermaid"))
        XCTAssertTrue(shell.contains("id=\"mermaid-root\""))
        XCTAssertTrue(shell.contains("window.mermaid = {};"))
        XCTAssertTrue(shell.contains("maximum-scale=5"))

        let src = "graph TD\n  A[\"Hello \\\"Duo\\\"\"] --> B[Done]"
        let scriptDark = ArtifactHTMLBuilder.mermaidIncrementalUpdateScript(source: src, dark: true)
        XCTAssertTrue(scriptDark.contains("window.__kownRenderMermaid"))
        XCTAssertTrue(scriptDark.contains("\"dark\""))
        XCTAssertTrue(scriptDark.contains("\\n"))
        XCTAssertTrue(scriptDark.contains("Hello"))

        let scriptLight = ArtifactHTMLBuilder.mermaidIncrementalUpdateScript(source: "graph LR\nA-->B", dark: false)
        XCTAssertTrue(scriptLight.contains("\"default\""))
    }

    // MARK: - 4. Realtime Audio/Video Duo Split & Camera Facing

    func testRealtimeCameraFacingAndDuoSplitModes() {
        XCTAssertEqual(RealtimeCameraFacing.back.toggled, .front)
        XCTAssertEqual(RealtimeCameraFacing.front.toggled, .back)

        XCTAssertEqual(
            RealtimeVoiceDuoLayout.splitMode(for: Self.innerClamshellPortraitContext),
            .clamshellTopBottom
        )
        XCTAssertEqual(
            RealtimeVoiceDuoLayout.splitMode(for: Self.innerLandscapeContext),
            .bookSideBySide
        )
        XCTAssertEqual(
            RealtimeVoiceDuoLayout.splitMode(for: Self.outerCompactContext),
            .compactStack
        )

        XCTAssertGreaterThanOrEqual(
            RealtimeVoiceDuoLayout.controlMinHeight(for: .clamshellTopBottom, isIOS: true),
            48
        )
        XCTAssertGreaterThanOrEqual(
            RealtimeVoiceDuoLayout.controlMinHeight(for: .compactStack, isIOS: true),
            44
        )
    }

    // MARK: - 5. Podcast Lock-Screen Now Playing & BackgroundAudioKeepalive Decoupling

    func testPodcastNowPlayingSnapshotAndAudioSessionPolicies() {
        let ep = PodcastEpisode(
            id: UUID(),
            title: "iPhone Duo 架构简报",
            summary: "测试摘要",
            audioFileName: "ep.m4a",
            duration: 360,
            chapters: [PodcastChapter(id: UUID(), title: "开场概览", startTime: 0, endTime: 180, startLineIndex: 0)],
            timedLines: [],
            createdAt: Date()
        )

        let playing = PodcastAudioSessionPolicy.buildNowPlayingSnapshot(
            episode: ep,
            currentChapterTitle: "开场概览",
            duration: 360,
            currentTime: 42,
            playbackRate: 1.5,
            isPlaying: true
        )
        XCTAssertEqual(playing?.title, "iPhone Duo 架构简报")
        XCTAssertEqual(playing?.artist, "开场概览")
        XCTAssertEqual(playing?.effectiveNowPlayingRate, 1.5)

        let paused = PodcastAudioSessionPolicy.buildNowPlayingSnapshot(
            episode: ep,
            currentChapterTitle: nil,
            duration: 360,
            currentTime: 42,
            playbackRate: 1.5,
            isPlaying: false
        )
        XCTAssertEqual(paused?.artist, "Kown 双人播客简报")
        XCTAssertEqual(paused?.effectiveNowPlayingRate, 0.0)

        let cleared = PodcastAudioSessionPolicy.buildNowPlayingSnapshot(
            episode: nil,
            currentChapterTitle: nil,
            duration: 0,
            currentTime: 0,
            playbackRate: 1.0,
            isPlaying: false
        )
        XCTAssertNil(cleared)

        XCTAssertTrue(PodcastAudioSessionPolicy.shouldResumeAfterInterruption(
            ended: true, shouldResumeOption: true, wasPlayingBeforeInterruption: true
        ))
        XCTAssertFalse(PodcastAudioSessionPolicy.shouldResumeAfterInterruption(
            ended: true, shouldResumeOption: true, wasPlayingBeforeInterruption: false
        ))
        XCTAssertTrue(PodcastAudioSessionPolicy.shouldPauseForOldDeviceUnavailable(
            isOldDeviceUnavailable: true, isPlaying: true
        ))
        XCTAssertFalse(PodcastAudioSessionPolicy.shouldPauseForOldDeviceUnavailable(
            isOldDeviceUnavailable: false, isPlaying: true
        ))
    }

    func testBackgroundAudioKeepaliveDoesNotClobberActivePodcastSession() {
        XCTAssertFalse(BackgroundAudioKeepalive.shouldAcquireKeepaliveSession(isPodcastPlaying: true))
        XCTAssertTrue(BackgroundAudioKeepalive.shouldAcquireKeepaliveSession(isPodcastPlaying: false))

        XCTAssertFalse(BackgroundAudioKeepalive.shouldDeactivateSharedSessionOnStop(
            wasKeepaliveActive: true,
            isPodcastPlaying: true
        ))
        XCTAssertTrue(BackgroundAudioKeepalive.shouldDeactivateSharedSessionOnStop(
            wasKeepaliveActive: true,
            isPodcastPlaying: false
        ))
        XCTAssertFalse(BackgroundAudioKeepalive.shouldDeactivateSharedSessionOnStop(
            wasKeepaliveActive: false,
            isPodcastPlaying: false
        ))
    }

    @MainActor
    func testPodcastPlayerControllerDismissClearsState() {
        let controller = PodcastPlayerController.shared
        controller.dismissPlayer()
        XCTAssertNil(controller.currentEpisode)
        XCTAssertFalse(controller.isPlaying)
        XCTAssertEqual(controller.currentTime, 0)
        XCTAssertEqual(controller.duration, 0)
    }

    // MARK: - 6. Image Arena Grid, Before/After Compare & Blind Taste Hinge Alignment

    func testImageArenaGridPolicyAlignsWithVerticalHingeAndOffsetSplitRatio() {
        // 全宽 951×669：2 列 + 24pt 折痕安全槽
        let fullDuo = ImageArenaDuoLayoutPolicy.gridSpec(
            orderCount: 4,
            duoContext: Self.innerLandscapeContext,
            containerWidth: 915,
            embeddedInHalfPane: false
        )
        XCTAssertEqual(fullDuo.columns, 2)
        XCTAssertEqual(fullDuo.spacing, iPhoneDuoSpec.innerHingeSafeGutter)

        // 右半屏 431pt：紧凑 2 列
        let halfDuo = ImageArenaDuoLayoutPolicy.gridSpec(
            orderCount: 2,
            duoContext: Self.innerLandscapeContext,
            containerWidth: 431,
            embeddedInHalfPane: true
        )
        XCTAssertEqual(halfDuo.columns, 2)

        // 外屏 358pt：单列铺满
        let outer = ImageArenaDuoLayoutPolicy.gridSpec(
            orderCount: 3,
            duoContext: Self.outerCompactContext,
            containerWidth: 358,
            embeddedInHalfPane: false
        )
        XCTAssertEqual(outer.columns, 1)

        // 拉帘对比在竖直折痕下偏置至 0.38 避开 0.5 物理折痕
        XCTAssertEqual(ImageArenaDuoLayoutPolicy.initialCompareSplitRatio(hasVerticalHinge: true), 0.38, accuracy: 0.001)
        XCTAssertEqual(ImageArenaDuoLayoutPolicy.initialCompareSplitRatio(hasVerticalHinge: false), 0.50, accuracy: 0.001)
    }

    func testBlindTasteLayoutPolicySideBySideAndPortraitStacking() {
        XCTAssertTrue(BlindTasteLayoutPolicy.usesSideBySide(
            duoContext: Self.innerLandscapeContext,
            availableWidth: 951
        ))
        XCTAssertEqual(
            BlindTasteLayoutPolicy.columnSpacing(duoContext: Self.innerLandscapeContext),
            iPhoneDuoSpec.innerHingeSafeGutter
        )

        // 669×951 竖屏必须单列堆叠
        XCTAssertFalse(BlindTasteLayoutPolicy.usesSideBySide(
            duoContext: Self.innerClamshellPortraitContext,
            availableWidth: 669
        ))
        // 466×678 外屏单列
        XCTAssertFalse(BlindTasteLayoutPolicy.usesSideBySide(
            duoContext: Self.outerCompactContext,
            availableWidth: 382
        ))
    }

    // MARK: - 7. Knowledge Graph Hinge Repulsion, Margins & Zoom

    @MainActor
    func testKnowledgeGraphLayoutAvoidsVerticalHingeAndPreservesSafeMargins() {
        let nodes = (0..<12).map { i in
            GraphNode(
                id: "n\(i)",
                kind: i % 3 == 0 ? .knowledge : (i % 3 == 1 ? .conversation : .memory),
                title: "节点 \(i)",
                subtitle: "副标题",
                embedText: "内容 \(i)",
                refID: nil
            )
        }
        let edges = [
            GraphEdge(a: "n0", b: "n1", weight: 0.8),
            GraphEdge(a: "n1", b: "n2", weight: 0.7),
            GraphEdge(a: "n3", b: "n4", weight: 0.65)
        ]
        let graph = KnowledgeGraph(nodes: nodes, edges: edges)
        let canvas = CGSize(width: 951, height: 669)
        let positions = KnowledgeGraphView.computeLayout(
            graph: graph,
            canvas: canvas,
            avoidVerticalHinge: true,
            hingeHalfClearance: 36
        )

        XCTAssertEqual(positions.count, nodes.count)
        let midX = canvas.width / 2
        for (id, p) in positions {
            XCTAssertGreaterThanOrEqual(p.x, KnowledgeGraphLayout.horizontalMargin - 0.5, "节点 \(id) 超出左安全边距")
            XCTAssertLessThanOrEqual(p.x, canvas.width - KnowledgeGraphLayout.horizontalMargin + 0.5, "节点 \(id) 超出右安全边距")
            XCTAssertGreaterThanOrEqual(p.y, KnowledgeGraphLayout.topMargin - 0.5, "节点 \(id) 超出顶安全边距")
            XCTAssertLessThanOrEqual(p.y, canvas.height - KnowledgeGraphLayout.bottomMargin + 0.5, "节点 \(id) 超出底安全边距")
            XCTAssertGreaterThanOrEqual(abs(p.x - midX), 35.5, "节点 \(id) 落入竖直物理折痕槽中")
        }

        XCTAssertEqual(KnowledgeGraphLayout.clampedZoom(0.1), KnowledgeGraphLayout.minZoomScale)
        XCTAssertEqual(KnowledgeGraphLayout.clampedZoom(5.0), KnowledgeGraphLayout.maxZoomScale)
        XCTAssertEqual(KnowledgeGraphLayout.clampedZoom(.nan), 1.0)
    }

    // MARK: - 8. Interactive CSV Table Column Fitting & First-Column Freezing

    func testInteractiveCSVTableLayoutFitsFourOrFewerAndFreezesWideTables() {
        // 3 列在 411pt Duo 半屏下等分铺满，无需冻结与横滑
        let threeCols = InteractiveCSVTableLayoutPolicy.resolve(columnCount: 3, availableWidth: 411)
        XCTAssertFalse(threeCols.freezesFirstColumn)
        XCTAssertEqual(threeCols.firstColumnWidth, 136)
        XCTAssertEqual(threeCols.scrollableColumnWidth, 136)

        // 4 列在 306pt 外屏下保底 84pt
        let fourColsOuter = InteractiveCSVTableLayoutPolicy.resolve(columnCount: 4, availableWidth: 306)
        XCTAssertFalse(fourColsOuter.freezesFirstColumn)
        XCTAssertEqual(fourColsOuter.firstColumnWidth, 84)

        // 6 列在 411pt 半屏下冻结第 0 列（≤ 132pt）
        let sixCols = InteractiveCSVTableLayoutPolicy.resolve(columnCount: 6, availableWidth: 411)
        XCTAssertTrue(sixCols.freezesFirstColumn)
        XCTAssertLessThanOrEqual(sixCols.firstColumnWidth, 132)
        XCTAssertGreaterThanOrEqual(sixCols.firstColumnWidth, 88)
        XCTAssertEqual(sixCols.pageSize, 40)
    }

    // MARK: - 9. Deliverable Studio 951×669 Dual-Pane Threshold Fix

    func testDeliverableStudioLayoutEnablesSideBySideOn951ptDuoInnerLandscape() {
        // 历史静态阈值 964pt 保持兼容
        XCTAssertEqual(DeliverableStudioLayout.sideBySideMinimumWidth, 964)
        XCTAssertFalse(DeliverableStudioLayout.usesSideBySide(availableWidth: 951))

        // 951×669 Duo 展开态命中折痕 50/50 双栏（根治 13pt 失配）
        XCTAssertTrue(DeliverableStudioLayout.usesDuoHingeSideBySide(
            availableWidth: 951,
            duoContext: Self.innerLandscapeContext
        ))
        XCTAssertTrue(DeliverableStudioLayout.usesSideBySide(
            availableWidth: 951,
            duoContext: Self.innerLandscapeContext
        ))

        // 669×951 竖屏与 466×678 外屏保持单列
        XCTAssertFalse(DeliverableStudioLayout.usesSideBySide(
            availableWidth: 669,
            duoContext: Self.innerClamshellPortraitContext
        ))
        XCTAssertFalse(DeliverableStudioLayout.usesSideBySide(
            availableWidth: 466,
            duoContext: Self.outerCompactContext
        ))
    }
}
