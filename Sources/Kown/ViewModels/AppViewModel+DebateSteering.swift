import Foundation
import Observation

// MARK: - 1) 辩论轮次立场收敛度计算器（纯逻辑，跨平台可单测）

/// 检测多模型辩论相邻轮次核心论点重合度与模型间共识收敛度：
/// - 当相邻轮次核心论点重合度达到 `defaultConvergenceThreshold` 时判定「观点已高度收敛」；
/// - 供 `DebateTurnsView` 展示收敛徽章及实时辩论「提前收敛并总结」早停建议。
enum DebateConvergenceAnalyzer {
    /// 触发「观点已高度收敛」徽章的默认综合重合度阈值（0...1）。
    /// 兼顾中文二元词法改写与英文术语重合：典型分歧轮 < 0.25，同构共识轮 >= 0.50。
    static let defaultConvergenceThreshold: Double = 0.50

    /// 相邻两轮的立场收敛评估报告。
    struct RoundConvergenceReport: Equatable, Sendable {
        let previousRoundIndex: Int
        let currentRoundIndex: Int
        /// 综合收敛分（0...1）：结合相邻轮次论点稳定度与本轮跨模型共识重合度。
        let overlapScore: Double
        /// 相邻轮次核心论点重合度（0...1）。
        let adjacentRoundOverlap: Double
        /// 本轮各辩手之间的跨模型观点重合度（0...1）。
        let interModelAgreement: Double
        /// 是否达到高收敛阈值。
        let isHighlyConverged: Bool
        /// 是否建议早停并进入主持终评。
        let shouldRecommendEarlyStop: Bool
        /// 高频共同核心词（最多 4 个，用于 UI 徽章副文案或摘要）。
        let sharedKeywords: [String]

        var overlapPercentage: Int {
            Int((min(max(overlapScore, 0), 1) * 100).rounded())
        }

        var badgeText: String {
            if isHighlyConverged {
                return "观点已高度收敛"
            }
            if overlapScore >= 0.34 {
                return "立场趋于一致"
            }
            return "观点仍在交锋"
        }
    }

    private static let englishStopWords: Set<String> = [
        "the", "and", "for", "that", "with", "this", "from", "are", "was", "were",
        "not", "but", "have", "has", "had", "will", "would", "can", "could", "should",
        "into", "about", "there", "their", "they", "them", "then", "than", "when",
        "what", "which", "while", "where", "your", "ours", "also", "more", "most",
        "some", "such", "only", "very", "just", "over", "each", "both", "been", "being"
    ]

    private static let chineseStopBigrams: Set<String> = [
        "我们", "可以", "这个", "但是", "如果", "认为", "因为", "所以", "应该", "需要",
        "其他", "模型", "观点", "结论", "立场", "同意", "不同", "方面", "问题", "主要",
        "以及", "还是", "进行", "通过", "对于", "可能", "虽然", "不过", "同时", "因此",
        "目前", "以下", "以上", "一个", "一些", "这种", "那样", "这里", "那里", "没有"
    ]

    /// 中文常见虚词/连接词单字：作为二元语法边界断开，避免改写虚词产生噪声跨词 bigram。
    private static let chineseConnectorScalars: Set<Unicode.Scalar> = Set(
        "的了与和及并在对将以是也都就把被而或等之其于给用".unicodeScalars
    )

    /// 将单条发言拆成去噪后的核心词/二元语法集合（同时兼容中文与英文/数字术语）。
    static func extractCoreTokens(from text: String) -> Set<String> {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }

        let lowered = trimmed.lowercased()
        var tokens = Set<String>()
        var latinBuffer = ""
        var cjkBuffer: [Character] = []

        func flushLatin() {
            if latinBuffer.count >= 2 && !englishStopWords.contains(latinBuffer) {
                tokens.insert(latinBuffer)
            }
            latinBuffer.removeAll(keepingCapacity: true)
        }

        func flushCJK() {
            guard !cjkBuffer.isEmpty else { return }
            if cjkBuffer.count == 1 {
                // 单字噪声大，仅在整段非常短时忽略，避免误抬重合度。
                cjkBuffer.removeAll(keepingCapacity: true)
                return
            }
            for i in 0..<(cjkBuffer.count - 1) {
                let bigram = String([cjkBuffer[i], cjkBuffer[i + 1]])
                if !chineseStopBigrams.contains(bigram) {
                    tokens.insert(bigram)
                }
            }
            cjkBuffer.removeAll(keepingCapacity: true)
        }

