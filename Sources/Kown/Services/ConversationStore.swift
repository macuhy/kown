import Foundation

/// 一个会话一个 JSON 文件，放在 [syncedDataDir]/conversations/<id>.json
/// (默认本地 `~/.kown`,iCloud 同步开启时位于 iCloud Documents 容器内)。
@MainActor
enum ConversationStore {
    /// 启动时加载到内存的最大条数 — 防止重度用户累积上千条把内存挤爆。
    /// 文件全部保留在磁盘,旧的通过 SQLite FTS5 全量秒搜 / 分页 `loadPage` / 按需 `loadOne` 拉回。
    nonisolated static let maxLoadedOnStartup = 100
    /// 分页加载默认每页条数。
    nonisolated static let defaultPageSize = 50

    private static var dir: URL {
        let url = Platform.syncedDataDir.appendingPathComponent("conversations", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: url, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700 as NSNumber]
        )
        return url
    }

    /// 供同模块扩展(如分页加载/索引同步)获取当前会话目录。
    static var conversationsDirectory: URL { dir }

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }()

    private static let decoder: JSONDecoder = {
        let d = JSONDecoder()
        d.dateDecodingStrategy = .iso8601
        return d
    }()

    /// loadAll 的后台版:主线程先解析 dir(Platform.syncedDataDir 是 @MainActor),再把扫描+解码挪后台。
    /// 冷启动时 init 用它,避免一启动就在主线程 O(N) 解码上百个 JSON(撑出 0.5–1.5s 白屏)。
    /// 同时在后台低优先级触发一次 `ConversationIndexDB` 磁盘 mtime 增量同步,确保万级历史秒搜就绪。
    static func loadAllAsync() async -> [Conversation] {
        let dirURL = dir
        let loaded = await Task.detached(priority: .userInitiated) { loadAll(from: dirURL) }.value
        if !isRunningUnderXCTest {
            Task.detached(priority: .utility) {
                _ = ConversationIndexDB.shared.syncDirectory(dirURL)
            }
        }
        return loaded
    }

    /// 显式增量同步当前会话目录到 SQLite FTS5 全量索引(后台线程执行)。
    @discardableResult
    static func syncSearchIndexAsync() async -> ConversationIndexDB.SyncStats {
        let dirURL = dir
        return await Task.detached(priority: .utility) {
            ConversationIndexDB.shared.syncDirectory(dirURL)
        }.value
    }

    /// 启动时只加载最近 `maxLoadedOnStartup` 条(按文件 mtime 倒序),其他留在磁盘。
    /// 避免一启动就 O(N) 解码所有 JSON、内存膨胀。
    static func loadAll() -> [Conversation] {
        loadAll(from: dir)
    }

    /// 纯函数实现:给定 conversations 目录,扫描 + 解码 + 去重。
    /// nonisolated:无主线程状态依赖,可在后台线程跑(用局部 decoder,因为共享的 static decoder
    /// 是 @MainActor 隔离的、非 Sendable)。dir 由调用方在主线程解析后传入。
    nonisolated static func loadAll(from dir: URL) -> [Conversation] {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            return []
        }
        let jsonURLs = urls.filter { $0.pathExtension == "json" }
        // 按 mtime 排序 — 比按 updatedAt 排再切快得多(不用先全部 decode)
        let recentURLs = jsonURLs
            .map { url -> (URL, Date) in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))
                    .flatMap { $0.contentModificationDate } ?? .distantPast
                return (url, mtime)
            }
            .sorted { $0.1 > $1.1 }
            .prefix(maxLoadedOnStartup)
            .map { $0.0 }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var convs: [Conversation] = []
        for url in recentURLs {
            guard let data = try? Data(contentsOf: url),
                  let conv = try? decoder.decode(Conversation.self, from: data) else { continue }
            convs.append(conv)
        }
        return dedupeByID(convs)
    }

    /// 按 id 去重,保留 `updatedAt` 最新的一份,并按 `updatedAt` 倒序返回。
    ///
    /// iCloud 冲突会生成「`<id> 2.json`」这类副本,同一个 id 会被读到多份。若不去重,
    /// `SidebarView` 的 `ForEach` 拿到重复 Identifiable id,SwiftUI 布局会错乱(行错位 / 大片空白)。
    /// 抽成纯静态函数给单测覆盖。
    nonisolated static func dedupeByID(_ convs: [Conversation]) -> [Conversation] {
        var byID: [UUID: Conversation] = [:]
        for conv in convs {
            if let existing = byID[conv.id], existing.updatedAt >= conv.updatedAt { continue }
            byID[conv.id] = conv
        }
        return byID.values.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// 按 id 单独加载一条 — 给"加载更多"、全局搜索命中未加载会话、记忆卡片跳回原会话使用。
    static func loadOne(id: UUID) -> Conversation? {
        loadOne(id: id, from: dir)
    }

    /// 纯函数版按 id 加载单条会话(可在后台线程或临时目录单测中调用)。
    nonisolated static func loadOne(id: UUID, from dir: URL) -> Conversation? {
        let url = dir.appendingPathComponent("\(id.uuidString).json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let data = try? Data(contentsOf: url),
           let conv = try? decoder.decode(Conversation.self, from: data) {
            return conv
        }
        // 兼容 iCloud 冲突副本("<uuid> 2.json")
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return nil
        }
        let prefix = id.uuidString
        var best: Conversation?
        for candidate in urls where candidate.pathExtension == "json" && candidate.lastPathComponent.hasPrefix(prefix) {
            guard let data = try? Data(contentsOf: candidate),
                  let conv = try? decoder.decode(Conversation.self, from: data),
                  conv.id == id else { continue }
            if let prev = best, prev.updatedAt >= conv.updatedAt { continue }
            best = conv
        }
        return best
    }

    /// 分页加载未在内存中的历史会话(主线程解析目录后在后台解码)。
    static func loadPageAsync(
        offset: Int = 0,
        limit: Int = defaultPageSize,
        excluding loadedIDs: Set<UUID> = []
    ) async -> [Conversation] {
        let dirURL = dir
        let db = isRunningUnderXCTest ? nil : ConversationIndexDB.shared
        return await Task.detached(priority: .userInitiated) {
            loadPage(from: dirURL, offset: offset, limit: limit, excluding: loadedIDs, indexDB: db)
        }.value
    }

    /// 纯函数版分页加载:优先通过 `ConversationIndexDB` 的 `conv_meta` 按 `updated_at DESC`
    /// 直接取目标页的 UUID(避免全量扫上万个文件);若索引尚未构建则回退按文件 `mtime DESC` 扫描。
    nonisolated static func loadPage(
        from dir: URL,
        offset: Int,
        limit: Int,
        excluding loadedIDs: Set<UUID> = [],
        indexDB: ConversationIndexDB? = nil
    ) -> [Conversation] {
        guard limit > 0 else { return [] }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        // 优先走 SQLite 轻量元数据分页(O(limit),无需扫盘)
        if let db = indexDB, db.totalConversationCount(includeDeleted: true) > 0 {
            var collected: [Conversation] = []
            var cursor = max(0, offset)
            let batchSize = max(limit * 2, 50)
            while collected.count < limit {
                let metas = db.listMetadata(offset: cursor, limit: batchSize, includeDeleted: true)
                if metas.isEmpty { break }
                cursor += metas.count
                for meta in metas {
                    if loadedIDs.contains(meta.id) { continue }
                    if let conv = loadOne(id: meta.id, from: dir) {
                        collected.append(conv)
                        if collected.count >= limit { break }
                    }
                }
                if metas.count < batchSize { break }
            }
            return dedupeByID(collected)
        }

        // 回退:按磁盘文件 mtime 倒序分页
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir, includingPropertiesForKeys: [.contentModificationDateKey]
        ) else {
            return []
        }
        let sortedURLs = urls
            .filter { $0.pathExtension == "json" }
            .map { url -> (URL, Date) in
                let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))
                    .flatMap { $0.contentModificationDate } ?? .distantPast
                return (url, mtime)
            }
            .sorted { $0.1 > $1.1 }
            .map(\.0)

        var skipped = 0
        var collected: [Conversation] = []
        var seen = loadedIDs
        for url in sortedURLs {
            let stem = url.deletingPathExtension().lastPathComponent
            if let stemID = UUID(uuidString: stem), seen.contains(stemID) {
                continue
            }
            if skipped < offset {
                skipped += 1
                continue
            }
            guard let data = try? Data(contentsOf: url),
                  let conv = try? decoder.decode(Conversation.self, from: data) else { continue }
            if !seen.insert(conv.id).inserted { continue }
            collected.append(conv)
            if collected.count >= limit { break }
        }
        return dedupeByID(collected)
    }

    /// 磁盘/索引中存储的会话总数。
    nonisolated static func totalStoredCount(from dir: URL, indexDB: ConversationIndexDB? = nil) -> Int {
        if let db = indexDB {
            let indexed = db.totalConversationCount(includeDeleted: false)
            if indexed > 0 { return indexed }
        }
        guard let urls = try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil) else {
            return 0
        }
        return urls.filter { $0.pathExtension == "json" }.count
    }

    /// 同一 conversation 的合并写盘缓冲(MainActor 隔离,无需锁)。
    /// Council 一轮里 N 家 provider 各完成一次会触发 N 次 save,
    /// 长会话 80K+ JSON 反复 encode+write 是个真实痛点;
    /// 300ms 内的多次 save 合并成 1 次,落盘前总取最新版本。
    private static var pendingSaves: [UUID: Conversation] = [:]
    private static var pendingFlushTasks: [UUID: Task<Void, Never>] = [:]
    private static let saveDebounceNanos: UInt64 = 300_000_000

    /// 异步 / 节流写盘(普通调用走这里)。同步立即写请用 `saveImmediately(_:)`。
    static func save(_ conv: Conversation) {
        pendingSaves[conv.id] = conv  // 总取最新版本
        if pendingFlushTasks[conv.id] != nil { return } // 已有 pending task
        let id = conv.id
        pendingFlushTasks[id] = Task { @MainActor in
            try? await Task.sleep(nanoseconds: saveDebounceNanos)
            flushPending(id: id)
        }
    }

    /// 立即同步写盘(app 退出 / 关闭会话等关键时刻调用,确保数据落地)。
    static func saveImmediately(_ conv: Conversation) {
        pendingSaves.removeValue(forKey: conv.id)
        pendingFlushTasks.removeValue(forKey: conv.id)?.cancel()
        writeToDisk(conv)
    }

    /// 把指定会话的 pending 内容真正写盘
    private static func flushPending(id: UUID) {
        pendingFlushTasks.removeValue(forKey: id)
        guard let conv = pendingSaves.removeValue(forKey: id) else { return }
        writeToDisk(conv)
    }

    /// 强制把所有 pending 立刻刷盘(app willTerminate / iCloud 切换前)
    static func flushAll() {
        let ids = Array(pendingFlushTasks.keys)
        for id in ids {
            pendingFlushTasks.removeValue(forKey: id)?.cancel()
            if let conv = pendingSaves.removeValue(forKey: id) {
                writeToDisk(conv)
            }
        }
    }

    private static func writeToDisk(_ conv: Conversation) {
        let url = dir.appendingPathComponent("\(conv.id.uuidString).json")
        guard let data = try? encoder.encode(conv) else { return }
        try? data.write(to: url, options: .atomic)
        if !isRunningUnderXCTest {
            let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))
                .flatMap { $0.contentModificationDate } ?? Date()
            ConversationIndexDB.shared.upsert(conversation: conv, fileMtime: mtime)
        }
    }

    static func delete(_ id: UUID) {
        // 删除前先取消 pending 写入(否则等下 flush 会重建文件)
        pendingFlushTasks.removeValue(forKey: id)?.cancel()
        pendingSaves.removeValue(forKey: id)
        let url = dir.appendingPathComponent("\(id.uuidString).json")
        try? FileManager.default.removeItem(at: url)
        if !isRunningUnderXCTest {
            ConversationIndexDB.shared.delete(conversationID: id)
        }
    }
}
