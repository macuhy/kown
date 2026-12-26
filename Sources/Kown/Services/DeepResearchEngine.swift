import Foundation

/// 深度研究检索源范围。
enum ResearchSourceScope: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 公网检索 + 本地知识库（LocalRAG）双源融合。
    case hybrid
    /// 仅使用公网搜索（Firecrawl）。
    case webOnly
    /// 仅使用本地知识库（LocalRAG，完全离线可用）。
    case localOnly

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .hybrid:    return "公网 + 本地知识库"
        case .webOnly:   return "仅公网检索"
        case .localOnly: return "仅本地知识库"
        }
    }

    var symbolName: String {
        switch self {
        case .hybrid:    return "globe.badge.chevron.backward"
        case .webOnly:   return "globe"
        case .localOnly: return "books.vertical"
        }
    }

    var includesWeb: Bool { self == .hybrid || self == .webOnly }
    var includesLocal: Bool { self == .hybrid || self == .localOnly }
}

/// 可编辑的深度研究计划（由 `DeepResearchEngine.generatePlan` 产出，
/// 经 `DeepResearchPlanCardView` 编辑确认后交给 `DeepResearchEngine.run(plan:systemPrompt:)` 执行）。
struct ResearchPlan: Identifiable, Codable, Hashable, Sendable {
    struct SubQuestion: Identifiable, Codable, Hashable, Sendable {
        let id: UUID
        var text: String
        var enabled: Bool

        init(id: UUID = UUID(), text: String, enabled: Bool = true) {
            self.id = id
            self.text = text
            self.enabled = enabled
        }
    }

    let id: UUID
    var question: String
    var subQuestions: [SubQuestion]
    var sourceScope: ResearchSourceScope
    /// 可选：绑定的本地知识库资料夹 ID。
    var knowledgeFolderID: UUID?
    /// 可选：异构审稿模型 ID（用于缺口核查与终稿交叉审校）。
    var reviewerProviderID: UUID?
    /// 研究最大轮数（1...5）。
    var maxRounds: Int
    /// 指定了异构审稿模型时，是否在报告完成后追加交叉审校意见。
    var enableHeterogeneousReview: Bool

    init(id: UUID = UUID(),
         question: String,
         subQuestions: [SubQuestion],
         sourceScope: ResearchSourceScope = .hybrid,
         knowledgeFolderID: UUID? = nil,
         reviewerProviderID: UUID? = nil,
         maxRounds: Int = DeepResearchEngine.maxRounds,
         enableHeterogeneousReview: Bool = true) {
        self.id = id
        self.question = question
        self.subQuestions = subQuestions
        self.sourceScope = sourceScope
        self.knowledgeFolderID = knowledgeFolderID
        self.reviewerProviderID = reviewerProviderID
        self.maxRounds = max(1, min(DeepResearchEngine.maxRounds, maxRounds))
        self.enableHeterogeneousReview = enableHeterogeneousReview
    }

    /// 所有勾选启用且非空的子问题文本。
    var activeQuestions: [String] {
        subQuestions
            .filter(\.enabled)
            .map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }
}

/// 深度研究引擎(Direct 模式的「深度研究」子模式)。
///
/// 编排「大纲计划 → 本地知识库 + 公网融合搜索 → 抓取正文 → 有界并发提炼 → 缺口自查 → 再检索 → 综合报告 → 异构审校」的多轮循环,
/// 最终综合成带小节结构、引用角标 [n] 与参考文献列表的长报告。设计原则:**最大化复用现有积木**——
/// - 搜索/抓取走 `FirecrawlClient`(与 web_search 工具同一条管线);
/// - 本地文档检索走 `LocalRAG.retrieveDetailed`,并与系统提示词全链路透传到大纲、提炼与缺口自查阶段;
/// - 进度以 `ToolStep` 写进 `ResponseState.toolSteps`,由 `AgentStepsView` 按轮渲染成步骤树;
/// - 来源以 `SourceRef` 上报(顺序即引用编号),正文 [n] 角标由 `citationLinkified` 点击直达;
/// - 每轮子问题以有界并发（默认最多 3 路）执行，显著缩短深度研究总耗时。
@MainActor
final class DeepResearchEngine {
    typealias Redactor = (ProviderConfig, inout String, inout ChatOptions) -> PIIRedactor.StreamingRestorer?

    /// 可注入的 LLM 文本生成闭包（生产默认走 `ProviderRegistry.client`，单测可无网注入）。
    typealias LLMInvoker = @Sendable (
        _ config: ProviderConfig,
        _ apiKey: String,
        _ prompt: String,
        _ system: String?,
        _ temperature: Double?,
        _ onText: @escaping @Sendable (String) -> Void,
        _ onReasoning: @escaping @Sendable (String) -> Void,
        _ onUsage: @escaping @Sendable (Int, Int, Int) -> Void
    ) async throws -> String

