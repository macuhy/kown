import Foundation
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 微信公众号内联 CSS 富文本数据模型

/// 文末「参考链接」脚注条目：微信公众号禁止正文外部超链接跳转，自动提取为编号脚注供读者长按复制。
struct WeChatFootnoteReference: Identifiable, Equatable, Hashable, Sendable {
    /// 1-based 脚注序号（对应正文上标 `[1]`、`[2]`）。
    let index: Int
    /// 链接展示文案（如 Markdown `[label](url)` 的 label，或裸链域名）。
    let label: String
    /// 原始外部链接地址。
    let url: String
    /// 提取出的域名（如 `developer.apple.com`），用于辅助展示。
    let domain: String

    var id: Int { index }
}

// MARK: - 5 套头部公众号精品排版皮肤

/// 微信公众号 5 套头部精品排版皮肤。
///
/// 统一针对手机端屏读调优（1.75x 舒适行距、0.04–0.06em 宽松字距、高对比正文色与专属装饰标题栏），
/// 全部通过内联 CSS 注入，确保粘贴至公众号后台后 100% 还原。
enum WeChatArticleTheme: String, CaseIterable, Identifiable, Sendable {
    /// 科技深蓝：适合 AI、架构、工程与技术前沿分析。
    case techDeepBlue
    /// 人文雅致：适合书评、随笔、历史与深度文化专栏。
    case humanitiesGrace
    /// 商业研报：适合行业洞察、财报拆解、战略复盘与咨询报告。
    case businessResearch
    /// 极客暗码：适合开发者周刊、开源评测、系统底层与终端实战。
    case geekDarkCode
    /// 暖阳生活：适合生活方式、效率方法论、育儿/职场温度叙事。
    case warmSunLife

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .techDeepBlue: return "科技深蓝"
        case .humanitiesGrace: return "人文雅致"
        case .businessResearch: return "商业研报"
        case .geekDarkCode: return "极客暗码"
        case .warmSunLife: return "暖阳生活"
        }
    }

    var tagline: String {
        switch self {
        case .techDeepBlue: return "理性克制 · 技术前沿与 AI 深度长文"
        case .humanitiesGrace: return "朱砂墨韵 · 书卷气随笔与深度人文"
        case .businessResearch: return "投研结构 · 战略复盘与商业洞察"
        case .geekDarkCode: return "终端脉络 · 开发者实战与代码专栏"
        case .warmSunLife: return "柔和暖调 · 效率生活与轻快阅读"
        }
    }

    var symbol: String {
        switch self {
        case .techDeepBlue: return "cpu"
        case .humanitiesGrace: return "book.pages"
        case .businessResearch: return "chart.bar.doc.horizontal"
        case .geekDarkCode: return "terminal"
        case .warmSunLife: return "sun.max"
        }
    }

    /// 主题主色 Hex（供 UI 色块与内联样式共用）。
    var accentHex: String { styleTokens.primaryHex }

    /// 主题柔底色 Hex（供 UI 预览卡片使用）。
    var softSurfaceHex: String { styleTokens.accentSoftBgHex }

    /// 100% 内联 CSS 排版令牌（全皮肤统一 1.75x 舒适屏读行距）。
    var styleTokens: WeChatArticleFormatter.StyleTokens {
        switch self {
        case .techDeepBlue:
            return WeChatArticleFormatter.StyleTokens(
                primaryHex: "#1D4ED8",
                secondaryHex: "#0F2942",
                accentSoftBgHex: "#EFF6FF",
                highlightBgHex: "#DBEAFE",
                highlightTextHex: "#1E3A8A",
                bodyTextHex: "#24292F",
                mutedTextHex: "#57606A",
                borderHex: "#D0DDF0",
                cardBgHex: "#F8FAFC",
                quoteBgHex: "#F1F5F9",
                tableHeaderBgHex: "#EFF6FF",
                tableStripeBgHex: "#F8FAFC",
                codeBgHex: "#1E293B",
                codeHeaderBgHex: "#0F172A",
                codeTextHex: "#E2E8F0",
                inlineCodeBgHex: "#EFF6FF",
                inlineCodeTextHex: "#1D4ED8",
                fontFamily: "-apple-system, BlinkMacSystemFont, 'PingFang SC', 'Hiragino Sans GB', 'Microsoft YaHei', sans-serif",
                fontSizePx: 15,
                lineHeight: 1.75,
                letterSpacingEm: 0.05
            )

        case .humanitiesGrace:
            return WeChatArticleFormatter.StyleTokens(
                primaryHex: "#9A3412",
                secondaryHex: "#292524",
                accentSoftBgHex: "#FAF5F0",
                highlightBgHex: "#FDE8D7",
                highlightTextHex: "#7C2D12",
                bodyTextHex: "#2E2A27",
                mutedTextHex: "#6B625B",
                borderHex: "#E5D8CC",
                cardBgHex: "#FAF7F2",
                quoteBgHex: "#F7F1EA",
                tableHeaderBgHex: "#F5ECE3",
                tableStripeBgHex: "#FCF9F5",
                codeBgHex: "#292524",
                codeHeaderBgHex: "#1C1917",
                codeTextHex: "#F5F5F4",
                inlineCodeBgHex: "#F5ECE3",
                inlineCodeTextHex: "#9A3412",
                fontFamily: "'Songti SC', 'STSong', 'Noto Serif SC', 'PingFang SC', Georgia, serif",
                fontSizePx: 15,
                lineHeight: 1.75,
                letterSpacingEm: 0.06
            )

        case .businessResearch:
            return WeChatArticleFormatter.StyleTokens(
                primaryHex: "#7F1D1D",
                secondaryHex: "#1E293B",
                accentSoftBgHex: "#FEF2F2",
                highlightBgHex: "#FEF3C7",
                highlightTextHex: "#78350F",
                bodyTextHex: "#1F2937",
                mutedTextHex: "#4B5563",
                borderHex: "#D6DCE5",
                cardBgHex: "#F9FAFB",
                quoteBgHex: "#F8F5F2",
                tableHeaderBgHex: "#F3F4F6",
                tableStripeBgHex: "#F9FAFB",
                codeBgHex: "#1F2937",
                codeHeaderBgHex: "#111827",
                codeTextHex: "#F3F4F6",
                inlineCodeBgHex: "#FEF2F2",
                inlineCodeTextHex: "#991B1B",
                fontFamily: "-apple-system, BlinkMacSystemFont, 'PingFang SC', 'Microsoft YaHei', sans-serif",
                fontSizePx: 15,
                lineHeight: 1.75,
                letterSpacingEm: 0.04
            )

        case .geekDarkCode:
            return WeChatArticleFormatter.StyleTokens(
                primaryHex: "#059669",
                secondaryHex: "#0F172A",
                accentSoftBgHex: "#ECFDF5",
                highlightBgHex: "#D1FAE5",
                highlightTextHex: "#065F46",
                bodyTextHex: "#1E293B",
                mutedTextHex: "#475569",
                borderHex: "#CBD5E1",
                cardBgHex: "#F8FAFC",
                quoteBgHex: "#F0FDF4",
                tableHeaderBgHex: "#ECFDF5",
                tableStripeBgHex: "#F8FAFC",
                codeBgHex: "#0B1120",
                codeHeaderBgHex: "#020617",
                codeTextHex: "#A7F3D0",
                inlineCodeBgHex: "#0F172A",
                inlineCodeTextHex: "#34D399",
                fontFamily: "-apple-system, BlinkMacSystemFont, 'PingFang SC', Menlo, monospace, sans-serif",
                fontSizePx: 15,
                lineHeight: 1.75,
                letterSpacingEm: 0.05
            )

        case .warmSunLife:
            return WeChatArticleFormatter.StyleTokens(
                primaryHex: "#D97706",
                secondaryHex: "#451A03",
                accentSoftBgHex: "#FFFBEB",
                highlightBgHex: "#FEF3C7",
                highlightTextHex: "#92400E",
                bodyTextHex: "#3A2E25",
                mutedTextHex: "#786657",
                borderHex: "#F3DFC1",
                cardBgHex: "#FFFDF7",
                quoteBgHex: "#FEF9EE",
                tableHeaderBgHex: "#FEF3C7",
                tableStripeBgHex: "#FFFDF7",
                codeBgHex: "#2D241E",
                codeHeaderBgHex: "#1F1814",
                codeTextHex: "#FDE68A",
                inlineCodeBgHex: "#FEF3C7",
                inlineCodeTextHex: "#B45309",
                fontFamily: "-apple-system, BlinkMacSystemFont, 'PingFang SC', 'Hiragino Sans GB', sans-serif",
                fontSizePx: 15,
                lineHeight: 1.75,
                letterSpacingEm: 0.06
            )
        }
    }
}

// MARK: - 多模型议会「AI 圆桌观点对照框」模型

/// AI 圆桌单家模型观点条目。
struct WeChatRoundtableEntry: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    /// 模型显示名（如 `GPT-4o`、`Claude Sonnet 4.6`）。
    let modelName: String
    /// 厂商或角色标签（如 `OpenAI`、`Anthropic`）。
    let providerLabel: String
    /// 一句话立场标签（如 `主推方案`、`少数异议`、`风险提示`）。
    let stanceBadge: String
    /// 精炼观点摘要。
    let summary: String
    /// 是否属于少数派 / 异议视角（内联卡片以暖琥珀框醒目标注）。
    let isDissenting: Bool
}

/// 多模型议会专属「AI 圆桌观点对照框」结构化卡片数据。
struct WeChatRoundtableCard: Equatable, Sendable {
    /// 讨论议题。
    let topic: String
    /// 模式名称（如 `模型议会`、`双模型对比`、`多轮辩论`）。
    let modeLabel: String
    /// 多数派共识或主席总结摘要（可选）。
    let consensusSummary: String?
    /// 核心分歧点提示（可选）。
    let divergenceNote: String?
    /// 各模型观点列表。
    let entries: [WeChatRoundtableEntry]
}

// MARK: - 微信公众号排版配置

