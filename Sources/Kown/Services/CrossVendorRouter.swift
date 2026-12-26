import Foundation

/// 跨厂商智能路由策略档位。
enum RoutingStrategy: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 综合质量、个人偏好、成本与响应速度的均衡推荐。
    case balanced
    /// 极致省钱：优先低单价 / 本地免费模型，同时兼顾基本可用性与健康度。
    case lowestCost
    /// 速度优先：优先低延迟与轻量高吞吐模型。
    case fastest
    /// 质量优先：优先排行榜高 Elo / 高衰减胜率与旗舰档位模型。
    case highestQuality
    /// 个人口味优先：优先本人盲测画像与隐式正反馈最高的模型。
    case personalTaste

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .balanced:       return "均衡推荐"
        case .lowestCost:     return "极致省钱"
        case .fastest:        return "速度优先"
        case .highestQuality: return "质量优先"
        case .personalTaste:  return "个人口味优先"
        }
    }

    var subtitle: String {
        switch self {
        case .balanced:       return "兼顾质量、偏好、成本与速度"
        case .lowestCost:     return "优先更低 Token 单价或本地免费模型"
        case .fastest:        return "优先首包快、低延迟的高速模型"
        case .highestQuality: return "优先胜率榜高 Elo 与旗舰能力模型"
        case .personalTaste:  return "优先你的盲测画像与高频采纳模型"
        }
    }

    var symbolName: String {
        switch self {
        case .balanced:       return "scale.3d"
        case .lowestCost:     return "yensign.circle"
        case .fastest:        return "bolt.fill"
        case .highestQuality: return "crown.fill"
        case .personalTaste:  return "heart.fill"
        }
    }

    /// 各策略下 (质量, 个人偏好, 成本优势, 速度) 的权重向量（和为 1.0）。
    var weights: (quality: Double, preference: Double, cost: Double, speed: Double) {
        switch self {
        case .balanced:       return (0.35, 0.25, 0.25, 0.15)
        case .lowestCost:     return (0.15, 0.10, 0.60, 0.15)
        case .fastest:        return (0.15, 0.10, 0.15, 0.60)
        case .highestQuality: return (0.65, 0.20, 0.05, 0.10)
        case .personalTaste:  return (0.20, 0.65, 0.05, 0.10)
        }
    }
}

/// 跨厂商自学习智能路由器。
///
/// 突破 `PreferenceRouter` / `CostRouter` 只能在单个 `ProviderConfig` 内部换子模型的限制：
/// 面向全部已启用的非 CLI 厂商，综合计算：
/// 1) 任务分类个人偏好分（`PreferenceProfileStore` 盲测 + 隐式反馈）；
/// 2) 排行榜 Elo + 时间衰减胜率 + 任务难度/档位先验（`ModelLeaderboardStore`）；
/// 3) 归一化 Token 成本优势（`ProviderModelCatalog` 单价表 + 本地免费优先）；
/// 4) 响应速度（实测延迟或模型档位启发式）；
/// 5) 近期节点健康度（自动降权并绕开近期高频失败或体检失败的节点）。
enum CrossVendorRouter {

    // MARK: - 近期节点健康追踪

    /// 单个模型节点的执行健康追踪器（滑动窗口统计近期成功率与延迟）。
    @MainActor
    final class HealthTracker {
        static let shared = HealthTracker()

        struct Outcome: Sendable, Hashable {
            let succeeded: Bool
            let latencyMS: Double?
            let reason: String?
            let timestamp: Date
        }

        /// 模型键（`providerKind::model` 或 providerID）→ 近期执行记录（最多保留 `windowSize` 条）。
        private var history: [String: [Outcome]] = [:]
        let windowSize: Int
        let windowTTLSeconds: TimeInterval

        init(windowSize: Int = 10, windowTTLSeconds: TimeInterval = 30 * 60) {
            self.windowSize = max(3, windowSize)
            self.windowTTLSeconds = max(60, windowTTLSeconds)
        }

        static func nodeKey(for config: ProviderConfig) -> String {
            "\(config.id.uuidString)::\(config.kind.rawValue)::\(config.model)"
        }

        static func modelKey(for config: ProviderConfig) -> String {
            ModelLeaderboardStore.key(providerKind: config.kind, model: config.model)
        }

        func recordSuccess(for config: ProviderConfig, latencyMS: Double? = nil, at date: Date = Date()) {
            append(Outcome(succeeded: true, latencyMS: latencyMS, reason: nil, timestamp: date),
                   forKey: Self.nodeKey(for: config))
            append(Outcome(succeeded: true, latencyMS: latencyMS, reason: nil, timestamp: date),
                   forKey: Self.modelKey(for: config))
        }

