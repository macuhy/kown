import XCTest
@testable import Kown

/// Wave 2 第 4 路专项测试：
/// 1. `BackgroundSchedulerBridge`：后台刷新标识、下次唤醒时间计算、周周期/一次性/低功耗窗口、有界超时唤醒执行；
/// 2. `DebateSteeringPlanner` & `AppViewModel+DebateSteering`：辩论插话提示词构建、追加引导轮与主持总结更新；
/// 3. `DebateConvergenceAnalyzer`：中英文相邻轮次立场收敛度计算与早停判定；
/// 4. `TournamentRecapMapper`：擂台冠亚军提取、胜率榜映射入库、同模型去重与赛况摘要构造。
@MainActor
final class Wave2SchedulerAndDebateSteeringTests: XCTestCase {

    // MARK: - Helpers

    private var utcCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }

    private func makeUTCDate(year: Int, month: Int, day: Int, hour: Int, minute: Int = 0) -> Date {
        let comps = DateComponents(
            calendar: utcCalendar,
            timeZone: utcCalendar.timeZone,
            year: year,
            month: month,
            day: day,
            hour: hour,
            minute: minute,
            second: 0
        )
        return comps.date!
    }

    private func makeProvider(name: String, kind: ProviderKind, model: String) -> ProviderConfig {
        ProviderConfig(
            id: UUID(),
            displayName: name,
            kind: kind,
            model: model,
            enabled: true
        )
    }

    // MARK: - 1. BackgroundSchedulerBridge 时间窗口与唤醒执行

    func testRefreshTaskIdentifierConstant() {
        XCTAssertEqual(
            BackgroundSchedulerBridge.refreshTaskIdentifier,
            "com.xiaobo.kown.scheduler.refresh"
        )
    }

    func testComputePlanReturnsNilWhenNoEnabledTasks() {
        let now = makeUTCDate(year: 2026, month: 6, day: 10, hour: 8, minute: 0)
        let disabled = ScheduledTask(title: "停用简报", kind: .morningBriefing, hour: 9, minute: 0, enabled: false)

        let plan = BackgroundSchedulerBridge.computeSchedulePlan(
            tasks: [disabled],
            now: now,
            calendar: utcCalendar,
            isLowPowerMode: false
        )
        XCTAssertNil(plan.earliestBeginDate)
        XCTAssertTrue(plan.dueTasks.isEmpty)
        XCTAssertNil(plan.nextUpcomingTask)
    }

    func testComputePlanSchedulesUpcomingDailyTaskToday() {
        let now = makeUTCDate(year: 2026, month: 6, day: 10, hour: 7, minute: 0)
        let morning = ScheduledTask(title: "晨报", kind: .morningBriefing, hour: 8, minute: 30, enabled: true)
        let evening = ScheduledTask(title: "晚报", kind: .plainPrompt, hour: 21, minute: 0, enabled: true)

        let plan = BackgroundSchedulerBridge.computeSchedulePlan(
            tasks: [evening, morning],
            now: now,
            calendar: utcCalendar,
            isLowPowerMode: false
        )
        XCTAssertEqual(plan.earliestBeginDate, makeUTCDate(year: 2026, month: 6, day: 10, hour: 8, minute: 30))
        XCTAssertEqual(plan.nextUpcomingTask?.id, morning.id)
        XCTAssertTrue(plan.dueTasks.isEmpty)
    }

    func testComputePlanAdvancesAlreadyRunDailyTaskToTomorrow() {
        let now = makeUTCDate(year: 2026, month: 6, day: 10, hour: 10, minute: 0)
        let ranAt = makeUTCDate(year: 2026, month: 6, day: 10, hour: 9, minute: 5)
        let task = ScheduledTask(
            title: "每日简报",
            kind: .morningBriefing,
            hour: 9,
            minute: 0,
            repeatsDaily: true,
            enabled: true,
            lastRun: ranAt
        )

        let plan = BackgroundSchedulerBridge.computeSchedulePlan(
            tasks: [task],
            now: now,
            calendar: utcCalendar,
            isLowPowerMode: false
        )
        XCTAssertEqual(plan.earliestBeginDate, makeUTCDate(year: 2026, month: 6, day: 11, hour: 9, minute: 0))
        XCTAssertTrue(plan.dueTasks.isEmpty)
    }

    func testComputePlanSkipsCompletedOneShotTask() {
        let now = makeUTCDate(year: 2026, month: 6, day: 10, hour: 10, minute: 0)
        let ranAt = makeUTCDate(year: 2026, month: 6, day: 10, hour: 9, minute: 1)
        let oneShot = ScheduledTask(
            title: "一次性提醒",
            hour: 9,
            minute: 0,
            repeatsDaily: false,
            enabled: true,
            lastRun: ranAt
        )

        let plan = BackgroundSchedulerBridge.computeSchedulePlan(
            tasks: [oneShot],
            now: now,
            calendar: utcCalendar,
            isLowPowerMode: false
        )
        XCTAssertNil(plan.earliestBeginDate)
        XCTAssertTrue(plan.dueTasks.isEmpty)
    }

    func testComputePlanClampsOverdueTaskAndAppliesLowPowerModePolicy() {
        let now = makeUTCDate(year: 2026, month: 6, day: 10, hour: 10, minute: 0)
        let plain = ScheduledTask(title: "普通任务", kind: .plainPrompt, hour: 8, minute: 0, enabled: true)
        let briefing = ScheduledTask(title: "晨间简报", kind: .morningBriefing, hour: 9, minute: 0, enabled: true)
        let policy = BackgroundSchedulerBridge.SchedulePolicy(
            minimumLeadInterval: 60,
            lowPowerModeLeadFloor: 900,
            executionTimeoutSeconds: 25,
            lowPowerTimeoutSeconds: 15,
            maxTasksPerWakeup: 3
        )

        let normalPlan = BackgroundSchedulerBridge.computeSchedulePlan(
            tasks: [plain, briefing],
            now: now,
            calendar: utcCalendar,
            isLowPowerMode: false,
            policy: policy
        )
        XCTAssertEqual(normalPlan.earliestBeginDate, now.addingTimeInterval(60))
        XCTAssertEqual(normalPlan.dueTasks.map(\.id), [briefing.id, plain.id], "到期任务应优先执行晨间简报")
        XCTAssertEqual(normalPlan.effectiveMaxTasks, 3)
        XCTAssertEqual(normalPlan.effectiveTimeoutSeconds, 25)

        let lowPowerPlan = BackgroundSchedulerBridge.computeSchedulePlan(
            tasks: [plain, briefing],
            now: now,
            calendar: utcCalendar,
            isLowPowerMode: true,
            policy: policy
        )
        XCTAssertEqual(lowPowerPlan.earliestBeginDate, now.addingTimeInterval(900))
        XCTAssertEqual(lowPowerPlan.effectiveMaxTasks, 1, "低功耗模式单次唤醒应限制为 1 条任务")
        XCTAssertEqual(lowPowerPlan.effectiveTimeoutSeconds, 15)
    }

    func testComputePlanSchedulesWeeklyTaskNextOccurrence() {
        // 2026-06-10 是周三 (Calendar weekday = 4)，目标每周一 (weekday = 2) 08:30 → 2026-06-15 08:30
        let wednesday = makeUTCDate(year: 2026, month: 6, day: 10, hour: 12, minute: 0)
        let weekly = ScheduledTask(
            title: "周一行业周报",
            kind: .morningBriefing,
            hour: 8,
            minute: 30,
            repeatsDaily: true,
            weekday: 2,
            enabled: true
        )

        let plan = BackgroundSchedulerBridge.computeSchedulePlan(
            tasks: [weekly],
            now: wednesday,
            calendar: utcCalendar,
            isLowPowerMode: false
        )
        XCTAssertEqual(plan.earliestBeginDate, makeUTCDate(year: 2026, month: 6, day: 15, hour: 8, minute: 30))
        XCTAssertTrue(plan.dueTasks.isEmpty)
    }

    func testExecuteBackgroundRefreshRunsBriefingPostsNotificationAndRefreshesWidget() async {
        let now = makeUTCDate(year: 2026, month: 6, day: 10, hour: 9, minute: 30)
        let briefing = ScheduledTask(title: "AI 晨报", kind: .morningBriefing, hour: 8, minute: 0, enabled: true)
        let plain = ScheduledTask(title: "日常检查", kind: .plainPrompt, hour: 8, minute: 30, enabled: true)
        let policy = BackgroundSchedulerBridge.SchedulePolicy(maxTasksPerWakeup: 1)

        var notifiedTitles: [String] = []
        var publishedBriefings: [(UUID, String)] = []

        let report = await BackgroundSchedulerBridge.shared.executeBackgroundRefresh(
            now: now,
            calendar: utcCalendar,
            tasksOverride: [plain, briefing],
            isLowPowerMode: false,
            policy: policy,
            taskExecutor: { task in
                SchedulerService.HeadlessTaskOutcome(
                    taskID: task.id,
                    taskTitle: task.title,
                    succeeded: true,
                    summary: "今日 3 条要点已整理",
                    fullOutput: "# 今日 AI 晨报\n- 要点 1：模型推理延迟下降 30%",
                    agentRunID: UUID(),
                    conversationID: UUID(),
                    attemptsUsed: 1,
                    estimatedUSD: 0.002
                )
            },
            notificationPoster: { task, _ in
                notifiedTitles.append(task.title)
            },
            briefingPublisher: { convID, markdown in
                publishedBriefings.append((convID, markdown))
            }
        )

        XCTAssertEqual(report.executedCount, 1, "应遵守 maxTasksPerWakeup=1 上限")
        XCTAssertEqual(report.succeededCount, 1)
        XCTAssertEqual(report.briefingSnapshotsRefreshed, 1)
        XCTAssertEqual(report.notificationsPosted, 1)
        XCTAssertFalse(report.timedOut)
        XCTAssertEqual(notifiedTitles, ["AI 晨报"])
        XCTAssertEqual(publishedBriefings.count, 1)
        XCTAssertEqual(publishedBriefings.first?.1.contains("要点 1"), true)
    }

    func testExecuteBackgroundRefreshEnforcesBoundedTimeout() async {
        let now = makeUTCDate(year: 2026, month: 6, day: 10, hour: 9, minute: 30)
        let briefing = ScheduledTask(title: "慢任务", kind: .morningBriefing, hour: 8, minute: 0, enabled: true)
        let policy = BackgroundSchedulerBridge.SchedulePolicy(executionTimeoutSeconds: 0.12)

        let report = await BackgroundSchedulerBridge.shared.executeBackgroundRefresh(
            now: now,
            calendar: utcCalendar,
            tasksOverride: [briefing],
            isLowPowerMode: false,
            policy: policy,
            taskExecutor: { task in
                try await Task.sleep(for: .seconds(5))
                return SchedulerService.HeadlessTaskOutcome(
                    taskID: task.id,
                    taskTitle: task.title,
                    succeeded: true,
                    summary: "迟到的输出",
                    fullOutput: "late",
                    agentRunID: UUID(),
                    conversationID: nil,
                    attemptsUsed: 1,
                    estimatedUSD: 0
                )
            }
        )

        XCTAssertTrue(report.timedOut)
        XCTAssertEqual(report.executedCount, 0)
        XCTAssertFalse(report.completedWithoutTimeout)
    }

    // MARK: - 2. DebateSteeringPlanner 提示词构建与追加引导轮

    func testBuildSteeredRebuttalPromptContainsDirectiveAndExcludesSpeakerFromOthers() {
        let a = makeProvider(name: "OpenAI", kind: .openAICompatible, model: "gpt-4.1")
        let b = makeProvider(name: "Anthropic", kind: .anthropic, model: "claude-sonnet-4")
        let r1 = DebateRound(
            index: 1,
            title: "立论",
            responses: [
                a.id.uuidString: "我支持 SQLite，单机部署简单且读性能极佳。",
                b.id.uuidString: "我建议直接用 PostgreSQL，未来多节点并发写入无需迁移。"
            ],
            panelOrder: [a.id.uuidString, b.id.uuidString]
        )

        let directive = "请重点评估团队只有 2 人时的运维成本与灾难恢复边界"
        let prompt = DebateSteeringPlanner.buildSteeredRebuttalPrompt(
            originalPrompt: "新项目该选 SQLite 还是 PostgreSQL？",
            steeringDirective: directive,
            panel: [a, b],
            completedRounds: [r1],
            speaker: a
        )

        XCTAssertTrue(prompt.contains("第 2 轮"))
        XCTAssertTrue(prompt.contains(PromptBuilders.providerLabel(a)))
        XCTAssertTrue(prompt.contains(directive))
        XCTAssertTrue(prompt.contains("【主持人追问 / 本轮指定焦点"))
        XCTAssertTrue(prompt.contains("我支持 SQLite"), "应附带自家上一轮立场摘要")
        XCTAssertTrue(prompt.contains("PostgreSQL"), "应包含其他模型的发言")
        XCTAssertFalse(prompt.contains("=== OpenAI · gpt-4.1 ==="), "其他模型记录区应排除发言者自身")
    }

    func testBuildSteeredModeratorPromptInjectsDirectives() {
        let a = makeProvider(name: "OpenAI", kind: .openAICompatible, model: "gpt-4.1")
        let b = makeProvider(name: "Gemini", kind: .gemini, model: "gemini-2.5-pro")
        let r1 = DebateRound(
            index: 1,
            title: "立论",
            responses: [a.id.uuidString: "观点A", b.id.uuidString: "观点B"],
            panelOrder: [a.id.uuidString, b.id.uuidString]
        )

        let prompt = DebateSteeringPlanner.buildSteeredModeratorPrompt(
            originalPrompt: "架构选型",
            steeringDirectives: ["请聚焦上线前三个月的成本上限"],
            panel: [a, b],
            rounds: [r1],
            finalResponses: r1.responses,
            finalErrors: [:]
        )
        XCTAssertTrue(prompt.contains("【用户主持人中途追问 / 焦点引导记录】"))
        XCTAssertTrue(prompt.contains("1. 请聚焦上线前三个月的成本上限"))
        XCTAssertTrue(prompt.contains("架构选型"))
    }

    func testSteeredRoundTitleFormatsAndTruncates() {
        XCTAssertEqual(
            DebateSteeringPlanner.steeredRoundTitle(for: "聚焦容灾成本", roundIndex: 3),
            "焦点引导 · 聚焦容灾成本"
        )
        let longTitle = DebateSteeringPlanner.steeredRoundTitle(
            for: "这是一段非常非常长的主持人追问指令用来测试标题截断是否生效",
            roundIndex: 4
        )
        XCTAssertTrue(longTitle.hasPrefix("焦点引导 · "))
        XCTAssertTrue(longTitle.hasSuffix("…"))
    }

    func testSteerDebateRoundAppendsRoundAndRefreshesModeratorSummary() async {
        let a = makeProvider(name: "OpenAI", kind: .openAICompatible, model: "gpt-4.1")
        let b = makeProvider(name: "Anthropic", kind: .anthropic, model: "claude-sonnet-4")
        let chair = makeProvider(name: "Gemini", kind: .gemini, model: "gemini-2.5-pro")

        let r1 = DebateRound(
            index: 1,
            title: "立论",
            responses: [
                a.id.uuidString: "初期建议单体架构，迭代速度快。",
                b.id.uuidString: "建议模块化拆分，避免后期耦合。"
            ],
            panelOrder: [a.id.uuidString, b.id.uuidString]
        )
        let turn = Turn(
            prompt: "初创团队如何设计后端架构？",
            systemPrompt: "",
            responses: r1.responses,
            chairProviderID: chair.id.uuidString,
            chairSummary: "旧总结",
            providerSnapshot: [
                a.id.uuidString: a,
                b.id.uuidString: b,
                chair.id.uuidString: chair
            ],
            panelOrder: [a.id.uuidString, b.id.uuidString],
            debateRounds: [r1]
        )
        let conv = Conversation(title: "架构辩论", mode: .debate, turns: [turn])

        let vm = AppViewModel()
        vm.conversations = [conv]
        vm.selectedConversationID = conv.id
        let store = DebateSteeringStore()

        let task = vm.steerDebateRound(
            turnID: turn.id,
            directive: "请结合 3 人研发团队约束给出落地顺序",
            store: store,
            persistChanges: false
        ) { prompt, cfg, _ in
            if cfg.id == chair.id {
                XCTAssertTrue(prompt.contains("3 人研发团队约束"))
                return ("新主持总结：一致采用模块化单体并分阶段演进。", "", nil)
            }
            XCTAssertTrue(prompt.contains("3 人研发团队约束"))
            return ("\(cfg.displayName) 回应：在 3 人团队下采用模块化单体最稳妥。", "", nil)
        }
        await task?.value

        let updatedTurn = vm.conversations[0].turns[0]
        XCTAssertEqual(updatedTurn.debateRounds?.count, 2)
        XCTAssertEqual(updatedTurn.debateRounds?.last?.index, 2)
        XCTAssertTrue(updatedTurn.debateRounds?.last?.title.contains("焦点引导") == true)
        XCTAssertEqual(updatedTurn.chairSummary, "新主持总结：一致采用模块化单体并分阶段演进。")
        XCTAssertEqual(store.steeringDirectivesByTurn[turn.id], ["请结合 3 人研发团队约束给出落地顺序"])
        XCTAssertFalse(store.steeringTurns.contains(turn.id))
    }

    // MARK: - 3. DebateConvergenceAnalyzer 立场收敛度检测算法

    func testConvergenceReturnsNilForSingleRound() {
        let r1 = DebateRound(index: 1, title: "立论", responses: ["a": "内容一", "b": "内容二"])
        XCTAssertTrue(DebateConvergenceAnalyzer.analyze(rounds: [r1]).isEmpty)
        XCTAssertNil(DebateConvergenceAnalyzer.latestReport(for: [r1]))
    }

    func testConvergenceDetectsDivergentRoundsAsNotConverged() {
        let r1 = DebateRound(
            index: 1,
            title: "立论",
            responses: [
                "a": "主张采用原生 SwiftUI 与离线 SQLite 存储引擎，彻底消除云端延迟与网络依赖。",
                "b": "强烈建议基于 WebAssembly 与分布式 PostgreSQL 集群构建多租户实时协作服务。"
            ]
        )
        let r2 = DebateRound(
            index: 2,
            title: "反驳",
            responses: [
                "a": "反驳对方：跨平台浏览器沙箱在高频音频采样场景存在严重内存抖动与电量损耗。",
                "b": "批评本地单机方案：企业合规审计要求强制集中式权限管控与异地容灾热备份。"
            ]
        )

        let report = DebateConvergenceAnalyzer.analyzeAdjacentRounds(previous: r1, current: r2)
        XCTAssertLessThan(report.overlapScore, DebateConvergenceAnalyzer.defaultConvergenceThreshold)
        XCTAssertFalse(report.isHighlyConverged)
        XCTAssertFalse(report.shouldRecommendEarlyStop)
    }

    func testConvergenceDetectsHighlyConvergedChineseRounds() {
        let r1 = DebateRound(
            index: 1,
            title: "反驳 / 修正",
            responses: [
                "a": "推荐采用模块化单体架构，优先使用 PostgreSQL 搭配连接池与读写分离，通过灰度发布降低迁移风险。",
                "b": "认同模块化单体架构方案，数据库采用 PostgreSQL 配合连接池与读写分离，并引入灰度发布保障迁移稳定。"
            ]
        )
        let r2 = DebateRound(
            index: 2,
            title: "收敛 / 最终立场",
            responses: [
                "a": "最终达成一致：采用模块化单体架构与 PostgreSQL 连接池读写分离，按灰度发布节奏逐步迁移降低风险。",
                "b": "完全同意模块化单体架构与 PostgreSQL 连接池读写分离方案，结合灰度发布逐步迁移确保上线风险可控。"
            ]
        )

        let report = DebateConvergenceAnalyzer.analyzeAdjacentRounds(previous: r1, current: r2)
        XCTAssertGreaterThanOrEqual(report.overlapScore, DebateConvergenceAnalyzer.defaultConvergenceThreshold)
        XCTAssertTrue(report.isHighlyConverged)
        XCTAssertTrue(report.shouldRecommendEarlyStop)
        XCTAssertEqual(report.badgeText, "观点已高度收敛")
        XCTAssertFalse(report.sharedKeywords.isEmpty)
    }

    func testConvergenceDetectsHighlyConvergedEnglishRounds() {
        let r1 = DebateRound(
            index: 1,
            title: "Round 1",
            responses: [
                "a": "Adopt modular monolith architecture with PostgreSQL connection pooling and canary rollout for safe migration.",
                "b": "Modular monolith architecture using PostgreSQL connection pooling with canary rollout minimizes migration risk."
            ]
        )
        let r2 = DebateRound(
            index: 2,
            title: "Round 2",
            responses: [
                "a": "Final consensus: modular monolith architecture with PostgreSQL connection pooling and canary rollout ensures safe migration.",
                "b": "Agreed: modular monolith architecture with PostgreSQL connection pooling and canary rollout guarantees safe migration."
            ]
        )

        let report = DebateConvergenceAnalyzer.analyzeAdjacentRounds(previous: r1, current: r2)
        XCTAssertTrue(report.isHighlyConverged)
        XCTAssertGreaterThanOrEqual(report.overlapScore, 0.70)
    }

    // MARK: - 4. TournamentRecapMapper 擂台战绩入榜映射与赛况摘要

    func testTournamentPodiumExtractionAndLeaderboardMapping() {
        let a = makeProvider(name: "OpenAI", kind: .openAICompatible, model: "gpt-4.1")
        let b = makeProvider(name: "Anthropic", kind: .anthropic, model: "claude-sonnet-4")
        let c = makeProvider(name: "Gemini", kind: .gemini, model: "gemini-2.5-pro")
        let d = makeProvider(name: "DeepSeek", kind: .openAICompatible, model: "deepseek-r1")

        let snapshot: [String: ProviderConfig] = [
            a.id.uuidString: a,
            b.id.uuidString: b,
            c.id.uuidString: c,
            d.id.uuidString: d
        ]
        let semi = TournamentRound(
            index: 1,
            title: "半决赛",
            matches: [
                TournamentRound.Match(
                    aProviderID: a.id.uuidString,
                    bProviderID: b.id.uuidString,
                    winnerProviderID: a.id.uuidString,
                    rationale: "代码示例更完整"
                ),
                TournamentRound.Match(
                    aProviderID: c.id.uuidString,
                    bProviderID: d.id.uuidString,
                    winnerProviderID: c.id.uuidString,
                    rationale: "边界条件分析更严谨"
                )
            ]
        )
        let final = TournamentRound(
            index: 2,
            title: "决赛",
            matches: [
                TournamentRound.Match(
                    aProviderID: a.id.uuidString,
                    bProviderID: c.id.uuidString,
                    winnerProviderID: a.id.uuidString,
                    rationale: "综合性能与可维护性最佳"
                )
            ]
        )

        let podium = TournamentRecapMapper.extractPodium(rounds: [semi, final], snapshot: snapshot, totalContenders: 4)
        XCTAssertEqual(podium?.champion.id, a.id)
        XCTAssertEqual(podium?.runnerUp?.id, c.id)
        XCTAssertEqual(podium?.decisiveMatches.count, 3)

        let finalOnlyPairs = TournamentRecapMapper.leaderboardMatchPairs(
            rounds: [semi, final],
            snapshot: snapshot,
            includeAllBracketMatches: false
        )
        XCTAssertEqual(finalOnlyPairs.count, 1)
        XCTAssertEqual(finalOnlyPairs[0].winnerKey, ModelLeaderboardStore.key(providerKind: a.kind, model: a.model))
        XCTAssertEqual(finalOnlyPairs[0].loserKey, ModelLeaderboardStore.key(providerKind: c.kind, model: c.model))

        let allPairs = TournamentRecapMapper.leaderboardMatchPairs(
            rounds: [semi, final],
            snapshot: snapshot,
            includeAllBracketMatches: true
        )
        XCTAssertEqual(allPairs.count, 3)

        let turn = Turn(
            prompt: "请用 Swift 写一个线程安全的 LRU Cache 实现",
            systemPrompt: "",
            providerSnapshot: snapshot,
            panelOrder: [a.id.uuidString, b.id.uuidString, c.id.uuidString, d.id.uuidString],
            tournamentRounds: [semi, final]
        )

        let isolatedStore = ModelLeaderboardStore(storageURL: nil)
        let steeringStore = DebateSteeringStore()
        let vm = AppViewModel()

        let outcome = vm.syncTournamentPodiumToLeaderboard(
            turn: turn,
            leaderboard: isolatedStore,
            store: steeringStore
        )
        if case .synced(let count, _, _, let category) = outcome {
            XCTAssertEqual(count, 1)
            XCTAssertEqual(category, .code)
        } else {
            XCTFail("期望同步成功，实际返回：\(outcome)")
        }

        let winKey = ModelLeaderboardStore.key(providerKind: a.kind, model: a.model)
        let loseKey = ModelLeaderboardStore.key(providerKind: c.kind, model: c.model)
        XCTAssertEqual(isolatedStore.records[winKey]?.wins, 1)
        XCTAssertEqual(isolatedStore.records[loseKey]?.losses, 1)
        XCTAssertGreaterThan(isolatedStore.records[winKey]?.elo ?? 0, ModelLeaderboardStore.defaultElo)
        XCTAssertLessThan(isolatedStore.records[loseKey]?.elo ?? 9999, ModelLeaderboardStore.defaultElo)
        XCTAssertEqual(isolatedStore.categoryRecord(forModelKey: winKey, category: .code)?.wins, 1)
        XCTAssertTrue(vm.isTournamentSyncedToLeaderboard(turnID: turn.id, store: steeringStore))

        // 重复点击不应再次计分
        _ = vm.syncTournamentPodiumToLeaderboard(turn: turn, leaderboard: isolatedStore, store: steeringStore)
        XCTAssertEqual(isolatedStore.records[winKey]?.wins, 1)

        // 赛况摘要文案 & 匿名复盘标签校验
        let summary = TournamentRecapMapper.buildMatchSummaryText(turn: turn)
        XCTAssertTrue(summary.contains("Kown 模型擂台赛战报"))
        XCTAssertTrue(summary.contains(PromptBuilders.providerLabel(a)))
        XCTAssertTrue(summary.contains(PromptBuilders.providerLabel(c)))
        XCTAssertTrue(summary.contains("半决赛"))
        XCTAssertTrue(summary.contains("决赛"))

        let anonMap = TournamentTurnsView.anonymousLabelMap(for: turn)
        XCTAssertEqual(anonMap.count, 4)
        XCTAssertEqual(anonMap[a.id.uuidString], "匿名选手 #1")
        XCTAssertEqual(anonMap[d.id.uuidString], "匿名选手 #4")
    }

    func testTournamentSyncSkipsSameModelFinal() {
        let a1 = makeProvider(name: "节点A", kind: .openAICompatible, model: "gpt-4.1")
        let a2 = makeProvider(name: "节点B", kind: .openAICompatible, model: "gpt-4.1")
        let snapshot = [a1.id.uuidString: a1, a2.id.uuidString: a2]
        let final = TournamentRound(
            index: 1,
            title: "决赛",
            matches: [
                TournamentRound.Match(
                    aProviderID: a1.id.uuidString,
                    bProviderID: a2.id.uuidString,
                    winnerProviderID: a1.id.uuidString,
                    rationale: "更简洁"
                )
            ]
        )
        let turn = Turn(
            prompt: "同模型内战测试",
            systemPrompt: "",
            providerSnapshot: snapshot,
            panelOrder: [a1.id.uuidString, a2.id.uuidString],
            tournamentRounds: [final]
        )
        let store = ModelLeaderboardStore(storageURL: nil)
        let outcome = TournamentRecapMapper.syncChampionRunnerUpToLeaderboard(turn: turn, store: store)
        if case .skippedSameModel = outcome {
            // expected
        } else {
            XCTFail("同模型内战应返回 skippedSameModel，实际返回：\(outcome)")
        }
        XCTAssertTrue(store.records.isEmpty)
    }
}
