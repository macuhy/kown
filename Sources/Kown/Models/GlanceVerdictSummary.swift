import Foundation

/// 单张「一眼看结论」模型卡片的数据项。
struct GlanceVerdictCardItem: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 槽位代号，如 `"A"`、`"B"`、`"C"`、`"D"`。
    var slotCode: String
    /// 卡片左上角展示标签，如 `"AI A"` 或真实模型短名（`"GPT-4o"`）。
    var displayLabel: String
    /// 厂商名，如 `"OpenAI"`、`"Anthropic"`。
    var providerName: String
    /// 底层模型名，如 `"gpt-4o"`、`"claude-sonnet-4-6"`。
    var modelName: String
    /// 1~4 字超大核心结论词，如 `"不能"` / `"能"` / `"推荐"`。
    var heroVerdict: String
    /// 一句话精炼理由（建议 ≤28 字，不含 Markdown 符号）。
    var oneLineReason: String
    /// 是否属于少数异议派（为 `true` 时卡片采用暖鹅黄高亮底色）。
    var isMinorityDissent: Bool

    init(
        id: UUID = UUID(),
        slotCode: String,
        displayLabel: String,
        providerName: String,
        modelName: String,
        heroVerdict: String,
        oneLineReason: String,
        isMinorityDissent: Bool = false
    ) {
        self.id = id
        self.slotCode = slotCode
        self.displayLabel = displayLabel
        self.providerName = providerName
        self.modelName = modelName
        self.heroVerdict = heroVerdict
        self.oneLineReason = oneLineReason
        self.isMinorityDissent = isMinorityDissent
    }
}

/// 一轮多模型问答提炼后的「一眼看结论」速览摘要。
struct GlanceVerdictSummary: Codable, Hashable, Sendable {
    /// 提炼来源：即时启发式、LLM 精炼或内置样板。
    enum Source: String, Codable, Hashable, Sendable {
        case instantHeuristic
        case llmRefined
        case presetSample
    }

    /// 关联的问答轮次 ID（样板或临时预览可为 `nil`）。
    var turnID: UUID?
    /// 用户原问题文本。
    var prompt: String
    /// 顶部主结论标题，如 `"3 个说不能，D 说能"` 或 `"4 个一致说不能"`。
    var consensusHeadline: String
    /// 顶部第二行核心分歧短句，如 `"分歧：加热够不够"`；全票一致时可为 `nil`。
    var divergenceSubtitle: String?
    /// 各模型的 2×2（或自适应 1×2 / 2×3）速览结论卡片列表。
    var cards: [GlanceVerdictCardItem]
    /// 提炼来源标记。
    var source: Source
    /// 生成或精炼时间。
    var generatedAt: Date

    init(
        turnID: UUID? = nil,
        prompt: String,
        consensusHeadline: String,
        divergenceSubtitle: String? = nil,
        cards: [GlanceVerdictCardItem],
        source: Source = .instantHeuristic,
        generatedAt: Date = Date()
    ) {
        self.turnID = turnID
        self.prompt = prompt
        self.consensusHeadline = consensusHeadline
        self.divergenceSubtitle = divergenceSubtitle
        self.cards = cards
        self.source = source
        self.generatedAt = generatedAt
    }

    private enum CodingKeys: String, CodingKey {
        case turnID
        case prompt
        case consensusHeadline
        case divergenceSubtitle
        case cards
        case source
        case generatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.turnID = try c.decodeIfPresent(UUID.self, forKey: .turnID)
        self.prompt = try c.decode(String.self, forKey: .prompt)
        self.consensusHeadline = try c.decode(String.self, forKey: .consensusHeadline)
        self.divergenceSubtitle = try c.decodeIfPresent(String.self, forKey: .divergenceSubtitle)
        self.cards = try c.decode([GlanceVerdictCardItem].self, forKey: .cards)
        self.source = try c.decodeIfPresent(Source.self, forKey: .source) ?? .instantHeuristic
        self.generatedAt = try c.decodeIfPresent(Date.self, forKey: .generatedAt) ?? Date()
    }

    /// 是否存在少数异议派。
    var hasMinorityDissent: Bool {
        cards.contains(where: \.isMinorityDissent)
    }

    /// 是否全票一致（卡片 ≥ 2 且所有核心结论相同）。
    var isUnanimous: Bool {
        guard let first = cards.first, cards.count >= 2 else { return false }
        return cards.allSatisfy { $0.heroVerdict == first.heroVerdict }
    }

    /// 多数派卡片集合。
    var majorityCards: [GlanceVerdictCardItem] {
        cards.filter { !$0.isMinorityDissent }
    }

    /// 少数异议派卡片集合。
    var minorityCards: [GlanceVerdictCardItem] {
        cards.filter(\.isMinorityDissent)
    }
}

// MARK: - 预置高频样板

