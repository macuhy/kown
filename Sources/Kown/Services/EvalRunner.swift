import Foundation
import Observation

/// 评测台执行器:把一个 `EvalSuite` 在选定的若干模型（以及可选的多版本 `PromptVariant`）上
/// 以有界并发跑一遍,逐格保存状态 / 输出 / 耗时 / Token 成本 / 多断言与 AI 语义评分明细。
///
/// 设计:
/// - **有界并发**执行（默认最多 4 路并发），比纯串行显著提速，同时避免瞬间打爆限流；
/// - 支持 6 类断言：`keywordContains`、`keywordsAll`（AND）、`keywordsAny`（OR）、`regex`、`jsonSchema`、
///   以及 `llmJudge`（LLM-as-a-Judge 1–10 分语义 Rubric 评分）；
/// - 支持 Prompt A/B Playground：传入 `variants` 时按 `providers × variants` 展开矩阵列；
/// - 走标准 LLM 作法:`ProviderRegistry.client(for:).stream(...)`,token 用量计入 `UsageStore.shared.record` 并落格统计成本。
@Observable
@MainActor
final class EvalRunner {
    /// 单个格子(某道题在某个模型 × 变体上)的执行状态。
    enum CellPhase: Equatable, Sendable {
        case pending
        case running
        case done(pass: Bool?)   // nil = 未判定(无有效断言)
        case failed              // 流式出错 / 取消
    }

    /// 矩阵中的一列（厂商模型 × 可选 Prompt 变体）。
    struct Column: Identifiable, Hashable, Sendable {
        let provider: ProviderConfig
        let variant: PromptVariant?

        var columnKey: String {
            if let variant {
                return "\(provider.id.uuidString)::\(variant.id.uuidString)"
            }
            return provider.id.uuidString
        }

        var id: String { columnKey }

        var displayTitle: String {
            if let variant {
                return "\(provider.displayName) · \(variant.name)"
            }
            return provider.displayName
        }
    }

    /// 一个格子的完整结果。`caseID` × `providerID` × `variantID` 唯一定位。
    struct Cell: Identifiable, Sendable {
        let caseID: UUID
        let providerID: UUID
        var variantID: UUID? = nil
        var variantName: String? = nil
        var phase: CellPhase = .pending
        var output: String = ""
        var errorText: String?
        var elapsed: TimeInterval = 0
        var inputTokens: Int = 0
        var outputTokens: Int = 0
        var cachedInputTokens: Int = 0
        var estimatedCostUSD: Double? = nil
        /// LLM-as-a-Judge 语义评分（1–10 分；非 Rubric 用例为 nil）。
        var rubricScore: Int? = nil
        /// LLM-as-a-Judge 简短评语。
        var rubricRationale: String? = nil
        /// 每条断言的详细判定记录。
        var assertionDetails: [EvalAssertionOutcome] = []

        var id: String {
            EvalRunner.cellKey(caseID: caseID, providerID: providerID, variantID: variantID)
        }

        var totalTokens: Int { inputTokens + outputTokens }
    }

    /// 可注入的单次模型执行闭包（单测无网模式用）。
    struct ExecutionOutput: Sendable {
        var text: String
        var inputTokens: Int = 0
        var outputTokens: Int = 0
        var cachedInputTokens: Int = 0
    }

    typealias CellExecutor = @Sendable (
        _ prompt: String,
        _ systemPrompt: String?,
        _ provider: ProviderConfig
    ) async throws -> ExecutionOutput

    typealias JudgeExecutor = @Sendable (
        _ question: String,
        _ output: String,
        _ rubric: String,
        _ judgeProvider: ProviderConfig
    ) async throws -> (score: Int, rationale: String)

    /// 默认有界并发数。
    nonisolated static let defaultMaxConcurrency = 4

    nonisolated static func cellKey(caseID: UUID, providerID: UUID, variantID: UUID? = nil) -> String {
        if let variantID {
            return "\(caseID.uuidString):\(providerID.uuidString):\(variantID.uuidString)"
        }
        return "\(caseID.uuidString):\(providerID.uuidString)"
    }

