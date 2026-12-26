import Foundation
import Observation

/// 单条断言的执行明细。
struct EvalAssertionOutcome: Codable, Hashable, Sendable {
    var kind: EvalAssertionKind
    var passed: Bool
    /// 仅 `.llmJudge` 有效：1–10 语义评分。
    var score: Int?
    /// 简短中文说明（如「命中 2/2 关键词」「缺少字段 score」「AI 评分 8/10」）。
    var detail: String

    init(kind: EvalAssertionKind, passed: Bool, score: Int? = nil, detail: String) {
        self.kind = kind
        self.passed = passed
        self.score = score
        self.detail = detail
    }
}

/// 一次评测运行的完整持久化快照（供历史回看、成本追踪与基线漂移回归对比）。
struct EvalRunSnapshot: Identifiable, Codable, Hashable, Sendable {
    enum CellStatus: String, Codable, Hashable, Sendable {
        case passed
        case failedAssertion
        case unjudged
        case error
    }

    /// 矩阵中的一列（厂商模型 × 可选 Prompt 变体）。
    struct ColumnSnapshot: Identifiable, Codable, Hashable, Sendable {
        let providerID: UUID
        var providerName: String
        var providerKind: ProviderKind
        var model: String
        var variantID: UUID?
        var variantName: String?

        var columnKey: String {
            if let variantID {
                return "\(providerID.uuidString)::\(variantID.uuidString)"
            }
            return providerID.uuidString
        }

        var id: String { columnKey }

        var displayTitle: String {
            if let variantName, !variantName.isEmpty {
                return "\(providerName) · \(variantName)"
            }
            return providerName
        }
    }

    /// 单个结果格子的落盘快照。
    struct CellSnapshot: Codable, Hashable, Sendable {
        let caseID: UUID
        let providerID: UUID
        var variantID: UUID?
        var status: CellStatus
        var output: String
        var errorText: String?
        var elapsed: TimeInterval
        var inputTokens: Int
        var outputTokens: Int
        var cachedInputTokens: Int
        var estimatedCostUSD: Double?
        var rubricScore: Int?
        var rubricRationale: String?
        var assertionDetails: [EvalAssertionOutcome]

        var totalTokens: Int { inputTokens + outputTokens }

        var passFlag: Bool? {
            switch status {
            case .passed:          return true
            case .failedAssertion: return false
            case .unjudged, .error: return nil
            }
        }
    }

    let id: UUID
    let suiteID: UUID
    var suiteName: String
    let createdAt: Date
    var label: String?
    var cases: [EvalCase]
    var columns: [ColumnSnapshot]
    /// key = `EvalRunner.cellKey(caseID:providerID:variantID:)`
    var cells: [String: CellSnapshot]

    init(id: UUID = UUID(),
         suiteID: UUID,
         suiteName: String,
         createdAt: Date = Date(),
         label: String? = nil,
         cases: [EvalCase],
         columns: [ColumnSnapshot],
         cells: [String: CellSnapshot]) {
        self.id = id
        self.suiteID = suiteID
        self.suiteName = suiteName
        self.createdAt = createdAt
        self.label = label
        self.cases = cases
        self.columns = columns
        self.cells = cells
    }

    func cell(caseID: UUID, providerID: UUID, variantID: UUID? = nil) -> CellSnapshot? {
        cells[EvalRunner.cellKey(caseID: caseID, providerID: providerID, variantID: variantID)]
    }

