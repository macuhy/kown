import Foundation
import Observation

/// 摘录篮中的一条片段(可来自不同模型的回答段落或代码块)。
struct ClippedSnippet: Identifiable, Codable, Hashable, Sendable {
    let id: String
    let turnID: UUID
    let providerID: String
    let modelName: String
    let text: String
    let isCodeBlock: Bool
    let createdAt: Date

    init(id: String,
         turnID: UUID,
         providerID: String,
         modelName: String,
         text: String,
         isCodeBlock: Bool,
         createdAt: Date = Date()) {
        self.id = id
        self.turnID = turnID
        self.providerID = providerID
        self.modelName = modelName
        self.text = text
        self.isCodeBlock = isCodeBlock
        self.createdAt = createdAt
    }
}

/// 摘录拼装 AI 润色终稿记录(独立按 turnID 持久化,零侵入 Conversation 模型)。
struct StitchedDraftResult: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    let turnID: UUID
    let clipCount: Int
    let text: String
    let rationale: String
    let providerLabel: String
    let createdAt: Date

    init(id: UUID = UUID(),
         turnID: UUID,
         clipCount: Int,
         text: String,
         rationale: String = "",
         providerLabel: String,
         createdAt: Date = Date()) {
        self.id = id
        self.turnID = turnID
        self.clipCount = clipCount
        self.text = text
        self.rationale = rationale
        self.providerLabel = providerLabel
        self.createdAt = createdAt
    }
}

/// 红队压测 / 事实核查一键修补终稿结果(独立按 turnID + source 持久化,零侵入 Conversation 模型)。
struct QualityPatchResult: Identifiable, Codable, Hashable, Sendable {
    enum SourceKind: String, Codable, Hashable, Sendable {
        case redTeam
        case factCheck

        var title: String {
            switch self {
            case .redTeam:   return "红队压测修补终稿"
            case .factCheck: return "事实核查修补终稿"
            }
        }
    }

    let id: UUID
    let turnID: UUID
    let source: SourceKind
    let originalAnswer: String
    let revisedAnswer: String
    let changeSummary: String
    let addressedCount: Int
    let providerLabel: String
    let createdAt: Date

    init(id: UUID = UUID(),
         turnID: UUID,
         source: SourceKind,
         originalAnswer: String,
         revisedAnswer: String,
         changeSummary: String = "",
         addressedCount: Int,
         providerLabel: String,
         createdAt: Date = Date()) {
        self.id = id
        self.turnID = turnID
        self.source = source
        self.originalAnswer = originalAnswer
        self.revisedAnswer = revisedAnswer
        self.changeSummary = changeSummary
        self.addressedCount = addressedCount
        self.providerLabel = providerLabel
        self.createdAt = createdAt
    }
}

/// 独立状态与 JSON 持久化仓库:按 `turnID` 关联多层 MoA 交叉审稿结果、摘录篮、AI 拼装终稿、
/// 以及红队/事实核查修补终稿,完全不修改 `Conversation` / `Turn` / `AppViewModel` 既有存储属性。
@Observable
@MainActor
final class MoAAndStitchStore {
    static let shared = MoAAndStitchStore()

    // MARK: - MoA 交叉审稿状态
    var moaResultsByTurn: [UUID: RelayService.MoACrossReviewResult] = [:]
    var runningMoATurns: Set<UUID> = []
    var moaErrors: [UUID: String] = [:]

    // MARK: - 摘录篮 & 拼装终稿状态
    var clipsByTurn: [UUID: [ClippedSnippet]] = [:]
    var stitchedResultsByTurn: [UUID: StitchedDraftResult] = [:]
    var stitchingTurns: Set<UUID> = []
    var stitchErrors: [UUID: String] = [:]

    // MARK: - 红队/事实核查一键修补终稿状态
    var qualityPatchesByKey: [String: QualityPatchResult] = [:]
    var patchingKeys: Set<String> = []
    var patchErrorsByKey: [String: String] = [:]

    // MARK: - 对话树分支合并状态
    var mergingBranches: Bool = false
    var branchMergeError: String? = nil

    /// 非观察弱引用桥接,用于在不改动 `MainContentView.swift` 的前提下让 `RedTeamCard` / `FactCheckCard`
    /// 直接触发 `AppViewModel` 的一键修订动作(不参与 SwiftUI 观察跟踪,绝不触发视图更新期间改状态告警)。
    @ObservationIgnored private weak var boundViewModel: AppViewModel?
    @ObservationIgnored private var lastObservedTurnID: UUID?

