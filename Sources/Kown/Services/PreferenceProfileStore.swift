import Foundation
import Observation

/// 用户隐式行为反馈信号（无需显式投票，自动沉淀个人偏好与模型实战表现）。
enum ImplicitFeedbackSignal: String, Codable, CaseIterable, Sendable {
    /// 用户复制了该模型的回答（轻量正反馈）。
    case copyAnswer
    /// 用户收藏 / 标星了该模型的回答（较强正反馈）。
    case favoriteAnswer
    /// 用户将该回答转为交付物 / 导出保存（强正反馈）。
    case createDeliverable
    /// 用户对结果不满意，换其他模型重答（负反馈）。
    case retryWithOtherModel
    /// 省钱级联裁判判定初答不达标，自动升级旗舰重答（负反馈）。
    case cascadeEscalated
    /// 请求调用失败或超时（轻量负反馈，同时记入健康度）。
    case requestFailed

    var isPositive: Bool {
        switch self {
        case .copyAnswer, .favoriteAnswer, .createDeliverable:
            return true
        case .retryWithOtherModel, .cascadeEscalated, .requestFailed:
            return false
        }
    }

    /// 默认隐式反馈权重（正数表示正向加分，负数表示负向扣分），
    /// 数值小于 1.0 以确保显式盲测投票仍具更高权重，但高频隐式行为能稳定收敛偏好。
    var defaultWeight: Double {
        switch self {
        case .copyAnswer:          return 0.35
        case .favoriteAnswer:      return 0.70
        case .createDeliverable:   return 0.85
        case .retryWithOtherModel: return -0.60
        case .cascadeEscalated:    return -0.50
        case .requestFailed:       return -0.40
        }
    }
}

/// 个人口味偏好画像 —— 由「盲测」(`BlindTasteTestView`)与用户隐式反馈累积:
/// 同一问题两个**匿名**模型各出答案,**用户**亲自选更好的那个,按任务类别(`TaskCategory`)记成 win / loss;
/// 同时通过 `recordImplicitSignal` 吸收复制/收藏/交付正反馈与换模型重答/级联升级负反馈。
///
/// 与 `ModelLeaderboardStore`(裁判模型判定的客观胜率)是两套并行数据:
/// 这里记的是**用户主观偏好**,数据源是人的盲选与行为信号,落在单独的文件,互不污染。
/// 模型键 = `providerKind::model`(与 `ModelLeaderboardStore` / `UsageStore` 同构)。
///
/// 持久化:`Platform.syncedDataDir/preference-profile.json`(随 iCloud 同步),
/// @MainActor + JSONEncoder + .atomic,与 `ModelLeaderboardStore` 完全一致的范式。
@Observable
@MainActor
final class PreferenceProfileStore {
    static let shared = PreferenceProfileStore()

    /// 分类别偏好:任务类别 rawValue → (模型键 → 偏好战绩)。
    private(set) var categoryRecords: [String: [String: Record]]

    /// 可选自定义落盘路径（`nil` 表示纯内存测试实例，不碰用户本地文件）。
    @ObservationIgnored private let storageURL: URL?

    private init() {
        self.storageURL = Self.defaultFileURL
        self.categoryRecords = Self.load(from: Self.defaultFileURL)
    }

    /// 供单元测试创建隔离实例（默认纯内存，不污染 `syncedDataDir`）。
    init(storageURL: URL?) {
        self.storageURL = storageURL
        self.categoryRecords = storageURL.map(Self.load(from:)) ?? [:]
    }

    /// 拼模型键:`providerKind::model`。与 `ModelLeaderboardStore` 保持一致。
    static func key(providerKind: ProviderKind, model: String) -> String {
        "\(providerKind.rawValue)::\(model)"
    }

    /// 拆模型键回 (providerKind 原始值, model)。
    static func splitKey(_ key: String) -> (providerKind: String, model: String) {
        let parts = key.components(separatedBy: "::")
        if parts.count >= 2 { return (parts[0], parts.dropFirst().joined(separator: "::")) }
        return ("unknown", key)
    }

