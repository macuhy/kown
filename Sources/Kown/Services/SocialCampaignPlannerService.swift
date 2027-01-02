import Foundation

/// 跨平台宣发战役节奏模板。
enum SocialCampaignStrategy: String, CaseIterable, Identifiable, Codable, Hashable, Sendable {
    case sevenDayCrossPlatform
    case threeDayHotSprint
    case thoughtLeadership

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .sevenDayCrossPlatform: return "7 天跨平台错峰波次"
        case .threeDayHotSprint:     return "3 天热点快反冲刺"
        case .thoughtLeadership:     return "5 天深度观点种草"
        }
    }

    var summary: String {
        switch self {
        case .sevenDayCrossPlatform:
            return "X 串推试水风向 → 小红书干货轮播 → 公众号深度复盘 → 朋友圈/声波卡/盲测页接力 → 周末短视频口播收官"
        case .threeDayHotSprint:
            return "72 小时密集引爆：X 观点打头阵，小红书图文承接收藏，短视频口播二次扩散"
        case .thoughtLeadership:
            return "深度长文立住专业锚点，再用声波卡、X 串推、小红书拆图与盲测网页持续长尾分发"
        }
    }

    var durationDays: Int {
        switch self {
        case .sevenDayCrossPlatform: return 7
        case .threeDayHotSprint:     return 3
        case .thoughtLeadership:     return 5
        }
    }
}

/// 宣发战役中的单条错峰波次计划。
struct SocialCampaignWaveItem: Identifiable, Codable, Equatable, Hashable, Sendable {
    var id: UUID
    var dayOffset: Int
    var dayLabel: String
    var platform: SocialPlatform
    var waveRole: String
    var title: String
    var hookLine: String
    var draftBody: String
    var tags: [String]
    var scheduledAt: Date
    var goldenWindowLabel: String
    var suggestedAction: String

    init(
        id: UUID = UUID(),
        dayOffset: Int,
        dayLabel: String,
        platform: SocialPlatform,
        waveRole: String,
        title: String,
        hookLine: String,
        draftBody: String,
        tags: [String],
        scheduledAt: Date,
        goldenWindowLabel: String,
        suggestedAction: String
    ) {
        self.id = id
        self.dayOffset = dayOffset
        self.dayLabel = dayLabel
        self.platform = platform
        self.waveRole = waveRole
        self.title = title
        self.hookLine = hookLine
        self.draftBody = draftBody
        self.tags = SocialPublishDraft.normalizeTags(tags)
        self.scheduledAt = scheduledAt
        self.goldenWindowLabel = goldenWindowLabel
        self.suggestedAction = suggestedAction
    }
}

/// 一次完整的跨平台宣发排期战役规划结果。
struct SocialCampaignPlan: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    var topic: String
    var strategy: SocialCampaignStrategy
    var startDate: Date
    var sourceConversationID: UUID?
    var sourceTitle: String?
    var extractedTakeaways: [String]
    var waves: [SocialCampaignWaveItem]

    init(
        id: UUID = UUID(),
        topic: String,
        strategy: SocialCampaignStrategy,
        startDate: Date,
        sourceConversationID: UUID? = nil,
        sourceTitle: String? = nil,
        extractedTakeaways: [String] = [],
        waves: [SocialCampaignWaveItem] = []
    ) {
        self.id = id
        self.topic = topic
        self.strategy = strategy
        self.startDate = startDate
        self.sourceConversationID = sourceConversationID
        self.sourceTitle = sourceTitle
        self.extractedTakeaways = extractedTakeaways
        self.waves = waves
    }

    func makeCampaignRecord() -> SocialCampaignRecord {
        SocialCampaignRecord(
            id: id,
            topic: topic,
            strategyName: strategy.displayName,
            startDate: startDate,
            createdAt: Date(),
            sourceConversationID: sourceConversationID,
            sourceTitle: sourceTitle
        )
    }

    /// 将排期波次转换为可直接入库编辑的跨平台草稿数组。
    func makeDrafts() -> [SocialPublishDraft] {
        let provenance: SocialDraftSourceProvenance? = {
            guard sourceConversationID != nil || !(sourceTitle?.isEmpty ?? true) || !extractedTakeaways.isEmpty else {
                return nil
            }
            return SocialDraftSourceProvenance(
                conversationID: sourceConversationID,
                conversationTitle: (sourceTitle?.isEmpty == false ? sourceTitle! : topic),
                excerpt: extractedTakeaways.prefix(2).joined(separator: "；")
            )
        }()

        return waves.map { wave in
            SocialPublishDraft(
                title: wave.title,
                platform: wave.platform,
                status: .readyToPublish,
                hookLine: wave.hookLine,
                body: wave.draftBody,
                tags: wave.tags,
                notes: "[\(wave.dayLabel) · \(wave.waveRole)] \(wave.suggestedAction)（推荐窗：\(wave.goldenWindowLabel)）",
                scheduledAt: wave.scheduledAt,
                source: provenance,
                campaignID: id,
                campaignName: topic,
                campaignDayOffset: wave.dayOffset,
                campaignWaveRole: wave.waveRole
            )
        }
    }
}

/// 系统提醒事项写入回执。
struct SocialReminderReceipt: Equatable, Sendable {
    var draftID: UUID
    var title: String
    var dueDate: Date?
    var createdAt: Date

    init(draftID: UUID, title: String, dueDate: Date?, createdAt: Date = Date()) {
        self.draftID = draftID
        self.title = title
        self.dueDate = dueDate
        self.createdAt = createdAt
    }
}

/// 批量同步系统提醒的结果汇总（单条失败不中断其余草稿写入）。
struct SocialCampaignReminderBatchResult: Equatable, Sendable {
    struct Failure: Equatable, Sendable {
        var draftID: UUID
        var draftTitle: String
        var reason: String
    }

    var succeeded: [SocialReminderReceipt]
    var failures: [Failure]

    var summaryText: String {
        if failures.isEmpty {
            return "已将 \(succeeded.count) 条社媒排期写入系统「提醒事项」"
        }
        if succeeded.isEmpty {
            return "写入系统提醒失败（\(failures.count) 条）：\(failures.first?.reason ?? "未知错误")"
        }
        return "成功写入 \(succeeded.count) 条提醒，\(failures.count) 条失败"
    }
}

/// 可测试的系统提醒调度抽象（生产默认走 `EventKitService.shared`，单测可注入桩实现）。
protocol SocialReminderScheduling: Sendable {
    func createPublishReminder(title: String, notes: String?, due: Date?) async throws -> Date?
}

/// 基于系统 EventKit（`EventKitService`）的社媒发布提醒调度器。
struct EventKitSocialReminderScheduler: SocialReminderScheduling {
    enum SchedulerError: LocalizedError {
        case unavailableOnPlatform

        var errorDescription: String? {
            switch self {
            case .unavailableOnPlatform:
                return "当前运行环境不支持系统 EventKit 提醒事项。"
            }
        }
    }

    init() {}

    func createPublishReminder(title: String, notes: String?, due: Date?) async throws -> Date? {
        #if canImport(EventKit)
        let result = try await EventKitService.shared.createReminder(
            title: title,
            notes: notes,
            due: due
        )
        return result.due
        #else
        throw SchedulerError.unavailableOnPlatform
        #endif
    }
}

/// 7 天跨平台宣发战役自动排期规划器与系统提醒联动服务。
enum SocialCampaignPlannerService {

    private struct WaveBlueprint: Sendable {
        let dayOffset: Int
        let hour: Int
        let minute: Int
        let platform: SocialPlatform
        let waveRole: String
        let goldenWindowLabel: String
        let suggestedAction: String
    }

    /// 根据核心主题或活跃会话结论，一键生成多平台错峰宣发排期方案。
    static func generatePlan(
        topic: String,
        sourceText: String = "",
        sourceTitle: String? = nil,
        sourceConversationID: UUID? = nil,
        startDate: Date = Date(),
        strategy: SocialCampaignStrategy = .sevenDayCrossPlatform,
        selectedPlatforms: [SocialPlatform]? = nil,
        calendar: Calendar = .current
    ) -> SocialCampaignPlan {
        let cleanTopic = normalizedTopic(topic: topic, sourceTitle: sourceTitle, sourceText: sourceText)
        let takeaways = extractTakeaways(from: sourceText, fallbackTopic: cleanTopic)
        let blueprints = filteredBlueprints(for: strategy, selectedPlatforms: selectedPlatforms)

        let waves: [SocialCampaignWaveItem] = blueprints.enumerated().map { index, bp in
            let scheduledDate = makeScheduledDate(
                base: startDate,
                dayOffset: bp.dayOffset,
                hour: bp.hour,
                minute: bp.minute,
                calendar: calendar
            )
            let dayLabel = "Day \(bp.dayOffset + 1)"
            let generated = composeWaveContent(
                topic: cleanTopic,
                takeaways: takeaways,
                platform: bp.platform,
                waveRole: bp.waveRole,
                waveNumber: index + 1
            )
            return SocialCampaignWaveItem(
                dayOffset: bp.dayOffset,
                dayLabel: dayLabel,
                platform: bp.platform,
                waveRole: bp.waveRole,
                title: generated.title,
                hookLine: generated.hookLine,
                draftBody: generated.body,
                tags: generated.tags,
                scheduledAt: scheduledDate,
                goldenWindowLabel: bp.goldenWindowLabel,
                suggestedAction: bp.suggestedAction
            )
        }

        return SocialCampaignPlan(
            topic: cleanTopic,
            strategy: strategy,
            startDate: startDate,
            sourceConversationID: sourceConversationID,
            sourceTitle: sourceTitle,
            extractedTakeaways: takeaways,
            waves: waves
        )
    }