    /// 是否正在跑。
    private(set) var isRunning = false
    /// 本次运行的结果格子(key = "caseID:providerID" 或 "caseID:providerID:variantID")。
    private(set) var cells: [String: Cell] = [:]
    /// 本次运行涉及的模型(快照,运行期间固定)。
    private(set) var runProviders: [ProviderConfig] = []
    /// 本次运行涉及的 Prompt 变体（空 = 标准单版本模式）。
    private(set) var runVariants: [PromptVariant] = []
    /// 本次运行的矩阵列（无变体时等价于 `runProviders`；有变体时为 `providers × variants`）。
    private(set) var runColumns: [Column] = []
    /// 本次运行涉及的用例(快照)。
    private(set) var runCases: [EvalCase] = []
    /// 进度:已完成格子数 / 总格子数。
    private(set) var completedCount = 0
    private(set) var totalCount = 0
    /// 本次运行所属评测集元信息（用于生成落盘快照）。
    private(set) var lastSuiteID: UUID?
    private(set) var lastSuiteName: String = ""
    /// 最近一次完整运行生成的快照。
    private(set) var lastSnapshot: EvalRunSnapshot?

    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private let cellExecutor: CellExecutor?
    @ObservationIgnored private let judgeExecutor: JudgeExecutor?

    init(cellExecutor: CellExecutor? = nil, judgeExecutor: JudgeExecutor? = nil) {
        self.cellExecutor = cellExecutor
        self.judgeExecutor = judgeExecutor
    }

    func cell(caseID: UUID, providerID: UUID, variantID: UUID? = nil) -> Cell? {
        cells[Self.cellKey(caseID: caseID, providerID: providerID, variantID: variantID)]
    }

    // MARK: - 合否与成本聚合(给 UI 汇总用)

    /// 某个模型（及可选变体）在本次运行里通过 / 判定总数(无断言的不计入分母)。
    func score(for providerID: UUID, variantID: UUID? = nil) -> (pass: Int, judged: Int) {
        let s = stats(for: providerID, variantID: variantID)
        return (s.pass, s.judged)
    }

    /// 某一列的完整聚合指标（通过率、平均语义分、Token 总量、预估成本、平均耗时）。
    func stats(for providerID: UUID, variantID: UUID? = nil) -> EvalColumnStats {
        var pass = 0, judged = 0
        var rubricSum = 0, rubricCount = 0
        var inputTok = 0, outputTok = 0
        var costSum = 0.0, hasCost = false
        var elapsedSum = 0.0, elapsedCount = 0

        for c in runCases {
            guard let cell = cell(caseID: c.id, providerID: providerID, variantID: variantID) else { continue }
            if case .done(let p) = cell.phase, let p {
                judged += 1
                if p { pass += 1 }
            }
            if let r = cell.rubricScore {
                rubricSum += r
                rubricCount += 1
            }
            inputTok += cell.inputTokens
            outputTok += cell.outputTokens
            if let cost = cell.estimatedCostUSD {
                costSum += cost
                hasCost = true
            }
            if cell.elapsed > 0 {
                elapsedSum += cell.elapsed
                elapsedCount += 1
            }
        }
        return EvalColumnStats(
            pass: pass,
            judged: judged,
            averageRubricScore: rubricCount > 0 ? Double(rubricSum) / Double(rubricCount) : nil,
            totalInputTokens: inputTok,
            totalOutputTokens: outputTok,
            totalCostUSD: hasCost ? costSum : nil,
            averageElapsed: elapsedCount > 0 ? elapsedSum / Double(elapsedCount) : 0
        )
    }

    /// 把当前结果打包为可持久化的 `EvalRunSnapshot`。
    func makeSnapshot(suiteID: UUID? = nil, suiteName: String? = nil, createdAt: Date = Date()) -> EvalRunSnapshot {
        let resolvedSuiteID = suiteID ?? lastSuiteID ?? UUID()
        let resolvedName = suiteName ?? (lastSuiteName.isEmpty ? "评测集" : lastSuiteName)
        let colSnaps = runColumns.map { col in
            EvalRunSnapshot.ColumnSnapshot(
                providerID: col.provider.id,
                providerName: col.provider.displayName,
                providerKind: col.provider.kind,
                model: col.provider.model,
                variantID: col.variant?.id,
                variantName: col.variant?.name
            )
        }
        var cellSnaps: [String: EvalRunSnapshot.CellSnapshot] = [:]
        for (key, cell) in cells {
            let status: EvalRunSnapshot.CellStatus
            switch cell.phase {
            case .done(let pass):
                if let pass {
                    status = pass ? .passed : .failedAssertion
                } else {
                    status = .unjudged
                }
            case .failed, .pending, .running:
                status = .error
            }
            cellSnaps[key] = EvalRunSnapshot.CellSnapshot(
                caseID: cell.caseID,
                providerID: cell.providerID,
                variantID: cell.variantID,
                status: status,
                output: cell.output,
                errorText: cell.errorText,
                elapsed: cell.elapsed,
                inputTokens: cell.inputTokens,
                outputTokens: cell.outputTokens,
                cachedInputTokens: cell.cachedInputTokens,
                estimatedCostUSD: cell.estimatedCostUSD,
                rubricScore: cell.rubricScore,
                rubricRationale: cell.rubricRationale,
                assertionDetails: cell.assertionDetails
            )
        }
        return EvalRunSnapshot(
            suiteID: resolvedSuiteID,
            suiteName: resolvedName,
            createdAt: createdAt,
            cases: runCases,
            columns: colSnaps,
            cells: cellSnaps
        )
    }

