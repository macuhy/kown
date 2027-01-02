import SwiftUI
import AVFoundation
#if os(iOS)
import UIKit
#endif

// MARK: - 实时语音弱网退避重连与权限缺失引导策略（纯值/纯函数，跨平台可单测）

/// 实时语音弱网退避重连策略：区分不可重试鉴权/策略错误码与可恢复网络波动，执行指数退避。
enum RealtimeReconnectPolicy {
    static let maxAttempts = 3
    static let backoffSeconds: [TimeInterval] = [1.0, 2.5, 5.0]
    static let nonRetryableCloseCodes: Set<Int> = [1002, 1008, 4001, 4003, 4004]

    static func isRetryableCloseCode(_ code: Int) -> Bool {
        !nonRetryableCloseCodes.contains(code)
    }

    /// 第 `attempt`（1-based）次重连前的等待秒数；超出上限返回 `nil`。
    static func delaySeconds(forAttempt attempt: Int) -> TimeInterval? {
        guard attempt >= 1 && attempt <= maxAttempts else { return nil }
        let idx = min(attempt - 1, backoffSeconds.count - 1)
        return backoffSeconds[idx]
    }
}

/// 跨语音/同传/实时通道统一的权限缺失识别与系统设置引导。
enum VoicePermissionGuidance {
    enum MissingPermission: String, Equatable, Hashable, Sendable {
        case microphone
        case speechRecognition
        case camera
    }

    static func detect(from message: String) -> MissingPermission? {
        let lower = message.lowercased()
        if lower.contains("语音识别") || lower.contains("speech recognition") || lower.contains("sfspeech") {
            if lower.contains("权限") || lower.contains("拒绝") || lower.contains("未授权")
                || lower.contains("denied") || lower.contains("authorized") || lower.contains("permission") {
                return .speechRecognition
            }
        }
        if lower.contains("相机") || lower.contains("摄像头") || lower.contains("camera") {
            if lower.contains("权限") || lower.contains("拒绝") || lower.contains("未授权")
                || lower.contains("denied") || lower.contains("permission") {
                return .camera
            }
        }
        if lower.contains("麦克风") || lower.contains("microphone") || lower.contains("audio permission") {
            if lower.contains("权限") || lower.contains("拒绝") || lower.contains("未授权")
                || lower.contains("denied") || lower.contains("permission") {
                return .microphone
            }
        }
        return nil
    }

    static func guidanceTitle(for permission: MissingPermission) -> String {
        switch permission {
        case .microphone:        return "需要开启麦克风权限"
        case .speechRecognition: return "需要开启语音识别权限"
        case .camera:            return "需要开启相机权限"
        }
    }

    static func guidanceDetail(for permission: MissingPermission) -> String {
        switch permission {
        case .microphone:
            return "请在系统设置中允许 Kown 访问麦克风，开启后点击重试即可恢复通话。"
        case .speechRecognition:
            return "请在系统设置中允许 Kown 使用语音识别与麦克风，以开启实时听写与同传。"
        case .camera:
            return "请在系统设置中允许 Kown 访问相机，以启用实时画面共享。"
        }
    }

    @MainActor
    static func settingsURL(for permission: MissingPermission) -> URL? {
        #if os(iOS)
        return URL(string: UIApplication.openSettingsURLString)
        #else
        switch permission {
        case .microphone:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")
        case .speechRecognition:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_SpeechRecognition")
        case .camera:
            return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera")
        }
        #endif
    }
}

/// 「实时双工」编排器:支持 **Gemini Live + OpenAI Realtime 双引擎**，打通：
/// - 麦克风持续上行（自适应 16kHz / 24kHz PCM16）+ 模型语音流式下行 + barge-in 打断；
/// - 实时工具调用闭环（`toolCall` → `ToolRouter.execute` → `toolResponse` 实时回传）；
/// - 通话启动自动注入置顶个人记忆（`MemoryStore.shared`）；
/// - 低功耗视觉画面共享（~1fps 768px JPEG 上行 + 隐私指示胶囊）。
/// 会话结束时把双方字幕按轮次落成普通会话记录(Direct 模式)。
@MainActor
final class RealtimeVoiceController: ObservableObject {
    enum Phase: Equatable {
        case idle
        case connecting
        case live
        case ended
        case failed(String)
    }

    /// 一轮「用户说 → 模型答」的字幕(结束时落成 Turn)。
    struct RealtimeRound: Identifiable, Equatable {
        let id = UUID()
        var user: String
        var model: String
    }

    /// 实时语音中执行过的工具留痕条目。
    struct RealtimeToolLog: Identifiable, Equatable {
        let id = UUID()
        let toolName: String
        let summary: String
        let isError: Bool
        let timestamp: Date
    }

    @Published private(set) var phase: Phase = .idle
    /// 当前实际运行的实时语音引擎（Gemini Live / OpenAI Realtime）。
    @Published private(set) var activeEngine: RealtimeVoiceEngine = RealtimeVoiceConfig.engine
    /// 模型语音是否还在播(下行队列未清空)→「对方说话」指示。
    @Published private(set) var isModelSpeaking = false
    @Published private(set) var micMuted = false
    /// 是否正在共享屏幕 / 摄像头画面给模型。
    @Published private(set) var isSharingVision = false
    @Published private(set) var visionFramesSent = 0
    /// 正在执行的实时工具提示（如「🔧 正在调用 web_search…」）。
    @Published private(set) var activeToolActivity: String?
    @Published private(set) var toolLogs: [RealtimeToolLog] = []
    /// 本次通话已注入的置顶个人记忆条数。
    @Published private(set) var injectedPinnedMemoryCount = 0
    /// 当前未完结轮次的双向增量字幕。
    @Published private(set) var currentInput = ""
    @Published private(set) var currentOutput = ""
    /// 已完结的轮次(turnComplete / 打断时归档)。
    @Published private(set) var rounds: [RealtimeRound] = []
    /// 非致命提示条(goAway 预告 / 服务端错误帧 / 回声消除降级 / 重连中)。
    @Published var notice: String?
    /// 结束后落档的轮数(UI 提示「已保存 N 轮」)。
    @Published private(set) var archivedCount = 0
    /// 弱网自动重连进度（0 = 未处于重连；1...maxAttempts = 当前第几次自动重连）。
    @Published private(set) var reconnectAttempt = 0
    @Published private(set) var isReconnecting = false

