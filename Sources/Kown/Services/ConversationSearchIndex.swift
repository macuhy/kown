import Foundation
import Observation

// MARK: - 跨会话全文搜索索引

/// 单条会话的搜索命中结果
struct ConversationSearchHit: Identifiable, Equatable, Sendable {
    /// 命中的会话 id
    let id: UUID
    /// 命中片段(已截取上下文,供高亮展示)
    let snippet: String
    /// 片段中需要高亮的子串范围(相对 snippet),可能为空
    let highlight: Range<String.Index>?
    /// 命中的具体 Turn ID(若有,供一键跳回并滚动定位)
    let turnID: UUID?
    /// 命中的 Turn 序号(0-based)
    let turnIndex: Int?
    /// 会话标题(对尚未加载到内存的万级磁盘历史会话,无需解码 JSON 即可展示标题)
    let conversationTitle: String?
    /// 是否仅来自磁盘 SQLite FTS5 索引(尚未加载到内存,点击时需按需 `loadOne` 拉回)
    let isOnDiskOnly: Bool

    init(
        id: UUID,
        snippet: String,
        highlight: Range<String.Index>?,
        turnID: UUID? = nil,
        turnIndex: Int? = nil,
        conversationTitle: String? = nil,
        isOnDiskOnly: Bool = false
    ) {
        self.id = id
        self.snippet = snippet
        self.highlight = highlight
        self.turnID = turnID
        self.turnIndex = turnIndex
        self.conversationTitle = conversationTitle
        self.isOnDiskOnly = isOnDiskOnly
    }
}

/// 混合全文搜索索引:
/// 1. 内存倒排索引覆盖已加载到内存的活跃会话(毫秒级同步响应、保持侧栏顺序);
/// 2. 持久化 `ConversationIndexDB`(SQLite FTS5 + CJK 二元分词)覆盖磁盘上第 101 ~ 10,000+ 条全部历史会话,
///    精准定位到具体 Turn 并在选中时由 `AppViewModel+HistoryPagination` 按需拉回。
@Observable
@MainActor
final class ConversationSearchIndex {
    /// 倒排索引:词条 -> 命中的会话 id 集合
    private var inverted: [String: Set<UUID>] = [:]
    /// 每个会话的可搜索全文(用于二次校验 + 提取片段)
    private var documents: [UUID: String] = [:]
    /// 每个会话的标题与各 Turn 文本(用于精准定位命中 Turn ID)
    private var turnSlices: [UUID: [(turnID: UUID, index: Int, text: String)]] = [:]
    private var titles: [UUID: String] = [:]
    /// 会话在输入数组里的顺序(通常已按 updatedAt 倒序),用于让搜索结果稳定且符合侧栏顺序。
    private var documentOrder: [UUID: Int] = [:]
    /// 可选的 SQLite FTS5 全量持久化索引。默认在生产环境连 `ConversationIndexDB.shared`,
    /// 在 XCTest 中默认 nil(除非单测显式注入临时库,避免污染/读到宿主 `~/.kown`)。
    private let indexDB: ConversationIndexDB?

    init(indexDB: ConversationIndexDB? = nil) {
        if let indexDB {
            self.indexDB = indexDB
        } else {
            self.indexDB = isRunningUnderXCTest ? nil : ConversationIndexDB.shared
        }
    }

    // MARK: - 构建 / 增量更新

    /// 全量重建内存索引(**后台线程算,主线程一次性替换**)。
    func rebuild(_ conversations: [Conversation]) async {
        let snapshot = conversations
        let built = await Task.detached(priority: .userInitiated) { [self] in
            self.buildIndex(snapshot)
        }.value
        inverted = built.inverted
        documents = built.documents
        turnSlices = built.turnSlices
        titles = built.titles
        documentOrder = built.order
    }

    /// 增量同步磁盘会话目录到 SQLite FTS5 索引(后台线程执行)。
    @discardableResult
    func syncDiskIndex(from dir: URL? = nil) async -> ConversationIndexDB.SyncStats? {
        guard let db = indexDB else { return nil }
        let targetDir = dir ?? ConversationStore.conversationsDirectory
        return await Task.detached(priority: .utility) {
            db.syncDirectory(targetDir)
        }.value
    }

