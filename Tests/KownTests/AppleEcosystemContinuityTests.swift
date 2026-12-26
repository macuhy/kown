import Foundation
import XCTest
@testable import Kown

final class AppleEcosystemContinuityTests: XCTestCase {

    // MARK: - 1. AES-GCM 跨设备加密同步密钥与 60 秒过期校验

    func testDevicePairingRoundTripAndExpiry() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let openAIID = UUID()
        let claudeID = UUID()
        let keys = [
            openAIID.uuidString: "sk-openai-test-123456",
            claudeID.uuidString: "sk-ant-test-abcdef"
        ]
        let labels = [
            openAIID.uuidString: "OpenAI GPT-4o",
            claudeID.uuidString: "Anthropic Claude"
        ]

        let bundle = try DevicePairingSyncService.createPairingBundle(
            keys: keys,
            labels: labels,
            deviceName: "MacBook Pro",
            ttl: 60,
            now: now
        )
        XCTAssertTrue(bundle.pairingString.hasPrefix(DevicePairingSyncService.schemePrefix))
        XCTAssertEqual(bundle.keyCount, 2)
        XCTAssertFalse(bundle.requiresPasscode)
        XCTAssertFalse(bundle.isExpired(at: now.addingTimeInterval(59)))
        XCTAssertTrue(bundle.isExpired(at: now.addingTimeInterval(61)))

        // 有效期内解密成功
        let decoded = try DevicePairingSyncService.decryptPairingString(
            bundle.pairingString,
            now: now.addingTimeInterval(45)
        )
        XCTAssertEqual(decoded.keys, keys)
        XCTAssertEqual(decoded.labels, labels)
        XCTAssertEqual(decoded.deviceName, "MacBook Pro")

        // 超过 60 秒后强制拒绝
        XCTAssertThrowsError(
            try DevicePairingSyncService.decryptPairingString(
                bundle.pairingString,
                now: now.addingTimeInterval(61)
            )
        ) { error in
            guard case DevicePairingSyncService.PairingError.expired = error else {
                XCTFail("Expected .expired, got \(error)")
                return
            }
        }

