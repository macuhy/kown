import Foundation
import Observation

/// 模型胜率榜 — Compare / Tournament / Council 裁判判定确定后,按「胜者/败者」累计各模型的
/// win / loss / draw、Elo 等级分与时间衰减胜率,并吸收隐式行为反馈信号。
///
/// 模型键 = `providerKind::model`(与 `UsageStore` 的 key 同构,方便对照),
/// 这样同一个 model 不管用哪个 provider 配置发都归到一类。
///
/// 持久化:`Platform.syncedDataDir/leaderboard.json`(随 iCloud 同步),
/// @MainActor + JSONEncoder + .atomic,与 `ConversationFolderStore` / `UsageStore` 一致。
@Observable
@MainActor
final class ModelLeaderboardStore {
    static let shared = ModelLeaderboardStore()

    /// 默认初始 Elo 分。
    nonisolated static let defaultElo: Double = 1500.0
    /// Elo 对战更新系数。
    nonisolated static let eloKFactor: Double = 24.0
    /// 时间衰减胜率半衰期（天）。
    nonisolated static let defaultHalfLifeDays: Double = 30.0

    /// 模型键(`providerKind::model`)→ 战绩
    private(set) var records: [String: Record]

    /// 分类别战绩:任务类别 rawValue → (模型键 → 战绩)。学习型成本路由(`CostRouter` / `CrossVendorRouter`)的数据源,
    /// 与总榜并行累计、单独落盘(`leaderboard-categories.json`);旧版本没有该文件时为空,互不影响。
    private(set) var categoryRecords: [String: [String: Record]]

    /// 可选自定义落盘路径（`nil` 表示纯内存测试实例，不碰用户本地文件）。
    @ObservationIgnored private let storageURL: URL?
    @ObservationIgnored private let categoriesStorageURL: URL?

    private init() {
        self.storageURL = Self.defaultFileURL
        self.categoriesStorageURL = Self.defaultCategoriesFileURL
        self.records = Self.load(from: Self.defaultFileURL)
        self.categoryRecords = Self.loadCategories(from: Self.defaultCategoriesFileURL)
    }

    /// 供单元测试创建隔离实例（默认纯内存，不污染 `syncedDataDir`）。
    init(storageURL: URL?, categoriesStorageURL: URL? = nil) {
        self.storageURL = storageURL
        self.categoriesStorageURL = categoriesStorageURL
        self.records = storageURL.map(Self.load(from:)) ?? [:]
        self.categoryRecords = categoriesStorageURL.map(Self.loadCategories(from:)) ?? [:]
    }

    /// 拼模型键:`providerKind::model`。与 `UsageStore` 保持一致。
    static func key(providerKind: ProviderKind, model: String) -> String {
        "\(providerKind.rawValue)::\(model)"
    }

    /// 拆模型键回 (providerKind 原始值, model)。
    static func splitKey(_ key: String) -> (providerKind: String, model: String) {
        let parts = key.components(separatedBy: "::")
        if parts.count >= 2 { return (parts[0], parts.dropFirst().joined(separator: "::")) }
        return ("unknown", key)
    }

    /// 记一场胜负。winner / loser 用模型键(`providerKind::model`)。
    /// winner == loser(同一模型对自己)时忽略,避免脏数据。
    /// 带 `category` 时同步累计分类别战绩(学习型路由的数据源);nil 则只记总榜(行为同旧版)。
    func record(winnerKey: String, loserKey: String, category: TaskCategory? = nil, at date: Date = Date()) {
        guard winnerKey != loserKey else { return }
        applyMatch(in: &records, winnerKey: winnerKey, loserKey: loserKey, at: date)
        persist()
        if let category {
            var bucket = categoryRecords[category.rawValue] ?? [:]
            applyMatch(in: &bucket, winnerKey: winnerKey, loserKey: loserKey, at: date)
            categoryRecords[category.rawValue] = bucket
            persistCategories()
        }
    }

    /// 查某 (模型, 类别) 对的战绩;没打过返回 nil。
    func categoryRecord(forModelKey key: String, category: TaskCategory) -> Record? {
        categoryRecords[category.rawValue]?[key]
    }

    /// 记一场平局(两家都 +1 draw,Elo 按 0.5 期望微调)。
    func recordDraw(_ aKey: String, _ bKey: String, category: TaskCategory? = nil, at date: Date = Date()) {
        guard aKey != bKey else { return }
        applyDraw(in: &records, aKey: aKey, bKey: bKey, at: date)
        persist()
        if let category {
            var bucket = categoryRecords[category.rawValue] ?? [:]
            applyDraw(in: &bucket, aKey: aKey, bKey: bKey, at: date)
            categoryRecords[category.rawValue] = bucket
            persistCategories()
        }
    }