    /// 将生成的战役方案一键落库为草稿并注册战役记录。
    @MainActor
    @discardableResult
    static func materializePlan(
        _ plan: SocialCampaignPlan,
        into store: SocialPublishDraftStore
    ) -> [SocialPublishDraft] {
        let drafts = plan.makeDrafts()
        store.registerCampaign(plan.makeCampaignRecord(), drafts: drafts)
        return drafts
    }

    // MARK: - EventKit 系统提醒联动

    /// 为单条草稿创建系统「提醒事项」定时提醒。
    static func scheduleReminder(
        for draft: SocialPublishDraft,
        scheduler: any SocialReminderScheduling = EventKitSocialReminderScheduler()
    ) async throws -> SocialReminderReceipt {
        let reminderTitle = "[\(draft.platform.shortName)发布] \(draft.title)"
        var noteParts: [String] = []
        if let waveRole = draft.campaignWaveRole, !waveRole.isEmpty {
            noteParts.append("宣发波次：\(waveRole)")
        }
        let hook = draft.effectiveOpeningLine
        if !hook.isEmpty {
            noteParts.append("首行钩子：\(hook)")
        }
        if !draft.tags.isEmpty {
            noteParts.append("标签：\(draft.formattedHashtagLine)")
        }
        if !draft.notes.isEmpty {
            noteParts.append("备注：\(draft.notes)")
        }
        let notes = noteParts.isEmpty ? nil : noteParts.joined(separator: "\n")
        let due = draft.scheduledAt ?? Date().addingTimeInterval(3600)
        let confirmedDue = try await scheduler.createPublishReminder(
            title: reminderTitle,
            notes: notes,
            due: due
        )
        return SocialReminderReceipt(
            draftID: draft.id,
            title: reminderTitle,
            dueDate: confirmedDue ?? due
        )
    }

    /// 批量将多条草稿排期同步至系统「提醒事项」（容忍单条失败并返回完整汇总）。
    static func scheduleCampaignReminders(
        for drafts: [SocialPublishDraft],
        scheduler: any SocialReminderScheduling = EventKitSocialReminderScheduler()
    ) async -> SocialCampaignReminderBatchResult {
        var succeeded: [SocialReminderReceipt] = []
        var failures: [SocialCampaignReminderBatchResult.Failure] = []

        for draft in drafts {
            do {
                let receipt = try await scheduleReminder(for: draft, scheduler: scheduler)
                succeeded.append(receipt)
            } catch {
                failures.append(
                    SocialCampaignReminderBatchResult.Failure(
                        draftID: draft.id,
                        draftTitle: draft.title,
                        reason: error.localizedDescription
                    )
                )
            }
        }
        return SocialCampaignReminderBatchResult(succeeded: succeeded, failures: failures)
    }

    /// 同步提醒并自动把成功写入的草稿在 `SocialPublishDraftStore` 标为已建提醒。
    @MainActor
    static func syncReminders(
        for drafts: [SocialPublishDraft],
        in store: SocialPublishDraftStore,
        scheduler: any SocialReminderScheduling = EventKitSocialReminderScheduler()
    ) async -> SocialCampaignReminderBatchResult {
        let result = await scheduleCampaignReminders(for: drafts, scheduler: scheduler)
        for receipt in result.succeeded {
            store.markReminderScheduled(id: receipt.draftID, at: receipt.createdAt)
        }
        return result
    }

    // MARK: - 内部波次编排与要点提取

    private static func blueprints(for strategy: SocialCampaignStrategy) -> [WaveBlueprint] {
        switch strategy {
        case .sevenDayCrossPlatform:
            return [
                WaveBlueprint(
                    dayOffset: 0, hour: 21, minute: 0,
                    platform: .xThread,
                    waveRole: "风向试水",
                    goldenWindowLabel: "晚间 20:30-23:00 观点讨论窗",
                    suggestedAction: "首发争议性观点串推，收集评论区真实质疑作为次日图文素材"
                ),
                WaveBlueprint(
                    dayOffset: 1, hour: 19, minute: 30,
                    platform: .xiaohongshu,
                    waveRole: "干货引爆",
                    goldenWindowLabel: "晚间 19:00-22:00 收藏高峰窗",
                    suggestedAction: "把首日高互动问题整理成 6 页干货轮播图，强化首图对比感"
                ),
                WaveBlueprint(
                    dayOffset: 2, hour: 20, minute: 30,
                    platform: .wechatArticle,
                    waveRole: "深度复盘",
                    goldenWindowLabel: "晚间 20:00-22:00 深度阅读窗",
                    suggestedAction: "发布完整方法论与实测数据复盘长文，沉淀搜一搜长尾流量"
                ),
                WaveBlueprint(
                    dayOffset: 3, hour: 12, minute: 15,
                    platform: .wechatMoments,
                    waveRole: "私域扩散",
                    goldenWindowLabel: "午间 12:00-13:00 朋友圈刷屏窗",
                    suggestedAction: "提炼 3 行反常识金句配单图发朋友圈，引导私域口碑转发"
                ),
                WaveBlueprint(
                    dayOffset: 4, hour: 18, minute: 0,
                    platform: .podcastAudiogram,
                    waveRole: "声波种草",
                    goldenWindowLabel: "傍晚 17:30-19:30 通勤收听窗",
                    suggestedAction: "截取 45 秒双主播交锋高光，生成动态声波字幕卡二次触达"
                ),
                WaveBlueprint(
                    dayOffset: 5, hour: 11, minute: 0,
                    platform: .battleLanding,
                    waveRole: "互动转化",
                    goldenWindowLabel: "周末上午 10:00-11:30 轻探索窗",
                    suggestedAction: "放出匿名盲测投票页与 OG 对比卡，让读者亲自投票拉升参与度"
                ),
                WaveBlueprint(
                    dayOffset: 6, hour: 20, minute: 0,
                    platform: .shortVideo,
                    waveRole: "周末收官",
                    goldenWindowLabel: "周末晚间 18:30-21:30 完播高峰窗",
                    suggestedAction: "用 60 秒提词口播总结 7 天讨论精华与投票结果，完成闭环转化"
                )
            ]
        case .threeDayHotSprint:
            return [
                WaveBlueprint(
                    dayOffset: 0, hour: 21, minute: 0,
                    platform: .xThread,
                    waveRole: "热点首发",
                    goldenWindowLabel: "晚间 20:30-23:00 观点讨论窗",
                    suggestedAction: "抢占热点时间窗，抛出清晰立场与实测截图"
                ),
                WaveBlueprint(
                    dayOffset: 1, hour: 19, minute: 30,
                    platform: .xiaohongshu,
                    waveRole: "图解扩散",
                    goldenWindowLabel: "晚间 19:00-22:00 收藏高峰窗",
                    suggestedAction: "用清单体轮播图承接热点搜索流量"
                ),
                WaveBlueprint(
                    dayOffset: 2, hour: 19, minute: 0,
                    platform: .shortVideo,
                    waveRole: "口播收口",
                    goldenWindowLabel: "晚间 18:30-21:30 完播高峰窗",
                    suggestedAction: "60 秒快节奏口播复盘热点结论与避坑要点"
                )
            ]
        case .thoughtLeadership:
            return [
                WaveBlueprint(
                    dayOffset: 0, hour: 20, minute: 30,
                    platform: .wechatArticle,
                    waveRole: "深度立论",
                    goldenWindowLabel: "晚间 20:00-22:00 深度阅读窗",
                    suggestedAction: "发布系统化拆解长文，建立观点基准"
                ),
                WaveBlueprint(
                    dayOffset: 1, hour: 18, minute: 0,
                    platform: .podcastAudiogram,
                    waveRole: "金句听觉化",
                    goldenWindowLabel: "傍晚 17:30-19:30 通勤收听窗",
                    suggestedAction: "将长文核心交锋段落转为 45 秒声波卡传播"
                ),
                WaveBlueprint(
                    dayOffset: 2, hour: 21, minute: 0,
                    platform: .xThread,
                    waveRole: "观点拆条",
                    goldenWindowLabel: "晚间 20:30-23:00 观点讨论窗",
                    suggestedAction: "拆成 6 条高密度串推激发同行探讨"
                ),
                WaveBlueprint(
                    dayOffset: 3, hour: 19, minute: 30,
                    platform: .xiaohongshu,
                    waveRole: "视觉笔记",
                    goldenWindowLabel: "晚间 19:00-22:00 收藏高峰窗",
                    suggestedAction: "将核心表格/结论转为 3:4 收藏卡片"
                ),
                WaveBlueprint(
                    dayOffset: 4, hour: 15, minute: 30,
                    platform: .battleLanding,
                    waveRole: "互动盲测",
                    goldenWindowLabel: "午后 15:00-17:00 轻量互动窗",
                    suggestedAction: "邀请读者对文中不同方案参与匿名投票"
                )
            ]
        }
    }

