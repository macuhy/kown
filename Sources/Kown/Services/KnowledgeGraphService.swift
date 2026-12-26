import Foundation

/// [知识图谱自动连线 + 实体枢纽 + Obsidian 双链]
/// 在后台发现「知识条目 ↔ 对话 ↔ 长期记忆 ↔ 实体枢纽」之间的显式与隐式关联:
/// 1. 句向量余弦相似度自动连边(复用 `RAGVectorCache`);
/// 2. 自动解析 Obsidian `[[双链]]`,将相互引用的知识文档直连;
/// 3. 聚合 YAML frontmatter 标签、记忆实体与正文关键实体,当同一实体被 ≥ 2 个节点共享时,
///    自动生成「实体枢纽」节点(`isEntityHub == true`)并汇聚连接所有关联节点!
///
/// 保持 `GraphNodeKind` 三态兼容现有渲染视图(`KnowledgeGraphView`),不破坏全仓调用方。
actor KnowledgeGraphService {
    static let shared = KnowledgeGraphService()

    /// 上次算好的图(同输入直接复用,避免重复全量计算)。
    private var cached: KnowledgeGraph?
    /// 上次输入的指纹(节点集合变化才重算)。
    private var cachedSignature: String?

    private init() {}

    /// 相似度阈值:余弦 ≥ 此值才连边。句向量已单位化,点积即余弦。
    static let defaultThreshold: Float = 0.55
    /// 每个节点最多保留的向量相似度边数(实体枢纽与双链边不受此限)。
    static let maxEdgesPerNode = 4
    /// 参与计算的节点上限(各类型分别截断,防超大知识库 / 海量会话把 O(n²) 拖爆)。
    static let maxNodesPerKind = 80
    /// 最多自动生成的实体枢纽节点数量(按关联度倒序择优)。
    static let maxEntityHubs = 24

    /// 构建知识图谱。`force` 为 true 时忽略缓存重算。
    /// 输入是主线程取好的快照(Sendable),actor 内只做纯计算。
    func buildGraph(
        input: GraphInput,
        threshold: Float = KnowledgeGraphService.defaultThreshold,
        force: Bool = false
    ) async -> KnowledgeGraph {
        let signature = input.signature + "|t=\(threshold)"
        if !force, let cached, cachedSignature == signature { return cached }

        // 1) 汇集基础节点(各类型截断到上限)。
        var nodes: [GraphNode] = []
        nodes.append(contentsOf: input.knowledgeNodes.prefix(Self.maxNodesPerKind))
        nodes.append(contentsOf: input.conversationNodes.prefix(Self.maxNodesPerKind))
        nodes.append(contentsOf: input.memoryNodes.prefix(Self.maxNodesPerKind))
        guard nodes.count >= 2 else {
            let empty = KnowledgeGraph(nodes: nodes, edges: [])
            cached = empty; cachedSignature = signature
            return empty
        }

        // 2) 算每个节点的句向量(走 RAGVectorCache,与检索同一套缓存,命中即复用)。
        let cache = RAGVectorCache.shared
        var vectors: [Int: [Float]] = [:]
        for (i, node) in nodes.enumerated() {
            if Task.isCancelled { break }
            let text = node.embedText
            guard !text.isEmpty else { continue }
            let lang = LocalRAG.isCJKHeavy(text) ? "zh" : "en"
            guard let tag = await cache.activeTag(forLang: lang) else { continue }
            if let v = await cache.vector(forText: text, lang: tag), v.contains(where: { $0 != 0 }) {
                vectors[i] = v
            }
        }
        await cache.persistIfDirty()

        // 3) 两两算向量相似度,收集候选边。
        var candidatesByNode: [Int: [(other: Int, sim: Float)]] = [:]
        let idxs = Array(vectors.keys).sorted()
        for a in 0..<idxs.count {
            for b in (a + 1)..<idxs.count {
                let i = idxs[a], j = idxs[b]
                guard let vi = vectors[i], let vj = vectors[j], vi.count == vj.count else { continue }
                let sim = LocalRAG.dot(vi, vj)
                guard sim >= threshold else { continue }
                candidatesByNode[i, default: []].append((j, sim))
                candidatesByNode[j, default: []].append((i, sim))
            }
        }

        // 4) 每个节点保留最相关的 maxEdgesPerNode 条向量边,无向去重。
        var edgeSet = Set<GraphEdge>()
        for (node, cands) in candidatesByNode {
            let top = cands.sorted { $0.sim > $1.sim }.prefix(Self.maxEdgesPerNode)
            for c in top {
                edgeSet.insert(GraphEdge(a: nodes[node].id, b: nodes[c.other].id, weight: c.sim))
            }
        }

        // 5) 融合 Obsidian `[[双链]]`、YAML frontmatter 标签与共享实体枢纽节点。
        let structural = Self.synthesizeStructuralLinksAndHubs(from: nodes)
        nodes.append(contentsOf: structural.hubNodes)
        for edge in structural.edges {
            edgeSet.insert(edge)
        }

        let edges = edgeSet.sorted { $0.weight > $1.weight }
        let graph = KnowledgeGraph(nodes: nodes, edges: edges)
        cached = graph
        cachedSignature = signature
        return graph
    }

    /// 失效缓存(知识库 / 会话 / 记忆变动后,下次重算)。
    func invalidate() {
        cached = nil
        cachedSignature = nil
    }

    // MARK: - 纯函数:双链解析与实体枢纽聚合(可供单测直接验证)

    /// 从基础节点中提取:
    /// 1) 知识文档间的 `[[双链]]` 显式直连边(权重 0.92);
    /// 2) 跨知识/会话/记忆共享的实体与 frontmatter 标签,聚合生成「实体枢纽」节点(至少被 2 个节点共享)及汇聚边(权重 0.85)。
    nonisolated static func synthesizeStructuralLinksAndHubs(
        from baseNodes: [GraphNode]
    ) -> (hubNodes: [GraphNode], edges: [GraphEdge]) {
        var edges: [GraphEdge] = []

        // 1) 为知识文档建立标题/去扩展名索引,用于解析 `[[双链]]`
        var docIDByTitleKey: [String: String] = [:]
        for node in baseNodes where node.kind == .knowledge {
            let rawTitle = node.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if !rawTitle.isEmpty {
                docIDByTitleKey[rawTitle.lowercased()] = node.id
                let baseName = (rawTitle as NSString).lastPathComponent
                let stem = (baseName as NSString).deletingPathExtension
                if !baseName.isEmpty { docIDByTitleKey[baseName.lowercased()] = node.id }
                if !stem.isEmpty { docIDByTitleKey[stem.lowercased()] = node.id }
            }
        }

        // 2) 收集每个节点的实体/标签与双链
        var entityDisplayByKey: [String: String] = [:]
        var nodeIDsByEntityKey: [String: Set<String>] = [:]

        for node in baseNodes {
            // 双链直连(显式 wikiLinks + 正文内自动提取)
            let links = node.wikiLinks.isEmpty
                ? KnowledgeFolderWatcher.extractWikiLinks(from: node.embedText)
                : node.wikiLinks
            for target in links {
                let key = target.lowercased()
                if let targetNodeID = docIDByTitleKey[key], targetNodeID != node.id {
                    edges.append(GraphEdge(a: node.id, b: targetNodeID, weight: 0.92))
                }
                // 双向链接目标本身也可作为高价值实体参与枢纽聚合
                if entityDisplayByKey[key] == nil { entityDisplayByKey[key] = target }
                nodeIDsByEntityKey[key, default: []].insert(node.id)
            }

            // 显式实体 + YAML frontmatter 标签 + 轻量正文实体推断
            let fmTags = KnowledgeFolderWatcher.extractFrontmatterTags(from: node.embedText)
            let inferred = MemoryStore.inferEntities(from: node.embedText)
            let allEntities = MemoryStore.normalizeEntities(node.entities + fmTags + inferred)

            for entity in allEntities {
                let key = entity.lowercased()
                guard key.count >= 2 else { continue }
                if entityDisplayByKey[key] == nil { entityDisplayByKey[key] = entity }
                nodeIDsByEntityKey[key, default: []].insert(node.id)
            }
        }

        // 3) 仅当同一实体/标签被 ≥ 2 个不同节点引用时生成「实体枢纽」节点
        let qualified = nodeIDsByEntityKey
            .filter { $0.value.count >= 2 }
            .sorted { lhs, rhs in
                if lhs.value.count != rhs.value.count { return lhs.value.count > rhs.value.count }
                return lhs.key < rhs.key
            }
            .prefix(maxEntityHubs)

        var hubNodes: [GraphNode] = []
        for (key, memberIDs) in qualified {
            let display = entityDisplayByKey[key] ?? key
            let hubID = "entity-\(key)"
            let hub = GraphNode(
                id: hubID,
                kind: .knowledge,
                title: "#\(display)",
                subtitle: "实体枢纽 · \(memberIDs.count) 项关联",
                embedText: display,
                refID: nil,
                isEntityHub: true,
                entities: [display]
            )
            hubNodes.append(hub)
            for memberID in memberIDs {
                edges.append(GraphEdge(a: hubID, b: memberID, weight: 0.85))
            }
        }

        return (hubNodes, edges)
    }
}

