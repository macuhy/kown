import SwiftUI

/// 设置 ▸ 记忆:跨会话长期记忆管理。
/// - 注入开关(默认关,隐私优先):开后发送时按 BM25 + 句向量语义混合检索回灌相关记忆 + 自动识别事实冲突演化。
/// - 双视图模式:「按归属分组」与「实体演化时间轴」(展示新旧事实取代链路)。
/// - 每条可溯源记忆支持一键跳回原始会话(未在内存时自动通过 `ConversationStore.loadOne` 拉回并选中)。
struct MemorySettingsView: View {
    @Bindable var viewModel: AppViewModel
    private var store = MemoryStore.shared

    private enum DisplayMode: String, CaseIterable, Identifiable {
        case byOwner = "按归属"
        case timeline = "演化时间轴"
        var id: String { rawValue }
    }

    @State private var displayMode: DisplayMode = .byOwner
    @State private var searchQuery = ""
    @State private var showSuperseded = false
    @State private var confirmClear = false
    @State private var newMemoryText = ""
    /// 手动添加的归属(nil = 全局)。
    @State private var newMemoryPersonaID: UUID?
    @State private var newMemoryCategory: MemoryCategory = .preference
    @State private var editingItem: MemoryItem?
    @State private var dedupRunning = false
    @State private var dedupMessage: String?
    @State private var jumpNotice: String?

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                toggleCard
                addCard
                listSection
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .confirmationDialog("清空全部长期记忆?不可恢复。", isPresented: $confirmClear) {
            Button("清空", role: .destructive) { store.clear() }
            Button("取消", role: .cancel) { }
        }
        .sheet(item: $editingItem) { item in
            MemoryEditSheet(item: item)
        }
    }

    // MARK: - 注入开关

    private var toggleCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $viewModel.memoryInjectionEnabled) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("启用跨会话长期记忆")
                        .font(.callout.weight(.semibold))
                    Text("开启后:发送时用 BM25 + 句向量语义混合检索回灌相关记忆,并在会话进行中自动抽取与演化新旧事实(过时旧记忆自动标记历史版本)。默认关闭(隐私优先)。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if viewModel.memoryInjectionEnabled {
                Label("绑定了 Persona 的会话,新记忆会归属该 Persona;回灌时注入「全局 + 当前 Persona」的活跃记忆,置顶条目永远优先。", systemImage: "person.text.rectangle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label("当前关闭:不会注入,也不会抽取新记忆。已存的记忆保留,可在下方查看 / 溯源 / 删除。", systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Divider().padding(.vertical, 2)
            Toggle(isOn: $viewModel.recallEnabled) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("启用跨对话语义召回")
                        .font(.callout.weight(.semibold))
                    Text("开启后:发送时通过本地 SQLite FTS5 全量索引从万级历史会话中捞取相关片段注入上下文。默认关闭(隐私优先)。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
    }

    // MARK: - 手动添加

    private var addCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("手动添加一条记忆")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                TextField("如:我偏好简洁、直接的回答", text: $newMemoryText)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit(addManual)
                categoryMenu
                attributionMenu
                Button {
                    addManual()
                } label: {
                    Label("添加", systemImage: "plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
    }

    private var categoryMenu: some View {
        Menu {
            ForEach(MemoryCategory.allCases, id: \.self) { cat in
                Button {
                    newMemoryCategory = cat
                } label: {
                    if newMemoryCategory == cat {
                        Label(cat.displayName, systemImage: "checkmark")
                    } else {
                        Label(cat.displayName, systemImage: cat.icon)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: newMemoryCategory.icon)
                    .font(.caption2.weight(.bold))
                Text(newMemoryCategory.displayName)
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(.secondary)
        }
        .menuIndicator(.hidden)
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .fixedSize()
        #endif
    }

    /// 归属选择:全局 / 某个 Persona(新记忆只注入到对应 Persona 的会话)。
    private var attributionMenu: some View {
        Menu {
            Button {
                newMemoryPersonaID = nil
            } label: {
                if newMemoryPersonaID == nil { Label("全局", systemImage: "checkmark") }
                else { Text("全局") }
            }
            if !viewModel.personaStore.personas.isEmpty {
                Divider()
                ForEach(viewModel.personaStore.personas) { persona in
                    Button {
                        newMemoryPersonaID = persona.id
                    } label: {
                        if newMemoryPersonaID == persona.id { Label(persona.name, systemImage: "checkmark") }
                        else { Text(persona.name) }
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: newMemoryPersonaID == nil ? "globe" : "person.text.rectangle")
                    .font(.caption2.weight(.bold))
                Text(attributionLabel)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
            }
            .foregroundStyle(.secondary)
        }
        .menuIndicator(.hidden)
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .fixedSize()
        #endif
    }

    private var attributionLabel: String {
        guard let pid = newMemoryPersonaID,
              let persona = viewModel.personaStore.persona(id: pid) else { return "全局" }
        return persona.name
    }

    private func addManual() {
        let text = newMemoryText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        let pid = viewModel.personaStore.persona(id: newMemoryPersonaID)?.id
        store.add(text: text, personaID: pid, category: newMemoryCategory)
        newMemoryText = ""
    }

    // MARK: - 过滤后的记忆集合

    private var filteredItems: [MemoryItem] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        return store.items.filter { item in
            if displayMode == .byOwner && !showSuperseded && item.isSuperseded {
                return false
            }
            guard !q.isEmpty else { return true }
            if item.text.localizedCaseInsensitiveContains(q) { return true }
            if item.category.displayName.localizedCaseInsensitiveContains(q) { return true }
            return item.entities.contains { $0.localizedCaseInsensitiveContains(q) }
        }
    }

    // MARK: - 分组列表 / 实体演化时间轴

    private struct MemoryGroup: Identifiable {
        let id: String
        let title: String
        let icon: String
        let items: [MemoryItem]
    }

    private var groups: [MemoryGroup] {
        let byOwner = Dictionary(grouping: filteredItems, by: { $0.personaID })
        var out: [MemoryGroup] = []
        out.append(MemoryGroup(id: "global", title: "全局记忆", icon: "globe",
                               items: byOwner[UUID?.none] ?? []))
        var seen = Set<UUID>()
        for persona in viewModel.personaStore.personas {
            seen.insert(persona.id)
            let owned = byOwner[persona.id] ?? []
            guard !owned.isEmpty else { continue }
            out.append(MemoryGroup(id: persona.id.uuidString,
                                   title: persona.name.isEmpty ? "未命名 Persona" : persona.name,
                                   icon: "person.text.rectangle", items: owned))
        }
        let orphans = byOwner.keys.compactMap { $0 }.filter { !seen.contains($0) }
        for key in orphans.sorted(by: { $0.uuidString < $1.uuidString }) {
            out.append(MemoryGroup(id: key.uuidString, title: "已删除的 Persona",
                                   icon: "person.slash", items: byOwner[key] ?? []))
        }
        return out
    }

    private var entityTimelines: [MemoryStore.EntityTimelineGroup] {
        MemoryStore.entityTimelines(from: filteredItems)
    }

    @ViewBuilder
    private var listSection: some View {
        if store.items.isEmpty {
            emptyState
        } else {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 10) {
                    Text("\(store.activeItems.count) 活跃 · \(store.supersededItems.count) 历史 / \(MemoryStore.maxItems)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer()
                    Picker("视图模式", selection: $displayMode) {
                        ForEach(DisplayMode.allCases) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(maxWidth: 180)
                }

                HStack(spacing: 10) {
                    TextField("搜索记忆内容或实体…", text: $searchQuery)
                        .textFieldStyle(.roundedBorder)
                    if displayMode == .byOwner && !store.supersededItems.isEmpty {
                        Button {
                            showSuperseded.toggle()
                        } label: {
                            Label(showSuperseded ? "隐藏历史" : "显示历史", systemImage: showSuperseded ? "eye.slash" : "clock.arrow.circlepath")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderless)
                    }
                    Button {
                        runDedup()
                    } label: {
                        Label(dedupRunning ? "去重中…" : "一键去重", systemImage: "wand.and.stars")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                    .disabled(dedupRunning || store.activeItems.count < 2)
                    Button(role: .destructive) { confirmClear = true } label: {
                        Label("清空", systemImage: "trash").font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }

                if let msg = dedupMessage {
                    Label(msg, systemImage: "checkmark.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                if let jumpNotice {
                    Label(jumpNotice, systemImage: "arrow.uturn.backward.circle")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if displayMode == .byOwner {
                LazyVStack(alignment: .leading, spacing: 14) {
                    ForEach(groups.filter { !$0.items.isEmpty }) { group in
                        groupSection(group)
                    }
                }
            } else {
                timelineSection
            }
        }
    }

    private func groupSection(_ group: MemoryGroup) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: group.icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.purple)
                Text(group.title)
                    .font(.caption.weight(.bold))
                Text("\(group.items.count) 条")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            ForEach(group.items) { item in
                MemoryItemRowView(
                    item: item,
                    onPin: { store.setPinned(item.id, !item.pinned) },
                    onEdit: { editingItem = item },
                    onDelete: { store.remove(item.id) },
                    onJumpToSource: item.sourceConversationID.map { cid in { jumpToConversation(cid) } },
                    onRestore: item.isSuperseded ? { store.restoreSuperseded(item.id) } : nil
                )
            }
        }
    }

    /// 按实体聚合的「记忆演化时间轴」视图:展示每个实体的当前活跃记忆及已被新事实取代的历史版本链。
    private var timelineSection: some View {
        LazyVStack(alignment: .leading, spacing: 14) {
            ForEach(entityTimelines) { timeline in
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: timeline.hasEvolution ? "clock.arrow.trianglehead.counterclockwise.rotate.90" : "tag.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(timeline.hasEvolution ? .indigo : .purple)
                        Text("#\(timeline.entity)")
                            .font(.callout.weight(.bold))
                        if timeline.hasEvolution {
                            Text("含 \(timeline.supersededCount) 次演化")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .background(Color.indigo.opacity(0.14), in: Capsule())
                                .foregroundStyle(.indigo)
                        }
                        Spacer()
                        Text("\(timeline.activeCount) 活跃 · \(timeline.supersededCount) 历史")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }

                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(Array(timeline.items.enumerated()), id: \.element.id) { idx, item in
                            HStack(alignment: .top, spacing: 10) {
                                VStack(spacing: 0) {
                                    Circle()
                                        .fill(item.isActive ? Color.indigo : Color.secondary.opacity(0.45))
                                        .frame(width: 9, height: 9)
                                        .padding(.top, 14)
                                    if idx < timeline.items.count - 1 {
                                        Rectangle()
                                            .fill(Color.secondary.opacity(0.22))
                                            .frame(width: 2)
                                            .frame(maxHeight: .infinity)
                                    }
                                }
                                .frame(width: 12)

                                MemoryItemRowView(
                                    item: item,
                                    onPin: { store.setPinned(item.id, !item.pinned) },
                                    onEdit: { editingItem = item },
                                    onDelete: { store.remove(item.id) },
                                    onJumpToSource: item.sourceConversationID.map { cid in { jumpToConversation(cid) } },
                                    onRestore: item.isSuperseded ? { store.restoreSuperseded(item.id) } : nil
                                )
                            }
                        }
                    }
                }
                .padding(12)
                .background(Color.platformControlBackground.opacity(0.42), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
                }
            }
        }
    }

    /// 一键跳回原始会话:若该会话不在当前内存前 100 条中,自动通过 `ConversationStore.loadOne` 拉回并选中。
    private func jumpToConversation(_ convID: UUID) {
        if viewModel.openConversationByID(convID) {
            jumpNotice = "已定位并切换到原始会话"
        } else {
            jumpNotice = "未找到原始会话(可能已被永久删除)"
        }
    }

    private func runDedup() {
        dedupRunning = true
        dedupMessage = nil
        Task { @MainActor in
            let merged = await MemoryStore.shared.deduplicate()
            dedupRunning = false
            dedupMessage = merged > 0 ? "已合并 \(merged) 条重复记忆" : "没有发现重复记忆"
        }
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "brain")
                .font(.system(size: 30, weight: .semibold)).foregroundStyle(.secondary)
                .frame(width: 62, height: 62)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Text("还没有长期记忆").font(.headline.weight(.bold))
            Text("开启上方开关后,会话进行中会自动沉淀长期有用的事实与偏好;也可以在上面手动添加。")
                .font(.caption).foregroundStyle(.secondary).multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 40)
    }
}

// MARK: - 单条记忆行(设置页 / Persona 记忆面板共用)

struct MemoryItemRowView: View {
    let item: MemoryItem
    let onPin: () -> Void
    let onEdit: () -> Void
    let onDelete: () -> Void
    var onJumpToSource: (() -> Void)? = nil
    var onRestore: (() -> Void)? = nil

    private static let dateFmt: DateFormatter = {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd HH:mm"; return f
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: item.pinned ? "pin.fill" : item.category.icon)
                    .font(.caption2)
                    .foregroundStyle(item.isSuperseded ? Color.secondary : (item.pinned ? Color.orange : Color.purple))
                if item.pinned {
                    badge("置顶", color: .orange)
                }
                if item.isSuperseded {
                    badge("已演化·历史版本", color: .secondary)
                } else if item.supersedesID != nil {
                    badge("已更新", color: .indigo)
                }
                if item.category != .general {
                    badge(item.category.displayName, color: .purple)
                }
                if item.sourceConversationID == nil {
                    badge("手动", color: .secondary)
                }
                Spacer(minLength: 6)
                Text(Self.dateFmt.string(from: item.createdAt)).font(.caption2).foregroundStyle(.tertiary)
            }

            Text(item.text)
                .font(.callout)
                .strikethrough(item.isSuperseded, color: .secondary)
                .foregroundStyle(item.isSuperseded ? .secondary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            if !item.entities.isEmpty {
                HStack(spacing: 5) {
                    ForEach(item.entities.prefix(4), id: \.self) { entity in
                        Text("#\(entity)")
                            .font(.caption2.weight(.medium))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.indigo.opacity(0.09), in: Capsule())
                            .foregroundStyle(.indigo)
                    }
                    Spacer(minLength: 0)
                }
            }

            HStack(spacing: 12) {
                if let onJumpToSource, item.sourceConversationID != nil {
                    Button {
                        onJumpToSource()
                    } label: {
                        Label("跳回原会话", systemImage: "arrow.uturn.backward.circle")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }
                Spacer()
                if let onRestore, item.isSuperseded {
                    Button {
                        onRestore()
                    } label: {
                        Label("恢复生效", systemImage: "arrow.counterclockwise")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }
                if !item.isSuperseded {
                    Button {
                        onPin()
                    } label: {
                        Label(item.pinned ? "取消置顶" : "置顶", systemImage: item.pinned ? "pin.slash" : "pin")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderless)
                }
                Button {
                    onEdit()
                } label: {
                    Label("编辑", systemImage: "pencil").font(.caption2.weight(.semibold))
                }
                .buttonStyle(.borderless)
                Button(role: .destructive) {
                    onDelete()
                } label: {
                    Label("删除", systemImage: "trash").font(.caption2.weight(.semibold)).foregroundStyle(.red)
                }
                .buttonStyle(.borderless)
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(
                    item.isSuperseded
                        ? Color.secondary.opacity(0.18)
                        : (item.pinned ? Color.orange.opacity(0.25) : Color.primary.opacity(0.07)),
                    lineWidth: 1
                )
        }
        .opacity(item.isSuperseded ? 0.78 : 1.0)
    }

    private func badge(_ text: String, color: Color) -> some View {
        Text(text).font(.caption2.weight(.bold))
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(color.opacity(0.12), in: Capsule())
            .foregroundStyle(color)
    }
}

// MARK: - 编辑一条记忆

struct MemoryEditSheet: View {
    let item: MemoryItem
    @Environment(\.dismiss) private var dismiss
    @State private var text: String
    @State private var category: MemoryCategory
    @State private var entitiesText: String

    init(item: MemoryItem) {
        self.item = item
        _text = State(initialValue: item.text)
        _category = State(initialValue: item.category)
        _entitiesText = State(initialValue: item.entities.joined(separator: ", "))
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("记忆内容") {
                    TextEditor(text: $text)
                        .frame(minHeight: 110)
                        .font(.body)
                    Text("一句话事实 / 偏好,发送时按 BM25 + 语义向量混合检索注入上下文。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Section("分类与实体枢纽") {
                    Picker("类别", selection: $category) {
                        ForEach(MemoryCategory.allCases, id: \.self) { cat in
                            Label(cat.displayName, systemImage: cat.icon).tag(cat)
                        }
                    }
                    TextField("实体(逗号分隔,如: Kown, Swift, 居住地)", text: $entitiesText)
                }
            }
            .formStyle(.grouped)
            .navigationTitle("编辑记忆")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        MemoryStore.shared.updateText(item.id, text: text)
                        let ents = entitiesText
                            .split(whereSeparator: { $0 == "," || $0 == "，" || $0 == "、" })
                            .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                            .filter { !$0.isEmpty }
                        MemoryStore.shared.updateMetadata(item.id, category: category, entities: ents)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            #if os(macOS)
            .frame(minWidth: 440, minHeight: 340)
            #endif
        }
    }
}

