import CoreGraphics
import Foundation

// MARK: - 现有单图导出缺口盘点
//
// 盘点 `AnswerCardImage.swift` 与 `GlancePosterShareSheetView.swift` 的既有图片导出能力，
// 发现面向小红书 / Instagram 多页图文轮播场景存在以下 5 项核心缺口：
// 1. 仅支持单张不定高长图（`AnswerCardImage` / `ShareTurnCard` / `ShareSessionCard`）或单张 2×2 速览海报
//    （`PosterGlanceCanvasView`），不适配小红书 3:4 / IG 4:5 滑动轮播算法与完播率结构；
// 2. 缺乏锁定社媒黄金画幅的精确像素画布（小红书 3:4 1242×1656、IG 4:5 1080×1350、1:1 1080×1080），
//    发帖易被平台二次裁切；
// 3. 长回答单图堆叠信息密度过高（超过 4,000 字被硬截断），缺少按语义与单页最佳阅读字数（≤110 字）
//    自动拆页为 4～9 张高密度卡片的节奏引擎；
// 4. 视觉样式单一，缺少杂志级多套主题、页码指示 `01/06`、左滑引导角标、重点句荧光笔下划线与创作者署名栏；
// 5. 缺少与整套图片配套的爆款标题、Emoji 种草正文、10 个精准 `#话题标签` 以及 3× 批量 PNG 导出闭环。
//
// 本文件建立「小红书 / Instagram 多页爆款图文轮播工坊」核心数据模型。

/// 社媒轮播图画幅规格（3× 高清渲染下严格对齐平台推荐像素）。
enum SocialCarouselAspectRatio: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    /// 小红书爆款竖图 3:4（1242 × 1656 px @3x → 414 × 552 pt）。
    case xiaohongshu3x4
    /// Instagram 黄金竖图 4:5（1080 × 1350 px @3x → 360 × 450 pt）。
    case instagram4x5
    /// 通用方图 1:1（1080 × 1080 px @3x → 360 × 360 pt）。
    case square1x1

    var id: String { rawValue }

    /// 标准 3× 导出倍率。
    static let standardExportScale: CGFloat = 3.0

    var displayName: String {
        switch self {
        case .xiaohongshu3x4: return "小红书 3:4"
        case .instagram4x5:   return "Instagram 4:5"
        case .square1x1:      return "通用方图 1:1"
        }
    }

    var shortLabel: String {
        switch self {
        case .xiaohongshu3x4: return "3:4 小红书"
        case .instagram4x5:   return "4:5 IG"
        case .square1x1:      return "1:1 方图"
        }
    }

    var platformTag: String {
        switch self {
        case .xiaohongshu3x4: return "RedNote"
        case .instagram4x5:   return "Instagram"
        case .square1x1:      return "Square"
        }
    }

    var symbol: String {
        switch self {
        case .xiaohongshu3x4: return "rectangle.portrait"
        case .instagram4x5:   return "rectangle.portrait.inset.filled"
        case .square1x1:      return "square"
        }
    }

    /// 3× 导出目标像素宽度。
    var pixelWidth: Int {
        switch self {
        case .xiaohongshu3x4: return 1242
        case .instagram4x5:   return 1080
        case .square1x1:      return 1080
        }
    }

    /// 3× 导出目标像素高度。
    var pixelHeight: Int {
        switch self {
        case .xiaohongshu3x4: return 1656
        case .instagram4x5:   return 1350
        case .square1x1:      return 1080
        }
    }

    /// 供 SwiftUI 画布与 `ImageRenderer(scale: 3.0)` 使用的逻辑点尺寸。
    var pointSize: CGSize {
        CGSize(
            width: CGFloat(pixelWidth) / Self.standardExportScale,
            height: CGFloat(pixelHeight) / Self.standardExportScale
        )
    }

    /// 宽高比（width / height）。
    var aspectRatioValue: CGFloat {
        CGFloat(pixelWidth) / CGFloat(pixelHeight)
    }

    /// 像素规格徽标文案。
    var resolutionBadge: String {
        "\(pixelWidth)×\(pixelHeight)"
    }
}

