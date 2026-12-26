import Foundation

// MARK: - 跨平台短内容规格

/// 支持的短内容 / 串推社交平台及其字符计量规则。
enum SocialThreadPlatform: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    /// X (Twitter)：标准 280 权重字符（CJK/全角/Emoji = 2，ASCII = 1，URL 固定 23 权重）。
    case x
    /// Meta Threads：500 字符上限。
    case threads
    /// 微博短帖：140 字不折叠黄金展示上限。
    case weibo
    /// 即刻短帖：300 字卡片信息密度黄金上限。
    case jike

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .x: return "X (Twitter)"
        case .threads: return "Threads"
        case .weibo: return "微博"
        case .jike: return "即刻"
        }
    }

    var shortLabel: String {
        switch self {
        case .x: return "X 串推"
        case .threads: return "Threads"
        case .weibo: return "微博短帖"
        case .jike: return "即刻动态"
        }
    }

    var systemImage: String {
        switch self {
        case .x: return "text.bubble.fill"
        case .threads: return "at"
        case .weibo: return "flame.fill"
        case .jike: return "bolt.circle.fill"
        }
    }

    /// 平台单楼上限（X 为权重单位，其余平台为标准字数）。
    var maxCharacterLimit: Int {
        switch self {
        case .x: return 280
        case .threads: return 500
        case .weibo: return 140
        case .jike: return 300
        }
    }

    /// 计量单位中文文案。
    var unitLabel: String {
        switch self {
        case .x: return "权重"
        case .threads, .weibo, .jike: return "字"
        }
    }

    /// 是否启用 X 加权字符计量（CJK = 2 / ASCII = 1 / URL = 23）。
    var usesXWeightedCounting: Bool {
        self == .x
    }

    /// URL 固定计费权重（仅 X 固定按 t.co 23 字符计费；其余平台按原文计数）。
    var fixedURLWeight: Int? {
        self == .x ? 23 : nil
    }

    /// 平台默认推荐楼层编号样式。
    var recommendedNumberingStyle: SocialThreadNumberingStyle {
        switch self {
        case .x: return .spoolSlash
        case .threads: return .slashTotal
        case .weibo: return .bracketed
        case .jike: return .slashTotal
        }
    }

    /// 整串复制时的默认分隔线。
    var defaultCopySeparator: String {
        switch self {
        case .x, .threads: return "\n\n---\n\n"
        case .weibo, .jike: return "\n\n——————\n\n"
        }
    }
}

// MARK: - 楼层编号样式

/// 串推各楼层的序号后缀 / 标记样式。
enum SocialThreadNumberingStyle: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    /// `1/N`（如 `1/5`、`2/5`）。
    case slashTotal
    /// `🧵 1/`（首楼 `🧵 1/`，后续楼层 `2/`、`3/`）。
    case spoolSlash
    /// `[1/N]`（微博 / 即刻常见楼层标签，如 `[1/5]`）。
    case bracketed
    /// 无编号。
    case none

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .slashTotal: return "1/N"
        case .spoolSlash: return "🧵 1/"
        case .bracketed: return "[1/N]"
        case .none: return "无编号"
        }
    }

    /// 生成指定楼层（1-based）的编号标签本身（不含前导空格）。
    func badgeText(index: Int, total: Int) -> String {
        let safeIndex = max(1, index)
        let safeTotal = max(safeIndex, total)
        switch self {
        case .slashTotal:
            return "\(safeIndex)/\(safeTotal)"
        case .spoolSlash:
            return safeIndex == 1 ? "🧵 1/" : "\(safeIndex)/"
        case .bracketed:
            return "[\(safeIndex)/\(safeTotal)]"
        case .none:
            return ""
        }
    }

    /// 生成追加到楼层正文末尾的完整后缀（含前导空格；无编号时返回空串）。
    func appendedSuffix(index: Int, total: Int) -> String {
        let badge = badgeText(index: index, total: total)
        guard !badge.isEmpty else { return "" }
        return " \(badge)"
    }

    /// 计算该楼层编号后缀在目标平台下占用的精确字符/权重预算。
    func reservedWeight(index: Int, total: Int, platform: SocialThreadPlatform) -> Int {
        let suffix = appendedSuffix(index: index, total: total)
        guard !suffix.isEmpty else { return 0 }
        return SocialThreadCharacterMeter.measureBody(suffix, platform: platform).weightedLength
    }
}

