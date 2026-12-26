import Foundation

// MARK: - 1. 六大创作者赛道分类

/// 社媒热点雷达支持的 6 大创作者赛道。
enum SocialCreatorTrack: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case aiFrontier
    case digitalHardware
    case businessFinance
    case productivityTools
    case careerGrowth
    case customKeyword

    var id: String { rawValue }

    /// 完整赛道中文名称。
    var displayName: String {
        switch self {
        case .aiFrontier:        return "AI 与前沿科技"
        case .digitalHardware:   return "数码硬件"
        case .businessFinance:   return "商业财经"
        case .productivityTools: return "效率工具"
        case .careerGrowth:      return "职场成长"
        case .customKeyword:     return "自定义关键词"
        }
    }

    /// 紧凑展示名（适配 5.4" 外屏胶囊标签）。
    var shortName: String {
        switch self {
        case .aiFrontier:        return "AI 科技"
        case .digitalHardware:   return "数码硬件"
        case .businessFinance:   return "商业财经"
        case .productivityTools: return "效率工具"
        case .careerGrowth:      return "职场成长"
        case .customKeyword:     return "自定义"
        }
    }

    /// SF Symbol 图标名。
    var symbol: String {
        switch self {
        case .aiFrontier:        return "cpu"
        case .digitalHardware:   return "iphone.gen3"
        case .businessFinance:   return "chart.line.uptrend.xyaxis"
        case .productivityTools: return "bolt.badge.clock"
        case .careerGrowth:      return "person.crop.circle.badge.checkmark"
        case .customKeyword:     return "magnifyingglass.circle"
        }
    }

    /// 赛道定位说明。
    var subtitle: String {
        switch self {
        case .aiFrontier:
            return "大模型竞争、AI Agent 落地、开源模型与算力重构"
        case .digitalHardware:
            return "折叠屏与旗舰机实测、穿戴设备、端侧芯片与续航博弈"
        case .businessFinance:
            return "商业模式拆解、消费降级与新周期、出海与个人资产配置"
        case .productivityTools:
            return "个人知识库、自动化工作流、独立开发与 AI 提效栈"
        case .careerGrowth:
            return "组织变革、超级个体转型、高杠杆技能与面试晋升"
        case .customKeyword:
            return "输入任意垂类关键词，定向雷达扫描与四维爆款风暴"
        }
    }

    /// 联网检索默认组合查询词（用于 MultiSearchClient 多引擎聚合）。
    var defaultSearchQueries: [String] {
        switch self {
        case .aiFrontier:
            return [
                "AI 大模型 Agent 最新争议 热点讨论",
                "AI programming agent benchmark controversy discussion"
            ]
        case .digitalHardware:
            return [
                "旗舰手机 折叠屏 数码新品 实测 翻车 对比 热点",
                "foldable phone flagship hardware review controversy"
            ]
        case .businessFinance:
            return [
                "商业模式 消费趋势 创业 裁员 盈利 争议 热点",
                "tech business model SaaS pricing disruption discussion"
            ]
        case .productivityTools:
            return [
                "效率工具 笔记软件 AI 工作流 知识库 迁移 争议",
                "productivity workflow PKM AI tools comparison"
            ]
        case .careerGrowth:
            return [
                "职场 35岁 AI替代 超级个体 副业 跳槽 争议 热点",
                "career growth AI job displacement skills discussion"
            ]
        case .customKeyword:
            return []
        }
    }

    /// 赛道主题 RGB 值（与 SwiftUI 解耦，供视图层映射品牌色）。
    var accentRGB: (red: Double, green: Double, blue: Double) {
        switch self {
        case .aiFrontier:        return (0.14, 0.56, 0.94)
        case .digitalHardware:   return (0.91, 0.45, 0.16)
        case .businessFinance:   return (0.12, 0.64, 0.48)
        case .productivityTools: return (0.45, 0.36, 0.90)
        case .careerGrowth:      return (0.85, 0.32, 0.46)
        case .customKeyword:     return (0.82, 0.58, 0.14)
        }
    }
}

// MARK: - 2. 情绪极性分布模型

/// 话题讨论的主导情绪基调。
enum SocialSentimentTone: String, Codable, CaseIterable, Hashable, Sendable {
    case excitedPositive
    case polarizedDebate
    case anxiousNegative
    case rationalNeutral

