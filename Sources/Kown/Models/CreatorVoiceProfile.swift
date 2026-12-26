import Foundation
import Observation

// MARK: - 语感指纹枚举与指标模型

/// 创作者主导人称视角。
enum VoicePersonPerspective: String, Codable, CaseIterable, Identifiable, Sendable {
    case firstPersonSingular
    case firstPersonPlural
    case secondPersonDirect
    case thirdPersonObjective

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .firstPersonSingular: return "第一人称「我」"
        case .firstPersonPlural:   return "第一人称「我们」"
        case .secondPersonDirect:  return "第二人称对话「你」"
        case .thirdPersonObjective: return "第三人称观察"
        }
    }

    var shortLabel: String {
        switch self {
        case .firstPersonSingular: return "我视角"
        case .firstPersonPlural:   return "我们视角"
        case .secondPersonDirect:  return "对话你"
        case .thirdPersonObjective: return "旁观视角"
        }
    }

    var promptDirective: String {
        switch self {
        case .firstPersonSingular:
            return "以第一人称「我」直接表达判断、亲历与取舍，避免抽离的第三人称官话"
        case .firstPersonPlural:
            return "以「我们/咱们」拉近同行感，从共同处境切入复盘与推演"
        case .secondPersonDirect:
            return "以第二人称「你/大家」面对面聊天，善用直接提醒与共情提问"
        case .thirdPersonObjective:
            return "以冷静客观的第三人称视角拆解现象、利益结构与长期趋势"
        }
    }
}

/// Emoji 使用密度档位。
enum VoiceEmojiDensity: String, Codable, CaseIterable, Identifiable, Sendable {
    case none
    case light
    case moderate
    case expressive

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none:       return "克制零 Emoji"
        case .light:      return "少量点缀"
        case .moderate:   return "节奏锚点"
        case .expressive: return "高情绪密度"
        }
    }

    var promptDirective: String {
        switch self {
        case .none:       return "尽量不使用 Emoji，靠文字节奏和标点制造张力"
        case .light:      return "仅在关键转折或小标题处点缀 1～2 个 Emoji"
        case .moderate:   return "适度用 Emoji 做段落视觉锚点（每百字约 1.5～3.5 个）"
        case .expressive: return "高频穿插情绪化 Emoji 强化网感与亲近感（每百字 4 个以上）"
        }
    }

    static func classify(perHundredChars: Double) -> VoiceEmojiDensity {
        if perHundredChars < 0.25 { return .none }
        if perHundredChars < 1.5 { return .light }
        if perHundredChars < 3.8 { return .moderate }
        return .expressive
    }
}

/// 从代表作样本量化提取出的创作者语感指纹统计指标。
struct VoiceFingerprintMetrics: Codable, Equatable, Hashable, Sendable {
    /// 参与统计的有效样本段数（1～5）。
    var sampleCount: Int
    /// 样本有效总字符数（不含首尾空白）。
    var totalCharacterCount: Int
    /// 平均句长（字/词复合长度）。
    var averageSentenceLength: Double
    /// 句长标准差（反映长短句交替张力）。
    var sentenceLengthStdDev: Double
    /// 段落呼吸度（0～100，越高代表短段落、留白换行越利于移动端快读）。
    var paragraphBreathScore: Double
    /// 平均段长（字符数）。
    var averageParagraphLength: Double
    /// 感叹号句占比（0～1）。
    var exclamationRate: Double
    /// 问号/反问句占比（0～1）。
    var questionRate: Double
    /// 省略号 / 破折号 / 括号吐槽出现频率（每句平均出现次数）。
    var ellipsisOrDashRate: Double
    /// 每百字 Emoji 数量。
    var emojiPerHundredChars: Double
    /// Emoji 密度档位。
    var emojiDensity: VoiceEmojiDensity
    /// 样本中高频出现的常用 Emoji（最多 6 个）。
    var favoriteEmojis: [String]
    /// 提取出的高频口头禅 / 特征衔接短语（最多 8 个）。
    var catchphrases: [String]
    /// 主导人称视角。
    var dominantPerspective: VoicePersonPerspective
    /// 口语化指数（0～100）。
    var colloquialScore: Double

    static let empty = VoiceFingerprintMetrics(
        sampleCount: 0,
        totalCharacterCount: 0,
        averageSentenceLength: 0,
        sentenceLengthStdDev: 0,
        paragraphBreathScore: 50,
        averageParagraphLength: 0,
        exclamationRate: 0,
        questionRate: 0,
        ellipsisOrDashRate: 0,
        emojiPerHundredChars: 0,
        emojiDensity: .none,
        favoriteEmojis: [],
        catchphrases: [],
        dominantPerspective: .firstPersonSingular,
        colloquialScore: 50
    )

    /// 面向 UI 展示的句式节奏标签。
    var rhythmLabel: String {
        if averageSentenceLength <= 0 { return "待提取" }
        if averageSentenceLength < 15 { return "短促刀法" }
        if averageSentenceLength < 25 { return "轻快对话" }
        if averageSentenceLength < 36 { return "错落稳健" }
        return "长句深析"
    }

    /// 面向 UI 展示的一句话语感指纹摘要。
    var styleDigest: String {
        let lenText = String(format: "%.1f字/句", averageSentenceLength)
        let breathText = "呼吸度\(Int(paragraphBreathScore.rounded()))"
        return "\(rhythmLabel) · \(lenText) · \(breathText) · \(dominantPerspective.shortLabel) · \(emojiDensity.displayName)"
    }
}

// MARK: - 样本统计特征提取器

/// 从 1～5 段创作者代表作中量化提取句长、段落呼吸度、标点/Emoji 偏好、口头禅与人称视角。
enum VoiceFingerprintExtractor: Sendable {
    /// 单份档案最多采纳的代表作样本数量。
    static let maxSampleCount = 5

