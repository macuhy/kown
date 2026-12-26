import Foundation

/// 预置 MCP Server 商店目录项（一键添加到 MCP 连接中心）。
struct MCPCatalogPreset: Identifiable, Hashable, Sendable {
    let id: String
    let name: String
    let category: String
    let summary: String
    let symbol: String
    let transport: MCPTransport
    let requiresMacOS: Bool
    /// 提示用户需要填写的敏感字段（如 GITHUB_PERSONAL_ACCESS_TOKEN）。
    let secretHint: String?

    func makeServerConfig() -> MCPServerConfig {
        MCPServerConfig(
            name: name,
            enabled: true,
            transport: transport,
            presetID: id
        )
    }
}

/// MCP 连接中心 2.0 内置预置目录。
enum MCPCatalogPresets {
    static let all: [MCPCatalogPreset] = [
        MCPCatalogPreset(
            id: "filesystem",
            name: "Filesystem",
            category: "本地文件",
            summary: "安全读写指定本地目录内的文件与目录结构。",
            symbol: "folder.fill",
            transport: .stdio(
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-filesystem", NSHomeDirectory() + "/Desktop"],
                env: [:]
            ),
            requiresMacOS: true,
            secretHint: nil
        ),
        MCPCatalogPreset(
            id: "github",
            name: "GitHub",
            category: "开发协作",
            summary: "查询与操作仓库、Issues、PR、代码检索与提交记录。",
            symbol: "chevron.left.forwardslash.chevron.right",
            transport: .stdio(
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-github"],
                env: ["GITHUB_PERSONAL_ACCESS_TOKEN": ""]
            ),
            requiresMacOS: true,
            secretHint: "请填入 GITHUB_PERSONAL_ACCESS_TOKEN（自动存入 Keychain）"
        ),
        MCPCatalogPreset(
            id: "fetch",
            name: "Fetch",
            category: "网页抓取",
            summary: "抓取远程网页并转换为便于模型阅读的 Markdown 内容。",
            symbol: "globe",
            transport: .stdio(
                command: "uvx",
                args: ["mcp-server-fetch"],
                env: [:]
            ),
            requiresMacOS: true,
            secretHint: nil
        ),
        MCPCatalogPreset(
            id: "memory",
            name: "Memory Graph",
            category: "知识记忆",
            summary: "基于本地知识图谱持久化实体、关系与跨会话观察记录。",
            symbol: "brain.head.profile",
            transport: .stdio(
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-memory"],
                env: [:]
            ),
            requiresMacOS: true,
            secretHint: nil
        ),
        MCPCatalogPreset(
            id: "sqlite",
            name: "SQLite",
            category: "数据库",
            summary: "直接查询、建表与分析本地 SQLite 数据库文件。",
            symbol: "cylinder.split.1x2.fill",
            transport: .stdio(
                command: "uvx",
                args: ["mcp-server-sqlite", "--db-path", NSHomeDirectory() + "/data.db"],
                env: [:]
            ),
            requiresMacOS: true,
            secretHint: nil
        ),
        MCPCatalogPreset(
            id: "brave-search",
            name: "Brave Search",
            category: "联网搜索",
            summary: "通过 Brave Search API 执行实时网页与本地商户检索。",
            symbol: "magnifyingglass.circle.fill",
            transport: .stdio(
                command: "npx",
                args: ["-y", "@modelcontextprotocol/server-brave-search"],
                env: ["BRAVE_API_KEY": ""]
            ),
            requiresMacOS: true,
            secretHint: "请填入 BRAVE_API_KEY（自动存入 Keychain）"
        ),
        MCPCatalogPreset(
            id: "linear",
            name: "Linear",
            category: "项目管理",
            summary: "远程连接 Linear MCP，检索与更新 Issue、项目和里程碑。",
            symbol: "checklist",
            transport: .http(
                url: "https://mcp.linear.app/sse",
                headers: ["Authorization": "Bearer "]
            ),
            requiresMacOS: false,
            secretHint: "请补充 Authorization Bearer Token（自动存入 Keychain）"
        ),
        MCPCatalogPreset(
            id: "playwright",
            name: "Playwright",
            category: "浏览器自动化",
            summary: "驱动真实无头/有头浏览器完成页面操作、截图与结构化采集。",
            symbol: "safari.fill",
            transport: .stdio(
                command: "npx",
                args: ["-y", "@playwright/mcp@latest"],
                env: [:]
            ),
            requiresMacOS: true,
            secretHint: nil
        )
    ]

