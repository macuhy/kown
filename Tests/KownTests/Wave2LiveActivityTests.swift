import Foundation
import XCTest
@testable import Kown

final class Wave2LiveActivityTests: XCTestCase {

    // MARK: - 1. 多模式标签与映射校验

    func testMultiModeActivityKindsAndAliasResolution() {
        XCTAssertEqual(MultiModeActivityKind.council.displayName, "议会并发")
        XCTAssertEqual(MultiModeActivityKind.debate.displayName, "多轮辩论")
        XCTAssertEqual(MultiModeActivityKind.tournament.displayName, "擂台淘汰赛")
        XCTAssertEqual(MultiModeActivityKind.deepResearch.displayName, "深入研究")
        XCTAssertEqual(MultiModeActivityKind.meetingTranscription.displayName, "实时会议纪要")

        // 别名与历史值兼容
        XCTAssertEqual(MultiModeActivityKind.resolve("deep"), .deepResearch)
        XCTAssertEqual(MultiModeActivityKind.resolve("深入模式"), .deepResearch)
        XCTAssertEqual(MultiModeActivityKind.resolve("compare"), .council)
        XCTAssertEqual(MultiModeActivityKind.resolve("arena"), .tournament)
        XCTAssertEqual(MultiModeActivityKind.resolve("meeting"), .meetingTranscription)
        XCTAssertEqual(MultiModeActivityKind.resolve(nil), .deepResearch)

        // ConversationMode 映射
        XCTAssertEqual(MultiModeActivityKind.from(conversationMode: .council), .council)
        XCTAssertEqual(MultiModeActivityKind.from(conversationMode: .compare), .council)
        XCTAssertEqual(MultiModeActivityKind.from(conversationMode: .debate), .debate)
        XCTAssertEqual(MultiModeActivityKind.from(conversationMode: .tournament), .tournament)
        XCTAssertEqual(MultiModeActivityKind.from(conversationMode: .direct, isDeepAgent: true), .deepResearch)
    }

    // MARK: - 2. 多模式进度模型计算

