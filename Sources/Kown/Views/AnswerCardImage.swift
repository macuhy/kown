import SwiftUI
import Textual
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

// MARK: - 移动端 & iPhone Duo 分享长图排版策略

/// 回答/整轮/整会话分享图的尺寸、分栏与高 DPI 渲染策略（纯函数，便于单测验证）。
enum AnswerCardExportLayout {
    /// 单条回答分享卡内芯宽度：适配手机竖屏与 iPhone Duo 外屏阅读比例（含画布留白后 508pt，3× 下 1524px 清晰锐利）。
    static let singleCardWidth: CGFloat = 460
    /// 单条回答分享卡外层画布边距（给卡片投影留足呼吸空间）。
    static let singleCardCanvasPadding: CGFloat = 24
    /// Direct 单模型整轮卡片宽度。
    static let directPanelWidth: CGFloat = 480
    /// 多模型在 Duo 双列比例下的单列宽度（双列总宽 340×2 + 14 = 694pt）。
    static let duoSideBySidePanelWidth: CGFloat = 340
    /// 多列卡片间距。
    static let panelGap: CGFloat = 14
    /// 单图模式正文最大字数（防单张位图过高失控）。
    static let maxShareChars: Int = 4_000
    /// 提问引用框最大展示字数。
    static let maxPromptQuoteChars: Int = 260
    /// CoreGraphics / Metal 位图单边像素安全上限（低于 16384px 防空白图）。
    static let maxBitmapPixels: CGFloat = 16_000
    /// 移动端 / Duo 高分屏优先采用 3× 清晰度，超长会话自动按像素预算平滑降档。
    static let preferredHighDPIScale: CGFloat = 3.0

    /// 决定整轮分享图每行排几列：单模型 1 列，多模型固定 2 列（契合 Duo 双列比例，避免 3–4 模型撑成极窄横带）。
    static func columnsPerRow(panelCount: Int, mode: ConversationMode) -> Int {
        if mode == .direct || panelCount <= 1 { return 1 }
        return 2
    }

    /// 将面板按每行列数切分成整齐网格行。
    static func chunkedRows<T>(_ items: [T], columns: Int) -> [[T]] {
        let step = max(1, columns)
        guard !items.isEmpty else { return [] }
        var rows: [[T]] = []
        rows.reserveCapacity((items.count + step - 1) / step)
        var index = 0
        while index < items.count {
            let end = min(index + step, items.count)
            rows.append(Array(items[index..<end]))
            index = end
        }
        return rows
    }

    /// 整轮分享区对齐总宽（Prompt 头、多列网格与综合/裁判卡统一使用该宽度）。
    static func rowWidth(panelCount: Int, mode: ConversationMode) -> CGFloat {
        let cols = columnsPerRow(panelCount: panelCount, mode: mode)
        if cols <= 1 { return directPanelWidth }
        return CGFloat(cols) * duoSideBySidePanelWidth + CGFloat(cols - 1) * panelGap
    }

    /// 计算某一行的单个面板宽度：若该行只有 1 张卡片（如 2+1 网格的末张）则优雅铺满整行。
    static func panelWidth(forRowCount countInRow: Int, totalWidth: CGFloat) -> CGFloat {
        let safeCount = max(1, countInRow)
        if safeCount == 1 { return totalWidth }
        return (totalWidth - CGFloat(safeCount - 1) * panelGap) / CGFloat(safeCount)
    }

    /// 计算高 DPI 渲染倍率：常规卡片 3× 锐利输出，超长长图自动压在 `maxPixels` 安全上限以内。
    static func renderScale(
        for contentSize: CGSize,
        preferredScale: CGFloat = preferredHighDPIScale,
        maxPixels: CGFloat = maxBitmapPixels
    ) -> CGFloat {
        let target = preferredScale.isFinite && preferredScale > 0 ? preferredScale : 2.0
        guard contentSize.width.isFinite, contentSize.height.isFinite,
              contentSize.width > 0, contentSize.height > 0,
              maxPixels.isFinite, maxPixels > 0 else {
            return target
        }
        let longest = max(contentSize.width, contentSize.height)
        return max(0.5, min(target, maxPixels / longest))
    }

