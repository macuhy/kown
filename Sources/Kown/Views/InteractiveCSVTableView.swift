import Foundation
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 离线可排序筛选 CSV/TSV 数据表模型与处理引擎

/// 结构化 CSV/TSV 交互数据表模型：
/// - 完整支持 RFC-4180 引号包裹、双引号转义 (`""` → `"`), 以及引号内换行与分隔符；
/// - 自动探测 `,` / `\t` / `;` 分隔符并剔除 UTF-8 BOM；
/// - 提供列排序（数值优先、文本自然排序）、多关键词实时过滤、数值列自动求和/均值统计，
///   以及一键导出 Excel 零乱码 UTF-8 BOM CSV。
struct InteractiveCSVTableModel: Equatable, Hashable, Sendable {
    enum SortDirection: String, Codable, Equatable, Hashable, Sendable {
        case ascending
        case descending

        var toggled: SortDirection {
            self == .ascending ? .descending : .ascending
        }
    }

    struct SortState: Equatable, Hashable, Sendable {
        var columnIndex: Int
        var direction: SortDirection
    }

    struct ColumnNumericStats: Identifiable, Equatable, Hashable, Sendable {
        let columnIndex: Int
        let columnName: String
        let numericCount: Int
        let totalNonEmptyCount: Int
        let sum: Double
        let average: Double
        let median: Double
        let min: Double
        let max: Double
        let isPercentage: Bool
        let currencyPrefix: String?

        var id: Int { columnIndex }

        init(
            columnIndex: Int,
            columnName: String,
            numericCount: Int,
            totalNonEmptyCount: Int,
            sum: Double,
            average: Double,
            median: Double = 0,
            min: Double,
            max: Double,
            isPercentage: Bool,
            currencyPrefix: String?
        ) {
            self.columnIndex = columnIndex
            self.columnName = columnName
            self.numericCount = numericCount
            self.totalNonEmptyCount = totalNonEmptyCount
            self.sum = sum
            self.average = average
            self.median = median
            self.min = min
            self.max = max
            self.isPercentage = isPercentage
            self.currencyPrefix = currencyPrefix
        }

        /// 至少存在 1 个合法数值且非空单元格中数值占比 >= 50%，即视为数值列。
        var isNumericColumn: Bool {
            numericCount > 0 && Double(numericCount) / Double(Swift.max(totalNonEmptyCount, 1)) >= 0.5
        }

        func formatted(_ value: Double) -> String {
            let core: String
            if abs(value.rounded() - value) < 1e-6 && abs(value) < 1e12 {
                core = String(format: "%.0f", value)
            } else {
                core = String(format: "%.2f", value)
            }
            if isPercentage { return "\(core)%" }
            if let prefix = currencyPrefix { return "\(prefix)\(core)" }
            return core
        }
    }

    /// UTF-8 BOM 字符串与字节前缀（确保 Excel 打开中文 CSV 零乱码）。
    static let utf8BOMString = "\u{FEFF}"
    static let utf8BOMBytes: [UInt8] = [0xEF, 0xBB, 0xBF]

    let title: String?
    let headers: [String]
    let rows: [[String]]
    let detectedDelimiter: Character

    var columnCount: Int { headers.count }
    var rowCount: Int { rows.count }

    init(
        title: String? = nil,
        headers: [String],
        rows: [[String]],
        detectedDelimiter: Character = ","
    ) {
        self.title = title
        let width = max(headers.count, rows.map(\.count).max() ?? 0)
        var paddedHeaders = headers
        if paddedHeaders.count < width {
            for idx in paddedHeaders.count..<width {
                paddedHeaders.append("列 \(idx + 1)")
            }
        }
        self.headers = paddedHeaders
        self.rows = rows.map { row in
            if row.count == width { return row }
            if row.count < width {
                return row + Array(repeating: "", count: width - row.count)
            }
            return Array(row.prefix(width))
        }
        self.detectedDelimiter = detectedDelimiter
    }

    /// 从既有 `CSVTableData`（`ArtifactBlock.swift`）无损构造。
    init(from legacy: CSVTableData, title: String? = nil) {
        self.init(title: title, headers: legacy.headers, rows: legacy.rows, detectedDelimiter: ",")
    }

    // MARK: - RFC-4180 CSV / TSV 宽容解析

    /// 解析 CSV / TSV 文本。保留引号内换行与转义双引号，自动检测 `,` / `\t` / `;`。
    static func parse(
        _ source: String,
        title: String? = nil,
        forcedDelimiter: Character? = nil
    ) -> InteractiveCSVTableModel? {
        var text = source
        if text.hasPrefix(utf8BOMString) {
            text.removeFirst()
        }
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return nil }