    /// 常见中文创作者口头禅与鲜活衔接词库（用于与 n-gram 高频词合并识别）。
    private static let curatedCatchphraseBank: [String] = [
        "说白了", "讲真", "实话实说", "划重点", "先说结论", "别急", "醒醒吧", "注意看",
        "拆开来看", "换个视角", "本质上", "第一性原理", "看清账本", "打个比方", "省流版",
        "神奇的地方来了", "姐妹们", "兄弟们", "亲测", "冲就完了", "踩过的坑", "避坑",
        "真香", "有一说一", "别被忽悠", "别被参数忽悠", "坦白讲", "老实说", "重点来了",
        "你细品", "反直觉的是", "真正值钱的是", "关键在于", "问题来了", "顺便一提",
        "不吹不黑", "血泪教训", "听我一句劝", "直接上干货", "笑死", "绝了", "太真实了"
    ]

    /// 口语化语气词与鲜活表达词（计算口语化指数）。
    private static let colloquialMarkers: [String] = [
        "吧", "呢", "啊", "嘛", "呀", "哈哈", "说白了", "讲真", "咱", "其实",
        "真香", "踩坑", "省流", "别急", "绝了", "直接", "干脆", "居然", "简直", "太"
    ]

    /// 规范化输入样本：去空串、裁剪空白并限制为 1～5 段。
    static func normalizedSamples(_ rawSamples: [String]) -> [String] {
        rawSamples
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .prefix(maxSampleCount)
            .map { $0 }
    }

    /// 对 1～5 段样本执行完整语感指纹量化提取。
    static func extract(from rawSamples: [String]) -> VoiceFingerprintMetrics {
        let samples = normalizedSamples(rawSamples)
        guard !samples.isEmpty else { return .empty }

        let combined = samples.joined(separator: "\n\n")
        let nonWhitespaceChars = combined.filter { !$0.isWhitespace && !$0.isNewline }
        let totalChars = nonWhitespaceChars.count
        guard totalChars > 0 else { return .empty }

        // 1. 分句与句长统计
        let sentences = splitSentences(from: samples)
        let sentenceLengths = sentences.map { effectiveLength(of: $0) }.filter { $0 > 0 }
        let avgSentenceLen: Double
        let stdDevSentenceLen: Double
        if sentenceLengths.isEmpty {
            avgSentenceLen = Double(totalChars)
            stdDevSentenceLen = 0
        } else {
            let sum = sentenceLengths.reduce(0, +)
            avgSentenceLen = Double(sum) / Double(sentenceLengths.count)
            let variance = sentenceLengths.reduce(0.0) { acc, len in
                let d = Double(len) - avgSentenceLen
                return acc + d * d
            } / Double(sentenceLengths.count)
            stdDevSentenceLen = sqrt(variance)
        }

        // 2. 段落呼吸度统计（短段落 + 空行比例 + 低单段字数 → 高呼吸度）
        let paragraphs = splitParagraphs(from: samples)
        let paraLengths = paragraphs.map { effectiveLength(of: $0) }
        let avgParaLen = paraLengths.isEmpty
            ? Double(totalChars)
            : Double(paraLengths.reduce(0, +)) / Double(paraLengths.count)
        let shortParaRatio = paraLengths.isEmpty
            ? 0.0
            : Double(paraLengths.filter { $0 <= 55 }.count) / Double(paraLengths.count)
        let blankLineBreakCount = samples.reduce(0) { acc, sample in
            acc + sample.components(separatedBy: "\n\n").count - 1
        }
        let multiParaBonus = min(20.0, Double(paragraphs.count - samples.count) * 4.5 + Double(blankLineBreakCount) * 4.0)
        // 理想移动端呼吸段长在 25~55 字之间，超过 140 字呼吸感明显下降
        let lengthScore = max(0.0, min(55.0, 55.0 - max(0.0, avgParaLen - 32.0) * 0.45))
        let breathScore = max(8.0, min(100.0, lengthScore + shortParaRatio * 30.0 + multiParaBonus))

        // 3. 标点偏好统计
        let sentenceDenom = Double(max(1, sentences.count))
        let exclamationSentences = sentences.filter { $0.contains("！") || $0.contains("!") }.count
        let questionSentences = sentences.filter { $0.contains("？") || $0.contains("?") }.count
        let asideCount = countOccurrences(ofAny: ["……", "...", "——", "—", "（", "("], in: combined)
        let exclamationRate = min(1.0, Double(exclamationSentences) / sentenceDenom)
        let questionRate = min(1.0, Double(questionSentences) / sentenceDenom)
        let ellipsisOrDashRate = Double(asideCount) / sentenceDenom

        // 4. Emoji 偏好提取
        let emojis = extractEmojis(from: combined)
        let emojiPer100 = (Double(emojis.count) / Double(max(1, totalChars))) * 100.0
        let emojiDensity = VoiceEmojiDensity.classify(perHundredChars: emojiPer100)
        let favoriteEmojis = topFrequentItems(emojis, limit: 6)

        // 5. 高频口头禅提取（词库命中 + 重复中文短语 n-gram）
        let catchphrases = extractCatchphrases(from: samples, sentences: sentences)

        // 6. 人称视角判定
        let perspective = detectDominantPerspective(in: combined)

        // 7. 口语化指数
        let colloquialScore = computeColloquialScore(
            text: combined,
            totalChars: totalChars,
            avgSentenceLen: avgSentenceLen,
            exclamationRate: exclamationRate,
            questionRate: questionRate,
            asideRate: ellipsisOrDashRate,
            emojiPer100: emojiPer100
        )

        return VoiceFingerprintMetrics(
            sampleCount: samples.count,
            totalCharacterCount: totalChars,
            averageSentenceLength: round1(avgSentenceLen),
            sentenceLengthStdDev: round1(stdDevSentenceLen),
            paragraphBreathScore: round1(breathScore),
            averageParagraphLength: round1(avgParaLen),
            exclamationRate: round2(exclamationRate),
            questionRate: round2(questionRate),
            ellipsisOrDashRate: round2(ellipsisOrDashRate),
            emojiPerHundredChars: round2(emojiPer100),
            emojiDensity: emojiDensity,
            favoriteEmojis: favoriteEmojis,
            catchphrases: catchphrases,
            dominantPerspective: perspective,
            colloquialScore: round1(colloquialScore)
        )
    }

