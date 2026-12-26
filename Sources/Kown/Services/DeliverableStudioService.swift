import Foundation

/// Offline-first + Real LLM Streaming generator for Deliverable Studio.
/// Offline `generate(...)` provides instant draft previews; `generateWithLLMStream(...)`
/// streams rich, audience-tailored deliverables from the user's configured LLM.
enum DeliverableStudioService {
    /// 预设受众，用于「按受众改写」一键切换口吻与详略。
    enum AudiencePreset: String, CaseIterable, Identifiable, Sendable {
        case executive
        case client
        case engineering
        case investor
        case general

        var id: String { rawValue }

        var displayName: String {
            switch self {
            case .executive: return "管理层 / 决策者"
            case .client: return "客户 / 外部合作方"
            case .engineering: return "研发 / 技术团队"
            case .investor: return "投资人 / 董事会"
            case .general: return "通用读者"
            }
        }

        var toneGuidance: String {
            switch self {
            case .executive: return "结论先行、突出 ROI、关键风险与需要拍板的决策，控制篇幅精炼。"
            case .client: return "专业克制、突出客户价值、交付里程碑与合作保障，避免内部黑话。"
            case .engineering: return "保留技术架构、接口约束、权衡取舍与具体验收标准，逻辑严谨。"
            case .investor: return "强调市场机会、核心壁垒、关键指标增长路径与清晰路线图。"
            case .general: return "结构清晰、语言平实易读、重点分明。"
            }
        }
    }

    /// 流式生成进度事件。
    struct StreamProgress: Sendable {
        let partialContent: String
        let isComplete: Bool
        let usedLLM: Bool
        let providerName: String?
        let deliverable: Deliverable?
    }

    /// 幻灯片结构化模型：供 `DeliverableStudioView` 分卡预览与 `DeliverableFileExporter` 多版式 PPTX 导出共用。
    struct SlideCard: Identifiable, Equatable, Sendable {
        enum Layout: String, Codable, CaseIterable, Sendable {
            case cover
            case sectionHeader
            case bullets
            case twoColumn
            case metrics
            case closing

            var displayName: String {
                switch self {
                case .cover: return "封面"
                case .sectionHeader: return "章节页"
                case .bullets: return "要点页"
                case .twoColumn: return "双栏对比"
                case .metrics: return "指标卡"
                case .closing: return "行动收尾"
                }
            }
        }

        let id: UUID
        let index: Int
        let title: String
        let subtitle: String?
        let layout: Layout
        let bullets: [String]
        let rightColumnBullets: [String]
        let notes: String?

        init(
            id: UUID = UUID(),
            index: Int,
            title: String,
            subtitle: String? = nil,
            layout: Layout = .bullets,
            bullets: [String] = [],
            rightColumnBullets: [String] = [],
            notes: String? = nil
        ) {
            self.id = id
            self.index = index
            self.title = title
            self.subtitle = subtitle
            self.layout = layout
            self.bullets = bullets
            self.rightColumnBullets = rightColumnBullets
            self.notes = notes
        }
    }

    enum GenerationError: Error, LocalizedError {
        case noProvider
        case emptySource
        case emptyOutput

        var errorDescription: String? {
            switch self {
            case .noProvider: return "没有可用的云端模型，请先在设置中启用并配置一个 Provider（CLI 除外）。"
            case .emptySource: return "请先在左侧输入原始素材，再触发 AI 深度生成。"
            case .emptyOutput: return "模型未返回有效内容，请稍后重试。"
            }
        }
    }
    static func generate(
        title: String,
        sourceKind: DeliverableSourceKind = .answer,
        targetKind: DeliverableKind,
        sourceText: String,
        audience: String = "",
        goal: String = "",
        createdAt: Date = Date()
    ) -> Deliverable {
        generate(DeliverableRequest(
            title: title,
            sourceKind: sourceKind,
            targetKind: targetKind,
            sourceText: sourceText,
            audience: audience,
            goal: goal,
            createdAt: createdAt
        ))
    }

    static func generate(_ request: DeliverableRequest) -> Deliverable {
        let title = normalizedTitle(request.title, sourceKind: request.sourceKind)
        let source = cleaned(request.sourceText)
        let context = Context(
            title: title,
            sourceKind: request.sourceKind,
            sourceText: source,
            audience: cleaned(request.audience),
            goal: cleaned(request.goal),
            summary: summary(from: source, fallbackTitle: title),
            bullets: bullets(from: source),
            sections: sections(from: source, fallbackTitle: title),
            createdAt: request.createdAt
        )

        let content: String
        switch request.targetKind {
        case .markdown:
            content = markdown(context)
        case .html:
            content = htmlDocument(context)
        case .pdfOutline:
            content = pdfOutline(context)
        case .pptOutline:
            content = pptOutline(context)
        case .webpage:
            content = webpage(context)
        case .docx, .pdf:
            content = markdown(context)
        case .pptx:
            content = pptOutline(context)
        }

        return Deliverable(
            title: title,
            kind: request.targetKind,
            sourceKind: request.sourceKind,
            content: content,
            summary: context.summary,
            createdAt: request.createdAt
        )
    }