        let delimiter = forcedDelimiter ?? detectDelimiter(in: normalized)
        let parsed = parseDelimitedRows(normalized, delimiter: delimiter)
            .filter { row in !row.allSatisfy { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty } }

        guard parsed.count >= 2 else { return nil }
        let rawHeaders = parsed[0].map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        guard !rawHeaders.isEmpty, !(rawHeaders.count == 1 && rawHeaders[0].isEmpty) else { return nil }
        let body = Array(parsed.dropFirst())
        return InteractiveCSVTableModel(
            title: title,
            headers: rawHeaders,
            rows: body,
            detectedDelimiter: delimiter
        )
    }

    /// 扫描第一条逻辑记录（跳过引号内部），判断分隔符。
    private static func detectDelimiter(in text: String) -> Character {
        var commaCount = 0
        var tabCount = 0
        var semicolonCount = 0
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        i += 2
                        continue
                    }
                    inQuotes = false
                }
            } else {
                if ch == "\"" {
                    inQuotes = true
                } else if ch == "\n" {
                    break
                } else if ch == "," {
                    commaCount += 1
                } else if ch == "\t" {
                    tabCount += 1
                } else if ch == ";" {
                    semicolonCount += 1
                }
            }
            i += 1
        }
        if tabCount > commaCount && tabCount > 0 { return "\t" }
        if commaCount == 0 && tabCount == 0 && semicolonCount > 0 { return ";" }
        return ","
    }

    /// RFC-4180 状态机：完整处理引号包裹、双引号转义 `""`、引号内逗号/制表符/换行。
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
                if ch == "\"" && field.trimmingCharacters(in: .whitespaces).isEmpty {
                    field = ""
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

    // MARK: - 关键词过滤、列排序与数值聚合

    /// 支持多关键词（空格分词 AND 逻辑）、大小写不敏感跨列实时过滤，
    /// 并兼容列限定与数值比较语法：`列名:关键词`、`列名>100`、`列名>=100`、`列名<50`、`列名<=50`。
    func filteredRows(query: String) -> [[String]] {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0) }
        guard !tokens.isEmpty else { return rows }

        let loweredHeaders = headers.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        let predicates = tokens.map { Self.parseFilterToken($0, loweredHeaders: loweredHeaders) }

        return rows.filter { row in
            predicates.allSatisfy { predicate in
                predicate.matches(row: row)
            }
        }
    }

    private enum FilterPredicate {
        case anyColumnContains(String)
        case columnContains(columnIndex: Int, needle: String)
        case columnNumericCompare(columnIndex: Int, op: NumericOp, rhs: Double)

        enum NumericOp {
            case gt, gte, lt, lte, eq
        }

        func matches(row: [String]) -> Bool {
            switch self {
            case .anyColumnContains(let needle):
                return row.contains { $0.lowercased().contains(needle) }
            case .columnContains(let col, let needle):
                guard col >= 0 && col < row.count else { return false }
                return row[col].lowercased().contains(needle)
            case .columnNumericCompare(let col, let op, let rhs):
                guard col >= 0 && col < row.count,
                      let lhs = InteractiveCSVTableModel.parseNumericCell(row[col])?.value else {
                    return false
                }
                switch op {
                case .gt:  return lhs > rhs
                case .gte: return lhs >= rhs
                case .lt:  return lhs < rhs
                case .lte: return lhs <= rhs
                case .eq:  return abs(lhs - rhs) < 1e-9
                }
            }
        }
    }

    private static func parseFilterToken(_ rawToken: String, loweredHeaders: [String]) -> FilterPredicate {
        let numericOperators: [(String, FilterPredicate.NumericOp)] = [
            (">=", .gte), ("<=", .lte), (">", .gt), ("<", .lt), ("=", .eq)
        ]
        for (symbol, op) in numericOperators {
            if let range = rawToken.range(of: symbol) {
                let colKey = String(rawToken[..<range.lowerBound]).trimmingCharacters(in: .whitespaces).lowercased()
                let rhsText = String(rawToken[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if !colKey.isEmpty,
                   let colIdx = loweredHeaders.firstIndex(where: { $0 == colKey || $0.contains(colKey) }),
                   let rhsVal = parseNumericCell(rhsText)?.value {
                    return .columnNumericCompare(columnIndex: colIdx, op: op, rhs: rhsVal)
                }
            }
        }
        if let colon = rawToken.firstIndex(of: ":") {
            let colKey = String(rawToken[..<colon]).trimmingCharacters(in: .whitespaces).lowercased()
            let needle = String(rawToken[rawToken.index(after: colon)...]).trimmingCharacters(in: .whitespaces).lowercased()
            if !colKey.isEmpty, !needle.isEmpty,
               let colIdx = loweredHeaders.firstIndex(where: { $0 == colKey || $0.contains(colKey) }) {
                return .columnContains(columnIndex: colIdx, needle: needle)
            }
        }
        return .anyColumnContains(rawToken.lowercased())
    }

    /// 先按关键词过滤，再按指定列排序（数值列按数值大小且数值项一致置于非数值项前，文本列按自然顺序；空值始终沉底）。
    func processedRows(query: String, sort: SortState?) -> [[String]] {
        let base = filteredRows(query: query)
        guard let sort, sort.columnIndex >= 0, sort.columnIndex < columnCount else {
            return base
        }
        let col = sort.columnIndex
        let asc = sort.direction == .ascending

        return base.enumerated().sorted { lhs, rhs in
            let a = col < lhs.element.count ? lhs.element[col].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            let b = col < rhs.element.count ? rhs.element[col].trimmingCharacters(in: .whitespacesAndNewlines) : ""
            if a.isEmpty != b.isEmpty {
                return !a.isEmpty // 空单元格排末尾，方便查看有效数据
            }
            if a == b {
                return lhs.offset < rhs.offset // 稳定排序
            }
            let numA = Self.parseNumericCell(a)?.value
            let numB = Self.parseNumericCell(b)?.value
            if let numA, let numB {
                if numA != numB {
                    return asc ? (numA < numB) : (numA > numB)
                }
                return lhs.offset < rhs.offset
            }
            if (numA != nil) != (numB != nil) {
                return numA != nil // 混排时合法数值优先于占位文本（如 "N/A"、"-"），避免顺序错乱
            }
            let cmp = a.localizedStandardCompare(b)
            if cmp == .orderedSame {
                return lhs.offset < rhs.offset
            }
            return asc ? (cmp == .orderedAscending) : (cmp == .orderedDescending)
        }.map(\.element)
    }

    /// 计算每一列的数值统计信息（求和 / 均值 / 中位数 / 最小 / 最大），默认基于当前传入行集（支持过滤后动态重算）。
    func columnStats(for targetRows: [[String]]? = nil) -> [ColumnNumericStats] {
        let sourceRows = targetRows ?? rows
        return (0..<columnCount).map { colIdx in
            var numericValues: [Double] = []
            var nonEmpty = 0
            var percentHits = 0
            var currencyPrefix: String?

            for row in sourceRows {
                let cell = colIdx < row.count ? row[colIdx].trimmingCharacters(in: .whitespacesAndNewlines) : ""
                guard !cell.isEmpty else { continue }
                nonEmpty += 1
                if let parsed = Self.parseNumericCell(cell) {
                    numericValues.append(parsed.value)
                    if parsed.isPercentage { percentHits += 1 }
                    if currencyPrefix == nil, let cp = parsed.currencyPrefix {
                        currencyPrefix = cp
                    }
                }
            }

            let sum = numericValues.reduce(0, +)
            let avg = numericValues.isEmpty ? 0 : sum / Double(numericValues.count)
            let sorted = numericValues.sorted()
            let median: Double
            if sorted.isEmpty {
                median = 0
            } else if sorted.count.isMultiple(of: 2) {
                median = (sorted[sorted.count / 2 - 1] + sorted[sorted.count / 2]) / 2.0
            } else {
                median = sorted[sorted.count / 2]
            }
            return ColumnNumericStats(
                columnIndex: colIdx,
                columnName: headers[colIdx],
                numericCount: numericValues.count,
                totalNonEmptyCount: nonEmpty,
                sum: sum,
                average: avg,
                median: median,
                min: sorted.first ?? 0,
                max: sorted.last ?? 0,
                isPercentage: !numericValues.isEmpty && percentHits == numericValues.count,
                currencyPrefix: currencyPrefix
            )
        }
    }

    /// 解析单个单元格内的数值（支持合法千分位逗号、常见货币符号/代码、百分号 `%`、中文/英文量级后缀 `万`/`亿`/`k`/`M`/`B` 与括号负数）。
    static func parseNumericCell(_ raw: String) -> (value: Double, isPercentage: Bool, currencyPrefix: String?)? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return nil }

        var isNegative = false
        if s.hasPrefix("(") && s.hasSuffix(")") && s.count > 2 {
            isNegative = true
            s = String(s.dropFirst().dropLast()).trimmingCharacters(in: .whitespaces)
        }

        var currencyPrefix: String?
        let currencies = ["US$", "HK$", "RMB", "CNY", "USD", "EUR", "GBP", "¥", "￥", "$", "€", "£"]
        if s.hasPrefix("-") {
            isNegative.toggle()
            s.removeFirst()
            s = s.trimmingCharacters(in: .whitespaces)
        } else if s.hasPrefix("+") {
            s.removeFirst()
            s = s.trimmingCharacters(in: .whitespaces)
        }
        for sym in currencies {
            if s.uppercased().hasPrefix(sym.uppercased()) {
                currencyPrefix = sym
                s = String(s.dropFirst(sym.count)).trimmingCharacters(in: .whitespaces)
                break
            }
        }
        if s.hasPrefix("-") {
            isNegative.toggle()
            s.removeFirst()
            s = s.trimmingCharacters(in: .whitespaces)
        }

        var isPercentage = false
        if s.hasSuffix("%") {
            isPercentage = true
            s.removeLast()
            s = s.trimmingCharacters(in: .whitespaces)
        }

        var multiplier: Double = 1.0
        if !isPercentage && s.count > 1 {
            if s.hasSuffix("亿") {
                multiplier = 1e8
                s.removeLast()
                s = s.trimmingCharacters(in: .whitespaces)
            } else if s.hasSuffix("万") {
                multiplier = 1e4
                s.removeLast()
                s = s.trimmingCharacters(in: .whitespaces)
            } else if let last = s.last {
                let lowerLast = String(last).lowercased()
                let before = s.dropLast()
                if before.last?.isNumber == true {
                    if lowerLast == "k" {
                        multiplier = 1e3
                        s = String(before)
                    } else if lowerLast == "m" {
                        multiplier = 1e6
                        s = String(before)
                    } else if lowerLast == "b" {
                        multiplier = 1e9
                        s = String(before)
                    }
                }
            }
        }

        if s.contains(",") {
            guard isValidThousandsFormattedNumber(s) else { return nil }
        }
        let compact = s.replacingOccurrences(of: ",", with: "")
        guard !compact.isEmpty, let baseNum = Double(compact), baseNum.isFinite else { return nil }
        let scaled = baseNum * multiplier
        guard scaled.isFinite else { return nil }
        return (isNegative ? -scaled : scaled, isPercentage, currencyPrefix)
    }

    /// 校验千分位分组格式（如 `1,234`、`12,345,678.90`），拒绝非法组合（如 `1,2,3`）。
    private static func isValidThousandsFormattedNumber(_ s: String) -> Bool {
        let parts = s.split(separator: ".", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        let intGroups = parts[0].split(separator: ",", omittingEmptySubsequences: false)
        guard intGroups.count >= 2 else { return false }
        guard let first = intGroups.first, (1...3).contains(first.count), first.allSatisfy(\.isNumber) else {
            return false
        }
        for group in intGroups.dropFirst() {
            guard group.count == 3 && group.allSatisfy(\.isNumber) else { return false }
        }
        if parts.count == 2 {
            guard !parts[1].isEmpty && parts[1].allSatisfy(\.isNumber) else { return false }
        }
        return true
    }

    // MARK: - UTF-8 BOM CSV / TSV 导出

    /// 导出 RFC-4180 规范 CSV 文本（默认带 UTF-8 BOM `\u{FEFF}`，Excel 直开中文零乱码）。
    func exportCSV(rows overrideRows: [[String]]? = nil, includeBOM: Bool = true) -> String {
        let targetRows = overrideRows ?? rows
        var lines: [String] = []
        lines.reserveCapacity(targetRows.count + 1)
        lines.append(headers.map(Self.escapeCSVCell).joined(separator: ","))
        for row in targetRows {
            let normalized = row.count < columnCount
                ? row + Array(repeating: "", count: columnCount - row.count)
                : Array(row.prefix(columnCount))
            lines.append(normalized.map(Self.escapeCSVCell).joined(separator: ","))
        }
        let body = lines.joined(separator: "\r\n")
        return includeBOM ? (Self.utf8BOMString + body) : body
    }

    /// 导出 UTF-8（含可选 `EF BB BF` BOM）原始字节，供写盘或系统分享。
    func exportCSVData(rows overrideRows: [[String]]? = nil, includeBOM: Bool = true) -> Data {
        let csvWithoutBOM = exportCSV(rows: overrideRows, includeBOM: false)
        var data = Data()
        if includeBOM {
            data.append(contentsOf: Self.utf8BOMBytes)
        }
        data.append(Data(csvWithoutBOM.utf8))
        return data
    }

    /// 导出 TSV 文本（便于直接粘贴到 Excel / Numbers / 飞书表格）。
    func exportTSV(rows overrideRows: [[String]]? = nil) -> String {
        let targetRows = overrideRows ?? rows
        let sanitize: (String) -> String = { cell in
            cell.replacingOccurrences(of: "\t", with: " ")
                .replacingOccurrences(of: "\r\n", with: " ")
                .replacingOccurrences(of: "\n", with: " ")
        }
        var lines: [String] = [headers.map(sanitize).joined(separator: "\t")]
        for row in targetRows {
            lines.append(row.map(sanitize).joined(separator: "\t"))
        }
        return lines.joined(separator: "\n")
    }

    static func escapeCSVCell(_ raw: String) -> String {
        let needsQuotes = raw.contains(",") || raw.contains("\"") || raw.contains("\n") || raw.contains("\r")
        guard needsQuotes else { return raw }
        let escaped = raw.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }
}

