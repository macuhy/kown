import Foundation

/// Council / Debate / Compare 各阶段的 prompt 构造 + 通知预览,从 AppViewModel 抽出的纯静态逻辑。
/// 无状态、不依赖 viewModel,便于单测。函数间互相调用沿用裸名(同 enum 内静态成员)。
enum PromptBuilders {
    // MARK: - Translate / Rewrite mode

    /// Translate 模式注入到 system prompt 最前面的指令:把用户输入翻译成目标语言;
    /// rewrite 开启时在翻译同时改善措辞与语气。targetLanguage 为空时让模型在中英之间智能互译。
    static func buildTranslateInstruction(targetLanguage: String?, rewrite: Bool) -> String {
        let lang = (targetLanguage?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
        let target: String
        if let lang {
            target = "把用户每次输入的文本翻译成「\(lang)」。"
        } else {
            target = "在中文与英文之间智能互译:输入是中文就译成地道英文,输入是英文(或其它外语)就译成地道简体中文。"
        }
        let toneLine = rewrite
            ? "在忠实原意的前提下,同时润色措辞、理顺语序、让语气自然流畅(不是逐字直译)。"
            : "尽量忠实、准确地翻译,保留原文语气与术语,不要自行增删内容。"
        return """
        你现在是一个专业翻译/改写助手。\(target)
        \(toneLine)
        要求:
        - 只输出翻译/改写后的结果本身,不要加解释、不要加引号、不要复述原文。
        - 保留原文的 Markdown 结构(标题、列表、代码块、链接)与占位符不动。
        - 遇到代码块/命令/专有名词等不该翻译的内容,原样保留。
        - 如果输入本身已经是目标语言,则在不改变语言的前提下按上面的要求做润色(rewrite 开启时)或原样返回(关闭时)。
        """
    }

    static func notificationPreview(
        summaryText: String?,
        chairSummary: String?,
        responses: [String: String],
        panelOrder: [String]
    ) -> String {
        let candidates: [String?] = [
            summaryText,
            chairSummary,
            panelOrder.compactMap { responses[$0] }.first(where: { !$0.isEmpty })
        ]
        let pick = candidates.compactMap { $0 }
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? "已完成,点开查看"
        return String(pick.prefix(120))
    }

    // MARK: - Debate prompt

    static func buildDebateOpeningPrompt(
        originalPrompt: String,
        panel: [ProviderConfig],
        speaker: ProviderConfig,
        totalRounds: Int
    ) -> String {
        var lines: [String] = []
        lines.append("你正在参加一场多模型辩论(共 \(totalRounds) 轮)。你的身份是: \(providerLabel(speaker))。")
        lines.append("其他参与者:")
        for cfg in panel where cfg.id != speaker.id {
            lines.append("- \(providerLabel(cfg))")
        }
        lines.append("")
        lines.append("【辩题 / 用户问题】")
        lines.append(originalPrompt)
        lines.append("")
        lines.append("【第 1 轮:立论】")
        lines.append("请给出你的初始立场,但不要为了反对而反对。目标是逼近正确答案。")
        lines.append("要求:")
        lines.append("1) 先用一句话给结论或倾向。")
        lines.append("2) 给出 3-5 条关键理由 / 证据 / 假设。")
        lines.append("3) 指出你认为最容易被其他模型挑战的薄弱点。")
        lines.append("4) 如果需要其他参与者回应,列出 1-2 个具体追问。")
        lines.append("中文输出,控制在 250-450 字。")
        return lines.joined(separator: "\n")
    }

    /// Debate 模式下每一轮的标题。第 1 轮固定"立论";最后一轮叫"收敛/最终立场";中间叫"反驳 / 修正"。
    static func debateRoundTitle(round: Int, total: Int) -> String {
        if round == 1 { return "立论" }
        if round == total { return total >= 3 ? "收敛 / 最终立场" : "反驳 / 修正" }
        return "反驳 / 修正 #\(round - 1)"
    }

    static func buildDebateRebuttalPrompt(
        originalPrompt: String,
        panel: [ProviderConfig],
        completedRounds: [DebateRound],
        speaker: ProviderConfig,
        totalRounds: Int
    ) -> String {
        let nextRound = completedRounds.count + 1
        let isFinal = nextRound == totalRounds
        var lines: [String] = []
        lines.append("你正在参加一场多模型辩论(共 \(totalRounds) 轮,当前是第 \(nextRound) 轮)。你的身份是: \(providerLabel(speaker))。")
        lines.append("")
        lines.append("【辩题 / 用户问题】")
        lines.append(originalPrompt)
        lines.append("")
        // 自家立论用一句话摘要带过,只把其他模型的完整发言喂回去 —
        // 避免 self-consistency 把 speaker 锚定在自己的旧立场上。
        let speakerKey = speaker.id.uuidString
        if let mySummary = ownSummary(for: speakerKey, in: completedRounds) {
            lines.append("【你上一轮的核心立场(仅供参考,可被推翻)】")
            lines.append(mySummary)
            lines.append("")
        }
        lines.append("【其他模型的发言】")
        lines.append(renderDebateRounds(
            completedRounds,
            panel: panel,
            maxPerAnswer: 1200,
            excludeSpeakerKey: speakerKey
        ))
        lines.append("")
        if isFinal && totalRounds >= 3 {
            lines.append("【第 \(nextRound) 轮:收敛 / 最终立场】")
            lines.append("这是最后一轮,请尽量收敛分歧、给出你的最终结论。")
            lines.append("要求:")
            lines.append("1) 简述本轮你最认同其他模型的 1-2 点(点名来源模型)。")
            lines.append("2) 指出仍未解决的 1-2 个真分歧,说明为什么没法在这一轮内解决。")
            lines.append("3) 给出你的最终结论,以及你对它的置信度(高/中/低)和适用边界。")
            lines.append("中文输出,控制在 250-450 字。")
        } else {
            lines.append("【第 \(nextRound) 轮:反驳 / 修正】")
            lines.append("请阅读其他模型的立论后发言。")
            lines.append("要求:")
            lines.append("1) 指出你同意的 1-2 点(点名来源模型)。")
            lines.append("2) 反驳或修正至少 1 个你认为有问题的观点,格式: @模型名: 你的 X 我不同意,因为 Y。")
            lines.append("3) 如果你的原立场需要改变,明确说明改变了什么、为什么;如果不改变,说明为什么。")
            lines.append("4) 最后给出你更新后的结论。")
            lines.append("中文输出,控制在 250-450 字。")
        }
        return lines.joined(separator: "\n")
    }

    /// 抽取某 speaker 在已完成轮次里最后一条非空发言的前 N 字,作为反驳轮的"自家立场摘要"。
    static func ownSummary(for speakerKey: String, in rounds: [DebateRound]) -> String? {
        for round in rounds.sorted(by: { $0.index > $1.index }) {
            if let text = round.responses[speakerKey]?
                .trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                return shorten(text, max: 240)
            }
        }
        return nil
    }

