import Foundation
import Observation

/// 提炼引擎单家模型回答的输入载荷。
struct GlanceResponseEntry: Identifiable, Hashable, Sendable {
    let id: UUID
    let providerName: String
    let modelName: String
    let responseText: String
    /// 可选显式槽位代号（未指定时自动按顺序分配 `"A"`、`"B"`、`"C"`...）。
    let slotCode: String?

    init(
        id: UUID = UUID(),
        providerName: String,
        modelName: String,
        responseText: String,
        slotCode: String? = nil
    ) {
        self.id = id
        self.providerName = providerName
        self.modelName = modelName
        self.responseText = responseText
        self.slotCode = slotCode
    }
}

// MARK: - 结论提炼引擎（即时启发式 + 可选 LLM 结构化精炼）

/// 将 2~6 家 AI 的长文本回答即时提炼为「四个 AI，一眼看结论」2×2 速览卡片摘要。
///
/// - `extractInstant(...)`：纯本地零延迟启发式抽取（毫秒级完成），自动提取 1~4 字核心结论、
///   ≤28 字干净一句话理由、聚类多数派/少数异议派并生成顶部共识与分歧文案。
/// - `refineWithLLM(...)`：可选异步调用快模型输出更传神的结构化 JSON，并自动落盘到 `GlanceVerdictStore`。
enum GlanceVerdictExtractor {
    /// 一句话理由最大字符长度。
    static let maxReasonLength = 28
    /// 核心大字结论最大字符长度（中文）。
    static let maxHeroVerdictLength = 4
    /// 英文完整词核心结论最大字符长度（避免 4 字符把英文单词腰斩成乱码）。
    static let maxEnglishHeroVerdictLength = 12
    /// 送入 LLM 精炼时单家回答的最大截断字符数。
    static let maxAnswerCharsForLLM = 1_500
    /// LLM 精炼最大输出 token 数。
    static let maxTokensForLLM = 700

    private static let slotLetters = ["A", "B", "C", "D", "E", "F", "G", "H"]

    // MARK: - 即时零延迟启发式提炼