// MARK: - 离线可排序筛选数据表 SwiftUI 视图

/// 离线原生交互式 CSV/TSV 数据表视图：
/// - 点击列头切换升序/降序/还原；
/// - 顶部搜索框实时过滤行；
/// - 底部自动识别数值列并展示求和与均值统计栏（随过滤结果实时联动）；
/// CSV 交互表容器感知列宽与首列冻结策略（纯函数，可直接单测）。
enum InteractiveCSVTableLayoutPolicy {
    struct ColumnLayout: Equatable, Sendable {
        let freezesFirstColumn: Bool
        let firstColumnWidth: CGFloat
        let scrollableColumnWidth: CGFloat
        let pageSize: Int
    }

    static let defaultPageSize = 40
    static let minimumFitColumnWidth: CGFloat = 84
    static let frozenFirstColumnMaxWidth: CGFloat = 132

    /// ≤ 4 列按容器实测宽自适应等分铺满（下限 84pt），实现半屏零横滑；
    /// > 4 列冻结第 0 列（宽 `min(132, availableWidth * 0.34)`），右侧其余列横向滚动。
    static func resolve(columnCount: Int, availableWidth: CGFloat) -> ColumnLayout {
        let safeCols = max(1, columnCount)
        let safeWidth = (availableWidth.isFinite && availableWidth > 0) ? availableWidth : 411
        if safeCols <= 4 {
            let fitted = max(minimumFitColumnWidth, ((safeWidth - 2) / CGFloat(safeCols)).rounded(.down))
            return ColumnLayout(
                freezesFirstColumn: false,
                firstColumnWidth: fitted,
                scrollableColumnWidth: fitted,
                pageSize: defaultPageSize
            )
        }
        let firstW = min(frozenFirstColumnMaxWidth, max(88, (safeWidth * 0.34).rounded(.down)))
        let remaining = max(140, safeWidth - firstW)
        let scrollW = max(96, min(160, (remaining / 2.2).rounded(.down)))
        return ColumnLayout(
            freezesFirstColumn: true,
            firstColumnWidth: firstW,
            scrollableColumnWidth: scrollW,
            pageSize: defaultPageSize
        )
    }
}

