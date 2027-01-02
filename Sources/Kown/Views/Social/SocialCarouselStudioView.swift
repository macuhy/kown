import ImageIO
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 6 款杂志级社媒轮播视觉主题配色与排版规范

/// 单套杂志级轮播视觉主题的完整色板与排版令牌（纯值类型，便于预览、导出与单测校验）。
struct SocialCarouselThemePalette: Sendable {
    let theme: SocialCarouselTheme
    let canvasTop: Color
    let canvasBottom: Color
    let surfaceFill: Color
    let surfaceBorder: Color
    let highlightCardFill: Color
    let highlightCardBorder: Color
    let inkPrimary: Color
    let inkSecondary: Color
    let inkMuted: Color
    let accent: Color
    let accentSecondary: Color
    let accentTextOnFill: Color
    let highlighterStroke: Color
    let pageBadgeFill: Color
    let pageBadgeText: Color
    let titleDesign: Font.Design
    let bodyDesign: Font.Design
    let isDarkCanvas: Bool

    /// 供 swatch 预览与单测断言的代表色三元组（底色 / 主强调色 / 荧光笔色）。
    let swatchHex: (background: String, accent: String, highlighter: String)

    static func palette(for theme: SocialCarouselTheme) -> SocialCarouselThemePalette {
        switch theme {
        case .creamMagazine:
            return SocialCarouselThemePalette(
                theme: .creamMagazine,
                canvasTop: Color(red: 0.980, green: 0.961, blue: 0.925),       // #FAF5EC
                canvasBottom: Color(red: 0.953, green: 0.914, blue: 0.847),    // #F3E9D8
                surfaceFill: Color(red: 1.000, green: 0.992, blue: 0.976),     // #FFFDF9
                surfaceBorder: Color(red: 0.784, green: 0.678, blue: 0.569).opacity(0.32),
                highlightCardFill: Color(red: 0.996, green: 0.949, blue: 0.855),
                highlightCardBorder: Color(red: 0.784, green: 0.333, blue: 0.239).opacity(0.38),
                inkPrimary: Color(red: 0.141, green: 0.106, blue: 0.082),      // #241B15
                inkSecondary: Color(red: 0.345, green: 0.278, blue: 0.231),
                inkMuted: Color(red: 0.522, green: 0.447, blue: 0.392),
                accent: Color(red: 0.784, green: 0.333, blue: 0.239),          // #C8553D 焦糖砖红
                accentSecondary: Color(red: 0.635, green: 0.443, blue: 0.278),
                accentTextOnFill: Color.white,
                highlighterStroke: Color(red: 0.969, green: 0.839, blue: 0.427).opacity(0.72), // #F7D66D
                pageBadgeFill: Color(red: 0.141, green: 0.106, blue: 0.082).opacity(0.08),
                pageBadgeText: Color(red: 0.141, green: 0.106, blue: 0.082),
                titleDesign: .serif,
                bodyDesign: .default,
                isDarkCanvas: false,
                swatchHex: ("#FAF5EC", "#C8553D", "#F7D66D")
            )

        case .deepSeaAmber:
            return SocialCarouselThemePalette(
                theme: .deepSeaAmber,
                canvasTop: Color(red: 0.031, green: 0.106, blue: 0.318),       // #081B51
                canvasBottom: Color(red: 0.055, green: 0.165, blue: 0.424),    // #0E2A6C
                surfaceFill: Color(red: 0.094, green: 0.200, blue: 0.455).opacity(0.78),
                surfaceBorder: Color.white.opacity(0.16),
                highlightCardFill: Color(red: 0.988, green: 0.890, blue: 0.612).opacity(0.20),
                highlightCardBorder: Color(red: 0.969, green: 0.710, blue: 0.098).opacity(0.65),
                inkPrimary: Color(red: 0.976, green: 0.984, blue: 1.000),
                inkSecondary: Color(red: 0.847, green: 0.894, blue: 0.969),
                inkMuted: Color(red: 0.663, green: 0.753, blue: 0.890),
                accent: Color(red: 0.969, green: 0.710, blue: 0.098),          // #F7B519 琥珀金
                accentSecondary: Color(red: 0.988, green: 0.890, blue: 0.612),
                accentTextOnFill: Color(red: 0.031, green: 0.086, blue: 0.200),
                highlighterStroke: Color(red: 0.969, green: 0.710, blue: 0.098).opacity(0.42),
                pageBadgeFill: Color(red: 0.969, green: 0.710, blue: 0.098).opacity(0.20),
                pageBadgeText: Color(red: 0.988, green: 0.890, blue: 0.612),
                titleDesign: .rounded,
                bodyDesign: .default,
                isDarkCanvas: true,
                swatchHex: ("#081B51", "#F7B519", "#FCE39C")
            )

        case .avantBlackGold:
            return SocialCarouselThemePalette(
                theme: .avantBlackGold,
                canvasTop: Color(red: 0.051, green: 0.055, blue: 0.071),       // #0D0E12
                canvasBottom: Color(red: 0.106, green: 0.110, blue: 0.137),    // #1B1C23
                surfaceFill: Color(red: 0.137, green: 0.141, blue: 0.173),
                surfaceBorder: Color(red: 0.847, green: 0.698, blue: 0.431).opacity(0.30),
                highlightCardFill: Color(red: 0.847, green: 0.698, blue: 0.431).opacity(0.14),
                highlightCardBorder: Color(red: 0.847, green: 0.698, blue: 0.431).opacity(0.60),
                inkPrimary: Color(red: 0.969, green: 0.953, blue: 0.918),      // #F7F3EA
                inkSecondary: Color(red: 0.816, green: 0.796, blue: 0.753),
                inkMuted: Color(red: 0.620, green: 0.592, blue: 0.541),
                accent: Color(red: 0.847, green: 0.698, blue: 0.431),          // #D8B26E 香槟金
                accentSecondary: Color(red: 0.937, green: 0.847, blue: 0.663),
                accentTextOnFill: Color(red: 0.071, green: 0.071, blue: 0.086),
                highlighterStroke: Color(red: 0.847, green: 0.698, blue: 0.431).opacity(0.38),
                pageBadgeFill: Color(red: 0.847, green: 0.698, blue: 0.431).opacity(0.16),
                pageBadgeText: Color(red: 0.937, green: 0.847, blue: 0.663),
                titleDesign: .serif,
                bodyDesign: .default,
                isDarkCanvas: true,
                swatchHex: ("#0D0E12", "#D8B26E", "#EFD8A9")
            )

        case .dopaminePop:
            return SocialCarouselThemePalette(
                theme: .dopaminePop,
                canvasTop: Color(red: 1.000, green: 0.969, blue: 0.929),       // #FFF7ED
                canvasBottom: Color(red: 0.988, green: 0.929, blue: 0.969),    // #FCEDF7
                surfaceFill: Color.white,
                surfaceBorder: Color(red: 0.086, green: 0.067, blue: 0.133).opacity(0.16),
                highlightCardFill: Color(red: 1.000, green: 0.941, blue: 0.620).opacity(0.65),
                highlightCardBorder: Color(red: 1.000, green: 0.302, blue: 0.427).opacity(0.65),
                inkPrimary: Color(red: 0.086, green: 0.067, blue: 0.133),      // #161122
                inkSecondary: Color(red: 0.259, green: 0.227, blue: 0.337),
                inkMuted: Color(red: 0.439, green: 0.396, blue: 0.525),
                accent: Color(red: 1.000, green: 0.302, blue: 0.427),          // #FF4D6D 多巴胺珊瑚粉
                accentSecondary: Color(red: 0.392, green: 0.145, blue: 0.784), // #6425C8 电光紫
                accentTextOnFill: Color.white,
                highlighterStroke: Color(red: 1.000, green: 0.835, blue: 0.247).opacity(0.82), // #FFD53F 柠黄
                pageBadgeFill: Color(red: 0.392, green: 0.145, blue: 0.784).opacity(0.12),
                pageBadgeText: Color(red: 0.392, green: 0.145, blue: 0.784),
                titleDesign: .rounded,
                bodyDesign: .rounded,
                isDarkCanvas: false,
                swatchHex: ("#FFF7ED", "#FF4D6D", "#FFD53F")
            )

        case .paperExcerpt:
            return SocialCarouselThemePalette(
                theme: .paperExcerpt,
                canvasTop: Color(red: 0.961, green: 0.937, blue: 0.878),       // #F5EFE0
                canvasBottom: Color(red: 0.929, green: 0.890, blue: 0.800),    // #EDE3CC
                surfaceFill: Color(red: 0.984, green: 0.969, blue: 0.929),
                surfaceBorder: Color(red: 0.118, green: 0.208, blue: 0.184).opacity(0.18),
                highlightCardFill: Color(red: 0.902, green: 0.780, blue: 0.478).opacity(0.24),
                highlightCardBorder: Color(red: 0.722, green: 0.231, blue: 0.165).opacity(0.45),
                inkPrimary: Color(red: 0.118, green: 0.208, blue: 0.184),      // #1E352F 墨绿书墨
                inkSecondary: Color(red: 0.239, green: 0.318, blue: 0.294),
                inkMuted: Color(red: 0.431, green: 0.475, blue: 0.443),
                accent: Color(red: 0.722, green: 0.231, blue: 0.165),          // #B83B2A 朱砂印泥
                accentSecondary: Color(red: 0.180, green: 0.353, blue: 0.298),
                accentTextOnFill: Color(red: 0.988, green: 0.969, blue: 0.937),
                highlighterStroke: Color(red: 0.894, green: 0.769, blue: 0.424).opacity(0.68), // 书摘鹅黄
                pageBadgeFill: Color(red: 0.118, green: 0.208, blue: 0.184).opacity(0.08),
                pageBadgeText: Color(red: 0.118, green: 0.208, blue: 0.184),
                titleDesign: .serif,
                bodyDesign: .serif,
                isDarkCanvas: false,
                swatchHex: ("#F5EFE0", "#B83B2A", "#E4C46C")
            )

        case .geekBlueprint:
            return SocialCarouselThemePalette(
                theme: .geekBlueprint,
                canvasTop: Color(red: 0.043, green: 0.145, blue: 0.271),       // #0B2545
                canvasBottom: Color(red: 0.067, green: 0.204, blue: 0.376),    // #113460
                surfaceFill: Color(red: 0.082, green: 0.235, blue: 0.420).opacity(0.76),
                surfaceBorder: Color(red: 0.220, green: 0.741, blue: 0.973).opacity(0.32),
                highlightCardFill: Color(red: 0.176, green: 0.831, blue: 0.749).opacity(0.16),
                highlightCardBorder: Color(red: 0.220, green: 0.741, blue: 0.973).opacity(0.62),
                inkPrimary: Color(red: 0.941, green: 0.969, blue: 1.000),      // #F0F7FF
                inkSecondary: Color(red: 0.788, green: 0.878, blue: 0.957),
                inkMuted: Color(red: 0.545, green: 0.710, blue: 0.855),
                accent: Color(red: 0.220, green: 0.741, blue: 0.973),          // #38BDF8 荧光青
                accentSecondary: Color(red: 0.176, green: 0.831, blue: 0.749), // #2DD4BF 极客青绿
                accentTextOnFill: Color(red: 0.039, green: 0.114, blue: 0.212),
                highlighterStroke: Color(red: 0.176, green: 0.831, blue: 0.749).opacity(0.38),
                pageBadgeFill: Color(red: 0.220, green: 0.741, blue: 0.973).opacity(0.18),
                pageBadgeText: Color(red: 0.549, green: 0.871, blue: 1.000),
                titleDesign: .monospaced,
                bodyDesign: .default,
                isDarkCanvas: true,
                swatchHex: ("#0B2545", "#38BDF8", "#2DD4BF")
            )
        }
    }
}

// MARK: - 轮播卡片防溢出排版策略（纯值类型，供视图与单测共用）

/// 针对小红书 3:4、Instagram 4:5 与方图 1:1 在极端超长/超短文本下的自适应字号与行预算策略。
struct SocialCarouselTypographySpec: Equatable, Sendable {
    let coverTitleSize: CGFloat
    let sectionTitleSize: CGFloat
    let bodyFontSize: CGFloat
    let bodyLineLimit: Int
    let checklistMaxItems: Int
    let aiPointsMaxItems: Int
    let rowFontSize: CGFloat
    let sectionSpacing: CGFloat
    let showsInlineHighlightQuote: Bool