    /// 从 2~6 家模型的原始回答中即时提炼速览结论摘要（无网络请求）。
    static func extractInstant(
        turnID: UUID? = nil,
        prompt: String,
        entries: [GlanceResponseEntry],
        anonymizeLabels: Bool = false
    ) -> GlanceVerdictSummary {
        let trimmedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let activeEntries = entries.filter {
            !$0.responseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        let sourceEntries = activeEntries.isEmpty ? entries : activeEntries
        let questionAxis = detectQuestionAxis(prompt: trimmedPrompt)

        var rawCards: [GlanceVerdictCardItem] = []
        rawCards.reserveCapacity(sourceEntries.count)

        for (index, entry) in sourceEntries.enumerated() {
            let slot = normalizedSlotCode(entry.slotCode, index: index)
            let label = anonymizeLabels
                ? "AI \(slot)"
                : shortDisplayLabel(providerName: entry.providerName, modelName: entry.modelName, slotCode: slot)
            let cleaned = stripMarkdown(entry.responseText)
            let pureCode = detectPureCodeResponse(raw: entry.responseText, cleaned: cleaned)
            let verdict: String
            let reason: String
            if pureCode.isPureCode {
                verdict = "代码方案"
                if let lang = pureCode.language {
                    reason = clampOneLineReason("已提供 \(lang) 代码实现，点击查看详情。", maxLength: maxReasonLength)
                } else {
                    reason = clampOneLineReason("已提供代码实现，点击查看完整源码。", maxLength: maxReasonLength)
                }
            } else {
                verdict = extractHeroVerdict(from: cleaned, axis: questionAxis)
                reason = extractOneLineReason(from: cleaned, heroVerdict: verdict, maxLength: maxReasonLength)
            }

            rawCards.append(
                GlanceVerdictCardItem(
                    id: entry.id,
                    slotCode: slot,
                    displayLabel: label,
                    providerName: entry.providerName,
                    modelName: entry.modelName,
                    heroVerdict: verdict,
                    oneLineReason: reason,
                    isMinorityDissent: false
                )
            )
        }

        let clustered = applyConsensusClustering(to: rawCards, prompt: trimmedPrompt)
        return GlanceVerdictSummary(
            turnID: turnID,
            prompt: trimmedPrompt,
            consensusHeadline: clustered.headline,
            divergenceSubtitle: clustered.divergence,
            cards: clustered.cards,
            source: .instantHeuristic,
            generatedAt: Date()
        )
    }

    /// 便捷入口：直接从历史 `Turn` 提取速览结论摘要。
    static func extractInstant(
        from turn: Turn,
        anonymizeLabels: Bool = false
    ) -> GlanceVerdictSummary {
        let configs = turn.orderedPanelConfigs
        let entries: [GlanceResponseEntry] = configs.compactMap { cfg in
            let key = cfg.id.uuidString
            let text = (turn.responses[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return GlanceResponseEntry(
                id: cfg.id,
                providerName: cfg.displayName,
                modelName: cfg.model,
                responseText: text
            )
        }
        return extractInstant(
            turnID: turn.id,
            prompt: turn.prompt,
            entries: entries,
            anonymizeLabels: anonymizeLabels
        )
    }

    /// 基于提问与各模型回答内容（模型标识、字符长度与稳定 FNV-1a 64-bit 哈希）生成内容指纹。
    /// 防止单卡重试或换模型重答后 `turn.id` 不变却错误命中过期旧缓存。
    static func contentFingerprint(prompt: String, entries: [GlanceResponseEntry]) -> String {
        var components: [String] = []
        components.reserveCapacity(entries.count + 1)
        let normalizedPrompt = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        components.append("p:\(normalizedPrompt.utf8.count):\(fnv1a64Hex(normalizedPrompt))")
        for entry in entries {
            let trimmed = entry.responseText.trimmingCharacters(in: .whitespacesAndNewlines)
            let meta = "\(entry.id.uuidString)|\(entry.providerName)|\(entry.modelName)"
            components.append("\(fnv1a64Hex(meta)):\(trimmed.utf8.count):\(fnv1a64Hex(trimmed))")
        }
        return fnv1a64Hex(components.joined(separator: "\n"))
    }

    /// 便捷入口：直接为 `Turn` 计算内容指纹。
    static func contentFingerprint(for turn: Turn) -> String {
        let entries: [GlanceResponseEntry] = turn.orderedPanelConfigs.map { cfg in
            let key = cfg.id.uuidString
            return GlanceResponseEntry(
                id: cfg.id,
                providerName: cfg.displayName,
                modelName: cfg.model,
                responseText: turn.responses[key] ?? ""
            )
        }
        return contentFingerprint(prompt: turn.prompt, entries: entries)
    }

    private static func fnv1a64Hex(_ text: String) -> String {
        var hash: UInt64 = 0xcbf29ce484222325
        let prime: UInt64 = 0x100000001b3
        for byte in text.utf8 {
            hash ^= UInt64(byte)
            hash = hash &* prime
        }
        return String(format: "%016llx", hash)
    }

    // MARK: - 可选 LLM 结构化精炼

    /// 使用快模型（主席优先，否则首个非 CLI 启用模型）精炼更传神的 1~4 字大字结论与分歧短句。
    /// 失败、无可用模型或解析失败时无缝退回原 `summary`，并在成功时按 `turnID` 与内容指纹写入缓存。
    @MainActor
    static func refineWithLLM(
        summary: GlanceVerdictSummary,
        entries: [GlanceResponseEntry],
        chair: ProviderConfig?,
        firstEnabled: ProviderConfig?,
        store: GlanceVerdictStore? = .shared
    ) async -> GlanceVerdictSummary {
        let fingerprint = contentFingerprint(prompt: summary.prompt, entries: entries)
        if let turnID = summary.turnID,
           let cached = store?.summary(for: turnID, expectedFingerprint: fingerprint),
           cached.source == .llmRefined {
            return cached
        }

        let validEntries = entries.filter {
            !$0.responseText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
        guard validEntries.count >= 2,
              let provider = chair ?? firstEnabled,
              !provider.kind.isCLI else {
            return summary
        }

        let llmPrompt = buildRefinementPrompt(
            prompt: summary.prompt,
            cards: summary.cards,
            entries: validEntries
        )

        do {
            let apiKey = try KeychainStore.load(id: provider.id)
            let client = ProviderRegistry.client(for: provider.kind)
            let options = ChatOptions(
                systemPrompt: "你是多模型结论速览编辑。请把多个 AI 对同一问题的回答提炼为极简大字结论（1~4字）与一句话理由（≤28字），并输出严格 JSON，不要包含额外说明。",
                temperature: 0.15,
                maxTokens: maxTokensForLLM
            )
            var collected = ""
            for try await chunk in client.stream(prompt: llmPrompt, options: options, config: provider, apiKey: apiKey) {
                if case .text(let text) = chunk {
                    collected += text
                }
                if collected.count >= 6_000 { break }
            }
            guard let refined = parseLLMRefinementJSON(collected, fallback: summary) else {
                return summary
            }
            if refined.turnID != nil {
                store?.save(refined, contentFingerprint: fingerprint)
            }
            return refined
        } catch {
            return summary
        }
    }

    /// 解析 LLM 精炼返回的 JSON，并与原卡片元数据对齐后重新校验少数派高亮。
    static func parseLLMRefinementJSON(
        _ raw: String,
        fallback: GlanceVerdictSummary
    ) -> GlanceVerdictSummary? {
        guard let jsonString = extractJSONObject(raw),
              let data = jsonString.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }

        guard let rawCards = obj["cards"] as? [[String: Any]], !rawCards.isEmpty else {
            return nil
        }

        // 按 slotCode 建立映射，容错大小写及 "AI A" 前缀。
        var refinedBySlot: [String: (verdict: String, reason: String)] = [:]
        for item in rawCards {
            let rawSlot = (item["slotCode"] as? String ?? item["slot"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .uppercased()
                .replacingOccurrences(of: "AI ", with: "")
                .replacingOccurrences(of: "AI", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawVerdict = (item["heroVerdict"] as? String ?? item["verdict"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let rawReason = (item["oneLineReason"] as? String ?? item["reason"] as? String ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !rawSlot.isEmpty, !rawVerdict.isEmpty else { continue }
            refinedBySlot[rawSlot] = (
                verdict: clampHeroVerdict(rawVerdict),
                reason: clampOneLineReason(stripMarkdown(rawReason), maxLength: maxReasonLength)
            )
        }

        guard !refinedBySlot.isEmpty else { return nil }

        var updatedCards = fallback.cards
        for idx in updatedCards.indices {
            let key = updatedCards[idx].slotCode.uppercased()
            if let match = refinedBySlot[key] {
                updatedCards[idx].heroVerdict = match.verdict
                if !match.reason.isEmpty {
                    updatedCards[idx].oneLineReason = match.reason
                }
            }
        }

        // 重新做一致/少数派聚类，确保少数派高亮与精炼后的 verdict 严格一致。
        let clustered = applyConsensusClustering(to: updatedCards, prompt: fallback.prompt)

        let rawHeadline = (obj["consensusHeadline"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let headline = (rawHeadline?.isEmpty == false) ? rawHeadline! : clustered.headline

        let rawDivergence = (obj["divergenceSubtitle"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let divergence: String?
        if clustered.isUnanimous {
            divergence = nil
        } else if let rawDivergence, !rawDivergence.isEmpty,
                  rawDivergence != "无", rawDivergence != "null" {
            divergence = rawDivergence.hasPrefix("分歧") ? rawDivergence : "分歧：\(rawDivergence)"
        } else {
            divergence = clustered.divergence
        }

        return GlanceVerdictSummary(
            turnID: fallback.turnID,
            prompt: fallback.prompt,
            consensusHeadline: headline,
            divergenceSubtitle: divergence,
            cards: clustered.cards,
            source: .llmRefined,
            generatedAt: Date()
        )
    }

    // MARK: - Markdown 清洗与一句话理由提炼

    /// 剥离思考标签、代码块、标题符号、加粗/斜体、链接与列表符，输出干净纯文本。
    static func stripMarkdown(_ raw: String) -> String {
        var text = raw.replacingOccurrences(of: "\r\n", with: "\n")

        // 移除 <think>...</think> 或 <thinking>...</thinking> 思考过程。
        text = replaceRegex(text, pattern: #"(?s)<think(?:ing)?>.*?</think(?:ing)?>"#, with: " ")
        // 移除完整围栏代码块及未闭合尾部围栏，避免代码内关键字污染极性与理由。
        text = replaceRegex(text, pattern: #"(?s)```[^\n]*\n?[\s\S]*?```"#, with: " ")
        text = replaceRegex(text, pattern: #"(?s)```[\s\S]*$"#, with: " ")
        // 图片语法 ![alt](url) -> alt。
        text = replaceRegex(text, pattern: #"!\[([^\]]*)\]\([^)]+\)"#, with: "$1")
        // 链接语法 [label](url) -> label。
        text = replaceRegex(text, pattern: #"\[([^\]]+)\]\([^)]+\)"#, with: "$1")
        // 行内代码 `code` -> code。
        text = replaceRegex(text, pattern: #"`([^`]+)`"#, with: "$1")
        // 加粗/斜体/删除线标记。
        text = replaceRegex(text, pattern: #"(\*\*|__|~~)"#, with: "")
        text = replaceRegex(text, pattern: #"(?<!\w)\*([^\*\n]+)\*(?!\w)"#, with: "$1")
        text = replaceRegex(text, pattern: #"(?<!\w)_([^_\n]+)_(?!\w)"#, with: "$1")
        // HTML 标签。
        text = replaceRegex(text, pattern: #"<[^>]+>"#, with: "")

        // 逐行剥离标题号、引用符、无序/有序列表前缀。
        let cleanedLines: [String] = text
            .components(separatedBy: .newlines)
            .compactMap { rawLine -> String? in
                var line = rawLine.trimmingCharacters(in: .whitespaces)
                if line.isEmpty { return nil }
                // 跳过纯分割线 --- / *** / ===
                if line.allSatisfy({ $0 == "-" || $0 == "*" || $0 == "_" || $0 == "=" || $0 == " " }) {
                    return nil
                }
                // 标题与引用符号
                line = replaceRegex(line, pattern: #"^#{1,6}\s*"#, with: "")
                line = replaceRegex(line, pattern: #"^>+\s*"#, with: "")
                // 列表符（- / * / • / 1. / 1、）
                line = replaceRegex(line, pattern: #"^[-*•·]\s+"#, with: "")
                line = replaceRegex(line, pattern: #"^\d{1,2}[\.\)、]\s*"#, with: "")
                line = line.replacingOccurrences(of: "*", with: "")
                line = replaceRegex(line, pattern: #"\s{2,}"#, with: " ")
                    .trimmingCharacters(in: .whitespaces)
                return line.isEmpty ? nil : line
            }

        return cleanedLines.joined(separator: "\n")
    }

    /// 从清洗后的文本里提取一条 ≤`maxLength` 字的干净一句话理由。
    static func extractOneLineReason(
        from cleanedText: String,
        heroVerdict: String,
        maxLength: Int = maxReasonLength
    ) -> String {
        let normalized = cleanedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalized.isEmpty else { return "暂无详细说明。" }

        let sentences = splitIntoSentences(normalized)
        var chosen = ""

        for rawSentence in sentences {
            var candidate = stripLeadingLeadIns(rawSentence, heroVerdict: heroVerdict)
            candidate = candidate.trimmingCharacters(in: CharacterSet(charactersIn: " ，,。；;：:！!？?—-"))
            if candidate.isEmpty { continue }
            // 跳过仅重复结论词的极短句（如 "不能"、"不能吃"、"不建议"）。
            if isTrivialVerdictEcho(candidate, heroVerdict: heroVerdict) {
                continue
            }
            chosen = candidate
            break
        }

        if chosen.isEmpty {
            let fallback = sentences.first ?? normalized
            chosen = fallback
                .replacingOccurrences(of: "\n", with: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        return clampOneLineReason(chosen, maxLength: maxLength)
    }

    // MARK: - 核心短结论抽取与极性归类

    private struct PolarityAxis: Sendable {
        let positive: String
        let negative: String
    }

    /// 根据提问句式识别自然二元问答轴（使各家同义表达聚到同一结论词）。
    private static func detectQuestionAxis(prompt: String) -> PolarityAxis? {
        let p = prompt.lowercased()
        if p.contains("能不能") || p.contains("还能") || p.contains("能吃") || p.contains("能用")
            || p.contains("能做") || p.contains("能买") || p.contains("能去") || p.contains("能行")
            || p.contains("能吗") {
            return PolarityAxis(positive: "能", negative: "不能")
        }
        if p.contains("可不可以") || p.contains("可以吗") || p.contains("行不行") || p.contains("可行吗") {
            return PolarityAxis(positive: "可以", negative: "不可以")
        }
        if p.contains("划算吗") || p.contains("划不划算") {
            return PolarityAxis(positive: "划算", negative: "不划算")
        }
        if p.contains("推荐吗") || p.contains("推不推荐") {
            return PolarityAxis(positive: "推荐", negative: "不推荐")
        }
        if p.contains("值得吗") || p.contains("值不值得") || p.contains("值吗") || p.contains("值得") {
            return PolarityAxis(positive: "值得", negative: "不值得")
        }
        if p.contains("会不会") || p.contains("会吗") {
            return PolarityAxis(positive: "会", negative: "不会")
        }
        if p.contains("要不要") || p.contains("应该") || p.contains("该不该") || p.contains("需要上") {
            return PolarityAxis(positive: "要", negative: "不要")
        }
        if p.contains("安全吗") || p.contains("安不安全") {
            return PolarityAxis(positive: "安全", negative: "不安全")
        }
        if p.contains("适合吗") || p.contains("适不适合") {
            return PolarityAxis(positive: "适合", negative: "不适合")
        }
        if p.contains("真的吗") || p.contains("是真是假") || p.contains("真的假的") {
            return PolarityAxis(positive: "真", negative: "假")
        }
        if p.contains("支持还是反对") || p.contains("赞成吗") {
            return PolarityAxis(positive: "支持", negative: "反对")
        }
        if p.hasPrefix("can ") || p.hasPrefix("should ") || p.hasPrefix("is ")
            || p.hasPrefix("are ") || p.hasPrefix("do ") || p.hasPrefix("does ")
            || p.hasPrefix("will ") || p.hasPrefix("would ") {
            return PolarityAxis(positive: "Yes", negative: "No")
        }
        return nil
    }

    private static func detectPureCodeResponse(raw: String, cleaned: String) -> (isPureCode: Bool, language: String?) {
        guard raw.contains("```") else { return (false, nil) }
        let meaningful = cleaned.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard meaningful.count < 2 else { return (false, nil) }
        return (true, extractFirstCodeFenceLanguage(from: raw))
    }

    private static func extractFirstCodeFenceLanguage(from raw: String) -> String? {
        guard let fenceRange = raw.range(of: "```") else { return nil }
        let after = raw[fenceRange.upperBound...]
        let firstLine = after.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: false).first
            .map(String.init)?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !firstLine.isEmpty, firstLine.count <= 16, !firstLine.contains(" ") else { return nil }
        switch firstLine.lowercased() {
        case "swift": return "Swift"
        case "python", "py": return "Python"
        case "javascript", "js": return "JS"
        case "typescript", "ts": return "TS"
        case "sql": return "SQL"
        case "json": return "JSON"
        case "bash", "sh", "zsh", "shell": return "Shell"
        case "go", "golang": return "Go"
        case "rust", "rs": return "Rust"
        case "java": return "Java"
        case "kotlin", "kt": return "Kotlin"
        case "c", "cpp", "c++": return firstLine.uppercased()
        case "html": return "HTML"
        case "css": return "CSS"
        case "yaml", "yml": return "YAML"
        default:
            return firstLine.prefix(1).uppercased() + firstLine.dropFirst()
        }
    }

    private struct VerdictRule {
        let tokens: [String]
        let label: String
        let polarity: Int // -1 negative, +1 positive, 0 neutral
    }

    /// 结论词规则表：否定项排在肯定项之前，防止 `"不能"` 误命中 `"能"`。
    private static let verdictRules: [VerdictRule] = [
        // 明确否定
        VerdictRule(tokens: ["绝对不能", "千万不能", "不能吃", "不能", "无法", "不可食用"], label: "不能", polarity: -1),
        VerdictRule(tokens: ["不可以", "不可行", "不行"], label: "不可以", polarity: -1),
        VerdictRule(tokens: ["不推荐", "不太推荐", "强烈不推荐"], label: "不推荐", polarity: -1),
        VerdictRule(tokens: ["不值得", "不太值得"], label: "不值得", polarity: -1),
        VerdictRule(tokens: ["不划算", "不值当"], label: "不划算", polarity: -1),
        VerdictRule(tokens: ["不会", "并不会", "不可能"], label: "不会", polarity: -1),
        VerdictRule(tokens: ["不安全", "很不安全", "存在较大风险"], label: "不安全", polarity: -1),
        VerdictRule(tokens: ["不适合", "不太适合"], label: "不适合", polarity: -1),
        VerdictRule(tokens: ["不建议", "最好不要", "千万别", "别吃了", "别吃", "不要吃", "不要", "不应该", "不该", "没必要", "不需要", "不宜"], label: "不要", polarity: -1),
        VerdictRule(tokens: ["反对", "不赞成", "不支持"], label: "反对", polarity: -1),
        VerdictRule(tokens: ["谣言", "假的", "为假", "不是真的", "错误", "不对", "并非", "不是"], label: "假", polarity: -1),
        // 明确肯定
        VerdictRule(tokens: ["可以吃", "能吃", "可以食用", "完全能用", "完全能", "能用", "能行", "能"], label: "能", polarity: 1),
        VerdictRule(tokens: ["完全可以", "可以", "可行", "没问题"], label: "可以", polarity: 1),
        VerdictRule(tokens: ["强烈推荐", "非常推荐", "值得推荐", "推荐"], label: "推荐", polarity: 1),
        VerdictRule(tokens: ["非常值得", "很值得", "值得"], label: "值得", polarity: 1),
        VerdictRule(tokens: ["很划算", "更划算", "划算"], label: "划算", polarity: 1),
        VerdictRule(tokens: ["肯定会", "大概率会", "将会", "会"], label: "会", polarity: 1),
        VerdictRule(tokens: ["相对安全", "比较安全", "安全"], label: "安全", polarity: 1),
        VerdictRule(tokens: ["非常适合", "很适合", "适合"], label: "适合", polarity: 1),
        VerdictRule(tokens: ["支持", "赞成", "同意"], label: "支持", polarity: 1),
        VerdictRule(tokens: ["建议", "应该", "需要", "有必要"], label: "建议", polarity: 1),
        VerdictRule(tokens: ["真的", "为真", "正确", "确实", "是的"], label: "真", polarity: 1),
        // 视情况 / 中性
        VerdictRule(tokens: ["视情况", "看情况", "取决于", "不一定", "因人而异"], label: "看情况", polarity: 0)
    ]

    private struct WeightedClause {
        let text: String
        let weight: Double
        let isPostPivot: Bool
        let isConcessive: Bool
    }

    private struct ClauseVerdictHit {
        let polarity: Int // -1 negative, +1 positive, 0 cautious
        let label: String
        let priority: Int
        let positionOffset: Int
    }

    /// 中文与英文让步前缀词（权重降低，避免让步前提反客为主）。
    private static let concessiveMarkers: [String] = [
        "虽然", "尽管", "虽说", "固然", "诚然", "有人觉得", "有人认为", "不少人觉得", "很多人认为",
        "表面上看", "乍一看", "虽然过去", "过去", "以前", "以往"
    ]
    private static let englishConcessiveMarkers: [String] = [
        "even though", "although", "though", "while", "some people think", "some say", "used to"
    ]

    /// 中文与英文转折结论词（最长匹配优先；转折后子句获得显著更高权重）。
    private static let chinesePivotMarkers: [String] = [
        "但是", "不过", "然而", "实际上", "事实上", "其实", "只是", "可是", "相反", "反而", "但"
    ]
    private static let englishPivotMarkers: [String] = [
        "nevertheless", "however", "actually", "in fact", "instead", "but", "yet"
    ]

    /// 伪否定词组：含「不」字但表达肯定或中性过渡，极性分析前先屏蔽以防误判否定。
    private static let chinesePseudoNegations: [String] = [
        "不要担心", "不要怕", "不要紧", "不要犹豫", "不要错过",
        "不用担心", "不用怕", "不必担心", "不必焦虑", "无需担心", "无须担心",
        "不难发现", "不难看出", "不难理解", "不难想象",
        "不得不说", "不得不承认", "不可否认", "不容置疑", "毫无疑问", "毋庸置疑",
        "不仅仅", "不仅", "不但", "不只是", "不只", "不妨", "不管", "不论"
    ]
    private static let englishPseudoNegations: [String] = [
        "don't worry", "do not worry", "no worries", "no problem", "no doubt",
        "not only", "nothing wrong", "not bad", "cannot go wrong", "can't go wrong"
    ]

    private static let englishNegativePhrases: [String] = [
        "not safe", "unsafe", "not recommended", "do not", "don't", "cannot", "can't",
        "should not", "shouldn't", "avoid", "not worth", "throw it away", "discard", "never", "nope", "no"
    ]
    private static let englishCautiousPhrases: [String] = [
        "it depends", "depends on", "depends", "maybe", "partially", "mixed", "cautiously"
    ]
    private static let englishPositivePhrases: [String] = [
        "completely safe", "strongly recommend", "recommended", "recommend", "safe to",
        "worth it", "go ahead", "fine to", "can eat", "can use", "works well", "yes", "safe", "sure", "definitely"
    ]

    private static func extractHeroVerdict(from cleanedText: String, axis: PolarityAxis?) -> String {
        let trimmed = cleanedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "待定" }

        // 优先检查首句 / 显式「结论：」段，避免后文举例中的否定词干扰。
        let leadZone = extractLeadZone(from: trimmed)
        let sanitizedLead = neutralizePseudoNegations(leadZone)
        let leadSentences = splitIntoSentences(sanitizedLead)
        let firstSentence = leadSentences.first ?? sanitizedLead
        let secondSentence = leadSentences.count >= 2 ? leadSentences[1] : ""

        let hasFirstSentencePivotOrConcession = containsPivotOrConcession(firstSentence)
            || startsWithPivotMarker(secondSentence)

        // 若首句不含转折/让步且第二句不以转折词开头，优先按首句快速精确判定（防止第二句补充条件稀释显式首句结论）。
        if !hasFirstSentencePivotOrConcession {
            if let eng = matchEnglishLeadingVerdict(firstSentence.lowercased()) {
                return resolveAxisVerdict(polarity: eng == "No" ? -1 : (eng == "Yes" ? 1 : 0), fallbackLabel: eng, axis: axis)
            }
            if let firstHit = evaluateWeightedClauses(in: firstSentence) {
                return resolveAxisVerdict(polarity: firstHit.polarity, fallbackLabel: firstHit.label, axis: axis)
            }
        }

        // 含转折/让步结构（或首句为中性铺垫）时，对整个前导区执行转折子句加权极性识别。
        if let weightedHit = evaluateWeightedClauses(in: sanitizedLead) {
            return resolveAxisVerdict(polarity: weightedHit.polarity, fallbackLabel: weightedHit.label, axis: axis)
        }

        // 若无明确二元极性，从首句抽取凝练短判断（英文保留完整词）。
        return fallbackShortVerdict(from: leadZone)
    }

    private static func resolveAxisVerdict(polarity: Int, fallbackLabel: String, axis: PolarityAxis?) -> String {
        if let axis {
            if polarity == -1 { return axis.negative }
            if polarity == 1 { return axis.positive }
        }
        return fallbackLabel
    }

    private static func neutralizePseudoNegations(_ text: String) -> String {
        var s = text
        for phrase in chinesePseudoNegations {
            s = s.replacingOccurrences(of: phrase, with: " ")
        }
        for phrase in englishPseudoNegations {
            let escaped = NSRegularExpression.escapedPattern(for: phrase)
            s = replaceRegex(s, pattern: "(?i)\\b\(escaped)\\b", with: " ")
        }
        return s
    }

    private static func containsPivotOrConcession(_ text: String) -> Bool {
        if chinesePivotMarkers.contains(where: { text.contains($0) }) { return true }
        if concessiveMarkers.contains(where: { text.contains($0) }) { return true }
        let lower = text.lowercased()
        if englishPivotMarkers.contains(where: { containsEnglishWordBoundary(lower, phrase: $0) }) { return true }
        if englishConcessiveMarkers.contains(where: { containsEnglishWordBoundary(lower, phrase: $0) }) { return true }
        return false
    }

    private static func startsWithPivotMarker(_ text: String) -> Bool {
        let trimmed = text.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard !trimmed.isEmpty else { return false }
        for marker in chinesePivotMarkers where trimmed.hasPrefix(marker) {
            return true
        }
        let lower = trimmed.lowercased()
        for marker in englishPivotMarkers where matchesEnglishWordPrefix(lower, phrase: marker) {
            return true
        }
        return false
    }

    private static func splitWeightedClauses(in sanitizedText: String) -> [WeightedClause] {
        // 先按中英文标点切成基础分句，再在分句内部按转折词切分，确保无逗号转折句（如「虽然能吃但我建议不能吃」）也能精准拆分。
        let normalized = sanitizedText
            .replacingOccurrences(of: ". ", with: "。\n")
            .replacingOccurrences(of: "! ", with: "！\n")
            .replacingOccurrences(of: "? ", with: "？\n")
        let roughParts = normalized
            .components(separatedBy: CharacterSet(charactersIn: "，,。；;！!？?\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        var rawClauses: [(text: String, startsWithPivot: Bool)] = []
        for part in roughParts {
            splitOnPivotMarkers(part, into: &rawClauses)
        }
        guard !rawClauses.isEmpty else { return [] }

        let lastPivotIndex = rawClauses.lastIndex(where: \.startsWithPivot)
        let anyPivot = lastPivotIndex != nil

        var seenPivot = false
        var weighted: [WeightedClause] = []
        weighted.reserveCapacity(rawClauses.count)

        for (idx, item) in rawClauses.enumerated() {
            if item.startsWithPivot { seenPivot = true }
            let lower = item.text.lowercased()
            let isConcessive = concessiveMarkers.contains(where: { item.text.contains($0) })
                || englishConcessiveMarkers.contains(where: { containsEnglishWordBoundary(lower, phrase: $0) })

            let weight: Double
            if anyPivot {
                if seenPivot {
                    weight = (idx >= (lastPivotIndex ?? idx)) ? 2.8 : 2.3
                } else if isConcessive {
                    weight = 0.25
                } else {
                    weight = 0.65
                }
            } else {
                if isConcessive {
                    weight = 0.4
                } else {
                    weight = max(0.7, 1.0 - Double(idx) * 0.08)
                }
            }

            weighted.append(
                WeightedClause(
                    text: item.text,
                    weight: weight,
                    isPostPivot: seenPivot,
                    isConcessive: isConcessive
                )
            )
        }
        return weighted
    }

    private static func splitOnPivotMarkers(
        _ segment: String,
        into output: inout [(text: String, startsWithPivot: Bool)]
    ) {
        var remaining = segment.trimmingCharacters(in: .whitespacesAndNewlines)
        var currentStartsWithPivot = false

        while !remaining.isEmpty {
            guard let pivot = earliestPivotMatch(in: remaining) else {
                output.append((remaining, currentStartsWithPivot))
                return
            }
            let before = String(remaining[..<pivot.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            if !before.isEmpty {
                output.append((before, currentStartsWithPivot))
            }
            remaining = String(remaining[pivot.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            currentStartsWithPivot = true
        }
    }

    private static func earliestPivotMatch(in text: String) -> Range<String.Index>? {
        var best: Range<String.Index>?
        for marker in chinesePivotMarkers {
            if let range = text.range(of: marker) {
                if let current = best {
                    if range.lowerBound < current.lowerBound
                        || (range.lowerBound == current.lowerBound && marker.count > text[current].count) {
                        best = range
                    }
                } else {
                    best = range
                }
            }
        }
        let lower = text.lowercased()
        for marker in englishPivotMarkers {
            if let lowerRange = englishWordBoundaryRange(in: lower, phrase: marker) {
                let startOffset = lower.distance(from: lower.startIndex, to: lowerRange.lowerBound)
                let endOffset = lower.distance(from: lower.startIndex, to: lowerRange.upperBound)
                let mappedStart = text.index(text.startIndex, offsetBy: startOffset)
                let mappedEnd = text.index(text.startIndex, offsetBy: endOffset)
                let range = mappedStart..<mappedEnd
                if let current = best {
                    if range.lowerBound < current.lowerBound {
                        best = range
                    }
                } else {
                    best = range
                }
            }
        }
        return best
    }

    private static func evaluateWeightedClauses(in sanitizedText: String) -> ClauseVerdictHit? {
        let clauses = splitWeightedClauses(in: sanitizedText)
        guard !clauses.isEmpty else { return nil }

        var negativeScore = 0.0
        var positiveScore = 0.0
        var cautiousScore = 0.0

        var bestNegative: (weight: Double, hit: ClauseVerdictHit)?
        var bestPositive: (weight: Double, hit: ClauseVerdictHit)?
        var bestCautious: (weight: Double, hit: ClauseVerdictHit)?

        for clause in clauses {
            guard let hit = detectClauseVerdict(in: clause.text) else { continue }
            switch hit.polarity {
            case -1:
                negativeScore += clause.weight
                if bestNegative == nil || clause.weight >= bestNegative!.weight {
                    bestNegative = (clause.weight, hit)
                }
            case 1:
                positiveScore += clause.weight
                if bestPositive == nil || clause.weight >= bestPositive!.weight {
                    bestPositive = (clause.weight, hit)
                }
            default:
                cautiousScore += clause.weight
                if bestCautious == nil || clause.weight >= bestCautious!.weight {
                    bestCautious = (clause.weight, hit)
                }
            }
        }

        if negativeScore == 0, positiveScore == 0, cautiousScore == 0 {
            return nil
        }

        if cautiousScore > max(negativeScore, positiveScore), let bestCautious {
            return bestCautious.hit
        }
        if negativeScore > positiveScore, let bestNegative {
            return bestNegative.hit
        }
        if positiveScore > negativeScore, let bestPositive {
            return bestPositive.hit
        }
        // 分数持平时保守偏向否定（安全优先），否则取正/中性。
        return bestNegative?.hit ?? bestCautious?.hit ?? bestPositive?.hit
    }

    /// 单个分句内极性识别：同一分句内显式否定（如「我强烈建议不能吃」）优先于框架性正向动词（「建议」）。
    private static func detectClauseVerdict(in clause: String) -> ClauseVerdictHit? {
        let lower = clause.lowercased()

        // 1. 先检查该分句内显式否定规则
        if let neg = bestRuleMatch(in: clause, targetPolarity: -1) {
            return neg
        }
        for phrase in englishNegativePhrases where containsEnglishWordBoundary(lower, phrase: phrase) {
            return ClauseVerdictHit(polarity: -1, label: "No", priority: 0, positionOffset: 0)
        }

        // 2. 再检查视情况 / 谨慎规则
        if let caut = bestRuleMatch(in: clause, targetPolarity: 0) {
            return caut
        }
        for phrase in englishCautiousPhrases where containsEnglishWordBoundary(lower, phrase: phrase) {
            return ClauseVerdictHit(polarity: 0, label: "Depends", priority: 0, positionOffset: 0)
        }

        // 3. 最后检查肯定规则（含前置否定与单字上下文边界保护）
        if let pos = bestRuleMatch(in: clause, targetPolarity: 1) {
            return pos
        }
        for phrase in englishPositivePhrases where containsEnglishWordBoundary(lower, phrase: phrase) {
            return ClauseVerdictHit(polarity: 1, label: "Yes", priority: 0, positionOffset: 0)
        }
        return nil
    }

    private static func bestRuleMatch(in text: String, targetPolarity: Int) -> ClauseVerdictHit? {
        var best: (index: String.Index, priority: Int, rule: VerdictRule)?
        for (ruleIdx, rule) in verdictRules.enumerated() where rule.polarity == targetPolarity {
            for token in rule.tokens {
                if let range = text.range(of: token) {
                    if targetPolarity == 1 && hasPrecedingNegation(in: text, before: range.lowerBound) {
                        continue
                    }
                    if token.count == 1 && !isValidSingleCharVerdict(token, in: text, at: range) {
                        continue
                    }
                    let candidate = (index: range.lowerBound, priority: ruleIdx, rule: rule)
                    if let current = best {
                        if candidate.index < current.index
                            || (candidate.index == current.index && candidate.priority < current.priority) {
                            best = candidate
                        }
                    } else {
                        best = candidate
                    }
                    break
                }
            }
        }
        guard let best else { return nil }
        let offset = text.distance(from: text.startIndex, to: best.index)
        return ClauseVerdictHit(
            polarity: best.rule.polarity,
            label: best.rule.label,
            priority: best.priority,
            positionOffset: offset
        )
    }

    private static func containsEnglishWordBoundary(_ lower: String, phrase: String) -> Bool {
        englishWordBoundaryRange(in: lower, phrase: phrase) != nil
    }

    private static func englishWordBoundaryRange(in lower: String, phrase: String) -> Range<String.Index>? {
        var searchStart = lower.startIndex
        while searchStart < lower.endIndex,
              let range = lower.range(of: phrase, range: searchStart..<lower.endIndex) {
            let beforeOK = range.lowerBound == lower.startIndex
                || !lower[lower.index(before: range.lowerBound)].isLetter
            let afterOK = range.upperBound == lower.endIndex
                || !lower[range.upperBound].isLetter
            if beforeOK && afterOK {
                return range
            }
            searchStart = range.upperBound
        }
        return nil
    }

    private static func matchesEnglishWordPrefix(_ lower: String, phrase: String) -> Bool {
        if lower == phrase { return true }
        guard lower.hasPrefix(phrase) else { return false }
        let rest = lower.dropFirst(phrase.count)
        guard let next = rest.first else { return true }
        return !next.isLetter
    }

    private static func isMostlyASCII(_ text: String) -> Bool {
        let nonSpace = text.filter { !$0.isWhitespace }
        guard !nonSpace.isEmpty else { return false }
        let asciiCount = nonSpace.filter(\.isASCII).count
        return Double(asciiCount) / Double(nonSpace.count) >= 0.7
    }

    private static func extractLeadZone(from text: String) -> String {
        // 如果文本显式包含「结论：/总结：/答案：」，优先从该位置截取前 90 字。
        let markers = ["结论：", "结论:", "简短回答：", "简短回答:", "总结：", "总结:", "答案：", "答案:", "结论是"]
        for marker in markers {
            if let range = text.range(of: marker) {
                let tail = String(text[range.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
                return String(tail.prefix(90))
            }
        }
        // 否则取第一段 / 前两句（最多 90 字）。
        let firstParagraph = text.components(separatedBy: .newlines).first ?? text
        return String(firstParagraph.prefix(90))
    }

    private static func matchEnglishLeadingVerdict(_ lowerLead: String) -> String? {
        let trimmed = lowerLead.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        let prefixes: [(String, String)] = [
            ("no,", "No"), ("no.", "No"), ("no!", "No"), ("no ", "No"),
            ("don't", "No"), ("do not", "No"), ("cannot", "No"), ("can't", "No"), ("unsafe", "No"), ("avoid", "No"),
            ("it depends", "Depends"), ("depends", "Depends"),
            ("yes,", "Yes"), ("yes.", "Yes"), ("yes!", "Yes"), ("yes ", "Yes"), ("safe", "Yes")
        ]
        if trimmed == "no" { return "No" }
        if trimmed == "yes" { return "Yes" }
        if trimmed == "depends" || trimmed == "it depends" { return "Depends" }
        for (prefix, verdict) in prefixes {
            if lowerLead.hasPrefix(prefix) { return verdict }
        }
        return nil
    }

    private static func hasPrecedingNegation(in text: String, before index: String.Index) -> Bool {
        let distance = text.distance(from: text.startIndex, to: index)
        let lookback = min(distance, 3)
        guard lookback > 0 else { return false }
        let start = text.index(index, offsetBy: -lookback)
        let prefix = String(text[start..<index])
        return prefix.contains("不") || prefix.contains("没") || prefix.contains("别")
            || prefix.contains("非") || prefix.contains("未") || prefix.contains("无")
    }

    private static func isValidSingleCharVerdict(
        _ token: String,
        in text: String,
        at range: Range<String.Index>
    ) -> Bool {
        let prevChar: Character? = range.lowerBound > text.startIndex
            ? text[text.index(before: range.lowerBound)]
            : nil
        let nextChar: Character? = range.upperBound < text.endIndex
            ? text[range.upperBound]
            : nil

        if token == "能" {
            // 排除「可能 / 性能 / 功能 / 只能 / 才能 / 能量 / 能力 / 智能」。
            let badPrev: Set<Character> = ["可", "性", "功", "只", "才", "智", "潜", "效", "动", "本", "万", "无", "不", "未", "岂"]
            let badNext: Set<Character> = ["力", "量", "源", "够", "否", "耗", "手", "耐"]
            if let p = prevChar, badPrev.contains(p) { return false }
            if let n = nextChar, badNext.contains(n) { return false }
            return true
        }
        if token == "会" {
            // 排除「社会 / 会议 / 机会 / 协会 / 体会 / 误会 / 约会 / 一会」。
            let badPrev: Set<Character> = ["社", "机", "协", "体", "误", "约", "一", "开", "参", "不", "未", "没"]
            let badNext: Set<Character> = ["议", "员", "计", "场", "晤", "所", "谈", "见", "儿"]
            if let p = prevChar, badPrev.contains(p) { return false }
            if let n = nextChar, badNext.contains(n) { return false }
            return true
        }
        return true
    }

    private static func fallbackShortVerdict(from leadZone: String) -> String {
        let firstClause = leadZone
            .components(separatedBy: CharacterSet(charactersIn: "，,。；;！!？?\n：:"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? leadZone

        let stripped = stripBoilerplatePrefixes(firstClause)
        let candidate = stripped.isEmpty ? firstClause : stripped
        return clampHeroVerdict(candidate)
    }

    // MARK: - 多数派 / 少数异议派聚类与顶部文案合成

    private struct ClusteringOutcome {
        let cards: [GlanceVerdictCardItem]
        let headline: String
        let divergence: String?
        let isUnanimous: Bool
    }

    private static func applyConsensusClustering(
        to cards: [GlanceVerdictCardItem],
        prompt: String
    ) -> ClusteringOutcome {
        guard !cards.isEmpty else {
            return ClusteringOutcome(cards: [], headline: "暂无结论", divergence: nil, isUnanimous: false)
        }
        if cards.count == 1 {
            let only = cards[0]
            return ClusteringOutcome(
                cards: cards,
                headline: "\(only.slotCode) 说\(only.heroVerdict)",
                divergence: nil,
                isUnanimous: true
            )
        }

        // 按结论词分组统计，并保留首次出现顺序用于稳定排序。
        var groups: [(verdict: String, indices: [Int])] = []
        for (idx, card) in cards.enumerated() {
            if let gIdx = groups.firstIndex(where: { $0.verdict == card.heroVerdict }) {
                groups[gIdx].indices.append(idx)
            } else {
                groups.append((verdict: card.heroVerdict, indices: [idx]))
            }
        }

        // 仅 1 个组 → 全票一致。
        if groups.count == 1 {
            let unanimousCards = cards.map { item -> GlanceVerdictCardItem in
                var copy = item
                copy.isMinorityDissent = false
                return copy
            }
            return ClusteringOutcome(
                cards: unanimousCards,
                headline: "\(cards.count) 个一致说\(groups[0].verdict)",
                divergence: nil,
                isUnanimous: true
            )
        }

        // 按人数降序排列。
        groups.sort { lhs, rhs in
            if lhs.indices.count != rhs.indices.count {
                return lhs.indices.count > rhs.indices.count
            }
            return (lhs.indices.first ?? 0) < (rhs.indices.first ?? 0)
        }

        let topGroup = groups[0]
        let secondGroup = groups[1]
        let hasStrictMajority = topGroup.indices.count > secondGroup.indices.count

        var updated = cards
        if hasStrictMajority {
            let majoritySet = Set(topGroup.indices)
            for idx in updated.indices {
                updated[idx].isMinorityDissent = !majoritySet.contains(idx)
            }
        } else {
            for idx in updated.indices {
                updated[idx].isMinorityDissent = false
            }
        }

        let headline = buildConsensusHeadline(
            cards: updated,
            groups: groups,
            hasStrictMajority: hasStrictMajority
        )
        let divergence = buildDivergenceSubtitle(
            prompt: prompt,
            cards: updated,
            majorityVerdict: topGroup.verdict
        )

        return ClusteringOutcome(
            cards: updated,
            headline: headline,
            divergence: divergence,
            isUnanimous: false
        )
    }

    private static func buildConsensusHeadline(
        cards: [GlanceVerdictCardItem],
        groups: [(verdict: String, indices: [Int])],
        hasStrictMajority: Bool
    ) -> String {
        let top = groups[0]
        let others = Array(groups.dropFirst())

        if hasStrictMajority {
            let leadPart = "\(top.indices.count) 个说\(top.verdict)"
            let minoritySegments: [String] = others.map { group in
                if group.indices.count == 1 {
                    let slot = cards[group.indices[0]].slotCode
                    return "\(slot) 说\(group.verdict)"
                } else if group.indices.count == 2 {
                    let slots = group.indices.map { cards[$0].slotCode }.joined(separator: "/")
                    return "\(slots) 说\(group.verdict)"
                } else {
                    return "\(group.indices.count) 个说\(group.verdict)"
                }
            }
            return "\(leadPart)，\(minoritySegments.joined(separator: "，"))"
        }

        // 平票场景（如 1:1 或 2:2）。
        if cards.count == 2 {
            return "\(cards[0].slotCode) 说\(cards[0].heroVerdict)，\(cards[1].slotCode) 说\(cards[1].heroVerdict)"
        }
        let segments = groups.prefix(2).map { group -> String in
            if group.indices.count == 1 {
                return "\(cards[group.indices[0]].slotCode) 说\(group.verdict)"
            }
            return "\(group.indices.count) 个说\(group.verdict)"
        }
        return segments.joined(separator: "，")
    }

    /// 结合提问与正反双方理由，自动提炼简洁的「分歧：...」短句。
    private static func buildDivergenceSubtitle(
        prompt: String,
        cards: [GlanceVerdictCardItem],
        majorityVerdict: String
    ) -> String {
        let combined = ([prompt] + cards.map(\.oneLineReason)).joined(separator: " ")

        let domainHints: [(keywords: [String], subtitle: String)] = [
            (["加热", "翻热", "回锅", "煮沸", "毒素", "蜡样芽孢"], "分歧：加热够不够"),
            (["保值", "折旧", "回本", "里程", "充电", "油费"], "分歧：成本能否回本"),
            (["安全", "风险", "隐患", "副作用", "中毒"], "分歧：风险是否可控"),
            (["性能", "吞吐", "延迟", "速度", "并发"], "分歧：性能收益够不够"),
            (["运维", "复杂度", "维护", "架构", "拆"], "分歧：维护复杂度值不值"),
            (["价格", "预算", "贵", "成本", "性价比"], "分歧：性价比值不值"),
            (["效率", "时间", "耗时", "省时"], "分歧：投入产出比"),
            (["条件", "前提", "场景", "取决于"], "分歧：适用前提不同")
        ]

        for hint in domainHints {
            if hint.keywords.contains(where: { combined.contains($0) }) {
                return hint.subtitle
            }
        }

        // 兜底：从少数异议派的理由里抠出核心短词作为分歧焦点。
        if let dissent = cards.first(where: { $0.heroVerdict != majorityVerdict }) {
            let core = dissent.oneLineReason
                .trimmingCharacters(in: CharacterSet(charactersIn: "。！!？?，,；; "))
            if !core.isEmpty {
                let compact = core.count <= 10 ? core : String(core.prefix(9)) + "…"
                return "分歧：\(compact)"
            }
        }
        return "分歧：判断标准不同"
    }

    // MARK: - 文本工具函数

    private static func normalizedSlotCode(_ explicit: String?, index: Int) -> String {
        if let explicit = explicit?.trimmingCharacters(in: .whitespacesAndNewlines), !explicit.isEmpty {
            return explicit
        }
        if index < slotLetters.count {
            return slotLetters[index]
        }
        return "\(index + 1)"
    }

    private static func shortDisplayLabel(providerName: String, modelName: String, slotCode: String) -> String {
        let m = modelName.trimmingCharacters(in: .whitespacesAndNewlines)
        let p = providerName.trimmingCharacters(in: .whitespacesAndNewlines)

        if !m.isEmpty && !m.hasPrefix("(") {
            let lower = m.lowercased()
            if lower.contains("gpt-4o-mini") { return "GPT-4o mini" }
            if lower.contains("gpt-4o") { return "GPT-4o" }
            if lower.contains("gpt-4.1") { return "GPT-4.1" }
            if lower.contains("claude") && lower.contains("sonnet") { return "Claude Sonnet" }
            if lower.contains("claude") && lower.contains("opus") { return "Claude Opus" }
            if lower.contains("claude") && lower.contains("haiku") { return "Claude Haiku" }
            if lower.contains("gemini-2.5-pro") { return "Gemini 2.5 Pro" }
            if lower.contains("gemini-2.5-flash") { return "Gemini 2.5 Flash" }
            if lower.contains("deepseek-r1") || lower.contains("deepseek-reasoner") { return "DeepSeek R1" }
            if lower.contains("deepseek") { return "DeepSeek" }
            if m.count <= 16 { return m }
            return String(m.prefix(15)) + "…"
        }
        if !p.isEmpty {
            return p.count <= 14 ? p : String(p.prefix(13)) + "…"
        }
        return "AI \(slotCode)"
    }

    private static func splitIntoSentences(_ text: String) -> [String] {
        var result: [String] = []
        var buffer = ""
        let terminators: Set<Character> = ["。", "！", "？", "\n"]

        for ch in text {
            buffer.append(ch)
            if terminators.contains(ch) {
                let s = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
                if !s.isEmpty { result.append(s) }
                buffer = ""
            }
        }
        let tail = buffer.trimmingCharacters(in: .whitespacesAndNewlines)
        if !tail.isEmpty { result.append(tail) }

        // 若整体是英文句子且只有 1 段，再按 ". " / "! " / "? " 细分。
        if result.count == 1, let only = result.first, only.count > 40 {
            let englishSplit = only
                .replacingOccurrences(of: ". ", with: ".\n")
                .replacingOccurrences(of: "! ", with: "!\n")
                .replacingOccurrences(of: "? ", with: "?\n")
                .components(separatedBy: .newlines)
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if englishSplit.count > 1 { return englishSplit }
        }
        return result
    }

    private static func stripLeadingLeadIns(_ sentence: String, heroVerdict: String) -> String {
        var s = stripBoilerplatePrefixes(sentence)
        // 如果句子以「不能，因为...」或「可以，只要...」开头，剥掉重复结论词保留原因本体。
        let verdictLeadPatterns = [
            "\(heroVerdict)吃，", "\(heroVerdict)吃,", "\(heroVerdict)吃。",
            "\(heroVerdict)，因为", "\(heroVerdict),因为",
            "\(heroVerdict)，", "\(heroVerdict),", "\(heroVerdict)：", "\(heroVerdict):"
        ]
        for pattern in verdictLeadPatterns {
            if s.hasPrefix(pattern) {
                let remainder = String(s.dropFirst(pattern.count)).trimmingCharacters(in: .whitespaces)
                if remainder.count >= 4 {
                    s = remainder
                }
                break
            }
        }
        return stripBoilerplatePrefixes(s)
    }

    private static func stripBoilerplatePrefixes(_ text: String) -> String {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefixes = [
            "简短回答：", "简短回答:", "一句话结论：", "一句话结论:",
            "结论：", "结论:", "结论是：", "结论是:", "结论是",
            "总结：", "总结:", "答案：", "答案:",
            "简单来说，", "简单来说,", "总的来说，", "总的来说,",
            "直接说结论：", "直接说结论:", "直接说结论，",
            "从食品安全角度看，", "从安全角度来说，",
            "主要是因为", "原因在于", "原因是", "因为"
        ]
        var changed = true
        while changed {
            changed = false
            for prefix in prefixes where s.hasPrefix(prefix) {
                let rest = String(s.dropFirst(prefix.count)).trimmingCharacters(in: .whitespaces)
                if !rest.isEmpty {
                    s = rest
                    changed = true
                }
            }
        }
        return s
    }

    private static func isTrivialVerdictEcho(_ candidate: String, heroVerdict: String) -> Bool {
        let compact = candidate.replacingOccurrences(of: " ", with: "")
        if compact == heroVerdict { return true }
        let trivialPhrases: Set<String> = [
            "不能吃", "能吃", "不可以", "可以", "不建议", "不建议吃",
            "强烈不建议", "最好不要", "绝对不能", "不推荐", "推荐",
            "不值得", "值得", "不划算", "划算", "不会", "会", "不要",
            "yes", "no", "Yes", "No"
        ]
        if trivialPhrases.contains(compact) { return true }
        return compact.count <= 4 && compact.contains(heroVerdict)
    }

    private static func clampHeroVerdict(_ raw: String) -> String {
        let cleaned = raw
            .replacingOccurrences(of: "\n", with: "")
            .trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(.punctuationCharacters))
        guard !cleaned.isEmpty else { return "待定" }

        // 英文结论保留完整单词（最多 12 字符），避免按中文 4 字符截断把英文单词腰斩成乱码。
        if isMostlyASCII(cleaned) {
            let fillerWords: Set<String> = [
                "the", "a", "an", "this", "that", "it", "we", "i",
                "use", "choose", "pick", "prefer", "try", "consider",
                "recommend", "recommendation", "verdict", "answer", "conclusion"
            ]
            let tokens = cleaned
                .split(whereSeparator: { $0.isWhitespace || $0 == "," || $0 == ":" || $0 == ";" || $0 == "—" })
                .map { String($0).trimmingCharacters(in: .punctuationCharacters) }
                .filter { !$0.isEmpty }
            let chosen = tokens.first(where: { !fillerWords.contains($0.lowercased()) }) ?? tokens.first ?? cleaned
            if chosen.count <= maxEnglishHeroVerdictLength {
                return chosen
            }
            return String(chosen.prefix(maxEnglishHeroVerdictLength - 1)) + "…"
        }

        if cleaned.count <= maxHeroVerdictLength {
            return cleaned
        }
        return String(cleaned.prefix(maxHeroVerdictLength))
    }

    private static func clampOneLineReason(_ raw: String, maxLength: Int) -> String {
        var s = raw
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
        s = replaceRegex(s, pattern: #"\s{2,}"#, with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !s.isEmpty else { return "暂无详细说明。" }

        let containsCJK = s.unicodeScalars.contains { scalar in
            (0x4E00...0x9FFF).contains(scalar.value)
        }

        if s.count <= maxLength {
            if containsCJK,
               let last = s.last,
               !Set<Character>(["。", "！", "？", "…", ".", "!", "?"]).contains(last),
               s.count < maxLength {
                return s + "。"
            }
            return s
        }

        // 超长时优先在逗号/分号处优雅截断，避免生硬切词。
        let cutBudget = maxLength - 1
        let prefix = String(s.prefix(cutBudget))
        let softBreaks: [Character] = ["，", "；", ",", ";", "、"]
        if let lastBreak = prefix.lastIndex(where: { softBreaks.contains($0) }) {
            let clause = String(prefix[..<lastBreak]).trimmingCharacters(in: .whitespaces)
            if clause.count >= 8 {
                return containsCJK ? clause + "。" : clause + "."
            }
        }

        let hard = prefix.trimmingCharacters(in: CharacterSet(charactersIn: " ，,；;、：:"))
        return hard + "…"
    }

    private static func buildRefinementPrompt(
        prompt: String,
        cards: [GlanceVerdictCardItem],
        entries: [GlanceResponseEntry]
    ) -> String {
        var lines: [String] = []
        lines.append("请将以下多个 AI 对同一问题的回答，提炼成「一眼看结论」卡片 JSON。")
        lines.append("要求：")
        lines.append("1. 每张卡片的 heroVerdict 必须是 1~4 字超大核心结论（如 不能、能、划算、不划算、推荐、不要），立场相同的模型请统一用同一个词。")
        lines.append("2. 每张卡片的 oneLineReason 是一句极简理由（≤24 字，口语自然，不含 Markdown）。")
        lines.append("3. consensusHeadline 是一行汇总（如「3 个说不能，D 说能」或「4 个一致说不要」）。")
        lines.append("4. divergenceSubtitle 是一行核心分歧（如「分歧：加热够不够」）；若全票一致则填 null。")
        lines.append("")
        lines.append("严格只输出一个 JSON 对象，不要代码块标记：")
        lines.append("""
        {
          "consensusHeadline": "3 个说不能，D 说能",
          "divergenceSubtitle": "分歧：加热够不够",
          "cards": [
            {"slotCode": "A", "heroVerdict": "不能", "oneLineReason": "常温超过 2 小时就别吃了。"}
          ]
        }
        """)
        lines.append("")
        lines.append("【问题】")
        lines.append(String(prompt.prefix(400)))
        lines.append("")
        lines.append("【各模型回答】")
        for (idx, entry) in entries.enumerated() {
            let slot = idx < cards.count ? cards[idx].slotCode : normalizedSlotCode(entry.slotCode, index: idx)
            lines.append("=== 槽位 \(slot)（\(entry.providerName) / \(entry.modelName)） ===")
            lines.append(String(entry.responseText.prefix(maxAnswerCharsForLLM)))
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private static func extractJSONObject(_ raw: String) -> String? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let start = trimmed.firstIndex(of: "{"),
              let end = trimmed.lastIndex(of: "}"),
              start < end else {
            return nil
        }
        return String(trimmed[start...end])
    }

    /// 线程安全的预编译正则缓存：消除 `stripMarkdown` 每行重复编译 `NSRegularExpression` 的 CPU 开销。
    private final class CompiledRegexCache: @unchecked Sendable {
        static let shared = CompiledRegexCache()
        private let lock = NSLock()
        private var storage: [String: NSRegularExpression] = [:]

        func regex(for pattern: String) -> NSRegularExpression? {
            lock.lock()
            if let hit = storage[pattern] {
                lock.unlock()
                return hit
            }
            lock.unlock()
            guard let compiled = try? NSRegularExpression(pattern: pattern, options: []) else {
                return nil
            }
            lock.lock()
            storage[pattern] = compiled
            lock.unlock()
            return compiled
        }
    }

    private static func replaceRegex(_ text: String, pattern: String, with template: String) -> String {
        guard let regex = CompiledRegexCache.shared.regex(for: pattern) else {
            return text
        }
        let range = NSRange(text.startIndex..., in: text)
        return regex.stringByReplacingMatches(in: text, options: [], range: range, withTemplate: template)
    }
}

// MARK: - 本地持久化缓存（按 turnID 落盘）

/// 「一眼看结论」摘要本地缓存，按 `turnID` 与内容指纹存储并后台防抖异步持久化到磁盘 JSON。
@MainActor
@Observable
final class GlanceVerdictStore {
    static let shared = GlanceVerdictStore()

    /// 最多保留的轮次缓存条数，避免长期使用文件无限膨胀。
    static let maxCachedEntries = 200
    /// 默认写盘防抖延迟（250ms），合并短时间内连续写入并移出主线程。
    static let defaultPersistDebounceNanoseconds: UInt64 = 250_000_000

    private struct PersistedEntry: Codable, Sendable {
        var summary: GlanceVerdictSummary
        var contentFingerprint: String?
    }

    private struct PersistedPayload: Codable, Sendable {
        var version: Int = 2
        var entries: [PersistedEntry]
    }

    private(set) var summariesByTurnID: [UUID: GlanceVerdictSummary] = [:]
    private(set) var fingerprintsByTurnID: [UUID: String] = [:]
    private let storeURL: URL
    private let persistDebounceNanoseconds: UInt64
    @ObservationIgnored private var persistTask: Task<Void, Never>?
    @ObservationIgnored private var persistGeneration: UInt64 = 0

    /// 串行后台写盘队列，防止并发防抖写入与同步 flush 竞争同一文件。
    private nonisolated static let ioQueue = DispatchQueue(label: "com.kown.glance-verdict-store.io", qos: .utility)
    /// 按规范路径登记尚未落盘的防抖 flush 闭包，保证同进程立即构造新 Store 读取时数据零丢失。
    @MainActor private static var pendingFlushByURL: [URL: (token: UUID, flush: () -> Void)] = [:]

    init(
        storeURL: URL? = nil,
        loadFromDisk: Bool = true,
        persistDebounceNanoseconds: UInt64 = GlanceVerdictStore.defaultPersistDebounceNanoseconds
    ) {
        self.persistDebounceNanoseconds = persistDebounceNanoseconds
        if let storeURL {
            self.storeURL = storeURL
        } else {
            let fm = FileManager.default
            let base = (try? fm.url(
                for: .applicationSupportDirectory,
                in: .userDomainMask,
                appropriateFor: nil,
                create: true
            )) ?? fm.temporaryDirectory
            let dir = base.appendingPathComponent("Kown", isDirectory: true)
            self.storeURL = dir.appendingPathComponent("glance-verdicts.json")
        }

        if loadFromDisk {
            reloadFromDisk()
        }
    }

    /// 读取指定 `turnID` 对应的缓存摘要（不做指纹校验，保持历史调用 100% 兼容）。
    func summary(for turnID: UUID) -> GlanceVerdictSummary? {
        summariesByTurnID[turnID]
    }

    /// 读取指定 `turnID` 对应的缓存摘要，并校验回答内容指纹；指纹不匹配时视为过期失效返回 `nil`。
    func summary(for turnID: UUID, expectedFingerprint: String?) -> GlanceVerdictSummary? {
        guard let cached = summariesByTurnID[turnID] else { return nil }
        guard let expectedFingerprint else { return cached }
        guard fingerprintsByTurnID[turnID] == expectedFingerprint else { return nil }
        return cached
    }

    /// 读取指定 `turnID` 已记录的内容指纹。
    func fingerprint(for turnID: UUID) -> String? {
        fingerprintsByTurnID[turnID]
    }

    /// 写入或更新某轮的结论摘要（可选附带回答内容指纹）并调度后台防抖落盘（`turnID == nil` 的临时样板不落盘）。
    func save(_ summary: GlanceVerdictSummary, contentFingerprint: String? = nil) {
        guard let turnID = summary.turnID else { return }
        summariesByTurnID[turnID] = summary
        if let contentFingerprint {
            fingerprintsByTurnID[turnID] = contentFingerprint
        } else {
            fingerprintsByTurnID.removeValue(forKey: turnID)
        }
        trimIfNeeded()
        schedulePersist()
    }

    /// 删除指定轮次缓存并调度后台防抖落盘。
    func remove(for turnID: UUID) {
        let removedSummary = summariesByTurnID.removeValue(forKey: turnID)
        let removedFingerprint = fingerprintsByTurnID.removeValue(forKey: turnID)
        guard removedSummary != nil || removedFingerprint != nil else { return }
        schedulePersist()
    }

    /// 清空全部缓存并调度后台防抖落盘。
    func clear() {
        summariesByTurnID.removeAll()
        fingerprintsByTurnID.removeAll()
        schedulePersist()
    }

    /// 立即把尚未完成的防抖写入刷新到磁盘（用于测试或应用退后台前收尾）。
    func flushPendingPersistence() {
        let canonical = storeURL.standardizedFileURL
        if let pending = Self.pendingFlushByURL.removeValue(forKey: canonical) {
            pending.flush()
        }
    }

    /// 从磁盘重新加载缓存（兼容 v2 带指纹封装与 v1 旧数组格式）。
    func reloadFromDisk() {
        flushPendingPersistence()
        guard let data = try? Data(contentsOf: storeURL), !data.isEmpty else {
            summariesByTurnID = [:]
            fingerprintsByTurnID = [:]
            return
        }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        if let payload = try? decoder.decode(PersistedPayload.self, from: data) {
            var map: [UUID: GlanceVerdictSummary] = [:]
            var fpMap: [UUID: String] = [:]
            for item in payload.entries {
                if let id = item.summary.turnID {
                    map[id] = item.summary
                    if let fp = item.contentFingerprint {
                        fpMap[id] = fp
                    }
                }
            }
            summariesByTurnID = map
            fingerprintsByTurnID = fpMap
        } else if let list = try? decoder.decode([GlanceVerdictSummary].self, from: data) {
            var map: [UUID: GlanceVerdictSummary] = [:]
            for item in list {
                if let id = item.turnID {
                    map[id] = item
                }
            }
            summariesByTurnID = map
            fingerprintsByTurnID = [:]
        } else {
            // 磁盘缓存文件损坏（截断 / 非法 JSON）：安全清零内存状态，不崩溃、不保留脏数据。
            summariesByTurnID = [:]
            fingerprintsByTurnID = [:]
        }
    }

    // MARK: - Private

    private func trimIfNeeded() {
        guard summariesByTurnID.count > Self.maxCachedEntries else { return }
        let sorted = summariesByTurnID.values.sorted { $0.generatedAt > $1.generatedAt }
        var kept: [UUID: GlanceVerdictSummary] = [:]
        var keptFingerprints: [UUID: String] = [:]
        for item in sorted.prefix(Self.maxCachedEntries) {
            if let id = item.turnID {
                kept[id] = item
                if let fp = fingerprintsByTurnID[id] {
                    keptFingerprints[id] = fp
                }
            }
        }
        summariesByTurnID = kept
        fingerprintsByTurnID = keptFingerprints
    }

    private func schedulePersist() {
        persistTask?.cancel()
        persistGeneration &+= 1
        let generation = persistGeneration
        let targetURL = storeURL
        let canonicalURL = storeURL.standardizedFileURL
        let debounce = persistDebounceNanoseconds
        let token = UUID()

        let entries: [PersistedEntry] = summariesByTurnID.values
            .sorted { $0.generatedAt > $1.generatedAt }
            .map { summary in
                PersistedEntry(
                    summary: summary,
                    contentFingerprint: summary.turnID.flatMap { fingerprintsByTurnID[$0] }
                )
            }

        let flushClosure: () -> Void = { [weak self] in
            self?.persistTask?.cancel()
            self?.persistTask = nil
            Self.writeSnapshotSync(entries: entries, to: targetURL)
        }
        Self.pendingFlushByURL[canonicalURL] = (token: token, flush: flushClosure)

        persistTask = Task { @MainActor [weak self] in
            if debounce > 0 {
                try? await Task.sleep(nanoseconds: debounce)
            }
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                Self.writeSnapshotSync(entries: entries, to: targetURL)
            }.value
            if Self.pendingFlushByURL[canonicalURL]?.token == token {
                Self.pendingFlushByURL.removeValue(forKey: canonicalURL)
            }
            if let self, self.persistGeneration == generation {
                self.persistTask = nil
            }
        }
    }

    private nonisolated static func writeSnapshotSync(entries: [PersistedEntry], to url: URL) {
        ioQueue.sync {
            let dir = url.deletingLastPathComponent()
            try? FileManager.default.createDirectory(
                at: dir,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o700 as NSNumber]
            )
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys]
            encoder.dateEncodingStrategy = .iso8601
            let payload = PersistedPayload(entries: entries)
            guard let data = try? encoder.encode(payload) else { return }
            try? data.write(to: url, options: [.atomic])
        }
    }
}
