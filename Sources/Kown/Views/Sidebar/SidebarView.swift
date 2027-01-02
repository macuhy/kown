import SwiftUI

/// 侧栏的筛选与浏览状态（搜索词 / 标签过滤 / 折叠文件夹 / 回收站视图）。
/// 由 RootView 持有并注入内外屏所有 SidebarView，折叠 ⇄ 展开或开关工作台重建侧栏时不丢失。
@Observable
@MainActor
final class SidebarFilterState {
    var searchText: String = ""
    var selectedTag: String?
    var pinnedOnly: Bool = false
    var selectedMode: ConversationMode? = nil
    var collapsedFolders: Set<UUID> = []
    var isViewingTrash: Bool = false
    /// 抽屉搜索框当前是否持有输入焦点（用于外屏抽屉展开为内嵌侧栏时无缝续接键盘焦点）。
    var isSearchFieldFocused: Bool = false
    /// 标记内嵌侧栏挂载后需要自动恢复搜索框焦点（消费一次后即清零）。
    var pendingSearchFocusRestore: Bool = false

    init(
        searchText: String = "",
        selectedTag: String? = nil,
        pinnedOnly: Bool = false,
        selectedMode: ConversationMode? = nil,
        collapsedFolders: Set<UUID> = [],
        isViewingTrash: Bool = false,
        pendingSearchFocusRestore: Bool = false
    ) {
        self.searchText = searchText
        self.selectedTag = selectedTag
        self.pinnedOnly = pinnedOnly
        self.selectedMode = selectedMode
        self.collapsedFolders = collapsedFolders
        self.isViewingTrash = isViewingTrash
        self.pendingSearchFocusRestore = pendingSearchFocusRestore
    }

    /// 消费一次待恢复搜索焦点标记，避免重复弹键盘。
    func consumePendingSearchFocusRestore() -> Bool {
        guard pendingSearchFocusRestore else { return false }
        pendingSearchFocusRestore = false
        return true
    }

    /// 是否处于搜索态（去掉首尾空白后非空）。
    var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 是否存在任一活跃的筛选条件（关键词 / 标签 / 仅置顶 / 模式过滤）。
    var hasActiveFilters: Bool {
        isSearching || selectedTag != nil || pinnedOnly || selectedMode != nil
    }

    /// 一键清空所有搜索与筛选条件。
    func clearAllFilters() {
        searchText = ""
        selectedTag = nil
        pinnedOnly = false
        selectedMode = nil
    }

    /// 切换某个文件夹的折叠态。
    func toggleFolderCollapsed(_ id: UUID) {
        if collapsedFolders.contains(id) {
            collapsedFolders.remove(id)
        } else {
            collapsedFolders.insert(id)
        }
    }
}

struct SidebarView: View {
    @Bindable var viewModel: AppViewModel
    let onOpenSettings: () -> Void
    var onSelectConversation: () -> Void = {}
    /// 会话列表以弹窗打开时，关闭按钮画进侧栏顶栏。系统导航栏再写一遍标题，第一条会话会被往下推一整行。
    var onClose: (() -> Void)? = nil
    /// 由外层弹出侧栏里的工具页。侧栏会随折叠重建，弹窗挂在侧栏上会跟着消失。没传时侧栏自己弹出。
    var onPresentSheet: ((SidebarSheet) -> Void)? = nil
    /// 外层共享的筛选状态。没传时侧栏用自己的局部状态（老调用方行为不变）。
    var sharedFilterState: SidebarFilterState? = nil
    @State private var renamingID: UUID?
    @State private var renameDraft: String = ""
    /// 正在编辑会话系统提示的会话(nil = 未打开)。包一层以满足 `.sheet(item:)` 的 Identifiable。
    @State private var promptEditTarget: IdentifiedID?
    /// 正在编辑标签的会话 + 草稿(逗号分隔)。
    @State private var tagEditTarget: IdentifiedID?
    @State private var tagDraft: String = ""
    /// 跨会话全文搜索:内存倒排索引,随侧栏生命周期存在,不落盘(重启重建)。
    @State private var searchIndex = ConversationSearchIndex()
    /// 未注入共享状态时的局部筛选状态。
    @State private var localFilterState = SidebarFilterState()
    /// 清空回收站确认。
    @State private var confirmEmptyTrash = false
    @State private var showNewFolder = false
    @State private var newFolderName = ""
    @State private var folderRenameTarget: IdentifiedID?
    @State private var folderRenameDraft = ""
    /// 正在配置「项目设置」的项目(文件夹)。nil = 未打开。
    @State private var projectSettingsTarget: IdentifiedID?
    /// [对话树画布] 是否打开分支血缘可视化画布。
    @State private var showConversationTree = false
    /// [知识图谱] 是否打开知识↔对话↔记忆关系图。
    @State private var showKnowledgeGraph = false
    /// [AI 工作台中心] 独立一级生产力工作台弹窗。
    @State private var showWorkspaceHub = false
    /// [置顶助手 Bots] 是否折叠侧栏置顶助手区。
    @State private var botsSectionCollapsed = false
    /// [小程序表单启动器] 当前打开表单的助手（nil = 未打开）。
    @State private var formLaunchBot: Persona? = nil
    /// 搜索框焦点：配合 `SidebarFilterState.pendingSearchFocusRestore` 在外屏抽屉展开为内嵌侧栏时续接输入心流。
    @FocusState private var searchFieldFocused: Bool
    @Environment(\.duoLayoutContext) private var duoContext
    #if os(iOS)
    @Environment(\.duoViewportMetrics) private var viewportMetrics
    #endif

    init(
        viewModel: AppViewModel,
        onOpenSettings: @escaping () -> Void,
        onSelectConversation: @escaping () -> Void = {},
        onClose: (() -> Void)? = nil,
        onPresentSheet: ((SidebarSheet) -> Void)? = nil,
        sharedFilterState: SidebarFilterState? = nil
    ) {
        self.viewModel = viewModel
        self.onOpenSettings = onOpenSettings
        self.onSelectConversation = onSelectConversation
        self.onClose = onClose
        self.onPresentSheet = onPresentSheet
        self.sharedFilterState = sharedFilterState
    }

    /// 当前生效的筛选状态：优先外层共享，其次局部。
    private var filters: SidebarFilterState {
        sharedFilterState ?? localFilterState
    }

    /// 搜索框输入
    private var searchText: String {
        get { filters.searchText }
        nonmutating set { filters.searchText = newValue }
    }

    /// 标签过滤(nil = 全部)。
    private var selectedTag: String? {
        get { filters.selectedTag }
        nonmutating set { filters.selectedTag = newValue }
    }

    /// 是否在看回收站。
    private var isViewingTrash: Bool {
        get { filters.isViewingTrash }
        nonmutating set { filters.isViewingTrash = newValue }
    }

    /// 折叠的文件夹。
    private var collapsedFolders: Set<UUID> {
        filters.collapsedFolders
    }

    private var searchTextBinding: Binding<String> {
        Binding(
            get: { filters.searchText },
            set: { filters.searchText = $0 }
        )
    }

    private var pinnedBots: [Persona] {
        viewModel.personaStore.personas.filter(\.pinnedToSidebar)
    }

    /// 打开侧栏里的工具页。外层接手时交给外层，否则用侧栏自己的弹窗。
    private func present(_ sheet: SidebarSheet) {
        if let onPresentSheet {
            onPresentSheet(sheet)
            return
        }
        switch sheet {
        case .conversationTree: showConversationTree = true // pragma: allowlist secret
        case .knowledgeGraph: showKnowledgeGraph = true // pragma: allowlist secret
        case .workspaceHub: showWorkspaceHub = true // pragma: allowlist secret
        case .miniAppForm(let personaID):
            formLaunchBot = viewModel.personaStore.personas.first(where: { $0.id == personaID })
        case .conversationPrompt(let id): promptEditTarget = IdentifiedID(id: id)
        case .projectSettings(let id): projectSettingsTarget = IdentifiedID(id: id)
        }
    }

    private typealias BranchRelative = (id: UUID, title: String, isParent: Bool)

