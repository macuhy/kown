import SwiftUI

// MARK: - 视觉色板（1:1 对齐「四个 AI，一眼看结论」参考视觉体系）

/// 对话内「一眼看结论」速览卡专用色板（全部以 `InlineGlance` 前缀隔离命名空间）。
enum InlineGlancePalette {
    /// 顶部琥珀金横幅 `#F7B519`
    static let bannerAmber = Color(red: 247.0 / 255.0, green: 181.0 / 255.0, blue: 25.0 / 255.0)
    /// 多数派宫格浅白底 `#F5F7FA`
    static let majoritySurface = Color(red: 245.0 / 255.0, green: 247.0 / 255.0, blue: 250.0 / 255.0)
    /// 少数异议派暖鹅黄底 `#FCE39C`
    static let minoritySurface = Color(red: 252.0 / 255.0, green: 227.0 / 255.0, blue: 156.0 / 255.0)
    /// 底部深海军蓝问题坞 `#0D1B36`
    static let dockNavy = Color(red: 13.0 / 255.0, green: 27.0 / 255.0, blue: 54.0 / 255.0)
    /// 外壳底托冷灰蓝，衬托 `#F5F7FA` 与 `#FCE39C` 宫格层次
    static let shellCanvas = Color(red: 229.0 / 255.0, green: 235.0 / 255.0, blue: 244.0 / 255.0)
    /// 深色主墨水 `#0D1B36`
    static let inkPrimary = Color(red: 13.0 / 255.0, green: 27.0 / 255.0, blue: 54.0 / 255.0)
    /// 模型角标次级墨水
    static let inkSecondary = Color(red: 74.0 / 255.0, green: 88.0 / 255.0, blue: 114.0 / 255.0)
    /// 理由正文墨水
    static let inkRationale = Color(red: 28.0 / 255.0, green: 43.0 / 255.0, blue: 71.0 / 255.0)
    /// 开放题 / 代码题「方案速览」中性顶栏：清爽深蓝石板色 `#2E4A6B`（替代刺眼琥珀分歧横幅）。
    static let overviewSlate = Color(red: 46.0 / 255.0, green: 74.0 / 255.0, blue: 107.0 / 255.0)
    /// 中性顶栏上的浅色墨水。
    static let overviewInk = Color(red: 244.0 / 255.0, green: 247.0 / 255.0, blue: 251.0 / 255.0)
}

// MARK: - 数据模型

/// 单个模型回答提炼出的立场极性。
enum InlineGlancePolarity: String, Equatable, Hashable, Sendable {
    case affirmative
    case negative
    case cautious
    case neutral
}

/// 2×2 速览宫格中的单个模型结论单元。
struct InlineGlanceVerdictCell: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let index: Int
    /// 匿名标签：`AI A` / `AI B` / `AI C` / `AI D`…
    let anonymousLabel: String
    /// 紧凑匿名短代号：`A` / `B` / `C` / `D`…（用于横幅如 `3 个说不能，D 说能`）
    let anonymousShortCode: String
    /// 模型短名（如 `Claude` / `GPT` / `Gemini` / `DeepSeek`）
    let modelShortName: String
    /// 原始展示名
    let fullDisplayName: String
    /// 中间超大粗体核心结论词（如 `不能` / `能` / `推荐` / `慎选`）
    let verdictWord: String
    /// 下方一句话精炼核心理由
    let rationale: String
    let polarity: InlineGlancePolarity
    /// 归一化立场键，用于多数/少数派分组
    let stanceKey: String
    /// 是否属于少数异议派（高亮暖鹅黄底 `#FCE39C`）
    let isMinority: Bool

    func displayLabel(anonymous: Bool) -> String {
        anonymous ? anonymousLabel : modelShortName
    }

    func bannerName(anonymous: Bool) -> String {
        anonymous ? anonymousShortCode : modelShortName
    }
}

/// 整轮「一眼看结论」速览预览数据。
struct InlineGlanceData: Equatable, Hashable, Sendable {
    let turnID: UUID
    let prompt: String
    let cells: [InlineGlanceVerdictCell]
    let hasDisagreement: Bool
    let majorityVerdictWord: String
    let majorityCount: Int
    let minorityCells: [InlineGlanceVerdictCell]
    let divergenceTopic: String
    /// 本轮参与模型中超时/报错或空返回的槽位数（如 4 家中 1 家超时 → `1`）。
    var failedPanelCount: Int = 0
    /// 本轮已包含的高阶综合/裁判徽标文案（如 `"含主席综合"` / `"含裁判结论"` / `"含总结汇总"`）。
    var synthesisBadgeLabel: String? = nil
    /// 无是非立场的开放题 / 代码题 / 创作题：全部回答均为 `.neutral`，改用深蓝石板色「方案速览」顶栏，不再误报琥珀分歧。
    var isNeutralOverview: Bool = false
    /// 有明确立场的回答之外，未直接表态（`.neutral`）的模型数。
    var neutralCount: Int = 0
    /// 纯代码 / 纯长文创作题：速览卡信息量有限，默认优雅回退为全文并排对比（仍可手动收起为速览卡）。
    var prefersFullCompare: Bool = false

    /// 异常槽位提示文案（如 `"1 家未返回"`），全部成功返回时为 `nil`。
    var failedPanelNotice: String? {
        failedPanelCount > 0 ? "\(failedPanelCount) 家未返回" : nil
    }

    /// 顶部琥珀金横幅主标题，支持模型实名与匿名 `A/B/C/D` 视角无缝切换。
    /// 示例：
    /// - 3:1 分歧 → `3 个说不能，Claude 说能` / `3 个说不能，D 说能`
    /// - 2 模型 1:1 分歧 → `GPT 说不能，Claude 说能` / `A 说不能，B 说能`
    /// - 全票一致 → `4 个一致说不能`
    func headline(anonymous: Bool) -> String {
        guard !cells.isEmpty else { return "" }
        if isNeutralOverview {
            if cells.allSatisfy({ $0.verdictWord == InlineGlanceBuilder.codeVerdictWord }) {
                return "\(cells.count) 份代码方案速览"
            }
            return "\(cells.count) 个模型方案速览"
        }
        if !hasDisagreement {
            if neutralCount > 0, majorityCount > 0 {
                return "\(majorityCount) 个说\(majorityVerdictWord)，\(neutralCount) 个未明确表态"
            }
            return "\(cells.count) 个一致说\(majorityVerdictWord)"
        }
        if cells.count == 2, majorityCount == 1, let first = cells.first, let second = cells.last {
            return "\(first.bannerName(anonymous: anonymous)) 说\(first.verdictWord)，\(second.bannerName(anonymous: anonymous)) 说\(second.verdictWord)"
        }
        if minorityCells.count == 1, let dissenter = minorityCells.first {
            return "\(majorityCount) 个说\(majorityVerdictWord)，\(dissenter.bannerName(anonymous: anonymous)) 说\(dissenter.verdictWord)"
        }
        let minorityVerdicts = Set(minorityCells.map(\.verdictWord))
        if minorityVerdicts.count == 1, let minorityWord = minorityCells.first?.verdictWord {
            return "\(majorityCount) 个说\(majorityVerdictWord)，\(minorityCells.count) 个说\(minorityWord)"
        }
        return "\(majorityCount) 个说\(majorityVerdictWord)，\(minorityCells.count) 个观点不同"
    }

    /// 展开为「看对比」全文视图后，顶部紧凑收起条显示的摘要文案。
    func compactBannerSummary(anonymous: Bool) -> String {
        let head = headline(anonymous: anonymous)
        guard !divergenceTopic.isEmpty else { return head }
        return "\(head) · \(divergenceTopic)"
    }
}

// MARK: - 展开/收起状态策略（单测友好纯逻辑）

/// 控制 Council / Compare 各轮次在「一眼看结论」与「看对比（展开全文）」间的切换策略。
enum InlineGlanceTogglePolicy {
    /// 全局偏好键：默认开启「一眼看结论」速览模式。
    nonisolated static let defaultGlanceStorageKey = "kown.turns.defaultGlanceMode.v1"
    /// 匿名视角偏好键（默认显示模型短名，可一键切换 `AI A/B/C/D`）。
    nonisolated static let anonymousNamesStorageKey = "kown.turns.glanceAnonymousNames.v1"

    /// 解析指定轮次当前是否展示「一眼看结论」速览卡。
    nonisolated static func showsGlancePreview(
        for turnID: UUID,
        eligible: Bool,
        defaultGlanceMode: Bool,
        overrides: [UUID: Bool]
    ) -> Bool {
        guard eligible else { return false }
        return overrides[turnID] ?? defaultGlanceMode
    }

    /// 展开指定轮次为完整「看对比」并排全文视图。
    nonisolated static func expandToCompare(turnID: UUID, in overrides: inout [UUID: Bool]) {
        overrides[turnID] = false
    }

    /// 收起指定轮次为「一眼看结论」速览预览卡。
    nonisolated static func collapseToGlance(turnID: UUID, in overrides: inout [UUID: Bool]) {
        overrides[turnID] = true
    }

    /// 在「一眼看结论」与「看对比」间反转指定轮次状态。
    nonisolated static func toggle(
        turnID: UUID,
        defaultGlanceMode: Bool,
        in overrides: inout [UUID: Bool]
    ) {
        let current = overrides[turnID] ?? defaultGlanceMode
        overrides[turnID] = !current
    }

    /// 解析某一轮在没有手动覆写时的默认展示态：
    /// - 本会话内刚从直播落盘的新轮次保持全文展开，避免用户正读到一半时整屏正文突然坍缩成速览卡；
    /// - 纯代码 / 纯长文创作题默认回退全文对比；
    /// - 其余历史冷加载轮次沿用全局「一眼看结论」偏好。
    nonisolated static func resolvedDefaultGlanceMode(
        defaultGlanceMode: Bool,
        isFreshlyCompleted: Bool,
        prefersFullCompare: Bool
    ) -> Bool {
        defaultGlanceMode && !isFreshlyCompleted && !prefersFullCompare
    }

    /// 末轮 ID 变化时判断是否为「本会话刚刚从直播完成落盘」的新轮次。
    /// 只有观察到过直播态（`observedLiveTurn`）且末轮 ID 真正变化时才返回新 ID；切换会话或冷加载返回 `nil`。
    nonisolated static func freshlyCompletedTurnID(
        previousLastTurnID: UUID?,
        newLastTurnID: UUID?,
        observedLiveTurn: Bool
    ) -> UUID? {
        guard observedLiveTurn, let newLastTurnID, newLastTurnID != previousLastTurnID else { return nil }
        return newLastTurnID
    }
}

/// 「一眼看结论」展开/收起覆写与「刚完成轮次」的进程内会话记忆：
/// Compare / Council 视图因切换会话或模式被重建时，仍保留用户手动展开/收起的选择，
/// 且刚落盘的新轮次在回到该会话时继续保持全文展开。仅存内存，不落盘。
final class InlineGlanceSessionMemory: @unchecked Sendable {
    static let shared = InlineGlanceSessionMemory()

    private let lock = NSLock()
    private var overrides: [UUID: Bool]
    private var freshTurnIDs: Set<UUID>

    init(overrides: [UUID: Bool] = [:], freshTurnIDs: Set<UUID> = []) {
        self.overrides = overrides
        self.freshTurnIDs = freshTurnIDs
    }

    func overridesSnapshot() -> [UUID: Bool] {
        lock.lock(); defer { lock.unlock() }
        return overrides
    }

    func mergeOverrides(_ incoming: [UUID: Bool]) {
        guard !incoming.isEmpty else { return }
        lock.lock(); defer { lock.unlock() }
        overrides.merge(incoming) { _, new in new }
    }

    func freshTurnIDsSnapshot() -> Set<UUID> {
        lock.lock(); defer { lock.unlock() }
        return freshTurnIDs
    }

    func markFresh(_ turnID: UUID) {
        lock.lock(); defer { lock.unlock() }
        freshTurnIDs.insert(turnID)
    }
}

/// 题干意图：决定开放题 / 代码题 / 创作题在速览卡中的中性结论标签与是否回退全文对比。
enum InlineGlancePromptIntent: String, Equatable, Sendable {
    case code
    case creative
    case translate
    case rewrite
    case analysis
    case general

    /// 写代码 / 写诗创作 / 翻译 / 润色属于纯生成指令。
    var isGeneration: Bool {
        switch self {
        case .code, .creative, .translate, .rewrite: return true
        case .analysis, .general: return false
        }
    }

    /// 无高置信核心短语时的精炼标签。
    var fallbackHeadline: String {
        switch self {
        case .code: return "代码实现"
        case .creative: return "完整作品"
        case .translate: return "完整译文"
        case .rewrite: return "改写版本"
        case .analysis: return "详细分析"
        case .general: return "完整方案"
        }
    }
}

// MARK: - 本地零延迟结论提炼引擎

/// 从已完成 `Turn` 的多模型回答中本地提炼「一眼看结论」结构化数据：
/// 零额外网络开销，回答落盘瞬间即可凝练出巨字结论词、一句话理由、多数/少数分组与核心分歧点。
enum InlineGlanceBuilder {
    private struct PolarityPair: Sendable {
        let affirmative: String
        let negative: String
        let cautious: String
    }

    private struct RawCell: Sendable {
        let id: String
        let index: Int
        let config: ProviderConfig
        let cleanedText: String
        let verdictWord: String
        let rationale: String
        let polarity: InlineGlancePolarity
        let stanceKey: String
    }

    // MARK: - 预编译正则与 64 容量主线程 LRU 缓存

    private nonisolated static let thinkTagRegex = try! NSRegularExpression(
        pattern: #"(?s)<think(?:ing)?>.*?</think(?:ing)?>"#,
        options: []
    )
    private nonisolated static let closedFenceRegex = try! NSRegularExpression(
        pattern: #"(?s)```[^\n]*\n?[\s\S]*?```"#,
        options: []
    )
    private nonisolated static let unclosedFenceRegex = try! NSRegularExpression(
        pattern: #"(?s)```[\s\S]*$"#,
        options: []
    )
    private nonisolated static let markdownLinkRegex = try! NSRegularExpression(
        pattern: #"\[([^\]]+)\]\([^\)]+\)"#,
        options: []
    )
    private nonisolated static let citationTagRegex = try! NSRegularExpression(
        pattern: #"\[\d+\]"#,
        options: []
    )