/// 6 款杂志级社媒轮播视觉主题。
enum SocialCarouselTheme: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    /// 奶油杂志：温润米白编辑纸 + 焦糖棕/砖红点缀。
    case creamMagazine
    /// 深海琥珀：皇家深海蓝 + 琥珀金高对比。
    case deepSeaAmber
    /// 先锋黑金：曜石黑底 + 香槟拉丝金。
    case avantBlackGold
    /// 多巴胺撞色：高饱和珊瑚粉、电光紫与柠檬黄撞色。
    case dopaminePop
    /// 纸质书摘：复古米黄书页 + 墨绿正文与朱砂印记。
    case paperExcerpt
    /// 极客蓝图：工程蓝图底纹 + 网格标尺与荧光青高亮。
    case geekBlueprint

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .creamMagazine:  return "奶油杂志"
        case .deepSeaAmber:   return "深海琥珀"
        case .avantBlackGold: return "先锋黑金"
        case .dopaminePop:    return "多巴胺撞色"
        case .paperExcerpt:   return "纸质书摘"
        case .geekBlueprint:  return "极客蓝图"
        }
    }

    var subtitle: String {
        switch self {
        case .creamMagazine:  return "温柔编辑纸感 · 生活美学"
        case .deepSeaAmber:   return "皇家深海蓝金 · 强结论对比"
        case .avantBlackGold: return "曜石黑香槟金 · 商业洞察"
        case .dopaminePop:    return "高饱和撞色块 · 吸睛爆款"
        case .paperExcerpt:   return "复古书页墨韵 · 深度思考"
        case .geekBlueprint:  return "工程网格荧光青 · 硬核干货"
        }
    }

    var issueTag: String {
        switch self {
        case .creamMagazine:  return "EDITORIAL ISSUE"
        case .deepSeaAmber:   return "DEEP VERDICT"
        case .avantBlackGold: return "BLACK EDITION"
        case .dopaminePop:    return "POP DIGEST"
        case .paperExcerpt:   return "BOOK EXCERPT"
        case .geekBlueprint:  return "BLUEPRINT // 01"
        }
    }

    /// 画布是否为深色底（供画布锁定前景高对比与荧光笔混合策略）。
    var isDarkCanvas: Bool {
        switch self {
        case .deepSeaAmber, .avantBlackGold, .geekBlueprint:
            return true
        case .creamMagazine, .dopaminePop, .paperExcerpt:
            return false
        }
    }
}

/// 轮播卡片的 5 类爆款页面结构。
enum SocialCarouselSlideKind: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    /// 封面爆款钩子页：强视觉标题 + 痛点副标题 + 金句钩子。
    case coverHook
    /// 核心结论速览页：先给结论、共识/分歧一目了然。
    case verdictOverview
    /// 多 AI 观点拆解页：拆解不同模型立场与独特论据。
    case aiPerspective
    /// 干货清单页：结构化编号行动项与重点总结。
    case actionChecklist
    /// 互动尾页：收束金句 + 评论区互动提问 + 收藏关注引导。
    case interactiveOutro

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .coverHook:        return "封面钩子页"
        case .verdictOverview:  return "核心结论速览"
        case .aiPerspective:    return "多 AI 观点拆解"
        case .actionChecklist:  return "干货清单页"
        case .interactiveOutro: return "互动尾页"
        }
    }

    var shortBadge: String {
        switch self {
        case .coverHook:        return "封面"
        case .verdictOverview:  return "结论"
        case .aiPerspective:    return "观点"
        case .actionChecklist:  return "干货"
        case .interactiveOutro: return "互动"
        }
    }

    var defaultKicker: String {
        switch self {
        case .coverHook:        return "AI 深度实测"
        case .verdictOverview:  return "核心结论速览"
        case .aiPerspective:    return "多 AI 观点拆解"
        case .actionChecklist:  return "实操干货清单"
        case .interactiveOutro: return "写在最后"
        }
    }

    var fileSlug: String {
        switch self {
        case .coverHook:        return "cover"
        case .verdictOverview:  return "verdict"
        case .aiPerspective:    return "perspective"
        case .actionChecklist:  return "checklist"
        case .interactiveOutro: return "outro"
        }
    }

    var symbol: String {
        switch self {
        case .coverHook:        return "sparkles.rectangle.stack"
        case .verdictOverview:  return "bolt.badge.checkmark"
        case .aiPerspective:    return "person.3.sequence"
        case .actionChecklist:  return "checklist"
        case .interactiveOutro: return "bubble.left.and.exclamationmark.bubble.right"
        }
    }

    /// 每页推荐正文阅读上限（≤110 字保持高呼吸感与高完播率）。
    static let recommendedMaxBodyChars: Int = 110
}

