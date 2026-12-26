import Foundation

// MARK: - 社交高光金句与播客 Show Notes 数据模型

/// 金句素材来源类型。
enum SocialQuoteSourceKind: String, Codable, CaseIterable, Hashable, Sendable {
    case singleAnswer
    case multiModelCouncil
    case debate
    case podcastScript
    case podcastEpisode

    var displayName: String {
        switch self {
        case .singleAnswer:      return "深度回答"
        case .multiModelCouncil: return "多模型议会"
        case .debate:            return "多模型辩论"
        case .podcastScript:     return "播客剧本"
        case .podcastEpisode:    return "播客音频"
        }
    }
}

/// 金句传播特质标签（用于卡片角标与筛选）。
enum SocialQuoteTag: String, Codable, CaseIterable, Hashable, Sendable {
    case insight
    case contrarian
    case dataPoint
    case metaphor
    case debateClash
    case actionable

    var displayName: String {
        switch self {
        case .insight:     return "深度洞见"
        case .contrarian:  return "反直觉"
        case .dataPoint:   return "硬核数据"
        case .metaphor:    return "高光比喻"
        case .debateClash: return "观点交锋"
        case .actionable:  return "行动指南"
        }
    }

    var symbol: String {
        switch self {
        case .insight:     return "sparkles"
        case .contrarian:  return "arrow.triangle.swap"
        case .dataPoint:   return "chart.bar.fill"
        case .metaphor:    return "quote.opening"
        case .debateClash: return "bolt.horizontal.fill"
        case .actionable:  return "checkmark.seal.fill"
        }
    }
}

/// 单条可转发的高光金句。
struct SocialQuoteHighlight: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var text: String
    var speaker: String
    var speakerRole: String?
    var contextTitle: String
    /// 转发传播力综合评分（0...100）。
    var score: Double
    var tags: [SocialQuoteTag]
    /// 播客/音频场景下的起始与结束时间戳（秒）。
    var timestampStart: TimeInterval?
    var timestampEnd: TimeInterval?
    /// 所属章节标题（播客或长对话分段）。
    var chapterTitle: String?
    var sourceKind: SocialQuoteSourceKind

    init(
        id: UUID = UUID(),
        text: String,
        speaker: String,
        speakerRole: String? = nil,
        contextTitle: String = "",
        score: Double = 75,
        tags: [SocialQuoteTag] = [.insight],
        timestampStart: TimeInterval? = nil,
        timestampEnd: TimeInterval? = nil,
        chapterTitle: String? = nil,
        sourceKind: SocialQuoteSourceKind = .singleAnswer
    ) {
        self.id = id
        self.text = text
        self.speaker = speaker
        self.speakerRole = speakerRole
        self.contextTitle = contextTitle
        self.score = max(0, min(100, score))
        self.tags = tags.isEmpty ? [.insight] : tags
        self.timestampStart = timestampStart
        self.timestampEnd = timestampEnd
        self.chapterTitle = chapterTitle
        self.sourceKind = sourceKind
    }

    /// 格式化时间戳标签（如 `01:24`），无时间戳时返回 nil。
    var formattedTimestamp: String? {
        guard let start = timestampStart, start >= 0 else { return nil }
        return SocialShowNotesGenerator.formatTimestamp(start)
    }
}

/// 一组具有观点张力的对立金句对（适合「双 AI 对话」画报与辩论短视频）。
struct SocialContrastingQuotePair: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var topic: String
    var leftQuote: SocialQuoteHighlight
    var rightQuote: SocialQuoteHighlight
    /// 张力与话题度评分（0...100）。
    var tensionScore: Double
    var summaryHook: String

    init(
        id: UUID = UUID(),
        topic: String,
        leftQuote: SocialQuoteHighlight,
        rightQuote: SocialQuoteHighlight,
        tensionScore: Double = 82,
        summaryHook: String = "两种截然不同的判断，你更认同哪一边？"
    ) {
        self.id = id
        self.topic = topic
        self.leftQuote = leftQuote
        self.rightQuote = rightQuote
        self.tensionScore = max(0, min(100, tensionScore))
        self.summaryHook = summaryHook
    }
}

/// Show Notes 目标平台。
enum SocialShowNotesPlatform: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case xiaoyuzhou
    case applePodcasts
    case universalMarkdown

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .xiaoyuzhou:        return "小宇宙"
        case .applePodcasts:     return "Apple Podcasts"
        case .universalMarkdown: return "通用 Markdown"
        }
    }

    var shortSubtitle: String {
        switch self {
        case .xiaoyuzhou:        return "时间轴 + 金句 + 话题标签"
        case .applePodcasts:     return "标准 Chapters 章节格式"
        case .universalMarkdown: return "公众号 / 博客 / 飞书通用"
        }
    }

    var symbol: String {
        switch self {
        case .xiaoyuzhou:        return "waveform.circle.fill"
        case .applePodcasts:     return "antenna.radiowaves.left.and.right"
        case .universalMarkdown: return "doc.richtext"
        }
    }
}

/// 播客 Show Notes 章节条目。
struct SocialShowNotesChapter: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var startTime: TimeInterval
    var endTime: TimeInterval?
    var bulletSummary: String

    init(
        id: UUID = UUID(),
        title: String,
        startTime: TimeInterval,
        endTime: TimeInterval? = nil,
        bulletSummary: String = ""
    ) {
        self.id = id
        self.title = title
        self.startTime = max(0, startTime)
        self.endTime = endTime
        self.bulletSummary = bulletSummary
    }

    var formattedStartTime: String {
        SocialShowNotesGenerator.formatTimestamp(startTime)
    }
}

/// 生成好的平台 Show Notes 文档。
struct SocialShowNotesDocument: Codable, Hashable, Sendable {
    var platform: SocialShowNotesPlatform
    var episodeTitle: String
    var summary: String
    var chapters: [SocialShowNotesChapter]
    var highlights: [SocialQuoteHighlight]
    var formattedText: String
}

/// 一次智能提取的完整产出：3～6 条高光金句 + 对立金句对 + 推荐章节。
struct SocialQuoteExtractionResult: Codable, Hashable, Sendable {
    var contextTitle: String
    var summary: String
    var sourceKind: SocialQuoteSourceKind
    var highlights: [SocialQuoteHighlight]
    var contrastingPairs: [SocialContrastingQuotePair]
    var suggestedChapters: [SocialShowNotesChapter]

    init(
        contextTitle: String,
        summary: String = "",
        sourceKind: SocialQuoteSourceKind,
        highlights: [SocialQuoteHighlight],
        contrastingPairs: [SocialContrastingQuotePair] = [],
        suggestedChapters: [SocialShowNotesChapter] = []
    ) {
        self.contextTitle = contextTitle
        self.summary = summary
        self.sourceKind = sourceKind
        self.highlights = highlights
        self.contrastingPairs = contrastingPairs
        self.suggestedChapters = suggestedChapters
    }
}

// MARK: - 高光金句智能提取与传播力评分引擎（纯本地确定性算法，零网络延迟）

enum SocialQuoteExtractor {

    /// 默认提取上限（任务规格：3～6 条高光金句）。
    static let defaultMinHighlights = 3
    static let defaultMaxHighlights = 6

