import Foundation
import Observation

/// 单次 LLM 调用的遥测样本（流结束或失败时产生，不含用户取消）。
struct TelemetrySample: Sendable, Hashable {
    let providerKind: ProviderKind
    let model: String
    /// 首字延迟（毫秒）；未收到任何 token 前即失败时为 nil。
    let ttftMs: Double?
    /// 吐字速度（tokens / sec）；未产生输出时为 nil。
    let tokensPerSecond: Double?
    /// 请求是否最终成功完成。
    let succeeded: Bool
    /// 本次请求（含重试过程）是否命中过 HTTP 429 限流。
    let hitRateLimit429: Bool
    /// 采样时间戳。
    let timestamp: Date

    init(
        providerKind: ProviderKind,
        model: String,
        ttftMs: Double? = nil,
        tokensPerSecond: Double? = nil,
        succeeded: Bool,
        hitRateLimit429: Bool = false,
        timestamp: Date = Date()
    ) {
        self.providerKind = providerKind
        self.model = model
        self.ttftMs = ttftMs
        self.tokensPerSecond = tokensPerSecond
        self.succeeded = succeeded
        self.hitRateLimit429 = hitRateLimit429
        self.timestamp = timestamp
    }
}

/// 单个模型的持久化遥测桶（单台设备一份，跨设备读侧合并）。
struct TelemetryModelBucket: Codable, Hashable, Sendable {
    /// 单台设备保留的最近 TTFT 样本上限（毫秒），防止 JSON 无限膨胀。
    static let maxTTFTSamplesPerDevice = 200

    var requestCount: Int = 0
    var successCount: Int = 0
    var failureCount: Int = 0
    var rateLimit429Count: Int = 0
    var ttftSamplesMs: [Double] = []
    var tpsSum: Double = 0
    var tpsCount: Int = 0
    var lastUpdatedAt: Date?

    init(
        requestCount: Int = 0,
        successCount: Int = 0,
        failureCount: Int = 0,
        rateLimit429Count: Int = 0,
        ttftSamplesMs: [Double] = [],
        tpsSum: Double = 0,
        tpsCount: Int = 0,
        lastUpdatedAt: Date? = nil
    ) {
        self.requestCount = requestCount
        self.successCount = successCount
        self.failureCount = failureCount
        self.rateLimit429Count = rateLimit429Count
        self.ttftSamplesMs = ttftSamplesMs
        self.tpsSum = tpsSum
        self.tpsCount = tpsCount
        self.lastUpdatedAt = lastUpdatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.requestCount = try c.decodeIfPresent(Int.self, forKey: .requestCount) ?? 0
        self.successCount = try c.decodeIfPresent(Int.self, forKey: .successCount) ?? 0
        self.failureCount = try c.decodeIfPresent(Int.self, forKey: .failureCount) ?? 0
        self.rateLimit429Count = try c.decodeIfPresent(Int.self, forKey: .rateLimit429Count) ?? 0
        self.ttftSamplesMs = try c.decodeIfPresent([Double].self, forKey: .ttftSamplesMs) ?? []
        self.tpsSum = try c.decodeIfPresent(Double.self, forKey: .tpsSum) ?? 0
        self.tpsCount = try c.decodeIfPresent(Int.self, forKey: .tpsCount) ?? 0
        self.lastUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .lastUpdatedAt)
    }

    mutating func append(_ sample: TelemetrySample) {
        requestCount += 1
        if sample.succeeded {
            successCount += 1
        } else {
            failureCount += 1
        }
        if sample.hitRateLimit429 {
            rateLimit429Count += 1
        }
        if let ttft = sample.ttftMs, ttft.isFinite, ttft >= 0 {
            ttftSamplesMs.append(ttft)
            if ttftSamplesMs.count > Self.maxTTFTSamplesPerDevice {
                ttftSamplesMs.removeFirst(ttftSamplesMs.count - Self.maxTTFTSamplesPerDevice)
            }
        }
        if let tps = sample.tokensPerSecond, tps.isFinite, tps > 0 {
            tpsSum += tps
            tpsCount += 1
        }
        if let existing = lastUpdatedAt {
            lastUpdatedAt = max(existing, sample.timestamp)
        } else {
            lastUpdatedAt = sample.timestamp
        }
    }

    static func merging(_ a: TelemetryModelBucket, _ b: TelemetryModelBucket) -> TelemetryModelBucket {
        var out = TelemetryModelBucket()
        out.requestCount = a.requestCount + b.requestCount
        out.successCount = a.successCount + b.successCount
        out.failureCount = a.failureCount + b.failureCount
        out.rateLimit429Count = a.rateLimit429Count + b.rateLimit429Count
        out.ttftSamplesMs = a.ttftSamplesMs + b.ttftSamplesMs
        out.tpsSum = a.tpsSum + b.tpsSum
        out.tpsCount = a.tpsCount + b.tpsCount
        switch (a.lastUpdatedAt, b.lastUpdatedAt) {
        case let (da?, db?): out.lastUpdatedAt = max(da, db)
        case let (da?, nil): out.lastUpdatedAt = da
        case let (nil, db?): out.lastUpdatedAt = db
        case (nil, nil):     out.lastUpdatedAt = nil
        }
        return out
    }
}