        func recordFailure(for config: ProviderConfig, reason: String? = nil, at date: Date = Date()) {
            append(Outcome(succeeded: false, latencyMS: nil, reason: reason, timestamp: date),
                   forKey: Self.nodeKey(for: config))
            append(Outcome(succeeded: false, latencyMS: nil, reason: reason, timestamp: date),
                   forKey: Self.modelKey(for: config))
        }

        func reset() {
            history = [:]
        }

        /// 计算节点近期健康度（0.05 ... 1.0）。
        /// 连续失败 ≥ 3 次或近期失败率 ≥ 70%（样本 ≥ 3）时视为严重降级，自动绕开。
        func healthScore(
            for config: ProviderConfig,
            report: ModelHealthReport? = nil,
            asOf now: Date = Date()
        ) -> (score: Double, isDegraded: Bool, recentFailures: Int) {
            let outcomes = recentOutcomes(for: config, asOf: now)
            var score = 1.0
            var degraded = false
            var failures = 0

            if let report {
                switch report.status {
                case .failed:
                    score = min(score, 0.12)
                    degraded = true
                case .warning:
                    score = min(score, 0.78)
                case .ready, .skipped:
                    break
                }
            }

            if !outcomes.isEmpty {
                failures = outcomes.filter { !$0.succeeded }.count
                let total = outcomes.count
                let failureRate = Double(failures) / Double(total)

                // 统计尾部连续失败次数
                var consecutiveFailures = 0
                for item in outcomes.reversed() {
                    if !item.succeeded { consecutiveFailures += 1 } else { break }
                }

                if consecutiveFailures >= 3 || (total >= 3 && failureRate >= 0.70) {
                    score = min(score, 0.08)
                    degraded = true
                } else if consecutiveFailures == 2 {
                    score = min(score, 0.30)
                    degraded = true
                } else if failures > 0 {
                    // 轻微偶发失败做温和扣分
                    let successRate = 1.0 - failureRate
                    score = min(score, max(0.45, 0.50 + 0.50 * successRate))
                }
            }

            return (max(0.05, min(1.0, score)), degraded, failures)
        }

        /// 返回节点近期成功调用的平均延迟（毫秒）；无实测时回退 `ModelHealthReport.latencyMS`。
        func averageLatencyMS(
            for config: ProviderConfig,
            report: ModelHealthReport? = nil,
            asOf now: Date = Date()
        ) -> Double? {
            let latencies = recentOutcomes(for: config, asOf: now).compactMap { $0.succeeded ? $0.latencyMS : nil }
            if !latencies.isEmpty {
                return latencies.reduce(0, +) / Double(latencies.count)
            }
            return report?.latencyMS.map(Double.init)
        }

        private func recentOutcomes(for config: ProviderConfig, asOf now: Date) -> [Outcome] {
            let primary = history[Self.nodeKey(for: config)] ?? []
            let fallback = primary.isEmpty ? (history[Self.modelKey(for: config)] ?? []) : primary
            return fallback.filter { now.timeIntervalSince($0.timestamp) <= windowTTLSeconds }
        }

        private func append(_ outcome: Outcome, forKey key: String) {
            var list = history[key] ?? []
            list.append(outcome)
            if list.count > windowSize {
                list.removeFirst(list.count - windowSize)
            }
            history[key] = list
        }
    }

    // MARK: - 候选评分与路由决策

    /// 单个候选节点的详细打分拆解（便于可解释 UI 与单元测试验证）。
    struct CandidateScore: Identifiable, Hashable, Sendable {
        var id: String { "\(config.id.uuidString)::\(config.model)" }
        let config: ProviderConfig
        /// 最终综合得分（已乘以健康度门控）。
        let totalScore: Double
        /// 客观质量与排行榜得分（0...1）。
        let qualityScore: Double
        /// 个人口味偏好分（0...1）。
        let preferenceScore: Double
        /// 成本优势分（0...1，越高越省钱）。
        let costScore: Double
        /// 响应速度分（0...1，越高越快）。
        let speedScore: Double
        /// 近期健康度（0.05...1.0）。
        let healthScore: Double
        /// 是否因近期高频失败/体检失败被降权绕开。
        let isDegraded: Bool
        /// 估算单位成本（$/1M input+output）。
        let estimatedUnitPriceUSD: Double
    }

    /// 跨厂商路由最终决策结果。
    struct Decision: Sendable {
        let selected: ProviderConfig
        let strategy: RoutingStrategy
        let category: TaskCategory
        let difficulty: QuestionRouter.Difficulty
        /// 全部候选按综合分从高到低排好序的明细。
        let ranked: [CandidateScore]
        /// 一句话中文可解释理由（可直接落入 `Turn.routeNote`）。
        let reason: String
    }

