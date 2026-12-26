import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 覆盖方向 02（X Thread / Threads / 微博 / 即刻裂变拆楼工坊）全链路核心能力：
/// - X 加权字符精准计量（CJK=2 / ASCII=1 / Emoji=2 / URL 固定 23）与跨平台规格；
/// - 语义无损拆楼（句末/段落/代码块/URL 完整保护、跨位数编号重算）；
/// - 首推 Hook 0–100 评分、3 套备选钩子与尾楼 TL;DR 互动引导；
/// - 多模型议会/对比「4 个 AI 吵起来了」病毒式模板与流式 LLM 润色精简；
/// - 超限一键拆楼/瘦身、SafeShare 脱敏、X 发推深链与 3× 高清串推长图渲染。
final class SocialThreadSplitterTests: XCTestCase {

    // MARK: - 1. X 加权字符精准计量与平台规格

    func testXWeightedCharacterMeteringCJKASCIIEmojiAndFixedURL() {
        // 汉字 "你好" = 4 权重，空格 = 1，ASCII "AI" = 2，Emoji "🔥" = 2 -> 9 权重
        let mix = SocialThreadCharacterMeter.measureBody("你好 AI🔥", platform: .x)
        XCTAssertEqual(mix.weightedLength, 9)
        XCTAssertEqual(mix.cjkCount, 2)
        XCTAssertEqual(mix.asciiCount, 3) // ' ', 'A', 'I'
        XCTAssertEqual(mix.emojiCount, 1)
        XCTAssertEqual(mix.maxAllowed, 280)

        // 无论 URL 极短还是超长，在 X 平台均严格按固定 23 权重计费，且不吞末尾中文句号
        let shortURL = SocialThreadCharacterMeter.measureBody(
            "看这里 https://x.com。",
            platform: .x
        )
        let longURL = SocialThreadCharacterMeter.measureBody(
            "看这里 https://example.com/articles/2026/12/very-long-url-slug-with-query?utm_source=kown&ref=thread_studio。",
            platform: .x
        )
        // "看这里" (6) + " " (1) + URL (23) + "。" (2) = 32
        XCTAssertEqual(shortURL.weightedLength, 32)
        XCTAssertEqual(longURL.weightedLength, 32)
        XCTAssertEqual(shortURL.urlCount, 1)
        XCTAssertEqual(longURL.urlCount, 1)

        // Threads(500) / 微博(140) / 即刻(300) 使用标准字数上限
        XCTAssertEqual(SocialThreadPlatform.threads.maxCharacterLimit, 500)
        XCTAssertEqual(SocialThreadPlatform.weibo.maxCharacterLimit, 140)
        XCTAssertEqual(SocialThreadPlatform.jike.maxCharacterLimit, 300)
        let weiboMeter = SocialThreadCharacterMeter.measureBody("你好AI", platform: .weibo)
        XCTAssertEqual(weiboMeter.weightedLength, 4)
    }

    // MARK: - 2. 多种楼层编号后缀与精确权重扣减

    func testNumberingStylesAndReservedBudgetAccounting() {
        XCTAssertEqual(SocialThreadNumberingStyle.slashTotal.appendedSuffix(index: 1, total: 5), " 1/5")
        XCTAssertEqual(SocialThreadNumberingStyle.spoolSlash.appendedSuffix(index: 1, total: 5), " 🧵 1/")
        XCTAssertEqual(SocialThreadNumberingStyle.spoolSlash.appendedSuffix(index: 2, total: 5), " 2/")
        XCTAssertEqual(SocialThreadNumberingStyle.bracketed.appendedSuffix(index: 3, total: 5), " [3/5]")
        XCTAssertEqual(SocialThreadNumberingStyle.none.appendedSuffix(index: 1, total: 5), "")

        // X 平台下 " 🧵 1/" = 空格(1) + 🧵(2) + 空格(1) + 1(1) + /(1) = 6 权重
        let spoolWeight = SocialThreadNumberingStyle.spoolSlash.reservedWeight(index: 1, total: 5, platform: .x)
        XCTAssertEqual(spoolWeight, 6)

        // 计量单楼时正确叠加后缀权重，恰好踩线 280 合规、再加 1 个 ASCII 超限
        let exactBody = String(repeating: "a", count: 274)
        let okMeter = SocialThreadCharacterMeter.measure(
            body: exactBody,
            platform: .x,
            index: 1,
            total: 5,
            numbering: .spoolSlash
        )
        XCTAssertEqual(okMeter.weightedLength, 280)
        XCTAssertFalse(okMeter.isOverLimit)

        let overMeter = SocialThreadCharacterMeter.measure(
            body: exactBody + "b",
            platform: .x,
            index: 1,
            total: 5,
            numbering: .spoolSlash
        )
        XCTAssertEqual(overMeter.weightedLength, 281)
        XCTAssertTrue(overMeter.isOverLimit)
        XCTAssertEqual(overMeter.overflowAmount, 1)
    }