/// 多 AI 观点拆解页中的单个模型立场卡。
struct SocialCarouselAIPoint: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 模型展示名（如 `Claude`、`GPT-4o`、`Gemini`、`DeepSeek`）。
    var modelName: String
    /// 立场徽标（如「多数派」「异议视角」「核心建议」）。
    var stanceBadge: String
    /// 精炼观点摘要。
    var summary: String
    /// 是否作为少数派 / 亮点观点高亮渲染。
    var isHighlighted: Bool

    init(
        id: UUID = UUID(),
        modelName: String,
        stanceBadge: String = "观点",
        summary: String,
        isHighlighted: Bool = false
    ) {
        self.id = id
        self.modelName = modelName
        self.stanceBadge = stanceBadge
        self.summary = summary
        self.isHighlighted = isHighlighted
    }
}

/// 轮播图中的单张卡片页面模型。
struct SocialCarouselSlide: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 页面结构类型（5 类之一）。
    var kind: SocialCarouselSlideKind
    /// 顶部眉标 / 栏目小标签（如「多模型实测」「干货 01」）。
    var kicker: String
    /// 卡片主标题（封面爆款钩子或单页小标题）。
    var title: String
    /// 副标题 / 引言摘要。
    var subtitle: String
    /// 卡片主体正文（建议 ≤110 字）。
    var body: String
    /// 干货清单 / 核心要点列表（`actionChecklist` / `verdictOverview` 常用）。
    var bulletPoints: [String]
    /// 多 AI 观点条目（`aiPerspective` / `verdictOverview` 常用）。
    var aiPoints: [SocialCarouselAIPoint]
    /// 需要荧光笔下划线高亮渲染的重点金句。
    var highlightQuote: String
    /// 互动尾页引导评论/收藏的问题话术。
    var ctaPrompt: String
    /// 是否在右下角显示「左滑继续 →」引导角标（互动尾页默认关闭）。
    var showsSwipeHint: Bool

    init(
        id: UUID = UUID(),
        kind: SocialCarouselSlideKind,
        kicker: String? = nil,
        title: String,
        subtitle: String = "",
        body: String = "",
        bulletPoints: [String] = [],
        aiPoints: [SocialCarouselAIPoint] = [],
        highlightQuote: String = "",
        ctaPrompt: String = "",
        showsSwipeHint: Bool? = nil
    ) {
        self.id = id
        self.kind = kind
        self.kicker = kicker ?? kind.defaultKicker
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.bulletPoints = bulletPoints
        self.aiPoints = aiPoints
        self.highlightQuote = highlightQuote
        self.ctaPrompt = ctaPrompt
        self.showsSwipeHint = showsSwipeHint ?? (kind != .interactiveOutro)
    }

    /// 统计卡片正文区有效阅读字数（用于实时校验 ≤110 字阅读预算）。
    var bodyReadingCharCount: Int {
        let primaryCount = body.trimmingCharacters(in: .whitespacesAndNewlines).count
        let bulletCount = bulletPoints
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).count }
            .reduce(0, +)
        let aiCount = aiPoints
            .map { $0.summary.trimmingCharacters(in: .whitespacesAndNewlines).count }
            .reduce(0, +)
        return primaryCount + bulletCount + aiCount
    }

    /// 是否符合单页最佳阅读字数上限（默认 ≤110 字）。
    func isWithinReadingBudget(limit: Int = SocialCarouselSlideKind.recommendedMaxBodyChars) -> Bool {
        bodyReadingCharCount <= limit
    }

    /// 格式化杂志页码（如 `01/06`）。
    static func formattedPageNumber(index: Int, total: Int) -> String {
        let safeTotal = max(1, total)
        let safeCurrent = min(max(1, index + 1), safeTotal)
        return String(format: "%02d/%02d", safeCurrent, safeTotal)
    }
}

