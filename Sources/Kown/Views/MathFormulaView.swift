import SwiftUI

// MARK: - 全定界符数学公式词法解析器

/// 单遍词法扫描器：精准识别 `$$...$$`、`\[...\]`、`$...$`、`\(...\)` 四种数学公式定界符，
/// 严格跳过围栏代码块（```` ``` ```` / `~~~`）、行内代码（`` `...` ``）、转义美元符（`\$`）以及货币金额（如 `$5`、`$10.50`）。
enum MathDelimiterLexer {
    enum SegmentKind: Equatable, Sendable {
        case text
        case blockMath
        case inlineMath
    }

    struct Segment: Equatable, Sendable {
        let kind: SegmentKind
        let content: String
    }

    /// 将文本切分为普通文本、块级公式与行内公式片段（纯函数，便于单测验证）。
    static func tokenize(_ input: String) -> [Segment] {
        guard input.contains("$") || input.contains("\\") else {
            return input.isEmpty ? [] : [Segment(kind: .text, content: input)]
        }

        let chars = Array(input)
        let n = chars.count
        var i = 0
        var segments: [Segment] = []
        var textBuf = ""

        func flushText() {
            guard !textBuf.isEmpty else { return }
            segments.append(Segment(kind: .text, content: textBuf))
            textBuf.removeAll(keepingCapacity: true)
        }

        var atLineStart = true

        while i < n {
            // 1) 跳过围栏代码块（行首最多 3 个空格后接 ``` 或 ~~~）
            if atLineStart, let fenceLen = matchFenceOpener(chars, at: i) {
                let fenceChar = chars[i + leadingSpaces(chars, at: i)]
                let blockEnd = consumeFencedCodeBlock(chars, from: i, fenceChar: fenceChar, fenceLen: fenceLen)
                textBuf.append(contentsOf: chars[i..<blockEnd])
                i = blockEnd
                atLineStart = true
                continue
            }

            // 2) 跳过行内代码 `...`（支持多反引号定界）
            if chars[i] == "`" {
                let tickCount = countRun(chars, at: i, char: "`")
                if let closeEnd = findInlineCodeEnd(chars, from: i + tickCount, tickCount: tickCount) {
                    textBuf.append(contentsOf: chars[i..<closeEnd])
                    atLineStart = chars[closeEnd - 1] == "\n"
                    i = closeEnd
                    continue
                }
            }

            // 3) 跳过转义的 \$
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "$" {
                textBuf.append("\\")
                textBuf.append("$")
                i += 2
                atLineStart = false
                continue
            }

            // 4) 块级公式 \[ ... \]
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "[" {
                if let closeIdx = findEscapedClose(chars, from: i + 2, closingChar: "]") {
                    let body = String(chars[(i + 2)..<closeIdx])
                    if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        flushText()
                        segments.append(Segment(kind: .blockMath, content: body))
                        i = closeIdx + 2
                        atLineStart = (i > 0 && chars[i - 1] == "\n")
                        continue
                    }
                }
            }

            // 5) 行内公式 \( ... \)
            if chars[i] == "\\", i + 1 < n, chars[i + 1] == "(" {
                if let closeIdx = findEscapedClose(chars, from: i + 2, closingChar: ")", allowNewline: false) {
                    let body = String(chars[(i + 2)..<closeIdx])
                    let trimmed = body.trimmingCharacters(in: .whitespaces)
                    if !trimmed.isEmpty {
                        flushText()
                        segments.append(Segment(kind: .inlineMath, content: trimmed))
                        i = closeIdx + 2
                        atLineStart = false
                        continue
                    }
                }
            }

            // 6) 块级公式 $$ ... $$
            if chars[i] == "$", i + 1 < n, chars[i + 1] == "$" {
                if let closeIdx = findDoubleDollarClose(chars, from: i + 2) {
                    let body = String(chars[(i + 2)..<closeIdx])
                    if !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        flushText()
                        segments.append(Segment(kind: .blockMath, content: body))
                        i = closeIdx + 2
                        atLineStart = (i > 0 && chars[i - 1] == "\n")
                        continue
                    }
                }
            }

            // 7) 行内公式 $ ... $（严格规避货币符号如 $5 和 $10）
            if chars[i] == "$" {
                if let (closeIdx, body) = matchInlineDollar(chars, openAt: i) {
                    flushText()
                    segments.append(Segment(kind: .inlineMath, content: body))
                    i = closeIdx + 1
                    atLineStart = false
                    continue
                }
            }

