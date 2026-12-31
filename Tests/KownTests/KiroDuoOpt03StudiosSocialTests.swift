import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// iPhone Duo 深度优化第 03 路回归测试：
/// 1. 180° 面对面同传：内外屏折痕厚度、横向折痕对齐窗口真实中线、纵向折痕视角模式与防锁屏成对管理；
/// 2. 全部社媒工坊 `onClose` 透传不穿透（点「完成」只返回上一级，不关掉整个工作台）；
/// 3. `SocialStudioRouterSheet` `initialWorkshop` 首帧直达、零嵌套子 Sheet；Workspace Hub 内嵌工坊身份与紧凑 Chrome；
/// 4. 短视频提词器近镜头分屏的折痕轴向判定、物理中线对齐与盲拍「返回分镜」二次确认；
/// 5. PDF 选区引用页码与防连点去重、横向拖拽防吞滚动判定。
final class KiroDuoOpt03StudiosSocialTests: XCTestCase {

    // MARK: - 1. 同传内外屏与折痕轴向视角策略

    func testInterpreterUsesThinDividerOnOuterScreenAndPhysicalCreaseOnInnerScreen() {
        XCTAssertFalse(DuoInterpreterSessionState.usesPhysicalCrease(posture: .outerCompact))
        XCTAssertFalse(DuoInterpreterSessionState.usesPhysicalCrease(posture: .desktopWide))
        XCTAssertTrue(DuoInterpreterSessionState.usesPhysicalCrease(posture: .innerUnfolded))

        XCTAssertEqual(DuoInterpreterSessionState.creaseThickness(posture: .outerCompact), 1)
        XCTAssertEqual(DuoInterpreterSessionState.creaseThickness(posture: .desktopWide), 1)
        XCTAssertEqual(DuoInterpreterSessionState.creaseThickness(posture: .innerUnfolded), 24)
        XCTAssertLessThan(
            DuoInterpreterSessionState.paneContentSpacing(posture: .outerCompact),
            DuoInterpreterSessionState.paneContentSpacing(posture: .innerUnfolded)
        )

        // 外屏 678pt 高：1pt 分隔条比原 24pt 假折痕多还给译文区 23pt。
        let outer = DuoInterpreterSessionState.creaseLayout(
            containerExtent: 678,
            containerOriginInWindow: 0,
            windowMidline: nil,
            creaseThickness: DuoInterpreterSessionState.creaseThickness(posture: .outerCompact)
        )
        XCTAssertEqual(outer.creaseThickness, 1)
        XCTAssertEqual(outer.partnerExtent + outer.creaseThickness + outer.selfExtent, 678, accuracy: 0.001)
        XCTAssertEqual(outer.partnerExtent, outer.selfExtent, accuracy: 1)
    }

    func testInterpreterHorizontalCreaseAlignsWithWindowMidlineInsideOffsetSheet() {
        // 669×951 内屏竖握（折痕横在两人中间），同传 Sheet 顶边位于窗口 y = 60，可用高度 891。
        let viewport = DuoViewportMetrics(
            size: iPhoneDuoSpec.innerLogicalPortraitSize,
            safeAreaTop: 0,
            safeAreaLeading: 0,
            safeAreaBottom: 0,
            safeAreaTrailing: 0,
            globalOriginY: 0
        )
        let midline = DuoInterpreterSessionState.windowMidline(viewport: viewport)
        XCTAssertEqual(midline ?? 0, 475.5, accuracy: 0.001)

        let layout = DuoInterpreterSessionState.creaseLayout(
            containerExtent: 891,
            containerOriginInWindow: 60,
            windowMidline: midline,
            creaseThickness: 24
        )
        XCTAssertEqual(layout.creaseThickness, 24)
        XCTAssertEqual(layout.partnerExtent + layout.creaseThickness + layout.selfExtent, 891, accuracy: 0.001)
        // 折痕中心（窗口坐标）与物理中线误差 ≤ 0.5pt，而非容器局部中线 445.5 + 60 = 505.5。
        XCTAssertEqual(60 + layout.creaseCenter, 475.5, accuracy: 0.5)
        XCTAssertLessThan(layout.partnerExtent, layout.selfExtent)

        // 缺失视口度量时安全退回容器局部中线。
        XCTAssertNil(DuoInterpreterSessionState.windowMidline(viewport: .zero))
        let fallback = DuoInterpreterSessionState.creaseLayout(
            containerExtent: 891,
            containerOriginInWindow: 60,
            windowMidline: nil,
            creaseThickness: 24
        )
        XCTAssertEqual(fallback.creaseCenter, 445.5, accuracy: 0.5)

        // 极端偏移下夹取，保证上下半屏都 ≥ 最小可读高度。
        let clamped = DuoInterpreterSessionState.creaseLayout(
            containerExtent: 500,
            containerOriginInWindow: 400,
            windowMidline: 475.5,
            creaseThickness: 24
        )
        XCTAssertGreaterThanOrEqual(clamped.partnerExtent, DuoInterpreterSessionState.minimumPaneExtent)
        XCTAssertGreaterThanOrEqual(clamped.selfExtent, DuoInterpreterSessionState.minimumPaneExtent)
    }

