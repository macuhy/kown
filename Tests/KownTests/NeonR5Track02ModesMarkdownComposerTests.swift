import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// Neon 5×5 第 02/05 路综合验收单测：
/// 覆盖 Round 1（速览语义精准度、方案选型防假共识、条件/辩证句防假分歧、分歧差异词高亮、评分卡竞赛排名）、
/// Round 2（SyntaxHighlighter 多语言扩展与流式零开销守卫、Markdown 表格提取/CSV 导出、MathFormulaView 宏扩展与畸形公式回退）、
/// Round 3（7 大模式异常诊断恢复元数据、长回答章节导览抽取、结构化 JSON 缺失键诊断、分歧一键追问）、
/// Round 4（摘录实时拼接预览、提示词 `{{变量:默认值}}` 智能预设与高亮预览、多段联合引用、附件批量统计与模型条无障碍文案）、
/// Round 5（Dynamic Type、VoiceOver、Xcode 26.3 CI 红线与 1MB 栈深守卫）。
@MainActor
final class NeonR5Track02ModesMarkdownComposerTests: XCTestCase {

    // MARK: - Helper

    private func makeProvider(
        name: String,
        kind: ProviderKind = .openAICompatible,
        model: String
    ) -> ProviderConfig {
        ProviderConfig(displayName: name, kind: kind, model: model, enabled: true)
    }

    private func makeTurn(
        prompt: String,
        pairs: [(ProviderConfig, String)]
    ) -> Turn {
        var responses: [String: String] = [:]
        var snapshot: [String: ProviderConfig] = [:]
        var order: [String] = []
        for (cfg, text) in pairs {
            let key = cfg.id.uuidString
            responses[key] = text
            snapshot[key] = cfg
            order.append(key)
        }
        return Turn(
            prompt: prompt,
            systemPrompt: "",
            responses: responses,
            errors: [:],
            providerSnapshot: snapshot,
            panelOrder: order
        )
    }

    // MARK: - Round 1: 速览结论引擎、分歧差异高亮与投票评分卡

