import Foundation

// MARK: - 依赖注入回调定义（便于离线单测与无缝复用既有客户端）

/// 多引擎联网搜索执行器：默认直接桥接项目既有 `MultiSearchClient`。
typealias SocialWebSearchExecutor = @Sendable (
    _ query: String,
    _ config: WebSearchConfig,
    _ apiKeys: [WebSearchEngine: String],
    _ limit: Int
) async throws -> MultiSearchResponse

/// 单次 LLM 文本推演执行器：默认直接桥接 `ProviderRegistry.client(for:)`。
typealias SocialLLMCompletionExecutor = @Sendable (
    _ prompt: String,
    _ systemPrompt: String?,
    _ provider: ProviderConfig,
    _ apiKey: String
) async throws -> String

// MARK: - 社媒热点选题雷达核心服务

/// 社媒热点选题雷达服务：
/// 1. 优先复用既有 `MultiSearchClient` 联网抓取赛道实时讨论并执行 URL + 语义聚类去重；
/// 2. 未配置联网搜索、请求失败或离线时，依次降级到「已启用 LLM 前沿推演」与「无网结构化话题裂变引擎」，确保 100% 零报错可用。
final class SocialHotTopicRadarService: @unchecked Sendable {
    static let shared = SocialHotTopicRadarService()

    private let searchExecutor: SocialWebSearchExecutor
    private let llmExecutor: SocialLLMCompletionExecutor

    init(
        searchExecutor: @escaping SocialWebSearchExecutor = SocialHotTopicRadarService.defaultSearchExecutor,
        llmExecutor: @escaping SocialLLMCompletionExecutor = SocialHotTopicRadarService.defaultLLMExecutor
    ) {
        self.searchExecutor = searchExecutor
        self.llmExecutor = llmExecutor
    }

    // MARK: - 默认生产桥接实现

    static let defaultSearchExecutor: SocialWebSearchExecutor = { query, config, apiKeys, limit in
        let client = MultiSearchClient(config: config, apiKeys: apiKeys)
        return try await client.search(query: query, limit: limit)
    }

    static let defaultLLMExecutor: SocialLLMCompletionExecutor = { prompt, systemPrompt, provider, apiKey in
        let client = ProviderRegistry.client(for: provider.kind)
        var options = ChatOptions.default
        options.systemPrompt = systemPrompt
        options.temperature = 0.7
        options.maxTokens = 2400
        let stream = client.stream(prompt: prompt, options: options, config: provider, apiKey: apiKey)
        var collected = ""
        for try await chunk in stream {
            if case .text(let delta) = chunk {
                collected += delta
            }
        }
        return collected
    }

    // MARK: - 热点扫描主入口（100% 零报错可用）

    /// 扫描指定创作者赛道或自定义关键词的热议选题。
    /// 策略：多引擎联网聚合（`MultiSearchClient`） → 已启用 LLM 推演 → 无网结构化话题裂变引擎。
    func scanHotTopics(
        track: SocialCreatorTrack,
        customKeyword: String? = nil,
        webSearchConfig: WebSearchConfig = .defaultConfig,
        searchAPIKeys: [WebSearchEngine: String] = [:],
        providers: [ProviderConfig] = [],
        providerAPIKeyLoader: @Sendable (UUID) -> String? = { _ in nil },
        limit: Int = 6
    ) async -> SocialTopicRadarSnapshot {
        let clampedLimit = max(1, min(limit, 12))
        let cleanKeyword = customKeyword?.trimmingCharacters(in: .whitespacesAndNewlines)
        let effectiveKeyword = (cleanKeyword?.isEmpty == false) ? cleanKeyword : nil

        // 1. 优先复用既有 MultiSearchClient 联网聚合实时热议
        if webSearchConfig.enabled && Self.canAttemptAnySearch(config: webSearchConfig, apiKeys: searchAPIKeys) {
            let queries = Self.buildSearchQueries(track: track, customKeyword: effectiveKeyword)
            var aggregatedHits: [WebSearchHit] = []
            var usedEngine: WebSearchEngine?
            var didFallback = false

            for query in queries {
                if let response = try? await searchExecutor(query, webSearchConfig, searchAPIKeys, max(clampedLimit, 6)) {
                    aggregatedHits.append(contentsOf: response.hits)
                    if usedEngine == nil {
                        usedEngine = response.usedEngine
                    }
                    didFallback = didFallback || response.didFallback
                }
            }

            let clustered = Self.clusterAndDeduplicate(
                hits: aggregatedHits,
                track: track,
                customKeyword: effectiveKeyword,
                limit: clampedLimit
            ).map { Self.attachDeterministicFourDimensionAngles(to: $0) }

            if !clustered.isEmpty {
                let engineLabel = usedEngine?.shortName ?? webSearchConfig.engine.shortName
                let fallbackNote = didFallback ? "（已自动切换备用引擎）" : ""
                return SocialTopicRadarSnapshot(
                    track: track,
                    customKeyword: effectiveKeyword,
                    origin: .liveMultiSearch,
                    usedSearchEngine: usedEngine ?? webSearchConfig.engine,
                    didSearchFallback: didFallback,
                    statusMessage: "已通过 \(engineLabel)\(fallbackNote) 聚合 \(aggregatedHits.count) 条实时讨论，去重收敛为 \(clustered.count) 个高潜选题",
                    topics: clustered
                )
            }
        }

        // 2. 兜底 A：联网未开启 / 无结果 / 离线失败时，尝试使用已启用 LLM 推演前沿与高争议选题
        if let candidate = Self.pickPreferredProvider(from: providers, apiKeyLoader: providerAPIKeyLoader) {
            let prompt = Self.buildLLMFallbackPrompt(
                track: track,
                customKeyword: effectiveKeyword,
                limit: clampedLimit
            )
            let system = "你是资深新媒体选题主编与内容策略师。请仅返回严格合法的 JSON 数组，不要附加任何解释或 Markdown 外壳以外的废话。"
            if let rawText = try? await llmExecutor(prompt, system, candidate.provider, candidate.apiKey) {
                let parsed = Self.parseLLMTopicsJSON(
                    rawText,
                    track: track,
                    customKeyword: effectiveKeyword,
                    limit: clampedLimit
                ).map { Self.attachDeterministicFourDimensionAngles(to: $0) }
                if !parsed.isEmpty {
                    let reason = webSearchConfig.enabled ? "联网检索暂不可用" : "未开启联网搜索"
                    return SocialTopicRadarSnapshot(
                        track: track,
                        customKeyword: effectiveKeyword,
                        origin: .llmSynthesis,
                        usedSearchEngine: nil,
                        didSearchFallback: false,
                        statusMessage: "\(reason)，已由 \(candidate.provider.displayName) 推演 \(parsed.count) 个高争议前沿选题",
                        topics: parsed
                    )
                }
            }
        }

        // 3. 兜底 B：完全无网 & 无可用 LLM 时的内置结构化话题裂变引擎（保证 100% 零报错可用）
        let offlineTopics = Self.generateOfflineFissionTopics(
            track: track,
            customKeyword: effectiveKeyword,
            limit: clampedLimit
        ).map { Self.attachDeterministicFourDimensionAngles(to: $0) }
        let status: String
        if let kw = effectiveKeyword {
            status = "离线灵感推演模式：已围绕「\(kw)」裂变 \(offlineTopics.count) 个高争议常青/前沿选题"
        } else {
            status = "离线灵感推演模式：已为「\(track.displayName)」生成 \(offlineTopics.count) 个高争议常青/前沿选题"
        }
        return SocialTopicRadarSnapshot(
            track: track,
            customKeyword: effectiveKeyword,
            origin: .offlineFissionEngine,
            usedSearchEngine: nil,
            didSearchFallback: false,
            statusMessage: status,
            topics: offlineTopics
        )
    }

    // MARK: - 联网检索查询规划与可行性判定

    static func canAttemptAnySearch(
        config: WebSearchConfig,
        apiKeys: [WebSearchEngine: String]
    ) -> Bool {
        if MultiSearchClient.canAttempt(engine: config.engine, config: config, apiKeys: apiKeys) {
            return true
        }
        if let fallback = config.fallbackEngine,
           fallback != config.engine,
           MultiSearchClient.canAttempt(engine: fallback, config: config, apiKeys: apiKeys) {
            return true
        }
        return false
    }

    static func buildSearchQueries(
        track: SocialCreatorTrack,
        customKeyword: String?
    ) -> [String] {
        let trimmed = customKeyword?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        if !trimmed.isEmpty {
            if track == .customKeyword {
                return [
                    "\(trimmed) 最新 热点 争议 讨论",
                    "\(trimmed) 实测 吐槽 趋势 分析"
                ]
            }
            return [
                "\(trimmed) \(track.shortName) 热点 争议 讨论",
                "\(trimmed) 趋势 深度分析"
            ]
        }
        if !track.defaultSearchQueries.isEmpty {
            return track.defaultSearchQueries
        }
        return ["AI 科技 商业 效率 热点 争议 讨论"]
    }

    // MARK: - 多引擎结果聚类与去重

