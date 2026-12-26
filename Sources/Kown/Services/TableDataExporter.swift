import Foundation

/// 从 Markdown 表格或 Structured JSON 结果提取表格数据，并导出为
/// **UTF-8 BOM CSV**（Excel 直开中文零乱码）与 **TSV**（直贴 Excel / Numbers / 飞书表格）。
enum TableDataExporter {

    /// UTF-8 BOM（`\u{FEFF}` / 字节 `EF BB BF`），确保 Windows/macOS Excel 直接打开 CSV 时中文不乱码。
    static let utf8BOM = "\u{FEFF}"

    enum SourceKind: String, Codable, Equatable, Sendable {
        case markdown
        case structuredJSON
    }

    struct ExtractedTable: Identifiable, Equatable, Sendable {
        let id: UUID
        var title: String
        var headers: [String]
        var rows: [[String]]
        var sourceKind: SourceKind

        init(
            id: UUID = UUID(),
            title: String,
            headers: [String],
            rows: [[String]],
            sourceKind: SourceKind
        ) {
            self.id = id
            self.title = title
            self.headers = headers
            self.rows = rows
            self.sourceKind = sourceKind
        }
    }

    // MARK: - 自动解析（Markdown 表格 + Structured JSON）

    /// 从任意文本中自动抽取 Markdown 表格与 JSON 结构化表格。
    static func extractTables(from text: String, titlePrefix: String = "表格") -> [ExtractedTable] {
        var tables = extractMarkdownTables(from: text, titlePrefix: titlePrefix)
        let jsonTables = extractJSONTables(from: text, titlePrefix: titlePrefix)
        tables.append(contentsOf: jsonTables)
        return tables
    }