/// 配套小红书 / Instagram 种草发帖文案与 `#话题标签` 模型。
struct SocialCarouselCaption: Codable, Hashable, Sendable {
    /// 爆款标题（小红书标题栏建议 ≤20 字）。
    var headline: String
    /// 带 Emoji 的种草正文。
    var body: String
    /// 精准 `#话题标签` 列表（推荐 10 个）。
    var hashtags: [String]
    /// 标记当前文案是否由大模型流式改写产出。
    var isLLMEnhanced: Bool

    static let targetHashtagCount: Int = 10

    init(
        headline: String = "",
        body: String = "",
        hashtags: [String] = [],
        isLLMEnhanced: Bool = false
    ) {
        self.headline = headline
        self.body = body
        self.hashtags = Self.normalizeHashtags(hashtags)
        self.isLLMEnhanced = isLLMEnhanced
    }

    /// 标准化标签：补齐 `#` 前缀、去空白、去重并保序。
    static func normalizeHashtags(_ raw: [String], limit: Int = targetHashtagCount) -> [String] {
        var seen: Set<String> = []
        var result: [String] = []
        for item in raw {
            let trimmed = item
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: "#", with: "")
                .replacingOccurrences(of: " ", with: "")
            guard !trimmed.isEmpty else { continue }
            let canonical = trimmed.lowercased()
            guard !seen.contains(canonical) else { continue }
            seen.insert(canonical)
            result.append("#\(trimmed)")
            if result.count >= limit { break }
        }
        return result
    }

    /// 标准化后的标签列表。
    var normalizedHashtags: [String] {
        Self.normalizeHashtags(hashtags)
    }

    /// 一键复制发帖的完整文案（爆款标题 + Emoji 正文 + 话题标签行）。
    var formattedPostText: String {
        var sections: [String] = []
        let cleanHeadline = headline.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagsLine = normalizedHashtags.joined(separator: " ")

        if !cleanHeadline.isEmpty {
            sections.append(cleanHeadline)
        }
        if !cleanBody.isEmpty {
            sections.append(cleanBody)
        }
        if !tagsLine.isEmpty {
            sections.append(tagsLine)
        }
        return sections.joined(separator: "\n\n")
    }
}

/// 卡片底部创作者署名栏配置。
struct SocialCarouselAuthorSignature: Codable, Hashable, Sendable {
    /// 创作者昵称 / 账号标识（如 `@Kown 笔记`）。
    var handle: String
    /// 一句话副签名（如 `多 AI 交叉验证 · 提炼高密度干货`）。
    var tagline: String
    /// 是否保留 `via Kown` 轻量品牌印记。
    var showBrandBadge: Bool

    init(
        handle: String = "@Kown AI 实验室",
        tagline: String = "多模型交叉验证 · 高密度图文笔记",
        showBrandBadge: Bool = true
    ) {
        self.handle = handle
        self.tagline = tagline
        self.showBrandBadge = showBrandBadge
    }
}

