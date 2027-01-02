import Foundation

// MARK: - 去 AI 味（De-AI Humanizer）诊断与净化规则引擎

/// AI 腔 / 翻译腔 / 爹味套话分类。
enum AIClicheCategory: String, Codable, CaseIterable, Identifiable, Sendable {
    case grandioseOpening
    case translationese
    case corporateBuzzword
    case bureaucraticClosing
    case mechanicalParallelism
    case patronizingFiller
    case customTaboo

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .grandioseOpening:      return "宏观空洞开场"
        case .translationese:        return "翻译腔衔接"
        case .corporateBuzzword:     return "大厂黑话/爹味"
        case .bureaucraticClosing:   return "官腔模板收尾"
        case .mechanicalParallelism: return "机械排比结构"
        case .patronizingFiller:     return "说教水词垫话"
        case .customTaboo:           return "自定义禁用词"
        }
    }

    var badgeSymbol: String {
        switch self {
        case .grandioseOpening:      return "megaphone"
        case .translationese:        return "character.book.closed"
        case .corporateBuzzword:     return "briefcase"
        case .bureaucraticClosing:   return "doc.plaintext"
        case .mechanicalParallelism: return "list.number"
        case .patronizingFiller:     return "bubble.left.and.exclamationmark.bubble.right"
        case .customTaboo:           return "nosign"
        }
    }
}

/// 真人自然度评级档位（0～100 分映射）。
enum NaturalnessGrade: String, Codable, Equatable, Hashable, Sendable {
    case nativeHuman
    case polished
    case aiSmell
    case heavyRobotic

    var displayName: String {
        switch self {
        case .nativeHuman:  return "地道真人感"
        case .polished:     return "较为自然"
        case .aiSmell:      return "AI 味偏重"
        case .heavyRobotic: return "浓重模板腔"
        }
    }

    static func from(score: Int) -> NaturalnessGrade {
        switch score {
        case 85...100: return .nativeHuman
        case 65...84:  return .polished
        case 40...64:  return .aiSmell
        default:       return .heavyRobotic
        }
    }
}

/// 单条 AI 腔命中诊断项。
struct DeAIHit: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID
    var category: AIClicheCategory
    var matchedPhrase: String
    var replacementSuggestion: String
    var penaltyPoints: Int
    var occurrenceCount: Int
    var reason: String

    init(
        id: UUID = UUID(),
        category: AIClicheCategory,
        matchedPhrase: String,
        replacementSuggestion: String,
        penaltyPoints: Int,
        occurrenceCount: Int,
        reason: String
    ) {
        self.id = id
        self.category = category
        self.matchedPhrase = matchedPhrase
        self.replacementSuggestion = replacementSuggestion
        self.penaltyPoints = penaltyPoints
        self.occurrenceCount = occurrenceCount
        self.reason = reason
    }
}

/// 文本「去 AI 味」诊断报告，包含 0～100 真人自然度评分与可操作优化建议。
struct DeAIDiagnosisReport: Codable, Equatable, Hashable, Sendable {
    /// 真人自然度评分（0～100，越高越像真实人类创作者所写）。
    var naturalnessScore: Int
    var grade: NaturalnessGrade
    var hits: [DeAIHit]
    var totalHitCount: Int
    var mechanicalStructurePenalty: Int
    var rhythmMonotonyPenalty: Int
    var summary: String
    var actionableTips: [String]

    static let empty = DeAIDiagnosisReport(
        naturalnessScore: 100,
        grade: .nativeHuman,
        hits: [],
        totalHitCount: 0,
        mechanicalStructurePenalty: 0,
        rhythmMonotonyPenalty: 0,
        summary: "尚未检测到明显 AI 腔或模板套话",
        actionableTips: []
    )

    var hasAISmell: Bool {
        totalHitCount > 0 || mechanicalStructurePenalty > 0 || naturalnessScore < 85
    }
}

/// 一键去 AI 味净化选项。
struct DeAIHumanizerOptions: Codable, Equatable, Hashable, Sendable {
    enum Intensity: String, Codable, CaseIterable, Identifiable, Sendable {
        case gentle
        case balanced
        case aggressive

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .gentle:     return "轻度润色"
            case .balanced:   return "标准去 AI 味"
            case .aggressive: return "深度重写脱敏"
            }
        }
    }

    var intensity: Intensity
    var preserveMarkdownFormatting: Bool
    var applyVoiceProfileHints: Bool
    var extraTabooPhrases: [String]

    init(
        intensity: Intensity = .balanced,
        preserveMarkdownFormatting: Bool = true,
        applyVoiceProfileHints: Bool = true,
        extraTabooPhrases: [String] = []
    ) {
        self.intensity = intensity
        self.preserveMarkdownFormatting = preserveMarkdownFormatting
        self.applyVoiceProfileHints = applyVoiceProfileHints
        self.extraTabooPhrases = extraTabooPhrases
    }

    static let gentle = DeAIHumanizerOptions(intensity: .gentle)
    static let balanced = DeAIHumanizerOptions(intensity: .balanced)
    static let aggressive = DeAIHumanizerOptions(intensity: .aggressive)
}

/// 一键去 AI 味净化结果（包含净化前后评分对比与改动日志）。
struct DeAIHumanizeResult: Codable, Equatable, Sendable {
    var originalText: String
    var humanizedText: String
    var beforeReport: DeAIDiagnosisReport
    var afterReport: DeAIDiagnosisReport
    var appliedRewrites: [String]

    var scoreDelta: Int {
        afterReport.naturalnessScore - beforeReport.naturalnessScore
    }
}

/// 「去 AI 味（De-AI Humanizer）」诊断与自动净化规则引擎。
///
/// 针对中文及中英混排内容中的典型 AI 腔、翻译腔、大厂黑话与机械排比提供：
/// 1. 0～100「真人自然度」量化诊断；
/// 2. 确定性零延迟规则净化（可选结合 `CreatorVoiceProfile` 口头禅与呼吸节奏）。
enum DeAIHumanizer: Sendable {

    private struct PhraseRule: Sendable {
        let phrase: String
        let category: AIClicheCategory
        let replacement: String
        let aggressiveReplacement: String
        let basePenalty: Int
        let reason: String
    }

