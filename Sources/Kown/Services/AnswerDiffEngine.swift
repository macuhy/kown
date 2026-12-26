import Foundation

/// 多模型回答语义/词法差异分析引擎 + Structured JSON 字段冲突矩阵 + 对话树分支增量对比引擎。
/// 纯逻辑、零 UI 依赖、跨平台可用(SwiftPM / macOS / iOS 共用),便于完整单测覆盖。
enum AnswerDiffEngine {

    // MARK: - 1) 回答段落级语义/词法差异分类

    /// 单个模型输入。
    struct ModelAnswer: Identifiable, Hashable, Sendable {
        let id: String
        let name: String
        let text: String
    }

    /// 段落归类:多数共识(绿)/ 独家补充(蓝)/ 潜在冲突(橙)。
    enum SegmentKind: String, Codable, Hashable, Sendable, CaseIterable {
        case consensus
        case unique
        case conflict

        var label: String {
            switch self {
            case .consensus: return "多数共识"
            case .unique:    return "独家补充"
            case .conflict:  return "潜在冲突"
            }
        }
    }

    /// 切分并完成标注的单个回答片段(段落 / 列表项 / 完整代码块)。
    struct AnnotatedSegment: Identifiable, Hashable, Sendable {
        let id: String
        let providerID: String
        let modelName: String
        let index: Int
        let text: String
        let isCodeBlock: Bool
        let kind: SegmentKind
        let overlapScore: Double
        let matchedModels: [String]
        let detailNote: String
    }

    /// 某个模型在本轮中的所有已标注片段。
    struct ModelSegmentGroup: Identifiable, Hashable, Sendable {
        var id: String { providerID }
        let providerID: String
        let modelName: String
        let segments: [AnnotatedSegment]
    }

    /// 整轮差异分析结果。
    struct AnalysisResult: Hashable, Sendable {
        let groups: [ModelSegmentGroup]
        let consensusCount: Int
        let uniqueCount: Int
        let conflictCount: Int

        var totalSegments: Int { consensusCount + uniqueCount + conflictCount }
    }

