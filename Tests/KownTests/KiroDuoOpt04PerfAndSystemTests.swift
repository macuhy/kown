import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// iPhone Duo 深度优化第 04 路回归:
/// 1) 深入模式灵动岛「停止任务」→ `DeepTaskEvents` / `MultiModeActivityBridge` → `vm.cancel()` 真取消闭环;
/// 2) `ConversationDiskWriter` 后台串行落盘、同步兜底与删除的顺序一致性;
/// 3) `ConversationIndexDB.syncDirectory` 按 50 条分段提交;
/// 4) `AppViewModel.activeRunGeneration` 发送代次防冲刷;
/// 5) `SettingsView` 首帧单双栏判定、几何去抖、紧凑头部折叠与页签历史。
@MainActor
final class KiroDuoOpt04PerfAndSystemTests: XCTestCase {

    // MARK: - 1. 深入模式取消闭环

    func testDeepTaskStartedUserInfoCarriesConversationAndTaskIDs() {
        let convID = UUID()
        let info = DeepTaskEvents.startedUserInfo(
            title: "深入调研",
            totalRounds: 12,
            conversationID: convID,
            taskID: "  deep-1  "
        )
        XCTAssertEqual(info["title"] as? String, "深入调研")
        XCTAssertEqual(info["totalRounds"] as? Int, 12)
        XCTAssertEqual(info["conversationID"] as? String, convID.uuidString)
        XCTAssertEqual(info["taskID"] as? String, "deep-1")

        // 旧调用方不传 ID:字段缺省,保持向后兼容。
        let legacy = DeepTaskEvents.startedUserInfo(title: "t", totalRounds: 6, conversationID: nil, taskID: nil)
        XCTAssertNil(legacy["conversationID"])
        XCTAssertNil(legacy["taskID"])
        let blank = DeepTaskEvents.startedUserInfo(title: "t", totalRounds: 6, conversationID: nil, taskID: "   ")
        XCTAssertNil(blank["taskID"])
    }

    func testDeepTaskPostStartedDeliversIDsToObservers() {
        let center = NotificationCenter()
        var received: [AnyHashable: Any]?
        let token = center.addObserver(forName: DeepTaskEvents.started, object: nil, queue: nil) { note in
            received = note.userInfo
        }
        defer { center.removeObserver(token) }

        let convID = UUID()
        DeepTaskEvents.postStarted(title: "深入", totalRounds: 12, conversationID: convID, taskID: "r-42", center: center)
        XCTAssertEqual(received?["conversationID"] as? String, convID.uuidString)
        XCTAssertEqual(received?["taskID"] as? String, "r-42")
    }

    func testBridgeTrackRegistersDeepTaskWithoutBroadcastingAndCancelSignalMatches() {
        let center = NotificationCenter()
        let suiteName = "kown.test.opt04.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let bridge = MultiModeActivityBridge(
            notificationCenter: center,
            cancelStore: MultiModeActivityCancelSignalStore(userDefaults: defaults, ttl: 120)
        )

        var startedCount = 0
        var endedCount = 0
        let startToken = center.addObserver(forName: MultiModeActivityBridge.startedNotification, object: nil, queue: nil) { _ in
            startedCount += 1
        }
        let endToken = center.addObserver(forName: MultiModeActivityBridge.endedNotification, object: nil, queue: nil) { _ in
            endedCount += 1
        }
        defer {
            center.removeObserver(startToken)
            center.removeObserver(endToken)
        }

        let convID = UUID()
        let tracked = bridge.track(mode: .deepResearch, title: "深入研究", conversationID: convID, taskID: "deep-7", totalRounds: 12)
        XCTAssertEqual(tracked.taskID, "deep-7")
        XCTAssertEqual(bridge.currentProgress?.conversationID, convID)
        XCTAssertEqual(startedCount, 0, "track 只登记,不能让 LiveActivityController 再 request 第二个 Activity")

        var callback: MultiModeActivityCancelSignalStore.CancelSignalRecord?
        bridge.onCancelRequested = { callback = $0 }