            let ch = chars[i]
            textBuf.append(ch)
            atLineStart = (ch == "\n")
            i += 1
        }

        flushText()
        return segments
    }

    /// 将输入文本中的四类公式转换为 Markdown 块/行内表达（保持与既有 `MD.stylizeMath` / `MD.stylizeMathForDisplay` 兼容）。
    static func transform(_ input: String, blockFenceTag: String, trimBlock: Bool) -> String {
        guard input.contains("$") || input.contains("\\") else { return input }
        let segments = tokenize(input)
        var out = ""
        out.reserveCapacity(input.count + 32)
        for seg in segments {
            switch seg.kind {
            case .text:
                out += seg.content
            case .blockMath:
                let body = trimBlock ? seg.content.trimmingCharacters(in: .whitespacesAndNewlines) : seg.content
                out += "\n```\(blockFenceTag)\n\(body)\n```\n"
            case .inlineMath:
                out += "`\(seg.content)`"
            }
        }
        return out
    }

    // MARK: - 词法辅助

    private static func leadingSpaces(_ chars: [Character], at start: Int) -> Int {
        var count = 0
        while start + count < chars.count, count < 4, chars[start + count] == " " {
            count += 1
        }
        return count
    }

    private static func matchFenceOpener(_ chars: [Character], at start: Int) -> Int? {
        let sp = leadingSpaces(chars, at: start)
        guard sp <= 3 else { return nil }
        let idx = start + sp
        guard idx < chars.count else { return nil }
        let ch = chars[idx]
        guard ch == "`" || ch == "~" else { return nil }
        let run = countRun(chars, at: idx, char: ch)
        return run >= 3 ? run : nil
    }

    private static func consumeFencedCodeBlock(
        _ chars: [Character],
        from start: Int,
        fenceChar: Character,
        fenceLen: Int
    ) -> Int {
        let n = chars.count
        var i = start
        // 跳过开围栏所在行
        while i < n && chars[i] != "\n" { i += 1 }
        if i < n { i += 1 }

        while i < n {
            let lineStart = i
            while i < n && chars[i] != "\n" { i += 1 }
            let lineEnd = i
            if i < n { i += 1 }

            let sp = leadingSpaces(chars, at: lineStart)
            let checkStart = lineStart + sp
            if sp <= 3, checkStart < lineEnd, chars[checkStart] == fenceChar {
                let run = countRun(chars, at: checkStart, char: fenceChar)
                if run >= fenceLen {
                    var rest = checkStart + run
                    while rest < lineEnd && (chars[rest] == " " || chars[rest] == "\t" || chars[rest] == "\r") {
                        rest += 1
                    }
                    if rest == lineEnd {
                        return i
                    }
                }
            }
        }
        return n
    }

    private static func countRun(_ chars: [Character], at start: Int, char: Character) -> Int {
        var c = 0
        while start + c < chars.count && chars[start + c] == char { c += 1 }
        return c
    }

    private static func findInlineCodeEnd(_ chars: [Character], from start: Int, tickCount: Int) -> Int? {
        var i = start
        let n = chars.count
        while i < n {
            if chars[i] == "`" {
                let run = countRun(chars, at: i, char: "`")
                if run == tickCount {
                    return i + run
                }
                i += run
            } else {
                i += 1
            }
        }
        return nil
    }

    private static func findEscapedClose(
        _ chars: [Character],
        from start: Int,
        closingChar: Character,
        allowNewline: Bool = true
    ) -> Int? {
        var i = start
        let n = chars.count
        while i + 1 < n {
            if !allowNewline && chars[i] == "\n" { return nil }
            if chars[i] == "\\", chars[i + 1] == closingChar {
                // 确认不是被双反斜杠转义（如 \\]）
                var slashCount = 0
                var k = i
                while k >= start && chars[k] == "\\" {
                    slashCount += 1
                    k -= 1
                }
                if slashCount % 2 == 1 {
                    return i
                }
            }
            i += 1
        }
        return nil
    }

    private static func findDoubleDollarClose(_ chars: [Character], from start: Int) -> Int? {
        var i = start
        let n = chars.count
        while i + 1 < n {
            if chars[i] == "\\", i + 1 < n {
                i += 2
                continue
            }
            if chars[i] == "$" && chars[i + 1] == "$" {
                return i
            }
            i += 1
        }
        return nil
    }

    /// 识别行内 `$...$`：
    /// - 拒绝以空白开头或结尾的 `$ foo $`
    /// - 拒绝跨行
    /// - 拒绝货币表达（如 `价格是 $5 和 $10`：两个 `$` 中间是 `5 和 `）
    /// - 要求包含 LaTeX/数学信号（`\ ^ _ { }`）或紧凑数学等式（如 `a+b=c` 且不含中文/空白货币模式）
    private static func matchInlineDollar(_ chars: [Character], openAt open: Int) -> (Int, String)? {
        let n = chars.count
        guard open + 2 < n else { return nil }
        // 若紧跟 `$` 则是 `$$`，不由行内路径处理
        if chars[open + 1] == "$" { return nil }
        // 紧跟空白不是行内公式（例如 "$ 5"）
        if chars[open + 1].isWhitespace { return nil }
        // 前一个字符如果是数字（如 "100$..."），大概率是货币单位
        if open > 0 && chars[open - 1].isNumber { return nil }

        var i = open + 1
        while i < n {
            let ch = chars[i]
            if ch == "\n" { return nil }
            if ch == "\\", i + 1 < n {
                i += 2
                continue
            }
            if ch == "$" {
                // 若后紧跟数字（如 "$5 和 $10" 在第二个 `$` 处紧跟 `10`），说明不是闭合定界符！
                if i + 1 < n && chars[i + 1].isNumber {
                    return nil
                }
                // 闭合 `$` 前不能是空白
                if chars[i - 1].isWhitespace { return nil }
                let body = String(chars[(open + 1)..<i])
                guard isLikelyInlineMath(body) else { return nil }
                return (i, body)
            }
            i += 1
        }
        return nil
    }

    /// 判断 `$...$` 内部是否属于数学公式，防止误判货币或普通句子。
    private static func isLikelyInlineMath(_ body: String) -> Bool {
        guard !body.isEmpty else { return false }
        // 含典型 LaTeX 特征字符：\ ^ _ { }
        let latexSignals: Set<Character> = ["\\", "^", "_", "{", "}"]
        if body.contains(where: { latexSignals.contains($0) }) {
            return true
        }
        // 不含 CJK 中文字符，且含数学关系/运算符（= + - * / < >）并且包含字母变量（如 E=mc2, x+1=0, a/b）
        let hasCJK = body.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value) || (0x3000...0x303F).contains(scalar.value)
        }
        if hasCJK { return false }
        let hasLetter = body.contains(where: { $0.isLetter })
        let mathOps: Set<Character> = ["=", "+", "-", "*", "/", "<", ">", "≤", "≥", "≠", "≈", "±", "×", "÷"]
        if hasLetter && body.contains(where: { mathOps.contains($0) }) {
            return true
        }
        return false
    }
}

// MARK: - 递归 LaTeX 数学语法树（AST）

indirect enum MathNode: Equatable, Sendable {
    enum SymbolStyle: Equatable, Sendable {
        case variable   // 斜体数学变量（x, y, a）
        case upright    // 正体数字、算符、函数名（0-9, +, =, sin, log）
        case bold       // \mathbf
        case blackboard // \mathbb
    }

    enum MatrixKind: String, Equatable, Sendable {
        case plain = "matrix"
        case paren = "pmatrix"
        case bracket = "bmatrix"
        case brace = "Bmatrix"
        case pipe = "vmatrix"
        case doublePipe = "Vmatrix"
        case cases = "cases"
        case aligned = "aligned"
    }

    enum AccentKind: String, Equatable, Sendable {
        case hat, bar, overline, vec, tilde, dot, ddot, underline, boxed, cancel, overbrace, underbrace
    }

    case sequence([MathNode])
    case symbol(String, style: SymbolStyle)
    case text(String)
    case fraction(numerator: MathNode, denominator: MathNode)
    case sqrt(radicand: MathNode, index: MathNode?)
    case script(base: MathNode, sub: MathNode?, sup: MathNode?)
    case bigOperator(symbol: String, lower: MathNode?, upper: MathNode?)
    case delimited(left: String, content: MathNode, right: String)
    case matrix(kind: MatrixKind, rows: [[MathNode]])
    case accent(kind: AccentKind, body: MathNode)
    case stacked(base: MathNode, above: MathNode?, below: MathNode?)
    case space(CGFloat)
}