    /// 纯函数版全量构建(可在后台线程跑):只用局部字典 + nonisolated 的 searchableText/tokenize,
    /// 不碰 self 的 @MainActor 状态。
    nonisolated private func buildIndex(
        _ conversations: [Conversation]
    ) -> (
        inverted: [String: Set<UUID>],
        documents: [UUID: String],
        turnSlices: [UUID: [(turnID: UUID, index: Int, text: String)]],
        titles: [UUID: String],
        order: [UUID: Int]
    ) {
        var inverted: [String: Set<UUID>] = [:]
        var documents: [UUID: String] = [:]
        var turnSlices: [UUID: [(turnID: UUID, index: Int, text: String)]] = [:]
        var titles: [UUID: String] = [:]
        var order: [UUID: Int] = [:]
        for (offset, conv) in conversations.enumerated() where conv.deletedAt == nil {
            let doc = searchableText(conv)
            documents[conv.id] = doc
            titles[conv.id] = conv.title
            turnSlices[conv.id] = conv.turns.enumerated().map { (idx, turn) in
                (turn.id, idx, ConversationIndexDB.turnSearchableText(turn))
            }
            order[conv.id] = offset
            for token in tokenize(doc) {
                inverted[token, default: []].insert(conv.id)
            }
        }
        return (inverted, documents, turnSlices, titles, order)
    }

    /// 增量更新单个会话(新增或覆盖)
    func update(_ conversation: Conversation) {
        remove(conversation.id)
        guard conversation.deletedAt == nil else {
            indexDB?.delete(conversationID: conversation.id)
            return
        }
        let frontOrder = (documentOrder.values.min() ?? 0) - 1
        index(conversation, order: frontOrder)
        indexDB?.upsert(conversation: conversation)
    }

    /// 从索引中移除某个会话
    func remove(_ id: UUID) {
        guard let oldDoc = documents.removeValue(forKey: id) else { return }
        documentOrder.removeValue(forKey: id)
        turnSlices.removeValue(forKey: id)
        titles.removeValue(forKey: id)
        for token in tokenize(oldDoc) {
            inverted[token]?.remove(id)
            if inverted[token]?.isEmpty == true {
                inverted.removeValue(forKey: token)
            }
        }
    }

    // MARK: - 搜索(内存 + SQLite FTS5 全量混合)

    /// 搜索关键词,返回命中的会话(含高亮片段与具体 Turn 定位)。
    /// 多个空格分隔的词按 AND 关系匹配;同时覆盖已加载会话与磁盘 SQLite FTS5 全量历史会话。
    func search(_ query: String) -> [ConversationSearchHit] {
        searchAll(query: query, limit: 100)
    }

    /// 带上限的全量混合搜索(内存已加载优先按原顺序返回,未加载的旧会话由 SQLite FTS5 毫秒补齐)。
    func searchAll(query: String, limit: Int = 100) -> [ConversationSearchHit] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, limit > 0 else { return [] }

        let terms = userTerms(trimmed)
        guard !terms.isEmpty else { return [] }

        // 1) 内存倒排检索(已加载会话,保留既有侧栏顺序与确定性)
        var memoryHits: [ConversationSearchHit] = []
        var matchedIDs = Set<UUID>()

        var candidates: Set<UUID>?
        for term in terms {
            let ids = candidateIDs(for: term)
            if candidates == nil {
                candidates = ids
            } else {
                candidates?.formIntersection(ids)
            }
            if candidates?.isEmpty == true { break }
        }

        if let ids = candidates, !ids.isEmpty {
            for id in ids {
                guard let doc = documents[id] else { continue }
                guard let firstTerm = terms.first(where: { doc.range(of: $0, options: .caseInsensitive) != nil }) else {
                    continue
                }
                let allPresent = terms.allSatisfy { doc.range(of: $0, options: .caseInsensitive) != nil }
                guard allPresent else { continue }

                let matchedTurn = findMatchingTurn(convID: id, terms: terms, firstTerm: firstTerm)
                let snippetSource = matchedTurn?.text ?? doc
                let hit = makeHit(
                    id: id,
                    doc: snippetSource,
                    term: firstTerm,
                    turnID: matchedTurn?.turnID,
                    turnIndex: matchedTurn?.index,
                    conversationTitle: titles[id],
                    isOnDiskOnly: false
                )
                memoryHits.append(hit)
                matchedIDs.insert(id)
            }
            memoryHits.sort { lhs, rhs in
                let left = documentOrder[lhs.id] ?? Int.max
                let right = documentOrder[rhs.id] ?? Int.max
                if left != right { return left < right }
                return lhs.id.uuidString < rhs.id.uuidString
            }
        }

