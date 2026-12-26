import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 覆盖小红书 / Instagram 多页爆款图文轮播工坊（RedNote & IG Carousel Studio）全链路：
/// 数据模型、零延迟智能拆页、流式大模型种草文案改写、6 款杂志主题、Duo 双屏自适应、SafeShare 脱敏与 3× 批量 PNG 渲染导出。
@MainActor
final class SocialCarouselStudioTests: XCTestCase {

    // MARK: - 测试夹具

    private func makeCouncilTurn() -> Turn {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let pB = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let pC = ProviderConfig(displayName: "Google Gemini", kind: .gemini, model: "gemini-2.5-pro", enabled: true)
        let pD = ProviderConfig(displayName: "DeepSeek", kind: .openAICompatible, model: "deepseek-chat", enabled: true, isChair: true)
        let configs = [pA, pB, pC, pD]
        let snapshot = Dictionary(uniqueKeysWithValues: configs.map { ($0.id.uuidString, $0) })
        let order = configs.map { $0.id.uuidString }

        return Turn(
            prompt: "创业初期做 SaaS，应该选模块化单体还是直接上微服务？",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: "强烈推荐先做模块化单体。开发调试快、部署简单，能在前 12 个月节省大量运维精力。",
                pB.id.uuidString: "推荐先做清晰的模块化单体，等团队超过 20 人、核心模块出现独立扩容瓶颈时再拆分。",
                pC.id.uuidString: "建议模块化单体起步。把领域边界和接口隔离写干净，后期拆微服务成本很低。",
                pD.id.uuidString: "不建议盲目单体，如果高并发结算和 AI 异步任务差异极大，核心重负载服务可早期独立拆出。"
            ],
            chairProviderID: pD.id.uuidString,
            chairSummary: """
            ## 核心建议
            先用模块化单体快速验证 PMF，把昂贵的分布式复杂度延后到真正需要独立扩容的那一天。

            ## 落地清单
            - 按业务域严格划分模块边界，禁止跨模块直接查表
            - 将高耗时 AI 推理或批处理任务放入异步队列隔离
            - 统一日志追踪与指标监控，为未来拆分留好观测基线
            - 每季度复盘瓶颈模块，仅对真正高负载子域做定向拆分
            """,
            providerSnapshot: snapshot,
            panelOrder: order,
            consensusAnalysis: ConsensusAnalysis(
                agreements: ["初期首要目标是验证产品与快速交付", "代码层先做好清晰的模块边界隔离"],
                disagreements: ["重负载异步任务是否应在第一天拆成独立服务"],
                agreementScore: 76,
                disagreementPoints: [
                    ConsensusDisagreement(point: "重负载任务是否早期独立拆分")
                ]
            )
        )
    }

    private func makeLongMarkdownArticle() -> String {
        """
        # 为什么大多数人做不好小红书干货图文？

        很多人习惯把一整篇两千字的长文直接截图或塞进一张超长图片里。用户在手机信息流里滑到这种密密麻麻的字墙，第一反应就是直接划走，完播率和收藏率自然上不去。

        ## 痛点一：画幅比例被平台二次裁切
        - 小红书信息流黄金比例是 3:4（1242×1656），横图和超长图首屏曝光面积直接吃亏。
        - Instagram 轮播最佳比例是 4:5（1080×1350），统一锁定比例才能让标题和页码完整展示。

        ## 痛点二：单页信息过载没有呼吸感
        - 每张卡片正文控制在 110 字以内，用户 3 秒内就能读完核心判断。
        - 必须把重点金句用荧光笔下划线突出，帮读者在快速滑动时一眼抓住记忆锚点。

        ## 痛点三：缺少结构化叙事节奏
        - 第 1 页用强钩子封面拉停手指，明确告诉读者看完能解决什么问题。
        - 第 2 页立刻亮出核心结论，不吊胃口，降低跳出率。
        - 中间 2 到 5 页按清单和观点卡片逐层拆解，让干货具备即拿即用的实操价值。
        - 最后 1 页设计低门槛评论区互动提问，自然撬动点赞、收藏与评论算法加权。

        ## 执行建议
        当你把冗长回答拆解成 4 到 9 张杂志级卡片，并配上带 Emoji 的种草正文与 10 个精准话题标签，整条笔记的点击率、完播率和互动率都会同步跃升。
        """
    }

    // MARK: - 1. 画幅尺寸精确像素与逻辑点测试

    func testAspectRatioExactPixelAndPointDimensions() {
        let xhs = SocialCarouselAspectRatio.xiaohongshu3x4
        XCTAssertEqual(xhs.pixelWidth, 1242)
        XCTAssertEqual(xhs.pixelHeight, 1656)
        XCTAssertEqual(xhs.pointSize.width, 414, accuracy: 0.01)
        XCTAssertEqual(xhs.pointSize.height, 552, accuracy: 0.01)
        XCTAssertEqual(xhs.resolutionBadge, "1242×1656")

        let ig = SocialCarouselAspectRatio.instagram4x5
        XCTAssertEqual(ig.pixelWidth, 1080)
        XCTAssertEqual(ig.pixelHeight, 1350)
        XCTAssertEqual(ig.pointSize.width, 360, accuracy: 0.01)
        XCTAssertEqual(ig.pointSize.height, 450, accuracy: 0.01)
        XCTAssertEqual(ig.resolutionBadge, "1080×1350")

        let sq = SocialCarouselAspectRatio.square1x1
        XCTAssertEqual(sq.pixelWidth, 1080)
        XCTAssertEqual(sq.pixelHeight, 1080)
        XCTAssertEqual(sq.pointSize.width, 360, accuracy: 0.01)
        XCTAssertEqual(sq.pointSize.height, 360, accuracy: 0.01)
        XCTAssertEqual(sq.resolutionBadge, "1080×1080")
    }

    // MARK: - 2. 模型 Codable 往返、页码格式与标签标准化测试

    func testDeckModelCodableRoundTripAndPageNumbering() throws {
        let slides: [SocialCarouselSlide] = [
            SocialCarouselSlide(kind: .coverHook, title: "封面标题", highlightQuote: "核心钩子"),
            SocialCarouselSlide(kind: .verdictOverview, title: "先看结论", body: "直接上结论"),
            SocialCarouselSlide(
                kind: .aiPerspective,
                title: "多AI拆解",
                aiPoints: [SocialCarouselAIPoint(modelName: "Claude", stanceBadge: "推荐", summary: "理由充分", isHighlighted: true)]
            ),
            SocialCarouselSlide(kind: .actionChecklist, title: "干货清单", bulletPoints: ["第一步", "第二步"]),
            SocialCarouselSlide(kind: .interactiveOutro, title: "欢迎留言", ctaPrompt: "你怎么看？")
        ]
        let caption = SocialCarouselCaption(
            headline: "✨多AI实测太炸了",
            body: "左滑看完整拆解👇",
            hashtags: ["AI工具", "#AI工具", " 小红书干货 ", "##效率神器"]
        )
        let deck = SocialCarouselDeck(
            sourceTitle: "SaaS 架构实测",
            sourceMode: .council,
            aspectRatio: .instagram4x5,
            theme: .avantBlackGold,
            slides: slides,
            caption: caption,
            sanitizePII: true
        )

        XCTAssertEqual(deck.pageBadge(at: 0), "01/05")
        XCTAssertEqual(deck.pageBadge(at: 4), "05/05")
        XCTAssertEqual(deck.suggestedSlideFileName(at: 0), "01-cover.png")
        XCTAssertEqual(deck.suggestedSlideFileName(at: 4), "05-outro.png")
        XCTAssertEqual(deck.caption.normalizedHashtags, ["#AI工具", "#小红书干货", "#效率神器"])
        XCTAssertFalse(slides[4].showsSwipeHint)
        XCTAssertTrue(slides[0].showsSwipeHint)

        let data = try JSONEncoder().encode(deck)
        let decoded = try JSONDecoder().decode(SocialCarouselDeck.self, from: data)
        XCTAssertEqual(decoded, deck)
        XCTAssertEqual(SocialCarouselSlideKind.allCases.count, 5)
        XCTAssertEqual(SocialCarouselTheme.allCases.count, 6)
    }

    // MARK: - 3. 零延迟智能拆页（4~9 页 & 每页 ≤110 字）测试

    func testZeroLatencyAutoSplitLongTextInto4To9SlidesWithin110CharBudget() {
        let start = CFAbsoluteTimeGetCurrent()
        let deck = SocialCarouselGenerator.generateDeck(
            title: "小红书高完播率干货图文排版法则",
            rawText: makeLongMarkdownArticle(),
            mode: .direct
        )
        let elapsedMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0

        XCTAssertLessThan(elapsedMs, 250.0, "本地智能拆页应保持毫秒级零延迟")
        XCTAssertGreaterThanOrEqual(deck.slides.count, 4)
        XCTAssertLessThanOrEqual(deck.slides.count, 9)
        XCTAssertEqual(deck.slides.first?.kind, .coverHook)
        XCTAssertEqual(deck.slides.dropFirst().first?.kind, .verdictOverview)
        XCTAssertEqual(deck.slides.last?.kind, .interactiveOutro)

        for (idx, slide) in deck.slides.enumerated() {
            XCTAssertTrue(
                slide.isWithinReadingBudget(limit: 110),
                "第 \(idx + 1) 页正文超出 110 字预算：当前 \(slide.bodyReadingCharCount) 字"
            )
        }
        XCTAssertEqual(deck.caption.normalizedHashtags.count, 10)
    }

    // MARK: - 4. 多模型议会轮次拆出五类完整页面结构测试

    func testMultiModelCouncilTurnGeneratesFiveSlideArchetypesAndAIPerspectives() {
        let turn = makeCouncilTurn()
        let deck = SocialCarouselGenerator.generateDeck(
            from: turn,
            mode: .council,
            conversationTitle: "SaaS 架构选型议会"
        )

        XCTAssertEqual(deck.sourceTurnID, turn.id)
        XCTAssertGreaterThanOrEqual(deck.slides.count, 4)
        XCTAssertLessThanOrEqual(deck.slides.count, 9)

        let kinds = Set(deck.slides.map(\.kind))
        XCTAssertTrue(kinds.contains(.coverHook))
        XCTAssertTrue(kinds.contains(.verdictOverview))
        XCTAssertTrue(kinds.contains(.aiPerspective))
        XCTAssertTrue(kinds.contains(.actionChecklist))
        XCTAssertTrue(kinds.contains(.interactiveOutro))

        let allAIPoints = deck.slides.flatMap(\.aiPoints)
        XCTAssertGreaterThanOrEqual(allAIPoints.count, 2)
        XCTAssertTrue(allAIPoints.contains(where: \.isHighlighted), "少数派异议模型应被高亮标记")

        for slide in deck.slides {
            XCTAssertLessThanOrEqual(slide.bodyReadingCharCount, 110)
        }
        XCTAssertEqual(deck.caption.normalizedHashtags.count, 10)
    }

    // MARK: - 5. 极短文本兜底仍产出完整 4 页卡片测试

    func testShortInputStillProducesValidMinimum4SlideDeck() {
        let deck = SocialCarouselGenerator.generateDeck(
            title: "咖啡提神技巧",
            rawText: "上午十点喝黑咖啡比刚起床喝更提神。",
            mode: .direct
        )
        XCTAssertGreaterThanOrEqual(deck.slides.count, 4)
        XCTAssertLessThanOrEqual(deck.slides.count, 9)
        XCTAssertEqual(deck.slides.first?.kind, .coverHook)
        XCTAssertEqual(deck.slides.last?.kind, .interactiveOutro)
        XCTAssertEqual(deck.caption.normalizedHashtags.count, 10)
    }

    // MARK: - 6. 流式大模型种草文案改写与 JSON / 容错解析测试

    func testStreamingLLMCaptionRewriteWithMockClient() async throws {
        struct MockStreamingLLMClient: LLMClient {
            let chunks: [String]
            func stream(
                prompt: String,
                options: ChatOptions,
                config: ProviderConfig,
                apiKey: String
            ) -> AsyncThrowingStream<LLMStreamChunk, Error> {
                let captured = chunks
                return AsyncThrowingStream { continuation in
                    for piece in captured {
                        continuation.yield(.text(piece))
                    }
                    continuation.finish()
                }
            }
        }

        let deck = SocialCarouselGenerator.generateDeck(from: makeCouncilTurn(), mode: .council)
        let provider = ProviderConfig(
            displayName: "Mock Claude",
            kind: .anthropic,
            model: "claude-sonnet-4-6",
            enabled: true,
            isChair: true
        )
        let mockJSONChunks = [
            "```json\n{\"headline\": \"🔥4个AI吵起来了！单体还是微服务？\",",
            "\"body\": \"📌 创业初期千万别乱卷架构！\\n\\n✅ 3家力推模块化单体\\n⚡ 1家提醒重负载独立拆分\\n\\n💬 你的团队怎么选？评论区见👇\",",
            "\"hashtags\": [\"#架构设计\", \"#SaaS创业\", \"#微服务\", \"#AI实测\", \"#程序员干货\", \"#技术选型\", \"#效率神器\", \"#独立开发\", \"#软件工程\", \"#后端开发\"]}\n```"
        ]

        var receivedSnapshots: [String] = []
        let rewritten = try await SocialCarouselGenerator.streamCaptionRewrite(
            for: deck,
            provider: provider,
            apiKey: "test-key",
            clientFactory: { _ in MockStreamingLLMClient(chunks: mockJSONChunks) },
            onStreamChunk: { partial in
                receivedSnapshots.append(partial)
            }
        )

        XCTAssertEqual(receivedSnapshots.count, 3)
        XCTAssertTrue(rewritten.isLLMEnhanced)
        XCTAssertEqual(rewritten.headline, "🔥4个AI吵起来了！单体还是微服务？")
        XCTAssertTrue(rewritten.body.contains("模块化单体"))
        XCTAssertEqual(rewritten.normalizedHashtags.count, 10)
        XCTAssertTrue(rewritten.normalizedHashtags.contains("#SaaS创业"))

        // 验证非 JSON 纯文本降级解析仍能补足 10 个 #标签
        let plainParsed = SocialCarouselGenerator.parseLLMCaptionOutput(
            "标题：💡这样拆图流量翻倍\n正文：把长回答变成 6 张杂志卡片，完播率飙升！\n#自媒体 #图文排版 #AI提效",
            fallback: deck.caption
        )
        XCTAssertTrue(plainParsed.isLLMEnhanced)
        XCTAssertTrue(plainParsed.headline.contains("这样拆图流量翻倍"))
        XCTAssertEqual(plainParsed.normalizedHashtags.count, 10)
    }

    // MARK: - 7. 6 款杂志级视觉主题色板完整性与区分度测试

    func testSixMagazineThemesHaveDistinctPalettesAndContrastSpecs() {
        let palettes = SocialCarouselTheme.allCases.map { SocialCarouselThemePalette.palette(for: $0) }
        XCTAssertEqual(palettes.count, 6)

        let bgHexes = Set(palettes.map(\.swatchHex.background))
        let accentHexes = Set(palettes.map(\.swatchHex.accent))
        XCTAssertEqual(bgHexes.count, 6, "6 套视觉主题应具备完全不同的背景基调")
        XCTAssertEqual(accentHexes.count, 6, "6 套视觉主题应具备完全不同的主强调色")

        for palette in palettes {
            XCTAssertEqual(palette.isDarkCanvas, palette.theme.isDarkCanvas)
            XCTAssertFalse(palette.theme.displayName.isEmpty)
            XCTAssertFalse(palette.theme.issueTag.isEmpty)
        }
    }

    // MARK: - 8. iPhone Duo 5.4" 外屏 / 7.6" 内屏 / macOS 宽屏自适应布局测试

    func testDuoAdaptiveLayoutResolvesOuterInnerAndDesktopPostures() {
        // iPhone Duo 5.4" 外屏：上下预览编辑
        let outer = SocialCarouselStudioLayout.resolve(
            posture: .outerCompact,
            availableWidth: iPhoneDuoSpec.outerLogicalSize.width,
            isMacOS: false
        )
        XCTAssertEqual(outer.mode, .outerStacked)
        XCTAssertEqual(outer.hingeGutter, 0)
        XCTAssertTrue(outer.showsCompactHeader)

        // iPhone Duo 7.6" 内屏：左预览右编辑双栏 + 24pt 折痕安全槽
        let inner = SocialCarouselStudioLayout.resolve(
            posture: .innerUnfolded,
            availableWidth: iPhoneDuoSpec.innerLogicalLandscapeSize.width,
            isMacOS: false
        )
        XCTAssertEqual(inner.mode, .innerDualPane)
        XCTAssertEqual(inner.hingeGutter, iPhoneDuoSpec.innerHingeSafeGutter)
        XCTAssertNotNil(inner.previewColumnWidth)
        XCTAssertNotNil(inner.editorColumnWidth)
        if let left = inner.previewColumnWidth, let right = inner.editorColumnWidth {
            XCTAssertEqual(left + right + inner.hingeGutter, iPhoneDuoSpec.innerLogicalLandscapeSize.width, accuracy: 1.0)
        }

        // macOS 宽屏：桌面双栏工作区
        let desktop = SocialCarouselStudioLayout.resolve(
            posture: .desktopWide,
            availableWidth: 1280,
            isMacOS: true
        )
        XCTAssertEqual(desktop.mode, .desktopWide)
        XCTAssertEqual(desktop.editorColumnWidth, 420)
        XCTAssertFalse(desktop.showsCompactHeader)
    }

    // MARK: - 9. SafeShare ExportSanitizer 隐私脱敏开关测试

    func testSafeShareSanitizationRedactsPIIAndSecretsAcrossSlidesAndCaption() {
        let sensitiveSlide = SocialCarouselSlide(
            kind: .verdictOverview,
            title: "联系 13812345678 获取方案",
            body: "请发邮件到 alice@example.com，切勿泄露密钥 sk-proj-abcdef1234567890abcdef。",
            highlightQuote: "手机号 13812345678 不要公开"
        )
        let sensitiveCaption = SocialCarouselCaption(
            headline: "实测报告 alice@example.com",
            body: "测试密钥 sk-proj-abcdef1234567890abcdef 必须拦截",
            hashtags: ["#安全实测", "#隐私保护"]
        )
        var deck = SocialCarouselDeck(
            sourceTitle: "隐私安全",
            slides: [sensitiveSlide],
            caption: sensitiveCaption,
            sanitizePII: true
        )

        let sanitized = deck.resolvedForExport(sanitizationOptions: .safeDefault)
        XCTAssertTrue(sanitized.report.sanitizationEnabled)
        XCTAssertTrue(sanitized.report.hasSensitiveContent)
        XCTAssertFalse(sanitized.deck.slides[0].title.contains("13812345678"))
        XCTAssertFalse(sanitized.deck.slides[0].body.contains("alice@example.com"))
        XCTAssertFalse(sanitized.deck.slides[0].body.contains("sk-proj-abcdef1234567890abcdef"))
        XCTAssertFalse(sanitized.deck.caption.body.contains("sk-proj-abcdef1234567890abcdef"))

        // 关闭脱敏开关：保留原文，状态为 bypassed
        deck.sanitizePII = false
        let bypassed = deck.resolvedForExport(sanitizationOptions: .safeDefault)
        XCTAssertFalse(bypassed.report.sanitizationEnabled)
        XCTAssertTrue(bypassed.deck.slides[0].title.contains("13812345678"))
        XCTAssertTrue(bypassed.deck.caption.body.contains("sk-proj-abcdef1234567890abcdef"))
    }

    // MARK: - 10. 3× ImageRenderer 精确像素尺寸与 PNG 头校验测试

    func testBatch3xPNGRenderProducesExactPixelDimensionsAndValidPNGHeader() throws {
        let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let sampleSlide = SocialCarouselSlide(
            kind: .coverHook,
            kicker: "多 AI 实测",
            title: "四个 AI 同题实测：架构选型避坑指南",
            subtitle: "3 家推单体，1 家提醒异步服务提前拆出",
            highlightQuote: "别在验证 PMF 前背上分布式复杂度",
            showsSwipeHint: true
        )
        let author = SocialCarouselAuthorSignature()

        for (ratio, theme) in [
            (SocialCarouselAspectRatio.xiaohongshu3x4, SocialCarouselTheme.creamMagazine),
            (SocialCarouselAspectRatio.instagram4x5, SocialCarouselTheme.deepSeaAmber),
            (SocialCarouselAspectRatio.square1x1, SocialCarouselTheme.geekBlueprint)
        ] {
            let rendered = try XCTUnwrap(
                SocialCarouselExporter.renderSlidePNG(
                    slide: sampleSlide,
                    pageIndex: 0,
                    totalPages: 6,
                    aspectRatio: ratio,
                    theme: theme,
                    author: author,
                    fileName: "01-cover.png",
                    scale: 3.0
                )
            )
            XCTAssertEqual(rendered.pngData.prefix(8), pngSignature)
            XCTAssertGreaterThan(rendered.pngData.count, 5_000)
            XCTAssertEqual(rendered.appliedScale, 3.0, accuracy: 0.001)
            XCTAssertEqual(rendered.pixelWidth, ratio.pixelWidth)
            XCTAssertEqual(rendered.pixelHeight, ratio.pixelHeight)
        }
    }

    // MARK: - 11. 整套轮播图一键批量导出到目录（含 PNG + 种草文案 txt）测试

    func testBatchExportToDirectoryWritesNumberedPNGsAndCaptionFile() async throws {
        let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
        let deck = SocialCarouselGenerator.generateDeck(
            from: makeCouncilTurn(),
            mode: .council,
            conversationTitle: "批量导出验证",
            aspectRatio: .xiaohongshu3x4,
            theme: .dopaminePop
        )
        let tempParent = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-social-carousel-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempParent, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempParent) }

        var progressEvents: [(Int, Int)] = []
        let artifact = try await SocialCarouselExporter.exportDeckToDirectory(
            deck: deck,
            parentDirectoryURL: tempParent,
            createSubfolder: true,
            includeCaptionFile: true,
            scale: 3.0,
            onProgress: { current, total in
                progressEvents.append((current, total))
            }
        )

        XCTAssertEqual(artifact.imageURLs.count, deck.slides.count)
        XCTAssertEqual(progressEvents.count, deck.slides.count)
        XCTAssertEqual(progressEvents.last?.0, deck.slides.count)
        XCTAssertEqual(progressEvents.last?.1, deck.slides.count)

        for (idx, url) in artifact.imageURLs.enumerated() {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            XCTAssertTrue(url.lastPathComponent.hasPrefix(String(format: "%02d-", idx + 1)))
            let data = try Data(contentsOf: url)
            XCTAssertEqual(data.prefix(8), pngSignature)
        }

        let captionURL = try XCTUnwrap(artifact.captionFileURL)
        let savedCaption = try String(contentsOf: captionURL, encoding: .utf8)
        XCTAssertTrue(savedCaption.contains(deck.caption.headline))
        XCTAssertTrue(savedCaption.contains("#"))
    }

    // MARK: - 12. 种草文案一键格式化与模型挑选测试

    func testCaptionFormattingAndPreferredProviderSelection() {
        let deck = SocialCarouselGenerator.generateDeck(
            title: "高效早起习惯",
            rawText: makeLongMarkdownArticle(),
            mode: .direct
        )
        let postText = deck.caption.formattedPostText
        XCTAssertTrue(postText.contains(deck.caption.headline))
        XCTAssertTrue(postText.contains(deck.caption.body))
        for tag in deck.caption.normalizedHashtags {
            XCTAssertTrue(postText.contains(tag))
            XCTAssertTrue(tag.hasPrefix("#"))
        }

        let cliProvider = ProviderConfig(displayName: "CLI", kind: .cliCommand, enabled: true)
        let regularProvider = ProviderConfig(displayName: "GPT", kind: .openAICompatible, enabled: true)
        let chairProvider = ProviderConfig(displayName: "Claude", kind: .anthropic, enabled: true, isChair: true)
        let disabledProvider = ProviderConfig(displayName: "Disabled", kind: .gemini, enabled: false, isChair: true)

        XCTAssertEqual(
            SocialCarouselGenerator.preferredProvider(from: [cliProvider, regularProvider, chairProvider, disabledProvider])?.id,
            chairProvider.id
        )
        XCTAssertEqual(
            SocialCarouselGenerator.preferredProvider(from: [cliProvider, regularProvider])?.id,
            regularProvider.id
        )
        XCTAssertNil(SocialCarouselGenerator.preferredProvider(from: [disabledProvider]))
    }
}