    func testCouncilDebateTournamentDeepResearchAndMeetingProgressCalculations() {
        let convID = UUID()

        // 议会并发（单轮 4 模型，3 个已回复）
        let council = MultiModeActivityProgress(
            mode: .council,
            title: "对比三种分布式缓存方案",
            conversationID: convID,
            completedModels: 3,
            totalModels: 4,
            currentRound: 1,
            totalRounds: 1
        )
        XCTAssertEqual(council.progressFraction, 0.75, accuracy: 0.0001)
        XCTAssertEqual(council.statusSummaryText, "3/4 模型已回复")
        XCTAssertEqual(council.compactBadgeText, "3/4")

        // 多轮辩论（共 3 轮，第 2 轮，3/4 模型已回复）
        let debate = MultiModeActivityProgress(
            mode: .debate,
            title: "AI Agent 是否会取代传统 SaaS",
            conversationID: convID,
            completedModels: 3,
            totalModels: 4,
            currentRound: 2,
            totalRounds: 3
        )
        // (1 completed prior round + 0.75) / 3 = 0.5833...
        XCTAssertEqual(debate.progressFraction, 1.75 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(debate.statusSummaryText, "3/4 模型已回复 · 第 2 轮")
        XCTAssertEqual(debate.compactBadgeText, "3/4")

        // 擂台淘汰赛（溢出值自动钳制）
        let tournament = MultiModeActivityProgress(
            mode: .tournament,
            title: "代码重构擂台赛",
            conversationID: convID,
            completedModels: 9,
            totalModels: 4,
            currentRound: 2,
            totalRounds: 2
        )
        XCTAssertEqual(tournament.normalizedCompletedModels, 4)
        XCTAssertEqual(tournament.progressFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(tournament.statusSummaryText, "4/4 模型已回复 · 第 2 轮")

        // 深入研究（按工具轮次推进，totalModels == 0）
        let deep = MultiModeActivityProgress(
            mode: .deepResearch,
            title: "调研 Swift 6.2 并发变更",
            conversationID: convID,
            phase: "联网搜索…",
            completedModels: 0,
            totalModels: 0,
            currentRound: 3,
            totalRounds: 12
        )
        XCTAssertEqual(deep.progressFraction, 0.25, accuracy: 0.0001)
        XCTAssertEqual(deep.statusSummaryText, "第 3/12 轮")
        XCTAssertEqual(deep.compactBadgeText, "3/12")

        // 实时会议纪要（开放式流：无固定模型数与轮次）
        let meeting = MultiModeActivityProgress(
            mode: .meetingTranscription,
            title: "周四架构评审会",
            conversationID: convID,
            phase: "张工 · 已转写 18 条发言",
            completedModels: 0,
            totalModels: 0,
            currentRound: 18,
            totalRounds: 0
        )
        XCTAssertEqual(meeting.progressFraction, 0.0, accuracy: 0.0001)
        XCTAssertEqual(meeting.statusSummaryText, "张工 · 已转写 18 条发言")
        XCTAssertEqual(meeting.compactBadgeText, "实时")

        // 正常完成 vs 用户停止
        let done = MultiModeActivityProgress(
            mode: .meetingTranscription,
            title: "周四架构评审会",
            completed: true,
            cancelled: false
        )
        XCTAssertEqual(done.progressFraction, 1.0, accuracy: 0.0001)
        XCTAssertEqual(done.statusSummaryText, "已完成")
        XCTAssertEqual(done.compactBadgeText, "完成")

        let stopped = MultiModeActivityProgress(
            mode: .debate,
            title: "测试辩论",
            completedModels: 1,
            totalModels: 4,
            currentRound: 1,
            totalRounds: 3,
            completed: true,
            cancelled: true
        )
        XCTAssertEqual(stopped.progressFraction, 0.25 / 3.0, accuracy: 0.0001)
        XCTAssertEqual(stopped.statusSummaryText, "已停止")
        XCTAssertEqual(stopped.compactBadgeText, "已停")
    }

    // MARK: - 3. 精准会话深链与小组件快捷深链构造

    func testDeepLinkBuildersAndConversationIDRoundTrip() {
        let convID = UUID()
        let openURL = MultiModeActivityDeepLink.openConversationURL(id: convID)
        XCTAssertEqual(openURL.absoluteString, "kown://open?id=\(convID.uuidString)")
        XCTAssertEqual(MultiModeActivityDeepLink.extractConversationID(from: openURL), convID)

        // 空/空白 ID 安全回退到 kown://ask
        XCTAssertEqual(MultiModeActivityDeepLink.openConversationURL(id: nil).absoluteString, "kown://ask")
        XCTAssertEqual(MultiModeActivityDeepLink.openConversationURL(idString: "   ").absoluteString, "kown://ask")
        XCTAssertNil(MultiModeActivityDeepLink.extractConversationID(from: URL(string: "kown://ask")!))

        // 快捷中心高频入口深链
        XCTAssertEqual(MultiModeActivityDeepLink.newCouncilURL().absoluteString, "kown://new?mode=council")
        XCTAssertEqual(MultiModeActivityDeepLink.newCompareURL().absoluteString, "kown://new?mode=compare")
        XCTAssertEqual(MultiModeActivityDeepLink.newDebateURL().absoluteString, "kown://new?mode=debate")
        XCTAssertEqual(MultiModeActivityDeepLink.voiceChatURL().absoluteString, "kown://voice")
        XCTAssertEqual(MultiModeActivityDeepLink.workspaceHubURL().absoluteString, "kown://workspace")
        XCTAssertEqual(
            MultiModeActivityDeepLink.workspaceHubURL(section: "briefing").absoluteString,
            "kown://workspace?section=briefing"
        )

        let askURL = MultiModeActivityDeepLink.quickAskURL(
            mode: .council,
            prompt: "总结今日要点",
            autoSend: true
        )
        let components = URLComponents(url: askURL, resolvingAgainstBaseURL: false)
        XCTAssertEqual(components?.scheme, "kown")
        XCTAssertEqual(components?.host, "ask")
        XCTAssertEqual(components?.queryItems?.first(where: { $0.name == "mode" })?.value, "council")
        XCTAssertEqual(components?.queryItems?.first(where: { $0.name == "q" })?.value, "总结今日要点")
        XCTAssertEqual(components?.queryItems?.first(where: { $0.name == "send" })?.value, "1")
    }

    // MARK: - 4. 取消信号持久化、匹配与过期同步

    func testCancelSignalStoreMatchConsumeAndExpiry() {
        let suiteName = "kown.test.cancelSignal.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MultiModeActivityCancelSignalStore(
            userDefaults: defaults,
            storageKey: "test.cancel.v1",
            ttl: 60
        )
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let targetConv = UUID()
        let otherConv = UUID()

        XCTAssertFalse(store.isCancelRequested(forTaskID: "task-1", conversationID: targetConv, now: now))

        let written = store.writeCancelSignal(taskID: "task-1", conversationID: targetConv, now: now)
        XCTAssertEqual(written.taskID, "task-1")
        XCTAssertEqual(written.conversationUUID, targetConv)

        // 精准匹配目标任务或会话，不误伤其他任务
        XCTAssertTrue(store.isCancelRequested(forTaskID: "task-1", conversationID: nil, now: now.addingTimeInterval(10)))
        XCTAssertTrue(store.isCancelRequested(forTaskID: "other", conversationID: targetConv, now: now.addingTimeInterval(10)))
        XCTAssertFalse(store.isCancelRequested(forTaskID: "other", conversationID: otherConv, now: now.addingTimeInterval(10)))

        // 消费一次后清空
        let consumed = store.consumeCancelSignal(forTaskID: "task-1", conversationID: targetConv, now: now.addingTimeInterval(15))
        XCTAssertEqual(consumed, written)
        XCTAssertNil(store.pendingCancelSignal(now: now.addingTimeInterval(16)))

        // 过期自动失效
        _ = store.writeCancelSignal(taskID: "task-exp", conversationID: nil, now: now)
        XCTAssertTrue(store.isCancelRequested(forTaskID: "task-exp", now: now.addingTimeInterval(59)))
        XCTAssertFalse(store.isCancelRequested(forTaskID: "task-exp", now: now.addingTimeInterval(61)))
        XCTAssertNil(store.pendingCancelSignal(now: now.addingTimeInterval(61)))
    }

    // MARK: - 5. MultiModeActivityBridge 全生命周期广播与取消回调同步

    @MainActor
    func testBridgeBroadcastsLifecycleAndSynchronizesCancelSignal() {
        let center = NotificationCenter()
        let suiteName = "kown.test.bridge.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MultiModeActivityCancelSignalStore(userDefaults: defaults, ttl: 120)
        let bridge = MultiModeActivityBridge(notificationCenter: center, cancelStore: store)

        struct CapturedEvent: Sendable {
            let name: Notification.Name
            let mode: String?
            let conversationID: String?
            let completedModels: Int?
            let currentRound: Int?
            let cancelled: Bool?
        }

        final class EventRecorder: @unchecked Sendable {
            private let lock = NSLock()
            private var storage: [CapturedEvent] = []
            func append(_ event: CapturedEvent) {
                lock.lock()
                defer { lock.unlock() }
                storage.append(event)
            }
            var events: [CapturedEvent] {
                lock.lock()
                defer { lock.unlock() }
                return storage
            }
        }

        let recorder = EventRecorder()
        let names: [Notification.Name] = [
            MultiModeActivityBridge.startedNotification,
            MultiModeActivityBridge.updatedNotification,
            MultiModeActivityBridge.endedNotification,
            MultiModeActivityBridge.cancelRequestedNotification
        ]
        let tokens = names.map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { note in
                let info = note.userInfo ?? [:]
                recorder.append(CapturedEvent(
                    name: name,
                    mode: info["mode"] as? String,
                    conversationID: info["conversationID"] as? String,
                    completedModels: info["completedModels"] as? Int,
                    currentRound: info["currentRound"] as? Int,
                    cancelled: info["cancelled"] as? Bool
                ))
            }
        }
        defer { tokens.forEach { center.removeObserver($0) } }

        var callbackRecord: MultiModeActivityCancelSignalStore.CancelSignalRecord?
        bridge.onCancelRequested = { record in
            callbackRecord = record
        }

        let convID = UUID()
        let started = bridge.start(
            mode: .debate,
            title: "多模型辩论：本地推理 vs 云端推理",
            conversationID: convID,
            totalModels: 4,
            totalRounds: 3,
            taskID: "debate-task-42"
        )
        XCTAssertEqual(started.deepLinkURL.absoluteString, "kown://open?id=\(convID.uuidString)")
        XCTAssertEqual(started.taskID, "debate-task-42")

        let updated = bridge.updateDebateProgress(
            completedModels: 3,
            totalModels: 4,
            round: 2,
            totalRounds: 3,
            phase: "第 2 轮交叉质询中…"
        )
        XCTAssertEqual(updated?.statusSummaryText, "3/4 模型已回复 · 第 2 轮")
        XCTAssertEqual(bridge.currentProgress?.completedModels, 3)

        // 模拟锁屏 / 灵动岛「停止任务」Intent 触发取消信号
        let cancelRecord = bridge.requestCancel(taskID: "debate-task-42", conversationID: convID)
        XCTAssertEqual(callbackRecord, cancelRecord)
        XCTAssertTrue(bridge.hasPendingCancel(taskID: "debate-task-42", conversationID: convID))
        XCTAssertEqual(bridge.currentProgress?.cancelled, true)
        XCTAssertEqual(bridge.currentProgress?.phase, "正在停止任务…")

        // 消费取消信号并结束任务
        let consumed = bridge.consumePendingCancel(taskID: "debate-task-42", conversationID: convID)
        XCTAssertEqual(consumed?.taskID, "debate-task-42")
        XCTAssertFalse(bridge.hasPendingCancel(taskID: "debate-task-42", conversationID: convID))

        let ended = bridge.end(success: false, cancelled: true)
        XCTAssertEqual(ended?.completed, true)
        XCTAssertEqual(ended?.cancelled, true)
        XCTAssertEqual(ended?.phase, "已停止")

        // 验证事件广播顺序与载荷
        let receivedEvents = recorder.events
        XCTAssertEqual(receivedEvents.map(\.name), [
            MultiModeActivityBridge.startedNotification,
            MultiModeActivityBridge.updatedNotification,
            MultiModeActivityBridge.cancelRequestedNotification,
            MultiModeActivityBridge.endedNotification
        ])
        XCTAssertEqual(receivedEvents[0].mode, "debate")
        XCTAssertEqual(receivedEvents[0].conversationID, convID.uuidString)
        XCTAssertEqual(receivedEvents[1].completedModels, 3)
        XCTAssertEqual(receivedEvents[1].currentRound, 2)
        XCTAssertEqual(receivedEvents[3].cancelled, true)
    }

