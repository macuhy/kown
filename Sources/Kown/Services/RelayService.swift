import Foundation

/// 接力流水线与多层 Mixture-of-Agents(MoA):
/// 1) 串行接力精炼:模型 A 起草(或零冗余复用已有初稿)→ 换厂商模型 B 批判改写 → 模型 C 润色定稿;
/// 2) 多模型匿名交叉审稿(Layer 2 MoA):将各参赛模型初稿匿名编号为 #A/#B/#C,
///    交叉审阅他家回答互补盲区,再由聚合模型输出精炼终稿。
///
/// 实现复用 `ChainRunner` 的占位符替换与单步流式思路(`{{input}}` / `{{prev}}`),
/// 每站失败即中断或优雅降级、保留已完成阶段(绝不变砖),用量记进 `UsageStore`。
enum RelayService {
    /// 单步执行器类型(默认走真实流式 `runStage`,单测可注入桩函数验证调用次数)。
    typealias StageRunner = @MainActor (ProviderConfig, String) async -> (text: String, error: String?)

    /// 一站的配置:类型 + 标题 + 指令模板(支持 `{{input}}` / `{{prev}}` 占位符) + 指定模型(可选)。
    /// 当 `prebuiltOutput` 非空时直接复用为已完成产出,跳过该站 LLM 调用(零冗余 Token)。
    struct StageSpec: Sendable {
        let kind: String           // draft / critique / polish
        let title: String
        let instruction: String
        /// 指定 (provider, model);nil = 自动挑一个「尽量与上一站不同厂商」的 enabled 非 CLI provider。
        var choice: ProviderModelChoice?
        /// 已有现成产出(如首站复用 `existingDraft`):非空时直接作为本站输出,不发 LLM 请求。
        var prebuiltOutput: String? = nil
        /// 复用现成产出时用于展示的模型标签。
        var prebuiltModelLabel: String? = nil
        /// 复用现成产出时原模型 providerID(用于下站尽量避开同厂商)。
        var prebuiltProviderID: String? = nil
    }

    /// 供 Layer 2 匿名交叉审稿输入的单个模型初稿。
    struct AnonymousDraft: Sendable, Hashable {
        let providerID: String
        let displayName: String
        let model: String
        let text: String
        var providerKind: ProviderKind? = nil
    }

    /// Layer 2 匿名交叉审稿 + Layer 3 聚合精炼结果(可独立持久化,不修改 `Turn` 结构体)。
    struct MoACrossReviewResult: Identifiable, Codable, Hashable, Sendable {
        struct LabeledDraft: Identifiable, Codable, Hashable, Sendable {
            var id: String { label }
            /// 匿名编号,如 `#A`、`#B`、`#C`。
            let label: String
            let providerID: String
            let displayName: String
            let model: String
            /// 初稿摘要预览(供 UI 展开溯源)。
            let excerpt: String
        }

        struct PeerReview: Identifiable, Codable, Hashable, Sendable {
            let id: UUID
            /// 审稿模型对应的匿名身份(如 `#A`),审阅其余他家回答。
            let reviewerLabel: String
            let providerID: String
            let modelLabel: String
            let text: String
            let error: String?

            init(id: UUID = UUID(),
                 reviewerLabel: String,
                 providerID: String,
                 modelLabel: String,
                 text: String,
                 error: String? = nil) {
                self.id = id
                self.reviewerLabel = reviewerLabel
                self.providerID = providerID
                self.modelLabel = modelLabel
                self.text = text
                self.error = error
            }
        }

        let id: UUID
        let createdAt: Date
        /// 匿名编号映射表(Layer 1 初稿)。
        let drafts: [LabeledDraft]
        /// Layer 2 各模型交叉审稿意见。
        let peerReviews: [PeerReview]
        /// Layer 3 汇总精炼后的最终答案。
        let finalAnswer: String
        /// 精炼摘要说明(吸收了哪些盲区互补与修正)。
        let summaryNote: String
        let aggregatorProviderID: String
        let aggregatorLabel: String

        init(id: UUID = UUID(),
             createdAt: Date = Date(),
             drafts: [LabeledDraft],
             peerReviews: [PeerReview],
             finalAnswer: String,
             summaryNote: String = "",
             aggregatorProviderID: String,
             aggregatorLabel: String) {
            self.id = id
            self.createdAt = createdAt
            self.drafts = drafts
            self.peerReviews = peerReviews
            self.finalAnswer = finalAnswer
            self.summaryNote = summaryNote
            self.aggregatorProviderID = aggregatorProviderID
            self.aggregatorLabel = aggregatorLabel
        }
    }