    /// 将 `CreatorVoiceProfile` 编译成可直接注入模型或改写引擎的风格指令。
    static func buildStyleInstruction(for profile: CreatorVoiceProfile) -> String {
        let m = profile.metrics
        let mergedCatchphrases = Array(
            NSOrderedSet(array: profile.customCatchphrases + m.catchphrases).compactMap { $0 as? String }
        ).prefix(8)

        var lines: [String] = [
            "【创作者 IP 语感指纹：\(profile.name)】",
            "- 人设定位：\(profile.personaSummary.isEmpty ? profile.tagline : profile.personaSummary)",
            "- 人称视角：\(m.dominantPerspective.promptDirective)",
            "- 句长节奏：\(m.rhythmLabel)（参考平均句长约 \(String(format: "%.0f", max(10, m.averageSentenceLength))) 字，长短句交替，段落呼吸度目标 \(Int(m.paragraphBreathScore.rounded()))/100）",
            "- Emoji 习惯：\(m.emojiDensity.promptDirective)"
        ]

        if !m.favoriteEmojis.isEmpty && m.emojiDensity != .none {
            lines.append("- 常用 Emoji 参考：\(m.favoriteEmojis.joined(separator: " "))")
        }
        if !mergedCatchphrases.isEmpty {
            lines.append("- 标志性口头禅/衔接表达（自然穿插 1～3 处，勿生硬堆砌）：\(mergedCatchphrases.joined(separator: "、"))")
        }
        if !profile.avoidPhrases.isEmpty {
            lines.append("- 绝对禁用词：\(profile.avoidPhrases.joined(separator: "、"))")
        }
        if let firstSample = profile.samples.first, !firstSample.isEmpty {
            let excerpt = String(firstSample.prefix(160))
            lines.append("- 语感锚点范例：「\(excerpt)」")
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 内部统计工具

    private static func splitSentences(from samples: [String]) -> [String] {
        var result: [String] = []
        let terminators: Set<Character> = ["。", "！", "!", "？", "?", "；", ";", "\n"]
        for sample in samples {
            var current = ""
            for ch in sample {
                current.append(ch)
                if terminators.contains(ch) {
                    let trimmed = current.trimmingCharacters(in: .whitespacesAndNewlines)
                    if effectiveLength(of: trimmed) >= 2 {
                        result.append(trimmed)
                    }
                    current = ""
                }
            }
            let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
            if effectiveLength(of: tail) >= 2 {
                result.append(tail)
            }
        }
        return result
    }

    private static func splitParagraphs(from samples: [String]) -> [String] {
        var paragraphs: [String] = []
        for sample in samples {
            let lines = sample
                .replacingOccurrences(of: "\r\n", with: "\n")
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            paragraphs.append(contentsOf: lines)
        }
        return paragraphs
    }

    /// 统计有效阅读长度：中文按单字计，连续英文/数字词按 1 个词约合 2 字权重。
    private static func effectiveLength(of text: String) -> Int {
        var length = 0
        var inASCIIWord = false
        for scalar in text.unicodeScalars {
            if CharacterSet.whitespacesAndNewlines.contains(scalar)
                || CharacterSet.punctuationCharacters.contains(scalar)
                || CharacterSet.symbols.contains(scalar) {
                inASCIIWord = false
                continue
            }
            if scalar.isASCII && CharacterSet.alphanumerics.contains(scalar) {
                if !inASCIIWord {
                    length += 2
                    inASCIIWord = true
                }
            } else {
                inASCIIWord = false
                length += 1
            }
        }
        return length
    }

    private static func extractEmojis(from text: String) -> [String] {
        var found: [String] = []
        for ch in text {
            if isVisualEmoji(ch) {
                found.append(String(ch))
            }
        }
        return found
    }

    private static func isVisualEmoji(_ ch: Character) -> Bool {
        let scalars = ch.unicodeScalars
        guard !scalars.isEmpty else { return false }
        // 排除纯 ASCII 数字、#、* 等虽具 Emoji 属性但平时是普通符号的字符
        if scalars.count == 1, let first = scalars.first {
            if first.isASCII { return false }
            return first.properties.isEmojiPresentation
                || (first.properties.isEmoji && first.value >= 0x2600)
        }
        return scalars.contains { $0.properties.isEmojiPresentation || $0.value == 0xFE0F || $0.value == 0x200D }
    }

    private static func topFrequentItems(_ items: [String], limit: Int) -> [String] {
        guard !items.isEmpty else { return [] }
        var counts: [String: Int] = [:]
        var firstSeenOrder: [String: Int] = [:]
        for (idx, item) in items.enumerated() {
            counts[item, default: 0] += 1
            if firstSeenOrder[item] == nil {
                firstSeenOrder[item] = idx
            }
        }
        return counts.keys
            .sorted { a, b in
                let ca = counts[a, default: 0]
                let cb = counts[b, default: 0]
                if ca != cb { return ca > cb }
                return (firstSeenOrder[a] ?? 0) < (firstSeenOrder[b] ?? 0)
            }
            .prefix(limit)
            .map { $0 }
    }

    private static func extractCatchphrases(from samples: [String], sentences: [String]) -> [String] {
        let combined = samples.joined(separator: "\n")
        var scored: [(phrase: String, score: Int)] = []

        // A. 命中特征口头禅词库
        for phrase in curatedCatchphraseBank {
            let count = countOccurrences(of: phrase, in: combined)
            if count > 0 {
                scored.append((phrase, count * 10 + phrase.count))
            }
        }

        // B. 提取跨句重复出现的句首 2~4 字高频引导语（捕捉个人独有口头禅）
        var openerCounts: [String: Int] = [:]
        let stopOpeners: Set<String> = ["但是", "因为", "所以", "如果", "而且", "并且", "这个", "那个", "一个", "他们", "我们", "你们", "什么", "怎么"]
        for sentence in sentences {
            let cleaned = sentence.trimmingCharacters(in: CharacterSet.punctuationCharacters.union(.whitespacesAndNewlines))
            let cjkPrefix = String(cleaned.prefix(while: { isCJK($0) }))
            for len in 2...4 where cjkPrefix.count >= len {
                let candidate = String(cjkPrefix.prefix(len))
                if !stopOpeners.contains(candidate) {
                    openerCounts[candidate, default: 0] += 1
                }
            }
        }
        for (phrase, count) in openerCounts where count >= 2 {
            if !scored.contains(where: { $0.phrase == phrase || $0.phrase.contains(phrase) }) {
                scored.append((phrase, count * 6 + phrase.count))
            }
        }

        let sorted = scored
            .sorted { a, b in
                if a.score != b.score { return a.score > b.score }
                return a.phrase.count > b.phrase.count
            }

        var result: [String] = []
        for item in sorted {
            if result.contains(where: { $0.contains(item.phrase) || item.phrase.contains($0) }) {
                continue
            }
            result.append(item.phrase)
            if result.count >= 8 { break }
        }
        return result
    }

    private static func detectDominantPerspective(in text: String) -> VoicePersonPerspective {
        let firstPlural = countOccurrences(ofAny: ["我们", "咱们", "咱俩"], in: text) * 2
        // 减去 "我们" 里的 "我" 避免重复计入第一人称单数
        let rawFirstSingular = countOccurrences(ofAny: ["我", "本人", "老夫", "笔者"], in: text)
        let firstSingular = max(0, rawFirstSingular - countOccurrences(of: "我们", in: text)) * 2
        let secondDirect = countOccurrences(ofAny: ["你们", "大家", "姐妹们", "兄弟们", "各位", "你"], in: text) * 2
        let thirdObjective = countOccurrences(ofAny: ["用户", "行业", "市场", "公司", "企业", "团队", "产品", "资本"], in: text)

        let candidates: [(VoicePersonPerspective, Int)] = [
            (.firstPersonSingular, firstSingular),
            (.firstPersonPlural, firstPlural),
            (.secondPersonDirect, secondDirect),
            (.thirdPersonObjective, thirdObjective)
        ]

        guard let best = candidates.max(by: { $0.1 < $1.1 }), best.1 > 0 else {
            return .firstPersonSingular
        }
        return best.0
    }

    private static func computeColloquialScore(
        text: String,
        totalChars: Int,
        avgSentenceLen: Double,
        exclamationRate: Double,
        questionRate: Double,
        asideRate: Double,
        emojiPer100: Double
    ) -> Double {
        let markerHits = colloquialMarkers.reduce(0) { $0 + countOccurrences(of: $1, in: text) }
        let markerDensity = (Double(markerHits) / Double(max(1, totalChars))) * 100.0
        var score = 35.0
        score += min(30.0, markerDensity * 4.5)
        if avgSentenceLen < 20 { score += 12.0 }
        else if avgSentenceLen > 34 { score -= 10.0 }
        score += min(12.0, (exclamationRate + questionRate) * 24.0)
        score += min(8.0, asideRate * 15.0)
        score += min(10.0, emojiPer100 * 3.0)
        return max(5.0, min(100.0, score))
    }

    private static func countOccurrences(of needle: String, in haystack: String) -> Int {
        guard !needle.isEmpty, !haystack.isEmpty else { return 0 }
        var count = 0
        var searchRange = haystack.startIndex..<haystack.endIndex
        while let range = haystack.range(of: needle, range: searchRange) {
            count += 1
            searchRange = range.upperBound..<haystack.endIndex
        }
        return count
    }

    private static func countOccurrences(ofAny needles: [String], in haystack: String) -> Int {
        needles.reduce(0) { $0 + countOccurrences(of: $1, in: haystack) }
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
    }

    private static func round1(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private static func round2(_ value: Double) -> Double {
        (value * 100).rounded() / 100
    }
}

// MARK: - 创作者语感档案模型

/// 个人 IP 语感指纹档案：保存 1～5 段代表作、自动量化的语感指标、口头禅与禁忌词。
struct CreatorVoiceProfile: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID
    var name: String
    var icon: String
    var tagline: String
    var personaSummary: String
    /// 创作者粘贴的 1～5 段代表作样本。
    var samples: [String]
    /// 从样本自动量化提取的语感指纹指标。
    var metrics: VoiceFingerprintMetrics
    /// 用户手工补充或置顶的标志性口头禅。
    var customCatchphrases: [String]
    /// 用户明确排斥的词/表达（叠加到去 AI 味规则中）。
    var avoidPhrases: [String]
    /// 风格标签（用于筛选与预览卡片展示）。
    var toneTags: [String]
    /// 是否为内置预置 IP 风格。
    var isBuiltInPreset: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        name: String,
        icon: String = "🎙️",
        tagline: String = "",
        personaSummary: String = "",
        samples: [String] = [],
        metrics: VoiceFingerprintMetrics? = nil,
        customCatchphrases: [String] = [],
        avoidPhrases: [String] = [],
        toneTags: [String] = [],
        isBuiltInPreset: Bool = false,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        let normalized = VoiceFingerprintExtractor.normalizedSamples(samples)
        self.id = id
        self.name = name
        self.icon = icon.isEmpty ? "🎙️" : icon
        self.tagline = tagline
        self.personaSummary = personaSummary
        self.samples = normalized
        self.metrics = metrics ?? VoiceFingerprintExtractor.extract(from: normalized)
        self.customCatchphrases = customCatchphrases
        self.avoidPhrases = avoidPhrases
        self.toneTags = toneTags
        self.isBuiltInPreset = isBuiltInPreset
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 便捷工厂：基于 1～5 段代表作自动完成语感提取。
    static func fromSamples(
        id: UUID = UUID(),
        name: String,
        icon: String = "🎙️",
        tagline: String = "",
        personaSummary: String = "",
        samples: [String],
        customCatchphrases: [String] = [],
        avoidPhrases: [String] = [],
        toneTags: [String] = [],
        isBuiltInPreset: Bool = false
    ) -> CreatorVoiceProfile {
        let normalized = VoiceFingerprintExtractor.normalizedSamples(samples)
        let extracted = VoiceFingerprintExtractor.extract(from: normalized)
        return CreatorVoiceProfile(
            id: id,
            name: name,
            icon: icon,
            tagline: tagline,
            personaSummary: personaSummary,
            samples: normalized,
            metrics: extracted,
            customCatchphrases: customCatchphrases,
            avoidPhrases: avoidPhrases,
            toneTags: toneTags,
            isBuiltInPreset: isBuiltInPreset
        )
    }

    /// 样本修改后重新量化提取语感指纹。
    mutating func reanalyzeSamples() {
        samples = VoiceFingerprintExtractor.normalizedSamples(samples)
        metrics = VoiceFingerprintExtractor.extract(from: samples)
        updatedAt = Date()
    }

    /// 合并用户手工口头禅与自动提取口头禅（去重保序）。
    var effectiveCatchphrases: [String] {
        var seen = Set<String>()
        var merged: [String] = []
        for phrase in customCatchphrases + metrics.catchphrases {
            let clean = phrase.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !clean.isEmpty, seen.insert(clean).inserted else { continue }
            merged.append(clean)
        }
        return merged
    }

    /// 编译后的提示词风格注入块。
    var stylePromptBlock: String {
        VoiceFingerprintExtractor.buildStyleInstruction(for: self)
    }

    // MARK: - 向后兼容解码

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decode(String.self, forKey: .name)
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "🎙️"
        self.tagline = try c.decodeIfPresent(String.self, forKey: .tagline) ?? ""
        self.personaSummary = try c.decodeIfPresent(String.self, forKey: .personaSummary) ?? ""
        let rawSamples = try c.decodeIfPresent([String].self, forKey: .samples) ?? []
        self.samples = VoiceFingerprintExtractor.normalizedSamples(rawSamples)
        if let decodedMetrics = try c.decodeIfPresent(VoiceFingerprintMetrics.self, forKey: .metrics) {
            self.metrics = decodedMetrics
        } else {
            self.metrics = VoiceFingerprintExtractor.extract(from: self.samples)
        }
        self.customCatchphrases = try c.decodeIfPresent([String].self, forKey: .customCatchphrases) ?? []
        self.avoidPhrases = try c.decodeIfPresent([String].self, forKey: .avoidPhrases) ?? []
        self.toneTags = try c.decodeIfPresent([String].self, forKey: .toneTags) ?? []
        self.isBuiltInPreset = try c.decodeIfPresent(Bool.self, forKey: .isBuiltInPreset) ?? false
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? self.createdAt
    }

    // MARK: - 4 套内置高质量创作者 IP 风格预设

    /// 1. 犀利科技博主
    static let sharpTechBlogger = CreatorVoiceProfile.fromSamples(
        id: UUID(uuidString: "7C070001-0001-4000-8000-000000000001")!,
        name: "犀利科技博主",
        icon: "⚡️",
        tagline: "短句打脸 · 零废话 · 参数背后的真相",
        personaSummary: "擅长用反问和短句直击软硬件痛点，拆穿发布会 PPT 话术，结论先行、观点鲜明。",
        samples: [
            "说白了，发布会吹得越狠的参数，落地往往越虚！你真以为多那 15% 跑分能改变日常体验？醒醒吧，续航和发热才是每天握在手里的真实账单。",
            "先说结论：这代产品别急着冲首发。我连测了三天，日常流畅度确实稳，但别被参数忽悠——影像算法在暗光下依然翻车。划重点，等降价 800 块再买才香！",
            "讲真，与其看厂商画大饼，不如直接上干货看实测。问题来了：如果明年全系标配端侧小模型，现在花大价钱买老架构图什么？"
        ],
        customCatchphrases: ["说白了", "醒醒吧", "别被参数忽悠", "划重点", "先说结论"],
        avoidPhrases: ["总而言之", "赋能", "生态闭环", "值得注意的是"],
        toneTags: ["犀利拆解", "硬核实测", "结论先行", "反问开场"],
        isBuiltInPreset: true
    )

    /// 2. 真诚种草主理人
    static let sincereCurator = CreatorVoiceProfile.fromSamples(
        id: UUID(uuidString: "7C070001-0002-4000-8000-000000000002")!,
        name: "真诚种草主理人",
        icon: "🌿",
        tagline: "高呼吸短段 · 闺蜜聊天感 · 真实避坑与安利",
        personaSummary: "以亲身使用体验与细节共鸣打动读者，优点缺点全摊开说，段落呼吸感强，自带温柔信任感。",
        samples: [
            "姐妹们，说实话我一开始真没打算回购它✨\n\n结果连续用空两瓶之后彻底真香了！🌿 质地轻到几乎没存在感，熬夜第二天皮肤状态还是亮亮的💛\n\n但避坑提醒也要讲清楚：大干皮秋冬单用会略紧绷，记得叠一层保湿面霜哦～",
            "亲测了一整个月，把踩过的坑全整理给你了📌\n\n如果你平时通勤赶时间，这件单品闭眼冲就完了🔥 版型对梨形身材超级友好，完全不挑内搭！\n\n姐妹们最关心哪几个色号？评论区告诉我，我明天去自然光下再拍一版试色给你们看✨"
        ],
        customCatchphrases: ["姐妹们", "说实话", "亲测", "踩过的坑", "冲就完了"],
        avoidPhrases: ["综上所述", "抓手", "颗粒度", "在当今时代"],
        toneTags: ["真诚分享", "强呼吸感", "细节种草", "双向互动"],
        isBuiltInPreset: true
    )

    /// 3. 深度商业观察家
    static let deepBusinessAnalyst = CreatorVoiceProfile.fromSamples(
        id: UUID(uuidString: "7C070001-0003-4000-8000-000000000003")!,
        name: "深度商业观察家",
        icon: "🧭",
        tagline: "克制冷静 · 结构复盘 · 看清商业账本",
        personaSummary: "少用情绪词与 Emoji，习惯从现金流、供给格局和长期护城河拆解行业变化，长短句错落有致。",
        samples: [
            "本质上，绝大多数价格战并不是效率胜利，而是同质化竞争下的现金流消耗。我们如果只盯着短期 GMV 增长，往往会忽略毛利结构正在悄悄塌陷。",
            "换个视角看清账本，故事就会完全不同。回到第一性原理：当获客成本持续高于首单贡献利润，真正值钱的是复购留存，而不是声量更大的营销战役。",
            "我们复盘过去十年的消费与软件周期会发现，穿越低谷的公司很少靠单点爆款。真正拉开身位的，是在顺风期依然克制扩张、把履约与产品壁垒做厚的耐心。"
        ],
        customCatchphrases: ["本质上", "看清账本", "回到第一性原理", "换个视角"],
        avoidPhrases: ["总而言之", "不可否认的是", "组合拳", "降维打击"],
        toneTags: ["冷静克制", "财报思维", "结构洞察", "零 Emoji"],
        isBuiltInPreset: true
    )

    /// 4. 幽默极客科普
    static let wittyGeekExplainer = CreatorVoiceProfile.fromSamples(
        id: UUID(uuidString: "7C070001-0004-4000-8000-000000000004")!,
        name: "幽默极客科普",
        icon: "🧪",
        tagline: "类比降维 · 括号吐槽 · 把硬核原理讲成段子",
        personaSummary: "擅长用生活化类比拆解复杂技术与科学概念，穿插轻松的括号吐槽和互动提问，让人笑着看懂硬核知识。",
        samples: [
            "先别急着划走，省流版先放这儿：大模型的注意力机制，说白了就像你在嘈杂火锅店里只精准听见邻桌聊八卦（顺便自动过滤掉锅底沸腾声）🍲",
            "打个比方，CPU 像一位全能学霸，啥难题都能单挑；GPU 呢，则是两千个小学生同时抄算术题——单看谁都不惊艳，但并发起来直接起飞🚀 神奇的地方来了：为什么 AI 训练偏偏离不开后者？",
            "你是不是以为缓存命中率差 5% 没啥大不了？（当年的我也这么天真……）等并发流量飙上来，那 5% 足以把数据库直接送进 ICU😂"
        ],
        customCatchphrases: ["先别急", "省流版", "打个比方", "神奇的地方来了"],
        avoidPhrases: ["众所周知", "总而言之", "赋能", "希望以上内容对您有所帮助"],
        toneTags: ["幽默类比", "括号吐槽", "极客硬核", "高互动感"],
        isBuiltInPreset: true
    )

    /// 4 套开箱即用高质量预置 IP 风格库。
    static let builtInPresets: [CreatorVoiceProfile] = [
        .sharpTechBlogger,
        .sincereCurator,
        .deepBusinessAnalyst,
        .wittyGeekExplainer
    ]
}

// MARK: - 本地语感档案存储库

/// 创作者语感指纹本地持久化仓库。
///
/// 默认存盘于 Application Support/Kown/creator_voice_profiles.json，
/// 支持注入自定义 `storeURL` 便于单元测试隔离；仅使用标准文件系统目录与 `Bundle.main`。
@Observable
@MainActor
final class CreatorVoiceProfileStore {
    private(set) var profiles: [CreatorVoiceProfile] = []
    var selectedProfileID: UUID?

