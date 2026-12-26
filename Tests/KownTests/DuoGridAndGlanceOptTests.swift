import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 覆盖 Track 4：
/// - `AdaptivePanelGrid` 注入 `chatColumnWidth` 首帧零跳变（Duo 7.6" 内屏首帧即 2 列）
/// - 「一眼看结论」转折子句加权极性识别（先抑后扬 / 先扬后抑 / 跨句转折 / 英文转折 / 伪否定屏蔽）
/// - 围栏代码块完整剥离与纯代码回答清晰标签（防源码关键字污染极性）
/// - 英文结论完整词保留（避免 4 字符腰斩）
/// - `GlanceVerdictStore` 内容指纹失效校验、后台防抖异步写盘与 v1 兼容加载
/// - `TurnGlanceInlinePreview` 超时/报错槽位标注与主席综合/裁判结论徽标
/// - `GlancePosterShareSheetView` 深色模式高对比前景色策略（防黑底黑字）
@MainActor
final class DuoGridAndGlanceOptTests: XCTestCase {

    // MARK: - Helpers

    private func makeProvider(
        name: String,
        kind: ProviderKind = .openAICompatible,
        model: String
    ) -> ProviderConfig {
        ProviderConfig(displayName: name, kind: kind, model: model, enabled: true)
    }

    private func makeTurn(
        prompt: String,
        pairs: [(ProviderConfig, String)],
        errors: [String: String] = [:],
        chairConfig: ProviderConfig? = nil,
        chairSummary: String? = nil,
        compareVerdict: CompareVerdict? = nil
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
        if let chairConfig {
            snapshot[chairConfig.id.uuidString] = chairConfig
        }
        return Turn(
            prompt: prompt,
            systemPrompt: "",
            responses: responses,
            errors: errors,
            chairProviderID: chairConfig?.id.uuidString,
            chairSummary: chairSummary,
            providerSnapshot: snapshot,
            panelOrder: order,
            compareVerdict: compareVerdict
        )
    }

    // MARK: - 1. AdaptivePanelGrid 首帧零跳变

    func testAdaptivePanelGridFirstFrameUsesChatColumnWidthForDuoTwoColumns() {
        // Duo 7.6" 内屏（626 / 669 / 760 / 890pt）在首帧 measuredWidth == 0 时，直接依据 chatColumnWidth 估算可用宽得 2 列。
        for chatWidth: CGFloat in [626, 669, 760, 890] {
            let effective = AdaptivePanelGrid<EmptyView>.effectiveWidth(
                measuredWidth: 0,
                chatColumnWidth: chatWidth
            )
            XCTAssertEqual(effective, chatWidth - AdaptivePanelGrid<EmptyView>.fallbackHorizontalInset, accuracy: 0.01)

            let metrics = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
                panelsPerRow: 0,
                measuredWidth: 0,
                minColumnWidth: 540,
                dualColumnThreshold: AdaptivePanelGrid<EmptyView>.duoDualColumnMinWidth,
                spacing: 14,
                panelCount: 4,
                chatColumnWidth: chatWidth
            )
            XCTAssertEqual(metrics.columnCount, 2, "Duo 内屏 chatColumnWidth=\(chatWidth) 首帧应直接得 2 列")
            XCTAssertTrue(metrics.usesDualColumnCreaseGutter)
            XCTAssertGreaterThanOrEqual(metrics.estimatedColumnWidth, AdaptivePanelGrid<EmptyView>.panelMinimumWidth)
        }