    /// 可注入的公网搜索闭包。
    typealias WebSearcher = @Sendable (_ query: String, _ limit: Int) async throws -> [FirecrawlSearchHit]
    /// 可注入的网页抓取闭包。
    typealias WebScraper = @Sendable (_ url: String) async throws -> FirecrawlScrape
    /// 可注入的本地知识库检索闭包。
    typealias LocalRetriever = @Sendable (_ query: String, _ folder: KnowledgeFolder, _ topK: Int) async -> [LocalRAG.RetrievedChunk]

    /// 异构审校模型配置（与主研究模型不同厂商/模型时可发现单模型盲区）。
    struct ReviewerConfig: Sendable {
        let config: ProviderConfig
        let apiKey: String
    }

    // MARK: - 可调常量

    /// 研究轮数上限(第 1 轮 = 大纲子问题,之后每轮 = 上一轮自查出的缺口)。
    nonisolated static let maxRounds = 5
    /// 大纲最多拆几个子问题(提示词与解析端共用)。
    nonisolated static let maxSubQuestions = 6
    /// 每轮缺口自查最多补几个新子问题(防发散)。
    nonisolated static let maxGapQuestions = 3
    /// 每个子问题最多抓几个公网来源正文。
    nonisolated static let sourcesPerSubQuestion = 3
    /// 每个子问题最多融合几块本地知识库片段。
    nonisolated static let localChunksPerSubQuestion = 3
    /// 每次搜索取几条候选结果。
    nonisolated static let searchLimit = 5
    /// 单个来源正文截断长度(字符),控制提炼调用的 token 开销。
    nonisolated static let maxScrapeChars = 5000
    /// 全程来源数量封顶(参考文献不至于失控)。
    nonisolated static let maxTotalSources = 24
    /// 每轮子问题研究的有界并发上限（最多 3 路并发）。
    nonisolated static let defaultMaxConcurrency = 3

    // MARK: - 依赖

    private let provider: ProviderConfig
    private let apiKey: String
    private let web: WebSearchSession?
    /// 可选本地知识库资料夹（融合 LocalRAG 分块检索）。
    private let knowledgeFolder: KnowledgeFolder?
    /// 可选异构审稿模型。
    private let reviewer: ReviewerConfig?
    /// 默认检索源范围。
    private let defaultSourceScope: ResearchSourceScope
    /// 有界并发数（1...3）。
    private let maxConcurrency: Int
    /// 直播状态:大纲/报告流进 `text`,步骤进 `toolSteps`,token 累加进 usage 字段。
    private let state: ResponseState
    /// 新来源上报(已全局去重、顺序即引用编号),由调用方并入 liveSources / state.sources。
    private let onSources: ([SourceRef]) -> Void
    /// 步骤状态上报,供 AgentRunStore 等长期运行记录同步进度。
    private let onStep: (ToolStep) -> Void
    /// 复用主发送链路的 PII 出站脱敏/流式还原策略。
    private let redactor: Redactor?
    private let llmInvoker: LLMInvoker?
    private let webSearcher: WebSearcher?
    private let webScraper: WebScraper?
    private let localRetriever: LocalRetriever?

    /// 全局编号的来源列表(index + 1 = 引用编号 [n]),与上报给 UI 的顺序严格一致。
    private var sources: [SourceRef] = []
    /// 已访问过的 URL(跨轮去重,避免重复抓同一页)。
    private var visitedURLs: Set<String> = []
    /// 每个子问题提炼出的研究笔记(含 [n] 角标),综合报告的唯一事实来源。
    private var notes: [(question: String, digest: String)] = []

    init(provider: ProviderConfig,
         apiKey: String,
         web: WebSearchSession?,
         state: ResponseState,
         onSources: @escaping ([SourceRef]) -> Void,
         onStep: @escaping (ToolStep) -> Void = { _ in },
         redactor: Redactor? = nil,
         knowledgeFolder: KnowledgeFolder? = nil,
         reviewer: ReviewerConfig? = nil,
         sourceScope: ResearchSourceScope? = nil,
         maxConcurrency: Int = DeepResearchEngine.defaultMaxConcurrency,
         llmInvoker: LLMInvoker? = nil,
         webSearcher: WebSearcher? = nil,
         webScraper: WebScraper? = nil,
         localRetriever: LocalRetriever? = nil) {
        self.provider = provider
        self.apiKey = apiKey
        self.web = web
        self.state = state
        self.onSources = onSources
        self.onStep = onStep
        self.redactor = redactor
        self.knowledgeFolder = knowledgeFolder
        self.reviewer = reviewer
        if let sourceScope {
            self.defaultSourceScope = sourceScope
        } else if knowledgeFolder != nil && web == nil && webSearcher == nil {
            self.defaultSourceScope = .localOnly
        } else {
            self.defaultSourceScope = .hybrid
        }
        self.maxConcurrency = max(1, min(Self.defaultMaxConcurrency, maxConcurrency))
        self.llmInvoker = llmInvoker
        self.webSearcher = webSearcher
        self.webScraper = webScraper
        self.localRetriever = localRetriever
    }

