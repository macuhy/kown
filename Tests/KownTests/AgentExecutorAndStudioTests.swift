import XCTest
@testable import Kown

@MainActor
final class AgentExecutorAndStudioTests: XCTestCase {

    // MARK: - 1. ToolRiskClassifier 分级测试

    func testToolRiskClassifierGradesSafeMediumHighAndCritical() {
        let safeSearch = ToolRiskClassifier.assess(toolName: "web_search", arguments: "query: swift 6")
        XCTAssertEqual(safeSearch.level, .safe)
        XCTAssertFalse(safeSearch.requiresApproval)

        let safeMCPRead = ToolRiskClassifier.assess(toolName: "mcp__github__list_issues", arguments: "{}")
        XCTAssertEqual(safeMCPRead.level, .safe)
        XCTAssertFalse(safeMCPRead.requiresApproval)

        let mediumWrite = ToolRiskClassifier.assess(toolName: "local_write_file", arguments: "path: Notes/draft.md")
        XCTAssertEqual(mediumWrite.level, .medium)
        XCTAssertFalse(mediumWrite.requiresApproval)
        XCTAssertTrue(
            ToolRiskClassifier.assess(toolName: "local_write_file", arguments: "path: Notes/draft.md", policy: .mediumAndAbove).requiresApproval
        )

        let highSensitiveWrite = ToolRiskClassifier.assess(toolName: "local_write_file", arguments: "path: ~/.zshrc")
        XCTAssertEqual(highSensitiveWrite.level, .high)
        XCTAssertTrue(highSensitiveWrite.requiresApproval)

        let highCode = ToolRiskClassifier.assess(toolName: "run_code", arguments: "print(1 + 1)")
        XCTAssertEqual(highCode.level, .high)
        XCTAssertTrue(highCode.requiresApproval)

        let highMCPWrite = ToolRiskClassifier.assess(toolName: "mcp__slack__post_message", arguments: "channel: general")
        XCTAssertEqual(highMCPWrite.level, .high)
        XCTAssertTrue(highMCPWrite.requiresApproval)

        let criticalArgs = ToolRiskClassifier.assess(toolName: "run_code", arguments: "rm -rf /tmp/demo")
        XCTAssertEqual(criticalArgs.level, .critical)
        XCTAssertTrue(criticalArgs.requiresApproval)

        let criticalTool = ToolRiskClassifier.assess(toolName: "delete_remote_records", arguments: "id=1")
        XCTAssertEqual(criticalTool.level, .critical)
        XCTAssertTrue(criticalTool.requiresApproval)

        let bypassed = ToolRiskClassifier.assess(toolName: "run_code", arguments: "rm -rf /tmp/demo", policy: .never)
        XCTAssertEqual(bypassed.level, .critical)
        XCTAssertFalse(bypassed.requiresApproval)
    }

    // MARK: - 2. AgentRunExecutor 真取消 / 真暂停与恢复 / 真审批放行与拒绝 / 检查点分叉续跑

    func testExecutorRealCancellationCancelsUnderlyingTask() async {
        let store = AgentRunStore.inMemory()
        let executor = AgentRunExecutor(store: store)
        var observedCancellation = false

        let (run, _) = executor.launch(kind: .longTask, title: "可取消长任务", prompt: "持续轮询") { context in
            _ = context.recordStep(title: "进入长循环", status: .running)
            do {
                for _ in 0..<100 {
                    try await context.checkControlPoint()
                    try await Task.sleep(for: .milliseconds(25))
                }
            } catch is CancellationError {
                observedCancellation = true
                throw CancellationError()
            }
            return "不应完成"
        }

        // 等待任务真正跑起来
        try? await Task.sleep(for: .milliseconds(40))
        XCTAssertTrue(executor.hasActiveTask(run.id))

        XCTAssertTrue(executor.cancel(run.id, reason: "用户手动中止"))
        await executor.waitForCompletion(of: run.id)
        try? await Task.sleep(for: .milliseconds(30))

        XCTAssertTrue(observedCancellation, "取消必须真正中断底层 Swift Task")
        XCTAssertFalse(executor.hasActiveTask(run.id))
        XCTAssertEqual(store.run(id: run.id)?.status, .cancelled)
        XCTAssertEqual(store.run(id: run.id)?.errorMessage, "用户手动中止")
    }