    private struct CacheKey: Hashable {
        let turnID: UUID
        let maxPanels: Int
        let prompt: String
        let panelSignature: Int
        let synthesisSignature: Int
        let consensusSignature: Int
    }

    private struct CacheEntry {
        let data: InlineGlanceData?
    }

    @MainActor private final class GlanceLRUCache {
        let capacity: Int
        private var storage: [CacheKey: CacheEntry] = [:]
        private var order: [CacheKey] = []
        private(set) var hitCount: Int = 0
        private(set) var missCount: Int = 0

        init(capacity: Int = 64) {
            self.capacity = max(1, capacity)
        }

        var count: Int { storage.count }

        func get(_ key: CacheKey) -> InlineGlanceData?? {
            guard let entry = storage[key] else {
                missCount += 1
                return nil
            }
            hitCount += 1
            if let idx = order.firstIndex(of: key), idx != order.count - 1 {
                order.remove(at: idx)
                order.append(key)
            }
            return .some(entry.data)
        }

        func set(_ value: InlineGlanceData?, for key: CacheKey) {
            if storage[key] != nil {
                storage[key] = CacheEntry(data: value)
                if let idx = order.firstIndex(of: key), idx != order.count - 1 {
                    order.remove(at: idx)
                    order.append(key)
                }
                return
            }
            if order.count >= capacity {
                let oldest = order.removeFirst()
                storage.removeValue(forKey: oldest)
            }
            storage[key] = CacheEntry(data: value)
            order.append(key)
        }

        func removeAll() {
            storage.removeAll()
            order.removeAll()
            hitCount = 0
            missCount = 0
        }
    }

    @MainActor static let cacheCapacity = 64
    @MainActor private static let lruCache = GlanceLRUCache(capacity: 64)

    /// 缓存统计快照（供单测核验 LRU 命中与驱逐行为）。
    @MainActor static var cacheStats: (count: Int, hits: Int, misses: Int) {
        (lruCache.count, lruCache.hitCount, lruCache.missCount)
    }

    @MainActor static func clearCache() {
        lruCache.removeAll()
    }

    private nonisolated static func makeCacheKey(turn: Turn, maxPanels: Int?) -> CacheKey {
        let orderedConfigs: [ProviderConfig]
        if let maxPanels {
            orderedConfigs = Array(turn.orderedPanelConfigs.prefix(maxPanels))
        } else {
            orderedConfigs = turn.orderedPanelConfigs
        }

        var panelHasher = Hasher()
        panelHasher.combine(orderedConfigs.count)
        for cfg in orderedConfigs {
            let key = cfg.id.uuidString
            panelHasher.combine(key)
            panelHasher.combine(cfg.displayName)
            panelHasher.combine(cfg.model)
            let response = turn.responses[key] ?? ""
            panelHasher.combine(response.utf8.count)
            panelHasher.combine(response)
        }

        var synthHasher = Hasher()
        synthHasher.combine(turn.compareVerdict != nil)
        synthHasher.combine(turn.chairConfig?.id)
        synthHasher.combine(turn.chairSummary?.utf8.count ?? -1)
        synthHasher.combine(turn.chairSummary ?? "")
        synthHasher.combine(turn.summaryConfig?.id)
        synthHasher.combine(turn.summaryText?.utf8.count ?? -1)
        synthHasher.combine(turn.summaryText ?? "")
        synthHasher.combine(turn.synthesizedConclusion != nil)

        var consensusHasher = Hasher()
        if let consensus = turn.consensusAnalysis {
            consensusHasher.combine(true)
            consensusHasher.combine(consensus)
        } else {
            consensusHasher.combine(false)
        }

        return CacheKey(
            turnID: turn.id,
            maxPanels: maxPanels ?? -1,
            prompt: turn.prompt,
            panelSignature: panelHasher.finalize(),
            synthesisSignature: synthHasher.finalize(),
            consensusSignature: consensusHasher.finalize()
        )
    }

    /// 带 64 容量主线程 LRU 缓存的速览构建入口：
    /// 折展动画或相邻轮次重绘时，未发生内容变更的历史轮次直接 0 正则开销命中缓存；
    /// 任意模型回复、`chairSummary`、`summaryText` 或 `consensusAnalysis` 变化都会立即失效重算。
    @MainActor static func buildCached(turn: Turn, maxPanels: Int? = nil) -> InlineGlanceData? {
        let key = makeCacheKey(turn: turn, maxPanels: maxPanels)
        if let cached = lruCache.get(key) {
            return cached
        }
        let built = build(turn: turn, maxPanels: maxPanels)
        lruCache.set(built, for: key)
        return built
    }

    /// 从 `Turn` 构建速览预览数据；有效非空回答不足 2 家时返回 `nil`（保持标准展开视图）。
    nonisolated static func build(turn: Turn, maxPanels: Int? = nil) -> InlineGlanceData? {
        let orderedConfigs: [ProviderConfig]
        if let maxPanels {
            orderedConfigs = Array(turn.orderedPanelConfigs.prefix(maxPanels))
        } else {
            orderedConfigs = turn.orderedPanelConfigs
        }

        let validPairs: [(config: ProviderConfig, response: String)] = orderedConfigs.compactMap { cfg in
            let raw = (turn.responses[cfg.id.uuidString] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !raw.isEmpty else { return nil }
            return (cfg, raw)
        }
        guard validPairs.count >= 2 else { return nil }
        let failedPanelCount = max(0, orderedConfigs.count - validPairs.count)
        let synthesisBadgeLabel = resolveSynthesisBadge(turn: turn, maxPanels: maxPanels)

        let promptFrame = detectPromptPolarityPair(prompt: turn.prompt)
        let choiceOptions = promptFrame == nil ? extractChoiceOptions(from: turn.prompt) : []
        let intent = classifyPromptIntent(turn.prompt)
        let isDecisionPrompt = promptFrame != nil || !choiceOptions.isEmpty || promptHasDecisionCue(turn.prompt)
        // 纯生成指令（写代码 / 写诗 / 翻译 / 润色）且无是非/对比选型词：回答中出现的「不」「可以」多为正文内容而非立场。
        let isPureGenerationPrompt = intent.isGeneration && !isDecisionPrompt
        let shortNames = buildShortNames(for: validPairs.map(\.config))

        var rawCells: [RawCell] = []
        rawCells.reserveCapacity(validPairs.count)

        for (idx, pair) in validPairs.enumerated() {
            let cleaned = stripMarkdown(pair.response)
            let pureCode = detectPureCodeResponse(raw: pair.response, cleaned: cleaned)
            let isCodeHeavy = !isDecisionPrompt
                && fencedCodeCharacterRatio(in: pair.response) >= codeHeavyFenceRatio
            let polarity: InlineGlancePolarity
            let verdictWord: String
            let rationale: String
            let stanceKey: String
            if pureCode.isPureCode || isCodeHeavy {
                polarity = .neutral
                verdictWord = codeVerdictWord
                let language = pureCode.language ?? extractFirstCodeFenceLanguage(from: pair.response)
                if let lang = language {
                    rationale = "已提供 \(lang) 代码实现，点击查看完整源码。"
                } else {
                    rationale = "已提供代码实现，点击查看完整源码。"
                }
                stanceKey = "neutral:\(verdictWord.lowercased())"
            } else if isPureGenerationPrompt {
                let body = stripPleasantryOpeners(cleaned)
                polarity = .neutral
                verdictWord = extractNeutralHeadline(from: body, intent: intent)
                rationale = extractRationale(from: body.isEmpty ? cleaned : body, verdictWord: verdictWord)
                stanceKey = "neutral:\(verdictWord.lowercased())"
            } else {
                // 决策题安全剥离纯客套铺垫（如「好问题，」「从技术角度看，」），保留「可以/是的/Yes/No」等直接表态；
                // 开放题剥离全量客套开场白，避免把「好的 / 当然 / Sure」误当成肯定立场。
                let polarityInput = isDecisionPrompt
                    ? stripDecisionPleasantries(cleaned)
                    : stripPleasantryOpeners(cleaned)
                let analysisText = polarityInput.isEmpty ? cleaned : polarityInput

                if !choiceOptions.isEmpty, let chosen = detectChosenOption(in: analysisText, options: choiceOptions) {
                    polarity = .affirmative
                    verdictWord = chosen
                    rationale = extractRationale(from: analysisText, verdictWord: verdictWord)
                    stanceKey = "choice:\(chosen.lowercased())"
                } else if !choiceOptions.isEmpty, detectConditionalOrDialecticalStance(in: leadingAnalysisWindow(from: analysisText)) {
                    polarity = .cautious
                    verdictWord = isMostlyASCII(analysisText) ? "Depends" : "看情况"
                    rationale = extractRationale(from: analysisText, verdictWord: verdictWord)
                    stanceKey = InlineGlancePolarity.cautious.rawValue
                } else {
                    polarity = detectPolarity(in: analysisText)
                    verdictWord = resolveVerdictWord(
                        polarity: polarity,
                        cleanedText: analysisText,
                        promptFrame: promptFrame,
                        intent: intent
                    )
                    rationale = extractRationale(from: analysisText, verdictWord: verdictWord)
                    switch polarity {
                    case .affirmative, .negative, .cautious:
                        stanceKey = polarity.rawValue
                    case .neutral:
                        stanceKey = "neutral:\(verdictWord.lowercased())"
                    }
                }
            }
            rawCells.append(
                RawCell(
                    id: pair.config.id.uuidString,
                    index: idx,
                    config: pair.config,
                    cleanedText: cleaned,
                    verdictWord: verdictWord,
                    rationale: rationale,
                    polarity: polarity,
                    stanceKey: stanceKey
                )
            )
        }

        // 只有明确立场组（肯定 / 否定 / 谨慎条件 / 方案选型）之间才计算分歧；纯 `.neutral` 回答不参与多数/少数派对立。
        let hasChoiceStances = rawCells.contains { $0.stanceKey.hasPrefix("choice:") }
        let stance = hasChoiceStances
            ? resolveStanceGroupsByKey(rawCells.map { ($0.polarity, $0.stanceKey) })
            : resolveStanceGroups(rawCells.map(\.polarity))
        let hasDisagreement = stance.hasDisagreement
        let isNeutralOverview = stance.isNeutralOverview
        let majorityIndices = stance.majorityIndices

        // 统一同一极性分组内的巨字结论词，避免 3 个否定分别显示「不能」「不行」「不建议」削弱一眼扫读感。
        let majorityVerdictWord = dominantVerdictWord(
            in: rawCells.enumerated().filter { majorityIndices.contains($0.offset) }.map(\.element),
            promptFrame: hasChoiceStances ? nil : promptFrame
        )

        var cells: [InlineGlanceVerdictCell] = []
        cells.reserveCapacity(rawCells.count)

        for (idx, raw) in rawCells.enumerated() {
            let isMinority = stance.minorityIndices.contains(idx)
            let unifiedWord: String
            if !isMinority, raw.polarity != .neutral {
                unifiedWord = majorityVerdictWord
            } else {
                unifiedWord = raw.verdictWord
            }
            let code = anonymousCode(for: idx)
            cells.append(
                InlineGlanceVerdictCell(
                    id: raw.id,
                    index: idx,
                    anonymousLabel: "AI \(code)",
                    anonymousShortCode: code,
                    modelShortName: shortNames[idx],
                    fullDisplayName: raw.config.displayName,
                    verdictWord: unifiedWord,
                    rationale: raw.rationale,
                    polarity: raw.polarity,
                    stanceKey: raw.stanceKey,
                    isMinority: isMinority
                )
            )
        }

        let minorityCells = cells.filter(\.isMinority)
        let divergenceTopic: String
        if isNeutralOverview {
            divergenceTopic = resolveOverviewTopic(turn: turn)
        } else if !hasDisagreement, stance.neutralIndices.count > 0, turn.consensusAnalysis == nil {
            divergenceTopic = "\(stance.neutralIndices.count) 个模型未直接表态 · 点看对比"
        } else {
            divergenceTopic = resolveDivergenceTopic(
                turn: turn,
                cells: cells,
                rawCells: rawCells,
                hasDisagreement: hasDisagreement
            )
        }
        let allCode = cells.allSatisfy { $0.verdictWord == codeVerdictWord }

        return InlineGlanceData(
            turnID: turn.id,
            prompt: turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines),
            cells: cells,
            hasDisagreement: hasDisagreement,
            majorityVerdictWord: majorityVerdictWord,
            majorityCount: majorityIndices.count,
            minorityCells: minorityCells,
            divergenceTopic: divergenceTopic,
            failedPanelCount: failedPanelCount,
            synthesisBadgeLabel: synthesisBadgeLabel,
            isNeutralOverview: isNeutralOverview,
            neutralCount: isNeutralOverview ? 0 : stance.neutralIndices.count,
            prefersFullCompare: isNeutralOverview && (allCode || isPureGenerationPrompt)
        )
    }

    // MARK: - 立场分组（中性不计入分歧）

    /// 立场分组结果：多数派 / 少数异议派 / 未表态（中性）三类下标。
    struct StanceGroups: Equatable, Sendable {
        let majorityIndices: Set<Int>
        let minorityIndices: Set<Int>
        let neutralIndices: Set<Int>
        let hasDisagreement: Bool
        let isNeutralOverview: Bool
    }