    /// 单段送进 prompt 的上一站产出最大字符数(防上下文炸开)。
    static let maxPrevChars = 8000
    /// Layer 2 交叉审稿单篇初稿最大字符数。
    static let maxCrossReviewDraftChars = 3200
    /// 单站输出 token 上限。
    static let maxTokens = 2400

    /// 默认三段流水线:起草 → 批判改写 → 润色定稿。
    /// `existingDraft` 非空时第一站直接复用 `prebuiltOutput` 作为已完成首站产出(零额外 LLM 调用,
    /// 直接由 B/C 执行批判改写与润色定稿);为空则让 A 现起草。
    static func defaultStages(
        existingDraft: String,
        existingModelLabel: String? = nil,
        existingProviderID: String? = nil
    ) -> [StageSpec] {
        let trimmedDraft = existingDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        let hasDraft = !trimmedDraft.isEmpty
        let draftStage = StageSpec(
            kind: "draft",
            title: "起草",
            instruction: hasDraft
                ? ""
                : "请针对下面的问题写一份扎实、完整的初稿答案(可用 Markdown)。\n\n【问题】\n{{input}}",
            choice: nil,
            prebuiltOutput: hasDraft ? trimmedDraft : nil,
            prebuiltModelLabel: hasDraft ? (existingModelLabel ?? "已有初稿 · 直接复用") : nil,
            prebuiltProviderID: hasDraft ? existingProviderID : nil
        )
        return [
            draftStage,
            StageSpec(
                kind: "critique", title: "批判改写",
                instruction: """
                你是另一个厂商的资深审稿模型。下面是一个问题和一份初稿。请先在心里找出初稿的问题\
                (事实错误、遗漏、含糊、逻辑漏洞、缺乏依据),再直接给出一份**更准确、更完整、更有依据**的改写稿。
                只输出改写后的完整答案(Markdown),不要单独罗列批评。

                【问题】
                {{input}}

                【初稿】
                {{prev}}
                """),
            StageSpec(
                kind: "polish", title: "润色定稿",
                instruction: """
                下面是一个问题和一份已经过改写的答案。请在不改变事实与结论的前提下做最后润色:\
                理顺结构、统一术语、删冗去重、让表达更清晰流畅。输出润色后的完整定稿(Markdown)。

                【问题】
                {{input}}

                【待润色答案】
                {{prev}}
                """)
        ]
    }

