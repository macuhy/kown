import SwiftUI

// MARK: - 双屏面对面实时同传状态机（纯值类型，可直接单测）

/// 同传双方位置：下半屏为我方（正向 0°），上半屏为对方（面对面 180° 倒置）。
enum InterpreterSide: String, Codable, Equatable, Hashable, Sendable {
    case selfSide
    case partnerSide

    var opposite: InterpreterSide {
        self == .selfSide ? .partnerSide : .selfSide
    }
}

/// 同传支持语种描述符。
struct InterpreterLanguage: Identifiable, Codable, Equatable, Hashable, Sendable {
    /// BCP-47 Locale 标识符，如 `zh-CN`、`en-US`、`ja-JP`。
    let id: String
    let displayName: String
    let nativeName: String
    let flag: String

    var locale: Locale { Locale(identifier: id) }

    static let zhCN = InterpreterLanguage(id: "zh-CN", displayName: "中文", nativeName: "简体中文", flag: "🇨🇳")
    static let enUS = InterpreterLanguage(id: "en-US", displayName: "英语", nativeName: "English", flag: "🇺🇸")
    static let jaJP = InterpreterLanguage(id: "ja-JP", displayName: "日语", nativeName: "日本語", flag: "🇯🇵")
    static let koKR = InterpreterLanguage(id: "ko-KR", displayName: "韩语", nativeName: "한국어", flag: "🇰🇷")
    static let frFR = InterpreterLanguage(id: "fr-FR", displayName: "法语", nativeName: "Français", flag: "🇫🇷")
    static let deDE = InterpreterLanguage(id: "de-DE", displayName: "德语", nativeName: "Deutsch", flag: "🇩🇪")
    static let esES = InterpreterLanguage(id: "es-ES", displayName: "西班牙语", nativeName: "Español", flag: "🇪🇸")

    static let presets: [InterpreterLanguage] = [
        .zhCN, .enUS, .jaJP, .koKR, .frFR, .deDE, .esES
    ]
}

/// 单轮双语同传记录。
struct InterpreterTurn: Identifiable, Codable, Equatable, Sendable {
    let id: UUID
    var speaker: InterpreterSide
    var sourceLanguage: InterpreterLanguage
    var targetLanguage: InterpreterLanguage
    var sourceText: String
    var translatedText: String
    var isTranslating: Bool
    var timestamp: Date

    init(id: UUID = UUID(),
         speaker: InterpreterSide,
         sourceLanguage: InterpreterLanguage,
         targetLanguage: InterpreterLanguage,
         sourceText: String,
         translatedText: String = "",
         isTranslating: Bool = false,
         timestamp: Date = Date()) {
        self.id = id
        self.speaker = speaker
        self.sourceLanguage = sourceLanguage
        self.targetLanguage = targetLanguage
        self.sourceText = sourceText
        self.translatedText = translatedText
        self.isTranslating = isTranslating
        self.timestamp = timestamp
    }
}

/// 纯函数状态机：管理双语语种对、当前发言方、180° 倒置与目标 Locale 计算。
struct DuoInterpreterSessionState: Equatable, Sendable {
    /// 中央折痕安全槽高度，与 `iPhoneDuoSpec.innerHingeSafeGutter` (24pt) 对齐。
    static let centralCreaseHeight: CGFloat = iPhoneDuoSpec.innerHingeSafeGutter

    var selfLanguage: InterpreterLanguage
    var partnerLanguage: InterpreterLanguage
    var activeSpeaker: InterpreterSide?
    var faceToFaceRotated: Bool
    var autoSpeakTranslation: Bool

    init(selfLanguage: InterpreterLanguage = .zhCN,
         partnerLanguage: InterpreterLanguage = .enUS,
         activeSpeaker: InterpreterSide? = nil,
         faceToFaceRotated: Bool = true,
         autoSpeakTranslation: Bool = true) {
        self.selfLanguage = selfLanguage
        self.partnerLanguage = partnerLanguage
        self.activeSpeaker = activeSpeaker
        self.faceToFaceRotated = faceToFaceRotated
        self.autoSpeakTranslation = autoSpeakTranslation
    }

