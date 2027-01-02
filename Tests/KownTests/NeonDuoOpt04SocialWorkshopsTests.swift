import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// Neon 优化第 04/05 路全量回归与几何验收单测：
/// 1. 统一 `SocialWorkshopSplitMode` 折痕轴向几何引擎（466×678 外屏 / 951×669 竖折痕含居中与偏移弹窗 / 669×951 横折痕）；
/// 2. 海报舞台 50/50 物理折痕对齐（根治 +71.5pt 偏心压折痕）与 `PosterGlanceFittedPreview <= 1.0` 缩放封顶；
/// 3. `DuoAnchoredSharePresenter` 与 `DuoSharePopoverAnchorPolicy` 物理折痕避让 + 全线 iOS 分享导出闭环；
/// 4. 5.4" 外屏 84pt 状态列回收、全出血背景、84pt 键盘态迷你预览条与 960pt 首帧闪跳消除；
/// 5. 跨折展状态保活（`AnyLayout`、`WKWebView`、`showingCompactEditorSheet` 移交、常驻 MP4 进度条）与单层 Chrome + WorkspaceHub 内屏双栏。
final class NeonDuoOpt04SocialWorkshopsTests: XCTestCase {

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static func readSource(_ relativePath: String) throws -> String {
        let url = repoRootURL.appendingPathComponent("Sources/Kown/\(relativePath)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    private static func makeInnerLandscapeContext() -> iPhoneDuoLayoutContext {
        iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            isSimulatedPreview: false
        )
    }

