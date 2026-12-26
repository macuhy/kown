import XCTest
@testable import Kown

/// 覆盖 04 路三大核心能力：
/// 1) 跨厂商自学习智能路由（多策略打分、时间衰减/Elo、故障节点降权绕开）、隐式反馈权重更新、匿名去偏裁判双向还原；
/// 2) DeepResearchEngine 可编辑计划构建、本地知识库 + 系统提示词全阶段透传融合、有界并发（≤3）与异构审校；
/// 3) EvalSuite 多断言器（AND/OR/正则/JSON Schema/LLM-as-a-Judge Rubric）、Prompt A/B 变体并发执行、历史落盘与基线漂移计算。
@MainActor
final class RouterResearchAndEvalTests: XCTestCase {

    // MARK: - 1. 跨厂商智能路由与故障节点降权

    func testCrossVendorRouterFiltersDisabledAndCLICandidates() {
        let cli = ProviderConfig(displayName: "Claude CLI", kind: .cliCommand, enabled: true)
        let disabled = ProviderConfig(displayName: "Disabled GPT", kind: .openAICompatible, model: "gpt-4o", enabled: false, vendor: "openai")
        let active = ProviderConfig(displayName: "Active Gemini", kind: .gemini, model: "gemini-2.5-flash", enabled: true)

        let decision = CrossVendorRouter.selectBest(
            prompt: "今天天气不错，给我写一句问候语",
            candidates: [cli, disabled, active],
            strategy: .balanced,
            leaderboard: ModelLeaderboardStore(storageURL: nil),
            preferenceStore: PreferenceProfileStore(storageURL: nil),
            healthTracker: CrossVendorRouter.HealthTracker()
        )

        XCTAssertNotNil(decision)
        XCTAssertEqual(decision?.selected.id, active.id)
        XCTAssertEqual(decision?.ranked.count, 1)
    }

    func testCrossVendorRouterMultiStrategySelection() {
        let cheap = ProviderConfig(
            displayName: "Qwen Turbo",
            kind: .openAICompatible,
            model: "qwen-turbo",
            enabled: true,
            vendor: "qwen"
        )
        let flagship = ProviderConfig(
            displayName: "Claude Opus",
            kind: .anthropic,
            model: "claude-opus-4-7",
            enabled: true
        )
        let personalFav = ProviderConfig(
            displayName: "DeepSeek Chat",
            kind: .openAICompatible,
            model: "deepseek-chat",
            enabled: true,
            vendor: "deepseek"
        )

        let now = Date()
        let lb = ModelLeaderboardStore(storageURL: nil)
        let pref = PreferenceProfileStore(storageURL: nil)
        let health = CrossVendorRouter.HealthTracker()

        // 排行榜里 flagship 在代码类大幅领先
        let flagshipKey = ModelLeaderboardStore.key(providerKind: flagship.kind, model: flagship.model)
        let cheapKey = ModelLeaderboardStore.key(providerKind: cheap.kind, model: cheap.model)
        let favKey = ModelLeaderboardStore.key(providerKind: personalFav.kind, model: personalFav.model)
        for _ in 0..<8 {
            lb.record(winnerKey: flagshipKey, loserKey: cheapKey, category: .code, at: now)
            lb.record(winnerKey: flagshipKey, loserKey: favKey, category: .code, at: now)
        }

        // 个人偏好画像里用户强烈偏爱 personalFav（显式盲测 + 隐式收藏/交付）
        for _ in 0..<6 {
            pref.recordVote(winnerKey: favKey, loserKey: flagshipKey, category: .code, at: now)
            pref.recordVote(winnerKey: favKey, loserKey: cheapKey, category: .code, at: now)
        }
        pref.recordImplicitSignal(.createDeliverable, modelKey: favKey, category: .code, at: now)

        // 实测延迟：cheap 最快（320ms），flagship 最慢（6200ms）
        health.recordSuccess(for: cheap, latencyMS: 320, at: now)
        health.recordSuccess(for: personalFav, latencyMS: 1800, at: now)
        health.recordSuccess(for: flagship, latencyMS: 6200, at: now)

        let codePrompt = "请帮我重构这段 Swift 函数并修复编译报错"

        let costPick = CrossVendorRouter.selectBest(
            prompt: codePrompt,
            candidates: [flagship, cheap, personalFav],
            strategy: .lowestCost,
            leaderboard: lb,
            preferenceStore: pref,
            healthTracker: health,
            now: now
        )
        XCTAssertEqual(costPick?.selected.id, cheap.id)

        let speedPick = CrossVendorRouter.selectBest(
            prompt: codePrompt,
            candidates: [flagship, cheap, personalFav],
            strategy: .fastest,
            leaderboard: lb,
            preferenceStore: pref,
            healthTracker: health,
            now: now
        )
        XCTAssertEqual(speedPick?.selected.id, cheap.id)

        let qualityPick = CrossVendorRouter.selectBest(
            prompt: codePrompt,
            candidates: [flagship, cheap, personalFav],
            strategy: .highestQuality,
            leaderboard: lb,
            preferenceStore: pref,
            healthTracker: health,
            now: now
        )
        XCTAssertEqual(qualityPick?.selected.id, flagship.id)

        let tastePick = CrossVendorRouter.selectBest(
            prompt: codePrompt,
            candidates: [flagship, cheap, personalFav],
            strategy: .personalTaste,
            leaderboard: lb,
            preferenceStore: pref,
            healthTracker: health,
            now: now
        )
        XCTAssertEqual(tastePick?.selected.id, personalFav.id)
    }

