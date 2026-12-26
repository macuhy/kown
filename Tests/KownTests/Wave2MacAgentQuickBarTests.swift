import XCTest
@testable import Kown

@MainActor
final class Wave2MacAgentQuickBarTests: XCTestCase {

    // MARK: - 1. 菜单栏快捷工具装配与议会深挖交接

    func testQuickToolkitDisabledReturnsEmptyNakedChatTools() {
        let webCfg = WebSearchConfig(
            enabled: true,
            baseURL: "https://api.tavily.com",
            resultLimit: 5,
            engine: .tavily
        )
        let webSession = WebSearchSession(config: webCfg, apiKey: "tvly-test", apiKeys: [.tavily: "tvly-test"])

        let assembly = MacQuickAgentToolkit.assemble(
            toolEnhanced: false,
            webSearchSession: webSession,
            includeEventKit: true,
            mcpToolsOverride: [
                LLMTool(name: "mcp__github__list_issues", description: "List issues", parameters: ToolParameters(properties: [:], required: []))
            ]
        )

        XCTAssertTrue(assembly.tools.isEmpty)
        XCTAssertNil(assembly.toolContext)
        XCTAssertTrue(assembly.capabilities.isEmpty)
    }

    func testQuickToolkitEnabledAssemblesSearchFetchEventKitAndMCP() {
        let webCfg = WebSearchConfig(
            enabled: true,
            baseURL: "https://api.tavily.com",
            resultLimit: 5,
            engine: .tavily,
            fallbackEngine: .brave
        )
        let webSession = WebSearchSession(
            config: webCfg,
            apiKey: "tvly-test",
            apiKeys: [.tavily: "tvly-test", .brave: "brave-test"]
        )
        let fakeMCPTools = [
            LLMTool(name: "mcp__linear__list_issues", description: "List Linear issues", parameters: ToolParameters(properties: [:], required: [])),
            LLMTool(name: "mcp__slack__search", description: "Search Slack", parameters: ToolParameters(properties: [:], required: []))
        ]

        let assembly = MacQuickAgentToolkit.assemble(
            toolEnhanced: true,
            webSearchSession: webSession,
            includeEventKit: true,
            mcpToolsOverride: fakeMCPTools
        )

        let names = Set(assembly.toolNames)
        XCTAssertTrue(names.contains("web_search"))
        XCTAssertTrue(names.contains("fetch_url"))
        XCTAssertTrue(names.contains("create_reminder"))
        XCTAssertTrue(names.contains("list_reminders"))
        XCTAssertTrue(names.contains("create_event"))
        XCTAssertTrue(names.contains("list_events"))
        XCTAssertTrue(names.contains("create_note"))
        XCTAssertTrue(names.contains("mcp__linear__list_issues"))
        XCTAssertTrue(names.contains("mcp__slack__search"))
        XCTAssertNotNil(assembly.toolContext)
        XCTAssertNotNil(assembly.toolContext?.webSearch)

        let badgeTitles = assembly.capabilities.map(\.title)
        XCTAssertTrue(badgeTitles.contains("联网·Tavily"))
        XCTAssertTrue(badgeTitles.contains("网页精读"))
        XCTAssertTrue(badgeTitles.contains("日程提醒"))
        XCTAssertTrue(badgeTitles.contains("MCP(2)"))
    }

    func testQuickToolkitWithoutSearchSessionStillIncludesFetchURLAndEventKit() {
        let assembly = MacQuickAgentToolkit.assemble(
            toolEnhanced: true,
            webSearchSession: nil,
            includeEventKit: true
        )

        let names = Set(assembly.toolNames)
        XCTAssertFalse(names.contains("web_search"))
        XCTAssertTrue(names.contains("fetch_url"))
        XCTAssertTrue(names.contains("create_reminder"))
        XCTAssertTrue(names.contains("list_events"))
        XCTAssertNotNil(assembly.toolContext)

        let badgeIDs = assembly.capabilities.map(\.id)
        XCTAssertFalse(badgeIDs.contains("web_search"))
        XCTAssertTrue(badgeIDs.contains("fetch_url"))
        XCTAssertTrue(badgeIDs.contains("eventkit"))
    }

