import SwiftUI
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 5 款高审美社交金句画报画布组件（严格遵循 iOS 1MB 栈安全：连续修饰符 ≤ 5 层 + kownEraseToAnyView 截断）

/// 金句画报统一画布入口：自动适配 1:1 / 3:4 / 9:16 比例与 5 款设计风格。
struct SocialQuotePosterCanvasView: View {
    let payload: SocialQuotePosterPayload
    /// 可选动画相位（0...2π），静态画报导出时固定为 0，动态预览时平滑递增。
    var animationPhase: Double = 0
    /// 可选实时动态波形样本（优先级高于 payload.waveformSamples）。
    var liveWaveformSamples: [Float]? = nil

    private var canvasSize: CGSize {
        payload.aspectRatio.canvasPointSize
    }

    private var activeWaveform: [Float] {
        if let live = liveWaveformSamples, !live.isEmpty {
            return live
        }
        return payload.waveformSamples
    }

    var body: some View {
        styleCard
            .frame(width: canvasSize.width, height: canvasSize.height)
            .clipped()
            .kownEraseToAnyView()
    }

    private var styleCard: AnyView {
        switch payload.style {
        case .vinylRecord:
            return VinylRecordQuoteCard(
                payload: payload,
                waveform: activeWaveform,
                rotationDegrees: animationPhase * 18.0
            ).kownEraseToAnyView()
        case .frostedLyrics:
            return FrostedLyricsQuoteCard(
                payload: payload,
                waveform: activeWaveform,
                phase: animationPhase
            ).kownEraseToAnyView()
        case .newYorkerExcerpt:
            return NewYorkerExcerptQuoteCard(
                payload: payload,
                waveform: activeWaveform
            ).kownEraseToAnyView()
        case .geekTerminal:
            return GeekTerminalQuoteCard(
                payload: payload,
                waveform: activeWaveform,
                phase: animationPhase
            ).kownEraseToAnyView()
        case .dualAIDialogue:
            return DualAIDialogueQuoteCard(
                payload: payload,
                waveform: activeWaveform
            ).kownEraseToAnyView()
        }
    }
}

// MARK: - 样式 1：黑胶唱片（Vinyl Record）

private struct VinylRecordQuoteCard: View {
    let payload: SocialQuotePosterPayload
    let waveform: [Float]
    let rotationDegrees: Double

    private var isSquare: Bool { payload.aspectRatio == .square1x1 }
    private var isTall: Bool { payload.aspectRatio == .vertical9x16 }

    var body: some View {
        ZStack {
            backgroundLayer
            VStack(alignment: .leading, spacing: isSquare ? 10 : (isTall ? 20 : 14)) {
                topMetaBar
                vinylCenterpiece
                quoteSection
                Spacer(minLength: 4)
                bottomTrackFooter
            }
            .padding(isSquare ? 22 : 26)
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var backgroundLayer: AnyView {
        ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.07, green: 0.06, blue: 0.08),
                    Color(red: 0.13, green: 0.09, blue: 0.10),
                    Color(red: 0.05, green: 0.05, blue: 0.07)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            RadialGradient(
                colors: [
                    Color(red: 0.88, green: 0.48, blue: 0.22).opacity(0.28),
                    Color.clear
                ],
                center: UnitPoint(x: 0.5, y: 0.28),
                startRadius: 10,
                endRadius: 210
            )
        }
        .kownEraseToAnyView()
    }

    private var topMetaBar: AnyView {
        HStack(spacing: 8) {
            Text("SIDE A · 33⅓ RPM")
                .font(.system(size: 9.5, weight: .bold, design: .monospaced))
                .foregroundStyle(Color(red: 0.94, green: 0.78, blue: 0.56))
            Spacer()
            if payload.showTimestamp, let stamp = payload.quote.formattedTimestamp {
                Text(stamp)
                    .font(.system(size: 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(0.10), in: Capsule())
                    .kownEraseToAnyView()
            } else if let tag = payload.quote.tags.first {
                Text(tag.displayName)
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.96, green: 0.80, blue: 0.58))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color(red: 0.96, green: 0.80, blue: 0.58).opacity(0.14), in: Capsule())
                    .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }

    private var vinylCenterpiece: AnyView {
        let discSize: CGFloat = isSquare ? 106 : (isTall ? 182 : 144)
        return HStack {
            Spacer()
            ZStack {
                Circle()
                    .fill(
                        RadialGradient(
                            colors: [
                                Color(red: 0.16, green: 0.16, blue: 0.18),
                                Color(red: 0.05, green: 0.05, blue: 0.06),
                                Color(red: 0.12, green: 0.12, blue: 0.14),
                                Color(red: 0.03, green: 0.03, blue: 0.04)
                            ],
                            center: .center,
                            startRadius: discSize * 0.14,
                            endRadius: discSize * 0.5
                        )
                    )
                    .frame(width: discSize, height: discSize)
                    .kownEraseToAnyView()

                vinylGrooves(discSize: discSize)
                vinylCenterLabel(discSize: discSize)
            }
            .rotationEffect(.degrees(rotationDegrees))
            .shadow(color: Color.black.opacity(0.55), radius: 16, x: 0, y: 10)
            .kownEraseToAnyView()
            Spacer()
        }
        .kownEraseToAnyView()
    }

