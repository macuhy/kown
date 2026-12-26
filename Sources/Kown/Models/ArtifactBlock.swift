import Foundation

/// 可在预览面板里渲染的 artifact 类型。仅 html / svg / mermaid 三类(v1 范围，保持与既有 switch 100% 兼容)。
enum ArtifactKind: Equatable {
    case html
    case svg
    case mermaid

    var displayName: String {
        switch self {
        case .html: return "HTML"
        case .svg: return "SVG"
        case .mermaid: return "Mermaid"
        }
    }

    var symbol: String {
        switch self {
        case .html: return "globe"
        case .svg: return "square.on.circle"
        case .mermaid: return "flowchart"
        }
    }
}

/// 从模型回答的 markdown 里抽出的一段可预览内容。
/// `id` 是它在该条回答里出现的序号(稳定),用于面板里选择/切换。
/// `isClosed=false` 表示流式中途、围栏尚未闭合(仍可边流边预览)。
struct ArtifactBlock: Identifiable, Equatable {
    let id: Int
    let kind: ArtifactKind
    let source: String
    let isClosed: Bool
}

// MARK: - 向后兼容扩展：CSV 表格与交互图表 JSON 识别与解析

/// 数据/交互图表类扩展 Artifact 类型（独立枚举，不破坏既有 `ArtifactKind` 的穷举 switch）。
enum ExtendedArtifactKind: String, Codable, Equatable, Hashable, Sendable {
    case csvTable
    case chartJSON

    var displayName: String {
        switch self {
        case .csvTable: return "CSV 表格"
        case .chartJSON: return "交互图表"
        }
    }

    var symbol: String {
        switch self {
        case .csvTable: return "tablecells"
        case .chartJSON: return "chart.bar.xaxis"
        }
    }
}

/// 从 Markdown 或沙箱产物中识别到的扩展数据块（CSV 表格 / 交互图表 JSON）。
struct ExtendedArtifactBlock: Identifiable, Equatable, Hashable, Sendable {
    let id: Int
    let kind: ExtendedArtifactKind
    let source: String
    let isClosed: Bool
}

/// 解析后的结构化 CSV/TSV 表格数据。
struct CSVTableData: Equatable, Hashable, Sendable {
    let headers: [String]
    let rows: [[String]]

    var columnCount: Int {
        max(headers.count, rows.map(\.count).max() ?? 0)
    }

    /// 宽容解析 RFC-4180 CSV 或 TSV（自动识别 `,` / `\t` 分隔符，支持引号包裹与双引号转义）。
    static func parse(_ source: String) -> CSVTableData? {
        let normalized = source
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        let firstLine = normalized.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let commaCount = firstLine.filter { $0 == "," }.count
        let tabCount = firstLine.filter { $0 == "\t" }.count
        let delimiter: Character = (tabCount > commaCount && tabCount > 0) ? "\t" : ","

        let parsedRows = parseDelimitedRows(normalized, delimiter: delimiter)
            .filter { row in !row.allSatisfy { $0.trimmingCharacters(in: .whitespaces).isEmpty } }

        guard parsedRows.count >= 2 else { return nil }
        let headers = parsedRows[0].map { $0.trimmingCharacters(in: .whitespaces) }
        guard headers.count >= 2 || (headers.count == 1 && !headers[0].isEmpty) else { return nil }
        let body = Array(parsedRows.dropFirst())
        return CSVTableData(headers: headers, rows: body)
    }

    private static func parseDelimitedRows(_ text: String, delimiter: Character) -> [[String]] {
        var rows: [[String]] = []
        var currentRow: [String] = []
        var field = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0

        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        field.append("\"")
                        i += 2
                        continue
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.append(ch)
                }
            } else {
                if ch == "\"" && field.isEmpty {
                    inQuotes = true
                } else if ch == delimiter {
                    currentRow.append(field)
                    field = ""
                } else if ch == "\n" {
                    currentRow.append(field)
                    rows.append(currentRow)
                    currentRow = []
                    field = ""
                } else {
                    field.append(ch)
                }
            }
            i += 1
        }
        currentRow.append(field)
        if !currentRow.isEmpty {
            rows.append(currentRow)
        }
        return rows
    }
}

/// 解析后的交互图表 JSON 规范（兼容常见 `chart` / `chart-json` / Vega-like / labels+values 格式）。
struct ChartJSONSpec: Equatable, Hashable, Sendable {
    enum ChartType: String, Codable, Hashable, Sendable {
        case bar
        case line
        case pie
        case area
        case scatter
    }

    struct DataPoint: Identifiable, Equatable, Hashable, Sendable {
        let id: Int
        let label: String
        let value: Double
        let series: String?
    }

    let title: String?
    let chartType: ChartType
    let points: [DataPoint]

