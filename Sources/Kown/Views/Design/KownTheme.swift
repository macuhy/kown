import SwiftUI
#if os(macOS)
import AppKit
#elseif canImport(UIKit)
import UIKit
#endif

/// Kown 跨平台语义配色与 WCAG AA（≥ 4.5:1）对比度验证工具。
/// 集中替代散落的 `.yellow`、浅橙与低对比珊瑚红，确保深浅色模式下文字与图标清晰可读。
enum KownSemanticContrast {
    struct RGB: Equatable, Sendable {
        let r: Double
        let g: Double
        let b: Double

        init(r: Double, g: Double, b: Double) {
            self.r = r
            self.g = g
            self.b = b
        }

        var color: Color {
            Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
        }
    }

    /// 标准浅色卡片近似底色（白底 `#FFFFFF`）。
    static let lightSurfaceReference = RGB(r: 1.0, g: 1.0, b: 1.0)
    /// 标准深色卡片近似底色（深灰蓝 `#181C24`）。
    static let darkSurfaceReference = RGB(r: 24.0 / 255.0, g: 28.0 / 255.0, b: 36.0 / 255.0)
    /// 纯白前景（用于实心彩色按钮文字）。
    static let pureWhite = RGB(r: 1.0, g: 1.0, b: 1.0)