/// 供 iOS `ShareLink` 一步直出的 UTF-8 BOM CSV 可传输对象（消除「先生成再点分享图标」两步暗坑）。
private struct CSVExportTransferable: Transferable {
    let data: Data
    let suggestedFilename: String

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .commaSeparatedText) { item in
            item.data
        }
        .suggestedFileName { item in
            item.suggestedFilename
        }
    }
}

/// - 一键导出 UTF-8 BOM CSV（Excel 中文零乱码）或复制 TSV。
struct InteractiveCSVTableView: View {
    let model: InteractiveCSVTableModel

    @State private var searchQuery = ""
    @State private var sortState: InteractiveCSVTableModel.SortState?
    @State private var feedbackMessage: String?
    @State private var containerWidth: CGFloat = 0
    @State private var currentPage = 0

    init(model: InteractiveCSVTableModel) {
        self.model = model
    }

    init?(source: String, title: String? = nil) {
        guard let parsed = InteractiveCSVTableModel.parse(source, title: title) else { return nil }
        self.init(model: parsed)
    }

    init(legacyData: CSVTableData, title: String? = nil) {
        self.init(model: InteractiveCSVTableModel(from: legacyData, title: title))
    }

    private var displayedRows: [[String]] {
        model.processedRows(query: searchQuery, sort: sortState)
    }