    static func buildDebateModeratorPrompt(
        originalPrompt: String,
        panel: [ProviderConfig],
        rounds: [DebateRound],
        finalResponses: [String: String],
        finalErrors: [String: String]
    ) -> String {
        var lines: [String] = []
        lines.append("你是这场多模型辩论的主持人兼裁判。请基于辩论全过程做最终归纳,不要再展开新的长篇论证。")
        lines.append("")
        lines.append("【辩题 / 用户问题】")
        lines.append(originalPrompt)
        lines.append("")
        if rounds.isEmpty {
            lines.append("【各模型最终发言】")
            for cfg in panel {
                let key = cfg.id.uuidString
                lines.append("=== \(providerLabel(cfg)) ===")
                if let err = finalErrors[key], !err.isEmpty {
                    lines.append("(调用失败:\(err))")
                } else {
                    lines.append(shorten(finalResponses[key] ?? "(空响应)", max: 1400))
                }
                lines.append("")
            }
        } else {
            lines.append("【辩论记录】")
            lines.append(renderDebateRounds(rounds, panel: panel, maxPerAnswer: 1400))
        }
        lines.append("")
        lines.append("请输出 Markdown,包含:")
        lines.append("**1. 共识**:各方最终基本同意的点(3-5 条)")
        lines.append("**2. 关键分歧**:仍未解决的争议,标注主要模型")
        lines.append("**3. 立场变迁**:对比首轮立论与最终发言,列出哪些模型修正了观点、改了什么、为什么(没有变化的也注明)")
        lines.append("**4. 最强论点**:你认为最有价值的 2-3 个论点及来源")
        lines.append("**5. 最终判断**:给用户一个可执行结论,并说明置信度/风险")
        lines.append("中文输出,控制在 400-750 字。")
        return lines.joined(separator: "\n")
    }

