import Foundation

// MARK: - 目标平台与四档短视频模板

/// 短视频发布目标平台，决定默认画幅、字幕安全区、文案风格与标签格式。
enum ShortVideoPlatform: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case douyin
    case wechatChannels
    case reels
    case bilibili

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .douyin:         return "抖音"
        case .wechatChannels: return "视频号"
        case .reels:          return "Reels"
        case .bilibili:       return "B 站"
        }
    }

    var symbol: String {
        switch self {
        case .douyin:         return "music.note"
        case .wechatChannels: return "play.circle.fill"
        case .reels:          return "film.stack"
        case .bilibili:       return "tv.fill"
        }
    }

    var aspectRatioLabel: String {
        switch self {
        case .douyin, .wechatChannels, .reels:
            return "9:16 竖屏"
        case .bilibili:
            return "16:9 横屏"
        }
    }

    /// 推荐单行最大汉字数（竖屏收紧防边缘遮挡，横屏可略宽但默认统一不超过 14 字）。
    var recommendedMaxSubtitleChars: Int {
        switch self {
        case .douyin, .wechatChannels, .reels: return 14
        case .bilibili:                        return 14
        }
    }

    /// 平台简介推荐最大字符数。
    var maxCaptionLength: Int {
        switch self {
        case .douyin:         return 300
        case .wechatChannels: return 500
        case .reels:          return 400
        case .bilibili:       return 1000
        }
    }

    /// 平台创作节奏提示。
    var pacingTip: String {
        switch self {
        case .douyin:
            return "前 2.5 秒必须抛反常识钩子，每 4 秒切换一次景别或弹出关键词花字。"
        case .wechatChannels:
            return "语速克制沉稳、结论先行，适合中近景口播配大号清晰字幕方便转发。"
        case .reels:
            return "高密度节奏配合利落转场，首帧即呈现视觉核心与英文/双语标题贴片。"
        case .bilibili:
            return "知识区重逻辑闭环与信息密度，适合章节进度条 + 多方论据实证拆解。"
        }
    }
}

/// 四档爆款短视频时长模板：15s 爆点 / 45s 干货 / 90s 深度测评 / 3min B 站知识区。
enum ShortVideoTemplate: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case burst15s
    case tips45s
    case deepReview90s
    case bilibiliKnowledge3Min

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .burst15s:              return "15s 爆点"
        case .tips45s:               return "45s 干货"
        case .deepReview90s:         return "90s 深度测评"
        case .bilibiliKnowledge3Min: return "3min B 站知识区"
        }
    }

    var shortBadge: String {
        switch self {
        case .burst15s:              return "15s"
        case .tips45s:               return "45s"
        case .deepReview90s:         return "90s"
        case .bilibiliKnowledge3Min: return "3min"
        }
    }

    var symbol: String {
        switch self {
        case .burst15s:              return "bolt.fill"
        case .tips45s:               return "sparkles"
        case .deepReview90s:         return "chart.bar.doc.horizontal"
        case .bilibiliKnowledge3Min: return "graduationcap.fill"
        }
    }

    /// 目标标准时长（秒）。
    var targetDurationSeconds: TimeInterval {
        switch self {
        case .burst15s:              return 15
        case .tips45s:               return 45
        case .deepReview90s:         return 90
        case .bilibiliKnowledge3Min: return 180
        }
    }

    /// 推荐完播健康时长区间（秒）。
    var recommendedRangeSeconds: ClosedRange<TimeInterval> {
        switch self {
        case .burst15s:              return 12...19
        case .tips45s:               return 38...55
        case .deepReview90s:         return 75...108
        case .bilibiliKnowledge3Min: return 150...210
        }
    }

    /// 推荐分镜条数。
    var recommendedShotCount: Int {
        switch self {
        case .burst15s:              return 4
        case .tips45s:               return 6
        case .deepReview90s:         return 8
        case .bilibiliKnowledge3Min: return 10
        }
    }

    /// 模板默认推荐平台。
    var defaultPlatform: ShortVideoPlatform {
        switch self {
        case .burst15s:              return .douyin
        case .tips45s:               return .wechatChannels
        case .deepReview90s:         return .douyin
        case .bilibiliKnowledge3Min: return .bilibili
        }
    }

    /// 模板默认口播语速配置。
    var defaultSpeechPace: SpeechPaceProfile {
        switch self {
        case .burst15s:
            return SpeechPaceProfile(chineseCharsPerMinute: 245, englishWordsPerMinute: 175)
        case .tips45s:
            return SpeechPaceProfile(chineseCharsPerMinute: 220, englishWordsPerMinute: 155)
        case .deepReview90s:
            return SpeechPaceProfile(chineseCharsPerMinute: 205, englishWordsPerMinute: 145)
        case .bilibiliKnowledge3Min:
            return SpeechPaceProfile(chineseCharsPerMinute: 195, englishWordsPerMinute: 138)
        }
    }

    /// 模板结构说明。
    var structureSummary: String {
        switch self {
        case .burst15s:
            return "3s 反常识钩子 → 6s 观点冲突反转 → 4s 一句话狠结论 → 2s 互动留白"
        case .tips45s:
            return "3s 黄金钩子 → 7s 痛点破题 → 22s 多方 AI 交锋拆解 → 8s 一句话结论 → 5s 收藏引导"
        case .deepReview90s:
            return "3s 悬念开场 → 12s 评测维度设定 → 48s 多维分歧与实证交锋 → 18s 场景选型建议 → 9s 总结互动"
        case .bilibiliKnowledge3Min:
            return "3s 高能引入 → 20s 底层背景 → 105s 分章节多方 AI 思辨拆解 → 35s 实操框架 → 17s 终极金句与三连"
        }
    }
}