    func sourceLanguage(for side: InterpreterSide) -> InterpreterLanguage {
        side == .selfSide ? selfLanguage : partnerLanguage
    }

    func targetLanguage(for side: InterpreterSide) -> InterpreterLanguage {
        side == .selfSide ? partnerLanguage : selfLanguage
    }

    /// 某一方按下麦克风开始说话：切换 activeSpeaker 并返回应交给 `SpeechRecognizer` 的 `Locale`。
    @discardableResult
    mutating func beginListening(side: InterpreterSide) -> Locale {
        activeSpeaker = side
        return sourceLanguage(for: side).locale
    }

    mutating func stopListening() {
        activeSpeaker = nil
    }

    /// 一键对调双方语种（不会打断旋转设置）。
    mutating func swapLanguages() {
        let tmp = selfLanguage
        selfLanguage = partnerLanguage
        partnerLanguage = tmp
    }

    /// 上半屏旋转角度：开启面对面平放模式时为 180°，否则 0°。
    var partnerRotationDegrees: Double {
        faceToFaceRotated ? 180.0 : 0.0
    }
}

// MARK: - 同传编排控制器

@MainActor
final class DuoInterpreterController: ObservableObject {
    @Published var state = DuoInterpreterSessionState()
    @Published private(set) var liveSourceText = ""
    @Published private(set) var turns: [InterpreterTurn] = []
    @Published var errorMessage: String?

    private let viewModel: AppViewModel
    private let recognizer: SpeechRecognizer
    private var translateTask: Task<Void, Never>?

    init(viewModel: AppViewModel, recognizer: SpeechRecognizer = .shared) {
        self.viewModel = viewModel
        self.recognizer = recognizer
    }

    /// 点击我方（下半屏）或对方（上半屏）麦克风：开始收音或结束并触发即时翻译。
    func toggleMic(for side: InterpreterSide) {
        if state.activeSpeaker == side {
            finishListeningAndTranslate(side: side)
            return
        }
        // 若另一侧正在录音，先平滑停止
        if state.activeSpeaker != nil {
            recognizer.stop()
            state.stopListening()
        }
        SpeechService.shared.stop()
        errorMessage = nil
        liveSourceText = ""

        let locale = state.beginListening(side: side)
        recognizer.start(locale: locale) { [weak self] partial in
            Task { @MainActor [weak self] in
                guard let self, self.state.activeSpeaker == side else { return }
                self.liveSourceText = partial
            }
        }
    }

    /// 结束当前发言方的录音并流式翻译到对端半屏。
    func finishListeningAndTranslate(side: InterpreterSide) {
        recognizer.stop()
        state.stopListening()
        let spoken = liveSourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        liveSourceText = ""
        guard !spoken.isEmpty else { return }
        translateText(spoken, from: side)
    }

    /// 直接提交文本进行翻译（便于键盘补充或无麦场景测试）。
    func translateText(_ text: String, from side: InterpreterSide) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        let srcLang = state.sourceLanguage(for: side)
        let dstLang = state.targetLanguage(for: side)
        let turn = InterpreterTurn(
            speaker: side,
            sourceLanguage: srcLang,
            targetLanguage: dstLang,
            sourceText: trimmed,
            translatedText: "",
            isTranslating: true
        )
        turns.append(turn)
        let turnID = turn.id

        let candidate = viewModel.providersForCurrentSend().panel.first(where: { !$0.kind.isCLI })
            ?? viewModel.providers.first(where: { $0.enabled && !$0.kind.isCLI })
        guard let provider = candidate else {
            markTurnError(turnID: turnID, message: "未启用可用的翻译模型，请在「设置 ▸ 模型」中启用。")
            return
        }
        let key = provider.kind.needsAPIKey ? ((try? KeychainStore.load(id: provider.id)) ?? "") : ""

        let systemPrompt = """
        You are a real-time face-to-face simultaneous interpreter.
        Translate the user's spoken utterance from \(srcLang.displayName) (\(srcLang.id)) into natural spoken \(dstLang.displayName) (\(dstLang.id)).
        Output ONLY the translation text with no quotes, no explanations, and no prefixes.
        """