    func testExecutorRealPauseSuspendsAndResumeUnblocks() async {
        let store = AgentRunStore.inMemory()
        let executor = AgentRunExecutor(store: store)
        var reachedAfterPause = false

        let (run, _) = executor.launch(kind: .longTask, title: "可暂停任务", prompt: "两阶段执行") { context in
            _ = context.recordStep(title: "阶段 1", status: .done)
            // 等待外部触发暂停
            try await Task.sleep(for: .milliseconds(50))
            // 此处应真正挂起在暂停屏障上
            try await context.checkControlPoint()
            reachedAfterPause = true
            _ = context.recordStep(title: "阶段 2", status: .done)
            return "两阶段全部完成"
        }

        XCTAssertTrue(executor.pause(run.id, reason: "暂停核对"))
        XCTAssertEqual(store.run(id: run.id)?.status, .paused)

        // 超过阶段 1 耗时后仍必须被暂停屏障拦住
        try? await Task.sleep(for: .milliseconds(120))
        XCTAssertFalse(reachedAfterPause, "暂停屏障必须阻止 Task 继续推进阶段 2")
        XCTAssertTrue(executor.hasActiveTask(run.id))

        XCTAssertTrue(executor.resume(run.id))
        await executor.waitForCompletion(of: run.id)

        XCTAssertTrue(reachedAfterPause, "恢复后应立即唤醒 CheckedContinuation 完成阶段 2")
        XCTAssertEqual(store.run(id: run.id)?.status, .succeeded)
        XCTAssertEqual(store.run(id: run.id)?.summary, "两阶段全部完成")
    }

    func testExecutorHighRiskToolApprovalApproveAndReject() async {
        // Case A: 审批放行
        let storeApprove = AgentRunStore.inMemory()
        let execApprove = AgentRunExecutor(store: storeApprove)
        var toolExecutedAfterApproval = false

        let (approveRun, _) = execApprove.launch(kind: .toolCall, title: "执行脚本", prompt: "运行分析") { context in
            let assessment = try await context.requestToolApprovalIfNeeded(
                toolName: "run_code",
                displayName: "运行 Python",
                argumentsSummary: "python analyze.py"
            )
            XCTAssertEqual(assessment.level, .high)
            toolExecutedAfterApproval = true
            return "脚本执行成功"
        }

        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(storeApprove.run(id: approveRun.id)?.status, .waitingForApproval)
        XCTAssertTrue(execApprove.isWaitingForApproval(approveRun.id))
        XCTAssertFalse(toolExecutedAfterApproval)

        XCTAssertTrue(execApprove.approve(approveRun.id))
        await execApprove.waitForCompletion(of: approveRun.id)

        XCTAssertTrue(toolExecutedAfterApproval)
        XCTAssertEqual(storeApprove.run(id: approveRun.id)?.status, .succeeded)
        XCTAssertEqual(storeApprove.run(id: approveRun.id)?.approvalStatus, .approved)

        // Case B: 审批拒绝
        let storeReject = AgentRunStore.inMemory()
        let execReject = AgentRunExecutor(store: storeReject)
        var dangerousActionRan = false

        let (rejectRun, _) = execReject.launch(kind: .toolCall, title: "危险清理", prompt: "清理目录") { context in
            _ = try await context.requestToolApprovalIfNeeded(
                toolName: "run_code",
                displayName: "Shell 清理",
                argumentsSummary: "rm -rf /tmp/prod"
            )
            dangerousActionRan = true
            return "不应执行"
        }

        try? await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(storeReject.run(id: rejectRun.id)?.status, .waitingForApproval)

        XCTAssertTrue(execReject.reject(rejectRun.id, reason: "风险过高，禁止删除"))
        await execReject.waitForCompletion(of: rejectRun.id)

        XCTAssertFalse(dangerousActionRan, "拒绝审批后高危工具绝不能继续执行")
        XCTAssertEqual(storeReject.run(id: rejectRun.id)?.status, .cancelled)
        XCTAssertEqual(storeReject.run(id: rejectRun.id)?.approvalStatus, .rejected)
        XCTAssertEqual(storeReject.run(id: rejectRun.id)?.errorMessage, "风险过高，禁止删除")
    }