    /// Returns a self-contained HTML page that can be uploaded to GitHub Pages.
    /// Native HTML/webpage outputs are already complete documents; text-oriented
    /// outputs are wrapped in a safe reader page so every deliverable can publish.
    static func publishableHTML(for deliverable: Deliverable) -> String {
        switch deliverable.kind {
        case .html where looksLikeHTMLDocument(deliverable.content),
             .webpage where looksLikeHTMLDocument(deliverable.content):
            return deliverable.content
        default:
            return publishedTextPage(deliverable)
        }
    }

    // MARK: - 真实大模型流式深度生成与按受众改写

    /// 解析当前可用于交付物生成的 Provider 与 API Key（优先主席模型，其次首个启用的非 CLI 模型）。
    @MainActor
    static func resolveLLMProvider(
        preferred: ProviderConfig? = nil,
        explicitAPIKey: String? = nil
    ) -> (config: ProviderConfig, apiKey: String)? {
        let providers = ProviderConfigStore.load()
        let chosen: ProviderConfig?
        if let preferred, !preferred.kind.isCLI {
            chosen = preferred
        } else {
            chosen = providers.first { $0.isChair && $0.enabled && !$0.kind.isCLI }
                ?? providers.first { $0.enabled && !$0.kind.isCLI }
        }
        guard let cfg = chosen else { return nil }
        let key = explicitAPIKey ?? ((try? KeychainStore.load(id: cfg.id)) ?? "")
        let isLocal = cfg.vendor == "ollama"
            || cfg.baseURL.lowercased().contains("localhost")
            || cfg.baseURL.lowercased().contains("127.0.0.1")
            || cfg.kind == .appleFM
        if key.isEmpty && !isLocal { return nil }
        return (cfg, key)
    }

    /// 根据目标格式与受众构造高质量交付物 Prompt（消灭泛泛占位句）。
    static func buildGenerationPrompt(
        for request: DeliverableRequest,
        rewriteAudience: String? = nil,
        existingContent: String? = nil
    ) -> (system: String, user: String) {
        let title = normalizedTitle(request.title, sourceKind: request.sourceKind)
        let audience = cleaned(rewriteAudience ?? request.audience)
        let goal = cleaned(request.goal)
        let source = cleaned(request.sourceText)

        let presetGuidance = AudiencePreset.allCases
            .first { $0.displayName == audience || $0.rawValue == audience }
            .map(\.toneGuidance)

        let formatInstruction: String
        switch request.targetKind {
        case .html, .webpage:
            formatInstruction = """
            请直接输出一个**完整、自包含、响应式、现代杂志编辑级视觉设计**的 HTML5 文档（必须以 `<!DOCTYPE html>` 开头，`</html>` 结尾）。
            要求：
            - 内联 `<style>`，支持浅色/深色主题，采用清晰的中文无衬线/衬线排版、Hero 头部、关键指标/结论卡片、分节正文与行动建议。
            - **绝对不要**用 ```html 围栏包裹，也不要输出 HTML 之外的任何解释文字。
            - 严禁使用任何占位假句（如“待补充”“从原始素材中补入”），全部基于真实素材深度提炼。
            """
        case .pptOutline, .pptx:
            formatInstruction = """
            请输出一份**可直接导出为多版式 PPTX 的结构化逐页幻灯片大纲**（Markdown 格式），共 6-10 页。
            每一页必须严格以 `## 第 N 页｜页标题` 开头，下一行用 `[版式: 封面]` / `[版式: 章节页]` / `[版式: 要点页]` / `[版式: 双栏对比]` / `[版式: 指标卡]` / `[版式: 行动收尾]` 标注版式，随后列出 3-5 条精炼要点（`- ` 开头；双栏对比页可用 `左栏：` / `右栏：` 分组），必要时附 `> 讲稿备注：...`。
            严禁出现任何占位假句，所有论据必须来源于给定素材。
            """
        case .pdfOutline:
            formatInstruction = """
            请输出一份正式报告级 PDF 排版大纲（Markdown 格式）：包含封面定位、执行摘要、逐章核心论点与数据支撑、风险与对策、行动路线图与具体版式建议。严禁空泛占位句。
            """
        case .markdown, .docx, .pdf:
            formatInstruction = """
            请输出一份可直接交付阅读的正式 Markdown 文档：包含标题、执行摘要、核心洞察/结论、结构化正文章节（善用小标题、列表或对比表格）与可执行下一步行动计划。严禁占位假句。
            """
        }

        let system = """
        你是 Kown 交付物工作台的首席内容与视觉编辑。
        你的职责是把零散的回答、研究资料或会议记录，转化为结构严密、信息密度高、可直接对外发送或展示的中文正式交付物。
        严格基于给定素材忠实提炼与重组，绝不编造不存在的数据，也绝不输出“请补充”“待填入”类空洞占位句。
        """

        var userParts: [String] = [
            "【交付物标题】\(title)",
            "【来源类型】\(request.sourceKind.displayName)",
            "【目标形态】\(request.targetKind.displayName)"
        ]
        if !audience.isEmpty {
            var line = "【目标受众】\(audience)"
            if let g = presetGuidance { line += "（写作风格：\(g)）" }
            userParts.append(line)
        }
        if !goal.isEmpty {
            userParts.append("【交付目标】\(goal)")
        }
        userParts.append("【输出规范】\n\(formatInstruction)")
        if let existing = existingContent?.trimmingCharacters(in: .whitespacesAndNewlines), !existing.isEmpty {
            userParts.append("【当前待改写版本】\n\(String(existing.prefix(14_000)))")
        }
        userParts.append("【原始素材】\n\(String(source.prefix(16_000)))")

        return (system, userParts.joined(separator: "\n\n"))
    }

