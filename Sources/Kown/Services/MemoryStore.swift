import Foundation
import NaturalLanguage
import Observation

/// 长期记忆分类(用于演化时间轴与卡片徽标展示)。
enum MemoryCategory: String, Codable, CaseIterable, Hashable, Sendable {
    case preference
    case fact
    case decision
    case project
    case general

    var displayName: String {
        switch self {
        case .preference: return "偏好"
        case .fact:       return "事实"
        case .decision:   return "决定"
        case .project:    return "项目"
        case .general:    return "通用"
        }
    }

    var icon: String {
        switch self {
        case .preference: return "slider.horizontal.3"
        case .fact:       return "person.text.rectangle"
        case .decision:   return "checkmark.seal"
        case .project:    return "folder.badge.gearshape"
        case .general:    return "brain"
        }
    }

    nonisolated static func parse(_ raw: String) -> MemoryCategory {
        let norm = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch norm {
        case "preference", "pref", "偏好", "习惯": return .preference
        case "fact", "事实", "背景", "身份":        return .fact
        case "decision", "决定", "约定", "规范":    return .decision
        case "project", "项目", "工程", "技术栈":   return .project
        default:                                   return .general
        }
    }
}

/// 一条「跨会话长期记忆」= 从某个会话里抽取出的、值得长期保留的事实 / 偏好 / 决定。
///
/// 支持:
/// - 来源会话可溯源(`sourceConversationID`,点击一键跳回并自动从磁盘拉回);
/// - 分类(`category`)与实体标签(`entities`),供按实体聚合「演化时间轴」与知识图谱实体枢纽;
/// - 版本冲突演化链(`supersedesID` / `supersededAt` / `supersededByID`):新事实自动取代旧事实,
///   旧版本保留在时间轴中可追溯但不再注入上下文污染回答。
struct MemoryItem: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 一句话事实 / 偏好(中文),给模型看的原文。
    var text: String
    var createdAt: Date
    /// 抽取自哪个会话(可空 — 手动添加 / 旧数据没有来源)。
    var sourceConversationID: UUID?
    /// 轻量标签。
    var tags: [String]
    /// 归属的 Persona(nil = 全局记忆)。
    var personaID: UUID?
    /// 置顶:回灌时优先注入(与查询相关性无关),且溢出淘汰永不删除。
    var pinned: Bool
    /// 记忆类别(偏好 / 事实 / 决定 / 项目 / 通用)。旧存档解码默认 `.general`。
    var category: MemoryCategory
    /// 关联实体列表(如 ["Kown", "Swift", "居住地"]),用于实体演化时间轴与知识图谱实体枢纽。
    var entities: [String]
    /// 本条新记忆所取代的旧记忆 ID(形成向后可追溯的版本演化链)。
    var supersedesID: UUID?
    /// 若非 nil,表示本条旧记忆已被更新的事实取代(标记为历史版本,不参与活跃注入)。
    var supersededAt: Date?
    /// 取代本条记忆的新版本 ID(便于双向追溯演化链)。
    var supersededByID: UUID?

    var isSuperseded: Bool { supersededAt != nil }
    var isActive: Bool { supersededAt == nil }

    init(
        id: UUID = UUID(),
        text: String,
        createdAt: Date = Date(),
        sourceConversationID: UUID? = nil,
        tags: [String] = [],
        personaID: UUID? = nil,
        pinned: Bool = false,
        category: MemoryCategory = .general,
        entities: [String] = [],
        supersedesID: UUID? = nil,
        supersededAt: Date? = nil,
        supersededByID: UUID? = nil
    ) {
        self.id = id
        self.text = text
        self.createdAt = createdAt
        self.sourceConversationID = sourceConversationID
        self.tags = tags
        self.personaID = personaID
        self.pinned = pinned
        self.category = category
        self.entities = entities
        self.supersedesID = supersedesID
        self.supersededAt = supersededAt
        self.supersededByID = supersededByID
    }

    // 兼容旧 JSON(缺新字段时容错,避免整份解码失败)
    enum CodingKeys: String, CodingKey {
        case id, text, createdAt, sourceConversationID, tags, personaID, pinned
        case category, entities, supersedesID, supersededAt, supersededByID
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.text = try c.decode(String.self, forKey: .text)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.sourceConversationID = try c.decodeIfPresent(UUID.self, forKey: .sourceConversationID)
        self.tags = try c.decodeIfPresent([String].self, forKey: .tags) ?? []
        self.personaID = try c.decodeIfPresent(UUID.self, forKey: .personaID)
        self.pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        self.category = try c.decodeIfPresent(MemoryCategory.self, forKey: .category) ?? .general
        self.entities = try c.decodeIfPresent([String].self, forKey: .entities) ?? []
        self.supersedesID = try c.decodeIfPresent(UUID.self, forKey: .supersedesID)
        self.supersededAt = try c.decodeIfPresent(Date.self, forKey: .supersededAt)
        self.supersededByID = try c.decodeIfPresent(UUID.self, forKey: .supersededByID)
    }
}

