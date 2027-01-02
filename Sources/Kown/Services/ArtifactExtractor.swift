import Foundation

/// 从(流式)markdown 文本里抽出可预览的 fenced 代码块(```html / ```svg / ```mermaid)。
///
/// 与 `MD.balancedFences`(只补未闭合围栏)互补:这里真正把围栏内容**抽出来**。
/// 最后一个未闭合围栏标 `isClosed=false`,以便流式中途也能边流边预览。
/// 轻量(单次按行扫描),跑在面板的节流快照上,不在每个 chunk 上跑。
enum ArtifactExtractor {
    static func extract(_ text: String) -> [ArtifactBlock] {
        guard text.contains("```") else { return [] }
        var blocks: [ArtifactBlock] = []
        var inFence = false
        var fenceKind: ArtifactKind?
        var buffer: [Substring] = []
        var nextID = 0

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    let info = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inFence = true
                    fenceKind = kind(forInfo: info)
                    buffer = []
                }
            } else {
                if trimmed == "```" || trimmed == "~~~" || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    if let k = fenceKind {
                        let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
                        if !src.isEmpty {
                            blocks.append(ArtifactBlock(id: nextID, kind: k, source: src, isClosed: true))
                            nextID += 1
                        }
                    }
                    inFence = false
                    fenceKind = nil
                    buffer = []
                } else {
                    buffer.append(rawLine)
                }
            }
        }
        // 流式中途:围栏还没闭合,但已有内容 → 当作未闭合 artifact 先预览。
        if inFence, let k = fenceKind {
            let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
            if !src.isEmpty {
                blocks.append(ArtifactBlock(id: nextID, kind: k, source: src, isClosed: false))
            }
        }
        return blocks
    }

    // MARK: - 「让 AI 修改」支持

    /// 从「让 AI 修改」的回复里抽出修改后的完整代码。
    /// 优先取与原 artifact **同类**的围栏块;退而取第一个围栏块;
    /// 回复完全没有围栏时,整段去空白后作为代码(模型偶尔会裸输出)。
    static func revisedSource(fromReply reply: String, kind: ArtifactKind) -> String? {
        let matching = extract(reply)
        if let block = matching.first(where: { $0.kind == kind }) ?? matching.first {
            return block.source
        }
        // 任意语言围栏(```css、```js 或裸 ```)— extract 只认 html/svg/mermaid,这里兜底。
        if let generic = firstFencedBlock(in: reply) { return generic }
        let trimmed = reply.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !trimmed.contains("```") else { return nil }
        return trimmed
    }

    /// 「让 AI 修改」的 system 指令:要求返回完整代码 + 单代码块,便于机器解析。
    static func revisionSystemPrompt(for kind: ArtifactKind) -> String {
        let lang: String
        switch kind {
        case .html: lang = "html"
        case .svg: lang = "svg"
        case .mermaid: lang = "mermaid"
        }
        return """
        你是一个代码画布(Canvas)助手。用户会给你一段 \(kind.displayName) 代码和修改要求。
        规则:
        1) 在保留原有功能与结构的前提下,按要求修改。
        2) 返回**修改后的完整代码**(不是 diff、不是片段),放在**唯一一个** ```\(lang) 围栏代码块里。
        3) 代码块之外不要输出任何解释、前言或总结。
        """
    }

    /// 「让 AI 修改」的 user prompt:当前 artifact 全文 + 修改要求(+ 可选重点片段)。
    static func revisionPrompt(source: String, kind: ArtifactKind,
                               instruction: String, focus: String?) -> String {
        let lang: String
        switch kind {
        case .html: lang = "html"
        case .svg: lang = "svg"
        case .mermaid: lang = "mermaid"
        }
        var lines: [String] = []
        lines.append("【当前 \(kind.displayName) 代码】")
        lines.append("```\(lang)")
        lines.append(source)
        lines.append("```")
        lines.append("")
        if let f = focus?.trimmingCharacters(in: .whitespacesAndNewlines), !f.isEmpty {
            lines.append("【重点片段 — 修改主要围绕这段】")
            lines.append(f)
            lines.append("")
        }
        lines.append("【修改要求】")
        lines.append(instruction)
        return lines.joined(separator: "\n")
    }

    /// 第一个闭合的围栏块内容(不限语言)。
    private static func firstFencedBlock(in text: String) -> String? {
        guard text.contains("```") else { return nil }
        var inFence = false
        var buffer: [Substring] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if trimmed.hasPrefix("```") { inFence = true; buffer = [] }
            } else {
                if trimmed.hasPrefix("```") {
                    let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
                    return src.isEmpty ? nil : src
                }
                buffer.append(rawLine)
            }
        }
        return nil
    }

    /// 围栏 info-string(如 "html"、"mermaid"、"svg xml")→ 可预览类型;不可预览返回 nil。
    private static func kind(forInfo info: String) -> ArtifactKind? {
        let lang = info
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," })
            .first
            .map(String.init)?
            .lowercased() ?? ""
        switch lang {
        case "html", "htm": return .html
        case "svg": return .svg
        case "mermaid": return .mermaid
        default: return nil
        }
    }

    // MARK: - 交互工具(生成式 UI)块识别 —— 加性,不动上面的 ArtifactKind / extract 路径

    /// 模型偶尔会在普通回答里直接吐一个「交互工具」围栏块(```kowntool / ```generative-ui),
    /// 内容是 `GenerativeToolSpec` 的 JSON。这里把它**抽出来**(与 html/svg/mermaid 并列识别,
    /// 但走独立返回值,绝不混进 `ArtifactKind` 的三态枚举与其 switch,避免改散预览面板)。
    /// 取第一个匹配的闭合围栏内容;没有返回 nil。
    static func generativeToolSource(in text: String) -> String? {
        guard text.contains("```") else { return nil }
        var inFence = false
        var isToolFence = false
        var buffer: [Substring] = []
        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    let info = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                    inFence = true
                    isToolFence = isGenerativeToolInfo(info)
                    buffer = []
                }
            } else {
                if trimmed == "```" || trimmed == "~~~" || trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~") {
                    if isToolFence {
                        let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
                        if !src.isEmpty { return src }
                    }
                    inFence = false
                    isToolFence = false
                    buffer = []
                } else {
                    buffer.append(rawLine)
                }
            }
        }
        return nil
    }

    /// 围栏 info-string 是不是「交互工具」块。
    private static func isGenerativeToolInfo(_ info: String) -> Bool {
        let lang = info
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," })
            .first
            .map(String.init)?
            .lowercased() ?? ""
        return lang == "kowntool" || lang == "generative-ui" || lang == "generativeui" || lang == "kown-tool"
    }

    // MARK: - 交互图表与 CSV/TSV 数据产物自动识别（Wave 2 原生数据画布，加性无破坏）

    /// 从 Markdown / 沙箱输出中自动抽取的结构化数据产物（交互图表 / CSV 数据表）。
    /// 复用 `ExtendedArtifactKind`（`.chartJSON` / `.csvTable`），绝不破坏既有 `ArtifactKind` 三态枚举。
    struct DataArtifactBlock: Identifiable, Equatable, Hashable, Sendable {
        let id: Int
        let kind: ExtendedArtifactKind
        let languageHint: String
        let source: String
        let isClosed: Bool
        let chartSpec: InteractiveChartSpec?
        let csvTable: InteractiveCSVTableModel?
    }

    /// 一次扫描抽取文本中的全部交互图表（```chart / ```echarts / ```chart-json / 合规 ```json）
    /// 与数据表（```csv / ```tsv / ```csvtable）产物，兼容流式未闭合围栏。
    static func extractDataArtifacts(_ text: String) -> [DataArtifactBlock] {
        guard text.contains("```") || text.contains("~~~") else { return [] }
        var blocks: [DataArtifactBlock] = []
        var inFence = false
        var fenceChar: Character = "`"
        var fenceLen = 3
        var currentHint = ""
        var buffer: [Substring] = []
        var nextID = 0

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if let opener = parseFenceOpener(trimmed) {
                    inFence = true
                    fenceChar = opener.char
                    fenceLen = opener.length
                    currentHint = opener.info
                    buffer = []
                }
            } else {
                if isFenceCloser(trimmed, char: fenceChar, minLen: fenceLen) {
                    let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
                    if let parsed = classifyDataBlock(id: nextID, hint: currentHint, source: src, isClosed: true) {
                        blocks.append(parsed)
                        nextID += 1
                    }
                    inFence = false
                    currentHint = ""
                    buffer = []
                } else {
                    buffer.append(rawLine)
                }
            }
        }

        if inFence {
            let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
            if let parsed = classifyDataBlock(id: nextID, hint: currentHint, source: src, isClosed: false) {
                blocks.append(parsed)
            }
        }

        return blocks
    }

    /// 便捷入口：提取文本中所有可渲染的 `InteractiveChartSpec`。
    static func extractCharts(_ text: String) -> [InteractiveChartSpec] {
        extractDataArtifacts(text).compactMap(\.chartSpec)
    }

    /// 便捷入口：提取文本中所有可交互的 `InteractiveCSVTableModel`。
    static func extractCSVTables(_ text: String) -> [InteractiveCSVTableModel] {
        extractDataArtifacts(text).compactMap(\.csvTable)
    }

    /// 统一单遍行扫描：同时提取传统 Web 预览块（HTML/SVG/Mermaid）与原生数据画布块（Chart/CSV），
    /// 避免在流式刷新时对同一长文本执行两次全量按行切分。
    static func extractAllArtifacts(_ text: String) -> (renderable: [ArtifactBlock], data: [DataArtifactBlock]) {
        guard text.contains("```") || text.contains("~~~") else { return ([], []) }
        var renderable: [ArtifactBlock] = []
        var data: [DataArtifactBlock] = []
        var inFence = false
        var fenceChar: Character = "`"
        var fenceLen = 3
        var currentHint = ""
        var currentRenderKind: ArtifactKind?
        var buffer: [Substring] = []
        var nextRenderID = 0
        var nextDataID = 0

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if let opener = parseFenceOpener(trimmed) {
                    inFence = true
                    fenceChar = opener.char
                    fenceLen = opener.length
                    currentHint = opener.info
                    currentRenderKind = kind(forInfo: opener.info)
                    buffer = []
                }
            } else {
                let closesRenderable = currentRenderKind != nil && (trimmed.hasPrefix("```") || trimmed.hasPrefix("~~~"))
                if closesRenderable || isFenceCloser(trimmed, char: fenceChar, minLen: fenceLen) {
                    let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
                    if let rk = currentRenderKind {
                        if !src.isEmpty {
                            renderable.append(ArtifactBlock(id: nextRenderID, kind: rk, source: src, isClosed: true))
                            nextRenderID += 1
                        }
                    } else if let parsed = classifyDataBlock(id: nextDataID, hint: currentHint, source: src, isClosed: true) {
                        data.append(parsed)
                        nextDataID += 1
                    }
                    inFence = false
                    currentHint = ""
                    currentRenderKind = nil
                    buffer = []
                } else {
                    buffer.append(rawLine)
                }
            }
        }

        if inFence {
            let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
            if let rk = currentRenderKind {
                if !src.isEmpty {
                    renderable.append(ArtifactBlock(id: nextRenderID, kind: rk, source: src, isClosed: false))
                }
            } else if let parsed = classifyDataBlock(id: nextDataID, hint: currentHint, source: src, isClosed: false) {
                data.append(parsed)
            }
        }

        return (renderable, data)
    }

    private static func classifyDataBlock(
        id: Int,
        hint: String,
        source: String,
        isClosed: Bool
    ) -> DataArtifactBlock? {
        guard !source.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        let lang = hint
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," })
            .first
            .map { String($0).lowercased() } ?? ""

        switch lang {
        case "csv", "csvtable", "table-csv":
            guard let table = InteractiveCSVTableModel.parse(source) else { return nil }
            return DataArtifactBlock(
                id: id,
                kind: .csvTable,
                languageHint: lang,
                source: source,
                isClosed: isClosed,
                chartSpec: nil,
                csvTable: table
            )
        case "tsv", "table-tsv":
            guard let table = InteractiveCSVTableModel.parse(source, forcedDelimiter: "\t") else { return nil }
            return DataArtifactBlock(
                id: id,
                kind: .csvTable,
                languageHint: lang,
                source: source,
                isClosed: isClosed,
                chartSpec: nil,
                csvTable: table
            )
        case "chart", "echarts", "chartjson", "chart-json", "chartjs", "chart.js", "vega", "vega-lite":
            guard let spec = InteractiveChartSpec.parse(source) else { return nil }
            return DataArtifactBlock(
                id: id,
                kind: .chartJSON,
                languageHint: lang,
                source: source,
                isClosed: isClosed,
                chartSpec: spec,
                csvTable: nil
            )
        case "json":
            guard InteractiveChartSpec.looksLikeChartJSON(source),
                  let spec = InteractiveChartSpec.parse(source) else { return nil }
            return DataArtifactBlock(
                id: id,
                kind: .chartJSON,
                languageHint: lang,
                source: source,
                isClosed: isClosed,
                chartSpec: spec,
                csvTable: nil
            )
        default:
            return nil
        }
    }

    private static func parseFenceOpener(_ trimmed: String) -> (char: Character, length: Int, info: String)? {
        guard let first = trimmed.first, first == "`" || first == "~" else { return nil }
        let count = trimmed.prefix(while: { $0 == first }).count
        guard count >= 3 else { return nil }
        let info = String(trimmed.dropFirst(count)).trimmingCharacters(in: .whitespaces)
        return (first, count, info)
    }

    private static func isFenceCloser(_ trimmed: String, char: Character, minLen: Int) -> Bool {
        let count = trimmed.prefix(while: { $0 == char }).count
        guard count >= minLen else { return false }
        return trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty
    }
}

