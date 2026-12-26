import SwiftUI

/// MCP 连接中心 2.0（设置 ▸ MCP）。
/// 支持：持久连接池状态与重置、预置目录商店一键挂载、`claude_desktop_config.json`/`.mcp.json` 导入、
/// Keychain 敏感凭证隔离、单工具细粒度开关与 MCP Resources 预览。
struct MCPSettingsView: View {
    @Bindable var viewModel: AppViewModel

    private static let tint = Color(red: 0.26, green: 0.54, blue: 0.80)

    struct DiscoveredSnapshot {
        let toolNames: [String]
        let resources: [MCPResourceDescriptor]
        let reusedFromPool: Bool
    }

    enum TestOutcome {
        case success(DiscoveredSnapshot)
        case failure(String)
    }

    @State private var showAdd = false
    @State private var showCatalog = false
    @State private var showImport = false
    @State private var editing: MCPServerConfig?
    /// 测试连接结果:serverID → 发现的工具/资源快照或错误文案。
    @State private var testResults: [UUID: TestOutcome] = [:]
    @State private var expandedServers: Set<UUID> = []
    @State private var testing: Set<UUID> = []
    @State private var poolActiveCount: Int = 0
    @State private var kownServerStatus: String?
    @State private var kownConfigCopied = false
    @State private var importBanner: String?