    /// 从整段会话（各模型回答、Chair 综合、Summary、辩论轮次）提取全部表格，默认经过 SafeShare 脱敏。
    static func extractTables(
        from conversation: Conversation,
        sanitization: ExportSanitizationOptions = ExportSanitizer.defaultOptions
    ) -> (tables: [ExtractedTable], report: ExportSanitizationReport) {
        let (safeConv, report) = ExportSanitizer.sanitizeConversation(conversation, options: sanitization)
        var collected: [ExtractedTable] = []

        for (idx, turn) in safeConv.turns.enumerated() {
            let turnLabel = "第\(idx + 1)轮"
            let order = turn.panelOrder.isEmpty ? Array(turn.responses.keys).sorted() : turn.panelOrder
            for pid in order {
                guard let body = turn.responses[pid], !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
                    continue
                }
                let modelName = turn.providerSnapshot[pid]?.displayName ?? String(pid.prefix(8))
                collected.append(contentsOf: extractTables(from: body, titlePrefix: "\(turnLabel) · \(modelName)"))
            }
            if let chair = turn.chairSummary, !chair.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                collected.append(contentsOf: extractTables(from: chair, titlePrefix: "\(turnLabel) · Chair"))
            }
            if let summary = turn.summaryText, !summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                collected.append(contentsOf: extractTables(from: summary, titlePrefix: "\(turnLabel) · Summary"))
            }
            if let rounds = turn.debateRounds {
                for round in rounds.sorted(by: { $0.index < $1.index }) {
                    let rOrder = round.panelOrder.isEmpty ? Array(round.responses.keys).sorted() : round.panelOrder
                    for pid in rOrder {
                        guard let body = round.responses[pid], !body.isEmpty else { continue }
                        let modelName = turn.providerSnapshot[pid]?.displayName ?? String(pid.prefix(8))
                        collected.append(contentsOf: extractTables(from: body, titlePrefix: "\(turnLabel) R\(round.index + 1) · \(modelName)"))
                    }
                }
            }
            // 若 Council 有投票评分，也附带成一张可直接分析的评分表。
            if let votes = turn.councilVotes, !votes.scores.isEmpty {
                let ranked = votes.scores.sorted { $0.value.total > $1.value.total }
                let rows = ranked.enumerated().map { i, item -> [String] in
                    let modelName = turn.providerSnapshot[item.key]?.displayName ?? String(item.key.prefix(8))
                    let s = item.value
                    return ["\(i + 1)", modelName, "\(s.accuracy)", "\(s.completeness)", "\(s.actionability)", "\(s.clarity)", "\(s.total)"]
                }
                collected.append(ExtractedTable(
                    title: "\(turnLabel) · 议会投票评分",
                    headers: ["排名", "模型", "准确性", "完整性", "可执行性", "清晰度", "总分"],
                    rows: rows,
                    sourceKind: .structuredJSON
                ))
            }
        }

        return (collected, report)
    }

    // MARK: - Markdown 表格解析

    /// 解析文本中的所有 GFM Markdown 管道表格（跳过代码块内的伪表格）。
    static func extractMarkdownTables(from text: String, titlePrefix: String = "Markdown 表格") -> [ExtractedTable] {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .components(separatedBy: "\n")

        var tables: [ExtractedTable] = []
        var inCodeFence = false
        var i = 0

        while i < lines.count {
            let trimmed = lines[i].trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeFence.toggle()
                i += 1
                continue
            }
            if inCodeFence {
                i += 1
                continue
            }

            // GFM 表格至少需要：表头行 + 分隔行(|---|---|)
            if i + 1 < lines.count,
               looksLikeTableRow(trimmed),
               isSeparatorRow(lines[i + 1].trimmingCharacters(in: .whitespaces)) {
                let headers = parseMarkdownRow(trimmed)
                var rows: [[String]] = []
                var j = i + 2
                while j < lines.count {
                    let rowTrimmed = lines[j].trimmingCharacters(in: .whitespaces)
                    if rowTrimmed.isEmpty || rowTrimmed.hasPrefix("```") || !looksLikeTableRow(rowTrimmed) {
                        break
                    }
                    if isSeparatorRow(rowTrimmed) {
                        j += 1
                        continue
                    }
                    rows.append(normalizeRow(parseMarkdownRow(rowTrimmed), columnCount: headers.count))
                    j += 1
                }
                if !headers.isEmpty {
                    let indexSuffix = tables.isEmpty ? "" : " #\(tables.count + 1)"
                    tables.append(ExtractedTable(
                        title: "\(titlePrefix)\(indexSuffix)",
                        headers: headers,
                        rows: rows,
                        sourceKind: .markdown
                    ))
                }
                i = j
                continue
            }
            i += 1
        }
        return tables
    }

    private static func looksLikeTableRow(_ line: String) -> Bool {
        guard line.contains("|") else { return false }
        let cells = parseMarkdownRow(line)
        return cells.count >= 2 || (line.hasPrefix("|") && line.hasSuffix("|") && !cells.isEmpty)
    }

    private static func isSeparatorRow(_ line: String) -> Bool {
        guard line.contains("|") && line.contains("-") else { return false }
        let cells = parseMarkdownRow(line)
        guard !cells.isEmpty else { return false }
        return cells.allSatisfy { cell in
            let compact = cell.replacingOccurrences(of: " ", with: "")
            return !compact.isEmpty && compact.contains("-") && compact.allSatisfy { $0 == "-" || $0 == ":" }
        }
    }

    /// 解析单行 Markdown 表格单元格，支持 `\|` 转义管道符。
    private static func parseMarkdownRow(_ rawLine: String) -> [String] {
        var line = rawLine.trimmingCharacters(in: .whitespaces)
        if line.hasPrefix("|") { line.removeFirst() }
        if line.hasSuffix("|") && !line.hasSuffix("\\|") { line.removeLast() }

        var cells: [String] = []
        var current = ""
        let chars = Array(line)
        var idx = 0
        while idx < chars.count {
            if chars[idx] == "\\", idx + 1 < chars.count, chars[idx + 1] == "|" {
                current.append("|")
                idx += 2
            } else if chars[idx] == "|" {
                cells.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
                idx += 1
            } else {
                current.append(chars[idx])
                idx += 1
            }
        }
        cells.append(current.trimmingCharacters(in: .whitespaces))
        return cells
    }

    // MARK: - Structured JSON 表格解析

    /// 解析纯 JSON 或 ```json 代码块中的结构化数据为表格：
    /// - 对象数组 `[{"a": 1, "b": "x"}, ...]`
    /// - 包含对象数组字段的根对象 `{"items": [...], ...}`
    /// - 二维数组 `[["列1", "列2"], ["值1", "值2"]]`
    /// - 扁平键值对对象 `{"score": 9, "verdict": "通过"}`
    static func extractJSONTables(from text: String, titlePrefix: String = "结构化表格") -> [ExtractedTable] {
        let candidates = extractJSONCandidates(from: text)
        var tables: [ExtractedTable] = []

        for candidate in candidates {
            guard let data = candidate.data(using: .utf8),
                  let parsed = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed]) else {
                continue
            }
            let extracted = tablesFromJSONObject(parsed, titlePrefix: titlePrefix, baseCount: tables.count)
            tables.append(contentsOf: extracted)
        }
        return tables
    }

    private static func extractJSONCandidates(from text: String) -> [String] {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        // 1) 若整段本身就是 JSON
        if (trimmed.hasPrefix("{") && trimmed.hasSuffix("}")) || (trimmed.hasPrefix("[") && trimmed.hasSuffix("]")) {
            return [trimmed]
        }

        // 2) 提取 ```json ... ``` 或 ``` ... ``` 代码块中的 JSON
        var results: [String] = []
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        var inFence = false
        var fenceLang = ""
        var buffer: [String] = []

        for line in lines {
            let t = line.trimmingCharacters(in: .whitespaces)
            if t.hasPrefix("```") {
                if inFence {
                    let body = buffer.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    if !body.isEmpty && (fenceLang.isEmpty || fenceLang.lowercased() == "json") {
                        if (body.hasPrefix("{") && body.hasSuffix("}")) || (body.hasPrefix("[") && body.hasSuffix("]")) {
                            results.append(body)
                        }
                    }
                    buffer.removeAll()
                    fenceLang = ""
                    inFence = false
                } else {
                    inFence = true
                    fenceLang = String(t.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                }
            } else if inFence {
                buffer.append(line)
            }
        }
        return results
    }

    private static func tablesFromJSONObject(
        _ object: Any,
        titlePrefix: String,
        baseCount: Int
    ) -> [ExtractedTable] {
        // Case 1: 对象数组 [ { ... }, { ... } ]
        if let dictArray = object as? [[String: Any]], !dictArray.isEmpty {
            return [buildTable(from: dictArray, title: baseCount == 0 ? titlePrefix : "\(titlePrefix) #\(baseCount + 1)")]
        }

        // Case 2: 二维数组 [ ["h1", "h2"], ["v1", "v2"] ]
        if let matrix = object as? [[Any]], matrix.count >= 2 {
            let headers = matrix[0].map { stringifyJSONValue($0) }
            let rows = matrix.dropFirst().map { row in
                normalizeRow(row.map { stringifyJSONValue($0) }, columnCount: headers.count)
            }
            if !headers.isEmpty {
                return [ExtractedTable(
                    title: baseCount == 0 ? titlePrefix : "\(titlePrefix) #\(baseCount + 1)",
                    headers: headers,
                    rows: rows,
                    sourceKind: .structuredJSON
                )]
            }
        }

        // Case 3: 根对象 { "items": [ {...} ], ... } 或扁平对象 { "key": "val" }
        if let dict = object as? [String: Any], !dict.isEmpty {
            var out: [ExtractedTable] = []
            for key in dict.keys.sorted() {
                if let nested = dict[key] as? [[String: Any]], !nested.isEmpty {
                    out.append(buildTable(from: nested, title: "\(titlePrefix) · \(key)"))
                }
            }
            if !out.isEmpty { return out }

            // 扁平对象转为 字段 / 值 表
            let sortedKeys = dict.keys.sorted()
            let rows = sortedKeys.map { [$0, stringifyJSONValue(dict[$0] as Any)] }
            return [ExtractedTable(
                title: baseCount == 0 ? titlePrefix : "\(titlePrefix) #\(baseCount + 1)",
                headers: ["字段", "值"],
                rows: rows,
                sourceKind: .structuredJSON
            )]
        }

        return []
    }

    private static func buildTable(from dicts: [[String: Any]], title: String) -> ExtractedTable {
        var headerSet = Set<String>()
        var headers: [String] = []
        for dict in dicts {
            for key in dict.keys.sorted() where headerSet.insert(key).inserted {
                headers.append(key)
            }
        }
        let rows = dicts.map { dict in
            headers.map { key in
                guard let value = dict[key] else { return "" }
                return stringifyJSONValue(value)
            }
        }
        return ExtractedTable(title: title, headers: headers, rows: rows, sourceKind: .structuredJSON)
    }

    private static func stringifyJSONValue(_ value: Any) -> String {
        if value is NSNull { return "" }
        if let str = value as? String { return str }
        if let num = value as? NSNumber {
            // 区分 Bool 与普通数字
            if CFGetTypeID(num) == CFBooleanGetTypeID() {
                return num.boolValue ? "true" : "false"
            }
            return num.stringValue
        }
        if let arr = value as? [Any] {
            let allScalar = arr.allSatisfy { $0 is String || $0 is NSNumber || $0 is NSNull }
            if allScalar {
                return arr.map { stringifyJSONValue($0) }.joined(separator: "; ")
            }
        }
        if JSONSerialization.isValidJSONObject(value),
           let data = try? JSONSerialization.data(withJSONObject: value, options: [.sortedKeys]),
           let jsonStr = String(data: data, encoding: .utf8) {
            return jsonStr
        }
        return String(describing: value)
    }

    private static func normalizeRow(_ row: [String], columnCount: Int) -> [String] {
        guard columnCount > 0 else { return row }
        if row.count == columnCount { return row }
        if row.count < columnCount {
            return row + Array(repeating: "", count: columnCount - row.count)
        }
        return Array(row.prefix(columnCount))
    }

    // MARK: - CSV（UTF-8 BOM, RFC 4180）

    /// 将单张表序列化为 RFC 4180 CSV（默认带 UTF-8 BOM，Excel 直开零乱码）。
    static func csv(from table: ExtractedTable, includeUTF8BOM: Bool = true) -> String {
        var lines: [String] = []
        lines.append(table.headers.map(escapeCSVField).joined(separator: ","))
        for row in table.rows {
            lines.append(normalizeRow(row, columnCount: table.headers.count).map(escapeCSVField).joined(separator: ","))
        }
        let body = lines.joined(separator: "\r\n")
        return includeUTF8BOM ? utf8BOM + body : body
    }

    /// 将单张表编码为 UTF-8 Data（含 BOM 字节 `0xEF 0xBB 0xBF`）。
    static func csvData(from table: ExtractedTable, includeUTF8BOM: Bool = true) -> Data {
        Data(csv(from: table, includeUTF8BOM: includeUTF8BOM).utf8)
    }

    /// 将多张表合并导出为 UTF-8 BOM CSV。
    static func csv(from tables: [ExtractedTable], includeUTF8BOM: Bool = true) -> String {
        guard !tables.isEmpty else {
            let empty = escapeCSVField("提示") + "\r\n" + escapeCSVField("当前会话未检出可导出的 Markdown 或结构化 JSON 表格")
            return includeUTF8BOM ? utf8BOM + empty : empty
        }
        if tables.count == 1 {
            return csv(from: tables[0], includeUTF8BOM: includeUTF8BOM)
        }
        let sections = tables.map { table -> String in
            let headerLine = escapeCSVField("# \(table.title)")
            let tableCSV = csv(from: table, includeUTF8BOM: false)
            return headerLine + "\r\n" + tableCSV
        }.joined(separator: "\r\n\r\n")
        return includeUTF8BOM ? utf8BOM + sections : sections
    }

    private static func escapeCSVField(_ field: String) -> String {
        let needsQuotes = field.contains(",") || field.contains("\"") || field.contains("\n") || field.contains("\r")
        guard needsQuotes else { return field }
        let escaped = field.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    // MARK: - TSV（直贴 Excel / Numbers / 飞书表格）

    /// 将单张表序列化为制表符分隔 TSV（单元格内换行与 Tab 自动清洗为空格，直贴表格软件不串行）。
    static func tsv(from table: ExtractedTable) -> String {
        var lines: [String] = []
        lines.append(table.headers.map(cleanTSVCell).joined(separator: "\t"))
        for row in table.rows {
            lines.append(normalizeRow(row, columnCount: table.headers.count).map(cleanTSVCell).joined(separator: "\t"))
        }
        return lines.joined(separator: "\n")
    }

    /// 将多张表合并为 TSV。
    static func tsv(from tables: [ExtractedTable]) -> String {
        guard !tables.isEmpty else {
            return "提示\n当前会话未检出可导出的 Markdown 或结构化 JSON 表格"
        }
        if tables.count == 1 {
            return tsv(from: tables[0])
        }
        return tables.map { table in
            "# \(cleanTSVCell(table.title))\n\(tsv(from: table))"
        }.joined(separator: "\n\n")
    }

    private static func cleanTSVCell(_ cell: String) -> String {
        cell
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
    }
}
