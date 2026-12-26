import Foundation

/// `AppViewModel` 的跨厂商自学习路由与隐式反馈扩展。
///
/// 零侵入设计：不修改 `AppViewModel.swift` / `AppViewModel+Send.swift`，
/// 统一集成阶段可直接在发送路径 / 回答动作菜单 / 议会与擂台回调中一行接入。
extension AppViewModel {

    private static let smartRoutingEnabledKey = "kown.smartRouting.crossVendor.enabled.v1"
    private static let smartRoutingStrategyKey = "kown.smartRouting.strategy.v1"

    /// 是否开启跨厂商自学习智能路由（持久化在 UserDefaults）。
    var crossVendorRoutingEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: Self.smartRoutingEnabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.smartRoutingEnabledKey) }
    }

    /// 当前跨厂商路由策略档位（默认 `.balanced` 均衡推荐）。
    var smartRoutingStrategy: RoutingStrategy {
        get {
            guard let raw = UserDefaults.standard.string(forKey: Self.smartRoutingStrategyKey),
                  let strategy = RoutingStrategy(rawValue: raw) else {
                return .balanced
            }
            return strategy
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: Self.smartRoutingStrategyKey)
        }
    }

    /// 为当前 Direct 提问执行跨厂商智能路由，返回最优 `ProviderConfig` 与完整评分拆解。
    func smartRouteDirectProvider(
        for prompt: String,
        strategy: RoutingStrategy? = nil,
        expandCatalogModels: Bool = false
    ) -> CrossVendorRouter.Decision? {
        CrossVendorRouter.selectBest(
            prompt: prompt,
            candidates: providers,
            strategy: strategy ?? smartRoutingStrategy,
            leaderboard: .shared,
            preferenceStore: .shared,
            healthTracker: .shared,
            healthReports: modelHealthReports,
            expandCatalogModels: expandCatalogModels
        )
    }

    /// 记录用户隐式行为反馈（复制 / 收藏 / 交付物 / 换模型重答 / 级联升级），
    /// 同时更新个人口味画像与客观排行榜权重。
    func recordImplicitRoutingFeedback(
        _ signal: ImplicitFeedbackSignal,
        provider: ProviderConfig,
        prompt: String
    ) {
        let category = TaskCategory.classify(prompt)
        let modelKey = ModelLeaderboardStore.key(providerKind: provider.kind, model: provider.model)
        PreferenceProfileStore.shared.recordImplicitSignal(signal, modelKey: modelKey, category: category)
        ModelLeaderboardStore.shared.recordImplicitSignal(signal, modelKey: modelKey, category: category)
    }

    /// 记录节点执行健康度（成功延迟或失败告警），供下次跨厂商路由自动避障。
    func recordProviderExecutionHealth(
        provider: ProviderConfig,
        succeeded: Bool,
        latencyMS: Double? = nil,
        error: String? = nil
    ) {
        if succeeded {
            CrossVendorRouter.HealthTracker.shared.recordSuccess(for: provider, latencyMS: latencyMS)
        } else {
            CrossVendorRouter.HealthTracker.shared.recordFailure(for: provider, reason: error)
        }
    }

    /// 将议会投票结果（`CouncilVote`）按任务类别写入排行榜与 Elo。
    @discardableResult
    func recordCouncilVoteToLeaderboard(_ vote: CouncilVote, panel: [ProviderConfig], prompt: String) -> Int {
        let category = TaskCategory.classify(prompt)
        return ModelLeaderboardStore.shared.recordCouncilVote(vote, panel: panel, category: category)
    }

    /// 将擂台（Tournament）对决胜负写入排行榜与 Elo。
    func recordTournamentMatchToLeaderboard(winner: ProviderConfig, loser: ProviderConfig, prompt: String) {
        let category = TaskCategory.classify(prompt)
        let winnerKey = ModelLeaderboardStore.key(providerKind: winner.kind, model: winner.model)
        let loserKey = ModelLeaderboardStore.key(providerKind: loser.kind, model: loser.model)
        ModelLeaderboardStore.shared.recordTournamentMatches([(winnerKey, loserKey)], category: category)
    }
}