    /// 规范化提问引用框文本：去除首尾空白并裁剪过长内容，空串返回 nil。
    static func normalizedPromptQuote(_ prompt: String?) -> String? {
        guard let raw = prompt?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        if raw.count > maxPromptQuoteChars {
            return String(raw.prefix(maxPromptQuoteChars)) + "…"
        }
        return raw
    }

    /// 截断超长正文，避免单张分享长图尺寸失控。
    static func cappedBodyText(_ text: String, limit: Int = maxShareChars) -> String {
        text.count > limit ? String(text.prefix(limit)) + "\n\n…(已截断)" : text
    }

    /// 根据显式 ProviderKind 或厂商/模型名推断分享卡主题色与图标。
    static func inferredIdentity(
        providerName: String,
        model: String,
        explicitKind: ProviderKind? = nil
    ) -> (color: Color, symbol: String) {
        if let explicitKind {
            return (explicitKind.kownTint, explicitKind.kownSymbol)
        }
        let combined = "\(providerName) \(model)".lowercased()
        if combined.contains("claude") || combined.contains("anthropic") {
            return (ProviderKind.anthropic.kownTint, ProviderKind.anthropic.kownSymbol)
        }
        if combined.contains("gemini") || combined.contains("google") {
            return (ProviderKind.gemini.kownTint, ProviderKind.gemini.kownSymbol)
        }
        if combined.contains("apple") || combined.contains("端侧") || combined.contains("foundation") {
            return (ProviderKind.appleFM.kownTint, ProviderKind.appleFM.kownSymbol)
        }
        if combined.contains("cli") || combined.contains("terminal") || combined.contains("codex") {
            return (ProviderKind.cliCommand.kownTint, ProviderKind.cliCommand.kownSymbol)
        }
        if combined.contains("openai")
            || combined.contains("gpt")
            || combined.contains("deepseek")
            || combined.contains("o1")
            || combined.contains("o3")
            || combined.contains("o4")
        {
            return (ProviderKind.openAICompatible.kownTint, ProviderKind.openAICompatible.kownSymbol)
        }
        return (Color(red: 0.14, green: 0.48, blue: 0.90), "sparkles")
    }
}

/// 导出图画布背景：柔和的浅暖灰编辑纸张渐变，深浅色系统下统一锁定浅色主题以确保文字高对比。
private let kShareCanvasTop = Color(red: 0.948, green: 0.958, blue: 0.976)
private let kShareCanvasBottom = Color(red: 0.974, green: 0.974, blue: 0.984)
private let kShareCardSurface = Color.white
private let kShareInkPrimary = Color(red: 0.10, green: 0.11, blue: 0.14)
private let kShareInkSecondary = Color(red: 0.40, green: 0.43, blue: 0.49)
private let kShareHairline = Color.black.opacity(0.07)

private var shareCanvasGradient: LinearGradient {
    LinearGradient(
        colors: [kShareCanvasTop, kShareCanvasBottom],
        startPoint: .topLeading,
        endPoint: .bottomTrailing
    )
}

/// 用于导出成图片的回答卡片(ImageRenderer 渲染目标)。
/// 面向移动端与 iPhone Duo 阅读比例设计：柔和编辑画布、高对比顶部品牌与模型身份头栏、
/// 可选提问引用框、优雅卡片内边距与层次阴影，并强制浅色环境确保深色模式下渲染清晰不发白。
struct AnswerCardImage: View {
    let providerName: String
    let model: String
    let text: String
    var prompt: String? = nil
    var providerKind: ProviderKind? = nil
    var timestamp: Date? = nil

    private var identity: (color: Color, symbol: String) {
        AnswerCardExportLayout.inferredIdentity(
            providerName: providerName,
            model: model,
            explicitKind: providerKind
        )
    }