    func testBuildCouncilHandoffPromptCarriesQuickAnswerAndSources() {
        let plain = MacQuickAgentToolkit.buildCouncilHandoffPrompt(question: "Swift 6 并发迁移注意事项")
        XCTAssertEqual(plain, "Swift 6 并发迁移注意事项")

        let rich = MacQuickAgentToolkit.buildCouncilHandoffPrompt(
            question: "2026 年企业私有化大模型部署怎么选型？",
            quickAnswer: "建议优先考虑 vLLM + 量化模型，同时评估数据合规成本。",
            sources: [
                SourceRef(title: "vLLM 官方文档", url: "https://docs.vllm.ai/en/latest/", snippet: "High-throughput serving"),
                SourceRef(title: "选型白皮书", url: "https://example.com/guide", snippet: "Enterprise benchmarks")
            ]
        )
        XCTAssertTrue(rich.contains("【原始问题】"))
        XCTAssertTrue(rich.contains("2026 年企业私有化大模型部署怎么选型？"))
        XCTAssertTrue(rich.contains("【菜单栏快答初稿】"))
        XCTAssertTrue(rich.contains("vLLM + 量化模型"))
        XCTAssertTrue(rich.contains("【已检索参考来源】"))
        XCTAssertTrue(rich.contains("[1] vLLM 官方文档 — https://docs.vllm.ai/en/latest/"))
        XCTAssertTrue(rich.contains("[2] 选型白皮书 — https://example.com/guide"))
    }

    // MARK: - 2. 划词 URL 识别测试

    func testSelectionURLDetectorExtractsCleanURLsFromMixedText() {
        let chineseMixed = "推荐看这篇深度文章 https://swift.org/blog/swift-6-released/?ref=home，里面讲得很透彻！"
        XCTAssertEqual(
            SelectionURLDetector.extractFirstURL(from: chineseMixed)?.absoluteString,
            "https://swift.org/blog/swift-6-released/?ref=home"
        )

        let markdown = "资料见 [Apple Developer 文档](https://developer.apple.com/documentation/eventkit) 和参考页。"
        XCTAssertEqual(
            SelectionURLDetector.extractFirstURL(from: markdown)?.absoluteString,
            "https://developer.apple.com/documentation/eventkit"
        )

        // 保留链接内成对括号，同时剔除最外层闭合括号和句号
        let wikipedia = "百科词条（https://en.wikipedia.org/wiki/Swift_(programming_language)）。"
        XCTAssertEqual(
            SelectionURLDetector.extractFirstURL(from: wikipedia)?.absoluteString,
            "https://en.wikipedia.org/wiki/Swift_(programming_language)"
        )

        // 裸 www 域名自动补齐 https://
        let bareWWW = "官网地址：www.example.com/pricing，欢迎体验。"
        XCTAssertEqual(
            SelectionURLDetector.extractFirstURL(from: bareWWW)?.absoluteString,
            "https://www.example.com/pricing"
        )

        // 去重并保持顺序
        let multiple = "先看 https://a.example.com/1 再看 https://b.example.com/2 别重复 https://a.example.com/1"
        XCTAssertEqual(
            SelectionURLDetector.extractAllURLs(from: multiple).map(\.absoluteString),
            ["https://a.example.com/1", "https://b.example.com/2"]
        )

        // 拒绝非 http/https 协议
        XCTAssertNil(SelectionURLDetector.extractFirstURL(from: "mailto:hi@example.com file:///etc/passwd javascript:alert(1)"))
        XCTAssertNil(SelectionURLDetector.extractFirstURL(from: "一段没有任何链接的普通中文文本"))
    }

    // MARK: - 3. 划词待办提醒提取与时间解析测试