    /// 可选工具：把每个已启用非 CLI 厂商展开为「该厂商所有已知子模型」的候选集合，
    /// 保留原 `ProviderConfig.id`（共用 API Key）。
    static func expandCatalogCandidates(from providers: [ProviderConfig]) -> [ProviderConfig] {
        var out: [ProviderConfig] = []
        var seen: Set<String> = []
        for cfg in providers where cfg.enabled && !cfg.kind.isCLI {
            var models = [cfg.model]
            for known in ProviderModelCatalog.knownModels(for: cfg) where !models.contains(known) {
                models.append(known)
            }
            for model in models {
                let dedupKey = "\(cfg.id.uuidString)::\(model)"
                guard seen.insert(dedupKey).inserted else { continue }
                var copy = cfg
                copy.model = model
                out.append(copy)
            }
        }
        return out
    }

    /// 跨厂商选择当前问题最合适的模型。
    ///
    /// - Parameters:
    ///   - prompt: 用户提问内容（纯启发式提取任务类别与难度，零额外模型调用）。
    ///   - candidates: 候选厂商配置（自动过滤掉未启用与 CLI 节点）。
    ///   - strategy: 路由策略档位（默认 `.balanced`）。
    ///   - leaderboard: 胜率榜/Elo 数据源（默认 `.shared`）。
    ///   - preferenceStore: 个人口味画像数据源（默认 `.shared`）。
    ///   - healthTracker: 近期失败率与延迟追踪器（默认 `.shared`）。
    ///   - healthReports: 可选的模型体检报告映射（来自 `AppViewModel.modelHealthReports`）。
    ///   - expandCatalogModels: 是否把每个厂商展开为其全部已知子模型一起参与跨厂商竞选（默认 `false`）。
    ///   - now: 评估基准时间（供时间衰减计算与测试注入）。
    @MainActor
    static func selectBest(
        prompt: String,
        candidates: [ProviderConfig],
        strategy: RoutingStrategy = .balanced,
        leaderboard: ModelLeaderboardStore = .shared,
        preferenceStore: PreferenceProfileStore = .shared,
        healthTracker: HealthTracker = .shared,
        healthReports: [UUID: ModelHealthReport] = [:],
        expandCatalogModels: Bool = false,
        now: Date = Date()
    ) -> Decision? {
        let eligibleBase = candidates.filter { $0.enabled && !$0.kind.isCLI }
        guard !eligibleBase.isEmpty else { return nil }

        let pool = expandCatalogModels ? expandCatalogCandidates(from: eligibleBase) : eligibleBase
        guard !pool.isEmpty else { return nil }

        let category = TaskCategory.classify(prompt)
        let difficulty = QuestionRouter.classify(prompt)
        let weights = strategy.weights

        // 预计算每个候选的价格对数，做池内归一化。
        let unitPrices = pool.map { CostRouter.estimatedUnitPriceUSD(for: $0) }
        let logPrices = unitPrices.map { log1p(max(0, $0)) }
        let minLog = logPrices.min() ?? 0
        let maxLog = logPrices.max() ?? 0
        let priceSpan = maxLog - minLog

        var scored: [CandidateScore] = []
        scored.reserveCapacity(pool.count)

        for (idx, cfg) in pool.enumerated() {
            let modelKey = ModelLeaderboardStore.key(providerKind: cfg.kind, model: cfg.model)
            let report = healthReports[cfg.id]

            // 1) 个人偏好分（任务类别优先）
            let prefScore: Double
            if let prefRec = preferenceStore.record(forModelKey: modelKey, category: category),
               prefRec.effectiveSamples > 0 {
                prefScore = prefRec.decayedPreferenceScore(asOf: now)
            } else {
                prefScore = 0.50
            }

            // 2) 客观质量分（排行榜分类别 Elo + 时间衰减胜率，叠加档位与难度先验）
            let qualityScore = computeQualityScore(
                config: cfg,
                modelKey: modelKey,
                category: category,
                difficulty: difficulty,
                leaderboard: leaderboard,
                now: now
            )

            // 3) 归一化成本优势分（越高越省钱）
            let costScore: Double
            if priceSpan > 0.0001 {
                costScore = 1.0 - (logPrices[idx] - minLog) / priceSpan
            } else {
                costScore = unitPrices[idx] == 0 ? 1.0 : 0.70
            }

            // 4) 响应速度分（实测延迟优先，无实测时用模型档位启发式）
            let speedScore = computeSpeedScore(
                config: cfg,
                observedLatencyMS: healthTracker.averageLatencyMS(for: cfg, report: report, asOf: now)
            )

            // 5) 健康度（严重故障节点大幅降权，保证有健康替代时自动绕开）
            let health = healthTracker.healthScore(for: cfg, report: report, asOf: now)

            let rawScore = weights.quality * qualityScore
                + weights.preference * prefScore
                + weights.cost * costScore
                + weights.speed * speedScore

            // 健康度门控：健康节点保持原分，降级节点按健康系数大幅压低。
            let healthMultiplier = health.isDegraded ? (health.score * 0.45) : (0.70 + 0.30 * health.score)
            let totalScore = rawScore * healthMultiplier

            scored.append(CandidateScore(
                config: cfg,
                totalScore: totalScore,
                qualityScore: qualityScore,
                preferenceScore: prefScore,
                costScore: costScore,
                speedScore: speedScore,
                healthScore: health.score,
                isDegraded: health.isDegraded,
                estimatedUnitPriceUSD: unitPrices[idx]
            ))
        }

        // 按总分降序排列；总分相同优先健康、再优先便宜、最后保持稳定顺序。
        scored.sort { lhs, rhs in
            if abs(lhs.totalScore - rhs.totalScore) > 1e-6 {
                return lhs.totalScore > rhs.totalScore
            }
            if lhs.isDegraded != rhs.isDegraded {
                return !lhs.isDegraded
            }
            if lhs.estimatedUnitPriceUSD != rhs.estimatedUnitPriceUSD {
                return lhs.estimatedUnitPriceUSD < rhs.estimatedUnitPriceUSD
            }
            return lhs.config.displayName < rhs.config.displayName
        }

        guard let best = scored.first else { return nil }
        let degradedCount = scored.filter(\.isDegraded).count
        let reason = buildReason(
            best: best,
            strategy: strategy,
            category: category,
            degradedBypassed: !best.isDegraded && degradedCount > 0 ? degradedCount : 0
        )

        return Decision(
            selected: best.config,
            strategy: strategy,
            category: category,
            difficulty: difficulty,
            ranked: scored,
            reason: reason
        )
    }