    func testCrossVendorRouterDegradesAndBypassesFailingNode() {
        let bestButBroken = ProviderConfig(
            displayName: "Claude Opus",
            kind: .anthropic,
            model: "claude-opus-4-7",
            enabled: true
        )
        let healthyBackup = ProviderConfig(
            displayName: "OpenAI GPT-4o",
            kind: .openAICompatible,
            model: "gpt-4o",
            enabled: true,
            vendor: "openai"
        )

        let now = Date()
        let lb = ModelLeaderboardStore(storageURL: nil)
        let brokenKey = ModelLeaderboardStore.key(providerKind: bestButBroken.kind, model: bestButBroken.model)
        let backupKey = ModelLeaderboardStore.key(providerKind: healthyBackup.kind, model: healthyBackup.model)
        for _ in 0..<6 {
            lb.record(winnerKey: brokenKey, loserKey: backupKey, category: .analysis, at: now)
        }

        // 记录 bestButBroken 连续 3 次请求失败
        let tracker = CrossVendorRouter.HealthTracker()
        tracker.recordFailure(for: bestButBroken, reason: "503", at: now.addingTimeInterval(-30))
        tracker.recordFailure(for: bestButBroken, reason: "503", at: now.addingTimeInterval(-20))
        tracker.recordFailure(for: bestButBroken, reason: "timeout", at: now.addingTimeInterval(-10))
        tracker.recordSuccess(for: healthyBackup, latencyMS: 900, at: now.addingTimeInterval(-5))

        let decision = CrossVendorRouter.selectBest(
            prompt: "请分析微服务与单体架构的长期权衡",
            candidates: [bestButBroken, healthyBackup],
            strategy: .highestQuality,
            leaderboard: lb,
            preferenceStore: PreferenceProfileStore(storageURL: nil),
            healthTracker: tracker,
            now: now
        )

        XCTAssertEqual(decision?.selected.id, healthyBackup.id)
        XCTAssertTrue(decision?.reason.contains("绕开") == true)
        let brokenBreakdown = decision?.ranked.first(where: { $0.config.id == bestButBroken.id })
        XCTAssertEqual(brokenBreakdown?.isDegraded, true)
    }

    func testTimeDecayedWinRatePrefersRecentWinsOverStaleWins() {
        let now = Date()
        let oldDate = now.addingTimeInterval(-120 * 86_400) // 120 天前

        let lb = ModelLeaderboardStore(storageURL: nil)
        let staleModel = "openai::gpt-4o"
        let freshModel = "anthropic::claude-sonnet-4-6"
        let opponent = "gemini::gemini-2.5-flash"

        for _ in 0..<5 {
            lb.record(winnerKey: staleModel, loserKey: opponent, category: .writing, at: oldDate)
            lb.record(winnerKey: freshModel, loserKey: opponent, category: .writing, at: now)
        }

        let staleRec = lb.categoryRecord(forModelKey: staleModel, category: .writing)
        let freshRec = lb.categoryRecord(forModelKey: freshModel, category: .writing)
        XCTAssertNotNil(staleRec)
        XCTAssertNotNil(freshRec)
        XCTAssertGreaterThan(
            freshRec!.timeDecayedWinRate(asOf: now),
            staleRec!.timeDecayedWinRate(asOf: now)
        )
    }

