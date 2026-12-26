import Foundation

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

/// 微信公众号排版配置项。
struct WeChatFormattingOptions: Equatable, Sendable {
    /// 是否自动提取正文外部链接并替换为上标 `[n]` + 文末「参考链接」区块（默认开启，规避公众号外链拦截）。
    var extractExternalLinksToFootnotes: Bool
    /// 是否将正文中未包裹 Markdown 语法的裸 `http(s)://` 链接也收归脚注（默认开启）。
    var extractBareURLsToFootnotes: Bool
    /// 正文标题（可选，供头部标题与阅读栏使用）。
    var articleTitle: String?
    /// 开头导语摘要（可选）。
    var leadSummary: String?
    /// 署名 / 专栏名（可选，默认 `Kown 多模型研报`）。
    var authorName: String?
    /// 发布日期文本（可选）。
    var publishDateText: String?

    init(
        extractExternalLinksToFootnotes: Bool = true,
        extractBareURLsToFootnotes: Bool = true,
        articleTitle: String? = nil,
        leadSummary: String? = nil,
        authorName: String? = nil,
        publishDateText: String? = nil
    ) {
        self.extractExternalLinksToFootnotes = extractExternalLinksToFootnotes
        self.extractBareURLsToFootnotes = extractBareURLsToFootnotes
        self.articleTitle = articleTitle
        self.leadSummary = leadSummary
        self.authorName = authorName
        self.publishDateText = publishDateText
    }
}

/// 微信公众号 100% 内联 CSS 排版编译产物。
struct WeChatFormattedArticle: Equatable, Sendable {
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
    /// SafeShare 脱敏报告（默认 `.clean`，接入脱敏管线后记录实时命中统计）。
    let sanitizationReport: ExportSanitizationReport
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

    /// 将 Markdown 文本编译为 100% 内联 CSS 的微信公众号 `<section style="...">` 富文本。
    static func format(
        markdown: String,
        options: WeChatFormattingOptions = WeChatFormattingOptions()
    ) -> WeChatFormattedArticle {
        compile(
            markdown: markdown,
            options: options,
            tokens: .baseline,
            sanitizationReport: .clean
        )
    }