    private func makeReferenceCalendar() -> (Calendar, Date) {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        // 2026-12-26 10:00:00 (周六)
        let ref = cal.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: 10, minute: 0, second: 0))!
        return (cal, ref)
    }

    func testReminderParserRelativeChineseDayAndHalfHour() {
        let (cal, ref) = makeReferenceCalendar()
        let draft = ReminderDraftParser.parseLocal(
            "提醒我明天下午3点半给张总发季度复盘",
            referenceDate: ref,
            calendar: cal
        )

        XCTAssertNotNil(draft)
        XCTAssertEqual(draft?.title, "给张总发季度复盘")
        let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: draft!.due!)
        XCTAssertEqual(comps.year, 2026)
        XCTAssertEqual(comps.month, 12)
        XCTAssertEqual(comps.day, 27)
        XCTAssertEqual(comps.hour, 15)
        XCTAssertEqual(comps.minute, 30)
    }

    func testReminderParserRelativeOffsets() {
        let (cal, ref) = makeReferenceCalendar()

        let halfHour = ReminderDraftParser.parseLocal("半小时后检查 CI 构建结果", referenceDate: ref, calendar: cal)
        XCTAssertEqual(halfHour?.title, "检查 CI 构建结果")
        XCTAssertEqual(halfHour?.due, ref.addingTimeInterval(30 * 60))

        let twoHours = ReminderDraftParser.parseLocal("2小时后提交发布单", referenceDate: ref, calendar: cal)
        XCTAssertEqual(twoHours?.title, "提交发布单")
        XCTAssertEqual(twoHours?.due, ref.addingTimeInterval(2 * 3600))

        let threeDays = ReminderDraftParser.parseLocal("3天后续费域名", referenceDate: ref, calendar: cal)
        XCTAssertEqual(threeDays?.title, "续费域名")
        let expectedDay = cal.date(byAdding: .day, value: 3, to: ref)
        XCTAssertEqual(threeDays?.due, expectedDay)
    }

    func testReminderParserExplicitDateAndWeekday() {
        let (cal, ref) = makeReferenceCalendar()

        let explicit = ReminderDraftParser.parseLocal("2026-12-30 14:15 参加架构评审会", referenceDate: ref, calendar: cal)
        XCTAssertEqual(explicit?.title, "参加架构评审会")
        let eComps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: explicit!.due!)
        XCTAssertEqual(eComps.year, 2026)
        XCTAssertEqual(eComps.month, 12)
        XCTAssertEqual(eComps.day, 30)
        XCTAssertEqual(eComps.hour, 14)
        XCTAssertEqual(eComps.minute, 15)

        // 2026-12-26 是周六，下周一应为 2026-12-28
        let nextMon = ReminderDraftParser.parseLocal("别忘了下周一上午10点同步 OKR 进度", referenceDate: ref, calendar: cal)
        XCTAssertEqual(nextMon?.title, "同步 OKR 进度")
        let mComps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: nextMon!.due!)
        XCTAssertEqual(mComps.year, 2026)
        XCTAssertEqual(mComps.month, 12)
        XCTAssertEqual(mComps.day, 28)
        XCTAssertEqual(mComps.hour, 10)
        XCTAssertEqual(mComps.minute, 0)
    }

    func testReminderParserEnglishAndLLMJSONMergeFallback() {
        let (cal, ref) = makeReferenceCalendar()

        let en = ReminderDraftParser.parseLocal("Remind me to submit Q4 report tomorrow 3:30pm", referenceDate: ref, calendar: cal)
        XCTAssertEqual(en?.title, "submit Q4 report")
        let enComps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: en!.due!)
        XCTAssertEqual(enComps.day, 27)
        XCTAssertEqual(enComps.hour, 15)
        XCTAssertEqual(enComps.minute, 30)

        // LLM 返回了干净标题但漏了 due，应由本地解析补全时间
        let merged = ReminderDraftParser.parseLLMJSON(
            #"{"title":"发送产品周报","due":"","notes":"抄送研发组"}"#,
            originalText: "明天下午4点发产品周报给研发组",
            referenceDate: ref,
            calendar: cal
        )
        XCTAssertEqual(merged?.title, "发送产品周报")
        XCTAssertEqual(merged?.notes, "抄送研发组")
        XCTAssertNotNil(merged?.due)
        XCTAssertEqual(cal.component(.hour, from: merged!.due!), 16)

        // LLM 输出非 JSON 时完全无感降级本地解析
        let fallback = ReminderDraftParser.parseLLMJSON(
            "抱歉我无法输出 JSON",
            originalText: "待办：整理客户访谈纪要",
            referenceDate: ref,
            calendar: cal
        )
        XCTAssertEqual(fallback?.title, "整理客户访谈纪要")
        XCTAssertNil(fallback?.due)

        XCTAssertNil(ReminderDraftParser.parseLocal("   \n  ", referenceDate: ref, calendar: cal))
    }

    // MARK: - 4. 划词联网查证与链接总结提示词测试

    func testSelectionProductivityPromptBuilders() {
        let query = MacSelectionProductivityHelpers.buildFactCheckQuery(from: "  “Swift 6 在 2024 年 9 月正式发布\n并默认启用严格并发检查”  ")
        XCTAssertEqual(query, "Swift 6 在 2024 年 9 月正式发布 并默认启用严格并发检查")

        let hits = [
            WebSearchHit(
                title: "Announcing Swift 6",
                url: "https://swift.org/blog/announcing-swift-6/",
                snippet: "Swift 6.0 released in September 2024 with complete concurrency checking.",
                engine: .tavily
            )
        ]
        let fcPrompt = MacSelectionProductivityHelpers.buildFactCheckPrompt(
            claim: query,
            hits: hits,
            usedEngine: .tavily,
            didFallback: true
        )
        XCTAssertTrue(fcPrompt.contains("Tavily（故障回退）"))
        XCTAssertTrue(fcPrompt.contains("[1] Announcing Swift 6"))
        XCTAssertTrue(fcPrompt.contains("查证结论"))

        let page = FetchedWebPage(
            url: "https://example.com/article",
            title: "AI Agent 架构实践",
            markdown: "# 核心设计\n- 支持工具循环与审批门控",
            source: "local",
            truncated: true
        )
        let summaryPrompt = MacSelectionProductivityHelpers.buildWebSummaryPrompt(page: page)
        XCTAssertTrue(summaryPrompt.contains("本机精读"))
        XCTAssertTrue(summaryPrompt.contains("已截取前段核心内容"))
        XCTAssertTrue(summaryPrompt.contains("AI Agent 架构实践"))
        XCTAssertTrue(summaryPrompt.contains("https://example.com/article"))
    }

    // MARK: - 5. 待人工审批任务摘要渲染与实时一键批准/拒绝测试

    func testPendingApprovalSummaryBuilderExtractsRiskToolAndFiltersNonPending() {
        let pendingCall = AgentRun.ToolCall(
            name: "run_code",
            displayName: "执行脚本",
            argumentsSummary: "bash -c 'rm -rf /tmp/cache'\n--verbose",
            status: .waitingForApproval,
            approvalStatus: .pending,
            metadata: [
                "riskLevel": ToolRiskLevel.critical.rawValue,
                "riskReason": "参数命中高危破坏特征「rm -rf」"
            ]
        )
        let waitingRun = AgentRun(
            kind: .longTask,
            title: "清理临时构建缓存",
            status: .waitingForApproval,
            approvalStatus: .pending,
            toolCalls: [pendingCall]
        )

        let runningNormal = AgentRun(
            kind: .deepResearch,
            title: "常规调研",
            status: .running,
            approvalStatus: .notRequired
        )

        let finishedRun = AgentRun(
            kind: .scheduledTask,
            title: "已取消旧任务",
            status: .cancelled,
            approvalStatus: .rejected
        )

        let summaries = PendingApprovalSummaryBuilder.summaries(from: [finishedRun, runningNormal, waitingRun])
        XCTAssertEqual(summaries.count, 1)
        let first = summaries[0]
        XCTAssertEqual(first.runID, waitingRun.id)
        XCTAssertEqual(first.runTitle, "清理临时构建缓存")
        XCTAssertEqual(first.toolName, "run_code")
        XCTAssertEqual(first.toolDisplayName, "执行脚本")
        XCTAssertEqual(first.riskLevel, .critical)
        XCTAssertEqual(first.riskReason, "参数命中高危破坏特征「rm -rf」")
        XCTAssertFalse(first.argumentsPreview.contains("\n"))
        XCTAssertTrue(first.compactBannerLine.contains("[极高风险]"))
        XCTAssertTrue(first.compactBannerLine.contains("执行脚本"))
        XCTAssertTrue(first.compactBannerLine.contains("rm -rf /tmp/cache"))
    }

    func testPendingApprovalSummaryLiveApproveAndRejectWithExecutor() async {
        // Case A: 菜单栏一键批准，唤醒挂起任务完成
        let approveStore = AgentRunStore.inMemory()
        let approveExec = AgentRunExecutor(store: approveStore, approvalPolicy: .highAndCritical)

        let (approveRun, _) = approveExec.launch(kind: .toolCall, title: "部署脚本检查", prompt: "run deploy") { ctx in
            _ = try await ctx.requestToolApprovalIfNeeded(
                toolName: "run_code",
                displayName: "代码沙箱",
                argumentsSummary: "python3 deploy_check.py"
            )
            return "已放行并执行完毕"
        }

        try? await Task.sleep(for: .milliseconds(50))
        let pendingBeforeApprove = PendingApprovalSummaryBuilder.pendingSummaries(from: approveExec)
        XCTAssertEqual(pendingBeforeApprove.count, 1)
        XCTAssertEqual(pendingBeforeApprove[0].runID, approveRun.id)
        XCTAssertEqual(pendingBeforeApprove[0].riskLevel, .high)
        XCTAssertTrue(pendingBeforeApprove[0].compactBannerLine.contains("[高风险] 代码沙箱"))

        XCTAssertTrue(approveExec.approve(approveRun.id))
        await approveExec.waitForCompletion(of: approveRun.id)

        XCTAssertTrue(PendingApprovalSummaryBuilder.pendingSummaries(from: approveExec).isEmpty)
        XCTAssertEqual(approveStore.run(id: approveRun.id)?.status, .succeeded)

        // Case B: 菜单栏一键拒绝，立即中止任务并清空提醒条
        let rejectStore = AgentRunStore.inMemory()
        let rejectExec = AgentRunExecutor(store: rejectStore, approvalPolicy: .highAndCritical)

        let (rejectRun, _) = rejectExec.launch(kind: .toolCall, title: "敏感目录清理", prompt: "rm -rf") { ctx in
            _ = try await ctx.requestToolApprovalIfNeeded(
                toolName: "run_code",
                displayName: "Shell 执行",
                argumentsSummary: "rm -rf /tmp/demo"
            )
            return "不应到达"
        }

        try? await Task.sleep(for: .milliseconds(50))
        let pendingBeforeReject = PendingApprovalSummaryBuilder.pendingSummaries(from: rejectExec)
        XCTAssertEqual(pendingBeforeReject.count, 1)
        XCTAssertEqual(pendingBeforeReject[0].riskLevel, .critical)

        XCTAssertTrue(rejectExec.reject(rejectRun.id, reason: "菜单栏快捷拒绝审批"))
        await rejectExec.waitForCompletion(of: rejectRun.id)

        XCTAssertTrue(PendingApprovalSummaryBuilder.pendingSummaries(from: rejectExec).isEmpty)
        XCTAssertEqual(rejectStore.run(id: rejectRun.id)?.status, .cancelled)
        XCTAssertEqual(rejectStore.run(id: rejectRun.id)?.errorMessage, "菜单栏快捷拒绝审批")
    }
}
