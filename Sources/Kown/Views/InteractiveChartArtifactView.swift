import Charts
import CoreGraphics
import Foundation
import ImageIO
import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 离线原生交互图表模型与多方言容错解析器

/// 离线原生 Swift Charts 图表规范模型。
/// 兼容模型输出的常见 ```chart / ```echarts / ```chart-json / Chart.js / Vega-like JSON，
/// 支持 `bar` / `line` / `area` / `pie` / `scatter` 五类图表及多系列数据。
struct InteractiveChartSpec: Equatable, Hashable, Sendable {
    enum ChartKind: String, CaseIterable, Codable, Hashable, Sendable, Identifiable {
        case bar
        case line
        case area
        case pie
        case scatter

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .bar: return "柱状图"
            case .line: return "折线图"
            case .area: return "面积图"
            case .pie: return "饼图"
            case .scatter: return "散点图"
            }
        }

        var symbol: String {
            switch self {
            case .bar: return "chart.bar.fill"
            case .line: return "chart.xyaxis.line"
            case .area: return "chart.line.uptrend.xyaxis"
            case .pie: return "chart.pie.fill"
            case .scatter: return "chart.dots.scatter"
            }
        }

        /// 宽容解析常见图表类型别名（ECharts / Chart.js / Vega / 自定义）。
        static func parse(_ raw: String?) -> ChartKind? {
            guard let raw else { return nil }
            let normalized = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .lowercased()
                .replacingOccurrences(of: "-", with: "_")
                .replacingOccurrences(of: " ", with: "_")
            switch normalized {
            case "bar", "column", "histogram", "bar_chart", "horizontal_bar", "stacked_bar":
                return .bar
            case "line", "spline", "curve", "line_chart", "smooth_line":
                return .line
            case "area", "area_chart", "stacked_area", "filled_line":
                return .area
            case "pie", "donut", "doughnut", "ring", "pie_chart", "rose":
                return .pie
            case "scatter", "bubble", "point", "dot", "scatter_plot", "effectscatter":
                return .scatter
            default:
                return nil
            }
        }
    }

    struct DataPoint: Identifiable, Equatable, Hashable, Sendable {
        let id: Int
        let label: String
        /// 散点图等数值横轴坐标（nil 时回退为顺序索引或类别轴）。
        let xNumeric: Double?
        let value: Double
        let series: String
        /// 可选气泡半径权重（散点图支持 `[x, y, size]`）。
        let size: Double?

        init(
            id: Int,
            label: String,
            xNumeric: Double? = nil,
            value: Double,
            series: String = "默认",
            size: Double? = nil
        ) {
            self.id = id
            self.label = label
            self.xNumeric = xNumeric
            self.value = value
            self.series = series
            self.size = size
        }
    }

    let title: String?
    let subtitle: String?
    let xAxisLabel: String?
    let yAxisLabel: String?
    let chartKind: ChartKind
    let points: [DataPoint]

    /// 按出现顺序去重后的系列名列表。
    var seriesNames: [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for pt in points where seen.insert(pt.series).inserted {
            ordered.append(pt.series)
        }
        return ordered
    }

    /// 按出现顺序去重后的类别标签列表。
    var uniqueLabels: [String] {
        var seen: Set<String> = []
        var ordered: [String] = []
        for pt in points where seen.insert(pt.label).inserted {
            ordered.append(pt.label)
        }
        return ordered
    }

    var isMultiSeries: Bool { seriesNames.count > 1 }
    var totalValue: Double { points.reduce(0) { $0 + $1.value } }
    var minValue: Double { points.map(\.value).min() ?? 0 }
    var maxValue: Double { points.map(\.value).max() ?? 0 }
    var averageValue: Double { points.isEmpty ? 0 : totalValue / Double(points.count) }
    var hasNumericXAxis: Bool { !points.isEmpty && points.allSatisfy { $0.xNumeric != nil } }

    /// 按类别标签查回该位置的所有系列数据点（十字准星联动用）。
    func points(forLabel label: String) -> [DataPoint] {
        points.filter { $0.label == label }
    }

    /// 散点图场景下查找距离指定数值坐标最近的数据点。
    func nearestPoint(x: Double, y: Double) -> DataPoint? {
        guard !points.isEmpty else { return nil }
        let xVals = points.enumerated().map { $1.xNumeric ?? Double($0) }
        let yVals = points.map(\.value)
        let xSpan = max((xVals.max() ?? 1) - (xVals.min() ?? 0), 1e-6)
        let ySpan = max((yVals.max() ?? 1) - (yVals.min() ?? 0), 1e-6)
        var best: DataPoint?
        var bestDist = Double.infinity
        for (idx, pt) in points.enumerated() {
            let px = pt.xNumeric ?? Double(idx)
            let dx = (px - x) / xSpan
            let dy = (pt.value - y) / ySpan
            let d = dx * dx + dy * dy
            if d < bestDist {
                bestDist = d
                best = pt
            }
        }
        return best
    }

    /// 从既有 `ChartJSONSpec`（`ArtifactBlock.swift`）无损桥接转换。
    init(from legacy: ChartJSONSpec) {
        self.title = legacy.title
        self.subtitle = nil
        self.xAxisLabel = nil
        self.yAxisLabel = nil
        switch legacy.chartType {
        case .bar: self.chartKind = .bar
        case .line: self.chartKind = .line
        case .pie: self.chartKind = .pie
        case .area: self.chartKind = .area
        case .scatter: self.chartKind = .scatter
        }
        self.points = legacy.points.map { pt in
            DataPoint(
                id: pt.id,
                label: pt.label,
                xNumeric: Double(pt.label),
                value: pt.value,
                series: pt.series?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                    ? pt.series!
                    : "默认",
                size: nil
            )
        }
    }

    init(
        title: String? = nil,
        subtitle: String? = nil,
        xAxisLabel: String? = nil,
        yAxisLabel: String? = nil,
        chartKind: ChartKind,
        points: [DataPoint]
    ) {
        self.title = title
        self.subtitle = subtitle
        self.xAxisLabel = xAxisLabel
        self.yAxisLabel = yAxisLabel
        self.chartKind = chartKind
        self.points = points
    }

    /// 转换为旧版 `ChartJSONSpec`（供向后兼容链路使用）。
    func toLegacyChartJSONSpec() -> ChartJSONSpec {
        let legacyType: ChartJSONSpec.ChartType
        switch chartKind {
        case .bar: legacyType = .bar
        case .line: legacyType = .line
        case .pie: legacyType = .pie
        case .area: legacyType = .area
        case .scatter: legacyType = .scatter
        }
        let multi = isMultiSeries
        return ChartJSONSpec(
            title: title,
            chartType: legacyType,
            points: points.map {
                ChartJSONSpec.DataPoint(
                    id: $0.id,
                    label: $0.label,
                    value: $0.value,
                    series: multi ? $0.series : nil
                )
            }
        )
    }

    // MARK: - 多方言容错 JSON 解析

    /// 尝试把 ECharts `option` / Chart.js / 简写 `chart` JSON 文本解析为 `InteractiveChartSpec`。
    /// 容忍 LLM 常见的注释 (`//`, `/* */`)、尾随逗号、`option = ...;` 前后缀与围栏残留。
    static func parse(_ rawSource: String) -> InteractiveChartSpec? {
        guard let root = decodeRootDictionary(from: rawSource) else { return nil }
        // 若外层被 `{"option": {...}}` 或 `{"spec": {...}}` 包了一层，自动解包。
        let effectiveRoot: [String: Any]
        if let unwrapped = (root["option"] as? [String: Any]) ?? (root["spec"] as? [String: Any]) {
            effectiveRoot = unwrapped
        } else {
            effectiveRoot = root
        }

        // 1. 解析标题 / 副标题（兼容字符串、ECharts `{text, subtext}`、Chart.js `options.plugins.title.text`）
        let (title, subtitle) = extractTitles(from: effectiveRoot)

        // 2. 提取坐标轴配置与类目列表
        let xAxisDict = firstAxisDict(effectiveRoot["xAxis"])
        let yAxisDict = firstAxisDict(effectiveRoot["yAxis"])
        let xAxisLabel = cleanString(xAxisDict?["name"]) ?? cleanString(effectiveRoot["xLabel"] ?? effectiveRoot["xAxisLabel"])
        let yAxisLabel = cleanString(yAxisDict?["name"]) ?? cleanString(effectiveRoot["yLabel"] ?? effectiveRoot["yAxisLabel"])

        let axisLabels: [Any] = (xAxisDict?["data"] as? [Any])
            ?? (yAxisDict?["data"] as? [Any])
            ?? (effectiveRoot["labels"] as? [Any])
            ?? (effectiveRoot["categories"] as? [Any])
            ?? []

        // 3. 推断默认图表类型
        let explicitTopKind = ChartKind.parse(
            cleanString(effectiveRoot["type"])
                ?? cleanString(effectiveRoot["chartType"])
                ?? cleanString(effectiveRoot["chart"])
                ?? cleanString(effectiveRoot["kind"])
        )

        var resolvedKind: ChartKind? = explicitTopKind
        var points: [DataPoint] = []

        // 4A. ECharts `series` 数组（支持对象数组或单对象）
        let seriesObjects: [[String: Any]]
        if let arr = effectiveRoot["series"] as? [[String: Any]] {
            seriesObjects = arr
        } else if let single = effectiveRoot["series"] as? [String: Any] {
            seriesObjects = [single]
        } else {
            seriesObjects = []
        }

        if !seriesObjects.isEmpty {
            for (sIdx, sObj) in seriesObjects.enumerated() {
                if let sKind = inferSeriesKind(sObj) {
                    if resolvedKind == nil || (resolvedKind == .line && sKind == .area) {
                        resolvedKind = sKind
                    }
                }
                let defaultSeriesName = seriesObjects.count > 1 ? "系列 \(sIdx + 1)" : "默认"
                let sName = cleanString(sObj["name"]) ?? defaultSeriesName
                if let dataArr = sObj["data"] as? [Any] {
                    appendSeriesEntries(
                        dataArr,
                        sharedLabels: axisLabels,
                        seriesName: sName,
                        hintKind: resolvedKind,
                        into: &points
                    )
                }
            }
        }

        // 4B. ECharts `dataset.source`（2D 表头数组或对象数组）
        if points.isEmpty, let datasetPoints = parseEChartsDataset(effectiveRoot, kind: &resolvedKind) {
            points = datasetPoints
        }

        // 4C. Chart.js 结构：`data: { labels: [...], datasets: [{ label, data: [...] }] }`
        if points.isEmpty, let dataDict = effectiveRoot["data"] as? [String: Any] {
            let labels = (dataDict["labels"] as? [Any]) ?? axisLabels
            if let datasets = dataDict["datasets"] as? [[String: Any]] {
                for (dIdx, ds) in datasets.enumerated() {
                    if let dsKind = inferSeriesKind(ds), resolvedKind == nil {
                        resolvedKind = dsKind
                    }
                    // Chart.js `fill: true` + `line` 升级为 `.area`
                    if (resolvedKind == .line || explicitTopKind == .line),
                       let fill = ds["fill"] as? Bool, fill {
                        resolvedKind = .area
                    }
                    let dName = cleanString(ds["label"]) ?? (datasets.count > 1 ? "系列 \(dIdx + 1)" : "默认")
                    if let values = ds["data"] as? [Any] {
                        appendSeriesEntries(
                            values,
                            sharedLabels: labels,
                            seriesName: dName,
                            hintKind: resolvedKind,
                            into: &points
                        )
                    }
                }
            }
        }

        // 4D. 对象数组：`data: [{ label/name/x, value/y/count, series? }]` 或 `points: [...]` 或 `values: [...]`
        if points.isEmpty {
            let rawArray = (effectiveRoot["data"] as? [Any])
                ?? (effectiveRoot["points"] as? [Any])
            if let rawArray {
                appendSeriesEntries(
                    rawArray,
                    sharedLabels: axisLabels,
                    seriesName: "默认",
                    hintKind: resolvedKind,
                    into: &points
                )
            }
        }

        // 4E. `labels: [...]` + `values: [...]`
        if points.isEmpty,
           let labels = effectiveRoot["labels"] as? [Any],
           let values = effectiveRoot["values"] as? [Any] {
            let count = min(labels.count, values.count)
            for i in 0..<count {
                guard let num = numericValue(values[i]) else { continue }
                let label = stringValue(labels[i]) ?? "#\(i + 1)"
                points.append(DataPoint(
                    id: points.count,
                    label: label,
                    xNumeric: numericValue(labels[i]),
                    value: num,
                    series: "默认"
                ))
            }
        }

        guard !points.isEmpty else { return nil }
        let finalKind = resolvedKind ?? (points.allSatisfy({ $0.xNumeric != nil }) && axisLabels.isEmpty ? .scatter : .bar)
        return InteractiveChartSpec(
            title: title,
            subtitle: subtitle,
            xAxisLabel: xAxisLabel,
            yAxisLabel: yAxisLabel,
            chartKind: finalKind,
            points: points
        )
    }

    /// 供 `json` 围栏块二次判别：只有在具备显式图表/ECharts 特征键时才认定为图表 JSON，避免误判普通配置文件。
    static func looksLikeChartJSON(_ rawSource: String) -> Bool {
        guard let root = decodeRootDictionary(from: rawSource) else { return false }
        let obj = (root["option"] as? [String: Any]) ?? (root["spec"] as? [String: Any]) ?? root
        let hasExplicitType = ChartKind.parse(cleanString(obj["type"])) != nil
            || obj["chartType"] != nil
            || obj["chart"] != nil
        let hasEChartsStructure = (obj["series"] != nil) && (obj["xAxis"] != nil || obj["yAxis"] != nil || obj["tooltip"] != nil || obj["legend"] != nil || obj["dataset"] != nil || seriesHasChartType(obj["series"]))
        let hasChartJSStructure = (obj["data"] as? [String: Any])?["datasets"] != nil
        guard hasExplicitType || hasEChartsStructure || hasChartJSStructure else { return false }
        return parse(rawSource) != nil
    }

    // MARK: - 内部解析辅助

    private static func seriesHasChartType(_ rawSeries: Any?) -> Bool {
        if let arr = rawSeries as? [[String: Any]] {
            return arr.contains { inferSeriesKind($0) != nil }
        }
        if let dict = rawSeries as? [String: Any] {
            return inferSeriesKind(dict) != nil
        }
        return false
    }

    private static func inferSeriesKind(_ dict: [String: Any]) -> ChartKind? {
        guard let base = ChartKind.parse(cleanString(dict["type"])) else { return nil }
        if base == .line {
            if dict["areaStyle"] != nil { return .area }
            if let fill = dict["fill"] as? Bool, fill { return .area }
        }
        return base
    }

    private static func extractTitles(from root: [String: Any]) -> (String?, String?) {
        if let titleStr = cleanString(root["title"]) {
            return (titleStr, cleanString(root["subtitle"]))
        }
        if let titleObj = root["title"] as? [String: Any] {
            return (cleanString(titleObj["text"]) ?? cleanString(titleObj["title"]),
                    cleanString(titleObj["subtext"]) ?? cleanString(titleObj["subtitle"]))
        }
        if let titleArr = root["title"] as? [[String: Any]], let first = titleArr.first {
            return (cleanString(first["text"]), cleanString(first["subtext"]))
        }
        if let options = root["options"] as? [String: Any],
           let plugins = options["plugins"] as? [String: Any],
           let titleObj = plugins["title"] as? [String: Any] {
            return (cleanString(titleObj["text"]), cleanString(titleObj["subtitle"]))
        }
        return (nil, cleanString(root["subtitle"]))
    }

    private static func firstAxisDict(_ raw: Any?) -> [String: Any]? {
        if let dict = raw as? [String: Any] { return dict }
        if let arr = raw as? [[String: Any]] { return arr.first }
        return nil
    }

    private static func appendSeriesEntries(
        _ entries: [Any],
        sharedLabels: [Any],
        seriesName: String,
        hintKind: ChartKind?,
        into points: inout [DataPoint]
    ) {
        for (idx, entry) in entries.enumerated() {
            // 形态 1：纯数字 `120`
            if let num = numericValue(entry) {
                let rawLabel = idx < sharedLabels.count ? sharedLabels[idx] : nil
                let label = stringValue(rawLabel) ?? "#\(idx + 1)"
                points.append(DataPoint(
                    id: points.count,
                    label: label,
                    xNumeric: numericValue(rawLabel),
                    value: num,
                    series: seriesName
                ))
                continue
            }

            // 形态 2：二元/三元坐标数组 `[x, y]` 或 `[x, y, size]` 或 `["Q1", 120]`
            if let tuple = entry as? [Any], tuple.count >= 2 {
                if let yVal = numericValue(tuple[1]) {
                    let xNum = numericValue(tuple[0])
                    let label: String
                    if let xNum {
                        label = formatCompactNumber(xNum)
                    } else {
                        label = stringValue(tuple[0]) ?? "#\(idx + 1)"
                    }
                    let sizeVal = tuple.count >= 3 ? numericValue(tuple[2]) : nil
                    points.append(DataPoint(
                        id: points.count,
                        label: label,
                        xNumeric: xNum,
                        value: yVal,
                        series: seriesName,
                        size: sizeVal
                    ))
                    continue
                }
            }

            // 形态 3：对象 `{"label"/"name"/"x"/"category", "value"/"y"/"count"/"amount", "series"?, "size"/"r"?}`
            if let obj = entry as? [String: Any] {
                // ECharts 对象里 `value` 可能是 `[x, y]`
                if let valTuple = obj["value"] as? [Any], valTuple.count >= 2, let yVal = numericValue(valTuple[1]) {
                    let xNum = numericValue(valTuple[0])
                    let label = cleanString(obj["name"] ?? obj["label"])
                        ?? (xNum.map(formatCompactNumber) ?? stringValue(valTuple[0]) ?? "#\(idx + 1)")
                    let itemSeries = cleanString(obj["series"] ?? obj["group"]) ?? seriesName
                    let sizeVal = (valTuple.count >= 3 ? numericValue(valTuple[2]) : nil) ?? numericValue(obj["size"] ?? obj["r"])
                    points.append(DataPoint(
                        id: points.count,
                        label: label,
                        xNumeric: xNum,
                        value: yVal,
                        series: itemSeries,
                        size: sizeVal
                    ))
                    continue
                }

                guard let yVal = numericValue(obj["value"] ?? obj["y"] ?? obj["count"] ?? obj["amount"] ?? obj["score"]) else {
                    continue
                }
                let rawX = obj["x"]
                let xNum = numericValue(rawX)
                let fallbackLabel = idx < sharedLabels.count ? stringValue(sharedLabels[idx]) : nil
                let label = cleanString(obj["label"] ?? obj["name"] ?? obj["category"] ?? obj["date"] ?? obj["month"])
                    ?? (rawX.flatMap(stringValue))
                    ?? fallbackLabel
                    ?? "#\(idx + 1)"
                let itemSeries = cleanString(obj["series"] ?? obj["group"] ?? obj["categorySeries"]) ?? seriesName
                let sizeVal = numericValue(obj["size"] ?? obj["r"] ?? obj["radius"])
                points.append(DataPoint(
                    id: points.count,
                    label: label,
                    xNumeric: xNum ?? (hintKind == .scatter ? numericValue(obj["label"]) : nil),
                    value: yVal,
                    series: itemSeries,
                    size: sizeVal
                ))
            }
        }
    }

    private static func parseEChartsDataset(_ root: [String: Any], kind: inout ChartKind?) -> [DataPoint]? {
        let datasetDict: [String: Any]?
        if let d = root["dataset"] as? [String: Any] {
            datasetDict = d
        } else if let arr = root["dataset"] as? [[String: Any]] {
            datasetDict = arr.first
        } else {
            datasetDict = nil
        }
        guard let source = datasetDict?["source"] as? [Any], !source.isEmpty else { return nil }

        var points: [DataPoint] = []
        // 形态 A: 2D 表头数组 `[["product", "2024", "2025"], ["A", 43, 85], ...]`
        if let table = source as? [[Any]], table.count >= 2 {
            let headers = table[0].enumerated().map { stringValue($1) ?? "列\($0 + 1)" }
            guard headers.count >= 2 else { return nil }
            for row in table.dropFirst() {
                guard let label = row.first.flatMap(stringValue) else { continue }
                for colIdx in 1..<min(row.count, headers.count) {
                    guard let num = numericValue(row[colIdx]) else { continue }
                    let sName = headers.count > 2 ? headers[colIdx] : "默认"
                    points.append(DataPoint(
                        id: points.count,
                        label: label,
                        xNumeric: numericValue(row.first),
                        value: num,
                        series: sName
                    ))
                }
            }
        }
        // 形态 B: 对象数组 `[{"product":"A","2024":43,"2025":85}]`
        else if let rows = source as? [[String: Any]], let first = rows.first {
            let dims = (datasetDict?["dimensions"] as? [String]) ?? Array(first.keys).sorted()
            guard dims.count >= 2 else { return nil }
            let labelKey = dims.first(where: { numericValue(first[$0]) == nil }) ?? dims[0]
            let valueKeys = dims.filter { $0 != labelKey }
            for (rIdx, row) in rows.enumerated() {
                let label = stringValue(row[labelKey]) ?? "#\(rIdx + 1)"
                for vKey in valueKeys {
                    guard let num = numericValue(row[vKey]) else { continue }
                    let sName = valueKeys.count > 1 ? vKey : "默认"
                    points.append(DataPoint(
                        id: points.count,
                        label: label,
                        xNumeric: numericValue(row[labelKey]),
                        value: num,
                        series: sName
                    ))
                }
            }
        }

        if !points.isEmpty && kind == nil {
            kind = .bar
        }
        return points.isEmpty ? nil : points
    }

    /// 预处理常见 LLM 脏 JSON（去围栏、`option = ...;`、JS 注释、尾随逗号）并解码为顶层字典。
    static func decodeRootDictionary(from raw: String) -> [String: Any]? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }

        // 剥离误传入的 Markdown 代码围栏
        if text.hasPrefix("```") || text.hasPrefix("~~~") {
            let lines = text.components(separatedBy: .newlines)
            if lines.count >= 3 {
                let body = lines.dropFirst().dropLast(lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true || lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("~~~") == true ? 1 : 0)
                text = body.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // 剥离常见 JS 变量声明前缀（如 `const option = { ... };`）
        if let braceIdx = text.firstIndex(of: "{"), braceIdx != text.startIndex {
            let prefix = text[..<braceIdx].trimmingCharacters(in: .whitespacesAndNewlines)
            if prefix.hasSuffix("=") || prefix.lowercased().contains("option") {
                text = String(text[braceIdx...])
            }
        }
        if text.hasSuffix(";") {
            text = String(text.dropLast()).trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 先尝试原样解析（最快路径）
        if let data = text.data(using: .utf8),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return obj
        }

        // 容错清洗：移除字符串外的 // 和 /* */ 注释 + 尾随逗号
        let sanitized = sanitizeJSONLikeText(text)
        guard let data = sanitized.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        return obj
    }

    /// 在不破坏字符串字面量的前提下，去掉 JS 注释、转换单引号字符串、为未加引号的 JS 对象键补双引号，并去掉尾随逗号。
    static func sanitizeJSONLikeText(_ input: String) -> String {
        let chars = Array(input)
        var noComments: [Character] = []
        noComments.reserveCapacity(chars.count)
        var i = 0
        var inDoubleString = false
        var inSingleString = false
        var escapeNext = false

        while i < chars.count {
            let ch = chars[i]
            if inDoubleString {
                noComments.append(ch)
                if escapeNext {
                    escapeNext = false
                } else if ch == "\\" {
                    escapeNext = true
                } else if ch == "\"" {
                    inDoubleString = false
                }
                i += 1
                continue
            }
            if inSingleString {
                if escapeNext {
                    escapeNext = false
                    if ch == "'" {
                        noComments.append("'")
                    } else {
                        noComments.append("\\")
                        noComments.append(ch)
                    }
                } else if ch == "\\" {
                    escapeNext = true
                } else if ch == "'" {
                    noComments.append("\"")
                    inSingleString = false
                } else if ch == "\"" {
                    noComments.append("\\")
                    noComments.append("\"")
                } else {
                    noComments.append(ch)
                }
                i += 1
                continue
            }

            if ch == "\"" {
                inDoubleString = true
                noComments.append(ch)
                i += 1
                continue
            }
            if ch == "'" {
                inSingleString = true
                noComments.append("\"")
                i += 1
                continue
            }

            if ch == "/", i + 1 < chars.count {
                let next = chars[i + 1]
                if next == "/" {
                    i += 2
                    while i < chars.count && chars[i] != "\n" { i += 1 }
                    continue
                } else if next == "*" {
                    i += 2
                    while i + 1 < chars.count && !(chars[i] == "*" && chars[i + 1] == "/") { i += 1 }
                    i = min(i + 2, chars.count)
                    continue
                }
            }

            noComments.append(ch)
            i += 1
        }

        // 第二遍：为 `{ key:` / `, key:` 形式的未加引号 JS 对象键补双引号，并剔除尾随逗号
        var cleaned: [Character] = []
        cleaned.reserveCapacity(noComments.count + 32)
        var inString = false
        escapeNext = false
        var expectKey = false
        var j = 0
        while j < noComments.count {
            let ch = noComments[j]
            if inString {
                cleaned.append(ch)
                if escapeNext {
                    escapeNext = false
                } else if ch == "\\" {
                    escapeNext = true
                } else if ch == "\"" {
                    inString = false
                }
                j += 1
                continue
            }
            if ch == "\"" {
                inString = true
                expectKey = false
                cleaned.append(ch)
                j += 1
                continue
            }
            if ch == "{" {
                expectKey = true
                cleaned.append(ch)
                j += 1
                continue
            }
            if ch == "," {
                var lookahead = j + 1
                while lookahead < noComments.count && noComments[lookahead].isWhitespace {
                    lookahead += 1
                }
                if lookahead < noComments.count && (noComments[lookahead] == "}" || noComments[lookahead] == "]") {
                    j += 1
                    continue
                }
                expectKey = true
                cleaned.append(ch)
                j += 1
                continue
            }
            if ch.isWhitespace {
                cleaned.append(ch)
                j += 1
                continue
            }
            if expectKey && (ch.isLetter || ch == "_" || ch == "$") {
                var end = j
                while end < noComments.count {
                    let c = noComments[end]
                    if c.isLetter || c.isNumber || c == "_" || c == "$" || c == "-" {
                        end += 1
                    } else {
                        break
                    }
                }
                var colonLook = end
                while colonLook < noComments.count && noComments[colonLook].isWhitespace {
                    colonLook += 1
                }
                if colonLook < noComments.count && noComments[colonLook] == ":" {
                    cleaned.append("\"")
                    cleaned.append(contentsOf: noComments[j..<end])
                    cleaned.append("\"")
                    expectKey = false
                    j = end
                    continue
                }
            }
            expectKey = false
            cleaned.append(ch)
            j += 1
        }
        return String(cleaned)
    }

    private static func numericValue(_ value: Any?) -> Double? {
        guard let value else { return nil }
        if let d = value as? Double { return d.isFinite ? d : nil }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = value as? String {
            if let parsed = InteractiveCSVTableModel.parseNumericCell(s) {
                return parsed.value
            }
            let cleaned = s
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: ",", with: "")
                .replacingOccurrences(of: "%", with: "")
            if let d = Double(cleaned), d.isFinite { return d }
        }
        return nil
    }

    private static func stringValue(_ value: Any?) -> String? {
        guard let value, !(value is NSNull) else { return nil }
        if let s = value as? String {
            let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : trimmed
        }
        if let n = value as? NSNumber {
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            return formatCompactNumber(n.doubleValue)
        }
        let desc = String(describing: value).trimmingCharacters(in: .whitespacesAndNewlines)
        return desc.isEmpty ? nil : desc
    }

    private static func cleanString(_ value: Any?) -> String? {
        guard let s = value as? String else { return nil }
        let trimmed = s.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    static func formatCompactNumber(_ value: Double) -> String {
        if !value.isFinite { return "0" }
        if abs(value.rounded() - value) < 1e-6 && abs(value) < 1e12 {
            return String(format: "%.0f", value)
        }
        if abs(value) >= 1000 {
            return String(format: "%.1f", value)
        }
        return String(format: "%.2f", value)
    }
}