    private let viewModel: AppViewModel
    private var session: (any RealtimeSessionTransport)?
    private var pipeline: RealtimeAudioPipeline?
    let videoCapturer = RealtimeVideoCapturer()
    @Published private(set) var cameraFacing: RealtimeCameraFacing = .back
    /// 本次会话用的 provider(落档时做 providerSnapshot)。
    private var activeProviderConfig: ProviderConfig?
    private var activeModelName = ""
    private var activeSystemInstruction = ""
    private var activeTools: [LLMTool] = []
    private var activeToolContext: ToolContext?
    /// 断线自动重连预算;setupComplete 后恢复为 `RealtimeReconnectPolicy.maxAttempts`。
    private var reconnectBudget = RealtimeReconnectPolicy.maxAttempts
    private var reconnectTask: Task<Void, Never>?
    /// 用户主动结束标记:close 引发的 .closed 事件不再当错误处理。
    private var userClosing = false
    private var archived = false
    /// 引擎配置变化(插拔耳机)重启管线的防抖。
    private var pipelineRestarting = false
    private var toolExecutionTasks: [Task<Void, Never>] = []
    #if os(iOS)
    private var interruptionObserver: NSObjectProtocol?
    #endif

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        videoCapturer.onFrame = { [weak self] jpeg in
            guard let self, self.phase == .live, self.isSharingVision else { return }
            self.visionFramesSent = self.videoCapturer.framesSent
            self.session?.sendVideoFrame(jpeg, mimeType: "image/jpeg")
        }
    }

    // MARK: - 生命周期

    func start() {
        switch phase {
        case .idle, .failed: break
        default: return
        }

        // 1. 按用户偏好解析 Gemini / OpenAI 双引擎 provider + API Key；若首选未配则自动兜底另一家。
        let preferred = RealtimeVoiceConfig.engine
        guard let resolved = resolveProvider(preferred: preferred) else {
            phase = .failed("需要先配置 Google Gemini 或 OpenAI：请在「设置 ▸ 模型」中启用并填入 API Key。")
            return
        }
        activeEngine = resolved.engine
        activeProviderConfig = resolved.config
        activeModelName = resolved.engine == .gemini
            ? RealtimeVoiceConfig.model
            : RealtimeVoiceConfig.openAIModel

        // 2. 组装本次实时副驾的工具集 + 置顶个人记忆 + 系统提示。
        let (tools, toolCtx) = buildRealtimeTools()
        activeTools = tools
        activeToolContext = toolCtx
        activeSystemInstruction = composeSystemInstruction(includeTimeContext: toolCtx != nil)

        phase = .connecting
        notice = resolved.fallbackNotice
        userClosing = false
        archived = false
        archivedCount = 0
        reconnectBudget = RealtimeReconnectPolicy.maxAttempts
        reconnectAttempt = 0
        isReconnecting = false
        reconnectTask?.cancel()
        reconnectTask = nil
        activeToolActivity = nil
        toolLogs = []
        isSharingVision = false
        visionFramesSent = 0

        // 3. 先要麦克风权限,拿到再连(避免连上了却没声可发)。
        let apiKey = resolved.apiKey
        RealtimeAudioPipeline.requestMicPermission { [weak self] granted in
            MainActor.assumeIsolated {
                guard let self else { return }
                guard self.phase == .connecting else { return }   // 等权限期间被用户退出
                guard granted else {
                    self.phase = .failed("麦克风权限被拒绝:请在系统设置中允许 Kown 使用麦克风。")
                    return
                }
                self.openSocket(apiKey: apiKey, engine: resolved.engine)
            }
        }
    }

    /// 结束并落档(幂等)。视图消失兜底也走这里。
    func end() {
        guard phase != .ended else { return }
        userClosing = true
        reconnectTask?.cancel()
        reconnectTask = nil
        isReconnecting = false
        reconnectAttempt = 0
        stopVisionSharing()
        cancelToolTasks()
        session?.close()
        session = nil
        pipeline?.stop()
        pipeline = nil
        removeObservers()
        finalizeRound()
        archiveIfNeeded()
        isModelSpeaking = false
        activeToolActivity = nil
        phase = .ended
    }

    /// 弱网退避等待期间，用户可手动点击跳过等待立即发起重连。
    func reconnectNow() {
        guard isReconnecting,
              let cfg = activeProviderConfig,
              let apiKey = try? KeychainStore.load(id: cfg.id) else { return }
        reconnectTask?.cancel()
        reconnectTask = nil
        notice = "正在立即重连（第 \(max(1, reconnectAttempt))/\(RealtimeReconnectPolicy.maxAttempts) 次）…"
        phase = .connecting
        openSocket(apiKey: apiKey, engine: activeEngine)
    }

    /// 识别当前报错或提示是否属于系统权限缺失，供视图展示直达系统设置引导卡片。
    var missingPermission: VoicePermissionGuidance.MissingPermission? {
        if case .failed(let msg) = phase, let perm = VoicePermissionGuidance.detect(from: msg) {
            return perm
        }
        if let notice, let perm = VoicePermissionGuidance.detect(from: notice) {
            return perm
        }
        return nil
    }

    /// 失败状态下重试:重置后重新走 start()。
    func retry() {
        guard case .failed = phase else { return }
        cleanupTransport()
        rounds = []
        currentInput = ""
        currentOutput = ""
        phase = .idle
        start()
    }

    /// 视图消失兜底:还在跑就按「结束」处理(落档 + 释放 engine/socket/tap/vision)。
    func shutdownIfNeeded() {
        switch phase {
        case .connecting, .live: end()
        case .idle, .ended: cleanupTransport()
        case .failed: cleanupTransport()
        }
    }

    func toggleMute() {
        guard phase == .live, let pipeline else { return }
        micMuted.toggle()
        pipeline.setMuted(micMuted)
        if micMuted {
            // 服务端 VAD 开启时的规范信号:告知音频流暂停;再次发音频自动重开。
            session?.sendAudioStreamEnd()
        }
    }

    /// 开关「共享画面边看边聊」（~1fps 768px JPEG 低功耗节流上行）。
    func toggleVisionSharing() {
        guard phase == .live else { return }
        if isSharingVision {
            stopVisionSharing()
        } else {
            isSharingVision = true
            visionFramesSent = 0
            videoCapturer.start()
            if let err = videoCapturer.lastError {
                isSharingVision = false
                notice = err
            }
        }
    }

    func stopVisionSharing() {
        isSharingVision = false
        videoCapturer.stop()
    }

    /// 切换前后置摄像头（iOS 实时更新取景预览与上行帧方向）。
    func switchCameraPosition() {
        videoCapturer.switchCameraPosition()
        cameraFacing = videoCapturer.cameraFacing
    }

    /// 手动拍图 / 提交单张静态画面帧给实时会话。
    func sendStaticVisionFrame(_ data: Data) {
        guard phase == .live else { return }
        if videoCapturer.submitSnapshot(data) {
            visionFramesSent = videoCapturer.framesSent
        } else if let err = videoCapturer.lastError {
            notice = err
        }
    }

    // MARK: - 双引擎选择

    private struct ResolvedProvider {
        let engine: RealtimeVoiceEngine
        let config: ProviderConfig
        let apiKey: String
        let fallbackNotice: String?
    }

    private func resolveProvider(preferred: RealtimeVoiceEngine) -> ResolvedProvider? {
        func find(for engine: RealtimeVoiceEngine) -> (ProviderConfig, String)? {
            let candidates: [ProviderConfig]
            switch engine {
            case .gemini:
                candidates = viewModel.providers.filter { $0.kind == .gemini && $0.enabled }
            case .openai:
                candidates = viewModel.providers.filter {
                    $0.kind == .openAICompatible && $0.enabled
                        && (($0.vendor?.lowercased() == "openai")
                            || $0.baseURL.lowercased().contains("openai.com"))
                } + viewModel.providers.filter {
                    $0.kind == .openAICompatible && $0.enabled
                        && $0.vendor?.lowercased() != "openai"
                        && !$0.baseURL.lowercased().contains("openai.com")
                }
            }
            for cfg in candidates {
                if let key = try? KeychainStore.load(id: cfg.id), !key.isEmpty {
                    return (cfg, key)
                }
            }
            return nil
        }

        if let hit = find(for: preferred) {
            return ResolvedProvider(engine: preferred, config: hit.0, apiKey: hit.1, fallbackNotice: nil)
        }
        let alternate: RealtimeVoiceEngine = (preferred == .gemini) ? .openai : .gemini
        if let alt = find(for: alternate) {
            return ResolvedProvider(
                engine: alternate,
                config: alt.0,
                apiKey: alt.1,
                fallbackNotice: "未检测到已配置密钥的 \(preferred.displayName)，已自动切换至 \(alternate.displayName)。"
            )
        }
        return nil
    }

    // MARK: - 连接

    private func openSocket(apiKey: String, engine: RealtimeVoiceEngine) {
        switch engine {
        case .gemini:
            let s = RealtimeVoiceSession()
            s.onEvent = { [weak self] event in self?.handle(event) }
            session = s
            s.connect(
                apiKey: apiKey,
                model: RealtimeVoiceConfig.model,
                voiceName: RealtimeVoiceConfig.voiceName,
                systemInstruction: activeSystemInstruction,
                customBaseURL: RealtimeVoiceConfig.wsBaseURL,
                tools: activeTools
            )
        case .openai:
            let s = OpenAIRealtimeSession()
            s.onEvent = { [weak self] event in self?.handle(event) }
            session = s
            let customBase = RealtimeVoiceConfig.openAIWSBaseURL.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedBase = customBase.isEmpty ? nil : customBase
            s.connect(
                apiKey: apiKey,
                model: RealtimeVoiceConfig.openAIModel,
                voiceName: RealtimeVoiceConfig.openAIVoice,
                systemInstruction: activeSystemInstruction,
                customBaseURL: resolvedBase,
                tools: activeTools
            )
        }
    }

    /// setupComplete 后才起音频(协议要求 setup 完成前不得发音频)。
    /// 根据当前引擎自适应 16kHz（Gemini）或 24kHz（OpenAI）上行采样率。
    private func startPipeline() {
        let requiredIn = session?.requiredInputSampleRate ?? activeEngine.inputSampleRate
        let requiredOut = session?.outputSampleRate ?? activeEngine.outputSampleRate
        if let existing = pipeline,
           existing.targetInputSampleRate != requiredIn || existing.targetOutputSampleRate != requiredOut {
            existing.stop()
            pipeline = nil
        }

        if pipeline == nil {
            let p = RealtimeAudioPipeline(inputSampleRate: requiredIn, outputSampleRate: requiredOut)
            p.onChunk = { [weak self] data in
                guard let self, self.phase == .live, !self.micMuted else { return }
                self.session?.sendAudioChunk(data)
            }
            p.onPlaybackDrained = { [weak self] in
                self?.isModelSpeaking = false
            }
            p.onConfigurationChange = { [weak self] in
                self?.restartPipelineAfterConfigChange()
            }
            pipeline = p
        }
        guard let pipeline else { return }
        do {
            try pipeline.start()
            if micMuted { pipeline.setMuted(true) }
            if !pipeline.echoCancellationActive {
                notice = "未能启用回声消除:外放时模型可能听到自己的声音,建议佩戴耳机。"
            }
            installObserversIfNeeded()
        } catch {
            failFatal("音频启动失败:\(error.localizedDescription)")
        }
    }

    /// 插拔耳机 / 切输出设备后引擎自动停 → 整链重启一次(tap 格式可能已变,必须重建)。
    private func restartPipelineAfterConfigChange() {
        guard phase == .live, let pipeline, !pipelineRestarting else { return }
        pipelineRestarting = true
        pipeline.stop()
        do {
            try pipeline.start()
            if micMuted { pipeline.setMuted(true) }
        } catch {
            failFatal("音频设备变化后恢复失败:\(error.localizedDescription)")
        }
        pipelineRestarting = false
    }

    // MARK: - 事件处理(协议层 → UI / 管线 / 工具闭环)

    private func handle(_ event: RealtimeVoiceEvent) {
        switch event {
        case .setupComplete:
            phase = .live
            reconnectBudget = RealtimeReconnectPolicy.maxAttempts
            reconnectAttempt = 0
            isReconnecting = false
            reconnectTask?.cancel()
            reconnectTask = nil
            if notice?.contains("重连") == true { notice = nil }
            startPipeline()

        case .audioChunk(let data):
            guard phase == .live else { return }
            isModelSpeaking = true
            pipeline?.enqueuePlayback(data)

        case .inputTranscript(let t):
            currentInput += t

        case .outputTranscript(let t):
            currentOutput += t

        case .toolCall(let requests):
            handleToolCalls(requests)

        case .interrupted:
            // 服务端 VAD 判定用户插话:立即停播清队列,当前轮就地归档。
            pipeline?.stopPlayback()
            isModelSpeaking = false
            finalizeRound()

        case .turnComplete:
            finalizeRound()

        case .generationComplete:
            break   // 音频还在播,以 onPlaybackDrained 为准

        case .goAway(let timeLeft):
            let left = timeLeft.map { "(剩余 \($0))" } ?? ""
            notice = "服务端预告即将断开\(left):实时会话时长有上限,结束后可重新进入。"

        case .serverError(let msg):
            // 显式错误帧必须呈现(「SSE 错误被吞成空响应」前科),原文已记 DebugLogStore。
            notice = "服务端错误:\(msg)"

        case .closed(let code, let reason):
            guard !userClosing else { return }
            isModelSpeaking = false
            if phase == .live || phase == .connecting {
                let nextAttempt = RealtimeReconnectPolicy.maxAttempts - reconnectBudget + 1
                if RealtimeReconnectPolicy.isRetryableCloseCode(code),
                   reconnectBudget > 0,
                   let delay = RealtimeReconnectPolicy.delaySeconds(forAttempt: nextAttempt),
                   let cfg = activeProviderConfig,
                   let apiKey = try? KeychainStore.load(id: cfg.id) {
                    reconnectBudget -= 1
                    reconnectAttempt = nextAttempt
                    isReconnecting = true
                    let delayLabel = delay == delay.rounded() ? "\(Int(delay))s" : String(format: "%.1fs", delay)
                    notice = "网络波动断开，\(delayLabel) 后自动重连（第 \(nextAttempt)/\(RealtimeReconnectPolicy.maxAttempts) 次）…"
                    phase = .connecting
                    let engine = activeEngine
                    reconnectTask?.cancel()
                    reconnectTask = Task { @MainActor [weak self] in
                        try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
                        guard !Task.isCancelled, let self, !self.userClosing, self.phase == .connecting else { return }
                        self.openSocket(apiKey: apiKey, engine: engine)
                    }
                } else {
                    isReconnecting = false
                    let detail = (reason?.isEmpty == false) ? ":\(reason!)" : ""
                    failFatal("连接已断开(code \(code))\(detail)。原始信息见「设置 ▸ 调试日志」。")
                }
            }
        }
    }

    /// 实时工具调用闭环：`toolCall` → `ToolRouter.execute` → `toolResponse` 实时回传语音流。
    private func handleToolCalls(_ requests: [RealtimeToolCallRequest]) {
        guard !requests.isEmpty else { return }
        let names = requests.map(\.name).joined(separator: "、")
        activeToolActivity = "正在执行工具：\(names)…"

        let ctx = activeToolContext ?? ToolContext()
        let router = ToolRouter(context: ctx)
        let task = Task { [weak self] in
            var results: [ToolResult] = []
            for req in requests {
                if Task.isCancelled { return }
                let call = ToolCall(id: req.id, name: req.name, argumentsJSON: req.argumentsJSON)
                let res = await router.execute(call)
                results.append(res)
            }
            await MainActor.run { [weak self] in
                guard let self, self.phase == .live else { return }
                for r in results {
                    self.toolLogs.append(RealtimeToolLog(
                        toolName: r.name,
                        summary: r.summary,
                        isError: r.isError,
                        timestamp: Date()
                    ))
                }
                self.activeToolActivity = nil
                self.session?.sendToolResponses(results)
            }
        }
        toolExecutionTasks.append(task)
    }

    private func cancelToolTasks() {
        for t in toolExecutionTasks { t.cancel() }
        toolExecutionTasks.removeAll()
    }

    /// 致命失败:停掉一切、保住已有字幕(落档),进入 failed 态供重试。
    private func failFatal(_ message: String) {
        cleanupTransport()
        finalizeRound()
        archiveIfNeeded()
        phase = .failed(message)
    }

    private func cleanupTransport() {
        userClosing = true
        reconnectTask?.cancel()
        reconnectTask = nil
        isReconnecting = false
        reconnectAttempt = 0
        stopVisionSharing()
        cancelToolTasks()
        session?.close()
        session = nil
        pipeline?.stop()
        pipeline = nil
        removeObservers()
        isModelSpeaking = false
        activeToolActivity = nil
        userClosing = false
    }

    // MARK: - 轮次 / 落档

    private func finalizeRound() {
        let user = currentInput.trimmingCharacters(in: .whitespacesAndNewlines)
        let model = currentOutput.trimmingCharacters(in: .whitespacesAndNewlines)
        currentInput = ""
        currentOutput = ""
        guard !user.isEmpty || !model.isEmpty else { return }
        rounds.append(RealtimeRound(user: user, model: model))
    }

    /// 把双方字幕按轮次落成一条普通 Direct 会话(复用 ConversationStore / providerSnapshot 体系)。
    private func archiveIfNeeded() {
        guard !archived, !rounds.isEmpty, let cfg = activeProviderConfig else { return }
        archived = true
        var snapshot = cfg
        snapshot.model = activeModelName.isEmpty ? RealtimeVoiceConfig.model : activeModelName
        let pid = snapshot.id.uuidString
        let turns = rounds.map { round in
            Turn(prompt: round.user.isEmpty ? "(语音,未识别到文字)" : round.user,
                 systemPrompt: activeSystemInstruction,
                 responses: [pid: round.model],
                 providerSnapshot: [pid: snapshot],
                 panelOrder: [pid])
        }
        let fmt = DateFormatter()
        fmt.dateFormat = "MM-dd HH:mm"
        let conv = Conversation(title: "实时语音(\(activeEngine.displayName)) \(fmt.string(from: Date()))",
                                mode: .direct,
                                turns: turns,
                                systemPrompt: activeSystemInstruction.isEmpty ? nil : activeSystemInstruction)
        viewModel.conversations.insert(conv, at: 0)
        viewModel.selectedConversationID = conv.id
        ConversationStore.saveImmediately(conv)
        archivedCount = turns.count
    }

    // MARK: - 工具与置顶记忆装配

    private func buildRealtimeTools() -> ([LLMTool], ToolContext?) {
        let fx = viewModel.personaEffectsForSend()
        let webSession = WebSearchSession.makeIfReady(
            userToggle: viewModel.webSearchEnabledForNextSend || fx.webSearch
        )
        #if os(macOS)
        let bookmark: Data? = (viewModel.fileToolsEnabledForNextSend && LocalFileToolState.shared.isAuthorized)
            ? LocalFileToolState.shared.bookmark : nil
        #else
        let bookmark: Data? = nil
        #endif
        let codeExec = CodeExecToolState.shared.isEnabled
        let tools = ToolCatalog.enabledTools(
            webSearch: webSession,
            deviceTools: viewModel.deviceToolsEnabledForNextSend || fx.deviceTools,
            extraToolNames: fx.extraToolNames,
            gitHub: false,
            fileSystem: bookmark != nil,
            codeExec: codeExec
        )
        let ctx: ToolContext? = tools.isEmpty
            ? nil
            : ToolContext(webSearch: webSession, github: nil, localFileBookmark: bookmark, codeExec: codeExec)
        return (tools, ctx)
    }

    /// 纯函数：从长期记忆快照中提取全部置顶个人记忆并拼成通话系统提示块。
    nonisolated static func pinnedMemoryBlock(from items: [MemoryItem], limit: Int = 8) -> (block: String?, count: Int) {
        let pinned = items.filter(\.pinned).prefix(max(0, limit))
        guard !pinned.isEmpty else { return (nil, 0) }
        let lines = pinned.map { "- \($0.text)" }
        let block = "[置顶个人记忆 — 通话期间请主动记住并结合这些长期偏好 / 事实回答，如与当前对话冲突则以当前为准]\n"
            + lines.joined(separator: "\n")
        return (block, pinned.count)
    }

    /// 系统提示 = 当前时间（启用工具时）+ 置顶个人记忆 + Persona 前缀(含技能) + 会话级/全局系统提示。
    private func composeSystemInstruction(includeTimeContext: Bool) -> String {
        var parts: [String] = []
        if includeTimeContext {
            parts.append(currentTimeContextLine())
        }
        let personaID = viewModel.selectedConversation?.personaID
        let injectable = MemoryStore.shared.injectableItems(personaID: personaID)
        let pinned = Self.pinnedMemoryBlock(from: injectable)
        injectedPinnedMemoryCount = pinned.count
        if let block = pinned.block {
            parts.append(block)
        }

        let fx = viewModel.personaEffectsForSend()
        if !fx.systemPromptPrefix.isEmpty { parts.append(fx.systemPromptPrefix) }
        let convPrompt = viewModel.selectedConversation?.systemPrompt?
            .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let global = viewModel.systemPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !convPrompt.isEmpty {
            parts.append(convPrompt)
        } else if !global.isEmpty {
            parts.append(global)
        }
        return parts.joined(separator: "\n\n")
    }

    // MARK: - 系统事件(来电中断等)

    private func installObserversIfNeeded() {
        #if os(iOS)
        guard interruptionObserver == nil else { return }
        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification, object: nil, queue: nil
        ) { note in
            guard let info = note.userInfo,
                  let raw = info[AVAudioSessionInterruptionTypeKey] as? UInt,
                  AVAudioSession.InterruptionType(rawValue: raw) == .began else { return }
            Task { @MainActor [weak self] in
                guard let self, self.phase == .live || self.phase == .connecting else { return }
                self.end()
                self.notice = "音频被系统中断(来电或其他 App 占用),实时会话已结束并保存。"
            }
        }
        #endif
    }

    private func removeObservers() {
        #if os(iOS)
        if let token = interruptionObserver {
            NotificationCenter.default.removeObserver(token)
            interruptionObserver = nil
        }
        #endif
    }
}

