import Foundation
import Observation
import WatchConnectivity

/// 表盘聊天状态机:读配置 → 多协议流式提问（OpenAI 兼容 / Anthropic / Gemini）→ 收尾朗读并双向回传 iPhone。
@MainActor
@Observable
final class WatchChatModel {
    enum PhoneSyncState: Equatable {
        case idle
        case synced
        case queued
    }

    enum ProviderProtocol: String, Sendable {
        case openAICompatible
        case anthropic
        case gemini

        var shortBadge: String {
            switch self {
            case .openAICompatible: return "OpenAI"
            case .anthropic:        return "Claude"
            case .gemini:           return "Gemini"
            }
        }
    }

    var answer: String = ""
    var error: String?
    var isStreaming: Bool = false
    /// 联网预搜索进行中(回答尚未开始流式),用于 UI 显示「联网搜索中…」。
    var isSearching: Bool = false
    /// 最近一次回答是否启用了联网,用于回答卡片展示来源状态。
    var usedWebSearch: Bool = false
    /// 本轮问答同步回 iPhone `ConversationStore` 的状态。
    var phoneSyncState: PhoneSyncState = .idle

    private let speaker = WatchSpeaker()
    private var task: Task<Void, Never>?

    private var lastExchangeID: UUID?
    private var lastPrompt: String = ""
    private var lastMode: WatchMode = .direct
    private var lastConfig: WatchProviderConfig?
    private var lastProtocol: ProviderProtocol = .openAICompatible
    private var pendingUserInfos: [[String: Any]] = []

    var isSpeaking: Bool { speaker.isSpeaking }

    /// 解析当前 `WatchProviderConfig` 对应的底层协议：
    /// 优先读 `WCSession.receivedApplicationContext["kind"]` 并缓存，缺省时按 URL / 模型名智能推断。
    static func resolveProtocol(for config: WatchProviderConfig) -> ProviderProtocol {
        let cacheKey = "kown.watch.protocol.\(config.baseURL)|\(config.model)"
        if WCSession.isSupported() {
            let ctx = WCSession.default.receivedApplicationContext
            if (ctx["baseURL"] as? String) == config.baseURL,
               (ctx["model"] as? String) == config.model,
               let raw = ctx["kind"] as? String,
               let parsed = ProviderProtocol(rawValue: raw) {
                UserDefaults.standard.set(parsed.rawValue, forKey: cacheKey)
                return parsed
            }
        }
        if let cached = UserDefaults.standard.string(forKey: cacheKey),
           let parsed = ProviderProtocol(rawValue: cached) {
            return parsed
        }
        let lowerURL = config.baseURL.lowercased()
        let lowerModel = config.model.lowercased()
        if lowerURL.contains("anthropic") || lowerModel.hasPrefix("claude") {
            return .anthropic
        }
        if lowerURL.contains("generativelanguage.googleapis.com") || lowerModel.hasPrefix("gemini") {
            return .gemini
        }
        return .openAICompatible
    }

    /// config 由 view 从 WatchConnectivityReceiver 传入(手机经 WCSession 推送过来的)。
    /// `webSearch` 为 true 且 config 含 Firecrawl 时,先联网搜索再回答。
    func ask(mode: WatchMode, prompt: String, config: WatchProviderConfig?, webSearch: Bool = false) {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if isStreaming || isSearching { task?.cancel(); isStreaming = false; isSearching = false; return }
        guard let cfg = config else { error = "未配置模型"; return }

        answer = ""
        error = nil
        phoneSyncState = .idle
        speaker.stop()

        let resolvedProtocol = Self.resolveProtocol(for: cfg)
        lastExchangeID = UUID()
        lastPrompt = trimmed
        lastMode = mode
        lastConfig = cfg
        lastProtocol = resolvedProtocol

        let wantSearch = webSearch && cfg.canWebSearch
        usedWebSearch = wantSearch
        isSearching = wantSearch
        isStreaming = !wantSearch

        let client = WatchMultiProtocolClient(config: cfg, protocolKind: resolvedProtocol)
        task = Task { [weak self] in
            // 先联网搜索(可选),命中拼成参考资料前缀;失败则降级为不联网继续回答。
            let userContent = wantSearch
                ? await Self.searchAndCompose(query: trimmed, config: cfg)
                : trimmed
            guard let self, !Task.isCancelled else { return }
            self.beginStreaming()
            do {
                try await client.stream(system: mode.systemPrompt, user: userContent) { [weak self] delta in
                    await self?.appendDelta(delta)
                }
                self.finishStreaming()
            } catch {
                self.failStreaming(error)
            }
        }
    }