    private var store: MCPStore { viewModel.mcpStore }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                hero
                if let importBanner {
                    Label(importBanner, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                kownMCPServerCard
                if store.servers.isEmpty {
                    emptyCard
                } else {
                    ForEach(store.servers) { server in
                        serverCard(server)
                    }
                }
                usageCard
            }
            #if os(iOS)
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            #else
            .padding(20)
            #endif
            .frame(maxWidth: 760, alignment: .topLeading)
        }
        .scrollIndicators(.automatic)
        .task {
            poolActiveCount = await MCPConnectionPool.shared.activeServerCount
        }
        .sheet(isPresented: $showAdd) {
            MCPServerEditSheet(server: nil) { store.add($0) }
        }
        .sheet(item: $editing) { server in
            MCPServerEditSheet(server: server) { store.update($0) }
        }
        .sheet(isPresented: $showCatalog) {
            MCPCatalogPresetSheet { preset in
                let config = preset.makeServerConfig()
                store.add(config)
                if preset.secretHint != nil {
                    editing = config
                } else {
                    showImportBanner("已挂载预置 MCP：\(preset.name)")
                }
            }
        }
        .sheet(isPresented: $showImport) {
            MCPConfigImportSheet { jsonText in
                let count = try store.importFromJSON(jsonText)
                showImportBanner("已成功导入 \(count) 个 MCP server（敏感密钥已自动隔离存入 Keychain）")
            }
        }
    }

    private func showImportBanner(_ text: String) {
        withAnimation { importBanner = text }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3.5))
            if importBanner == text {
                withAnimation { importBanner = nil }
            }
        }
    }

    private var kownMCPServerCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 12) {
                    kownServerTitle
                    Spacer(minLength: 10)
                    kownServerActions
                }
                VStack(alignment: .leading, spacing: 10) {
                    kownServerTitle
                    kownServerActions
                }
            }
            Text("把 Kown 自己暴露成 MCP Server，让 Claude Desktop、Cursor、Codex 等外部工具读取会话、检索本地 RAG 知识库，以及写入长期记忆。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("数据目录: \(KownMCPServerService.dataDir.path)")
                .font(.caption2.monospaced())
                .foregroundStyle(.tertiary)
                .lineLimit(2)
                .truncationMode(.middle)
            if let kownServerStatus {
                Label(kownServerStatus, systemImage: kownServerStatus.hasPrefix("失败") ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(kownServerStatus.hasPrefix("失败") ? .orange : .green)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Self.tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Self.tint.opacity(0.18), lineWidth: 1)
        }
    }

    private var kownServerTitle: some View {
        HStack(spacing: 12) {
            Image(systemName: "externaldrive.connected.to.line.below")
                .font(.title3.weight(.bold))
                .foregroundStyle(Self.tint)
                .frame(width: 38, height: 38)
                .background(Self.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("Kown MCP Server 2.0")
                    .font(.headline)
                Text("暴露会话、知识库检索与长期记忆写入给外部 AI IDE")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var kownServerActions: some View {
        HStack(spacing: 8) {
            Button {
                do {
                    let url = try KownMCPServerService.installOrUpdate()
                    kownServerStatus = "已安装: \(url.lastPathComponent)"
                } catch {
                    kownServerStatus = "失败: \(error.localizedDescription)"
                }
            } label: {
                Label("安装/更新", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(.borderedProminent)
            .tint(Self.tint)

            Button {
                Platform.copyText(KownMCPServerService.claudeConfigSnippet())
                withAnimation { kownConfigCopied = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.4))
                    withAnimation { kownConfigCopied = false }
                }
            } label: {
                Label(kownConfigCopied ? "已复制配置" : "复制配置", systemImage: kownConfigCopied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.bordered)

            Button {
                Platform.revealInExplorer(KownMCPServerService.scriptURL)
            } label: {
                Label("定位脚本", systemImage: "folder")
            }
            .buttonStyle(.borderless)
        }
        .font(.caption.weight(.semibold))
    }

    // MARK: - Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 14) {
                    heroTitle
                    Spacer(minLength: 16)
                    masterSwitch
                }
                VStack(alignment: .leading, spacing: 12) {
                    heroTitle
                    masterSwitch
                }
            }
            HStack(spacing: 8) {
                statusChip(
                    title: viewModel.mcpEnabledForNextSend ? "发送时可用" : "发送时关闭",
                    icon: viewModel.mcpEnabledForNextSend ? "checkmark.seal.fill" : "power",
                    color: viewModel.mcpEnabledForNextSend ? Self.tint : .secondary
                )
                statusChip(title: "已启用 \(store.enabledServers.count)/\(store.servers.count)",
                           icon: "powerplug", color: Self.tint)
                statusChip(title: "连接池活跃 \(poolActiveCount)",
                           icon: "bolt.fill",
                           color: poolActiveCount > 0 ? .green : .secondary)
                if poolActiveCount > 0 {
                    Button {
                        Task {
                            await MCPConnectionPool.shared.closeAll()
                            poolActiveCount = await MCPConnectionPool.shared.activeServerCount
                        }
                    } label: {
                        Text("重置连接池")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .foregroundStyle(.secondary)
                }
            }
            actionToolbar
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var actionToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                addButton
                catalogButton
                importButton
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    addButton
                    catalogButton
                }
                importButton
            }
        }
        .font(.caption.weight(.semibold))
    }

    private var heroTitle: some View {
        HStack(spacing: 12) {
            Image(systemName: "powerplug.fill")
                .font(.title2)
                .foregroundStyle(Self.tint)
            VStack(alignment: .leading, spacing: 2) {
                Text("MCP 连接中心 2.0").font(.headline)
                Text("持久连接池复用 · Keychain 凭证隔离 · 递归 Schema 与 Resources").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var masterSwitch: some View {
        Toggle(isOn: $viewModel.mcpEnabledForNextSend) {
            Text("本次发送启用").font(.subheadline)
        }
        .toggleStyle(.switch)
        .tint(Self.tint)
        .fixedSize()
    }

    // MARK: - Cards

    private var emptyCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("还没有挂载任何 MCP server").font(.subheadline.weight(.medium))
            Text("可以从「预置商店」一键添加 Filesystem / GitHub / Playwright 等常用 server，或直接粘贴导入 claude_desktop_config.json / .mcp.json。")
                .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                catalogButton
                importButton
            }
            .font(.caption.weight(.semibold))
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func serverCard(_ server: MCPServerConfig) -> some View {
        let isExpanded = expandedServers.contains(server.id)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: server.transport.isStdio ? "terminal" : "globe")
                    .foregroundStyle(Self.tint)
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(server.name).font(.subheadline.weight(.semibold))
                        if server.hasSensitiveCredentials {
                            Label("Keychain 保护", systemImage: "lock.shield.fill")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.green)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.12), in: Capsule())
                        }
                        if !server.disabledTools.isEmpty {
                            Text("已禁用 \(server.disabledTools.count) 工具")
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        }
                    }
                    Text(server.transport.summary)
                        .font(.caption).foregroundStyle(.secondary)
                        .lineLimit(2).truncationMode(.middle)
                    Text("命名空间 mcp__\(server.slug)__*").font(.caption2).foregroundStyle(.tertiary)
                }
                Spacer(minLength: 8)
                Toggle("", isOn: Binding(
                    get: { server.enabled },
                    set: { store.setEnabled(server.id, $0) }
                ))
                .labelsHidden().toggleStyle(.switch).tint(Self.tint)
            }

            if let result = testResults[server.id] {
                switch result {
                case .success(let snapshot):
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Label(
                                "连接成功 · \(snapshot.toolNames.count) 工具 · \(snapshot.resources.count) 资源\(snapshot.reusedFromPool ? "（连接池复用）" : "")",
                                systemImage: "checkmark.circle.fill"
                            )
                            .font(.caption).foregroundStyle(.green)
                            Spacer()
                            if !snapshot.toolNames.isEmpty || !snapshot.resources.isEmpty {
                                Button {
                                    withAnimation(.easeInOut(duration: 0.16)) {
                                        if isExpanded {
                                            expandedServers.remove(server.id)
                                        } else {
                                            expandedServers.insert(server.id)
                                        }
                                    }
                                } label: {
                                    Label(isExpanded ? "收起明细" : "管理单工具/资源", systemImage: isExpanded ? "chevron.up" : "chevron.down")
                                        .font(.caption2.weight(.semibold))
                                }
                                .buttonStyle(.borderless)
                            }
                        }

                        if isExpanded {
                            discoveredDetailsView(server: server, snapshot: snapshot)
                        }
                    }
                case .failure(let msg):
                    Label(msg, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption).foregroundStyle(.orange).lineLimit(3)
                }
            }

            HStack(spacing: 12) {
                Button {
                    Task { await test(server) }
                } label: {
                    if testing.contains(server.id) {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("测试连接", systemImage: "bolt.horizontal.circle")
                    }
                }
                .buttonStyle(.bordered)
                .disabled(testing.contains(server.id))

                Button { editing = server } label: {
                    Label("编辑", systemImage: "pencil")
                }
                .buttonStyle(.borderless)

                Spacer()

                Button(role: .destructive) {
                    testResults[server.id] = nil
                    expandedServers.remove(server.id)
                    store.remove(server)
                    Task { poolActiveCount = await MCPConnectionPool.shared.activeServerCount }
                } label: {
                    Label("删除", systemImage: "trash")
                }
                .buttonStyle(.borderless)
            }
            .font(.caption)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func discoveredDetailsView(server: MCPServerConfig, snapshot: DiscoveredSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !snapshot.toolNames.isEmpty {
                Text("工具开关（取消勾选可细粒度屏蔽单个工具）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(snapshot.toolNames, id: \.self) { toolName in
                    let isEnabled = !server.disabledTools.contains(toolName)
                    HStack(spacing: 8) {
                        Text(toolName)
                            .font(.caption.monospaced())
                            .foregroundStyle(isEnabled ? .primary : .tertiary)
                        Spacer()
                        Toggle("", isOn: Binding(
                            get: { !server.disabledTools.contains(toolName) },
                            set: { store.setToolEnabled(serverID: server.id, toolName: toolName, enabled: $0) }
                        ))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.mini)
                    }
                }
            }

            if !snapshot.resources.isEmpty {
                Divider().opacity(0.5)
                Text("已发现 MCP Resources（模型可通过 read_resource 读取）")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                ForEach(snapshot.resources.prefix(8)) { res in
                    VStack(alignment: .leading, spacing: 1) {
                        Text(res.name)
                            .font(.caption.weight(.medium))
                        Text(res.uri)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }
            }
        }
        .padding(10)
        .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var usageCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("怎么用").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            Text("开启总开关后，发送时会优先从连接池复用已启用的 server（闲置 5 分钟自动回收，断线自动重连），并完整保留嵌套 JSON Schema。敏感 Token Header 与 API_KEY 环境变量已隔离存放在 Keychain 中。")
                .font(.caption).foregroundStyle(.secondary)
            #if os(macOS)
            Text("本地 stdio 命令通过 /usr/bin/env 解析，已自动补上 Homebrew / npm 常见路径。")
                .font(.caption2).foregroundStyle(.tertiary)
            #else
            Text("iOS 仅支持远程 HTTP/SSE server（沙箱不能启动本地子进程）。")
                .font(.caption2).foregroundStyle(.tertiary)
            #endif
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var addButton: some View {
        Button { showAdd = true } label: {
            Label("新增 server", systemImage: "plus.circle.fill")
        }
        .buttonStyle(.borderedProminent)
        .tint(Self.tint)
    }

    private var catalogButton: some View {
        Button { showCatalog = true } label: {
            Label("预置商店", systemImage: "square.grid.2x2.fill")
        }
        .buttonStyle(.bordered)
    }

    private var importButton: some View {
        Button { showImport = true } label: {
            Label("导入配置 JSON", systemImage: "doc.badge.arrow.up")
        }
        .buttonStyle(.bordered)
    }

    private func statusChip(title: String, icon: String, color: Color) -> some View {
        Label(title, systemImage: icon)
            .font(.caption2.weight(.medium))
            .padding(.horizontal, 9).padding(.vertical, 5)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: - 测试连接（同时预热连接池）

    private func test(_ server: MCPServerConfig) async {
        testing.insert(server.id)
        testResults[server.id] = nil
        defer { testing.remove(server.id) }
        do {
            let pooled = try await MCPConnectionPool.shared.acquire(server: server, forceRefresh: true, timeoutSeconds: 25)
            let originalNames = pooled.routes.values.sorted()
            testResults[server.id] = .success(DiscoveredSnapshot(
                toolNames: originalNames,
                resources: pooled.resources,
                reusedFromPool: pooled.reused
            ))
            if !originalNames.isEmpty || !pooled.resources.isEmpty {
                expandedServers.insert(server.id)
            }
            poolActiveCount = await MCPConnectionPool.shared.activeServerCount
        } catch {
            testResults[server.id] = .failure(error.localizedDescription)
        }
    }
}

