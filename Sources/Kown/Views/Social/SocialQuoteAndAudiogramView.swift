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