    let storeURL: URL
    private let seedFlagURL: URL

    /// 当前选中的语感档案（若未选中则回退第一套预设）。
    var selectedProfile: CreatorVoiceProfile {
        if let id = selectedProfileID, let match = profiles.first(where: { $0.id == id }) {
            return match
        }
        return profiles.first ?? .sharpTechBlogger
    }

    init(storeURL: URL? = nil) {
        if let customURL = storeURL {
            self.storeURL = customURL
            self.seedFlagURL = customURL.deletingLastPathComponent()
                .appendingPathComponent(".\(customURL.lastPathComponent).seeded")
            try? FileManager.default.createDirectory(
                at: customURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
        } else {
            let fm = FileManager.default
            let base = (try? fm.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )) ?? fm.temporaryDirectory
            let dir = base.appendingPathComponent("Kown", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storeURL = dir.appendingPathComponent("creator_voice_profiles.json")
            self.seedFlagURL = dir.appendingPathComponent("creator_voice_profiles.seeded")
        }

        load()
        seedBuiltInPresetsIfNeeded()
        if selectedProfileID == nil {
            selectedProfileID = profiles.first?.id
        }
    }

    // MARK: - 查询与选择

    func profile(id: UUID?) -> CreatorVoiceProfile? {
        guard let id else { return nil }
        return profiles.first { $0.id == id }
    }

    func select(id: UUID) {
        guard profiles.contains(where: { $0.id == id }) else { return }
        selectedProfileID = id
    }

    // MARK: - 增删改查

    @discardableResult
    func add(_ profile: CreatorVoiceProfile) -> CreatorVoiceProfile {
        var copy = profile
        copy.reanalyzeSamples()
        profiles.insert(copy, at: 0)
        selectedProfileID = copy.id
        save()
        return copy
    }

    func update(_ profile: CreatorVoiceProfile) {
        guard let idx = profiles.firstIndex(where: { $0.id == profile.id }) else { return }
        var updated = profile
        updated.reanalyzeSamples()
        profiles[idx] = updated
        save()
    }

    func delete(id: UUID) {
        profiles.removeAll { $0.id == id }
        if selectedProfileID == id {
            selectedProfileID = profiles.first?.id
        }
        save()
    }

    /// 恢复缺失的内置 4 套预置风格（不覆盖用户已自定义档案）。
    func restoreBuiltInPresets() {
        let existingIDs = Set(profiles.map(\.id))
        let missing = CreatorVoiceProfile.builtInPresets.filter { !existingIDs.contains($0.id) }
        if !missing.isEmpty {
            profiles.append(contentsOf: missing)
            if selectedProfileID == nil {
                selectedProfileID = profiles.first?.id
            }
            save()
        }
    }

    // MARK: - 持久化

    private func seedBuiltInPresetsIfNeeded() {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: seedFlagURL.path) else { return }
        let existingIDs = Set(profiles.map(\.id))
        let fresh = CreatorVoiceProfile.builtInPresets.filter { !existingIDs.contains($0.id) }
        if !fresh.isEmpty {
            profiles.append(contentsOf: fresh)
            save()
        }
        try? Data().write(to: seedFlagURL, options: .atomic)
    }

