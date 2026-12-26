import XCTest
@testable import Kown

/// 覆盖方向 2A 核心纯逻辑与闭环引擎:
/// 1) RelayService 初稿零冗余调用 & Layer 2 匿名交叉审稿(MoA)
/// 2) 红队/事实核查一键修补终稿提示词与解析
/// 3) AnswerDiffEngine 段落共识 / 独家 / 潜在冲突分类
/// 4) DisagreementRadarView 分歧定向追问与摘要
/// 5) StructuredFieldMatrix 嵌套 JSON 字段冲突矩阵与共识 JSON 合成
/// 6) BranchComparisonEngine 对话树双分支增量提取与合并
final class MoADiffAndStitchTests: XCTestCase {

    // MARK: - 1) RelayService: existingDraft 零冗余调用 + Layer 2 匿名交叉审稿

    @MainActor
    func testRelayWithExistingDraftSkipsFirstStageLLMCall() async {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4.1", enabled: true)
        let pB = ProviderConfig(displayName: "Claude", kind: .anthropic, model: "claude-sonnet-4-5", enabled: true)
        let draftText = "SQLite 适合单机嵌入式读多写少场景，PostgreSQL 适合多节点高并发事务。"

        let stages = RelayService.defaultStages(
            existingDraft: draftText,
            existingModelLabel: "OpenAI · gpt-4.1",
            existingProviderID: pA.id.uuidString
        )
        XCTAssertEqual(stages.count, 3)
        XCTAssertEqual(stages[0].prebuiltOutput, draftText)

        var invokedCount = 0
        var invokedPrompts: [String] = []
        var invokedProviders: [ProviderKind] = []

        let result = await RelayService.run(
            question: "如何选择 SQLite 还是 PostgreSQL？",
            stages: stages,
            providers: [pA, pB],
            stageRunner: { cfg, prompt in
                invokedCount += 1
                invokedPrompts.append(prompt)
                invokedProviders.append(cfg.kind)
                if invokedCount == 1 {
                    return ("批判改写稿：补充了 WAL 并发限制与连接池说明。", nil)
                }
                return ("润色定稿：结构清晰的最终结论。", nil)
            }
        )

        // 关键断言:传入 existingDraft 时只发起 2 次 LLM 调用(critique + polish),首站 0 次调用!
        XCTAssertEqual(invokedCount, 2, "已有初稿时第 1 站不得再请求 LLM 白烧 Token")
        XCTAssertEqual(result?.stages.count, 3)
        XCTAssertEqual(result?.stages[0].kind, "draft")
        XCTAssertEqual(result?.stages[0].text, draftText)
        XCTAssertEqual(result?.stages[0].modelLabel, "OpenAI · gpt-4.1")
        // 第 2 站收到的 {{prev}} 就是原样初稿,且优先选与首站不同厂商(Anthropic)。
        XCTAssertTrue(invokedPrompts[0].contains(draftText))
        XCTAssertEqual(invokedProviders.first, .anthropic)
        XCTAssertEqual(result?.finalText, "润色定稿：结构清晰的最终结论。")
    }

    @MainActor
    func testRelayWithoutExistingDraftRunsAllThreeStages() async {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4.1", enabled: true)
        let stages = RelayService.defaultStages(existingDraft: "   ")
        XCTAssertNil(stages[0].prebuiltOutput)

        var invokedCount = 0
        let result = await RelayService.run(
            question: "解释 Swift Actor 重入机制",
            stages: stages,
            providers: [pA],
            stageRunner: { _, _ in
                invokedCount += 1
                return ("阶段 \(invokedCount) 输出", nil)
            }
        )

        XCTAssertEqual(invokedCount, 3)
        XCTAssertEqual(result?.stages.count, 3)
        XCTAssertEqual(result?.finalText, "阶段 3 输出")
    }