// MARK: - 精准口播语速模型与中英文 WPM 时长测算器

/// 精准口播语速配置：分别控制中文字符语速（CPM）与英文单词语速（WPM），并包含标点气口停顿参数。
struct SpeechPaceProfile: Codable, Hashable, Sendable {
    /// 中文每分钟口播字数（Chars Per Minute）。正常短视频口播约 200~245 字/分。
    var chineseCharsPerMinute: Double
    /// 英文每分钟口播词数（Words Per Minute）。正常英文口播约 140~175 词/分。
    var englishWordsPerMinute: Double
    /// 短停顿标点气口（逗号、顿号、分号），默认 0.16 秒。
    var shortPunctuationPause: TimeInterval
    /// 长停顿标点气口（句号、问号、感叹号、换行），默认 0.34 秒。
    var longPunctuationPause: TimeInterval
    /// 单个数字/缩写 token 的基础发音耗时权重（按等效汉字数计，默认 1.4 字）。
    var numericTokenEquivalentChars: Double

    static let standard = SpeechPaceProfile(
        chineseCharsPerMinute: 220,
        englishWordsPerMinute: 155
    )

    static let brisk = SpeechPaceProfile(
        chineseCharsPerMinute: 255,
        englishWordsPerMinute: 180
    )

    static let calm = SpeechPaceProfile(
        chineseCharsPerMinute: 185,
        englishWordsPerMinute: 130
    )

    init(
        chineseCharsPerMinute: Double = 220,
        englishWordsPerMinute: Double = 155,
        shortPunctuationPause: TimeInterval = 0.16,
        longPunctuationPause: TimeInterval = 0.34,
        numericTokenEquivalentChars: Double = 1.4
    ) {
        self.chineseCharsPerMinute = Self.clampChineseCPM(chineseCharsPerMinute)
        self.englishWordsPerMinute = Self.clampEnglishWPM(englishWordsPerMinute)
        self.shortPunctuationPause = max(0.0, min(0.6, shortPunctuationPause))
        self.longPunctuationPause = max(0.0, min(1.0, longPunctuationPause))
        self.numericTokenEquivalentChars = max(0.5, min(4.0, numericTokenEquivalentChars))
    }

    /// 便捷入口：用统一滑块 WPM 值同步联动中英文真实语速（提词器无级调速使用）。
    /// 基准映射：`220` 对应中文 220 字/分 + 英文 155 词/分。
    init(unifiedWPM: Double) {
        let clamped = Self.clampChineseCPM(unifiedWPM)
        let ratio = 155.0 / 220.0
        self.init(
            chineseCharsPerMinute: clamped,
            englishWordsPerMinute: clamped * ratio
        )
    }