    /// 核心编译管线（供默认入口与皮肤/圆桌扩展复用）。
    static func compile(
        markdown: String,
        options: WeChatFormattingOptions,
        tokens: StyleTokens,
        sanitizationReport: ExportSanitizationReport,
        headerHTML: String = "",
        roundtableHTML: String = ""
    ) -> WeChatFormattedArticle {
        var collector = FootnoteCollector(
            extractMarkdownLinks: options.extractExternalLinksToFootnotes,
            extractBareURLs: options.extractExternalLinksToFootnotes && options.extractBareURLsToFootnotes
        )

        let bodyHTML = renderMarkdownBlocks(
            markdown,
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
            inlineHTML: fullHTML,
            plainTextFallback: plainText,
            footnotes: collector.footnotes,
            estimatedReadingMinutes: readingMinutes,
            characterCount: charCount,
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
                output.append(renderHeading(level: heading.level, html: titleHTML, tokens: tokens))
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

    private static func renderHeading(level: Int, html: String, tokens: StyleTokens) -> String {
        switch level {
        case 1:
            let container = [
                "margin:26px 0 18px 0",
                "padding:10px 14px",
                "background-color:\(tokens.accentSoftBgHex)",
                "border-left:4px solid \(tokens.primaryHex)",
                "border-radius:6px"
            ].joined(separator: ";") + ";"
            let textStyle = [
                "margin:0",
                "font-size:20px",
                "font-weight:700",
                "line-height:1.4",
                "color:\(tokens.secondaryHex)",
                "letter-spacing:0.03em"
            ].joined(separator: ";") + ";"
            return "<section style=\"\(container)\"><h1 style=\"\(textStyle)\">\(html)</h1></section>"

        case 2:
            let container = [
                "margin:24px 0 14px 0",
                "padding-bottom:8px",
                "border-bottom:2px solid \(tokens.primaryHex)"
            ].joined(separator: ";") + ";"
            let badge = [
                "display:inline-block",
                "width:6px",
                "height:16px",
                "margin-right:8px",
                "vertical-align:-2px",
                "background-color:\(tokens.primaryHex)",
                "border-radius:3px"
            ].joined(separator: ";") + ";"
            let textStyle = [
                "margin:0",
                "font-size:17px",
                "font-weight:700",
                "line-height:1.45",
                "color:\(tokens.secondaryHex)"
            ].joined(separator: ";") + ";"
            return "<section style=\"\(container)\"><h2 style=\"\(textStyle)\"><span style=\"\(badge)\"></span>\(html)</h2></section>"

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

    private static func renderBlockquote(
        _ lines: [String],
        tokens: StyleTokens,
        collector: inout FootnoteCollector
    ) -> String {
        let nonEmpty = lines.map { $0.trimmingCharacters(in: .whitespaces) }
        let body = nonEmpty
            .map { line in
                line.isEmpty ? "<br>" : renderInline(line, tokens: tokens, collector: &collector)
            }
            .joined(separator: "<br>")

        let boxStyle = [
            "margin:18px 0",
            "padding:14px 16px",
            "background-color:\(tokens.quoteBgHex)",
            "border-left:4px solid \(tokens.primaryHex)",
            "border-radius:0 8px 8px 0",
            "color:\(tokens.mutedTextHex)",
            "font-size:\(max(14, tokens.fontSizePx - 1))px",
            "line-height:\(String(format: "%.2f", tokens.lineHeight))"
        ].joined(separator: ";") + ";"

        return "<blockquote style=\"\(boxStyle)\"><p style=\"margin:0;padding:0;\">\(body)</p></blockquote>"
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
        let escaped = escapeHTML(code)
            .replacingOccurrences(of: "  ", with: "&nbsp;&nbsp;")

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
            "display:flex",
            "align-items:center",
            "justify-content:space-between"
        ].joined(separator: ";") + ";"

        let dotBase = "display:inline-block;width:9px;height:9px;border-radius:50%;margin-right:6px;"
        let dots = """
        <span style="display:inline-block;"><span style="\(dotBase)background-color:#EF4444;"></span><span style="\(dotBase)background-color:#F59E0B;"></span><span style="\(dotBase)background-color:#10B981;margin-right:0;"></span></span>
        """
        let langText = language.isEmpty ? "CODE" : escapeHTML(language.uppercased())
        let langStyle = "font-size:11px;font-weight:600;color:#94A3B8;font-family:Menlo,Monaco,Consolas,monospace;letter-spacing:0.06em;"

        let preStyle = [
            "margin:0",
            "padding:14px 14px",
            "overflow-x:auto",
            "background-color:\(tokens.codeBgHex)",
            "color:\(tokens.codeTextHex)",
            "font-family:Menlo,Monaco,Consolas,'Courier New',monospace",
            "font-size:13px",
            "line-height:1.6",
            "white-space:pre-wrap",
            "word-break:break-all"
        ].joined(separator: ";") + ";"

        let codeStyle = "font-family:Menlo,Monaco,Consolas,'Courier New',monospace;color:\(tokens.codeTextHex);background:transparent;"

        return """
        <section style="\(containerStyle)">
        <section style="\(headerStyle)">\(dots)<span style="\(langStyle)">\(langText)</span></section>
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
            "margin:6px 0",
            "font-size:12px",
            "line-height:1.65",
            "color:\(tokens.mutedTextHex)",
            "word-break:break-all"
        ].joined(separator: ";") + ";"

        let badgeStyle = [
            "display:inline-block",
            "margin-right:6px",
            "padding:0 5px",
            "border-radius:3px",
            "background-color:\(tokens.accentSoftBgHex)",
            "color:\(tokens.primaryHex)",
            "font-weight:700",
            "font-size:11px"
        ].joined(separator: ";") + ";"

        let rowsHTML = footnotes.map { ref in
            let escLabel = escapeHTML(ref.label)
            let escURL = escapeHTML(ref.url)
            return "<p style=\"\(itemStyle)\"><span style=\"\(badgeStyle)\">[\(ref.index)]</span><strong style=\"color:\(tokens.bodyTextHex);font-weight:600;\">\(escLabel)</strong>：<span style=\"color:\(tokens.primaryHex);\">\(escURL)</span></p>"
        }.joined(separator: "\n")

        return """
        <section style="\(cardStyle)">
        <p style="\(headingStyle)">参考链接</p>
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
