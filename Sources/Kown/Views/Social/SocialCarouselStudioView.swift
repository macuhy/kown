import SwiftUI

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
                    Text(trimmed)
                        .font(.system(size: compact ? 12.5 : 14, weight: .bold, design: palette.titleDesign))
                        .foregroundStyle(palette.inkPrimary)
                        .lineSpacing(3)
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

    var body: some View {
        ZStack {
            SocialCarouselThemeBackdropView(palette: palette, size: canvasSize)

            VStack(alignment: .leading, spacing: isCompactSquare ? 11 : 14) {
                topEditorialBar
                slideKindContent
                Spacer(minLength: 4)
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
        VStack(alignment: .leading, spacing: isCompactSquare ? 12 : 16) {
            Spacer(minLength: isCompactSquare ? 4 : 16)

            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(palette.accent)
                .frame(width: 42, height: 4)

            Text(slide.title.isEmpty ? "值得收藏的高密度实测" : slide.title)
                .font(.system(size: isCompactSquare ? 26 : 31, weight: .heavy, design: palette.titleDesign))
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(4)
                .lineLimit(3)
                .minimumScaleFactor(0.72)

            if !slide.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(slide.subtitle)
                    .font(.system(size: isCompactSquare ? 13 : 14.5, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(4)
                    .lineLimit(3)
            }

            if !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                SocialCarouselHighlightQuoteView(
                    text: slide.highlightQuote,
                    palette: palette,
                    compact: isCompactSquare
                )
            }

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(slide.body)
                    .font(.system(size: 13, weight: .regular, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(3.5)
                    .lineLimit(3)
            }

            Spacer(minLength: 4)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .kownEraseToAnyView()
    }

    // 2) 核心结论速览页
    private var verdictOverviewBody: some View {
        VStack(alignment: .leading, spacing: isCompactSquare ? 10 : 14) {
            VStack(alignment: .leading, spacing: 6) {
                Text("核心结论")
                    .font(.system(size: 10, weight: .heavy, design: .monospaced))
                    .foregroundStyle(palette.accentTextOnFill)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(palette.accent, in: Capsule())

                Text(slide.title.isEmpty ? "先看核心判断" : slide.title)
                    .font(.system(size: isCompactSquare ? 20 : 23, weight: .heavy, design: palette.titleDesign))
                    .foregroundStyle(palette.inkPrimary)
                    .lineLimit(2)
                    .minimumScaleFactor(0.78)

                if !slide.subtitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(slide.subtitle)
                        .font(.system(size: 12.5, weight: .semibold, design: palette.bodyDesign))
                        .foregroundStyle(palette.accent)
                        .lineLimit(2)
                }
            }
            .padding(isCompactSquare ? 12 : 15)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(palette.surfaceFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(palette.surfaceBorder, lineWidth: 1)
            }
            .kownEraseToAnyView()

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(slide.body)
                    .font(.system(size: isCompactSquare ? 13.5 : 15, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkPrimary)
                    .lineSpacing(5)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(isCompactSquare ? 5 : 7)
            }

            if !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
        VStack(alignment: .leading, spacing: isCompactSquare ? 9 : 12) {
            slideSectionHeader

            VStack(spacing: isCompactSquare ? 8 : 10) {
                ForEach(slide.aiPoints.prefix(isCompactSquare ? 2 : 3)) { point in
                    aiPerspectiveRow(point)
                }
            }

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(slide.body)
                    .font(.system(size: 13, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkSecondary)
                    .lineSpacing(3.5)
                    .lineLimit(3)
            }

            if !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
        let cardFill = point.isHighlighted ? palette.highlightCardFill : palette.surfaceFill
        let cardBorder = point.isHighlighted ? palette.highlightCardBorder : palette.surfaceBorder
        return VStack(alignment: .leading, spacing: 6) {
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

            Text(point.summary)
                .font(.system(size: isCompactSquare ? 12.5 : 13.5, weight: .medium, design: palette.bodyDesign))
                .foregroundStyle(palette.inkSecondary)
                .lineSpacing(3.5)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)
        }
        .padding(isCompactSquare ? 10 : 12)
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
        VStack(alignment: .leading, spacing: isCompactSquare ? 9 : 12) {
            slideSectionHeader

            if !slide.bulletPoints.isEmpty {
                VStack(spacing: isCompactSquare ? 7 : 9) {
                    ForEach(Array(slide.bulletPoints.prefix(isCompactSquare ? 3 : 4).enumerated()), id: \.offset) { idx, item in
                        checklistRow(index: idx, text: item)
                    }
                }
            }

            if !slide.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(slide.body)
                    .font(.system(size: isCompactSquare ? 13 : 14.5, weight: .medium, design: palette.bodyDesign))
                    .foregroundStyle(palette.inkPrimary)
                    .lineSpacing(4.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(isCompactSquare ? 4 : 6)
                    .padding(12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(palette.surfaceFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .kownEraseToAnyView()
            }

            if !slide.highlightQuote.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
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
        HStack(alignment: .top, spacing: 10) {
            Text(String(format: "%02d", index + 1))
                .font(.system(size: 11, weight: .heavy, design: .monospaced))
                .foregroundStyle(palette.accentTextOnFill)
                .frame(width: 24, height: 24)
                .background(palette.accent, in: RoundedRectangle(cornerRadius: 7, style: .continuous))

            Text(text)
                .font(.system(size: isCompactSquare ? 12.5 : 13.5, weight: .semibold, design: palette.bodyDesign))
                .foregroundStyle(palette.inkPrimary)
                .lineSpacing(3)
                .fixedSize(horizontal: false, vertical: true)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, isCompactSquare ? 8 : 10)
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