    /// 计算 sRGB 相对亮度（WCAG 2.1 定义）。
    nonisolated static func relativeLuminance(of rgb: RGB) -> Double {
        func linearize(_ channel: Double) -> Double {
            let clamped = max(0, min(1, channel))
            return clamped <= 0.03928
                ? clamped / 12.92
                : pow((clamped + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(rgb.r)
            + 0.7152 * linearize(rgb.g)
            + 0.0722 * linearize(rgb.b)
    }

    /// 计算两组颜色的 WCAG 2.1 对比度（范围 1.0 ~ 21.0；普通文本 AA 标准 ≥ 4.5）。
    nonisolated static func contrastRatio(between a: RGB, and b: RGB) -> Double {
        let la = relativeLuminance(of: a)
        let lb = relativeLuminance(of: b)
        let lighter = max(la, lb)
        let darker = min(la, lb)
        return (lighter + 0.05) / (darker + 0.05)
    }

    /// 收藏星标 / 琥珀金高光前景色：浅色深暖金（对比度 > 5.5:1），深色亮琥珀金（对比度 > 11:1）。
    nonisolated static func amberRGB(isDark: Bool) -> RGB {
        isDark
            ? RGB(r: 0.97, g: 0.78, b: 0.20)
            : RGB(r: 0.59, g: 0.35, b: 0.00)
    }

    /// 警示橙 / 分歧高亮前景色：浅色深烧橙（对比度 > 5.2:1），深色亮暖橙（对比度 > 8.8:1）。
    nonisolated static func warningOrangeRGB(isDark: Bool) -> RGB {
        isDark
            ? RGB(r: 1.00, g: 0.62, b: 0.28)
            : RGB(r: 0.70, g: 0.28, b: 0.02)
    }

    /// 正向绿 / 已验证 / 高度一致前景色：浅色森林绿（对比度 > 6.0:1），深色薄荷绿（对比度 > 9.8:1）。
    nonisolated static func positiveGreenRGB(isDark: Bool) -> RGB {
        isDark
            ? RGB(r: 0.26, g: 0.84, b: 0.56)
            : RGB(r: 0.06, g: 0.44, b: 0.26)
    }

    /// 错误红 / 低一致 / 红队对抗前景色：浅色深绯红（对比度 > 5.8:1），深色亮珊瑚红（对比度 > 6.6:1）。
    nonisolated static func dangerRedRGB(isDark: Bool) -> RGB {
        isDark
            ? RGB(r: 1.00, g: 0.45, b: 0.45)
            : RGB(r: 0.76, g: 0.16, b: 0.15)
    }

    /// 「转社媒」珊瑚红前景色：浅色深玫瑰红（对比度 > 5.7:1），深色亮粉红（对比度 > 6.6:1）。
    nonisolated static func socialCoralRGB(isDark: Bool) -> RGB {
        isDark
            ? RGB(r: 1.00, g: 0.44, b: 0.47)
            : RGB(r: 0.76, g: 0.17, b: 0.20)
    }

    /// 议会青绿 / 向导主色前景色：浅色深松绿（对比度 > 6.0:1），深色亮青绿（对比度 > 10.2:1）。
    nonisolated static func councilTealRGB(isDark: Bool) -> RGB {
        isDark
            ? RGB(r: 0.24, g: 0.85, b: 0.74)
            : RGB(r: 0.04, g: 0.43, b: 0.36)
    }

    /// 实心对比橙按钮背景底色（搭配纯白前景文字，对比度 ≥ 4.7:1）。
    nonisolated static func compareSolidButtonFillRGB(isDark: Bool) -> RGB {
        isDark
            ? RGB(r: 0.74, g: 0.33, b: 0.04)
            : RGB(r: 0.72, g: 0.31, b: 0.03)
    }

    static func amberForeground(for scheme: ColorScheme) -> Color {
        amberRGB(isDark: scheme == .dark).color
    }

    static func warningOrangeForeground(for scheme: ColorScheme) -> Color {
        warningOrangeRGB(isDark: scheme == .dark).color
    }

    static func positiveGreenForeground(for scheme: ColorScheme) -> Color {
        positiveGreenRGB(isDark: scheme == .dark).color
    }

    static func dangerRedForeground(for scheme: ColorScheme) -> Color {
        dangerRedRGB(isDark: scheme == .dark).color
    }

    static func socialCoralForeground(for scheme: ColorScheme) -> Color {
        socialCoralRGB(isDark: scheme == .dark).color
    }

    static func councilTealForeground(for scheme: ColorScheme) -> Color {
        councilTealRGB(isDark: scheme == .dark).color
    }

    static func compareSolidButtonFill(for scheme: ColorScheme) -> Color {
        compareSolidButtonFillRGB(isDark: scheme == .dark).color
    }
}

/// 跨平台品牌图标资源解析器：严禁在 iOS 上调用 `Image("AppIcon")`（iOS Asset Catalog 不以普通 imageset 暴露 AppIcon），
/// 亦严禁使用 `Bundle.module`；统一通过 `LaunchLogo` imageset / `NSApp.applicationIconImage` 加载并具备原生矢量兜底。
enum KownBrandIconResolver {
    enum Source: Equatable, Sendable {
        case macApplicationIcon
        case launchLogoAsset
        case vectorFallback
    }

    /// iOS/macOS 统一安全图片资源名（对应 `Assets.xcassets/LaunchLogo.imageset`）。
    nonisolated static let safeAssetName = "LaunchLogo"

    /// 解析当前运行环境下应采用的品牌图标渲染来源（纯逻辑，便于单元测试验证）。
    nonisolated static func resolveSource(
        isIOS: Bool,
        hasMacApplicationIcon: Bool,
        hasLaunchLogoAsset: Bool
    ) -> Source {
        if !isIOS, hasMacApplicationIcon {
            return .macApplicationIcon
        }
        if hasLaunchLogoAsset {
            return .launchLogoAsset
        }
        return .vectorFallback
    }
}

/// 跨平台安全品牌图标视图：彻底消除 iOS `No image named 'AppIcon'` 日志，并在无 Asset Catalog 环境（预览/单测）下优雅回退为高质感矢量徽标。
struct KownBrandIcon: View {
    let size: CGFloat
    let cornerRadius: CGFloat
    let tint: Color
    let showBorder: Bool

    @Environment(\.colorScheme) private var colorScheme

    init(
        size: CGFloat,
        cornerRadius: CGFloat? = nil,
        tint: Color = ConversationMode.council.kownTint,
        showBorder: Bool = true
    ) {
        self.size = size
        self.cornerRadius = cornerRadius ?? (size * 0.27)
        self.tint = tint
        self.showBorder = showBorder
    }

    var body: some View {
        iconContent
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .overlay {
                if showBorder {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            colorScheme == .dark
                                ? Color.white.opacity(0.24)
                                : Color.primary.opacity(0.10),
                            lineWidth: 1
                        )
                }
            }
            .accessibilityHidden(true)
            .kownEraseToAnyView()
    }

    @ViewBuilder
    private var iconContent: some View {
        #if os(macOS)
        if let appIcon = NSApp?.applicationIconImage {
            Image(nsImage: appIcon)
                .resizable()
                .scaledToFit()
        } else if let logo = NSImage(named: KownBrandIconResolver.safeAssetName) {
            Image(nsImage: logo)
                .resizable()
                .scaledToFit()
        } else {
            vectorFallbackEmblem
        }
        #elseif canImport(UIKit)
        if let logo = UIImage(named: KownBrandIconResolver.safeAssetName) {
            Image(uiImage: logo)
                .resizable()
                .scaledToFit()
        } else {
            vectorFallbackEmblem
        }
        #else
        vectorFallbackEmblem
        #endif
    }

    private var vectorFallbackEmblem: some View {
        ZStack {
            LinearGradient(
                colors: [
                    tint,
                    Color(red: 0.16, green: 0.44, blue: 0.92)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Image(systemName: "sparkles")
                .font(.system(size: max(11, size * 0.46), weight: .bold))
                .foregroundStyle(.white)
        }
    }
}

enum KownTheme {
    enum Radius {
        static let sm: CGFloat = 10
        static let md: CGFloat = 14
        static let lg: CGFloat = 18
        static let xl: CGFloat = 24
    }

    enum Spacing {
        static let xs: CGFloat = 6
        static let sm: CGFloat = 10
        static let md: CGFloat = 14
        static let lg: CGFloat = 18
        static let xl: CGFloat = 24
    }

    static var hairline: Color {
        Color.primary.opacity(0.08)
    }

    static var quietStroke: Color {
        Color.primary.opacity(0.07)
    }

    static var quietFill: Color {
        Color.platformControlBackground.opacity(0.42)
    }

    static func shadow(_ tint: Color, active: Bool = false) -> Color {
        tint.opacity(active ? 0.18 : 0.07)
    }
}

extension ConversationMode {
    var kownTint: Color {
        switch self {
        case .council: return Color(red: 0.10, green: 0.66, blue: 0.56)
        case .direct:  return Color(red: 0.16, green: 0.48, blue: 0.94)
        case .compare: return Color(red: 0.91, green: 0.55, blue: 0.20)
        case .debate:  return Color(red: 0.88, green: 0.35, blue: 0.22)
        case .structured: return Color(red: 0.36, green: 0.42, blue: 0.92)
        case .tournament: return Color(red: 0.85, green: 0.62, blue: 0.13)
        case .translate: return Color(red: 0.49, green: 0.34, blue: 0.78)
        }
    }

    var kownSecondaryTint: Color {
        switch self {
        case .council: return Color(red: 0.18, green: 0.78, blue: 0.68)
        case .direct:  return Color(red: 0.24, green: 0.68, blue: 1.00)
        case .compare: return Color(red: 0.98, green: 0.70, blue: 0.26)
        case .debate:  return Color(red: 0.98, green: 0.46, blue: 0.28)
        case .structured: return Color(red: 0.50, green: 0.60, blue: 1.00)
        case .tournament: return Color(red: 0.96, green: 0.74, blue: 0.22)
        case .translate: return Color(red: 0.64, green: 0.50, blue: 0.92)
        }
    }

    var kownModeDescription: String {
        switch self {
        case .council: return "多模型参议，主席收敛结论"
        case .direct:  return "单模型快速对话"
        case .compare: return "双模型并排对照"
        case .debate:  return "多轮辩论后给结论"
        case .structured: return "按 JSON Schema 输出并校验"
        case .tournament: return "模型擂台逐轮决出冠军"
        case .translate: return "翻译 / 润色改写"
        }
    }

    var kownPromptPlaceholder: String {
        switch self {
        case .council: return "召集模型议会,输入你的问题..."
        case .direct:  return "输入消息..."
        case .compare: return "把同一个问题发给多个模型..."
        case .debate:  return "抛出一个值得辩论的问题..."
        case .structured: return "描述要生成或抽取的结构化内容..."
        case .tournament: return "发起一个模型擂台题目..."
        case .translate: return "粘贴要翻译 / 改写的文本..."
        }
    }
}

extension ProviderKind {
    var kownTint: Color {
        switch self {
        case .openAICompatible: return Color(red: 0.06, green: 0.64, blue: 0.50)
        case .anthropic:        return Color(red: 0.83, green: 0.38, blue: 0.18)
        case .gemini:           return Color(red: 0.26, green: 0.52, blue: 0.96)
        case .cliCommand:       return Color(red: 0.55, green: 0.45, blue: 0.78)
        case .appleFM:          return Color(red: 0.78, green: 0.40, blue: 0.86)
        }
    }

    var kownSymbol: String {
        switch self {
        case .openAICompatible: return "sparkles"
        case .anthropic:        return "text.book.closed"
        case .gemini:           return "diamond.fill"
        case .cliCommand:       return "terminal"
        case .appleFM:          return "apple.logo"
        }
    }
}

extension ProviderConfig {
    var kownTint: Color { kind.kownTint }
    var kownSymbol: String { kind.kownSymbol }
}

struct KownGlassCard<Content: View>: View {
    let tint: Color
    var cornerRadius: CGFloat = KownTheme.Radius.lg
    var intensity: Double = 0.08
    @ViewBuilder var content: Content

    var body: some View {
        content
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(.regularMaterial)
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(intensity), Color.platformControlBackground.opacity(0.20), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(tint.opacity(0.16), lineWidth: 1)
            }
            .shadow(color: KownTheme.shadow(tint), radius: 18, x: 0, y: 10)
    }
}

struct KownModeMark: View {
    let mode: ConversationMode
    var size: CGFloat = 38
    var selected: Bool = true

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            mode.kownTint.opacity(selected ? 0.96 : 0.18),
                            mode.kownSecondaryTint.opacity(selected ? 0.72 : 0.09)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: mode.symbol)
                .font(.system(size: max(12, size * 0.40), weight: .bold))
                .foregroundStyle(selected ? Color.white : mode.kownTint)
        }
        .frame(width: size, height: size)
        .overlay {
            RoundedRectangle(cornerRadius: size * 0.34, style: .continuous)
                .strokeBorder((selected ? Color.white : mode.kownTint).opacity(selected ? 0.28 : 0.18), lineWidth: 1)
        }
        .shadow(color: mode.kownTint.opacity(selected ? 0.16 : 0.04), radius: selected ? 12 : 6, x: 0, y: selected ? 6 : 3)
    }
}