    func testExecutorForkFromCheckpointExecutesQueueWithModifiedPrompt() async {
        let store = AgentRunStore.inMemory()
        let executor = AgentRunExecutor(store: store)

        var receivedCheckpoints: [String?] = []
        var receivedPrompts: [String] = []

        let handler: AgentRunExecutor.RunHandler = { context in
            receivedCheckpoints.append(context.checkpointJSON)
            receivedPrompts.append(context.prompt)
            let cp = AgentRunExecutor.encodeCheckpoint(["stage": "drafted", "prompt": context.prompt])
            _ = context.recordStep(
                title: "生成初稿",
                status: .done,
                resultSummary: "初稿完成",
                checkpointJSON: cp
            )
            return "完成：\(context.prompt)"
        }

        let (original, _) = executor.launch(kind: .deepResearch, title: "竞品研究", prompt: "原始调研目标", operation: handler)
        await executor.waitForCompletion(of: original.id)

        guard let stepWithCP = store.run(id: original.id)?.steps.first(where: \.hasCheckpoint) else {
            return XCTFail("原始运行应包含带 checkpointJSON 的步骤")
        }

        let fork = executor.forkFromStep(
            runID: original.id,
            stepID: stepWithCP.id,
            updatedPrompt: "改写为面向投资人的精简结论",
            autoExecute: true
        )
        XCTAssertNotNil(fork)
        if let forkID = fork?.id {
            await executor.waitForCompletion(of: forkID)
            let finishedFork = store.run(id: forkID)
            XCTAssertEqual(finishedFork?.status, .succeeded)
            XCTAssertEqual(finishedFork?.prompt, "改写为面向投资人的精简结论")
            XCTAssertEqual(finishedFork?.metadata["forkModifiedPrompt"], "true")
            XCTAssertNotNil(finishedFork?.metadata["forkCheckpointJSON"])
        }

        XCTAssertEqual(receivedPrompts, ["原始调研目标", "改写为面向投资人的精简结论"])
        XCTAssertNil(receivedCheckpoints.first ?? nil)
        XCTAssertTrue(receivedCheckpoints.last??.contains("drafted") == true, "分叉续跑必须接收到上一步的 checkpointJSON")
    }

    // MARK: - 3. 会议闭环 2.0 持久化与 LLM JSON 解析 / 降级

    func testMeetingWorkflowLLMParsingPersistenceAndFallback() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MeetingWorkflowTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("meeting_workflows.json")
        let store = MeetingWorkflowStore(fileURL: fileURL)