    /// 记录用户/系统隐式反馈信号（复制/收藏/交付正反馈；换模型重答/级联升级/失败负反馈）。
    func recordImplicitSignal(
        _ signal: ImplicitFeedbackSignal,
        modelKey: String,
        category: TaskCategory? = nil,
        weight: Double? = nil,
        at date: Date = Date()
    ) {
        let w = weight ?? signal.defaultWeight
        guard w != 0 else { return }
        applyImplicit(in: &records, modelKey: modelKey, weight: w, at: date)
        persist()
        if let category {
            var bucket = categoryRecords[category.rawValue] ?? [:]
            applyImplicit(in: &bucket, modelKey: modelKey, weight: w, at: date)
            categoryRecords[category.rawValue] = bucket
            persistCategories()
        }
    }

    /// 便捷重载：直接传 `(providerKind, model)` 记录隐式信号。
    func recordImplicitSignal(
        _ signal: ImplicitFeedbackSignal,
        providerKind: ProviderKind,
        model: String,
        category: TaskCategory? = nil,
        weight: Double? = nil,
        at date: Date = Date()
    ) {
        recordImplicitSignal(
            signal,
            modelKey: Self.key(providerKind: providerKind, model: model),
            category: category,
            weight: weight,
            at: date
        )
    }

    /// 将擂台（Tournament）单场或多场淘汰赛结果写入排行榜与 Elo。
    func recordTournamentMatches(
        _ matches: [(winnerKey: String, loserKey: String)],
        category: TaskCategory? = nil,
        at date: Date = Date()
    ) {
        guard !matches.isEmpty else { return }
        var changed = false
        for match in matches where match.winnerKey != match.loserKey {
            applyMatch(in: &records, winnerKey: match.winnerKey, loserKey: match.loserKey, at: date)
            if let category {
                var bucket = categoryRecords[category.rawValue] ?? [:]
                applyMatch(in: &bucket, winnerKey: match.winnerKey, loserKey: match.loserKey, at: date)
                categoryRecords[category.rawValue] = bucket
            }
            changed = true
        }
        guard changed else { return }
        persist()
        if category != nil { persistCategories() }
    }

    /// 将议会（Council）多模型投票结果转化为两两胜负写入排行榜与 Elo。
    /// 返回写入的两两对局场数。
    @discardableResult
    func recordCouncilVote(
        _ vote: CouncilVote,
        panel: [ProviderConfig],
        category: TaskCategory? = nil,
        at date: Date = Date()
    ) -> Int {
        let scored: [(key: String, total: Int)] = panel.compactMap { cfg in
            guard let s = vote.scores[cfg.id.uuidString] else { return nil }
            return (Self.key(providerKind: cfg.kind, model: cfg.model), s.total)
        }
        guard scored.count >= 2 else { return 0 }

        var recordedPairs = 0
        for i in 0..<scored.count {
            for j in (i + 1)..<scored.count {
                let lhs = scored[i]
                let rhs = scored[j]
                guard lhs.key != rhs.key else { continue }
                if lhs.total > rhs.total {
                    applyMatch(in: &records, winnerKey: lhs.key, loserKey: rhs.key, at: date)
                    if let category {
                        var bucket = categoryRecords[category.rawValue] ?? [:]
                        applyMatch(in: &bucket, winnerKey: lhs.key, loserKey: rhs.key, at: date)
                        categoryRecords[category.rawValue] = bucket
                    }
                    recordedPairs += 1
                } else if rhs.total > lhs.total {
                    applyMatch(in: &records, winnerKey: rhs.key, loserKey: lhs.key, at: date)
                    if let category {
                        var bucket = categoryRecords[category.rawValue] ?? [:]
                        applyMatch(in: &bucket, winnerKey: rhs.key, loserKey: lhs.key, at: date)
                        categoryRecords[category.rawValue] = bucket
                    }
                    recordedPairs += 1
                } else {
                    applyDraw(in: &records, aKey: lhs.key, bKey: rhs.key, at: date)
                    if let category {
                        var bucket = categoryRecords[category.rawValue] ?? [:]
                        applyDraw(in: &bucket, aKey: lhs.key, bKey: rhs.key, at: date)
                        categoryRecords[category.rawValue] = bucket
                    }
                    recordedPairs += 1
                }
            }
        }
        if recordedPairs > 0 {
            persist()
            if category != nil { persistCategories() }
        }
        return recordedPairs
    }

    /// 抹掉全部战绩(总榜 + 分类别)。
    func reset() {
        records = [:]
        categoryRecords = [:]
        persist()
        persistCategories()
    }

    /// 重新扫盘加载(iCloud 同步刷新时调用)。
    func reload() {
        if let storageURL { records = Self.load(from: storageURL) }
        if let categoriesStorageURL { categoryRecords = Self.loadCategories(from: categoriesStorageURL) }
    }