    /// 统一语速指标（与中文 CPM 对齐，供提词器滑块展示）。
    var unifiedWPM: Double {
        get { chineseCharsPerMinute }
        set {
            let clamped = Self.clampChineseCPM(newValue)
            chineseCharsPerMinute = clamped
            englishWordsPerMinute = Self.clampEnglishWPM(clamped * (155.0 / 220.0))
        }
    }

    /// 中文每秒字数。
    var chineseCharsPerSecond: Double { chineseCharsPerMinute / 60.0 }

    /// 英文每秒词数。
    var englishWordsPerSecond: Double { englishWordsPerMinute / 60.0 }

    var paceLabel: String {
        switch chineseCharsPerMinute {
        case ..<185:      return "沉稳慢播"
        case 185..<215:   return "自然干货"
        case 215..<245:   return "标准短视频"
        default:          return "快节奏爆点"
        }
    }

    static func clampChineseCPM(_ value: Double) -> Double {
        guard value.isFinite else { return 220 }
        return max(100, min(360, value))
    }

    static func clampEnglishWPM(_ value: Double) -> Double {
        guard value.isFinite else { return 155 }
        return max(70, min(260, value))
    }
}

/// 单段口播文本的精准语速与分词统计结果。
struct SpeechDurationMetrics: Equatable, Hashable, Sendable {
    let chineseCharCount: Int
    let englishWordCount: Int
    let numericTokenCount: Int
    let shortPauseCount: Int
    let longPauseCount: Int
    let speakingSeconds: TimeInterval
    let pauseSeconds: TimeInterval
    let totalSeconds: TimeInterval

    /// 等效信息量字词总数（中文汉字 + 英文单词 + 数字 token）。
    var totalUnits: Int {
        chineseCharCount + englishWordCount + numericTokenCount
    }

    /// 等效汉字视觉宽度（1 汉字 = 1.0，ASCII 字符 = 0.5，供字幕单行 ≤14 字检查复用）。
    let visualChineseWidth: Double
}

/// 纯函数精准口播语速时长测算器：按中英文真实语速 WPM + 数字音节 + 标点气口精确推算秒数。
enum SpeechDurationEstimator {
    private static let shortPauseChars: Set<Character> = ["，", ",", "、", "；", ";", "：", ":"]
    private static let longPauseChars: Set<Character> = ["。", ".", "！", "!", "？", "?", "\n"]

    /// 精确分析文本的中文字数、英文词数、数字块数、气口停顿数与预测口播时长。
    static func analyze(
        _ text: String,
        pace: SpeechPaceProfile = .standard
    ) -> SpeechDurationMetrics {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return SpeechDurationMetrics(
                chineseCharCount: 0,
                englishWordCount: 0,
                numericTokenCount: 0,
                shortPauseCount: 0,
                longPauseCount: 0,
                speakingSeconds: 0,
                pauseSeconds: 0,
                totalSeconds: 0,
                visualChineseWidth: 0
            )
        }

        var chineseCount = 0
        var englishWordCount = 0
        var numericTokenCount = 0
        var shortPauseCount = 0
        var longPauseCount = 0
        var visualWidth: Double = 0

        enum TokenKind {
            case none
            case latinWord
            case numeric
        }

        var currentToken: TokenKind = .none
        var previousWasPause = false

        func flushToken() {
            switch currentToken {
            case .none:
                break
            case .latinWord:
                englishWordCount += 1
            case .numeric:
                numericTokenCount += 1
            }
            currentToken = .none
        }