// MARK: - iPhone Duo 实时音视频分屏策略（纯函数，可直接单测）

enum RealtimeVoiceDuoLayout {
    static let awakeToken = "kown.realtimeVoice"

    enum SplitMode: Equatable, Sendable {
        /// 5.4" 外屏或桌面紧凑态：单列纵向排布（取景框紧凑浮在顶部）。
        case compactStack
        /// 7.6" 内屏旋转 90° 支架态（669×951，水平折痕）：上半屏取景/声波球 + 24pt 横槽 + 下半屏字幕与 ≥48pt 触控键。
        case clamshellTopBottom
        /// 7.6" 内屏书本横展态（951×669，竖直折痕）：左半屏取景/状态球/控制 + 24pt 竖槽 + 右半屏实时字幕。
        case bookSideBySide
    }

    static func splitMode(for context: iPhoneDuoLayoutContext) -> SplitMode {
        guard context.isInnerUnfolded else { return .compactStack }
        switch context.hingeAxis {
        case .horizontal: return .clamshellTopBottom
        case .vertical: return .bookSideBySide
        case .none: return .compactStack
        }
    }

    static func controlMinHeight(for mode: SplitMode, isIOS: Bool) -> CGFloat {
        if mode == .clamshellTopBottom { return 48 }
        return isIOS ? iPhoneDuoChromeMetrics.minimumTouchTarget : 34
    }
}

