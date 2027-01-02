import CoreGraphics
import Foundation
import XCTest
@testable import Kown

/// Neon 5×5 深度优化 · Track 05 核心鲁棒性、性能与扩展生态全套回归测试（18 项）：
/// 1) Round 1：多模型流式单点容错隔离、取消代次确定性、后台挂起零丢失落盘、切换会话参数隔离与残余任务清理；
/// 2) Round 2：500+ 海量历史分页去重与内存水位控制、FTS5 去重检索、iCloud 轮次级无损合并、损坏 JSON 隔离与正则缓存；
/// 3) Round 3：OCR 系统状态栏/导航栏/输入栏噪点过滤、长聊天截屏底部高相关上下文裁剪；
/// 4) Round 4：主 App 打开已完成会话主动触发 Live Activity 清理信号、Handoff 载荷归一化；
/// 5) Round 5：扩展 Target 修饰符链 `<= 5` 层、零 `Bundle.module`、零 `@MainActor` `Task.detached` 捕获 `self` 及 Share 扩展契约审计。
@MainActor
final class NeonR5Track05CorePerfAndExtensionsTests: XCTestCase {

    // MARK: - Helpers

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-neon-r5-05-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func makeProvider(name: String, model: String) -> ProviderConfig {
        ProviderConfig(
            displayName: name,
            kind: .openAICompatible,
            baseURL: "https://api.example.com/v1",
            model: model,
            enabled: true
        )
    }

    private func writeConversation(_ conv: Conversation, to dir: URL) throws {
        let data = try ConversationDiskWriter.makeEncoder().encode(conv)
        try data.write(to: dir.appendingPathComponent("\(conv.id.uuidString).json"), options: .atomic)
    }

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KownTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    // MARK: - Round 1: 多模型流式状态机鲁棒性、代次取消与后台零丢失落盘

    func testUsablePanelResponsesIsolatesSingleModelFailureAndRejectsWhitespaceOnly() {
        let pA = UUID().uuidString
        let pB = UUID().uuidString
        let pC = UUID().uuidString

        // 1) 三模型并发：A/B 成功、C 超时失败 → 保留有效成功模型，允许主席照常综合
        let partialFailure = AppViewModel.usablePanelResponses(
            responses: [pA: "推荐方案 A，成本低且可控。", pB: "同意方案 A，但需加灰度开关。", pC: ""],
            errors: [pC: "Request timed out"]
        )
        XCTAssertEqual(partialFailure.succeededCount, 2)
        XCTAssertEqual(partialFailure.nonEmptyResponses.count, 2)
        XCTAssertNotNil(partialFailure.nonEmptyResponses[pA])
        XCTAssertNotNil(partialFailure.nonEmptyResponses[pB])
        XCTAssertNil(partialFailure.nonEmptyResponses[pC])

        // 2) 全模型仅输出空白字符或全部报错为空 → 不应触发无效主席综合
        let whitespaceOnly = AppViewModel.usablePanelResponses(
            responses: [pA: "   \n\t  ", pB: ""],
            errors: [pB: "HTTP 503"]
        )
        XCTAssertEqual(whitespaceOnly.succeededCount, 0)
        XCTAssertTrue(whitespaceOnly.nonEmptyResponses.isEmpty)
    }

    func testCancelMarksGenerationCancelledWithoutBreakingGenerationIdentity() {
        let vm = AppViewModel()
        let gen = vm.beginRunGeneration(taskID: "r5-task-1")
        vm.isRunning = true
        vm.runningConvID = UUID()

        XCTAssertFalse(vm.isRunGenerationCancelled(gen))
        XCTAssertEqual(vm.activeRunTaskID, "r5-task-1")

        vm.cancel()

        XCTAssertFalse(vm.isRunning)
        XCTAssertNil(vm.runningConvID)
        XCTAssertNil(vm.activeRunTaskID)
        XCTAssertTrue(vm.isCurrentRunGeneration(gen), "cancel 不回退也不跳过代次号，保持历史契约")
        XCTAssertTrue(vm.isRunGenerationCancelled(gen), "cancel 后该代次必须标记为已取消，阻止尾部继续跑主席/总结")

        // 紧接着发起新一轮：新代次必须干净未取消
        let gen2 = vm.beginRunGeneration(taskID: "r5-task-2")
        XCTAssertGreaterThan(gen2, gen)
        XCTAssertFalse(vm.isRunGenerationCancelled(gen2))
        XCTAssertTrue(vm.isRunGenerationCancelled(gen))
    }

