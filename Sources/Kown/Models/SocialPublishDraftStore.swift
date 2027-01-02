import Foundation
import Observation

/// 社媒创作与排期中心支持的 7 大全平台内容形态。
enum SocialPlatform: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case xiaohongshu
    case xThread
    case wechatArticle
    case wechatMoments
    case shortVideo
    case battleLanding
    case podcastAudiogram

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .xiaohongshu:      return "小红书图文"
        case .xThread:          return "X 串推"
        case .wechatArticle:    return "公众号长文"
        case .wechatMoments:    return "微信朋友圈"
        case .shortVideo:       return "短视频口播"
        case .battleLanding:    return "互动盲测网页"
        case .podcastAudiogram: return "播客声波卡"
        }
    }

    var shortName: String {
        switch self {
        case .xiaohongshu:      return "小红书"
        case .xThread:          return "X 串推"
        case .wechatArticle:    return "公众号"
        case .wechatMoments:    return "朋友圈"
        case .shortVideo:       return "短视频"
        case .battleLanding:    return "盲测页"
        case .podcastAudiogram: return "声波卡"
        }
    }

    var symbol: String {
        switch self {
        case .xiaohongshu:      return "square.stack.3d.up.fill"
        case .xThread:          return "text.bubble.fill"
        case .wechatArticle:    return "doc.richtext.fill"
        case .wechatMoments:    return "person.2.crop.square.stack.fill"
        case .shortVideo:       return "video.fill"
        case .battleLanding:    return "safari.fill"
        case .podcastAudiogram: return "waveform.circle.fill"
        }
    }

    var contentFormatHint: String {
        switch self {
        case .xiaohongshu:      return "3:4 轮播卡片 + 痛点首图 + 干货清单"
        case .xThread:          return "强观点开场 + 5~8 条编号串推 + 收尾互动"
        case .wechatArticle:    return "深度拆解 + 对比结论 + 结构化小标题"
        case .wechatMoments:    return "3~6 行私域短评 + 金句配图"
        case .shortVideo:       return "前 3 秒钩子 + 45~90 秒提词口播脚本"
        case .battleLanding:    return "双模型盲测 H5 / OG 分享卡片引流文案"
        case .podcastAudiogram: return "30~60 秒双主播切片 + 动态声波金句卡"
        }
    }

    /// 建议正文字符数区间（用于发前结构完整度与完播潜力评估）。
    var recommendedCharacterRange: ClosedRange<Int> {
        switch self {
        case .xiaohongshu:      return 160...950
        case .xThread:          return 120...1400
        case .wechatArticle:    return 450...4000
        case .wechatMoments:    return 40...280
        case .shortVideo:       return 140...650
        case .battleLanding:    return 80...420
        case .podcastAudiogram: return 60...320
        }
    }

    /// 建议话题标签数量区间。
    var idealTagCountRange: ClosedRange<Int> {
        switch self {
        case .xiaohongshu:      return 3...8
        case .xThread:          return 1...3
        case .wechatArticle:    return 2...5
        case .wechatMoments:    return 0...2
        case .shortVideo:       return 3...6
        case .battleLanding:    return 2...5
        case .podcastAudiogram: return 2...5
        }
    }
}

/// 社媒草稿四态看板流转状态：`灵感 → 制作中 → 待发布 → 已发布`。
enum SocialDraftStatus: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case idea
    case inProgress
    case readyToPublish
    case published

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .idea:           return "灵感"
        case .inProgress:     return "制作中"
        case .readyToPublish: return "待发布"
        case .published:      return "已发布"
        }
    }

    var symbol: String {
        switch self {
        case .idea:           return "lightbulb.fill"
        case .inProgress:     return "hammer.fill"
        case .readyToPublish: return "clock.badge.checkmark.fill"
        case .published:      return "checkmark.seal.fill"
        }
    }

    var sortOrder: Int {
        switch self {
        case .idea:           return 0
        case .inProgress:     return 1
        case .readyToPublish: return 2
        case .published:      return 3
        }
    }

    /// 推进到下一看板阶段；已在终态返回 nil。
    var nextStatus: SocialDraftStatus? {
        switch self {
        case .idea:           return .inProgress
        case .inProgress:     return .readyToPublish
        case .readyToPublish: return .published
        case .published:      return nil
        }
    }

    /// 回退到上一看板阶段；已在初始态返回 nil。
    var previousStatus: SocialDraftStatus? {
        switch self {
        case .idea:           return nil
        case .inProgress:     return .idea
        case .readyToPublish: return .inProgress
        case .published:      return .readyToPublish
        }
    }
}

