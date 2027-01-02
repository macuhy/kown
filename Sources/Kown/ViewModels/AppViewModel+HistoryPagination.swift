import Foundation

/// 万级历史会话的分页加载与按需拉回扩展。
///
/// 配合 `ConversationStore` + `ConversationIndexDB`(SQLite FTS5):
/// - 启动时仅加载最近 100 条到内存,其余留在磁盘并由 SQLite FTS5 全量索引;
/// - 用户滚动翻页时通过 `loadNextPage` 增量拉取更多历史会话;
/// - 搜索或记忆卡片溯源命中未加载的旧会话时,通过 `loadConversationOnDemand` / `openConversationByID`
///   自动调用 `ConversationStore.loadOne` 从磁盘拉回内存并选中(可精确滚到目标 Turn)。
extension AppViewModel {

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
    /// 返回本次新加载进内存的会话列表。
    @discardableResult
    func loadNextPage(
        pageSize: Int = ConversationStore.defaultPageSize,
        from dir: URL? = nil,
        indexDB: ConversationIndexDB? = nil
    ) async -> [Conversation] {
        guard pageSize > 0 else { return [] }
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
    func searchAllConversations(
        _ query: String,
        limit: Int = 50,
        indexDB: ConversationIndexDB? = nil
    ) -> [ConversationSearchHit] {
        let index = ConversationSearchIndex(indexDB: indexDB ?? ConversationIndexDB.shared)
        for conv in conversations where conv.deletedAt == nil {
            index.update(conv)
        }
        return index.searchAll(query: query, limit: limit)
    }
}
