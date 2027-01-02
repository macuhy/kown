import CoreGraphics
import Foundation
import Observation
import XCTest
@testable import Kown

/// Neon 优化第 05 路回归与核心契约测试：
/// 1) `@Observable AppViewModel` 标量镜像同步与顶层壳订阅解耦；
/// 2) `InlineGlanceBuilder` 预编译正则 + 64 容量主线程 LRU 缓存命中/失效/驱逐；
/// 3) 外屏深链全路由（`kown://workspace`、7 种模式、冷启动缓冲重放、定位最新轮次）；
/// 4) `OCRService` 宽屏双栏检测、左栏过滤、右栏局部重归一化（对方/我）与单遍平铺回退；
/// 5) `ICloudSync` 单文件增量合并（严格跳过流式会话、拒绝陈旧覆盖）与 Handoff 异步延续槽。
@MainActor
final class NeonDuoOpt05PerfKeyboardEcosystemTests: XCTestCase {

    // MARK: - Helpers

    private final class ThreadSafeCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var storage = 0

        func increment() {
            lock.lock()
            defer { lock.unlock() }
            storage += 1
        }

        var value: Int {
            lock.lock()
            defer { lock.unlock() }
            return storage
        }
    }

    private func makeTempDir() throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-neon-opt05-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
        return dir
    }

    private func writeConversation(_ conv: Conversation, to dir: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(conv)
        try data.write(to: dir.appendingPathComponent("\(conv.id.uuidString).json"))
    }

    private func makeProvider(name: String, model: String) -> ProviderConfig {
        ProviderConfig(displayName: name, kind: .openAICompatible, baseURL: "https://api.example.com/v1", model: model)
    }

    private func makeGlanceTurn(
        prompt: String = "隔夜饭还能吃吗？",
        answerA: String = "可以吃，只要及时冷藏并彻底加热。",
        answerB: String = "不建议吃，容易滋生细菌导致腹泻。",
        chairSummary: String? = nil,
        consensusAnalysis: ConsensusAnalysis? = nil
    ) -> Turn {
        let pA = makeProvider(name: "Model A", model: "gpt-4o")
        let pB = makeProvider(name: "Model B", model: "claude-sonnet")
        let kA = pA.id.uuidString
        let kB = pB.id.uuidString
        return Turn(
            prompt: prompt,
            systemPrompt: "",
            responses: [kA: answerA, kB: answerB],
            chairProviderID: chairSummary != nil ? kA : nil,
            chairSummary: chairSummary,
            providerSnapshot: [kA: pA, kB: pB],
            panelOrder: [kA, kB],
            consensusAnalysis: consensusAnalysis
        )
    }

    // MARK: - 1. @Observable 标量镜像与订阅解耦

    func testActiveConversationScalarMirrorsSyncAcrossLifecycleMutations() {
        let vm = AppViewModel()
        vm.newConversation(mode: .debate)
        let firstID = vm.selectedConversationID
        XCTAssertEqual(vm.activeConversationMode, .debate)
        XCTAssertEqual(vm.currentMode, .debate)
        XCTAssertFalse(vm.activeConversationHasTurns)

        // 切换空会话模式：标量镜像同步更新
        _ = vm.switchMode(to: .tournament)
        XCTAssertEqual(vm.activeConversationMode, .tournament)
        XCTAssertEqual(vm.currentMode, .tournament)

        // 重命名会话：标题镜像同步更新
        if let id = firstID {
            vm.renameConversation(id, title: "架构评审议题")
            XCTAssertEqual(vm.activeConversationTitle, "架构评审议题")
        }

        // 新建另一模式会话再切回
        vm.newConversation(mode: .compare)
        XCTAssertEqual(vm.activeConversationMode, .compare)
        XCTAssertEqual(vm.activeConversationTitle, "New Conversation")

        if let id = firstID {
            vm.selectConversation(id)
            XCTAssertEqual(vm.activeConversationMode, .tournament)
            XCTAssertEqual(vm.activeConversationTitle, "架构评审议题")
        }

        // 直接替换 conversations 并添加轮次：hasTurns 标量同步
        if let id = firstID, let idx = vm.conversations.firstIndex(where: { $0.id == id }) {
            vm.conversations[idx].turns.append(makeGlanceTurn())
            XCTAssertTrue(vm.activeConversationHasTurns)
        }
    }

    func testObservableDecouplingCurrentModeIgnoresUnrelatedConversationMutations() {
        let vm = AppViewModel()
        vm.newConversation(mode: .council)
        guard let selectedID = vm.selectedConversationID else {
            return XCTFail("Expected selectedConversationID")
        }

        let modeChangedCount = ThreadSafeCounter()
        withObservationTracking {
            _ = vm.currentMode
        } onChange: {
            modeChangedCount.increment()
        }

        // 往另一个会话写入、或往当前会话追加轮次/改标题，不应唤醒仅观察 currentMode 的顶层壳视图
        let unrelated = Conversation(title: "后台会话", mode: .direct)
        vm.conversations.append(unrelated)
        if let idx = vm.conversations.firstIndex(where: { $0.id == selectedID }) {
            vm.conversations[idx].title = "仅改标题不改模式"
            vm.conversations[idx].turns.append(makeGlanceTurn())
        }
        XCTAssertEqual(modeChangedCount.value, 0, "读取 currentMode 不应隐式订阅 conversations 数组整体变更")

        // 真正切换模式时，必须精准触发一次通知
        vm.newConversation(mode: .debate)
        XCTAssertEqual(modeChangedCount.value, 1)
    }

    func testObservableDecouplingActiveTitleOnlyFiresWhenSelectedTitleChanges() {
        let vm = AppViewModel()
        vm.newConversation(mode: .direct)
        guard let selectedID = vm.selectedConversationID else {
            return XCTFail("Expected selectedConversationID")
        }

        let titleChangedCount = ThreadSafeCounter()
        withObservationTracking {
            _ = vm.activeConversationTitle
        } onChange: {
            titleChangedCount.increment()
        }

        // 改其他会话或给当前会话加轮次，不触发标题变更通知
        vm.conversations.append(Conversation(title: "其他会话", mode: .council))
        if let idx = vm.conversations.firstIndex(where: { $0.id == selectedID }) {
            vm.conversations[idx].turns.append(makeGlanceTurn())
        }
        XCTAssertEqual(titleChangedCount.value, 0)

        // 重命名当前会话时立即触发
        vm.renameConversation(selectedID, title: "新的标题")
        XCTAssertEqual(titleChangedCount.value, 1)
        XCTAssertEqual(vm.activeConversationTitle, "新的标题")
    }

    // MARK: - 2. InlineGlanceBuilder 预编译正则与 64 容量 LRU 缓存

    func testInlineGlanceBuilderCachedHitsAndInvalidatesOnResponseMutation() throws {
        InlineGlanceBuilder.clearCache()
        var turn = makeGlanceTurn()

        let first = try XCTUnwrap(InlineGlanceBuilder.buildCached(turn: turn))
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.misses, 1)
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.hits, 0)

        // 相同 Turn 二次构建直接命中缓存
        let second = try XCTUnwrap(InlineGlanceBuilder.buildCached(turn: turn))
        XCTAssertEqual(first, second)
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.hits, 1)
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.misses, 1)

        // 修改其中一个模型回复（即使保持完全相同字符长度），缓存必须立即失效重算
        let firstKey = turn.panelOrder[0]
        turn.responses[firstKey] = "绝对不能吃，风险非常高请直接丢弃。"
        let updated = try XCTUnwrap(InlineGlanceBuilder.buildCached(turn: turn))
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.misses, 2)
        XCTAssertNotEqual(updated.cells[0].polarity, first.cells[0].polarity)
    }

    func testInlineGlanceBuilderCachedInvalidatesOnChairSummaryAndConsensusAnalysis() throws {
        InlineGlanceBuilder.clearCache()
        var turn = makeGlanceTurn(
            prompt: "请总结一下 Swift 6 并发迁移方案",
            answerA: "第一步先开启严格并发检查，然后逐步补齐 Sendable 标注。",
            answerB: "建议按模块拆分迁移，优先隔离 UI 状态到 MainActor。"
        )

        let baseline = try XCTUnwrap(InlineGlanceBuilder.buildCached(turn: turn))
        XCTAssertNil(baseline.synthesisBadgeLabel)

        // 补入主席综合后，缓存失效并立刻显示「含主席综合」
        turn.chairProviderID = turn.panelOrder[0]
        turn.chairSummary = "综合两家建议：分模块开启严格并发并隔离 MainActor。"
        let withChair = try XCTUnwrap(InlineGlanceBuilder.buildCached(turn: turn))
        XCTAssertEqual(withChair.synthesisBadgeLabel, "含主席综合")
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.misses, 2)

        // 补入共识分析后，缓存再次失效并更新主题摘要
        turn.consensusAnalysis = ConsensusAnalysis(
            agreements: ["分阶段开启严格并发并隔离 MainActor"],
            disagreements: [],
            agreementScore: 92
        )
        let withConsensus = try XCTUnwrap(InlineGlanceBuilder.buildCached(turn: turn))
        XCTAssertTrue(withConsensus.divergenceTopic.contains("分阶段开启严格并发"))
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.misses, 3)
    }

    func testInlineGlanceBuilderCachedEnforces64CapacityLRU() {
        InlineGlanceBuilder.clearCache()
        var turns: [Turn] = []
        for idx in 0..<65 {
            turns.append(makeGlanceTurn(prompt: "第 \(idx) 个问题能不能行？"))
        }

        for idx in 0..<64 {
            _ = InlineGlanceBuilder.buildCached(turn: turns[idx])
        }
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.count, 64)
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.misses, 64)

        // 触发 turns[0] 命中，将其刷新到 LRU 最新端，此时 turns[1] 变为最老条目
        _ = InlineGlanceBuilder.buildCached(turn: turns[0])
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.hits, 1)

        // 插入第 65 个条目，应驱逐 turns[1] 并保持容量上限为 64
        _ = InlineGlanceBuilder.buildCached(turn: turns[64])
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.count, 64)
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.misses, 65)

        // turns[0] 仍在缓存中（命中），turns[1] 已被驱逐（未命中）
        _ = InlineGlanceBuilder.buildCached(turn: turns[0])
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.hits, 2)
        _ = InlineGlanceBuilder.buildCached(turn: turns[1])
        XCTAssertEqual(InlineGlanceBuilder.cacheStats.misses, 66)
    }

    func testInlineGlanceBuilderPrecompiledRegexesStripThinkFencesLinksAndCitations() throws {
        InlineGlanceBuilder.clearCache()
        let richAnswerA = """
        <think>内部思考：千万不要说不能</think>
        ```swift
        let shouldReject = true
        ```
        可以吃，详见 [食品安全指南](https://example.com/guide)[1][2]，冷藏不超过 24 小时。
        """
        let richAnswerB = """
        <thinking>推理过程</thinking>
        不建议吃，参考 [健康百科](https://example.com/health)[3]。
        ```python
        print("unclosed fence
        """
        let turn = makeGlanceTurn(answerA: richAnswerA, answerB: richAnswerB)
        let glance = try XCTUnwrap(InlineGlanceBuilder.buildCached(turn: turn))

        XCTAssertTrue(glance.hasDisagreement)
        XCTAssertFalse(glance.cells[0].rationale.contains("<think>"))
        XCTAssertFalse(glance.cells[0].rationale.contains("https://"))
        XCTAssertFalse(glance.cells[0].rationale.contains("[1]"))
        XCTAssertEqual(glance.cells[0].polarity, .affirmative)
        XCTAssertEqual(glance.cells[1].polarity, .negative)
    }

    // MARK: - 3. 外屏深链闭环与冷启动缓冲

    func testHandleDeepLinkWorkspaceTriggersOverlayDismissAndWorkspaceHubRequest() {
        let vm = AppViewModel()
        let beforeDismiss = vm.dismissAllOverlaysRequest
        let beforeWorkspace = vm.openWorkspaceHubRequest

        vm.handleDeepLink(URL(string: "kown://workspace")!)

        XCTAssertEqual(vm.dismissAllOverlaysRequest, beforeDismiss + 1)
        XCTAssertEqual(vm.openWorkspaceHubRequest, beforeWorkspace + 1)
    }

    func testHandleDeepLinkSupportsAllSevenConversationModes() {
        let vm = AppViewModel()
        let cases: [(String, ConversationMode)] = [
            ("direct", .direct),
            ("compare", .compare),
            ("council", .council),
            ("debate", .debate),
            ("tournament", .tournament),
            ("arena", .tournament),
            ("structured", .structured),
            ("translate", .translate)
        ]

        for (queryMode, expected) in cases {
            let url = URL(string: "kown://new?mode=\(queryMode)")!
            vm.handleDeepLink(url)
            XCTAssertEqual(vm.currentMode, expected, "深链 mode=\(queryMode) 应切换到 \(expected)")
            XCTAssertEqual(vm.activeConversationMode, expected)
        }
    }

    func testHandleDeepLinkOpenColdStartQueuesAndReplaysOnInitialLoad() {
        let vm = AppViewModel()
        let turn1 = makeGlanceTurn(prompt: "第一轮")
        let turn2 = makeGlanceTurn(prompt: "最新结论轮次")
        let conv = Conversation(title: "冷启动目标议会", mode: .council, turns: [turn1, turn2])
        let url = URL(string: "kown://open?id=\(conv.id.uuidString)")!

        // 模拟冷启动尚未加载完磁盘会话时到达的灵动岛深链
        XCTAssertFalse(vm.hasCompletedInitialConversationLoad)
        let scrollBefore = vm.pendingScrollToBottomRequest
        vm.handleDeepLink(url)
        XCTAssertEqual(vm.pendingDeepLinkURL, url, "冷启动未加载完成前应缓冲深链而非静默丢弃")
        XCTAssertNotEqual(vm.selectedConversationID, conv.id)

        // 异步加载完成并入内存后，自动重放深链并定位到最新轮次
        vm.completeInitialConversationLoad(with: [conv])
        XCTAssertTrue(vm.hasCompletedInitialConversationLoad)
        XCTAssertNil(vm.pendingDeepLinkURL)
        XCTAssertEqual(vm.selectedConversationID, conv.id)
        XCTAssertEqual(vm.pendingScrollTurnID, turn2.id)
        XCTAssertGreaterThan(vm.pendingScrollToBottomRequest, scrollBefore)
        XCTAssertEqual(vm.activeConversationTitle, "冷启动目标议会")
    }

    func testHandleDeepLinkOpenRunningConversationRequestsScrollToBottom() {
        let vm = AppViewModel()
        let conv = Conversation(title: "直播中的辩论", mode: .debate)
        vm.completeInitialConversationLoad(with: [conv])
        vm.isRunning = true
        vm.runningConvID = conv.id

        let scrollBefore = vm.pendingScrollToBottomRequest
        let dismissBefore = vm.dismissAllOverlaysRequest
        vm.handleDeepLink(URL(string: "kown://open?id=\(conv.id.uuidString)")!)

        XCTAssertEqual(vm.selectedConversationID, conv.id)
        XCTAssertEqual(vm.dismissAllOverlaysRequest, dismissBefore + 1)
        XCTAssertEqual(vm.pendingScrollToBottomRequest, scrollBefore + 1)
    }

    func testOpenConversationByIDLoadsFromDiskAndScrollsToLatestTurnWhenRequested() throws {
        let dir = try makeTempDir()
        let turn1 = makeGlanceTurn(prompt: "旧轮")
        let turn2 = makeGlanceTurn(prompt: "最后一轮")
        let archived = Conversation(title: "磁盘归档会话", mode: .compare, turns: [turn1, turn2])
        try writeConversation(archived, to: dir)

        let vm = AppViewModel()
        let opened = vm.openConversationByID(archived.id, scrollToLatestWhenUnspecified: true, from: dir)

        XCTAssertTrue(opened)
        XCTAssertEqual(vm.selectedConversationID, archived.id)
        XCTAssertEqual(vm.pendingScrollTurnID, turn2.id)
        XCTAssertEqual(vm.activeConversationMode, .compare)
    }

    // MARK: - 4. OCRService 双栏分屏分割与单遍截屏回复

    func testOCRServiceDetectsDualPaneDividerAndRenormalizesRightPaneChat() throws {
        // 模拟 iPhone Duo 7.6" 内屏横屏（951×669，宽高比 ≈ 1.42）微信/飞书双栏聊天截图：
        // 左栏联系人列表 x ∈ [0.03, 0.30]；中央空白槽 x ∈ [0.31, 0.39]；右栏当前对话窗 x ∈ [0.40, 0.96]。
        // 特别验证：右栏内「对方气泡」x ∈ [0.42, 0.68] 在全局坐标下 leftGap(0.42) > rightGap(0.32)，
        // 旧逻辑会反向误判为「我:」；局部重归一化后必须正确判为「对方:」且过滤掉左侧无关联系人！
        let boxes: [OCRService.TextBox] = [
            // 左侧联系人列表（必须被过滤）
            .init(text: "张三 · 明天开会", box: CGRect(x: 0.04, y: 0.82, width: 0.24, height: 0.04)),
            .init(text: "产品讨论群", box: CGRect(x: 0.04, y: 0.68, width: 0.22, height: 0.04)),
            .init(text: "财务审批提醒", box: CGRect(x: 0.04, y: 0.54, width: 0.25, height: 0.04)),
            .init(text: "李四 · 收到谢谢", box: CGRect(x: 0.04, y: 0.40, width: 0.23, height: 0.04)),
            // 右侧主聊天窗口
            // 右栏内居中时间戳（重归一化后居中，必须被跳过）
            .init(text: "昨天 14:32", box: CGRect(x: 0.62, y: 0.86, width: 0.12, height: 0.03)),
            // 对方气泡（右栏靠左，全局坐标 x=0.42...0.68）
            .init(text: "今晚七点一起吃晚饭吗？", box: CGRect(x: 0.42, y: 0.72, width: 0.26, height: 0.045)),
            // 我的气泡（右栏靠右，全局坐标 x=0.72...0.95）
            .init(text: "好呀，老地方见", box: CGRect(x: 0.72, y: 0.58, width: 0.23, height: 0.045)),
            // 对方最新追问（右栏靠左）
            .init(text: "我顺便把合同带给你", box: CGRect(x: 0.42, y: 0.44, width: 0.25, height: 0.045))
        ]

        let duoInnerLandscapeRatio = 951.0 / 669.0
        let splitX = try XCTUnwrap(
            OCRService.detectSplitPaneDivider(boxes: boxes, imageAspectRatio: duoInnerLandscapeRatio)
        )
        XCTAssertGreaterThanOrEqual(splitX, 0.30)
        XCTAssertLessThanOrEqual(splitX, 0.40)

        let reply = try XCTUnwrap(
            OCRService.buildScreenshotReply(from: boxes, imageAspectRatio: duoInnerLandscapeRatio)
        )
        XCTAssertTrue(reply.isChatConversation)
        XCTAssertTrue(reply.usedSplitPaneFocus)
        XCTAssertEqual(reply.messages.count, 3)
        XCTAssertEqual(reply.messages[0], .init(side: .other, text: "今晚七点一起吃晚饭吗？"))
        XCTAssertEqual(reply.messages[1], .init(side: .me, text: "好呀，老地方见"))
        XCTAssertEqual(reply.messages[2], .init(side: .other, text: "我顺便把合同带给你"))
        XCTAssertFalse(reply.transcript.contains("张三"))
        XCTAssertFalse(reply.transcript.contains("产品讨论群"))
        XCTAssertFalse(reply.transcript.contains("14:32"))
    }

    func testOCRServicePortraitSingleColumnSkipsSplitPaneDetection() throws {
        let boxes: [OCRService.TextBox] = [
            .init(text: "方案确认了吗", box: CGRect(x: 0.08, y: 0.78, width: 0.40, height: 0.04)),
            .init(text: "已经发你邮箱", box: CGRect(x: 0.52, y: 0.62, width: 0.40, height: 0.04)),
            .init(text: "10:20", box: CGRect(x: 0.44, y: 0.50, width: 0.12, height: 0.03)),
            .init(text: "收到，下午评审", box: CGRect(x: 0.08, y: 0.38, width: 0.42, height: 0.04))
        ]
        let outerPortraitRatio = 466.0 / 678.0
        XCTAssertNil(OCRService.detectSplitPaneDivider(boxes: boxes, imageAspectRatio: outerPortraitRatio))

        let reply = try XCTUnwrap(
            OCRService.buildScreenshotReply(from: boxes, imageAspectRatio: outerPortraitRatio)
        )
        XCTAssertTrue(reply.isChatConversation)
        XCTAssertFalse(reply.usedSplitPaneFocus)
        XCTAssertEqual(reply.messages.map(\.side), [.other, .me, .other])
    }

    func testOCRServiceBuildScreenshotReplyFallsBackToPlainTextInSinglePass() throws {
        // 非聊天界面（例如文章段落全部居中铺宽）：一次识别无 .other 气泡时直接用同一批文本框拼出平铺文本
        let boxes: [OCRService.TextBox] = [
            .init(text: "第一段标题", box: CGRect(x: 0.10, y: 0.80, width: 0.80, height: 0.05)),
            .init(text: "第二段正文内容", box: CGRect(x: 0.10, y: 0.65, width: 0.80, height: 0.05)),
            .init(text: "第三段结论", box: CGRect(x: 0.10, y: 0.50, width: 0.80, height: 0.05))
        ]
        let reply = try XCTUnwrap(
            OCRService.buildScreenshotReply(from: boxes, imageAspectRatio: 0.68)
        )
        XCTAssertFalse(reply.isChatConversation)
        XCTAssertTrue(reply.messages.isEmpty)
        XCTAssertEqual(reply.transcript, "第一段标题\n第二段正文内容\n第三段结论")
    }

    // MARK: - 5. ICloudSync 增量合并与 Handoff 异步延续槽

    func testICloudIncrementalMergeUpdatesRemoteAndSkipsStreamingConversation() async throws {
        let dir = try makeTempDir()
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        let t1 = t0.addingTimeInterval(120)

        let streamingConv = Conversation(title: "正在流式输出的本地版本", mode: .council, createdAt: t0, updatedAt: t0)
        let idleConv = Conversation(title: "旧标题", mode: .direct, createdAt: t0, updatedAt: t0)

        // 磁盘上两个会话都更新到了 t1
        var streamingDisk = streamingConv
        streamingDisk.title = "云端覆盖版本（绝不能覆盖流式会话）"
        streamingDisk.updatedAt = t1
        var idleDisk = idleConv
        idleDisk.title = "来自 Mac 的最新标题"
        idleDisk.updatedAt = t1
        idleDisk.turns.append(makeGlanceTurn(prompt: "Mac 上新增的一轮"))

        try writeConversation(streamingDisk, to: dir)
        try writeConversation(idleDisk, to: dir)

        let vm = AppViewModel()
        vm.completeInitialConversationLoad(with: [streamingConv, idleConv])
        vm.isRunning = true
        vm.runningConvID = streamingConv.id

        let summary = ICloudChangeSummary(
            changedConversationIDs: [streamingConv.id, idleConv.id],
            configChanged: false,
            knowledgeChanged: false,
            memoriesChanged: false,
            pendingDownloadCount: 0,
            detectedAt: t1
        )
        let merged = await vm.mergeRemoteICloudChanges(summary, from: dir)

        XCTAssertEqual(merged, 1, "只应合并非流式会话，正在流式输出的会话必须跳过")
        XCTAssertEqual(
            vm.conversations.first(where: { $0.id == streamingConv.id })?.title,
            "正在流式输出的本地版本"
        )
        let updatedIdle = try XCTUnwrap(vm.conversations.first(where: { $0.id == idleConv.id }))
        XCTAssertEqual(updatedIdle.title, "来自 Mac 的最新标题")
        XCTAssertEqual(updatedIdle.turns.count, 1)
    }

    func testICloudIncrementalMergeRejectsStaleDiskSnapshotAndInsertsNewRemoteConversation() async throws {
        let dir = try makeTempDir()
        let older = Date(timeIntervalSince1970: 1_700_000_000)
        let newer = older.addingTimeInterval(300)

        let localNewer = Conversation(title: "本地更新版本", mode: .direct, createdAt: older, updatedAt: newer)
        var diskStale = localNewer
        diskStale.title = "磁盘陈旧版本"
        diskStale.updatedAt = older

        let brandNewRemote = Conversation(title: "Mac 新建会话", mode: .council, createdAt: newer, updatedAt: newer.addingTimeInterval(60))

        try writeConversation(diskStale, to: dir)
        try writeConversation(brandNewRemote, to: dir)

        let vm = AppViewModel()
        vm.completeInitialConversationLoad(with: [localNewer])

        let summary = ICloudChangeSummary(
            changedConversationIDs: [localNewer.id, brandNewRemote.id],
            configChanged: false,
            knowledgeChanged: false,
            memoriesChanged: false,
            pendingDownloadCount: 0,
            detectedAt: newer
        )
        let merged = await vm.mergeRemoteICloudChanges(summary, from: dir)

        XCTAssertEqual(merged, 1)
        XCTAssertEqual(vm.conversations.first?.id, brandNewRemote.id, "新增远端会话应按 updatedAt 倒序排在最前")
        XCTAssertEqual(
            vm.conversations.first(where: { $0.id == localNewer.id })?.title,
            "本地更新版本",
            "陈旧磁盘快照不应覆盖更新的内存会话"
        )
    }

    func testICloudForegroundRefreshGuardSkipsWhenRunning() {
        let vm = AppViewModel()
        vm.isRunning = true
        XCTAssertFalse(
            vm.shouldRefreshICloudOnForeground(now: Date(), hasPendingPlaceholders: true),
            "流式运行期间切回前台绝不触发全量 iCloud 重载"
        )
    }

    func testHandoffPendingPayloadContinuesAutomaticallyAfterRemoteSyncArrives() async throws {
        let dir = try makeTempDir()
        let targetTurn = makeGlanceTurn(prompt: "Mac 接力问题")
        let remoteConv = Conversation(title: "来自 Mac 的 Handoff 会话", mode: .council, turns: [targetTurn])
        let payload = KownHandoff.ConversationPayload(
            conversation: remoteConv,
            draftPrompt: "继续在 Duo 上追问这一步"
        )

        let vm = AppViewModel()
        vm.completeInitialConversationLoad(with: [])

        // 1) 接力到达时云端文件尚未落地：暂存到 pendingHandoffPayload，同时恢复草稿
        let immediateOpened = vm.handleHandoff(payload)
        XCTAssertFalse(immediateOpened)
        XCTAssertEqual(vm.pendingHandoffPayload, payload)
        XCTAssertEqual(vm.prompt, "继续在 Duo 上追问这一步")

        // 2) 云端文件下载落地后触发增量合并：自动消费 pendingHandoffPayload 并打开目标会话定位轮次
        try writeConversation(remoteConv, to: dir)
        let summary = ICloudChangeSummary(
            changedConversationIDs: [remoteConv.id],
            configChanged: false,
            knowledgeChanged: false,
            memoriesChanged: false,
            pendingDownloadCount: 0,
            detectedAt: Date()
        )
        _ = await vm.mergeRemoteICloudChanges(summary, from: dir)

        XCTAssertNil(vm.pendingHandoffPayload)
        XCTAssertEqual(vm.selectedConversationID, remoteConv.id)
        XCTAssertEqual(vm.pendingScrollTurnID, targetTurn.id)
        XCTAssertEqual(vm.activeConversationMode, .council)
        XCTAssertEqual(vm.activeConversationTitle, "来自 Mac 的 Handoff 会话")
    }
}