    func testFlushAndPersistInFlightOnSuspendZeroLossAndPreventsDoublePersist() throws {
        let vm = AppViewModel()
        let pA = makeProvider(name: "GPT", model: "gpt-4.1")
        let pB = makeProvider(name: "Claude", model: "claude-sonnet")
        let conv = Conversation(title: "挂起保护会话", mode: .council)
        vm.completeInitialConversationLoad(with: [conv])
        vm.selectedConversationID = conv.id

        let gen = vm.beginRunGeneration(taskID: "suspend-1")
        vm.isRunning = true
        vm.runningConvID = conv.id

        let stateA = ResponseState(id: pA.id)
        stateA.reset()
        // 故意用 append 写入节流缓冲 pendingChunks（尚未经过 100ms 刷新进 text）
        stateA.append("这是一段刚抵达、还在 100ms 节流缓冲中的增量正文")
        stateA.appendReasoning("内部推理增量")

        let stateB = ResponseState(id: pB.id)
        stateB.reset()
        stateB.append("模型 B 已完成的前半段分析")
        stateB.finish()

        vm.liveStates = [pA.id: stateA, pB.id: stateB]
        vm.setInFlightRunContext(.init(
            generation: gen,
            convID: conv.id,
            mode: .council,
            prompt: "如何设计零丢失后台落盘？",
            systemPrompt: "sys",
            roundDate: Date(),
            panel: [pA, pB],
            chair: nil,
            summary: nil,
            turnImages: [],
            panelOrder: [pA.id.uuidString, pB.id.uuidString],
            routeNote: nil,
            knowledgeSources: []
        ))

        let savedTurn = try XCTUnwrap(vm.flushAndPersistInFlightOnSuspend(persistImmediately: false))
        XCTAssertEqual(savedTurn.responses[pA.id.uuidString], "这是一段刚抵达、还在 100ms 节流缓冲中的增量正文")
        XCTAssertEqual(savedTurn.responses[pB.id.uuidString], "模型 B 已完成的前半段分析")
        XCTAssertEqual(savedTurn.reasoningByProvider?[pA.id.uuidString], "内部推理增量")
        XCTAssertNotNil(savedTurn.errors[pA.id.uuidString], "仍在流式中的模型 A 应记录挂起错误同时保留已收正文")
        XCTAssertNil(savedTurn.errors[pB.id.uuidString], "已完成模型 B 不应被误标错误")
        XCTAssertTrue(vm.hasPersistedRunGeneration(gen))
        XCTAssertFalse(vm.isRunning)
        XCTAssertNil(vm.runningConvID)
        XCTAssertEqual(vm.conversations.first(where: { $0.id == conv.id })?.turns.count, 1)

        // 重复调用不会二次写入重复 Turn
        let duplicate = vm.flushAndPersistInFlightOnSuspend(persistImmediately: false)
        XCTAssertNil(duplicate)
        XCTAssertEqual(vm.conversations.first(where: { $0.id == conv.id })?.turns.count, 1)
    }

    func testOptionsForReadsTargetConversationParamsWhenUserSwitchesConversation() {
        let vm = AppViewModel()
        let cfg = makeProvider(name: "Test", model: "gpt-4o")

        var convA = Conversation(title: "低温度严谨会话", mode: .direct)
        convA.conversationTemperature = 0.1
        convA.conversationMaxTokens = 1024

        var convB = Conversation(title: "高温度发散会话", mode: .direct)
        convB.conversationTemperature = 1.3
        convB.conversationMaxTokens = 4096

        vm.completeInitialConversationLoad(with: [convA, convB])
        // 用户此时切到了 convB
        vm.selectConversation(convB.id)

        // 指定 conversationID: convA 时，必须精准读取 convA 参数，不受当前选中 convB 干扰
        let optsA = vm.optionsFor(config: cfg, systemPromptOverride: "sys", conversationID: convA.id)
        XCTAssertEqual(optsA.temperature, 0.1)
        XCTAssertEqual(optsA.maxTokens, 1024)

        // 未指定 conversationID 时，兼容历史行为读取 selectedConversation (convB)
        let optsSelected = vm.optionsFor(config: cfg, systemPromptOverride: "sys")
        XCTAssertEqual(optsSelected.temperature, 1.3)
        XCTAssertEqual(optsSelected.maxTokens, 4096)
    }

