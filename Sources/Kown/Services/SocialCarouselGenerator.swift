import Foundation

// MARK: - 社媒内容残留清洗与金句打分共享引擎

/// 跨工坊复用的社媒文本净化器：
/// 彻底清除 AI 回答中残留的 Markdown 表格管道符、LaTeX 公式定界符与命令、HTML 注释/标签、
/// 引用脚注与冗余装饰符号，避免直接裸露在小红书轮播卡片、海报、串推与口播稿上。
enum SocialTextSanitizer: Sendable {

    /// 检测是否为 Markdown 表格对齐分隔行（如 `|---|:---:|---:|` 或 `--- | ---`）。
    static func isMarkdownTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("-"), trimmed.contains("|") else { return false }
        let stripped = trimmed
            .trimmingCharacters(in: CharacterSet(charactersIn: "|"))
            .trimmingCharacters(in: .whitespaces)
        guard !stripped.isEmpty else { return false }
        let cells = stripped.components(separatedBy: "|")
        return !cells.isEmpty && cells.allSatisfy { cell in
            let c = cell.trimmingCharacters(in: .whitespaces)
            guard c.count >= 2 else { return false }
            return c.allSatisfy { $0 == "-" || $0 == ":" }
                && c.filter({ $0 == "-" }).count >= 2
        }
    }

    /// 检测是否为 Markdown 分隔线（`---` / `***` / `___`）。
    static func isHorizontalRule(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count >= 3 else { return false }
        let noSpaces = trimmed.filter { !$0.isWhitespace }
        guard noSpaces.count >= 3, let first = noSpaces.first else { return false }
        return (first == "-" || first == "*" || first == "_") && noSpaces.allSatisfy { $0 == first }
    }

    /// 检测是否为 Markdown 脚注定义行（如 `[^1]: https://...` 或 `[1]: 参考来源`）。
    static func isFootnoteDefinitionLine(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.range(of: #"^\[\^?[^\]]{1,24}\]:\s*.+"#, options: .regularExpression) != nil
    }

    /// 将 Markdown 表格转换为可读列表行（彻底消除 `|---|---|` 与裸管道符泄露）。
    static func convertMarkdownTables(
        _ raw: String,
        bulletPrefix: String = "- "
    ) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")
        var output: [String] = []
        var idx = 0

        while idx < lines.count {
            let line = lines[idx]
            let trimmed = line.trimmingCharacters(in: .whitespaces)

            // 识别标准 Markdown 表格：header 行 + separator 行 + 至少 0 行 data
            if trimmed.contains("|"),
               idx + 1 < lines.count,
               isMarkdownTableSeparator(lines[idx + 1]) {
                let headers = splitTableCells(trimmed)
                idx += 2
                var emittedRows = 0
                while idx < lines.count {
                    let rowTrimmed = lines[idx].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || !rowTrimmed.contains("|") {
                        break
                    }
                    if isMarkdownTableSeparator(rowTrimmed) {
                        idx += 1
                        continue
                    }
                    let cells = splitTableCells(rowTrimmed)
                    if !cells.isEmpty {
                        let readable = formatTableRow(headers: headers, cells: cells)
                        if !readable.isEmpty {
                            output.append("\(bulletPrefix)\(readable)")
                            emittedRows += 1
                        }
                    }
                    idx += 1
                }
                if emittedRows == 0 && !headers.isEmpty {
                    output.append("\(bulletPrefix)\(headers.joined(separator: " · "))")
                }
                continue
            }

            // 独立残余表格分隔线直接丢弃
            if isMarkdownTableSeparator(trimmed) {
                idx += 1
                continue
            }

            // 残余无表头的单行管道表格（形如 `| 项A | 项B |`）
            if trimmed.hasPrefix("|") && trimmed.hasSuffix("|") && trimmed.filter({ $0 == "|" }).count >= 2 {
                let cells = splitTableCells(trimmed)
                if !cells.isEmpty {
                    output.append("\(bulletPrefix)\(cells.joined(separator: "："))")
                    idx += 1
                    continue
                }
            }

            output.append(line)
            idx += 1
        }

        return output.joined(separator: "\n")
    }

    private static func splitTableCells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") { s.removeLast() }
        // 保护转义管道符 \|
        let placeholder = "\u{E000}"
        let safe = s.replacingOccurrences(of: "\\|", with: placeholder)
        return safe
            .components(separatedBy: "|")
            .map {
                $0.replacingOccurrences(of: placeholder, with: "/")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            .filter { !$0.isEmpty }
    }

    private static func formatTableRow(headers: [String], cells: [String]) -> String {
        guard let first = cells.first else { return "" }
        if cells.count == 1 { return first }
        if cells.count == 2 {
            return "\(first)：\(cells[1])"
        }
        var details: [String] = []
        for col in 1..<cells.count {
            let value = cells[col]
            if col < headers.count, !headers[col].isEmpty, headers[col].count <= 8 {
                details.append("\(headers[col]) \(value)")
            } else {
                details.append(value)
            }
        }
        return "\(first)：\(details.joined(separator: "，"))"
    }

    /// 清除 HTML 注释、常见内联标签并解码 HTML 实体。
    static func stripHTMLCommentsAndTags(_ raw: String, preserveLineBreaks: Bool = false) -> String {
        var text = raw
        // 1. 移除 HTML 注释 <!-- ... -->
        text = text.replacingOccurrences(
            of: #"<!--[\s\S]*?-->"#,
            with: "",
            options: .regularExpression
        )
        // 2. 移除 script/style 块
        text = text.replacingOccurrences(
            of: #"<(script|style)\b[^>]*>[\s\S]*?</\1>"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        // 3. <br> / </p> / </div> / </li> 转为换行或空格
        let breakReplacement = preserveLineBreaks ? "\n" : " "
        text = text.replacingOccurrences(
            of: #"<br\s*/?>|</(?:p|div|li|tr|h[1-6])>"#,
            with: breakReplacement,
            options: [.regularExpression, .caseInsensitive]
        )
        // 4. 剥离成对或自闭合 HTML 标签（保留数学小于号如 `a < b`：标签名需以字母或 / 开头）
        text = text.replacingOccurrences(
            of: #"</?[A-Za-z][A-Za-z0-9:-]*(?:\s+[^<>]*?)?/?>"#,
            with: "",
            options: .regularExpression
        )
        // 5. 解码高频 HTML 实体
        let entities: [(String, String)] = [
            ("&nbsp;", " "),
            ("&amp;", "&"),
            ("&lt;", "<"),
            ("&gt;", ">"),
            ("&quot;", "\""),
            ("&#39;", "'"),
            ("&#x27;", "'"),
            ("&apos;", "'"),
            ("&mdash;", "—"),
            ("&ndash;", "–"),
            ("&hellip;", "…")
        ]
        for (entity, decoded) in entities {
            if text.contains(entity) {
                text = text.replacingOccurrences(of: entity, with: decoded)
            }
        }
        return text
    }

    /// 将 LaTeX 数学公式（`$$...$$` / `$...$` / `\[...\]` / `\(...\)`）转为清爽可读的 Unicode 文本，
    /// 同时保护常规货币金额（如 `$20`、`$19.99`）不被误删。
    static func humanizeLaTeX(_ raw: String) -> String {
        guard raw.contains("$") || raw.contains("\\(") || raw.contains("\\[") || raw.contains("\\frac") else {
            return raw
        }
        var text = raw

        // 1. 块级公式 $$...$$ 与 \[...\]
        text = replaceMatches(pattern: #"\$\$([\s\S]*?)\$\$"#, in: text) { inner in
            simplifyLaTeXExpression(inner)
        }
        text = replaceMatches(pattern: #"\\\[([\s\S]*?)\\\]"#, in: text) { inner in
            simplifyLaTeXExpression(inner)
        }
        // 2. 行内公式 \(...\)
        text = replaceMatches(pattern: #"\\\(([^\n]*?)\\\)"#, in: text) { inner in
            simplifyLaTeXExpression(inner)
        }
        // 3. 行内公式 $...$（排除前后空白的货币写法，且内部不能仅为纯数字/逗号/小数点）
        text = replaceMatches(pattern: #"(?<!\\)\$(?!\s)([^\$\n]{1,120}?)(?<!\s)\$"#, in: text) { inner in
            let trimmed = inner.trimmingCharacters(in: .whitespaces)
            // 若像是货币跨度（如 "$20 到 $50" 被错误匹配为 "20 到 "），跳过不误伤
            let looksLikeCurrencyBridge = trimmed.range(of: #"^\d+(?:\.\d+)?\s*[\p{Han}a-zA-Z]"#, options: .regularExpression) != nil
                && !trimmed.contains("\\")
                && !trimmed.contains("=")
                && !trimmed.contains("^")
                && !trimmed.contains("_")
            if looksLikeCurrencyBridge {
                return "$\(inner)$"
            }
            return simplifyLaTeXExpression(trimmed)
        }
        return text
    }

    private static func simplifyLaTeXExpression(_ expr: String) -> String {
        var s = expr.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return "" }

        // \frac{a}{b} -> a/b
        for _ in 0..<3 {
            let next = s.replacingOccurrences(
                of: #"\\(?:d|t)?frac\{([^{}]+)\}\{([^{}]+)\}"#,
                with: "($1/$2)",
                options: .regularExpression
            )
            if next == s { break }
            s = next
        }
        // \sqrt{x} -> √(x)
        s = s.replacingOccurrences(of: #"\\sqrt\{([^{}]+)\}"#, with: "√($1)", options: .regularExpression)
        // \text{...} / \mathrm{...} / \mathbf{...} / \textit{...} / \operatorname{...}
        s = s.replacingOccurrences(
            of: #"\\(?:text|mathrm|mathbf|mathit|textit|textbf|operatorname|mathbb)\{([^{}]*)\}"#,
            with: "$1",
            options: .regularExpression
        )
        // \left / \right 修饰符
        s = s.replacingOccurrences(of: #"\\(?:left|right)\b"#, with: "", options: .regularExpression)

        let symbolMap: [(String, String)] = [
            ("\\rightarrow", "→"), ("\\leftarrow", "←"), ("\\Rightarrow", "⇒"),
            ("\\leftrightarrow", "↔"), ("\\to", "→"),
            ("\\approx", "≈"), ("\\times", "×"), ("\\cdot", "·"), ("\\div", "÷"),
            ("\\leq", "≤"), ("\\le", "≤"), ("\\geq", "≥"), ("\\ge", "≥"),
            ("\\neq", "≠"), ("\\ne", "≠"), ("\\pm", "±"), ("\\infty", "∞"),
            ("\\sum", "∑"), ("\\prod", "∏"), ("\\int", "∫"), ("\\partial", "∂"),
            ("\\in", "∈"), ("\\subset", "⊂"), ("\\cup", "∪"), ("\\cap", "∩"),
            ("\\alpha", "α"), ("\\beta", "β"), ("\\gamma", "γ"), ("\\delta", "δ"),
            ("\\Delta", "Δ"), ("\\epsilon", "ε"), ("\\theta", "θ"), ("\\lambda", "λ"),
            ("\\mu", "μ"), ("\\pi", "π"), ("\\sigma", "σ"), ("\\omega", "ω"), ("\\Omega", "Ω"),
            ("\\%", "%"), ("\\_", "_"), ("\\,", " "), ("\\;", " "), ("\\quad", " ")
        ]
        for (cmd, uni) in symbolMap {
            if s.contains(cmd) {
                s = s.replacingOccurrences(of: cmd, with: uni)
            }
        }
        // 清理残余单层花括号与反斜杠命令前缀
        s = s.replacingOccurrences(of: #"\\([A-Za-z]+)"#, with: "$1", options: .regularExpression)
        s = s.replacingOccurrences(of: "{", with: "")
        s = s.replacingOccurrences(of: "}", with: "")
        // 去掉多余最外层括号如 (a/b) -> a/b（仅当整串被单对括号包裹时）
        if s.hasPrefix("(") && s.hasSuffix(")") && s.filter({ $0 == "(" }).count == 1 {
            s = String(s.dropFirst().dropLast())
        }
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 剥离脚注定义行与行内脚注标记（`[^1]`、`[^note]`、孤立文献上标 `[1]` / `[2, 3]`）。
    static func stripFootnotes(_ raw: String) -> String {
        let lines = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .filter { !isFootnoteDefinitionLine($0) }
        var text = lines.joined(separator: "\n")
        // 行内 [^1] / [^ref]
        text = text.replacingOccurrences(
            of: #"\[\^[^\]]{1,24}\]"#,
            with: "",
            options: .regularExpression
        )
        // 行内学术数字引用 [1] / [1, 2] / [1-3]（不匹配紧跟 "(" 的 Markdown 链接）
        text = text.replacingOccurrences(
            of: #"(?<!\])\[(\d{1,3}(?:\s*[,，\-–]\s*\d{1,3})*)\](?!\()"#,
            with: "",
            options: .regularExpression
        )
        return text
    }

    /// 面向卡片/海报/社媒短文案的行内全量清洗（清 HTML/LaTeX/脚注/图片/链接/强调/多余空白）。
    static func cleanInlineForCard(_ raw: String, preserveURLs: Bool = false) -> String {
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        text = stripHTMLCommentsAndTags(text, preserveLineBreaks: false)
        text = stripFootnotes(text)
        text = humanizeLaTeX(text)
        // 先处理图片 ![alt](url)，避免残留感叹号 `!`
        text = text.replacingOccurrences(
            of: #"!\[([^\]]*)\]\([^\)]+\)"#,
            with: "$1",
            options: .regularExpression
        )
        // 再处理 Markdown 链接 [text](url)
        if preserveURLs {
            text = text.replacingOccurrences(
                of: #"\[([^\]]+)\]\((https?://[^\)\s]+)\)"#,
                with: "$1 $2",
                options: .regularExpression
            )
            text = text.replacingOccurrences(
                of: #"\[([^\]]+)\]\([^\)]+\)"#,
                with: "$1",
                options: .regularExpression
            )
        } else {
            text = text.replacingOccurrences(
                of: #"\[([^\]]+)\]\([^\)]+\)"#,
                with: "$1",
                options: .regularExpression
            )
        }
        // 清理 Markdown 标题前缀与引用符（单行或内嵌）
        text = text.replacingOccurrences(
            of: #"(?m)^\s{0,3}(?:#{1,6}\s+|>\s*)"#,
            with: "",
            options: .regularExpression
        )
        // 清理粗体/删除线/反引号
        text = text.replacingOccurrences(of: "**", with: "")
        text = text.replacingOccurrences(of: "__", with: "")
        text = text.replacingOccurrences(of: "~~", with: "")
        text = text.replacingOccurrences(of: "`", with: "")
        // 清理单星号斜体 *word*（不影响数学乘号 2 * 3）
        text = text.replacingOccurrences(
            of: #"(?<!\*)\*([^\s\*][^\*\n]{0,60}?[^\s\*]|[^\s\*])\*(?!\*)"#,
            with: "$1",
            options: .regularExpression
        )
        // 清理单下划线斜体 _word_（保护 snake_case 变量名）
        text = text.replacingOccurrences(
            of: #"(?<![A-Za-z0-9_])_([^\s_][^_\n]{0,60}?[^\s_]|[^\s_])_(?![A-Za-z0-9_])"#,
            with: "$1",
            options: .regularExpression
        )
        // 清理残留独立表格管道符
        text = text.replacingOccurrences(
            of: #"\s*\|\s*"#,
            with: " · ",
            options: .regularExpression
        )
        text = text.replacingOccurrences(
            of: #"\s+"#,
            with: " ",
            options: .regularExpression
        )
        return text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "·|")))
    }

    /// 面向多行段落的社媒净化（保留段落换行与裸 URL，清除表格管道、HTML、LaTeX 与脚注）。
    static func cleanMultilineForSocial(_ raw: String, preserveURLs: Bool = true) -> String {
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        text = stripHTMLCommentsAndTags(text, preserveLineBreaks: true)
        text = stripFootnotes(text)
        text = convertMarkdownTables(text, bulletPrefix: "• ")
        text = humanizeLaTeX(text)

        let cleanedLines = text
            .components(separatedBy: "\n")
            .compactMap { line -> String? in
                let trimmed = line.trimmingCharacters(in: .whitespaces)
                if trimmed.isEmpty { return "" }
                if isHorizontalRule(trimmed) || isMarkdownTableSeparator(trimmed) { return nil }
                var s = trimmed
                s = s.replacingOccurrences(of: #"!\[([^\]]*)\]\([^\)]+\)"#, with: "$1", options: .regularExpression)
                if preserveURLs {
                    s = s.replacingOccurrences(
                        of: #"\[([^\]]+)\]\((https?://[^\)\s]+)\)"#,
                        with: "$1 $2",
                        options: .regularExpression
                    )
                }
                s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1", options: .regularExpression)
                s = s.replacingOccurrences(of: #"^#{1,6}\s+"#, with: "", options: .regularExpression)
                s = s.replacingOccurrences(of: "**", with: "")
                s = s.replacingOccurrences(of: "__", with: "")
                s = s.replacingOccurrences(of: "~~", with: "")
                s = s.replacingOccurrences(
                    of: #"(?<!\*)\*([^\s\*][^\*\n]{0,60}?[^\s\*]|[^\s\*])\*(?!\*)"#,
                    with: "$1",
                    options: .regularExpression
                )
                return s.trimmingCharacters(in: .whitespaces)
            }

        var merged = cleanedLines.joined(separator: "\n")
        while merged.contains("\n\n\n") {
            merged = merged.replacingOccurrences(of: "\n\n\n", with: "\n\n")
        }
        return merged.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 识别低信息量的 AI 套话垫句或代码占位符，避免被选为封面金句或核心观点。
    static func isAIPreambleOrPlaceholder(_ sentence: String) -> Bool {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count < 5 { return true }
        let boilerplatePrefixes = [
            "好的，", "好的,", "当然，", "当然,", "没问题，", "以下为您", "下面为您",
            "下面我将", "以下是", "下面我们来", "作为一名AI", "作为一个人工智能",
            "作为大语言模型", "希望以上内容", "希望这对您", "希望以上回答",
            "如果你还有其他问题", "欢迎随时向我提问", "完整代码片段见原文", "（完整代码片段"
        ]
        if boilerplatePrefixes.contains(where: { trimmed.hasPrefix($0) }) {
            return true
        }
        return trimmed.contains("完整代码片段见原文")
            || trimmed.contains("希望以上内容对您有所帮助")
            || trimmed.contains("作为一名AI")
            || trimmed.contains("作为大语言模型")
    }

    /// 评估一句候选金句在社媒卡片/海报中的传播穿透力（分值越高越适合作为荧光金句）。
    static func scoreQuotePunchiness(_ sentence: String) -> Int {
        let trimmed = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isAIPreambleOrPlaceholder(trimmed) else { return -100 }
        var score = 40
        let len = trimmed.count
        if (12...34).contains(len) {
            score += 28
        } else if (8...46).contains(len) {
            score += 14
        } else {
            score -= 10
        }
        // 含具体数字或百分比更具说服力
        if trimmed.range(of: #"\d+(?:\.\d+)?%?"#, options: .regularExpression) != nil {
            score += 14
        }
        // 含反转/判断/核心洞察锚点词
        let punchMarkers = [
            "但", "反而", "真正", "核心", "关键", "本质", "不是", "而是", "千万别",
            "不要", "不能", "必须", "差距", "翻倍", "避坑", "底线", "分水岭", "优先", "直接"
        ]
        let markerHits = punchMarkers.filter { trimmed.contains($0) }.count
        score += min(24, markerHits * 8)
        // 轻度惩罚残留官腔套话
        let clichePenalties = ["总而言之", "综上所述", "值得注意的是", "赋能", "抓手", "颗粒度"]
        for cliche in clichePenalties where trimmed.contains(cliche) {
            score -= 18
        }
        return score
    }

    private static func replaceMatches(
        pattern: String,
        in text: String,
        transform: (String) -> String
    ) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let ns = text as NSString
        let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return text }
        let mutable = NSMutableString(string: text)
        for match in matches.reversed() {
            guard match.numberOfRanges >= 2 else { continue }
            let inner = ns.substring(with: match.range(at: 1))
            let replacement = transform(inner)
            mutable.replaceCharacters(in: match.range(at: 0), with: replacement)
        }
        return mutable as String
    }
}

/// 社媒轮播图双引擎生成器：
/// 1. 零延迟本地语义拆页引擎：毫秒级将任意长回答或多模型议会结果按语义边界与单页 ≤110 字阅读预算
///    自动拆分为 4～9 张高信息密度轮播卡片，并即时生成配套种草文案与 10 个 `#话题标签`；
/// 2. 可选流式大模型种草文案改写引擎：调用当前启用 LLM（`ProviderRegistry.client(for:)`）流式改写为
///    高点击爆款标题 + Emoji 种草正文 + 10 个精准 `#话题标签`。
enum SocialCarouselGenerator {

    /// 单页最佳阅读字数上限。
    static let maxBodyCharsPerSlide: Int = SocialCarouselSlideKind.recommendedMaxBodyChars
    /// 自动拆页最少/最多卡片数。
    static let minSlides: Int = SocialCarouselDeck.minimumAutoSlideCount
    static let maxSlides: Int = SocialCarouselDeck.maximumAutoSlideCount

    /// 常见高质量社媒兜底标签池（用于在关键词不足 10 个时精准补齐）。
    private static let fallbackTagPool: [String] = [
        "AI工具",
        "效率神器",
        "小红书干货",
        "思维升级",
        "多模型对比",
        "AI实测",
        "知识整理",
        "实用技巧",
        "打工人必备",
        "数码科技",
        "深度思考",
        "学习笔记"
    ]

    /// 领域关键词到精准 `#话题标签` 的映射表。
    private static let domainTagRules: [(pattern: String, tags: [String])] = [
        ("代码|编程|架构|swift|python|数据库|微服务|算法|前端|后端|开发", ["程序员", "技术干货", "AI编程", "架构设计"]),
        ("食物|米饭|隔夜|健康|饮食|营养|热量|减脂|睡眠|医学", ["生活常识", "健康科普", "饮食安全", "避坑指南"]),
        ("理财|投资|基金|股票|省钱|成本|预算|副业|赚钱|商业", ["商业思维", "搞钱思路", "消费决策", "避坑指南"]),
        ("写作|文案|小红书|自媒体|流量|运营|爆款|选题|内容", ["自媒体运营", "爆款文案", "内容创作", "涨粉干货"]),
        ("学习|读书|考试|考研|英语|记忆|笔记|论文|研究", ["高效学习", "读书笔记", "学习方法", "自我提升"]),
        ("职场|面试|简历|管理|沟通|汇报|晋升|效率|时间管理", ["职场干货", "高效工作", "时间管理", "职场成长"]),
        ("设计|美学|排版|摄影|配色|杂志|海报|UI|UX", ["平面设计", "排版灵感", "视觉美学", "设计干货"]),
        ("旅行|攻略|酒店|机票|出行|城市|美食|探店", ["旅行攻略", "城市探索", "避坑指南", "生活方式"]),
        ("AI|模型|GPT|Claude|Gemini|DeepSeek|大模型|提示词|Prompt", ["AI大模型", "多AI对比", "AI提示词", "科技前沿"])
    ]

    // MARK: - 1. 零延迟本地智能拆页引擎

    /// 从任意单模型或多模型 `Turn` 毫秒级生成 4～9 张高密度轮播卡片与配套文案。
    static func generateDeck(
        from turn: Turn,
        mode: ConversationMode,
        conversationTitle: String = "",
        aspectRatio: SocialCarouselAspectRatio = .xiaohongshu3x4,
        theme: SocialCarouselTheme = .creamMagazine,
        author: SocialCarouselAuthorSignature = SocialCarouselAuthorSignature(),
        sanitizePII: Bool = ExportSanitizer.isDefaultEnabled
    ) -> SocialCarouselDeck {
        let prompt = cleanInlineText(turn.prompt)
        let titleSeed = !prompt.isEmpty ? prompt : cleanInlineText(conversationTitle)
        let panelEntries = extractTurnEntries(from: turn, mode: mode)

        // 若存在 2 家及以上模型有效回答，走多模型议会/对比专属拆页管线
        let nonEmptyEntries = panelEntries.filter { !$0.cleanedText.isEmpty }
        if nonEmptyEntries.count >= 2 {
            return buildMultiModelDeck(
                turn: turn,
                mode: mode,
                titleSeed: titleSeed,
                entries: nonEmptyEntries,
                aspectRatio: aspectRatio,
                theme: theme,
                author: author,
                sanitizePII: sanitizePII
            )
        }

        // 单模型长回答：优先取合成终稿 > 主席总结 > 唯一模型正文
        let primaryRaw = [
            turn.synthesizedConclusion?.text,
            turn.chairSummary,
            turn.summaryText,
            nonEmptyEntries.first?.rawText
        ]
        .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
        .first(where: { !$0.isEmpty }) ?? ""

        let singleModelPoints: [SocialCarouselAIPoint] = nonEmptyEntries.first.map { entry in
            [
                SocialCarouselAIPoint(
                    modelName: entry.displayName,
                    stanceBadge: "核心回应",
                    summary: clampText(firstMeaningfulSentence(entry.cleanedText), maxChars: 48),
                    isHighlighted: false
                )
            ]
        } ?? []

        var deck = generateDeck(
            title: titleSeed.isEmpty ? "Kown 高密度图文笔记" : titleSeed,
            rawText: primaryRaw,
            prompt: prompt,
            aiPerspectives: singleModelPoints,
            mode: mode,
            aspectRatio: aspectRatio,
            theme: theme,
            author: author,
            sanitizePII: sanitizePII
        )
        deck.sourceTurnID = turn.id
        return deck
    }

    /// 从任意长文本 / Markdown 毫秒级生成 4～9 张高密度轮播卡片与配套文案。
    static func generateDeck(
        title: String,
        rawText: String,
        prompt: String? = nil,
        aiPerspectives: [SocialCarouselAIPoint] = [],
        mode: ConversationMode = .direct,
        aspectRatio: SocialCarouselAspectRatio = .xiaohongshu3x4,
        theme: SocialCarouselTheme = .creamMagazine,
        author: SocialCarouselAuthorSignature = SocialCarouselAuthorSignature(),
        sanitizePII: Bool = ExportSanitizer.isDefaultEnabled
    ) -> SocialCarouselDeck {
        let cleanTitle = cleanInlineText(title.isEmpty ? (prompt ?? "") : title)
        let effectiveTitle = cleanTitle.isEmpty ? "值得收藏的高密度干货" : cleanTitle
        let parsed = parseMarkdownBlocks(rawText)

        // Slide 1: 封面爆款钩子页
        let coverTitle = craftCoverHookTitle(from: effectiveTitle, isMultiModel: aiPerspectives.count >= 2)
        let coverSubtitle = craftCoverSubtitle(
            prompt: prompt ?? effectiveTitle,
            parsed: parsed,
            modelCount: aiPerspectives.count
        )
        let coverQuote = extractHighlightQuote(from: parsed.allSentences, fallback: effectiveTitle)
        let coverSlide = SocialCarouselSlide(
            kind: .coverHook,
            kicker: aiPerspectives.count >= 2 ? "多 AI 实测笔记" : "高密度干货拆解",
            title: coverTitle,
            subtitle: coverSubtitle,
            body: "",
            highlightQuote: coverQuote,
            showsSwipeHint: true
        )

        // Slide 2: 核心结论速览页
        let verdictBody = craftVerdictBody(parsed: parsed, fallbackTitle: effectiveTitle)
        let verdictQuote = extractSecondaryQuote(from: parsed.allSentences, excluding: coverQuote)
            ?? clampText(firstMeaningfulSentence(verdictBody), maxChars: 34)
        let verdictSlide = SocialCarouselSlide(
            kind: .verdictOverview,
            kicker: "01 · 核心结论",
            title: "先说结论：一眼抓重点",
            subtitle: clampText(effectiveTitle, maxChars: 34),
            body: clampText(verdictBody, maxChars: maxBodyCharsPerSlide),
            highlightQuote: verdictQuote,
            showsSwipeHint: true
        )

        // Middle Slides (目标最终总页数 4～9，故中间页预算为 1～6 页)
        let maxMiddleSlides = maxSlides - 3
        var middleSlides: [SocialCarouselSlide] = []

        // 优先放置多 AI 观点页（若有 >=2 个观点）
        if aiPerspectives.count >= 2 {
            let groupedAI = groupAIPointsWithinBudget(aiPerspectives, maxCharsPerSlide: maxBodyCharsPerSlide)
            for (idx, group) in groupedAI.prefix(max(1, maxMiddleSlides - 1)).enumerated() {
                middleSlides.append(
                    SocialCarouselSlide(
                        kind: .aiPerspective,
                        kicker: "多 AI 观点 \(String(format: "%02d", idx + 1))",
                        title: idx == 0 ? "多家 AI 视角正面拆解" : "更多 AI 补充视角",
                        subtitle: "横向对比差异，避免单一盲区",
                        aiPoints: group,
                        highlightQuote: group.first(where: \.isHighlighted)?.summary
                            ?? clampText(group.first?.summary ?? "", maxChars: 30),
                        showsSwipeHint: true
                    )
                )
            }
        }

        // 将提取到的干货要点列表与语义段落拆分为干货清单 / 深度拆解页
        let remainingBudget = max(0, maxMiddleSlides - middleSlides.count)
        if remainingBudget > 0 {
            let contentSlides = buildContentMiddleSlides(
                parsed: parsed,
                skipFirstParagraph: true,
                maxCount: remainingBudget
            )
            middleSlides.append(contentsOf: contentSlides)
        }

        // 兜底保证至少有 1 张干货清单中间页（从而整套至少 4 张卡片）
        if middleSlides.isEmpty {
            let fallbackBullets = synthesizeFallbackChecklist(from: parsed, title: effectiveTitle)
            middleSlides.append(
                SocialCarouselSlide(
                    kind: .actionChecklist,
                    kicker: "实操干货清单",
                    title: "立刻能用上的关键步骤",
                    subtitle: "建议收藏对照执行",
                    bulletPoints: fallbackBullets,
                    highlightQuote: fallbackBullets.first ?? "抓住核心原则，少走 80% 弯路",
                    showsSwipeHint: true
                )
            )
        }

        // Last Slide: 互动尾页
        let outroSlide = buildInteractiveOutroSlide(
            title: effectiveTitle,
            parsed: parsed,
            isMultiModel: aiPerspectives.count >= 2
        )

        var slides = [coverSlide, verdictSlide] + middleSlides + [outroSlide]
        if slides.count > maxSlides {
            slides = Array(slides.prefix(maxSlides - 1)) + [outroSlide]
        }
        slides = normalizeSlideBudget(slides)

        let caption = generateLocalCaption(
            title: effectiveTitle,
            rawText: rawText,
            slides: slides,
            mode: mode
        )

        return SocialCarouselDeck(
            sourceTitle: effectiveTitle,
            sourceMode: mode,
            aspectRatio: aspectRatio,
            theme: theme,
            slides: slides,
            caption: caption,
            author: author,
            sanitizePII: sanitizePII
        )
    }

    // MARK: - 2. 多模型议会 / 对比专属拆页管线

    private struct TurnModelEntry {
        let id: String
        let displayName: String
        let rawText: String
        let cleanedText: String
    }

    private static func buildMultiModelDeck(
        turn: Turn,
        mode: ConversationMode,
        titleSeed: String,
        entries: [TurnModelEntry],
        aspectRatio: SocialCarouselAspectRatio,
        theme: SocialCarouselTheme,
        author: SocialCarouselAuthorSignature,
        sanitizePII: Bool
    ) -> SocialCarouselDeck {
        let effectiveTitle = titleSeed.isEmpty ? "多 AI 深度对比结论" : titleSeed
        let glance = PosterGlanceBuilder.build(from: turn, mode: mode, labelMode: .realModel)

        // 将各模型映射为 SocialCarouselAIPoint
        let aiPoints: [SocialCarouselAIPoint] = glance.cards.enumerated().map { idx, card in
            let fallbackEntry = idx < entries.count ? entries[idx] : nil
            let cleanRationale = cleanInlineText(card.rationale)
            let detailSentence: String
            if !cleanRationale.isEmpty && !SocialTextSanitizer.isAIPreambleOrPlaceholder(cleanRationale) {
                detailSentence = cleanRationale
            } else {
                let fallbackText = fallbackEntry?.cleanedText ?? ""
                let fallbackBlocks = parseMarkdownBlocks(fallbackText)
                let bestQuote = extractHighlightQuote(
                    from: fallbackBlocks.allSentences + fallbackBlocks.bullets,
                    fallback: firstMeaningfulSentence(fallbackText)
                )
                detailSentence = bestQuote.isEmpty ? cleanRationale : bestQuote
            }
            let badge: String
            if card.hasError {
                badge = "响应异常"
            } else if card.isDissenting {
                badge = "异议 · \(card.verdict)"
            } else {
                badge = card.verdict
            }
            return SocialCarouselAIPoint(
                modelName: card.realDisplayName,
                stanceBadge: clampText(badge, maxChars: 12),
                summary: clampText(detailSentence, maxChars: 44),
                isHighlighted: card.isDissenting
            )
        }

        // Slide 1: 封面爆款钩子页
        let cleanBannerSummary = cleanInlineText(glance.bannerSummary)
        let cleanBannerDivergence = cleanInlineText(glance.bannerDivergence)
        let multiModelLeadQuote: String = {
            if let dissentSummary = aiPoints.first(where: \.isHighlighted)?.summary, !dissentSummary.isEmpty {
                return clampText(dissentSummary, maxChars: 34)
            }
            return clampText(cleanBannerSummary, maxChars: 34)
        }()
        let coverSlide = SocialCarouselSlide(
            kind: .coverHook,
            kicker: "\(entries.count) 大 AI 同题实测",
            title: craftCoverHookTitle(from: effectiveTitle, isMultiModel: true),
            subtitle: clampText("\(cleanBannerSummary)｜\(cleanBannerDivergence)", maxChars: 44),
            highlightQuote: multiModelLeadQuote,
            showsSwipeHint: true
        )

        // Slide 2: 核心结论速览页
        let chairRaw = turn.synthesizedConclusion?.text
            ?? turn.chairSummary
            ?? turn.summaryText
            ?? ""
        let chairParsed = parseMarkdownBlocks(chairRaw)
        let overviewBody: String
        if let firstChair = chairParsed.paragraphs.first(where: { !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) })
            ?? chairParsed.paragraphs.first,
           !firstChair.isEmpty {
            overviewBody = clampText(firstChair, maxChars: maxBodyCharsPerSlide)
        } else {
            let joined = "\(cleanBannerSummary)。\(cleanBannerDivergence)。"
                + (turn.consensusAnalysis?.agreements.first.map { "共识：\(cleanInlineText($0))。" } ?? "")
            overviewBody = clampText(joined, maxChars: maxBodyCharsPerSlide)
        }
        let verdictSlide = SocialCarouselSlide(
            kind: .verdictOverview,
            kicker: "核心结论速览",
            title: clampText(cleanBannerSummary, maxChars: 24),
            subtitle: clampText(cleanBannerDivergence, maxChars: 36),
            body: overviewBody,
            highlightQuote: clampText(cleanBannerDivergence, maxChars: 34),
            showsSwipeHint: true
        )

        // Middle Slides: 多 AI 观点拆解页 + 干货清单页
        let maxMiddleSlides = maxSlides - 3
        var middleSlides: [SocialCarouselSlide] = []

        let aiGroups = groupAIPointsWithinBudget(aiPoints, maxCharsPerSlide: maxBodyCharsPerSlide)
        let aiSlideLimit = min(aiGroups.count, max(1, maxMiddleSlides - 1))
        for (idx, group) in aiGroups.prefix(aiSlideLimit).enumerated() {
            let hasDissent = group.contains(where: \.isHighlighted)
            middleSlides.append(
                SocialCarouselSlide(
                    kind: .aiPerspective,
                    kicker: "AI 观点拆解 \(String(format: "%02d", idx + 1))",
                    title: hasDissent ? "分歧焦点：少数派这样说" : "主流模型核心论据",
                    subtitle: "实名对比各家判断依据",
                    aiPoints: group,
                    highlightQuote: group.first(where: \.isHighlighted)?.summary
                        ?? clampText(group.first?.summary ?? glance.bannerDivergence, maxChars: 32),
                    showsSwipeHint: true
                )
            )
        }

        // 从主席总结 / 共识分析 / 各模型正文提炼干货清单
        let combinedBodyForChecklist = [
            chairRaw,
            (turn.consensusAnalysis?.agreements ?? []).map { "- \($0)" }.joined(separator: "\n"),
            entries.map(\.rawText).joined(separator: "\n\n")
        ]
        .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        .joined(separator: "\n\n")
        let checklistParsed = parseMarkdownBlocks(combinedBodyForChecklist)

        let remainingSlots = max(0, maxMiddleSlides - middleSlides.count)
        if remainingSlots > 0 {
            let checklistSlides = buildContentMiddleSlides(
                parsed: checklistParsed,
                skipFirstParagraph: false,
                maxCount: min(remainingSlots, 3)
            )
            middleSlides.append(contentsOf: checklistSlides)
        }

        if !middleSlides.contains(where: { $0.kind == .actionChecklist }),
           middleSlides.count < maxMiddleSlides {
            let fallbackBullets = synthesizeFallbackChecklist(from: checklistParsed, title: effectiveTitle)
            middleSlides.append(
                SocialCarouselSlide(
                    kind: .actionChecklist,
                    kicker: "实操干货清单",
                    title: "综合多模型后的行动建议",
                    subtitle: "避开盲区，直接照做",
                    bulletPoints: fallbackBullets,
                    highlightQuote: fallbackBullets.first ?? "多模型交叉验证比盲信单一答案更稳妥",
                    showsSwipeHint: true
                )
            )
        }

        // Last Slide: 互动尾页
        let outroSlide = buildInteractiveOutroSlide(
            title: effectiveTitle,
            parsed: checklistParsed,
            isMultiModel: true
        )

        var slides = [coverSlide, verdictSlide] + middleSlides + [outroSlide]
        if slides.count > maxSlides {
            slides = Array(slides.prefix(maxSlides - 1)) + [outroSlide]
        }
        slides = normalizeSlideBudget(slides)

        let rawCorpus = ([effectiveTitle, chairRaw] + entries.map(\.rawText)).joined(separator: "\n")
        let caption = generateLocalCaption(
            title: effectiveTitle,
            rawText: rawCorpus,
            slides: slides,
            mode: mode
        )

        return SocialCarouselDeck(
            sourceTurnID: turn.id,
            sourceTitle: effectiveTitle,
            sourceMode: mode,
            aspectRatio: aspectRatio,
            theme: theme,
            slides: slides,
            caption: caption,
            author: author,
            sanitizePII: sanitizePII
        )
    }

    // MARK: - 3. 流式大模型种草文案生成引擎

    /// 从当前配置列表中挑选最适合做文案改写的启用模型（优先主席，其次首个启用非 CLI 模型）。
    static func preferredProvider(from providers: [ProviderConfig]) -> ProviderConfig? {
        let enabled = providers.filter(\.enabled)
        guard !enabled.isEmpty else { return nil }
        if let chairNonCLI = enabled.first(where: { $0.isChair && !$0.kind.isCLI }) {
            return chairNonCLI
        }
        if let firstNonCLI = enabled.first(where: { !$0.kind.isCLI }) {
            return firstNonCLI
        }
        return enabled.first
    }

    /// 构造种草文案改写的 System / User Prompt。
    static func buildCaptionRewritePrompt(for deck: SocialCarouselDeck) -> (system: String, user: String) {
        let platformName = deck.aspectRatio == .instagram4x5 ? "Instagram / 小红书" : "小红书 / Instagram"
        let systemPrompt = """
        你是拥有百万赞爆款经验的\(platformName)内容编辑。
        请根据用户提供的多页图文轮播卡片内容，改写为高点击、高收藏的种草发帖文案。
        要求：
        1. 输出严格 JSON（不要附加任何解释或 Markdown 前后废话），字段为：
           {"headline": "...", "body": "...", "hashtags": ["#标签1", ..., "#标签10"]}
        2. headline：爆款标题，14～22 字，带 1～2 个贴切 Emoji，直击痛点或反常识钩子；
        3. body：种草正文，150～320 字，分段清爽，自然融入 Emoji 列表与结尾互动提问；
        4. hashtags：恰好 10 个精准中文/双语 `#话题标签`，覆盖核心话题、受众场景与流量大词，不重复。
        """

        let slideDigest = deck.slides.enumerated().map { idx, slide in
            var parts: [String] = ["[第\(idx + 1)页 · \(slide.kind.displayName)] 标题：\(slide.title)"]
            if !slide.subtitle.isEmpty { parts.append("副标：\(slide.subtitle)") }
            if !slide.body.isEmpty { parts.append("正文：\(slide.body)") }
            if !slide.bulletPoints.isEmpty {
                parts.append("清单：" + slide.bulletPoints.joined(separator: "；"))
            }
            if !slide.aiPoints.isEmpty {
                let aiDesc = slide.aiPoints.map { "\($0.modelName)(\($0.stanceBadge))：\($0.summary)" }
                parts.append("多AI观点：" + aiDesc.joined(separator: "；"))
            }
            if !slide.highlightQuote.isEmpty { parts.append("金句：\(slide.highlightQuote)") }
            return parts.joined(separator: " | ")
        }.joined(separator: "\n")

        let userPrompt = """
        画幅平台：\(deck.aspectRatio.displayName)
        视觉主题：\(deck.theme.displayName)
        原始主题：\(deck.sourceTitle)

        轮播卡片内容（共 \(deck.slides.count) 页）：
        \(slideDigest)

        请直接输出严格 JSON。
        """
        return (systemPrompt, userPrompt)
    }

    /// 调用当前启用 LLM（默认 `ProviderRegistry.client(for:)`）流式改写爆款标题 + Emoji 种草正文 + 10 个精准 `#话题标签`。
    /// 支持注入自定义 `clientFactory` 便于无网单元测试验证流式消费与 JSON 解析。
    @MainActor
    static func streamCaptionRewrite(
        for deck: SocialCarouselDeck,
        provider: ProviderConfig,
        apiKey: String? = nil,
        clientFactory: @Sendable (ProviderKind) -> LLMClient = { ProviderRegistry.client(for: $0) },
        onStreamChunk: (@MainActor (String) -> Void)? = nil
    ) async throws -> SocialCarouselCaption {
        let resolvedKey: String
        if let apiKey {
            resolvedKey = apiKey
        } else if provider.kind.needsAPIKey {
            resolvedKey = try KeychainStore.load(id: provider.id)
        } else {
            resolvedKey = ""
        }

        let prompts = buildCaptionRewritePrompt(for: deck)
        let options = ChatOptions(
            systemPrompt: prompts.system,
            temperature: 0.72,
            maxTokens: 900
        )

        let client = clientFactory(provider.kind)
        var accumulated = ""
        for try await chunk in client.stream(
            prompt: prompts.user,
            options: options,
            config: provider,
            apiKey: resolvedKey
        ) {
            if Task.isCancelled { break }
            if case .text(let delta) = chunk, !delta.isEmpty {
                accumulated += delta
                onStreamChunk?(accumulated)
            }
            if accumulated.count >= 8_000 { break }
        }

        return parseLLMCaptionOutput(accumulated, fallback: deck.caption)
    }

    /// 解析流式 LLM 输出的 JSON 或纯文本为规范 `SocialCarouselCaption`（保证 10 个精准不重复 `#话题标签`）。
    static func parseLLMCaptionOutput(
        _ raw: String,
        fallback: SocialCarouselCaption
    ) -> SocialCarouselCaption {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return fallback }

        // 1. 优先尝试提取并解析 JSON 对象
        if let jsonString = extractFirstJSONObject(from: trimmed),
           let data = jsonString.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            let headline = (obj["headline"] as? String ?? obj["title"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let body = (obj["body"] as? String ?? obj["content"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)

            var rawTags: [String] = []
            if let list = obj["hashtags"] as? [String] {
                rawTags = list
            } else if let list = obj["tags"] as? [String] {
                rawTags = list
            } else if let str = obj["hashtags"] as? String {
                rawTags = extractHashtags(from: str)
            }

            let mergedTags = padHashtagsToTarget(
                primary: rawTags,
                fallback: fallback.normalizedHashtags
            )
            return SocialCarouselCaption(
                headline: headline.isEmpty ? fallback.headline : headline,
                body: body.isEmpty ? fallback.body : body,
                hashtags: mergedTags,
                isLLMEnhanced: true
            )
        }

        // 2. 容错降级：模型未严格输出 JSON 时按行提取标题、正文与 #标签
        let extractedTags = extractHashtags(from: trimmed)
        let lines = trimmed
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let cleanedLines = lines.filter { line in
            // 过滤纯标签行
            let withoutTags = line.replacingOccurrences(
                of: "#[^\\s#]+",
                with: "",
                options: .regularExpression
            ).trimmingCharacters(in: .whitespacesAndNewlines)
            return !withoutTags.isEmpty
        }

        let headline = cleanedLines.first.map {
            $0.replacingOccurrences(
                of: "^(标题|爆款标题)[：:\\s]*",
                with: "",
                options: .regularExpression
            )
        } ?? fallback.headline

        let bodyLines = cleanedLines.dropFirst().map {
            $0.replacingOccurrences(
                of: "^(正文|种草正文)[：:\\s]*",
                with: "",
                options: .regularExpression
            )
        }
        let body = bodyLines.isEmpty ? fallback.body : bodyLines.joined(separator: "\n")
        let mergedTags = padHashtagsToTarget(
            primary: extractedTags,
            fallback: fallback.normalizedHashtags
        )

        return SocialCarouselCaption(
            headline: clampText(headline, maxChars: 28),
            body: body,
            hashtags: mergedTags,
            isLLMEnhanced: true
        )
    }

    // MARK: - 4. 文本语义切分与阅读预算纯函数（公开供单测校验）

    /// 按语义句子与单页最大字数上限切分任意长文本，保证每段均 ≤ `maxChars`。
    static func splitTextBySentenceBudget(
        _ text: String,
        maxChars: Int = maxBodyCharsPerSlide
    ) -> [String] {
        let budget = max(24, maxChars)
        let cleaned = cleanInlineText(text)
        guard !cleaned.isEmpty else { return [] }
        if cleaned.count <= budget { return [cleaned] }

        let sentences = splitIntoSentences(cleaned)
        var chunks: [String] = []
        var current = ""

        for sentence in sentences {
            let trimmedSentence = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedSentence.isEmpty else { continue }

            // 若单个长句本身超出预算，先按分号/逗号再切分
            if trimmedSentence.count > budget {
                if !current.isEmpty {
                    chunks.append(current)
                    current = ""
                }
                let subParts = splitOversizedSentence(trimmedSentence, maxChars: budget)
                chunks.append(contentsOf: subParts)
                continue
            }

            if current.isEmpty {
                current = trimmedSentence
            } else if current.count + trimmedSentence.count <= budget {
                current += trimmedSentence
            } else {
                chunks.append(current)
                current = trimmedSentence
            }
        }
        if !current.isEmpty {
            chunks.append(current)
        }
        return chunks
    }

    /// 本地即时生成配套种草文案与恰好 10 个精准 `#话题标签`。
    static func generateLocalCaption(
        title: String,
        rawText: String,
        slides: [SocialCarouselSlide],
        mode: ConversationMode
    ) -> SocialCarouselCaption {
        let cleanTitle = cleanInlineText(title)
        let headlineCore = clampText(cleanTitle.isEmpty ? "这组多 AI 实测结论太香了" : cleanTitle, maxChars: 18)
        let headline = "✨\(headlineCore)｜看完直接收藏"

        let verdictSummary = slides.first(where: { $0.kind == .verdictOverview })?.body
            ?? slides.dropFirst().first?.body
            ?? ""
        let bulletSamples = slides
            .flatMap(\.bulletPoints)
            .prefix(3)
            .map { "• \($0)" }
        let aiSamples = slides
            .flatMap(\.aiPoints)
            .prefix(3)
            .map { "• \($0.modelName)（\($0.stanceBadge)）：\($0.summary)" }

        var bodyLines: [String] = []
        let introPrefix = mode == .direct
            ? "📌 把冗长信息直接拆成了 \(slides.count) 张高密度卡片，左滑 30 秒看完重点👇"
            : "🤖 一次性让多个 AI 交叉验证，整理成 \(slides.count) 张结论卡，左滑直接抄作业👇"
        bodyLines.append(introPrefix)

        if !verdictSummary.isEmpty {
            bodyLines.append("💡 核心结论：\(clampText(verdictSummary, maxChars: 90))")
        }
        if !aiSamples.isEmpty {
            bodyLines.append("🔍 各家观点速览：\n" + aiSamples.joined(separator: "\n"))
        } else if !bulletSamples.isEmpty {
            bodyLines.append("✅ 干货要点：\n" + bulletSamples.joined(separator: "\n"))
        }
        bodyLines.append("💬 你更认同哪一页的观点？欢迎评论区聊聊，先赞后看防走丢～")

        let tags = generateTenHashtags(title: cleanTitle, corpus: rawText, mode: mode)
        return SocialCarouselCaption(
            headline: headline,
            body: bodyLines.joined(separator: "\n\n"),
            hashtags: tags,
            isLLMEnhanced: false
        )
    }

    // MARK: - 内部语义解析辅助

    private struct ParsedMarkdown {
        struct Section {
            var heading: String
            var paragraphs: [String]
            var bullets: [String]
        }
        var sections: [Section]
        var paragraphs: [String]
        var bullets: [String]
        var allSentences: [String]
    }

    private static func parseMarkdownBlocks(_ raw: String) -> ParsedMarkdown {
        var text = raw
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        // 清理 fenced code blocks，避免大段代码污染图文卡片与金句摘录
        var hadCodeBlock = false
        if text.contains("```") {
            hadCodeBlock = true
            text = text.replacingOccurrences(
                of: "```[\\s\\S]*?```",
                with: "\n",
                options: .regularExpression
            )
        }
        // 先去除 HTML 注释/块标签与脚注定义，再把 Markdown 表格转为结构化要点行
        text = SocialTextSanitizer.stripHTMLCommentsAndTags(text, preserveLineBreaks: true)
        text = SocialTextSanitizer.stripFootnotes(text)
        text = SocialTextSanitizer.convertMarkdownTables(text, bulletPrefix: "- ")
        text = SocialTextSanitizer.humanizeLaTeX(text)

        var sections: [ParsedMarkdown.Section] = []
        var currentHeading = ""
        var currentParagraphs: [String] = []
        var currentBullets: [String] = []

        var allParagraphs: [String] = []
        var allBullets: [String] = []

        func flushSection() {
            if !currentHeading.isEmpty || !currentParagraphs.isEmpty || !currentBullets.isEmpty {
                sections.append(
                    ParsedMarkdown.Section(
                        heading: currentHeading,
                        paragraphs: currentParagraphs,
                        bullets: currentBullets
                    )
                )
            }
            currentHeading = ""
            currentParagraphs = []
            currentBullets = []
        }

        let lines = text.components(separatedBy: .newlines)
        var paragraphBuffer: [String] = []

        func flushParagraph() {
            guard !paragraphBuffer.isEmpty else { return }
            let joined = cleanInlineText(paragraphBuffer.joined(separator: " "))
            paragraphBuffer = []
            guard !joined.isEmpty else { return }
            currentParagraphs.append(joined)
            allParagraphs.append(joined)
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flushParagraph()
                continue
            }

            if SocialTextSanitizer.isHorizontalRule(trimmed)
                || SocialTextSanitizer.isMarkdownTableSeparator(trimmed)
                || SocialTextSanitizer.isFootnoteDefinitionLine(trimmed) {
                flushParagraph()
                continue
            }

            // Markdown 标题行
            if trimmed.range(of: "^#{1,6}\\s+", options: .regularExpression) != nil {
                flushParagraph()
                if !currentHeading.isEmpty || !currentParagraphs.isEmpty || !currentBullets.isEmpty {
                    flushSection()
                }
                let heading = cleanInlineText(
                    trimmed.replacingOccurrences(of: "^#{1,6}\\s+", with: "", options: .regularExpression)
                )
                currentHeading = heading
                continue
            }

            // 无序或有序列表项
            if trimmed.range(of: "^([-*•+]|\\d+[\\.、\\)])\\s+", options: .regularExpression) != nil {
                flushParagraph()
                let item = cleanInlineText(
                    trimmed.replacingOccurrences(
                        of: "^([-*•+]|\\d+[\\.、\\)])\\s+",
                        with: "",
                        options: .regularExpression
                    )
                )
                if !item.isEmpty {
                    currentBullets.append(item)
                    allBullets.append(item)
                }
                continue
            }

            // 引用块
            if trimmed.hasPrefix(">") {
                flushParagraph()
                let quote = cleanInlineText(
                    trimmed.replacingOccurrences(of: "^>+\\s*", with: "", options: .regularExpression)
                )
                if !quote.isEmpty {
                    currentParagraphs.append(quote)
                    allParagraphs.append(quote)
                }
                continue
            }

            paragraphBuffer.append(trimmed)
        }
        flushParagraph()
        flushSection()

        // 仅当整段输入只有代码块而无正文/要点时，才补充轻量提示，不污染常规正文金句池
        if allParagraphs.isEmpty && allBullets.isEmpty && hadCodeBlock {
            allParagraphs.append("核心实现代码已整理至原文，建议结合业务场景对照调试。")
        }

        let sentences = (allParagraphs + allBullets).flatMap { splitIntoSentences($0) }
        return ParsedMarkdown(
            sections: sections,
            paragraphs: allParagraphs,
            bullets: allBullets,
            allSentences: sentences
        )
    }

    private static func buildContentMiddleSlides(
        parsed: ParsedMarkdown,
        skipFirstParagraph: Bool,
        maxCount: Int
    ) -> [SocialCarouselSlide] {
        guard maxCount > 0 else { return [] }
        var slides: [SocialCarouselSlide] = []

        // 1. 先按带标题的语义章节拆页
        let meaningfulSections = parsed.sections.filter {
            !$0.heading.isEmpty && (!$0.bullets.isEmpty || !$0.paragraphs.isEmpty)
        }
        if !meaningfulSections.isEmpty {
            for (idx, section) in meaningfulSections.enumerated() {
                if slides.count >= maxCount { break }
                let cleanHeading = clampText(section.heading, maxChars: 22)
                if !section.bullets.isEmpty {
                    let bulletGroups = groupBulletsWithinBudget(section.bullets, maxCharsPerSlide: maxBodyCharsPerSlide)
                    for (subIdx, group) in bulletGroups.enumerated() {
                        if slides.count >= maxCount { break }
                        let title = subIdx == 0 ? cleanHeading : "\(cleanHeading)（续）"
                        slides.append(
                            SocialCarouselSlide(
                                kind: .actionChecklist,
                                kicker: "要点 \(String(format: "%02d", idx + 1))",
                                title: title,
                                subtitle: section.paragraphs.first.map { clampText($0, maxChars: 34) } ?? "高密度干货拆解",
                                bulletPoints: group,
                                highlightQuote: clampText(group.first ?? cleanHeading, maxChars: 32),
                                showsSwipeHint: true
                            )
                        )
                    }
                } else {
                    let joined = section.paragraphs.joined(separator: " ")
                    let chunks = splitTextBySentenceBudget(joined, maxChars: maxBodyCharsPerSlide)
                    for (subIdx, chunk) in chunks.prefix(2).enumerated() {
                        if slides.count >= maxCount { break }
                        let title = subIdx == 0 ? cleanHeading : "\(cleanHeading) · 深入"
                        slides.append(
                            SocialCarouselSlide(
                                kind: .actionChecklist,
                                kicker: "深度拆解 \(String(format: "%02d", idx + 1))",
                                title: title,
                                subtitle: "核心逻辑拆解",
                                body: chunk,
                                highlightQuote: clampText(firstMeaningfulSentence(chunk), maxChars: 32),
                                showsSwipeHint: true
                            )
                        )
                    }
                }
            }
            if !slides.isEmpty {
                return slides
            }
        }

        // 2. 无明显小标题时，优先将列表项组装为干货清单页
        if !parsed.bullets.isEmpty {
            let groups = groupBulletsWithinBudget(parsed.bullets, maxCharsPerSlide: maxBodyCharsPerSlide)
            for (idx, group) in groups.prefix(maxCount).enumerated() {
                slides.append(
                    SocialCarouselSlide(
                        kind: .actionChecklist,
                        kicker: "干货清单 \(String(format: "%02d", idx + 1))",
                        title: idx == 0 ? "核心实操干货清单" : "进阶避坑与补充要点",
                        subtitle: "按顺序照做更省心",
                        bulletPoints: group,
                        highlightQuote: clampText(group.first ?? "", maxChars: 32),
                        showsSwipeHint: true
                    )
                )
            }
        }

        // 3. 剩余正文段落按 ≤110 字语义切片补齐中间卡片
        let remaining = maxCount - slides.count
        if remaining > 0 {
            let sourceParagraphs = (skipFirstParagraph && parsed.paragraphs.count > 1
                ? Array(parsed.paragraphs.dropFirst())
                : parsed.paragraphs)
                .filter { !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) }
            let effectiveParagraphs = sourceParagraphs.isEmpty ? parsed.paragraphs : sourceParagraphs
            let bodyChunks = effectiveParagraphs.flatMap {
                splitTextBySentenceBudget($0, maxChars: maxBodyCharsPerSlide)
            }
            for (idx, chunk) in bodyChunks.prefix(remaining).enumerated() {
                slides.append(
                    SocialCarouselSlide(
                        kind: .actionChecklist,
                        kicker: "核心拆解 \(String(format: "%02d", slides.count + 1))",
                        title: inferChunkHeading(from: chunk, index: idx),
                        subtitle: "关键洞察提炼",
                        body: chunk,
                        highlightQuote: clampText(firstMeaningfulSentence(chunk), maxChars: 32),
                        showsSwipeHint: true
                    )
                )
            }
        }

        return slides
    }

    private static func groupBulletsWithinBudget(
        _ bullets: [String],
        maxCharsPerSlide: Int,
        maxItemsPerSlide: Int = 4
    ) -> [[String]] {
        let perItemCap = min(46, max(22, maxCharsPerSlide / 2))
        var groups: [[String]] = []
        var current: [String] = []
        var currentChars = 0

        for raw in bullets {
            let item = clampText(cleanInlineText(raw), maxChars: perItemCap)
            guard !item.isEmpty else { continue }
            if !current.isEmpty && (currentChars + item.count > maxCharsPerSlide || current.count >= maxItemsPerSlide) {
                groups.append(current)
                current = []
                currentChars = 0
            }
            current.append(item)
            currentChars += item.count
        }
        if !current.isEmpty {
            groups.append(current)
        }
        return groups
    }

    private static func groupAIPointsWithinBudget(
        _ points: [SocialCarouselAIPoint],
        maxCharsPerSlide: Int
    ) -> [[SocialCarouselAIPoint]] {
        let perSummaryCap = min(48, max(24, maxCharsPerSlide / 2 - 4))
        var groups: [[SocialCarouselAIPoint]] = []
        var current: [SocialCarouselAIPoint] = []
        var currentChars = 0

        for point in points {
            var fitted = point
            fitted.summary = clampText(cleanInlineText(point.summary), maxChars: perSummaryCap)
            if fitted.summary.isEmpty { fitted.summary = "详见完整对话展开" }

            if !current.isEmpty && (currentChars + fitted.summary.count > maxCharsPerSlide || current.count >= 2) {
                groups.append(current)
                current = []
                currentChars = 0
            }
            current.append(fitted)
            currentChars += fitted.summary.count
        }
        if !current.isEmpty {
            groups.append(current)
        }
        return groups
    }

    /// 兜底校准每张卡片正文严格不超过 `maxBodyCharsPerSlide`（≤110 字）。
    private static func normalizeSlideBudget(_ slides: [SocialCarouselSlide]) -> [SocialCarouselSlide] {
        slides.map { slide in
            var s = slide
            if !s.body.isEmpty && s.body.count > maxBodyCharsPerSlide {
                s.body = clampText(s.body, maxChars: maxBodyCharsPerSlide)
            }
            if !s.bulletPoints.isEmpty {
                var total = s.body.count
                var kept: [String] = []
                for bullet in s.bulletPoints {
                    let remaining = maxBodyCharsPerSlide - total
                    if remaining < 10 { break }
                    let fitted = clampText(bullet, maxChars: min(46, remaining))
                    kept.append(fitted)
                    total += fitted.count
                }
                s.bulletPoints = kept
            }
            if !s.aiPoints.isEmpty {
                var total = s.body.count + s.bulletPoints.map(\.count).reduce(0, +)
                var kept: [SocialCarouselAIPoint] = []
                for point in s.aiPoints {
                    let remaining = maxBodyCharsPerSlide - total
                    if remaining < 12 { break }
                    var p = point
                    p.summary = clampText(p.summary, maxChars: min(48, remaining))
                    kept.append(p)
                    total += p.summary.count
                }
                s.aiPoints = kept
            }
            return s
        }
    }

    private static func extractTurnEntries(from turn: Turn, mode: ConversationMode) -> [TurnModelEntry] {
        if mode == .debate,
           let rounds = turn.debateRounds,
           let lastRound = rounds.sorted(by: { $0.index < $1.index }).last {
            let order = lastRound.panelOrder.isEmpty ? turn.panelOrder : lastRound.panelOrder
            let configs = order.compactMap { turn.providerSnapshot[$0] }
            if !configs.isEmpty {
                return configs.map { cfg in
                    let key = cfg.id.uuidString
                    let raw = lastRound.responses[key] ?? turn.responses[key] ?? ""
                    return TurnModelEntry(
                        id: key,
                        displayName: PosterGlanceBuilder.conciseModelName(
                            providerName: cfg.displayName,
                            model: cfg.model
                        ),
                        rawText: raw,
                        cleanedText: cleanInlineText(raw)
                    )
                }
            }
        }

        let ordered = mode == .compare ? Array(turn.orderedPanelConfigs.prefix(2)) : turn.orderedPanelConfigs
        if !ordered.isEmpty {
            return ordered.map { cfg in
                let key = cfg.id.uuidString
                let raw = turn.responses[key] ?? ""
                return TurnModelEntry(
                    id: key,
                    displayName: PosterGlanceBuilder.conciseModelName(
                        providerName: cfg.displayName,
                        model: cfg.model
                    ),
                    rawText: raw,
                    cleanedText: cleanInlineText(raw)
                )
            }
        }

        return turn.responses.keys.sorted().map { key in
            let cfg = turn.providerSnapshot[key]
            let raw = turn.responses[key] ?? ""
            let name = cfg.map {
                PosterGlanceBuilder.conciseModelName(providerName: $0.displayName, model: $0.model)
            } ?? "AI"
            return TurnModelEntry(
                id: key,
                displayName: name,
                rawText: raw,
                cleanedText: cleanInlineText(raw)
            )
        }
    }

    private static func craftCoverHookTitle(from title: String, isMultiModel: Bool) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return isMultiModel ? "多家 AI 同题实测，结论出乎意料！" : "一篇讲透核心干货，建议先收藏"
        }
        if trimmed.count <= 24 {
            return trimmed
        }
        return clampText(trimmed, maxChars: 24)
    }

    private static func craftCoverSubtitle(
        prompt: String,
        parsed: ParsedMarkdown,
        modelCount: Int
    ) -> String {
        if modelCount >= 2 {
            return "实测 \(modelCount) 个主流大模型，一文看清共识与分歧"
        }
        if let first = parsed.allSentences.first, first.count >= 8 {
            return clampText(first, maxChars: 40)
        }
        let cleanPrompt = cleanInlineText(prompt)
        if !cleanPrompt.isEmpty {
            return clampText("30 秒速读 · \(cleanPrompt)", maxChars: 40)
        }
        return "提炼核心逻辑与行动清单，左滑即看"
    }

    private static func craftVerdictBody(parsed: ParsedMarkdown, fallbackTitle: String) -> String {
        if let firstPara = parsed.paragraphs.first, !firstPara.isEmpty {
            let chunks = splitTextBySentenceBudget(firstPara, maxChars: maxBodyCharsPerSlide)
            if let lead = chunks.first, !lead.isEmpty {
                return lead
            }
        }
        if !parsed.bullets.isEmpty {
            let joined = parsed.bullets.prefix(2).joined(separator: "；")
            return clampText(joined, maxChars: maxBodyCharsPerSlide)
        }
        return clampText("围绕「\(fallbackTitle)」提炼核心判断与可执行思路，帮你快速做决定。", maxChars: maxBodyCharsPerSlide)
    }

    private static func synthesizeFallbackChecklist(
        from parsed: ParsedMarkdown,
        title: String
    ) -> [String] {
        let sentencePool = parsed.allSentences
            .filter { !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) }
            .map { clampText($0, maxChars: 34) }
            .filter { $0.count >= 6 }
        if sentencePool.count >= 2 {
            return Array(sentencePool.prefix(3))
        }
        return [
            clampText("明确「\(title)」的核心目标与约束条件", maxChars: 34),
            "先抓最关键的 1 个判断依据，避免信息过载",
            "对比不同视角后再落地，边验证边迭代"
        ]
    }

    private static func buildInteractiveOutroSlide(
        title: String,
        parsed: ParsedMarkdown,
        isMultiModel: Bool
    ) -> SocialCarouselSlide {
        let closingLine = parsed.allSentences
            .last(where: { !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) })
            .map { clampText($0, maxChars: 34) }
            ?? parsed.allSentences.last.map { clampText($0, maxChars: 34) }
            ?? "好结论经得起交叉验证，好方法值得反复复盘。"
        let body = isMultiModel
            ? "以上结论由多家 AI 独立推演并交叉核对整理，希望能帮你节省决策时间。"
            : "把复杂长文拆成高密度卡片，方便你随时回看、直接落地。"
        let cta = isMultiModel
            ? "如果是你，你会站在哪一家 AI 这边？欢迎在评论区留下你的判断 👇"
            : "关于「\(clampText(title, maxChars: 16))」，你还有哪些实战经验？评论区一起聊聊 👇"

        return SocialCarouselSlide(
            kind: .interactiveOutro,
            kicker: "互动收尾",
            title: "觉得有用，记得点赞收藏",
            subtitle: "点个关注，持续分享高密度 AI 实测笔记",
            body: clampText(body, maxChars: maxBodyCharsPerSlide),
            highlightQuote: closingLine,
            ctaPrompt: cta,
            showsSwipeHint: false
        )
    }

    private static func inferChunkHeading(from chunk: String, index: Int) -> String {
        let firstClause = chunk
            .components(separatedBy: CharacterSet(charactersIn: "。！？!?：:；;，,"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { $0.count >= 4 }) ?? ""
        if firstClause.count >= 4 && firstClause.count <= 16 {
            return firstClause
        }
        if firstClause.count > 16 {
            return clampText(firstClause, maxChars: 16)
        }
        return "关键拆解 0\(index + 1)"
    }

    private static func extractHighlightQuote(from sentences: [String], fallback: String) -> String {
        let ranked = sentences
            .filter { !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) }
            .sorted { SocialTextSanitizer.scoreQuotePunchiness($0) > SocialTextSanitizer.scoreQuotePunchiness($1) }
        if let best = ranked.first {
            return clampText(best, maxChars: 34)
        }
        if let first = sentences.first {
            return clampText(first, maxChars: 34)
        }
        return clampText(fallback, maxChars: 34)
    }

    private static func extractSecondaryQuote(from sentences: [String], excluding first: String) -> String? {
        let ranked = sentences
            .filter { $0 != first && !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) }
            .sorted { SocialTextSanitizer.scoreQuotePunchiness($0) > SocialTextSanitizer.scoreQuotePunchiness($1) }
        if let best = ranked.first {
            return clampText(best, maxChars: 34)
        }
        return nil
    }

    private static func generateTenHashtags(
        title: String,
        corpus: String,
        mode: ConversationMode
    ) -> [String] {
        var candidates: [String] = []
        let combined = "\(title) \(corpus)"

        // 1. 根据内容主题匹配垂直领域标签
        for rule in domainTagRules {
            if combined.range(of: rule.pattern, options: [.regularExpression, .caseInsensitive]) != nil {
                candidates.append(contentsOf: rule.tags)
            }
        }

        // 2. 根据会话模式补充特色标签
        switch mode {
        case .council:
            candidates.append(contentsOf: ["多AI议会", "AI实测"])
        case .compare:
            candidates.append(contentsOf: ["AI横向测评", "模型对比"])
        case .debate:
            candidates.append(contentsOf: ["AI辩论", "深度思辨"])
        case .tournament:
            candidates.append(contentsOf: ["AI擂台赛", "实测对比"])
        default:
            candidates.append(contentsOf: ["AI效率", "干货分享"])
        }

        // 3. 从标题中提取简洁中文短词作为专属话题
        let titlePhrases = title
            .components(separatedBy: CharacterSet(charactersIn: "，,。！？!?：:；;、（）()[]【】/| \t\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { $0.count >= 2 && $0.count <= 7 }
        candidates.append(contentsOf: titlePhrases.prefix(2))

        return padHashtagsToTarget(primary: candidates, fallback: fallbackTagPool)
    }

    private static func padHashtagsToTarget(
        primary: [String],
        fallback: [String],
        target: Int = SocialCarouselCaption.targetHashtagCount
    ) -> [String] {
        let merged = primary + fallback + fallbackTagPool
        return SocialCarouselCaption.normalizeHashtags(merged, limit: target)
    }

    private static func extractHashtags(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: "#([^\\s#,，。；;！!？?]+)") else {
            return []
        }
        let ns = text as NSString
        let range = NSRange(location: 0, length: ns.length)
        return regex.matches(in: text, options: [], range: range).compactMap { match in
            guard match.numberOfRanges >= 2 else { return nil }
            let token = ns.substring(with: match.range(at: 1))
            return token.isEmpty ? nil : "#\(token)"
        }
    }

    private static func extractFirstJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
            } else {
                if ch == "\"" {
                    inString = true
                } else if ch == "{" {
                    depth += 1
                } else if ch == "}" {
                    depth -= 1
                    if depth == 0 {
                        return String(text[start...idx])
                    }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    private static func cleanInlineText(_ raw: String) -> String {
        SocialTextSanitizer.cleanInlineForCard(raw, preserveURLs: false)
    }

    private static func splitIntoSentences(_ text: String) -> [String] {
        let enders: Set<Character> = ["。", "！", "？", "!", "?", "\n"]
        var result: [String] = []
        var buffer = ""
        for ch in text {
            buffer.append(ch)
            if enders.contains(ch) {
                let piece = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !piece.isEmpty { result.append(piece) }
                buffer = ""
            }
        }
        let remainder = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !remainder.isEmpty { result.append(remainder) }
        return result
    }

    private static func splitOversizedSentence(_ sentence: String, maxChars: Int) -> [String] {
        let clauseDelimiters: Set<Character> = ["；", ";", "，", ",", "、", " "]
        var chunks: [String] = []
        var current = ""
        var segment = ""

        func flushSegment() {
            guard !segment.isEmpty else { return }
            if current.isEmpty {
                if segment.count <= maxChars {
                    current = segment
                } else {
                    chunks.append(contentsOf: hardWrap(segment, maxChars: maxChars))
                }
            } else if current.count + segment.count <= maxChars {
                current += segment
            } else {
                chunks.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                if segment.count <= maxChars {
                    current = segment
                } else {
                    current = ""
                    chunks.append(contentsOf: hardWrap(segment, maxChars: maxChars))
                }
            }
            segment = ""
        }

        for ch in sentence {
            segment.append(ch)
            if clauseDelimiters.contains(ch) {
                flushSegment()
            }
        }
        flushSegment()
        if !current.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            chunks.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return chunks
    }

    private static func hardWrap(_ text: String, maxChars: Int) -> [String] {
        var chunks: [String] = []
        var start = text.startIndex
        while start < text.endIndex {
            let end = text.index(start, offsetBy: maxChars, limitedBy: text.endIndex) ?? text.endIndex
            let piece = String(text[start..<end]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !piece.isEmpty { chunks.append(piece) }
            start = end
        }
        return chunks
    }

    private static func firstMeaningfulSentence(_ text: String) -> String {
        let sentences = splitIntoSentences(text)
        if let substantive = sentences.first(where: { !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) }) {
            return substantive
        }
        return sentences.first ?? text
    }

    private static func clampText(_ text: String, maxChars: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard maxChars > 1, trimmed.count > maxChars else { return trimmed }
        return String(trimmed.prefix(maxChars - 1)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}