// MARK: - X 加权字符精准计量引擎

/// 单楼字符与权重计量明细。
struct SocialThreadMeterResult: Equatable, Hashable, Sendable {
    /// 正文 + 楼层后缀的总计量值。
    let weightedLength: Int
    /// 仅正文的计量值。
    let bodyWeightedLength: Int
    /// 仅楼层编号后缀的计量值。
    let suffixWeightedLength: Int
    /// 目标平台上限。
    let maxAllowed: Int
    /// 检测到的 URL 个数（X 下每个 URL 固定按 23 权重计费）。
    let urlCount: Int
    /// 宽字符（CJK / 全角符号）计数。
    let cjkCount: Int
    /// 窄字符（ASCII / 拉丁单宽）计数。
    let asciiCount: Int
    /// Emoji 簇计数。
    let emojiCount: Int

    /// 剩余可用额度（超限时为负数）。
    var remaining: Int { maxAllowed - weightedLength }

    /// 是否超出平台上限。
    var isOverLimit: Bool { weightedLength > maxAllowed }

    /// 进度比例（0.0 ~ >1.0）。
    var usageRatio: Double {
        guard maxAllowed > 0 else { return 0 }
        return Double(weightedLength) / Double(maxAllowed)
    }

    /// 超出的字符/权重数（未超限时为 0）。
    var overflowAmount: Int {
        max(0, weightedLength - maxAllowed)
    }

    /// 紧凑的统计摘要文案（供编辑器单楼状态条展示）。
    func statusSummary(platform: SocialThreadPlatform) -> String {
        if isOverLimit {
            return "超出 \(overflowAmount) \(platform.unitLabel)（\(weightedLength)/\(maxAllowed)）"
        }
        return "\(weightedLength)/\(maxAllowed) \(platform.unitLabel)"
    }
}

/// 跨平台字符计量引擎。
///
/// X (Twitter) 规则遵循 twitter-text v3 加权规范：
/// - `http://` / `https://` / `www.` 链接统一按固定 **23** 权重字符计费（不吞末尾标点）；
/// - CJK 汉字、全角标点、日韩文字与 Emoji 按 **2** 权重计费；
/// - ASCII 与拉丁单宽字符按 **1** 权重计费。
/// Threads / 微博 / 即刻按标准扩展字素簇（`Character`）精确计量。
enum SocialThreadCharacterMeter {
    /// X 平台 t.co 短链固定权重。
    static let xFixedURLWeight: Int = 23

    /// URL 匹配正则：捕获 `https?://...` 与 `www.xxx.yy/...`，避开空白与常见中文/英文闭合括号。
    private static let urlRegexPattern = #"(?:https?://|www\.)[^\s\u{3000}<>"'`）)】」』》]+"#

    /// 末尾可能粘连在 URL 后的标点（不应被当作 URL 的一部分）。
    private static let trailingURLPunctuation: Set<Character> = [
        ".", ",", "!", "?", ";", ":", ")", "]", "}", "'", "\"",
        "。", "，", "！", "？", "；", "：", "、", "）", "】", "」", "』", "》"
    ]

    /// 在给定文本中查找所有规范化后的 URL 区间（UTF-16 排序，互不重叠）。
    static func detectURLRanges(in text: String) -> [Range<String.Index>] {
        guard !text.isEmpty,
              let regex = try? NSRegularExpression(pattern: urlRegexPattern, options: [.caseInsensitive]) else {
            return []
        }
        let nsRange = NSRange(text.startIndex..<text.endIndex, in: text)
        let matches = regex.matches(in: text, options: [], range: nsRange)
        var results: [Range<String.Index>] = []
        results.reserveCapacity(matches.count)

        for match in matches {
            guard let rawRange = Range(match.range, in: text) else { continue }
            var end = rawRange.upperBound
            while end > rawRange.lowerBound {
                let prev = text.index(before: end)
                let ch = text[prev]
                if trailingURLPunctuation.contains(ch) {
                    // 若是圆括号，仅当 URL 内部括号不配对时才剥离右括号（兼容 Wikipedia URL）
                    if ch == ")" {
                        let slice = text[rawRange.lowerBound..<end]
                        let opens = slice.filter { $0 == "(" }.count
                        let closes = slice.filter { $0 == ")" }.count
                        if opens >= closes { break }
                    }
                    end = prev
                } else {
                    break
                }
            }
            if end > rawRange.lowerBound {
                results.append(rawRange.lowerBound..<end)
            }
        }
        return results
    }