        for scalar in lowered.unicodeScalars {
            let v = scalar.value
            let isCJK = (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v)
            let isLatinNum = (0x30...0x39).contains(v) || (0x61...0x7A).contains(v)

            if isCJK {
                flushLatin()
                if chineseConnectorScalars.contains(scalar) {
                    flushCJK()
                } else {
                    cjkBuffer.append(Character(scalar))
                }
            } else if isLatinNum {
                flushCJK()
                latinBuffer.unicodeScalars.append(scalar)
            } else {
                flushLatin()
                flushCJK()
            }
        }
        flushLatin()
        flushCJK()
        return tokens
    }

    /// Sørensen–Dice 系数：`2 * |A ∩ B| / (|A| + |B|)`，空集返回 0。
    static func diceSimilarity(_ lhs: Set<String>, _ rhs: Set<String>) -> Double {
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        let intersectionCount = lhs.intersection(rhs).count
        return (2.0 * Double(intersectionCount)) / Double(lhs.count + rhs.count)
    }

    /// 分析相邻两轮辩论的立场收敛度。
    static func analyzeAdjacentRounds(
        previous: DebateRound,
        current: DebateRound,
        threshold: Double = defaultConvergenceThreshold
    ) -> RoundConvergenceReport {
        let prevTokensBySpeaker = speakerTokens(for: previous)
        let currTokensBySpeaker = speakerTokens(for: current)

        let prevUnion = prevTokensBySpeaker.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let currUnion = currTokensBySpeaker.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        let unionOverlap = diceSimilarity(prevUnion, currUnion)

        // 同一辩手在相邻两轮中的立场稳定度
        let commonSpeakers = Set(prevTokensBySpeaker.keys).intersection(currTokensBySpeaker.keys)
        var perSpeakerScores: [Double] = []
        for key in commonSpeakers {
            if let a = prevTokensBySpeaker[key], let b = currTokensBySpeaker[key] {
                perSpeakerScores.append(diceSimilarity(a, b))
            }
        }
        let adjacentOverlap: Double
        if !perSpeakerScores.isEmpty {
            let avgSelf = perSpeakerScores.reduce(0, +) / Double(perSpeakerScores.count)
            adjacentOverlap = 0.50 * avgSelf + 0.50 * unionOverlap
        } else {
            adjacentOverlap = unionOverlap
        }

        // 本轮内不同辩手之间的两两共识重合度
        let currSpeakerKeys = currTokensBySpeaker.keys.sorted()
        var pairwiseScores: [Double] = []
        if currSpeakerKeys.count >= 2 {
            for i in 0..<currSpeakerKeys.count {
                for j in (i + 1)..<currSpeakerKeys.count {
                    if let a = currTokensBySpeaker[currSpeakerKeys[i]],
                       let b = currTokensBySpeaker[currSpeakerKeys[j]] {
                        pairwiseScores.append(diceSimilarity(a, b))
                    }
                }
            }
        }

        let interModel: Double
        let combined: Double
        if !pairwiseScores.isEmpty {
            interModel = pairwiseScores.reduce(0, +) / Double(pairwiseScores.count)
            combined = 0.60 * adjacentOverlap + 0.40 * interModel
        } else {
            interModel = adjacentOverlap
            combined = adjacentOverlap
        }

        let clampedScore = min(max(combined, 0), 1)
        let isConverged = clampedScore >= threshold
        let recommendEarlyStop = isConverged && current.index >= 2

        // 提取跨轮/跨模型共同核心词，供 UI 徽章展示焦点关键词
        let sharedPool: Set<String>
        if currSpeakerKeys.count >= 2,
           let firstKey = currSpeakerKeys.first,
           let firstSet = currTokensBySpeaker[firstKey] {
            let crossModelCommon = currSpeakerKeys.dropFirst().reduce(firstSet) { acc, key in
                acc.intersection(currTokensBySpeaker[key] ?? [])
            }
            sharedPool = crossModelCommon.isEmpty ? prevUnion.intersection(currUnion) : crossModelCommon
        } else {
            sharedPool = prevUnion.intersection(currUnion)
        }

        let topKeywords = sharedPool
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs < rhs
            }
            .prefix(4)

        return RoundConvergenceReport(
            previousRoundIndex: previous.index,
            currentRoundIndex: current.index,
            overlapScore: clampedScore,
            adjacentRoundOverlap: min(max(adjacentOverlap, 0), 1),
            interModelAgreement: min(max(interModel, 0), 1),
            isHighlyConverged: isConverged,
            shouldRecommendEarlyStop: recommendEarlyStop,
            sharedKeywords: Array(topKeywords)
        )
    }

    /// 对整组辩论轮次逐对计算相邻收敛报告（按 `index` 升序）。
    static func analyze(
        rounds: [DebateRound],
        threshold: Double = defaultConvergenceThreshold
    ) -> [RoundConvergenceReport] {
        let sorted = rounds.sorted { $0.index < $1.index }
        guard sorted.count >= 2 else { return [] }
        var reports: [RoundConvergenceReport] = []
        for idx in 1..<sorted.count {
            reports.append(
                analyzeAdjacentRounds(
                    previous: sorted[idx - 1],
                    current: sorted[idx],
                    threshold: threshold
                )
            )
        }
        return reports
    }

    /// 返回最新一对相邻轮次的收敛报告（不足 2 轮返回 `nil`）。
    static func latestReport(
        for rounds: [DebateRound],
        threshold: Double = defaultConvergenceThreshold
    ) -> RoundConvergenceReport? {
        analyze(rounds: rounds, threshold: threshold).last
    }

    private static func speakerTokens(for round: DebateRound) -> [String: Set<String>] {
        var result: [String: Set<String>] = [:]
        for (key, rawText) in round.responses {
            let tokens = extractCoreTokens(from: rawText)
            if !tokens.isEmpty {
                result[key] = tokens
            }
        }
        return result
    }
}

// MARK: - 2) 辩论中途插话引导（Human Steering）提示词构造器

/// 负责构造「主持人追问 / 焦点引导」定向交锋轮与更新版主持总结提示词。
enum DebateSteeringPlanner {
    /// 快捷引导指令胶囊预设，方便用户一键切入常见辩论焦点。
    static let quickDirectives: [String] = [
        "请聚焦落地成本与工程风险",
        "请举出反例检验各自核心假设",
        "忽略枝节，直接给出可执行折中方案",
        "请从长期维护与扩展性重新评估"
    ]

    /// 生成追加引导轮的紧凑标题（展示在轮次头与连接条中）。
    static func steeredRoundTitle(for directive: String, roundIndex: Int) -> String {
        let cleaned = directive
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !cleaned.isEmpty else {
            return "焦点追问 #\(roundIndex)"
        }
        let preview = cleaned.count > 16 ? String(cleaned.prefix(16)) + "…" : cleaned
        return "焦点引导 · \(preview)"
    }