    private static func filteredBlueprints(
        for strategy: SocialCampaignStrategy,
        selectedPlatforms: [SocialPlatform]?
    ) -> [WaveBlueprint] {
        let base = blueprints(for: strategy)
        guard let selectedPlatforms, !selectedPlatforms.isEmpty else {
            return base
        }
        let allowed = Set(selectedPlatforms)
        let matched = base.filter { allowed.contains($0.platform) }
        if !matched.isEmpty {
            return matched.enumerated().map { idx, bp in
                WaveBlueprint(
                    dayOffset: idx,
                    hour: bp.hour,
                    minute: bp.minute,
                    platform: bp.platform,
                    waveRole: bp.waveRole,
                    goldenWindowLabel: bp.goldenWindowLabel,
                    suggestedAction: bp.suggestedAction
                )
            }
        }
        return selectedPlatforms.enumerated().map { idx, platform in
            WaveBlueprint(
                dayOffset: idx,
                hour: 19,
                minute: 30,
                platform: platform,
                waveRole: "定向波次",
                goldenWindowLabel: "晚间 19:00-21:30 活跃窗口",
                suggestedAction: "围绕核心结论制作 \(platform.displayName) 专属版本"
            )
        }
    }

    private static func normalizedTopic(topic: String, sourceTitle: String?, sourceText: String) -> String {
        let direct = topic.trimmingCharacters(in: .whitespacesAndNewlines)
        if !direct.isEmpty { return direct }
        if let sourceTitle = sourceTitle?.trimmingCharacters(in: .whitespacesAndNewlines), !sourceTitle.isEmpty {
            return sourceTitle
        }
        let firstLine = sourceText
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "#*-•> \t")) }
            .first(where: { !$0.isEmpty })
        if let firstLine, !firstLine.isEmpty {
            return String(firstLine.prefix(40))
        }
        return "多模型实测与观点拆解"
    }

    static func extractTakeaways(from sourceText: String, fallbackTopic: String) -> [String] {
        let rawLines = sourceText
            .components(separatedBy: .newlines)
            .map { line -> String in
                var cleaned = line.trimmingCharacters(in: .whitespacesAndNewlines)
                while cleaned.hasPrefix("#") || cleaned.hasPrefix("-") || cleaned.hasPrefix("*") || cleaned.hasPrefix("•") || cleaned.hasPrefix(">") {
                    cleaned.removeFirst()
                    cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                return cleaned
            }
            .filter { $0.count >= 8 }

        var unique: [String] = []
        var seen = Set<String>()
        for line in rawLines {
            let trimmed = String(line.prefix(96))
            let key = trimmed.lowercased()
            if seen.insert(key).inserted {
                unique.append(trimmed)
            }
            if unique.count >= 4 { break }
        }

        if unique.isEmpty {
            return [
                "围绕「\(fallbackTopic)」拆解最容易被忽略的 3 个关键变量",
                "用多模型横向对比验证主流观点与反直觉盲区",
                "沉淀可直接照做的行动清单与避坑检查表"
            ]
        }
        return unique
    }

    private static func makeScheduledDate(
        base: Date,
        dayOffset: Int,
        hour: Int,
        minute: Int,
        calendar: Calendar
    ) -> Date {
        let targetDay = calendar.date(byAdding: .day, value: dayOffset, to: base) ?? base
        var comps = calendar.dateComponents([.year, .month, .day], from: targetDay)
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps) ?? targetDay
    }

    private static func composeWaveContent(
        topic: String,
        takeaways: [String],
        platform: SocialPlatform,
        waveRole: String,
        waveNumber: Int
    ) -> (title: String, hookLine: String, body: String, tags: [String]) {
        let bulletPoints = takeaways.enumerated().map { idx, point in
            "\(idx + 1). \(point)"
        }.joined(separator: "\n")
        let firstPoint = takeaways.first ?? topic

        let baseTags = extractTags(topic: topic, platform: platform)

        switch platform {
        case .xThread:
            return (
                title: "[\(waveRole)] \(topic) — 争议拆解串推",
                hookLine: "关于「\(topic)」，大多数人第一步就想反了？实测拆出 3 个反常识结论：",
                body: """
                1/ 很多人讨论「\(topic)」只看表面参数，真正拉开差距的其实是下面这几个细节：

                \(bulletPoints)

                2/ 如果你在实际场景里也踩过坑，欢迎在评论区直接丢出你的反例，明天整理成完整图解公开。
                """,
                tags: baseTags
            )
        case .xiaohongshu:
            return (
                title: "[\(waveRole)] \(topic) 干货清单（建议收藏）",
                hookLine: "别再盲试「\(topic)」了！把 3 个实测避坑结论浓缩成这一篇干货清单👇",
                body: """
                整理完多轮实测和评论区高频疑问，直接把重点划给你：

                \(bulletPoints)

                ✅ 实用建议：先挑最贴近你当前场景的 1 条落地试跑，再决定是否加码投入。
                💬 你在「\(topic)」里遇到过哪种棘手情况？评论区聊聊，我挑高频问题继续拆！
                """,
                tags: baseTags
            )
        case .wechatArticle:
            return (
                title: "[\(waveRole)] 深度复盘：关于「\(topic)」，我们实测后的完整结论",
                hookLine: "过去几天我们围绕「\(topic)」做了多维度交叉验证，这篇把方法、分歧与可执行清单一次讲透。",
                body: """
                一、为什么要重新审视「\(topic)」
                \(firstPoint)

                二、核心观察与关键证据
                \(bulletPoints)

                三、给团队与个人的落地动作
                建议先建立小样本对照评估，记录真实耗时与产出质量，再逐步固化成团队工作流。

                如果你觉得这份复盘有启发，欢迎点个「在看」或转发给正在研究同一议题的朋友。
                """,
                tags: baseTags
            )
        case .wechatMoments:
            return (
                title: "[\(waveRole)] \(topic) 朋友圈金句短评",
                hookLine: "复盘「\(topic)」时最有感触的一句话：\(String(firstPoint.prefix(42)))。",
                body: """
                这几天把核心要点重新过了一遍，发现真正省时间的不是堆工具，而是先明确判断标准。
                完整拆解笔记已整理好，感兴趣的朋友留言「清单」交流。
                """,
                tags: Array(baseTags.prefix(2))
            )
        case .podcastAudiogram:
            return (
                title: "[\(waveRole)] \(topic) 45 秒双人交锋声波卡",
                hookLine: "听完这 45 秒关于「\(topic)」的观点交锋，你站正方还是反方？",
                body: """
                [主播 A] 围绕「\(topic)」，很多人最担心的其实是：\(firstPoint)
                [主播 B] 但从实测结果看，只要把评估标准拆细，结果往往比直觉更清晰。

                完整音频切片适合通勤 1 分钟听完，欢迎评论区聊聊你的站队理由。
                """,
                tags: baseTags
            )
        case .battleLanding:
            return (
                title: "[\(waveRole)] \(topic) 匿名盲测对比页引流",
                hookLine: "不看标签只看结果：关于「\(topic)」的两组真实方案，你能盲测选出更优解吗？",
                body: """
                我们把「\(topic)」的关键输出隐去来源做成匿名盲测页：
                \(bulletPoints)

                花 30 秒投出你的一票，揭晓多数人的真实偏好，欢迎把投票结果晒到评论区！
                """,
                tags: baseTags
            )
        case .shortVideo:
            return (
                title: "[\(waveRole)] \(topic) 60 秒口播收官脚本",
                hookLine: "花了 7 天实测「\(topic)」，用 60 秒告诉你 3 个真正值得记住的结论！",
                body: """
                [0-5秒 开场钩子] 刷到这条先别划走，关于「\(topic)」这几个细节很多人一直理解反了。
                [5-45秒 核心干货]
                \(bulletPoints)
                [45-60秒 收尾互动] 你平时是怎么处理这类问题的？把你的做法打在评论区，点赞收藏防走丢！
                """,
                tags: baseTags
            )
        }
    }

    private static func extractTags(topic: String, platform: SocialPlatform) -> [String] {
        var tags: [String] = []
        let compactTopic = topic
            .replacingOccurrences(of: " ", with: "")
            .trimmingCharacters(in: CharacterSet.punctuationCharacters)
        if !compactTopic.isEmpty {
            tags.append(String(compactTopic.prefix(12)))
        }
        switch platform {
        case .xiaohongshu:
            tags.append(contentsOf: ["干货分享", "效率工具", "AI实测", "避坑指南"])
        case .xThread:
            tags.append(contentsOf: ["AI", "BuildInPublic"])
        case .wechatArticle:
            tags.append(contentsOf: ["深度复盘", "方法论", "AI工作流"])
        case .wechatMoments:
            tags.append(contentsOf: ["思考笔记"])
        case .shortVideo:
            tags.append(contentsOf: ["口播干货", "AI提效", "经验总结"])
        case .battleLanding:
            tags.append(contentsOf: ["盲测投票", "多模型对比", "互动评测"])
        case .podcastAudiogram:
            tags.append(contentsOf: ["AI播客", "通勤听书", "观点交锋"])
        }
        return SocialPublishDraft.normalizeTags(tags)
    }
}


