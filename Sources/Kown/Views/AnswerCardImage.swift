import SwiftUI
import Textual
import CoreImage
import CoreImage.CIFilterBuiltins
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
typealias PlatformImage = NSImage
#else
import UIKit
typealias PlatformImage = UIImage
#endif

// MARK: - 社媒卡片与海报排布护栏（避头尾标点 / 极端长短文自适应 / 批量 3× 峰值内存预算）

/// 面向海报、轮播卡片与九宫格总结图的纯排版护栏：
/// 1. 中英混排标点避头尾（Word Joiner 防孤立句号/逗号落行首、防左括号悬行尾）与超长无空格英文/代码词元安全断行；
/// 2. 极端超长/超短文本动态字号衰减曲线；
/// 3. 批量 3× PNG 渲染的峰值像素预算与倍率收敛。
enum SocialTypographyGuard: Sendable {
    /// 行首禁止孤立出现的闭合/终止标点集合。
    private static let noLineStartPunctuation: Set<Character> = [
        "。", "，", "、", "！", "？", "；", "：", "）", "」", "』", "》", "】", "”", "’", "…",
        ".", ",", "!", "?", ";", ":", ")", "]"
    ]
    /// 行尾禁止孤立悬挂的开启标点集合。
    private static let noLineEndPunctuation: Set<Character> = [
        "（", "「", "『", "《", "【", "“", "‘", "("
    ]
    /// Word Joiner（U+2060）：在不引入可见空格的前提下禁止换行断开。
    static let wordJoiner: Character = "\u{2060}"
    /// Zero-Width Space（U+200B）：为超长连续英文/哈希词元提供隐形断行点，防止撑破窄卡。
    static let zeroWidthBreak: Character = "\u{200B}"

    /// 对中英混排展示文案施加标点避头尾与超长连续 ASCII 词元安全断行。
    static func applyCJKLineBreakPolish(_ raw: String, maxUnbrokenASCIIToken: Int = 22) -> String {
        guard !raw.isEmpty else { return raw }
        let limit = max(12, maxUnbrokenASCIIToken)
        let chars = Array(raw)
        var out = ""
        out.reserveCapacity(chars.count + chars.count / 8)
        var asciiRunLength = 0

        for idx in chars.indices {
            let ch = chars[idx]
            let prev: Character? = idx > 0 ? chars[idx - 1] : nil

            if noLineStartPunctuation.contains(ch), let prev, !prev.isWhitespace && !prev.isNewline && prev != wordJoiner {
                // 小数点（如 3.14）或相邻标点均通过 wordJoiner 绑定前字，避免行首孤立标点
                out.append(wordJoiner)
                out.append(ch)
                asciiRunLength = 0
                continue
            }

            if noLineEndPunctuation.contains(ch) {
                out.append(ch)
                if idx + 1 < chars.count, !chars[idx + 1].isWhitespace && !chars[idx + 1].isNewline {
                    out.append(wordJoiner)
                }
                asciiRunLength = 0
                continue
            }

            if ch.isASCII && !ch.isWhitespace && !ch.isNewline {
                asciiRunLength += 1
                if asciiRunLength > limit {
                    out.append(zeroWidthBreak)
                    asciiRunLength = 1
                }
            } else {
                asciiRunLength = 0
            }
            out.append(ch)
        }
        return out
    }

    /// 按文本长度在 `[minSize, base]` 之间平滑缩放字号，兼顾极短文本留白均衡与极端长文本防溢出。
    static func dynamicFontSize(
        base: CGFloat,
        minSize: CGFloat,
        textLength: Int,
        softThreshold: Int,
        hardThreshold: Int
    ) -> CGFloat {
        guard base > minSize, hardThreshold > softThreshold else { return min(base, max(minSize, base)) }
        if textLength <= softThreshold { return base }
        if textLength >= hardThreshold { return minSize }
        let ratio = CGFloat(textLength - softThreshold) / CGFloat(hardThreshold - softThreshold)
        return base - (base - minSize) * ratio
    }

    /// 计算批量 3× PNG 导出时的安全缩放倍率：常规 4～9 页严格保持 3.0×，极端大画布或超多页自动按总像素上限收敛防内存峰值飙升。
    static func safeBatchRenderScale(
        requestedScale: CGFloat,
        canvasPointSize: CGSize,
        slideCount: Int,
        maxPerSlidePixels: CGFloat = 16_000,
        maxSingleBitmapArea: CGFloat = 16_000_000
    ) -> CGFloat {
        let base = requestedScale.isFinite && requestedScale > 0 ? requestedScale : 3.0
        guard canvasPointSize.width > 0, canvasPointSize.height > 0 else { return base }
        let edgeScale = maxPerSlidePixels / max(canvasPointSize.width, canvasPointSize.height)
        let areaScale = sqrt(maxSingleBitmapArea / (canvasPointSize.width * canvasPointSize.height))
        // 超过 12 页超大套图时温和封顶单张倍率，控制后台峰值占用
        let countCap: CGFloat = slideCount > 12 ? 2.5 : base
        return max(1.0, min(base, min(countCap, min(edgeScale, areaScale))))
    }

    /// 为以代码块为主的回答提炼简洁中文代码摘要（避免海报/卡片把代码全部剥光变成空理由）。
    static func extractCodeBlockSummary(from raw: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: #"```([A-Za-z0-9_+#.-]*)\s*\n([\s\S]*?)```"#) else {
            return nil
        }
        let ns = raw as NSString
        let matches = regex.matches(in: raw, range: NSRange(location: 0, length: ns.length))
        guard let first = matches.first, first.numberOfRanges >= 3 else { return nil }
        let lang = ns.substring(with: first.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
        let code = ns.substring(with: first.range(at: 2))
        let nonEmptyLines = code
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        let langLabel = lang.isEmpty ? "代码" : "\(lang.uppercased()) 代码"
        if matches.count > 1 {
            return "提供了 \(matches.count) 段\(langLabel)示例（共 \(nonEmptyLines.count)+ 行）实现方案。"
        }
        return "提供了 \(nonEmptyLines.count) 行\(langLabel)核心实现示例。"
    }
}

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

    /// 长图里用户附图的最长边像素上限：长图内附图只以缩略尺寸展示，按 ImageIO 缩略降采样预加载，
    /// 避免多张 12MP 原图全尺寸解码后再被 ImageRenderer 二次缩放，拖慢甚至卡死主线程。
    static let sessionImageMaxPixelSize: Int = 1_024

    /// 整会话 → 一张长图,复制到剪贴板。
    /// 附图走 ImageIO 缩略降采样，渲染走单遍「测尺寸 + 绘制」，不再双遍全尺寸同步渲染。
    @discardableResult @MainActor
    static func copySessionToClipboard(conversation: Conversation) -> Bool {
        var map: [UUID: [PlatformImage]] = [:]
        for turn in conversation.turns {
            let imgs = preloadImages(turn, maxPixelSize: sessionImageMaxPixelSize)
            if !imgs.isEmpty { map[turn.id] = imgs }
        }
        let renderer = ImageRenderer(content: ShareSessionCard(conversation: conversation, preloaded: map))
        return copy(renderer)
    }

    /// 整会话长图的异步版本：附图在后台线程按 ImageIO 缩略降采样解码，每轮准备之间 `Task.yield()` 让出主线程，
    /// 长会话导出期间界面仍可滚动与响应点击；最终 ImageRenderer 仍按要求在主线程单遍渲染。
    @discardableResult @MainActor
    static func copySessionToClipboardAsync(conversation: Conversation) async -> Bool {
        var map: [UUID: [PlatformImage]] = [:]
        for turn in conversation.turns {
            let urls = (turn.images ?? []).map { ConversationImageStore.url(for: $0.fileName) }
            if !urls.isEmpty {
                let maxPixel = sessionImageMaxPixelSize
                let decoded: [CGImage] = await Task.detached(priority: .userInitiated) {
                    urls.compactMap { url in
                        guard let data = ConversationImageStore.loadData(at: url) else { return nil }
                        return AnswerImageExporter.downsampledCGImage(data: data, maxPixelSize: maxPixel)
                    }
                }.value
                let imgs = decoded.map(platformImage(from:))
                if !imgs.isEmpty { map[turn.id] = imgs }
            }
            await Task.yield()
        }
        let renderer = ImageRenderer(content: ShareSessionCard(conversation: conversation, preloaded: map))
        return copy(renderer)
    }

    /// ImageIO 缩略降采样解码：只解码到 `maxPixelSize` 最长边，并应用 EXIF 方向（线程安全，可在后台调用）。
    nonisolated static func downsampledCGImage(data: Data, maxPixelSize: Int) -> CGImage? {
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions) else { return nil }
        let thumbnailOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxPixelSize)
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbnailOptions as CFDictionary)
    }

    private static func platformImage(from cgImage: CGImage) -> PlatformImage {
        #if os(macOS)
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        #else
        return UIImage(cgImage: cgImage)
        #endif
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
    /// 传入 `maxPixelSize` 时走 ImageIO 缩略降采样，避免整会话长图把每张原图全尺寸解码。
    @MainActor
    private static func preloadImages(_ turn: Turn, maxPixelSize: Int? = nil) -> [PlatformImage] {
        (turn.images ?? []).compactMap { meta in
            let url = ConversationImageStore.url(for: meta.fileName)
            guard let data = ConversationImageStore.loadData(at: url) else { return nil }
            if let maxPixelSize, let cg = downsampledCGImage(data: data, maxPixelSize: maxPixelSize) {
                return platformImage(from: cg)
            }
            return PlatformImage(data: data)
        }
    }

    /// 单遍渲染：在同一次 `render` 回调里拿到内容点尺寸、按安全像素预算挑选倍率并直接绘制到位图，
    /// 取代「先量一遍尺寸、再整图渲染一遍」的双遍全尺寸同步渲染。
    @MainActor
    static func renderSinglePass<V: View>(_ renderer: ImageRenderer<V>) -> (image: CGImage, pointSize: CGSize, scale: CGFloat)? {
        var output: (image: CGImage, pointSize: CGSize, scale: CGFloat)?
        renderer.render { size, draw in
            guard size.width > 1, size.height > 1,
                  size.width.isFinite, size.height.isFinite else { return }
            let scale = AnswerCardExportLayout.renderScale(for: size)
            let pixelWidth = Int((size.width * scale).rounded(.up))
            let pixelHeight = Int((size.height * scale).rounded(.up))
            guard pixelWidth > 0, pixelHeight > 0,
                  let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
                  let context = CGContext(
                      data: nil,
                      width: pixelWidth,
                      height: pixelHeight,
                      bitsPerComponent: 8,
                      bytesPerRow: 0,
                      space: colorSpace,
                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
                  ) else { return }
            context.interpolationQuality = .high
            context.scaleBy(x: scale, y: scale)
            draw(context)
            if let image = context.makeImage() {
                output = (image, size, scale)
            }
        }
        return output
    }

    /// 把渲染结果以高 DPI 写进系统剪贴板（macOS 同时写入 PNG 数据与 NSImage，iOS 校验非空位图后写入 UIPasteboard）。
    @MainActor
    private static func copy<V: View>(_ renderer: ImageRenderer<V>) -> Bool {
        // 单遍渲染:同一次 render 回调内量内容点尺寸并据此挑高 DPI scale。整会话长图很高,固定倍率可能超过
        // CoreGraphics / Metal 的位图上限(~16384px)导致空白图;按安全像素预算自动封顶。
        guard let rendered = renderSinglePass(renderer) else { return false }
        let cg = rendered.image
        let contentSize = rendered.pointSize

        #if os(macOS)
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
        let ui = UIImage(cgImage: cg, scale: rendered.scale, orientation: .up)
        guard ui.size.width > 0, ui.size.height > 0 else { return false }
        UIPasteboard.general.image = ui
        return true
        #endif
    }
}

