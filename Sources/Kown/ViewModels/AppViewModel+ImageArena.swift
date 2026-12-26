import Foundation
import Observation

/// 单张生图盲测工坊卡片的独立进度与状态。
enum ImageArenaCardStatus: Equatable, Sendable {
    case queued
    case generating(startedAt: Date)
    case succeeded(images: [TurnImage], elapsedSeconds: Double)
    case failed(String)

    var isFinished: Bool {
        switch self {
        case .succeeded, .failed: return true
        case .queued, .generating: return false
        }
    }

    var images: [TurnImage] {
        if case .succeeded(let imgs, _) = self { return imgs }
        return []
    }

    var errorMessage: String? {
        if case .failed(let msg) = self { return msg }
        return nil
    }
}

/// 盲测匿名槽位（画作 A / B / C …）。
struct ImageArenaBlindSlot: Identifiable, Equatable, Hashable, Sendable {
    let index: Int
    let providerID: String

    var id: String { providerID }

    /// 字母标签：A, B, C, …
    var letter: String {
        let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ")
        if index >= 0 && index < alphabet.count {
            return String(alphabet[index])
        }
        return "\(index + 1)"
    }

    var anonymousTitle: String { "画作 \(letter)" }
}

/// 盲测遮罩投票状态机（纯值类型，可直接单测）。
/// 隐藏厂商品牌与模型名为「画作 A/B/C」，用户投票选优后立即揭晓并产出 (winner, losers) 供写入偏好画像。
struct ImageArenaBlindSession: Equatable, Sendable {
    private(set) var slots: [ImageArenaBlindSlot]
    private(set) var isRevealed: Bool
    private(set) var winnerProviderID: String?

    init(providerIDs: [String], shuffle: Bool = true) {
        let ordered = shuffle ? providerIDs.shuffled() : providerIDs
        self.slots = ordered.enumerated().map { idx, pid in
            ImageArenaBlindSlot(index: idx, providerID: pid)
        }
        self.isRevealed = false
        self.winnerProviderID = nil
    }

    /// 根据 providerID 查匿名标签。
    func slot(for providerID: String) -> ImageArenaBlindSlot? {
        slots.first { $0.providerID == providerID }
    }

    /// 投票选出最优画作；自动揭晓所有厂商身份，并返回 (胜出 providerID, 其余败者 providerID 列表)。
    /// 若已投过票或槽位越界，返回 nil（幂等防重复计票）。
    @discardableResult
    mutating func vote(slotIndex: Int) -> (winnerProviderID: String, loserProviderIDs: [String])? {
        guard winnerProviderID == nil,
              slotIndex >= 0, slotIndex < slots.count else { return nil }
        let winner = slots[slotIndex].providerID
        let losers = slots.map(\.providerID).filter { $0 != winner }
        winnerProviderID = winner
        isRevealed = true
        return (winner, losers)
    }

    /// 通过 providerID 投票（UI 卡片便捷入口）。
    @discardableResult
    mutating func vote(providerID: String) -> (winnerProviderID: String, loserProviderIDs: [String])? {
        guard let idx = slots.firstIndex(where: { $0.providerID == providerID }) else { return nil }
        return vote(slotIndex: idx)
    }

    /// 不计票直接揭晓全部画作归属。
    mutating func revealWithoutVoting() {
        isRevealed = true
    }

    /// 重新进入盲测遮罩（仅在尚未投票时允许）。
    mutating func resetBlindMask(reshuffle: Bool = false) {
        winnerProviderID = nil
        isRevealed = false
        if reshuffle {
            let ids = slots.map(\.providerID).shuffled()
            slots = ids.enumerated().map { ImageArenaBlindSlot(index: $0, providerID: $1) }
        }
    }
}

/// 画廊盲测工坊（Image Arena）协调器。
/// 独立持有并发出图进度、生图模型阵容、画幅比例、参考图（以此图继续微调）与盲测投票会话，
/// 避免改动 `AppViewModel.swift` 既有存储属性，保持 100% 零冲突扩展。
@Observable
@MainActor
final class ImageArenaCoordinator {
    static let shared = ImageArenaCoordinator()