    /// 仅在明确立场组（肯定 / 否定 / 谨慎条件）出现 `>= 2` 种对立立场时判定分歧；
    /// 纯 `.neutral` 回答既不算多数派也不算少数派，绝不触发琥珀色「观点不同」警告。
    nonisolated static func resolveStanceGroups(_ polarities: [InlineGlancePolarity]) -> StanceGroups {
        var order: [InlineGlancePolarity] = []
        var groups: [InlineGlancePolarity: [Int]] = [:]
        var neutral: Set<Int> = []
        for (idx, polarity) in polarities.enumerated() {
            guard polarity != .neutral else {
                neutral.insert(idx)
                continue
            }
            if groups[polarity] == nil { order.append(polarity) }
            groups[polarity, default: []].append(idx)
        }
        guard !order.isEmpty else {
            return StanceGroups(
                majorityIndices: Set(polarities.indices),
                minorityIndices: [],
                neutralIndices: neutral,
                hasDisagreement: false,
                isNeutralOverview: true
            )
        }
        // 人数多者为多数派；平票时最先出现的立场为多数派，其余明确立场为少数异议派。
        let majority = order.enumerated().max { lhs, rhs in
            let lc = groups[lhs.element]?.count ?? 0
            let rc = groups[rhs.element]?.count ?? 0
            if lc != rc { return lc < rc }
            return lhs.offset > rhs.offset
        }?.element ?? order[0]
        let majorityIndices = Set(groups[majority] ?? [])
        var minority: Set<Int> = []
        for polarity in order where polarity != majority {
            minority.formUnion(groups[polarity] ?? [])
        }
        return StanceGroups(
            majorityIndices: majorityIndices,
            minorityIndices: minority,
            neutralIndices: neutral,
            hasDisagreement: order.count >= 2,
            isNeutralOverview: false
        )
    }

    /// 方案选型（如 Redis vs Memcached、方案 A 还是方案 B）按具体 `stanceKey` 分组，
    /// 避免不同模型各自推荐不同方案时因同属 `.affirmative` 被误判为「一致推荐」的假共识。
    private nonisolated static func resolveStanceGroupsByKey(_ items: [(polarity: InlineGlancePolarity, stanceKey: String)]) -> StanceGroups {
        var order: [String] = []
        var groups: [String: [Int]] = [:]
        var neutral: Set<Int> = []
        for (idx, item) in items.enumerated() {
            guard item.polarity != .neutral else {
                neutral.insert(idx)
                continue
            }
            if groups[item.stanceKey] == nil { order.append(item.stanceKey) }
            groups[item.stanceKey, default: []].append(idx)
        }
        guard !order.isEmpty else {
            return StanceGroups(
                majorityIndices: Set(items.indices),
                minorityIndices: [],
                neutralIndices: neutral,
                hasDisagreement: false,
                isNeutralOverview: true
            )
        }
        let majority = order.enumerated().max { lhs, rhs in
            let lc = groups[lhs.element]?.count ?? 0
            let rc = groups[rhs.element]?.count ?? 0
            if lc != rc { return lc < rc }
            return lhs.offset > rhs.offset
        }?.element ?? order[0]
        let majorityIndices = Set(groups[majority] ?? [])
        var minority: Set<Int> = []
        for key in order where key != majority {
            minority.formUnion(groups[key] ?? [])
        }
        return StanceGroups(
            majorityIndices: majorityIndices,
            minorityIndices: minority,
            neutralIndices: neutral,
            hasDisagreement: order.count >= 2,
            isNeutralOverview: false
        )
    }

    private nonisolated static func resolveOverviewTopic(turn: Turn) -> String {
        if let agree = turn.consensusAnalysis?.agreements.first?
            .trimmingCharacters(in: .whitespacesAndNewlines),
           !agree.isEmpty {
            return formatTopic(prefix: "共识", body: agree)
        }
        return "多模型方案速览 · 点看对比"
    }

