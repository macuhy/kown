import Foundation

extension Notification.Name {
    /// iPhone 端收到 Apple Watch 问答回传并落盘至 `ConversationStore` 后广播。
    static let kownWatchConversationDidUpdate = Notification.Name("kown.watch.conversationDidUpdate")
}

/// Watch 端经 `WCSession.transferUserInfo` 回传给 iPhone 的单轮问答记录。
/// 跨平台定义（macOS / iOS 共享），便于单测直接覆盖编解码与会话落盘装配。
struct WatchQAExchangeRecord: Codable, Equatable, Sendable {
    static let userInfoTypeKey = "kown_type"
    static let userInfoTypeValue = "watch_qa_exchange_v1"

    let id: UUID
    let prompt: String
    let answer: String
    let modeRawValue: String
    let modeLabel: String
    let providerName: String
    let providerKindRawValue: String
    let modelName: String
    let usedWebSearch: Bool
    let timestamp: Date

    init(
        id: UUID = UUID(),
        prompt: String,
        answer: String,
        modeRawValue: String = "direct",
        modeLabel: String = "直接",
        providerName: String,
        providerKindRawValue: String = ProviderKind.openAICompatible.rawValue,
        modelName: String,
        usedWebSearch: Bool = false,
        timestamp: Date = Date()
    ) {
        self.id = id
        self.prompt = prompt
        self.answer = answer
        self.modeRawValue = modeRawValue
        self.modeLabel = modeLabel
        self.providerName = providerName
        self.providerKindRawValue = providerKindRawValue
        self.modelName = modelName
        self.usedWebSearch = usedWebSearch
        self.timestamp = timestamp
    }

    func toUserInfo() -> [String: Any] {
        [
            Self.userInfoTypeKey: Self.userInfoTypeValue,
            "id": id.uuidString,
            "prompt": prompt,
            "answer": answer,
            "modeRawValue": modeRawValue,
            "modeLabel": modeLabel,
            "providerName": providerName,
            "providerKindRawValue": providerKindRawValue,
            "modelName": modelName,
            "usedWebSearch": usedWebSearch,
            "timestamp": timestamp.timeIntervalSince1970
        ]
    }