/// 跨会话长期记忆库。单例,设置页与发送编排共享(同 `UsageStore.shared` 模式)。
///
/// 持久化:`syncedDataDir/memories.json`(随 iCloud 同步),atomic 写入。
/// 件数上限 `maxItems = 2500`,超出时优先淘汰最旧的历史版本,再淘汰最旧的未置顶条目(置顶永不淘汰)。
@Observable
@MainActor
final class MemoryStore {
    static let shared = MemoryStore()

    /// 抽取器产出的结构化记忆提案(可携带类别、实体、以及要取代的旧记忆 ID)。
    struct MemoryUpdateProposal: Sendable, Equatable {
        let text: String
        let category: MemoryCategory
        let entities: [String]
        let supersedesID: UUID?

        init(
            text: String,
            category: MemoryCategory = .general,
            entities: [String] = [],
            supersedesID: UUID? = nil
        ) {
            self.text = text
            self.category = category
            self.entities = entities
            self.supersedesID = supersedesID
        }
    }

    /// 按实体聚合的记忆演化时间轴分组(最新在前,同时展示活跃与已被取代的历史版本)。
    struct EntityTimelineGroup: Identifiable, Sendable, Equatable {
        var id: String { entity.lowercased() }
        let entity: String
        let items: [MemoryItem]

        var activeCount: Int { items.filter(\.isActive).count }
        var supersededCount: Int { items.filter(\.isSuperseded).count }
        var hasEvolution: Bool { supersededCount > 0 || items.contains(where: { $0.supersedesID != nil }) }
        var latestDate: Date { items.map(\.createdAt).max() ?? .distantPast }
    }

    /// 最新在前(`items[0]` 是最近添加 / 抽取的)。
    private(set) var items: [MemoryItem]

    /// 件数上限从 200 提升至 2500 — 支撑长期重度使用与版本演化历史留存。
    nonisolated static let maxItems = 2500

    private var url: URL { Platform.syncedDataDir.appendingPathComponent("memories.json") }

    private init() {
        self.items = Self.load()
    }

    private static func load() -> [MemoryItem] {
        let url = Platform.syncedDataDir.appendingPathComponent("memories.json")
        guard let data = try? Data(contentsOf: url),
              let list = try? JSONDecoder().decode([MemoryItem].self, from: data) else {
            return []
        }
        return list
    }

    func reload() {
        items = Self.load()
    }

    private func persist() {
        guard let data = try? JSONEncoder().encode(items) else { return }
        try? data.write(to: url, options: .atomic)
    }

    private func norm(_ s: String) -> String {
        s.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 全部活跃(未被取代)记忆。
    var activeItems: [MemoryItem] {
        items.filter(\.isActive)
    }

    /// 全部已被新事实取代的历史版本记忆。
    var supersededItems: [MemoryItem] {
        items.filter(\.isSuperseded)
    }

    /// 是否已存在语义等价的活跃记忆(按正文 normalize 后判重)。
    func contains(_ text: String) -> Bool {
        let t = norm(text)
        guard !t.isEmpty else { return false }
        return items.contains { $0.isActive && norm($0.text) == t }
    }

    /// 写入前判重:在「全局 + 目标 Persona」作用域内的活跃记忆中做归一化包含 / 高相似检查。
    func hasNearDuplicate(_ text: String, personaID: UUID?) -> Bool {
        let scope = items.lazy
            .filter { $0.isActive && ($0.personaID == nil || $0.personaID == personaID) }
            .map(\.text)
        return Self.containsNearDuplicate(text, in: Array(scope))
    }

    /// 追加一条记忆(支持类别、实体以及取代旧记忆 ID)。空文本 / 近重复直接忽略,返回是否真正写入。
    @discardableResult
    func add(
        text: String,
        sourceConversationID: UUID? = nil,
        tags: [String] = [],
        personaID: UUID? = nil,
        pinned: Bool = false,
        category: MemoryCategory? = nil,
        entities: [String] = [],
        supersedesID: UUID? = nil
    ) -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let resolvedCategory = category ?? Self.inferCategory(from: trimmed)
        let resolvedEntities = entities.isEmpty
            ? Self.inferEntities(from: trimmed, tags: tags)
            : Self.normalizeEntities(entities)

        let proposal = MemoryUpdateProposal(
            text: trimmed,
            category: resolvedCategory,
            entities: resolvedEntities,
            supersedesID: supersedesID
        )
        let result = Self.applyUpdateProposal(
            proposal,
            to: items,
            sourceConversationID: sourceConversationID,
            tags: tags,
            personaID: personaID,
            pinned: pinned
        )
        guard result.inserted != nil else { return false }
        items = Self.trimmedToCap(result.items, cap: Self.maxItems)
        persist()
        return true
    }