    private var accent: Color { identity.color }
    private var promptQuote: String? { AnswerCardExportLayout.normalizedPromptQuote(prompt) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部渐变主题色条
            LinearGradient(
                colors: [accent, accent.opacity(0.55), accent.opacity(0.20)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 4.5)

            VStack(alignment: .leading, spacing: 16) {
                headerBar

                if let quote = promptQuote {
                    promptQuoteBox(quote)
                }

                Rectangle()
                    .fill(kShareHairline)
                    .frame(height: 1)

                MD.renderedForExport(MD.stylizeMathForDisplay(text))
                    .foregroundStyle(kShareInkPrimary)

                Rectangle()
                    .fill(kShareHairline)
                    .frame(height: 1)

                footerBar
            }
            .padding(.horizontal, 22)
            .padding(.top, 20)
            .padding(.bottom, 18)
        }
        .frame(width: AnswerCardExportLayout.singleCardWidth, alignment: .leading)
        .background(kShareCardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(accent.opacity(0.16), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.06), radius: 18, x: 0, y: 10)
        .shadow(color: accent.opacity(0.08), radius: 7, x: 0, y: 2)
        .padding(AnswerCardExportLayout.singleCardCanvasPadding)
        .background(shareCanvasGradient)
        .environment(\.colorScheme, .light)
    }

    private var headerBar: some View {
        HStack(alignment: .center, spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accent, accent.opacity(0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: identity.symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 36, height: 36)
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 4) {
                Text(providerName)
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .foregroundStyle(kShareInkPrimary)
                    .lineLimit(1)

                if !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "cpu")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(accent)
                        Text(model)
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            .foregroundStyle(kShareInkSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(accent.opacity(0.08), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(accent.opacity(0.16), lineWidth: 0.8)
                    }
                }
            }

            Spacer(minLength: 8)

            HStack(spacing: 4) {
                Image(systemName: "sparkles")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(accent)
                Text("Kown")
                    .font(.system(.caption2, design: .rounded).weight(.bold))
                    .foregroundStyle(kShareInkPrimary.opacity(0.76))
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 4.5)
            .background(Color.black.opacity(0.04), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.black.opacity(0.07), lineWidth: 0.8)
            }
            .fixedSize()
        }
    }

    private func promptQuoteBox(_ quote: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.85), accent.opacity(0.28)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 3)

            VStack(alignment: .leading, spacing: 5) {
                Text("提问")
                    .font(.system(.caption2, design: .rounded).weight(.bold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(accent.opacity(0.10), in: Capsule())

                Text(quote)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(kShareInkPrimary.opacity(0.88))
                    .lineSpacing(3.5)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 11)
        .background(accent.opacity(0.045), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(accent.opacity(0.13), lineWidth: 0.8)
        }
    }

    private var footerBar: some View {
        HStack(spacing: 8) {
            Text(footerMetadataText)
                .font(.caption2.weight(.medium))
                .foregroundStyle(kShareInkSecondary)
                .monospacedDigit()
            Spacer(minLength: 4)
            Text("via Kown")
                .font(.system(.caption2, design: .rounded).weight(.semibold))
                .foregroundStyle(accent.opacity(0.86))
        }
    }

    private var footerMetadataText: String {
        var parts = [ResponseCardMetrics.formattedCharCount(text.count)]
        if let timestamp {
            parts.append(ConversationChromeCopy.exportDate(timestamp))
            parts.append(ConversationChromeCopy.messageTime(timestamp))
        }
        return parts.joined(separator: " · ")
    }
}

// MARK: - 整轮 / 整会话 分享图(Duo 双列比例网格布局)

/// provider 配色(与 `ProviderKind.kownTint` 一致)。
private func shareAccent(_ kind: ProviderKind) -> Color {
    kind.kownTint
}

private func shareSymbol(_ kind: ProviderKind) -> String {
    kind.kownSymbol
}

/// 一个 provider 的回答卡片(导出用):顶部渐变 accent 条 + provider/model 头 + markdown 正文。
private struct ShareAnswerPanel: View {
    let config: ProviderConfig
    let text: String
    let error: String?
    var width: CGFloat = AnswerCardExportLayout.duoSideBySidePanelWidth
    /// true=超长截断(图片用,防超大图);false=全文(PDF 用)。
    var capText: Bool = true