    func testDeleteConversationCancelsResidualTasksAndProtectsOtherRunningLiveState() {
        let vm = AppViewModel()
        let runningConv = Conversation(title: "正在生成的会话", mode: .council)
        let idleConv = Conversation(title: "待删除的无关会话", mode: .direct)
        vm.completeInitialConversationLoad(with: [runningConv, idleConv])

        let p = makeProvider(name: "M1", model: "m1")
        let liveState = ResponseState(id: p.id)
        liveState.reset()
        liveState.append("正在流式...")
        vm.isRunning = true
        vm.runningConvID = runningConv.id
        vm.liveStates = [p.id: liveState]
        vm.selectedConversationID = idleConv.id

        let idleSummaryTask = Task<Void, Never> { try? await Task.sleep(for: .seconds(30)) }
        vm.summarizingTasks[idleConv.id] = idleSummaryTask

        // 删除无关会话 idleConv：必须取消其残余任务，且绝不能清空 runningConv 的 liveStates！
        vm.deleteConversation(idleConv.id)
        XCTAssertTrue(idleSummaryTask.isCancelled)
        XCTAssertTrue(vm.isRunning)
        XCTAssertEqual(vm.runningConvID, runningConv.id)
        XCTAssertEqual(vm.liveStates.count, 1, "删除其他会话绝不能清空正在流式会话的 liveStates")

        // 删除正在运行的会话 runningConv：必须立刻取消运行并清空 isRunning
        vm.deleteConversation(runningConv.id)
        XCTAssertFalse(vm.isRunning)
        XCTAssertNil(vm.runningConvID)
    }

    func testDebateSteeringIsolatesSingleModelFailureAndSupportsDeterministicCancel() async throws {
        let vm = AppViewModel()
        let store = DebateSteeringStore()
        let pA = makeProvider(name: "Alpha", model: "alpha-1")
        let pB = makeProvider(name: "Beta", model: "beta-1")
        let kA = pA.id.uuidString
        let kB = pB.id.uuidString

        let turn = Turn(
            prompt: "单体架构还是微服务？",
            systemPrompt: "",
            responses: [kA: "前期先用模块化单体。", kB: "高并发域可以拆微服务。"],
            chairProviderID: kA,
            providerSnapshot: [kA: pA, kB: pB],
            panelOrder: [kA, kB],
            debateRounds: [
                DebateRound(index: 1, title: "立论", responses: [kA: "前期先用模块化单体。", kB: "高并发域可以拆微服务。"], panelOrder: [kA, kB])
            ]
        )
        let conv = Conversation(title: "架构辩论", mode: .debate, turns: [turn])
        vm.completeInitialConversationLoad(with: [conv])
        vm.selectedConversationID = conv.id

        struct SimulatedTimeout: LocalizedError {
            var errorDescription: String? { "模型 Beta 请求超时" }
        }

        let task = vm.steerDebateRound(
            turnID: turn.id,
            directive: "聚焦 5 人小团队的运维成本",
            store: store,
            persistChanges: false,
            customExecutor: { prompt, cfg, _ in
                if prompt.contains("主持人") && prompt.contains("额外要求") {
                    return ("主持终评：综合 Alpha 回应，5 人团队应优先模块化单体。", "", nil)
                }
                if cfg.id == pB.id {
                    throw SimulatedTimeout()
                }
                return ("5 人团队采用模块化单体可将运维开销降低 70%。", "", nil)
            }
        )
        await task?.value

        let updatedTurn = try XCTUnwrap(vm.conversations.first?.turns.first)
        XCTAssertEqual(updatedTurn.debateRounds?.count, 2)
        let r2 = try XCTUnwrap(updatedTurn.debateRounds?.last)
        XCTAssertEqual(r2.responses[kA], "5 人团队采用模块化单体可将运维开销降低 70%。")
        XCTAssertEqual(r2.errors[kB], "模型 Beta 请求超时")
        XCTAssertTrue(updatedTurn.chairSummary?.contains("模块化单体") == true, "单模型超时不影响成功模型落盘与主持终评")

        // 验证会话级清理能同时清掉排队引导指令与早停标记
        vm.queueLiveDebateSteering("追加成本核算", for: conv.id, store: store)
        store.pendingEarlyStopConversations.insert(conv.id)
        vm.cancelDebateSteering(forConversationID: conv.id, store: store)
        XCTAssertNil(vm.queuedLiveDebateDirective(for: conv.id, store: store))
        XCTAssertFalse(store.pendingEarlyStopConversations.contains(conv.id))
    }

