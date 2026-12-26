import SwiftUI
import XCTest
@testable import Kown

/// 覆盖 iPhone Duo 流式回答卡、深度思考抽屉、错误诊断、Markdown 窄列排版与引用/公式辅助逻辑。
@MainActor
final class DuoResponseCardUITests: XCTestCase {

    // MARK: - ResponseCardMetrics (Round 09 & 10)

    func testColumnDensityHandlesDuoNarrowAndRegularWidths() {
        // Duo 内屏双列半宽（~280–359pt）命中窄列档位
        XCTAssertEqual(ResponseCardMetrics.density(cardWidth: 280, chatColumnWidth: 620, isCompact: false), .narrow)
        XCTAssertEqual(ResponseCardMetrics.density(cardWidth: 359, chatColumnWidth: 620, isCompact: false), .narrow)
        // 达到 360pt 后退出窄列
        XCTAssertEqual(ResponseCardMetrics.density(cardWidth: 360, chatColumnWidth: 620, isCompact: false), .regular)
        XCTAssertEqual(ResponseCardMetrics.density(cardWidth: 380, chatColumnWidth: 420, isCompact: true), .compact)
        // 卡片宽度尚未测到（0/NaN）时回退至 chatColumnWidth 与 isCompact
        XCTAssertEqual(ResponseCardMetrics.density(cardWidth: 0, chatColumnWidth: 310, isCompact: false), .narrow)
        XCTAssertEqual(ResponseCardMetrics.density(cardWidth: .nan, chatColumnWidth: 500, isCompact: false), .regular)
        XCTAssertEqual(ResponseCardMetrics.density(cardWidth: 0, chatColumnWidth: 0, isCompact: true), .compact)
    }

    func testCompactEndpointPreservesHostInNarrowColumn() {
        XCTAssertEqual(
            ResponseCardMetrics.compactEndpoint("api.openai.com/v1/chat/completions", isNarrow: true),
            "api.openai.com"
        )
        XCTAssertEqual(
            ResponseCardMetrics.compactEndpoint("api.openai.com/v1/chat/completions", isNarrow: false),
            "api.openai.com/v1/chat/completions"
        )
        XCTAssertEqual(
            ResponseCardMetrics.compactEndpoint("端侧推理 · 不走网络", isNarrow: true),
            "端侧推理"
        )
        XCTAssertEqual(
            ResponseCardMetrics.compactEndpoint("claude -p --model sonnet", isNarrow: true),
            "claude -p --model sonnet"
        )
    }

    func testStreamingStatusLabelDistinguishesPhases() {
        XCTAssertEqual(ResponseCardMetrics.streamingStatusLabel(hasText: false, hasReasoning: false, hasEvents: false), "连接中")
        XCTAssertEqual(ResponseCardMetrics.streamingStatusLabel(hasText: false, hasReasoning: true, hasEvents: false), "思考中")
        XCTAssertEqual(ResponseCardMetrics.streamingStatusLabel(hasText: false, hasReasoning: false, hasEvents: true), "调用工具")
        XCTAssertEqual(ResponseCardMetrics.streamingStatusLabel(hasText: true, hasReasoning: true, hasEvents: true), "生成中")
    }

    func testClassifyEventSemantics() {
        XCTAssertEqual(ResponseCardMetrics.classifyEvent("⚠ 速率受限，自动退避重试"), .warning)
        XCTAssertEqual(ResponseCardMetrics.classifyEvent("Request timeout after 30s"), .warning)
        XCTAssertEqual(ResponseCardMetrics.classifyEvent("正在联网搜索 iPhone Duo 分辨率"), .search)
        XCTAssertEqual(ResponseCardMetrics.classifyEvent("web_search: SwiftUI Textual"), .search)
        XCTAssertEqual(ResponseCardMetrics.classifyEvent("✓ 已完成 3 条资料检索"), .completed)
        XCTAssertEqual(ResponseCardMetrics.classifyEvent("调用计算器工具"), .tool)
    }

    func testMetricFormatting() {
        XCTAssertEqual(ResponseCardMetrics.formattedCharCount(0), "0 字")
        XCTAssertEqual(ResponseCardMetrics.formattedCharCount(842), "842 字")
        XCTAssertEqual(ResponseCardMetrics.formattedCharCount(1_440), "1.4k 字")
        XCTAssertEqual(ResponseCardMetrics.formattedCharCount(1_460), "1.5k 字")
        XCTAssertEqual(ResponseCardMetrics.formattedCharCount(12_300), "12k 字")

        XCTAssertEqual(ResponseCardMetrics.formattedElapsed(0.84), "0.8s")
        XCTAssertEqual(ResponseCardMetrics.formattedElapsed(65.2), "1m 5s")
        XCTAssertEqual(ResponseCardMetrics.formattedElapsed(-3), "0.0s")
    }

