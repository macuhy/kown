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

    /// 后台串行落盘器:JSON 编码、原子写文件与 FTS5 索引 upsert 都不在主线程上做。
    nonisolated static let diskWriter = ConversationDiskWriter.shared

    private static func fileURL(for id: UUID) -> URL {
        dir.appendingPathComponent("\(id.uuidString).json")
    }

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
        diskWriter.writeSync([(conv, fileURL(for: conv.id))])
    }

    /// 把指定会话的 pending 内容交给后台串行落盘器(主线程只取快照、不编码不写盘不碰索引锁)。
    private static func flushPending(id: UUID) {
        pendingFlushTasks.removeValue(forKey: id)
        guard let conv = pendingSaves.removeValue(forKey: id) else { return }
        diskWriter.enqueueWrite(conv, to: fileURL(for: conv.id))
    }

    /// 强制把所有 pending 立刻刷盘(app willTerminate / 进后台 / iCloud 切换前)。
    /// 同步兜底只做原子写文件:排在队列里的后台写先按 FIFO 写完,再写本次 pending;
    /// FTS5 索引照常异步排队,来不及写的下次启动由 `syncDirectory` 按 mtime 补齐。
    static func flushAll() {
        let ids = Array(pendingFlushTasks.keys)
        var batch: [(Conversation, URL)] = []
        for id in ids {
            pendingFlushTasks.removeValue(forKey: id)?.cancel()
            if let conv = pendingSaves.removeValue(forKey: id) {
                batch.append((conv, fileURL(for: id)))
            }
        }
        // 没有 pending 时也 drain 一次:保证调用返回后已排队的后台写全部落地(读回一致)。
        diskWriter.writeSync(batch)
    }

    static func delete(_ id: UUID) {
        // 删除前先取消 pending 写入(否则等下 flush 会重建文件)
        pendingFlushTasks.removeValue(forKey: id)?.cancel()
        pendingSaves.removeValue(forKey: id)
        // 走同一条串行队列:排在前面的后台写先完成,删除才不会被迟到的写「复活」。
        diskWriter.deleteSync(id: id, at: fileURL(for: id))
    }
}

/// 会话 JSON 后台串行落盘器。
///
/// - `fileQueue`(串行):JSON 编码 + 原子写文件 + 删除。所有写/删都走这一条队列,天然 FIFO,
///   同步路径(`writeSync` / `deleteSync`)用 `fileQueue.sync` 排在已入队的后台写之后,
///   不会出现「旧版本后写覆盖新版本」或「删除后被迟到的写复活」。
/// - `indexQueue`(串行,低优先级):`ConversationIndexDB` upsert / delete。FTS5 写锁只在这里抢,
///   主线程永远不会因为索引锁被卡住;同步兜底路径也只是把索引任务排进来,不等待它完成。
final class ConversationDiskWriter: @unchecked Sendable {
    static let shared = ConversationDiskWriter(
        indexDBProvider: { isRunningUnderXCTest ? nil : ConversationIndexDB.shared }
    )

    private let fileQueue: DispatchQueue
    private let indexQueue: DispatchQueue
    private let indexDBProvider: @Sendable () -> ConversationIndexDB?
    /// 只在 fileQueue 上使用(含 fileQueue.sync 内),无需额外加锁。
    private let encoder: JSONEncoder

    init(
        label: String = "kown.conversation.disk",
        indexDBProvider: @escaping @Sendable () -> ConversationIndexDB?
    ) {
        self.fileQueue = DispatchQueue(label: label + ".file", qos: .utility)
        self.indexQueue = DispatchQueue(label: label + ".index", qos: .background)
        self.indexDBProvider = indexDBProvider
        self.encoder = Self.makeEncoder()
    }

    /// 落盘编码:去掉 `.prettyPrinted`(体积约小 30–40%,编码更快),保留 `.sortedKeys`
    /// 让同内容产生相同字节(避免 iCloud 无谓重传)。解码端不受格式影响,旧的美化文件照常读取。
    static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        e.dateEncodingStrategy = .iso8601
        return e
    }

    /// 异步写:立即返回,编码与写盘在后台串行队列执行,完成后把索引 upsert 排进索引队列。
    func enqueueWrite(_ conv: Conversation, to url: URL) {
        fileQueue.async { [self] in
            writeOnFileQueue(conv, to: url)
        }
    }

    /// 同步写(退出 / 进后台兜底):阻塞到本批文件写完为止,索引只排队不等待。
    /// 传空数组等价于 drain,确保之前排队的后台写都已落地。
    func writeSync(_ items: [(Conversation, URL)]) {
        fileQueue.sync { [self] in
            for (conv, url) in items {
                writeOnFileQueue(conv, to: url)
            }
        }
    }

    /// 同步删除文件(排在已入队写之后),索引删除排进索引队列。
    func deleteSync(id: UUID, at url: URL) {
        fileQueue.sync { [self] in
            try? FileManager.default.removeItem(at: url)
            guard let db = indexDBProvider() else { return }
            indexQueue.async {
                db.delete(conversationID: id)
            }
        }
    }

    /// 等待已入队的文件写全部完成(不等索引)。
    func drain() {
        fileQueue.sync {}
    }

    /// 等待文件写与其触发的索引写全部完成(单测 / 诊断用)。
    func drainIncludingIndex() {
        fileQueue.sync {}
        indexQueue.sync {}
    }

    private func writeOnFileQueue(_ conv: Conversation, to url: URL) {
        guard let data = try? encoder.encode(conv) else { return }
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            return
        }
        guard let db = indexDBProvider() else { return }
        let mtime = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))
            .flatMap { $0.contentModificationDate } ?? Date()
        indexQueue.async {
            db.upsert(conversation: conv, fileMtime: mtime)
        }
    }
}