// MARK: - 一眼看结论 · 高清分享海报 (PosterGlance)

/// 「四个 AI，一眼看结论」分享海报官方视觉色板（1:1 复刻参考图配色）。
enum PosterGlancePalette {
    /// 外层皇家深海蓝画布 `#071B52`
    static let royalBlueCanvas = Color(red: 7.0 / 255.0, green: 27.0 / 255.0, blue: 82.0 / 255.0)
    /// 中央圆角黑色边框容器 `#0B101B`
    static let bezelBlack = Color(red: 11.0 / 255.0, green: 16.0 / 255.0, blue: 27.0 / 255.0)
    /// 黑框内部柔和浅灰白托底，令白卡与鹅黄卡边缘干净分明
    static let innerTraySurface = Color(red: 230.0 / 255.0, green: 234.0 / 255.0, blue: 242.0 / 255.0)
    /// 顶部琥珀金横幅 `#F7B519`
    static let amberBanner = Color(red: 247.0 / 255.0, green: 181.0 / 255.0, blue: 25.0 / 255.0)
    /// 多数派结论卡片清爽白底 `#F5F7FA`
    static let majorityCardFill = Color(red: 245.0 / 255.0, green: 247.0 / 255.0, blue: 250.0 / 255.0)
    /// 少数异议派暖鹅黄高亮底 `#FCE39C`
    static let dissentCardFill = Color(red: 252.0 / 255.0, green: 227.0 / 255.0, blue: 156.0 / 255.0)
    /// 底部深藏青问题栏 `#0D1B36`
    static let promptBarNavy = Color(red: 13.0 / 255.0, green: 27.0 / 255.0, blue: 54.0 / 255.0)
    /// 巨字结论主墨色（深午夜蓝）
    static let inkPrimary = Color(red: 8.0 / 255.0, green: 22.0 / 255.0, blue: 51.0 / 255.0)
    /// 精炼理由墨色
    static let inkSecondary = Color(red: 30.0 / 255.0, green: 43.0 / 255.0, blue: 69.0 / 255.0)
    /// 卡片左上角模型标签墨色
    static let inkMutedLabel = Color(red: 60.0 / 255.0, green: 74.0 / 255.0, blue: 102.0 / 255.0)
    /// 紧凑纯卡片版柔和背景底
    static let compactOuterCanvas = Color(red: 237.0 / 255.0, green: 241.0 / 255.0, blue: 247.0 / 255.0)
}

/// 海报呈现风格：深海蓝大标题海报版（1:1 参考图）或紧凑纯卡片版。
enum PosterGlanceStyle: String, CaseIterable, Identifiable, Sendable {
    case royalPoster
    case compactCard

    var id: String { rawValue }

    var title: String {
        switch self {
        case .royalPoster: return "深海蓝大标题海报版"
        case .compactCard: return "紧凑纯卡片版"
        }
    }

    var shortTitle: String {
        switch self {
        case .royalPoster: return "大标题海报"
        case .compactCard: return "紧凑纯卡片"
        }
    }

    var subtitle: String {
        switch self {
        case .royalPoster: return "1:1 深海蓝画布与醒目大标题"
        case .compactCard: return "仅保留中央黑框结论卡，适合直接贴图"
        }
    }
}

/// 卡片左上角模型标识切换：匿名代号（AI A / B / C / D）或真实模型名。
enum PosterGlanceLabelMode: String, CaseIterable, Identifiable, Sendable {
    case anonymous
    case realModel

    var id: String { rawValue }

    var title: String {
        switch self {
        case .anonymous: return "匿名代号"
        case .realModel: return "真实模型名"
        }
    }

    var subtitle: String {
        switch self {
        case .anonymous: return "AI A / B / C / D"
        case .realModel: return "GPT / Claude / Gemini / DeepSeek"
        }
    }
}

/// 结论立场极性，用于多数派与少数异议派聚类。
enum PosterGlanceStancePolarity: String, Hashable, Sendable {
    case negative
    case positive
    case conditional
    case neutral
    case error
}

/// 海报宫格中的单张 AI 结论卡片数据模型。
struct PosterGlanceCardItem: Identifiable, Equatable, Sendable {
    let id: String
    /// 匿名字母代号，例如 "A"、"B"、"C"、"D"。
    let anonymousLetter: String
    /// 精简后的真实模型展示名，例如 "GPT-4o"、"Claude"、"Gemini"、"DeepSeek"。
    let realDisplayName: String
    /// 完整原始模型标识。
    let rawModelName: String
    /// 卡片超大粗体核心结论词（如「不能」「能」「建议」「谨慎」）。
    var verdict: String
    /// 卡片内一句话精炼理由。
    var rationale: String
    /// true 表示少数异议派（暖鹅黄高亮 `#FCE39C`）；false 表示多数派（清爽白底 `#F5F7FA`）。
    var isDissenting: Bool
    /// 推断出的立场极性。
    var polarity: PosterGlanceStancePolarity
    /// 是否为报错响应。
    var hasError: Bool

    var anonymousLabel: String {
        "AI \(anonymousLetter)"
    }

    /// 卡片左上角展示标签。
    func headerLabel(for mode: PosterGlanceLabelMode) -> String {
        switch mode {
        case .anonymous:
            return anonymousLabel
        case .realModel:
            let trimmed = realDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? anonymousLabel : trimmed
        }
    }

    /// 琥珀金横幅中引用该模型时用的短称呼（如 `D` 或 `DeepSeek`）。
    func bannerSubjectName(for mode: PosterGlanceLabelMode) -> String {
        switch mode {
        case .anonymous:
            return anonymousLetter
        case .realModel:
            let trimmed = realDisplayName.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? anonymousLetter : trimmed
        }
    }
}

/// 海报渲染与导出选项。
struct PosterGlanceRenderOptions: Equatable, Sendable {
    var style: PosterGlanceStyle = .royalPoster
    var labelMode: PosterGlanceLabelMode = .anonymous
    var sanitizePII: Bool = ExportSanitizer.isDefaultEnabled
    var sanitizationOptions: ExportSanitizationOptions = .safeDefault
    var exportScale: CGFloat = PosterGlanceRenderer.defaultExportScale
    var skin: SocialPosterSkinID = SocialPosterSkinCatalog.defaultSkinID
    /// 可选社媒画幅比例；为 `nil` 时保持既有经典自然高度排版以 100% 兼容既有调用方。
    var aspectStyle: PosterGlanceAspectStyle? = nil
    /// 可选创作者个人 IP 署名角标与 CoreImage 分享二维码配置。
    var creatorSignature: SocialPosterCreatorSignature = .empty

    init(
        style: PosterGlanceStyle = .royalPoster,
        labelMode: PosterGlanceLabelMode = .anonymous,
        sanitizePII: Bool = ExportSanitizer.isDefaultEnabled,
        sanitizationOptions: ExportSanitizationOptions = .safeDefault,
        exportScale: CGFloat = PosterGlanceRenderer.defaultExportScale,
        skin: SocialPosterSkinID = SocialPosterSkinCatalog.defaultSkinID,
        aspectStyle: PosterGlanceAspectStyle? = nil,
        creatorSignature: SocialPosterCreatorSignature = .empty
    ) {
        self.style = style
        self.labelMode = labelMode
        self.sanitizePII = sanitizePII
        self.sanitizationOptions = sanitizationOptions
        self.exportScale = exportScale
        self.skin = skin
        self.aspectStyle = aspectStyle
        self.creatorSignature = creatorSignature
    }
}

/// 「一眼看结论」分享海报完整载荷，可由多模型 `Turn` 自动构建并支持用户在弹窗内逐项微调。
struct PosterGlancePayload: Equatable, Sendable {
    let turnID: UUID
    let mode: ConversationMode
    /// 顶部深海蓝画布左上角大标题（如「四个 AI，一眼看结论」）。
    var posterTitle: String
    /// 琥珀金横幅第一行汇总语（如「3 个说不能，D 说能」）。
    var bannerSummary: String
    /// 琥珀金横幅第二行分歧/焦点语（如「分歧：加热够不够」）。
    var bannerDivergence: String
    /// 琥珀金横幅右侧装饰/标识文案（默认「看对比」）。
    var bannerActionLabel: String
    /// 底部深藏青问题栏文本。
    var promptText: String
    /// 底部问题栏右侧白色胶囊徽章文案（默认「再问一次」）。
    var promptBadgeLabel: String
    /// 宫格内各模型结论卡。
    var cards: [PosterGlanceCardItem]
    /// 标记用户是否手动覆盖过顶部汇总语；未覆盖时切换匿名/实名会自动同步横幅称呼。
    var hasCustomBannerSummary: Bool