    /// 计量纯正文（不含楼层编号后缀）。
    static func measureBody(
        _ body: String,
        platform: SocialThreadPlatform
    ) -> SocialThreadMeterResult {
        measure(body: body, platform: platform, index: 1, total: 1, numbering: .none)
    }

    /// 计量指定楼层（含楼层编号后缀）的精确权重与字符分布。
    static func measure(
        body: String,
        platform: SocialThreadPlatform,
        index: Int,
        total: Int,
        numbering: SocialThreadNumberingStyle
    ) -> SocialThreadMeterResult {
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let suffix = trimmedBody.isEmpty ? "" : numbering.appendedSuffix(index: index, total: total)

        let bodyMetrics = analyzeSegment(body, platform: platform)
        let suffixMetrics = suffix.isEmpty
            ? SegmentMetrics.zero
            : analyzeSegment(suffix, platform: platform)

        return SocialThreadMeterResult(
            weightedLength: bodyMetrics.weight + suffixMetrics.weight,
            bodyWeightedLength: bodyMetrics.weight,
            suffixWeightedLength: suffixMetrics.weight,
            maxAllowed: platform.maxCharacterLimit,
            urlCount: bodyMetrics.urlCount,
            cjkCount: bodyMetrics.cjkCount + suffixMetrics.cjkCount,
            asciiCount: bodyMetrics.asciiCount + suffixMetrics.asciiCount,
            emojiCount: bodyMetrics.emojiCount + suffixMetrics.emojiCount
        )
    }

    /// 计算单个字符在 X 平台下的权重（1 或 2）。
    static func xWeight(of character: Character) -> Int {
        if isEmojiCharacter(character) {
            return 2
        }
        // twitter-text v3：所有 scalar 均位于单宽范围内才计 1，否则计 2（CJK / 全角等）
        for scalar in character.unicodeScalars {
            if !isSingleWeightScalar(scalar.value) {
                return 2
            }
        }
        return 1
    }

    /// 判断标量是否属于 X 规范的单宽字符区间（权重 1）。
    private static func isSingleWeightScalar(_ value: UInt32) -> Bool {
        switch value {
        case 0x0000...0x10FF:
            return true
        case 0x2000...0x200D:
            return true
        case 0x2010...0x201F:
            return true
        case 0x2032...0x2037:
            return true
        default:
            return false
        }
    }

    /// 判断字符是否为 Emoji 呈现簇（含组合 Emoji、国旗、肤色修饰符）。
    static func isEmojiCharacter(_ character: Character) -> Bool {
        let scalars = character.unicodeScalars
        guard let first = scalars.first else { return false }
        if scalars.contains(where: { $0.properties.isEmojiPresentation }) {
            return true
        }
        if scalars.count > 1,
           scalars.contains(where: { $0.value == 0xFE0F || $0.value == 0x200D || $0.value == 0x20E3 }),
           first.properties.isEmoji {
            return true
        }
        // 区域指示符国旗（如 🇨🇳、🇺🇸）
        if (0x1F1E6...0x1F1FF).contains(first.value) {
            return true
        }
        return false
    }