    /// 对多引擎命中的 `WebSearchHit` 执行 URL 归一化去重 + 标题相似度聚类 + 争议/情绪估算。
    static func clusterAndDeduplicate(
        hits: [WebSearchHit],
        track: SocialCreatorTrack,
        customKeyword: String? = nil,
        limit: Int = 6
    ) -> [SocialTopicBrief] {
        guard !hits.isEmpty else { return [] }

        // 第一步：按规范化 URL 去重，保留摘要信息量更丰富的一条
        var uniqueByURL: [String: WebSearchHit] = [:]
        var orderedURLKeys: [String] = []
        for hit in hits {
            let cleanTitle = hit.title.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !cleanTitle.isEmpty else { continue }
            let urlKey = canonicalizeURL(hit.url)
            if let existing = uniqueByURL[urlKey] {
                if hit.snippet.count > existing.snippet.count {
                    uniqueByURL[urlKey] = hit
                }
            } else {
                uniqueByURL[urlKey] = hit
                orderedURLKeys.append(urlKey)
            }
        }

        let dedupedHits = orderedURLKeys.compactMap { uniqueByURL[$0] }
        guard !dedupedHits.isEmpty else { return [] }

        // 第二步：基于中英文分词 + 字符二元组的 Jaccard 相似度进行主题聚类
        struct HitCluster {
            var representativeTitle: String
            var tokens: Set<String>
            var hits: [WebSearchHit]
        }

        var clusters: [HitCluster] = []
        for hit in dedupedHits {
            let cleanTitle = sanitizeHeadlineTitle(hit.title)
            let tokens = similarityTokens(for: cleanTitle)

            if let matchIndex = clusters.firstIndex(where: { cluster in
                isSimilarTopic(
                    lhsTitle: cluster.representativeTitle,
                    lhsTokens: cluster.tokens,
                    rhsTitle: cleanTitle,
                    rhsTokens: tokens
                )
            }) {
                clusters[matchIndex].hits.append(hit)
                clusters[matchIndex].tokens.formUnion(tokens)
                // 优先保留更清晰适中（12~42字）的标题作为代表标题
                let currentLen = clusters[matchIndex].representativeTitle.count
                if (cleanTitle.count >= 10 && cleanTitle.count <= 42) && (currentLen < 10 || currentLen > 48) {
                    clusters[matchIndex].representativeTitle = cleanTitle
                }
            } else {
                clusters.append(HitCluster(
                    representativeTitle: cleanTitle,
                    tokens: tokens,
                    hits: [hit]
                ))
            }
        }

        // 第三步：将聚类转化为带争议指数、情绪极性与爆款潜力的 `SocialTopicBrief`
        let briefs: [SocialTopicBrief] = clusters.map { cluster in
            let mergedSnippets = cluster.hits
                .map { SocialTextSanitizer.cleanInlineForCard($0.snippet) }
                .filter { !$0.isEmpty }
            let bestSummary: String
            if let longest = mergedSnippets.max(by: { $0.count < $1.count }) {
                bestSummary = String(longest.prefix(180))
            } else {
                bestSummary = "来自 \(cluster.hits.count) 个来源的实时讨论焦点：围绕「\(cluster.representativeTitle)」正引发多方观点交锋。"
            }

            let corpus = ([cluster.representativeTitle] + mergedSnippets).joined(separator: " ")
            let controversy = estimateControversyIndex(corpus: corpus, sourceCount: cluster.hits.count)
            let sentiment = estimateSentimentDistribution(corpus: corpus, controversy: controversy)
            let timeliness = min(98, 76 + min(18, cluster.hits.count * 5))
            let sources = cluster.hits.map { SocialTopicSourceRef(hit: $0) }
            let tags = extractTopicTags(
                title: cluster.representativeTitle,
                track: track,
                customKeyword: customKeyword,
                sourceCount: sources.count
            )

            return SocialTopicBrief(
                title: cluster.representativeTitle,
                summary: bestSummary,
                track: track,
                customKeyword: customKeyword,
                controversyIndex: controversy,
                sentiment: sentiment,
                timelinessScore: timeliness,
                tags: tags,
                sources: sources,
                origin: .liveMultiSearch
            )
        }

        return Array(
            briefs
                .sorted { lhs, rhs in
                    if lhs.potential.overallScore != rhs.potential.overallScore {
                        return lhs.potential.overallScore > rhs.potential.overallScore
                    }
                    return lhs.sources.count > rhs.sources.count
                }
                .prefix(max(1, limit))
        )
    }

    /// 归一化 URL（去除协议大小写、追踪参数、fragment 与末尾斜杠），用于跨引擎精准去重。
    static func canonicalizeURL(_ rawURL: String) -> String {
        let trimmed = rawURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var comps = URLComponents(string: trimmed) else {
            return trimmed.lowercased()
        }
        comps.fragment = nil
        if let queryItems = comps.queryItems {
            let trackingPrefixes = ["utm_", "spm", "ref", "fbclid", "gclid", "from", "share_"]
            let filtered = queryItems.filter { item in
                let lower = item.name.lowercased()
                return !trackingPrefixes.contains { lower.hasPrefix($0) }
            }
            comps.queryItems = filtered.isEmpty ? nil : filtered.sorted { $0.name < $1.name }
        }
        var host = (comps.host ?? "").lowercased()
        if host.hasPrefix("www.") {
            host = String(host.dropFirst(4))
        }
        comps.host = host
        comps.scheme = (comps.scheme ?? "https").lowercased()
        var path = comps.path
        while path.count > 1 && path.hasSuffix("/") {
            path.removeLast()
        }
        comps.path = path
        return comps.string ?? trimmed.lowercased()
    }