    /// 构造带「主持人追问 / 焦点引导指令」的辩手定向反驳轮提示词。
    static func buildSteeredRebuttalPrompt(
        originalPrompt: String,
        steeringDirective: String,
        panel: [ProviderConfig],
        completedRounds: [DebateRound],
        speaker: ProviderConfig
    ) -> String {
        let nextRound = (completedRounds.map(\.index).max() ?? completedRounds.count) + 1
        let cleanDirective = steeringDirective.trimmingCharacters(in: .whitespacesAndNewlines)
        let speakerKey = speaker.id.uuidString

        var lines: [String] = []
        lines.append("你正在参加一场多模型辩论（当前为第 \(nextRound) 轮 · 主持人中途焦点引导）。你的身份是：\(PromptBuilders.providerLabel(speaker))。")
        lines.append("")
        lines.append("【原辩题 / 用户问题】")
        lines.append(originalPrompt)
        lines.append("")
        lines.append("【主持人追问 / 本轮指定焦点（必须优先正面回应）】")
        lines.append(cleanDirective)
        lines.append("")

        if let mySummary = PromptBuilders.ownSummary(for: speakerKey, in: completedRounds) {
            lines.append("【你上一轮的核心立场（仅供参考，允许因新焦点调整）】")
            lines.append(mySummary)
            lines.append("")
        }

        if !completedRounds.isEmpty {
            lines.append("【其他模型此前各轮发言】")
            lines.append(PromptBuilders.renderDebateRounds(
                completedRounds,
                panel: panel,
                maxPerAnswer: 1000,
                excludeSpeakerKey: speakerKey
            ))
            lines.append("")
        }

        lines.append("【第 \(nextRound) 轮：定向焦点交锋要求】")
        lines.append("1) 第一段必须直接、具体地回应主持人的指定焦点，不要泛泛复述旧论点。")
        lines.append("2) 围绕该焦点指出你认同或反驳其他模型的具体论据（点名来源模型，格式：@模型名）。")
        lines.append("3) 明确说明在新焦点约束下，你的原结论是否修正及原因。")
        lines.append("4) 给出更新后的可执行结论与置信度（高/中/低）。")
        lines.append("中文输出，控制在 250-450 字。")
        return lines.joined(separator: "\n")
    }

    /// 构造包含「人类主持人引导记录」的更新版主持总结提示词。
    static func buildSteeredModeratorPrompt(
        originalPrompt: String,
        steeringDirectives: [String],
        panel: [ProviderConfig],
        rounds: [DebateRound],
        finalResponses: [String: String],
        finalErrors: [String: String]
    ) -> String {
        let base = PromptBuilders.buildDebateModeratorPrompt(
            originalPrompt: originalPrompt,
            panel: panel,
            rounds: rounds,
            finalResponses: finalResponses,
            finalErrors: finalErrors
        )
        let cleaned = steeringDirectives
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !cleaned.isEmpty else { return base }

        let directiveBlock = cleaned.enumerated()
            .map { idx, text in "\(idx + 1). \(text)" }
            .joined(separator: "\n")

        return """
        \(base)

        【用户主持人中途追问 / 焦点引导记录】
        \(directiveBlock)

        额外要求：请在上述总结中明确交代各模型对主持人指定焦点的回应差异，并在最终判断中优先满足该焦点约束。
        """
    }
}

// MARK: - 3) 擂台赛（Tournament）冠亚军提取、胜率榜映射与赛况摘要构造

/// 负责从 Tournament `Turn` / `[TournamentRound]` 提取冠亚军、映射为 `ModelLeaderboardStore` 胜负对局，
/// 以及生成可一键复制/分享的赛况摘要文案。
enum TournamentRecapMapper {

    struct BracketMatchRecord: Equatable, Sendable {
        let roundIndex: Int
        let roundTitle: String
        let winner: ProviderConfig
        let loser: ProviderConfig
        let rationale: String
    }

    struct PodiumSummary: Equatable, Sendable {
        let champion: ProviderConfig
        let runnerUp: ProviderConfig?
        let finalRationale: String
        let decisiveMatches: [BracketMatchRecord]
        let totalRounds: Int
        let totalContenders: Int
    }

    enum SyncOutcome: Equatable, Sendable {
        case synced(recordedMatches: Int, championName: String, runnerUpName: String?, category: TaskCategory)
        case skippedSameModel(modelLabel: String)
        case unavailable(String)

        var noticeText: String {
            switch self {
            case .synced(let count, let champion, let runnerUp, let category):
                if let runnerUp, count == 1 {
                    return "已同步至胜率榜（\(category.label)）：\(champion) 胜 \(runnerUp)"
                }
                return "已同步 \(count) 场战绩至胜率榜（\(category.label)）"
            case .skippedSameModel(let label):
                return "冠亚军均为同一模型（\(label)），无需重复计榜"
            case .unavailable(let reason):
                return reason
            }
        }
    }

    /// 从淘汰赛轮次中提取最终冠亚军及所有有效对决记录（自动过滤轮空 bye 与异常无胜负场次）。
    static func extractPodium(
        rounds: [TournamentRound],
        snapshot: [String: ProviderConfig],
        totalContenders: Int? = nil
    ) -> PodiumSummary? {
        let sorted = rounds.sorted { $0.index < $1.index }
        guard let finalRound = sorted.last,
              let finalMatch = finalRound.matches.last,
              let champID = finalMatch.winnerProviderID,
              let champion = snapshot[champID] else {
            return nil
        }

        let runnerUp: ProviderConfig? = {
            guard let bID = finalMatch.bProviderID else { return nil }
            let loserID = (champID == finalMatch.aProviderID) ? bID : finalMatch.aProviderID
            return snapshot[loserID]
        }()

        var decisive: [BracketMatchRecord] = []
        for round in sorted {
            for match in round.matches {
                guard let bID = match.bProviderID,
                      let winnerID = match.winnerProviderID,
                      (match.error ?? "").isEmpty else {
                    continue
                }
                let loserID = (winnerID == match.aProviderID) ? bID : match.aProviderID
                guard let winnerCfg = snapshot[winnerID],
                      let loserCfg = snapshot[loserID] else {
                    continue
                }
                decisive.append(BracketMatchRecord(
                    roundIndex: round.index,
                    roundTitle: round.title,
                    winner: winnerCfg,
                    loser: loserCfg,
                    rationale: match.rationale
                ))
            }
        }

        let inferredContenders: Int = {
            if let totalContenders, totalContenders > 0 { return totalContenders }
            let ids = Set(sorted.flatMap { r in
                r.matches.flatMap { m in [m.aProviderID] + (m.bProviderID.map { [$0] } ?? []) }
            })
            return max(ids.count, 1)
        }()

        return PodiumSummary(
            champion: champion,
            runnerUp: runnerUp,
            finalRationale: finalMatch.rationale,
            decisiveMatches: decisive,
            totalRounds: sorted.count,
            totalContenders: inferredContenders
        )
    }