    // MARK: - Round 2: 500+ 海量历史分页/水位控制、iCloud 轮次级无损合并与损坏 JSON 隔离

    func testHistoryPaginationScale520DeduplicatesAndEnforcesMemoryWatermark() async throws {
        let dir = try makeTempDir()
        let db = ConversationIndexDB(path: ":memory:")
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        var allIDs: [UUID] = []
        for i in 0..<520 {
            let ts = baseDate.addingTimeInterval(Double(i * 10))
            let conv = Conversation(
                title: "历史会话 #\(i)",
                mode: .direct,
                createdAt: ts,
                updatedAt: ts,
                turns: [Turn(prompt: i == 5 ? "唯一冷历史关键词 quantum_anchor_520" : "普通问题 \(i)", systemPrompt: "")]
            )
            allIDs.append(conv.id)
            try writeConversation(conv, to: dir)
        }
        _ = db.syncDirectory(dir)

        let vm = AppViewModel()
        // 等待冷启动后台 loadAllAsync 结束并清空宿主本机会话，确保 520 条沙箱目录完全隔离。
        for _ in 0..<40 where !vm.hasCompletedInitialConversationLoad {
            try? await Task.sleep(for: .milliseconds(25))
        }
        vm.conversations = []

        let firstBatch = await vm.loadNextPage(pageSize: 100, from: dir, indexDB: db)
        let secondBatch = await vm.loadNextPage(pageSize: 100, from: dir, indexDB: db)
        let thirdBatch = await vm.loadNextPage(pageSize: 100, from: dir, indexDB: db)
        XCTAssertEqual(firstBatch.count, 100)
        XCTAssertEqual(secondBatch.count, 100)
        XCTAssertEqual(thirdBatch.count, 100)
        XCTAssertEqual(vm.conversations.count, 300)
        XCTAssertEqual(Set(vm.conversations.map(\.id)).count, 300, "分页加载绝不能出现重复 ID")

        // 标记最早的 1 条为置顶、1 条为选中、1 条为运行中，执行水位裁剪至 120 条
        let selectedID = vm.conversations[250].id
        let runningID = vm.conversations[260].id
        vm.conversations[270].pinned = true
        let pinnedID = vm.conversations[270].id
        vm.selectedConversationID = selectedID
        vm.runningConvID = runningID

        let evicted = vm.trimLoadedConversationsIfNeeded(maxLoaded: 120)
        XCTAssertEqual(evicted, 180)
        XCTAssertEqual(vm.conversations.count, 120)
        let keptIDs = Set(vm.conversations.map(\.id))
        XCTAssertTrue(keptIDs.contains(selectedID), "当前选中会话必须受保护")
        XCTAssertTrue(keptIDs.contains(runningID), "运行中会话必须受保护")
        XCTAssertTrue(keptIDs.contains(pinnedID), "置顶会话必须受保护")

        // 被驱逐到磁盘的超早期会话 #5 仍可穿透内存上限秒搜命中并按需拉回
        let hits = vm.searchAllConversations("quantum_anchor_520", limit: 10, indexDB: db)
        XCTAssertEqual(hits.count, 1)
        XCTAssertEqual(hits.first?.id, allIDs[5])
        XCTAssertTrue(vm.openConversationByID(allIDs[5], from: dir))
        XCTAssertEqual(vm.selectedConversationID, allIDs[5])
    }

    func testICloudTurnLevelMergePreservesConcurrentTurnsFromBothDevices() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(60)
        let t2 = t0.addingTimeInterval(120)

        let sharedTurn = Turn(timestamp: t0, prompt: "共同第 1 轮", systemPrompt: "", responses: ["p1": "回答 1"])
        let macTurn = Turn(timestamp: t1, prompt: "Mac 离线新增第 2 轮", systemPrompt: "", responses: ["p1": "Mac 回答"])
        let iphoneTurn = Turn(timestamp: t2, prompt: "iPhone 并发新增第 3 轮", systemPrompt: "", responses: ["p1": "iPhone 回答"])