    static func sanitizeHeadlineTitle(_ raw: String) -> String {
        var title = SocialTextSanitizer.cleanInlineForCard(raw)
            .replacingOccurrences(of: #"^(?:\[(?:原创|转载|热议|独家)\]|【(?:原创|转载|热议|独家)】)\s*"#, with: "", options: .regularExpression)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 剥离站点后缀（如 " - 知乎" / " | 36氪" / " _ 少数派"）
        let separators = [" - ", " | ", " · ", " — ", " _ ", " – "]
        for sep in separators {
            if let range = title.range(of: sep, options: .backwards) {
                let prefixPart = String(title[..<range.lowerBound]).trimmingCharacters(in: .whitespaces)
                let suffixPart = String(title[range.upperBound...]).trimmingCharacters(in: .whitespaces)
                if prefixPart.count >= 8 && suffixPart.count <= 16 {
                    title = prefixPart
                    break
                }
            }
        }
        return title
    }

    static func similarityTokens(for text: String) -> Set<String> {
        let lower = text.lowercased()
        var tokens = Set<String>()

        // 1. 提取英文/数字词元
        var asciiBuf = ""
        var cjkChars: [Character] = []
        for ch in lower {
            if ch.isASCII && (ch.isLetter || ch.isNumber) {
                asciiBuf.append(ch)
            } else {
                if asciiBuf.count >= 2 {
                    tokens.insert(asciiBuf)
                }
                asciiBuf = ""
                if isCJK(ch) {
                    cjkChars.append(ch)
                }
            }
        }
        if asciiBuf.count >= 2 {
            tokens.insert(asciiBuf)
        }

        // 2. 提取汉字二元组（bigram），对中文新闻标题去重非常敏感且无需外部分词库
        if cjkChars.count >= 2 {
            for idx in 0..<(cjkChars.count - 1) {
                tokens.insert(String([cjkChars[idx], cjkChars[idx + 1]]))
            }
        } else if let single = cjkChars.first {
            tokens.insert(String(single))
        }

        return tokens
    }

    private static func isCJK(_ ch: Character) -> Bool {
        guard let scalar = ch.unicodeScalars.first else { return false }
        return (0x4E00...0x9FFF).contains(scalar.value)
            || (0x3400...0x4DBF).contains(scalar.value)
    }

    private static func isSimilarTopic(
        lhsTitle: String,
        lhsTokens: Set<String>,
        rhsTitle: String,
        rhsTokens: Set<String>
    ) -> Bool {
        let lNorm = lhsTitle.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
        let rNorm = rhsTitle.lowercased().filter { !$0.isWhitespace && !$0.isPunctuation }
        if lNorm == rNorm { return true }
        if lNorm.count >= 10 && rNorm.count >= 10 && (lNorm.contains(rNorm) || rNorm.contains(lNorm)) {
            return true
        }
        guard !lhsTokens.isEmpty, !rhsTokens.isEmpty else { return false }
        let intersection = lhsTokens.intersection(rhsTokens).count
        let union = lhsTokens.union(rhsTokens).count
        guard union > 0 else { return false }
        let jaccard = Double(intersection) / Double(union)
        if jaccard >= 0.34 { return true }
        let minCount = min(lhsTokens.count, rhsTokens.count)
        if minCount >= 4 {
            let overlap = Double(intersection) / Double(minCount)
            if overlap >= 0.52 { return true }
        }
        return false
    }

    // MARK: - 争议指数与情绪极性启发式估算

    static func estimateControversyIndex(corpus: String, sourceCount: Int) -> Int {
        let lower = corpus.lowercased()
        let hotConflictKeywords = [
            "争议", "翻车", "吐槽", "智商税", "替代", "裁员", "质疑", "骗局", "泡沫",
            "崩盘", "收费", "涨价", "血亏", "割韭菜", "倒闭", "对决", "吊打", "不如",
            "controversy", "debate", "backlash", "overhyped", "bubble", "vs", "replace",
            "layoff", "scam", "criticism", "flop", "pricing"
        ]
        var score = 58 + min(18, max(0, (sourceCount - 1) * 6))
        for kw in hotConflictKeywords where lower.contains(kw) {
            score += 6
        }
        if corpus.contains("?") || corpus.contains("？") {
            score += 4
        }
        return min(98, max(35, score))
    }

    static func estimateSentimentDistribution(corpus: String, controversy: Int) -> SocialSentimentDistribution {
        let lower = corpus.lowercased()
        let positiveWords = [
            "突破", "封神", "利好", "暴涨", "真香", "惊艳", "升级", "免费", "开源", "提效", "逆袭",
            "breakthrough", "amazing", "best", "upgrade", "growth", "win", "open-source"
        ]
        let negativeWords = [
            "翻车", "吐槽", "焦虑", "裁员", "涨价", "智商税", "坑", "泡沫", "失望", "不如", "风险", "警告",
            "flop", "worst", "layoff", "bubble", "risk", "warning", "overpriced", "fail", "backlash"
        ]

        var posHits = 0
        var negHits = 0
        for w in positiveWords where lower.contains(w) { posHits += 1 }
        for w in negativeWords where lower.contains(w) { negHits += 1 }

        let basePos = 32 + posHits * 9
        let baseNeg = 28 + negHits * 10 + (controversy >= 80 ? 10 : 0)
        let baseNeu = max(12, 40 - (posHits + negHits) * 5)
        return SocialSentimentDistribution(positive: basePos, neutral: baseNeu, negative: baseNeg)
    }

    private static func extractTopicTags(
        title: String,
        track: SocialCreatorTrack,
        customKeyword: String?,
        sourceCount: Int
    ) -> [String] {
        var tags: [String] = [track.shortName]
        if let customKeyword, !customKeyword.isEmpty {
            tags.append(customKeyword)
        }
        if sourceCount >= 2 {
            tags.append("\(sourceCount) 源共议")
        }
        let tagCandidates = ["Agent", "大模型", "折叠屏", "开源", "定价", "效率", "副业", "裁员", "实测", "AI"]
        for candidate in tagCandidates where title.localizedCaseInsensitiveContains(candidate) {
            if !tags.contains(candidate) {
                tags.append(candidate)
            }
            if tags.count >= 4 { break }
        }
        return tags
    }

    // MARK: - LLM 推演兜底与 JSON 解析

    private static func pickPreferredProvider(
        from providers: [ProviderConfig],
        apiKeyLoader: @Sendable (UUID) -> String?
    ) -> (provider: ProviderConfig, apiKey: String)? {
        let eligible = providers.filter { $0.enabled && !$0.kind.isCLI }
        let prioritized = eligible.sorted { lhs, rhs in
            if lhs.isChair != rhs.isChair { return lhs.isChair }
            return false
        }
        for provider in prioritized {
            if !provider.kind.needsAPIKey {
                return (provider, "")
            }
            if let key = apiKeyLoader(provider.id)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !key.isEmpty {
                return (provider, key)
            }
        }
        return nil
    }

    private static func buildLLMFallbackPrompt(
        track: SocialCreatorTrack,
        customKeyword: String?,
        limit: Int
    ) -> String {
        let focus: String
        if let customKeyword, !customKeyword.isEmpty {
            focus = "赛道「\(track.displayName)」，聚焦关键词「\(customKeyword)」"
        } else {
            focus = "赛道「\(track.displayName)」（\(track.subtitle)）"
        }
        return """
        请为自媒体创作者推演 \(limit) 个当前最具争议与传播潜力的行业常青/前沿爆款选题，目标为：\(focus)。
        请严格返回 JSON 数组，每个元素包含：
        - "title": String（14-30字高辨识度选题名）
        - "summary": String（60-120字背景与核心冲突摘要）
        - "controversyIndex": Int（1-100 争议指数）
        - "positivePercent": Int（看涨情绪占比）
        - "neutralPercent": Int（理性观望占比）
        - "negativePercent": Int（质疑焦虑占比）
        - "tags": [String]（2-4个标签）
        """
    }

    static func parseLLMTopicsJSON(
        _ rawText: String,
        track: SocialCreatorTrack,
        customKeyword: String?,
        limit: Int
    ) -> [SocialTopicBrief] {
        guard let jsonData = extractJSONPayload(from: rawText) else { return [] }

        struct RawTopicItem: Decodable {
            let title: String
            let summary: String
            let controversyIndex: Int?
            let positivePercent: Int?
            let neutralPercent: Int?
            let negativePercent: Int?
            let tags: [String]?
        }

        struct Wrapper: Decodable {
            let topics: [RawTopicItem]
        }

        let decoder = JSONDecoder()
        let rawItems: [RawTopicItem]
        if let direct = try? decoder.decode([RawTopicItem].self, from: jsonData) {
            rawItems = direct
        } else if let wrapped = try? decoder.decode(Wrapper.self, from: jsonData) {
            rawItems = wrapped.topics
        } else {
            return []
        }

        let briefs = rawItems.compactMap { item -> SocialTopicBrief? in
            let title = sanitizeHeadlineTitle(item.title)
            let summary = SocialTextSanitizer.cleanInlineForCard(item.summary)
            guard !title.isEmpty, !summary.isEmpty else { return nil }
            let sentiment = SocialSentimentDistribution(
                positive: item.positivePercent ?? 38,
                neutral: item.neutralPercent ?? 24,
                negative: item.negativePercent ?? 38
            )
            return SocialTopicBrief(
                title: title,
                summary: summary,
                track: track,
                customKeyword: customKeyword,
                controversyIndex: item.controversyIndex ?? 78,
                sentiment: sentiment,
                timelinessScore: 80,
                tags: item.tags ?? [track.shortName, "模型推演"],
                sources: [],
                origin: .llmSynthesis
            )
        }

        return Array(
            briefs
                .sorted { $0.potential.overallScore > $1.potential.overallScore }
                .prefix(max(1, limit))
        )
    }

    static func extractJSONPayload(from raw: String) -> Data? {
        var cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        if let fenceStart = cleaned.range(of: "```json") {
            cleaned = String(cleaned[fenceStart.upperBound...])
            if let fenceEnd = cleaned.range(of: "```") {
                cleaned = String(cleaned[..<fenceEnd.lowerBound])
            }
        } else if let fenceStart = cleaned.range(of: "```") {
            cleaned = String(cleaned[fenceStart.upperBound...])
            if let fenceEnd = cleaned.range(of: "```") {
                cleaned = String(cleaned[..<fenceEnd.lowerBound])
            }
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines)
        if let data = cleaned.data(using: .utf8),
           (try? JSONSerialization.jsonObject(with: data)) != nil {
            return data
        }
        // 尝试从混杂文本中截取首个 [...] 或 {...}
        if let openBracket = cleaned.firstIndex(of: "["),
           let closeBracket = cleaned.lastIndex(of: "]"),
           openBracket < closeBracket {
            let slice = String(cleaned[openBracket...closeBracket])
            if let data = slice.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return data
            }
        }
        if let openBrace = cleaned.firstIndex(of: "{"),
           let closeBrace = cleaned.lastIndex(of: "}"),
           openBrace < closeBrace {
            let slice = String(cleaned[openBrace...closeBrace])
            if let data = slice.data(using: .utf8),
               (try? JSONSerialization.jsonObject(with: data)) != nil {
                return data
            }
        }
        return nil
    }

    // MARK: - 无网结构化话题裂变引擎（100% 零报错兜底）

    /// 当离线或未配置联网检索/LLM 时，基于赛道常青高争议矩阵或自定义关键词四维裂变生成可用选题。
    static func generateOfflineFissionTopics(
        track: SocialCreatorTrack,
        customKeyword: String?,
        limit: Int = 6
    ) -> [SocialTopicBrief] {
        let trimmedKeyword = SocialTextSanitizer.cleanInlineForCard(customKeyword ?? "")
        if track == .customKeyword || !trimmedKeyword.isEmpty {
            let keyword = trimmedKeyword.isEmpty ? "AI 超级个体" : trimmedKeyword
            let fissioned = buildKeywordFissionTopics(keyword: keyword, track: track)
            return Array(fissioned.prefix(max(1, limit)))
        }

        let seeds = curatedTrackSeeds(for: track)
        let sorted = seeds.sorted { $0.potential.overallScore > $1.potential.overallScore }
        return Array(sorted.prefix(max(1, limit)))
    }

