import CoreGraphics
import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 覆盖微信公众号 100% 内联 CSS 转换引擎、外链转文末脚注、5 套精品皮肤、AI 圆桌卡片、
/// SafeShare 脱敏与富文本剪贴板双写、朋友圈防折叠精炼器、九宫格/四宫格 CoreGraphics 切图及发布工坊视图。
@MainActor
final class WeChatPublishingStudioTests: XCTestCase {

    // MARK: - 测试夹具

    private final class MockWeChatClipboardBackend: WeChatClipboardBackend, @unchecked Sendable {
        var lastHTML: String?
        var lastPlainText: String?
        var shouldSucceedHTML = true
        var shouldSucceedPlain = true

        @MainActor
        func write(html: String, plainText: String) -> (wroteHTML: Bool, wrotePlainText: Bool) {
            lastHTML = html
            lastPlainText = plainText
            return (shouldSucceedHTML, shouldSucceedPlain)
        }
    }

    private func makeSolidCGImage(width: Int, height: Int) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("无法创建测试用 CGContext")
            throw MomentsSlicerError.contextCreationFailed
        }
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.15, 0.35, 0.80, 1.0])!)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        // 在四角绘制不同色块以便验证切图坐标
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.95, 0.45, 0.15, 1.0])!)
        ctx.fill(CGRect(x: 0, y: height / 2, width: width / 2, height: height / 2))
        guard let image = ctx.makeImage() else {
            throw MomentsSlicerError.contextCreationFailed
        }
        return image
    }

    private func makeCouncilTurn() -> Turn {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4.1", enabled: true)
        let pB = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let pC = ProviderConfig(displayName: "DeepSeek", kind: .openAICompatible, model: "deepseek-r1", enabled: true)
        let configs = [pA, pB, pC]
        let snapshot = Dictionary(uniqueKeysWithValues: configs.map { ($0.id.uuidString, $0) })
        let order = configs.map { $0.id.uuidString }

        return Turn(
            prompt: "中小研发团队是否应该立刻全面引入微服务架构？",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: "建议先采用模块化单体，降低运维复杂度，团队超过 20 人后再按业务边界拆分。",
                pB.id.uuidString: "强烈建议模块化单体起步，保持清晰域边界即可避免分布式事务泥潭。",
                pC.id.uuidString: "若存在独立高并发计费模块，可先局部拆出单个微服务做隔离。"
            ],
            chairSummary: "多数模型共识是先做模块化单体，仅对极少数独立扩缩容热路径考虑局部服务化。",
            providerSnapshot: snapshot,
            panelOrder: order,
            consensusAnalysis: ConsensusAnalysis(
                agreements: ["中小团队优先保证迭代效率，避免过早引入全量微服务"],
                disagreements: ["是否需要对高并发子模块提前独立拆分"],
                agreementScore: 78,
                disagreementPoints: [
                    ConsensusDisagreement(
                        point: "高并发子模块是否应在初期提前独立部署",
                        positions: [
                            ConsensusDisagreement.Position(model: "OpenAI", stance: "先单体观察"),
                            ConsensusDisagreement.Position(model: "DeepSeek", stance: "热点模块提前拆分")
                        ]
                    )
                ]
            )
        )
    }

    // MARK: - 1. 零 <style> 残留与全语法 100% 内联 CSS 验证

    func testZeroStyleTagAndFullInlineCSSForAllMarkdownBlocks() {
        let markdown = """
        # 一级标题
        ## 二级标题
        ### 三级标题

        正文包含 **加粗强调**、==荧光高亮==、*斜体*、`inlineCode()`。

        > 这是一段引用金句，需要优雅的左边框与底色。

        - 无序列表项一
        - 无序列表项二

        1. 有序列表项一
        2. 有序列表项二

        | 模型 | 强项 |
        | :--- | ---: |
        | Claude | 深度长文 |
        | GPT | 综合推理 |

        ```swift
        let hello = "WeChat Inline CSS"
        print(hello)
        ```
        """

        let article = WeChatArticleFormatter.format(
            markdown: markdown,
            options: WeChatFormattingOptions(sanitization: .disabled)
        )
        let html = article.inlineHTML

        // 零 <style> / <script> / class= 残留
        XCTAssertFalse(html.lowercased().contains("<style"), "微信公众号内联 HTML 严禁残留 <style> 标签")
        XCTAssertFalse(html.lowercased().contains("<script"), "严禁包含 <script> 标签")
        XCTAssertFalse(html.lowercased().contains("class="), "应 100% 使用内联 style 而非 class 依赖")

        // 覆盖全部 Markdown 块级与行内语法
        XCTAssertTrue(html.hasPrefix("<section style=\""))
        XCTAssertTrue(html.contains("<h1 style=\""))
        XCTAssertTrue(html.contains("<h2 style=\""))
        XCTAssertTrue(html.contains("<h3 style=\""))
        XCTAssertTrue(html.contains("<strong style=\""))
        XCTAssertTrue(html.contains("荧光高亮"))
        XCTAssertTrue(html.contains("<blockquote style=\""))
        XCTAssertTrue(html.contains("<ul style=\""))
        XCTAssertTrue(html.contains("<ol style=\""))
        XCTAssertTrue(html.contains("<table style=\""))
        XCTAssertTrue(html.contains("<pre style=\""))
        XCTAssertTrue(html.contains("<code style=\""))
        XCTAssertTrue(html.contains("WeChat Inline CSS"))
    }

    // MARK: - 2. 外链自动提取至文末「参考链接」脚注（含去重与裸链处理）

    func testExternalLinksExtractedToEndFootnotesWithDeduplication() {
        let markdown = """
        请阅读 [Apple SwiftUI 文档](https://developer.apple.com/documentation/swiftui) 以及 [Swift 官网](https://www.swift.org/)。
        重复引用 [再次引用 SwiftUI](https://developer.apple.com/documentation/swiftui) 应当复用同一个序号，同时裸链 https://openai.com/research 也应自动收归脚注。
        代码块内的 `https://ignored-in-code.example.com` 不应被提取。
        """

        let article = WeChatArticleFormatter.format(
            markdown: markdown,
            options: WeChatFormattingOptions(
                extractExternalLinksToFootnotes: true,
                extractBareURLsToFootnotes: true,
                sanitization: .disabled
            )
        )

        // 去重后应正好 3 条脚注
        XCTAssertEqual(article.footnotes.count, 3)
        XCTAssertEqual(article.footnotes.map(\.index), [1, 2, 3])
        XCTAssertEqual(article.footnotes[0].url, "https://developer.apple.com/documentation/swiftui")
        XCTAssertEqual(article.footnotes[1].url, "https://www.swift.org/")
        XCTAssertEqual(article.footnotes[2].url, "https://openai.com/research")

        // 正文不得残留外部 <a href 标签，且包含上标与文末「参考链接」
        XCTAssertFalse(article.inlineHTML.lowercased().contains("<a href="))
        XCTAssertTrue(article.inlineHTML.contains(">[1]</sup>"))
        XCTAssertTrue(article.inlineHTML.contains(">[2]</sup>"))
        XCTAssertTrue(article.inlineHTML.contains(">[3]</sup>"))
        XCTAssertTrue(article.inlineHTML.contains("参考链接"))
        XCTAssertFalse(article.footnotes.contains(where: { $0.url.contains("ignored-in-code") }))
    }

    // MARK: - 3. 5 套精品皮肤差异化内联样式与 1.75x 行距校验

    func testAllFiveThemesRenderDistinctInlineStylesWith175LineHeight() {
        let themes = WeChatArticleTheme.allCases
        XCTAssertEqual(themes.count, 5)

        var renderedHTMLs = Set<String>()
        for theme in themes {
            XCTAssertEqual(theme.styleTokens.lineHeight, 1.75, accuracy: 0.001)
            let article = WeChatArticleFormatter.format(
                markdown: "# 皮肤测试标题\n\n## 子章节\n\n一段用于屏读行距与色板校验的正文内容。",
                options: WeChatFormattingOptions(
                    theme: theme,
                    articleTitle: "皮肤主标题",
                    leadSummary: "导语测试",
                    sanitization: .disabled
                )
            )
            XCTAssertEqual(article.theme, theme)
            XCTAssertTrue(article.inlineHTML.contains("line-height:1.75"))
            XCTAssertTrue(article.inlineHTML.contains(theme.accentHex))
            XCTAssertFalse(article.inlineHTML.lowercased().contains("<style"))
            renderedHTMLs.insert(article.inlineHTML)
        }

        XCTAssertEqual(renderedHTMLs.count, 5, "5 套精品皮肤生成的内联 CSS 排版应各具特色")
    }

    // MARK: - 4. 多模型议会「AI 圆桌观点对照框」与开头导语/阅读时长栏

    func testMultiModelRoundtableCardAndReadingHeaderRenderFromTurn() {
        let turn = makeCouncilTurn()
        let article = WeChatArticleFormatter.format(
            turn: turn,
            mode: .council,
            options: WeChatFormattingOptions(
                theme: .businessResearch,
                includeReadingHeader: true,
                includeRoundtableCard: true,
                sanitization: .disabled
            )
        )

        XCTAssertTrue(article.hasRoundtableCard)
        XCTAssertGreaterThanOrEqual(article.estimatedReadingMinutes, 1)
        XCTAssertGreaterThan(article.characterCount, 40)
        XCTAssertTrue(article.inlineHTML.contains("AI 圆桌观点对照框"))
        XCTAssertTrue(article.inlineHTML.contains("核心导语"))
        XCTAssertTrue(article.inlineHTML.contains("预计阅读"))
        XCTAssertTrue(article.inlineHTML.contains("共识收敛"))
        XCTAssertTrue(article.inlineHTML.contains("关键分歧"))
        XCTAssertTrue(article.inlineHTML.contains("异议视角"))
        XCTAssertFalse(article.inlineHTML.lowercased().contains("<style"))
    }

    // MARK: - 5. SafeShare 脱敏联动校验

    func testSafeShareSanitizationRedactsSensitiveDataBeforeFormatting() {
        let leakyMarkdown = """
        联系人电话 13812345678，邮箱 founder@example.com，测试密钥 sk-proj-abcdefghijklmnopqrstuvwxyz123456。
        """

        let article = WeChatArticleFormatter.format(
            markdown: leakyMarkdown,
            options: WeChatFormattingOptions(sanitization: .safeDefault)
        )

        XCTAssertTrue(article.sanitizationReport.hasSensitiveContent)
        XCTAssertGreaterThanOrEqual(article.sanitizationReport.totalHits, 3)
        XCTAssertFalse(article.inlineHTML.contains("13812345678"))
        XCTAssertFalse(article.inlineHTML.contains("founder@example.com"))
        XCTAssertFalse(article.inlineHTML.contains("sk-proj-abcdefghijklmnopqrstuvwxyz123456"))
        XCTAssertFalse(article.plainTextFallback.contains("13812345678"))
        XCTAssertFalse(article.plainTextFallback.contains("sk-proj-abcdefghijklmnopqrstuvwxyz123456"))
    }

    // MARK: - 6. 跨平台富文本剪贴板双写（HTML + 纯文本）

    func testRichClipboardDualWriteDeliversBothHTMLAndPlainText() {
        let backend = MockWeChatClipboardBackend()
        let result = WeChatArticleFormatter.copyToClipboard(
            markdown: "# 剪贴板双写测试\n\n支持 [官网](https://example.com) 自动脚注与 `⌘V` 原样粘贴。",
            options: WeChatFormattingOptions(theme: .geekDarkCode, sanitization: .safeDefault),
            backend: backend
        )

        XCTAssertTrue(result.succeeded)
        XCTAssertTrue(result.wroteHTML)
        XCTAssertTrue(result.wrotePlainText)
        XCTAssertGreaterThan(result.htmlByteCount, 0)
        XCTAssertGreaterThan(result.plainTextByteCount, 0)

        let writtenHTML = backend.lastHTML ?? ""
        let writtenPlain = backend.lastPlainText ?? ""
        XCTAssertTrue(writtenHTML.contains("<meta charset=\"utf-8\">"))
        XCTAssertTrue(writtenHTML.contains("<section style=\""))
        XCTAssertFalse(writtenHTML.lowercased().contains("<style"))
        XCTAssertTrue(writtenPlain.contains("剪贴板双写测试"))
        XCTAssertTrue(writtenPlain.contains("https://example.com"))
    }

    // MARK: - 7. 朋友圈防折叠风险检测与一键精炼

    func testMomentsAntiFoldRiskDetectionAndRefinement() {
        let riskyCopy = """
        🔥🔥🔥重磅来袭!!!!====
        第一行超长说明文本用来模拟用户在朋友圈直接粘贴 AI 输出的长篇大论，往往超过六行就会触发微信折叠。
        第二行继续补充大量细节，同时还混入了敏感电话 13987654321。
        第三行补充说明。
        第四行补充说明。
        第五行补充说明。
        第六行补充说明。
        第七行必定折叠！
        """

        let result = MomentsAntiFoldRefiner.refine(
            riskyCopy,
            config: MomentsAntiFoldConfig(sanitization: .safeDefault)
        )

        XCTAssertEqual(result.beforeAnalysis.riskLevel, .highRisk)
        XCTAssertTrue(result.beforeAnalysis.willLikelyFold)
        XCTAssertGreaterThan(result.beforeAnalysis.visualLineCount, 5)
        XCTAssertGreaterThan(result.beforeAnalysis.consecutiveSymbolRunMax, 3)

        XCTAssertEqual(result.afterAnalysis.riskLevel, .safe)
        XCTAssertFalse(result.afterAnalysis.willLikelyFold)
        XCTAssertLessThanOrEqual(result.afterAnalysis.visualLineCount, 5)
        XCTAssertLessThanOrEqual(result.afterAnalysis.characterCount, 96)
        XCTAssertFalse(result.refinedText.contains("13987654321"))
        XCTAssertTrue(result.sanitizationReport.hasSensitiveContent)
    }

    // MARK: - 8. 九宫格 3×3 无损居中切图尺寸准确性校验（横图 1200×900 → 9 张 300×300）

    func testNineGridSlicerProducesExact3x3SquareTilesFromLandscapeImage() throws {
        let source = try makeSolidCGImage(width: 1200, height: 900)
        let result = try MomentsNineGridSlicer.slice(
            cgImage: source,
            options: MomentsSliceOptions(
                layout: .grid3x3,
                targetTilePixelSize: nil,
                showSequenceBadge: false
            )
        )

        XCTAssertEqual(result.layout, .grid3x3)
        XCTAssertEqual(result.sourcePixelSize, CGSize(width: 1200, height: 900))
        XCTAssertEqual(result.croppedSquareRect, CGRect(x: 150, y: 0, width: 900, height: 900))
        XCTAssertEqual(result.tilePixelSize, CGSize(width: 300, height: 300))
        XCTAssertEqual(result.tiles.count, 9)
        XCTAssertEqual(result.tiles.map(\.index), Array(1...9))

        let pngSignature = Data([0x89, 0x50, 0x4E, 0x47])
        for tile in result.tiles {
            XCTAssertEqual(tile.pixelWidth, 300)
            XCTAssertEqual(tile.pixelHeight, 300)
            XCTAssertEqual(tile.cgImage.width, 300)
            XCTAssertEqual(tile.cgImage.height, 300)
            XCTAssertTrue(tile.pngData.starts(with: pngSignature), "每张切片都应为有效无损 PNG 数据")
        }
    }

    // MARK: - 9. 四宫格 2×2 切图与指定分辨率 + 顺序角标校验（竖图 600×1000 → 4 张 512×512）

    func testFourGridSlicerProducesExact2x2TilesWithTargetResizeAndBadge() throws {
        let source = try makeSolidCGImage(width: 600, height: 1000)
        let result = try MomentsNineGridSlicer.slice(
            cgImage: source,
            options: MomentsSliceOptions(
                layout: .grid2x2,
                targetTilePixelSize: 512,
                showSequenceBadge: true,
                badgePosition: .bottomTrailing
            )
        )

        XCTAssertEqual(result.croppedSquareRect, CGRect(x: 0, y: 200, width: 600, height: 600))
        XCTAssertEqual(result.tiles.count, 4)
        XCTAssertEqual(result.tiles.map(\.sequenceBadgeText), ["01", "02", "03", "04"])
        for tile in result.tiles {
            XCTAssertEqual(tile.pixelWidth, 512)
            XCTAssertEqual(tile.pixelHeight, 512)
            XCTAssertFalse(tile.pngData.isEmpty)
        }
    }

    // MARK: - 10. 多模型总结海报生成、九宫格切图与落盘导出验证

    func testSummaryPosterGenerationAndTileExportToDisk() throws {
        let turn = makeCouncilTurn()
        let poster = try MomentsNineGridSlicer.renderSummaryPoster(
            from: turn,
            mode: .council,
            canvasPixels: 900,
            theme: .techDeepBlue
        )
        XCTAssertEqual(poster.width, 900)
        XCTAssertEqual(poster.height, 900)

        let sliced = try MomentsNineGridSlicer.slice(
            cgImage: poster,
            options: MomentsSliceOptions(layout: .grid3x3, showSequenceBadge: true)
        )
        XCTAssertEqual(sliced.tiles.count, 9)
        XCTAssertEqual(sliced.tilePixelSize, CGSize(width: 300, height: 300))

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown_wechat_test_\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let urls = try MomentsNineGridSlicer.exportTiles(sliced, to: tempDir, filePrefix: "council")
        XCTAssertEqual(urls.count, 9)
        for url in urls {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        }
    }

    // MARK: - 11. 过小源图边界保护

    func testMomentsSlicerRejectsTooSmallSourceImage() throws {
        let tiny = try makeSolidCGImage(width: 2, height: 2)
        XCTAssertThrowsError(
            try MomentsNineGridSlicer.slice(
                cgImage: tiny,
                options: MomentsSliceOptions(layout: .grid3x3)
            )
        ) { error in
            XCTAssertEqual(error as? MomentsSlicerError, .sourceTooSmall(minRequired: 3))
        }
    }

    // MARK: - 12. 发布工坊视图 iPhone Duo 内外屏布局策略与初始化验证

    func testStudioViewLayoutMetricsAdaptToiPhoneDuoPosturesAndInstantiates() {
        let outer = iPhoneDuoLayoutContext.defaultOuterCompact
        let inner = iPhoneDuoLayoutContext(
            posture: .innerUnfolded,
            previewMode: .inner76,
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            isSimulatedPreview: true
        )
        let desktop = iPhoneDuoLayoutContext.defaultDesktop

        XCTAssertFalse(WeChatStudioLayoutMetrics.usesSplitTwoColumn(for: outer))
        XCTAssertEqual(WeChatStudioLayoutMetrics.hingeSafeGutter(for: outer), 0)

        XCTAssertTrue(WeChatStudioLayoutMetrics.usesSplitTwoColumn(for: inner))
        XCTAssertEqual(WeChatStudioLayoutMetrics.hingeSafeGutter(for: inner), iPhoneDuoSpec.innerHingeSafeGutter)

        XCTAssertTrue(WeChatStudioLayoutMetrics.usesSplitTwoColumn(for: desktop))
        XCTAssertGreaterThan(WeChatStudioLayoutMetrics.phonePreviewMaxWidth(for: desktop), 350)

        let turn = makeCouncilTurn()
        let officialView = WeChatPublishingStudioView(turn: turn, mode: .council, initialTab: .officialAccount)
        let momentsView = WeChatPublishingStudioView(turn: turn, mode: .council, initialTab: .momentsWorkshop)
        XCTAssertNotNil(officialView)
        XCTAssertNotNil(momentsView)
        XCTAssertEqual(WeChatStudioLayoutMetrics.gridTileSpacing(for: .grid3x3), 4)
        XCTAssertEqual(WeChatStudioLayoutMetrics.gridTileSpacing(for: .grid2x2), 6)
    }
}