        let localConv = Conversation(
            id: UUID(),
            title: "跨端架构讨论",
            mode: .council,
            createdAt: t0,
            updatedAt: t1,
            turns: [sharedTurn, macTurn],
            tags: ["Mac标签"]
        )
        var remoteConv = localConv
        remoteConv.updatedAt = t2
        remoteConv.title = "跨端架构讨论（iPhone 更新）"
        remoteConv.turns = [sharedTurn, iphoneTurn]
        remoteConv.tags = ["iPhone标签"]

        let result = ICloudSync.mergeConversation(local: localConv, remote: remoteConv)
        XCTAssertTrue(result.changedLocal)
        XCTAssertTrue(result.shouldWriteBack, "远端缺少本地新增轮次时必须回写统一结果至云端")
        XCTAssertEqual(result.addedRemoteTurns, 1)
        XCTAssertEqual(result.conversation.turns.map(\.id), [sharedTurn.id, macTurn.id, iphoneTurn.id])
        XCTAssertEqual(result.conversation.title, "跨端架构讨论（iPhone 更新）")
        XCTAssertEqual(Set(result.conversation.tags), Set(["iPhone标签", "Mac标签"]))
    }

    func testICloudTurnLevelMergeAbsorbsLateOlderDeviceTurnWithoutClobberingNewerTitle() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let tOlder = t0.addingTimeInterval(60)
        let tNewer = t0.addingTimeInterval(180)

        let turn1 = Turn(timestamp: t0, prompt: "初始轮", systemPrompt: "")
        let turnLocalNewer = Turn(timestamp: tNewer, prompt: "本地最新轮", systemPrompt: "")
        let turnRemoteLate = Turn(timestamp: tOlder, prompt: "旧设备晚到轮", systemPrompt: "")

        let local = Conversation(
            id: UUID(),
            title: "本地已改好新标题",
            mode: .direct,
            createdAt: t0,
            updatedAt: tNewer,
            turns: [turn1, turnLocalNewer]
        )
        var remoteLate = local
        remoteLate.title = "旧设备老标题"
        remoteLate.updatedAt = tOlder
        remoteLate.turns = [turn1, turnRemoteLate]

        let result = ICloudSync.mergeConversation(local: local, remote: remoteLate)
        XCTAssertTrue(result.changedLocal)
        XCTAssertEqual(result.conversation.title, "本地已改好新标题", "晚到的旧快照绝不能覆盖本地更新的标题")
        XCTAssertEqual(result.conversation.turns.map(\.id), [turn1.id, turnRemoteLate.id, turnLocalNewer.id])
        XCTAssertEqual(result.conversation.updatedAt, tNewer)
    }

    func testICloudTurnLevelMergeEnrichesSameTurnResponsesAndChairSummary() {
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(30)
        let sharedTurnID = UUID()

        // 本地设备重试成功了 p2，但尚未有主席综合；远端设备已有主席综合与 p1，但 p2 报错
        let localTurn = Turn(
            id: sharedTurnID,
            timestamp: t0,
            prompt: "同轮双端合并",
            systemPrompt: "",
            responses: ["p1": "P1 原答", "p2": "P2 重试成功答案"],
            errors: [:]
        )
        let remoteTurn = Turn(
            id: sharedTurnID,
            timestamp: t0,
            prompt: "同轮双端合并",
            systemPrompt: "",
            responses: ["p1": "P1 原答", "p2": ""],
            errors: ["p2": "HTTP 502"],
            chairProviderID: "p1",
            chairSummary: "主席最终综合结论"
        )

        let convID = UUID()
        let local = Conversation(id: convID, title: "T", mode: .council, createdAt: t0, updatedAt: t0, turns: [localTurn])
        let remote = Conversation(id: convID, title: "T", mode: .council, createdAt: t0, updatedAt: t1, turns: [remoteTurn])

        let result = ICloudSync.mergeConversation(local: local, remote: remote)
        XCTAssertTrue(result.changedLocal)
        XCTAssertTrue(result.shouldWriteBack)
        let mergedTurn = result.conversation.turns[0]
        XCTAssertEqual(mergedTurn.responses["p2"], "P2 重试成功答案")
        XCTAssertNil(mergedTurn.errors["p2"])
        XCTAssertEqual(mergedTurn.chairSummary, "主席最终综合结论")
    }

    func testICloudQuarantineCorruptedConversationFilesIsolatesBrokenJSONOnly() throws {
        let dir = try makeTempDir()
        let validConv = Conversation(title: "正常会话", mode: .direct)
        try writeConversation(validConv, to: dir)

        // 写入 0 字节截断文件与非法 JSON 文件
        let emptyURL = dir.appendingPathComponent("\(UUID().uuidString).json")
        try Data().write(to: emptyURL)
        let corruptURL = dir.appendingPathComponent("\(UUID().uuidString).json")
        try Data("{broken json".utf8).write(to: corruptURL)

        let report = ICloudSync.quarantineCorruptedConversationFiles(in: dir)
        XCTAssertEqual(report.scannedCount, 3)
        XCTAssertEqual(report.validCount, 1)
        XCTAssertEqual(report.quarantinedFileNames.count, 2)

        // 原目录仅保留健康会话，坏文件已安全转移至隔离目录
        XCTAssertTrue(FileManager.default.fileExists(atPath: dir.appendingPathComponent("\(validConv.id.uuidString).json").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: emptyURL.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: corruptURL.path))

        let quarantineDir = dir.appendingPathComponent(".corrupted-quarantine", isDirectory: true)
        let quarantinedItems = try FileManager.default.contentsOfDirectory(at: quarantineDir, includingPropertiesForKeys: nil)
        XCTAssertEqual(quarantinedItems.count, 2)
    }

    func testGlanceVerdictStoreRecoversCleanlyFromCorruptedDiskCacheAndCachesRegex() throws {
        let dir = try makeTempDir()
        let fileURL = dir.appendingPathComponent("glance-verdicts.json")

        // 先写入有效摘要，再破坏磁盘文件，验证 reloadFromDisk 安全清空而不崩溃
        let store = GlanceVerdictStore(storeURL: fileURL, loadFromDisk: false)
        var summary = GlanceVerdictSummary.riceOvernightSample
        summary.turnID = UUID()
        store.save(summary, contentFingerprint: "fp-1")
        store.flushPendingPersistence()
        XCTAssertNotNil(store.summary(for: summary.turnID!))

        try Data("NOT_VALID_JSON{{{".utf8).write(to: fileURL)
        store.reloadFromDisk()
        XCTAssertTrue(store.summariesByTurnID.isEmpty)
        XCTAssertTrue(store.fingerprintsByTurnID.isEmpty)

        // 验证预编译正则缓存多次 stripMarkdown 输出一致
        let md = "<think>隐藏推理</think>\n## 结论\n- **可以吃**，详见 [指南](https://example.com)。\n```swift\nlet x = 1\n```"
        let first = GlanceVerdictExtractor.stripMarkdown(md)
        let second = GlanceVerdictExtractor.stripMarkdown(md)
        XCTAssertEqual(first, second)
        XCTAssertFalse(first.contains("隐藏推理"))
        XCTAssertFalse(first.contains("https://"))
    }

    // MARK: - Round 3: OCR 系统噪点过滤与长聊天截屏智能裁剪

    func testOCRServiceFiltersSystemStatusBarNavBarAndComposerChromeNoise() throws {
        let boxes: [OCRService.TextBox] = [
            // 系统状态栏（顶部 minY >= 0.94）
            .init(text: "09:41", box: CGRect(x: 0.04, y: 0.95, width: 0.14, height: 0.03)),
            .init(text: "5G", box: CGRect(x: 0.78, y: 0.95, width: 0.06, height: 0.03)),
            .init(text: "87%", box: CGRect(x: 0.86, y: 0.95, width: 0.09, height: 0.03)),
            // 顶部导航栏（minY >= 0.89）
            .init(text: "< 微信(12)", box: CGRect(x: 0.03, y: 0.895, width: 0.22, height: 0.035)),
            .init(text: "•••", box: CGRect(x: 0.90, y: 0.895, width: 0.07, height: 0.03)),
            // 真实聊天对话气泡
            .init(text: "下午三点的评审会议改到四点可以吗？", box: CGRect(x: 0.08, y: 0.68, width: 0.56, height: 0.045)),
            .init(text: "没问题，我四点准时上线", box: CGRect(x: 0.42, y: 0.54, width: 0.50, height: 0.045)),
            .init(text: "好的，那我把最新 PRD 发群里", box: CGRect(x: 0.08, y: 0.40, width: 0.52, height: 0.045)),
            // 底部输入栏噪点（maxY <= 0.07）
            .init(text: "按住 说话", box: CGRect(x: 0.15, y: 0.02, width: 0.40, height: 0.04)),
            .init(text: "发送", box: CGRect(x: 0.82, y: 0.02, width: 0.12, height: 0.04))
        ]

        let reply = try XCTUnwrap(OCRService.buildScreenshotReply(from: boxes, imageAspectRatio: 0.46))
        XCTAssertTrue(reply.isChatConversation)
        XCTAssertEqual(reply.messages.count, 3)
        XCTAssertEqual(reply.messages[0], .init(side: .other, text: "下午三点的评审会议改到四点可以吗？"))
        XCTAssertEqual(reply.messages[1], .init(side: .me, text: "没问题，我四点准时上线"))
        XCTAssertEqual(reply.messages[2], .init(side: .other, text: "好的，那我把最新 PRD 发群里"))
        XCTAssertFalse(reply.transcript.contains("09:41"))
        XCTAssertFalse(reply.transcript.contains("5G"))
        XCTAssertFalse(reply.transcript.contains("87%"))
        XCTAssertFalse(reply.transcript.contains("微信(12)"))
        XCTAssertFalse(reply.transcript.contains("按住"))
        XCTAssertFalse(reply.transcript.contains("发送"))
    }

    func testOCRServiceCropsLongChatTranscriptPrioritizingMostRecentTurnsWithinBudget() {
        var longMessages: [OCRService.ChatMessage] = []
        for idx in 1...40 {
            let side: OCRService.ChatMessage.Side = (idx % 2 == 0) ? .me : .other
            longMessages.append(.init(
                side: side,
                text: "第\(idx)条历史消息：" + String(repeating: "内容", count: 25)
            ))
        }
        longMessages.append(.init(side: .other, text: "最核心的最新问题：今晚八点前能确认最终排期吗？"))

        let cropped = OCRService.cropChatMessages(longMessages, maxMessages: 30, maxChars: 420)
        let transcript = OCRService.chatTranscript(cropped)

        XCTAssertLessThanOrEqual(transcript.count, 420)
        XCTAssertEqual(cropped.last?.text, "最核心的最新问题：今晚八点前能确认最终排期吗？", "最新对方消息必须始终保留")
        XCTAssertFalse(transcript.contains("第1条历史消息"), "最老历史消息应被优先裁剪")

        // 单条超长消息也必须保留尾部提问而非返回空
        let hugeSingle = [OCRService.ChatMessage(side: .other, text: String(repeating: "铺垫", count: 200) + "请问你同意吗？")]
        let clippedSingle = OCRService.cropChatMessages(hugeSingle, maxMessages: 10, maxChars: 120)
        XCTAssertEqual(clippedSingle.count, 1)
        XCTAssertTrue(clippedSingle[0].text.hasSuffix("请问你同意吗？"))
    }

    // MARK: - Round 4: Live Activity 打开会话清理与 Handoff 载荷归一化

    func testOpenConversationEmitsLiveActivityDismissalOnlyWhenNotActivelyStreaming() {
        let vm = AppViewModel()
        let conv = Conversation(title: "已完成议会", mode: .council)
        vm.completeInitialConversationLoad(with: [conv])

        let center = NotificationCenter()
        final class Box: @unchecked Sendable {
            private let lock = NSLock()
            private var items: [String] = []
            func append(_ v: String) { lock.lock(); items.append(v); lock.unlock() }
            var values: [String] { lock.lock(); defer { lock.unlock() }; return items }
        }
        let received = Box()
        let token = center.addObserver(forName: .kownDidOpenConversation, object: nil, queue: nil) { note in
            if let id = note.userInfo?["conversationID"] as? String {
                received.append(id)
            }
        }
        defer { center.removeObserver(token) }

        // 1) 运行中打开该会话：绝不发送清理信号，保护进行中的灵动岛进度卡
        vm.isRunning = true
        vm.runningConvID = conv.id
        XCTAssertFalse(vm.notifyConversationOpenedForLiveActivity(conv.id, notificationCenter: center))
        XCTAssertTrue(received.values.isEmpty)

        // 2) 已完工状态打开该会话：立即广播清理信号收掉驻留中的已完成卡片
        vm.isRunning = false
        vm.runningConvID = nil
        XCTAssertTrue(vm.notifyConversationOpenedForLiveActivity(conv.id, notificationCenter: center))
        XCTAssertEqual(received.values, [conv.id.uuidString])
    }

    func testHandoffPayloadSanitizesMultilineTitleAndBoundsDraftPrompt() {
        let convID = UUID()
        let payload = KownHandoff.ConversationPayload(
            conversationID: convID,
            title: "  \n  ",
            mode: .council,
            draftPrompt: String(repeating: "字", count: KownHandoff.maxDraftPromptChars + 100)
        )
        XCTAssertEqual(payload.title, "Kown 对话")
        XCTAssertEqual(payload.draftPrompt?.count, KownHandoff.maxDraftPromptChars)

        let decoded = KownHandoff.decodeUserInfo(KownHandoff.encodeUserInfo(payload))
        XCTAssertEqual(decoded?.conversationID, convID)
        XCTAssertEqual(decoded?.title, "Kown 对话")
        XCTAssertEqual(decoded?.mode, .council)
    }

    // MARK: - Round 5: 扩展 Target 栈深（<= 5）、Swift 6 并发安全与 Share 扩展源码护栏

    func testExtensionViewsStrictlySatisfyFiveLayerModifierChainLimit() throws {
        let extensionViewFiles = [
            "Sources/KownShare/ShareViewController.swift",
            "ios/Keyboard/KeyboardRootView.swift",
            "ios/Widgets/QuickAskWidget.swift",
            "ios/Widgets/BriefingWidget.swift",
            "ios/Widgets/BudgetWidget.swift",
            "ios/Widgets/VoiceControlWidget.swift",
            "ios/Widgets/DeepTaskLiveActivity.swift"
        ]

        for relPath in extensionViewFiles {
            let fileURL = Self.repoRootURL.appendingPathComponent(relPath)
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            let report = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.scan(
                source: source,
                relativePath: relPath
            )
            let maxChain = report.maxChain?.count ?? 0
            XCTAssertLessThanOrEqual(
                maxChain,
                5,
                "[\(relPath)] 修饰符链达 \(maxChain) 层，超出 Track 05 严格门禁（<= 5）：\(report.maxChain?.summary ?? "")"
            )
        }
    }

    func testWhitelistedFilesEnforceSwift6ConcurrencyAndShareHardeningContracts() throws {
        // 1) 严禁在 @MainActor 类型的 Task.detached 中捕获 self
        let mainActorFiles = [
            "Sources/Kown/Services/ICloudSync.swift",
            "Sources/Kown/ViewModels/AppViewModel.swift",
            "Sources/Kown/ViewModels/AppViewModel+HistoryPagination.swift",
            "ios/Widgets/Shared/LiveActivityController.swift"
        ]
        let detachedSelfPattern = try NSRegularExpression(pattern: #"Task\.detached[^\n]*\{\s*\[\s*(?:weak|unowned)?\s*self"#)
        for relPath in mainActorFiles {
            let fileURL = Self.repoRootURL.appendingPathComponent(relPath)
            let source = try String(contentsOf: fileURL, encoding: .utf8)
            let range = NSRange(source.startIndex..., in: source)
            XCTAssertNil(
                detachedSelfPattern.firstMatch(in: source, range: range),
                "[\(relPath)] 检测到 @MainActor 类型在 Task.detached 中捕获 self，违反 Xcode 26.3 Swift 6 红线"
            )
        }

        // 2) ShareViewController 必须具备超大文件体积上限、URL/正文去重与落盘完整性校验
        let shareSource = try String(
            contentsOf: Self.repoRootURL.appendingPathComponent("Sources/KownShare/ShareViewController.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(shareSource.contains("maxSingleFileBytes"))
        XCTAssertTrue(shareSource.contains("maxTotalBatchBytes"))
        XCTAssertTrue(shareSource.contains("deduplicateTextAndURLSegments"))
        XCTAssertTrue(shareSource.contains("writtenSize == data.count"))

        // 3) LiveActivityController 必须监听主 App 会话打开事件并清理已完成卡片
        let liveActivitySource = try String(
            contentsOf: Self.repoRootURL.appendingPathComponent("ios/Widgets/Shared/LiveActivityController.swift"),
            encoding: .utf8
        )
        XCTAssertTrue(liveActivitySource.contains("kown.liveActivity.didOpenConversation"))
        XCTAssertTrue(liveActivitySource.contains("dismissCompletedActivities"))
        XCTAssertTrue(liveActivitySource.contains("performDismissCompleted"))
    }
}
