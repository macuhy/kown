import Combine
import SwiftUI
import Textual

/// Markdown 在 iPhone Duo 外屏/内屏双列窄列与桌面宽列下的排版度量（纯函数，便于单测验证）。
enum MarkdownLayoutMetrics {
    /// Duo 外屏（~466pt 扣边距）或内屏双列并排单卡（~280–360pt）低于此阈值走窄列排版。
    static let narrowColumnMaximumWidth: CGFloat = 420

    /// 解析有效列宽：优先采用网格注入的 `panelColumnWidth`（多模型双列单卡），回退到 `chatColumnWidth`。
    static func effectiveColumnWidth(
        panelColumnWidth: CGFloat,
        chatColumnWidth: CGFloat
    ) -> CGFloat {
        if panelColumnWidth.isFinite, panelColumnWidth > 0 {
            return panelColumnWidth
        }
        return chatColumnWidth
    }

    static func isNarrowColumn(
        columnWidth: CGFloat,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) -> Bool {
        if horizontalSizeClass == .compact { return true }
        if columnWidth.isFinite, columnWidth > 0, columnWidth < narrowColumnMaximumWidth {
            return true
        }
        return false
    }

    static func isNarrowColumn(
        panelColumnWidth: CGFloat,
        chatColumnWidth: CGFloat,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) -> Bool {
        isNarrowColumn(
            columnWidth: effectiveColumnWidth(panelColumnWidth: panelColumnWidth, chatColumnWidth: chatColumnWidth),
            horizontalSizeClass: horizontalSizeClass
        )
    }

    /// 窄卡代码块顶栏多操作按钮时，次要按钮（源码/预览）自动图标化以防爆行。
    static func usesCompactCodeHeaderButtons(isNarrow: Bool, actionButtonCount: Int) -> Bool {
        isNarrow && actionButtonCount >= 2
    }

    /// 代码块/公式块复制按钮文案：窄卡多按钮时缩短为「复制」，避免与语言标签冲突。
    static func codeCopyTitle(copied: Bool, isFormula: Bool, isCompact: Bool) -> String {
        if copied { return "已复制" }
        if isFormula && !isCompact { return "复制公式" }
        return "复制"
    }

    static func paragraphLineSpacingScale(isNarrow: Bool) -> CGFloat {
        isNarrow ? 0.34 : 0.28
    }

    static func paragraphBottomSpacing(isNarrow: Bool) -> CGFloat {
        isNarrow ? 11 : 14
    }

    static func rawLineSpacing(isNarrow: Bool) -> CGFloat {
        isNarrow ? 5.5 : 5
    }

    static func codeFontScale(isNarrow: Bool, isFormula: Bool) -> CGFloat {
        if isFormula {
            return isNarrow ? 0.90 : 0.94
        }
        return isNarrow ? 0.84 : 0.86
    }

    static func mathFontScale(isNarrow: Bool) -> CGFloat {
        isNarrow ? 1.04 : 1.16
    }

    static func tableCellPadding(isNarrow: Bool) -> EdgeInsets {
        isNarrow
            ? EdgeInsets(top: 5, leading: 9, bottom: 5, trailing: 9)
            : EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12)
    }

    /// 规范化代码块/公式块顶栏标签，并识别 LaTeX 公式块。
    static func normalizedCodeBadge(_ languageHint: String?) -> (label: String, isFormula: Bool) {
        guard let raw = languageHint?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else {
            return ("代码", false)
        }
        let key = raw.lowercased()
        switch key {
        case "latex", "tex", "math", "formula":
            return ("公式 · LaTeX", true)
        case "swift":
            return ("Swift", false)
        case "py", "python", "python3":
            return ("Python", false)
        case "js", "javascript", "node", "nodejs":
            return ("JavaScript", false)
        case "ts", "typescript":
            return ("TypeScript", false)
        case "sh", "bash", "zsh", "shell":
            return ("Shell", false)
        case "json":
            return ("JSON", false)
        case "chart", "chartjson", "chart-json":
            return ("交互图表", false)
        case "csv", "tsv":
            return ("CSV 表格", false)
        case "sql":
            return ("SQL", false)
        case "yml", "yaml":
            return ("YAML", false)
        case "md", "markdown":
            return ("Markdown", false)
        case "cpp", "c++":
            return ("C++", false)
        case "objc", "objective-c":
            return ("Obj-C", false)
        case "html":
            return ("HTML", false)
        case "css":
            return ("CSS", false)
        case "go", "golang":
            return ("Go", false)
        case "rs", "rust":
            return ("Rust", false)
        default:
            return (key.count <= 4 ? key.uppercased() : key.capitalized, false)
        }
    }
}

// MARK: - 预扫描围栏代码块与 Environment 传递

/// 从 Markdown 源码预扫描出的单个围栏代码块（通过 SwiftUI Environment 传递给 `KownTextualCodeBlockStyle`）。
struct MarkdownFencedBlock: Identifiable, Equatable, Hashable, Sendable {
    let index: Int
    let language: String?
    let code: String
    let isFormula: Bool
    let isClosed: Bool

    var id: Int { index }
}

private struct MarkdownFencedBlocksKey: EnvironmentKey {
    static let defaultValue: [MarkdownFencedBlock] = []
}

private struct MarkdownIsStreamingKey: EnvironmentKey {
    static let defaultValue: Bool = false
}

/// 从 Markdown 源码预扫描出的单个管道表格（供 `KownTableContainer` 提供行列摘要、复制 Markdown 与复制 CSV）。
struct MarkdownTableData: Identifiable, Equatable, Hashable, Sendable {
    let index: Int
    let headers: [String]
    let rows: [[String]]
    let markdown: String

    var id: Int { index }
    var columnCount: Int { max(headers.count, rows.map(\.count).max() ?? 0) }
    var bodyRowCount: Int { rows.count }

    /// RFC 4180 兼容 CSV 文本导出（含表头）。
    var csvText: String {
        let allRows = [headers] + rows
        return allRows.map { row in
            row.map(Self.escapeCSVCell).joined(separator: ",")
        }.joined(separator: "\n")
    }

    private static func escapeCSVCell(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if cleaned.contains(",") || cleaned.contains("\"") || cleaned.contains("\n") {
            return "\"" + cleaned.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return cleaned
    }
}

/// Markdown 管道表格预扫描提取器（跳过代码围栏，支持标准 GFM 表格与 CSV/Markdown 导出）。
enum MarkdownTableExtractor {
    nonisolated static func extractTables(from markdown: String) -> [MarkdownTableData] {
        guard markdown.contains("|") else { return [] }
        let lines = markdown.components(separatedBy: .newlines)
        var tables: [MarkdownTableData] = []
        var inFence = false
        var fenceChar: Character = "`"
        var fenceLen = 3

        var i = 0
        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if !inFence {
                if let first = trimmed.first, first == "`" || first == "~" {
                    let count = trimmed.prefix(while: { $0 == first }).count
                    if count >= 3 {
                        inFence = true
                        fenceChar = first
                        fenceLen = count
                        i += 1
                        continue
                    }
                }
            } else {
                let count = trimmed.prefix(while: { $0 == fenceChar }).count
                if count >= fenceLen && trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                    inFence = false
                }
                i += 1
                continue
            }