    func testReasoningSummaryAndPreviewLine() {
        XCTAssertEqual(ResponseCardMetrics.reasoningSummary(charCount: 0, isThinkingActive: true), "推理中")
        XCTAssertEqual(ResponseCardMetrics.reasoningSummary(charCount: 1_200, isThinkingActive: true), "推理中 · 1.2k 字")
        XCTAssertEqual(ResponseCardMetrics.reasoningSummary(charCount: 520, isThinkingActive: false), "520 字")

        let sample = "\n   \n  先拆解问题：   分析两种方案的优缺点。\n第二步再对比成本。"
        XCTAssertEqual(
            ResponseCardMetrics.reasoningPreviewLine(sample, maxChars: 40),
            "先拆解问题： 分析两种方案的优缺点。"
        )
        XCTAssertEqual(
            ResponseCardMetrics.reasoningPreviewLine(sample, maxChars: 6),
            "先拆解问题：…"
        )
        XCTAssertNil(ResponseCardMetrics.reasoningPreviewLine("   \n\t  "))
    }

    func testErrorDiagnosisCoversCommonHTTPAndNetworkErrors() {
        let auth = ResponseCardMetrics.diagnoseError("HTTP 401 Unauthorized: invalid_api_key")
        XCTAssertEqual(auth.httpStatus, 401)
        XCTAssertEqual(auth.title, "鉴权或权限不足")
        XCTAssertFalse(auth.isWarningLevel)

        let rateLimit = ResponseCardMetrics.diagnoseError("HTTP 429 Too Many Requests")
        XCTAssertEqual(rateLimit.httpStatus, 429)
        XCTAssertEqual(rateLimit.title, "触发速率或额度限制")
        XCTAssertTrue(rateLimit.isWarningLevel)

        let server = ResponseCardMetrics.diagnoseError("HTTP 503 Service Unavailable")
        XCTAssertEqual(server.httpStatus, 503)
        XCTAssertEqual(server.title, "上游服务暂时异常")
        XCTAssertFalse(server.isWarningLevel)

        let timeout = ResponseCardMetrics.diagnoseError("The request timed out.")
        XCTAssertNil(timeout.httpStatus)
        XCTAssertEqual(timeout.title, "请求响应超时")
        XCTAssertTrue(timeout.isWarningLevel)

        let context = ResponseCardMetrics.diagnoseError("maximum context length exceeded")
        XCTAssertEqual(context.title, "上下文长度超出限制")
        XCTAssertTrue(context.isWarningLevel)
    }

    // MARK: - MarkdownLayoutMetrics & Helpers (Round 11)

    func testMarkdownLayoutMetricsForDuoAndDesktop() {
        // Duo 外屏（compact）或内屏窄列（< 420pt）启用窄列排版
        XCTAssertTrue(MarkdownLayoutMetrics.isNarrowColumn(columnWidth: 466, horizontalSizeClass: .compact))
        XCTAssertTrue(MarkdownLayoutMetrics.isNarrowColumn(columnWidth: 320, horizontalSizeClass: .regular))
        XCTAssertFalse(MarkdownLayoutMetrics.isNarrowColumn(columnWidth: 560, horizontalSizeClass: .regular))
        XCTAssertFalse(MarkdownLayoutMetrics.isNarrowColumn(columnWidth: 0, horizontalSizeClass: .regular))

        XCTAssertGreaterThan(
            MarkdownLayoutMetrics.paragraphLineSpacingScale(isNarrow: true),
            MarkdownLayoutMetrics.paragraphLineSpacingScale(isNarrow: false)
        )
        XCTAssertLessThan(
            MarkdownLayoutMetrics.tableCellPadding(isNarrow: true).leading,
            MarkdownLayoutMetrics.tableCellPadding(isNarrow: false).leading
        )
        XCTAssertGreaterThan(
            MarkdownLayoutMetrics.codeFontScale(isNarrow: true, isFormula: true),
            MarkdownLayoutMetrics.codeFontScale(isNarrow: true, isFormula: false)
        )
    }

    func testNormalizedCodeBadgeRecognizesLanguagesAndFormulas() {
        let latex = MarkdownLayoutMetrics.normalizedCodeBadge("latex")
        XCTAssertEqual(latex.label, "公式 · LaTeX")
        XCTAssertTrue(latex.isFormula)

        let swift = MarkdownLayoutMetrics.normalizedCodeBadge(" SWIFT ")
        XCTAssertEqual(swift.label, "Swift")
        XCTAssertFalse(swift.isFormula)

        let shell = MarkdownLayoutMetrics.normalizedCodeBadge("zsh")
        XCTAssertEqual(shell.label, "Shell")
        XCTAssertFalse(shell.isFormula)

        let empty = MarkdownLayoutMetrics.normalizedCodeBadge(nil)
        XCTAssertEqual(empty.label, "代码")
        XCTAssertFalse(empty.isFormula)
    }

    func testStylizeMathForDisplayTagsFormulaBlocksAndPreservesCurrency() {
        let input = "价格 $5，行内 $E=mc^2$，块公式：\n$$\n\\sum_{i=1}^n i = \\frac{n(n+1)}{2}\n$$"
        let out = MD.stylizeMathForDisplay(input)
        XCTAssertTrue(out.contains("价格 $5"))
        XCTAssertTrue(out.contains("`E=mc^2`"))
        XCTAssertTrue(out.contains("```latex\n\\sum_{i=1}^n i = \\frac{n(n+1)}{2}\n```"))
        XCTAssertEqual(MD.stylizeMathForDisplayCached(input), out)
    }