    /// 联网搜索并把命中拼进 user 内容。失败 / 无命中时原样返回 query(降级)。
    private static func searchAndCompose(query: String, config: WatchProviderConfig) async -> String {
        guard let base = config.firecrawlBaseURL, let key = config.firecrawlKey else { return query }
        let hits = (try? await WatchWebSearch(baseURL: base, apiKey: key).search(query: query, limit: 3)) ?? []
        guard !hits.isEmpty else { return query }
        let block = hits.enumerated().map { i, h in
            "\(i + 1). \(h.title) — \(h.snippet)(\(h.url))"
        }.joined(separator: "\n")
        return "[联网资料]\n\(block)\n\n请优先依据以上资料回答,信息不足时说明。问题:\(query)"
    }

    private func beginStreaming() {
        isSearching = false
        isStreaming = true
    }

    private func appendDelta(_ delta: String) {
        answer += delta
    }

    private func finishStreaming() {
        isStreaming = false
        // 收尾自动朗读完整回答。
        speaker.speak(answer)
        // 把回答摘要同步给表盘复杂功能(accessoryRectangular 第二行)。
        WatchWidgetShared.updateAnswer(answer)
        // 自动通过 WCSession.transferUserInfo 将本轮问答回传给 iPhone 落盘至「Apple Watch 速问」。
        transferLastExchangeToPhone()
    }

    /// 将最近一次完成的问答通过 `WCSession.transferUserInfo` 投递回 iPhone。
    /// 若 session 尚未激活，先入队等待激活后补发；支持 UI 手动重试。
    func transferLastExchangeToPhone() {
        let trimmedAnswer = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !lastPrompt.isEmpty, !trimmedAnswer.isEmpty, let cfg = lastConfig else { return }
        let exchangeID = lastExchangeID ?? UUID()
        lastExchangeID = exchangeID

        let payload: [String: Any] = [
            "kown_type": "watch_qa_exchange_v1",
            "id": exchangeID.uuidString,
            "prompt": lastPrompt,
            "answer": trimmedAnswer,
            "modeRawValue": lastMode.rawValue,
            "modeLabel": lastMode.label,
            "providerName": cfg.name,
            "providerKindRawValue": lastProtocol.rawValue,
            "modelName": cfg.model,
            "usedWebSearch": usedWebSearch,
            "timestamp": Date().timeIntervalSince1970
        ]

        guard WCSession.isSupported() else {
            phoneSyncState = .queued
            return
        }
        let session = WCSession.default
        if session.activationState == .activated {
            flushPendingTransfers(on: session)
            session.transferUserInfo(payload)
            phoneSyncState = .synced
        } else {
            pendingUserInfos.append(payload)
            session.activate()
            phoneSyncState = .queued
        }
    }

    func flushPendingTransfersIfPossible() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        guard session.activationState == .activated else { return }
        flushPendingTransfers(on: session)
    }

    private func flushPendingTransfers(on session: WCSession) {
        guard !pendingUserInfos.isEmpty else { return }
        let queued = pendingUserInfos
        pendingUserInfos.removeAll()
        for item in queued {
            session.transferUserInfo(item)
        }
        phoneSyncState = .synced
    }

    private func failStreaming(_ error: Error) {
        isStreaming = false
        if !Task.isCancelled {
            self.error = error.localizedDescription
        }
    }

    func speakAnswer() {
        speaker.speak(answer)
    }

    func stopSpeaking() {
        speaker.stop()
    }
}