// MARK: - 高清 PNG 离屏导出器（SwiftUI ImageRenderer + ImageIO 跨平台）

@MainActor
enum InteractiveChartExporter {
    /// 将 `InteractiveChartSpec` 离屏渲染为高清 PNG 字节数据（默认 2x Retina）。
    static func renderPNGData(
        for spec: InteractiveChartSpec,
        overrideKind: InteractiveChartSpec.ChartKind? = nil,
        width: CGFloat = 760,
        height: CGFloat = 460,
        scale: CGFloat = 2.0,
        darkMode: Bool = false
    ) -> Data? {
        let effectiveSpec = overrideKind.map {
            InteractiveChartSpec(
                title: spec.title,
                subtitle: spec.subtitle,
                xAxisLabel: spec.xAxisLabel,
                yAxisLabel: spec.yAxisLabel,
                chartKind: $0,
                points: spec.points
            )
        } ?? spec

        let exportView = InteractiveChartSnapshotCard(spec: effectiveSpec, darkMode: darkMode)
            .frame(width: width, height: height)
            .environment(\.colorScheme, darkMode ? .dark : .light)

        let renderer = ImageRenderer(content: exportView)
        renderer.scale = max(1.0, min(scale, 3.0))
        guard let cgImage = renderer.cgImage else { return nil }
        return encodePNG(cgImage)
    }

