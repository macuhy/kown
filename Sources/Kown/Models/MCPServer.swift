import Foundation

/// 一个外部 MCP(Model Context Protocol)server 的配置。
///
/// MCP 让用户把任意第三方工具(数据库 / 浏览器 / Figma / 自建服务……)挂进 Kown:
/// server 通过 `tools/list` 声明它能干什么,模型在工具循环里通过 `tools/call` 调用。
/// 两种传输:远程 `http`(Streamable HTTP / SSE,iOS+macOS 都能用)、本地 `stdio`
/// (用 `Process` 启动一个本地命令,仅 macOS——iOS 沙箱起不了子进程)。
struct MCPServerConfig: Identifiable, Codable, Hashable, Sendable {
    /// 磁盘 JSON 中用于替代敏感字段值的占位符（真实值存放在 KeychainStore）。
    static let redactedPlaceholder = "__KOWN_KEYCHAIN_SECRET__"

    var id: UUID
    /// 展示名,同时作为工具命名空间来源(`mcp__<slug>__<tool>`,防撞内建工具名)。
    var name: String
    var enabled: Bool
    var transport: MCPTransport
    var createdAt: Date
    /// 按 server 细粒度禁用的原始工具名集合（不含 `mcp__<slug>__` 前缀）。
    var disabledTools: Set<String>
    /// 可选预设目录标识（从 MCPCatalogPresets 安装时记录）。
    var presetID: String?

    init(id: UUID = UUID(),
         name: String,
         enabled: Bool = true,
         transport: MCPTransport,
         createdAt: Date = Date(),
         disabledTools: Set<String> = [],
         presetID: String? = nil) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.transport = transport
        self.createdAt = createdAt
        self.disabledTools = disabledTools
        self.presetID = presetID
    }

    enum CodingKeys: String, CodingKey {
        case id, name, enabled, transport, createdAt, disabledTools, presetID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        self.transport = try c.decode(MCPTransport.self, forKey: .transport)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.disabledTools = try c.decodeIfPresent(Set<String>.self, forKey: .disabledTools) ?? []
        self.presetID = try c.decodeIfPresent(String.self, forKey: .presetID)
    }

    /// 命名空间 slug:小写、只留 `[a-z0-9_]`,空则回退到 id 前 6 位。用于工具名前缀。
    var slug: String { Self.makeSlug(name, fallback: id.uuidString) }

    /// 确定性派生的 Keychain UUID（按固定掩码 XOR，保证合法 UUID 且不与 Provider/WebSearch UUID 碰撞）。
    var derivedSecretUUID: UUID {
        var bytes = id.uuid
        let mask: (UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8,
                   UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8, UInt8) = (
            0x4D, 0x43, 0x50, 0x32, 0xA7, 0x5E, 0x19, 0xC3,
            0x81, 0x6F, 0x2B, 0x94, 0xD0, 0x3A, 0x77, 0xE5
        )
        bytes.0 ^= mask.0; bytes.1 ^= mask.1; bytes.2 ^= mask.2; bytes.3 ^= mask.3
        bytes.4 ^= mask.4; bytes.5 ^= mask.5; bytes.6 = (bytes.6 ^ mask.6) & 0x0F | 0x40
        bytes.7 ^= mask.7; bytes.8 = (bytes.8 ^ mask.8) & 0x3F | 0x80; bytes.9 ^= mask.9
        bytes.10 ^= mask.10; bytes.11 ^= mask.11; bytes.12 ^= mask.12; bytes.13 ^= mask.13
        bytes.14 ^= mask.14; bytes.15 ^= mask.15
        return UUID(uuid: bytes)
    }

    /// 传输层指纹：配置变更（URL/headers/command/args/env）时用于驱逐连接池旧连接。
    var transportFingerprint: Int {
        var hasher = Hasher()
        hasher.combine(slug)
        hasher.combine(transport)
        return hasher.finalize()
    }

    /// 是否包含需要 Keychain 隔离保护的敏感 Header 或环境变量。
    var hasSensitiveCredentials: Bool {
        switch transport {
        case .http(_, let headers):
            return headers.contains { Self.isSensitiveKey($0.key) && !$0.value.isEmpty }
        case .stdio(_, _, let env):
            return env.contains { Self.isSensitiveKey($0.key) && !$0.value.isEmpty }
        }
    }

    /// 判断一个 Header 名或环境变量名是否属于敏感凭证字段。
    static func isSensitiveKey(_ key: String) -> Bool {
        let lower = key.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return false }
        let markers = [
            "authorization", "token", "secret", "api_key", "apikey", "api-key",
            "password", "passwd", "credential", "cookie", "bearer", "private_key",
            "access_key", "client_secret", "auth", "pat", "jwt", "_key"
        ]
        if lower == "key" { return true }
        return markers.contains { lower.contains($0) }
    }

    static func makeSlug(_ name: String, fallback: String) -> String {
        let lowered = name.lowercased()
        var out = ""
        for ch in lowered {
            if ch.isLetter || ch.isNumber { out.append(ch) }
            else if ch == " " || ch == "-" || ch == "_" { out.append("_") }
        }
        // 折叠连续下划线
        while out.contains("__") { out = out.replacingOccurrences(of: "__", with: "_") }
        let trimmed = out.trimmingCharacters(in: CharacterSet(charactersIn: "_"))
        if trimmed.isEmpty {
            return "srv" + fallback.lowercased().filter { $0.isLetter || $0.isNumber }.prefix(6)
        }
        return trimmed
    }
}

/// MCP 传输方式。Codable 由编译器自动合成(枚举关联值)。
enum MCPTransport: Codable, Hashable, Sendable {
    /// 远程 Streamable HTTP / SSE 端点。`headers` 用于鉴权(如 Authorization: Bearer …)。
    case http(url: String, headers: [String: String])
    /// 本地 stdio 子进程(仅 macOS)。`command` 经 `/usr/bin/env` 解析 PATH。
    case stdio(command: String, args: [String], env: [String: String])

    var isHTTP: Bool { if case .http = self { return true }; return false }
    var isStdio: Bool { if case .stdio = self { return true }; return false }

    /// 一行人类可读摘要,用于设置页列表。
    var summary: String {
        switch self {
        case .http(let url, _): return url
        case .stdio(let command, let args, _):
            return ([command] + args).joined(separator: " ")
        }
    }
}

/// MCP `resources/list` 返回的单个资源描述符。
struct MCPResourceDescriptor: Identifiable, Codable, Hashable, Sendable {
    var id: String { uri }
    let uri: String
    let name: String
    let description: String?
    let mimeType: String?
}

/// MCP `resources/read` 返回的单个资源内容块。
struct MCPResourceContent: Codable, Hashable, Sendable {
    let uri: String
    let mimeType: String?
    let text: String
}
