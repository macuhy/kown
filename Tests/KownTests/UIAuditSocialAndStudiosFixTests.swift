import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 0.39.0 第 02/02 路 UI 深度审核与修复回归测试：
/// 覆盖 9 大社媒创作工坊、海报分享弹窗、宣传预览舞台、工作台中心、设置、多模态二级工作台与 macOS 快问面板的
/// 尺寸规范、macOS/iOS 关闭与 Escape 可达性、375–466pt 窄屏防溢出、iPhone Duo 24pt 折痕对称避让、
/// iOS 长文本键盘收起、深浅色对比度及无障碍标签。
final class UIAuditSocialAndStudiosFixTests: XCTestCase {

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KownTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private static func readViewSource(_ relativePath: String) throws -> String {
        let url = repoRootURL.appendingPathComponent("Sources/Kown/Views/\(relativePath)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - 1. 社媒工坊统一跨平台尺寸、窄屏断点与双栏安全回退

    func testSocialStudioSheetChromeSpecEnforcesMacSizingAndCompactBreakpoints() {
        XCTAssertGreaterThanOrEqual(SocialStudioSheetChromeSpec.macHubMinSize.width, 760)
        XCTAssertGreaterThanOrEqual(SocialStudioSheetChromeSpec.macHubIdealSize.width, 960)
        XCTAssertGreaterThanOrEqual(SocialStudioSheetChromeSpec.macHubMinSize.height, 620)
        XCTAssertGreaterThanOrEqual(SocialStudioSheetChromeSpec.macHubIdealSize.height, 740)

        XCTAssertGreaterThanOrEqual(SocialStudioSheetChromeSpec.macWorkshopMinSize.width, 760)
        XCTAssertGreaterThanOrEqual(SocialStudioSheetChromeSpec.macWorkshopIdealSize.width, 960)
        XCTAssertGreaterThanOrEqual(SocialStudioSheetChromeSpec.macWorkshopMinSize.height, 620)
        XCTAssertGreaterThanOrEqual(SocialStudioSheetChromeSpec.macWorkshopIdealSize.height, 740)

        // iOS 紧凑屏（375–466pt）强制走紧凑双行顶栏与单列布局
        for compactWidth in [CGFloat(375), CGFloat(390), CGFloat(430), CGFloat(466)] {
            XCTAssertTrue(
                SocialStudioSheetChromeSpec.usesCompactHeader(posture: .outerCompact, containerWidth: compactWidth),
                "Expected compact header at width \(compactWidth)"
            )
            XCTAssertTrue(
                SocialStudioSheetChromeSpec.usesCompactHeader(posture: .desktopWide, containerWidth: compactWidth),
                "Narrow window \(compactWidth)pt should degrade to compact header"
            )
            XCTAssertFalse(
                SocialStudioSheetChromeSpec.usesDualPane(posture: .outerCompact, containerWidth: compactWidth),
                "Outer compact posture must remain single-column at \(compactWidth)pt"
            )
            XCTAssertFalse(
                SocialStudioSheetChromeSpec.usesDualPane(posture: .innerUnfolded, containerWidth: compactWidth),
                "Narrow container \(compactWidth)pt must not squeeze dual panes"
            )
        }

        // iPhone Duo 7.6" 内屏（669pt / 951pt）与桌面宽屏启用双栏与常规顶栏
        XCTAssertFalse(SocialStudioSheetChromeSpec.usesCompactHeader(posture: .innerUnfolded, containerWidth: 669))
        XCTAssertTrue(SocialStudioSheetChromeSpec.usesDualPane(posture: .innerUnfolded, containerWidth: 669))
        XCTAssertTrue(SocialStudioSheetChromeSpec.usesDualPane(posture: .innerUnfolded, containerWidth: 951))
        XCTAssertTrue(SocialStudioSheetChromeSpec.usesDualPane(posture: .desktopWide, containerWidth: 1024))
    }

    // MARK: - 2. 全部 9 个社媒工坊文件：关闭入口、Escape 键、macOS 尺寸与 iOS 键盘收起门禁

    func testAllNineSocialStudioViewsEnforceCloseEscapeMacSizingAndIOSKeyboardDismiss() throws {
        let socialFiles = [
            "Social/SocialStudioRouterSheet.swift",
            "Social/SocialMediaHubView.swift",
            "Social/SocialCarouselStudioView.swift",
            "Social/SocialThreadComposerView.swift",
            "Social/WeChatPublishingStudioView.swift",
            "Social/ShortVideoTeleprompterView.swift",
            "Social/SocialHotTopicRadarView.swift",
            "Social/CreatorVoiceMatrixView.swift",
            "Social/SocialQuoteAndAudiogramView.swift"
        ]

        for relPath in socialFiles {
            let source = try Self.readViewSource(relPath)

            // 1) Escape / cancelAction 退出可达
            let hasEscapeDismiss = source.contains(".keyboardShortcut(.cancelAction)")
                || source.contains(".onExitCommand")
            XCTAssertTrue(hasEscapeDismiss, "[\(relPath)] 缺少 Escape / .cancelAction 退出能力")

            // 2) 显式关闭入口（dismiss 或 onClose）
            let hasExplicitClose = source.contains("dismiss()") || source.contains("onClose")
            XCTAssertTrue(hasExplicitClose, "[\(relPath)] 缺少显式关闭回调或 dismiss()")

            // 3) 全部含 TextEditor 的社媒工坊必须补齐 iOS 键盘收起工具栏或交互式下滑收起
            if source.contains("TextEditor(") {
                XCTAssertTrue(
                    source.contains("kownSocialTextEditorKeyboardAccessory")
                        || source.contains("scrollDismissesKeyboard"),
                    "[\(relPath)] 包含 TextEditor 但缺少 iOS 键盘收起操作"
                )
            }

            // 4) 严禁 Bundle.module
            XCTAssertFalse(source.contains("Bundle.module"), "[\(relPath)] 禁止引用 Bundle.module")

            // 5) 严禁在非 macOS 条件编译块内硬编码 minWidth >= 360（防止 375pt iPhone 溢出）
            let lines = source.components(separatedBy: .newlines)
            var inMacOSBlock = false
            for (idx, line) in lines.enumerated() {
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.hasPrefix("#if os(macOS)") {
                    inMacOSBlock = true
                } else if trimmed.hasPrefix("#else") || trimmed.hasPrefix("#endif") {
                    inMacOSBlock = false
                }
                if !inMacOSBlock,
                   let range = trimmed.range(of: #"minWidth:\s*(\d+)"#, options: .regularExpression) {
                    let matchText = String(trimmed[range])
                    let digits = matchText.filter(\.isNumber)
                    if let widthVal = Int(digits), widthVal >= 360 {
                        XCTFail("[\(relPath):L\(idx + 1)] 在跨平台分支硬编码 minWidth: \(widthVal)，会在 375pt iPhone 屏幕溢出")
                    }
                }
            }
        }
    }

    // MARK: - 3. iPhone Duo 7.6" 内屏 24pt 折痕对称安全校验

    func testIPhoneDuoInnerUnfoldedMaintainsSymmetric24ptCreaseSafeGutter() {
        let innerPortrait = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .auto,
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize,
            isSimulatedPreview: false
        )

        // 1) 热点雷达内屏双栏严格 50/50 + 24pt 折痕槽
        XCTAssertTrue(SocialHotTopicRadarLayout.usesDualPaneComparison(for: innerPortrait))
        XCTAssertEqual(SocialHotTopicRadarLayout.paneSpacing(for: innerPortrait), iPhoneDuoSpec.innerHingeSafeGutter)
        XCTAssertEqual(SocialHotTopicRadarLayout.leftPaneWidthRatio(for: innerPortrait), 0.50, accuracy: 0.001)

        // 2) 社媒中心内屏双栏严格对称 50/50 + 24pt 折痕槽
        let hubPanes = SocialMediaHubLayoutPolicy.dualPaneWidths(
            totalWidth: iPhoneDuoSpec.innerLogicalPortraitSize.width,
            context: innerPortrait
        )
        XCTAssertEqual(hubPanes.gutterWidth, 24)
        XCTAssertLessThanOrEqual(abs(hubPanes.leftWidth - hubPanes.rightWidth), 1)
        XCTAssertEqual(
            hubPanes.leftWidth + hubPanes.gutterWidth + hubPanes.rightWidth,
            iPhoneDuoSpec.innerLogicalPortraitSize.width,
            accuracy: 1.0
        )

        // 3) 轮播工坊内屏双栏严格对称 + 24pt 折痕槽
        let carouselMetrics = SocialCarouselStudioLayout.resolve(
            posture: .innerUnfolded,
            availableWidth: iPhoneDuoSpec.innerLogicalPortraitSize.width,
            isMacOS: false
        )
        XCTAssertEqual(carouselMetrics.mode, .innerDualPane)
        XCTAssertEqual(carouselMetrics.hingeGutter, 24)
        if let left = carouselMetrics.previewColumnWidth, let right = carouselMetrics.editorColumnWidth {
            XCTAssertLessThanOrEqual(abs(left - right), 1)
        } else {
            XCTFail("Expected non-nil dual pane widths for innerUnfolded")
        }

        // 4) 微信工坊折痕槽保持 24pt
        XCTAssertEqual(WeChatStudioLayoutMetrics.hingeSafeGutter(for: innerPortrait), 24)
    }

    // MARK: - 4. 工作台中心：社媒分组层级与 31 项工具搜索过滤

    func testWorkspaceHubSearchAndSocialStudioGrouping() {
        let allTools = WorkspaceHubTool.filteredToolsAcrossAllSections(query: "")
        XCTAssertEqual(allTools.count, WorkspaceHubTool.allCases.count)

        let socialHits = WorkspaceHubTool.filteredToolsAcrossAllSections(query: "社媒")
        XCTAssertGreaterThanOrEqual(socialHits.count, 7)
        XCTAssertTrue(socialHits.contains(.socialMediaHub))
        XCTAssertTrue(socialHits.contains(.socialXhsCarousel))
        XCTAssertTrue(socialHits.contains(.socialWechatStudio))
        XCTAssertTrue(socialHits.contains(.socialThreadComposer))
        XCTAssertTrue(socialHits.contains(.socialVideoTeleprompter))
        XCTAssertTrue(socialHits.contains(.socialAudiogramQuote))
        XCTAssertTrue(socialHits.contains(.socialHotTopicRadar))

        let xhsHits = WorkspaceHubTool.filteredTools(in: .meetingAndDeliverables, query: "小红书")
        XCTAssertEqual(xhsHits, [.socialXhsCarousel])

        let noHits = WorkspaceHubTool.filteredToolsAcrossAllSections(query: "不存在的神秘工坊xyz")
        XCTAssertTrue(noHits.isEmpty)
    }

    // MARK: - 5. 海报分享页深浅色对比度 + 二级弹窗无障碍与 Escape 回归护栏

    func testPosterShareSheetContrastInLightAndDarkModes() {
        XCTAssertEqual(PosterShareSheetContrast.formatBadgeTone(colorScheme: .dark), .brightAmberOnDarkSurface)
        XCTAssertEqual(PosterShareSheetContrast.formatBadgeTone(colorScheme: .light), .royalBlueOnAmberTint)
        XCTAssertEqual(
            PosterShareSheetContrast.dissentToggleTone(isDissenting: true, colorScheme: .dark),
            .brightAmberOnDarkSurface
        )
        XCTAssertEqual(
            PosterShareSheetContrast.dissentToggleTone(isDissenting: true, colorScheme: .light),
            .darkInkOnAmberTint
        )
        XCTAssertEqual(
            PosterShareSheetContrast.cardHeaderTone(isDissenting: false, colorScheme: .dark),
            .semanticPrimary
        )
    }

    func testSecondaryStudiosSettingsAndMacQuickAskEnforceEscapeAndAccessibilityLabels() throws {
        let cancelActionFiles = [
            "GlancePosterShareSheetView.swift",
            "StorePreviewStageView.swift",
            "WorkspaceHubView.swift",
            "ImageArenaStudioSheetView.swift",
            "DevicePairingSheetView.swift",
            "PodcastPlayerBarView.swift",
            "SettingsView.swift",
            "CommandPaletteView.swift"
        ]

        for relPath in cancelActionFiles {
            let source = try Self.readViewSource(relPath)
            XCTAssertTrue(
                source.contains(".keyboardShortcut(.cancelAction)") || source.contains(".onExitCommand"),
                "[\(relPath)] 缺少 Escape / .cancelAction 退出快捷键"
            )
            XCTAssertTrue(
                source.contains(".accessibilityLabel("),
                "[\(relPath)] 缺少关键控件 .accessibilityLabel 无障碍标签"
            )
            XCTAssertFalse(source.contains("Bundle.module"), "[\(relPath)] 禁止引用 Bundle.module")
        }

        let artifactSource = try Self.readViewSource("ArtifactPreviewView.swift")
        XCTAssertTrue(artifactSource.contains(".accessibilityLabel(\"关闭 Canvas 预览\")"))
        XCTAssertTrue(artifactSource.contains("iPhoneDuoChromeMetrics.headerButtonSide"))

        let macQuickAskSource = try Self.readViewSource("Mac/MacQuickAsk.swift")
        XCTAssertTrue(macQuickAskSource.contains(".accessibilityLabel("))
    }

    // MARK: - 6. 关键工坊视图在空会话降级态下可安全实例化

    @MainActor
    func testSocialAndSecondaryStudioViewsInstantiateGracefullyWithoutConversation() {
        let snapshot = SocialStudioContextSnapshot.build(conversation: nil)
        XCTAssertFalse(snapshot.sourceText.isEmpty)

        var voiceClosed = false
        let voiceView = CreatorVoiceMatrixView(
            currentConversation: nil,
            availableProviders: [],
            initialSourceText: snapshot.sourceText,
            onClose: { voiceClosed = true }
        )
        XCTAssertNotNil(voiceView.body)
        XCTAssertFalse(voiceClosed)

        let radarView = SocialHotTopicRadarView(
            providers: [],
            webSearchConfig: .defaultConfig,
            onLaunchInCouncil: nil,
            onClose: {}
        )
        XCTAssertNotNil(radarView.body)

        let battleSheet = SocialBattleLandingExportSheet(
            conversation: snapshot.syntheticConversationForBattle(),
            onClose: {}
        )
        XCTAssertNotNil(battleSheet.body)

        let posterView = GlancePosterShareSheetView(
            request: PosterGlanceShareRequest(
                conversationTitle: snapshot.sourceTitle,
                mode: .council,
                turns: [snapshot.syntheticTurnForPosterOrBattle()],
                initialTurnID: snapshot.syntheticTurnForPosterOrBattle().id
            )
        )
        XCTAssertNotNil(posterView.body)
    }
}
