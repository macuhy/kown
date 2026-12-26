import XCTest
import SwiftUI
@testable import Kown

/// 覆盖「方向 06：社媒热点选题雷达与多模型爆款切入角度风暴」全链路核心能力（12 项单测）。
@MainActor
final class SocialHotTopicRadarTests: XCTestCase {

    // MARK: - 1. 赛道模型、情绪归一化与 Codable 往返

    func testSixCreatorTracksAndBriefModelCodableRoundTrip() throws {
        XCTAssertEqual(SocialCreatorTrack.allCases.count, 6)
        let expectedNames: Set<String> = [
            "AI 与前沿科技", "数码硬件", "商业财经", "效率工具", "职场成长", "自定义关键词"
        ]
        XCTAssertEqual(Set(SocialCreatorTrack.allCases.map(\.displayName)), expectedNames)

        // 情绪极性自动归一化为 100%，争议指数钳制到 1...100
        let sentiment = SocialSentimentDistribution(positive: 50, neutral: 25, negative: 50)
        XCTAssertEqual(sentiment.positivePercent + sentiment.neutralPercent + sentiment.negativePercent, 100)
        XCTAssertEqual(sentiment.dominantTone, .polarizedDebate)

        let angles = SocialHotTopicRadarService.buildDeterministicFourDimensionAngles(
            topicTitle: "多模型 Agent 协作会取代单一大模型订阅吗？",
            summary: "重度用户正在从单一聊天框转向多模型交叉验证。",
            track: .aiFrontier,
            controversyIndex: 135
        )
        let brief = SocialTopicBrief(
            title: "多模型 Agent 协作会取代单一大模型订阅吗？",
            summary: "重度用户正在从单一聊天框转向多模型交叉验证。",
            track: .aiFrontier,
            controversyIndex: 135,
            sentiment: sentiment,
            angles: angles,
            tags: ["AI 科技", "Agent"],
            origin: .offlineFissionEngine
        )

        XCTAssertEqual(brief.controversyIndex, 100)
        XCTAssertEqual(brief.angles.count, 4)

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(brief)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(SocialTopicBrief.self, from: data)
        XCTAssertEqual(decoded.id, brief.id)
        XCTAssertEqual(decoded.title, brief.title)
        XCTAssertEqual(decoded.track, .aiFrontier)
        XCTAssertEqual(decoded.angles.count, 4)
        XCTAssertEqual(decoded.potential.overallScore, brief.potential.overallScore)
    }

    // MARK: - 2. 爆款潜力评分体系分层验证

    func testViralPotentialScoringSystemDifferentiatesTiers() {
        let polarized = SocialSentimentDistribution(positive: 46, neutral: 8, negative: 46)
        let high = ViralPotentialBreakdown.evaluate(
            controversyIndex: 94,
            timelinessScore: 90,
            sentiment: polarized,
            sourceCount: 5,
            actionabilityBonus: 12
        )
        XCTAssertEqual(high.tier, .sPlus)
        XCTAssertGreaterThanOrEqual(high.overallScore, 86)

        let mild = SocialSentimentDistribution(positive: 15, neutral: 75, negative: 10)
        let low = ViralPotentialBreakdown.evaluate(
            controversyIndex: 32,
            timelinessScore: 45,
            sentiment: mild,
            sourceCount: 0,
            actionabilityBonus: -10
        )
        XCTAssertEqual(low.tier, .b)
        XCTAssertLessThan(low.overallScore, 60)
        XCTAssertGreaterThan(high.overallScore, low.overallScore)
    }

    // MARK: - 3. 多引擎检索聚合、URL 规范化与主题聚类去重