    // MARK: - 运行 / 取消

    /// 跑一个评测集:`cases` × (`providers` × 可选 `variants`) 有界并发执行。已在跑则忽略。
    func run(
        cases: [EvalCase],
        providers: [ProviderConfig],
        variants: [PromptVariant] = [],
        judgeProvider: ProviderConfig? = nil,
        maxConcurrency: Int = EvalRunner.defaultMaxConcurrency,
        suiteID: UUID? = nil,
        suiteName: String? = nil,
        onComplete: ((EvalRunSnapshot) -> Void)? = nil
    ) {
        guard !isRunning else { return }
        let validCases = cases.filter { !$0.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard !validCases.isEmpty, !providers.isEmpty else { return }

        let activeVariants = variants.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        let columns: [Column]
        if activeVariants.isEmpty {
            columns = providers.map { Column(provider: $0, variant: nil) }
        } else {
            columns = providers.flatMap { p in activeVariants.map { v in Column(provider: p, variant: v) } }
        }

        let effectiveJudge = judgeProvider ?? providers.first(where: { !$0.kind.isCLI })
        let concurrencyLimit = max(1, min(8, maxConcurrency))

        runCases = validCases
        runProviders = providers
        runVariants = activeVariants
        runColumns = columns
        lastSuiteID = suiteID
        lastSuiteName = suiteName ?? ""
        lastSnapshot = nil
        cells = [:]

        var workItems: [(evalCase: EvalCase, column: Column)] = []
        workItems.reserveCapacity(validCases.count * columns.count)
        for c in validCases {
            for col in columns {
                let key = Self.cellKey(caseID: c.id, providerID: col.provider.id, variantID: col.variant?.id)
                cells[key] = Cell(
                    caseID: c.id,
                    providerID: col.provider.id,
                    variantID: col.variant?.id,
                    variantName: col.variant?.name
                )
                workItems.append((c, col))
            }
        }
        totalCount = workItems.count
        completedCount = 0
        isRunning = true

        task = Task { @MainActor [weak self] in
            guard let self else { return }
            await self.executeBatch(
                workItems: workItems,
                judgeProvider: effectiveJudge,
                concurrencyLimit: concurrencyLimit
            )
            // 取消时把仍 pending 的格子标失败,避免界面停在「等待中」。
            if Task.isCancelled {
                for (key, var cell) in self.cells where cell.phase == .pending || cell.phase == .running {
                    cell.phase = .failed
                    cell.errorText = cell.errorText ?? "已取消"
                    self.cells[key] = cell
                }
            } else {
                let snapshot = self.makeSnapshot(suiteID: suiteID, suiteName: suiteName)
                self.lastSnapshot = snapshot
                onComplete?(snapshot)
            }
            self.isRunning = false
            self.task = nil
        }
    }

    /// 等待当前异步任务完成（供单元测试同步等待，无需 sleep 轮询）。
    func waitUntilFinished() async {
        await task?.value
    }

    func cancel() {
        task?.cancel()
        task = nil
        isRunning = false
    }

    /// 清空上次结果(切换评测集时)。
    func clear() {
        guard !isRunning else { return }
        cells = [:]
        runProviders = []
        runVariants = []
        runColumns = []
        runCases = []
        completedCount = 0
        totalCount = 0
        lastSnapshot = nil
    }

    // MARK: - 有界并发调度

    private func executeBatch(
        workItems: [(evalCase: EvalCase, column: Column)],
        judgeProvider: ProviderConfig?,
        concurrencyLimit: Int
    ) async {
        await withTaskGroup(of: Void.self) { group in
            var nextIdx = 0
            let initial = min(concurrencyLimit, workItems.count)

            while nextIdx < initial, !Task.isCancelled {
                let item = workItems[nextIdx]
                nextIdx += 1
                group.addTask {
                    await self.runCell(
                        evalCase: item.evalCase,
                        provider: item.column.provider,
                        variant: item.column.variant,
                        judgeProvider: judgeProvider
                    )
                    await MainActor.run {
                        self.completedCount += 1
                    }
                }
            }

            while await group.next() != nil {
                if Task.isCancelled {
                    group.cancelAll()
                    break
                }
                if nextIdx < workItems.count {
                    let item = workItems[nextIdx]
                    nextIdx += 1
                    group.addTask {
                        await self.runCell(
                            evalCase: item.evalCase,
                            provider: item.column.provider,
                            variant: item.column.variant,
                            judgeProvider: judgeProvider
                        )
                        await MainActor.run {
                            self.completedCount += 1
                        }
                    }
                }
            }
        }
    }

    // MARK: - 单格执行与多断言评估

    private func runCell(
        evalCase: EvalCase,
        provider: ProviderConfig,
        variant: PromptVariant?,
        judgeProvider: ProviderConfig?
    ) async {
        let key = Self.cellKey(caseID: evalCase.id, providerID: provider.id, variantID: variant?.id)
        guard var cell = cells[key] else { return }
        cell.phase = .running
        cells[key] = cell

        let start = Date()
        var collected = ""
        var inputTok = 0
        var outputTok = 0
        var cachedTok = 0
        var failure: String?

        let finalPrompt = variant?.renderPrompt(casePrompt: evalCase.prompt) ?? evalCase.prompt
        let variantSystem = variant?.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let systemPrompt = (variantSystem?.isEmpty == false) ? variantSystem : nil

        do {
            if let cellExecutor {
                let res = try await cellExecutor(finalPrompt, systemPrompt, provider)
                collected = res.text
                inputTok = res.inputTokens
                outputTok = res.outputTokens
                cachedTok = res.cachedInputTokens
            } else {
                let apiKey = provider.kind.needsAPIKey ? (try KeychainStore.load(id: provider.id)) : ""
                let client = ProviderRegistry.client(for: provider.kind)
                let options = ChatOptions(
                    systemPrompt: systemPrompt,
                    temperature: provider.temperature,
                    maxTokens: provider.maxTokens
                )
                for try await chunk in client.stream(prompt: finalPrompt, options: options, config: provider, apiKey: apiKey) {
                    if Task.isCancelled { break }
                    switch chunk {
                    case .text(let t):
                        collected += t
                    case .usage(let input, let output, let cached):
                        inputTok += input
                        outputTok += output
                        cachedTok += cached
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
            }
            if Task.isCancelled {
                failure = "已取消"
            }
        } catch is CancellationError {
            failure = "已取消"
        } catch {
            failure = error.localizedDescription
        }

        // 执行全部断言（确定性断言 + 可选 LLM-as-a-Judge 语义评分）
        var assertionDetails: [EvalAssertionOutcome] = []
        var rubricScore: Int? = nil
        var rubricRationale: String? = nil
        var overallPass: Bool? = nil

        if failure == nil {
            let assertions = evalCase.effectiveAssertions
            if !assertions.isEmpty {
                for assertion in assertions {
                    if assertion.kind == .llmJudge {
                        let outcome = await evaluateLLMJudgeAssertion(
                            assertion: assertion,
                            question: evalCase.prompt,
                            output: collected,
                            judgeProvider: judgeProvider
                        )
                        assertionDetails.append(outcome)
                        if let sc = outcome.score {
                            rubricScore = sc
                            rubricRationale = outcome.detail
                        }
                    } else {
                        assertionDetails.append(Self.evaluateDeterministicAssertion(assertion, output: collected))
                    }
                }
                overallPass = assertionDetails.allSatisfy(\.passed)
            }
        }

        // 回写结果格子(过程中可能被 clear / 新一轮覆盖,定位不到就放弃)。
        guard var finalCell = cells[key] else { return }
        finalCell.output = collected
        finalCell.elapsed = Date().timeIntervalSince(start)
        finalCell.inputTokens = inputTok
        finalCell.outputTokens = outputTok
        finalCell.cachedInputTokens = cachedTok
        if inputTok > 0 || outputTok > 0 {
            finalCell.estimatedCostUSD = ProviderModelCatalog.estimatedCost(
                model: provider.model,
                providerKind: provider.kind,
                input: inputTok,
                output: outputTok
            )
        }
        finalCell.rubricScore = rubricScore
        finalCell.rubricRationale = rubricRationale
        finalCell.assertionDetails = assertionDetails

        if let failure {
            finalCell.phase = .failed
            finalCell.errorText = failure
        } else {
            finalCell.phase = .done(pass: overallPass)
        }
        cells[key] = finalCell
    }

    // MARK: - 断言评估器（纯静态可测 + LLM-as-a-Judge）

    /// 简易合否(向后兼容):`expected` 关键词(忽略大小写、忽略首尾空白)是否出现在 `output` 里。
    /// 空 `expected` 返回 nil(不判定)。
    nonisolated static func judge(expected: String, output: String) -> Bool? {
        let key = expected.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }
        return output.range(of: key, options: [.caseInsensitive]) != nil
    }

    /// 拆分多关键词规则（兼容中英文逗号、分号、换行）。
    nonisolated static func splitKeywords(_ raw: String) -> [String] {
        let separators = CharacterSet(charactersIn: ",，;；\n")
        return raw.components(separatedBy: separators)
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    /// 执行单条确定性断言（关键词包含 / AND / OR / 正则 / JSON Schema）。
    nonisolated static func evaluateDeterministicAssertion(
        _ assertion: EvalAssertion,
        output: String
    ) -> EvalAssertionOutcome {
        let rule = assertion.value.trimmingCharacters(in: .whitespacesAndNewlines)
        switch assertion.kind {
        case .keywordContains:
            let hit = output.range(of: rule, options: [.caseInsensitive]) != nil
            return EvalAssertionOutcome(
                kind: .keywordContains,
                passed: hit,
                detail: hit ? "命中关键词「\(rule)」" : "未命中关键词「\(rule)」"
            )

        case .keywordsAll:
            let terms = splitKeywords(rule)
            guard !terms.isEmpty else {
                return EvalAssertionOutcome(kind: .keywordsAll, passed: true, detail: "空规则，跳过")
            }
            let missing = terms.filter { output.range(of: $0, options: [.caseInsensitive]) == nil }
            let hitCount = terms.count - missing.count
            let passed = missing.isEmpty
            let detail = passed
                ? "全部命中 \(hitCount)/\(terms.count) 个关键词"
                : "命中 \(hitCount)/\(terms.count)，缺失：\(missing.joined(separator: "、"))"
            return EvalAssertionOutcome(kind: .keywordsAll, passed: passed, detail: detail)

        case .keywordsAny:
            let terms = splitKeywords(rule)
            guard !terms.isEmpty else {
                return EvalAssertionOutcome(kind: .keywordsAny, passed: true, detail: "空规则，跳过")
            }
            let matched = terms.first(where: { output.range(of: $0, options: [.caseInsensitive]) != nil })
            let passed = matched != nil
            let detail = matched.map { "命中关键词「\($0)」" } ?? "均未命中 \(terms.count) 个候选关键词"
            return EvalAssertionOutcome(kind: .keywordsAny, passed: passed, detail: detail)

        case .regex:
            do {
                let regex = try NSRegularExpression(pattern: rule, options: [])
                let range = NSRange(output.startIndex..<output.endIndex, in: output)
                let matched = regex.firstMatch(in: output, options: [], range: range) != nil
                return EvalAssertionOutcome(
                    kind: .regex,
                    passed: matched,
                    detail: matched ? "正则匹配成功" : "正则未匹配"
                )
            } catch {
                return EvalAssertionOutcome(
                    kind: .regex,
                    passed: false,
                    detail: "正则表达式无效：\(error.localizedDescription)"
                )
            }

        case .jsonSchema:
            let validation = StructuredOutput.validate(responseText: output, schema: rule)
            return EvalAssertionOutcome(
                kind: .jsonSchema,
                passed: validation.isValid,
                detail: validation.isValid
                    ? "JSON Schema 校验通过（\(validation.topLevelKeys.count) 个字段）"
                    : (validation.error ?? "JSON Schema 校验失败")
            )

        case .llmJudge:
            return EvalAssertionOutcome(
                kind: .llmJudge,
                passed: false,
                detail: "需要调用 LLM-as-a-Judge 异步评估"
            )
        }
    }

    /// 构造 LLM-as-a-Judge 1–10 分语义 Rubric 评分提示词。
    nonisolated static func buildRubricJudgePrompt(
        question: String,
        output: String,
        rubric: String
    ) -> String {
        """
        你是严格客观的语义评测裁判（LLM-as-a-Judge）。请根据「评分标准（Rubric）」给模型回答打 1–10 分整数分：
        - 1–3 分：严重偏题、事实错误或完全未满足 Rubric；
        - 4–6 分：部分满足，存在明显遗漏或瑕疵；
        - 7–8 分：整体准确完整，满足核心 Rubric 要求；
        - 9–10 分：极其精准、结构清晰且超出预期。

        【题目】
        \(PromptBuilders.shorten(question, max: 1200))

        【评分标准（Rubric）】
        \(PromptBuilders.shorten(rubric, max: 800))

        【待评回答】
        \(PromptBuilders.shorten(output.isEmpty ? "(空响应)" : output, max: 2400))

        **只输出一个 JSON 对象**，不要任何解释或代码围栏，格式严格如下：
        {"score":8,"rationale":"一句话中文评分依据"}
        """
    }

    /// 解析 LLM-as-a-Judge 输出的 JSON（失败时容错降级用 `CostRouter.parseScore` 抽取 1–10 分）。
    nonisolated static func parseRubricJudgeResponse(_ text: String) -> (score: Int, rationale: String)? {
        if let jsonString = PromptBuilders.extractJSONObject(from: text),
           let data = jsonString.data(using: .utf8) {
            struct DTO: Decodable { let score: Int?; let rationale: String? }
            if let dto = try? JSONDecoder().decode(DTO.self, from: data), let raw = dto.score {
                let clamped = max(1, min(10, raw))
                let rationale = (dto.rationale ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                return (clamped, rationale.isEmpty ? "AI 评分 \(clamped)/10" : rationale)
            }
        }
        if let fallback = CostRouter.parseScore(from: text) {
            return (fallback, "AI 评分 \(fallback)/10")
        }
        return nil
    }

    /// 异步调用 LLM-as-a-Judge 给单格输出打 1–10 分。
    private func evaluateLLMJudgeAssertion(
        assertion: EvalAssertion,
        question: String,
        output: String,
        judgeProvider: ProviderConfig?
    ) async -> EvalAssertionOutcome {
        guard let judge = judgeProvider, !judge.kind.isCLI else {
            return EvalAssertionOutcome(
                kind: .llmJudge,
                passed: false,
                score: nil,
                detail: "未配置可用的非 CLI 裁判模型"
            )
        }

        do {
            let score: Int
            let rationale: String
            if let judgeExecutor {
                let res = try await judgeExecutor(question, output, assertion.value, judge)
                score = max(1, min(10, res.score))
                rationale = res.rationale
            } else {
                let judgePrompt = Self.buildRubricJudgePrompt(
                    question: question,
                    output: output,
                    rubric: assertion.value
                )
                let apiKey = judge.kind.needsAPIKey ? ((try? KeychainStore.load(id: judge.id)) ?? "") : ""
                let client = ProviderRegistry.client(for: judge.kind)
                var opts = ChatOptions()
                opts.temperature = 0.0
                opts.maxTokens = 160
                var collected = ""
                for try await chunk in client.stream(prompt: judgePrompt, options: opts, config: judge, apiKey: apiKey) {
                    if Task.isCancelled { break }
                    switch chunk {
                    case .text(let t): collected += t
                    case .usage(let i, let o, let cached):
                        UsageStore.shared.record(
                            providerKind: judge.kind,
                            model: judge.model,
                            inputTokens: i,
                            outputTokens: o,
                            cachedTokens: cached
                        )
                    default: break
                    }
                }
                guard let parsed = Self.parseRubricJudgeResponse(collected) else {
                    return EvalAssertionOutcome(
                        kind: .llmJudge,
                        passed: false,
                        score: nil,
                        detail: "裁判输出无法解析为 1–10 分"
                    )
                }
                score = parsed.score
                rationale = parsed.rationale
            }

            let passed = score >= assertion.minScore
            let detail = "\(score)/10（门槛 \(assertion.minScore)）· \(rationale)"
            return EvalAssertionOutcome(kind: .llmJudge, passed: passed, score: score, detail: detail)
        } catch {
            return EvalAssertionOutcome(
                kind: .llmJudge,
                passed: false,
                score: nil,
                detail: "裁判调用失败：\(error.localizedDescription)"
            )
        }
    }
}