    private func load() {
        guard let data = try? Data(contentsOf: storeURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([CreatorVoiceProfile].self, from: data) else { return }
        profiles = decoded
    }

    func save() {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(profiles) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }
}


// MARK: - .kownvoice 语感包 JSON 脱敏导入与导出

/// 可分享的 `.kownvoice` 创作者语感指纹 JSON 配置文件。
///
/// 导出时默认经 `ExportSanitizer` 自动脱敏代表作样本中的手机号、邮箱、人名与密钥，
/// 导入时分配全新本地 UUID 并兼容缺少预计算 `metrics` 的手写/旧版配置。
struct KownVoicePackage: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let fileExtension = "kownvoice"

    var schemaVersion: Int
    var exportedAt: Date
    var name: String
    var icon: String
    var tagline: String
    var personaSummary: String
    var samples: [String]
    var metrics: VoiceFingerprintMetrics?
    var customCatchphrases: [String]
    var avoidPhrases: [String]
    var toneTags: [String]

    init(
        schemaVersion: Int = KownVoicePackage.currentSchemaVersion,
        exportedAt: Date = Date(),
        name: String,
        icon: String = "🎙️",
        tagline: String = "",
        personaSummary: String = "",
        samples: [String] = [],
        metrics: VoiceFingerprintMetrics? = nil,
        customCatchphrases: [String] = [],
        avoidPhrases: [String] = [],
        toneTags: [String] = []
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.name = name
        self.icon = icon
        self.tagline = tagline
        self.personaSummary = personaSummary
        self.samples = VoiceFingerprintExtractor.normalizedSamples(samples)
        self.metrics = metrics
        self.customCatchphrases = customCatchphrases
        self.avoidPhrases = avoidPhrases
        self.toneTags = toneTags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        self.name = try c.decode(String.self, forKey: .name)
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "🎙️"
        self.tagline = try c.decodeIfPresent(String.self, forKey: .tagline) ?? ""
        self.personaSummary = try c.decodeIfPresent(String.self, forKey: .personaSummary) ?? ""
        let rawSamples = try c.decodeIfPresent([String].self, forKey: .samples) ?? []
        self.samples = VoiceFingerprintExtractor.normalizedSamples(rawSamples)
        self.metrics = try c.decodeIfPresent(VoiceFingerprintMetrics.self, forKey: .metrics)
        self.customCatchphrases = try c.decodeIfPresent([String].self, forKey: .customCatchphrases) ?? []
        self.avoidPhrases = try c.decodeIfPresent([String].self, forKey: .avoidPhrases) ?? []
        self.toneTags = try c.decodeIfPresent([String].self, forKey: .toneTags) ?? []
    }
}

/// `.kownvoice` 语感包导入/导出错误。
enum KownVoicePackageError: Error, LocalizedError, Equatable, Sendable {
    case invalidData
    case emptyName
    case unsupportedSchemaVersion(Int)

