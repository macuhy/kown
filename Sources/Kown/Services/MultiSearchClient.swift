import Foundation

/// 统一的多搜索引擎命中结果模型。
struct WebSearchHit: Sendable, Codable, Equatable, Hashable {
    let title: String
    let url: String
    let snippet: String
    let engine: WebSearchEngine
}

/// 一次多引擎搜索响应，携带实际命中的引擎与是否发生主备故障回退。
struct MultiSearchResponse: Sendable, Equatable {
    let hits: [WebSearchHit]
    let usedEngine: WebSearchEngine
    let didFallback: Bool
}

/// 多搜索引擎解耦客户端：统一封装 Firecrawl / Tavily / Exa / Brave Search / SearXNG，
/// 支持主备自动故障回退。请求构建与响应解析为纯静态函数，便于单测全覆盖。
struct MultiSearchClient: Sendable {
    let config: WebSearchConfig
    let apiKeys: [WebSearchEngine: String]

    /// 执行搜索：先走 `config.engine`，失败时若配置了不同的 `config.fallbackEngine` 则自动故障回退。
    func search(query: String, limit: Int? = nil) async throws -> MultiSearchResponse {
        let count = max(1, min(limit ?? config.resultLimit, 50))
        let primary = config.engine

        do {
            let hits = try await searchSingle(engine: primary, query: query, limit: count)
            return MultiSearchResponse(hits: hits, usedEngine: primary, didFallback: false)
        } catch let primaryError {
            guard let fallback = config.fallbackEngine,
                  fallback != primary,
                  Self.canAttempt(engine: fallback, config: config, apiKeys: apiKeys) else {
                throw primaryError
            }
            let fallbackHits = try await searchSingle(engine: fallback, query: query, limit: count)
            return MultiSearchResponse(hits: fallbackHits, usedEngine: fallback, didFallback: true)
        }
    }

