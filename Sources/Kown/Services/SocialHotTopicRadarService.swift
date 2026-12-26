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
            )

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
                )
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
        )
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
                .map { $0.snippet.trimmingCharacters(in: .whitespacesAndNewlines) }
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
        var title = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        // 剥离站点后缀（如 " - 知乎" / " | 36氪" / " _ 少数派"）
        let separators = [" - ", " | ", " — ", " _ ", " – "]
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
        return jaccard >= 0.40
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
            let title = item.title.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = item.summary.trimmingCharacters(in: .whitespacesAndNewlines)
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
        let trimmedKeyword = customKeyword?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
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
                summary: "围绕「\(keyword)」的讨论迅速两极化：支持者认为它正在重构行业效率底盘，质疑者则指出多数普通人买单后 7 天即吃灰，真正的分水岭在于高频场景闭环。",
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
}