    /// 记一次盲测裁决:用户在某类别下选了 winnerKey 胜过 loserKey。
    /// winner == loser 时忽略(脏数据)。
    func recordVote(winnerKey: String, loserKey: String, category: TaskCategory, at date: Date = Date()) {
        guard winnerKey != loserKey else { return }
        var bucket = categoryRecords[category.rawValue] ?? [:]
        var w = bucket[winnerKey] ?? Record()
        w.wins += 1
        w.lastUpdatedAt = date
        bucket[winnerKey] = w
        var l = bucket[loserKey] ?? Record()
        l.losses += 1
        l.lastUpdatedAt = date
        bucket[loserKey] = l
        categoryRecords[category.rawValue] = bucket
        persist()
    }

    /// 记一次「难分伯仲」(两家都 +1 draw)。
    func recordTie(_ aKey: String, _ bKey: String, category: TaskCategory, at date: Date = Date()) {
        guard aKey != bKey else { return }
        var bucket = categoryRecords[category.rawValue] ?? [:]
        var a = bucket[aKey] ?? Record()
        a.draws += 1
        a.lastUpdatedAt = date
        bucket[aKey] = a
        var b = bucket[bKey] ?? Record()
        b.draws += 1
        b.lastUpdatedAt = date
        bucket[bKey] = b
        categoryRecords[category.rawValue] = bucket
        persist()
    }

    /// 记录用户隐式反馈信号（复制/收藏/交付正反馈；换模型重答/级联升级负反馈）。
    func recordImplicitSignal(
        _ signal: ImplicitFeedbackSignal,
        modelKey: String,
        category: TaskCategory,
        weight: Double? = nil,
        at date: Date = Date()
    ) {
        let effectiveWeight = weight ?? signal.defaultWeight
        guard effectiveWeight != 0 else { return }
        var bucket = categoryRecords[category.rawValue] ?? [:]
        var rec = bucket[modelKey] ?? Record()
        if effectiveWeight > 0 {
            rec.implicitPositive += effectiveWeight
        } else {
            rec.implicitNegative += abs(effectiveWeight)
        }
        rec.lastUpdatedAt = date
        bucket[modelKey] = rec
        categoryRecords[category.rawValue] = bucket
        persist()
    }