    var displayName: String {
        switch self {
        case .excitedPositive: return "看涨追捧"
        case .polarizedDebate: return "两极激辩"
        case .anxiousNegative: return "焦虑质疑"
        case .rationalNeutral: return "理性观望"
        }
    }

    var symbol: String {
        switch self {
        case .excitedPositive: return "flame.fill"
        case .polarizedDebate: return "bolt.horizontal.fill"
        case .anxiousNegative: return "exclamationmark.triangle.fill"
        case .rationalNeutral: return "scale.3d"
        }
    }
}

/// 社媒讨论的情绪极性分布（三项之和严格归一化为 100）。
struct SocialSentimentDistribution: Codable, Hashable, Sendable {
    /// 正向/看涨/兴奋占比（0...100）。
    let positivePercent: Int
    /// 中立/理性/观望占比（0...100）。
    let neutralPercent: Int
    /// 负向/质疑/吐槽/焦虑占比（0...100）。
    let negativePercent: Int

    init(positive: Int, neutral: Int, negative: Int) {
        let p = max(0, positive)
        let n = max(0, neutral)
        let neg = max(0, negative)
        let total = p + n + neg
        guard total > 0 else {
            self.positivePercent = 34
            self.neutralPercent = 33
            self.negativePercent = 33
            return
        }
        let normP = Int((Double(p) / Double(total) * 100.0).rounded())
        let normNeg = Int((Double(neg) / Double(total) * 100.0).rounded())
        let clampedP = min(100, max(0, normP))
        let clampedNeg = min(100 - clampedP, max(0, normNeg))
        let normN = max(0, 100 - clampedP - clampedNeg)
        self.positivePercent = clampedP
        self.neutralPercent = normN
        self.negativePercent = clampedNeg
    }

    /// 情绪极化指数（0...100）：正向与负向同时较高时极化最剧烈，天然更易引爆评论区。
    var polarizationScore: Int {
        let nonNeutral = positivePercent + negativePercent
        let balance = 100 - abs(positivePercent - negativePercent)
        let raw = Double(nonNeutral) * 0.55 + Double(balance) * 0.45
        return min(100, max(0, Int(raw.rounded())))
    }

    /// 推导主导情绪基调。
    var dominantTone: SocialSentimentTone {
        if positivePercent >= 28 && negativePercent >= 28 {
            return .polarizedDebate
        }
        if negativePercent >= positivePercent && negativePercent >= neutralPercent {
            return .anxiousNegative
        }
        if positivePercent >= negativePercent && positivePercent >= neutralPercent {
            return .excitedPositive
        }
        return .rationalNeutral
    }

    /// 简明文本摘要，例如 "看涨 42% · 观望 20% · 质疑 38%"。
    var summaryLine: String {
        "看涨 \(positivePercent)% · 观望 \(neutralPercent)% · 质疑 \(negativePercent)%"
    }
}

// MARK: - 3. 四维爆款切入角度与标题 A/B 竞技结构

/// 「四维爆款切入风暴」定义的 4 类差异化创作人格与切入范式。
enum SocialAngleArchetype: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case contrarianBreakthrough
    case hardcoreBenchmark
    case pitfallChecklist
    case sharpPrediction

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .contrarianBreakthrough: return "反常识破局派"
        case .hardcoreBenchmark:      return "硬核数据实测派"
        case .pitfallChecklist:       return "避坑实操清单派"
        case .sharpPrediction:        return "犀利预言思辨派"
        }
    }

    var shortLabel: String {
        switch self {
        case .contrarianBreakthrough: return "反常识"
        case .hardcoreBenchmark:      return "数据实测"
        case .pitfallChecklist:       return "避坑清单"
        case .sharpPrediction:        return "犀利预言"
        }
    }

    var symbol: String {
        switch self {
        case .contrarianBreakthrough: return "arrow.triangle.branch"
        case .hardcoreBenchmark:      return "chart.bar.doc.horizontal"
        case .pitfallChecklist:       return "checklist.checked"
        case .sharpPrediction:        return "sparkles.rectangle.stack"
        }
    }

    var hookStrategy: String {
        switch self {
        case .contrarianBreakthrough:
            return "推翻主流默认共识，制造强认知反差与评论区站队"
        case .hardcoreBenchmark:
            return "用对照实验、成本账本和量化指标建立稀缺信任感"
        case .pitfallChecklist:
            return "提炼可直接抄作业的步骤与避坑红线，拉高收藏转发比"
        case .sharpPrediction:
            return "拉长 6-18 个月周期做高浓度判断，吸引高净值讨论与转发"
        }
    }

    var defaultPlatforms: [String] {
        switch self {
        case .contrarianBreakthrough: return ["即刻", "X / Twitter", "小红书"]
        case .hardcoreBenchmark:      return ["B 站 / YouTube", "公众号", "知乎"]
        case .pitfallChecklist:       return ["小红书", "公众号", "朋友圈长图"]
        case .sharpPrediction:        return ["X / Twitter", "即刻", "深度专栏"]
        }
    }
}