    static func renderDebateRounds(
        _ rounds: [DebateRound],
        panel: [ProviderConfig],
        maxPerAnswer: Int,
        excludeSpeakerKey: String? = nil
    ) -> String {
        var lines: [String] = []
        let byID = Dictionary(uniqueKeysWithValues: panel.map { ($0.id.uuidString, $0) })
        for round in rounds.sorted(by: { $0.index < $1.index }) {
            lines.append("## 第 \(round.index) 轮: \(round.title)")
            let order = round.panelOrder.isEmpty ? panel.map { $0.id.uuidString } : round.panelOrder
            for key in order where key != excludeSpeakerKey {
                guard let cfg = byID[key] else { continue }
                lines.append("=== \(providerLabel(cfg)) ===")
                if let err = round.errors[key], !err.isEmpty {
                    lines.append("(调用失败:\(err))")
                } else {
                    lines.append(shorten(round.responses[key] ?? "(空响应)", max: maxPerAnswer))
                }
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    static func providerLabel(_ cfg: ProviderConfig) -> String {
        "\(cfg.displayName) · \(cfg.model)"
    }

    static func shorten(_ text: String, max: Int) -> String {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > max else { return trimmed }
        return String(trimmed.prefix(max)) + "…"
    }

    // MARK: - Chair 合成 prompt

    static func buildChairPrompt(
        originalPrompt: String,
        panel: [ProviderConfig],
        responses: [String: String],
        errors: [String: String]
    ) -> String {
        var lines: [String] = []
        lines.append("你是这个 council 的主席。其他模型针对同一个问题给出了各自答案，请综合判断。\n")
        lines.append("【问题】")
        lines.append(originalPrompt)
        lines.append("")
        lines.append("【各模型回答】")
        for cfg in panel {
            let key = cfg.id.uuidString
            let label = "\(cfg.displayName) · \(cfg.model)"
            if let err = errors[key], !err.isEmpty {
                lines.append("=== \(label) (调用失败：\(err)) ===")
                lines.append("")
            } else {
                let body = responses[key] ?? ""
                lines.append("=== \(label) ===")
                lines.append(body.isEmpty ? "(空响应)" : body)
                lines.append("")
            }
        }
        lines.append("请用 200-400 字回答：1) 共识与主要分歧；2) 你倾向的结论与理由。中文输出。")
        return lines.joined(separator: "\n")
    }

    /// Council 模式的"总结员" prompt — 中立汇总,不输出立场和倾向。
    /// 如果 chair 已经跑过,把 chair 结论也一并放进材料里(总结可能引用它,但不二次裁断)。
    static func buildSummaryPrompt(
        originalPrompt: String,
        panel: [ProviderConfig],
        responses: [String: String],
        errors: [String: String],
        chairSummary: String?
    ) -> String {
        var lines: [String] = []
        lines.append("你是一个中立的总结员。任务:把以下各家 AI 对同一问题的回答**汇总**,不出立场、不裁断、不二次推理,只做信息提取与去重。")
        lines.append("")
        lines.append("【问题】")
        lines.append(originalPrompt)
        lines.append("")
        lines.append("【各模型回答】")
        for cfg in panel {
            let key = cfg.id.uuidString
            let label = "\(cfg.displayName) · \(cfg.model)"
            if let err = errors[key], !err.isEmpty {
                lines.append("=== \(label) (调用失败:\(err)) ===")
                lines.append("")
            } else {
                let body = responses[key] ?? ""
                lines.append("=== \(label) ===")
                lines.append(body.isEmpty ? "(空响应)" : body)
                lines.append("")
            }
        }
        if let chairSummary, !chairSummary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("【主席综合(可参考,但不要照搬观点)】")
            lines.append(chairSummary)
            lines.append("")
        }
        lines.append("请输出以下三块,Markdown 格式,总长度 250-450 字:")
        lines.append("")
        lines.append("**共识点**:各家都讲到的关键信息(bullet,3-6 条)")
        lines.append("")
        lines.append("**分歧/独家**:某一家提到、其他家没提到或不同意的点(bullet,标注是哪家)")
        lines.append("")
        lines.append("**事实/数字汇总**:涉及到的数字、日期、专有名词、引用链接等硬信息合并去重(bullet)")
        lines.append("")
        lines.append("不要写自己的判断、推荐、结论。中文输出。")
        return lines.joined(separator: "\n")
    }

    // MARK: - 匿名去偏裁判映射

    /// 匿名去偏裁判候选标签映射：将真实厂商/模型名脱敏为 `候选回答 #1 / #2 / ...`（可选洗牌消除位置偏见），
    /// 裁判完成打分/投票/对决后，支持双向还原回真实 ID 与展示名称，消除裁判对自身品牌模型的偏见。
    struct AnonymousJudgeMapping: Sendable, Equatable {
        struct Entry: Sendable, Equatable {
            /// 展示给裁判的 1-based 匿名序号（1, 2, ...）。
            let displayIndex: Int
            /// 展示给裁判的匿名标签，例如 `候选回答 #1`。
            let anonymousLabel: String
            /// 真实候选标识（如 `ProviderConfig.id.uuidString`）。
            let realID: String
            /// 真实展示名称（仅用于还原给用户，绝不拼入匿名裁判 prompt）。
            let realDisplayName: String
            /// 在原始输入列表中的 0-based 下标。
            let originalIndex: Int
        }

        let entries: [Entry]

        /// 简单的确定性伪随机数生成器（SplitMix64），供洗牌单测与可复现裁判使用。
        private struct SeededGenerator: RandomNumberGenerator {
            private var state: UInt64
            init(seed: UInt64) { self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed }
            mutating func next() -> UInt64 {
                state &+= 0x9E3779B97F4A7C15
                var z = state
                z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
                z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
                return z ^ (z >> 31)
            }
        }

        /// 从任意 `(id, displayName)` 列表构建匿名脱敏映射。
        static func build(
            items: [(id: String, displayName: String)],
            shuffled: Bool = false,
            shuffleSeed: UInt64? = nil
        ) -> AnonymousJudgeMapping {
            var indexed = items.enumerated().map { (originalIndex: $0.offset, id: $0.element.id, displayName: $0.element.displayName) }
            if shuffled, indexed.count > 1 {
                if let seed = shuffleSeed {
                    var rng = SeededGenerator(seed: seed)
                    indexed.shuffle(using: &rng)
                } else {
                    indexed.shuffle()
                }
            }
            let entries = indexed.enumerated().map { offset, item in
                let displayIndex = offset + 1
                return Entry(
                    displayIndex: displayIndex,
                    anonymousLabel: "候选回答 #\(displayIndex)",
                    realID: item.id,
                    realDisplayName: item.displayName,
                    originalIndex: item.originalIndex
                )
            }
            return AnonymousJudgeMapping(entries: entries)
        }

        /// 从 `ProviderConfig` 列表构建匿名脱敏映射。
        static func build(
            panel: [ProviderConfig],
            shuffled: Bool = false,
            shuffleSeed: UInt64? = nil
        ) -> AnonymousJudgeMapping {
            build(
                items: panel.map { ($0.id.uuidString, PromptBuilders.providerLabel($0)) },
                shuffled: shuffled,
                shuffleSeed: shuffleSeed
            )
        }

        /// 1-based 匿名序号 → 映射项。
        func entry(forDisplayIndex index: Int) -> Entry? {
            entries.first(where: { $0.displayIndex == index })
        }

        /// 1-based 匿名序号 → 真实 ID。
        func realID(forDisplayIndex index: Int) -> String? {
            entry(forDisplayIndex: index)?.realID
        }

        /// 匿名标签（容忍 `候选回答 #1` / `#1` / `1` / `A` / `B` 等格式）→ 真实 ID。
        func realID(forAnonymousLabel rawLabel: String) -> String? {
            let trimmed = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            if let exact = entries.first(where: { $0.anonymousLabel == trimmed }) {
                return exact.realID
            }
            let upper = trimmed.uppercased()
            // 兼容二选一的 A / B 槽位
            if upper == "A" || upper.hasPrefix("回答 A") || upper.hasPrefix("选手 A") {
                return entry(forDisplayIndex: 1)?.realID
            }
            if upper == "B" || upper.hasPrefix("回答 B") || upper.hasPrefix("选手 B") {
                return entry(forDisplayIndex: 2)?.realID
            }
            // 提取首个数字（如 "#2"、"候选回答 #2"、"2"）
            var digits = ""
            for ch in trimmed {
                if ch.isNumber {
                    digits.append(ch)
                } else if !digits.isEmpty {
                    break
                }
            }
            if let idx = Int(digits) {
                return realID(forDisplayIndex: idx)
            }
            return nil
        }

        /// 真实 ID → 匿名标签（如 `候选回答 #1`）。
        func anonymousLabel(forRealID id: String) -> String? {
            entries.first(where: { $0.realID == id })?.anonymousLabel
        }

        /// 真实 ID → 1-based 匿名序号。
        func displayIndex(forRealID id: String) -> Int? {
            entries.first(where: { $0.realID == id })?.displayIndex
        }

        /// 把裁判评语中的 `候选回答 #1` 等匿名标签还原回真实模型名称，方便向用户展示。
        func revealLabels(in text: String) -> String {
            guard !text.isEmpty else { return text }
            var out = text
            // 从大序号往小序号替换，避免 `#1` 误伤 `#10`。
            for entry in entries.sorted(by: { $0.displayIndex > $1.displayIndex }) {
                out = out.replacingOccurrences(of: entry.anonymousLabel, with: entry.realDisplayName)
                out = out.replacingOccurrences(of: "候选回答#\(entry.displayIndex)", with: entry.realDisplayName)
            }
            return out
        }
    }

    // MARK: - Council 投票打分

    /// Council 投票 prompt — 让 chair 对每家答案按 4 个维度(0-10)打分,输出 JSON。
    /// 用「#序号」标识各家(UUID 当 key 模型容易写错),解析时按序号映射回 providerID。
    /// `anonymize == true` 时彻底隐藏厂商与模型名，改用 `候选回答 #1 / #2` 消除品牌偏见。
    static func buildCouncilVotingPrompt(
        originalPrompt: String,
        panel: [ProviderConfig],
        responses: [String: String],
        errors: [String: String],
        anonymize: Bool = false,
        mapping: AnonymousJudgeMapping? = nil
    ) -> String {
        var lines: [String] = []
        if anonymize || mapping != nil {
            lines.append("你是中立的盲测评审。下面多个匿名候选回答针对同一问题各给了答案,请逐一客观打分(不要猜测模型身份,只看内容质量)。")
        } else {
            lines.append("你是评审。下面多个 AI 针对同一问题各给了答案,请逐一打分(不是综合,而是逐份评分)。")
        }
        lines.append("")
        lines.append("【问题】")
        lines.append(originalPrompt)
        lines.append("")
        lines.append("【各份回答】")

        if let mapping {
            for entry in mapping.entries {
                lines.append("=== \(entry.anonymousLabel) ===")
                if let err = errors[entry.realID], !err.isEmpty {
                    lines.append("(调用失败:\(err))")
                } else {
                    lines.append(shorten(responses[entry.realID] ?? "(空响应)", max: 1200))
                }
                lines.append("")
            }
        } else {
            for (i, cfg) in panel.enumerated() {
                let key = cfg.id.uuidString
                let header = anonymize ? "候选回答 #\(i + 1)" : "#\(i + 1) \(providerLabel(cfg))"
                lines.append("=== \(header) ===")
                if let err = errors[key], !err.isEmpty {
                    lines.append("(调用失败:\(err))")
                } else {
                    lines.append(shorten(responses[key] ?? "(空响应)", max: 1200))
                }
                lines.append("")
            }
        }
        lines.append("请对每份回答在以下维度打 0-10 分(整数):")
        lines.append("- accuracy 准确性 / completeness 完整性 / actionability 可执行性 / clarity 清晰度")
        lines.append("")
        lines.append("**只输出一个 JSON 对象**,不要任何额外文字 / 解释 / Markdown 代码围栏,格式严格如下:")
        lines.append("{\"scores\":{\"1\":{\"accuracy\":8,\"completeness\":7,\"actionability\":6,\"clarity\":9}," +
                     "\"2\":{\"accuracy\":5,\"completeness\":6,\"actionability\":7,\"clarity\":6}},\"rationale\":\"一句话总评\"}")
        if anonymize || mapping != nil {
            lines.append("键 \"1\" \"2\" … 对应上面的 候选回答 #1 / #2 …。rationale 用中文,不超过 80 字。")
        } else {
            lines.append("键 \"1\" \"2\" … 对应上面的 #1 #2 …。rationale 用中文,不超过 80 字。")
        }
        return lines.joined(separator: "\n")
    }

    /// 构造匿名去偏版 Council 投票 prompt，同时返回双向映射表（支持可选洗牌消除位置偏见）。
    static func buildAnonymousCouncilVotingPrompt(
        originalPrompt: String,
        panel: [ProviderConfig],
        responses: [String: String],
        errors: [String: String],
        shuffled: Bool = true,
        shuffleSeed: UInt64? = nil
    ) -> (prompt: String, mapping: AnonymousJudgeMapping) {
        let mapping = AnonymousJudgeMapping.build(panel: panel, shuffled: shuffled, shuffleSeed: shuffleSeed)
        let prompt = buildCouncilVotingPrompt(
            originalPrompt: originalPrompt,
            panel: panel,
            responses: responses,
            errors: errors,
            anonymize: true,
            mapping: mapping
        )
        return (prompt, mapping)
    }

    /// 从模型返回文本里解析投票 JSON,映射回 providerID。失败返回 nil(UI 降级不展示)。
    /// 当传入 `mapping` 时，按匿名序号双向还原回真实 providerID，并把评语里的匿名标签替换为真实模型名。
    static func parseCouncilVote(
        from text: String,
        panel: [ProviderConfig],
        mapping: AnonymousJudgeMapping? = nil
    ) -> CouncilVote? {
        guard let jsonString = extractJSONObject(from: text),
              let data = jsonString.data(using: .utf8) else { return nil }

        struct DTO: Decodable {
            struct S: Decodable { let accuracy: Int?; let completeness: Int?; let actionability: Int?; let clarity: Int? }
            let scores: [String: S]?
            let rationale: String?
        }
        guard let dto = try? JSONDecoder().decode(DTO.self, from: data), let rawScores = dto.scores else { return nil }

        func clamp(_ v: Int?) -> Int { max(0, min(10, v ?? 0)) }
        var scores: [String: CouncilVote.Score] = [:]
        for (idxStr, s) in rawScores {
            let resolvedProviderID: String?
            if let mapping {
                resolvedProviderID = mapping.realID(forAnonymousLabel: idxStr)
            } else if let idx = Int(idxStr), idx >= 1, idx <= panel.count {
                resolvedProviderID = panel[idx - 1].id.uuidString
            } else {
                resolvedProviderID = nil
            }
            guard let providerID = resolvedProviderID else { continue }
            scores[providerID] = CouncilVote.Score(
                accuracy: clamp(s.accuracy), completeness: clamp(s.completeness),
                actionability: clamp(s.actionability), clarity: clamp(s.clarity)
            )
        }
        guard !scores.isEmpty else { return nil }
        let rawRationale = (dto.rationale ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let rationale = mapping?.revealLabels(in: rawRationale) ?? rawRationale
        return CouncilVote(scores: scores, rationale: rationale)
    }

    /// 从一段文本里抠出第一个完整的 JSON 对象({ … }),容忍前后多余文字 / 代码围栏。
    static func extractJSONObject(from text: String) -> String? {
        guard let start = text.firstIndex(of: "{") else { return nil }
        var depth = 0
        var inString = false
        var escaped = false
        var idx = start
        while idx < text.endIndex {
            let ch = text[idx]
            if escaped {
                escaped = false
            } else if ch == "\\" {
                escaped = true
            } else if ch == "\"" {
                inString.toggle()
            } else if !inString {
                if ch == "{" { depth += 1 }
                else if ch == "}" {
                    depth -= 1
                    if depth == 0 { return String(text[start...idx]) }
                }
            }
            idx = text.index(after: idx)
        }
        return nil
    }

    /// Compare 模式的"裁判" prompt — 让模型挑出胜者并说理由,不要综合两家。
    /// `anonymize == true` 时脱敏为 `候选回答 #1 / #2`。
    static func buildJudgePrompt(
        originalPrompt: String,
        panel: [ProviderConfig],
        responses: [String: String],
        errors: [String: String],
        anonymize: Bool = false
    ) -> String {
        var lines: [String] = []
        lines.append(anonymize
            ? "你是中立裁判。两份匿名候选回答针对同一问题给了各自答复,请客观评判哪个更好,而不是综合两家。"
            : "你是裁判。两个 AI 针对同一问题给了各自答复,请评判哪个更好,而不是综合两家。")
        lines.append("")
        lines.append("【问题】")
        lines.append(originalPrompt)
        lines.append("")
        lines.append("【两份回答】")
        for (i, cfg) in panel.enumerated() {
            let key = cfg.id.uuidString
            let mark = i == 0 ? "A" : "B"
            let label = anonymize ? "候选回答 #\(i + 1) (\(mark))" : "\(mark) — \(cfg.displayName) · \(cfg.model)"
            if let err = errors[key], !err.isEmpty {
                lines.append("=== \(label) (调用失败:\(err)) ===")
                lines.append("")
            } else {
                let body = responses[key] ?? ""
                lines.append("=== \(label) ===")
                lines.append(body.isEmpty ? "(空响应)" : body)
                lines.append("")
            }
        }
        lines.append("请在 200 字以内给出:")
        lines.append("1) 关键分歧点(1-2 条)")
        lines.append("2) 判决:A 更好 / B 更好 / 各有千秋 / 都不行,任选其一")
        lines.append("3) 2-3 句理由,具体到事实/逻辑/可执行性而不是文笔")
        lines.append("中文输出。")
        return lines.joined(separator: "\n")
    }

    // MARK: - Tournament(擂台 / 淘汰赛)

    /// 单淘汰赛某一轮的标题:从决赛倒推(决赛 / 半决赛 / 四分之一决赛 / 第 N 轮)。
    /// `matchCount` 是这一轮的对决场数;`isFinalRound` 标记本轮是否决出冠军。
    static func tournamentRoundTitle(matchCount: Int, isFinalRound: Bool) -> String {
        if isFinalRound { return "决赛" }
        switch matchCount {
        case 2: return "半决赛"
        case 3...4: return "四分之一决赛"
        default: return "晋级赛"
        }
    }

    /// Tournament 模式的"对决裁判" prompt — 让裁判在 A、B 两份回答里挑出**胜者**(必须二选一,不能平局)。
    /// 用 `parseTournamentVerdict` 解析返回的 JSON,映射回 winner 是 A 还是 B。
    /// `anonymize == true` 时使用匿名标签 `候选回答 #1 / 候选回答 #2`，隐藏模型品牌名称。
    static func buildTournamentMatchPrompt(
        originalPrompt: String,
        aLabel: String,
        aResponse: String,
        aError: String?,
        bLabel: String,
        bResponse: String,
        bError: String?,
        anonymize: Bool = false
    ) -> String {
        var lines: [String] = []
        lines.append(anonymize
            ? "你是中立的盲测淘汰赛裁判。同一个问题下,两份匿名候选回答展开对决,你必须仅依据回答质量判定哪一方胜出晋级——**必须二选一,不允许平局**。"
            : "你是淘汰赛裁判。同一个问题下,两位选手各给了答案,你必须判定哪一方胜出晋级——**必须二选一,不允许平局**。")
        lines.append("")
        lines.append("【问题】")
        lines.append(originalPrompt)
        lines.append("")
        lines.append(anonymize ? "【候选回答 #1（槽位 A）】" : "【选手 A — \(aLabel)】")
        if let aError, !aError.isEmpty {
            lines.append("(调用失败:\(aError))")
        } else {
            lines.append(shorten(aResponse.isEmpty ? "(空响应)" : aResponse, max: 1600))
        }
        lines.append("")
        lines.append(anonymize ? "【候选回答 #2（槽位 B）】" : "【选手 B — \(bLabel)】")
        if let bError, !bError.isEmpty {
            lines.append("(调用失败:\(bError))")
        } else {
            lines.append(shorten(bResponse.isEmpty ? "(空响应)" : bResponse, max: 1600))
        }
        lines.append("")
        lines.append("评判标准:准确性、完整性、可执行性、逻辑严谨,而不是文笔华丽。若一方调用失败/空响应,另一方直接获胜。")
        lines.append("")
        lines.append("**只输出一个 JSON 对象**,不要任何额外文字 / 解释 / Markdown 代码围栏,格式严格如下:")
        lines.append("{\"winner\":\"A\",\"rationale\":\"一句话理由\"}")
        lines.append("winner 只能是 \"A\" 或 \"B\";rationale 用中文,不超过 80 字。")
        return lines.joined(separator: "\n")
    }

    /// 构造匿名去偏版 Tournament 对决 prompt（含可选洗牌），返回 `(prompt, mapping)`。
    static func buildAnonymousTournamentMatchPrompt(
        originalPrompt: String,
        aID: String,
        aLabel: String,
        aResponse: String,
        aError: String?,
        bID: String,
        bLabel: String,
        bResponse: String,
        bError: String?,
        shuffled: Bool = true,
        shuffleSeed: UInt64? = nil
    ) -> (prompt: String, mapping: AnonymousJudgeMapping) {
        let mapping = AnonymousJudgeMapping.build(
            items: [(aID, aLabel), (bID, bLabel)],
            shuffled: shuffled,
            shuffleSeed: shuffleSeed
        )
        let responseMap = [aID: aResponse, bID: bResponse]
        let errorMap = [aID: aError, bID: bError]
        let firstID = mapping.entries[0].realID
        let secondID = mapping.entries[1].realID
        let prompt = buildTournamentMatchPrompt(
            originalPrompt: originalPrompt,
            aLabel: mapping.entries[0].anonymousLabel,
            aResponse: responseMap[firstID] ?? "",
            aError: errorMap[firstID] ?? nil,
            bLabel: mapping.entries[1].anonymousLabel,
            bResponse: responseMap[secondID] ?? "",
            bError: errorMap[secondID] ?? nil,
            anonymize: true
        )
        return (prompt, mapping)
    }

    /// 解析裁判对决返回:返回 (winnerIsA, rationale)。解析失败返回 nil(调用方据此降级)。
    static func parseTournamentVerdict(from text: String) -> (winnerIsA: Bool, rationale: String)? {
        guard let jsonString = extractJSONObject(from: text),
              let data = jsonString.data(using: .utf8) else { return nil }
        struct DTO: Decodable { let winner: String?; let rationale: String? }
        guard let dto = try? JSONDecoder().decode(DTO.self, from: data) else { return nil }
        let w = (dto.winner ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let rationale = (dto.rationale ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        if w.hasPrefix("A") || w == "1" || w.contains("#1") { return (true, rationale) }
        if w.hasPrefix("B") || w == "2" || w.contains("#2") { return (false, rationale) }
        return nil
    }

    /// 解析匿名对决裁判输出，并通过 `mapping` 双向还原回真实的 `(winnerID, loserID, rationale)`。
    static func parseTournamentVerdict(
        from text: String,
        mapping: AnonymousJudgeMapping
    ) -> (winnerID: String, loserID: String, rationale: String)? {
        guard mapping.entries.count >= 2,
              let parsed = parseTournamentVerdict(from: text) else { return nil }
        let winnerEntry = parsed.winnerIsA ? mapping.entries[0] : mapping.entries[1]
        let loserEntry = parsed.winnerIsA ? mapping.entries[1] : mapping.entries[0]
        return (winnerEntry.realID, loserEntry.realID, mapping.revealLabels(in: parsed.rationale))
    }

    // MARK: - Compare 维度打分裁判

    /// Compare 模式裁判 prompt(带维度打分版)— 让裁判对 A / B 两份回答按 4 维度(0-10)打分,
    /// 并给出胜者 + 一句理由,输出严格 JSON。比只给「胜者」更可视化(对齐 Council 投票)。
    /// `anonymize == true` 时脱敏为 `候选回答 #1 / 候选回答 #2`，避免裁判偏袒自身品牌。
    static func buildCompareScoringPrompt(
        question: String,
        aName: String,
        aResponse: String,
        bName: String,
        bResponse: String,
        anonymize: Bool = false
    ) -> String {
        var lines: [String] = []
        lines.append(anonymize
            ? "你是严谨中立的盲测评审。下面是同一个问题的两份匿名候选回答(候选回答 #1 对应 A / 候选回答 #2 对应 B),请仅按内容质量逐份打分,再判出整体胜者。"
            : "你是严谨中立的评审。下面是同一个问题的两份回答(A / B),请逐份按维度打分,再判出整体胜者。")
        lines.append("")
        lines.append("【问题】")
        lines.append(shorten(question, max: 1200))
        lines.append("")
        lines.append(anonymize ? "【候选回答 #1（槽位 A）】" : "【回答 A · \(aName)】")
        lines.append(shorten(aResponse.isEmpty ? "(空响应)" : aResponse, max: 2400))
        lines.append("")
        lines.append(anonymize ? "【候选回答 #2（槽位 B）】" : "【回答 B · \(bName)】")
        lines.append(shorten(bResponse.isEmpty ? "(空响应)" : bResponse, max: 2400))
        lines.append("")
        lines.append("维度(各 0-10 整数):accuracy 准确性 / completeness 完整性 / actionability 可执行性 / clarity 清晰度。")
        lines.append("**只输出一个 JSON 对象**,不要任何额外文字 / 解释 / Markdown 代码围栏,格式严格如下:")
        lines.append("{\"A\":{\"accuracy\":8,\"completeness\":7,\"actionability\":6,\"clarity\":9}," +
                     "\"B\":{\"accuracy\":5,\"completeness\":6,\"actionability\":7,\"clarity\":6}," +
                     "\"winner\":\"A\",\"rationale\":\"一句话理由\"}")
        lines.append("winner 只能是 \"A\" 或 \"B\";rationale 用中文,不超过 80 字。")
        return lines.joined(separator: "\n")
    }

    /// 构造匿名去偏版 Compare 维度打分 prompt（支持可选洗牌消除位置偏见），返回 `(prompt, mapping)`。
    static func buildAnonymousCompareScoringPrompt(
        question: String,
        aID: String,
        aName: String,
        aResponse: String,
        bID: String,
        bName: String,
        bResponse: String,
        shuffled: Bool = true,
        shuffleSeed: UInt64? = nil
    ) -> (prompt: String, mapping: AnonymousJudgeMapping) {
        let mapping = AnonymousJudgeMapping.build(
            items: [(aID, aName), (bID, bName)],
            shuffled: shuffled,
            shuffleSeed: shuffleSeed
        )
        let responseMap = [aID: aResponse, bID: bResponse]
        let firstID = mapping.entries[0].realID
        let secondID = mapping.entries[1].realID
        let prompt = buildCompareScoringPrompt(
            question: question,
            aName: mapping.entries[0].anonymousLabel,
            aResponse: responseMap[firstID] ?? "",
            bName: mapping.entries[1].anonymousLabel,
            bResponse: responseMap[secondID] ?? "",
            anonymize: true
        )
        return (prompt, mapping)
    }

    /// 解析带维度打分的 Compare 裁判返回。失败返回 nil(调用方降级到纯文本解析)。
    static func parseCompareVerdict(
        from text: String
    ) -> (winnerIsA: Bool, rationale: String, scoreA: CouncilVote.Score, scoreB: CouncilVote.Score)? {
        guard let jsonString = extractJSONObject(from: text),
              let data = jsonString.data(using: .utf8) else { return nil }
        struct S: Decodable { let accuracy: Int?; let completeness: Int?; let actionability: Int?; let clarity: Int? }
        struct DTO: Decodable { let A: S?; let B: S?; let winner: String?; let rationale: String? }
        guard let dto = try? JSONDecoder().decode(DTO.self, from: data),
              let a = dto.A, let b = dto.B else { return nil }
        func clamp(_ v: Int?) -> Int { max(0, min(10, v ?? 0)) }
        func score(_ s: S) -> CouncilVote.Score {
            CouncilVote.Score(accuracy: clamp(s.accuracy), completeness: clamp(s.completeness),
                              actionability: clamp(s.actionability), clarity: clamp(s.clarity))
        }
        let scoreA = score(a), scoreB = score(b)
        let w = (dto.winner ?? "").trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let rationale = (dto.rationale ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let winnerIsA: Bool
        if w.hasPrefix("A") || w == "1" || w.contains("#1") { winnerIsA = true }
        else if w.hasPrefix("B") || w == "2" || w.contains("#2") { winnerIsA = false }
        else { winnerIsA = scoreA.total >= scoreB.total }   // winner 缺失/异常时按总分裁定
        return (winnerIsA, rationale, scoreA, scoreB)
    }

    /// 解析匿名 Compare 维度打分结果，并通过 `mapping` 还原回真实的 `winnerID` / `loserID` 与 `scoresByRealID`。
    static func parseCompareVerdict(
        from text: String,
        mapping: AnonymousJudgeMapping
    ) -> (winnerID: String, loserID: String, rationale: String, scoresByRealID: [String: CouncilVote.Score])? {
        guard mapping.entries.count >= 2,
              let parsed = parseCompareVerdict(from: text) else { return nil }
        let first = mapping.entries[0]
        let second = mapping.entries[1]
        let winner = parsed.winnerIsA ? first : second
        let loser = parsed.winnerIsA ? second : first
        let scores: [String: CouncilVote.Score] = [
            first.realID: parsed.scoreA,
            second.realID: parsed.scoreB
        ]
        return (winner.realID, loser.realID, mapping.revealLabels(in: parsed.rationale), scores)
    }
}