    // MARK: - 阶段一拆分：可编辑研究计划

    /// 仅生成可编辑的研究计划（拆解 3–6 个子问题），不触发抓取与报告生成；
    /// 自动透传 `systemPrompt` 并融合本地知识库（`LocalRAG`）相关上下文，避免规划阶段断联。
    func generatePlan(
        question: String,
        systemPrompt: String = "",
        sourceScope: ResearchSourceScope? = nil,
        reviewerProviderID: UUID? = nil
    ) async throws -> ResearchPlan {
        let scope = sourceScope ?? defaultSourceScope
        let effectiveSystem = await buildEffectiveSystemPrompt(
            baseSystemPrompt: systemPrompt,
            query: question,
            sourceScope: scope
        )
        let subs = try await makeOutline(
            question: question,
            systemPrompt: effectiveSystem,
            appendToState: false
        )
        return ResearchPlan(
            question: question,
            subQuestions: subs.map { ResearchPlan.SubQuestion(text: $0, enabled: true) },
            sourceScope: scope,
            knowledgeFolderID: knowledgeFolder?.id,
            reviewerProviderID: reviewerProviderID ?? reviewer?.config.id,
            maxRounds: Self.maxRounds,
            enableHeterogeneousReview: (reviewerProviderID ?? reviewer?.config.id) != nil
        )
    }

    // MARK: - 主流程

    /// 跑完整个深度研究循环（向后兼容入口：自动生成大纲并执行）。
    /// 返回的 error 非 nil 表示失败/取消(报告可能不完整);
    /// 产出的文本已经流式写进 `state.text`(大纲 → 报告 → 可选异构审校 → 参考文献)。
    func run(question: String, systemPrompt: String) async -> (sources: [SourceRef], error: String?) {
        do {
            let plan = try await generatePlan(question: question, systemPrompt: systemPrompt)
            return await run(plan: plan, systemPrompt: systemPrompt)
        } catch is CancellationError {
            return (sources, "已取消")
        } catch {
            return (sources, "深度研究失败:\(error.localizedDescription)")
        }
    }

    /// 按用户确认/编辑后的 `ResearchPlan` 执行完整深度研究。
    func run(
        plan: ResearchPlan,
        systemPrompt: String = "",
        reviewerOverride: ReviewerConfig? = nil
    ) async -> (sources: [SourceRef], error: String?) {
        do {
            let effectiveReviewer = reviewerOverride ?? reviewer
            let scope = plan.sourceScope
            let effectiveSystem = await buildEffectiveSystemPrompt(
                baseSystemPrompt: systemPrompt,
                query: plan.question,
                sourceScope: scope
            )

            // 1) 写入已确认的研究大纲进正文
            var pending = plan.activeQuestions
            if pending.isEmpty {
                pending = [plan.question]
            }
            pending = Array(pending.prefix(Self.maxSubQuestions))
            var outline = "## 研究大纲\n\n"
            for (i, s) in pending.enumerated() { outline += "\(i + 1). \(s)\n" }
            state.append(outline)

            // 2) 逐轮有界并发研究（每轮最多 3 路并发）：本地 RAG + 公网搜索 → 抓取 → 提炼；轮末自查缺口。
            let roundCap = max(1, min(Self.maxRounds, plan.maxRounds))
            var round = 0
            while !pending.isEmpty && round < roundCap {
                try Task.checkCancellation()
                try await researchBatch(
                    subQuestions: pending,
                    round: round,
                    systemPrompt: effectiveSystem,
                    sourceScope: scope
                )
                round += 1
                // 已到最后一轮或来源触顶就不再自查。
                guard round < roundCap, sources.count < Self.maxTotalSources else { break }
                pending = try await findGaps(
                    question: plan.question,
                    round: round - 1,
                    systemPrompt: effectiveSystem,
                    reviewer: plan.enableHeterogeneousReview ? effectiveReviewer : nil
                )
            }

            // 3) 综合报告:小节结构 + [n] 角标,流式写进 state.text
            try await synthesizeReport(
                question: plan.question,
                systemPrompt: effectiveSystem,
                round: max(0, round - 1)
            )

            // 4) 可选异构模型审校：用不同模型核对事实一致性、指出遗漏风险与补充视角
            if plan.enableHeterogeneousReview, let activeReviewer = effectiveReviewer, !notes.isEmpty {
                try await reviewReport(
                    question: plan.question,
                    systemPrompt: effectiveSystem,
                    reviewer: activeReviewer,
                    round: max(0, round - 1)
                )
            }

            // 5) 参考文献程序化追加保证编号一致
            appendReferences()
            return (sources, nil)
        } catch is CancellationError {
            return (sources, "已取消")
        } catch {
            return (sources, "深度研究失败:\(error.localizedDescription)")
        }
    }