    // MARK: - 3. 语义无损拆楼：不劈裂句子与 URL

    func testSemanticLosslessSplittingPreservesSentencesAndURLs() {
        let url1 = "https://github.com/kown-ai/thread-studio/releases/tag/v0.38.2"
        let url2 = "https://developer.apple.com/documentation/swiftui/imagerenderer"
        let longText = """
        很多团队做多模型对比时，把 4 个 AI 的长回答直接截图丢进社交平台，结果字体小到根本没人点开。真正高转化的做法，是把复杂思考拆成节奏明快的串推。

        第一步是精准计算 X 的加权字符预算，千万不要把中文当成 1 个字符算。详细工具架构可以参考 \(url1)，里面整理了完整的跨端协议与测试基线。

        第二步是在句号与段落边界自然断楼，避免一句话被生硬拦腰截断。对于图形导出链路，我们采用原生 ImageRenderer 高清渲染方案，见官方文档 \(url2)，实测 3 倍图清晰度远超截图。

        第三步是给首推装上强钩子，用数字对比和反常识观点先抓住读者注意力，再在尾楼抛出互动提问撬动评论区转发。
        """

        let draft = SocialThreadSplitterService.split(
            text: longText,
            title: "多模型串推实战指南",
            platform: .x,
            numberingStyle: .slashTotal,
            includeClosingCTA: true
        )

        XCTAssertGreaterThanOrEqual(draft.posts.count, 3)
        XCTAssertFalse(draft.hasOverLimitPosts, "拆楼后任意楼层均不得超出 X 280 权重上限")

        // 两个完整 URL 必须原样保留，绝不被劈裂
        let allBodies = draft.posts.map(\.body)
        XCTAssertTrue(allBodies.contains { $0.contains(url1) }, "URL 1 必须完整保留在单楼内")
        XCTAssertTrue(allBodies.contains { $0.contains(url2) }, "URL 2 必须完整保留在单楼内")

        // 尾楼应为 TL;DR 互动引导
        XCTAssertEqual(draft.posts.first?.role, .hook)
        XCTAssertEqual(draft.posts.last?.role, .closingCTA)
    }

    // MARK: - 4. Markdown 围栏代码块保护

    func testSemanticSplittingProtectsMarkdownCodeFences() {
        let codeBlock = """
        ```swift
        let meter = SocialThreadCharacterMeter.measureBody("Hello 世界", platform: .x)
        print(meter.weightedLength)
        ```
        """
        let input = """
        这是一段前置说明，用来介绍我们在 Kown 中如何一行代码完成 X 平台加权字数统计，避免中文和链接计算失真导致发布失败。

        \(codeBlock)

        代码之后还有一段总结，确保围栏代码块作为独立语义块被完整包裹，不会把开闭合反引号拆散到两个不同楼层里。
        """

        let draft = SocialThreadSplitterService.split(
            text: input,
            platform: .x,
            numberingStyle: .slashTotal,
            includeClosingCTA: false
        )

        XCTAssertFalse(draft.hasOverLimitPosts)
        XCTAssertTrue(
            draft.posts.contains { $0.body.contains("```swift") && $0.body.contains("print(meter.weightedLength)") && $0.body.hasSuffix("```") },
            "可单楼容纳的代码块应完整保留在同一楼内"
        )
    }

    // MARK: - 5. 跨两位数楼层（9→10+ 楼）后缀预算自动收敛

    func testMultiDigitNumberingBoundaryRebudgetsWithoutOverflow() {
        let paragraphs = (1...24).map { idx in
            "第 \(idx) 条实测结论：我们在多模型并发对比中发现，把长文按语义切分为节奏均匀的短楼层，能够把完读率提升约 \(idx * 3)% 且评论互动翻倍。"
        }
        let longArticle = paragraphs.joined(separator: "\n\n")

        let draft = SocialThreadSplitterService.split(
            text: longArticle,
            platform: .weibo, // 140 字上限，必然拆出 10+ 楼
            numberingStyle: .bracketed,
            includeClosingCTA: false
        )

        XCTAssertGreaterThanOrEqual(draft.posts.count, 10)
        XCTAssertFalse(draft.hasOverLimitPosts, "跨 10 楼后 [10/N] 后缀变宽也必须 0 超限")
        for idx in draft.posts.indices {
            XCTAssertFalse(draft.meter(at: idx).isOverLimit, "第 \(idx + 1) 楼超限")
        }
    }