/// 小红书 / Instagram 多页爆款图文轮播完整作品集（Deck）。
struct SocialCarouselDeck: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 来源轮次 ID（若是自由文本创建则为 nil）。
    var sourceTurnID: UUID?
    /// 来源会话标题 / 主题。
    var sourceTitle: String
    /// 来源会话模式。
    var sourceMode: ConversationMode
    /// 目标社媒画幅（3:4 / 4:5 / 1:1）。
    var aspectRatio: SocialCarouselAspectRatio
    /// 当前选中的杂志级视觉主题。
    var theme: SocialCarouselTheme
    /// 轮播卡片序列（默认自动拆分为 4～9 张）。
    var slides: [SocialCarouselSlide]
    /// 配套发帖文案（爆款标题 + Emoji 种草正文 + `#话题标签`）。
    var caption: SocialCarouselCaption
    /// 卡片底部创作者署名栏。
    var author: SocialCarouselAuthorSignature
    /// SafeShare 隐私脱敏开关（默认跟随 `ExportSanitizer.isDefaultEnabled`）。
    var sanitizePII: Bool
    /// 创建时间。
    var createdAt: Date

    /// 自动拆页推荐最少/最多页数。
    static let minimumAutoSlideCount: Int = 4
    static let maximumAutoSlideCount: Int = 9

    init(
        id: UUID = UUID(),
        sourceTurnID: UUID? = nil,
        sourceTitle: String = "",
        sourceMode: ConversationMode = .council,
        aspectRatio: SocialCarouselAspectRatio = .xiaohongshu3x4,
        theme: SocialCarouselTheme = .creamMagazine,
        slides: [SocialCarouselSlide] = [],
        caption: SocialCarouselCaption = SocialCarouselCaption(),
        author: SocialCarouselAuthorSignature = SocialCarouselAuthorSignature(),
        sanitizePII: Bool = ExportSanitizer.isDefaultEnabled,
        createdAt: Date = Date()
    ) {
        self.id = id
        self.sourceTurnID = sourceTurnID
        self.sourceTitle = sourceTitle
        self.sourceMode = sourceMode
        self.aspectRatio = aspectRatio
        self.theme = theme
        self.slides = slides
        self.caption = caption
        self.author = author
        self.sanitizePII = sanitizePII
        self.createdAt = createdAt
    }

    /// 格式化指定页索引的杂志页码（如 `01/06`）。
    func pageBadge(at index: Int) -> String {
        SocialCarouselSlide.formattedPageNumber(index: index, total: slides.count)
    }

    /// 单页导出文件名（如 `01-cover.png`）。
    func suggestedSlideFileName(at index: Int) -> String {
        let number = String(format: "%02d", index + 1)
        let slug = slides.indices.contains(index) ? slides[index].kind.fileSlug : "slide"
        return "\(number)-\(slug).png"
    }

    /// 批量导出目标文件夹名。
    var suggestedFolderName: String {
        let raw = (caption.headline.isEmpty ? sourceTitle : caption.headline)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = raw.isEmpty ? "Kown-轮播图文" : String(raw.prefix(24))
        return "\(prefix)-\(aspectRatio.platformTag)-\(aspectRatio.resolutionBadge)"
    }

    /// 应用 SafeShare `ExportSanitizer.sanitize` 生成可直接预览/导出的脱敏 Deck 与统计报告。
    func resolvedForExport(
        sanitizationOptions: ExportSanitizationOptions = .safeDefault
    ) -> (deck: SocialCarouselDeck, report: ExportSanitizationReport) {
        guard sanitizePII else {
            return (self, .bypassed)
        }

        var options = sanitizationOptions
        options.enabled = true
        var aggregate = ExportSanitizationReport.clean

        func clean(_ input: String) -> String {
            guard !input.isEmpty else { return input }
            let result = ExportSanitizer.sanitize(input, options: options)
            aggregate.merge(result.report)
            return result.text
        }

        var copy = self
        copy.sourceTitle = clean(copy.sourceTitle)
        copy.slides = copy.slides.map { slide in
            var s = slide
            s.kicker = clean(s.kicker)
            s.title = clean(s.title)
            s.subtitle = clean(s.subtitle)
            s.body = clean(s.body)
            s.bulletPoints = s.bulletPoints.map { clean($0) }
            s.aiPoints = s.aiPoints.map { point in
                var p = point
                p.modelName = clean(p.modelName)
                p.stanceBadge = clean(p.stanceBadge)
                p.summary = clean(p.summary)
                return p
            }
            s.highlightQuote = clean(s.highlightQuote)
            s.ctaPrompt = clean(s.ctaPrompt)
            return s
        }

        copy.caption.headline = clean(copy.caption.headline)
        copy.caption.body = clean(copy.caption.body)
        copy.caption.hashtags = SocialCarouselCaption.normalizeHashtags(
            copy.caption.hashtags.map { clean($0) }
        )

        copy.author.handle = clean(copy.author.handle)
        copy.author.tagline = clean(copy.author.tagline)

        return (copy, aggregate)
    }
}