    // MARK: - 本地知识库与系统提示词融合

    /// 构建全阶段透传的系统提示词：保留调用方传入的 `systemPrompt`（含会话人设/已注入上下文），
    /// 若绑定了本地知识库且当前检索范围包含本地，额外检索与总问题最相关的文档摘要作为规划/查缺背景。
    private func buildEffectiveSystemPrompt(
        baseSystemPrompt: String,
        query: String,
        sourceScope: ResearchSourceScope
    ) async -> String? {
        var sections: [String] = []
        let trimmedBase = baseSystemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedBase.isEmpty {
            sections.append(trimmedBase)
        }

        if sourceScope.includesLocal, let folder = knowledgeFolder, !folder.docs.isEmpty {
            let chunks = await retrieveLocalChunks(query: query, folder: folder, topK: 4)
            if !chunks.isEmpty {
                let preview = chunks.enumerated().map { idx, chunk in
                    let pageTag = chunk.page.map { " 第 \($0) 页" } ?? ""
                    return "[本地参考 \(idx + 1)] 《\(chunk.docName)\(pageTag)》\n\(String(chunk.text.prefix(600)))"
                }.joined(separator: "\n\n")
                sections.append("""
                【本地知识库上下文（\(folder.name)）】
                以下是本地资料库中与当前研究主题相关的片段，请在拆解大纲、提炼笔记与缺口自查时充分结合这些内部资料，优先核对并补充其中未覆盖的信息：
                \(preview)
                """)
            }
        }

        let merged = sections.joined(separator: "\n\n")
        return merged.isEmpty ? nil : merged
    }

    // MARK: - 阶段一:研究大纲

    /// 让模型把研究问题拆成 3-6 个可检索的子问题；透传 `systemPrompt` 避免丢失本地知识库上下文。
    private func makeOutline(
        question: String,
        systemPrompt: String?,
        appendToState: Bool
    ) async throws -> [String] {
        let step = beginStep(round: 0, tool: "research_outline", args: String(question.prefix(60)))
        let prompt = """
        你是一名严谨的研究助理。请把下面的研究问题拆解成 \(Self.maxSubQuestions) 个以内(至少 3 个)\
        相互独立、可分别拿去检索的子问题。
        只输出一个 JSON 字符串数组(每个元素是一个子问题),不要输出任何其他文字或代码块标记。

        研究问题:\(question)
        """
        let raw = try await llmText(prompt: prompt, system: systemPrompt, temperature: 0.2)
        var subs = Self.parseStringArray(raw)
        if subs.isEmpty {
            // 解析失败兜底:退化为单子问题(原问题本身),研究仍能进行。
            subs = [question]
        }
        subs = Array(subs.prefix(Self.maxSubQuestions))
        finishStep(step, summary: "✓ 已拆解 \(subs.count) 个子问题")
        if appendToState {
            var outline = "## 研究大纲\n\n"
            for (i, s) in subs.enumerated() { outline += "\(i + 1). \(s)\n" }
            state.append(outline)
        }
        return subs
    }

    // MARK: - 阶段二:有界并发（最多 3 路）子问题检索 → 抓取 → 本地融合 → 提炼

    private struct PreparedMaterial: Sendable {
        let sourceRef: SourceRef
        let originTag: String
        let text: String
    }

    private struct SubQuestionNoteResult: Sendable {
        let orderIndex: Int
        let question: String
        let digest: String?
    }