    /// 跨平台把 `CGImage` 编码为标准 PNG `Data`（ImageIO 零 AppKit/UIKit 分叉）。
    nonisolated static func encodePNG(_ cgImage: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            out,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// 复制图表高清 PNG 到系统剪贴板。
    @discardableResult
    static func copyPNGToClipboard(
        for spec: InteractiveChartSpec,
        overrideKind: InteractiveChartSpec.ChartKind? = nil,
        darkMode: Bool = false
    ) -> Bool {
        guard let pngData = renderPNGData(for: spec, overrideKind: overrideKind, darkMode: darkMode) else {
            return false
        }
        #if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(pngData, forType: .png)
        if let nsImg = NSImage(data: pngData), let tiff = nsImg.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        return pb.writeObjects([item])
        #else
        guard let img = UIImage(data: pngData) else { return false }
        UIPasteboard.general.image = img
        return true
        #endif
    }

    /// 导出高清 PNG 文件：macOS 弹出 `NSSavePanel`，iOS 写入临时文件并返回路径供系统分享。
    @discardableResult
    static func savePNG(
        for spec: InteractiveChartSpec,
        overrideKind: InteractiveChartSpec.ChartKind? = nil,
        darkMode: Bool = false
    ) -> URL? {
        guard let pngData = renderPNGData(for: spec, overrideKind: overrideKind, darkMode: darkMode) else {
            return nil
        }
        let baseName = sanitizedExportStem(spec.title ?? "kown-chart")
        let fileName = "\(baseName).png"
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if panel.runModal() == .OK, let url = panel.url {
            try? pngData.write(to: url, options: .atomic)
            return url
        }
        return nil
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? pngData.write(to: url, options: .atomic)
        return url
        #endif
    }

    nonisolated static func sanitizedExportStem(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let mapped = trimmed.map { ch -> Character in
            if ch.isLetter || ch.isNumber || ch == "-" || ch == "_" { return ch }
            return "-"
        }
        let collapsed = String(mapped)
            .split(separator: "-", omittingEmptySubsequences: true)
            .joined(separator: "-")
        return collapsed.isEmpty ? "kown-chart" : String(collapsed.prefix(48))
    }
}

// MARK: - 离屏导出用静态快照画布（不含滚动/悬浮手势）

private struct InteractiveChartSnapshotCard: View {
    let spec: InteractiveChartSpec
    let darkMode: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(spec.title ?? "数据图表")
                        .font(.headline.weight(.semibold))
                    if let sub = spec.subtitle, !sub.isEmpty {
                        Text(sub)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                Text(spec.chartKind.displayName)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.07), in: Capsule())
            }

            InteractiveChartPlotView(
                spec: spec,
                activeKind: spec.chartKind,
                hoveredLabel: nil,
                hoveredPoint: nil
            )
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            HStack(spacing: 14) {
                Text("数据点: \(spec.points.count)")
                Text("合计: \(InteractiveChartSpec.formatCompactNumber(spec.totalValue))")
                Text("均值: \(InteractiveChartSpec.formatCompactNumber(spec.averageValue))")
                Spacer()
                Text("Kown Native Charts")
                    .foregroundStyle(.tertiary)
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
        .padding(18)
        .background(darkMode ? Color(red: 0.11, green: 0.11, blue: 0.12) : Color.white)
    }
}