/// LaTeX 公式语法诊断与容错回退策略（纯函数，便于单测验证异常公式防崩溃/回退行为）。
enum MathFormulaDiagnostics {
    struct ValidationReport: Equatable, Sendable {
        let isValid: Bool
        let issues: [String]
        let shouldFallbackToSource: Bool
    }

    /// 校验公式括号配对、环境闭合与递归嵌套深度，在畸形公式下引导 `MathFormulaView` 优雅回退至源码展示。
    nonisolated static func validate(_ latex: String) -> ValidationReport {
        let trimmed = latex.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return ValidationReport(isValid: false, issues: ["空公式"], shouldFallbackToSource: true)
        }

        let chars = Array(trimmed)
        let n = chars.count
        var i = 0
        var braceDepth = 0
        var maxBraceDepth = 0
        var envStack: [String] = []
        var leftCount = 0
        var rightCount = 0
        var issues: [String] = []

        while i < n {
            let ch = chars[i]
            if ch == "\\", i + 1 < n {
                let next = chars[i + 1]
                if !next.isLetter {
                    // 转义 \{ \} 等不计入花括号配对
                    i += 2
                    continue
                }
                var j = i + 1
                var cmd = ""
                while j < n, chars[j].isLetter {
                    cmd.append(chars[j])
                    j += 1
                }
                if cmd == "left" {
                    leftCount += 1
                } else if cmd == "right" {
                    rightCount += 1
                } else if cmd == "begin" || cmd == "end" {
                    var k = j
                    while k < n, chars[k].isWhitespace { k += 1 }
                    if k < n, chars[k] == "{" {
                        k += 1
                        var env = ""
                        while k < n, chars[k] != "}" {
                            env.append(chars[k])
                            k += 1
                        }
                        if k < n, chars[k] == "}" { k += 1 }
                        let envName = env.trimmingCharacters(in: .whitespaces)
                        if cmd == "begin" {
                            envStack.append(envName)
                        } else {
                            if let last = envStack.last, last == envName {
                                envStack.removeLast()
                            } else {
                                issues.append("环境 \\end{\(envName)} 未匹配")
                            }
                        }
                        i = k
                        continue
                    }
                }
                i = j
                continue
            }

            if ch == "{" {
                braceDepth += 1
                if braceDepth > maxBraceDepth { maxBraceDepth = braceDepth }
            } else if ch == "}" {
                braceDepth -= 1
                if braceDepth < 0 {
                    issues.append("存在多余的闭合花括号 }")
                    braceDepth = 0
                }
            }
            i += 1
        }

        if braceDepth > 0 {
            issues.append("存在 \(braceDepth) 处未闭合花括号 {")
        }
        if !envStack.isEmpty {
            issues.append("环境 \\begin{\(envStack.last ?? "")} 未闭合")
        }
        if leftCount != rightCount {
            issues.append("\\left 与 \\right 定界符数量不匹配")
        }
        if maxBraceDepth > MathFormulaParser.maxRecursionDepth {
            issues.append("公式嵌套层级过深（>\(MathFormulaParser.maxRecursionDepth) 层）")
        }

        let severe = braceDepth > 0
            || !envStack.isEmpty
            || maxBraceDepth > MathFormulaParser.maxRecursionDepth
            || issues.contains(where: { $0.contains("多余的闭合") || $0.contains("未匹配") })
        return ValidationReport(
            isValid: issues.isEmpty,
            issues: issues,
            shouldFallbackToSource: severe
        )
    }
}

/// 轻量递归下降 LaTeX 公式解析器（支持分式、根号、上下标、求和/积分/极限、希腊字母、矩阵/分段函数、重音、上下叠标、边框、定界符与最大递归深度护栏）。
struct MathFormulaParser {
    /// 防止畸形/恶意深层嵌套花括号导致主线程调用栈溢出。
    nonisolated static let maxRecursionDepth = 48

    private let chars: [Character]
    private var idx: Int = 0
    private var recursionDepth: Int = 0

    static func parse(_ latex: String) -> MathNode {
        var parser = MathFormulaParser(latex)
        let lines = parser.parseTopLevelLines()
        if lines.count > 1 {
            return .matrix(kind: .aligned, rows: lines.map { [$0] })
        }
        return lines.first ?? .sequence([])
    }

    private init(_ latex: String) {
        self.chars = Array(latex)
    }

    private mutating func parseTopLevelLines() -> [MathNode] {
        var lines: [MathNode] = []
        while !isAtEnd {
            let nodes = parseSequence(stopTokens: ["\\\\"])
            let lineNode: MathNode = nodes.count == 1 ? nodes[0] : .sequence(nodes)
            lines.append(lineNode)
            skipSpaces()
            if peek() == "\\", peek(1) == "\\" {
                idx += 2
                _ = parseOptionalBracketGroup()
                continue
            }
            break
        }
        return lines
    }

    private var isAtEnd: Bool { idx >= chars.count }

    private func peek(_ offset: Int = 0) -> Character? {
        let p = idx + offset
        return p < chars.count ? chars[p] : nil
    }

    private mutating func skipSpaces() {
        while let ch = peek(), ch.isWhitespace {
            idx += 1
        }
    }

    private mutating func parseSequence(stopTokens: Set<String>) -> [MathNode] {
        guard recursionDepth < Self.maxRecursionDepth else {
            // 超深递归保护：消费剩余字符为安全纯文本，绝不栈溢出。
            let rest = idx < chars.count ? String(chars[idx...]) : ""
            idx = chars.count
            return rest.isEmpty ? [] : [.text(rest)]
        }
        recursionDepth += 1
        defer { recursionDepth -= 1 }

        var items: [MathNode] = []
        while !isAtEnd {
            skipSpaces()
            guard let ch = peek() else { break }

            if ch == "}" && stopTokens.contains("}") {
                break
            }
            if ch == "&" && stopTokens.contains("&") {
                break
            }
            if ch == "\\", peek(1) == "\\", stopTokens.contains("\\\\") {
                break
            }
            if ch == "\\", stopTokens.contains("\\right"), lookaheadCommand() == "right" {
                break
            }
            if ch == "\\", stopTokens.contains("\\end"), lookaheadCommand() == "end" {
                break
            }

            if let node = parseAtomWithScripts() {
                items.append(node)
            } else {
                idx += 1
            }
        }
        return items
    }