    // MARK: - 6. 首推 Hook 0–100 评分器与 3 套备选钩子

    func testHookViralityScorerAndThreeAlternativeHookCandidates() {
        let viralHook = "🔥 反常识！我把同一个架构难题丢给 4 个 AI 对比，结果 3 家反对 vs 1 家力挺，真相出乎所有人意料👇"
        let blandHook = "今天记录一下关于架构选择的一些日常想法。"

        let viralScore = SocialThreadSplitterService.evaluateHook(viralHook)
        let blandScore = SocialThreadSplitterService.evaluateHook(blandHook)

        XCTAssertGreaterThanOrEqual(viralScore.score, 75)
        XCTAssertTrue(viralScore.grade == .viral || viralScore.grade == .strong)
        XCTAssertGreaterThan(viralScore.suspenseScore, 0)
        XCTAssertGreaterThan(viralScore.numericContrastScore, 0)
        XCTAssertGreaterThan(viralScore.counterIntuitiveScore, 0)

        XCTAssertLessThan(blandScore.score, 50)
        XCTAssertEqual(blandScore.grade, .needsHook)
        XCTAssertFalse(blandScore.suggestions.isEmpty)

        // 3 套备选 Hook（悬念 / 数字对比 / 反常识）均合规且覆盖全部 3 种风格
        let candidates = SocialThreadSplitterService.generateHookCandidates(
            from: "创业初期该选单体架构还是微服务？实测对比交付速度与维护成本。",
            topic: "单体架构 vs 微服务",
            platform: .x,
            numberingStyle: .spoolSlash
        )
        XCTAssertEqual(candidates.count, 3)
        XCTAssertEqual(
            Set(candidates.map(\.style)),
            Set([.suspense, .numericContrast, .counterIntuitive])
        )
        for candidate in candidates {
            let meter = SocialThreadCharacterMeter.measure(
                body: candidate.text,
                platform: .x,
                index: 1,
                total: 5,
                numbering: .spoolSlash
            )
            XCTAssertFalse(meter.isOverLimit, "备选钩子 \(candidate.style.title) 不应超出 X 限制")
            XCTAssertGreaterThanOrEqual(candidate.analysis.score, 50)
        }
    }

    // MARK: - 7. 多模型议会 / 对比「4 个 AI 吵起来了」病毒式模板

    func testMultiModelFourAIDebateViralTemplateFromDictionaryAndTurn() {
        let responses: [String: String] = [
            "GPT-4o": "不能吃。常温放一整晚，蜡样芽孢杆菌产生的耐热毒素连重新蒸煮都破坏不了。",
            "Claude": "不建议冒险。炒饭综合征最容易在室温超过 2 小时的熟米饭上发生，直接倒掉最稳妥。",
            "Gemini": "不能，即使闻起来没有酸味，也无法排除细菌毒素已经超标的风险。",
            "DeepSeek": "可以视情况处理，如果室温偏低且彻底高温复热透，实际风险并没有想象中那么绝对。"
        ]
        let order = ["GPT-4o", "Claude", "Gemini", "DeepSeek"]
        let chair = "多数模型认为食品安全底线不可赌，隔夜常温米饭建议直接丢弃，不要依赖复热。"

        let draft = SocialThreadSplitterService.buildMultiModelDebateThread(
            prompt: "米饭在台面放了一整晚，还能吃吗？",
            responses: responses,
            chairSummary: chair,
            modelOrder: order,
            platform: .x,
            numberingStyle: .slashTotal
        )

        // 1 首推 Hook + 4 AI 观点楼层 + 1 尾楼主席裁决与投票 = 6 楼
        XCTAssertEqual(draft.posts.count, 6)
        XCTAssertEqual(draft.posts[0].role, .hook)
        XCTAssertTrue(draft.posts[0].body.contains("4 个 AI 吵起来了"))
        XCTAssertEqual(draft.posts[1...4].map(\.role), [.aiStance, .aiStance, .aiStance, .aiStance])
        XCTAssertEqual(draft.posts[1...4].compactMap(\.speakerLabel), order)
        XCTAssertEqual(draft.posts[5].role, .closingCTA)
        XCTAssertTrue(draft.posts[5].body.contains("主席裁决"))
        XCTAssertTrue(draft.posts[5].body.contains("投票"))
        XCTAssertFalse(draft.hasOverLimitPosts, "4 AI 吵起来了模板每一楼都必须严格落入 X 280 权重内")
        XCTAssertGreaterThanOrEqual(draft.hookAnalysis?.score ?? 0, 70)

        // 验证直接从 Kown `Turn` 构建的便捷适配器
        let p1 = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let p2 = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let turn = Turn(
            prompt: "创业初期选单体还是微服务？",
            systemPrompt: "",
            responses: [
                p1.id.uuidString: "强烈推荐模块化单体，早期团队小、迭代快。",
                p2.id.uuidString: "不建议盲目上微服务，分布式事务会拖垮交付。"
            ],
            chairSummary: "早期优先模块化单体，待团队和流量突破瓶颈再按边界拆分。",
            providerSnapshot: [p1.id.uuidString: p1, p2.id.uuidString: p2],
            panelOrder: [p1.id.uuidString, p2.id.uuidString]
        )
        let fromTurn = SocialThreadSplitterService.buildMultiModelDebateThread(from: turn, platform: .jike)
        XCTAssertEqual(fromTurn.posts.count, 4) // Hook + 2 AI + Closing
        XCTAssertFalse(fromTurn.hasOverLimitPosts)
    }