    private var accent: Color { shareAccent(config.kind) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LinearGradient(
                colors: [accent, accent.opacity(0.50)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 3.5)

            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [accent, accent.opacity(0.70)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                            )
                        Image(systemName: shareSymbol(config.kind))
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 30, height: 30)

                    VStack(alignment: .leading, spacing: 2.5) {
                        Text(config.displayName)
                            .font(.system(.subheadline, design: .rounded).weight(.bold))
                            .foregroundStyle(kShareInkPrimary)
                            .lineLimit(1)
                        Text(config.model)
                            .font(.system(.caption2, design: .monospaced).weight(.medium))
                            .foregroundStyle(kShareInkSecondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer(minLength: 0)
                }

                Rectangle().fill(accent.opacity(0.14)).frame(height: 1)
                content
            }
            .padding(16)
        }
        .frame(width: width, alignment: .leading)
        .background(kShareCardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(accent.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.045), radius: 10, x: 0, y: 5)
    }

    @ViewBuilder
    private var content: some View {
        if let error, !error.isEmpty {
            let diagnosis = ResponseCardMetrics.diagnoseError(error)
            VStack(alignment: .leading, spacing: 6) {
                Label(diagnosis.title, systemImage: diagnosis.symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(diagnosis.isWarningLevel ? Color.orange : Color.red)
                Text(error)
                    .font(.caption)
                    .foregroundStyle(kShareInkSecondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(10)
            .background(Color.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        } else if text.isEmpty {
            Text("(空响应)")
                .font(.callout)
                .foregroundStyle(kShareInkSecondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let source = capText ? AnswerCardExportLayout.cappedBodyText(text) : text
            MD.renderedForExport(MD.stylizeMathForDisplay(source))
                .foregroundStyle(kShareInkPrimary)
        }
    }
}

/// 综合 / 裁判 / 总结 / 主持卡片(导出用),复用 `ChairSummaryCard.Role` 的文案配色。
private struct ShareChairBlock: View {
    let config: ProviderConfig
    let text: String
    let role: ChairSummaryCard.Role
    var width: CGFloat
    var capText: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            LinearGradient(
                colors: [role.tint, role.tint.opacity(0.45)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 3.5)

            VStack(alignment: .leading, spacing: 11) {
                HStack(spacing: 9) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(role.tint)
                        Image(systemName: role.icon)
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 30, height: 30)

                    Text("\(role.prefix) · \(config.displayName)")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(kShareInkPrimary)
                        .lineLimit(1)

                    Text(role.badge)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(role.tint)
                        .padding(.horizontal, 7.5)
                        .padding(.vertical, 3)
                        .background(role.tint.opacity(0.12), in: Capsule())

                    Spacer(minLength: 0)
                }

                Rectangle().fill(role.tint.opacity(0.16)).frame(height: 1)

                let source = capText ? AnswerCardExportLayout.cappedBodyText(text) : text
                MD.renderedForExport(MD.stylizeMathForDisplay(source))
                    .foregroundStyle(kShareInkPrimary)
            }
            .padding(18)
        }
        .frame(width: width, alignment: .leading)
        .background(kShareCardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(role.tint.opacity(0.24), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.05), radius: 12, x: 0, y: 6)
    }
}

/// 一整轮的导出卡片:prompt 引用头 + Duo 双列网格回答 + 综合/裁判/总结/主持。
struct ShareTurnCard: View {
    let turn: Turn
    let mode: ConversationMode
    /// 预加载好的用户附图(ImageRenderer 同步渲染,异步 .task 不会触发,必须预加载)。
    var preloadedImages: [PlatformImage] = []
    /// true=超长截断(图片);false=全文(PDF)。
    var capText: Bool = true

    /// 参与本轮的 panel(compare 仅取前 2)。
    private var panels: [ProviderConfig] {
        mode == .compare ? Array(turn.orderedPanelConfigs.prefix(2)) : turn.orderedPanelConfigs
    }

    private var columnsPerRow: Int {
        AnswerCardExportLayout.columnsPerRow(panelCount: panels.count, mode: mode)
    }

    /// 整轮区域对齐宽度（Direct 480pt；多模型按 Duo 双列比例 694pt）。
    private var rowWidth: CGFloat {
        AnswerCardExportLayout.rowWidth(panelCount: panels.count, mode: mode)
    }

    private func roundConfigs(_ round: DebateRound) -> [ProviderConfig] {
        let order = round.panelOrder.isEmpty ? turn.panelOrder : round.panelOrder
        return order.compactMap { turn.providerSnapshot[$0] }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            promptHeader
            answersBody
            if let chair = turn.chairConfig, let t = turn.chairSummary, !t.isEmpty {
                ShareChairBlock(config: chair, text: t, role: chairRole, width: rowWidth, capText: capText)
            }
            if let summary = turn.summaryConfig, let t = turn.summaryText, !t.isEmpty {
                ShareChairBlock(config: summary, text: t, role: .summary, width: rowWidth, capText: capText)
            }
        }
        .frame(width: rowWidth, alignment: .leading)
        .environment(\.colorScheme, .light)
    }

    /// council=综合 / compare=裁判 / debate=主持。
    private var chairRole: ChairSummaryCard.Role {
        switch mode {
        case .compare: return .judge
        case .debate:  return .moderator
        default:       return .chair
        }
    }

    private var promptHeader: some View {
        HStack(alignment: .top, spacing: 11) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [mode.kownTint, mode.kownSecondaryTint.opacity(0.45)],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(width: 3.5)

            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    Text(ConversationChromeCopy.userLabel)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(mode.kownTint)
                        .padding(.horizontal, 8.5)
                        .padding(.vertical, 3.5)
                        .background(mode.kownTint.opacity(0.11), in: Capsule())
                    Text(ConversationChromeCopy.exportDate(turn.timestamp))
                        .font(.caption2)
                        .foregroundStyle(kShareInkSecondary)
                    Text(ConversationChromeCopy.messageTime(turn.timestamp))
                        .font(.caption2)
                        .foregroundStyle(kShareInkSecondary)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                }

                if !turn.prompt.isEmpty {
                    Text(turn.prompt)
                        .font(.body.weight(.medium))
                        .foregroundStyle(kShareInkPrimary)
                        .lineSpacing(3.5)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !preloadedImages.isEmpty {
                    HStack(spacing: 8) {
                        ForEach(Array(preloadedImages.enumerated()), id: \.offset) { _, img in
                            platformImage(img)
                                .resizable()
                                .aspectRatio(contentMode: .fit)
                                .frame(maxHeight: 130)
                                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .strokeBorder(Color.black.opacity(0.08), lineWidth: 0.8)
                                }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
        .padding(16)
        .frame(width: rowWidth, alignment: .leading)
        .background(kShareCardSurface)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(mode.kownTint.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: Color.black.opacity(0.04), radius: 10, x: 0, y: 4)
    }

    @ViewBuilder
    private var answersBody: some View {
        if mode == .debate, let rounds = turn.debateRounds, !rounds.isEmpty {
            ForEach(rounds.sorted { $0.index < $1.index }) { round in
                VStack(alignment: .leading, spacing: 9) {
                    HStack(spacing: 8) {
                        Text("ROUND \(round.index)")
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.orange.opacity(0.12), in: Capsule())
                        if !round.title.isEmpty {
                            Text(round.title)
                                .font(.system(.subheadline, design: .rounded).weight(.bold))
                                .foregroundStyle(kShareInkPrimary)
                        }
                        Spacer(minLength: 0)
                    }
                    panelGrid(roundConfigs(round)) { cfg in
                        (round.responses[cfg.id.uuidString] ?? "", round.errors[cfg.id.uuidString])
                    }
                }
            }
        } else {
            panelGrid(panels) { cfg in
                (turn.responses[cfg.id.uuidString] ?? "", turn.errors[cfg.id.uuidString])
            }
        }
    }

    /// 按 Duo 双列网格排布回答面板（1 列或 2 列换行，避免 3–4 模型撑出极窄长条）。
    private func panelGrid(
        _ configs: [ProviderConfig],
        _ pick: @escaping (ProviderConfig) -> (String, String?)
    ) -> some View {
        let rows = AnswerCardExportLayout.chunkedRows(configs, columns: columnsPerRow)
        return VStack(alignment: .leading, spacing: AnswerCardExportLayout.panelGap) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                let itemWidth = AnswerCardExportLayout.panelWidth(forRowCount: row.count, totalWidth: rowWidth)
                HStack(alignment: .top, spacing: AnswerCardExportLayout.panelGap) {
                    ForEach(row) { cfg in
                        let (text, err) = pick(cfg)
                        ShareAnswerPanel(
                            config: cfg,
                            text: text,
                            error: err,
                            width: itemWidth,
                            capText: capText
                        )
                    }
                }
            }
        }
    }
}