    /// 真实 LLM 流式深度生成交付物（支持传入 `customStream` 用于单元测试）。
    static func generateWithLLMStream(
        _ request: DeliverableRequest,
        provider: ProviderConfig? = nil,
        apiKey: String? = nil,
        rewriteAudience: String? = nil,
        existingContent: String? = nil,
        customStream: (@Sendable (String, String) -> AsyncThrowingStream<String, Error>)? = nil
    ) -> AsyncThrowingStream<StreamProgress, Error> {
        AsyncThrowingStream { continuation in
            let task = Task {
                let source = cleaned(request.sourceText)
                guard !source.isEmpty else {
                    continuation.finish(throwing: GenerationError.emptySource)
                    return
                }

                let (system, userPrompt) = buildGenerationPrompt(
                    for: request,
                    rewriteAudience: rewriteAudience,
                    existingContent: existingContent
                )

                var collected = ""
                let providerLabel: String

                do {
                    if let customStream {
                        providerLabel = provider?.displayName ?? "Custom LLM"
                        for try await delta in customStream(userPrompt, system) {
                            collected += delta
                            continuation.yield(StreamProgress(
                                partialContent: collected,
                                isComplete: false,
                                usedLLM: true,
                                providerName: providerLabel,
                                deliverable: nil
                            ))
                        }
                    } else {
                        guard let resolved = await MainActor.run(body: {
                            resolveLLMProvider(preferred: provider, explicitAPIKey: apiKey)
                        }) else {
                            continuation.finish(throwing: GenerationError.noProvider)
                            return
                        }
                        providerLabel = resolved.config.displayName
                        let client = ProviderRegistry.client(for: resolved.config.kind)
                        let options = ChatOptions(
                            systemPrompt: system,
                            temperature: 0.35,
                            maxTokens: max(resolved.config.maxTokens ?? 4096, 3200)
                        )
                        for try await chunk in client.stream(
                            prompt: userPrompt,
                            options: options,
                            config: resolved.config,
                            apiKey: resolved.apiKey
                        ) {
                            if case .text(let delta) = chunk {
                                collected += delta
                                continuation.yield(StreamProgress(
                                    partialContent: collected,
                                    isComplete: false,
                                    usedLLM: true,
                                    providerName: providerLabel,
                                    deliverable: nil
                                ))
                            }
                        }
                    }

                    let finalContent = normalizeGeneratedContent(collected, kind: request.targetKind)
                    guard !finalContent.isEmpty else {
                        continuation.finish(throwing: GenerationError.emptyOutput)
                        return
                    }

                    let title = normalizedTitle(request.title, sourceKind: request.sourceKind)
                    let finalSummary = summary(
                        from: request.targetKind == .html || request.targetKind == .webpage ? source : finalContent,
                        fallbackTitle: title
                    )
                    let deliverable = Deliverable(
                        title: title,
                        kind: request.targetKind,
                        sourceKind: request.sourceKind,
                        content: finalContent,
                        summary: finalSummary,
                        createdAt: Date()
                    )
                    continuation.yield(StreamProgress(
                        partialContent: finalContent,
                        isComplete: true,
                        usedLLM: true,
                        providerName: providerLabel,
                        deliverable: deliverable
                    ))
                    continuation.finish()
                } catch {
                    continuation.finish(throwing: error)
                }
            }

            continuation.onTermination = { _ in
                task.cancel()
            }
        }
    }

    /// 按指定受众流式改写当前交付物。
    static func rewriteForAudience(
        _ deliverable: Deliverable,
        request: DeliverableRequest,
        audience: String,
        provider: ProviderConfig? = nil,
        apiKey: String? = nil,
        customStream: (@Sendable (String, String) -> AsyncThrowingStream<String, Error>)? = nil
    ) -> AsyncThrowingStream<StreamProgress, Error> {
        var updatedRequest = request
        updatedRequest.audience = audience
        return generateWithLLMStream(
            updatedRequest,
            provider: provider,
            apiKey: apiKey,
            rewriteAudience: audience,
            existingContent: deliverable.content,
            customStream: customStream
        )
    }

    // MARK: - 结构化幻灯片解析（供分卡预览与多版式 PPTX 导出共用）

    static func parseSlides(from deliverable: Deliverable) -> [SlideCard] {
        let rawLines = deliverable.content
            .replacingOccurrences(of: "\r\n", with: "\n")
            .components(separatedBy: "\n")

        var slides: [SlideCard] = []

        // 策略 1：识别 `## 第 N 页｜标题` 或 `## Slide N ...` 区块。
        struct RawBlock {
            var title: String
            var lines: [String]
        }
        var headingBlocks: [RawBlock] = []
        var activeBlock: RawBlock?

        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("## ") {
                let heading = String(trimmed.dropFirst(3)).trimmingCharacters(in: .whitespaces)
                if heading.contains("页") || heading.contains("｜") || heading.contains("|")
                    || heading.lowercased().hasPrefix("slide") {
                    if let current = activeBlock { headingBlocks.append(current) }
                    activeBlock = RawBlock(title: heading, lines: [])
                    continue
                }
            }
            if activeBlock != nil {
                activeBlock?.lines.append(line)
            }
        }
        if let current = activeBlock { headingBlocks.append(current) }

