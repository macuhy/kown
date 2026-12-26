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
        if !hasDisagreement {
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
        let shortNames = buildShortNames(for: validPairs.map(\.config))

        var rawCells: [RawCell] = []
        rawCells.reserveCapacity(validPairs.count)

        for (idx, pair) in validPairs.enumerated() {
            let cleaned = stripMarkdown(pair.response)
            let pureCode = detectPureCodeResponse(raw: pair.response, cleaned: cleaned)
            let polarity: InlineGlancePolarity
            let verdictWord: String
            let rationale: String
            if pureCode.isPureCode {
                polarity = .neutral
                verdictWord = "代码方案"
                if let lang = pureCode.language {
                    rationale = "已提供 \(lang) 代码实现，点击查看完整源码。"
                } else {
                    rationale = "已提供代码实现，点击查看完整源码。"
                }
            } else {
                polarity = detectPolarity(in: cleaned)
                verdictWord = resolveVerdictWord(
                    polarity: polarity,
                    cleanedText: cleaned,
                    promptFrame: promptFrame
                )
                rationale = extractRationale(from: cleaned, verdictWord: verdictWord)
            }
            let stanceKey: String
            switch polarity {
            case .affirmative, .negative, .cautious:
                stanceKey = polarity.rawValue
            case .neutral:
                stanceKey = "neutral:\(verdictWord.lowercased())"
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

        // 按 stanceKey 分组计算多数派与少数异议派。
        var groupIndices: [String: [Int]] = [:]
        var stanceOrder: [String] = []
        for (idx, cell) in rawCells.enumerated() {
            if groupIndices[cell.stanceKey] == nil {
                stanceOrder.append(cell.stanceKey)
            }
            groupIndices[cell.stanceKey, default: []].append(idx)
        }

        let hasDisagreement = groupIndices.count >= 2
        let sortedStances = stanceOrder.sorted { lhs, rhs in
            let lc = groupIndices[lhs]?.count ?? 0
            let rc = groupIndices[rhs]?.count ?? 0
            if lc != rc { return lc > rc }
            let li = groupIndices[lhs]?.first ?? Int.max
            let ri = groupIndices[rhs]?.first ?? Int.max
            return li < ri
        }

        let majorityStance = sortedStances.first ?? rawCells[0].stanceKey
        let majorityIndices = Set(groupIndices[majorityStance] ?? [])

        // 统一同一极性分组内的巨字结论词，避免 3 个否定分别显示「不能」「不行」「不建议」削弱一眼扫读感。
        let majorityVerdictWord = dominantVerdictWord(
            in: rawCells.enumerated().filter { majorityIndices.contains($0.offset) }.map(\.element),
            promptFrame: promptFrame
        )

        var cells: [InlineGlanceVerdictCell] = []
        cells.reserveCapacity(rawCells.count)

        for (idx, raw) in rawCells.enumerated() {
            let isMinority = hasDisagreement && !majorityIndices.contains(idx)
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
        let divergenceTopic = resolveDivergenceTopic(
            turn: turn,
            cells: cells,
            rawCells: rawCells,
            hasDisagreement: hasDisagreement
        )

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
            synthesisBadgeLabel: synthesisBadgeLabel
        )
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
        promptFrame: PolarityPair?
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
            return extractNeutralHeadline(from: cleanedText)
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

    /// 非是非题（开放选型/对比）提取 2–4 字短结论词。
    private nonisolated static func extractNeutralHeadline(from cleanedText: String) -> String {
        let clause = firstClause(of: leadingAnalysisWindow(from: cleanedText))
        let prefixes = [
            "首选", "推荐选择", "建议选择", "推荐使用", "建议使用", "建议用", "推荐用",
            "推荐", "建议", "选择", "倾向", "更推荐", "优先选", "优先", "结论是", "答案是"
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
        guard !body.isEmpty else { return "见详情" }

        // 英文短词跳过虚词并保留首个完整核心词（最多 12 字符），避免 4 字符腰斩成乱码。
        if isMostlyASCII(body) {
            let fillerWords: Set<String> = [
                "the", "a", "an", "this", "that", "it", "we", "i",
                "use", "choose", "pick", "prefer", "try", "consider",
                "recommend", "recommendation", "verdict", "answer", "conclusion"
            ]
            let words = body
                .split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ":" || $0 == ";" })
                .map { String($0).trimmingCharacters(in: .punctuationCharacters) }
                .filter { !$0.isEmpty }
            if let chosen = words.first(where: { !fillerWords.contains($0.lowercased()) }) ?? words.first {
                if chosen.count <= 12 { return chosen }
                return String(chosen.prefix(11)) + "…"
            }
        }
        // 中文控制在 2–4 字内，保证巨字宫格视觉冲击力。
        if body.count <= 4 { return body }
        return String(body.prefix(4))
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
            (["维护", "复杂度", "学习成本", "上手", "复杂度", "maintain", "complex"], "复杂度与维护成本"),
            (["稳定", "兼容", "生态", "成熟度", "stability", "ecosystem"], "稳定性与生态考量")
        ]

        // 优先命中「多数派与少数派都提及」的焦点维度（最精准的核心分歧！）
        for dim in contrastDimensions {
            let inMinority = dim.keywords.contains(where: { minorityText.localizedCaseInsensitiveContains($0) })
            let inMajority = dim.keywords.contains(where: { majorityText.localizedCaseInsensitiveContains($0) })
            if inMinority && inMajority {
                return "分歧：\(dim.topic)"
            }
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

    private nonisolated static func stripMarkdown(_ text: String) -> String {
        var s = text.replacingOccurrences(of: "\r\n", with: "\n")
        // 移除思考标签 <think>...</think> / <thinking>...</thinking>
        s = s.replacingOccurrences(of: #"(?s)<think(?:ing)?>.*?</think(?:ing)?>"#, with: " ", options: .regularExpression)
        // 完整移除围栏代码块 ```...```（含未闭合尾部围栏），避免源码关键字误判为结论极性
        s = s.replacingOccurrences(of: #"(?s)```[^\n]*\n?[\s\S]*?```"#, with: " ", options: .regularExpression)
        s = s.replacingOccurrences(of: #"(?s)```[\s\S]*$"#, with: " ", options: .regularExpression)
        // 去掉 Markdown 链接，仅保留文本：[label](url) -> label
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\([^\)]+\)"#, with: "$1", options: .regularExpression)
        // 去掉句级引用角标 [1] [2]
        s = s.replacingOccurrences(of: #"\[\d+\]"#, with: "", options: .regularExpression)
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
    var onEditTurn: (() -> Void)? = nil
    var onFoldTurn: (() -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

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
        return Array(
            repeating: GridItem(.flexible(), spacing: colSpacing, alignment: .top),
            count: gridColumnCount
        )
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
                .fill(InlineGlancePalette.bannerAmber)
        )
    }

    private var bannerHeadlineBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(data.headline(anonymous: useAnonymousNames))
                .font(.system(size: isCompact ? 15.5 : 17.5, weight: .heavy, design: .rounded))
                .foregroundStyle(InlineGlancePalette.inkPrimary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("kown.glance.headline")

            Text(data.divergenceTopic)
                .font(.system(size: isCompact ? 13 : 14.5, weight: .bold, design: .rounded))
                .foregroundStyle(InlineGlancePalette.inkPrimary.opacity(0.86))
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
                        .foregroundStyle(InlineGlancePalette.inkPrimary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(InlineGlancePalette.inkPrimary.opacity(0.11), in: Capsule())
                        .accessibilityIdentifier("kown.glance.synthesisBadge")
                    }
                    if let failedNotice = data.failedPanelNotice {
                        Label(failedNotice, systemImage: "exclamationmark.triangle.fill")
                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                            .foregroundStyle(InlineGlancePalette.inkPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(InlineGlancePalette.inkPrimary.opacity(0.14), in: Capsule())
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
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                    useAnonymousNames.toggle()
                }
            } label: {
                Text(useAnonymousNames ? "A/B" : "模型")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(InlineGlancePalette.inkPrimary.opacity(0.88))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(InlineGlancePalette.inkPrimary.opacity(0.12), in: Capsule())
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
                    .underline(true, color: InlineGlancePalette.inkPrimary)
                    .foregroundStyle(InlineGlancePalette.inkPrimary)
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