    /// 便捷重载：直接传 `(providerKind, model)` 记录隐式偏好信号。
    func recordImplicitSignal(
        _ signal: ImplicitFeedbackSignal,
        providerKind: ProviderKind,
        model: String,
        category: TaskCategory,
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

    /// 查某 (模型, 类别) 对的偏好战绩;没投过返回 nil。
    func record(forModelKey key: String, category: TaskCategory) -> Record? {
        categoryRecords[category.rawValue]?[key]
    }

    /// 某类别下、给定候选模型键集合里,按偏好胜率挑「用户最偏好」的一个。
    /// 仅在样本量达到 `minSamples` 的候选里挑;没有够样本的候选返回 nil(调用方据此回退默认行为)。
    func preferredKey(category: TaskCategory, among candidateKeys: [String], minSamples: Int) -> String? {
        let bucket = categoryRecords[category.rawValue] ?? [:]
        var best: (key: String, rate: Double, samples: Double)? = nil
        for key in candidateKeys {
            guard let rec = bucket[key], rec.effectiveSamples >= Double(minSamples),
                  rec.effectiveWins + rec.effectiveLosses > 0 else { continue }
            let rate = rec.weightedPreferenceRate
            if best == nil || rate > best!.rate || (rate == best!.rate && rec.effectiveSamples > best!.samples) {
                best = (key, rate, rec.effectiveSamples)
            }
        }
        return best?.key
    }

    /// 抹掉全部偏好数据。
    func reset() {
        categoryRecords = [:]
        persist()
    }

    /// 重新扫盘加载(iCloud 同步刷新时调用)。
    func reload() {
        guard let storageURL else { return }
        categoryRecords = Self.load(from: storageURL)
    }

    // MARK: - 聚合查询(给 UI 用)

    /// 累计盲测裁决场数(每次裁决 winner+loser 各记一笔,这里取所有类别 wins 之和 = 裁决次数)。
    var totalVotes: Int {
        categoryRecords.values.reduce(0) { acc, bucket in
            acc + bucket.values.reduce(0) { $0 + $1.wins }
        }
    }

    /// 某类别按偏好胜率降序、再按场数降序排出的榜单行(只含至少投过一次或有隐式反馈的模型)。
    func standings(category: TaskCategory) -> [Standing] {
        let bucket = categoryRecords[category.rawValue] ?? [:]
        return bucket.compactMap { key, rec -> Standing? in
            guard rec.effectiveSamples > 0 else { return nil }
            let (providerRaw, model) = Self.splitKey(key)
            return Standing(key: key, providerKind: ProviderKind(rawValue: providerRaw),
                            model: model, record: rec)
        }
        .sorted { lhs, rhs in
            if lhs.record.weightedPreferenceRate != rhs.record.weightedPreferenceRate {
                return lhs.record.weightedPreferenceRate > rhs.record.weightedPreferenceRate
            }
            return lhs.record.effectiveSamples > rhs.record.effectiveSamples
        }
    }

    /// 参与统计的类别(至少有一条记录)。
    var nonEmptyCategories: [TaskCategory] {
        TaskCategory.allCases.filter { !(categoryRecords[$0.rawValue]?.isEmpty ?? true) }
    }

    // MARK: - 持久化

    private static var defaultFileURL: URL {
        Platform.syncedDataDir.appendingPathComponent("preference-profile.json")
    }

    private func persist() {
        guard let storageURL,
              let data = try? JSONEncoder().encode(categoryRecords) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }

    private static func load(from url: URL) -> [String: [String: Record]] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [String: Record]].self, from: data) else {
            return [:]
        }
        return decoded
    }
}

extension PreferenceProfileStore {
    /// 单个模型在某类别下的偏好战绩（显式盲测 + 隐式反馈权重）。
    struct Record: Codable, Hashable, Sendable {
        var wins: Int = 0
        var losses: Int = 0
        var draws: Int = 0
        /// 累计隐式正向权重（复制 / 收藏 / 交付）。
        var implicitPositive: Double = 0
        /// 累计隐式负向权重（换模型重答 / 级联升级 / 失败）。
        var implicitNegative: Double = 0
        /// 最近一次更新时间戳，用于时间衰减。
        var lastUpdatedAt: Date? = nil

        var total: Int { wins + losses + draws }
        /// 仅显式盲测的偏好胜率(平局不计入分母)。无胜负场时为 0。
        var preferenceRate: Double {
            let decisive = wins + losses
            return decisive == 0 ? 0 : Double(wins) / Double(decisive)
        }

        /// 融合显式投票与隐式反馈的有效正向分。
        var effectiveWins: Double { Double(wins) + implicitPositive }
        /// 融合显式投票与隐式反馈的有效负向分。
        var effectiveLosses: Double { Double(losses) + implicitNegative }
        /// 有效总样本量（显式场次 + 隐式权重绝对值之和）。
        var effectiveSamples: Double { Double(total) + implicitPositive + implicitNegative }

        /// 融合隐式反馈的偏好胜率（0...1）；无有效信号返回 0。
        var weightedPreferenceRate: Double {
            let denom = effectiveWins + effectiveLosses
            return denom <= 0 ? 0 : effectiveWins / denom
        }

        /// 带置信度平滑与时间衰减的偏好分（0...1；样本少或过期时向中性 0.5 收缩）。
        func decayedPreferenceScore(asOf now: Date = Date(), halfLifeDays: Double = 45.0, priorWeight: Double = 1.5) -> Double {
            let decay: Double
            if let lastUpdatedAt {
                let elapsedDays = max(0, now.timeIntervalSince(lastUpdatedAt)) / 86_400.0
                decay = pow(0.5, elapsedDays / max(1.0, halfLifeDays))
            } else {
                decay = 1.0
            }
            let pos = effectiveWins * decay
            let neg = effectiveLosses * decay
            let totalWeight = pos + neg + priorWeight
            guard totalWeight > 0 else { return 0.5 }
            return (pos + 0.5 * priorWeight) / totalWeight
        }