        if !headingBlocks.isEmpty {
            for (idx, block) in headingBlocks.enumerated() {
                slides.append(buildSlideCard(index: idx + 1, total: headingBlocks.count, rawTitle: block.title, bodyLines: block.lines))
            }
            return slides
        }

        // 策略 2：识别编号大纲 `1. 封面｜...` + 缩进子要点。
        var numberedBlocks: [RawBlock] = []
        var currentNumbered: RawBlock?
        for line in rawLines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.range(of: #"^\d+\.\s+"#, options: .regularExpression) != nil {
                if let current = currentNumbered { numberedBlocks.append(current) }
                let cleanedTitle = trimmed.replacingOccurrences(of: #"^\d+\.\s+"#, with: "", options: .regularExpression)
                currentNumbered = RawBlock(title: cleanedTitle, lines: [])
            } else if currentNumbered != nil, !trimmed.isEmpty, !trimmed.hasPrefix("#") {
                currentNumbered?.lines.append(trimmed)
            }
        }
        if let current = currentNumbered { numberedBlocks.append(current) }

        if !numberedBlocks.isEmpty {
            for (idx, block) in numberedBlocks.enumerated() {
                slides.append(buildSlideCard(index: idx + 1, total: numberedBlocks.count, rawTitle: block.title, bodyLines: block.lines))
            }
            return slides
        }

        // 策略 3：从任意 Markdown/文本内容构造结构化多版式幻灯片组。
        let parsedSections = sections(from: deliverable.content, fallbackTitle: deliverable.title)
        slides.append(SlideCard(
            index: 1,
            title: deliverable.title,
            subtitle: deliverable.summary,
            layout: .cover,
            bullets: [deliverable.sourceKind.displayName + " · 交付演示"]
        ))
        for (idx, sec) in parsedSections.prefix(8).enumerated() {
            let points = meaningfulLines(sec.body).prefix(5).map { oneLine($0, limit: 110) }
            let layout: SlideCard.Layout = points.count >= 4 ? .twoColumn : .bullets
            let left: [String]
            let right: [String]
            if layout == .twoColumn {
                let mid = (points.count + 1) / 2
                left = Array(points.prefix(mid))
                right = Array(points.dropFirst(mid))
            } else {
                left = Array(points)
                right = []
            }
            slides.append(SlideCard(
                index: idx + 2,
                title: sec.title,
                subtitle: nil,
                layout: layout,
                bullets: left,
                rightColumnBullets: right
            ))
        }
        return slides
    }
}

private extension DeliverableStudioService {
    struct Context {
        let title: String
        let sourceKind: DeliverableSourceKind
        let sourceText: String
        let audience: String
        let goal: String
        let summary: String
        let bullets: [String]
        let sections: [Section]
        let createdAt: Date
    }

    struct Section: Equatable {
        let title: String
        let body: String
    }

    static func markdown(_ context: Context) -> String {
        var lines: [String] = [
            "# \(context.title)",
            "",
            metadataLine(context),
            "",
            "## 摘要",
            context.summary,
            "",
            "## 关键要点"
        ]

        lines.append(contentsOf: context.bullets.map { "- \($0)" })
        lines.append(contentsOf: ["", "## 正文"])
        for section in context.sections {
            lines.append(contentsOf: ["", "### \(section.title)", section.body])
        }
        if !context.sourceText.isEmpty {
            let derivedActions = context.bullets.suffix(2).map { "跟进落实：\($0)" }
            lines.append(contentsOf: ["", "## 下一步"])
            lines.append(contentsOf: derivedActions.map { "- \($0)" })
        } else {
            lines.append(contentsOf: ["", "## 下一步", "- 补充原始素材后即可生成完整内容。", "- 可点击「AI 深度生成」一键扩写为正式交付稿。"])
        }
        return lines.joined(separator: "\n")
    }

