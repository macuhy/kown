import Foundation

/// 支持的联网搜索引擎（多引擎解耦 + 支持主备故障自动回退）。
enum WebSearchEngine: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case firecrawl
    case tavily
    case exa
    case brave
    case searxng

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .firecrawl: return "Firecrawl"
        case .tavily:    return "Tavily"
        case .exa:       return "Exa"
        case .brave:     return "Brave Search"
        case .searxng:   return "SearXNG（自建免费）"
        }
    }

    var shortName: String {
        switch self {
        case .firecrawl: return "Firecrawl"
        case .tavily:    return "Tavily"
        case .exa:       return "Exa"
        case .brave:     return "Brave"
        case .searxng:   return "SearXNG"
        }
    }

    var defaultBaseURL: String {
        switch self {
        case .firecrawl: return "https://api.firecrawl.dev"
        case .tavily:    return "https://api.tavily.com"
        case .exa:       return "https://api.exa.ai"
        case .brave:     return "https://api.search.brave.com"
        case .searxng:   return "http://localhost:8080"
        }
    }

    /// SearXNG 自建实例无需 API Key 即可直接使用。
    var requiresAPIKey: Bool {
        self != .searxng
    }

    var keyPlaceholder: String {
        switch self {
        case .firecrawl: return "fc-..."
        case .tavily:    return "tvly-..."
        case .exa:       return "exa-..."
        case .brave:     return "BSA..."
        case .searxng:   return "可选：私有实例 Bearer Token（留空免 Key）"
        }
    }

    var keyHint: String {
        switch self {
        case .firecrawl:
            return "到 firecrawl.dev 注册账号后，在 Dashboard → API Keys 复制 fc- 开头的 Key。"
        case .tavily:
            return "到 app.tavily.com 获取 tvly- 开头的 API Key（每月提供免费额度，专为 AI 检索优化）。"
        case .exa:
            return "到 dashboard.exa.ai 获取 API Key，擅长神经语义检索与高质量技术/研究资料。"
        case .brave:
            return "到 api.search.brave.com 申请 Subscription Token，提供独立索引与实时网页检索。"
        case .searxng:
            return "自建开源元搜索引擎（如 Docker 运行 searxng），确保 settings.yml 开启 formats: [html, json]，无需任何 API Key。"
        }
    }

    var symbol: String {
        switch self {
        case .firecrawl: return "flame.fill"
        case .tavily:    return "sparkle.magnifyingglass"
        case .exa:       return "brain"
        case .brave:     return "shield.lefthalf.filled"
        case .searxng:   return "server.rack"
        }
    }
}

/// 联网搜索配置(非密钥部分)。向后兼容旧版仅含 `enabled`/`baseURL`/`resultLimit` 的 JSON。
struct WebSearchConfig: Codable, Hashable, Sendable {
    /// 全局开关 — 关闭时,即使输入栏 🌐 被打开也不会注入工具。
    var enabled: Bool
    /// Firecrawl API base,例如 https://api.firecrawl.dev（保留字段确保既有调用方零修改兼容）。
    var baseURL: String
    /// 搜索拉取条数上限。
    var resultLimit: Int
    /// 主搜索引擎（默认 `.firecrawl`）。
    var engine: WebSearchEngine
    /// 可选备用搜索引擎：主引擎请求失败时自动回退。
    var fallbackEngine: WebSearchEngine?
    /// 各引擎自定义 Base URL（key 为 `WebSearchEngine.rawValue`）。
    var engineBaseURLs: [String: String]

    init(
        enabled: Bool,
        baseURL: String,
        resultLimit: Int,
        engine: WebSearchEngine = .firecrawl,
        fallbackEngine: WebSearchEngine? = nil,
        engineBaseURLs: [String: String] = [:]
    ) {
        self.enabled = enabled
        self.baseURL = baseURL
        self.resultLimit = resultLimit
        self.engine = engine
        self.fallbackEngine = fallbackEngine
        self.engineBaseURLs = engineBaseURLs
    }

    enum CodingKeys: String, CodingKey {
        case enabled, baseURL, resultLimit, engine, fallbackEngine, engineBaseURLs
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.baseURL = try c.decodeIfPresent(String.self, forKey: .baseURL) ?? WebSearchEngine.firecrawl.defaultBaseURL
        self.resultLimit = try c.decodeIfPresent(Int.self, forKey: .resultLimit) ?? 5
        self.engine = try c.decodeIfPresent(WebSearchEngine.self, forKey: .engine) ?? .firecrawl
        self.fallbackEngine = try c.decodeIfPresent(WebSearchEngine.self, forKey: .fallbackEngine)
        self.engineBaseURLs = try c.decodeIfPresent([String: String].self, forKey: .engineBaseURLs) ?? [:]
    }