    /// 跑整条流水线。`providers` 取 AppViewModel 当前 provider 列表(用于自动挑选与解析指定模型)。
    /// `stageRunner` 仅用于测试注入;生产环境传 nil 走 `runStage`。
    /// 返回各阶段记录;一站都没成功(连起草都失败)时返回 nil。
    @MainActor
    static func run(
        question: String,
        stages: [StageSpec],
        providers: [ProviderConfig],
        stageRunner: StageRunner? = nil
    ) async -> RelayResult? {
        let trimmedQ = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedQ.isEmpty, !stages.isEmpty else { return nil }

        // 可用的 enabled 非 CLI provider(自动挑选池)。
        let pool = providers.filter { $0.enabled && !$0.kind.isCLI }
        let needsLLM = stages.contains {
            ($0.prebuiltOutput ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard !needsLLM || !pool.isEmpty else { return nil }

        let runner: StageRunner = stageRunner ?? runStage
        var out: [RelayResult.Stage] = []
        var prev = ""
        var lastKind: ProviderKind? = nil
        var anySuccess = false

        for spec in stages {
            // 已有初稿/预置产出:零 LLM 调用,直接作为本站完成结果传递给下一站 {{prev}}。
            if let prebuilt = spec.prebuiltOutput?.trimmingCharacters(in: .whitespacesAndNewlines),
               !prebuilt.isEmpty {
                let providerID = spec.prebuiltProviderID ?? ""
                let label = spec.prebuiltModelLabel ?? "已有初稿 · 直接复用"
                out.append(.init(kind: spec.kind, title: spec.title, providerID: providerID,
                                 modelLabel: label, text: prebuilt, error: nil))
                anySuccess = true
                prev = snippet(prebuilt, max: maxPrevChars)
                if !providerID.isEmpty,
                   let matched = pool.first(where: { $0.id.uuidString == providerID }) {
                    lastKind = matched.kind
                }
                continue
            }

            // 解析本站用哪个 provider:指定优先;否则挑一个「厂商不同于上一站」的,挑不到就用池首个。
            let cfg = resolveConfig(spec: spec, pool: pool, avoidKind: lastKind)
            guard let cfg else {
                out.append(.init(kind: spec.kind, title: spec.title, providerID: "",
                                 modelLabel: "无可用模型", text: "", error: "没有可用模型"))
                break
            }
            let label = "\(cfg.displayName) · \(cfg.model)"
            let prompt = ChainRunner.fill(spec.instruction, input: trimmedQ, prev: prev)

            let (text, error) = await runner(cfg, prompt)
            out.append(.init(kind: spec.kind, title: spec.title, providerID: cfg.id.uuidString,
                             modelLabel: label, text: text, error: error))
            // 失败且无产出 → 中断,保留已完成阶段(后续站没有可接的 {{prev}} 也没意义)。
            if error != nil, text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                break
            }
            anySuccess = true
            prev = snippet(text, max: maxPrevChars)
            lastKind = cfg.kind
        }

        guard anySuccess else { return nil }
        return RelayResult(stages: out)
    }

    // MARK: - Layer 2 匿名交叉审稿与聚合精炼 (MoA)

    /// 生成匿名模型编号:`0 -> #A`, `1 -> #B`, ..., `25 -> #Z`, `26 -> #AA`。
    static func anonymousLabel(for index: Int) -> String {
        let letters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        var n = max(0, index)
        var chars: [Character] = []
        repeat {
            chars.append(letters[n % 26])
            n = n / 26 - 1
        } while n >= 0
        return "#" + String(chars.reversed())
    }

    /// 构造 Layer 2 匿名交叉审稿 prompt:隐去所有厂商/模型名,只用 `#A/#B/#C` 标识。
    static func buildCrossReviewPrompt(
        question: String,
        ownLabel: String,
        labeledDrafts: [(label: String, text: String)]
    ) -> String {
        var lines: [String] = []
        lines.append("你是多层 Mixture-of-Agents 匿名交叉审稿评审员(当前匿名代号 \(ownLabel))。")
        lines.append("下面给出了同一个问题下多位匿名模型(#A/#B/#C…)的初稿回答。")
        lines.append("请重点审阅**其他匿名模型**的回答(并与 \(ownLabel) 自身视角对照),完成三件事:")
        lines.append("1) 指出各匿名稿件中的事实漏洞、逻辑跳跃或遗漏的边界条件(引用具体编号如 #B);")
        lines.append("2) 提炼他家回答中值得吸收的互补优势与关键证据;")
        lines.append("3) 给出一段精炼的补充改进建议(中文,条理清晰,控制在 400 字以内)。")
        lines.append("")
        lines.append("【问题】")
        lines.append(snippet(question, max: 1400))
        lines.append("")
        for item in labeledDrafts {
            let tag = item.label == ownLabel ? "\(item.label)(你的初稿)" : "\(item.label)(同行初稿)"
            lines.append("=== 匿名稿件 \(tag) ===")
            lines.append(snippet(item.text, max: maxCrossReviewDraftChars))
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    /// 构造 Layer 3 聚合精炼 prompt:融合所有匿名初稿与 Layer 2 交叉审稿意见,输出精炼终稿。
    static func buildAggregationPrompt(
        question: String,
        labeledDrafts: [(label: String, text: String)],
        peerReviews: [(reviewerLabel: String, text: String)]
    ) -> String {
        var lines: [String] = []
        lines.append("你是 Mixture-of-Agents 最终聚合主编。你将看到同一个问题下:")
        lines.append("- Layer 1:多位匿名模型(#A/#B/#C…)的独立初稿;")
        lines.append("- Layer 2:各模型彼此匿名交叉审稿找出的盲区、纠错与互补意见。")
        lines.append("")
        lines.append("请综合以上两层信息,剔除被指出的错误与幻觉,补齐各家盲区,输出一份比任何单一初稿都更准确、完整、结构清晰的终稿。")
        lines.append("")
        lines.append("【问题】")
        lines.append(snippet(question, max: 1400))
        lines.append("")
        lines.append("【Layer 1 匿名初稿】")
        for d in labeledDrafts {
            lines.append("--- \(d.label) ---")
            lines.append(snippet(d.text, max: 2400))
            lines.append("")
        }
        lines.append("【Layer 2 匿名交叉审稿意见】")
        for r in peerReviews {
            lines.append("--- 审稿人 \(r.reviewerLabel) ---")
            lines.append(snippet(r.text, max: 1800))
            lines.append("")
        }
        lines.append("请严格按以下两段输出(中文):")
        lines.append("【精炼要点】")
        lines.append("<2-4 句简述本轮交叉审稿修正了哪些问题、融合了哪些匿名稿件的互补优势>")
        lines.append("【最终定稿】")
        lines.append("<完整、可直接交付的 Markdown 终稿>")
        return lines.joined(separator: "\n")
    }

    /// 解析聚合输出中的「【精炼要点】」与「【最终定稿】」两段。容错:无标记时整段作为终稿。
    static func parseAggregationOutput(_ raw: String) -> (finalAnswer: String, summaryNote: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return ("", "") }

        let noteMarkers = ["【精炼要点】", "【精煉要點】", "精炼要点:", "精炼要点："]
        let finalMarkers = ["【最终定稿】", "【最終定稿】", "最终定稿:", "最终定稿：", "【最优答案】"]

        func find(_ markers: [String]) -> Range<String.Index>? {
            for m in markers {
                if let r = text.range(of: m) { return r }
            }
            return nil
        }

        let noteRange = find(noteMarkers)
        let finalRange = find(finalMarkers)
        if let finalRange {
            let answer = String(text[finalRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            var note = ""
            if let noteRange, noteRange.upperBound <= finalRange.lowerBound {
                note = String(text[noteRange.upperBound..<finalRange.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            if !answer.isEmpty {
                return (answer, note)
            }
        }
        return (text, "")
    }

    /// 执行多层 MoA 匿名交叉审稿与聚合精炼:
    /// - Layer 1: 复用传入的多模型初稿(零重复生成),赋予匿名编号 `#A/#B/#C`
    /// - Layer 2: 各参赛模型匿名交叉审阅他家回答(最多并发 4 位审稿员)
    /// - Layer 3: 聚合模型融合初稿与交叉审稿意见,产出精炼终稿
    @MainActor
    static func runCrossReviewMoA(
        question: String,
        drafts: [AnonymousDraft],
        providers: [ProviderConfig],
        aggregator: ProviderConfig? = nil,
        stageRunner: StageRunner? = nil
    ) async -> MoACrossReviewResult? {
        let trimmedQ = question.trimmingCharacters(in: .whitespacesAndNewlines)
        let validDrafts = drafts.filter { !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !trimmedQ.isEmpty, validDrafts.count >= 2 else { return nil }

        let pool = providers.filter { $0.enabled && !$0.kind.isCLI }
        guard !pool.isEmpty else { return nil }

        let runner: StageRunner = stageRunner ?? runStage

        // Layer 1: 构建匿名编号映射。
        let labeledPairs: [(draft: AnonymousDraft, label: String)] = validDrafts.enumerated().map { idx, d in
            (d, anonymousLabel(for: idx))
        }
        let labeledDraftSnapshots: [MoACrossReviewResult.LabeledDraft] = labeledPairs.map { pair in
            MoACrossReviewResult.LabeledDraft(
                label: pair.label,
                providerID: pair.draft.providerID,
                displayName: pair.draft.displayName,
                model: pair.draft.model,
                excerpt: snippet(pair.draft.text, max: 180)
            )
        }
        let promptDraftInputs: [(label: String, text: String)] = labeledPairs.map { ($0.label, $0.draft.text) }

        // 为每位参赛初稿解析 Layer 2 审稿模型(最多 4 位,避免成本失控)。
        let reviewerSlots = Array(labeledPairs.prefix(4))
        var reviewTasks: [(label: String, cfg: ProviderConfig, task: Task<(text: String, error: String?), Never>)] = []
        for (idx, slot) in reviewerSlots.enumerated() {
            let reviewerCfg: ProviderConfig = {
                if let live = pool.first(where: { $0.id.uuidString == slot.draft.providerID }) {
                    return live
                }
                return pool[idx % pool.count]
            }()
            let prompt = buildCrossReviewPrompt(
                question: trimmedQ,
                ownLabel: slot.label,
                labeledDrafts: promptDraftInputs
            )
            let task = Task { @MainActor in
                await runner(reviewerCfg, prompt)
            }
            reviewTasks.append((slot.label, reviewerCfg, task))
        }

        // 按原始顺序收集 Layer 2 审稿意见。
        var peerReviews: [MoACrossReviewResult.PeerReview] = []
        for item in reviewTasks {
            let (text, error) = await item.task.value
            peerReviews.append(.init(
                reviewerLabel: item.label,
                providerID: item.cfg.id.uuidString,
                modelLabel: "\(item.cfg.displayName) · \(item.cfg.model)",
                text: text.trimmingCharacters(in: .whitespacesAndNewlines),
                error: error
            ))
        }

        let successfulReviews = peerReviews.filter { !$0.text.isEmpty }
        guard !successfulReviews.isEmpty else { return nil }

        // Layer 3: 聚合模型产出精炼终稿。
        let aggCfg: ProviderConfig = {
            if let aggregator, !aggregator.kind.isCLI { return aggregator }
            return pool.first!
        }()
        let aggPrompt = buildAggregationPrompt(
            question: trimmedQ,
            labeledDrafts: promptDraftInputs,
            peerReviews: successfulReviews.map { ($0.reviewerLabel, $0.text) }
        )
        let (aggRaw, _) = await runner(aggCfg, aggPrompt)
        let parsed = parseAggregationOutput(aggRaw)

        let finalAnswer: String
        let summaryNote: String
        if !parsed.finalAnswer.isEmpty {
            finalAnswer = parsed.finalAnswer
            summaryNote = parsed.summaryNote
        } else {
            // 聚合失败时优雅降级为第一份有效交叉审稿产出,绝不白跑。
            finalAnswer = successfulReviews.first?.text ?? ""
            summaryNote = "聚合模型未返回终稿,已回退展示交叉审稿结果。"
        }
        guard !finalAnswer.isEmpty else { return nil }

        return MoACrossReviewResult(
            drafts: labeledDraftSnapshots,
            peerReviews: peerReviews,
            finalAnswer: finalAnswer,
            summaryNote: summaryNote,
            aggregatorProviderID: aggCfg.id.uuidString,
            aggregatorLabel: "\(aggCfg.displayName) · \(aggCfg.model)"
        )
    }

    /// 挑本站的 ProviderConfig:指定 choice 优先(覆写 model);否则在 pool 里优先选厂商 != avoidKind 的,
    /// 没有就退回 pool 首个(单 provider 场景下三站会落到同一家,仍可跑)。
    private static func resolveConfig(
        spec: StageSpec, pool: [ProviderConfig], avoidKind: ProviderKind?
    ) -> ProviderConfig? {
        if let choice = spec.choice,
           var cfg = pool.first(where: { $0.id == choice.providerID }) {
            cfg.model = choice.model
            return cfg
        }
        if let avoidKind, let diff = pool.first(where: { $0.kind != avoidKind }) {
            return diff
        }
        return pool.first
    }

    /// 跑单站流式,收满文本;usage 记进 UsageStore。返回(文本, 错误)。
    @MainActor
    private static func runStage(config: ProviderConfig, prompt: String) async -> (text: String, error: String?) {
        var collected = ""
        do {
            let apiKey = config.kind.needsAPIKey ? (try KeychainStore.load(id: config.id)) : ""
            let client = ProviderRegistry.client(for: config.kind)
            let options = ChatOptions(systemPrompt: nil,
                                      temperature: config.temperature,
                                      maxTokens: config.maxTokens ?? maxTokens)
            for try await chunk in client.stream(prompt: prompt, options: options, config: config, apiKey: apiKey) {
                if Task.isCancelled { return (collected, "已取消") }
                switch chunk {
                case .text(let t):
                    collected += t
                case .usage(let input, let output, let cached):
                    UsageStore.shared.record(providerKind: config.kind, model: config.model,
                                             inputTokens: input, outputTokens: output, cachedTokens: cached)
                default:
                    break
                }
            }
            return (collected, nil)
        } catch is CancellationError {
            return (collected, "已取消")
        } catch {
            return (collected, error.localizedDescription)
        }
    }

    private static func snippet(_ text: String, max: Int) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count <= max { return t }
        return String(t.prefix(max)) + "…"
    }
}