    private nonisolated static func resolveSynthesisBadge(turn: Turn, maxPanels: Int?) -> String? {
        if turn.compareVerdict != nil {
            return "含裁判结论"
        }
        if turn.chairConfig != nil,
           let chairSummary = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
           !chairSummary.isEmpty {
            return maxPanels == 2 ? "含裁判结论" : "含主席综合"
        }
        if turn.summaryConfig != nil,
           let summaryText = turn.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines),
           !summaryText.isEmpty {
            return "含总结汇总"
        }
        if turn.synthesizedConclusion != nil {
            return "含综合终稿"
        }
        return nil
    }

    // MARK: - 提问句式对齐

    private nonisolated static func detectPromptPolarityPair(prompt: String) -> PolarityPair? {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = p.lowercased()

        if p.contains("还能") || p.contains("能不能") || p.contains("能吃") || p.contains("能用")
            || p.contains("能买") || p.contains("能去") || p.contains("能吗") || p.contains("能行") {
            return PolarityPair(affirmative: "能", negative: "不能", cautious: "看情况")
        }
        if p.contains("可以") || p.contains("可不可以") || p.contains("行不行") || p.contains("行吗") {
            return PolarityPair(affirmative: "可以", negative: "不可", cautious: "看情况")
        }
        if p.contains("值得") || p.contains("值不值") || p.contains("划算") {
            return PolarityPair(affirmative: "值得", negative: "不值", cautious: "看情况")
        }
        if p.contains("建议") || p.contains("推荐") {
            return PolarityPair(affirmative: "建议", negative: "不建议", cautious: "慎选")
        }
        if p.contains("要不要") || p.contains("该不该") || p.contains("应不应该") || p.contains("要买") {
            return PolarityPair(affirmative: "建议", negative: "不要", cautious: "看情况")
        }
        if p.contains("是不是") || p.contains("对不对") || p.contains("真的吗") || p.contains("靠谱吗") {
            return PolarityPair(affirmative: "是", negative: "不是", cautious: "待定")
        }
        if p.contains("会不会") || p.contains("会吗") {
            return PolarityPair(affirmative: "会", negative: "不会", cautious: "难说")
        }
        if p.contains("安全吗") || p.contains("安不安全") {
            return PolarityPair(affirmative: "安全", negative: "不安全", cautious: "慎用")
        }
        if lower.hasPrefix("can ") || lower.hasPrefix("should ") || lower.hasPrefix("is ")
            || lower.hasPrefix("are ") || lower.hasPrefix("do ") || lower.hasPrefix("does ")
            || lower.hasPrefix("will ") || lower.hasPrefix("would ") {
            return PolarityPair(affirmative: "Yes", negative: "No", cautious: "Depends")
        }
        return nil
    }

    // MARK: - 极性判定（含转折子句加权与伪否定屏蔽）

    private struct WeightedClause: Sendable {
        let text: String
        let weight: Double
        let isPostPivot: Bool
        let isConcessive: Bool
    }

    private nonisolated static let concessiveMarkers: [String] = [
        "虽然", "尽管", "虽说", "固然", "诚然", "有人觉得", "有人认为", "不少人觉得", "很多人认为",
        "表面上看", "乍一看", "过去", "以前", "以往"
    ]
    private nonisolated static let englishConcessiveMarkers: [String] = [
        "even though", "although", "though", "while", "some people think", "some say", "used to"
    ]
    private nonisolated static let chinesePivotMarkers: [String] = [
        "但是", "不过", "然而", "实际上", "事实上", "其实", "只是", "可是", "相反", "反而", "但"
    ]
    private nonisolated static let englishPivotMarkers: [String] = [
        "nevertheless", "however", "actually", "in fact", "instead", "but", "yet"
    ]
    private nonisolated static let chinesePseudoNegations: [String] = [
        "不要担心", "不要怕", "不要紧", "不要犹豫", "不要错过",
        "不用担心", "不用怕", "不必担心", "不必焦虑", "无需担心", "无须担心",
        "不难发现", "不难看出", "不难理解", "不难想象",
        "不得不说", "不得不承认", "不可否认", "不容置疑", "毫无疑问", "毋庸置疑",
        "不仅仅", "不仅", "不但", "不只是", "不只", "不妨", "不管", "不论"
    ]
    private nonisolated static let englishPseudoNegations: [String] = [
        "don't worry", "do not worry", "no worries", "no problem", "no doubt",
        "not only", "nothing wrong", "not bad", "cannot go wrong", "can't go wrong"
    ]

    private nonisolated static func detectPolarity(in cleanedText: String) -> InlineGlancePolarity {
        let lead = leadingAnalysisWindow(from: cleanedText)
        let sanitizedLead = neutralizePseudoNegations(lead)
        let leadSentences = splitSentences(sanitizedLead)
        let firstSentence = leadSentences.first ?? sanitizedLead
        let secondSentence = leadSentences.count >= 2 ? leadSentences[1] : ""

        let hasPivotOrConcession = containsPivotOrConcession(firstSentence)
            || startsWithPivotMarker(secondSentence)

        // 0. 显式条件分支 / 正反辩证（如「如果预算充足就推荐，否则不建议」「一方面…另一方面…」「If X then yes, otherwise no」）：
        // 若首句并非无条件强硬表态开头，直接归为 `.cautious`（看情况），避免误归为单边肯定/否定导致假分歧。
        if detectConditionalOrDialecticalStance(in: firstSentence)
            || (!hasPivotOrConcession && detectConditionalOrDialecticalStance(in: sanitizedLead)) {
            let openingClause = firstClause(of: firstSentence)
            let openingPol = detectOpeningClausePolarity(openingClause)
            if openingPol == nil || openingPol == .cautious {
                return .cautious
            }
        }

        // 1. 若首句不含转折/让步且第二句不以转折开头，优先检查显式强开头前缀（如「不能，……」「Yes, ...」）。
        if !hasPivotOrConcession {
            let openingClause = firstClause(of: firstSentence)
            if let openerPolarity = detectOpeningClausePolarity(openingClause) {
                return openerPolarity
            }
            if let firstSentencePolarity = evaluateWeightedPolarity(in: firstSentence) {
                return firstSentencePolarity
            }
        }

        // 2. 含转折/让步结构或首句中性铺垫时，对前导区按转折后高权重、让步前缀低权重计分。
        if let weightedPolarity = evaluateWeightedPolarity(in: sanitizedLead) {
            return weightedPolarity
        }
        return .neutral
    }

    /// 识别中英文条件分支与正反辩证句式（如「如果…否则…」「一方面…另一方面…」「有利有弊」「If … otherwise …」「pros and cons」）。
    nonisolated static func detectConditionalOrDialecticalStance(in text: String) -> Bool {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return false }
        let lower = s.lowercased()

        let chinesePairedMarkers: [(String, String)] = [
            ("如果", "否则"), ("若", "否则"), ("只要", "否则"),
            ("如果", "反之"), ("若", "反之"), ("如果", "如果不"),
            ("一方面", "另一方面"), ("既有", "也有"), ("既有", "又有"),
            ("既可以", "也可能"), ("适合", "但如果你")
        ]
        for (a, b) in chinesePairedMarkers {
            if let rA = s.range(of: a), let rB = s.range(of: b), rA.lowerBound < rB.lowerBound {
                return true
            }
        }

        let chineseDialecticalSignals = [
            "有利有弊", "各有利弊", "各有优劣", "利弊参半", "因场景而异",
            "视场景而定", "视需求而定", "视预算而定", "视具体情况",
            "取决于你的", "取决于具体", "分情况讨论", "需要分情况",
            "只有在满足", "仅在满足"
        ]
        if chineseDialecticalSignals.contains(where: { s.contains($0) }) {
            return true
        }

        let englishPairedMarkers: [(String, String)] = [
            ("if ", "otherwise"), ("if ", "else"),
            ("on one hand", "on the other"), ("on the one hand", "on the other"),
            ("for small", "for large"), ("if you need", "if you don't")
        ]
        for (a, b) in englishPairedMarkers {
            if let rA = lower.range(of: a), let rB = lower.range(of: b), rA.lowerBound < rB.lowerBound {
                return true
            }
        }

        let englishDialecticalSignals = [
            "pros and cons", "trade-off", "tradeoff", "only if",
            "depends on whether", "depends on your", "it really depends",
            "conditional on", "both have pros", "mixed bag"
        ]
        if englishDialecticalSignals.contains(where: { containsEnglishPhrase(lower, phrase: $0) }) {
            return true
        }
        return false
    }

    // MARK: - 方案选型识别（A 还是 B / A vs B）

    /// 从选型类提问中提取 2–4 个候选方案名（如 `"Redis vs Memcached 选哪个？"` → `["Redis", "Memcached"]`，
    /// `"用 Swift 还是 Kotlin 开发更好？"` → `["Swift", "Kotlin"]`）。非选型题返回空数组。
    nonisolated static func extractChoiceOptions(from prompt: String) -> [String] {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return [] }

        // 1. 英文/混合 vs / versus / or 选型（如 "PostgreSQL vs MySQL", "Redis or Memcached?"）
        let vsPattern = ##"(?i)([A-Za-z0-9\u4e00-\u9fff][A-Za-z0-9\u4e00-\u9fff\.\+\-# ]{0,18}?)\s*(?:vs\.?|versus)\s*([A-Za-z0-9\u4e00-\u9fff][A-Za-z0-9\u4e00-\u9fff\.\+\-# ]{0,18})"##
        if let regex = try? NSRegularExpression(pattern: vsPattern),
           let match = regex.firstMatch(in: p, range: NSRange(p.startIndex..<p.endIndex, in: p)),
           match.numberOfRanges >= 3,
           let r1 = Range(match.range(at: 1), in: p),
           let r2 = Range(match.range(at: 2), in: p) {
            let opt1 = cleanChoiceCandidate(String(p[r1]), isLeading: true)
            let opt2 = cleanChoiceCandidate(String(p[r2]), isLeading: false)
            if isValidChoicePair(opt1, opt2) {
                return [opt1, opt2]
            }
        }

        // 2. 中文「X 还是 Y」选型句式（如 "Swift 还是 Kotlin 更好？"、"方案 A 还是方案 B？"）
        if let range = p.range(of: "还是") {
            let leftRaw = String(p[..<range.lowerBound])
            let rightRaw = String(p[range.upperBound...])
            let opt1 = cleanChoiceCandidate(leftRaw, isLeading: true)
            let opt2 = cleanChoiceCandidate(rightRaw, isLeading: false)
            if isValidChoicePair(opt1, opt2) {
                return [opt1, opt2]
            }
        }

        // 3. 英文 "Should I use X or Y" / "Which is better: X or Y"
        let lower = p.lowercased()
        let hasEnglishChoiceCue = lower.contains("which ") || lower.contains("better")
            || lower.contains("choose") || lower.contains("pick") || lower.contains("use ")
        if hasEnglishChoiceCue,
           let regex = try? NSRegularExpression(pattern: ##"(?i)\b([A-Za-z][A-Za-z0-9\.\+\-#]{1,16})\s+or\s+([A-Za-z][A-Za-z0-9\.\+\-#]{1,16})\b"##),
           let match = regex.firstMatch(in: p, range: NSRange(p.startIndex..<p.endIndex, in: p)),
           match.numberOfRanges >= 3,
           let r1 = Range(match.range(at: 1), in: p),
           let r2 = Range(match.range(at: 2), in: p) {
            let opt1 = cleanChoiceCandidate(String(p[r1]), isLeading: true)
            let opt2 = cleanChoiceCandidate(String(p[r2]), isLeading: false)
            if isValidChoicePair(opt1, opt2) {
                return [opt1, opt2]
            }
        }
        return []
    }

    private nonisolated static func cleanChoiceCandidate(_ raw: String, isLeading: Bool) -> String {
        var s = raw.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "？?。！!，,：:；;「」“”\"'()（）")))
        if isLeading {
            // 去掉前导疑问/引导词，保留紧贴分隔符的候选词
            let leadSplitters = ["应该选", "应该用", "建议选", "建议用", "选择", "采用", "使用", "选", "用", "买", "学", "对比", "比较", "请问", "：", ":", "，", ",", "？", "?"]
            for splitter in leadSplitters {
                if let range = s.range(of: splitter, options: .backwards) {
                    let after = String(s[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !after.isEmpty {
                        s = after
                    }
                }
            }
            let englishLeadTokens = ["choose ", "pick ", "use ", "compare ", "between ", "for "]
            for token in englishLeadTokens {
                if let range = s.lowercased().range(of: token, options: .backwards) {
                    let offset = s.lowercased().distance(from: s.lowercased().startIndex, to: range.upperBound)
                    let after = String(s[s.index(s.startIndex, offsetBy: offset)...]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !after.isEmpty { s = after }
                }
            }
        } else {
            let tailCutters = ["更好", "更合适", "更推荐", "选哪个", "怎么选", "哪个好", "哪一个", "比较好", "好一些", "合适", "开发", "做后端", "做前端", "如何选", "有什么区别", "吗", "呢", "，", ",", "？", "?", "。", " for ", " in ", " to ", " is ", " are ", " better", " which"]
            for cutter in tailCutters {
                if let range = s.range(of: cutter, options: .caseInsensitive) {
                    let before = String(s[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
                    if !before.isEmpty { s = before }
                }
            }
        }
        return s.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "？?。！!，,：:；;「」“”\"'()（）")))
    }

    private nonisolated static func isValidChoicePair(_ a: String, _ b: String) -> Bool {
        guard a.count >= 2, a.count <= 16, b.count >= 2, b.count <= 16 else { return false }
        guard a.lowercased() != b.lowercased() else { return false }
        let blocked: Set<String> = ["是", "否", "好", "不好", "能", "不能", "可以", "不可以", "值得", "不值得", "yes", "no", "not", "true", "false", "this", "that", "it"]
        if blocked.contains(a.lowercased()) || blocked.contains(b.lowercased()) { return false }
        return true
    }

    /// 识别模型回答中明确推荐/选定的候选方案；若同时对两个方案做条件分场景讨论则返回 `nil`。
    nonisolated static func detectChosenOption(in analysisText: String, options: [String]) -> String? {
        guard options.count >= 2 else { return nil }
        let lead = leadingAnalysisWindow(from: analysisText)
        let firstSent = splitSentences(lead).first ?? lead
        let lowerFirst = firstSent.lowercased()
        let lowerLead = lead.lowercased()

        // 若首句出现条件分支（如「小项目选 A，大项目选 B」或「取决于场景」），不强行归单边。
        if detectConditionalOrDialecticalStance(in: firstSent) {
            return nil
        }

        let positiveCues = ["推荐", "建议", "首选", "优先", "更适合", "更好", "选", "用", "选择", "倾向", "recommend", "prefer", "choose", "pick", "go with", "best", "better", "winner"]
        let negativeCues = ["不推荐", "不建议", "不要选", "避免", "放弃", "而不是", "优于", "胜过", "avoid", "instead of", "rather than", "over ", "not "]

        var scores: [String: Double] = [:]
        for opt in options {
            let optLower = opt.lowercased()
            var score = 0.0
            if let r = lowerFirst.range(of: optLower) {
                score += 2.0
                let pos = lowerFirst.distance(from: lowerFirst.startIndex, to: r.lowerBound)
                // 首句靠前位置权重更高
                if pos <= 10 { score += 1.5 }
                let beforeWindowStart = lowerFirst.index(r.lowerBound, offsetBy: -min(pos, 14))
                let beforeSlice = String(lowerFirst[beforeWindowStart..<r.lowerBound])
                if negativeCues.contains(where: { beforeSlice.contains($0) }) {
                    score -= 3.2
                } else if positiveCues.contains(where: { beforeSlice.contains($0) }) {
                    score += 2.5
                }
            } else if lowerLead.contains(optLower) {
                score += 0.8
            }
            scores[opt] = score
        }

        let ranked = options.sorted { (scores[$0] ?? 0) > (scores[$1] ?? 0) }
        guard let top = ranked.first, let second = ranked.dropFirst().first else { return nil }
        let topScore = scores[top] ?? 0
        let secondScore = scores[second] ?? 0
        guard topScore >= 2.0, topScore - secondScore >= 1.2 else { return nil }
        return top
    }

    private nonisolated static func detectOpeningClausePolarity(_ openingClause: String) -> InlineGlancePolarity? {
        let openingLower = openingClause.lowercased()

        let hardNegativePrefixes = [
            "不能", "不可以", "不可", "不行", "不建议", "不推荐", "不要", "别吃", "别买", "别用",
            "不应该", "不该", "不值得", "不值", "不适合", "不宜", "不对", "不是", "不会", "不安全",
            "千万别", "绝对不能", "最好别", "尽量别", "没必要", "无需", "不划算", "反对", "否"
        ]
        for token in hardNegativePrefixes where openingClause.hasPrefix(token) {
            return .negative
        }
        if matchesEnglishWordPrefix(openingLower, words: ["no", "nope", "never", "don't", "do not", "cannot", "can't", "shouldn't", "avoid", "unsafe", "not recommended"]) {
            return .negative
        }

        let cautiousPrefixes = [
            "看情况", "视情况", "取决于", "不一定", "有条件", "谨慎", "慎重", "慎用", "慎选", "待定", "难说"
        ]
        for token in cautiousPrefixes where openingClause.hasPrefix(token) {
            return .cautious
        }
        if matchesEnglishWordPrefix(openingLower, words: ["it depends", "depends", "maybe", "partially", "mixed", "cautiously"]) {
            return .cautious
        }

        let hardAffirmativePrefixes = [
            "能吃", "能用", "能行", "能，", "能。", "能！", "能 ", "可以", "建议", "推荐", "值得",
            "应该", "适合", "安全", "可行", "支持", "划算", "没问题", "当然可以", "当然能", "是的", "行，", "行。"
        ]
        for token in hardAffirmativePrefixes where openingClause.hasPrefix(token) {
            return .affirmative
        }
        if openingClause == "能" || openingClause == "是" || openingClause == "对" || openingClause == "行" || openingClause == "会" {
            return .affirmative
        }
        if matchesEnglishWordPrefix(openingLower, words: ["yes", "yeah", "sure", "definitely", "recommended", "safe", "worth it", "go ahead"]) {
            return .affirmative
        }
        return nil
    }

    private nonisolated static func evaluateWeightedPolarity(in sanitizedText: String) -> InlineGlancePolarity? {
        let clauses = splitWeightedClauses(in: sanitizedText)
        guard !clauses.isEmpty else { return nil }

        var negativeScore = 0.0
        var affirmativeScore = 0.0
        var cautiousScore = 0.0

        for clause in clauses {
            guard let pol = detectSingleClausePolarity(clause.text) else { continue }
            switch pol {
            case .negative:    negativeScore += clause.weight
            case .affirmative: affirmativeScore += clause.weight
            case .cautious:    cautiousScore += clause.weight
            case .neutral:     break
            }
        }

        if negativeScore == 0, affirmativeScore == 0, cautiousScore == 0 {
            return nil
        }
        if cautiousScore > max(negativeScore, affirmativeScore) {
            return .cautious
        }
        if negativeScore > affirmativeScore {
            return .negative
        }
        if affirmativeScore > negativeScore {
            return .affirmative
        }
        return .cautious
    }

    private nonisolated static func detectSingleClausePolarity(_ clause: String) -> InlineGlancePolarity? {
        let lower = clause.lowercased()

        let negativeSignals = [
            "不能", "不可以", "不建议", "不推荐", "别吃", "别买", "别用", "不要", "不宜", "不值得", "不值",
            "不安全", "不行", "不适合", "不划算", "没必要", "无需", "去不掉毒素", "无法消除毒素",
            "食物中毒", "直接扔掉", "建议丢弃", "千万不要", "尽量不要", "最好不要", "不太建议", "不太推荐",
            "风险很高", "危险", "不靠谱", "不是", "不会", "不对", "不可用", "无法使用", "反对"
        ]
        let negativeEnglishSignals = [
            "not safe", "unsafe", "not recommended", "do not", "don't", "cannot", "can't",
            "should not", "shouldn't", "avoid", "throw it away", "discard", "not worth", "never", "nope", "no"
        ]
        if negativeSignals.contains(where: { clause.contains($0) })
            || negativeEnglishSignals.contains(where: { containsEnglishPhrase(lower, phrase: $0) }) {
            return .negative
        }

        let cautiousSignals = [
            "视情况", "看情况", "取决于", "不一定", "因人而异", "有条件", "谨慎考虑", "需要权衡"
        ]
        let cautiousEnglishSignals = ["it depends", "depends on", "depends", "mixed", "partially", "maybe"]
        if cautiousSignals.contains(where: { clause.contains($0) })
            || cautiousEnglishSignals.contains(where: { containsEnglishPhrase(lower, phrase: $0) }) {
            return .cautious
        }

        let affirmativeSignals = [
            "可以吃", "可以买", "可以用", "可以", "完全能用", "完全能", "能吃", "能用", "能行",
            "彻底加热就行", "加热就行", "没问题", "放心吃", "放心用", "值得买", "值得", "推荐",
            "建议采用", "建议入手", "建议选择", "可行", "划算", "安全", "就行", "支持"
        ]
        let affirmativeEnglishSignals = [
            "yes", "safe to", "completely safe", "worth it", "recommended", "recommend",
            "go ahead", "fine to", "can eat", "can use", "works well", "safe"
        ]
        for token in affirmativeSignals {
            if let range = clause.range(of: token), !hasPrecedingNegation(in: clause, before: range.lowerBound) {
                return .affirmative
            }
        }
        if affirmativeEnglishSignals.contains(where: { containsEnglishPhrase(lower, phrase: $0) }) {
            return .affirmative
        }
        return nil
    }

    private nonisolated static func hasPrecedingNegation(in text: String, before index: String.Index) -> Bool {
        let distance = text.distance(from: text.startIndex, to: index)
        let lookback = min(distance, 3)
        guard lookback > 0 else { return false }
        let start = text.index(index, offsetBy: -lookback)
        let prefix = String(text[start..<index])
        return prefix.contains("不") || prefix.contains("没") || prefix.contains("别")
            || prefix.contains("非") || prefix.contains("未") || prefix.contains("无")
    }

    private nonisolated static func neutralizePseudoNegations(_ text: String) -> String {
        var s = text
        for phrase in chinesePseudoNegations {
            s = s.replacingOccurrences(of: phrase, with: " ")
        }
        for phrase in englishPseudoNegations {
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
            s = s.replacingOccurrences(
                of: "(?i)\\b\(escaped)\\b",
                with: " ",
                options: .regularExpression
            )
        }
        return s
    }

    private nonisolated static func containsPivotOrConcession(_ text: String) -> Bool {
        if chinesePivotMarkers.contains(where: { text.contains($0) }) { return true }
        if concessiveMarkers.contains(where: { text.contains($0) }) { return true }
        let lower = text.lowercased()
        if englishPivotMarkers.contains(where: { containsEnglishPhrase(lower, phrase: $0) }) { return true }
        if englishConcessiveMarkers.contains(where: { containsEnglishPhrase(lower, phrase: $0) }) { return true }
        return false
    }

    private nonisolated static func startsWithPivotMarker(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard !trimmed.isEmpty else { return false }
        for marker in chinesePivotMarkers where trimmed.hasPrefix(marker) {
            return true
        }
        return matchesEnglishWordPrefix(trimmed.lowercased(), words: englishPivotMarkers)
    }

    private nonisolated static func splitWeightedClauses(in sanitizedText: String) -> [WeightedClause] {
        let normalized = sanitizedText
            .replacingOccurrences(of: ". ", with: "。\n")
            .replacingOccurrences(of: "! ", with: "！\n")
            .replacingOccurrences(of: "? ", with: "？\n")
        let roughParts = normalized
            .components(separatedBy: CharacterSet(charactersIn: "，,。；;！!？?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var rawClauses: [(text: String, startsWithPivot: Bool)] = []
        for part in roughParts {
            splitOnPivotMarkers(part, into: &rawClauses)
        }
        guard !rawClauses.isEmpty else { return [] }

        let lastPivotIndex = rawClauses.lastIndex(where: \.startsWithPivot)
        let anyPivot = lastPivotIndex != nil
        var seenPivot = false

        var result: [WeightedClause] = []
        result.reserveCapacity(rawClauses.count)

        for (idx, item) in rawClauses.enumerated() {
            if item.startsWithPivot { seenPivot = true }
            let lower = item.text.lowercased()
            let isConcessive = concessiveMarkers.contains(where: { item.text.contains($0) })
                || englishConcessiveMarkers.contains(where: { containsEnglishPhrase(lower, phrase: $0) })

            let weight: Double
            if anyPivot {
                if seenPivot {
                    weight = (idx >= (lastPivotIndex ?? idx)) ? 2.8 : 2.3
                } else if isConcessive {
                    weight = 0.25
                } else {
                    weight = 0.65
                }
            } else {
                weight = isConcessive ? 0.4 : max(0.7, 1.0 - Double(idx) * 0.08)
            }
            result.append(WeightedClause(text: item.text, weight: weight, isPostPivot: seenPivot, isConcessive: isConcessive))
        }
        return result
    }

    private nonisolated static func splitOnPivotMarkers(
        _ segment: String,
        into output: inout [(text: String, startsWithPivot: Bool)]
    ) {
        var remaining = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        var currentStartsWithPivot = false

        while !remaining.isEmpty {
            guard let pivot = earliestPivotMatch(in: remaining) else {
                output.append((remaining, currentStartsWithPivot))
                return
            }
            let before = String(remaining[..<pivot.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !before.isEmpty {
                output.append((before, currentStartsWithPivot))
            }
            remaining = String(remaining[pivot.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            currentStartsWithPivot = true
        }
    }

    private nonisolated static func earliestPivotMatch(in text: String) -> Range<String.Index>? {
        var best: Range<String.Index>?
        for marker in chinesePivotMarkers {
            if let range = text.range(of: marker) {
                if let current = best {
                    if range.lowerBound < current.lowerBound
                        || (range.lowerBound == current.lowerBound && marker.count > text[current].count) {
                        best = range
                    }
                } else {
                    best = range
                }
            }
        }
        let lower = text.lowercased()
        for marker in englishPivotMarkers {
            var searchStart = lower.startIndex
            while searchStart < lower.endIndex,
                  let range = lower.range(of: marker, range: searchStart..<lower.endIndex) {
                let beforeOK = range.lowerBound == lower.startIndex || !lower[lower.index(before: range.lowerBound)].isLetter
                let afterOK = range.upperBound == lower.endIndex || !lower[range.upperBound].isLetter
                if beforeOK && afterOK {
                    let startOffset = lower.distance(from: lower.startIndex, to: range.lowerBound)
                    let endOffset = lower.distance(from: lower.startIndex, to: range.upperBound)
                    let mapped = text.index(text.startIndex, offsetBy: startOffset)..<text.index(text.startIndex, offsetBy: endOffset)
                    if best == nil || mapped.lowerBound < best!.lowerBound {
                        best = mapped
                    }
                    break
                }
                searchStart = range.upperBound
            }
        }
        return best
    }

    private nonisolated static func resolveVerdictWord(
        polarity: InlineGlancePolarity,
        cleanedText: String,
        promptFrame: PolarityPair?,
        intent: InlineGlancePromptIntent = .general
    ) -> String {
        switch polarity {
        case .affirmative:
            if let promptFrame { return promptFrame.affirmative }
            let lead = leadingAnalysisWindow(from: cleanedText)
            if lead.contains("推荐") { return "推荐" }
            if lead.contains("值得") { return "值得" }
            if lead.contains("建议") { return "建议" }
            if lead.contains("可以") { return "可以" }
            if lead.contains("能") { return "能" }
            return isMostlyASCII(lead) ? "Yes" : "推荐"

        case .negative:
            if let promptFrame { return promptFrame.negative }
            let lead = leadingAnalysisWindow(from: cleanedText)
            if lead.contains("不建议") { return "不建议" }
            if lead.contains("不推荐") { return "不推荐" }
            if lead.contains("不值") { return "不值" }
            if lead.contains("不能") || lead.contains("别吃") { return "不能" }
            if lead.contains("不要") { return "不要" }
            if lead.contains("不安全") { return "不安全" }
            return isMostlyASCII(lead) ? "No" : "不能"

        case .cautious:
            if let promptFrame { return promptFrame.cautious }
            let lead = leadingAnalysisWindow(from: cleanedText)
            if lead.contains("慎") { return "慎选" }
            if lead.contains("取决于") || lead.contains("视情况") || lead.contains("看情况") { return "看情况" }
            return isMostlyASCII(lead) ? "Depends" : "看情况"

        case .neutral:
            return extractNeutralHeadline(from: cleanedText, intent: intent)
        }
    }

    private nonisolated static func dominantVerdictWord(
        in cells: [RawCell],
        promptFrame: PolarityPair?
    ) -> String {
        guard let first = cells.first else { return "" }
        if let promptFrame {
            switch first.polarity {
            case .affirmative: return promptFrame.affirmative
            case .negative:    return promptFrame.negative
            case .cautious:    return promptFrame.cautious
            case .neutral:     break
            }
        }
        var counts: [String: Int] = [:]
        for c in cells { counts[c.verdictWord, default: 0] += 1 }
        return cells
            .map(\.verdictWord)
            .max { a, b in (counts[a] ?? 0) < (counts[b] ?? 0) } ?? first.verdictWord
    }

    /// 非是非题（开放选型/对比/生成）提取短结论词：
    /// 1. 先剥离「好的，」「当然，」「以下是」「Sure,」「Here is」等客套开场白，根治「好的这是」「以下是一」式 4 字硬截断；
    /// 2. 再去掉「推荐使用」「一个/一首」等引导词与量词，在自然词界（的 / 与 / 和 / 空格 / 标点）收尾；
    /// 3. 仍无高置信核心短语时，按题干意图回退为精炼标签（如「代码实现」「完整方案」「详细分析」）。
    nonisolated static func extractNeutralHeadline(
        from cleanedText: String,
        intent: InlineGlancePromptIntent = .general
    ) -> String {
        let window = stripPleasantryOpeners(leadingAnalysisWindow(from: cleanedText))
        var clause = firstClause(of: window)
        if let colon = clause.firstIndex(where: { $0 == "：" || $0 == ":" }), clause.distance(from: clause.startIndex, to: colon) >= 2 {
            clause = String(clause[..<colon]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        let prefixes = [
            "首选", "推荐选择", "建议选择", "推荐使用", "建议使用", "建议用", "推荐用", "更推荐", "优先选",
            "推荐", "建议", "选择", "倾向", "优先", "结论是", "答案是", "我会选", "我选"
        ]
        var body = clause
        for prefix in prefixes where body.hasPrefix(prefix) {
            let rest = String(body.dropFirst(prefix.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !rest.isEmpty {
                body = rest
                break
            }
        }
        body = body.trimmingCharacters(in: CharacterSet(charactersIn: "：:，,。！!？?「」“”\"' "))
        guard !body.isEmpty else { return intent.fallbackHeadline }

        // 英文短词跳过虚词并保留首个完整核心词（最多 12 字符），避免 4 字符腰斩成乱码。
        if isMostlyASCII(body) {
            let fillerWords: Set<String> = [
                "the", "a", "an", "this", "that", "it", "we", "i", "here", "here's", "is", "are", "below",
                "following", "of", "for", "your", "you", "my", "our", "simple", "quick", "basic",
                "use", "choose", "pick", "prefer", "try", "consider", "go", "with",
                "recommend", "recommendation", "verdict", "answer", "conclusion",
                "sure", "certainly", "okay", "ok", "absolutely", "course"
            ]
            let words = body
                .split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ":" || $0 == ";" })
                .map { String($0).trimmingCharacters(in: .punctuationCharacters) }
                .filter { !$0.isEmpty }
            if let chosen = words.first(where: { !fillerWords.contains($0.lowercased()) }) {
                if chosen.count <= 12 { return chosen }
                return String(chosen.prefix(11)) + "…"
            }
            return intent.fallbackHeadline
        }

        // 中文：循环去掉「为您 / 给你」等对象前缀、「一个 / 一首 / 一份」等量词与「关于 / 有关」介词。
        for _ in 0..<3 {
            guard let lead = neutralHeadlineLeadFillers.first(where: { body.hasPrefix($0) }) else { break }
            let rest = String(body.dropFirst(lead.count)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rest.isEmpty else { break }
            body = rest
        }
        guard !body.isEmpty, !isLowConfidenceHeadline(body) else { return intent.fallbackHeadline }
        if body.count <= neutralHeadlineMaxLength { return body }

        // 「详细的对比分析」「防抖函数的完整实现」：优先取最后一个「的」之后的 2–6 字核心名词短语。
        if let lastDe = body.lastIndex(of: "的") {
            let tail = String(body[body.index(after: lastDe)...]).trimmingCharacters(in: .whitespacesAndNewlines)
            if tail.count >= 2, tail.count <= neutralHeadlineMaxLength, !isLowConfidenceHeadline(tail) {
                return tail
            }
        }

        // 在自然词界收尾：优先截在「的 / 与 / 和 / 及 / 、 / 空格」等边界之前，且保留 2–6 字完整短语。
        let chars = Array(body)
        let boundaries: Set<Character> = ["的", "与", "和", "及", "、", " ", "（", "(", "—", "-", "："]
        var cut: Int?
        for i in stride(from: min(chars.count - 1, neutralHeadlineMaxLength), through: 2, by: -1) where boundaries.contains(chars[i]) {
            cut = i
            break
        }
        if let cut {
            let phrase = String(chars[..<cut]).trimmingCharacters(in: .whitespacesAndNewlines)
            if phrase.count >= 2, !isLowConfidenceHeadline(phrase) { return phrase }
        }
        // 「X 方案 / X 架构 / X 模式」等以名词后缀结尾的短语，截到后缀为止。
        for suffix in neutralHeadlineNounSuffixes {
            if let range = body.range(of: suffix) {
                let phrase = String(body[..<range.upperBound])
                if phrase.count >= 2, phrase.count <= neutralHeadlineMaxLength { return phrase }
            }
        }
        return intent.fallbackHeadline
    }

    /// 中性巨字结论词最长字数（中文）。
    nonisolated static let neutralHeadlineMaxLength = 6
    /// 代码类回答的巨字结论词。
    nonisolated static let codeVerdictWord = "代码方案"
    /// 围栏代码块字符占比达到该阈值即视为代码型回答（即使夹带少量说明文字）。
    nonisolated static let codeHeavyFenceRatio: Double = 0.38

    private nonisolated static let neutralHeadlineLeadFillers: [String] = [
        "为您整理的", "为你整理的", "为您", "为你", "给您", "给你", "帮您", "帮你",
        "一个", "一份", "一首", "一段", "一篇", "一套", "一种", "一些", "几个", "几种", "几点", "一下",
        "关于", "有关", "针对"
    ]
    private nonisolated static let neutralHeadlineNounSuffixes: [String] = [
        "方案", "架构", "模式", "方法", "思路", "实现", "框架", "工具", "策略", "版本"
    ]

    /// 常见客套开场白（中英文），会被循环剥离直到露出核心内容。
    nonisolated static let pleasantryOpeners: [String] = [
        "这是一个很好的问题", "这是个很好的问题", "这是个好问题", "很好的问题", "好问题",
        "谢谢提问", "感谢提问", "感谢您的提问", "简单来说", "简而言之", "总体而言", "总的来说",
        "从技术角度来看", "从技术角度看", "从安全角度来看", "从安全角度看", "老实说", "说实话",
        "先说结论", "直接给结论", "直接说结论", "结论如下", "一句话总结",
        "好的", "好嘞", "好呀", "好", "当然可以", "当然", "没问题", "可以的", "收到", "明白",
        "以下是", "以下为", "下面给出", "下面是", "下面为", "下面", "这是", "这里是", "这边是",
        "为您", "为你", "给您", "给你", "我来", "我将", "让我们", "让我",
        "that's a great question", "that is a great question", "great question", "good question",
        "thanks for asking", "to answer your question", "to be honest", "honestly",
        "in short", "bottom line", "to summarize", "well",
        "sure", "certainly", "of course", "absolutely", "okay", "ok",
        "here is", "here's", "here are", "below is", "below are", "the following is"
    ]

    /// 决策题专用安全客套前缀：仅剥离纯礼貌/铺垫开场（绝不误剥「可以/当然可以/是的/Yes/No/Sure」等直接立场词）。
    nonisolated static let decisionPleasantryOpeners: [String] = [
        "这是一个很好的问题", "这是个很好的问题", "这是个好问题", "很好的问题", "好问题",
        "谢谢提问", "感谢提问", "感谢您的提问", "简单来说", "简而言之", "总体而言", "总的来说",
        "从技术角度来看", "从技术角度看", "从安全角度来看", "从安全角度看", "老实说", "说实话",
        "先说结论", "直接给结论", "直接说结论", "结论如下", "一句话总结",
        "好的", "好嘞", "好呀", "收到", "明白",
        "that's a great question", "that is a great question", "great question", "good question",
        "thanks for asking", "to answer your question", "to be honest", "honestly",
        "in short", "bottom line", "to summarize", "well"
    ]

    /// 决策题前导安全剥离：消除「好问题！不能，……」「Great question! No, ...」等客套对极性识别与理由抽取的干扰。
    nonisolated static func stripDecisionPleasantries(_ text: String) -> String {
        stripOpeners(text, using: decisionPleasantryOpeners)
    }

    /// 循环剥离客套开场白与其后的分隔标点（如「好的，以下是为您整理的…」→「整理的…」）。
    nonisolated static func stripPleasantryOpeners(_ text: String) -> String {
        stripOpeners(text, using: pleasantryOpeners)
    }

    private nonisolated static func stripOpeners(_ text: String, using openers: [String]) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let separators = CharacterSet(charactersIn: "，,。.!！:：;；~～ \n—-")
        var changed = true
        var guardCount = 0
        while changed, guardCount < 8 {
            changed = false
            guardCount += 1
            let lower = s.lowercased()
            for opener in openers where lower.hasPrefix(opener) {
                let rest = s.dropFirst(opener.count)
                // 英文开场白必须在词界结束，避免把「Okapi」「Sureness」「Wellness」误剥。
                if opener.first?.isASCII == true, let next = rest.first, next.isLetter { continue }
                // 单字「好」只在后面紧跟分隔符时视为客套（避免「好用的…」被误剥）。
                if opener == "好", let next = rest.first, !"，,！!。 ".contains(next) { continue }
                let trimmed = String(rest).trimmingCharacters(in: separators)
                guard !trimmed.isEmpty else { return "" }
                s = trimmed
                changed = true
                break
            }
        }
        return s
    }

    /// 低置信短语：以代词/指示词/虚词开头或本身就是虚词，显示精炼标签更友好。
    private nonisolated static func isLowConfidenceHeadline(_ phrase: String) -> Bool {
        let lowStarts = ["这", "那", "以下", "下面", "如下", "我", "您", "你", "根据", "对于", "首先", "其实"]
        if lowStarts.contains(where: { phrase.hasPrefix($0) }) { return true }
        let fillers: Set<String> = ["的", "了", "是", "有", "如下", "以下", "内容", "回答"]
        return fillers.contains(phrase)
    }

    // MARK: - 题干意图识别

    /// 题干中的是非 / 对比选型线索：出现任一即视为需要表态的决策题，不按纯生成指令处理。
    nonisolated static func promptHasDecisionCue(_ prompt: String) -> Bool {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = p.lowercased()
        let cues = [
            "吗", "能不能", "是不是", "要不要", "该不该", "可不可以", "行不行", "值不值", "好不好", "会不会",
            "还是", "哪个", "哪种", "哪一个", "哪家", "对比", "比较", "选型", "区别", "优劣", "利弊",
            "推荐", "建议", "应该", "靠谱", "安全吗", "值得"
        ]
        if cues.contains(where: { p.contains($0) }) { return true }
        let englishCues = ["should ", "which ", " vs", "versus", "better", "compare", "worth", "is it ", "can i ", "pros and cons"]
        if englishCues.contains(where: { lower.contains($0) }) { return true }
        return false
    }

    /// 按题干识别生成类意图（写代码 / 写诗创作 / 翻译 / 润色改写 / 分析解释）。
    nonisolated static func classifyPromptIntent(_ prompt: String) -> InlineGlancePromptIntent {
        let p = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = p.lowercased()
        func has(_ tokens: [String]) -> Bool { tokens.contains { p.contains($0) || lower.contains($0) } }

        if has(["翻译", "译成", "译为", "翻成", "translate", "translation"]) { return .translate }
        if has(["润色", "改写", "重写", "精简", "扩写", "缩写", "校对", "polish", "rewrite", "proofread", "paraphrase"]) {
            return .rewrite
        }
        if has(["写诗", "写一首", "作诗", "一首诗", "诗歌", "散文", "小说", "故事", "文案", "写一篇", "作文", "歌词", "对联", "poem", "story", "essay", "lyrics", "slogan"]) {
            return .creative
        }
        let codeNouns = ["代码", "函数", "脚本", "算法", "正则", "sql", "类型定义", "组件",
                         "code", "function", "script", "regex", "snippet", "class", "program"]
        let codeVerbs = ["写", "实现", "编写", "生成", "给出", "implement", "write", "generate", "create", "build"]
        if has(codeNouns) && has(codeVerbs) { return .code }
        if has(["分析", "解释", "为什么", "原理", "介绍", "总结", "梳理", "怎么", "如何", "explain", "analyze", "analyse", "why", "how "]) {
            return .analysis
        }
        return .general
    }

    /// 围栏代码块（```…```，含未闭合尾部）字符数占原始回答总字符数的比例。
    nonisolated static func fencedCodeCharacterRatio(in raw: String) -> Double {
        let total = raw.trimmingCharacters(in: .whitespacesAndNewlines).count
        guard total > 0, raw.contains("```") else { return 0 }
        var codeChars = 0
        var inFence = false
        for line in raw.components(separatedBy: .newlines) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inFence.toggle()
                codeChars += trimmed.count
                continue
            }
            if inFence { codeChars += line.count }
        }
        return min(1, Double(codeChars) / Double(total))
    }

    // MARK: - 一句话理由提炼

    private nonisolated static func extractRationale(from cleanedText: String, verdictWord: String) -> String {
        let sentences = splitSentences(cleanedText)
        guard !sentences.isEmpty else { return "点击查看完整回答。" }

        var candidate = sentences[0]
        // 若首句仅是极短表态（如「不能」「可以」「不建议吃」「Yes」），取第二句作为核心理由。
        let strippedFirst = stripLeadingVerdictPrefix(from: candidate, verdictWord: verdictWord)
        if strippedFirst.count < 4, sentences.count >= 2 {
            candidate = sentences[1]
        } else if !strippedFirst.isEmpty {
            candidate = strippedFirst
        }

        candidate = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
        if candidate.isEmpty {
            candidate = sentences.first ?? "点击查看完整回答。"
        }
        return truncateRationale(candidate, maxLength: 38)
    }

    private nonisolated static func stripLeadingVerdictPrefix(from sentence: String, verdictWord: String) -> String {
        var s = sentence.trimmingCharacters(in: .whitespacesAndNewlines)
        let genericOpeners = [
            verdictWord + "吃", verdictWord + "用", verdictWord + "买", verdictWord,
            "不能吃", "不可以吃", "不建议吃", "不要吃", "不推荐", "不建议", "不可以", "不能", "不行", "不要",
            "可以吃", "能吃", "可以", "建议", "推荐", "是的", "不是", "看情况", "视情况",
            "yes", "no", "it depends", "depends"
        ]
        for opener in genericOpeners where !opener.isEmpty {
            if s.lowercased().hasPrefix(opener.lowercased()) {
                let after = s.dropFirst(opener.count)
                if let firstChar = after.first, "，,。！!？?：:；;—- ".contains(firstChar) {
                    let rest = String(after).trimmingCharacters(in: CharacterSet(charactersIn: "，,。！!？?：:；;—- "))
                    if !rest.isEmpty {
                        s = rest
                        break
                    }
                } else if after.isEmpty {
                    return ""
                }
            }
        }
        // 去掉常见连接词前缀，让理由更像人类口语总结。
        for connector in ["因为", "主要是因为", "由于", "原因是", "理由是", "because "] {
            if s.lowercased().hasPrefix(connector) {
                let rest = String(s.dropFirst(connector.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                if rest.count >= 4 {
                    s = rest
                    break
                }
            }
        }
        return s
    }

    private nonisolated static func truncateRationale(_ text: String, maxLength: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.count <= maxLength {
            if let last = trimmed.last, "。！？.!?".contains(last) {
                return trimmed
            }
            return isMostlyASCII(trimmed) ? "\(trimmed)." : "\(trimmed)。"
        }
        let prefix = String(trimmed.prefix(maxLength - 1))
            .trimmingCharacters(in: CharacterSet(charactersIn: "，,、：:；; "))
        return "\(prefix)…"
    }

    // MARK: - 核心分歧点提炼

    private nonisolated static func resolveDivergenceTopic(
        turn: Turn,
        cells: [InlineGlanceVerdictCell],
        rawCells: [RawCell],
        hasDisagreement: Bool
    ) -> String {
        // 1. 优先结合本轮已生成的 consensusAnalysis
        if let consensus = turn.consensusAnalysis {
            if hasDisagreement {
                if let point = consensus.disagreementPoints?.first?.point
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !point.isEmpty {
                    return formatTopic(prefix: "分歧", body: point)
                }
                if let dis = consensus.disagreements.first?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                   !dis.isEmpty {
                    return formatTopic(prefix: "分歧", body: dis)
                }
            } else if let agree = consensus.agreements.first?
                .trimmingCharacters(in: .whitespacesAndNewlines),
                !agree.isEmpty {
                return formatTopic(prefix: "共识", body: agree)
            }
        }

        // 2. 全票一致时的共识描述
        if !hasDisagreement {
            if let rationale = turn.compareVerdict?.rationale.trimmingCharacters(in: .whitespacesAndNewlines),
               !rationale.isEmpty {
                return formatTopic(prefix: "共识", body: rationale)
            }
            return "共识：\(cells.count) 个模型核心判断一致"
        }

        // 3. 本地智能提取核心分歧维度词（优先匹配多数/少数回答共同焦点）
        let combined = rawCells.map(\.cleanedText).joined(separator: " ")
        let minorityText = zip(cells, rawCells)
            .filter { $0.0.isMinority }
            .map { $0.1.cleanedText }
            .joined(separator: " ")
        let majorityText = zip(cells, rawCells)
            .filter { !$0.0.isMinority }
            .map { $0.1.cleanedText }
            .joined(separator: " ")

        let contrastDimensions: [(keywords: [String], topic: String)] = [
            (["加热", "热透", "复热", "高温", "reheat", "heat"], "加热够不够"),
            (["毒素", "细菌", "中毒", "变质", "安全", "风险", "toxic", "bacteria", "risk"], "安全风险边界"),
            (["价格", "成本", "性价比", "预算", "划算", "贵", "price", "cost", "budget"], "成本与性价比"),
            (["性能", "速度", "延迟", "吞吐", "效率", "performance", "speed", "latency"], "性能与效率取舍"),
            (["时间", "小时", "隔夜", "保质期", "时长", "hours", "overnight"], "时效边界判断"),
            (["维护", "复杂度", "学习成本", "上手", "maintain", "complex"], "复杂度与维护成本"),
            (["稳定", "兼容", "生态", "成熟度", "stability", "ecosystem"], "稳定性与生态考量"),
            (["隐私", "合规", "加密", "数据安全", "privacy", "compliance", "gdpr"], "隐私与合规要求"),
            (["迁移", "重构", "改造成本", "升级路径", "migration", "refactor"], "迁移与改造成本"),
            (["并发", "扩展", "分布式", "高可用", "concurrency", "scalability"], "并发与扩展架构")
        ]

        // 优先命中「多数派与少数派都提及」的焦点维度（最精准的核心分歧！）
        for dim in contrastDimensions {
            let inMinority = dim.keywords.contains(where: { minorityText.localizedCaseInsensitiveContains($0) })
            let inMajority = dim.keywords.contains(where: { majorityText.localizedCaseInsensitiveContains($0) })
            if inMinority && inMajority {
                return "分歧：\(dim.topic)"
            }
        }
        // 数值对比分歧：多数派与少数派给出不同带单位数值（如「2小时 vs 4小时」「30% vs 60%」）
        if let numericTopic = extractNumericDivergenceTopic(majorityText: majorityText, minorityText: minorityText) {
            return numericTopic
        }
        // 次优命中任一关键维度
        for dim in contrastDimensions {
            if dim.keywords.contains(where: { combined.localizedCaseInsensitiveContains($0) }) {
                return "分歧：\(dim.topic)"
            }
        }

        // 回退：提取少数异议派首句作为核心分歧依据
        if let dissenter = cells.first(where: \.isMinority) {
            let short = dissenter.rationale
                .trimmingCharacters(in: CharacterSet(charactersIn: "。！？.!?… "))
            if !short.isEmpty {
                return formatTopic(prefix: "分歧", body: short)
            }
        }
        return "分歧：核心依据存在差异"
    }

    /// 当多数派与少数派在同单位数值上存在差异（如 `10ms` vs `80ms`、`30%` vs `70%`）时，提炼直观数值对比分歧。
    nonisolated static func extractNumericDivergenceTopic(majorityText: String, minorityText: String) -> String? {
        let pattern = #"(\d+(?:\.\d+)?)\s*(%|ms|s|秒|分钟|小时|天|年|元|万|亿|GB|MB|KB|倍|次|美元)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]) else {
            return nil
        }
        func extractPairs(from text: String) -> [(value: String, unit: String, display: String)] {
            let ns = text as NSString
            let matches = regex.matches(in: text, range: NSRange(location: 0, length: ns.length))
            return matches.compactMap { m in
                guard m.numberOfRanges >= 3 else { return nil }
                let val = ns.substring(with: m.range(at: 1))
                let unit = ns.substring(with: m.range(at: 2))
                return (val, unit.lowercased(), "\(val)\(unit)")
            }
        }
        let maj = extractPairs(from: majorityText)
        let min = extractPairs(from: minorityText)
        for m1 in maj {
            if let m2 = min.first(where: { $0.unit == m1.unit && $0.value != m1.value }) {
                return formatTopic(prefix: "分歧", body: "数值判断（\(m1.display) vs \(m2.display)）")
            }
        }
        return nil
    }

    private nonisolated static func formatTopic(prefix: String, body: String) -> String {
        var cleaned = stripMarkdown(body)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        for existing in ["分歧：", "分歧:", "共识：", "共识:"] where cleaned.hasPrefix(existing) {
            cleaned = String(cleaned.dropFirst(existing.count)).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        cleaned = cleaned.trimmingCharacters(in: CharacterSet(charactersIn: "。！？.!? "))
        if cleaned.count > 22 {
            cleaned = String(cleaned.prefix(21)) + "…"
        }
        return "\(prefix)：\(cleaned)"
    }

    // MARK: - 模型短名与匿名编号

    private nonisolated static func anonymousCode(for index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        if index < letters.count { return String(letters[index]) }
        return "\(index + 1)"
    }

    private nonisolated static func buildShortNames(for configs: [ProviderConfig]) -> [String] {
        let baseNames = configs.map { shortBrandName(for: $0) }
        var freq: [String: Int] = [:]
        for name in baseNames { freq[name, default: 0] += 1 }

        return zip(configs, baseNames).map { cfg, base in
            if (freq[base] ?? 0) <= 1 { return base }
            let trimmed = cfg.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                return String(trimmed.prefix(14))
            }
            return String(cfg.model.prefix(14))
        }
    }

    private nonisolated static func shortBrandName(for config: ProviderConfig) -> String {
        let name = config.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let probe = "\(name) \(model)".lowercased()

        if probe.contains("claude") || config.kind == .anthropic { return "Claude" }
        if probe.contains("gemini") || config.kind == .gemini { return "Gemini" }
        if probe.contains("deepseek") { return "DeepSeek" }
        if probe.contains("kimi") || probe.contains("moonshot") { return "Kimi" }
        if probe.contains("qwen") || probe.contains("通义") { return "Qwen" }
        if probe.contains("glm") || probe.contains("智谱") { return "GLM" }
        if probe.contains("gpt") || probe.contains("openai") || probe.contains("o1") || probe.contains("o3") || probe.contains("o4") {
            return "GPT"
        }
        if probe.contains("grok") { return "Grok" }
        if probe.contains("llama") { return "Llama" }
        if config.kind == .appleFM { return "Apple AI" }
        if !name.isEmpty { return String(name.prefix(10)) }
        return String(model.prefix(10))
    }

    // MARK: - 文本清洗与分句工具

    private nonisolated static func detectPureCodeResponse(raw: String, cleaned: String) -> (isPureCode: Bool, language: String?) {
        guard raw.contains("```") else { return (false, nil) }
        let meaningful = cleaned.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard meaningful.count < 2 else { return (false, nil) }
        return (true, extractFirstCodeFenceLanguage(from: raw))
    }

    private nonisolated static func extractFirstCodeFenceLanguage(from raw: String) -> String? {
        guard let fenceRange = raw.range(of: "```") else { return nil }
        let after = raw[fenceRange.upperBound...]
        let firstLine = after.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !firstLine.isEmpty, firstLine.count <= 16, !firstLine.contains(" ") else { return nil }
        switch firstLine.lowercased() {
        case "swift": return "Swift"
        case "python", "py": return "Python"
        case "javascript", "js": return "JS"
        case "typescript", "ts": return "TS"
        case "sql": return "SQL"
        case "json": return "JSON"
        case "bash", "sh", "zsh", "shell": return "Shell"
        case "go", "golang": return "Go"
        case "rust", "rs": return "Rust"
        case "java": return "Java"
        case "kotlin", "kt": return "Kotlin"
        case "c", "cpp", "c++": return firstLine.uppercased()
        case "html": return "HTML"
        case "css": return "CSS"
        case "yaml", "yml": return "YAML"
        default:
            return firstLine.prefix(1).uppercased() + firstLine.dropFirst()
        }
    }

    private nonisolated static func replacingMatches(
        in string: String,
        regex: NSRegularExpression,
        template: String
    ) -> String {
        let range = NSRange(string.startIndex..<string.endIndex, in: string)
        return regex.stringByReplacingMatches(in: string, options: [], range: range, withTemplate: template)
    }

    private nonisolated static func stripMarkdown(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n")
        // 移除思考标签 <think>...</think> / <thinking>...</thinking>
        s = replacingMatches(in: s, regex: thinkTagRegex, template: " ")
        // 完整移除围栏代码块 ```...```（含未闭合尾部围栏），避免源码关键字误判为结论极性
        s = replacingMatches(in: s, regex: closedFenceRegex, template: " ")
        s = replacingMatches(in: s, regex: unclosedFenceRegex, template: " ")
        // 去掉 Markdown 链接，仅保留文本：[label](url) -> label
        s = replacingMatches(in: s, regex: markdownLinkRegex, template: "$1")
        // 去掉句级引用角标 [1] [2]
        s = replacingMatches(in: s, regex: citationTagRegex, template: "")
        // 去掉强调符号与行内代码反引号
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        s = s.replacingOccurrences(of: "`", with: "")
        // 去掉行首标题 / 引用 / 列表符
        let lines = s
            .components(separatedBy: .newlines)
            .map { line -> String in
                var l = line.trimmingCharacters(in: .whitespaces)
                while l.hasPrefix("#") || l.hasPrefix(">") || l.hasPrefix("-") || l.hasPrefix("*") || l.hasPrefix("•") {
                    l = String(l.dropFirst()).trimmingCharacters(in: .whitespaces)
                }
                return l
            }
            .filter { !$0.isEmpty }
        return lines.joined(separator: "\n")
    }

    private nonisolated static func leadingAnalysisWindow(from cleaned: String) -> String {
        var s = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        let wrappers = [
            "结论：", "结论:", "简短回答：", "简短回答:", "一句话结论：", "一句话结论:",
            "简而言之，", "简而言之：", "总结：", "总结:", "tl;dr:", "verdict:", "short answer:"
        ]
        for w in wrappers {
            if s.lowercased().hasPrefix(w) {
                s = String(s.dropFirst(w.count)).trimmingCharacters(in: .whitespacesAndNewlines)
                break
            }
        }
        let sentences = splitSentences(s)
        return sentences.prefix(2).joined(separator: " ")
    }

    private nonisolated static func firstClause(of text: String) -> String {
        let delimiters = CharacterSet(charactersIn: "，,。！!？?；;\n")
        if let range = text.rangeOfCharacter(from: delimiters) {
            return String(text[..<range.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private nonisolated static func splitSentences(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        let chars = Array(text)
        for (i, ch) in chars.enumerated() {
            if ch == "\n" {
                let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { result.append(t) }
                current = ""
                continue
            }
            current.append(ch)
            let isCJKBreak = (ch == "。" || ch == "！" || ch == "？")
            let isASCIIBreak = (ch == "." || ch == "!" || ch == "?")
                && (i + 1 >= chars.count || chars[i + 1].isWhitespace)
            if isCJKBreak || isASCIIBreak {
                let t = current.trimmingCharacters(in: .whitespacesAndNewlines)
                if !t.isEmpty { result.append(t) }
                current = ""
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }
        return result
    }

    private nonisolated static func matchesEnglishWordPrefix(_ lower: String, words: [String]) -> Bool {
        for word in words {
            if lower == word { return true }
            if lower.hasPrefix(word) {
                let rest = lower.dropFirst(word.count)
                if let next = rest.first, !next.isLetter {
                    return true
                }
            }
        }
        return false
    }

    private nonisolated static func containsEnglishPhrase(_ lower: String, phrase: String) -> Bool {
        guard let range = lower.range(of: phrase) else { return false }
        let beforeOK = range.lowerBound == lower.startIndex || !lower[lower.index(before: range.lowerBound)].isLetter
        let afterOK = range.upperBound == lower.endIndex || !lower[range.upperBound].isLetter
        return beforeOK && afterOK
    }

    /// 生成「针对本轮速览分歧一键定向追问」的结构化提示词（纯函数，便于测试与复盘）。
    nonisolated static func disagreementFollowUpPrompt(for data: InlineGlanceData, anonymous: Bool = false) -> String {
        var lines: [String] = []
        lines.append("针对原问题「\(data.prompt)」，各模型刚刚出现分歧（\(data.headline(anonymous: anonymous))，\(data.divergenceTopic)）：")
        lines.append("")
        for cell in data.cells {
            let role = cell.isMinority ? "异议" : "主流"
            lines.append("- \(cell.displayLabel(anonymous: anonymous))（\(role)·\(cell.verdictWord)）：\(cell.rationale)")
        }
        lines.append("")
        lines.append("请围绕核心分歧点逐一核查事实依据与适用边界，并给出最稳妥的最终结论。")
        return lines.joined(separator: "\n")
    }

    private nonisolated static func isMostlyASCII(_ text: String) -> Bool {
        let nonSpace = text.filter { !$0.isWhitespace }
        guard !nonSpace.isEmpty else { return false }
        let asciiCount = nonSpace.filter(\.isASCII).count
        return Double(asciiCount) / Double(nonSpace.count) >= 0.7
    }
}

// MARK: - 对话内 1:1「一眼看结论」速览预览卡视图

/// 「一眼看结论」速览卡在窄屏（320–466pt）、Duo 双栏与大字号下的自适应布局策略（纯函数，便于单测验证）。
enum InlineGlanceLayout {
    /// 含「转社媒」三按钮时，底部问题坞保持单行所需的最小聊天列宽。
    nonisolated static let bottomDockSingleRowMinWidthWithSocial: CGFloat = 440
    /// 仅「海报 + 再问一次」两按钮时，底部问题坞保持单行所需的最小聊天列宽。
    nonisolated static let bottomDockSingleRowMinWidth: CGFloat = 350
    /// 顶部琥珀金横幅保持左右并排所需的最小聊天列宽。
    nonisolated static let headerBannerSingleRowMinWidth: CGFloat = 340
    /// 2×2 宫格保持 2 列并排所需的最小聊天列宽。
    nonisolated static let twoColumnGridMinWidth: CGFloat = 290

    /// 底部问题坞是否应将「原问题」与「再问一次 / 海报 / 转社媒」操作行上下堆叠，防止窄屏下原问题被挤压成竖排单字。
    nonisolated static func stacksBottomDock(
        columnWidth: CGFloat,
        isCompact: Bool,
        hasSocialButton: Bool,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> Bool {
        if dynamicTypeSize >= .xxLarge { return true }
        if columnWidth.isFinite, columnWidth > 0 {
            let threshold = hasSocialButton ? bottomDockSingleRowMinWidthWithSocial : bottomDockSingleRowMinWidth
            return columnWidth < threshold
        }
        return isCompact && hasSocialButton
    }

    /// 顶部琥珀金横幅是否应将结论标题与「A/B / 看对比」控件上下堆叠。
    nonisolated static func stacksHeaderBanner(
        columnWidth: CGFloat,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> Bool {
        if dynamicTypeSize >= .accessibility1 { return true }
        if columnWidth.isFinite, columnWidth > 0 {
            return columnWidth < headerBannerSingleRowMinWidth
        }
        return false
    }

    /// 宫格列数：常规 2 列；单卡、极窄列（< 290pt）或特大辅助字号（>= .accessibility2）降级为 1 列防止文字截断。
    nonisolated static func gridColumnCount(
        cellCount: Int,
        columnWidth: CGFloat,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> Int {
        guard cellCount > 1 else { return 1 }
        if dynamicTypeSize >= .accessibility2 { return 1 }
        if columnWidth.isFinite, columnWidth > 0, columnWidth < twoColumnGridMinWidth {
            return 1
        }
        return 2
    }

    /// 折痕对齐时宫格单列的最小可读宽度（巨字结论 + 3 行理由）。
    nonisolated static let hingeAlignedCellMinWidth: CGFloat = 130

    /// 是否启用物理折痕对齐：iOS 真机内屏展开态启用；macOS 仅在 7.6" 内屏模拟预览中启用，避免普通桌面窗口出现无意义的偏心中缝。
    nonisolated static func appliesHingeAlignment(isInnerUnfolded: Bool, isSimulatedPreview: Bool) -> Bool {
        guard isInnerUnfolded else { return false }
        #if os(iOS)
        return true
        #else
        return isSimulatedPreview
        #endif
    }

    /// 速览卡操作按钮的等效点击热区：iOS 严格 ≥ 44pt，macOS 保持紧凑视觉尺寸。
    nonisolated static func actionMinimumHitSize(isIOS: Bool, desktopSize: CGFloat) -> CGFloat {
        isIOS ? 44 : desktopSize
    }
}

/// 1:1 还原参考图视觉体系的对话内速览预览卡：
/// - 顶部琥珀金横幅（`#F7B519`）：多数/少数统计 + 核心分歧 + 右侧下划线 **`看对比`**
/// - 中部 2×2 巨字结论宫格：多数派浅白底（`#F5F7FA`），少数异议派暖鹅黄底（`#FCE39C`）
/// - 底部深海军蓝问题坞（`#0D1B36`）：用户原提问 + 纯白 **`再问一次`** 胶囊 + 分享海报图标
struct InlineGlanceCardView: View {
    let data: InlineGlanceData
    @Binding var useAnonymousNames: Bool
    var isAskAgainDisabled: Bool = false
    var onExpandCompare: () -> Void
    var onAskAgain: () -> Void
    var onSharePoster: () -> Void
    var onOpenSocialStudio: (() -> Void)? = nil
    var onFollowUpDivergence: (() -> Void)? = nil
    var onEditTurn: (() -> Void)? = nil
    var onFoldTurn: (() -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    /// 视口度量与 Duo 形态：用于把 2×2 宫格中缝对齐到 951×669 书本展开态的物理折痕。
    @Environment(\.duoViewportMetrics) private var viewportMetrics
    @Environment(\.duoLayoutContext) private var duoContext
    /// 2×2 宫格在 `kown.duoViewport` 命名坐标空间中的实测外框。
    @State private var gridFrameInViewport: CGRect = .zero

    private var isCompact: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(
            horizontal: hSizeClass,
            columnWidth: chatColumnWidth
        )
        #else
        return chatColumnWidth > 0 && chatColumnWidth < 520
        #endif
    }

    private var shellCorner: CGFloat { isCompact ? 22 : 24 }
    private var innerPadding: CGFloat { isCompact ? 10 : 12 }
    private var sectionSpacing: CGFloat { isCompact ? 10 : 12 }

    private var gridColumnCount: Int {
        InlineGlanceLayout.gridColumnCount(
            cellCount: data.cells.count,
            columnWidth: chatColumnWidth,
            dynamicTypeSize: dynamicTypeSize
        )
    }

    private var gridColumns: [GridItem] {
        let colSpacing: CGFloat = isCompact ? 9 : 11
        if gridColumnCount == 2, let aligned = hingeAlignedGridColumns(baseSpacing: colSpacing) {
            return aligned
        }
        return Array(
            repeating: GridItem(.flexible(), spacing: colSpacing, alignment: .top),
            count: gridColumnCount
        )
    }

    /// 书本展开态（951×669）下让宫格 24pt 中缝骑在物理折痕上；两列都放不下最小可读宽度时返回 nil 维持均分。
    private func hingeAlignedGridColumns(baseSpacing: CGFloat) -> [GridItem]? {
        guard InlineGlanceLayout.appliesHingeAlignment(
            isInnerUnfolded: duoContext.isInnerUnfolded,
            isSimulatedPreview: duoContext.isSimulatedPreview
        ) else { return nil }
        let full = viewportMetrics.fullViewportRect(from: gridFrameInViewport)
        let plan = AdaptivePanelGrid<EmptyView>.hingeLayoutPlan(
            base: .init(
                columnCount: 2,
                columnSpacing: baseSpacing,
                rowSpacing: baseSpacing,
                estimatedColumnWidth: max(0, (full.width - baseSpacing) / 2),
                usesDualColumnCreaseGutter: false
            ),
            gridWidth: full.width,
            gridMinXInViewport: full.minX,
            viewportSize: viewportMetrics.size,
            isInnerUnfolded: true,
            allowsPortraitSingleColumn: false,
            minimumReadableColumnWidth: InlineGlanceLayout.hingeAlignedCellMinWidth
        )
        return AdaptivePanelGrid<EmptyView>.hingeAlignedGridItems(for: plan, alignment: .top)
    }

    private var dockHitTarget: CGFloat {
        #if os(iOS)
        return InlineGlanceLayout.actionMinimumHitSize(isIOS: true, desktopSize: 36)
        #else
        return InlineGlanceLayout.actionMinimumHitSize(isIOS: false, desktopSize: isCompact ? 34 : 36)
        #endif
    }

    var body: some View {
        let card = VStack(alignment: .leading, spacing: sectionSpacing) {
            amberHeaderBanner
            verdictBentoGrid
            bottomQuestionDock
        }
        .padding(innerPadding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: shellCorner, style: .continuous)
                .fill(InlineGlancePalette.shellCanvas)
        )
        .overlay {
            RoundedRectangle(cornerRadius: shellCorner, style: .continuous)
                .strokeBorder(
                    colorScheme == .dark
                        ? Color.white.opacity(0.18)
                        : InlineGlancePalette.dockNavy.opacity(0.14),
                    lineWidth: 1.25
                )
        }
        .shadow(
            color: colorScheme == .dark
                ? Color.black.opacity(0.38)
                : InlineGlancePalette.dockNavy.opacity(0.11),
            radius: 18,
            x: 0,
            y: 8
        )
        .kownEraseToAnyView()

        card
            .contextMenu {
                Button {
                    onExpandCompare()
                } label: {
                    Label("看对比（展开全文）", systemImage: "rectangle.split.2x1")
                }
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        useAnonymousNames.toggle()
                    }
                } label: {
                    Label(
                        useAnonymousNames ? "显示模型名称" : "切换匿名 AI A/B/C/D",
                        systemImage: useAnonymousNames ? "tag" : "theatermasks"
                    )
                }
                Divider()
                Button {
                    onAskAgain()
                } label: {
                    Label("再问一次", systemImage: "arrow.clockwise")
                }
                .disabled(isAskAgainDisabled)
                if let onEditTurn {
                    Button {
                        onEditTurn()
                    } label: {
                        Label("编辑并重发", systemImage: "pencil")
                    }
                }
                Button {
                    onSharePoster()
                } label: {
                    Label("生成 1:1 分享海报", systemImage: "square.and.arrow.up")
                }
                if let onOpenSocialStudio {
                    Button {
                        onOpenSocialStudio()
                    } label: {
                        Label("转社媒创作（小红书/公众号/串推/提词）", systemImage: "sparkles.rectangle.stack")
                    }
                }
                if let onFoldTurn {
                    Divider()
                    Button {
                        onFoldTurn()
                    } label: {
                        Label("折叠整轮", systemImage: "rectangle.compress.vertical")
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("kown.glance.card")
            .kownEraseToAnyView()
    }

    // MARK: - 顶部琥珀金横幅（#F7B519）

    private var amberHeaderBanner: some View {
        let forceStacked = InlineGlanceLayout.stacksHeaderBanner(
            columnWidth: chatColumnWidth,
            dynamicTypeSize: dynamicTypeSize
        )
        return Group {
            if forceStacked {
                VStack(alignment: .leading, spacing: 8) {
                    bannerHeadlineBlock
                    HStack {
                        Spacer(minLength: 0)
                        bannerControls
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        bannerHeadlineBlock
                        bannerControls
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        bannerHeadlineBlock
                        HStack {
                            Spacer(minLength: 0)
                            bannerControls
                        }
                    }
                }
            }
        }
        .padding(.horizontal, isCompact ? 13 : 16)
        .padding(.vertical, isCompact ? 11 : 13)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(bannerFill)
        )
        .accessibilityIdentifier(data.isNeutralOverview ? "kown.glance.overviewBanner" : "kown.glance.amberBanner")
    }

    /// 顶栏底色：有立场分歧/共识时沿用琥珀金；开放题 / 代码题无立场时改用清爽深蓝石板色，避免误报分歧。
    private var bannerFill: Color {
        data.isNeutralOverview ? InlineGlancePalette.overviewSlate : InlineGlancePalette.bannerAmber
    }

    private var bannerInk: Color {
        data.isNeutralOverview ? InlineGlancePalette.overviewInk : InlineGlancePalette.inkPrimary
    }

    private var bannerHeadlineBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(data.headline(anonymous: useAnonymousNames))
                .font(.system(size: isCompact ? 15.5 : 17.5, weight: .heavy, design: .rounded))
                .foregroundStyle(bannerInk)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("kown.glance.headline")

            Text(data.divergenceTopic)
                .font(.system(size: isCompact ? 13 : 14.5, weight: .bold, design: .rounded))
                .foregroundStyle(bannerInk.opacity(0.86))
                .lineLimit(2)
                .truncationMode(.tail)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("kown.glance.divergence")

            if data.synthesisBadgeLabel != nil || data.failedPanelNotice != nil {
                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 4) {
                    if let synthesisLabel = data.synthesisBadgeLabel {
                        Label(
                            synthesisLabel,
                            systemImage: synthesisLabel.contains("裁判") ? "scale.3d" : "crown.fill"
                        )
                        .font(.system(size: 10.5, weight: .bold, design: .rounded))
                        .foregroundStyle(bannerInk)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(bannerInk.opacity(0.11), in: Capsule())
                        .accessibilityIdentifier("kown.glance.synthesisBadge")
                    }
                    if let failedNotice = data.failedPanelNotice {
                        Label(failedNotice, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(bannerInk)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(bannerInk.opacity(0.14), in: Capsule())
                            .accessibilityIdentifier("kown.glance.failedNotice")
                    }
                }
                .padding(.top, 2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var bannerControls: some View {
        HStack(spacing: isCompact ? 6 : 8) {
            if data.hasDisagreement, let onFollowUpDivergence {
                Button {
                    onFollowUpDivergence()
                } label: {
                    Label("追问分歧", systemImage: "arrowshape.turn.up.left.fill")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(bannerInk)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(bannerInk.opacity(0.14), in: Capsule())
                        .frame(minHeight: TapTarget.chipHeight ?? 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(FooterChipButtonStyle())
                .help("围绕本轮核心分歧一键填入定向追问")
                .accessibilityLabel("针对本轮核心分歧一键定向追问")
                .accessibilityIdentifier("kown.glance.followUpDivergence")
            }

            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                    useAnonymousNames.toggle()
                }
            } label: {
                Text(useAnonymousNames ? "A/B" : "模型")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(bannerInk.opacity(0.88))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(bannerInk.opacity(0.12), in: Capsule())
                    .frame(minWidth: TapTarget.chipHeight ?? 32, minHeight: TapTarget.chipHeight ?? 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FooterChipButtonStyle())
            .accessibilityLabel(useAnonymousNames ? "当前匿名视角，点击显示模型名" : "当前显示模型名，点击切换匿名 AI A/B/C/D")
            .accessibilityIdentifier("kown.glance.anonymousToggle")

            Button {
                onExpandCompare()
            } label: {
                Text("看对比")
                    .font(.system(size: isCompact ? 14 : 15, weight: .bold, design: .rounded))
                    .underline(true, color: bannerInk)
                    .foregroundStyle(bannerInk)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 6)
                    .frame(minWidth: TapTarget.chipHeight ?? 44, minHeight: TapTarget.chipHeight ?? 32)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FooterChipButtonStyle())
            .accessibilityLabel("看对比，展开各模型完整回答")
            .accessibilityIdentifier("kown.glance.expandCompare")
        }
        .fixedSize()
    }

    // MARK: - 中部 2×2 巨字结论宫格

    private var verdictBentoGrid: some View {
        LazyVGrid(columns: gridColumns, alignment: .leading, spacing: isCompact ? 9 : 11) {
            ForEach(data.cells) { cell in
                Button {
                    onExpandCompare()
                } label: {
                    verdictCellCard(cell)
                }
                .buttonStyle(InlineGlanceCellButtonStyle())
                .accessibilityLabel("\(cell.displayLabel(anonymous: useAnonymousNames))，结论：\(cell.verdictWord)，\(cell.rationale)")
                .accessibilityHint("点击展开完整多模型对比回答")
            }
        }
        // 在 kown.duoViewport 命名坐标空间量宫格外框，换算物理折痕在宫格本地坐标中的位置。
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(iPhoneDuoSpec.viewportCoordinateSpaceName))
        } action: { frame in
            guard frame.width.isFinite, frame.width > 0 else { return }
            if abs(frame.width - gridFrameInViewport.width) > 1 || abs(frame.minX - gridFrameInViewport.minX) > 0.5 {
                gridFrameInViewport = frame
            }
        }
    }

    private func verdictCellCard(_ cell: InlineGlanceVerdictCell) -> some View {
        let surface = cell.isMinority ? InlineGlancePalette.minoritySurface : InlineGlancePalette.majoritySurface
        let stroke = cell.isMinority
            ? InlineGlancePalette.bannerAmber.opacity(0.42)
            : InlineGlancePalette.inkPrimary.opacity(0.06)

        return VStack(alignment: .leading, spacing: isCompact ? 5 : 6) {
            Text(cell.displayLabel(anonymous: useAnonymousNames))
                .font(.system(size: isCompact ? 11.5 : 12.5, weight: .bold, design: .rounded))
                .foregroundStyle(
                    cell.isMinority
                        ? InlineGlancePalette.inkPrimary.opacity(0.76)
                        : InlineGlancePalette.inkSecondary
                )
                .lineLimit(1)
                .truncationMode(.tail)

            Text(cell.verdictWord)
                .font(.system(
                    size: Self.verdictFontSize(for: cell.verdictWord, compact: isCompact),
                    weight: .heavy,
                    design: .rounded
                ))
                .foregroundStyle(InlineGlancePalette.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.64)
                .padding(.top, 1)

            Text(cell.rationale)
                .font(.system(size: isCompact ? 13.5 : 14.5, weight: .medium, design: .rounded))
                .foregroundStyle(InlineGlancePalette.inkRationale)
                .lineSpacing(2)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)
        }
        .padding(.horizontal, isCompact ? 13 : 16)
        .padding(.vertical, isCompact ? 13 : 15)
        .frame(
            maxWidth: .infinity,
            minHeight: isCompact ? 138 : 158,
            alignment: .topLeading
        )
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(surface)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(stroke, lineWidth: 1)
        }
    }

    /// 巨字结论词字号策略（36–42pt .heavy 区间，自动按字数微调防止换行）。
    nonisolated static func verdictFontSize(for word: String, compact: Bool) -> CGFloat {
        let count = word.count
        if count <= 2 {
            return compact ? 38 : 42
        } else if count <= 4 {
            return compact ? 36 : 38
        } else {
            return 36
        }
    }

    // MARK: - 底部深海军蓝问题坞（#0D1B36）

    private var bottomQuestionDock: some View {
        let shouldStack = InlineGlanceLayout.stacksBottomDock(
            columnWidth: chatColumnWidth,
            isCompact: isCompact,
            hasSocialButton: onOpenSocialStudio != nil,
            dynamicTypeSize: dynamicTypeSize
        )
        return Group {
            if shouldStack {
                VStack(alignment: .leading, spacing: 9) {
                    dockPromptText
                    HStack(spacing: 8) {
                        Spacer(minLength: 0)
                        dockActionButtons(showSocialLabel: true)
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        dockPromptText
                        dockActionButtons(showSocialLabel: !isCompact)
                            .fixedSize()
                    }
                    VStack(alignment: .leading, spacing: 9) {
                        dockPromptText
                        HStack(spacing: 8) {
                            Spacer(minLength: 0)
                            dockActionButtons(showSocialLabel: true)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, isCompact ? 13 : 16)
        .padding(.vertical, isCompact ? 10 : 12)
        .background(
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .fill(InlineGlancePalette.dockNavy)
        )
    }

    private var dockPromptText: some View {
        Text(data.prompt)
            .font(.system(size: isCompact ? 13.5 : 14.5, weight: .medium, design: .rounded))
            .foregroundStyle(Color.white.opacity(0.95))
            .lineLimit(2)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func dockActionButtons(showSocialLabel: Bool) -> some View {
        let hit = dockHitTarget
        return HStack(spacing: 8) {
            if let onOpenSocialStudio {
                Button {
                    onOpenSocialStudio()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "sparkles.rectangle.stack")
                            .font(.system(size: 12, weight: .bold))
                        if showSocialLabel {
                            Text("转社媒")
                                .font(.system(size: 12.5, weight: .bold, design: .rounded))
                                .lineLimit(1)
                        }
                    }
                    .foregroundStyle(InlineGlancePalette.bannerAmber)
                    .padding(.horizontal, showSocialLabel ? 11 : 10)
                    .frame(minWidth: hit, minHeight: hit)
                    .background(InlineGlancePalette.bannerAmber.opacity(0.16), in: Capsule(style: .continuous))
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(InlineGlancePalette.bannerAmber.opacity(0.42), lineWidth: 0.75)
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(FooterChipButtonStyle())
                .help("一键将本轮多模型回答转入社媒创作中心")
                .accessibilityLabel("转社媒创作")
                .accessibilityIdentifier("kown.glance.turnToSocial")
            }

            Button {
                onSharePoster()
            } label: {
                Image(systemName: "square.and.arrow.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(Color.white.opacity(0.92))
                    .frame(width: isCompact ? 36 : 36, height: isCompact ? 36 : 36)
                    .background(Color.white.opacity(0.14), in: Circle())
                    .overlay {
                        Circle().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75)
                    }
                    .frame(minWidth: hit, minHeight: hit)
                    .contentShape(Rectangle())
            }
            .buttonStyle(FooterChipButtonStyle())
            .help("生成 1:1 分享海报预览")
            .accessibilityLabel("生成 1:1 分享海报")
            .accessibilityIdentifier("kown.glance.sharePoster")

            Button {
                onAskAgain()
            } label: {
                Text("再问一次")
                    .font(.system(size: isCompact ? 13 : 14, weight: .bold, design: .rounded))
                    .foregroundStyle(InlineGlancePalette.dockNavy)
                    .lineLimit(1)
                    .padding(.horizontal, isCompact ? 13 : 16)
                    .padding(.vertical, isCompact ? 8 : 9)
                    .frame(minHeight: hit)
                    .background(Color.white, in: Capsule(style: .continuous))
                    .shadow(color: Color.black.opacity(0.14), radius: 4, x: 0, y: 2)
                    .contentShape(Capsule())
            }
            .buttonStyle(FooterChipButtonStyle())
            .disabled(isAskAgainDisabled)
            .opacity(isAskAgainDisabled ? 0.55 : 1.0)
            .accessibilityLabel("再问一次")
            .accessibilityIdentifier("kown.glance.askAgain")
        }
    }
}

/// 2×2 速览宫格卡片的轻按压弹簧反馈。
private struct InlineGlanceCellButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1.0)
            .brightness(configuration.isPressed ? -0.02 : 0)
            .animation(.spring(response: 0.22, dampingFraction: 0.76), value: configuration.isPressed)
    }
}
