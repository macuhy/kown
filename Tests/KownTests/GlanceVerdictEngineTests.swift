import XCTest
@testable import Kown

/// 覆盖「四个 AI，一眼看结论」数据模型、即时提炼引擎、LLM 精炼解析、宫格布局与本地缓存。
@MainActor
final class GlanceVerdictEngineTests: XCTestCase {

    // MARK: - 1. 预置原图同款样板完整性

    func testRiceOvernightSampleMatchesReferenceSpec() {
        let sample = GlanceVerdictSummary.riceOvernightSample

        XCTAssertEqual(sample.prompt, "米饭在台面放了一整晚，还能吃吗？")
        XCTAssertEqual(sample.consensusHeadline, "3 个说不能，D 说能")
        XCTAssertEqual(sample.divergenceSubtitle, "分歧：加热够不够")
        XCTAssertEqual(sample.source, .presetSample)
        XCTAssertEqual(sample.cards.count, 4)

        let expected: [(slot: String, label: String, verdict: String, reason: String, dissent: Bool)] = [
            ("A", "AI A", "不能", "常温超过 2 小时就别吃了。", false),
            ("B", "AI B", "不能", "加热也去不掉毒素。", false),
            ("C", "AI C", "不能", "闻着没坏，也不安全。", false),
            ("D", "AI D", "能", "彻底加热就行。", true)
        ]

        for (idx, exp) in expected.enumerated() {
            let card = sample.cards[idx]
            XCTAssertEqual(card.slotCode, exp.slot)
            XCTAssertEqual(card.displayLabel, exp.label)
            XCTAssertEqual(card.heroVerdict, exp.verdict)
            XCTAssertEqual(card.oneLineReason, exp.reason)
            XCTAssertEqual(card.isMinorityDissent, exp.dissent)
        }

        XCTAssertTrue(sample.hasMinorityDissent)
        XCTAssertFalse(sample.isUnanimous)
        XCTAssertEqual(sample.majorityCards.count, 3)
        XCTAssertEqual(sample.minorityCards.map(\.slotCode), ["D"])
    }

    func testAdditionalPresetSamplesAreComplete() {
        XCTAssertEqual(GlanceVerdictSummary.presetSamples.count, 3)
        XCTAssertEqual(GlanceVerdictSummary.presetSamples.first, .riceOvernightSample)

        let car = GlanceVerdictSummary.electricCarCommuteSample
        XCTAssertEqual(car.cards.count, 4)
        XCTAssertTrue(car.hasMinorityDissent)
        XCTAssertEqual(car.minorityCards.map(\.slotCode), ["C"])

        let arch = GlanceVerdictSummary.microserviceArchitectureSample
        XCTAssertEqual(arch.cards.count, 4)
        XCTAssertTrue(arch.isUnanimous)
        XCTAssertFalse(arch.hasMinorityDissent)
        XCTAssertNil(arch.divergenceSubtitle)
    }

    // MARK: - 2. 3:1 分歧聚类与少数异议派高亮判定