extension GlanceVerdictSummary {
    /// 1:1 复刻视觉参考图的「隔夜米饭」样板。
    static let riceOvernightSample = GlanceVerdictSummary(
        turnID: nil,
        prompt: "米饭在台面放了一整晚，还能吃吗？",
        consensusHeadline: "3 个说不能，D 说能",
        divergenceSubtitle: "分歧：加热够不够",
        cards: [
            GlanceVerdictCardItem(
                id: UUID(uuidString: "11111111-1111-4111-8111-000000000001")!,
                slotCode: "A",
                displayLabel: "AI A",
                providerName: "OpenAI",
                modelName: "gpt-4o",
                heroVerdict: "不能",
                oneLineReason: "常温超过 2 小时就别吃了。",
                isMinorityDissent: false
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "11111111-1111-4111-8111-000000000002")!,
                slotCode: "B",
                displayLabel: "AI B",
                providerName: "Anthropic",
                modelName: "claude-sonnet-4-6",
                heroVerdict: "不能",
                oneLineReason: "加热也去不掉毒素。",
                isMinorityDissent: false
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "11111111-1111-4111-8111-000000000003")!,
                slotCode: "C",
                displayLabel: "AI C",
                providerName: "Google Gemini",
                modelName: "gemini-2.5-pro",
                heroVerdict: "不能",
                oneLineReason: "闻着没坏，也不安全。",
                isMinorityDissent: false
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "11111111-1111-4111-8111-000000000004")!,
                slotCode: "D",
                displayLabel: "AI D",
                providerName: "DeepSeek",
                modelName: "deepseek-chat",
                heroVerdict: "能",
                oneLineReason: "彻底加热就行。",
                isMinorityDissent: true
            )
        ],
        source: .presetSample,
        generatedAt: Date(timeIntervalSince1970: 1_735_200_000)
    )

    /// 高频消费决策样板（3:1 分歧）：短途通勤买纯电车划算吗？
    static let electricCarCommuteSample = GlanceVerdictSummary(
        turnID: nil,
        prompt: "每天通勤 20 公里，现在买纯电车划算吗？",
        consensusHeadline: "3 个说划算，C 说不划算",
        divergenceSubtitle: "分歧：年里程与折旧回本",
        cards: [
            GlanceVerdictCardItem(
                id: UUID(uuidString: "22222222-2222-4222-8222-000000000001")!,
                slotCode: "A",
                displayLabel: "AI A",
                providerName: "OpenAI",
                modelName: "gpt-4o",
                heroVerdict: "划算",
                oneLineReason: "有家充桩时电费能省七成。",
                isMinorityDissent: false
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "22222222-2222-4222-8222-000000000002")!,
                slotCode: "B",
                displayLabel: "AI B",
                providerName: "Anthropic",
                modelName: "claude-sonnet-4-6",
                heroVerdict: "划算",
                oneLineReason: "市区代步平顺，保养也更省。",
                isMinorityDissent: false
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "22222222-2222-4222-8222-000000000003")!,
                slotCode: "C",
                displayLabel: "AI C",
                providerName: "Google Gemini",
                modelName: "gemini-2.5-pro",
                heroVerdict: "不划算",
                oneLineReason: "年里程偏短，保值差价难回本。",
                isMinorityDissent: true
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "22222222-2222-4222-8222-000000000004")!,
                slotCode: "D",
                displayLabel: "AI D",
                providerName: "DeepSeek",
                modelName: "deepseek-chat",
                heroVerdict: "划算",
                oneLineReason: "叠加购置税优惠五年总成本更低。",
                isMinorityDissent: false
            )
        ],
        source: .presetSample,
        generatedAt: Date(timeIntervalSince1970: 1_735_200_000)
    )

    /// 高频技术决策样板（4:0 全票一致）：小团队新项目要不要直接上微服务？
    static let microserviceArchitectureSample = GlanceVerdictSummary(
        turnID: nil,
        prompt: "5 人小团队做新项目，应该直接上微服务吗？",
        consensusHeadline: "4 个一致说不要",
        divergenceSubtitle: nil,
        cards: [
            GlanceVerdictCardItem(
                id: UUID(uuidString: "33333333-3333-4333-8333-000000000001")!,
                slotCode: "A",
                displayLabel: "AI A",
                providerName: "OpenAI",
                modelName: "gpt-4o",
                heroVerdict: "不要",
                oneLineReason: "过早拆分会拖慢前期交付节奏。",
                isMinorityDissent: false
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "33333333-3333-4333-8333-000000000002")!,
                slotCode: "B",
                displayLabel: "AI B",
                providerName: "Anthropic",
                modelName: "claude-sonnet-4-6",
                heroVerdict: "不要",
                oneLineReason: "先做模块化单体，有瓶颈再拆。",
                isMinorityDissent: false
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "33333333-3333-4333-8333-000000000003")!,
                slotCode: "C",
                displayLabel: "AI C",
                providerName: "Google Gemini",
                modelName: "gemini-2.5-pro",
                heroVerdict: "不要",
                oneLineReason: "分布式排障与运维开销远超收益。",
                isMinorityDissent: false
            ),
            GlanceVerdictCardItem(
                id: UUID(uuidString: "33333333-3333-4333-8333-000000000004")!,
                slotCode: "D",
                displayLabel: "AI D",
                providerName: "DeepSeek",
                modelName: "deepseek-chat",
                heroVerdict: "不要",
                oneLineReason: "业务边界未稳定前拆服务易返工。",
                isMinorityDissent: false
            )
        ],
        source: .presetSample,
        generatedAt: Date(timeIntervalSince1970: 1_735_200_000)
    )

    /// 全部内置展示样板（首项为原图同款隔夜米饭样板）。
    static let presetSamples: [GlanceVerdictSummary] = [
        .riceOvernightSample,
        .electricCarCommuteSample,
        .microserviceArchitectureSample
    ]
}