    /// 当前平台可用的预置项（iOS 自动过滤 stdio）。
    static var availableForCurrentPlatform: [MCPCatalogPreset] {
        #if os(macOS)
        return all
        #else
        return all.filter { !$0.requiresMacOS }
        #endif
    }
}

/// 粘贴导入 `claude_desktop_config.json` / Cursor `.mcp.json` / VS Code `mcp.json` 的解析器。
enum MCPConfigImporter {
    enum ImportError: Error, LocalizedError, Equatable {
        case emptyInput
        case invalidJSON
        case noServersFound

        var errorDescription: String? {
            switch self {
            case .emptyInput:
                return "请先粘贴 JSON 配置内容。"
            case .invalidJSON:
                return "配置不是有效的 JSON 对象，请检查括号与逗号。"
            case .noServersFound:
                return "未在配置中识别到可导入的 MCP server（需包含 command 或 url）。"
            }
        }
    }

    /// 解析主流 MCP 客户端配置文件，返回可直接入库的 `[MCPServerConfig]`。
    /// 支持格式：
    /// 1. Claude Desktop / Cursor: `{ "mcpServers": { "name": { "command": "...", "args": [...], "env": {...} } } }`
    /// 2. VS Code: `{ "servers": { "name": { "type": "http"|"stdio", ... } } }`
    /// 3. 直接映射: `{ "name": { "command": "..." } }` 或 `{ "name": { "url": "https://..." } }`
    static func parse(_ jsonText: String) throws -> [MCPServerConfig] {
        let trimmed = jsonText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw ImportError.emptyInput }
        guard let data = trimmed.data(using: .utf8),
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ImportError.invalidJSON
        }

        let serverDict: [String: Any]
        if let wrapped = root["mcpServers"] as? [String: Any] {
            serverDict = wrapped
        } else if let wrapped = root["servers"] as? [String: Any] {
            serverDict = wrapped
        } else {
            serverDict = root
        }

        var configs: [MCPServerConfig] = []
        for name in serverDict.keys.sorted() {
            guard let spec = serverDict[name] as? [String: Any] else { continue }
            guard let transport = parseTransport(spec) else { continue }

            let disabledFlag = (spec["disabled"] as? Bool) ?? false
            let enabledFlag = (spec["enabled"] as? Bool) ?? !disabledFlag
            let disabledTools = Set((spec["disabledTools"] as? [String]) ?? [])

            configs.append(MCPServerConfig(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                enabled: enabledFlag,
                transport: transport,
                disabledTools: disabledTools
            ))
        }

        guard !configs.isEmpty else { throw ImportError.noServersFound }
        return configs
    }

    private static func parseTransport(_ spec: [String: Any]) -> MCPTransport? {
        // 优先识别远程 HTTP / SSE（支持 url / serverUrl / httpUrl / endpoint）
        let urlCandidate = (spec["url"] as? String)
            ?? (spec["serverUrl"] as? String)
            ?? (spec["httpUrl"] as? String)
            ?? (spec["endpoint"] as? String)
        if let rawURL = urlCandidate?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawURL.isEmpty {
            let headers = stringMap(spec["headers"])
            return .http(url: rawURL, headers: headers)
        }

        // 识别本地 stdio（command + 可选 args / env）
        if let rawCommand = (spec["command"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !rawCommand.isEmpty {
            let args: [String]
            if let arr = spec["args"] as? [String] {
                args = arr
            } else if let arr = spec["args"] as? [Any] {
                args = arr.map { String(describing: $0) }
            } else {
                args = []
            }
            let env = stringMap(spec["env"])
            return .stdio(command: rawCommand, args: args, env: env)
        }

        return nil
    }

    private static func stringMap(_ value: Any?) -> [String: String] {
        guard let dict = value as? [String: Any] else { return [:] }
        var out: [String: String] = [:]
        for (k, v) in dict {
            let key = k.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !key.isEmpty else { continue }
            if let s = v as? String {
                out[key] = s
            } else {
                out[key] = String(describing: v)
            }
        }
        return out
    }
}