    /// 生成与 `ModelLeaderboardStore.key(providerKind:model:)` 同构的模型键（非隔离纯函数，便于跨线程/单测复用）。
    static func modelKey(for config: ProviderConfig) -> String {
        "\(config.kind.rawValue)::\(config.model)"
    }

    /// 将擂台赛结果映射为 `ModelLeaderboardStore.recordTournamentMatches` 所需的 `(winnerKey, loserKey)` 列表。
    /// - `includeAllBracketMatches == false`（默认）：仅映射冠亚军决赛对局；
    /// - `includeAllBracketMatches == true`：映射全部有效淘汰赛对局。
    static func leaderboardMatchPairs(
        rounds: [TournamentRound],
        snapshot: [String: ProviderConfig],
        includeAllBracketMatches: Bool = false
    ) -> [(winnerKey: String, loserKey: String)] {
        guard let podium = extractPodium(rounds: rounds, snapshot: snapshot) else { return [] }

        if includeAllBracketMatches {
            return podium.decisiveMatches.compactMap { record in
                let wKey = modelKey(for: record.winner)
                let lKey = modelKey(for: record.loser)
                guard wKey != lKey else { return nil }
                return (winnerKey: wKey, loserKey: lKey)
            }
        }

        guard let runnerUp = podium.runnerUp else { return [] }
        let wKey = modelKey(for: podium.champion)
        let lKey = modelKey(for: runnerUp)
        guard wKey != lKey else { return [] }
        return [(winnerKey: wKey, loserKey: lKey)]
    }

    /// 一键将本场擂台赛冠亚军（或全部有效淘汰赛）战绩同步计入 `ModelLeaderboardStore`。
    @MainActor
    @discardableResult
    static func syncChampionRunnerUpToLeaderboard(
        turn: Turn,
        store: ModelLeaderboardStore = .shared,
        includeAllBracketMatches: Bool = false,
        at date: Date = Date()
    ) -> SyncOutcome {
        let rounds = turn.tournamentRounds ?? []
        guard let podium = extractPodium(
            rounds: rounds,
            snapshot: turn.providerSnapshot,
            totalContenders: turn.orderedPanelConfigs.count
        ) else {
            return .unavailable("本场尚未决出有效冠亚军，暂无法计入胜率榜")
        }

        guard let runnerUp = podium.runnerUp else {
            return .unavailable("本场仅单选手轮空夺冠，无对手记录可计榜")
        }

        let pairs = leaderboardMatchPairs(
            rounds: rounds,
            snapshot: turn.providerSnapshot,
            includeAllBracketMatches: includeAllBracketMatches
        )
        if pairs.isEmpty {
            return .skippedSameModel(modelLabel: PromptBuilders.providerLabel(podium.champion))
        }

        let category = TaskCategory.classify(turn.prompt)
        store.recordTournamentMatches(pairs, category: category, at: date)
        return .synced(
            recordedMatches: pairs.count,
            championName: PromptBuilders.providerLabel(podium.champion),
            runnerUpName: PromptBuilders.providerLabel(runnerUp),
            category: category
        )
    }

    /// 生成适合一键复制 / 系统分享的 Markdown 赛况摘要。
    static func buildMatchSummaryText(turn: Turn) -> String {
        buildMatchSummaryText(
            prompt: turn.prompt,
            rounds: turn.tournamentRounds ?? [],
            snapshot: turn.providerSnapshot,
            contenderCount: turn.orderedPanelConfigs.count
        )
    }

    static func buildMatchSummaryText(
        prompt: String,
        rounds: [TournamentRound],
        snapshot: [String: ProviderConfig],
        contenderCount: Int
    ) -> String {
        let sorted = rounds.sorted { $0.index < $1.index }
        let podium = extractPodium(rounds: sorted, snapshot: snapshot, totalContenders: contenderCount)
        let questionPreview = PromptBuilders.shorten(prompt, max: 100)

        var lines: [String] = []
        lines.append("🏆 Kown 模型擂台赛战报")
        lines.append("辩题：\(questionPreview)")
        lines.append("赛制：\(max(contenderCount, podium?.totalContenders ?? 0)) 位选手 · \(sorted.count) 轮单淘汰")

        if let podium {
            lines.append("🥇 冠军：\(PromptBuilders.providerLabel(podium.champion))")
            if let runnerUp = podium.runnerUp {
                lines.append("🥈 亚军：\(PromptBuilders.providerLabel(runnerUp))")
            }
            let rationale = podium.finalRationale.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rationale.isEmpty {
                lines.append("裁判终评：\(PromptBuilders.shorten(rationale, max: 140))")
            }
        }

        if !sorted.isEmpty {
            lines.append("")
            lines.append("赛程对阵：")
            for round in sorted {
                lines.append("• \(round.title)")
                for match in round.matches {
                    let aName = snapshot[match.aProviderID].map { PromptBuilders.providerLabel($0) } ?? "选手 A"
                    if let bID = match.bProviderID {
                        let bName = snapshot[bID].map { PromptBuilders.providerLabel($0) } ?? "选手 B"
                        let winnerName = match.winnerProviderID.flatMap { snapshot[$0] }.map { PromptBuilders.providerLabel($0) } ?? "未决"
                        let brief = PromptBuilders.shorten(match.rationale, max: 60)
                        let suffix = brief.isEmpty ? "" : "（\(brief)）"
                        lines.append("  - \(aName) vs \(bName) → 胜者：\(winnerName)\(suffix)")
                    } else {
                        lines.append("  - \(aName)（轮空晋级）")
                    }
                }
            }
        }

        return lines.joined(separator: "\n")
    }
}

// MARK: - 4) 独立可观测状态容器（零侵入 AppViewModel.swift）

