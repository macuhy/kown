import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// UI 深度审核第 01 路（主壳层、侧栏、输入坞、空态/快配引导、7 大对话模式卡片与「一眼看结论」速览卡）回归测试：
/// 覆盖 AppIcon 安全渲染、窄屏防挤压策略、深浅色 WCAG AA 对比度令牌、触控热区与无障碍标注护栏。
final class UIAuditShellAndChatFixTests: XCTestCase {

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

    // MARK: - 1. iOS AppIcon 缺失资源修复 & 品牌图标安全渲染

    func testBrandIconResolverPrefersPlatformSafeSourcesAndNeverUsesAppIconAssetName() {
        XCTAssertEqual(KownBrandIconResolver.safeAssetName, "LaunchLogo")
        XCTAssertNotEqual(KownBrandIconResolver.safeAssetName, "AppIcon")

        // macOS 有应用图标时优先走 NSApp.applicationIconImage
        XCTAssertEqual(
            KownBrandIconResolver.resolveSource(isIOS: false, hasMacApplicationIcon: true, hasLaunchLogoAsset: true),
            .macApplicationIcon
        )
        // macOS 无 NSApp（如单测/预览）回退到 LaunchLogo
        XCTAssertEqual(
            KownBrandIconResolver.resolveSource(isIOS: false, hasMacApplicationIcon: false, hasLaunchLogoAsset: true),
            .launchLogoAsset
        )
        // iOS 始终走 LaunchLogo imageset，不依赖 AppIcon.appiconset
        XCTAssertEqual(
            KownBrandIconResolver.resolveSource(isIOS: true, hasMacApplicationIcon: true, hasLaunchLogoAsset: true),
            .launchLogoAsset
        )
        // 无任何资源包时兜底原生矢量徽标
        XCTAssertEqual(
            KownBrandIconResolver.resolveSource(isIOS: true, hasMacApplicationIcon: false, hasLaunchLogoAsset: false),
            .vectorFallback
        )
        XCTAssertEqual(
            KownBrandIconResolver.resolveSource(isIOS: false, hasMacApplicationIcon: false, hasLaunchLogoAsset: false),
            .vectorFallback
        )
    }