    private var stats: [InteractiveCSVTableModel.ColumnNumericStats] {
        model.columnStats(for: displayedRows)
    }

    private var numericColumnIndices: Set<Int> {
        Set(stats.filter(\.isNumericColumn).map(\.columnIndex))
    }

    var body: some View {
        let currentRows = displayedRows
        let currentStats = model.columnStats(for: currentRows)
        let numericCols = Set(currentStats.filter(\.isNumericColumn).map(\.columnIndex))
        let innerWidth = max(0, containerWidth - 28)
        let columnLayout = InteractiveCSVTableLayoutPolicy.resolve(
            columnCount: model.columnCount,
            availableWidth: innerWidth
        )

        VStack(alignment: .leading, spacing: 10) {
            toolbarHeader(visibleCount: currentRows.count, currentRows: currentRows)
            searchBar
            tableGrid(rows: currentRows, numericCols: numericCols, layout: columnLayout)
            numericSummaryBar(stats: currentStats.filter(\.isNumericColumn))
        }
        .padding(14)
        .background(
            Color.platformControlBackground.opacity(0.65),
            in: RoundedRectangle(cornerRadius: 14, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(containerWidth - newWidth) >= 1 {
                containerWidth = newWidth
            }
        }
        .onChange(of: model) { _, _ in
            sortState = nil
            searchQuery = ""
            currentPage = 0
        }
        .onChange(of: searchQuery) { _, _ in
            currentPage = 0
        }
        .kownEraseToAnyView()
    }

    // MARK: 顶栏（ViewThatFits 窄宽双行 + iOS 一键 ShareLink 导出 UTF-8 BOM CSV）

    private func toolbarHeader(visibleCount: Int, currentRows: [[String]]) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                headerTitleBlock(visibleCount: visibleCount)
                Spacer(minLength: 6)
                headerActionButtons(currentRows: currentRows)
            }
            VStack(alignment: .leading, spacing: 8) {
                headerTitleBlock(visibleCount: visibleCount)
                HStack(spacing: 8) {
                    headerActionButtons(currentRows: currentRows)
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func headerTitleBlock(visibleCount: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "tablecells")
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(model.title ?? "交互数据表")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(visibleCount == model.rowCount
                     ? "\(model.rowCount) 行 · \(model.columnCount) 列"
                     : "筛选显示 \(visibleCount) / \(model.rowCount) 行 · \(model.columnCount) 列")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func headerActionButtons(currentRows: [[String]]) -> some View {
        let side = iPhoneDuoChromeMetrics.findControlButtonSide
        if let feedback = feedbackMessage {
            Text(feedback)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.green)
                .lineLimit(1)
                .transition(.opacity)
        }

        Button {
            Platform.copyText(model.exportTSV(rows: currentRows))
            showFeedback("已复制 TSV")
        } label: {
            Image(systemName: "doc.on.doc")
                .font(.caption.weight(.semibold))
                .frame(minWidth: side, minHeight: side)
                .background(Color.platformControlBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("复制 TSV")
        .help("复制 TSV（可直接粘贴到 Excel / Numbers）")

        #if os(iOS)
        let stem = InteractiveChartExporter.sanitizedExportStem(model.title ?? "kown-table")
        let csvDoc = CSVExportTransferable(
            data: model.exportCSVData(rows: currentRows, includeBOM: true),
            suggestedFilename: "\(stem).csv"
        )
        ShareLink(
            item: csvDoc,
            preview: SharePreview("\(stem).csv")
        ) {
            Label("导出 CSV", systemImage: "square.and.arrow.up")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: side)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("导出并分享 UTF-8 BOM CSV")
        #else
        Button {
            exportBOMCSV(rows: currentRows)
        } label: {
            Label("导出 CSV", systemImage: "square.and.arrow.down")
                .font(.caption.weight(.medium))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .help("导出 UTF-8 BOM CSV（Excel 直开中文不乱码）")
        #endif
    }

    // MARK: 关键词实时过滤输入框

    private var searchBar: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField("过滤行（空格多条件，支持 列名:词 或 列名>100）…", text: $searchQuery)
                .textFieldStyle(.plain)
                .font(.caption)
            if !searchQuery.isEmpty {
                Button {
                    searchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("清空筛选")
            }
            if sortState != nil {
                Button {
                    sortState = nil
                } label: {
                    Text("重置排序")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.platformTextBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    // MARK: 容器感知数据网格（≤4 列铺满零横滑，>4 列冻结首列，移除内层 280pt 死高嵌套滚动）

    private static let tableRowHeight: CGFloat = 34
    private static let tableHeaderHeight: CGFloat = 36

    private func tableGrid(
        rows: [[String]],
        numericCols: Set<Int>,
        layout: InteractiveCSVTableLayoutPolicy.ColumnLayout
    ) -> some View {
        let pageSize = layout.pageSize
        let totalPages = max(1, Int(ceil(Double(rows.count) / Double(pageSize))))
        let safePage = min(max(0, currentPage), totalPages - 1)
        let startIdx = safePage * pageSize
        let endIdx = min(rows.count, startIdx + pageSize)
        let pageRows = startIdx < endIdx ? Array(rows[startIdx..<endIdx]) : []

        return VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                VStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(0..<model.columnCount, id: \.self) { colIdx in
                                columnHeaderCell(
                                    colIdx: colIdx,
                                    width: colIdx == 0 ? layout.firstColumnWidth : layout.scrollableColumnWidth,
                                    isNumeric: numericCols.contains(colIdx)
                                )
                            }
                        }
                    }
                    Divider()
                    Text("没有匹配当前筛选条件的数据行")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 72, alignment: .center)
                }
            } else if layout.freezesFirstColumn && model.columnCount > 1 {
                HStack(alignment: .top, spacing: 0) {
                    // 左侧固定冻结首列
                    VStack(alignment: .leading, spacing: 0) {
                        columnHeaderCell(
                            colIdx: 0,
                            width: layout.firstColumnWidth,
                            isNumeric: numericCols.contains(0)
                        )
                        Divider()
                        ForEach(Array(pageRows.enumerated()), id: \.offset) { localIdx, row in
                            let globalIdx = startIdx + localIdx
                            let cell = row.isEmpty ? "" : row[0]
                            dataCell(
                                text: cell,
                                width: layout.firstColumnWidth,
                                isNumeric: numericCols.contains(0),
                                isBold: true
                            )
                            .background(globalIdx.isMultiple(of: 2) ? Color.platformTextBackground.opacity(0.6) : Color.primary.opacity(0.035))
                        }
                    }
                    .frame(width: layout.firstColumnWidth)
                    .background(Color.platformTextBackground.opacity(0.92))
                    .overlay(alignment: .trailing) {
                        LinearGradient(
                            colors: [Color.primary.opacity(0.12), Color.clear],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                        .frame(width: 6)
                        .offset(x: 6)
                        .allowsHitTesting(false)
                    }
                    .zIndex(1)

                    // 右侧 1..<N 列独立水平滚动
                    ScrollView(.horizontal, showsIndicators: true) {
                        VStack(alignment: .leading, spacing: 0) {
                            HStack(spacing: 0) {
                                ForEach(1..<model.columnCount, id: \.self) { colIdx in
                                    columnHeaderCell(
                                        colIdx: colIdx,
                                        width: layout.scrollableColumnWidth,
                                        isNumeric: numericCols.contains(colIdx)
                                    )
                                }
                            }
                            Divider()
                            ForEach(Array(pageRows.enumerated()), id: \.offset) { localIdx, row in
                                let globalIdx = startIdx + localIdx
                                HStack(spacing: 0) {
                                    ForEach(1..<model.columnCount, id: \.self) { colIdx in
                                        let cell = colIdx < row.count ? row[colIdx] : ""
                                        dataCell(
                                            text: cell,
                                            width: layout.scrollableColumnWidth,
                                            isNumeric: numericCols.contains(colIdx),
                                            isBold: false
                                        )
                                    }
                                }
                                .background(globalIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.028))
                            }
                        }
                    }
                }
            } else {
                // ≤ 4 列自适应容器宽平铺（窄屏仍保留水平滚动兜底不裁切）
                ScrollView(.horizontal, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 0) {
                            ForEach(0..<model.columnCount, id: \.self) { colIdx in
                                columnHeaderCell(
                                    colIdx: colIdx,
                                    width: layout.scrollableColumnWidth,
                                    isNumeric: numericCols.contains(colIdx)
                                )
                            }
                        }
                        Divider()
                        ForEach(Array(pageRows.enumerated()), id: \.offset) { localIdx, row in
                            let globalIdx = startIdx + localIdx
                            HStack(spacing: 0) {
                                ForEach(0..<model.columnCount, id: \.self) { colIdx in
                                    let cell = colIdx < row.count ? row[colIdx] : ""
                                    dataCell(
                                        text: cell,
                                        width: layout.scrollableColumnWidth,
                                        isNumeric: numericCols.contains(colIdx),
                                        isBold: colIdx == 0
                                    )
                                }
                            }
                            .background(globalIdx.isMultiple(of: 2) ? Color.clear : Color.primary.opacity(0.028))
                        }
                    }
                }
            }

            if totalPages > 1 {
                Divider()
                HStack(spacing: 10) {
                    Text("第 \(startIdx + 1)-\(endIdx) 行，共 \(rows.count) 行")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button("上一页") {
                        currentPage = max(0, safePage - 1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(safePage == 0)
                    Text("\(safePage + 1)/\(totalPages)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                    Button("下一页") {
                        currentPage = min(totalPages - 1, safePage + 1)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                    .disabled(safePage >= totalPages - 1)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
        .background(Color.platformTextBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }

    private func columnHeaderCell(colIdx: Int, width: CGFloat, isNumeric: Bool) -> some View {
        let isSorted = sortState?.columnIndex == colIdx
        return Button {
            toggleSort(columnIndex: colIdx)
        } label: {
            HStack(spacing: 4) {
                if isNumeric { Spacer(minLength: 0) }
                Text(model.headers[colIdx])
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if isSorted, let dir = sortState?.direction {
                    Image(systemName: dir == .ascending ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(Color.accentColor)
                } else {
                    Image(systemName: "arrow.up.arrow.down")
                        .font(.system(size: 8))
                        .foregroundStyle(.tertiary)
                }
                if !isNumeric { Spacer(minLength: 0) }
            }
            .padding(.horizontal, 10)
            .frame(width: width, height: Self.tableHeaderHeight, alignment: isNumeric ? .trailing : .leading)
            .background(isSorted ? Color.accentColor.opacity(0.10) : Color.primary.opacity(0.05))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func dataCell(text: String, width: CGFloat, isNumeric: Bool, isBold: Bool) -> some View {
        Text(text)
            .font(isNumeric ? .caption.monospacedDigit() : (isBold ? .caption.weight(.medium) : .caption))
            .lineLimit(1)
            .truncationMode(.tail)
            .textSelection(.enabled)
            .padding(.horizontal, 10)
            .frame(width: width, height: Self.tableRowHeight, alignment: isNumeric ? .trailing : .leading)
    }

    // MARK: 数值列自动求和/均值统计栏

    @ViewBuilder
    private func numericSummaryBar(stats numericStats: [InteractiveCSVTableModel.ColumnNumericStats]) -> some View {
        if !numericStats.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Label("数值汇总", systemImage: "sum")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(numericStats) { stat in
                        HStack(spacing: 6) {
                            Text(stat.columnName)
                                .font(.caption2.weight(.semibold))
                            Text("和 \(stat.formatted(stat.sum))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(Color.accentColor)
                            Text("均 \(stat.formatted(stat.average))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Text("中位 \(stat.formatted(stat.median))")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.primary.opacity(0.05), in: Capsule())
                        .help("最小: \(stat.formatted(stat.min)) · 最大: \(stat.formatted(stat.max)) · 中位数: \(stat.formatted(stat.median)) · 有效数值: \(stat.numericCount)")
                    }
                }
            }
        }
    }

    // MARK: 交互辅助

    private func toggleSort(columnIndex: Int) {
        if let current = sortState, current.columnIndex == columnIndex {
            if current.direction == .ascending {
                sortState = InteractiveCSVTableModel.SortState(columnIndex: columnIndex, direction: .descending)
            } else {
                sortState = nil
            }
        } else {
            sortState = InteractiveCSVTableModel.SortState(columnIndex: columnIndex, direction: .ascending)
        }
    }

    #if os(macOS)
    private func exportBOMCSV(rows currentRows: [[String]]) {
        let data = model.exportCSVData(rows: currentRows, includeBOM: true)
        let stem = InteractiveChartExporter.sanitizedExportStem(model.title ?? "kown-table")
        let fileName = "\(stem).csv"
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if panel.runModal() == .OK, let url = panel.url {
            try? data.write(to: url, options: .atomic)
            showFeedback("已导出 UTF-8 BOM CSV")
        }
    }
    #endif

    private func showFeedback(_ message: String) {
        feedbackMessage = message
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_200_000_000)
            if feedbackMessage == message {
                feedbackMessage = nil
            }
        }
    }
}