    /// 内置 AI 腔 / 翻译腔 / 爹味套话规则库（按长词优先排列，避免子串互相踩踏）。
    private static let phraseRules: [PhraseRule] = [
        // 1. 宏观空洞开场
        PhraseRule(phrase: "随着科技的飞速发展", category: .grandioseOpening, replacement: "", aggressiveReplacement: "", basePenalty: 12, reason: "典型 AI 宏大空洞开场白，建议直接抛观点或具体场景"),
        PhraseRule(phrase: "伴随着人工智能的崛起", category: .grandioseOpening, replacement: "", aggressiveReplacement: "", basePenalty: 11, reason: "宏大背景垫话过多，拖慢前 3 秒进入主题的速度"),
        PhraseRule(phrase: "在信息爆炸的时代", category: .grandioseOpening, replacement: "现在信息太杂", aggressiveReplacement: "", basePenalty: 10, reason: "陈旧模板开场，削弱真实人感"),
        PhraseRule(phrase: "在数字化浪潮下", category: .grandioseOpening, replacement: "", aggressiveReplacement: "", basePenalty: 10, reason: "公文式宏大叙事，社媒读者极易划走"),
        PhraseRule(phrase: "在快速变化的时代", category: .grandioseOpening, replacement: "这两年变化太快", aggressiveReplacement: "", basePenalty: 9, reason: "泛泛而谈的背景套话"),
        PhraseRule(phrase: "在当今时代", category: .grandioseOpening, replacement: "放在今天", aggressiveReplacement: "", basePenalty: 11, reason: "高频 AI 作文起手式，直接删掉更有锋芒"),
        PhraseRule(phrase: "众所周知", category: .grandioseOpening, replacement: "大家其实都清楚", aggressiveReplacement: "", basePenalty: 8, reason: "爹味说教开场，容易引发读者反感"),

        // 2. 翻译腔衔接
        PhraseRule(phrase: "重要的是要记住", category: .translationese, replacement: "别忘了", aggressiveReplacement: "记住一点：", basePenalty: 10, reason: "直译自 It is important to remember"),
        PhraseRule(phrase: "不可否认的是", category: .translationese, replacement: "客观说", aggressiveReplacement: "讲真", basePenalty: 10, reason: "直译自 It is undeniable that"),
        PhraseRule(phrase: "需要指出的是", category: .translationese, replacement: "有一点得说清楚", aggressiveReplacement: "但要注意", basePenalty: 10, reason: "直译自 It should be pointed out that"),
        PhraseRule(phrase: "值得注意的是", category: .translationese, replacement: "有意思的是", aggressiveReplacement: "留意一点：", basePenalty: 11, reason: "最典型的 AI 翻译腔（It is worth noting）"),
        PhraseRule(phrase: "令人惊讶的是", category: .translationese, replacement: "没想到的是", aggressiveReplacement: "反常识的是", basePenalty: 8, reason: "直译自 Surprisingly"),
        PhraseRule(phrase: "显而易见的是", category: .translationese, replacement: "很明显", aggressiveReplacement: "", basePenalty: 9, reason: "冗余翻译腔修饰"),
        PhraseRule(phrase: "从某种意义上说", category: .translationese, replacement: "换句话说", aggressiveReplacement: "说白了", basePenalty: 8, reason: "直译自 In a sense，削弱观点锐度"),
        PhraseRule(phrase: "毫无疑问", category: .translationese, replacement: "基本可以确定", aggressiveReplacement: "", basePenalty: 8, reason: "AI 过度自信口吻（Undoubtedly）"),
        PhraseRule(phrase: "显而易见", category: .translationese, replacement: "摆在眼前", aggressiveReplacement: "", basePenalty: 7, reason: "书面翻译腔高频词"),
        PhraseRule(phrase: "值得一提的是", category: .translationese, replacement: "顺带一提", aggressiveReplacement: "还有一点：", basePenalty: 9, reason: "高频 AI 过渡句式"),

        // 3. 大厂黑话 / 爹味套话
        PhraseRule(phrase: "降维打击", category: .corporateBuzzword, replacement: "直接碾压", aggressiveReplacement: "甩开一大截", basePenalty: 7, reason: "过度消费的互联网热词"),
        PhraseRule(phrase: "心智占领", category: .corporateBuzzword, replacement: "让用户记住", aggressiveReplacement: "让人一想就想到你", basePenalty: 8, reason: "黑话味重，改大白话更有信任感"),
        PhraseRule(phrase: "底层逻辑", category: .corporateBuzzword, replacement: "核心规律", aggressiveReplacement: "真正的原因", basePenalty: 9, reason: "高频爹味商业套话"),
        PhraseRule(phrase: "顶层设计", category: .corporateBuzzword, replacement: "整体规划", aggressiveReplacement: "大方向", basePenalty: 8, reason: "官话/黑话感过强"),
        PhraseRule(phrase: "生态闭环", category: .corporateBuzzword, replacement: "完整体验", aggressiveReplacement: "全套跑通", basePenalty: 9, reason: "PPT 味过重"),
        PhraseRule(phrase: "组合拳", category: .corporateBuzzword, replacement: "一连串动作", aggressiveReplacement: "几步配合", basePenalty: 8, reason: "典型公关稿套话"),
        PhraseRule(phrase: "颗粒度", category: .corporateBuzzword, replacement: "细节程度", aggressiveReplacement: "细到哪一步", basePenalty: 10, reason: "大厂黑话代表词"),
        PhraseRule(phrase: "生态位", category: .corporateBuzzword, replacement: "定位", aggressiveReplacement: "位置", basePenalty: 7, reason: "汇报材料词汇"),
        PhraseRule(phrase: "赋能", category: .corporateBuzzword, replacement: "帮到", aggressiveReplacement: "真正帮上忙", basePenalty: 11, reason: "头号黑话词，用具体动词替代更真实"),
        PhraseRule(phrase: "抓手", category: .corporateBuzzword, replacement: "切入点", aggressiveReplacement: "突破口", basePenalty: 11, reason: "头号汇报黑话，建议直接说具体办法"),
        PhraseRule(phrase: "闭环", category: .corporateBuzzword, replacement: "跑通全程", aggressiveReplacement: "有头有尾", basePenalty: 9, reason: "大厂黑话，缺乏具体画面感"),
        PhraseRule(phrase: "拉通", category: .corporateBuzzword, replacement: "打通", aggressiveReplacement: "串起来", basePenalty: 8, reason: "内部协同黑话"),
        PhraseRule(phrase: "沉淀", category: .corporateBuzzword, replacement: "积累下来", aggressiveReplacement: "留下来", basePenalty: 7, reason: "泛用汇报黑话"),

        // 4. 官腔模板收尾
        PhraseRule(phrase: "希望以上内容对您有所帮助", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 15, reason: "典型聊天机器人标准结尾，必须清除"),
        PhraseRule(phrase: "希望以上回答对你有帮助", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 15, reason: "典型聊天机器人标准结尾，必须清除"),
        PhraseRule(phrase: "希望这对您有所帮助", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 14, reason: "典型聊天机器人客套收尾"),
        PhraseRule(phrase: "如果你还有其他问题", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 13, reason: "聊天机器人客服式收尾，社媒发布应删除"),
        PhraseRule(phrase: "欢迎随时向我提问", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 13, reason: "聊天机器人客服式收尾，社媒发布应删除"),
        PhraseRule(phrase: "让我们一起来看看", category: .patronizingFiller, replacement: "直接看重点", aggressiveReplacement: "", basePenalty: 10, reason: "营销号/AI 常见水词过渡"),
        PhraseRule(phrase: "让我们深入探讨", category: .translationese, replacement: "往下拆一层", aggressiveReplacement: "直接拆核心", basePenalty: 11, reason: "直译自 Let's delve into"),
        PhraseRule(phrase: "接下来我们将", category: .patronizingFiller, replacement: "下面直接看", aggressiveReplacement: "", basePenalty: 9, reason: "汇报/AI 机械预告语"),
        PhraseRule(phrase: "作为大语言模型", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 18, reason: "直接暴露机器人身份"),
        PhraseRule(phrase: "作为一名AI", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 18, reason: "直接暴露机器人身份"),
        PhraseRule(phrase: "作为一个人工智能", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 18, reason: "直接暴露机器人身份"),
        PhraseRule(phrase: "毫无疑问的是", category: .translationese, replacement: "可以肯定", aggressiveReplacement: "", basePenalty: 9, reason: "翻译腔过渡词（Undoubtedly）"),
        PhraseRule(phrase: "毋庸置疑", category: .translationese, replacement: "很明确", aggressiveReplacement: "", basePenalty: 8, reason: "书面 AI 高频强调词"),
        PhraseRule(phrase: "不难发现", category: .translationese, replacement: "其实能看到", aggressiveReplacement: "", basePenalty: 8, reason: "AI 作文高频连接语"),
        PhraseRule(phrase: "总而言之", category: .bureaucraticClosing, replacement: "说白了", aggressiveReplacement: "最后留一句：", basePenalty: 12, reason: "最高频 AI 总结收尾词（In conclusion）"),
        PhraseRule(phrase: "综上所述", category: .bureaucraticClosing, replacement: "落到实处", aggressiveReplacement: "一句话总结：", basePenalty: 12, reason: "论文/AI 官腔总结词"),
        PhraseRule(phrase: "一言以蔽之", category: .bureaucraticClosing, replacement: "说简单点", aggressiveReplacement: "省流：", basePenalty: 9, reason: "书面腔偏重"),
        PhraseRule(phrase: "归根结底", category: .bureaucraticClosing, replacement: "说到底", aggressiveReplacement: "本质上", basePenalty: 7, reason: "偏书面模板转折"),
        PhraseRule(phrase: "由此可见", category: .bureaucraticClosing, replacement: "这么看下来", aggressiveReplacement: "所以", basePenalty: 8, reason: "议论文套话"),
        PhraseRule(phrase: "总的来说", category: .bureaucraticClosing, replacement: "整体看下来", aggressiveReplacement: "", basePenalty: 8, reason: "平庸的总结开场"),
        PhraseRule(phrase: "不容小觑", category: .patronizingFiller, replacement: "不能轻视", aggressiveReplacement: "很关键", basePenalty: 7, reason: "AI 爱用的书面四字成语"),
        PhraseRule(phrase: "至关重要", category: .patronizingFiller, replacement: "非常关键", aggressiveReplacement: "最要紧", basePenalty: 7, reason: "AI 高频泛化强调词（crucial）"),
        PhraseRule(phrase: "不可或缺", category: .patronizingFiller, replacement: "少不了", aggressiveReplacement: "离不开", basePenalty: 7, reason: "AI 高频泛化强调词（indispensable）"),
        PhraseRule(phrase: "全链路", category: .corporateBuzzword, replacement: "全流程", aggressiveReplacement: "从头到尾", basePenalty: 8, reason: "大厂汇报高频黑话"),
        PhraseRule(phrase: "生态体系", category: .corporateBuzzword, replacement: "整套生态", aggressiveReplacement: "配套玩法", basePenalty: 7, reason: "公关稿抽象词"),
        // 5. 英文/双语高频 AI 腔（适配 X / LinkedIn 双语内容）
        PhraseRule(phrase: "in today's fast-paced world", category: .grandioseOpening, replacement: "today", aggressiveReplacement: "", basePenalty: 11, reason: "高频英文 AI 空洞开场"),
        PhraseRule(phrase: "it is worth noting that", category: .translationese, replacement: "notably,", aggressiveReplacement: "", basePenalty: 10, reason: "典型英文 AI 垫话"),
        PhraseRule(phrase: "delve into", category: .translationese, replacement: "dig into", aggressiveReplacement: "look at", basePenalty: 10, reason: "典型 ChatGPT/LLM 高频英文词"),
        PhraseRule(phrase: "game-changer", category: .corporateBuzzword, replacement: "real shift", aggressiveReplacement: "big shift", basePenalty: 8, reason: "过度泛滥的英文 AI 营销词")
    ]

