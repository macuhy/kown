import Foundation

/// 一次用户发送内的 MCP 工具会话快照:持有已连接的 server 连接 + 命名空间化工具列表 + 路由表 + 资源索引。
/// 2.0 升级：底层托管到 `MCPConnectionPool.shared`，跨消息复用活跃连接、支持按 server 细粒度禁用单工具、
/// 支持 MCP `resources/list` 与 `resources/read`，断线自动重连。
struct MCPSession: Sendable {
    /// 工具命名空间前缀:`mcp__<slug>__<tool>`,把 MCP 工具和内建工具区分开,防撞名。
    static let namespacePrefix = "mcp__"
    /// 当 server 暴露 MCP resources 时，自动合成的只读资源读取工具后缀名。
    static let resourceReadToolSuffix = "__read_resource"

    /// slug → 连接。
    let connections: [String: MCPConnection]
    /// 暴露给模型的命名空间化工具(已过滤 `disabledTools`)。
    let tools: [LLMTool]
    /// 命名空间名 → (slug, 原始工具名),供 `callTool` 反查连接 + 还原工具名。
    let routes: [String: (slug: String, original: String)]
    /// slug → server 配置快照（用于经由连接池自动重连调用与资源读取）。
    let servers: [String: MCPServerConfig]
    /// slug → 发现的 MCP resources 列表。
    let resources: [String: [MCPResourceDescriptor]]

    init(
        connections: [String: MCPConnection],
        tools: [LLMTool],
        routes: [String: (slug: String, original: String)],
        servers: [String: MCPServerConfig] = [:],
        resources: [String: [MCPResourceDescriptor]] = [:]
    ) {
        self.connections = connections
        self.tools = tools
        self.routes = routes
        self.servers = servers
        self.resources = resources
    }

    static func isMCPTool(_ name: String) -> Bool { name.hasPrefix(namespacePrefix) }

    /// 按 server 配置过滤被细粒度禁用的工具（纯函数，便于单测）。
    static func filterEnabledTools(
        tools: [LLMTool],
        routes: [String: String],
        disabledTools: Set<String>
    ) -> (tools: [LLMTool], routes: [String: String]) {
        guard !disabledTools.isEmpty else { return (tools, routes) }
        var keptTools: [LLMTool] = []
        var keptRoutes: [String: String] = [:]
        for tool in tools {
            guard let original = routes[tool.name], !disabledTools.contains(original) else { continue }
            keptTools.append(tool)
            keptRoutes[tool.name] = original
        }
        return (keptTools, keptRoutes)
    }

    /// 连接（或从连接池复用）全部已启用 server，聚合工具与资源。
    /// 单个 server 失败只跳过它，不影响其它；全部失败 / 没有 server 返回 nil。
    static func connect(servers: [MCPServerConfig], pool: MCPConnectionPool = .shared) async -> MCPSession? {
        guard !servers.isEmpty else { return nil }
        var connections: [String: MCPConnection] = [:]
        var tools: [LLMTool] = []
        var routes: [String: (slug: String, original: String)] = [:]
        var serverMap: [String: MCPServerConfig] = [:]
        var resourcesMap: [String: [MCPResourceDescriptor]] = [:]

        for server in servers {
            do {
                let pooled = try await pool.acquire(server: server, timeoutSeconds: 25)
                let filtered = filterEnabledTools(
                    tools: pooled.tools,
                    routes: pooled.routes,
                    disabledTools: server.disabledTools
                )

                var serverTools = filtered.tools
                var serverRoutes = filtered.routes

                // 如果 server 暴露了 MCP resources，合成一个只读资源读取工具，方便模型直接读取资源 URI。
                if !pooled.resources.isEmpty {
                    let readToolNS = "\(namespacePrefix)\(server.slug)\(resourceReadToolSuffix)"
                    let syntheticOriginal = "resources/read"
                    if !server.disabledTools.contains(syntheticOriginal), serverRoutes[readToolNS] == nil {
                        let sampleURIs = pooled.resources.prefix(5).map(\.uri).joined(separator: ", ")
                        serverTools.append(LLMTool(
                            name: readToolNS,
                            description: "Read a resource exposed by MCP server '\(server.name)'. Available URIs include: \(sampleURIs)",
                            parameters: ToolParameters(
                                properties: [
                                    "uri": ToolParameterSchema(
                                        type: "string",
                                        description: "The MCP resource URI to read."
                                    )
                                ],
                                required: ["uri"]
                            )
                        ))
                        serverRoutes[readToolNS] = syntheticOriginal
                    }
                    resourcesMap[server.slug] = pooled.resources
                }

                guard !serverTools.isEmpty || !pooled.resources.isEmpty else { continue }
                connections[server.slug] = pooled.connection
                serverMap[server.slug] = server
                tools.append(contentsOf: serverTools)
                for (ns, original) in serverRoutes {
                    routes[ns] = (slug: server.slug, original: original)
                }
            } catch {
                // 单个 server 连不上 / 没工具:静默跳过,不打断本次发送。
            }
        }
        guard !connections.isEmpty else { return nil }
        return MCPSession(
            connections: connections,
            tools: tools,
            routes: routes,
            servers: serverMap,
            resources: resourcesMap
        )
    }