        // 二维码生成可用
        #if canImport(CoreImage) && canImport(CoreGraphics)
        XCTAssertNotNil(DevicePairingSyncService.makeQRCodeImage(from: bundle.pairingString))
        #endif
    }

    func testDevicePairingWithPasscodeAndTamperDetection() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_100)
        let keyID = UUID()
        let pin = "246810"

        let bundle = try DevicePairingSyncService.createPairingBundle(
            keys: [keyID.uuidString: "sk-secret-value"],
            labels: [keyID.uuidString: "DeepSeek"],
            deviceName: "iPhone 17",
            passcode: pin,
            ttl: 60,
            now: now
        )
        XCTAssertTrue(bundle.requiresPasscode)
        XCTAssertTrue(DevicePairingSyncService.requiresPasscode(for: bundle.pairingString))

        // 缺口令
        XCTAssertThrowsError(
            try DevicePairingSyncService.decryptPairingString(bundle.pairingString, passcode: nil, now: now)
        ) { error in
            XCTAssertEqual(error as? DevicePairingSyncService.PairingError, .passcodeRequired)
        }

        // 错口令
        XCTAssertThrowsError(
            try DevicePairingSyncService.decryptPairingString(bundle.pairingString, passcode: "999999", now: now)
        ) { error in
            XCTAssertEqual(error as? DevicePairingSyncService.PairingError, .decryptionFailed)
        }

        // 正确口令解密成功
        let payload = try DevicePairingSyncService.decryptPairingString(
            bundle.pairingString,
            passcode: pin,
            now: now.addingTimeInterval(10)
        )
        XCTAssertEqual(payload.keys[keyID.uuidString], "sk-secret-value")

        // 篡改密文字符 → GCM 认证失败或格式非法
        var chars = Array(bundle.pairingString)
        let targetIdx = chars.count - 3
        chars[targetIdx] = chars[targetIdx] == "A" ? "B" : "A"
        let tampered = String(chars)
        XCTAssertThrowsError(
            try DevicePairingSyncService.decryptPairingString(tampered, passcode: pin, now: now)
        )
    }

    @MainActor
    func testDevicePairingImportRespectsOverwritePolicy() throws {
        let backend = InMemorySecretBackend()
        let restore = KeychainStore.useBackendForTesting(backend, legacyStoreURLProvider: { nil })
        defer { restore() }

        let existingID = UUID()
        let newID = UUID()
        try KeychainStore.save(id: existingID, apiKey: "old-key")

        let payload = DevicePairingSyncService.PairingPayload(
            createdAt: Date(),
            expiresAt: Date().addingTimeInterval(60),
            deviceName: "Mac Studio",
            keys: [
                existingID.uuidString: "new-key",
                newID.uuidString: "brand-new-key"
            ],
            labels: [
                existingID.uuidString: "OpenAI",
                newID.uuidString: "Gemini"
            ]
        )

        // 不覆盖模式：仅写入缺失项
        let mergeReport = try DevicePairingSyncService.importPayload(payload, overwriteExisting: false)
        XCTAssertEqual(mergeReport.importedCount, 1)
        XCTAssertEqual(mergeReport.skippedCount, 1)
        XCTAssertEqual(try KeychainStore.load(id: existingID), "old-key")
        XCTAssertEqual(try KeychainStore.load(id: newID), "brand-new-key")

        // 覆盖模式：全部更新
        let overwriteReport = try DevicePairingSyncService.importPayload(payload, overwriteExisting: true)
        XCTAssertEqual(overwriteReport.importedCount, 2)
        XCTAssertEqual(overwriteReport.skippedCount, 0)
        XCTAssertEqual(try KeychainStore.load(id: existingID), "new-key")
    }

    // MARK: - 2. Handoff Payload 编解码

    func testHandoffPayloadEncodeDecodeAndActivityValidation() {
        let convID = UUID()
        let turnID = UUID()
        let longDraft = String(repeating: "接", count: KownHandoff.maxDraftPromptChars + 250)
        let payload = KownHandoff.ConversationPayload(
            conversationID: convID,
            title: "季度架构评审",
            mode: .council,
            draftPrompt: longDraft,
            lastTurnID: turnID,
            updatedAt: Date(timeIntervalSince1970: 1_800_000_500)
        )

        XCTAssertEqual(payload.draftPrompt?.count, KownHandoff.maxDraftPromptChars)
        XCTAssertEqual(payload.mode, .council)

        let activity = KownHandoff.makeUserActivity(for: payload)
        XCTAssertEqual(activity.activityType, "com.xiaobo.kown.conversation")
        XCTAssertTrue(activity.isEligibleForHandoff)
        XCTAssertEqual(activity.targetContentIdentifier, convID.uuidString)

        let extracted = KownHandoff.extractPayload(from: activity)
        XCTAssertEqual(extracted, payload)

        // 不匹配的 activityType 必须返回 nil
        let unrelated = NSUserActivity(activityType: "com.example.other")
        unrelated.userInfo = activity.userInfo
        XCTAssertNil(KownHandoff.extractPayload(from: unrelated))

        // 仅含原始字段的回退解码（无 JSON blob）
        let primitiveInfo: [AnyHashable: Any] = [
            "conversationID": convID.uuidString,
            "title": "回退会话",
            "mode": ConversationMode.debate.rawValue,
            "draftPrompt": "继续讨论第二点"
        ]
        let fallback = KownHandoff.decodeUserInfo(primitiveInfo)
        XCTAssertEqual(fallback?.conversationID, convID)
        XCTAssertEqual(fallback?.title, "回退会话")
        XCTAssertEqual(fallback?.mode, .debate)
        XCTAssertEqual(fallback?.draftPrompt, "继续讨论第二点")
    }

    // MARK: - 3. iCloud NSMetadataQuery 增量变更分类

    func testICloudChangeSummaryClassificationExcludesSecrets() {
        let convA = UUID()
        let convB = UUID()
        let paths = [
            "/Users/demo/Library/Mobile Documents/iCloud~com~xiaobo~kown/Documents/.kown/conversations/\(convA.uuidString).json",
            "/Users/demo/Library/Mobile Documents/iCloud~com~xiaobo~kown/Documents/.kown/conversations/\(convB.uuidString) 2.json",
            "/Users/demo/Library/Mobile Documents/iCloud~com~xiaobo~kown/Documents/.kown/config.json",
            "/Users/demo/Library/Mobile Documents/iCloud~com~xiaobo~kown/Documents/.kown/knowledge/folders.json",
            "/Users/demo/Library/Mobile Documents/iCloud~com~xiaobo~kown/Documents/.kown/memories.json",
            "/Users/demo/Library/Mobile Documents/iCloud~com~xiaobo~kown/Documents/.kown/apikeys.json"
        ]

        let summary = ICloudChangeSummary.classify(paths: paths, pendingDownloadCount: 2)
        XCTAssertEqual(summary.changedConversationIDs, [convA, convB])
        XCTAssertTrue(summary.configChanged)
        XCTAssertTrue(summary.knowledgeChanged)
        XCTAssertTrue(summary.memoriesChanged)
        XCTAssertEqual(summary.pendingDownloadCount, 2)
        XCTAssertTrue(summary.hasAnyChange)

        // 仅含敏感密钥文件时不应触发任何同步变更
        let secretOnly = ICloudChangeSummary.classify(paths: [
            "/tmp/iCloud/Documents/.kown/apikeys.json"
        ])
        XCTAssertFalse(secretOnly.hasAnyChange)
    }

    // MARK: - 4. AI 键盘自定义技能桥接快照序列化

    func testKeyboardSkillBridgeSnapshotSerializationAndFiltering() throws {
        let preset = Skill(
            name: "内置提醒",
            summary: "预设技能",
            instructions: "创建提醒",
            enabled: true,
            isPreset: true
        )
        let disabledCustom = Skill(
            name: "停用技能",
            summary: "不该同步",
            instructions: "忽略我",
            enabled: false,
            isPreset: false
        )
        let activeCustom = Skill(
            name: "英文邮件润色",
            summary: "把草稿改成简洁商务英文邮件",
            instructions: String(repeating: "请保持礼貌且结构清晰。", count: 160),
            keywords: ["邮件", "mail"],
            enabled: true,
            isPreset: false
        )

        let snapshots = KeyboardSkillBridgeCodec.makeSnapshots(from: [preset, disabledCustom, activeCustom])
        XCTAssertEqual(snapshots.count, 1)
        XCTAssertEqual(snapshots[0].id, activeCustom.id)
        XCTAssertEqual(snapshots[0].name, "英文邮件润色")
        XCTAssertEqual(snapshots[0].icon, "envelope")
        XCTAssertLessThanOrEqual(snapshots[0].instructions.count, KeyboardSkillBridgeCodec.maxInstructionsChars)

        let encoded = try KeyboardSkillBridgeCodec.encode(snapshots)
        let decoded = try KeyboardSkillBridgeCodec.decode(encoded)
        XCTAssertEqual(decoded, snapshots)

        // 验证写入/读取/清空 UserDefaults suite
        let suiteName = "kown.test.keyboard.skills.\(UUID().uuidString)"
        let ud = UserDefaults(suiteName: suiteName)
        defer { ud?.removePersistentDomain(forName: suiteName) }

        let count = KeyboardSkillBridgeCodec.sync([preset, disabledCustom, activeCustom], to: ud)
        XCTAssertEqual(count, 1)
        XCTAssertEqual(KeyboardSkillBridgeCodec.load(from: ud), snapshots)

        let clearedCount = KeyboardSkillBridgeCodec.sync([preset, disabledCustom], to: ud)
        XCTAssertEqual(clearedCount, 0)
        XCTAssertTrue(KeyboardSkillBridgeCodec.load(from: ud).isEmpty)
    }

    // MARK: - 5. Apple Watch 双向回写记录组装与多协议载荷

    func testWatchMultiProtocolPayloadAndConversationRecording() {
        let claude = ProviderConfig(
            displayName: "Anthropic Claude",
            kind: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            model: "claude-sonnet-4-6",
            enabled: true
        )
        let gemini = ProviderConfig(
            displayName: "Google Gemini",
            kind: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            model: "gemini-2.5-pro",
            enabled: true
        )
        let cli = ProviderConfig(displayName: "Claude CLI", kind: .cliCommand, enabled: true)

        let claudeCtx = WatchProvisioningCodec.makeApplicationContext(
            provider: claude,
            apiKey: "sk-ant-watch",
            firecrawlBaseURL: "https://api.firecrawl.dev",
            firecrawlKey: "fc-key"
        )
        XCTAssertEqual(claudeCtx?["kind"], ProviderKind.anthropic.rawValue)
        XCTAssertEqual(claudeCtx?["firecrawlKey"], "fc-key")

        let geminiCtx = WatchProvisioningCodec.makeApplicationContext(provider: gemini, apiKey: "AIza-test")
        XCTAssertEqual(geminiCtx?["kind"], ProviderKind.gemini.rawValue)
        XCTAssertEqual(geminiCtx?["model"], "gemini-2.5-pro")

        XCTAssertNil(WatchProvisioningCodec.makeApplicationContext(provider: cli, apiKey: "ignored"))

        // Watch → iPhone transferUserInfo 编解码与去重落盘组装
        let t1 = Date(timeIntervalSince1970: 1_800_001_000)
        let record1 = WatchQAExchangeRecord(
            id: UUID(),
            prompt: "今天上海天气怎么样？",
            answer: "今天晴转多云，最高 24 度。",
            modeRawValue: "concise",
            modeLabel: "简洁",
            providerName: "Anthropic Claude",
            providerKindRawValue: ProviderKind.anthropic.rawValue,
            modelName: "claude-sonnet-4-6",
            usedWebSearch: true,
            timestamp: t1
        )

        let userInfo = record1.toUserInfo()
        let parsed = WatchQAExchangeRecord.fromUserInfo(userInfo)
        XCTAssertEqual(parsed, record1)
        XCTAssertNil(WatchQAExchangeRecord.fromUserInfo(["kown_type": "other"]))

        let conv1 = WatchConversationRecorder.appendRecord(record1, to: nil)
        XCTAssertEqual(conv1.id, WatchConversationRecorder.conversationID)
        XCTAssertEqual(conv1.title, "Apple Watch 速问")
        XCTAssertEqual(conv1.turns.count, 1)
        XCTAssertEqual(conv1.turns[0].prompt, record1.prompt)
        XCTAssertEqual(conv1.turns[0].responses.values.first, record1.answer)
        XCTAssertEqual(conv1.turns[0].providerSnapshot.values.first?.kind, .anthropic)

        // 相同 record.id 重复投递必须幂等去重
        let deduped = WatchConversationRecorder.appendRecord(record1, to: conv1)
        XCTAssertEqual(deduped.turns.count, 1)

        // 新一轮问答正常追加并推进 updatedAt
        let t2 = t1.addingTimeInterval(120)
        let record2 = WatchQAExchangeRecord(
            id: UUID(),
            prompt: "把刚刚的回复翻成英文",
            answer: "Sunny to partly cloudy today, high of 24°C.",
            modeRawValue: "translate",
            modeLabel: "翻译",
            providerName: "Google Gemini",
            providerKindRawValue: ProviderKind.gemini.rawValue,
            modelName: "gemini-2.5-pro",
            usedWebSearch: false,
            timestamp: t2
        )
        let conv2 = WatchConversationRecorder.appendRecord(record2, to: deduped)
        XCTAssertEqual(conv2.turns.count, 2)
        XCTAssertEqual(conv2.updatedAt, t2)
    }

    // MARK: - 6. Apple 端侧工具输出紧凑裁剪与快捷指令零配置兜底

    func testAppleFMToolBudgetTruncationAndPartition() {
        let noisy = "第一行   \n\n\n   " + String(repeating: "长文本片段", count: 220)
        let compacted = AppleFMToolBudget.compact(noisy, maxChars: 120)
        XCTAssertLessThanOrEqual(compacted.count, 120)
        XCTAssertTrue(compacted.hasSuffix("…(已截断)"))

        let manyEvents = (1...12).map { i in
            (
                title: "产品需求评审会第 \(i) 场 " + String(repeating: "详情", count: 40),
                start: Date(timeIntervalSince1970: 1_800_000_000 + Double(i * 3600)),
                end: nil as Date?,
                location: "A栋 18 楼会议室" as String?
            )
        }
        let formattedEvents = AppleFMToolBudget.formatEvents(manyEvents, maxChars: 420)
        XCTAssertLessThanOrEqual(formattedEvents.count, 420)
        XCTAssertTrue(formattedEvents.contains("近期日程(12条)"))

        let hits = (1...5).map { i in
            (docName: "设计规范-\(i).pdf", text: String(repeating: "规范正文内容", count: 60), page: Optional(i))
        }
        let formattedHits = AppleFMToolBudget.formatKnowledgeHits(hits, maxChars: 400)
        XCTAssertLessThanOrEqual(formattedHits.count, 400)
        XCTAssertTrue(formattedHits.contains("第1页"))

        let mems = (1...8).map { i in
            MemoryItem(text: "用户偏好条目 \(i)：" + String(repeating: "细节", count: 35), pinned: i == 1)
        }
        let formattedMems = AppleFMToolBudget.formatMemories(mems, maxChars: 380)
        XCTAssertLessThanOrEqual(formattedMems.count, 380)
        XCTAssertTrue(formattedMems.contains("[置顶]"))

        let partitioned = AppleFMToolBudget.partitionTools([
            ToolCatalog.webSearch,
            ToolCatalog.listEvents,
            ToolCatalog.createReminder,
            ToolCatalog.runCode
        ])
        XCTAssertEqual(partitioned.offlineNames, ["list_events", "create_reminder"])
        XCTAssertEqual(partitioned.skippedNames, ["web_search", "run_code"])
    }

    func testIntentLLMRunnerZeroConfigAppleFMFallback() throws {
        let unconfiguredOpenAI = ProviderConfig(
            displayName: "OpenAI GPT-4o",
            kind: .openAICompatible,
            enabled: true,
            isChair: true
        )
        let disabledAppleFM = ProviderConfig(
            displayName: "Apple 本地模型",
            kind: .appleFM,
            enabled: false
        )

        // 未配置云端 API Key + 端侧可用 → 自动无感降级到 Apple 本地模型
        let fallback = try IntentLLMRunner.resolveProvider(
            from: [unconfiguredOpenAI, disabledAppleFM],
            apiKeyLoader: { _ in nil },
            appleFMAvailable: true
        )
        XCTAssertEqual(fallback.config.kind, .appleFM)
        XCTAssertEqual(fallback.apiKey, "")

        // 配置了云端 Key → 优先使用已配 Key 的云端主席模型
        let cloudPick = try IntentLLMRunner.resolveProvider(
            from: [unconfiguredOpenAI, disabledAppleFM],
            apiKeyLoader: { id in id == unconfiguredOpenAI.id ? "sk-live-123" : nil },
            appleFMAvailable: true
        )
        XCTAssertEqual(cloudPick.config.id, unconfiguredOpenAI.id)
        XCTAssertEqual(cloudPick.apiKey, "sk-live-123")

        // 未配置云端 Key + 端侧不可用 → 保留原有明确错误提示
        XCTAssertThrowsError(
            try IntentLLMRunner.resolveProvider(
                from: [unconfiguredOpenAI],
                apiKeyLoader: { _ in nil },
                appleFMAvailable: false
            )
        ) { error in
            guard case KownIntentError.missingAPIKey(let name) = error else {
                XCTFail("Expected .missingAPIKey, got \(error)")
                return
            }
            XCTAssertEqual(name, "OpenAI GPT-4o")
        }
    }

    #if canImport(FoundationModels)
    func testAppleFMBuildPayloadReservesBudgetForTools() {
        guard #available(macOS 26.0, iOS 26.0, *) else { return }
        let turns = (1...8).map { i in
            PriorTurn(
                userText: "第\(i)轮问题：" + String(repeating: "问", count: 200),
                assistantText: "第\(i)轮回答：" + String(repeating: "答", count: 400)
            )
        }
        let options = ChatOptions(systemPrompt: "你是离线助理。", priorTurns: turns)
        let withoutTools = AppleFMClient.buildPayload(prompt: "现在几点？", options: options, includeCurrentTime: false, reserveToolBudget: false)
        let withTools = AppleFMClient.buildPayload(prompt: "现在几点？", options: options, includeCurrentTime: true, reserveToolBudget: true)

        XCTAssertTrue(withTools.instructions?.contains("[当前时间]") == true)
        XCTAssertLessThan(withTools.outbound.count, withoutTools.outbound.count)
    }
    #endif
}

@MainActor
private final class InMemorySecretBackend: SecretStoreBackend {
    var cacheKey: String = "test-in-memory-\(UUID().uuidString)"
    private var storage: [String: String] = [:]

    func loadAll() throws -> [String: String] { storage }
    func saveAll(_ keys: [String: String]) throws { storage = keys }
}