    var errorDescription: String? {
        switch self {
        case .invalidData:
            return "无效的 .kownvoice 语感包 JSON 格式"
        case .emptyName:
            return ".kownvoice 语感包缺少有效的名称"
        case .unsupportedSchemaVersion(let version):
            return "暂不支持的 .kownvoice 版本号：v\(version)"
        }
    }
}

extension CreatorVoiceProfile {

    /// 构造脱敏 `.kownvoice` 分享包（默认经 `ExportSanitizer` 脱敏样本与描述中的 PII/密钥）。
    func exportKownVoicePackage(
        sanitization: ExportSanitizationOptions = .safeDefault
    ) -> (package: KownVoicePackage, report: ExportSanitizationReport) {
        var aggregate = sanitization.enabled ? ExportSanitizationReport.clean : ExportSanitizationReport.bypassed

        func clean(_ input: String) -> String {
            guard !input.isEmpty else { return input }
            let result = ExportSanitizer.sanitize(input, options: sanitization)
            aggregate.merge(result.report)
            return result.text
        }

        let cleanedSamples = samples.map { clean($0) }
        let recomputedMetrics = cleanedSamples.isEmpty
            ? metrics
            : VoiceFingerprintExtractor.extract(from: cleanedSamples)

        let package = KownVoicePackage(
            name: clean(name),
            icon: icon,
            tagline: clean(tagline),
            personaSummary: clean(personaSummary),
            samples: cleanedSamples,
            metrics: recomputedMetrics,
            customCatchphrases: customCatchphrases.map { clean($0) },
            avoidPhrases: avoidPhrases.map { clean($0) },
            toneTags: toneTags.map { clean($0) }
        )
        return (package, aggregate)
    }

