import Foundation

/// 分页加载与检索增量索引的轻量运行态 side-table（按 `AppViewModel` 实例隔离，避免重复并发翻页与全量重索引）。
@MainActor
final class HistoryPaginationCoordinator {
    struct Entry {
        var isLoadingPage: Bool = false
        var indexedSignatures: [UUID: (updatedAt: TimeInterval, turnCount: Int, title: String)] = [:]
    }

    static let shared = HistoryPaginationCoordinator()
    private var entries: [ObjectIdentifier: Entry] = [:]

    func isLoadingPage(for owner: AnyObject) -> Bool {
        entries[ObjectIdentifier(owner)]?.isLoadingPage ?? false
    }

    func setLoadingPage(_ loading: Bool, for owner: AnyObject) {
        var entry = entries[ObjectIdentifier(owner)] ?? Entry()
        entry.isLoadingPage = loading
        entries[ObjectIdentifier(owner)] = entry
    }

    func needsIndexSync(_ conv: Conversation, for owner: AnyObject) -> Bool {
        let sig = (
            updatedAt: conv.updatedAt.timeIntervalSince1970,
            turnCount: conv.turns.count,
            title: conv.title
        )
        guard let existing = entries[ObjectIdentifier(owner)]?.indexedSignatures[conv.id] else {
            return true
        }
        return existing.updatedAt != sig.updatedAt
            || existing.turnCount != sig.turnCount
            || existing.title != sig.title
    }

    func recordIndexSync(_ conv: Conversation, for owner: AnyObject) {
        var entry = entries[ObjectIdentifier(owner)] ?? Entry()
        entry.indexedSignatures[conv.id] = (
            updatedAt: conv.updatedAt.timeIntervalSince1970,
            turnCount: conv.turns.count,
            title: conv.title
        )
        entries[ObjectIdentifier(owner)] = entry
    }

    func resetIndexSignatures(for owner: AnyObject) {
        entries[ObjectIdentifier(owner)]?.indexedSignatures.removeAll()
    }
}

/// 万级历史会话的分页加载与按需拉回扩展。
///
/// 配合 `ConversationStore` + `ConversationIndexDB`(SQLite FTS5):
/// - 启动时仅加载最近 100 条到内存,其余留在磁盘并由 SQLite FTS5 全量索引;
/// - 用户滚动翻页时通过 `loadNextPage` 增量拉取更多历史会话（防重入并发去重）;
/// - 500+ 大规模浏览后可通过 `trimLoadedConversationsIfNeeded` 释放冷会话内存，保护当前/流式/置顶会话;
/// - 搜索或记忆卡片溯源命中未加载的旧会话时,通过 `loadConversationOnDemand` / `openConversationByID`
///   自动调用 `ConversationStore.loadOne` 从磁盘拉回内存并选中(可精确滚到目标 Turn)。
extension AppViewModel {

    /// 默认内存水位上限（500+ 会话滚动浏览时可按需裁剪冷会话，已落盘数据随时可按需拉回）。
    static let defaultInMemoryConversationWatermark = 250

    /// 当前是否正有分页加载任务在途。
    var isLoadingHistoryPage: Bool {
        HistoryPaginationCoordinator.shared.isLoadingPage(for: self)
    }

    /// 磁盘与索引中记录的活跃会话总数(含尚未加载进内存的历史会话)。
    var totalStoredConversationCount: Int {
        let indexed = isRunningUnderXCTest ? 0 : ConversationIndexDB.shared.totalConversationCount(includeDeleted: false)
        return max(activeConversations.count, indexed)
    }

    /// 磁盘上是否还有更多尚未加载到内存的历史会话。
    var hasMoreStoredConversations: Bool {
        activeConversations.count < totalStoredConversationCount
    }

    /// 增量同步磁盘会话目录到 SQLite FTS5 索引(按文件 mtime 比对,仅重解码变更文件)。
    @discardableResult
    func syncConversationSearchIndex(
        from dir: URL? = nil,
        indexDB: ConversationIndexDB? = nil
    ) async -> ConversationIndexDB.SyncStats {
        let targetDir = dir ?? ConversationStore.conversationsDirectory
        let db = indexDB ?? ConversationIndexDB.shared
        return await Task.detached(priority: .utility) {
            db.syncDirectory(targetDir)
        }.value
    }

    /// 分页加载下一页尚未在内存中的历史会话,去重并按 `updatedAt` 倒序并入 `conversations`。
    /// 内置并发重入保护：快速连续滚动触发多次翻页时自动去重，不会重复扫描解码同一批文件。
    /// 返回本次新加载进内存的会话列表。
    @discardableResult
    func loadNextPage(
        pageSize: Int = ConversationStore.defaultPageSize,
        from dir: URL? = nil,
        indexDB: ConversationIndexDB? = nil
    ) async -> [Conversation] {
        guard pageSize > 0 else { return [] }
        guard !HistoryPaginationCoordinator.shared.isLoadingPage(for: self) else { return [] }
        HistoryPaginationCoordinator.shared.setLoadingPage(true, for: self)
        defer { HistoryPaginationCoordinator.shared.setLoadingPage(false, for: self) }

        let loadedIDs = Set(conversations.map(\.id))
        let targetDir = dir ?? ConversationStore.conversationsDirectory
        let db = indexDB ?? (isRunningUnderXCTest ? nil : ConversationIndexDB.shared)

        let newlyLoaded = await Task.detached(priority: .userInitiated) {
            ConversationStore.loadPage(
                from: targetDir,
                offset: 0,
                limit: pageSize,
                excluding: loadedIDs,
                indexDB: db
            )
        }.value

        guard !newlyLoaded.isEmpty else { return [] }
        let existingIDs = Set(conversations.map(\.id))
        let unique = newlyLoaded.filter { !existingIDs.contains($0.id) }
        guard !unique.isEmpty else { return [] }
        conversations = ConversationStore.dedupeByID(conversations + unique)
        return unique
    }