    /// 解析指定引擎实际使用的 Base URL。
    func resolvedBaseURL(for target: WebSearchEngine) -> String {
        if target == .firecrawl {
            let direct = baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            if !direct.isEmpty { return direct }
        }
        if let custom = engineBaseURLs[target.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return target.defaultBaseURL
    }

    /// 更新指定引擎的 Base URL（Firecrawl 同步回写 `baseURL` 保持向后兼容）。
    mutating func setBaseURL(_ url: String, for target: WebSearchEngine) {
        engineBaseURLs[target.rawValue] = url
        if target == .firecrawl {
            baseURL = url
        }
    }

    static let defaultConfig = WebSearchConfig(
        enabled: false,
        baseURL: "https://api.firecrawl.dev",
        resultLimit: 5,
        engine: .firecrawl,
        fallbackEngine: nil,
        engineBaseURLs: [:]
    )
}

@MainActor
enum WebSearchConfigStore {
    private static var configURL: URL {
        Platform.syncedDataDir.appendingPathComponent("web_search.json")
    }

    static func load() -> WebSearchConfig {
        guard let data = try? Data(contentsOf: configURL),
              let cfg = try? JSONDecoder().decode(WebSearchConfig.self, from: data)
        else { return .defaultConfig }
        return cfg
    }

    static func save(_ cfg: WebSearchConfig) {
        guard let data = try? JSONEncoder().encode(cfg) else { return }
        try? data.write(to: configURL, options: .atomic)
    }
}

/// 搜索引擎 API Key 管理（走 `KeychainStore` secret-store facade，固定 UUID，避免与 provider id 冲突）。
@MainActor
enum WebSearchKey {
    /// Firecrawl 既有固定 UUID（保持不变，保证历史密钥与既有单测 100% 兼容）。
    static let id = UUID(uuidString: "D8A6E1F7-9C4B-4F3A-B521-7E2C18A3F940")!

    private static let tavilyID  = UUID(uuidString: "A4B7C2D1-6E8F-4A12-9C34-5D6E7F8091A2")!
    private static let exaID     = UUID(uuidString: "B5C8D3E2-7F9A-4B23-8D45-6E7F8091A2B3")!
    private static let braveID   = UUID(uuidString: "C6D9E4F3-8A0B-4C34-9E56-7F8091A2B3C4")!
    private static let searxngID = UUID(uuidString: "D7E0F5A4-9B1C-4D45-8F67-8091A2B3C4D5")!

    static func id(for engine: WebSearchEngine) -> UUID {
        switch engine {
        case .firecrawl: return id
        case .tavily:    return tavilyID
        case .exa:       return exaID
        case .brave:     return braveID
        case .searxng:   return searxngID
        }
    }

    // MARK: - 既有 Firecrawl 快捷接口（向后兼容）

    static func save(_ key: String) throws {
        try KeychainStore.save(id: id, apiKey: key)
    }

    static func load() throws -> String {
        try KeychainStore.load(id: id)
    }

    static func hasKey() -> Bool {
        if KeychainStore.hasKey(id: id) { return true }
        let cfg = WebSearchConfigStore.load()
        return isReady(config: cfg)
    }

    static func delete() {
        KeychainStore.delete(id: id)
    }

    // MARK: - 多引擎 Key 接口

    static func save(_ key: String, for engine: WebSearchEngine) throws {
        try KeychainStore.save(id: id(for: engine), apiKey: key)
    }

    static func load(for engine: WebSearchEngine) throws -> String {
        try KeychainStore.load(id: id(for: engine))
    }

    static func hasKey(for engine: WebSearchEngine) -> Bool {
        KeychainStore.hasKey(id: id(for: engine))
    }

    static func delete(for engine: WebSearchEngine) {
        KeychainStore.delete(id: id(for: engine))
    }

    static func loadAllKeys() -> [WebSearchEngine: String] {
        var out: [WebSearchEngine: String] = [:]
        for engine in WebSearchEngine.allCases {
            if let key = try? load(for: engine), !key.isEmpty {
                out[engine] = key
            }
        }
        return out
    }

    static func isEngineReady(_ engine: WebSearchEngine, config: WebSearchConfig) -> Bool {
        if !engine.requiresAPIKey {
            return !config.resolvedBaseURL(for: engine).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        return hasKey(for: engine)
    }

    static func isReady(config: WebSearchConfig) -> Bool {
        if isEngineReady(config.engine, config: config) { return true }
        if let fallback = config.fallbackEngine, fallback != config.engine {
            return isEngineReady(fallback, config: config)
        }
        return false
    }
}
