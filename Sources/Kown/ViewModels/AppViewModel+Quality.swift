import Foundation

/// 答案质量增强:自我反思修订 + 事实核查。两者都是 opt-in 的「对某一轮再跑一遍」动作,
/// 结构对齐 `analyzeConsensus` / `judgeCompare`:独立 state、写回 Turn、落盘。
extension AppViewModel {

    // MARK: - 取一轮的主答案(用于反思 / 核查的输入)

    /// 取一轮里最值得复核的「主答案」:Council/Debate 优先 chair 综合;否则取首个非空回答。
    func primaryAnswer(for turn: Turn) -> String {
        if let chair = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines), !chair.isEmpty {
            return chair
        }
        if let summary = turn.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines), !summary.isEmpty {
            return summary
        }
        for key in turn.panelOrder {
            let t = (turn.responses[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !t.isEmpty { return t }
        }
        return turn.responses.values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first(where: { !$0.isEmpty }) ?? ""
    }

    // MARK: - 自我反思修订

    func isRevising(turnID: UUID) -> Bool {
        MoAAndStitchStore.shared.bind(viewModel: self, observedTurnID: turnID)
        return revisingTurns.contains(turnID)
    }

    /// 对某轮主答案跑一轮「批评 + 修订」,结果写回 `Turn.selfRevision`。
    func reviseTurn(turnID: UUID) {
        guard !revisingTurns.contains(turnID) else { return }
        guard let convID = selectedConversationID,
              let convIdx = conversations.firstIndex(where: { $0.id == convID }),
              let turnIdx = conversations[convIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
        let turn = conversations[convIdx].turns[turnIdx]
        let answer = primaryAnswer(for: turn)
        guard !answer.isEmpty else {
            revisionErrors[turnID] = "这一轮还没有可修订的答案。"
            return
        }
        guard let cfg = chairProvider ?? providers.first(where: { $0.enabled && !$0.kind.isCLI }), !cfg.kind.isCLI else {
            revisionErrors[turnID] = "没有可用的 API provider(CLI 不支持)。到配置里启用一个。"
            return
        }
        let question = turn.prompt
        revisingTurns.insert(turnID)
        revisionErrors[turnID] = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.revisingTurns.remove(turnID) }
            guard let result = await SelfReflectionService.reflect(question: question, answer: answer, provider: cfg) else {
                self.revisionErrors[turnID] = "自我反思失败(\(cfg.displayName)):稍后再试。"
                return
            }
            guard let cIdx = self.conversations.firstIndex(where: { $0.id == convID }),
                  let tIdx = self.conversations[cIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
            self.conversations[cIdx].turns[tIdx].selfRevision = SelfRevision(
                critique: result.critique, revised: result.revised, providerID: cfg.id.uuidString
            )
            self.conversations[cIdx].updatedAt = Date()
            ConversationStore.save(self.conversations[cIdx])
        }
    }

    // MARK: - 事实核查

    func isFactChecking(turnID: UUID) -> Bool { factCheckingTurns.contains(turnID) }

    // MARK: - 可信度 / 证据锁定

    func isAssessingTrust(turnID: UUID) -> Bool { assessingTrustTurns.contains(turnID) }

    /// 本地生成回答可信度报告,重点标出未绑定来源的事实句。无网络 / 无模型成本。
    func assessAnswerTrust(turnID: UUID) {
        guard !assessingTrustTurns.contains(turnID) else { return }
        guard let convID = selectedConversationID,
              let convIdx = conversations.firstIndex(where: { $0.id == convID }),
              let turnIdx = conversations[convIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
        let turn = conversations[convIdx].turns[turnIdx]
        let answer = primaryAnswer(for: turn)
        guard !answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            trustReportErrors[turnID] = "这一轮还没有可分析的答案。"
            return
        }

        assessingTrustTurns.insert(turnID)
        trustReportErrors[turnID] = nil
        let report = AnswerTrustService.analyze(
            question: turn.prompt,
            answer: answer,
            sources: turn.sources ?? [],
            knowledgeSources: turn.knowledgeSources ?? [],
            evidenceLocked: true
        )
        guard let liveConvIdx = conversations.firstIndex(where: { $0.id == convID }),
              let liveTurnIdx = conversations[liveConvIdx].turns.firstIndex(where: { $0.id == turnID }) else {
            assessingTrustTurns.remove(turnID)
            return
        }
        conversations[liveConvIdx].turns[liveTurnIdx].answerTrustReport = report
        conversations[liveConvIdx].updatedAt = Date()
        ConversationStore.save(conversations[liveConvIdx])
        assessingTrustTurns.remove(turnID)
    }

    /// 对某轮主答案做事实核查(抽论断 → web 检索 → 逐条判定),结果写回 `Turn.factCheck`。
    func factCheckTurn(turnID: UUID) {
        guard !factCheckingTurns.contains(turnID) else { return }
        guard let convID = selectedConversationID,
              let convIdx = conversations.firstIndex(where: { $0.id == convID }),
              let turnIdx = conversations[convIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
        let turn = conversations[convIdx].turns[turnIdx]
        let answer = primaryAnswer(for: turn)
        guard !answer.isEmpty else {
            factCheckErrors[turnID] = "这一轮还没有可核查的答案。"
            return
        }
        guard canEnableWebSearch, let key = try? WebSearchKey.load(), !key.isEmpty else {
            factCheckErrors[turnID] = "事实核查需先在 设置 ▸ Web Search 配置 Firecrawl Key。"
            return
        }
        guard let cfg = chairProvider ?? providers.first(where: { $0.enabled && !$0.kind.isCLI }), !cfg.kind.isCLI else {
            factCheckErrors[turnID] = "没有可用的 API provider(CLI 不支持)。到配置里启用一个。"
            return
        }
        let question = turn.prompt
        let baseURL = webSearchConfig.baseURL
        factCheckingTurns.insert(turnID)
        factCheckErrors[turnID] = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.factCheckingTurns.remove(turnID) }
            guard let result = await FactCheckService.check(
                question: question, answer: answer, provider: cfg,
                firecrawlBaseURL: baseURL, firecrawlKey: key
            ), !result.claims.isEmpty else {
                self.factCheckErrors[turnID] = "事实核查没有产出可用结果(可能没抽到可核查的论断)。"
                return
            }
            guard let cIdx = self.conversations.firstIndex(where: { $0.id == convID }),
                  let tIdx = self.conversations[cIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
            self.conversations[cIdx].turns[tIdx].factCheck = result
            self.conversations[cIdx].updatedAt = Date()
            ConversationStore.save(self.conversations[cIdx])
        }
    }

    // MARK: - 合成最优终稿(Council / Compare)

    func isSynthesizing(turnID: UUID) -> Bool { synthesizingTurns.contains(turnID) }

    /// 把某轮各家回答合成一份最优终稿,结果写回 `Turn.synthesizedConclusion`。
    /// 答案收集对齐 `analyzeConsensus`(panelOrder + providerSnapshot 展示名),≥2 家非空才可跑。
    func synthesizeTurn(turnID: UUID) {
        guard !synthesizingTurns.contains(turnID) else { return }
        guard let convID = selectedConversationID,
              let convIdx = conversations.firstIndex(where: { $0.id == convID }),
              let turnIdx = conversations[convIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
        let turn = conversations[convIdx].turns[turnIdx]

        var answers: [ConsensusAnalyzer.NamedAnswer] = []
        for key in turn.panelOrder {
            let text = (turn.responses[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let name = turn.providerSnapshot[key]?.displayName ?? "模型"
            answers.append(.init(name: name, text: text))
        }
        guard answers.count >= 2 else {
            synthesisErrors[turnID] = "至少需要两家有效回答才能合成终稿。"
            return
        }
        guard let cfg = chairProvider ?? providers.first(where: { $0.enabled && !$0.kind.isCLI }), !cfg.kind.isCLI else {
            synthesisErrors[turnID] = "没有可用的 API provider(CLI 不支持)。到配置里启用一个。"
            return
        }
        let question = turn.prompt
        let consensus = turn.consensusAnalysis
        synthesizingTurns.insert(turnID)
        synthesisErrors[turnID] = nil
        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { self.synthesizingTurns.remove(turnID) }
            guard let result = await SynthesisService.synthesize(
                question: question, answers: answers, consensus: consensus, provider: cfg
            ) else {
                self.synthesisErrors[turnID] = "合成失败(\(cfg.displayName)):稍后再试。"
                return
            }
            guard let cIdx = self.conversations.firstIndex(where: { $0.id == convID }),
                  let tIdx = self.conversations[cIdx].turns.firstIndex(where: { $0.id == turnID }) else { return }
            self.conversations[cIdx].turns[tIdx].synthesizedConclusion = SynthesizedConclusion(
                text: result.text, providerID: cfg.id.uuidString, rationale: result.rationale
            )
            self.conversations[cIdx].updatedAt = Date()
            ConversationStore.save(self.conversations[cIdx])
        }
    }

    // MARK: - 红队压测 / 事实核查 一键修订终稿闭环

    /// 按红队压测中的改口(`conceded`)条目定向修补本轮终稿,结果存入独立持久化 store 供卡片前后对比。
    func patchTurnFromRedTeam(turnID: UUID) {
        let store = MoAAndStitchStore.shared
        store.bind(viewModel: self, observedTurnID: turnID)
        let key = MoAAndStitchStore.patchKey(turnID: turnID, source: .redTeam)
        guard !store.patchingKeys.contains(key) else { return }

        guard let turn = findTurn(turnID: turnID),
              let redTeam = turn.redTeamResult else {
            store.patchErrorsByKey[key] = "未找到该轮的红队压测记录。"
            return
        }
        let conceded = redTeam.attacks.filter { $0.resolution == "conceded" }
        guard !conceded.isEmpty else {
            store.patchErrorsByKey[key] = "红队压测中没有需要修补的改口项。"
            return
        }
        let original = primaryAnswer(for: turn)
        guard !original.isEmpty else {
            store.patchErrorsByKey[key] = "这一轮没有可修订的原答案。"
            return
        }
        guard let cfg = chairProvider ?? providers.first(where: { $0.enabled && !$0.kind.isCLI }), !cfg.kind.isCLI else {
            store.patchErrorsByKey[key] = "没有可用的 API provider(CLI 不支持)。请先在设置中启用一个。"
            return
        }

        let prompt = QualityPatchPromptBuilder.buildRedTeamPatchPrompt(
            question: turn.prompt,
            originalAnswer: original,
            concededAttacks: conceded,
            verdict: redTeam.verdict
        )
        runQualityPatch(
            key: key,
            turnID: turnID,
            source: .redTeam,
            originalAnswer: original,
            addressedCount: conceded.count,
            prompt: prompt,
            provider: cfg
        )
    }

    /// 按事实核查中的存疑(`doubtful`)条目定向修补本轮终稿,结果存入独立持久化 store 供卡片前后对比。
    func patchTurnFromFactCheck(turnID: UUID) {
        let store = MoAAndStitchStore.shared
        store.bind(viewModel: self, observedTurnID: turnID)
        let key = MoAAndStitchStore.patchKey(turnID: turnID, source: .factCheck)
        guard !store.patchingKeys.contains(key) else { return }

        guard let turn = findTurn(turnID: turnID),
              let factCheck = turn.factCheck else {
            store.patchErrorsByKey[key] = "未找到该轮的事实核查记录。"
            return
        }
        let doubtful = factCheck.claims.filter { $0.verdict == "doubtful" }
        guard !doubtful.isEmpty else {
            store.patchErrorsByKey[key] = "事实核查中没有存疑条目需要修补。"
            return
        }
        let original = primaryAnswer(for: turn)
        guard !original.isEmpty else {
            store.patchErrorsByKey[key] = "这一轮没有可修订的原答案。"
            return
        }
        guard let cfg = chairProvider ?? providers.first(where: { $0.enabled && !$0.kind.isCLI }), !cfg.kind.isCLI else {
            store.patchErrorsByKey[key] = "没有可用的 API provider(CLI 不支持)。请先在设置中启用一个。"
            return
        }

        let prompt = QualityPatchPromptBuilder.buildFactCheckPatchPrompt(
            question: turn.prompt,
            originalAnswer: original,
            doubtfulClaims: doubtful
        )
        runQualityPatch(
            key: key,
            turnID: turnID,
            source: .factCheck,
            originalAnswer: original,
            addressedCount: doubtful.count,
            prompt: prompt,
            provider: cfg
        )
    }

    private func findTurn(turnID: UUID) -> Turn? {
        if let turn = selectedConversation?.turns.first(where: { $0.id == turnID }) {
            return turn
        }
        for conv in conversations {
            if let turn = conv.turns.first(where: { $0.id == turnID }) {
                return turn
            }
        }
        return nil
    }

    private func runQualityPatch(
        key: String,
        turnID: UUID,
        source: QualityPatchResult.SourceKind,
        originalAnswer: String,
        addressedCount: Int,
        prompt: String,
        provider: ProviderConfig
    ) {
        let store = MoAAndStitchStore.shared
        store.patchingKeys.insert(key)
        store.patchErrorsByKey[key] = nil

        Task { @MainActor in
            defer { store.patchingKeys.remove(key) }
            do {
                let apiKey = provider.kind.needsAPIKey ? (try KeychainStore.load(id: provider.id)) : ""
                let client = ProviderRegistry.client(for: provider.kind)
                let options = ChatOptions(
                    systemPrompt: "你是严谨的技术编辑与事实修正专家。请严格依据给定的问题清单定向修补原答案中的错误与存疑表述,保留正确部分的结构与内容。",
                    temperature: 0.25,
                    maxTokens: 2400
                )
                var collected = ""
                for try await chunk in client.stream(prompt: prompt, options: options, config: provider, apiKey: apiKey) {
                    if Task.isCancelled { return }
                    switch chunk {
                    case .text(let t):
                        collected += t
                    case .usage(let input, let output, let cached):
                        UsageStore.shared.record(
                            providerKind: provider.kind,
                            model: provider.model,
                            inputTokens: input,
                            outputTokens: output,
                            cachedTokens: cached
                        )
                    default:
                        break
                    }
                }
                guard let parsed = QualityPatchPromptBuilder.parse(collected) else {
                    store.patchErrorsByKey[key] = "修订失败(\(provider.displayName)):模型未返回有效修订稿。"
                    return
                }
                store.qualityPatchesByKey[key] = QualityPatchResult(
                    turnID: turnID,
                    source: source,
                    originalAnswer: originalAnswer,
                    revisedAnswer: parsed.revisedAnswer,
                    changeSummary: parsed.summary,
                    addressedCount: addressedCount,
                    providerLabel: "\(provider.displayName) · \(provider.model)"
                )
                store.persist()
            } catch {
                store.patchErrorsByKey[key] = "修订失败(\(provider.displayName)):\(error.localizedDescription)"
            }
        }
    }
}

/// 纯函数提示词构造与解析器:红队压测 / 事实核查一键修补终稿共用(便于单测覆盖)。
enum QualityPatchPromptBuilder {
    static func buildRedTeamPatchPrompt(
        question: String,
        originalAnswer: String,
        concededAttacks: [RedTeamResult.Attack],
        verdict: String
    ) -> String {
        var lines: [String] = []
        lines.append("下面是一份原答案,以及红队压测中已经被原模型承认并「改口(conceded)」的问题清单。")
        lines.append("请你**定向修补**原答案中对应的错误、幻觉或无依据表述,保留原答案中正确且有价值的内容,输出完整的新版终稿。")
        lines.append("")
        lines.append("【原问题】")
        lines.append(String(question.prefix(1200)))
        lines.append("")
        lines.append("【原答案】")
        lines.append(String(originalAnswer.prefix(6000)))
        lines.append("")
        if !verdict.isEmpty {
            lines.append("【红队总体结论】")
            lines.append(verdict)
            lines.append("")
        }
        lines.append("【需要修补的改口项(\(concededAttacks.count) 条)】")
        for (idx, item) in concededAttacks.enumerated() {
            lines.append("\(idx + 1). 被质疑论断: \(item.claim)")
            lines.append("   红队攻击: \(item.attack)")
            if !item.defense.isEmpty {
                lines.append("   改口承认: \(item.defense)")
            }
        }
        lines.append("")
        lines.append("严格按以下两段格式输出(中文):")
        lines.append("【修补摘要】")
        lines.append("<1-3 句概括具体修正了哪几处问题>")
        lines.append("【修订终稿】")
        lines.append("<修补后的完整 Markdown 终稿>")
        return lines.joined(separator: "\n")
    }

    static func buildFactCheckPatchPrompt(
        question: String,
        originalAnswer: String,
        doubtfulClaims: [FactCheckResult.Claim]
    ) -> String {
        var lines: [String] = []
        lines.append("下面是一份原答案,以及外部检索事实核查中判定为「存疑(doubtful)」的论断清单与核查依据。")
        lines.append("请你**定向修补**原答案中的存疑/不准确事实(依据核查说明修正或明确限定边界),保留其他已验证和合理内容,输出完整的新版终稿。")
        lines.append("")
        lines.append("【原问题】")
        lines.append(String(question.prefix(1200)))
        lines.append("")
        lines.append("【原答案】")
        lines.append(String(originalAnswer.prefix(6000)))
        lines.append("")
        lines.append("【需要修补的存疑论断(\(doubtfulClaims.count) 条)】")
        for (idx, item) in doubtfulClaims.enumerated() {
            lines.append("\(idx + 1). 存疑论断: \(item.claim)")
            if !item.note.isEmpty {
                lines.append("   核查依据: \(item.note)")
            }
        }
        lines.append("")
        lines.append("严格按以下两段格式输出(中文):")
        lines.append("【修补摘要】")
        lines.append("<1-3 句概括如何修正或限定了存疑事实>")
        lines.append("【修订终稿】")
        lines.append("<修补后的完整 Markdown 终稿>")
        return lines.joined(separator: "\n")
    }

    static func parse(_ raw: String) -> (revisedAnswer: String, summary: String)? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        let summaryMarkers = ["【修补摘要】", "【修補摘要】", "修补摘要:", "修补摘要："]
        let revisedMarkers = ["【修订终稿】", "【修訂終稿】", "【修订答案】", "修订终稿:", "修订终稿："]

        func find(_ markers: [String]) -> Range<String.Index>? {
            for m in markers { if let r = text.range(of: m) { return r } }
            return nil
        }
        let sRange = find(summaryMarkers)
        let rRange = find(revisedMarkers)
        if let rRange {
            let revised = String(text[rRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !revised.isEmpty else { return nil }
            var summary = ""
            if let sRange, sRange.upperBound <= rRange.lowerBound {
                summary = String(text[sRange.upperBound..<rRange.lowerBound])
                    .trimmingCharacters(in: .whitespacesAndNewlines)
            }
            return (revised, summary)
        }
        return (text, "")
    }
}
