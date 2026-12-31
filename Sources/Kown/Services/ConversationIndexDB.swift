import Foundation
import SQLite3

/// 万级历史会话的本地 SQLite FTS5 持久化索引库(零第三方依赖,直接使用系统内置 SQLite3 + FTS5)。
///
/// 职责:
/// 1. `conv_meta`:保存全量会话轻量元数据(标题、时间、文件 mtime、轮数、标签、置顶、删除态),支持分页与按需拉回。
/// 2. `turn_fts`:按 Turn 粒度的 FTS5 全文索引虚表,内置 CJK 二元分词预处理,实现上万会话毫秒级中英文检索并精准定位到具体 Turn。
/// 3. 启动增量比对磁盘 `.json` 文件 `mtime`,只重解码变更/新增会话并清理已删条目。
///
/// 线程安全:内部通过 `NSLock` 串行化 SQLite 连接访问,同步查询毫秒级返回,可安全被
/// `@MainActor` 搜索栏、`nonisolated` 的 `ConversationRecall` 与后台同步任务共享。
final class ConversationIndexDB: @unchecked Sendable {

    /// 全局本地索引单例(落 `Platform.localDataDir`,不进 iCloud 同步,每台设备独立增量构建)。
    static let shared = ConversationIndexDB(
        url: Platform.localDataDir.appendingPathComponent("conversation-index.sqlite")
    )

    /// 轻量元数据(不加载完整 turns JSON 即可驱动分页列表与计数)。
    struct ConversationMeta: Identifiable, Sendable, Equatable {
        let id: UUID
        let title: String
        let mode: String
        let createdAt: Date
        let updatedAt: Date
        let fileMtime: Date
        let turnCount: Int
        let pinned: Bool
        let deletedAt: Date?
        let folderID: UUID?
        let tags: [String]
    }

    /// SQLite FTS5 检索命中结果(可精准定位到 Turn)。
    struct FTSSearchHit: Identifiable, Sendable, Equatable {
        var id: UUID { conversationID }
        let conversationID: UUID
        let turnID: UUID?
        let turnIndex: Int?
        let title: String
        let rawText: String
        let updatedAt: Date
        /// 正值相关性分(越大越相关,由 `-bm25(turn_fts)` 计算)。
        let score: Double
    }

    /// 增量目录同步统计。
    struct SyncStats: Sendable, Equatable {
        let scanned: Int
        let indexed: Int
        let removed: Int
        let totalCount: Int
    }

    private let lock = NSLock()
    private let dbPath: String
    private var db: OpaquePointer?

    private static let sqliteTransient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    /// 从文件路径打开(或创建)SQLite 索引库。传 `":memory:"` 可建纯内存测试库。
    init(path: String) {
        self.dbPath = path
        openAndMigrateLocked()
    }