    @MainActor
    func testLayer2AnonymousCrossReviewMoAAnonyimzesVendorNames() async {
        let pA = ProviderConfig(displayName: "OpenAI-SecretBrand", kind: .openAICompatible, model: "gpt-4.1", enabled: true)
        let pB = ProviderConfig(displayName: "Anthropic-SecretBrand", kind: .anthropic, model: "claude-sonnet-4-5", enabled: true)
        let pC = ProviderConfig(displayName: "Gemini-SecretBrand", kind: .gemini, model: "gemini-2.5-pro", enabled: true)

        let drafts = [
            RelayService.AnonymousDraft(providerID: pA.id.uuidString, displayName: pA.displayName, model: pA.model, text: "方案一：使用 Redis 做缓存并设置 TTL。"),
            RelayService.AnonymousDraft(providerID: pB.id.uuidString, displayName: pB.displayName, model: pB.model, text: "方案二：需警惕缓存击穿，配合互斥锁与逻辑过期。"),
            RelayService.AnonymousDraft(providerID: pC.id.uuidString, displayName: pC.displayName, model: pC.model, text: "方案三：建议增加布隆过滤器防止缓存穿透。")
        ]

        var recordedPrompts: [String] = []
        var callIndex = 0
        let result = await RelayService.runCrossReviewMoA(
            question: "如何设计高并发缓存防护策略？",
            drafts: drafts,
            providers: [pA, pB, pC],
            aggregator: pB,
            stageRunner: { _, prompt in
                callIndex += 1
                recordedPrompts.append(prompt)
                if callIndex <= 3 {
                    return ("审稿意见 \(callIndex)：认可 #B 的互斥锁并补充 #C 的布隆过滤器。", nil)
                }
                return ("""
                【精炼要点】
                融合了 #A 的 TTL 基础策略、#B 的防击穿互斥锁与 #C 的防穿透布隆过滤器。
                【最终定稿】
                完整的高并发缓存三级防护方案如下。
                """, nil)
            }
        )

        XCTAssertNotNil(result)
        XCTAssertEqual(result?.drafts.map(\.label), ["#A", "#B", "#C"])
        XCTAssertEqual(result?.peerReviews.count, 3)
        XCTAssertEqual(result?.finalAnswer, "完整的高并发缓存三级防护方案如下。")
        XCTAssertTrue(result?.summaryNote.contains("#A") == true)

        // 严格验证匿名性:Layer 2 和 Layer 3 的 prompt 中不得泄露真实厂商名,只出现 #A/#B/#C。
        XCTAssertEqual(recordedPrompts.count, 4)
        for prompt in recordedPrompts {
            XCTAssertTrue(prompt.contains("#A"))
            XCTAssertTrue(prompt.contains("#B"))
            XCTAssertTrue(prompt.contains("#C"))
            XCTAssertFalse(prompt.contains("OpenAI-SecretBrand"))
            XCTAssertFalse(prompt.contains("Anthropic-SecretBrand"))
            XCTAssertFalse(prompt.contains("Gemini-SecretBrand"))
        }
    }

    // MARK: - 2) 红队压测 / 事实核查一键修订终稿提示词与解析

    func testQualityPatchPromptAndParser() {
        let prompt = QualityPatchPromptBuilder.buildRedTeamPatchPrompt(
            question: "HTTP/3 基于什么协议？",
            originalAnswer: "HTTP/3 基于 TCP 协议并默认开启 TLS 1.2。",
            concededAttacks: [
                RedTeamResult.Attack(
                    claim: "HTTP/3 基于 TCP 协议",
                    kind: "hallucination",
                    attack: "HTTP/3 底层基于基于 UDP 的 QUIC，而非 TCP。",
                    defense: "承认错误，应修正为 QUIC/UDP 与 TLS 1.3。",
                    resolution: "conceded"
                )
            ],
            verdict: "存在一处关键协议事实错误"
        )
        XCTAssertTrue(prompt.contains("HTTP/3 基于 TCP 协议"))
        XCTAssertTrue(prompt.contains("QUIC/UDP"))

        let parsed = QualityPatchPromptBuilder.parse("""
        【修补摘要】
        已将 HTTP/3 底层传输协议修正为基于 UDP 的 QUIC，并更新加密层为 TLS 1.3。
        【修订终稿】
        HTTP/3 基于构建在 UDP 之上的 QUIC 协议，并原生集成 TLS 1.3。
        """)
        XCTAssertEqual(parsed?.summary, "已将 HTTP/3 底层传输协议修正为基于 UDP 的 QUIC，并更新加密层为 TLS 1.3。")
        XCTAssertEqual(parsed?.revisedAnswer, "HTTP/3 基于构建在 UDP 之上的 QUIC 协议，并原生集成 TLS 1.3。")
    }

    // MARK: - 3) AnswerDiffEngine: 段落共识 / 独家 / 冲突分类