// MARK: - 表盘多协议流式客户端（OpenAI 兼容 / Anthropic / Gemini）

private struct WatchMultiProtocolClient: Sendable {
    let config: WatchProviderConfig
    let protocolKind: WatchChatModel.ProviderProtocol

    enum ClientError: LocalizedError {
        case badURL
        case http(Int)
        case api(String)

        var errorDescription: String? {
            switch self {
            case .badURL:        return "服务地址无效"
            case .http(let c):   return "请求失败(\(c))"
            case .api(let msg):  return msg
            }
        }
    }

    private var trimmedBase: String {
        config.baseURL.hasSuffix("/") ? String(config.baseURL.dropLast()) : config.baseURL
    }

    func stream(system: String, user: String, onDelta: @Sendable @escaping (String) async -> Void) async throws {
        switch protocolKind {
        case .openAICompatible:
            try await WatchChatClient(config: config).stream(system: system, user: user, onDelta: onDelta)
        case .anthropic:
            try await streamAnthropic(system: system, user: user, onDelta: onDelta)
        case .gemini:
            try await streamGemini(system: system, user: user, onDelta: onDelta)
        }
    }

    private func streamAnthropic(system: String, user: String, onDelta: @Sendable @escaping (String) async -> Void) async throws {
        guard let url = URL(string: trimmedBase + "/messages") else { throw ClientError.badURL }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.setValue(config.apiKey, forHTTPHeaderField: "x-api-key")
        req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        let body: [String: Any] = [
            "model": config.model,
            "max_tokens": 1024,
            "stream": true,
            "system": system,
            "messages": [
                ["role": "user", "content": user]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(http.statusCode)
        }
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let type = obj["type"] as? String else { continue }
            switch type {
            case "content_block_delta":
                if let delta = obj["delta"] as? [String: Any],
                   let text = delta["text"] as? String, !text.isEmpty {
                    await onDelta(text)
                }
            case "error":
                let msg = ((obj["error"] as? [String: Any])?["message"] as? String) ?? "Anthropic 请求出错"
                throw ClientError.api(msg)
            case "message_stop":
                return
            default:
                continue
            }
        }
    }

    private func streamGemini(system: String, user: String, onDelta: @Sendable @escaping (String) async -> Void) async throws {
        let encodedModel = config.model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? config.model
        guard var comps = URLComponents(string: "\(trimmedBase)/models/\(encodedModel):streamGenerateContent") else {
            throw ClientError.badURL
        }
        comps.queryItems = [
            URLQueryItem(name: "alt", value: "sse"),
            URLQueryItem(name: "key", value: config.apiKey)
        ]
        guard let url = comps.url else { throw ClientError.badURL }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.timeoutInterval = 60
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        let body: [String: Any] = [
            "systemInstruction": [
                "parts": [["text": system]]
            ],
            "contents": [
                [
                    "role": "user",
                    "parts": [["text": user]]
                ]
            ]
        ]
        req.httpBody = try JSONSerialization.data(withJSONObject: body)

        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            throw ClientError.http(http.statusCode)
        }
        for try await line in bytes.lines {
            guard line.hasPrefix("data:") else { continue }
            let payload = line.dropFirst(5).trimmingCharacters(in: .whitespaces)
            guard let data = payload.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
            if let err = obj["error"] as? [String: Any],
               let msg = err["message"] as? String {
                throw ClientError.api(msg)
            }
            guard let candidates = obj["candidates"] as? [[String: Any]],
                  let content = candidates.first?["content"] as? [String: Any],
                  let parts = content["parts"] as? [[String: Any]] else { continue }
            for part in parts {
                if let text = part["text"] as? String, !text.isEmpty {
                    await onDelta(text)
                }
            }
        }
    }
}
