import Foundation

/// 已挂载的 MCP server 配置的持久化与增删改查。
///
/// 2.0 升级：
/// - 敏感 Header（如 `Authorization` / `X-API-Key`）与敏感环境变量（如 `*_API_KEY` / `*_TOKEN` / `*_SECRET`）
///   自动隔离存入 `KeychainStore`，磁盘 `mcp_servers.json` 仅保存脱敏占位符，杜绝明文密钥落盘；
/// - 支持按 Server 细粒度禁用单工具与一键导入 `claude_desktop_config.json` / `.mcp.json`；
/// - 配置更新/禁用/删除时自动驱逐 `MCPConnectionPool.shared` 中的旧连接。
@MainActor
@Observable
final class MCPStore {
    private(set) var servers: [MCPServerConfig] = []

    private let storeURL: URL

    init(storeURL: URL? = nil) {
        if let storeURL {
            self.storeURL = storeURL
        } else {
            let fm = FileManager.default
            let base = (try? fm.url(for: .applicationSupportDirectory,
                                    in: .userDomainMask,
                                    appropriateFor: nil,
                                    create: true))
                ?? fm.temporaryDirectory
            let dir = base.appendingPathComponent("Kown", isDirectory: true)
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
            self.storeURL = dir.appendingPathComponent("mcp_servers.json")
        }
        load()
    }

    /// 已启用的 server —— 发送时只连接这些。
    var enabledServers: [MCPServerConfig] { servers.filter { $0.enabled } }

    @discardableResult
    func add(_ server: MCPServerConfig) -> MCPServerConfig {
        servers.insert(server, at: 0)
        save()
        return server
    }

    func update(_ server: MCPServerConfig) {
        guard let idx = servers.firstIndex(where: { $0.id == server.id }) else { return }
        servers[idx] = server
        save()
        let id = server.id
        Task { await MCPConnectionPool.shared.invalidate(serverID: id) }
    }

    func setEnabled(_ id: UUID, _ enabled: Bool) {
        guard let idx = servers.firstIndex(where: { $0.id == id }) else { return }
        servers[idx].enabled = enabled
        save()
        if !enabled {
            Task { await MCPConnectionPool.shared.invalidate(serverID: id) }
        }
    }

    /// 细粒度开启或禁用某台 server 的单个原始工具（不含 `mcp__<slug>__` 前缀）。
    func setToolEnabled(serverID: UUID, toolName: String, enabled: Bool) {
        guard let idx = servers.firstIndex(where: { $0.id == serverID }) else { return }
        if enabled {
            servers[idx].disabledTools.remove(toolName)
        } else {
            servers[idx].disabledTools.insert(toolName)
        }
        save()
    }

    func remove(_ server: MCPServerConfig) {
        servers.removeAll { $0.id == server.id }
        KeychainStore.delete(id: server.derivedSecretUUID)
        save()
        let id = server.id
        Task { await MCPConnectionPool.shared.invalidate(serverID: id) }
    }

    /// 从粘贴的 `claude_desktop_config.json` / `.mcp.json` 批量导入（同名覆盖配置，其余新增）。
    /// 返回成功导入的 server 数量。
    @discardableResult
    func importFromJSON(_ jsonText: String) throws -> Int {
        let imported = try MCPConfigImporter.parse(jsonText)
        for item in imported {
            if let existingIndex = servers.firstIndex(where: { $0.name.caseInsensitiveCompare(item.name) == .orderedSame }) {
                var merged = item
                merged.id = servers[existingIndex].id
                merged.createdAt = servers[existingIndex].createdAt
                servers[existingIndex] = merged
                let id = merged.id
                Task { await MCPConnectionPool.shared.invalidate(serverID: id) }
            } else {
                servers.insert(item, at: 0)
            }
        }
        save()
        return imported.count
    }

    // MARK: - Keychain 敏感字段脱敏 / 还原（纯函数，便于单测）