struct TelemetrySnapshot: Codable, Hashable, Sendable {
    /// 模型键（`providerKind::model`）→ 遥测桶
    var models: [String: TelemetryModelBucket] = [:]

    static func merging(_ a: TelemetrySnapshot, _ b: TelemetrySnapshot) -> TelemetrySnapshot {
        var out = a
        for (key, bucket) in b.models {
            if let existing = out.models[key] {
                out.models[key] = TelemetryModelBucket.merging(existing, bucket)
            } else {
                out.models[key] = bucket
            }
        }
        return out
    }
}

/// 聚合后的单模型遥测指标（供仪表盘 / 排行榜 / 帕累托分析消费）。
struct TelemetryModelStats: Identifiable, Hashable, Sendable {
    let key: String
    let providerKind: ProviderKind?
    let model: String
    let requestCount: Int
    let successCount: Int
    let failureCount: Int
    let rateLimit429Count: Int
    let p50TTFTMs: Double?
    let p95TTFTMs: Double?
    let averageTPS: Double?
    /// 429 限流率（0...1）
    let rateLimit429Rate: Double
    /// 可用率 = 成功数 / 总请求数（0...1）
    let availabilityRate: Double
    let lastUpdatedAt: Date?

    var id: String { key }

    init(key: String, bucket: TelemetryModelBucket) {
        let (providerRaw, modelName) = UsageStore.splitKey(key)
        self.key = key
        self.providerKind = ProviderKind(rawValue: providerRaw)
        self.model = modelName
        self.requestCount = bucket.requestCount
        self.successCount = bucket.successCount
        self.failureCount = bucket.failureCount
        self.rateLimit429Count = bucket.rateLimit429Count
        self.p50TTFTMs = TelemetryStore.percentile(bucket.ttftSamplesMs, p: 0.50)
        self.p95TTFTMs = TelemetryStore.percentile(bucket.ttftSamplesMs, p: 0.95)
        self.averageTPS = bucket.tpsCount > 0 ? bucket.tpsSum / Double(bucket.tpsCount) : nil
        self.rateLimit429Rate = bucket.requestCount > 0
            ? Double(bucket.rateLimit429Count) / Double(bucket.requestCount)
            : 0
        self.availabilityRate = bucket.requestCount > 0
            ? Double(bucket.successCount) / Double(bucket.requestCount)
            : 0
        self.lastUpdatedAt = bucket.lastUpdatedAt
    }
}

/// 跨设备按独立 JSON 文件落盘的性能遥测仓库（`telemetry-<deviceID>.json`）。
/// 架构与 `UsageStore` 同构：每台设备仅写自己的文件，读时扫描并合并所有设备，零 iCloud 冲突。
@Observable
@MainActor
final class TelemetryStore {
    static let shared = TelemetryStore()

    let deviceID: String
    private let directoryProvider: @MainActor () -> URL

    private(set) var mineSnapshot: TelemetrySnapshot
    private(set) var othersSnapshot: TelemetrySnapshot