    /// 把一篇 Markdown 回答拆分为适合差异比对与摘录的语义片段。
    /// - 围栏代码块(```...```)保持为一个完整片段,绝不拆碎;
    /// - 列表项(- / * / 1.)逐条切分,便于逐要点比对与勾选;
    /// - 短标题(# ...)自动并入紧随其后的首段文字,避免产生孤立标题碎片。
    static func splitSegments(from text: String) -> [(text: String, isCodeBlock: Bool)] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return [] }

        let lines = normalized.components(separatedBy: "\n")
        var rawBlocks: [(text: String, isCodeBlock: Bool)] = []
        var inCode = false
        var codeBuffer: [String] = []
        var textBuffer: [String] = []

        func flushTextBuffer() {
            guard !textBuffer.isEmpty else { return }
            let blocks = splitProseLines(textBuffer)
            for b in blocks {
                rawBlocks.append((b, false))
            }
            textBuffer.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                if inCode {
                    codeBuffer.append(line)
                    let block = codeBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !block.isEmpty {
                        rawBlocks.append((block, true))
                    }
                    codeBuffer.removeAll(keepingCapacity: true)
                    inCode = false
                } else {
                    flushTextBuffer()
                    inCode = true
                    codeBuffer.append(line)
                }
            } else if inCode {
                codeBuffer.append(line)
            } else {
                textBuffer.append(line)
            }
        }
        if inCode, !codeBuffer.isEmpty {
            let block = codeBuffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !block.isEmpty {
                rawBlocks.append((block, true))
            }
        }
        flushTextBuffer()

        // 合并孤立的短标题行到紧邻的下一段文本(代码块不合并)。
        var merged: [(text: String, isCodeBlock: Bool)] = []
        var i = 0
        while i < rawBlocks.count {
            let cur = rawBlocks[i]
            if !cur.isCodeBlock,
               isShortHeading(cur.text),
               i + 1 < rawBlocks.count,
               !rawBlocks[i + 1].isCodeBlock {
                merged.append((cur.text + "\n" + rawBlocks[i + 1].text, false))
                i += 2
            } else {
                merged.append(cur)
                i += 1
            }
        }
        return merged
    }

    /// 切分非代码行的段落与列表要点。
    private static func splitProseLines(_ lines: [String]) -> [String] {
        var result: [String] = []
        var current: [String] = []

        func flush() {
            let joined = current.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            if !joined.isEmpty {
                result.append(joined)
            }
            current.removeAll(keepingCapacity: true)
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                flush()
                continue
            }
            if isListItemLine(trimmed) || isHeadingLine(trimmed) {
                flush()
                current.append(trimmed)
            } else {
                // 如果当前已累积的是一条列表项且新行不是列表项,继续作为该列表项的续行。
                current.append(trimmed)
            }
        }
        flush()
        return result
    }

    private static func isHeadingLine(_ line: String) -> Bool {
        line.hasPrefix("# ") || line.hasPrefix("## ") || line.hasPrefix("### ") || line.hasPrefix("#### ")
    }

    private static func isShortHeading(_ block: String) -> Bool {
        !block.contains("\n") && isHeadingLine(block) && block.count <= 48
    }

    private static func isListItemLine(_ line: String) -> Bool {
        if line.hasPrefix("- ") || line.hasPrefix("* ") || line.hasPrefix("• ") {
            return true
        }
        // 识别 `1. ` / `2) ` / `1、` 等有序列表前缀。
        var idx = line.startIndex
        var digitCount = 0
        while idx < line.endIndex, line[idx].isASCII, line[idx].isNumber {
            digitCount += 1
            idx = line.index(after: idx)
        }
        guard digitCount > 0, digitCount <= 3, idx < line.endIndex else { return false }
        let sep = line[idx]
        return sep == "." || sep == ")" || sep == "、"
    }

    /// 对同一轮多家模型回答执行段落级差异分类。
    static func analyze(_ answers: [ModelAnswer]) -> AnalysisResult {
        let valid = answers.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !valid.isEmpty else {
            return AnalysisResult(groups: [], consensusCount: 0, uniqueCount: 0, conflictCount: 0)
        }

        struct RawSeg {
            let providerID: String
            let modelName: String
            let index: Int
            let text: String
            let isCodeBlock: Bool
            let tokens: Set<String>
            let contentTokens: Set<String>
            let numbers: Set<String>
            let polarity: Int // +1 肯定/推荐, -1 否定/避免, 0 中性或混合
        }

        var perModelRaw: [[RawSeg]] = []
        for answer in valid {
            let parts = splitSegments(from: answer.text)
            let segs = parts.enumerated().map { idx, part in
                let tok = tokenize(part.text)
                let content = stripPolarityTokens(tok)
                let nums = extractNumericSignatures(from: part.text)
                let pol = detectPolarity(part.text)
                return RawSeg(
                    providerID: answer.id,
                    modelName: answer.name,
                    index: idx,
                    text: part.text,
                    isCodeBlock: part.isCodeBlock,
                    tokens: tok,
                    contentTokens: content.isEmpty ? tok : content,
                    numbers: nums,
                    polarity: pol
                )
            }
            perModelRaw.append(segs)
        }

        // 单模型场景全部标记为独家补充。
        if valid.count == 1 {
            let annotated = perModelRaw[0].map { seg in
                AnnotatedSegment(
                    id: "\(seg.providerID)#\(seg.index)",
                    providerID: seg.providerID,
                    modelName: seg.modelName,
                    index: seg.index,
                    text: seg.text,
                    isCodeBlock: seg.isCodeBlock,
                    kind: .unique,
                    overlapScore: 0,
                    matchedModels: [],
                    detailNote: "单模型回答片段"
                )
            }
            return AnalysisResult(
                groups: [ModelSegmentGroup(providerID: valid[0].id, modelName: valid[0].name, segments: annotated)],
                consensusCount: 0,
                uniqueCount: annotated.count,
                conflictCount: 0
            )
        }

        let majorityOtherThreshold = max(1, valid.count / 2)
        var groups: [ModelSegmentGroup] = []
        var consensusTotal = 0
        var uniqueTotal = 0
        var conflictTotal = 0

        for mIdx in 0..<valid.count {
            let model = valid[mIdx]
            var annotatedSegs: [AnnotatedSegment] = []

            for seg in perModelRaw[mIdx] {
                var agreeingModels: [String] = []
                var conflictingModels: [String] = []
                var conflictReasons: [String] = []
                var bestScore: Double = 0

                for otherIdx in 0..<valid.count where otherIdx != mIdx {
                    let otherModel = valid[otherIdx]
                    var bestAgreementForModel: Double = 0
                    var modelConflictReason: String? = nil

                    for otherSeg in perModelRaw[otherIdx] {
                        let sim = similarity(seg.tokens, otherSeg.tokens)
                        let topicSim = similarity(seg.contentTokens, otherSeg.contentTokens)
                        bestScore = max(bestScore, max(sim, topicSim))

                        // 检查潜在冲突:同一主题但立场相反,或同主题但关键数值/比例矛盾。
                        if !seg.isCodeBlock && !otherSeg.isCodeBlock {
                            if topicSim >= 0.24,
                               seg.polarity != 0,
                               otherSeg.polarity != 0,
                               seg.polarity != otherSeg.polarity {
                                modelConflictReason = "立场取向相反"
                                break
                            }
                            if topicSim >= 0.28,
                               !seg.numbers.isEmpty,
                               !otherSeg.numbers.isEmpty,
                               seg.numbers.isDisjoint(with: otherSeg.numbers) {
                                modelConflictReason = "关键数值或指标不一致"
                                break
                            }
                        }

                        let threshold = (seg.isCodeBlock || otherSeg.isCodeBlock) ? 0.45 : 0.34
                        if sim >= threshold || topicSim >= (threshold + 0.04) {
                            bestAgreementForModel = max(bestAgreementForModel, sim)
                        }
                    }

                    if let reason = modelConflictReason {
                        conflictingModels.append(otherModel.name)
                        if !conflictReasons.contains(reason) {
                            conflictReasons.append(reason)
                        }
                    } else if bestAgreementForModel > 0 {
                        agreeingModels.append(otherModel.name)
                    }
                }

                let kind: SegmentKind
                let matched: [String]
                let note: String
                if !conflictingModels.isEmpty {
                    kind = .conflict
                    matched = conflictingModels
                    let reasonText = conflictReasons.joined(separator: "、")
                    note = "与 \(conflictingModels.joined(separator: "、")) 存在\(reasonText)"
                    conflictTotal += 1
                } else if agreeingModels.count >= majorityOtherThreshold {
                    kind = .consensus
                    matched = agreeingModels
                    note = "与 \(agreeingModels.joined(separator: "、")) 达成共识"
                    consensusTotal += 1
                } else {
                    kind = .unique
                    matched = agreeingModels
                    note = agreeingModels.isEmpty
                        ? "仅 \(model.name) 提及的独家观点或细节"
                        : "仅与 \(agreeingModels.joined(separator: "、")) 部分重合"
                    uniqueTotal += 1
                }

                annotatedSegs.append(AnnotatedSegment(
                    id: "\(seg.providerID)#\(seg.index)",
                    providerID: seg.providerID,
                    modelName: seg.modelName,
                    index: seg.index,
                    text: seg.text,
                    isCodeBlock: seg.isCodeBlock,
                    kind: kind,
                    overlapScore: bestScore,
                    matchedModels: matched,
                    detailNote: note
                ))
            }

            groups.append(ModelSegmentGroup(
                providerID: model.id,
                modelName: model.name,
                segments: annotatedSegs
            ))
        }

        return AnalysisResult(
            groups: groups,
            consensusCount: consensusTotal,
            uniqueCount: uniqueTotal,
            conflictCount: conflictTotal
        )
    }

    // MARK: - 词法/语义辅助

    private static let cjkStopChars: Set<Character> = Set("的了在是和与也就都而及着或把被对从向为之于以这那个一不有")
    private static let englishStopWords: Set<String> = [
        "the", "and", "for", "that", "with", "this", "from", "are", "was", "were",
        "have", "has", "had", "into", "your", "you", "can", "will", "its", "but",
        "not", "use", "using", "used", "about", "more", "than", "when", "then"
    ]

    private static let positiveCues: [String] = [
        "推荐", "建议", "优先", "适合", "支持", "应该", "必须", "需要", "可以采用",
        "值得", "更好", "更快", "更高", "启用", "开启", "可行", "强烈推荐",
        "recommend", "prefer", "should", "suitable", "better", "faster", "enable", "support"
    ]

    private static let negativeCues: [String] = [
        "不推荐", "不建议", "避免", "不适合", "反对", "不应该", "不应", "无需", "不必",
        "不要", "禁用", "放弃", "不采用", "慎用", "不可行", "不值得", "较慢", "更慢", "风险过高",
        "not recommend", "avoid", "should not", "shouldn't", "don't", "do not", "never",
        "unsuitable", "worse", "slower", "disable", "deprecated"
    ]

    private static let polarityTokenSet: Set<String> = {
        var set = Set<String>()
        for cue in positiveCues + negativeCues {
            for t in tokenize(cue) { set.insert(t) }
        }
        return set
    }()

    /// 中英混合分词:英文/数字按词切分,中文提取有效单字 + 2-gram(兼顾语义主题与短语匹配)。
    static func tokenize(_ text: String) -> Set<String> {
        let lower = text.lowercased()
        var tokens = Set<String>()
        var asciiBuf = ""
        var cjkSeq: [Character] = []

        func flushASCII() {
            if asciiBuf.count >= 2, !englishStopWords.contains(asciiBuf) {
                tokens.insert(asciiBuf)
            } else if asciiBuf.count == 1, asciiBuf.first?.isNumber == true {
                tokens.insert(asciiBuf)
            }
            asciiBuf.removeAll(keepingCapacity: true)
        }

        func flushCJK() {
            guard !cjkSeq.isEmpty else { return }
            for ch in cjkSeq where !cjkStopChars.contains(ch) {
                tokens.insert(String(ch))
            }
            if cjkSeq.count >= 2 {
                for i in 0..<(cjkSeq.count - 1) {
                    let bigram = String([cjkSeq[i], cjkSeq[i + 1]])
                    tokens.insert(bigram)
                }
            }
            cjkSeq.removeAll(keepingCapacity: true)
        }

        for ch in lower {
            if ch.isASCII && (ch.isLetter || ch.isNumber || ch == "_" || ch == "-") {
                flushCJK()
                asciiBuf.append(ch)
            } else if isCJK(ch) {
                flushASCII()
                cjkSeq.append(ch)
            } else {
                flushASCII()
                flushCJK()
            }
        }
        flushASCII()
        flushCJK()
        return tokens
    }

    private static func isCJK(_ ch: Character) -> Bool {
        for scalar in ch.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v) || (0x3400...0x4DBF).contains(v) {
                return true
            }
        }
        return false
    }

    private static func stripPolarityTokens(_ tokens: Set<String>) -> Set<String> {
        tokens.subtracting(polarityTokenSet)
    }

    /// 检测片段中的肯定/否定立场极性。返回 +1 / -1 / 0。
    private static func detectPolarity(_ text: String) -> Int {
        let lower = text.lowercased()
        var negHits = 0
        var scrubbed = lower
        for cue in negativeCues {
            if scrubbed.contains(cue) {
                negHits += 1
                // 先扣掉否定短语(如「不推荐」),避免同时命中正向词「推荐」。
                scrubbed = scrubbed.replacingOccurrences(of: cue, with: " ")
            }
        }
        var posHits = 0
        for cue in positiveCues {
            if scrubbed.contains(cue) {
                posHits += 1
            }
        }
        if negHits > 0 && posHits == 0 { return -1 }
        if posHits > 0 && negHits == 0 { return 1 }
        if negHits > posHits { return -1 }
        if posHits > negHits { return 1 }
        return 0
    }

    /// 提取片段中的显著数值签名(排除列表序号如行首 `1.` / `2)`),用于发现数值型潜在冲突。
    private static func extractNumericSignatures(from text: String) -> Set<String> {
        // 先剥掉行首的列表编号(如 "1. " / "2) "),避免把序号误判为数据冲突。
        let stripped = text
            .components(separatedBy: "\n")
            .map { line -> String in
                let t = line.trimmingCharacters(in: .whitespaces)
                var idx = t.startIndex
                var digits = 0
                while idx < t.endIndex, t[idx].isASCII, t[idx].isNumber {
                    digits += 1
                    idx = t.index(after: idx)
                }
                if digits > 0, digits <= 2, idx < t.endIndex,
                   (t[idx] == "." || t[idx] == ")" || t[idx] == "、") {
                    return String(t[t.index(after: idx)...])
                }
                return t
            }
            .joined(separator: "\n")

        var results = Set<String>()
        let chars = Array(stripped.lowercased())
        var i = 0
        while i < chars.count {
            if chars[i].isASCII && chars[i].isNumber {
                var j = i
                var hasDot = false
                while j < chars.count {
                    let c = chars[j]
                    if c.isASCII && c.isNumber {
                        j += 1
                    } else if c == "." && !hasDot && j + 1 < chars.count && chars[j + 1].isASCII && chars[j + 1].isNumber {
                        hasDot = true
                        j += 1
                    } else {
                        break
                    }
                }
                var unitEnd = j
                while unitEnd < chars.count {
                    let c = chars[unitEnd]
                    if c == "%" || (c.isASCII && c.isLetter) || c == "倍" || c == "秒" || c == "天" || c == "年" || c == "万" || c == "亿" || c == "元" {
                        unitEnd += 1
                    } else {
                        break
                    }
                }
                let token = String(chars[i..<unitEnd])
                // 过滤掉无意义的单个小整数(如 1/2),保留带单位/小数/百分号或 >= 2 位数字。
                if token.count >= 2 || hasDot || token.hasSuffix("%") {
                    results.insert(token)
                }
                i = unitEnd
            } else {
                i += 1
            }
        }
        return results
    }

    /// 融合 Dice 系数与 Containment 重合度(处理一长一短的同义段落)。
    static func similarity(_ a: Set<String>, _ b: Set<String>) -> Double {
        guard !a.isEmpty, !b.isEmpty else { return 0 }
        let inter = Double(a.intersection(b).count)
        if inter == 0 { return 0 }
        let dice = (2.0 * inter) / Double(a.count + b.count)
        let containment = inter / Double(min(a.count, b.count))
        return 0.60 * dice + 0.40 * containment
    }
}