    /// 对文本执行「去 AI 味」量化诊断，输出 0～100 真人自然度评分。
    static func diagnose(_ text: String, extraTabooPhrases: [String] = []) -> DeAIDiagnosisReport {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }

        var hits: [DeAIHit] = []
        var totalPenalty = 0
        var totalHitCount = 0
        var matchedTextMask = trimmed

        // 1. 扫描固定 AI 腔 / 翻译腔 / 爹味套话（英文短语支持大小写不敏感匹配）
        for rule in phraseRules {
            let caseInsensitive = rule.phrase.unicodeScalars.allSatisfy { $0.isASCII }
            let count = countOccurrences(of: rule.phrase, in: matchedTextMask, caseInsensitive: caseInsensitive)
            guard count > 0 else { continue }
            // 重复命中按递减权重扣分，避免单个词把长文直接扣成 0
            let penalty = rule.basePenalty + max(0, count - 1) * max(3, rule.basePenalty / 2)
            totalPenalty += penalty
            totalHitCount += count
            hits.append(DeAIHit(
                category: rule.category,
                matchedPhrase: rule.phrase,
                replacementSuggestion: rule.replacement.isEmpty ? "直接删去，改直入主题" : rule.replacement,
                penaltyPoints: penalty,
                occurrenceCount: count,
                reason: rule.reason
            ))
            // 遮蔽已命中的较长词，防止子词（如「显而易见的是」里的「显而易见」）重复记账
            let maskOptions: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
            matchedTextMask = matchedTextMask.replacingOccurrences(
                of: rule.phrase,
                with: String(repeating: " ", count: rule.phrase.count),
                options: maskOptions
            )
        }

        // 2. 扫描机械排比结构（「不仅…而且…」「一方面…另一方面…」「首先…其次…最后…」）
        var mechanicalPenalty = 0
        let mechanicalPatterns: [(label: String, pattern: String, penalty: Int, suggestion: String, reason: String)] = [
            (
                label: "不仅……而且……",
                pattern: #"不仅[^。！？\n]{1,45}(?:而且|并且|还|更)"#,
                penalty: 11,
                suggestion: "拆成两句短句，或改用「先……更要紧的是……」",
                reason: "AI 最高频机械递进排比（not only... but also...）"
            ),
            (
                label: "一方面……另一方面……",
                pattern: #"一方面[^。！？\n]{1,60}另一方面"#,
                penalty: 10,
                suggestion: "改用具体对照或分段展开，避免端水模板句式",
                reason: "AI 端水式对称结构（On one hand... on the other hand...）"
            ),
            (
                label: "首先……其次……最后……",
                pattern: #"首先[，,：:\s]?[\s\S]{1,160}其次[，,：:\s]?[\s\S]{1,160}(?:最后|再次)"#,
                penalty: 12,
                suggestion: "去掉刻板序号词，直接按重要性或故事顺序展开",
                reason: "典型八股文/AI 三段式机械列举"
            )
        ]

        for item in mechanicalPatterns {
            let count = regexMatchCount(pattern: item.pattern, in: trimmed)
            guard count > 0 else { continue }
            let penalty = item.penalty + max(0, count - 1) * 5
            mechanicalPenalty += penalty
            totalHitCount += count
            hits.append(DeAIHit(
                category: .mechanicalParallelism,
                matchedPhrase: item.label,
                replacementSuggestion: item.suggestion,
                penaltyPoints: penalty,
                occurrenceCount: count,
                reason: item.reason
            ))
        }

        // 3. 扫描用户自定义禁用词
        let builtInSet = Set(phraseRules.map(\.phrase))
        for rawTaboo in extraTabooPhrases {
            let taboo = rawTaboo.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !taboo.isEmpty, !builtInSet.contains(taboo) else { continue }
            let count = countOccurrences(of: taboo, in: trimmed)
            guard count > 0 else { continue }
            let penalty = 8 + max(0, count - 1) * 3
            totalPenalty += penalty
            totalHitCount += count
            hits.append(DeAIHit(
                category: .customTaboo,
                matchedPhrase: taboo,
                replacementSuggestion: "替换或删除该禁用词",
                penaltyPoints: penalty,
                occurrenceCount: count,
                reason: "命中创作者个人语感禁忌词"
            ))
        }

        // 4. 句长单调性检测（长文若几乎每句都等长且偏长，往往缺少人类停顿感）
        let metrics = VoiceFingerprintExtractor.extract(from: [trimmed])
        var monotonyPenalty = 0
        if metrics.totalCharacterCount >= 120 && metrics.averageSentenceLength >= 32 && metrics.sentenceLengthStdDev < 4.5 {
            monotonyPenalty = 8
        }

        let rawScore = 100 - totalPenalty - mechanicalPenalty - monotonyPenalty
        let score = max(0, min(100, rawScore))
        let grade = NaturalnessGrade.from(score: score)

        hits.sort { a, b in
            if a.penaltyPoints != b.penaltyPoints { return a.penaltyPoints > b.penaltyPoints }
            return a.occurrenceCount > b.occurrenceCount
        }

        let summary = buildSummary(score: score, grade: grade, hits: hits, monotonyPenalty: monotonyPenalty)
        let tips = buildActionableTips(hits: hits, monotonyPenalty: monotonyPenalty)