            if i + 1 < lines.count,
               isPipeRow(lines[i]),
               isSeparatorRow(lines[i + 1]) {
                let headers = splitPipeCells(lines[i])
                var bodyRows: [[String]] = []
                var rawLines: [String] = [lines[i], lines[i + 1]]
                var j = i + 2
                while j < lines.count && isPipeRow(lines[j]) && !lines[j].trimmingCharacters(in: .whitespaces).isEmpty {
                    bodyRows.append(splitPipeCells(lines[j]))
                    rawLines.append(lines[j])
                    j += 1
                }
                if !headers.isEmpty {
                    tables.append(
                        MarkdownTableData(
                            index: tables.count,
                            headers: headers,
                            rows: bodyRows,
                            markdown: rawLines.joined(separator: "\n")
                        )
                    )
                }
                i = j
                continue
            }
            i += 1
        }
        return tables
    }

    private nonisolated static func isPipeRow(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|") else { return false }
        let cells = splitPipeCells(trimmed)
        return cells.count >= 2
    }

    private nonisolated static func isSeparatorRow(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.contains("|"), trimmed.contains("-") else { return false }
        let cells = splitPipeCells(trimmed)
        guard cells.count >= 2 else { return false }
        return cells.allSatisfy { cell in
            let s = cell.trimmingCharacters(in: .whitespaces)
            guard !s.isEmpty else { return false }
            return s.allSatisfy { $0 == "-" || $0 == ":" } && s.contains("-")
        }
    }

    private nonisolated static func splitPipeCells(_ line: String) -> [String] {
        var s = line.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("|") { s.removeFirst() }
        if s.hasSuffix("|") && !s.hasSuffix("\\|") { s.removeLast() }
        var cells: [String] = []
        var current = ""
        var escaped = false
        for ch in s {
            if escaped {
                current.append(ch)
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }
}

private struct MarkdownTablesKey: EnvironmentKey {
    static let defaultValue: [MarkdownTableData] = []
}

extension EnvironmentValues {
    var markdownFencedBlocks: [MarkdownFencedBlock] {
        get { self[MarkdownFencedBlocksKey.self] }
        set { self[MarkdownFencedBlocksKey.self] = newValue }
    }

    var markdownIsStreaming: Bool {
        get { self[MarkdownIsStreamingKey.self] }
        set { self[MarkdownIsStreamingKey.self] = newValue }
    }

    var markdownTables: [MarkdownTableData] {
        get { self[MarkdownTablesKey.self] }
        set { self[MarkdownTablesKey.self] = newValue }
    }
}

/// 纯函数匹配器：在预扫描的 `[MarkdownFencedBlock]` 中精准定位当前 `KownTextualCodeBlock` 对应的原始源码。
enum MarkdownFencedBlockMatcher {
    static func match(
        languageHint: String?,
        extractedContent: String?,
        in blocks: [MarkdownFencedBlock]
    ) -> MarkdownFencedBlock? {
        let normalizedHint = normalizeHint(languageHint)

        // 1) 若能读到 Textual 渲染文本，先做精确内容匹配（支持同语言多代码块 100% 区分）
        if let raw = extractedContent {
            let trimmedRaw = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if let exact = blocks.first(where: {
                $0.code.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedRaw
                && (normalizedHint == nil || normalizeHint($0.language) == normalizedHint)
            }) {
                return exact
            }
            if let exactAnyLang = blocks.first(where: {
                $0.code.trimmingCharacters(in: .whitespacesAndNewlines) == trimmedRaw
            }) {
                return exactAnyLang
            }
        }

        // 2) 回退按语言标签匹配首个对应块
        if let normalizedHint {
            if let byLang = blocks.first(where: { normalizeHint($0.language) == normalizedHint }) {
                return byLang
            }
        }
        return blocks.first
    }

    private static func normalizeHint(_ hint: String?) -> String? {
        guard let raw = hint?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !raw.isEmpty else { return nil }
        let token = raw.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }).first.map(String.init) ?? raw
        switch token {
        case "py", "python3": return "python"
        case "js", "node", "nodejs": return "javascript"
        case "tex", "math", "formula": return "latex"
        default: return token
        }
    }
}

/// 把正文里的 `[n]`(1≤n≤来源数)替换成指向对应来源的 markdown 链接,并以等宽角标样式呈现 `[n]`。
/// 这样答卡正文里的引用角标既可直接点开来源,又在 Duo 窄列与深浅色下具备清晰辨识度。
/// 来源为空、序号越界、或位于行内代码/代码块内（如 `` `arr[1]` ``）都原样保留。
///
/// 句级溯源:`knowledgeSources` 非空时,落在知识库编号集合里的 `[n]` 映射到自定义
/// scheme `kown-cite://n`,由 `.knowledgeCitationHost(...)` 拦截弹出原文片段(不走浏览器)。
/// 同一个 `[n]` 优先映射 web 来源(`n <= sources.count`),其余再尝试知识库编号。
///
/// 结果按内容记忆(见 `citationMemo`):静态历史卡的 body 会因父级/兄弟卡刷新被反复求值,
/// 同一段不变正文不必每帧重扫引用正则。
@MainActor
func citationLinkified(_ text: String, sources: [SourceRef], knowledgeSources: [KnowledgeSourceRef] = []) -> String {
    guard (!sources.isEmpty || !knowledgeSources.isEmpty), text.contains("[") else { return text }
    let key = CitationMemoKey(text: text, sources: sources, knowledgeSources: knowledgeSources)
    if let cached = citationMemo[key] { return cached }
    let knowledgeIndices = Set(knowledgeSources.map(\.index))
    let result = replaceCitationsSkippingCode(text) { n in
        if n <= sources.count {
            return "[`[\(n)]`](\(sources[n - 1].url))"
        }
        if knowledgeIndices.contains(n) {
            return "[`[\(n)]`](kown-cite://\(n))"
        }
        return nil
    }
    if citationMemo.count >= 128 { citationMemo.removeAll(keepingCapacity: true) }
    citationMemo[key] = result
    return result
}

/// 单遍扫描正文并跳过围栏代码块（```...```）与行内代码（`...`），只替换普通正文中的 `[n]` 角标。
private func replaceCitationsSkippingCode(_ text: String, linkFor: (Int) -> String?) -> String {
    var out = ""
    out.reserveCapacity(text.utf8.count + 32)

    var i = text.startIndex
    var segmentStart = i
    var inFencedCode = false
    var inInlineCode = false

    func flushSegment(upTo end: String.Index) {
        guard segmentStart < end else { return }
        let slice = text[segmentStart..<end]
        if inFencedCode || inInlineCode || !slice.contains("[") {
            out += slice
        } else {
            out += String(slice).replacing(/\[(\d{1,3})\]/) { match in
                guard let n = Int(match.1), n >= 1, let replacement = linkFor(n) else {
                    return String(match.0)
                }
                return replacement
            }
        }
    }

    while i < text.endIndex {
        if !inInlineCode, text[i...].hasPrefix("```") {
            flushSegment(upTo: i)
            let fenceEnd = text.index(i, offsetBy: 3)
            out += "```"
            inFencedCode.toggle()
            i = fenceEnd
            segmentStart = i
            continue
        }
        if !inFencedCode, text[i] == "`" {
            flushSegment(upTo: i)
            out.append("`")
            inInlineCode.toggle()
            i = text.index(after: i)
            segmentStart = i
            continue
        }
        i = text.index(after: i)
    }

    flushSegment(upTo: text.endIndex)
    return out
}