/// 一整个会话的导出卡片:品牌标题头 + 模式 + 逐轮纵向堆叠(每轮内 Duo 双列网格)。
struct ShareSessionCard: View {
    let conversation: Conversation
    /// turn.id → 预加载的附图。
    var preloaded: [UUID: [PlatformImage]] = [:]
    /// true=超长截断(图片);false=全文(PDF)。
    var capText: Bool = true

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [conversation.mode.kownTint, conversation.mode.kownSecondaryTint],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: conversation.mode.symbol)
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 40, height: 40)

                VStack(alignment: .leading, spacing: 3) {
                    Text(conversation.title.isEmpty ? "Kown 会话" : conversation.title)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .foregroundStyle(kShareInkPrimary)
                        .lineLimit(2)
                    Text("\(conversation.mode.localizedDisplayName) · \(conversation.turns.count) 轮对话")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(kShareInkSecondary)
                }

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(conversation.mode.kownTint)
                    Text("Kown")
                        .font(.system(.caption, design: .rounded).weight(.bold))
                        .foregroundStyle(kShareInkPrimary.opacity(0.8))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(kShareCardSurface, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.black.opacity(0.08), lineWidth: 0.8)
                }
            }

            ForEach(conversation.turns) { turn in
                ShareTurnCard(
                    turn: turn,
                    mode: conversation.mode,
                    preloadedImages: preloaded[turn.id] ?? [],
                    capText: capText
                )
            }

            HStack {
                Text("Generated with Kown")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(kShareInkSecondary)
                Spacer(minLength: 0)
                Text("Multi-AI Workspace")
                    .font(.caption2)
                    .foregroundStyle(kShareInkSecondary.opacity(0.75))
            }
            .padding(.top, 2)
        }
        .padding(24)
        .background(shareCanvasGradient)
        .environment(\.colorScheme, .light)
    }
}

