import XCTest
@testable import Kown

@MainActor
final class SocialMediaHubAndCalendarTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempStoreURL() -> URL {
        FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-social-hub-tests")
            .appendingPathComponent(UUID().uuidString)
            .appendingPathComponent("social-publish-drafts.json")
    }

    private func makeFixedDate(year: Int = 2026, month: Int = 12, day: Int = 28, hour: Int = 10, minute: Int = 0) -> Date {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        var comps = DateComponents()
        comps.year = year
        comps.month = month
        comps.day = day
        comps.hour = hour
        comps.minute = minute
        comps.second = 0
        return calendar.date(from: comps)!
    }

    private func makeShanghaiCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        return calendar
    }

    // MARK: - 1. 草稿生命周期与四态看板流转

    func testDraftLifecycleAndFourStageKanbanTransitions() {
        let store = SocialPublishDraftStore(storeURL: makeTempStoreURL(), loadFromDisk: false, debounceNanoseconds: 5_000_000)

        let created = store.createDraft(
            title: "端侧多模型实测结论",
            platform: .xiaohongshu,
            status: .idea,
            hookLine: "为什么我把 3 个模型放在同一张表里跑了 7 天？",
            body: "实测对比了速度、稳定性与长文结构。",
            tags: ["#AI实测", "效率工具", "ai实测"]
        )

        XCTAssertEqual(created.status, .idea)
        XCTAssertNil(created.publishedAt)
        XCTAssertEqual(created.tags, ["AI实测", "效率工具"])

        // 灵感 -> 制作中 -> 待发布 -> 已发布
        let s1 = store.advanceDraftStatus(id: created.id)
        XCTAssertEqual(s1?.status, .inProgress)
        XCTAssertNil(s1?.publishedAt)

        let s2 = store.advanceDraftStatus(id: created.id)
        XCTAssertEqual(s2?.status, .readyToPublish)
        XCTAssertNil(s2?.publishedAt)

        let publishTime = makeFixedDate(hour: 20, minute: 0)
        let s3 = store.advanceDraftStatus(id: created.id, now: publishTime)
        XCTAssertEqual(s3?.status, .published)
        XCTAssertEqual(s3?.publishedAt, publishTime)
        XCTAssertNil(store.advanceDraftStatus(id: created.id))

        // 回退到待发布应清除 publishedAt
        let reverted = store.revertDraftStatus(id: created.id)
        XCTAssertEqual(reverted?.status, .readyToPublish)
        XCTAssertNil(reverted?.publishedAt)

        let counts = store.statusCounts()
        XCTAssertEqual(counts[.readyToPublish], 1)
        XCTAssertEqual(counts[.published], 0)
    }

    // MARK: - 2. 标签检索、多维过滤与来源会话溯源

    func testDraftSearchTagFilteringAndSourceProvenance() {
        let store = SocialPublishDraftStore(storeURL: makeTempStoreURL(), loadFromDisk: false)
        let convID = UUID()

        let d1 = store.createDraft(
            title: "多模型代码审查对比",
            platform: .xThread,
            status: .readyToPublish,
            body: "实测 4 个模型对 Swift 6 并发代码的找 Bug 能力。",
            tags: ["Swift6", "AI评测"],
            scheduledAt: makeFixedDate(hour: 21, minute: 0),
            source: SocialDraftSourceProvenance(
                conversationID: convID,
                conversationTitle: "Swift6 并发重构圆桌讨论",
                turnIndex: 3,
                excerpt: "严格并发检查能提前拦截数据竞争"
            )
        )
        _ = store.createDraft(
            title: "周末播客声波切片",
            platform: .podcastAudiogram,
            status: .idea,
            body: "双主播讨论本地隐私脱敏方案。",
            tags: ["播客", "隐私安全"]
        )

        XCTAssertEqual(store.allTags.count, 4)

        var filter = SocialPublishDraftFilter(searchQuery: "圆桌讨论")
        XCTAssertEqual(store.filteredDrafts(using: filter).map(\.id), [d1.id])

        filter = SocialPublishDraftFilter(platform: .xThread, tag: "swift6", onlyScheduled: true)
        XCTAssertEqual(store.filteredDrafts(using: filter).map(\.id), [d1.id])

        filter = SocialPublishDraftFilter(platform: .shortVideo)
        XCTAssertTrue(store.filteredDrafts(using: filter).isEmpty)
    }

    // MARK: - 3. 后台异步防抖 JSON 持久化往返

    func testDebouncedAsyncJSONPersistenceRoundTrip() async {
        let url = makeTempStoreURL()
        let store = SocialPublishDraftStore(storeURL: url, loadFromDisk: false, debounceNanoseconds: 20_000_000)

        let draft = store.createDraft(
            title: "防抖持久化校验草稿",
            platform: .wechatArticle,
            status: .inProgress,
            hookLine: "如何搭建零冲突多路协作研发流水线？",
            body: "核心在于严格文件所有权与独立测试闭环。",
            tags: ["工程化", "多Agent"]
        )
        store.updateDraft(id: draft.id) { item in
            item.notes = "二次编辑应合并写入"
        }

        await store.flushPersistence()
        XCTAssertNotNil(store.lastSavedAt)
        XCTAssertNil(store.lastPersistenceError)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))

        let reloaded = SocialPublishDraftStore(storeURL: url, loadFromDisk: true)
        XCTAssertEqual(reloaded.drafts.count, 1)
        XCTAssertEqual(reloaded.drafts.first?.id, draft.id)
        XCTAssertEqual(reloaded.drafts.first?.notes, "二次编辑应合并写入")
        XCTAssertEqual(reloaded.drafts.first?.platform, .wechatArticle)
    }

    // MARK: - 4. 7 天跨平台宣发战役自动排期规划与落库

    func testSevenDayCrossPlatformCampaignPlanGenerationAndMaterialization() {
        let calendar = makeShanghaiCalendar()
        let start = makeFixedDate(year: 2026, month: 12, day: 28, hour: 9, minute: 0)
        let sourceMarkdown = """
        # 核心结论
        - 多模型圆桌比单模型盲答显著降低幻觉率
        - 折叠屏双栏工作台让对比与编辑无需来回切换
        - 发前隐私与极限词自检是高完播率的前提
        """

        let plan = SocialCampaignPlannerService.generatePlan(
            topic: "iPhone Duo 折叠屏多模型创作流",
            sourceText: sourceMarkdown,
            sourceTitle: "Duo 工作流复盘",
            startDate: start,
            strategy: .sevenDayCrossPlatform,
            calendar: calendar
        )

        XCTAssertEqual(plan.waves.count, 7)
        XCTAssertEqual(plan.waves.map(\.dayOffset), [0, 1, 2, 3, 4, 5, 6])
        XCTAssertEqual(plan.waves[0].platform, .xThread)
        XCTAssertEqual(plan.waves[1].platform, .xiaohongshu)
        XCTAssertEqual(plan.waves[2].platform, .wechatArticle)
        XCTAssertEqual(plan.waves[6].platform, .shortVideo)
        XCTAssertTrue(plan.extractedTakeaways.contains { $0.contains("多模型圆桌") })

        // 验证排期时间跨度严格错峰递增
        for idx in 1..<plan.waves.count {
            XCTAssertGreaterThan(plan.waves[idx].scheduledAt, plan.waves[idx - 1].scheduledAt)
        }

        // 一键落库到 DraftStore
        let store = SocialPublishDraftStore(storeURL: makeTempStoreURL(), loadFromDisk: false)
        let materialized = SocialCampaignPlannerService.materializePlan(plan, into: store)
        XCTAssertEqual(materialized.count, 7)
        XCTAssertEqual(store.campaigns.count, 1)
        XCTAssertEqual(store.drafts(inCampaign: plan.id).count, 7)
        XCTAssertTrue(materialized.allSatisfy { $0.status == .readyToPublish && $0.campaignID == plan.id })
    }

    // MARK: - 5. 战役节奏模板切换与自定义平台子集

    func testCampaignStrategyVariantsAndPlatformSubsetFiltering() {
        let calendar = makeShanghaiCalendar()
        let start = makeFixedDate()

        let sprint = SocialCampaignPlannerService.generatePlan(
            topic: "新模型首发实测",
            startDate: start,
            strategy: .threeDayHotSprint,
            calendar: calendar
        )
        XCTAssertEqual(sprint.waves.count, 3)

        let subset = SocialCampaignPlannerService.generatePlan(
            topic: "定向双平台投放",
            startDate: start,
            strategy: .sevenDayCrossPlatform,
            selectedPlatforms: [.xiaohongshu, .wechatMoments],
            calendar: calendar
        )
        XCTAssertEqual(subset.waves.count, 2)
        XCTAssertEqual(Set(subset.waves.map(\.platform)), Set([.xiaohongshu, .wechatMoments]))
    }

    // MARK: - 6. EventKit 系统提醒事项联动与部分失败容错

    func testReminderSchedulingSyncAndPartialFailureResilience() async {
        actor MockScheduler: SocialReminderScheduling {
            var recordedTitles: [String] = []
            let failKeyword: String

            init(failKeyword: String) {
                self.failKeyword = failKeyword
            }

            func createPublishReminder(title: String, notes: String?, due: Date?) async throws -> Date? {
                if title.contains(failKeyword) {
                    throw NSError(domain: "MockEventKit", code: 403, userInfo: [NSLocalizedDescriptionKey: "模拟权限拒绝"])
                }
                recordedTitles.append(title)
                return due
            }
        }

        let store = SocialPublishDraftStore(storeURL: makeTempStoreURL(), loadFromDisk: false)
        let d1 = store.createDraft(
            title: "正常排期小红书笔记",
            platform: .xiaohongshu,
            status: .readyToPublish,
            scheduledAt: makeFixedDate(hour: 19, minute: 30)
        )
        let d2 = store.createDraft(
            title: "受限失败项短视频",
            platform: .shortVideo,
            status: .readyToPublish,
            scheduledAt: makeFixedDate(day: 29, hour: 20, minute: 0)
        )

        let scheduler = MockScheduler(failKeyword: "受限失败项")
        let result = await SocialCampaignPlannerService.syncReminders(
            for: [d1, d2],
            in: store,
            scheduler: scheduler
        )

        XCTAssertEqual(result.succeeded.count, 1)
        XCTAssertEqual(result.failures.count, 1)
        XCTAssertEqual(store.draft(id: d1.id)?.reminderScheduled, true)
        XCTAssertEqual(store.draft(id: d2.id)?.reminderScheduled, false)

        let titles = await scheduler.recordedTitles
        XCTAssertEqual(titles.count, 1)
        XCTAssertTrue(titles[0].contains("小红书"))
    }

    // MARK: - 7. 发前隐私残留扫描（联动 ExportSanitizer）与一键脱敏

    func testPrePublishPrivacyAuditDetectsAndRedactsPIIAndAPIKeys() {
        let leakyDraft = SocialPublishDraft(
            title: "真实排障记录",
            platform: .xThread,
            hookLine: "实测接口报错排查全过程，避坑 3 个关键点：",
            body: """
            1. 联系测试手机号 13812345678 复现了问题。
            2. 日志发到了 dev.ops@example.com，里面竟然带了 sk-proj-AbCdEfGhIjKlMnOpQrStUvWx123456 密钥！
            """,
            tags: ["避坑", "AI开发"],
            scheduledAt: makeFixedDate(hour: 21, minute: 0)
        )

        let beforeAudit = SocialPrePublishAuditEngine.audit(
            draft: leakyDraft,
            referenceDate: makeFixedDate(hour: 18, minute: 0),
            calendar: makeShanghaiCalendar()
        )
        XCTAssertTrue(beforeAudit.privacyReport.hasSensitiveContent)
        XCTAssertGreaterThanOrEqual(beforeAudit.privacyReport.totalHits, 3)
        XCTAssertEqual(beforeAudit.privacyReport.countsByCategory["密钥"], 1)
        XCTAssertFalse(beforeAudit.canPublishDirectly)
        XCTAssertLessThan(beforeAudit.privacySafetyScore, 15)

        let sanitized = SocialPrePublishAuditEngine.sanitizeDraft(leakyDraft)
        XCTAssertFalse(sanitized.draft.body.contains("13812345678"))
        XCTAssertFalse(sanitized.draft.body.contains("dev.ops@example.com"))
        XCTAssertFalse(sanitized.draft.body.contains("sk-proj-"))

        let afterAudit = SocialPrePublishAuditEngine.audit(
            draft: sanitized.draft,
            referenceDate: makeFixedDate(hour: 18, minute: 0),
            calendar: makeShanghaiCalendar()
        )
        XCTAssertFalse(afterAudit.privacyReport.hasSensitiveContent)
        XCTAssertEqual(afterAudit.privacySafetyScore, 25)
        XCTAssertTrue(afterAudit.canPublishDirectly)
    }

    // MARK: - 8. 广告法极限词与平台限流词检测及一键温和替换

    func testPrePublishExtremeWordsAndThrottleDetectionWithMildReplacements() {
        let riskyDraft = SocialPublishDraft(
            title: "全网第一效率工具实测",
            platform: .xiaohongshu,
            hookLine: "这绝对是最好用的 100% 稳赚不赔工作流！",
            body: "想要模板的朋友直接加我微信领取，或者私信领完整资料包。",
            tags: ["效率工具", "AI"],
            scheduledAt: makeFixedDate(hour: 20, minute: 0)
        )

        let audit = SocialPrePublishAuditEngine.audit(
            draft: riskyDraft,
            calendar: makeShanghaiCalendar()
        )
        let terms = Set(audit.sensitiveWordHits.map(\.term))
        XCTAssertTrue(terms.contains("全网第一"))
        XCTAssertTrue(terms.contains("绝对"))
        XCTAssertTrue(terms.contains("最好"))
        XCTAssertTrue(terms.contains("100%"))
        XCTAssertTrue(terms.contains("加我微信"))
        XCTAssertFalse(audit.canPublishDirectly)
        XCTAssertLessThan(audit.complianceScore, 10)

        let fixed = SocialPrePublishAuditEngine.applyMildReplacements(to: riskyDraft)
        XCTAssertGreaterThanOrEqual(fixed.replacedCount, 5)

        let reAudit = SocialPrePublishAuditEngine.audit(
            draft: fixed.draft,
            calendar: makeShanghaiCalendar()
        )
        XCTAssertTrue(reAudit.sensitiveWordHits.isEmpty)
        XCTAssertEqual(reAudit.complianceScore, 25)
        XCTAssertTrue(reAudit.canPublishDirectly)
    }

    // MARK: - 9. 各平台黄金发布时段评估与自动顺延对齐

    func testGoldenWindowEvaluationAndNextSlotRecommendation() {
        let calendar = makeShanghaiCalendar()

        // 小红书晚间 20:00 应命中黄金窗（19:00-22:00）
        let primeDate = makeFixedDate(hour: 20, minute: 0)
        let inWindow = SocialPrePublishAuditEngine.evaluateGoldenWindow(
            for: .xiaohongshu,
            scheduledAt: primeDate,
            referenceDate: makeFixedDate(hour: 10, minute: 0),
            calendar: calendar
        )
        XCTAssertTrue(inWindow.isWithinGoldenWindow)
        XCTAssertNotNil(inWindow.matchedWindow)

        // 凌晨 03:30 应判定不在黄金窗内
        let offPeak = makeFixedDate(hour: 3, minute: 30)
        let outWindow = SocialPrePublishAuditEngine.evaluateGoldenWindow(
            for: .xiaohongshu,
            scheduledAt: offPeak,
            referenceDate: makeFixedDate(hour: 23, minute: 15),
            calendar: calendar
        )
        XCTAssertFalse(outWindow.isWithinGoldenWindow)

        // 23:15 之后推荐下一个黄金窗应顺延至次日 12:00
        let nextComps = calendar.dateComponents([.day, .hour, .minute], from: outWindow.nextRecommendedSlot)
        XCTAssertEqual(nextComps.day, 29)
        XCTAssertEqual(nextComps.hour, 12)
        XCTAssertEqual(nextComps.minute, 0)
    }

    // MARK: - 10. 爆款完播度 0-100 评分区分高潜草稿与弱草稿

    func testViralPotentialScoringDifferentiatesStrongVsWeakDraft() {
        let calendar = makeShanghaiCalendar()

        let strongDraft = SocialPublishDraft(
            title: "7 天实测 4 大模型拆解指南",
            platform: .xiaohongshu,
            hookLine: "为什么 90% 的人用多模型都在做无用功？实测 7 天总结 3 个避坑真相👇",
            body: """
            1. 先定评判标准，再让多模型并发作答，能省下至少一半来回修改时间。

            2. 把分歧点单独抽出来交叉质询，往往能挖出单模型永远不会主动告诉你的隐性前提。

            3. 发布前用清单过一遍隐私脱敏与极限词，既安全又能稳住自然推荐流量。

            你在日常写作或做方案时遇到过哪些卡点？欢迎在评论区聊聊，我挑高频问题继续拆！
            """,
            tags: ["AI实测", "效率工具", "避坑指南", "工作流"],
            scheduledAt: makeFixedDate(hour: 20, minute: 0)
        )

        let weakDraft = SocialPublishDraft(
            title: "随手记",
            platform: .xiaohongshu,
            hookLine: "今天试了一下",
            body: "觉得还行，加我微信看全网第一方案，联系 13900001111。",
            tags: [],
            scheduledAt: makeFixedDate(hour: 3, minute: 0)
        )

        let strongReport = SocialPrePublishAuditEngine.audit(draft: strongDraft, calendar: calendar)
        let weakReport = SocialPrePublishAuditEngine.audit(draft: weakDraft, calendar: calendar)

        XCTAssertGreaterThanOrEqual(strongReport.viralPotentialScore, 85)
        XCTAssertTrue(strongReport.grade == .s || strongReport.grade == .a)
        XCTAssertLessThan(weakReport.viralPotentialScore, 50)
        XCTAssertEqual(weakReport.grade, .c)
    }

    // MARK: - 11. iPhone Duo 5.4" 外屏 / 7.6" 内屏 24pt 折痕双栏布局策略

    func testDuoLayoutPolicyOuterSinglePaneAndInner24ptCreaseSafeGutter() {
        let outerContext = iPhoneDuoLayoutContext.defaultOuterCompact
        XCTAssertFalse(SocialMediaHubLayoutPolicy.usesDualPane(for: outerContext, availableWidth: 466))
        XCTAssertEqual(SocialMediaHubLayoutPolicy.centralGutterWidth(for: outerContext), 0)

        let innerContext = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .inner76,
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            isSimulatedPreview: true
        )
        XCTAssertTrue(SocialMediaHubLayoutPolicy.usesDualPane(for: innerContext, availableWidth: 951))
        XCTAssertEqual(SocialMediaHubLayoutPolicy.centralGutterWidth(for: innerContext), 24)

        let widths = SocialMediaHubLayoutPolicy.dualPaneWidths(totalWidth: 951, context: innerContext)
        XCTAssertEqual(widths.gutterWidth, iPhoneDuoSpec.innerHingeSafeGutter)
        XCTAssertEqual(widths.leftWidth + widths.gutterWidth + widths.rightWidth, 951)
        XCTAssertLessThanOrEqual(abs(widths.leftWidth - widths.rightWidth), 1)
    }

    // MARK: - 12. 社媒宣发包 Markdown / JSON 批量归档导出与 SafeShare 脱敏往返

    func testBatchMarkdownAndJSONArchiveExportWithSafeShareAndDiskBundle() throws {
        let calendar = makeShanghaiCalendar()
        let refDate = makeFixedDate(hour: 19, minute: 0)
        let campaign = SocialCampaignRecord(
            topic: "Duo 社媒中心发布周",
            strategyName: SocialCampaignStrategy.sevenDayCrossPlatform.displayName,
            startDate: refDate
        )
        let drafts = [
            SocialPublishDraft(
                title: "Day 1 观点串推",
                platform: .xThread,
                status: .readyToPublish,
                hookLine: "为什么跨平台宣发一定要错峰 7 天？",
                body: "测试邮箱 contact@example.com 与密钥 sk-ant-secretkey1234567890 不应出现在导出包中。",
                tags: ["AI", "运营"],
                scheduledAt: makeFixedDate(hour: 21, minute: 0),
                campaignID: campaign.id,
                campaignName: campaign.topic,
                campaignDayOffset: 0,
                campaignWaveRole: "风向试水"
            ),
            SocialPublishDraft(
                title: "Day 2 小红书轮播",
                platform: .xiaohongshu,
                status: .inProgress,
                hookLine: "把 7 天社媒排期装进一台折叠屏，实测效率翻倍！",
                body: "1. 统一草稿资产库\n2. 自动合规检查\n3. 欢迎评论区交流",
                tags: ["小红书干货", "效率工具", "AI工作流"],
                scheduledAt: makeFixedDate(day: 29, hour: 19, minute: 30),
                campaignID: campaign.id,
                campaignName: campaign.topic,
                campaignDayOffset: 1,
                campaignWaveRole: "干货引爆"
            )
        ]

        // Markdown 导出与 SafeShare 校验
        let mdExport = SocialCampaignArchiveExporter.exportMarkdown(
            drafts: drafts,
            title: "发布周归档",
            campaign: campaign,
            sanitization: .safeDefault,
            referenceDate: refDate,
            calendar: calendar
        )
        XCTAssertEqual(mdExport.draftCount, 2)
        XCTAssertTrue(mdExport.content.contains("## 排期总览"))
        XCTAssertTrue(mdExport.content.contains("Day 1 · 风向试水"))
        XCTAssertFalse(mdExport.content.contains("contact@example.com"))
        XCTAssertFalse(mdExport.content.contains("sk-ant-secretkey1234567890"))
        XCTAssertTrue(mdExport.sanitizationReport.hasSensitiveContent)

        // JSON 导出与反序列化往返校验
        let jsonExport = try SocialCampaignArchiveExporter.exportJSON(
            drafts: drafts,
            title: "发布周归档",
            campaign: campaign,
            sanitization: .safeDefault,
            referenceDate: refDate,
            calendar: calendar
        )
        let decoded = try SocialCampaignArchiveExporter.decodeJSONArchive(from: jsonExport.data)
        XCTAssertEqual(decoded.schemaVersion, SocialCampaignArchivePackage.currentSchemaVersion)
        XCTAssertEqual(decoded.totalDrafts, 2)
        XCTAssertEqual(decoded.entries.first?.draft.title, "Day 1 观点串推")
        XCTAssertFalse(decoded.entries.first?.draft.body.contains("sk-ant-secretkey1234567890") ?? true)

        // 写盘双文件归档校验
        let bundleDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-social-archive-\(UUID().uuidString)", isDirectory: true)
        let written = try SocialCampaignArchiveExporter.writeBundle(
            drafts: drafts,
            to: bundleDir,
            title: "发布周归档",
            campaign: campaign,
            referenceDate: refDate,
            calendar: calendar
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: written.markdownURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: written.jsonURL.path))
    }

    // MARK: - 13. 第 1～9 路专项工坊回调插槽路由校验

    func testWorkshopLaunchHandlersRoutingAndFallback() {
        var specificHit: SocialWorkshopSlot?
        var genericHit: SocialWorkshopSlot?

        var handlers = SocialWorkshopLaunchHandlers()
        handlers.onOpenXHSCarousel = { payload in specificHit = payload.slot }
        handlers.onOpenWorkshop = { payload in genericHit = payload.slot }

        XCTAssertTrue(handlers.canLaunch(.xhsCarousel))
        XCTAssertTrue(handlers.canLaunch(.battleLandingOG))

        let p1 = SocialWorkshopLaunchPayload(
            slot: .xhsCarousel,
            sourceTitle: "测试会话",
            sourceText: "结论",
            sourceConversationID: nil,
            draft: nil
        )
        XCTAssertTrue(handlers.launch(p1))
        XCTAssertEqual(specificHit, .xhsCarousel)
        XCTAssertNil(genericHit)

        let p2 = SocialWorkshopLaunchPayload(
            slot: .battleLandingOG,
            sourceTitle: "测试会话",
            sourceText: "结论",
            sourceConversationID: nil,
            draft: nil
        )
        XCTAssertTrue(handlers.launch(p2))
        XCTAssertEqual(genericHit, .battleLandingOG)
    }
}