        let fakeLLMJSON = """
        {
          "objective": "确认 Q3 上线范围并锁定上线前高危风险缓解方案。",
          "summary": "会议明确 7 月底先发布核心执行内核与交付物工作台，暂缓插件市场。",
          "agenda": [
            {"title": "执行内核上线评审", "detail": "确认暂停/取消/审批队列全部通过单测", "minutes": 15, "owner": "张三"}
          ],
          "preparation_items": [
            {"title": "准备灰度发布检查清单", "owner": "李四", "is_required": true}
          ],
          "questions_to_resolve": ["iOS 端快捷指令引导文案是否同步更新？"],
          "decisions": [
            {"text": "7 月 30 日优先发布核心闭环", "owner": "张三", "evidence": "原话：我们决定 7 月 30 日先发核心闭环"}
          ],
          "risks": [
            {"text": "第三方 API 限流可能导致批处理超时", "level": "high", "mitigation": "开启任务级自动重试与费用上限", "owner": "李四"}
          ],
          "action_items": [
            {"title": "完成灰度回归验证", "owner": "李四", "due_text": "2026-07-28"}
          ],
          "follow_up_drafts": [
            {"channel": "email", "audience": "管理层 / 干系人", "subject": "【周会结论】Q3 核心闭环发布计划", "body": "各位领导好，本次会议拍板 7 月 30 日发布核心闭环。"},
            {"channel": "message", "audience": "研发执行组", "subject": "Q3 行动项同步", "body": "@李四 请在 2026-07-28 前完成灰度回归验证。"}
          ],
          "reminder_suggestions": [
            {"title": "验收灰度回归报告", "due_text": "2026-07-28 10:00", "reason": "确保上线前 48 小时完成闭环"}
          ]
        }
        """

        let result = await MeetingWorkflowService.generateWithLLM(
            title: "Q3 发布评审会",
            attendees: ["张三", "李四"],
            transcript: "张三：我们决定 7 月 30 日先发核心闭环。李四：第三方 API 限流风险高。",
            persistTo: store
        ) { _, _ in
            return fakeLLMJSON
        }

        XCTAssertTrue(result.usedLLM)
        XCTAssertNil(result.fallbackReason)
        XCTAssertEqual(result.workflow.inMeeting.decisions.first?.evidence, "原话：我们决定 7 月 30 日先发核心闭环")
        XCTAssertEqual(result.workflow.inMeeting.risks.first?.level, .high)
        XCTAssertEqual(result.workflow.postMeeting.followUpDrafts.count, 2)
        XCTAssertEqual(result.workflow.postMeeting.followUpDrafts.first?.channel, .email)
        XCTAssertNotNil(result.workflow.inMeeting.actionItems.first?.dueDate)

        // 验证持久化到 meeting_workflows.json 并可重载
        let reloaded = MeetingWorkflowStore(fileURL: fileURL)
        XCTAssertEqual(reloaded.workflows.count, 1)
        XCTAssertEqual(reloaded.workflows.first?.title, "Q3 发布评审会")
        XCTAssertEqual(reloaded.workflows.first?.postMeeting.followUpDrafts.count, 2)

        // 验证模型异常时平滑降级到离线启发式
        let fallbackResult = await MeetingWorkflowService.generateWithLLM(
            title: "降级演练会",
            attendees: ["王五"],
            transcript: "我们决定先做小范围试点。风险是资源不足可能会延期。",
            persistTo: store
        ) { _, _ in
            throw NSError(domain: "TestLLM", code: 503, userInfo: [NSLocalizedDescriptionKey: "服务暂时不可用"])
        }