/// 草稿来源会话溯源信息，便于从排期看板回溯到原始多模型讨论。
struct SocialDraftSourceProvenance: Codable, Equatable, Hashable, Sendable {
    var conversationID: UUID?
    var conversationTitle: String
    var turnIndex: Int?
    var excerpt: String
    var capturedAt: Date

    init(
        conversationID: UUID? = nil,
        conversationTitle: String,
        turnIndex: Int? = nil,
        excerpt: String = "",
        capturedAt: Date = Date()
    ) {
        self.conversationID = conversationID
        self.conversationTitle = conversationTitle
        self.turnIndex = turnIndex
        self.excerpt = excerpt
        self.capturedAt = capturedAt
    }
}

/// 跨平台社媒排期草稿实体。
struct SocialPublishDraft: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID
    var title: String
    var platform: SocialPlatform
    var status: SocialDraftStatus
    /// 首行钩子 / 标题钩子（发前自检重点分析对象）。
    var hookLine: String
    /// 正文 / 脚本 / 串推全文。
    var body: String
    /// 话题标签（存储纯词，不含前导 `#`）。
    var tags: [String]
    /// 制作备注或素材清单。
    var notes: String
    /// 计划发布时间。
    var scheduledAt: Date?
    /// 实际标记已发布时间。
    var publishedAt: Date?
    var createdAt: Date
    var updatedAt: Date
    /// 来源会话溯源。
    var source: SocialDraftSourceProvenance?
    /// 所属 7 天宣发战役 ID（可选）。
    var campaignID: UUID?
    var campaignName: String?
    /// 战役内第几天（0 表示 D+0 首发）。
    var campaignDayOffset: Int?
    /// 战役波次角色（如“风向试水”“干货引爆”）。
    var campaignWaveRole: String?
    /// 是否已同步写入系统 EventKit 提醒事项。
    var reminderScheduled: Bool
    var reminderScheduledAt: Date?
    /// 最近一次发前自检爆款潜力分（0~100）。
    var lastAuditScore: Int?

    init(
        id: UUID = UUID(),
        title: String,
        platform: SocialPlatform,
        status: SocialDraftStatus = .idea,
        hookLine: String = "",
        body: String = "",
        tags: [String] = [],
        notes: String = "",
        scheduledAt: Date? = nil,
        publishedAt: Date? = nil,
        createdAt: Date = Date(),
        updatedAt: Date = Date(),
        source: SocialDraftSourceProvenance? = nil,
        campaignID: UUID? = nil,
        campaignName: String? = nil,
        campaignDayOffset: Int? = nil,
        campaignWaveRole: String? = nil,
        reminderScheduled: Bool = false,
        reminderScheduledAt: Date? = nil,
        lastAuditScore: Int? = nil
    ) {
        self.id = id
        self.title = title
        self.platform = platform
        self.status = status
        self.hookLine = hookLine
        self.body = body
        self.tags = Self.normalizeTags(tags)
        self.notes = notes
        self.scheduledAt = scheduledAt
        self.publishedAt = publishedAt
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.source = source
        self.campaignID = campaignID
        self.campaignName = campaignName
        self.campaignDayOffset = campaignDayOffset
        self.campaignWaveRole = campaignWaveRole
        self.reminderScheduled = reminderScheduled
        self.reminderScheduledAt = reminderScheduledAt
        self.lastAuditScore = lastAuditScore
    }

    /// 合并首行钩子与正文，供发前合规扫描、字数统计与复制发布使用。
    var combinedPublishText: String {
        let trimmedHook = hookLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let trimmedBody = body.trimmingCharacters(in: .whitespacesAndNewlines)
        let tagLine = formattedHashtagLine
        var parts: [String] = []
        if !trimmedHook.isEmpty { parts.append(trimmedHook) }
        if !trimmedBody.isEmpty { parts.append(trimmedBody) }
        if !tagLine.isEmpty { parts.append(tagLine) }
        return parts.joined(separator: "\n\n")
    }

    /// 格式化的话题标签行（如 `#AI评测 #多模型`）。
    var formattedHashtagLine: String {
        let cleaned = Self.normalizeTags(tags)
        guard !cleaned.isEmpty else { return "" }
        return cleaned.map { "#\($0)" }.joined(separator: " ")
    }

    /// 有效发布字数（首行钩子 + 正文）。
    var characterCount: Int {
        hookLine.trimmingCharacters(in: .whitespacesAndNewlines).count
            + body.trimmingCharacters(in: .whitespacesAndNewlines).count
    }

    /// 有效首行文本（优先取 `hookLine`，否则回退到 `body` 第一非空行或 `title`）。
    var effectiveOpeningLine: String {
        let trimmedHook = hookLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedHook.isEmpty { return trimmedHook }
        if let firstBodyLine = body
            .components(separatedBy: .newlines)
            .map({ $0.trimmingCharacters(in: .whitespacesAndNewlines) })
            .first(where: { !$0.isEmpty }) {
            return firstBodyLine
        }
        return title.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 是否已逾期未发（设置了计划时间且尚未标记为 `.published`）。
    func isOverdue(relativeTo referenceDate: Date = Date()) -> Bool {
        guard status != .published, let scheduledAt else { return false }
        return scheduledAt < referenceDate
    }

    /// 统一清理标签：去前导 `#`、去空白、去重并保持顺序。
    static func normalizeTags(_ rawTags: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for raw in rawTags {
            let trimmed = raw
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                result.append(trimmed)
            }
        }
        return result
    }
}