    /// 批量应用结构化提案(来自 `MemoryExtractor`,支持自动标记冲突旧记忆为 `superseded`)。
    @discardableResult
    func applyProposals(
        _ proposals: [MemoryUpdateProposal],
        sourceConversationID: UUID? = nil,
        personaID: UUID? = nil
    ) -> Int {
        var added = 0
        var working = items
        for proposal in proposals {
            let result = Self.applyUpdateProposal(
                proposal,
                to: working,
                sourceConversationID: sourceConversationID,
                personaID: personaID
            )
            if result.inserted != nil {
                working = result.items
                added += 1
            }
        }
        if added > 0 {
            items = Self.trimmedToCap(working, cap: Self.maxItems)
            persist()
        }
        return added
    }

    /// 批量追加纯文本记忆(兼容旧调用方),自动推断类别与实体。
    @discardableResult
    func addMany(_ texts: [String], sourceConversationID: UUID? = nil, personaID: UUID? = nil) -> Int {
        let proposals = texts.compactMap { raw -> MemoryUpdateProposal? in
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            return MemoryUpdateProposal(
                text: trimmed,
                category: Self.inferCategory(from: trimmed),
                entities: Self.inferEntities(from: trimmed)
            )
        }
        return applyProposals(proposals, sourceConversationID: sourceConversationID, personaID: personaID)
    }

    /// 纯函数版单条提案应用(供单测验证冲突演化链与置顶继承,不碰磁盘)。
    nonisolated static func applyUpdateProposal(
        _ proposal: MemoryUpdateProposal,
        to currentItems: [MemoryItem],
        sourceConversationID: UUID? = nil,
        tags: [String] = [],
        personaID: UUID? = nil,
        pinned: Bool = false,
        now: Date = Date()
    ) -> (items: [MemoryItem], inserted: MemoryItem?) {
        let trimmed = proposal.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return (currentItems, nil) }

        var working = currentItems
        let activeScope = working
            .filter { $0.isActive && ($0.personaID == nil || $0.personaID == personaID) }

        // 如果是更新/取代已有旧记忆,允许新文本与被取代旧记忆高度相似(如「住在上海」->「住在北京」),
        // 但仍拦下与其余活跃记忆的近重复(或与旧记忆完全一字不差的无意义更新)。
        if let oldID = proposal.supersedesID,
           let oldIdx = working.firstIndex(where: { $0.id == oldID && $0.isActive }) {
            let oldItem = working[oldIdx]
            if normalizeForDedup(oldItem.text) == normalizeForDedup(trimmed) {
                return (currentItems, nil)
            }
            let otherActive = activeScope.filter { $0.id != oldID }.map(\.text)
            if containsNearDuplicate(trimmed, in: otherActive) {
                return (currentItems, nil)
            }

            let mergedEntities = normalizeEntities(
                (proposal.entities.isEmpty ? inferEntities(from: trimmed, tags: tags) : proposal.entities)
                + oldItem.entities
            )
            let inheritPinned = pinned || oldItem.pinned
            let newItem = MemoryItem(
                text: trimmed,
                createdAt: now,
                sourceConversationID: sourceConversationID,
                tags: tags,
                personaID: personaID ?? oldItem.personaID,
                pinned: inheritPinned,
                category: proposal.category == .general ? oldItem.category : proposal.category,
                entities: mergedEntities,
                supersedesID: oldItem.id
            )
            working[oldIdx].supersededAt = now
            working[oldIdx].supersededByID = newItem.id
            // 置顶权迁移到最新版本,防止旧版本继续占置顶注入名额
            working[oldIdx].pinned = false
            working.insert(newItem, at: 0)
            return (working, newItem)
        }

        // 普通新增:在同作用域活跃记忆中判近重复
        if containsNearDuplicate(trimmed, in: activeScope.map(\.text)) {
            return (currentItems, nil)
        }

        let resolvedEntities = proposal.entities.isEmpty
            ? inferEntities(from: trimmed, tags: tags)
            : normalizeEntities(proposal.entities)
        let resolvedCategory = proposal.category == .general
            ? inferCategory(from: trimmed)
            : proposal.category