    private func lookaheadCommand() -> String? {
        guard peek() == "\\" else { return nil }
        var p = idx + 1
        var name = ""
        while p < chars.count, chars[p].isLetter {
            name.append(chars[p])
            p += 1
        }
        return name.isEmpty ? nil : name
    }

    private mutating func parseAtomWithScripts() -> MathNode? {
        guard let base = parseAtom() else { return nil }
        var sub: MathNode?
        var sup: MathNode?

        while true {
            skipSpaces()
            if peek() == "_" {
                idx += 1
                sub = parseGroupOrSingleAtom()
            } else if peek() == "^" {
                idx += 1
                sup = parseGroupOrSingleAtom()
            } else {
                break
            }
        }

        if sub == nil && sup == nil {
            return base
        }
        if case .bigOperator(let sym, let existingLower, let existingUpper) = base {
            return .bigOperator(
                symbol: sym,
                lower: sub ?? existingLower,
                upper: sup ?? existingUpper
            )
        }
        return .script(base: base, sub: sub, sup: sup)
    }

    private mutating func parseGroupOrSingleAtom() -> MathNode {
        skipSpaces()
        if peek() == "{" {
            return parseBraceGroup()
        }
        return parseAtom() ?? .text("")
    }

    private mutating func parseBraceGroup() -> MathNode {
        skipSpaces()
        guard peek() == "{" else {
            return parseAtom() ?? .text("")
        }
        idx += 1 // skip '{'
        let nodes = parseSequence(stopTokens: ["}"])
        if peek() == "}" { idx += 1 }
        return nodes.count == 1 ? nodes[0] : .sequence(nodes)
    }

    private mutating func parseOptionalBracketGroup() -> MathNode? {
        skipSpaces()
        guard peek() == "[" else { return nil }
        idx += 1
        var raw = ""
        var depth = 0
        while let ch = peek() {
            idx += 1
            if ch == "[" { depth += 1; raw.append(ch) }
            else if ch == "]" {
                if depth == 0 { break }
                depth -= 1
                raw.append(ch)
            } else {
                raw.append(ch)
            }
        }
        return MathFormulaParser.parse(raw)
    }

    private mutating func parseRawBraceString() -> String {
        skipSpaces()
        guard peek() == "{" else { return "" }
        idx += 1
        var depth = 0
        var out = ""
        while let ch = peek() {
            idx += 1
            if ch == "{" {
                depth += 1
                out.append(ch)
            } else if ch == "}" {
                if depth == 0 { break }
                depth -= 1
                out.append(ch)
            } else {
                out.append(ch)
            }
        }
        return out
    }

    private mutating func parseAtom() -> MathNode? {
        skipSpaces()
        guard let ch = peek() else { return nil }

        if ch == "{" {
            return parseBraceGroup()
        }
        if ch == "\\" {
            return parseCommand()
        }
        if ch == "'" {
            idx += 1
            return .symbol("′", style: .upright)
        }

        // 数字常量整体合并
        if ch.isNumber {
            var num = ""
            while let c = peek(), c.isNumber || c == "." {
                num.append(c)
                idx += 1
            }
            return .symbol(num, style: .upright)
        }

        idx += 1
        if ch.isLetter {
            return .symbol(String(ch), style: .variable)
        }
        if ch == "-" {
            return .symbol("−", style: .upright)
        }
        return .symbol(String(ch), style: .upright)
    }

    private mutating func parseCommand() -> MathNode {
        idx += 1 // skip '\'
        guard let next = peek() else { return .text("") }

        // 单字符转义命令（\, \; \! \quad \{ \} \\ 等）
        if !next.isLetter {
            idx += 1
            switch next {
            case ",": return .space(3)
            case ";": return .space(5)
            case ":": return .space(4)
            case "!": return .space(0)
            case " ": return .space(4)
            case "{": return .symbol("{", style: .upright)
            case "}": return .symbol("}", style: .upright)
            case "|": return .symbol("‖", style: .upright)
            case "\\": return .space(6)
            default: return .symbol(String(next), style: .upright)
            }
        }

        var name = ""
        while let c = peek(), c.isLetter {
            name.append(c)
            idx += 1
        }

        switch name {
        case "frac", "dfrac", "tfrac", "cfrac":
            let num = parseGroupOrSingleAtom()
            let den = parseGroupOrSingleAtom()
            return .fraction(numerator: num, denominator: den)

        case "binom", "dbinom", "tbinom":
            let top = parseGroupOrSingleAtom()
            let bot = parseGroupOrSingleAtom()
            return .delimited(
                left: "(",
                content: .matrix(kind: .plain, rows: [[top], [bot]]),
                right: ")"
            )

        case "sqrt":
            let indexNode = parseOptionalBracketGroup()
            let radicand = parseGroupOrSingleAtom()
            return .sqrt(radicand: radicand, index: indexNode)

        case "left":
            let leftDelim = parseDelimiterToken()
            let inner = parseSequence(stopTokens: ["\\right"])
            var rightDelim = ""
            if lookaheadCommand() == "right" {
                idx += 6 // "\right"
                rightDelim = parseDelimiterToken()
            }
            let content: MathNode = inner.count == 1 ? inner[0] : .sequence(inner)
            return .delimited(left: leftDelim, content: content, right: rightDelim)

        case "begin":
            let envName = parseRawBraceString().trimmingCharacters(in: .whitespaces)
            return parseEnvironment(envName)

        case "text", "textrm", "mathrm", "mbox", "textup", "textnormal":
            return .text(parseRawBraceString())

        case "operatorname":
            if peek() == "*" { idx += 1 }
            return .symbol(parseRawBraceString(), style: .upright)

        case "textbf", "mathbf", "boldsymbol", "bm":
            let inner = parseRawBraceString()
            return .symbol(inner, style: .bold)

        case "textit", "mathit":
            let inner = parseRawBraceString()
            return .symbol(inner, style: .variable)

        case "mathbb":
            let inner = parseRawBraceString()
            return .symbol(Self.blackboardMap(inner), style: .blackboard)

        case "mathcal", "mathscr", "mathsf", "mathtt", "mathfrak":
            let inner = parseRawBraceString()
            return .symbol(inner, style: .upright)

        case "textcolor":
            _ = parseRawBraceString() // 忽略颜色名参数
            return parseGroupOrSingleAtom()

        case "color":
            _ = parseRawBraceString() // 忽略颜色声明
            return .space(0)

        case "boxed":
            return .accent(kind: .boxed, body: parseGroupOrSingleAtom())

        case "cancel", "bcancel", "xcancel":
            return .accent(kind: .cancel, body: parseGroupOrSingleAtom())

        case "overbrace":
            return .accent(kind: .overbrace, body: parseGroupOrSingleAtom())

        case "underbrace":
            return .accent(kind: .underbrace, body: parseGroupOrSingleAtom())

        case "overset", "stackrel":
            let top = parseGroupOrSingleAtom()
            let base = parseGroupOrSingleAtom()
            return .stacked(base: base, above: top, below: nil)

        case "underset":
            let bot = parseGroupOrSingleAtom()
            let base = parseGroupOrSingleAtom()
            return .stacked(base: base, above: nil, below: bot)

        case "xrightarrow":
            let below = parseOptionalBracketGroup()
            let above = parseGroupOrSingleAtom()
            return .stacked(base: .symbol("⟶", style: .upright), above: above, below: below)

        case "xleftarrow":
            let below = parseOptionalBracketGroup()
            let above = parseGroupOrSingleAtom()
            return .stacked(base: .symbol("⟵", style: .upright), above: above, below: below)

        case "pmod":
            let arg = parseGroupOrSingleAtom()
            return .sequence([
                .space(5),
                .delimited(
                    left: "(",
                    content: .sequence([.symbol("mod", style: .upright), .space(3), arg]),
                    right: ")"
                )
            ])

        case "middle":
            let midDelim = parseDelimiterToken()
            return .symbol(midDelim.isEmpty ? "|" : midDelim, style: .upright)

        case "hat", "widehat":
            return .accent(kind: .hat, body: parseGroupOrSingleAtom())
        case "bar":
            return .accent(kind: .bar, body: parseGroupOrSingleAtom())
        case "overline":
            return .accent(kind: .overline, body: parseGroupOrSingleAtom())
        case "underline":
            return .accent(kind: .underline, body: parseGroupOrSingleAtom())
        case "vec", "overrightarrow":
            return .accent(kind: .vec, body: parseGroupOrSingleAtom())
        case "tilde", "widetilde":
            return .accent(kind: .tilde, body: parseGroupOrSingleAtom())
        case "dot":
            return .accent(kind: .dot, body: parseGroupOrSingleAtom())
        case "ddot":
            return .accent(kind: .ddot, body: parseGroupOrSingleAtom())

        case "quad": return .space(10)
        case "qquad": return .space(18)
        case "enskip", "enspace": return .space(6)
        case "thinspace": return .space(3)
        case "limits", "nolimits", "displaystyle", "textstyle", "scriptstyle", "scriptscriptstyle", "notag", "nonumber":
            return .space(0)
        case "tag":
            let label = parseRawBraceString()
            return .sequence([.space(12), .text("(\(label))")])

        default:
            if let bigOp = Self.bigOperators[name] {
                return .bigOperator(symbol: bigOp, lower: nil, upper: nil)
            }
            if let sym = Self.symbols[name] {
                return .symbol(sym, style: .upright)
            }
            if Self.uprightFunctions.contains(name) {
                return .symbol(name, style: .upright)
            }
            return .text(name)
        }
    }