/// 在 SwiftUI 里显示平台图片。
private func platformImage(_ img: PlatformImage) -> Image {
    #if os(macOS)
    Image(nsImage: img)
    #else
    Image(uiImage: img)
    #endif
}

// MARK: - 导出器

/// 把回答 / 整轮 / 整会话渲染成高 DPI 图片卡片并**直接复制到剪贴板**(不弹保存 / 分享)。
enum AnswerImageExporter {
    /// 渲染并复制到剪贴板。成功返回 true(供 UI 显示「已复制」)。
    /// `prompt` 与 `providerKind` 均带默认值，保持既有调用方完全零改动兼容。
    @discardableResult @MainActor
    static func copyToClipboard(
        providerName: String,
        model: String,
        text: String,
        prompt: String? = nil,
        providerKind: ProviderKind? = nil
    ) -> Bool {
        let capped = AnswerCardExportLayout.cappedBodyText(text)
        let renderer = ImageRenderer(
            content: AnswerCardImage(
                providerName: providerName,
                model: model,
                text: capped,
                prompt: prompt,
                providerKind: providerKind,
                timestamp: Date()
            )
        )
        return copy(renderer)
    }

    /// 单轮 → 图片(Duo 双列网格各模型回答),复制到剪贴板。
    @discardableResult @MainActor
    static func copyTurnToClipboard(turn: Turn, mode: ConversationMode) -> Bool {
        let imgs = preloadImages(turn)
        let renderer = ImageRenderer(content:
            VStack(alignment: .leading, spacing: 14) {
                ShareTurnCard(turn: turn, mode: mode, preloadedImages: imgs)
                HStack {
                    Text("via Kown")
                        .font(.system(.caption2, design: .rounded).weight(.semibold))
                        .foregroundStyle(kShareInkSecondary)
                    Spacer(minLength: 0)
                    Text(mode.localizedDisplayName)
                        .font(.caption2)
                        .foregroundStyle(kShareInkSecondary.opacity(0.8))
                }
                .padding(.horizontal, 4)
            }
            .padding(22)
            .background(shareCanvasGradient)
            .environment(\.colorScheme, .light)
        )
        return copy(renderer)
    }