        translateTask?.cancel()
        translateTask = Task { @MainActor [weak self] in
            guard let self else { return }
            let client = ProviderRegistry.client(for: provider.kind)
            var collected = ""
            do {
                for try await chunk in client.stream(
                    prompt: trimmed,
                    options: ChatOptions(systemPrompt: systemPrompt, temperature: 0.2),
                    config: provider,
                    apiKey: key
                ) {
                    if Task.isCancelled { return }
                    if case .text(let delta) = chunk {
                        collected += delta
                        self.updateTurn(turnID: turnID, translated: collected, translating: true)
                    }
                }
                let finalResult = collected.trimmingCharacters(in: .whitespacesAndNewlines)
                self.updateTurn(turnID: turnID, translated: finalResult, translating: false)
                if self.state.autoSpeakTranslation, !finalResult.isEmpty {
                    SpeechService.shared.speak(finalResult, languageCode: dstLang.id)
                }
            } catch {
                if !Task.isCancelled {
                    self.markTurnError(turnID: turnID, message: error.localizedDescription)
                }
            }
        }
    }

    func swapLanguages() {
        if state.activeSpeaker != nil {
            recognizer.stop()
            state.stopListening()
        }
        state.swapLanguages()
    }

    func clearHistory() {
        turns.removeAll()
        liveSourceText = ""
        errorMessage = nil
    }

    func shutdown() {
        translateTask?.cancel()
        translateTask = nil
        recognizer.stop()
        SpeechService.shared.stop()
        state.stopListening()
    }

    /// 供某一方半屏显示的最新一句译文（优先展示对方说给本方听的译文）。
    func latestDisplayFor(side: InterpreterSide) -> (primary: String, secondary: String, isLive: Bool) {
        if state.activeSpeaker == side {
            let text = liveSourceText.isEmpty ? "正在聆听 \(state.sourceLanguage(for: side).nativeName)…" : liveSourceText
            return (text, "松开或再次点击结束并翻译", true)
        }
        if let last = turns.last {
            if last.speaker == side.opposite {
                let primary = last.translatedText.isEmpty && last.isTranslating ? "正在同传翻译…" : last.translatedText
                return (primary, last.sourceText, last.isTranslating)
            } else {
                return (last.sourceText, last.translatedText, last.isTranslating)
            }
        }
        let hint = side == .selfSide
            ? "点击下方麦克风开始说 \(state.selfLanguage.nativeName)"
            : "Tap microphone to speak \(state.partnerLanguage.nativeName)"
        return (hint, "", false)
    }

    private func updateTurn(turnID: UUID, translated: String, translating: Bool) {
        guard let idx = turns.firstIndex(where: { $0.id == turnID }) else { return }
        turns[idx].translatedText = translated
        turns[idx].isTranslating = translating
    }

    private func markTurnError(turnID: UUID, message: String) {
        errorMessage = message
        if let idx = turns.firstIndex(where: { $0.id == turnID }) {
            turns[idx].isTranslating = false
            if turns[idx].translatedText.isEmpty {
                turns[idx].translatedText = "（翻译失败：\(message)）"
            }
        }
    }
}

// MARK: - iPhone Duo 180° 面对面双屏实时同传台

/// 针对 iPhone Duo 平放桌面面对面场景的双屏同传视图：
/// - 以中央 `24pt` 折痕槽（`iPhoneDuoSpec.innerHingeSafeGutter`）为界；
/// - 上半屏默认 180° 倒置面向对方；
/// - 下半屏正向 0° 面向自己；
/// - 各自独立语种选择器与大触控麦克风按钮，说话时自动切换 `SpeechRecognizer` Locale 并双屏实时呈现译文。
struct DuoInterpreterView: View {
    let viewModel: AppViewModel
    var onClose: (() -> Void)? = nil

    @StateObject private var controller: DuoInterpreterController
    @Environment(\.duoLayoutContext) private var duoContext

    init(viewModel: AppViewModel, onClose: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.onClose = onClose
        _controller = StateObject(wrappedValue: DuoInterpreterController(viewModel: viewModel))
    }