    /// 判断字符是否为 CJK / 全角东亚宽字符。
    static func isCJKOrFullwidth(_ character: Character) -> Bool {
        guard !isEmojiCharacter(character) else { return false }
        return character.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x2E80...0x2EFF, // CJK 部首补充
                 0x3000...0x303F, // CJK 标点
                 0x3040...0x30FF, // 日文假名
                 0x3400...0x4DBF, // CJK 扩展 A
                 0x4E00...0x9FFF, // CJK 基本汉字
                 0xAC00...0xD7AF, // 韩文音节
                 0xF900...0xFAFF, // CJK 兼容汉字
                 0xFE30...0xFE4F, // CJK 兼容形式
                 0xFF00...0xFFEF, // 全角 ASCII / 标点
                 0x20000...0x2CEAF: // CJK 扩展 B~E
                return true
            default:
                return false
            }
        }
    }

    private struct SegmentMetrics {
        var weight: Int = 0
        var urlCount: Int = 0
        var cjkCount: Int = 0
        var asciiCount: Int = 0
        var emojiCount: Int = 0

        static let zero = SegmentMetrics()
    }

    private static func analyzeSegment(_ text: String, platform: SocialThreadPlatform) -> SegmentMetrics {
        guard !text.isEmpty else { return .zero }

        var metrics = SegmentMetrics()
        let urlRanges = detectURLRanges(in: text)
        metrics.urlCount = urlRanges.count

        if !platform.usesXWeightedCounting {
            // Threads / 微博 / 即刻：按标准字符数计量，仍统计 CJK / ASCII / Emoji 供信息栏展示
            metrics.weight = text.count
            for ch in text {
                if isEmojiCharacter(ch) {
                    metrics.emojiCount += 1
                } else if isCJKOrFullwidth(ch) {
                    metrics.cjkCount += 1
                } else if ch.isASCII {
                    metrics.asciiCount += 1
                }
            }
            return metrics
        }

        // X 加权计量：每个 URL 固定 23 权重，其余片段逐字按 CJK=2 / Emoji=2 / ASCII=1 累加
        var cursor = text.startIndex
        for range in urlRanges {
            if cursor < range.lowerBound {
                accumulateNonURL(text[cursor..<range.lowerBound], into: &metrics)
            }
            metrics.weight += xFixedURLWeight
            cursor = range.upperBound
        }
        if cursor < text.endIndex {
            accumulateNonURL(text[cursor..<text.endIndex], into: &metrics)
        }
        return metrics
    }

    private static func accumulateNonURL(_ slice: Substring, into metrics: inout SegmentMetrics) {
        for ch in slice {
            let w = xWeight(of: ch)
            metrics.weight += w
            if isEmojiCharacter(ch) {
                metrics.emojiCount += 1
            } else if isCJKOrFullwidth(ch) {
                metrics.cjkCount += 1
            } else if w == 1 {
                metrics.asciiCount += 1
            }
        }
    }
}

// MARK: - 首推 Hook 吸引力评分与备选钩子模型

/// 首推黄金钩子（0–100）多维评分结果。
struct SocialThreadHookAnalysis: Codable, Hashable, Sendable {
    enum Grade: String, Codable, Hashable, Sendable {
        /// 85–100：爆款潜质
        case viral
        /// 70–84：强吸引力
        case strong
        /// 50–69：稳健可读
        case solid
        /// 0–49：平淡需优化
        case needsHook

        var label: String {
            switch self {
            case .viral: return "爆款潜质"
            case .strong: return "强钩子"
            case .solid: return "可发布"
            case .needsHook: return "偏平淡"
            }
        }
    }

    /// 综合得分（0...100）。
    var score: Int
    /// 评级档位。
    var grade: Grade
    /// 悬念感得分（0...35）。
    var suspenseScore: Int
    /// 数字对比得分（0...30）。
    var numericContrastScore: Int
    /// 反常识 / 冲突张力得分（0...25）。
    var counterIntuitiveScore: Int
    /// 节奏简洁度得分（0...10）。
    var punchinessScore: Int
    /// 命中的优势标签（如「含数字对比」「制造悬念」）。
    var highlights: [String]
    /// 可执行优化建议。
    var suggestions: [String]

    init(
        score: Int,
        suspenseScore: Int,
        numericContrastScore: Int,
        counterIntuitiveScore: Int,
        punchinessScore: Int,
        highlights: [String] = [],
        suggestions: [String] = []
    ) {
        let clamped = min(100, max(0, score))
        self.score = clamped
        self.grade = Self.grade(for: clamped)
        self.suspenseScore = min(35, max(0, suspenseScore))
        self.numericContrastScore = min(30, max(0, numericContrastScore))
        self.counterIntuitiveScore = min(25, max(0, counterIntuitiveScore))
        self.punchinessScore = min(10, max(0, punchinessScore))
        self.highlights = highlights
        self.suggestions = suggestions
    }