// MARK: - 2) Structured JSON 字段对照矩阵与共识 JSON 合成

enum StructuredFieldMatrix {

    struct ModelJSONInput: Hashable, Sendable {
        let providerID: String
        let modelName: String
        let rawText: String
    }

    struct ModelColumn: Identifiable, Hashable, Sendable {
        var id: String { providerID }
        let providerID: String
        let modelName: String
        let isValidJSON: Bool
    }

    struct FieldCell: Hashable, Sendable {
        let providerID: String
        /// 面向表格展示的紧凑值文案。
        let displayValue: String
        /// 规范化字符串(用于判断多模型取值是否一致)。
        let canonicalValue: String
        /// 原始 JSON 片段(可还原为原生 Number/Bool/Array/String/Null 合成共识 JSON)。
        let rawJSONFragment: String
        let isMissing: Bool
    }

    struct FieldRow: Identifiable, Hashable, Sendable {
        var id: String { path }
        let path: String
        /// providerID → 单元格内容。
        let cells: [String: FieldCell]
        /// true 表示存在不一致取值或部分模型缺失该字段。
        let hasConflict: Bool
        /// 若全部有效模型达成一致,给首个代表 providerID;否则 nil。
        let consensusProviderID: String?
        /// 按出现频次选出的推荐默认 providerID(用于「合成共识 JSON」初始勾选)。
        let recommendedProviderID: String?
    }