    var body: some View {
        VStack(spacing: 0) {
            // 上半屏：面向对方（默认 180° 倒置）
            halfScreenPane(side: .partnerSide)
                .rotationEffect(.degrees(controller.state.partnerRotationDegrees))

            // 中央 24pt 铰链折痕安全槽 + 快捷控制条
            centralCreaseBar

            // 下半屏：正向面向自己（0°）
            halfScreenPane(side: .selfSide)
        }
        .background(Color.platformWindowBackground.ignoresSafeArea())
        .onDisappear { controller.shutdown() }
    }

    /// 中央 24pt 折痕分界区（`iPhoneDuoSpec.innerHingeSafeGutter == 24`）。
    private var centralCreaseBar: some View {
        ZStack {
            Color.primary.opacity(0.06)
            HStack(spacing: 12) {
                Button {
                    controller.swapLanguages()
                } label: {
                    Label("互换语种", systemImage: "arrow.up.arrow.down")
                        .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)

                Button {
                    controller.state.faceToFaceRotated.toggle()
                } label: {
                    Label(
                        controller.state.faceToFaceRotated ? "180° 面对面" : "同向平铺",
                        systemImage: "rectangle.portrait.rotate"
                    )
                    .font(.caption2.weight(.semibold))
                }
                .buttonStyle(.plain)

                Button {
                    controller.state.autoSpeakTranslation.toggle()
                } label: {
                    Image(systemName: controller.state.autoSpeakTranslation ? "speaker.wave.2.fill" : "speaker.slash")
                        .font(.caption)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("自动播报译文")

                if !controller.turns.isEmpty {
                    Button {
                        controller.clearHistory()
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.plain)
                }

                if let onClose {
                    Button {
                        controller.shutdown()
                        onClose()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .foregroundStyle(.secondary)
        }
        .frame(height: DuoInterpreterSessionState.centralCreaseHeight)
    }

    private func halfScreenPane(side: InterpreterSide) -> some View {
        let langBinding = Binding<InterpreterLanguage>(
            get: { controller.state.sourceLanguage(for: side) },
            set: { newLang in
                if side == .selfSide {
                    controller.state.selfLanguage = newLang
                } else {
                    controller.state.partnerLanguage = newLang
                }
            }
        )
        let isListening = controller.state.activeSpeaker == side
        let accent: Color = side == .selfSide ? .blue : .indigo
        let display = controller.latestDisplayFor(side: side)

        return VStack(spacing: 12) {
            // 顶部语种选择栏
            HStack(spacing: 8) {
                Menu {
                    ForEach(InterpreterLanguage.presets) { lang in
                        Button("\(lang.flag) \(lang.displayName) · \(lang.nativeName)") {
                            langBinding.wrappedValue = lang
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Text(langBinding.wrappedValue.flag)
                        Text(langBinding.wrappedValue.nativeName)
                            .font(.subheadline.weight(.bold))
                        Image(systemName: "chevron.down")
                            .font(.caption2)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .background(accent.opacity(0.14), in: Capsule())
                }
                .menuStyle(.borderlessButton)

                Spacer()

                Text(side == .selfSide ? "我方" : "对方")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
            }

            // 大号实时同传译文展示区
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    Text(display.primary)
                        .font(.system(.title3, design: .rounded).weight(.semibold))
                        .foregroundStyle(display.isLive ? accent : .primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)

                    if !display.secondary.isEmpty {
                        Text(display.secondary)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .padding(12)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.platformControlBackground.opacity(0.55),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // 底部大触控麦克风按钮（保证 ≥ 44pt 拇指热区）
            Button {
                controller.toggleMic(for: side)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isListening ? "stop.circle.fill" : "mic.fill")
                        .font(.title3.weight(.bold))
                    Text(isListening ? "说完点击翻译" : "按此说话 · \(langBinding.wrappedValue.nativeName)")
                        .font(.callout.weight(.bold))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 46)
                .background(isListening ? Color.red : accent,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, duoContext.isOuterCompact ? 12 : 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