    /// 内存水位控制：当内存已加载会话数超过 `maxLoaded` 时，按 `updatedAt` 从最旧冷会话开始驱逐，
    /// 严格保留当前选中、正在流式生成、置顶以及 `protectedIDs` 指定的会话；被驱逐会话仍在磁盘与 FTS5 索引中，
    /// 随时可通过 `openConversationByID` / `loadNextPage` 无损拉回。返回实际释放条数。
    @discardableResult
    func trimLoadedConversationsIfNeeded(
        maxLoaded: Int = AppViewModel.defaultInMemoryConversationWatermark,
        protectedIDs: Set<UUID> = []
    ) -> Int {
        let cap = max(1, maxLoaded)
        guard conversations.count > cap else { return 0 }

        var protected = protectedIDs
        if let selected = selectedConversationID { protected.insert(selected) }
        if let running = runningConvID { protected.insert(running) }

        var mustKeep: [Conversation] = []
        var evictable: [Conversation] = []
        mustKeep.reserveCapacity(min(conversations.count, cap))
        evictable.reserveCapacity(conversations.count)

        for conv in conversations {
            if conv.pinned || protected.contains(conv.id) {
                mustKeep.append(conv)
            } else {
                evictable.append(conv)
            }
        }

        let remainingBudget = max(0, cap - mustKeep.count)
        guard evictable.count > remainingBudget else { return 0 }

        evictable.sort { $0.updatedAt > $1.updatedAt }
        let keptEvictable = Array(evictable.prefix(remainingBudget))
        let evictedCount = evictable.count - keptEvictable.count
        conversations = ConversationStore.dedupeByID(mustKeep + keptEvictable)
        return evictedCount
    }

    /// 按需从磁盘拉回单条未加载的历史会话并并入内存 `conversations`。
    /// 若已在内存则直接返回内存版本。
    @discardableResult
    func loadConversationOnDemand(id: UUID, from dir: URL? = nil) -> Conversation? {
        if let existing = conversations.first(where: { $0.id == id }) {
            return existing
        }
        let loaded: Conversation?
        if let dir {
            loaded = ConversationStore.loadOne(id: id, from: dir)
        } else {
            loaded = ConversationStore.loadOne(id: id)
        }
        guard let loaded else { return nil }
        conversations = ConversationStore.dedupeByID(conversations + [loaded])
        return loaded
    }

    /// 打开指定会话(若未在内存中,自动通过 `ConversationStore.loadOne` 按需拉回并选中)。
    /// 指定 `scrollToTurnID` 时还会自动定位滚动到对应 Turn；若 `scrollToLatestWhenUnspecified` 为真且未指定 `scrollToTurnID`，自动定位最新轮次。
    @discardableResult
    func openConversationByID(
        _ id: UUID,
        scrollToTurnID: UUID? = nil,
        scrollToLatestWhenUnspecified: Bool = false,
        from dir: URL? = nil
    ) -> Bool {
        guard let loaded = loadConversationOnDemand(id: id, from: dir) else { return false }
        let resolvedTurnID = scrollToTurnID ?? (scrollToLatestWhenUnspecified ? loaded.turns.last?.id : nil)
        if let turnID = resolvedTurnID {
            selectConversationAndTurn(id, turnID)
        } else {
            selectConversation(id)
        }
        return true
    }

    /// 全量历史搜索(穿透内存 100 条上限,通过 SQLite FTS5 返回全量命中含 Turn 定位)。
    /// - 增量刷新：仅把自上次检索后发生变更的内存会话同步进索引（自定义 `indexDB` 时全量同步保证单测隔离）；
    /// - 结果按 `(conversationID, turnID)` 去重，避免 500+ 历史与内存叠加产生重复命中。
    func searchAllConversations(
        _ query: String,
        limit: Int = 50,
        indexDB: ConversationIndexDB? = nil
    ) -> [ConversationSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        let targetDB = indexDB ?? ConversationIndexDB.shared
        let index = ConversationSearchIndex(indexDB: targetDB)
        let usingCustomDB = (indexDB != nil)
        for conv in conversations where conv.deletedAt == nil {
            if usingCustomDB || HistoryPaginationCoordinator.shared.needsIndexSync(conv, for: self) {
                index.update(conv)
                if !usingCustomDB {
                    HistoryPaginationCoordinator.shared.recordIndexSync(conv, for: self)
                }
            }
        }
        let rawHits = index.searchAll(query: trimmed, limit: limit)
        var seen = Set<String>()
        var deduped: [ConversationSearchHit] = []
        deduped.reserveCapacity(rawHits.count)
        for hit in rawHits {
            let key = "\(hit.id.uuidString):\(hit.turnID?.uuidString ?? "title")"
            if seen.insert(key).inserted {
                deduped.append(hit)
            }
        }
        return deduped
    }
}