// MARK: - Round 3/5: 发前合规与爆款潜力自检引擎

/// 敏感词/限流词风险类别。
enum SocialComplianceWordCategory: String, CaseIterable, Codable, Hashable, Sendable {
    case extremeAdWord
    case platformThrottle
    case exaggeratedClaim

    var displayName: String {
        switch self {
        case .extremeAdWord:    return "广告法极限词"
        case .platformThrottle: return "平台引流/限流词"
        case .exaggeratedClaim: return "夸大效果承诺"
        }
    }
}

/// 敏感词风险级别。
enum SocialComplianceSeverity: String, Codable, Hashable, Sendable {
    case high
    case medium

    var displayName: String {
        switch self {
        case .high:   return "高风险"
        case .medium: return "中风险"
        }
    }
}

/// 单条敏感词/限流词命中记录及温和替换建议。
struct SocialComplianceWordHit: Identifiable, Equatable, Hashable, Sendable {
    var id: String { "\(category.rawValue):\(term)" }
    let term: String
    let category: SocialComplianceWordCategory
    let severity: SocialComplianceSeverity
    let occurrences: Int
    let reason: String
    let suggestedReplacements: [String]

    var primaryReplacement: String {
        suggestedReplacements.first ?? ""
    }
}

/// 某平台的单段黄金高活跃发布时间窗口。
struct SocialTimeWindow: Identifiable, Equatable, Hashable, Sendable {
    var id: String { "\(startHour):\(startMinute)-\(endHour):\(endMinute)" }
    let startHour: Int
    let startMinute: Int
    let endHour: Int
    let endMinute: Int
    let label: String
    let reason: String

    var startTotalMinutes: Int { startHour * 60 + startMinute }
    var endTotalMinutes: Int { endHour * 60 + endMinute }

    func contains(hour: Int, minute: Int) -> Bool {
        let total = hour * 60 + minute
        return total >= startTotalMinutes && total <= endTotalMinutes
    }

    var formattedRange: String {
        String(format: "%02d:%02d-%02d:%02d", startHour, startMinute, endHour, endMinute)
    }
}

/// 平台黄金发布时间窗口评估结果。
struct SocialGoldenWindowRecommendation: Equatable, Sendable {
    let platform: SocialPlatform
    let windows: [SocialTimeWindow]
    let scheduledAt: Date?
    let isWithinGoldenWindow: Bool
    let matchedWindow: SocialTimeWindow?
    let nextRecommendedSlot: Date
    let summaryText: String
}

/// 首行钩子与完播吸引力拆解。
struct SocialHookAnalysis: Equatable, Sendable {
    let openingLine: String
    let length: Int
    let hasQuestionOrCuriosity: Bool
    let hasNumberOrMetric: Bool
    let hasContrastOrPainPoint: Bool
    let score: Int
    let feedback: String
}

/// 发前自检单条核对项状态。
enum SocialAuditCheckStatus: String, Codable, Hashable, Sendable {
    case pass
    case warning
    case fail
}

/// 发前自检核对清单条目。
struct SocialAuditCheckItem: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let title: String
    let detail: String
    let status: SocialAuditCheckStatus
}

/// 爆款完播度 0-100 综合评级。
enum SocialAuditGrade: String, Codable, Hashable, Sendable {
    case s = "S"
    case a = "A"
    case b = "B"
    case c = "C"

    static func from(score: Int) -> SocialAuditGrade {
        switch score {
        case 88...: return .s
        case 75..<88: return .a
        case 58..<75: return .b
        default: return .c
        }
    }

    var displayLabel: String {
        switch self {
        case .s: return "S 级 · 具备强爆款潜质"
        case .a: return "A 级 · 结构扎实可直接发布"
        case .b: return "B 级 · 建议润色钩子或排期"
        case .c: return "C 级 · 存在合规或完播硬伤"
        }
    }
}

/// 完整的发前合规与爆款潜力自检报告（0-100 综合评分 + 隐私/极限词/时段/首行钩子四维拆解）。
struct SocialPrePublishAuditReport: Equatable, Sendable {
    let viralPotentialScore: Int
    let grade: SocialAuditGrade
    let privacySafetyScore: Int
    let complianceScore: Int
    let hookStrengthScore: Int
    let structureAndTimingScore: Int
    let privacyReport: ExportSanitizationReport
    let sensitiveWordHits: [SocialComplianceWordHit]
    let goldenWindow: SocialGoldenWindowRecommendation
    let hookAnalysis: SocialHookAnalysis
    let checklist: [SocialAuditCheckItem]
    let improvementTips: [String]

    var hasHighRiskSensitiveWords: Bool {
        sensitiveWordHits.contains { $0.severity == .high }
    }

    var canPublishDirectly: Bool {
        !privacyReport.hasSensitiveContent && !hasHighRiskSensitiveWords
    }

    var headlineSummary: String {
        if privacyReport.hasSensitiveContent {
            return "检出 \(privacyReport.totalHits) 处未脱敏隐私/密钥，请先一键脱敏再发布"
        }
        if hasHighRiskSensitiveWords {
            return "检出 \(sensitiveWordHits.count) 处广告极限/限流敏感词，建议温和替换"
        }
        return "发前自检 \(viralPotentialScore) 分（\(grade.rawValue) 级）· \(goldenWindow.isWithinGoldenWindow ? "已命中黄金时段" : "可一键对齐黄金时段")"
    }
}

/// 发前合规与爆款潜力自检引擎：
/// 1. 隐私残留扫描与一键脱敏（联动 `ExportSanitizer`）
/// 2. 广告法极限词 & 平台限流词识别与温和替换建议
/// 3. 各平台高活跃黄金发布时间窗口评估与智能对齐
/// 4. 首行钩子强度 + 结构完播度 0-100 爆款评分
enum SocialPrePublishAuditEngine {

    private struct SensitiveWordRule: Sendable {
        let term: String
        let category: SocialComplianceWordCategory
        let severity: SocialComplianceSeverity
        let reason: String
        let replacements: [String]
        let caseInsensitive: Bool
    }