    /// 整会话 → 一张长图,复制到剪贴板。
    @discardableResult @MainActor
    static func copySessionToClipboard(conversation: Conversation) -> Bool {
        var map: [UUID: [PlatformImage]] = [:]
        for turn in conversation.turns {
            let imgs = preloadImages(turn)
            if !imgs.isEmpty { map[turn.id] = imgs }
        }
        let renderer = ImageRenderer(content: ShareSessionCard(conversation: conversation, preloaded: map))
        return copy(renderer)
    }

    /// 整会话 → 多页 PDF(矢量文字、全文不截断)。失败返回 nil。
    /// **按块分页**:会话头 + 每轮卡片 + 页脚各为一块,分页只发生在块之间(不切到行),
    /// 只有单块本身比整页还高时才按页切。块用 ImageRenderer 矢量画进 PDF 上下文。
    /// ImageRenderer 必须在主线程跑(SwiftUI 渲染不可挪后台),所以改成 `async` 并在**块之间 `Task.yield()`**:
    /// 让主线程在两块渲染之间喘口气、能响应点击/刷新进度,把原来一口气 3–5s 的卡死摊成可响应的逐块渲染。
    @MainActor
    static func sessionPDF(conversation: Conversation) async -> Data? {
        var map: [UUID: [PlatformImage]] = [:]
        for turn in conversation.turns {
            let imgs = preloadImages(turn)
            if !imgs.isEmpty { map[turn.id] = imgs }
        }

        var blocks: [AnyView] = [AnyView(pdfHeaderBlock(conversation))]
        for turn in conversation.turns {
            blocks.append(AnyView(ShareTurnCard(turn: turn, mode: conversation.mode,
                                                preloadedImages: map[turn.id] ?? [], capText: false)))
        }
        blocks.append(AnyView(pdfFooterBlock()))

        let pageW: CGFloat = 612, pageH: CGFloat = 792, margin: CGFloat = 28
        let contentW = pageW - margin * 2
        let contentH = pageH - margin * 2
        let gap: CGFloat = 10

        let pdfData = NSMutableData()
        guard let consumer = CGDataConsumer(data: pdfData as CFMutableData) else { return nil }
        var mediaBox = CGRect(x: 0, y: 0, width: pageW, height: pageH)
        guard let ctx = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { return nil }
        let canvas = CGColor(gray: 0.965, alpha: 1)

        func beginPage() {
            ctx.beginPDFPage(nil)
            ctx.setFillColor(canvas)
            ctx.fill(mediaBox)
        }

        beginPage()
        var top = margin   // 当前块顶距页顶的偏移

        for block in blocks {
            await Task.yield()   // 两块之间让出主线程,渲染本身仍在主线程(ImageRenderer 要求)
            let renderer = ImageRenderer(content: block)
            var size: CGSize = .zero
            renderer.render { s, _ in size = s }
            guard size.width > 1, size.height > 1 else { continue }
            let s = min(1, contentW / size.width)
            let dispH = size.height * s

            if dispH <= contentH {
                if top + dispH > pageH - margin {   // 放不下 → 翻页(块不被切)
                    ctx.endPDFPage(); beginPage(); top = margin
                }
                let ty = pageH - top - dispH
                renderer.render { _, draw in
                    ctx.saveGState()
                    ctx.translateBy(x: margin, y: ty)
                    ctx.scaleBy(x: s, y: s)
                    draw(ctx)
                    ctx.restoreGState()
                }
                top += dispH + gap
            } else {
                // 单块比整页还高 → 从新页起,按页切(仅此情况会切到行)。
                if top > margin { ctx.endPDFPage(); beginPage(); top = margin }
                let pages = Int(ceil(dispH / contentH))
                for i in 0..<pages {
                    if i > 0 { ctx.endPDFPage(); beginPage() }
                    let ty = (pageH - margin) + CGFloat(i) * contentH - dispH
                    renderer.render { _, draw in
                        ctx.saveGState()
                        ctx.clip(to: CGRect(x: margin, y: margin, width: contentW, height: contentH))
                        ctx.translateBy(x: margin, y: ty)
                        ctx.scaleBy(x: s, y: s)
                        draw(ctx)
                        ctx.restoreGState()
                    }
                }
                top = margin + (dispH - CGFloat(pages - 1) * contentH) + gap
            }
        }
        ctx.endPDFPage()
        ctx.closePDF()
        return pdfData as Data
    }