/// 宣发战役元数据记录（用于把同一主题生成的 7 天跨平台波次聚合展示与批量导出）。
struct SocialCampaignRecord: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID
    var topic: String
    var strategyName: String
    var startDate: Date
    var createdAt: Date
    var sourceConversationID: UUID?
    var sourceTitle: String?

    init(
        id: UUID = UUID(),
        topic: String,
        strategyName: String,
        startDate: Date,
        createdAt: Date = Date(),
        sourceConversationID: UUID? = nil,
        sourceTitle: String? = nil
    ) {
        self.id = id
        self.topic = topic
        self.strategyName = strategyName
        self.startDate = startDate
        self.createdAt = createdAt
        self.sourceConversationID = sourceConversationID
        self.sourceTitle = sourceTitle
    }
}

/// 资产库多维检索过滤条件。
struct SocialPublishDraftFilter: Equatable, Sendable {
    var searchQuery: String = ""
    var platform: SocialPlatform? = nil
    var status: SocialDraftStatus? = nil
    var tag: String? = nil
    var campaignID: UUID? = nil
    var onlyScheduled: Bool = false

    static let all = SocialPublishDraftFilter()

    var isActive: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || platform != nil
            || status != nil
            || (tag != nil && !(tag?.isEmpty ?? true))
            || campaignID != nil
            || onlyScheduled
    }
}

/// 本地 JSON 持久化快照格式（`Application Support/Kown/social-publish-drafts.json`）。
struct SocialPublishDraftLibrarySnapshot: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var updatedAt: Date
    var drafts: [SocialPublishDraft]
    var campaigns: [SocialCampaignRecord]

    init(
        schemaVersion: Int = currentSchemaVersion,
        updatedAt: Date = Date(),
        drafts: [SocialPublishDraft] = [],
        campaigns: [SocialCampaignRecord] = []
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.drafts = drafts
        self.campaigns = campaigns
    }
}