    /// 导出为格式化 `.kownvoice` JSON `Data` 与脱敏报告。
    func exportKownVoiceJSONWithReport(
        sanitization: ExportSanitizationOptions = .safeDefault
    ) throws -> (data: Data, report: ExportSanitizationReport) {
        let (pkg, report) = exportKownVoicePackage(sanitization: sanitization)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        let data = try encoder.encode(pkg)
        return (data, report)
    }

    /// 导出为 `.kownvoice` JSON `Data`。
    func exportKownVoiceJSON(
        sanitization: ExportSanitizationOptions = .safeDefault
    ) throws -> Data {
        try exportKownVoiceJSONWithReport(sanitization: sanitization).data
    }

    /// 导出为 UTF-8 `.kownvoice` JSON 文本，便于剪贴板分享或文件保存。
    func exportKownVoiceJSONString(
        sanitization: ExportSanitizationOptions = .safeDefault
    ) throws -> (json: String, report: ExportSanitizationReport) {
        let (data, report) = try exportKownVoiceJSONWithReport(sanitization: sanitization)
        guard let str = String(data: data, encoding: .utf8) else {
            throw KownVoicePackageError.invalidData
        }
        return (str, report)
    }

    /// 从 `.kownvoice` JSON `Data` 导入为全新 UUID 的本地 `CreatorVoiceProfile`。
    static func importKownVoiceJSON(_ data: Data) throws -> CreatorVoiceProfile {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let pkg = try? decoder.decode(KownVoicePackage.self, from: data) else {
            throw KownVoicePackageError.invalidData
        }
        if pkg.schemaVersion > KownVoicePackage.currentSchemaVersion || pkg.schemaVersion <= 0 {
            throw KownVoicePackageError.unsupportedSchemaVersion(pkg.schemaVersion)
        }
        let cleanedName = pkg.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else {
            throw KownVoicePackageError.emptyName
        }

        let normalizedSamples = VoiceFingerprintExtractor.normalizedSamples(pkg.samples)
        let resolvedMetrics = pkg.metrics ?? VoiceFingerprintExtractor.extract(from: normalizedSamples)

        return CreatorVoiceProfile(
            id: UUID(),
            name: cleanedName,
            icon: pkg.icon.isEmpty ? "🎙️" : pkg.icon,
            tagline: pkg.tagline,
            personaSummary: pkg.personaSummary,
            samples: normalizedSamples,
            metrics: resolvedMetrics,
            customCatchphrases: pkg.customCatchphrases,
            avoidPhrases: pkg.avoidPhrases,
            toneTags: pkg.toneTags,
            isBuiltInPreset: false
        )
    }