    init(
        turnID: UUID = UUID(),
        mode: ConversationMode = .council,
        posterTitle: String,
        bannerSummary: String,
        bannerDivergence: String,
        bannerActionLabel: String = "看对比",
        promptText: String,
        promptBadgeLabel: String = "再问一次",
        cards: [PosterGlanceCardItem],
        hasCustomBannerSummary: Bool = false
    ) {
        self.turnID = turnID
        self.mode = mode
        self.posterTitle = posterTitle
        self.bannerSummary = bannerSummary
        self.bannerDivergence = bannerDivergence
        self.bannerActionLabel = bannerActionLabel
        self.promptText = promptText
        self.promptBadgeLabel = promptBadgeLabel
        self.cards = cards
        self.hasCustomBannerSummary = hasCustomBannerSummary
    }

    /// 结合当前标签模式与 SafeShare 隐私脱敏开关，输出最终用于预览和导出的干净载荷与安全报告。
    func resolvedForDisplay(
        options: PosterGlanceRenderOptions
    ) -> (payload: PosterGlancePayload, report: ExportSanitizationReport) {
        var working = self
        if !working.hasCustomBannerSummary {
            working.bannerSummary = PosterGlanceBuilder.buildBannerSummary(
                cards: working.cards,
                labelMode: options.labelMode
            )
        }

        guard options.sanitizePII else {
            return (working, .bypassed)
        }

        var sanOpts = options.sanitizationOptions
        sanOpts.enabled = true
        var aggregate = ExportSanitizationReport.clean

        func clean(_ input: String) -> String {
            guard !input.isEmpty else { return input }
            let result = ExportSanitizer.sanitize(input, options: sanOpts)
            aggregate.merge(result.report)
            return result.text
        }

        working.posterTitle = clean(working.posterTitle)
        working.bannerSummary = clean(working.bannerSummary)
        working.bannerDivergence = clean(working.bannerDivergence)
        working.promptText = clean(working.promptText)
        working.cards = working.cards.map { card in
            var copy = card
            copy.verdict = clean(card.verdict)
            copy.rationale = clean(card.rationale)
            return copy
        }
        return (working, aggregate)
    }
}

/// 将多模型会话轮次转为「一眼看结论」海报载荷的纯函数构建器。
enum PosterGlanceBuilder {
    /// 支持「一眼看结论」分享海报的多模型模式。
    static func supportsGlancePoster(mode: ConversationMode) -> Bool {
        switch mode {
        case .council, .compare, .debate, .tournament:
            return true
        case .direct, .structured, .translate:
            return false
        }
    }

    /// 在当前会话中挑选最近一条适合生成多模型海报的轮次。
    static func latestEligibleTurn(in conversation: Conversation?) -> Turn? {
        guard let conversation, supportsGlancePoster(mode: conversation.mode) else { return nil }
        return conversation.turns.last(where: { turn in
            !resolvedPanelEntries(from: turn, mode: conversation.mode).isEmpty
        }) ?? conversation.turns.last
    }

    /// 根据参与模型数智能生成默认海报大标题。
    static func defaultPosterTitle(modelCount: Int) -> String {
        switch modelCount {
        case 4:
            return "四个 AI，一眼看结论"
        case 3:
            return "三大 AI，一眼看结论"
        case 2:
            return "双 AI 对决，一眼看结论"
        case let count where count >= 5:
            return "\(count) 个 AI，一眼看结论"
        default:
            return "AI 观点，一眼看结论"
        }
    }

    /// 将 ProviderConfig 精炼为适合海报卡左上角展示的简短真实模型名（如 GPT-4o / Claude / Gemini / DeepSeek）。
    static func conciseModelName(providerName: String, model: String) -> String {
        let p = providerName.trimmingCharacters(in: .whitespacesAndNewlines)
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let combined = "\(p) \(m)".lowercased()

        if combined.contains("deepseek") {
            return "DeepSeek"
        }
        if combined.contains("claude") || combined.contains("anthropic") {
            return "Claude"
        }
        if combined.contains("gemini") || combined.contains("google") {
            return "Gemini"
        }
        if combined.contains("gpt") || combined.contains("openai") || combined.contains("o3") || combined.contains("o4") {
            if let gptShort = extractShortGPTName(from: m) {
                return gptShort
            }
            return "GPT"
        }
        if combined.contains("kimi") || combined.contains("moonshot") {
            return "Kimi"
        }
        if combined.contains("qwen") || combined.contains("通义") {
            return "Qwen"
        }
        if combined.contains("glm") || combined.contains("智谱") {
            return "GLM"
        }
        if combined.contains("apple") || combined.contains("端侧") {
            return "Apple AI"
        }
        if !p.isEmpty {
            return String(p.prefix(14))
        }
        if !m.isEmpty {
            return String(m.prefix(14))
        }
        return "AI"
    }

    /// 从任意多模型 `Turn` 自动构建「一眼看结论」分享海报载荷。
    static func build(
        from turn: Turn,
        mode: ConversationMode,
        labelMode: PosterGlanceLabelMode = .anonymous
    ) -> PosterGlancePayload {
        let entries = resolvedPanelEntries(from: turn, mode: mode)
        var cards: [PosterGlanceCardItem] = entries.enumerated().map { idx, entry in
            let letter = anonymousLetter(for: idx)
            let extracted = extractVerdictAndRationale(from: entry.text, error: entry.error)
            return PosterGlanceCardItem(
                id: entry.id,
                anonymousLetter: letter,
                realDisplayName: conciseModelName(providerName: entry.config.displayName, model: entry.config.model),
                rawModelName: entry.config.model,
                verdict: extracted.verdict,
                rationale: extracted.rationale,
                isDissenting: false,
                polarity: extracted.polarity,
                hasError: entry.error != nil && entry.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            )
        }

        // 与对话内「一眼看结论」速览卡同源：优先复用 InlineGlanceBuilder 的极性、结论词与多数/少数派判定，
        // 彻底消除「速览卡写『不能』、点开海报却变成『看情况』」的自相矛盾；Debate 末轮文本与速览源不同，保留海报本地提炼。
        if !applyInlineGlanceVerdicts(from: turn, mode: mode, to: &cards) {
            markDissentingCards(&cards)
        }

        let title = defaultPosterTitle(modelCount: max(cards.count, 1))
        let summary = buildBannerSummary(cards: cards, labelMode: labelMode)
        let divergence = buildBannerDivergence(cards: cards, turn: turn)
        let promptClean = compactPromptText(turn.prompt)

        return PosterGlancePayload(
            turnID: turn.id,
            mode: mode,
            posterTitle: title,
            bannerSummary: summary,
            bannerDivergence: divergence,
            bannerActionLabel: "看对比",
            promptText: promptClean,
            promptBadgeLabel: "再问一次",
            cards: cards,
            hasCustomBannerSummary: false
        )
    }

    /// 把速览卡极性映射为海报极性。
    static func posterPolarity(from inline: InlineGlancePolarity) -> PosterGlanceStancePolarity {
        switch inline {
        case .affirmative: return .positive
        case .negative: return .negative
        case .cautious: return .conditional
        case .neutral: return .neutral
        }
    }

    /// 海报与速览卡同源的前提：非 Debate（或 Debate 无轮次数据）时，两者读取同一份 `turn.responses`。
    static func sharesInlineGlanceSource(turn: Turn, mode: ConversationMode) -> Bool {
        guard mode == .debate else { return true }
        return (turn.debateRounds ?? []).isEmpty
    }

    /// 用 `InlineGlanceBuilder` 的同源结论覆盖海报卡片的结论词 / 极性 / 少数派标记。成功覆盖返回 true。
    @discardableResult
    static func applyInlineGlanceVerdicts(
        from turn: Turn,
        mode: ConversationMode,
        to cards: inout [PosterGlanceCardItem]
    ) -> Bool {
        guard sharesInlineGlanceSource(turn: turn, mode: mode),
              let inline = InlineGlanceBuilder.build(turn: turn, maxPanels: mode == .compare ? 2 : nil) else {
            return false
        }
        let cellsByID = Dictionary(inline.cells.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        var matched = 0
        for idx in cards.indices {
            guard !cards[idx].hasError, let cell = cellsByID[cards[idx].id] else {
                cards[idx].isDissenting = false
                continue
            }
            cards[idx].verdict = cell.verdictWord
            cards[idx].polarity = posterPolarity(from: cell.polarity)
            cards[idx].isDissenting = cell.isMinority
            matched += 1
        }
        return matched == inline.cells.count
    }

    /// 从单条回答原文中提炼超大结论词、精炼一句话理由以及立场极性。
    static func extractVerdictAndRationale(
        from rawText: String,
        error: String?
    ) -> (verdict: String, rationale: String, polarity: PosterGlanceStancePolarity) {
        let cleaned = stripMarkdown(rawText)
        if cleaned.isEmpty {
            if let error, !error.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let diag = ResponseCardMetrics.diagnoseError(error)
                return ("异常", diag.title, .error)
            }
            return ("无结论", "该模型暂未返回有效回答。", .neutral)
        }

        let head = String(cleaned.prefix(96))
        let (verdict, polarity) = inferVerdict(head: head, fullText: cleaned)
        let rationale = extractConciseRationale(from: cleaned, verdict: verdict)
        return (verdict, rationale, polarity)
    }