/// 爆款标题 A/B 竞技中的单个候选标题及其 CTR 吸引力评估。
struct ViralTitleCandidate: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 候选编号（如 `"A"` / `"B"`）。
    let variantLabel: String
    /// 标题文案。
    let headline: String
    /// 预估 CTR 吸引力评分（1...100）。
    let ctrScore: Int
    /// 命中的爆款钩子因子（如「数字锚点」「反差冲突」「强痛点」）。
    let hookTags: [String]
    /// 简短评分归因说明。
    let rationale: String
    /// 是否在本轮 A/B 竞技中胜出。
    var isRecommendedWinner: Bool

    init(
        id: UUID = UUID(),
        variantLabel: String,
        headline: String,
        ctrScore: Int,
        hookTags: [String] = [],
        rationale: String = "",
        isRecommendedWinner: Bool = false
    ) {
        self.id = id
        self.variantLabel = variantLabel
        self.headline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        self.ctrScore = min(100, max(1, ctrScore))
        self.hookTags = hookTags
        self.rationale = rationale
        self.isRecommendedWinner = isRecommendedWinner
    }
}

/// 单个切入角度配套的爆款标题 A/B 对决组。
struct ViralTitleABPair: Codable, Hashable, Sendable {
    let variantA: ViralTitleCandidate
    let variantB: ViralTitleCandidate

    /// 胜出方案标识（`"A"` 或 `"B"`）。
    var winnerVariant: String {
        variantA.ctrScore >= variantB.ctrScore ? variantA.variantLabel : variantB.variantLabel
    }

    /// 胜出候选标题。
    var winner: ViralTitleCandidate {
        variantA.ctrScore >= variantB.ctrScore ? variantA : variantB
    }

    /// 两个候选标题之间的 CTR 分差。
    var scoreDelta: Int {
        abs(variantA.ctrScore - variantB.ctrScore)
    }

    /// 爆款标题列表（胜出标题优先）。
    var orderedHeadlines: [String] {
        variantA.ctrScore >= variantB.ctrScore
            ? [variantA.headline, variantB.headline]
            : [variantB.headline, variantA.headline]
    }

    init(variantA: ViralTitleCandidate, variantB: ViralTitleCandidate) {
        let aWins = variantA.ctrScore >= variantB.ctrScore
        var a = variantA
        var b = variantB
        a.isRecommendedWinner = aWins
        b.isRecommendedWinner = !aWins
        self.variantA = a
        self.variantB = b
    }
}

/// 单个差异化切入角度的完整创作提纲与标题对。
struct SocialTopicAngle: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let archetype: SocialAngleArchetype
    /// 核心破局论点（一句话钩子）。
    let thesis: String
    /// 3-4 点结构化创作提纲。
    let outlinePoints: [String]
    /// 推荐分发社媒平台。
    let targetPlatforms: [String]
    /// 该角度生成的 A/B 爆款标题对。
    let titlePair: ViralTitleABPair
    /// 预计互动潜力分（1...100）。
    let estimatedEngagementScore: Int

    init(
        id: UUID = UUID(),
        archetype: SocialAngleArchetype,
        thesis: String,
        outlinePoints: [String],
        targetPlatforms: [String]? = nil,
        titlePair: ViralTitleABPair,
        estimatedEngagementScore: Int = 78
    ) {
        self.id = id
        self.archetype = archetype
        self.thesis = thesis.trimmingCharacters(in: .whitespacesAndNewlines)
        self.outlinePoints = outlinePoints
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.targetPlatforms = (targetPlatforms?.isEmpty == false)
            ? targetPlatforms!
            : archetype.defaultPlatforms
        self.titlePair = titlePair
        self.estimatedEngagementScore = min(100, max(1, estimatedEngagementScore))
    }

    /// 便捷访问该角度的标题组（按胜出分降序）。
    var headlineGroup: [String] {
        titlePair.orderedHeadlines
    }
}