    // MARK: - 内部 Elo + 时间衰减更新

    private func applyMatch(in map: inout [String: Record], winnerKey: String, loserKey: String, at date: Date) {
        var w = map[winnerKey] ?? Record()
        var l = map[loserKey] ?? Record()

        w.decayCounters(to: date)
        l.decayCounters(to: date)

        let expectedW = 1.0 / (1.0 + pow(10.0, (l.elo - w.elo) / 400.0))
        let delta = Self.eloKFactor * (1.0 - expectedW)
        w.elo += delta
        l.elo -= delta

        w.wins += 1
        w.decayedWins += 1.0
        w.lastMatchAt = date

        l.losses += 1
        l.decayedLosses += 1.0
        l.lastMatchAt = date

        map[winnerKey] = w
        map[loserKey] = l
    }

    private func applyDraw(in map: inout [String: Record], aKey: String, bKey: String, at date: Date) {
        var a = map[aKey] ?? Record()
        var b = map[bKey] ?? Record()

        a.decayCounters(to: date)
        b.decayCounters(to: date)

        let expectedA = 1.0 / (1.0 + pow(10.0, (b.elo - a.elo) / 400.0))
        let delta = Self.eloKFactor * (0.5 - expectedA)
        a.elo += delta
        b.elo -= delta

        a.draws += 1
        a.lastMatchAt = date
        b.draws += 1
        b.lastMatchAt = date

        map[aKey] = a
        map[bKey] = b
    }

    private func applyImplicit(in map: inout [String: Record], modelKey: String, weight: Double, at date: Date) {
        var rec = map[modelKey] ?? Record()
        rec.decayCounters(to: date)
        if weight > 0 {
            rec.implicitPositive += weight
        } else {
            rec.implicitNegative += abs(weight)
        }
        // 隐式信号对 Elo 做温和微调（K 系数减半），避免噪声剧烈震荡。
        rec.elo = max(800.0, min(2400.0, rec.elo + weight * (Self.eloKFactor * 0.5)))
        rec.lastMatchAt = date
        map[modelKey] = rec
    }

    // MARK: - 聚合查询(给 UI 用)

    /// 按胜率降序、再按 Elo / 对战数降序排出的榜单行(只含至少打过一场的模型)。
    var standings: [Standing] {
        records.compactMap { key, rec -> Standing? in
            guard rec.total > 0 else { return nil }
            let (providerRaw, model) = Self.splitKey(key)
            return Standing(
                key: key,
                providerKind: ProviderKind(rawValue: providerRaw),
                model: model,
                record: rec
            )
        }
        .sorted { lhs, rhs in
            if lhs.record.winRate != rhs.record.winRate {
                return lhs.record.winRate > rhs.record.winRate
            }
            if lhs.record.elo != rhs.record.elo {
                return lhs.record.elo > rhs.record.elo
            }
            return lhs.record.total > rhs.record.total
        }
    }

    /// 参与统计的模型数(至少打过一场)。
    var modelCount: Int {
        records.values.filter { $0.total > 0 }.count
    }

    /// 累计裁判判定场次(每场判定算一次:胜者+败者各记一笔,这里取胜场总和=判定场数)。
    var totalMatches: Int {
        records.values.reduce(0) { $0 + $1.wins }
    }

    // MARK: - 持久化

    private static var defaultFileURL: URL {
        Platform.syncedDataDir.appendingPathComponent("leaderboard.json")
    }

    /// 分类别战绩单独一个文件 — 总榜 JSON 结构不动,旧版本 app 读不到新文件也不受影响。
    private static var defaultCategoriesFileURL: URL {
        Platform.syncedDataDir.appendingPathComponent("leaderboard-categories.json")
    }

    private func persist() {
        guard let storageURL,
              let data = try? JSONEncoder().encode(records) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }

    private func persistCategories() {
        guard let categoriesStorageURL,
              let data = try? JSONEncoder().encode(categoryRecords) else { return }
        try? data.write(to: categoriesStorageURL, options: .atomic)
    }

    private static func load(from url: URL) -> [String: Record] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: Record].self, from: data) else {
            return [:]
        }
        return decoded
    }

    private static func loadCategories(from url: URL) -> [String: [String: Record]] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [String: Record]].self, from: data) else {
            return [:]
        }
        return decoded
    }
}

extension ModelLeaderboardStore {
    /// 单个模型的累计战绩（含 Elo、时间衰减胜场与隐式反馈）。
    struct Record: Codable, Hashable, Sendable {
        var wins: Int = 0
        var losses: Int = 0
        var draws: Int = 0
        /// Elo 等级分（初始 1500）。
        var elo: Double = ModelLeaderboardStore.defaultElo
        /// 时间衰减累计胜场。
        var decayedWins: Double = 0
        /// 时间衰减累计负场。
        var decayedLosses: Double = 0
        /// 隐式正向反馈权重累计。
        var implicitPositive: Double = 0
        /// 隐式负向反馈权重累计。
        var implicitNegative: Double = 0
        /// 最近一次记录时间。
        var lastMatchAt: Date? = nil