/// 引用替换的缓存 key:替换结果同时取决于正文与两组来源(序号映射到哪个 url、是否越界都由它们决定),
/// 三者一起做 key 才能保证命中即等价。
private struct CitationMemoKey: Hashable {
    let text: String
    let sources: [SourceRef]
    let knowledgeSources: [KnowledgeSourceRef]
}

/// citationLinkified 记忆表(模式同 `MD.blockExtrasMemo`):切回长会话时一屏几十张历史卡
/// 同帧重扫全文正则很卡。结果直接作为正文渲染,哈希碰撞不可接受,故用完整入参做 key
/// (String / 数组都是 COW,key 只持引用不复制);到 128 条清空封顶,防无限增长。
@MainActor private var citationMemo: [CitationMemoKey: String] = [:]

/// 模型输出渲染:
/// - **streaming=true**: 渲染**节流快照**的 markdown(每 ~200ms 取一次 text),把"每 chunk 重 parse
///   整段"(O(N²))降为按时间节流;未闭合代码围栏临时补全;流式期间不开 textSelection 更轻;超长(>6000 字)退回 raw。
/// - **finished**: 走 Textual 的 SwiftUI 原生 `StructuredText` 管线,保留代码块/表格/列表视觉,
///   同时通过 Environment 传递预扫描代码块以支持「一键运行 ▶」与原生数学公式排版。
struct MarkdownText: View {
    let text: String
    var streaming: Bool = false
    /// Selection creates an AnyTextLayoutCollection that is expensive inside
    /// nested ScrollViewReader/LazyVStack layouts. Keep it opt-in for callers
    /// that are not already offering copy/export controls.
    var selectable: Bool = true

    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.panelColumnWidth) private var panelColumnWidth
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var effectiveColumnWidth: CGFloat {
        MarkdownLayoutMetrics.effectiveColumnWidth(
            panelColumnWidth: panelColumnWidth,
            chatColumnWidth: chatColumnWidth
        )
    }

    private var isNarrow: Bool {
        MarkdownLayoutMetrics.isNarrowColumn(
            columnWidth: effectiveColumnWidth,
            horizontalSizeClass: horizontalSizeClass
        )
    }

    var body: some View {
        let allowSelection = selectable && !MD.isLonger(text, than: MD.maxSelectableChars)
        if streaming {
            // 只有正在生成的卡片才进流式分支(它独占一个节流定时器)。
            StreamingMarkdownText(text: text, isNarrow: isNarrow)
        } else if MD.isLonger(text, than: MD.maxFinishedChars) {
            MarkdownRawTextView(source: text, selectable: allowSelection, isNarrow: isNarrow)
                .equatable()  // 防失控:超长走 raw,避开 anchor/布局重路径
        } else {
            // 完成态允许系统文本选择:纯文本路径可跨段拖选,块级 Markdown 路径也能选中
            // 代码/表格/标题里的片段;流式分支仍关闭,避免每个 chunk 触发选择层重布局。
            // stylizeMathForDisplayCached 走记忆版:静态历史卡的 body 被反复求值时不再重跑数学词法扫描。
            MarkdownRenderView(
                source: MD.stylizeMathForDisplayCached(text),
                selectable: allowSelection,
                isNarrow: isNarrow
            )
            .equatable()
        }
    }
}

/// 流式专用子视图:**只有正在生成的卡片才创建定时器**。
/// 关键性能修复 —— 之前把 Timer.publish 挂在每个 MarkdownText 上,历史会话一屏几十上百个回答卡
/// 就有几十上百个定时器每 150ms 全部触发,渲染和切换都卡。静态历史卡现在零定时器。
private struct StreamingMarkdownText: View {
    let text: String
    let isNarrow: Bool
    /// 节流快照:每 ~200ms 取一次 text,把"每 chunk 重 parse 整段"(O(N²))降为按时间节流。
    @State private var snapshot: String = ""
    /// 已闭合且遇到 `\n\n` 的稳定前缀：仅在段落完结时更新一次，避免每次 200ms 整文重解析。
    @State private var frozenPrefix: String = ""
    @State private var styledFrozenPrefix: String = ""
    /// 当前仍在增长的尾部活跃块：每 ~200ms 仅增量重解析此小段。
    @State private var activeTail: String = ""
    @State private var styledActiveTail: String = ""
    private let tick = Timer.publish(every: 0.20, on: .main, in: .common).autoconnect()

    var body: some View {
        let src = snapshot.isEmpty ? text : snapshot
        return Group {
            if MD.isLonger(src, than: MD.maxLiveChars) {
                MarkdownRawTextView(source: src, selectable: false, isNarrow: isNarrow)
                    .equatable()
            } else {
                streamingBlocksView(fallbackSource: src)
            }
        }
        .onAppear { commitSnapshot(text) }
        .onReceive(tick) { _ in if snapshot != text { commitSnapshot(text) } }
    }

    @ViewBuilder
    private func streamingBlocksView(fallbackSource: String) -> some View {
        if !styledFrozenPrefix.isEmpty && !styledActiveTail.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                MarkdownRenderView(
                    source: styledFrozenPrefix,
                    selectable: false,
                    isNarrow: isNarrow,
                    isStreaming: true
                )
                .equatable()
                MarkdownRenderView(
                    source: styledActiveTail,
                    selectable: false,
                    isNarrow: isNarrow,
                    isStreaming: true
                )
                .equatable()
            }
        } else if !styledFrozenPrefix.isEmpty {
            MarkdownRenderView(
                source: styledFrozenPrefix,
                selectable: false,
                isNarrow: isNarrow,
                isStreaming: true
            )
            .equatable()
        } else {
            let tailSource = styledActiveTail.isEmpty
                ? MD.balancedFences(MD.stylizeMathForDisplay(fallbackSource))
                : styledActiveTail
            MarkdownRenderView(
                source: tailSource,
                selectable: false,
                isNarrow: isNarrow,
                isStreaming: true
            )
            .equatable()
        }
    }

    /// 推进快照并增量更新稳定前缀与活跃尾部(仅在事件回调里,不在 body 内改 @State)。
    private func commitSnapshot(_ newText: String) {
        snapshot = newText
        if MD.isLonger(newText, than: MD.maxLiveChars) {
            frozenPrefix = ""
            styledFrozenPrefix = ""
            activeTail = ""
            styledActiveTail = ""
            return
        }
        let split = MD.splitStreamingPrefix(newText)
        if split.frozenPrefix != frozenPrefix {
            frozenPrefix = split.frozenPrefix
            styledFrozenPrefix = split.frozenPrefix.isEmpty
                ? ""
                : MD.stylizeMathForDisplay(split.frozenPrefix)
        }
        if split.activeTail != activeTail || (styledActiveTail.isEmpty && !split.activeTail.isEmpty) {
            activeTail = split.activeTail
            styledActiveTail = split.activeTail.isEmpty
                ? ""
                : MD.balancedFences(MD.stylizeMathForDisplay(split.activeTail))
        }
    }
}