    func testAnswerDiffClassifiesConsensusUniqueAndConflict() {
        let modelA = AnswerDiffEngine.ModelAnswer(
            id: "a",
            name: "GPT",
            text: """
            - SQLite 采用单文件零配置架构，非常适合桌面端和移动端本地存储。
            - 强烈推荐在高并发分布式写入场景直接采用 SQLite 集群。
            - 内置的 FTS5 扩展可以直接提供高效的全文倒排索引检索能力。
            ```sql
            CREATE VIRTUAL TABLE docs USING fts5(title, body);
            ```
            """
        )
        let modelB = AnswerDiffEngine.ModelAnswer(
            id: "b",
            name: "Claude",
            text: """
            - SQLite 是单文件零配置嵌入式数据库，非常适合桌面和移动端本地存储场景。
            - 不建议在高并发分布式写入场景直接采用 SQLite，应避免写入锁竞争。
            - 如果需要跨机房多主同步，可评估 CockroachDB 或 PostgreSQL 流复制。
            """
        )

        let result = AnswerDiffEngine.analyze([modelA, modelB])
        XCTAssertEqual(result.groups.count, 2)

        let segsA = result.groups[0].segments
        let segsB = result.groups[1].segments

        // 代码块应保持为完整单段且标记 isCodeBlock == true。
        let codeSeg = segsA.first { $0.isCodeBlock }
        XCTAssertNotNil(codeSeg)
        XCTAssertTrue(codeSeg?.text.contains("CREATE VIRTUAL TABLE") == true)

        // 第一条:两家都说单文件零配置适合桌面/移动端 → 多数共识(绿)。
        XCTAssertEqual(segsA[0].kind, .consensus)
        XCTAssertEqual(segsB[0].kind, .consensus)

        // 第二条:同一主题(高并发分布式写入 + SQLite),一家「强烈推荐」一家「不建议/避免」→ 潜在冲突(橙)。
        XCTAssertEqual(segsA[1].kind, .conflict)
        XCTAssertEqual(segsB[1].kind, .conflict)

        // 独家补充:GPT 的 FTS5 / SQL 代码块与 Claude 的 CockroachDB 建议 → 独家补充(蓝)。
        XCTAssertEqual(segsA[2].kind, .unique)
        XCTAssertEqual(segsB[2].kind, .unique)

        XCTAssertGreaterThanOrEqual(result.consensusCount, 2)
        XCTAssertGreaterThanOrEqual(result.conflictCount, 2)
        XCTAssertGreaterThanOrEqual(result.uniqueCount, 2)
    }

    func testAnswerDiffDetectsNumericConflictOnSameTopic() {
        let m1 = AnswerDiffEngine.ModelAnswer(
            id: "1",
            name: "ModelA",
            text: "Redis 在单机标准压测下平均响应延迟约为 20ms，内存占用约 40%。"
        )
        let m2 = AnswerDiffEngine.ModelAnswer(
            id: "2",
            name: "ModelB",
            text: "Redis 在单机标准压测下平均响应延迟约为 180ms，内存占用约 85%。"
        )
        let analysis = AnswerDiffEngine.analyze([m1, m2])
        XCTAssertEqual(analysis.groups[0].segments.first?.kind, .conflict)
        XCTAssertEqual(analysis.groups[1].segments.first?.kind, .conflict)
    }

    // MARK: - 4) DisagreementRadarView 追问提示词与摘要

    func testDisagreementRadarPromptAndSummary() {
        let point = ConsensusDisagreement(
            point: "微服务拆分时机",
            positions: [
                .init(model: "GPT", stance: "早期先做模块化单体"),
                .init(model: "Claude", stance: "按业务边界尽早独立部署")
            ]
        )
        let prompt = DisagreementRadarView.followUpPrompt(for: point)
        XCTAssertTrue(prompt.contains("微服务拆分时机"))
        XCTAssertTrue(prompt.contains("GPT：早期先做模块化单体"))
        XCTAssertTrue(prompt.contains("Claude：按业务边界尽早独立部署"))

        let summary = DisagreementRadarView.summaryText(for: point)
        XCTAssertTrue(summary.contains("【分歧点】微服务拆分时机"))
        XCTAssertTrue(summary.contains("Claude：按业务边界尽早独立部署"))
    }

    // MARK: - 5) StructuredFieldMatrix 嵌套字段冲突矩阵与共识 JSON 合成

