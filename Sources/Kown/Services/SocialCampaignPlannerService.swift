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