    /// 根据各卡片多数/少数派分布，生成顶部琥珀金横幅第一行汇总语（如「3 个说不能，D 说能」）。
    static func buildBannerSummary(
        cards: [PosterGlanceCardItem],
        labelMode: PosterGlanceLabelMode
    ) -> String {
        let valid = cards.filter { !$0.hasError }
        guard !valid.isEmpty else { return "暂无有效结论" }
        if valid.count == 1 {
            let only = valid[0]
            return "\(only.bannerSubjectName(for: labelMode)) 说\(only.verdict)"
        }

        let dissenters = valid.filter(\.isDissenting)
        let majority = valid.filter { !$0.isDissenting }
        let stanceCards = valid.filter { $0.polarity != .neutral }

        // 开放题 / 代码题：全部无明确立场，与速览卡一致改称「方案速览」，不再硬凑「一致」。
        if stanceCards.isEmpty {
            return "\(valid.count) 个 AI 方案速览"
        }

        if dissenters.isEmpty || majority.isEmpty {
            let neutralCount = valid.count - stanceCards.count
            if neutralCount > 0 {
                return "\(stanceCards.count) 个说\(representativeVerdict(of: stanceCards))，\(neutralCount) 个未明确表态"
            }
            let leadVerdict = representativeVerdict(of: valid)
            return "\(valid.count) 个一致：\(leadVerdict)"
        }

        let majVerdict = representativeVerdict(of: majority)
        if majority.count == 1 && dissenters.count == 1 {
            let left = majority[0]
            let right = dissenters[0]
            return "\(left.bannerSubjectName(for: labelMode)) 说\(left.verdict)，\(right.bannerSubjectName(for: labelMode)) 说\(right.verdict)"
        }

        if dissenters.count == 1 {
            let dissenter = dissenters[0]
            return "\(majority.count) 个说\(majVerdict)，\(dissenter.bannerSubjectName(for: labelMode)) 说\(dissenter.verdict)"
        }

        let disVerdict = representativeVerdict(of: dissenters)
        if majority.count == dissenters.count {
            return "\(majority.count) 个说\(majVerdict)，\(dissenters.count) 个说\(disVerdict)"
        }
        let disNames = dissenters.map { $0.bannerSubjectName(for: labelMode) }.joined(separator: "/")
        return "\(majority.count) 个说\(majVerdict)，\(disNames) 说\(disVerdict)"
    }

    /// 生成琥珀金横幅第二行分歧/焦点语（如「分歧：加热够不够」）。
    static func buildBannerDivergence(cards: [PosterGlanceCardItem], turn: Turn) -> String {
        let hasDissent = cards.contains(where: \.isDissenting)

        if let point = turn.consensusAnalysis?.disagreementPoints?.first?.point,
           let concise = compactBannerClause(point, maxChars: 18) {
            return "分歧：\(concise)"
        }
        if let rawDisagreement = turn.consensusAnalysis?.disagreements.first,
           let concise = compactBannerClause(rawDisagreement, maxChars: 18) {
            return "分歧：\(concise)"
        }

        if hasDissent {
            let combinedRationales = cards.map(\.rationale).joined(separator: " ")
            if let focusedTopic = inferDivergenceTopic(from: combinedRationales, prompt: turn.prompt) {
                return "分歧：\(focusedTopic)"
            }
            if let verdictRationale = turn.compareVerdict?.rationale ?? turn.councilVotes?.rationale,
               let concise = compactBannerClause(verdictRationale, maxChars: 16) {
                return "分歧：\(concise)"
            }
            return "分歧：核心判断条件不同"
        }

        if let agreement = turn.consensusAnalysis?.agreements.first,
           let concise = compactBannerClause(agreement, maxChars: 18) {
            return "共识：\(concise)"
        }
        if let verdictRationale = turn.compareVerdict?.rationale ?? turn.councilVotes?.rationale,
           let concise = compactBannerClause(verdictRationale, maxChars: 16) {
            return "焦点：\(concise)"
        }
        let valid = cards.filter { !$0.hasError }
        if !valid.isEmpty, valid.allSatisfy({ $0.polarity == .neutral }) {
            return "多模型方案速览 · 点看对比"
        }
        return "共识：各模型核心判断一致"
    }

    // MARK: - 内部解析辅助

    private struct PanelEntry {
        let id: String
        let config: ProviderConfig
        let text: String
        let error: String?
    }

    private static func resolvedPanelEntries(from turn: Turn, mode: ConversationMode) -> [PanelEntry] {
        if mode == .debate, let rounds = turn.debateRounds, let lastRound = rounds.sorted(by: { $0.index < $1.index }).last {
            let order = lastRound.panelOrder.isEmpty ? turn.panelOrder : lastRound.panelOrder
            let configs = order.compactMap { turn.providerSnapshot[$0] }
            if !configs.isEmpty {
                return configs.map { cfg in
                    let key = cfg.id.uuidString
                    let text = lastRound.responses[key] ?? turn.responses[key] ?? ""
                    let error = lastRound.errors[key] ?? turn.errors[key]
                    return PanelEntry(id: key, config: cfg, text: text, error: error)
                }
            }
        }

        let ordered = mode == .compare ? Array(turn.orderedPanelConfigs.prefix(2)) : turn.orderedPanelConfigs
        if !ordered.isEmpty {
            return ordered.map { cfg in
                let key = cfg.id.uuidString
                return PanelEntry(id: key, config: cfg, text: turn.responses[key] ?? "", error: turn.errors[key])
            }
        }

        // 兜底：若 panelOrder 为空但 responses 非空，从 snapshot/responses 稳定排序构建
        let keys = Array(Set(turn.responses.keys).union(turn.errors.keys)).sorted()
        return keys.map { key in
            let cfg = turn.providerSnapshot[key] ?? ProviderConfig(
                displayName: "AI",
                kind: .openAICompatible,
                model: key
            )
            return PanelEntry(id: key, config: cfg, text: turn.responses[key] ?? "", error: turn.errors[key])
        }
    }

    private static func anonymousLetter(for index: Int) -> String {
        let letters = ["A", "B", "C", "D", "E", "F", "G", "H"]
        if index < letters.count {
            return letters[index]
        }
        return "\(index + 1)"
    }

    private static func extractShortGPTName(from model: String) -> String? {
        let lower = model.lowercased()
        if lower.contains("gpt-5") { return "GPT-5" }
        if lower.contains("gpt-4.1") { return "GPT-4.1" }
        if lower.contains("gpt-4o") { return "GPT-4o" }
        if lower.contains("gpt-4") { return "GPT-4" }
        if lower.contains("o4-mini") { return "o4-mini" }
        if lower.contains("o3") { return "o3" }
        return nil
    }

    private static func stripMarkdown(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")
        let codeSummary = SocialTypographyGuard.extractCodeBlockSummary(from: text)
        // 去掉 fenced code blocks 避免代码噪声污染结论词
        text = text.replacingOccurrences(
            of: "```[\\s\\S]*?```",
            with: " ",
            options: .regularExpression
        )
        // 先转换表格与清洗 HTML/LaTeX/脚注，彻底杜绝 |---|、$...$、<!-- --> 裸露在海报卡片上
        text = SocialTextSanitizer.convertMarkdownTables(text, bulletPrefix: "")
        text = SocialTextSanitizer.cleanInlineForCard(text, preserveURLs: false)
        // 去掉常见列表序号前缀
        text = text.replacingOccurrences(
            of: #"(?m)^\s{0,3}(?:[-*•>]+\s+|\d+\.\s+)"#,
            with: "",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: "\\s+",
            with: " ",
            options: .regularExpression
        )
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty, let codeSummary {
            return codeSummary
        }
        return trimmed
    }

    private static func inferVerdict(
        head: String,
        fullText: String
    ) -> (verdict: String, polarity: PosterGlanceStancePolarity) {
        // 先剥离「结论：」「直接说结论：」等引导词
        let strippedHead = head.replacingOccurrences(
            of: "^(直接说结论|结论|判断|总结|简短回答|回答|建议)[：:，,\\s]*",
            with: "",
            options: .regularExpression
        )
        let lowerHead = strippedHead.lowercased()

        // 1. 强否定模式（优先于肯定匹配，避免「不能」被匹配成「能」）
        let negativeRules: [(pattern: String, verdict: String)] = [
            ("不能吃|不能用|不能|不可以|不可吃|别吃|不要吃|千万别|绝对不要", "不能"),
            ("不建议|不推荐|不值得|不划算|没必要|不适合|不赞成", "不建议"),
            ("不可行|行不通|做不到|不安全|有危险|高风险|不靠谱", "不行"),
            ("反对|否决|拒绝|不是|不对|不对劲|不成立", "反对"),
            ("\\b(do not|don't|cannot|can't|unsafe|not safe|no\\b|not recommended|avoid)\\b", "不能")
        ]
        for rule in negativeRules {
            if lowerHead.range(of: rule.pattern, options: .regularExpression) != nil {
                return (rule.verdict, .negative)
            }
        }

        // 2. 条件 / 谨慎模式
        let conditionalRules: [(pattern: String, verdict: String)] = [
            ("视情况|分情况|看情况|取决于|不一定|未必|因人而异", "视情况"),
            ("谨慎|小心|有风险|需注意|需要权衡|权衡", "谨慎"),
            ("\\b(depends|it depends|caution|careful|conditional)\\b", "视情况")
        ]
        for rule in conditionalRules {
            if lowerHead.range(of: rule.pattern, options: .regularExpression) != nil {
                return (rule.verdict, .conditional)
            }
        }

        // 3. 强肯定模式
        let positiveRules: [(pattern: String, verdict: String)] = [
            ("能吃|可以吃|彻底加热就行|彻底加热即可|完全可以|可以|能行|没问题|安全|可行|行得通", "能"),
            ("强烈推荐|值得买|值得|推荐|建议|支持|赞成|优先选|首选", "推荐"),
            ("是的|对的|正确|成立|有必要", "是的"),
            ("\\b(yes\\b|safe to|recommended|go ahead|worth it|feasible)\\b", "可以")
        ]
        for rule in positiveRules {
            if lowerHead.range(of: rule.pattern, options: .regularExpression) != nil {
                return (rule.verdict, .positive)
            }
        }

        // 4. 若首句非常简短（2-5 字独立结论），直接作为结论词
        let firstClause = firstClauseText(strippedHead)
        if firstClause.count >= 2 && firstClause.count <= 4 {
            return (firstClause, .neutral)
        }

        // 5. 二次扫描全文（前 220 字）捕捉靠后亮出的结论
        let wider = String(fullText.prefix(220)).lowercased()
        for rule in negativeRules {
            if wider.range(of: rule.pattern, options: .regularExpression) != nil {
                return (rule.verdict, .negative)
            }
        }
        for rule in positiveRules {
            if wider.range(of: rule.pattern, options: .regularExpression) != nil {
                return (rule.verdict, .positive)
            }
        }

        // 6. 最终中性提炼（如技术对比/架构选型）
        if !firstClause.isEmpty {
            let short = String(firstClause.prefix(4))
            return (short, .neutral)
        }
        return ("观点", .neutral)
    }