    // MARK: - 2. 隐式反馈权重更新 & Tournament / Council 写入排行榜

    func testImplicitFeedbackUpdatesPreferenceAndLeaderboardWeights() {
        let pref = PreferenceProfileStore(storageURL: nil)
        let lb = ModelLeaderboardStore(storageURL: nil)
        let keyA = PreferenceProfileStore.key(providerKind: .anthropic, model: "claude-sonnet-4-6")
        let keyB = PreferenceProfileStore.key(providerKind: .openAICompatible, model: "gpt-4o")

        // 正反馈（复制 + 收藏 + 交付）提升 keyA
        pref.recordImplicitSignal(.copyAnswer, modelKey: keyA, category: .writing)
        pref.recordImplicitSignal(.favoriteAnswer, modelKey: keyA, category: .writing)
        pref.recordImplicitSignal(.createDeliverable, modelKey: keyA, category: .writing)
        // 负反馈（换模型重答 + 级联升级）压低 keyB
        pref.recordImplicitSignal(.retryWithOtherModel, modelKey: keyB, category: .writing)
        pref.recordImplicitSignal(.cascadeEscalated, modelKey: keyB, category: .writing)

        let recA = pref.record(forModelKey: keyA, category: .writing)
        let recB = pref.record(forModelKey: keyB, category: .writing)
        XCTAssertGreaterThan(recA?.weightedPreferenceRate ?? 0, 0.9)
        XCTAssertLessThan(recB?.weightedPreferenceRate ?? 1, 0.1)
        XCTAssertGreaterThan(recA?.decayedPreferenceScore() ?? 0, recB?.decayedPreferenceScore() ?? 1)

        // 排行榜隐式信号同步调整 Elo
        lb.recordImplicitSignal(.createDeliverable, modelKey: keyA, category: .writing)
        lb.recordImplicitSignal(.retryWithOtherModel, modelKey: keyB, category: .writing)
        XCTAssertGreaterThan(lb.records[keyA]?.elo ?? 0, ModelLeaderboardStore.defaultElo)
        XCTAssertLessThan(lb.records[keyB]?.elo ?? 9999, ModelLeaderboardStore.defaultElo)
    }

    func testCouncilVoteAndTournamentMatchesWriteToLeaderboard() {
        let lb = ModelLeaderboardStore(storageURL: nil)
        let p1 = ProviderConfig(displayName: "Claude", kind: .anthropic, model: "claude-opus-4-7", enabled: true)
        let p2 = ProviderConfig(displayName: "GPT", kind: .openAICompatible, model: "gpt-4o", enabled: true, vendor: "openai")
        let p3 = ProviderConfig(displayName: "Gemini", kind: .gemini, model: "gemini-2.5-pro", enabled: true)

        let vote = CouncilVote(
            scores: [
                p1.id.uuidString: .init(accuracy: 9, completeness: 9, actionability: 9, clarity: 9), // 36
                p2.id.uuidString: .init(accuracy: 7, completeness: 7, actionability: 7, clarity: 7), // 28
                p3.id.uuidString: .init(accuracy: 7, completeness: 7, actionability: 7, clarity: 7)  // 28
            ],
            rationale: "Claude 更完整"
        )
        let pairs = lb.recordCouncilVote(vote, panel: [p1, p2, p3], category: .analysis)
        XCTAssertEqual(pairs, 3)

        let k1 = ModelLeaderboardStore.key(providerKind: p1.kind, model: p1.model)
        let k2 = ModelLeaderboardStore.key(providerKind: p2.kind, model: p2.model)
        let k3 = ModelLeaderboardStore.key(providerKind: p3.kind, model: p3.model)
        XCTAssertEqual(lb.records[k1]?.wins, 2)
        XCTAssertEqual(lb.records[k2]?.losses, 1)
        XCTAssertEqual(lb.records[k2]?.draws, 1)
        XCTAssertEqual(lb.records[k3]?.draws, 1)

        // 擂台淘汰赛结果写入
        lb.recordTournamentMatches([(winnerKey: k2, loserKey: k3)], category: .analysis)
        XCTAssertEqual(lb.records[k2]?.wins, 1)
        XCTAssertEqual(lb.records[k3]?.losses, 2)
        XCTAssertGreaterThan(lb.records[k1]?.elo ?? 0, lb.records[k3]?.elo ?? 9999)
    }