        let characters = Array(trimmed)
        for (idx, ch) in characters.enumerated() {
            if isCJKCharacter(ch) {
                flushToken()
                chineseCount += 1
                visualWidth += 1.0
                previousWasPause = false
                continue
            }

            if isASCIILetter(ch) {
                if currentToken == .numeric {
                    // 如 "4o" / "3min" / "15s" 视为带数字后缀的复合词
                    currentToken = .latinWord
                } else if currentToken == .none {
                    currentToken = .latinWord
                }
                visualWidth += 0.5
                previousWasPause = false
                continue
            }

            if isASCIIDigit(ch) {
                if currentToken == .none {
                    currentToken = .numeric
                }
                visualWidth += 0.5
                previousWasPause = false
                continue
            }

            // 小数点、千分位、连接符、缩写撇号处于词/数字内部时不断词
            if (ch == "." || ch == "," || ch == "-" || ch == "'" || ch == "%" || ch == "+") && currentToken != .none {
                let nextIsWordChar: Bool
                if idx + 1 < characters.count {
                    let next = characters[idx + 1]
                    nextIsWordChar = isASCIILetter(next) || isASCIIDigit(next)
                } else {
                    nextIsWordChar = false
                }
                if ch == "%" || ch == "+" || nextIsWordChar {
                    visualWidth += 0.5
                    continue
                }
            }

            flushToken()

            if longPauseChars.contains(ch) {
                // 连续标点（如 "？！"、"..."）只计一次长气口
                if !previousWasPause {
                    longPauseCount += 1
                    previousWasPause = true
                }
                if ch != "\n" { visualWidth += 0.5 }
            } else if shortPauseChars.contains(ch) {
                if !previousWasPause {
                    shortPauseCount += 1
                    previousWasPause = true
                }
                visualWidth += 0.5
            } else if ch.isWhitespace {
                visualWidth += 0.25
            } else {
                visualWidth += 0.5
            }
        }
        flushToken()

        // 末尾句号/感叹号不叠加多余尾气口（镜头切换自带 pauseAfterSeconds）
        if let last = characters.last, longPauseChars.contains(last), longPauseCount > 0 {
            longPauseCount -= 1
        }

        let chineseSeconds = Double(chineseCount) / pace.chineseCharsPerSecond
        let englishSeconds = Double(englishWordCount) / pace.englishWordsPerSecond
        let numericSeconds = (Double(numericTokenCount) * pace.numericTokenEquivalentChars) / pace.chineseCharsPerSecond
        let speakingSeconds = chineseSeconds + englishSeconds + numericSeconds

        // 标点停顿按语速反向微调（快语速停顿略紧，慢语速停顿略舒展）
        let paceFactor = 220.0 / pace.chineseCharsPerMinute
        let clampedFactor = max(0.70, min(1.35, paceFactor))
        let pauseSeconds = (Double(shortPauseCount) * pace.shortPunctuationPause
                            + Double(longPauseCount) * pace.longPunctuationPause) * clampedFactor

        let total = speakingSeconds + pauseSeconds

        return SpeechDurationMetrics(
            chineseCharCount: chineseCount,
            englishWordCount: englishWordCount,
            numericTokenCount: numericTokenCount,
            shortPauseCount: shortPauseCount,
            longPauseCount: longPauseCount,
            speakingSeconds: roundToMilliseconds(speakingSeconds),
            pauseSeconds: roundToMilliseconds(pauseSeconds),
            totalSeconds: roundToMilliseconds(total),
            visualChineseWidth: visualWidth
        )
    }

    /// 估算单段台词的真实口播时长（秒，精确到毫秒）。
    static func estimateSeconds(
        for text: String,
        pace: SpeechPaceProfile = .standard,
        minimumSeconds: TimeInterval = 0.8
    ) -> TimeInterval {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return 0 }
        let metrics = analyze(trimmed, pace: pace)
        return roundToMilliseconds(max(minimumSeconds, metrics.totalSeconds))
    }

    /// 计算文本的视觉等效汉字宽度（用于字幕单行 ≤14 汉字限制校验）。
    static func visualChineseWidth(of text: String) -> Double {
        var width: Double = 0
        for ch in text {
            if isCJKCharacter(ch) {
                width += 1.0
            } else if ch.isWhitespace {
                width += 0.25
            } else {
                width += 0.5
            }
        }
        return width
    }

    /// 按当前语速顺序重算全部镜头的 `index`、`startSeconds`、`endSeconds`。
    /// - 保留手动设置了 `lockedDurationSeconds` 的镜头时长；
    /// - 镜头间保留 `pauseAfterSeconds` 气口过渡（最后一镜不附加尾停顿）。
    static func recalculateTimeline(
        shots: [ShortVideoShot],
        pace: SpeechPaceProfile
    ) -> [ShortVideoShot] {
        var result: [ShortVideoShot] = []
        result.reserveCapacity(shots.count)
        var cursor: TimeInterval = 0

        for (idx, original) in shots.enumerated() {
            var shot = original
            shot.index = idx + 1
            let baseDuration: TimeInterval
            if let locked = shot.lockedDurationSeconds, locked > 0 {
                baseDuration = roundToMilliseconds(locked)
            } else {
                let estimated = estimateSeconds(for: shot.spokenLine, pace: pace, minimumSeconds: 1.0)
                baseDuration = estimated > 0 ? estimated : 1.5
            }
            shot.startSeconds = roundToMilliseconds(cursor)
            shot.endSeconds = roundToMilliseconds(cursor + baseDuration)
            let isLast = (idx == shots.count - 1)
            let gap = isLast ? 0 : max(0, shot.pauseAfterSeconds)
            cursor = roundToMilliseconds(shot.endSeconds + gap)
            result.append(shot)
        }
        return result
    }

    /// 毫秒级四舍五入，避免浮点累加误差（如 3.2000000000000002）。
    static func roundToMilliseconds(_ seconds: TimeInterval) -> TimeInterval {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        return (seconds * 1000.0).rounded() / 1000.0
    }

    /// 判断字符是否为 CJK 汉字或中文全角表意文字。
    static func isCJKCharacter(_ ch: Character) -> Bool {
        for scalar in ch.unicodeScalars {
            let v = scalar.value
            if (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v)
                || (0x20000...0x2A6DF).contains(v) {
                return true
            }
        }
        return false
    }

    static func isASCIILetter(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        let v = scalar.value
        return (0x41...0x5A).contains(v) || (0x61...0x7A).contains(v)
    }

    static func isASCIIDigit(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first, ch.unicodeScalars.count == 1 else { return false }
        return (0x30...0x39).contains(scalar.value)
    }
}