    private struct DiskSnapshot: Codable {
        var moaResults: [String: RelayService.MoACrossReviewResult]
        var clips: [String: [ClippedSnippet]]
        var stitchedDrafts: [String: StitchedDraftResult]
        var qualityPatches: [String: QualityPatchResult]
    }

    private var storageURL: URL {
        let dir = Platform.localDataDir.appendingPathComponent("moa_stitch", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: dir, withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700 as NSNumber]
        )
        return dir.appendingPathComponent("store.json")
    }

    private init() {
        loadFromDisk()
    }

    /// 记录当前活跃的 `AppViewModel` 与最近渲染的 turnID(零观察副作用)。
    func bind(viewModel: AppViewModel, observedTurnID: UUID? = nil) {
        boundViewModel = viewModel
        if let observedTurnID {
            lastObservedTurnID = observedTurnID
        }
    }

    static func patchKey(turnID: UUID, source: QualityPatchResult.SourceKind) -> String {
        "\(turnID.uuidString):\(source.rawValue)"
    }

    /// 根据 `RedTeamResult` 反查所属 Turn ID(供无显式 turnID 的 `RedTeamCard` 使用)。
    func resolveTurnID(forRedTeam result: RedTeamResult, explicitTurnID: UUID?) -> UUID? {
        if let explicitTurnID { return explicitTurnID }
        if let vm = boundViewModel {
            if let turn = vm.selectedConversation?.turns.first(where: { $0.redTeamResult == result }) {
                return turn.id
            }
            for conv in vm.conversations {
                if let turn = conv.turns.first(where: { $0.redTeamResult == result }) {
                    return turn.id
                }
            }
        }
        return lastObservedTurnID
    }

    /// 根据 `FactCheckResult` 反查所属 Turn ID(供无显式 turnID 的 `FactCheckCard` 使用)。
    func resolveTurnID(forFactCheck result: FactCheckResult, explicitTurnID: UUID?) -> UUID? {
        if let explicitTurnID { return explicitTurnID }
        if let vm = boundViewModel {
            if let turn = vm.selectedConversation?.turns.first(where: { $0.factCheck == result }) {
                return turn.id
            }
            for conv in vm.conversations {
                if let turn = conv.turns.first(where: { $0.factCheck == result }) {
                    return turn.id
                }
            }
        }
        return lastObservedTurnID
    }

    func triggerRedTeamPatch(result: RedTeamResult, explicitTurnID: UUID?) {
        guard let vm = boundViewModel,
              let turnID = resolveTurnID(forRedTeam: result, explicitTurnID: explicitTurnID) else {
            return
        }
        vm.patchTurnFromRedTeam(turnID: turnID)
    }

    func triggerFactCheckPatch(result: FactCheckResult, explicitTurnID: UUID?) {
        guard let vm = boundViewModel,
              let turnID = resolveTurnID(forFactCheck: result, explicitTurnID: explicitTurnID) else {
            return
        }
        vm.patchTurnFromFactCheck(turnID: turnID)
    }

    func persist() {
        let snap = DiskSnapshot(
            moaResults: Dictionary(uniqueKeysWithValues: moaResultsByTurn.map { ($0.key.uuidString, $0.value) }),
            clips: Dictionary(uniqueKeysWithValues: clipsByTurn.map { ($0.key.uuidString, $0.value) }),
            stitchedDrafts: Dictionary(uniqueKeysWithValues: stitchedResultsByTurn.map { ($0.key.uuidString, $0.value) }),
            qualityPatches: qualityPatchesByKey
        )
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(snap) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }

    private func loadFromDisk() {
        guard let data = try? Data(contentsOf: storageURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let snap = try? decoder.decode(DiskSnapshot.self, from: data) else { return }

        var moa: [UUID: RelayService.MoACrossReviewResult] = [:]
        for (k, v) in snap.moaResults { if let id = UUID(uuidString: k) { moa[id] = v } }
        self.moaResultsByTurn = moa

        var clips: [UUID: [ClippedSnippet]] = [:]
        for (k, v) in snap.clips { if let id = UUID(uuidString: k) { clips[id] = v } }
        self.clipsByTurn = clips

        var stitched: [UUID: StitchedDraftResult] = [:]
        for (k, v) in snap.stitchedDrafts { if let id = UUID(uuidString: k) { stitched[id] = v } }
        self.stitchedResultsByTurn = stitched

        self.qualityPatchesByKey = snap.qualityPatches
    }
}