    /// 统计某一列的通过率、平均 Rubric 分、Token 总量、预估成本与平均耗时。
    func stats(for column: ColumnSnapshot) -> EvalColumnStats {
        var pass = 0, judged = 0
        var rubricSum = 0, rubricCount = 0
        var inputTok = 0, outputTok = 0
        var costSum = 0.0, hasCost = false
        var elapsedSum = 0.0, elapsedCount = 0

        for c in cases {
            guard let cell = cell(caseID: c.id, providerID: column.providerID, variantID: column.variantID) else { continue }
            switch cell.status {
            case .passed:
                judged += 1
                pass += 1
            case .failedAssertion:
                judged += 1
            case .unjudged, .error:
                break
            }
            if let r = cell.rubricScore {
                rubricSum += r
                rubricCount += 1
            }
            inputTok += cell.inputTokens
            outputTok += cell.outputTokens
            if let cost = cell.estimatedCostUSD {
                costSum += cost
                hasCost = true
            }
            if cell.elapsed > 0 {
                elapsedSum += cell.elapsed
                elapsedCount += 1
            }
        }

        return EvalColumnStats(
            pass: pass,
            judged: judged,
            averageRubricScore: rubricCount > 0 ? Double(rubricSum) / Double(rubricCount) : nil,
            totalInputTokens: inputTok,
            totalOutputTokens: outputTok,
            totalCostUSD: hasCost ? costSum : nil,
            averageElapsed: elapsedCount > 0 ? elapsedSum / Double(elapsedCount) : 0
        )
    }

    var totalCostUSD: Double {
        cells.values.compactMap(\.estimatedCostUSD).reduce(0, +)
    }

    var totalTokens: Int {
        cells.values.reduce(0) { $0 + $1.totalTokens }
    }

    var overallPassSummary: (pass: Int, judged: Int) {
        var pass = 0, judged = 0
        for cell in cells.values {
            if cell.status == .passed {
                pass += 1
                judged += 1
            } else if cell.status == .failedAssertion {
                judged += 1
            }
        }
        return (pass, judged)
    }

    var overallPassRate: Double {
        let s = overallPassSummary
        return s.judged > 0 ? Double(s.pass) / Double(s.judged) : 0
    }

    var formattedTimestamp: String {
        Self.displayDateFormatter.string(from: createdAt)
    }

    private static let displayDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "MM-dd HH:mm:ss"
        f.locale = Locale(identifier: "en_US_POSIX")
        return f
    }()
}

/// 单列聚合统计指标（供矩阵汇总条与历史回看复用）。
struct EvalColumnStats: Hashable, Sendable {
    var pass: Int
    var judged: Int
    var averageRubricScore: Double?
    var totalInputTokens: Int
    var totalOutputTokens: Int
    var totalCostUSD: Double?
    var averageElapsed: TimeInterval

    var totalTokens: Int { totalInputTokens + totalOutputTokens }
}

// MARK: - 基线漂移回归对比

/// 单个评测格相对基线的漂移方向。
enum EvalCellDrift: String, Codable, Hashable, Sendable {
    case improved   // ↑ 提升（未通过/出错 → 通过，或语义分提升）
    case regressed  // ↓ 退化（通过 → 未通过/出错，或语义分下降）
    case unchanged  // — 持平
    case newCell    // 基线里没有的新增用例/模型

    var badgeText: String {
        switch self {
        case .improved:  return "↑ 提升"
        case .regressed: return "↓ 退化"
        case .unchanged: return "— 持平"
        case .newCell:   return "新增"
        }
    }
}

/// 单个格子与基线对比的详细差异。
struct EvalCellDiff: Hashable, Sendable {
    let cellKey: String
    let caseID: UUID
    let drift: EvalCellDrift
    /// Rubric 语义分变化（当前 - 基线）。
    let scoreDelta: Int?
    /// 耗时变化（秒，当前 - 基线）。
    let latencyDelta: TimeInterval?
    /// 单格成本变化（美元，当前 - 基线）。
    let costDeltaUSD: Double?
}

/// 两次评测运行快照之间的完整基线回归漂移报告。
struct EvalBaselineDiff: Hashable, Sendable {
    let currentRunID: UUID
    let baselineRunID: UUID
    let cellDiffs: [String: EvalCellDiff]
    let improvedCount: Int
    let regressedCount: Int
    let unchangedCount: Int
    let newCellCount: Int
    /// 总体通过率变化（当前 - 基线，如 +0.15 表示提升 15 个百分点）。
    let passRateDelta: Double
    /// 总成本变化（美元，当前 - 基线）。
    let costDeltaUSD: Double