    // MARK: - 3. 匿名去偏裁判标签双向还原

    func testAnonymousJudgeBidirectionalMappingAcrossCouncilCompareAndTournament() throws {
        let p1 = ProviderConfig(displayName: "OpenAI Secret", kind: .openAICompatible, model: "gpt-5.5-pro", enabled: true)
        let p2 = ProviderConfig(displayName: "Anthropic Brand", kind: .anthropic, model: "claude-opus-4-7", enabled: true)
        let p3 = ProviderConfig(displayName: "Google Brand", kind: .gemini, model: "gemini-3.1-pro", enabled: true)
        let panel = [p1, p2, p3]
        let responses = [
            p1.id.uuidString: "答案一：使用双指针",
            p2.id.uuidString: "答案二：使用哈希表",
            p3.id.uuidString: "答案三：使用动态规划"
        ]

        // 1) Council 匿名投票
        let council = PromptBuilders.buildAnonymousCouncilVotingPrompt(
            originalPrompt: "两数之和最优解法？",
            panel: panel,
            responses: responses,
            errors: [:],
            shuffled: true,
            shuffleSeed: 42
        )
        XCTAssertTrue(council.prompt.contains("候选回答 #1"))
        XCTAssertTrue(council.prompt.contains("候选回答 #2"))
        XCTAssertTrue(council.prompt.contains("候选回答 #3"))
        // 严禁泄露真实品牌或模型名
        XCTAssertFalse(council.prompt.contains("OpenAI"))
        XCTAssertFalse(council.prompt.contains("Anthropic"))
        XCTAssertFalse(council.prompt.contains("claude-opus-4-7"))
        XCTAssertFalse(council.prompt.contains("gpt-5.5-pro"))

        let firstRealID = try XCTUnwrap(council.mapping.realID(forDisplayIndex: 1))
        let secondRealID = try XCTUnwrap(council.mapping.realID(forDisplayIndex: 2))
        XCTAssertEqual(council.mapping.anonymousLabel(forRealID: firstRealID), "候选回答 #1")

        let voteJSON = """
        {"scores":{"1":{"accuracy":9,"completeness":9,"actionability":8,"clarity":9},"2":{"accuracy":6,"completeness":6,"actionability":6,"clarity":6}},"rationale":"候选回答 #1 明显优于 候选回答 #2"}
        """
        let parsedVote = try XCTUnwrap(PromptBuilders.parseCouncilVote(from: voteJSON, panel: panel, mapping: council.mapping))
        XCTAssertEqual(parsedVote.scores[firstRealID]?.total, 35)
        XCTAssertEqual(parsedVote.scores[secondRealID]?.total, 24)
        // rationale 中的匿名标签应被还原为真实名称
        XCTAssertFalse(parsedVote.rationale.contains("候选回答 #1"))

        // 2) Compare 匿名维度打分
        let cmp = PromptBuilders.buildAnonymousCompareScoringPrompt(
            question: "解释 Raft 共识算法",
            aID: p1.id.uuidString, aName: "OpenAI · gpt-5.5", aResponse: "Raft 分选主和日志复制",
            bID: p2.id.uuidString, bName: "Anthropic · claude-opus-4-7", bResponse: "Raft 详解含安全性证明",
            shuffled: true,
            shuffleSeed: 7
        )
        XCTAssertTrue(cmp.prompt.contains("候选回答 #1"))
        XCTAssertTrue(cmp.prompt.contains("候选回答 #2"))
        XCTAssertFalse(cmp.prompt.contains("Anthropic"))
        XCTAssertFalse(cmp.prompt.contains("OpenAI"))

        let cmpVerdict = try XCTUnwrap(PromptBuilders.parseCompareVerdict(
            from: #"{"A":{"accuracy":6,"completeness":6,"actionability":6,"clarity":6},"B":{"accuracy":9,"completeness":9,"actionability":9,"clarity":9},"winner":"B","rationale":"候选回答 #2 更严谨"}"#,
            mapping: cmp.mapping
        ))
        XCTAssertEqual(cmpVerdict.winnerID, cmp.mapping.entries[1].realID)
        XCTAssertEqual(cmpVerdict.loserID, cmp.mapping.entries[0].realID)
        XCTAssertEqual(cmpVerdict.scoresByRealID[cmpVerdict.winnerID]?.total, 36)
        XCTAssertFalse(cmpVerdict.rationale.contains("候选回答 #2"))

        // 3) Tournament 匿名对决
        let tour = PromptBuilders.buildAnonymousTournamentMatchPrompt(
            originalPrompt: "设计分布式限流器",
            aID: p1.id.uuidString, aLabel: "OpenAI", aResponse: "令牌桶", aError: nil,
            bID: p2.id.uuidString, bLabel: "Claude", bResponse: "滑动窗口 + Redis Lua", bError: nil,
            shuffled: true,
            shuffleSeed: 99
        )
        XCTAssertFalse(tour.prompt.contains("OpenAI"))
        XCTAssertFalse(tour.prompt.contains("Claude"))
        let tourVerdict = try XCTUnwrap(PromptBuilders.parseTournamentVerdict(
            from: #"{"winner":"A","rationale":"候选回答 #1 方案更稳健"}"#,
            mapping: tour.mapping
        ))
        XCTAssertEqual(tourVerdict.winnerID, tour.mapping.entries[0].realID)
        XCTAssertEqual(tourVerdict.loserID, tour.mapping.entries[1].realID)
    }