    func testMultiSearchAggregationClusteringAndDeduplication() async {
        let mockHits: [WebSearchHit] = [
            WebSearchHit(
                title: "Vibe Coding 写出的产品三个月后维护成本翻倍争议 - 知乎",
                url: "https://www.example.com/vibe-coding-debt/?utm_source=twitter#top",
                snippet: "AI 编程快速上线后，团队在三个月内遭遇严重代码债务与安全翻车争议。",
                engine: .tavily
            ),
            WebSearchHit(
                title: "Vibe Coding 写出的产品三个月后维护成本翻倍争议 | 36氪",
                url: "https://example.com/vibe-coding-debt",
                snippet: "短摘要",
                engine: .tavily
            ),
            WebSearchHit(
                title: "Vibe Coding 三个月后维护成本翻倍，工程团队为何集体吐槽？",
                url: "https://blog.another.dev/vibe-coding-maintenance-debate",
                snippet: "多位工程师实测吐槽 AI 生成代码排错成本暴涨，评论区两极分化激烈争论。",
                engine: .brave
            ),
            WebSearchHit(
                title: "本地开源小模型能否替代 80% 云端 API 订阅费用？",
                url: "https://news.localai.io/open-weights-vs-cloud-api",
                snippet: "随着端侧推理加速，开发者开始算账对比本地开源模型与云端 API 的真实性价比。",
                engine: .tavily
            )
        ]

        let service = SocialHotTopicRadarService(
            searchExecutor: { _, _, _, _ in
                MultiSearchResponse(hits: mockHits, usedEngine: .tavily, didFallback: false)
            }
        )

        var cfg = WebSearchConfig.defaultConfig
        cfg.enabled = true
        cfg.engine = .tavily

        let snapshot = await service.scanHotTopics(
            track: .aiFrontier,
            webSearchConfig: cfg,
            searchAPIKeys: [.tavily: "tvly-test-key"],
            limit: 6
        )

        XCTAssertEqual(snapshot.origin, .liveMultiSearch)
        XCTAssertEqual(snapshot.usedSearchEngine, .tavily)
        XCTAssertFalse(snapshot.didSearchFallback)
        // 4 条命中经 URL 去重 + 中文标题二元组聚类后应合并为 2 个独立话题
        XCTAssertEqual(snapshot.topics.count, 2)
        XCTAssertTrue(snapshot.topics.allSatisfy { $0.angles.count == 4 })

        let vibeTopic = snapshot.topics.first { $0.title.contains("Vibe Coding") }
        XCTAssertNotNil(vibeTopic)
        XCTAssertEqual(vibeTopic?.sources.count, 2)
        XCTAssertGreaterThanOrEqual(vibeTopic?.controversyIndex ?? 0, 70)
    }

    // MARK: - 4. 无网 & 无配置时的 100% 零报错离线裂变兜底

    func testOfflineFallbackWithoutSearchOrLLMIsZeroErrorForAllTracksAndCustomKeyword() async {
        let failingService = SocialHotTopicRadarService(
            searchExecutor: { _, _, _, _ in throw LLMError.httpError(status: 503, body: "Offline") },
            llmExecutor: { _, _, _, _ in throw LLMError.httpError(status: 500, body: "Offline") }
        )

        // 1) 标准赛道离线兜底
        let aiSnapshot = await failingService.scanHotTopics(
            track: .productivityTools,
            webSearchConfig: .defaultConfig,
            searchAPIKeys: [:],
            providers: [],
            limit: 4
        )
        XCTAssertEqual(aiSnapshot.origin, .offlineFissionEngine)
        XCTAssertEqual(aiSnapshot.topics.count, 4)
        XCTAssertTrue(aiSnapshot.topics.allSatisfy { $0.angles.count == 4 && !$0.title.isEmpty })

        // 2) 自定义关键词离线裂变兜底
        let customSnapshot = await failingService.scanHotTopics(
            track: .customKeyword,
            customKeyword: "人形机器人量产",
            webSearchConfig: .defaultConfig,
            searchAPIKeys: [:],
            providers: [],
            limit: 4
        )
        XCTAssertEqual(customSnapshot.origin, .offlineFissionEngine)
        XCTAssertEqual(customSnapshot.topics.count, 4)
        XCTAssertTrue(customSnapshot.topics.allSatisfy { $0.title.contains("人形机器人量产") })
        XCTAssertTrue(customSnapshot.topics.allSatisfy { $0.customKeyword == "人形机器人量产" })
    }

    // MARK: - 5. 联网关闭但配置了已启用 LLM 时走 LLM 前沿推演兜底