    func testInterpreterVerticalCreaseDefaultsToUprightAndSupportsFacingModes() {
        // 951×669 左右分屏：默认并坐正向，不再强行把窄左栏 180° 倒置。
        let state = DuoInterpreterSessionState()
        XCTAssertEqual(state.verticalFacingMode, .sideBySideUpright)
        XCTAssertEqual(state.paneRotationDegrees(side: .partnerSide, splitAxis: .verticalCrease), 0)
        XCTAssertEqual(state.paneRotationDegrees(side: .selfSide, splitAxis: .verticalCrease), 0)

        XCTAssertEqual(
            DuoInterpreterSessionState.paneRotationDegrees(
                side: .partnerSide, splitAxis: .verticalCrease,
                faceToFaceRotated: true, verticalFacingMode: .outwardOpposed90
            ),
            90
        )
        XCTAssertEqual(
            DuoInterpreterSessionState.paneRotationDegrees(
                side: .selfSide, splitAxis: .verticalCrease,
                faceToFaceRotated: true, verticalFacingMode: .outwardOpposed90
            ),
            -90
        )
        XCTAssertEqual(
            DuoInterpreterSessionState.paneRotationDegrees(
                side: .partnerSide, splitAxis: .verticalCrease,
                faceToFaceRotated: false, verticalFacingMode: .faceToFace180
            ),
            180
        )
        XCTAssertEqual(
            DuoInterpreterSessionState.paneRotationDegrees(
                side: .selfSide, splitAxis: .verticalCrease,
                faceToFaceRotated: true, verticalFacingMode: .faceToFace180
            ),
            0
        )

        // 669×951 上下分屏：上半屏 180° 朝向对面，下半屏正向朝向自己；关闭面对面后同向。
        XCTAssertEqual(state.paneRotationDegrees(side: .partnerSide, splitAxis: .horizontalCrease), 180)
        XCTAssertEqual(state.paneRotationDegrees(side: .selfSide, splitAxis: .horizontalCrease), 0)
        var flat = state
        flat.faceToFaceRotated = false
        XCTAssertEqual(flat.paneRotationDegrees(side: .partnerSide, splitAxis: .horizontalCrease), 0)

        XCTAssertEqual(DuoInterpreterFacingMode.allCases.count, 3)
        XCTAssertTrue(DuoInterpreterSessionState.verticalCreaseGuideText.contains("横转机身"))
        XCTAssertTrue(DuoInterpreterSessionState.verticalCreaseGuideText.contains("±90°"))
        XCTAssertTrue(DuoInterpreterSessionState.verticalCreaseGuideText.contains("180°"))
    }