    /// 针对单个指定引擎发起检索（也供设置页连通测试调用）。
    func searchSingle(engine: WebSearchEngine, query: String, limit: Int) async throws -> [WebSearchHit] {
        let baseURL = config.resolvedBaseURL(for: engine)
        let key = apiKeys[engine]
        let req = try Self.buildRequest(
            engine: engine,
            baseURL: baseURL,
            apiKey: key,
            query: query,
            limit: limit
        )
        let (data, response) = try await URLSession.shared.data(for: req)
        if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
            let body = String(data: data, encoding: .utf8) ?? ""
            throw LLMError.httpError(status: http.statusCode, body: "[\(engine.shortName)] \(body)")
        }
        return try Self.parseResponse(engine: engine, data: data, limit: limit)
    }

    static func canAttempt(
        engine: WebSearchEngine,
        config: WebSearchConfig,
        apiKeys: [WebSearchEngine: String]
    ) -> Bool {
        let base = config.resolvedBaseURL(for: engine).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !base.isEmpty else { return false }
        if !engine.requiresAPIKey { return true }
        return !(apiKeys[engine]?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    // MARK: - 纯静态请求构建（便于单测）

    static func buildRequest(
        engine: WebSearchEngine,
        baseURL: String,
        apiKey: String?,
        query: String,
        limit: Int
    ) throws -> URLRequest {
        let trimmedBase = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedBase.isEmpty else { throw LLMError.badURL(baseURL) }
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQuery.isEmpty else { throw LLMError.decoding("搜索关键词为空") }
        let clampedLimit = max(1, min(limit, 100))
        let trimmedKey = apiKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""

        if engine.requiresAPIKey && trimmedKey.isEmpty {
            throw LLMError.decoding("\(engine.shortName) 未配置 API Key")
        }

        switch engine {
        case .firecrawl:
            let urlString = joinURL(trimmedBase, "/v1/search")
            guard let url = URL(string: urlString) else { throw LLMError.badURL(urlString) }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "query": trimmedQuery,
                "limit": clampedLimit
            ])
            req.timeoutInterval = 30
            return req

        case .tavily:
            let urlString = joinURL(trimmedBase, "/search")
            guard let url = URL(string: urlString) else { throw LLMError.badURL(urlString) }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "api_key": trimmedKey,
                "query": trimmedQuery,
                "max_results": min(clampedLimit, 20),
                "search_depth": "basic"
            ])
            req.timeoutInterval = 30
            return req

        case .exa:
            let urlString = joinURL(trimmedBase, "/search")
            guard let url = URL(string: urlString) else { throw LLMError.badURL(urlString) }
            var req = URLRequest(url: url)
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.setValue(trimmedKey, forHTTPHeaderField: "x-api-key")
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "query": trimmedQuery,
                "numResults": min(clampedLimit, 25),
                "contents": [
                    "text": ["maxCharacters": 600]
                ]
            ])
            req.timeoutInterval = 30
            return req

        case .brave:
            let endpoint = joinURL(trimmedBase, "/res/v1/web/search")
            guard var comps = URLComponents(string: endpoint) else { throw LLMError.badURL(endpoint) }
            comps.queryItems = [
                URLQueryItem(name: "q", value: trimmedQuery),
                URLQueryItem(name: "count", value: "\(min(clampedLimit, 20))")
            ]
            guard let url = comps.url else { throw LLMError.badURL(endpoint) }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            req.setValue(trimmedKey, forHTTPHeaderField: "X-Subscription-Token")
            req.timeoutInterval = 30
            return req

        case .searxng:
            let endpoint = joinURL(trimmedBase, "/search")
            guard var comps = URLComponents(string: endpoint) else { throw LLMError.badURL(endpoint) }
            comps.queryItems = [
                URLQueryItem(name: "q", value: trimmedQuery),
                URLQueryItem(name: "format", value: "json"),
                URLQueryItem(name: "safesearch", value: "0")
            ]
            guard let url = comps.url else { throw LLMError.badURL(endpoint) }
            var req = URLRequest(url: url)
            req.httpMethod = "GET"
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if !trimmedKey.isEmpty {
                req.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            req.timeoutInterval = 25
            return req
        }
    }

    // MARK: - 纯静态响应解析（便于单测）

    static func parseResponse(engine: WebSearchEngine, data: Data, limit: Int) throws -> [WebSearchHit] {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw LLMError.decoding("\(engine.shortName): 非 JSON 响应")
        }

        let maxCount = max(1, limit)

        switch engine {
        case .firecrawl:
            if let success = json["success"] as? Bool, success == false {
                let msg = (json["error"] as? String) ?? "Firecrawl 失败"
                throw LLMError.httpError(status: -1, body: msg)
            }
            let raw = (json["data"] as? [[String: Any]]) ?? []
            return raw.prefix(maxCount).compactMap { item in
                guard let url = item["url"] as? String, !url.isEmpty else { return nil }
                let title = (item["title"] as? String) ?? url
                let desc = (item["description"] as? String) ?? (item["content"] as? String) ?? ""
                return WebSearchHit(title: title, url: url, snippet: desc, engine: .firecrawl)
            }

        case .tavily:
            let raw = (json["results"] as? [[String: Any]]) ?? []
            return raw.prefix(maxCount).compactMap { item in
                guard let url = item["url"] as? String, !url.isEmpty else { return nil }
                let title = (item["title"] as? String) ?? url
                let desc = (item["content"] as? String) ?? (item["snippet"] as? String) ?? ""
                return WebSearchHit(title: title, url: url, snippet: desc, engine: .tavily)
            }

        case .exa:
            let raw = (json["results"] as? [[String: Any]]) ?? []
            return raw.prefix(maxCount).compactMap { item in
                guard let url = item["url"] as? String, !url.isEmpty else { return nil }
                let title = (item["title"] as? String) ?? url
                let highlights = (item["highlights"] as? [String])?.joined(separator: " … ")
                let text = (item["text"] as? String) ?? highlights ?? ""
                return WebSearchHit(title: title, url: url, snippet: String(text.prefix(600)), engine: .exa)
            }

        case .brave:
            let webObj = (json["web"] as? [String: Any]) ?? [:]
            let raw = (webObj["results"] as? [[String: Any]]) ?? []
            return raw.prefix(maxCount).compactMap { item in
                guard let url = item["url"] as? String, !url.isEmpty else { return nil }
                let title = (item["title"] as? String) ?? url
                let desc = (item["description"] as? String) ?? ""
                return WebSearchHit(title: title, url: url, snippet: desc, engine: .brave)
            }

        case .searxng:
            let raw = (json["results"] as? [[String: Any]]) ?? []
            return raw.prefix(maxCount).compactMap { item in
                guard let url = item["url"] as? String, !url.isEmpty else { return nil }
                let title = (item["title"] as? String) ?? url
                let desc = (item["content"] as? String) ?? (item["snippet"] as? String) ?? ""
                return WebSearchHit(title: title, url: url, snippet: desc, engine: .searxng)
            }
        }
    }
}
