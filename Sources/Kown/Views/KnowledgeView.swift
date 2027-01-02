import SwiftUI
import UniformTypeIdentifiers

/// 知识库双人播客生成辅助（纯函数，便于单测校验可生成条件与素材提取）。
enum KnowledgePodcastHelper {
    /// 资料夹非空且至少包含一篇有效正文文档时，允许一键生成双人播客。
    static func canGeneratePodcast(for folder: KnowledgeFolder?) -> Bool {
        guard let folder else { return false }
        return folder.docs.contains { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }

    static func extractSourceMaterial(for folder: KnowledgeFolder) -> String {
        PodcastStudioService.extractSourceMaterial(from: folder)
    }
}

// MARK: - 知识库文档全文检索与命中片段预览引擎（纯值/纯函数，可单测）

/// 单条知识库文档关键词检索命中结果（含上下文摘要与命中次数）。
struct KnowledgeSearchHit: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let folderID: UUID
    let folderName: String
    let docID: UUID
    let docName: String
    let matchCount: Int
    let snippet: String

    init(
        folderID: UUID,
        folderName: String,
        docID: UUID,
        docName: String,
        matchCount: Int,
        snippet: String
    ) {
        self.id = "\(folderID.uuidString):\(docID.uuidString)"
        self.folderID = folderID
        self.folderName = folderName
        self.docID = docID
        self.docName = docName
        self.matchCount = max(1, matchCount)
        self.snippet = snippet
    }
}

enum KnowledgeDocumentSearchEngine {
    /// 在全部资料夹文档中执行多关键词 AND 检索（覆盖文档名、正文、标签与双链），返回带上下文命中片段的结果列表。
    static func search(
        query: String,
        in folders: [KnowledgeFolder],
        maxHits: Int = 40,
        snippetRadius: Int = 36
    ) -> [KnowledgeSearchHit] {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0).lowercased() }
        guard !tokens.isEmpty else { return [] }

        var hits: [KnowledgeSearchHit] = []
        for folder in folders {
            for doc in folder.docs {
                let tags = (doc.frontmatterTags ?? []).joined(separator: " ")
                let links = (doc.wikiLinks ?? []).joined(separator: " ")
                let searchable = "\(doc.name)\n\(tags)\n\(links)\n\(doc.text)".lowercased()
                guard tokens.allSatisfy({ searchable.contains($0) }) else { continue }

                let count = countOccurrences(of: tokens, in: searchable)
                let snippet = buildSnippet(
                    in: doc.text,
                    fallback: tags.isEmpty ? doc.name : "#\(tags)",
                    tokens: tokens,
                    radius: snippetRadius
                )
                hits.append(KnowledgeSearchHit(
                    folderID: folder.id,
                    folderName: folder.name,
                    docID: doc.id,
                    docName: doc.name,
                    matchCount: max(1, count),
                    snippet: snippet
                ))
            }
        }

        hits.sort { lhs, rhs in
            if lhs.matchCount != rhs.matchCount { return lhs.matchCount > rhs.matchCount }
            return lhs.docName.localizedStandardCompare(rhs.docName) == .orderedAscending
        }
        return Array(hits.prefix(max(1, maxHits)))
    }

    static func search(
        query: String,
        in folder: KnowledgeFolder,
        maxHits: Int = 40,
        snippetRadius: Int = 36
    ) -> [KnowledgeSearchHit] {
        search(query: query, in: [folder], maxHits: maxHits, snippetRadius: snippetRadius)
    }

    static func buildSnippet(in text: String, fallback: String, tokens: [String], radius: Int = 36) -> String {
        let normalized = text
            .components(separatedBy: .whitespacesAndNewlines)
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        guard !normalized.isEmpty else { return fallback }
        let safeRadius = max(12, radius)

        var firstMatchRange: Range<String.Index>?
        for token in tokens {
            if let range = normalized.range(of: token, options: [.caseInsensitive, .diacriticInsensitive]) {
                if firstMatchRange == nil || range.lowerBound < firstMatchRange!.lowerBound {
                    firstMatchRange = range
                }
            }
        }
        guard let range = firstMatchRange else {
            return String(normalized.prefix(safeRadius * 2))
        }
        let start = normalized.index(range.lowerBound, offsetBy: -safeRadius, limitedBy: normalized.startIndex) ?? normalized.startIndex
        let end = normalized.index(range.upperBound, offsetBy: safeRadius, limitedBy: normalized.endIndex) ?? normalized.endIndex
        let prefix = start > normalized.startIndex ? "…" : ""
        let suffix = end < normalized.endIndex ? "…" : ""
        return "\(prefix)\(normalized[start..<end])\(suffix)"
    }

    private static func countOccurrences(of tokens: [String], in loweredText: String) -> Int {
        var total = 0
        for token in tokens where !token.isEmpty {
            var searchStart = loweredText.startIndex
            while searchStart < loweredText.endIndex,
                  let range = loweredText.range(of: token, range: searchStart..<loweredText.endIndex) {
                total += 1
                searchStart = range.upperBound
                if total >= 999 { return total }
            }
        }
        return total
    }
}