/// 微信公众号排版配置项。
struct WeChatFormattingOptions: Equatable, Sendable {
    /// 精品排版皮肤（默认「科技深蓝」）。
    var theme: WeChatArticleTheme
    /// 是否自动提取正文外部链接并替换为上标 `[n]` + 文末「参考链接」区块（默认开启，规避公众号外链拦截）。
    var extractExternalLinksToFootnotes: Bool
    /// 是否将正文中未包裹 Markdown 语法的裸 `http(s)://` 链接也收归脚注（默认开启）。
    var extractBareURLsToFootnotes: Bool
    /// 是否在正文顶部渲染「开头导语 / 阅读时长栏」（默认开启）。
    var includeReadingHeader: Bool
    /// 是否渲染「AI 圆桌观点对照框」内联卡片（存在圆桌数据时默认开启）。
    var includeRoundtableCard: Bool
    /// 正文标题（可选，供头部标题与阅读栏使用）。
    var articleTitle: String?
    /// 开头导语摘要（可选）。
    var leadSummary: String?
    /// 署名 / 专栏名（可选，默认 `Kown 多模型专栏`）。
    var authorName: String?
    /// 发布日期文本（可选）。
    var publishDateText: String?
    /// SafeShare 导出脱敏配置（默认开启 `.safeDefault`，自动拦截手机号、邮箱、身份证、银行卡与 API 密钥）。
    var sanitization: ExportSanitizationOptions

    init(
        theme: WeChatArticleTheme = .techDeepBlue,
        extractExternalLinksToFootnotes: Bool = true,
        extractBareURLsToFootnotes: Bool = true,
        includeReadingHeader: Bool = true,
        includeRoundtableCard: Bool = true,
        articleTitle: String? = nil,
        leadSummary: String? = nil,
        authorName: String? = nil,
        publishDateText: String? = nil,
        sanitization: ExportSanitizationOptions = .safeDefault
    ) {
        self.theme = theme
        self.extractExternalLinksToFootnotes = extractExternalLinksToFootnotes
        self.extractBareURLsToFootnotes = extractBareURLsToFootnotes
        self.includeReadingHeader = includeReadingHeader
        self.includeRoundtableCard = includeRoundtableCard
        self.articleTitle = articleTitle
        self.leadSummary = leadSummary
        self.authorName = authorName
        self.publishDateText = publishDateText
        self.sanitization = sanitization
    }
}

/// 微信公众号 100% 内联 CSS 排版编译产物。
struct WeChatFormattedArticle: Equatable, Sendable {
    /// 所使用的排版皮肤。
    let theme: WeChatArticleTheme
    /// 100% 内联 CSS `<section style="...">` 富文本片段（零 `<style>` 标签、零外部 CSS、零 `class` 依赖）。
    let inlineHTML: String
    /// 纯文本兜底版本（供纯文本剪贴板双写与无样式场景粘贴）。
    let plainTextFallback: String
    /// 自动提取并去重后的文末参考链接脚注列表。
    let footnotes: [WeChatFootnoteReference]
    /// 预估阅读时长（分钟，按中文屏读约 320 字/分钟估算，最少 1 分钟）。
    let estimatedReadingMinutes: Int
    /// 正文有效字符数（去除空白与 Markdown 语法标记后）。
    let characterCount: Int
    /// 是否包含多模型「AI 圆桌观点对照框」。
    let hasRoundtableCard: Bool
    /// SafeShare 脱敏报告（默认 `.clean`，接入脱敏管线后记录实时命中统计）。
    let sanitizationReport: ExportSanitizationReport
}

// MARK: - 跨平台富文本剪贴板双写模型

/// 面向微信公众号后台一键 `⌘V` 粘贴的富文本剪贴板载荷（HTML + 纯文本双通道）。
struct WeChatClipboardPayload: Equatable, Sendable {
    /// 写入剪贴板 `public.html` / `.html` 通道的 UTF-8 内联 CSS 富文本（含 `<meta charset="utf-8">` 防中文乱码，零 `<style>` 残留）。
    let html: String
    /// 写入剪贴板 `public.utf8-plain-text` / `.string` 通道的纯文本兜底内容。
    let plainText: String
    /// 使用的排版皮肤。
    let theme: WeChatArticleTheme
    /// 已提取的文末外链脚注数量。
    let footnoteCount: Int
    /// SafeShare 脱敏报告。
    let sanitizationReport: ExportSanitizationReport
}

/// 跨平台剪贴板双写执行结果。
struct WeChatClipboardWriteResult: Equatable, Sendable {
    let wroteHTML: Bool
    let wrotePlainText: Bool
    let htmlByteCount: Int
    let plainTextByteCount: Int
    let sanitizationReport: ExportSanitizationReport
    let statusMessage: String

    /// HTML 与纯文本双通道均写入成功。
    var succeeded: Bool { wroteHTML && wrotePlainText }
}

/// 跨平台富文本剪贴板写入后端协议（便于单测注入内存桩，避免污染系统剪贴板）。
protocol WeChatClipboardBackend: Sendable {
    @MainActor
    func write(html: String, plainText: String) -> (wroteHTML: Bool, wrotePlainText: Bool)
}

/// 默认系统剪贴板双写后端：
/// - macOS：`NSPasteboard.general` 同时写入 `.html` 与 `.string`；
/// - iOS：`UIPasteboard.general` 同时写入 `"public.html"`（UTF-8 Data）与 `"public.utf8-plain-text"`。
struct SystemWeChatClipboardBackend: WeChatClipboardBackend {
    init() {}

    @MainActor
    func write(html: String, plainText: String) -> (wroteHTML: Bool, wrotePlainText: Bool) {
        #if os(macOS)
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        let htmlOK = item.setString(html, forType: .html)
        let plainOK = item.setString(plainText, forType: .string)
        let committed = pasteboard.writeObjects([item])
        return (committed && htmlOK, committed && plainOK)
        #else
        let pasteboard = UIPasteboard.general
        let htmlData = Data(html.utf8)
        let item: [String: Any] = [
            "public.html": htmlData,
            UTType.utf8PlainText.identifier: plainText
        ]
        pasteboard.setItems([item], options: [:])
        return (!htmlData.isEmpty, !plainText.isEmpty)
        #endif
    }
}

// MARK: - 微信公众号 100% 内联 CSS 转换引擎

/// 微信公众号 100% 内联 CSS 富文本一键排版引擎。
///
/// 针对微信公众号后台（mp.weixin.qq.com）的核心痛点设计：
/// 1. 公众号编辑器会自动剥离 `<style>`、`<link>` 与大部分 `class` —— 本引擎所有节点全部生成内联 `style="..."`；
/// 2. 公众号正文拦截外部超链接 `<a href="...">` —— 自动将外链替换为上标 `[n]`，并在文末生成「参考链接」区块；
/// 3. 覆盖标题 H1–H3、加粗高亮、引用金句、有/无序列表、表格、围栏代码块与分隔线。
enum WeChatArticleFormatter {

    // MARK: - 基础内联色板（默认科技深蓝基线，后续皮肤扩展统一注入）

    struct StyleTokens: Equatable, Sendable {
        let primaryHex: String
        let secondaryHex: String
        let accentSoftBgHex: String
        let highlightBgHex: String
        let highlightTextHex: String
        let bodyTextHex: String
        let mutedTextHex: String
        let borderHex: String
        let cardBgHex: String
        let quoteBgHex: String
        let tableHeaderBgHex: String
        let tableStripeBgHex: String
        let codeBgHex: String
        let codeHeaderBgHex: String
        let codeTextHex: String
        let inlineCodeBgHex: String
        let inlineCodeTextHex: String
        let fontFamily: String
        let fontSizePx: Int
        let lineHeight: Double
        let letterSpacingEm: Double

        static let baseline = StyleTokens(
            primaryHex: "#1D4ED8",
            secondaryHex: "#0F2942",
            accentSoftBgHex: "#EFF6FF",
            highlightBgHex: "#DBEAFE",
            highlightTextHex: "#1E3A8A",
            bodyTextHex: "#262626",
            mutedTextHex: "#64748B",
            borderHex: "#DBE2EC",
            cardBgHex: "#F8FAFC",
            quoteBgHex: "#F1F5F9",
            tableHeaderBgHex: "#EFF6FF",
            tableStripeBgHex: "#F8FAFC",
            codeBgHex: "#1E293B",
            codeHeaderBgHex: "#0F172A",
            codeTextHex: "#E2E8F0",
            inlineCodeBgHex: "#F1F5F9",
            inlineCodeTextHex: "#B91C1C",
            fontFamily: "-apple-system, BlinkMacSystemFont, 'PingFang SC', 'Hiragino Sans GB', 'Microsoft YaHei', sans-serif",
            fontSizePx: 15,
            lineHeight: 1.75,
            letterSpacingEm: 0.05
        )
    }

    // MARK: - 公开编译入口

    /// 将 Markdown 文本（及可选 AI 圆桌卡片）经 SafeShare 脱敏后，编译为 100% 内联 CSS 的微信公众号 `<section style="...">` 富文本。
    static func format(
        markdown: String,
        options: WeChatFormattingOptions = WeChatFormattingOptions(),
        roundtable: WeChatRoundtableCard? = nil
    ) -> WeChatFormattedArticle {
        let sanitizedInput = applySafeShareSanitization(
            markdown: markdown,
            options: options,
            roundtable: roundtable
        )

        let safeMarkdown = sanitizedInput.markdown
        let safeOptions = sanitizedInput.options
        let safeRoundtable = sanitizedInput.roundtable
        let report = sanitizedInput.report

        let theme = safeOptions.theme
        let tokens = theme.styleTokens
        let charCount = effectiveCharacterCount(safeMarkdown)
        let readingMinutes = estimatedReadingMinutes(characterCount: charCount)

        let headerHTML = safeOptions.includeReadingHeader
            ? renderReadingHeaderHTML(
                options: safeOptions,
                characterCount: charCount,
                readingMinutes: readingMinutes,
                theme: theme
            )
            : ""

        let roundtableHTML: String
        let hasRoundtable: Bool
        if safeOptions.includeRoundtableCard, let safeRoundtable, !safeRoundtable.entries.isEmpty {
            roundtableHTML = renderRoundtableCardHTML(safeRoundtable, theme: theme)
            hasRoundtable = true
        } else {
            roundtableHTML = ""
            hasRoundtable = false
        }

        return compile(
            markdown: safeMarkdown,
            options: safeOptions,
            tokens: tokens,
            sanitizationReport: report,
            headerHTML: headerHTML,
            roundtableHTML: roundtableHTML,
            hasRoundtableCard: hasRoundtable
        )
    }