    @ObservationIgnored
    private var mergedCache: TelemetrySnapshot?
    @ObservationIgnored
    private var persistTask: Task<Void, Never>?

    private static let deviceIDKey = "kown.deviceID.v1"
    private static let persistDebounceNanos: UInt64 = 300_000_000

    var snapshot: TelemetrySnapshot {
        if let cached = mergedCache { return cached }
        let merged = TelemetrySnapshot.merging(mineSnapshot, othersSnapshot)
        mergedCache = merged
        return merged
    }

    private init() {
        let resolvedDeviceID: String
        if let existing = UserDefaults.standard.string(forKey: Self.deviceIDKey), !existing.isEmpty {
            resolvedDeviceID = existing
        } else {
            let created = UUID().uuidString
            UserDefaults.standard.set(created, forKey: Self.deviceIDKey)
            resolvedDeviceID = created
        }
        self.deviceID = resolvedDeviceID
        self.directoryProvider = { Platform.syncedDataDir }
        let dir = Platform.syncedDataDir
        self.mineSnapshot = Self.loadMine(deviceID: resolvedDeviceID, in: dir) ?? TelemetrySnapshot()
        self.othersSnapshot = Self.loadOthers(excludingDeviceID: resolvedDeviceID, in: dir)
    }

    /// 测试专用构造器：绑定到独立临时目录与自定义设备 ID，不污染全局数据目录。
    init(directory: URL, deviceID: String) {
        self.deviceID = deviceID
        self.directoryProvider = { directory }
        self.mineSnapshot = Self.loadMine(deviceID: deviceID, in: directory) ?? TelemetrySnapshot()
        self.othersSnapshot = Self.loadOthers(excludingDeviceID: deviceID, in: directory)
    }

    static func key(providerKind: ProviderKind, model: String) -> String {
        "\(providerKind.rawValue)::\(model)"
    }

    func record(_ sample: TelemetrySample) {
        let modelName = sample.model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !modelName.isEmpty else { return }
        let k = Self.key(providerKind: sample.providerKind, model: modelName)
        var bucket = mineSnapshot.models[k] ?? TelemetryModelBucket()
        bucket.append(sample)
        mineSnapshot.models[k] = bucket
        mergedCache = nil
        schedulePersistMine()
    }

    func record(
        providerKind: ProviderKind,
        model: String,
        ttftMs: Double?,
        tokensPerSecond: Double?,
        succeeded: Bool,
        hitRateLimit429: Bool = false,
        timestamp: Date = Date()
    ) {
        record(TelemetrySample(
            providerKind: providerKind,
            model: model,
            ttftMs: ttftMs,
            tokensPerSecond: tokensPerSecond,
            succeeded: succeeded,
            hitRateLimit429: hitRateLimit429,
            timestamp: timestamp
        ))
    }

    func snapshot(scope: UsageStore.Scope) -> TelemetrySnapshot {
        switch scope {
        case .all:        return snapshot
        case .thisDevice: return mineSnapshot
        }
    }

    func stats(forKey key: String, scope: UsageStore.Scope = .all) -> TelemetryModelStats? {
        guard let bucket = snapshot(scope: scope).models[key], bucket.requestCount > 0 else {
            return nil
        }
        return TelemetryModelStats(key: key, bucket: bucket)
    }

    func allModelStats(scope: UsageStore.Scope = .all) -> [TelemetryModelStats] {
        snapshot(scope: scope).models.compactMap { key, bucket -> TelemetryModelStats? in
            guard bucket.requestCount > 0 else { return nil }
            return TelemetryModelStats(key: key, bucket: bucket)
        }
        .sorted { lhs, rhs in
            if lhs.requestCount != rhs.requestCount {
                return lhs.requestCount > rhs.requestCount
            }
            return (lhs.averageTPS ?? 0) > (rhs.averageTPS ?? 0)
        }
    }

    /// 全局汇总指标（供仪表盘概览瓦片使用）。
    func overallSummary(scope: UsageStore.Scope = .all) -> TelemetryModelStats? {
        let buckets = snapshot(scope: scope).models.values
        guard !buckets.isEmpty else { return nil }
        var combined = TelemetryModelBucket()
        for b in buckets {
            combined = TelemetryModelBucket.merging(combined, b)
        }
        guard combined.requestCount > 0 else { return nil }
        return TelemetryModelStats(key: "all::overall", bucket: combined)
    }

