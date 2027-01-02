import Foundation
import SwiftUI

extension Notification.Name {
    /// 主 App 打开指定会话时广播（供 iOS `LiveActivityController` 主动清理该会话已完成的灵动岛/锁屏卡片）。
    /// `userInfo["conversationID"]` 为目标会话 UUID 字符串。
    static let kownDidOpenConversation = Notification.Name("kown.liveActivity.didOpenConversation")
}

/// Apple Handoff（跨设备接力）支持层。
///
/// 提供标准 `NSUserActivity` 类型常量、轻量 JSON payload 编解码，
/// 以及可复用的 SwiftUI `ViewModifier` 扩展，供任意会话视图一键广播/接收接力状态。
enum KownHandoff {
    /// 与 Info.plist `NSUserActivityTypes` 对齐的标准会话接力类型。
    static let conversationActivityType = "com.xiaobo.kown.conversation"
    static let payloadVersion = 1
    static let maxDraftPromptChars = 2_000

    private static let payloadBlobKey = "kown.handoff.payload.v1"
    private static let conversationIDKey = "conversationID"
    private static let titleKey = "title"
    private static let modeKey = "mode"
    private static let draftPromptKey = "draftPrompt"
    private static let lastTurnIDKey = "lastTurnID"
    private static let updatedAtKey = "updatedAt"

    /// 跨设备接力载荷（仅包含会话标识、标题、模式与草稿，绝不携带 API Key）。
    struct ConversationPayload: Codable, Equatable, Sendable {
        var version: Int
        var conversationID: UUID
        var title: String
        var modeRawValue: String
        var draftPrompt: String?
        var lastTurnID: UUID?
        var updatedAt: Date

        var mode: ConversationMode {
            ConversationMode(rawValue: modeRawValue) ?? .direct
        }

        init(
            version: Int = KownHandoff.payloadVersion,
            conversationID: UUID,
            title: String,
            mode: ConversationMode,
            draftPrompt: String? = nil,
            lastTurnID: UUID? = nil,
            updatedAt: Date = Date()
        ) {
            self.version = version
            self.conversationID = conversationID
            let cleanedTitle = title
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            self.title = cleanedTitle.isEmpty ? "Kown 对话" : String(cleanedTitle.prefix(80))
            self.modeRawValue = mode.rawValue
            let trimmedDraft = draftPrompt?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let trimmedDraft, !trimmedDraft.isEmpty {
                self.draftPrompt = String(trimmedDraft.prefix(KownHandoff.maxDraftPromptChars))
            } else {
                self.draftPrompt = nil
            }
            self.lastTurnID = lastTurnID
            self.updatedAt = updatedAt
        }

        init(conversation: Conversation, draftPrompt: String? = nil) {
            self.init(
                conversationID: conversation.id,
                title: conversation.title,
                mode: conversation.mode,
                draftPrompt: draftPrompt,
                lastTurnID: conversation.turns.last?.id,
                updatedAt: conversation.updatedAt
            )
        }
    }

    // MARK: - 编解码

    /// 将 `ConversationPayload` 编码为适合 `NSUserActivity.userInfo` 传输的轻量字典。
    static func encodeUserInfo(_ payload: ConversationPayload) -> [String: Any] {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        var info: [String: Any] = [
            conversationIDKey: payload.conversationID.uuidString,
            titleKey: payload.title,
            modeKey: payload.modeRawValue,
            updatedAtKey: payload.updatedAt.timeIntervalSince1970
        ]
        if let draft = payload.draftPrompt, !draft.isEmpty {
            info[draftPromptKey] = String(draft.prefix(maxDraftPromptChars))
        }
        if let lastTurnID = payload.lastTurnID {
            info[lastTurnIDKey] = lastTurnID.uuidString
        }
        if let data = try? encoder.encode(payload) {
            info[payloadBlobKey] = data
        }
        return info
    }

    /// 从 `NSUserActivity.userInfo` 解析 `ConversationPayload`（优先读 JSON blob，兼容单字段回退）。
    static func decodeUserInfo(_ userInfo: [AnyHashable: Any]?) -> ConversationPayload? {
        guard let userInfo else { return nil }
        if let data = userInfo[payloadBlobKey] as? Data {
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .iso8601
            if let decoded = try? decoder.decode(ConversationPayload.self, from: data),
               decoded.version == payloadVersion {
                return decoded
            }
        }
        guard let idString = userInfo[conversationIDKey] as? String,
              let conversationID = UUID(uuidString: idString) else {
            return nil
        }
        let title = (userInfo[titleKey] as? String) ?? "Kown 对话"
        let modeRaw = (userInfo[modeKey] as? String) ?? ConversationMode.direct.rawValue
        let mode = ConversationMode(rawValue: modeRaw) ?? .direct
        let draft = userInfo[draftPromptKey] as? String
        let lastTurnID = (userInfo[lastTurnIDKey] as? String).flatMap(UUID.init(uuidString:))
        let updatedAt: Date
        if let ts = userInfo[updatedAtKey] as? TimeInterval {
            updatedAt = Date(timeIntervalSince1970: ts)
        } else {
            updatedAt = Date()
        }
        return ConversationPayload(
            conversationID: conversationID,
            title: title,
            mode: mode,
            draftPrompt: draft,
            lastTurnID: lastTurnID,
            updatedAt: updatedAt
        )
    }