// MARK: - 图数据模型(全 Sendable,跨 actor 边界安全)

/// 节点类型 —— 决定渲染色与图标,也用于「跨类型连线」的语义。
enum GraphNodeKind: String, Sendable, Hashable {
    case knowledge   // 知识库文档 / 实体枢纽
    case conversation
    case memory      // 长期记忆
}

/// 图上一个节点。`embedText` 是拿去算向量的代表文本(actor 内用,不展示);
/// `title` / `subtitle` 是展示文案。`refID` 回溯到原对象(点击跳转用)。
/// 新增字段均带默认值,保持全仓既有调用方零修改兼容。
struct GraphNode: Identifiable, Sendable, Hashable {
    let id: String
    let kind: GraphNodeKind
    let title: String
    let subtitle: String
    /// 算向量用的代表文本(截断后的正文)。
    let embedText: String
    /// 回溯目标:会话 = 会话 UUID;知识 = 文档 UUID;记忆 = 记忆 UUID;实体枢纽 = nil。
    let refID: UUID?
    /// 是否为自动聚合生成的「实体枢纽」节点。
    let isEntityHub: Bool
    /// 显式关联的实体 / YAML frontmatter 标签列表。
    let entities: [String]
    /// 显式提取的 Obsidian `[[双链]]` 目标列表。
    let wikiLinks: [String]