// MARK: - 4. 来源与爆款潜力评分体系

/// 热点选题的溯源条目（可由 `WebSearchHit` 归一化转换）。
struct SocialTopicSourceRef: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let title: String
    let url: String
    let snippet: String
    let engineName: String

    init(
        id: UUID = UUID(),
        title: String,
        url: String,
        snippet: String = "",
        engineName: String = "Web"
    ) {
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.url = url.trimmingCharacters(in: .whitespacesAndNewlines)
        self.snippet = snippet.trimmingCharacters(in: .whitespacesAndNewlines)
        self.engineName = engineName
    }

    init(hit: WebSearchHit) {
        self.init(
            title: hit.title,
            url: hit.url,
            snippet: hit.snippet,
            engineName: hit.engine.shortName
        )
    }
}

/// 热点选题的采集/推演来源模式。
enum SocialTopicDiscoveryOrigin: String, Codable, CaseIterable, Hashable, Sendable {
    case liveMultiSearch
    case llmSynthesis
    case offlineFissionEngine
    case userIdeaStorm

    var badgeLabel: String {
        switch self {
        case .liveMultiSearch:      return "实时联网聚合"
        case .llmSynthesis:         return "模型前沿推演"
        case .offlineFissionEngine: return "离线裂变引擎"
        case .userIdeaStorm:        return "灵感四维风暴"
        }
    }

    var symbol: String {
        switch self {
        case .liveMultiSearch:      return "globe"
        case .llmSynthesis:         return "sparkles"
        case .offlineFissionEngine: return "bolt.shield"
        case .userIdeaStorm:        return "wand.and.stars"
        }
    }
}

/// 爆款潜力评级档位。
enum ViralPotentialTier: String, Codable, CaseIterable, Hashable, Sendable {
    case sPlus = "S+"
    case s = "S"
    case a = "A"
    case b = "B"

    var label: String {
        switch self {
        case .sPlus: return "S+ 现象级爆款"
        case .s:     return "S 高潜必追"
        case .a:     return "A 稳健流量"
        case .b:     return "B 垂类深耕"
        }
    }

    var shortBadge: String {
        switch self {
        case .sPlus: return "S+ 必追"
        case .s:     return "S 高潜"
        case .a:     return "A 稳健"
        case .b:     return "B 垂类"
        }
    }
}

/// 可解释的爆款潜力评分体系（4 维加权聚合至 1-100 总分与评级档位）。
struct ViralPotentialBreakdown: Codable, Hashable, Sendable {
    /// 争议指数（1...100）：决定评论区撕裂与互动意愿。
    let controversyScore: Int
    /// 时效热度（1...100）：决定自然流量冷启动窗口。
    let timelinessScore: Int
    /// 情绪张力（1...100）：由情绪极化度推导，决定情绪共鸣与转发冲动。
    let emotionalTensionScore: Int
    /// 实操/收藏价值（1...100）：决定长尾收藏率与关注转化。
    let actionabilityScore: Int
    /// 综合爆款潜力分（1...100）。
    let overallScore: Int
    /// 对应评级档位。
    let tier: ViralPotentialTier