        // 模拟 StopLiveActivityTaskIntent → LiveActivityCancelSignalBridge.recordAndNotify 的广播格式。
        center.post(
            name: MultiModeActivityBridge.cancelRequestedNotification,
            object: nil,
            userInfo: ["taskID": "deep-7", "conversationID": convID.uuidString, "requestedAtTimestamp": Date().timeIntervalSince1970]
        )
        XCTAssertEqual(callback?.taskID, "deep-7")
        XCTAssertEqual(bridge.currentProgress?.cancelled, true)
        XCTAssertEqual(bridge.currentProgress?.phase, "正在停止任务…")

        XCTAssertTrue(MultiModeActivityBridge.shouldCancelActiveRun(
            record: callback!, activeTaskID: "deep-7", activeConversationID: convID, isRunning: true
        ))

        bridge.end(success: false, cancelled: true, broadcast: false)
        XCTAssertEqual(bridge.currentProgress?.completed, true)
        XCTAssertEqual(endedCount, 0, "broadcast: false 不应重复收尾 Activity")
    }

    func testShouldCancelActiveRunStrictMatching() {
        let convID = UUID()
        func record(_ task: String?, _ conv: String?) -> MultiModeActivityCancelSignalStore.CancelSignalRecord {
            .init(taskID: task, conversationID: conv, requestedAtTimestamp: 0)
        }
        // taskID 命中(深入模式此前 Activity 带随机 taskID、无 conversationID,旧逻辑永远不命中)
        XCTAssertTrue(MultiModeActivityBridge.shouldCancelActiveRun(
            record: record("r1", nil), activeTaskID: "r1", activeConversationID: convID, isRunning: true))
        // conversationID 命中(忽略大小写)
        XCTAssertTrue(MultiModeActivityBridge.shouldCancelActiveRun(
            record: record(nil, convID.uuidString.lowercased()), activeTaskID: "x", activeConversationID: convID, isRunning: true))
        // 通配信号
        XCTAssertTrue(MultiModeActivityBridge.shouldCancelActiveRun(
            record: record(nil, nil), activeTaskID: nil, activeConversationID: nil, isRunning: true))
        // 陈旧 Activity 的旧 taskID + 别的会话 → 不能误停新任务
        XCTAssertFalse(MultiModeActivityBridge.shouldCancelActiveRun(
            record: record("old", UUID().uuidString), activeTaskID: "r2", activeConversationID: convID, isRunning: true))
        // 没有任务在跑
        XCTAssertFalse(MultiModeActivityBridge.shouldCancelActiveRun(
            record: record("r1", nil), activeTaskID: "r1", activeConversationID: convID, isRunning: false))
    }

    func testKownAppCancelHandlerReallyCancelsMatchingDeepRun() {
        let vm = AppViewModel()
        let convID = UUID()
        let myGeneration = vm.beginRunGeneration(taskID: "deep-run-1")
        vm.isRunning = true
        vm.runningConvID = convID

        // 不相干的信号:不动当前任务
        KownApp.cancelActiveRunIfMatched(
            .init(taskID: "other", conversationID: UUID().uuidString, requestedAtTimestamp: 0),
            viewModel: vm
        )
        XCTAssertTrue(vm.isRunning)

        // 灵动岛只回传 taskID(深入模式 attributes 里的 taskID)→ 真正 cancel
        KownApp.cancelActiveRunIfMatched(
            .init(taskID: "deep-run-1", conversationID: nil, requestedAtTimestamp: 0),
            viewModel: vm
        )
        XCTAssertFalse(vm.isRunning)
        XCTAssertNil(vm.runningConvID)
        XCTAssertTrue(vm.isCurrentRunGeneration(myGeneration))
    }

    // MARK: - 2. 发送代次令牌

    func testActiveRunGenerationPreventsStaleCleanup() {
        let vm = AppViewModel()
        let first = vm.beginRunGeneration(taskID: "round-1")
        XCTAssertEqual(vm.activeRunTaskID, "round-1")
        XCTAssertTrue(vm.isCurrentRunGeneration(first))

        let second = vm.beginRunGeneration(taskID: "round-2")
        XCTAssertGreaterThan(second, first)
        XCTAssertEqual(vm.activeRunGeneration, second)
        XCTAssertFalse(vm.isCurrentRunGeneration(first), "被顶替的旧一轮必须识别为过期")

        // 旧一轮的异步收尾:代次不符,不能清掉新一轮的 taskID
        vm.finishRunGeneration(first)
        XCTAssertEqual(vm.activeRunTaskID, "round-2")

        vm.finishRunGeneration(second)
        XCTAssertNil(vm.activeRunTaskID)
        XCTAssertEqual(vm.activeRunGeneration, second, "收尾不回退代次")

        // 每个 VM 独立计数
        let other = AppViewModel()
        XCTAssertNil(other.activeRunTaskID)
    }

    // MARK: - 3. 会话后台落盘

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-opt04-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeConversation(id: UUID = UUID(), title: String, prompt: String, updatedAt: Date = Date()) -> Conversation {
        Conversation(
            id: id,
            title: title,
            mode: .direct,
            createdAt: updatedAt,
            updatedAt: updatedAt,
            turns: [Turn(prompt: prompt, systemPrompt: "", responses: ["p1": "回复:\(prompt)"])]
        )
    }

    private func decode(_ url: URL) throws -> Conversation {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Conversation.self, from: Data(contentsOf: url))
    }

    func testDiskWriterAsyncWritesKeepFIFOOrderAndIndexInBackground() throws {
        let dir = try makeTempDir()
        let db = ConversationIndexDB(path: ":memory:")
        let writer = ConversationDiskWriter(label: "kown.test.opt04.\(UUID().uuidString)", indexDBProvider: { db })
        let id = UUID()
        let url = dir.appendingPathComponent("\(id.uuidString).json")

        for version in 1...20 {
            writer.enqueueWrite(makeConversation(id: id, title: "v\(version)", prompt: "第 \(version) 版 量子退火"), to: url)
        }
        writer.drainIncludingIndex()

        let onDisk = try decode(url)
        XCTAssertEqual(onDisk.title, "v20", "串行队列必须保证最后入队的版本最后落盘")
        XCTAssertEqual(db.metadata(for: id)?.title, "v20")
        XCTAssertFalse(db.search(query: "量子退火").isEmpty, "后台索引队列应完成 FTS5 upsert")
    }

    func testDiskWriterSyncWriteOrdersAfterQueuedWritesAndDeleteIsNotResurrected() throws {
        let dir = try makeTempDir()
        let db = ConversationIndexDB(path: ":memory:")
        let writer = ConversationDiskWriter(label: "kown.test.opt04.\(UUID().uuidString)", indexDBProvider: { db })
        let id = UUID()
        let url = dir.appendingPathComponent("\(id.uuidString).json")

        writer.enqueueWrite(makeConversation(id: id, title: "async-old", prompt: "旧"), to: url)
        // 退出兜底同步写:必须排在已入队的后台写之后,读回即最新版本
        writer.writeSync([(makeConversation(id: id, title: "sync-new", prompt: "新"), url)])
        XCTAssertEqual(try decode(url).title, "sync-new")

        // 删除排在已入队写之后,迟到的写不能把文件「复活」
        writer.enqueueWrite(makeConversation(id: id, title: "late", prompt: "迟到"), to: url)
        writer.deleteSync(id: id, at: url)
        writer.drainIncludingIndex()
        XCTAssertFalse(FileManager.default.fileExists(atPath: url.path))
        XCTAssertNil(db.metadata(for: id))
    }

    func testDiskWriterCompactEncodingStaysDecodableAndLegacyPrettyFilesStillLoad() throws {
        let dir = try makeTempDir()
        let conv = makeConversation(title: "紧凑编码", prompt: "体积")
        let compact = try ConversationDiskWriter.makeEncoder().encode(conv)
        let compactText = String(decoding: compact, as: UTF8.self)
        XCTAssertFalse(compactText.contains("\n"), "常规落盘不再 prettyPrinted")

        let pretty = JSONEncoder()
        pretty.outputFormatting = [.prettyPrinted, .sortedKeys]
        pretty.dateEncodingStrategy = .iso8601
        let prettyData = try pretty.encode(conv)
        XCTAssertLessThan(compact.count, prettyData.count)

        // 旧版美化文件 + 新版紧凑文件都能被 loadOne 读回
        try prettyData.write(to: dir.appendingPathComponent("\(conv.id.uuidString).json"))
        XCTAssertEqual(ConversationStore.loadOne(id: conv.id, from: dir)?.title, "紧凑编码")
        let other = makeConversation(title: "新格式", prompt: "x")
        try ConversationDiskWriter.makeEncoder().encode(other)
            .write(to: dir.appendingPathComponent("\(other.id.uuidString).json"))
        XCTAssertEqual(ConversationStore.loadOne(id: other.id, from: dir)?.title, "新格式")
    }

    func testConversationStoreFlushAllWithoutPendingIsSafeDrain() {
        // 没有 pending 时 flushAll 只 drain 后台队列,立即返回且不抛错。
        ConversationStore.flushAll()
        ConversationStore.diskWriter.drain()
    }

    // MARK: - 4. FTS5 分段同步

    func testSyncBatchRangesSplitByFifty() {
        XCTAssertEqual(ConversationIndexDB.syncBatchSize, 50)
        XCTAssertEqual(ConversationIndexDB.syncBatchRanges(count: 0, batchSize: 50), [])
        XCTAssertEqual(ConversationIndexDB.syncBatchRanges(count: 50, batchSize: 50), [0..<50])
        XCTAssertEqual(ConversationIndexDB.syncBatchRanges(count: 120, batchSize: 50), [0..<50, 50..<100, 100..<120])
        XCTAssertEqual(ConversationIndexDB.syncBatchRanges(count: 3, batchSize: 0), [0..<1, 1..<2, 2..<3])
    }

    func testSyncDirectoryCommitsInBatchesAndKeepsIndexCorrect() throws {
        let dir = try makeTempDir()
        let db = ConversationIndexDB(path: ":memory:")
        let encoder = ConversationDiskWriter.makeEncoder()
        var ids: [UUID] = []
        for i in 0..<120 {
            let conv = makeConversation(
                title: "会话 \(i)",
                prompt: i == 77 ? "分段事务 唯一标记 zebra" : "普通 \(i)",
                updatedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(i))
            )
            ids.append(conv.id)
            try encoder.encode(conv).write(to: dir.appendingPathComponent("\(conv.id.uuidString).json"))
        }

        let stats = db.syncDirectory(dir)
        XCTAssertEqual(stats.scanned, 120)
        XCTAssertEqual(stats.indexed, 120)
        XCTAssertEqual(stats.totalCount, 120)
        XCTAssertEqual(db.lastSyncTransactionCount, 3, "120 条按 50 条分段 → 3 个事务")
        XCTAssertEqual(db.search(query: "zebra").first?.conversationID, ids[77])

        // 无改动二次同步:0 事务
        let idle = db.syncDirectory(dir)
        XCTAssertEqual(idle.indexed, 0)
        XCTAssertEqual(db.lastSyncTransactionCount, 0)

        // 删除 10 个文件:删除也走分段事务,索引同步移除
        for id in ids.prefix(10) {
            try FileManager.default.removeItem(at: dir.appendingPathComponent("\(id.uuidString).json"))
        }
        let removal = db.syncDirectory(dir, batchSize: 4)
        XCTAssertEqual(removal.removed, 10)
        XCTAssertEqual(removal.totalCount, 110)
        XCTAssertEqual(db.lastSyncTransactionCount, 3)
    }

    // MARK: - 5. 后台音频打断恢复

    func testBackgroundAudioResumesOnlyWhenInterruptionEndedWithShouldResume() {
        XCTAssertTrue(BackgroundAudioKeepalive.shouldResumeAfterInterruption(ended: true, shouldResumeOption: true, keepaliveWanted: true))
        XCTAssertFalse(BackgroundAudioKeepalive.shouldResumeAfterInterruption(ended: false, shouldResumeOption: true, keepaliveWanted: true))
        XCTAssertFalse(BackgroundAudioKeepalive.shouldResumeAfterInterruption(ended: true, shouldResumeOption: false, keepaliveWanted: true))
        XCTAssertFalse(BackgroundAudioKeepalive.shouldResumeAfterInterruption(ended: true, shouldResumeOption: true, keepaliveWanted: false))
        // 从未 start 时 stop 是安全 no-op
        BackgroundAudioKeepalive.shared.stop()
        XCTAssertFalse(BackgroundAudioKeepalive.shared.isActive)
    }

    // MARK: - 6. SettingsView 首帧单双栏 / 去抖 / 紧凑头部 / 页签历史

    func testSplitLayoutFirstFrameUsesConservativeDecisionInsteadOfAlwaysSplit() {
        typealias S = SettingsView
        // 外屏 compact:任何宽度都是单栏
        XCTAssertFalse(S.usesSplitSettingsLayout(horizontal: .compact, vertical: .regular, availableWidth: 0))
        // 未知 size class + 未量到宽度:不再默认双栏
        XCTAssertFalse(S.usesSplitSettingsLayout(horizontal: nil, vertical: nil, availableWidth: 0))
        // regular + 未量到宽度 + 上次实测外屏窄宽度提示 → 单栏,避免首帧双栏闪切
        XCTAssertFalse(S.usesSplitSettingsLayout(horizontal: .regular, vertical: .regular, availableWidth: 0, widthHint: 466))
        // regular + 未量到宽度 + 内屏宽度提示 → 双栏
        XCTAssertTrue(S.usesSplitSettingsLayout(horizontal: .regular, vertical: .regular, availableWidth: 0, widthHint: 669))
        // regular + 无提示 → 按 size class 保守判定
        XCTAssertTrue(S.usesSplitSettingsLayout(horizontal: .regular, vertical: .regular, availableWidth: 0))
        // 已量到宽度时以实测为准(跨 620pt 阈值)
        XCTAssertFalse(S.usesSplitSettingsLayout(horizontal: .regular, vertical: .regular, availableWidth: 619, widthHint: 900))
        XCTAssertTrue(S.usesSplitSettingsLayout(horizontal: .regular, vertical: .regular, availableWidth: 620))
        // 高度 compact(横屏手机)仍单栏
        XCTAssertFalse(S.usesSplitSettingsLayout(horizontal: .regular, vertical: .compact, availableWidth: 900))
    }

    func testGeometryChangeToleranceDebouncesSubpointJitter() {
        XCTAssertEqual(SettingsView.geometryChangeTolerance, 0.5)
        XCTAssertFalse(SettingsView.exceedsGeometryTolerance(CGSize(width: 466, height: 678), CGSize(width: 466.3, height: 678.4)))
        XCTAssertTrue(SettingsView.exceedsGeometryTolerance(CGSize(width: 466, height: 678), CGSize(width: 466.5, height: 678)))
        XCTAssertTrue(SettingsView.exceedsGeometryTolerance(CGSize.zero, CGSize(width: 669, height: 800)))
        XCTAssertFalse(SettingsView.exceedsGeometryTolerance(CGFloat(20), CGFloat(20.2)))
        XCTAssertTrue(SettingsView.exceedsGeometryTolerance(CGFloat(0), CGFloat(44)))
    }

    func testCompactHeaderPolicyGivesOuterScreenContentAtLeastSeventyPercent() {
        typealias P = SettingsView.CompactHeaderPolicy
        let outerHeight: CGFloat = 678

        let expanded = P.visibility(collapsed: false, searchFocused: false, searchExpanded: false, isSearching: false)
        XCTAssertTrue(expanded.showsGroupChips)
        XCTAssertTrue(expanded.showsSubtitle)
        XCTAssertFalse(expanded.showsSearchField, "搜索框默认收进标题行放大镜")
        XCTAssertGreaterThanOrEqual(P.contentFraction(containerHeight: outerHeight, v: expanded), 0.70)
        XCTAssertLessThan(P.estimatedHeight(for: expanded), 200, "旧版固定头部约 330pt")

        let collapsed = P.visibility(collapsed: true, searchFocused: false, searchExpanded: false, isSearching: false)
        XCTAssertFalse(collapsed.showsGroupChips)
        XCTAssertFalse(collapsed.showsSubtitle)
        XCTAssertTrue(collapsed.showsTabPills, "折叠态保留页签胶囊")
        XCTAssertLessThan(P.estimatedHeight(for: collapsed), P.estimatedHeight(for: expanded))
        XCTAssertGreaterThanOrEqual(P.contentFraction(containerHeight: outerHeight, v: collapsed), 0.75)

        // 搜索框聚焦弹键盘:自动折叠分组头
        let focused = P.visibility(collapsed: false, searchFocused: true, searchExpanded: true, isSearching: false)
        XCTAssertTrue(focused.showsSearchField)
        XCTAssertFalse(focused.showsGroupChips)

        let searching = P.visibility(collapsed: false, searchFocused: false, searchExpanded: false, isSearching: true)
        XCTAssertTrue(searching.showsSearchField)
        XCTAssertTrue(searching.showsSearchHits)
        XCTAssertGreaterThanOrEqual(P.contentFraction(containerHeight: outerHeight, v: searching), 0.65)

        // 上滑折叠、下拉展开,阈值内保持不变
        XCTAssertTrue(P.collapsedState(afterDragTranslation: -40, currentlyCollapsed: false))
        XCTAssertFalse(P.collapsedState(afterDragTranslation: 40, currentlyCollapsed: true))
        XCTAssertTrue(P.collapsedState(afterDragTranslation: 10, currentlyCollapsed: true))
        XCTAssertFalse(P.collapsedState(afterDragTranslation: -10, currentlyCollapsed: false))
    }

    func testTabHistoryRecordsAndPopsPreviousTabs() {
        var history = SettingsView.TabHistory()
        XCTAssertFalse(history.canGoBack)

        history.record(from: .providers, to: .usage)
        history.record(from: .usage, to: .privacy)
        history.record(from: .privacy, to: .privacy) // 同页签不入栈
        XCTAssertEqual(history.stack, [.providers, .usage])
        XCTAssertEqual(history.previous, .usage)

        XCTAssertEqual(history.popPrevious(current: .privacy), .usage)
        XCTAssertEqual(history.popPrevious(current: .usage), .providers)
        XCTAssertNil(history.popPrevious(current: .providers))

        // 弹出时跳过与当前页签相同的条目
        var dup = SettingsView.TabHistory(stack: [.memory, .backup])
        XCTAssertEqual(dup.popPrevious(current: .backup), .memory)

        // 容量上限
        var capped = SettingsView.TabHistory()
        let tabs = SettingsView.Tab.iOSSettingsTabs
        for i in 0..<(SettingsView.TabHistory.capacity + 8) {
            capped.record(from: tabs[i % tabs.count], to: tabs[(i + 1) % tabs.count])
        }
        XCTAssertEqual(capped.stack.count, SettingsView.TabHistory.capacity)
    }

    func testMatchedSearchTermsExplainWhyTabMatched() {
        let hits = SettingsView.Tab.usage.matchedSearchTerms(query: "预算")
        XCTAssertTrue(hits.contains("月度预算"))
        XCTAssertTrue(SettingsView.Tab.performance.matchedSearchTerms(query: "面板数").contains("每行面板数"))
        XCTAssertTrue(SettingsView.Tab.privacy.matchedSearchTerms(query: "").isEmpty)
        XCTAssertLessThanOrEqual(SettingsView.Tab.providers.matchedSearchTerms(query: "a", limit: 3).count, 3)
    }
}