        // 2) SQLite FTS5 全量检索(打破 100 条内存上限,覆盖第 101 ~ 10,000+ 条磁盘历史)
        guard let db = indexDB else {
            return Array(memoryHits.prefix(limit))
        }

        let ftsHits = db.search(query: trimmed, limit: limit)
        var diskOnlyHits: [ConversationSearchHit] = []
        for fts in ftsHits {
            if matchedIDs.contains(fts.conversationID) { continue }
            // 若该会话已在内存 documents 中但内存未命中(如刚被删或更新未刷盘),以内存为准避免假命中
            if documents[fts.conversationID] != nil { continue }
            let firstTerm = terms.first(where: {
                (fts.rawText.range(of: $0, options: .caseInsensitive) != nil)
                || (fts.title.range(of: $0, options: .caseInsensitive) != nil)
            }) ?? terms[0]
            let sourceText = fts.rawText.isEmpty ? fts.title : fts.rawText
            let hit = makeHit(
                id: fts.conversationID,
                doc: sourceText,
                term: firstTerm,
                turnID: fts.turnID,
                turnIndex: fts.turnIndex,
                conversationTitle: fts.title,
                isOnDiskOnly: true
            )
            diskOnlyHits.append(hit)
            matchedIDs.insert(fts.conversationID)
        }