    // MARK: - 跨平台富文本剪贴板双写（支持公众号后台 ⌘V 原样粘贴）

    /// 将已编译的公众号文章打包为 HTML + 纯文本双通道剪贴板载荷。
    static func prepareClipboardPayload(
        from article: WeChatFormattedArticle
    ) -> WeChatClipboardPayload {
        // 头部声明 UTF-8 元信息，防止 macOS/iOS 浏览器富文本粘贴管线将中文按 Latin-1 误解码；严禁注入任何 <style> 标签。
        let clipboardHTML = "<meta charset=\"utf-8\">\n\(article.inlineHTML)"
        return WeChatClipboardPayload(
            html: clipboardHTML,
            plainText: article.plainTextFallback,
            theme: article.theme,
            footnoteCount: article.footnotes.count,
            sanitizationReport: article.sanitizationReport
        )
    }

    /// 一站式编译（含 SafeShare 自动脱敏）并打包为富文本剪贴板载荷。
    static func prepareClipboardPayload(
        markdown: String,
        options: WeChatFormattingOptions = WeChatFormattingOptions(),
        roundtable: WeChatRoundtableCard? = nil
    ) -> WeChatClipboardPayload {
        let article = format(markdown: markdown, options: options, roundtable: roundtable)
        return prepareClipboardPayload(from: article)
    }

    /// 将编译后的公众号文章双写到跨平台剪贴板（HTML 富文本 + 纯文本兜底），供公众号后台直接 `⌘V` 原样还原全部样式。
    @MainActor
    @discardableResult
    static func copyToClipboard(
        _ article: WeChatFormattedArticle,
        backend: any WeChatClipboardBackend = SystemWeChatClipboardBackend()
    ) -> WeChatClipboardWriteResult {
        let payload = prepareClipboardPayload(from: article)
        let (wroteHTML, wrotePlain) = backend.write(html: payload.html, plainText: payload.plainText)
        let htmlBytes = payload.html.utf8.count
        let plainBytes = payload.plainText.utf8.count

        let status: String
        if wroteHTML && wrotePlain {
            if payload.sanitizationReport.hasSensitiveContent {
                status = "已复制「\(payload.theme.displayName)」带样式富文本（可直接粘贴至公众号后台）· \(payload.sanitizationReport.summaryText)"
            } else {
                status = "已复制「\(payload.theme.displayName)」带样式富文本（HTML + 纯文本双写），可直接 ⌘V 粘贴至公众号编辑器"
            }
        } else {
            status = "剪贴板写入未完全成功（HTML: \(wroteHTML ? "成功" : "失败"), 纯文本: \(wrotePlain ? "成功" : "失败")）"
        }

        return WeChatClipboardWriteResult(
            wroteHTML: wroteHTML,
            wrotePlainText: wrotePlain,
            htmlByteCount: htmlBytes,
            plainTextByteCount: plainBytes,
            sanitizationReport: payload.sanitizationReport,
            statusMessage: status
        )
    }

    /// 从 Markdown 一键执行 SafeShare 脱敏、内联 CSS 编译并双写至跨平台剪贴板。
    @MainActor
    @discardableResult
    static func copyToClipboard(
        markdown: String,
        options: WeChatFormattingOptions = WeChatFormattingOptions(),
        roundtable: WeChatRoundtableCard? = nil,
        backend: any WeChatClipboardBackend = SystemWeChatClipboardBackend()
    ) -> WeChatClipboardWriteResult {
        let article = format(markdown: markdown, options: options, roundtable: roundtable)
        return copyToClipboard(article, backend: backend)
    }

    // MARK: - SafeShare 联动脱敏管线

    private static func applySafeShareSanitization(
        markdown: String,
        options: WeChatFormattingOptions,
        roundtable: WeChatRoundtableCard?
    ) -> (
        markdown: String,
        options: WeChatFormattingOptions,
        roundtable: WeChatRoundtableCard?,
        report: ExportSanitizationReport
    ) {
        let sanitization = options.sanitization
        guard sanitization.enabled else {
            return (markdown, options, roundtable, .bypassed)
        }

        var aggregate = ExportSanitizationReport.clean

        func clean(_ input: String) -> String {
            guard !input.isEmpty else { return input }
            let result = ExportSanitizer.sanitize(input, options: sanitization)
            aggregate.merge(result.report)
            return result.text
        }

        func cleanOptional(_ input: String?) -> String? {
            guard let input else { return nil }
            return clean(input)
        }

        let safeMarkdown = clean(markdown)
        var safeOptions = options
        safeOptions.articleTitle = cleanOptional(options.articleTitle)
        safeOptions.leadSummary = cleanOptional(options.leadSummary)
        safeOptions.authorName = cleanOptional(options.authorName)

        let safeRoundtable: WeChatRoundtableCard? = roundtable.map { card in
            WeChatRoundtableCard(
                topic: clean(card.topic),
                modeLabel: card.modeLabel,
                consensusSummary: cleanOptional(card.consensusSummary),
                divergenceNote: cleanOptional(card.divergenceNote),
                entries: card.entries.map { entry in
                    WeChatRoundtableEntry(
                        id: entry.id,
                        modelName: clean(entry.modelName),
                        providerLabel: clean(entry.providerLabel),
                        stanceBadge: entry.stanceBadge,
                        summary: clean(entry.summary),
                        isDissenting: entry.isDissenting
                    )
                }
            )
        }

        return (safeMarkdown, safeOptions, safeRoundtable, aggregate)
    }

    /// 直接把一轮 Kown 多模型对话（`Turn`）编译为带「AI 圆桌观点对照框」与「开头导语/阅读时长栏」的公众号文章。
    static func format(
        turn: Turn,
        mode: ConversationMode = .council,
        options: WeChatFormattingOptions = WeChatFormattingOptions()
    ) -> WeChatFormattedArticle {
        var resolvedOptions = options
        if (resolvedOptions.articleTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            resolvedOptions.articleTitle = String(turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(42))
        }
        if (resolvedOptions.leadSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            let leadSource = turn.synthesizedConclusion?.text
                ?? turn.chairSummary
                ?? turn.summaryText
                ?? turn.responses.values.first
                ?? ""
            let cleanedLead = stripMarkdownSyntax(leadSource)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            if !cleanedLead.isEmpty {
                resolvedOptions.leadSummary = String(cleanedLead.prefix(110)) + (cleanedLead.count > 110 ? "…" : "")
            }
        }
        if (resolvedOptions.publishDateText ?? "").isEmpty {
            resolvedOptions.publishDateText = ConversationChromeCopy.exportDate(turn.timestamp)
        }

        let roundtable = buildRoundtableCard(from: turn, mode: mode)
        let bodyMarkdown = buildArticleMarkdown(from: turn, mode: mode)
        return format(markdown: bodyMarkdown, options: resolvedOptions, roundtable: roundtable)
    }