    private static func makeInnerPortraitContext() -> iPhoneDuoLayoutContext {
        iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize,
            isSimulatedPreview: false
        )
    }

    private static func makeViewport(for context: iPhoneDuoLayoutContext) -> DuoViewportMetrics {
        DuoViewportMetrics(
            size: context.containerSize,
            safeAreaTop: 0,
            safeAreaLeading: 0,
            safeAreaBottom: 0,
            safeAreaTrailing: 0,
            globalOriginY: 0,
            hingeRectInViewport: DuoHingeGeometry.rect(
                posture: context.posture,
                containerSize: context.containerSize,
                hingeGutter: context.hingeGutter
            )
        )
    }

    // MARK: - 1. SocialWorkshopSplitMode 折痕轴向几何引擎

    func testSplitModeResolvesOuterCompactAsSingleColumn() {
        let outer = iPhoneDuoLayoutContext.defaultOuterCompact
        let viewport = Self.makeViewport(for: outer)
        let mode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: outer,
            viewport: viewport,
            containerFrameInGlobal: CGRect(origin: .zero, size: iPhoneDuoSpec.outerLogicalSize)
        )
        XCTAssertEqual(mode, .singleColumn)
        XCTAssertTrue(mode.isSingleColumn)
        XCTAssertFalse(mode.isSideBySide)
        XCTAssertFalse(mode.isHorizontalHingeSplit)
    }

    func testSplitModeAlignsVerticalHinge5050OnFullInnerLandscape() {
        let inner = Self.makeInnerLandscapeContext()
        let viewport = Self.makeViewport(for: inner)
        let frame = CGRect(origin: .zero, size: iPhoneDuoSpec.innerLogicalLandscapeSize)

        let mode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: inner,
            viewport: viewport,
            containerFrameInGlobal: frame
        )
        guard case .verticalHingeSideBySide(let left, let gutter, let right) = mode else {
            return XCTFail("Expected .verticalHingeSideBySide on 951×669, got \(mode)")
        }
        XCTAssertEqual(gutter, 24)
        XCTAssertEqual(left + gutter + right, 951, accuracy: 0.001)
        XCTAssertLessThanOrEqual(abs(left - right), 1)
        // 物理折痕中心 475.5pt，左栏右缘 + 半槽宽应落于 475.5 ± 0.5pt
        XCTAssertEqual(left + gutter * 0.5, 475.5, accuracy: 0.5)
    }

    func testSplitModeAlignsVerticalHingeInsideCenteredAndOffsetPageSheet() {
        let inner = Self.makeInnerLandscapeContext()
        let viewport = Self.makeViewport(for: inner)

        // 居中 .presentationSizing(.page) Sheet：宽 712pt，位于 x = 119.5..831.5
        let centeredFrame = CGRect(x: 119.5, y: 20, width: 712, height: 629)
        let centeredMode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: inner,
            viewport: viewport,
            containerFrameInGlobal: centeredFrame
        )
        guard case .verticalHingeSideBySide(let cLeft, let cGutter, let cRight) = centeredMode else {
            return XCTFail("Expected .verticalHingeSideBySide for centered page sheet, got \(centeredMode)")
        }
        XCTAssertEqual(cGutter, 24)
        XCTAssertEqual(cLeft + cGutter + cRight, 712, accuracy: 0.001)
        XCTAssertEqual(centeredFrame.minX + cLeft + cGutter * 0.5, 475.5, accuracy: 0.5)

        // 非对称偏移 Sheet：位于 x = 80..880（宽 800pt）
        let offsetFrame = CGRect(x: 80, y: 20, width: 800, height: 629)
        let offsetMode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: inner,
            viewport: viewport,
            containerFrameInGlobal: offsetFrame
        )
        guard case .verticalHingeSideBySide(let oLeft, let oGutter, let oRight) = offsetMode else {
            return XCTFail("Expected .verticalHingeSideBySide for offset sheet, got \(offsetMode)")
        }
        XCTAssertEqual(oGutter, 24)
        XCTAssertEqual(oLeft + oGutter + oRight, 800, accuracy: 0.001)
        XCTAssertEqual(offsetFrame.minX + oLeft + oGutter * 0.5, 475.5, accuracy: 0.5)
    }

    func testSplitModeSwitchesToHorizontalHingeTopBottomOn669x951PortraitInner() {
        let innerPortrait = Self.makeInnerPortraitContext()
        let viewport = Self.makeViewport(for: innerPortrait)

        // 全屏 669×951：不得再画正交假竖槽，必须走水平折痕上下分屏
        let fullFrame = CGRect(origin: .zero, size: iPhoneDuoSpec.innerLogicalPortraitSize)
        let fullMode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: innerPortrait,
            viewport: viewport,
            containerFrameInGlobal: fullFrame
        )
        guard case .horizontalHingeTopBottom(let upper, let gutter, let lower) = fullMode else {
            return XCTFail("Expected .horizontalHingeTopBottom on 669×951, got \(fullMode)")
        }
        XCTAssertTrue(fullMode.isHorizontalHingeSplit)
        XCTAssertFalse(fullMode.isSideBySide)
        XCTAssertEqual(gutter, 24)
        XCTAssertEqual(upper + gutter + lower, 951, accuracy: 0.001)
        XCTAssertEqual(upper + gutter * 0.5, 475.5, accuracy: 0.5)

        // 顶栏下方偏移容器（y = 80, h = 871）：水平折痕槽中心仍精准对齐窗口 y = 475.5
        let offsetFrame = CGRect(x: 0, y: 80, width: 669, height: 871)
        let offsetMode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: innerPortrait,
            viewport: viewport,
            containerFrameInGlobal: offsetFrame
        )
        guard case .horizontalHingeTopBottom(let oUpper, let oGutter, let oLower) = offsetMode else {
            return XCTFail("Expected .horizontalHingeTopBottom for offset vertical body, got \(offsetMode)")
        }
        XCTAssertEqual(oUpper + oGutter + oLower, 871, accuracy: 0.001)
        XCTAssertEqual(offsetFrame.minY + oUpper + oGutter * 0.5, 475.5, accuracy: 0.5)
    }

    func testSplitModeDegradesToSingleColumnWhenContainerTooNarrowOrShort() {
        let innerLandscape = Self.makeInnerLandscapeContext()
        let landscapeViewport = Self.makeViewport(for: innerLandscape)
        XCTAssertEqual(
            SocialStudioSheetChromeSpec.resolveSplitMode(
                context: innerLandscape,
                viewport: landscapeViewport,
                containerFrameInGlobal: CGRect(x: 0, y: 0, width: 520, height: 669)
            ),
            .singleColumn
        )

        let innerPortrait = Self.makeInnerPortraitContext()
        let portraitViewport = Self.makeViewport(for: innerPortrait)
        XCTAssertEqual(
            SocialStudioSheetChromeSpec.resolveSplitMode(
                context: innerPortrait,
                viewport: portraitViewport,
                containerFrameInGlobal: CGRect(x: 0, y: 0, width: 669, height: 500)
            ),
            .singleColumn
        )

        XCTAssertEqual(
            SocialStudioSheetChromeSpec.resolveSplitMode(
                context: innerLandscape,
                viewport: landscapeViewport,
                containerFrameInGlobal: .zero
            ),
            .singleColumn
        )
    }

    func testSplitModeDesktopWideReturnsAsymmetricLayout() {
        let desktop = iPhoneDuoLayoutContext.defaultDesktop
        let mode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: desktop,
            viewport: .zero,
            containerFrameInGlobal: CGRect(x: 0, y: 0, width: 1280, height: 800),
            desktopInspectorWidth: 392
        )
        XCTAssertEqual(mode, .desktopAsymmetric(gutterWidth: 16, inspectorWidth: 392))
        XCTAssertTrue(mode.isSideBySide)
    }

    // MARK: - 2. 海报舞台 50/50 折痕对齐与 1.0x 缩放封顶

    func testGlancePosterSplitModeEliminatesAsymmetric71ptCreaseOffset() {
        let innerLandscape = Self.makeInnerLandscapeContext()
        let landscapeViewport = Self.makeViewport(for: innerLandscape)
        let mode = GlancePosterWorkshopLayout.resolveSplitMode(
            context: innerLandscape,
            viewport: landscapeViewport,
            containerFrameInGlobal: CGRect(origin: .zero, size: iPhoneDuoSpec.innerLogicalLandscapeSize)
        )
        guard case .verticalHingeSideBySide(let previewW, let gutter, let controlsW) = mode else {
            return XCTFail("Expected .verticalHingeSideBySide for GlancePoster on 951×669, got \(mode)")
        }
        // 旧版 535 : 24 : 392 偏心 +71.5pt；新版严格 463 : 24 : 464 贴合 463.5..487.5pt 物理折痕
        XCTAssertEqual(gutter, 24)
        XCTAssertLessThanOrEqual(abs(previewW - controlsW), 1)
        XCTAssertEqual(previewW + gutter * 0.5, 475.5, accuracy: 0.5)

        // 669×951 横折痕切为上下分屏
        let innerPortrait = Self.makeInnerPortraitContext()
        let portraitMode = GlancePosterWorkshopLayout.resolveSplitMode(
            context: innerPortrait,
            viewport: Self.makeViewport(for: innerPortrait),
            containerFrameInGlobal: CGRect(origin: .zero, size: iPhoneDuoSpec.innerLogicalPortraitSize)
        )
        XCTAssertTrue(portraitMode.isHorizontalHingeSplit)
    }

    func testAllWorkshopLayoutResolversRespectHingeAxisOn951x669And669x951() {
        let landscape = Self.makeInnerLandscapeContext()
        let landscapeVP = Self.makeViewport(for: landscape)
        let landscapeRect = CGRect(origin: .zero, size: iPhoneDuoSpec.innerLogicalLandscapeSize)

        let portrait = Self.makeInnerPortraitContext()
        let portraitVP = Self.makeViewport(for: portrait)
        let portraitRect = CGRect(origin: .zero, size: iPhoneDuoSpec.innerLogicalPortraitSize)

        let landscapeModes: [SocialWorkshopSplitMode] = [
            SocialMediaHubLayoutPolicy.resolveSplitMode(context: landscape, viewport: landscapeVP, containerFrameInGlobal: landscapeRect),
            SocialCarouselStudioLayout.resolveSplitMode(context: landscape, viewport: landscapeVP, containerFrameInGlobal: landscapeRect),
            WeChatStudioLayoutMetrics.resolveSplitMode(context: landscape, viewport: landscapeVP, containerFrameInGlobal: landscapeRect),
            SocialHotTopicRadarLayout.resolveSplitMode(context: landscape, viewport: landscapeVP, containerFrameInGlobal: landscapeRect),
            SocialQuoteStudioLayoutPolicy.resolveSplitMode(context: landscape, viewport: landscapeVP, containerFrameInGlobal: landscapeRect)
        ]
        for mode in landscapeModes {
            guard case .verticalHingeSideBySide(let l, let g, let r) = mode else {
                XCTFail("Expected .verticalHingeSideBySide on 951×669, got \(mode)")
                continue
            }
            XCTAssertEqual(g, 24)
            XCTAssertEqual(l + g + r, 951, accuracy: 0.001)
            XCTAssertEqual(l + g * 0.5, 475.5, accuracy: 0.5)
        }

        let portraitModes: [SocialWorkshopSplitMode] = [
            SocialMediaHubLayoutPolicy.resolveSplitMode(context: portrait, viewport: portraitVP, containerFrameInGlobal: portraitRect),
            SocialCarouselStudioLayout.resolveSplitMode(context: portrait, viewport: portraitVP, containerFrameInGlobal: portraitRect),
            WeChatStudioLayoutMetrics.resolveSplitMode(context: portrait, viewport: portraitVP, containerFrameInGlobal: portraitRect),
            SocialHotTopicRadarLayout.resolveSplitMode(context: portrait, viewport: portraitVP, containerFrameInGlobal: portraitRect),
            SocialQuoteStudioLayoutPolicy.resolveSplitMode(context: portrait, viewport: portraitVP, containerFrameInGlobal: portraitRect)
        ]
        for mode in portraitModes {
            XCTAssertTrue(mode.isHorizontalHingeSplit, "Expected horizontal hinge top-bottom split on 669×951, got \(mode)")
        }
    }

    @MainActor
    func testPosterGlanceFittedPreviewScaleFactorCapsAtOnePointZero() {
        // 宽舞台下不向上拉伸（过去 1.35x 会导致海报边缘发虚）
        let oversizedScale = PosterGlanceFittedPreview.resolvedScaleFactor(
            canvasWidth: 360,
            fixedCanvasSize: CGSize(width: 360, height: 480),
            availableWidth: 900,
            availableHeight: 1200
        )
        XCTAssertEqual(oversizedScale, 1.0, accuracy: 0.0001)

        // 窄舞台下按最小边等比缩小
        let constrainedScale = PosterGlanceFittedPreview.resolvedScaleFactor(
            canvasWidth: 420,
            fixedCanvasSize: CGSize(width: 420, height: 560),
            availableWidth: 315,
            availableHeight: 560
        )
        XCTAssertEqual(constrainedScale, 0.75, accuracy: 0.0001)

        // 动态长图（fixedCanvasSize == nil）同样封顶 1.0
        let dynamicScale = PosterGlanceFittedPreview.resolvedScaleFactor(
            canvasWidth: 400,
            fixedCanvasSize: nil,
            availableWidth: 800,
            availableHeight: 800
        )
        XCTAssertEqual(dynamicScale, 1.0, accuracy: 0.0001)
    }

    // MARK: - 3. 锚点分享折痕避让策略

    func testDuoSharePopoverAnchorPolicyAvoidsVerticalAndHorizontalPhysicalHinge() {
        // 951×669 竖折痕（463.5..487.5）：兜底锚点落于右半屏且远离中线 ≥ 32pt
        let vBounds = CGRect(origin: .zero, size: iPhoneDuoSpec.innerLogicalLandscapeSize)
        let vHinge = CGRect(x: 463.5, y: 0, width: 24, height: 669)
        let vAnchor = DuoSharePopoverAnchorPolicy.fallbackSourceRect(
            hostBounds: vBounds,
            hingeRectInWindow: vHinge
        )
        XCTAssertGreaterThanOrEqual(abs(vAnchor.midX - vHinge.midX), 32)
        XCTAssertTrue(vBounds.contains(vAnchor))

        // 若 hostBounds 窄到 75% 恰好靠近竖折痕，也必须向右偏移避开折痕
        let nearHingeHinge = CGRect(x: 700, y: 0, width: 24, height: 669)
        let shiftedV = DuoSharePopoverAnchorPolicy.fallbackSourceRect(
            hostBounds: vBounds,
            hingeRectInWindow: nearHingeHinge
        )
        XCTAssertGreaterThanOrEqual(abs(shiftedV.midX - nearHingeHinge.midX), 32)

        // 669×951 横折痕（y = 463.5..487.5）：若底部落点靠近横折痕则自动避让
        let hBounds = CGRect(x: 0, y: 0, width: 669, height: 560)
        let hHinge = CGRect(x: 0, y: 463.5, width: 669, height: 24)
        let hAnchor = DuoSharePopoverAnchorPolicy.fallbackSourceRect(
            hostBounds: hBounds,
            hingeRectInWindow: hHinge
        )
        XCTAssertGreaterThanOrEqual(abs(hAnchor.midY - hHinge.midY), 32)
        XCTAssertTrue(hBounds.contains(hAnchor))
    }

    // MARK: - 4. 键盘态 84pt 迷你预览条、首帧兜底与单层 Chrome

    func testSocialPreviewStripSpecShrinksTo84ptWhenKeyboardVisibleAndKeeps112ptManual() {
        XCTAssertEqual(SocialWorkshopPreviewStripSpec.keyboardCollapsedStripHeight, 84)
        XCTAssertEqual(SocialWorkshopPreviewStripSpec.stripHeight(keyboardVisible: true), 84)
        XCTAssertEqual(SocialWorkshopPreviewStripSpec.thumbnailMaxHeight(keyboardVisible: true), 68)
        XCTAssertEqual(SocialWorkshopPreviewStripSpec.stripHeight(keyboardVisible: false), 112)
        XCTAssertTrue(
            SocialWorkshopPreviewStripSpec.collapsedStripHeightRange.contains(
                SocialWorkshopPreviewStripSpec.collapsedStripHeight
            )
        )
    }

    func testEffectiveContainerFrameFallsBackToDuoContextEliminating960ptFlash() throws {
        let outer = iPhoneDuoLayoutContext.defaultOuterCompact
        let fallback = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: .zero,
            fallbackContext: outer
        )
        XCTAssertEqual(fallback.size, iPhoneDuoSpec.outerLogicalSize)

        let measured = CGRect(x: 120, y: 40, width: 712, height: 610)
        let preferred = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: measured,
            fallbackContext: outer
        )
        XCTAssertEqual(preferred, measured)

        let carouselSource = try Self.readSource("Views/Social/SocialCarouselStudioView.swift")
        XCTAssertFalse(
            carouselSource.contains("containerWidth: CGFloat = 960"),
            "SocialCarouselStudioView 不应硬编码 960pt 首帧宽度导致闪跳"
        )
    }

    func testWorkspaceHubUsesInnerSplitOnlyForNonSocialVerticalHinge() {
        let landscape = Self.makeInnerLandscapeContext()
        let portrait = Self.makeInnerPortraitContext()
        let outer = iPhoneDuoLayoutContext.defaultOuterCompact

        // 951×669 非社媒工具启用左目录 + 24pt 折痕槽 + 右内容双栏
        XCTAssertTrue(WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(context: landscape, selectedTool: .podcastStudio))
        XCTAssertTrue(WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(context: landscape, selectedTool: .safeShareStudio))
        XCTAssertTrue(WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(context: landscape, selectedTool: .duoInterpreter))

        // 951×669 选中社媒工坊时全宽交还子工坊 50/50 双栏
        XCTAssertFalse(WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(context: landscape, selectedTool: .socialMediaHub))
        XCTAssertFalse(WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(context: landscape, selectedTool: .socialXhsCarousel))
        XCTAssertFalse(WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(context: landscape, selectedTool: .socialWechatStudio))

        // 669×951 横折痕与 466×678 外屏不启左目录竖双栏
        XCTAssertFalse(WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(context: portrait, selectedTool: .podcastStudio))
        XCTAssertFalse(WorkspaceHubChromePolicy.usesDuoInnerSplitLayout(context: outer, selectedTool: .podcastStudio))
    }

    func testSocialWorkshopChromeHostEmbeddedFlagAndShortcutMapping() {
        XCTAssertFalse(SocialWorkshopChromeHost.standalone.isEmbedded)
        XCTAssertTrue(SocialWorkshopChromeHost.routerSheet.isEmbedded)
        XCTAssertTrue(SocialWorkshopChromeHost.workspaceHubEmbedded.isEmbedded)

        XCTAssertEqual(WorkspaceHubTool.socialXhsCarousel.mappedSocialWorkshopSlot, .xhsCarousel)
        XCTAssertEqual(WorkspaceHubTool.socialWechatStudio.mappedSocialWorkshopSlot, .wechatMoments)
        XCTAssertEqual(WorkspaceHubTool.socialThreadComposer.mappedSocialWorkshopSlot, .xThreadWeibo)
        XCTAssertEqual(WorkspaceHubTool.socialVideoTeleprompter.mappedSocialWorkshopSlot, .videoTeleprompter)
        XCTAssertEqual(WorkspaceHubTool.socialAudiogramQuote.mappedSocialWorkshopSlot, .podcastAudiogram)
        XCTAssertEqual(WorkspaceHubTool.socialHotTopicRadar.mappedSocialWorkshopSlot, .hotTopicRadar)
        XCTAssertNil(WorkspaceHubTool.socialMediaHub.mappedSocialWorkshopSlot)
        XCTAssertNil(WorkspaceHubTool.podcastStudio.mappedSocialWorkshopSlot)
    }

    // MARK: - 5. 源码级 P0–P2 闭环防回归门禁

    func testAllTargetWorkshopsReplacedBareActivitySheetsWithDuoAnchoredSharePresenter() throws {
        let removedBareSheets: [(path: String, forbiddenSymbol: String)] = [
            ("Views/GlancePosterShareSheetView.swift", "PosterGlanceActivitySheet"),
            ("Views/Social/SocialCarouselStudioView.swift", "SocialCarouselActivitySheet"),
            ("Views/Social/SocialThreadComposerView.swift", "SocialThreadActivitySheet"),
            ("Views/Social/SocialQuoteAndAudiogramView.swift", "SocialShareActivitySheet")
        ]
        for item in removedBareSheets {
            let source = try Self.readSource(item.path)
            XCTAssertFalse(source.contains(item.forbiddenSymbol), "[\(item.path)] 应移除裸 UIActivityViewController sheet 包装 \(item.forbiddenSymbol)")
            XCTAssertTrue(source.contains("DuoAnchoredSharePresenter.present("), "[\(item.path)] 应接入 DuoAnchoredSharePresenter")
        }

        // 4 大社媒工坊 + 播客 + Platform.swift iOS 分享闭环验证
        let shareConnectedFiles = [
            "Platform.swift",
            "Views/Social/WeChatPublishingStudioView.swift",
            "Views/Social/ShortVideoTeleprompterView.swift",
            "Views/Social/SocialStudioRouterSheet.swift",
            "Views/Social/SocialMediaHubView.swift",
            "Views/Social/SocialHotTopicRadarView.swift",
            "Views/Social/CreatorVoiceMatrixView.swift",
            "Views/WorkspaceHubView.swift"
        ]
        for relPath in shareConnectedFiles {
            let source = try Self.readSource(relPath)
            XCTAssertTrue(source.contains("DuoAnchoredSharePresenter.present("), "[\(relPath)] 缺少 DuoAnchoredSharePresenter iOS 分享闭环")
        }
    }

    func testFullBleedBackgroundsAndOuterStatusColumnReclaimAreWiredAcrossAllWorkshops() throws {
        let reclaimFiles = [
            "Views/Social/SocialStudioRouterSheet.swift",
            "Views/Social/SocialMediaHubView.swift",
            "Views/Social/SocialCarouselStudioView.swift",
            "Views/Social/SocialThreadComposerView.swift",
            "Views/Social/WeChatPublishingStudioView.swift",
            "Views/Social/ShortVideoTeleprompterView.swift",
            "Views/Social/SocialHotTopicRadarView.swift",
            "Views/Social/CreatorVoiceMatrixView.swift",
            "Views/Social/SocialQuoteAndAudiogramView.swift",
            "Views/GlancePosterShareSheetView.swift",
            "Views/WorkspaceHubView.swift"
        ]
        for relPath in reclaimFiles {
            let source = try Self.readSource(relPath)
            XCTAssertTrue(
                source.contains("kownSocialReclaimOuterStatusColumn()"),
                "[\(relPath)] 缺少 5.4\" 外屏 84pt 状态列回收修饰符"
            )
        }

        let posterSource = try Self.readSource("Views/GlancePosterShareSheetView.swift")
        XCTAssertTrue(posterSource.contains(".ignoresSafeArea()\n        .kownEraseToAnyView()"))
        XCTAssertTrue(posterSource.contains(".kownSocialFullBleedWindowBackground()"))

        let quoteSource = try Self.readSource("Views/Social/SocialQuoteAndAudiogramView.swift")
        XCTAssertTrue(quoteSource.contains(".ignoresSafeArea()\n        .kownEraseToAnyView()"))
        XCTAssertTrue(quoteSource.contains(".kownSocialFullBleedWindowBackground()"))
        XCTAssertTrue(quoteSource.contains("previewStageWidth = newWidth"))
    }

    func testCrossFoldStatePreservationAndNarrowScreenSafetyGuards() throws {
        // SocialMediaHubView：展开自动关闭外屏编辑 Sheet
        let hubSource = try Self.readSource("Views/Social/SocialMediaHubView.swift")
        XCTAssertTrue(hubSource.contains("showingCompactEditorSheet = false"))
        XCTAssertTrue(hubSource.contains("DuoHingeGutterDivider"))

        // WeChat：AnyLayout 保活 WKWebView + 外屏键盘迷你预览条
        let wechatSource = try Self.readSource("Views/Social/WeChatPublishingStudioView.swift")
        XCTAssertTrue(wechatSource.contains("AnyLayout("))
        XCTAssertTrue(wechatSource.contains("kownTrackSoftKeyboard"))
        XCTAssertTrue(wechatSource.contains("wechatOfficialMiniPreviewStrip"))
        XCTAssertTrue(wechatSource.contains("momentsMiniPreviewStrip"))

        // SocialQuoteAndAudiogramView：常驻 MP4 进度条 + AnyLayout
        let quoteSource = try Self.readSource("Views/Social/SocialQuoteAndAudiogramView.swift")
        XCTAssertTrue(quoteSource.contains("AnyLayout("))
        let rootStart = try XCTUnwrap(quoteSource.range(of: "private var rootContainer: AnyView {"))
        let headerStart = try XCTUnwrap(quoteSource.range(of: "private var studioHeader: AnyView {"))
        let rootBody = quoteSource[rootStart.upperBound..<headerStart.lowerBound]
        XCTAssertTrue(rootBody.contains("mp4ExportProgressCard(progress)"), "MP4 进度条应常驻于底部操作栏上方")

        // ShortVideoTeleprompterView：提词顶栏 ViewThatFits + 盲操台窄高弹性缩放
        let videoSource = try Self.readSource("Views/Social/ShortVideoTeleprompterView.swift")
        XCTAssertTrue(videoSource.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(videoSource.contains("isTightHeight"))
        XCTAssertTrue(videoSource.contains("DuoHingeGutterDivider"))

        // CreatorVoiceMatrixView：外屏水平边距 + headerRow ViewThatFits
        let voiceSource = try Self.readSource("Views/Social/CreatorVoiceMatrixView.swift")
        XCTAssertTrue(voiceSource.contains("ViewThatFits(in: .horizontal)"))
        XCTAssertTrue(voiceSource.contains("AnyLayout("))
    }
}