    // MARK: - 4. DeepResearchEngine 可编辑计划 + 本地上下文透传 + 有界并发 + 异构审校

    func testDeepResearchPlanLocalContextPassthroughFusionAndBoundedConcurrency() async throws {
        let primary = ProviderConfig(displayName: "Primary Model", kind: .openAICompatible, model: "gpt-4o", enabled: true, vendor: "openai")
        let reviewer = ProviderConfig(displayName: "Hetero Reviewer", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let state = ResponseState(id: primary.id)

        let doc = KnowledgeDoc(
            name: "内部架构白皮书.pdf",
            text: "Kown 内部评测数据显示：本地混合检索（LocalRAG）配合有界并发可将深度研究延迟降低 58%。",
            chunks: [
                DocChunk(text: "Kown 内部评测数据显示：本地混合检索（LocalRAG）配合有界并发可将深度研究延迟降低 58%。", page: 4)
            ]
        )
        let folder = KnowledgeFolder(name: "研发知识库", docs: [doc])

        actor CallRecorder {
            var systemPrompts: [String?] = []
            var modelsUsed: [String] = []
            var inFlight = 0
            var peakInFlight = 0

            func recordLLM(model: String, system: String?) {
                modelsUsed.append(model)
                systemPrompts.append(system)
            }

            func enterWork() {
                inFlight += 1
                if inFlight > peakInFlight { peakInFlight = inFlight }
            }

            func leaveWork() {
                inFlight = max(0, inFlight - 1)
            }
        }
        let recorder = CallRecorder()
        var reportedSources: [SourceRef] = []

        let engine = DeepResearchEngine(
            provider: primary,
            apiKey: "test-key",
            web: nil,
            state: state,
            onSources: { refs in reportedSources.append(contentsOf: refs) },
            knowledgeFolder: folder,
            reviewer: .init(config: reviewer, apiKey: "rev-key"),
            sourceScope: .hybrid,
            maxConcurrency: 3,
            llmInvoker: { cfg, _, prompt, system, _, onText, _, _ in
                await recorder.recordLLM(model: cfg.model, system: system)
                if prompt.contains("拆解成") {
                    return #"["子问题1：本地RAG融合","子问题2：并发限流","子问题3：引用一致性","子问题4：成本控制","子问题5：异构审校"]"#
                }
                if prompt.contains("正在调查子问题") {
                    await recorder.enterWork()
                    try? await Task.sleep(nanoseconds: 40_000_000)
                    await recorder.leaveWork()
                    return "- 结合本地知识库与公网证据的关键发现 [1]"
                }
                if prompt.contains("请自查") {
                    return "[]"
                }
                if prompt.contains("独立审稿人") {
                    let review = "- 审校确认：本地基准与公网指标口径一致，建议补充离线降级说明。"
                    onText(review)
                    return review
                }
                let report = "## 核心发现\n\n融合本地知识库与公网来源显著提升研究完整性 [1]。"
                onText(report)
                return report
            },
            webSearcher: { query, _ in
                await recorder.enterWork()
                try? await Task.sleep(nanoseconds: 40_000_000)
                await recorder.leaveWork()
                return [
                    FirecrawlSearchHit(
                        title: "公网参考：\(query)",
                        url: "https://example.com/\(abs(query.hashValue))",
                        description: "关于 \(query) 的公网研究摘要"
                    )
                ]
            },
            webScraper: { url in
                FirecrawlScrape(title: "正文 \(url)", markdown: "详细网页研究正文内容")
            }
        )

        // 阶段一：生成可编辑计划
        var plan = try await engine.generatePlan(
            question: "如何设计融合本地知识库的深度研究架构？",
            systemPrompt: "你是资深系统架构师，请务必参考内部资料。",
            sourceScope: .hybrid,
            reviewerProviderID: reviewer.id
        )
        XCTAssertEqual(plan.subQuestions.count, 5)
        XCTAssertEqual(plan.sourceScope, .hybrid)
        XCTAssertEqual(plan.reviewerProviderID, reviewer.id)

        // 模拟用户编辑计划：禁用第 5 个子问题并修改第 1 个子问题文案
        plan.subQuestions[0].text = "子问题1（已编辑）：LocalRAG 与公网证据融合策略"
        plan.subQuestions[4].enabled = false
        XCTAssertEqual(plan.activeQuestions.count, 4)

        // 阶段二：按编辑后的计划执行
        let result = await engine.run(
            plan: plan,
            systemPrompt: "你是资深系统架构师，请务必参考内部资料。"
        )
        XCTAssertNil(result.error)
        state.finish()

        // 验证 1：所有阶段（大纲、提炼、缺口自查、报告、异构审校）的 systemPrompt 均非空且包含本地知识库上下文！
        let allSystems = await recorder.systemPrompts
        XCTAssertGreaterThanOrEqual(allSystems.count, 7)
        for sys in allSystems {
            let text = try XCTUnwrap(sys, "DeepResearchEngine 不应再传 system: nil")
            XCTAssertTrue(text.contains("你是资深系统架构师"))
            XCTAssertTrue(text.contains("研发知识库"))
            XCTAssertTrue(text.contains("58%"))
        }

        // 验证 2：同时融合了本地知识库（local://）与公网来源（https://）
        XCTAssertTrue(reportedSources.contains(where: { $0.url.hasPrefix("local://") }))
        XCTAssertTrue(reportedSources.contains(where: { $0.url.hasPrefix("https://") }))

        // 验证 3：有界并发（4 个活跃子问题并发执行，峰值并发 ≥ 2 且 ≤ 3）
        let peak = await recorder.peakInFlight
        XCTAssertGreaterThanOrEqual(peak, 2)
        XCTAssertLessThanOrEqual(peak, 3)

        // 验证 4：异构审稿模型被实际调用，并且正文包含审校意见与参考文献
        let modelsUsed = await recorder.modelsUsed
        XCTAssertTrue(modelsUsed.contains(primary.model))
        XCTAssertTrue(modelsUsed.contains(reviewer.model))
        XCTAssertTrue(state.text.contains("异构审校意见"))
        XCTAssertTrue(state.text.contains("## 参考文献"))
        XCTAssertTrue(state.text.contains("[本地知识库]"))
    }

    // MARK: - 5. 评测多断言器、Prompt A/B 变体并发执行、历史快照与基线回归漂移

    func testEvalDeterministicAssertionsAndRubricJudgeParsing() {
        // 关键词 AND
        let andPass = EvalRunner.evaluateDeterministicAssertion(
            EvalAssertion(kind: .keywordsAll, value: "Swift, Actor, Sendable"),
            output: "在 Swift 6 中通过 actor 和 Sendable 保证并发安全。"
        )
        XCTAssertTrue(andPass.passed)

        let andFail = EvalRunner.evaluateDeterministicAssertion(
            EvalAssertion(kind: .keywordsAll, value: "Swift, Actor, Mutex"),
            output: "在 Swift 6 中通过 actor 保证并发安全。"
        )
        XCTAssertFalse(andFail.passed)
        XCTAssertTrue(andFail.detail.contains("Mutex"))

        // 关键词 OR
        let orPass = EvalRunner.evaluateDeterministicAssertion(
            EvalAssertion(kind: .keywordsAny, value: "Redis，Memcached"),
            output: "推荐使用 Redis 做分布式缓存。"
        )
        XCTAssertTrue(orPass.passed)

        // 正则表达式
        let regexPass = EvalRunner.evaluateDeterministicAssertion(
            EvalAssertion(kind: .regex, value: #"\b202\d-\d{2}-\d{2}\b"#),
            output: "发布日期为 2026-12-26。"
        )
        XCTAssertTrue(regexPass.passed)

        let regexInvalid = EvalRunner.evaluateDeterministicAssertion(
            EvalAssertion(kind: .regex, value: "[unclosed"),
            output: "abc"
        )
        XCTAssertFalse(regexInvalid.passed)
        XCTAssertTrue(regexInvalid.detail.contains("无效"))

        // JSON Schema 校验
        let schema = #"{"summary":"string","score":"number"}"#
        let jsonPass = EvalRunner.evaluateDeterministicAssertion(
            EvalAssertion(kind: .jsonSchema, value: schema),
            output: "```json\n{\"summary\":\"通过\",\"score\":9}\n```"
        )
        XCTAssertTrue(jsonPass.passed)

        let jsonFail = EvalRunner.evaluateDeterministicAssertion(
            EvalAssertion(kind: .jsonSchema, value: schema),
            output: #"{"summary":"缺少分数"}"#
        )
        XCTAssertFalse(jsonFail.passed)
        XCTAssertTrue(jsonFail.detail.contains("score"))

        // LLM-as-a-Judge 1-10 Rubric 解析
        let parsed = EvalRunner.parseRubricJudgeResponse(#"{"score":9,"rationale":"逻辑严密且覆盖边界条件"}"#)
        XCTAssertEqual(parsed?.score, 9)
        XCTAssertEqual(parsed?.rationale, "逻辑严密且覆盖边界条件")

        let fallbackParsed = EvalRunner.parseRubricJudgeResponse("综合评分：7/10")
        XCTAssertEqual(fallbackParsed?.score, 7)
    }

    func testEvalRunnerPromptABVariantsLLMJudgeAndBaselineDriftComparison() async throws {
        let suiteID = UUID()
        let case1 = EvalCase(
            prompt: "输出 JSON 摘要",
            expected: #"{"summary":"string","ok":"bool"}"#,
            assertionKind: .jsonSchema
        )
        let case2 = EvalCase(
            prompt: "解释快速排序复杂度",
            expected: "需包含平均 O(n log n) 与最坏 O(n^2) 分析",
            assertionKind: .llmJudge,
            rubricMinScore: 7
        )

        let variantA = PromptVariant(name: "简短版", systemPrompt: "请简短回答", promptTemplate: "题目：{{prompt}}")
        let variantB = PromptVariant(name: "严谨版", systemPrompt: "你是严谨工程师，按要求输出", promptTemplate: "严格执行：{{prompt}}")
        XCTAssertEqual(variantA.renderPrompt(casePrompt: "测试"), "题目：测试")

        let provider = ProviderConfig(
            displayName: "OpenAI GPT-4o",
            kind: .openAICompatible,
            model: "gpt-4o",
            enabled: true,
            vendor: "openai"
        )

        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("eval-history-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }
        let historyStore = EvalRunHistoryStore(storageURL: tempURL)

        // 基线运行（Run 1）：case1 失败（非 JSON），case2 得 8 分通过
        let runner1 = EvalRunner(
            cellExecutor: { prompt, system, _ in
                if prompt.contains("输出 JSON") {
                    return .init(text: "这不是 JSON", inputTokens: 100, outputTokens: 50)
                }
                let text = (system?.contains("严谨") == true) ? "平均 O(n log n)，最坏 O(n^2)" : "O(n log n)"
                return .init(text: text, inputTokens: 120, outputTokens: 80)
            },
            judgeExecutor: { _, output, _, _ in
                if output.contains("最坏") { return (8, "完整") }
                return (8, "尚可")
            }
        )
        runner1.run(
            cases: [case1, case2],
            providers: [provider],
            variants: [variantA, variantB],
            judgeProvider: provider,
            suiteID: suiteID,
            suiteName: "回归测试集"
        )
        await runner1.waitUntilFinished()

        XCTAssertEqual(runner1.runColumns.count, 2) // 1 provider × 2 variants
        let baselineSnap = runner1.makeSnapshot(
            suiteID: suiteID,
            suiteName: "回归测试集",
            createdAt: Date().addingTimeInterval(-300)
        )
        historyStore.record(baselineSnap)

        // 验证 Token 与预估成本统计
        let statsA = runner1.stats(for: provider.id, variantID: variantA.id)
        XCTAssertEqual(statsA.totalTokens, 350)
        XCTAssertGreaterThan(statsA.totalCostUSD ?? 0, 0)

        // 当前运行（Run 2）：case1 在 variantB 修复通过（↑ 提升），case2 在 variantA 掉到 5 分未通过（↓ 退化）
        let runner2 = EvalRunner(
            cellExecutor: { prompt, system, _ in
                if prompt.contains("输出 JSON") {
                    if system?.contains("严谨") == true {
                        return .init(text: #"{"summary":"完成","ok":true}"#, inputTokens: 110, outputTokens: 60)
                    }
                    return .init(text: "仍然不是 JSON", inputTokens: 100, outputTokens: 50)
                }
                if system?.contains("严谨") == true {
                    return .init(text: "平均 O(n log n)，最坏 O(n^2)，含三数取中优化", inputTokens: 130, outputTokens: 90)
                }
                return .init(text: "很快", inputTokens: 80, outputTokens: 20)
            },
            judgeExecutor: { _, output, _, _ in
                if output.contains("三数取中") { return (9, "非常全面") }
                return (5, "缺少复杂度推导")
            }
        )
        runner2.run(
            cases: [case1, case2],
            providers: [provider],
            variants: [variantA, variantB],
            judgeProvider: provider,
            suiteID: suiteID,
            suiteName: "回归测试集"
        )
        await runner2.waitUntilFinished()

        let currentSnap = runner2.makeSnapshot(suiteID: suiteID, suiteName: "回归测试集", createdAt: Date())
        historyStore.record(currentSnap)

        // 验证磁盘持久化和重新加载
        let reloadedStore = EvalRunHistoryStore(storageURL: tempURL)
        XCTAssertEqual(reloadedStore.runs(forSuite: suiteID).count, 2)
        let prevBaseline = try XCTUnwrap(reloadedStore.previousBaseline(for: currentSnap))
        XCTAssertEqual(prevBaseline.id, baselineSnap.id)

        // 验证基线回归漂移计算
        let diff = EvalBaselineDiff.compare(current: currentSnap, baseline: prevBaseline)
        let keyCase1VarB = EvalRunner.cellKey(caseID: case1.id, providerID: provider.id, variantID: variantB.id)
        let keyCase2VarA = EvalRunner.cellKey(caseID: case2.id, providerID: provider.id, variantID: variantA.id)
        let keyCase2VarB = EvalRunner.cellKey(caseID: case2.id, providerID: provider.id, variantID: variantB.id)
        let keyCase1VarA = EvalRunner.cellKey(caseID: case1.id, providerID: provider.id, variantID: variantA.id)

        XCTAssertEqual(diff.cellDiffs[keyCase1VarB]?.drift, .improved)  // 失败 → 通过
        XCTAssertEqual(diff.cellDiffs[keyCase2VarB]?.drift, .improved)  // 8分 → 9分
        XCTAssertEqual(diff.cellDiffs[keyCase2VarB]?.scoreDelta, 1)
        XCTAssertEqual(diff.cellDiffs[keyCase2VarA]?.drift, .regressed) // 通过(8分) → 失败(5分)
        XCTAssertEqual(diff.cellDiffs[keyCase2VarA]?.scoreDelta, -3)
        XCTAssertEqual(diff.cellDiffs[keyCase1VarA]?.drift, .unchanged) // 仍失败
        XCTAssertEqual(diff.improvedCount, 2)
        XCTAssertEqual(diff.regressedCount, 1)
        XCTAssertEqual(diff.unchangedCount, 1)
    }

    func testEvalSuiteLegacyJSONBackwardCompatibility() throws {
        // 旧版 EvalSuite JSON 没有 assertionKind / rubricMinScore / assertions / promptVariants
        let legacyJSON = """
        {
          "id": "11111111-1111-1111-1111-111111111111",
          "name": "旧版回归集",
          "cases": [
            {
              "id": "22222222-2222-2222-2222-222222222222",
              "prompt": "1+1等于几？",
              "expected": "2"
            }
          ]
        }
        """
        let decoded = try JSONDecoder().decode(EvalSuite.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.name, "旧版回归集")
        XCTAssertTrue(decoded.promptVariants.isEmpty)
        XCTAssertEqual(decoded.cases.count, 1)
        XCTAssertEqual(decoded.cases[0].assertionKind, .keywordContains)
        XCTAssertEqual(decoded.cases[0].rubricMinScore, 7)
        XCTAssertEqual(decoded.cases[0].effectiveAssertions.count, 1)
    }
}