    struct MatrixResult: Hashable, Sendable {
        let columns: [ModelColumn]
        let rows: [FieldRow]
        let conflictCount: Int
        let consistentCount: Int
    }

    /// 解析多家模型的结构化输出,展开顶层与嵌套键,生成并排对照表并自动标出冲突字段。
    static func build(inputs: [ModelJSONInput], schema: String? = nil) -> MatrixResult {
        var columns: [ModelColumn] = []
        var flattenedByModel: [String: [String: (display: String, canonical: String, fragment: String)]] = [:]
        var allPathsOrdered: [String] = []
        var seenPaths = Set<String>()

        // 先按 schema 顶层键顺序建立优先路径序列(若提供了合法 schema)。
        if let schema,
           let slice = StructuredOutput.extractJSON(from: schema),
           let data = slice.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
            var schemaFlat: [String: (display: String, canonical: String, fragment: String)] = [:]
            flattenObject(obj, prefix: "", into: &schemaFlat)
            for path in schemaFlat.keys.sorted() {
                if seenPaths.insert(path).inserted {
                    allPathsOrdered.append(path)
                }
            }
        }

        for input in inputs {
            if let slice = StructuredOutput.extractJSON(from: input.rawText),
               let data = slice.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) as? [String: Any] {
                columns.append(ModelColumn(providerID: input.providerID, modelName: input.modelName, isValidJSON: true))
                var flat: [String: (display: String, canonical: String, fragment: String)] = [:]
                flattenObject(obj, prefix: "", into: &flat)
                flattenedByModel[input.providerID] = flat
                for path in flat.keys.sorted() {
                    if seenPaths.insert(path).inserted {
                        allPathsOrdered.append(path)
                    }
                }
            } else {
                columns.append(ModelColumn(providerID: input.providerID, modelName: input.modelName, isValidJSON: false))
                flattenedByModel[input.providerID] = [:]
            }
        }

        let validColumns = columns.filter(\.isValidJSON)
        var rows: [FieldRow] = []
        var conflictCount = 0
        var consistentCount = 0

        for path in allPathsOrdered {
            var cells: [String: FieldCell] = [:]
            var canonicalFrequency: [String: (count: Int, firstProviderID: String)] = [:]
            var missingInValidModel = false

            for col in columns {
                if let entry = flattenedByModel[col.providerID]?[path] {
                    cells[col.providerID] = FieldCell(
                        providerID: col.providerID,
                        displayValue: entry.display,
                        canonicalValue: entry.canonical,
                        rawJSONFragment: entry.fragment,
                        isMissing: false
                    )
                    if col.isValidJSON {
                        if let existing = canonicalFrequency[entry.canonical] {
                            canonicalFrequency[entry.canonical] = (existing.count + 1, existing.firstProviderID)
                        } else {
                            canonicalFrequency[entry.canonical] = (1, col.providerID)
                        }
                    }
                } else {
                    cells[col.providerID] = FieldCell(
                        providerID: col.providerID,
                        displayValue: "—",
                        canonicalValue: "",
                        rawJSONFragment: "null",
                        isMissing: true
                    )
                    if col.isValidJSON {
                        missingInValidModel = true
                    }
                }
            }

            let distinctValues = canonicalFrequency.count
            let hasConflict: Bool
            if validColumns.count <= 1 {
                hasConflict = false
            } else {
                hasConflict = distinctValues > 1 || (distinctValues >= 1 && missingInValidModel)
            }

            let bestEntry = canonicalFrequency.values.max { a, b in a.count < b.count }
            let consensusPID = (!hasConflict && distinctValues == 1) ? bestEntry?.firstProviderID : nil
            let recommendedPID = bestEntry?.firstProviderID

            if hasConflict { conflictCount += 1 } else { consistentCount += 1 }

            rows.append(FieldRow(
                path: path,
                cells: cells,
                hasConflict: hasConflict,
                consensusProviderID: consensusPID,
                recommendedProviderID: recommendedPID
            ))
        }

        return MatrixResult(
            columns: columns,
            rows: rows,
            conflictCount: conflictCount,
            consistentCount: consistentCount
        )
    }

    /// 按逐字段勾选结果(`path -> providerID`)合成一份合法且美化的共识 JSON 字符串。
    static func synthesizeConsensusJSON(
        rows: [FieldRow],
        selections: [String: String]
    ) -> String {
        var root: [String: Any] = [:]
        for row in rows {
            let chosenProviderID = selections[row.path] ?? row.recommendedProviderID
            guard let pid = chosenProviderID,
                  let cell = row.cells[pid],
                  !cell.isMissing else { continue }
            let value = decodeJSONFragment(cell.rawJSONFragment) ?? cell.displayValue
            let parts = row.path.components(separatedBy: ".")
            setNestedValue(value, forPath: parts, in: &root)
        }
        guard JSONSerialization.isValidJSONObject(root),
              let data = try? JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return "{}"
        }
        return str
    }

    // MARK: - 嵌套展开与重组辅助

    private static func flattenObject(
        _ dict: [String: Any],
        prefix: String,
        into out: inout [String: (display: String, canonical: String, fragment: String)]
    ) {
        for key in dict.keys.sorted() {
            let fullKey = prefix.isEmpty ? key : "\(prefix).\(key)"
            let value = dict[key]!
            if let nested = value as? [String: Any], !nested.isEmpty {
                flattenObject(nested, prefix: fullKey, into: &out)
            } else {
                let fragment = encodeJSONFragment(value)
                let display = formatDisplayValue(value)
                let canonical = canonicalizeValue(value, fallback: fragment)
                out[fullKey] = (display: display, canonical: canonical, fragment: fragment)
            }
        }
    }

    private static func encodeJSONFragment(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let str = value as? String {
            if let data = try? JSONSerialization.data(withJSONObject: [str], options: []),
               let arr = String(data: data, encoding: .utf8),
               arr.count >= 2 {
                return String(arr.dropFirst().dropLast())
            }
            return "\"\(str)\""
        }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return num.stringValue
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
           let s = String(data: data, encoding: .utf8) {
            return s
        }
        return "\"\(String(describing: value))\""
    }

    private static func decodeJSONFragment(_ fragment: String) -> Any? {
        guard let data = fragment.data(using: .utf8) else { return nil }
        return try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
    }

    private static func formatDisplayValue(_ value: Any) -> String {
        if value is NSNull { return "null" }
        if let str = value as? String { return str }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return num.stringValue
        }
        if let arr = value as? [Any] {
            if arr.isEmpty { return "[]" }
            let primitiveStrings = arr.compactMap { item -> String? in
                if let s = item as? String { return s }
                if let n = item as? NSNumber { return n.stringValue }
                return nil
            }
            if primitiveStrings.count == arr.count {
                return primitiveStrings.joined(separator: "、")
            }
            return encodeJSONFragment(arr)
        }
        return encodeJSONFragment(value)
    }

    private static func canonicalizeValue(_ value: Any, fallback: String) -> String {
        if let str = value as? String {
            return str.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }
        if let num = value as? NSNumber {
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "bool:true" : "bool:false"
            }
            return "num:\(num.doubleValue)"
        }
        return fallback.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    private static func setNestedValue(_ value: Any, forPath parts: [String], in dict: inout [String: Any]) {
        guard let first = parts.first else { return }
        if parts.count == 1 {
            dict[first] = value
            return
        }
        var child = (dict[first] as? [String: Any]) ?? [:]
        setNestedValue(value, forPath: Array(parts.dropFirst()), in: &child)
        dict[first] = child
    }
}

