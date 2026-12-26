import Foundation

/// 连接池中缓存的单台 MCP Server 活跃连接快照。
struct PooledMCPServer: Sendable {
    let server: MCPServerConfig
    let connection: MCPConnection
    let tools: [LLMTool]
    let routes: [String: String]
    let resources: [MCPResourceDescriptor]
    let reused: Bool
}

/// MCP 持久连接池：跨多轮对话复用活跃的 stdio / HTTP 连接，告别每条消息冷启动 `npx`。
/// 支持：
/// - 配置变更指纹校验（URL / command / args / env / headers 变化自动重建连接）
/// - 闲置超时自动回收（默认 300 秒）
/// - 断线自动重连并重试一次（应对子进程崩溃或远端会话过期）
actor MCPConnectionPool {
    static let shared = MCPConnectionPool()

    private struct Entry {
        let server: MCPServerConfig
        let fingerprint: Int
        let connection: MCPConnection
        var tools: [LLMTool]
        var routes: [String: String]
        var resources: [MCPResourceDescriptor]
        var lastUsedAt: Date
    }

    private var entries: [UUID: Entry] = [:]
    private let idleTimeout: TimeInterval

    init(idleTimeout: TimeInterval = 300) {
        self.idleTimeout = idleTimeout
    }

    /// 当前池中活跃的 server 数量（供设置页状态胶囊展示与单测断言）。
    var activeServerCount: Int {
        entries.count
    }

    /// 当前池中活跃的 server ID 集合。
    var activeServerIDs: Set<UUID> {
        Set(entries.keys)
    }

    /// 获取或建立指定 server 的活跃连接。命中且存活时零冷启动复用。
    func acquire(
        server: MCPServerConfig,
        forceRefresh: Bool = false,
        timeoutSeconds: Double = 25
    ) async throws -> PooledMCPServer {
        await evictIdleConnections()
        let fp = server.transportFingerprint

        if !forceRefresh, var existing = entries[server.id], existing.fingerprint == fp {
            if await existing.connection.isAlive {
                existing.lastUsedAt = Date()
                entries[server.id] = existing
                return PooledMCPServer(
                    server: server,
                    connection: existing.connection,
                    tools: existing.tools,
                    routes: existing.routes,
                    resources: existing.resources,
                    reused: true
                )
            } else {
                await existing.connection.close()
                entries.removeValue(forKey: server.id)
            }
        } else if let stale = entries.removeValue(forKey: server.id) {
            await stale.connection.close()
        }

        let conn = MCPConnection(config: server)
        do {
            let (tools, routes) = try await withTimeout(seconds: timeoutSeconds) {
                try await conn.connectAndListTools()
            }
            // resources/list 属于可选能力，不支持或超时时静默降级为空列表，不影响工具可用性。
            let resources: [MCPResourceDescriptor] = (try? await withTimeout(seconds: 6) {
                try await conn.listResources()
            }) ?? []

            let entry = Entry(
                server: server,
                fingerprint: fp,
                connection: conn,
                tools: tools,
                routes: routes,
                resources: resources,
                lastUsedAt: Date()
            )
            entries[server.id] = entry
            return PooledMCPServer(
                server: server,
                connection: conn,
                tools: tools,
                routes: routes,
                resources: resources,
                reused: false
            )
        } catch {
            await conn.close()
            throw error
        }
    }

    /// 通过连接池执行一次工具调用；遇到断线/进程崩溃时自动重连并重试一次。
    func callTool(
        server: MCPServerConfig,
        originalName: String,
        argumentsJSON: String,
        timeoutSeconds: Double = 60
    ) async throws -> (content: String, isError: Bool) {
        let first = try await acquire(server: server)
        do {
            let result = try await withTimeout(seconds: timeoutSeconds) {
                try await first.connection.call(originalName: originalName, argumentsJSON: argumentsJSON)
            }
            touch(serverID: server.id)
            return result
        } catch {
            // 连接断开或子进程意外退出时驱逐旧连接并重连重试一次。
            await invalidate(serverID: server.id)
            let refreshed = try await acquire(server: server, forceRefresh: true)
            let result = try await withTimeout(seconds: timeoutSeconds) {
                try await refreshed.connection.call(originalName: originalName, argumentsJSON: argumentsJSON)
            }
            touch(serverID: server.id)
            return result
        }
    }

    /// 拉取指定 server 的 MCP resources 列表。
    func listResources(server: MCPServerConfig, timeoutSeconds: Double = 15) async throws -> [MCPResourceDescriptor] {
        let pooled = try await acquire(server: server)
        let list = try await withTimeout(seconds: timeoutSeconds) {
            try await pooled.connection.listResources()
        }
        if var entry = entries[server.id] {
            entry.resources = list
            entry.lastUsedAt = Date()
            entries[server.id] = entry
        }
        return list
    }

    /// 读取指定 server 的某个 MCP resource（断线自动重连一次）。
    func readResource(
        server: MCPServerConfig,
        uri: String,
        timeoutSeconds: Double = 30
    ) async throws -> [MCPResourceContent] {
        let first = try await acquire(server: server)
        do {
            let contents = try await withTimeout(seconds: timeoutSeconds) {
                try await first.connection.readResource(uri: uri)
            }
            touch(serverID: server.id)
            return contents
        } catch {
            await invalidate(serverID: server.id)
            let refreshed = try await acquire(server: server, forceRefresh: true)
            let contents = try await withTimeout(seconds: timeoutSeconds) {
                try await refreshed.connection.readResource(uri: uri)
            }
            touch(serverID: server.id)
            return contents
        }
    }

    /// 回收超过 `idleTimeout` 未使用的连接。
    func evictIdleConnections(now: Date = Date()) async {
        let expiredIDs = entries.compactMap { id, entry -> UUID? in
            now.timeIntervalSince(entry.lastUsedAt) >= idleTimeout ? id : nil
        }
        for id in expiredIDs {
            if let entry = entries.removeValue(forKey: id) {
                await entry.connection.close()
            }
        }
    }

    /// 显式失效并关闭指定 server 的池化连接（用于编辑/禁用/删除 server 后）。
    func invalidate(serverID: UUID) async {
        if let entry = entries.removeValue(forKey: serverID) {
            await entry.connection.close()
        }
    }

    /// 关闭并清空所有池化连接。
    func closeAll() async {
        let all = Array(entries.values)
        entries.removeAll()
        for entry in all {
            await entry.connection.close()
        }
    }

    /// 测试辅助：为指定 server 注入模拟的 lastUsedAt 时间，验证闲置回收策略。
    func setLastUsedAtForTesting(_ date: Date, serverID: UUID) {
        entries[serverID]?.lastUsedAt = date
    }

    private func touch(serverID: UUID) {
        entries[serverID]?.lastUsedAt = Date()
    }
}