    /// PDF 首块:会话标题 + 模式 + 轮数。
    @MainActor
    private static func pdfHeaderBlock(_ conv: Conversation) -> some View {
        HStack(spacing: 11) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(conv.mode.kownTint)
                Image(systemName: conv.mode.symbol)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 38, height: 38)
            VStack(alignment: .leading, spacing: 3) {
                Text(conv.title.isEmpty ? "Kown 会话" : conv.title)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .foregroundStyle(kShareInkPrimary)
                    .lineLimit(2)
                Text("\(conv.mode.localizedDisplayName) · \(conv.turns.count) 轮")
                    .font(.caption)
                    .foregroundStyle(kShareInkSecondary)
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(width: 520, alignment: .leading)
        .environment(\.colorScheme, .light)
    }

    @MainActor
    private static func pdfFooterBlock() -> some View {
        Text("via Kown")
            .font(.caption2.weight(.medium))
            .foregroundStyle(kShareInkSecondary)
            .padding(12)
            .frame(width: 520, alignment: .leading)
            .environment(\.colorScheme, .light)
    }

    /// 同步预加载某轮的用户附图(ImageRenderer 同步渲染,不能依赖异步 .task)。
    @MainActor
    private static func preloadImages(_ turn: Turn) -> [PlatformImage] {
        (turn.images ?? []).compactMap { meta in
            let url = ConversationImageStore.url(for: meta.fileName)
            guard let data = ConversationImageStore.loadData(at: url) else { return nil }
            return PlatformImage(data: data)
        }
    }

    /// 把渲染结果以高 DPI 写进系统剪贴板（macOS 同时写入 PNG 数据与 NSImage，iOS 校验非空位图后写入 UIPasteboard）。
    @MainActor
    private static func copy<V: View>(_ renderer: ImageRenderer<V>) -> Bool {
        // 先量一遍内容点尺寸,据此挑高 DPI scale。整会话长图很高,固定倍率可能超过
        // CoreGraphics / Metal 的位图上限(~16384px)导致空白图;按安全像素预算自动封顶。
        var contentSize: CGSize = .zero
        renderer.render { size, _ in contentSize = size }
        guard contentSize.width > 1, contentSize.height > 1 else { return false }
        renderer.scale = AnswerCardExportLayout.renderScale(for: contentSize)

        #if os(macOS)
        guard let cg = renderer.cgImage else { return false }
        let nsImage = NSImage(cgImage: cg, size: contentSize)
        let pb = NSPasteboard.general
        pb.clearContents()
        let rep = NSBitmapImageRep(cgImage: cg)
        if let png = rep.representation(using: .png, properties: [:]) {
            let item = NSPasteboardItem()
            item.setData(png, forType: .png)
            if let tiff = nsImage.tiffRepresentation {
                item.setData(tiff, forType: .tiff)
            }
            if pb.writeObjects([item]) {
                return true
            }
        }
        return pb.writeObjects([nsImage])
        #else
        guard let ui = renderer.uiImage,
              ui.cgImage != nil,
              ui.size.width > 0,
              ui.size.height > 0 else { return false }
        UIPasteboard.general.image = ui
        return true
        #endif
    }
}