        let newItem = MemoryItem(
            text: trimmed,
            createdAt: now,
            sourceConversationID: sourceConversationID,
            tags: tags,
            personaID: personaID,
            pinned: pinned,
            category: resolvedCategory,
            entities: resolvedEntities
        )
        working.insert(newItem, at: 0)
        return (working, newItem)
    }

    func remove(_ id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func clear() {
        items.removeAll()
        persist()
    }

    /// 置顶 / 取消置顶。
    func setPinned(_ id: UUID, _ pinned: Bool) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].pinned = pinned
        persist()
    }

    /// 恢复一条已被标记为历史版本的记忆为活跃态。
    func restoreSuperseded(_ id: UUID) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].supersededAt = nil
        items[idx].supersededByID = nil
        persist()
    }

    /// 编辑正文(管理 UI 用)。空文本忽略。
    func updateText(_ id: UUID, text: String) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].text = t
        if items[idx].entities.isEmpty {
            items[idx].entities = Self.inferEntities(from: t, tags: items[idx].tags)
        }
        persist()
    }

    /// 编辑记忆分类与实体标签。
    func updateMetadata(_ id: UUID, category: MemoryCategory, entities: [String]) {
        guard let idx = items.firstIndex(where: { $0.id == id }) else { return }
        items[idx].category = category
        items[idx].entities = Self.normalizeEntities(entities)
        persist()
    }

    /// 超出上限时优先淘汰最旧历史版本,再淘汰最旧未置顶活跃条目(置顶永不淘汰)。
    private func trimToCap() {
        items = Self.trimmedToCap(items, cap: Self.maxItems)
    }

    // MARK: - 实体演化时间轴与版本链

    /// 按实体聚合全部记忆(含活跃与历史版本),优先展示存在演化历史或条目更多的实体。
    func entityTimelines() -> [EntityTimelineGroup] {
        Self.entityTimelines(from: items)
    }

    nonisolated static func entityTimelines(from items: [MemoryItem]) -> [EntityTimelineGroup] {
        var displayByKey: [String: String] = [:]
        var bucket: [String: [MemoryItem]] = [:]

        for item in items {
            let ents = item.entities.isEmpty ? inferEntities(from: item.text, tags: item.tags) : item.entities
            let effective = ents.isEmpty ? [item.category.displayName] : ents
            var usedKeys = Set<String>()
            for raw in effective {
                let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !clean.isEmpty else { continue }
                let key = clean.lowercased()
                guard usedKeys.insert(key).inserted else { continue }
                if displayByKey[key] == nil { displayByKey[key] = clean }
                bucket[key, default: []].append(item)
            }
        }

        return bucket.map { key, list in
            let ordered = list.sorted { a, b in
                if a.isActive != b.isActive { return a.isActive }
                return a.createdAt > b.createdAt
            }
            return EntityTimelineGroup(entity: displayByKey[key] ?? key, items: ordered)
        }.sorted { lhs, rhs in
            if lhs.hasEvolution != rhs.hasEvolution { return lhs.hasEvolution }
            if lhs.items.count != rhs.items.count { return lhs.items.count > rhs.items.count }
            return lhs.latestDate > rhs.latestDate
        }
    }

    /// 追溯指定记忆的完整版本演化链(从最新版本到最早版本)。
    nonisolated static func versionChain(for id: UUID, in items: [MemoryItem]) -> [MemoryItem] {
        let byID = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        guard var head = byID[id] else { return [] }

        var visited = Set<UUID>([head.id])
        // 先走到最新版本
        while let newerID = head.supersededByID,
              !visited.contains(newerID),
              let newer = byID[newerID] {
            visited.insert(newerID)
            head = newer
        }

        // 再沿着 supersedesID 往历史版本回溯
        var chain: [MemoryItem] = [head]
        var chainVisited = Set<UUID>([head.id])
        var cursor = head
        while let olderID = cursor.supersedesID,
              !chainVisited.contains(olderID),
              let older = byID[olderID] {
            chainVisited.insert(olderID)
            chain.append(older)
            cursor = older
        }
        return chain
    }

    // MARK: - 归属查询(分组管理 / 发送回灌)

    /// 某一归属组的记忆(personaID == nil → 全局组)。管理 UI 分组用。
    func items(ownedBy personaID: UUID?) -> [MemoryItem] {
        items.filter { $0.personaID == personaID }
    }

    /// 发送回灌候选:全局活跃记忆 + 指定 Persona 的专属活跃记忆(已取代的历史版本不参与注入)。
    func injectableItems(personaID: UUID?) -> [MemoryItem] {
        Self.filterInjectable(items: items, personaID: personaID)
    }

    /// `nonisolated` 纯函数:从快照里筛出「全局 + 指定 Persona」的可注入活跃条目(排除 `superseded`),保持原有顺序。
    nonisolated static func filterInjectable(items: [MemoryItem], personaID: UUID?) -> [MemoryItem] {
        items.filter { item in
            guard item.isActive else { return false }
            guard let owner = item.personaID else { return true }   // 全局记忆人人可用
            return personaID != nil && owner == personaID           // Persona 记忆只给自己的会话
        }
    }

    // MARK: - 混合相关性检索(BM25 + 句向量语义 RRF 融合)

    /// 给定本轮 prompt,选出最相关的 top-K 条活跃记忆(BM25 + 句向量语义混合检索)。
    func relevantMemories(for query: String, topK: Int = 5) -> [MemoryItem] {
        Self.selectForInjection(items: items, query: query, topK: topK)
    }

    /// 把相关记忆拼成注入用的上下文块(中文标注),无相关记忆时返回 nil。
    func injectionBlock(for query: String, topK: Int = 5) -> String? {
        Self.relevanceBlock(items: items, query: query, topK: topK)
    }

    /// 句向量语义召回最低余弦门槛:防止无关键词重叠且语义无关的噪声条目混入上下文。
    nonisolated static let semanticMinCosine: Float = 0.58

    /// `nonisolated` 纯函数:在给定 items 快照上选出本轮要注入的活跃记忆。
    /// 规则:
    /// 1) 已被取代的历史版本(`isSuperseded`)绝不注入,杜绝新旧事实冲突污染上下文;
    /// 2) **置顶永远优先注入**(与查询相关性无关);
    /// 3) 余下名额给未置顶活跃条目,采用 **BM25 + Apple NLEmbedding 句向量语义混合检索(RRF 融合)**,
    ///    既有关键词精确命中,又能召回同义改写/跨表述相关记忆,且保持「宁缺毋滥」门槛。
    nonisolated static func selectForInjection(
        items: [MemoryItem],
        query: String,
        topK: Int = 5,
        semanticScorer: (@Sendable (_ query: String, _ candidates: [MemoryItem]) -> [(Int, Float)])? = nil
    ) -> [MemoryItem] {
        guard !items.isEmpty, topK > 0 else { return [] }
        let active = items.filter(\.isActive)
        guard !active.isEmpty else { return [] }

        var selected: [MemoryItem] = []
        var seenNorm = Set<String>()
        func push(_ item: MemoryItem) -> Bool {
            let n = normalizeForDedup(item.text)
            guard !n.isEmpty, seenNorm.insert(n).inserted else { return false }
            selected.append(item)
            return true
        }

        // 1) 置顶优先(active 最新在前,置顶多于 topK 时取最近置顶的)。
        for item in active where item.pinned {
            if selected.count >= topK { break }
            _ = push(item)
        }

        // 2) 余下名额:BM25 + 句向量语义 RRF 混合检索。
        let slots = topK - selected.count
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        if slots > 0, !trimmedQuery.isEmpty {
            let unpinned = active.filter { !$0.pinned }
            if !unpinned.isEmpty {
                // 2a) BM25 排名(正文 + 实体共同参与索引)
                let queryTerms = LocalRAG.tokenize(trimmedQuery)
                var bmOrder: [Int] = []
                if !queryTerms.isEmpty {
                    let docs = unpinned.map { item -> [String] in
                        let combined = item.entities.isEmpty
                            ? item.text
                            : item.text + " " + item.entities.joined(separator: " ")
                        return LocalRAG.tokenize(combined)
                    }
                    let scores = LocalRAG.bm25Scores(query: queryTerms, docs: docs)
                    bmOrder = scores.enumerated()
                        .filter { $0.element > 0 }
                        .sorted { $0.element > $1.element }
                        .map(\.offset)
                }

                // 2b) 句向量语义排名(本地 NLEmbedding,带阈值过滤)
                let semPairs: [(Int, Float)]
                if let custom = semanticScorer {
                    semPairs = custom(trimmedQuery, unpinned)
                } else {
                    semPairs = MemorySemanticEngine.shared.rank(query: trimmedQuery, candidates: unpinned)
                }
                let vecOrder = semPairs
                    .filter { $0.1 >= semanticMinCosine }
                    .sorted { $0.1 > $1.1 }
                    .map(\.0)

                // 2c) RRF 融合
                let orderedIndices: [Int]
                if !bmOrder.isEmpty && !vecOrder.isEmpty {
                    let fused = LocalRAG.rrfFuse([bmOrder, vecOrder])
                    orderedIndices = fused.sorted { lhs, rhs in
                        if abs(lhs.value - rhs.value) > 0.000001 { return lhs.value > rhs.value }
                        return lhs.key < rhs.key
                    }.map(\.key)
                } else if !bmOrder.isEmpty {
                    orderedIndices = bmOrder
                } else {
                    orderedIndices = vecOrder
                }

                var taken = 0
                for idx in orderedIndices {
                    guard taken < slots else { break }
                    if unpinned.indices.contains(idx), push(unpinned[idx]) {
                        taken += 1
                    }
                }
            }
        }
        return selected
    }

    /// 异步版混合检索:优先复用 `RAGVectorCache.shared`(支持 Apple `NLContextualEmbedding` + `NLEmbedding` 回退)
    /// 与 BM25 做 RRF 融合。
    nonisolated static func selectForInjectionAsync(
        items: [MemoryItem],
        query: String,
        topK: Int = 5
    ) async -> [MemoryItem] {
        let activeUnpinned = items.filter { $0.isActive && !$0.pinned }
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !activeUnpinned.isEmpty, !trimmed.isEmpty else {
            return selectForInjection(items: items, query: query, topK: topK)
        }
        var semScores: [(Int, Float)] = []
        let cache = RAGVectorCache.shared
        if let (qv, tag) = await cache.queryVector(forQuery: trimmed) {
            for (i, item) in activeUnpinned.enumerated() {
                if let v = await cache.vector(forText: item.text, lang: tag), v.count == qv.count {
                    let sim = LocalRAG.dot(qv, v)
                    if sim >= semanticMinCosine {
                        semScores.append((i, sim))
                    }
                }
            }
            await cache.persistIfDirty()
        }
        let captured = semScores
        return selectForInjection(items: items, query: query, topK: topK) { _, _ in captured }
    }

    /// `nonisolated`:纯函数,发送时主线程先取一份 `items` 快照(O(1) COW),
    /// 在后台线程跑 BM25 + 句向量混合检索并拼出可注入块。
    nonisolated static func relevanceBlock(items: [MemoryItem], query: String, topK: Int = 5) -> String? {
        let hits = selectForInjection(items: items, query: query, topK: topK)
        guard !hits.isEmpty else { return nil }
        let lines = hits.map { "- \($0.text)" }
        return "[长期记忆 — 来自以往会话沉淀的事实 / 偏好,回答时可参考,但与本轮明显冲突时以本轮为准]\n"
            + lines.joined(separator: "\n")
    }

    // MARK: - 实体与分类推断(纯本地,零模型调用)

    /// 轻量启发式推断记忆类别(用于手动添加或模型未显式标注类别时)。
    nonisolated static func inferCategory(from text: String) -> MemoryCategory {
        let lower = text.lowercased()
        if ["偏好", "喜欢", "习惯", "风格", "希望", "讨厌", "不要", "尽量", "prefer", "like"].contains(where: { lower.contains($0) }) {
            return .preference
        }
        if ["决定", "约定", "采用", "改用", "切换", "定为", "升级到", "不再用", "decided", "migrated"].contains(where: { lower.contains($0) }) {
            return .decision
        }
        if ["项目", "仓库", "产品", "应用", "框架", "架构", "技术栈", "repo", "project", "app"].contains(where: { lower.contains($0) }) {
            return .project
        }
        return .fact
    }

    /// 轻量本地实体抽取:提取显式标签、书名号/引号词、英文专有技术词与高频主题实体。
    nonisolated static func inferEntities(from text: String, tags: [String] = []) -> [String] {
        var raw: [String] = tags

        // 1) 《...》 / 「...」 / 【...】 括起的显式实体
        if let quotedRegex = try? NSRegularExpression(pattern: "[《「【]([^》」】]{1,24})[》」】]", options: []) {
            for m in quotedRegex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let r = Range(m.range(at: 1), in: text) {
                    raw.append(String(text[r]))
                }
            }
        }

        // 2) 英文/混合专有标识(如 Swift, SQLite, PostgreSQL, Obsidian, iOS, macOS, Kown, React, Python)
        let stopEnglish: Set<String> = [
            "the", "and", "for", "with", "from", "that", "this", "user", "uses", "use",
            "are", "was", "were", "has", "have", "not", "but", "all", "can", "will",
            "into", "over", "now", "new", "old", "prefers", "prefer", "likes", "like"
        ]
        if let asciiRegex = try? NSRegularExpression(pattern: "\\b[A-Za-z][A-Za-z0-9_+.#-]{1,24}\\b", options: []) {
            for m in asciiRegex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
                if let r = Range(m.range, in: text) {
                    let token = String(text[r])
                    if !stopEnglish.contains(token.lowercased()) {
                        raw.append(token)
                    }
                }
            }
        }

        // 3) 常见中文主题维度映射(辅助实体归类)
        let topicKeywords: [(String, String)] = [
            ("居住", "居住地"), ("住在", "居住地"), ("定居", "居住地"), ("搬到", "居住地"), ("城市", "居住地"),
            ("时区", "时区"), ("数据库", "数据库"), ("编辑器", "编辑器"), ("编程语言", "编程语言"),
            ("语言", "语言偏好"), ("回答风格", "回答风格"), ("回复风格", "回答风格"), ("工作", "职业"), ("职业", "职业")
        ]
        for (kw, entity) in topicKeywords where text.contains(kw) {
            raw.append(entity)
        }

        return normalizeEntities(raw)
    }

    nonisolated static func normalizeEntities(_ entities: [String]) -> [String] {
        var out: [String] = []
        var seen = Set<String>()
        for raw in entities {
            var s = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.hasPrefix("#") { s.removeFirst() }
            s = s.trimmingCharacters(in: CharacterSet(charactersIn: "\"'"))
            guard !s.isEmpty, s.count <= 32 else { continue }
            if seen.insert(s.lowercased()).inserted {
                out.append(s)
                if out.count >= 6 { break }
            }
        }
        return out
    }

    // MARK: - 溢出淘汰(置顶保护 + 历史版本优先回收)

    /// `nonisolated` 纯函数:超出 cap 时先从尾部(最旧)淘汰历史版本(`isSuperseded`),
    /// 若仍超限再淘汰尾部未置顶活跃条目;置顶永不淘汰。
    nonisolated static func trimmedToCap(_ items: [MemoryItem], cap: Int) -> [MemoryItem] {
        guard items.count > cap else { return items }
        var result = items
        var overflow = result.count - cap

        // 第一轮:优先回收最旧的已被取代历史版本
        var idx = result.count - 1
        while overflow > 0, idx >= 0 {
            if result[idx].isSuperseded && !result[idx].pinned {
                result.remove(at: idx)
                overflow -= 1
            }
            idx -= 1
        }

        // 第二轮:回收最旧的未置顶活跃条目
        idx = result.count - 1
        while overflow > 0, idx >= 0 {
            if !result[idx].pinned {
                result.remove(at: idx)
                overflow -= 1
            }
            idx -= 1
        }
        return result
    }

    // MARK: - 去重(归一化 + 高相似;纯本地,无模型调用)

    /// 一键去重:对当前活跃记忆做归一化 / 高相似合并(不破坏历史演化链)。
    func deduplicate() async -> Int {
        let snapshot = items
        guard snapshot.count > 1 else { return 0 }
        let plan = await Task.detached(priority: .utility) {
            Self.dedupPlan(items: snapshot)
        }.value
        guard !plan.removeIDs.isEmpty else { return 0 }
        var removed = 0
        items.removeAll { item in
            guard plan.removeIDs.contains(item.id) else { return false }
            removed += 1
            return true
        }
        for idx in items.indices where plan.pinIDs.contains(items[idx].id) {
            items[idx].pinned = true
        }
        if removed > 0 { persist() }
        return removed
    }

    /// `nonisolated` 纯函数:算一份去重计划(只在同归属组的活跃记忆内合并,保留历史版本演化链)。
    nonisolated static func dedupPlan(items: [MemoryItem]) -> (removeIDs: Set<UUID>, pinIDs: Set<UUID>) {
        var removeIDs = Set<UUID>()
        var pinIDs = Set<UUID>()
        let active = items.filter(\.isActive)
        let groups = Dictionary(grouping: active, by: { $0.personaID })
        for (_, group) in groups {
            guard group.count > 1 else { continue }
            let ordered = group.sorted { a, b in
                if a.pinned != b.pinned { return a.pinned }
                let na = normalizeForDedup(a.text), nb = normalizeForDedup(b.text)
                if na.count != nb.count { return na.count > nb.count }
                return a.createdAt > b.createdAt
            }
            var survivors: [MemoryItem] = []
            for item in ordered {
                if let surv = survivors.first(where: { isNearDuplicate($0.text, item.text) }) {
                    removeIDs.insert(item.id)
                    if item.pinned && !surv.pinned { pinIDs.insert(surv.id) }
                } else {
                    survivors.append(item)
                }
            }
        }
        return (removeIDs, pinIDs)
    }

    /// 归一化(判重用):小写 + 去掉所有空白 / 标点 / 符号,只留字母数字与 CJK。
    nonisolated static func normalizeForDedup(_ s: String) -> String {
        let drop = CharacterSet.whitespacesAndNewlines
            .union(.punctuationCharacters)
            .union(.symbols)
            .union(.controlCharacters)
        var out = String.UnicodeScalarView()
        for scalar in s.lowercased().unicodeScalars where !drop.contains(scalar) {
            out.append(scalar)
        }
        return String(out)
    }

    /// 两段正文是否近重复:归一化后相等、一方完整包含另一方(短方 ≥ 6 字,防碎词误杀)、
    /// 或字符二元组 Jaccard 相似度 ≥ 0.85。
    nonisolated static func isNearDuplicate(_ a: String, _ b: String) -> Bool {
        let na = normalizeForDedup(a), nb = normalizeForDedup(b)
        guard !na.isEmpty, !nb.isEmpty else { return false }
        if na == nb { return true }
        let (short, long) = na.count <= nb.count ? (na, nb) : (nb, na)
        if short.count >= 6, long.contains(short) { return true }
        return bigramJaccard(na, nb) >= 0.85
    }

    /// 给定文本在已有正文集合里是否有近重复。
    nonisolated static func containsNearDuplicate(_ text: String, in existing: [String]) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        return existing.contains { isNearDuplicate($0, t) }
    }

    /// 字符二元组 Jaccard 相似度(对中文短句友好,零依赖)。
    nonisolated static func bigramJaccard(_ a: String, _ b: String) -> Double {
        func bigrams(_ s: String) -> Set<String> {
            let chars = Array(s)
            guard chars.count >= 2 else { return chars.isEmpty ? [] : [String(chars[0])] }
            var set = Set<String>()
            set.reserveCapacity(chars.count - 1)
            for i in 0..<(chars.count - 1) {
                set.insert(String(chars[i]) + String(chars[i + 1]))
            }
            return set
        }
        let sa = bigrams(a), sb = bigrams(b)
        guard !sa.isEmpty, !sb.isEmpty else { return 0 }
        let inter = sa.intersection(sb).count
        let union = sa.union(sb).count
        return union == 0 ? 0 : Double(inter) / Double(union)
    }
}