    func testDecisionPleasantryStrippingEliminatesPoliteOpenersWithoutDroppingStance() throws {
        XCTAssertEqual(
            InlineGlanceBuilder.stripDecisionPleasantries("这是一个很好的问题！不能，常温超过 2 小时容易滋生细菌。"),
            "不能，常温超过 2 小时容易滋生细菌"
        )
        XCTAssertEqual(
            InlineGlanceBuilder.stripDecisionPleasantries("Great question! No, you should discard it."),
            "No, you should discard it"
        )
        // 决策题中「可以 / Yes / Sure」本身属于立场，不得被误剥。
        XCTAssertEqual(
            InlineGlanceBuilder.stripDecisionPleasantries("可以，直接升级没问题。"),
            "可以，直接升级没问题。"
        )

        let gpt = makeProvider(name: "GPT-5", model: "gpt-5")
        let claude = makeProvider(name: "Claude 4", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(
            prompt: "隔夜台面米饭还能吃吗？",
            pairs: [
                (gpt, "好问题！不能，常温超过 2 小时容易滋生毒素。"),
                (claude, "简单来说，不能吃，加热无法去除耐热毒素。")
            ]
        )
        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertFalse(data.hasDisagreement)
        XCTAssertEqual(data.cells.map(\.polarity), [.negative, .negative])
        XCTAssertEqual(data.cells.map(\.verdictWord), ["不能", "不能"])
    }

    func testConditionalAndDialecticalAnswersResolveToCautiousWithoutFalseDisagreement() throws {
        XCTAssertTrue(InlineGlanceBuilder.detectConditionalOrDialecticalStance(in: "如果预算充足就推荐，否则不建议。"))
        XCTAssertTrue(InlineGlanceBuilder.detectConditionalOrDialecticalStance(in: "一方面性能提升很大，另一方面维护成本上升。"))
        XCTAssertTrue(InlineGlanceBuilder.detectConditionalOrDialecticalStance(in: "If throughput matters most, yes; otherwise no."))
        XCTAssertTrue(InlineGlanceBuilder.detectConditionalOrDialecticalStance(in: "There are clear pros and cons depending on team size."))

        let m1 = makeProvider(name: "GPT", model: "gpt-5")
        let m2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(
            prompt: "小团队现在建议上微服务吗？",
            pairs: [
                (m1, "如果团队超过 30 人且独立部署需求强烈就推荐，否则不建议过早拆分。"),
                (m2, "一方面微服务利于团队解耦，另一方面运维与排查复杂度会明显上升，需按业务阶段权衡。")
            ]
        )
        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertFalse(data.hasDisagreement, "两家同为条件/辩证谨慎立场，不应误报为分歧")
        XCTAssertEqual(data.cells.map(\.polarity), [.cautious, .cautious])
        XCTAssertEqual(data.majorityVerdictWord, "慎选")
    }

    func testChoiceSelectionPromptDetectsDistinctSchemesAndPreventsFalseConsensus() throws {
        let options1 = InlineGlanceBuilder.extractChoiceOptions(from: "高并发缓存用 Redis 还是 Memcached 更好？")
        XCTAssertEqual(options1, ["Redis", "Memcached"])

        let options2 = InlineGlanceBuilder.extractChoiceOptions(from: "PostgreSQL vs MySQL for analytics?")
        XCTAssertEqual(options2, ["PostgreSQL", "MySQL"])

        let gpt = makeProvider(name: "GPT", model: "gpt-5")
        let claude = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let gemini = makeProvider(name: "Gemini", kind: .gemini, model: "gemini-2.5")
        let turn = makeTurn(
            prompt: "高并发缓存用 Redis 还是 Memcached 更好？",
            pairs: [
                (gpt, "推荐使用 Redis，数据结构丰富且支持持久化。"),
                (claude, "首选 Redis，生态与集群方案更成熟。"),
                (gemini, "更推荐 Memcached，多线程纯 KV 内存利用率高。")
            ]
        )
        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertTrue(data.hasDisagreement, "不同模型推荐不同方案，必须识别分歧而非误报一致推荐")
        XCTAssertEqual(data.majorityVerdictWord, "Redis")
        XCTAssertEqual(data.majorityCount, 2)
        XCTAssertEqual(data.minorityCells.count, 1)
        XCTAssertEqual(data.minorityCells.first?.verdictWord, "Memcached")
        XCTAssertEqual(data.headline(anonymous: false), "2 个说Redis，Gemini 说Memcached")
    }

    func testNumericDivergenceExtractionSurfacesQuantifiedGap() {
        let topic = InlineGlanceBuilder.extractNumericDivergenceTopic(
            majorityText: "常温下超过 2小时 就会产生明显细菌风险。",
            minorityText: "如果室温较低，4小时 内彻底加热仍可接受。"
        )
        XCTAssertEqual(topic, "分歧：数值判断（2小时 vs 4小时）")

        let pctTopic = InlineGlanceBuilder.extractNumericDivergenceTopic(
            majorityText: "缓存命中率通常只能达到 35%。",
            minorityText: "开启预热后可以稳定在 85%。"
        )
        XCTAssertEqual(pctTopic, "分歧：数值判断（35% vs 85%）")
    }

    func testConsensusDifferenceHighlighterExtractsContrastTermsAndBuildsReport() {
        let point = ConsensusDisagreement(
            point: "缓存选型与延迟上限",
            positions: [
                .init(model: "GPT", stance: "推荐使用 Redis，P99 延迟约 10ms，支持持久化。"),
                .init(model: "Claude", stance: "不建议引入持久化，Memcached 延迟低至 2ms。")
            ]
        )
        let terms = ConsensusDifferenceHighlighter.extractKeyTerms(for: point, maxTerms: 6)
        XCTAssertTrue(terms.contains("10ms") || terms.contains("2ms"))
        XCTAssertTrue(terms.contains("Redis") || terms.contains("Memcached") || terms.contains("不建议"))

        let highlighted = ConsensusDifferenceHighlighter.highlightedStance(
            point.positions[0].stance,
            terms: terms,
            highlightColor: .orange
        )
        XCTAssertEqual(String(highlighted.characters), point.positions[0].stance)

        let analysis = ConsensusAnalysis(
            agreements: ["都需要关注内存淘汰策略"],
            disagreements: [],
            agreementScore: 62,
            disagreementPoints: [point]
        )
        let report = ConsensusDifferenceHighlighter.fullReportMarkdown(for: analysis)
        XCTAssertTrue(report.contains("一致度 62%"))
        XCTAssertTrue(report.contains("缓存选型与延迟上限"))
        XCTAssertTrue(report.contains("GPT"))
    }

    func testVoteResultsMetricsHandlesCompetitionTieRankingAndDimensionLeaders() {
        let vote = CouncilVote(
            scores: [
                "a": .init(accuracy: 9, completeness: 9, actionability: 8, clarity: 10), // 36
                "b": .init(accuracy: 10, completeness: 8, actionability: 9, clarity: 9), // 36 (tie #1)
                "c": .init(accuracy: 8, completeness: 7, actionability: 8, clarity: 8)   // 31 (#3)
            ],
            rationale: "A 与 B 表现并列第一，各自在清晰度与准确度领先。"
        )
        let names = ["a": "Alpha", "b": "Beta", "c": "Gamma"]

        let ranked = VoteResultsMetrics.rankedEntries(vote: vote, names: names)
        XCTAssertEqual(ranked.map(\.name), ["Alpha", "Beta", "Gamma"])
        XCTAssertEqual(ranked.map(\.rank), [1, 1, 3])
        XCTAssertEqual(ranked.map(\.isTiedForFirst), [true, true, false])
        XCTAssertEqual(ranked.map(\.gapFromLeader), [0, 0, 5])
        XCTAssertEqual(ranked[0].percentage, 90)

        let leaders = VoteResultsMetrics.dimensionLeaders(in: ranked)
        XCTAssertEqual(leaders?.accuracy, 10)
        XCTAssertEqual(leaders?.clarity, 10)
        XCTAssertEqual(leaders?.hasSpreadAccuracy, true)

        let lead = VoteResultsMetrics.leadSummary(for: ranked)
        XCTAssertEqual(lead, "Alpha、Beta 并列第 1（36/40）")

        let exported = VoteResultsMetrics.exportSummary(vote: vote, names: names)
        XCTAssertTrue(exported.contains("#1 Alpha：36/40"))
        XCTAssertTrue(exported.contains("#3 Gamma：31/40"))
    }

    // MARK: - Round 2: SyntaxHighlighter、Markdown 表格与 MathFormulaView

    func testSyntaxHighlighterSupportsExpandedLanguagesAndGuardsStreamingAndCache() {
        SyntaxHighlighter.resetCacheForTesting()
        XCTAssertTrue(SyntaxHighlighter.supportsLanguage("sql"))
        XCTAssertTrue(SyntaxHighlighter.supportsLanguage("postgresql"))
        XCTAssertTrue(SyntaxHighlighter.supportsLanguage("dockerfile"))
        XCTAssertTrue(SyntaxHighlighter.supportsLanguage("graphql"))
        XCTAssertTrue(SyntaxHighlighter.supportsLanguage("html"))
        XCTAssertTrue(SyntaxHighlighter.supportsLanguage("css"))
        XCTAssertFalse(SyntaxHighlighter.supportsLanguage("nonexistent_lang_xyz"))

        // 流式态或未闭合代码块或超长代码块必须跳过内联高亮（零开销纯文本）。
        XCTAssertFalse(SyntaxHighlighter.canHighlightInMarkdown(code: "let x = 1", isStreaming: true, isClosed: true))
        XCTAssertFalse(SyntaxHighlighter.canHighlightInMarkdown(code: "let x = 1", isStreaming: false, isClosed: false))
        XCTAssertTrue(SyntaxHighlighter.canHighlightInMarkdown(code: "let x = 1", isStreaming: false, isClosed: true))
        let huge = String(repeating: "a", count: SyntaxHighlighter.inlineHighlightMaxChars + 1)
        XCTAssertFalse(SyntaxHighlighter.canHighlightInMarkdown(code: huge, isStreaming: false, isClosed: true))

        let sql = "SELECT id, name FROM users WHERE active = true -- filter"
        let first = SyntaxHighlighter.highlightCached(sql, language: "sql", colorScheme: .dark)
        XCTAssertEqual(String(first.characters), sql)
        XCTAssertEqual(SyntaxHighlighter.cacheCountForTesting, 1)
        _ = SyntaxHighlighter.highlightCached(sql, language: "sql", colorScheme: .dark)
        XCTAssertEqual(SyntaxHighlighter.cacheCountForTesting, 1, "同内容同语言同配色应命中 LRU 缓存")
    }

    func testMarkdownTableExtractorParsesTablesSkipsCodeFencesAndEscapesCSV() {
        let md = """
        前置说明

        ```markdown
        | Fake | Table |
        | --- | --- |
        | 1 | 2 |
        ```

        | 模型 | 延迟 (ms) | 备注 |
        | :--- | ---: | :--- |
        | GPT-5 | 420 | 综合均衡, 响应快 |
        | Claude 4 | 380 | "代码"质量突出 |
        """
        let tables = MarkdownTableExtractor.extractTables(from: md)
        XCTAssertEqual(tables.count, 1, "代码围栏内的伪表格必须被跳过")
        let table = tables[0]
        XCTAssertEqual(table.columnCount, 3)
        XCTAssertEqual(table.bodyRowCount, 2)
        XCTAssertEqual(table.headers, ["模型", "延迟 (ms)", "备注"])
        XCTAssertTrue(table.csvText.contains("\"综合均衡, 响应快\""), "含逗号单元格必须按 RFC 4180 加引号转义")
        XCTAssertTrue(table.csvText.contains("\"\"\"代码\"\"质量突出\""), "含双引号单元格必须按 RFC 4180 双写引号")
    }

    func testMathFormulaParserSupportsExtendedMacrosAndDiagnosticsCatchesMalformedLatex() {
        // 扩展宏解析：boxed / overset / xrightarrow / pmod / coloneqq / top-level \\
        let boxed = MathFormulaParser.parse(#"\boxed{E = mc^2}"#)
        if case .accent(let kind, _) = boxed {
            XCTAssertEqual(kind, .boxed)
        } else {
            XCTFail("Expected .accent(.boxed), got \(boxed)")
        }

        let stacked = MathFormulaParser.parse(#"\overset{\text{def}}{=}"#)
        if case .stacked(_, let above, let below) = stacked {
            XCTAssertNotNil(above)
            XCTAssertNil(below)
        } else {
            XCTFail("Expected .stacked node, got \(stacked)")
        }

        let multiLine = MathFormulaParser.parse(#"a = b \\ c = d"#)
        if case .matrix(let kind, let rows) = multiLine {
            XCTAssertEqual(kind, .aligned)
            XCTAssertEqual(rows.count, 2)
        } else {
            XCTFail("Expected aligned multi-line matrix, got \(multiLine)")
        }

        // 合法公式通过诊断
        let validReport = MathFormulaDiagnostics.validate(#"\frac{1}{2} + \sum_{i=1}^{n} x_i"#)
        XCTAssertTrue(validReport.isValid)
        XCTAssertFalse(validReport.shouldFallbackToSource)

        // 未闭合花括号 & 环境不匹配触发容错回退
        let unclosedBrace = MathFormulaDiagnostics.validate(#"\frac{1}{2 + {x}"#)
        XCTAssertFalse(unclosedBrace.isValid)
        XCTAssertTrue(unclosedBrace.shouldFallbackToSource)

        let mismatchedEnv = MathFormulaDiagnostics.validate(#"\begin{pmatrix} 1 & 2 \end{bmatrix}"#)
        XCTAssertFalse(mismatchedEnv.isValid)
        XCTAssertTrue(mismatchedEnv.shouldFallbackToSource)

        // 深层嵌套防栈溢出护栏
        let deepBraces = String(repeating: "{", count: 70) + "x" + String(repeating: "}", count: 70)
        let deepReport = MathFormulaDiagnostics.validate(deepBraces)
        XCTAssertTrue(deepReport.shouldFallbackToSource)
        _ = MathFormulaParser.parse(deepBraces) // 必须安全返回，绝不栈溢出
    }

    // MARK: - Round 3: 7 大模式错误恢复、长回答章节导览、结构化校验与分歧追问

    func testResponseErrorDiagnosisClassifiesRetryabilityAndRecoveryHints() {
        let rateLimit = ResponseCardMetrics.diagnoseError("HTTP 429 Too Many Requests")
        XCTAssertEqual(rateLimit.httpStatus, 429)
        XCTAssertTrue(rateLimit.isRetryable)

        let authFail = ResponseCardMetrics.diagnoseError("HTTP 401 Unauthorized: invalid api key")
        XCTAssertEqual(authFail.httpStatus, 401)
        XCTAssertFalse(authFail.isRetryable)

        let timeout = ResponseCardMetrics.diagnoseError("The request timed out after 60s")
        XCTAssertTrue(timeout.isRetryable)

        let contextExceeded = ResponseCardMetrics.diagnoseError("maximum context length exceeded")
        XCTAssertFalse(contextExceeded.isRetryable)
    }

    func testLongAnswerSectionExtractorSkipsCodeCommentsAndTriggersOutlineThreshold() {
        let shortDoc = "## 标题一\n短内容\n## 标题二\n短内容"
        XCTAssertFalse(LongAnswerSectionExtractor.shouldShowOutline(for: shortDoc))

        let filler = String(repeating: "这是详细论证正文内容，用来模拟长回答章节段落。", count: 25)
        let longDoc = """
        ## 背景与目标
        \(filler)

        ```python
        # 这是代码注释不是章节标题
        def hello():
            pass
        ```

        ### 方案对比与实施
        \(filler)

        ## 风险与结论
        \(filler)
        """
        XCTAssertTrue(LongAnswerSectionExtractor.shouldShowOutline(for: longDoc))
        let sections = LongAnswerSectionExtractor.extractSections(from: longDoc)
        XCTAssertEqual(sections.map(\.title), ["背景与目标", "方案对比与实施", "风险与结论"])
        XCTAssertEqual(sections.map(\.level), [2, 3, 2])
    }

    func testStructuredValidationDiagnosticsIdentifiesMissingRequiredKeysAndMinifiedJSON() {
        let schema = """
        {
          "summary": "一句话总结",
          "score": 0,
          "tags": ["标签"]
        }
        """

        let partial = #"{"summary": "ok", "score": 9}"#
        let partialDiag = StructuredValidationDiagnostics.analyze(rawText: partial, schema: schema)
        XCTAssertFalse(partialDiag.isValid)
        XCTAssertEqual(partialDiag.missingRequiredKeys, ["tags"])
        XCTAssertEqual(partialDiag.keyCount, 2)
        XCTAssertNotNil(partialDiag.minifiedJSON)

        let full = #"{"summary": "ok", "score": 9, "tags": ["swift"]}"#
        let fullDiag = StructuredValidationDiagnostics.analyze(rawText: full, schema: schema)
        XCTAssertTrue(fullDiag.isValid)
        XCTAssertTrue(fullDiag.missingRequiredKeys.isEmpty)
        XCTAssertEqual(fullDiag.keyCount, 3)
        XCTAssertEqual(fullDiag.minifiedJSON?.contains("\n"), false)
    }

    func testInlineGlanceDisagreementFollowUpPromptIncludesAllStances() throws {
        let gpt = makeProvider(name: "GPT-5", model: "gpt-5")
        let claude = makeProvider(name: "Claude 4", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(
            prompt: "隔夜饭还能吃吗？",
            pairs: [
                (gpt, "不能，超过 2 小时滋生毒素。"),
                (claude, "能吃，彻底加热就行。")
            ]
        )
        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        let followUp = InlineGlanceBuilder.disagreementFollowUpPrompt(for: data, anonymous: false)
        XCTAssertTrue(followUp.contains("隔夜饭还能吃吗？"))
        XCTAssertTrue(followUp.contains("GPT"))
        XCTAssertTrue(followUp.contains("Claude"))
        XCTAssertTrue(followUp.contains("异议"))
    }

    // MARK: - Round 4: 摘录拼接预览、提示词智能默认值高亮、多段联合引用与输入坞附件/模型条

    func testClipStitchPreviewBuilderComputesStatsAndComposesAttributedOrPlainMarkdown() {
        let tid = UUID()
        let clips = [
            ClippedSnippet(id: "c1", turnID: tid, providerID: "p1", modelName: "GPT-5", text: "采用事件驱动解耦核心链路。", isCodeBlock: false),
            ClippedSnippet(id: "c2", turnID: tid, providerID: "p2", modelName: "Claude 4", text: "let queue = AsyncStream<Int> { _ in }", isCodeBlock: true),
            ClippedSnippet(id: "c3", turnID: tid, providerID: "p1", modelName: "GPT-5", text: "补充灰度发布与回滚预案。", isCodeBlock: false)
        ]
        let stats = ClipStitchPreviewBuilder.stats(for: clips)
        XCTAssertEqual(stats.clipCount, 3)
        XCTAssertEqual(stats.uniqueModelCount, 2)
        XCTAssertEqual(stats.codeBlockCount, 1)
        XCTAssertGreaterThan(stats.totalChars, 30)

        let withHeaders = ClipStitchPreviewBuilder.composeMarkdown(clips: clips, includeModelHeaders: true)
        XCTAssertTrue(withHeaders.contains("### 1. GPT-5"))
        XCTAssertTrue(withHeaders.contains("### 2. Claude 4"))
        XCTAssertTrue(withHeaders.contains("```"))

        let plain = ClipStitchPreviewBuilder.composeMarkdown(clips: clips, includeModelHeaders: false)
        XCTAssertFalse(plain.contains("### 1."))
        XCTAssertTrue(plain.contains("采用事件驱动解耦核心链路。"))
    }

    func testPromptVariableEngineExtractsExplicitAndSmartDefaultsAndHighlightsPreview() {
        let body = "请用{{语言}}写一份面向{{受众:技术负责人}}的{{主题}}评审，语气保持{{语气=专业简洁}}。"
        let specs = PromptVariableEngine.extractVariables(from: body)
        XCTAssertEqual(specs.map(\.name), ["语言", "受众", "主题", "语气"])
        XCTAssertEqual(specs[0].suggestedDefault, "中文")
        XCTAssertFalse(specs[0].quickOptions.isEmpty)
        XCTAssertEqual(specs[1].explicitDefault, "技术负责人")
        XCTAssertEqual(specs[3].explicitDefault, "专业简洁")

        var values = PromptVariableEngine.initialValues(for: specs)
        XCTAssertEqual(values["受众"], "技术负责人")
        XCTAssertEqual(values["语气"], "专业简洁")
        XCTAssertEqual(PromptVariableEngine.unfilledCount(specs: specs, values: values), 2)

        values = PromptVariableEngine.fillMissingWithDefaults(specs: specs, current: values)
        XCTAssertEqual(values["语言"], "中文")
        XCTAssertEqual(PromptVariableEngine.unfilledCount(specs: specs, values: values), 1)

        values["主题"] = "Swift 6 迁移"
        let rendered = PromptVariableEngine.render(body: body, values: values)
        XCTAssertEqual(rendered, "请用中文写一份面向技术负责人的Swift 6 迁移评审，语气保持专业简洁。")

        let preview = PromptVariableEngine.highlightedPreview(body: body, values: values)
        XCTAssertEqual(String(preview.characters), rendered)
    }

    func testQuoteReplySheetMergesMultiSelectedParagraphsInDocumentOrder() {
        let paragraphs = ["第一段背景。", "第二段论证。", "第三段结论。"]
        let merged = QuoteReplySheet.mergeSelectedParagraphs(paragraphs, indices: [2, 0])
        XCTAssertEqual(merged, "第一段背景。\n\n第三段结论。")
        XCTAssertEqual(QuoteReplySheet.mergeSelectedParagraphs(paragraphs, indices: []), "")
    }

    func testComposerAttachmentBatchSummaryAndProviderChipAccessibilityLabel() {
        let file = Attachment.file(.init(id: UUID(), name: "main.swift", content: "let x = 1", byteCount: 2048, url: URL(fileURLWithPath: "/tmp/main.swift")))
        let pdf = Attachment.pdf(.init(id: UUID(), name: "spec.pdf", extractedText: "hi", pageCount: 3, byteCount: 4096, url: URL(fileURLWithPath: "/tmp/spec.pdf")))
        XCTAssertEqual(ComposerSupport.totalAttachmentBytes([file, pdf]), 6144)
        XCTAssertEqual(ComposerSupport.attachmentBatchSummary([file, pdf]), "2 附件 · 6.0 KB")

        let a11y = ActiveProviderBarLayout.providerChipAccessibilityLabel(
            displayName: "Claude",
            model: "models/claude-sonnet-4",
            slotTag: "A",
            isChair: true,
            isSummary: false,
            interactive: true
        )
        XCTAssertEqual(a11y, "槽位 A，Claude，claude-sonnet-4，主席，可点击切换")
    }

    // MARK: - Round 5: 栈深、Bundle.module 与并发红线源码护栏

    func testTrack02ModifiedSourcesComplyWithCIRedlinesAndStackDepthLimits() throws {
        let repoRoot = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()

        let auditedFiles = [
            "Sources/Kown/Views/Modes/TurnGlanceInlinePreview.swift",
            "Sources/Kown/Views/ConsensusPanel.swift",
            "Sources/Kown/Views/DisagreementRadarView.swift",
            "Sources/Kown/Views/VoteResultsCard.swift",
            "Sources/Kown/Views/SyntaxHighlighter.swift",
            "Sources/Kown/Views/MarkdownText.swift",
            "Sources/Kown/Views/MathFormulaView.swift",
            "Sources/Kown/Views/Modes/TurnComponents.swift",
            "Sources/Kown/Views/Modes/CouncilTurnsView.swift",
            "Sources/Kown/Views/Modes/CompareTurnsView.swift",
            "Sources/Kown/Views/Modes/DebateTurnsView.swift",
            "Sources/Kown/Views/Modes/TournamentTurnsView.swift",
            "Sources/Kown/Views/Modes/StructuredTurnsView.swift",
            "Sources/Kown/Views/Modes/DirectTurnsView.swift",
            "Sources/Kown/Views/RelayStagesView.swift",
            "Sources/Kown/Views/ResponseColumnView.swift",
            "Sources/Kown/Views/ClipAndStitchBarView.swift",
            "Sources/Kown/Views/PromptInsertSheet.swift",
            "Sources/Kown/Views/QuoteReplySheet.swift",
            "Sources/Kown/Views/InputBarView.swift",
            "Sources/Kown/Views/ActiveProviderBar.swift"
        ]

        for relPath in auditedFiles {
            let fileURL = repoRoot.appendingPathComponent(relPath)
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            let codeOnly = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.stripAllComments(from: source)
            XCTAssertFalse(codeOnly.contains("Bundle.module"), "\(relPath) 严禁使用 Bundle.module")

            let report = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.scan(
                source: source,
                relativePath: relPath
            )
            XCTAssertLessThanOrEqual(
                report.maxChain?.count ?? 0,
                12,
                "\(relPath) 修饰符链超过全仓安全阈值"
            )
            XCTAssertLessThanOrEqual(
                report.maxPresentationChain?.presentationModifiers.count ?? 0,
                2,
                "\(relPath) 单段连续弹窗修饰符应 ≤ 2"
            )
        }
    }
}