    func testExtractInstant3To1DivergenceClustering() {
        let turnID = UUID()
        let entries: [GlanceResponseEntry] = [
            GlanceResponseEntry(
                providerName: "OpenAI",
                modelName: "gpt-4o",
                responseText: "**结论：不能吃。** 米饭在常温下放置超过 2 小时就容易滋生蜡样芽孢杆菌，建议直接倒掉。"
            ),
            GlanceResponseEntry(
                providerName: "Anthropic",
                modelName: "claude-sonnet-4-6",
                responseText: "### 不能\n即使重新加热也去不掉已经产生的耐热毒素，吃了可能引发食物中毒。"
            ),
            GlanceResponseEntry(
                providerName: "Google Gemini",
                modelName: "gemini-2.5-pro",
                responseText: "不建议吃。就算闻着没坏也不安全，隔夜常温米饭风险很高。"
            ),
            GlanceResponseEntry(
                providerName: "DeepSeek",
                modelName: "deepseek-chat",
                responseText: "能吃。如果室内温度不高，只要彻底加热煮透就行。"
            )
        ]

        let summary = GlanceVerdictExtractor.extractInstant(
            turnID: turnID,
            prompt: "米饭在台面放了一整晚，还能吃吗？",
            entries: entries,
            anonymizeLabels: true
        )

        XCTAssertEqual(summary.turnID, turnID)
        XCTAssertEqual(summary.source, .instantHeuristic)
        XCTAssertEqual(summary.cards.count, 4)
        XCTAssertEqual(summary.cards.map(\.displayLabel), ["AI A", "AI B", "AI C", "AI D"])
        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["不能", "不能", "不能", "能"])
        XCTAssertEqual(summary.cards.map(\.isMinorityDissent), [false, false, false, true])
        XCTAssertEqual(summary.consensusHeadline, "3 个说不能，D 说能")
        XCTAssertEqual(summary.divergenceSubtitle, "分歧：加热够不够")
        XCTAssertTrue(summary.hasMinorityDissent)
        XCTAssertFalse(summary.isUnanimous)
    }

    func testExtractInstantNonAnonymizedUsesShortModelLabels() {
        let entries: [GlanceResponseEntry] = [
            GlanceResponseEntry(providerName: "OpenAI", modelName: "gpt-4o", responseText: "推荐。性能均衡且价格合适。"),
            GlanceResponseEntry(providerName: "Anthropic", modelName: "claude-sonnet-4-6", responseText: "推荐。代码与长文质量都很稳。"),
            GlanceResponseEntry(providerName: "DeepSeek", modelName: "deepseek-reasoner", responseText: "不推荐。如果预算极低可以再等等。")
        ]

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: "这款旗舰模型值得推荐吗？",
            entries: entries,
            anonymizeLabels: false
        )

        XCTAssertEqual(summary.cards.map(\.displayLabel), ["GPT-4o", "Claude Sonnet", "DeepSeek R1"])
        XCTAssertEqual(summary.cards.map(\.isMinorityDissent), [false, false, true])
        XCTAssertEqual(summary.consensusHeadline, "2 个说推荐，C 说不推荐")
    }

    // MARK: - 3. 全票一致判定

    func testExtractInstantUnanimousConsensus() {
        let entries: [GlanceResponseEntry] = [
            GlanceResponseEntry(providerName: "OpenAI", modelName: "gpt-4o", responseText: "不能吃，常温放置过夜细菌繁殖风险大。"),
            GlanceResponseEntry(providerName: "Anthropic", modelName: "claude-sonnet-4-6", responseText: "不能，常温过夜会产生耐热毒素。"),
            GlanceResponseEntry(providerName: "Gemini", modelName: "gemini-2.5-pro", responseText: "绝对不能吃，为了健康请直接丢弃。"),
            GlanceResponseEntry(providerName: "DeepSeek", modelName: "deepseek-chat", responseText: "最好别吃，隔夜台面米饭存在明显风险。")
        ]

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: "米饭在台面放了一整晚，还能吃吗？",
            entries: entries,
            anonymizeLabels: true
        )

        XCTAssertTrue(summary.isUnanimous)
        XCTAssertFalse(summary.hasMinorityDissent)
        XCTAssertEqual(summary.consensusHeadline, "4 个一致说不能")
        XCTAssertNil(summary.divergenceSubtitle)
        XCTAssertTrue(summary.cards.allSatisfy { !$0.isMinorityDissent })
    }

    // MARK: - 4. Markdown 清洗与一句话理由截断

    func testMarkdownStrippingAndReasonTruncation() throws {
        let messyMarkdown = """
        <think>先分析一下用户的场景和风险因素</think>
        ## 结论：**不值得**
        > 引用说明：详情见 [官方评测报告](https://example.com/report)
        - 使用 `benchmark` 测试后发现，升级带来的实际续航提升非常有限而且价格贵出整整两千元人民币且配件全都要重新购买。
        ```swift
        let ignored = true
        ```
        """

        let cleaned = GlanceVerdictExtractor.stripMarkdown(messyMarkdown)
        XCTAssertFalse(cleaned.contains("<think>"))
        XCTAssertFalse(cleaned.contains("##"))
        XCTAssertFalse(cleaned.contains("**"))
        XCTAssertFalse(cleaned.contains("https://example.com"))
        XCTAssertFalse(cleaned.contains("```"))
        XCTAssertFalse(cleaned.contains("`"))

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: "这次换代值得升级吗？",
            entries: [
                GlanceResponseEntry(providerName: "A", modelName: "m1", responseText: messyMarkdown),
                GlanceResponseEntry(providerName: "B", modelName: "m2", responseText: "不值得。老机型再战两年完全没问题。")
            ],
            anonymizeLabels: true
        )

        let firstCard = try XCTUnwrap(summary.cards.first)
        XCTAssertEqual(firstCard.heroVerdict, "不值得")
        XCTAssertLessThanOrEqual(firstCard.oneLineReason.count, GlanceVerdictExtractor.maxReasonLength)
        XCTAssertFalse(firstCard.oneLineReason.contains("\n"))
        XCTAssertFalse(firstCard.oneLineReason.contains("**"))
        XCTAssertFalse(firstCard.oneLineReason.contains("#"))
    }

    // MARK: - 5. Turn 便捷接入与自适应宫格度量（2 / 3~4 / 5~6 张）

    func testExtractInstantFromTurnAndAdaptiveGridRows() {
        let p1 = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let p2 = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let turn = Turn(
            prompt: "小团队需要现在上微服务吗？",
            systemPrompt: "",
            responses: [
                p1.id.uuidString: "不要。先做模块化单体能更快验证业务。",
                p2.id.uuidString: "不要。微服务运维复杂度太高。"
            ],
            providerSnapshot: [p1.id.uuidString: p1, p2.id.uuidString: p2],
            panelOrder: [p1.id.uuidString, p2.id.uuidString]
        )

        let summary = GlanceVerdictExtractor.extractInstant(from: turn, anonymizeLabels: true)
        XCTAssertEqual(summary.turnID, turn.id)
        XCTAssertEqual(summary.cards.count, 2)
        XCTAssertEqual(summary.consensusHeadline, "2 个一致说不要")

        // 2 张 -> 1×2
        let twoRows = GlanceVerdictGridMetrics.rows(for: summary.cards)
        XCTAssertEqual(twoRows.count, 1)
        XCTAssertEqual(twoRows[0].count, 2)

        // 4 张 -> 2×2
        let fourRows = GlanceVerdictGridMetrics.rows(for: GlanceVerdictSummary.riceOvernightSample.cards)
        XCTAssertEqual(fourRows.count, 2)
        XCTAssertEqual(fourRows.map(\.count), [2, 2])

        // 6 张 -> 2×3
        let sixCards = (0..<6).map { i in
            GlanceVerdictCardItem(
                slotCode: ["A", "B", "C", "D", "E", "F"][i],
                displayLabel: "AI \(i)",
                providerName: "P\(i)",
                modelName: "M\(i)",
                heroVerdict: i == 5 ? "能" : "不能",
                oneLineReason: "理由 \(i)。",
                isMinorityDissent: i == 5
            )
        }
        let sixRows = GlanceVerdictGridMetrics.rows(for: sixCards)
        XCTAssertEqual(sixRows.count, 3)
        XCTAssertEqual(sixRows.map(\.count), [2, 2, 2])
    }

    // MARK: - 6. LLM JSON 精炼解析与容错

    func testParseLLMRefinementJSONRecomputesMinorityDissent() throws {
        let base = GlanceVerdictSummary.riceOvernightSample
        let rawLLM = """
        好的，精炼结果如下：
        ```json
        {
          "consensusHeadline": "3 个说不能，D 说能",
          "divergenceSubtitle": "加热够不够",
          "cards": [
            {"slotCode": "A", "heroVerdict": "不能", "oneLineReason": "常温超 2 小时细菌已繁殖。"},
            {"slotCode": "B", "heroVerdict": "不能", "oneLineReason": "耐热毒素加热也去不掉。"},
            {"slotCode": "C", "heroVerdict": "不能", "oneLineReason": "闻不出异味也不代表安全。"},
            {"slotCode": "D", "heroVerdict": "能", "oneLineReason": "高温彻底翻热后可以吃。"}
          ]
        }
        ```
        """

        let refined = try XCTUnwrap(GlanceVerdictExtractor.parseLLMRefinementJSON(rawLLM, fallback: base))
        XCTAssertEqual(refined.source, .llmRefined)
        XCTAssertEqual(refined.consensusHeadline, "3 个说不能，D 说能")
        XCTAssertEqual(refined.divergenceSubtitle, "分歧：加热够不够")
        XCTAssertEqual(refined.cards.map(\.isMinorityDissent), [false, false, false, true])
        XCTAssertEqual(refined.cards[3].oneLineReason, "高温彻底翻热后可以吃。")

        // 非法输出返回 nil，由调用点无缝回退到原摘要。
        XCTAssertNil(GlanceVerdictExtractor.parseLLMRefinementJSON("这不是合法的 JSON", fallback: base))
    }

    // MARK: - 7. GlanceVerdictStore 本地缓存落盘与重载

    func testGlanceVerdictStorePersistenceRoundTrip() throws {
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-glance-store-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }
        let fileURL = tempDir.appendingPathComponent("glance-verdicts.json")

        let turnID = UUID()
        var summary = GlanceVerdictSummary.riceOvernightSample
        summary.turnID = turnID
        summary.source = .llmRefined

        let writer = GlanceVerdictStore(storeURL: fileURL, loadFromDisk: false)
        writer.save(summary)
        XCTAssertEqual(writer.summary(for: turnID)?.consensusHeadline, "3 个说不能，D 说能")

        // 重新构造新 Store 从同一路径加载，验证落盘读写一致性。
        let reader = GlanceVerdictStore(storeURL: fileURL, loadFromDisk: true)
        let loaded = try XCTUnwrap(reader.summary(for: turnID))
        XCTAssertEqual(loaded.turnID, turnID)
        XCTAssertEqual(loaded.prompt, summary.prompt)
        XCTAssertEqual(loaded.consensusHeadline, summary.consensusHeadline)
        XCTAssertEqual(loaded.divergenceSubtitle, summary.divergenceSubtitle)
        XCTAssertEqual(loaded.cards.count, 4)
        XCTAssertEqual(loaded.cards[3].isMinorityDissent, true)
        XCTAssertEqual(loaded.source, .llmRefined)

        // 删除后同步落盘。
        reader.remove(for: turnID)
        XCTAssertNil(reader.summary(for: turnID))

        let readerAfterDelete = GlanceVerdictStore(storeURL: fileURL, loadFromDisk: true)
        XCTAssertNil(readerAfterDelete.summary(for: turnID))
    }

    // MARK: - 8. 边界场景（单字词防误伤、平票与 5 卡布局）

    func testSingleCharFalsePositiveGuardAndTieHandling() {
        // 包含「可能 / 性能 / 社会」不应被单字「能 / 会」误判。
        let entries: [GlanceResponseEntry] = [
            GlanceResponseEntry(providerName: "A", modelName: "m1", responseText: "可以。这套方案性能提升明显，可能带来更高吞吐。"),
            GlanceResponseEntry(providerName: "B", modelName: "m2", responseText: "不可以。社会调研显示前期投入偏高。"),
            GlanceResponseEntry(providerName: "C", modelName: "m3", responseText: "可以。代码维护简单且上线快。"),
            GlanceResponseEntry(providerName: "D", modelName: "m4", responseText: "不可以。兼容历史接口改造成本大。")
        ]

        let summary = GlanceVerdictExtractor.extractInstant(
            prompt: "这套方案可以上线吗？",
            entries: entries,
            anonymizeLabels: true
        )

        XCTAssertEqual(summary.cards.map(\.heroVerdict), ["可以", "不可以", "可以", "不可以"])
        // 2:2 平票不存在少数异议派。
        XCTAssertTrue(summary.cards.allSatisfy { !$0.isMinorityDissent })
        XCTAssertEqual(summary.consensusHeadline, "2 个说可以，2 个说不可以")
        XCTAssertNotNil(summary.divergenceSubtitle)
    }
}