        // 外屏紧凑列宽（420pt）首帧依然保持单列。
        let outerMetrics = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
            panelsPerRow: 0,
            measuredWidth: 0,
            minColumnWidth: 540,
            dualColumnThreshold: AdaptivePanelGrid<EmptyView>.duoDualColumnMinWidth,
            spacing: 14,
            panelCount: 4,
            chatColumnWidth: 420
        )
        XCTAssertEqual(outerMetrics.columnCount, 1)

        // 一旦 onGeometryChange 上报了实测宽度，优先采用实测宽度而非估算值。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.effectiveWidth(measuredWidth: 642, chatColumnWidth: 669),
            642,
            accuracy: 0.01
        )
        // 两者都为 0 时回落到 0（保持单列兼容行为）。
        XCTAssertEqual(
            AdaptivePanelGrid<EmptyView>.effectiveWidth(measuredWidth: 0, chatColumnWidth: 0),
            0,
            accuracy: 0.01
        )
    }

    // MARK: - 2. 转折子句加权极性识别（先扬后抑 / 先抑后扬 / 跨句 / 英文 / 伪否定）

    func testConcessivePivotNegativeVerdictInExtractorAndInlinePreview() throws {
        let prompt = "米饭在台面放了一整晚，还能吃吗？"
        let textA = "虽然有人觉得能吃，但我强烈建议不能吃，耐热毒素加热也去不掉。"
        let textB = "虽然表面看不出变质，不过实际上很不安全，千万不要吃。"

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: prompt,
            entries: [
                GlanceResponseEntry(providerName: "OpenAI", modelName: "gpt-4o", responseText: textA),
                GlanceResponseEntry(providerName: "Anthropic", modelName: "claude-sonnet-4", responseText: textB)
            ],
            anonymizeLabels: true
        )
        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["不能", "不能"])
        XCTAssertTrue(summary.isUnanimous)

        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-sonnet-4")
        let turn = makeTurn(prompt: prompt, pairs: [(p1, textA), (p2, textB)])
        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(inline.cells.map(\.polarity), [.negative, .negative])
        XCTAssertEqual(inline.cells.map(\.verdictWord), ["不能", "不能"])
    }

    func testConcessivePivotAffirmativeVerdictInExtractorAndInlinePreview() throws {
        let prompt = "这个工具新版还能用吗？"
        let textA = "虽然过去不能用，但新版已经完全能用，稳定性也明显提升。"
        let textB = "尽管旧版曾多次报错无法使用，然而今年更新后已经可以放心用了。"

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: prompt,
            entries: [
                GlanceResponseEntry(providerName: "OpenAI", modelName: "gpt-4o", responseText: textA),
                GlanceResponseEntry(providerName: "Anthropic", modelName: "claude-sonnet-4", responseText: textB)
            ],
            anonymizeLabels: true
        )
        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["能", "能"])
        XCTAssertTrue(summary.isUnanimous)

        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-sonnet-4")
        let turn = makeTurn(prompt: prompt, pairs: [(p1, textA), (p2, textB)])
        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(inline.cells.map(\.polarity), [.affirmative, .affirmative])
        XCTAssertEqual(inline.cells.map(\.verdictWord), ["能", "能"])
    }

    func testCrossSentenceConcessivePivotResolvesToPostPivotConclusion() throws {
        let prompt = "这套框架现在还能用吗？"
        let textA = "虽然早期版本存在不少缺陷，当时确实不能用于生产。但是最新 2.0 版本已经彻底修复，完全能用。"
        let textB = "不能用，维护已经停止。"

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: prompt,
            entries: [
                GlanceResponseEntry(providerName: "A", modelName: "m1", responseText: textA),
                GlanceResponseEntry(providerName: "B", modelName: "m2", responseText: textB)
            ]
        )
        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["能", "不能"])

        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-sonnet-4")
        let turn = makeTurn(prompt: prompt, pairs: [(p1, textA), (p2, textB)])
        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(inline.cells.map(\.polarity), [.affirmative, .negative])
        XCTAssertEqual(inline.cells.map(\.verdictWord), ["能", "不能"])
    }

    func testEnglishConcessivePivotClausesWeightedCorrectly() throws {
        let prompt = "Can we deploy this service to production?"
        let posText = "Although some people think it cannot handle load, however the new build is completely safe and recommended."
        let negText = "Although it looks fine in demos, actually you should avoid it because it is not safe."

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: prompt,
            entries: [
                GlanceResponseEntry(providerName: "OpenAI", modelName: "gpt-4o", responseText: posText),
                GlanceResponseEntry(providerName: "Anthropic", modelName: "claude-4", responseText: negText)
            ]
        )
        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["Yes", "No"])

        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(prompt: prompt, pairs: [(p1, posText), (p2, negText)])
        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(inline.cells.map(\.polarity), [.affirmative, .negative])
        XCTAssertEqual(inline.cells.map(\.verdictWord), ["Yes", "No"])
    }

    func testPseudoNegationsDoNotTriggerFalseNegative() throws {
        let prompt = "这款产品现在值得入手吗？"
        let textA = "不要担心，这款产品安全可靠，非常值得入手。"
        let textB = "不难发现，其实它的综合体验相当出色，强烈推荐购买。"

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: prompt,
            entries: [
                GlanceResponseEntry(providerName: "OpenAI", modelName: "gpt-4o", responseText: textA),
                GlanceResponseEntry(providerName: "Anthropic", modelName: "claude-4", responseText: textB)
            ]
        )
        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["值得", "值得"])

        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(prompt: prompt, pairs: [(p1, textA), (p2, textB)])
        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(inline.cells.map(\.polarity), [.affirmative, .affirmative])
        XCTAssertEqual(inline.cells.map(\.verdictWord), ["值得", "值得"])
    }

    // MARK: - 3. 代码块完整剥离 & 纯代码回答防极性误判

    func testFencedCodeBlockStrippingPreventsKeywordPollution() throws {
        let prompt = "推荐使用 Swift Actor 处理共享状态吗？"
        let withCode = """
        推荐直接采用 Actor 隔离共享状态。示例代码：
        ```swift
        actor Counter {
            // do not mutate outside actor; unsafe if bypassed; 不能直接跨线程访问
            var value = 0
        }
        ```
        """
        let plain = "推荐使用 Actor，编译期就能检查数据竞争。"

        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(prompt: prompt, pairs: [(p1, withCode), (p2, plain)])

        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(inline.cells.map(\.polarity), [.affirmative, .affirmative])
        XCTAssertEqual(inline.cells.map(\.verdictWord), ["建议", "建议"])
        XCTAssertFalse(inline.cells[0].rationale.contains("actor Counter"))
        XCTAssertFalse(inline.cells[0].rationale.contains("unsafe"))

        let summary = GlanceVerdictExtractor.extractInstant(from: turn)
        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["推荐", "推荐"])
    }

    func testPureCodeResponseExtractsCleanCodeLabelWithoutFalsePolarity() throws {
        let prompt = "写一个 Swift 防抖函数"
        let swiftCode = """
        ```swift
        // do not call on background thread; unsafe without lock; 不能重复触发
        func debounce(delay: Duration, action: @escaping () -> Void) {}
        ```
        """
        let pythonCode = """
        ```python
        # not recommended to block event loop
        def debounce(wait):
            return None
        ```
        """

        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(prompt: prompt, pairs: [(p1, swiftCode), (p2, pythonCode)])

        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(inline.cells.map(\.polarity), [.neutral, .neutral])
        XCTAssertEqual(inline.cells.map(\.verdictWord), ["代码方案", "代码方案"])
        XCTAssertTrue(inline.cells[0].rationale.contains("Swift"))
        XCTAssertTrue(inline.cells[1].rationale.contains("Python"))
        XCTAssertFalse(inline.cells[0].rationale.contains("func debounce"))

        let summary = GlanceVerdictExtractor.extractInstant(from: turn)
        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["代码方案", "代码方案"])
        XCTAssertTrue(summary.cards[0].oneLineReason.contains("Swift"))
    }

    // MARK: - 4. 英文结论完整词提取（避免 4 字符腰斩）

    func testEnglishNeutralVerdictPreservesCompleteWordWithoutFourCharChopping() throws {
        let prompt = "Which database fits transactional workloads?"
        let ansA = "PostgreSQL offers strong ACID guarantees and rich indexing."
        let ansB = "Use TypeScript with Prisma for end-to-end schema safety."

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: prompt,
            entries: [
                GlanceResponseEntry(providerName: "OpenAI", modelName: "gpt-4o", responseText: ansA),
                GlanceResponseEntry(providerName: "Anthropic", modelName: "claude-4", responseText: ansB)
            ]
        )
        XCTAssertEqual(summary.cards[0].heroVerdict, "PostgreSQL")
        XCTAssertEqual(summary.cards[1].heroVerdict, "TypeScript")

        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(prompt: prompt, pairs: [(p1, ansA), (p2, ansB)])
        let inline = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(inline.cells[0].verdictWord, "PostgreSQL")
        XCTAssertEqual(inline.cells[1].verdictWord, "TypeScript")
    }

    // MARK: - 5. GlanceVerdictStore 内容指纹失效 & 后台防抖写盘 & v1 兼容

    func testGlanceVerdictStoreFingerprintInvalidationOnModelRetry() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-glance-fp-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("glance-verdicts.json")

        let turnID = UUID()
        let pA = UUID()
        let pB = UUID()
        let prompt = "米饭隔夜还能吃吗？"

        let entriesV1 = [
            GlanceResponseEntry(id: pA, providerName: "OpenAI", modelName: "gpt-4o", responseText: "不能吃，超过 2 小时有风险。"),
            GlanceResponseEntry(id: pB, providerName: "Anthropic", modelName: "claude-4", responseText: "能吃，彻底加热就行。")
        ]
        // 单卡重试/换模型重答后，turnID 不变但回答内容变化。
        let entriesV2 = [
            GlanceResponseEntry(id: pA, providerName: "OpenAI", modelName: "gpt-4o", responseText: "不能吃，超过 2 小时有风险。"),
            GlanceResponseEntry(id: pB, providerName: "DeepSeek", modelName: "deepseek-r1", responseText: "不能吃，耐热毒素无法消除。")
        ]

        let fp1 = GlanceVerdictExtractor.contentFingerprint(prompt: prompt, entries: entriesV1)
        let fp2 = GlanceVerdictExtractor.contentFingerprint(prompt: prompt, entries: entriesV2)
        XCTAssertNotEqual(fp1, fp2)

        var cachedSummary = GlanceVerdictExtractor.extractInstant(turnID: turnID, prompt: prompt, entries: entriesV1)
        cachedSummary.source = .llmRefined

        let store = GlanceVerdictStore(storeURL: fileURL, loadFromDisk: false)
        store.save(cachedSummary, contentFingerprint: fp1)

        // 相同指纹命中缓存；内容变更后指纹不匹配则自动失效返回 nil。
        XCTAssertNotNil(store.summary(for: turnID, expectedFingerprint: fp1))
        XCTAssertNil(store.summary(for: turnID, expectedFingerprint: fp2))

        // 重载新实例后，持久化指纹依然生效。
        let reloaded = GlanceVerdictStore(storeURL: fileURL, loadFromDisk: true)
        XCTAssertEqual(reloaded.fingerprint(for: turnID), fp1)
        XCTAssertNotNil(reloaded.summary(for: turnID, expectedFingerprint: fp1))
        XCTAssertNil(reloaded.summary(for: turnID, expectedFingerprint: fp2))
    }

    func testGlanceVerdictStoreDebouncedAsyncPersistenceWritesInBackground() async throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-glance-debounce-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("glance-verdicts.json")

        let store = GlanceVerdictStore(
            storeURL: fileURL,
            loadFromDisk: false,
            persistDebounceNanoseconds: 60_000_000 // 60ms
        )

        let turnID = UUID()
        var first = GlanceVerdictSummary.riceOvernightSample
        first.turnID = turnID
        first.consensusHeadline = "旧版本摘要"

        var second = GlanceVerdictSummary.riceOvernightSample
        second.turnID = turnID
        second.consensusHeadline = "最新防抖落盘摘要"

        // 连续高频写入应在防抖窗口内合并，且不会立即阻塞当前主线程写盘。
        store.save(first, contentFingerprint: "fp-1")
        store.save(second, contentFingerprint: "fp-2")

        // 等待防抖窗口与后台写盘完成。
        try await Task.sleep(nanoseconds: 220_000_000)

        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        let diskData = try Data(contentsOf: fileURL)
        let jsonText = try XCTUnwrap(String(data: diskData, encoding: .utf8))
        XCTAssertTrue(jsonText.contains("最新防抖落盘摘要"))
        XCTAssertTrue(jsonText.contains("fp-2"))
    }

    func testGlanceVerdictStoreReloadsLegacyV1ArrayFormat() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-glance-v1-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        let fileURL = tempDir.appendingPathComponent("glance-verdicts.json")

        let turnID = UUID()
        var legacy = GlanceVerdictSummary.riceOvernightSample
        legacy.turnID = turnID
        legacy.source = .llmRefined

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode([legacy])
        try data.write(to: fileURL, options: .atomic)

        let store = GlanceVerdictStore(storeURL: fileURL, loadFromDisk: true)
        XCTAssertEqual(store.summary(for: turnID)?.consensusHeadline, legacy.consensusHeadline)
        // 旧格式无指纹：不带指纹读取可命中，要求指纹校验时安全失效。
        XCTAssertNil(store.fingerprint(for: turnID))
        XCTAssertNil(store.summary(for: turnID, expectedFingerprint: "new-fp"))
    }

    // MARK: - 6. TurnGlanceInlinePreview 报错/超时槽位标注 & 主席综合/裁判徽标

    func testInlineGlanceAnnotatesFailedPanelNoticeAndChairOrJudgeBadges() throws {
        let p1 = makeProvider(name: "GPT", model: "gpt-4o")
        let p2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let p3 = makeProvider(name: "Gemini", kind: .gemini, model: "gemini-2.5-pro")
        let p4 = makeProvider(name: "DeepSeek", model: "deepseek-chat")
        let chair = makeProvider(name: "Chair Claude", kind: .anthropic, model: "claude-opus-4")

        // Council 4 家中 1 家超时报错 + 已有主席综合
        let councilTurn = makeTurn(
            prompt: "隔夜米饭还能吃吗？",
            pairs: [
                (p1, "不能吃，常温放置太久。"),
                (p2, "不能吃，毒素无法通过加热消除。"),
                (p3, "能吃，彻底加热就行。"),
                (p4, "")
            ],
            errors: [p4.id.uuidString: "Request timed out after 30s"],
            chairConfig: chair,
            chairSummary: "综合 3 家观点，安全起见建议丢弃。"
        )

        let councilGlance = try XCTUnwrap(InlineGlanceBuilder.build(turn: councilTurn))
        XCTAssertEqual(councilGlance.cells.count, 3)
        XCTAssertEqual(councilGlance.failedPanelCount, 1)
        XCTAssertEqual(councilGlance.failedPanelNotice, "1 家未返回")
        XCTAssertEqual(councilGlance.synthesisBadgeLabel, "含主席综合")

        // Compare 双模型全部返回 + 已有裁判结论
        let compareTurn = makeTurn(
            prompt: "这款年度会员值得买吗？",
            pairs: [
                (p1, "值得买，常用功能很划算。"),
                (p2, "不值得，价格偏高。")
            ],
            compareVerdict: CompareVerdict(
                winnerProviderID: p1.id.uuidString,
                rationale: "结合高频使用场景分析更完整。"
            )
        )
        let compareGlance = try XCTUnwrap(InlineGlanceBuilder.build(turn: compareTurn, maxPanels: 2))
        XCTAssertEqual(compareGlance.failedPanelCount, 0)
        XCTAssertNil(compareGlance.failedPanelNotice)
        XCTAssertEqual(compareGlance.synthesisBadgeLabel, "含裁判结论")
    }

    // MARK: - 7. GlancePosterShareSheetView 深色模式高对比前景色策略

    func testPosterShareSheetDarkModeContrastAvoidsDarkInkOnTranslucentPills() {
        // 深色模式：3× PNG 徽标与异议高亮胶囊改用亮琥珀金，避免深海蓝/深墨色落在深色半透明底上黑底黑字。
        XCTAssertEqual(PosterShareSheetContrast.formatBadgeTone(colorScheme: .dark), .brightAmberOnDarkSurface)
        XCTAssertEqual(PosterShareSheetContrast.dissentToggleTone(isDissenting: true, colorScheme: .dark), .brightAmberOnDarkSurface)

        // 深色模式：多数派卡片标签在系统半透明胶囊上使用语义 `.primary`（深色白字 / 浅色深字）。
        XCTAssertEqual(PosterShareSheetContrast.cardHeaderTone(isDissenting: false, colorScheme: .dark), .semanticPrimary)
        XCTAssertEqual(PosterShareSheetContrast.cardHeaderTone(isDissenting: false, colorScheme: .light), .semanticPrimary)

        // 异议派卡片标签背景为锁定不透明暖鹅黄 #FCE39C，浅深模式下都维持深海主墨色确保最高对比度。
        XCTAssertEqual(PosterShareSheetContrast.cardHeaderTone(isDissenting: true, colorScheme: .dark), .darkInkOnOpaqueLight)
        XCTAssertEqual(PosterShareSheetContrast.cardHeaderTone(isDissenting: true, colorScheme: .light), .darkInkOnOpaqueLight)

        // 浅色模式：保持既有高对比深蓝/深墨色风格。
        XCTAssertEqual(PosterShareSheetContrast.formatBadgeTone(colorScheme: .light), .royalBlueOnAmberTint)
        XCTAssertEqual(PosterShareSheetContrast.dissentToggleTone(isDissenting: true, colorScheme: .light), .darkInkOnAmberTint)
    }
}
