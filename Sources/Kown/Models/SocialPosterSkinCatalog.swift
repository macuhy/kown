import Foundation
import SwiftUI

// MARK: - 社交海报 RGB 色彩 Token 与对比度校验工具

/// 与系统浅深色外观解耦的精确 sRGB 色彩 Token，确保 3× 离屏渲染与跨平台预览完全一致，
/// 同时支持纯函数 WCAG 对比度审计。
struct SocialPosterRGB: Equatable, Hashable, Codable, Sendable {
    let red: Double
    let green: Double
    let blue: Double
    let alpha: Double

    init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = min(max(red, 0.0), 1.0)
        self.green = min(max(green, 0.0), 1.0)
        self.blue = min(max(blue, 0.0), 1.0)
        self.alpha = min(max(alpha, 0.0), 1.0)
    }

    init(r255: Int, g255: Int, b255: Int, alpha: Double = 1.0) {
        self.init(
            red: Double(r255) / 255.0,
            green: Double(g255) / 255.0,
            blue: Double(b255) / 255.0,
            alpha: alpha
        )
    }

    init(hex: UInt32, alpha: Double = 1.0) {
        let r = Int((hex >> 16) & 0xFF)
        let g = Int((hex >> 8) & 0xFF)
        let b = Int(hex & 0xFF)
        self.init(r255: r, g255: g, b255: b, alpha: alpha)
    }

    var color: Color {
        Color(.sRGB, red: red, green: green, blue: blue, opacity: alpha)
    }

    func withAlpha(_ newAlpha: Double) -> SocialPosterRGB {
        SocialPosterRGB(red: red, green: green, blue: blue, alpha: newAlpha)
    }

    /// WCAG 2.1 相对亮度（0.0 = 纯黑，1.0 = 纯白）。
    var relativeLuminance: Double {
        func linearize(_ channel: Double) -> Double {
            channel <= 0.03928 ? channel / 12.92 : pow((channel + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * linearize(red) + 0.7152 * linearize(green) + 0.0722 * linearize(blue)
    }

    /// 与另一色彩之间的 WCAG 对比度比值（范围 1.0 ~ 21.0）。
    func contrastRatio(with other: SocialPosterRGB) -> Double {
        let l1 = max(relativeLuminance, other.relativeLuminance)
        let l2 = min(relativeLuminance, other.relativeLuminance)
        return (l1 + 0.05) / (l2 + 0.05)
    }

    /// 十六进制字符串（如 `#071B52`）。
    var hexString: String {
        let r = Int(round(red * 255.0))
        let g = Int(round(green * 255.0))
        let b = Int(round(blue * 255.0))
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

// MARK: - 6 大爆款社交海报主题皮肤标识

/// 「四个 AI，一眼看结论」爆款社交海报 6 套官方主题皮肤。
enum SocialPosterSkinID: String, CaseIterable, Identifiable, Codable, Sendable {
    /// 经典皇家深海蓝（官方默认，1:1 复刻原始高对比海报视觉）。
    case royalOcean
    /// 小红书奶油杂志（暖奶油纸张 + 陶土红编辑风，高点击种草质感）。
    case xhsCreamMagazine
    /// X 暗夜黑金（黑曜石底 + 拉丝香槟金，科技大 V / X 线程高质感）。
    case xDarkBlackGold
    /// 赛博霓虹擂台（深紫电光蓝 + 霓虹粉异议卡，强冲突吸睛风）。
    case cyberNeonArena
    /// 瑞士极简白金（国际主义网格冷灰白金 + 朱红异议标识，克制高级感）。
    case swissMinimalPlatinum
    /// 暖阳琥珀日报（日光报刊米黄 + 琥珀金头条横幅，朋友圈/日报高转发风）。
    case warmAmberDaily

    var id: String { rawValue }

    var tokens: SocialPosterSkinTokens {
        SocialPosterSkinCatalog.tokens(for: self)
    }
}

// MARK: - 完整皮肤视觉 Token 规范

/// 单套社交海报视觉皮肤的完整色彩与材质 Token。
struct SocialPosterSkinTokens: Equatable, Sendable {
    let id: SocialPosterSkinID
    /// 完整展示名称（如「皇家深海蓝」）。
    let name: String
    /// 色卡短标题（如「皇家深蓝」）。
    let shortName: String
    /// 传播定位一句话说明。
    let tagline: String
    /// 推荐社媒阵地。
    let recommendedPlatform: String
    /// 皮肤对应的 SF Symbol 图标。
    let symbolName: String
    /// 外层画布是否为深色基调。
    let isDarkCanvas: Bool
    /// 宫格卡片主体是否为深色底。
    let isDarkCardSurface: Bool

    // 外层画布与大标题
    let canvasGradientTop: SocialPosterRGB
    let canvasGradientBottom: SocialPosterRGB
    let canvasAccentGlow: SocialPosterRGB
    let compactOuterCanvas: SocialPosterRGB
    let titleInk: SocialPosterRGB
    let subtitleInk: SocialPosterRGB

    // 中央圆角外框与托盘
    let bezelFill: SocialPosterRGB
    let bezelBorder: SocialPosterRGB
    let innerTraySurface: SocialPosterRGB

    // 顶部汇总与分歧横幅
    let bannerFill: SocialPosterRGB
    let bannerAccentFill: SocialPosterRGB
    let bannerInkPrimary: SocialPosterRGB
    let bannerInkSecondary: SocialPosterRGB

    // 多数派结论卡
    let majorityCardFill: SocialPosterRGB
    let majorityCardBorder: SocialPosterRGB
    let majorityInkPrimary: SocialPosterRGB
    let majorityInkSecondary: SocialPosterRGB
    let majorityInkMuted: SocialPosterRGB

    // 少数派异议高亮卡
    let dissentCardFill: SocialPosterRGB
    let dissentCardBorder: SocialPosterRGB
    let dissentInkPrimary: SocialPosterRGB
    let dissentInkSecondary: SocialPosterRGB
    let dissentInkMuted: SocialPosterRGB

    // 底部提问栏与行动胶囊
    let promptBarFill: SocialPosterRGB
    let promptBarInk: SocialPosterRGB
    let promptBadgeFill: SocialPosterRGB
    let promptBadgeInk: SocialPosterRGB

    // 创作者个人 IP 署名角标与二维码
    let creatorBarFill: SocialPosterRGB
    let creatorBarBorder: SocialPosterRGB
    let creatorInkPrimary: SocialPosterRGB
    let creatorInkSecondary: SocialPosterRGB
    let qrForeground: SocialPosterRGB
    let qrBackground: SocialPosterRGB

    // 色卡选择器 3 色预览条
    let swatchPrimary: SocialPosterRGB
    let swatchSecondary: SocialPosterRGB
    let swatchAccent: SocialPosterRGB

    var canvasGradient: LinearGradient {
        LinearGradient(
            colors: [canvasGradientTop.color, canvasGradientBottom.color],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var bannerGradient: LinearGradient {
        LinearGradient(
            colors: [bannerFill.color, bannerAccentFill.color],
            startPoint: .leading,
            endPoint: .trailing
        )
    }
}

// MARK: - 6 大主题皮肤目录

/// 6 套高传播社交海报皮肤静态目录，所有配色均经高对比可读性校验。
enum SocialPosterSkinCatalog {
    static let defaultSkinID: SocialPosterSkinID = .royalOcean

    static var defaultSkin: SocialPosterSkinTokens {
        tokens(for: defaultSkinID)
    }

    static let allSkins: [SocialPosterSkinTokens] = SocialPosterSkinID.allCases.map {
        tokens(for: $0)
    }

    static func skin(forRawID rawID: String) -> SocialPosterSkinTokens {
        tokens(for: SocialPosterSkinID(rawValue: rawID) ?? defaultSkinID)
    }

    static func tokens(for id: SocialPosterSkinID) -> SocialPosterSkinTokens {
        switch id {
        case .royalOcean:
            return royalOceanTokens
        case .xhsCreamMagazine:
            return xhsCreamMagazineTokens
        case .xDarkBlackGold:
            return xDarkBlackGoldTokens
        case .cyberNeonArena:
            return cyberNeonArenaTokens
        case .swissMinimalPlatinum:
            return swissMinimalPlatinumTokens
        case .warmAmberDaily:
            return warmAmberDailyTokens
        }
    }

    // 1. 经典皇家深海蓝（1:1 保持原有 PosterGlancePalette 色彩基因）
    private static let royalOceanTokens = SocialPosterSkinTokens(
        id: .royalOcean,
        name: "皇家深海蓝",
        shortName: "皇家深蓝",
        tagline: "官方高对比经典，琥珀金强焦点",
        recommendedPlatform: "全平台通用",
        symbolName: "sparkles.rectangle.stack.fill",
        isDarkCanvas: true,
        isDarkCardSurface: false,
        canvasGradientTop: SocialPosterRGB(hex: 0x071B52),
        canvasGradientBottom: SocialPosterRGB(hex: 0x0B246B),
        canvasAccentGlow: SocialPosterRGB(hex: 0xF7B519, alpha: 0.16),
        compactOuterCanvas: SocialPosterRGB(hex: 0xEDF1F7),
        titleInk: SocialPosterRGB(hex: 0xFFFFFF),
        subtitleInk: SocialPosterRGB(hex: 0xD2DDF7),
        bezelFill: SocialPosterRGB(hex: 0x0B101B),
        bezelBorder: SocialPosterRGB(hex: 0x30498A, alpha: 0.55),
        innerTraySurface: SocialPosterRGB(hex: 0xE6EAF2),
        bannerFill: SocialPosterRGB(hex: 0xF7B519),
        bannerAccentFill: SocialPosterRGB(hex: 0xF9C646),
        bannerInkPrimary: SocialPosterRGB(hex: 0x081633),
        bannerInkSecondary: SocialPosterRGB(hex: 0x1E2B45),
        majorityCardFill: SocialPosterRGB(hex: 0xF5F7FA),
        majorityCardBorder: SocialPosterRGB(hex: 0xD8DFEC),
        majorityInkPrimary: SocialPosterRGB(hex: 0x081633),
        majorityInkSecondary: SocialPosterRGB(hex: 0x1E2B45),
        majorityInkMuted: SocialPosterRGB(hex: 0x3C4A66),
        dissentCardFill: SocialPosterRGB(hex: 0xFCE39C),
        dissentCardBorder: SocialPosterRGB(hex: 0xE2A523),
        dissentInkPrimary: SocialPosterRGB(hex: 0x081633),
        dissentInkSecondary: SocialPosterRGB(hex: 0x262111),
        dissentInkMuted: SocialPosterRGB(hex: 0x544112),
        promptBarFill: SocialPosterRGB(hex: 0x0D1B36),
        promptBarInk: SocialPosterRGB(hex: 0xF4F7FC),
        promptBadgeFill: SocialPosterRGB(hex: 0xFFFFFF),
        promptBadgeInk: SocialPosterRGB(hex: 0x0D1B36),
        creatorBarFill: SocialPosterRGB(hex: 0x0D245E),
        creatorBarBorder: SocialPosterRGB(hex: 0x4D6CC2, alpha: 0.45),
        creatorInkPrimary: SocialPosterRGB(hex: 0xFFFFFF),
        creatorInkSecondary: SocialPosterRGB(hex: 0xC8D6F5),
        qrForeground: SocialPosterRGB(hex: 0x081633),
        qrBackground: SocialPosterRGB(hex: 0xFFFFFF),
        swatchPrimary: SocialPosterRGB(hex: 0x071B52),
        swatchSecondary: SocialPosterRGB(hex: 0xF7B519),
        swatchAccent: SocialPosterRGB(hex: 0xFCE39C)
    )

    // 2. 小红书奶油杂志（暖奶油纸张 + 陶土绯红杂志感 + 暖杏异议高亮）
    private static let xhsCreamMagazineTokens = SocialPosterSkinTokens(
        id: .xhsCreamMagazine,
        name: "小红书奶油杂志",
        shortName: "奶油杂志",
        tagline: "暖调编辑质感，高点击种草封面",
        recommendedPlatform: "小红书",
        symbolName: "book.pages.fill",
        isDarkCanvas: false,
        isDarkCardSurface: false,
        canvasGradientTop: SocialPosterRGB(hex: 0xFBF5EA),
        canvasGradientBottom: SocialPosterRGB(hex: 0xF1E3CE),
        canvasAccentGlow: SocialPosterRGB(hex: 0xD9533A, alpha: 0.12),
        compactOuterCanvas: SocialPosterRGB(hex: 0xF5ECDE),
        titleInk: SocialPosterRGB(hex: 0x2A1C16),
        subtitleInk: SocialPosterRGB(hex: 0x6E5042),
        bezelFill: SocialPosterRGB(hex: 0x35251E),
        bezelBorder: SocialPosterRGB(hex: 0x8F6854, alpha: 0.42),
        innerTraySurface: SocialPosterRGB(hex: 0xF4E9DA),
        bannerFill: SocialPosterRGB(hex: 0xBF3B2A),
        bannerAccentFill: SocialPosterRGB(hex: 0xCE4A37),
        bannerInkPrimary: SocialPosterRGB(hex: 0xFFFDF9),
        bannerInkSecondary: SocialPosterRGB(hex: 0xFFEFE8),
        majorityCardFill: SocialPosterRGB(hex: 0xFFFDF9),
        majorityCardBorder: SocialPosterRGB(hex: 0xE6D7C3),
        majorityInkPrimary: SocialPosterRGB(hex: 0x281B14),
        majorityInkSecondary: SocialPosterRGB(hex: 0x4E3A2F),
        majorityInkMuted: SocialPosterRGB(hex: 0x7A5E4E),
        dissentCardFill: SocialPosterRGB(hex: 0xFFE2CF),
        dissentCardBorder: SocialPosterRGB(hex: 0xBF3B2A),
        dissentInkPrimary: SocialPosterRGB(hex: 0x33130B),
        dissentInkSecondary: SocialPosterRGB(hex: 0x542317),
        dissentInkMuted: SocialPosterRGB(hex: 0x8B3220),
        promptBarFill: SocialPosterRGB(hex: 0x3A2720),
        promptBarInk: SocialPosterRGB(hex: 0xFFF8F0),
        promptBadgeFill: SocialPosterRGB(hex: 0xFFF5E6),
        promptBadgeInk: SocialPosterRGB(hex: 0x3A2720),
        creatorBarFill: SocialPosterRGB(hex: 0xFFF9F0),
        creatorBarBorder: SocialPosterRGB(hex: 0xDFC8AE),
        creatorInkPrimary: SocialPosterRGB(hex: 0x2A1C16),
        creatorInkSecondary: SocialPosterRGB(hex: 0x6B5041),
        qrForeground: SocialPosterRGB(hex: 0x2A1C16),
        qrBackground: SocialPosterRGB(hex: 0xFFFDF9),
        swatchPrimary: SocialPosterRGB(hex: 0xF7EBDA),
        swatchSecondary: SocialPosterRGB(hex: 0xD94E3B),
        swatchAccent: SocialPosterRGB(hex: 0xFFE2CF)
    )

    // 3. X 暗夜黑金（黑曜石底 + 拉丝香槟金横幅 + 暗金异议卡）
    private static let xDarkBlackGoldTokens = SocialPosterSkinTokens(
        id: .xDarkBlackGold,
        name: "X 暗夜黑金",
        shortName: "暗夜黑金",
        tagline: "黑曜石配拉丝香槟金，科技大V质感",
        recommendedPlatform: "X / Twitter",
        symbolName: "moon.stars.fill",
        isDarkCanvas: true,
        isDarkCardSurface: true,
        canvasGradientTop: SocialPosterRGB(hex: 0x0A0C10),
        canvasGradientBottom: SocialPosterRGB(hex: 0x18140E),
        canvasAccentGlow: SocialPosterRGB(hex: 0xE8BE5A, alpha: 0.18),
        compactOuterCanvas: SocialPosterRGB(hex: 0x111318),
        titleInk: SocialPosterRGB(hex: 0xF8E6B8),
        subtitleInk: SocialPosterRGB(hex: 0xB8A986),
        bezelFill: SocialPosterRGB(hex: 0x06070A),
        bezelBorder: SocialPosterRGB(hex: 0xD4A847, alpha: 0.50),
        innerTraySurface: SocialPosterRGB(hex: 0x12151C),
        bannerFill: SocialPosterRGB(hex: 0xE5B952),
        bannerAccentFill: SocialPosterRGB(hex: 0xF4D57F),
        bannerInkPrimary: SocialPosterRGB(hex: 0x120E06),
        bannerInkSecondary: SocialPosterRGB(hex: 0x2B2210),
        majorityCardFill: SocialPosterRGB(hex: 0x1A1E28),
        majorityCardBorder: SocialPosterRGB(hex: 0x333A4A),
        majorityInkPrimary: SocialPosterRGB(hex: 0xF5F7FA),
        majorityInkSecondary: SocialPosterRGB(hex: 0xC6CDD9),
        majorityInkMuted: SocialPosterRGB(hex: 0x8F9AAF),
        dissentCardFill: SocialPosterRGB(hex: 0x36280E),
        dissentCardBorder: SocialPosterRGB(hex: 0xE8BE5A),
        dissentInkPrimary: SocialPosterRGB(hex: 0xFFE9A8),
        dissentInkSecondary: SocialPosterRGB(hex: 0xF2D794),
        dissentInkMuted: SocialPosterRGB(hex: 0xDFB85B),
        promptBarFill: SocialPosterRGB(hex: 0x0D0F14),
        promptBarInk: SocialPosterRGB(hex: 0xF2E5C4),
        promptBadgeFill: SocialPosterRGB(hex: 0xE8BE5A),
        promptBadgeInk: SocialPosterRGB(hex: 0x140F06),
        creatorBarFill: SocialPosterRGB(hex: 0x17181E),
        creatorBarBorder: SocialPosterRGB(hex: 0xD4A847, alpha: 0.38),
        creatorInkPrimary: SocialPosterRGB(hex: 0xF7E8BE),
        creatorInkSecondary: SocialPosterRGB(hex: 0xB3A58A),
        qrForeground: SocialPosterRGB(hex: 0x110E08),
        qrBackground: SocialPosterRGB(hex: 0xFFF9EA),
        swatchPrimary: SocialPosterRGB(hex: 0x0E1015),
        swatchSecondary: SocialPosterRGB(hex: 0xE5B952),
        swatchAccent: SocialPosterRGB(hex: 0x36280E)
    )

    // 4. 赛博霓虹擂台（深靛紫底 + 电光青横幅 + 霓虹洋红异议卡）
    private static let cyberNeonArenaTokens = SocialPosterSkinTokens(
        id: .cyberNeonArena,
        name: "赛博霓虹擂台",
        shortName: "赛博霓虹",
        tagline: "电光青撞霓虹洋红，观点交锋强冲击",
        recommendedPlatform: "抖音 / B站",
        symbolName: "bolt.circle.fill",
        isDarkCanvas: true,
        isDarkCardSurface: true,
        canvasGradientTop: SocialPosterRGB(hex: 0x0A0720),
        canvasGradientBottom: SocialPosterRGB(hex: 0x1B0A38),
        canvasAccentGlow: SocialPosterRGB(hex: 0x00E5FF, alpha: 0.22),
        compactOuterCanvas: SocialPosterRGB(hex: 0x100B2B),
        titleInk: SocialPosterRGB(hex: 0xF5FBFF),
        subtitleInk: SocialPosterRGB(hex: 0x9BEBFF),
        bezelFill: SocialPosterRGB(hex: 0x070516),
        bezelBorder: SocialPosterRGB(hex: 0x00E5FF, alpha: 0.55),
        innerTraySurface: SocialPosterRGB(hex: 0x110C2E),
        bannerFill: SocialPosterRGB(hex: 0x00DDF8),
        bannerAccentFill: SocialPosterRGB(hex: 0x35F2D6),
        bannerInkPrimary: SocialPosterRGB(hex: 0x061021),
        bannerInkSecondary: SocialPosterRGB(hex: 0x0D243C),
        majorityCardFill: SocialPosterRGB(hex: 0x181340),
        majorityCardBorder: SocialPosterRGB(hex: 0x3B4794),
        majorityInkPrimary: SocialPosterRGB(hex: 0xF2FAFF),
        majorityInkSecondary: SocialPosterRGB(hex: 0xC8D8F5),
        majorityInkMuted: SocialPosterRGB(hex: 0x8BA8E0),
        dissentCardFill: SocialPosterRGB(hex: 0x42114F),
        dissentCardBorder: SocialPosterRGB(hex: 0xFF3E9D),
        dissentInkPrimary: SocialPosterRGB(hex: 0xFFE6F5),
        dissentInkSecondary: SocialPosterRGB(hex: 0xF9C3E5),
        dissentInkMuted: SocialPosterRGB(hex: 0xFF8CC8),
        promptBarFill: SocialPosterRGB(hex: 0x0B0824),
        promptBarInk: SocialPosterRGB(hex: 0xE9F9FF),
        promptBadgeFill: SocialPosterRGB(hex: 0xFF3E9D),
        promptBadgeInk: SocialPosterRGB(hex: 0xFFFFFF),
        creatorBarFill: SocialPosterRGB(hex: 0x170E3B),
        creatorBarBorder: SocialPosterRGB(hex: 0x00DDF8, alpha: 0.42),
        creatorInkPrimary: SocialPosterRGB(hex: 0xF2FBFF),
        creatorInkSecondary: SocialPosterRGB(hex: 0xA8C5F0),
        qrForeground: SocialPosterRGB(hex: 0x0A0720),
        qrBackground: SocialPosterRGB(hex: 0xFFFFFF),
        swatchPrimary: SocialPosterRGB(hex: 0x140A32),
        swatchSecondary: SocialPosterRGB(hex: 0x00DDF8),
        swatchAccent: SocialPosterRGB(hex: 0xFF3E9D)
    )

    // 5. 瑞士极简白金（冷建筑白金灰 + 墨黑横幅 + 朱红异议标识）
    private static let swissMinimalPlatinumTokens = SocialPosterSkinTokens(
        id: .swissMinimalPlatinum,
        name: "瑞士极简白金",
        shortName: "瑞士白金",
        tagline: "国际主义网格美学，理性专业白金风",
        recommendedPlatform: "公众号 / 即刻",
        symbolName: "square.grid.2x2.fill",
        isDarkCanvas: false,
        isDarkCardSurface: false,
        canvasGradientTop: SocialPosterRGB(hex: 0xF2F4F7),
        canvasGradientBottom: SocialPosterRGB(hex: 0xE2E6EE),
        canvasAccentGlow: SocialPosterRGB(hex: 0xD9381E, alpha: 0.08),
        compactOuterCanvas: SocialPosterRGB(hex: 0xEAEDF3),
        titleInk: SocialPosterRGB(hex: 0x101319),
        subtitleInk: SocialPosterRGB(hex: 0x4E5666),
        bezelFill: SocialPosterRGB(hex: 0x171A21),
        bezelBorder: SocialPosterRGB(hex: 0x9CA4B4, alpha: 0.50),
        innerTraySurface: SocialPosterRGB(hex: 0xE7EBF1),
        bannerFill: SocialPosterRGB(hex: 0x161922),
        bannerAccentFill: SocialPosterRGB(hex: 0x292E3B),
        bannerInkPrimary: SocialPosterRGB(hex: 0xFFFFFF),
        bannerInkSecondary: SocialPosterRGB(hex: 0xD5DCE6),
        majorityCardFill: SocialPosterRGB(hex: 0xFFFFFF),
        majorityCardBorder: SocialPosterRGB(hex: 0xD5DBE5),
        majorityInkPrimary: SocialPosterRGB(hex: 0x11141B),
        majorityInkSecondary: SocialPosterRGB(hex: 0x373E4D),
        majorityInkMuted: SocialPosterRGB(hex: 0x616B7D),
        dissentCardFill: SocialPosterRGB(hex: 0xFFEAE3),
        dissentCardBorder: SocialPosterRGB(hex: 0xD9381E),
        dissentInkPrimary: SocialPosterRGB(hex: 0x260A05),
        dissentInkSecondary: SocialPosterRGB(hex: 0x4E1B11),
        dissentInkMuted: SocialPosterRGB(hex: 0x9E2613),
        promptBarFill: SocialPosterRGB(hex: 0x191D26),
        promptBarInk: SocialPosterRGB(hex: 0xF6F8FB),
        promptBadgeFill: SocialPosterRGB(hex: 0xD9381E),
        promptBadgeInk: SocialPosterRGB(hex: 0xFFFFFF),
        creatorBarFill: SocialPosterRGB(hex: 0xFFFFFF),
        creatorBarBorder: SocialPosterRGB(hex: 0xCFD6E2),
        creatorInkPrimary: SocialPosterRGB(hex: 0x11141B),
        creatorInkSecondary: SocialPosterRGB(hex: 0x525B6C),
        qrForeground: SocialPosterRGB(hex: 0x11141B),
        qrBackground: SocialPosterRGB(hex: 0xFFFFFF),
        swatchPrimary: SocialPosterRGB(hex: 0xE9EDF4),
        swatchSecondary: SocialPosterRGB(hex: 0x171A21),
        swatchAccent: SocialPosterRGB(hex: 0xD9381E)
    )

    // 6. 暖阳琥珀日报（日光报刊米黄 + 琥珀金头条 + 蜜杏异议高亮）
    private static let warmAmberDailyTokens = SocialPosterSkinTokens(
        id: .warmAmberDaily,
        name: "暖阳琥珀日报",
        shortName: "琥珀日报",
        tagline: "日光报刊头版气场，朋友圈高转发",
        recommendedPlatform: "朋友圈 / 微博",
        symbolName: "sun.horizon.fill",
        isDarkCanvas: false,
        isDarkCardSurface: false,
        canvasGradientTop: SocialPosterRGB(hex: 0xFAF1DF),
        canvasGradientBottom: SocialPosterRGB(hex: 0xEED7B2),
        canvasAccentGlow: SocialPosterRGB(hex: 0xE89B1E, alpha: 0.16),
        compactOuterCanvas: SocialPosterRGB(hex: 0xF4E7CE),
        titleInk: SocialPosterRGB(hex: 0x24190C),
        subtitleInk: SocialPosterRGB(hex: 0x6B4F2B),
        bezelFill: SocialPosterRGB(hex: 0x281D11),
        bezelBorder: SocialPosterRGB(hex: 0xC48A2C, alpha: 0.45),
        innerTraySurface: SocialPosterRGB(hex: 0xF2E5CD),
        bannerFill: SocialPosterRGB(hex: 0xF2A922),
        bannerAccentFill: SocialPosterRGB(hex: 0xF8BE4B),
        bannerInkPrimary: SocialPosterRGB(hex: 0x211507),
        bannerInkSecondary: SocialPosterRGB(hex: 0x3D290E),
        majorityCardFill: SocialPosterRGB(hex: 0xFFFBF2),
        majorityCardBorder: SocialPosterRGB(hex: 0xE3CFAF),
        majorityInkPrimary: SocialPosterRGB(hex: 0x21160A),
        majorityInkSecondary: SocialPosterRGB(hex: 0x4A3821),
        majorityInkMuted: SocialPosterRGB(hex: 0x735938),
        dissentCardFill: SocialPosterRGB(hex: 0xFFD98E),
        dissentCardBorder: SocialPosterRGB(hex: 0xC97A12),
        dissentInkPrimary: SocialPosterRGB(hex: 0x241404),
        dissentInkSecondary: SocialPosterRGB(hex: 0x4A2B0A),
        dissentInkMuted: SocialPosterRGB(hex: 0x7B480C),
        promptBarFill: SocialPosterRGB(hex: 0x2D2011),
        promptBarInk: SocialPosterRGB(hex: 0xFFF7E8),
        promptBadgeFill: SocialPosterRGB(hex: 0xF7B83B),
        promptBadgeInk: SocialPosterRGB(hex: 0x211507),
        creatorBarFill: SocialPosterRGB(hex: 0xFFF9EB),
        creatorBarBorder: SocialPosterRGB(hex: 0xDFC497),
        creatorInkPrimary: SocialPosterRGB(hex: 0x24190C),
        creatorInkSecondary: SocialPosterRGB(hex: 0x6A5030),
        qrForeground: SocialPosterRGB(hex: 0x24190C),
        qrBackground: SocialPosterRGB(hex: 0xFFFDF8),
        swatchPrimary: SocialPosterRGB(hex: 0xF5E5C8),
        swatchSecondary: SocialPosterRGB(hex: 0xF2A922),
        swatchAccent: SocialPosterRGB(hex: 0xFFD98E)
    )
}

// MARK: - 全社媒画幅比例规范 (1:1 / 3:4 / 9:16 / 16:9)

/// 社交海报排版结构模式。
enum PosterGlanceAspectLayoutMode: String, Equatable, Sendable {
    /// 1:1 紧凑方图宫格。
    case squareCompactGrid
    /// 3:4 小红书杂志封面比例。
    case editorialPortrait
    /// 9:16 抖音 / IG Story 大留白高冲击竖屏排版。
    case verticalStoryImpact
    /// 16:9 X / B站 / 公众号横版双区 / 1×4 紧凑排版。
    case landscapeDualZone
}

/// 全社媒平台画幅比例枚举（3× 渲染严格对齐主流平台像素规范）。
enum PosterGlanceAspectStyle: String, CaseIterable, Identifiable, Codable, Sendable {
    /// 1:1 社交方图（3× = 1080×1080px，适配朋友圈 / Instagram / X）。
    case square1x1
    /// 3:4 小红书竖版封面（3× = 1080×1440px）。
    case portrait3x4
    /// 9:16 竖屏快拍海报（3× = 1080×1920px，适配抖音 / IG Story / 视频号封面）。
    case story9x16
    /// 16:9 横版头图（3× = 1600×900px，适配 X / B站 / 公众号横版头图）。
    case landscape16x9

    var id: String { rawValue }

    var ratioLabel: String {
        switch self {
        case .square1x1: return "1:1"
        case .portrait3x4: return "3:4"
        case .story9x16: return "9:16"
        case .landscape16x9: return "16:9"
        }
    }

    var title: String {
        switch self {
        case .square1x1: return "1:1 经典方图"
        case .portrait3x4: return "3:4 小红书封面"
        case .story9x16: return "9:16 竖屏快拍"
        case .landscape16x9: return "16:9 横版头图"
        }
    }

    var platformSubtitle: String {
        switch self {
        case .square1x1: return "朋友圈 / X"
        case .portrait3x4: return "小红书主图"
        case .story9x16: return "抖音 / Story"
        case .landscape16x9: return "X / B站 / 公众号"
        }
    }

    /// 3× 导出目标像素尺寸。
    var targetPixelSize3x: (width: Int, height: Int) {
        switch self {
        case .square1x1: return (1080, 1080)
        case .portrait3x4: return (1080, 1440)
        case .story9x16: return (1080, 1920)
        case .landscape16x9: return (1600, 900)
        }
    }

    var pixelSpecLabel: String {
        let size = targetPixelSize3x
        return "\(size.width)×\(size.height)"
    }

    /// 对应 3× 像素目标的精确逻辑点画布尺寸（pointSize × 3.0 == targetPixelSize3x）。
    var canvasPointSize: CGSize {
        let px = targetPixelSize3x
        return CGSize(width: CGFloat(px.width) / 3.0, height: CGFloat(px.height) / 3.0)
    }

    var aspectRatio: CGFloat {
        let px = targetPixelSize3x
        return CGFloat(px.width) / CGFloat(px.height)
    }

    var fileNameSlug: String {
        switch self {
        case .square1x1: return "1x1"
        case .portrait3x4: return "3x4"
        case .story9x16: return "9x16"
        case .landscape16x9: return "16x9"
        }
    }

    var layoutMode: PosterGlanceAspectLayoutMode {
        switch self {
        case .square1x1: return .squareCompactGrid
        case .portrait3x4: return .editorialPortrait
        case .story9x16: return .verticalStoryImpact
        case .landscape16x9: return .landscapeDualZone
        }
    }

    var symbolName: String {
        switch self {
        case .square1x1: return "square"
        case .portrait3x4: return "rectangle.portrait"
        case .story9x16: return "iphone"
        case .landscape16x9: return "rectangle"
        }
    }
}

/// 按画幅、风格、卡片数计算的排版度量参数，确保任意比例 3× 渲染零裁切。
struct PosterGlanceCanvasMetrics: Equatable, Sendable {
    let canvasSize: CGSize
    let outerPaddingHorizontal: CGFloat
    let outerPaddingTop: CGFloat
    let outerPaddingBottom: CGFloat
    let titleFontSize: CGFloat
    let sectionSpacing: CGFloat
    let bezelOuterPadding: CGFloat
    let bezelInnerPadding: CGFloat
    let bezelCornerRadius: CGFloat
    let innerTrayCornerRadius: CGFloat
    let cardCornerRadius: CGFloat
    let cardSpacing: CGFloat
    let bannerSummarySize: CGFloat
    let bannerDivergenceSize: CGFloat
    let bannerHorizontalPadding: CGFloat
    let bannerVerticalPadding: CGFloat
    let cardHeaderSize: CGFloat
    let cardVerdictSize: CGFloat
    let cardRationaleSize: CGFloat
    let cardRationaleLineLimit: Int
    let cardHorizontalPadding: CGFloat
    let cardVerticalPadding: CGFloat
    let promptFontSize: CGFloat
    let promptBadgeSize: CGFloat
    let gridColumns: Int

    static func resolve(
        aspect: PosterGlanceAspectStyle,
        isCompactStyle: Bool,
        cardCount: Int,
        hasCreatorFooter: Bool = false
    ) -> PosterGlanceCanvasMetrics {
        let size = aspect.canvasPointSize
        switch aspect {
        case .square1x1:
            let cols = cardCount <= 1 ? 1 : (cardCount >= 5 ? 3 : 2)
            let isDense = cardCount >= 3 || hasCreatorFooter
            return PosterGlanceCanvasMetrics(
                canvasSize: size,
                outerPaddingHorizontal: isCompactStyle ? 10 : 14,
                outerPaddingTop: isCompactStyle ? 10 : 12,
                outerPaddingBottom: isCompactStyle ? 10 : 12,
                titleFontSize: hasCreatorFooter ? 17 : 19,
                sectionSpacing: hasCreatorFooter ? 6 : 8,
                bezelOuterPadding: 6,
                bezelInnerPadding: 6,
                bezelCornerRadius: 22,
                innerTrayCornerRadius: 16,
                cardCornerRadius: 11,
                cardSpacing: 6,
                bannerSummarySize: isDense ? 11.5 : 12.5,
                bannerDivergenceSize: isDense ? 10 : 11,
                bannerHorizontalPadding: 10,
                bannerVerticalPadding: hasCreatorFooter ? 6 : 7,
                cardHeaderSize: 9.5,
                cardVerdictSize: hasCreatorFooter ? 21 : (cardCount <= 2 ? 32 : 25),
                cardRationaleSize: hasCreatorFooter ? 9.2 : 10,
                cardRationaleLineLimit: hasCreatorFooter ? 2 : 2,
                cardHorizontalPadding: 9,
                cardVerticalPadding: hasCreatorFooter ? 6 : 8,
                promptFontSize: 10,
                promptBadgeSize: 9.5,
                gridColumns: cols
            )

        case .portrait3x4:
            let cols = cardCount <= 1 ? 1 : (cardCount >= 5 ? 3 : 2)
            return PosterGlanceCanvasMetrics(
                canvasSize: size,
                outerPaddingHorizontal: isCompactStyle ? 12 : 16,
                outerPaddingTop: isCompactStyle ? 12 : 18,
                outerPaddingBottom: isCompactStyle ? 12 : 16,
                titleFontSize: hasCreatorFooter ? 21 : 23,
                sectionSpacing: hasCreatorFooter ? 8 : 11,
                bezelOuterPadding: 7,
                bezelInnerPadding: 7,
                bezelCornerRadius: 24,
                innerTrayCornerRadius: 17,
                cardCornerRadius: 12,
                cardSpacing: 7,
                bannerSummarySize: 13,
                bannerDivergenceSize: 11.5,
                bannerHorizontalPadding: 12,
                bannerVerticalPadding: 9,
                cardHeaderSize: 10.5,
                cardVerdictSize: hasCreatorFooter ? 29 : (cardCount <= 2 ? 38 : 33),
                cardRationaleSize: hasCreatorFooter ? 10.5 : 11.5,
                cardRationaleLineLimit: 3,
                cardHorizontalPadding: 11,
                cardVerticalPadding: hasCreatorFooter ? 8 : 10,
                promptFontSize: 11,
                promptBadgeSize: 10.5,
                gridColumns: cols
            )

        case .story9x16:
            let cols = cardCount <= 1 ? 1 : (cardCount >= 5 ? 3 : 2)
            return PosterGlanceCanvasMetrics(
                canvasSize: size,
                outerPaddingHorizontal: isCompactStyle ? 14 : 18,
                outerPaddingTop: isCompactStyle ? 22 : 28,
                outerPaddingBottom: isCompactStyle ? 20 : 24,
                titleFontSize: 26,
                sectionSpacing: 14,
                bezelOuterPadding: 8,
                bezelInnerPadding: 8,
                bezelCornerRadius: 26,
                innerTrayCornerRadius: 18,
                cardCornerRadius: 13,
                cardSpacing: 8,
                bannerSummarySize: 13.5,
                bannerDivergenceSize: 12,
                bannerHorizontalPadding: 12,
                bannerVerticalPadding: 10,
                cardHeaderSize: 11,
                cardVerdictSize: cardCount <= 2 ? 42 : 36,
                cardRationaleSize: 12,
                cardRationaleLineLimit: 3,
                cardHorizontalPadding: 12,
                cardVerticalPadding: 12,
                promptFontSize: 11.5,
                promptBadgeSize: 11,
                gridColumns: cols
            )

        case .landscape16x9:
            // 16:9 紧凑卡片版使用 1×4 横排；大标题海报版使用左信息+右 2×2 双区排版
            let cols: Int
            if isCompactStyle {
                cols = max(1, min(cardCount, 4))
            } else {
                cols = cardCount <= 1 ? 1 : 2
            }
            return PosterGlanceCanvasMetrics(
                canvasSize: size,
                outerPaddingHorizontal: isCompactStyle ? 12 : 16,
                outerPaddingTop: isCompactStyle ? 10 : 14,
                outerPaddingBottom: isCompactStyle ? 10 : 14,
                titleFontSize: hasCreatorFooter ? 17.5 : 19.5,
                sectionSpacing: 8,
                bezelOuterPadding: 6,
                bezelInnerPadding: 6,
                bezelCornerRadius: 20,
                innerTrayCornerRadius: 14,
                cardCornerRadius: 11,
                cardSpacing: 6,
                bannerSummarySize: 11.5,
                bannerDivergenceSize: 10,
                bannerHorizontalPadding: 10,
                bannerVerticalPadding: 7,
                cardHeaderSize: 9.5,
                cardVerdictSize: isCompactStyle ? 26 : (cardCount <= 2 ? 34 : 26),
                cardRationaleSize: 10,
                cardRationaleLineLimit: 3,
                cardHorizontalPadding: 9,
                cardVerticalPadding: 8,
                promptFontSize: 10,
                promptBadgeSize: 9.5,
                gridColumns: cols
            )
        }
    }
}

// MARK: - 创作者个人 IP 署名与二维码配置

/// 创作者个人 IP 署名与分享二维码嵌入配置，持久化于 `UserDefaults` 下次自动带出。
struct SocialPosterCreatorSignature: Equatable, Codable, Sendable {
    var isEnabled: Bool = false
    /// 创作者昵称（例如「Kown 评测君」）。
    var displayName: String = ""
    /// 社媒账号 `@handle`（可自动补全 `@` 前缀）。
    var handle: String = ""
    /// 一句话 Slogan / 简介。
    var slogan: String = ""
    /// 是否在署名角标右侧嵌入原生 CoreImage 分享二维码。
    var showQRCode: Bool = false
    /// 创作者主页 / 文章 / 公开对战页链接。
    var shareURLString: String = ""
    /// 二维码旁微型引导文案（如「扫码看原文」）。
    var qrCaption: String = "扫码看原文"

    static let empty = SocialPosterCreatorSignature()

    var trimmedDisplayName: String {
        displayName.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var normalizedHandle: String {
        let trimmed = handle.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        return trimmed.hasPrefix("@") ? trimmed : "@\(trimmed)"
    }

    var trimmedSlogan: String {
        slogan.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var trimmedQRCaption: String {
        let trimmed = qrCaption.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? "扫码看原文" : String(trimmed.prefix(10))
    }

    /// 规范化后的可扫码分享链接；空白时返回 `nil`。
    var sanitizedShareURL: String? {
        let trimmed = shareURLString.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.contains("://") {
            return trimmed
        }
        return "https://\(trimmed)"
    }

    /// 署名徽章首字母单字头像。
    var monogramLetter: String {
        if let first = trimmedDisplayName.first {
            return String(first).uppercased()
        }
        let rawHandle = normalizedHandle.dropFirst()
        if let first = rawHandle.first {
            return String(first).uppercased()
        }
        return "K"
    }

    var hasVisibleIdentity: Bool {
        !trimmedDisplayName.isEmpty || !normalizedHandle.isEmpty || !trimmedSlogan.isEmpty
    }

    var shouldRenderQRCode: Bool {
        isEnabled && showQRCode && sanitizedShareURL != nil
    }

    var shouldRenderCreatorBar: Bool {
        isEnabled && (hasVisibleIdentity || shouldRenderQRCode)
    }
}

/// 创作者个人 IP 署名 `UserDefaults` 持久化存储（支持注入隔离 `UserDefaults` 便于单元测试）。
enum SocialPosterCreatorStore {
    static let storageKey = "kown.socialPoster.creatorSignature.v1"

    static func load(from defaults: UserDefaults = .standard) -> SocialPosterCreatorSignature {
        guard let data = defaults.data(forKey: storageKey),
              let decoded = try? JSONDecoder().decode(SocialPosterCreatorSignature.self, from: data) else {
            return .empty
        }
        return decoded
    }

    static func save(_ signature: SocialPosterCreatorSignature, to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(signature) else { return }
        defaults.set(data, forKey: storageKey)
    }

    static func clear(in defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: storageKey)
    }
}

// MARK: - 配套社媒爆款发帖文案一键生成器

/// 一键生成的配套社媒发帖文案结构。
struct GeneratedSocialPosterCopy: Equatable, Sendable {
    let hookTitle: String
    let body: String
    let hashtags: [String]
    let fullText: String
}

/// 根据当前海报分歧结论、目标社媒画幅比例与创作者署名自动生成高互动发帖文案，严格遵守 SafeShare PII 脱敏。
enum SocialPosterCopyGenerator {
    static func generate(
        payload: PosterGlancePayload,
        options: PosterGlanceRenderOptions
    ) -> GeneratedSocialPosterCopy {
        let resolved = payload.resolvedForDisplay(options: options).payload
        let modelCount = max(resolved.cards.count, 1)
        let hasDissent = resolved.cards.contains(where: \.isDissenting)
        let cleanPrompt = resolved.promptText.trimmingCharacters(in: .whitespacesAndNewlines)
        let promptSnippet = cleanPrompt.isEmpty ? "这个热门问题" : cleanPrompt
        let summary = resolved.bannerSummary.trimmingCharacters(in: .whitespacesAndNewlines)
        let divergence = resolved.bannerDivergence.trimmingCharacters(in: .whitespacesAndNewlines)

        let hookTitle: String
        let callToAction: String
        var tags: [String]

        switch options.aspectStyle {
        case .portrait3x4:
            hookTitle = hasDissent
                ? "🔥 实测 \(modelCount) 个 AI 居然吵起来了：\(summary)！"
                : "✅ 同时问了 \(modelCount) 个 AI，结论居然全票一致：\(summary)"
            callToAction = hasDissent
                ? "👇 你更站多数派还是异议派？评论区聊聊你的判断！"
                : "👇 你认同这波 AI 共识吗？评论区说说你的看法！"
            tags = ["#AI实测", "#多模型对比", "#小红书AI", "#Kown一眼看结论"]
        case .story9x16:
            hookTitle = hasDissent
                ? "⚡ \(modelCount) 大 AI 同题翻车还是反转？\(summary)！"
                : "⚡ \(modelCount) 大 AI 一眼看结论：\(summary)"
            callToAction = "投票区：这题你会听哪个 AI 的？"
            tags = ["#AI对比", "#大模型评测", "#科技日常", "#Kown"]
        case .landscape16x9:
            hookTitle = "【多模型横评】\(promptSnippet) — \(summary)"
            callToAction = "完整结论卡见配图，欢迎转发讨论你心中的最优解。"
            tags = ["#AI评测", "#LLM对比", "#多模型工作流", "#Kown"]
        case .square1x1, .none:
            hookTitle = "把「\(promptSnippet)」同时抛给 \(modelCount) 个 AI：\(summary)"
            callToAction = hasDissent
                ? "同样的问题，不同模型给的理由完全不一样，你站哪一边？"
                : "这回几个主流模型观点难得一致，你怎么看？"
            tags = ["#AI对比", "#多模型实测", "#实用干货", "#Kown一眼看结论"]
        }

        tags.append(hasDissent ? "#AI分歧现场" : "#AI达成共识")

        var bodyLines: [String] = []
        bodyLines.append("📌 提问：\(promptSnippet)")
        if !divergence.isEmpty {
            bodyLines.append("⚡️ \(divergence)")
        }

        let cardBullets = resolved.cards.prefix(4).map { card -> String in
            let label = card.headerLabel(for: options.labelMode)
            let marker = card.isDissenting ? "🔸" : "▫️"
            return "\(marker) \(label)【\(card.verdict)】：\(card.rationale)"
        }
        if !cardBullets.isEmpty {
            bodyLines.append(contentsOf: cardBullets)
        }

        bodyLines.append(callToAction)

        let sig = options.creatorSignature
        if sig.isEnabled && (sig.hasVisibleIdentity || sig.sanitizedShareURL != nil) {
            var creditParts: [String] = []
            if !sig.trimmedDisplayName.isEmpty { creditParts.append(sig.trimmedDisplayName) }
            if !sig.normalizedHandle.isEmpty { creditParts.append(sig.normalizedHandle) }
            if !creditParts.isEmpty {
                bodyLines.append("— 整理自 \(creditParts.joined(separator: " "))")
            }
            if let shareURL = sig.sanitizedShareURL {
                bodyLines.append("🔗 \(shareURL)")
            }
        }

        let bodyText = bodyLines.joined(separator: "\n")
        let hashtagLine = tags.joined(separator: " ")
        let fullText = "\(hookTitle)\n\n\(bodyText)\n\n\(hashtagLine)"

        return GeneratedSocialPosterCopy(
            hookTitle: hookTitle,
            body: bodyText,
            hashtags: tags,
            fullText: fullText
        )
    }
}