    static func resolve(
        aspectRatio: SocialCarouselAspectRatio,
        slide: SocialCarouselSlide
    ) -> SocialCarouselTypographySpec {
        let isSquare = (aspectRatio == .square1x1)
        let isIG4x5 = (aspectRatio == .instagram4x5)
        let titleLen = slide.title.count
        let bodyLen = slide.body.count
        let bulletCount = slide.bulletPoints.count
        let aiCount = slide.aiPoints.count

        let coverTitleSize = SocialTypographyGuard.dynamicFontSize(
            base: isSquare ? 25 : (isIG4x5 ? 28 : 31),
            minSize: isSquare ? 18 : 21,
            textLength: titleLen,
            softThreshold: 14,
            hardThreshold: 34
        )
        let sectionTitleSize = SocialTypographyGuard.dynamicFontSize(
            base: isSquare ? 18 : 22,
            minSize: isSquare ? 14.5 : 17,
            textLength: titleLen,
            softThreshold: 12,
            hardThreshold: 28
        )
        let bodyFontSize = SocialTypographyGuard.dynamicFontSize(
            base: isSquare ? 13 : 14.5,
            minSize: isSquare ? 11 : 12.5,
            textLength: bodyLen,
            softThreshold: 64,
            hardThreshold: 120
        )
        let rowFontSize = SocialTypographyGuard.dynamicFontSize(
            base: isSquare ? 12 : 13.5,
            minSize: isSquare ? 10.5 : 11.5,
            textLength: max(slide.bulletPoints.map(\.count).max() ?? 0, slide.aiPoints.map(\.summary.count).max() ?? 0),
            softThreshold: 28,
            hardThreshold: 56
        )

        let bodyLineLimit: Int = isSquare ? 4 : (isIG4x5 ? 6 : 7)
        let checklistMaxItems: Int = isSquare ? min(3, max(1, bulletCount)) : min(4, max(1, bulletCount))
        let aiPointsMaxItems: Int = isSquare ? min(2, max(1, aiCount)) : min(3, max(1, aiCount))
        let sectionSpacing: CGFloat = isSquare ? 8 : (isIG4x5 ? 11 : 13)

        // 方图 1:1 在内容极满（如 3 条清单或 2 条长 AI 观点+正文）时自动收起装饰金句条，绝不把署名栏挤出画布
        let denseSquare = isSquare && (bulletCount >= 3 || (aiCount >= 2 && bodyLen > 0) || bodyLen > 90)
        return SocialCarouselTypographySpec(
            coverTitleSize: coverTitleSize,
            sectionTitleSize: sectionTitleSize,
            bodyFontSize: bodyFontSize,
            bodyLineLimit: bodyLineLimit,
            checklistMaxItems: checklistMaxItems,
            aiPointsMaxItems: aiPointsMaxItems,
            rowFontSize: rowFontSize,
            sectionSpacing: sectionSpacing,
            showsInlineHighlightQuote: !denseSquare
        )
    }
}

// MARK: - 重点句荧光笔下划线组件

/// 杂志级重点金句渲染器：在文字底部叠加半透明荧光笔手绘感下划线与左侧强调竖线。
struct SocialCarouselHighlightQuoteView: View {
    let text: String
    let palette: SocialCarouselThemePalette
    var compact: Bool = false

    var body: some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            EmptyView().kownEraseToAnyView()
        } else {
            HStack(alignment: .top, spacing: 9) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(palette.accent)
                    .frame(width: 3.5)

                VStack(alignment: .leading, spacing: 4) {
                    Text(SocialTypographyGuard.applyCJKLineBreakPolish(trimmed))
                        .font(.system(size: compact ? 12.5 : 14, weight: .bold, design: palette.titleDesign))
                        .foregroundStyle(palette.inkPrimary)
                        .lineSpacing(3)
                        .lineLimit(compact ? 2 : 3)
                        .minimumScaleFactor(0.84)
                        .fixedSize(horizontal: false, vertical: true)
                        .background(alignment: .bottomLeading) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(palette.highlighterStroke)
                                .frame(height: compact ? 7 : 8.5)
                                .offset(y: 1)
                        }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, compact ? 10 : 12)
            .padding(.vertical, compact ? 8 : 10)
            .background(
                palette.highlightCardFill,
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(palette.highlightCardBorder, lineWidth: 1)
            }
            .kownEraseToAnyView()
        }
    }
}

// MARK: - 主题艺术底纹画布

/// 按 6 套主题绘制各自的杂志装饰底纹（网格蓝图 / 书摘边框 / 多巴胺撞色块 / 黑金光晕等）。
private struct SocialCarouselThemeBackdropView: View {
    let palette: SocialCarouselThemePalette
    let size: CGSize

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [palette.canvasTop, palette.canvasBottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            themeAccentArt
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .kownEraseToAnyView()
    }