    /// 按词长降序排列的广告法极限词、平台引流限流词与夸大效果词库。
    private static let wordRules: [SensitiveWordRule] = [
        // 广告法极限词（长词优先匹配）
        SensitiveWordRule(
            term: "全网第一",
            category: .extremeAdWord,
            severity: .high,
            reason: "触碰《广告法》绝对化用语红线，易被限流或下架",
            replacements: ["行业热门之选", "高口碑方案", "口碑领先"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "全网最低",
            category: .extremeAdWord,
            severity: .high,
            reason: "绝对化价格对比词，平台审核高危",
            replacements: ["高性价比", "极具诚意价", "实测划算"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "史无前例",
            category: .extremeAdWord,
            severity: .high,
            reason: "夸大性绝对用语，易触发审核降权",
            replacements: ["少见的突破", "令人眼前一亮", "显著升级"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "秒杀全网",
            category: .extremeAdWord,
            severity: .high,
            reason: "贬损同业与绝对化表述，小红书/抖音易限流",
            replacements: ["表现突出", "体验领先一截", "优势明显"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "国家级",
            category: .extremeAdWord,
            severity: .high,
            reason: "《广告法》明令禁止的绝对化级别词",
            replacements: ["高标准", "专业级", "标杆级"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "世界级",
            category: .extremeAdWord,
            severity: .high,
            reason: "《广告法》绝对化级别词，建议改用客观描述",
            replacements: ["国际前沿", "一线水准", "高水准"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "100%",
            category: .extremeAdWord,
            severity: .high,
            reason: "绝对化百分比承诺，易触发虚假宣传预警",
            replacements: ["高概率", "绝大多数场景", "实测显著"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "百分百",
            category: .extremeAdWord,
            severity: .high,
            reason: "绝对化概率承诺，建议改为可验证措辞",
            replacements: ["大概率", "高度稳定", "实测可靠"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "绝对",
            category: .extremeAdWord,
            severity: .high,
            reason: "绝对化措辞，容易触发合规拦截或引发评论区杠精",
            replacements: ["大概率", "明显", "非常值得"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "第一",
            category: .extremeAdWord,
            severity: .high,
            reason: "无权威出处支撑的“第一”属广告极限词",
            replacements: ["头部", "领先", "首选之一"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "最好",
            category: .extremeAdWord,
            severity: .high,
            reason: "“最”字辈极限词，易触发商业笔记审核降权",
            replacements: ["颇具口碑", "非常顺手", "表现出色"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "最强",
            category: .extremeAdWord,
            severity: .high,
            reason: "“最”字辈极限词，建议改为具体实测优势",
            replacements: ["实力出众", "表现亮眼", "综合领先"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "最佳",
            category: .extremeAdWord,
            severity: .medium,
            reason: "极限评价词，商业化分发时建议温和化",
            replacements: ["优选", "很契合", "推荐"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "最便宜",
            category: .extremeAdWord,
            severity: .high,
            reason: "绝对化低价用语，审核风险高",
            replacements: ["极具性价比", "入手门槛低", "预算友好"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "顶级",
            category: .extremeAdWord,
            severity: .medium,
            reason: "广告法极限修饰词，建议改用“旗舰/高阶”",
            replacements: ["旗舰级", "高阶", "一线"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "极致",
            category: .extremeAdWord,
            severity: .medium,
            reason: "高频审核敏感修饰词，商业投放易被提醒",
            replacements: ["细腻", "高度打磨", "非常出色"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "唯一",
            category: .extremeAdWord,
            severity: .high,
            reason: "排他性绝对表述，缺少证明易被判定违规",
            replacements: ["少见的", "极具特色的", "核心选择之一"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "永久",
            category: .extremeAdWord,
            severity: .medium,
            reason: "绝对时效承诺，建议改为“长期/持续”",
            replacements: ["长期", "持续", "稳定"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "万能",
            category: .extremeAdWord,
            severity: .medium,
            reason: "夸大适用范围，建议改用“多场景适用”",
            replacements: ["多场景适用", "通用", "灵活"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "吊打",
            category: .extremeAdWord,
            severity: .medium,
            reason: "攻击性拉踩表述，部分平台会降低推荐权重",
            replacements: ["显著领先于", "体验更胜一筹", "拉开明显差距"],
            caseInsensitive: false
        ),
        // 夸大效果承诺
        SensitiveWordRule(
            term: "稳赚不赔",
            category: .exaggeratedClaim,
            severity: .high,
            reason: "金融/收益绝对承诺，高危限流与封禁词",
            replacements: ["有助于提升胜率", "风险更可控", "收益逻辑更清晰"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "零风险",
            category: .exaggeratedClaim,
            severity: .high,
            reason: "绝对化风控承诺，易触发合规审查",
            replacements: ["低试错成本", "风险相对可控", "更稳妥"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "彻底解决",
            category: .exaggeratedClaim,
            severity: .medium,
            reason: "绝对效果承诺，建议替换为温和实证表述",
            replacements: ["显著改善", "有效缓解", "大幅优化"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "躺赚",
            category: .exaggeratedClaim,
            severity: .high,
            reason: "平台重点打击的暴富诱导词，极易限流",
            replacements: ["沉淀复利效率", "降低重复耗时", "提升自动化产出"],
            caseInsensitive: false
        ),
        // 平台站外引流 / 限流词
        SensitiveWordRule(
            term: "加我微信",
            category: .platformThrottle,
            severity: .high,
            reason: "站外导流高危词，小红书/抖音/B站会直接限流或屏蔽",
            replacements: ["欢迎评论区交流", "看首页简介了解更多"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "私信领",
            category: .platformThrottle,
            severity: .medium,
            reason: "诱导私信导流词，小红书易判定营销限流",
            replacements: ["评论区留言交流", "整理在置顶说明里"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "免费领",
            category: .platformThrottle,
            severity: .medium,
            reason: "营销诱导词，易触发公域流量降权",
            replacements: ["无偿分享", "整理了参考清单"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "转发抽奖",
            category: .platformThrottle,
            severity: .medium,
            reason: "诱导互动词，非官方活动工具易被折叠",
            replacements: ["欢迎评论区晒出你的想法", "欢迎分享给需要的朋友"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "点击下方链接",
            category: .platformThrottle,
            severity: .medium,
            reason: "显性外链诱导词，容易被判定站外引流",
            replacements: ["可按关键词自行检索", "详见正文参考资料"],
            caseInsensitive: false
        ),
        SensitiveWordRule(
            term: "vx",
            category: .platformThrottle,
            severity: .high,
            reason: "常见站外引流谐音缩写，审核模型会直接降权",
            replacements: ["评论区", "站内交流"],
            caseInsensitive: true
        )
    ]

    /// 执行完整的发前自检（隐私残留 + 极限/限流词 + 黄金发布时段 + 首行钩子 + 0-100 爆款完播分）。
    static func audit(
        draft: SocialPublishDraft,
        referenceDate: Date = Date(),
        calendar: Calendar = .current,
        sanitizationOptions: ExportSanitizationOptions = .safeDefault
    ) -> SocialPrePublishAuditReport {
        let auditText = [draft.title, draft.hookLine, draft.body]
            .filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
            .joined(separator: "\n")

        // 1) 联动 SocialExportRedactor（含 ExportSanitizer + 本地路径/JWT/Bearer/云密钥）扫描未脱敏隐私
        let privacyReport = SocialExportRedactor.inspect(auditText, options: sanitizationOptions)
        let privacyScore: Int = {
            guard privacyReport.hasSensitiveContent else { return 25 }
            let secretHits = privacyReport.countsByCategory["密钥"] ?? 0
            let penalty = secretHits * 15 + max(0, privacyReport.totalHits - secretHits) * 8
            return max(0, 25 - penalty)
        }()

        // 2) 扫描广告法极限词与平台限流词
        let sensitiveHits = scanSensitiveWords(in: auditText)
        let complianceScore: Int = {
            var score = 25
            for hit in sensitiveHits {
                let unitPenalty = hit.severity == .high ? 8 : 4
                score -= unitPenalty * min(2, hit.occurrences)
            }
            return max(0, score)
        }()

        // 3) 首行钩子吸引力分析
        let hookAnalysis = evaluateHook(openingLine: draft.effectiveOpeningLine)

        // 4) 黄金发布时间窗口评估
        let goldenWindow = evaluateGoldenWindow(
            for: draft.platform,
            scheduledAt: draft.scheduledAt,
            referenceDate: referenceDate,
            calendar: calendar
        )

        // 5) 结构完播度 + 时段 + 标签 + CTA 综合评估（0~25）
        let structureTiming = evaluateStructureAndTiming(
            draft: draft,
            goldenWindow: goldenWindow
        )

        let totalScore = min(
            100,
            max(0, privacyScore + complianceScore + hookAnalysis.score + structureTiming.score)
        )
        let grade = SocialAuditGrade.from(score: totalScore)

        var checklist: [SocialAuditCheckItem] = []
        if privacyReport.hasSensitiveContent {
            checklist.append(
                SocialAuditCheckItem(
                    id: "privacy",
                    title: "隐私与密钥安检",
                    detail: privacyReport.summaryText,
                    status: .fail
                )
            )
        } else {
            checklist.append(
                SocialAuditCheckItem(
                    id: "privacy",
                    title: "隐私与密钥安检",
                    detail: "未检出手机号、邮箱、身份证或 API Key 残留",
                    status: .pass
                )
            )
        }

        if sensitiveHits.isEmpty {
            checklist.append(
                SocialAuditCheckItem(
                    id: "compliance",
                    title: "广告极限词与限流检查",
                    detail: "未命中高危广告极限词或站外导流词",
                    status: .pass
                )
            )
        } else {
            let previewTerms = sensitiveHits.prefix(3).map(\.term).joined(separator: "、")
            checklist.append(
                SocialAuditCheckItem(
                    id: "compliance",
                    title: "广告极限词与限流检查",
                    detail: "命中 \(sensitiveHits.count) 处敏感词（\(previewTerms)），支持一键温和替换",
                    status: sensitiveHits.contains(where: { $0.severity == .high }) ? .fail : .warning
                )
            )
        }

        checklist.append(
            SocialAuditCheckItem(
                id: "hook",
                title: "首行钩子抓手",
                detail: hookAnalysis.feedback,
                status: hookAnalysis.score >= 18 ? .pass : (hookAnalysis.score >= 11 ? .warning : .fail)
            )
        )

        checklist.append(
            SocialAuditCheckItem(
                id: "goldenWindow",
                title: "平台黄金发布时段",
                detail: goldenWindow.summaryText,
                status: goldenWindow.isWithinGoldenWindow ? .pass : .warning
            )
        )

        checklist.append(
            SocialAuditCheckItem(
                id: "structure",
                title: "完播结构与互动引导",
                detail: structureTiming.summary,
                status: structureTiming.score >= 18 ? .pass : .warning
            )
        )

        var tips: [String] = []
        if privacyReport.hasSensitiveContent {
            tips.append("点击「一键脱敏」自动抹除手机号、邮箱或 API Key 残留。")
        }
        if let topHit = sensitiveHits.first {
            tips.append("将敏感词「\(topHit.term)」替换为「\(topHit.primaryReplacement)」以降低限流风险。")
        }
        if hookAnalysis.score < 18 {
            tips.append("优化首行钩子至 12~36 字，加入具体数字、反差对比或提问句提升点击与完播。")
        }
        if !goldenWindow.isWithinGoldenWindow {
            tips.append("一键对齐至 \(draft.platform.shortName) 下一个高活跃黄金时段。")
        }
        tips.append(contentsOf: structureTiming.tips)

        return SocialPrePublishAuditReport(
            viralPotentialScore: totalScore,
            grade: grade,
            privacySafetyScore: privacyScore,
            complianceScore: complianceScore,
            hookStrengthScore: hookAnalysis.score,
            structureAndTimingScore: structureTiming.score,
            privacyReport: privacyReport,
            sensitiveWordHits: sensitiveHits,
            goldenWindow: goldenWindow,
            hookAnalysis: hookAnalysis,
            checklist: checklist,
            improvementTips: tips
        )
    }

    // MARK: - 敏感词扫描与一键温和替换

    /// 扫描文本中命中的广告法极限词、夸大承诺词与平台限流词。
    static func scanSensitiveWords(in text: String) -> [SocialComplianceWordHit] {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return [] }
        var hits: [SocialComplianceWordHit] = []
        var consumedRanges: [Range<String.Index>] = []

        for rule in wordRules {
            let options: String.CompareOptions = rule.caseInsensitive ? [.caseInsensitive] : []
            var searchStart = text.startIndex
            var count = 0

            while searchStart < text.endIndex,
                  let range = text.range(of: rule.term, options: options, range: searchStart..<text.endIndex) {
                let overlapsExisting = consumedRanges.contains { existing in
                    existing.overlaps(range)
                }
                if !overlapsExisting {
                    // 对于英文短词（如 vx），确保前后不是普通英文字母，避免误伤单词内部。
                    if rule.caseInsensitive && !isASCIIWordBoundary(range, in: text) {
                        searchStart = range.upperBound
                        continue
                    }
                    count += 1
                    consumedRanges.append(range)
                }
                searchStart = range.upperBound
            }

            if count > 0 {
                hits.append(
                    SocialComplianceWordHit(
                        term: rule.term,
                        category: rule.category,
                        severity: rule.severity,
                        occurrences: count,
                        reason: rule.reason,
                        suggestedReplacements: rule.replacements
                    )
                )
            }
        }
        return hits
    }

    /// 将文本中命中的广告极限词/限流词一键替换为推荐温和措辞。
    static func applyMildReplacements(to text: String) -> (text: String, replacedCount: Int) {
        guard !text.isEmpty else { return (text, 0) }
        var working = text
        var totalReplaced = 0

        for rule in wordRules {
            guard let replacement = rule.replacements.first, !replacement.isEmpty else { continue }
            let options: String.CompareOptions = rule.caseInsensitive ? [.caseInsensitive] : []
            var searchStart = working.startIndex
            while searchStart < working.endIndex,
                  let range = working.range(of: rule.term, options: options, range: searchStart..<working.endIndex) {
                if rule.caseInsensitive && !isASCIIWordBoundary(range, in: working) {
                    searchStart = range.upperBound
                    continue
                }
                working.replaceSubrange(range, with: replacement)
                totalReplaced += 1
                let nextIndex = working.index(range.lowerBound, offsetBy: replacement.count, limitedBy: working.endIndex) ?? working.endIndex
                searchStart = nextIndex
            }
        }

        return (working, totalReplaced)
    }

    /// 对整份草稿执行一键温和词替换（标题、首行钩子与正文）。
    static func applyMildReplacements(to draft: SocialPublishDraft) -> (draft: SocialPublishDraft, replacedCount: Int) {
        var updated = draft
        let t = applyMildReplacements(to: draft.title)
        let h = applyMildReplacements(to: draft.hookLine)
        let b = applyMildReplacements(to: draft.body)
        updated.title = t.text
        updated.hookLine = h.text
        updated.body = b.text
        return (updated, t.replacedCount + h.replacedCount + b.replacedCount)
    }

    /// 联动 `SocialExportRedactor`（`ExportSanitizer` + 扩展私密路径/令牌/私钥脱敏）对整份草稿执行一键脱敏。
    static func sanitizeDraft(
        _ draft: SocialPublishDraft,
        options: ExportSanitizationOptions = .safeDefault
    ) -> (draft: SocialPublishDraft, report: ExportSanitizationReport) {
        var updated = draft
        var aggregate = ExportSanitizationReport.clean

        let titleRes = SocialExportRedactor.sanitize(draft.title, options: options)
        updated.title = titleRes.text
        aggregate.merge(titleRes.report)

        let hookRes = SocialExportRedactor.sanitize(draft.hookLine, options: options)
        updated.hookLine = hookRes.text
        aggregate.merge(hookRes.report)

        let bodyRes = SocialExportRedactor.sanitize(draft.body, options: options)
        updated.body = bodyRes.text
        aggregate.merge(bodyRes.report)

        let notesRes = SocialExportRedactor.sanitize(draft.notes, options: options)
        updated.notes = notesRes.text
        aggregate.merge(notesRes.report)

        return (updated, aggregate)
    }

    // MARK: - 黄金发布时段推荐

    /// 各平台黄金高活跃发布时间窗口表。
    static func goldenWindows(for platform: SocialPlatform) -> [SocialTimeWindow] {
        switch platform {
        case .xiaohongshu:
            return [
                SocialTimeWindow(startHour: 12, startMinute: 0, endHour: 13, endMinute: 30, label: "午休刷图窗", reason: "午饭后轻阅读与收藏转化高"),
                SocialTimeWindow(startHour: 19, startMinute: 0, endHour: 22, endMinute: 0, label: "晚间种草高峰", reason: "全天流量峰值，干货轮播点赞收藏率高")
            ]
        case .xThread:
            return [
                SocialTimeWindow(startHour: 8, startMinute: 30, endHour: 10, endMinute: 0, label: "早间科技资讯窗", reason: "开发者与产品经理通勤刷推高峰"),
                SocialTimeWindow(startHour: 20, startMinute: 30, endHour: 23, endMinute: 0, label: "晚间跨时区讨论窗", reason: "兼顾国内晚间与欧美清晨互动")
            ]
        case .wechatArticle:
            return [
                SocialTimeWindow(startHour: 7, startMinute: 30, endHour: 9, endMinute: 0, label: "早通勤深度阅读窗", reason: "打开率稳定，适合长文收藏"),
                SocialTimeWindow(startHour: 20, startMinute: 0, endHour: 22, endMinute: 0, label: "晚间黄金推文窗", reason: "在看与朋友圈转发高峰期")
            ]
        case .wechatMoments:
            return [
                SocialTimeWindow(startHour: 8, startMinute: 0, endHour: 9, endMinute: 0, label: "早间开机刷屏窗", reason: "信息流干净，触达率高"),
                SocialTimeWindow(startHour: 12, startMinute: 0, endHour: 13, endMinute: 0, label: "午间休闲窗", reason: "点赞互动意愿强"),
                SocialTimeWindow(startHour: 21, startMinute: 0, endHour: 22, endMinute: 30, label: "睡前私域互动窗", reason: "私域评论与咨询高峰")
            ]
        case .shortVideo:
            return [
                SocialTimeWindow(startHour: 12, startMinute: 0, endHour: 13, endMinute: 30, label: "午休短视频窗", reason: "快速消费完播率高"),
                SocialTimeWindow(startHour: 18, startMinute: 30, endHour: 21, endMinute: 30, label: "晚间主流量池", reason: "算法冷启动推流池最大")
            ]
        case .battleLanding:
            return [
                SocialTimeWindow(startHour: 10, startMinute: 0, endHour: 11, endMinute: 30, label: "上午摸鱼体验窗", reason: "桌面与移动端打开外链意愿强"),
                SocialTimeWindow(startHour: 15, startMinute: 0, endHour: 17, endMinute: 0, label: "下午茶互动盲测窗", reason: "适合在社群/频道发起投票互动")
            ]
        case .podcastAudiogram:
            return [
                SocialTimeWindow(startHour: 7, startMinute: 30, endHour: 9, endMinute: 30, label: "早通勤戴耳机窗", reason: "音频切片完听率高"),
                SocialTimeWindow(startHour: 17, startMinute: 30, endHour: 19, endMinute: 30, label: "晚通勤收听窗", reason: "下班路上最易触发听觉种草")
            ]
        }
    }

    /// 评估草稿计划时间是否命中平台黄金窗口，并给出下一个建议发布时间槽。
    static func evaluateGoldenWindow(
        for platform: SocialPlatform,
        scheduledAt: Date?,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> SocialGoldenWindowRecommendation {
        let windows = goldenWindows(for: platform)
        let nextSlot = recommendedNextSlot(for: platform, relativeTo: referenceDate, calendar: calendar)

        guard let scheduledAt else {
            let preferred = windows.last ?? windows.first
            let hint = preferred.map { "\($0.label)（\($0.formattedRange)）" } ?? "晚间活跃时段"
            return SocialGoldenWindowRecommendation(
                platform: platform,
                windows: windows,
                scheduledAt: nil,
                isWithinGoldenWindow: false,
                matchedWindow: nil,
                nextRecommendedSlot: nextSlot,
                summaryText: "尚未排期，建议落在 \(platform.shortName) 黄金窗：\(hint)"
            )
        }

        let comps = calendar.dateComponents([.hour, .minute], from: scheduledAt)
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0

        if let matched = windows.first(where: { $0.contains(hour: hour, minute: minute) }) {
            return SocialGoldenWindowRecommendation(
                platform: platform,
                windows: windows,
                scheduledAt: scheduledAt,
                isWithinGoldenWindow: true,
                matchedWindow: matched,
                nextRecommendedSlot: nextSlot,
                summaryText: "已命中「\(matched.label)」\(matched.formattedRange) · \(matched.reason)"
            )
        }

        let ranges = windows.map(\.formattedRange).joined(separator: " / ")
        return SocialGoldenWindowRecommendation(
            platform: platform,
            windows: windows,
            scheduledAt: scheduledAt,
            isWithinGoldenWindow: false,
            matchedWindow: nil,
            nextRecommendedSlot: nextSlot,
            summaryText: "当前排期不在黄金窗内，\(platform.shortName) 推荐时段：\(ranges)"
        )
    }

    /// 计算 `referenceDate` 之后的下一个平台黄金时间窗口起点（若当天窗口均已过，则顺延至次日首个窗口）。
    static func recommendedNextSlot(
        for platform: SocialPlatform,
        relativeTo referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> Date {
        let windows = goldenWindows(for: platform)
        guard !windows.isEmpty else { return referenceDate.addingTimeInterval(3600) }

        let nowComps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: referenceDate)
        let nowMinutes = (nowComps.hour ?? 0) * 60 + (nowComps.minute ?? 0)

        for window in windows {
            if window.startTotalMinutes > nowMinutes + 10 {
                var target = nowComps
                target.hour = window.startHour
                target.minute = window.startMinute
                target.second = 0
                if let date = calendar.date(from: target) {
                    return date
                }
            }
        }

        // 当天已无后续窗口：落到明天第一个黄金窗起点
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: referenceDate) ?? referenceDate.addingTimeInterval(86_400)
        var target = calendar.dateComponents([.year, .month, .day], from: tomorrow)
        target.hour = windows[0].startHour
        target.minute = windows[0].startMinute
        target.second = 0
        return calendar.date(from: target) ?? tomorrow
    }

    // MARK: - 首行钩子与完播结构评估

    static func evaluateHook(openingLine: String) -> SocialHookAnalysis {
        let trimmed = openingLine.trimmingCharacters(in: .whitespacesAndNewlines)
        let len = trimmed.count
        guard len > 0 else {
            return SocialHookAnalysis(
                openingLine: "",
                length: 0,
                hasQuestionOrCuriosity: false,
                hasNumberOrMetric: false,
                hasContrastOrPainPoint: false,
                score: 0,
                feedback: "缺少首行钩子，前 2 秒极易流失读者"
            )
        }

        let hasQuestion = trimmed.contains("?") || trimmed.contains("？") || trimmed.contains("为什么") || trimmed.contains("怎么") || trimmed.contains("到底")
        let hasNumber = trimmed.range(of: #"\d+"#, options: .regularExpression) != nil
        let painPointKeywords = ["别再", "避坑", "反常识", "实测", "真相", "差距", "踩坑", "对比", "复盘", "盲测", "居然", "其实", "拆解", "不要"]
        let hasContrast = painPointKeywords.contains { trimmed.contains($0) }

        var score = 6
        if (10...42).contains(len) {
            score += 7
        } else if (6...60).contains(len) {
            score += 4
        } else {
            score += 1
        }
        if hasQuestion { score += 4 }
        if hasNumber { score += 4 }
        if hasContrast { score += 4 }
        score = min(25, score)

        let feedback: String
        if score >= 20 {
            feedback = "首行钩子具备强悬念/数字/痛点抓手（\(len) 字），前 3 秒留存预期优秀"
        } else if score >= 14 {
            feedback = "首行清晰（\(len) 字），补充具体数字或反问对比可进一步拉高点击"
        } else {
            feedback = "首行偏平淡（\(len) 字），建议提炼核心痛点或反常识结论放在第一句"
        }

        return SocialHookAnalysis(
            openingLine: trimmed,
            length: len,
            hasQuestionOrCuriosity: hasQuestion,
            hasNumberOrMetric: hasNumber,
            hasContrastOrPainPoint: hasContrast,
            score: score,
            feedback: feedback
        )
    }

    private static func evaluateStructureAndTiming(
        draft: SocialPublishDraft,
        goldenWindow: SocialGoldenWindowRecommendation
    ) -> (score: Int, summary: String, tips: [String]) {
        var score = 0
        var tips: [String] = []

        // 1) 平台适配合适字数（最多 8 分）
        let chars = draft.characterCount
        let range = draft.platform.recommendedCharacterRange
        if range.contains(chars) {
            score += 8
        } else if chars >= max(20, range.lowerBound / 2) && chars <= range.upperBound * 2 {
            score += 4
            if chars < range.lowerBound {
                tips.append("当前正文 \(chars) 字偏短，\(draft.platform.shortName) 建议 \(range.lowerBound)~\(range.upperBound) 字。")
            } else {
                tips.append("当前正文 \(chars) 字偏长，建议精简或拆分段落提升完播率。")
            }
        } else {
            tips.append("正文长度（\(chars) 字）与 \(draft.platform.shortName) 推荐区间（\(range.lowerBound)~\(range.upperBound) 字）偏差较大。")
        }

        // 2) 分段呼吸感 / 列表化结构（最多 5 分）
        let nonEmptyLines = draft.body
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if nonEmptyLines.count >= 3 {
            score += 5
        } else if nonEmptyLines.count >= 2 {
            score += 3
        } else {
            tips.append("建议拆分为 3 段以上或加入编号要点，避免移动端大段文字劝退。")
        }

        // 3) 话题标签完整度（最多 4 分）
        let tagRange = draft.platform.idealTagCountRange
        if tagRange.contains(draft.tags.count) {
            score += 4
        } else if !draft.tags.isEmpty {
            score += 2
        } else if tagRange.lowerBound > 0 {
            tips.append("补充 \(tagRange.lowerBound)~\(tagRange.upperBound) 个精准话题标签以提升搜索推荐。")
        }

        // 4) 互动 CTA 引导（最多 3 分）
        let ctaKeywords = ["评论区", "聊聊", "收藏", "转发", "投票", "在看", "留言", "点赞", "你怎么看", "反例"]
        let fullText = draft.hookLine + "\n" + draft.body
        if ctaKeywords.contains(where: { fullText.contains($0) }) {
            score += 3
        } else {
            tips.append("结尾增加一句自然互动提问（如“你在实际场景里怎么选？评论区聊聊”）。")
        }

        // 5) 黄金时段对齐（最多 5 分）
        if goldenWindow.isWithinGoldenWindow {
            score += 5
        } else if draft.scheduledAt != nil {
            score += 2
        }

        let summary: String
        if score >= 20 {
            summary = "篇幅（\(chars) 字）、分段节奏、标签与互动 CTA 均契合 \(draft.platform.shortName)"
        } else if score >= 13 {
            summary = "基础结构完整（\(chars) 字），微调标签或互动引导即可进一步提分"
        } else {
            summary = "结构与排期尚不完整（\(chars) 字），建议按下方建议补齐"
        }
        return (min(25, score), summary, tips)
    }

    private static func isASCIIWordBoundary(_ range: Range<String.Index>, in text: String) -> Bool {
        if range.lowerBound > text.startIndex {
            let prev = text[text.index(before: range.lowerBound)]
            if prev.isASCII && (prev.isLetter || prev.isNumber) {
                return false
            }
        }
        if range.upperBound < text.endIndex {
            let next = text[range.upperBound]
            if next.isASCII && (next.isLetter || next.isNumber) {
                return false
            }
        }
        return true
    }
}


// MARK: - Round 5/5: 社媒宣发包 Markdown / JSON 批量归档导出

/// 批量归档导出格式。
enum SocialArchiveFormat: String, CaseIterable, Identifiable, Codable, Sendable {
    case markdown
    case json

    var id: String { rawValue }

    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        case .json:     return "json"
        }
    }

    var displayName: String {
        switch self {
        case .markdown: return "Markdown 宣发手册 (.md)"
        case .json:     return "JSON 结构化资产包 (.json)"
        }
    }
}

/// 归档包中的单篇草稿条目（附带导出时的自检快照摘要）。
struct SocialCampaignArchiveEntry: Codable, Equatable, Sendable {
    var draft: SocialPublishDraft
    var auditScore: Int
    var auditGrade: SocialAuditGrade
    var sensitiveWordCount: Int
    var isWithinGoldenWindow: Bool
}

/// 可跨设备导入/存档的社媒宣发 JSON 归档包结构。
struct SocialCampaignArchivePackage: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1

    var schemaVersion: Int
    var exportedAt: Date
    var packageTitle: String
    var campaign: SocialCampaignRecord?
    var sanitizationSummary: String
    var totalDrafts: Int
    var entries: [SocialCampaignArchiveEntry]
}

/// 单次归档导出产出物（文本 + 原始字节 + 建议文件名 + SafeShare 脱敏统计）。
struct SocialCampaignArchiveExportResult: Equatable, Sendable {
    let format: SocialArchiveFormat
    let suggestedFilename: String
    let content: String
    let data: Data
    let sanitizationReport: ExportSanitizationReport
    let draftCount: Int
}

/// 社媒宣发包 Markdown / JSON 批量归档导出器（默认联动 SafeShare 自动脱敏）。
enum SocialCampaignArchiveExporter {

    /// 将多篇草稿或整场 7 天战役导出为结构化 Markdown 宣发归档包。
    static func exportMarkdown(
        drafts: [SocialPublishDraft],
        title: String = "Kown 社媒宣发归档包",
        campaign: SocialCampaignRecord? = nil,
        sanitization: ExportSanitizationOptions = .safeDefault,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) -> SocialCampaignArchiveExportResult {
        let prepared = prepareEntries(
            drafts: drafts,
            sanitization: sanitization,
            referenceDate: referenceDate,
            calendar: calendar
        )
        let dateFormatter = makeArchiveDateFormatter()
        let cleanTitle = sanitizeHeaderTitle(title, options: sanitization)

        var lines: [String] = []
        lines.append("# \(cleanTitle)")
        lines.append("")
        lines.append("- 导出时间：\(dateFormatter.string(from: referenceDate))")
        lines.append("- 收录草稿：\(prepared.entries.count) 篇")
        if let campaign {
            lines.append("- 宣发战役：\(campaign.topic)（\(campaign.strategyName)）")
        }
        lines.append("- 隐私安全：\(prepared.sanitizationReport.summaryText)")
        lines.append("")

        if !prepared.entries.isEmpty {
            lines.append("## 排期总览")
            lines.append("")
            lines.append("| 序号/波次 | 平台 | 状态 | 计划时间 | 自检评分 | 标题 |")
            lines.append("| :--- | :--- | :--- | :--- | :---: | :--- |")
            for (index, entry) in prepared.entries.enumerated() {
                let d = entry.draft
                let waveCol: String = {
                    if let offset = d.campaignDayOffset {
                        let role = d.campaignWaveRole.map { " · \($0)" } ?? ""
                        return "Day \(offset + 1)\(role)"
                    }
                    return "#\(index + 1)"
                }()
                let scheduleCol = d.scheduledAt.map { dateFormatter.string(from: $0) } ?? "未排期"
                let scoreCol = "\(entry.auditScore) (\(entry.auditGrade.rawValue))"
                lines.append("| \(escapeTableCell(waveCol)) | \(d.platform.shortName) | \(d.status.displayName) | \(scheduleCol) | \(scoreCol) | \(escapeTableCell(d.title)) |")
            }
            lines.append("")
        }

        lines.append("## 正文与发前自检明细")
        lines.append("")

        for (index, entry) in prepared.entries.enumerated() {
            let d = entry.draft
            lines.append("### \(index + 1). [\(d.platform.displayName)] \(d.title)")
            lines.append("")
            lines.append("- 看板状态：\(d.status.displayName)")
            if let scheduledAt = d.scheduledAt {
                lines.append("- 计划发布：\(dateFormatter.string(from: scheduledAt))（\(entry.isWithinGoldenWindow ? "命中黄金时段" : "非黄金时段")）")
            }
            if !d.tags.isEmpty {
                lines.append("- 话题标签：\(d.formattedHashtagLine)")
            }
            if let source = d.source {
                lines.append("- 来源会话：\(source.conversationTitle)")
            }
            lines.append("- 发前自检：\(entry.auditScore)/100（\(entry.auditGrade.rawValue) 级，敏感词命中 \(entry.sensitiveWordCount) 处）")
            lines.append("")

            if !d.hookLine.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("> **首行钩子**：\(d.hookLine.trimmingCharacters(in: .whitespacesAndNewlines))")
                lines.append("")
            }
            if !d.body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append(d.body.trimmingCharacters(in: .whitespacesAndNewlines))
                lines.append("")
            }
            if !d.notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                lines.append("**制作备注**：\(d.notes.trimmingCharacters(in: .whitespacesAndNewlines))")
                lines.append("")
            }
            lines.append("---")
            lines.append("")
        }

        let markdown = lines.joined(separator: "\n")
        let data = Data(markdown.utf8)
        let filename = makeFilename(base: cleanTitle, format: .markdown, date: referenceDate)
        return SocialCampaignArchiveExportResult(
            format: .markdown,
            suggestedFilename: filename,
            content: markdown,
            data: data,
            sanitizationReport: prepared.sanitizationReport,
            draftCount: prepared.entries.count
        )
    }

    /// 将多篇草稿或整场战役导出为可逆序列化 JSON 资产包。
    static func exportJSON(
        drafts: [SocialPublishDraft],
        title: String = "Kown 社媒宣发归档包",
        campaign: SocialCampaignRecord? = nil,
        sanitization: ExportSanitizationOptions = .safeDefault,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) throws -> SocialCampaignArchiveExportResult {
        let prepared = prepareEntries(
            drafts: drafts,
            sanitization: sanitization,
            referenceDate: referenceDate,
            calendar: calendar
        )
        let cleanTitle = sanitizeHeaderTitle(title, options: sanitization)
        let package = SocialCampaignArchivePackage(
            schemaVersion: SocialCampaignArchivePackage.currentSchemaVersion,
            exportedAt: referenceDate,
            packageTitle: cleanTitle,
            campaign: campaign,
            sanitizationSummary: prepared.sanitizationReport.summaryText,
            totalDrafts: prepared.entries.count,
            entries: prepared.entries
        )

        let encoder = SocialPublishDraftStore.makeJSONEncoder()
        let data = try encoder.encode(package)
        let content = String(data: data, encoding: .utf8) ?? "{}"
        let filename = makeFilename(base: cleanTitle, format: .json, date: referenceDate)
        return SocialCampaignArchiveExportResult(
            format: .json,
            suggestedFilename: filename,
            content: content,
            data: data,
            sanitizationReport: prepared.sanitizationReport,
            draftCount: prepared.entries.count
        )
    }

    /// 解析 JSON 宣发归档包（用于跨设备迁移与单测往返校验）。
    static func decodeJSONArchive(from data: Data) throws -> SocialCampaignArchivePackage {
        let decoder = SocialPublishDraftStore.makeJSONDecoder()
        return try decoder.decode(SocialCampaignArchivePackage.self, from: data)
    }

    /// 一键将 Markdown + JSON 双格式归档包原子写入指定目录。
    static func writeBundle(
        drafts: [SocialPublishDraft],
        to directoryURL: URL,
        title: String = "Kown 社媒宣发归档包",
        campaign: SocialCampaignRecord? = nil,
        sanitization: ExportSanitizationOptions = .safeDefault,
        referenceDate: Date = Date(),
        calendar: Calendar = .current
    ) throws -> (markdownURL: URL, jsonURL: URL, sanitizationReport: ExportSanitizationReport) {
        let mdResult = exportMarkdown(
            drafts: drafts,
            title: title,
            campaign: campaign,
            sanitization: sanitization,
            referenceDate: referenceDate,
            calendar: calendar
        )
        let jsonResult = try exportJSON(
            drafts: drafts,
            title: title,
            campaign: campaign,
            sanitization: sanitization,
            referenceDate: referenceDate,
            calendar: calendar
        )

        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let mdURL = directoryURL.appendingPathComponent(mdResult.suggestedFilename)
        let jsonURL = directoryURL.appendingPathComponent(jsonResult.suggestedFilename)
        try mdResult.data.write(to: mdURL, options: .atomic)
        try jsonResult.data.write(to: jsonURL, options: .atomic)
        return (mdURL, jsonURL, mdResult.sanitizationReport)
    }

    // MARK: - 内部辅助

    private static func prepareEntries(
        drafts: [SocialPublishDraft],
        sanitization: ExportSanitizationOptions,
        referenceDate: Date,
        calendar: Calendar
    ) -> (entries: [SocialCampaignArchiveEntry], sanitizationReport: ExportSanitizationReport) {
        let sorted = drafts.sorted { lhs, rhs in
            let ld = lhs.campaignDayOffset ?? Int.max
            let rd = rhs.campaignDayOffset ?? Int.max
            if ld != rd { return ld < rd }
            return (lhs.scheduledAt ?? lhs.createdAt) < (rhs.scheduledAt ?? rhs.createdAt)
        }

        var aggregate: ExportSanitizationReport = sanitization.enabled ? .clean : .bypassed
        var entries: [SocialCampaignArchiveEntry] = []

        for draft in sorted {
            let finalDraft: SocialPublishDraft
            if sanitization.enabled {
                let sanitized = SocialPrePublishAuditEngine.sanitizeDraft(draft, options: sanitization)
                finalDraft = sanitized.draft
                aggregate.merge(sanitized.report)
            } else {
                finalDraft = draft
            }
            let report = SocialPrePublishAuditEngine.audit(
                draft: finalDraft,
                referenceDate: referenceDate,
                calendar: calendar,
                sanitizationOptions: sanitization
            )
            entries.append(
                SocialCampaignArchiveEntry(
                    draft: finalDraft,
                    auditScore: report.viralPotentialScore,
                    auditGrade: report.grade,
                    sensitiveWordCount: report.sensitiveWordHits.count,
                    isWithinGoldenWindow: report.goldenWindow.isWithinGoldenWindow
                )
            )
        }

        return (entries, aggregate)
    }

    private static func sanitizeHeaderTitle(_ title: String, options: ExportSanitizationOptions) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = trimmed.isEmpty ? "Kown 社媒宣发归档包" : trimmed
        guard options.enabled else { return base }
        return ExportSanitizer.sanitize(base, options: options).text
    }

    private static func makeFilename(base: String, format: SocialArchiveFormat, date: Date) -> String {
        let invalid = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let cleaned = base
            .components(separatedBy: invalid)
            .joined(separator: "-")
            .replacingOccurrences(of: " ", with: "-")
        let prefix = cleaned.isEmpty ? "kown-social-pack" : String(cleaned.prefix(36))
        let df = DateFormatter()
        df.dateFormat = "yyyyMMdd-HHmm"
        return "\(prefix)-\(df.string(from: date)).\(format.fileExtension)"
    }

    private static func makeArchiveDateFormatter() -> DateFormatter {
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }

    private static func escapeTableCell(_ text: String) -> String {
        text.replacingOccurrences(of: "|", with: "\\|")
            .replacingOccurrences(of: "\n", with: " ")
    }
}