    /// 单条候选发言块（统一抽象单模型回答、多模型辩论/议会与播客台本）。
    struct Utterance: Sendable {
        var text: String
        var speaker: String
        var speakerRole: String?
        var timestampStart: TimeInterval?
        var timestampEnd: TimeInterval?
        var chapterTitle: String?
        var weightBoost: Double

        init(
            text: String,
            speaker: String,
            speakerRole: String? = nil,
            timestampStart: TimeInterval? = nil,
            timestampEnd: TimeInterval? = nil,
            chapterTitle: String? = nil,
            weightBoost: Double = 0
        ) {
            self.text = text
            self.speaker = speaker
            self.speakerRole = speakerRole
            self.timestampStart = timestampStart
            self.timestampEnd = timestampEnd
            self.chapterTitle = chapterTitle
            self.weightBoost = weightBoost
        }
    }

    // MARK: - 公开提取入口

    /// 1. 从单模型深度回答提取 3～6 条高光金句。
    static func extract(
        from text: String,
        speaker: String = "Kown AI",
        contextTitle: String = "深度洞见",
        maxCount: Int = defaultMaxHighlights
    ) -> SocialQuoteExtractionResult {
        let utterance = Utterance(text: text, speaker: speaker, speakerRole: "深度回答")
        return extract(
            from: [utterance],
            contextTitle: contextTitle,
            summary: synthesizeSummary(from: [utterance], fallbackTitle: contextTitle),
            sourceKind: .singleAnswer,
            maxCount: maxCount
        )
    }

    /// 2. 从单轮多模型问答（Direct / Council / Compare / Debate / Tournament）提取高光金句与对立金句对。
    static func extract(
        from turn: Turn,
        mode: ConversationMode,
        conversationTitle: String = "",
        maxCount: Int = defaultMaxHighlights
    ) -> SocialQuoteExtractionResult {
        let resolvedTitle = conversationTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? trimmedTitle(from: turn.prompt, fallback: "\(mode.localizedDisplayName)高光")
            : conversationTitle.trimmingCharacters(in: .whitespacesAndNewlines)

        var utterances: [Utterance] = []
        var chapters: [SocialShowNotesChapter] = []
        var cursorSeconds: TimeInterval = 0

        if let debateRounds = turn.debateRounds, !debateRounds.isEmpty {
            for round in debateRounds {
                let chapterTitle = round.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    ? "第 \(round.index) 轮交锋"
                    : round.title
                let chapterStart = cursorSeconds
                var chapterSnippet = ""
                let order = round.panelOrder.isEmpty ? Array(round.responses.keys.sorted()) : round.panelOrder
                for pid in order {
                    guard let body = round.responses[pid]?.trimmingCharacters(in: .whitespacesAndNewlines),
                          !body.isEmpty else { continue }
                    let speaker = speakerName(for: pid, in: turn.providerSnapshot)
                    let estDur = estimatedSpeechDuration(for: body)
                    if chapterSnippet.isEmpty {
                        chapterSnippet = firstCleanSentence(in: body)
                    }
                    utterances.append(
                        Utterance(
                            text: body,
                            speaker: speaker,
                            speakerRole: chapterTitle,
                            timestampStart: cursorSeconds,
                            timestampEnd: cursorSeconds + estDur,
                            chapterTitle: chapterTitle,
                            weightBoost: round.index >= 2 ? 4.0 : 1.5
                        )
                    )
                    cursorSeconds += estDur
                }
                chapters.append(
                    SocialShowNotesChapter(
                        title: chapterTitle,
                        startTime: chapterStart,
                        endTime: cursorSeconds,
                        bulletSummary: chapterSnippet
                    )
                )
            }
        } else {
            let order = turn.panelOrder.isEmpty ? Array(turn.responses.keys.sorted()) : turn.panelOrder
            for pid in order {
                guard let body = turn.responses[pid]?.trimmingCharacters(in: .whitespacesAndNewlines),
                      !body.isEmpty else { continue }
                let speaker = speakerName(for: pid, in: turn.providerSnapshot)
                let estDur = estimatedSpeechDuration(for: body)
                let chapterStart = cursorSeconds
                utterances.append(
                    Utterance(
                        text: body,
                        speaker: speaker,
                        speakerRole: mode == .direct ? "主讲模型" : "\(mode.localizedDisplayName)视角",
                        timestampStart: cursorSeconds,
                        timestampEnd: cursorSeconds + estDur,
                        chapterTitle: "\(speaker) 观点",
                        weightBoost: 2.0
                    )
                )
                chapters.append(
                    SocialShowNotesChapter(
                        title: "\(speaker) 核心观点",
                        startTime: chapterStart,
                        endTime: cursorSeconds + estDur,
                        bulletSummary: firstCleanSentence(in: body)
                    )
                )
                cursorSeconds += estDur
            }
        }

        if let chair = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !chair.isEmpty {
            let chairName = turn.chairProviderID.map { speakerName(for: $0, in: turn.providerSnapshot) } ?? "主席综合"
            let estDur = estimatedSpeechDuration(for: chair)
            let chapterStart = cursorSeconds
            utterances.append(
                Utterance(
                    text: chair,
                    speaker: chairName,
                    speakerRole: "主席收敛",
                    timestampStart: chapterStart,
                    timestampEnd: chapterStart + estDur,
                    chapterTitle: "主席综合结论",
                    weightBoost: 6.0
                )
            )
            chapters.append(
                SocialShowNotesChapter(
                    title: "主席综合结论",
                    startTime: chapterStart,
                    endTime: chapterStart + estDur,
                    bulletSummary: firstCleanSentence(in: chair)
                )
            )
            cursorSeconds += estDur
        }

        if let synth = turn.synthesizedConclusion?.text.trimmingCharacters(in: .whitespacesAndNewlines), !synth.isEmpty {
            let synthName = speakerName(for: turn.synthesizedConclusion?.providerID ?? "", in: turn.providerSnapshot)
            let estDur = estimatedSpeechDuration(for: synth)
            let chapterStart = cursorSeconds
            utterances.append(
                Utterance(
                    text: synth,
                    speaker: synthName == "AI 模型" ? "最优终稿" : synthName,
                    speakerRole: "最优终稿",
                    timestampStart: chapterStart,
                    timestampEnd: chapterStart + estDur,
                    chapterTitle: "终稿结论",
                    weightBoost: 6.5
                )
            )
            chapters.append(
                SocialShowNotesChapter(
                    title: "最优终稿提炼",
                    startTime: chapterStart,
                    endTime: chapterStart + estDur,
                    bulletSummary: firstCleanSentence(in: synth)
                )
            )
        }

        let sourceKind: SocialQuoteSourceKind
        switch mode {
        case .debate:
            sourceKind = .debate
        case .council, .compare, .tournament:
            sourceKind = .multiModelCouncil
        case .direct, .structured, .translate:
            sourceKind = .singleAnswer
        }

        var result = extract(
            from: utterances,
            contextTitle: resolvedTitle,
            summary: synthesizeSummary(from: utterances, fallbackTitle: resolvedTitle),
            sourceKind: sourceKind,
            maxCount: maxCount,
            precomputedChapters: chapters
        )

        // 若有 ConsensusAnalysis 的结构化分歧点，可补充高质量对立金句对
        if result.contrastingPairs.isEmpty,
           let points = turn.consensusAnalysis?.disagreementPoints {
            for point in points where point.positions.count >= 2 {
                let leftPos = point.positions[0]
                let rightPos = point.positions[1]
                let left = SocialQuoteHighlight(
                    text: cleanQuoteText(leftPos.stance),
                    speaker: leftPos.model,
                    speakerRole: "立场 A",
                    contextTitle: resolvedTitle,
                    score: 86,
                    tags: [.debateClash, .contrarian],
                    sourceKind: sourceKind
                )
                let right = SocialQuoteHighlight(
                    text: cleanQuoteText(rightPos.stance),
                    speaker: rightPos.model,
                    speakerRole: "立场 B",
                    contextTitle: resolvedTitle,
                    score: 86,
                    tags: [.debateClash, .contrarian],
                    sourceKind: sourceKind
                )
                result.contrastingPairs.append(
                    SocialContrastingQuotePair(
                        topic: point.point,
                        leftQuote: left,
                        rightQuote: right,
                        tensionScore: 90,
                        summaryHook: "分歧焦点：\(point.point)"
                    )
                )
            }
        }

        return result
    }