/// 跨平台社媒草稿与排期资产库。
///
/// 职责：
/// - 统一管理 7 大社媒平台草稿、四态看板流转、计划发布时间、来源会话溯源与标签检索；
/// - 变更后通过后台异步防抖队列将快照原子写入 JSON，不阻塞主线程 UI。
@MainActor
@Observable
final class SocialPublishDraftStore {
    static let shared = SocialPublishDraftStore()

    private(set) var drafts: [SocialPublishDraft] = []
    private(set) var campaigns: [SocialCampaignRecord] = []
    private(set) var lastSavedAt: Date?
    private(set) var lastPersistenceError: String?
    private(set) var isSaving: Bool = false

    let storeURL: URL
    private let debounceNanoseconds: UInt64
    private var debounceTask: Task<Void, Never>?
    private var inFlightWriteTask: Task<Result<Date, Error>, Never>?

    init(
        storeURL: URL? = nil,
        loadFromDisk: Bool = true,
        debounceNanoseconds: UInt64 = 350_000_000
    ) {
        if let storeURL {
            self.storeURL = storeURL
        } else {
            let fm = FileManager.default
            let base = (try? fm.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )) ?? fm.temporaryDirectory
            let dir = base.appendingPathComponent("Kown", isDirectory: true)
            self.storeURL = dir.appendingPathComponent("social-publish-drafts.json")
        }
        self.debounceNanoseconds = debounceNanoseconds