    var aspectRatio: ImageAspectRatio = .square
    var blindModeEnabled: Bool = true
    /// 用户显式勾选参与盲测的 provider ID；为空时自动采用启发式筛选出的生图模型阵容。
    var selectedProviderIDs: Set<UUID> = []
    /// 图生图 / 以此图继续微调的参考图。
    var referenceImage: ImageReferenceInput?
    var referenceSourceLabel: String?

    /// 当前 / 最近一次盲测批次的状态。
    private(set) var isRunning = false
    private(set) var activePrompt: String = ""
    private(set) var cardOrder: [String] = []
    private(set) var cardSnapshots: [String: ProviderConfig] = [:]
    private(set) var cardStates: [String: ImageArenaCardStatus] = [:]
    var blindSession: ImageArenaBlindSession?
    private(set) var lastConversationID: UUID?
    private(set) var lastTurnID: UUID?

    @ObservationIgnored private var activeBatchTask: Task<Void, Never>?

    private init() {}

    /// 计算本次实际参与并发出图的模型池。
    /// 若用户已勾选阵容，按勾选顺序过滤协议兼容项；否则自动过滤掉纯文本模型，只保留识别为生图模型的 provider。
    func resolvedLineup(from providers: [ProviderConfig]) -> [ProviderConfig] {
        let eligible = ImageArenaModelFilter.eligibleProviders(from: providers)
        if !selectedProviderIDs.isEmpty {
            let picked = eligible.filter { selectedProviderIDs.contains($0.id) }
            if !picked.isEmpty { return picked }
        }
        let imageCapable = ImageArenaModelFilter.defaultImageProviders(from: providers)
        return imageCapable.isEmpty ? eligible : imageCapable
    }

    func toggleProviderSelection(_ id: UUID, allProviders: [ProviderConfig]) {
        if selectedProviderIDs.isEmpty {
            // 首次手动点选时，以当前默认阵容为基线再切换
            selectedProviderIDs = Set(resolvedLineup(from: allProviders).map(\.id))
        }
        if selectedProviderIDs.contains(id) {
            selectedProviderIDs.remove(id)
        } else {
            selectedProviderIDs.insert(id)
        }
    }

    /// 设定「以此图继续微调」的参考图。
    @discardableResult
    func stageForRefinement(turnImage: TurnImage, sourceLabel: String) -> Bool {
        let url = ConversationImageStore.url(for: turnImage.fileName)
        guard let data = ConversationImageStore.loadData(at: url), !data.isEmpty else {
            return false
        }
        referenceImage = ImageReferenceInput(
            data: data,
            mimeType: turnImage.mimeType,
            fileName: turnImage.fileName
        )
        referenceSourceLabel = sourceLabel
        return true
    }

    func clearReferenceImage() {
        referenceImage = nil
        referenceSourceLabel = nil
    }

    /// 盲测投票并记入 `PreferenceProfileStore.shared`。
    @discardableResult
    func voteWinner(providerID: String,
                    snapshot: [String: ProviderConfig]? = nil,
                    blindSession overrideSession: ImageArenaBlindSession? = nil) -> Bool {
        let session = overrideSession ?? blindSession
        guard var s = session,
              let outcome = s.vote(providerID: providerID) else { return false }
        blindSession = s

        let snap = snapshot ?? cardSnapshots
        if let winnerCfg = snap[outcome.winnerProviderID] {
            let winnerKey = PreferenceProfileStore.key(providerKind: winnerCfg.kind, model: winnerCfg.model)
            for loserID in outcome.loserProviderIDs {
                guard let loserCfg = snap[loserID] else { continue }
                let loserKey = PreferenceProfileStore.key(providerKind: loserCfg.kind, model: loserCfg.model)
                PreferenceProfileStore.shared.recordVote(
                    winnerKey: winnerKey,
                    loserKey: loserKey,
                    category: .writing
                )
            }
        }
        return true
    }

