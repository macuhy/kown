import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 覆盖「四个 AI，一眼看结论」分享海报载荷构建、匿名/实名切换、SafeShare PII 脱敏与 3× PNG 高清导出。
@MainActor
final class GlancePosterShareTests: XCTestCase {

    // MARK: - 测试夹具

    private func makeFourModelRiceTurn() -> Turn {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let pB = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let pC = ProviderConfig(displayName: "Google Gemini", kind: .gemini, model: "gemini-2.5-pro", enabled: true)
        let pD = ProviderConfig(displayName: "DeepSeek", kind: .openAICompatible, model: "deepseek-chat", enabled: true)

        let configs = [pA, pB, pC, pD]
        let snapshot = Dictionary(uniqueKeysWithValues: configs.map { ($0.id.uuidString, $0) })
        let order = configs.map { $0.id.uuidString }

        return Turn(
            prompt: "米饭在台面放了一整晚，还能吃吗？",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: "不能。常温超过 2 小时就别吃了，蜡样芽孢杆菌繁殖很快。",
                pB.id.uuidString: "不能吃。加热也去不掉毒素，直接倒掉更安全。",
                pC.id.uuidString: "不能，闻着没坏，也不安全。",
                pD.id.uuidString: "能。彻底加热就行，充分热透通常问题不大。"
            ],
            providerSnapshot: snapshot,
            panelOrder: order
        )
    }

    // MARK: - 多模型轮次转海报载荷

    func testFourModelCouncilTurnBuildsReferencePosterPayload() {
        let turn = makeFourModelRiceTurn()
        let payload = PosterGlanceBuilder.build(from: turn, mode: .council, labelMode: .anonymous)

        XCTAssertEqual(payload.posterTitle, "四个 AI，一眼看结论")
        XCTAssertEqual(payload.cards.count, 4)
        XCTAssertEqual(payload.bannerSummary, "3 个说不能，D 说能")
        XCTAssertEqual(payload.bannerDivergence, "分歧：加热够不够")
        XCTAssertEqual(payload.bannerActionLabel, "看对比")
        XCTAssertEqual(payload.promptText, "米饭在台面放了一整晚，还能吃吗？")
        XCTAssertEqual(payload.promptBadgeLabel, "再问一次")

        // 多数派 3 张白底（isDissenting == false），少数异议派 D 暖鹅黄高亮（isDissenting == true）
        XCTAssertEqual(payload.cards.map(\.verdict), ["不能", "不能", "不能", "能"])
        XCTAssertEqual(payload.cards.map(\.isDissenting), [false, false, false, true])
        XCTAssertEqual(payload.cards.map(\.anonymousLabel), ["AI A", "AI B", "AI C", "AI D"])
    }

    func testDefaultPosterTitlesAdaptToModelCountAndModeSupport() {
        XCTAssertEqual(PosterGlanceBuilder.defaultPosterTitle(modelCount: 4), "四个 AI，一眼看结论")
        XCTAssertEqual(PosterGlanceBuilder.defaultPosterTitle(modelCount: 3), "三大 AI，一眼看结论")
        XCTAssertEqual(PosterGlanceBuilder.defaultPosterTitle(modelCount: 2), "双 AI 对决，一眼看结论")
        XCTAssertEqual(PosterGlanceBuilder.defaultPosterTitle(modelCount: 5), "5 个 AI，一眼看结论")

        XCTAssertTrue(PosterGlanceBuilder.supportsGlancePoster(mode: .council))
        XCTAssertTrue(PosterGlanceBuilder.supportsGlancePoster(mode: .compare))
        XCTAssertTrue(PosterGlanceBuilder.supportsGlancePoster(mode: .debate))
        XCTAssertTrue(PosterGlanceBuilder.supportsGlancePoster(mode: .tournament))
        XCTAssertFalse(PosterGlanceBuilder.supportsGlancePoster(mode: .direct))
        XCTAssertFalse(PosterGlanceBuilder.supportsGlancePoster(mode: .structured))
        XCTAssertFalse(PosterGlanceBuilder.supportsGlancePoster(mode: .translate))
    }

    func testCompareAndDebateTurnsExtractCardsAndConsensusDivergence() {
        let p1 = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4.1", enabled: true)
        let p2 = ProviderConfig(displayName: "Claude", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let snapshot = [p1.id.uuidString: p1, p2.id.uuidString: p2]
        let order = [p1.id.uuidString, p2.id.uuidString]

        let compareTurn = Turn(
            prompt: "创业初期应该选单体架构还是微服务？",
            systemPrompt: "",
            responses: [
                p1.id.uuidString: "强烈推荐先做模块化单体，迭代快且运维便宜。",
                p2.id.uuidString: "不建议直接上微服务，团队小会拖慢交付。"
            ],
            providerSnapshot: snapshot,
            panelOrder: order,
            consensusAnalysis: ConsensusAnalysis(
                agreements: ["初期优先保证交付速度"],
                disagreements: ["拆分时机与边界定义"],
                agreementScore: 62,
                disagreementPoints: [
                    ConsensusDisagreement(point: "团队规模多大时开始拆微服务")
                ]
            )
        )

        let comparePayload = PosterGlanceBuilder.build(from: compareTurn, mode: .compare, labelMode: .anonymous)
        XCTAssertEqual(comparePayload.posterTitle, "双 AI 对决，一眼看结论")
        XCTAssertEqual(comparePayload.cards.count, 2)
        XCTAssertEqual(comparePayload.bannerDivergence, "分歧：团队规模多大时开始拆微服务")

        let debateRound = DebateRound(
            index: 2,
            title: "交锋反驳",
            responses: [
                p1.id.uuidString: "不建议盲目重构，先补齐测试覆盖率。",
                p2.id.uuidString: "建议立刻重构核心瓶颈模块，否则债务滚雪球。"
            ],
            panelOrder: order
        )
        let debateTurn = Turn(
            prompt: "遗留系统要不要立刻重构？",
            systemPrompt: "",
            providerSnapshot: snapshot,
            panelOrder: order,
            debateRounds: [debateRound]
        )
        let debatePayload = PosterGlanceBuilder.build(from: debateTurn, mode: .debate, labelMode: .realModel)
        XCTAssertEqual(debatePayload.cards.count, 2)
        XCTAssertEqual(debatePayload.cards[0].verdict, "不建议")
        XCTAssertEqual(debatePayload.cards[1].verdict, "推荐")
        XCTAssertEqual(debatePayload.cards.filter(\.isDissenting).count, 1)
    }

    // MARK: - 匿名代号与真实模型名切换

    func testAnonymousAndRealModelLabelSwitchingSyncsCardsAndBanner() {
        let turn = makeFourModelRiceTurn()
        var payload = PosterGlanceBuilder.build(from: turn, mode: .council, labelMode: .anonymous)

        // 匿名模式
        let anonOptions = PosterGlanceRenderOptions(style: .royalPoster, labelMode: .anonymous, sanitizePII: false)
        let anonResolved = payload.resolvedForDisplay(options: anonOptions).payload
        XCTAssertEqual(anonResolved.cards.map { $0.headerLabel(for: .anonymous) }, ["AI A", "AI B", "AI C", "AI D"])
        XCTAssertEqual(anonResolved.bannerSummary, "3 个说不能，D 说能")

        // 切换到真实模型名：卡片标签与顶部汇总语自动同步为真实模型名
        let realOptions = PosterGlanceRenderOptions(style: .royalPoster, labelMode: .realModel, sanitizePII: false)
        let realResolved = payload.resolvedForDisplay(options: realOptions).payload
        XCTAssertEqual(
            realResolved.cards.map { $0.headerLabel(for: .realModel) },
            ["GPT-4o", "Claude", "Gemini", "DeepSeek"]
        )
        XCTAssertEqual(realResolved.bannerSummary, "3 个说不能，DeepSeek 说能")

        // 用户手动覆盖顶部汇总语后，切换模型名不会覆盖用户编辑
        payload.bannerSummary = "三家劝别吃，仅一家说热透可行"
        payload.hasCustomBannerSummary = true
        let customResolved = payload.resolvedForDisplay(options: realOptions).payload
        XCTAssertEqual(customResolved.bannerSummary, "三家劝别吃，仅一家说热透可行")
    }

    // MARK: - SafeShare / PIIRedactor 隐私脱敏开关

    func testPIISanitizationToggleRedactsAndPreservesOriginal() {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let pB = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let turn = Turn(
            prompt: "联系手机号 13812345678 或邮箱 alice@example.com，用密钥 sk-proj-abcdef1234567890abcdef 能发生产吗？",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: "不能，密钥 sk-proj-abcdef1234567890abcdef 绝对不能明文分享。",
                pB.id.uuidString: "不建议直接把 13812345678 发到群里。"
            ],
            providerSnapshot: [pA.id.uuidString: pA, pB.id.uuidString: pB],
            panelOrder: [pA.id.uuidString, pB.id.uuidString]
        )

        let rawPayload = PosterGlanceBuilder.build(from: turn, mode: .compare, labelMode: .anonymous)

        // 开启脱敏开关：手机号 / 邮箱 / 密钥均被拦截，且生成安全统计报告
        let sanitizedOptions = PosterGlanceRenderOptions(
            style: .royalPoster,
            labelMode: .anonymous,
            sanitizePII: true,
            sanitizationOptions: .safeDefault
        )
        let sanitizedResult = rawPayload.resolvedForDisplay(options: sanitizedOptions)
        XCTAssertTrue(sanitizedResult.report.sanitizationEnabled)
        XCTAssertTrue(sanitizedResult.report.hasSensitiveContent)
        XCTAssertFalse(sanitizedResult.payload.promptText.contains("13812345678"))
        XCTAssertFalse(sanitizedResult.payload.promptText.contains("alice@example.com"))
        XCTAssertFalse(sanitizedResult.payload.cards[0].rationale.contains("sk-proj-abcdef1234567890abcdef"))
        XCTAssertFalse(sanitizedResult.payload.cards[1].rationale.contains("13812345678"))

        // 关闭脱敏开关：保留原始文本，报告为 bypassed
        let rawOptions = PosterGlanceRenderOptions(
            style: .royalPoster,
            labelMode: .anonymous,
            sanitizePII: false
        )
        let bypassedResult = rawPayload.resolvedForDisplay(options: rawOptions)
        XCTAssertFalse(bypassedResult.report.sanitizationEnabled)
        XCTAssertTrue(bypassedResult.payload.promptText.contains("13812345678"))
        XCTAssertTrue(bypassedResult.payload.promptText.contains("alice@example.com"))
    }

    // MARK: - ImageRenderer 3× 高清 PNG 导出验证

    func testImageRendererExportsValid3xPNGForBothPosterStyles() throws {
        let turn = makeFourModelRiceTurn()
        let payload = PosterGlanceBuilder.build(from: turn, mode: .council, labelMode: .anonymous)
        let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

        // 1. 深海蓝大标题海报版（1:1 参考图）
        let royalOptions = PosterGlanceRenderOptions(
            style: .royalPoster,
            labelMode: .anonymous,
            sanitizePII: true,
            exportScale: 3.0
        )
        let royalOutput = try XCTUnwrap(PosterGlanceRenderer.renderPNG(payload: payload, options: royalOptions))
        XCTAssertGreaterThan(royalOutput.pngData.count, 10_000)
        XCTAssertEqual(royalOutput.pngData.prefix(8), pngSignature)
        XCTAssertEqual(royalOutput.appliedScale, 3.0, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(royalOutput.pixelWidth, Int(PosterGlanceRenderer.posterCanvasWidth * 3.0) - 4)
        XCTAssertGreaterThan(royalOutput.pixelHeight, royalOutput.pixelWidth)

        // 2. 紧凑纯卡片版 + 真实模型名
        let compactOptions = PosterGlanceRenderOptions(
            style: .compactCard,
            labelMode: .realModel,
            sanitizePII: true,
            exportScale: 3.0
        )
        let compactOutput = try XCTUnwrap(PosterGlanceRenderer.renderPNG(payload: payload, options: compactOptions))
        XCTAssertGreaterThan(compactOutput.pngData.count, 8_000)
        XCTAssertEqual(compactOutput.pngData.prefix(8), pngSignature)
        XCTAssertEqual(compactOutput.appliedScale, 3.0, accuracy: 0.001)
        XCTAssertGreaterThanOrEqual(compactOutput.pixelWidth, Int(PosterGlanceRenderer.compactCanvasWidth * 3.0) - 4)
        XCTAssertLessThan(compactOutput.pixelHeight, royalOutput.pixelHeight)

        // 3. 临时 PNG 文件写入与建议文件名
        let fileURL = try XCTUnwrap(PosterGlanceRenderer.writeTemporaryPNG(payload: payload, options: royalOptions))
        defer { try? FileManager.default.removeItem(at: fileURL) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: fileURL.path))
        XCTAssertTrue(fileURL.lastPathComponent.hasSuffix(".png"))
        let diskData = try Data(contentsOf: fileURL)
        XCTAssertEqual(diskData.prefix(8), pngSignature)
    }

    func testShareRequestPreservesInlineGlanceLabelModeAndConsistency() throws {
        let turn = makeFourModelRiceTurn()
        let inlineData = try XCTUnwrap(InlineGlanceBuilder.build(turn: turn))

        // 默认匿名视角请求
        let defaultReq = PosterGlanceShareRequest(
            conversationTitle: "隔夜饭",
            mode: .council,
            turns: [turn],
            initialTurnID: turn.id
        )
        XCTAssertEqual(defaultReq.initialLabelMode, .anonymous)
        XCTAssertEqual(defaultReq.initialTurn?.id, turn.id)

        // 从速览卡实名视角一键唤起海报预览弹窗时，透传 .realModel
        let realModelReq = PosterGlanceShareRequest(
            conversationTitle: "隔夜饭",
            mode: .council,
            turns: [turn],
            initialTurnID: turn.id,
            initialLabelMode: .realModel
        )
        XCTAssertEqual(realModelReq.initialLabelMode, .realModel)

        let posterPayload = PosterGlanceBuilder.build(
            from: turn,
            mode: realModelReq.mode,
            labelMode: realModelReq.initialLabelMode
        )
        XCTAssertEqual(inlineData.cells.count, posterPayload.cards.count)
        XCTAssertEqual(inlineData.cells.map(\.verdictWord), posterPayload.cards.map(\.verdict))
        XCTAssertEqual(inlineData.cells.map(\.isMinority), posterPayload.cards.map(\.isDissenting))
    }
}