/// 知识库管理 + 当前会话绑定。作为 sheet 从输入栏「资料夹」按钮弹出。
struct KnowledgeView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var newFolderName = ""
    @State private var searchQuery = ""
    @State private var confirmDeleteFolderID: UUID?
    // 检索引擎设置(语义引擎状态 + LLM 智能重排)。
    @State private var rerankConfig = RAGRerankConfig.default
    @State private var engineStatus: RAGEngineStatus?
    @State private var showPodcastStudio = false
    @ObservedObject private var podcastController = PodcastPlayerController.shared
    private let tint = Color(red: 0.10, green: 0.58, blue: 0.52)

    var body: some View {
        let scrollContent = ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                eraseView(heroCard)
                eraseView(bindingCard)
                eraseView(searchCard)
                eraseView(foldersSection)
                eraseView(createFolderCard)
                eraseView(retrievalEngineCard)
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 28)
        }
        .scrollIndicators(.hidden)
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .background(KnowledgeBackdrop())

        let navigated = NavigationStack {
            eraseView(scrollContent)
                .navigationTitle("知识库")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { dismiss() }
                    }
                }
                .safeAreaInset(edge: .bottom) {
                    if podcastController.isGenerating || podcastController.currentEpisode != nil {
                        PodcastPlayerBarView(controller: podcastController) {
                            showPodcastStudio = true
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)
                        .background(.ultraThinMaterial)
                    }
                }
        }

        let withSheet = eraseView(navigated)
            .sheet(isPresented: $showPodcastStudio) {
                PodcastStudioSheet(controller: podcastController, viewModel: viewModel)
            }

        eraseView(withSheet)
            .confirmationDialog(
                "删除资料夹「\(folderName(confirmDeleteFolderID))」?",
                isPresented: Binding(
                    get: { confirmDeleteFolderID != nil },
                    set: { if !$0 { confirmDeleteFolderID = nil } }
                )
            ) {
                Button("删除资料夹", role: .destructive) {
                    if let id = confirmDeleteFolderID {
                        viewModel.deleteKnowledgeFolder(id)
                    }
                    confirmDeleteFolderID = nil
                }
                Button("取消", role: .cancel) { confirmDeleteFolderID = nil }
            } message: {
                Text("其中的文档也会一起移除。此操作不可恢复。")
            }
            #if os(macOS)
            .frame(minWidth: 460, minHeight: 520)
            #endif
    }

    @ViewBuilder
    private var heroCard: some View {
        let folders = viewModel.knowledgeFolders.count
        let docs = viewModel.knowledgeFolders.reduce(0) { $0 + $1.docs.count }
        let chars = viewModel.knowledgeFolders.reduce(0) { $0 + $1.totalChars }

        VStack(alignment: .leading, spacing: 14) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    knowledgeHeroIcon
                    heroCopy
                }
                VStack(alignment: .leading, spacing: 10) {
                    knowledgeHeroIcon
                    heroCopy
                }
            }

            LazyVGrid(columns: [GridItem(.adaptive(minimum: 118), spacing: 10)], spacing: 10) {
                statPill(title: "资料夹", value: "\(folders)", icon: "folder.fill", color: tint)
                statPill(title: "文档", value: "\(docs)", icon: "doc.text.fill", color: .blue)
                statPill(title: "字数", value: chars.formatted(), icon: "text.alignleft", color: .orange)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
        .shadow(color: tint.opacity(0.08), radius: 18, x: 0, y: 10)
    }

    private var knowledgeHeroIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.28), Color.orange.opacity(0.18)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: "books.vertical.fill")
                .font(.system(size: 26, weight: .bold))
                .foregroundStyle(tint)
        }
        .frame(width: 58, height: 58)
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
        }
    }

    private var heroCopy: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Text("把资料变成当前会话的离线大脑")
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            Text("导入文档后,Kown 会在本地检索相关片段,随每次提问一起注入上下文。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func statPill(title: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 1) {
                Text(value)
                    .font(.callout.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                    .monospacedDigit()
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.56), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    @ViewBuilder
    private var bindingCard: some View {
        if viewModel.selectedConversationID != nil {
            cardContainer {
                VStack(alignment: .leading, spacing: 12) {
                    sectionTitle("当前会话", icon: "bubble.left.and.text.bubble.right.fill", color: tint)
                    ViewThatFits(in: .horizontal) {
                        HStack(alignment: .center, spacing: 14) {
                            bindingCopy
                            Spacer(minLength: 12)
                            folderPicker
                        }
                        VStack(alignment: .leading, spacing: 10) {
                            bindingCopy
                            folderPicker
                        }
                    }
                }
            }
        } else {
            cardContainer {
                VStack(alignment: .leading, spacing: 10) {
                    sectionTitle("当前会话", icon: "bubble.left.and.text.bubble.right.fill", color: .secondary)
                    Text("先选中或新建一个会话,再把资料夹绑定到会话上。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
            }
        }
    }

    private var bindingCopy: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(viewModel.currentKnowledgeFolder == nil ? "未绑定资料夹" : "已绑定「\(viewModel.currentKnowledgeFolder?.name ?? "")」")
                .font(.headline.weight(.semibold))
            Text("绑定后,本会话每次提问都会检索相关片段,作为「相关资料」注入。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var folderPicker: some View {
        Picker("绑定资料夹", selection: Binding(
            get: { viewModel.currentKnowledgeFolder?.id },
            set: { viewModel.setKnowledgeFolder($0) }
        )) {
            Text("不绑定").tag(UUID?.none)
            ForEach(viewModel.knowledgeFolders) { folder in
                Text(folder.name).tag(UUID?.some(folder.id))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(minWidth: 128, alignment: .trailing)
    }

    private var searchCard: some View {
        let trimmed = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        let hits = trimmed.isEmpty
            ? []
            : KnowledgeDocumentSearchEngine.search(query: trimmed, in: viewModel.knowledgeFolders, maxHits: 12)
        return cardContainer {
            VStack(alignment: .leading, spacing: 10) {
                sectionTitle("全文检索", icon: "magnifyingglass", color: tint)
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    TextField("搜索所有资料夹文档、标签与正文片段…", text: $searchQuery)
                        .textFieldStyle(.plain)
                        .font(.callout)
                    if !searchQuery.isEmpty {
                        Button {
                            searchQuery = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空知识库检索词")
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))

                if !trimmed.isEmpty {
                    if hits.isEmpty {
                        Text("未在已入库文档中找到「\(trimmed)」")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("命中 \(hits.count) 份文档")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        LazyVStack(alignment: .leading, spacing: 8) {
                            ForEach(hits) { hit in
                                NavigationLink {
                                    KnowledgeFolderDetail(viewModel: viewModel, folderID: hit.folderID)
                                } label: {
                                    VStack(alignment: .leading, spacing: 4) {
                                        HStack(spacing: 6) {
                                            Text(hit.docName)
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                            Text(hit.folderName)
                                                .font(.caption2)
                                                .foregroundStyle(tint)
                                                .padding(.horizontal, 6)
                                                .padding(.vertical, 2)
                                                .background(tint.opacity(0.12), in: Capsule())
                                            Spacer(minLength: 4)
                                            Text("\(hit.matchCount) 处")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                        }
                                        Text(hit.snippet)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(2)
                                            .multilineTextAlignment(.leading)
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
        }
    }

    private var foldersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline) {
                sectionTitle("资料夹", icon: "folder.fill", color: tint)
                Spacer()
                Text("\(viewModel.knowledgeFolders.count) 个")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.10), in: Capsule(style: .continuous))
            }

            if viewModel.knowledgeFolders.isEmpty {
                emptyFoldersCard
            } else {
                LazyVStack(spacing: 10) {
                    ForEach(viewModel.knowledgeFolders) { folder in
                        HStack(spacing: 8) {
                            NavigationLink {
                                KnowledgeFolderDetail(viewModel: viewModel, folderID: folder.id)
                            } label: {
                                KnowledgeFolderCard(folder: folder, tint: tint)
                            }
                            .buttonStyle(.plain)

                            Button(role: .destructive) {
                                confirmDeleteFolderID = folder.id
                            } label: {
                                Image(systemName: "trash")
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.red)
                                    .frame(width: 34, height: 44)
                                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .help("删除资料夹")
                            .accessibilityLabel("删除资料夹 \(folder.name)")
                        }
                    }
                }
            }
        }
    }

    private var emptyFoldersCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 20, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("还没有资料夹")
                        .font(.headline.weight(.bold))
                    Text("先创建一个资料夹,再把常用文档拖进来或粘贴进去。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Divider().opacity(0.45)
            HStack(spacing: 8) {
                Label("本地检索", systemImage: "lock.fill")
                Label("随会话绑定", systemImage: "link")
                Label("自动注入", systemImage: "sparkles")
            }
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .minimumScaleFactor(0.72)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(tint.opacity(0.13), lineWidth: 1)
        }
    }

    private var createFolderCard: some View {
        cardContainer {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("新建资料夹", icon: "plus.rectangle.on.folder.fill", color: tint)
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        folderNameField
                        createFolderButton
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        folderNameField
                        createFolderButton
                    }
                }
            }
        }
    }

    private var folderNameField: some View {
        TextField("例如: 产品手册 / API 规范", text: $newFolderName)
            .textFieldStyle(.plain)
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
            .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .frame(maxWidth: .infinity)
            .onSubmit(createFolder)
    }

    private var createFolderButton: some View {
        Button {
            createFolder()
        } label: {
            Label("新建", systemImage: "plus")
                .labelStyle(.titleAndIcon)
        }
        .buttonStyle(.borderedProminent)
        .disabled(newFolderName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    // MARK: - 检索引擎(语义引擎状态 + 智能重排)

    private var retrievalEngineCard: some View {
        cardContainer {
            VStack(alignment: .leading, spacing: 12) {
                sectionTitle("检索引擎", icon: "brain.head.profile", color: .purple)

                HStack(alignment: .top, spacing: 8) {
                    Circle()
                        .fill(engineStatusColor)
                        .frame(width: 8, height: 8)
                        .padding(.top, 5)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(engineStatusTitle)
                            .font(.callout.weight(.semibold))
                        Text(engineStatusDetail)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                Divider().opacity(0.45)

                Toggle(isOn: Binding(
                    get: { rerankConfig.enabled },
                    set: { on in
                        rerankConfig.enabled = on
                        RAGRerankConfigStore.save(rerankConfig)
                    }
                )) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("智能重排")
                            .font(.callout.weight(.semibold))
                        Text("检索候选先用便宜模型按相关度重排再注入;超时或失败自动回退本地排序,检索不会因此变慢失败。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .tint(tint)

                if rerankConfig.enabled {
                    ViewThatFits(in: .horizontal) {
                        HStack(spacing: 10) {
                            Text("重排模型")
                                .font(.callout)
                            Spacer(minLength: 12)
                            rerankModelPicker
                        }
                        VStack(alignment: .leading, spacing: 6) {
                            Text("重排模型")
                                .font(.callout)
                            rerankModelPicker
                        }
                    }
                }
            }
        }
        .task {
            rerankConfig = RAGRerankConfigStore.load()
            engineStatus = await RAGVectorCache.shared.engineStatus()
        }
    }

    private var rerankModelPicker: some View {
        Picker("重排模型", selection: Binding(
            get: { rerankConfig.providerID },
            set: { id in
                rerankConfig.providerID = id
                rerankConfig.model = nil   // 换 provider 后用它自己配置的模型
                RAGRerankConfigStore.save(rerankConfig)
            }
        )) {
            Text("自动(挑便宜模型)").tag(UUID?.none)
            ForEach(rerankProviders) { p in
                Text("\(p.displayName) · \(p.model)").tag(UUID?.some(p.id))
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(minWidth: 150, alignment: .trailing)
    }

    private var rerankProviders: [ProviderConfig] {
        viewModel.providers.filter { $0.enabled && !$0.kind.isCLI }
    }

    private var engineStatusColor: Color {
        switch engineStatus {
        case .contextual:        return .green
        case .downloadingAssets: return .orange
        case .legacy:            return .secondary
        case nil:                return .secondary.opacity(0.4)
        }
    }

    private var engineStatusTitle: String {
        switch engineStatus {
        case .contextual:        return "语义引擎:上下文向量已就绪"
        case .downloadingAssets: return "语义引擎:模型资产下载中"
        case .legacy:            return "语义引擎:基础句向量"
        case nil:                return "语义引擎:状态检测中…"
        }
    }

    private var engineStatusDetail: String {
        switch engineStatus {
        case .contextual(let rev):
            return "Apple 神经网络上下文向量(修订 \(rev)),中文语义区分度更好,完全本地运行。"
        case .downloadingAssets:
            return "已请求系统后台下载上下文向量模型,完成前暂用基础句向量,之后自动切换。"
        case .legacy:
            return "当前使用 NLEmbedding 静态句向量;上下文向量模型可用后会自动切换。"
        case nil:
            return "正在探测本机语义模型可用性。"
        }
    }

    private func sectionTitle(_ text: String, icon: String, color: Color) -> some View {
        Label {
            Text(text)
                .font(.headline.weight(.bold))
        } icon: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(color)
        }
    }

    private func cardContainer<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
            }
    }

    private func createFolder() {
        let trimmed = newFolderName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        _ = viewModel.createKnowledgeFolder(name: trimmed)
        newFolderName = ""
    }

    private func folderName(_ id: UUID?) -> String {
        guard let id,
              let folder = viewModel.knowledgeFolders.first(where: { $0.id == id }) else {
            return "资料夹"
        }
        return folder.name
    }
}

private struct KnowledgeFolderCard: View {
    let folder: KnowledgeFolder
    let tint: Color

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "folder.fill")
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 42, height: 42)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 15, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(folder.name)
                        .font(.callout.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if folder.isLiveBound {
                        Label(folder.isObsidianVault ? "Obsidian 活目录" : "活目录",
                              systemImage: folder.autoWatchEnabled ? "bolt.horizontal.circle.fill" : "folder.badge.gearshape")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(folder.isObsidianVault ? .purple : tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background((folder.isObsidianVault ? Color.purple : tint).opacity(0.12), in: Capsule())
                    }
                }
                Text("\(folder.docs.count) 份文档 · \(folder.totalChars.formatted()) 字")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }

            Spacer(minLength: 8)

            Image(systemName: "chevron.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.tertiary)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.56), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.12), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }
}

/// 单个资料夹详情:改名 + 文档增删。
private struct KnowledgeFolderDetail: View {
    @Bindable var viewModel: AppViewModel
    let folderID: UUID

    @State private var name = ""
    @State private var docSearchQuery = ""
    @State private var showAddDoc = false
    @State private var showImporter = false
    @State private var showPDFImporter = false
    @State private var showOfficeImporter = false
    @State private var showFolderImporter = false
    @State private var showLiveFolderPicker = false
    @State private var showAddURL = false
    @State private var urlDraft = ""
    @State private var scrapingURL = false
    @State private var urlError: String?
    @State private var syncingLiveFolder = false
    @State private var liveSyncSummary: String?
    @State private var showPodcastStudio = false
    @ObservedObject private var podcastController = PodcastPlayerController.shared

    // 大文档 / 文件夹分块入库进度。
    @State private var ingesting = false
    @State private var ingestStatus = ""
    @State private var ingestProgress = 0.0
    @State private var ingestSummary: String?
    /// 后台入库任务句柄 — 供「取消」按钮终止批量导入(取消后已抽好的部分照常入库)。
    @State private var ingestTask: Task<Void, Never>?

    private var folder: KnowledgeFolder? {
        viewModel.knowledgeFolders.first(where: { $0.id == folderID })
    }

    var body: some View {
        let listContent = List {
            Section("名称") {
                TextField("资料夹名称", text: $name)
                    .onSubmit { viewModel.renameKnowledgeFolder(folderID, name: name) }
                #if os(macOS)
                Button("保存名称") { viewModel.renameKnowledgeFolder(folderID, name: name) }
                #endif
            }
            Section("本地活目录 / Obsidian Vault") {
                if let current = folder, current.isLiveBound, let boundPath = current.boundFolderPath {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 6) {
                            Image(systemName: current.isObsidianVault ? "link.circle.fill" : "folder.fill.badge.gearshape")
                                .foregroundStyle(current.isObsidianVault ? .purple : .teal)
                            Text(current.isObsidianVault ? "已绑定 Obsidian Vault" : "已绑定本地活目录")
                                .font(.callout.weight(.semibold))
                        }
                        Text(boundPath)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                        if let synced = current.lastSyncedAt {
                            Text("上次增量同步:\(synced.formatted(date: .abbreviated, time: .shortened))")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                        }
                    }

                    Toggle("自动监听变更并增量同步", isOn: Binding(
                        get: { folder?.autoWatchEnabled ?? false },
                        set: { enabled in setAutoWatch(enabled) }
                    ))

                    Button {
                        syncBoundFolderNow()
                    } label: {
                        Label(syncingLiveFolder ? "增量同步中…" : "立即增量同步",
                              systemImage: syncingLiveFolder ? "hourglass" : "arrow.triangle.2.circlepath")
                    }
                    .disabled(syncingLiveFolder || ingesting)

                    Button(role: .destructive) {
                        unbindLiveFolder()
                    } label: {
                        Label("解绑活目录(保留已入库文档)", systemImage: "link.badge.minus")
                    }
                    .disabled(syncingLiveFolder)
                } else {
                    Button {
                        showLiveFolderPicker = true
                    } label: {
                        Label("绑定本地活目录 / Obsidian Vault", systemImage: "folder.badge.gearshape")
                    }
                    .disabled(syncingLiveFolder || ingesting)
                    Text("绑定后按文件 mtime 与内容哈希增量同步变更文档,自动提取 [[双链]] 与 YAML frontmatter 标签融入知识图谱。")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                if let liveSyncSummary {
                    Text(liveSyncSummary)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Section("文档(\(folder?.docs.count ?? 0))") {
                if (folder?.docs.count ?? 0) > 1 {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("在当前资料夹中检索文档与片段…", text: $docSearchQuery)
                            .textFieldStyle(.plain)
                            .font(.callout)
                        if !docSearchQuery.isEmpty {
                            Button {
                                docSearchQuery = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                let trimmedDocQuery = docSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
                let docHitsByID: [UUID: KnowledgeSearchHit] = {
                    guard !trimmedDocQuery.isEmpty, let current = folder else { return [:] }
                    let hits = KnowledgeDocumentSearchEngine.search(query: trimmedDocQuery, in: current, maxHits: 200)
                    return Dictionary(uniqueKeysWithValues: hits.map { ($0.docID, $0) })
                }()
                let displayedDocs: [KnowledgeDoc] = {
                    let allDocs = folder?.docs ?? []
                    guard !trimmedDocQuery.isEmpty else { return allDocs }
                    return allDocs.filter { docHitsByID[$0.id] != nil }
                }()
                ForEach(displayedDocs) { doc in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(doc.name).font(.body.weight(.medium)).lineLimit(1)
                            if let hit = docHitsByID[doc.id] {
                                Spacer(minLength: 4)
                                Text("\(hit.matchCount) 处命中")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.teal)
                            }
                        }
                        if let hit = docHitsByID[doc.id] {
                            Text(hit.snippet)
                                .font(.caption2)
                                .foregroundStyle(.primary.opacity(0.82))
                                .lineLimit(2)
                        }
                        Text(docSubtitle(doc)).font(.caption2).foregroundStyle(.secondary)
                    }
                }
                .onDelete { idx in
                    for i in idx where displayedDocs.indices.contains(i) {
                        viewModel.removeKnowledgeDoc(folderID: folderID, docID: displayedDocs[i].id)
                    }
                }
                Button {
                    showAddDoc = true
                } label: {
                    Label("粘贴文本添加", systemImage: "doc.text")
                }
                Button {
                    showImporter = true
                } label: {
                    Label("从文本文件导入", systemImage: "doc")
                }
                .disabled(ingesting)
                Button {
                    showPDFImporter = true
                } label: {
                    Label("导入 PDF(扫描件自动 OCR)", systemImage: "doc.richtext")
                }
                .disabled(ingesting)
                Button {
                    showOfficeImporter = true
                } label: {
                    Label("导入 Office / EPUB(.docx/.pptx/.xlsx/.epub)", systemImage: "doc.zipper")
                }
                .disabled(ingesting)
                Button {
                    showFolderImporter = true
                } label: {
                    Label("导入整个文件夹", systemImage: "folder.badge.plus")
                }
                .disabled(ingesting)
                Button {
                    urlError = nil; urlDraft = ""; showAddURL = true
                } label: {
                    Label(scrapingURL ? "正在抓取网页…" : "从网页链接导入", systemImage: scrapingURL ? "hourglass" : "link")
                }
                .disabled(scrapingURL || ingesting)
                if ingesting {
                    VStack(alignment: .leading, spacing: 6) {
                        ProgressView(value: ingestProgress)
                        HStack {
                            Text(ingestStatus.isEmpty ? "正在分块入库…" : ingestStatus)
                                .font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            Spacer()
                            Button("取消") { ingestTask?.cancel() }
                                .font(.caption2)
                                .buttonStyle(.borderless)
                        }
                    }
                    .padding(.vertical, 2)
                }
                if let ingestSummary {
                    Text(ingestSummary).font(.caption2).foregroundStyle(.secondary)
                }
                if let urlError {
                    Text(urlError).font(.caption2).foregroundStyle(.red)
                }
            }
            if let podcastError = podcastController.errorMessage {
                Section("双人播客") {
                    HStack(spacing: 8) {
                        Label(podcastError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                        Spacer()
                        Button("关闭") { podcastController.errorMessage = nil }
                            .font(.caption2)
                            .buttonStyle(.borderless)
                    }
                }
            }
        }

        // 分段类型擦除：截断 14 层连续修饰符（含 5 个 fileImporter + 2 个 sheet + alert），防止 iOS 1MB 主线程栈溢出。
        let chromeStage = eraseView(listContent)
            .navigationTitle(folder?.name ?? "资料夹")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Button {
                        if let current = folder {
                            podcastController.generate(from: current, using: viewModel)
                        }
                    } label: {
                        if podcastController.isGenerating {
                            Label("播客生成中…", systemImage: "waveform")
                        } else {
                            Text("🎧 生成双人播客")
                        }
                    }
                    .disabled(!KnowledgePodcastHelper.canGeneratePodcast(for: folder) || podcastController.isGenerating)
                    .help("调用 PodcastStudioService 将本资料夹一键生成双主播对谈 .m4a 播客")
                }
            }
            .safeAreaInset(edge: .bottom) {
                if podcastController.isGenerating || podcastController.currentEpisode != nil {
                    PodcastPlayerBarView(controller: podcastController) {
                        showPodcastStudio = true
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(.ultraThinMaterial)
                }
            }

        let sheetsStage = eraseView(chromeStage)
            .onAppear { name = folder?.name ?? "" }
            .onChange(of: name) { _, _ in viewModel.renameKnowledgeFolder(folderID, name: name) }
            .sheet(isPresented: $showPodcastStudio) {
                PodcastStudioSheet(controller: podcastController, viewModel: viewModel)
            }
            .sheet(isPresented: $showAddDoc) {
                AddDocSheet { docName, text in
                    viewModel.addKnowledgeDoc(folderID: folderID, name: docName, text: text)
                }
            }

        let docImportersStage = eraseView(sheetsStage)
            .fileImporter(isPresented: $showImporter,
                          allowedContentTypes: [.plainText, .text, .sourceCode, .json, .yaml, .xml, .commaSeparatedText],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    for url in urls { importFile(url) }
                }
            }
            .fileImporter(isPresented: $showPDFImporter,
                          allowedContentTypes: [.pdf],
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    ingestURLs(urls, kind: .files)
                }
            }

        let batchImportersStage = eraseView(docImportersStage)
            .fileImporter(isPresented: $showOfficeImporter,
                          allowedContentTypes: Self.officeAndEPUBTypes,
                          allowsMultipleSelection: true) { result in
                if case .success(let urls) = result {
                    ingestURLs(urls, kind: .files)
                }
            }
            .fileImporter(isPresented: $showFolderImporter,
                          allowedContentTypes: [.folder],
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let folder = urls.first {
                    ingestURLs([folder], kind: .folder)
                }
            }

        eraseView(batchImportersStage)
            .fileImporter(isPresented: $showLiveFolderPicker,
                          allowedContentTypes: [.folder],
                          allowsMultipleSelection: false) { result in
                if case .success(let urls) = result, let folderURL = urls.first {
                    bindLiveFolder(at: folderURL)
                }
            }
            .alert("从网页链接导入", isPresented: $showAddURL) {
                TextField("https://…", text: $urlDraft)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .keyboardType(.URL)
                    #endif
                Button("取消", role: .cancel) {}
                Button("抓取") { scrapeURL() }
            } message: {
                Text("用 Firecrawl 抓取网页正文,作为一篇文档加入本资料夹。需已配置 Web Search。")
            }
    }

    private func scrapeURL() {
        let u = urlDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !u.isEmpty else { return }
        scrapingURL = true
        urlError = nil
        Task {
            let err = await viewModel.addKnowledgeDocFromURL(folderID: folderID, urlString: u)
            await MainActor.run {
                scrapingURL = false
                urlError = err
            }
        }
    }

    private func importFile(_ url: URL) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else { return }
        let text = String(data: data, encoding: .utf8)
            ?? String(data: data, encoding: .utf16)
            ?? String(decoding: data, as: UTF8.self)
        viewModel.addKnowledgeDoc(folderID: folderID, name: url.lastPathComponent, text: text)
    }

    private static var officeAndEPUBTypes: [UTType] {
        ["docx", "pptx", "xlsx", "epub"].compactMap { UTType(filenameExtension: $0) } + [.data]
    }

    private func docSubtitle(_ doc: KnowledgeDoc) -> String {
        var parts = ["\(doc.charCount) 字"]
        if let p = doc.pageCount { parts.append("\(p) 页") }
        if let c = doc.chunks, !c.isEmpty { parts.append("\(c.count) 块") }
        if let tags = doc.frontmatterTags, !tags.isEmpty { parts.append("\(tags.count) 标签") }
        if let links = doc.wikiLinks, !links.isEmpty { parts.append("\(links.count) 双链") }
        return parts.joined(separator: " · ")
    }

    private func bindLiveFolder(at folderURL: URL) {
        guard let idx = viewModel.knowledgeFolders.firstIndex(where: { $0.id == folderID }) else { return }
        let scoped = folderURL.startAccessingSecurityScopedResource()
        let bookmark = KnowledgeFolderWatcher.makeBookmark(for: folderURL)
        if scoped { folderURL.stopAccessingSecurityScopedResource() }

        viewModel.knowledgeFolders[idx].boundFolderPath = folderURL.path
        viewModel.knowledgeFolders[idx].boundFolderBookmark = bookmark
        viewModel.knowledgeFolders[idx].autoWatchEnabled = true
        viewModel.saveKnowledge()

        syncBoundFolderNow()
        startWatcherIfEnabled()
    }

    private func setAutoWatch(_ enabled: Bool) {
        guard let idx = viewModel.knowledgeFolders.firstIndex(where: { $0.id == folderID }) else { return }
        viewModel.knowledgeFolders[idx].autoWatchEnabled = enabled
        viewModel.saveKnowledge()
        if enabled {
            startWatcherIfEnabled()
        } else {
            KnowledgeFolderWatcher.shared.stopWatching(folderID: folderID)
        }
    }

    private func unbindLiveFolder() {
        KnowledgeFolderWatcher.shared.stopWatching(folderID: folderID)
        guard let idx = viewModel.knowledgeFolders.firstIndex(where: { $0.id == folderID }) else { return }
        viewModel.knowledgeFolders[idx].boundFolderPath = nil
        viewModel.knowledgeFolders[idx].boundFolderBookmark = nil
        viewModel.knowledgeFolders[idx].autoWatchEnabled = false
        viewModel.saveKnowledge()
        liveSyncSummary = "已解绑活目录"
    }

    private func startWatcherIfEnabled() {
        guard let current = folder, current.autoWatchEnabled, current.isLiveBound else { return }
        let targetID = folderID
        KnowledgeFolderWatcher.shared.startWatching(
            folder: current,
            folderProvider: { [viewModel] in
                viewModel.knowledgeFolders.first(where: { $0.id == targetID })
            },
            onSync: { [viewModel] updatedFolder, report in
                if let idx = viewModel.knowledgeFolders.firstIndex(where: { $0.id == targetID }) {
                    viewModel.knowledgeFolders[idx] = updatedFolder
                    viewModel.saveKnowledge()
                    viewModel.schedulePreindex(folderID: targetID)
                    viewModel.invalidateKnowledgeGraph()
                }
                liveSyncSummary = "自动同步:\(report.summaryText)"
            }
        )
    }

    private func syncBoundFolderNow() {
        guard let current = folder, current.isLiveBound, !syncingLiveFolder else { return }
        syncingLiveFolder = true
        liveSyncSummary = nil
        Task { @MainActor in
            defer { syncingLiveFolder = false }
            guard let (updated, report) = await KnowledgeFolderWatcher.shared.syncNow(folder: current) else {
                liveSyncSummary = "无法访问绑定的本地目录"
                return
            }
            if let idx = viewModel.knowledgeFolders.firstIndex(where: { $0.id == folderID }) {
                viewModel.knowledgeFolders[idx] = updated
                viewModel.saveKnowledge()
                if report.hasChanges {
                    viewModel.schedulePreindex(folderID: folderID)
                    viewModel.invalidateKnowledgeGraph()
                }
            }
            liveSyncSummary = "同步完成:\(report.summaryText)"
        }
    }

    private enum IngestKind { case files, folder }

    /// 大文档 / 文件夹分块入库:抽取 + 切块放后台(DocumentIngestor 是纯计算 nonisolated),
    /// 完成后回主线程批量插入 + 落盘,过程中更新进度条。
    private func ingestURLs(_ urls: [URL], kind: IngestKind) {
        guard !urls.isEmpty, !ingesting else { return }
        ingesting = true
        ingestSummary = nil
        ingestStatus = ""
        ingestProgress = 0

        ingestTask = Task.detached(priority: .userInitiated) {
            // 安全作用域:沙盒下需在读取期间持有访问权。
            let scoped = urls.map { ($0, $0.startAccessingSecurityScopedResource()) }
            defer { for (u, ok) in scoped where ok { u.stopAccessingSecurityScopedResource() } }

            var docs: [KnowledgeDoc] = []
            var failures: [(name: String, reason: String)] = []

            switch kind {
            case .folder:
                let folderURL = urls[0]
                let result = DocumentIngestor.ingestFolder(at: folderURL) { done, total, current in
                    let frac = total > 0 ? Double(done) / Double(total) : 0
                    Task { @MainActor in
                        ingestProgress = frac
                        ingestStatus = current.isEmpty ? "整理中…" : "处理 \(current)(\(done)/\(total))"
                    }
                }
                docs = result.docs
                failures = result.failures
            case .files:
                let total = urls.count
                for (i, url) in urls.enumerated() {
                    if Task.isCancelled { break }
                    let nm = url.lastPathComponent
                    await MainActor.run {
                        ingestProgress = total > 0 ? Double(i) / Double(total) : 0
                        ingestStatus = "处理 \(nm)(\(i + 1)/\(total))"
                    }
                    do {
                        docs.append(try DocumentIngestor.ingestFile(at: url))
                    } catch {
                        let reason = (error as? DocumentIngestor.IngestError)?.message
                            ?? error.localizedDescription
                        failures.append((name: nm, reason: reason))
                    }
                }
            }

            let insertedDocs = docs
            let fails = failures
            let cancelled = Task.isCancelled
            await MainActor.run {
                viewModel.addKnowledgeDocs(folderID: folderID, docs: insertedDocs)
                ingesting = false
                ingestProgress = 1
                ingestStatus = ""
                ingestTask = nil
                var msg = cancelled
                    ? "已取消,已入库 \(insertedDocs.count) 份文档"
                    : "已入库 \(insertedDocs.count) 份文档"
                if !fails.isEmpty {
                    let head = fails.prefix(3).map { "\($0.name)(\($0.reason))" }.joined(separator: "、")
                    msg += ";跳过 \(fails.count) 个:\(head)\(fails.count > 3 ? "…" : "")"
                }
                ingestSummary = msg
            }
        }
    }
}

/// 粘贴文本添加文档的小 sheet。
private struct AddDocSheet: View {
    let onSave: (String, String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var docName = ""
    @State private var text = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("文档名") { TextField("如 项目说明.md", text: $docName) }
                Section("内容") {
                    TextEditor(text: $text)
                        .frame(minHeight: 220)
                        .font(.system(.body, design: .monospaced))
                }
            }
            .navigationTitle("添加文档")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("添加") {
                        let n = docName.trimmingCharacters(in: .whitespaces)
                        onSave(n.isEmpty ? "文档" : n, text)
                        dismiss()
                    }
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, minHeight: 420)
        #endif
    }
}

@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

private struct KnowledgeBackdrop: View {
    var body: some View {
        ZStack {
            Color.platformWindowBackground
            RadialGradient(
                colors: [
                    Color(red: 0.10, green: 0.58, blue: 0.52).opacity(0.18),
                    Color.clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 440
            )
            RadialGradient(
                colors: [
                    Color.orange.opacity(0.12),
                    Color.clear
                ],
                center: .bottomTrailing,
                startRadius: 60,
                endRadius: 520
            )
        }
        .ignoresSafeArea()
    }
}