    private func vinylGrooves(discSize: CGFloat) -> AnyView {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 0.8)
                .frame(width: discSize * 0.88, height: discSize * 0.88)
            Circle()
                .stroke(Color.white.opacity(0.06), lineWidth: 0.7)
                .frame(width: discSize * 0.74, height: discSize * 0.74)
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: 0.7)
                .frame(width: discSize * 0.60, height: discSize * 0.60)
            Circle()
                .stroke(
                    AngularGradient(
                        colors: [Color.clear, Color.white.opacity(0.22), Color.clear, Color.white.opacity(0.14), Color.clear],
                        center: .center
                    ),
                    lineWidth: discSize * 0.14
                )
                .frame(width: discSize * 0.72, height: discSize * 0.72)
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private func vinylCenterLabel(discSize: CGFloat) -> AnyView {
        ZStack {
            Circle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color(red: 0.85, green: 0.34, blue: 0.22),
                            Color(red: 0.58, green: 0.18, blue: 0.14)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
                .frame(width: discSize * 0.36, height: discSize * 0.36)
            Circle()
                .stroke(Color(red: 0.98, green: 0.86, blue: 0.62).opacity(0.55), lineWidth: 1)
                .frame(width: discSize * 0.30, height: discSize * 0.30)
            Circle()
                .fill(Color(red: 0.08, green: 0.08, blue: 0.10))
                .frame(width: discSize * 0.08, height: discSize * 0.08)
        }
        .kownEraseToAnyView()
    }

    private var quoteSection: AnyView {
        let fontSize: CGFloat = isSquare ? 15.5 : (isTall ? 20 : 17.5)
        return VStack(alignment: .leading, spacing: 10) {
            Text("“")
                .font(.system(size: isSquare ? 26 : 34, weight: .bold, design: .serif))
                .foregroundStyle(Color(red: 0.92, green: 0.64, blue: 0.36))
                .frame(height: isSquare ? 16 : 22, alignment: .top)
                .kownEraseToAnyView()

            Text(payload.quote.text)
                .font(.system(size: fontSize, weight: .semibold, design: .serif))
                .foregroundStyle(Color(red: 0.97, green: 0.94, blue: 0.89))
                .lineSpacing(isSquare ? 4 : 6)
                .minimumScaleFactor(0.75)
                .lineLimit(isSquare ? 4 : (isTall ? 7 : 5))
                .kownEraseToAnyView()

            HStack(spacing: 6) {
                Capsule()
                    .fill(Color(red: 0.92, green: 0.56, blue: 0.30))
                    .frame(width: 18, height: 2.5)
                Text(payload.quote.speaker)
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(Color(red: 0.96, green: 0.82, blue: 0.64))
                if !payload.quote.contextTitle.isEmpty {
                    Text("· \(payload.quote.contextTitle)")
                        .font(.system(size: 10.5))
                        .foregroundStyle(Color.white.opacity(0.58))
                        .lineLimit(1)
                }
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var bottomTrackFooter: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            SocialWaveformStripView(
                samples: waveform,
                barColor: Color(red: 0.94, green: 0.66, blue: 0.38),
                height: isSquare ? 20 : 28
            )
            if payload.showWatermark {
                HStack {
                    Text(payload.watermarkText)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Spacer()
                    Text(payload.editionDateText)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
                .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 样式 2：毛玻璃歌词（Frosted Lyrics）

private struct FrostedLyricsQuoteCard: View {
    let payload: SocialQuotePosterPayload
    let waveform: [Float]
    let phase: Double

    private var isSquare: Bool { payload.aspectRatio == .square1x1 }
    private var isTall: Bool { payload.aspectRatio == .vertical9x16 }

    var body: some View {
        ZStack {
            meshBackdrop
            VStack(spacing: isSquare ? 10 : 16) {
                headerRow
                Spacer(minLength: 4)
                frostedLyricPanel
                Spacer(minLength: 4)
                playerFooter
            }
            .padding(isSquare ? 20 : 24)
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var meshBackdrop: AnyView {
        let shift = CGFloat(sin(phase * 0.6) * 14)
        return ZStack {
            LinearGradient(
                colors: [
                    Color(red: 0.14, green: 0.10, blue: 0.34),
                    Color(red: 0.32, green: 0.14, blue: 0.48),
                    Color(red: 0.08, green: 0.24, blue: 0.42)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
            Circle()
                .fill(Color(red: 0.94, green: 0.38, blue: 0.62).opacity(0.44))
                .frame(width: 240, height: 240)
                .blur(radius: 54)
                .offset(x: -90 + shift, y: -120)
                .kownEraseToAnyView()
            Circle()
                .fill(Color(red: 0.20, green: 0.78, blue: 0.88).opacity(0.38))
                .frame(width: 260, height: 260)
                .blur(radius: 58)
                .offset(x: 100 - shift, y: 130)
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var headerRow: AnyView {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color(red: 0.96, green: 0.44, blue: 0.66), Color(red: 0.34, green: 0.68, blue: 0.98)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "waveform")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 32, height: 32)
            .kownEraseToAnyView()

            VStack(alignment: .leading, spacing: 2) {
                Text(payload.quote.contextTitle.isEmpty ? "精选音频金句" : payload.quote.contextTitle)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(payload.quote.speaker)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.75))
                    .lineLimit(1)
            }
            .kownEraseToAnyView()

            Spacer()

            if payload.showTimestamp, let stamp = payload.quote.formattedTimestamp {
                Text(stamp)
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(0.18), in: Capsule())
                    .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }

    private var frostedLyricPanel: AnyView {
        let fontSize: CGFloat = isSquare ? 17 : (isTall ? 22 : 19.5)
        return VStack(alignment: .leading, spacing: isSquare ? 10 : 14) {
            if let chapter = payload.quote.chapterTitle, !chapter.isEmpty {
                Text(chapter)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.45))
                    .lineLimit(1)
            }

            Text(payload.quote.text)
                .font(.system(size: fontSize, weight: .heavy, design: .rounded))
                .foregroundStyle(.white)
                .lineSpacing(isSquare ? 5 : 7)
                .minimumScaleFactor(0.72)
                .lineLimit(isSquare ? 5 : (isTall ? 8 : 6))
                .kownEraseToAnyView()

            HStack(spacing: 6) {
                ForEach(payload.quote.tags.prefix(2), id: \.self) { tag in
                    Text("#\(tag.displayName)")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.88))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.white.opacity(0.16), in: Capsule())
                        .kownEraseToAnyView()
                }
            }
            .kownEraseToAnyView()
        }
        .padding(isSquare ? 18 : 22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.14), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Color.white.opacity(0.42), Color.white.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .kownEraseToAnyView()
    }

    private var playerFooter: AnyView {
        VStack(spacing: 8) {
            SocialWaveformStripView(
                samples: waveform,
                barColor: Color.white.opacity(0.88),
                height: isSquare ? 22 : 30
            )
            if payload.showWatermark {
                HStack {
                    Text(payload.watermarkText)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.68))
                    Spacer()
                    Text("LYRICS CARD")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.55))
                }
                .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 样式 3：纽约客书摘（New Yorker Excerpt）

private struct NewYorkerExcerptQuoteCard: View {
    let payload: SocialQuotePosterPayload
    let waveform: [Float]

    private let paperBg = Color(red: 0.98, green: 0.96, blue: 0.92)
    private let inkColor = Color(red: 0.11, green: 0.11, blue: 0.12)
    private let accentCrimson = Color(red: 0.72, green: 0.16, blue: 0.14)
    private var isSquare: Bool { payload.aspectRatio == .square1x1 }
    private var isTall: Bool { payload.aspectRatio == .vertical9x16 }

    var body: some View {
        ZStack {
            paperBg
            doubleRuleFrame
            VStack(alignment: .leading, spacing: isSquare ? 10 : 16) {
                masthead
                Spacer(minLength: 4)
                editorialBody
                Spacer(minLength: 4)
                colophonFooter
            }
            .padding(isSquare ? 26 : 32)
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var doubleRuleFrame: AnyView {
        ZStack {
            Rectangle()
                .strokeBorder(inkColor.opacity(0.75), lineWidth: 1.4)
                .padding(12)
            Rectangle()
                .strokeBorder(inkColor.opacity(0.25), lineWidth: 0.7)
                .padding(16)
        }
        .kownEraseToAnyView()
    }

    private var masthead: AnyView {
        VStack(spacing: 6) {
            HStack {
                Text("THE KOWN REVIEW")
                    .font(.system(size: 10.5, weight: .bold, design: .serif))
                    .tracking(2.0)
                    .foregroundStyle(inkColor)
                Spacer()
                Text(payload.quote.tags.first?.displayName ?? "精选书摘")
                    .font(.system(size: 9.5, weight: .semibold, design: .serif))
                    .foregroundStyle(accentCrimson)
            }
            Rectangle()
                .fill(inkColor)
                .frame(height: 1.2)
            Rectangle()
                .fill(inkColor.opacity(0.35))
                .frame(height: 0.5)
        }
        .kownEraseToAnyView()
    }

    private var editorialBody: AnyView {
        let fontSize: CGFloat = isSquare ? 16.5 : (isTall ? 21.5 : 19)
        return VStack(alignment: .leading, spacing: isSquare ? 10 : 14) {
            Text("“")
                .font(.system(size: isSquare ? 36 : 48, weight: .regular, design: .serif))
                .foregroundStyle(accentCrimson)
                .frame(height: isSquare ? 22 : 30, alignment: .top)
                .kownEraseToAnyView()

            Text(payload.quote.text)
                .font(.system(size: fontSize, weight: .medium, design: .serif))
                .foregroundStyle(inkColor)
                .lineSpacing(isSquare ? 5.5 : 7.5)
                .minimumScaleFactor(0.74)
                .lineLimit(isSquare ? 5 : (isTall ? 9 : 7))
                .kownEraseToAnyView()

            HStack(spacing: 8) {
                Rectangle()
                    .fill(accentCrimson)
                    .frame(width: 24, height: 1.5)
                Text(payload.quote.speaker)
                    .font(.system(size: 12, weight: .bold, design: .serif))
                    .foregroundStyle(inkColor)
                if let role = payload.quote.speakerRole, !role.isEmpty {
                    Text("/ \(role)")
                        .font(.system(size: 10.5, weight: .regular, design: .serif))
                        .foregroundStyle(inkColor.opacity(0.62))
                }
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var colophonFooter: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            SocialWaveformStripView(
                samples: waveform,
                barColor: inkColor.opacity(0.28),
                height: isSquare ? 14 : 18
            )
            Rectangle()
                .fill(inkColor.opacity(0.25))
                .frame(height: 0.7)
            HStack {
                Text(payload.quote.contextTitle.isEmpty ? payload.watermarkText : "《\(payload.quote.contextTitle)》")
                    .font(.system(size: 9.5, weight: .regular, design: .serif))
                    .foregroundStyle(inkColor.opacity(0.65))
                    .lineLimit(1)
                Spacer()
                let stamp = (payload.showTimestamp ? payload.quote.formattedTimestamp : nil) ?? payload.editionDateText
                Text(stamp)
                    .font(.system(size: 9, weight: .medium, design: .serif))
                    .foregroundStyle(inkColor.opacity(0.55))
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 样式 4：极客终端（Geek Terminal）

private struct GeekTerminalQuoteCard: View {
    let payload: SocialQuotePosterPayload
    let waveform: [Float]
    let phase: Double

    private let bgColor = Color(red: 0.04, green: 0.06, blue: 0.09)
    private let panelColor = Color(red: 0.08, green: 0.11, blue: 0.16)
    private let neonGreen = Color(red: 0.24, green: 0.92, blue: 0.58)
    private let cyanAccent = Color(red: 0.34, green: 0.80, blue: 0.98)
    private var isSquare: Bool { payload.aspectRatio == .square1x1 }
    private var isTall: Bool { payload.aspectRatio == .vertical9x16 }

    var body: some View {
        ZStack {
            bgColor
            terminalWindow
                .padding(isSquare ? 14 : 18)
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var terminalWindow: AnyView {
        VStack(alignment: .leading, spacing: 0) {
            windowTitleBar
            Divider().overlay(Color.white.opacity(0.08))
            terminalContent
        }
        .background(panelColor, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(neonGreen.opacity(0.28), lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    private var windowTitleBar: AnyView {
        HStack(spacing: 6) {
            Circle().fill(Color(red: 1.0, green: 0.37, blue: 0.34)).frame(width: 9, height: 9)
            Circle().fill(Color(red: 1.0, green: 0.74, blue: 0.18)).frame(width: 9, height: 9)
            Circle().fill(Color(red: 0.15, green: 0.79, blue: 0.25)).frame(width: 9, height: 9)
            Spacer()
            Text("kown-quote --zsh")
                .font(.system(size: 10, weight: .semibold, design: .monospaced))
                .foregroundStyle(Color.white.opacity(0.55))
            Spacer()
            Text(String(format: "SCORE %.0f", payload.quote.score))
                .font(.system(size: 9, weight: .bold, design: .monospaced))
                .foregroundStyle(neonGreen)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .kownEraseToAnyView()
    }

    private var terminalContent: AnyView {
        let fontSize: CGFloat = isSquare ? 14.5 : (isTall ? 18 : 16)
        let cursorOpacity: Double = (Int(phase * 2) % 2 == 0) ? 0.95 : 0.35
        return VStack(alignment: .leading, spacing: isSquare ? 10 : 14) {
            Text("$ kown highlight --speaker \"\(payload.quote.speaker)\"")
                .font(.system(size: 10, weight: .medium, design: .monospaced))
                .foregroundStyle(cyanAccent)
                .lineLimit(1)

            HStack(alignment: .top, spacing: 8) {
                Rectangle()
                    .fill(neonGreen)
                    .frame(width: 3)
                Text(payload.quote.text)
                    .font(.system(size: fontSize, weight: .semibold, design: .monospaced))
                    .foregroundStyle(Color(red: 0.92, green: 0.98, blue: 0.95))
                    .lineSpacing(isSquare ? 4.5 : 6.5)
                    .minimumScaleFactor(0.72)
                    .lineLimit(isSquare ? 5 : (isTall ? 9 : 7))
            }
            .kownEraseToAnyView()

            HStack(spacing: 6) {
                Text("> status: VERIFIED_INSIGHT")
                    .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                    .foregroundStyle(neonGreen.opacity(0.85))
                Rectangle()
                    .fill(neonGreen.opacity(cursorOpacity))
                    .frame(width: 6, height: 11)
            }
            .kownEraseToAnyView()

            Spacer(minLength: 4)

            SocialWaveformStripView(
                samples: waveform,
                barColor: neonGreen.opacity(0.82),
                height: isSquare ? 18 : 26
            )

            if payload.showWatermark {
                HStack {
                    Text(payload.watermarkText)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Spacer()
                    Text(payload.quote.formattedTimestamp ?? "00:00")
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(cyanAccent.opacity(0.80))
                }
                .kownEraseToAnyView()
            }
        }
        .padding(isSquare ? 14 : 18)
        .kownEraseToAnyView()
    }
}

// MARK: - 样式 5：双 AI 对话（Dual AI Dialogue）

private struct DualAIDialogueQuoteCard: View {
    let payload: SocialQuotePosterPayload
    let waveform: [Float]

    private var isSquare: Bool { payload.aspectRatio == .square1x1 }
    private var isTall: Bool { payload.aspectRatio == .vertical9x16 }

    private var resolvedBubbles: (
        leftSpeaker: String,
        leftText: String,
        rightSpeaker: String,
        rightText: String,
        hook: String
    ) {
        if let pair = payload.contrastingPair {
            return (
                pair.leftQuote.speaker,
                pair.leftQuote.text,
                pair.rightQuote.speaker,
                pair.rightQuote.text,
                pair.summaryHook
            )
        }
        let promptSide = payload.quote.contextTitle.isEmpty
            ? "这一话题最容易被忽视的底层分歧是什么？"
            : payload.quote.contextTitle
        return (
            "核心追问",
            promptSide,
            payload.quote.speaker,
            payload.quote.text,
            "多视角深度交锋 · 高光留存"
        )
    }

    var body: some View {
        let bubbles = resolvedBubbles
        return ZStack {
            backdropLayer
            VStack(alignment: .leading, spacing: isSquare ? 9 : 14) {
                topShowdownBadge
                dialogueBubble(
                    speaker: bubbles.leftSpeaker,
                    text: bubbles.leftText,
                    accent: Color(red: 0.25, green: 0.62, blue: 0.98),
                    alignTrailing: false
                )
                vsDivider
                dialogueBubble(
                    speaker: bubbles.rightSpeaker,
                    text: bubbles.rightText,
                    accent: Color(red: 0.96, green: 0.48, blue: 0.28),
                    alignTrailing: true
                )
                Spacer(minLength: 2)
                bottomHookFooter(hook: bubbles.hook)
            }
            .padding(isSquare ? 18 : 22)
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var backdropLayer: AnyView {
        LinearGradient(
            colors: [
                Color(red: 0.08, green: 0.11, blue: 0.19),
                Color(red: 0.11, green: 0.14, blue: 0.24),
                Color(red: 0.07, green: 0.09, blue: 0.16)
            ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        .kownEraseToAnyView()
    }

    private var topShowdownBadge: AnyView {
        HStack {
            Text("DUAL AI DIALOGUE")
                .font(.system(size: 10, weight: .black, design: .rounded))
                .tracking(1.1)
                .foregroundStyle(Color(red: 0.98, green: 0.84, blue: 0.44))
            Spacer()
            Text(payload.quote.sourceKind.displayName)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.white.opacity(0.10), in: Capsule())
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private func dialogueBubble(
        speaker: String,
        text: String,
        accent: Color,
        alignTrailing: Bool
    ) -> AnyView {
        let fontSize: CGFloat = isSquare ? 12.5 : (isTall ? 15.5 : 14)
        return VStack(alignment: alignTrailing ? .trailing : .leading, spacing: 5) {
            HStack(spacing: 5) {
                Circle()
                    .fill(accent)
                    .frame(width: 7, height: 7)
                Text(speaker)
                    .font(.system(size: 10.5, weight: .bold))
                    .foregroundStyle(accent)
            }
            Text(text)
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.95))
                .lineSpacing(3.5)
                .minimumScaleFactor(0.75)
                .lineLimit(isSquare ? 3 : (isTall ? 5 : 4))
                .kownEraseToAnyView()
                .padding(.horizontal, 13)
                .padding(.vertical, isSquare ? 10 : 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 15, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(accent.opacity(0.45), lineWidth: 1)
                }
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var vsDivider: AnyView {
        HStack(spacing: 8) {
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
            Text("VS")
                .font(.system(size: 9.5, weight: .black, design: .rounded))
                .foregroundStyle(Color(red: 0.98, green: 0.84, blue: 0.44))
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(Color(red: 0.98, green: 0.84, blue: 0.44).opacity(0.14), in: Capsule())
                .kownEraseToAnyView()
            Rectangle().fill(Color.white.opacity(0.12)).frame(height: 1)
        }
        .kownEraseToAnyView()
    }

    private func bottomHookFooter(hook: String) -> AnyView {
        VStack(alignment: .leading, spacing: 7) {
            Text(hook)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.56))
                .lineLimit(1)
            SocialWaveformStripView(
                samples: waveform,
                barColor: Color(red: 0.45, green: 0.72, blue: 0.98).opacity(0.75),
                height: isSquare ? 16 : 22
            )
            if payload.showWatermark {
                HStack {
                    Text(payload.watermarkText)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                    Spacer()
                    Text(payload.editionDateText)
                        .font(.system(size: 9, weight: .medium, design: .monospaced))
                        .foregroundStyle(Color.white.opacity(0.45))
                }
                .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 通用声波柱装饰条（支持静态画报与动态声波预览）

struct SocialWaveformStripView: View {
    let samples: [Float]
    let barColor: Color
    var height: CGFloat = 24

    var body: some View {
        let bars = samples.isEmpty ? [Float](repeating: 0.35, count: 24) : samples
        return HStack(alignment: .center, spacing: 3) {
            ForEach(Array(bars.enumerated()), id: \.offset) { _, value in
                Capsule()
                    .fill(barColor)
                    .frame(maxWidth: .infinity)
                    .frame(height: max(3, CGFloat(max(0.10, min(1.0, value))) * height))
            }
        }
        .frame(height: height)
        .kownEraseToAnyView()
    }
}

// MARK: - 3× 高清 PNG 金句画报渲染器（跨平台 macOS + iOS）

enum SocialQuotePosterRenderer {
    static let defaultExportScale: CGFloat = 3.0

    /// 将指定画报载荷渲染为 3× 高清 PNG 数据（1080×1080 / 1080×1440 / 1080×1920）。
    @MainActor
    static func renderPNG(
        payload: SocialQuotePosterPayload,
        scale: CGFloat = defaultExportScale
    ) -> SocialQuotePosterRenderOutput? {
        let clampedScale = max(1.0, min(4.0, scale))
        let targetSize = payload.aspectRatio.canvasPointSize
        let renderer = ImageRenderer(
            content: SocialQuotePosterCanvasView(payload: payload)
        )
        renderer.proposedSize = ProposedViewSize(targetSize)
        renderer.scale = clampedScale

        guard let cgImage = renderer.cgImage,
              let pngData = encodePNG(cgImage) else {
            return nil
        }

        return SocialQuotePosterRenderOutput(
            pngData: pngData,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            pointSize: targetSize,
            appliedScale: clampedScale
        )
    }

    /// 渲染 3× PNG 并写入系统剪贴板。
    @discardableResult
    @MainActor
    static func copyToClipboard(
        payload: SocialQuotePosterPayload,
        scale: CGFloat = defaultExportScale
    ) -> Bool {
        guard let output = renderPNG(payload: payload, scale: scale) else { return false }
        #if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(output.pngData, forType: .png)
        if let image = NSImage(data: output.pngData), let tiff = image.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        if pb.writeObjects([item]) {
            return true
        }
        if let image = NSImage(data: output.pngData) {
            return pb.writeObjects([image])
        }
        return false
        #else
        guard let image = UIImage(data: output.pngData) else { return false }
        UIPasteboard.general.image = image
        return true
        #endif
    }

    /// 写入临时目录 PNG 文件，返回文件 URL（供 iOS 分享弹窗或 macOS 拖拽使用）。
    @MainActor
    static func writeTemporaryPNG(
        payload: SocialQuotePosterPayload,
        scale: CGFloat = defaultExportScale
    ) -> URL? {
        guard let output = renderPNG(payload: payload, scale: scale) else { return nil }
        let fileName = suggestedFileName(for: payload)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try output.pngData.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// 生成跨平台安全的导出文件名。
    static func suggestedFileName(for payload: SocialQuotePosterPayload) -> String {
        let base = (payload.quote.contextTitle.isEmpty ? payload.quote.speaker : payload.quote.contextTitle)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = base.isEmpty ? "Kown-金句画报" : String(base.prefix(20))
        return "\(prefix)-\(payload.style.displayName)-\(payload.aspectRatio.shortBadge.replacingOccurrences(of: ":", with: "x")).png"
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


// MARK: - 金句画报与动态声波预览导出工坊（适配 iPhone Duo 双屏 + macOS 宽屏 + 严格 AnyView 浅栈）

/// 工坊工作模式页签。
enum SocialQuoteStudioTab: String, CaseIterable, Identifiable, Hashable, Sendable {
    case quotePoster
    case audiogramVideo
    case showNotes

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .quotePoster:    return "金句画报"
        case .audiogramVideo: return "声波短视频"
        case .showNotes:      return "Show Notes"
        }
    }

    var symbol: String {
        switch self {
        case .quotePoster:    return "photo.artframe"
        case .audiogramVideo: return "waveform.badge.mic"
        case .showNotes:      return "list.bullet.rectangle.portrait"
        }
    }
}

/// iPhone Duo 形态自适应布局策略（纯逻辑结构体，便于单测验证外屏/内屏折痕避让/桌面宽屏）。
struct SocialQuoteStudioLayoutPolicy: Equatable, Sendable {
    let posture: DuoDisplayPosture
    let isSplitLayout: Bool
    let hingeGutter: CGFloat
    let inspectorWidth: CGFloat?
    let minimumControlHeight: CGFloat
    let stageHorizontalPadding: CGFloat

    static func resolve(for context: iPhoneDuoLayoutContext) -> SocialQuoteStudioLayoutPolicy {
        switch context.posture {
        case .outerCompact:
            return SocialQuoteStudioLayoutPolicy(
                posture: .outerCompact,
                isSplitLayout: false,
                hingeGutter: 0,
                inspectorWidth: nil,
                minimumControlHeight: iPhoneDuoChromeMetrics.minimumTouchTarget,
                stageHorizontalPadding: 14
            )
        case .innerUnfolded:
            return SocialQuoteStudioLayoutPolicy(
                posture: .innerUnfolded,
                isSplitLayout: true,
                hingeGutter: iPhoneDuoSpec.innerHingeSafeGutter,
                inspectorWidth: nil,
                minimumControlHeight: iPhoneDuoChromeMetrics.minimumTouchTarget,
                stageHorizontalPadding: 16
            )
        case .desktopWide:
            return SocialQuoteStudioLayoutPolicy(
                posture: .desktopWide,
                isSplitLayout: true,
                hingeGutter: 16,
                inspectorWidth: 388,
                minimumControlHeight: 32,
                stageHorizontalPadding: 20
            )
        }
    }

    /// 折痕轴向感知分屏：951×669 严格 50/50 避让 24pt 竖折痕，669×951 上下 24pt 横折痕分屏。
    static func resolveSplitMode(
        context: iPhoneDuoLayoutContext,
        viewport: DuoViewportMetrics,
        containerFrameInGlobal: CGRect
    ) -> SocialWorkshopSplitMode {
        SocialStudioSheetChromeSpec.resolveSplitMode(
            context: context,
            viewport: viewport,
            containerFrameInGlobal: containerFrameInGlobal,
            desktopInspectorWidth: 388
        )
    }
}

/// 金句画报与 1080p MP4 动态声波短视频工坊主视图。
struct SocialQuoteAndAudiogramView: View {
    private let initialExtraction: SocialQuoteExtractionResult
    private let sourceAudioURL: URL?
    private let sourceTimedLines: [PodcastTimedLine]
    /// 内嵌于工作台 / 社媒总控台时由父容器注入：「完成」与 `Esc` 返回上一级而非系统 dismiss 关掉整个工作台。
    private let onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoLayoutContext) private var duoLayout
    @Environment(\.duoViewportMetrics) private var duoViewport
    @Environment(\.socialWorkshopChromeHost) private var chromeHost

    @State private var activeTab: SocialQuoteStudioTab = .quotePoster
    @State private var highlights: [SocialQuoteHighlight]
    @State private var contrastingPairs: [SocialContrastingQuotePair]
    @State private var selectedHighlightID: UUID?
    @State private var selectedPairID: UUID?

    @State private var editableQuoteText: String
    @State private var editableSpeaker: String
    @State private var editableContextTitle: String
    @State private var selectedStyle: SocialQuotePosterStyle
    @State private var selectedAspectRatio: SocialQuoteAspectRatio
    @State private var showTimestamp = true
    @State private var showWatermark = true

    // 动态声波视频参数与导出任务状态
    @State private var resolution: SocialAudiogramResolution = .fullHD1080p
    @State private var videoDurationSeconds: Double = 8.0
    @State private var isAnimatingPreview = true
    @State private var previewWaveformEnvelope: [Float] = []
    @State private var isExportingMP4 = false
    @State private var exportProgress: SocialAudiogramProgress?
    @State private var exportTask: Task<Void, Never>?
    @State private var lastExportedMP4URL: URL?

    // Show Notes 状态
    @State private var showNotesPlatform: SocialShowNotesPlatform = .xiaoyuzhou

    // 预览舞台自适应与反馈
    @State private var previewStageWidth: CGFloat = 0
    @State private var bodyFrameInGlobal: CGRect = .zero
    // 外屏紧凑单列「看预览也能打字」：软键盘弹起或手动收起时预览缩为顶部迷你横条
    @State private var isSoftKeyboardVisible = false
    @State private var userCollapsedPreview = false
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var shareAnchor = DuoShareAnchorBox()

    // MARK: - 多种便捷初始化入口

    init(
        extraction: SocialQuoteExtractionResult,
        audioURL: URL? = nil,
        timedLines: [PodcastTimedLine] = [],
        initialTab: SocialQuoteStudioTab = .quotePoster,
        onClose: (() -> Void)? = nil
    ) {
        self.onClose = onClose
        self.initialExtraction = extraction
        self.sourceAudioURL = audioURL
        self.sourceTimedLines = timedLines

        let firstQuote = extraction.highlights.first ?? SocialQuoteHighlight(
            text: "真正决定长期胜负的，从来不是短期噪音，而是可复利的判断力。",
            speaker: "Kown AI",
            contextTitle: extraction.contextTitle.isEmpty ? "高光金句" : extraction.contextTitle,
            score: 88,
            tags: [.insight]
        )
        let list = extraction.highlights.isEmpty ? [firstQuote] : extraction.highlights
        let firstPair = extraction.contrastingPairs.first
        let defaultStyle: SocialQuotePosterStyle = (extraction.sourceKind == .debate && firstPair != nil)
            ? .dualAIDialogue
            : .vinylRecord
        let defaultRatio: SocialQuoteAspectRatio = (initialTab == .audiogramVideo)
            ? .vertical9x16
            : .portrait3x4

        _activeTab = State(initialValue: initialTab)
        _highlights = State(initialValue: list)
        _contrastingPairs = State(initialValue: extraction.contrastingPairs)
        _selectedHighlightID = State(initialValue: firstQuote.id)
        _selectedPairID = State(initialValue: firstPair?.id)
        _editableQuoteText = State(initialValue: firstQuote.text)
        _editableSpeaker = State(initialValue: firstQuote.speaker)
        _editableContextTitle = State(initialValue: firstQuote.contextTitle)
        _selectedStyle = State(initialValue: defaultStyle)
        _selectedAspectRatio = State(initialValue: defaultRatio)
        _previewWaveformEnvelope = State(
            initialValue: SocialAudiogramExporter.synthesizedSpeechEnvelope(
                buckets: 64,
                seedText: firstQuote.text
            )
        )
    }

    init(turn: Turn, mode: ConversationMode, conversationTitle: String = "", onClose: (() -> Void)? = nil) {
        let extraction = SocialQuoteExtractor.extract(from: turn, mode: mode, conversationTitle: conversationTitle)
        self.init(extraction: extraction, onClose: onClose)
    }

    init(conversation: Conversation, onClose: (() -> Void)? = nil) {
        let extraction = SocialQuoteExtractor.extract(from: conversation)
        self.init(extraction: extraction, onClose: onClose)
    }

    init(episode: PodcastEpisode, initialTab: SocialQuoteStudioTab = .audiogramVideo, onClose: (() -> Void)? = nil) {
        let extraction = SocialQuoteExtractor.extract(from: episode)
        let audioURL = PodcastStudioService.audioURL(for: episode)
        let existingURL = FileManager.default.fileExists(atPath: audioURL.path) ? audioURL : nil
        self.init(
            extraction: extraction,
            audioURL: existingURL,
            timedLines: episode.timedLines,
            initialTab: initialTab,
            onClose: onClose
        )
    }

    init(text: String, speaker: String = "Kown AI", contextTitle: String = "深度金句", onClose: (() -> Void)? = nil) {
        let extraction = SocialQuoteExtractor.extract(from: text, speaker: speaker, contextTitle: contextTitle)
        self.init(extraction: extraction, onClose: onClose)
    }

    // MARK: - 衍生计算属性

    private var layoutPolicy: SocialQuoteStudioLayoutPolicy {
        SocialQuoteStudioLayoutPolicy.resolve(for: duoLayout)
    }

    private var activeQuote: SocialQuoteHighlight {
        var base = highlights.first(where: { $0.id == selectedHighlightID }) ?? highlights[0]
        let trimmedText = editableQuoteText.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedSpeaker = editableSpeaker.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedContext = editableContextTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedText.isEmpty { base.text = trimmedText }
        if !trimmedSpeaker.isEmpty { base.speaker = trimmedSpeaker }
        base.contextTitle = trimmedContext
        return base
    }

    private var activePair: SocialContrastingQuotePair? {
        contrastingPairs.first(where: { $0.id == selectedPairID }) ?? contrastingPairs.first
    }

    private var currentPosterPayload: SocialQuotePosterPayload {
        SocialQuotePosterPayload(
            quote: activeQuote,
            contrastingPair: activePair,
            style: selectedStyle,
            aspectRatio: selectedAspectRatio,
            showTimestamp: showTimestamp,
            showWatermark: showWatermark
        )
    }

    private var currentShowNotesDocument: SocialShowNotesDocument {
        SocialShowNotesGenerator.generate(
            title: editableContextTitle.isEmpty ? initialExtraction.contextTitle : editableContextTitle,
            summary: initialExtraction.summary,
            chapters: initialExtraction.suggestedChapters,
            highlights: highlights,
            platform: showNotesPlatform
        )
    }

    private var currentAudiogramConfig: SocialAudiogramConfig {
        let clipStart = activeQuote.timestampStart ?? 0
        let subtitles = sourceTimedLines.isEmpty
            ? []
            : SocialAudiogramExporter.buildSubtitles(
                from: sourceTimedLines,
                clipStart: clipStart,
                duration: videoDurationSeconds
            )
        return SocialAudiogramConfig(
            quote: activeQuote,
            contrastingPair: activePair,
            subtitles: subtitles,
            style: selectedStyle,
            aspectRatio: selectedAspectRatio,
            resolution: resolution,
            fps: 30,
            durationSeconds: videoDurationSeconds,
            clipStartSeconds: clipStart,
            clipEndSeconds: clipStart + videoDurationSeconds,
            audioURL: sourceAudioURL,
            barCount: 32,
            showWatermark: showWatermark
        )
    }

    // MARK: - 主视图树（严格 ≤5 修饰符 + AnyView 浅栈边界）

    var body: some View {
        rootContainer
            .task(id: sourceAudioURL) {
                await refreshWaveformEnvelope()
            }
            .onDisappear {
                exportTask?.cancel()
            }
            .kownEraseToAnyView()
    }

    private var resolvedSplitMode: SocialWorkshopSplitMode {
        let frame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: bodyFrameInGlobal,
            fallbackContext: duoLayout
        )
        return SocialQuoteStudioLayoutPolicy.resolveSplitMode(
            context: duoLayout,
            viewport: duoViewport,
            containerFrameInGlobal: frame
        )
    }

    private var rootContainer: AnyView {
        let base = VStack(spacing: 0) {
            studioHeader
            Divider()
            mainContentBody
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    if frame.width > 100, frame.height > 100,
                       abs(bodyFrameInGlobal.width - frame.width) > 1
                        || abs(bodyFrameInGlobal.height - frame.height) > 1
                        || abs(bodyFrameInGlobal.minX - frame.minX) > 1
                        || abs(bodyFrameInGlobal.minY - frame.minY) > 1 {
                        bodyFrameInGlobal = frame
                    }
                }
                .kownEraseToAnyView()
            if isExportingMP4, let progress = exportProgress {
                Divider()
                mp4ExportProgressCard(progress)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.bar)
            }
            Divider()
            studioFooterBar
        }
        .kownSocialFullBleedWindowBackground()
        .kownTrackSoftKeyboard(isVisible: $isSoftKeyboardVisible)

        #if os(macOS)
        return base
            .frame(
                minWidth: SocialStudioSheetChromeSpec.macWorkshopMinSize.width,
                idealWidth: 1020,
                minHeight: SocialStudioSheetChromeSpec.macWorkshopMinSize.height,
                idealHeight: 780
            )
            .kownEraseToAnyView()
        #else
        return base
            .presentationDetents([.large])
            .presentationDragIndicator(.visible)
            .kownEraseToAnyView()
        #endif
    }

    // MARK: - 顶部标题栏

    private var studioHeader: AnyView {
        let btnHeight = iPhoneDuoChromeMetrics.headerButtonSide
        let embeddedHost = chromeHost.isEmbedded
        let showHeaderTabs = !resolvedSplitMode.isSingleColumn
        return HStack(spacing: 10) {
            headerIconBadge
            headerTitleStack
            Spacer(minLength: 6)
            if showHeaderTabs {
                studioTabPicker
                    .frame(maxWidth: 320)
                    .kownEraseToAnyView()
            }
            if !embeddedHost {
                Button {
                    exportTask?.cancel()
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
                .accessibilityLabel("完成并关闭金句画报与声波短视频工坊")
                .kownEraseToAnyView()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, embeddedHost ? 6 : 10)
        .background(.bar)
        .kownEraseToAnyView()
    }

    private var headerIconBadge: AnyView {
        let embeddedHost = chromeHost.isEmbedded
        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.90, green: 0.44, blue: 0.24), Color(red: 0.54, green: 0.22, blue: 0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: "waveform.and.magnifyingglass")
                .font(.system(size: embeddedHost ? 12 : 14, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: embeddedHost ? 28 : 34, height: embeddedHost ? 28 : 34)
        .kownEraseToAnyView()
    }

    private var headerTitleStack: AnyView {
        let embeddedHost = chromeHost.isEmbedded
        return VStack(alignment: .leading, spacing: 2) {
            Text("金句画报 & 声波短视频工坊")
                .font(.system(embeddedHost ? .subheadline : .headline, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.84)
            if !embeddedHost {
                Text("5 款画报模板 · 3× PNG · 1080p MP4 · 播客 Show Notes")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
        .kownEraseToAnyView()
    }

    private var studioTabPicker: AnyView {
        Picker("工坊模式", selection: $activeTab) {
            ForEach(SocialQuoteStudioTab.allCases) { tab in
                Label(tab.displayName, systemImage: tab.symbol).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .kownEraseToAnyView()
    }

    // MARK: - 主体区域（Duo 7.6" 折痕轴向双栏 / 桌面双栏 / 5.4" 外屏单列）

    private var mainContentBody: AnyView {
        if activeTab == .showNotes {
            return showNotesWorkbench.kownEraseToAnyView()
        }
        let mode = resolvedSplitMode
        if mode.isSingleColumn {
            return compactSingleColumnWorkbench.kownEraseToAnyView()
        }
        return multiPaneWorkbench(splitMode: mode)
    }

    private func multiPaneWorkbench(splitMode: SocialWorkshopSplitMode) -> AnyView {
        let isHorizontalCrease = splitMode.isHorizontalHingeSplit
        let stackLayout = isHorizontalCrease
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))

        let leftW: CGFloat? = {
            if case .verticalHingeSideBySide(let w, _, _) = splitMode { return w }
            return nil
        }()
        let upperH: CGFloat? = {
            if case .horizontalHingeTopBottom(let h, _, _) = splitMode { return h }
            return nil
        }()
        let rightW: CGFloat? = {
            switch splitMode {
            case .verticalHingeSideBySide(_, _, let w): return w
            case .desktopAsymmetric(_, let inspectorW): return inspectorW
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let lowerH: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let h) = splitMode { return h }
            return nil
        }()

        return stackLayout {
            previewStagePane
                .frame(width: leftW, height: upperH)
                .frame(
                    maxWidth: leftW == nil ? .infinity : nil,
                    maxHeight: upperH == nil ? .infinity : nil
                )
                .kownEraseToAnyView()

            switch splitMode {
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
                inspectorControlsContent
                    .padding(16)
                    .kownEraseToAnyView()
            }
            .kownSocialScrollKeyboardDismiss()
            .frame(width: rightW, height: lowerH)
            .frame(
                maxWidth: rightW == nil ? .infinity : nil,
                maxHeight: lowerH == nil ? .infinity : nil
            )
            .background(Color.platformWindowBackground)
            .kownEraseToAnyView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kownEraseToAnyView()
    }

    /// 外屏紧凑单列：预览条 / 大预览均为可选分支，键盘弹起切换时调参区身份稳定、不丢输入焦点；
    /// 补齐 `.onGeometryChange` 实时测量舞台宽度 + `.reclaimsStatusColumn()` 回收右侧 84pt 状态列。
    private var compactSingleColumnWorkbench: AnyView {
        let collapsed = SocialWorkshopPreviewStripSpec.isCollapsed(
            usesCompactLayout: true,
            keyboardVisible: isSoftKeyboardVisible,
            userCollapsed: userCollapsedPreview
        )
        return VStack(spacing: 0) {
            if collapsed {
                quoteMiniPreviewStrip
                    .transition(.move(edge: .top).combined(with: .opacity))
                Divider()
            }
            ScrollView {
                VStack(spacing: 14) {
                    studioTabPicker
                        .padding(.horizontal, 14)
                        .padding(.top, 10)
                        .kownEraseToAnyView()
                    if !collapsed {
                        SocialWorkshopCollapsePreviewButton(tint: Color(red: 0.90, green: 0.44, blue: 0.24)) {
                            withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = true }
                        }
                        previewStageCard
                    }
                    inspectorControlsContent
                        .padding(.horizontal, 14)
                        .padding(.bottom, 16)
                        .kownEraseToAnyView()
                }
                .kownEraseToAnyView()
            }
            .kownSocialScrollKeyboardDismiss()
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { newWidth in
                if newWidth > 120, abs(previewStageWidth - newWidth) > 1 {
                    previewStageWidth = newWidth
                }
            }
            .kownSocialReclaimOuterStatusColumn()
            .background(Color.platformWindowBackground, ignoresSafeAreaEdges: .all)
        }
        .animation(.easeInOut(duration: 0.22), value: collapsed)
        .kownEraseToAnyView()
    }

    /// 外屏紧凑态顶部固定的金句画报实时迷你预览横条。
    private var quoteMiniPreviewStrip: AnyView {
        let payload = currentPosterPayload
        let canvas = payload.aspectRatio.canvasPointSize
        let thumbMaxH = SocialWorkshopPreviewStripSpec.thumbnailMaxHeight(keyboardVisible: isSoftKeyboardVisible)
        let scale = SocialWorkshopPreviewStripSpec.thumbnailScale(canvasSize: canvas, maxHeight: thumbMaxH)
        let thumbnail = SocialQuotePosterCanvasView(
            payload: payload,
            animationPhase: 0,
            liveWaveformSamples: nil
        )
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: canvas.width * scale, height: canvas.height * scale, alignment: .topLeading)
        .kownEraseToAnyView()
        return SocialWorkshopMiniPreviewStrip(
            thumbnail: thumbnail,
            title: "实时预览 · \(selectedStyle.displayName)",
            subtitle: isSoftKeyboardVisible ? "边打字边看效果，收起键盘恢复大图" : "已收起预览，点右侧按钮恢复大图",
            tint: Color(red: 0.90, green: 0.44, blue: 0.24),
            isKeyboardCompact: isSoftKeyboardVisible
        ) {
            withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = false }
        }
        .kownEraseToAnyView()
    }

    // MARK: - 左侧实时预览舞台（支持静态画报 + 动态声波 TimelineView 动画预览）

    private var previewStagePane: AnyView {
        ScrollView {
            previewStageCard
                .padding(.vertical, 16)
                .frame(maxWidth: .infinity)
                .kownEraseToAnyView()
        }
        .background(stageGradientBackground)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if newWidth > 120, abs(previewStageWidth - newWidth) > 1 {
                previewStageWidth = newWidth
            }
        }
        .kownEraseToAnyView()
    }

    private var stageGradientBackground: AnyView {
        LinearGradient(
            colors: [
                Color.primary.opacity(0.03),
                Color(red: 0.24, green: 0.32, blue: 0.56).opacity(0.06)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .kownEraseToAnyView()
    }

    private var previewStageCard: AnyView {
        VStack(spacing: 12) {
            previewStageBadgeRow
            liveFittedPosterPreview
            if activeTab == .audiogramVideo {
                audiogramPreviewTransportBar
            }
        }
        .padding(.horizontal, layoutPolicy.stageHorizontalPadding)
        .kownEraseToAnyView()
    }

    private var previewStageBadgeRow: AnyView {
        HStack(spacing: 8) {
            Label(selectedStyle.displayName, systemImage: selectedStyle.symbol)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer()
            let resTag = activeTab == .audiogramVideo
                ? "\(resolution.shortEdgePixels)p MP4 · \(selectedAspectRatio.shortBadge)"
                : "3× PNG · \(selectedAspectRatio.shortBadge)"
            Text(resTag)
                .font(.system(.caption2, design: .monospaced).weight(.bold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.08), in: Capsule())
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var liveFittedPosterPreview: AnyView {
        let payload = currentPosterPayload
        let canvasSize = payload.aspectRatio.canvasPointSize
        let effectiveStageW = previewStageWidth > 120 ? previewStageWidth : duoLayout.containerSize.width
        let horizontalReserve = layoutPolicy.stageHorizontalPadding * 2 + 8
        let maxW = max(200, min(420, effectiveStageW - horizontalReserve))
        let maxH: CGFloat = duoLayout.isOuterCompact ? 420 : (resolvedSplitMode.isHorizontalHingeSplit ? 340 : 540)
        let scale = min(1.0, min(maxW / canvasSize.width, maxH / canvasSize.height))
        let isAnimated = activeTab == .audiogramVideo && isAnimatingPreview

        return TimelineView(.animation(minimumInterval: 1.0 / 24.0, paused: !isAnimated)) { timeline in
            let elapsed = isAnimated
                ? timeline.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: max(1.0, videoDurationSeconds))
                : 0.0
            let bars: [Float]? = activeTab == .audiogramVideo
                ? SocialAudiogramExporter.animatedBarLevels(
                    envelope: previewWaveformEnvelope,
                    at: elapsed,
                    duration: videoDurationSeconds,
                    barCount: 28
                )
                : nil
            let previewSubtitles: [SocialAudiogramSubtitleSegment] = activeTab == .audiogramVideo
                ? currentAudiogramConfig.resolvedSubtitles(for: videoDurationSeconds)
                : []
            let activeSegIndex = previewSubtitles.firstIndex(where: { elapsed >= $0.startTime && elapsed <= $0.endTime })
                ?? previewSubtitles.lastIndex(where: { elapsed >= $0.startTime })
                ?? (previewSubtitles.isEmpty ? nil : 0)

            VStack(spacing: 8) {
                SocialQuotePosterCanvasView(
                    payload: payload,
                    animationPhase: elapsed,
                    liveWaveformSamples: bars
                )
                .scaleEffect(scale, anchor: .topLeading)
                .frame(width: canvasSize.width * scale, height: canvasSize.height * scale, alignment: .topLeading)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .shadow(color: Color.black.opacity(0.22), radius: 20, x: 0, y: 10)
                .kownEraseToAnyView()

                if activeTab == .audiogramVideo, let idx = activeSegIndex, idx < previewSubtitles.count {
                    audiogramLiveSubtitleBadge(
                        segment: previewSubtitles[idx],
                        index: idx + 1,
                        total: previewSubtitles.count
                    )
                }
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private func audiogramLiveSubtitleBadge(
        segment: SocialAudiogramSubtitleSegment,
        index: Int,
        total: Int
    ) -> AnyView {
        let rangeLabel = "\(SocialShowNotesGenerator.formatTimestamp(segment.startTime))–\(SocialShowNotesGenerator.formatTimestamp(segment.endTime))"
        return HStack(spacing: 8) {
            Text("字幕 \(index)/\(total)")
                .font(.system(.caption2, design: .monospaced).weight(.bold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.14), in: Capsule())
            Text(segment.text)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(rangeLabel)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.platformControlBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .accessibilityLabel("当前同步字幕第 \(index) 段，共 \(total) 段，\(segment.text)")
        .kownEraseToAnyView()
    }

    private var audiogramPreviewTransportBar: AnyView {
        let playBtn = Button {
            isAnimatingPreview.toggle()
        } label: {
            Label(
                isAnimatingPreview ? "暂停声波动画" : "播放声波动画",
                systemImage: isAnimatingPreview ? "pause.circle.fill" : "play.circle.fill"
            )
            .font(.caption.weight(.semibold))
            .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .kownEraseToAnyView()

        let audioLabel = Label(
            sourceAudioURL != nil ? "已挂载播客本地音轨" : "静音演示轨（可直接出片）",
            systemImage: sourceAudioURL != nil ? "waveform" : "speaker.slash"
        )
        .font(.caption2.weight(.medium))
        .foregroundStyle(.secondary)
        .lineLimit(1)
        .kownEraseToAnyView()

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                playBtn
                Spacer()
                audioLabel
            }
            VStack(alignment: .leading, spacing: 6) {
                playBtn
                audioLabel
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - 右侧控制与编辑面板

    private var inspectorControlsContent: AnyView {
        VStack(alignment: .leading, spacing: 18) {
            quoteSelectorSection
            if !contrastingPairs.isEmpty {
                contrastingPairSection
            }
            styleSelectorSection
            aspectRatioSection
            inlineQuoteEditorSection
            if activeTab == .audiogramVideo {
                audiogramExportSettingsSection
            }
            posterOptionsSection
        }
        .kownEraseToAnyView()
    }

    private var quoteSelectorSection: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("精选高光金句（\(highlights.count) 条）", symbol: "sparkles")
            ForEach(Array(highlights.enumerated()), id: \.element.id) { idx, item in
                quotePickRow(index: idx, item: item)
            }
        }
        .kownEraseToAnyView()
    }

    private func quotePickRow(index: Int, item: SocialQuoteHighlight) -> AnyView {
        let isSelected = item.id == selectedHighlightID
        return Button {
            selectHighlight(item)
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text("#\(index + 1) \(item.speaker)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(isSelected ? Color.accentColor : Color.primary)
                    if let tag = item.tags.first {
                        Text(tag.displayName)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(Int(item.score.rounded())) 分")
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Text(item.text)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: layoutPolicy.minimumControlHeight, alignment: .leading)
            .background(
                (isSelected ? Color.accentColor.opacity(0.12) : Color.platformControlBackground.opacity(0.65)),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor.opacity(0.65) : KownTheme.hairline, lineWidth: 1)
            }
            .kownEraseToAnyView()
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var contrastingPairSection: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("对立观点交锋对（适配「双AI对话」）", symbol: "bolt.horizontal.fill")
            ForEach(contrastingPairs) { pair in
                let isSelected = pair.id == selectedPairID && selectedStyle == .dualAIDialogue
                Button {
                    selectedPairID = pair.id
                    selectedStyle = .dualAIDialogue
                    showFeedback("已切换至对立金句对：\(pair.leftQuote.speaker) vs \(pair.rightQuote.speaker)", isError: false)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(pair.summaryHook)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text("\(pair.leftQuote.speaker) ↔ \(pair.rightQuote.speaker) · 张力 \(Int(pair.tensionScore.rounded()))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(maxWidth: .infinity, minHeight: layoutPolicy.minimumControlHeight, alignment: .leading)
                    .background(
                        (isSelected ? Color.orange.opacity(0.14) : Color.platformControlBackground.opacity(0.55)),
                        in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                    )
                    .kownEraseToAnyView()
                }
                .buttonStyle(.plain)
                .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }

    private var styleSelectorSection: AnyView {
        let columns = [GridItem(.adaptive(minimum: 100), spacing: 8)]
        return VStack(alignment: .leading, spacing: 8) {
            sectionHeader("画报 & 视频视觉模板（5 款）", symbol: "paintpalette.fill")
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(SocialQuotePosterStyle.allCases) { style in
                    styleOptionButton(style)
                }
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private func styleOptionButton(_ style: SocialQuotePosterStyle) -> AnyView {
        let selected = style == selectedStyle
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                selectedStyle = style
            }
        } label: {
            VStack(spacing: 5) {
                Image(systemName: style.symbol)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : Color.secondary)
                Text(style.displayName)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, minHeight: layoutPolicy.minimumControlHeight)
            .background(
                (selected ? Color.accentColor.opacity(0.14) : Color.platformControlBackground.opacity(0.60)),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : KownTheme.hairline, lineWidth: selected ? 1.4 : 0.8)
            }
            .kownEraseToAnyView()
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var aspectRatioSection: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            sectionHeader("画幅比例（1:1 / 3:4 / 9:16）", symbol: "aspectratio.fill")
            HStack(spacing: 8) {
                ForEach(SocialQuoteAspectRatio.allCases) { ratio in
                    ratioOptionButton(ratio)
                }
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private func ratioOptionButton(_ ratio: SocialQuoteAspectRatio) -> AnyView {
        let selected = ratio == selectedAspectRatio
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                selectedAspectRatio = ratio
            }
        } label: {
            VStack(spacing: 2) {
                Text(ratio.shortBadge)
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
                Text(ratio.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: layoutPolicy.minimumControlHeight)
            .background(
                (selected ? Color.accentColor.opacity(0.14) : Color.platformControlBackground.opacity(0.60)),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : KownTheme.hairline, lineWidth: selected ? 1.4 : 0.8)
            }
            .kownEraseToAnyView()
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var inlineQuoteEditorSection: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionHeader("金句精修（即时同步画布）", symbol: "pencil.line")
                Spacer()
                Button("恢复原文") {
                    if let current = highlights.first(where: { $0.id == selectedHighlightID }) {
                        selectHighlight(current)
                    }
                }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.borderless)
            }
            TextEditor(text: $editableQuoteText)
                .font(.callout)
                .frame(minHeight: 74, maxHeight: 112)
                .padding(6)
                .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .kownEraseToAnyView()
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(KownTheme.hairline, lineWidth: 1)
                }
                .kownSocialTextEditorKeyboardAccessory()

            HStack(spacing: 8) {
                TextField("发言者 / 主播", text: $editableSpeaker)
                    .textFieldStyle(.roundedBorder)
                TextField("主题 / 节目名", text: $editableContextTitle)
                    .textFieldStyle(.roundedBorder)
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var audiogramExportSettingsSection: AnyView {
        VStack(alignment: .leading, spacing: 10) {
            sectionHeader("1080p MP4 声波合成参数", symbol: "film.stack")

            Picker("导出清晰度", selection: $resolution) {
                Text("1080p 高清").tag(SocialAudiogramResolution.fullHD1080p)
                Text("720p 快速").tag(SocialAudiogramResolution.hd720p)
            }
            .pickerStyle(.segmented)
            .kownEraseToAnyView()

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("视频时长")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Text("\(Int(videoDurationSeconds.rounded())) 秒 · 30 fps")
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.secondary)
                }
                Slider(value: $videoDurationSeconds, in: 3...30, step: 1)
                    .disabled(isExportingMP4)
            }
            .kownEraseToAnyView()
        }
        .padding(12)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .kownEraseToAnyView()
    }

    private func mp4ExportProgressCard(_ progress: SocialAudiogramProgress) -> AnyView {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(progress.phase.displayName)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Spacer()
                Text("\(Int((progress.fractionCompleted * 100).rounded()))%")
                    .font(.system(.caption, design: .monospaced).weight(.bold))
            }
            ProgressView(value: progress.fractionCompleted, total: 1.0)
                .progressViewStyle(.linear)
            HStack {
                Text("已渲染 \(progress.renderedFrames) / \(progress.totalFrames) 帧")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(role: .destructive) {
                    cancelMP4Export()
                } label: {
                    Text("取消导出")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8)
                        .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(10)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .kownEraseToAnyView()
    }

    private var posterOptionsSection: AnyView {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("显示时间戳角标", isOn: $showTimestamp)
                .font(.caption)
            Toggle("显示 Kown 工坊水印", isOn: $showWatermark)
                .font(.caption)
        }
        .kownEraseToAnyView()
    }

    // MARK: - Show Notes 独立工作区（小宇宙 / Apple Podcasts / Markdown）

    private var showNotesWorkbench: AnyView {
        let doc = currentShowNotesDocument
        return ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if resolvedSplitMode.isSingleColumn {
                    studioTabPicker
                }
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        ForEach(SocialShowNotesPlatform.allCases) { platform in
                            showNotesPlatformButton(platform)
                        }
                    }
                    VStack(spacing: 8) {
                        ForEach(SocialShowNotesPlatform.allCases) { platform in
                            showNotesPlatformButton(platform)
                        }
                    }
                }
                .kownEraseToAnyView()

                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        sectionHeader("已生成 \(doc.platform.displayName) Show Notes（含 \(doc.chapters.count) 个章节时间戳）", symbol: doc.platform.symbol)
                        Spacer()
                        Button {
                            Platform.copyText(doc.formattedText)
                            showFeedback("已复制 \(doc.platform.displayName) Show Notes 到剪贴板", isError: false)
                        } label: {
                            Label("一键复制全文", systemImage: "doc.on.doc")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                    }

                    Text(doc.formattedText)
                        .font(.system(.callout, design: .monospaced))
                        .textSelection(.enabled)
                        .padding(14)
                        .kownEraseToAnyView()
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(KownTheme.hairline, lineWidth: 1)
                        }
                        .kownEraseToAnyView()
                }
                .kownEraseToAnyView()
            }
            .padding(16)
            .kownEraseToAnyView()
        }
        .kownSocialReclaimOuterStatusColumn()
        .background(Color.platformWindowBackground, ignoresSafeAreaEdges: .all)
        .kownEraseToAnyView()
    }

    private func showNotesPlatformButton(_ platform: SocialShowNotesPlatform) -> AnyView {
        let selected = platform == showNotesPlatform
        return Button {
            showNotesPlatform = platform
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Label(platform.displayName, systemImage: platform.symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(selected ? Color.accentColor : Color.primary)
                Text(platform.shortSubtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(10)
            .frame(maxWidth: .infinity, minHeight: layoutPolicy.minimumControlHeight, alignment: .leading)
            .background(
                (selected ? Color.accentColor.opacity(0.14) : Color.platformControlBackground.opacity(0.60)),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor : KownTheme.hairline, lineWidth: selected ? 1.4 : 0.8)
            }
            .kownEraseToAnyView()
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    // MARK: - 底部导出操作栏

    private var studioFooterBar: AnyView {
        let statusView: AnyView = {
            if let message = feedbackMessage {
                return Label(message, systemImage: feedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(feedbackIsError ? Color.red : Color.green)
                    .lineLimit(2)
                    .kownEraseToAnyView()
            }
            return Text(activeTab == .audiogramVideo ? "输出标准 H.264 + AAC MP4，直发抖音/视频号/小红书/X" : "3× 超清 PNG 无损输出")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .kownEraseToAnyView()
        }()

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                statusView
                Spacer(minLength: 8)
                footerActionButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                statusView
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    footerActionButtons
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(.bar)
        .kownEraseToAnyView()
    }

    private var footerActionButtons: AnyView {
        let enqueueBtn = Button {
            enqueueQuoteAssetToPublishHub()
        } label: {
            Label("入排期库", systemImage: "calendar.badge.plus")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .accessibilityLabel("将当前金句声波作品送入社媒排期总控台并自动预检")
        .kownEraseToAnyView()

        switch activeTab {
        case .quotePoster:
            return HStack(spacing: 8) {
                enqueueBtn
                Button {
                    copyPosterPNG()
                } label: {
                    Label("复制 3× PNG", systemImage: "doc.on.doc.fill")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.bordered)

                Button {
                    exportPosterPNG()
                } label: {
                    Label("导出高清画报", systemImage: "square.and.arrow.down.fill")
                        .font(.subheadline.weight(.bold))
                }
                .buttonStyle(.borderedProminent)
                .kownDuoShareAnchor(shareAnchor)
            }
            .kownEraseToAnyView()

        case .audiogramVideo:
            return HStack(spacing: 8) {
                if isExportingMP4 {
                    Button("取消合成", role: .destructive) {
                        cancelMP4Export()
                    }
                    .buttonStyle(.bordered)
                } else {
                    enqueueBtn
                    if let url = lastExportedMP4URL, FileManager.default.fileExists(atPath: url.path) {
                        Button {
                            revealOrShareURL(url)
                        } label: {
                            Label("查看成片", systemImage: "play.rectangle.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .kownDuoShareAnchor(shareAnchor)
                    }
                    Button {
                        startMP4Export()
                    } label: {
                        Label("合成 \(resolution.shortEdgePixels)p MP4", systemImage: "film.fill")
                            .font(.subheadline.weight(.bold))
                    }
                    .buttonStyle(.borderedProminent)
                    .kownDuoShareAnchor(shareAnchor)
                }
            }
            .kownEraseToAnyView()

        case .showNotes:
            return HStack(spacing: 8) {
                enqueueBtn
                Button {
                    Platform.copyText(currentShowNotesDocument.formattedText)
                    showFeedback("已复制 Show Notes 到剪贴板", isError: false)
                } label: {
                    Label("复制 Show Notes", systemImage: "doc.on.doc.fill")
                        .font(.subheadline.weight(.bold))
                }
                .buttonStyle(.borderedProminent)
            }
            .kownEraseToAnyView()
        }
    }

    // MARK: - 交互与导出实现

    private func selectHighlight(_ item: SocialQuoteHighlight) {
        selectedHighlightID = item.id
        editableQuoteText = item.text
        editableSpeaker = item.speaker
        editableContextTitle = item.contextTitle
        if sourceAudioURL == nil {
            previewWaveformEnvelope = SocialAudiogramExporter.synthesizedSpeechEnvelope(
                buckets: 64,
                seedText: item.text
            )
        }
    }

    private func refreshWaveformEnvelope() async {
        let clipStart = activeQuote.timestampStart ?? 0
        let env = await SocialAudiogramExporter.extractWaveformEnvelope(
            from: sourceAudioURL,
            startTime: clipStart,
            duration: videoDurationSeconds,
            sampleBuckets: 64
        )
        previewWaveformEnvelope = env
    }

    private func copyPosterPNG() {
        let ok = SocialQuotePosterRenderer.copyToClipboard(payload: currentPosterPayload)
        showFeedback(
            ok ? "已复制 3× 高清金句画报到剪贴板" : "画报渲染失败，请重试",
            isError: !ok
        )
    }

    private func exportPosterPNG() {
        let payload = currentPosterPayload
        #if os(macOS)
        guard let output = SocialQuotePosterRenderer.renderPNG(payload: payload) else {
            showFeedback("画报渲染失败，无法保存", isError: true)
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = SocialQuotePosterRenderer.suggestedFileName(for: payload)
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try output.pngData.write(to: url, options: .atomic)
                showFeedback("已保存 3× 画报（\(output.pixelWidth)×\(output.pixelHeight)px）", isError: false)
            } catch {
                showFeedback("保存失败：\(error.localizedDescription)", isError: true)
            }
        }
        #else
        guard let fileURL = SocialQuotePosterRenderer.writeTemporaryPNG(payload: payload) else {
            showFeedback("画报渲染失败，无法调用分享", isError: true)
            return
        }
        var items: [Any] = [fileURL]
        if let data = try? Data(contentsOf: fileURL), let image = UIImage(data: data) {
            items = [image, fileURL]
        }
        DuoAnchoredSharePresenter.present(
            items: items,
            from: shareAnchor,
            hingeRectInWindow: duoViewport.hingeRectInViewport,
            cleanupURLs: [fileURL]
        )
        #endif
    }

    private func startMP4Export() {
        guard !isExportingMP4 else { return }
        let config = currentAudiogramConfig
        let fileName = SocialAudiogramExporter.suggestedFileName(for: config)

        #if os(macOS)
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.mpeg4Movie]
        panel.nameFieldStringValue = fileName
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let targetURL = panel.url else { return }
            runMP4ExportTask(config: config, targetURL: targetURL)
        }
        #else
        let targetURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        runMP4ExportTask(config: config, targetURL: targetURL)
        #endif
    }

    private func runMP4ExportTask(config: SocialAudiogramConfig, targetURL: URL) {
        isExportingMP4 = true
        exportProgress = SocialAudiogramProgress(phase: .preparingAudio, fractionCompleted: 0.02, renderedFrames: 0, totalFrames: 1)
        feedbackMessage = nil

        exportTask?.cancel()
        exportTask = Task {
            do {
                let result = try await SocialAudiogramExporter.export(
                    config: config,
                    outputURL: targetURL
                ) { progress in
                    Task { @MainActor in
                        guard self.isExportingMP4 else { return }
                        self.exportProgress = progress
                    }
                }
                await MainActor.run {
                    self.isExportingMP4 = false
                    self.exportProgress = nil
                    self.lastExportedMP4URL = result.outputURL
                    let kb = max(1, result.fileSizeBytes / 1024)
                    self.showFeedback(
                        "MP4 合成完成（\(result.pixelWidth)×\(result.pixelHeight) · \(kb) KB）",
                        isError: false
                    )
                    #if os(iOS)
                    DuoAnchoredSharePresenter.present(
                        items: [result.outputURL],
                        from: self.shareAnchor,
                        hingeRectInWindow: self.duoViewport.hingeRectInViewport
                    )
                    #endif
                }
            } catch is CancellationError {
                await MainActor.run {
                    self.isExportingMP4 = false
                    self.exportProgress = nil
                    self.showFeedback("已取消 MP4 声波视频合成", isError: false)
                }
            } catch {
                await MainActor.run {
                    self.isExportingMP4 = false
                    self.exportProgress = nil
                    self.showFeedback("MP4 合成失败：\(error.localizedDescription)", isError: true)
                }
            }
        }
    }

    private func cancelMP4Export() {
        exportTask?.cancel()
        exportTask = nil
        isExportingMP4 = false
        exportProgress = nil
        showFeedback("已取消 MP4 声波视频合成", isError: false)
    }

    private func revealOrShareURL(_ url: URL) {
        #if os(macOS)
        Platform.revealInExplorer(url)
        #else
        DuoAnchoredSharePresenter.present(
            items: [url],
            from: shareAnchor,
            hingeRectInWindow: duoViewport.hingeRectInViewport
        )
        #endif
    }

    private func enqueueQuoteAssetToPublishHub() {
        let quote = activeQuote
        let isShowNotes = activeTab == .showNotes
        let title = quote.contextTitle.isEmpty ? "\(quote.speaker) 高光金句" : quote.contextTitle
        let body = isShowNotes ? currentShowNotesDocument.formattedText : quote.text
        let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
            title: title,
            platform: .podcastAudiogram,
            hookLine: quote.text,
            body: body,
            tags: ["高光金句", selectedStyle.displayName, quote.speaker],
            notes: "来源：金句画报 & 声波短视频工坊（\(selectedStyle.displayName) · \(selectedAspectRatio.shortBadge)）",
            sourceTitle: title,
            sourceExcerpt: quote.text
        )
        showFeedback(receipt.feedbackMessage, isError: false)
    }

    private func showFeedback(_ message: String, isError: Bool) {
        feedbackMessage = message
        feedbackIsError = isError
    }

    private func sectionHeader(_ title: String, symbol: String) -> AnyView {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
            .kownEraseToAnyView()
    }
}