    // MARK: - 分项评分实现

    @MainActor
    private static func computeQualityScore(
        config: ProviderConfig,
        modelKey: String,
        category: TaskCategory,
        difficulty: QuestionRouter.Difficulty,
        leaderboard: ModelLeaderboardStore,
        now: Date
    ) -> Double {
        let tier = ModelTier.heuristic(config.model)
        let tierPrior: Double
        switch (tier, difficulty) {
        case (.flagship, .hard):   tierPrior = 0.88
        case (.flagship, .medium): tierPrior = 0.82
        case (.flagship, .easy):   tierPrior = 0.74
        case (.balanced, .hard):   tierPrior = 0.66
        case (.balanced, .medium): tierPrior = 0.72
        case (.balanced, .easy):   tierPrior = 0.70
        case (.budget, .hard):     tierPrior = 0.44
        case (.budget, .medium):   tierPrior = 0.56
        case (.budget, .easy):     tierPrior = 0.66
        }

        // 优先读分类别战绩，无分类别样本时退回总榜。
        let rec = leaderboard.categoryRecord(forModelKey: modelKey, category: category)
            ?? leaderboard.records[modelKey]
        guard let rec, rec.effectiveSamples > 0 else {
            return tierPrior
        }

        let eloNorm = rec.normalizedElo
        let decayedRate = rec.timeDecayedWinRate(asOf: now)
        let empirical = 0.55 * eloNorm + 0.45 * decayedRate

        // 随样本量平滑提高数据权重（0 → 0.80），避免 1 场偶然胜负完全盖过档位先验。
        let dataWeight = min(0.80, rec.effectiveSamples / (rec.effectiveSamples + 3.0))
        return (1.0 - dataWeight) * tierPrior + dataWeight * empirical
    }

    private static func computeSpeedScore(config: ProviderConfig, observedLatencyMS: Double?) -> Double {
        if let latency = observedLatencyMS, latency > 0 {
            // 500ms → ~0.83，2500ms → 0.50，10000ms → 0.20
            return max(0.05, min(1.0, 1.0 / (1.0 + latency / 2500.0)))
        }
        if config.kind.isAppleFM { return 0.90 }
        let lower = config.model.lowercased()
        if lower.contains("nano") || lower.contains("flash-lite") || lower.contains("haiku") {
            return 0.92
        }
        if lower.contains("reasoner") || lower.contains("o3-pro") || lower.contains("opus") {
            return 0.34
        }
        switch ModelTier.heuristic(config.model) {
        case .budget:   return 0.86
        case .balanced: return 0.65
        case .flagship: return 0.42
        }
    }

    private static func buildReason(
        best: CandidateScore,
        strategy: RoutingStrategy,
        category: TaskCategory,
        degradedBypassed: Int
    ) -> String {
        let scorePct = Int((best.totalScore * 100).rounded())
        var parts = ["跨厂商路由(\(strategy.displayName)):\(category.label) · 选中 \(best.config.displayName) (\(best.config.model),综合分 \(scorePct))"]
        if degradedBypassed > 0 {
            parts.append("已自动绕开 \(degradedBypassed) 个异常节点")
        }
        return parts.joined(separator: "，")
    }
}