    private static func firstClauseText(_ text: String) -> String {
        let separators = CharacterSet(charactersIn: "。！？!?，,；;：\n")
        let parts = text.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return parts.first ?? ""
    }

    private static func extractConciseRationale(from cleaned: String, verdict: String) -> String {
        var text = cleaned.replacingOccurrences(
            of: "^(直接说结论|结论|判断|总结|简短回答|回答)[：:，,\\s]*",
            with: "",
            options: .regularExpression
        )
        // 如果开头就是「不能，」「不能。」「能，」「推荐：」，去掉重复结论词让理由更精炼
        let escapedVerdict = NSRegularExpression.escapedPattern(for: verdict)
        text = text.replacingOccurrences(
            of: "^\(escapedVerdict)(吃|用|的|哦|啊)?[，,。！!：:\\s]+",
            with: "",
            options: .regularExpression
        )
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if text.isEmpty {
            text = cleaned
        }

        // 取第一个完整短句（保留句末标点）
        let sentenceEnders: Set<Character> = ["。", "！", "？", "!", "?"]
        var collected = ""
        for ch in text {
            collected.append(ch)
            if sentenceEnders.contains(ch) && collected.count >= 6 {
                break
            }
            if collected.count >= 30 {
                break
            }
        }
        var trimmed = collected.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count > 30 {
            trimmed = String(trimmed.prefix(29)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
        } else if !trimmed.isEmpty,
                  let last = trimmed.last,
                  !sentenceEnders.contains(last),
                  last != "…" {
            trimmed.append("。")
        }
        return trimmed.isEmpty ? "详见完整回答对比。" : trimmed
    }

    private static func markDissentingCards(_ cards: inout [PosterGlanceCardItem]) {
        let validIndices = cards.indices.filter { !cards[$0].hasError }
        guard validIndices.count >= 2 else { return }

        // 只按明确立场（肯定 / 否定 / 条件）分组；中性回答（开放题 / 代码题）不参与分歧，与速览卡规则一致。
        func bucketKey(for card: PosterGlanceCardItem) -> String? {
            switch card.polarity {
            case .negative, .positive, .conditional:
                return card.polarity.rawValue
            case .neutral, .error:
                return nil
            }
        }

        var groups: [String: [Int]] = [:]
        var groupOrder: [String] = []
        for idx in validIndices {
            guard let key = bucketKey(for: cards[idx]) else { continue }
            if groups[key] == nil {
                groupOrder.append(key)
            }
            groups[key, default: []].append(idx)
        }

        // 所有模型一致 → 无异议高亮
        guard groups.count >= 2 else { return }

        // 找出人数最多的多数派（平票时保留最先出现的一派为主流，另一派高亮以突出分歧）
        let majorityKey = groupOrder.max { lhs, rhs in
            let lc = groups[lhs]?.count ?? 0
            let rc = groups[rhs]?.count ?? 0
            if lc != rc { return lc < rc }
            // 平票时让较早出现的胜出（max 返回后者为大，故 lhs 更早则不认为 lhs < rhs）
            return false
        }

        for idx in validIndices {
            guard let key = bucketKey(for: cards[idx]) else { continue }
            cards[idx].isDissenting = (key != majorityKey)
        }
    }

    private static func representativeVerdict(of cards: [PosterGlanceCardItem]) -> String {
        var counts: [String: Int] = [:]
        var order: [String] = []
        for card in cards {
            let v = card.verdict.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !v.isEmpty else { continue }
            if counts[v] == nil { order.append(v) }
            counts[v, default: 0] += 1
        }
        return order.max { lhs, rhs in
            let lc = counts[lhs] ?? 0
            let rc = counts[rhs] ?? 0
            return lc < rc
        } ?? (cards.first?.verdict ?? "不同")
    }

    private static func inferDivergenceTopic(from rationales: String, prompt: String) -> String? {
        let combined = "\(rationales) \(prompt)"
        let topicKeywords: [(pattern: String, topic: String)] = [
            ("加热|复热|微波|热透|毒素", "加热够不够"),
            ("性能|并发|吞吐|延迟|速度", "性能与扩展性"),
            ("成本|价格|预算|划算|贵|便宜", "成本与性价比"),
            ("安全|隐私|风险|合规|漏洞", "安全与风险边界"),
            ("维护|复杂度|上手|学习曲线|生态", "复杂度与维护成本"),
            ("时间|工期|效率|周期", "时间成本权衡"),
            ("体验|手感|续航|屏幕|便携", "体验优先级不同")
        ]
        for item in topicKeywords {
            if combined.range(of: item.pattern, options: .regularExpression) != nil {
                return item.topic
            }
        }
        return nil
    }

    private static func compactBannerClause(_ raw: String, maxChars: Int) -> String? {
        let cleaned = stripMarkdown(raw)
            .replacingOccurrences(of: "^(分歧|共识|核心分歧|焦点)[：:、\\s]*", with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        if cleaned.count <= maxChars {
            return cleaned
        }
        return String(cleaned.prefix(maxChars - 1)) + "…"
    }

    private static func compactPromptText(_ raw: String) -> String {
        let singleLine = raw
            .replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return "多模型结论速览" }
        if singleLine.count <= 48 {
            return singleLine
        }
        return String(singleLine.prefix(47)) + "…"
    }
}

// MARK: - CoreImage 原生高清矢量感二维码生成器

/// 基于 `CIFilter.qrCodeGenerator()` 的离线高清二维码生成器，采用最近邻整数倍率放大保证 3× 导出锐利无模糊。
enum PosterGlanceQRCodeGenerator {
    static func makeQRCodeCGImage(
        content: String,
        targetPixelSize: Int = 240,
        foreground: SocialPosterRGB = SocialPosterRGB(hex: 0x081633),
        background: SocialPosterRGB = SocialPosterRGB(hex: 0xFFFFFF)
    ) -> CGImage? {
        let trimmed = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let messageData = trimmed.data(using: .utf8) else {
            return nil
        }

        let qrFilter = CIFilter.qrCodeGenerator()
        qrFilter.message = messageData
        qrFilter.correctionLevel = "M"

        guard let rawQR = qrFilter.outputImage,
              rawQR.extent.width > 0,
              rawQR.extent.height > 0 else {
            return nil
        }

        let colorFilter = CIFilter.falseColor()
        colorFilter.inputImage = rawQR
        colorFilter.color0 = CIColor(
            red: foreground.red,
            green: foreground.green,
            blue: foreground.blue,
            alpha: 1.0
        )
        colorFilter.color1 = CIColor(
            red: background.red,
            green: background.green,
            blue: background.blue,
            alpha: 1.0
        )

        guard let colored = colorFilter.outputImage else { return nil }
        let clampedTarget = max(64, targetPixelSize)
        let integerScale = max(1, Int(ceil(Double(clampedTarget) / Double(colored.extent.width))))
        let transform = CGAffineTransform(scaleX: CGFloat(integerScale), y: CGFloat(integerScale))
        let crispScaled = colored
            .samplingNearest()
            .transformed(by: transform)

        let ciContext = CIContext(options: [.useSoftwareRenderer: false])
        return ciContext.createCGImage(crispScaled, from: crispScaled.extent)
    }

    static func makeSwiftUIImage(
        content: String,
        targetPixelSize: Int = 240,
        foreground: SocialPosterRGB = SocialPosterRGB(hex: 0x081633),
        background: SocialPosterRGB = SocialPosterRGB(hex: 0xFFFFFF)
    ) -> Image? {
        guard let cgImage = makeQRCodeCGImage(
            content: content,
            targetPixelSize: targetPixelSize,
            foreground: foreground,
            background: background
        ) else {
            return nil
        }
        return Image(decorative: cgImage, scale: 1.0, orientation: .up)
    }
}

// MARK: - 1:1 海报画布渲染视图 (PosterGlanceCanvasView)

/// 1:1 复刻参考图构图的「一眼看结论」分享海报画布（供实时预览与 `ImageRenderer` 3× 导出共用）。
struct PosterGlanceCanvasView: View {
    let payload: PosterGlancePayload
    let options: PosterGlanceRenderOptions

    private var skin: SocialPosterSkinTokens {
        SocialPosterSkinCatalog.tokens(for: options.skin)
    }

    private var canvasWidth: CGFloat {
        if let aspect = options.aspectStyle {
            return aspect.canvasPointSize.width
        }
        return options.style == .royalPoster
            ? PosterGlanceRenderer.posterCanvasWidth
            : PosterGlanceRenderer.compactCanvasWidth
    }

    private var gridColumns: Int {
        payload.cards.count <= 1 ? 1 : 2
    }

    private var cardRows: [[PosterGlanceCardItem]] {
        AnswerCardExportLayout.chunkedRows(payload.cards, columns: gridColumns)
    }

    var body: some View {
        Group {
            if let aspect = options.aspectStyle {
                aspectFramedBody(aspect: aspect)
            } else {
                switch options.style {
                case .royalPoster:
                    royalPosterBody
                case .compactCard:
                    compactCardBody
                }
            }
        }
        .environment(\.colorScheme, .light)
        .kownEraseToAnyView()
    }