    func testLLMSynthesisFallbackWhenSearchDisabled() async {
        let llmJSON = """
        ```json
        [
          {
            "title": "AI 手机溢价 1000 元，端侧推理到底是不是伪换机需求？",
            "summary": "厂商押注端侧 AI 卖点，但消费者更看重续航与拍照直出。",
            "controversyIndex": 89,
            "positivePercent": 30,
            "neutralPercent": 20,
            "negativePercent": 50,
            "tags": ["AI手机", "换机争议"]
          }
        ]
        ```
        """

        let service = SocialHotTopicRadarService(
            llmExecutor: { _, _, _, _ in llmJSON }
        )

        let provider = ProviderConfig(
            displayName: "Test Chair",
            kind: .openAICompatible,
            enabled: true,
            isChair: true
        )

        let snapshot = await service.scanHotTopics(
            track: .digitalHardware,
            webSearchConfig: .defaultConfig,
            searchAPIKeys: [:],
            providers: [provider],
            providerAPIKeyLoader: { id in id == provider.id ? "sk-test-valid" : nil },
            limit: 4
        )

        XCTAssertEqual(snapshot.origin, .llmSynthesis)
        XCTAssertEqual(snapshot.topics.count, 1)
        XCTAssertEqual(snapshot.topics.first?.controversyIndex, 89)
        XCTAssertEqual(snapshot.topics.first?.angles.count, 4)
        XCTAssertTrue(snapshot.statusMessage.contains("Test Chair"))
    }

    // MARK: - 6. 「四维爆款切入风暴」覆盖全部 4 类差异化提纲

    func testFourDimensionAngleStormFromOneLineIdeaCoversAllArchetypes() async {
        let service = SocialHotTopicRadarService()
        let brief = await service.brainstormFromOneLineIdea(
            "35 岁程序员转型一人公司做 AI 独立软件",
            track: .careerGrowth
        )

        XCTAssertEqual(brief.origin, .userIdeaStorm)
        XCTAssertEqual(brief.angles.count, 4)
        XCTAssertEqual(brief.angles.map(\.archetype), SocialAngleArchetype.allCases)

        for angle in brief.angles {
            XCTAssertFalse(angle.thesis.isEmpty)
            XCTAssertGreaterThanOrEqual(angle.outlinePoints.count, 3)
            XCTAssertFalse(angle.targetPlatforms.isEmpty)
            XCTAssertFalse(angle.titlePair.variantA.headline.isEmpty)
            XCTAssertFalse(angle.titlePair.variantB.headline.isEmpty)
            XCTAssertNotEqual(angle.titlePair.variantA.isRecommendedWinner, angle.titlePair.variantB.isRecommendedWinner)
        }
    }

    // MARK: - 7. 高点击率标题 A/B 竞技评分器区分度验证

    func testCTRHeadlineABCompetitorScoresAndSelectsStrongerHook() {
        let pair = SocialHeadlineABCompetitor.compete(
            headlineA: "别再瞎折腾 AI 笔记！90% 新手踩过的 5 个大坑（附避坑清单）",
            headlineB: "关于笔记软件的一点思考和个人观点",
            topicContext: "AI 笔记软件迁移与知识库效率",
            archetype: .pitfallChecklist
        )

        XCTAssertEqual(pair.winnerVariant, "A")
        XCTAssertTrue(pair.variantA.isRecommendedWinner)
        XCTAssertFalse(pair.variantB.isRecommendedWinner)
        XCTAssertGreaterThan(pair.variantA.ctrScore, pair.variantB.ctrScore)
        XCTAssertGreaterThanOrEqual(pair.scoreDelta, 15)
        XCTAssertTrue(pair.variantA.hookTags.contains("数字锚点"))
    }

    // MARK: - 8. 一键送入多模型议会深聊 Prompt 构建完整性