// MARK: - 原生 Swift Charts 核心绘制层（零 WebView）

private struct InteractiveChartPlotView: View {
    let spec: InteractiveChartSpec
    let activeKind: InteractiveChartSpec.ChartKind
    let hoveredLabel: String?
    let hoveredPoint: InteractiveChartSpec.DataPoint?

    var body: some View {
        switch activeKind {
        case .bar:
            barChart
        case .line:
            lineChart
        case .area:
            areaChart
        case .pie:
            pieChart
        case .scatter:
            scatterChart
        }
    }

    private var barChart: some View {
        Chart {
            ForEach(spec.points) { pt in
                if spec.isMultiSeries {
                    BarMark(
                        x: .value(spec.xAxisLabel ?? "类别", pt.label),
                        y: .value(spec.yAxisLabel ?? "数值", pt.value)
                    )
                    .foregroundStyle(by: .value("系列", pt.series))
                    .position(by: .value("系列", pt.series))
                    .cornerRadius(4)
                } else {
                    BarMark(
                        x: .value(spec.xAxisLabel ?? "类别", pt.label),
                        y: .value(spec.yAxisLabel ?? "数值", pt.value)
                    )
                    .foregroundStyle(
                        hoveredLabel == pt.label
                            ? Color.accentColor
                            : Color.accentColor.opacity(hoveredLabel == nil ? 0.85 : 0.45)
                    )
                    .cornerRadius(4)
                }
            }
            if let hoveredLabel {
                RuleMark(x: .value("选中", hoveredLabel))
                    .foregroundStyle(Color.primary.opacity(0.32))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .chartLegend(spec.isMultiSeries ? .visible : .hidden)
        .chartYAxis {
            AxisMarks(position: .leading)
        }
    }

    private var lineChart: some View {
        Chart {
            ForEach(spec.points) { pt in
                LineMark(
                    x: .value(spec.xAxisLabel ?? "类别", pt.label),
                    y: .value(spec.yAxisLabel ?? "数值", pt.value)
                )
                .foregroundStyle(by: .value("系列", pt.series))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 2.2))

                PointMark(
                    x: .value(spec.xAxisLabel ?? "类别", pt.label),
                    y: .value(spec.yAxisLabel ?? "数值", pt.value)
                )
                .foregroundStyle(by: .value("系列", pt.series))
                .symbolSize(hoveredLabel == pt.label ? 72 : 30)
            }
            if let hoveredLabel {
                RuleMark(x: .value("选中", hoveredLabel))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .chartLegend(spec.isMultiSeries ? .visible : .hidden)
        .chartYAxis {
            AxisMarks(position: .leading)
        }
    }

    private var areaChart: some View {
        Chart {
            ForEach(spec.points) { pt in
                AreaMark(
                    x: .value(spec.xAxisLabel ?? "类别", pt.label),
                    y: .value(spec.yAxisLabel ?? "数值", pt.value)
                )
                .foregroundStyle(by: .value("系列", pt.series))
                .opacity(0.24)
                .interpolationMethod(.catmullRom)

                LineMark(
                    x: .value(spec.xAxisLabel ?? "类别", pt.label),
                    y: .value(spec.yAxisLabel ?? "数值", pt.value)
                )
                .foregroundStyle(by: .value("系列", pt.series))
                .interpolationMethod(.catmullRom)
                .lineStyle(StrokeStyle(lineWidth: 2))

                if hoveredLabel == pt.label {
                    PointMark(
                        x: .value(spec.xAxisLabel ?? "类别", pt.label),
                        y: .value(spec.yAxisLabel ?? "数值", pt.value)
                    )
                    .foregroundStyle(by: .value("系列", pt.series))
                    .symbolSize(72)
                }
            }
            if let hoveredLabel {
                RuleMark(x: .value("选中", hoveredLabel))
                    .foregroundStyle(Color.primary.opacity(0.35))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .chartLegend(spec.isMultiSeries ? .visible : .hidden)
        .chartYAxis {
            AxisMarks(position: .leading)
        }
    }

    private var pieChart: some View {
        let positivePoints = spec.points.filter { $0.value > 0 }
        let total = positivePoints.reduce(0.0) { $0 + $1.value }
        let activePt = hoveredPoint ?? (hoveredLabel.flatMap { lbl in positivePoints.first(where: { $0.label == lbl }) })

        return ZStack {
            if positivePoints.isEmpty {
                VStack(spacing: 6) {
                    Image(systemName: "chart.pie")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("饼图需要至少一个大于 0 的数值")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Text("可切换为柱状图或折线图查看负数与零值数据")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                Chart(positivePoints) { pt in
                    SectorMark(
                        angle: .value("数值", pt.value),
                        innerRadius: .ratio(0.46),
                        outerRadius: activePt?.id == pt.id ? .ratio(1.0) : .ratio(0.92),
                        angularInset: 1.5
                    )
                    .cornerRadius(4)
                    .foregroundStyle(by: .value("类别", pt.label))
                    .opacity(activePt == nil || activePt?.id == pt.id ? 1.0 : 0.55)
                }
                .chartLegend(position: .trailing, alignment: .center)

                VStack(spacing: 2) {
                    if let pt = activePt {
                        let pct = total > 0 ? (pt.value / total) * 100 : 0
                        Text(pt.label)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                        Text(InteractiveChartSpec.formatCompactNumber(pt.value))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                        Text(String(format: "%.1f%%", pct))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("总计")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        Text(InteractiveChartSpec.formatCompactNumber(total))
                            .font(.subheadline.weight(.bold).monospacedDigit())
                    }
                }
                .allowsHitTesting(false)
            }
        }
    }

    private var scatterChart: some View {
        Chart {
            ForEach(Array(spec.points.enumerated()), id: \.element.id) { idx, pt in
                let xVal = pt.xNumeric ?? Double(idx)
                PointMark(
                    x: .value(spec.xAxisLabel ?? "X", xVal),
                    y: .value(spec.yAxisLabel ?? "Y", pt.value)
                )
                .foregroundStyle(by: .value("系列", pt.series))
                .symbolSize(scatterSymbolSize(for: pt, isSelected: hoveredPoint?.id == pt.id))
            }
            if let pt = hoveredPoint {
                let xVal = pt.xNumeric ?? Double(spec.points.firstIndex(where: { $0.id == pt.id }) ?? 0)
                RuleMark(x: .value("X", xVal))
                    .foregroundStyle(Color.primary.opacity(0.32))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                RuleMark(y: .value("Y", pt.value))
                    .foregroundStyle(Color.primary.opacity(0.32))
                    .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
            }
        }
        .chartLegend(spec.isMultiSeries ? .visible : .hidden)
        .chartYAxis {
            AxisMarks(position: .leading)
        }
    }

    private func scatterSymbolSize(for pt: InteractiveChartSpec.DataPoint, isSelected: Bool) -> CGFloat {
        let base: CGFloat
        if let s = pt.size, s > 0 {
            base = max(24, min(CGFloat(s) * 4, 240))
        } else {
            base = 56
        }
        return isSelected ? base * 1.45 : base
    }
}

// MARK: - 离线原生交互式图表画布视图

/// 离线原生交互图表视图：
/// - 零 WebView 开销，基于 Swift Charts 渲染 `bar` / `line` / `area` / `pie` / `scatter`；
/// - 支持鼠标悬浮（macOS / iPad 指针）与触控拖拽十字准星数值提示；
/// - 支持运行时切换图表形态，一键导出高清 PNG 或复制到剪贴板。
struct InteractiveChartArtifactView: View {
    let spec: InteractiveChartSpec

    @Environment(\.colorScheme) private var colorScheme
    @State private var activeKind: InteractiveChartSpec.ChartKind
    @State private var hoveredLabel: String?
    @State private var hoveredPoint: InteractiveChartSpec.DataPoint?
    @State private var exportNotice: String?
    #if os(iOS)
    @State private var exportedShareURL: URL?
    #endif

    init(spec: InteractiveChartSpec) {
        self.spec = spec
        self._activeKind = State(initialValue: spec.chartKind)
    }

    init?(source: String) {
        guard let parsed = InteractiveChartSpec.parse(source) else { return nil }
        self.init(spec: parsed)
    }

    init(legacySpec: ChartJSONSpec) {
        self.init(spec: InteractiveChartSpec(from: legacySpec))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerBar
            crosshairBanner
            chartStage
                .frame(minHeight: 240, maxHeight: 360)
            footerStatsBar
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
        .onChange(of: spec) { _, newSpec in
            activeKind = newSpec.chartKind
            hoveredLabel = nil
            hoveredPoint = nil
        }
    }

    // MARK: 顶栏（ViewThatFits 双行自适应，外屏 306pt / 半屏 411pt 标题零截断）

    private var headerBar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                chartTitleBlock
                Spacer(minLength: 6)
                chartActionControls
            }
            VStack(alignment: .leading, spacing: 8) {
                chartTitleBlock
                HStack(spacing: 8) {
                    chartActionControls
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private var chartTitleBlock: some View {
        HStack(spacing: 8) {
            Image(systemName: activeKind.symbol)
                .foregroundStyle(Color.accentColor)
            VStack(alignment: .leading, spacing: 1) {
                Text(spec.title ?? "交互图表")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                if let sub = spec.subtitle, !sub.isEmpty {
                    Text(sub)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
    }

    @ViewBuilder
    private var chartActionControls: some View {
        let side = iPhoneDuoChromeMetrics.findControlButtonSide
        Picker("图表类型", selection: $activeKind) {
            ForEach(InteractiveChartSpec.ChartKind.allCases) { kind in
                Label(kind.displayName, systemImage: kind.symbol).tag(kind)
            }
        }
        .pickerStyle(.menu)
        .labelsHidden()
        .fixedSize()
        .frame(minHeight: side)
        .help("切换图表类型")

        Button {
            let ok = InteractiveChartExporter.copyPNGToClipboard(
                for: spec,
                overrideKind: activeKind,
                darkMode: colorScheme == .dark
            )
            showNotice(ok ? "已复制高清 PNG" : "复制失败")
        } label: {
            Image(systemName: "doc.on.doc")
                .font(.caption.weight(.semibold))
                .frame(minWidth: side, minHeight: side)
                .background(Color.platformControlBackground.opacity(0.85), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("复制高清 PNG 到剪贴板")
        .help("复制高清 PNG 到剪贴板")

        Button {
            let url = InteractiveChartExporter.savePNG(
                for: spec,
                overrideKind: activeKind,
                darkMode: colorScheme == .dark
            )
            #if os(iOS)
            exportedShareURL = url
            #endif
            showNotice(url != nil ? "已导出 PNG" : nil)
        } label: {
            Label("导出 PNG", systemImage: "square.and.arrow.up")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: side)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: false)
        .help("一键导出高清 PNG 图片")
    }

    // MARK: 十字准星悬浮读数条

    @ViewBuilder
    private var crosshairBanner: some View {
        if let notice = exportNotice {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(notice)
                    .font(.caption.weight(.medium))
                Spacer()
                #if os(iOS)
                if let url = exportedShareURL {
                    ShareLink(item: url) {
                        Label("分享", systemImage: "square.and.arrow.up")
                            .font(.caption2.weight(.semibold))
                    }
                }
                #endif
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else if let pt = hoveredPoint {
            HStack(spacing: 10) {
                Image(systemName: "scope")
                    .foregroundStyle(Color.accentColor)
                Text(pt.label)
                    .font(.caption.weight(.semibold))
                if spec.isMultiSeries {
                    Text(pt.series)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let xNum = pt.xNumeric, activeKind == .scatter {
                    Text("X: \(InteractiveChartSpec.formatCompactNumber(xNum))")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text("Y: \(InteractiveChartSpec.formatCompactNumber(pt.value))")
                    .font(.caption.weight(.bold).monospacedDigit())
                Spacer()
                Button {
                    hoveredPoint = nil
                    hoveredLabel = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除当前准星选中")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        } else if let lbl = hoveredLabel {
            let matches = spec.points(forLabel: lbl)
            HStack(spacing: 10) {
                Image(systemName: "scope")
                    .foregroundStyle(Color.accentColor)
                Text(lbl)
                    .font(.caption.weight(.semibold))
                ForEach(matches.prefix(4)) { pt in
                    HStack(spacing: 4) {
                        if spec.isMultiSeries {
                            Text("\(pt.series):")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Text(InteractiveChartSpec.formatCompactNumber(pt.value))
                            .font(.caption.weight(.bold).monospacedDigit())
                    }
                }
                if matches.count > 4 {
                    Text("+\(matches.count - 4)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    hoveredPoint = nil
                    hoveredLabel = nil
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除当前准星选中")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.thinMaterial, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    // MARK: 交互画布（鼠标悬浮 + 触控拖拽十字准星）

    private var chartStage: some View {
        InteractiveChartPlotView(
            spec: spec,
            activeKind: activeKind,
            hoveredLabel: hoveredLabel,
            hoveredPoint: hoveredPoint
        )
        .chartOverlay { proxy in
            GeometryReader { geo in
                Rectangle()
                    .fill(Color.clear)
                    .contentShape(Rectangle())
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let location):
                            updateCrosshair(at: location, proxy: proxy, geometry: geo)
                        case .ended:
                            hoveredLabel = nil
                            hoveredPoint = nil
                        }
                    }
                    // 轻点直接定位准星；拖拽需 ≥ 10pt 且水平位移主导才接管，
                    // 以 `.simultaneousGesture` 挂载不吞外层纵向 ScrollView 滚动与 Sheet 下拉关闭。
                    .onTapGesture { location in
                        updateCrosshair(at: location, proxy: proxy, geometry: geo)
                    }
                    .simultaneousGesture(
                        DragGesture(minimumDistance: ScrollFriendlyDragPolicy.minimumDistance)
                            .onChanged { value in
                                guard ScrollFriendlyDragPolicy.isHorizontallyDominant(value.translation) else { return }
                                updateCrosshair(at: value.location, proxy: proxy, geometry: geo)
                            }
                    )
            }
        }
    }

    private func updateCrosshair(at location: CGPoint, proxy: ChartProxy, geometry: GeometryProxy) {
        guard let plotFrame = proxy.plotFrame else { return }
        let origin = geometry[plotFrame].origin
        let plotSize = geometry[plotFrame].size
        let relativeX = location.x - origin.x
        let relativeY = location.y - origin.y

        guard relativeX >= 0, relativeX <= plotSize.width,
              relativeY >= 0, relativeY <= plotSize.height else {
            hoveredLabel = nil
            hoveredPoint = nil
            return
        }

        switch activeKind {
        case .bar, .line, .area:
            if let label: String = proxy.value(atX: relativeX) {
                hoveredLabel = label
                hoveredPoint = nil
            } else {
                // 若 proxy 无法直接映射字符串，按等分位置回退到最近类别
                let labels = spec.uniqueLabels
                if !labels.isEmpty, plotSize.width > 0 {
                    let ratio = max(0, min(0.9999, relativeX / plotSize.width))
                    let idx = Int(ratio * Double(labels.count))
                    hoveredLabel = labels[min(idx, labels.count - 1)]
                    hoveredPoint = nil
                }
            }
        case .scatter:
            if let xVal: Double = proxy.value(atX: relativeX),
               let yVal: Double = proxy.value(atY: relativeY) {
                hoveredPoint = spec.nearestPoint(x: xVal, y: yVal)
                hoveredLabel = hoveredPoint?.label
            }
        case .pie:
            let positivePoints = spec.points.filter { $0.value > 0 }
            let total = positivePoints.reduce(0.0) { $0 + $1.value }
            guard total > 0 else { return }
            let center = CGPoint(x: plotSize.width / 2, y: plotSize.height / 2)
            let dx = relativeX - center.x
            let dy = relativeY - center.y
            // 12 点方向为 0 度顺时针计算角度
            var angle = atan2(dx, -dy)
            if angle < 0 { angle += 2 * .pi }
            let fraction = angle / (2 * .pi)
            var cumulative = 0.0
            for pt in positivePoints {
                cumulative += pt.value / total
                if fraction <= cumulative {
                    hoveredPoint = pt
                    hoveredLabel = pt.label
                    return
                }
            }
            hoveredPoint = positivePoints.last
            hoveredLabel = positivePoints.last?.label
        }
    }

    // MARK: 底栏统计摘要（外屏 306pt / 半屏 411pt 横滑不裁切）

    private var footerStatsBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 12) {
                statBadge(label: "数据点", value: "\(spec.points.count)")
                statBadge(label: "合计", value: InteractiveChartSpec.formatCompactNumber(spec.totalValue))
                statBadge(label: "均值", value: InteractiveChartSpec.formatCompactNumber(spec.averageValue))
                statBadge(label: "范围", value: "\(InteractiveChartSpec.formatCompactNumber(spec.minValue)) ~ \(InteractiveChartSpec.formatCompactNumber(spec.maxValue))")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func statBadge(label: String, value: String) -> some View {
        HStack(spacing: 3) {
            Text(label)
                .foregroundStyle(.tertiary)
            Text(value)
                .fontWeight(.medium)
        }
        .fixedSize(horizontal: true, vertical: false)
    }

    private func showNotice(_ text: String?) {
        exportNotice = text
        guard text != nil else { return }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_400_000_000)
            if exportNotice == text {
                exportNotice = nil
            }
        }
    }
}

// MARK: - 防吞滚动的拖拽手势判定（纯值，可单测）

/// 图表准星 / 拉帘滑块等横向拖拽交互的统一判定：
/// 最小拖拽距离 10pt + 水平位移主导（`abs(dx) > abs(dy)`）才视为横向操作，
/// 纵向拖动完整让给外层 `ScrollView` 与 Sheet 下拉手势。
enum ScrollFriendlyDragPolicy {
    static let minimumDistance: CGFloat = 10

    static func isHorizontallyDominant(_ translation: CGSize) -> Bool {
        guard translation.width.isFinite, translation.height.isFinite else { return false }
        return abs(translation.width) > abs(translation.height)
    }
}