    // MARK: - 全社媒画幅自适应排版 (1:1 / 3:4 / 9:16 / 16:9)

    private func aspectFramedBody(aspect: PosterGlanceAspectStyle) -> some View {
        let isCompact = (options.style == .compactCard)
        let hasCreatorFooter = options.creatorSignature.shouldRenderCreatorBar
        let metrics = PosterGlanceCanvasMetrics.resolve(
            aspect: aspect,
            isCompactStyle: isCompact,
            cardCount: payload.cards.count,
            hasCreatorFooter: hasCreatorFooter
        )
        return Group {
            switch aspect {
            case .landscape16x9:
                if isCompact {
                    landscapeStripCompactBody(metrics: metrics)
                } else {
                    landscapeDualZoneBody(metrics: metrics)
                }
            case .story9x16:
                storyVerticalImpactBody(metrics: metrics, isCompact: isCompact)
            case .square1x1, .portrait3x4:
                verticalAspectPosterBody(aspect: aspect, metrics: metrics, isCompact: isCompact)
            }
        }
        .frame(width: metrics.canvasSize.width, height: metrics.canvasSize.height)
        .clipped()
        .kownEraseToAnyView()
    }

    /// 1:1 社交方图 & 3:4 小红书封面自适应竖版布局。
    private func verticalAspectPosterBody(
        aspect: PosterGlanceAspectStyle,
        metrics: PosterGlanceCanvasMetrics,
        isCompact: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
            if !isCompact {
                aspectTitleHeader(aspect: aspect, metrics: metrics, showEyebrow: aspect == .portrait3x4)
            }

            adaptiveBezelContainer(metrics: metrics, includeBanner: true, includePromptBar: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if options.creatorSignature.shouldRenderCreatorBar {
                creatorSignatureBar(compact: aspect == .square1x1)
            }
        }
        .padding(.horizontal, metrics.outerPaddingHorizontal)
        .padding(.top, metrics.outerPaddingTop)
        .padding(.bottom, metrics.outerPaddingBottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .kownEraseToAnyView()
        .background(isCompact ? AnyView(skin.compactOuterCanvas.color) : AnyView(posterBackdrop))
        .kownEraseToAnyView()
    }

    /// 9:16 抖音 / IG Story 大留白高冲击竖屏布局。
    private func storyVerticalImpactBody(
        metrics: PosterGlanceCanvasMetrics,
        isCompact: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: metrics.sectionSpacing) {
            if !isCompact {
                VStack(alignment: .leading, spacing: 7) {
                    storyEyebrowPill
                    Text(payload.posterTitle.isEmpty ? "四个 AI，一眼看结论" : payload.posterTitle)
                        .font(.system(size: metrics.titleFontSize, weight: .heavy, design: .rounded))
                        .foregroundStyle(skin.titleInk.color)
                        .lineLimit(2)
                        .minimumScaleFactor(0.72)
                    RoundedRectangle(cornerRadius: 2, style: .continuous)
                        .fill(skin.bannerGradient)
                        .frame(width: 44, height: 3.5)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .kownEraseToAnyView()
            }

            adaptiveBezelContainer(metrics: metrics, includeBanner: true, includePromptBar: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if options.creatorSignature.shouldRenderCreatorBar {
                creatorSignatureBar(compact: false)
            } else {
                storyBrandFooter
            }
        }
        .padding(.horizontal, metrics.outerPaddingHorizontal)
        .padding(.top, metrics.outerPaddingTop)
        .padding(.bottom, metrics.outerPaddingBottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .kownEraseToAnyView()
        .background(isCompact ? AnyView(skin.compactOuterCanvas.color) : AnyView(posterBackdrop))
        .kownEraseToAnyView()
    }

    /// 16:9 X / B站 / 公众号横版头图双区排版：左侧大标题+分歧横幅+提问，右侧 2×2 巨字结论卡。
    private func landscapeDualZoneBody(metrics: PosterGlanceCanvasMetrics) -> some View {
        let hasCreator = options.creatorSignature.shouldRenderCreatorBar
        return HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: hasCreator ? 6 : 8) {
                if !hasCreator {
                    storyEyebrowPill
                }

                Text(payload.posterTitle.isEmpty ? "四个 AI，一眼看结论" : payload.posterTitle)
                    .font(.system(size: metrics.titleFontSize, weight: .heavy, design: .rounded))
                    .foregroundStyle(skin.titleInk.color)
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                    .fixedSize(horizontal: false, vertical: true)

                adaptiveSummaryBanner(metrics: metrics, showActionLabel: false)

                adaptivePromptBar(metrics: metrics, showBadge: false)

                Spacer(minLength: 2)

                if hasCreator {
                    creatorSignatureBar(compact: true)
                } else {
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(skin.bannerFill.color)
                        Text("Kown · Multi-AI Verdict")
                            .font(.system(size: 9.5, weight: .semibold, design: .rounded))
                            .foregroundStyle(skin.subtitleInk.color)
                    }
                }
            }
            .frame(
                width: min(184, max(144, ((metrics.canvasSize.width - metrics.outerPaddingHorizontal * 2) * 0.30).rounded())),
                alignment: .topLeading
            )
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .kownEraseToAnyView()

            adaptiveBezelContainer(metrics: metrics, includeBanner: false, includePromptBar: false)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(.horizontal, metrics.outerPaddingHorizontal)
        .padding(.top, metrics.outerPaddingTop)
        .padding(.bottom, metrics.outerPaddingBottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        .kownEraseToAnyView()
        .background(posterBackdrop)
        .kownEraseToAnyView()
    }

    /// 16:9 紧凑纯卡片版：1×4 横向卡片带 + 顶部汇总横幅 + 底部提问栏。
    private func landscapeStripCompactBody(metrics: PosterGlanceCanvasMetrics) -> some View {
        VStack(spacing: 6) {
            adaptiveBezelContainer(metrics: metrics, includeBanner: true, includePromptBar: true)
                .frame(maxWidth: .infinity, maxHeight: .infinity)

            if options.creatorSignature.shouldRenderCreatorBar {
                creatorSignatureBar(compact: true)
            }
        }
        .padding(.horizontal, metrics.outerPaddingHorizontal)
        .padding(.top, metrics.outerPaddingTop)
        .padding(.bottom, metrics.outerPaddingBottom)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(skin.compactOuterCanvas.color)
        .kownEraseToAnyView()
    }

    private func aspectTitleHeader(
        aspect: PosterGlanceAspectStyle,
        metrics: PosterGlanceCanvasMetrics,
        showEyebrow: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: showEyebrow ? 4 : 0) {
            if showEyebrow {
                HStack(spacing: 6) {
                    Text(payload.mode.localizedDisplayName)
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .foregroundStyle(skin.bannerInkPrimary.color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(skin.bannerFill.color, in: Capsule())
                    Text(skin.name)
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(skin.subtitleInk.color)
                    Spacer(minLength: 0)
                    Text(aspect.ratioLabel)
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(skin.subtitleInk.color.opacity(0.85))
                }
            }

            Text(payload.posterTitle.isEmpty ? "四个 AI，一眼看结论" : payload.posterTitle)
                .font(.system(size: metrics.titleFontSize, weight: .heavy, design: .rounded))
                .foregroundStyle(skin.titleInk.color)
                .lineLimit(2)
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .fixedSize(horizontal: false, vertical: true)
        .kownEraseToAnyView()
    }

    private var storyEyebrowPill: some View {
        HStack(spacing: 5) {
            Circle()
                .fill(skin.bannerFill.color)
                .frame(width: 6, height: 6)
            Text("\(payload.mode.localizedDisplayName) · 一眼看结论")
                .font(.system(size: 9.5, weight: .bold, design: .rounded))
                .foregroundStyle(skin.subtitleInk.color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3.5)
        .background(skin.titleInk.color.opacity(0.10), in: Capsule())
        .kownEraseToAnyView()
    }

    private var storyBrandFooter: some View {
        HStack(spacing: 6) {
            Image(systemName: "sparkles")
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(skin.bannerFill.color)
            Text("Kown · 多模型一眼看结论")
                .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                .foregroundStyle(skin.subtitleInk.color)
            Spacer(minLength: 0)
            Text(skin.shortName)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(skin.subtitleInk.color.opacity(0.8))
        }
        .padding(.horizontal, 4)
        .fixedSize(horizontal: false, vertical: true)
        .kownEraseToAnyView()
    }

    private func adaptiveBezelContainer(
        metrics: PosterGlanceCanvasMetrics,
        includeBanner: Bool,
        includePromptBar: Bool
    ) -> some View {
        let rows = AnswerCardExportLayout.chunkedRows(payload.cards, columns: metrics.gridColumns)
        return VStack(spacing: metrics.cardSpacing) {
            if includeBanner {
                adaptiveSummaryBanner(metrics: metrics, showActionLabel: true)
            }

            VStack(spacing: metrics.cardSpacing) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(alignment: .top, spacing: metrics.cardSpacing) {
                        ForEach(row) { card in
                            adaptiveVerdictTile(card, metrics: metrics)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .kownEraseToAnyView()

            if includePromptBar {
                adaptivePromptBar(metrics: metrics, showBadge: true)
            }
        }
        .padding(metrics.bezelInnerPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            skin.innerTraySurface.color,
            in: RoundedRectangle(cornerRadius: metrics.innerTrayCornerRadius, style: .continuous)
        )
        .kownEraseToAnyView()
        .padding(metrics.bezelOuterPadding)
        .background(
            skin.bezelFill.color,
            in: RoundedRectangle(cornerRadius: metrics.bezelCornerRadius, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: metrics.bezelCornerRadius, style: .continuous)
                .strokeBorder(skin.bezelBorder.color, lineWidth: 1.1)
        }
        .shadow(color: Color.black.opacity(skin.isDarkCanvas ? 0.30 : 0.16), radius: 14, x: 0, y: 8)
        .kownEraseToAnyView()
    }

    private func adaptiveSummaryBanner(
        metrics: PosterGlanceCanvasMetrics,
        showActionLabel: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(payload.bannerSummary)
                    .font(.system(size: metrics.bannerSummarySize, weight: .heavy))
                    .foregroundStyle(skin.bannerInkPrimary.color)
                    .lineLimit(2)
                    .minimumScaleFactor(0.75)
                if !payload.bannerDivergence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(payload.bannerDivergence)
                        .font(.system(size: metrics.bannerDivergenceSize, weight: .bold))
                        .foregroundStyle(skin.bannerInkSecondary.color)
                        .lineLimit(2)
                        .minimumScaleFactor(0.78)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if showActionLabel && !payload.bannerActionLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(payload.bannerActionLabel)
                    .font(.system(size: metrics.bannerDivergenceSize, weight: .semibold))
                    .foregroundStyle(skin.bannerInkPrimary.color)
                    .underline(true, color: skin.bannerInkPrimary.color.opacity(0.88))
                    .fixedSize()
            }
        }
        .padding(.horizontal, metrics.bannerHorizontalPadding)
        .padding(.vertical, metrics.bannerVerticalPadding)
        .fixedSize(horizontal: false, vertical: true)
        .kownEraseToAnyView()
        .background(
            skin.bannerGradient,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .kownEraseToAnyView()
    }

    private func adaptiveVerdictTile(
        _ card: PosterGlanceCardItem,
        metrics: PosterGlanceCanvasMetrics
    ) -> some View {
        let fill = card.isDissenting ? skin.dissentCardFill.color : skin.majorityCardFill.color
        let border = card.isDissenting ? skin.dissentCardBorder.color : skin.majorityCardBorder.color
        let primaryInk = card.isDissenting ? skin.dissentInkPrimary.color : skin.majorityInkPrimary.color
        let secondaryInk = card.isDissenting ? skin.dissentInkSecondary.color : skin.majorityInkSecondary.color
        let mutedInk = card.isDissenting ? skin.dissentInkMuted.color : skin.majorityInkMuted.color
        let polishedRationale = SocialTypographyGuard.applyCJKLineBreakPolish(
            card.rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "详见完整回答对比。"
                : card.rationale
        )
        let fittedVerdictSize = SocialTypographyGuard.dynamicFontSize(
            base: metrics.cardVerdictSize,
            minSize: max(18, metrics.cardVerdictSize * 0.62),
            textLength: card.verdict.count,
            softThreshold: 3,
            hardThreshold: 8
        )
        let fittedRationaleSize = SocialTypographyGuard.dynamicFontSize(
            base: metrics.cardRationaleSize,
            minSize: max(9.5, metrics.cardRationaleSize * 0.80),
            textLength: card.rationale.count,
            softThreshold: 22,
            hardThreshold: 56
        )

        return VStack(alignment: .leading, spacing: 0) {
            Text(card.headerLabel(for: options.labelMode))
                .font(.system(size: metrics.cardHeaderSize, weight: .semibold))
                .foregroundStyle(mutedInk)
                .lineLimit(1)
                .minimumScaleFactor(0.72)

            Text(card.verdict.isEmpty ? "—" : card.verdict)
                .font(.system(size: fittedVerdictSize, weight: .black))
                .foregroundStyle(primaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.42)
                .padding(.top, 2)
                .kownEraseToAnyView()

            Text(polishedRationale)
                .font(.system(size: fittedRationaleSize, weight: .medium))
                .foregroundStyle(secondaryInk)
                .lineSpacing(2)
                .lineLimit(metrics.cardRationaleLineLimit)
                .truncationMode(.tail)
                .kownEraseToAnyView()
                .minimumScaleFactor(0.74)
                .padding(.top, 4)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, metrics.cardHorizontalPadding)
        .padding(.vertical, metrics.cardVerticalPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .kownEraseToAnyView()
        .background(fill, in: RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: metrics.cardCornerRadius, style: .continuous)
                .strokeBorder(border, lineWidth: card.isDissenting ? 1.4 : 0.85)
        }
        .kownEraseToAnyView()
    }

    private func adaptivePromptBar(
        metrics: PosterGlanceCanvasMetrics,
        showBadge: Bool
    ) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Text(payload.promptText)
                .font(.system(size: metrics.promptFontSize, weight: .medium))
                .foregroundStyle(skin.promptBarInk.color)
                .lineLimit(2)
                .minimumScaleFactor(0.76)
                .frame(maxWidth: .infinity, alignment: .leading)

            if showBadge && !payload.promptBadgeLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(payload.promptBadgeLabel)
                    .font(.system(size: metrics.promptBadgeSize, weight: .bold))
                    .foregroundStyle(skin.promptBadgeInk.color)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5.5)
                    .background(skin.promptBadgeFill.color, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7.5)
        .fixedSize(horizontal: false, vertical: true)
        .kownEraseToAnyView()
        .background(
            skin.promptBarFill.color,
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .kownEraseToAnyView()
    }

    /// 大标题海报版：主题皮肤渐变画布 + 左上角大标题 + 中央圆角边框容器。
    private var royalPosterBody: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(payload.posterTitle.isEmpty ? "四个 AI，一眼看结论" : payload.posterTitle)
                .font(.system(size: 31, weight: .heavy, design: .rounded))
                .foregroundStyle(skin.titleInk.color)
                .tracking(0.3)
                .lineLimit(2)
                .kownEraseToAnyView()
                .minimumScaleFactor(0.72)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 2)

            bezelCardContainer

            if options.creatorSignature.shouldRenderCreatorBar {
                creatorSignatureBar(compact: false)
            }
        }
        .padding(.horizontal, 26)
        .padding(.top, 26)
        .padding(.bottom, 30)
        .frame(width: canvasWidth, alignment: .leading)
        .kownEraseToAnyView()
        .background(posterBackdrop)
        .kownEraseToAnyView()
    }

    private var posterBackdrop: some View {
        ZStack {
            skin.canvasGradient
            RadialGradient(
                colors: [skin.canvasAccentGlow.color, Color.clear],
                center: .topTrailing,
                startRadius: 12,
                endRadius: canvasWidth * 0.72
            )
        }
        .kownEraseToAnyView()
    }

    /// 紧凑纯卡片版：仅保留中央圆角卡片容器，四周配皮肤协调窄边。
    private var compactCardBody: some View {
        VStack(spacing: 10) {
            bezelCardContainer
            if options.creatorSignature.shouldRenderCreatorBar {
                creatorSignatureBar(compact: true)
            }
        }
        .padding(14)
        .frame(width: canvasWidth, alignment: .center)
        .background(skin.compactOuterCanvas.color)
        .kownEraseToAnyView()
    }

    // MARK: - 创作者个人 IP 署名角标与 CoreImage 原生二维码

    private func creatorSignatureBar(compact: Bool) -> some View {
        let sig = options.creatorSignature
        let avatarSize: CGFloat = compact ? 24 : 30
        let qrSize: CGFloat = compact ? 32 : 44

        return HStack(alignment: .center, spacing: compact ? 7 : 10) {
            ZStack {
                Circle()
                    .fill(skin.bannerGradient)
                Text(sig.monogramLetter)
                    .font(.system(size: compact ? 11 : 13.5, weight: .black, design: .rounded))
                    .foregroundStyle(skin.bannerInkPrimary.color)
            }
            .frame(width: avatarSize, height: avatarSize)

            VStack(alignment: .leading, spacing: compact ? 1 : 2) {
                HStack(spacing: 5) {
                    if !sig.trimmedDisplayName.isEmpty {
                        Text(sig.trimmedDisplayName)
                            .font(.system(size: compact ? 10.5 : 12.5, weight: .bold, design: .rounded))
                            .foregroundStyle(skin.creatorInkPrimary.color)
                            .lineLimit(1)
                    }
                    if !sig.normalizedHandle.isEmpty {
                        Text(sig.normalizedHandle)
                            .font(.system(size: compact ? 9 : 10.5, weight: .semibold, design: .monospaced))
                            .foregroundStyle(skin.creatorInkSecondary.color)
                            .lineLimit(1)
                            .minimumScaleFactor(0.75)
                    }
                }

                if !sig.trimmedSlogan.isEmpty {
                    Text(sig.trimmedSlogan)
                        .font(.system(size: compact ? 8.5 : 10, weight: .medium))
                        .foregroundStyle(skin.creatorInkSecondary.color)
                        .lineLimit(1)
                        .minimumScaleFactor(0.78)
                } else if !sig.hasVisibleIdentity {
                    Text(sig.trimmedQRCaption)
                        .font(.system(size: compact ? 9 : 10.5, weight: .semibold))
                        .foregroundStyle(skin.creatorInkPrimary.color)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if sig.shouldRenderQRCode,
               let shareURL = sig.sanitizedShareURL,
               let qrImage = PosterGlanceQRCodeGenerator.makeSwiftUIImage(
                   content: shareURL,
                   targetPixelSize: Int(qrSize * 6),
                   foreground: skin.qrForeground,
                   background: skin.qrBackground
               ) {
                creatorQRCodeBadge(qrImage: qrImage, caption: sig.trimmedQRCaption, size: qrSize, compact: compact)
            }
        }
        .padding(.horizontal, compact ? 9 : 12)
        .padding(.vertical, compact ? 6 : 8)
        .fixedSize(horizontal: false, vertical: true)
        .kownEraseToAnyView()
        .background(
            skin.creatorBarFill.color,
            in: RoundedRectangle(cornerRadius: compact ? 11 : 14, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 11 : 14, style: .continuous)
                .strokeBorder(skin.creatorBarBorder.color, lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    private func creatorQRCodeBadge(
        qrImage: Image,
        caption: String,
        size: CGFloat,
        compact: Bool
    ) -> some View {
        HStack(spacing: 5) {
            if !compact {
                Text(caption)
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(skin.creatorInkSecondary.color)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 46, alignment: .trailing)
            }
            qrImage
                .interpolation(.none)
                .resizable()
                .scaledToFit()
                .frame(width: size, height: size)
                .padding(compact ? 2.5 : 3.5)
                .kownEraseToAnyView()
                .background(
                    skin.qrBackground.color,
                    in: RoundedRectangle(cornerRadius: compact ? 5 : 7, style: .continuous)
                )
        }
        .fixedSize()
        .kownEraseToAnyView()
    }

    /// 中央圆角边框容器 → 内层托底 → 主题横幅 + 2×2 巨字结论宫格 + 底部问题栏。
    private var bezelCardContainer: some View {
        VStack(spacing: 10) {
            amberSummaryBanner
            verdictGrid
            bottomPromptBar
        }
        .padding(10)
        .background(
            skin.innerTraySurface.color,
            in: RoundedRectangle(cornerRadius: 22, style: .continuous)
        )
        .padding(10)
        .kownEraseToAnyView()
        .background(
            skin.bezelFill.color,
            in: RoundedRectangle(cornerRadius: 31, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 31, style: .continuous)
                .strokeBorder(skin.bezelBorder.color, lineWidth: 1.2)
        }
        .shadow(color: Color.black.opacity(skin.isDarkCanvas ? 0.34 : 0.18), radius: 20, x: 0, y: 12)
        .kownEraseToAnyView()
    }

    /// 顶部汇总横幅：左侧汇总 + 分歧，右侧「看对比」下划线标识。
    private var amberSummaryBanner: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(payload.bannerSummary)
                    .font(.system(size: 16, weight: .heavy))
                    .foregroundStyle(skin.bannerInkPrimary.color)
                    .lineLimit(2)
                    .minimumScaleFactor(0.82)
                if !payload.bannerDivergence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(payload.bannerDivergence)
                        .font(.system(size: 14.5, weight: .bold))
                        .foregroundStyle(skin.bannerInkSecondary.color)
                        .lineLimit(2)
                        .minimumScaleFactor(0.85)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if !payload.bannerActionLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(payload.bannerActionLabel)
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(skin.bannerInkPrimary.color)
                    .underline(true, color: skin.bannerInkPrimary.color.opacity(0.88))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 13)
        .background(
            skin.bannerGradient,
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .kownEraseToAnyView()
    }

    /// 中部 2×2 巨字结论卡片宫格。
    private var verdictGrid: some View {
        VStack(spacing: 9) {
            ForEach(Array(cardRows.enumerated()), id: \.offset) { _, row in
                HStack(alignment: .top, spacing: 9) {
                    ForEach(row) { card in
                        verdictCardTile(card)
                    }
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func verdictCardTile(_ card: PosterGlanceCardItem) -> some View {
        let fill = card.isDissenting ? skin.dissentCardFill.color : skin.majorityCardFill.color
        let border = card.isDissenting ? skin.dissentCardBorder.color : skin.majorityCardBorder.color
        let primaryInk = card.isDissenting ? skin.dissentInkPrimary.color : skin.majorityInkPrimary.color
        let secondaryInk = card.isDissenting ? skin.dissentInkSecondary.color : skin.majorityInkSecondary.color
        let mutedInk = card.isDissenting ? skin.dissentInkMuted.color : skin.majorityInkMuted.color
        let cardHeight: CGFloat = payload.cards.count <= 2 ? 200 : 194
        let polishedRationale = SocialTypographyGuard.applyCJKLineBreakPolish(
            card.rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "详见完整回答对比。"
                : card.rationale
        )
        let verdictSize = SocialTypographyGuard.dynamicFontSize(
            base: 46,
            minSize: 28,
            textLength: card.verdict.count,
            softThreshold: 3,
            hardThreshold: 8
        )

        return VStack(alignment: .leading, spacing: 0) {
            Text(card.headerLabel(for: options.labelMode))
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(mutedInk)
                .lineLimit(1)
                .minimumScaleFactor(0.75)

            Text(card.verdict.isEmpty ? "—" : card.verdict)
                .font(.system(size: verdictSize, weight: .black))
                .foregroundStyle(primaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.42)
                .padding(.top, 5)
                .kownEraseToAnyView()

            Text(polishedRationale)
                .font(.system(size: 15.5, weight: .medium))
                .foregroundStyle(secondaryInk)
                .lineSpacing(4)
                .lineLimit(3)
                .truncationMode(.tail)
                .kownEraseToAnyView()
                .minimumScaleFactor(0.82)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 10)

            Spacer(minLength: 6)
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 14)
        .frame(maxWidth: .infinity, minHeight: cardHeight, alignment: .topLeading)
        .kownEraseToAnyView()
        .background(fill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(border, lineWidth: card.isDissenting ? 1.5 : 0.9)
        }
        .kownEraseToAnyView()
    }

    /// 底部问题栏：左侧提问原文 + 右侧圆角胶囊「再问一次」。
    private var bottomPromptBar: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(payload.promptText)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(skin.promptBarInk.color)
                .lineLimit(2)
                .kownEraseToAnyView()
                .minimumScaleFactor(0.82)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !payload.promptBadgeLabel.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(payload.promptBadgeLabel)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(skin.promptBadgeInk.color)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                    .kownEraseToAnyView()
                    .background(skin.promptBadgeFill.color, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .fixedSize()
            }
        }
        .padding(.horizontal, 15)
        .padding(.vertical, 11)
        .background(
            skin.promptBarFill.color,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .kownEraseToAnyView()
    }
}

// MARK: - 3× 高清 PNG 渲染与跨平台导出器 (PosterGlanceRenderer)

/// 使用 SwiftUI `ImageRenderer`（默认 `scale = 3.0`）将「一眼看结论」海报渲染为高清 PNG，
/// 并提供剪贴板写入、临时文件落盘与建议文件名生成。
enum PosterGlanceRenderer {
    static let defaultExportScale: CGFloat = 3.0
    static let posterCanvasWidth: CGFloat = 460
    static let compactCanvasWidth: CGFloat = 420

    /// 渲染结果封装。
    struct RenderOutput: Sendable {
        let pngData: Data
        let pixelWidth: Int
        let pixelHeight: Int
        let pointSize: CGSize
        let appliedScale: CGFloat
        let sanitizationReport: ExportSanitizationReport
    }

    /// 将海报渲染为 3× 高清 PNG 字节及像素尺寸（使用 `autoreleasepool` 及时回收位图缓冲降低峰值内存）。
    @MainActor
    static func renderPNG(
        payload: PosterGlancePayload,
        options: PosterGlanceRenderOptions = PosterGlanceRenderOptions()
    ) -> RenderOutput? {
        let resolved = payload.resolvedForDisplay(options: options)
        return autoreleasepool {
            let renderer = ImageRenderer(
                content: PosterGlanceCanvasView(payload: resolved.payload, options: options)
            )
            var contentSize: CGSize = .zero
            renderer.render { size, _ in contentSize = size }
            guard contentSize.width > 1, contentSize.height > 1 else { return nil }

            let targetScale = AnswerCardExportLayout.renderScale(
                for: contentSize,
                preferredScale: options.exportScale
            )
            renderer.scale = targetScale

            guard let cgImage = renderer.cgImage,
                  let pngData = encodePNG(cgImage) else {
                return nil
            }
            return RenderOutput(
                pngData: pngData,
                pixelWidth: cgImage.width,
                pixelHeight: cgImage.height,
                pointSize: contentSize,
                appliedScale: targetScale,
                sanitizationReport: resolved.report
            )
        }
    }

    /// 一键渲染 3× 高清 PNG 并写入系统剪贴板。
    @discardableResult
    @MainActor
    static func copyToClipboard(
        payload: PosterGlancePayload,
        options: PosterGlanceRenderOptions = PosterGlanceRenderOptions()
    ) -> Bool {
        guard let output = renderPNG(payload: payload, options: options) else { return false }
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

    /// 将 3× 高清 PNG 写入临时目录并返回文件 URL（供 iOS `UIActivityViewController` 分享使用）。
    @MainActor
    static func writeTemporaryPNG(
        payload: PosterGlancePayload,
        options: PosterGlanceRenderOptions = PosterGlanceRenderOptions()
    ) -> URL? {
        guard let output = renderPNG(payload: payload, options: options) else { return nil }
        let fileName = suggestedFileName(for: payload, options: options)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try output.pngData.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// 返回指定导出选项对应的固定逻辑画布尺寸（`aspectStyle == nil` 时返回 `nil` 表示自然高度）。
    static func fixedCanvasPointSize(for options: PosterGlanceRenderOptions) -> CGSize? {
        options.aspectStyle?.canvasPointSize
    }

    /// 返回指定导出选项对应的画布基准宽度。
    static func canvasWidth(for options: PosterGlanceRenderOptions) -> CGFloat {
        if let aspect = options.aspectStyle {
            return aspect.canvasPointSize.width
        }
        return options.style == .royalPoster ? posterCanvasWidth : compactCanvasWidth
    }

    /// 根据海报标题、风格、皮肤与画幅比例生成安全的导出文件名（`.png`）。
    static func suggestedFileName(
        for payload: PosterGlancePayload,
        options: PosterGlanceRenderOptions
    ) -> String {
        let baseTitle = payload.posterTitle
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTitle = baseTitle.isEmpty ? "Kown-一眼看结论" : String(baseTitle.prefix(24))
        let suffix = options.style == .royalPoster ? "海报" : "卡片"
        let skinSlug = SocialPosterSkinCatalog.tokens(for: options.skin).shortName
        if let aspect = options.aspectStyle {
            return "\(cleanTitle)-\(skinSlug)-\(aspect.fileNameSlug)-\(suffix).png"
        }
        return "\(cleanTitle)-\(suffix).png"
    }

    /// 根据海报标题与风格生成安全的导出文件名（`.png`，保持既有签名 100% 向后兼容）。
    static func suggestedFileName(
        for payload: PosterGlancePayload,
        style: PosterGlanceStyle
    ) -> String {
        suggestedFileName(for: payload, options: PosterGlanceRenderOptions(style: style))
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