    private mutating func parseDelimiterToken() -> String {
        skipSpaces()
        guard let ch = peek() else { return "" }
        if ch == "." {
            idx += 1
            return ""
        }
        if ch == "\\" {
            idx += 1
            if let next = peek() {
                if !next.isLetter {
                    idx += 1
                    return next == "|" ? "‖" : String(next)
                }
                var name = ""
                while let c = peek(), c.isLetter { name.append(c); idx += 1 }
                switch name {
                case "langle": return "⟨"
                case "rangle": return "⟩"
                case "lfloor": return "⌊"
                case "rfloor": return "⌋"
                case "lceil":  return "⌈"
                case "rceil":  return "⌉"
                case "lvert", "rvert", "vert": return "|"
                case "lVert", "rVert", "Vert": return "‖"
                default: return Self.symbols[name] ?? ""
                }
            }
            return ""
        }
        idx += 1
        return String(ch)
    }

    private mutating func parseEnvironment(_ envName: String) -> MathNode {
        let normalized = envName.replacingOccurrences(of: "*", with: "")
        // 跳过 \begin{array}{cc} 的可选列对齐声明
        if normalized == "array" {
            _ = parseRawBraceString()
        }

        let kind: MathNode.MatrixKind
        switch normalized {
        case "pmatrix": kind = .paren
        case "bmatrix": kind = .bracket
        case "Bmatrix": kind = .brace
        case "vmatrix": kind = .pipe
        case "Vmatrix": kind = .doublePipe
        case "cases":   kind = .cases
        case "aligned", "align", "gather", "gathered", "split", "eqnarray":
            kind = .aligned
        default:
            kind = .plain
        }

        var rows: [[MathNode]] = []
        var currentRow: [MathNode] = []

        while !isAtEnd {
            let cellNodes = parseSequence(stopTokens: ["&", "\\\\", "\\end"])
            let cell: MathNode = cellNodes.count == 1 ? cellNodes[0] : .sequence(cellNodes)
            currentRow.append(cell)

            skipSpaces()
            if peek() == "&" {
                idx += 1
                continue
            }
            if peek() == "\\", peek(1) == "\\" {
                idx += 2
                // 跳过可选行距参数 \\[4pt]
                _ = parseOptionalBracketGroup()
                rows.append(currentRow)
                currentRow = []
                continue
            }
            if peek() == "\\", lookaheadCommand() == "end" {
                idx += 4 // "\end"
                _ = parseRawBraceString()
                break
            }
            break
        }
        if !currentRow.isEmpty {
            let isOnlyEmpty = currentRow.count == 1 && currentRow[0] == .sequence([])
            if !isOnlyEmpty {
                rows.append(currentRow)
            }
        }
        return .matrix(kind: kind, rows: rows)
    }

    // MARK: - 符号映射表

    private static let bigOperators: [String: String] = [
        "sum": "∑",
        "prod": "∏",
        "coprod": "∐",
        "int": "∫",
        "iint": "∬",
        "iiint": "∭",
        "oint": "∮",
        "oiint": "∯",
        "bigcup": "⋃",
        "bigcap": "⋂",
        "bigsqcup": "⨆",
        "biguplus": "⨄",
        "bigoplus": "⨁",
        "bigotimes": "⨂",
        "bigvee": "⋁",
        "bigwedge": "⋀",
        "lim": "lim",
        "limsup": "lim sup",
        "liminf": "lim inf",
        "sup": "sup",
        "inf": "inf",
        "max": "max",
        "min": "min",
        "arg": "arg",
        "argmax": "arg max",
        "argmin": "arg min"
    ]