    /// 将 server 配置中的敏感 Header / 环境变量抽离成独立字典，并用占位符替代落盘值。
    static func redactForDisk(_ server: MCPServerConfig) -> (sanitized: MCPServerConfig, secrets: [String: String]) {
        var sanitized = server
        var secrets: [String: String] = [:]

        switch server.transport {
        case .http(let url, let headers):
            var cleanHeaders = headers
            for (k, v) in headers where MCPServerConfig.isSensitiveKey(k) {
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != MCPServerConfig.redactedPlaceholder else { continue }
                secrets["header:\(k)"] = v
                cleanHeaders[k] = MCPServerConfig.redactedPlaceholder
            }
            sanitized.transport = .http(url: url, headers: cleanHeaders)

        case .stdio(let command, let args, let env):
            var cleanEnv = env
            for (k, v) in env where MCPServerConfig.isSensitiveKey(k) {
                let trimmed = v.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmed.isEmpty, trimmed != MCPServerConfig.redactedPlaceholder else { continue }
                secrets["env:\(k)"] = v
                cleanEnv[k] = MCPServerConfig.redactedPlaceholder
            }
            sanitized.transport = .stdio(command: command, args: args, env: cleanEnv)
        }

        return (sanitized, secrets)
    }

    /// 用从 Keychain 取回的敏感字典还原内存中的可用配置。
    static func hydrateFromSecrets(_ server: MCPServerConfig, secrets: [String: String]) -> MCPServerConfig {
        guard !secrets.isEmpty else { return server }
        var hydrated = server
        switch server.transport {
        case .http(let url, var headers):
            for (k, v) in headers where v == MCPServerConfig.redactedPlaceholder {
                if let real = secrets["header:\(k)"] {
                    headers[k] = real
                }
            }
            hydrated.transport = .http(url: url, headers: headers)

        case .stdio(let command, let args, var env):
            for (k, v) in env where v == MCPServerConfig.redactedPlaceholder {
                if let real = secrets["env:\(k)"] {
                    env[k] = real
                }
            }
            hydrated.transport = .stdio(command: command, args: args, env: env)
        }
        return hydrated
    }

    // MARK: - 持久化

    private func load() {
        guard let data = try? Data(contentsOf: storeURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let decoded = try? decoder.decode([MCPServerConfig].self, from: data) else { return }

        var needsMigrationSave = false
        var loaded: [MCPServerConfig] = []
        loaded.reserveCapacity(decoded.count)

        for rawServer in decoded {
            // 若旧盘文件仍存有明文敏感字段，检测后在加载结束时自动迁移到 Keychain 并重写脱敏 JSON。
            let (_, plaintextSecrets) = Self.redactForDisk(rawServer)
            if !plaintextSecrets.isEmpty {
                needsMigrationSave = true
            }
            let keychainSecrets = loadSecretsFromKeychain(for: rawServer)
            let hydrated = Self.hydrateFromSecrets(rawServer, secrets: keychainSecrets)
            loaded.append(hydrated)
        }

        servers = loaded
        if needsMigrationSave {
            save()
        }
    }

    private func save() {
        var sanitizedServers: [MCPServerConfig] = []
        sanitizedServers.reserveCapacity(servers.count)

        for server in servers {
            let (sanitized, secrets) = Self.redactForDisk(server)
            sanitizedServers.append(sanitized)
            if secrets.isEmpty {
                KeychainStore.delete(id: server.derivedSecretUUID)
            } else if let encoded = try? JSONEncoder().encode(secrets),
                      let jsonString = String(data: encoded, encoding: .utf8) {
                try? KeychainStore.save(id: server.derivedSecretUUID, apiKey: jsonString)
            }
        }

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(sanitizedServers) else { return }
        try? data.write(to: storeURL, options: .atomic)
    }

    private func loadSecretsFromKeychain(for server: MCPServerConfig) -> [String: String] {
        guard let raw = try? KeychainStore.load(id: server.derivedSecretUUID),
              let data = raw.data(using: .utf8),
              let dict = try? JSONDecoder().decode([String: String].self, from: data) else {
            return [:]
        }
        return dict
    }
}