    /// 3. 从整场会话提取高光金句与对立金句对。
    static func extract(
        from conversation: Conversation,
        maxCount: Int = defaultMaxHighlights
    ) -> SocialQuoteExtractionResult {
        guard let lastTurn = conversation.turns.last else {
            return SocialQuoteExtractionResult(
                contextTitle: conversation.title,
                summary: "",
                sourceKind: conversation.mode == .debate ? .debate : .singleAnswer,
                highlights: []
            )
        }
        if conversation.turns.count == 1 {
            return extract(from: lastTurn, mode: conversation.mode, conversationTitle: conversation.title, maxCount: maxCount)
        }

        var utterances: [Utterance] = []
        var chapters: [SocialShowNotesChapter] = []
        var cursorSeconds: TimeInterval = 0

        for (index, turn) in conversation.turns.enumerated() {
            let turnResult = extract(from: turn, mode: conversation.mode, conversationTitle: conversation.title, maxCount: maxCount)
            let chapterTitle = trimmedTitle(from: turn.prompt, fallback: "第 \(index + 1) 轮讨论")
            let chapterStart = cursorSeconds
            for item in turnResult.highlights {
                let dur = estimatedSpeechDuration(for: item.text)
                utterances.append(
                    Utterance(
                        text: item.text,
                        speaker: item.speaker,
                        speakerRole: item.speakerRole,
                        timestampStart: cursorSeconds,
                        timestampEnd: cursorSeconds + dur,
                        chapterTitle: chapterTitle,
                        weightBoost: index == conversation.turns.count - 1 ? 3.0 : 0
                    )
                )
                cursorSeconds += dur
            }
            if let firstText = turnResult.highlights.first?.text {
                chapters.append(
                    SocialShowNotesChapter(
                        title: chapterTitle,
                        startTime: chapterStart,
                        endTime: cursorSeconds,
                        bulletSummary: firstText
                    )
                )
            }
        }

        let sourceKind: SocialQuoteSourceKind = conversation.mode == .debate
            ? .debate
            : (conversation.mode == .direct ? .singleAnswer : .multiModelCouncil)

        return extract(
            from: utterances,
            contextTitle: conversation.title,
            summary: synthesizeSummary(from: utterances, fallbackTitle: conversation.title),
            sourceKind: sourceKind,
            maxCount: maxCount,
            precomputedChapters: chapters
        )
    }

    /// 4. 从双主播播客剧本（`PodcastScript`）提取高光金句、对立金句对与估算章节时间轴。
    static func extract(
        from script: PodcastScript,
        estimatedCharsPerSecond: Double = 4.6,
        maxCount: Int = defaultMaxHighlights
    ) -> SocialQuoteExtractionResult {
        let cps = max(2.0, estimatedCharsPerSecond)
        var utterances: [Utterance] = []
        var chapters: [SocialShowNotesChapter] = []
        var cursor: TimeInterval = 0
        var activeChapter: String?

        for line in script.lines {
            let clean = cleanQuoteText(line.text)
            guard !clean.isEmpty else { continue }
            if let title = line.chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                if !chapters.isEmpty {
                    chapters[chapters.count - 1].endTime = cursor
                }
                activeChapter = title
                chapters.append(
                    SocialShowNotesChapter(
                        title: title,
                        startTime: cursor,
                        endTime: nil,
                        bulletSummary: firstCleanSentence(in: clean)
                    )
                )
            }
            let speakDur = max(1.8, Double(clean.count) / cps)
            let start = cursor
            let end = cursor + speakDur
            utterances.append(
                Utterance(
                    text: clean,
                    speaker: line.speakerName,
                    speakerRole: line.speaker.roleSubtitle,
                    timestampStart: start,
                    timestampEnd: end,
                    chapterTitle: activeChapter,
                    weightBoost: line.speaker == .hostB ? 2.5 : 1.5
                )
            )
            cursor = end + line.pauseAfterSeconds
        }
        if !chapters.isEmpty {
            chapters[chapters.count - 1].endTime = cursor
        }

        let summary = script.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? synthesizeSummary(from: utterances, fallbackTitle: script.title)
            : script.summary