    private static let uprightFunctions: Set<String> = [
        "sin", "cos", "tan", "cot", "sec", "csc",
        "arcsin", "arccos", "arctan", "sinh", "cosh", "tanh",
        "log", "ln", "lg", "exp", "det", "dim", "ker", "deg",
        "gcd", "hom", "Pr", "mod", "bmod", "pmod", "rank", "tr"
    ]

    private static let symbols: [String: String] = [
        // 小写希腊字母
        "alpha": "α", "beta": "β", "gamma": "γ", "delta": "δ",
        "epsilon": "ϵ", "varepsilon": "ε", "zeta": "ζ", "eta": "η",
        "theta": "θ", "vartheta": "ϑ", "iota": "ι", "kappa": "κ",
        "lambda": "λ", "mu": "μ", "nu": "ν", "xi": "ξ",
        "pi": "π", "varpi": "ϖ", "rho": "ρ", "varrho": "ϱ",
        "sigma": "σ", "varsigma": "ς", "tau": "τ", "upsilon": "υ",
        "phi": "ϕ", "varphi": "φ", "chi": "χ", "psi": "ψ", "omega": "ω",
        // 大写希腊字母
        "Gamma": "Γ", "Delta": "Δ", "Theta": "Θ", "Lambda": "Λ",
        "Xi": "Ξ", "Pi": "Π", "Sigma": "Σ", "Upsilon": "Υ",
        "Phi": "Φ", "Psi": "Ψ", "Omega": "Ω",
        // 常见算符与关系
        "infty": "∞", "partial": "∂", "nabla": "∇", "hbar": "ℏ", "ell": "ℓ",
        "pm": "±", "mp": "∓", "times": "×", "cdot": "·", "div": "÷", "ast": "∗", "star": "⋆", "circ": "∘", "bullet": "•",
        "le": "≤", "leq": "≤", "ge": "≥", "geq": "≥", "ne": "≠", "neq": "≠",
        "approx": "≈", "equiv": "≡", "sim": "∼", "simeq": "≃", "cong": "≅", "propto": "∝",
        "ll": "≪", "gg": "≫", "subset": "⊂", "supset": "⊃", "subseteq": "⊆", "supseteq": "⊇",
        "in": "∈", "notin": "∉", "ni": "∋", "cup": "∪", "cap": "∩", "setminus": "∖", "emptyset": "∅", "varnothing": "∅",
        "forall": "∀", "exists": "∃", "nexists": "∄", "neg": "¬", "lnot": "¬", "land": "∧", "wedge": "∧", "lor": "∨", "vee": "∨",
        "implies": "⟹", "iff": "⟺", "to": "→", "rightarrow": "→", "leftarrow": "←", "leftrightarrow": "↔",
        "longrightarrow": "⟶", "longleftarrow": "⟵", "longleftrightarrow": "⟷",
        "Longrightarrow": "⟹", "Longleftarrow": "⟸", "Longleftrightarrow": "⟺",
        "Rightarrow": "⇒", "Leftarrow": "⇐", "Leftrightarrow": "⇔", "mapsto": "↦", "uparrow": "↑", "downarrow": "↓",
        "hookrightarrow": "↪", "hookleftarrow": "↩", "rightharpoonup": "⇀", "rightleftharpoons": "⇌",
        "cdots": "⋯", "ldots": "…", "dots": "…", "dotsb": "⋯", "dotsc": "…", "dotsm": "⋯", "vdots": "⋮", "ddots": "⋱",
        "therefore": "∴", "because": "∵", "angle": "∠", "perp": "⊥", "parallel": "∥", "triangle": "△",
        "coloneqq": "≔", "triangleq": "≜", "doteq": "≐", "asymp": "≍", "mid": "∣", "nmid": "∤",
        "lesssim": "≲", "gtrsim": "≳", "prec": "≺", "succ": "≻", "preceq": "⪯", "succeq": "⪰",
        "models": "⊨", "vdash": "⊢", "bot": "⊥", "top": "⊤", "grad": "∇",
        "degree": "°", "prime": "′", "Re": "ℜ", "Im": "ℑ", "aleph": "ℵ", "wp": "℘",
        "oplus": "⊕", "ominus": "⊖", "otimes": "⊗", "oslash": "⊘", "odot": "⊙", "dagger": "†", "ddagger": "‡",
        "checkmark": "✓", "square": "□", "blacksquare": "■",
        "langle": "⟨", "rangle": "⟩", "lfloor": "⌊", "rfloor": "⌋", "lceil": "⌈", "rceil": "⌉"
    ]

    private static func blackboardMap(_ raw: String) -> String {
        let map: [Character: String] = [
            "R": "ℝ", "N": "ℕ", "Z": "ℤ", "Q": "ℚ", "C": "ℂ",
            "P": "ℙ", "E": "𝔼", "H": "ℍ", "F": "𝔽", "K": "𝕂", "1": "𝟙"
        ]
        return raw.map { map[$0] ?? String($0) }.joined()
    }
}

// MARK: - 原生 SwiftUI 数学公式排版组件

/// 原生 SwiftUI 数学公式渲染视图：支持分式、根号、上下标、求和/积分/极限、希腊字母、矩阵与分段函数优雅排版，
/// 双击公式复制原始 LaTeX 源码（避免水平横滑时误触复制），公式超宽时自动叠加边缘渐隐提示。
struct MathFormulaView: View {
    let latex: String
    var isNarrow: Bool = false
    var interactive: Bool = true

    @State private var copiedToast = false
    @State private var viewportWidth: CGFloat = 0
    @State private var contentWidth: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    private var diagnostics: MathFormulaDiagnostics.ValidationReport {
        MathFormulaDiagnostics.validate(latex)
    }

    private var rootNode: MathNode {
        MathFormulaParser.parse(latex)
    }

    private var baseFontSize: CGFloat {
        isNarrow ? 15.5 : 17.5
    }

    private var isOverflowing: Bool {
        viewportWidth > 0 && contentWidth > viewportWidth + 2
    }

    private var edgeFadeColor: Color {
        colorScheme == .dark
            ? Color.accentColor.opacity(0.14)
            : Color.accentColor.opacity(0.08)
    }