// MARK: - 封面方案、黄金前 3 秒钩子与分镜行模型

/// 3 个封面大字备选方案（悬念反差 / 多 AI 对决 / 痛点结论）。
struct ShortVideoCoverHeadline: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 方案风格标签，例如「反常识悬念」「多 AI 交锋」「结论直给」。
    var styleLabel: String
    /// 封面主大字（建议 8~14 字，双行醒目）。
    var mainTitle: String
    /// 封面副标补充。
    var subtitle: String
    /// 角标贴纸文案，例如「实测 4 个 AI」「30 秒讲透」。
    var badgeText: String
    var isSelected: Bool

    init(
        id: UUID = UUID(),
        styleLabel: String,
        mainTitle: String,
        subtitle: String = "",
        badgeText: String = "",
        isSelected: Bool = false
    ) {
        self.id = id
        self.styleLabel = styleLabel
        self.mainTitle = mainTitle
        self.subtitle = subtitle
        self.badgeText = badgeText
        self.isSelected = isSelected
    }
}

/// 黄金前 3 秒视听钩子：决定划走率与首屏完播。
struct ShortVideoOpeningHook: Codable, Hashable, Sendable {
    /// 首帧视觉动作/画面冲击提示。
    var visualCue: String
    /// 首帧音效与节奏提示（如「咔嚓转场 + 低音重击」）。
    var audioCue: String
    /// 开场黄金 3 秒口播台词。
    var spokenLine: String
    /// 屏幕正中大号花字贴片。
    var onScreenTitle: String
    /// 钩子目标时长（默认 3.0 秒）。
    var targetSeconds: TimeInterval

    init(
        visualCue: String,
        audioCue: String,
        spokenLine: String,
        onScreenTitle: String,
        targetSeconds: TimeInterval = 3.0
    ) {
        self.visualCue = visualCue
        self.audioCue = audioCue
        self.spokenLine = spokenLine
        self.onScreenTitle = onScreenTitle
        self.targetSeconds = max(1.5, min(5.0, targetSeconds))
    }
}

/// 分镜在叙事弧线中的角色定位。
enum ShortVideoShotRole: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case hook
    case setup
    case clash
    case evidence
    case takeaway
    case cta

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hook:     return "黄金开场"
        case .setup:    return "痛点铺垫"
        case .clash:    return "AI 交锋"
        case .evidence: return "论据拆解"
        case .takeaway: return "一句话结论"
        case .cta:      return "互动收尾"
        }
    }

    var symbol: String {
        switch self {
        case .hook:     return "flame.fill"
        case .setup:    return "questionmark.bubble.fill"
        case .clash:    return "bolt.horizontal.circle.fill"
        case .evidence: return "magnifyingglass.circle.fill"
        case .takeaway: return "checkmark.seal.fill"
        case .cta:      return "hand.thumbsup.fill"
        }
    }
}