// MARK: - 预置目录商店 Sheet

private struct MCPCatalogPresetSheet: View {
    let onSelect: (MCPCatalogPreset) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var filtered: [MCPCatalogPreset] {
        let all = MCPCatalogPresets.availableForCurrentPlatform
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter {
            $0.name.lowercased().contains(q)
            || $0.category.lowercased().contains(q)
            || $0.summary.lowercased().contains(q)
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    TextField("搜索预置 MCP（Filesystem、GitHub、Playwright…）", text: $query)
                        .textFieldStyle(.roundedBorder)

                    ForEach(filtered) { preset in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: preset.symbol)
                                .font(.title3)
                                .foregroundStyle(Color(red: 0.26, green: 0.54, blue: 0.80))
                                .frame(width: 34, height: 34)
                                .background(Color(red: 0.26, green: 0.54, blue: 0.80).opacity(0.12),
                                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Text(preset.name).font(.subheadline.weight(.semibold))
                                    Text(preset.category)
                                        .font(.caption2.weight(.medium))
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(Color.secondary.opacity(0.12), in: Capsule())
                                        .foregroundStyle(.secondary)
                                }
                                Text(preset.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                Text(preset.transport.summary)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                if let hint = preset.secretHint {
                                    Label(hint, systemImage: "key.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            Spacer(minLength: 8)
                            Button("一键添加") {
                                onSelect(preset)
                                dismiss()
                            }
                            .buttonStyle(.borderedProminent)
                            .controlSize(.small)
                        }
                        .padding(12)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
                .padding(18)
            }
            .navigationTitle("MCP 预置商店")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        #if os(macOS)
        .frame(width: 600, height: 560)
        #endif
    }
}

// MARK: - 配置 JSON 导入 Sheet

private struct MCPConfigImportSheet: View {
    let onImport: (String) throws -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var jsonText = ""
    @State private var errorText: String?

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("支持直接粘贴 `claude_desktop_config.json`、Cursor `.mcp.json` 或 VS Code `mcp.json` 内容。敏感 API_KEY 与 Token 会自动隔离存入 Keychain。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                ZStack(alignment: .topLeading) {
                    if jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text("""
                        {
                          "mcpServers": {
                            "filesystem": {
                              "command": "npx",
                              "args": ["-y", "@modelcontextprotocol/server-filesystem", "/Users/me"]
                            }
                          }
                        }
                        """)
                        .font(.caption.monospaced())
                        .foregroundStyle(.tertiary)
                        .padding(10)
                        .allowsHitTesting(false)
                    }
                    TextEditor(text: $jsonText)
                        .font(.caption.monospaced())
                        .scrollContentBackground(.hidden)
                        .padding(6)
                }
                .frame(minHeight: 240)
                .background(Color.platformTextBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
                }

                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                HStack {
                    Button("取消") { dismiss() }
                        .buttonStyle(.bordered)
                    Spacer()
                    Button {
                        do {
                            try onImport(jsonText)
                            dismiss()
                        } catch {
                            errorText = error.localizedDescription
                        }
                    } label: {
                        Label("解析并导入", systemImage: "square.and.arrow.down")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(jsonText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            .padding(18)
            .navigationTitle("导入 MCP 配置 JSON")
        }
        #if os(macOS)
        .frame(width: 580, height: 420)
        #endif
    }
}

// MARK: - 新增 / 编辑 sheet

private struct MCPServerEditSheet: View {
    let server: MCPServerConfig?
    let onSave: (MCPServerConfig) -> Void
    @Environment(\.dismiss) private var dismiss

    enum Kind: String, CaseIterable, Identifiable { case http, stdio; var id: String { rawValue } }

    @State private var name: String
    @State private var kind: Kind
    @State private var url: String
    @State private var headersText: String
    @State private var command: String
    @State private var argsText: String
    @State private var envText: String

    init(server: MCPServerConfig?, onSave: @escaping (MCPServerConfig) -> Void) {
        self.server = server
        self.onSave = onSave
        _name = State(initialValue: server?.name ?? "")
        switch server?.transport {
        case .http(let u, let h):
            _kind = State(initialValue: .http)
            _url = State(initialValue: u)
            _headersText = State(initialValue: h.map { "\($0.key): \($0.value)" }.joined(separator: "\n"))
            _command = State(initialValue: "")
            _argsText = State(initialValue: "")
            _envText = State(initialValue: "")
        case .stdio(let c, let a, let e):
            _kind = State(initialValue: .stdio)
            _url = State(initialValue: "")
            _headersText = State(initialValue: "")
            _command = State(initialValue: c)
            _argsText = State(initialValue: a.joined(separator: "\n"))
            _envText = State(initialValue: e.map { "\($0.key)=\($0.value)" }.joined(separator: "\n"))
        case nil:
            _kind = State(initialValue: .http)
            _url = State(initialValue: "")
            _headersText = State(initialValue: "")
            _command = State(initialValue: "")
            _argsText = State(initialValue: "")
            _envText = State(initialValue: "")
        }
    }

    private var availableKinds: [Kind] {
        #if os(macOS)
        return Kind.allCases
        #else
        return [.http]
        #endif
    }

    private var canSave: Bool {
        guard !name.trimmingCharacters(in: .whitespaces).isEmpty else { return false }
        switch kind {
        case .http: return !url.trimmingCharacters(in: .whitespaces).isEmpty
        case .stdio: return !command.trimmingCharacters(in: .whitespaces).isEmpty
        }
    }

    private var tint: Color { Color(red: 0.26, green: 0.54, blue: 0.80) }

    private var validationMessage: String? {
        if name.trimmingCharacters(in: .whitespaces).isEmpty { return "先给这个 server 起个名字。" }
        switch kind {
        case .http:
            return url.trimmingCharacters(in: .whitespaces).isEmpty ? "远程 server 需要填写 HTTP/SSE 端点 URL。" : nil
        case .stdio:
            return command.trimmingCharacters(in: .whitespaces).isEmpty ? "本地 stdio server 需要填写启动命令。" : nil
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    sheetHero
                    basicCard
                    if kind == .http { httpCard } else { stdioCard }
                    helpCard
                }
                .padding(20)
                .frame(maxWidth: 680, alignment: .topLeading)
            }
            .background(Color.platformWindowBackground.opacity(0.35))
            .navigationTitle(server == nil ? "新增 MCP server" : "编辑 server")
            .safeAreaInset(edge: .bottom) {
                actionBar
            }
        }
        #if os(macOS)
        .frame(width: 640, height: 680)
        #else
        .presentationDetents([.large])
        #endif
    }

