import Foundation

/// 用「小而便宜」的模型,从一个会话里抽取**值得长期保留**的事实 / 偏好 / 决定,写进 `MemoryStore`。
///
/// 演化能力:
/// - 抽取前自动带入当前作用域相关的旧活跃记忆(`[M1]`, `[M2]`, …);
/// - 当对话中出现偏好/事实/技术栈变更(与旧记忆冲突)时,模型输出 `[UPDATE #M编号][类别][实体] 新事实`,
///   自动将过时旧记忆标记为 `superseded`(历史版本)并链接 `supersedesID`,避免新旧冲突污染上下文;
/// - 向下兼容纯 `- 记忆内容` 列表格式与既有调用方签名。
enum MemoryExtractor {
    /// 会话累计到该轮数才首次抽取(太短的会话没什么可沉淀)。
    static let triggerTurnCount = 2
    /// 距上次抽取又新增这么多轮,才再抽一次(避免每轮都调用小模型)。
    static let incrementalThreshold = 3
    /// 单次抽取最多产出多少条(防止一次塞爆记忆库)。
    static let maxItemsPerRun = 6
    /// 抽取前带入对比的既有活跃记忆最大条数(兼顾相关命中与近期事实)。
    static let maxExistingContextItems = 18

    /// 跑一次抽取,返回 (抽出的记忆文本数组, 抽取到的轮次水位)。
    /// 内部直接把结构化提案(含类别/实体/冲突取代关系)写入 `MemoryStore.shared`,
    /// 外层既有调用方继续调用 `addMany` 时会自动按近重复跳过,保持 100% 兼容且零重复。
    @MainActor
    static func extract(
        for conv: Conversation,
        chair: ProviderConfig?,
        firstEnabled: ProviderConfig?
    ) async -> (memories: [String], extractedThroughTurnCount: Int)? {
        // 选 provider: chair > first enabled(与 summarizer 一致)
        guard let provider = chair ?? firstEnabled else { return nil }
        // CLI 类不适合跑抽取(无法保证短输出 + 非交互)
        guard !provider.kind.isCLI else { return nil }

        let total = conv.turns.count
        let alreadyDone = conv.memoryExtractedThroughTurnCount
        guard total > alreadyDone else { return nil }
        let newTurns = Array(conv.turns[alreadyDone..<total])
        guard !newTurns.isEmpty else { return nil }

        // 抽取前带入相关旧活跃记忆,让模型能识别新旧事实冲突并输出 [UPDATE #Mn]。
        let existingScope = MemoryStore.shared.injectableItems(personaID: conv.personaID)
        let relatedExisting = selectExistingContext(for: newTurns, from: existingScope)
        let prompt = buildPrompt(newTurns: newTurns, existingMemories: relatedExisting)

        do {
            let key = try KeychainStore.load(id: provider.id)
            let client = ProviderRegistry.client(for: provider.kind)
            let options = ChatOptions(
                systemPrompt: "你是一个长期记忆抽取与事实演化助手。只抽取跨会话长期有用的恒久信息,识别事实变更并严格按格式输出。",
                temperature: 0.1,
                maxTokens: 700
            )
            var collected = ""
            for try await chunk in client.stream(
                prompt: prompt, options: options, config: provider, apiKey: key
            ) {
                if case .text(let t) = chunk { collected += t }
                if collected.count >= 3000 { break }
            }
            let proposals = parseStructured(collected, existingMemories: relatedExisting)
            if !proposals.isEmpty {
                MemoryStore.shared.applyProposals(
                    proposals,
                    sourceConversationID: conv.id,
                    personaID: conv.personaID
                )
            }
            // 即便没抽到内容,也要把水位推进,避免下次又对同样的轮次重复调用。
            return (proposals.map(\.text), total)
        } catch {
            return nil
        }
    }

    // MARK: - 上下文旧记忆筛选与 Prompt 构建