    private var themeAccentArt: AnyView {
        switch palette.theme {
        case .creamMagazine:
            return AnyView(
                ZStack(alignment: .topLeading) {
                    Rectangle()
                        .fill(palette.accent)
                        .frame(height: 5)
                    Circle()
                        .fill(palette.highlighterStroke.opacity(0.32))
                        .frame(width: 150, height: 150)
                        .offset(x: size.width - 92, y: -56)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            )

        case .deepSeaAmber:
            return AnyView(
                ZStack {
                    RadialGradient(
                        colors: [palette.accent.opacity(0.20), Color.clear],
                        center: .topTrailing,
                        startRadius: 10,
                        endRadius: size.width * 0.72
                    )
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(palette.accent.opacity(0.28), lineWidth: 1.2)
                        .padding(10)
                }
            )

        case .avantBlackGold:
            return AnyView(
                ZStack {
                    LinearGradient(
                        colors: [palette.accent.opacity(0.55), palette.accent.opacity(0.05), palette.accent.opacity(0.40)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .frame(height: 2.5)
                    .frame(maxHeight: .infinity, alignment: .top)

                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(palette.accent.opacity(0.24), lineWidth: 1)
                        .padding(12)
                }
            )

        case .dopaminePop:
            return AnyView(
                ZStack {
                    Circle()
                        .fill(palette.accent.opacity(0.18))
                        .frame(width: 170, height: 170)
                        .offset(x: size.width * 0.36, y: -size.height * 0.36)
                    Circle()
                        .fill(palette.accentSecondary.opacity(0.14))
                        .frame(width: 150, height: 150)
                        .offset(x: -size.width * 0.38, y: size.height * 0.36)
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(palette.inkPrimary.opacity(0.14), lineWidth: 1.5)
                        .padding(10)
                }
            )

        case .paperExcerpt:
            return AnyView(
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(palette.inkPrimary.opacity(0.16), lineWidth: 1)
                        .padding(12)
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .strokeBorder(palette.inkPrimary.opacity(0.08), lineWidth: 0.7)
                        .padding(16)
                }
            )

        case .geekBlueprint:
            return AnyView(
                Canvas { context, canvasSize in
                    let step: CGFloat = 24
                    var gridPath = Path()
                    var x: CGFloat = 0
                    while x <= canvasSize.width {
                        gridPath.move(to: CGPoint(x: x, y: 0))
                        gridPath.addLine(to: CGPoint(x: x, y: canvasSize.height))
                        x += step
                    }
                    var y: CGFloat = 0
                    while y <= canvasSize.height {
                        gridPath.move(to: CGPoint(x: 0, y: y))
                        gridPath.addLine(to: CGPoint(x: canvasSize.width, y: y))
                        y += step
                    }
                    context.stroke(
                        gridPath,
                        with: .color(Color(red: 0.220, green: 0.741, blue: 0.973).opacity(0.12)),
                        lineWidth: 0.6
                    )
                }
            )
        }
    }
}

// MARK: - 高保真杂志卡片画布（预览与 3× ImageRenderer 共用）

/// 单张小红书 / Instagram 轮播卡片画布，严格锁定画幅比例（3:4 / 4:5 / 1:1），
/// 内置杂志页眉、页码 `01/06`、5 类结构化布局、荧光笔重点句下划线、创作者署名栏与左滑引导角标。
struct SocialCarouselSlideCanvasView: View {
    let slide: SocialCarouselSlide
    let pageIndex: Int
    let totalPages: Int
    let aspectRatio: SocialCarouselAspectRatio
    let theme: SocialCarouselTheme
    let author: SocialCarouselAuthorSignature

    private var palette: SocialCarouselThemePalette {
        SocialCarouselThemePalette.palette(for: theme)
    }

    private var canvasSize: CGSize {
        aspectRatio.pointSize
    }

    private var isCompactSquare: Bool {
        aspectRatio == .square1x1
    }

    private var horizontalPadding: CGFloat {
        aspectRatio == .xiaohongshu3x4 ? 26 : 22
    }

    private var verticalPadding: CGFloat {
        isCompactSquare ? 20 : 24
    }

    private var pageBadgeText: String {
        SocialCarouselSlide.formattedPageNumber(index: pageIndex, total: totalPages)
    }

    private var shouldShowSwipeHint: Bool {
        slide.showsSwipeHint && pageIndex < max(0, totalPages - 1)
    }

    private var typo: SocialCarouselTypographySpec {
        SocialCarouselTypographySpec.resolve(aspectRatio: aspectRatio, slide: slide)
    }

    var body: some View {
        ZStack {
            SocialCarouselThemeBackdropView(palette: palette, size: canvasSize)

            VStack(alignment: .leading, spacing: isCompactSquare ? 9 : 13) {
                topEditorialBar
                slideKindContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
                bottomSignatureAndSwipeBar
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, verticalPadding)
            .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
        }
        .frame(width: canvasSize.width, height: canvasSize.height)
        .clipped()
        .environment(\.colorScheme, palette.isDarkCanvas ? .dark : .light)
        .kownEraseToAnyView()
    }

    // MARK: - 顶部页眉（栏目眉标 + 01/06 页码）

    private var topEditorialBar: some View {
        HStack(alignment: .center, spacing: 8) {
            HStack(spacing: 5) {
                Circle()
                    .fill(palette.accent)
                    .frame(width: 6, height: 6)
                Text(slide.kicker.isEmpty ? slide.kind.defaultKicker : slide.kicker)
                    .font(.system(size: 11, weight: .bold, design: palette.titleDesign))
                    .foregroundStyle(palette.accent)
                    .lineLimit(1)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(palette.accent.opacity(palette.isDarkCanvas ? 0.16 : 0.11), in: Capsule())

            Spacer(minLength: 6)

            Text(theme.issueTag)
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(palette.inkMuted)
                .lineLimit(1)

            Text(pageBadgeText)
                .font(.system(size: 11.5, weight: .heavy, design: .monospaced))
                .foregroundStyle(palette.pageBadgeText)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(palette.pageBadgeFill, in: Capsule())
        }
        .kownEraseToAnyView()
    }

    // MARK: - 5 类页面结构分发（AnyView 分段保持极浅栈深）

    private var slideKindContent: AnyView {
        switch slide.kind {
        case .coverHook:
            return AnyView(coverHookBody)
        case .verdictOverview:
            return AnyView(verdictOverviewBody)
        case .aiPerspective:
            return AnyView(aiPerspectiveBody)
        case .actionChecklist:
            return AnyView(actionChecklistBody)
        case .interactiveOutro:
            return AnyView(interactiveOutroBody)
        }
    }

    // 1) 封面爆款钩子页
    private var coverHookBody: some View {
        let spec = typo
        return VStack(alignment: .leading, spacing: spec.sectionSpacing) {
            Spacer(minLength: isCompactSquare ? 2 : 12)

            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(palette.accent)
                .frame(width: 42, height: 4)

            Text(SocialTypographyGuard.applyCJKLineBreakPolish(slide.title.isEmpty ? "值得收藏的高密度实测" : slide.title))
                .font(.system(size: spec.coverTitleSize, weight: .heavy, design: palette.titleDesign))
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(isCompactSquare ? 3 : 4)
                .lineLimit(3)
                .minimumScaleFactor(0.72)

            if !slide.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(SocialTypographyGuard.applyCJKLineBreakPolish(slide.subtitle))
                    .font(.system(size: isCompactSquare ? 12.5 : 14.5, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(3.5)
                    .lineLimit(isCompactSquare ? 2 : 3)
            }

            if spec.showsInlineHighlightQuote,
               !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SocialCarouselHighlightQuoteView(
                    text: slide.highlightQuote,
                    palette: palette,
                    compact: isCompactSquare
                )
            }

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(SocialTypographyGuard.applyCJKLineBreakPolish(slide.body))
                    .font(.system(size: spec.bodyFontSize, weight: .regular, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(3)
                    .lineLimit(isCompactSquare ? 2 : 3)
            }

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kownEraseToAnyView()
    }

    // 2) 核心结论速览页
    private var verdictOverviewBody: some View {
        let spec = typo
        return VStack(alignment: .leading, spacing: spec.sectionSpacing) {
            VStack(alignment: .leading, spacing: 5) {
                Text("核心结论")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(palette.accentTextOnFill)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent, in: Capsule())

                Text(SocialTypographyGuard.applyCJKLineBreakPolish(slide.title.isEmpty ? "先看核心判断" : slide.title))
                    .font(.system(size: spec.sectionTitleSize, weight: .heavy, design: palette.titleDesign))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.76)

                if !slide.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(SocialTypographyGuard.applyCJKLineBreakPolish(slide.subtitle))
                        .font(.system(size: 12, weight: .semibold, design: palette.bodyDesign))
                        .foregroundStyle(palette.accent)
                        .lineLimit(isCompactSquare ? 1 : 2)
                }
            }
            .padding(isCompactSquare ? 10 : 14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surfaceFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.surfaceBorder, lineWidth: 1)
            }
            .kownEraseToAnyView()

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(SocialTypographyGuard.applyCJKLineBreakPolish(slide.body))
                    .font(.system(size: spec.bodyFontSize, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkPrimary)
                    .lineSpacing(isCompactSquare ? 3.5 : 5)
                    .lineLimit(spec.bodyLineLimit)
                    .minimumScaleFactor(0.84)
            }

            if spec.showsInlineHighlightQuote,
               !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SocialCarouselHighlightQuoteView(
                    text: slide.highlightQuote,
                    palette: palette,
                    compact: isCompactSquare
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kownEraseToAnyView()
    }

    // 3) 多 AI 观点拆解页
    private var aiPerspectiveBody: some View {
        let spec = typo
        return VStack(alignment: .leading, spacing: spec.sectionSpacing) {
            slideSectionHeader

            VStack(spacing: isCompactSquare ? 7 : 10) {
                ForEach(slide.aiPoints.prefix(spec.aiPointsMaxItems)) { point in
                    aiPerspectiveRow(point)
                }
            }

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(SocialTypographyGuard.applyCJKLineBreakPolish(slide.body))
                    .font(.system(size: spec.bodyFontSize, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(3)
                    .lineLimit(isCompactSquare ? 2 : 3)
            }

            if spec.showsInlineHighlightQuote,
               !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SocialCarouselHighlightQuoteView(
                    text: slide.highlightQuote,
                    palette: palette,
                    compact: true
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kownEraseToAnyView()
    }

    private func aiPerspectiveRow(_ point: SocialCarouselAIPoint) -> some View {
        let spec = typo
        let cardFill = point.isHighlighted ? palette.highlightCardFill : palette.surfaceFill
        let cardBorder = point.isHighlighted ? palette.highlightCardBorder : palette.surfaceBorder
        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(point.modelName)
                    .font(.system(size: 12.5, weight: .heavy, design: palette.titleDesign))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Text(point.stanceBadge)
                    .font(.system(size: 10.5, weight: .bold, design: .rounded))
                    .foregroundStyle(point.isHighlighted ? palette.accentTextOnFill : palette.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 2.5)
                    .background(
                        point.isHighlighted ? palette.accent : palette.accent.opacity(0.14),
                        in: Capsule()
                    )
            }

            Text(SocialTypographyGuard.applyCJKLineBreakPolish(point.summary))
                .font(.system(size: spec.rowFontSize, weight: .medium, design: palette.bodyDesign))
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(3)
                .lineLimit(isCompactSquare ? 2 : 3)
                .minimumScaleFactor(0.84)
        }
        .padding(isCompactSquare ? 9 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(cardBorder, lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    // 4) 干货清单页
    private var actionChecklistBody: some View {
        let spec = typo
        return VStack(alignment: .leading, spacing: spec.sectionSpacing) {
            slideSectionHeader

            if !slide.bulletPoints.isEmpty {
                VStack(spacing: isCompactSquare ? 6 : 9) {
                    ForEach(Array(slide.bulletPoints.prefix(spec.checklistMaxItems).enumerated()), id: \.offset) { idx, item in
                        checklistRow(index: idx, text: item)
                    }
                }
            }

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(SocialTypographyGuard.applyCJKLineBreakPolish(slide.body))
                    .font(.system(size: spec.bodyFontSize, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkPrimary)
                    .lineSpacing(isCompactSquare ? 3.5 : 4.5)
                    .lineLimit(spec.bodyLineLimit)
                    .minimumScaleFactor(0.84)
                    .padding(isCompactSquare ? 10 : 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surfaceFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .kownEraseToAnyView()
            }

            if spec.showsInlineHighlightQuote,
               !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SocialCarouselHighlightQuoteView(
                    text: slide.highlightQuote,
                    palette: palette,
                    compact: true
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kownEraseToAnyView()
    }

    private func checklistRow(index: Int, text: String) -> some View {
        let spec = typo
        return HStack(alignment: .top, spacing: 10) {
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                .foregroundStyle(palette.accentTextOnFill)
                .frame(width: 24, height: 24)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Text(SocialTypographyGuard.applyCJKLineBreakPolish(text))
                .font(.system(size: spec.rowFontSize, weight: .semibold, design: palette.bodyDesign))
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(2.8)
                .lineLimit(isCompactSquare ? 2 : 3)
                .minimumScaleFactor(0.84)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, isCompactSquare ? 7 : 10)
        .background(palette.surfaceFill, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(palette.surfaceBorder, lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    // 5) 互动尾页
    private var interactiveOutroBody: some View {
        VStack(alignment: .leading, spacing: isCompactSquare ? 10 : 14) {
            Spacer(minLength: 2)

            Text(slide.title.isEmpty ? "觉得有用，记得点赞收藏" : slide.title)
                .font(.system(size: isCompactSquare ? 22 : 26, weight: .heavy, design: palette.titleDesign))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.75)

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(slide.body)
                    .font(.system(size: isCompactSquare ? 13 : 14, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(4)
                    .lineLimit(4)
            }

            if !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SocialCarouselHighlightQuoteView(
                    text: slide.highlightQuote,
                    palette: palette,
                    compact: isCompactSquare
                )
            }

            if !slide.ctaPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Label("评论区互动", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(palette.accent)
                    Text(slide.ctaPrompt)
                        .font(.system(size: isCompactSquare ? 12.5 : 13.5, weight: .bold, design: palette.bodyDesign))
                        .foregroundStyle(palette.inkPrimary)
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: false, vertical: true)
                        .lineLimit(3)
                }
                .padding(isCompactSquare ? 11 : 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(palette.surfaceFill, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(palette.accent.opacity(0.45), lineWidth: 1.2)
                }
                .kownEraseToAnyView()
            }

            HStack(spacing: 8) {
                outroPill("点赞", icon: "heart.fill")
                outroPill("收藏", icon: "star.fill")
                outroPill("关注", icon: "plus.circle.fill")
            }

            Spacer(minLength: 2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kownEraseToAnyView()
    }

    private func outroPill(_ title: String, icon: String) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 10, weight: .bold))
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
        }
        .foregroundStyle(palette.accentTextOnFill)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(palette.accent, in: Capsule())
        .kownEraseToAnyView()
    }

    private var slideSectionHeader: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(slide.title.isEmpty ? slide.kind.displayName : slide.title)
                .font(.system(size: isCompactSquare ? 19 : 22, weight: .heavy, design: palette.titleDesign))
                .foregroundStyle(palette.inkPrimary)
                .lineLimit(2)
                .minimumScaleFactor(0.78)

            if !slide.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(slide.subtitle)
                    .font(.system(size: 12, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkMuted)
                    .lineLimit(1)
            }
        }
        .kownEraseToAnyView()
    }

    // MARK: - 底部创作者署名栏 + 左滑引导角标

    private var bottomSignatureAndSwipeBar: some View {
        VStack(spacing: 8) {
            Rectangle()
                .fill(palette.surfaceBorder)
                .frame(height: 1)

            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(author.handle.isEmpty ? "@Kown AI 实验室" : author.handle)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .foregroundStyle(palette.inkPrimary)
                            .lineLimit(1)

                        if author.showBrandBadge {
                            Text("via Kown")
                                .font(.system(size: 9.5, weight: .semibold, design: .monospaced))
                                .foregroundStyle(palette.accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(palette.accent.opacity(0.14), in: Capsule())
                        }
                    }

                    if !author.tagline.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(author.tagline)
                            .font(.system(size: 9.5, weight: .medium, design: palette.bodyDesign))
                            .foregroundStyle(palette.inkMuted)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                if shouldShowSwipeHint {
                    HStack(spacing: 4) {
                        Text("左滑继续")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        Image(systemName: "arrow.right")
                            .font(.system(size: 9.5, weight: .heavy))
                    }
                    .foregroundStyle(palette.accentTextOnFill)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4.5)
                    .background(palette.accent, in: Capsule())
                    .fixedSize()
                }
            }
        }
        .kownEraseToAnyView()
    }
}


// MARK: - 工坊入口载荷与 Duo 双屏自适应布局策略

/// 打开「小红书 / Instagram 多页爆款图文轮播工坊」的请求载荷。
struct SocialCarouselStudioRequest: Identifiable, Sendable {
    let id = UUID()
    let conversationTitle: String
    let mode: ConversationMode
    let turns: [Turn]
    let initialTurnID: UUID?
    let rawFallbackText: String
    let availableProviders: [ProviderConfig]
    var initialAspectRatio: SocialCarouselAspectRatio
    var initialTheme: SocialCarouselTheme

    init(
        conversationTitle: String,
        mode: ConversationMode = .council,
        turns: [Turn],
        initialTurnID: UUID? = nil,
        availableProviders: [ProviderConfig] = [],
        initialAspectRatio: SocialCarouselAspectRatio = .xiaohongshu3x4,
        initialTheme: SocialCarouselTheme = .creamMagazine
    ) {
        self.conversationTitle = conversationTitle
        self.mode = mode
        self.turns = turns
        self.initialTurnID = initialTurnID ?? turns.last?.id
        self.rawFallbackText = ""
        self.availableProviders = availableProviders
        self.initialAspectRatio = initialAspectRatio
        self.initialTheme = initialTheme
    }

    init(
        title: String,
        rawText: String,
        mode: ConversationMode = .direct,
        availableProviders: [ProviderConfig] = [],
        initialAspectRatio: SocialCarouselAspectRatio = .xiaohongshu3x4,
        initialTheme: SocialCarouselTheme = .creamMagazine
    ) {
        self.conversationTitle = title
        self.mode = mode
        self.turns = []
        self.initialTurnID = nil
        self.rawFallbackText = rawText
        self.availableProviders = availableProviders
        self.initialAspectRatio = initialAspectRatio
        self.initialTheme = initialTheme
    }

    var initialTurn: Turn? {
        if let initialTurnID, let matched = turns.first(where: { $0.id == initialTurnID }) {
            return matched
        }
        return turns.last
    }
}

/// 轮播工坊跨平台 & iPhone Duo 双屏自适应布局决策（纯函数，便于单测验证）。
enum SocialCarouselStudioLayout {
    enum Mode: String, Equatable, Sendable {
        /// iPhone Duo 5.4" 外屏紧凑态：上下结构（上方滑页预览舞台 + 下方内联编辑）。
        case outerStacked
        /// iPhone Duo 7.6" 内屏展开态：左预览 + 24pt 折痕安全槽 + 右编辑双栏。
        case innerDualPane
        /// macOS / 大屏宽屏态：左侧高保真滑页预览舞台 + 右侧 410pt 专业工作面板。
        case desktopWide
    }

    struct Metrics: Equatable, Sendable {
        let mode: Mode
        let hingeGutter: CGFloat
        let previewColumnWidth: CGFloat?
        let editorColumnWidth: CGFloat?
        let showsCompactHeader: Bool
    }

    static func resolve(
        posture: DuoDisplayPosture,
        availableWidth: CGFloat,
        isMacOS: Bool
    ) -> Metrics {
        let safeWidth = availableWidth.isFinite ? max(0, availableWidth) : 0
        switch posture {
        case .outerCompact:
            return Metrics(
                mode: .outerStacked,
                hingeGutter: 0,
                previewColumnWidth: nil,
                editorColumnWidth: nil,
                showsCompactHeader: true
            )

        case .innerUnfolded:
            let gutter = iPhoneDuoSpec.innerHingeSafeGutter
            if safeWidth >= 560 {
                let panes = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(
                    totalWidth: safeWidth,
                    hingeGutter: gutter
                )
                return Metrics(
                    mode: .innerDualPane,
                    hingeGutter: gutter,
                    previewColumnWidth: panes.chatWidth,
                    editorColumnWidth: panes.workbenchWidth,
                    showsCompactHeader: false
                )
            }
            return Metrics(
                mode: .outerStacked,
                hingeGutter: 0,
                previewColumnWidth: nil,
                editorColumnWidth: nil,
                showsCompactHeader: true
            )

        case .desktopWide:
            if !isMacOS && safeWidth > 0 && safeWidth < 740 {
                return Metrics(
                    mode: .outerStacked,
                    hingeGutter: 0,
                    previewColumnWidth: nil,
                    editorColumnWidth: nil,
                    showsCompactHeader: true
                )
            }
            let editorW: CGFloat = safeWidth >= 1160 ? 420 : 380
            let previewW: CGFloat? = safeWidth > editorW + 16
                ? max(320, safeWidth - editorW - 16)
                : nil
            return Metrics(
                mode: .desktopWide,
                hingeGutter: 16,
                previewColumnWidth: previewW,
                editorColumnWidth: editorW,
                showsCompactHeader: false
            )
        }
    }

    /// 折痕轴向感知分屏：951×669 严格 50/50 避让 24pt 竖折痕，669×951 上下 24pt 横折痕分屏。
    static func resolveSplitMode(
        context: iPhoneDuoLayoutContext,
        viewport: DuoViewportMetrics,
        containerFrameInGlobal: CGRect
    ) -> SocialWorkshopSplitMode {
        let inspectorW: CGFloat = containerFrameInGlobal.width >= 1160 ? 420 : 380
        return SocialStudioSheetChromeSpec.resolveSplitMode(
            context: context,
            viewport: viewport,
            containerFrameInGlobal: containerFrameInGlobal,
            desktopInspectorWidth: inspectorW
        )
    }
}

/// 右侧 / 下方工坊控制面板的 3 个分区标签。
private enum SocialCarouselInspectorTab: String, CaseIterable, Identifiable, Sendable {
    case slideEditor
    case themeAndRatio
    case captionWriter

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slideEditor:   return "单页编辑"
        case .themeAndRatio: return "主题与画幅"
        case .captionWriter: return "种草文案"
        }
    }

    var symbol: String {
        switch self {
        case .slideEditor:   return "square.and.pencil"
        case .themeAndRatio: return "paintpalette"
        case .captionWriter: return "text.quote"
        }
    }
}

// MARK: - 红书 / IG 多页图文轮播工坊主视图

/// 小红书 / Instagram 多页爆款图文轮播工坊主视图：
/// - 支持 5.4" Duo 外屏上下预览编辑、7.6" Duo 内屏左预览右编辑双栏（避开 24pt 铰链折痕）与 macOS 宽屏；
/// - 内置实时滑页预览、单页内联编辑、6 款杂志主题、3 种黄金画幅、SafeShare 隐私脱敏开关与流式种草文案改写；
/// - 严格遵守 iOS 1MB 主线程栈安全红线：每段修饰符链 ≤ 5 层并通过 `AnyView` / `kownEraseToAnyView()` 分段擦除类型。
struct SocialCarouselStudioView: View {
    let request: SocialCarouselStudioRequest
    /// 内嵌于工作台 / 社媒总控台时由父容器注入：「完成」与 `Esc` 返回上一级而非系统 dismiss 关掉整个工作台。
    let onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var duoViewport
    @Environment(\.socialWorkshopChromeHost) private var chromeHost

    @State private var selectedTurnID: UUID?
    @State private var deck: SocialCarouselDeck
    @State private var currentSlideIndex: Int = 0
    @State private var activeTab: SocialCarouselInspectorTab = .slideEditor
    @State private var containerWidth: CGFloat = 0
    @State private var bodyFrameInGlobal: CGRect = .zero

    // 流式大模型种草文案改写状态
    @State private var isStreamingCaption = false
    @State private var streamingPreviewText = ""
    @State private var captionTask: Task<Void, Never>?

    // 导出与状态反馈（Round 5 将接入 3× 批量 PNG 渲染导出器）
    @State private var isExporting = false
    @State private var exportProgressText = ""
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var newHashtagInput = ""
    // 外屏紧凑单列「看预览也能打字」：软键盘弹起或手动收起时预览缩为顶部迷你横条
    @State private var isSoftKeyboardVisible = false
    @State private var userCollapsedPreview = false
    @State private var shareAnchor = DuoShareAnchorBox()

    init(request: SocialCarouselStudioRequest, onClose: (() -> Void)? = nil) {
        self.request = request
        self.onClose = onClose
        let initialTurn = request.initialTurn
        _selectedTurnID = State(initialValue: initialTurn?.id)
        let builtDeck: SocialCarouselDeck
        if let initialTurn {
            builtDeck = SocialCarouselGenerator.generateDeck(
                from: initialTurn,
                mode: request.mode,
                conversationTitle: request.conversationTitle,
                aspectRatio: request.initialAspectRatio,
                theme: request.initialTheme
            )
        } else {
            builtDeck = SocialCarouselGenerator.generateDeck(
                title: request.conversationTitle,
                rawText: request.rawFallbackText,
                mode: request.mode,
                aspectRatio: request.initialAspectRatio,
                theme: request.initialTheme
            )
        }
        _deck = State(initialValue: builtDeck)
    }

    private var isMacOS: Bool {
        #if os(macOS)
        return true
        #else
        return false
        #endif
    }

    private var effectiveContainerWidth: CGFloat {
        containerWidth > 0 ? containerWidth : duoContext.containerSize.width
    }

    private var layoutMetrics: SocialCarouselStudioLayout.Metrics {
        SocialCarouselStudioLayout.resolve(
            posture: duoContext.posture,
            availableWidth: effectiveContainerWidth,
            isMacOS: isMacOS
        )
    }

    private var resolvedSplitMode: SocialWorkshopSplitMode {
        let frame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: bodyFrameInGlobal,
            fallbackContext: duoContext
        )
        return SocialCarouselStudioLayout.resolveSplitMode(
            context: duoContext,
            viewport: duoViewport,
            containerFrameInGlobal: frame
        )
    }

    private var resolvedOutput: (deck: SocialCarouselDeck, report: ExportSanitizationReport) {
        deck.resolvedForExport()
    }

    private var safeSlideIndex: Int {
        guard !deck.slides.isEmpty else { return 0 }
        return min(max(0, currentSlideIndex), deck.slides.count - 1)
    }

    private var preferredCaptionProvider: ProviderConfig? {
        SocialCarouselGenerator.preferredProvider(from: request.availableProviders)
    }

    var body: some View {
        let baseContent = VStack(spacing: 0) {
            headerBar
            Divider()
            adaptiveBodyContent
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    if frame.width > 120, abs(containerWidth - frame.width) > 2 {
                        containerWidth = frame.width
                    }
                    if frame.width > 100, frame.height > 100,
                       abs(bodyFrameInGlobal.width - frame.width) > 1
                        || abs(bodyFrameInGlobal.height - frame.height) > 1
                        || abs(bodyFrameInGlobal.minX - frame.minX) > 1
                        || abs(bodyFrameInGlobal.minY - frame.minY) > 1 {
                        bodyFrameInGlobal = frame
                    }
                }
                .kownEraseToAnyView()
            Divider()
            footerActionBar
        }
        .kownSocialFullBleedWindowBackground()
        .kownTrackSoftKeyboard(isVisible: $isSoftKeyboardVisible)

        let sizedContent = applyPlatformChrome(to: baseContent)

        return sizedContent
            .onChange(of: selectedTurnID) { _, nextID in
                guard let nextID,
                      let turn = request.turns.first(where: { $0.id == nextID }) else { return }
                regenerateDeck(from: turn)
            }
            .onDisappear {
                captionTask?.cancel()
            }
            .kownEraseToAnyView()
    }

    private func applyPlatformChrome(to view: AnyView) -> AnyView {
        #if os(macOS)
        return view
            .frame(
                minWidth: SocialStudioSheetChromeSpec.macWorkshopMinSize.width,
                idealWidth: 1040,
                minHeight: SocialStudioSheetChromeSpec.macWorkshopMinSize.height,
                idealHeight: 780
            )
            .kownEraseToAnyView()
        #else
        return view
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .kownEraseToAnyView()
        #endif
    }

    // MARK: - 顶栏

    private var headerBar: some View {
        let metrics = layoutMetrics
        let embeddedHost = chromeHost.isEmbedded
        let compact = metrics.showsCompactHeader
            || SocialStudioSheetChromeSpec.usesCompactHeader(posture: duoContext.posture, containerWidth: effectiveContainerWidth)
        let btnHeight = iPhoneDuoChromeMetrics.headerButtonSide
        return HStack(spacing: 8) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(SocialCarouselThemePalette.palette(for: deck.theme).accent)
                Image(systemName: "rectangle.stack.fill")
                    .font(.system(size: embeddedHost ? 12 : 14, weight: .bold))
                    .foregroundStyle(SocialCarouselThemePalette.palette(for: deck.theme).accentTextOnFill)
            }
            .frame(width: embeddedHost ? 28 : 32, height: embeddedHost ? 28 : 32)

            VStack(alignment: .leading, spacing: 2) {
                Text(compact || embeddedHost ? "轮播图文工坊" : "小红书 / IG 多页爆款图文工坊")
                    .font(.system(embeddedHost ? .subheadline : .headline, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                if !embeddedHost {
                    Text("\(deck.aspectRatio.shortLabel) · \(deck.aspectRatio.resolutionBadge) · 共 \(deck.slides.count) 页")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if !compact && request.turns.count > 1 {
                Picker("选择轮次", selection: $selectedTurnID) {
                    ForEach(Array(request.turns.enumerated()), id: \.element.id) { idx, turn in
                        Text("第 \(idx + 1) 轮 · \(String(turn.prompt.prefix(10)))")
                            .tag(Optional(turn.id))
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 170)
            }

            Button {
                regenerateCurrentSource()
            } label: {
                Label(compact || embeddedHost ? "重拆" : "一键重拆", systemImage: "wand.and.stars")
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: btnHeight)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()

            if !embeddedHost {
                Button {
                    captionTask?.cancel()
                    SocialWorkshopCloseRouting.close(onClose: onClose, dismiss: dismiss)
                } label: {
                    Text("完成")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 4)
                        .frame(minHeight: btnHeight)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("完成并关闭轮播图文工坊")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, embeddedHost ? 6 : 10)
        .background(.bar)
        .kownEraseToAnyView()
    }

    // MARK: - Duo 三形态自适应主体

    private var adaptiveBodyContent: AnyView {
        let mode = resolvedSplitMode
        let resolved = resolvedOutput

        if mode.isSingleColumn {
            // 结构保持稳定（预览条 / 大预览均为可选分支），软键盘弹起切换时编辑区身份不变、不丢输入焦点。
            let collapsed = SocialWorkshopPreviewStripSpec.isCollapsed(
                usesCompactLayout: true,
                keyboardVisible: isSoftKeyboardVisible,
                userCollapsed: userCollapsedPreview
            )
            return VStack(spacing: 0) {
                if collapsed {
                    carouselMiniPreviewStrip(deck: resolved.deck)
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Divider()
                }
                ScrollView {
                    VStack(spacing: 14) {
                        if !collapsed {
                            SocialWorkshopCollapsePreviewButton(
                                tint: SocialCarouselThemePalette.palette(for: deck.theme).accent
                            ) {
                                withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = true }
                            }
                            SocialCarouselPreviewStageView(
                                displayDeck: resolved.deck,
                                sanitizationReport: resolved.report,
                                currentIndex: $currentSlideIndex,
                                compactMode: true,
                                onAddSlide: addNewSlide,
                                onDuplicateSlide: duplicateCurrentSlide,
                                onDeleteSlide: deleteCurrentSlide,
                                onMoveSlide: moveCurrentSlide
                            )
                        }
                        inspectorPanel(report: resolved.report)
                            .padding(.horizontal, 12)
                            .padding(.bottom, 16)
                    }
                    .padding(.top, collapsed ? 12 : 4)
                }
                .kownSocialScrollKeyboardDismiss()
                .kownSocialReclaimOuterStatusColumn()
            }
            .animation(.easeInOut(duration: 0.22), value: collapsed)
            .kownEraseToAnyView()
        }

        let isHorizontalCrease = mode.isHorizontalHingeSplit
        let stackLayout = isHorizontalCrease
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))

        let leftW: CGFloat? = {
            if case .verticalHingeSideBySide(let w, _, _) = mode { return w }
            return nil
        }()
        let upperH: CGFloat? = {
            if case .horizontalHingeTopBottom(let h, _, _) = mode { return h }
            return nil
        }()
        let rightW: CGFloat? = {
            switch mode {
            case .verticalHingeSideBySide(_, _, let w): return w
            case .desktopAsymmetric(_, let inspectorW): return inspectorW
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let lowerH: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let h) = mode { return h }
            return nil
        }()

        return stackLayout {
            ScrollView {
                SocialCarouselPreviewStageView(
                    displayDeck: resolved.deck,
                    sanitizationReport: resolved.report,
                    currentIndex: $currentSlideIndex,
                    compactMode: isHorizontalCrease,
                    onAddSlide: addNewSlide,
                    onDuplicateSlide: duplicateCurrentSlide,
                    onDeleteSlide: deleteCurrentSlide,
                    onMoveSlide: moveCurrentSlide
                )
                .padding(.vertical, 12)
            }
            .frame(width: leftW, height: upperH)
            .frame(
                maxWidth: leftW == nil ? .infinity : nil,
                maxHeight: upperH == nil ? .infinity : nil
            )
            .kownEraseToAnyView()

            switch mode {
            case .verticalHingeSideBySide(_, let gutterWidth, _):
                DuoHingeGutterDivider(width: gutterWidth, axis: .verticalCrease)
            case .horizontalHingeTopBottom(_, let gutterHeight, _):
                DuoHingeGutterDivider(width: gutterHeight, axis: .horizontalCrease)
            case .desktopAsymmetric:
                Divider()
            case .singleColumn:
                EmptyView()
            }

            ScrollView {
                inspectorPanel(report: resolved.report)
                    .padding(14)
            }
            .kownSocialScrollKeyboardDismiss()
            .frame(width: rightW, height: lowerH)
            .frame(
                maxWidth: rightW == nil ? .infinity : nil,
                maxHeight: lowerH == nil ? .infinity : nil
            )
            .kownEraseToAnyView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kownEraseToAnyView()
    }

    /// 外屏紧凑态顶部固定的实时迷你预览横条（当前页缩略图 + 页码 + 展开大图）。
    private func carouselMiniPreviewStrip(deck displayDeck: SocialCarouselDeck) -> AnyView {
        let index = min(max(0, currentSlideIndex), max(0, displayDeck.slides.count - 1))
        let canvas = displayDeck.aspectRatio.pointSize
        let thumbMaxH = SocialWorkshopPreviewStripSpec.thumbnailMaxHeight(keyboardVisible: isSoftKeyboardVisible)
        let scale = SocialWorkshopPreviewStripSpec.thumbnailScale(canvasSize: canvas, maxHeight: thumbMaxH)
        let thumbnail: AnyView
        if displayDeck.slides.indices.contains(index) {
            thumbnail = SocialCarouselSlideCanvasView(
                slide: displayDeck.slides[index],
                pageIndex: index,
                totalPages: displayDeck.slides.count,
                aspectRatio: displayDeck.aspectRatio,
                theme: displayDeck.theme,
                author: displayDeck.author
            )
            .scaleEffect(scale, anchor: .topLeading)
            .frame(width: canvas.width * scale, height: canvas.height * scale, alignment: .topLeading)
            .kownEraseToAnyView()
        } else {
            thumbnail = EmptyView().kownEraseToAnyView()
        }
        return SocialWorkshopMiniPreviewStrip(
            thumbnail: thumbnail,
            title: "实时预览 · 第 \(index + 1)/\(max(1, displayDeck.slides.count)) 页",
            subtitle: isSoftKeyboardVisible ? "边打字边看效果，收起键盘恢复大图" : "已收起预览，点右侧按钮恢复大图",
            tint: SocialCarouselThemePalette.palette(for: displayDeck.theme).accent,
            isKeyboardCompact: isSoftKeyboardVisible
        ) {
            withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = false }
        }
        .kownEraseToAnyView()
    }

    // MARK: - 右侧 / 下方工坊控制面板

    private func inspectorPanel(report: ExportSanitizationReport) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Picker("编辑分区", selection: $activeTab) {
                ForEach(SocialCarouselInspectorTab.allCases) { tab in
                    Text(tab.title).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            activeInspectorTabContent(report: report)
        }
        .kownEraseToAnyView()
    }

    private func activeInspectorTabContent(report: ExportSanitizationReport) -> AnyView {
        switch activeTab {
        case .slideEditor:
            if deck.slides.indices.contains(safeSlideIndex) {
                return AnyView(
                    SocialCarouselSlideEditorPanel(
                        slide: $deck.slides[safeSlideIndex],
                        pageIndex: safeSlideIndex,
                        totalPages: deck.slides.count
                    )
                )
            }
            return AnyView(
                Text("暂无可编辑卡片")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            )

        case .themeAndRatio:
            return AnyView(
                SocialCarouselThemeAndPrivacyPanel(
                    aspectRatio: $deck.aspectRatio,
                    theme: $deck.theme,
                    sanitizePII: $deck.sanitizePII,
                    author: $deck.author,
                    sanitizationReport: report
                )
            )

        case .captionWriter:
            return AnyView(
                SocialCarouselCaptionEditorPanel(
                    caption: $deck.caption,
                    newHashtagInput: $newHashtagInput,
                    providerName: preferredCaptionProvider?.displayName,
                    isStreaming: isStreamingCaption,
                    streamingPreview: streamingPreviewText,
                    onStartStreamRewrite: startStreamingCaptionRewrite,
                    onCancelStreamRewrite: cancelStreamingCaptionRewrite,
                    onCopyCaption: copyFormattedCaption
                )
            )
        }
    }

    // MARK: - 底部操作栏（将在 Round 5 升级接入 3× 批量 PNG 导出）

    private var footerActionBar: some View {
        VStack(spacing: 6) {
            if let feedbackMessage {
                HStack(spacing: 6) {
                    Image(systemName: feedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(feedbackIsError ? Color.orange : Color.green)
                    Text(feedbackMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(feedbackIsError ? Color.orange : Color.primary)
                        .lineLimit(2)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            } else if isExporting && !exportProgressText.isEmpty {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text(exportProgressText)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 16)
                .padding(.top, 8)
            }

            studioExportButtonsBar
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
        }
        .background(.bar)
        .kownEraseToAnyView()
    }

    private var studioExportButtonsBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                copyCaptionButton
                enqueueToHubButton
                Spacer(minLength: 6)
                exportImageButtons
            }
            VStack(spacing: 8) {
                HStack(spacing: 8) {
                    exportImageButtons
                }
                HStack(spacing: 8) {
                    copyCaptionButton
                    enqueueToHubButton
                    Spacer(minLength: 0)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var enqueueToHubButton: some View {
        Button {
            enqueueDeckToPublishHub()
        } label: {
            Label("入排期库", systemImage: "calendar.badge.plus")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .disabled(isExporting || deck.slides.isEmpty)
        .accessibilityLabel("将当前轮播图文送入社媒排期总控台并自动预检")
        .kownEraseToAnyView()
    }

    private var copyCaptionButton: some View {
        Button {
            copyFormattedCaption()
        } label: {
            Label("一键复制种草文案", systemImage: "doc.on.clipboard")
                .font(.caption.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .disabled(isExporting)
        .kownEraseToAnyView()
    }

    private var exportImageButtons: some View {
        let copySingleBtn = Button {
            performCopyCurrentSlideAction()
        } label: {
            Label("复制当前页 3× PNG", systemImage: "photo.on.rectangle")
                .font(.caption.weight(.semibold))
                .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
        }
        .buttonStyle(.bordered)
        .disabled(isExporting || deck.slides.isEmpty)
        .kownEraseToAnyView()

        let batchBtn = Button {
            performBatchExportAction()
        } label: {
            #if os(macOS)
            Label("批量导出整套 \(deck.slides.count) 张 3× PNG…", systemImage: "square.and.arrow.down.on.square.fill")
                .font(.subheadline.weight(.bold))
                .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
            #else
            Label("批量分享 \(deck.slides.count) 张 3× PNG", systemImage: "square.and.arrow.up.on.square.fill")
                .font(.subheadline.weight(.bold))
                .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
            #endif
        }
        .buttonStyle(.borderedProminent)
        .tint(SocialCarouselThemePalette.palette(for: deck.theme).accent)
        .disabled(isExporting || deck.slides.isEmpty)
        .kownDuoShareAnchor(shareAnchor)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                copySingleBtn
                batchBtn
            }
            VStack(alignment: .leading, spacing: 6) {
                batchBtn
                copySingleBtn
            }
        }
        .kownEraseToAnyView()
    }

    // MARK: - 卡片增删改排与流式改写动作

    private func regenerateCurrentSource() {
        if let selectedTurnID,
           let turn = request.turns.first(where: { $0.id == selectedTurnID }) {
            regenerateDeck(from: turn)
        } else {
            let regenerated = SocialCarouselGenerator.generateDeck(
                title: request.conversationTitle,
                rawText: request.rawFallbackText,
                mode: request.mode,
                aspectRatio: deck.aspectRatio,
                theme: deck.theme,
                author: deck.author,
                sanitizePII: deck.sanitizePII
            )
            deck = regenerated
            currentSlideIndex = 0
            showFeedback("已按语义重新智能拆分为 \(regenerated.slides.count) 张卡片", isError: false)
        }
    }

    private func regenerateDeck(from turn: Turn) {
        let regenerated = SocialCarouselGenerator.generateDeck(
            from: turn,
            mode: request.mode,
            conversationTitle: request.conversationTitle,
            aspectRatio: deck.aspectRatio,
            theme: deck.theme,
            author: deck.author,
            sanitizePII: deck.sanitizePII
        )
        deck = regenerated
        currentSlideIndex = 0
        showFeedback("已重新从本轮回答拆分为 \(regenerated.slides.count) 张轮播卡", isError: false)
    }

    private func addNewSlide() {
        guard deck.slides.count < SocialCarouselDeck.maximumAutoSlideCount else {
            showFeedback("最多支持 \(SocialCarouselDeck.maximumAutoSlideCount) 张轮播卡片", isError: true)
            return
        }
        let insertIndex = min(deck.slides.count, safeSlideIndex + 1)
        let newSlide = SocialCarouselSlide(
            kind: .actionChecklist,
            kicker: "新增要点",
            title: "补充核心干货",
            subtitle: "建议单页控制在 110 字以内",
            bulletPoints: ["在这里补充第一条高密度建议", "在这里补充第二条避坑要点"],
            highlightQuote: "一句值得划重点的金句",
            showsSwipeHint: true
        )
        deck.slides.insert(newSlide, at: insertIndex)
        currentSlideIndex = insertIndex
    }

    private func duplicateCurrentSlide() {
        guard deck.slides.count < SocialCarouselDeck.maximumAutoSlideCount,
              deck.slides.indices.contains(safeSlideIndex) else {
            showFeedback("已达 9 张卡片上限，无法继续复制", isError: true)
            return
        }
        let source = deck.slides[safeSlideIndex]
        let copy = SocialCarouselSlide(
            kind: source.kind,
            kicker: source.kicker,
            title: source.title,
            subtitle: source.subtitle,
            body: source.body,
            bulletPoints: source.bulletPoints,
            aiPoints: source.aiPoints.map {
                SocialCarouselAIPoint(
                    modelName: $0.modelName,
                    stanceBadge: $0.stanceBadge,
                    summary: $0.summary,
                    isHighlighted: $0.isHighlighted
                )
            },
            highlightQuote: source.highlightQuote,
            ctaPrompt: source.ctaPrompt,
            showsSwipeHint: source.showsSwipeHint
        )
        let targetIndex = safeSlideIndex + 1
        deck.slides.insert(copy, at: targetIndex)
        currentSlideIndex = targetIndex
    }

    private func deleteCurrentSlide() {
        guard deck.slides.count > 1, deck.slides.indices.contains(safeSlideIndex) else {
            showFeedback("至少需保留 1 张轮播卡片", isError: true)
            return
        }
        deck.slides.remove(at: safeSlideIndex)
        currentSlideIndex = min(safeSlideIndex, max(0, deck.slides.count - 1))
    }

    private func moveCurrentSlide(offset: Int) {
        let from = safeSlideIndex
        let to = from + offset
        guard deck.slides.indices.contains(from), deck.slides.indices.contains(to) else { return }
        let item = deck.slides.remove(at: from)
        deck.slides.insert(item, at: to)
        currentSlideIndex = to
    }

    private func startStreamingCaptionRewrite() {
        guard let provider = preferredCaptionProvider else {
            showFeedback("未检测到已启用大模型，请先在设置中启用任意模型", isError: true)
            return
        }
        captionTask?.cancel()
        isStreamingCaption = true
        streamingPreviewText = ""
        let snapshotDeck = resolvedOutput.deck

        captionTask = Task { @MainActor in
            do {
                let rewritten = try await SocialCarouselGenerator.streamCaptionRewrite(
                    for: snapshotDeck,
                    provider: provider,
                    onStreamChunk: { partial in
                        streamingPreviewText = partial
                    }
                )
                if !Task.isCancelled {
                    deck.caption = rewritten
                    showFeedback("已由 \(provider.displayName) 流式生成爆款种草文案与 \(rewritten.normalizedHashtags.count) 个标签", isError: false)
                }
            } catch {
                if !Task.isCancelled {
                    showFeedback("流式改写失败：\(error.localizedDescription)", isError: true)
                }
            }
            isStreamingCaption = false
        }
    }

    private func cancelStreamingCaptionRewrite() {
        captionTask?.cancel()
        isStreamingCaption = false
        showFeedback("已取消流式改写", isError: false)
    }

    private func copyFormattedCaption() {
        let result = SocialCarouselExporter.copyCaptionToClipboard(deck: deck)
        guard !result.copiedText.isEmpty else {
            showFeedback("当前种草文案为空，请先输入内容", isError: true)
            return
        }
        let suffix = result.report.sanitizationEnabled ? "（已通过 SafeShare 隐私校验）" : ""
        let count = resolvedOutput.deck.caption.normalizedHashtags.count
        showFeedback("已复制爆款标题 + Emoji 正文 + \(count) 个标签\(suffix)", isError: false)
    }

    private func enqueueDeckToPublishHub() {
        let coverTitle = deck.slides.first?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle = coverTitle.isEmpty ? deck.caption.headline : coverTitle
        let bodyText = deck.caption.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? deck.slides.map { "\($0.title)\n\($0.bulletPoints.joined(separator: "\n"))" }.joined(separator: "\n\n")
            : deck.caption.body
        let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
            title: resolvedTitle,
            platform: .xiaohongshu,
            hookLine: deck.caption.headline.isEmpty ? coverTitle : deck.caption.headline,
            body: bodyText,
            tags: deck.caption.normalizedHashtags,
            notes: "来源：小红书/图文轮播工坊（\(deck.slides.count) 页 · \(deck.aspectRatio.displayName) · \(deck.theme.displayName)）",
            sourceTitle: deck.sourceTitle,
            sourceExcerpt: coverTitle
        )
        showFeedback(receipt.feedbackMessage, isError: false)
    }

    private func performCopyCurrentSlideAction() {
        isExporting = true
        exportProgressText = "正在渲染当前页 3× 高清 PNG…"
        let ok = SocialCarouselExporter.copySlideToClipboard(deck: deck, pageIndex: safeSlideIndex)
        isExporting = false
        exportProgressText = ""
        if ok {
            let badge = deck.pageBadge(at: safeSlideIndex)
            showFeedback("已复制第 \(badge) 页 3× 高清 PNG（\(deck.aspectRatio.resolutionBadge)）到剪贴板", isError: false)
        } else {
            showFeedback("当前页 3× PNG 渲染失败，请重试", isError: true)
        }
    }

    private func performBatchExportAction() {
        guard !deck.slides.isEmpty else { return }
        #if os(macOS)
        exportBatchToFolderOnMac()
        #else
        shareBatchOnIOS()
        #endif
    }

    #if os(macOS)
    private func exportBatchToFolderOnMac() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "导出到此处"
        panel.message = "选择保存整套 \(deck.slides.count) 张 3× 高清 PNG 与种草文案的目录"
        panel.begin { response in
            guard response == .OK, let parentURL = panel.url else { return }
            let snapshotDeck = deck
            Task { @MainActor in
                isExporting = true
                exportProgressText = "准备批量渲染 3× PNG…"
                do {
                    let artifact = try await SocialCarouselExporter.exportDeckToDirectory(
                        deck: snapshotDeck,
                        parentDirectoryURL: parentURL,
                        createSubfolder: true,
                        includeCaptionFile: true,
                        onProgress: { current, total in
                            exportProgressText = "正在渲染 \(current)/\(total) 张（3× \(snapshotDeck.aspectRatio.resolutionBadge)）…"
                        }
                    )
                    isExporting = false
                    exportProgressText = ""
                    Platform.revealInExplorer(artifact.directoryURL)
                    showFeedback(
                        "已批量导出 \(artifact.imageURLs.count) 张 3× 高清 PNG + 种草文案到「\(artifact.directoryURL.lastPathComponent)」",
                        isError: false
                    )
                } catch {
                    isExporting = false
                    exportProgressText = ""
                    showFeedback("批量导出失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }
    #else
    private func shareBatchOnIOS() {
        let snapshotDeck = deck
        Task { @MainActor in
            isExporting = true
            exportProgressText = "准备批量渲染 3× PNG…"
            do {
                let artifact = try await SocialCarouselExporter.prepareTemporaryShareArtifacts(
                    deck: snapshotDeck,
                    onProgress: { current, total in
                        exportProgressText = "正在渲染 \(current)/\(total) 张（3× \(snapshotDeck.aspectRatio.resolutionBadge)）…"
                    }
                )
                isExporting = false
                exportProgressText = ""
                var items: [Any] = artifact.imageURLs
                let captionText = snapshotDeck.resolvedForExport().deck.caption.formattedPostText
                if !captionText.isEmpty {
                    items.append(captionText)
                }
                DuoAnchoredSharePresenter.present(
                    items: items,
                    from: shareAnchor,
                    hingeRectInWindow: duoViewport.hingeRectInViewport,
                    cleanupURLs: artifact.imageURLs
                )
                showFeedback("已渲染 \(artifact.imageURLs.count) 张 3× 高清 PNG，可批量保存相册或分享", isError: false)
            } catch {
                isExporting = false
                exportProgressText = ""
                showFeedback("批量渲染失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
    #endif

    private func showFeedback(_ message: String, isError: Bool) {
        withAnimation(.easeInOut(duration: 0.2)) {
            feedbackMessage = message
            feedbackIsError = isError
        }
    }
}

// MARK: - 实时滑页预览舞台与缩略胶片轨

private struct SocialCarouselPreviewStageView: View {
    let displayDeck: SocialCarouselDeck
    let sanitizationReport: ExportSanitizationReport
    @Binding var currentIndex: Int
    let compactMode: Bool
    let onAddSlide: () -> Void
    let onDuplicateSlide: () -> Void
    let onDeleteSlide: () -> Void
    let onMoveSlide: (Int) -> Void

    @State private var stageWidth: CGFloat = 460
    @State private var dragOffsetX: CGFloat = 0

    private var safeIndex: Int {
        guard !displayDeck.slides.isEmpty else { return 0 }
        return min(max(0, currentIndex), displayDeck.slides.count - 1)
    }

    private var previewScale: CGFloat {
        let pointSize = displayDeck.aspectRatio.pointSize
        let navAndPaddingAllowance: CGFloat = compactMode ? 28 : 112
        let availableW = max(180, stageWidth - navAndPaddingAllowance)
        let maxDisplayWidth = min(availableW, compactMode ? 330 : 410)
        let maxDisplayHeight: CGFloat = compactMode ? 340 : 510
        let scaleW = maxDisplayWidth / max(1, pointSize.width)
        let scaleH = maxDisplayHeight / max(1, pointSize.height)
        return min(1.0, scaleW, scaleH)
    }

    var body: some View {
        VStack(spacing: 12) {
            stageStatusHeader
            swipeableCardViewport
            slideFilmstripBar
            sanitizationPill
        }
        .padding(.horizontal, compactMode ? 12 : 18)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if width > 120, abs(stageWidth - width) > 2 {
                stageWidth = width
            }
        }
        .kownEraseToAnyView()
    }

    private var stageStatusHeader: some View {
        HStack(spacing: 8) {
            Label(displayDeck.theme.displayName, systemImage: "sparkles")
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)

            Text(displayDeck.pageBadge(at: safeIndex))
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .foregroundStyle(.secondary)

            Spacer(minLength: 4)

            Text("3× \(displayDeck.aspectRatio.resolutionBadge)")
                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.platformControlBackground, in: Capsule())
        }
        .kownEraseToAnyView()
    }

    private var swipeableCardViewport: some View {
        let pointSize = displayDeck.aspectRatio.pointSize
        let scale = previewScale
        let fittedW = pointSize.width * scale
        let fittedH = pointSize.height * scale

        return HStack(spacing: 8) {
            if !compactMode {
                pageNavButton(symbol: "chevron.left", disabled: safeIndex <= 0) {
                    stepPage(-1)
                }
            }

            Group {
                if displayDeck.slides.indices.contains(safeIndex) {
                    SocialCarouselSlideCanvasView(
                        slide: displayDeck.slides[safeIndex],
                        pageIndex: safeIndex,
                        totalPages: displayDeck.slides.count,
                        aspectRatio: displayDeck.aspectRatio,
                        theme: displayDeck.theme,
                        author: displayDeck.author
                    )
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: fittedW, height: fittedH, alignment: .topLeading)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .kownEraseToAnyView()
                    .shadow(color: Color.black.opacity(0.18), radius: 18, x: 0, y: 10)
                    .offset(x: dragOffsetX * 0.25)
                    .simultaneousGesture(swipeGesture)
                    .kownEraseToAnyView()
                }
            }

            if !compactMode {
                pageNavButton(symbol: "chevron.right", disabled: safeIndex >= displayDeck.slides.count - 1) {
                    stepPage(1)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .kownEraseToAnyView()
    }

    private var swipeGesture: some Gesture {
        DragGesture(minimumDistance: 20)
            .onChanged { value in
                // 仅水平主导时跟手翻页，纵向拖动交还外层 ScrollView。
                guard ScrollFriendlyDragPolicy.isHorizontallyDominant(value.translation) else { return }
                dragOffsetX = value.translation.width
            }
            .onEnded { value in
                guard ScrollFriendlyDragPolicy.isHorizontallyDominant(value.translation) else {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) { dragOffsetX = 0 }
                    return
                }
                let threshold: CGFloat = 42
                if value.translation.width < -threshold {
                    stepPage(1)
                } else if value.translation.width > threshold {
                    stepPage(-1)
                }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.84)) {
                    dragOffsetX = 0
                }
            }
    }

    private func pageNavButton(symbol: String, disabled: Bool, action: @escaping () -> Void) -> some View {
        let hitSide = iPhoneDuoChromeMetrics.headerButtonSide
        return Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 30, height: 30)
                .background(Color.platformControlBackground, in: Circle())
                .frame(width: hitSide, height: hitSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .opacity(disabled ? 0.32 : 1.0)
        .kownEraseToAnyView()
    }

    private var slideFilmstripBar: some View {
        VStack(spacing: 8) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Array(displayDeck.slides.enumerated()), id: \.element.id) { idx, slide in
                        let selected = idx == safeIndex
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                currentIndex = idx
                            }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(String(format: "%02d", idx + 1))
                                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                    .foregroundStyle(selected ? Color.white : .secondary)
                                Text(slide.kind.shortBadge)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(selected ? Color.white : .primary)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                selected
                                    ? SocialCarouselThemePalette.palette(for: displayDeck.theme).accent
                                    : Color.platformControlBackground,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 2)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                let minTouch = iPhoneDuoChromeMetrics.findControlButtonSide
                HStack(spacing: 6) {
                    Button { onMoveSlide(-1) } label: {
                        Image(systemName: "arrow.left")
                            .frame(minWidth: minTouch - 12, minHeight: minTouch - 8)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(safeIndex <= 0)
                    .accessibilityLabel("向前移动当前页")

                    Button { onMoveSlide(1) } label: {
                        Image(systemName: "arrow.right")
                            .frame(minWidth: minTouch - 12, minHeight: minTouch - 8)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(safeIndex >= displayDeck.slides.count - 1)
                    .accessibilityLabel("向后移动当前页")

                    Button { onDuplicateSlide() } label: {
                        Label("复制页", systemImage: "plus.square.on.square")
                            .font(.caption2.weight(.semibold))
                            .frame(minHeight: minTouch - 8)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(displayDeck.slides.count >= SocialCarouselDeck.maximumAutoSlideCount)

                    Button { onAddSlide() } label: {
                        Label("加一页", systemImage: "plus")
                            .font(.caption2.weight(.semibold))
                            .frame(minHeight: minTouch - 8)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(displayDeck.slides.count >= SocialCarouselDeck.maximumAutoSlideCount)

                    Button(role: .destructive) { onDeleteSlide() } label: {
                        Image(systemName: "trash")
                            .frame(minWidth: minTouch - 12, minHeight: minTouch - 8)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .disabled(displayDeck.slides.count <= 1)
                    .accessibilityLabel("删除当前页")
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var sanitizationPill: some View {
        let icon: String
        let tint: Color
        if !sanitizationReport.sanitizationEnabled {
            icon = "exclamationmark.shield"
            tint = .orange
        } else if sanitizationReport.hasSensitiveContent {
            icon = "checkmark.shield.fill"
            tint = .green
        } else {
            icon = "lock.shield"
            tint = .secondary
        }
        return HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(sanitizationReport.summaryText)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .kownEraseToAnyView()
    }

    private func stepPage(_ delta: Int) {
        let target = min(max(0, safeIndex + delta), max(0, displayDeck.slides.count - 1))
        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
            currentIndex = target
        }
    }
}

// MARK: - 单页内联编辑面板

private struct SocialCarouselSlideEditorPanel: View {
    @Binding var slide: SocialCarouselSlide
    let pageIndex: Int
    let totalPages: Int

    private var charCount: Int { slide.bodyReadingCharCount }
    private var overBudget: Bool { !slide.isWithinReadingBudget() }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("正在编辑第 \(SocialCarouselSlide.formattedPageNumber(index: pageIndex, total: totalPages)) 页")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text("\(charCount) / \(SocialCarouselSlideKind.recommendedMaxBodyChars) 字")
                    .font(.system(.caption2, design: .monospaced).weight(.bold))
                    .foregroundStyle(overBudget ? Color.orange : Color.green)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        (overBudget ? Color.orange : Color.green).opacity(0.14),
                        in: Capsule()
                    )
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("页面类型")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Picker("页面类型", selection: $slide.kind) {
                    ForEach(SocialCarouselSlideKind.allCases) { kind in
                        Text(kind.displayName).tag(kind)
                    }
                }
                .labelsHidden()
            }

            inlineField("顶部眉标", placeholder: "例如：核心结论 / 干货 01", text: $slide.kicker)
            inlineField("卡片主标题", placeholder: "输入高点击标题", text: $slide.title)
            inlineField("副标题 / 引导语", placeholder: "补充上下文或痛点说明", text: $slide.subtitle)

            VStack(alignment: .leading, spacing: 4) {
                Text("正文内容（建议 ≤110 字）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextEditor(text: $slide.body)
                    .font(.callout)
                    .frame(minHeight: 74, maxHeight: 112)
                    .padding(6)
                    .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .kownEraseToAnyView()
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    }
                    .kownSocialTextEditorKeyboardAccessory()
            }

            inlineField("荧光笔重点金句", placeholder: "将渲染荧光笔下划线高亮", text: $slide.highlightQuote)

            if slide.kind == .actionChecklist || !slide.bulletPoints.isEmpty {
                bulletsEditorSection
            }

            if slide.kind == .aiPerspective || !slide.aiPoints.isEmpty {
                aiPointsEditorSection
            }

            if slide.kind == .interactiveOutro {
                inlineField("评论区互动引导语", placeholder: "例如：如果是你，你会怎么选？", text: $slide.ctaPrompt)
            }

            Toggle("右下角显示「左滑继续 →」引导角标", isOn: $slide.showsSwipeHint)
                .font(.caption.weight(.medium))
                .toggleStyle(.switch)
        }
        .kownEraseToAnyView()
    }

    private var bulletsEditorSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("干货清单项（\(slide.bulletPoints.count) 条）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    slide.bulletPoints.append("新增一条干货要点")
                } label: {
                    Label("新增要点", systemImage: "plus.circle")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)
                .disabled(slide.bulletPoints.count >= 5)
            }

            ForEach(slide.bulletPoints.indices, id: \.self) { idx in
                HStack(spacing: 6) {
                    TextField("要点 \(idx + 1)", text: $slide.bulletPoints[idx])
                        .textFieldStyle(.roundedBorder)
                    Button(role: .destructive) {
                        slide.bulletPoints.remove(at: idx)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var aiPointsEditorSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("多 AI 观点条目（\(slide.aiPoints.count) 条）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    slide.aiPoints.append(
                        SocialCarouselAIPoint(modelName: "AI", stanceBadge: "视角", summary: "补充核心观点")
                    )
                } label: {
                    Label("新增模型观点", systemImage: "plus.circle")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)
                .disabled(slide.aiPoints.count >= 4)
            }

            ForEach($slide.aiPoints) { $point in
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        TextField("模型名", text: $point.modelName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 96)
                        TextField("立场", text: $point.stanceBadge)
                            .textFieldStyle(.roundedBorder)
                        Toggle("高亮", isOn: $point.isHighlighted)
                            .font(.caption2)
                            .toggleStyle(.checkboxOrSwitch)
                    }
                    TextField("观点摘要", text: $point.summary)
                        .textFieldStyle(.roundedBorder)
                }
                .padding(8)
                .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .kownEraseToAnyView()
    }

    private func inlineField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
        }
        .kownEraseToAnyView()
    }
}

private extension ToggleStyle where Self == SwitchToggleStyle {
    static var checkboxOrSwitch: SwitchToggleStyle { .switch }
}

// MARK: - 6 款杂志主题、3 种画幅、SafeShare 脱敏与署名设置面板

private struct SocialCarouselThemeAndPrivacyPanel: View {
    @Binding var aspectRatio: SocialCarouselAspectRatio
    @Binding var theme: SocialCarouselTheme
    @Binding var sanitizePII: Bool
    @Binding var author: SocialCarouselAuthorSignature
    let sanitizationReport: ExportSanitizationReport

    private let themeColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8)
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            aspectRatioSection
            themeGridSection
            safeShareSection
            authorSignatureSection
        }
        .kownEraseToAnyView()
    }

    private var aspectRatioSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("社媒画幅比例", systemImage: "aspectratio")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            HStack(spacing: 8) {
                ForEach(SocialCarouselAspectRatio.allCases) { ratio in
                    let selected = aspectRatio == ratio
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            aspectRatio = ratio
                        }
                    } label: {
                        VStack(spacing: 3) {
                            Text(ratio.shortLabel)
                                .font(.caption.weight(.bold))
                            Text(ratio.resolutionBadge)
                                .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(selected ? Color.white.opacity(0.85) : .secondary)
                        }
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity)
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .background(
                            selected ? Color.accentColor : Color.platformControlBackground,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var themeGridSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("6 款杂志级视觉主题", systemImage: "paintpalette.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            LazyVGrid(columns: themeColumns, spacing: 8) {
                ForEach(SocialCarouselTheme.allCases) { candidate in
                    themeSwatchCard(candidate)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func themeSwatchCard(_ candidate: SocialCarouselTheme) -> some View {
        let palette = SocialCarouselThemePalette.palette(for: candidate)
        let selected = theme == candidate
        return Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                theme = candidate
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 5) {
                    Circle().fill(palette.canvasTop).frame(width: 12, height: 12)
                        .overlay { Circle().strokeBorder(Color.primary.opacity(0.2), lineWidth: 0.6) }
                    Circle().fill(palette.accent).frame(width: 12, height: 12)
                    Circle().fill(palette.highlighterStroke).frame(width: 12, height: 12)
                    Spacer(minLength: 2)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(palette.accent)
                    }
                }
                Text(candidate.displayName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                Text(candidate.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? palette.accent : Color.primary.opacity(0.08), lineWidth: selected ? 1.8 : 1)
            }
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var safeShareSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("SafeShare 隐私脱敏", systemImage: "hand.raised.shield.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            Toggle(isOn: $sanitizePII) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动脱敏轮播图与文案中的敏感信息")
                        .font(.caption.weight(.semibold))
                    Text(sanitizationReport.summaryText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            .toggleStyle(.switch)
            .padding(10)
            .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .kownEraseToAnyView()
    }

    private var authorSignatureSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("创作者署名栏", systemImage: "signature")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            TextField("创作者昵称（如 @Kown AI 实验室）", text: $author.handle)
                .textFieldStyle(.roundedBorder)
            TextField("副签名（如 多模型交叉验证 · 高密度图文）", text: $author.tagline)
                .textFieldStyle(.roundedBorder)
            Toggle("显示 via Kown 轻印记", isOn: $author.showBrandBadge)
                .font(.caption.weight(.medium))
                .toggleStyle(.switch)
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 配套种草文案与 10 个 #话题标签工作区

private struct SocialCarouselCaptionEditorPanel: View {
    @Binding var caption: SocialCarouselCaption
    @Binding var newHashtagInput: String
    let providerName: String?
    let isStreaming: Bool
    let streamingPreview: String
    let onStartStreamRewrite: () -> Void
    let onCancelStreamRewrite: () -> Void
    let onCopyCaption: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            aiRewriteHeaderBar

            if isStreaming && !streamingPreview.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("大模型流式生成中…")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text(streamingPreview)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(4)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("爆款标题（小红书建议 ≤20 字）")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("\(caption.headline.count) 字")
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(caption.headline.count > 22 ? Color.orange : .secondary)
                }
                TextField("输入带 Emoji 的爆款标题", text: $caption.headline)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Emoji 种草正文")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                TextEditor(text: $caption.body)
                    .font(.callout)
                    .frame(minHeight: 110, maxHeight: 160)
                    .padding(6)
                    .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .kownEraseToAnyView()
                    .overlay {
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    }
                    .kownSocialTextEditorKeyboardAccessory()
            }

            hashtagsSection

            Button {
                onCopyCaption()
            } label: {
                Label("复制完整发帖文案（标题 + 正文 + 标签）", systemImage: "doc.on.doc.fill")
                    .font(.caption.weight(.bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .kownEraseToAnyView()
    }

    private var aiRewriteHeaderBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(caption.isLLMEnhanced ? "AI 爆款文案已生成" : "本地即时种草文案")
                    .font(.caption.weight(.bold))
                Text(providerName.map { "可用模型：\($0)" } ?? "启用任意模型即可解锁 AI 流式润色")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)

            if isStreaming {
                Button("停止") {
                    onCancelStreamRewrite()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            } else {
                Button {
                    onStartStreamRewrite()
                } label: {
                    Label("AI 流式改写", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(providerName == nil)
            }
        }
        .padding(10)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .kownEraseToAnyView()
    }

    private var hashtagsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("#话题标签（\(caption.normalizedHashtags.count)/\(SocialCarouselCaption.targetHashtagCount)）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
            }

            WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(caption.normalizedHashtags, id: \.self) { tag in
                    HStack(spacing: 4) {
                        Text(tag)
                            .font(.caption2.weight(.semibold))
                        Button {
                            caption.hashtags.removeAll {
                                SocialCarouselCaption.normalizeHashtags([$0]).first == tag
                            }
                        } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.accentColor.opacity(0.12), in: Capsule())
                    .foregroundStyle(Color.accentColor)
                }
            }

            HStack(spacing: 6) {
                TextField("添加 #话题标签", text: $newHashtagInput)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { appendNewHashtag() }
                Button("添加") {
                    appendNewHashtag()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(newHashtagInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .kownEraseToAnyView()
    }

    private func appendNewHashtag() {
        let trimmed = newHashtagInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        caption.hashtags = SocialCarouselCaption.normalizeHashtags(caption.hashtags + [trimmed])
        newHashtagInput = ""
    }
}

// MARK: - 3× 批量高清 PNG 渲染与跨平台导出器 (SocialCarouselExporter)

/// 使用 `@MainActor ImageRenderer`（默认 `scale = 3.0`）将整套小红书 / Instagram 轮播卡片
/// 渲染为精确像素尺寸的高清 PNG，并支持批量导出到文件夹、写入系统剪贴板、系统多图分享与一键复制种草文案。
enum SocialCarouselExporter {
    static let defaultExportScale: CGFloat = SocialCarouselAspectRatio.standardExportScale

    /// 单张卡片渲染产出。
    struct RenderedSlidePNG: Sendable {
        let pageIndex: Int
        let fileName: String
        let pngData: Data
        let pixelWidth: Int
        let pixelHeight: Int
        let appliedScale: CGFloat
    }

    /// 整套轮播图批量渲染结果。
    struct BatchRenderResult: Sendable {
        let slides: [RenderedSlidePNG]
        let captionText: String
        let sanitizationReport: ExportSanitizationReport
    }

    /// 落盘导出产物清单（含多张编号 PNG 与配套种草文案 `.txt`）。
    struct BatchExportArtifact: Sendable {
        let directoryURL: URL
        let imageURLs: [URL]
        let captionFileURL: URL?
        let sanitizationReport: ExportSanitizationReport
    }

    enum ExportError: Error, LocalizedError {
        case emptyDeck
        case renderFailed(pageIndex: Int)

        var errorDescription: String? {
            switch self {
            case .emptyDeck:
                return "当前轮播图为空，无法导出"
            case .renderFailed(let pageIndex):
                return "第 \(pageIndex + 1) 页 3× PNG 渲染失败"
            }
        }
    }

    /// 渲染单张轮播卡片为 3× 高清 PNG（严格对齐平台目标像素，使用 `autoreleasepool` 及时释放单页位图内存）。
    @MainActor
    static func renderSlidePNG(
        slide: SocialCarouselSlide,
        pageIndex: Int,
        totalPages: Int,
        aspectRatio: SocialCarouselAspectRatio,
        theme: SocialCarouselTheme,
        author: SocialCarouselAuthorSignature,
        fileName: String,
        scale: CGFloat = defaultExportScale
    ) -> RenderedSlidePNG? {
        let targetScale = SocialTypographyGuard.safeBatchRenderScale(
            requestedScale: scale,
            canvasPointSize: aspectRatio.pointSize,
            slideCount: totalPages
        )
        return autoreleasepool {
            let canvas = SocialCarouselSlideCanvasView(
                slide: slide,
                pageIndex: pageIndex,
                totalPages: totalPages,
                aspectRatio: aspectRatio,
                theme: theme,
                author: author
            )
            let renderer = ImageRenderer(content: canvas)
            renderer.proposedSize = ProposedViewSize(aspectRatio.pointSize)
            renderer.scale = targetScale

            guard let cgImage = renderer.cgImage,
                  let pngData = encodePNG(cgImage) else {
                return nil
            }

            return RenderedSlidePNG(
                pageIndex: pageIndex,
                fileName: fileName,
                pngData: pngData,
                pixelWidth: cgImage.width,
                pixelHeight: cgImage.height,
                appliedScale: targetScale
            )
        }
    }

    /// 批量渲染整套轮播图（自动执行 SafeShare 隐私脱敏，并在每页之间 `Task.yield()` 与取消检查，保持主线程流畅与内存平稳）。
    @MainActor
    static func renderDeck(
        deck: SocialCarouselDeck,
        sanitizationOptions: ExportSanitizationOptions = .safeDefault,
        scale: CGFloat = defaultExportScale,
        onProgress: (@MainActor (Int, Int) -> Void)? = nil
    ) async throws -> BatchRenderResult {
        guard !deck.slides.isEmpty else {
            throw ExportError.emptyDeck
        }
        let resolved = deck.resolvedForExport(sanitizationOptions: sanitizationOptions)
        let cleanDeck = resolved.deck
        let total = cleanDeck.slides.count
        var outputs: [RenderedSlidePNG] = []
        outputs.reserveCapacity(total)

        for (index, slide) in cleanDeck.slides.enumerated() {
            try Task.checkCancellation()
            if index > 0 {
                await Task.yield()
            }
            onProgress?(index + 1, total)
            let fileName = cleanDeck.suggestedSlideFileName(at: index)
            guard let rendered = renderSlidePNG(
                slide: slide,
                pageIndex: index,
                totalPages: total,
                aspectRatio: cleanDeck.aspectRatio,
                theme: cleanDeck.theme,
                author: cleanDeck.author,
                fileName: fileName,
                scale: scale
            ) else {
                throw ExportError.renderFailed(pageIndex: index)
            }
            outputs.append(rendered)
        }

        return BatchRenderResult(
            slides: outputs,
            captionText: cleanDeck.caption.formattedPostText,
            sanitizationReport: resolved.report
        )
    }

    /// 将整套轮播图逐页流式渲染并直接落盘（单页 `autoreleasepool` 渲染后立即写盘释放，峰值内存从 N 页降至 1 页）。
    @MainActor
    static func exportDeckToDirectory(
        deck: SocialCarouselDeck,
        parentDirectoryURL: URL,
        createSubfolder: Bool = true,
        includeCaptionFile: Bool = true,
        sanitizationOptions: ExportSanitizationOptions = .safeDefault,
        scale: CGFloat = defaultExportScale,
        onProgress: (@MainActor (Int, Int) -> Void)? = nil
    ) async throws -> BatchExportArtifact {
        guard !deck.slides.isEmpty else {
            throw ExportError.emptyDeck
        }
        let resolved = deck.resolvedForExport(sanitizationOptions: sanitizationOptions)
        let cleanDeck = resolved.deck
        let total = cleanDeck.slides.count

        let destinationDir: URL
        if createSubfolder {
            destinationDir = parentDirectoryURL.appendingPathComponent(
                cleanDeck.suggestedFolderName,
                isDirectory: true
            )
        } else {
            destinationDir = parentDirectoryURL
        }

        try FileManager.default.createDirectory(
            at: destinationDir,
            withIntermediateDirectories: true
        )

        var imageURLs: [URL] = []
        imageURLs.reserveCapacity(total)
        for (index, slide) in cleanDeck.slides.enumerated() {
            try Task.checkCancellation()
            if index > 0 {
                await Task.yield()
            }
            onProgress?(index + 1, total)
            let fileName = cleanDeck.suggestedSlideFileName(at: index)
            guard let rendered = renderSlidePNG(
                slide: slide,
                pageIndex: index,
                totalPages: total,
                aspectRatio: cleanDeck.aspectRatio,
                theme: cleanDeck.theme,
                author: cleanDeck.author,
                fileName: fileName,
                scale: scale
            ) else {
                throw ExportError.renderFailed(pageIndex: index)
            }
            let fileURL = destinationDir.appendingPathComponent(rendered.fileName)
            try rendered.pngData.write(to: fileURL, options: .atomic)
            imageURLs.append(fileURL)
        }

        let captionText = cleanDeck.caption.formattedPostText
        var captionURL: URL?
        if includeCaptionFile && !captionText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let target = destinationDir.appendingPathComponent("种草文案.txt")
            try captionText.write(to: target, atomically: true, encoding: .utf8)
            captionURL = target
        }

        return BatchExportArtifact(
            directoryURL: destinationDir,
            imageURLs: imageURLs,
            captionFileURL: captionURL,
            sanitizationReport: resolved.report
        )
    }

    /// 写入临时导出目录，供 iOS `UIActivityViewController` 批量系统分享或一键存图使用。
    @MainActor
    static func prepareTemporaryShareArtifacts(
        deck: SocialCarouselDeck,
        sanitizationOptions: ExportSanitizationOptions = .safeDefault,
        scale: CGFloat = defaultExportScale,
        onProgress: (@MainActor (Int, Int) -> Void)? = nil
    ) async throws -> BatchExportArtifact {
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("KownCarousel-\(UUID().uuidString.prefix(8))", isDirectory: true)
        return try await exportDeckToDirectory(
            deck: deck,
            parentDirectoryURL: tempRoot,
            createSubfolder: false,
            includeCaptionFile: true,
            sanitizationOptions: sanitizationOptions,
            scale: scale,
            onProgress: onProgress
        )
    }

    /// 渲染指定页为 3× 高清 PNG 并直接复制到系统剪贴板。
    @discardableResult
    @MainActor
    static func copySlideToClipboard(
        deck: SocialCarouselDeck,
        pageIndex: Int,
        sanitizationOptions: ExportSanitizationOptions = .safeDefault,
        scale: CGFloat = defaultExportScale
    ) -> Bool {
        let resolved = deck.resolvedForExport(sanitizationOptions: sanitizationOptions).deck
        guard resolved.slides.indices.contains(pageIndex) else { return false }
        guard let output = renderSlidePNG(
            slide: resolved.slides[pageIndex],
            pageIndex: pageIndex,
            totalPages: resolved.slides.count,
            aspectRatio: resolved.aspectRatio,
            theme: resolved.theme,
            author: resolved.author,
            fileName: resolved.suggestedSlideFileName(at: pageIndex),
            scale: scale
        ) else {
            return false
        }

        #if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(output.pngData, forType: .png)
        if let nsImage = NSImage(data: output.pngData), let tiff = nsImage.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        if pb.writeObjects([item]) {
            return true
        }
        if let nsImage = NSImage(data: output.pngData) {
            return pb.writeObjects([nsImage])
        }
        return false
        #else
        guard let uiImage = UIImage(data: output.pngData) else { return false }
        UIPasteboard.general.image = uiImage
        return true
        #endif
    }

    /// 经过 SafeShare 隐私校验后，一键复制完整种草文案（爆款标题 + Emoji 正文 + `#话题标签`）到剪贴板。
    @discardableResult
    @MainActor
    static func copyCaptionToClipboard(
        deck: SocialCarouselDeck,
        sanitizationOptions: ExportSanitizationOptions = .safeDefault
    ) -> (copiedText: String, report: ExportSanitizationReport) {
        let resolved = deck.resolvedForExport(sanitizationOptions: sanitizationOptions)
        let text = resolved.deck.caption.formattedPostText
        if !text.isEmpty {
            Platform.copyText(text)
        }
        return (text, resolved.report)
    }

    private static func encodePNG(_ cgImage: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }
}