/// Equatable 包装:父视图仍会跟随 live text 高频刷新,但只要节流后的 source 与列宽档位没变,
/// SwiftUI 就不用重新跑 Textual 的 markdown 解析。
private struct MarkdownRenderView: View, Equatable {
    let source: String
    let selectable: Bool
    let isNarrow: Bool
    var isStreaming: Bool = false

    var body: some View {
        MD.rendered(for: source, selectable: selectable, isNarrow: isNarrow, isStreaming: isStreaming)
    }
}

private struct MarkdownRawTextView: View, Equatable {
    let source: String
    let selectable: Bool
    let isNarrow: Bool

    var body: some View {
        MD.rawText(source, selectable: selectable, isNarrow: isNarrow)
    }
}

/// MarkdownText 的纯函数 + 渲染帮手(无状态,可被流式 / 静态两路共享)。正则编译一次缓存。
@MainActor
enum MD {
    /// 流式期间渲染 markdown 的字符上限 —— 超过退回 raw,避免重 parse 卡顿。
    static let maxLiveChars = 6000
    /// 文本选择会创建额外布局集合。长回答已有复制/导出按钮,禁用选择能避开
    /// `AnyTextLayoutCollection` 与滚动锚点互相触发的重排循环。
    static let maxSelectableChars = 12_000
    /// 防失控:超长回答即使已完成也只渲 raw,绝不进 anchor/布局重路径(历史上撑出无限布局循环 + 14GB)。
    static let maxFinishedChars = 40000

    /// 流式前缀块切分：找到最后一个「围栏与块级公式均已闭合，且遇到 `\n\n`」的安全边界，
    /// 拆分为稳定 `frozenPrefix` 与增长中 `activeTail`，避免每次 200ms 整文重建 AST。
    nonisolated static func splitStreamingPrefix(_ text: String) -> (frozenPrefix: String, activeTail: String) {
        guard text.contains("\n\n") else { return ("", text) }

        var inFence = false
        var fenceChar: Character = "`"
        var fenceLen = 3
        var inDollarMath = false
        var inBracketMath = false

        var lastSafePrefixEnd: String.Index?
        var lastSafeTailStart: String.Index?

        var lineStart = text.startIndex
        var previousLineWasBlank = false
        var previousNonBlankEnd = text.startIndex

        while lineStart < text.endIndex {
            let lineBreak = text[lineStart...].firstIndex(of: "\n") ?? text.endIndex
            let rawLine = text[lineStart..<lineBreak]
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            let nextLineStart = lineBreak < text.endIndex ? text.index(after: lineBreak) : text.endIndex

            if trimmed.isEmpty {
                if !inFence && !inDollarMath && !inBracketMath && !previousLineWasBlank && previousNonBlankEnd > text.startIndex {
                    lastSafePrefixEnd = previousNonBlankEnd
                    lastSafeTailStart = nextLineStart
                }
                previousLineWasBlank = true
            } else {
                previousLineWasBlank = false
                if !inFence {
                    if let first = trimmed.first, first == "`" || first == "~" {
                        let count = trimmed.prefix(while: { $0 == first }).count
                        if count >= 3 {
                            inFence = true
                            fenceChar = first
                            fenceLen = count
                        }
                    } else {
                        if trimmed == "$$" {
                            inDollarMath.toggle()
                        } else if trimmed.hasPrefix("$$"), !trimmed.dropFirst(2).contains("$$") {
                            inDollarMath = true
                        } else if inDollarMath, trimmed.hasSuffix("$$") {
                            inDollarMath = false
                        }
                        if trimmed == "\\[" || (trimmed.hasPrefix("\\[") && !trimmed.contains("\\]")) {
                            inBracketMath = true
                        } else if inBracketMath, trimmed.contains("\\]") {
                            inBracketMath = false
                        }
                    }
                } else {
                    let count = trimmed.prefix(while: { $0 == fenceChar }).count
                    if count >= fenceLen && trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                        inFence = false
                    }
                }
                previousNonBlankEnd = lineBreak
            }

            lineStart = nextLineStart
        }