    // MARK: - NSUserActivity 装配与解析

    static func configure(_ activity: NSUserActivity, with payload: ConversationPayload) {
        activity.title = payload.title.isEmpty ? "Kown 对话" : payload.title
        activity.isEligibleForHandoff = true
        activity.isEligibleForSearch = true
        #if os(iOS)
        activity.isEligibleForPrediction = true
        #endif
        activity.targetContentIdentifier = payload.conversationID.uuidString
        let info = encodeUserInfo(payload)
        activity.userInfo = info
        activity.requiredUserInfoKeys = Set(info.keys)
    }

    static func makeUserActivity(for payload: ConversationPayload) -> NSUserActivity {
        let activity = NSUserActivity(activityType: conversationActivityType)
        configure(activity, with: payload)
        return activity
    }

    static func extractPayload(from activity: NSUserActivity) -> ConversationPayload? {
        guard activity.activityType == conversationActivityType else { return nil }
        return decodeUserInfo(activity.userInfo)
    }
}

// MARK: - SwiftUI ViewModifier 扩展

private struct KownConversationHandoffBroadcastModifier: ViewModifier {
    let payload: KownHandoff.ConversationPayload?

    func body(content: Content) -> some View {
        content.userActivity(KownHandoff.conversationActivityType, isActive: payload != nil) { activity in
            guard let payload else { return }
            KownHandoff.configure(activity, with: payload)
        }
    }
}

private struct KownConversationHandoffReceiveModifier: ViewModifier {
    let onReceive: @MainActor (KownHandoff.ConversationPayload) -> Void

    func body(content: Content) -> some View {
        content.onContinueUserActivity(KownHandoff.conversationActivityType) { activity in
            guard let payload = KownHandoff.extractPayload(from: activity) else { return }
            Task { @MainActor in
                onReceive(payload)
            }
        }
    }
}

extension View {
    /// 在任意会话视图上广播当前对话状态，供另一台 Apple 设备通过 Handoff 无缝接力。
    func kownConversationHandoff(
        conversation: Conversation?,
        draftPrompt: String? = nil
    ) -> some View {
        let payload = conversation.map {
            KownHandoff.ConversationPayload(conversation: $0, draftPrompt: draftPrompt)
        }
        return modifier(KownConversationHandoffBroadcastModifier(payload: payload))
    }

    /// 在任意会话视图上直接广播自定义 `ConversationPayload`。
    func kownConversationHandoff(payload: KownHandoff.ConversationPayload?) -> some View {
        modifier(KownConversationHandoffBroadcastModifier(payload: payload))
    }

    /// 监听并解析来自另一台设备的 Handoff 会话接力请求。
    func onKownConversationHandoff(
        perform action: @escaping @MainActor (KownHandoff.ConversationPayload) -> Void
    ) -> some View {
        modifier(KownConversationHandoffReceiveModifier(onReceive: action))
    }
}

// MARK: - AppViewModel 会话接力响应

extension AppViewModel {
    /// 响应来自另一台 Apple 设备的 Handoff 会话接力载荷：
    /// 优先按需打开目标会话（兼容内存前 100 条与磁盘 SQLite/JSON 历史），
    /// 若目标会话尚在云端同步中则暂存至 `pendingHandoffPayload`，待 iCloud 增量/全量同步落地后自动打开并恢复草稿。
    @discardableResult
    func handleHandoff(_ payload: KownHandoff.ConversationPayload) -> Bool {
        dismissAllOverlaysRequest &+= 1
        let opened = openConversationByID(payload.conversationID, scrollToTurnID: payload.lastTurnID)
        if opened {
            pendingHandoffPayload = nil
            applyHandoffDraftIfEmpty(payload.draftPrompt)
            notifyConversationOpenedForLiveActivity(payload.conversationID)
            return true
        }
        // 目标会话尚未在本地落地：暂存接力载荷，待初始化加载或 iCloud 同步完成后自动延续打开。
        pendingHandoffPayload = payload
        applyHandoffDraftIfEmpty(payload.draftPrompt)
        if iCloudSync.isEnabled, iCloudSync.isAvailable, !iCloudMigrationInFlight {
            refreshFromICloud()
        }
        return false
    }

    /// 在冷启动加载或 iCloud 同步落地后，自动尝试消费暂存的 Handoff 接力会话。
    @discardableResult
    func consumePendingHandoffIfNeeded(from dir: URL? = nil) -> Bool {
        guard let payload = pendingHandoffPayload else { return false }
        let opened = openConversationByID(
            payload.conversationID,
            scrollToTurnID: payload.lastTurnID,
            from: dir
        )
        guard opened else { return false }
        pendingHandoffPayload = nil
        applyHandoffDraftIfEmpty(payload.draftPrompt)
        notifyConversationOpenedForLiveActivity(payload.conversationID)
        return true
    }

    private func applyHandoffDraftIfEmpty(_ draftPrompt: String?) {
        if let draft = draftPrompt?.trimmingCharacters(in: .whitespacesAndNewlines),
           !draft.isEmpty,
           prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            prompt = draft
            focusInputRequest &+= 1
        }
    }
}