/// 分镜景别预设。
enum ShortVideoCameraFraming: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case extremeCloseUp
    case closeUp
    case mediumCloseUp
    case mediumShot
    case splitComparison
    case bRollInsert
    case overShoulder

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .extremeCloseUp:  return "大特写"
        case .closeUp:         return "近景特写"
        case .mediumCloseUp:   return "中近景"
        case .mediumShot:      return "中景"
        case .splitComparison: return "双屏对比"
        case .bRollInsert:     return "录屏/B-Roll"
        case .overShoulder:    return "桌面俯拍"
        }
    }

    var shootingTip: String {
        switch self {
        case .extremeCloseUp:  return "直视镜头微前倾，制造压迫感与停顿悬念"
        case .closeUp:         return "肩部以上构图，适合重音强调与反转金句"
        case .mediumCloseUp:   return "胸口以上带自然手势，最适合干货口播"
        case .mediumShot:      return "腰部以上构图，适合展开对比与总结收尾"
        case .splitComparison: return "画面左右/上下弹出多家 AI 观点卡做视觉对撞"
        case .bRollInsert:     return "切入实测录屏、数据图表或截图高亮重点"
        case .overShoulder:    return "俯拍手机/电脑操作画面增强真实实测感"
        }
    }
}

/// 结构化分镜行：`[起止秒数 | 景别与画面提示 | 口播台词 | 屏幕花字/音效]`。
struct ShortVideoShot: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 1-based 镜号。
    var index: Int
    var role: ShortVideoShotRole
    /// 本镜开始时间（秒，精确到毫秒）。
    var startSeconds: TimeInterval
    /// 本镜结束时间（秒，精确到毫秒）。
    var endSeconds: TimeInterval
    /// 景别类型。
    var framing: ShortVideoCameraFraming
    /// 景别与画面动作提示。
    var visualPrompt: String
    /// 口播台词正文。
    var spokenLine: String
    /// 屏幕花字（重点大字贴片）。
    var onScreenText: String
    /// 音效 / BGM 节拍提示。
    var soundEffect: String
    /// 镜头后气口停顿（秒，默认 0.25s）。
    var pauseAfterSeconds: TimeInterval
    /// 多模型交锋场景下的来源标注（如 `GPT-4o` / `Claude` / `AI A`）。
    var speakerTag: String?
    /// 若用户手动锁定本镜秒数则优先使用；为 nil 时按语速实时自动测算。
    var lockedDurationSeconds: TimeInterval?

    init(
        id: UUID = UUID(),
        index: Int = 1,
        role: ShortVideoShotRole = .setup,
        startSeconds: TimeInterval = 0,
        endSeconds: TimeInterval = 3.0,
        framing: ShortVideoCameraFraming = .mediumCloseUp,
        visualPrompt: String = "",
        spokenLine: String,
        onScreenText: String = "",
        soundEffect: String = "",
        pauseAfterSeconds: TimeInterval = 0.25,
        speakerTag: String? = nil,
        lockedDurationSeconds: TimeInterval? = nil
    ) {
        self.id = id
        self.index = max(1, index)
        self.role = role
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = max(self.startSeconds, endSeconds)
        self.framing = framing
        self.visualPrompt = visualPrompt
        self.spokenLine = spokenLine
        self.onScreenText = onScreenText
        self.soundEffect = soundEffect
        self.pauseAfterSeconds = max(0, min(2.0, pauseAfterSeconds))
        self.speakerTag = speakerTag
        self.lockedDurationSeconds = lockedDurationSeconds
    }

    /// 本镜持续秒数。
    var durationSeconds: TimeInterval {
        SpeechDurationEstimator.roundToMilliseconds(max(0, endSeconds - startSeconds))
    }

    /// 可读时间段标签，如 `00:00 - 00:03`。
    var timeRangeLabel: String {
        "\(Self.formatShortClock(startSeconds)) - \(Self.formatShortClock(endSeconds))"
    }

    /// 精确含小数时间段标签，如 `00:00.0 - 00:03.2`。
    var preciseTimeRangeLabel: String {
        "\(Self.formatPreciseClock(startSeconds)) - \(Self.formatPreciseClock(endSeconds))"
    }

    /// 景别 + 画面提示合并摘要。
    var framingAndVisualSummary: String {
        let prompt = visualPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if prompt.isEmpty { return framing.displayName }
        return "[\(framing.displayName)] \(prompt)"
    }

    /// 屏幕花字 + 音效合并摘要。
    var overlayAndAudioSummary: String {
        let text = onScreenText.trimmingCharacters(in: .whitespacesAndNewlines)
        let sfx = soundEffect.trimmingCharacters(in: .whitespacesAndNewlines)
        switch (text.isEmpty, sfx.isEmpty) {
        case (false, false): return "花字：\(text) · 音效：\(sfx)"
        case (false, true):  return "花字：\(text)"
        case (true, false):  return "音效：\(sfx)"
        case (true, true):   return "无花字 / 自然人声"
        }
    }

    static func formatShortClock(_ seconds: TimeInterval) -> String {
        let clamped = max(0, Int(seconds.rounded()))
        let mins = clamped / 60
        let secs = clamped % 60
        return String(format: "%02d:%02d", mins, secs)
    }

    static func formatPreciseClock(_ seconds: TimeInterval) -> String {
        let clamped = max(0, seconds)
        let mins = Int(clamped) / 60
        let secs = clamped - Double(mins * 60)
        return String(format: "%02d:%04.1f", mins, secs)
    }
}