    /// 以有界并发（最多 `maxConcurrency` = 3 路）执行本轮全部子问题，保持输出笔记顺序与输入一致。
    private func researchBatch(
        subQuestions: [String],
        round: Int,
        systemPrompt: String?,
        sourceScope: ResearchSourceScope
    ) async throws {
        let concurrencyLimit = max(1, min(Self.defaultMaxConcurrency, maxConcurrency))
        var completed: [SubQuestionNoteResult] = []
        completed.reserveCapacity(subQuestions.count)

        try await withThrowingTaskGroup(of: SubQuestionNoteResult.self) { group in
            var nextIndex = 0
            let initialCount = min(concurrencyLimit, subQuestions.count)

            while nextIndex < initialCount {
                let idx = nextIndex
                let sub = subQuestions[idx]
                nextIndex += 1
                group.addTask {
                    let digest = await self.research(
                        subQuestion: sub,
                        round: round,
                        systemPrompt: systemPrompt,
                        sourceScope: sourceScope
                    )
                    return SubQuestionNoteResult(orderIndex: idx, question: sub, digest: digest)
                }
            }

            while let result = try await group.next() {
                try Task.checkCancellation()
                completed.append(result)
                if nextIndex < subQuestions.count {
                    let idx = nextIndex
                    let sub = subQuestions[idx]
                    nextIndex += 1
                    group.addTask {
                        let digest = await self.research(
                            subQuestion: sub,
                            round: round,
                            systemPrompt: systemPrompt,
                            sourceScope: sourceScope
                        )
                        return SubQuestionNoteResult(orderIndex: idx, question: sub, digest: digest)
                    }
                }
            }
        }

        for item in completed.sorted(by: { $0.orderIndex < $1.orderIndex }) {
            if let digest = item.digest {
                notes.append((item.question, digest))
            }
        }
    }

    /// 对单个子问题完成「本地知识库检索 + 公网搜索 → 抓取正文 → 融合提炼要点(带 [n] 角标)」。
    /// 任一环节失败都不会中断整体研究:失败的步骤标红,继续下一步。
    private func research(
        subQuestion: String,
        round: Int,
        systemPrompt: String?,
        sourceScope: ResearchSourceScope
    ) async -> String? {
        var numberedMaterials: [(index: Int, title: String, originTag: String, text: String)] = []

        // 1) 本地知识库分块检索（LocalRAG）
        if sourceScope.includesLocal, let folder = knowledgeFolder, !folder.docs.isEmpty {
            let ragStep = beginStep(round: round, tool: "research_local_rag", args: String(subQuestion.prefix(60)))
            let localChunks = await retrieveLocalChunks(
                query: subQuestion,
                folder: folder,
                topK: Self.localChunksPerSubQuestion
            )
            var matchedLocal = 0
            for chunk in localChunks {
                if Task.isCancelled { return nil }
                guard sources.count < Self.maxTotalSources else { break }
                let localURL = Self.localSourceURL(for: chunk)
                let pageSuffix = chunk.page.map { " · 第 \($0) 页" } ?? ""
                let title = "\(chunk.docName)\(pageSuffix)"
                let ref = SourceRef(
                    title: title,
                    url: localURL,
                    snippet: String(chunk.text.prefix(200))
                )
                let n = registerSource(ref)
                numberedMaterials.append((n, title, "本地知识库", String(chunk.text.prefix(Self.maxScrapeChars))))
                matchedLocal += 1
            }
            finishStep(ragStep, summary: matchedLocal > 0
                ? "✓ 命中 \(matchedLocal) 条本地知识库片段"
                : "✓ 本地知识库无直接命中")
        }

        // 2) 公网搜索与正文抓取（Firecrawl 或注入搜索器）
        if sourceScope.includesWeb && (web != nil || webSearcher != nil) {
            let searchStep = beginStep(round: round, tool: "web_search", args: "query: \(String(subQuestion.prefix(60)))")
            let hits: [FirecrawlSearchHit]
            do {
                hits = try await performWebSearch(query: subQuestion, limit: Self.searchLimit)
                finishStep(searchStep, summary: "✓ 找到 \(hits.count) 条结果")
            } catch {
                failStep(searchStep, summary: "⚠ 搜索失败: \(error.localizedDescription)")
                hits = []
            }

            // 预占未访问过的 URL（在 @MainActor 同步检查，避免并发子问题重复抓取同一网页）。
            var candidatesToScrape: [FirecrawlSearchHit] = []
            for hit in hits where hit.url.hasPrefix("http") {
                guard candidatesToScrape.count < Self.sourcesPerSubQuestion else { break }
                guard sources.count + candidatesToScrape.count < Self.maxTotalSources else { break }
                if visitedURLs.insert(hit.url).inserted {
                    candidatesToScrape.append(hit)
                }
            }

            for hit in candidatesToScrape {
                if Task.isCancelled { return nil }
                guard sources.count < Self.maxTotalSources else { break }
                let scrapeStep = beginStep(round: round, tool: "research_scrape",
                                           args: Self.domain(of: hit.url))
                do {
                    let page = try await performWebScrape(url: hit.url)
                    let text = String(page.markdown.prefix(Self.maxScrapeChars))
                    let n = registerSource(SourceRef(title: page.title, url: hit.url, snippet: hit.description))
                    numberedMaterials.append((n, page.title, "公网来源", text))
                    finishStep(scrapeStep, summary: "✓ 抓到正文 \(text.count) 字 → 引用 [\(n)]")
                } catch {
                    if !hit.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        let n = registerSource(SourceRef(title: hit.title, url: hit.url, snippet: hit.description))
                        numberedMaterials.append((n, hit.title, "公网摘要", hit.description))
                        failStep(scrapeStep, summary: "⚠ 正文抓取失败,降级用搜索摘要 → 引用 [\(n)]")
                    } else {
                        failStep(scrapeStep, summary: "⚠ 抓取失败: \(error.localizedDescription)")
                    }
                }
            }
        }

