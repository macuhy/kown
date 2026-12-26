import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 方向 07（Creator Voice & 6-Platform Matrix）全套单元测试：
/// 1. 创作者语感指纹统计特征提取与 1～5 样本裁剪；
/// 2. 4 套预置 IP 风格库与本地存储持久化；
/// 3. 「去 AI 味（De-AI Humanizer）」AI 腔/翻译腔/大厂黑话/机械排比诊断与 0～100 自然度评分；
/// 4. 一键去 AI 味净化重写与自然度提分验证；
/// 5. 一稿六改并发矩阵（离线结构化兜底 + 真实流式 Mock LLM + 单平台微调重生成 + 异常回退）；
/// 6. 当前对话源文本一键提取与 SafeShare PII 脱敏复制；
/// 7. `.kownvoice` 语感包 JSON 脱敏导出、导入闭环与容错校验；
/// 8. Duo 双屏适配视图与 ViewModel 端到端闭环验证。
final class SocialVoiceAndMatrixTests: XCTestCase {

    // MARK: - 测试夹具

    private func makeTempStoreURL() -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-social-voice-tests-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("creator_voice_profiles.json")
    }

    private struct MockStreamingLLMExecutor: SocialRewriteLLMExecutor {
        let chunksByPlatform: [SocialPlatformChannel: [String]]
        let failingPlatforms: Set<SocialPlatformChannel>

        init(
            chunksByPlatform: [SocialPlatformChannel: [String]],
            failingPlatforms: Set<SocialPlatformChannel> = []
        ) {
            self.chunksByPlatform = chunksByPlatform
            self.failingPlatforms = failingPlatforms
        }

        func streamRewrite(
            systemPrompt: String,
            userPrompt: String,
            platform: SocialPlatformChannel
        ) -> AsyncThrowingStream<String, Error> {
            let shouldFail = failingPlatforms.contains(platform)
            let chunks = chunksByPlatform[platform] ?? []
            return AsyncThrowingStream { continuation in
                if shouldFail {
                    continuation.finish(throwing: LLMError.httpError(status: 503, body: "mock overloaded"))
                    return
                }
                for chunk in chunks {
                    continuation.yield(chunk)
                }
                continuation.finish()
            }
        }
    }

    // MARK: - 1. 语感指纹样本统计特征提取与 1~5 样本限制

    func testVoiceFingerprintExtractionMetricsAndSampleClamping() {
        let rawSamples = [
            "姐妹们，说实话这套 workflow 我亲测了两周✨\n\n每天省出 40 分钟，真香！🔥 你是不是也受够了重复改稿？",
            "亲测避坑提醒📌\n\n别盲目堆参数！先跑通自己的核心写作流程，再考虑工具升级✨",
            "说实话，大家最容易踩过的坑就是一上来写太长。拆成短段落，阅读呼吸感直接拉满💛",
            "姐妹们快去试试！评论区告诉我你的使用感受？✨",
            "亲测有效，冲就完了！🔥",
            "第六段应当被自动裁剪丢弃，不应计入统计样本数量。"
        ]

        let normalized = VoiceFingerprintExtractor.normalizedSamples(rawSamples)
        XCTAssertEqual(normalized.count, 5, "最多采纳 5 段代表作样本")

        let metrics = VoiceFingerprintExtractor.extract(from: rawSamples)
        XCTAssertEqual(metrics.sampleCount, 5)
        XCTAssertGreaterThan(metrics.totalCharacterCount, 80)
        XCTAssertGreaterThan(metrics.averageSentenceLength, 5)
        XCTAssertLessThan(metrics.averageSentenceLength, 25)
        XCTAssertGreaterThanOrEqual(metrics.paragraphBreathScore, 65)
        XCTAssertGreaterThan(metrics.exclamationRate, 0.2)
        XCTAssertGreaterThan(metrics.questionRate, 0.1)
        XCTAssertGreaterThan(metrics.emojiPerHundredChars, 1.5)
        XCTAssertTrue(metrics.emojiDensity == .moderate || metrics.emojiDensity == .expressive)
        XCTAssertTrue(metrics.favoriteEmojis.contains("✨"))
        XCTAssertTrue(metrics.catchphrases.contains("亲测") || metrics.catchphrases.contains("说实话"))
        XCTAssertEqual(metrics.dominantPerspective, .secondPersonDirect)
    }

    // MARK: - 2. 内置 4 套预置 IP 风格库与本地持久化仓库

    @MainActor
    func testBuiltInCreatorPresetsAndLocalStorePersistence() {
        XCTAssertEqual(CreatorVoiceProfile.builtInPresets.count, 4)
        let presetNames = CreatorVoiceProfile.builtInPresets.map(\.name)
        XCTAssertEqual(presetNames, ["犀利科技博主", "真诚种草主理人", "深度商业观察家", "幽默极客科普"])

        // 验证 4 套预设各自有鲜明的语感指纹分化
        XCTAssertEqual(CreatorVoiceProfile.deepBusinessAnalyst.metrics.emojiDensity, .none)
        XCTAssertNotEqual(CreatorVoiceProfile.sincereCurator.metrics.emojiDensity, .none)
        XCTAssertGreaterThan(CreatorVoiceProfile.wittyGeekExplainer.metrics.ellipsisOrDashRate, 0)
        XCTAssertGreaterThan(CreatorVoiceProfile.sharpTechBlogger.metrics.questionRate, 0)

        // 验证本地 JSON 持久化读写闭环
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store1 = CreatorVoiceProfileStore(storeURL: url)
        XCTAssertEqual(store1.profiles.count, 4)

        let custom = CreatorVoiceProfile.fromSamples(
            name: "毒舌前端架构师",
            icon: "🛠️",
            tagline: "只聊真实线上事故",
            samples: ["说白了，90% 的前端性能优化根本不需要重写框架！先把首屏 8MB 的图片压一压吧。"]
        )
        let saved = store1.add(custom)
        XCTAssertEqual(store1.profiles.count, 5)
        XCTAssertEqual(store1.selectedProfileID, saved.id)

        // 重载仓库确认持久化生效且不会重复注入预设
        let store2 = CreatorVoiceProfileStore(storeURL: url)
        XCTAssertEqual(store2.profiles.count, 5)
        XCTAssertTrue(store2.profiles.contains(where: { $0.id == saved.id && $0.name == "毒舌前端架构师" }))

        // 删除后可按需恢复内置预设
        store2.delete(id: CreatorVoiceProfile.sharpTechBlogger.id)
        XCTAssertEqual(store2.profiles.count, 4)
        store2.restoreBuiltInPresets()
        XCTAssertEqual(store2.profiles.count, 5)
    }

    // MARK: - 3. 去 AI 味诊断评分与 AI 腔/机械排比识别

    func testDeAIHumanizerDiagnosesClichesAndMechanicalParallelism() {
        let roboticText = """
        在当今时代，随着科技的飞速发展，人工智能正在深度赋能各行各业。
        值得注意的是，这不仅提升了整体效率，而且重构了业务的底层逻辑与抓手。
        一方面，企业需要拉通内部闭环；另一方面，团队也要持续关注执行颗粒度。
        首先，我们需要明确战略方向；其次，打造组合拳；最后，实现长期沉淀。
        总而言之，这一趋势至关重要，希望以上内容对您有所帮助！
        """

        let report = DeAIHumanizer.diagnose(roboticText, extraTabooPhrases: ["战略方向"])
        XCTAssertLessThan(report.naturalnessScore, 35, "浓重 AI 腔文本自然度应显著偏低")
        XCTAssertEqual(report.grade, .heavyRobotic)
        XCTAssertGreaterThan(report.mechanicalStructurePenalty, 0)
        XCTAssertTrue(report.hits.contains(where: { $0.matchedPhrase == "总而言之" }))
        XCTAssertTrue(report.hits.contains(where: { $0.matchedPhrase == "值得注意的是" }))
        XCTAssertTrue(report.hits.contains(where: { $0.matchedPhrase == "在当今时代" }))
        XCTAssertTrue(report.hits.contains(where: { $0.matchedPhrase == "赋能" }))
        XCTAssertTrue(report.hits.contains(where: { $0.matchedPhrase == "抓手" }))
        XCTAssertTrue(report.hits.contains(where: { $0.category == .mechanicalParallelism }))
        XCTAssertTrue(report.hits.contains(where: { $0.category == .customTaboo && $0.matchedPhrase == "战略方向" }))
        XCTAssertFalse(report.actionableTips.isEmpty)

        // 对照组：真实人类口语表达应拿到高分
        let authenticHumanText = """
        上周我帮一家 15 人的小团队改了客服流程，最意外的收获不是省钱，而是回复速度快了三倍。
        以前他们把所有问题都堆在一个大群里，谁有空谁回，结果客户问一句等半天。
        后来我们只做了一个笨办法：把最常见的 20 个售后问题整理成快捷模板，复杂问题直接转专人跟进。
        """
        let humanReport = DeAIHumanizer.diagnose(authenticHumanText)
        XCTAssertGreaterThanOrEqual(humanReport.naturalnessScore, 90)
        XCTAssertEqual(humanReport.grade, .nativeHuman)
    }

    // MARK: - 4. 一键去 AI 味净化重写验证

    func testDeAIHumanizerOneClickPurificationImprovesScore() {
        let dirtyText = """
        在当今时代，值得注意的是，这套工具不仅能赋能内容团队，而且能成为增长抓手。
        总而言之，这套闭环至关重要，希望以上内容对您有所帮助！
        """

        let result = DeAIHumanizer.humanize(
            dirtyText,
            profile: .sharpTechBlogger,
            options: .aggressive
        )

        XCTAssertGreaterThan(result.scoreDelta, 35, "一键净化后自然度应显著跃升")
        XCTAssertGreaterThanOrEqual(result.afterReport.naturalnessScore, 80)
        XCTAssertFalse(result.humanizedText.contains("总而言之"))
        XCTAssertFalse(result.humanizedText.contains("值得注意的是"))
        XCTAssertFalse(result.humanizedText.contains("在当今时代"))
        XCTAssertFalse(result.humanizedText.contains("赋能"))
        XCTAssertFalse(result.humanizedText.contains("抓手"))
        XCTAssertFalse(result.humanizedText.contains("希望以上内容对您有所帮助"))
        XCTAssertFalse(result.appliedRewrites.isEmpty)
    }

    // MARK: - 5. 一稿六改并发矩阵（离线高质量结构化兜底）

    func testConcurrentSixPlatformMatrixFallbackGeneration() async {
        let source = """
        在当今时代，值得注意的是，很多独立开发者不仅忽视了分发渠道，而且把 90% 的时间花在打磨没人看见的功能上。
        真正跑出来的产品，往往在第一周就先发 10 条真实体验复盘，直接听用户吐槽再迭代。
        总而言之，先做小步验证，再谈规模扩张。
        """

        let rewriter = SocialCrossPlatformRewriter(fallbackChunkDelayNanoseconds: 0)
        let drafts = await rewriter.rewriteAllPlatforms(
            sourceText: source,
            profile: .sharpTechBlogger,
            deAIOptions: .balanced,
            executor: nil
        )

        XCTAssertEqual(drafts.count, 6, "应并发产出全部 6 大社媒平台成稿")
        for platform in SocialPlatformChannel.allCases {
            let draft = try! XCTUnwrap(drafts[platform])
            XCTAssertFalse(draft.title.isEmpty)
            XCTAssertFalse(draft.body.isEmpty)
            XCTAssertFalse(draft.usedLLMEngine)
            XCTAssertGreaterThanOrEqual(draft.naturalnessReport.naturalnessScore, 80, "\(platform.displayName) 兜底成稿自然度应达标")
            XCTAssertFalse(draft.fullShareableText.contains("总而言之"))
            XCTAssertFalse(draft.fullShareableText.contains("值得注意的是"))
        }

        // 校验各平台原生体裁差异化特征
        XCTAssertTrue(drafts[.xThread]!.title.contains("1/"))
        XCTAssertTrue(drafts[.bilibiliScript]!.title.contains("[00:00"))
        XCTAssertTrue(drafts[.wechatOfficial]!.body.contains("## "))
        XCTAssertTrue(drafts[.wechatOfficial]!.body.contains("> "))
        XCTAssertTrue(drafts[.linkedIn]!.body.contains("• "))
        XCTAssertFalse(drafts[.xiaohongshu]!.hashtags.isEmpty)
    }

    // MARK: - 6. 并发流式 Mock LLM 与自动后净化保护

    func testConcurrentSixPlatformMatrixStreamingWithMockLLMExecutor() async {
        let mockChunks: [SocialPlatformChannel: [String]] = [
            .xiaohongshu: ["姐妹们，这波 AI 工作流真香✨\n", "亲测每天省下 1 小时，评论区扣 1 发模板 #效率工具"],
            .xThread: ["1/3 说白了，AI 提效靠的不是买一堆订阅。\n", "2/3 把重复动作固化成模板才是王道。\n3/3 省下来的时间去见真实用户。"],
            .zhihu: ["先给结论：工具只是杠杆。\n", "值得注意的是，这套方案不仅赋能个人，而且打造了抓手，总而言之至关重要。"],
            .wechatOfficial: ["深度复盘｜效率工具的真实边界\n", "## 01 回到真实需求\n少装工具，多交付作品。"],
            .linkedIn: ["3 lessons from shipping AI workflows\n", "• Focus on real bottlenecks\n• Measure weekly time saved\n#Productivity"],
            .bilibiliScript: ["[00:00 黄金3秒 Hook] 别再收藏吃灰了！\n", "[切屏幕] 今天直接拆解我每天真正在用的 3 个工作流，记得三连！"]
        ]
        let mock = MockStreamingLLMExecutor(chunksByPlatform: mockChunks)
        let rewriter = SocialCrossPlatformRewriter(fallbackChunkDelayNanoseconds: 0)

        actor StreamCounter {
            var updatesByPlatform: [SocialPlatformChannel: Int] = [:]
            func record(_ platform: SocialPlatformChannel) {
                updatesByPlatform[platform, default: 0] += 1
            }
            func snapshot() -> [SocialPlatformChannel: Int] { updatesByPlatform }
        }
        let counter = StreamCounter()

        let drafts = await rewriter.rewriteAllPlatforms(
            sourceText: "如何搭建真正高频使用的个人 AI 工作流。",
            profile: .wittyGeekExplainer,
            executor: mock
        ) { update in
            await counter.record(update.platform)
        }

        XCTAssertEqual(drafts.count, 6)
        let counts = await counter.snapshot()
        for platform in SocialPlatformChannel.allCases {
            XCTAssertGreaterThanOrEqual(counts[platform, default: 0], 2, "\(platform.shortName) 应收到流式增量与完成事件")
            XCTAssertTrue(drafts[platform]!.usedLLMEngine)
        }

        // 知乎 Mock 输出故意混入了 AI 腔，验证引擎自动追加了规则净化
        let zhihuDraft = try! XCTUnwrap(drafts[.zhihu])
        XCTAssertFalse(zhihuDraft.fullShareableText.contains("总而言之"))
        XCTAssertFalse(zhihuDraft.fullShareableText.contains("赋能"))
        XCTAssertGreaterThanOrEqual(zhihuDraft.naturalnessReport.naturalnessScore, 75)
    }

    // MARK: - 7. 单平台微调重生成 & 模型报错无缝兜底

    func testSinglePlatformCustomTweakRegenerationAndFallbackOnLLMError() async {
        let failingMock = MockStreamingLLMExecutor(
            chunksByPlatform: [:],
            failingPlatforms: [.xThread]
        )
        let rewriter = SocialCrossPlatformRewriter(fallbackChunkDelayNanoseconds: 0)

        let draft = await rewriter.rewriteSinglePlatform(
            sourceText: "多模型并发对比能快速暴露单个模型的盲区与幻觉，把决策风险降到最低。",
            platform: .xThread,
            profile: .sharpTechBlogger,
            customTweak: "更犀利反转开头",
            executor: failingMock
        )

        XCTAssertEqual(draft.platform, .xThread)
        XCTAssertFalse(draft.usedLLMEngine, "LLM 失败时应无缝回退离线结构化引擎")
        XCTAssertEqual(draft.customTweakNote, "更犀利反转开头")
        XCTAssertTrue(draft.title.contains("反常识结论"))
        XCTAssertTrue(draft.body.contains("更犀利反转开头"))
    }

    // MARK: - 8. 当前对话提取源文本与 SafeShare 脱敏复制

    func testExtractLatestSourceTextFromConversationAndSafeShareCopy() {
        let pid = UUID().uuidString
        let turn1 = Turn(
            prompt: "第一轮提问",
            systemPrompt: "",
            responses: [pid: "旧回答"],
            providerSnapshot: [pid: ProviderConfig(displayName: "Claude", kind: .anthropic)],
            panelOrder: [pid]
        )
        let turn2 = Turn(
            prompt: "第二轮提问",
            systemPrompt: "",
            responses: [pid: "单模型回答"],
            chairSummary: "主席收敛结论：优先用本地规则校验，再异步调用云端模型。",
            providerSnapshot: [pid: ProviderConfig(displayName: "Claude", kind: .anthropic)],
            panelOrder: [pid]
        )
        let conv = Conversation(title: "社媒工作流讨论", mode: .council, turns: [turn1, turn2])

        let extracted = SocialCrossPlatformRewriter.extractLatestSourceText(from: conv)
        XCTAssertEqual(extracted, "主席收敛结论：优先用本地规则校验，再异步调用云端模型。")

        // 验证 SafeShare 脱敏复制拦截手机号、邮箱与 API Key
        let sensitiveDraft = PlatformRewriteDraft(
            platform: .xiaohongshu,
            title: "内测招募",
            body: "联系我手机号 13812345678 或发邮件到 creator@example.com，测试密钥 sk-ant-api03-secret1234567890abcdef。",
            hashtags: ["#内测"],
            naturalnessReport: .empty,
            usedLLMEngine: false
        )

        let sanitized = SocialCrossPlatformRewriter.safeShareCopyPayload(for: sensitiveDraft, sanitizePII: true)
        XCTAssertTrue(sanitized.report.hasSensitiveContent)
        XCTAssertFalse(sanitized.text.contains("13812345678"))
        XCTAssertFalse(sanitized.text.contains("creator@example.com"))
        XCTAssertFalse(sanitized.text.contains("sk-ant-api03-secret1234567890abcdef"))

        let rawCopy = SocialCrossPlatformRewriter.safeShareCopyPayload(for: sensitiveDraft, sanitizePII: false)
        XCTAssertFalse(rawCopy.report.sanitizationEnabled)
        XCTAssertTrue(rawCopy.text.contains("13812345678"))
    }

    // MARK: - 9. .kownvoice 语感包 JSON 脱敏导出与导入闭环

    func testKownVoicePackageExportImportRoundTripAndSanitization() throws {
        let original = CreatorVoiceProfile.fromSamples(
            name: "独立出海博主",
            icon: "🌊",
            tagline: "只讲真实营收与踩坑",
            personaSummary: "合作请联系 founder@indie.dev 或 13900008888，测试 token sk-proj-abcdef1234567890abcdef。",
            samples: [
                "说白了，独立出海第一关不是写代码，而是收款与冷启动！联系邮箱 founder@indie.dev 随时交流。"
            ],
            customCatchphrases: ["说白了", "第一关"],
            avoidPhrases: ["赋能", "抓手"],
            toneTags: ["出海", "独立开发"]
        )

        let (jsonString, report) = try original.exportKownVoiceJSONString(sanitization: .safeDefault)
        XCTAssertTrue(report.hasSensitiveContent, "导出 .kownvoice 时应自动脱敏 PII 与密钥")
        XCTAssertFalse(jsonString.contains("founder@indie.dev"))
        XCTAssertFalse(jsonString.contains("13900008888"))
        XCTAssertFalse(jsonString.contains("sk-proj-abcdef1234567890abcdef"))
        XCTAssertTrue(jsonString.contains("\"schemaVersion\" : 1"))

        let imported = try CreatorVoiceProfile.importKownVoiceJSONString(jsonString)
        XCTAssertNotEqual(imported.id, original.id, "导入时必须分配全新本地 UUID")
        XCTAssertFalse(imported.isBuiltInPreset)
        XCTAssertEqual(imported.name, "独立出海博主")
        XCTAssertEqual(imported.icon, "🌊")
        XCTAssertEqual(imported.customCatchphrases, ["说白了", "第一关"])
        XCTAssertEqual(imported.avoidPhrases, ["赋能", "抓手"])
        XCTAssertEqual(imported.samples.count, 1)
        XCTAssertGreaterThan(imported.metrics.totalCharacterCount, 10)
    }

    // MARK: - 10. .kownvoice 容错校验与缺省 metrics 自动重建

    func testKownVoicePackageErrorHandlingAndMinimalJSONCompatibility() throws {
        XCTAssertThrowsError(try CreatorVoiceProfile.importKownVoiceJSONString("{not valid json")) { err in
            XCTAssertEqual(err as? KownVoicePackageError, .invalidData)
        }

        let emptyNameJSON = """
        { "schemaVersion": 1, "name": "   ", "samples": ["测试文本"] }
        """
        XCTAssertThrowsError(try CreatorVoiceProfile.importKownVoiceJSONString(emptyNameJSON)) { err in
            XCTAssertEqual(err as? KownVoicePackageError, .emptyName)
        }

        let futureVersionJSON = """
        { "schemaVersion": 99, "name": "未来语感", "samples": ["测试文本"] }
        """
        XCTAssertThrowsError(try CreatorVoiceProfile.importKownVoiceJSONString(futureVersionJSON)) { err in
            XCTAssertEqual(err as? KownVoicePackageError, .unsupportedSchemaVersion(99))
        }

        // 极简 JSON（不含 metrics 与 exportedAt）应自动补算语感指纹
        let minimalJSON = """
        {
          "name": "极简手工配置",
          "samples": ["讲真，写短句就是爽！你也试试看？🔥"]
        }
        """
        let imported = try CreatorVoiceProfile.importKownVoiceJSONString(minimalJSON)
        XCTAssertEqual(imported.name, "极简手工配置")
        XCTAssertEqual(imported.metrics.sampleCount, 1)
        XCTAssertTrue(imported.metrics.favoriteEmojis.contains("🔥"))
        XCTAssertTrue(imported.metrics.catchphrases.contains("讲真"))
    }

    // MARK: - 11. ViewModel 端到端交互闭环

    @MainActor
    func testMatrixViewModelEndToEndWorkflow() async throws {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }

        let store = CreatorVoiceProfileStore(storeURL: url)
        let vm = CreatorVoiceMatrixViewModel(
            store: store,
            rewriter: SocialCrossPlatformRewriter(fallbackChunkDelayNanoseconds: 0),
            initialSourceText: ""
        )

        let pid = UUID().uuidString
        let conv = Conversation(
            title: "AI 写作探讨",
            mode: .direct,
            turns: [
                Turn(
                    prompt: "如何写好社媒长文",
                    systemPrompt: "",
                    responses: [pid: "在当今时代，值得注意的是，好内容不仅要赋能读者，而且要抓手清晰。总而言之至关重要。"],
                    providerSnapshot: [pid: ProviderConfig(displayName: "OpenAI", kind: .openAICompatible)],
                    panelOrder: [pid]
                )
            ]
        )

        XCTAssertTrue(vm.loadFromConversation(conv))
        let beforeScore = vm.sourceDiagnosis.naturalnessScore
        XCTAssertLessThan(beforeScore, 60)

        // 一键净化原文
        vm.humanizeSourceInPlace()
        XCTAssertGreaterThan(vm.sourceDiagnosis.naturalnessScore, beforeScore)

        // 训练营克隆新语感并导出/导入 .kownvoice
        vm.draftProfileName = "我的测试 IP"
        vm.draftSamples = ["说白了，写东西先讲人话！别端着，大家一眼就能看出来。"]
        let created = try XCTUnwrap(vm.saveCustomProfileFromTrainer())
        XCTAssertEqual(vm.selectedProfile.id, created.id)

        let exportedJSON = try XCTUnwrap(vm.exportSelectedProfileAsKownVoiceJSON())
        let reimported = try XCTUnwrap(vm.importKownVoiceFromText(exportedJSON))
        XCTAssertEqual(reimported.name, "我的测试 IP")
        XCTAssertNotEqual(reimported.id, created.id)
    }

    // MARK: - 12. Duo 三种屏幕形态视图构造验证

    @MainActor
    func testCreatorVoiceMatrixViewInstantiationAcrossDuoPostures() {
        let url = makeTempStoreURL()
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let store = CreatorVoiceProfileStore(storeURL: url)

        let configs: [(CGSize, DuoPreviewMode, Bool, DuoDisplayPosture)] = [
            (iPhoneDuoSpec.outerLogicalSize, .outer54, false, .outerCompact),
            (iPhoneDuoSpec.innerLogicalLandscapeSize, .inner76, false, .innerUnfolded),
            (CGSize(width: 1280, height: 820), .auto, true, .desktopWide)
        ]

        for (size, mode, isMac, expectedPosture) in configs {
            let ctx = iPhoneDuoLayoutContext.resolve(
                containerSize: size,
                horizontalSizeClass: nil,
                verticalSizeClass: nil,
                previewMode: mode,
                isMacOS: isMac
            )
            XCTAssertEqual(ctx.posture, expectedPosture)
            let view = CreatorVoiceMatrixView(
                currentConversation: nil,
                availableProviders: [],
                initialSourceText: "测试 Duo 多形态布局渲染与浅层类型擦除视图构造。",
                store: store
            )
            .duoLayoutContext(ctx)
            XCTAssertNotNil(view)
        }
    }
}