    // MARK: - 8. 流式 LLM 润色精简（Mock LLMClient 端到端验证）

    func testStreamingLLMPolishCondensesOverLimitPost() async throws {
        struct MockPolishClient: LLMClient {
            func stream(
                prompt: String,
                options: ChatOptions,
                config: ProviderConfig,
                apiKey: String
            ) -> AsyncThrowingStream<LLMStreamChunk, Error> {
                AsyncThrowingStream { continuation in
                    continuation.yield(.reasoning("先识别核心观点与 URL，再压缩冗余形容词..."))
                    continuation.yield(.text("核心结论："))
                    continuation.yield(.text("4 个 AI 实测对比显示，把长回答按语义拆成短楼层，完读率翻倍！"))
                    continuation.yield(.text(" 详见 https://example.com/kown"))
                    continuation.finish()
                }
            }
        }

        let bloated = SocialThreadPost(
            role: .body,
            body: String(repeating: "这是一段非常冗长而且重复唠叨的测试正文，用于触发超限。", count: 10)
                + " 详见 https://example.com/kown"
        )
        let config = ProviderConfig(displayName: "Mock", kind: .openAICompatible, model: "mock-1", enabled: true)

        var snapshots: [String] = []
        let stream = SocialThreadSplitterService.streamPolishPost(
            bloated,
            platform: .x,
            numberingStyle: .slashTotal,
            index: 2,
            total: 5,
            mode: .condense,
            config: config,
            apiKey: "test-key",
            client: MockPolishClient()
        )
        for try await partial in stream {
            snapshots.append(partial)
        }

        XCTAssertEqual(snapshots.count, 3)
        XCTAssertFalse(snapshots.last?.contains("先识别核心观点") ?? true, "思考过程 reasoning 不应混入正文流")

        let polished = try await SocialThreadSplitterService.polishPost(
            bloated,
            platform: .x,
            numberingStyle: .slashTotal,
            index: 2,
            total: 5,
            mode: .condense,
            config: config,
            apiKey: "test-key",
            client: MockPolishClient()
        )
        XCTAssertTrue(polished.body.contains("https://example.com/kown"))
        XCTAssertFalse(
            polished.meter(platform: .x, index: 2, total: 5, numbering: .slashTotal).isOverLimit
        )
    }

    // MARK: - 9. 超字数一键拆楼与本地一键瘦身

    func testOverLimitOneClickSplitAndLocalCondense() {
        let url = "https://kown.app/docs/social-thread-spec"
        let oversized = SocialThreadPost(
            role: .body,
            body: "值得注意的是，我们在构建多平台短内容工作流时，发现很多创作者最痛苦的不是写不出长文，而是每次发 X 都要手动删字数。"
                + "需要注意的是，如果直接硬截断不仅会破坏阅读节奏，还经常把参考链接 \(url) 给劈成两半导致 404。"
                + "总而言之，把语义拆楼与本地瘦身做成一键动作，才能真正省下半小时排版时间。"
        )

        XCTAssertTrue(oversized.meter(platform: .x, index: 1, total: 3, numbering: .slashTotal).isOverLimit)

        // 一键拆楼
        let splitPieces = SocialThreadSplitterService.splitOverLimitPost(
            oversized,
            platform: .x,
            numberingStyle: .slashTotal,
            index: 1,
            total: 3
        )
        XCTAssertGreaterThanOrEqual(splitPieces.count, 2)
        let newTotal = 3 - 1 + splitPieces.count
        for (offset, piece) in splitPieces.enumerated() {
            XCTAssertFalse(
                piece.meter(platform: .x, index: 1 + offset, total: newTotal, numbering: .slashTotal).isOverLimit
            )
        }
        XCTAssertTrue(splitPieces.contains { $0.body.contains(url) })

        // 一键本地瘦身
        let slimmed = SocialThreadSplitterService.condensePostLocally(
            oversized,
            platform: .x,
            numberingStyle: .slashTotal,
            index: 1,
            total: 3
        )
        XCTAssertFalse(slimmed.meter(platform: .x, index: 1, total: 3, numbering: .slashTotal).isOverLimit)
    }