    func testStructuredFieldMatrixConflictDetectionAndConsensusSynthesis() {
        let inputs = [
            StructuredFieldMatrix.ModelJSONInput(
                providerID: "m1",
                modelName: "GPT",
                rawText: """
                ```json
                {
                  "name": "SwiftUI",
                  "meta": { "score": 9, "mature": true },
                  "tags": ["declarative", "apple"]
                }
                ```
                """
            ),
            StructuredFieldMatrix.ModelJSONInput(
                providerID: "m2",
                modelName: "Claude",
                rawText: """
                {
                  "name": "SwiftUI",
                  "meta": { "score": 8, "mature": true },
                  "tags": ["declarative", "ios"]
                }
                """
            )
        ]

        let matrix = StructuredFieldMatrix.build(inputs: inputs)
        XCTAssertEqual(matrix.columns.count, 2)
        XCTAssertEqual(matrix.rows.count, 4) // meta.mature, meta.score, name, tags

        let byPath = Dictionary(uniqueKeysWithValues: matrix.rows.map { ($0.path, $0) })
        XCTAssertEqual(byPath["name"]?.hasConflict, false)
        XCTAssertEqual(byPath["meta.mature"]?.hasConflict, false)
        XCTAssertEqual(byPath["meta.score"]?.hasConflict, true)
        XCTAssertEqual(byPath["tags"]?.hasConflict, true)
        XCTAssertEqual(matrix.conflictCount, 2)
        XCTAssertEqual(matrix.consistentCount, 2)

        // 逐字段选择:meta.score 选 Claude(8), tags 选 GPT(["declarative","apple"])。
        let consensusStr = StructuredFieldMatrix.synthesizeConsensusJSON(
            rows: matrix.rows,
            selections: [
                "meta.score": "m2",
                "tags": "m1"
            ]
        )
        let data = try? XCTUnwrap(consensusStr.data(using: .utf8))
        let parsed = try? JSONSerialization.jsonObject(with: data ?? Data()) as? [String: Any]
        XCTAssertEqual(parsed?["name"] as? String, "SwiftUI")
        let meta = parsed?["meta"] as? [String: Any]
        XCTAssertEqual(meta?["score"] as? Int, 8)
        XCTAssertEqual(meta?["mature"] as? Bool, true)
        XCTAssertEqual(parsed?["tags"] as? [String], ["declarative", "apple"])
    }

    // MARK: - 6) BranchComparisonEngine 双分支增量提取与合并

    func testBranchComparisonExtractsSharedPrefixAndDeltaTurns() {
        let pID = UUID().uuidString
        let shared1 = Turn(prompt: "背景：做一个跨平台笔记应用", systemPrompt: "", responses: [pID: "共同第 1 轮结论"], panelOrder: [pID])
        let shared2 = Turn(prompt: "存储方案怎么选？", systemPrompt: "", responses: [pID: "共同第 2 轮结论"], panelOrder: [pID])
        let deltaA1 = Turn(prompt: "分支 A：深入评估 CRDT 离线同步", systemPrompt: "", responses: [pID: "CRDT 实现细节"], panelOrder: [pID])
        let deltaA2 = Turn(prompt: "分支 A：给出最终架构定稿", systemPrompt: "", responses: [pID: "普通答复"], chairSummary: "分支 A 主席终轮结论：采用 Yjs + SQLite", panelOrder: [pID])
        let deltaB1 = Turn(prompt: "分支 B：评估 CloudKit 增量同步", systemPrompt: "", responses: [pID: "分支 B 终轮结论：采用 CKSyncEngine"], panelOrder: [pID])

        let root = Conversation(title: "根会话", mode: .council, turns: [shared1, shared2])
        let branchA = Conversation(
            title: "CRDT 路线",
            mode: .council,
            turns: [shared1, shared2, deltaA1, deltaA2],
            parentConversationID: root.id,
            forkedFromTurnID: shared2.id
        )
        let branchB = Conversation(
            title: "CloudKit 路线",
            mode: .council,
            turns: [shared1, shared2, deltaB1],
            parentConversationID: root.id,
            forkedFromTurnID: shared2.id
        )

        let diff = BranchComparisonEngine.compare(
            branchA: branchA,
            branchB: branchB,
            allConversations: [root, branchA, branchB]
        )

        XCTAssertEqual(diff.commonAncestorID, root.id)
        XCTAssertEqual(diff.sharedTurnCount, 2)
        XCTAssertEqual(diff.divergencePrompt, "存储方案怎么选？")
        XCTAssertEqual(diff.deltaTurnsA.count, 2)
        XCTAssertEqual(diff.deltaTurnsB.count, 1)
        XCTAssertEqual(diff.finalConclusionA, "分支 A 主席终轮结论：采用 Yjs + SQLite")
        XCTAssertEqual(diff.finalConclusionB, "分支 B 终轮结论：采用 CKSyncEngine")

        let mergePrompt = BranchComparisonEngine.buildMergePrompt(diff: diff)
        XCTAssertTrue(mergePrompt.contains("CRDT 路线"))
        XCTAssertTrue(mergePrompt.contains("CloudKit 路线"))
        XCTAssertTrue(mergePrompt.contains("Yjs + SQLite"))
        XCTAssertTrue(mergePrompt.contains("CKSyncEngine"))

        let fallback = BranchComparisonEngine.buildStructuredFallbackSummary(diff: diff)
        XCTAssertTrue(fallback.contains("前 2 轮"))
        XCTAssertTrue(fallback.contains("采用 Yjs + SQLite"))
        XCTAssertTrue(fallback.contains("采用 CKSyncEngine"))
    }
}