    func reset() {
        mineSnapshot = TelemetrySnapshot()
        mergedCache = nil
        persistMineImmediately()
    }

    func reload() {
        flushPendingWrites()
        let dir = directoryProvider()
        mineSnapshot = Self.loadMine(deviceID: deviceID, in: dir) ?? TelemetrySnapshot()
        othersSnapshot = Self.loadOthers(excludingDeviceID: deviceID, in: dir)
        mergedCache = nil
    }

    func flushPendingWrites() {
        guard persistTask != nil else { return }
        persistTask?.cancel()
        persistTask = nil
        persistMine()
    }

    // MARK: - 统计工具

    /// 线性插值百分位（`p` ∈ [0, 1]，如 0.50 为 P50，0.95 为 P95）。
    nonisolated static func percentile(_ values: [Double], p: Double) -> Double? {
        let sorted = values.filter { $0.isFinite && $0 >= 0 }.sorted()
        guard !sorted.isEmpty else { return nil }
        if sorted.count == 1 { return sorted[0] }
        let clampedP = max(0, min(1, p))
        let rank = clampedP * Double(sorted.count - 1)
        let lower = Int(floor(rank))
        let upper = Int(ceil(rank))
        if lower == upper { return sorted[lower] }
        let weight = rank - Double(lower)
        return sorted[lower] + (sorted[upper] - sorted[lower]) * weight
    }

    // MARK: - 持久化

    private func schedulePersistMine() {
        guard persistTask == nil else { return }
        persistTask = Task { @MainActor [weak self] in
            do {
                try await Task.sleep(nanoseconds: Self.persistDebounceNanos)
            } catch {
                return
            }
            guard let self else { return }
            self.persistTask = nil
            self.persistMine()
        }
    }

    func persistMineImmediately() {
        persistTask?.cancel()
        persistTask = nil
        persistMine()
    }

    private func persistMine() {
        let dir = directoryProvider()
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = Self.fileURL(deviceID: deviceID, in: dir)
        guard let data = try? JSONEncoder().encode(mineSnapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func fileURL(deviceID: String, in directory: URL) -> URL {
        directory.appendingPathComponent("telemetry-\(deviceID).json")
    }

    private static func loadMine(deviceID: String, in directory: URL) -> TelemetrySnapshot? {
        let url = fileURL(deviceID: deviceID, in: directory)
        guard let data = try? Data(contentsOf: url),
              let snap = try? JSONDecoder().decode(TelemetrySnapshot.self, from: data) else {
            return nil
        }
        return snap
    }

    private static func loadOthers(excludingDeviceID excludeID: String, in directory: URL) -> TelemetrySnapshot {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: directory.path) else {
            return TelemetrySnapshot()
        }
        let myFileName = "telemetry-\(excludeID).json"
        var merged = TelemetrySnapshot()
        for file in files where file.hasPrefix("telemetry-") && file.hasSuffix(".json") && file != myFileName {
            let url = directory.appendingPathComponent(file)
            guard let data = try? Data(contentsOf: url),
                  let snap = try? JSONDecoder().decode(TelemetrySnapshot.self, from: data) else {
                continue
            }
            merged = TelemetrySnapshot.merging(merged, snap)
        }
        return merged
    }
}

// MARK: - 四维帕累托最优前沿（成本 × 胜率 × 速度 × 可用率）

/// 帕累托效率象限中的单个模型点。
struct ParetoModelPoint: Identifiable, Hashable, Sendable {
    let id: String                  // providerKind::model
    let providerKind: ProviderKind?
    let model: String
    /// 综合单位成本（$ / 1M tokens，越低越好）
    let costPerMTokUSD: Double
    /// 裁判胜率（0...1，越高越好；暂无评判记录时为 nil）
    let winRate: Double?
    /// 裁判对战总场次
    let matchCount: Int
    /// 平均吐字速度（tok/s，越高越好）
    let averageTPS: Double
    /// P50 首字延迟（ms，越低越好）
    let p50TTFTMs: Double?
    /// 请求可用率（0...1，越高越好）
    let availabilityRate: Double
    /// 429 限流率（0...1，越低越好）
    let rateLimit429Rate: Double
    /// 是否位于帕累托最优前沿（不被任何其他模型全面支配）
    var isParetoOptimal: Bool = false
    /// 归一化综合性价比得分（0...100，用于排序高亮推荐模型）
    var valueScore: Double = 0
}

/// 四维帕累托最优前沿筛选与高性价比推荐引擎。
/// 支配关系：若模型 A 在「成本 ↓、胜率 ↑、速度(TPS) ↑、可用率 ↑」四个维度均不劣于 B，
/// 且至少在一个维度严格更优，则 A 支配 B（B 不在帕累托前沿上）。
enum ParetoFrontierAnalyzer {