// MARK: - 3) 对话树双分支增量提取与合并综合引擎

enum BranchComparisonEngine {

    struct BranchDiffResult: Sendable {
        let branchA: Conversation
        let branchB: Conversation
        /// 共同祖先会话 ID(若二者在同一棵血缘树上)。
        let commonAncestorID: UUID?
        /// 共同前缀轮次数(从第 0 轮起内容完全共享的轮数)。
        let sharedTurnCount: Int
        /// 分叉点处最后一轮共同提问摘要。
        let divergencePrompt: String?
        /// 分支 A 自分叉点以来的增量问答轮次。
        let deltaTurnsA: [Turn]
        /// 分支 B 自分叉点以来的增量问答轮次。
        let deltaTurnsB: [Turn]
        /// 分支 A 终轮主结论。
        let finalConclusionA: String
        /// 分支 B 终轮主结论。
        let finalConclusionB: String
    }

    /// 提取任意两条分支会话的共同起点、自叉点以来的增量问答与各自终轮结论。
    static func compare(
        branchA: Conversation,
        branchB: Conversation,
        allConversations: [Conversation]
    ) -> BranchDiffResult {
        let ancestorID = findCommonAncestorID(branchA: branchA, branchB: branchB, allConversations: allConversations)

        // 1) 优先按相同 Turn.id 计算共享前缀(`forkConversation` 会原样复制前缀 turns 及其 id)。
        var sharedCount = 0
        let minCount = min(branchA.turns.count, branchB.turns.count)
        while sharedCount < minCount {
            let ta = branchA.turns[sharedCount]
            let tb = branchB.turns[sharedCount]
            if ta.id == tb.id || ta.prompt == tb.prompt {
                sharedCount += 1
            } else {
                break
            }
        }

        // 2) 若其中一个分支直接声明了 forkedFromTurnID,确保共享前缀不越过该分叉点。
        if branchA.parentConversationID == branchB.id, let forkID = branchA.forkedFromTurnID,
           let idx = branchB.turns.firstIndex(where: { $0.id == forkID }) {
            sharedCount = max(sharedCount, min(minCount, idx + 1))
        } else if branchB.parentConversationID == branchA.id, let forkID = branchB.forkedFromTurnID,
                  let idx = branchA.turns.firstIndex(where: { $0.id == forkID }) {
            sharedCount = max(sharedCount, min(minCount, idx + 1))
        }

        let divergencePrompt: String? = sharedCount > 0 ? branchA.turns[sharedCount - 1].prompt : nil
        let deltaA = Array(branchA.turns.dropFirst(sharedCount))
        let deltaB = Array(branchB.turns.dropFirst(sharedCount))
        let finalA = branchA.turns.last.map(primaryConclusion(of:)) ?? ""
        let finalB = branchB.turns.last.map(primaryConclusion(of:)) ?? ""

        return BranchDiffResult(
            branchA: branchA,
            branchB: branchB,
            commonAncestorID: ancestorID,
            sharedTurnCount: sharedCount,
            divergencePrompt: divergencePrompt,
            deltaTurnsA: deltaA,
            deltaTurnsB: deltaB,
            finalConclusionA: finalA,
            finalConclusionB: finalB
        )
    }