        init(wins: Int = 0,
             losses: Int = 0,
             draws: Int = 0,
             implicitPositive: Double = 0,
             implicitNegative: Double = 0,
             lastUpdatedAt: Date? = nil) {
            self.wins = wins
            self.losses = losses
            self.draws = draws
            self.implicitPositive = implicitPositive
            self.implicitNegative = implicitNegative
            self.lastUpdatedAt = lastUpdatedAt
        }

        // 旧 JSON 缺键时容错。
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.wins = try c.decodeIfPresent(Int.self, forKey: .wins) ?? 0
            self.losses = try c.decodeIfPresent(Int.self, forKey: .losses) ?? 0
            self.draws = try c.decodeIfPresent(Int.self, forKey: .draws) ?? 0
            self.implicitPositive = try c.decodeIfPresent(Double.self, forKey: .implicitPositive) ?? 0
            self.implicitNegative = try c.decodeIfPresent(Double.self, forKey: .implicitNegative) ?? 0
            self.lastUpdatedAt = try c.decodeIfPresent(Date.self, forKey: .lastUpdatedAt)
        }
    }

    /// 排好序、带展示信息的一行偏好榜单。
    struct Standing: Identifiable, Hashable, Sendable {
        let key: String
        let providerKind: ProviderKind?
        let model: String
        let record: Record

        var id: String { key }
    }
}

/// 个人偏好路由 —— 与 `CostRouter`(客观胜率 + 省钱)并列的**主观偏好**路由层。
/// 在当前 provider 所属 vendor 的已知模型里,按**本人盲测画像**(`PreferenceProfileStore`)挑
/// 「在该任务类别下我最偏爱」的那个 model。样本不足((模型,类别) 对不满 `minSamples` 票)时
/// 返回原 config(reason = nil),保证开关行为可回退。
enum PreferenceRouter {
    /// (模型, 类别) 对至少要投满的票数,不够不参与个人路由(避免一两票就改判)。
    static let minSamples = 3

    struct Decision {
        var config: ProviderConfig
        var category: TaskCategory
        var changed: Bool
        /// 非 nil 表示本次按个人画像做了选择(中文理由,落进 `Turn.routeNote` 展示)。
        var reason: String?
    }

    /// 按个人画像 + 类别选模型。
    @MainActor
    static func route(_ config: ProviderConfig, prompt: String) -> Decision {
        let category = TaskCategory.classify(prompt)
        // 候选 = 该 vendor 已知模型 ∪ 当前 model(确保当前 model 也在候选里参与比较)。
        var models = ProviderModelCatalog.knownModels(for: config)
        if !models.contains(config.model) { models.append(config.model) }
        guard models.count > 1 else {
            return Decision(config: config, category: category, changed: false, reason: nil)
        }
        let keys = models.map { PreferenceProfileStore.key(providerKind: config.kind, model: $0) }
        guard let preferredKey = PreferenceProfileStore.shared.preferredKey(
            category: category, among: keys, minSamples: minSamples) else {
            return Decision(config: config, category: category, changed: false, reason: nil)
        }
        let (_, preferredModel) = PreferenceProfileStore.splitKey(preferredKey)
        let rec = PreferenceProfileStore.shared.record(forModelKey: preferredKey, category: category)
        let ratePct = Int(((rec?.weightedPreferenceRate ?? 0) * 100).rounded())
        let sampleCount = Int((rec?.effectiveSamples ?? 0).rounded())
        let reason = "个人偏好:\(category.label) · 你更常选 \(preferredModel)(偏好 \(ratePct)%,\(sampleCount) 样本)"

        guard preferredModel != config.model else {
            return Decision(config: config, category: category, changed: false, reason: reason)
        }
        var copy = config
        copy.model = preferredModel
        return Decision(config: copy, category: category, changed: true, reason: reason)
    }
}