    static func htmlDocument(_ context: Context) -> String {
        let sectionHTML = context.sections.map { section in
            """
            <section>
              <h2>\(escapeHTML(section.title))</h2>
              \(paragraphsHTML(section.body))
            </section>
            """
        }.joined(separator: "\n")
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="generator" content="Kown Deliverable Studio">
        <title>\(escapeHTML(context.title))</title>
        <style>
        \(baseCSS)
        </style>
        </head>
        <body>
        <main class="document">
          <header>
            <p class="eyebrow">\(escapeHTML(context.sourceKind.displayName)) · Deliverable</p>
            <h1>\(escapeHTML(context.title))</h1>
            <p class="summary">\(escapeHTML(context.summary))</p>
            \(metaHTML(context))
          </header>
          <section>
            <h2>关键要点</h2>
            <ul>
              \(context.bullets.map { "<li>\(escapeHTML($0))</li>" }.joined(separator: "\n              "))
            </ul>
          </section>
          \(sectionHTML)
        </main>
        </body>
        </html>
        """
    }

    static func pdfOutline(_ context: Context) -> String {
        var lines: [String] = [
            "# \(context.title) · PDF 大纲",
            "",
            metadataLine(context),
            "",
            "## 文档定位",
            "- 受众：\(context.audience.isEmpty ? "待补充" : context.audience)",
            "- 目标：\(context.goal.isEmpty ? "把素材整理为可阅读、可分享的正式文档" : context.goal)",
            "- 摘要：\(context.summary)",
            "",
            "## 页面结构",
            "1. 封面：标题、副标题、来源类型和日期。",
            "2. 执行摘要：用 3-5 条要点快速说明结论。",
            "3. 正文章节：按主题拆分,每章保留事实、判断和证据。",
            "4. 行动/建议：明确下一步、负责人和时间节点。",
            "5. 附录：放原始回答、研究摘录或会议转写。",
            "",
            "## 核心章节"
        ]
        for (index, section) in context.sections.enumerated() {
            lines.append("\(index + 1). \(section.title)：\(oneLine(section.body, limit: 140))")
        }
        lines.append(contentsOf: ["", "## 版式建议", "- 每页只保留一个主信息,重要结论放在页首。", "- 数据、引用、待确认事项用统一标注区分。", "- 导出 PDF 前检查标题层级、分页和链接可读性。"])
        return lines.joined(separator: "\n")
    }

    static func pptOutline(_ context: Context) -> String {
        var lines: [String] = [
            "# \(context.title) · PPT 大纲",
            "",
            metadataLine(context),
            "",
            "## 演示目标",
            context.goal.isEmpty ? "围绕「\(context.title)」清晰呈现核心结论与执行路径。" : context.goal,
            "",
            "## 第 1 页｜\(context.title)",
            "[版式: 封面]",
            "- 副标题：\(context.sourceKind.displayName)深度提炼" + (context.audience.isEmpty ? "" : " · 面向\(context.audience)"),
            "- 核心结论：\(context.summary)",
            "",
            "## 第 2 页｜执行摘要",
            "[版式: 指标卡]"
        ]
        for bullet in context.bullets.prefix(3) {
            lines.append("- \(bullet)")
        }

        if !context.sections.isEmpty && !context.sourceText.isEmpty {
            for (idx, section) in context.sections.prefix(5).enumerated() {
                let pageNum = idx + 3
                let sectionPoints = meaningfulLines(section.body).prefix(4)
                let layoutTag = sectionPoints.count >= 4 ? "[版式: 双栏对比]" : "[版式: 要点页]"
                lines.append("")
                lines.append("## 第 \(pageNum) 页｜\(section.title)")
                lines.append(layoutTag)
                for pt in sectionPoints {
                    lines.append("- \(oneLine(pt, limit: 110))")
                }
            }
            let closingNum = min(context.sections.count, 5) + 3
            lines.append("")
            lines.append("## 第 \(closingNum) 页｜行动计划与下一步")
            lines.append("[版式: 行动收尾]")
            for bullet in context.bullets.suffix(3) {
                lines.append("- 推进要点：\(bullet)")
            }
        } else {
            for (index, bullet) in context.bullets.enumerated() {
                lines.append("")
                lines.append("## 第 \(index + 3) 页｜核心议题 \(index + 1)")
                lines.append("[版式: 要点页]")
                lines.append("- \(bullet)")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func webpage(_ context: Context) -> String {
        let cards = context.bullets.map { bullet in
            "<article class=\"card\"><span>要点</span><p>\(escapeHTML(bullet))</p></article>"
        }.joined(separator: "\n        ")
        let sections = context.sections.map { section in
            """
            <section class="content-section">
              <h2>\(escapeHTML(section.title))</h2>
              \(paragraphsHTML(section.body))
            </section>
            """
        }.joined(separator: "\n")
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="generator" content="Kown Deliverable Studio">
        <title>\(escapeHTML(context.title))</title>
        <style>
        \(webpageCSS)
        </style>
        </head>
        <body>
          <main>
            <section class="hero">
              <div class="badge">\(escapeHTML(context.sourceKind.displayName)) → 网页交付物</div>
              <h1>\(escapeHTML(context.title))</h1>
              <p>\(escapeHTML(context.summary))</p>
              \(metaHTML(context))
            </section>
            <section class="cards">
              \(cards)
            </section>
            \(sections)
          </main>
        </body>
        </html>
        """
    }

    static func publishedTextPage(_ deliverable: Deliverable) -> String {
        let title = escapeHTML(deliverable.title)
        let summary = escapeHTML(deliverable.summary)
        let body = escapeHTML(deliverable.content)
        return """
        <!DOCTYPE html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="generator" content="Kown Deliverable Studio">
        <title>\(title)</title>
        <style>
        \(publishedTextCSS)
        </style>
        </head>
        <body>
          <main class="page">
            <header class="hero">
              <p class="eyebrow">\(escapeHTML(deliverable.sourceKind.displayName)) · \(escapeHTML(deliverable.kind.displayName))</p>
              <h1>\(title)</h1>
              <p class="summary">\(summary)</p>
            </header>
            <article class="paper">
              <pre>\(body)</pre>
            </article>
            <footer>由 Kown 交付物工作台发布</footer>
          </main>
        </body>
        </html>
        """
    }