    static func grade(for score: Int) -> Grade {
        switch score {
        case 85...: return .viral
        case 70..<85: return .strong
        case 50..<70: return .solid
        default: return .needsHook
        }
    }
}

/// 一键备选开篇 Hook 方案（共 3 套：悬念、数字对比、反常识）。
struct SocialThreadHookCandidate: Identifiable, Codable, Hashable, Sendable {
    enum Style: String, CaseIterable, Codable, Hashable, Sendable {
        case suspense
        case numericContrast
        case counterIntuitive

        var title: String {
            switch self {
            case .suspense: return "悬念留白"
            case .numericContrast: return "数字对比"
            case .counterIntuitive: return "反常识暴击"
            }
        }

        var symbol: String {
            switch self {
            case .suspense: return "sparkles"
            case .numericContrast: return "chart.bar.fill"
            case .counterIntuitive: return "bolt.fill"
            }
        }
    }

    let id: UUID
    var style: Style
    var text: String
    var analysis: SocialThreadHookAnalysis

    init(
        id: UUID = UUID(),
        style: Style,
        text: String,
        analysis: SocialThreadHookAnalysis
    ) {
        self.id = id
        self.style = style
        self.text = text
        self.analysis = analysis
    }
}

// MARK: - 串推单楼与草稿模型

/// 串推中的单个楼层。
struct SocialThreadPost: Identifiable, Codable, Hashable, Sendable {
    enum Role: String, Codable, Hashable, Sendable {
        /// 首推开篇钩子。
        case hook
        /// 常规正文楼层。
        case body
        /// 多模型议会 / 对比中的单 AI 犀利观点楼层。
        case aiStance
        /// 尾楼 TL;DR 总结与互动引导。
        case closingCTA

        var badgeLabel: String {
            switch self {
            case .hook: return "首推 Hook"
            case .body: return "正文"
            case .aiStance: return "AI 观点"
            case .closingCTA: return "TL;DR 互动"
            }
        }
    }

    let id: UUID
    var role: Role
    /// 可选发言者 / 模型标签（例如「GPT-4o」「Claude」「主席裁决」）。
    var speakerLabel: String?
    /// 楼层正文（不含自动拼接的楼层后缀）。
    var body: String

    init(
        id: UUID = UUID(),
        role: Role = .body,
        speakerLabel: String? = nil,
        body: String
    ) {
        self.id = id
        self.role = role
        self.speakerLabel = speakerLabel
        self.body = body
    }

    /// 渲染带楼层编号后缀的最终可发布文本。
    func renderedText(
        index: Int,
        total: Int,
        numbering: SocialThreadNumberingStyle
    ) -> String {
        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let suffix = numbering.appendedSuffix(index: index, total: total)
        return trimmed + suffix
    }

    /// 计量当前楼层（含后缀）在目标平台下的精准权重/字符状态。
    func meter(
        platform: SocialThreadPlatform,
        index: Int,
        total: Int,
        numbering: SocialThreadNumberingStyle
    ) -> SocialThreadMeterResult {
        SocialThreadCharacterMeter.measure(
            body: body,
            platform: platform,
            index: index,
            total: total,
            numbering: numbering
        )
    }
}