        return Array((memoryHits + diskOnlyHits).prefix(limit))
    }

    // MARK: - 内部:索引构建与 Turn 定位

    /// 取会话的可搜索全文:标题 + 每个 Turn 的 prompt / 各 response / chair 综合 / summary 汇总
    /// + 辩论各轮发言 + 各家思考过程,确保全局搜索能覆盖所有模式的内容。
    nonisolated private func searchableText(_ conv: Conversation) -> String {
        var parts: [String] = [conv.title]
        for turn in conv.turns {
            parts.append(ConversationIndexDB.turnSearchableText(turn))
        }
        return parts.joined(separator: "\n")
    }

    private func index(_ conv: Conversation, order: Int? = nil) {
        let doc = searchableText(conv)
        documents[conv.id] = doc
        titles[conv.id] = conv.title
        turnSlices[conv.id] = conv.turns.enumerated().map { (idx, turn) in
            (turn.id, idx, ConversationIndexDB.turnSearchableText(turn))
        }
        if let order {
            documentOrder[conv.id] = order
        } else if documentOrder[conv.id] == nil {
            documentOrder[conv.id] = documentOrder.count
        }
        for token in tokenize(doc) {
            inverted[token, default: []].insert(conv.id)
        }
    }

    private func findMatchingTurn(
        convID: UUID,
        terms: [String],
        firstTerm: String
    ) -> (turnID: UUID, index: Int, text: String)? {
        guard let slices = turnSlices[convID], !slices.isEmpty else { return nil }
        // 优先找包含所有查询词的 Turn
        if let exact = slices.first(where: { slice in
            terms.allSatisfy { slice.text.range(of: $0, options: .caseInsensitive) != nil }
        }) {
            return exact
        }
        // 其次找包含首个查询词的 Turn
        return slices.first { $0.text.range(of: firstTerm, options: .caseInsensitive) != nil }
    }

    // MARK: - 内部:分词

    /// 把文本切成索引词条:连续 CJK 字符取 bigram(单字也保留),英文/数字按词。
    nonisolated private func tokenize(_ text: String) -> Set<String> {
        var tokens: Set<String> = []
        var asciiBuffer = ""
        var cjkBuffer: [Character] = []

        func flushASCII() {
            if !asciiBuffer.isEmpty {
                tokens.insert(asciiBuffer.lowercased())
                asciiBuffer.removeAll(keepingCapacity: true)
            }
        }
        func flushCJK() {
            guard !cjkBuffer.isEmpty else { return }
            if cjkBuffer.count == 1 {
                tokens.insert(String(cjkBuffer[0]))
            } else {
                for i in 0..<(cjkBuffer.count - 1) {
                    tokens.insert(String(cjkBuffer[i...(i + 1)]))
                }
            }
            cjkBuffer.removeAll(keepingCapacity: true)
        }

        for ch in text {
            if ch.isCJK {
                flushASCII()
                cjkBuffer.append(ch)
            } else if ch.isLetter || ch.isNumber {
                flushCJK()
                asciiBuffer.append(ch)
            } else {
                flushASCII()
                flushCJK()
            }
        }
        flushASCII()
        flushCJK()
        return tokens
    }

    /// 把用户查询拆成「词」:中文连续段整段保留(逐字符校验交给原文 contains),英文单词独立。
    private func userTerms(_ query: String) -> [String] {
        ConversationIndexDB.extractQueryTerms(query)
    }

    /// 取单个查询词对应的候选会话集合(用倒排做初筛)。
    private func candidateIDs(for term: String) -> Set<UUID> {
        let tokens = tokenize(term)
        guard !tokens.isEmpty else { return [] }
        var result: Set<UUID>?
        for token in tokens {
            let ids = inverted[token] ?? []
            if result == nil { result = ids } else { result?.formIntersection(ids) }
            if result?.isEmpty == true { return [] }
        }
        return result ?? []
    }

    // MARK: - 内部:片段提取

    /// 取出 term 在 doc 中首次出现位置的上下文片段并标注高亮范围。
    private func makeHit(
        id: UUID,
        doc: String,
        term: String,
        turnID: UUID? = nil,
        turnIndex: Int? = nil,
        conversationTitle: String? = nil,
        isOnDiskOnly: Bool = false
    ) -> ConversationSearchHit {
        guard let matchRange = doc.range(of: term, options: .caseInsensitive) else {
            return ConversationSearchHit(
                id: id,
                snippet: shorten(doc),
                highlight: nil,
                turnID: turnID,
                turnIndex: turnIndex,
                conversationTitle: conversationTitle,
                isOnDiskOnly: isOnDiskOnly
            )
        }

        let contextRadius = 24
        var lower = matchRange.lowerBound
        var upper = matchRange.upperBound
        var leftCount = 0
        while lower > doc.startIndex, leftCount < contextRadius {
            lower = doc.index(before: lower)
            leftCount += 1
        }
        var rightCount = 0
        while upper < doc.endIndex, rightCount < contextRadius {
            upper = doc.index(after: upper)
            rightCount += 1
        }

        var snippet = String(doc[lower..<upper])
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        let needLeadingEllipsis = lower > doc.startIndex
        let needTrailingEllipsis = upper < doc.endIndex
        if needLeadingEllipsis { snippet = "…" + snippet }
        if needTrailingEllipsis { snippet = snippet + "…" }

        let highlight = snippet.range(of: term, options: .caseInsensitive)
        return ConversationSearchHit(
            id: id,
            snippet: snippet,
            highlight: highlight,
            turnID: turnID,
            turnIndex: turnIndex,
            conversationTitle: conversationTitle,
            isOnDiskOnly: isOnDiskOnly
        )
    }

    /// 没有匹配位置时的兜底:截断开头一段。
    private func shorten(_ text: String, limit: Int = 60) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespaces)
        if flat.count <= limit { return flat }
        return String(flat.prefix(limit)) + "…"
    }
}

// MARK: - 跨对话语义召回(发送时注入)