    /// 纯确定性爆款潜力计算器：
    /// 权重：争议指数 35% + 情绪张力 25% + 时效热度 20% + 实操收藏价值 20%。
    static func evaluate(
        controversyIndex: Int,
        timelinessScore: Int,
        sentiment: SocialSentimentDistribution,
        sourceCount: Int,
        actionabilityBonus: Int = 0
    ) -> ViralPotentialBreakdown {
        let clampedControversy = min(100, max(1, controversyIndex))
        let sourceBoost = min(14, max(0, sourceCount * 3))
        let clampedTimeliness = min(100, max(1, timelinessScore + sourceBoost / 2))
        let emotionalTension = min(100, max(1, Int((Double(sentiment.polarizationScore) * 0.72 + Double(clampedControversy) * 0.28).rounded())))
        let baseActionability = 64 + sourceBoost + actionabilityBonus
        let clampedActionability = min(100, max(1, baseActionability))

        let weighted = Double(clampedControversy) * 0.35
            + Double(emotionalTension) * 0.25
            + Double(clampedTimeliness) * 0.20
            + Double(clampedActionability) * 0.20
        let overall = min(100, max(1, Int(weighted.rounded())))

        let tier: ViralPotentialTier
        switch overall {
        case 86...100: tier = .sPlus
        case 74..<86:  tier = .s
        case 60..<74:  tier = .a
        default:       tier = .b
        }

        return ViralPotentialBreakdown(
            controversyScore: clampedControversy,
            timelinessScore: clampedTimeliness,
            emotionalTensionScore: emotionalTension,
            actionabilityScore: clampedActionability,
            overallScore: overall,
            tier: tier
        )
    }
}

// MARK: - 5. 社媒热点选题简报核心模型