    static func looksLikeHTMLDocument(_ content: String) -> Bool {
        let prefix = content
            .prefix(512)
            .lowercased()
        return prefix.contains("<!doctype html") || prefix.contains("<html")
    }

    static func normalizedTitle(_ raw: String, sourceKind: DeliverableSourceKind) -> String {
        let title = cleaned(raw)
        return title.isEmpty ? sourceKind.defaultTitle : title
    }

    static func cleaned(_ raw: String?) -> String {
        (raw ?? "")
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func summary(from source: String, fallbackTitle: String) -> String {
        let candidates = meaningfulLines(source)
        if let first = candidates.first {
            return oneLine(first, limit: 180)
        }
        return "围绕「\(fallbackTitle)」整理出的交付物草稿,等待补充原始素材。"
    }

    static func bullets(from source: String) -> [String] {
        let lines = meaningfulLines(source)
        var result: [String] = []
        for line in lines {
            let fragments = splitSentences(line)
            for fragment in fragments where !fragment.isEmpty {
                let cleaned = stripMarkdownPrefix(fragment)
                guard cleaned.count >= 6 else { continue }
                if !result.contains(cleaned) { result.append(oneLine(cleaned, limit: 120)) }
                if result.count == 5 { return result }
            }
        }
        if result.isEmpty {
            return ["补充背景和问题定义", "提炼关键发现或决策", "明确下一步行动"]
        }
        return result
    }

    static func sections(from source: String, fallbackTitle: String) -> [Section] {
        let lines = source.components(separatedBy: "\n")
        var sections: [Section] = []
        var currentTitle: String?
        var currentBody: [String] = []

        func flush() {
            guard let title = currentTitle else { return }
            let body = cleaned(currentBody.joined(separator: "\n"))
            sections.append(Section(title: title, body: body.isEmpty ? "待补充。" : body))
            currentBody.removeAll()
        }

        for line in lines {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("#") {
                let title = trimmed.drop(while: { $0 == "#" }).trimmingCharacters(in: .whitespaces)
                if !title.isEmpty {
                    flush()
                    currentTitle = String(title)
                    continue
                }
            }
            if currentTitle != nil {
                currentBody.append(line)
            }
        }
        flush()

        if !sections.isEmpty { return Array(sections.prefix(6)) }
        let body = source.isEmpty ? "请在左侧粘贴回答、研究摘录或会议内容。" : source
        return [Section(title: fallbackTitle, body: body)]
    }

    static func meaningfulLines(_ source: String) -> [String] {
        source.components(separatedBy: "\n")
            .map { stripMarkdownPrefix($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
            .filter { !$0.isEmpty && !$0.hasPrefix("```") }
    }

    static func splitSentences(_ line: String) -> [String] {
        var fragments: [String] = []
        var current = ""
        let stops = Set<Character>(["。", "！", "？", ".", "!", "?"])
        for character in line {
            current.append(character)
            if stops.contains(character) {
                fragments.append(current.trimmingCharacters(in: .whitespacesAndNewlines))
                current.removeAll()
            }
        }
        let tail = current.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { fragments.append(tail) }
        return fragments
    }

    static func stripMarkdownPrefix(_ line: String) -> String {
        var value = line
        while value.hasPrefix("#") { value.removeFirst() }
        value = value.trimmingCharacters(in: .whitespaces)
        for prefix in ["- ", "* ", "> "] where value.hasPrefix(prefix) {
            return String(value.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
        }
        if let dot = value.firstIndex(of: ".") {
            let number = value[..<dot]
            if !number.isEmpty && number.allSatisfy({ $0.isNumber }) {
                return value[value.index(after: dot)...].trimmingCharacters(in: .whitespaces)
            }
        }
        return value
    }

    static func oneLine(_ text: String, limit: Int) -> String {
        let value = text
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard value.count > limit else { return value }
        return String(value.prefix(limit)).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }

    static func metadataLine(_ context: Context) -> String {
        var pieces = ["来源：\(context.sourceKind.displayName)"]
        if !context.audience.isEmpty { pieces.append("受众：\(context.audience)") }
        if !context.goal.isEmpty { pieces.append("目标：\(context.goal)") }
        return "> " + pieces.joined(separator: " · ")
    }

    static func metaHTML(_ context: Context) -> String {
        var items = ["<span>来源：\(escapeHTML(context.sourceKind.displayName))</span>"]
        if !context.audience.isEmpty { items.append("<span>受众：\(escapeHTML(context.audience))</span>") }
        if !context.goal.isEmpty { items.append("<span>目标：\(escapeHTML(context.goal))</span>") }
        return "<div class=\"meta\">\(items.joined(separator: ""))</div>"
    }

    static func paragraphsHTML(_ text: String) -> String {
        let paragraphs = text.components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        if paragraphs.isEmpty { return "<p>待补充。</p>" }
        return paragraphs.map { "<p>\(escapeHTML(stripMarkdownPrefix($0)))</p>" }.joined(separator: "\n")
    }

    static func escapeHTML(_ raw: String) -> String {
        raw.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&#39;")
    }

    static func normalizeGeneratedContent(_ raw: String, kind: DeliverableKind) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        // 如果模型不小心给 HTML/Markdown 包了外层代码围栏，剥离掉。
        if text.hasPrefix("```") {
            if let nl = text.firstIndex(of: "\n") {
                let firstLine = String(text[..<nl]).lowercased()
                if firstLine.contains("html") || firstLine.contains("markdown") || firstLine == "```" {
                    text = String(text[text.index(after: nl)...])
                    if let endFence = text.range(of: "```", options: .backwards) {
                        text = String(text[..<endFence.lowerBound])
                    }
                    text = text.trimmingCharacters(in: .whitespacesAndNewlines)
                }
            }
        }
        return text
    }

    static func buildSlideCard(
        index: Int,
        total: Int,
        rawTitle: String,
        bodyLines: [String]
    ) -> SlideCard {
        // 清理「第 N 页｜」前缀得到干净标题。
        var cleanTitle = rawTitle
            .replacingOccurrences(of: #"^第\s*\d+\s*页\s*[｜|：:\-]\s*"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: #"^Slide\s*\d+\s*[｜|：:\-]\s*"#, with: "", options: [.regularExpression, .caseInsensitive])
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if cleanTitle.isEmpty { cleanTitle = rawTitle }

        var explicitLayout: SlideCard.Layout?
        var subtitle: String?
        var leftBullets: [String] = []
        var rightBullets: [String] = []
        var notes: [String] = []
        var inRightColumn = false

        for line in bodyLines {
            let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }

            if trimmed.hasPrefix("[版式") || trimmed.hasPrefix("【版式") {
                let lower = trimmed.lowercased()
                if lower.contains("封面") || lower.contains("cover") { explicitLayout = .cover }
                else if lower.contains("章节") || lower.contains("section") { explicitLayout = .sectionHeader }
                else if lower.contains("双栏") || lower.contains("对比") || lower.contains("two") { explicitLayout = .twoColumn }
                else if lower.contains("指标") || lower.contains("数据") || lower.contains("metric") { explicitLayout = .metrics }
                else if lower.contains("收尾") || lower.contains("行动") || lower.contains("总结") || lower.contains("closing") { explicitLayout = .closing }
                else { explicitLayout = .bullets }
                continue
            }

            if trimmed.hasPrefix(">") {
                let note = trimmed.dropFirst().trimmingCharacters(in: .whitespaces)
                    .replacingOccurrences(of: "讲稿备注：", with: "")
                    .replacingOccurrences(of: "备注：", with: "")
                if !note.isEmpty { notes.append(note) }
                continue
            }

            let cleanedItem = stripMarkdownPrefix(trimmed)
            if cleanedItem.hasPrefix("副标题：") || cleanedItem.hasPrefix("副标题:") {
                subtitle = cleanedItem.replacingOccurrences(of: #"^副标题[：:]\s*"#, with: "", options: .regularExpression)
                continue
            }
            if cleanedItem.hasPrefix("右栏：") || cleanedItem.hasPrefix("右栏:") {
                inRightColumn = true
                let val = cleanedItem.replacingOccurrences(of: #"^右栏[：:]\s*"#, with: "", options: .regularExpression)
                if !val.isEmpty { rightBullets.append(val) }
                continue
            }
            if cleanedItem.hasPrefix("左栏：") || cleanedItem.hasPrefix("左栏:") {
                inRightColumn = false
                let val = cleanedItem.replacingOccurrences(of: #"^左栏[：:]\s*"#, with: "", options: .regularExpression)
                if !val.isEmpty { leftBullets.append(val) }
                continue
            }

            if inRightColumn {
                rightBullets.append(cleanedItem)
            } else {
                leftBullets.append(cleanedItem)
            }
        }

        let layout: SlideCard.Layout
        if let explicitLayout {
            layout = explicitLayout
        } else if index == 1 || cleanTitle.contains("封面") {
            layout = .cover
        } else if index == total && (cleanTitle.contains("行动") || cleanTitle.contains("下一步") || cleanTitle.contains("总结") || cleanTitle.contains("附录")) {
            layout = .closing
        } else if !rightBullets.isEmpty {
            layout = .twoColumn
        } else {
            layout = .bullets
        }

        if layout == .twoColumn && rightBullets.isEmpty && leftBullets.count >= 2 {
            let mid = (leftBullets.count + 1) / 2
            rightBullets = Array(leftBullets.dropFirst(mid))
            leftBullets = Array(leftBullets.prefix(mid))
        }

        return SlideCard(
            index: index,
            title: cleanTitle,
            subtitle: subtitle,
            layout: layout,
            bullets: leftBullets,
            rightColumnBullets: rightBullets,
            notes: notes.isEmpty ? nil : notes.joined(separator: " ")
        )
    }

    static let baseCSS = """
    :root { color-scheme: light dark; }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "PingFang SC", sans-serif; line-height: 1.72; background: #f6f3ed; color: #24211d; }
    .document { width: min(860px, calc(100% - 32px)); margin: 0 auto; padding: 48px 0 72px; }
    header, section { background: rgba(255,255,255,.78); border: 1px solid rgba(70,55,35,.12); border-radius: 22px; padding: 24px; margin: 18px 0; box-shadow: 0 18px 50px rgba(70,55,35,.08); }
    h1 { margin: 0; font-size: clamp(2rem, 6vw, 4rem); line-height: 1; letter-spacing: -.04em; }
    h2 { margin: 0 0 12px; font-size: 1.35rem; }
    p { margin: .55em 0; }
    ul { padding-left: 1.2rem; }
    li { margin: .4rem 0; }
    .eyebrow { color: #a35420; font-weight: 800; text-transform: uppercase; letter-spacing: .12em; font-size: .78rem; }
    .summary { font-size: 1.08rem; color: #5b5147; }
    .meta { display: flex; flex-wrap: wrap; gap: 8px; margin-top: 16px; }
    .meta span { border: 1px solid rgba(163,84,32,.25); color: #8a461b; padding: 6px 10px; border-radius: 999px; font-size: .85rem; font-weight: 700; }
    @media (prefers-color-scheme: dark) { body { background: #181614; color: #f6f1ea; } header, section { background: rgba(40,36,31,.86); border-color: rgba(255,255,255,.12); } .summary { color: #d3c7b8; } }
    """

    static let webpageCSS = """
    :root { color-scheme: light dark; }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: Georgia, "Songti SC", serif; background: radial-gradient(circle at top left, #ffe7bd, transparent 34rem), linear-gradient(135deg, #10251f, #0a1115); color: #fffaf0; }
    main { width: min(1080px, calc(100% - 32px)); margin: 0 auto; padding: 56px 0 88px; }
    .hero { min-height: 46vh; display: grid; align-content: center; gap: 18px; }
    .badge { width: fit-content; border: 1px solid rgba(255,250,240,.35); border-radius: 999px; padding: 7px 12px; font: 700 .82rem ui-sans-serif, sans-serif; letter-spacing: .08em; color: #f7c56a; }
    h1 { max-width: 980px; margin: 0; font-size: clamp(2.6rem, 8vw, 6.8rem); line-height: .9; letter-spacing: -.06em; }
    .hero p { max-width: 720px; font-size: clamp(1.1rem, 2vw, 1.45rem); color: rgba(255,250,240,.78); }
    .meta { display: flex; flex-wrap: wrap; gap: 10px; }
    .meta span { background: rgba(255,255,255,.1); border: 1px solid rgba(255,255,255,.14); border-radius: 999px; padding: 8px 12px; font: 700 .88rem ui-sans-serif, sans-serif; }
    .cards { display: grid; grid-template-columns: repeat(auto-fit, minmax(220px, 1fr)); gap: 14px; margin: 24px 0; }
    .card, .content-section { backdrop-filter: blur(18px); background: rgba(255,255,255,.10); border: 1px solid rgba(255,255,255,.16); border-radius: 26px; padding: 22px; box-shadow: 0 24px 80px rgba(0,0,0,.24); }
    .card span { color: #f7c56a; font: 800 .78rem ui-sans-serif, sans-serif; text-transform: uppercase; letter-spacing: .12em; }
    .card p { font-size: 1.05rem; line-height: 1.55; }
    .content-section { margin-top: 16px; }
    .content-section h2 { margin-top: 0; font-size: clamp(1.6rem, 3vw, 2.4rem); }
    .content-section p { color: rgba(255,250,240,.82); line-height: 1.75; }
    """

    static let publishedTextCSS = """
    :root { color-scheme: light dark; }
    * { box-sizing: border-box; }
    body { margin: 0; font-family: Charter, "Songti SC", serif; background: linear-gradient(135deg, #f4ecd9 0%, #cfd8cf 50%, #d7e3ee 100%); color: #211f1b; }
    .page { width: min(980px, calc(100% - 32px)); margin: 0 auto; padding: 52px 0 80px; }
    .hero { padding: 34px; border-radius: 30px; background: rgba(255,255,255,.72); border: 1px solid rgba(40,34,24,.12); box-shadow: 0 24px 80px rgba(43,37,28,.12); }
    .eyebrow { margin: 0 0 12px; color: #9c5229; font: 800 .8rem ui-sans-serif, sans-serif; letter-spacing: .12em; text-transform: uppercase; }
    h1 { margin: 0; font-size: clamp(2.2rem, 6vw, 5rem); line-height: .95; letter-spacing: -.05em; }
    .summary { max-width: 720px; color: #5d574d; font-size: 1.08rem; line-height: 1.72; }
    .paper { margin-top: 18px; padding: clamp(18px, 4vw, 34px); border-radius: 26px; background: rgba(255,255,255,.82); border: 1px solid rgba(40,34,24,.10); box-shadow: 0 18px 60px rgba(43,37,28,.10); }
    pre { margin: 0; white-space: pre-wrap; word-break: break-word; font: 1rem/1.72 ui-monospace, SFMono-Regular, Menlo, monospace; }
    footer { margin-top: 18px; text-align: center; color: rgba(33,31,27,.54); font: 700 .78rem ui-sans-serif, sans-serif; letter-spacing: .08em; }
    @media (prefers-color-scheme: dark) { body { background: radial-gradient(circle at top left, #42341f, transparent 34rem), #101316; color: #f8f0df; } .hero, .paper { background: rgba(31,34,33,.84); border-color: rgba(255,255,255,.12); } .summary { color: #d6cab5; } footer { color: rgba(248,240,223,.54); } }
    """
}