    init(
        id: String,
        kind: GraphNodeKind,
        title: String,
        subtitle: String,
        embedText: String,
        refID: UUID?,
        isEntityHub: Bool = false,
        entities: [String] = [],
        wikiLinks: [String] = []
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.subtitle = subtitle
        self.embedText = embedText
        self.refID = refID
        self.isEntityHub = isEntityHub
        self.entities = entities
        self.wikiLinks = wikiLinks
    }
}

/// 一条无向边(两节点 id + 相似度权重)。a < b 规范化,保证无向去重。
struct GraphEdge: Sendable, Hashable {
    let a: String
    let b: String
    let weight: Float

    init(a: String, b: String, weight: Float) {
        if a <= b { self.a = a; self.b = b } else { self.a = b; self.b = a }
        self.weight = weight
    }

    // 去重只看端点(同一对节点不重复连),权重不参与 Hash/Equal。
    static func == (lhs: GraphEdge, rhs: GraphEdge) -> Bool { lhs.a == rhs.a && lhs.b == rhs.b }
    func hash(into hasher: inout Hasher) { hasher.combine(a); hasher.combine(b) }
}

/// 一次计算的输出:节点 + 边。
struct KnowledgeGraph: Sendable {
    var nodes: [GraphNode]
    var edges: [GraphEdge]

    var isEmpty: Bool { nodes.isEmpty }

    /// 全部自动聚合出的实体枢纽节点。
    var entityHubNodes: [GraphNode] {
        nodes.filter(\.isEntityHub)
    }

    /// 至少连了一条边的节点数(孤立节点不算)。
    var connectedNodeCount: Int {
        var s = Set<String>()
        for e in edges { s.insert(e.a); s.insert(e.b) }
        return s.count
    }
}

/// 主线程取好的输入快照(三类节点的代表文本),交给 actor 算向量。全 Sendable。
struct GraphInput: Sendable {
    var knowledgeNodes: [GraphNode]
    var conversationNodes: [GraphNode]
    var memoryNodes: [GraphNode]

    /// 输入指纹(节点 id 集合 + 数量)——节点集合没变就直接吃缓存。
    var signature: String {
        let k = knowledgeNodes.map(\.id).joined(separator: ",")
        let c = conversationNodes.map(\.id).joined(separator: ",")
        let m = memoryNodes.map(\.id).joined(separator: ",")
        return "K[\(k)]C[\(c)]M[\(m)]"
    }

    var totalCount: Int { knowledgeNodes.count + conversationNodes.count + memoryNodes.count }
}