/// 单条社媒热点选题简报，聚合赛道、争议指数、情绪极性、潜力评分、四维切入角度与爆款标题组。
struct SocialTopicBrief: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 选题核心标题。
    var title: String
    /// 话题背景与核心矛盾摘要。
    var summary: String
    /// 所属创作者赛道。
    var track: SocialCreatorTrack
    /// 当 `track == .customKeyword` 时的用户输入关键词。
    var customKeyword: String?
    /// 争议指数（严格钳制在 1...100）。
    var controversyIndex: Int
    /// 舆论情绪极性分布。
    var sentiment: SocialSentimentDistribution
    /// 四维爆款潜力评分拆解。
    var potential: ViralPotentialBreakdown
    /// 四类差异化切入角度及各自配套的 A/B 爆款标题对。
    var angles: [SocialTopicAngle]
    /// 选题关键词标签。
    var tags: [String]
    /// 聚合去重后的来源引用列表。
    var sources: [SocialTopicSourceRef]
    /// 采集/生成来源类型。
    var origin: SocialTopicDiscoveryOrigin
    /// 捕获或生成时间。
    var capturedAt: Date
    /// 是否已加入本地选题收藏夹。
    var isBookmarked: Bool

    init(
        id: UUID = UUID(),
        title: String,
        summary: String,
        track: SocialCreatorTrack,
        customKeyword: String? = nil,
        controversyIndex: Int,
        sentiment: SocialSentimentDistribution,
        timelinessScore: Int = 78,
        potential: ViralPotentialBreakdown? = nil,
        angles: [SocialTopicAngle] = [],
        tags: [String] = [],
        sources: [SocialTopicSourceRef] = [],
        origin: SocialTopicDiscoveryOrigin = .offlineFissionEngine,
        capturedAt: Date = Date(),
        isBookmarked: Bool = false
    ) {
        let clampedControversy = min(100, max(1, controversyIndex))
        let trimmedKeyword = customKeyword?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.id = id
        self.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        self.summary = summary.trimmingCharacters(in: .whitespacesAndNewlines)
        self.track = track
        self.customKeyword = (trimmedKeyword?.isEmpty == false) ? trimmedKeyword : nil
        self.controversyIndex = clampedControversy
        self.sentiment = sentiment
        self.angles = angles
        self.tags = tags
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        self.sources = sources
        self.origin = origin
        self.capturedAt = capturedAt
        self.isBookmarked = isBookmarked
        self.potential = potential ?? ViralPotentialBreakdown.evaluate(
            controversyIndex: clampedControversy,
            timelinessScore: timelinessScore,
            sentiment: sentiment,
            sourceCount: sources.count,
            actionabilityBonus: angles.count >= 4 ? 10 : 0
        )
    }

    /// 跨四维角度中预估 CTR 最高的推荐主标题。
    var bestHeadline: String {
        let winner = angles
            .map(\.titlePair.winner)
            .max(by: { $0.ctrScore < $1.ctrScore })
        return winner?.headline ?? title
    }

    /// 最高预估 CTR 得分。
    var bestCTRScore: Int {
        angles.map(\.titlePair.winner.ctrScore).max() ?? potential.overallScore
    }

    /// 所有角度的爆款标题汇总（按胜出分从高到低）。
    var allViralHeadlines: [String] {
        angles
            .sorted { $0.titlePair.winner.ctrScore > $1.titlePair.winner.ctrScore }
            .flatMap(\.headlineGroup)
    }

    /// 综合推荐的首选切入角度。
    var topAngle: SocialTopicAngle? {
        angles.max { lhs, rhs in
            let lScore = lhs.titlePair.winner.ctrScore + lhs.estimatedEngagementScore
            let rScore = rhs.titlePair.winner.ctrScore + rhs.estimatedEngagementScore
            return lScore < rScore
        }
    }

    /// 构造「一键送入多模型议会深聊」的结构化议题 Prompt。
    func buildCouncilLaunchPrompt(selectedAngle: SocialTopicAngle? = nil) -> String {
        let activeAngle = selectedAngle ?? topAngle
        var lines: [String] = []
        lines.append("【社媒爆款选题议会深聊】")
        lines.append("选题：\(title)")
        if let customKeyword, !customKeyword.isEmpty {
            lines.append("赛道：\(track.displayName)（关键词：\(customKeyword)）")
        } else {
            lines.append("赛道：\(track.displayName)")
        }
        lines.append("爆款潜力：\(potential.overallScore)/100（\(potential.tier.label)）｜争议指数：\(controversyIndex)/100｜舆论情绪：\(sentiment.summaryLine)")
        lines.append("背景摘要：\(summary)")

        if let angle = activeAngle {
            lines.append("")
            lines.append("选定切入角度：\(angle.archetype.displayName)")
            lines.append("核心立意：\(angle.thesis)")
            lines.append("推荐爆款标题（CTR 预估 \(angle.titlePair.winner.ctrScore)）：\(angle.titlePair.winner.headline)")
            lines.append("备选对照标题（CTR 预估 \(angle.titlePair.variantA.isRecommendedWinner ? angle.titlePair.variantB.ctrScore : angle.titlePair.variantA.ctrScore)）：\(angle.titlePair.variantA.isRecommendedWinner ? angle.titlePair.variantB.headline : angle.titlePair.variantA.headline)")
            if !angle.outlinePoints.isEmpty {
                lines.append("创作提纲：")
                for (index, point) in angle.outlinePoints.enumerated() {
                    lines.append("\(index + 1). \(point)")
                }
            }
        }

        lines.append("")
        lines.append("请多模型议会分别从不同视角深度推演：")
        lines.append("1. 挑出这个选题最容易引爆评论区争议的 2 个核心冲突点与潜在翻车风险；")
        lines.append("2. 补充支撑该切入角度的硬核论据、真实案例或对照数据维度；")
        lines.append("3. 给出一份 3 秒黄金开头 Hook、正文节奏结构与结尾互动提问。")
        return lines.joined(separator: "\n")
    }
}

/// 一次热点雷达扫描的完整结果快照。
struct SocialTopicRadarSnapshot: Codable, Hashable, Sendable {
    let track: SocialCreatorTrack
    let customKeyword: String?
    let origin: SocialTopicDiscoveryOrigin
    let usedSearchEngine: WebSearchEngine?
    let didSearchFallback: Bool
    let statusMessage: String
    let topics: [SocialTopicBrief]
    let generatedAt: Date

    init(
        track: SocialCreatorTrack,
        customKeyword: String? = nil,
        origin: SocialTopicDiscoveryOrigin,
        usedSearchEngine: WebSearchEngine? = nil,
        didSearchFallback: Bool = false,
        statusMessage: String,
        topics: [SocialTopicBrief],
        generatedAt: Date = Date()
    ) {
        self.track = track
        self.customKeyword = customKeyword
        self.origin = origin
        self.usedSearchEngine = usedSearchEngine
        self.didSearchFallback = didSearchFallback
        self.statusMessage = statusMessage
        self.topics = topics
        self.generatedAt = generatedAt
    }
}