        return DeAIDiagnosisReport(
            naturalnessScore: score,
            grade: grade,
            hits: hits,
            totalHitCount: totalHitCount,
            mechanicalStructurePenalty: mechanicalPenalty,
            rhythmMonotonyPenalty: monotonyPenalty,
            summary: summary,
            actionableTips: tips
        )
    }

    /// 对文本执行一键「去 AI 味」自动净化重写，并返回净化前后自然度对比。
    static func humanize(
        _ text: String,
        profile: CreatorVoiceProfile? = nil,
        options: DeAIHumanizerOptions = .balanced
    ) -> DeAIHumanizeResult {
        let extraTaboos = mergedTaboos(options: options, profile: profile)
        let before = diagnose(text, extraTabooPhrases: extraTaboos)
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return DeAIHumanizeResult(
                originalText: text,
                humanizedText: text,
                beforeReport: before,
                afterReport: before,
                appliedRewrites: []
            )
        }

        var working = trimmed.replacingOccurrences(of: "\r\n", with: "\n")
        var rewrites: [String] = []
        let primaryCatchphrase = (options.applyVoiceProfileHints ? profile?.effectiveCatchphrases.first : nil)

        // Step 0: 清除 HTML 注释/脚注与（在非 Markdown 保留模式下）残余表格管道与 LaTeX 符号
        if !options.preserveMarkdownFormatting {
            let cleanedMarkup = SocialTextSanitizer.cleanMultilineForSocial(working, preserveURLs: true)
            if cleanedMarkup != working {
                working = cleanedMarkup
                rewrites.append("清理残余 Markdown/LaTeX/HTML 标记")
            }
        } else if working.contains("<!--") || working.contains("[^") {
            let strippedComments = SocialTextSanitizer.stripFootnotes(
                working.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
            )
            if strippedComments != working {
                working = strippedComments
                rewrites.append("清除 HTML 注释与残余脚注")
            }
        }

        // Step 1: 拆解机械排比句式（「不仅…而且…」「一方面…另一方面…」「首先…其次…最后…」）
        let (afterParallel, parallelLogs) = breakMechanicalParallelism(working, intensity: options.intensity)
        working = afterParallel
        rewrites.append(contentsOf: parallelLogs)

        // Step 2: 按规则库替换或剔除 AI 腔 / 翻译腔 / 大厂黑话 / 官腔收尾
        for rule in phraseRules {
            let caseInsensitive = rule.phrase.unicodeScalars.allSatisfy { $0.isASCII }
            let searchOptions: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
            guard working.range(of: rule.phrase, options: searchOptions) != nil else { continue }
            // 轻度模式保留部分温和过渡，但依然清除最刺眼的官腔、黑话和翻译腔
            if options.intensity == .gentle && rule.basePenalty < 8 {
                continue
            }

            var replacement: String
            switch options.intensity {
            case .gentle, .balanced:
                replacement = rule.replacement
            case .aggressive:
                replacement = rule.aggressiveReplacement
            }

            // 结合创作者语感口头禅替换「总而言之 / 综上所述」
            if rule.category == .bureaucraticClosing,
               (rule.phrase == "总而言之" || rule.phrase == "综上所述"),
               let catchphrase = primaryCatchphrase,
               !catchphrase.isEmpty {
                replacement = catchphrase
            }

            working = working.replacingOccurrences(of: rule.phrase, with: replacement, options: searchOptions)
            if replacement.isEmpty {
                rewrites.append("移除「\(rule.phrase)」")
            } else {
                rewrites.append("「\(rule.phrase)」→「\(replacement)」")
            }
        }

        // Step 3: 清除额外自定义禁忌词
        let builtInSet = Set(phraseRules.map(\.phrase))
        for taboo in extraTaboos where !taboo.isEmpty && !builtInSet.contains(taboo) {
            if working.contains(taboo) {
                working = working.replacingOccurrences(of: taboo, with: "")
                rewrites.append("清除禁用词「\(taboo)」")
            }
        }

        // Step 4: 清理删词后残留的冗余标点、空行与句首孤立逗号
        working = cleanupPunctuationArtifacts(working)

        // Step 5: 若启用了创作者语感提示且档案偏好高呼吸感，适度切分过长段落
        if options.applyVoiceProfileHints,
           let profile,
           profile.metrics.paragraphBreathScore >= 68,
           working.count >= 110 {
            let breathed = applyBreathParagraphing(working, maxCharsPerParagraph: 88)
            if breathed != working {
                working = breathed
                rewrites.append("按「\(profile.name)」呼吸节奏拆分长段落")
            }
        }

        let after = diagnose(working, extraTabooPhrases: extraTaboos)
        return DeAIHumanizeResult(
            originalText: text,
            humanizedText: working,
            beforeReport: before,
            afterReport: after,
            appliedRewrites: rewrites
        )
    }

    // MARK: - 内部净化辅助

    private static func mergedTaboos(
        options: DeAIHumanizerOptions,
        profile: CreatorVoiceProfile?
    ) -> [String] {
        var list = options.extraTabooPhrases
        if options.applyVoiceProfileHints, let profile {
            list.append(contentsOf: profile.avoidPhrases)
        }
        var seen = Set<String>()
        return list.compactMap { raw in
            let s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !s.isEmpty, seen.insert(s).inserted else { return nil }
            return s
        }
    }

    private static func breakMechanicalParallelism(
        _ input: String,
        intensity: DeAIHumanizerOptions.Intensity
    ) -> (String, [String]) {
        var text = input
        var logs: [String] = []

        // A. 不仅A，而且/并且/还B → A，更关键的是B（或拆两句）
        if let regex = try? NSRegularExpression(pattern: #"不仅([^。！？\n，,]{1,36})[，,]?\s*(?:而且|并且|更是|更|还)([^。！？\n]{1,60})"#) {
            let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
            let matches = regex.matches(in: text, range: fullRange)
            if !matches.isEmpty {
                let template = intensity == .aggressive ? "$1。更重要的是，$2" : "$1，同时$2"
                text = regex.stringByReplacingMatches(in: text, range: fullRange, withTemplate: template)
                logs.append("拆解「不仅……而且……」机械排比 ×\(matches.count)")
            }
        }

        // B. 一方面A，另一方面B → 一边是A；另一边B
        if let regex = try? NSRegularExpression(pattern: #"一方面[，,]?\s*([^。！？\n]{1,60})[，,；;]?\s*另一方面[，,]?\s*"#) {
            let fullRange = NSRange(text.startIndex..<text.endIndex, in: text)
            let matches = regex.matches(in: text, range: fullRange)
            if !matches.isEmpty {
                text = regex.stringByReplacingMatches(in: text, range: fullRange, withTemplate: "$1；反过来，")
                logs.append("破除「一方面……另一方面……」端水模板 ×\(matches.count)")
            }
        }

        // C. 首先…其次…最后… → 去掉刻板三段式标签
        if regexMatchCount(pattern: #"首先[，,：:\s]?[\s\S]{1,160}其次[，,：:\s]?[\s\S]{1,160}(?:最后|再次)"#, in: text) > 0 {
            text = replaceRegex(pattern: #"(?:^|(?<=[\n。！？]))\s*首先[，,：:]\s*"#, in: text, with: "先看第一点：")
            text = replaceRegex(pattern: #"(?:^|(?<=[\n。！？；;]))\s*其次[，,：:]\s*"#, in: text, with: "再往下看，")
            text = replaceRegex(pattern: #"(?:^|(?<=[\n。！？；;]))\s*(?:最后|再次)[，,：:]\s*"#, in: text, with: "最容易被忽略的是，")
            logs.append("改写「首先/其次/最后」刻板列举为口语递进")
        }

        return (text, logs)
    }

    private static func cleanupPunctuationArtifacts(_ input: String) -> String {
        var s = input
        // 清理行首或句号后紧跟的孤立逗号/顿号
        s = replaceRegex(pattern: #"(?m)^[ \t]*[，,、；;：:]+\s*"#, in: s, with: "")
        s = replaceRegex(pattern: #"([。！？!?])[，,、；;]+"#, in: s, with: "$1")
        // 合并连续重复标点
        s = replaceRegex(pattern: #"[，,]{2,}"#, in: s, with: "，")
        s = replaceRegex(pattern: #"[。]{2,}"#, in: s, with: "。")
        // 清理多余空行（最多保留单空行）
        s = replaceRegex(pattern: #"\n{3,}"#, in: s, with: "\n\n")
        // 清理行内多余空格
        s = replaceRegex(pattern: #"[ \t]{2,}"#, in: s, with: " ")
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func applyBreathParagraphing(_ text: String, maxCharsPerParagraph: Int) -> String {
        let blocks = text.components(separatedBy: "\n\n")
        var result: [String] = []
        for block in blocks {
            let trimmed = block.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            // 跳过代码块、Markdown 列表与标题，保护结构
            if trimmed.hasPrefix("```") || trimmed.hasPrefix("#") || trimmed.hasPrefix("- ") || trimmed.hasPrefix("1.") || trimmed.count <= maxCharsPerParagraph {
                result.append(trimmed)
                continue
            }
            var chunks: [String] = []
            var buffer = ""
            for ch in trimmed {
                buffer.append(ch)
                if (ch == "。" || ch == "！" || ch == "？" || ch == "!" || ch == "?") && buffer.count >= maxCharsPerParagraph / 2 {
                    chunks.append(buffer.trimmingCharacters(in: .whitespaces))
                    buffer = ""
                }
            }
            let tail = buffer.trimmingCharacters(in: .whitespaces)
            if !tail.isEmpty {
                if let last = chunks.last, tail.count < 16 {
                    chunks[chunks.count - 1] = last + tail
                } else {
                    chunks.append(tail)
                }
            }
            result.append(chunks.joined(separator: "\n\n"))
        }
        return result.joined(separator: "\n\n")
    }

    private static func buildSummary(
        score: Int,
        grade: NaturalnessGrade,
        hits: [DeAIHit],
        monotonyPenalty: Int
    ) -> String {
        if hits.isEmpty && monotonyPenalty == 0 {
            return "真人自然度 \(score)/100（\(grade.displayName)）· 未检出常见 AI 腔或模板套话"
        }
        let topPhrases = hits.prefix(3).map { "「\($0.matchedPhrase)」" }.joined(separator: "、")
        let extra = monotonyPenalty > 0 ? "，且句长偏单调" : ""
        return "真人自然度 \(score)/100（\(grade.displayName)）· 检出 \(hits.count) 类 AI 腔（\(topPhrases)）\(extra)"
    }

    private static func buildActionableTips(hits: [DeAIHit], monotonyPenalty: Int) -> [String] {
        var tips: [String] = []
        let categories = Set(hits.map(\.category))
        if categories.contains(.grandioseOpening) {
            tips.append("删掉宏大背景铺垫，第一句直接抛结论、反问或真实细节")
        }
        if categories.contains(.corporateBuzzword) {
            tips.append("把「赋能/抓手/闭环/颗粒度」等黑话换成具体动词和结果数字")
        }
        if categories.contains(.translationese) || categories.contains(.bureaucraticClosing) {
            tips.append("替换「值得注意的是/总而言之」等翻译腔与官腔收尾，改用口语衔接")
        }
        if categories.contains(.mechanicalParallelism) {
            tips.append("打破「不仅…而且… / 首先…其次…最后…」机械对称，加入长短句交替")
        }
        if monotonyPenalty > 0 {
            tips.append("穿插 1～2 句 10 字以内短句，拉开句长起伏与阅读呼吸感")
        }
        return tips
    }

    private static func countOccurrences(of needle: String, in haystack: String, caseInsensitive: Bool = false) -> Int {
        guard !needle.isEmpty, !haystack.isEmpty else { return 0 }
        let options: String.CompareOptions = caseInsensitive ? [.caseInsensitive] : []
        var count = 0
        var range = haystack.startIndex..<haystack.endIndex
        while let found = haystack.range(of: needle, options: options, range: range) {
            count += 1
            range = found.upperBound..<haystack.endIndex
        }
        return count
    }

    private static func regexMatchCount(pattern: String, in text: String) -> Int {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return 0 }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.numberOfMatches(in: text, range: range)
    }

    private static func replaceRegex(pattern: String, in text: String, with template: String) -> String {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return text }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.stringByReplacingMatches(in: text, range: range, withTemplate: template)
    }
}


// MARK: - 六大社媒平台体裁定义

/// 一稿六改覆盖的 6 大主流社媒平台频道。
enum SocialPlatformChannel: String, Codable, CaseIterable, Identifiable, Sendable {
    case xiaohongshu
    case xThread
    case zhihu
    case wechatOfficial
    case linkedIn
    case bilibiliScript

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .xiaohongshu:    return "小红书图文"
        case .xThread:        return "X 短评串"
        case .zhihu:          return "知乎深答"
        case .wechatOfficial: return "公众号长文"
        case .linkedIn:       return "LinkedIn 洞见"
        case .bilibiliScript: return "B站口播稿"
        }
    }

    var shortName: String {
        switch self {
        case .xiaohongshu:    return "小红书"
        case .xThread:        return "X 短评"
        case .zhihu:          return "知乎"
        case .wechatOfficial: return "公众号"
        case .linkedIn:       return "LinkedIn"
        case .bilibiliScript: return "B站口播"
        }
    }

    var systemSymbol: String {
        switch self {
        case .xiaohongshu:    return "sparkles"
        case .xThread:        return "bubble.left.and.text.bubble.right"
        case .zhihu:          return "lightbulb.max"
        case .wechatOfficial: return "doc.richtext"
        case .linkedIn:       return "briefcase"
        case .bilibiliScript: return "play.rectangle"
        }
    }

    var targetLengthHint: String {
        switch self {
        case .xiaohongshu:    return "300～800 字 · 短段高呼吸"
        case .xThread:        return "3～5 条 Thread · 高密短句"
        case .zhihu:          return "800～2000 字 · 结论先行"
        case .wechatOfficial: return "1200～2500 字 · 小标题深读"
        case .linkedIn:       return "400～1000 字 · 专业洞见"
        case .bilibiliScript: return "600～1500 字 · 含画面口播提示"
        }
    }

    var nativeStyleSpec: String {
        switch self {
        case .xiaohongshu:
            return "原生小红书图文：第一行抓眼球情绪/痛点标题，正文短段落+空行强呼吸感，要点用序号或小锚点，结尾带自然互动提问和 3～5 个精准 #标签。"
        case .xThread:
            return "原生 X/Twitter 短评串：1/N 必须一句话暴论或反常识 Hook，后续每条控制在 140～240 字内、直击一个核心证据，末条用一句话金句收尾。"
        case .zhihu:
            return "原生知乎深度回答：开篇先亮明核心判断（拒绝废话铺垫），中间按 2～3 层结构拆解事实与反常识机制，结尾冷静收敛，不堆砌花哨 Emoji。"
        case .wechatOfficial:
            return "原生微信公众号长文：吸睛但不标题党的主标题 + 场景共鸣导语 + 清晰小标题分段 + 1 处金句引用块（> 引用）+ 温和引导转发/在看。"
        case .linkedIn:
            return "原生 LinkedIn 职场洞见：克制专业、从一线实战/观察切入，提炼 3 条可执行洞察，结尾抛一个开放式行业讨论问题并附 3 个专业标签。"
        case .bilibiliScript:
            return "原生 B站口播逐字稿：前 3 秒黄金悬念 Hook，穿插 [画面/字幕/节奏] 口播提示，全程像面对镜头聊天，有反转与梗，结尾自然引导弹幕与三连。"
        }
    }

    var defaultHashtags: [String] {
        switch self {
        case .xiaohongshu:    return ["#干货分享", "#效率提升", "#真实体验", "#思路打开"]
        case .xThread:        return ["#BuildInPublic", "#AI洞察"]
        case .zhihu:          return ["#深度思考", "#行业观察"]
        case .wechatOfficial: return ["#深度复盘", "#长期主义"]
        case .linkedIn:       return ["#ProductStrategy", "#Leadership", "#TechInsights"]
        case .bilibiliScript: return ["#硬核科普", "#涨知识", "#干货"]
        }
    }
}

/// 单平台改写草稿模型。
struct PlatformRewriteDraft: Identifiable, Codable, Equatable, Sendable {
    var id: SocialPlatformChannel { platform }
    var platform: SocialPlatformChannel
    var title: String
    var body: String
    var hashtags: [String]
    var naturalnessReport: DeAIDiagnosisReport
    var characterCount: Int
    var usedLLMEngine: Bool
    var customTweakNote: String?
    var updatedAt: Date

    init(
        platform: SocialPlatformChannel,
        title: String,
        body: String,
        hashtags: [String] = [],
        naturalnessReport: DeAIDiagnosisReport,
        usedLLMEngine: Bool,
        customTweakNote: String? = nil,
        updatedAt: Date = Date()
    ) {
        self.platform = platform
        self.title = title
        self.body = body
        self.hashtags = hashtags
        self.naturalnessReport = naturalnessReport
        self.usedLLMEngine = usedLLMEngine
        self.customTweakNote = customTweakNote
        self.updatedAt = updatedAt
        let combinedLength = title.count + body.count + hashtags.joined(separator: " ").count
        self.characterCount = combinedLength
    }

    /// 完整可直接粘贴发布的文本（含标题、正文与标签）。
    var fullShareableText: String {
        var parts: [String] = []
        let cleanTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if !cleanTitle.isEmpty && !cleanBody.hasPrefix(cleanTitle) {
            parts.append(cleanTitle)
        }
        if !cleanBody.isEmpty {
            parts.append(cleanBody)
        }
        if !hashtags.isEmpty {
            let tagLine = hashtags.joined(separator: " ")
            if !cleanBody.contains(tagLine) {
                parts.append(tagLine)
            }
        }
        return parts.joined(separator: "\n\n")
    }
}

/// 并发矩阵流式改写进度事件。
struct MatrixStreamUpdate: Sendable {
    var platform: SocialPlatformChannel
    var accumulatedText: String
    var isCompleted: Bool
    var draft: PlatformRewriteDraft?
    var errorMessage: String?
}

// MARK: - LLM 执行器抽象（支持实时流式模型 + 测试注入 + 无模型兜底）

/// 社媒改写底层流式 LLM 执行器协议。
protocol SocialRewriteLLMExecutor: Sendable {
    func streamRewrite(
        systemPrompt: String,
        userPrompt: String,
        platform: SocialPlatformChannel
    ) -> AsyncThrowingStream<String, Error>
}

/// 基于 Kown 现有 `ProviderConfig` + `ProviderRegistry` 的真实流式改写执行器。
struct ProviderLLMRewriteExecutor: SocialRewriteLLMExecutor {
    let config: ProviderConfig
    let apiKey: String

    func streamRewrite(
        systemPrompt: String,
        userPrompt: String,
        platform: SocialPlatformChannel
    ) -> AsyncThrowingStream<String, Error> {
        let client = ProviderRegistry.client(for: config.kind)
        var options = ChatOptions.default
        options.systemPrompt = systemPrompt
        options.temperature = 0.72
        let frozenOptions = options
        let providerConfig = config
        let key = apiKey

        return AsyncThrowingStream { continuation in
            let task = Task {
                do {
                    for try await chunk in client.stream(
                        prompt: userPrompt,
                        options: frozenOptions,
                        config: providerConfig,
                        apiKey: key
                    ) {
                        if case .text(let delta) = chunk, !delta.isEmpty {
                            continuation.yield(delta)
                        }
                    }
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }
            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// 从当前已启用的 providers 中选取首个可用线路（优先有密钥或本地免密线路）；无可用线路时返回 nil 自动走离线结构化兜底。
    @MainActor
    static func makeAvailable(from providers: [ProviderConfig]) -> ProviderLLMRewriteExecutor? {
        for provider in providers where provider.enabled {
            if PIIRedactor.isLocalProvider(provider) {
                return ProviderLLMRewriteExecutor(config: provider, apiKey: "")
            }
            if let key = try? KeychainStore.load(id: provider.id),
               !key.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return ProviderLLMRewriteExecutor(config: provider, apiKey: key)
            }
        }
        return nil
    }
}

// MARK: - 一稿六改并发矩阵引擎

/// 个人 IP 语感驱动的一稿六改并发流式改写引擎。
///
/// 结合 `CreatorVoiceProfile` 语感指纹与 `DeAIHumanizer` 去 AI 味约束，
/// 将任意源文本并发改写为小红书 / X 短评 / 知乎深答 / 公众号 / LinkedIn / B站口播 6 大平台原生体裁；
/// 当用户未配置可用 LLM 或网络不可达时，自动切换为高质量离线结构化体裁转换器兜底。
struct SocialCrossPlatformRewriter: Sendable {
    /// 离线兜底流式切片间隔（默认 0 纳秒，保证单元测试零等待；UI 可按需设轻微流式节奏）。
    var fallbackChunkDelayNanoseconds: UInt64

    init(fallbackChunkDelayNanoseconds: UInt64 = 0) {
        self.fallbackChunkDelayNanoseconds = fallbackChunkDelayNanoseconds
    }

    // MARK: - Prompt 构造

    /// 为指定平台构造融合「创作者语感指纹 + 去 AI 味铁律 + 原生体裁规范」的系统提示词。
    func buildSystemPrompt(
        for platform: SocialPlatformChannel,
        profile: CreatorVoiceProfile,
        deAIOptions: DeAIHumanizerOptions = .balanced,
        customTweak: String? = nil
    ) -> String {
        var sections: [String] = [
            "你是一位精通中文与双语社媒增长的顶级内容主编，擅长 1:1 复刻指定创作者的真实语感，并将原始草稿彻底重构为平台原生爆款。",
            profile.stylePromptBlock,
            "【目标平台体裁规范：\(platform.displayName)】\n- \(platform.nativeStyleSpec)\n- 建议篇幅：\(platform.targetLengthHint)",
            """
            【去 AI 味硬性铁律（\(deAIOptions.intensity.displayName)）】
            - 严禁使用：总而言之、综上所述、值得注意的是、需要指出的是、不可否认的是、在当今时代、随着科技的飞速发展、赋能、抓手、闭环、颗粒度、组合拳、希望以上内容对您有所帮助。
            - 严禁使用「不仅……而且……」「一方面……另一方面……」「首先……其次……最后……」等机械对称排比。
            - 保持人类说话的呼吸感与长短句起伏，首行直接出标题或强 Hook，不要输出多余寒暄或解释。
            """
        ]

        if let tweak = customTweak?.trimmingCharacters(in: .whitespacesAndNewlines), !tweak.isEmpty {
            sections.append("【本平台单次微调要求】\n- \(tweak)")
        }
        return sections.joined(separator: "\n\n")
    }

    /// 构造单平台改写用户提示词。
    func buildUserPrompt(
        sourceText: String,
        platform: SocialPlatformChannel,
        customTweak: String? = nil
    ) -> String {
        let trimmed = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        var prompt = """
        请将以下原始素材改写为【\(platform.displayName)】可直接发布的成稿。
        严格忠于原始核心信息，不要编造未提及的数据；直接输出成稿正文（第一行为标题或开场 Hook，末尾可附精准 #标签）：

        ---
        \(trimmed)
        ---
        """
        if let tweak = customTweak?.trimmingCharacters(in: .whitespacesAndNewlines), !tweak.isEmpty {
            prompt += "\n\n额外微调指令：\(tweak)"
        }
        return prompt
    }

    // MARK: - 单平台与六平台并发流式改写

    /// 对单个平台执行流式改写（优先真实模型，失败或无模型时自动无缝降级为结构化体裁转换）。
    func rewriteSinglePlatform(
        sourceText: String,
        platform: SocialPlatformChannel,
        profile: CreatorVoiceProfile,
        deAIOptions: DeAIHumanizerOptions = .balanced,
        customTweak: String? = nil,
        executor: SocialRewriteLLMExecutor? = nil,
        onUpdate: (@Sendable (MatrixStreamUpdate) async -> Void)? = nil
    ) async -> PlatformRewriteDraft {
        let cleanSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSource.isEmpty else {
            let emptyDraft = PlatformRewriteDraft(
                platform: platform,
                title: "\(platform.shortName)待生成",
                body: "请先输入源文本或从当前对话一键载入内容。",
                hashtags: [],
                naturalnessReport: .empty,
                usedLLMEngine: false,
                customTweakNote: customTweak
            )
            await onUpdate?(MatrixStreamUpdate(
                platform: platform,
                accumulatedText: emptyDraft.fullShareableText,
                isCompleted: true,
                draft: emptyDraft,
                errorMessage: nil
            ))
            return emptyDraft
        }

        // 1. 尝试实时 LLM 流式改写
        if let executor {
            let systemPrompt = buildSystemPrompt(
                for: platform,
                profile: profile,
                deAIOptions: deAIOptions,
                customTweak: customTweak
            )
            let userPrompt = buildUserPrompt(
                sourceText: cleanSource,
                platform: platform,
                customTweak: customTweak
            )
            var buffer = ""
            do {
                for try await delta in executor.streamRewrite(
                    systemPrompt: systemPrompt,
                    userPrompt: userPrompt,
                    platform: platform
                ) {
                    if Task.isCancelled { break }
                    buffer += delta
                    await onUpdate?(MatrixStreamUpdate(
                        platform: platform,
                        accumulatedText: buffer,
                        isCompleted: false,
                        draft: nil,
                        errorMessage: nil
                    ))
                }
                let trimmedLLM = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmedLLM.isEmpty {
                    let finalDraft = finalizeDraft(
                        rawText: trimmedLLM,
                        platform: platform,
                        profile: profile,
                        deAIOptions: deAIOptions,
                        usedLLMEngine: true,
                        customTweak: customTweak
                    )
                    await onUpdate?(MatrixStreamUpdate(
                        platform: platform,
                        accumulatedText: finalDraft.fullShareableText,
                        isCompleted: true,
                        draft: finalDraft,
                        errorMessage: nil
                    ))
                    return finalDraft
                }
            } catch {
                // 静默降级至高质量离线结构化改写兜底，保障单平台不留空白
            }
        }

        // 2. 无模型 / 离线 / 模型异常时走高质量结构化体裁转换兜底
        let fallbackDraft = StructuredFallbackMatrixAdapter.convert(
            sourceText: cleanSource,
            platform: platform,
            profile: profile,
            deAIOptions: deAIOptions,
            customTweak: customTweak
        )

        let fullText = fallbackDraft.fullShareableText
        if let onUpdate {
            let segments = splitForStreamingPreview(fullText)
            var acc = ""
            for (index, segment) in segments.enumerated() {
                if Task.isCancelled { break }
                acc += segment
                let isLast = (index == segments.count - 1)
                await onUpdate(MatrixStreamUpdate(
                    platform: platform,
                    accumulatedText: acc,
                    isCompleted: isLast,
                    draft: isLast ? fallbackDraft : nil,
                    errorMessage: nil
                ))
                if !isLast && fallbackChunkDelayNanoseconds > 0 {
                    try? await Task.sleep(nanoseconds: fallbackChunkDelayNanoseconds)
                }
            }
        }
        return fallbackDraft
    }

    /// 并发一稿六改：同时启动所有目标平台流式改写并实时回传更新。
    func rewriteAllPlatforms(
        sourceText: String,
        profile: CreatorVoiceProfile,
        platforms: [SocialPlatformChannel] = SocialPlatformChannel.allCases,
        deAIOptions: DeAIHumanizerOptions = .balanced,
        customTweaks: [SocialPlatformChannel: String] = [:],
        executor: SocialRewriteLLMExecutor? = nil,
        onUpdate: (@Sendable (MatrixStreamUpdate) async -> Void)? = nil
    ) async -> [SocialPlatformChannel: PlatformRewriteDraft] {
        var results: [SocialPlatformChannel: PlatformRewriteDraft] = [:]
        await withTaskGroup(of: (SocialPlatformChannel, PlatformRewriteDraft).self) { group in
            for platform in platforms {
                let tweak = customTweaks[platform]
                group.addTask {
                    let draft = await self.rewriteSinglePlatform(
                        sourceText: sourceText,
                        platform: platform,
                        profile: profile,
                        deAIOptions: deAIOptions,
                        customTweak: tweak,
                        executor: executor,
                        onUpdate: onUpdate
                    )
                    return (platform, draft)
                }
            }
            for await (platform, draft) in group {
                results[platform] = draft
            }
        }
        return results
    }

    // MARK: - 会话提取与 SafeShare 脱敏复制

    /// 从当前 Kown 会话一键提取最新一轮最具代表性的回答作为改写源文本。
    static func extractLatestSourceText(from conversation: Conversation?) -> String? {
        guard let conversation else { return nil }
        for turn in conversation.turns.reversed() {
            if let chair = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !chair.isEmpty {
                return chair
            }
            if let summary = turn.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
                return summary
            }
            for pid in turn.panelOrder {
                if let resp = turn.responses[pid]?.trimmingCharacters(in: .whitespacesAndNewlines), !resp.isEmpty {
                    return resp
                }
            }
            if let anyResp = turn.responses.values
                .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
                .first(where: { !$0.isEmpty }) {
                return anyResp
            }
        }
        return nil
    }

    /// 使用 Kown 的 `ExportSanitizer` 执行 SafeShare 脱敏复制载荷准备。
    static func safeShareCopyPayload(
        for draft: PlatformRewriteDraft,
        sanitizePII: Bool = ExportSanitizer.isDefaultEnabled
    ) -> ExportSanitizationResult {
        let options = sanitizePII ? ExportSanitizer.defaultOptions : .disabled
        return ExportSanitizer.sanitize(draft.fullShareableText, options: options)
    }

    // MARK: - 内部后处理

    private func finalizeDraft(
        rawText: String,
        platform: SocialPlatformChannel,
        profile: CreatorVoiceProfile,
        deAIOptions: DeAIHumanizerOptions,
        usedLLMEngine: Bool,
        customTweak: String?
    ) -> PlatformRewriteDraft {
        let extraTaboos = deAIOptions.extraTabooPhrases + profile.avoidPhrases
        let initialReport = DeAIHumanizer.diagnose(rawText, extraTabooPhrases: extraTaboos)

        // 若模型输出仍带明显 AI 腔，自动追加一轮规则净化
        let polishedText: String
        let finalReport: DeAIDiagnosisReport
        if initialReport.naturalnessScore < 76 {
            let cleaned = DeAIHumanizer.humanize(rawText, profile: profile, options: deAIOptions)
            polishedText = cleaned.humanizedText
            finalReport = cleaned.afterReport
        } else {
            polishedText = rawText
            finalReport = initialReport
        }

        let (title, body, tags) = parseStructuredOutput(polishedText, fallbackTags: platform.defaultHashtags)
        return PlatformRewriteDraft(
            platform: platform,
            title: title,
            body: body,
            hashtags: tags,
            naturalnessReport: finalReport,
            usedLLMEngine: usedLLMEngine,
            customTweakNote: customTweak
        )
    }

    private func parseStructuredOutput(
        _ text: String,
        fallbackTags: [String]
    ) -> (title: String, body: String, hashtags: [String]) {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespaces) }

        let extractedTags = extractHashtags(from: text)
        let title = lines.first(where: { !$0.isEmpty })?
            .replacingOccurrences(of: #"^#+\s*"#, with: "", options: .regularExpression)
            ?? ""

        let bodyLines: [String]
        if let firstNonEmptyIdx = lines.firstIndex(where: { !$0.isEmpty }) {
            bodyLines = Array(lines.dropFirst(firstNonEmptyIdx + 1))
        } else {
            bodyLines = lines
        }
        let body = bodyLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        let finalBody = body.isEmpty ? text : body
        let finalTags = extractedTags.isEmpty ? fallbackTags : extractedTags
        return (title, finalBody, finalTags)
    }

    private func extractHashtags(from text: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"#[\p{Han}A-Za-z0-9_]{2,20}"#) else {
            return []
        }
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        var seen = Set<String>()
        var tags: [String] = []
        for match in regex.matches(in: text, range: range) {
            if let r = Range(match.range, in: text) {
                let tag = String(text[r])
                if seen.insert(tag).inserted {
                    tags.append(tag)
                }
            }
        }
        return Array(tags.prefix(5))
    }

    private func splitForStreamingPreview(_ text: String) -> [String] {
        guard text.count > 48 else { return [text] }
        let blocks = text.components(separatedBy: "\n\n")
        if blocks.count >= 2 {
            return blocks.enumerated().map { idx, block in
                idx == blocks.count - 1 ? block : block + "\n\n"
            }
        }
        let mid = text.index(text.startIndex, offsetBy: text.count / 2)
        return [String(text[..<mid]), String(text[mid...])]
    }
}

// MARK: - 离线高质量结构化体裁转换器（无模型兜底）

private enum StructuredFallbackMatrixAdapter: Sendable {

    static func convert(
        sourceText: String,
        platform: SocialPlatformChannel,
        profile: CreatorVoiceProfile,
        deAIOptions: DeAIHumanizerOptions,
        customTweak: String?
    ) -> PlatformRewriteDraft {
        // 先跑一遍去 AI 味净化，确保兜底成稿天然干净
        let humanized = DeAIHumanizer.humanize(sourceText, profile: profile, options: deAIOptions)
        let cleanText = humanized.humanizedText
        let points = extractCorePoints(from: cleanText)
        let headline = buildHeadline(from: points, fallback: cleanText)
        let catchphrase = profile.effectiveCatchphrases.first ?? defaultCatchphrase(for: profile.metrics.dominantPerspective)
        let secondaryCatch = profile.effectiveCatchphrases.dropFirst().first ?? "关键一点"
        let emoji = pickEmoji(for: profile, platform: platform)
        let tweak = customTweak?.trimmingCharacters(in: .whitespacesAndNewlines)
        let preferConcise = tweak?.contains("短") == true || tweak?.contains("精简") == true || tweak?.contains("省流") == true
        let preferSharper = tweak?.contains("犀利") == true || tweak?.contains("反转") == true || tweak?.contains("毒舌") == true

        let selectedPoints = preferConcise ? Array(points.prefix(3)) : points

        let (title, body, tags): (String, String, [String])
        switch platform {
        case .xiaohongshu:
            (title, body, tags) = renderXiaohongshu(
                headline: headline,
                points: selectedPoints,
                profile: profile,
                catchphrase: catchphrase,
                emoji: emoji,
                sharper: preferSharper,
                tweak: tweak
            )
        case .xThread:
            (title, body, tags) = renderXThread(
                headline: headline,
                points: selectedPoints,
                catchphrase: catchphrase,
                sharper: preferSharper,
                tweak: tweak
            )
        case .zhihu:
            (title, body, tags) = renderZhihu(
                headline: headline,
                points: selectedPoints,
                profile: profile,
                catchphrase: catchphrase,
                secondaryCatch: secondaryCatch,
                tweak: tweak
            )
        case .wechatOfficial:
            (title, body, tags) = renderWechatOfficial(
                headline: headline,
                points: selectedPoints,
                profile: profile,
                catchphrase: catchphrase,
                secondaryCatch: secondaryCatch,
                tweak: tweak
            )
        case .linkedIn:
            (title, body, tags) = renderLinkedIn(
                headline: headline,
                points: selectedPoints,
                profile: profile,
                tweak: tweak
            )
        case .bilibiliScript:
            (title, body, tags) = renderBilibiliScript(
                headline: headline,
                points: selectedPoints,
                profile: profile,
                catchphrase: catchphrase,
                sharper: preferSharper,
                tweak: tweak
            )
        }

        let combined = ([title, body, tags.joined(separator: " ")]
            .filter { !$0.isEmpty })
            .joined(separator: "\n\n")
        let report = DeAIHumanizer.diagnose(
            combined,
            extraTabooPhrases: deAIOptions.extraTabooPhrases + profile.avoidPhrases
        )

        return PlatformRewriteDraft(
            platform: platform,
            title: title,
            body: body,
            hashtags: tags,
            naturalnessReport: report,
            usedLLMEngine: false,
            customTweakNote: tweak
        )
    }

    // MARK: - 6 大平台原生结构渲染

    private static func renderXiaohongshu(
        headline: String,
        points: [String],
        profile: CreatorVoiceProfile,
        catchphrase: String,
        emoji: String,
        sharper: Bool,
        tweak: String?
    ) -> (String, String, [String]) {
        let prefix = emoji.isEmpty ? "" : "\(emoji) "
        let title = sharper
            ? "\(prefix)别再踩坑了！关于「\(headline)」的大实话"
            : "\(prefix)\(catchphrase)：\(headline)（建议收藏）"

        let opener = profile.metrics.dominantPerspective == .secondPersonDirect
            ? "姐妹们/朋友们，今天把这件事一次性聊透，帮你少走弯路👇"
            : "\(catchphrase)，我把最核心的结论直接摊开聊，不绕弯子。"

        let bullets = points.prefix(4).enumerated().map { idx, pt -> String in
            let marker = emoji.isEmpty ? "\(idx + 1)." : "\(idx + 1)️⃣"
            return "\(marker) \(pt)"
        }.joined(separator: "\n\n")

        var closing = "你平时遇到类似情况是怎么处理的？评论区聊聊，我挨个回复～"
        if let tweak, !tweak.isEmpty {
            closing = "（按「\(tweak)」微调）\(closing)"
        }

        let body = [opener, bullets, closing].filter { !$0.isEmpty }.joined(separator: "\n\n")
        return (title, body, SocialPlatformChannel.xiaohongshu.defaultHashtags)
    }

    private static func renderXThread(
        headline: String,
        points: [String],
        catchphrase: String,
        sharper: Bool,
        tweak: String?
    ) -> (String, String, [String]) {
        let coreItems = Array(points.prefix(3))
        let total = max(3, coreItems.count + 2)
        let title = sharper
            ? "1/\(total) 反常识结论：\(headline) — 多数人一开始就看反了。🧵"
            : "1/\(total) \(catchphrase)，聊透「\(headline)」，省流版拆解。🧵"

        var tweets: [String] = []
        for (idx, pt) in coreItems.enumerated() {
            let shortened = trimToConciseSentence(pt, maxChars: 120)
            tweets.append("\(idx + 2)/\(total) \(shortened)")
        }
        let closingLead = tweak.map { "[\($0)] " } ?? ""
        tweets.append("\(total)/\(total) \(closingLead)一句话带走：别看热闹，盯住真正能落地的动作。觉得有用欢迎转给正在纠结的人。")

        return (title, tweets.joined(separator: "\n\n"), SocialPlatformChannel.xThread.defaultHashtags)
    }

    private static func renderZhihu(
        headline: String,
        points: [String],
        profile: CreatorVoiceProfile,
        catchphrase: String,
        secondaryCatch: String,
        tweak: String?
    ) -> (String, String, [String]) {
        let title = "先给结论：\(headline)"
        let lead = points.first ?? headline
        let rest = Array(points.dropFirst().prefix(3))

        var blocks: [String] = [
            "直接说核心判断：\(lead)",
            "\(catchphrase)，很多人容易把表象当成原因。把这件事拆成几个关键层面来看，逻辑马上就清楚了："
        ]

        if !rest.isEmpty {
            for (idx, pt) in rest.enumerated() {
                blocks.append("**\(idx + 1). 拆解视角 \(idx + 1)**\n\(pt)")
            }
        }

        let closingNote: String
        if let tweak, !tweak.isEmpty {
            closingNote = "\(secondaryCatch)，如果顺着「\(tweak)」再往前推一步，你会发现真正决定长期结果的，是执行细节而不是口号。"
        } else {
            closingNote = "\(secondaryCatch)，回到真实场景做取舍，比空谈概念管用得多。以上仅代表\(profile.name)视角的一线复盘，欢迎理性补充。"
        }
        blocks.append(closingNote)

        return (title, blocks.joined(separator: "\n\n"), SocialPlatformChannel.zhihu.defaultHashtags)
    }

    private static func renderWechatOfficial(
        headline: String,
        points: [String],
        profile: CreatorVoiceProfile,
        catchphrase: String,
        secondaryCatch: String,
        tweak: String?
    ) -> (String, String, [String]) {
        let title = "深度复盘｜\(headline)"
        let intro = "\(catchphrase)，最近围绕这件事的讨论很多，但真正讲到点子上的并不多。今天我试着从「\(profile.name)」的观察角度，把背后的脉络一次理顺。"

        let sectionTitles = ["01 真正的核心，往往藏在细节里", "02 换个视角看清取舍", "03 下一步可以直接落地的动作"]
        var sections: [String] = [intro]
        for (idx, pt) in points.prefix(3).enumerated() {
            let heading = idx < sectionTitles.count ? sectionTitles[idx] : "0\(idx + 1) 关键观察"
            sections.append("## \(heading)\n\n\(pt)")
        }

        let quoteSource = points.last ?? headline
        sections.append("> 金句摘录：\(trimToConciseSentence(quoteSource, maxChars: 64))")

        let tail = tweak.map { "（编者按：本稿已按「\($0)」角度精修）" } ?? ""
        sections.append("\(secondaryCatch)，好观点值得反复对照自己的真实工作流。\(tail)如果这篇对你有一点启发，欢迎点个「在看」或转发给同频的朋友。")

        return (title, sections.joined(separator: "\n\n"), SocialPlatformChannel.wechatOfficial.defaultHashtags)
    }

    private static func renderLinkedIn(
        headline: String,
        points: [String],
        profile: CreatorVoiceProfile,
        tweak: String?
    ) -> (String, String, [String]) {
        let title = "A practical take on: \(headline)"
        let opener = "最近和几位一线团队负责人复盘「\(headline)」时，有一个观察反复出现："
        let bullets = points.prefix(3).map { "• \($0)" }.joined(separator: "\n")
        let reflection = tweak.map { "结合「\($0)」重新审视，团队最容易忽略的往往是执行一致性。" }
            ?? "站在「\(profile.name)」的实践视角，真正拉开差距的从来不是工具本身，而是判断力与落地节奏。"
        let question = "你们团队目前在这件事上踩过最大的坑是什么？欢迎在评论区交流你的做法。"

        let body = [opener, bullets, reflection, question].joined(separator: "\n\n")
        return (title, body, SocialPlatformChannel.linkedIn.defaultHashtags)
    }

    private static func renderBilibiliScript(
        headline: String,
        points: [String],
        profile: CreatorVoiceProfile,
        catchphrase: String,
        sharper: Bool,
        tweak: String?
    ) -> (String, String, [String]) {
        let title = sharper
            ? "[00:00 黄金3秒 Hook] 别划走！关于「\(headline)」，90% 的人都想错了！"
            : "[00:00 黄金3秒 Hook] 哈喽大家好！\(catchphrase)，今天 3 分钟把「\(headline)」讲透！"

        var scriptBlocks: [String] = [
            "[镜头推进 · 屏幕上大字标题]\n各位先别急着下结论，我直接把最核心的干货摆在桌面上。"
        ]

        for (idx, pt) in points.prefix(3).enumerated() {
            let cue = idx == 0 ? "[切白板/关键信息弹幕]" : (idx == 1 ? "[节奏加快 · 举个例子]" : "[拉回正面镜头 · 敲黑板]")
            scriptBlocks.append("\(cue)\n第 \(idx + 1) 个重点：\(pt)")
        }

        let tweakCue = tweak.map { "[口播微调提示：\($0)]\n" } ?? ""
        scriptBlocks.append("\(tweakCue)[结尾互动 CTA]\n好了，这期「\(profile.name)」风格省流拆解就到这里！你更认同哪一条？把你的看法打在弹幕和评论区，觉得讲得实在别忘了长按点赞一键三连，我们下期见！")

        return (title, scriptBlocks.joined(separator: "\n\n"), SocialPlatformChannel.bilibiliScript.defaultHashtags)
    }

    // MARK: - 文本提炼工具

    private static func extractCorePoints(from text: String) -> [String] {
        // 先剔除围栏代码块、HTML 注释、脚注、表格管道与 LaTeX 公式定界符，避免离线六改直接裸露原始符号
        var scrubbed = text.replacingOccurrences(of: "\r\n", with: "\n")
        scrubbed = scrubbed.replacingOccurrences(of: #"```[\s\S]*?```"#, with: "\n", options: .regularExpression)
        scrubbed = SocialTextSanitizer.cleanMultilineForSocial(scrubbed, preserveURLs: true)
        let normalized = scrubbed

        let rawParagraphs = normalized
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .map { stripMarkdownPrefix($0) }
            .filter { $0.count >= 6 && !SocialTextSanitizer.isAIPreambleOrPlaceholder($0) }

        if rawParagraphs.count >= 2 {
            return Array(rawParagraphs.prefix(5))
        }

        // 单段长文按中文/英文句末切分
        var sentences: [String] = []
        var current = ""
        for ch in normalized {
            current.append(ch)
            if ch == "。" || ch == "！" || ch == "？" || ch == "!" || ch == "?" {
                let s = stripMarkdownPrefix(current.trimmingCharacters(in: .whitespacesAndNewlines))
                if s.count >= 6 && !SocialTextSanitizer.isAIPreambleOrPlaceholder(s) { sentences.append(s) }
                current = ""
            }
        }
        let tail = stripMarkdownPrefix(current.trimmingCharacters(in: .whitespacesAndNewlines))
        if tail.count >= 6 && !SocialTextSanitizer.isAIPreambleOrPlaceholder(tail) { sentences.append(tail) }

        if !sentences.isEmpty {
            return Array(sentences.prefix(5))
        }
        return [normalized.trimmingCharacters(in: .whitespacesAndNewlines)]
    }

    private static func buildHeadline(from points: [String], fallback: String) -> String {
        let candidate = points.first ?? fallback
        let cleaned = candidate
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
        if cleaned.count <= 26 {
            return cleaned
        }
        if let comma = cleaned.firstIndex(where: { $0 == "，" || $0 == "," || $0 == "：" || $0 == ":" }) {
            let prefix = String(cleaned[..<comma])
            if prefix.count >= 8 && prefix.count <= 28 {
                return prefix
            }
        }
        return String(cleaned.prefix(24))
    }

    private static func stripMarkdownPrefix(_ line: String) -> String {
        SocialTextSanitizer.cleanInlineForCard(
            line.replacingOccurrences(
                of: #"^(?:#{1,6}\s+|[-*•]\s+|\d+[.、)]\s+|>\s+)"#,
                with: "",
                options: .regularExpression
            ),
            preserveURLs: true
        )
    }

    private static func trimToConciseSentence(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        return String(text.prefix(maxChars - 1)) + "…"
    }

    private static func defaultCatchphrase(for perspective: VoicePersonPerspective) -> String {
        switch perspective {
        case .firstPersonSingular: return "说白了"
        case .firstPersonPlural:   return "换个视角看"
        case .secondPersonDirect:  return "讲真"
        case .thirdPersonObjective: return "拆开来看"
        }
    }

    private static func pickEmoji(for profile: CreatorVoiceProfile, platform: SocialPlatformChannel) -> String {
        if profile.metrics.emojiDensity == .none {
            return ""
        }
        if let fav = profile.metrics.favoriteEmojis.first {
            return fav
        }
        switch platform {
        case .xiaohongshu:    return "✨"
        case .bilibiliScript: return "🎬"
        default:              return ""
        }
    }
}