    /// 选出与本批新增轮最相关的旧活跃记忆(混合检索命中优先 + 近期活跃兜底)。
    nonisolated static func selectExistingContext(
        for newTurns: [Turn],
        from scope: [MemoryItem],
        limit: Int = maxExistingContextItems
    ) -> [MemoryItem] {
        let active = scope.filter(\.isActive)
        guard !active.isEmpty, limit > 0 else { return [] }
        let query = newTurns.map(\.prompt).joined(separator: " ")
        var picked: [MemoryItem] = []
        var seen = Set<UUID>()
        for item in MemoryStore.selectForInjection(items: active, query: query, topK: min(10, limit)) {
            if seen.insert(item.id).inserted { picked.append(item) }
        }
        for item in active where picked.count < limit {
            if seen.insert(item.id).inserted { picked.append(item) }
        }
        return picked
    }

    nonisolated static func buildPrompt(
        newTurns: [Turn],
        existingMemories: [MemoryItem] = []
    ) -> String {
        var lines: [String] = []
        lines.append("从下面的对话里,抽取**值得长期保留、跨会话仍然有用**的信息,作为用户的长期记忆。")
        lines.append("只保留这几类:")
        lines.append("1) 偏好:用户的稳定偏好 / 习惯(如:喜欢简洁回答、常用某编程语言、所在时区)。")
        lines.append("2) 事实:关于用户的恒久事实(如:职业、居住城市、团队规模)。")
        lines.append("3) 项目:正在长期推进的项目名、技术栈、产品目标。")
        lines.append("4) 决定:明确做出的长期决定 / 技术选型 / 约定。")
        lines.append("")

        if !existingMemories.isEmpty {
            lines.append("【已有长期记忆(供冲突/变更比对)】")
            for (idx, item) in existingMemories.enumerated() {
                let entStr = item.entities.isEmpty ? "" : " (\(item.entities.joined(separator: ", ")))"
                lines.append("[M\(idx + 1)] [\(item.category.displayName)]\(entStr) \(item.text)")
            }
            lines.append("")
        }

        lines.append("输出格式(每条一行,最多 \(maxItemsPerRun) 条,不要输出解释或多余文字):")
        lines.append("- 全新记忆: `[NEW][类别][实体1,实体2] 一句话中文记忆(≤50字)`")
        if !existingMemories.isEmpty {
            lines.append("- 取代/更新旧记忆(当用户的新事实/偏好与上方 `[M编号]` 冲突或变更时): `[UPDATE #M编号][类别][实体1,实体2] 更新后的一句话中文记忆(≤50字)`")
            lines.append("- 如果对话中的信息与已有记忆语义一致且未变化,请**不要**重复输出。")
        }
        lines.append("- 类别只能是:偏好 / 事实 / 项目 / 决定。")
        lines.append("- **不要**抽取一次性问答、临时上下文、与本对话强绑定的细节。宁缺毋滥。")
        lines.append("- 没有任何值得保留或更新的,就只输出一行:无")
        lines.append("")
        lines.append("【对话】")
        for (i, turn) in newTurns.enumerated() {
            lines.append("--- 第 \(i + 1) 轮 ---")
            lines.append("用户: \(snippet(turn.prompt, max: 600))")
            let answer = bestAnswer(from: turn)
            if !answer.isEmpty {
                lines.append("模型: \(snippet(answer, max: 400))")
            }
        }
        return lines.joined(separator: "\n")
    }

    // MARK: - 结构化与兼容解析

