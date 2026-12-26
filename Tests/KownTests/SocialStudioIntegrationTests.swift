import Foundation
import XCTest
@testable import Kown

final class SocialStudioIntegrationTests: XCTestCase {

    func testContextSnapshotExtractsTurnPromptChairAndMultiModelAnswers() {
        let p1 = ProviderConfig(displayName: "Claude", kind: .anthropic, baseURL: "", model: "claude-sonnet")
        let p2 = ProviderConfig(displayName: "GPT", kind: .openAICompatible, baseURL: "", model: "gpt-4o")
        let turn = Turn(
            prompt: "独立开发者做 AI 产品应该先做 iOS 还是 Web？",
            systemPrompt: "",
            responses: [
                p1.id.uuidString: "先做 Web 快速验证留存与付费意愿，再补原生移动端。",
                p2.id.uuidString: "若主打日常高频工具与订阅付费，iOS 付费转化率通常更高。"
            ],
            chairSummary: "结论：先用 Web 验证核心需求，若强依赖系统能力与订阅复购则尽早落地 iOS 原生。",
            providerSnapshot: [
                p1.id.uuidString: p1,
                p2.id.uuidString: p2
            ],
            panelOrder: [p1.id.uuidString, p2.id.uuidString]
        )
        let conv = Conversation(title: "AI 产品首发平台策略", mode: .council, turns: [turn])

        let snapshot = SocialStudioContextSnapshot.build(conversation: conv, targetTurn: turn)
        XCTAssertEqual(snapshot.mode, .council)
        XCTAssertEqual(snapshot.targetTurn?.id, turn.id)
        XCTAssertTrue(snapshot.sourceTitle.contains("独立开发者做 AI 产品"))
        XCTAssertTrue(snapshot.sourceText.contains("主席综合结论"))
        XCTAssertTrue(snapshot.sourceText.contains("Claude"))
        XCTAssertTrue(snapshot.sourceText.contains("GPT"))
    }

    func testContextSnapshotProvidesGracefulFallbackWhenConversationIsEmpty() {
        let snapshot = SocialStudioContextSnapshot.build(conversation: nil)
        XCTAssertNil(snapshot.targetTurn)
        XCTAssertFalse(snapshot.sourceTitle.isEmpty)
        XCTAssertFalse(snapshot.sourceText.isEmpty)
        let syntheticConv = snapshot.syntheticConversationForBattle()
        XCTAssertEqual(syntheticConv.turns.count, 1)
    }

    func testWorkspaceHubIncludesSocialStudioAndSixCoreWorkshopShortcuts() {
        let expectedTools: [WorkspaceHubTool] = [
            .socialMediaHub,
            .socialXhsCarousel,
            .socialWechatStudio,
            .socialThreadComposer,
            .socialVideoTeleprompter,
            .socialAudiogramQuote,
            .socialHotTopicRadar
        ]
        for tool in expectedTools {
            XCTAssertTrue(WorkspaceHubTool.allCases.contains(tool), "Missing tool \(tool.rawValue)")
            XCTAssertEqual(tool.section, .meetingAndDeliverables)
            XCTAssertTrue(WorkspaceHubSection.meetingAndDeliverables.tools.contains(tool))
            XCTAssertFalse(tool.title.isEmpty)
            XCTAssertFalse(tool.symbol.isEmpty)
        }
    }

    @MainActor
    func testAllNineSocialWorkshopSlotsRouteThroughSingleGenericHandler() {
        var launchedSlots: [SocialWorkshopSlot] = []
        let handlers = SocialWorkshopLaunchHandlers(
            onOpenWorkshop: { payload in
                launchedSlots.append(payload.slot)
            }
        )

        XCTAssertEqual(SocialWorkshopSlot.allCases.count, 9)
        for slot in SocialWorkshopSlot.allCases {
            XCTAssertTrue(handlers.canLaunch(slot))
            let ok = handlers.launch(
                SocialWorkshopLaunchPayload(
                    slot: slot,
                    sourceTitle: "多模型测试话题",
                    sourceText: "核心结论正文",
                    sourceConversationID: nil,
                    draft: nil
                )
            )
            XCTAssertTrue(ok)
        }
        XCTAssertEqual(launchedSlots, SocialWorkshopSlot.allCases)
    }
}