// MARK: - 同步句向量语义打分引擎(供 MemoryStore.selectForInjection 做 BM25 + 向量混合检索)

private final class MemorySemanticEngine: @unchecked Sendable {
    static let shared = MemorySemanticEngine()

    private let lock = NSLock()
    private var zhTried = false
    private var enTried = false
    private var zhModel: NLEmbedding?
    private var enModel: NLEmbedding?
    private var vectorCache: [String: [Float]] = [:]

    private init() {}

    func rank(query: String, candidates: [MemoryItem]) -> [(Int, Float)] {
        let lang = LocalRAG.isCJKHeavy(query) ? "zh" : "en"
        guard let qv = vector(for: query, lang: lang) else { return [] }
        var out: [(Int, Float)] = []
        for (i, item) in candidates.enumerated() {
            let text = item.entities.isEmpty
                ? item.text
                : item.text + " " + item.entities.joined(separator: " ")
            if let cv = vector(for: text, lang: lang), cv.count == qv.count {
                let sim = LocalRAG.dot(qv, cv)
                if sim > 0 { out.append((i, sim)) }
            }
        }
        return out
    }

    private func vector(for text: String, lang: String) -> [Float]? {
        let key = "\(lang):\(RAGVectorCache.stableHash(text))"
        lock.lock()
        defer { lock.unlock() }
        if let cached = vectorCache[key] { return cached }
        guard let model = modelLocked(for: lang),
              let raw = model.vector(for: text) else { return nil }
        let normVec = normalize(raw)
        if vectorCache.count > 4096 { vectorCache.removeAll(keepingCapacity: true) }
        vectorCache[key] = normVec
        return normVec
    }

    private func modelLocked(for lang: String) -> NLEmbedding? {
        if lang == "zh" {
            if !zhTried {
                zhTried = true
                zhModel = NLEmbedding.sentenceEmbedding(for: .simplifiedChinese)
            }
            if let zhModel { return zhModel }
            if !enTried {
                enTried = true
                enModel = NLEmbedding.sentenceEmbedding(for: .english)
            }
            return enModel
        } else {
            if !enTried {
                enTried = true
                enModel = NLEmbedding.sentenceEmbedding(for: .english)
            }
            if let enModel { return enModel }
            if !zhTried {
                zhTried = true
                zhModel = NLEmbedding.sentenceEmbedding(for: .simplifiedChinese)
            }
            return zhModel
        }
    }

    private func normalize(_ v: [Double]) -> [Float] {
        var norm = 0.0
        for x in v { norm += x * x }
        norm = norm.squareRoot()
        let inv = norm > 0 ? 1.0 / norm : 1.0
        return v.map { Float($0 * inv) }
    }
}