        if loadFromDisk {
            reloadFromDisk()
        }
    }

    // MARK: - CRUD 与看板流转

    @discardableResult
    func createDraft(
        title: String,
        platform: SocialPlatform,
        status: SocialDraftStatus = .idea,
        hookLine: String = "",
        body: String = "",
        tags: [String] = [],
        notes: String = "",
        scheduledAt: Date? = nil,
        source: SocialDraftSourceProvenance? = nil,
        campaignID: UUID? = nil,
        campaignName: String? = nil,
        campaignDayOffset: Int? = nil,
        campaignWaveRole: String? = nil
    ) -> SocialPublishDraft {
        let now = Date()
        let draft = SocialPublishDraft(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\(platform.shortName)新草稿" : title.trimmingCharacters(in: .whitespacesAndNewlines),
            platform: platform,
            status: status,
            hookLine: hookLine,
            body: body,
            tags: tags,
            notes: notes,
            scheduledAt: scheduledAt,
            publishedAt: status == .published ? now : nil,
            createdAt: now,
            updatedAt: now,
            source: source,
            campaignID: campaignID,
            campaignName: campaignName,
            campaignDayOffset: campaignDayOffset,
            campaignWaveRole: campaignWaveRole
        )
        drafts.insert(draft, at: 0)
        scheduleDebouncedSave()
        return draft
    }

    @discardableResult
    func upsertDraft(_ draft: SocialPublishDraft) -> SocialPublishDraft {
        var normalized = draft
        normalized.tags = SocialPublishDraft.normalizeTags(draft.tags)
        normalized.updatedAt = Date()
        if normalized.status == .published && normalized.publishedAt == nil {
            normalized.publishedAt = normalized.updatedAt
        }
        if let idx = drafts.firstIndex(where: { $0.id == normalized.id }) {
            drafts[idx] = normalized
        } else {
            drafts.insert(normalized, at: 0)
        }
        scheduleDebouncedSave()
        return normalized
    }

    func updateDraft(id: UUID, _ mutate: (inout SocialPublishDraft) -> Void) {
        guard let idx = drafts.firstIndex(where: { $0.id == id }) else { return }
        var copy = drafts[idx]
        mutate(&copy)
        copy.tags = SocialPublishDraft.normalizeTags(copy.tags)
        copy.updatedAt = Date()
        if copy.status == .published && copy.publishedAt == nil {
            copy.publishedAt = copy.updatedAt
        } else if copy.status != .published {
            copy.publishedAt = nil
        }
        drafts[idx] = copy
        scheduleDebouncedSave()
    }

    func deleteDraft(id: UUID) {
        let before = drafts.count
        drafts.removeAll { $0.id == id }
        if drafts.count != before {
            scheduleDebouncedSave()
        }
    }

    func deleteDrafts(ids: Set<UUID>) {
        guard !ids.isEmpty else { return }
        let before = drafts.count
        drafts.removeAll { ids.contains($0.id) }
        if drafts.count != before {
            scheduleDebouncedSave()
        }
    }

    func draft(id: UUID?) -> SocialPublishDraft? {
        guard let id else { return nil }
        return drafts.first { $0.id == id }
    }

    /// 将草稿拖拽/流转到目标看板状态，自动维护 `publishedAt` 与 `updatedAt`。
    @discardableResult
    func moveDraft(id: UUID, to newStatus: SocialDraftStatus, now: Date = Date()) -> SocialPublishDraft? {
        guard let idx = drafts.firstIndex(where: { $0.id == id }) else { return nil }
        var copy = drafts[idx]
        copy.status = newStatus
        copy.updatedAt = now
        if newStatus == .published {
            copy.publishedAt = copy.publishedAt ?? now
        } else {
            copy.publishedAt = nil
        }
        drafts[idx] = copy
        scheduleDebouncedSave()
        return copy
    }

    /// 沿 `灵感 → 制作中 → 待发布 → 已发布` 单步推进。
    @discardableResult
    func advanceDraftStatus(id: UUID, now: Date = Date()) -> SocialPublishDraft? {
        guard let current = draft(id: id), let next = current.status.nextStatus else { return nil }
        return moveDraft(id: id, to: next, now: now)
    }

    /// 沿看板回退一步。
    @discardableResult
    func revertDraftStatus(id: UUID, now: Date = Date()) -> SocialPublishDraft? {
        guard let current = draft(id: id), let prev = current.status.previousStatus else { return nil }
        return moveDraft(id: id, to: prev, now: now)
    }

    /// 更新计划发布时间；若原状态为灵感，自动升为制作中或待发布便于排期跟进。
    func scheduleDraft(id: UUID, at date: Date?, autoPromoteIdea: Bool = true) {
        updateDraft(id: id) { draft in
            draft.scheduledAt = date
            if date != nil && autoPromoteIdea && draft.status == .idea {
                draft.status = .readyToPublish
            }
        }
    }

    func markReminderScheduled(id: UUID, at date: Date = Date()) {
        updateDraft(id: id) { draft in
            draft.reminderScheduled = true
            draft.reminderScheduledAt = date
        }
    }

    func recordAuditScore(id: UUID, score: Int) {
        let clamped = min(100, max(0, score))
        updateDraft(id: id) { draft in
            draft.lastAuditScore = clamped
        }
    }

    // MARK: - 10 大社媒工坊一键入排期库闭环（自动脱敏 + 合规预检 + 黄金时段对齐）

    /// 子工坊成品一键入排期库后的回执（含脱敏统计与发前合规预检分）。
    struct WorkshopEnqueueReceipt: Equatable, Sendable {
        let draft: SocialPublishDraft
        let auditReport: SocialPrePublishAuditReport
        let sanitizationReport: ExportSanitizationReport

        var feedbackMessage: String {
            var extras: [String] = []
            if sanitizationReport.hasSensitiveContent {
                extras.append("已自动脱敏 \(sanitizationReport.totalHits) 处敏感信息")
            }
            if auditReport.hasHighRiskSensitiveWords {
                extras.append("检出 \(auditReport.sensitiveWordHits.count) 处限流敏感词（请进总控台一键温和替换）")
            } else if auditReport.goldenWindow.isWithinGoldenWindow {
                extras.append("已对齐黄金发布窗")
            }
            let suffix = extras.isEmpty ? "" : " · \(extras.joined(separator: " · "))"
            return "已入排期总控台（\(draft.platform.shortName) · 自检 \(auditReport.viralPotentialScore) 分 \(auditReport.grade.rawValue) 级）\(suffix)"
        }
    }

    /// 供 10 大社媒创作工坊一键将当前成品送入排期总控台，自动执行强化隐私脱敏、对齐平台黄金发布时段并跑完发前合规预检。
    @discardableResult
    func enqueueFromWorkshop(
        title: String,
        platform: SocialPlatform,
        hookLine: String = "",
        body: String,
        tags: [String] = [],
        notes: String = "",
        sourceTitle: String? = nil,
        sourceExcerpt: String = "",
        sanitize: Bool = true,
        autoAlignGoldenWindow: Bool = true,
        referenceDate: Date = Date()
    ) -> WorkshopEnqueueReceipt {
        let sanitizationOptions: ExportSanitizationOptions = sanitize ? .safeDefault : .disabled
        var aggregate = ExportSanitizationReport.clean

        func clean(_ raw: String) -> String {
            guard sanitize, !raw.isEmpty else { return raw }
            let res = SocialExportRedactor.sanitize(raw, options: sanitizationOptions)
            aggregate.merge(res.report)
            return res.text
        }

        let safeTitle = clean(title)
        let safeHook = clean(hookLine)
        let safeBody = clean(body)
        let safeNotes = clean(notes)
        let safeTags = tags.map { clean($0) }
        let provenance: SocialDraftSourceProvenance? = {
            let trimmedSource = (sourceTitle ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedSource.isEmpty else { return nil }
            return SocialDraftSourceProvenance(
                conversationTitle: clean(trimmedSource),
                excerpt: clean(String(sourceExcerpt.prefix(120)))
            )
        }()

        let scheduledDate: Date? = autoAlignGoldenWindow
            ? SocialPrePublishAuditEngine.recommendedNextSlot(for: platform, relativeTo: referenceDate)
            : nil

        // 先构造待预检草稿并跑发前合规与爆款潜力预检
        let probeDraft = SocialPublishDraft(
            title: safeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "\(platform.shortName)工坊成品" : safeTitle,
            platform: platform,
            status: .readyToPublish,
            hookLine: safeHook,
            body: safeBody,
            tags: safeTags,
            notes: safeNotes,
            scheduledAt: scheduledDate,
            source: provenance
        )
        let auditReport = SocialPrePublishAuditEngine.audit(
            draft: probeDraft,
            referenceDate: referenceDate
        )
        var finalDraft = probeDraft
        finalDraft.lastAuditScore = auditReport.viralPotentialScore
        // 若命中高危限流词或仍有未脱敏风险，降级为「制作中」提醒先去总控台处理
        if !auditReport.canPublishDirectly {
            finalDraft.status = .inProgress
        }

        let stored = upsertDraft(finalDraft)
        return WorkshopEnqueueReceipt(
            draft: stored,
            auditReport: auditReport,
            sanitizationReport: sanitize ? aggregate : .bypassed
        )
    }

    // MARK: - 战役分组管理

    @discardableResult
    func registerCampaign(_ campaign: SocialCampaignRecord, drafts newDrafts: [SocialPublishDraft] = []) -> SocialCampaignRecord {
        if let idx = campaigns.firstIndex(where: { $0.id == campaign.id }) {
            campaigns[idx] = campaign
        } else {
            campaigns.insert(campaign, at: 0)
        }
        if !newDrafts.isEmpty {
            let existingIDs = Set(drafts.map(\.id))
            let additions = newDrafts.filter { !existingIDs.contains($0.id) }
            drafts.insert(contentsOf: additions, at: 0)
        }
        scheduleDebouncedSave()
        return campaign
    }

    func drafts(inCampaign campaignID: UUID) -> [SocialPublishDraft] {
        drafts
            .filter { $0.campaignID == campaignID }
            .sorted { lhs, rhs in
                let ld = lhs.campaignDayOffset ?? Int.max
                let rd = rhs.campaignDayOffset ?? Int.max
                if ld != rd { return ld < rd }
                return (lhs.scheduledAt ?? lhs.createdAt) < (rhs.scheduledAt ?? rhs.createdAt)
            }
    }

    func removeCampaign(id: UUID, deleteDrafts: Bool = false) {
        campaigns.removeAll { $0.id == id }
        if deleteDrafts {
            drafts.removeAll { $0.campaignID == id }
        } else {
            for idx in drafts.indices where drafts[idx].campaignID == id {
                drafts[idx].campaignID = nil
                drafts[idx].campaignName = nil
                drafts[idx].campaignDayOffset = nil
                drafts[idx].campaignWaveRole = nil
            }
        }
        scheduleDebouncedSave()
    }

    // MARK: - 多维检索、标签统计与排期视图

    /// 按关键词、平台、状态、标签与战役过滤草稿。
    func filteredDrafts(using filter: SocialPublishDraftFilter) -> [SocialPublishDraft] {
        let query = filter.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let selectedTag = filter.tag?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()

        return drafts.filter { draft in
            if let platform = filter.platform, draft.platform != platform {
                return false
            }
            if let status = filter.status, draft.status != status {
                return false
            }
            if let campaignID = filter.campaignID, draft.campaignID != campaignID {
                return false
            }
            if filter.onlyScheduled && draft.scheduledAt == nil {
                return false
            }
            if let selectedTag, !selectedTag.isEmpty {
                let hasTag = draft.tags.contains { $0.lowercased() == selectedTag }
                if !hasTag { return false }
            }
            if !query.isEmpty {
                let haystack = [
                    draft.title,
                    draft.hookLine,
                    draft.body,
                    draft.notes,
                    draft.platform.displayName,
                    draft.campaignName ?? "",
                    draft.source?.conversationTitle ?? "",
                    draft.tags.joined(separator: " ")
                ].joined(separator: " ").lowercased()
                if !haystack.contains(query) {
                    return false
                }
            }
            return true
        }
    }

    /// 某看板列下的全部草稿（支持附加过滤条件）。
    func drafts(for status: SocialDraftStatus, filter: SocialPublishDraftFilter = .all) -> [SocialPublishDraft] {
        var scoped = filter
        scoped.status = status
        return filteredDrafts(using: scoped).sorted { lhs, rhs in
            switch status {
            case .readyToPublish:
                return (lhs.scheduledAt ?? .distantFuture) < (rhs.scheduledAt ?? .distantFuture)
            case .published:
                return (lhs.publishedAt ?? lhs.updatedAt) > (rhs.publishedAt ?? rhs.updatedAt)
            case .idea, .inProgress:
                return lhs.updatedAt > rhs.updatedAt
            }
        }
    }

    /// 统计四个看板状态的草稿数。
    func statusCounts(filter: SocialPublishDraftFilter = .all) -> [SocialDraftStatus: Int] {
        var baseFilter = filter
        baseFilter.status = nil
        let matched = filteredDrafts(using: baseFilter)
        var counts: [SocialDraftStatus: Int] = [:]
        for status in SocialDraftStatus.allCases {
            counts[status] = 0
        }
        for draft in matched {
            counts[draft.status, default: 0] += 1
        }
        return counts
    }

    /// 全库去重标签（按频次降序，其次字典序）。
    var allTags: [String] {
        tagFrequencies().map(\.tag)
    }

    func tagFrequencies() -> [(tag: String, count: Int)] {
        var counts: [String: (display: String, count: Int)] = [:]
        for draft in drafts {
            for tag in draft.tags {
                let key = tag.lowercased()
                if var existing = counts[key] {
                    existing.count += 1
                    counts[key] = existing
                } else {
                    counts[key] = (tag, 1)
                }
            }
        }
        return counts.values
            .sorted { lhs, rhs in
                if lhs.count != rhs.count { return lhs.count > rhs.count }
                return lhs.display.localizedStandardCompare(rhs.display) == .orderedAscending
            }
            .map { ($0.display, $0.count) }
    }

    /// 查询未来 N 天内已排期的未发布草稿（按计划时间升序）。
    func upcomingScheduledDrafts(
        from referenceDate: Date = Date(),
        withinDays days: Int = 7
    ) -> [SocialPublishDraft] {
        let horizon = referenceDate.addingTimeInterval(TimeInterval(max(1, days)) * 86_400)
        return drafts
            .filter { draft in
                guard draft.status != .published, let scheduledAt = draft.scheduledAt else { return false }
                return scheduledAt >= referenceDate.addingTimeInterval(-3600) && scheduledAt <= horizon
            }
            .sorted { ($0.scheduledAt ?? .distantFuture) < ($1.scheduledAt ?? .distantFuture) }
    }

    // MARK: - 后台异步防抖 JSON 持久化

    func reloadFromDisk() {
        let url = storeURL
        guard FileManager.default.fileExists(atPath: url.path) else {
            drafts = []
            campaigns = []
            return
        }
        do {
            let data = try Data(contentsOf: url)
            let decoder = Self.makeJSONDecoder()
            let snapshot = try decoder.decode(SocialPublishDraftLibrarySnapshot.self, from: data)
            self.drafts = snapshot.drafts
            self.campaigns = snapshot.campaigns
            self.lastSavedAt = snapshot.updatedAt
            self.lastPersistenceError = nil
        } catch {
            self.lastPersistenceError = "读取社媒草稿库失败：\(error.localizedDescription)"
        }
    }

    /// 触发防抖异步写盘：高频编辑时合并多次变更，延迟 `debounceNanoseconds` 后于后台线程原子落盘。
    func scheduleDebouncedSave() {
        debounceTask?.cancel()
        let delay = debounceNanoseconds
        debounceTask = Task { [weak self] in
            if delay > 0 {
                try? await Task.sleep(nanoseconds: delay)
            }
            guard !Task.isCancelled, let self else { return }
            await self.performBackgroundPersist()
        }
    }

    /// 立即冲刷防抖队列并等待后台写入完成（供测试、退出或归档前确保落盘）。
    func flushPersistence() async {
        debounceTask?.cancel()
        debounceTask = nil
        await performBackgroundPersist()
    }

    private func performBackgroundPersist() async {
        // 若已有写入进行中，先等待它落盘后再写入最新快照，避免覆盖乱序。
        if let existing = inFlightWriteTask {
            _ = await existing.value
        }

        let snapshot = SocialPublishDraftLibrarySnapshot(
            schemaVersion: SocialPublishDraftLibrarySnapshot.currentSchemaVersion,
            updatedAt: Date(),
            drafts: drafts,
            campaigns: campaigns
        )
        let targetURL = storeURL
        isSaving = true

        let writeTask = Task.detached(priority: .utility) { () -> Result<Date, Error> in
            do {
                let encoder = SocialPublishDraftStore.makeJSONEncoder()
                let data = try encoder.encode(snapshot)
                let directory = targetURL.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: targetURL, options: .atomic)
                return .success(snapshot.updatedAt)
            } catch {
                return .failure(error)
            }
        }
        inFlightWriteTask = writeTask
        let result = await writeTask.value
        inFlightWriteTask = nil
        isSaving = false

        switch result {
        case .success(let savedAt):
            lastSavedAt = savedAt
            lastPersistenceError = nil
        case .failure(let error):
            lastPersistenceError = "保存社媒草稿库失败：\(error.localizedDescription)"
        }
    }

    /// 供归档与持久化共用的统一 JSON 编解码器。
    nonisolated static func makeJSONEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    nonisolated static func makeJSONDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}