    func testCouncilLaunchPromptContainsTopicAngleOutlineAndWinningHeadline() async {
        let service = SocialHotTopicRadarService()
        let brief = await service.brainstormFromOneLineIdea("折叠屏作为主力办公机到底值不值得买", track: .digitalHardware)
        let benchmarkAngle = brief.angles.first { $0.archetype == .hardcoreBenchmark }
        XCTAssertNotNil(benchmarkAngle)

        let prompt = brief.buildCouncilLaunchPrompt(selectedAngle: benchmarkAngle)
        XCTAssertTrue(prompt.contains("社媒爆款选题议会深聊"))
        XCTAssertTrue(prompt.contains(brief.title))
        XCTAssertTrue(prompt.contains("硬核数据实测派"))
        XCTAssertTrue(prompt.contains(benchmarkAngle!.titlePair.winner.headline))
        XCTAssertTrue(prompt.contains("创作提纲"))
    }

    // MARK: - 9. 选题灵感库本地 JSON 持久化与重启重载

    func testBookmarkStoreLocalJSONPersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-social-radar-tests-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let jsonURL = tempDir.appendingPathComponent("social_topic_bookmarks.json")
        let store = SocialTopicBookmarkStore(fileURL: jsonURL)
        XCTAssertTrue(store.items.isEmpty)

        let topic1 = SocialHotTopicRadarService.attachDeterministicFourDimensionAngles(
            to: SocialTopicBrief(
                title: "买断制软件正在迎来反向复兴吗？",
                summary: "订阅制疲劳催生 BYOK + 一次买断新趋势。",
                track: .businessFinance,
                controversyIndex: 88,
                sentiment: SocialSentimentDistribution(positive: 44, neutral: 18, negative: 38)
            )
        )
        let topic2 = SocialHotTopicRadarService.attachDeterministicFourDimensionAngles(
            to: SocialTopicBrief(
                title: "AI 时代初级岗位减少，新人如何突围？",
                summary: "传统打杂晋升通道收窄，业务闭环能力成为新门槛。",
                track: .careerGrowth,
                controversyIndex: 92,
                sentiment: SocialSentimentDistribution(positive: 25, neutral: 20, negative: 55)
            )
        )

        XCTAssertTrue(store.toggle(topic1))
        store.bookmark(topic2)
        // 重复收藏同标题应去重而非产生重复项
        store.bookmark(topic1)
        XCTAssertEqual(store.items.count, 2)
        XCTAssertTrue(FileManager.default.fileExists(atPath: jsonURL.path))

        // 重新实例化第二个 Store 模拟冷启动读取本地 JSON
        let reloadedStore = SocialTopicBookmarkStore(fileURL: jsonURL)
        XCTAssertEqual(reloadedStore.items.count, 2)
        XCTAssertTrue(reloadedStore.contains(topic1))
        XCTAssertTrue(reloadedStore.contains(topic2))
        XCTAssertTrue(reloadedStore.items.allSatisfy { $0.isBookmarked })