    private var sheetHero: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: server == nil ? "plus.circle.fill" : "pencil.circle.fill")
                .font(.title2)
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text(server == nil ? "新增 MCP server" : "编辑 MCP server")
                    .font(.headline.weight(.bold))
                Text("连接远程 HTTP/SSE 端点，或在 macOS 上启动本地 stdio 命令。包含 API_KEY / TOKEN / Authorization 的字段会自动隔离存入 Keychain。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
    }

    private var basicCard: some View {
        sheetCard(title: "基本信息", icon: "tag.fill") {
            VStack(alignment: .leading, spacing: 12) {
                inputLabel("名称")
                plainField("例如 Filesystem、Browser、My API", text: $name)

                if availableKinds.count > 1 {
                    inputLabel("传输方式")
                    Picker("传输方式", selection: $kind) {
                        Label("远程 HTTP/SSE", systemImage: "globe").tag(Kind.http)
                        Label("本地 stdio", systemImage: "terminal").tag(Kind.stdio)
                    }
                    .pickerStyle(.segmented)
                } else {
                    Label("iOS 仅支持远程 HTTP/SSE server", systemImage: "info.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var httpCard: some View {
        sheetCard(title: "远程 HTTP/SSE", icon: "globe") {
            VStack(alignment: .leading, spacing: 12) {
                inputLabel("端点 URL")
                plainField("https://example.com/mcp", text: $url, monospaced: true)
                    .textContentType(.URL)

                inputLabel("请求头(可选,每行 key: value；敏感鉴权头自动入 Keychain)")
                codeEditor($headersText, minHeight: 92, placeholder: "Authorization: Bearer ...\nX-API-Key: ...")

                Text("如果 server 不需要鉴权，请求头可以留空。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var stdioCard: some View {
        sheetCard(title: "本地 stdio 命令", icon: "terminal") {
            VStack(alignment: .leading, spacing: 12) {
                inputLabel("命令")
                plainField("例如 npx", text: $command, monospaced: true)

                inputLabel("参数(每行一个)")
                codeEditor($argsText, minHeight: 104, placeholder: "-y\n@modelcontextprotocol/server-filesystem\n/Users/me/project")

                inputLabel("环境变量(可选,每行 KEY=VALUE；含 KEY/TOKEN/SECRET 自动入 Keychain)")
                codeEditor($envText, minHeight: 86, placeholder: "API_KEY=...\nNODE_ENV=production")

                Text("命令会通过 /usr/bin/env 解析，已补上 Homebrew / npm 常见路径。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("保存后会出现在 MCP 列表中。先点「测试连接」确认能发现工具，再打开总开关发送。", systemImage: "checkmark.seal")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let validationMessage {
                Label(validationMessage, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button("取消") { dismiss() }
                .buttonStyle(.bordered)
            Spacer()
            Button {
                save()
            } label: {
                Label("保存", systemImage: "checkmark")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)
            .disabled(!canSave)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.regularMaterial)
        .overlay(alignment: .top) {
            Rectangle().fill(Color.primary.opacity(0.08)).frame(height: 1)
        }
    }

    private func sheetCard<Content: View>(
        title: String,
        icon: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            content()
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func inputLabel(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    private func plainField(_ placeholder: String, text: Binding<String>, monospaced: Bool = false) -> some View {
        TextField(placeholder, text: text)
            .font(monospaced ? .body.monospaced() : .body)
            #if os(iOS)
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()
            #endif
            .textFieldStyle(.plain)
            .padding(.horizontal, 11)
            .padding(.vertical, 9)
            .background(Color.platformTextBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
            }
    }

    private func codeEditor(_ text: Binding<String>, minHeight: CGFloat, placeholder: String) -> some View {
        ZStack(alignment: .topLeading) {
            if text.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(placeholder)
                    .font(.caption.monospaced())
                    .foregroundStyle(.tertiary)
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .allowsHitTesting(false)
            }
            TextEditor(text: text)
                .font(.caption.monospaced())
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(minHeight: minHeight)
        }
        .background(Color.platformTextBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.09), lineWidth: 1)
        }
    }

    private func save() {
        let transport: MCPTransport
        switch kind {
        case .http:
            transport = .http(url: url.trimmingCharacters(in: .whitespaces),
                              headers: Self.parsePairs(headersText, separator: ":"))
        case .stdio:
            let args = argsText.split(separator: "\n").map { String($0).trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
            transport = .stdio(command: command.trimmingCharacters(in: .whitespaces),
                               args: args,
                               env: Self.parsePairs(envText, separator: "="))
        }
        let saved = MCPServerConfig(
            id: server?.id ?? UUID(),
            name: name.trimmingCharacters(in: .whitespaces),
            enabled: server?.enabled ?? true,
            transport: transport,
            createdAt: server?.createdAt ?? Date(),
            disabledTools: server?.disabledTools ?? [],
            presetID: server?.presetID
        )
        onSave(saved)
        dismiss()
    }

    /// 把多行 "key<sep>value" 解析成字典。sep 是第一个出现的分隔符。
    static func parsePairs(_ text: String, separator: Character) -> [String: String] {
        var out: [String: String] = [:]
        for line in text.split(separator: "\n") {
            let s = String(line)
            guard let idx = s.firstIndex(of: separator) else { continue }
            let key = String(s[..<idx]).trimmingCharacters(in: .whitespaces)
            let value = String(s[s.index(after: idx)...]).trimmingCharacters(in: .whitespaces)
            if !key.isEmpty { out[key] = value }
        }
        return out
    }
}