    convenience init(url: URL) {
        let parent = url.deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: parent, withIntermediateDirectories: true)
        self.init(path: url.path)
    }

    deinit {
        lock.lock()
        if let db {
            sqlite3_close(db)
            self.db = nil
        }
        lock.unlock()
    }

    // MARK: - 写入 / 删除

    /// 新增或更新单个会话的元数据与全部 Turn 的 FTS5 索引。
    func upsert(conversation: Conversation, fileMtime: Date? = nil) {
        lock.lock()
        defer { lock.unlock() }
        guard ensureOpenLocked() else { return }
        execLocked("BEGIN IMMEDIATE;")
        upsertLocked(conversation: conversation, fileMtime: fileMtime ?? conversation.updatedAt)
        execLocked("COMMIT;")
    }

    /// 批量写入多个会话(单事务提交,万级导入极快)。
    func upsertBatch(_ items: [(conversation: Conversation, fileMtime: Date)]) {
        guard !items.isEmpty else { return }
        lock.lock()
        defer { lock.unlock() }
        guard ensureOpenLocked() else { return }
        execLocked("BEGIN IMMEDIATE;")
        for item in items {
            upsertLocked(conversation: item.conversation, fileMtime: item.fileMtime)
        }
        execLocked("COMMIT;")
    }

    /// 删除指定会话的元数据与 FTS5 索引。
    func delete(conversationID: UUID) {
        lock.lock()
        defer { lock.unlock() }
        guard ensureOpenLocked() else { return }
        execLocked("BEGIN IMMEDIATE;")
        deleteLocked(idString: conversationID.uuidString)
        execLocked("COMMIT;")
    }

    // MARK: - 启动增量目录同步

    /// 扫描会话目录并按文件 `mtime` 与 `conv_meta` 增量比对:
    /// - 新文件或 `mtime` 变化的文件才解码 JSON 并更新索引;
    /// - 磁盘已删除的会话从索引移除;
    /// - 兼容 iCloud 冲突副本(`<id> 2.json`),同 id 保留 `updatedAt` 最新的一份。
    /// 增量同步每段事务最多写入的会话数。首次建索引 / iCloud 一次拉下几百个会话时,
    /// 分段提交并在段间释放锁,主线程搜索 / 分页查询最多只等一段(≈50 条)的写入。
    static let syncBatchSize = 50

    /// 最近一次 `syncDirectory` 实际提交的事务段数(单测 / 诊断用)。
    var lastSyncTransactionCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return lastSyncTransactionCountStorage
    }
    private var lastSyncTransactionCountStorage = 0

    /// 把待写入 / 待删除列表按 `batchSize` 切段(纯函数,单测覆盖)。
    nonisolated static func syncBatchRanges(count: Int, batchSize: Int) -> [Range<Int>] {
        guard count > 0 else { return [] }
        let size = max(1, batchSize)
        return stride(from: 0, to: count, by: size).map { $0..<min($0 + size, count) }
    }

    @discardableResult
    func syncDirectory(_ dir: URL) -> SyncStats {
        syncDirectory(dir, batchSize: Self.syncBatchSize)
    }

    @discardableResult
    func syncDirectory(_ dir: URL, batchSize: Int) -> SyncStats {
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.contentModificationDateKey, .isRegularFileKey]
        ) else {
            return SyncStats(scanned: 0, indexed: 0, removed: 0, totalCount: totalConversationCount(includeDeleted: true))
        }

        let jsonFiles: [(url: URL, mtime: Date, stem: String)] = urls.compactMap { url in
            guard url.pathExtension == "json" else { return nil }
            let vals = try? url.resourceValues(forKeys: [.contentModificationDateKey, .isRegularFileKey])
            guard vals?.isRegularFile != false else { return nil }
            let mtime = vals?.contentModificationDate ?? .distantPast
            let stem = url.deletingPathExtension().lastPathComponent
            return (url, mtime, stem)
        }

        // 先取已有 (id -> fileMtime) 映射
        let existingMtimes = allFileMtimes()
        var seenIDs = Set<String>()
        var filesToDecode: [(url: URL, mtime: Date)] = []

        for file in jsonFiles {
            if let uuid = UUID(uuidString: file.stem) {
                let idStr = uuid.uuidString
                seenIDs.insert(idStr)
                if let oldMtime = existingMtimes[idStr],
                   abs(oldMtime - file.mtime.timeIntervalSince1970) < 0.001 {
                    continue
                }
                filesToDecode.append((file.url, file.mtime))
            } else {
                // 可能是 iCloud 冲突副本("<uuid> 2.json"),需解码看真实 id。
                filesToDecode.append((file.url, file.mtime))
            }
        }

        // 在锁外做磁盘 I/O 与 JSON 解码,避免长时间占锁。
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var decodedByID: [UUID: (conv: Conversation, mtime: Date)] = [:]
        for item in filesToDecode {
            guard let data = try? Data(contentsOf: item.url),
                  let conv = try? decoder.decode(Conversation.self, from: data) else { continue }
            seenIDs.insert(conv.id.uuidString)
            if let prev = decodedByID[conv.id], prev.conv.updatedAt >= conv.updatedAt {
                continue
            }
            decodedByID[conv.id] = (conv, item.mtime)
        }

        let staleIDs = existingMtimes.keys.filter { !seenIDs.contains($0) }

        // 写入与删除统一成操作列表,按 batchSize 分段:每段一个事务,段间放锁并短暂让出 CPU,
        // 避免几百个会话一次性长事务独占互斥锁(主线程搜索栏同步查询会被卡住数秒)。
        enum SyncOp {
            case upsert(Conversation, Date)
            case delete(String)
        }
        let ops: [SyncOp] = decodedByID.values
            .sorted { $0.conv.updatedAt > $1.conv.updatedAt }   // 最近会话先入索引,搜索最先可用
            .map { SyncOp.upsert($0.conv, $0.mtime) }
            + staleIDs.sorted().map { SyncOp.delete($0) }

        lock.lock()
        let opened = ensureOpenLocked()
        lock.unlock()
        guard opened else {
            return SyncStats(scanned: jsonFiles.count, indexed: 0, removed: 0, totalCount: 0)
        }

        let ranges = Self.syncBatchRanges(count: ops.count, batchSize: batchSize)
        for (index, range) in ranges.enumerated() {
            lock.lock()
            execLocked("BEGIN IMMEDIATE;")
            for op in ops[range] {
                switch op {
                case let .upsert(conv, mtime):
                    upsertLocked(conversation: conv, fileMtime: mtime)
                case let .delete(idStr):
                    deleteLocked(idString: idStr)
                }
            }
            execLocked("COMMIT;")
            lock.unlock()
            if index < ranges.count - 1 {
                // 段间让出:给等锁的查询线程一个抢到锁的窗口。
                usleep(2_000)
            }
        }

        lock.lock()
        defer { lock.unlock() }
        lastSyncTransactionCountStorage = ranges.count
        let total = countLocked(includeDeleted: false)
        return SyncStats(
            scanned: jsonFiles.count,
            indexed: decodedByID.count,
            removed: staleIDs.count,
            totalCount: total
        )
    }

    // MARK: - 元数据查询与分页

    func totalConversationCount(includeDeleted: Bool = false) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard ensureOpenLocked() else { return 0 }
        return countLocked(includeDeleted: includeDeleted)
    }

    func metadata(for id: UUID) -> ConversationMeta? {
        lock.lock()
        defer { lock.unlock() }
        guard ensureOpenLocked(), let db else { return nil }
        let sql = """
        SELECT id, title, mode, created_at, updated_at, file_mtime, turn_count, pinned, deleted_at, folder_id, tags_json
        FROM conv_meta WHERE id = ? LIMIT 1;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        defer { sqlite3_finalize(stmt) }
        bindText(stmt, index: 1, value: id.uuidString)
        guard sqlite3_step(stmt) == SQLITE_ROW else { return nil }
        return readMetaRow(stmt)
    }

    /// 按 `updated_at DESC` 分页读取全量轻量元数据。
    func listMetadata(offset: Int, limit: Int, includeDeleted: Bool = false) -> [ConversationMeta] {
        guard limit > 0 else { return [] }
        lock.lock()
        defer { lock.unlock() }
        guard ensureOpenLocked(), let db else { return [] }
        let whereClause = includeDeleted ? "" : "WHERE deleted_at IS NULL"
        let sql = """
        SELECT id, title, mode, created_at, updated_at, file_mtime, turn_count, pinned, deleted_at, folder_id, tags_json
        FROM conv_meta
        \(whereClause)
        ORDER BY updated_at DESC
        LIMIT ? OFFSET ?;
        """
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }
        sqlite3_bind_int(stmt, 1, Int32(limit))
        sqlite3_bind_int(stmt, 2, Int32(max(0, offset)))
        var out: [ConversationMeta] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let meta = readMetaRow(stmt) {
                out.append(meta)
            }
        }
        return out
    }

    // MARK: - FTS5 全文搜索(AND 模式,精准定位 Turn)

    /// 全量跨对话 FTS5 搜索:支持中英文 CJK 二元分词与精确二次校验,每个会话返回最匹配的一条 Turn 命中。
    func search(
        query: String,
        limit: Int = 50,
        excluding: UUID? = nil,
        includeDeleted: Bool = false
    ) -> [FTSSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }
        let terms = Self.extractQueryTerms(trimmed)
        guard !terms.isEmpty else { return [] }
        let matchExpr = Self.buildFTSMatchQuery(terms: terms, requireAll: true)
        guard !matchExpr.isEmpty else { return [] }

        let candidateRows = queryFTS(
            matchExpr: matchExpr,
            rowLimit: max(limit * 6, 120),
            excluding: excluding,
            includeDeleted: includeDeleted
        )
        guard !candidateRows.isEmpty else { return [] }

        // 二次精确校验(消除 CJK bigram 跨界误命中),按 conversationID 去重保留最高分 Turn。
        var bestByConv: [UUID: FTSSearchHit] = [:]
        for row in candidateRows {
            let haystack = row.title + "\n" + row.rawText
            guard terms.allSatisfy({ haystack.range(of: $0, options: .caseInsensitive) != nil }) else {
                continue
            }
            if let existing = bestByConv[row.conversationID] {
                if Self.isBetterHit(row, than: existing) {
                    bestByConv[row.conversationID] = row
                }
            } else {
                bestByConv[row.conversationID] = row
            }
        }

        return bestByConv.values
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.0001 { return lhs.score > rhs.score }
                if lhs.updatedAt != rhs.updatedAt { return lhs.updatedAt > rhs.updatedAt }
                return lhs.conversationID.uuidString < rhs.conversationID.uuidString
            }
            .prefix(limit)
            .map { $0 }
    }

    // MARK: - 跨对话语义召回查询(OR 召回 + 覆盖率门槛)

    /// 供 `ConversationRecall` 使用的万级历史跨对话召回:
    /// 至少覆盖一半查询词(向上取整),按「命中词数 + BM25 分」排序,排除当前会话与已删会话。
    func recallSearch(query: String, excluding: UUID?, topK: Int = 3) -> [FTSSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, topK > 0 else { return [] }
        let terms = Self.extractRecallTerms(trimmed)
        guard !terms.isEmpty else { return [] }

        let matchExpr = Self.buildFTSMatchQuery(terms: terms, requireAll: false)
        guard !matchExpr.isEmpty else { return [] }

        let candidateRows = queryFTS(
            matchExpr: matchExpr,
            rowLimit: max(topK * 20, 80),
            excluding: excluding,
            includeDeleted: false
        )
        guard !candidateRows.isEmpty else { return [] }

        let need = max(1, (terms.count + 1) / 2)
        var bestByConv: [UUID: (hit: FTSSearchHit, matched: Int)] = [:]
        for row in candidateRows {
            let haystack = row.title + "\n" + row.rawText
            var matched = 0
            for t in terms where haystack.range(of: t, options: .caseInsensitive) != nil {
                matched += 1
            }
            guard matched >= need else { continue }
            let combinedScore = Double(matched) * 100.0 + row.score
            let scoredHit = FTSSearchHit(
                conversationID: row.conversationID,
                turnID: row.turnID,
                turnIndex: row.turnIndex,
                title: row.title,
                rawText: row.rawText,
                updatedAt: row.updatedAt,
                score: combinedScore
            )
            if let existing = bestByConv[row.conversationID] {
                if matched > existing.matched || (matched == existing.matched && scoredHit.score > existing.hit.score) {
                    bestByConv[row.conversationID] = (scoredHit, matched)
                }
            } else {
                bestByConv[row.conversationID] = (scoredHit, matched)
            }
        }

        return bestByConv.values
            .sorted { lhs, rhs in
                if lhs.matched != rhs.matched { return lhs.matched > rhs.matched }
                if abs(lhs.hit.score - rhs.hit.score) > 0.0001 { return lhs.hit.score > rhs.hit.score }
                return lhs.hit.updatedAt > rhs.hit.updatedAt
            }
            .prefix(topK)
            .map(\.hit)
    }

    // MARK: - CJK 二元分词与 FTS5 查询构建(纯函数,可供测试验证)

    /// 把原始文本预处理成适合 FTS5 `unicode61` 的分词串:
    /// - 英文/数字按词保留(小写);
    /// - 连续 CJK 字符输出「单字 + 相邻二元组」,让单字搜索与长词精确搜索都能命中 FTS5 索引。
    nonisolated static func preprocessForFTS(_ text: String) -> String {
        guard !text.isEmpty else { return "" }
        var tokens: [String] = []
        var asciiBuf = ""
        var cjkRun: [Character] = []

        func flushASCII() {
            if !asciiBuf.isEmpty {
                tokens.append(asciiBuf.lowercased())
                asciiBuf.removeAll(keepingCapacity: true)
            }
        }
        func flushCJK() {
            guard !cjkRun.isEmpty else { return }
            for ch in cjkRun {
                tokens.append(String(ch))
            }
            if cjkRun.count >= 2 {
                for i in 0..<(cjkRun.count - 1) {
                    tokens.append(String(cjkRun[i]) + String(cjkRun[i + 1]))
                }
            }
            cjkRun.removeAll(keepingCapacity: true)
        }

        for ch in text {
            if isCJKCharacter(ch) {
                flushASCII()
                cjkRun.append(ch)
            } else if ch.isLetter || ch.isNumber {
                flushCJK()
                asciiBuf.append(ch)
            } else {
                flushASCII()
                flushCJK()
            }
        }
        flushASCII()
        flushCJK()
        return tokens.joined(separator: " ")
    }

    /// 拆出用户查询中的词段(中文连续段整段保留,英文/数字按词)。
    nonisolated static func extractQueryTerms(_ query: String) -> [String] {
        var terms: [String] = []
        var asciiBuf = ""
        var cjkBuf = ""

        func flushASCII() {
            if !asciiBuf.isEmpty {
                terms.append(asciiBuf)
                asciiBuf.removeAll(keepingCapacity: true)
            }
        }
        func flushCJK() {
            if !cjkBuf.isEmpty {
                terms.append(cjkBuf)
                cjkBuf.removeAll(keepingCapacity: true)
            }
        }

        for ch in query {
            if isCJKCharacter(ch) {
                flushASCII()
                cjkBuf.append(ch)
            } else if ch.isLetter || ch.isNumber {
                flushCJK()
                asciiBuf.append(ch)
            } else {
                flushASCII()
                flushCJK()
            }
        }
        flushASCII()
        flushCJK()
        return terms
    }

    /// 召回用查询词:过滤单字母英文噪声,保留中文与 >= 2 字符英文词。
    nonisolated static func extractRecallTerms(_ query: String) -> [String] {
        extractQueryTerms(query).filter { term in
            term.count >= 2 || term.allSatisfy { isCJKCharacter($0) }
        }
    }

    /// 构建安全的 FTS5 MATCH 表达式(所有词条加双引号转义,杜绝语法注入或特殊字符报错)。
    nonisolated static func buildFTSMatchQuery(terms: [String], requireAll: Bool) -> String {
        var clauses: [String] = []
        for term in terms {
            let trimmed = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            let chars = Array(trimmed)
            if chars.allSatisfy({ isCJKCharacter($0) }) {
                if chars.count == 1 {
                    clauses.append(quoteFTSToken(String(chars[0])))
                } else {
                    var bigrams: [String] = []
                    for i in 0..<(chars.count - 1) {
                        bigrams.append(quoteFTSToken(String(chars[i]) + String(chars[i + 1])))
                    }
                    let joined = bigrams.joined(separator: " ")
                    clauses.append(requireAll ? joined : "(\(joined))")
                }
            } else {
                let lower = trimmed.lowercased()
                clauses.append("\(quoteFTSToken(lower))*")
            }
        }
        guard !clauses.isEmpty else { return "" }
        return requireAll ? clauses.joined(separator: " ") : clauses.joined(separator: " OR ")
    }

    nonisolated private static func quoteFTSToken(_ token: String) -> String {
        let escaped = token.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    nonisolated static func isCJKCharacter(_ ch: Character) -> Bool {
        ch.unicodeScalars.contains { scalar in
            let v = scalar.value
            return (0x4E00...0x9FFF).contains(v)
                || (0x3400...0x4DBF).contains(v)
                || (0xF900...0xFAFF).contains(v)
                || (0x3040...0x30FF).contains(v)
                || (0xAC00...0xD7AF).contains(v)
        }
    }

    // MARK: - 内部 SQLite 实现

    private func openAndMigrateLocked() {
        var handle: OpaquePointer?
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_CREATE | SQLITE_OPEN_FULLMUTEX
        guard sqlite3_open_v2(dbPath, &handle, flags, nil) == SQLITE_OK, let handle else {
            if let handle { sqlite3_close(handle) }
            db = nil
            return
        }
        db = handle
        sqlite3_busy_timeout(handle, 3000)
        if dbPath != ":memory:" {
            execLocked("PRAGMA journal_mode=WAL;")
            execLocked("PRAGMA synchronous=NORMAL;")
        }
        execLocked("PRAGMA temp_store=MEMORY;")

        execLocked("""
        CREATE TABLE IF NOT EXISTS conv_meta (
            id TEXT PRIMARY KEY,
            title TEXT NOT NULL,
            mode TEXT NOT NULL,
            created_at REAL NOT NULL,
            updated_at REAL NOT NULL,
            file_mtime REAL NOT NULL,
            turn_count INTEGER NOT NULL,
            pinned INTEGER NOT NULL DEFAULT 0,
            deleted_at REAL,
            folder_id TEXT,
            tags_json TEXT NOT NULL DEFAULT '[]'
        );
        """)
        execLocked("CREATE INDEX IF NOT EXISTS idx_conv_meta_updated ON conv_meta(updated_at DESC);")
        execLocked("CREATE INDEX IF NOT EXISTS idx_conv_meta_mtime ON conv_meta(file_mtime DESC);")
        execLocked("""
        CREATE VIRTUAL TABLE IF NOT EXISTS turn_fts USING fts5(
            conv_id UNINDEXED,
            turn_id UNINDEXED,
            turn_index UNINDEXED,
            title_raw UNINDEXED,
            raw_text UNINDEXED,
            indexed_text,
            tokenize='unicode61 remove_diacritics 0'
        );
        """)
    }

    private func ensureOpenLocked() -> Bool {
        if db != nil { return true }
        openAndMigrateLocked()
        return db != nil
    }

    private func execLocked(_ sql: String) {
        guard let db else { return }
        sqlite3_exec(db, sql, nil, nil, nil)
    }

    private func upsertLocked(conversation conv: Conversation, fileMtime: Date) {
        guard let db else { return }
        let idStr = conv.id.uuidString
        let tagsJSON = (try? String(data: JSONEncoder().encode(conv.tags), encoding: .utf8)) ?? "[]"

        // 1) Upsert conv_meta
        let metaSQL = """
        INSERT INTO conv_meta (id, title, mode, created_at, updated_at, file_mtime, turn_count, pinned, deleted_at, folder_id, tags_json)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        ON CONFLICT(id) DO UPDATE SET
            title = excluded.title,
            mode = excluded.mode,
            created_at = excluded.created_at,
            updated_at = excluded.updated_at,
            file_mtime = excluded.file_mtime,
            turn_count = excluded.turn_count,
            pinned = excluded.pinned,
            deleted_at = excluded.deleted_at,
            folder_id = excluded.folder_id,
            tags_json = excluded.tags_json;
        """
        var metaStmt: OpaquePointer?
        if sqlite3_prepare_v2(db, metaSQL, -1, &metaStmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(metaStmt) }
            bindText(metaStmt, index: 1, value: idStr)
            bindText(metaStmt, index: 2, value: conv.title)
            bindText(metaStmt, index: 3, value: conv.mode.rawValue)
            sqlite3_bind_double(metaStmt, 4, conv.createdAt.timeIntervalSince1970)
            sqlite3_bind_double(metaStmt, 5, conv.updatedAt.timeIntervalSince1970)
            sqlite3_bind_double(metaStmt, 6, fileMtime.timeIntervalSince1970)
            sqlite3_bind_int(metaStmt, 7, Int32(conv.turns.count))
            sqlite3_bind_int(metaStmt, 8, conv.pinned ? 1 : 0)
            if let del = conv.deletedAt {
                sqlite3_bind_double(metaStmt, 9, del.timeIntervalSince1970)
            } else {
                sqlite3_bind_null(metaStmt, 9)
            }
            if let fid = conv.folderID {
                bindText(metaStmt, index: 10, value: fid.uuidString)
            } else {
                sqlite3_bind_null(metaStmt, 10)
            }
            bindText(metaStmt, index: 11, value: tagsJSON)
            sqlite3_step(metaStmt)
        }

        // 2) Replace turn_fts rows for this conversation
        deleteFTSLocked(idString: idStr)

        let insertSQL = """
        INSERT INTO turn_fts (conv_id, turn_id, turn_index, title_raw, raw_text, indexed_text)
        VALUES (?, ?, ?, ?, ?, ?);
        """
        var ftsStmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, insertSQL, -1, &ftsStmt, nil) == SQLITE_OK else { return }
        defer { sqlite3_finalize(ftsStmt) }

        let title = conv.title
        if conv.turns.isEmpty {
            let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedTitle.isEmpty {
                bindText(ftsStmt, index: 1, value: idStr)
                bindText(ftsStmt, index: 2, value: "")
                sqlite3_bind_int(ftsStmt, 3, -1)
                bindText(ftsStmt, index: 4, value: title)
                bindText(ftsStmt, index: 5, value: title)
                bindText(ftsStmt, index: 6, value: Self.preprocessForFTS(title))
                sqlite3_step(ftsStmt)
                sqlite3_reset(ftsStmt)
            }
            return
        }

        for (idx, turn) in conv.turns.enumerated() {
            let turnText = Self.turnSearchableText(turn)
            let combinedForIndex = title.isEmpty ? turnText : (title + "\n" + turnText)
            let processed = Self.preprocessForFTS(combinedForIndex)
            guard !processed.isEmpty else { continue }
            bindText(ftsStmt, index: 1, value: idStr)
            bindText(ftsStmt, index: 2, value: turn.id.uuidString)
            sqlite3_bind_int(ftsStmt, 3, Int32(idx))
            bindText(ftsStmt, index: 4, value: title)
            bindText(ftsStmt, index: 5, value: turnText)
            bindText(ftsStmt, index: 6, value: processed)
            sqlite3_step(ftsStmt)
            sqlite3_reset(ftsStmt)
        }
    }

    private func deleteLocked(idString: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM conv_meta WHERE id = ?;", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: idString)
            sqlite3_step(stmt)
        }
        deleteFTSLocked(idString: idString)
    }

    private func deleteFTSLocked(idString: String) {
        guard let db else { return }
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "DELETE FROM turn_fts WHERE conv_id = ?;", -1, &stmt, nil) == SQLITE_OK {
            defer { sqlite3_finalize(stmt) }
            bindText(stmt, index: 1, value: idString)
            sqlite3_step(stmt)
        }
    }

    private func allFileMtimes() -> [String: Double] {
        lock.lock()
        defer { lock.unlock() }
        guard ensureOpenLocked(), let db else { return [:] }
        var out: [String: Double] = [:]
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, "SELECT id, file_mtime FROM conv_meta;", -1, &stmt, nil) == SQLITE_OK else {
            return [:]
        }
        defer { sqlite3_finalize(stmt) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            if let id = columnText(stmt, index: 0) {
                out[id] = sqlite3_column_double(stmt, 1)
            }
        }
        return out
    }

    private func countLocked(includeDeleted: Bool) -> Int {
        guard let db else { return 0 }
        let sql = includeDeleted
            ? "SELECT COUNT(*) FROM conv_meta;"
            : "SELECT COUNT(*) FROM conv_meta WHERE deleted_at IS NULL;"
        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return 0 }
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_step(stmt) == SQLITE_ROW else { return 0 }
        return Int(sqlite3_column_int64(stmt, 0))
    }

    private func queryFTS(
        matchExpr: String,
        rowLimit: Int,
        excluding: UUID?,
        includeDeleted: Bool
    ) -> [FTSSearchHit] {
        lock.lock()
        defer { lock.unlock() }
        guard ensureOpenLocked(), let db else { return [] }

        var filters = ["turn_fts MATCH ?"]
        if !includeDeleted {
            filters.append("m.deleted_at IS NULL")
        }
        if excluding != nil {
            filters.append("turn_fts.conv_id != ?")
        }

        let sql = """
        SELECT turn_fts.conv_id, turn_fts.turn_id, turn_fts.turn_index,
               turn_fts.title_raw, turn_fts.raw_text, m.updated_at, bm25(turn_fts)
        FROM turn_fts
        JOIN conv_meta m ON m.id = turn_fts.conv_id
        WHERE \(filters.joined(separator: " AND "))
        ORDER BY bm25(turn_fts) ASC, m.updated_at DESC
        LIMIT ?;
        """

        var stmt: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return [] }
        defer { sqlite3_finalize(stmt) }

        var bindIdx: Int32 = 1
        bindText(stmt, index: bindIdx, value: matchExpr)
        bindIdx += 1
        if let excluding {
            bindText(stmt, index: bindIdx, value: excluding.uuidString)
            bindIdx += 1
        }
        sqlite3_bind_int(stmt, bindIdx, Int32(rowLimit))

        var rows: [FTSSearchHit] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            guard let convIDStr = columnText(stmt, index: 0),
                  let convID = UUID(uuidString: convIDStr) else { continue }
            let turnIDStr = columnText(stmt, index: 1) ?? ""
            let turnID = turnIDStr.isEmpty ? nil : UUID(uuidString: turnIDStr)
            let rawTurnIdx = Int(sqlite3_column_int(stmt, 2))
            let turnIdx: Int? = rawTurnIdx >= 0 ? rawTurnIdx : nil
            let title = columnText(stmt, index: 3) ?? ""
            let rawText = columnText(stmt, index: 4) ?? ""
            let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
            // FTS5 bm25() 返回负值(越负越相关),取反转为正分。
            let bm25Raw = sqlite3_column_double(stmt, 6)
            let score = -bm25Raw + 1.0
            rows.append(FTSSearchHit(
                conversationID: convID,
                turnID: turnID,
                turnIndex: turnIdx,
                title: title,
                rawText: rawText,
                updatedAt: updatedAt,
                score: score
            ))
        }
        return rows
    }

    private func readMetaRow(_ stmt: OpaquePointer?) -> ConversationMeta? {
        guard let idStr = columnText(stmt, index: 0),
              let id = UUID(uuidString: idStr) else { return nil }
        let title = columnText(stmt, index: 1) ?? ""
        let mode = columnText(stmt, index: 2) ?? ConversationMode.council.rawValue
        let createdAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 3))
        let updatedAt = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 4))
        let fileMtime = Date(timeIntervalSince1970: sqlite3_column_double(stmt, 5))
        let turnCount = Int(sqlite3_column_int(stmt, 6))
        let pinned = sqlite3_column_int(stmt, 7) != 0
        let deletedAt: Date? = sqlite3_column_type(stmt, 8) == SQLITE_NULL
            ? nil
            : Date(timeIntervalSince1970: sqlite3_column_double(stmt, 8))
        let folderID: UUID? = columnText(stmt, index: 9).flatMap(UUID.init(uuidString:))
        let tagsJSON = columnText(stmt, index: 10) ?? "[]"
        let tags = (try? JSONDecoder().decode([String].self, from: Data(tagsJSON.utf8))) ?? []
        return ConversationMeta(
            id: id,
            title: title,
            mode: mode,
            createdAt: createdAt,
            updatedAt: updatedAt,
            fileMtime: fileMtime,
            turnCount: turnCount,
            pinned: pinned,
            deletedAt: deletedAt,
            folderID: folderID,
            tags: tags
        )
    }

    private func bindText(_ stmt: OpaquePointer?, index: Int32, value: String) {
        _ = value.withCString { cstr in
            sqlite3_bind_text(stmt, index, cstr, -1, Self.sqliteTransient)
        }
    }

    private func columnText(_ stmt: OpaquePointer?, index: Int32) -> String? {
        guard let ptr = sqlite3_column_text(stmt, index) else { return nil }
        return String(cString: ptr)
    }

    nonisolated static func turnSearchableText(_ turn: Turn) -> String {
        var parts: [String] = []
        if !turn.prompt.isEmpty { parts.append(turn.prompt) }
        for key in turn.panelOrder {
            if let text = turn.responses[key], !text.isEmpty {
                parts.append(text)
            }
        }
        // 兼容未在 panelOrder 里的响应
        let orderedSet = Set(turn.panelOrder)
        for (k, v) in turn.responses where !orderedSet.contains(k) && !v.isEmpty {
            parts.append(v)
        }
        if let chair = turn.chairSummary, !chair.isEmpty { parts.append(chair) }
        if let summary = turn.summaryText, !summary.isEmpty { parts.append(summary) }
        if let rounds = turn.debateRounds {
            for round in rounds { parts.append(contentsOf: round.responses.values.filter { !$0.isEmpty }) }
        }
        if let reasoning = turn.reasoningByProvider {
            parts.append(contentsOf: reasoning.values.filter { !$0.isEmpty })
        }
        return parts.joined(separator: "\n")
    }

    private static func isBetterHit(_ candidate: FTSSearchHit, than existing: FTSSearchHit) -> Bool {
        // 有具体 turnID 优先于纯标题行,其次比较 BM25 分。
        if (candidate.turnID != nil) != (existing.turnID != nil) {
            return candidate.turnID != nil
        }
        return candidate.score > existing.score
    }
}