    /// 评估候选集，标出 `isParetoOptimal` 与 `valueScore`，按性价比得分降序返回。
    static func evaluate(
        _ candidates: [ParetoModelPoint],
        includeAvailability: Bool = true
    ) -> [ParetoModelPoint] {
        guard !candidates.isEmpty else { return [] }
        let eps = 1e-9

        func dominates(_ a: ParetoModelPoint, _ b: ParetoModelPoint) -> Bool {
            let aWin = a.winRate ?? 0
            let bWin = b.winRate ?? 0

            let costNoWorse = a.costPerMTokUSD <= b.costPerMTokUSD + eps
            let winNoWorse = aWin >= bWin - eps
            let speedNoWorse = a.averageTPS >= b.averageTPS - eps
            let availNoWorse = !includeAvailability || (a.availabilityRate >= b.availabilityRate - eps)

            guard costNoWorse && winNoWorse && speedNoWorse && availNoWorse else {
                return false
            }

            let costBetter = a.costPerMTokUSD < b.costPerMTokUSD - eps
            let winBetter = aWin > bWin + eps
            let speedBetter = a.averageTPS > b.averageTPS + eps
            let availBetter = includeAvailability && (a.availabilityRate > b.availabilityRate + eps)

            return costBetter || winBetter || speedBetter || availBetter
        }

        // 归一化范围用于综合性价比打分
        let costs = candidates.map(\.costPerMTokUSD)
        let minCost = costs.min() ?? 0
        let maxCost = costs.max() ?? 1
        let tpsList = candidates.map(\.averageTPS)
        let minTPS = tpsList.min() ?? 0
        let maxTPS = tpsList.max() ?? 1
        let hasWinData = candidates.contains { $0.winRate != nil }

        var evaluated: [ParetoModelPoint] = []
        evaluated.reserveCapacity(candidates.count)

        for (i, var point) in candidates.enumerated() {
            var isDominated = false
            for (j, other) in candidates.enumerated() where i != j {
                if dominates(other, point) {
                    isDominated = true
                    break
                }
            }
            point.isParetoOptimal = !isDominated

            // 成本分：越低越高（用 log1p 平滑价格量级差）
            let logMin = log1p(max(0, minCost))
            let logMax = log1p(max(0, maxCost))
            let costNorm: Double
            if logMax - logMin > eps {
                costNorm = 1.0 - (log1p(max(0, point.costPerMTokUSD)) - logMin) / (logMax - logMin)
            } else {
                costNorm = 1.0
            }

            // 速度分：越高越好
            let speedNorm: Double
            if maxTPS - minTPS > eps {
                speedNorm = (point.averageTPS - minTPS) / (maxTPS - minTPS)
            } else {
                speedNorm = point.averageTPS > 0 ? 1.0 : 0.5
            }

            // 可用率分
            let availNorm = max(0, min(1, point.availabilityRate))

            // 综合分：有胜率数据时 胜率 40% + 成本 28% + 速度 20% + 可用率 12%；无胜率时 成本 42% + 速度 38% + 可用率 20%
            let rawScore: Double
            if hasWinData {
                let winNorm = max(0, min(1, point.winRate ?? 0))
                rawScore = 0.40 * winNorm + 0.28 * costNorm + 0.20 * speedNorm + 0.12 * availNorm
            } else {
                rawScore = 0.42 * costNorm + 0.38 * speedNorm + 0.20 * availNorm
            }
            point.valueScore = (rawScore * 100.0 * 10).rounded() / 10.0
            evaluated.append(point)
        }

        return evaluated.sorted { lhs, rhs in
            if lhs.isParetoOptimal != rhs.isParetoOptimal {
                return lhs.isParetoOptimal && !rhs.isParetoOptimal
            }
            if abs(lhs.valueScore - rhs.valueScore) > eps {
                return lhs.valueScore > rhs.valueScore
            }
            return lhs.costPerMTokUSD < rhs.costPerMTokUSD
        }
    }