    @MainActor
    func testBridgeModeSpecificConvenienceUpdaters() {
        let center = NotificationCenter()
        let suiteName = "kown.test.modes.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let store = MultiModeActivityCancelSignalStore(userDefaults: defaults)
        let bridge = MultiModeActivityBridge(notificationCenter: center, cancelStore: store)

        // 议会并发
        _ = bridge.start(mode: .council, title: "议会对比测试", totalModels: 4, totalRounds: 1)
        let council = bridge.updateCouncilProgress(completedModels: 4, totalModels: 4)
        XCTAssertEqual(council?.phase, "正在汇总主席结论…")
        XCTAssertEqual(council?.progressFraction ?? 0, 1.0, accuracy: 0.0001)

        // 擂台淘汰赛
        _ = bridge.start(mode: .tournament, title: "代码擂台", totalModels: 4, totalRounds: 2)
        let arena = bridge.updateTournamentProgress(completedModels: 2, totalModels: 4, round: 2, totalRounds: 2)
        XCTAssertEqual(arena?.statusSummaryText, "2/4 模型已回复 · 第 2 轮")
        XCTAssertEqual(arena?.progressFraction ?? 0, 0.75, accuracy: 0.0001)

        // 深入研究
        _ = bridge.start(mode: .deepResearch, title: "深度检索", totalModels: 0, totalRounds: 10)
        let deepRunning = bridge.updateDeepResearchStep(round: 2, displayName: "联网搜索", status: "running")
        XCTAssertEqual(deepRunning?.phase, "联网搜索…")
        let deepError = bridge.updateDeepResearchStep(round: 3, displayName: "网页抓取", status: "error")
        XCTAssertEqual(deepError?.phase, "网页抓取 失败，继续推进")
        let deepDone = bridge.updateDeepResearchStep(round: 4, displayName: "知识库检索", status: "done")
        XCTAssertEqual(deepDone?.phase, "知识库检索 ✓")

        // 实时会议纪要
        _ = bridge.start(mode: .meetingTranscription, title: "产品评审", totalModels: 0, totalRounds: 0)
        let meeting = bridge.updateMeetingTranscription(segmentCount: 12, speakerLabel: "主持人")
        XCTAssertEqual(meeting?.phase, "主持人 · 已转写 12 条发言")
        XCTAssertEqual(meeting?.compactBadgeText, "实时")
        let finished = bridge.end(success: true)
        XCTAssertEqual(finished?.progressFraction ?? 0, 1.0, accuracy: 0.0001)
        XCTAssertEqual(finished?.completed, true)
        XCTAssertEqual(finished?.cancelled, false)
    }
}