        guard !numberedMaterials.isEmpty else { return nil }

        // 3) 提炼要点(透传 systemPrompt，保留编号，综合阶段只看笔记不看原文,控制 token)。
        let digestStep = beginStep(round: round, tool: "research_digest",
                                   args: String(subQuestion.prefix(60)))
        let blocks = numberedMaterials.map { "[\($0.index)] （\($0.originTag)）【\($0.title)】\n\($0.text)" }
            .joined(separator: "\n\n---\n\n")
        let prompt = """
        你是一名研究助理,正在调查子问题:「\(subQuestion)」
        下面是融合了本地知识库与公网抓取的研究材料,每段开头标注了全局引用编号 [n]。请提炼与子问题相关的关键事实、\
        数据与观点,输出中文条目式要点:
        - 每条要点末尾必须用对应编号角标标注来源,如 [3] 或 [3][5];
        - 若本地知识库与公网资料存在互补或冲突,请明确并列指出并分别标号;
        - 只保留与研究有关的信息,忽略导航/广告等噪音;尽量保留具体数字、日期与出处;
        - 若材料确实没有有用信息,只输出一行:(本组来源无有效信息)。

        \(blocks)
        """
        do {
            let digest = try await llmText(prompt: prompt, system: systemPrompt, temperature: 0.3)
            finishStep(digestStep, summary: "✓ 提炼出 \(digest.count) 字要点")
            return digest
        } catch {
            failStep(digestStep, summary: "⚠ 提炼失败: \(error.localizedDescription)")
            return nil
        }
    }

    // MARK: - 阶段三:缺口自查

    /// 一轮结束后让模型回看笔记找缺口;透传 `systemPrompt` 避免丢失本地知识库上下文;
    /// 若配置了异构审稿模型，可优先由异构模型参与查缺以减少单模型盲区。
    private func findGaps(
        question: String,
        round: Int,
        systemPrompt: String?,
        reviewer: ReviewerConfig? = nil
    ) async throws -> [String] {
        guard !notes.isEmpty else { return [] }
        let step = beginStep(round: round, tool: "research_gap",
                             args: reviewer.map { "审校:\($0.config.displayName)" } ?? "")
        let prompt = """
        原始研究问题:\(question)

        已完成的研究笔记(含来源编号):
        \(notesBlock())

        请自查:要写出一份完整、严谨的研究报告,上述笔记还缺哪些关键信息(未覆盖的方面、\
        矛盾待核实的数据、缺失的对比维度)?
        只输出一个 JSON 字符串数组,每个元素是一个**可直接拿去搜索**的新子问题;\
        最多 \(Self.maxGapQuestions) 个;若信息已足够,输出空数组 []。不要输出任何其他文字。
        """
        let raw = try await llmText(
            prompt: prompt,
            system: systemPrompt,
            temperature: 0.2,
            overrideProvider: reviewer
        )
        let gaps = Array(Self.parseStringArray(raw).prefix(Self.maxGapQuestions))
        finishStep(step, summary: gaps.isEmpty
            ? "✓ 自查通过,信息已足够"
            : "✓ 发现 \(gaps.count) 个缺口,继续下一轮")
        return gaps
    }

    // MARK: - 阶段四:综合报告 + 异构审校 + 参考文献

    /// 把所有研究笔记综合成结构化长报告,流式写进 `state.text`(用户实时看到报告生成)。
    private func synthesizeReport(question: String, systemPrompt: String?, round: Int) async throws {
        let step = beginStep(round: round, tool: "research_report", args: "")
        guard !notes.isEmpty else {
            failStep(step, summary: "⚠ 没有可用的研究笔记")
            state.append("\n\n(深度研究未能收集到有效资料,请检查本地知识库或网络搜索配置后重试。)\n")
            return
        }
        let prompt = """
        请基于以下研究笔记,撰写一份结构化的深度研究报告(中文 Markdown):
        - 用 `## ` 小节组织全文(开头一段简短引言、结尾一节结论与展望,中间小节标题自拟、贴合内容);
        - 正文中每个有来源支撑的论断,在句末用笔记里的编号角标标注,如 [2] 或 [2][7],编号必须沿用笔记原编号;
        - 不要编造笔记之外的事实;证据不足之处明确指出「证据有限」;
        - 不要自己写参考文献列表(系统会按编号自动附上);
        - 直接输出报告正文,不要客套开场白。

        原始研究问题:\(question)

        研究笔记:
        \(notesBlock())
        """
        state.append("\n\n---\n\n")
        _ = try await llmText(prompt: prompt,
                              system: systemPrompt,
                              temperature: provider.temperature,
                              streamIntoState: true)
        finishStep(step, summary: "✓ 报告完成")
    }

    /// 异构审校：由另一模型（`reviewer`）对研究笔记与已生成报告进行独立核查与补充建议。
    private func reviewReport(
        question: String,
        systemPrompt: String?,
        reviewer: ReviewerConfig,
        round: Int
    ) async throws {
        let step = beginStep(round: round, tool: "research_review",
                             args: "\(reviewer.config.displayName) · \(reviewer.config.model)")
        let prompt = """
        你是独立审稿人（模型：\(reviewer.config.displayName)）。请审阅下面基于研究笔记整理出的深度研究要点，\
        给出简明扼要的交叉审校意见（中文 Markdown，200-350 字）：
        1) **事实与引用核对**：指出是否存在证据偏弱、数据口径需核实或推论过满之处；
        2) **盲区与反方视角**：补充 1-2 个原研究未充分覆盖的风险或替代观点；
        3) **可执行建议**：给决策者 1-2 条最关键的落地验证动作。
        不要重复全文，直接输出审校条目。

        原始研究问题:\(question)

        研究笔记:
        \(notesBlock())
        """
        state.append("\n\n## 异构审校意见（\(reviewer.config.displayName)）\n\n")
        do {
            _ = try await llmText(
                prompt: prompt,
                system: systemPrompt,
                temperature: 0.25,
                streamIntoState: true,
                overrideProvider: reviewer
            )
            finishStep(step, summary: "✓ 异构审校完成")
        } catch {
            failStep(step, summary: "⚠ 审校失败: \(error.localizedDescription)")
        }
    }

    /// 程序化追加参考文献(编号与 `sources` 顺序严格一致,杜绝模型写错编号)。
    private func appendReferences() {
        guard !sources.isEmpty else { return }
        var refs = "\n\n## 参考文献\n\n"
        for (i, s) in sources.enumerated() {
            let title = s.title.trimmingCharacters(in: .whitespacesAndNewlines)
            if s.url.hasPrefix("local://") {
                refs += "\(i + 1). [本地知识库] \(title.isEmpty ? s.url : title)\n"
            } else {
                refs += "\(i + 1). \(title.isEmpty ? s.url : title) — \(s.url)\n"
            }
        }
        state.append(refs)
    }

    // MARK: - 基础设施

    private func performWebSearch(query: String, limit: Int) async throws -> [FirecrawlSearchHit] {
        if let webSearcher {
            return try await webSearcher(query, limit)
        }
        guard let web else { return [] }
        let client = FirecrawlClient(baseURL: web.config.baseURL, apiKey: web.apiKey)
        return try await client.search(query: query, limit: limit)
    }

    private func performWebScrape(url: String) async throws -> FirecrawlScrape {
        if let webScraper {
            return try await webScraper(url)
        }
        guard let web else {
            throw LLMError.badURL(url)
        }
        let client = FirecrawlClient(baseURL: web.config.baseURL, apiKey: web.apiKey)
        return try await client.scrape(url: url)
    }

    private func retrieveLocalChunks(query: String, folder: KnowledgeFolder, topK: Int) async -> [LocalRAG.RetrievedChunk] {
        if let localRetriever {
            return await localRetriever(query, folder, topK)
        }
        return await LocalRAG.retrieveDetailed(query: query, folder: folder, topK: topK)
    }

    /// 单次 LLM 调用,收集全文返回;`streamIntoState` 时同步流进 `state.text`(报告/审校阶段用)。
    /// token 用量累加进 state(整次研究的总成本),并记一笔 UsageStore。
    private func llmText(prompt: String,
                         system: String?,
                         temperature: Double?,
                         streamIntoState: Bool = false,
                         overrideProvider: ReviewerConfig? = nil) async throws -> String {
        let activeConfig = overrideProvider?.config ?? provider
        let activeKey = overrideProvider?.apiKey ?? apiKey

        var outboundPrompt = prompt
        var options = ChatOptions(systemPrompt: system,
                                  temperature: temperature,
                                  maxTokens: activeConfig.maxTokens)
        let restorer = redactor?(activeConfig, &outboundPrompt, &options)

        if let llmInvoker {
            let capturedPrompt = outboundPrompt
            let capturedSystem = options.systemPrompt
            let capturedTemp = options.temperature
            let text = try await llmInvoker(
                activeConfig,
                activeKey,
                capturedPrompt,
                capturedSystem,
                capturedTemp,
                { [weak self] chunk in
                    guard streamIntoState else { return }
                    Task { @MainActor [weak self] in
                        self?.state.append(chunk)
                    }
                },
                { [weak self] reasoning in
                    guard streamIntoState else { return }
                    Task { @MainActor [weak self] in
                        self?.state.appendReasoning(reasoning)
                    }
                },
                { [weak self] input, output, cached in
                    Task { @MainActor [weak self] in
                        self?.state.inputTokens += input
                        self?.state.outputTokens += output
                        self?.state.cachedInputTokens += cached
                    }
                }
            )
            let restored = restorer.map { $0.push(text) + $0.flush() } ?? text
            if streamIntoState && !restored.isEmpty {
                // 避免自定义 invoker 没走 onText 时 state.text 为空
                if state.text.isEmpty || !state.text.hasSuffix(restored) {
                    state.append(restored)
                }
            }
            return restored.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let client = ProviderRegistry.client(for: activeConfig.kind)
        var collected = ""
        for try await chunk in client.stream(prompt: outboundPrompt, options: options,
                                             config: activeConfig, apiKey: activeKey) {
            try Task.checkCancellation()
            switch chunk {
            case .text(let t):
                let text = restorer?.push(t) ?? t
                collected += text
                if streamIntoState { state.append(text) }
            case .reasoning(let r):
                // 思考过程只在报告/审校阶段透出(中间小调用的思考混进来会很乱)。
                if streamIntoState { state.appendReasoning(r) }
            case .usage(let input, let output, let cached):
                state.inputTokens += input
                state.outputTokens += output
                state.cachedInputTokens += cached
                UsageStore.shared.record(providerKind: activeConfig.kind, model: activeConfig.model,
                                         inputTokens: input, outputTokens: output, cachedTokens: cached)
            default:
                break
            }
        }
        if let restorer {
            let tail = restorer.flush()
            if !tail.isEmpty {
                collected += tail
                if streamIntoState { state.append(tail) }
            }
        }
        return collected.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// 登记一个新来源,返回其引用编号 [n](顺序与 UI / 参考文献严格一致)。
    private func registerSource(_ ref: SourceRef) -> Int {
        if let existing = sources.firstIndex(where: { $0.url == ref.url }) {
            return existing + 1
        }
        sources.append(ref)
        onSources([ref])
        return sources.count
    }

    private func notesBlock() -> String {
        notes.map { "### 子问题:\($0.question)\n\($0.digest)" }.joined(separator: "\n\n")
    }

    private static func localSourceURL(for chunk: LocalRAG.RetrievedChunk) -> String {
        let hash = RAGVectorCache.stableHash(chunk.text)
        let pagePart = chunk.page.map { "p\($0)" } ?? "p0"
        return "local://knowledge/\(chunk.docId.uuidString)/\(pagePart)/\(hash)"
    }

    // MARK: 步骤树(复用 AgentStepsView 的 ToolStep 机制)

    private func beginStep(round: Int, tool: String, args: String) -> ToolStep {
        let step = ToolStep(id: UUID().uuidString, round: round, toolName: tool,
                            argsSummary: args, status: .running)
        publishStep(step)
        return step
    }

    private func finishStep(_ step: ToolStep, summary: String) {
        var s = step
        s.status = .done
        s.resultSummary = summary
        publishStep(s)
    }

    private func failStep(_ step: ToolStep, summary: String) {
        var s = step
        s.status = .error
        s.resultSummary = summary
        publishStep(s)
    }

    private func publishStep(_ step: ToolStep) {
        state.upsertToolStep(step)
        onStep(step)
    }

    /// 宽容解析模型输出的 JSON 字符串数组(容忍 ```json 围栏与前后赘述);失败返回空数组。
    static func parseStringArray(_ raw: String) -> [String] {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 剥掉代码围栏
        if text.hasPrefix("```") {
            text = text.replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        // 截取第一个 [ … 最后一个 ] 之间的内容(模型偶尔会带一句解释)。
        if let start = text.firstIndex(of: "["), let end = text.lastIndex(of: "]"), start < end {
            text = String(text[start...end])
        }
        guard let data = text.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: data) as? [Any] else { return [] }
        return arr.compactMap { $0 as? String }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// URL → 域名(步骤参数摘要展示用)。
    private static func domain(of url: String) -> String {
        guard let host = URL(string: url)?.host else { return String(url.prefix(60)) }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