    /// 区分 Duo 外屏底部抽屉(onClose != nil)与内屏固定侧栏(onClose == nil)的密度。
    private var isDrawerPresentation: Bool {
        onClose != nil
    }

    /// 951×669 竖直折痕展开态左半屏侧栏（463pt）：启用宽列摘要与更多标签/轮次徽章，消除大面积留白。
    private var isWideSidebarPresentation: Bool {
        !isDrawerPresentation && duoContext.hasVerticalHinge
    }

    private func isConversationStreaming(_ id: UUID) -> Bool {
        viewModel.isRunning && viewModel.runningConvID == id
    }

    #if os(iOS)
    /// 会话列表弹窗在窗口里的位置和右侧安全区。
    @State private var sheetFrame: CGRect = .zero
    @State private var sheetTrailingSafeArea: CGFloat = 0
    /// 抽屉顶栏回收滞回态（156pt 打开 / 144pt 收回），消除拖动临界点闪烁。
    @State private var sheetHeaderReclaiming = false

    private var effectiveSheetTrailingSafeArea: CGFloat {
        AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
            windowSize: viewportMetrics.size,
            windowSafeAreaTrailing: viewportMetrics.safeAreaTrailing,
            previousLocal: sheetTrailingSafeArea,
            measuredLocal: sheetTrailingSafeArea,
            contentSize: sheetFrame.size
        )
    }

    /// Duo 外屏竖屏右侧留着状态列。状态图标下面的部分放宽到右边缘，不再空出一条。
    private var sheetReclaim: (header: Bool, list: Bool) {
        guard onClose != nil else { return (false, false) }
        return AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
            frame: sheetFrame,
            trailingSafeArea: effectiveSheetTrailingSafeArea,
            previouslyReclaimingHeader: sheetHeaderReclaiming
        )
    }

    private func refreshSheetHeaderReclaimHysteresis() {
        guard onClose != nil else {
            if sheetHeaderReclaiming { sheetHeaderReclaiming = false }
            return
        }
        let next = AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
            frame: sheetFrame,
            trailingSafeArea: effectiveSheetTrailingSafeArea,
            previouslyReclaimingHeader: sheetHeaderReclaiming
        ).header
        if sheetHeaderReclaiming != next {
            sheetHeaderReclaiming = next
        }
    }
    #endif

    /// 当前是否处于搜索态
    private var isSearching: Bool {
        !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    /// 搜索命中(会话 id → 片段)缓存。每次按键只在 onChange 里算一次,避免
    /// 每个可见行(conversationRow)各自再 search 一遍整段索引(O(可见行数 × 全文))。
    @State private var cachedHitsByID: [UUID: ConversationSearchHit] = [:]
    /// SQLite FTS5 命中的尚未加载进内存的历史会话列表。
    @State private var cachedDiskOnlyHits: [ConversationSearchHit] = []
    /// 是否正在分页加载更多历史会话。
    @State private var isLoadingMoreHistory = false

    /// 跑一次索引搜索得到命中表。无 query 时为空。仅由 searchText 的 onChange 调用。
    private func refreshSearchHits() {
        guard isSearching else {
            cachedHitsByID = [:]
            cachedDiskOnlyHits = []
            return
        }
        var map: [UUID: ConversationSearchHit] = [:]
        var diskOnly: [ConversationSearchHit] = []
        for hit in searchIndex.search(searchText) {
            map[hit.id] = hit
            if hit.isOnDiskOnly {
                diskOnly.append(hit)
            }
        }
        cachedHitsByID = map
        cachedDiskOnlyHits = diskOnly
    }

    /// 过滤后展示的会话:置顶过滤 + 模式过滤 + 标签过滤 + 搜索命中过滤,然后置顶优先(其余维持数组序)。
    private var displayedConversations: [Conversation] {
        if isViewingTrash {
            return viewModel.trashedConversations
                .sorted { ($0.deletedAt ?? .distantPast) > ($1.deletedAt ?? .distantPast) }
        }
        return SidebarFilterPipeline.filter(
            conversations: viewModel.activeConversations,
            selectedTag: selectedTag,
            pinnedOnly: filters.pinnedOnly,
            selectedMode: filters.selectedMode,
            isSearching: isSearching,
            hitsByID: cachedHitsByID
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                header
                #if os(macOS)
                // mac 顶栏自己不画底线，这里补一条，列表才和标题分开。
                Rectangle()
                    .fill(KownTheme.hairline)
                    .frame(height: 1)
                #endif
                if !isViewingTrash {
                    searchField
                    tagFilterBar
                }
            }
            #if os(iOS)
            .ignoresSafeArea(.container, edges: sheetReclaim.header ? .trailing : [])
            #endif
            VStack(spacing: 0) {
                list
                trashBar
            }
            #if os(iOS)
            .ignoresSafeArea(.container, edges: sheetReclaim.list ? .trailing : [])
            #endif
        }
        #if os(iOS)
        // 只有弹窗里的会话列表才需要量。分栏侧栏的右边是对话列，不碰状态图标。
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            // 补齐 >= 0.5pt 容差，折展动画期间不再每帧亚像素写回触发整列重算。
            if SidebarGeometryTolerance.rectChanged(sheetFrame, frame) {
                sheetFrame = frame
                refreshSheetHeaderReclaimHysteresis()
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.safeAreaInsets.trailing
        } action: { inset in
            if abs(sheetTrailingSafeArea - inset) >= SidebarGeometryTolerance.epsilon {
                sheetTrailingSafeArea = inset
                refreshSheetHeaderReclaimHysteresis()
            }
        }
        .onChange(of: viewportMetrics) { _, _ in
            refreshSheetHeaderReclaimHysteresis()
        }
        #endif
        .frame(minWidth: sidebarMinWidth)
        .background(sidebarBackdrop)
        .kownEraseToAnyView()
        // 懒重建:索引只在搜索时用到,所以仅在开始搜索(空→非空)那一刻建一次,
        // 而不是每次会话数组变动都全量重扫 + 对整个大数组做相等性比较(都 O(全部文本))。
        // 折展重建侧栏时共享搜索词仍在，但新实例的内存索引是空的：出现时补建一次索引并恢复命中。
        .onAppear {
            if isSearching {
                Task {
                    await searchIndex.rebuild(viewModel.conversations)
                    refreshSearchHits()
                }
            }
            if !isDrawerPresentation && filters.consumePendingSearchFocusRestore() {
                DispatchQueue.main.async {
                    searchFieldFocused = true
                }
            }
        }
        .onChange(of: searchFieldFocused) { _, focused in
            if isDrawerPresentation {
                filters.isSearchFieldFocused = focused
            }
        }
        .onChange(of: searchText) { old, new in
            // 仅「空→非空」那一刻才重建索引(后台跑),建好后再算命中;其余按键直接用现成索引算命中。
            if old.isEmpty && !new.isEmpty {
                Task {
                    await searchIndex.rebuild(viewModel.conversations)
                    refreshSearchHits()
                }
            } else {
                refreshSearchHits()
            }
        }
        .sheet(item: $promptEditTarget) { target in
            ConversationPromptSheet(viewModel: viewModel, conversationID: target.id)
        }
        .kownEraseToAnyView()
        .sheet(item: $projectSettingsTarget) { target in
            ProjectSettingsSheet(viewModel: viewModel, folderID: target.id)
        }
        .sheet(isPresented: $showConversationTree) {
            ConversationTreeView(viewModel: viewModel)
        }
        .kownEraseToAnyView()
        .sheet(isPresented: $showKnowledgeGraph) {
            KnowledgeGraphView(viewModel: viewModel)
        }
        .sheet(isPresented: $showWorkspaceHub) {
            WorkspaceHubView(viewModel: viewModel, onOpenSettings: onOpenSettings)
        }
        .kownEraseToAnyView()
        .sheet(item: $formLaunchBot) { bot in
            MiniAppFormLauncherView(
                persona: bot,
                onLaunchPrompt: { assembled in
                    launchPinnedBot(bot, initialPrompt: assembled, openFormIfAvailable: false)
                },
                onSendDirectly: { assembled in
                    launchPinnedBot(bot, initialPrompt: assembled, openFormIfAvailable: false)
                    viewModel.send()
                }
            )
        }
        .kownEraseToAnyView()
        .alert("编辑标签", isPresented: Binding(
            get: { tagEditTarget != nil },
            set: { if !$0 { tagEditTarget = nil } }
        )) {
            TextField("用逗号分隔,如 工作, 研究", text: $tagDraft)
            Button("保存") {
                if let id = tagEditTarget?.id {
                    viewModel.setTags(id, tags: tagDraft.split(separator: ",").map(String.init))
                }
                tagEditTarget = nil
            }
            Button("取消", role: .cancel) { tagEditTarget = nil }
        } message: {
            Text("多个标签用逗号分隔")
        }
        .kownEraseToAnyView()
        .alert("新建文件夹", isPresented: $showNewFolder) {
            TextField("文件夹名称", text: $newFolderName)
            Button("创建") { viewModel.createFolder(name: newFolderName) }
            Button("取消", role: .cancel) { }
        }
        .alert("重命名文件夹", isPresented: Binding(
            get: { folderRenameTarget != nil },
            set: { if !$0 { folderRenameTarget = nil } }
        )) {
            TextField("文件夹名称", text: $folderRenameDraft)
            Button("保存") {
                if let id = folderRenameTarget?.id { viewModel.renameFolder(id, name: folderRenameDraft) }
                folderRenameTarget = nil
            }
            Button("取消", role: .cancel) { folderRenameTarget = nil }
        }
        .kownEraseToAnyView()
        .confirmationDialog("清空回收站?将永久删除 \(viewModel.trashedConversations.count) 个会话,不可恢复。",
                            isPresented: $confirmEmptyTrash) {
            Button("清空回收站", role: .destructive) { viewModel.emptyTrash() }
            Button("取消", role: .cancel) { }
        }
        .kownEraseToAnyView()
    }

    /// 底部回收站条:正常态显示「回收站(n)」入口;回收站态显示「返回 + 清空」。
    @ViewBuilder
    private var trashBar: some View {
        let trashCount = viewModel.trashedConversations.count
        if isViewingTrash {
            HStack(spacing: 10) {
                Button {
                    isViewingTrash = false
                } label: {
                    Label("返回会话", systemImage: "chevron.left")
                        .font(.caption.weight(.semibold))
                        #if os(iOS)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        #endif
                }
                .buttonStyle(.plain)
                Spacer()
                Button(role: .destructive) {
                    confirmEmptyTrash = true // pragma: allowlist secret
                } label: {
                    Label("清空", systemImage: "trash")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.red)
                        #if os(iOS)
                        .frame(minHeight: 44)
                        .contentShape(Rectangle())
                        #endif
                }
                .buttonStyle(.plain)
                .disabled(trashCount == 0)
            }
            .padding(.horizontal, 16)
            #if os(iOS)
            .padding(.vertical, 4)
            #else
            .padding(.vertical, 10)
            #endif
            .background {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    #if os(iOS)
                    .ignoresSafeArea(.container, edges: .horizontal)
                    #endif
            }
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 0.5)
                    #if os(iOS)
                    .ignoresSafeArea(.container, edges: .horizontal)
                    #endif
            }
        } else if trashCount > 0 {
            Button {
                isViewingTrash = true // pragma: allowlist secret
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "trash")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text("回收站")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Text("\(trashCount)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                }
                #if os(iOS)
                .frame(minHeight: 44)
                #endif
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            #if os(iOS)
            .padding(.vertical, 4)
            #else
            .padding(.vertical, 10)
            #endif
            .background {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    #if os(iOS)
                    .ignoresSafeArea(.container, edges: .horizontal)
                    #endif
            }
            .overlay(alignment: .top) {
                Rectangle()
                    .fill(Color.primary.opacity(0.07))
                    .frame(height: 0.5)
                    #if os(iOS)
                    .ignoresSafeArea(.container, edges: .horizontal)
                    #endif
            }
        }
    }

    /// 标签与置顶快速过滤条 — 有标签、置顶会话或激活筛选时展示，点选过滤；空状态不占位以保持首卡片对齐。
    @ViewBuilder
    private var tagFilterBar: some View {
        let tags = viewModel.allTags
        let pinnedCount = viewModel.activeConversations.filter(\.pinned).count
        let shouldShow = !tags.isEmpty || pinnedCount > 0 || filters.pinnedOnly || filters.selectedMode != nil
        if shouldShow {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    tagChip("全部", active: selectedTag == nil && !filters.pinnedOnly && filters.selectedMode == nil) {
                        selectedTag = nil
                        filters.pinnedOnly = false
                        filters.selectedMode = nil
                    }
                    if pinnedCount > 0 || filters.pinnedOnly {
                        tagChip(pinnedCount > 0 ? "置顶 \(pinnedCount)" : "置顶", icon: "pin.fill", active: filters.pinnedOnly) {
                            filters.pinnedOnly.toggle()
                        }
                    }
                    ForEach(tags, id: \.self) { tag in
                        tagChip(tag, active: selectedTag == tag) {
                            selectedTag = (selectedTag == tag) ? nil : tag
                        }
                    }
                    if filters.hasActiveFilters {
                        tagChip("清空", icon: "xmark.circle.fill", active: false) {
                            filters.clearAllFilters()
                        }
                    }
                }
                .padding(.horizontal, AdaptiveLayoutPolicy.splitColumnHorizontalInset)
            }
            .padding(.bottom, 4)
        }
    }

    private func tagChip(_ label: String, icon: String? = nil, active: Bool, _ tap: @escaping () -> Void) -> some View {
        Button(action: tap) {
            HStack(spacing: 4) {
                if let icon {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .bold))
                }
                Text(label)
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(active ? Color.white : Color.primary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(active ? currentModeTint : Color.primary.opacity(0.07), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(active ? Color.white.opacity(0.24) : Color.primary.opacity(0.06), lineWidth: 1)
            }
            #if os(iOS)
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    /// 顶部搜索框 — 自绘以贴合现有侧栏视觉(沿用 material + 圆角风格)。
    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索会话内容", text: searchTextBinding)
                .textFieldStyle(.plain)
                .font(.callout)
                .focused($searchFieldFocused)
                #if os(iOS)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                #else
                .onKeyPress(.escape) {
                    guard isSearching else { return .ignored }
                    searchText = ""
                    return .handled
                }
                #endif
            if isSearching {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(.secondary)
                        #if os(iOS)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        #endif
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空搜索关键词")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, isSearching ? 2 : 12)
        // 搜索框高度和对话列模式按钮一致，分栏时两条控件落在同一水平线上。
        // 高度锁成 44，搜索框不会被字体撑高，下面的会话卡片才能和介绍卡齐平。
        .frame(height: AdaptiveLayoutPolicy.splitControlHeight)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 15, style: .continuous)
                .strokeBorder(currentModeTint.opacity(0.14), lineWidth: 1)
        }
        .kownEraseToAnyView()
        // 收成一个元素，边框就是搜索框自己。图标和输入框分开时，端到端量不到这条控件的顶边。
        .accessibilityElement(children: .combine)
        .accessibilityLabel("搜索会话内容")
        .accessibilityIdentifier("kown.sidebar.search")
        // 左右边距和会话卡片、对话列内容共用 16 点，避免搜索框比下面的卡片更靠外。
        .padding(.horizontal, AdaptiveLayoutPolicy.splitColumnHorizontalInset)
        .padding(.vertical, AdaptiveLayoutPolicy.splitControlVerticalPadding)
        // 搜索行总高度和模式栏相同，下面的会话卡片才能和介绍卡齐平。
        .frame(height: AdaptiveLayoutPolicy.splitControlRowHeight())
    }

    private var header: some View {
        #if os(iOS)
        mobileHeader
        #else
        desktopHeader
        #endif
    }

    private var desktopHeader: some View {
        HStack(spacing: 10) {
            KownModeMark(mode: viewModel.currentMode, size: 32)
                .shadow(color: currentModeTint.opacity(0.12), radius: 8, x: 0, y: 4)

            VStack(alignment: .leading, spacing: 2) {
                Text("会话")
                    .font(.system(.headline, design: .rounded).weight(.black))
                    .lineLimit(1)
                Text("\(viewModel.currentMode.localizedDisplayName) · \(viewModel.activeConversations.count) 个会话 · \(viewModel.conversationFolders.count) 个文件夹")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
            }
            .frame(minWidth: 92, alignment: .leading)
            .layoutPriority(1)

            Spacer(minLength: 8)

            desktopHeaderButton("square.grid.2x2.fill", help: "AI 工作台中心") {
                present(.workspaceHub)
            }
            desktopHeaderMenu
            desktopHeaderButton("square.and.pencil", filled: true, help: "新建会话") { // pragma: allowlist secret
                viewModel.newConversation(mode: viewModel.currentMode)
                onSelectConversation()
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background {
            ZStack {
                Rectangle().fill(.thinMaterial)
                LinearGradient(
                    colors: [currentModeTint.opacity(0.08), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    private var desktopHeaderMenu: some View {
        Menu {
            Button {
                present(.workspaceHub)
            } label: {
                Label("AI 工作台中心", systemImage: "square.grid.2x2.fill")
            }
            Divider()
            Button {
                present(.conversationTree) // pragma: allowlist secret
            } label: {
                Label("对话树画布", systemImage: "arrow.triangle.branch")
            }
            Button {
                present(.knowledgeGraph) // pragma: allowlist secret
            } label: {
                Label("知识图谱", systemImage: "point.3.connected.trianglepath.dotted")
            }
            Button {
                newFolderName = ""
                showNewFolder = true // pragma: allowlist secret
            } label: {
                Label("新建文件夹", systemImage: "folder.badge.plus")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(currentModeTint)
                .frame(width: 31, height: 31)
                .background(Color.platformControlBackground.opacity(0.66), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(currentModeTint.opacity(0.14), lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .help("更多侧栏操作")
        .accessibilityLabel("更多侧栏操作")
    }

    private func desktopHeaderButton(
        _ symbol: String,
        filled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(filled ? .white : currentModeTint)
                .frame(width: 31, height: 31)
                .background(
                    filled ? currentModeTint : Color.platformControlBackground.opacity(0.66),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(filled ? Color.white.opacity(0.24) : currentModeTint.opacity(0.14), lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.borderless)
        .help(help)
        .accessibilityLabel(help)
    }

    #if os(iOS)
    private var mobileHeader: some View {
        // 间距收到 8 点，300 点侧栏里「会话库」才能保持一行，左右按钮也不画出搜索框的边。
        HStack(spacing: 8) {
            if let onClose {
                // 弹窗里用关闭按钮代替模式图标，标题只留「会话库」这一行。
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .background(.regularMaterial, in: Circle())
                        .overlay {
                            Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭")
                .accessibilityIdentifier("kown.sidebar.close")
            } else {
                KownModeMark(mode: viewModel.currentMode, size: 40)
                    // 端到端用这个标识确认模式图标没有画出侧栏左缘。
                    .accessibilityIdentifier("kown.sidebar.mark")
            }

            // 主标题单独垂直居中，和对话列「新会话」落在同一条中线上。副标题叠在标题下面，不把「会话库」顶上去。
            // 这一列吃掉剩余宽度。副标题按自身宽度撑开时，顶栏会比 300 点侧栏更宽，图标和新建按钮会被裁掉。
            ZStack(alignment: .leading) {
                Text("会话库")
                    .font(.headline.weight(.black))
                    // 标题保持一行。列被压窄时，「会话库」会折成两行，中线也会离开对话标题。
                    .lineLimit(1)
                    .accessibilityIdentifier("kown.sidebar.title")
                Text("\(viewModel.activeConversations.count) 个会话 · \(viewModel.currentMode.localizedDisplayName)") // pragma: allowlist secret
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .offset(y: 20)
            }
            // 至少留出「会话库」的宽度，剩余空间再给副标题缩小显示。
            .frame(minWidth: 56, maxWidth: .infinity, alignment: .leading)

            Spacer(minLength: 4)

            // 五个按钮在内屏分栏侧栏里排一行会挤爆；放得下就全展开，否则收进更多菜单。
            ViewThatFits(in: .horizontal) {
                mobileHeaderFullActions
                mobileHeaderCompactActions
            }
        }
        .padding(.horizontal, AdaptiveLayoutPolicy.splitColumnHorizontalInset)
        // 顶栏高度固定，对话列标题行才能和「会话库」落在同一条水平带上。
        .frame(height: AdaptiveLayoutPolicy.splitHeaderHeight)
        .background {
            ZStack {
                Rectangle().fill(.thinMaterial)
                LinearGradient(
                    colors: [currentModeTint.opacity(0.14), viewModel.currentMode.kownSecondaryTint.opacity(0.08), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            // 弹窗里的按钮要让开状态列，顶栏底色仍铺到左右边缘。外屏横屏的状态列在左侧。
            .ignoresSafeArea(.container, edges: onClose != nil ? .horizontal : [])
        }
        .overlay(alignment: .bottom) {
            // 底线画在 64 点顶栏里面，搜索框的起点才和模式栏一致。
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
    }

    /// 宽度足够时保留原来的五个独立按钮：设置、对话树、知识图谱、新建文件夹、新建会话。
    private var mobileHeaderFullActions: some View {
        HStack(spacing: 8) {
            headerIconButton("gearshape.fill", help: "设置", action: onOpenSettings)
            headerIconButton("arrow.triangle.branch", help: "对话树画布") {
                present(.conversationTree) // pragma: allowlist secret
            }
            headerIconButton("point.3.connected.trianglepath.dotted", help: "知识图谱") {
                present(.knowledgeGraph) // pragma: allowlist secret
            }
            headerIconButton("folder.badge.plus", help: "新建文件夹") {
                newFolderName = ""
                showNewFolder = true // pragma: allowlist secret
            }
            headerIconButton("square.and.pencil", help: "新建会话") {
                viewModel.newConversation(mode: viewModel.currentMode)
                onSelectConversation()
            }
        }
    }

    /// 侧栏偏窄时只留设置和新建会话，其余入口收到更多菜单，动作都不删除。
    private var mobileHeaderCompactActions: some View {
        HStack(spacing: 8) {
            headerIconButton("gearshape.fill", help: "设置", action: onOpenSettings)
            mobileHeaderOverflowMenu
            headerIconButton("square.and.pencil", help: "新建会话") {
                viewModel.newConversation(mode: viewModel.currentMode)
                onSelectConversation()
            }
        }
    }

    /// 与桌面 `desktopHeaderMenu` 类似：对话树 / 知识图谱 / 新建文件夹仍可从菜单进入。
    private var mobileHeaderOverflowMenu: some View {
        Menu {
            Button {
                present(.workspaceHub)
            } label: {
                Label("AI 工作台中心", systemImage: "square.grid.2x2.fill")
            }
            Divider()
            Button {
                present(.conversationTree) // pragma: allowlist secret
            } label: {
                Label("对话树画布", systemImage: "arrow.triangle.branch")
            }
            Button {
                present(.knowledgeGraph) // pragma: allowlist secret
            } label: {
                Label("知识图谱", systemImage: "point.3.connected.trianglepath.dotted")
            }
            Button {
                newFolderName = ""
                showNewFolder = true // pragma: allowlist secret
            } label: {
                Label("新建文件夹", systemImage: "folder.badge.plus")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(currentModeTint)
                // 更多侧栏操作和旁边的设置按钮用同一点击尺寸，44 点。
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(currentModeTint.opacity(0.18), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .help("更多侧栏操作")
        .accessibilityLabel("更多侧栏操作")
    }

    private func headerIconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(currentModeTint)
                // 侧栏顶栏按钮加大点击区域，Duo 内屏上更容易点中设置和新建。
                .frame(width: 44, height: 44)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(currentModeTint.opacity(0.18), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(help)
        // 设置入口给端到端测试一个稳定标识，避免和页面里其他「设置」按钮撞名。
        .accessibilityIdentifier(help == "设置" ? "kown.openSettings" : "kown.sidebar.\(help)")
    }

    #endif

    @ViewBuilder
    private var list: some View {
        let activeConversations = viewModel.activeConversations
        let displayed = displayedConversations
        if isViewingTrash && displayed.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "trash")
                    .font(.system(size: 30, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 62, height: 62)
                    .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                Text("回收站为空")
                    .font(.headline.weight(.bold))
            }
            .padding(22)
            .frame(maxHeight: .infinity)
        } else if !isViewingTrash && activeConversations.isEmpty {
            ScrollView {
                VStack(spacing: isDrawerPresentation ? 11 : 9) {
                    if SidebarTouchMetrics.showsWorkspaceHubQuickEntry(isViewingTrash: isViewingTrash, isSearching: isSearching) {
                        workspaceHubQuickEntryCard
                        if !pinnedBots.isEmpty {
                            pinnedBotsSection
                        }
                    }
                    VStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.bubble.right")
                            .font(.system(size: 32, weight: .semibold))
                            .foregroundStyle(currentModeTint)
                            .frame(width: 66, height: 66)
                            .background(currentModeTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        Text("还没有会话")
                            .font(.headline.weight(.bold))
                        // 新建已经不在窗口右上角，侧栏和模式栏里都有新建入口。
                        Text("点新建按钮,或直接在底部输入一条问题。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                    }
                    .padding(22)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 22, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                    }
                }
                #if os(iOS)
                .padding(.horizontal, AdaptiveLayoutPolicy.splitColumnHorizontalInset)
                .padding(.top, AdaptiveLayoutPolicy.splitSidebarContentTopInset)
                .padding(.bottom, isDrawerPresentation ? 26 : 20)
                #else
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                #endif
            }
            #if os(iOS)
            .contentMargins(.top, 0, for: .scrollContent)
            #endif
        } else if !isViewingTrash && filters.hasActiveFilters && displayed.isEmpty && cachedDiskOnlyHits.isEmpty {
            // 搜索或标签/置顶筛选无结果：提供当前条件说明、一键清空筛选及基于搜索词直接新建会话。
            let trimmedQuery = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = SidebarFilterPipeline.activeFilterSummary(
                searchText: searchText,
                selectedTag: selectedTag,
                pinnedOnly: filters.pinnedOnly,
                selectedMode: filters.selectedMode
            )
            VStack(spacing: 12) {
                Image(systemName: isSearching ? "magnifyingglass" : "line.3.horizontal.decrease.circle")
                    .font(.system(size: 28, weight: .semibold))
                    .foregroundStyle(currentModeTint)
                    .frame(width: 58, height: 58)
                    .background(currentModeTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .accessibilityHidden(true)
                Text("没有匹配的会话")
                    .font(.headline.weight(.bold))
                Text(summary.isEmpty ? "换个关键词或清空筛选试试。" : "当前条件：\(summary)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                VStack(spacing: 8) {
                    Button {
                        filters.clearAllFilters()
                    } label: {
                        Label("清空搜索与筛选", systemImage: "arrow.counterclockwise")
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                            #if os(iOS)
                            .frame(minHeight: 44)
                            #endif
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(currentModeTint)
                    .accessibilityIdentifier("kown.sidebar.clearEmptyFilter")

                    if !trimmedQuery.isEmpty {
                        Button {
                            viewModel.newConversation(mode: viewModel.currentMode)
                            viewModel.prompt = trimmedQuery
                            viewModel.focusInputRequest &+= 1
                            filters.clearAllFilters()
                            onSelectConversation()
                        } label: {
                            Label("用「\(String(trimmedQuery.prefix(12)))」新建会话", systemImage: "square.and.pencil")
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                #if os(iOS)
                                .frame(minHeight: 44)
                                #endif
                        }
                        .buttonStyle(.bordered)
                        .tint(currentModeTint)
                        .accessibilityLabel("用搜索关键词新建会话")
                    }
                }
            }
            .padding(20)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            let branchRelativesByID = isViewingTrash ? [:] : makeBranchRelativesByID(from: activeConversations)
            let sections = SidebarConversationSections.build(
                displayed: displayed,
                groupingActive: groupingActive,
                isViewingTrash: isViewingTrash
            )
            ScrollView {
                LazyVStack(spacing: isDrawerPresentation ? 9 : 7) {
                    if !isViewingTrash && !isSearching {
                        workspaceHubQuickEntryCard
                        if !pinnedBots.isEmpty {
                            pinnedBotsSection
                        }
                    }
                    if !sections.pinned.isEmpty {
                        pinnedSection(
                            conversations: sections.pinned,
                            branchRelativesByID: branchRelativesByID
                        )
                    }
                    if groupingActive {
                        ForEach(sortedFolders) { folder in
                            folderSection(
                                folder,
                                conversations: sections.byFolder[folder.id] ?? [],
                                branchRelativesByID: branchRelativesByID
                            )
                        }
                        ungroupedSection(
                            conversations: sections.ungrouped,
                            branchRelativesByID: branchRelativesByID
                        )
                    } else {
                        if !sections.pinned.isEmpty && !sections.ungrouped.isEmpty {
                            groupHeaderLabel(
                                icon: "clock.arrow.circlepath",
                                collapsed: nil,
                                name: "最近会话",
                                count: sections.ungrouped.count,
                                tint: .secondary,
                                hasStreamingActivity: false
                            )
                        }
                        ForEach(sections.ungrouped) { conv in
                            conversationRow(conv, branchRelatives: branchRelativesByID[conv.id] ?? [])
                        }
                    }
                    if isSearching && !cachedDiskOnlyHits.isEmpty {
                        groupHeaderLabel(
                            icon: "internaldrive",
                            collapsed: nil,
                            name: "历史归档命中",
                            count: cachedDiskOnlyHits.count,
                            tint: .secondary,
                            hasStreamingActivity: false
                        )
                        ForEach(cachedDiskOnlyHits) { hit in
                            Button {
                                if viewModel.openConversationByID(hit.id, scrollToTurnID: hit.turnID) {
                                    onSelectConversation()
                                }
                            } label: {
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Image(systemName: "clock.arrow.circlepath")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(.secondary)
                                        Text((hit.conversationTitle?.isEmpty == false) ? hit.conversationTitle! : "历史会话")
                                            .font(.subheadline.weight(.semibold))
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Spacer(minLength: 4)
                                    }
                                    if !hit.snippet.isEmpty {
                                        Text(hit.snippet)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                    }
                                }
                                .padding(.horizontal, 12)
                                .padding(.vertical, 9)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !isViewingTrash && !isSearching && viewModel.hasMoreStoredConversations {
                        Button {
                            guard !isLoadingMoreHistory else { return }
                            isLoadingMoreHistory = true
                            Task {
                                _ = await viewModel.loadNextPage()
                                isLoadingMoreHistory = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                if isLoadingMoreHistory {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.down.circle")
                                }
                                Text(isLoadingMoreHistory ? "正在加载历史会话…" : "加载更多历史会话（共 \(viewModel.totalStoredConversationCount) 条）")
                                    .font(.caption.weight(.semibold))
                            }
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 10)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isLoadingMoreHistory)
                    }
                }
                #if os(iOS)
                // 会话卡片左右边距和搜索框一致，卡片边缘不再比搜索框更靠外。
                .padding(.horizontal, AdaptiveLayoutPolicy.splitColumnHorizontalInset)
                // 列表顶部留白和介绍卡相同，第一张会话卡片与介绍卡顶边齐平。
                .padding(.top, AdaptiveLayoutPolicy.splitSidebarContentTopInset)
                .padding(.bottom, isDrawerPresentation ? 26 : 20)
                #else
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
                #endif
            }
            #if os(iOS)
            // 系统滚动边距会把第一张卡片再往下推。顶边距改由上面的固定留白决定。
            .contentMargins(.top, 0, for: .scrollContent)
            #endif
        }
    }

    /// 分支血缘:与给定会话相关、可一键切换的会话 —— 父会话 + 同源兄弟分支 + 它的子分支。
    /// 一次性建索引,避免每个会话行都全表扫描(O(N²))。
    private func makeBranchRelativesByID(from activeConversations: [Conversation]) -> [UUID: [BranchRelative]] {
        let byID = Dictionary(uniqueKeysWithValues: activeConversations.map { ($0.id, $0) })
        var childrenByParent: [UUID: [Conversation]] = [:]
        for conv in activeConversations {
            if let parentID = conv.parentConversationID {
                childrenByParent[parentID, default: []].append(conv)
            }
        }

        func title(_ c: Conversation) -> String {
            c.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "未命名会话" : c.title
        }

        var result: [UUID: [BranchRelative]] = [:]
        for conv in activeConversations {
            var relatives: [BranchRelative] = []
            if let parentID = conv.parentConversationID {
                if let parent = byID[parentID] {
                    relatives.append((parent.id, title(parent), true)) // pragma: allowlist secret
                }
                for sibling in childrenByParent[parentID] ?? [] where sibling.id != conv.id {
                    relatives.append((sibling.id, title(sibling), false))
                }
            }
            for child in childrenByParent[conv.id] ?? [] {
                relatives.append((child.id, title(child), false))
            }
            if !relatives.isEmpty { result[conv.id] = relatives }
        }
        return result
    }

    /// 单条会话行(含搜索命中片段)。分组与平铺共用。
    @ViewBuilder
    private func conversationRow(_ conv: Conversation, branchRelatives: [BranchRelative]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ConversationRowView(
                conversation: conv,
                isSelected: viewModel.selectedConversationID == conv.id,
                isRenaming: renamingID == conv.id,
                renameDraft: $renameDraft,
                onSelect: {
                    viewModel.selectConversation(conv.id)
                    onSelectConversation()
                },
                onStartRename: {
                    renameDraft = conv.title
                    renamingID = conv.id
                },
                onCommitRename: {
                    let trimmed = renameDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty {
                        viewModel.renameConversation(conv.id, title: trimmed)
                    }
                    renamingID = nil
                },
                onCancelRename: { renamingID = nil },
                onDelete: { viewModel.deleteConversation(conv.id) },
                onEditSystemPrompt: { present(.conversationPrompt(conv.id)) },
                onTogglePin: { viewModel.togglePinned(conv.id) },
                onEditTags: {
                    tagDraft = conv.tags.joined(separator: ", ")
                    tagEditTarget = IdentifiedID(id: conv.id)
                },
                inTrash: isViewingTrash,
                onRestore: { viewModel.restoreConversation(conv.id) },
                onPurge: { viewModel.permanentlyDeleteConversation(conv.id) },
                folders: viewModel.conversationFolders,
                onMoveToFolder: { viewModel.setFolder(conv.id, folderID: $0) },
                branchRelatives: isViewingTrash ? [] : branchRelatives,
                onSwitchTo: { id in
                    viewModel.selectConversation(id)
                    onSelectConversation()
                },
                isStreaming: !isViewingTrash && isConversationStreaming(conv.id),
                isDrawerPresentation: isDrawerPresentation,
                isWideSidebar: isWideSidebarPresentation
            )
            if !isViewingTrash, let hit = cachedHitsByID[conv.id], let snippet = highlightedSnippet(hit) {
                snippet
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .padding(.horizontal, 14)
                    .padding(.top, 3)
                    .padding(.bottom, 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        viewModel.selectConversation(conv.id)
                        onSelectConversation()
                    }
            }
        }
        // 收成一块，端到端量到的是整张会话卡片，不是里面的标题或图标。
        .accessibilityElement(children: .contain)
        // 端到端测试用这一行量会话卡片的顶边，确认它和对话列介绍卡对齐。
        .accessibilityIdentifier("kown.sidebar.conversation")
    }

    // MARK: - AI 工作台中心快捷入口 & 置顶助手 (Bots)

    /// 侧栏顶部一键打开「AI 工作台中心」的醒目快捷卡片。
    private var workspaceHubQuickEntryCard: some View {
        Button {
            present(.workspaceHub)
        } label: {
            HStack(spacing: 9) {
                Image(systemName: "square.grid.2x2.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(
                        LinearGradient(
                            colors: [currentModeTint, viewModel.currentMode.kownSecondaryTint],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                    )
                VStack(alignment: .leading, spacing: 1) {
                    Text("AI 工作台中心")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text("待办 · 会议交付 · 评测 · 自动化")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 15, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 15, style: .continuous)
                    .strokeBorder(currentModeTint.opacity(0.18), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开 AI 工作台中心")
        .accessibilityIdentifier("kown.sidebar.workspaceHub")
    }

    /// 侧栏可折叠的「置顶助手 (Bots)」常驻快捷区：点击即创建或切入绑定好模式/阵容/系统提示的专属会话。
    private var pinnedBotsSection: some View {
        let bots = pinnedBots
        let botTint = PersonaSettingsView.tint
        return VStack(spacing: isDrawerPresentation ? 7 : 5) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                        botsSectionCollapsed.toggle()
                    }
                } label: {
                    groupHeaderLabel(
                        icon: "sparkles.rectangle.stack.fill",
                        collapsed: botsSectionCollapsed,
                        name: "置顶助手",
                        count: bots.count,
                        tint: botTint,
                        hasStreamingActivity: false
                    )
                }
                .buttonStyle(.plain)

                Menu {
                    ForEach(viewModel.personaStore.personas) { persona in
                        Button {
                            var updated = persona
                            updated.pinnedToSidebar.toggle()
                            viewModel.personaStore.update(updated)
                        } label: {
                            if persona.pinnedToSidebar {
                                Label(persona.name, systemImage: "pin.fill")
                            } else {
                                Text(persona.name)
                            }
                        }
                    }
                } label: {
                    Image(systemName: "pin.circle")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(botTint)
                        .frame(width: 26, height: 26)
                        #if os(iOS)
                        .frame(minWidth: 44, minHeight: 44)
                        .contentShape(Rectangle())
                        #endif
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .accessibilityLabel("管理侧栏置顶助手")
                .help("管理侧栏置顶助手")
            }

            if !botsSectionCollapsed {
                ForEach(bots) { bot in
                    pinnedBotRow(bot, tint: botTint)
                }
            }
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(botTint.opacity(0.055))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(botTint.opacity(0.16), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.sidebar.pinnedBotsSection")
    }

    private func pinnedBotRow(_ bot: Persona, tint: Color) -> some View {
        HStack(spacing: 8) {
            Button {
                launchPinnedBot(bot, initialPrompt: nil, openFormIfAvailable: false)
            } label: {
                HStack(spacing: 9) {
                    PersonaIconView(persona: bot, side: 28, tint: tint)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 5) {
                            Text(bot.name)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let mode = bot.preferredMode {
                                Text(mode.localizedDisplayName)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(mode.kownTint)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(mode.kownTint.opacity(0.12), in: Capsule())
                            }
                        }
                        if !bot.summary.isEmpty {
                            Text(bot.summary)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if bot.hasMiniAppForm {
                #if os(iOS)
                let hitSize = SidebarTouchMetrics.pinnedBotFormButtonHitTarget(isIOS: true)
                #else
                let hitSize = SidebarTouchMetrics.pinnedBotFormButtonHitTarget(isIOS: false)
                #endif
                Button {
                    present(.miniAppForm(bot.id))
                } label: {
                    Image(systemName: "list.bullet.rectangle.portrait")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint)
                        .frame(width: 28, height: 28)
                        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .frame(minWidth: hitSize, minHeight: hitSize)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("打开小程序填空表单")
                .accessibilityLabel("打开 \(bot.name) 小程序表单")
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .contextMenu {
            if bot.hasMiniAppForm {
                Button {
                    present(.miniAppForm(bot.id))
                } label: {
                    Label("填写表单启动", systemImage: "list.bullet.rectangle.portrait")
                }
            }
            Button {
                launchPinnedBot(bot, initialPrompt: nil, openFormIfAvailable: false, forceNewConversation: true)
            } label: {
                Label("新建专属会话", systemImage: "square.and.pencil")
            }
            Button {
                if let data = try? bot.exportKownBotJSON(),
                   let text = String(data: data, encoding: .utf8) {
                    Platform.copyText(text)
                }
            } label: {
                Label("复制脱敏 .kownbot 包", systemImage: "square.and.arrow.up")
            }
            Divider()
            Button {
                var updated = bot
                updated.pinnedToSidebar = false
                viewModel.personaStore.update(updated)
            } label: {
                Label("取消侧栏置顶", systemImage: "pin.slash")
            }
        }
    }

    /// 点击侧栏置顶助手：优先复用已绑定的空白专属会话，否则创建并切入绑定好模式、阵容与系统提示的新会话。
    private func launchPinnedBot(
        _ bot: Persona,
        initialPrompt: String?,
        openFormIfAvailable: Bool,
        forceNewConversation: Bool = false
    ) {
        if openFormIfAvailable && bot.hasMiniAppForm && initialPrompt == nil {
            present(.miniAppForm(bot.id))
            return
        }
        SidebarBotLauncher.launch(
            viewModel: viewModel,
            bot: bot,
            initialPrompt: initialPrompt,
            forceNewConversation: forceNewConversation
        )
        onSelectConversation()
    }

    // MARK: - 置顶与文件夹分组

    /// 置顶会话独立卡片区:有置顶会话时展示在列表顶部,无置顶时不占位以保持首张卡片与对话列顶边齐平。
    private func pinnedSection(
        conversations convs: [Conversation],
        branchRelativesByID: [UUID: [BranchRelative]]
    ) -> some View {
        let hasStreaming = SidebarConversationSections.containsStreamingConversation(
            convs,
            isRunning: viewModel.isRunning,
            runningConversationID: viewModel.runningConvID
        )
        return VStack(spacing: isDrawerPresentation ? 8 : 6) {
            groupHeaderLabel(
                icon: "pin.fill",
                collapsed: nil,
                name: "置顶会话",
                count: convs.count,
                tint: currentModeTint,
                hasStreamingActivity: hasStreaming
            )
            ForEach(convs) { conv in
                conversationRow(conv, branchRelatives: branchRelativesByID[conv.id] ?? [])
            }
        }
        .padding(8)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(currentModeTint.opacity(0.055))
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(currentModeTint.opacity(0.16), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.sidebar.pinnedSection")
    }

    /// 仅在「无活跃筛选 + 非回收站 + 有文件夹」时按文件夹分组展示。
    private var groupingActive: Bool {
        !filters.hasActiveFilters && !isViewingTrash && !viewModel.conversationFolders.isEmpty
    }

    private var sortedFolders: [ConversationFolder] {
        viewModel.conversationFolders.sorted { $0.createdAt < $1.createdAt }
    }

    @ViewBuilder
    private func folderSection(
        _ folder: ConversationFolder,
        conversations convs: [Conversation],
        branchRelativesByID: [UUID: [BranchRelative]]
    ) -> some View {
        let collapsed = collapsedFolders.contains(folder.id)
        let folderTint = folder.color?.swiftUIColor ?? currentModeTint
        let hasStreaming = SidebarConversationSections.containsStreamingConversation(
            convs,
            isRunning: viewModel.isRunning,
            runningConversationID: viewModel.runningConvID
        )
        VStack(spacing: isDrawerPresentation ? 8 : 7) {
            HStack(spacing: 4) {
                Button {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                        filters.toggleFolderCollapsed(folder.id)
                    }
                } label: {
                    // 项目空间:用项目自己的图标与标识色;未配置时回退 folder.fill + 模式色。
                    groupHeaderLabel(
                        icon: folder.icon ?? "folder.fill",
                        collapsed: collapsed,
                        name: folder.name,
                        count: convs.count,
                        tint: folderTint,
                        hasStreamingActivity: collapsed && hasStreaming
                    )
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(collapsed ? "展开" : "折叠")文件夹 \(folder.name)，共 \(convs.count) 个会话")
                #if os(iOS)
                folderActionsMenu(folder)
                #endif
            }
            .contextMenu {
                folderActionItems(folder)
            }
            if !collapsed {
                ForEach(convs) { conv in
                    conversationRow(conv, branchRelatives: branchRelativesByID[conv.id] ?? [])
                }
            }
        }
    }

    @ViewBuilder
    private func folderActionItems(_ folder: ConversationFolder) -> some View {
        Button {
            viewModel.newConversation(mode: viewModel.currentMode, inFolder: folder.id)
            onSelectConversation()
        } label: {
            Label("在项目中新建会话", systemImage: "square.and.pencil")
        }
        Button { present(.projectSettings(folder.id)) } label: {
            Label("项目设置…", systemImage: "gearshape")
        }
        Divider()
        Button { folderRenameDraft = folder.name; folderRenameTarget = IdentifiedID(id: folder.id) } label: {
            Label("重命名文件夹", systemImage: "pencil")
        }
        Button(role: .destructive) { viewModel.deleteFolder(folder.id) } label: {
            Label("删除文件夹", systemImage: "trash")
        }
    }

    #if os(iOS)
    private func folderActionsMenu(_ folder: ConversationFolder) -> some View {
        Menu {
            folderActionItems(folder)
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.05), in: Circle())
                // 圆点仍画 30 点，点击范围放大到 44 点。
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel("文件夹 \(folder.name) 的更多操作")
    }
    #endif

    @ViewBuilder
    private func ungroupedSection(
        conversations convs: [Conversation],
        branchRelativesByID: [UUID: [BranchRelative]]
    ) -> some View {
        if !convs.isEmpty {
            VStack(spacing: isDrawerPresentation ? 8 : 7) {
                groupHeaderLabel(
                    icon: "tray",
                    collapsed: nil,
                    name: "未分组",
                    count: convs.count,
                    tint: .secondary,
                    hasStreamingActivity: false
                )
                ForEach(convs) { conv in
                    conversationRow(conv, branchRelatives: branchRelativesByID[conv.id] ?? [])
                }
            }
        }
    }

    private func groupHeaderLabel(
        icon: String,
        collapsed: Bool?,
        name: String,
        count: Int,
        tint: Color,
        hasStreamingActivity: Bool
    ) -> some View {
        HStack(spacing: 8) {
            if let collapsed {
                Image(systemName: "chevron.right")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.secondary)
                    .rotationEffect(.degrees(collapsed ? 0 : 90))
                    .frame(width: 14)
            }
            Image(systemName: icon)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(name)
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if hasStreamingActivity {
                SidebarStreamingDot(tint: tint)
            }
            Text("\(count)")
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
                .monospacedDigit()
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(tint.opacity(0.12), in: Capsule())
        }
        .padding(.horizontal, 8)
        #if os(iOS)
        .frame(minHeight: 44)
        #else
        .padding(.vertical, 5)
        #endif
        .contentShape(Rectangle())
    }

    private var sidebarBackdrop: some View {
        ZStack {
            Color.platformWindowBackground
            LinearGradient(
                colors: [currentModeTint.opacity(0.08), Color.clear],
                startPoint: .topLeading,
                endPoint: .center
            )
            RadialGradient(
                colors: [viewModel.currentMode.kownSecondaryTint.opacity(0.08), Color.clear],
                center: .bottomTrailing,
                startRadius: 40,
                endRadius: 360
            )
        }
        // 底色铺到窗口上下边缘。内屏竖屏的状态栏那一段原先是一块白底，和右侧对话列接不上。
        .ignoresSafeArea()
    }

    private var currentModeTint: Color {
        viewModel.currentMode.kownTint
    }

    private var sidebarMinWidth: CGFloat {
        #if os(iOS)
        // 下调至 248pt（≤ innerSplitSidebarWidth 下限 252pt），彻底消除 669×951 下 256pt 侧栏容器的 12pt 溢出冲突。
        return 248
        #else
        return 260
        #endif
    }

    /// 把命中片段渲染成带高亮的富文本(命中子串加粗 + 强调色)。
    private func highlightedSnippet(_ hit: ConversationSearchHit) -> Text? {
        guard !hit.snippet.isEmpty else { return nil }
        guard let range = hit.highlight else { return Text(hit.snippet) }
        let pre = String(hit.snippet[hit.snippet.startIndex..<range.lowerBound])
        let match = String(hit.snippet[range])
        let post = String(hit.snippet[range.upperBound..<hit.snippet.endIndex])
        return Text(pre)
            + Text(match).foregroundColor(.accentColor).fontWeight(.semibold)
            + Text(post)
    }
}

/// 侧栏触控热区与工作台常驻入口策略（纯值逻辑，便于单元测试验证）。
enum SidebarTouchMetrics {
    /// 置顶小程序助手右侧表单按钮等效点击热区：iOS 满足 Apple HIG >= 44×44pt，macOS 保持 28×28pt。
    static func pinnedBotFormButtonHitTarget(isIOS: Bool) -> CGFloat {
        isIOS ? 44 : 28
    }

    /// 非回收站、非搜索态下即使会话列表为空也保留工作台中心快捷入口，便于冷启动直达 180° 同传与工作台。
    static func showsWorkspaceHubQuickEntry(isViewingTrash: Bool, isSearching: Bool) -> Bool {
        !isViewingTrash && !isSearching
    }
}

/// 侧栏会话列表分区模型(纯数据逻辑,便于单测验证置顶区、文件夹分组与后台流式状态)。
struct SidebarConversationSections {
    let pinned: [Conversation]
    let byFolder: [UUID: [Conversation]]
    let ungrouped: [Conversation]

    static func build(
        displayed: [Conversation],
        groupingActive: Bool,
        isViewingTrash: Bool
    ) -> SidebarConversationSections {
        guard !isViewingTrash else {
            return SidebarConversationSections(pinned: [], byFolder: [:], ungrouped: displayed)
        }

        let pinned = displayed.filter(\.pinned)
        let regular = displayed.filter { !$0.pinned }

        guard groupingActive else {
            return SidebarConversationSections(pinned: pinned, byFolder: [:], ungrouped: regular)
        }

        var byFolder: [UUID: [Conversation]] = [:]
        var ungrouped: [Conversation] = []
        for conv in regular {
            if let folderID = conv.folderID {
                byFolder[folderID, default: []].append(conv)
            } else {
                ungrouped.append(conv)
            }
        }
        return SidebarConversationSections(pinned: pinned, byFolder: byFolder, ungrouped: ungrouped)
    }

    static func containsStreamingConversation(
        _ conversations: [Conversation],
        isRunning: Bool,
        runningConversationID: UUID?
    ) -> Bool {
        guard isRunning, let runningConversationID else { return false }
        return conversations.contains { $0.id == runningConversationID }
    }
}

/// 置顶助手与小程序表单提交的公共启动器（供 SidebarView 与 RootView 顶层 Sheet 共用）。
enum SidebarBotLauncher {
    @MainActor
    static func launch(
        viewModel: AppViewModel,
        bot: Persona,
        initialPrompt: String?,
        forceNewConversation: Bool = false
    ) {
        let targetMode = bot.preferredMode ?? viewModel.currentMode
        if !forceNewConversation,
           let existing = viewModel.activeConversations.first(where: { $0.personaID == bot.id && $0.turns.isEmpty }) {
            viewModel.selectConversation(existing.id)
        } else {
            viewModel.newConversation(mode: targetMode)
        }
        viewModel.setSelectedPersona(bot.id)
        if let convID = viewModel.selectedConversationID,
           let idx = viewModel.conversations.firstIndex(where: { $0.id == convID }) {
            viewModel.conversations[idx].mode = targetMode
            if viewModel.conversations[idx].turns.isEmpty {
                viewModel.conversations[idx].title = bot.name
            }
            if !bot.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                viewModel.conversations[idx].systemPrompt = bot.systemPrompt
            }
            if let panelIDs = bot.panelProviderIDs, !panelIDs.isEmpty {
                let validProviders = panelIDs.compactMap { pid in
                    viewModel.providers.first { $0.id == pid }
                }
                if !validProviders.isEmpty {
                    viewModel.conversations[idx].activeProviderIDs = validProviders.map(\.id)
                    viewModel.conversations[idx].activeModelChoices = validProviders.map {
                        ProviderModelChoice(providerID: $0.id, model: $0.model)
                    }
                }
            }
            if let chairID = bot.chairProviderID,
               viewModel.providers.contains(where: { $0.id == chairID }) {
                viewModel.setChair(chairID, isChair: true)
            }
            viewModel.conversations[idx].updatedAt = Date()
            viewModel.activeMode = targetMode
            ConversationStore.save(viewModel.conversations[idx])
        }
        if let initialPrompt, !initialPrompt.isEmpty {
            viewModel.prompt = initialPrompt
        }
    }
}

/// 侧栏能打开的工具页和设置页。
enum SidebarSheet: Identifiable, Hashable {
    case conversationTree
    case knowledgeGraph
    case workspaceHub
    case miniAppForm(UUID)
    case conversationPrompt(UUID)
    case projectSettings(UUID)

    var id: String {
        switch self {
        case .conversationTree: return "conversation-tree"
        case .knowledgeGraph: return "knowledge-graph"
        case .workspaceHub: return "workspace-hub"
        case .miniAppForm(let id): return "mini-app-form-\(id.uuidString)"
        case .conversationPrompt(let id): return "conversation-prompt-\(id.uuidString)"
        case .projectSettings(let id): return "project-settings-\(id.uuidString)"
        }
    }

    /// 单条会话和项目的设置关掉后，紧凑布局回到会话列表，可以接着改下一条。
    var returnsToConversationList: Bool {
        switch self {
        case .conversationTree, .knowledgeGraph, .workspaceHub, .miniAppForm: return false
        case .conversationPrompt, .projectSettings: return true // pragma: allowlist secret
        }
    }
}

/// 把裸 `UUID` 包成 `Identifiable`,供 `.sheet(item:)` 使用(会话系统提示编辑等)。
struct IdentifiedID: Identifiable, Hashable {
    let id: UUID
}

/// 侧栏会话过滤与摘要管线（纯函数，便于单测验证置顶过滤、标签组合与搜索筛选排序）。
enum SidebarFilterPipeline {
    static func filter(
        conversations: [Conversation],
        selectedTag: String?,
        pinnedOnly: Bool,
        selectedMode: ConversationMode? = nil,
        isSearching: Bool,
        hitsByID: [UUID: ConversationSearchHit]
    ) -> [Conversation] {
        var list = conversations
        if pinnedOnly {
            list = list.filter(\.pinned)
        }
        if let selectedMode {
            list = list.filter { $0.mode == selectedMode }
        }
        if let tag = selectedTag {
            list = list.filter { $0.tags.contains(tag) }
        }
        if isSearching {
            list = list.filter { hitsByID[$0.id] != nil }
        }
        return list.enumerated()
            .sorted { a, b in
                if a.element.pinned != b.element.pinned { return a.element.pinned }
                return a.offset < b.offset
            }
            .map(\.element)
    }

    static func activeFilterSummary(
        searchText: String,
        selectedTag: String?,
        pinnedOnly: Bool,
        selectedMode: ConversationMode? = nil
    ) -> String {
        var parts: [String] = []
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines)
        if !q.isEmpty { parts.append("关键词「\(q)」") }
        if pinnedOnly { parts.append("仅看置顶") }
        if let selectedTag { parts.append("标签 #\(selectedTag)") }
        if let selectedMode { parts.append("\(selectedMode.localizedDisplayName)模式") }
        return parts.joined(separator: " · ")
    }
}

/// 侧栏几何写回容差（与 RootView / MainContentView 的 >= 0.5pt 约定一致）。
enum SidebarGeometryTolerance {
    static let epsilon: CGFloat = 0.5

    static func rectChanged(_ old: CGRect, _ new: CGRect) -> Bool {
        guard new.origin.x.isFinite, new.origin.y.isFinite, new.size.width.isFinite, new.size.height.isFinite else {
            return false
        }
        return abs(old.minX - new.minX) >= epsilon
            || abs(old.minY - new.minY) >= epsilon
            || abs(old.width - new.width) >= epsilon
            || abs(old.height - new.height) >= epsilon
    }
}