    @MainActor
    func testScreenAwakeGuardPairsAcquireAndReleaseAcrossInterpreterAndTeleprompter() {
        DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.interpreterToken)
        DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.teleprompterToken)
        XCTAssertFalse(DuoScreenAwakeGuard.isHoldingAwake)

        DuoScreenAwakeGuard.acquire(DuoScreenAwakeGuard.interpreterToken)
        DuoScreenAwakeGuard.acquire(DuoScreenAwakeGuard.teleprompterToken)
        XCTAssertTrue(DuoScreenAwakeGuard.isHoldingAwake)

        // 一方退出不影响另一方保持亮屏。
        DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.teleprompterToken)
        XCTAssertTrue(DuoScreenAwakeGuard.isHoldingAwake)

        // 重复释放幂等，最后一个释放后必定恢复自动锁屏。
        DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.interpreterToken)
        DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.interpreterToken)
        XCTAssertFalse(DuoScreenAwakeGuard.isHoldingAwake)
    }

    func testInterpreterAndHubSheetDisableInteractiveDismiss() throws {
        let interpreter = try Self.readViewSource("DuoInterpreterView.swift")
        XCTAssertTrue(interpreter.contains(".interactiveDismissDisabled(true)"))
        XCTAssertTrue(interpreter.contains("DuoScreenAwakeGuard.acquire(DuoScreenAwakeGuard.interpreterToken)"))
        XCTAssertTrue(interpreter.contains("DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.interpreterToken)"))

        let hub = try Self.readViewSource("WorkspaceHubView.swift")
        let interpreterRange = try XCTUnwrap(hub.range(of: "DuoInterpreterView(viewModel: viewModel, onClose:"))
        let tail = hub[interpreterRange.upperBound...].prefix(260)
        XCTAssertTrue(tail.contains(".interactiveDismissDisabled(true)"))
    }

    // MARK: - 2. 全部社媒工坊 onClose 回调透传不穿透

    func testCloseRoutingPrefersParentCallbackOverSystemDismiss() {
        XCTAssertEqual(SocialWorkshopCloseRouting.resolve(hasParentCallback: true), .parentCallback)
        XCTAssertEqual(SocialWorkshopCloseRouting.resolve(hasParentCallback: false), .systemDismiss)
    }

    @MainActor
    func testEveryWorkshopSlotForwardsOnDismissIntoWorkshopOnClose() throws {
        let turn = Self.makeTwoModelTurn()
        let conv = Conversation(title: "AI 产品首发平台策略", mode: .council, turns: [turn])
        let snapshot = SocialStudioContextSnapshot.build(conversation: conv, targetTurn: turn)

        for slot in SocialWorkshopSlot.allCases {
            var dismissCount = 0
            let container = SocialStudioWorkshopContainer(
                slot: slot,
                context: snapshot,
                onDismiss: { dismissCount += 1 }
            )
            let rendered = container.body
            let onClose = try XCTUnwrap(
                Self.findOnClose(in: rendered),
                "[\(slot.rawValue)] 工坊未接收父容器 onClose，点「完成」会穿透关闭整个工作台"
            )
            onClose()
            XCTAssertEqual(dismissCount, 1, "[\(slot.rawValue)] onClose 未回调到父容器 onDismiss")
        }
    }

    @MainActor
    func testFiveWorkshopsExposeBackwardCompatibleOnCloseInitializers() throws {
        let turn = Self.makeTwoModelTurn()
        var hits = 0
        let close: () -> Void = { hits += 1 }

        let carousel = SocialCarouselStudioView(
            request: SocialCarouselStudioRequest(title: "标题", rawText: "正文", mode: .council, availableProviders: []),
            onClose: close
        )
        let thread = SocialThreadComposerView(sourceText: "第一段。\n\n第二段。", onClose: close)
        let wechat = WeChatPublishingStudioView(turn: turn, onClose: close)
        let quote = SocialQuoteAndAudiogramView(text: "长期主义才是复利。", onClose: close)
        let poster = GlancePosterShareSheetView(
            request: PosterGlanceShareRequest(
                conversationTitle: "海报",
                mode: .council,
                turns: [turn],
                initialTurnID: turn.id
            ),
            onClose: close
        )

        let views: [Any] = [carousel, thread, wechat, quote, poster]
        for view in views {
            let handler = try XCTUnwrap(Self.findOnClose(in: view), "\(type(of: view)) 缺少 onClose")
            handler()
        }
        XCTAssertEqual(hits, views.count)

        // 向后兼容：不传 onClose 时保持 nil，独立 Sheet 仍走系统 dismiss。
        let legacy = SocialQuoteAndAudiogramView(text: "独立弹窗")
        XCTAssertNil(Self.findOnClose(in: legacy))

        // 源码层面：五个工坊的「完成」统一走关闭路由。
        for path in [
            "Social/SocialCarouselStudioView.swift",
            "Social/SocialThreadComposerView.swift",
            "Social/WeChatPublishingStudioView.swift",
            "Social/SocialQuoteAndAudiogramView.swift",
            "GlancePosterShareSheetView.swift"
        ] {
            let source = try Self.readViewSource(path)
            XCTAssertTrue(
                source.contains("SocialWorkshopCloseRouting.close(onClose: onClose, dismiss: dismiss)"),
                "[\(path)] 「完成」未优先回调 onClose"
            )
        }
    }

    // MARK: - 3. 社媒总控台首帧直达与 Workspace Hub 内嵌工坊

    func testRouterInitialWorkshopRendersDirectlyWithoutNestedSheet() throws {
        XCTAssertFalse(SocialStudioRouterSheet.presentsWorkshopsInNestedSheet)
        XCTAssertEqual(SocialStudioRouterSheet.initialRoute(for: nil), .hub)
        XCTAssertEqual(
            SocialStudioRouterSheet.initialRoute(for: SocialStudioTurnRequest(sourceTitle: "直达")),
            .hub
        )
        for slot in SocialWorkshopSlot.allCases {
            let request = SocialStudioTurnRequest(sourceTitle: "直达", initialWorkshop: slot)
            XCTAssertEqual(SocialStudioRouterSheet.initialRoute(for: request), .workshop(slot))
        }

        let source = try Self.readViewSource("Social/SocialStudioRouterSheet.swift")
        let routerStart = try XCTUnwrap(source.range(of: "struct SocialStudioRouterSheet: View {"))
        let routerEnd = try XCTUnwrap(source.range(of: "struct SocialStudioWorkshopContainer: View {"))
        let routerBody = source[routerStart.upperBound..<routerEnd.lowerBound]
        XCTAssertFalse(routerBody.contains(".sheet("), "总控台不应再嵌套子 .sheet 弹出工坊")
        XCTAssertFalse(routerBody.contains("didApplyInitialWorkshop"), "initialWorkshop 应在 init 首帧直接生效")
        XCTAssertTrue(routerBody.contains("返回总控台"))
        XCTAssertTrue(routerBody.contains("切换工坊"))
    }

    func testWorkspaceHubEmbeddedWorkshopIdentityIgnoresTurnCount() throws {
        let convID = UUID()
        let carouselID = WorkspaceHubChromePolicy.embeddedSocialWorkshopIdentity(slot: .xhsCarousel, conversationID: convID)
        XCTAssertTrue(carouselID.contains(convID.uuidString))
        XCTAssertTrue(carouselID.contains(SocialWorkshopSlot.xhsCarousel.rawValue))
        XCTAssertNotEqual(
            carouselID,
            WorkspaceHubChromePolicy.embeddedSocialWorkshopIdentity(slot: .wechatMoments, conversationID: convID)
        )
        XCTAssertNotEqual(
            carouselID,
            WorkspaceHubChromePolicy.embeddedSocialWorkshopIdentity(slot: .xhsCarousel, conversationID: UUID())
        )
        XCTAssertEqual(
            WorkspaceHubChromePolicy.embeddedSocialWorkshopIdentity(slot: nil, conversationID: nil),
            "hub-social-empty"
        )

        let hub = try Self.readViewSource("WorkspaceHubView.swift")
        XCTAssertFalse(hub.contains("hub-social-slot-\\(slot.rawValue)-\\(ctx.conversationID?.uuidString ?? \"empty\")-\\(ctx.turnCount)"))
        XCTAssertFalse(hub.contains("hub-social-\\(ctx.conversationID?.uuidString ?? \"empty\")-\\(ctx.turnCount)"))
    }

    func testWorkspaceHubCollapsesChromeOnlyForEmbeddedSocialWorkshops() {
        XCTAssertTrue(WorkspaceHubChromePolicy.usesCompactSocialChrome(
            selectedTool: .socialXhsCarousel, searchQuery: "", userExpandedChrome: false
        ))
        XCTAssertTrue(WorkspaceHubChromePolicy.usesCompactSocialChrome(
            selectedTool: .socialMediaHub, searchQuery: "  ", userExpandedChrome: false
        ))
        XCTAssertFalse(WorkspaceHubChromePolicy.usesCompactSocialChrome(
            selectedTool: .socialXhsCarousel, searchQuery: "", userExpandedChrome: true
        ))
        XCTAssertFalse(WorkspaceHubChromePolicy.usesCompactSocialChrome(
            selectedTool: .socialXhsCarousel, searchQuery: "播客", userExpandedChrome: false
        ))
        XCTAssertFalse(WorkspaceHubChromePolicy.usesCompactSocialChrome(
            selectedTool: .meetingWorkflow, searchQuery: "", userExpandedChrome: false
        ))
        XCTAssertGreaterThanOrEqual(
            WorkspaceHubChromePolicy.compactSocialChromeHeight,
            iPhoneDuoChromeMetrics.minimumTouchTarget
        )
    }

    func testCompactPreviewStripCollapsesOnKeyboardOrManualToggle() {
        XCTAssertTrue(
            SocialWorkshopPreviewStripSpec.collapsedStripHeightRange.contains(
                SocialWorkshopPreviewStripSpec.collapsedStripHeight
            )
        )
        XCTAssertTrue(SocialWorkshopPreviewStripSpec.isCollapsed(usesCompactLayout: true, keyboardVisible: true, userCollapsed: false))
        XCTAssertTrue(SocialWorkshopPreviewStripSpec.isCollapsed(usesCompactLayout: true, keyboardVisible: false, userCollapsed: true))
        XCTAssertFalse(SocialWorkshopPreviewStripSpec.isCollapsed(usesCompactLayout: true, keyboardVisible: false, userCollapsed: false))
        XCTAssertFalse(SocialWorkshopPreviewStripSpec.isCollapsed(usesCompactLayout: false, keyboardVisible: true, userCollapsed: true))

        let scale = SocialWorkshopPreviewStripSpec.thumbnailScale(canvasSize: CGSize(width: 360, height: 480))
        XCTAssertLessThanOrEqual(480 * scale, SocialWorkshopPreviewStripSpec.thumbnailMaxHeight + 0.001)
        XCTAssertEqual(SocialWorkshopPreviewStripSpec.thumbnailScale(canvasSize: .zero), 0)
    }

    func testGlancePosterUsesDualPaneOnInnerScreenAndSingleColumnOnOuterScreen() throws {
        let outer = GlancePosterWorkshopLayout.resolve(posture: .outerCompact, containerWidth: 466)
        XCTAssertFalse(outer.usesDualPane)

        let inner = GlancePosterWorkshopLayout.resolve(posture: .innerUnfolded, containerWidth: 669)
        XCTAssertTrue(inner.usesDualPane)
        XCTAssertEqual(inner.gutterWidth, iPhoneDuoSpec.innerHingeSafeGutter)
        XCTAssertGreaterThanOrEqual(inner.controlsWidth, GlancePosterWorkshopLayout.minimumControlsWidth)
        XCTAssertLessThanOrEqual(inner.controlsWidth, GlancePosterWorkshopLayout.maximumControlsWidth)
        XCTAssertGreaterThan(669 - inner.gutterWidth - inner.controlsWidth, 300)

        // 紧凑单列不再在纵向 ScrollView 内嵌套同向 ScrollView。
        let source = try Self.readViewSource("GlancePosterShareSheetView.swift")
        let compactStart = try XCTUnwrap(source.range(of: "private var iosCompactBody: AnyView {"))
        let compactEnd = try XCTUnwrap(source.range(of: "private var glanceMiniPreviewStrip: AnyView {"))
        let compactBody = source[compactStart.upperBound..<compactEnd.lowerBound]
        XCTAssertFalse(compactBody.contains("previewStage\n"), "紧凑单列不应再嵌入自带 ScrollView 的 previewStage")
        XCTAssertTrue(compactBody.contains("previewStageContent("))
    }

    // MARK: - 4. 提词器窗口折痕对齐计算

    func testTeleprompterNearCameraSplitOnlyForHorizontalCreaseAndAlignsMidline() {
        let innerPortrait = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize,
            isSimulatedPreview: false
        )
        let innerLandscape = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .inner76,
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            isSimulatedPreview: true
        )

        // 纵向折痕（左右分屏）：自动全屏提词 + 旋转引导。
        let landscape = TeleprompterDuoLayout.resolve(
            context: innerLandscape,
            containerSize: CGSize(width: 951, height: 560)
        )
        XCTAssertFalse(landscape.usesNearCameraSplit)
        XCTAssertTrue(landscape.showsRotateForSplitHint)
        XCTAssertEqual(TeleprompterDuoLayout.rotateForSplitHintText, "旋转机身半折即可启用近镜头双屏提词")

        // 用户显式开启双屏时仍可强制上下分屏。
        let forced = TeleprompterDuoLayout.resolve(
            context: innerLandscape,
            containerSize: CGSize(width: 951, height: 560),
            forceDuoSplit: true
        )
        XCTAssertTrue(forced.usesNearCameraSplit)
        XCTAssertFalse(forced.showsRotateForSplitHint)

        // 横向折痕（上下半折桌面支架）：舞台顶边在窗口 y = 120，24pt 折痕中心对齐物理中线 475.5。
        let stageHeight: CGFloat = 831
        let aligned = TeleprompterDuoLayout.resolve(
            context: innerPortrait,
            containerSize: CGSize(width: 669, height: stageHeight),
            containerOriginInWindow: 120,
            windowMidline: 475.5
        )
        XCTAssertTrue(aligned.usesNearCameraSplit)
        XCTAssertEqual(aligned.creaseHeight, 24)
        XCTAssertEqual(120 + aligned.upperTeleprompterHeight + aligned.creaseHeight / 2, 475.5, accuracy: 0.5)
        XCTAssertEqual(
            aligned.upperTeleprompterHeight + aligned.creaseHeight + aligned.lowerConsoleHeight,
            stageHeight,
            accuracy: 1
        )
        // 不再沿用局部 54% 写死比例。
        XCTAssertNotEqual(aligned.upperTeleprompterHeight, ((stageHeight - 24) * 0.54).rounded())

        // 外屏不启用分屏，也不提示旋转。
        let outer = TeleprompterDuoLayout.resolve(context: .defaultOuterCompact, containerSize: iPhoneDuoSpec.outerLogicalSize)
        XCTAssertFalse(outer.usesNearCameraSplit)
        XCTAssertFalse(outer.showsRotateForSplitHint)
    }

    func testTeleprompterExitRequiresSecondTapWhileRecording() {
        var guardState = TeleprompterExitConfirmation()
        let t0 = Date(timeIntervalSinceReferenceDate: 1_000)

        // 未在录制：单击直接返回。
        XCTAssertTrue(guardState.registerExitTap(isRecordingActive: false, now: t0))

        // 录制中：第一次只武装，窗口期内第二次才退出。
        XCTAssertFalse(guardState.registerExitTap(isRecordingActive: true, now: t0))
        XCTAssertTrue(guardState.isArmed(at: t0.addingTimeInterval(1)))
        XCTAssertTrue(guardState.registerExitTap(isRecordingActive: true, now: t0.addingTimeInterval(1.5)))
        XCTAssertFalse(guardState.isArmed(at: t0.addingTimeInterval(1.6)))

        // 超出确认窗口后重新武装，不会误退出。
        XCTAssertFalse(guardState.registerExitTap(isRecordingActive: true, now: t0.addingTimeInterval(10)))
        XCTAssertFalse(guardState.registerExitTap(
            isRecordingActive: true,
            now: t0.addingTimeInterval(10 + TeleprompterExitConfirmation.confirmWindow + 0.5)
        ))
        guardState.disarm()
        XCTAssertFalse(guardState.isArmed(at: t0.addingTimeInterval(20)))
    }

    // MARK: - 5. PDF 选区引用去重、折痕分隔条与防吞滚动手势

    func testPDFQuotePrefersSelectionPageAndDebouncesRepeatedTaps() throws {
        XCTAssertEqual(DuoPDFQuotePolicy.resolvedQuotePage(selectionPage: 7, viewportPage: 3, pageCount: 12), 7)
        XCTAssertEqual(DuoPDFQuotePolicy.resolvedQuotePage(selectionPage: nil, viewportPage: 3, pageCount: 12), 3)
        XCTAssertEqual(DuoPDFQuotePolicy.resolvedQuotePage(selectionPage: 40, viewportPage: 3, pageCount: 12), 12)
        XCTAssertEqual(DuoPDFQuotePolicy.resolvedQuotePage(selectionPage: nil, viewportPage: 0, pageCount: 0), 1)
        XCTAssertTrue(DuoPDFQuotePolicy.selectionBufferAfterInsert.isEmpty)

        var insertion = DuoPDFQuoteInsertionGuard()
        let t0 = Date(timeIntervalSinceReferenceDate: 5_000)
        XCTAssertTrue(insertion.shouldInsert(now: t0))
        XCTAssertFalse(insertion.shouldInsert(now: t0.addingTimeInterval(0.2)))
        XCTAssertTrue(insertion.shouldInsert(now: t0.addingTimeInterval(DuoPDFQuoteInsertionGuard.debounceInterval + 0.1)))

        let source = try Self.readViewSource("PDFWorkbenchView.swift")
        XCTAssertTrue(source.contains("selection?.pages.first"), "选区页码应取 currentSelection.pages.first")
        XCTAssertTrue(source.contains("coordinator.pdfSelectedText = DuoPDFQuotePolicy.selectionBufferAfterInsert"))
    }

    func testHingeGutterDividerOnlyOccupiesThicknessAlongCreaseAxis() {
        let vertical = DuoHingeGutterDivider.fixedExtent(axis: .verticalCrease, thickness: 24)
        XCTAssertEqual(vertical.width, 24)
        XCTAssertNil(vertical.height)

        let horizontal = DuoHingeGutterDivider.fixedExtent(axis: .horizontalCrease, thickness: 24)
        XCTAssertNil(horizontal.width)
        XCTAssertEqual(horizontal.height, 24)

        XCTAssertEqual(DuoHingeGutterDivider.fixedExtent(axis: .verticalCrease, thickness: 0).width, 1)
    }

    func testChartAndCompareDragsYieldVerticalScrollToOuterContainers() throws {
        XCTAssertEqual(ScrollFriendlyDragPolicy.minimumDistance, 10)
        XCTAssertTrue(ScrollFriendlyDragPolicy.isHorizontallyDominant(CGSize(width: 24, height: 6)))
        XCTAssertTrue(ScrollFriendlyDragPolicy.isHorizontallyDominant(CGSize(width: -24, height: 6)))
        XCTAssertFalse(ScrollFriendlyDragPolicy.isHorizontallyDominant(CGSize(width: 4, height: 40)))
        XCTAssertFalse(ScrollFriendlyDragPolicy.isHorizontallyDominant(CGSize(width: 10, height: 10)))
        XCTAssertFalse(ScrollFriendlyDragPolicy.isHorizontallyDominant(CGSize(width: CGFloat.nan, height: 0)))

        for path in ["InteractiveChartArtifactView.swift", "ConversationImageView.swift"] {
            let source = try Self.readViewSource(path)
            XCTAssertFalse(source.contains("DragGesture(minimumDistance: 0)"), "[\(path)] 仍有吞滚动的 0 距离拖拽")
            XCTAssertTrue(source.contains(".simultaneousGesture("), "[\(path)] 拖拽应与外层滚动并行识别")
        }
    }

    // MARK: - Helpers

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
    }

    private static func readViewSource(_ relativePath: String) throws -> String {
        let url = repoRootURL.appendingPathComponent("Sources/Kown/Views/\(relativePath)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    /// 通过反射在（可能被 `AnyView` 擦除的）视图值中查找名为 `onClose` 的非空回调。
    private static func findOnClose(in value: Any, depth: Int = 0) -> (() -> Void)? {
        guard depth < 16 else { return nil }
        let mirror = Mirror(reflecting: value)
        var nested: [Any] = []
        var current: Mirror? = mirror
        while let m = current {
            for child in m.children {
                if child.label == "onClose" || child.label == "_onClose" {
                    if let handler = child.value as? () -> Void {
                        return handler
                    }
                    continue
                }
                nested.append(child.value)
            }
            current = m.superclassMirror
        }
        for child in nested {
            let childMirror = Mirror(reflecting: child)
            // 只深入视图 / 擦除容器 / `_ConditionalContent` 枚举分支，跳过集合等大体量数据值以控制反射成本。
            guard childMirror.displayStyle == .struct || childMirror.displayStyle == .class
                    || childMirror.displayStyle == .optional || childMirror.displayStyle == .enum else { continue }
            if let found = findOnClose(in: child, depth: depth + 1) {
                return found
            }
        }
        return nil
    }

    private static func makeTwoModelTurn() -> Turn {
        let p1 = ProviderConfig(displayName: "Claude", kind: .anthropic, baseURL: "", model: "claude-sonnet")
        let p2 = ProviderConfig(displayName: "GPT", kind: .openAICompatible, baseURL: "", model: "gpt-4o")
        return Turn(
            prompt: "独立开发者做 AI 产品应该先做 iOS 还是 Web？",
            systemPrompt: "",
            responses: [
                p1.id.uuidString: "先做 Web 快速验证留存与付费意愿，再补原生移动端。",
                p2.id.uuidString: "若主打日常高频工具与订阅付费，iOS 付费转化率通常更高。"
            ],
            chairSummary: "结论：先用 Web 验证核心需求，再落地 iOS 原生。",
            providerSnapshot: [
                p1.id.uuidString: p1,
                p2.id.uuidString: p2
            ],
            panelOrder: [p1.id.uuidString, p2.id.uuidString]
        )
    }
}