/// 发送时在后台路径用:从历史会话里捞与当前问题相关的片段,拼成一段可注入 system prompt 的上下文。
///
/// 全 `nonisolated` 纯函数,**不碰** `@MainActor` 的 `ConversationSearchIndex`——
/// 同时融合内存 `corpus` 快照与持久化 SQLite FTS5 `ConversationIndexDB`,让第 101 ~ 10,000+ 条
/// 磁盘历史会话也能被精准召回。
enum ConversationRecall {
    /// 返回「相关历史对话」上下文块;无命中返回 nil。
    /// - excluding: 当前会话 id(避免把正在聊的会话召回给自己)。
    /// - indexDB: 可选 SQLite FTS5 库(生产环境默认走 `ConversationIndexDB.shared`;测试可显式传入临时库)。
    nonisolated static func recallBlock(
        corpus: [Conversation],
        query: String,
        excluding: UUID?,
        topK: Int = 3,
        indexDB: ConversationIndexDB? = nil
    ) -> String? {
        let terms = queryTerms(query)
        guard !terms.isEmpty, topK > 0 else { return nil }
        // 至少覆盖一半查询词(向上取整),降低单字误召回噪声。
        let need = max(1, (terms.count + 1) / 2)

        struct Scored {
            let id: UUID
            let title: String
            let snippet: String
            let score: Double
        }

        var scoredByID: [UUID: Scored] = [:]

        // 1) 内存语料打分
        for conv in corpus where conv.deletedAt == nil && conv.id != excluding {
            let doc = searchableText(conv)
            guard !doc.isEmpty else { continue }
            var matched = 0
            var firstTerm: String?
            for t in terms where doc.range(of: t, options: .caseInsensitive) != nil {
                matched += 1
                if firstTerm == nil { firstTerm = t }
            }
            guard matched >= need, let ft = firstTerm else { continue }
            let title = conv.title.trimmingCharacters(in: .whitespaces)
            scoredByID[conv.id] = Scored(
                id: conv.id,
                title: title.isEmpty ? "未命名会话" : title,
                snippet: snippet(doc, around: ft),
                score: Double(matched) * 100.0
            )
        }

        // 2) SQLite FTS5 全量历史召回(覆盖超过 100 条上限的磁盘会话)
        let db = indexDB ?? (isRunningUnderXCTest ? nil : ConversationIndexDB.shared)
        if let db {
            let ftsHits = db.recallSearch(query: query, excluding: excluding, topK: topK * 2)
            for hit in ftsHits {
                guard scoredByID[hit.conversationID] == nil else { continue }
                let doc = hit.rawText.isEmpty ? hit.title : hit.rawText
                let firstTerm = terms.first(where: { doc.range(of: $0, options: .caseInsensitive) != nil }) ?? terms[0]
                let title = hit.title.trimmingCharacters(in: .whitespaces)
                scoredByID[hit.conversationID] = Scored(
                    id: hit.conversationID,
                    title: title.isEmpty ? "未命名会话" : title,
                    snippet: snippet(doc, around: firstTerm),
                    score: hit.score
                )
            }
        }

        guard !scoredByID.isEmpty else { return nil }
        let top = scoredByID.values.sorted { $0.score > $1.score }.prefix(topK)
        let lines = top.map { "• 《\($0.title)》:\($0.snippet)" }
        return "[相关历史对话 — 来自你过去的会话,可参考但不必引用]\n" + lines.joined(separator: "\n")
    }

    /// 可搜索全文:标题 + 每轮 prompt / 各家 response / chair 综合。够覆盖召回用。
    nonisolated private static func searchableText(_ conv: Conversation) -> String {
        var parts: [String] = [conv.title]
        for turn in conv.turns {
            parts.append(turn.prompt)
            parts.append(contentsOf: turn.responses.values)
            if let chair = turn.chairSummary { parts.append(chair) }
        }
        return parts.joined(separator: "\n")
    }

    /// 把查询拆成词:中文连续段整段、英文/数字按词。
    nonisolated private static func queryTerms(_ query: String) -> [String] {
        ConversationIndexDB.extractRecallTerms(query)
    }

    /// 取 term 在 doc 首次出现位置前后的一小段上下文(换行压成空格)。
    nonisolated private static func snippet(_ doc: String, around term: String, radius: Int = 28) -> String {
        guard let r = doc.range(of: term, options: .caseInsensitive) else {
            return String(doc.prefix(60)).replacingOccurrences(of: "\n", with: " ")
        }
        var lo = r.lowerBound, hi = r.upperBound
        var l = 0
        while lo > doc.startIndex, l < radius { lo = doc.index(before: lo); l += 1 }
        var rr = 0
        while hi < doc.endIndex, rr < radius { hi = doc.index(after: hi); rr += 1 }
        var s = String(doc[lo..<hi]).replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespaces)
        if lo > doc.startIndex { s = "…" + s }
        if hi < doc.endIndex { s += "…" }
        return s
    }
}

// MARK: - 字符判定

private extension Character {
    /// 是否为 CJK 表意文字(中文/日文汉字范围,够用)
    var isCJK: Bool {
        ConversationIndexDB.isCJKCharacter(self)
    }
}