// MARK: - 字幕时间轴条目与视频发布文案标签包模型

/// 呼吸短句切分后的单条时间轴字幕（供 SRT / WebVTT 导出与提词器高亮共用）。
struct SubtitleCue: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 1-based 字幕序号。
    var index: Int
    /// 对应来源分镜号（1-based）。
    var shotIndex: Int
    var startSeconds: TimeInterval
    var endSeconds: TimeInterval
    var text: String
    var speakerTag: String?

    init(
        id: UUID = UUID(),
        index: Int,
        shotIndex: Int,
        startSeconds: TimeInterval,
        endSeconds: TimeInterval,
        text: String,
        speakerTag: String? = nil
    ) {
        self.id = id
        self.index = max(1, index)
        self.shotIndex = max(1, shotIndex)
        self.startSeconds = max(0, startSeconds)
        self.endSeconds = max(self.startSeconds, endSeconds)
        self.text = text
        self.speakerTag = speakerTag
    }

    var durationSeconds: TimeInterval {
        SpeechDurationEstimator.roundToMilliseconds(max(0, endSeconds - startSeconds))
    }
}

/// 视频发布配套简介文案与热门标签包。
struct ShortVideoPublishPack: Codable, Hashable, Sendable {
    var platform: ShortVideoPlatform
    /// 3 个可直接粘贴的视频标题备选。
    var titleOptions: [String]
    /// 视频简介正文（含钩子摘要 + 互动提问）。
    var caption: String
    /// 热门话题标签列表（不重复，统一带 `#` 前缀）。
    var hashtags: [String]
    /// 置顶评论引导话术（拉高评论率与复播）。
    var pinnedComment: String
    /// 平台发布实操提示。
    var platformTips: [String]

    init(
        platform: ShortVideoPlatform,
        titleOptions: [String],
        caption: String,
        hashtags: [String],
        pinnedComment: String,
        platformTips: [String] = []
    ) {
        self.platform = platform
        self.titleOptions = titleOptions
        self.caption = caption
        self.hashtags = hashtags
        self.pinnedComment = pinnedComment
        self.platformTips = platformTips
    }

    /// 完整可一键粘贴的「简介 + 话题标签」文本。
    var fullPublishText: String {
        let tagLine = hashtags.joined(separator: " ")
        if tagLine.isEmpty { return caption }
        return "\(caption)\n\n\(tagLine)"
    }
}

// MARK: - 短视频分镜脚本工程主模型