    /// 从 Kown 多模型轮次自动抽取「AI 圆桌观点对照框」卡片数据。
    static func buildRoundtableCard(
        from turn: Turn,
        mode: ConversationMode = .council
    ) -> WeChatRoundtableCard? {
        let orderedIDs: [String]
        if !turn.panelOrder.isEmpty {
            orderedIDs = turn.panelOrder.filter { !(turn.responses[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        } else {
            orderedIDs = turn.responses.keys.sorted().filter { !(turn.responses[$0] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        guard !orderedIDs.isEmpty else { return nil }

        let dissentModels: Set<String> = {
            var set = Set<String>()
            if let points = turn.consensusAnalysis?.disagreementPoints {
                for pt in points {
                    if pt.positions.count >= 2, let last = pt.positions.last {
                        set.insert(last.model.lowercased())
                    }
                }
            }
            return set
        }()

        let entries: [WeChatRoundtableEntry] = orderedIDs.enumerated().map { idx, providerID in
            let config = turn.providerSnapshot[providerID]
            let providerLabel = config?.displayName ?? "模型 \(idx + 1)"
            let modelName = (config?.model.isEmpty == false ? config?.model : nil) ?? providerLabel
            let rawAnswer = turn.responses[providerID] ?? ""
            let cleaned = stripMarkdownSyntax(rawAnswer)
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = cleaned.count > 92 ? String(cleaned.prefix(92)) + "…" : cleaned

            let isWinner = turn.compareVerdict?.winnerProviderID == providerID
            let isDissent = !isWinner && (
                dissentModels.contains(modelName.lowercased())
                || dissentModels.contains(providerLabel.lowercased())
                || (orderedIDs.count >= 3 && idx == orderedIDs.count - 1 && !(turn.consensusAnalysis?.disagreements.isEmpty ?? true))
            )

            let badge: String
            if isWinner {
                badge = "裁判推荐"
            } else if isDissent {
                badge = "异议视角"
            } else {
                badge = "核心观点 \(idx + 1)"
            }

            return WeChatRoundtableEntry(
                id: providerID,
                modelName: modelName,
                providerLabel: providerLabel,
                stanceBadge: badge,
                summary: summary,
                isDissenting: isDissent
            )
        }

        let consensusSummary: String? = {
            if let agreements = turn.consensusAnalysis?.agreements, !agreements.isEmpty {
                return agreements.prefix(2).joined(separator: "；")
            }
            if let chair = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !chair.isEmpty {
                let plain = stripMarkdownSyntax(chair).replacingOccurrences(of: "\n", with: " ")
                return String(plain.prefix(88)) + (plain.count > 88 ? "…" : "")
            }
            return nil
        }()

        let divergenceNote: String? = {
            if let points = turn.consensusAnalysis?.disagreementPoints, let first = points.first {
                return first.point
            }
            if let diffs = turn.consensusAnalysis?.disagreements, let first = diffs.first {
                return first
            }
            return nil
        }()

        return WeChatRoundtableCard(
            topic: turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            modeLabel: "\(mode.localizedDisplayName)圆桌",
            consensusSummary: consensusSummary,
            divergenceNote: divergenceNote,
            entries: entries
        )
    }

    /// 渲染「开头导语 / 阅读时长栏」纯内联 CSS 区块。
    static func renderReadingHeaderHTML(
        options: WeChatFormattingOptions,
        characterCount: Int,
        readingMinutes: Int,
        theme: WeChatArticleTheme
    ) -> String {
        let tokens = theme.styleTokens
        let author = (options.authorName?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 } ?? "Kown 多模型专栏"
        let datePart = (options.publishDateText?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let title = (options.articleTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let lead = (options.leadSummary?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }

        var parts: [String] = []

        // 顶部阅读元信息条（作者 · 皮肤徽章 · 阅读时长与字数）
        let metaBarStyle = [
            "margin:0 0 14px 0",
            "padding:9px 12px",
            "background-color:\(tokens.cardBgHex)",
            "border:1px solid \(tokens.borderHex)",
            "border-radius:8px",
            "font-size:12px",
            "line-height:1.5",
            "color:\(tokens.mutedTextHex)"
        ].joined(separator: ";") + ";"

        let tagStyle = [
            "display:inline-block",
            "padding:1px 7px",
            "margin-right:8px",
            "border-radius:4px",
            "background-color:\(tokens.primaryHex)",
            "color:#FFFFFF",
            "font-size:11px",
            "font-weight:700"
        ].joined(separator: ";") + ";"

        var metaItems = ["<span style=\"\(tagStyle)\">\(escapeHTML(theme.displayName))</span>"]
        metaItems.append("<strong style=\"color:\(tokens.secondaryHex);font-weight:600;\">\(escapeHTML(author))</strong>")
        if let datePart {
            metaItems.append("<span> · \(escapeHTML(datePart))</span>")
        }
        metaItems.append("<span> · 全文约 \(characterCount) 字 · 预计阅读 \(readingMinutes) 分钟</span>")
        parts.append("<section style=\"\(metaBarStyle)\">\(metaItems.joined())</section>")

        // 标题装饰块（如提供了文章标题）
        if let title {
            let titleBoxStyle = [
                "margin:0 0 14px 0",
                "padding:12px 14px",
                "background-color:\(tokens.accentSoftBgHex)",
                "border-top:3px solid \(tokens.primaryHex)",
                "border-radius:6px"
            ].joined(separator: ";") + ";"
            let titleTextStyle = [
                "margin:0",
                "font-size:21px",
                "font-weight:700",
                "line-height:1.4",
                "color:\(tokens.secondaryHex)",
                "letter-spacing:0.03em"
            ].joined(separator: ";") + ";"
            parts.append("<section style=\"\(titleBoxStyle)\"><p style=\"\(titleTextStyle)\">\(escapeHTML(title))</p></section>")
        }

        // 开头导语卡
        if let lead {
            let leadBoxStyle = [
                "margin:0 0 20px 0",
                "padding:12px 15px",
                "background-color:\(tokens.quoteBgHex)",
                "border-left:4px solid \(tokens.primaryHex)",
                "border-radius:0 8px 8px 0"
            ].joined(separator: ";") + ";"
            let leadLabelStyle = [
                "margin:0 0 4px 0",
                "font-size:12px",
                "font-weight:700",
                "color:\(tokens.primaryHex)",
                "letter-spacing:0.08em"
            ].joined(separator: ";") + ";"
            let leadBodyStyle = [
                "margin:0",
                "font-size:14px",
                "line-height:1.75",
                "color:\(tokens.bodyTextHex)"
            ].joined(separator: ";") + ";"
            parts.append("""
            <section style="\(leadBoxStyle)">
            <p style="\(leadLabelStyle)">核心导语</p>
            <p style="\(leadBodyStyle)">\(escapeHTML(lead))</p>
            </section>
            """)
        }

        return parts.joined(separator: "\n")
    }

    /// 渲染多模型议会专属「AI 圆桌观点对照框」100% 内联 CSS 卡片。
    static func renderRoundtableCardHTML(
        _ card: WeChatRoundtableCard,
        theme: WeChatArticleTheme
    ) -> String {
        guard !card.entries.isEmpty else { return "" }
        let tokens = theme.styleTokens

        let outerStyle = [
            "margin:16px 0 24px 0",
            "padding:16px 14px",
            "background-color:\(tokens.cardBgHex)",
            "border:1px solid \(tokens.borderHex)",
            "border-top:4px solid \(tokens.primaryHex)",
            "border-radius:10px"
        ].joined(separator: ";") + ";"

        let headerStyle = "margin:0 0 10px 0;padding-bottom:8px;border-bottom:1px solid \(tokens.borderHex);"
        let badgeStyle = [
            "display:inline-block",
            "padding:2px 8px",
            "margin-right:8px",
            "border-radius:999px",
            "background-color:\(tokens.primaryHex)",
            "color:#FFFFFF",
            "font-size:11px",
            "font-weight:700"
        ].joined(separator: ";") + ";"
        let headingStyle = "font-size:15px;font-weight:700;color:\(tokens.secondaryHex);"

        var innerParts: [String] = []
        innerParts.append("""
        <section style="\(headerStyle)">
        <span style="\(badgeStyle)">\(escapeHTML(card.modeLabel))</span><span style="\(headingStyle)">AI 圆桌观点对照框</span>
        </section>
        """)

        if !card.topic.isEmpty {
            let topicStyle = "margin:0 0 10px 0;font-size:13px;line-height:1.6;color:\(tokens.mutedTextHex);"
            innerParts.append("<p style=\"\(topicStyle)\"><strong style=\"color:\(tokens.secondaryHex);\">讨论议题：</strong>\(escapeHTML(card.topic))</p>")
        }

        if let consensus = card.consensusSummary, !consensus.isEmpty {
            let consensusStyle = [
                "margin:0 0 10px 0",
                "padding:9px 12px",
                "background-color:\(tokens.accentSoftBgHex)",
                "border-radius:6px",
                "font-size:13px",
                "line-height:1.65",
                "color:\(tokens.secondaryHex)"
            ].joined(separator: ";") + ";"
            innerParts.append("<section style=\"\(consensusStyle)\"><strong style=\"color:\(tokens.primaryHex);\">共识收敛：</strong>\(escapeHTML(consensus))</section>")
        }

        if let divergence = card.divergenceNote, !divergence.isEmpty {
            let divStyle = [
                "margin:0 0 12px 0",
                "padding:9px 12px",
                "background-color:#FFFBEB",
                "border-left:3px solid #D97706",
                "border-radius:0 6px 6px 0",
                "font-size:13px",
                "line-height:1.65",
                "color:#92400E"
            ].joined(separator: ";") + ";"
            innerParts.append("<section style=\"\(divStyle)\"><strong>关键分歧：</strong>\(escapeHTML(divergence))</section>")
        }

        let entryCards = card.entries.map { entry -> String in
            let bgHex = entry.isDissenting ? "#FFFBEB" : "#FFFFFF"
            let borderColor = entry.isDissenting ? "#F59E0B" : tokens.borderHex
            let badgeBg = entry.isDissenting ? "#FEF3C7" : tokens.accentSoftBgHex
            let badgeFg = entry.isDissenting ? "#92400E" : tokens.primaryHex

            let itemBox = [
                "margin:8px 0",
                "padding:10px 12px",
                "background-color:\(bgHex)",
                "border:1px solid \(borderColor)",
                "border-radius:8px"
            ].joined(separator: ";") + ";"

            let itemHead = "margin:0 0 5px 0;font-size:13px;line-height:1.4;"
            let itemBadge = [
                "display:inline-block",
                "padding:1px 6px",
                "margin-left:6px",
                "border-radius:4px",
                "background-color:\(badgeBg)",
                "color:\(badgeFg)",
                "font-size:11px",
                "font-weight:700"
            ].joined(separator: ";") + ";"
            let itemBody = [
                "margin:0",
                "font-size:14px",
                "line-height:1.75",
                "color:\(tokens.bodyTextHex)"
            ].joined(separator: ";") + ";"

            return """
            <section style="\(itemBox)">
            <p style="\(itemHead)"><strong style="color:\(tokens.secondaryHex);">\(escapeHTML(entry.providerLabel))</strong><span style="color:\(tokens.mutedTextHex);font-size:12px;"> · \(escapeHTML(entry.modelName))</span><span style="\(itemBadge)">\(escapeHTML(entry.stanceBadge))</span></p>
            <p style="\(itemBody)">\(escapeHTML(entry.summary))</p>
            </section>
            """
        }.joined(separator: "\n")

        innerParts.append(entryCards)
        return "<section style=\"\(outerStyle)\">\n\(innerParts.joined(separator: "\n"))\n</section>"
    }

    private static func buildArticleMarkdown(from turn: Turn, mode: ConversationMode) -> String {
        var blocks: [String] = []
        if let synth = turn.synthesizedConclusion?.text.trimmingCharacters(in: .whitespacesAndNewlines), !synth.isEmpty {
            blocks.append("## 综合最优结论\n\n\(synth)")
        } else if let chair = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !chair.isEmpty {
            blocks.append("## 主席收敛结论\n\n\(chair)")
        }

        let orderedIDs = !turn.panelOrder.isEmpty ? turn.panelOrder : turn.responses.keys.sorted()
        for providerID in orderedIDs {
            guard let text = turn.responses[providerID]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
                continue
            }
            let name = turn.providerSnapshot[providerID]?.displayName ?? "模型观点"
            let model = turn.providerSnapshot[providerID]?.model ?? ""
            let heading = model.isEmpty ? name : "\(name)（\(model)）"
            blocks.append("### \(heading)\n\n\(text)")
        }

        if blocks.isEmpty {
            return "# \(mode.localizedDisplayName)记录\n\n\(turn.prompt)"
        }
        return blocks.joined(separator: "\n\n")
    }

    /// 核心编译管线（供默认入口与皮肤/圆桌扩展复用）。
    static func compile(
        markdown: String,
        options: WeChatFormattingOptions,
        tokens: StyleTokens,
        sanitizationReport: ExportSanitizationReport,
        headerHTML: String = "",
        roundtableHTML: String = "",
        hasRoundtableCard: Bool = false
    ) -> WeChatFormattedArticle {
        var collector = FootnoteCollector(
            extractMarkdownLinks: options.extractExternalLinksToFootnotes,
            extractBareURLs: options.extractExternalLinksToFootnotes && options.extractBareURLsToFootnotes
        )

        let bodyHTML = renderMarkdownBlocks(
            markdown,
            theme: options.theme,
            tokens: tokens,
            collector: &collector
        )

        let footnotesHTML = collector.footnotes.isEmpty
            ? ""
            : renderFootnotesSection(collector.footnotes, tokens: tokens)

        let wrapperStyle = [
            "box-sizing:border-box",
            "max-width:100%",
            "margin:0 auto",
            "padding:8px 6px 20px",
            "font-family:\(tokens.fontFamily)",
            "font-size:\(tokens.fontSizePx)px",
            "line-height:\(String(format: "%.2f", tokens.lineHeight))",
            "letter-spacing:\(String(format: "%.2f", tokens.letterSpacingEm))em",
            "color:\(tokens.bodyTextHex)",
            "word-break:break-word",
            "overflow-wrap:break-word"
        ].joined(separator: ";") + ";"

        var fragments: [String] = []
        if !headerHTML.isEmpty { fragments.append(headerHTML) }
        if !roundtableHTML.isEmpty { fragments.append(roundtableHTML) }
        if !bodyHTML.isEmpty { fragments.append(bodyHTML) }
        if !footnotesHTML.isEmpty { fragments.append(footnotesHTML) }

        let fullHTML = "<section style=\"\(wrapperStyle)\">\n\(fragments.joined(separator: "\n"))\n</section>"

        let plainText = buildPlainTextFallback(
            markdown: markdown,
            options: options,
            footnotes: collector.footnotes
        )

        let charCount = effectiveCharacterCount(markdown)
        let readingMinutes = estimatedReadingMinutes(characterCount: charCount)

        return WeChatFormattedArticle(
            theme: options.theme,
            inlineHTML: fullHTML,
            plainTextFallback: plainText,
            footnotes: collector.footnotes,
            estimatedReadingMinutes: readingMinutes,
            characterCount: charCount,
            hasRoundtableCard: hasRoundtableCard,
            sanitizationReport: sanitizationReport
        )
    }

    // MARK: - 阅读统计

    /// 统计有效阅读字符数（剔除空白与常见 Markdown 符号）。
    static func effectiveCharacterCount(_ markdown: String) -> Int {
        let stripped = stripMarkdownSyntax(markdown)
        return stripped.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) }.count
    }

    /// 按中文移动端舒适屏读速度（约 320 字/分钟）估算阅读时长。
    static func estimatedReadingMinutes(characterCount: Int) -> Int {
        guard characterCount > 0 else { return 1 }
        return max(1, Int(ceil(Double(characterCount) / 320.0)))
    }

    // MARK: - 脚注采集器

    struct FootnoteCollector {
        let extractMarkdownLinks: Bool
        let extractBareURLs: Bool
        private(set) var footnotes: [WeChatFootnoteReference] = []
        private var urlToIndex: [String: Int] = [:]

        init(extractMarkdownLinks: Bool, extractBareURLs: Bool) {
            self.extractMarkdownLinks = extractMarkdownLinks
            self.extractBareURLs = extractBareURLs
        }

        mutating func register(label: String, url: String) -> WeChatFootnoteReference {
            let normalizedURL = url.trimmingCharacters(in: .whitespacesAndNewlines)
            if let existingIdx = urlToIndex[normalizedURL],
               let existing = footnotes.first(where: { $0.index == existingIdx }) {
                return existing
            }
            let nextIndex = footnotes.count + 1
            let domain = WeChatArticleFormatter.extractDomain(from: normalizedURL)
            let cleanedLabel = label.trimmingCharacters(in: .whitespacesAndNewlines)
            let finalLabel = cleanedLabel.isEmpty ? domain : cleanedLabel
            let ref = WeChatFootnoteReference(
                index: nextIndex,
                label: finalLabel,
                url: normalizedURL,
                domain: domain
            )
            footnotes.append(ref)
            urlToIndex[normalizedURL] = nextIndex
            return ref
        }
    }

    // MARK: - Markdown 块级解析与内联 CSS 渲染

    private static func renderMarkdownBlocks(
        _ markdown: String,
        theme: WeChatArticleTheme,
        tokens: StyleTokens,
        collector: inout FootnoteCollector
    ) -> String {
        let normalized = markdown
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        let lines = normalized.components(separatedBy: "\n")

        var output: [String] = []
        var i = 0

        var paragraphLines: [String] = []

        func flushParagraph() {
            guard !paragraphLines.isEmpty else { return }
            let renderedLines = paragraphLines.map { renderInline($0, tokens: tokens, collector: &collector) }
            let inner = renderedLines.joined(separator: "<br>")
            let style = [
                "margin:0 0 16px 0",
                "padding:0",
                "font-size:\(tokens.fontSizePx)px",
                "line-height:\(String(format: "%.2f", tokens.lineHeight))",
                "letter-spacing:\(String(format: "%.2f", tokens.letterSpacingEm))em",
                "color:\(tokens.bodyTextHex)",
                "text-align:justify"
            ].joined(separator: ";") + ";"
            output.append("<p style=\"\(style)\">\(inner)</p>")
            paragraphLines.removeAll(keepingCapacity: true)
        }

        while i < lines.count {
            let rawLine = lines[i]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)

            // 1) 围栏代码块 ```lang ... ```
            if trimmed.hasPrefix("```") {
                flushParagraph()
                let language = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                var codeLines: [String] = []
                i += 1
                while i < lines.count {
                    if lines[i].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                        i += 1
                        break
                    }
                    codeLines.append(lines[i])
                    i += 1
                }
                output.append(renderCodeBlock(codeLines.joined(separator: "\n"), language: language, tokens: tokens))
                continue
            }

            // 2) 空行：刷新段落
            if trimmed.isEmpty {
                flushParagraph()
                i += 1
                continue
            }

            // 3) 水平分隔线
            if isHorizontalRule(trimmed) {
                flushParagraph()
                let hrStyle = "margin:24px 0;border:none;border-top:1px solid \(tokens.borderHex);height:1px;"
                output.append("<section style=\"\(hrStyle)\"></section>")
                i += 1
                continue
            }

            // 4) 标题 H1–H4
            if let heading = parseHeading(trimmed) {
                flushParagraph()
                let titleHTML = renderInline(heading.text, tokens: tokens, collector: &collector)
                output.append(renderHeading(level: heading.level, html: titleHTML, theme: theme, tokens: tokens))
                i += 1
                continue
            }

            // 5) Markdown 表格（当前行含 `|` 且下一行为分隔行 `|---|`）
            if trimmed.contains("|"),
               i + 1 < lines.count,
               isTableSeparatorLine(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                flushParagraph()
                let headerCells = parseTableRow(trimmed)
                let alignments = parseTableAlignments(lines[i + 1].trimmingCharacters(in: .whitespaces))
                i += 2
                var bodyRows: [[String]] = []
                while i < lines.count {
                    let rowLine = lines[i].trimmingCharacters(in: .whitespaces)
                    if rowLine.isEmpty || !rowLine.contains("|") { break }
                    bodyRows.append(parseTableRow(rowLine))
                    i += 1
                }
                output.append(
                    renderTable(
                        headers: headerCells,
                        alignments: alignments,
                        rows: bodyRows,
                        tokens: tokens,
                        collector: &collector
                    )
                )
                continue
            }

            // 6) 引用块（金句） `> ...`
            if trimmed.hasPrefix(">") {
                flushParagraph()
                var quoteLines: [String] = []
                while i < lines.count {
                    let qt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard qt.hasPrefix(">") else { break }
                    var content = String(qt.dropFirst())
                    if content.hasPrefix(" ") { content = String(content.dropFirst()) }
                    quoteLines.append(content)
                    i += 1
                }
                output.append(renderBlockquote(quoteLines, tokens: tokens, collector: &collector))
                continue
            }

            // 7) 无序列表 `- ` / `* ` / `+ `
            if isUnorderedListItem(trimmed) {
                flushParagraph()
                var items: [String] = []
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let itemText = extractUnorderedListText(lt) else { break }
                    items.append(itemText)
                    i += 1
                }
                output.append(renderList(items, ordered: false, tokens: tokens, collector: &collector))
                continue
            }

            // 8) 有序列表 `1. `
            if isOrderedListItem(trimmed) {
                flushParagraph()
                var items: [String] = []
                while i < lines.count {
                    let lt = lines[i].trimmingCharacters(in: .whitespaces)
                    guard let itemText = extractOrderedListText(lt) else { break }
                    items.append(itemText)
                    i += 1
                }
                output.append(renderList(items, ordered: true, tokens: tokens, collector: &collector))
                continue
            }

            // 9) 普通段落累积
            paragraphLines.append(rawLine)
            i += 1
        }

        flushParagraph()
        return output.joined(separator: "\n")
    }

    // MARK: - 块级组件内联样式渲染

    private static func renderHeading(
        level: Int,
        html: String,
        theme: WeChatArticleTheme,
        tokens: StyleTokens
    ) -> String {
        switch level {
        case 1:
            return renderDecorativeH1(html: html, theme: theme, tokens: tokens)
        case 2:
            return renderDecorativeH2(html: html, theme: theme, tokens: tokens)
        case 3:
            let textStyle = [
                "margin:20px 0 10px 0",
                "padding-left:10px",
                "border-left:3px solid \(tokens.primaryHex)",
                "font-size:16px",
                "font-weight:700",
                "line-height:1.5",
                "color:\(tokens.secondaryHex)"
            ].joined(separator: ";") + ";"
            return "<h3 style=\"\(textStyle)\">\(html)</h3>"
        default:
            let textStyle = [
                "margin:16px 0 8px 0",
                "font-size:15px",
                "font-weight:700",
                "line-height:1.5",
                "color:\(tokens.primaryHex)"
            ].joined(separator: ";") + ";"
            return "<h4 style=\"\(textStyle)\">\(html)</h4>"
        }
    }

    private static func renderDecorativeH1(
        html: String,
        theme: WeChatArticleTheme,
        tokens: StyleTokens
    ) -> String {
        switch theme {
        case .techDeepBlue:
            let container = "margin:26px 0 18px 0;padding:10px 14px;background-color:\(tokens.accentSoftBgHex);border-left:4px solid \(tokens.primaryHex);border-radius:6px;"
            let textStyle = "margin:0;font-size:20px;font-weight:700;line-height:1.4;color:\(tokens.secondaryHex);letter-spacing:0.03em;"
            return "<section style=\"\(container)\"><h1 style=\"\(textStyle)\">\(html)</h1></section>"

        case .humanitiesGrace:
            let container = "margin:28px 0 18px 0;padding:12px 16px;text-align:center;border-top:1px solid \(tokens.primaryHex);border-bottom:1px solid \(tokens.primaryHex);background-color:\(tokens.accentSoftBgHex);"
            let textStyle = "margin:0;font-size:20px;font-weight:700;line-height:1.45;color:\(tokens.secondaryHex);letter-spacing:0.08em;"
            return "<section style=\"\(container)\"><h1 style=\"\(textStyle)\">\(html)</h1></section>"

        case .businessResearch:
            let container = "margin:26px 0 18px 0;padding:10px 14px;background-color:\(tokens.secondaryHex);border-left:5px solid \(tokens.primaryHex);border-radius:4px;"
            let textStyle = "margin:0;font-size:19px;font-weight:700;line-height:1.4;color:#FFFFFF;letter-spacing:0.04em;"
            return "<section style=\"\(container)\"><h1 style=\"\(textStyle)\">\(html)</h1></section>"

        case .geekDarkCode:
            let container = "margin:26px 0 18px 0;padding:10px 14px;background-color:#0F172A;border-left:4px solid \(tokens.primaryHex);border-radius:6px;"
            let prefix = "<span style=\"color:\(tokens.primaryHex);font-family:Menlo,monospace;margin-right:8px;\">&gt;_</span>"
            let textStyle = "margin:0;font-size:19px;font-weight:700;line-height:1.45;color:#F8FAFC;letter-spacing:0.03em;"
            return "<section style=\"\(container)\"><h1 style=\"\(textStyle)\">\(prefix)\(html)</h1></section>"

        case .warmSunLife:
            let container = "margin:26px 0 18px 0;padding:11px 16px;background-color:\(tokens.accentSoftBgHex);border:1px solid \(tokens.borderHex);border-radius:12px;"
            let dot = "<span style=\"display:inline-block;width:10px;height:10px;border-radius:50%;background-color:\(tokens.primaryHex);margin-right:8px;vertical-align:1px;\"></span>"
            let textStyle = "margin:0;font-size:20px;font-weight:700;line-height:1.45;color:\(tokens.secondaryHex);letter-spacing:0.05em;"
            return "<section style=\"\(container)\"><h1 style=\"\(textStyle)\">\(dot)\(html)</h1></section>"
        }
    }

    private static func renderDecorativeH2(
        html: String,
        theme: WeChatArticleTheme,
        tokens: StyleTokens
    ) -> String {
        switch theme {
        case .techDeepBlue:
            let container = "margin:24px 0 14px 0;padding-bottom:8px;border-bottom:2px solid \(tokens.primaryHex);"
            let badge = "display:inline-block;width:6px;height:16px;margin-right:8px;vertical-align:-2px;background-color:\(tokens.primaryHex);border-radius:3px;"
            let textStyle = "margin:0;font-size:17px;font-weight:700;line-height:1.45;color:\(tokens.secondaryHex);"
            return "<section style=\"\(container)\"><h2 style=\"\(textStyle)\"><span style=\"\(badge)\"></span>\(html)</h2></section>"

        case .humanitiesGrace:
            let container = "margin:24px 0 14px 0;padding:6px 0 6px 12px;border-left:3px double \(tokens.primaryHex);"
            let textStyle = "margin:0;font-size:17px;font-weight:700;line-height:1.45;color:\(tokens.primaryHex);letter-spacing:0.06em;"
            return "<section style=\"\(container)\"><h2 style=\"\(textStyle)\">\(html)</h2></section>"

        case .businessResearch:
            let container = "margin:24px 0 14px 0;padding:6px 12px;background-color:\(tokens.accentSoftBgHex);border-bottom:2px solid \(tokens.primaryHex);"
            let tag = "<span style=\"display:inline-block;padding:1px 6px;margin-right:8px;background-color:\(tokens.primaryHex);color:#FFFFFF;font-size:11px;border-radius:3px;vertical-align:1px;\">SECTION</span>"
            let textStyle = "margin:0;font-size:17px;font-weight:700;line-height:1.45;color:\(tokens.secondaryHex);"
            return "<section style=\"\(container)\"><h2 style=\"\(textStyle)\">\(tag)\(html)</h2></section>"

        case .geekDarkCode:
            let container = "margin:24px 0 14px 0;padding:6px 12px;background-color:\(tokens.accentSoftBgHex);border-left:3px solid \(tokens.primaryHex);border-radius:4px;"
            let prefix = "<span style=\"color:\(tokens.primaryHex);font-family:Menlo,monospace;margin-right:6px;\">//</span>"
            let textStyle = "margin:0;font-size:17px;font-weight:700;line-height:1.45;color:\(tokens.secondaryHex);"
            return "<section style=\"\(container)\"><h2 style=\"\(textStyle)\">\(prefix)\(html)</h2></section>"

        case .warmSunLife:
            let container = "margin:24px 0 14px 0;"
            let pill = "display:inline-block;padding:5px 14px;background-color:\(tokens.highlightBgHex);color:\(tokens.highlightTextHex);border-radius:999px;font-size:16px;font-weight:700;line-height:1.4;"
            return "<section style=\"\(container)\"><h2 style=\"margin:0;\"><span style=\"\(pill)\">\(html)</span></h2></section>"
        }
    }

    private static func renderBlockquote(
        _ lines: [String],
        tokens: StyleTokens,
        collector: inout FootnoteCollector
    ) -> String {
        let nonEmpty = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        // 按空行切分为独立引用段，提升多段金句的可读性，同时保持高对比正文色（避免微信深色反色过淡）
        var paragraphs: [[String]] = []
        var current: [String] = []
        for line in nonEmpty {
            if line.isEmpty {
                if !current.isEmpty {
                    paragraphs.append(current)
                    current = []
                }
            } else {
                current.append(line)
            }
        }
        if !current.isEmpty { paragraphs.append(current) }
        if paragraphs.isEmpty { paragraphs = [[""]] }

        let boxStyle = [
            "margin:18px 0",
            "padding:14px 16px 14px 18px",
            "background-color:\(tokens.quoteBgHex)",
            "border-left:4px solid \(tokens.primaryHex)",
            "border-top:1px solid \(tokens.borderHex)",
            "border-right:1px solid \(tokens.borderHex)",
            "border-bottom:1px solid \(tokens.borderHex)",
            "border-radius:0 8px 8px 0",
            "color:\(tokens.bodyTextHex)",
            "font-size:\(max(14, tokens.fontSizePx - 1))px",
            "line-height:\(String(format: "%.2f", tokens.lineHeight))"
        ].joined(separator: ";") + ";"

        let quoteGlyph = "<span style=\"color:\(tokens.primaryHex);font-size:18px;font-weight:700;line-height:1;margin-right:4px;\">&ldquo;</span>"
        let renderedParagraphs = paragraphs.enumerated().map { idx, group in
            let inner = group
                .map { renderInline($0, tokens: tokens, collector: &collector) }
                .joined(separator: "<br>")
            let marginBottom = idx == paragraphs.count - 1 ? "0" : "8px"
            let prefix = idx == 0 ? quoteGlyph : ""
            return "<p style=\"margin:0 0 \(marginBottom) 0;padding:0;color:\(tokens.bodyTextHex);\">\(prefix)\(inner)</p>"
        }.joined(separator: "\n")

        return "<blockquote style=\"\(boxStyle)\">\(renderedParagraphs)</blockquote>"
    }

    private static func renderList(
        _ items: [String],
        ordered: Bool,
        tokens: StyleTokens,
        collector: inout FootnoteCollector
    ) -> String {
        let tag = ordered ? "ol" : "ul"
        let listStyle = [
            "margin:12px 0 16px 0",
            "padding-left:22px",
            "color:\(tokens.bodyTextHex)"
        ].joined(separator: ";") + ";"
        let itemStyle = [
            "margin:6px 0",
            "font-size:\(tokens.fontSizePx)px",
            "line-height:\(String(format: "%.2f", tokens.lineHeight))",
            "letter-spacing:\(String(format: "%.2f", tokens.letterSpacingEm))em",
            "color:\(tokens.bodyTextHex)"
        ].joined(separator: ";") + ";"

        let liHTML = items.map { item in
            let rendered = renderInline(item, tokens: tokens, collector: &collector)
            return "<li style=\"\(itemStyle)\">\(rendered)</li>"
        }.joined(separator: "\n")

        return "<\(tag) style=\"\(listStyle)\">\n\(liHTML)\n</\(tag)>"
    }

    private static func renderTable(
        headers: [String],
        alignments: [String],
        rows: [[String]],
        tokens: StyleTokens,
        collector: inout FootnoteCollector
    ) -> String {
        let wrapStyle = "margin:18px 0;overflow-x:auto;-webkit-overflow-scrolling:touch;"
        let tableStyle = [
            "width:100%",
            "border-collapse:collapse",
            "border-spacing:0",
            "font-size:13px",
            "line-height:1.6",
            "border:1px solid \(tokens.borderHex)"
        ].joined(separator: ";") + ";"

        let headerCellsHTML = headers.enumerated().map { idx, text in
            let align = idx < alignments.count ? alignments[idx] : "left"
            let thStyle = [
                "padding:9px 10px",
                "text-align:\(align)",
                "font-weight:700",
                "color:\(tokens.secondaryHex)",
                "background-color:\(tokens.tableHeaderBgHex)",
                "border:1px solid \(tokens.borderHex)"
            ].joined(separator: ";") + ";"
            return "<th style=\"\(thStyle)\">\(renderInline(text, tokens: tokens, collector: &collector))</th>"
        }.joined()

        let bodyRowsHTML = rows.enumerated().map { rowIdx, row in
            let bg = rowIdx.isMultiple(of: 2) ? "#FFFFFF" : tokens.tableStripeBgHex
            let colCount = max(headers.count, row.count)
            let cells = (0..<colCount).map { colIdx in
                let raw = colIdx < row.count ? row[colIdx] : ""
                let align = colIdx < alignments.count ? alignments[colIdx] : "left"
                let tdStyle = [
                    "padding:8px 10px",
                    "text-align:\(align)",
                    "color:\(tokens.bodyTextHex)",
                    "background-color:\(bg)",
                    "border:1px solid \(tokens.borderHex)"
                ].joined(separator: ";") + ";"
                return "<td style=\"\(tdStyle)\">\(renderInline(raw, tokens: tokens, collector: &collector))</td>"
            }.joined()
            return "<tr>\(cells)</tr>"
        }.joined(separator: "\n")

        return """
        <section style="\(wrapStyle)">
        <table style="\(tableStyle)">
        <thead><tr>\(headerCellsHTML)</tr></thead>
        <tbody>
        \(bodyRowsHTML)
        </tbody>
        </table>
        </section>
        """
    }

    private static func renderCodeBlock(
        _ code: String,
        language: String,
        tokens: StyleTokens
    ) -> String {
        let normalizedCode = code
            .replacingOccurrences(of: "\t", with: "  ")
        let rawLines = normalizedCode.components(separatedBy: "\n")
        let lineCount = max(1, rawLines.count)
        let escapedLines = rawLines.map { line -> String in
            let leadingSpaces = line.prefix(while: { $0 == " " }).count
            let indent = String(repeating: "&nbsp;", count: leadingSpaces)
            let rest = escapeHTML(String(line.dropFirst(leadingSpaces)))
            return indent + rest
        }
        let escaped = escapedLines.joined(separator: "\n")

        let containerStyle = [
            "margin:18px 0",
            "border-radius:8px",
            "overflow:hidden",
            "background-color:\(tokens.codeBgHex)",
            "border:1px solid \(tokens.borderHex)"
        ].joined(separator: ";") + ";"

        let headerStyle = [
            "padding:8px 12px",
            "background-color:\(tokens.codeHeaderBgHex)",
            "border-bottom:1px solid rgba(148,163,184,0.18)",
            "display:flex",
            "align-items:center",
            "justify-content:space-between"
        ].joined(separator: ";") + ";"

        let dotBase = "display:inline-block;width:9px;height:9px;border-radius:50%;margin-right:6px;"
        let dots = """
        <span style="display:inline-block;"><span style="\(dotBase)background-color:#EF4444;"></span><span style="\(dotBase)background-color:#F59E0B;"></span><span style="\(dotBase)background-color:#10B981;margin-right:0;"></span></span>
        """
        let langText = language.isEmpty ? "CODE" : escapeHTML(language.uppercased())
        let langStyle = "font-size:11px;font-weight:600;color:#CBD5E1;font-family:Menlo,Monaco,Consolas,monospace;letter-spacing:0.06em;"
        let metaText = "\(langText) · \(lineCount) 行"

        let preStyle = [
            "margin:0",
            "padding:14px 14px",
            "overflow-x:auto",
            "-webkit-overflow-scrolling:touch",
            "background-color:\(tokens.codeBgHex)",
            "color:\(tokens.codeTextHex)",
            "font-family:Menlo,Monaco,Consolas,'Courier New',monospace",
            "font-size:13px",
            "line-height:1.65",
            "white-space:pre-wrap",
            "word-break:normal",
            "overflow-wrap:anywhere"
        ].joined(separator: ";") + ";"

        let codeStyle = "font-family:Menlo,Monaco,Consolas,'Courier New',monospace;color:\(tokens.codeTextHex);background:transparent;"

        return """
        <section style="\(containerStyle)">
        <section style="\(headerStyle)">\(dots)<span style="\(langStyle)">\(metaText)</span></section>
        <pre style="\(preStyle)"><code style="\(codeStyle)">\(escaped)</code></pre>
        </section>
        """
    }

    /// 渲染文末「参考链接」区块（100% 内联 CSS）。
    static func renderFootnotesSection(
        _ footnotes: [WeChatFootnoteReference],
        tokens: StyleTokens
    ) -> String {
        guard !footnotes.isEmpty else { return "" }

        let cardStyle = [
            "margin:26px 0 8px 0",
            "padding:14px 16px",
            "background-color:\(tokens.cardBgHex)",
            "border:1px solid \(tokens.borderHex)",
            "border-radius:8px"
        ].joined(separator: ";") + ";"

        let headingStyle = [
            "margin:0 0 10px 0",
            "padding-bottom:6px",
            "border-bottom:1px dashed \(tokens.borderHex)",
            "font-size:14px",
            "font-weight:700",
            "color:\(tokens.secondaryHex)",
            "letter-spacing:0.04em"
        ].joined(separator: ";") + ";"

        let itemStyle = [
            "margin:7px 0",
            "font-size:12px",
            "line-height:1.65",
            "color:\(tokens.bodyTextHex)",
            "overflow-wrap:anywhere",
            "word-break:break-word"
        ].joined(separator: ";") + ";"

        let badgeStyle = [
            "display:inline-block",
            "margin-right:6px",
            "padding:1px 6px",
            "border-radius:3px",
            "background-color:\(tokens.accentSoftBgHex)",
            "color:\(tokens.primaryHex)",
            "font-weight:700",
            "font-size:11px"
        ].joined(separator: ";") + ";"

        let domainStyle = [
            "display:inline-block",
            "margin-left:6px",
            "padding:0 5px",
            "border-radius:3px",
            "border:1px solid \(tokens.borderHex)",
            "color:\(tokens.mutedTextHex)",
            "font-size:10px",
            "font-family:Menlo,Monaco,Consolas,monospace"
        ].joined(separator: ";") + ";"

        let urlStyle = [
            "display:block",
            "margin-top:2px",
            "padding-left:26px",
            "color:\(tokens.primaryHex)",
            "font-family:Menlo,Monaco,Consolas,monospace",
            "font-size:11px",
            "word-break:break-all",
            "overflow-wrap:anywhere"
        ].joined(separator: ";") + ";"

        let rowsHTML = footnotes.map { ref in
            let escLabel = escapeHTML(ref.label)
            let escDomain = escapeHTML(ref.domain)
            let escURL = escapeHTML(ref.url)
            let domainBadge = (ref.label.lowercased() == ref.domain.lowercased() || ref.domain.isEmpty)
                ? ""
                : "<span style=\"\(domainStyle)\">\(escDomain)</span>"
            return "<p style=\"\(itemStyle)\"><span style=\"\(badgeStyle)\">[\(ref.index)]</span><strong style=\"color:\(tokens.secondaryHex);font-weight:600;\">\(escLabel)</strong>\(domainBadge)<span style=\"\(urlStyle)\">\(escURL)</span></p>"
        }.joined(separator: "\n")

        return """
        <section style="\(cardStyle)">
        <p style="\(headingStyle)">参考链接（共 \(footnotes.count) 条 · 公众号外链自动收归脚注）</p>
        \(rowsHTML)
        </section>
        """
    }

    // MARK: - 行内语法渲染（行内代码、外链转脚注、加粗高亮、斜体、删除线）

    static func renderInline(
        _ raw: String,
        tokens: StyleTokens,
        collector: inout FootnoteCollector
    ) -> String {
        guard !raw.isEmpty else { return "" }

        // 第一步：提取行内代码 `...` 为安全占位符，避免内部 Markdown / URL 被误解析。
        var codePlaceholders: [String: String] = [:]
        var working = replaceRegex(
            in: raw,
            pattern: #"`([^`]+)`"#
        ) { groups in
            let codeText = groups[1]
            let key = "§§KOWNCODE\(codePlaceholders.count)§§"
            let codeStyle = [
                "padding:2px 6px",
                "margin:0 2px",
                "border-radius:4px",
                "background-color:\(tokens.inlineCodeBgHex)",
                "color:\(tokens.inlineCodeTextHex)",
                "font-family:Menlo,Monaco,Consolas,monospace",
                "font-size:13px"
            ].joined(separator: ";") + ";"
            codePlaceholders[key] = "<code style=\"\(codeStyle)\">\(escapeHTML(codeText))</code>"
            return key
        }

        // 第二步：提取 Markdown 外链 `[label](https://...)` 为占位符并转为脚注上标（零 `<a href>` 残留）。
        var linkPlaceholders: [String: String] = [:]
        working = replaceRegex(
            in: working,
            pattern: #"\[([^\]]+)\]\((https?://[^\s\)]+)\)"#
        ) { groups in
            let label = groups[1]
            let url = groups[2]
            let key = "§§KOWNLINK\(linkPlaceholders.count)§§"
            if collector.extractMarkdownLinks {
                let ref = collector.register(label: label, url: url)
                linkPlaceholders[key] = renderFootnoteInlineRef(label: label, index: ref.index, tokens: tokens)
            } else {
                let linkStyle = "color:\(tokens.primaryHex);text-decoration:underline;"
                linkPlaceholders[key] = "<a href=\"\(escapeHTML(url))\" style=\"\(linkStyle)\">\(escapeHTML(label))</a>"
            }
            return key
        }

        // 第三步：提取正文裸链 `https://...` / `http://...`（同样转为上标脚注）。
        if collector.extractBareURLs {
            working = replaceRegex(
                in: working,
                pattern: #"(https?://[^\s<>\"'\)\]]+)"#
            ) { groups in
                var url = groups[1]
                var trailing = ""
                while let last = url.last, ".,;:!?。，；：！？)".contains(last) {
                    trailing.insert(last, at: trailing.startIndex)
                    url.removeLast()
                }
                guard !url.isEmpty else { return groups[0] }
                let domain = extractDomain(from: url)
                let ref = collector.register(label: domain, url: url)
                let key = "§§KOWNLINK\(linkPlaceholders.count)§§"
                linkPlaceholders[key] = renderFootnoteInlineRef(label: domain, index: ref.index, tokens: tokens) + escapeHTML(trailing)
                return key
            }
        }

        // 第三点五步：剔除 HTML 注释并将行内 LaTeX 公式（$...$ / \(...\)）人性化为 Unicode 可读符号（保护货币 $20）。
        working = working.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        working = SocialTextSanitizer.humanizeLaTeX(working)

        // 第四步：HTML 转义普通文本，防止尖括号注入或破坏 DOM 结构。
        var html = escapeHTML(working)

        // 第五步：高亮 `==...==`
        let highlightStyle = [
            "background-color:\(tokens.highlightBgHex)",
            "color:\(tokens.highlightTextHex)",
            "padding:1px 5px",
            "border-radius:3px",
            "font-weight:600"
        ].joined(separator: ";") + ";"
        html = replaceRegex(in: html, pattern: #"==([^=\n]+)=="#) { groups in
            "<span style=\"\(highlightStyle)\">\(groups[1])</span>"
        }

        // 第六步：加粗 `**...**` 或 `__...__`
        let strongStyle = "font-weight:700;color:\(tokens.secondaryHex);"
        html = replaceRegex(in: html, pattern: #"\*\*([^\*\n]+)\*\*"#) { groups in
            "<strong style=\"\(strongStyle)\">\(groups[1])</strong>"
        }
        html = replaceRegex(in: html, pattern: #"__([^_\n]+)__"#) { groups in
            "<strong style=\"\(strongStyle)\">\(groups[1])</strong>"
        }

        // 第七步：删除线 `~~...~~`
        let delStyle = "text-decoration:line-through;color:\(tokens.mutedTextHex);"
        html = replaceRegex(in: html, pattern: #"~~([^~\n]+)~~"#) { groups in
            "<del style=\"\(delStyle)\">\(groups[1])</del>"
        }

        // 第八步：斜体 `*...*`
        let emStyle = "font-style:italic;color:\(tokens.bodyTextHex);"
        html = replaceRegex(in: html, pattern: #"(?<!\*)\*([^\*\n]+)\*(?!\*)"#) { groups in
            "<em style=\"\(emStyle)\">\(groups[1])</em>"
        }

        // 第九步：还原外链脚注与行内代码占位符
        for (key, replacement) in linkPlaceholders {
            html = html.replacingOccurrences(of: key, with: replacement)
        }
        for (key, replacement) in codePlaceholders {
            html = html.replacingOccurrences(of: key, with: replacement)
        }

        return html
    }

    private static func renderFootnoteInlineRef(
        label: String,
        index: Int,
        tokens: StyleTokens
    ) -> String {
        let labelStyle = "color:\(tokens.primaryHex);border-bottom:1px dashed \(tokens.primaryHex);padding-bottom:1px;"
        let supStyle = "color:\(tokens.primaryHex);font-size:11px;font-weight:700;margin-left:2px;vertical-align:super;line-height:0;"
        return "<span style=\"\(labelStyle)\">\(escapeHTML(label))</span><sup style=\"\(supStyle)\">[\(index)]</sup>"
    }

    // MARK: - 纯文本兜底构建

    private static func buildPlainTextFallback(
        markdown: String,
        options: WeChatFormattingOptions,
        footnotes: [WeChatFootnoteReference]
    ) -> String {
        var sections: [String] = []
        if let title = options.articleTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
            sections.append(title)
        }
        if let lead = options.leadSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !lead.isEmpty {
            sections.append("导语：\(lead)")
        }

        var body = markdown
        if options.extractExternalLinksToFootnotes {
            for ref in footnotes {
                let escapedURL = NSRegularExpression.escapedPattern(for: ref.url)
                let mdPattern = "\\[([^\\]]+)\\]\\(\(escapedURL)\\)"
                body = replaceRegex(in: body, pattern: mdPattern) { groups in
                    "\(groups[1])[\(ref.index)]"
                }
            }
        }
        body = stripMarkdownSyntax(body)
        if !body.isEmpty {
            sections.append(body)
        }

        if !footnotes.isEmpty {
            let refLines = footnotes.map { "[\($0.index)] \($0.label): \($0.url)" }.joined(separator: "\n")
            sections.append("参考链接：\n\(refLines)")
        }

        return sections.joined(separator: "\n\n")
    }

    // MARK: - 解析工具函数

    static func escapeHTML(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func extractDomain(from urlString: String) -> String {
        if let url = URL(string: urlString), let host = url.host, !host.isEmpty {
            return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        }
        return urlString
    }

    static func stripMarkdownSyntax(_ text: String) -> String {
        var working = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        // 移除 HTML 注释与表格分隔行
        working = working.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        working = replaceRegex(in: working, pattern: #"(?m)^\s*\|?(?:\s*:?-{3,}:?\s*\|)+\s*:?-{3,}:?\s*\|?\s*$"#) { _ in "" }
        // 去掉围栏代码标记行
        working = replaceRegex(in: working, pattern: #"(?m)^```[^\n]*$"#) { _ in "" }
        // 标题前缀
        working = replaceRegex(in: working, pattern: #"(?m)^#{1,6}\s+"#) { _ in "" }
        // 引用前缀
        working = replaceRegex(in: working, pattern: #"(?m)^>\s?"#) { _ in "" }
        // 列表标记
        working = replaceRegex(in: working, pattern: #"(?m)^\s*[-*+]\s+"#) { _ in "• " }
        // Markdown 链接保留文本
        working = replaceRegex(in: working, pattern: #"\[([^\]]+)\]\((https?://[^\s\)]+)\)"#) { $0[1] }
        // 行内公式人性化（保留货币 $20）
        working = SocialTextSanitizer.humanizeLaTeX(working)
        // 行内强调标记
        working = replaceRegex(in: working, pattern: #"(\*\*|__|==|~~|`)"#) { _ in "" }
        return working.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func parseHeading(_ trimmed: String) -> (level: Int, text: String)? {
        var hashes = 0
        for ch in trimmed {
            if ch == "#" { hashes += 1 } else { break }
        }
        guard (1...6).contains(hashes) else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " else { return nil }
        let text = rest.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return nil }
        return (hashes, text)
    }

    private static func isHorizontalRule(_ trimmed: String) -> Bool {
        let stripped = trimmed.replacingOccurrences(of: " ", with: "")
        guard stripped.count >= 3 else { return false }
        return stripped.allSatisfy { $0 == "-" }
            || stripped.allSatisfy { $0 == "*" }
            || stripped.allSatisfy { $0 == "_" }
    }

    private static func isTableSeparatorLine(_ trimmed: String) -> Bool {
        guard trimmed.contains("-") else { return false }
        let cleaned = trimmed.replacingOccurrences(of: "|", with: "").trimmingCharacters(in: .whitespaces)
        guard !cleaned.isEmpty else { return false }
        return cleaned.allSatisfy { $0 == "-" || $0 == ":" || $0 == " " }
    }

    private static func parseTableRow(_ line: String) -> [String] {
        var trimmed = line.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func parseTableAlignments(_ separatorLine: String) -> [String] {
        parseTableRow(separatorLine).map { cell in
            let left = cell.hasPrefix(":")
            let right = cell.hasSuffix(":")
            if left && right { return "center" }
            if right { return "right" }
            return "left"
        }
    }

    private static func isUnorderedListItem(_ trimmed: String) -> Bool {
        extractUnorderedListText(trimmed) != nil
    }

    private static func extractUnorderedListText(_ trimmed: String) -> String? {
        for prefix in ["- ", "* ", "+ "] {
            if trimmed.hasPrefix(prefix) {
                return String(trimmed.dropFirst(prefix.count))
            }
        }
        return nil
    }

    private static func isOrderedListItem(_ trimmed: String) -> Bool {
        extractOrderedListText(trimmed) != nil
    }

    private static func extractOrderedListText(_ trimmed: String) -> String? {
        guard let dotIdx = trimmed.firstIndex(of: ".") else { return nil }
        let numberPart = trimmed[..<dotIdx]
        guard !numberPart.isEmpty, numberPart.allSatisfy(\.isNumber) else { return nil }
        let afterDot = trimmed.index(after: dotIdx)
        guard afterDot < trimmed.endIndex, trimmed[afterDot] == " " else { return nil }
        return String(trimmed[trimmed.index(after: afterDot)...])
    }

    private static func replaceRegex(
        in input: String,
        pattern: String,
        transform: ([String]) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: []) else {
            return input
        }
        let nsInput = input as NSString
        let matches = regex.matches(in: input, options: [], range: NSRange(location: 0, length: nsInput.length))
        guard !matches.isEmpty else { return input }

        let result = NSMutableString()
        var lastLocation = 0
        for match in matches {
            let range = match.range
            if range.location > lastLocation {
                result.append(nsInput.substring(with: NSRange(location: lastLocation, length: range.location - lastLocation)))
            }
            var groups: [String] = []
            groups.reserveCapacity(match.numberOfRanges)
            for idx in 0..<match.numberOfRanges {
                let r = match.range(at: idx)
                groups.append(r.location == NSNotFound ? "" : nsInput.substring(with: r))
            }
            result.append(transform(groups))
            lastLocation = range.location + range.length
        }
        if lastLocation < nsInput.length {
            result.append(nsInput.substring(from: lastLocation))
        }
        return result as String
    }
}