        return extract(
            from: utterances,
            contextTitle: script.title,
            summary: summary,
            sourceKind: .podcastScript,
            maxCount: maxCount,
            precomputedChapters: chapters
        )
    }

    /// 5. 从已合成落盘的双人播客（`PodcastEpisode`，含精确时间戳）提取高光金句与章节。
    static func extract(
        from episode: PodcastEpisode,
        maxCount: Int = defaultMaxHighlights
    ) -> SocialQuoteExtractionResult {
        var activeChapter: String?
        let utterances: [Utterance] = episode.timedLines.compactMap { line in
            let clean = cleanQuoteText(line.text)
            guard !clean.isEmpty else { return nil }
            if let title = line.chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty {
                activeChapter = title
            }
            return Utterance(
                text: clean,
                speaker: line.speakerName,
                speakerRole: line.speaker.roleSubtitle,
                timestampStart: line.startTime,
                timestampEnd: line.endTime,
                chapterTitle: activeChapter,
                weightBoost: line.speaker == .hostB ? 2.5 : 1.5
            )
        }

        let chapters: [SocialShowNotesChapter] = episode.chapters.map { ch in
            let snippet = episode.timedLines.indices.contains(ch.startLineIndex)
                ? firstCleanSentence(in: episode.timedLines[ch.startLineIndex].text)
                : ""
            return SocialShowNotesChapter(
                title: ch.title,
                startTime: ch.startTime,
                endTime: ch.endTime,
                bulletSummary: snippet
            )
        }

        return extract(
            from: utterances,
            contextTitle: episode.title,
            summary: episode.summary,
            sourceKind: .podcastEpisode,
            maxCount: maxCount,
            precomputedChapters: chapters
        )
    }

    // MARK: - 核心抽取与打分流水线

    static func extract(
        from utterances: [Utterance],
        contextTitle: String,
        summary: String = "",
        sourceKind: SocialQuoteSourceKind,
        maxCount: Int = defaultMaxHighlights,
        precomputedChapters: [SocialShowNotesChapter] = []
    ) -> SocialQuoteExtractionResult {
        let clampedMax = max(1, min(12, maxCount))
        var candidates: [SocialQuoteHighlight] = []

        for utterance in utterances {
            let sentences = segmentSentences(from: utterance.text)
            let totalSentences = max(1, sentences.count)
            for (idx, rawSentence) in sentences.enumerated() {
                let cleaned = cleanQuoteText(rawSentence)
                guard cleaned.count >= 10 else { continue }
                let (baseScore, tags) = scoreSentence(cleaned)
                let finalScore = max(0, min(100, baseScore + utterance.weightBoost))

                // 按句在发言内的相对位置插值时间戳
                var segStart = utterance.timestampStart
                var segEnd = utterance.timestampEnd
                if let uStart = utterance.timestampStart, let uEnd = utterance.timestampEnd, uEnd > uStart, totalSentences > 1 {
                    let span = uEnd - uStart
                    segStart = uStart + span * (Double(idx) / Double(totalSentences))
                    segEnd = uStart + span * (Double(idx + 1) / Double(totalSentences))
                }

                candidates.append(
                    SocialQuoteHighlight(
                        text: cleaned,
                        speaker: utterance.speaker,
                        speakerRole: utterance.speakerRole,
                        contextTitle: contextTitle,
                        score: finalScore,
                        tags: tags,
                        timestampStart: segStart,
                        timestampEnd: segEnd,
                        chapterTitle: utterance.chapterTitle,
                        sourceKind: sourceKind
                    )
                )
            }
        }

        // 若分段后候选为空但原文非空，降级截取整段首句保证至少有一条可用金句
        if candidates.isEmpty, let first = utterances.first {
            let fallback = cleanQuoteText(first.text)
            if !fallback.isEmpty {
                let clipped = String(fallback.prefix(96))
                candidates.append(
                    SocialQuoteHighlight(
                        text: clipped,
                        speaker: first.speaker,
                        speakerRole: first.speakerRole,
                        contextTitle: contextTitle,
                        score: 68,
                        tags: [.insight],
                        timestampStart: first.timestampStart,
                        timestampEnd: first.timestampEnd,
                        chapterTitle: first.chapterTitle,
                        sourceKind: sourceKind
                    )
                )
            }
        }

        // 按传播力评分降序排序，并做近重复去重 + 发言者多样性均衡
        let sorted = candidates.sorted { lhs, rhs in
            if abs(lhs.score - rhs.score) > 0.001 {
                return lhs.score > rhs.score
            }
            return lhs.text.count < rhs.text.count
        }

        var selected: [SocialQuoteHighlight] = []
        var speakerCounts: [String: Int] = [:]
        let distinctSpeakers = Set(sorted.map(\.speaker)).count
        let maxPerSpeaker = distinctSpeakers >= 2 ? max(2, (clampedMax + 1) / 2) : clampedMax

        // 第一轮：优先保证不同发言者均衡与去重
        for item in sorted {
            guard selected.count < clampedMax else { break }
            if speakerCounts[item.speaker, default: 0] >= maxPerSpeaker {
                continue
            }
            if selected.contains(where: { bigramSimilarity($0.text, item.text) > 0.62 }) {
                continue
            }
            selected.append(item)
            speakerCounts[item.speaker, default: 0] += 1
        }

        // 第二轮：若因发言者上限未凑满 min(clampedMax, available)，放宽发言者限制补足（保持去重）
        if selected.count < min(clampedMax, sorted.count) {
            for item in sorted {
                guard selected.count < clampedMax else { break }
                if selected.contains(where: { $0.id == item.id || bigramSimilarity($0.text, item.text) > 0.62 }) {
                    continue
                }
                selected.append(item)
            }
        }

        // 抽取对立金句对（多模型 / 双主播场景）
        let pairs = buildContrastingPairs(from: sorted, contextTitle: contextTitle, sourceKind: sourceKind)

        // 若无预计算章节，则基于选中金句生成建议章节
        let chapters: [SocialShowNotesChapter]
        if !precomputedChapters.isEmpty {
            chapters = precomputedChapters
        } else {
            chapters = synthesizeChapters(from: selected)
        }

        return SocialQuoteExtractionResult(
            contextTitle: contextTitle,
            summary: summary.isEmpty ? synthesizeSummary(from: utterances, fallbackTitle: contextTitle) : summary,
            sourceKind: sourceKind,
            highlights: selected,
            contrastingPairs: pairs,
            suggestedChapters: chapters
        )
    }

    // MARK: - 单句传播力打分与标签识别

    /// 对单句文本进行传播力评分（0...100）与标签标注。
    static func scoreSentence(_ raw: String) -> (score: Double, tags: [SocialQuoteTag]) {
        let text = cleanQuoteText(raw)
        guard !text.isEmpty else { return (0, [.insight]) }

        var score: Double = 52.0
        var tags: [SocialQuoteTag] = []

        // 1. 长度黄金区间（中文 16～74 字 / 英文 40～165 字符最具卡片观感与传播力）
        let isMostlyASCII = text.unicodeScalars.filter(\.isASCII).count > (text.count * 2 / 3)
        let length = text.count
        if isMostlyASCII {
            if (40...165).contains(length) {
                score += 14
            } else if (24...220).contains(length) {
                score += 6
            } else if length < 18 || length > 260 {
                score -= 18
            }
        } else {
            if (16...74).contains(length) {
                score += 15
            } else if (12...110).contains(length) {
                score += 7
            } else if length < 10 || length > 140 {
                score -= 20
            }
        }

        let lower = text.lowercased()

        // 2. 反直觉 / 转折金句信号
        let contrarianSignals = [
            "不是", "而是", "恰恰", "反而", "与其", "不如", "反直觉", "误区", "真相",
            "被低估", "别再", "不要只", "从来不是", "真正决定", "决定胜负",
            "instead of", "not about", "the real", "paradox", "counterintuitive", "actually"
        ]
        let contrarianHits = contrarianSignals.filter { lower.contains($0) }.count
        if contrarianHits > 0 {
            score += min(18, Double(contrarianHits) * 7.5)
            tags.append(.contrarian)
        }

        // 3. 深度洞见 / 认知抽象信号
        let insightSignals = [
            "本质", "底层逻辑", "核心在于", "关键在于", "分水岭", "护城河", "复利", "杠杆",
            "范式", "天花板", "稀缺", "第一性原理", "长期来看", "终局", "结构性",
            "fundamental", "leverage", "compounding", "moat", "paradigm", "bottleneck"
        ]
        let insightHits = insightSignals.filter { lower.contains($0) }.count
        if insightHits > 0 {
            score += min(16, Double(insightHits) * 7.0)
            tags.append(.insight)
        }

        // 4. 硬核数据 / 比例 / 年份 / 倍数信号
        let hasQuantNumber = text.range(
            of: #"\d+(\.\d+)?\s*(%|倍|万|亿|小时|分钟|秒|天|年|美元|元|ms|GB|TB|x|X)"#,
            options: .regularExpression
        ) != nil
        if hasQuantNumber {
            score += 9
            tags.append(.dataPoint)
        }

        // 5. 比喻 / 意象表达信号
        let metaphorSignals = ["就像", "仿佛", "如同一", "好比", "是一把", "是一场", "像是", "like a ", "mirror of"]
        if metaphorSignals.contains(where: { lower.contains($0) }) {
            score += 7
            tags.append(.metaphor)
        }

        // 6. 明确行动建议信号
        let actionableSignals = ["先做", "建议", "立刻", "优先", "直接", "最好", "第一步", "务必", "should", "start by"]
        if actionableSignals.contains(where: { lower.contains($0) }) {
            score += 5
            tags.append(.actionable)
        }

        // 7. 观点交锋 / 辩论力度信号
        let clashSignals = ["反对", "恰恰相反", "站不住脚", "忽视了", "代价", "风险在于", "我不同意", "disagree", "however", "flaw"]
        if clashSignals.contains(where: { lower.contains($0) }) {
            score += 7
            tags.append(.debateClash)
        }

        // 8. 标点张力（问句、破折号、冒号、书名号）
        if text.contains("——") || text.contains("：") || text.contains("？") || text.contains("?") {
            score += 4
        }

        // 9. 废话 / 客套 / 过渡语降权
        let fillerPrefixes = [
            "好的", "当然可以", "没问题", "综上所述", "总而言之", "以下是一个", "下面我将",
            "首先我们来看", "总结一下", "感谢你的提问", "你好", "hi ", "hello ", "sure,", "here is"
        ]
        if fillerPrefixes.contains(where: { lower.hasPrefix($0) }) {
            score -= 22
        }

        // 10. URL / 代码碎片 / 表格残留降权
        if lower.contains("http://") || lower.contains("https://") || text.contains("```") || text.contains("|---|") {
            score -= 28
        }

        if tags.isEmpty {
            tags = [.insight]
        }

        return (max(0, min(100, score)), Array(tags.prefix(3)))
    }

    // MARK: - 对立金句对匹配

    private enum StancePolarity {
        case affirmative
        case cautionary
        case neutral
    }

    private static func classifyPolarity(_ text: String) -> StancePolarity {
        let lower = text.lowercased()
        let negativeCues = [
            "不能", "不要", "不建议", "反对", "风险", "代价", "陷阱", "谨慎", "推迟",
            "别盲目", "倒掉", "危害", "不可行", "未必", "质疑", "avoid", "don't", "risk", "never"
        ]
        let positiveCues = [
            "建议", "推荐", "应该", "可以", "必须", "值得", "立刻", "加速", "拥抱",
            "优先", "有效", "可行", "机会", "红利", "recommend", "should", "embrace", "worth"
        ]

        let negHits = negativeCues.filter { lower.contains($0) }.count
        let posHits = positiveCues.filter { lower.contains($0) }.count

        if negHits > posHits { return .cautionary }
        if posHits > negHits { return .affirmative }
        return .neutral
    }

    private static func buildContrastingPairs(
        from candidates: [SocialQuoteHighlight],
        contextTitle: String,
        sourceKind: SocialQuoteSourceKind
    ) -> [SocialContrastingQuotePair] {
        // 按发言者分组，取每位发言者得分最高的若干句
        let grouped = Dictionary(grouping: candidates, by: \.speaker)
        guard grouped.count >= 2 else { return [] }

        let speakers = grouped.keys.sorted { lhs, rhs in
            let lTop = grouped[lhs]?.first?.score ?? 0
            let rTop = grouped[rhs]?.first?.score ?? 0
            return lTop > rTop
        }

        var pairs: [SocialContrastingQuotePair] = []

        for i in 0..<speakers.count {
            for j in (i + 1)..<speakers.count {
                guard let leftPool = grouped[speakers[i]],
                      let rightPool = grouped[speakers[j]] else { continue }

                var bestPair: (left: SocialQuoteHighlight, right: SocialQuoteHighlight, tension: Double)?

                for left in leftPool.prefix(4) {
                    let lPol = classifyPolarity(left.text)
                    for right in rightPool.prefix(4) {
                        let sim = bigramSimilarity(left.text, right.text)
                        if sim > 0.55 { continue }

                        let rPol = classifyPolarity(right.text)
                        var tension = (left.score + right.score) * 0.45
                        if (lPol == .affirmative && rPol == .cautionary)
                            || (lPol == .cautionary && rPol == .affirmative) {
                            tension += 22.0
                        } else if left.tags.contains(.debateClash) || right.tags.contains(.debateClash)
                            || left.tags.contains(.contrarian) || right.tags.contains(.contrarian) {
                            tension += 12.0
                        } else if sourceKind == .debate || sourceKind == .podcastScript || sourceKind == .podcastEpisode {
                            tension += 6.0
                        } else {
                            continue
                        }

                        let clampedTension = min(100, tension)
                        if bestPair == nil || clampedTension > bestPair!.tension {
                            bestPair = (left, right, clampedTension)
                        }
                    }
                }

                if let best = bestPair {
                    var leftTagged = best.left
                    if !leftTagged.tags.contains(.debateClash) {
                        leftTagged.tags.insert(.debateClash, at: 0)
                    }
                    var rightTagged = best.right
                    if !rightTagged.tags.contains(.debateClash) {
                        rightTagged.tags.insert(.debateClash, at: 0)
                    }
                    let hook: String
                    if sourceKind == .podcastScript || sourceKind == .podcastEpisode {
                        hook = "\(leftTagged.speaker) × \(rightTagged.speaker) 对谈高光碰撞"
                    } else {
                        hook = "\(leftTagged.speaker) vs \(rightTagged.speaker)：两种判断你站哪边？"
                    }
                    pairs.append(
                        SocialContrastingQuotePair(
                            topic: contextTitle,
                            leftQuote: leftTagged,
                            rightQuote: rightTagged,
                            tensionScore: best.tension,
                            summaryHook: hook
                        )
                    )
                }
            }
        }

        return pairs
            .sorted { $0.tensionScore > $1.tensionScore }
            .prefix(3)
            .map { $0 }
    }

    // MARK: - 文本清洗、分句与去重工具

    /// 去除 Markdown 噪声并规范空白字符，保留可读标点。
    static func cleanQuoteText(_ raw: String) -> String {
        var s = raw
        // 移除 fenced code blocks
        s = s.replacingOccurrences(of: #"```[\s\S]*?```"#, with: " ", options: .regularExpression)
        // Markdown 链接 [text](url) -> text
        s = s.replacingOccurrences(of: #"\[([^\]]+)\]\(([^)]+)\)"#, with: "$1", options: .regularExpression)
        // 去掉标题 #、引用 >、无序/有序列表前缀
        s = s.replacingOccurrences(of: #"(?m)^\s{0,3}(#{1,6}\s+|>\s+|[-*+]\s+|\d+[\.\)]\s+)"#, with: "", options: .regularExpression)
        // 去掉粗体/斜体/行内代码符号
        s = s.replacingOccurrences(of: "**", with: "")
        s = s.replacingOccurrences(of: "__", with: "")
        s = s.replacingOccurrences(of: "`", with: "")
        // 合并多余空白
        s = s.replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 中英文混合分句。
    static func segmentSentences(from text: String) -> [String] {
        let cleaned = text.replacingOccurrences(of: "\r\n", with: "\n")
        let paragraphs = cleaned.components(separatedBy: .newlines)
        var results: [String] = []

        for paragraph in paragraphs {
            let trimmedPara = cleanQuoteText(paragraph)
            guard !trimmedPara.isEmpty else { continue }

            var buffer = ""
            let chars = Array(trimmedPara)
            for idx in chars.indices {
                let ch = chars[idx]
                buffer.append(ch)

                let isCNStop = ch == "。" || ch == "！" || ch == "？"
                let isENStop: Bool = {
                    guard ch == "." || ch == "!" || ch == "?" else { return false }
                    // 避免拆断小数点（如 3.14）或模型版本号（gpt-4.1）
                    if ch == ".", idx > 0, idx + 1 < chars.count,
                       chars[idx - 1].isNumber && chars[idx + 1].isNumber {
                        return false
                    }
                    let nextIsBoundary = (idx + 1 == chars.count) || chars[idx + 1].isWhitespace
                    return nextIsBoundary
                }()

                if isCNStop || isENStop {
                    let sentence = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !sentence.isEmpty {
                        results.append(sentence)
                    }
                    buffer = ""
                }
            }

            let remainder = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
            if !remainder.isEmpty {
                results.append(remainder)
            }
        }

        return results
    }

    /// 字符级 2-gram Jaccard 相似度（用于高效近重复去重，兼容中英文）。
    static func bigramSimilarity(_ a: String, _ b: String) -> Double {
        let lhs = normalizedBigrams(a)
        let rhs = normalizedBigrams(b)
        guard !lhs.isEmpty, !rhs.isEmpty else { return 0 }
        let intersection = lhs.intersection(rhs).count
        let union = lhs.union(rhs).count
        return union > 0 ? Double(intersection) / Double(union) : 0
    }

    private static func normalizedBigrams(_ text: String) -> Set<String> {
        let filtered = text.lowercased().filter { $0.isLetter || $0.isNumber }
        let chars = Array(filtered)
        guard chars.count >= 2 else { return filtered.isEmpty ? [] : [filtered] }
        var set = Set<String>()
        for i in 0..<(chars.count - 1) {
            set.insert(String([chars[i], chars[i + 1]]))
        }
        return set
    }

    private static func speakerName(for providerID: String, in snapshot: [String: ProviderConfig]) -> String {
        guard let config = snapshot[providerID] else { return "AI 模型" }
        let name = config.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? config.model : name
    }

    private static func trimmedTitle(from raw: String, fallback: String) -> String {
        let clean = cleanQuoteText(raw)
        guard !clean.isEmpty else { return fallback }
        return String(clean.prefix(28))
    }

    private static func firstCleanSentence(in text: String) -> String {
        let first = segmentSentences(from: text).first ?? cleanQuoteText(text)
        return String(first.prefix(64))
    }

    private static func estimatedSpeechDuration(for text: String) -> TimeInterval {
        let clean = cleanQuoteText(text)
        return max(4.0, Double(clean.count) / 4.8)
    }

    private static func synthesizeSummary(from utterances: [Utterance], fallbackTitle: String) -> String {
        let speakers = Array(NSOrderedSet(array: utterances.map(\.speaker))) as? [String] ?? []
        let firstLine = utterances.first.map { firstCleanSentence(in: $0.text) } ?? ""
        if speakers.count >= 2 {
            let names = speakers.prefix(3).joined(separator: "、")
            return "围绕「\(fallbackTitle)」，汇聚 \(names) 的核心观点与交锋结论。\(firstLine)"
        }
        return firstLine.isEmpty ? "围绕「\(fallbackTitle)」提炼的核心高光洞见。" : firstLine
    }

    private static func synthesizeChapters(from highlights: [SocialQuoteHighlight]) -> [SocialShowNotesChapter] {
        guard !highlights.isEmpty else { return [] }
        var cursor: TimeInterval = 0
        return highlights.enumerated().map { idx, quote in
            let start = quote.timestampStart ?? cursor
            let dur = max(12.0, Double(quote.text.count) / 4.2)
            let end = quote.timestampEnd ?? (start + dur)
            cursor = end
            let title = quote.chapterTitle?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
                ? quote.chapterTitle!
                : "看点 \(idx + 1)：\(quote.speaker) 谈\(quote.tags.first?.displayName ?? "核心观点")"
            return SocialShowNotesChapter(
                title: title,
                startTime: start,
                endTime: end,
                bulletSummary: String(quote.text.prefix(56))
            )
        }
    }
}

// MARK: - 播客平台 Show Notes 生成器（小宇宙 / Apple Podcasts / 通用 Markdown）

enum SocialShowNotesGenerator {

    /// 统一格式化 `00:00` 或 `01:02:05` 时间戳（满足小宇宙与 Apple Podcasts 章节跳转解析规范）。
    static func formatTimestamp(_ seconds: TimeInterval, alwaysIncludeHours: Bool = false) -> String {
        let clamped = max(0, Int(seconds.rounded(.down)))
        let hours = clamped / 3600
        let minutes = (clamped % 3600) / 60
        let secs = clamped % 60
        if alwaysIncludeHours || hours > 0 {
            return String(format: "%02d:%02d:%02d", hours, minutes, secs)
        }
        return String(format: "%02d:%02d", minutes, secs)
    }

    /// 从已合成的 `PodcastEpisode` 一键生成指定平台 Show Notes。
    static func generate(
        from episode: PodcastEpisode,
        platform: SocialShowNotesPlatform,
        highlights: [SocialQuoteHighlight]? = nil,
        hashtags: [String] = []
    ) -> SocialShowNotesDocument {
        let extracted = SocialQuoteExtractor.extract(from: episode)
        let resolvedHighlights = highlights ?? extracted.highlights
        let chapters: [SocialShowNotesChapter]
        if !extracted.suggestedChapters.isEmpty {
            chapters = extracted.suggestedChapters
        } else {
            chapters = [
                SocialShowNotesChapter(
                    title: "开场与核心议题",
                    startTime: 0,
                    endTime: episode.duration,
                    bulletSummary: episode.summary
                )
            ]
        }
        return generate(
            title: episode.title,
            summary: episode.summary,
            chapters: chapters,
            highlights: resolvedHighlights,
            platform: platform,
            hashtags: hashtags
        )
    }

    /// 从 `PodcastScript` 生成 Show Notes。
    static func generate(
        from script: PodcastScript,
        platform: SocialShowNotesPlatform,
        highlights: [SocialQuoteHighlight]? = nil,
        hashtags: [String] = []
    ) -> SocialShowNotesDocument {
        let extracted = SocialQuoteExtractor.extract(from: script)
        return generate(
            title: script.title,
            summary: script.summary.isEmpty ? extracted.summary : script.summary,
            chapters: extracted.suggestedChapters,
            highlights: highlights ?? extracted.highlights,
            platform: platform,
            hashtags: hashtags
        )
    }

    /// 从提取结果直接生成 Show Notes。
    static func generate(
        from extraction: SocialQuoteExtractionResult,
        platform: SocialShowNotesPlatform,
        hashtags: [String] = []
    ) -> SocialShowNotesDocument {
        generate(
            title: extraction.contextTitle,
            summary: extraction.summary,
            chapters: extraction.suggestedChapters,
            highlights: extraction.highlights,
            platform: platform,
            hashtags: hashtags
        )
    }

    /// 核心格式化函数：按目标播客平台规范输出完整 Show Notes。
    static func generate(
        title: String,
        summary: String,
        chapters: [SocialShowNotesChapter],
        highlights: [SocialQuoteHighlight],
        platform: SocialShowNotesPlatform,
        hashtags: [String] = []
    ) -> SocialShowNotesDocument {
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Kown AI 深度播客" : title
        let cleanSummary = summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? "本期围绕「\(cleanTitle)」展开多视角深度拆解，精选高光洞见与章节时间轴。"
            : summary.trimmingCharacters(in: .whitespacesAndNewlines)

        // 确保章节按起始时间升序，且首个章节从 00:00 起步（小宇宙 / Apple Podcasts 最佳实践）
        var normalizedChapters = chapters.sorted { $0.startTime < $1.startTime }
        if normalizedChapters.isEmpty {
            normalizedChapters = [
                SocialShowNotesChapter(title: "开场与核心议题", startTime: 0, bulletSummary: cleanSummary)
            ]
        } else if normalizedChapters[0].startTime > 0.9 {
            normalizedChapters.insert(
                SocialShowNotesChapter(title: "开场导览", startTime: 0, endTime: normalizedChapters[0].startTime),
                at: 0
            )
        }

        let resolvedTags = hashtags.isEmpty ? defaultHashtags(from: highlights) : hashtags
        let formatted: String

        switch platform {
        case .xiaoyuzhou:
            formatted = formatXiaoyuzhou(
                title: cleanTitle,
                summary: cleanSummary,
                chapters: normalizedChapters,
                highlights: highlights,
                hashtags: resolvedTags
            )
        case .applePodcasts:
            formatted = formatApplePodcasts(
                title: cleanTitle,
                summary: cleanSummary,
                chapters: normalizedChapters,
                highlights: highlights,
                hashtags: resolvedTags
            )
        case .universalMarkdown:
            formatted = formatUniversalMarkdown(
                title: cleanTitle,
                summary: cleanSummary,
                chapters: normalizedChapters,
                highlights: highlights,
                hashtags: resolvedTags
            )
        }

        return SocialShowNotesDocument(
            platform: platform,
            episodeTitle: cleanTitle,
            summary: cleanSummary,
            chapters: normalizedChapters,
            highlights: highlights,
            formattedText: formatted
        )
    }

    // MARK: - 各平台排版模板

    private static func formatXiaoyuzhou(
        title: String,
        summary: String,
        chapters: [SocialShowNotesChapter],
        highlights: [SocialQuoteHighlight],
        hashtags: [String]
    ) -> String {
        var blocks: [String] = []
        blocks.append("【本期简介】\n\(title)\n\(summary)")

        var timelineLines = ["【收听时间轴】"]
        for ch in chapters {
            let stamp = formatTimestamp(ch.startTime)
            if ch.bulletSummary.isEmpty {
                timelineLines.append("\(stamp) \(ch.title)")
            } else {
                timelineLines.append("\(stamp) \(ch.title) —— \(ch.bulletSummary)")
            }
        }
        blocks.append(timelineLines.joined(separator: "\n"))

        if !highlights.isEmpty {
            var quoteLines = ["【本期高光金句】"]
            for quote in highlights.prefix(6) {
                let prefix = quote.formattedTimestamp.map { "[\($0)] " } ?? ""
                quoteLines.append("• \(prefix)「\(quote.text)」—— \(quote.speaker)")
            }
            blocks.append(quoteLines.joined(separator: "\n"))
        }

        let tagLine = hashtags.map { $0.hasPrefix("#") ? $0 : "#\($0)" }.joined(separator: " ")
        blocks.append("\(tagLine)\n\n制作支持：Kown AI 播客声波工坊")
        return blocks.joined(separator: "\n\n")
    }

    private static func formatApplePodcasts(
        title: String,
        summary: String,
        chapters: [SocialShowNotesChapter],
        highlights: [SocialQuoteHighlight],
        hashtags: [String]
    ) -> String {
        var blocks: [String] = []
        blocks.append("\(title)\n\n\(summary)")

        var chapterLines = ["Chapters:"]
        for ch in chapters {
            let stamp = formatTimestamp(ch.startTime)
            chapterLines.append("\(stamp) - \(ch.title)")
        }
        blocks.append(chapterLines.joined(separator: "\n"))

        if !highlights.isEmpty {
            var quoteLines = ["Highlights & Quotes:"]
            for (idx, quote) in highlights.prefix(6).enumerated() {
                let stampSuffix = quote.formattedTimestamp.map { " (\($0))" } ?? ""
                quoteLines.append("\(idx + 1). \"\(quote.text)\" — \(quote.speaker)\(stampSuffix)")
            }
            blocks.append(quoteLines.joined(separator: "\n"))
        }

        let tagLine = hashtags.map { $0.hasPrefix("#") ? $0 : "#\($0)" }.joined(separator: " ")
        blocks.append("Topics: \(tagLine)\nProduced with Kown AI Podcast Studio")
        return blocks.joined(separator: "\n\n")
    }

    private static func formatUniversalMarkdown(
        title: String,
        summary: String,
        chapters: [SocialShowNotesChapter],
        highlights: [SocialQuoteHighlight],
        hashtags: [String]
    ) -> String {
        var blocks: [String] = []
        blocks.append("# \(title)\n\n> \(summary)")

        var chapterLines = ["## 章节时间轴"]
        for ch in chapters {
            let stamp = formatTimestamp(ch.startTime)
            if ch.bulletSummary.isEmpty {
                chapterLines.append("- `\(stamp)` **\(ch.title)**")
            } else {
                chapterLines.append("- `\(stamp)` **\(ch.title)**：\(ch.bulletSummary)")
            }
        }
        blocks.append(chapterLines.joined(separator: "\n"))

        if !highlights.isEmpty {
            var quoteLines = ["## 高光金句精选"]
            for quote in highlights.prefix(6) {
                let stamp = quote.formattedTimestamp.map { " `\($0)`" } ?? ""
                quoteLines.append("> 「\(quote.text)」\n> —— **\(quote.speaker)**\(stamp)")
            }
            blocks.append(quoteLines.joined(separator: "\n\n"))
        }

        let tagLine = hashtags.map { $0.hasPrefix("#") ? $0 : "#\($0)" }.joined(separator: " ")
        blocks.append("---\n\(tagLine) · Generated by Kown")
        return blocks.joined(separator: "\n\n")
    }

    private static func defaultHashtags(from highlights: [SocialQuoteHighlight]) -> [String] {
        var tags = ["Kown播客", "AI深度对谈"]
        let tagSet = Set(highlights.flatMap(\.tags))
        if tagSet.contains(.debateClash) { tags.append("观点交锋") }
        if tagSet.contains(.contrarian) { tags.append("反直觉洞见") }
        if tagSet.contains(.dataPoint) { tags.append("硬核数据") }
        if tagSet.contains(.actionable) { tags.append("行动指南") }
        if tags.count < 3 { tags.append("高光金句") }
        return Array(tags.prefix(5))
    }
}


// MARK: - 社交金句画报模板、比例与载荷定义

/// 5 款社交金句画报风格模板（同时驱动静态画报与动态声波 MP4 视觉主题）。
enum SocialQuotePosterStyle: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    /// 黑胶唱片：深黑爵士录音室质感 + 旋转唱片纹理 + 唱针 + 声波底轨
    case vinylRecord
    /// 毛玻璃歌词：Apple Music / Spotify 歌词卡质感 + 弥散渐变 + 霜化玻璃卡片
    case frostedLyrics
    /// 纽约客书摘：经典纸媒刊物风 + 复古米白纸底 + 双线边框 + 衬线排印
    case newYorkerExcerpt
    /// 极客终端：碳黑 CRT 终端窗口 + 红黄绿灯 + 荧光翠绿等宽代码排印
    case geekTerminal
    /// 双 AI 对话：对立金句/双主播双气泡交锋卡 + 对比标识 + 张力结论栏
    case dualAIDialogue

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .vinylRecord:      return "黑胶唱片"
        case .frostedLyrics:    return "毛玻璃歌词"
        case .newYorkerExcerpt: return "纽约客书摘"
        case .geekTerminal:     return "极客终端"
        case .dualAIDialogue:   return "双AI对话"
        }
    }

    var shortSubtitle: String {
        switch self {
        case .vinylRecord:      return "深邃黑胶唱片 · 播客质感"
        case .frostedLyrics:    return "弥散流光玻璃 · 歌词氛围"
        case .newYorkerExcerpt: return "典雅纸媒书摘 · 衬线排印"
        case .geekTerminal:     return "开发者命令行 · 极客硬核"
        case .dualAIDialogue:   return "双视角气泡碰撞 · 辩论出片"
        }
    }

    var symbol: String {
        switch self {
        case .vinylRecord:      return "opticaldisc.fill"
        case .frostedLyrics:    return "music.quarternote.3"
        case .newYorkerExcerpt: return "book.pages.fill"
        case .geekTerminal:     return "terminal.fill"
        case .dualAIDialogue:   return "bubble.left.and.bubble.right.fill"
        }
    }
}