/// 短视频分镜脚本工程：整合目标平台、四档模板、3 个封面大字、黄金前 3 秒钩子、结构化分镜表与语速测算。
struct ShortVideoScriptProject: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var topic: String
    var platform: ShortVideoPlatform
    var template: ShortVideoTemplate
    var pace: SpeechPaceProfile
    /// 3 个封面大字方案。
    var coverHeadlines: [ShortVideoCoverHeadline]
    /// 黄金前 3 秒视听钩子。
    var openingHook: ShortVideoOpeningHook
    /// 结构化分镜行。
    var shots: [ShortVideoShot]
    /// 可选视频发布简介与标签包。
    var publishPack: ShortVideoPublishPack?
    /// 原始素材来源说明（如多模型议会 / 单模型回答）。
    var sourceSummary: String
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String,
        topic: String,
        platform: ShortVideoPlatform? = nil,
        template: ShortVideoTemplate = .tips45s,
        pace: SpeechPaceProfile? = nil,
        coverHeadlines: [ShortVideoCoverHeadline],
        openingHook: ShortVideoOpeningHook,
        shots: [ShortVideoShot],
        publishPack: ShortVideoPublishPack? = nil,
        sourceSummary: String = "",
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        let resolvedPace = pace ?? template.defaultSpeechPace
        self.id = id
        self.title = title
        self.topic = topic
        self.platform = platform ?? template.defaultPlatform
        self.template = template
        self.pace = resolvedPace
        self.coverHeadlines = coverHeadlines
        self.openingHook = openingHook
        self.shots = SpeechDurationEstimator.recalculateTimeline(shots: shots, pace: resolvedPace)
        self.publishPack = publishPack
        self.sourceSummary = sourceSummary
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 总预计口播成片时长（秒）。
    var totalDurationSeconds: TimeInterval {
        shots.last?.endSeconds ?? 0
    }

    /// 格式化总时长，如 `00:45` 或 `03:00`。
    var formattedTotalDuration: String {
        ShortVideoShot.formatShortClock(totalDurationSeconds)
    }

    /// 精确格式化总时长，如 `44.6s`。
    var formattedTotalSecondsShort: String {
        String(format: "%.1fs", totalDurationSeconds)
    }

    /// 相对当前模板目标时长的偏差秒数（正数偏长，负数偏短）。
    var durationDeltaFromTemplate: TimeInterval {
        SpeechDurationEstimator.roundToMilliseconds(totalDurationSeconds - template.targetDurationSeconds)
    }

    /// 当前总时长是否落在所选模板的健康完播区间内。
    var isWithinTemplateBudget: Bool {
        template.recommendedRangeSeconds.contains(totalDurationSeconds)
    }

    /// 合并所有分镜口播台词后的整体语速统计。
    var aggregateSpeechMetrics: SpeechDurationMetrics {
        let joined = shots.map(\.spokenLine).joined(separator: "\n")
        return SpeechDurationEstimator.analyze(joined, pace: pace)
    }

    /// 当前选中的封面方案（默认第 1 个）。
    var selectedCoverHeadline: ShortVideoCoverHeadline? {
        coverHeadlines.first(where: \.isSelected) ?? coverHeadlines.first
    }

    /// 全片纯口播台词拼接（用于提词器整稿校验与导出）。
    var fullSpokenScript: String {
        shots
            .map { $0.spokenLine.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
    }

    /// 按当前 `pace` 原地重算全片分镜时间轴，并同步更新时间。
    mutating func recalculateTimeline(now: Date = Date()) {
        shots = SpeechDurationEstimator.recalculateTimeline(shots: shots, pace: pace)
        updatedAt = now
    }

    /// 返回按指定语速重算时间轴后的新工程副本。
    func recalculated(with newPace: SpeechPaceProfile? = nil) -> ShortVideoScriptProject {
        var copy = self
        if let newPace {
            copy.pace = newPace
        }
        copy.recalculateTimeline()
        return copy
    }

    /// 切换选中某个封面方案。
    mutating func selectCoverHeadline(id: UUID) {
        guard coverHeadlines.contains(where: { $0.id == id }) else { return }
        for idx in coverHeadlines.indices {
            coverHeadlines[idx].isSelected = (coverHeadlines[idx].id == id)
        }
        updatedAt = Date()
    }

    /// 切换目标模板并同步默认语速（保留现有台词，自动重算每镜秒数）。
    mutating func applyTemplate(_ newTemplate: ShortVideoTemplate, syncDefaultPace: Bool = true) {
        template = newTemplate
        if syncDefaultPace {
            pace = newTemplate.defaultSpeechPace
        }
        recalculateTimeline()
    }
}