    /// 从 `.kownvoice` JSON 字符串导入本地 `CreatorVoiceProfile`。
    static func importKownVoiceJSONString(_ jsonString: String) throws -> CreatorVoiceProfile {
        guard let data = jsonString.data(using: .utf8) else {
            throw KownVoicePackageError.invalidData
        }
        return try importKownVoiceJSON(data)
    }
}

extension CreatorVoiceProfileStore {

    /// 导出指定语感档案为脱敏 `.kownvoice` JSON `Data`。
    func exportKownVoiceJSON(
        for profileID: UUID,
        sanitization: ExportSanitizationOptions = .safeDefault
    ) throws -> (data: Data, report: ExportSanitizationReport) {
        guard let target = profile(id: profileID) else {
            throw KownVoicePackageError.invalidData
        }
        return try target.exportKownVoiceJSONWithReport(sanitization: sanitization)
    }

    /// 导入 `.kownvoice` JSON 并立即持久化且选中该语感档案。
    @discardableResult
    func importKownVoiceJSON(_ data: Data) throws -> CreatorVoiceProfile {
        let imported = try CreatorVoiceProfile.importKownVoiceJSON(data)
        profiles.insert(imported, at: 0)
        selectedProfileID = imported.id
        save()
        return imported
    }

    /// 从 JSON 字符串导入 `.kownvoice` 语感档案。
    @discardableResult
    func importKownVoiceJSONString(_ jsonString: String) throws -> CreatorVoiceProfile {
        guard let data = jsonString.data(using: .utf8) else {
            throw KownVoicePackageError.invalidData
        }
        return try importKownVoiceJSON(data)
    }
}