    private static func buildKeywordFissionTopics(
        keyword: String,
        track: SocialCreatorTrack
    ) -> [SocialTopicBrief] {
        [
            SocialTopicBrief(
                title: "「\(keyword)」爆火背后：真刚需还是下一轮焦虑税？",
                summary: "围绕「\(keyword)」的讨论迅速两极化：支持者认为它正在重构行业效率底盘，质疑者则指出多数普通人买单后 7 天即吃灰，真正的分水岭在于高频刚需复用。",
                track: track,
                customKeyword: keyword,
                controversyIndex: 88,
                sentiment: SocialSentimentDistribution(positive: 42, neutral: 16, negative: 42),
                timelinessScore: 84,
                tags: [keyword, "真刚需争议", "爆款裂变"],
                origin: .offlineFissionEngine
            ),
            SocialTopicBrief(
                title: "实测拆账：普通人入局「\(keyword)」的真实成本与回报周期",
                summary: "市面上充斥着关于「\(keyword)」的幸存者偏差故事，但极少有人把时间成本、试错损耗与真实 ROI 摊在桌面上逐项核算，透明账本天然最吸收藏。",
                track: track,
                customKeyword: keyword,
                controversyIndex: 79,
                sentiment: SocialSentimentDistribution(positive: 34, neutral: 32, negative: 34),
                timelinessScore: 78,
                tags: [keyword, "成本实测", "ROI 拆解"],
                origin: .offlineFissionEngine
            ),
            SocialTopicBrief(
                title: "别再盲目跟风「\(keyword)」：90% 新手踩过的 5 个隐性深坑",
                summary: "热潮初期信息噪音极大，许多新人把最昂贵的学费交在了选型错误、伪需求投入和不可持续的工作流上；一份反套路排雷清单最容易触发点赞收藏。",
                track: track,
                customKeyword: keyword,
                controversyIndex: 82,
                sentiment: SocialSentimentDistribution(positive: 24, neutral: 22, negative: 54),
                timelinessScore: 80,
                tags: [keyword, "避坑清单", "实操复盘"],
                origin: .offlineFissionEngine
            ),
            SocialTopicBrief(
                title: "12 个月后回头看：「\(keyword)」赛道哪些玩家会被提前出清？",
                summary: "当红利从尝鲜期进入淘汰赛，只做壳层包装与信息差搬运的参与者将率先失血，真正留下来的会是掌握数据飞轮与垂直壁垒的少数派。",
                track: track,
                customKeyword: keyword,
                controversyIndex: 85,
                sentiment: SocialSentimentDistribution(positive: 38, neutral: 24, negative: 38),
                timelinessScore: 82,
                tags: [keyword, "行业洗牌", "周期预言"],
                origin: .offlineFissionEngine
            ),
            SocialTopicBrief(
                title: "同台横向测评：「\(keyword)」三套主流方案，谁在营销谁真能打？",
                summary: "抛开宣传口径，直接用同一组真实任务横向对照三套「\(keyword)」方案的耗时、出错率与上手门槛，高信息密度对比最易引发转发收藏。",
                track: track,
                customKeyword: keyword,
                controversyIndex: 81,
                sentiment: SocialSentimentDistribution(positive: 40, neutral: 26, negative: 34),
                timelinessScore: 80,
                tags: [keyword, "横向实测", "选型对照"],
                origin: .offlineFissionEngine
            ),
            SocialTopicBrief(
                title: "从 0 跑通「\(keyword)」的 7 天实战日志：哪些动作真值钱？",
                summary: "用一线亲历者的第一视角复盘 7 天内踩过的坑、删掉的无效步骤和真正带来结果的关键转折，真人感强且自带评论区讨论钩子。",
                track: track,
                customKeyword: keyword,
                controversyIndex: 76,
                sentiment: SocialSentimentDistribution(positive: 48, neutral: 28, negative: 24),
                timelinessScore: 79,
                tags: [keyword, "实战复盘", "一线手记"],
                origin: .offlineFissionEngine
            )
        ]
    }