    /// 读取指定 server 暴露的 MCP resource。
    func readResource(
        slug: String,
        uri: String,
        pool: MCPConnectionPool = .shared
    ) async throws -> [MCPResourceContent] {
        if let server = servers[slug] {
            return try await pool.readResource(server: server, uri: uri)
        }
        guard let conn = connections[slug] else {
            throw LLMError.decoding("未知 MCP server: \(slug)")
        }
        return try await withTimeout(seconds: 30) {
            try await conn.readResource(uri: uri)
        }
    }

    /// 执行一次 MCP 工具调用(`call.name` 是命名空间名)。失败返回 isError 的 ToolResult,绝不抛错。
    func callTool(_ call: ToolCall, pool: MCPConnectionPool = .shared) async -> ToolResult {
        guard let route = routes[call.name], let conn = connections[route.slug] else {
            return ToolResult(callID: call.id, name: call.name,
                              content: #"{"error":"unknown MCP tool"}"#,
                              summary: "⚠ 未知 MCP 工具: \(call.name)", isError: true)
        }

        // 合成的 MCP resource 读取工具路由到 resources/read
        if route.original == "resources/read" {
            let args = (try? JSONSerialization.jsonObject(with: Data(call.argumentsJSON.utf8)) as? [String: Any]) ?? [:]
            guard let uri = (args["uri"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines), !uri.isEmpty else {
                return ToolResult(callID: call.id, name: call.name,
                                  content: #"{"error":"missing resource uri"}"#,
                                  summary: "⚠ 缺少资源 URI", isError: true)
            }
            do {
                let items = try await readResource(slug: route.slug, uri: uri, pool: pool)
                let joined = items.map(\.text).joined(separator: "\n\n")
                return ToolResult(callID: call.id, name: call.name,
                                  content: joined.isEmpty ? "(empty resource)" : joined,
                                  summary: "✓ 已读取资源 \(uri)",
                                  isError: false)
            } catch {
                let msg = error.localizedDescription
                return ToolResult(callID: call.id, name: call.name,
                                  content: "{\"error\":\"\(msg)\"}",
                                  summary: "⚠ 读取资源失败: \(msg)", isError: true)
            }
        }

        do {
            let (content, isError): (String, Bool)
            if let server = servers[route.slug] {
                (content, isError) = try await pool.callTool(
                    server: server,
                    originalName: route.original,
                    argumentsJSON: call.argumentsJSON,
                    timeoutSeconds: 60
                )
            } else {
                (content, isError) = try await withTimeout(seconds: 60) {
                    try await conn.call(originalName: route.original, argumentsJSON: call.argumentsJSON)
                }
            }
            let summary = isError
                ? "⚠ \(route.original) 失败"
                : "✓ \(route.original)"
            return ToolResult(callID: call.id, name: call.name, content: content,
                              summary: summary, isError: isError)
        } catch {
            let msg = error.localizedDescription
            return ToolResult(callID: call.id, name: call.name,
                              content: "{\"error\":\"\(msg)\"}",
                              summary: "⚠ \(route.original): \(msg)", isError: true)
        }
    }

    /// 结束本次发送会话时触发闲置连接回收，但保留活跃池化连接供后续对话零冷启动复用。
    func closeAll() async {
        await MCPConnectionPool.shared.evictIdleConnections()
    }

    /// 显式强制断开本会话涉及的所有连接（含连接池缓存）。
    func forceCloseAll(pool: MCPConnectionPool = .shared) async {
        for server in servers.values {
            await pool.invalidate(serverID: server.id)
        }
        for conn in connections.values {
            await conn.close()
        }
    }
}