        var total: Int { wins + losses + draws }
        /// 原始胜率(平局不计入分母)。无胜负场时为 0。
        var winRate: Double {
            let decisive = wins + losses
            return decisive == 0 ? 0 : Double(wins) / Double(decisive)
        }

        /// 有效样本量（显式场次 + 隐式信号权重）。
        var effectiveSamples: Double {
            Double(total) + implicitPositive + implicitNegative
        }

        /// 把衰减计数按时间流逝推进到 `date`（老数据首次更新时从 wins/losses 初始化）。
        mutating func decayCounters(to date: Date, halfLifeDays: Double = ModelLeaderboardStore.defaultHalfLifeDays) {
            if decayedWins == 0 && decayedLosses == 0 && (wins > 0 || losses > 0) {
                decayedWins = Double(wins)
                decayedLosses = Double(losses)
            }
            guard let last = lastMatchAt else { return }
            let elapsedDays = max(0, date.timeIntervalSince(last)) / 86_400.0
            guard elapsedDays > 0 else { return }
            let factor = pow(0.5, elapsedDays / max(1.0, halfLifeDays))
            decayedWins *= factor
            decayedLosses *= factor
            implicitPositive *= factor
            implicitNegative *= factor
        }

        /// 计算截至 `now` 的时间衰减平滑胜率（0...1）；时间越久越向中性先验 0.5 收缩。
        func timeDecayedWinRate(
            asOf now: Date = Date(),
            halfLifeDays: Double = ModelLeaderboardStore.defaultHalfLifeDays,
            priorWeight: Double = 1.0
        ) -> Double {
            let baseW = (decayedWins > 0 || decayedLosses > 0) ? decayedWins : Double(wins)
            let baseL = (decayedWins > 0 || decayedLosses > 0) ? decayedLosses : Double(losses)
            let decay: Double
            if let last = lastMatchAt {
                let elapsedDays = max(0, now.timeIntervalSince(last)) / 86_400.0
                decay = pow(0.5, elapsedDays / max(1.0, halfLifeDays))
            } else {
                decay = 1.0
            }
            let effW = (baseW + implicitPositive) * decay
            let effL = (baseL + implicitNegative) * decay
            let denom = effW + effL + priorWeight
            guard denom > 0 else { return 0.5 }
            return (effW + 0.5 * priorWeight) / denom
        }

        /// 将 Elo 归一化到 (0, 1) 区间（1500 → 0.5）。
        var normalizedElo: Double {
            1.0 / (1.0 + exp(-(elo - ModelLeaderboardStore.defaultElo) / 180.0))
        }

        init(wins: Int = 0,
             losses: Int = 0,
             draws: Int = 0,
             elo: Double = ModelLeaderboardStore.defaultElo,
             decayedWins: Double = 0,
             decayedLosses: Double = 0,
             implicitPositive: Double = 0,
             implicitNegative: Double = 0,
             lastMatchAt: Date? = nil) {
            self.wins = wins
            self.losses = losses
            self.draws = draws
            self.elo = elo
            self.decayedWins = decayedWins
            self.decayedLosses = decayedLosses
            self.implicitPositive = implicitPositive
            self.implicitNegative = implicitNegative
            self.lastMatchAt = lastMatchAt
        }

        // 旧 JSON 缺键时容错(否则整份榜单解码失败被清空)。
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.wins = try c.decodeIfPresent(Int.self, forKey: .wins) ?? 0
            self.losses = try c.decodeIfPresent(Int.self, forKey: .losses) ?? 0
            self.draws = try c.decodeIfPresent(Int.self, forKey: .draws) ?? 0
            self.elo = try c.decodeIfPresent(Double.self, forKey: .elo) ?? ModelLeaderboardStore.defaultElo
            self.decayedWins = try c.decodeIfPresent(Double.self, forKey: .decayedWins) ?? 0
            self.decayedLosses = try c.decodeIfPresent(Double.self, forKey: .decayedLosses) ?? 0
            self.implicitPositive = try c.decodeIfPresent(Double.self, forKey: .implicitPositive) ?? 0
            self.implicitNegative = try c.decodeIfPresent(Double.self, forKey: .implicitNegative) ?? 0
            self.lastMatchAt = try c.decodeIfPresent(Date.self, forKey: .lastMatchAt)
        }
    }

    /// 排好序、带展示信息的一行榜单。
    struct Standing: Identifiable, Hashable, Sendable {
        let key: String
        let providerKind: ProviderKind?
        let model: String
        let record: Record

        var id: String { key }
    }
}