    /// 解析模型输出为结构化提案(支持 `[UPDATE #Mn][类别][实体] 正文`、`[NEW][类别][实体] 正文` 以及普通 `- 正文` 兜底)。
    nonisolated static func parseStructured(
        _ raw: String,
        existingMemories: [MemoryItem] = []
    ) -> [MemoryStore.MemoryUpdateProposal] {
        var out: [MemoryStore.MemoryUpdateProposal] = []
        var seen = Set<String>()

        for rawLine in raw.split(separator: "\n", omittingEmptySubsequences: true) {
            var line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            // 剥常见列表前缀
            for prefix in ["- ", "* ", "• ", "・ "] {
                if line.hasPrefix(prefix) { line = String(line.dropFirst(prefix.count)); break }
            }
            line = stripLeadingNumber(line).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !line.isEmpty else { continue }

            let lower = line.lowercased()
            if line == "无" || line == "没有" || lower == "none" || lower == "n/a" { continue }

            var supersedesID: UUID? = nil
            var category: MemoryCategory? = nil
            var entities: [String] = []
            var body = line

            // 解析连续的前缀方括号标签: [NEW] / [UPDATE #M3] / [类别] / [实体1,实体2]
            var bracketTokens: [String] = []
            while body.hasPrefix("["), let close = body.firstIndex(of: "]") {
                let token = String(body[body.index(after: body.startIndex)..<close])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                bracketTokens.append(token)
                body = String(body[body.index(after: close)...])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }

            for token in bracketTokens {
                let upper = token.uppercased()
                if upper == "NEW" {
                    continue
                } else if upper.hasPrefix("UPDATE") || upper.hasPrefix("SUPERSEDE") || upper.hasPrefix("REPLACE") {
                    if let refIndex = parseMemoryRefIndex(token),
                       refIndex >= 1, refIndex <= existingMemories.count {
                        supersedesID = existingMemories[refIndex - 1].id
                    }
                } else if category == nil && isCategoryToken(token) {
                    category = MemoryCategory.parse(token)
                } else {
                    let parsed = token
                        .split(whereSeparator: { $0 == "," || $0 == "、" || $0 == "，" || $0 == ";" })
                        .map { String($0).trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    entities.append(contentsOf: parsed)
                }
            }

            body = body.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            let bodyLower = body.lowercased()
            if body == "无" || body == "没有" || bodyLower == "none" || bodyLower == "n/a" { continue }
            if body.count > 100 { body = String(body.prefix(100)) }

            let dedupKey = body.lowercased()
            guard seen.insert(dedupKey).inserted else { continue }

            let finalCategory = category ?? MemoryStore.inferCategory(from: body)
            let finalEntities = entities.isEmpty
                ? MemoryStore.inferEntities(from: body)
                : MemoryStore.normalizeEntities(entities)

            out.append(MemoryStore.MemoryUpdateProposal(
                text: body,
                category: finalCategory,
                entities: finalEntities,
                supersedesID: supersedesID
            ))
            if out.count >= maxItemsPerRun { break }
        }

        return out
    }

    /// 解析模型输出成纯文本记忆条目数组(保持既有签名与行为向后兼容)。
    nonisolated static func parse(_ raw: String) -> [String] {
        parseStructured(raw, existingMemories: []).map(\.text)
    }

    private nonisolated static func parseMemoryRefIndex(_ token: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: "M(\\d+)", options: [.caseInsensitive]),
              let match = regex.firstMatch(in: token, range: NSRange(token.startIndex..., in: token)),
              let range = Range(match.range(at: 1), in: token) else {
            return nil
        }
        return Int(token[range])
    }

    private nonisolated static func isCategoryToken(_ token: String) -> Bool {
        let norm = token.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let known: Set<String> = [
            "preference", "pref", "偏好", "习惯",
            "fact", "事实", "背景", "身份",
            "decision", "决定", "约定", "规范",
            "project", "项目", "工程", "技术栈",
            "general", "通用"
        ]
        return known.contains(norm)
    }

    private nonisolated static func stripLeadingNumber(_ s: String) -> String {
        var idx = s.startIndex
        var sawDigit = false
        while idx < s.endIndex, s[idx].isNumber {
            sawDigit = true
            idx = s.index(after: idx)
        }
        guard sawDigit, idx < s.endIndex else { return s }
        let sep = s[idx]
        if sep == "." || sep == ")" || sep == "、" {
            return String(s[s.index(after: idx)...])
        }
        return s
    }

    private nonisolated static func bestAnswer(from turn: Turn) -> String {
        if let s = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty {
            return s
        }
        for key in turn.panelOrder {
            if let text = turn.responses[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
                return text
            }
        }
        return ""
    }

    private nonisolated static func snippet(_ text: String, max: Int) -> String {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.count <= max { return t }
        return String(t.prefix(max)) + "…"
    }
}