// MARK: - 视图

/// 实时双工全屏界面:Gemini + OpenAI 双引擎状态 + 实时相机取景框 + 画面共享隐私指示胶囊 +
/// iPhone Duo 支架态上下分屏 / 书本态左右分屏 + 亮屏保活。
/// 动画纪律:**禁 repeatForever**(CPU 卡死前科),全部用事件驱动的一次性过渡。
struct RealtimeVoiceView: View {
    let viewModel: AppViewModel
    /// 返回经典语音模式(由 VoiceConversationView 传入)。
    let onExit: () -> Void
    @StateObject private var controller: RealtimeVoiceController
    @State private var showSettings = false
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var viewportMetrics

    init(viewModel: AppViewModel, onExit: @escaping () -> Void) {
        self.viewModel = viewModel
        self.onExit = onExit
        _controller = StateObject(wrappedValue: RealtimeVoiceController(viewModel: viewModel))
    }

    private var tint: Color { viewModel.currentMode.kownTint }

    private var splitMode: RealtimeVoiceDuoLayout.SplitMode {
        RealtimeVoiceDuoLayout.splitMode(for: duoContext)
    }

    private var trailingStatusClearance: CGFloat {
        AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
            windowSize: viewportMetrics.size,
            safeArea: viewportMetrics.safeAreaTrailing
        )
    }

    var body: some View {
        let stage1 = ZStack {
            LinearGradient(
                colors: [tint.opacity(0.16), Color.purple.opacity(0.06), Color.platformWindowBackground],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            .ignoresSafeArea()

            splitBody
        }
        .onAppear {
            DuoScreenAwakeGuard.acquire(RealtimeVoiceDuoLayout.awakeToken)
            controller.start()
        }
        .onDisappear {
            DuoScreenAwakeGuard.release(RealtimeVoiceDuoLayout.awakeToken)
            controller.shutdownIfNeeded()
        }

        let stage2 = eraseView(stage1)
            .interactiveDismissDisabled(controller.phase == .live)
            .sheet(isPresented: $showSettings) {
                RealtimeVoiceSettingsSheet()
            }

        #if os(iOS)
        if duoContext.isOuterCompact {
            eraseView(stage2).reclaimsStatusColumn()
        } else {
            eraseView(stage2)
        }
        #else
        eraseView(stage2)
        #endif
    }

    @ViewBuilder
    private var splitBody: some View {
        switch splitMode {
        case .clamshellTopBottom:
            GeometryReader { geo in
                let gutter = duoContext.hingeGutter
                let topHeight = max(180, ((geo.size.height - gutter) / 2).rounded(.down))
                VStack(spacing: 0) {
                    eraseView(clamshellTopStage)
                        .frame(height: topHeight)
                    DuoHingeGutterDivider(width: gutter, axis: .horizontalCrease)
                    eraseView(clamshellBottomStage)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        case .bookSideBySide:
            GeometryReader { geo in
                let gutter = duoContext.hingeGutter
                let panes = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(
                    totalWidth: geo.size.width,
                    hingeGutter: gutter
                )
                HStack(spacing: 0) {
                    eraseView(bookLeftStage)
                        .frame(width: panes.chatWidth)
                    DuoHingeGutterDivider(width: gutter, axis: .verticalCrease)
                    eraseView(bookRightStage)
                        .frame(width: panes.workbenchWidth)
                }
            }
        case .compactStack:
            VStack(spacing: 0) {
                eraseView(header)
                if controller.isSharingVision {
                    eraseView(compactCameraPreviewCard)
                    eraseView(visionPrivacyCapsule)
                }
                if let toolText = controller.activeToolActivity {
                    eraseView(toolActivityBar(toolText))
                }
                if let notice = controller.notice {
                    eraseView(noticeBar(notice))
                }
                if let missingPerm = controller.missingPermission {
                    eraseView(permissionGuidanceBar(missingPerm))
                }
                Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1)
                eraseView(captions)
                eraseView(controls)
                    .padding(.horizontal, 18)
                    .padding(.vertical, 12)
            }
        }
    }

    /// 669×951 支架态上半屏：实时相机取景框或大尺寸动态 AI 声波状态球。
    private var clamshellTopStage: some View {
        VStack(spacing: 0) {
            eraseView(header)
            if controller.isSharingVision {
                eraseView(liveCameraStageView)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            } else {
                eraseView(ambientAcousticStage)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 10)
            }
        }
    }

    /// 669×951 支架态下半屏：双向实时字幕 + ≥48pt 桌立触控键。
    private var clamshellBottomStage: some View {
        VStack(spacing: 0) {
            if let toolText = controller.activeToolActivity {
                eraseView(toolActivityBar(toolText))
            }
            if let notice = controller.notice {
                eraseView(noticeBar(notice))
            }
            if let missingPerm = controller.missingPermission {
                eraseView(permissionGuidanceBar(missingPerm))
            }
            eraseView(captions)
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1)
            eraseView(controls)
                .padding(.horizontal, 18)
                .padding(.vertical, 10)
        }
    }

    /// 951×669 书本态左半屏：相机取景/状态球 + 控制栏。
    private var bookLeftStage: some View {
        VStack(spacing: 0) {
            eraseView(header)
            if controller.isSharingVision {
                eraseView(liveCameraStageView)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            } else {
                eraseView(ambientAcousticStage)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
            }
            if let notice = controller.notice {
                eraseView(noticeBar(notice))
            }
            if let missingPerm = controller.missingPermission {
                eraseView(permissionGuidanceBar(missingPerm))
            }
            Spacer(minLength: 4)
            Rectangle().fill(Color.primary.opacity(0.06)).frame(height: 1)
            eraseView(controls)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
    }

    /// 951×669 书本态右半屏：实时字幕与工具调用轨迹。
    private var bookRightStage: some View {
        VStack(spacing: 0) {
            if let toolText = controller.activeToolActivity {
                eraseView(toolActivityBar(toolText))
            }
            eraseView(captions)
                .padding(.trailing, trailingStatusClearance)
        }
    }

    /// 外屏/紧凑态 16:9 实时取景卡片。
    private var compactCameraPreviewCard: some View {
        eraseView(liveCameraStageView)
            .aspectRatio(16.0 / 9.0, contentMode: .fit)
            .frame(maxHeight: 196)
            .padding(.horizontal, 16)
            .padding(.bottom, 8)
    }

    /// 实时相机取景框（iOS 使用 `AVCaptureVideoPreviewLayer`，macOS 展示最新截屏帧），含前后摄切换与隐私胶囊。
    private var liveCameraStageView: some View {
        let side = iPhoneDuoChromeMetrics.headerButtonSide
        let frameView = ZStack {
            #if os(iOS)
            RealtimeCameraPreviewView(capturer: controller.videoCapturer)
            #else
            if let data = controller.videoCapturer.latestPreviewJPEG,
               let img = NSImage(data: data) {
                Image(nsImage: img)
                    .resizable()
                    .scaledToFit()
            } else {
                Color.black.opacity(0.85)
                Label("正在共享屏幕画面…", systemImage: "display")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
            }
            #endif
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(alignment: .topLeading) {
            HStack(spacing: 6) {
                Circle().fill(Color.red).frame(width: 8, height: 8)
                Text("\(controller.cameraFacing.displayName) · \(controller.visionFramesSent) 帧")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.white)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.60), in: Capsule())
            .padding(10)
        }

        return eraseView(frameView)
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 6) {
                    #if os(iOS)
                    Button {
                        controller.switchCameraPosition()
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.camera.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: side, height: side)
                            .background(.black.opacity(0.60), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换前后摄像头")
                    .accessibilityIdentifier("kown.realtimeSwitchCamera")
                    #endif

                    Button {
                        controller.stopVisionSharing()
                    } label: {
                        Image(systemName: "video.slash.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: side, height: side)
                            .background(Color.red.opacity(0.85), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("停止共享画面")
                }
                .padding(8)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(Color.red.opacity(0.35), lineWidth: 1.5)
            }
    }

    /// 未开摄像头时，在支架上半屏/书本左半屏展示的大尺寸 AI 动态声波状态球。
    private var ambientAcousticStage: some View {
        VStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(orbTint.opacity(0.10))
                    .frame(width: 146, height: 146)
                    .scaleEffect(controller.isModelSpeaking ? 1.14 : 1.0)
                    .animation(.easeInOut(duration: 0.28), value: controller.isModelSpeaking)
                Circle()
                    .fill(orbTint.opacity(0.18))
                    .frame(width: 102, height: 102)
                if controller.phase == .connecting {
                    ProgressView().controlSize(.large).tint(orbTint)
                } else {
                    Image(systemName: orbIcon)
                        .font(.system(size: 36, weight: .bold))
                        .foregroundStyle(orbTint)
                }
            }
            Text(statusSubtitle)
                .font(.callout.weight(.medium))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .padding(.horizontal, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color.platformControlBackground.opacity(0.35), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: 顶部状态

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                Circle()
                    .fill(orbTint.opacity(0.16))
                    .frame(width: 54, height: 54)
                    // 事件驱动的一次性缩放(随说话状态切换),不用 repeatForever。
                    .scaleEffect(controller.isModelSpeaking ? 1.10 : 1.0)
                    .animation(.easeInOut(duration: 0.25), value: controller.isModelSpeaking)
                if controller.phase == .connecting {
                    ProgressView().tint(orbTint)
                } else {
                    Image(systemName: orbIcon)
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(orbTint)
                        .contentTransition(.symbolEffect(.replace))
                }
            }
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(statusTitle)
                        .font(.system(.headline, design: .rounded).weight(.bold))
                        .foregroundStyle(orbTint)
                    Text(controller.activeEngine.displayName)
                        .font(.caption2.weight(.black))
                        .foregroundStyle(controller.activeEngine == .openai ? .green : .purple)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(
                            (controller.activeEngine == .openai ? Color.green : Color.purple).opacity(0.12),
                            in: Capsule()
                        )
                    if controller.injectedPinnedMemoryCount > 0 {
                        Label("已载入 \(controller.injectedPinnedMemoryCount) 条置顶记忆", systemImage: "pin.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(statusSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(.leading, 18)
        .padding(.trailing, 18 + (splitMode == .bookSideBySide ? 0 : trailingStatusClearance))
        .padding(.vertical, splitMode == .clamshellTopBottom ? 10 : 14)
    }

    /// 画面共享隐私指示胶囊：只要视觉上行开启，顶部常驻醒目红点 + 帧计数 + 一键停止按钮（≥44pt 热区）。
    private var visionPrivacyCapsule: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(Color.red)
                .frame(width: 9, height: 9)
            Image(systemName: "eye.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.red)
            Text("画面共享中 · ~1fps 768px · 已发送 \(controller.visionFramesSent) 帧")
                .font(.caption.weight(.semibold).monospacedDigit())
                .foregroundStyle(.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            Button {
                controller.stopVisionSharing()
            } label: {
                Text("停止共享")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                    .background(Color.red, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("停止共享画面")
        }
        .padding(.leading, 14)
        .padding(.trailing, 14 + trailingStatusClearance)
        .padding(.vertical, 6)
        .background(Color.red.opacity(0.10))
    }

    private func toolActivityBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().controlSize(.small)
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(Color.blue.opacity(0.09))
    }

    private func permissionGuidanceBar(_ permission: VoicePermissionGuidance.MissingPermission) -> some View {
        let card = HStack(spacing: 10) {
            Image(systemName: permission == .camera ? "camera.fill" : "mic.slash.fill")
                .font(.callout.weight(.bold))
                .foregroundStyle(.orange)
            VStack(alignment: .leading, spacing: 2) {
                Text(VoicePermissionGuidance.guidanceTitle(for: permission))
                    .font(.caption.weight(.bold))
                Text(VoicePermissionGuidance.guidanceDetail(for: permission))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 4)
            if let url = VoicePermissionGuidance.settingsURL(for: permission) {
                Button {
                    Platform.open(url)
                } label: {
                    Text("打开设置")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 34)
                        .background(Color.orange, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("kown.realtimeOpenSettings")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        return eraseView(card)
            .background(Color.orange.opacity(0.12))
    }

    private func noticeBar(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.bubble.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.orange)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                controller.notice = nil
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭提示")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.orange.opacity(0.10))
    }

    // MARK: 实时字幕

    private var captions: some View {
        ScrollViewReader { proxy in
            let scrollContent = ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if controller.rounds.isEmpty, controller.currentInput.isEmpty,
                       controller.currentOutput.isEmpty {
                        emptyHint
                    }
                    if !controller.toolLogs.isEmpty {
                        VStack(alignment: .leading, spacing: 4) {
                            ForEach(controller.toolLogs) { log in
                                Label(log.summary, systemImage: log.isError ? "exclamationmark.triangle.fill" : "wrench.and.screwdriver.fill")
                                    .font(.caption)
                                    .foregroundStyle(log.isError ? .orange : .secondary)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.platformControlBackground.opacity(0.4),
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    ForEach(controller.rounds) { round in
                        if !round.user.isEmpty { userBubble(round.user) }
                        if !round.model.isEmpty { modelBubble(round.model) }
                    }
                    if !controller.currentInput.isEmpty {
                        userBubble(controller.currentInput, live: true)
                    }
                    if !controller.currentOutput.isEmpty {
                        modelBubble(controller.currentOutput, live: true)
                    }
                    Color.clear.frame(height: 1).id("realtimeBottom")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .onChange(of: controller.rounds.count) { _, _ in scrollToBottom(proxy) }

            eraseView(scrollContent)
                .onChange(of: controller.currentInput) { _, _ in scrollToBottom(proxy) }
                .onChange(of: controller.currentOutput) { _, _ in scrollToBottom(proxy) }
        }
    }

    private var emptyHint: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(controller.phase == .connecting ? "正在建立实时连接…" : "直接开口说话，或开启画面共享边看边聊")
                .font(.callout.weight(.semibold))
            Text("支持 Gemini Live 与 OpenAI Realtime 双引擎；通话期间可随时打断、联网搜索与管理日程提醒，并自动记忆你的置顶偏好。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(Color.platformControlBackground.opacity(0.4),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func userBubble(_ text: String, live: Bool = false) -> some View {
        HStack {
            Spacer(minLength: 40)
            Text(text)
                .font(.body)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(tint.opacity(live ? 0.10 : 0.18),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    if live {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(tint.opacity(0.45),
                                          style: StrokeStyle(lineWidth: 1, dash: [4]))
                    }
                }
        }
    }

    private func modelBubble(_ text: String, live: Bool = false) -> some View {
        HStack(alignment: .top) {
            Text(text)
                .font(.body)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
                .background(Color.platformControlBackground.opacity(0.5),
                            in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(live ? Color.purple.opacity(0.30) : Color.primary.opacity(0.06),
                                      lineWidth: 1)
                }
            Spacer(minLength: 40)
        }
    }

    private func scrollToBottom(_ proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            proxy.scrollTo("realtimeBottom", anchor: .bottom)
        }
    }

    // MARK: 控制按钮

    @ViewBuilder
    private var controls: some View {
        WrappingHStack(horizontalSpacing: 10, verticalSpacing: 8) {
            switch controller.phase {
            case .idle, .connecting:
                if controller.isReconnecting {
                    actionButton("立即重连", systemImage: "arrow.clockwise", prominent: true, tint: tint) {
                        controller.reconnectNow()
                    }
                }
                actionButton("结束", systemImage: "xmark.circle.fill", role: .destructive,
                             prominent: !controller.isReconnecting, tint: .red) { endAndExit() }
                actionButton("设置", systemImage: "gearshape") { showSettings = true }

            case .live:
                actionButton(controller.micMuted ? "取消静音" : "静音",
                             systemImage: controller.micMuted ? "mic.slash.fill" : "mic.fill",
                             prominent: controller.micMuted, tint: controller.micMuted ? .orange : nil) {
                    controller.toggleMute()
                }
                actionButton(controller.isSharingVision ? "停止画面共享" : "共享画面",
                             systemImage: controller.isSharingVision ? "video.slash.fill" : "video.fill",
                             prominent: controller.isSharingVision,
                             tint: controller.isSharingVision ? .red : .blue) {
                    controller.toggleVisionSharing()
                }
                #if os(iOS)
                if controller.isSharingVision {
                    actionButton(controller.cameraFacing.switchButtonTitle,
                                 systemImage: "arrow.triangle.2.circlepath.camera") {
                        controller.switchCameraPosition()
                    }
                }
                #endif
                actionButton("设置", systemImage: "gearshape") { showSettings = true }
                actionButton("结束", systemImage: "xmark.circle.fill", role: .destructive,
                             prominent: true, tint: .red) { endAndExit() }

            case .ended:
                actionButton("返回", systemImage: "arrow.uturn.backward", prominent: true, tint: tint) {
                    onExit()
                }

            case .failed:
                actionButton("重试", systemImage: "arrow.clockwise", prominent: true, tint: tint) {
                    controller.retry()
                }
                actionButton("设置", systemImage: "gearshape") { showSettings = true }
                actionButton("返回", systemImage: "arrow.uturn.backward") { onExit() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func endAndExit() {
        controller.end()
        onExit()
    }

    @ViewBuilder
    private func actionButton(
        _ title: String,
        systemImage: String,
        role: ButtonRole? = nil,
        prominent: Bool = false,
        tint buttonTint: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        #if os(iOS)
        let isIOS = true
        #else
        let isIOS = false
        #endif
        let minHeight = RealtimeVoiceDuoLayout.controlMinHeight(for: splitMode, isIOS: isIOS)
        let button = Button(role: role, action: action) {
            Label(title, systemImage: systemImage)
                .font(.callout.weight(.semibold))
                .frame(minHeight: minHeight)
                .padding(.horizontal, 4)
                .contentShape(Rectangle())
        }
        if prominent {
            button.buttonStyle(.borderedProminent).tint(buttonTint ?? tint)
        } else {
            button.buttonStyle(.bordered).tint(buttonTint)
        }
    }

    // MARK: 状态映射

    private var orbIcon: String {
        switch controller.phase {
        case .idle, .connecting: return "bolt.horizontal"
        case .live:
            if controller.isModelSpeaking { return "speaker.wave.3.fill" }
            return controller.micMuted ? "mic.slash.fill" : "mic.fill"
        case .ended:  return "checkmark.circle.fill"
        case .failed: return "exclamationmark.triangle.fill"
        }
    }

    private var orbTint: Color {
        switch controller.phase {
        case .idle, .connecting: return tint
        case .live: return controller.isModelSpeaking ? .purple : .red
        case .ended: return .green
        case .failed: return .orange
        }
    }

    private var statusTitle: String {
        switch controller.phase {
        case .idle:       return "准备中"
        case .connecting:
            if controller.isReconnecting {
                return "重连中 (\(controller.reconnectAttempt)/\(RealtimeReconnectPolicy.maxAttempts))…"
            }
            return "连接中…"
        case .live:
            if controller.isModelSpeaking { return "对方说话…" }
            return controller.micMuted ? "已静音" : "聆听中…"
        case .ended:      return "已结束"
        case .failed:     return "出错了"
        }
    }

    private var statusSubtitle: String {
        switch controller.phase {
        case .idle:
            return "正在准备实时通道"
        case .connecting:
            let modelName = controller.activeEngine == .gemini
                ? RealtimeVoiceConfig.model
                : RealtimeVoiceConfig.openAIModel
            return "正在连接 \(controller.activeEngine.displayName)(\(modelName))"
        case .live:
            if controller.isModelSpeaking { return "开口即可随时打断" }
            return controller.micMuted ? "麦克风已静音,点「取消静音」继续" : "请说话,服务端自动判定断句"
        case .ended:
            return controller.archivedCount > 0
                ? "已把 \(controller.archivedCount) 轮对话保存为普通会话"
                : "本次没有产生可保存的对话"
        case .failed(let msg):
            return msg
        }
    }
}

// MARK: - 设置(双引擎 / 模型 / 音色 / 中转地址)

/// 实时双工的可调项：支持在 Gemini Live 与 OpenAI Realtime 双引擎间自由切换。
@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

private struct RealtimeVoiceSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var engine = RealtimeVoiceConfig.engine
    @State private var geminiModel = RealtimeVoiceConfig.model
    @State private var geminiVoice = RealtimeVoiceConfig.voiceName
    @State private var geminiWSBase = RealtimeVoiceConfig.wsBaseURL
    @State private var openAIModel = RealtimeVoiceConfig.openAIModel
    @State private var openAIVoice = RealtimeVoiceConfig.openAIVoice
    @State private var openAIWSBase = RealtimeVoiceConfig.openAIWSBaseURL

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("实时双工设置")
                .font(.headline)

            Picker("实时语音引擎", selection: $engine) {
                ForEach(RealtimeVoiceEngine.allCases) { e in
                    Text(e.displayName).tag(e)
                }
            }
            .pickerStyle(.segmented)

            if engine == .gemini {
                geminiSection
            } else {
                openAISection
            }

            Text("改动将在下次进入实时模式时生效。")
                .font(.caption2).foregroundStyle(.secondary)

            HStack {
                Spacer()
                Button("取消") { dismiss() }
                Button("保存") {
                    RealtimeVoiceConfig.engine = engine
                    RealtimeVoiceConfig.model = geminiModel.trimmingCharacters(in: .whitespacesAndNewlines)
                    RealtimeVoiceConfig.voiceName = geminiVoice.trimmingCharacters(in: .whitespacesAndNewlines)
                    RealtimeVoiceConfig.wsBaseURL = geminiWSBase.trimmingCharacters(in: .whitespacesAndNewlines)
                    RealtimeVoiceConfig.openAIModel = openAIModel.trimmingCharacters(in: .whitespacesAndNewlines)
                    RealtimeVoiceConfig.openAIVoice = openAIVoice.trimmingCharacters(in: .whitespacesAndNewlines)
                    RealtimeVoiceConfig.openAIWSBaseURL = openAIWSBase.trimmingCharacters(in: .whitespacesAndNewlines)
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(minWidth: 440)
        #endif
    }

    private var geminiSection: some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("Gemini Live 模型").font(.caption.weight(.semibold))
                    Spacer()
                    Menu("建议") {
                        ForEach(RealtimeVoiceConfig.suggestedModels, id: \.self) { m in
                            Button(m) { geminiModel = m }
                        }
                    }
                    .font(.caption)
                }
                TextField(RealtimeVoiceConfig.defaultModel, text: $geminiModel)
                    .textFieldStyle(.roundedBorder)
                Text("上行 16kHz / 下行 24kHz PCM16，支持工具调用与 ~1fps 画面共享。")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("音色").font(.caption.weight(.semibold))
                    Spacer()
                    Menu("建议") {
                        ForEach(RealtimeVoiceConfig.suggestedVoices, id: \.self) { v in
                            Button(v) { geminiVoice = v }
                        }
                    }
                    .font(.caption)
                }
                TextField(RealtimeVoiceConfig.defaultVoice, text: $geminiVoice)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("WebSocket 中转地址(可选)").font(.caption.weight(.semibold))
                TextField("留空 = 官方 wss://generativelanguage.googleapis.com", text: $geminiWSBase)
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
            }
        }
    }

    private var openAISection: some View {
        Group {
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("OpenAI Realtime 模型").font(.caption.weight(.semibold))
                    Spacer()
                    Menu("建议") {
                        ForEach(RealtimeVoiceConfig.suggestedOpenAIModels, id: \.self) { m in
                            Button(m) { openAIModel = m }
                        }
                    }
                    .font(.caption)
                }
                TextField(RealtimeVoiceConfig.defaultOpenAIModel, text: $openAIModel)
                    .textFieldStyle(.roundedBorder)
                Text("双向 24kHz PCM16，支持 server_vad 插话打断、工具调用与画面帧上行。")
                    .font(.caption2).foregroundStyle(.secondary)
            }

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("音色").font(.caption.weight(.semibold))
                    Spacer()
                    Menu("建议") {
                        ForEach(RealtimeVoiceConfig.suggestedOpenAIVoices, id: \.self) { v in
                            Button(v) { openAIVoice = v }
                        }
                    }
                    .font(.caption)
                }
                TextField(RealtimeVoiceConfig.defaultOpenAIVoice, text: $openAIVoice)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("OpenAI WS 中转地址(可选)").font(.caption.weight(.semibold))
                TextField("留空 = 官方 wss://api.openai.com/v1/realtime", text: $openAIWSBase)
                    .textFieldStyle(.roundedBorder)
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    #endif
            }
        }
    }
}