/// 承载辩论中途插话引导、收敛早停排队与擂台胜率榜同步状态，不修改 `AppViewModel.swift` 存储属性。
@Observable
@MainActor
final class DebateSteeringStore {
    static let shared = DebateSteeringStore()

    /// 正在执行「主持人追问 / 焦点引导」追加轮次的 turnID 集合。
    var steeringTurns: Set<UUID> = []
    /// 每个 turn 当前引导阶段状态文案（供 UI 内联进度条展示）。
    var steeringStatusByTurn: [UUID: String] = [:]
    /// 每个 turn 引导失败时的错误提示。
    var steeringErrorsByTurn: [UUID: String] = [:]
    /// 每个 turn 已注入过的历史主持人引导指令（用于 UI 留痕与重算主持总结）。
    var steeringDirectivesByTurn: [UUID: [String]] = [:]

    /// 实时辩论进行中用户排队预约的引导指令（按会话 ID 索引）。
    var queuedLiveDirectiveByConversation: [UUID: String] = [:]
    /// 实时辩论中用户触发「观点已高度收敛 · 提前收敛并总结」的会话集合。
    var pendingEarlyStopConversations: Set<UUID> = []

    /// 活跃中的辩论引导/主持重算任务（按 turnID 追踪，便于取消或删会话时确定性清理）。
    @ObservationIgnored var activeTasksByTurn: [UUID: Task<Void, Never>] = [:]
    /// turnID → conversationID 索引，供删会话时精准取消该会话的引导任务。
    @ObservationIgnored var turnConversationMap: [UUID: UUID] = [:]

    /// 已通过一键按钮同步入 `ModelLeaderboardStore` 的擂台 turnID 集合（防误触重复计分）。
    var syncedTournamentTurnIDs: Set<UUID> = []
    /// 最近一次同步入榜的反馈文案（按 turnID 索引）。
    var tournamentSyncNoticeByTurn: [UUID: String] = [:]

    init() {}
}

// MARK: - 5) AppViewModel 扩展：辩论插话引导 + 早停总结 + 擂台战绩入榜

extension AppViewModel {

    typealias DebateSteeringExecutor = @Sendable (String, ProviderConfig, ChatOptions) async throws -> (text: String, reasoning: String, usage: TurnTokenUsage?)

    // MARK: 状态查询

    func isSteeringDebate(turnID: UUID, store: DebateSteeringStore = .shared) -> Bool {
        store.steeringTurns.contains(turnID)
    }

    func debateSteeringStatus(for turnID: UUID, store: DebateSteeringStore = .shared) -> String? {
        store.steeringStatusByTurn[turnID]
    }

    func debateSteeringError(for turnID: UUID, store: DebateSteeringStore = .shared) -> String? {
        store.steeringErrorsByTurn[turnID]
    }

    func debateSteeringDirectives(for turnID: UUID, store: DebateSteeringStore = .shared) -> [String] {
        store.steeringDirectivesByTurn[turnID] ?? []
    }

    func queuedLiveDebateDirective(for conversationID: UUID, store: DebateSteeringStore = .shared) -> String? {
        store.queuedLiveDirectiveByConversation[conversationID]
    }

    // MARK: 实时辩论中途插话排队与收敛早停

    /// 在实时辩论进行中排队一条「主持人焦点引导」指令：当前辩论落盘后自动触发定向追加交锋轮。
    func queueLiveDebateSteering(
        _ directive: String,
        for conversationID: UUID,
        store: DebateSteeringStore = .shared
    ) {
        let trimmed = directive.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.queuedLiveDirectiveByConversation[conversationID] = trimmed
    }

    /// 取消已排队的实时辩论引导指令。
    func clearQueuedLiveDebateSteering(for conversationID: UUID, store: DebateSteeringStore = .shared) {
        store.queuedLiveDirectiveByConversation.removeValue(forKey: conversationID)
    }

    /// 取消指定 turn 正在执行的辩论焦点引导 / 主持总结任务。
    func cancelDebateSteering(turnID: UUID, store: DebateSteeringStore = .shared) {
        store.activeTasksByTurn.removeValue(forKey: turnID)?.cancel()
        store.turnConversationMap.removeValue(forKey: turnID)
        store.steeringTurns.remove(turnID)
        store.steeringStatusByTurn.removeValue(forKey: turnID)
    }

    /// 取消指定会话下全部残余辩论引导任务与排队指令（删会话或主动重置时调用）。
    func cancelDebateSteering(forConversationID conversationID: UUID, store: DebateSteeringStore = .shared) {
        store.queuedLiveDirectiveByConversation.removeValue(forKey: conversationID)
        store.pendingEarlyStopConversations.remove(conversationID)
        let matchingTurnIDs = store.turnConversationMap.compactMap { pair in
            pair.value == conversationID ? pair.key : nil
        }
        for turnID in matchingTurnIDs {
            cancelDebateSteering(turnID: turnID, store: store)
        }
    }

    /// 当实时辩论检测到「观点已高度收敛」时，停止后续未跑完的多余轮次并保留已完成轮次，
    /// 待落盘后自动补全主持总结。
    func requestDebateEarlyStop(for conversationID: UUID, store: DebateSteeringStore = .shared) {
        guard isRunning, runningConvID == conversationID, !liveDebateRounds.isEmpty else { return }
        store.pendingEarlyStopConversations.insert(conversationID)
        // 仅取消 runningTask 而不清空 liveDebateRounds，让 Send 管线把已完成轮次安全落盘为 Turn。
        runningTask?.cancel()
    }

    /// 在实时辩论至少完成 1 轮后，立即切入用户指定焦点：结束剩余未定向轮次，待已完轮次落盘后自动展开定向引导轮。
    func interruptAndSteerLiveDebate(
        _ directive: String,
        for conversationID: UUID,
        store: DebateSteeringStore = .shared
    ) {
        let trimmed = directive.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        store.queuedLiveDirectiveByConversation[conversationID] = trimmed
        if isRunning, runningConvID == conversationID, !liveDebateRounds.isEmpty {
            runningTask?.cancel()
        }
    }