    func testCitationLinkifiedFormatsProseAndSkipsCodeSpans() {
        let web = [SourceRef(title: "Apple", url: "https://apple.com", snippet: "")]
        let kb = [KnowledgeSourceRef(index: 2, docId: UUID(), docName: "设计规范", excerpt: "正文")]

        let prose = "结论参考[1]与知识库[2]，越界[9]保留；行内代码 `arr[1]` 与代码块：\n```swift\nlet v = arr[1]\n```\n不误伤。"
        let linked = citationLinkified(prose, sources: web, knowledgeSources: kb)

        XCTAssertTrue(linked.contains("[`[1]`](https://apple.com)"))
        XCTAssertTrue(linked.contains("[`[2]`](kown-cite://2)"))
        XCTAssertTrue(linked.contains("越界[9]保留"))
        XCTAssertTrue(linked.contains("`arr[1]`"))
        XCTAssertTrue(linked.contains("let v = arr[1]"))
        XCTAssertFalse(linked.contains("let v = arr[`[1]`]"))
    }

    // MARK: - AnswerCardExportLayout (Round 12)

    func testAnswerCardExportLayoutUsesDuoTwoColumnGrid() {
        XCTAssertEqual(AnswerCardExportLayout.columnsPerRow(panelCount: 1, mode: .direct), 1)
        XCTAssertEqual(AnswerCardExportLayout.columnsPerRow(panelCount: 2, mode: .compare), 2)
        XCTAssertEqual(AnswerCardExportLayout.columnsPerRow(panelCount: 4, mode: .council), 2)

        // 3 张卡片排成 2+1，末张独行自动铺满总宽
        let rows = AnswerCardExportLayout.chunkedRows(["A", "B", "C"], columns: 2)
        XCTAssertEqual(rows, [["A", "B"], ["C"]])

        let totalWidth = AnswerCardExportLayout.rowWidth(panelCount: 3, mode: .council)
        XCTAssertEqual(totalWidth, 694)
        XCTAssertEqual(AnswerCardExportLayout.panelWidth(forRowCount: 2, totalWidth: totalWidth), 340)
        XCTAssertEqual(AnswerCardExportLayout.panelWidth(forRowCount: 1, totalWidth: totalWidth), totalWidth)
    }

    func testAnswerCardExportHighDPIScaleClampsSafely() {
        // 常规移动端长图保持 3× 清晰渲染
        XCTAssertEqual(
            AnswerCardExportLayout.renderScale(for: CGSize(width: 508, height: 1800)),
            3.0,
            accuracy: 0.001
        )
        // 超长会话自动压缩到 16,000px 位图安全上限内，避免空白图
        let tallScale = AnswerCardExportLayout.renderScale(for: CGSize(width: 740, height: 10_000))
        XCTAssertEqual(tallScale, 1.6, accuracy: 0.001)
        XCTAssertLessThanOrEqual(10_000 * tallScale, AnswerCardExportLayout.maxBitmapPixels + 0.01)

        // 异常尺寸回退至首选倍率
        XCTAssertEqual(AnswerCardExportLayout.renderScale(for: .zero), 3.0)
        XCTAssertEqual(AnswerCardExportLayout.renderScale(for: CGSize(width: CGFloat.nan, height: 400)), 3.0)
    }

    func testAnswerCardExportPromptQuoteAndIdentityInference() {
        XCTAssertNil(AnswerCardExportLayout.normalizedPromptQuote(nil))
        XCTAssertNil(AnswerCardExportLayout.normalizedPromptQuote("   \n\t "))
        XCTAssertEqual(AnswerCardExportLayout.normalizedPromptQuote("  如何优化 iPhone Duo 排版？  "), "如何优化 iPhone Duo 排版？")

        let longPrompt = String(repeating: "测", count: AnswerCardExportLayout.maxPromptQuoteChars + 20)
        let quoted = AnswerCardExportLayout.normalizedPromptQuote(longPrompt)
        XCTAssertEqual(quoted?.count, AnswerCardExportLayout.maxPromptQuoteChars + 1)
        XCTAssertTrue(quoted?.hasSuffix("…") == true)

        XCTAssertEqual(
            AnswerCardExportLayout.inferredIdentity(providerName: "Claude", model: "claude-sonnet-4").symbol,
            ProviderKind.anthropic.kownSymbol
        )
        XCTAssertEqual(
            AnswerCardExportLayout.inferredIdentity(providerName: "Gemini", model: "gemini-2.5-pro").symbol,
            ProviderKind.gemini.kownSymbol
        )
        XCTAssertEqual(
            AnswerCardExportLayout.inferredIdentity(providerName: "自定义", model: "custom", explicitKind: .appleFM).symbol,
            ProviderKind.appleFM.kownSymbol
        )
    }
}