    /// 抽出前沿曲线点（按成本升序排列，适合 Swift Charts `LineMark` 连线）。
    static func frontierCurve(from evaluated: [ParetoModelPoint]) -> [ParetoModelPoint] {
        evaluated
            .filter(\.isParetoOptimal)
            .sorted { lhs, rhs in
                if lhs.costPerMTokUSD != rhs.costPerMTokUSD {
                    return lhs.costPerMTokUSD < rhs.costPerMTokUSD
                }
                return (lhs.winRate ?? 0) < (rhs.winRate ?? 0)
            }
    }

    /// 打通 `UsageStore` + `TelemetryStore` + `ModelLeaderboardStore` 生成四维帕累托评估点集。
    @MainActor
    static func buildPoints(
        usageStore: UsageStore = .shared,
        telemetryStore: TelemetryStore = .shared,
        leaderboardStore: ModelLeaderboardStore = .shared,
        scope: UsageStore.Scope = .all
    ) -> [ParetoModelPoint] {
        let usageByModel = usageStore.usageByModel(scope: scope)
        let costByModel = usageStore.costByModel(scope: scope)
        let telemetryMap = Dictionary(
            uniqueKeysWithValues: telemetryStore.allModelStats(scope: scope).map { ($0.key, $0) }
        )
        let standingsMap = Dictionary(
            uniqueKeysWithValues: leaderboardStore.standings.map { ($0.key, $0) }
        )

        var allKeys = Set<String>()
        allKeys.formUnion(usageByModel.keys)
        allKeys.formUnion(telemetryMap.keys)
        allKeys.formUnion(standingsMap.keys)

        var candidates: [ParetoModelPoint] = []
        for key in allKeys {
            let (providerRaw, modelName) = UsageStore.splitKey(key)
            let kind = ProviderKind(rawValue: providerRaw)
            let usage = usageByModel[key]
            let costBreakdown = costByModel[key]
            let telemetry = telemetryMap[key]
            let standing = standingsMap[key]

            // 单位成本（$ / 1M tokens）：优先实测加权成本，其次查内置/自定义单价表（1:3 输入输出混合）
            let unitCostUSD: Double?
            if let usage, usage.total > 0, let costBreakdown, costBreakdown.knownCostUSD > 0 {
                unitCostUSD = costBreakdown.knownCostUSD / (Double(usage.total) / 1_000_000.0)
            } else if let price = ProviderModelCatalog.price(forModel: modelName, providerKind: kind) {
                unitCostUSD = (price.inputPerMTok + price.outputPerMTok * 3.0) / 4.0
            } else if kind == .appleFM {
                unitCostUSD = 0
            } else {
                unitCostUSD = nil
            }
            guard let costPerMTok = unitCostUSD else { continue }

            // 至少具备遥测或胜率之一才纳入象限图
            guard telemetry != nil || standing != nil else { continue }

            candidates.append(ParetoModelPoint(
                id: key,
                providerKind: kind,
                model: modelName,
                costPerMTokUSD: costPerMTok,
                winRate: standing.map { $0.record.winRate },
                matchCount: standing?.record.total ?? 0,
                averageTPS: telemetry?.averageTPS ?? 0,
                p50TTFTMs: telemetry?.p50TTFTMs,
                availabilityRate: telemetry?.availabilityRate ?? 1.0,
                rateLimit429Rate: telemetry?.rateLimit429Rate ?? 0
            ))
        }

        return evaluate(candidates)
    }
}