        // 移除一条并验证持久化更新
        XCTAssertFalse(reloadedStore.toggle(topic2))
        let thirdReload = SocialTopicBookmarkStore(fileURL: jsonURL)
        XCTAssertEqual(thirdReload.items.count, 1)
        XCTAssertTrue(thirdReload.contains(topic1))
    }

    // MARK: - 10. 选题简报 Markdown 单篇与批量导出（含文件落盘）

    func testMarkdownBriefExportSingleAndBatchCollection() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-social-export-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let topic = SocialHotTopicRadarService.attachDeterministicFourDimensionAngles(
            to: SocialTopicBrief(
                title: "开源本地模型能否替代 80% 云端 API？",
                summary: "隐私合规与零边际 Token 成本让本地模型进入生产评估视野。",
                track: .aiFrontier,
                controversyIndex: 84,
                sentiment: SocialSentimentDistribution(positive: 50, neutral: 24, negative: 26),
                sources: [
                    SocialTopicSourceRef(title: "本地模型实测报告", url: "https://example.com/local-llm", engineName: "Exa")
                ],
                origin: .liveMultiSearch
            )
        )

        let singleMD = SocialTopicBriefExporter.renderMarkdownBrief(for: topic, selectedAngle: topic.topAngle)
        XCTAssertTrue(singleMD.contains("# \(topic.title)"))
        XCTAssertTrue(singleMD.contains("爆款潜力与舆论画像"))
        XCTAssertTrue(singleMD.contains("反常识破局派"))
        XCTAssertTrue(singleMD.contains("硬核数据实测派"))
        XCTAssertTrue(singleMD.contains("避坑实操清单派"))
        XCTAssertTrue(singleMD.contains("犀利预言思辨派"))
        XCTAssertTrue(singleMD.contains("本地模型实测报告"))
        XCTAssertTrue(singleMD.contains("多模型议会深聊指令"))

        let singleFileURL = try SocialTopicBriefExporter.exportMarkdownFile(
            for: topic,
            selectedAngle: topic.topAngle,
            to: tempDir
        )
        XCTAssertTrue(FileManager.default.fileExists(atPath: singleFileURL.path))
        let readBack = try String(contentsOf: singleFileURL, encoding: .utf8)
        XCTAssertEqual(readBack, singleMD)

        let batchFileURL = try SocialTopicBriefExporter.exportMarkdownCollectionFile([topic], to: tempDir)
        XCTAssertTrue(FileManager.default.fileExists(atPath: batchFileURL.path))
        let batchContent = try String(contentsOf: batchFileURL, encoding: .utf8)
        XCTAssertTrue(batchContent.contains("选题总览榜单"))
        XCTAssertTrue(batchContent.contains(topic.title))
    }

    // MARK: - 11. iPhone Duo 5.4" 外屏与 7.6" 内屏双栏折痕布局策略

    func testDuoPostureLayoutDecisionForOuterAndInnerScreens() {
        let outerContext = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.outerLogicalSize,
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            previewMode: .outer54,
            isMacOS: false
        )
        XCTAssertFalse(SocialHotTopicRadarLayout.usesDualPaneComparison(for: outerContext))
        XCTAssertEqual(SocialHotTopicRadarLayout.paneSpacing(for: outerContext), 0)

        let innerContext = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .inner76,
            isMacOS: false
        )
        XCTAssertTrue(SocialHotTopicRadarLayout.usesDualPaneComparison(for: innerContext))
        XCTAssertEqual(
            SocialHotTopicRadarLayout.paneSpacing(for: innerContext),
            iPhoneDuoSpec.innerHingeSafeGutter
        )
        XCTAssertGreaterThan(SocialHotTopicRadarLayout.leftPaneWidthRatio(for: innerContext), 0.35)
    }

    // MARK: - 12. 热点雷达视图初始化、回调接线与 URL 规范化边界

    func testViewInstantiationAndURLCanonicalizationEdgeCases() {
        let tempURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-radar-view-test-\(UUID().uuidString).json")
        defer { try? FileManager.default.removeItem(at: tempURL) }

        let store = SocialTopicBookmarkStore(fileURL: tempURL)
        var launchedPrompt: String?
        let seed = SocialHotTopicRadarService.generateOfflineFissionTopics(
            track: .aiFrontier,
            customKeyword: nil,
            limit: 2
        ).map { SocialHotTopicRadarService.attachDeterministicFourDimensionAngles(to: $0) }

        let view = SocialHotTopicRadarView(
            service: SocialHotTopicRadarService(),
            bookmarkStore: store,
            providers: [],
            webSearchConfig: .defaultConfig,
            initialTopics: seed,
            onLaunchInCouncil: { prompt in
                launchedPrompt = prompt
            }
        )

        XCTAssertNotNil(view.onLaunchInCouncil)
        view.onLaunchInCouncil?(seed[0].buildCouncilLaunchPrompt())
        XCTAssertTrue(launchedPrompt?.contains(seed[0].title) == true)

        // 验证 URL 规范化自动剥离 www / utm / fragment / 尾斜杠
        let u1 = SocialHotTopicRadarService.canonicalizeURL("HTTPS://WWW.Example.com/post/42/?utm_medium=social&id=7#comments")
        let u2 = SocialHotTopicRadarService.canonicalizeURL("https://example.com/post/42?id=7")
        XCTAssertEqual(u1, u2)
    }
}
