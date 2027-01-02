import CoreGraphics
import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// Neon 5×5 Track 04 综合单元测试（覆盖 Round 1 → Round 5）：
/// - Round 1：社媒文本清洗（表格管道符/LaTeX/HTML注释/脚注）、多模型金句打分、双语去 AI 腔与热点雷达离线裂变
/// - Round 2：海报与轮播卡片版式防溢、CJK 标点避头尾、动态字号自适应、3× 批量导出缩放保护与九宫格长文总结图
/// - Round 3：公众号零 `<style>` 内联排版升级、短视频口播自然语流断句与提词器分段滚速引擎、声波字幕归一化与自动分段
/// - Round 4：10 大工坊一键入排期库自动预检、本地路径/JWT/Bearer/云密钥强化脱敏、工作台置顶与最近快捷访问持久化
/// - Round 5：无障碍标注与栈深静态红线守卫
@MainActor
final class NeonR5Track04SocialAndExportTests: XCTestCase {

    // MARK: - 夹具

    private func makeMultiModelTurn() -> Turn {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4.1", enabled: true)
        let pB = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let pC = ProviderConfig(displayName: "DeepSeek", kind: .openAICompatible, model: "deepseek-r1", enabled: true)
        let configs = [pA, pB, pC]
        let snapshot = Dictionary(uniqueKeysWithValues: configs.map { ($0.id.uuidString, $0) })
        let order = configs.map { $0.id.uuidString }

        return Turn(
            prompt: "独立开发者做 AI 产品，应该重模型参数还是重工作流闭环？",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: """
                好的，下面我将为你详细分析这个问题。
                <!-- hidden draft note -->
                **模型参数规模从来不是小团队的护城河，高频工作流里沉淀的私有上下文才是长期复利。**[^1]
                | 维度 | 参数路线 | 工作流路线 |
                | --- | --- | --- |
                | 成本 | $20 起步高算力 | 极低 |
                | 留存 | 容易被替换 | 强粘性 |
                """,
                pB.id.uuidString: """
                核心误区在于把一次性提示词当成产品，真正决定 30 天留存的是每天触发 5 次的轻量动作。
                计算公式 $E = mc^2$ 之外，转化率约为 $\\frac{a}{b} \\rightarrow 95\\%$。
                """,
                pC.id.uuidString: "反过来看，如果你的垂直领域存在极强推理门槛，底层强模型依然是不可跳过的基座。"
            ],
            chairSummary: "与其盲目追逐模型参数，不如先抓住每天触发的高频痛点，把私有上下文沉淀成不可替代的工作流。",
            providerSnapshot: snapshot,
            panelOrder: order,
            consensusAnalysis: ConsensusAnalysis(
                agreements: ["小团队应围绕高频场景沉淀私有上下文"],
                disagreements: ["垂直推理赛道是否仍需重押底层模型能力"],
                agreementScore: 76,
                disagreementPoints: [
                    ConsensusDisagreement(
                        point: "垂直推理场景下底层模型门槛的权重",
                        positions: [
                            ConsensusDisagreement.Position(model: "OpenAI", stance: "工作流优先"),
                            ConsensusDisagreement.Position(model: "DeepSeek", stance: "推理基座不可替代")
                        ]
                    )
                ]
            )
        )
    }

    // MARK: - Round 1: 社媒文本清洗、多模型金句打分、双语去 AI 腔与热点裂变

    func testSocialTextSanitizerCleansTablesLaTeXHTMLCommentsAndFootnotesWhileProtectingCurrency() {
        let raw = """
        <!-- internal comment -->
        **核心结论**[^1]：在预算 $20 到 $50 的区间里，效率满足 $E = mc^2$ 且比值为 $\\frac{3}{4} \\rightarrow 75\\%$[2]。

        | 方案 | 耗时 | 成本 |
        | :--- | :---: | ---: |
        | 单体 | 2天 | $19.99 |
        | 微服务 | 14天 | $200 |

        [^1]: https://example.com/ref
        """

        let tableConverted = SocialTextSanitizer.convertMarkdownTables(raw)
        XCTAssertFalse(tableConverted.contains("| :--- |"), "表格分隔线不应裸露")
        XCTAssertFalse(tableConverted.contains("| 单体 |"), "表格管道符不应裸露")
        XCTAssertTrue(tableConverted.contains("单体"))

        let cleaned = SocialTextSanitizer.cleanInlineForCard(tableConverted)
        XCTAssertFalse(cleaned.contains("<!--"), "HTML 注释必须被清除")
        XCTAssertFalse(cleaned.contains("[^1]"), "Markdown 脚注标记必须被清除")
        XCTAssertFalse(cleaned.contains("[2]"), "文献上标编号必须被清除")
        XCTAssertFalse(cleaned.contains("\\frac"), "LaTeX 命令不应裸露")
        XCTAssertFalse(cleaned.contains("\\rightarrow"), "LaTeX 箭头命令应转为 Unicode")
        XCTAssertTrue(cleaned.contains("→"), "LaTeX \\rightarrow 应人性化为 →")
        XCTAssertTrue(cleaned.contains("$20"), "货币金额 $20 应被完整保护")
        XCTAssertTrue(cleaned.contains("$19.99"), "货币金额 $19.99 应被完整保护")
    }

    func testMultiModelCarouselGeneratorScoresPunchyQuotesOverAIPreambles() {
        let turn = makeMultiModelTurn()
        let deck = SocialCarouselGenerator.generateDeck(from: turn, mode: .council, aspectRatio: .xiaohongshu3x4)

        XCTAssertGreaterThanOrEqual(deck.slides.count, 4)
        for slide in deck.slides {
            XCTAssertFalse(slide.title.contains("<!--"))
            XCTAssertFalse(slide.body.contains("| --- |"))
            XCTAssertFalse(slide.body.contains("[^1]"))
            XCTAssertFalse(slide.highlightQuote.hasPrefix("好的，下面我将为你"), "AI 寒暄废话不应入选高光金句")
        }
        let allText = deck.slides.map { $0.title + $0.body + $0.highlightQuote + $0.bulletPoints.joined() }.joined(separator: "\n")
        XCTAssertFalse(allText.contains("\\frac"), "轮播卡片中不应残留原始 LaTeX 命令")
    }

    func testThreadSplitterPreservesCodeBlocksWhileSanitizingProseAndStrippingFillers() {
        let markdown = """
        好的，下面我来详细解答：<!-- comment -->
        **核心观点**[^1]：当延迟满足 $\\Delta t \\leq 50ms$ 时体验显著提升。

        | 指标 | 优化前 | 优化后 |
        | --- | --- | --- |
        | P99 | 420ms | 45ms |

        ```swift
        let latency = 45 // | keep pipe in code |
        print(latency)
        ```
        """

        let draft = SocialThreadSplitterService.split(
            text: markdown,
            title: "性能优化复盘",
            platform: .x
        )

        let combined = draft.posts.map(\.body).joined(separator: "\n")
        XCTAssertFalse(combined.contains("<!--"), "串推正文不应残留 HTML 注释")
        XCTAssertFalse(combined.contains("[^1]"), "串推正文不应残留脚注标记")
        XCTAssertFalse(combined.contains("| --- |"), "串推正文不应残留表格分隔线")
        XCTAssertTrue(combined.contains("let latency = 45"), "围栏代码块内容应保持完整")
        XCTAssertTrue(combined.contains("≤"), "公式 \\leq 应人性化为 ≤")
    }

    func testBilingualDeAIHumanizerStripsModernChineseAndEnglishAICliches() {
        let aiDraft = """
        <!-- draft -->
        总而言之，值得注意的是，我们要深度赋能并全面升级核心抓手，构建闭环以重塑格局。
        In today's fast-paced world, it's worth noting that we must delve into this game-changer tapestry.[^1]
        """

        let result = DeAIHumanizer.humanize(
            aiDraft,
            options: DeAIHumanizerOptions(intensity: .aggressive)
        )

        XCTAssertGreaterThan(result.beforeReport.totalHitCount, 0)
        XCTAssertGreaterThanOrEqual(result.afterReport.naturalnessScore, result.beforeReport.naturalnessScore)
        XCTAssertFalse(result.humanizedText.contains("<!--"))
        XCTAssertFalse(result.humanizedText.contains("[^1]"))
        XCTAssertFalse(result.humanizedText.lowercased().contains("delve into"))
        XCTAssertFalse(result.humanizedText.contains("值得注意的是"))
    }

    func testHotTopicRadarKeywordFissionProducesSixSanitizedUniqueAngles() async {
        let service = SocialHotTopicRadarService()
        let snapshot = await service.scanHotTopics(
            track: .customKeyword,
            customKeyword: "**Swift 6 并发** <!-- tag -->",
            webSearchConfig: WebSearchConfig.defaultConfig,
            searchAPIKeys: [:],
            providers: [],
            providerAPIKeyLoader: { _ in nil },
            limit: 6
        )

        XCTAssertEqual(snapshot.topics.count, 6, "离线关键词裂变应输出 6 条差异化高信噪比选题")
        let titles = snapshot.topics.map { $0.title }
        XCTAssertEqual(Set(titles).count, 6, "6 条裂变选题标题应互不重复")
        for topic in snapshot.topics {
            XCTAssertFalse(topic.title.contains("**"))
            XCTAssertFalse(topic.title.contains("<!--"))
            XCTAssertFalse(topic.summary.contains("闭环"))
        }
    }

    // MARK: - Round 2: 海报与轮播卡片版式防溢、CJK 避头尾与批量渲染内存保护

    func testSocialTypographyGuardPreventsCJKOrphanPunctuationAndWrapsLongTokens() {
        let raw = "真正拉开差距的，不是工具数量！而是每日复盘（持续迭代）。详见 https://developer.apple.com/documentation/swiftui/very-long-unbroken-endpoint-path"
        let polished = SocialTypographyGuard.applyCJKLineBreakPolish(raw)

        // 中文避头尾标点前应插入 U+2060 Word Joiner，阻止标点孤立掉到行首
        XCTAssertTrue(polished.contains("\u{2060}，"))
        XCTAssertTrue(polished.contains("\u{2060}！"))
        XCTAssertTrue(polished.contains("\u{2060}。"))
        // 超长连续 ASCII URL 内部应插入 U+200B 零宽断点，防止撑破窄卡片
        XCTAssertTrue(polished.contains("\u{200B}"))
    }

    func testSocialTypographyGuardAdaptiveFontSizingAndSafeBatchRenderScale() {
        let shortSize = SocialTypographyGuard.dynamicFontSize(
            base: 22,
            minSize: 14,
            textLength: 8,
            softThreshold: 24,
            hardThreshold: 80
        )
        let extremeLongSize = SocialTypographyGuard.dynamicFontSize(
            base: 22,
            minSize: 14,
            textLength: 140,
            softThreshold: 24,
            hardThreshold: 80
        )
        XCTAssertEqual(shortSize, 22, accuracy: 0.01)
        XCTAssertEqual(extremeLongSize, 14, accuracy: 0.01)

        // 小批量保持 3×，超大画布/高页数批量渲染自动控峰防 OOM
        let scaleSmall = SocialTypographyGuard.safeBatchRenderScale(
            requestedScale: 3.0,
            canvasPointSize: CGSize(width: 360, height: 480),
            slideCount: 4
        )
        let scaleHuge = SocialTypographyGuard.safeBatchRenderScale(
            requestedScale: 3.0,
            canvasPointSize: CGSize(width: 1080, height: 1920),
            slideCount: 12
        )
        XCTAssertEqual(scaleSmall, 3.0, accuracy: 0.01)
        XCTAssertLessThan(scaleHuge, 3.0)
        XCTAssertGreaterThanOrEqual(scaleHuge, 1.5)
    }

    func testSocialCarouselTypographySpecPreventsOverflowOnDenseSquareCards() {
        let denseSlide = SocialCarouselSlide(
            kind: .actionChecklist,
            kicker: "干货 01",
            title: "这是一段非常长的测试主标题用来验证一比一正方形画幅下字号自动收敛与防溢出保护",
            subtitle: "副标题也要受控",
            body: String(repeating: "高密度实测方法论正文内容，确保不会把底部署名条挤出画布边界。", count: 5),
            bulletPoints: ["要点一", "要点二", "要点三", "要点四", "要点五"],
            highlightQuote: "这句装饰金句在紧凑 1:1 满载卡片上应自动收敛以保底栏"
        )
        let shortSlide = SocialCarouselSlide(
            kind: .actionChecklist,
            kicker: "干货 01",
            title: "短标题",
            body: "一句简短结论。"
        )

        let denseSquare = SocialCarouselTypographySpec.resolve(aspectRatio: .square1x1, slide: denseSlide)
        let densePortrait = SocialCarouselTypographySpec.resolve(aspectRatio: .xiaohongshu3x4, slide: denseSlide)
        let shortPortrait = SocialCarouselTypographySpec.resolve(aspectRatio: .xiaohongshu3x4, slide: shortSlide)

        XCTAssertLessThanOrEqual(denseSquare.sectionTitleSize, densePortrait.sectionTitleSize)
        XCTAssertLessThan(densePortrait.bodyFontSize, shortPortrait.bodyFontSize)
        XCTAssertFalse(denseSquare.showsInlineHighlightQuote, "高密度 1:1 方图应隐藏装饰金句框，避免撑爆底栏")
        XCTAssertLessThanOrEqual(denseSquare.checklistMaxItems, 4)
    }

    func testMomentsNineGridSlicerHandlesExtremeLongSummaryPosterWithoutCrash() throws {
        let longTitle = "超长标题测试：**四个 AI 辩论实测** $E = mc^2$ <!-- hidden -->"
        let longHighlights = (1...5).map { idx in
            "要点 \(idx)：" + String(repeating: "这是用于验证九宫格核心总结图在超长文本下自动缩字防裁剪的真实长段正文。", count: 3)
        }

        let poster = try MomentsNineGridSlicer.renderSummaryPoster(
            title: longTitle,
            subtitle: "副标题校验：预算 $20 内搞定工作流",
            highlights: longHighlights,
            canvasPixels: 900,
            accentHex: "#1D4ED8"
        )
        XCTAssertEqual(poster.width, 900)
        XCTAssertEqual(poster.height, 900)

        let sliceResult = try MomentsNineGridSlicer.slice(
            cgImage: poster,
            options: MomentsSliceOptions(layout: .grid3x3, targetTilePixelSize: 300)
        )
        XCTAssertEqual(sliceResult.tiles.count, 9)
        XCTAssertTrue(sliceResult.tiles.allSatisfy { $0.pixelWidth == 300 && $0.pixelHeight == 300 && !$0.pngData.isEmpty })
    }

    // MARK: - Round 3: 公众号零 <style> 排版、短视频自然断句/提词滚速与声波字幕

    func testWeChatArticleFormatterZeroStyleTagsInlinePolishAndLaTeXHumanization() {
        let md = """
        <!-- hidden -->
        核心公式 $\\frac{1}{2} \\rightarrow 50\\%$，但预算仍控制在 $20 内，详见 [Apple 文档](https://developer.apple.com/documentation/swiftui)。

        > 第一段引用金句
        >
        > 第二段延伸补充

        ```swift
        func greet() {
            print("hello")
        }
        ```
        """
        let article = WeChatArticleFormatter.format(
            markdown: md,
            options: WeChatFormattingOptions(theme: .geekDarkCode, sanitization: .disabled)
        )

        let html = article.inlineHTML
        XCTAssertFalse(html.lowercased().contains("<style"))
        XCTAssertFalse(html.lowercased().contains("<script"))
        XCTAssertFalse(html.contains("class="))
        XCTAssertFalse(html.contains("<!--"))
        XCTAssertTrue(html.contains("→"), "行内 LaTeX 应转可读符号")
        XCTAssertTrue(html.contains("$20"), "货币金额应保留")
        XCTAssertTrue(html.contains("overflow-wrap:anywhere"), "代码块应使用更优雅的自动换行策略")
        XCTAssertTrue(html.contains("3 行"), "代码块顶栏应展示精确行数")
        XCTAssertTrue(html.contains("&ldquo;"), "引用块应包含装饰引号")
        XCTAssertTrue(html.contains("developer.apple.com"), "文末脚注应展示域名徽章")
    }

    func testShortVideoBreathPhraseSplittingAvoidsTrailingParticlesAndCleansMarkup() {
        let spoken = "**重点提醒**[^1]<!-- c -->：千万不要盲目把隔夜米饭放进微波炉里加热三分钟，因为耐热毒素连 $100^\\circ C$ 和 GPT-4o 都明确警告煮不死！"
        let phrases = ShortVideoScriptService.splitIntoBreathPhrases(
            spoken,
            options: ShortVideoSubtitleOptions(maxChineseCharsPerLine: 14)
        )

        XCTAssertGreaterThanOrEqual(phrases.count, 3)
        let danglingParticles: Set<Character> = ["把", "被", "在", "对", "的", "将"]
        for line in phrases {
            XCTAssertFalse(line.contains("**"))
            XCTAssertFalse(line.contains("[^1]"))
            XCTAssertFalse(line.contains("<!--"))
            XCTAssertLessThanOrEqual(SpeechDurationEstimator.visualChineseWidth(of: line), 14.0)
            if let last = line.last, line.count >= 4 {
                XCTAssertFalse(danglingParticles.contains(last), "字幕行「\(line)」末尾不应悬空遗留中文虚词「\(last)」")
            }
        }
    }

    func testTeleprompterScrollEngineTracksUnevenShotHeightsWithoutDrift() {
        let shots = [
            ShortVideoShot(index: 1, role: .hook, startSeconds: 0, endSeconds: 2.0, spokenLine: "短开场。", pauseAfterSeconds: 0.5),
            ShortVideoShot(index: 2, role: .clash, startSeconds: 2.5, endSeconds: 10.5, spokenLine: String(repeating: "这是一条非常长的深度对比分镜台词，用来测试真实测量高度下的分段插值精度。", count: 3), pauseAfterSeconds: 0.5),
            ShortVideoShot(index: 3, role: .takeaway, startSeconds: 11.0, endSeconds: 13.0, spokenLine: "收尾结论。", pauseAfterSeconds: 0)
        ]
        let measured: [Int: CGFloat] = [0: 90, 1: 420, 2: 90]
        let anchor: CGFloat = 120

        let yStart = TeleprompterScrollEngine.scrollOffsetY(
            shots: shots, measuredHeights: measured, elapsedSeconds: 0, fontSize: 38, containerWidth: 400, focusAnchorY: anchor
        )
        let yShot2Start = TeleprompterScrollEngine.scrollOffsetY(
            shots: shots, measuredHeights: measured, elapsedSeconds: 2.5, fontSize: 38, containerWidth: 400, focusAnchorY: anchor
        )
        let yShot2Mid = TeleprompterScrollEngine.scrollOffsetY(
            shots: shots, measuredHeights: measured, elapsedSeconds: 6.5, fontSize: 38, containerWidth: 400, focusAnchorY: anchor
        )
        let yShot3Start = TeleprompterScrollEngine.scrollOffsetY(
            shots: shots, measuredHeights: measured, elapsedSeconds: 11.0, fontSize: 38, containerWidth: 400, focusAnchorY: anchor
        )

        // 严格单调向上滚动（offsetY 递减），且精确对齐每镜起点累计高度（90+26=116，90+26+420+26=562）
        XCTAssertEqual(yStart, anchor, accuracy: 0.1)
        XCTAssertEqual(yShot2Start, anchor - 116, accuracy: 0.1)
        XCTAssertLessThan(yShot2Mid, yShot2Start)
        XCTAssertEqual(yShot3Start, anchor - 562, accuracy: 0.1)
    }

    func testAudiogramResolvedSubtitlesNormalizeOverlapsAndAutoChunkLongQuotes() {
        let quote = SocialQuoteHighlight(
            text: "**真正决定长期胜负的**，从来不是一次灵光乍现，而是把高光洞见沉淀为可复利的表达资产，并在每天的高频场景里持续验证迭代。",
            speaker: "苏瑶"
        )

        // 1) 无自定义字幕且文本较长、时长充足时：自动切分为多段单调递增字幕并清除 Markdown 符号
        let autoConfig = SocialAudiogramConfig(quote: quote, durationSeconds: 9.0)
        let autoSegs = autoConfig.resolvedSubtitles(for: 9.0)
        XCTAssertGreaterThanOrEqual(autoSegs.count, 2, "长金句应自动切分为多段同步字幕")
        for idx in autoSegs.indices {
            XCTAssertFalse(autoSegs[idx].text.contains("**"))
            XCTAssertGreaterThan(autoSegs[idx].endTime, autoSegs[idx].startTime)
            if idx > 0 {
                XCTAssertGreaterThanOrEqual(autoSegs[idx].startTime, autoSegs[idx - 1].endTime)
            }
        }
        XCTAssertEqual(autoSegs.last?.endTime ?? 0, 9.0, accuracy: 0.05)

        // 2) 自定义重叠/越界字幕应自动排序、消重并钳制在 [0, totalDuration]
        let overlapping = [
            SocialAudiogramSubtitleSegment(speaker: "B", text: "第二句", startTime: 1.5, endTime: 12.0),
            SocialAudiogramSubtitleSegment(speaker: "A", text: "**第一句**", startTime: 0.0, endTime: 2.5)
        ]
        let customConfig = SocialAudiogramConfig(quote: quote, subtitles: overlapping, durationSeconds: 5.0)
        let normalized = customConfig.resolvedSubtitles(for: 5.0)
        XCTAssertEqual(normalized.count, 2)
        XCTAssertEqual(normalized[0].text, "第一句")
        XCTAssertEqual(normalized[0].startTime, 0.0, accuracy: 0.01)
        XCTAssertEqual(normalized[0].endTime, 2.5, accuracy: 0.01)
        XCTAssertEqual(normalized[1].startTime, 2.5, accuracy: 0.01, "重叠起点应自动推后对齐上一句终点")
        XCTAssertEqual(normalized[1].endTime, 5.0, accuracy: 0.01, "超界终点应钳制到总时长")
    }

    // MARK: - Round 4: 强化导出隐私脱敏、工坊一键入排期库与工作台置顶快捷访问

    func testSocialExportRedactorProtectsLocalPathsJWTBearerAndCloudTokens() {
        let secretBody = """
        本地证书在 /Users/alice/Projects/SecretApp/prod.pem 与 C:\\Users\\bob\\Desktop\\keys.txt
        Authorization: Bearer eyJhbGciOiJIUzI1NiJ9.eyJzdWIiOiIxMjM0NTY3ODkwIn0.SflKxwRJSMeKKF2QT4fwpMeJf36POk6yJV_adQssw5c
        AWS=AKIAIOSFODNN7EXAMPLE Slack=xoxb-123456789012-abcdefGHIJKL Tavily=tvly-dev1234567890abcdef
        -----BEGIN RSA PRIVATE KEY-----
        MIIEowIBAAKCAQEAtestkeymaterial123456
        -----END RSA PRIVATE KEY-----
        """

        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4.1", enabled: true)
        let pB = ProviderConfig(displayName: "Claude", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let turn = Turn(
            prompt: "帮我检查部署脚本 /home/devuser/deploy.sh 是否有风险",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: secretBody,
                pB.id.uuidString: "请先吊销 xoxb-123456789012-abcdefGHIJKL 并清理路径。"
            ],
            providerSnapshot: [pA.id.uuidString: pA, pB.id.uuidString: pB],
            panelOrder: [pA.id.uuidString, pB.id.uuidString]
        )
        let conv = Conversation(title: "安全排查 /Users/alice/work", mode: .compare, turns: [turn])

        // 1) HTML 导出
        let htmlRes = HTMLExporter.htmlWithReport(for: conv, sanitization: .safeDefault)
        XCTAssertTrue(htmlRes.report.hasSensitiveContent)
        XCTAssertGreaterThanOrEqual(htmlRes.report.totalHits, 5)
        for forbidden in [
            "/Users/alice",
            "/home/devuser",
            "C:\\Users\\bob",
            "eyJhbGciOiJIUzI1NiJ9",
            "AKIAIOSFODNN7EXAMPLE",
            "xoxb-123456789012-abcdefGHIJKL",
            "tvly-dev1234567890abcdef",
            "MIIEowIBAAKCAQEAtestkeymaterial123456"
        ] {
            XCTAssertFalse(htmlRes.text.contains(forbidden), "HTML 导出不应泄露敏感内容：\(forbidden)")
        }

        // 2) 互动对战页导出
        let battleRes = InteractiveBattleHTMLExporter.export(
            conversation: conv,
            options: InteractiveBattleExportOptions(sanitization: .safeDefault)
        )
        XCTAssertTrue(battleRes.sanitizationReport.hasSensitiveContent)
        XCTAssertFalse(battleRes.html.contains("/Users/alice"))
        XCTAssertFalse(battleRes.html.contains("AKIAIOSFODNN7EXAMPLE"))
        XCTAssertFalse(battleRes.html.contains("xoxb-123456789012-abcdefGHIJKL"))
    }

    func testPublishDraftStoreEnqueueFromWorkshopRunsRedactionAndAutoPreflightAudit() {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-track04-store-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let store = SocialPublishDraftStore(
            storeURL: tempDir.appendingPathComponent("drafts.json"),
            loadFromDisk: false,
            debounceNanoseconds: 0
        )

        // 1) 干净内容含本地路径与密钥 -> 自动脱敏 + 对齐黄金窗 + 进入待发布态 + 写入预检分
        let cleanReceipt = store.enqueueFromWorkshop(
            title: "3 个实测结论：为什么工作流比参数更重要？",
            platform: .xiaohongshu,
            hookLine: "花了 7 天实测 4 个模型，为什么 80% 团队卡在起跑线？",
            body: "实测日志位于 /Users/demo/logs/bench.txt，令牌 Bearer abcdefghijklmnopqrstuvwxyz0123456789。真正有效的动作是沉淀私有上下文，欢迎评论区聊聊你的实践！",
            tags: ["#AI实测", "工作流", "效率工具", "避坑指南"],
            notes: "来源：小红书轮播工坊",
            sourceTitle: "多模型工作流实测"
        )

        XCTAssertTrue(cleanReceipt.sanitizationReport.hasSensitiveContent)
        XCTAssertFalse(cleanReceipt.draft.body.contains("/Users/demo"))
        XCTAssertFalse(cleanReceipt.draft.body.contains("abcdefghijklmnopqrstuvwxyz0123456789"))
        XCTAssertEqual(cleanReceipt.draft.status, .readyToPublish)
        XCTAssertNotNil(cleanReceipt.draft.scheduledAt)
        XCTAssertNotNil(cleanReceipt.draft.lastAuditScore)
        XCTAssertEqual(cleanReceipt.draft.lastAuditScore, cleanReceipt.auditReport.viralPotentialScore)
        XCTAssertTrue(cleanReceipt.feedbackMessage.contains("已入排期总控台"))

        // 2) 含广告法高危极限词的内容 -> 自动降级为制作中并提示处理
        let riskyReceipt = store.enqueueFromWorkshop(
            title: "全网第一最强工具来了",
            platform: .shortVideo,
            hookLine: "全网第一，100% 有效！",
            body: "这是全网最低价的顶级方案。"
        )
        XCTAssertTrue(riskyReceipt.auditReport.hasHighRiskSensitiveWords)
        XCTAssertEqual(riskyReceipt.draft.status, .inProgress, "含高危极限词的入库草稿应先落入制作中提醒温和替换")
        XCTAssertEqual(store.drafts.count, 2)
    }

    func testWorkspaceHubQuickAccessStorePersistsPinnedAndRecentToolsInOrder() {
        let suiteName = "kown.test.workspaceHub.quickAccess.\(UUID().uuidString)"
        guard let suite = UserDefaults(suiteName: suiteName) else {
            XCTFail("无法创建隔离 UserDefaults 套件")
            return
        }
        defer { suite.removePersistentDomain(forName: suiteName) }

        let store = WorkspaceHubQuickAccessStore(userDefaults: suite, keyPrefix: "test.qa")
        XCTAssertTrue(store.quickAccessEntries.isEmpty)

        // 记录超过上限（6）的访问并去重
        let visits: [WorkspaceHubTool] = [
            .projectLaunchpad, .socialMediaHub, .socialXhsCarousel,
            .socialWechatStudio, .socialThreadComposer, .socialVideoTeleprompter,
            .safeShareStudio, .socialMediaHub
        ]
        for tool in visits {
            store.recordVisit(tool)
        }
        XCTAssertEqual(store.recentTools.count, WorkspaceHubQuickAccessStore.maxRecentCount)
        XCTAssertEqual(store.recentTools.first, .socialMediaHub, "重复访问应提升到最近首位")

        // 置顶 2 项并校验置顶优先且与最近零重复
        XCTAssertTrue(store.togglePin(.socialHotTopicRadar))
        XCTAssertTrue(store.togglePin(.socialMediaHub))
        let entries = store.quickAccessEntries
        XCTAssertEqual(entries.prefix(2).map(\.tool), [.socialMediaHub, .socialHotTopicRadar])
        XCTAssertTrue(entries.prefix(2).allSatisfy(\.isPinned))
        XCTAssertEqual(Set(entries.map(\.tool)).count, entries.count, "快捷入口队列不得出现重复工具")

        // 重新从 UserDefaults 实例化验证持久化恢复
        let reloaded = WorkspaceHubQuickAccessStore(userDefaults: suite, keyPrefix: "test.qa")
        XCTAssertEqual(reloaded.pinnedTools, store.pinnedTools)
        XCTAssertEqual(reloaded.recentTools, store.recentTools)

        // 取消置顶
        XCTAssertFalse(reloaded.togglePin(.socialMediaHub))
        XCTAssertFalse(reloaded.isPinned(.socialMediaHub))
    }

    // MARK: - Round 5: 审计扩展敏感信息拦截与无障碍/栈深源码守卫

    func testPrePublishAuditDetectsExtendedLocalPathsAndSanitizeDraftCleansThem() {
        let leakyDraft = SocialPublishDraft(
            title: "本地部署踩坑记录",
            platform: .xThread,
            hookLine: "花了 3 小时排查配置，终于定位到关键路径！",
            body: "检查 /Users/founder/.ssh/config 与 Bearer secret_token_1234567890abcdef 后立刻恢复正常。",
            tags: ["AI", "DevOps"]
        )

        let beforeAudit = SocialPrePublishAuditEngine.audit(draft: leakyDraft)
        XCTAssertTrue(beforeAudit.privacyReport.hasSensitiveContent)
        XCTAssertFalse(beforeAudit.canPublishDirectly)

        let sanitized = SocialPrePublishAuditEngine.sanitizeDraft(leakyDraft)
        XCTAssertTrue(sanitized.report.hasSensitiveContent)
        XCTAssertFalse(sanitized.draft.body.contains("/Users/founder"))
        XCTAssertFalse(sanitized.draft.body.contains("secret_token_1234567890abcdef"))

        let afterAudit = SocialPrePublishAuditEngine.audit(draft: sanitized.draft)
        XCTAssertFalse(afterAudit.privacyReport.hasSensitiveContent)
        XCTAssertEqual(afterAudit.privacySafetyScore, 25)
    }

    func testTrack04WhitelistViewsMaintainA11yLabelsCancelShortcutAndZeroBundleModule() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let auditedViews = [
            "Sources/Kown/Views/Social/SocialMediaHubView.swift",
            "Sources/Kown/Views/Social/SocialCarouselStudioView.swift",
            "Sources/Kown/Views/Social/SocialThreadComposerView.swift",
            "Sources/Kown/Views/Social/WeChatPublishingStudioView.swift",
            "Sources/Kown/Views/Social/ShortVideoTeleprompterView.swift",
            "Sources/Kown/Views/Social/SocialHotTopicRadarView.swift",
            "Sources/Kown/Views/Social/CreatorVoiceMatrixView.swift",
            "Sources/Kown/Views/Social/SocialQuoteAndAudiogramView.swift",
            "Sources/Kown/Views/GlancePosterShareSheetView.swift",
            "Sources/Kown/Views/WorkspaceHubView.swift"
        ]

        for relPath in auditedViews {
            let url = repoRoot.appendingPathComponent(relPath)
            let content = try String(contentsOf: url, encoding: .utf8)
            XCTAssertFalse(content.contains("Bundle.module"), "\(relPath) 严禁使用 Bundle.module")
            XCTAssertTrue(content.contains(".accessibilityLabel("), "\(relPath) 必须包含 VoiceOver 无障碍标注")
        }

        let hubSource = try String(
            contentsOf: repoRoot.appendingPathComponent("Sources/Kown/Views/WorkspaceHubView.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(
            hubSource.contains(".keyboardShortcut(.cancelAction)"),
            "WorkspaceHubView 必须保留非社媒工具下完成按钮的字面 .keyboardShortcut(.cancelAction)"
        )
    }
}