    /// 当实时辩论回合结束并落盘为最新 `Turn` 时消费排队中的插话引导或早停主持总结请求。
    func consumePendingLiveDebateActionIfNeeded(
        for conversationID: UUID,
        store: DebateSteeringStore = .shared
    ) {
        guard !isRunning || runningConvID != conversationID else { return }
        guard let conv = conversations.first(where: { $0.id == conversationID }),
              conv.mode == .debate,
              let latestTurn = conv.turns.last else {
            return
        }

        if let queued = store.queuedLiveDirectiveByConversation.removeValue(forKey: conversationID) {
            store.pendingEarlyStopConversations.remove(conversationID)
            steerDebateRound(turnID: latestTurn.id, directive: queued, store: store)
            return
        }

        if store.pendingEarlyStopConversations.remove(conversationID) != nil {
            let summaryEmpty = (latestTurn.chairSummary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            if summaryEmpty || latestTurn.chairError != nil {
                refreshDebateModeratorSummary(turnID: latestTurn.id, store: store)
            }
        }
    }

    // MARK: 对已完成辩论 Turn 注入「主持人追问 / 焦点引导」追加轮并更新主持总结

    /// 驱动参赛各方围绕用户指定的焦点追加一轮定向交锋，落盘后自动重新生成主持终评。
    @discardableResult
    func steerDebateRound(
        turnID: UUID,
        directive: String,
        store: DebateSteeringStore = .shared,
        persistChanges: Bool = true,
        customExecutor: DebateSteeringExecutor? = nil
    ) -> Task<Void, Never>? {
        let cleanedDirective = directive.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedDirective.isEmpty else {
            store.steeringErrorsByTurn[turnID] = "请输入主持人追问或焦点引导指令。"
            return nil
        }
        guard !store.steeringTurns.contains(turnID) else { return nil }

        guard let target = locateTurn(turnID: turnID) else {
            store.steeringErrorsByTurn[turnID] = "未找到对应的辩论轮次。"
            return nil
        }

        let convID = target.conversation.id
        let turn = target.turn
        let panel: [ProviderConfig] = {
            let ordered = turn.orderedPanelConfigs
            if !ordered.isEmpty { return ordered }
            return providers.filter(\.enabled)
        }()
        guard !panel.isEmpty else {
            store.steeringErrorsByTurn[turnID] = "没有可用的参赛模型，无法追加引导交锋。"
            return nil
        }

        let existingRounds: [DebateRound] = {
            if let existing = turn.debateRounds, !existing.isEmpty {
                return existing.sorted { $0.index < $1.index }
            }
            // 兼容极早期无 debateRounds 的单轮辩论数据，将其视为第 1 轮立论。
            return [DebateRound(
                index: 1,
                title: "立论",
                responses: turn.responses,
                errors: turn.errors,
                panelOrder: turn.panelOrder
            )]
        }()
        let nextIndex = (existingRounds.map(\.index).max() ?? existingRounds.count) + 1
        let nextTitle = DebateSteeringPlanner.steeredRoundTitle(for: cleanedDirective, roundIndex: nextIndex)
        let originalPrompt = turn.prompt
        let sysPrompt = turn.systemPrompt
        let panelOrder = turn.panelOrder.isEmpty ? panel.map { $0.id.uuidString } : turn.panelOrder
        let moderator = turn.chairConfig
            ?? chairProvider
            ?? providers.first(where: { $0.enabled && !$0.kind.isCLI })
            ?? panel.first

        store.steeringTurns.insert(turnID)
        store.steeringErrorsByTurn[turnID] = nil
        store.steeringStatusByTurn[turnID] = "正在围绕指定焦点展开第 \(nextIndex) 轮定向交锋…"

        var directivesHistory = store.steeringDirectivesByTurn[turnID] ?? []
        directivesHistory.append(cleanedDirective)
        store.steeringDirectivesByTurn[turnID] = directivesHistory

        let perSpeakerPrompts: [(ProviderConfig, String, ChatOptions, String)] = panel.map { cfg in
            let prompt = DebateSteeringPlanner.buildSteeredRebuttalPrompt(
                originalPrompt: originalPrompt,
                steeringDirective: cleanedDirective,
                panel: panel,
                completedRounds: existingRounds,
                speaker: cfg
            )
            let opts = optionsFor(config: cfg, systemPromptOverride: sysPrompt)
            let apiKey = (customExecutor != nil || !cfg.kind.needsAPIKey)
                ? ""
                : ((try? KeychainStore.load(id: cfg.id)) ?? "")
            return (cfg, prompt, opts, apiKey)
        }
        let moderatorOptions = moderator.map { optionsFor(config: $0, systemPromptOverride: sysPrompt) }
        let moderatorAPIKey: String = {
            guard let moderator, customExecutor == nil, moderator.kind.needsAPIKey else { return "" }
            return (try? KeychainStore.load(id: moderator.id)) ?? ""
        }()

        let steeringTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                store.activeTasksByTurn.removeValue(forKey: turnID)
                store.turnConversationMap.removeValue(forKey: turnID)
                store.steeringTurns.remove(turnID)
                store.steeringStatusByTurn.removeValue(forKey: turnID)
            }

            // 1) 并发驱动全部参赛模型围绕用户焦点完成新一轮交锋（单模型失败/取消与其余成功模型隔离）
            var newResponses: [String: String] = [:]
            var newErrors: [String: String] = [:]
            var newReasoning: [String: String] = [:]
            var newUsage: [String: TurnTokenUsage] = [:]

            await withTaskGroup(of: (UUID, ProviderConfig, String, String, TurnTokenUsage?, String?).self) { group in
                for (cfg, speakerPrompt, opts, apiKey) in perSpeakerPrompts {
                    group.addTask {
                        do {
                            let res = try await Self.executeSteeringStream(
                                prompt: speakerPrompt,
                                config: cfg,
                                apiKey: apiKey,
                                options: opts,
                                customExecutor: customExecutor
                            )
                            return (cfg.id, cfg, res.text, res.reasoning, res.usage, nil)
                        } catch is CancellationError {
                            return (cfg.id, cfg, "", "", nil, "已取消")
                        } catch {
                            return (cfg.id, cfg, "", "", nil, error.localizedDescription)
                        }
                    }
                }
                for await (id, cfg, text, reasoning, usage, err) in group {
                    let key = id.uuidString
                    let cleanText = text.trimmingCharacters(in: .whitespacesAndNewlines)
                    if let err, !err.isEmpty {
                        newErrors[key] = err
                        if !cleanText.isEmpty { newResponses[key] = text }
                    } else if cleanText.isEmpty {
                        newErrors[key] = "(空响应)"
                    } else {
                        newResponses[key] = text
                    }
                    if !reasoning.isEmpty {
                        newReasoning[key] = reasoning
                    }
                    if let usage {
                        newUsage[key] = usage
                        if persistChanges && !isRunningUnderXCTest {
                            UsageStore.shared.record(
                                providerKind: cfg.kind,
                                model: cfg.model,
                                inputTokens: usage.input,
                                outputTokens: usage.output,
                                cachedTokens: usage.cachedInput
                            )
                        }
                    }
                }
            }

            if Task.isCancelled {
                let hasPartial = newResponses.values.contains {
                    !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                }
                if !hasPartial {
                    return
                }
            }

            let steeredRound = DebateRound(
                index: nextIndex,
                title: nextTitle,
                responses: newResponses,
                errors: newErrors,
                panelOrder: panelOrder
            )
            let updatedRounds = existingRounds + [steeredRound]

            // 先落盘新交锋轮，用户立即看到各模型回应（即使部分模型失败，其余成功模型完整落盘）
            self.mutateTurn(conversationID: convID, turnID: turnID, persist: persistChanges) { liveTurn in
                liveTurn.debateRounds = updatedRounds
                liveTurn.responses = newResponses
                liveTurn.errors = newErrors
                for cfg in panel {
                    liveTurn.providerSnapshot[cfg.id.uuidString] = cfg
                }
                if !newReasoning.isEmpty {
                    var merged = liveTurn.reasoningByProvider ?? [:]
                    for (k, v) in newReasoning { merged[k] = v }
                    liveTurn.reasoningByProvider = merged
                }
                if !newUsage.isEmpty {
                    var merged = liveTurn.tokenUsage ?? [:]
                    for (k, v) in newUsage { merged[k] = v }
                    liveTurn.tokenUsage = merged
                }
            }

            guard !Task.isCancelled else { return }

            let hasAnyAnswer = newResponses.values.contains {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }
            guard hasAnyAnswer else {
                store.steeringErrorsByTurn[turnID] = "引导轮所有参赛模型均未返回有效回答，请检查模型配置后重试。"
                return
            }

            // 2) 自动重新生成主持总结，覆盖新引导焦点下的共识与分歧
            if let moderator, let modOpts = moderatorOptions {
                store.steeringStatusByTurn[turnID] = "正在基于第 \(nextIndex) 轮新焦点更新主持终评…"
                let modPrompt = DebateSteeringPlanner.buildSteeredModeratorPrompt(
                    originalPrompt: originalPrompt,
                    steeringDirectives: directivesHistory,
                    panel: panel,
                    rounds: updatedRounds,
                    finalResponses: newResponses,
                    finalErrors: newErrors
                )
                do {
                    let modResult = try await Self.executeSteeringStream(
                        prompt: modPrompt,
                        config: moderator,
                        apiKey: moderatorAPIKey,
                        options: modOpts,
                        customExecutor: customExecutor
                    )
                    guard !Task.isCancelled else { return }
                    let modText = modResult.text.trimmingCharacters(in: .whitespacesAndNewlines)
                    let modKey = moderator.id.uuidString
                    self.mutateTurn(conversationID: convID, turnID: turnID, persist: persistChanges) { liveTurn in
                        liveTurn.chairProviderID = modKey
                        liveTurn.providerSnapshot[modKey] = moderator
                        if modText.isEmpty {
                            liveTurn.chairError = "主持总结返回了空响应"
                        } else {
                            liveTurn.chairSummary = modResult.text
                            liveTurn.chairError = nil
                        }
                        if !modResult.reasoning.isEmpty {
                            var merged = liveTurn.reasoningByProvider ?? [:]
                            merged[modKey] = modResult.reasoning
                            liveTurn.reasoningByProvider = merged
                        }
                        if let usage = modResult.usage {
                            var merged = liveTurn.tokenUsage ?? [:]
                            merged[modKey] = usage
                            liveTurn.tokenUsage = merged
                        }
                    }
                    if let usage = modResult.usage, persistChanges && !isRunningUnderXCTest {
                        UsageStore.shared.record(
                            providerKind: moderator.kind,
                            model: moderator.model,
                            inputTokens: usage.input,
                            outputTokens: usage.output,
                            cachedTokens: usage.cachedInput
                        )
                    }
                } catch is CancellationError {
                    return
                } catch {
                    self.mutateTurn(conversationID: convID, turnID: turnID, persist: persistChanges) { liveTurn in
                        liveTurn.chairError = error.localizedDescription
                    }
                    store.steeringErrorsByTurn[turnID] = "第 \(nextIndex) 轮交锋已追加，但更新主持总结失败：\(error.localizedDescription)"
                }
            }
        }
        store.turnConversationMap[turnID] = convID
        store.activeTasksByTurn[turnID] = steeringTask
        return steeringTask
    }

    /// 仅重新生成辩论主持总结（用于收敛早停后快速补全终评）。
    @discardableResult
    func refreshDebateModeratorSummary(
        turnID: UUID,
        store: DebateSteeringStore = .shared,
        persistChanges: Bool = true,
        customExecutor: DebateSteeringExecutor? = nil
    ) -> Task<Void, Never>? {
        guard !store.steeringTurns.contains(turnID) else { return nil }
        guard let target = locateTurn(turnID: turnID) else { return nil }
        let convID = target.conversation.id
        let turn = target.turn
        let panel = turn.orderedPanelConfigs
        let rounds = (turn.debateRounds ?? []).sorted { $0.index < $1.index }
        guard let moderator = turn.chairConfig
            ?? chairProvider
            ?? providers.first(where: { $0.enabled && !$0.kind.isCLI })
            ?? panel.first else {
            return nil
        }

        let modPrompt = DebateSteeringPlanner.buildSteeredModeratorPrompt(
            originalPrompt: turn.prompt,
            steeringDirectives: store.steeringDirectivesByTurn[turnID] ?? [],
            panel: panel,
            rounds: rounds,
            finalResponses: turn.responses,
            finalErrors: turn.errors
        )
        let modOpts = optionsFor(config: moderator, systemPromptOverride: turn.systemPrompt)
        let modAPIKey = (customExecutor != nil || !moderator.kind.needsAPIKey)
            ? ""
            : ((try? KeychainStore.load(id: moderator.id)) ?? "")

        store.steeringTurns.insert(turnID)
        store.steeringErrorsByTurn[turnID] = nil
        store.steeringStatusByTurn[turnID] = "观点已高度收敛，正在生成主持终评…"

        let refreshTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                store.activeTasksByTurn.removeValue(forKey: turnID)
                store.turnConversationMap.removeValue(forKey: turnID)
                store.steeringTurns.remove(turnID)
                store.steeringStatusByTurn.removeValue(forKey: turnID)
            }
            do {
                let res = try await Self.executeSteeringStream(
                    prompt: modPrompt,
                    config: moderator,
                    apiKey: modAPIKey,
                    options: modOpts,
                    customExecutor: customExecutor
                )
                guard !Task.isCancelled else { return }
                let modKey = moderator.id.uuidString
                let clean = res.text.trimmingCharacters(in: .whitespacesAndNewlines)
                self.mutateTurn(conversationID: convID, turnID: turnID, persist: persistChanges) { liveTurn in
                    liveTurn.chairProviderID = modKey
                    liveTurn.providerSnapshot[modKey] = moderator
                    if clean.isEmpty {
                        liveTurn.chairError = "主持总结返回了空响应"
                    } else {
                        liveTurn.chairSummary = res.text
                        liveTurn.chairError = nil
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                store.steeringErrorsByTurn[turnID] = "生成主持终评失败：\(error.localizedDescription)"
            }
        }
        store.turnConversationMap[turnID] = convID
        store.activeTasksByTurn[turnID] = refreshTask
        return refreshTask
    }

    // MARK: 擂台赛一键同步冠亚军战绩至胜率榜

    func isTournamentSyncedToLeaderboard(
        turnID: UUID,
        store: DebateSteeringStore = .shared
    ) -> Bool {
        store.syncedTournamentTurnIDs.contains(turnID)
    }

    func tournamentSyncNotice(
        for turnID: UUID,
        store: DebateSteeringStore = .shared
    ) -> String? {
        store.tournamentSyncNoticeByTurn[turnID]
    }

    @discardableResult
    func syncTournamentPodiumToLeaderboard(
        turn: Turn,
        includeAllBracketMatches: Bool = false,
        leaderboard: ModelLeaderboardStore = .shared,
        store: DebateSteeringStore = .shared
    ) -> TournamentRecapMapper.SyncOutcome {
        if store.syncedTournamentTurnIDs.contains(turn.id),
           let existing = store.tournamentSyncNoticeByTurn[turn.id] {
            return .unavailable(existing)
        }
        let outcome = TournamentRecapMapper.syncChampionRunnerUpToLeaderboard(
            turn: turn,
            store: leaderboard,
            includeAllBracketMatches: includeAllBracketMatches
        )
        store.tournamentSyncNoticeByTurn[turn.id] = outcome.noticeText
        if case .synced = outcome {
            store.syncedTournamentTurnIDs.insert(turn.id)
        }
        return outcome
    }

    // MARK: 内部辅助

    private func locateTurn(turnID: UUID) -> (conversation: Conversation, turn: Turn)? {
        if let selected = selectedConversation,
           let turn = selected.turns.first(where: { $0.id == turnID }) {
            return (selected, turn)
        }
        for conv in conversations {
            if let turn = conv.turns.first(where: { $0.id == turnID }) {
                return (conv, turn)
            }
        }
        return nil
    }

    private func mutateTurn(
        conversationID: UUID,
        turnID: UUID,
        persist: Bool,
        _ body: (inout Turn) -> Void
    ) {
        guard let cIdx = conversations.firstIndex(where: { $0.id == conversationID }),
              let tIdx = conversations[cIdx].turns.firstIndex(where: { $0.id == turnID }) else {
            return
        }
        body(&conversations[cIdx].turns[tIdx])
        conversations[cIdx].updatedAt = Date()
        if persist {
            ConversationStore.save(conversations[cIdx])
        }
    }

    private nonisolated static func executeSteeringStream(
        prompt: String,
        config: ProviderConfig,
        apiKey: String,
        options: ChatOptions,
        customExecutor: DebateSteeringExecutor?
    ) async throws -> (text: String, reasoning: String, usage: TurnTokenUsage?) {
        if let customExecutor {
            return try await customExecutor(prompt, config, options)
        }
        let client = ProviderRegistry.client(for: config.kind)
        var text = ""
        var reasoning = ""
        var usage: TurnTokenUsage? = nil
        for try await chunk in client.stream(prompt: prompt, options: options, config: config, apiKey: apiKey) {
            try Task.checkCancellation()
            switch chunk {
            case .text(let t):
                if text.count < 200_000 { text += t }
            case .reasoning(let r):
                if reasoning.count < 60_000 { reasoning += r }
            case .usage(let inp, let out, let cached):
                usage = TurnTokenUsage(input: inp, output: out, cachedInput: cached)
            case .toolEvent, .toolStep, .sources:
                break
            }
        }
        return (text, reasoning, usage)
    }
}