// MARK: - 某个 Persona 的专属记忆面板(PersonaSettingsView 入口)

struct PersonaMemorySheet: View {
    let personaID: UUID
    let personaName: String
    @Environment(\.dismiss) private var dismiss
    private var store = MemoryStore.shared

    @State private var editingItem: MemoryItem?
    @State private var newText = ""

    init(personaID: UUID, personaName: String) {
        self.personaID = personaID
        self.personaName = personaName
    }

    private var owned: [MemoryItem] {
        store.items(ownedBy: personaID)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 8) {
                        TextField("给「\(personaName)」添加一条专属记忆", text: $newText)
                            .textFieldStyle(.roundedBorder)
                            .onSubmit(addNew)
                        Button {
                            addNew()
                        } label: {
                            Label("添加", systemImage: "plus").font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(newText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if owned.isEmpty {
                        VStack(spacing: 8) {
                            Image(systemName: "brain")
                                .font(.system(size: 26, weight: .semibold)).foregroundStyle(.secondary)
                            Text("该 Persona 还没有专属记忆")
                                .font(.callout.weight(.semibold))
                            Text("它的会话进行中会自动沉淀;也可以在上面手动添加。")
                                .font(.caption).foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 32)
                    } else {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            ForEach(owned) { item in
                                MemoryItemRowView(
                                    item: item,
                                    onPin: { store.setPinned(item.id, !item.pinned) },
                                    onEdit: { editingItem = item },
                                    onDelete: { store.remove(item.id) },
                                    onRestore: item.isSuperseded ? { store.restoreSuperseded(item.id) } : nil
                                )
                            }
                        }
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .navigationTitle("\(personaName) 的记忆(\(owned.count) 条)")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(item: $editingItem) { item in
                MemoryEditSheet(item: item)
            }
            #if os(macOS)
            .frame(minWidth: 480, minHeight: 420)
            #endif
        }
    }

    private func addNew() {
        let text = newText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        store.add(text: text, personaID: personaID)
        newText = ""
    }
}