    /// 沿 `parentConversationID` 向上寻找两条分支的最近公共祖先(防成环)。
    static func findCommonAncestorID(
        branchA: Conversation,
        branchB: Conversation,
        allConversations: [Conversation]
    ) -> UUID? {
        let byID = Dictionary(uniqueKeysWithValues: allConversations.map { ($0.id, $0) })
        var ancestorsA = Set<UUID>()
        var curA: UUID? = branchA.id
        var guardSteps = 0
        while let id = curA, guardSteps < 200 {
            guard ancestorsA.insert(id).inserted else { break }
            curA = byID[id]?.parentConversationID
            guardSteps += 1
        }
        var curB: UUID? = branchB.id
        var visitedB = Set<UUID>()
        guardSteps = 0
        while let id = curB, guardSteps < 200 {
            if ancestorsA.contains(id) { return id }
            guard visitedB.insert(id).inserted else { break }
            curB = byID[id]?.parentConversationID
            guardSteps += 1
        }
        return nil
    }

    /// 取单轮主结论:优先主席综合 > 汇总 > 首个非空模型回答。
    static func primaryConclusion(of turn: Turn) -> String {
        if let chair = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !chair.isEmpty {
            return chair
        }
        if let summary = turn.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return summary
        }
        for key in turn.panelOrder {
            let text = (turn.responses[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !text.isEmpty { return text }
        }
        return turn.responses.values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
    }

    /// 构造「合并分支结论」的综合提示词(用于 AI 智能综合收敛)。
    static func buildMergePrompt(diff: BranchDiffResult) -> String {
        var lines: [String] = []
        lines.append("用户围绕同一主题分叉探索了两条对话支线,现在希望将两路探索的增量发现与最终结论收敛合并成一份综合定稿。")
        lines.append("")
        if let div = diff.divergencePrompt, !div.isEmpty {
            lines.append("【分叉前共同背景】")
            lines.append("共同前缀 \(diff.sharedTurnCount) 轮,分叉点问题:\(snippet(div, max: 500))")
            lines.append("")
        }
        lines.append("【分支 A · \(diff.branchA.title)】(增量 \(diff.deltaTurnsA.count) 轮)")
        for (i, turn) in diff.deltaTurnsA.enumerated() {
            lines.append("A\(i + 1) 问: \(snippet(turn.prompt, max: 300))")
            lines.append("A\(i + 1) 答: \(snippet(primaryConclusion(of: turn), max: 1200))")
        }
        if diff.deltaTurnsA.isEmpty {
            lines.append("终轮结论: \(snippet(diff.finalConclusionA, max: 1500))")
        }
        lines.append("")
        lines.append("【分支 B · \(diff.branchB.title)】(增量 \(diff.deltaTurnsB.count) 轮)")
        for (i, turn) in diff.deltaTurnsB.enumerated() {
            lines.append("B\(i + 1) 问: \(snippet(turn.prompt, max: 300))")
            lines.append("B\(i + 1) 答: \(snippet(primaryConclusion(of: turn), max: 1200))")
        }
        if diff.deltaTurnsB.isEmpty {
            lines.append("终轮结论: \(snippet(diff.finalConclusionB, max: 1500))")
        }
        lines.append("")
        lines.append("请输出一份结构清晰的中文综合收敛结论(Markdown),包含:")
        lines.append("1. 两路探索的共同共识;")
        lines.append("2. 分支 A 与分支 B 各自带来的独特增量价值与分歧权衡;")
        lines.append("3. 推荐采纳的最终整合方案与下一步行动。")
        return lines.joined(separator: "\n")
    }

    /// 无可用 API 模型或用户选择本地直接汇总时的结构化 Markdown 合并稿。
    static func buildStructuredFallbackSummary(diff: BranchDiffResult) -> String {
        var lines: [String] = []
        lines.append("## 多分支探索合并结论")
        if diff.sharedTurnCount > 0 {
            let anchor = diff.divergencePrompt.map { snippet($0, max: 80) } ?? "第 \(diff.sharedTurnCount) 轮"
            lines.append("> 共同起点:前 \(diff.sharedTurnCount) 轮(分叉点:\(anchor))")
            lines.append("")
        }
        lines.append("### 分支 A · \(diff.branchA.title)")
        lines.append("- 自叉点增量轮次:\(diff.deltaTurnsA.count) 轮")
        if !diff.finalConclusionA.isEmpty {
            lines.append("")
            lines.append(diff.finalConclusionA)
        }
        lines.append("")
        lines.append("### 分支 B · \(diff.branchB.title)")
        lines.append("- 自叉点增量轮次:\(diff.deltaTurnsB.count) 轮")
        if !diff.finalConclusionB.isEmpty {
            lines.append("")
            lines.append(diff.finalConclusionB)
        }
        return lines.joined(separator: "\n")
    }

    private static func snippet(_ text: String, max: Int) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count <= max { return t }
        return String(t.prefix(max)) + "…"
    }
}