    /// 计算 `current` 相对 `baseline` 的逐格漂移报告。
    /// 优先按精确 `cellKey` 匹配；若 provider UUID 变动则按 `(caseID, model, variantName)` 回退匹配。
    static func compare(current: EvalRunSnapshot, baseline: EvalRunSnapshot) -> EvalBaselineDiff {
        let baseColumnsByKey = Dictionary(uniqueKeysWithValues: baseline.columns.map { ($0.columnKey, $0) })
        let curColumnsByKey = Dictionary(uniqueKeysWithValues: current.columns.map { ($0.columnKey, $0) })

        // 建立回退索引：(caseID, model, variantName) → baseline cell
        var fallbackBaseline: [String: EvalRunSnapshot.CellSnapshot] = [:]
        for (_, bCell) in baseline.cells {
            let colKey = bCell.variantID.map { "\(bCell.providerID.uuidString)::\($0.uuidString)" } ?? bCell.providerID.uuidString
            if let bCol = baseColumnsByKey[colKey] {
                let sig = "\(bCell.caseID.uuidString)|\(bCol.model)|\(bCol.variantName ?? "")"
                fallbackBaseline[sig] = bCell
            }
        }

        var diffs: [String: EvalCellDiff] = [:]
        var improved = 0, regressed = 0, unchanged = 0, newCount = 0

        for (cellKey, curCell) in current.cells {
            let matchedBase: EvalRunSnapshot.CellSnapshot?
            if let exact = baseline.cells[cellKey] {
                matchedBase = exact
            } else {
                let colKey = curCell.variantID.map { "\(curCell.providerID.uuidString)::\($0.uuidString)" } ?? curCell.providerID.uuidString
                if let curCol = curColumnsByKey[colKey] {
                    let sig = "\(curCell.caseID.uuidString)|\(curCol.model)|\(curCol.variantName ?? "")"
                    matchedBase = fallbackBaseline[sig]
                } else {
                    matchedBase = nil
                }
            }

            guard let baseCell = matchedBase else {
                diffs[cellKey] = EvalCellDiff(
                    cellKey: cellKey,
                    caseID: curCell.caseID,
                    drift: .newCell,
                    scoreDelta: nil,
                    latencyDelta: nil,
                    costDeltaUSD: nil
                )
                newCount += 1
                continue
            }

            let scoreDelta: Int? = {
                if let c = curCell.rubricScore, let b = baseCell.rubricScore { return c - b }
                return nil
            }()
            let latencyDelta: TimeInterval? = (curCell.elapsed > 0 && baseCell.elapsed > 0)
                ? (curCell.elapsed - baseCell.elapsed)
                : nil
            let costDelta: Double? = {
                if let c = curCell.estimatedCostUSD, let b = baseCell.estimatedCostUSD { return c - b }
                return nil
            }()

            let drift = classifyDrift(current: curCell, baseline: baseCell, scoreDelta: scoreDelta)
            switch drift {
            case .improved:  improved += 1
            case .regressed: regressed += 1
            case .unchanged: unchanged += 1
            case .newCell:   newCount += 1
            }

            diffs[cellKey] = EvalCellDiff(
                cellKey: cellKey,
                caseID: curCell.caseID,
                drift: drift,
                scoreDelta: scoreDelta,
                latencyDelta: latencyDelta,
                costDeltaUSD: costDelta
            )
        }

        return EvalBaselineDiff(
            currentRunID: current.id,
            baselineRunID: baseline.id,
            cellDiffs: diffs,
            improvedCount: improved,
            regressedCount: regressed,
            unchangedCount: unchanged,
            newCellCount: newCount,
            passRateDelta: current.overallPassRate - baseline.overallPassRate,
            costDeltaUSD: current.totalCostUSD - baseline.totalCostUSD
        )
    }

    private static func classifyDrift(
        current: EvalRunSnapshot.CellSnapshot,
        baseline: EvalRunSnapshot.CellSnapshot,
        scoreDelta: Int?
    ) -> EvalCellDrift {
        let curRank = statusRank(current.status)
        let baseRank = statusRank(baseline.status)
        if curRank > baseRank { return .improved }
        if curRank < baseRank { return .regressed }
        if let delta = scoreDelta {
            if delta > 0 { return .improved }
            if delta < 0 { return .regressed }
        }
        return .unchanged
    }