    var body: some View {
        let report = diagnostics
        if report.shouldFallbackToSource {
            malformedFallbackView(report: report)
        } else {
        ZStack(alignment: .topTrailing) {
            ScrollView(.horizontal, showsIndicators: isOverflowing) {
                MathNodeView(node: rootNode, fontSize: baseFontSize)
                    .padding(.horizontal, isNarrow ? 12 : 16)
                    .padding(.vertical, isNarrow ? 12 : 14)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { width in
                        guard width.isFinite, abs(contentWidth - width) >= 0.5 else { return }
                        contentWidth = width
                    }
                    .frame(
                        minWidth: viewportWidth > 0 ? viewportWidth : (isNarrow ? 180 : 260),
                        alignment: .center
                    )
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                guard width.isFinite, abs(viewportWidth - width) >= 0.5 else { return }
                viewportWidth = width
            }
            .overlay {
                if isOverflowing {
                    overflowEdgeFadeOverlay
                        .allowsHitTesting(false)
                }
            }
            .onTapGesture(count: 2) {
                guard interactive else { return }
                Platform.copyText(latex)
                withAnimation(.easeInOut(duration: 0.16)) { copiedToast = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.2))
                    withAnimation(.easeInOut(duration: 0.16)) { copiedToast = false }
                }
            }
            .help(interactive ? "双击复制原始 LaTeX 公式，超宽公式可左右滑动" : "")

            if copiedToast {
                Label("已复制 LaTeX", systemImage: "checkmark")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.green.opacity(0.9), in: Capsule())
                    .padding(6)
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("数学公式 \(latex)")
        }
    }

    private func malformedFallbackView(report: MathFormulaDiagnostics.ValidationReport) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Label("公式语法不完整 · 已回退源码", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.orange)
                Spacer(minLength: 4)
                if interactive {
                    Button {
                        Platform.copyText(latex)
                        withAnimation(.easeInOut(duration: 0.16)) { copiedToast = true }
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.2))
                            withAnimation(.easeInOut(duration: 0.16)) { copiedToast = false }
                        }
                    } label: {
                        Label(copiedToast ? "已复制" : "复制源码", systemImage: copiedToast ? "checkmark" : "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedToast ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            if let reason = report.issues.first {
                Text(reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            ScrollView(.horizontal, showsIndicators: true) {
                Text(latex)
                    .font(.system(size: isNarrow ? 12 : 13, design: .monospaced))
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, isNarrow ? 10 : 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("公式语法异常，原始 LaTeX 为 \(latex)")
    }

    private var overflowEdgeFadeOverlay: some View {
        HStack(spacing: 0) {
            LinearGradient(
                colors: [edgeFadeColor, edgeFadeColor.opacity(0)],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 16)
            Spacer(minLength: 0)
            LinearGradient(
                colors: [edgeFadeColor.opacity(0), edgeFadeColor],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(width: 16)
        }
    }
}

private struct MathNodeView: View {
    let node: MathNode
    let fontSize: CGFloat

    var body: some View {
        render(node, size: fontSize)
    }

    private func render(_ node: MathNode, size: CGFloat) -> AnyView {
        switch node {
        case .sequence(let nodes):
            return AnyView(
                HStack(alignment: .center, spacing: max(1, size * 0.08)) {
                    ForEach(Array(nodes.enumerated()), id: \.offset) { _, child in
                        MathNodeView(node: child, fontSize: size)
                    }
                }
            )

        case .symbol(let sym, let style):
            let padded = needsOperatorPadding(sym)
            let font: Font = {
                switch style {
                case .variable:
                    return .system(size: size, weight: .regular, design: .serif).italic()
                case .upright, .blackboard:
                    return .system(size: size, weight: .regular, design: .serif)
                case .bold:
                    return .system(size: size, weight: .bold, design: .serif)
                }
            }()
            return AnyView(
                Text(sym)
                    .font(font)
                    .padding(.horizontal, padded ? max(2, size * 0.14) : 0)
            )

        case .text(let s):
            return AnyView(
                Text(s)
                    .font(.system(size: size * 0.90, weight: .regular, design: .default))
            )

        case .space(let width):
            return AnyView(
                Color.clear.frame(width: width, height: 1)
            )

        case .fraction(let num, let den):
            let childSize = max(10.5, size * 0.82)
            return AnyView(
                VStack(spacing: 2.5) {
                    MathNodeView(node: num, fontSize: childSize)
                        .padding(.horizontal, 3)
                    Rectangle()
                        .fill(Color.primary.opacity(0.75))
                        .frame(height: 1)
                    MathNodeView(node: den, fontSize: childSize)
                        .padding(.horizontal, 3)
                }
                .fixedSize()
                .padding(.horizontal, 2)
            )

        case .sqrt(let radicand, let indexNode):
            let childSize = max(11, size * 0.92)
            return AnyView(
                HStack(alignment: .center, spacing: 0) {
                    if let indexNode {
                        MathNodeView(node: indexNode, fontSize: max(9, size * 0.56))
                            .offset(x: 4, y: -size * 0.34)
                    }
                    HStack(spacing: 0) {
                        RadicalHookShape()
                            .stroke(Color.primary.opacity(0.85), style: StrokeStyle(lineWidth: 1.25, lineCap: .round, lineJoin: .round))
                            .frame(width: max(10, size * 0.55))
                        MathNodeView(node: radicand, fontSize: childSize)
                            .padding(.top, 3)
                            .padding(.horizontal, 3)
                            .overlay(alignment: .top) {
                                Rectangle()
                                    .fill(Color.primary.opacity(0.85))
                                    .frame(height: 1.15)
                            }
                    }
                }
                .fixedSize(horizontal: true, vertical: true)
            )

        case .script(let base, let sub, let sup):
            let scriptSize = max(9.5, size * 0.66)
            return AnyView(
                HStack(alignment: .center, spacing: 1) {
                    MathNodeView(node: base, fontSize: size)
                    if let sub, let sup {
                        VStack(alignment: .leading, spacing: 1) {
                            MathNodeView(node: sup, fontSize: scriptSize)
                            MathNodeView(node: sub, fontSize: scriptSize)
                        }
                    } else if let sup {
                        MathNodeView(node: sup, fontSize: scriptSize)
                            .offset(y: -size * 0.34)
                    } else if let sub {
                        MathNodeView(node: sub, fontSize: scriptSize)
                            .offset(y: size * 0.28)
                    }
                }
            )

        case .bigOperator(let symbol, let lower, let upper):
            let isWordOp = symbol.count > 1
            let opSize = isWordOp ? size * 0.96 : size * 1.48
            let limitSize = max(9.5, size * 0.62)
            return AnyView(
                VStack(spacing: 1) {
                    if let upper {
                        MathNodeView(node: upper, fontSize: limitSize)
                    }
                    Text(symbol)
                        .font(.system(size: opSize, weight: .regular, design: .serif))
                    if let lower {
                        MathNodeView(node: lower, fontSize: limitSize)
                    }
                }
                .padding(.horizontal, 3)
            )

        case .delimited(let left, let content, let right):
            return AnyView(
                HStack(alignment: .center, spacing: 2) {
                    if !left.isEmpty {
                        Text(left)
                            .font(.system(size: size * 1.18, weight: .light, design: .serif))
                    }
                    MathNodeView(node: content, fontSize: size)
                    if !right.isEmpty {
                        Text(right)
                            .font(.system(size: size * 1.18, weight: .light, design: .serif))
                    }
                }
            )

        case .matrix(let kind, let rows):
            let cellSize = max(11, size * 0.88)
            let maxCols = rows.map(\.count).max() ?? 0
            let grid = Grid(alignment: kind == .aligned || kind == .cases ? .leading : .center,
                            horizontalSpacing: max(8, size * 0.65),
                            verticalSpacing: max(5, size * 0.34)) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    GridRow {
                        ForEach(0..<maxCols, id: \.self) { colIdx in
                            if colIdx < row.count {
                                MathNodeView(node: row[colIdx], fontSize: cellSize)
                            } else {
                                Color.clear.frame(width: 1, height: 1)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, 4)
            .padding(.vertical, 2)

            return AnyView(
                HStack(alignment: .center, spacing: 3) {
                    matrixFence(kind: kind, isLeft: true, rowCount: max(1, rows.count), size: size)
                    grid
                    matrixFence(kind: kind, isLeft: false, rowCount: max(1, rows.count), size: size)
                }
            )

        case .stacked(let base, let above, let below):
            let subSize = max(9.5, size * 0.64)
            return AnyView(
                VStack(spacing: 1) {
                    if let above {
                        MathNodeView(node: above, fontSize: subSize)
                    }
                    MathNodeView(node: base, fontSize: size)
                    if let below {
                        MathNodeView(node: below, fontSize: subSize)
                    }
                }
                .padding(.horizontal, 2)
            )

        case .accent(let kind, let body):
            switch kind {
            case .boxed:
                return AnyView(
                    MathNodeView(node: body, fontSize: size)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .overlay {
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.75), lineWidth: 1)
                        }
                )
            case .cancel:
                return AnyView(
                    MathNodeView(node: body, fontSize: size)
                        .overlay {
                            Rectangle()
                                .fill(Color.primary.opacity(0.75))
                                .frame(height: 1.1)
                                .rotationEffect(.degrees(-22))
                        }
                )
            case .overbrace:
                return AnyView(
                    VStack(spacing: 1) {
                        Text("⏞").font(.system(size: size * 0.85, design: .serif))
                        MathNodeView(node: body, fontSize: size)
                    }
                )
            case .underbrace:
                return AnyView(
                    VStack(spacing: 1) {
                        MathNodeView(node: body, fontSize: size)
                        Text("⏟").font(.system(size: size * 0.85, design: .serif))
                    }
                )
            case .overline:
                return AnyView(
                    MathNodeView(node: body, fontSize: size)
                        .padding(.top, 2)
                        .overlay(alignment: .top) {
                            Rectangle().fill(Color.primary.opacity(0.85)).frame(height: 1)
                        }
                )
            case .underline:
                return AnyView(
                    MathNodeView(node: body, fontSize: size)
                        .padding(.bottom, 2)
                        .overlay(alignment: .bottom) {
                            Rectangle().fill(Color.primary.opacity(0.85)).frame(height: 1)
                        }
                )
            default:
                let mark: String = {
                    switch kind {
                    case .hat: return "ˆ"
                    case .bar: return "¯"
                    case .vec: return "→"
                    case .tilde: return "˜"
                    case .dot: return "˙"
                    case .ddot: return "¨"
                    case .overline, .underline, .boxed, .cancel, .overbrace, .underbrace: return ""
                    }
                }()
                return AnyView(
                    VStack(spacing: -size * 0.28) {
                        Text(mark)
                            .font(.system(size: max(9, size * 0.68), design: .serif))
                        MathNodeView(node: body, fontSize: size)
                    }
                )
            }
        }
    }

    @ViewBuilder
    private func matrixFence(kind: MathNode.MatrixKind, isLeft: Bool, rowCount: Int, size: CGFloat) -> some View {
        let fenceSize = size * CGFloat(max(1.2, min(Double(rowCount) * 0.85, 3.2)))
        switch kind {
        case .plain, .aligned:
            EmptyView()
        case .cases:
            if isLeft {
                Text("{")
                    .font(.system(size: fenceSize, weight: .ultraLight, design: .serif))
            }
        case .paren:
            Text(isLeft ? "(" : ")")
                .font(.system(size: fenceSize, weight: .ultraLight, design: .serif))
        case .bracket:
            Text(isLeft ? "[" : "]")
                .font(.system(size: fenceSize, weight: .ultraLight, design: .serif))
        case .brace:
            Text(isLeft ? "{" : "}")
                .font(.system(size: fenceSize, weight: .ultraLight, design: .serif))
        case .pipe:
            Rectangle()
                .fill(Color.primary.opacity(0.75))
                .frame(width: 1.2)
                .padding(.vertical, 2)
        case .doublePipe:
            HStack(spacing: 2) {
                Rectangle().fill(Color.primary.opacity(0.75)).frame(width: 1)
                Rectangle().fill(Color.primary.opacity(0.75)).frame(width: 1)
            }
            .padding(.vertical, 2)
        }
    }

    private func needsOperatorPadding(_ sym: String) -> Bool {
        let ops: Set<String> = ["=", "+", "−", "×", "÷", "±", "∓", "≤", "≥", "≠", "≈", "≡", "→", "←", "⇒", "⇔", "∈", "∉", "<", ">"]
        return ops.contains(sym)
    }
}

/// 根号 `√` 的左侧折线形状，配合顶部横杠构成原生清晰根号排版。
private struct RadicalHookShape: Shape {
    func path(in rect: CGRect) -> Path {
        var p = Path()
        let w = rect.width
        let h = rect.height
        p.move(to: CGPoint(x: 0, y: h * 0.58))
        p.addLine(to: CGPoint(x: w * 0.28, y: h * 0.50))
        p.addLine(to: CGPoint(x: w * 0.56, y: h * 0.94))
        p.addLine(to: CGPoint(x: w, y: 1))
        return p
    }
}