        XCTAssertFalse(fallbackResult.usedLLM)
        XCTAssertNotNil(fallbackResult.fallbackReason)
        XCTAssertFalse(fallbackResult.workflow.inMeeting.decisions.isEmpty)
        XCTAssertFalse(fallbackResult.workflow.inMeeting.risks.isEmpty)
        XCTAssertEqual(store.workflows.count, 2)
    }

    // MARK: - 4. 交付物工作台流式生成 / 受众改写 / 幻灯片解析 / PDF & PPTX 多版式导出

    func testDeliverableStreamingGenerationAndAudienceRewrite() async throws {
        let request = DeliverableRequest(
            title: "季度产品路线图",
            sourceKind: .research,
            targetKind: .webpage,
            sourceText: "核心结论：Agent 运行内核与会议闭环显著提升复购率，目标 Q4 提升 35%。",
            audience: "管理层",
            goal: "争取研发预算"
        )

        var chunks: [String] = []
        var finalDeliverable: Deliverable?
        let stream = DeliverableStudioService.generateWithLLMStream(request) { _, _ in
            AsyncThrowingStream { cont in
                cont.yield("```html\n<!DOCTYPE html><html><head><title>季度产品路线图</title></head>")
                cont.yield("<body><h1>季度产品路线图</h1><p>核心指标：Q4 提升 35%</p></body></html>\n```")
                cont.finish()
            }
        }

        for try await progress in stream {
            chunks.append(progress.partialContent)
            if progress.isComplete {
                finalDeliverable = progress.deliverable
            }
        }

        XCTAssertGreaterThanOrEqual(chunks.count, 2)
        let generated = try XCTUnwrap(finalDeliverable)
        XCTAssertTrue(generated.content.hasPrefix("<!DOCTYPE html>"), "应自动剥离模型意外包裹的 ```html 围栏")
        XCTAssertFalse(generated.content.contains("```"))
        XCTAssertTrue(generated.content.contains("Q4 提升 35%"))

        // 测试按受众改写
        var rewritten: Deliverable?
        let rewriteStream = DeliverableStudioService.rewriteForAudience(
            generated,
            request: request,
            audience: DeliverableStudioService.AudiencePreset.investor.displayName
        ) { userPrompt, _ in
            XCTAssertTrue(userPrompt.contains("投资人"))
            return AsyncThrowingStream { cont in
                cont.yield("<!DOCTYPE html><html><body><h1>投资人简报</h1><p>增长壁垒清晰</p></body></html>")
                cont.finish()
            }
        }
        for try await p in rewriteStream where p.isComplete {
            rewritten = p.deliverable
        }
        XCTAssertTrue(rewritten?.content.contains("投资人简报") == true)
    }

    func testDeliverableMultiLayoutSlidesAndPDFPPTXExport() throws {
        let deckMarkdown = """
        # 产品升级汇报 · PPT 大纲

        ## 第 1 页｜产品升级汇报
        [版式: 封面]
        - 副标题：面向管理层的季度复盘
        - 核心结论：三大闭环全面接通真实大模型

        ## 第 2 页｜关键成效指标
        [版式: 指标卡]
        - 任务可控率提升至 100%
        - 会议纪要转闭环耗时缩短 70%
        - 交付物导出合格率 99%

        ## 第 3 页｜架构升级前后对比
        [版式: 双栏对比]
        - 左栏：旧版仅修改状态 JSON，无法中断后台任务
        - 左栏：HTML 交付物只能看纯文本源码
        - 右栏：新版真 Task 注册表 + 挂起屏障 + 风险审批
        - 右栏：内置 WKWebView 所见即所得预览与多版式导出
        > 讲稿备注：重点强调执行安全性与可视化预览体验。

        ## 第 4 页｜下一步行动计划
        [版式: 行动收尾]
        - 本周合入主干并启动全量回归测试
        """

        let pptxDeliverable = Deliverable(
            title: "产品升级汇报",
            kind: .pptx,
            sourceKind: .meeting,
            content: deckMarkdown,
            summary: "三大闭环全面接通真实大模型"
        )

        let slides = DeliverableStudioService.parseSlides(from: pptxDeliverable)
        XCTAssertEqual(slides.count, 4)
        XCTAssertEqual(slides[0].layout, .cover)
        XCTAssertEqual(slides[1].layout, .metrics)
        XCTAssertEqual(slides[2].layout, .twoColumn)
        XCTAssertEqual(slides[2].bullets.count, 2)
        XCTAssertEqual(slides[2].rightColumnBullets.count, 2)
        XCTAssertEqual(slides[2].notes, "重点强调执行安全性与可视化预览体验。")
        XCTAssertEqual(slides[3].layout, .closing)

        // 验证 PPTX 导出：合法 ZIP 文件头 + 多页 slide XML + 中文 PingFang SC 字体声明
        let pptxData = try DeliverableFileExporter.data(for: pptxDeliverable)
        XCTAssertGreaterThan(pptxData.count, 1000)
        XCTAssertEqual(Array(pptxData.prefix(4)), [0x50, 0x4B, 0x03, 0x04], "PPTX 必须以 ZIP 魔数 PK\\x03\\x04 开头")
        let pptxASCII = String(decoding: pptxData, as: UTF8.self)
        XCTAssertTrue(pptxASCII.contains("ppt/slides/slide1.xml"))
        XCTAssertTrue(pptxASCII.contains("ppt/slides/slide4.xml"))
        XCTAssertTrue(pptxASCII.contains("PingFang SC"))
        XCTAssertTrue(pptxASCII.contains("双栏对比"))

        // 验证中文 PDF 导出（含 Markdown 与 HTML 输入）
        let pdfDeliverable = Deliverable(
            title: "中文排版测试报告",
            kind: .pdf,
            sourceKind: .research,
            content: "# 中文排版测试报告\n\n## 一、核心结论\n- 支持中文 PingFang SC 清晰分页与页码。\n- 自动生成页眉页脚与段落缩进。\n\n> 备注：本报告由测试套件自动校验。",
            summary: "验证中文富文本 PDF 导出质量"
        )
        let pdfData = try DeliverableFileExporter.data(for: pdfDeliverable)
        XCTAssertGreaterThan(pdfData.count, 1000)
        let pdfHeader = String(decoding: pdfData.prefix(5), as: UTF8.self)
        XCTAssertEqual(pdfHeader, "%PDF-", "导出结果必须是合法 PDF 文档")

        let htmlToPDFDeliverable = Deliverable(
            title: "HTML 转 PDF",
            kind: .pdf,
            sourceKind: .answer,
            content: "<!DOCTYPE html><html><body><h1>网页标题</h1><p>这是一段中文正文。</p><ul><li>条目一</li></ul></body></html>",
            summary: "HTML 富文本导出"
        )
        let htmlPdfData = try DeliverableFileExporter.data(for: htmlToPDFDeliverable)
        XCTAssertEqual(String(decoding: htmlPdfData.prefix(5), as: UTF8.self), "%PDF-")
    }

    // MARK: - 5. 定时任务治理（首选模型 / 自动重试 / 费用上限 / 立即静默触发 + AgentRunStore 追踪）

    func testScheduledTaskGovernanceFieldsBackwardsCompatibleAndHeadlessTrigger() async throws {
        // 旧 JSON 兼容解码
        let legacyJSON = """
        {"id":"\(UUID().uuidString)","title":"历史任务","prompt":"每日汇总","kind":"agentTask",
         "mode":"direct","hour":8,"minute":30,"repeatsDaily":true,"enabled":true}
        """.data(using: .utf8)!
        let legacy = try JSONDecoder().decode(ScheduledTask.self, from: legacyJSON)
        XCTAssertNil(legacy.preferredProviderID)
        XCTAssertEqual(legacy.maxRetries, 0)
        XCTAssertNil(legacy.maxCostUSD)

        // 新治理字段往返
        let preferredProvider = ProviderConfig(
            displayName: "精选 DeepSeek",
            kind: .openAICompatible,
            model: "deepseek-chat",
            enabled: true
        )
        let backupProvider = ProviderConfig(
            displayName: "备用 OpenAI",
            kind: .openAICompatible,
            model: "gpt-4o",
            enabled: true,
            isChair: true
        )

        let task = ScheduledTask(
            title: "盘前快报",
            prompt: "汇总隔夜科技股要闻",
            kind: .agentTask,
            hour: 8,
            minute: 0,
            enabled: false, // 即使未启用，按 taskID 立即触发也应执行
            preferredProviderID: preferredProvider.id,
            preferredModelName: preferredProvider.displayName,
            maxRetries: 2,
            maxCostUSD: 0.50
        )

        let encoded = try JSONEncoder().encode(task)
        let roundTripped = try JSONDecoder().decode(ScheduledTask.self, from: encoded)
        XCTAssertEqual(roundTripped.preferredProviderID, preferredProvider.id)
        XCTAssertEqual(roundTripped.maxRetries, 2)
        XCTAssertEqual(roundTripped.maxCostUSD, 0.50)
        XCTAssertEqual(roundTripped.governanceBadges.count, 3)

        // 验证优先挑选任务指定的首选模型（即使另一家是 chair）
        let picked = SchedulerService.selectProvider(for: task, from: [backupProvider, preferredProvider])
        XCTAssertEqual(picked?.id, preferredProvider.id)

        // 验证无 UI 后台静默执行 + 自动重试（第 1 次失败，第 2 次成功）+ AgentRunStore 生命周期追踪
        let store = AgentRunStore.inMemory()
        actor AttemptCounter {
            var count = 0
            func next() -> Int {
                count += 1
                return count
            }
        }
        let counter = AttemptCounter()

        let batch = try await SchedulerService.runTaskHeadless(
            taskID: task.id,
            tasksOverride: [task],
            providersOverride: [backupProvider, preferredProvider],
            runStore: store,
            persistTasks: false
        ) { _, usedProvider in
            let n = await counter.next()
            XCTAssertEqual(usedProvider.id, preferredProvider.id)
            if n == 1 {
                var fail = SchedulerService.AgentRunResult()
                fail.error = "临时网络抖动"
                return fail
            }
            var ok = SchedulerService.AgentRunResult()
            ok.text = "隔夜科技股普涨，AI 板块领涨。"
            ok.inputTokens = 500
            ok.outputTokens = 120
            return ok
        }

        XCTAssertEqual(batch.executed.count, 1)
        let outcome = try XCTUnwrap(batch.executed.first)
        XCTAssertTrue(outcome.succeeded)
        XCTAssertEqual(outcome.attemptsUsed, 2, "失败 1 次后应自动重试并在第 2 次成功")
        XCTAssertTrue(outcome.summary.contains("AI 板块领涨"))

        let trackedRun = try XCTUnwrap(store.run(id: outcome.agentRunID))
        XCTAssertEqual(trackedRun.kind, .scheduledTask)
        XCTAssertEqual(trackedRun.status, .succeeded)
        XCTAssertEqual(trackedRun.steps.count, 2)
        XCTAssertEqual(trackedRun.steps[0].status, .error)
        XCTAssertEqual(trackedRun.steps[1].status, .done)

        // 验证费用上限拦截（使用高单价模型 + 极低上限触发超限失败）
        let priceyProvider = ProviderConfig(
            displayName: "GPT-4o",
            kind: .openAICompatible,
            model: "gpt-4o",
            enabled: true
        )
        let budgetTask = ScheduledTask(
            title: "低预算监控",
            prompt: "深度分析",
            kind: .agentTask,
            preferredProviderID: priceyProvider.id,
            maxRetries: 2,
            maxCostUSD: 0.0001
        )
        let budgetBatch = try await SchedulerService.runTaskHeadless(
            taskID: budgetTask.id,
            tasksOverride: [budgetTask],
            providersOverride: [priceyProvider],
            runStore: store,
            persistTasks: false
        ) { _, _ in
            var res = SchedulerService.AgentRunResult()
            res.text = "长篇报告"
            res.inputTokens = 100_000
            res.outputTokens = 50_000
            return res
        }
        let budgetOutcome = try XCTUnwrap(budgetBatch.executed.first)
        XCTAssertFalse(budgetOutcome.succeeded)
        XCTAssertEqual(budgetOutcome.attemptsUsed, 1, "触发费用上限时应立即中止，不再继续重试烧钱")
        XCTAssertTrue(budgetOutcome.summary.contains("超出上限"))
        XCTAssertEqual(store.run(id: budgetOutcome.agentRunID)?.status, .failed)
    }
}
