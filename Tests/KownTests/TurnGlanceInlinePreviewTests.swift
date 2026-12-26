import XCTest
import SwiftUI
@testable import Kown

/// 覆盖对话内默认「一眼看结论」速览预览卡的结论提炼、分歧高亮、
/// 展开/收起状态切换以及与既有 DuoPanelGridUITests 策略的 100% 兼容性。
final class TurnGlanceInlinePreviewTests: XCTestCase {

    // MARK: - Helper

    private func makeProvider(
        name: String,
        kind: ProviderKind = .openAICompatible,
        model: String
    ) -> ProviderConfig {
        ProviderConfig(
            displayName: name,
            kind: kind,
            model: model,
            enabled: true
        )
    }

    private func makeTurn(
        prompt: String,
        pairs: [(ProviderConfig, String)],
        errors: [String: String] = [:],
        consensus: ConsensusAnalysis? = nil,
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
        return Turn(
            prompt: prompt,
            systemPrompt: "",
            responses: responses,
            errors: errors,
            providerSnapshot: snapshot,
            panelOrder: order,
            compareVerdict: compareVerdict,
            consensusAnalysis: consensus
        )
    }

    // MARK: - 1. 3:1 分歧高亮（对齐参考图核心场景）

    func testThreeToOneDisagreementHighlightsMinorityAndExtractsDivergence() throws {
        let gpt = makeProvider(name: "GPT-5.2", kind: .openAICompatible, model: "gpt-5.2")
        let gemini = makeProvider(name: "Gemini 2.5 Pro", kind: .gemini, model: "gemini-2.5-pro")
        let deepseek = makeProvider(name: "DeepSeek R1", kind: .openAICompatible, model: "deepseek-reasoner")
        let claude = makeProvider(name: "Claude Sonnet 4", kind: .anthropic, model: "claude-sonnet-4")

        let turn = makeTurn(
            prompt: "米饭在台面放了一整晚，还能吃吗？",
            pairs: [
                (gpt, "不能。常温超过 2 小时就别吃了，容易滋生蜡样芽孢杆菌。"),
                (gemini, "不建议吃，因为加热也去不掉毒素。"),
                (deepseek, "不行，闻着没坏，也不安全。"),
                (claude, "能吃，彻底加热就行。")
            ]
        )

        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))

        XCTAssertEqual(data.cells.count, 4)
        XCTAssertTrue(data.hasDisagreement)
        XCTAssertEqual(data.majorityVerdictWord, "不能")
        XCTAssertEqual(data.majorityCount, 3)
        XCTAssertEqual(data.minorityCells.count, 1)

        // 多数派 3 家均为浅白底（isMinority == false），仅第 4 家 Claude 为少数异议派（暖鹅黄底）
        XCTAssertFalse(data.cells[0].isMinority)
        XCTAssertFalse(data.cells[1].isMinority)
        XCTAssertFalse(data.cells[2].isMinority)
        XCTAssertTrue(data.cells[3].isMinority)

        XCTAssertEqual(data.cells[0].verdictWord, "不能")
        XCTAssertEqual(data.cells[1].verdictWord, "不能")
        XCTAssertEqual(data.cells[2].verdictWord, "不能")
        XCTAssertEqual(data.cells[3].verdictWord, "能")

        // 顶部横幅文案支持模型实名与匿名 AI A/B/C/D 视角切换
        XCTAssertEqual(data.headline(anonymous: false), "3 个说不能，Claude 说能")
        XCTAssertEqual(data.headline(anonymous: true), "3 个说不能，D 说能")

        // 匿名标签与模型短名
        XCTAssertEqual(data.cells[0].displayLabel(anonymous: true), "AI A")
        XCTAssertEqual(data.cells[3].displayLabel(anonymous: true), "AI D")
        XCTAssertEqual(data.cells[3].displayLabel(anonymous: false), "Claude")

        // 智能提取「加热」分歧维度
        XCTAssertEqual(data.divergenceTopic, "分歧：加热够不够")

        // 精炼理由不重复开头的「不能 / 能」且可读
        XCTAssertTrue(data.cells[0].rationale.contains("常温超过 2 小时"))
        XCTAssertTrue(data.cells[1].rationale.contains("加热也去不掉毒素"))
        XCTAssertTrue(data.cells[2].rationale.contains("闻着没坏，也不安全"))
        XCTAssertTrue(data.cells[3].rationale.contains("彻底加热就行"))
    }

    // MARK: - 2. 2 模型 1:1 分歧（Compare 双列模式）

    func testTwoModelOneToOneDisagreementInCompareMode() throws {
        let gpt = makeProvider(name: "GPT-5", kind: .openAICompatible, model: "gpt-5")
        let claude = makeProvider(name: "Claude 4", kind: .anthropic, model: "claude-4")
        let extra = makeProvider(name: "Gemini", kind: .gemini, model: "gemini-2.5")

        let turn = makeTurn(
            prompt: "这款年度会员现在值得买吗？",
            pairs: [
                (gpt, "不值得，价格太贵且权益缩水明显。"),
                (claude, "值得买，按使用频率算下来性价比很高。"),
                (extra, "这里第三家在 Compare maxPanels=2 下不应进入速览。")
            ]
        )

        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn, maxPanels: 2))

        XCTAssertEqual(data.cells.count, 2)
        XCTAssertTrue(data.hasDisagreement)
        XCTAssertEqual(data.majorityCount, 1)
        XCTAssertEqual(data.minorityCells.count, 1)

        // 1:1 场景：首列基准浅白底，第二列异议高亮暖鹅黄底，形成强烈对照
        XCTAssertFalse(data.cells[0].isMinority)
        XCTAssertTrue(data.cells[1].isMinority)
        XCTAssertEqual(data.cells[0].verdictWord, "不值")
        XCTAssertEqual(data.cells[1].verdictWord, "值得")

        XCTAssertEqual(data.headline(anonymous: false), "GPT 说不值，Claude 说值得")
        XCTAssertEqual(data.headline(anonymous: true), "A 说不值，B 说值得")
        XCTAssertEqual(data.divergenceTopic, "分歧：成本与性价比")
    }

    // MARK: - 3. 全票一致（Unanimous Consensus）

    func testUnanimousConsensusHasNoMinorityHighlight() throws {
        let m1 = makeProvider(name: "GPT", model: "gpt-5")
        let m2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-sonnet-4")
        let m3 = makeProvider(name: "Gemini", kind: .gemini, model: "gemini-2.5-pro")
        let m4 = makeProvider(name: "Kimi", model: "moonshot-v1")

        let turn = makeTurn(
            prompt: "过期半年的牛奶还能喝吗？",
            pairs: [
                (m1, "不能喝，过期太久细菌大量滋生。"),
                (m2, "绝对不能，存在严重食源性疾病风险。"),
                (m3, "不能，请直接丢弃不要尝试。"),
                (m4, "不建议喝，已经变质不安全。")
            ]
        )

        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))

        XCTAssertFalse(data.hasDisagreement)
        XCTAssertEqual(data.majorityCount, 4)
        XCTAssertTrue(data.minorityCells.isEmpty)
        XCTAssertTrue(data.cells.allSatisfy { !$0.isMinority })
        XCTAssertTrue(data.cells.allSatisfy { $0.verdictWord == "不能" })
        XCTAssertEqual(data.headline(anonymous: false), "4 个一致说不能")
        XCTAssertEqual(data.headline(anonymous: true), "4 个一致说不能")
        XCTAssertTrue(data.divergenceTopic.hasPrefix("共识："))
    }

    // MARK: - 4. 优先融合 consensusAnalysis 结构化分歧/共识

    func testConsensusAnalysisTakesPriorityForDivergenceTopic() throws {
        let m1 = makeProvider(name: "GPT", model: "gpt-5")
        let m2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-sonnet-4")
        let consensus = ConsensusAnalysis(
            agreements: ["都需要关注冷链保存"],
            disagreements: ["备用纯文本分歧"],
            agreementScore: 45,
            disagreementPoints: [
                ConsensusDisagreement(
                    point: "是否可以通过高温复热消除风险",
                    positions: [
                        .init(model: "GPT", stance: "毒素耐热无法消除"),
                        .init(model: "Claude", stance: "充分加热可降低风险")
                    ]
                )
            ]
        )

        let turn = makeTurn(
            prompt: "隔夜饭还能吃吗？",
            pairs: [
                (m1, "不能吃，毒素耐热无法消除。"),
                (m2, "能吃，充分加热可降低风险。")
            ],
            consensus: consensus
        )

        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(data.divergenceTopic, "分歧：是否可以通过高温复热消除风险")
    }

    // MARK: - 5. 有效回答不足 2 家时不启用速览卡 & 同品牌模型去重短名

    func testIneligibleTurnWithFewerThanTwoValidResponsesReturnsNil() {
        let m1 = makeProvider(name: "GPT", model: "gpt-5")
        let m2 = makeProvider(name: "Claude", kind: .anthropic, model: "claude-4")
        let turn = makeTurn(
            prompt: "帮我检查一下",
            pairs: [
                (m1, "可以继续执行。"),
                (m2, "   \n  ")
            ],
            errors: [m2.id.uuidString: "Timeout"]
        )

        XCTAssertNil(InlineGlanceBuilder.build(turn: turn))
    }

    func testDuplicateBrandModelsPreserveDistinctDisplayNames() throws {
        let sonnet = makeProvider(name: "Claude Sonnet", kind: .anthropic, model: "claude-sonnet-4")
        let opus = makeProvider(name: "Claude Opus", kind: .anthropic, model: "claude-opus-4")
        let turn = makeTurn(
            prompt: "Should we migrate to Swift 6 now?",
            pairs: [
                (sonnet, "**Yes**, strict concurrency catches data races early."),
                (opus, "**No**, wait until dependencies finish migration.")
            ]
        )

        let data = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))
        XCTAssertEqual(data.cells[0].modelShortName, "Claude Sonnet")
        XCTAssertEqual(data.cells[1].modelShortName, "Claude Opus")
        XCTAssertEqual(data.cells[0].verdictWord, "Yes")
        XCTAssertEqual(data.cells[1].verdictWord, "No")
        XCTAssertFalse(data.cells[0].rationale.contains("**"))
    }

    // MARK: - 6. 展开/收起状态切换策略（InlineGlanceTogglePolicy）

    func testTogglePolicyDefaultGlanceAndPerTurnIndependence() {
        XCTAssertEqual(
            InlineGlanceTogglePolicy.defaultGlanceStorageKey,
            "kown.turns.defaultGlanceMode.v1"
        )

        let turnA = UUID()
        let turnB = UUID()
        var overrides: [UUID: Bool] = [:]

        // 默认开启 defaultGlanceMode = true：合格轮次默认展示「一眼看结论」速览卡
        XCTAssertTrue(
            InlineGlanceTogglePolicy.showsGlancePreview(
                for: turnA,
                eligible: true,
                defaultGlanceMode: true,
                overrides: overrides
            )
        )
        XCTAssertTrue(
            InlineGlanceTogglePolicy.showsGlancePreview(
                for: turnB,
                eligible: true,
                defaultGlanceMode: true,
                overrides: overrides
            )
        )

        // 点击 turnA 的「看对比」→ 仅 turnA 展开全文，turnB 保持速览卡不受影响
        InlineGlanceTogglePolicy.expandToCompare(turnID: turnA, in: &overrides)
        XCTAssertFalse(
            InlineGlanceTogglePolicy.showsGlancePreview(
                for: turnA,
                eligible: true,
                defaultGlanceMode: true,
                overrides: overrides
            )
        )
        XCTAssertTrue(
            InlineGlanceTogglePolicy.showsGlancePreview(
                for: turnB,
                eligible: true,
                defaultGlanceMode: true,
                overrides: overrides
            )
        )

        // 点击 turnA 顶部「收起为一眼看结论」→ 丝滑切回速览卡
        InlineGlanceTogglePolicy.collapseToGlance(turnID: turnA, in: &overrides)
        XCTAssertTrue(
            InlineGlanceTogglePolicy.showsGlancePreview(
                for: turnA,
                eligible: true,
                defaultGlanceMode: true,
                overrides: overrides
            )
        )

        // 全局偏好关闭 defaultGlanceMode = false 时，未覆写轮次默认展开，手动点击收起仍可独立切为速览
        var optOutOverrides: [UUID: Bool] = [:]
        XCTAssertFalse(
            InlineGlanceTogglePolicy.showsGlancePreview(
                for: turnB,
                eligible: true,
                defaultGlanceMode: false,
                overrides: optOutOverrides
            )
        )
        InlineGlanceTogglePolicy.toggle(turnID: turnB, defaultGlanceMode: false, in: &optOutOverrides)
        XCTAssertTrue(
            InlineGlanceTogglePolicy.showsGlancePreview(
                for: turnB,
                eligible: true,
                defaultGlanceMode: false,
                overrides: optOutOverrides
            )
        )

        // 不合格轮次（<2 家有效回答）永不进入速览卡
        XCTAssertFalse(
            InlineGlanceTogglePolicy.showsGlancePreview(
                for: turnA,
                eligible: false,
                defaultGlanceMode: true,
                overrides: overrides
            )
        )
    }

    // MARK: - 7. 巨字字号与 DuoPanelGridUITests 既有策略兼容性验证

    func testVerdictFontSizingAndDuoPanelGridCompatibility() {
        // 巨字结论词字号在 36~42pt 区间
        XCTAssertEqual(InlineGlanceCardView.verdictFontSize(for: "不能", compact: false), 42)
        XCTAssertEqual(InlineGlanceCardView.verdictFontSize(for: "不能", compact: true), 38)
        XCTAssertEqual(InlineGlanceCardView.verdictFontSize(for: "不建议", compact: false), 38)
        XCTAssertEqual(InlineGlanceCardView.verdictFontSize(for: "不建议", compact: true), 36)

        // 确认展开「看对比」后仍 100% 保留 Duo 7.6" 内屏双列与折痕间距策略
        let duoMetrics = AdaptivePanelGrid<EmptyView>.resolvedMetrics(
            panelsPerRow: 0,
            measuredWidth: 669,
            minColumnWidth: 540,
            dualColumnThreshold: AdaptivePanelGrid<EmptyView>.duoDualColumnMinWidth,
            spacing: 14,
            panelCount: 2
        )
        XCTAssertEqual(duoMetrics.columnCount, 2)
        XCTAssertTrue(duoMetrics.usesDualColumnCreaseGutter)
        XCTAssertEqual(
            TurnFold.summaryMeta(panelCount: 4, imageCount: 0, badge: "主席综合"),
            "4 模型 · 主席综合"
        )
    }
}