    // MARK: - 10. SafeShare 脱敏保护与整串带分隔符导出

    func testSafeShareRedactionAndFullThreadSeparatorExport() {
        var draft = SocialThreadDraft(
            title: "内测复盘",
            platform: .x,
            numberingStyle: .slashTotal,
            posts: [
                SocialThreadPost(
                    role: .hook,
                    body: "联系手机号 13812345678 或邮箱 alice@example.com，切记别把密钥 sk-proj-abcdef1234567890abcdef 发到推文里！"
                ),
                SocialThreadPost(
                    role: .body,
                    body: "第二楼展示正常的技术结论，方便整串带分隔符一键复制。"
                )
            ],
            sanitizePII: true
        )

        let exported = draft.exportPlainText()
        XCTAssertTrue(exported.report.hasSensitiveContent)
        XCTAssertFalse(exported.text.contains("13812345678"))
        XCTAssertFalse(exported.text.contains("alice@example.com"))
        XCTAssertFalse(exported.text.contains("sk-proj-abcdef1234567890abcdef"))
        XCTAssertTrue(exported.text.contains("---"), "整串导出应包含平台默认分隔符")
        XCTAssertTrue(exported.text.contains("1/2"))
        XCTAssertTrue(exported.text.contains("2/2"))

        // 关闭 SafeShare 后原样导出且原草稿未被篡改
        draft.sanitizePII = false
        let rawExported = draft.exportPlainText()
        XCTAssertFalse(rawExported.report.sanitizationEnabled)
        XCTAssertTrue(rawExported.text.contains("13812345678"))
    }

    // MARK: - 11. X 发推意图深链跳转与 3× 高清串推长图渲染

    @MainActor
    func testXIntentTweetDeepLinkAnd3xHDThreadLongImageRendering() throws {
        let draft = SocialThreadSplitterService.buildMultiModelDebateThread(
            prompt: "本地模型能不能替代云端大模型？",
            responses: [
                "GPT-4o": "短期不能完全替代，复杂推理仍依赖云端大模型。",
                "Claude": "不建议一刀切，隐私和离线场景本地模型不可替代。",
                "Gemini": "可以采用端云混合路由，简单任务本地跑省成本。",
                "DeepSeek": "能替代 70% 日常轻量任务，但需要配合量化和检索增强。"
            ],
            chairSummary: "端云混合才是 2026 最务实方案：日常走端侧，高难推理上云端。",
            modelOrder: ["GPT-4o", "Claude", "Gemini", "DeepSeek"],
            platform: .x,
            numberingStyle: .spoolSlash
        )

        // X 官方发推意图深链校验
        let intentURL = try XCTUnwrap(draft.xIntentTweetURL(forPostAt: 0))
        XCTAssertTrue(intentURL.absoluteString.hasPrefix("https://twitter.com/intent/tweet?text="))
        let components = try XCTUnwrap(URLComponents(url: intentURL, resolvingAgainstBaseURL: false))
        let decodedText = components.queryItems?.first(where: { $0.name == "text" })?.value
        XCTAssertEqual(decodedText, draft.resolvedForExport().draft.renderedPost(at: 0))

        // 3× 高清串推长图 PNG 渲染校验
        let rendered = try XCTUnwrap(SocialThreadImageRenderer.renderPNG(draft: draft))
        XCTAssertGreaterThan(rendered.pngData.count, 10_000)
        // PNG 魔数 89 50 4E 47
        XCTAssertEqual(Array(rendered.pngData.prefix(4)), [0x89, 0x50, 0x4E, 0x47])
        XCTAssertEqual(rendered.appliedScale, 3.0, accuracy: 0.01)
        // 画布宽 460 + 左右留白 44 = 504pt -> @3x = 1512px
        XCTAssertGreaterThanOrEqual(rendered.pixelWidth, 1300)
        XCTAssertGreaterThan(rendered.pixelHeight, rendered.pixelWidth)
    }
}