    /// 使用 `withTaskGroup` 真正并发请求选定生图阵容，单卡独立更新状态，完成后落盘到会话 Turn。
    func runConcurrentArena(prompt rawPrompt: String,
                            providers: [ProviderConfig],
                            viewModel: AppViewModel) {
        let trimmed = rawPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isRunning else { return }

        let lineup = resolvedLineup(from: providers)
        guard !lineup.isEmpty else { return }

        if viewModel.selectedConversationID == nil {
            viewModel.newConversation(mode: viewModel.currentMode)
        }
        guard let convID = viewModel.selectedConversationID else { return }

        activeBatchTask?.cancel()
        isRunning = true
        activePrompt = trimmed
        let aspect = aspectRatio
        let refImg = referenceImage

        var snapshots: [String: ProviderConfig] = [:]
        var order: [String] = []
        var initialStates: [String: ImageArenaCardStatus] = [:]
        let startTime = Date()
        for cfg in lineup {
            let pid = cfg.id.uuidString
            snapshots[pid] = cfg
            order.append(pid)
            initialStates[pid] = .generating(startedAt: startTime)
        }

        cardOrder = order
        cardSnapshots = snapshots
        cardStates = initialStates
        blindSession = blindModeEnabled && order.count >= 2
            ? ImageArenaBlindSession(providerIDs: order, shuffle: true)
            : nil

        // 预先在 MainActor 取出 API Key 快照，避免并发子任务重复触碰 Keychain。
        var apiKeys: [String: String] = [:]
        for cfg in lineup {
            apiKeys[cfg.id.uuidString] = (try? KeychainStore.load(id: cfg.id)) ?? ""
        }

        // 先落一条占位 Turn，随后每张卡完成都实时增量写回，避免全部等待最慢模型。
        let turn = Turn(
            prompt: trimmed,
            systemPrompt: "",
            providerSnapshot: snapshots,
            panelOrder: order,
            generatedImagesByProvider: [:],
            imageGenErrors: [:]
        )
        if let idx = viewModel.conversations.firstIndex(where: { $0.id == convID }) {
            viewModel.conversations[idx].turns.append(turn)
            viewModel.conversations[idx].updatedAt = Date()
            ConversationStore.save(viewModel.conversations[idx])
        }
        lastConversationID = convID
        lastTurnID = turn.id

        activeBatchTask = Task { @MainActor [weak self, weak viewModel] in
            guard let self, let viewModel else { return }
            defer { self.isRunning = false }

            await withTaskGroup(of: (String, Result<([GeneratedImageOutput], Double), Error>).self) { group in
                for cfg in lineup {
                    let pid = cfg.id.uuidString
                    let key = apiKeys[pid] ?? ""
                    group.addTask {
                        let t0 = Date()
                        do {
                            let outputs = try await ImageGenerationClient.generateImages(
                                provider: cfg,
                                apiKey: key,
                                prompt: trimmed,
                                aspectRatio: aspect,
                                referenceImage: refImg
                            )
                            return (pid, .success((outputs, Date().timeIntervalSince(t0))))
                        } catch {
                            return (pid, .failure(error))
                        }
                    }
                }

                for await (pid, result) in group {
                    if Task.isCancelled { break }
                    self.applyCardResult(
                        pid: pid,
                        result: result,
                        convID: convID,
                        turnID: turn.id,
                        viewModel: viewModel
                    )
                }
            }
        }
    }

    /// 单卡独立失败重试，不影响同批次已成功的其他画作。
    func retryCard(providerID pid: String, viewModel: AppViewModel) {
        guard let cfg = cardSnapshots[pid], !activePrompt.isEmpty else { return }
        let prompt = activePrompt
        let aspect = aspectRatio
        let refImg = referenceImage
        let convID = lastConversationID
        let turnID = lastTurnID
        let apiKey = (try? KeychainStore.load(id: cfg.id)) ?? ""

        cardStates[pid] = .generating(startedAt: Date())

        Task { @MainActor [weak self, weak viewModel] in
            guard let self, let viewModel else { return }
            let t0 = Date()
            let result: Result<([GeneratedImageOutput], Double), Error>
            do {
                let outputs = try await ImageGenerationClient.generateImages(
                    provider: cfg,
                    apiKey: apiKey,
                    prompt: prompt,
                    aspectRatio: aspect,
                    referenceImage: refImg
                )
                result = .success((outputs, Date().timeIntervalSince(t0)))
            } catch {
                result = .failure(error)
            }
            self.applyCardResult(
                pid: pid,
                result: result,
                convID: convID,
                turnID: turnID,
                viewModel: viewModel
            )
        }
    }

