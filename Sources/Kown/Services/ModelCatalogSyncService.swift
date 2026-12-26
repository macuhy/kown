import Foundation

/// 远端模型自动发现与本地缓存服务：
/// 自动适配 OpenAI 兼容 `/models`、Anthropic `/v1/models`、Gemini `/v1beta/models` 与 Ollama `/api/tags`。
final class ModelCatalogSyncService: @unchecked Sendable {
    static let shared = ModelCatalogSyncService()

    enum SyncError: Error, LocalizedError, Equatable {
        case unsupportedProvider
        case badURL(String)
        case httpError(status: Int, body: String)
        case invalidPayload(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedProvider:
                return "该厂商类型不支持拉取远端模型列表"
            case .badURL(let url):
                return "模型列表 URL 无效: \(url)"
            case .httpError(let status, let body):
                let preview = body.count > 240 ? String(body.prefix(240)) + "…" : body
                return "拉取模型失败 (HTTP \(status)): \(preview)"
            case .invalidPayload(let msg):
                return "模型列表解析失败: \(msg)"
            }
        }
    }

    struct CachedEntry: Codable, Hashable, Sendable {
        var models: [String]
        var fetchedAt: Date
    }

    typealias DataFetcher = @Sendable (URLRequest) async throws -> (Data, URLResponse)

    private let lock = NSLock()
    private let cacheFileURL: URL?
    private let fetcher: DataFetcher
    private var cache: [String: CachedEntry] = [:]
    private var didLoadFromDisk = false

    init(
        cacheFileURL: URL? = nil,
        fetcher: @escaping DataFetcher = { req in
            try await URLSession.shared.data(for: req)
        }
    ) {
        self.cacheFileURL = cacheFileURL
        self.fetcher = fetcher
    }

    // MARK: - 静态便捷读取（供 ProviderModelCatalog.knownModels 同步合并）

    static func cachedModels(for providerID: UUID) -> [String] {
        shared.cachedModels(for: providerID)
    }

    static func lastSyncedAt(for providerID: UUID) -> Date? {
        shared.lastSyncedAt(for: providerID)
    }

    // MARK: - 同步拉取与本地缓存

    func syncModels(for config: ProviderConfig, apiKey: String) async throws -> [String] {
        let request = try Self.buildRequest(for: config, apiKey: apiKey)
        let (data, response) = try await fetcher(request)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw SyncError.httpError(status: http.statusCode, body: body)
        }
        let models = try Self.parseModels(
            data: data,
            kind: config.kind,
            vendor: config.vendor,
            baseURL: config.baseURL
        )
        storeCachedModels(models, for: config.id)
        return models
    }

    func cachedModels(for providerID: UUID) -> [String] {
        lock.lock()
        ensureLoadedLocked()
        let models = cache[providerID.uuidString]?.models ?? []
        lock.unlock()
        return models
    }

    func lastSyncedAt(for providerID: UUID) -> Date? {
        lock.lock()
        ensureLoadedLocked()
        let date = cache[providerID.uuidString]?.fetchedAt
        lock.unlock()
        return date
    }

    func storeCachedModels(_ models: [String], for providerID: UUID, at date: Date = Date()) {
        lock.lock()
        ensureLoadedLocked()
        cache[providerID.uuidString] = CachedEntry(models: models, fetchedAt: date)
        let snapshot = cache
        lock.unlock()
        persist(snapshot)
    }

    func clearCache(for providerID: UUID? = nil) {
        lock.lock()
        ensureLoadedLocked()
        if let providerID {
            cache.removeValue(forKey: providerID.uuidString)
        } else {
            cache.removeAll()
        }
        let snapshot = cache
        lock.unlock()
        persist(snapshot)
    }

    // MARK: - 多厂商请求构造（纯函数）

    static func isOllamaEndpoint(vendor: String?, baseURL: String) -> Bool {
        if vendor?.lowercased() == "ollama" { return true }
        let lower = baseURL.lowercased()
        return lower.contains(":11434") || lower.contains("ollama")
    }

    static func buildRequest(for config: ProviderConfig, apiKey: String) throws -> URLRequest {
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { throw SyncError.badURL(base) }

        switch config.kind {
        case .cliCommand, .appleFM:
            throw SyncError.unsupportedProvider

        case .openAICompatible:
            if isOllamaEndpoint(vendor: config.vendor, baseURL: base) {
                var root = base
                while root.hasSuffix("/") { root = String(root.dropLast()) }
                if root.hasSuffix("/v1") { root = String(root.dropLast(3)) }
                while root.hasSuffix("/") { root = String(root.dropLast()) }
                let urlStr = root + "/api/tags"
                guard let url = URL(string: urlStr) else { throw SyncError.badURL(urlStr) }
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.timeoutInterval = 12
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                if !apiKey.isEmpty {
                    req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                }
                return req
            } else {
                let urlStr = joinURL(base, "/models")
                guard let url = URL(string: urlStr) else { throw SyncError.badURL(urlStr) }
                var req = URLRequest(url: url)
                req.httpMethod = "GET"
                req.timeoutInterval = 15
                req.setValue("application/json", forHTTPHeaderField: "Accept")
                if !apiKey.isEmpty {
                    req.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                }
                return req
            }

        case .anthropic:
            let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
            let urlStr: String
            if trimmed.hasSuffix("/v1") || trimmed.contains("/v1/") {
                urlStr = joinURL(trimmed, "/models")
            } else {
                urlStr = joinURL(trimmed, "/v1/models")
            }
            guard let url = URL(string: urlStr) else { throw SyncError.badURL(urlStr) }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 15
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            return req

        case .gemini:
            let trimmed = base.hasSuffix("/") ? String(base.dropLast()) : base
            let endpoint: String
            if trimmed.contains("/v1beta") || trimmed.contains("/v1") {
                endpoint = joinURL(trimmed, "/models")
            } else {
                endpoint = joinURL(trimmed, "/v1beta/models")
            }
            var comps = URLComponents(string: endpoint)
            var items = comps?.queryItems ?? []
            items.append(URLQueryItem(name: "pageSize", value: "200"))
            comps?.queryItems = items
            guard let url = comps?.url else { throw SyncError.badURL(endpoint) }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.timeoutInterval = 15
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(apiKey, forHTTPHeaderField: "x-goog-api-key")
            return req
        }
    }

    // MARK: - 多厂商响应解析（纯函数）

    static func parseModels(
        data: Data,
        kind: ProviderKind,
        vendor: String? = nil,
        baseURL: String = ""
    ) throws -> [String] {
        guard let root = try? JSONSerialization.jsonObject(with: data) else {
            throw SyncError.invalidPayload("返回内容不是合法 JSON")
        }

        let rawIDs: [String]
        switch kind {
        case .cliCommand, .appleFM:
            throw SyncError.unsupportedProvider

        case .openAICompatible:
            if isOllamaEndpoint(vendor: vendor, baseURL: baseURL),
               let dict = root as? [String: Any],
               let models = dict["models"] as? [[String: Any]] {
                rawIDs = models.compactMap { ($0["name"] as? String) ?? ($0["model"] as? String) }
            } else if let dict = root as? [String: Any],
                      let list = dict["data"] as? [[String: Any]] {
                rawIDs = list.compactMap { $0["id"] as? String }
            } else if let dict = root as? [String: Any],
                      let models = dict["models"] as? [[String: Any]] {
                rawIDs = models.compactMap { ($0["name"] as? String) ?? ($0["id"] as? String) }
            } else if let list = root as? [[String: Any]] {
                rawIDs = list.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) }
            } else {
                throw SyncError.invalidPayload("未找到 OpenAI/Ollama 模型数组字段")
            }

        case .anthropic:
            guard let dict = root as? [String: Any],
                  let list = dict["data"] as? [[String: Any]] else {
                throw SyncError.invalidPayload("Anthropic /v1/models 缺少 data 数组")
            }
            rawIDs = list.compactMap { $0["id"] as? String }

        case .gemini:
            guard let dict = root as? [String: Any],
                  let list = dict["models"] as? [[String: Any]] else {
                throw SyncError.invalidPayload("Gemini /v1beta/models 缺少 models 数组")
            }
            rawIDs = list.compactMap { item -> String? in
                guard let name = item["name"] as? String else { return nil }
                if let methods = item["supportedGenerationMethods"] as? [String],
                   !methods.isEmpty,
                   !methods.contains("generateContent") {
                    return nil
                }
                if name.hasPrefix("models/") {
                    return String(name.dropFirst("models/".count))
                }
                return name
            }
        }

        var seen = Set<String>()
        var deduped: [String] = []
        for raw in rawIDs {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            if seen.insert(trimmed).inserted {
                deduped.append(trimmed)
            }
        }
        return deduped
    }

    // MARK: - 磁盘缓存辅助

    private func resolvedCacheURL() -> URL {
        if let cacheFileURL { return cacheFileURL }
        let baseDir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return baseDir
            .appendingPathComponent("Kown", isDirectory: true)
            .appendingPathComponent("remote-models-cache.json")
    }

    private func ensureLoadedLocked() {
        guard !didLoadFromDisk else { return }
        didLoadFromDisk = true
        let url = resolvedCacheURL()
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: CachedEntry].self, from: data) else {
            return
        }
        cache = decoded
    }

    private func persist(_ snapshot: [String: CachedEntry]) {
        let url = resolvedCacheURL()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: url, options: .atomic)
    }
}