        guard let prefixEnd = lastSafePrefixEnd, let tailStart = lastSafeTailStart else {
            return ("", text)
        }
        let prefix = String(text[..<prefixEnd])
        let tail = tailStart < text.endIndex ? String(text[tailStart...]) : ""
        return (prefix, tail)
    }

    static func isLonger(_ text: String, than limit: Int) -> Bool {
        guard let idx = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex) else {
            return false
        }
        return idx < text.endIndex
    }

    /// 预扫描 Markdown 文本中的全部围栏代码块（支持 ```` ``` ```` 与 `~~~`），
    /// 供 `KownTextualCodeBlockStyle` 通过 Environment 获取源码以支持「一键运行 ▶」、原生公式排版与交互图表预览。
    static func extractFencedBlocks(from markdown: String) -> [MarkdownFencedBlock] {
        guard markdown.contains("```") || markdown.contains("~~~") else { return [] }
        var blocks: [MarkdownFencedBlock] = []
        var inFence = false
        var fenceChar: Character = "`"
        var fenceLen = 3
        var currentLanguage: String?
        var buffer: [Substring] = []

        for rawLine in markdown.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if let first = trimmed.first, first == "`" || first == "~" {
                    let count = trimmed.prefix(while: { $0 == first }).count
                    if count >= 3 {
                        let info = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
                        let lang = info.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," }).first.map(String.init)
                        inFence = true
                        fenceChar = first
                        fenceLen = count
                        currentLanguage = lang?.isEmpty == true ? nil : lang
                        buffer = []
                        continue
                    }
                }
            } else {
                let count = trimmed.prefix(while: { $0 == fenceChar }).count
                if count >= fenceLen && trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                    let code = buffer.map(String.init).joined(separator: "\n")
                    let isFormula = MarkdownLayoutMetrics.normalizedCodeBadge(currentLanguage).isFormula
                    blocks.append(MarkdownFencedBlock(
                        index: blocks.count,
                        language: currentLanguage,
                        code: code,
                        isFormula: isFormula,
                        isClosed: true
                    ))
                    inFence = false
                    currentLanguage = nil
                    buffer = []
                } else {
                    buffer.append(rawLine)
                }
            }
        }

        if inFence {
            let code = buffer.map(String.init).joined(separator: "\n")
            let isFormula = MarkdownLayoutMetrics.normalizedCodeBadge(currentLanguage).isFormula
            blocks.append(MarkdownFencedBlock(
                index: blocks.count,
                language: currentLanguage,
                code: code,
                isFormula: isFormula,
                isClosed: false
            ))
        }
        return blocks
    }

    @ViewBuilder
    static func rawText(_ s: String, selectable: Bool, isNarrow: Bool = false) -> some View {
        Text(s)
            .textSelectable(selectable)
            .font(.body)
            .lineSpacing(MarkdownLayoutMetrics.rawLineSpacing(isNarrow: isNarrow))
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// `selectable` 只在完成态开启;流式期间关闭,避免高频刷新时选择层反复重布局。
    /// `isStreaming == true` 时跳过写入全局静态缓存表，防止流式瞬态前缀驱逐历史卡缓存。
    @ViewBuilder
    static func rendered(for src: String, selectable: Bool, isNarrow: Bool = false, isStreaming: Bool = false) -> some View {
        let prepared = linkifiedMarkdownCached(src, cacheResult: !isStreaming)
        let fencedBlocks = extractFencedBlocks(from: prepared)
        let extractedTables = (!isStreaming && prepared.contains("|"))
            ? MarkdownTableExtractor.extractTables(from: prepared)
            : []
        let base = StructuredText(markdown: prepared)
            .textual.structuredTextStyle(.gitHub)
            .textual.inlineStyle(kownInlineStyle)
            .textual.paragraphStyle(KownParagraphStyle(isNarrow: isNarrow))
            .textual.codeBlockStyle(KownTextualCodeBlockStyle(isNarrow: isNarrow, interactive: true))
            .textual.blockQuoteStyle(KownBlockQuoteStyle(isNarrow: isNarrow))
            .kownEraseToAnyView()
        let styled = base
            .textual.tableStyle(KownTableStyle(isNarrow: isNarrow))
            .textual.tableCellStyle(KownTableCellStyle(isNarrow: isNarrow))
            .textual.mathProperties(
                MathProperties(
                    fontScale: MarkdownLayoutMetrics.mathFontScale(isNarrow: isNarrow),
                    textAlignment: .center
                )
            )
            .textual.overflowMode(.scroll)
            .kownEraseToAnyView()
        let contextual = styled
            .environment(\.markdownFencedBlocks, fencedBlocks)
            .environment(\.markdownIsStreaming, isStreaming)
            .environment(\.markdownTables, extractedTables)
            .kownEraseToAnyView()
        let sized = contextual
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
        if selectable {
            sized.textual.textSelection(.enabled)
        } else {
            sized
        }
    }

    /// 分享图/PDF 使用同一原生 Markdown 管线,但关闭横向滚动并隐藏交互按钮,避免导出图片被长代码行撑宽。
    @ViewBuilder
    static func renderedForExport(_ src: String) -> some View {
        let fencedBlocks = extractFencedBlocks(from: src)
        StructuredText(markdown: src)
            .textual.structuredTextStyle(.gitHub)
            .textual.inlineStyle(kownInlineStyle)
            .textual.paragraphStyle(KownParagraphStyle(isNarrow: true))
            .textual.codeBlockStyle(KownTextualCodeBlockStyle(isNarrow: true, interactive: false))
            .textual.blockQuoteStyle(KownBlockQuoteStyle(isNarrow: true))
            .textual.tableStyle(KownTableStyle(isNarrow: true))
            .textual.tableCellStyle(KownTableCellStyle(isNarrow: true))
            .textual.mathProperties(MathProperties(fontScale: 1.06, textAlignment: .center))
            .textual.overflowMode(.wrap)
            .environment(\.markdownFencedBlocks, fencedBlocks)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private static var kownInlineStyle: InlineStyle {
        InlineStyle()
            .code(.monospaced, .fontScale(0.86), .backgroundColor(inlineCodeBackground))
            .strong(.fontWeight(.semibold))
            .link(.foregroundColor(.accentColor), .fontWeight(.semibold))
    }

    // 裸 URL → markdown 链接。lookbehind 跳过已是 `](url)` / `<url>` / `"url"` 的情况。
    private static let bareURLRe = try? NSRegularExpression(
        pattern: #"(?<![\(<\]"])https?://[^\s<>)\]"，。、;；】)]+"#
    )
    /// 把正文里的裸链接(如来源 URL)转成可点击的 markdown 链接 `[url](url)`。
    /// 仅用于无代码块的 AttributedString 渲染路径(那条路径不会有 ``` 代码,不怕误伤)。
    static func linkify(_ s: String) -> String {
        guard s.contains("http"), let re = bareURLRe else { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        re.enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            let url = ns.substring(with: m.range)
            result += "[\(url)](\(url))"
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// 裸链接补 markdown 语法的记忆版,供 Textual 解析前使用。
    /// 只处理无代码块/表格/任务列表的轻量正文,避免误改代码块里的 URL。
    private static var linkifiedMarkdownMemo: [String: String] = [:]

    static var linkifiedMarkdownMemoCountForTesting: Int { linkifiedMarkdownMemo.count }
    static var blockExtrasMemoCountForTesting: Int { blockExtrasMemo.count }

    static func resetMemoCachesForTesting() {
        linkifiedMarkdownMemo.removeAll(keepingCapacity: false)
        blockExtrasMemo.removeAll(keepingCapacity: false)
    }

    static func linkifiedMarkdownCached(_ s: String, cacheResult: Bool = true) -> String {
        if hasBlockLevelExtras(s, cacheResult: cacheResult) { return s }
        if let cached = linkifiedMarkdownMemo[s] { return cached }
        let result = linkify(s)
        if cacheResult {
            if linkifiedMarkdownMemo.count >= 128 { linkifiedMarkdownMemo.removeAll(keepingCapacity: true) }
            linkifiedMarkdownMemo[s] = result
        }
        return result
    }

    /// 流式中途若有未闭合的 ``` 代码围栏,临时补一个收尾,避免半个围栏把后文都吞成代码。
    static func balancedFences(_ s: String) -> String {
        let fences = s.components(separatedBy: "```").count - 1
        return fences % 2 == 1 ? s + "\n```" : s
    }

    /// 数学公式（`$$...$$` / `\[...\]` / `$...$` / `\(...\)`）→ 等宽样式(块=代码块,行内=行内 code),可复制。
    /// 使用单遍词法扫描器：严格跳过代码围栏与行内代码，并避免把「$5」这类货币误判成公式。
    static func stylizeMath(_ s: String) -> String {
        MathDelimiterLexer.transform(s, blockFenceTag: "", trimBlock: false)
    }

    /// 展示增强版数学公式预处理：将块级 `$$...$$` 与 `\[...\]` 标记为 `latex` 围栏并清理首尾空行，
    /// 使 `KownTextualCodeBlock` 以原生 `MathFormulaView`（支持点击一键复制原始 LaTeX）呈现，
    /// 同时完整跳过代码围栏、保留货币 `$5` 不误判，并与既有 `stylizeMath` / `DuoResponseCardUITests` 100% 兼容。
    static func stylizeMathForDisplay(_ s: String) -> String {
        MathDelimiterLexer.transform(s, blockFenceTag: "latex", trimBlock: true)
    }

    /// stylizeMath 记忆表 + 记忆版入口:**仅完成态**走这里(MarkdownText 静态分支)。
    private static var stylizeMathMemo: [String: String] = [:]
    private static var stylizeMathDisplayMemo: [String: String] = [:]

    static func stylizeMathCached(_ s: String) -> String {
        if let cached = stylizeMathMemo[s] { return cached }
        let result = stylizeMath(s)
        if stylizeMathMemo.count >= 128 { stylizeMathMemo.removeAll(keepingCapacity: true) }
        stylizeMathMemo[s] = result
        return result
    }

    static func stylizeMathForDisplayCached(_ s: String) -> String {
        if let cached = stylizeMathDisplayMemo[s] { return cached }
        let result = stylizeMathForDisplay(s)
        if stylizeMathDisplayMemo.count >= 128 { stylizeMathDisplayMemo.removeAll(keepingCapacity: true) }
        stylizeMathDisplayMemo[s] = result
        return result
    }

    private static func replaceCapture(_ s: String, _ re: NSRegularExpression?, _ transform: (String) -> String) -> String {
        guard let re else { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        re.enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m, m.numberOfRanges >= 2 else { return }
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            result += transform(ns.substring(with: m.range(at: 1)))
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    /// hasBlockLevelExtras 记忆表
    private static var blockExtrasMemo: [Int: Bool] = [:]

    /// 含代码块 / 表格 / 任务列表时不做裸 URL linkify,避免误改 block 内源码。
    static func hasBlockLevelExtras(_ text: String, cacheResult: Bool = true) -> Bool {
        let key = text.hashValue
        if let cached = blockExtrasMemo[key] { return cached }
        let result = computeHasBlockLevelExtras(text)
        if cacheResult {
            if blockExtrasMemo.count >= 128 { blockExtrasMemo.removeAll(keepingCapacity: true) }
            blockExtrasMemo[key] = result
        }
        return result
    }

    private static func computeHasBlockLevelExtras(_ text: String) -> Bool {
        text.contains("```")
        || text.contains("~~~")
        || text.range(of: #"^\|.+\|"#, options: [.regularExpression, .anchored]) != nil
        || text.range(of: #"\n\|.+\|"#, options: .regularExpression) != nil
        || text.range(of: #"(?m)^[ \t]*[-*] \[[ xX]\] "#, options: .regularExpression) != nil
        // 标题 / 分割线交给 Textual 原生结构化渲染。
    }

    private static let headingRe = try? NSRegularExpression(
        pattern: #"(?m)^[ \t]{0,3}#{1,6}[ \t]+(.+?)[ \t]*#*[ \t]*$"#
    )
    private static let horizontalRuleRe = try? NSRegularExpression(
        pattern: #"(?m)^[ \t]{0,3}([-*_])(?:[ \t]*\1){2,}[ \t]*$"#
    )

    /// 旧单 `Text` 路径的规范化 helper。Textual 渲染不再使用它,保留给单元测试和兼容调用方。
    static func selectableRichMarkdown(_ s: String) -> String {
        var out = replaceCapture(s, headingRe) { "**\($0)**" }
        out = replaceMatches(out, horizontalRuleRe) { _ in "────────" }
        return out
    }

    private static func replaceMatches(_ s: String, _ re: NSRegularExpression?, _ transform: (String) -> String) -> String {
        guard let re else { return s }
        let ns = s as NSString
        var result = ""
        var last = 0
        re.enumerateMatches(in: s, range: NSRange(location: 0, length: ns.length)) { m, _, _ in
            guard let m else { return }
            result += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            result += transform(ns.substring(with: m.range))
            last = m.range.location + m.range.length
        }
        result += ns.substring(from: last)
        return result
    }

    static var inlineCodeBackground: Color { Color.primary.opacity(0.085) }
}

// MARK: - Duo 适配版 Textual 块级样式

private struct KownParagraphStyle: StructuredText.ParagraphStyle {
    let isNarrow: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .textual.lineSpacing(.fontScaled(MarkdownLayoutMetrics.paragraphLineSpacingScale(isNarrow: isNarrow)))
            .textual.blockSpacing(
                .init(top: 0, bottom: MarkdownLayoutMetrics.paragraphBottomSpacing(isNarrow: isNarrow))
            )
    }
}

private struct KownBlockQuoteStyle: StructuredText.BlockQuoteStyle {
    let isNarrow: Bool

    func makeBody(configuration: Configuration) -> some View {
        KownBlockQuoteContainer(configuration: configuration, isNarrow: isNarrow)
    }
}

private struct KownBlockQuoteContainer: View {
    let configuration: StructuredText.BlockStyleConfiguration
    let isNarrow: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(Color.accentColor.opacity(isDark ? 0.65 : 0.48))
                .frame(width: 3)
                .padding(.vertical, 3)

            configuration.label
                .foregroundStyle(.secondary)
                .padding(.leading, isNarrow ? 10 : 12)
                .padding(.trailing, isNarrow ? 8 : 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 6)
        .background(
            Color.primary.opacity(isDark ? 0.05 : 0.03),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .textual.blockSpacing(.init(top: 4, bottom: isNarrow ? 10 : 12))
    }
}

private struct KownTableStyle: StructuredText.TableStyle {
    let isNarrow: Bool

    func makeBody(configuration: Configuration) -> some View {
        KownTableContainer(configuration: configuration, isNarrow: isNarrow)
    }
}

private struct KownTableContainer: View {
    let configuration: StructuredText.TableStyleConfiguration
    let isNarrow: Bool
    @State private var copiedKind: String? = nil
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.markdownIsStreaming) private var isStreaming
    @Environment(\.markdownTables) private var markdownTables

    private static let borderWidth: CGFloat = 1
    private var isDark: Bool { colorScheme == .dark }
    private var primaryTable: MarkdownTableData? { markdownTables.first }

    var body: some View {
        let headerFill = Color.accentColor.opacity(isDark ? 0.14 : 0.08)
        let stripeFill = Color.primary.opacity(isDark ? 0.045 : 0.028)
        let dividerColor = Color.primary.opacity(isDark ? 0.14 : 0.10)

        let tableGrid = configuration.label
            .textual.tableCellSpacing(horizontal: Self.borderWidth, vertical: Self.borderWidth)
            .textual.tableBackground { layout in
                Canvas { context, _ in
                    if layout.numberOfRows > 0 {
                        context.fill(
                            Path(layout.rowBounds(0).integral),
                            with: .color(headerFill)
                        )
                    }
                    for row in layout.rowIndices.dropFirst() where row.isMultiple(of: 2) {
                        context.fill(
                            Path(layout.rowBounds(row).integral),
                            with: .color(stripeFill)
                        )
                    }
                }
            }
            .textual.tableOverlay { layout in
                Canvas { context, _ in
                    for divider in layout.dividers() {
                        context.fill(
                            Path(divider),
                            with: .color(dividerColor)
                        )
                    }
                }
            }
            .padding(Self.borderWidth)
            .kownEraseToAnyView()

        VStack(alignment: .leading, spacing: 0) {
            if !isStreaming, let table = primaryTable {
                tableToolbar(table)
                Rectangle()
                    .fill(dividerColor)
                    .frame(height: 1)
            }
            tableGrid
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(dividerColor, lineWidth: Self.borderWidth)
        }
        .textual.blockSpacing(.init(top: 4, bottom: isNarrow ? 12 : 14))
    }

    private func tableToolbar(_ table: MarkdownTableData) -> some View {
        let info = HStack(spacing: isNarrow ? 5 : 8) {
            Label("\(table.bodyRowCount) 行 × \(table.columnCount) 列", systemImage: "tablecells")
                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)

            if isNarrow && table.columnCount >= 3 {
                Text("可横滑")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        let actions = HStack(spacing: 6) {
            tableCopyPill(
                key: "md",
                title: isNarrow ? "MD" : "复制表格",
                payload: table.markdown
            )
            tableCopyPill(
                key: "csv",
                title: "CSV",
                payload: table.csvText
            )
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: isNarrow ? 5 : 8) {
                info
                Spacer(minLength: 4)
                actions
            }
            VStack(alignment: .leading, spacing: 5) {
                info
                actions
            }
        }
        .padding(.horizontal, isNarrow ? 8 : 10)
        .padding(.vertical, 5)
        .background(Color.primary.opacity(isDark ? 0.055 : 0.032))
        .accessibilityElement(children: .contain)
    }

    private func tableCopyPill(key: String, title: String, payload: String) -> some View {
        let isCopied = copiedKind == key
        return Button {
            Platform.copyText(payload)
            withAnimation(.easeInOut(duration: 0.14)) { copiedKind = key }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                if copiedKind == key {
                    withAnimation(.easeInOut(duration: 0.14)) { copiedKind = nil }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 9.5, weight: .semibold))
                Text(isCopied ? "已复制" : title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(isCopied ? Color.green : Color.secondary)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background((isCopied ? Color.green : Color.secondary).opacity(isDark ? 0.16 : 0.09), in: Capsule())
            #if os(iOS)
            .frame(minHeight: 32)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
        }
        .buttonStyle(.plain)
        .accessibilityLabel("复制\(title)")
    }
}

private struct KownTableCellStyle: StructuredText.TableCellStyle {
    let isNarrow: Bool

    func makeBody(configuration: Configuration) -> some View {
        let insets = MarkdownLayoutMetrics.tableCellPadding(isNarrow: isNarrow)
        configuration.label
            .fontWeight(configuration.row == 0 ? .semibold : .regular)
            .textual.fontScale(isNarrow ? 0.92 : 0.96)
            .padding(insets)
            .textual.lineSpacing(.fontScaled(0.24))
    }
}

/// Textual 代码块/公式块样式:独立顶栏承载语言标识、一键运行 ▶、交互预览与复制按钮；
/// LaTeX 公式块采用原生 `MathFormulaView` 排版并支持一键复制原始 LaTeX。
private struct KownTextualCodeBlockStyle: StructuredText.CodeBlockStyle {
    let isNarrow: Bool
    var interactive: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        KownTextualCodeBlock(
            configuration: configuration,
            isNarrow: isNarrow,
            interactive: interactive
        )
    }
}

private struct KownTextualCodeBlock: View {
    let configuration: StructuredText.CodeBlockStyleConfiguration
    let isNarrow: Bool
    let interactive: Bool

    @State private var copied = false
    @State private var showFormulaSource = false
    @State private var showDataPreview = true
    /// 复活的孤岛组件：每个可运行代码块独立持有一个 `CodeRunController`，仅局部重渲当前块。
    @State private var runController = CodeRunController()

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.markdownFencedBlocks) private var fencedBlocks
    @Environment(\.markdownIsStreaming) private var isStreaming

    private var isDark: Bool { colorScheme == .dark }
    private var badgeInfo: (label: String, isFormula: Bool) {
        MarkdownLayoutMetrics.normalizedCodeBadge(configuration.languageHint)
    }
    private var isFormula: Bool { badgeInfo.isFormula }
    private var containerCorner: CGFloat { isNarrow ? 11 : 12 }

    /// 匹配到的预扫描围栏代码块（携带闭合态 `isClosed` 与完整源码）。
    private var matchedBlock: MarkdownFencedBlock? {
        let extracted = Self.extractCodeText(from: configuration.codeBlock)
        return MarkdownFencedBlockMatcher.match(
            languageHint: configuration.languageHint,
            extractedContent: extracted,
            in: fencedBlocks
        )
    }

    /// 解析当前代码块的真实源码文本（优先结合 Textual 反射片段与 Environment 预扫描围栏列表）。
    private var resolvedCode: String? {
        if let matched = matchedBlock {
            return matched.code
        }
        return Self.extractCodeText(from: configuration.codeBlock)
    }

    /// 仅非流式闭合代码块且字数在安全上限内时启用原生 `SyntaxHighlighter` 语法着色，流式态保持零开销纯文本。
    private var highlightedCode: AttributedString? {
        guard !isFormula, extendedDataKind == nil else { return nil }
        guard let block = matchedBlock else { return nil }
        guard SyntaxHighlighter.canHighlightInMarkdown(
            code: block.code,
            isStreaming: isStreaming,
            isClosed: block.isClosed
        ) else {
            return nil
        }
        return SyntaxHighlighter.highlightCached(
            block.code,
            language: block.language ?? configuration.languageHint,
            colorScheme: colorScheme
        )
    }

    private var codeLineCount: Int {
        guard let code = resolvedCode, !code.isEmpty else { return 0 }
        return code.components(separatedBy: .newlines).count
    }

    private var runnableLang: String? {
        guard interactive, !isFormula, resolvedCode != nil else { return nil }
        return runnableLanguage(forFence: configuration.languageHint)
    }

    private var extendedDataKind: ExtendedArtifactKind? {
        guard !isFormula, let source = resolvedCode else { return nil }
        return ArtifactBlock.detectExtendedKind(languageHint: configuration.languageHint, source: source)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 0) {
                if interactive || configuration.languageHint != nil {
                    headerBar
                    Rectangle()
                        .fill(
                            isFormula
                                ? Color.accentColor.opacity(isDark ? 0.22 : 0.14)
                                : Color.primary.opacity(isDark ? 0.10 : 0.08)
                        )
                        .frame(height: 1)
                }

                if isFormula, let latex = resolvedCode, !latex.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !showFormulaSource {
                    MathFormulaView(latex: latex, isNarrow: isNarrow, interactive: interactive)
                        .frame(maxWidth: .infinity, alignment: .center)
                } else if let dataKind = extendedDataKind, let dataSource = resolvedCode, showDataPreview {
                    InteractiveDataPreviewView(kind: dataKind, source: dataSource)
                        .padding(isNarrow ? 8 : 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if let highlighted = highlightedCode {
                    let codeText = Text(highlighted)
                        .font(.system(size: isNarrow ? 12.5 : 13, design: .monospaced))
                        .lineSpacing(3.5)
                        .fixedSize(horizontal: interactive, vertical: true)
                        .padding(.horizontal, isNarrow ? 10 : 12)
                        .padding(.vertical, 10)
                    if interactive {
                        ScrollView(.horizontal, showsIndicators: true) {
                            codeText
                                .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                        }
                    } else {
                        codeText
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                } else {
                    Overflow {
                        configuration.label
                            .textual.lineSpacing(.fontScaled(isFormula ? 0.30 : 0.24))
                            .textual.fontScale(MarkdownLayoutMetrics.codeFontScale(isNarrow: isNarrow, isFormula: isFormula))
                            .monospaced()
                            .padding(.horizontal, isNarrow ? 10 : 12)
                            .padding(.vertical, isFormula ? 12 : 10)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }
            .background(containerFill)
            .clipShape(RoundedRectangle(cornerRadius: containerCorner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: containerCorner, style: .continuous)
                    .strokeBorder(containerStroke, lineWidth: 1)
            }

            // 在代码块下方内联展开 CodeRunResultPanel（含实时运行状态、stdout/stderr、产物预览与「让 AI 修复」）
            if interactive, let lang = runnableLang, let code = resolvedCode, runController.phase != .idle {
                CodeRunResultPanel(controller: runController, language: lang, code: code)
            }
        }
        .textual.blockSpacing(.fontScaled(top: 0.55, bottom: 0.65))
    }

    private var actionButtonCount: Int {
        guard interactive else { return 0 }
        var count = 1 // copyButton
        if (isFormula && resolvedCode != nil) || extendedDataKind != nil {
            count += 1
        }
        if runnableLang != nil && resolvedCode != nil {
            count += 1
        }
        return count
    }

    private var usesCompactActionButtons: Bool {
        MarkdownLayoutMetrics.usesCompactCodeHeaderButtons(
            isNarrow: isNarrow,
            actionButtonCount: actionButtonCount
        )
    }

    private var headerBar: some View {
        HStack(spacing: isNarrow ? 4 : 6) {
            Image(systemName: isFormula ? "function" : (extendedDataKind?.symbol ?? "chevron.left.forwardslash.chevron.right"))
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(isFormula ? Color.accentColor : Color.secondary)

            Text(badgeInfo.label)
                .font(.system(size: 10.5, weight: .bold, design: .monospaced))
                .foregroundStyle(isFormula ? Color.accentColor : Color.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
                .layoutPriority(0)

            if !isNarrow, !isFormula, codeLineCount >= 2 {
                Text("\(codeLineCount) 行")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
                    .fixedSize()
            }

            Spacer(minLength: 4)

            HStack(spacing: isNarrow ? 2 : 6) {
                if interactive, isFormula, resolvedCode != nil {
                    togglePillButton(
                        title: showFormulaSource ? "渲染" : "源码",
                        icon: showFormulaSource ? "function" : "curlybraces",
                        iconOnly: usesCompactActionButtons
                    ) {
                        withAnimation(.easeInOut(duration: 0.14)) { showFormulaSource.toggle() }
                    }
                }

                if interactive, extendedDataKind != nil {
                    togglePillButton(
                        title: showDataPreview ? "源码" : "预览",
                        icon: showDataPreview ? "doc.plaintext" : "chart.bar.xaxis",
                        iconOnly: usesCompactActionButtons
                    ) {
                        withAnimation(.easeInOut(duration: 0.14)) { showDataPreview.toggle() }
                    }
                }

                if interactive, let lang = runnableLang, let code = resolvedCode {
                    runButton(language: lang, code: code)
                }

                if interactive {
                    copyButton
                }
            }
            .layoutPriority(1)
        }
        .padding(.horizontal, isNarrow ? 10 : 12)
        #if os(iOS)
        .padding(.vertical, 0)
        #else
        .padding(.vertical, 6)
        #endif
        .background(
            isFormula
                ? Color.accentColor.opacity(isDark ? 0.12 : 0.07)
                : Color.primary.opacity(isDark ? 0.065 : 0.04)
        )
    }

    private func togglePillButton(title: String, icon: String, iconOnly: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                if !iconOnly {
                    Text(title)
                        .font(.system(size: 10.5, weight: .semibold))
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .foregroundStyle(Color.secondary)
            .padding(.horizontal, iconOnly ? 8 : 7)
            .padding(.vertical, 4)
            .frame(minHeight: isNarrow ? 28 : 24)
            .background(Color.secondary.opacity(isDark ? 0.16 : 0.09), in: Capsule())
            #if os(iOS)
            .frame(minWidth: TapTarget.iconSide, minHeight: TapTarget.chipHeight ?? 44)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
        }
        .buttonStyle(.plain)
        .help(title)
        .accessibilityLabel(title)
    }

    private func runButton(language: String, code: String) -> some View {
        let isRunning = runController.phase == .running
        return Button {
            if isRunning {
                runController.cancel()
            } else {
                runController.run(language: language, code: code)
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isRunning ? "stop.fill" : "play.fill")
                    .font(.system(size: 9.5, weight: .bold))
                Text(isRunning ? "停止" : "运行")
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(isRunning ? Color.orange : Color.accentColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minHeight: isNarrow ? 28 : 24)
            .background(
                (isRunning ? Color.orange : Color.accentColor).opacity(isDark ? 0.20 : 0.12),
                in: Capsule()
            )
            #if os(iOS)
            .frame(minWidth: TapTarget.iconSide, minHeight: TapTarget.chipHeight ?? 44)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
        }
        .buttonStyle(.plain)
        .help(isRunning ? "停止运行" : "在本地沙箱运行代码")
        .accessibilityLabel(isRunning ? "停止运行" : "运行代码")
    }

    private var containerFill: Color {
        if isFormula {
            return Color.accentColor.opacity(isDark ? 0.08 : 0.04)
        }
        return Color.primary.opacity(isDark ? 0.055 : 0.036)
    }

    private var containerStroke: Color {
        if isFormula {
            return Color.accentColor.opacity(isDark ? 0.28 : 0.18)
        }
        return Color.primary.opacity(isDark ? 0.12 : 0.09)
    }

    private var copyButton: some View {
        let copyTitle = MarkdownLayoutMetrics.codeCopyTitle(
            copied: copied,
            isFormula: isFormula,
            isCompact: usesCompactActionButtons
        )
        return Button {
            if isFormula, let rawLatex = resolvedCode {
                Platform.copyText(rawLatex)
            } else {
                configuration.codeBlock.copyToPasteboard()
            }
            withAnimation(.easeInOut(duration: 0.15)) { copied = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                withAnimation(.easeInOut(duration: 0.15)) { copied = false }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: copied ? "checkmark" : "doc.on.doc")
                    .font(.system(size: 10.5, weight: .semibold))
                Text(copyTitle)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .foregroundStyle(copied ? Color.green : Color.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .frame(minHeight: isNarrow ? 28 : 24)
            .background(
                (copied ? Color.green : Color.secondary).opacity(isDark ? 0.18 : 0.10),
                in: Capsule()
            )
            #if os(iOS)
            .frame(minWidth: TapTarget.iconSide, minHeight: TapTarget.chipHeight ?? 44)
            .contentShape(Rectangle())
            #else
            .contentShape(Capsule())
            #endif
        }
        .buttonStyle(.plain)
        .help(copied ? "已复制" : (isFormula ? "复制公式" : "复制代码"))
        .accessibilityLabel(copyTitle)
    }

    /// 零副作用提取 Textual `CodeBlockProxy` 的源码文本，用于与 Environment 预扫描围栏列表精确匹配。
    private static func extractCodeText(from proxy: StructuredText.CodeBlockProxy) -> String? {
        for child in Mirror(reflecting: proxy).children {
            if let sub = child.value as? AttributedSubstring {
                return String(sub.characters)
            }
            if let str = child.value as? AttributedString {
                return String(str.characters)
            }
        }
        return nil
    }
}

private extension View {
    /// 按需开启文本选择(流式期间关掉更轻)。两个 TextSelectability 具体类型不同,不能用三元值,故用此包装。
    @ViewBuilder func textSelectable(_ on: Bool) -> some View {
        if on { self.textSelection(.enabled) } else { self }
    }
}