    func cancelBatch() {
        activeBatchTask?.cancel()
        activeBatchTask = nil
        isRunning = false
    }

    private func applyCardResult(pid: String,
                                 result: Result<([GeneratedImageOutput], Double), Error>,
                                 convID: UUID?,
                                 turnID: UUID?,
                                 viewModel: AppViewModel) {
        switch result {
        case .success(let (outputs, elapsed)):
            var saved: [TurnImage] = []
            for out in outputs {
                let ext = ConversationImageStore.ext(forMime: out.mimeType)
                let fileName = "\(UUID().uuidString).\(ext)"
                if ConversationImageStore.save(out.data, fileName: fileName) {
                    saved.append(TurnImage(
                        fileName: fileName,
                        mimeType: out.mimeType,
                        pixelWidth: out.pixelWidth,
                        pixelHeight: out.pixelHeight
                    ))
                }
            }
            if saved.isEmpty {
                cardStates[pid] = .failed("图片保存失败")
                updateTurn(convID: convID, turnID: turnID, viewModel: viewModel) { turn in
                    var errs = turn.imageGenErrors ?? [:]
                    errs[pid] = "图片保存失败"
                    turn.imageGenErrors = errs
                }
            } else {
                cardStates[pid] = .succeeded(images: saved, elapsedSeconds: elapsed)
                updateTurn(convID: convID, turnID: turnID, viewModel: viewModel) { turn in
                    var map = turn.generatedImagesByProvider ?? [:]
                    map[pid] = saved
                    turn.generatedImagesByProvider = map
                    turn.imageGenErrors?.removeValue(forKey: pid)
                }
            }

        case .failure(let error):
            let msg = error.localizedDescription
            cardStates[pid] = .failed(msg)
            updateTurn(convID: convID, turnID: turnID, viewModel: viewModel) { turn in
                var errs = turn.imageGenErrors ?? [:]
                errs[pid] = msg
                turn.imageGenErrors = errs
            }
        }
    }

    private func updateTurn(convID: UUID?,
                            turnID: UUID?,
                            viewModel: AppViewModel,
                            mutate: (inout Turn) -> Void) {
        guard let convID, let turnID,
              let cIdx = viewModel.conversations.firstIndex(where: { $0.id == convID }),
              let tIdx = viewModel.conversations[cIdx].turns.firstIndex(where: { $0.id == turnID }) else {
            return
        }
        mutate(&viewModel.conversations[cIdx].turns[tIdx])
        viewModel.conversations[cIdx].updatedAt = Date()
        ConversationStore.save(viewModel.conversations[cIdx])
    }
}

// MARK: - AppViewModel 零冲突扩展

extension AppViewModel {
    /// 画廊盲测工坊协调器入口。
    var imageArena: ImageArenaCoordinator { ImageArenaCoordinator.shared }

    /// 协议兼容的候选生图厂商（已启用且为 OpenAI 兼容或 Gemini）。
    var imageArenaCandidateProviders: [ProviderConfig] {
        ImageArenaModelFilter.eligibleProviders(from: providers)
    }

    /// 自动筛除纯文本模型后的默认生图阵容。
    var imageArenaDefaultProviders: [ProviderConfig] {
        ImageArenaModelFilter.defaultImageProviders(from: providers)
    }

    /// 发起多厂商并发画廊盲测出图（使用当前输入框或显式传入 prompt）。
    func runImageArena(prompt overridePrompt: String? = nil) {
        let target = (overridePrompt ?? prompt).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty, !isRunning else { return }
        if overridePrompt == nil {
            prompt = ""
            followUpSuggestions = []
            followUpError = nil
        }
        imageArena.runConcurrentArena(prompt: target, providers: providers, viewModel: self)
    }

    /// 单卡独立重试。
    func retryImageArenaCard(providerID: String) {
        imageArena.retryCard(providerID: providerID, viewModel: self)
    }

    /// 将任意已生成图片载入「以此图继续微调」参考槽，并把聚焦引导到输入提示词。
    @discardableResult
    func refineGeneratedImage(_ image: TurnImage, sourceLabel: String) -> Bool {
        let ok = imageArena.stageForRefinement(turnImage: image, sourceLabel: sourceLabel)
        if ok { focusInputRequest &+= 1 }
        return ok
    }
}