// MARK: - 多模型产物来源候选（议会/对比/辩论全模型扫描与默认回退）

/// 代表某个回答来源（流式模型、主席综合、合成结论或某一模型面板回复）的产物候选。
struct ArtifactSourceCandidate: Identifiable, Equatable, Sendable {
    let id: String
    let label: String
    let text: String
    let isLive: Bool
    let providerID: UUID?
    let turnID: UUID?
    let renderableCount: Int
    let dataCount: Int

    var artifactCount: Int { renderableCount + dataCount }
    var hasArtifacts: Bool { artifactCount > 0 }
    var hasDataArtifacts: Bool { dataCount > 0 }

    /// 紧凑切换胶囊文案（有产物时附加计数，如 `Gemini · 2`）。
    var pillLabel: String {
        artifactCount > 0 ? "\(label) · \(artifactCount)" : label
    }

    init(
        id: String,
        label: String,
        text: String,
        isLive: Bool = false,
        providerID: UUID? = nil,
        turnID: UUID? = nil,
        renderableCount: Int? = nil,
        dataCount: Int? = nil
    ) {
        self.id = id
        self.label = label
        self.text = text
        self.isLive = isLive
        self.providerID = providerID
        self.turnID = turnID
        if let renderableCount, let dataCount {
            self.renderableCount = renderableCount
            self.dataCount = dataCount
        } else {
            let extracted = ArtifactExtractor.extractAllArtifacts(text)
            self.renderableCount = extracted.renderable.count
            self.dataCount = extracted.data.count
        }
    }

    /// 纯函数默认来源选择：
    /// 1) 若用户当前显式选中的来源仍存在且包含产物（或全部来源都无产物），保持当前选择；
    /// 2) 否则自动选中第一个实际包含可渲染/数据产物的来源（解决 Model 1 无代码块、Model 2 有代码块时右侧空态）；
    /// 3) 均无产物时回退至首个来源。
    static func resolveSelectedID(
        from candidates: [ArtifactSourceCandidate],
        preferredID: String?
    ) -> String? {
        guard !candidates.isEmpty else { return nil }
        let anyHasArtifacts = candidates.contains(where: \.hasArtifacts)
        if let preferredID,
           let match = candidates.first(where: { $0.id == preferredID }),
           match.hasArtifacts || !anyHasArtifacts {
            return match.id
        }
        if let firstWithArtifacts = candidates.first(where: \.hasArtifacts) {
            return firstWithArtifacts.id
        }
        return candidates.first?.id
    }

    /// 仅针对原生数据产物（图表 / CSV）选择最优来源。
    static func resolveDataArtifactCandidate(
        from candidates: [ArtifactSourceCandidate]
    ) -> ArtifactSourceCandidate? {
        candidates.first(where: \.hasDataArtifacts) ?? candidates.first
    }
}