    private static func statusRank(_ status: EvalRunSnapshot.CellStatus) -> Int {
        switch status {
        case .error:           return 0
        case .failedAssertion: return 1
        case .unjudged:        return 2
        case .passed:          return 3
        }
    }
}

// MARK: - 持久化仓库

/// 评测历史快照持久化仓库 —— 落盘至 `Platform.syncedDataDir/eval-run-history.json`。
@Observable
@MainActor
final class EvalRunHistoryStore {
    private(set) var runs: [EvalRunSnapshot]

    @ObservationIgnored private let storageURL: URL?
    @ObservationIgnored private let maxSnapshotsPerSuite: Int

    private static let fileName = "eval-run-history.json"

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static var defaultFileURL: URL {
        Platform.syncedDataDir.appendingPathComponent(fileName)
    }

    init(maxSnapshotsPerSuite: Int = 30) {
        self.storageURL = Self.defaultFileURL
        self.maxSnapshotsPerSuite = max(1, maxSnapshotsPerSuite)
        self.runs = Self.load(from: Self.defaultFileURL)
    }

    /// 供单元测试创建隔离存储实例（传 `nil` 则纯内存不落盘）。
    init(storageURL: URL?, maxSnapshotsPerSuite: Int = 30) {
        self.storageURL = storageURL
        self.maxSnapshotsPerSuite = max(1, maxSnapshotsPerSuite)
        self.runs = storageURL.map(Self.load(from:)) ?? []
    }

    /// 落盘一条新的评测运行快照，按时间倒序保留并自动按评测集裁剪历史条数上限。
    func record(_ snapshot: EvalRunSnapshot) {
        runs.removeAll { $0.id == snapshot.id }
        runs.insert(snapshot, at: 0)
        runs.sort { $0.createdAt > $1.createdAt }
        trimPerSuiteLimit(for: snapshot.suiteID)
        persist()
    }

    /// 获取指定评测集的全部历史运行快照（最新在前）。
    func runs(forSuite suiteID: UUID) -> [EvalRunSnapshot] {
        runs.filter { $0.suiteID == suiteID }.sorted { $0.createdAt > $1.createdAt }
    }

    /// 获取指定评测集最新一次快照。
    func latestRun(forSuite suiteID: UUID) -> EvalRunSnapshot? {
        runs(forSuite: suiteID).first
    }

    /// 获取早于 `current` 的最近一次同评测集快照，作为「上次基线」。
    func previousBaseline(for current: EvalRunSnapshot) -> EvalRunSnapshot? {
        let suiteRuns = runs(forSuite: current.suiteID)
        if let idx = suiteRuns.firstIndex(where: { $0.id == current.id }) {
            let nextIdx = idx + 1
            return suiteRuns.indices.contains(nextIdx) ? suiteRuns[nextIdx] : nil
        }
        return suiteRuns.first(where: { $0.createdAt <= current.createdAt && $0.id != current.id })
    }

    func delete(_ runID: UUID) {
        runs.removeAll { $0.id == runID }
        persist()
    }

    func clearSuite(_ suiteID: UUID) {
        runs.removeAll { $0.suiteID == suiteID }
        persist()
    }

    func reload() {
        guard let storageURL else { return }
        runs = Self.load(from: storageURL)
    }

    // MARK: - 内部持久化

    private func trimPerSuiteLimit(for suiteID: UUID) {
        var kept = 0
        runs.removeAll { snap in
            guard snap.suiteID == suiteID else { return false }
            kept += 1
            return kept > maxSnapshotsPerSuite
        }
    }

    private func persist() {
        guard let storageURL,
              let data = try? Self.encoder.encode(runs) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }

    private static func load(from url: URL) -> [EvalRunSnapshot] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([EvalRunSnapshot].self, from: data) else {
            return []
        }
        return decoded.sorted { $0.createdAt > $1.createdAt }
    }
}