    /// 尝试把 JSON 文本解析为可渲染的图表模型。
    /// 支持结构：
    /// 1) `{"type":"bar","title":"...","data":[{"label":"Q1","value":120}, ...]}`
    /// 2) `{"chartType":"line","labels":["Jan","Feb"],"values":[10,25]}`
    /// 3) `{"chart":"bar","series":[{"name":"A","data":[{"x":"Jan","y":12}]}]}`
    static func parse(_ source: String) -> ChartJSONSpec? {
        guard let data = source.trimmingCharacters(in: .whitespacesAndNewlines).data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        let rawType = (root["type"] as? String)
            ?? (root["chartType"] as? String)
            ?? (root["chart"] as? String)
            ?? (root["kind"] as? String)
            ?? "bar"
        let chartType = ChartType(rawValue: rawType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()) ?? .bar
        let title = (root["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        var points: [DataPoint] = []

        // 形态 1: data: [{ label/name/x, value/y/count, series? }]
        if let rawData = root["data"] as? [[String: Any]] {
            for (idx, item) in rawData.enumerated() {
                guard let num = numericValue(item["value"] ?? item["y"] ?? item["count"] ?? item["amount"]) else { continue }
                let label = stringValue(item["label"] ?? item["name"] ?? item["x"] ?? item["category"]) ?? "#\(idx + 1)"
                let series = item["series"] as? String
                points.append(DataPoint(id: points.count, label: label, value: num, series: series))
            }
        }

        // 形态 2: labels: [...], values: [...]
        if points.isEmpty,
           let labels = root["labels"] as? [Any],
           let values = root["values"] as? [Any] {
            let count = min(labels.count, values.count)
            for i in 0..<count {
                guard let num = numericValue(values[i]) else { continue }
                let label = stringValue(labels[i]) ?? "#\(i + 1)"
                points.append(DataPoint(id: points.count, label: label, value: num, series: nil))
            }
        }

        // 形态 3: series: [{ name, data: [number | {x/label, y/value}] }]
        if points.isEmpty, let seriesArr = root["series"] as? [[String: Any]] {
            let sharedLabels = (root["labels"] as? [Any]) ?? (root["categories"] as? [Any]) ?? []
            for s in seriesArr {
                let sName = s["name"] as? String
                if let entries = s["data"] as? [Any] {
                    for (idx, entry) in entries.enumerated() {
                        if let num = numericValue(entry) {
                            let label = idx < sharedLabels.count ? (stringValue(sharedLabels[idx]) ?? "#\(idx + 1)") : "#\(idx + 1)"
                            points.append(DataPoint(id: points.count, label: label, value: num, series: sName))
                        } else if let obj = entry as? [String: Any],
                                  let num = numericValue(obj["value"] ?? obj["y"]) {
                            let label = stringValue(obj["label"] ?? obj["x"] ?? obj["name"]) ?? "#\(idx + 1)"
                            points.append(DataPoint(id: points.count, label: label, value: num, series: sName))
                        }
                    }
                }
            }
        }

        guard !points.isEmpty else { return nil }
        return ChartJSONSpec(title: title?.isEmpty == true ? nil : title, chartType: chartType, points: points)
    }

    private static func numericValue(_ value: Any?) -> Double? {
        if let d = value as? Double { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return n.doubleValue
        }
        if let s = value as? String { return Double(s.trimmingCharacters(in: .whitespaces)) }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let value else { return nil }
        if let s = value as? String { return s }
        return String(describing: value)
    }
}

extension ArtifactBlock {
    /// 根据围栏语言标识与内容识别扩展的数据/图表类型（`.csvTable` / `.chartJSON`）。
    static func detectExtendedKind(languageHint: String?, source: String) -> ExtendedArtifactKind? {
        let lang = (languageHint ?? "")
            .split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "," })
            .first
            .map { String($0).lowercased() } ?? ""

        switch lang {
        case "csv", "tsv", "csvtable", "table-csv":
            return CSVTableData.parse(source) != nil ? .csvTable : nil
        case "chart", "chartjson", "chart-json", "echarts", "vega", "vega-lite":
            return ChartJSONSpec.parse(source) != nil ? .chartJSON : nil
        case "json":
            // 仅当 JSON 显式具备 chart / chartType / type + data/values 时才识别为 chartJSON，避免误判普通 JSON。
            let trimmed = source.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed.hasPrefix("{") else { return nil }
            if let data = trimmed.data(using: .utf8),
               let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               (obj["chartType"] != nil || obj["chart"] != nil || (obj["type"] as? String).flatMap({ ChartJSONSpec.ChartType(rawValue: $0.lowercased()) }) != nil),
               ChartJSONSpec.parse(source) != nil {
                return .chartJSON
            }
            return nil
        default:
            return nil
        }
    }

    /// 从 Markdown 文本中提取所有 `.csvTable` 与 `.chartJSON` 围栏块（不影响原有 `ArtifactExtractor.extract`）。
    static func extractExtended(from text: String) -> [ExtendedArtifactBlock] {
        guard text.contains("```") || text.contains("~~~") else { return [] }
        var blocks: [ExtendedArtifactBlock] = []
        var inFence = false
        var fenceChar: Character = "`"
        var fenceLen = 3
        var currentHint: String?
        var buffer: [Substring] = []
        var nextID = 0

        for rawLine in text.split(separator: "\n", omittingEmptySubsequences: false) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if let (ch, len, info) = parseFenceOpener(trimmed) {
                    inFence = true
                    fenceChar = ch
                    fenceLen = len
                    currentHint = info
                    buffer = []
                }
            } else {
                if isFenceCloser(trimmed, char: fenceChar, minLen: fenceLen) {
                    let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
                    if let kind = detectExtendedKind(languageHint: currentHint, source: src) {
                        blocks.append(ExtendedArtifactBlock(id: nextID, kind: kind, source: src, isClosed: true))
                        nextID += 1
                    }
                    inFence = false
                    currentHint = nil
                    buffer = []
                } else {
                    buffer.append(rawLine)
                }
            }
        }
        if inFence {
            let src = buffer.map(String.init).joined(separator: "\n").trimmingCharacters(in: .newlines)
            if let kind = detectExtendedKind(languageHint: currentHint, source: src) {
                blocks.append(ExtendedArtifactBlock(id: nextID, kind: kind, source: src, isClosed: false))
            }
        }
        return blocks
    }

    private static func parseFenceOpener(_ trimmed: String) -> (Character, Int, String)? {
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