/// 社交媒体画幅比例（1:1 朋友圈/IG，3:4 小红书，9:16 抖音/视频号/Reels）。
enum SocialQuoteAspectRatio: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case square1x1
    case portrait3x4
    case vertical9x16

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .square1x1:    return "1:1 方图"
        case .portrait3x4:  return "3:4 小红书"
        case .vertical9x16: return "9:16 短视频"
        }
    }

    var shortBadge: String {
        switch self {
        case .square1x1:    return "1:1"
        case .portrait3x4:  return "3:4"
        case .vertical9x16: return "9:16"
        }
    }

    var platformHint: String {
        switch self {
        case .square1x1:    return "朋友圈 / X / 播客封面"
        case .portrait3x4:  return "小红书 / 即刻 / 图文帖"
        case .vertical9x16: return "抖音 / 视频号 / Reels"
        }
    }

    /// 静态画报逻辑点尺寸（配合 3× 缩放精准输出 1080×1080 / 1080×1440 / 1080×1920 高清 PNG）。
    var canvasPointSize: CGSize {
        switch self {
        case .square1x1:    return CGSize(width: 360, height: 360)
        case .portrait3x4:  return CGSize(width: 360, height: 480)
        case .vertical9x16: return CGSize(width: 360, height: 640)
        }
    }

    /// 1080p 基准像素尺寸（保证偶数像素，完全兼容 H.264 编码器）。
    func pixelSize(shortEdge: Int = 1080) -> (width: Int, height: Int) {
        let clamped = max(180, shortEdge)
        let evenWidth = (clamped / 2) * 2
        let rawHeight: Int
        switch self {
        case .square1x1:    rawHeight = evenWidth
        case .portrait3x4:  rawHeight = Int((Double(evenWidth) * 4.0 / 3.0).rounded())
        case .vertical9x16: rawHeight = Int((Double(evenWidth) * 16.0 / 9.0).rounded())
        }
        let evenHeight = (rawHeight / 2) * 2
        return (evenWidth, evenHeight)
    }

    var widthToHeightRatio: CGFloat {
        let size = canvasPointSize
        return size.width / size.height
    }
}