    /// 从 `WCSession.didReceiveUserInfo` 的原始字典解析 Sendable 记录（必须在 nonisolated 上下文同步调用）。
    nonisolated static func fromUserInfo(_ userInfo: [String: Any]) -> WatchQAExchangeRecord? {
        guard (userInfo[userInfoTypeKey] as? String) == userInfoTypeValue else { return nil }
        guard let prompt = (userInfo["prompt"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              let answer = (userInfo["answer"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !prompt.isEmpty, !answer.isEmpty else {
            return nil
        }
        let id = (userInfo["id"] as? String).flatMap(UUID.init(uuidString:)) ?? UUID()
        let modeRaw = (userInfo["modeRawValue"] as? String) ?? "direct"
        let modeLabel = (userInfo["modeLabel"] as? String) ?? "直接"
        let providerName = (userInfo["providerName"] as? String) ?? "Apple Watch"
        let kindRaw = (userInfo["providerKindRawValue"] as? String) ?? ProviderKind.openAICompatible.rawValue
        let modelName = (userInfo["modelName"] as? String) ?? ""
        let usedWebSearch = (userInfo["usedWebSearch"] as? Bool) ?? false
        let ts = (userInfo["timestamp"] as? TimeInterval).map(Date.init(timeIntervalSince1970:)) ?? Date()

        return WatchQAExchangeRecord(
            id: id,
            prompt: prompt,
            answer: answer,
            modeRawValue: modeRaw,
            modeLabel: modeLabel,
            providerName: providerName,
            providerKindRawValue: kindRaw,
            modelName: modelName,
            usedWebSearch: usedWebSearch,
            timestamp: ts
        )
    }
}

/// Watch 模型同步载荷编解码（支持 OpenAI 兼容 / Anthropic / Gemini）。
enum WatchProvisioningCodec {
    static let supportedKinds: Set<ProviderKind> = [.openAICompatible, .anthropic, .gemini]

    static func isSupported(_ kind: ProviderKind) -> Bool {
        supportedKinds.contains(kind)
    }

    static func makeApplicationContext(
        provider: ProviderConfig,
        apiKey: String,
        firecrawlBaseURL: String? = nil,
        firecrawlKey: String? = nil
    ) -> [String: String]? {
        let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isSupported(provider.kind),
              !trimmedKey.isEmpty,
              !provider.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              !provider.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        var payload: [String: String] = [
            "name": provider.displayName,
            "kind": provider.kind.rawValue,
            "baseURL": provider.baseURL,
            "apiKey": trimmedKey,
            "model": provider.model
        ]
        if let fcBase = firecrawlBaseURL?.trimmingCharacters(in: .whitespacesAndNewlines),
           let fcKey = firecrawlKey?.trimmingCharacters(in: .whitespacesAndNewlines),
           !fcBase.isEmpty, !fcKey.isEmpty {
            payload["firecrawlBaseURL"] = fcBase
            payload["firecrawlKey"] = fcKey
        }
        return payload
    }
}

/// 将 Watch 端回传的问答记录组装并持久化到「Apple Watch 速问」会话。
enum WatchConversationRecorder {
    static let conversationID = UUID(uuidString: "A991E000-CAFE-4000-8000-00000000A7C1")!
    static let conversationTitle = "Apple Watch 速问"
    private static let watchProviderSnapshotID = UUID(uuidString: "A991E000-CAFE-4000-8000-00000000A7C2")!

    /// 将单条 Watch 问答记录转为标准的 `Turn`（带 provider 快照与模式备注）。
    static func makeTurn(from record: WatchQAExchangeRecord) -> Turn {
        let kind = ProviderKind(rawValue: record.providerKindRawValue) ?? .openAICompatible
        let snapshot = ProviderConfig(
            id: watchProviderSnapshotID,
            displayName: record.providerName.isEmpty ? "Apple Watch" : record.providerName,
            kind: kind,
            baseURL: kind.defaultBaseURL,
            model: record.modelName.isEmpty ? kind.defaultModel : record.modelName,
            enabled: true
        )
        let key = snapshot.id.uuidString
        var metaParts = ["来自 Apple Watch", "模式：\(record.modeLabel)"]
        if record.usedWebSearch {
            metaParts.append("联网搜索")
        }
        return Turn(
            id: record.id,
            timestamp: record.timestamp,
            prompt: record.prompt,
            systemPrompt: metaParts.joined(separator: " · "),
            responses: [key: record.answer],
            providerSnapshot: [key: snapshot],
            panelOrder: [key]
        )
    }

    /// 纯函数：将新记录追加到既有的「Apple Watch 速问」会话中（按 `record.id` 幂等去重）。
    static func appendRecord(_ record: WatchQAExchangeRecord, to existing: Conversation?) -> Conversation {
        let turn = makeTurn(from: record)
        if var conv = existing {
            if conv.turns.contains(where: { $0.id == record.id }) {
                return conv
            }
            conv.turns.append(turn)
            conv.updatedAt = max(conv.updatedAt, record.timestamp)
            if conv.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                conv.title = conversationTitle
            }
            return conv
        }
        return Conversation(
            id: conversationID,
            title: conversationTitle,
            mode: .direct,
            createdAt: record.timestamp,
            updatedAt: record.timestamp,
            turns: [turn]
        )
    }

    /// 落盘至 `ConversationStore` 并发送通知，供主 App 刷新会话列表。
    @MainActor
    @discardableResult
    static func persist(_ record: WatchQAExchangeRecord) -> Conversation {
        let existing = ConversationStore.loadOne(id: conversationID)
            ?? ConversationStore.loadAll().first(where: { $0.title == conversationTitle })
        let updated = appendRecord(record, to: existing)
        ConversationStore.saveImmediately(updated)
        NotificationCenter.default.post(
            name: .kownWatchConversationDidUpdate,
            object: nil,
            userInfo: ["conversationID": updated.id]
        )
        return updated
    }
}

#if os(iOS)
import WatchConnectivity

/// 管理 iPhone ↔ Apple Watch 的双向 WatchConnectivity 通道：
/// - 下行：`WCSession.updateApplicationContext` 推送最新模型配置（支持 OpenAI 兼容 / Anthropic / Gemini）。
/// - 上行：`WCSessionDelegate.session(_:didReceiveUserInfo:)` 接收 Watch 问答记录并落盘至 `ConversationStore`。
@MainActor
final class WatchConnectivityManager: NSObject {
    static let shared = WatchConnectivityManager()

    private var pending: [String: String]?

    private override init() {
        super.init()
        activateIfNeeded()
    }

    func activateIfNeeded() {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        if s.delegate == nil { s.delegate = self }
        if s.activationState != .activated { s.activate() }
    }

    /// 发送配置(空字典 = 清空表盘配置)。会话没就绪时挂起,激活后补发。
    func send(_ payload: [String: String]) {
        guard WCSession.isSupported() else { return }
        let s = WCSession.default
        guard s.activationState == .activated else {
            pending = payload
            activateIfNeeded()
            return
        }
        try? s.updateApplicationContext(payload)
    }
}

extension WatchConnectivityManager: WCSessionDelegate {
    nonisolated func session(_ session: WCSession,
                             activationDidCompleteWith activationState: WCSessionActivationState,
                             error: Error?) {
        Task { @MainActor in
            if activationState == .activated, let p = self.pending {
                self.pending = nil
                try? WCSession.default.updateApplicationContext(p)
            }
        }
    }

    nonisolated func session(_ session: WCSession, didReceiveUserInfo userInfo: [String: Any] = [:]) {
        guard let record = WatchQAExchangeRecord.fromUserInfo(userInfo) else { return }
        Task { @MainActor in
            _ = WatchConversationRecorder.persist(record)
        }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) {
        WCSession.default.activate()
    }
}

@MainActor
enum WatchProvisioning {
    /// 写入指定 provider 的配置（支持 OpenAI 兼容 / Anthropic / Gemini）。
    /// provider 不受支持或没配 key 时推送空配置(表盘显示未配置)。
    @discardableResult
    static func sync(provider: ProviderConfig?) -> Bool {
        guard let p = provider,
              WatchProvisioningCodec.isSupported(p.kind),
              let key = try? KeychainStore.load(id: p.id), !key.isEmpty else {
            WatchConnectivityManager.shared.send([:])
            return false
        }
        let webCfg = WebSearchConfigStore.load()
        let fcKey = webCfg.enabled ? (try? WebSearchKey.load()) : nil
        guard let payload = WatchProvisioningCodec.makeApplicationContext(
            provider: p,
            apiKey: key,
            firecrawlBaseURL: webCfg.enabled ? webCfg.baseURL : nil,
            firecrawlKey: fcKey
        ) else {
            WatchConnectivityManager.shared.send([:])
            return false
        }
        WatchConnectivityManager.shared.send(payload)
        return true
    }
}
#endif