/// 跨平台串推 / 短帖完整草稿。
struct SocialThreadDraft: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var title: String
    var authorName: String
    var authorHandle: String
    var platform: SocialThreadPlatform
    var numberingStyle: SocialThreadNumberingStyle
    var posts: [SocialThreadPost]
    var hookAnalysis: SocialThreadHookAnalysis?
    var hookCandidates: [SocialThreadHookCandidate]
    /// 是否默认开启 SafeShare 脱敏保护（手机号/邮箱/身份证/银行卡/人名/API Key）。
    var sanitizePII: Bool
    var createdAt: Date
    var updatedAt: Date

    init(
        id: UUID = UUID(),
        title: String = "Kown 串推草稿",
        authorName: String = "Kown 智囊团",
        authorHandle: String = "@kown_ai",
        platform: SocialThreadPlatform = .x,
        numberingStyle: SocialThreadNumberingStyle? = nil,
        posts: [SocialThreadPost] = [],
        hookAnalysis: SocialThreadHookAnalysis? = nil,
        hookCandidates: [SocialThreadHookCandidate] = [],
        sanitizePII: Bool = true,
        createdAt: Date = Date(),
        updatedAt: Date = Date()
    ) {
        self.id = id
        self.title = title
        self.authorName = authorName
        self.authorHandle = authorHandle
        self.platform = platform
        self.numberingStyle = numberingStyle ?? platform.recommendedNumberingStyle
        self.posts = posts
        self.hookAnalysis = hookAnalysis
        self.hookCandidates = hookCandidates
        self.sanitizePII = sanitizePII
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// 获取指定楼层（0-based）的计量结果。
    func meter(at index: Int) -> SocialThreadMeterResult {
        guard posts.indices.contains(index) else {
            return SocialThreadCharacterMeter.measureBody("", platform: platform)
        }
        return posts[index].meter(
            platform: platform,
            index: index + 1,
            total: posts.count,
            numbering: numberingStyle
        )
    }

    /// 渲染指定楼层（0-based）的最终文本（含编号后缀）。
    func renderedPost(at index: Int) -> String {
        guard posts.indices.contains(index) else { return "" }
        return posts[index].renderedText(
            index: index + 1,
            total: posts.count,
            numbering: numberingStyle
        )
    }

    /// 所有超字数楼层的 0-based 索引列表。
    var overLimitPostIndices: [Int] {
        posts.indices.filter { meter(at: $0).isOverLimit }
    }

    /// 是否存在任一超字数楼层。
    var hasOverLimitPosts: Bool {
        !overLimitPostIndices.isEmpty
    }

    /// 整串累计权重/字数。
    var totalWeightedLength: Int {
        posts.indices.reduce(0) { $0 + meter(at: $1).weightedLength }
    }

    /// 应用 SafeShare 脱敏保护，返回脱敏后的草稿副本与完整脱敏报告（不污染原草稿）。
    func resolvedForExport(
        options: ExportSanitizationOptions? = nil
    ) -> (draft: SocialThreadDraft, report: ExportSanitizationReport) {
        let effectiveOptions: ExportSanitizationOptions
        if let options {
            effectiveOptions = options
        } else {
            effectiveOptions = sanitizePII ? .safeDefault : .disabled
        }
        guard effectiveOptions.enabled else {
            return (self, .bypassed)
        }

        var copy = self
        var aggregate = ExportSanitizationReport.clean

        let titleResult = ExportSanitizer.sanitize(copy.title, options: effectiveOptions)
        copy.title = titleResult.text
        aggregate.merge(titleResult.report)

        copy.posts = copy.posts.map { post in
            var p = post
            let res = ExportSanitizer.sanitize(p.body, options: effectiveOptions)
            p.body = res.text
            aggregate.merge(res.report)
            return p
        }

        return (copy, aggregate)
    }

    /// 导出整串带分隔符的纯文本（自动遵循 SafeShare 脱敏配置）。
    func exportPlainText(
        separator: String? = nil,
        options: ExportSanitizationOptions? = nil
    ) -> (text: String, report: ExportSanitizationReport) {
        let resolved = resolvedForExport(options: options)
        let sep = separator ?? platform.defaultCopySeparator
        let blocks = resolved.draft.posts.indices.compactMap { idx -> String? in
            let rendered = resolved.draft.renderedPost(at: idx)
            return rendered.isEmpty ? nil : rendered
        }
        return (blocks.joined(separator: sep), resolved.report)
    }

    /// 生成 X 官方发推意图深链：`https://twitter.com/intent/tweet?text=...`（默认针对首推，自动 SafeShare 脱敏）。
    func xIntentTweetURL(
        forPostAt index: Int = 0,
        options: ExportSanitizationOptions? = nil
    ) -> URL? {
        let resolved = resolvedForExport(options: options)
        let text = resolved.draft.renderedPost(at: index)
        guard !text.isEmpty else { return nil }
        var components = URLComponents(string: "https://twitter.com/intent/tweet")
        components?.queryItems = [
            URLQueryItem(name: "text", value: text)
        ]
        return components?.url
    }
}