/// 金句画报渲染载荷（驱动 5 款卡片与 3× PNG 导出）。
struct SocialQuotePosterPayload: Equatable, Hashable, Sendable {
    var quote: SocialQuoteHighlight
    var contrastingPair: SocialContrastingQuotePair?
    var style: SocialQuotePosterStyle
    var aspectRatio: SocialQuoteAspectRatio
    var showTimestamp: Bool
    var showWatermark: Bool
    var watermarkText: String
    var editionDateText: String
    /// 静态声波装饰或动画帧时的波形包络样本（0...1）。
    var waveformSamples: [Float]

    init(
        quote: SocialQuoteHighlight,
        contrastingPair: SocialContrastingQuotePair? = nil,
        style: SocialQuotePosterStyle = .vinylRecord,
        aspectRatio: SocialQuoteAspectRatio = .portrait3x4,
        showTimestamp: Bool = true,
        showWatermark: Bool = true,
        watermarkText: String = "KOWN · AI 金句画报工坊",
        editionDateText: String = ConversationChromeCopy.exportDate(Date()),
        waveformSamples: [Float] = []
    ) {
        self.quote = quote
        self.contrastingPair = contrastingPair
        self.style = style
        self.aspectRatio = aspectRatio
        self.showTimestamp = showTimestamp
        self.showWatermark = showWatermark
        self.watermarkText = watermarkText
        self.editionDateText = editionDateText
        self.waveformSamples = waveformSamples.isEmpty
            ? Self.deterministicDecorationBars(seedText: quote.text, count: 28)
            : waveformSamples
    }

    /// 当未绑定外部真实音频时，根据金句文本生成美观且确定性的装饰声波柱。
    static func deterministicDecorationBars(seedText: String, count: Int) -> [Float] {
        let n = max(8, count)
        let scalarSum = seedText.unicodeScalars.reduce(UInt64(17)) { ($0 &* 31) &+ UInt64($1.value) }
        return (0..<n).map { idx in
            let progress = Double(idx) / Double(max(1, n - 1))
            let bell = sin(progress * .pi)
            let waveA = sin(Double(idx) * 0.72 + Double(scalarSum % 19))
            let waveB = cos(Double(idx) * 1.45 + Double((scalarSum / 7) % 13))
            let raw = 0.22 + 0.52 * bell + 0.16 * waveA + 0.10 * waveB
            return Float(max(0.14, min(1.0, raw)))
        }
    }
}

/// 3× 高清 PNG 导出结果。
struct SocialQuotePosterRenderOutput: Sendable {
    let pngData: Data
    let pixelWidth: Int
    let pixelHeight: Int
    let pointSize: CGSize
    let appliedScale: CGFloat
}