    func testWhitelistViewsContainZeroDirectAppIconLookupsAndZeroBundleModuleUsage() throws {
        let auditedFiles = [
            "Sources/Kown/Views/RootView.swift",
            "Sources/Kown/Views/EmptyStateCard.swift",
            "Sources/Kown/Views/Design/KownTheme.swift",
            "Sources/Kown/Views/MainContentView.swift",
            "Sources/Kown/Views/InputBarView.swift",
            "Sources/Kown/Views/ModeTabsView.swift",
            "Sources/Kown/Views/ActiveProviderBar.swift",
            "Sources/Kown/Views/OnboardingWizardView.swift",
            "Sources/Kown/Views/Modes/TurnComponents.swift",
            "Sources/Kown/Views/Modes/TurnGlanceInlinePreview.swift",
            "Sources/Kown/Views/Modes/GlanceVerdictBentoCardView.swift"
        ]

        for path in auditedFiles {
            let source = try readSource(path)
            let codeOnly = source
                .components(separatedBy: .newlines)
                .filter { !$0.trimmingCharacters(in: .whitespaces).hasPrefix("//") }
                .joined(separator: "\n")
            XCTAssertFalse(
                codeOnly.contains(#"Image("AppIcon")"#),
                "\(path) 不得直接调用 Image(\"AppIcon\")，请改用 KownBrandIcon 以消除 iOS No image named 'AppIcon' 警告。"
            )
            XCTAssertFalse(
                codeOnly.contains("Bundle.module"),
                "\(path) 严禁使用 Bundle.module（macOS quarantine App Translocation 下会触发启动崩溃）。"
            )
        }
    }

    @MainActor
    func testKownBrandIconSupportsExplicitInitialization() {
        let iconDefault = KownBrandIcon(size: 32)
        XCTAssertEqual(iconDefault.size, 32)
        XCTAssertEqual(iconDefault.cornerRadius, 32 * 0.27, accuracy: 0.01)
        XCTAssertTrue(iconDefault.showBorder)

        let iconCustom = KownBrandIcon(size: 46, cornerRadius: 13, tint: .orange, showBorder: false)
        XCTAssertEqual(iconCustom.size, 46)
        XCTAssertEqual(iconCustom.cornerRadius, 13)
        XCTAssertFalse(iconCustom.showBorder)
    }

    // MARK: - 2. 窄屏（320–466pt）与 Duo 7.6" 内屏防挤压排版策略

    func testInlineGlanceBottomDockStacksOnNarrowWidthsAndLargeDynamicType() {
        // 含「转社媒」三按钮：320pt / 375pt / 420pt 窄列全部自动堆叠，避免原问题被压成竖排单字
        XCTAssertTrue(InlineGlanceLayout.stacksBottomDock(columnWidth: 320, isCompact: true, hasSocialButton: true))
        XCTAssertTrue(InlineGlanceLayout.stacksBottomDock(columnWidth: 375, isCompact: true, hasSocialButton: true))
        XCTAssertTrue(InlineGlanceLayout.stacksBottomDock(columnWidth: 420, isCompact: false, hasSocialButton: true))

        // 宽屏 / 内屏展开宽列（>= 440pt）保持单行紧凑问题坞
        XCTAssertFalse(InlineGlanceLayout.stacksBottomDock(columnWidth: 466, isCompact: false, hasSocialButton: true))
        XCTAssertFalse(InlineGlanceLayout.stacksBottomDock(columnWidth: 640, isCompact: false, hasSocialButton: true))

        // 不含「转社媒」时阈值更宽容（360pt 可单行，320pt 仍堆叠）
        XCTAssertTrue(InlineGlanceLayout.stacksBottomDock(columnWidth: 320, isCompact: true, hasSocialButton: false))
        XCTAssertFalse(InlineGlanceLayout.stacksBottomDock(columnWidth: 380, isCompact: true, hasSocialButton: false))

        // 大辅助字号强制堆叠
        XCTAssertTrue(
            InlineGlanceLayout.stacksBottomDock(
                columnWidth: 680,
                isCompact: false,
                hasSocialButton: false,
                dynamicTypeSize: .xxLarge
            )
        )
    }

    func testInlineGlanceHeaderAndGridAdaptToNarrowColumnsAndAccessibilityType() {
        // 顶部琥珀金横幅：极窄列或大字号自动上下堆叠
        XCTAssertTrue(InlineGlanceLayout.stacksHeaderBanner(columnWidth: 320))
        XCTAssertFalse(InlineGlanceLayout.stacksHeaderBanner(columnWidth: 380))
        XCTAssertTrue(InlineGlanceLayout.stacksHeaderBanner(columnWidth: 600, dynamicTypeSize: .accessibility1))

        // 宫格列数：正常 2×2；极窄列（< 290pt）或特大字号（>= .accessibility2）降级 1 列
        XCTAssertEqual(InlineGlanceLayout.gridColumnCount(cellCount: 4, columnWidth: 360), 2)
        XCTAssertEqual(InlineGlanceLayout.gridColumnCount(cellCount: 4, columnWidth: 270), 1)
        XCTAssertEqual(
            InlineGlanceLayout.gridColumnCount(cellCount: 4, columnWidth: 460, dynamicTypeSize: .accessibility2),
            1
        )
        XCTAssertEqual(InlineGlanceLayout.gridColumnCount(cellCount: 1, columnWidth: 600), 1)

        // GlanceVerdictGridMetrics 窄屏/大字号重载一致性
        XCTAssertEqual(GlanceVerdictGridMetrics.columnCount(for: 4), 2)
        XCTAssertEqual(
            GlanceVerdictGridMetrics.columnCount(for: 4, availableWidth: 270, dynamicTypeSize: .large),
            1
        )
        XCTAssertEqual(
            GlanceVerdictGridMetrics.columnCount(for: 4, availableWidth: 420, dynamicTypeSize: .accessibility2),
            1
        )
        XCTAssertEqual(
            GlanceVerdictGridMetrics.columnCount(for: 4, availableWidth: 420, dynamicTypeSize: .large),
            2
        )
    }

    func testAnswerFooterLayoutShortensSocialAndRegenerateLabelsOnDualColumnNarrowCards() {
        // Duo 7.6" 内屏双列窄卡（~300pt）：9 颗按钮统一 2 字节奏防多行挤压
        let dualDensity = AnswerFooterLayout.density(panelColumnWidth: 310, chatColumnWidth: 669, isCompactEnvironment: false)
        XCTAssertEqual(dualDensity, .dualColumnNarrow)
        XCTAssertEqual(AnswerFooterLayout.regenerateTitle(for: dualDensity), "重答")
        XCTAssertEqual(AnswerFooterLayout.socialButtonTitle(for: dualDensity), "社媒")
        XCTAssertTrue(AnswerFooterLayout.separatesSourcesRow(for: dualDensity))

        // 常规桌面/宽卡保留完整标题
        let regularDensity = AnswerFooterLayout.density(panelColumnWidth: 520, chatColumnWidth: 1100, isCompactEnvironment: false)
        XCTAssertEqual(regularDensity, .regular)
        XCTAssertEqual(AnswerFooterLayout.regenerateTitle(for: regularDensity), "换模型")
        XCTAssertEqual(AnswerFooterLayout.socialButtonTitle(for: regularDensity), "转社媒")

        // iOS 触控热区下限严格 ≥ 44pt
        XCTAssertEqual(AnswerFooterLayout.chipMinimumWidth(for: .dualColumnNarrow, touchHeight: 44), 44)
        XCTAssertEqual(InlineGlanceLayout.actionMinimumHitSize(isIOS: true, desktopSize: 34), 44)
        XCTAssertEqual(InlineGlanceLayout.actionMinimumHitSize(isIOS: false, desktopSize: 34), 34)
    }

    // MARK: - 3. 深浅色模式 WCAG AA（≥ 4.5:1）对比度验证

    func testSemanticContrastTokensMeetWCAGAAInBothLightAndDarkModes() {
        let lightSurface = KownSemanticContrast.lightSurfaceReference
        let darkSurface = KownSemanticContrast.darkSurfaceReference
        let wcagAAMinimum = 4.5

        let tokenPairs: [(name: String, light: KownSemanticContrast.RGB, dark: KownSemanticContrast.RGB)] = [
            ("amberForeground", KownSemanticContrast.amberRGB(isDark: false), KownSemanticContrast.amberRGB(isDark: true)),
            ("warningOrangeForeground", KownSemanticContrast.warningOrangeRGB(isDark: false), KownSemanticContrast.warningOrangeRGB(isDark: true)),
            ("positiveGreenForeground", KownSemanticContrast.positiveGreenRGB(isDark: false), KownSemanticContrast.positiveGreenRGB(isDark: true)),
            ("dangerRedForeground", KownSemanticContrast.dangerRedRGB(isDark: false), KownSemanticContrast.dangerRedRGB(isDark: true)),
            ("socialCoralForeground", KownSemanticContrast.socialCoralRGB(isDark: false), KownSemanticContrast.socialCoralRGB(isDark: true)),
            ("councilTealForeground", KownSemanticContrast.councilTealRGB(isDark: false), KownSemanticContrast.councilTealRGB(isDark: true))
        ]

        for token in tokenPairs {
            let lightRatio = KownSemanticContrast.contrastRatio(between: token.light, and: lightSurface)
            XCTAssertGreaterThanOrEqual(
                lightRatio,
                wcagAAMinimum,
                "\(token.name) 在浅色模式下对比度为 \(String(format: "%.2f", lightRatio)):1，低于 WCAG AA 4.5:1"
            )

            let darkRatio = KownSemanticContrast.contrastRatio(between: token.dark, and: darkSurface)
            XCTAssertGreaterThanOrEqual(
                darkRatio,
                wcagAAMinimum,
                "\(token.name) 在深色模式下对比度为 \(String(format: "%.2f", darkRatio)):1，低于 WCAG AA 4.5:1"
            )
        }

        // 升舱橙色实心按钮搭配纯白文字满足 WCAG AA
        let compareFillLightRatio = KownSemanticContrast.contrastRatio(
            between: KownSemanticContrast.pureWhite,
            and: KownSemanticContrast.compareSolidButtonFillRGB(isDark: false)
        )
        XCTAssertGreaterThanOrEqual(compareFillLightRatio, wcagAAMinimum)
    }

    // MARK: - 4. 关键纯图标按钮触控热区与无障碍标注回归护栏

    func testShellAndChatIconButtonsDeclareAccessibilityLabelsAndTouchTargets() throws {
        let rootSource = try readSource("Sources/Kown/Views/RootView.swift")
        for expectedLabel in ["打开设置", "打开命令面板", "更多操作", "会议纪要与录音转写", "语音随手记"] {
            XCTAssertTrue(
                rootSource.contains(expectedLabel),
                "RootView.swift 缺少无障碍标注「\(expectedLabel)」"
            )
        }
        XCTAssertTrue(rootSource.contains("iPhoneDuoChromeMetrics.headerButtonSide"))

        let inputBarSource = try readSource("Sources/Kown/Views/InputBarView.swift")
        for expectedLabel in ["启用设备工具", "启用 MCP 工具", "启用深入模式", "选择技能，当前自动匹配"] {
            XCTAssertTrue(
                inputBarSource.contains(expectedLabel),
                "InputBarView.swift 缺少无障碍标注「\(expectedLabel)」"
            )
        }

        let clipSource = try readSource("Sources/Kown/Views/ClipAndStitchBarView.swift")
        for expectedLabel in ["上移摘录", "下移摘录", "移除摘录"] {
            XCTAssertTrue(
                clipSource.contains(expectedLabel),
                "ClipAndStitchBarView.swift 缺少无障碍标注「\(expectedLabel)」"
            )
        }
        XCTAssertTrue(clipSource.contains("TapTarget.iconSide"))

        let turnComponentsSource = try readSource("Sources/Kown/Views/Modes/TurnComponents.swift")
        XCTAssertTrue(turnComponentsSource.contains("整理为交付物"))
        XCTAssertTrue(turnComponentsSource.contains("转社媒创作"))
        XCTAssertTrue(turnComponentsSource.contains("KownSemanticContrast.amberForeground"))
        XCTAssertTrue(turnComponentsSource.contains("KownSemanticContrast.socialCoralForeground"))

        // 验证多模型准备度引导条在窄屏 VStack 折行后仍撑满对齐下方输入坞，不出现居中缩窄错位
        let activeProviderBarSource = try readSource("Sources/Kown/Views/ActiveProviderBar.swift")
        XCTAssertTrue(
            activeProviderBarSource.contains(".frame(maxWidth: .infinity, alignment: .leading)"),
            "ActiveProviderBar 准备度引导条与内容卡需撑满可用宽度以与输入坞左右对齐"
        )
    }
}