    private static func curatedTrackSeeds(for track: SocialCreatorTrack) -> [SocialTopicBrief] {
        switch track {
        case .aiFrontier:
            return [
                SocialTopicBrief(
                    title: "多模型 Agent 协作会杀死单一大模型订阅吗？",
                    summary: "越来越多重度用户开始同时调用多家旗舰模型互相质询与交叉校验，单一厂商 20 美元月费的护城河正遭遇「多模型路由 + 本地端侧」的双向夹击。",
                    track: .aiFrontier,
                    controversyIndex: 91,
                    sentiment: SocialSentimentDistribution(positive: 46, neutral: 18, negative: 36),
                    timelinessScore: 88,
                    tags: ["AI 科技", "多模型议会", "Agent"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "Vibe Coding 写出的产品，三个月后维护成本翻了几倍？",
                    summary: "AI 编程让原型上线从两周缩到两小时，但社区关于「代码债务失控、安全边界脆弱、排错黑盒化」的争议正在迅速发酵。",
                    track: .aiFrontier,
                    controversyIndex: 89,
                    sentiment: SocialSentimentDistribution(positive: 39, neutral: 17, negative: 44),
                    timelinessScore: 86,
                    tags: ["AI 编程", "Vibe Coding", "工程质量"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "开源小模型跑在本地笔记本，已经够替代 80% 云端 API 了吗？",
                    summary: "随着端侧推理框架与量化技术成熟，隐私敏感团队和重度开发者开始算一笔账：本地零 Token 费用与云端顶尖推理能力之间，真正的临界点在哪里？",
                    track: .aiFrontier,
                    controversyIndex: 82,
                    sentiment: SocialSentimentDistribution(positive: 52, neutral: 24, negative: 24),
                    timelinessScore: 81,
                    tags: ["开源模型", "端侧推理", "成本博弈"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "MCP 工具生态爆发：普通用户的日常工作流真的变省事了吗？",
                    summary: "接上日历、邮件、笔记和本地文件后，AI 终于有了「手脚」，但权限失控风险与配置门槛也让不少用户在折腾一晚后退回纯聊天框。",
                    track: .aiFrontier,
                    controversyIndex: 77,
                    sentiment: SocialSentimentDistribution(positive: 44, neutral: 26, negative: 30),
                    timelinessScore: 83,
                    tags: ["MCP", "AI 工作流", "权限安全"],
                    origin: .offlineFissionEngine
                )
            ]

        case .digitalHardware:
            return [
                SocialTopicBrief(
                    title: "折叠屏主力机实测 30 天：双栏效率真刚需还是重量劝退？",
                    summary: "折叠屏轻薄化与外屏比例大幅改善后，支持者盛赞展开即平板的移动生产力，反对者仍吐槽折痕反光、续航焦虑与多数 App 适配敷衍。",
                    track: .digitalHardware,
                    controversyIndex: 87,
                    sentiment: SocialSentimentDistribution(positive: 45, neutral: 19, negative: 36),
                    timelinessScore: 85,
                    tags: ["折叠屏", "主力机实测", "移动办公"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "手机厂商都在卷端侧 AI，普通消费者愿意为它多花 1000 块吗？",
                    summary: "发布会一半篇幅都在讲 AI 消除、摘要和语音助手，但线下门店用户最关心的依旧是续航、信号与影像直出，端侧 AI 到底是不是伪换机动力？",
                    track: .digitalHardware,
                    controversyIndex: 90,
                    sentiment: SocialSentimentDistribution(positive: 28, neutral: 22, negative: 50),
                    timelinessScore: 86,
                    tags: ["AI 手机", "换机周期", "消费决策"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "桌面外设消费降级：200 元国产平替已经打平千元大厂了吗？",
                    summary: "从机械键盘、人体工学鼠到 4K 显示器与氮化镓快充，供应链内卷把高端体验打到百元价位，品牌溢价与品控寿命的拉锯战愈演愈烈。",
                    track: .digitalHardware,
                    controversyIndex: 80,
                    sentiment: SocialSentimentDistribution(positive: 51, neutral: 21, negative: 28),
                    timelinessScore: 79,
                    tags: ["外设实测", "平替对比", "性价比"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "AI 录音卡片与智能眼镜扎堆上市，哪类可穿戴最先活下来？",
                    summary: "新形态 AI 硬件层出不穷，但很多产品陷入「手机多点一下就能替代」的尴尬；谁能真正无感融入高频工作流，成为下一代随身入口？",
                    track: .digitalHardware,
                    controversyIndex: 83,
                    sentiment: SocialSentimentDistribution(positive: 37, neutral: 25, negative: 38),
                    timelinessScore: 84,
                    tags: ["AI 硬件", "可穿戴", "形态争议"],
                    origin: .offlineFissionEngine
                )
            ]

        case .businessFinance:
            return [
                SocialTopicBrief(
                    title: "订阅制疲劳大爆发：买断制软件正在迎来反向复兴吗？",
                    summary: "从效率工具到云盘再到 AI 会员，用户的月度账单被切得支离破碎；越来越多独立开发者靠「一次买断 + BYOK 自带 API」反而跑出更高留存。",
                    track: .businessFinance,
                    controversyIndex: 89,
                    sentiment: SocialSentimentDistribution(positive: 41, neutral: 17, negative: 42),
                    timelinessScore: 85,
                    tags: ["订阅制", "SaaS 定价", "商业模式"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "一人公司月入十万的神话背后，真实存活率到底有多高？",
                    summary: "AI 把个体交付能力拉高了一个量级，但获客成本、同质化抄袭和现金流波动同样成倍放大，一人公司究竟是时代红利还是新型自由职业内卷？",
                    track: .businessFinance,
                    controversyIndex: 92,
                    sentiment: SocialSentimentDistribution(positive: 36, neutral: 18, negative: 46),
                    timelinessScore: 87,
                    tags: ["一人公司", "超级个体", "真实账本"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "消费分级时代：为什么中端品牌死得最快，两头反而赚翻？",
                    summary: "极致性价比白牌与高情绪价值溢价品牌同时跑赢大盘，卡在中间既无规模成本优势又缺品牌心智的中腰部玩家正在加速出清。",
                    track: .businessFinance,
                    controversyIndex: 81,
                    sentiment: SocialSentimentDistribution(positive: 33, neutral: 29, negative: 38),
                    timelinessScore: 80,
                    tags: ["消费趋势", "品牌战略", "商业拆解"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "工具出海卷到红海：中小团队现在做全球化还有冷启动红利吗？",
                    summary: "投放单价暴涨、支付税务合规趋严，但垂直场景高客单 B2B 与细分创作者工具依然在海外跑出惊人毛利，关键差在选品而非流量套利。",
                    track: .businessFinance,
                    controversyIndex: 78,
                    sentiment: SocialSentimentDistribution(positive: 43, neutral: 27, negative: 30),
                    timelinessScore: 81,
                    tags: ["出海商业", "冷启动", "独立开发"],
                    origin: .offlineFissionEngine
                )
            ]

        case .productivityTools:
            return [
                SocialTopicBrief(
                    title: "笔记软件迁移 5 次后醒悟：为什么越折腾知识库越不产出？",
                    summary: "从 Notion、Obsidian 到各种双链 AI 笔记，无数人把 80% 精力花在搭模板和打标签上，却忽略了「检索即输出」才是效率栈的唯一衡量标准。",
                    track: .productivityTools,
                    controversyIndex: 88,
                    sentiment: SocialSentimentDistribution(positive: 35, neutral: 19, negative: 46),
                    timelinessScore: 83,
                    tags: ["知识管理", "PKM 反思", "效率陷阱"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "本地 Markdown + AI 检索，能不能彻底替代重型云端协作套件？",
                    summary: "数据主权意识觉醒让纯文本本地优先派强势回潮，但在多人实时评审、移动端同步与富媒体交付上，极简本地流依然存在不可忽视的短板。",
                    track: .productivityTools,
                    controversyIndex: 82,
                    sentiment: SocialSentimentDistribution(positive: 49, neutral: 23, negative: 28),
                    timelinessScore: 82,
                    tags: ["本地优先", "Markdown", "RAG 检索"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "把每天 2 小时重复杂活交给自动化工作流，真省时还是天天修脚本？",
                    summary: "自动化工具演示里行云流水，但真实环境里接口变更、鉴权过期和边界异常频繁爆发，究竟哪类任务才值得自动化？",
                    track: .productivityTools,
                    controversyIndex: 79,
                    sentiment: SocialSentimentDistribution(positive: 42, neutral: 24, negative: 34),
                    timelinessScore: 78,
                    tags: ["自动化", "效率栈", "实操避坑"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "语音输入 + AI 会议纪要：为什么写字越来越慢的人反而产出更快？",
                    summary: "端侧语音转写准确率逼近实用阈值后，用嘴输出草稿再让多模型并行精修，正在悄悄改写知识工作者的内容生产节奏。",
                    track: .productivityTools,
                    controversyIndex: 75,
                    sentiment: SocialSentimentDistribution(positive: 55, neutral: 25, negative: 20),
                    timelinessScore: 84,
                    tags: ["语音流", "会议纪要", "内容提效"],
                    origin: .offlineFissionEngine
                )
            ]

        case .careerGrowth:
            return [
                SocialTopicBrief(
                    title: "AI 时代公司开始砍初级岗位，新人还有机会靠「打杂」成长吗？",
                    summary: "当写文档、做初稿、跑基础分析都能由 AI 秒级完成，传统「先执行后带队」的职级阶梯被拦腰斩断，职场新人的核心竞争力正在重写。",
                    track: .careerGrowth,
                    controversyIndex: 93,
                    sentiment: SocialSentimentDistribution(positive: 24, neutral: 18, negative: 58),
                    timelinessScore: 89,
                    tags: ["职场变革", "AI 替代", "新人破局"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "35 岁留在大厂熬职级，还是趁早搭建个人内容与产品资产？",
                    summary: "一边是越来越高的组织不确定性与隐性淘汰线，一边是副业变现的残酷幸存者偏差，职场中段人士如何设计低风险的「双轨期权」？",
                    track: .careerGrowth,
                    controversyIndex: 90,
                    sentiment: SocialSentimentDistribution(positive: 35, neutral: 20, negative: 45),
                    timelinessScore: 84,
                    tags: ["35岁危机", "职业规划", "个人资产"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "会写 Prompt 已经不值钱了：招聘方真正抢的是哪类 AI 实战人才？",
                    summary: "简历上人人都在写「精通 AI 工具」，但面试一问业务闭环、评估指标与异常处理就露馅；真正拉开薪资差距的是把 AI 嵌入真实 SOP 的能力。",
                    track: .careerGrowth,
                    controversyIndex: 84,
                    sentiment: SocialSentimentDistribution(positive: 43, neutral: 25, negative: 32),
                    timelinessScore: 85,
                    tags: ["面试求职", "AI 技能", "职场真相"],
                    origin: .offlineFissionEngine
                ),
                SocialTopicBrief(
                    title: "远程与混合办公退潮后，为什么顶尖人才反而更有议价权？",
                    summary: "部分大厂收紧全员坐班政策引发激烈争论，但掌握稀缺产出与结果导向指标的个体反而借此重构了自己的工作半径与协作方式。",
                    track: .careerGrowth,
                    controversyIndex: 79,
                    sentiment: SocialSentimentDistribution(positive: 39, neutral: 26, negative: 35),
                    timelinessScore: 77,
                    tags: ["混合办公", "职场议价", "组织管理"],
                    origin: .offlineFissionEngine
                )
            ]

        case .customKeyword:
            return buildKeywordFissionTopics(keyword: "AI 超级个体", track: .customKeyword)
        }
    }

    // MARK: - 四维爆款切入风暴（针对任意热点或一句话想法）

    /// 为指定热点选题生成完整「四维爆款切入风暴」（反常识破局派 / 硬核数据实测派 / 避坑实操清单派 / 犀利预言思辨派）。
    /// 若提供了可用 LLM Provider 且调用成功，将融合模型创意并通过本地 A/B 竞技评分器重新裁决 CTR；否则 100% 零报错回退到本地结构化风暴引擎。
    func brainstormFourDimensionAngles(
        for topic: SocialTopicBrief,
        providers: [ProviderConfig] = [],
        providerAPIKeyLoader: @Sendable (UUID) -> String? = { _ in nil }
    ) async -> [SocialTopicAngle] {
        if let candidate = Self.pickPreferredProvider(from: providers, apiKeyLoader: providerAPIKeyLoader) {
            let prompt = Self.buildFourDimensionStormPrompt(
                title: topic.title,
                summary: topic.summary,
                track: topic.track,
                customKeyword: topic.customKeyword
            )
            let system = "你是顶级社媒爆款主编与增长操盘手。请严格返回合法 JSON 数组，不要输出多余说明文字。"
            if let raw = try? await llmExecutor(prompt, system, candidate.provider, candidate.apiKey) {
                let parsed = Self.parseLLMFourDimensionAnglesJSON(
                    raw,
                    topicContext: topic.title,
                    controversyIndex: topic.controversyIndex
                )
                if parsed.count == SocialAngleArchetype.allCases.count {
                    return parsed
                }
            }
        }
        return Self.buildDeterministicFourDimensionAngles(
            topicTitle: topic.title,
            summary: topic.summary,
            track: topic.track,
            customKeyword: topic.customKeyword,
            controversyIndex: topic.controversyIndex
        )
    }

    /// 针对用户输入的「一句话想法」，即时完成争议/情绪画像评估 + 四维爆款切入风暴 + 标题 A/B 竞技评分，输出完整 `SocialTopicBrief`。
    func brainstormFromOneLineIdea(
        _ rawIdea: String,
        track: SocialCreatorTrack = .customKeyword,
        providers: [ProviderConfig] = [],
        providerAPIKeyLoader: @Sendable (UUID) -> String? = { _ in nil }
    ) async -> SocialTopicBrief {
        let cleaned = SocialTextSanitizer.cleanInlineForCard(rawIdea)
        let effectiveIdea = cleaned.isEmpty ? "普通人如何用多模型 AI 打造高复利副业" : cleaned
        let controversy = max(72, Self.estimateControversyIndex(corpus: effectiveIdea, sourceCount: 2))
        let sentiment = Self.estimateSentimentDistribution(corpus: effectiveIdea, controversy: controversy)
        let subjectCore = Self.extractSubjectCore(from: effectiveIdea, fallbackKeyword: effectiveIdea)

        let summary = "围绕创作者一句话灵感「\(effectiveIdea)」展开四维爆款拆解：分别从认知反差、量化实测、避坑清单与周期预言四个高转化切面构建差异化内容矩阵，避免同质化叙事。"
        let baseBrief = SocialTopicBrief(
            title: effectiveIdea,
            summary: summary,
            track: track,
            customKeyword: subjectCore,
            controversyIndex: controversy,
            sentiment: sentiment,
            timelinessScore: 86,
            angles: [],
            tags: Array(Set([track.shortName, "一句话风暴", String(subjectCore.prefix(10))])).sorted(),
            sources: [],
            origin: .userIdeaStorm
        )

        let angles = await brainstormFourDimensionAngles(
            for: baseBrief,
            providers: providers,
            providerAPIKeyLoader: providerAPIKeyLoader
        )

        var enriched = baseBrief
        enriched.angles = angles
        enriched.potential = ViralPotentialBreakdown.evaluate(
            controversyIndex: enriched.controversyIndex,
            timelinessScore: 86,
            sentiment: enriched.sentiment,
            sourceCount: max(2, enriched.sources.count),
            actionabilityBonus: 12
        )
        return enriched
    }

    /// 同步附加确定性四维切入角度（保证雷达扫描结果即刻自带 4 维提纲与 A/B 标题对）。
    static func attachDeterministicFourDimensionAngles(to brief: SocialTopicBrief) -> SocialTopicBrief {
        guard brief.angles.count < SocialAngleArchetype.allCases.count else { return brief }
        var updated = brief
        updated.angles = buildDeterministicFourDimensionAngles(
            topicTitle: brief.title,
            summary: brief.summary,
            track: brief.track,
            customKeyword: brief.customKeyword,
            controversyIndex: brief.controversyIndex
        )
        updated.potential = ViralPotentialBreakdown.evaluate(
            controversyIndex: updated.controversyIndex,
            timelinessScore: updated.potential.timelinessScore,
            sentiment: updated.sentiment,
            sourceCount: updated.sources.count,
            actionabilityBonus: 10
        )
        return updated
    }

    /// 确定性「四维爆款切入风暴」生成器：确保任意热点或想法都产出 4 个差异化提纲 + 经 CTR 竞技评分的 A/B 标题对。
    static func buildDeterministicFourDimensionAngles(
        topicTitle: String,
        summary: String,
        track: SocialCreatorTrack,
        customKeyword: String? = nil,
        controversyIndex: Int = 80
    ) -> [SocialTopicAngle] {
        let subject = extractSubjectCore(from: topicTitle, fallbackKeyword: customKeyword)
        let shortSubject = String(subject.prefix(14))
        let trackLabel = track.shortName

        return SocialAngleArchetype.allCases.map { archetype in
            switch archetype {
            case .contrarianBreakthrough:
                let thesis = "所有人都在按主流剧本讨论「\(shortSubject)」，但真正决定胜负的恰恰是被忽视的反向逻辑。"
                let outline = [
                    "【反差开场】先点破关于「\(shortSubject)」最流行、也最容易误导大众的一个默认共识。",
                    "【错位拆解】对比表层热闹与底层真实利益链，揭示为什么多数人越努力跟风反而越容易掉队。",
                    "【关键案例】举 1 个反常识逆袭样本，说明换一个切入视角如何把红海做成蓝海。",
                    "【互动收口】抛出一句高争议站队问题，引导评论区围绕「\(shortSubject)」激烈辩论。"
                ]
                let pair = SocialHeadlineABCompetitor.compete(
                    headlineA: "都在吹「\(shortSubject)」，为什么我反而劝你先冷静 7 天？",
                    headlineB: "关于「\(shortSubject)」的一点深度思考和个人观点",
                    topicContext: topicTitle,
                    archetype: archetype
                )
                let engagement = min(98, max(70, (controversyIndex + pair.winner.ctrScore) / 2 + 4))
                return SocialTopicAngle(
                    archetype: archetype,
                    thesis: thesis,
                    outlinePoints: outline,
                    targetPlatforms: archetype.defaultPlatforms,
                    titlePair: pair,
                    estimatedEngagementScore: engagement
                )

            case .hardcoreBenchmark:
                let thesis = "不谈情绪只摊数据：用 3 组可复现指标与成本账本，给「\(shortSubject)」做一次硬核实测体检。"
                let outline = [
                    "【测试口径】公开针对「\(shortSubject)」设计的 3 项核心对照指标（效率、成本、稳定度）。",
                    "【实测对比】用同一任务横向跑出真实耗时与花费账单，拆穿宣传口径与体感落差。",
                    "【边界暴露】坦诚展示 2 个最容易翻车的压力测试场景，直接拉满内容公信力。",
                    "【结论象限】按预算与高频需求画出一张决策矩阵，告诉读者什么条件下值得入手/投入。"
                ]
                let pair = SocialHeadlineABCompetitor.compete(
                    headlineA: "深度实测 14 天：拆完「\(shortSubject)」3 笔隐性账单，结果出乎意料",
                    headlineB: "「\(shortSubject)」真实体验对比：4 组核心数据告诉你值不值得投入",
                    topicContext: topicTitle,
                    archetype: archetype
                )
                let engagement = min(97, max(68, (controversyIndex + pair.winner.ctrScore) / 2 + 2))
                return SocialTopicAngle(
                    archetype: archetype,
                    thesis: thesis,
                    outlinePoints: outline,
                    targetPlatforms: archetype.defaultPlatforms,
                    titlePair: pair,
                    estimatedEngagementScore: engagement
                )

            case .pitfallChecklist:
                let thesis = "把「\(shortSubject)」浓缩成一张拿来就能用的 5 步避坑清单，帮普通人少交 90% 的试错学费。"
                let outline = [
                    "【高频雷区】先列出新手切入「\(shortSubject)」最容易血亏的 3 个典型误区与止损红线。",
                    "【极简 SOP】拆成 5 步最小可执行流程，每一步标明耗时、工具与验收标准。",
                    "【避坑模板】附上一套可直接抄作业的判断 Checklist（满足 3 项再行动）。",
                    "【收藏钩子】总结一页速查卡，在结尾引导点赞收藏并按自身情况对号入座。"
                ]
                let pair = SocialHeadlineABCompetitor.compete(
                    headlineA: "别再瞎折腾「\(shortSubject)」！90% 新手踩过的 5 个大坑（附避坑清单）",
                    headlineB: "「\(shortSubject)」新手实操指南：3 步跑通首轮验证少走弯路",
                    topicContext: topicTitle,
                    archetype: archetype
                )
                let engagement = min(98, max(72, (controversyIndex + pair.winner.ctrScore) / 2 + 5))
                return SocialTopicAngle(
                    archetype: archetype,
                    thesis: thesis,
                    outlinePoints: outline,
                    targetPlatforms: archetype.defaultPlatforms,
                    titlePair: pair,
                    estimatedEngagementScore: engagement
                )

            case .sharpPrediction:
                let thesis = "把时间线拉长到 12 个月后看「\(shortSubject)」：当下最热闹的卖点很快贬值，真正稀缺的壁垒正在转移。"
                let outline = [
                    "【周期定位】判断「\(shortSubject)」正处从尝鲜泡沫迈向淘汰出清的哪一个拐点。",
                    "【格局推演】给出 3 个可验证的 12 个月预言：谁会加速出局，谁会吃下长尾红利。",
                    "【跨界映射】对比 \(trackLabel) 历史上的同类技术/商业周期，强化预言说服力。",
                    "【前置卡位】告诉普通创作者与从业者，现在就能低成本押注的 2 个结构性机会。"
                ]
                let pair = SocialHeadlineABCompetitor.compete(
                    headlineA: "12 个月后回头看：「\(shortSubject)」即将淘汰 80% 伪玩家，3 个新趋势已成型",
                    headlineB: "从「\(shortSubject)」看未来 1 年 \(trackLabel) 格局重构：谁能笑到最后？",
                    topicContext: topicTitle,
                    archetype: archetype
                )
                let engagement = min(97, max(70, (controversyIndex + pair.winner.ctrScore) / 2 + 3))
                return SocialTopicAngle(
                    archetype: archetype,
                    thesis: thesis,
                    outlinePoints: outline,
                    targetPlatforms: archetype.defaultPlatforms,
                    titlePair: pair,
                    estimatedEngagementScore: engagement
                )
            }
        }
    }

    static func extractSubjectCore(from rawTitle: String, fallbackKeyword: String?) -> String {
        let cleaned = rawTitle
            .replacingOccurrences(of: "「", with: "")
            .replacingOccurrences(of: "」", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        if let kw = fallbackKeyword?.trimmingCharacters(in: .whitespacesAndNewlines),
           !kw.isEmpty, kw.count <= 16 {
            return kw
        }

        // 若标题含冒号/问号，优先取最具信息密度的主干段
        let delimiters: [Character] = ["：", ":", "？", "?", "—", "|"]
        for sep in delimiters {
            if let idx = cleaned.firstIndex(of: sep) {
                let left = String(cleaned[..<idx]).trimmingCharacters(in: .whitespaces)
                if left.count >= 4 && left.count <= 18 {
                    return left
                }
            }
        }
        return cleaned.isEmpty ? "热点议题" : String(cleaned.prefix(18))
    }

    private static func buildFourDimensionStormPrompt(
        title: String,
        summary: String,
        track: SocialCreatorTrack,
        customKeyword: String?
    ) -> String {
        let kwNote = customKeyword.map { "，关键词：\($0)" } ?? ""
        return """
        请针对以下社媒选题，输出严格的 4 维爆款切入方案 JSON 数组（必须依次覆盖 4 种 archetype：contrarianBreakthrough、hardcoreBenchmark、pitfallChecklist、sharpPrediction）：
        选题：\(title)
        赛道：\(track.displayName)\(kwNote)
        背景摘要：\(summary)

        JSON 数组中每个对象字段如下：
        - "archetype": "contrarianBreakthrough" | "hardcoreBenchmark" | "pitfallChecklist" | "sharpPrediction"
        - "thesis": String（一句话核心破局论点）
        - "outlinePoints": [String]（3-4条具体创作提纲）
        - "targetPlatforms": [String]（2-3个推荐平台）
        - "headlineA": String（A版爆款标题，14-28字）
        - "headlineB": String（B版对照标题，14-28字）
        """
    }

    static func parseLLMFourDimensionAnglesJSON(
        _ rawText: String,
        topicContext: String,
        controversyIndex: Int
    ) -> [SocialTopicAngle] {
        guard let data = extractJSONPayload(from: rawText) else { return [] }

        struct RawAngleItem: Decodable {
            let archetype: String
            let thesis: String
            let outlinePoints: [String]
            let targetPlatforms: [String]?
            let headlineA: String
            let headlineB: String
        }

        struct Wrapper: Decodable {
            let angles: [RawAngleItem]
        }

        let decoder = JSONDecoder()
        let items: [RawAngleItem]
        if let direct = try? decoder.decode([RawAngleItem].self, from: data) {
            items = direct
        } else if let wrapped = try? decoder.decode(Wrapper.self, from: data) {
            items = wrapped.angles
        } else {
            return []
        }

        var mapped: [SocialAngleArchetype: SocialTopicAngle] = [:]
        for item in items {
            guard let archetype = SocialAngleArchetype(rawValue: item.archetype) else { continue }
            let thesis = item.thesis.trimmingCharacters(in: .whitespacesAndNewlines)
            let outlines = item.outlinePoints
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            let a = item.headlineA.trimmingCharacters(in: .whitespacesAndNewlines)
            let b = item.headlineB.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !thesis.isEmpty, !outlines.isEmpty, !a.isEmpty, !b.isEmpty else { continue }

            let pair = SocialHeadlineABCompetitor.compete(
                headlineA: a,
                headlineB: b,
                topicContext: topicContext,
                archetype: archetype
            )
            let engagement = min(99, max(65, (controversyIndex + pair.winner.ctrScore) / 2 + 3))
            mapped[archetype] = SocialTopicAngle(
                archetype: archetype,
                thesis: thesis,
                outlinePoints: outlines,
                targetPlatforms: item.targetPlatforms,
                titlePair: pair,
                estimatedEngagementScore: engagement
            )
        }

        return SocialAngleArchetype.allCases.compactMap { mapped[$0] }
    }
}

// MARK: - 高点击率标题 A/B 竞技评分器

/// 可解释的社媒爆款标题 CTR 吸引力 A/B 竞技评分器（纯函数，支持 100% 离线确定性评测）。
enum SocialHeadlineABCompetitor {

    /// 对两个候选标题进行 CTR 吸引力 A/B 竞技打分并自动标出胜出方案。
    static func compete(
        headlineA: String,
        headlineB: String,
        topicContext: String = "",
        archetype: SocialAngleArchetype
    ) -> ViralTitleABPair {
        let candidateA = scoreHeadline(
            headlineA,
            variantLabel: "A",
            topicContext: topicContext,
            archetype: archetype
        )
        let candidateB = scoreHeadline(
            headlineB,
            variantLabel: "B",
            topicContext: topicContext,
            archetype: archetype
        )
        return ViralTitleABPair(variantA: candidateA, variantB: candidateB)
    }

    /// 评估单条标题的 CTR 吸引力预估分（1...100）与命中钩子因子。
    static func scoreHeadline(
        _ rawHeadline: String,
        variantLabel: String = "A",
        topicContext: String = "",
        archetype: SocialAngleArchetype
    ) -> ViralTitleCandidate {
        let headline = rawHeadline.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !headline.isEmpty else {
            return ViralTitleCandidate(
                variantLabel: variantLabel,
                headline: "未命名标题",
                ctrScore: 10,
                hookTags: ["内容为空"],
                rationale: "标题为空，缺少基础信息钩子。"
            )
        }

        var score = 48
        var tags: [String] = []
        var reasons: [String] = []

        // 1. 信息流黄金视距长度（12~28字最适合社媒卡片两行内完整曝光）
        let len = headline.count
        if (12...28).contains(len) {
            score += 12
            tags.append("黄金字数")
            reasons.append("字数落在 \(len) 字信息流黄金区")
        } else if (9...36).contains(len) {
            score += 6
            tags.append("适中篇幅")
        } else {
            score -= 8
            reasons.append(len < 9 ? "标题偏短缺少信息密度" : "标题偏长易在移动端被截断")
        }

        // 2. 具体数字锚点（显著拉升点击预期与确定性）
        if containsConcreteNumber(headline) {
            score += 11
            tags.append("数字锚点")
            reasons.append("含具体量化数字增强可信度")
        }

        // 3. 反差冲突与好奇心缺口
        let contrastHooks = [
            "居然", "真相", "为什么", "别再", "反而", "竟然", "没想到", "其实",
            "被低估", "智商税", "出乎意料", "劝你", "到底", "为什么越", "真刚需", "伪"
        ]
        if contrastHooks.contains(where: { headline.contains($0) }) {
            score += 10
            tags.append("反差悬念")
            reasons.append("具备认知反差或提问悬念")
        }

        // 4. 强痛点与利益驱动词
        let painHooks = [
            "避坑", "翻车", "血亏", "踩坑", "大坑", "实测", "账单", "成本",
            "淘汰", "裁员", "省时", "清单", "指南", "闭环", "少走弯路", "重构", "趋势", "红利"
        ]
        if painHooks.contains(where: { headline.contains($0) }) {
            score += 9
            tags.append("痛点利害")
            reasons.append("直击受众利害或实操收益")
        }

        // 5. 切入角度人格契合度
        let archetypeKeywords: [String]
        switch archetype {
        case .contrarianBreakthrough:
            archetypeKeywords = ["反而", "冷静", "真相", "别再", "吹", "反常识", "错", "劝你"]
        case .hardcoreBenchmark:
            archetypeKeywords = ["实测", "数据", "对比", "账单", "拆完", "指标", "跑分", "测试"]
        case .pitfallChecklist:
            archetypeKeywords = ["避坑", "清单", "大坑", "新手", "步骤", "闭环", "指南", "实操", "防踩雷"]
        case .sharpPrediction:
            archetypeKeywords = ["年后", "个月后", "趋势", "淘汰", "洗牌", "格局", "未来", "预言", "笑到最后"]
        }
        if archetypeKeywords.contains(where: { headline.contains($0) }) {
            score += 8
            tags.append("角度契合")
        }

        // 6. 视觉停顿标点节奏（适度分隔提升扫读速度，过度感叹扣分）
        let hasRhythmPunctuation = headline.contains("：") || headline.contains(":")
            || headline.contains("？") || headline.contains("?")
            || headline.contains("！") || headline.contains("｜")
        let excessiveBang = headline.contains("!!!") || headline.contains("！！！") || headline.contains("???")
        if excessiveBang {
            score -= 7
            reasons.append("过度感叹号易触发营销疲劳")
        } else if hasRhythmPunctuation {
            score += 4
            tags.append("视觉节奏")
        }

        // 7. 与原话题核心词关联度
        if !topicContext.isEmpty {
            let topicTokens = SocialHotTopicRadarService.similarityTokens(for: topicContext)
            let headlineTokens = SocialHotTopicRadarService.similarityTokens(for: headline)
            if !topicTokens.intersection(headlineTokens).isEmpty {
                score += 4
            }
        }

        // 8. 泛泛平淡表述惩罚
        let genericFluff = ["一点思考", "个人观点", "随便聊聊", "简单说说", "关于", "浅谈"]
        let fluffHits = genericFluff.filter { headline.contains($0) }.count
        if fluffHits > 0 {
            score -= fluffHits * 7
            reasons.append("含平淡泛化词降低了点击紧迫感")
        }

        let finalScore = min(99, max(15, score))
        if tags.isEmpty {
            tags.append("平稳叙事")
        }
        let rationale = reasons.isEmpty
            ? "结构清晰，适合信息流稳健曝光。"
            : reasons.prefix(2).joined(separator: "；")

        return ViralTitleCandidate(
            variantLabel: variantLabel,
            headline: headline,
            ctrScore: finalScore,
            hookTags: Array(tags.prefix(3)),
            rationale: rationale
        )
    }

    private static func containsConcreteNumber(_ text: String) -> Bool {
        if text.unicodeScalars.contains(where: { CharacterSet.decimalDigits.contains($0) }) {
            return true
        }
        let cnNumberHooks = ["三个", "五个", "十个", "三天", "七天", "十倍", "百倍", "九成"]
        return cnNumberHooks.contains { text.contains($0) }
    }
}

// MARK: - 选题灵感库本地 JSON 持久化存储

/// 高潜社媒选题本地 JSON 灵感收藏库（默认写入 `Platform.syncedDataDir/social_topic_bookmarks.json`，支持注入自定义 URL 供隔离单测）。
@MainActor
final class SocialTopicBookmarkStore {
    static let shared = SocialTopicBookmarkStore()

    private let fileURL: URL
    private(set) var items: [SocialTopicBrief] = []

    init(fileURL: URL? = nil) {
        self.fileURL = fileURL ?? Platform.syncedDataDir.appendingPathComponent("social_topic_bookmarks.json")
        reload()
    }

    /// 当前持久化文件绝对路径。
    var storageURL: URL { fileURL }

    /// 从本地 JSON 文件重新加载已收藏选题。
    func reload() {
        guard let data = try? Data(contentsOf: fileURL) else {
            items = []
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let decoded = try? decoder.decode([SocialTopicBrief].self, from: data) {
            items = decoded.map { item in
                var copy = item
                copy.isBookmarked = true
                return copy
            }
        } else {
            items = []
        }
    }

    /// 原子写入本地 JSON 文件。
    @discardableResult
    func persist() -> Bool {
        do {
            try FileManager.default.createDirectory(
                at: fileURL.deletingLastPathComponent(),
                withIntermediateDirectories: true
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            let data = try encoder.encode(items)
            try data.write(to: fileURL, options: .atomic)
            return true
        } catch {
            return false
        }
    }

    func contains(_ topic: SocialTopicBrief) -> Bool {
        let normalizedTitle = Self.normalizeTitle(topic.title)
        return items.contains { $0.id == topic.id || Self.normalizeTitle($0.title) == normalizedTitle }
    }

    /// 收藏或更新选题并落盘。
    func bookmark(_ topic: SocialTopicBrief) {
        var copy = topic
        copy.isBookmarked = true
        let normalizedTitle = Self.normalizeTitle(copy.title)
        items.removeAll { $0.id == copy.id || Self.normalizeTitle($0.title) == normalizedTitle }
        items.insert(copy, at: 0)
        persist()
    }

    /// 切换收藏状态，返回切换后是否处于已收藏状态。
    @discardableResult
    func toggle(_ topic: SocialTopicBrief) -> Bool {
        let normalizedTitle = Self.normalizeTitle(topic.title)
        if let idx = items.firstIndex(where: { $0.id == topic.id || Self.normalizeTitle($0.title) == normalizedTitle }) {
            items.remove(at: idx)
            persist()
            return false
        } else {
            bookmark(topic)
            return true
        }
    }

    func remove(id: UUID) {
        items.removeAll { $0.id == id }
        persist()
    }

    func clear() {
        items.removeAll()
        persist()
    }

    private static func normalizeTitle(_ title: String) -> String {
        title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

// MARK: - 社媒选题 Markdown 简报一键导出器

/// 将单条热点选题或整组收藏灵感库导出为结构化 Markdown 简报（支持剪贴板直贴与 `.md` 文件落盘）。
enum SocialTopicBriefExporter {

    /// 生成单条选题的完整 Markdown 简报文本。
    static func renderMarkdownBrief(
        for topic: SocialTopicBrief,
        selectedAngle: SocialTopicAngle? = nil
    ) -> String {
        var lines: [String] = []
        lines.append("# \(topic.title)")
        lines.append("")
        lines.append("> **赛道**：\(topic.track.displayName)\(topic.customKeyword.map { "（关键词：\($0)）" } ?? "") ｜ **来源模式**：\(topic.origin.badgeLabel) ｜ **捕获时间**：\(formattedTimestamp(topic.capturedAt))")
        lines.append("")

        lines.append("## 一、爆款潜力与舆论画像")
        lines.append("")
        lines.append("| 评估维度 | 得分 / 指标 | 说明 |")
        lines.append("| :--- | :---: | :--- |")
        lines.append("| 综合爆款潜力 | **\(topic.potential.overallScore) / 100** | \(topic.potential.tier.label) |")
        lines.append("| 争议指数 | \(topic.controversyIndex) / 100 | 决定评论区站队与互动裂变 |")
        lines.append("| 时效热度 | \(topic.potential.timelinessScore) / 100 | 热点冷启动与自然推荐窗口 |")
        lines.append("| 情绪张力 | \(topic.potential.emotionalTensionScore) / 100 | 极化指数 \(topic.sentiment.polarizationScore)（\(topic.sentiment.dominantTone.displayName)） |")
        lines.append("| 实操收藏价值 | \(topic.potential.actionabilityScore) / 100 | 长尾收藏率与关注转化潜力 |")
        lines.append("")
        lines.append("- **情绪极性分布**：\(topic.sentiment.summaryLine)")
        if !topic.tags.isEmpty {
            lines.append("- **核心标签**：\(topic.tags.map { "`#\($0)`" }.joined(separator: " "))")
        }
        lines.append("")
        lines.append("### 话题核心摘要")
        lines.append(topic.summary)
        lines.append("")

        lines.append("## 二、四维爆款切入风暴与标题 A/B 竞技")
        lines.append("")
        let anglesToRender = topic.angles.isEmpty
            ? SocialHotTopicRadarService.buildDeterministicFourDimensionAngles(
                topicTitle: topic.title,
                summary: topic.summary,
                track: topic.track,
                customKeyword: topic.customKeyword,
                controversyIndex: topic.controversyIndex
            )
            : topic.angles

        for (idx, angle) in anglesToRender.enumerated() {
            let preferredMark = (selectedAngle?.id == angle.id) ? " ⭐（当前首选）" : ""
            lines.append("### \(idx + 1). \(angle.archetype.displayName)\(preferredMark)")
            lines.append("- **核心立意**：\(angle.thesis)")
            lines.append("- **预计互动分**：\(angle.estimatedEngagementScore) / 100 ｜ **推荐平台**：\(angle.targetPlatforms.joined(separator: "、"))")
            lines.append("- **创作提纲**：")
            for (step, point) in angle.outlinePoints.enumerated() {
                lines.append("  \(step + 1). \(point)")
            }
            let a = angle.titlePair.variantA
            let b = angle.titlePair.variantB
            lines.append("- **标题 A/B CTR 竞技（\(angle.titlePair.winnerVariant) 版胜出，领先 +\(angle.titlePair.scoreDelta) 分）**：")
            lines.append("  - **方案 A**（CTR \(a.ctrScore)\(a.isRecommendedWinner ? " · 胜出" : "")）：\(a.headline)")
            lines.append("  - **方案 B**（CTR \(b.ctrScore)\(b.isRecommendedWinner ? " · 胜出" : "")）：\(b.headline)")
            lines.append("")
        }

        if !topic.sources.isEmpty {
            lines.append("## 三、实时聚合参考来源")
            lines.append("")
            for (idx, src) in topic.sources.enumerated() {
                lines.append("\(idx + 1). [\(src.title)](\(src.url))（\(src.engineName)）")
            }
            lines.append("")
        }

        lines.append("## 附：多模型议会深聊指令")
        lines.append("")
        lines.append("```text")
        lines.append(topic.buildCouncilLaunchPrompt(selectedAngle: selectedAngle))
        lines.append("```")
        return lines.joined(separator: "\n")
    }

    /// 将多条已收藏选题汇总导出为一份完整 Markdown 选题池简报。
    static func renderMarkdownCollection(
        _ topics: [SocialTopicBrief],
        title: String = "Kown 社媒热点选题灵感简报"
    ) -> String {
        var lines: [String] = []
        lines.append("# \(title)")
        lines.append("")
        lines.append("> 共收录 **\(topics.count)** 条高潜选题 ｜ 生成时间：\(formattedTimestamp(Date()))")
        lines.append("")

        if topics.isEmpty {
            lines.append("_当前尚未收藏任何选题。_")
            return lines.joined(separator: "\n")
        }

        lines.append("## 选题总览榜单")
        lines.append("")
        lines.append("| # | 选题 | 赛道 | 潜力评级 | 争议 | 最佳 CTR 标题 |")
        lines.append("| :-: | :--- | :--- | :---: | :---: | :--- |")
        for (idx, topic) in topics.enumerated() {
            let safeTitle = topic.title.replacingOccurrences(of: "|", with: "｜")
            let safeHeadline = topic.bestHeadline.replacingOccurrences(of: "|", with: "｜")
            lines.append("| \(idx + 1) | \(safeTitle) | \(topic.track.shortName) | \(topic.potential.tier.shortBadge) (\(topic.potential.overallScore)) | \(topic.controversyIndex) | \(safeHeadline) |")
        }
        lines.append("")
        lines.append("---")
        lines.append("")

        for topic in topics {
            lines.append(renderMarkdownBrief(for: topic))
            lines.append("")
            lines.append("---")
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// 将单条选题 Markdown 简报落盘到本地 `.md` 文件并返回文件路径。
    @discardableResult
    static func exportMarkdownFile(
        for topic: SocialTopicBrief,
        selectedAngle: SocialTopicAngle? = nil,
        to directory: URL? = nil
    ) throws -> URL {
        let targetDir = directory ?? Platform.userDocumentsDir
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let slug = sanitizedFilenameSlug(topic.title, fallback: "social-topic-brief")
        let fileURL = targetDir.appendingPathComponent("\(slug).md")
        let content = renderMarkdownBrief(for: topic, selectedAngle: selectedAngle)
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL
    }

    /// 将整组选题灵感库导出为单个 `.md` 文件并返回文件路径。
    @discardableResult
    static func exportMarkdownCollectionFile(
        _ topics: [SocialTopicBrief],
        title: String = "Kown 社媒热点选题灵感简报",
        to directory: URL? = nil
    ) throws -> URL {
        let targetDir = directory ?? Platform.userDocumentsDir
        try FileManager.default.createDirectory(at: targetDir, withIntermediateDirectories: true)
        let stamp = filenameTimestamp(Date())
        let fileURL = targetDir.appendingPathComponent("kown-social-radar-\(stamp).md")
        let content = renderMarkdownCollection(topics, title: title)
        try content.write(to: fileURL, atomically: true, encoding: .utf8)
        return fileURL
    }

    private static func sanitizedFilenameSlug(_ raw: String, fallback: String) -> String {
        let forbidden = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let stripped = raw
            .components(separatedBy: forbidden)
            .joined(separator: "-")
            .replacingOccurrences(of: " ", with: "-")
            .trimmingCharacters(in: CharacterSet(charactersIn: "-_. "))
        let prefix = String(stripped.prefix(36))
        return prefix.isEmpty ? fallback : prefix
    }

    private static func formattedTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "zh_CN")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"
        return formatter.string(from: date)
    }

    private static func filenameTimestamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: date)
    }
}