// MARK: - AppViewModel 扩展:MoA 交叉审稿 / 摘录拼装 / 分歧定向追问 / 分支合并

extension AppViewModel {

    /// 将定向追问提示词预填入主输入框并请求聚焦(供「分歧雷达」卡片「就此分歧定向追问」调用)。
    func prefillFollowUpPrompt(_ text: String) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        prompt = trimmed
        focusInputRequest &+= 1
    }

    // MARK: - Council 多层 MoA 匿名交叉审稿

    func isRunningMoACrossReview(turnID: UUID) -> Bool {
        MoAAndStitchStore.shared.runningMoATurns.contains(turnID)
    }

    func moaCrossReviewResult(for turnID: UUID) -> RelayService.MoACrossReviewResult? {
        MoAAndStitchStore.shared.moaResultsByTurn[turnID]
    }

    func moaCrossReviewError(for turnID: UUID) -> String? {
        MoAAndStitchStore.shared.moaErrors[turnID]
    }

    /// 对 Council 轮次的一组多模型回答执行 Layer 2 匿名交叉审稿与 Layer 3 聚合精炼。
    func runCouncilCrossReviewMoA(turnID: UUID) {
        let store = MoAAndStitchStore.shared
        store.bind(viewModel: self, observedTurnID: turnID)
        guard !store.runningMoATurns.contains(turnID) else { return }
        guard let conv = conversations.first(where: { $0.id == selectedConversationID }),
              let turn = conv.turns.first(where: { $0.id == turnID }) else { return }

        var drafts: [RelayService.AnonymousDraft] = []
        for key in turn.panelOrder {
            let text = (turn.responses[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let cfg = turn.providerSnapshot[key]
            drafts.append(RelayService.AnonymousDraft(
                providerID: key,
                displayName: cfg?.displayName ?? "模型",
                model: cfg?.model ?? "",
                text: text,
                providerKind: cfg?.kind
            ))
        }
        guard drafts.count >= 2 else {
            store.moaErrors[turnID] = "至少需要两家有效模型回答才能启动匿名交叉审稿(MoA)。"
            return
        }

        let apiPool = providers.filter { $0.enabled && !$0.kind.isCLI }
        guard !apiPool.isEmpty else {
            store.moaErrors[turnID] = "没有可用的 API provider(CLI 不支持)。请先在设置中启用至少一个 API 模型。"
            return
        }

        let question = turn.prompt
        let providersSnapshot = providers
        let agg = chairProvider ?? apiPool.first

        store.runningMoATurns.insert(turnID)
        store.moaErrors[turnID] = nil

        Task { @MainActor [weak self] in
            guard let self else { return }
            defer { store.runningMoATurns.remove(turnID) }
            guard let result = await RelayService.runCrossReviewMoA(
                question: question,
                drafts: drafts,
                providers: providersSnapshot,
                aggregator: agg
            ) else {
                store.moaErrors[turnID] = "交叉审稿精炼未能产出有效结果,请检查模型 Key 或稍后重试。"
                return
            }
            _ = self
            store.moaResultsByTurn[turnID] = result
            store.persist()
        }
    }

    // MARK: - 摘录拼装终稿 (Clip & Stitch)

    func clips(for turnID: UUID) -> [ClippedSnippet] {
        MoAAndStitchStore.shared.clipsByTurn[turnID] ?? []
    }

    func isClipped(segmentID: String, in turnID: UUID) -> Bool {
        clips(for: turnID).contains { $0.id == segmentID }
    }

    func toggleClip(segment: AnswerDiffEngine.AnnotatedSegment, in turnID: UUID) {
        let store = MoAAndStitchStore.shared
        var list = store.clipsByTurn[turnID] ?? []
        if let idx = list.firstIndex(where: { $0.id == segment.id }) {
            list.remove(at: idx)
        } else {
            list.append(ClippedSnippet(
                id: segment.id,
                turnID: turnID,
                providerID: segment.providerID,
                modelName: segment.modelName,
                text: segment.text,
                isCodeBlock: segment.isCodeBlock
            ))
        }
        store.clipsByTurn[turnID] = list
        store.persist()
    }

    func moveClip(in turnID: UUID, from index: Int, offset: Int) {
        let store = MoAAndStitchStore.shared
        var list = store.clipsByTurn[turnID] ?? []
        let target = index + offset
        guard list.indices.contains(index), list.indices.contains(target) else { return }
        let item = list.remove(at: index)
        list.insert(item, at: target)
        store.clipsByTurn[turnID] = list
        store.persist()
    }

    func removeClip(id: String, in turnID: UUID) {
        let store = MoAAndStitchStore.shared
        var list = store.clipsByTurn[turnID] ?? []
        list.removeAll { $0.id == id }
        store.clipsByTurn[turnID] = list
        store.persist()
    }

    func clearClips(for turnID: UUID) {
        let store = MoAAndStitchStore.shared
        store.clipsByTurn[turnID] = []
        store.persist()
    }

    /// 直接把摘录篮中的片段按当前顺序拼接成一份干净的 Markdown 文本(无 LLM 成本)。
    func directStitchedMarkdown(for turnID: UUID) -> String {
        let items = clips(for: turnID)
        return items.map(\.text).joined(separator: "\n\n")
    }

    func isStitchingClips(turnID: UUID) -> Bool {
        MoAAndStitchStore.shared.stitchingTurns.contains(turnID)
    }

    func stitchedDraft(for turnID: UUID) -> StitchedDraftResult? {
        MoAAndStitchStore.shared.stitchedResultsByTurn[turnID]
    }

    func stitchError(for turnID: UUID) -> String? {
        MoAAndStitchStore.shared.stitchErrors[turnID]
    }

    /// 调用 `SynthesisService` 在锁定用户摘录核心内容与代码的前提下润色成顺滑终稿。
    func stitchClipsWithAI(turnID: UUID) {
        let store = MoAAndStitchStore.shared
        guard !store.stitchingTurns.contains(turnID) else { return }
        let items = clips(for: turnID)
        guard !items.isEmpty else {
            store.stitchErrors[turnID] = "请先从模型回答中勾选至少 1 条摘录片段。"
            return
        }
        guard let cfg = chairProvider ?? providers.first(where: { $0.enabled && !$0.kind.isCLI }), !cfg.kind.isCLI else {
            store.stitchErrors[turnID] = "没有可用的 API provider(CLI 不支持)。请先启用一个 API 模型。"
            return
        }

        let originalQuestion = selectedConversation?.turns.first(where: { $0.id == turnID })?.prompt ?? "整合所选摘录内容"
        let lockedPrompt = """
        【摘录拼装润色 · 严格锁定核心内容】
        原问题：\(originalQuestion)

        任务要求：下方是用户手动从不同模型回答中精选并排序的摘录片段。
        你必须**严格保留所有摘录片段中的核心论点、具体数值与完整代码块**（禁止删减或改写代码块逻辑），
        仅负责理顺段落衔接、统一术语与层级标题、去除重复表述，润色成一份顺滑可读的终稿。
        """

        var namedInputs = items.enumerated().map { idx, clip in
            ConsensusAnalyzer.NamedAnswer(
                name: "摘录 #\(idx + 1) · \(clip.modelName)",
                text: clip.text
            )
        }
        // `SynthesisService.synthesize` 要求 >= 2 项输入;单条摘录时补一条排版约束项。
        if namedInputs.count == 1 {
            namedInputs.append(ConsensusAnalyzer.NamedAnswer(
                name: "润色与锁定约束",
                text: "仅有一条核心摘录。请完整保留其核心事实、结论与代码，仅做排版清晰度与表达流畅度润色。"
            ))
        }

        store.stitchingTurns.insert(turnID)
        store.stitchErrors[turnID] = nil
        let clipCount = items.count

        Task { @MainActor in
            defer { store.stitchingTurns.remove(turnID) }
            guard let synthesized = await SynthesisService.synthesize(
                question: lockedPrompt,
                answers: namedInputs,
                consensus: nil,
                provider: cfg
            ) else {
                store.stitchErrors[turnID] = "AI 润色拼装失败(\(cfg.displayName)),可先使用「直接拼接复制」。"
                return
            }
            store.stitchedResultsByTurn[turnID] = StitchedDraftResult(
                turnID: turnID,
                clipCount: clipCount,
                text: synthesized.text,
                rationale: synthesized.rationale,
                providerLabel: "\(cfg.displayName) · \(cfg.model)"
            )
            store.persist()
        }
    }

    // MARK: - 对话树双分支合并收敛 (Merge)

    /// 将两条探索分支的核心结论汇入一条新综合会话(或追加为目标分支的一轮综合结论)。
    /// 返回目标会话 ID(供调用方自动跳转选中)。
    @discardableResult
    func mergeBranches(
        branchAID: UUID,
        branchBID: UUID,
        appendToBranchAID: Bool = false,
        useAI: Bool = true
    ) async -> UUID? {
        let store = MoAAndStitchStore.shared
        guard !store.mergingBranches else { return nil }
        guard let branchA = conversations.first(where: { $0.id == branchAID }),
              let branchB = conversations.first(where: { $0.id == branchBID }) else {
            store.branchMergeError = "未能找到选中的分支会话。"
            return nil
        }

        let diff = BranchComparisonEngine.compare(
            branchA: branchA,
            branchB: branchB,
            allConversations: conversations
        )
        store.mergingBranches = true
        store.branchMergeError = nil
        defer { store.mergingBranches = false }

        let apiProvider = chairProvider ?? providers.first(where: { $0.enabled && !$0.kind.isCLI })
        var mergedText = BranchComparisonEngine.buildStructuredFallbackSummary(diff: diff)
        var usedProvider = apiProvider ?? ProviderConfig(
            displayName: "分支合并引擎",
            kind: .openAICompatible,
            model: "local-merge",
            enabled: false
        )

        if useAI, let cfg = apiProvider, !cfg.kind.isCLI {
            let mergePrompt = BranchComparisonEngine.buildMergePrompt(diff: diff)
            let namedAnswers: [ConsensusAnalyzer.NamedAnswer] = [
                .init(name: "分支 A · \(branchA.title)", text: diff.finalConclusionA.isEmpty ? "(分支 A 暂无结论)" : diff.finalConclusionA),
                .init(name: "分支 B · \(branchB.title)", text: diff.finalConclusionB.isEmpty ? "(分支 B 暂无结论)" : diff.finalConclusionB)
            ]
            if let synthesized = await SynthesisService.synthesize(
                question: mergePrompt,
                answers: namedAnswers,
                consensus: nil,
                provider: cfg
            ) {
                var full = synthesized.text
                if !synthesized.rationale.isEmpty {
                    full = "> **合并策略**：\(synthesized.rationale)\n\n" + full
                }
                mergedText = full
                usedProvider = cfg
            }
        }

        let promptSummary = "合并分支结论：《\(branchA.title)》+《\(branchB.title)》"
        let providerKey = usedProvider.id.uuidString
        let mergedTurn = Turn(
            prompt: promptSummary,
            systemPrompt: "",
            responses: [providerKey: mergedText],
            chairProviderID: nil,
            chairSummary: nil,
            providerSnapshot: [providerKey: usedProvider],
            panelOrder: [providerKey]
        )

        if appendToBranchAID, let idx = conversations.firstIndex(where: { $0.id == branchA.id }) {
            conversations[idx].turns.append(mergedTurn)
            conversations[idx].updatedAt = Date()
            ConversationStore.save(conversations[idx])
            selectConversation(branchA.id)
            return branchA.id
        }

        let prefixTurns = Array(branchA.turns.prefix(diff.sharedTurnCount))
        let newConv = Conversation(
            title: "合并 · \(String(branchA.title.prefix(16))) × \(String(branchB.title.prefix(16)))",
            mode: .direct,
            turns: prefixTurns + [mergedTurn],
            activeProviderIDs: branchA.activeProviderIDs,
            activeModelChoices: branchA.activeModelChoices,
            workspaceBookmark: branchA.workspaceBookmark,
            workspaceDisplayPath: branchA.workspaceDisplayPath,
            systemPrompt: branchA.systemPrompt,
            parentConversationID: diff.commonAncestorID ?? branchA.id,
            forkedFromTurnID: prefixTurns.last?.id
        )
        conversations.insert(newConv, at: 0)
        ConversationStore.save(newConv)
        selectConversation(newConv.id)
        return newConv.id
    }
}
