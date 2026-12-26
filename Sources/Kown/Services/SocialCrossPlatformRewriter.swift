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
        PhraseRule(phrase: "希望这对您有所帮助", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 14, reason: "典型聊天机器人客套收尾"),
        PhraseRule(phrase: "让我们一起来看看", category: .patronizingFiller, replacement: "直接看重点", aggressiveReplacement: "", basePenalty: 10, reason: "营销号/AI 常见水词过渡"),
        PhraseRule(phrase: "作为一名AI", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 18, reason: "直接暴露机器人身份"),
        PhraseRule(phrase: "作为一个人工智能", category: .patronizingFiller, replacement: "", aggressiveReplacement: "", basePenalty: 18, reason: "直接暴露机器人身份"),
        PhraseRule(phrase: "总而言之", category: .bureaucraticClosing, replacement: "说白了", aggressiveReplacement: "最后留一句：", basePenalty: 12, reason: "最高频 AI 总结收尾词（In conclusion）"),
        PhraseRule(phrase: "综上所述", category: .bureaucraticClosing, replacement: "落到实处", aggressiveReplacement: "一句话总结：", basePenalty: 12, reason: "论文/AI 官腔总结词"),
        PhraseRule(phrase: "一言以蔽之", category: .bureaucraticClosing, replacement: "说简单点", aggressiveReplacement: "省流：", basePenalty: 9, reason: "书面腔偏重"),
        PhraseRule(phrase: "归根结底", category: .bureaucraticClosing, replacement: "说到底", aggressiveReplacement: "本质上", basePenalty: 7, reason: "偏书面模板转折"),
        PhraseRule(phrase: "由此可见", category: .bureaucraticClosing, replacement: "这么看下来", aggressiveReplacement: "所以", basePenalty: 8, reason: "议论文套话"),
        PhraseRule(phrase: "总的来说", category: .bureaucraticClosing, replacement: "整体看下来", aggressiveReplacement: "", basePenalty: 8, reason: "平庸的总结开场"),
        PhraseRule(phrase: "不容小觑", category: .patronizingFiller, replacement: "不能轻视", aggressiveReplacement: "很关键", basePenalty: 7, reason: "AI 爱用的书面四字成语"),
        PhraseRule(phrase: "至关重要", category: .patronizingFiller, replacement: "非常关键", aggressiveReplacement: "最要紧", basePenalty: 7, reason: "AI 高频泛化强调词（crucial）"),
        PhraseRule(phrase: "不可或缺", category: .patronizingFiller, replacement: "少不了", aggressiveReplacement: "离不开", basePenalty: 7, reason: "AI 高频泛化强调词（indispensable）")
    ]

    /// 对文本执行「去 AI 味」量化诊断，输出 0～100 真人自然度评分。
    static func diagnose(_ text: String, extraTabooPhrases: [String] = []) -> DeAIDiagnosisReport {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }

        var hits: [DeAIHit] = []
        var totalPenalty = 0
        var totalHitCount = 0
        var matchedTextMask = trimmed

        // 1. 扫描固定 AI 腔 / 翻译腔 / 爹味套话
        for rule in phraseRules {
            let count = countOccurrences(of: rule.phrase, in: matchedTextMask)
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
            matchedTextMask = matchedTextMask.replacingOccurrences(of: rule.phrase, with: String(repeating: " ", count: rule.phrase.count))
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

        // Step 1: 拆解机械排比句式（「不仅…而且…」「一方面…另一方面…」「首先…其次…最后…」）
        let (afterParallel, parallelLogs) = breakMechanicalParallelism(working, intensity: options.intensity)
        working = afterParallel
        rewrites.append(contentsOf: parallelLogs)

        // Step 2: 按规则库替换或剔除 AI 腔 / 翻译腔 / 大厂黑话 / 官腔收尾
        for rule in phraseRules {
            guard working.contains(rule.phrase) else { continue }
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

            working = working.replacingOccurrences(of: rule.phrase, with: replacement)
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

    private static func countOccurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty, !haystack.isEmpty else { return 0 }
        var count = 0
        var range = haystack.startIndex..<haystack.endIndex
        while let found = haystack.range(of: needle, range: range) {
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
