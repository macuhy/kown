import SwiftUI
#if os(iOS)
import UIKit
#endif

// MARK: - 同传 / 提词期间防自动锁屏（引用计数成对管理 `isIdleTimerDisabled`）

/// 多个「需保持亮屏」的场景（同传、提词滚词）按令牌成对持有：
/// 任一持有方存在时 `UIApplication.shared.isIdleTimerDisabled = true`，最后一个释放时必定恢复 `false`，互不踩踏。
@MainActor
enum DuoScreenAwakeGuard {
    static let interpreterToken = "kown.duoInterpreter"
    static let teleprompterToken = "kown.shortVideoTeleprompter"

    private(set) static var activeTokens: Set<String> = []

    static var isHoldingAwake: Bool { !activeTokens.isEmpty }

    static func acquire(_ token: String) {
        activeTokens.insert(token)
        applyIdleTimerState()
    }

    static func release(_ token: String) {
        activeTokens.remove(token)
        applyIdleTimerState()
    }

    private static func applyIdleTimerState() {
        #if os(iOS)
        UIApplication.shared.isIdleTimerDisabled = !activeTokens.isEmpty
        #endif
    }
}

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

/// 同传物理折痕分栏方向：
/// - `.horizontalCrease`：上下半屏 + 24pt 横向折痕安全槽（竖屏及外屏默认）；
/// - `.verticalCrease`：左右并排双栏 + 24pt 纵向折痕安全槽（7.6" 内屏展开且横屏 `width > height`）。
enum DuoInterpreterSplitAxis: String, Equatable, Sendable {
    case horizontalCrease
    case verticalCrease
}

/// 纵向折痕（951×669 左右分屏）下的同传视角模式：
/// 左右分屏时不再默认把窄左栏 180° 倒置让对面的人斜着看，改为用户一键切换。
enum DuoInterpreterFacingMode: String, CaseIterable, Identifiable, Equatable, Sendable {
    /// 两人并排坐在同一侧，两栏都正向。
    case sideBySideUpright
    /// 两人分坐机身左右两端外向对坐：左栏 +90°、右栏 −90°。
    case outwardOpposed90
    /// 对方坐在正对面：左栏 180° 倒置。
    case faceToFace180

    var id: String { rawValue }

    var title: String {
        switch self {
        case .sideBySideUpright: return "并坐正向"
        case .outwardOpposed90:  return "左右对坐 ±90°"
        case .faceToFace180:     return "对面 180°"
        }
    }

    var symbol: String {
        switch self {
        case .sideBySideUpright: return "person.2.fill"
        case .outwardOpposed90:  return "arrow.left.and.right.circle"
        case .faceToFace180:     return "rectangle.portrait.rotate"
        }
    }
}

/// 上下半屏（横向折痕）分配结果：上半屏对方、下半屏我方，中间为折痕带。
struct DuoInterpreterCreaseLayout: Equatable, Sendable {
    let partnerExtent: CGFloat
    let creaseThickness: CGFloat
    let selfExtent: CGFloat
    /// 折痕中心线相对容器起点的偏移。
    var creaseCenter: CGFloat { partnerExtent + creaseThickness / 2 }
}

/// 纯函数状态机：管理双语语种对、当前发言方、180° 倒置、折痕方向与安全避让计算。
struct DuoInterpreterSessionState: Equatable, Sendable {
    /// 中央折痕安全槽厚度，与 `iPhoneDuoSpec.innerHingeSafeGutter` (24pt) 对齐。
    static let centralCreaseHeight: CGFloat = iPhoneDuoSpec.innerHingeSafeGutter
    /// 横屏纵向折痕安全槽宽度，同样与 24pt 物理折痕区对齐。
    static let centralCreaseWidth: CGFloat = iPhoneDuoSpec.innerHingeSafeGutter
    /// 同传所有交互按钮与语种切换项的最小触控热区（≥ 44×44pt）。
    static let minimumControlTouchTarget: CGFloat = iPhoneDuoChromeMetrics.minimumTouchTarget

    var selfLanguage: InterpreterLanguage
    var partnerLanguage: InterpreterLanguage
    var activeSpeaker: InterpreterSide?
    var faceToFaceRotated: Bool
    var autoSpeakTranslation: Bool
    /// 纵向折痕（左右分屏）下的视角模式，默认并坐正向。
    var verticalFacingMode: DuoInterpreterFacingMode

    init(selfLanguage: InterpreterLanguage = .zhCN,
         partnerLanguage: InterpreterLanguage = .enUS,
         activeSpeaker: InterpreterSide? = nil,
         faceToFaceRotated: Bool = true,
         autoSpeakTranslation: Bool = true,
         verticalFacingMode: DuoInterpreterFacingMode = .sideBySideUpright) {
        self.selfLanguage = selfLanguage
        self.partnerLanguage = partnerLanguage
        self.activeSpeaker = activeSpeaker
        self.faceToFaceRotated = faceToFaceRotated
        self.autoSpeakTranslation = autoSpeakTranslation
        self.verticalFacingMode = verticalFacingMode
    }

    /// 外屏 / 普通单屏无物理折痕时的轻量分隔条厚度。
    static let flatDividerThickness: CGFloat = 1
    /// 半屏最小可读高度（折痕中线对齐时的夹取下限）。
    static let minimumPaneExtent: CGFloat = 150

    /// 仅 7.6" 内屏展开态绘制 24pt 物理折痕禁区；外屏 / 普通单屏手机只画 1pt 分隔条，把垂直高度还给译文区。
    static func usesPhysicalCrease(posture: DuoDisplayPosture) -> Bool {
        posture == .innerUnfolded
    }

    static func creaseThickness(posture: DuoDisplayPosture) -> CGFloat {
        usesPhysicalCrease(posture: posture) ? centralCreaseHeight : flatDividerThickness
    }

    /// 半屏内容间距：外屏紧凑 8pt，内屏 10pt。
    static func paneContentSpacing(posture: DuoDisplayPosture) -> CGFloat {
        usesPhysicalCrease(posture: posture) ? 10 : 8
    }

    /// 某一侧半屏的旋转角度：
    /// - 横向折痕（上下分屏）：对方上半屏开启面对面时 180°，我方始终 0°；
    /// - 纵向折痕（左右分屏）：按视角模式切换，并坐正向 0° / 左右外向对坐 ±90° / 对面 180°。
    static func paneRotationDegrees(
        side: InterpreterSide,
        splitAxis: DuoInterpreterSplitAxis,
        faceToFaceRotated: Bool,
        verticalFacingMode: DuoInterpreterFacingMode
    ) -> Double {
        switch splitAxis {
        case .horizontalCrease:
            return side == .partnerSide && faceToFaceRotated ? 180 : 0
        case .verticalCrease:
            switch verticalFacingMode {
            case .sideBySideUpright:
                return 0
            case .outwardOpposed90:
                return side == .partnerSide ? 90 : -90
            case .faceToFace180:
                return side == .partnerSide ? 180 : 0
            }
        }
    }

    func paneRotationDegrees(side: InterpreterSide, splitAxis: DuoInterpreterSplitAxis) -> Double {
        Self.paneRotationDegrees(
            side: side,
            splitAxis: splitAxis,
            faceToFaceRotated: faceToFaceRotated,
            verticalFacingMode: verticalFacingMode
        )
    }

    /// 横向折痕上下分屏：把折痕带中心对齐窗口真实物理中线（而不是容器局部中线）。
    /// - Parameters:
    ///   - containerExtent: 同传视图可用高度。
    ///   - containerOriginInWindow: 同传视图顶边在窗口 `.global` 坐标中的位置。
    ///   - windowMidline: 物理屏幕中线在窗口坐标中的位置；未知时传 `nil`，退回容器局部中线。
    static func creaseLayout(
        containerExtent: CGFloat,
        containerOriginInWindow: CGFloat,
        windowMidline: CGFloat?,
        creaseThickness: CGFloat,
        minimumPaneExtent: CGFloat = minimumPaneExtent
    ) -> DuoInterpreterCreaseLayout {
        guard containerExtent.isFinite, containerExtent > 0 else {
            return DuoInterpreterCreaseLayout(partnerExtent: 0, creaseThickness: 0, selfExtent: 0)
        }
        let thickness = min(max(0, creaseThickness.isFinite ? creaseThickness : 0), containerExtent)
        let localMid = containerExtent / 2
        var center = localMid
        if let windowMidline, windowMidline.isFinite, containerOriginInWindow.isFinite {
            let candidate = windowMidline - containerOriginInWindow
            let lower = minimumPaneExtent + thickness / 2
            let upper = containerExtent - minimumPaneExtent - thickness / 2
            if lower <= upper {
                center = min(max(candidate, lower), upper)
            }
        }
        let partner = max(0, (center - thickness / 2).rounded())
        let selfExtent = max(0, containerExtent - partner - thickness)
        return DuoInterpreterCreaseLayout(partnerExtent: partner, creaseThickness: thickness, selfExtent: selfExtent)
    }

    /// 根据视口度量换算物理屏幕中线在窗口坐标的位置（度量缺失时返回 `nil`）。
    static func windowMidline(viewport: DuoViewportMetrics) -> CGFloat? {
        guard viewport.size.height.isFinite, viewport.size.height > 0 else { return nil }
        return viewport.fullViewportGlobalOriginY + viewport.size.height / 2
    }

    /// 纵向折痕（左右分屏）时顶部引导文案。
    static let verticalCreaseGuideText = "横转机身可进入上下对坐同传 · 当前支持并坐正向 / 左右外向对坐 ±90° / 180° 视角切换"

    /// 判定同传折痕方向：仅当处于 7.6" 内屏展开且横屏（`width > height`）时切换左右并排纵向折痕布局。
    static func resolveSplitAxis(
        posture: DuoDisplayPosture,
        containerSize: CGSize
    ) -> DuoInterpreterSplitAxis {
        guard posture == .innerUnfolded,
              containerSize.width.isFinite,
              containerSize.height.isFinite,
              containerSize.width > 0,
              containerSize.height > 0,
              containerSize.width > containerSize.height else {
            return .horizontalCrease
        }
        return .verticalCrease
    }

    /// 计算 `partnerSide` 靠近物理屏幕顶缘（灵动岛 / Sheet 顶部拖动条）一侧的安全避让内边距。
    /// 旋转 180° 时该边距作用于未旋转坐标系的 `.bottom`（旋转后即处于屏幕顶缘），避免大麦克风按钮碰撞灵动岛或拖动条。
    static func partnerTopEdgeSafePadding(isRotated180: Bool, isIOS: Bool) -> CGFloat {
        if isRotated180 {
            return isIOS ? 32 : 24
        }
        return isIOS ? 18 : 12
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
/// - 以中央纯视觉 `24pt` 物理折痕安全槽（`iPhoneDuoSpec.innerHingeSafeGutter`）为界，槽内零交互按钮；
/// - 竖屏采用上下半屏 + 横向 24pt 折痕槽，7.6" 内屏横屏自动切换左右并排 + 纵向 24pt 折痕槽；
/// - 对方半屏默认 180° 倒置并预留顶缘（灵动岛 / Sheet 拖动条）安全避让边距，使用内联 `>= 44pt` 语种快捷条避免原生 Menu 倒置弹出；
/// - 我方半屏承载专属控制工具栏（互换语种 / 180° 面对面 / 自动播报 / 清空 / 关闭），每颗按钮均满足 `>= 44×44pt` 热区并自适应 Dynamic Type。
struct DuoInterpreterView: View {
    let viewModel: AppViewModel
    var onClose: (() -> Void)? = nil

    @StateObject private var controller: DuoInterpreterController
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var viewportMetrics
    @Environment(\.colorScheme) private var colorScheme

    init(viewModel: AppViewModel, onClose: (() -> Void)? = nil) {
        self.viewModel = viewModel
        self.onClose = onClose
        _controller = StateObject(wrappedValue: DuoInterpreterController(viewModel: viewModel))
    }

    var body: some View {
        GeometryReader { proxy in
            let measuredSize = proxy.size.width > 0 && proxy.size.height > 0
                ? proxy.size
                : duoContext.containerSize
            let splitAxis = DuoInterpreterSessionState.resolveSplitAxis(
                posture: duoContext.posture,
                containerSize: measuredSize
            )
            let crease = DuoInterpreterSessionState.creaseThickness(posture: duoContext.posture)

            Group {
                if splitAxis == .verticalCrease {
                    verticalCreaseLayout(size: measuredSize, crease: crease)
                } else {
                    let layout = DuoInterpreterSessionState.creaseLayout(
                        containerExtent: measuredSize.height,
                        containerOriginInWindow: proxy.frame(in: .global).minY,
                        // 仅真实物理折痕需对齐窗口中线；外屏无折痕按容器局部中线均分。
                        windowMidline: DuoInterpreterSessionState.usesPhysicalCrease(posture: duoContext.posture)
                            ? DuoInterpreterSessionState.windowMidline(viewport: viewportMetrics)
                            : nil,
                        creaseThickness: crease
                    )
                    VStack(spacing: 0) {
                        rotatedPane(side: .partnerSide, splitAxis: splitAxis,
                                    size: CGSize(width: measuredSize.width, height: layout.partnerExtent))
                        centralCreaseBar(axis: .horizontalCrease, thickness: layout.creaseThickness)
                        rotatedPane(side: .selfSide, splitAxis: splitAxis,
                                    size: CGSize(width: measuredSize.width, height: layout.selfExtent))
                    }
                }
            }
            .frame(width: measuredSize.width, height: measuredSize.height)
            .kownEraseToAnyView()
        }
        .background(Color.platformWindowBackground.ignoresSafeArea())
        .onAppear { DuoScreenAwakeGuard.acquire(DuoScreenAwakeGuard.interpreterToken) }
        .onDisappear {
            controller.shutdown()
            DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.interpreterToken)
        }
        .interactiveDismissDisabled(true)
        .kownEraseToAnyView()
    }

    /// 纵向折痕（951×669 左右分屏）：顶部轻巧引导 + 视角模式切换，左右两栏按模式旋转。
    private func verticalCreaseLayout(size: CGSize, crease: CGFloat) -> AnyView {
        let guideHeight: CGFloat = 52
        let paneHeight = max(0, size.height - guideHeight)
        let paneWidths = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(totalWidth: size.width, hingeGutter: crease)
        return VStack(spacing: 0) {
            verticalFacingGuide
                .frame(height: guideHeight)
            HStack(spacing: 0) {
                rotatedPane(side: .partnerSide, splitAxis: .verticalCrease,
                            size: CGSize(width: paneWidths.chatWidth, height: paneHeight))
                centralCreaseBar(axis: .verticalCrease, thickness: crease)
                rotatedPane(side: .selfSide, splitAxis: .verticalCrease,
                            size: CGSize(width: paneWidths.workbenchWidth, height: paneHeight))
            }
            .frame(height: paneHeight)
        }
        .kownEraseToAnyView()
    }

    /// 顶部引导条：提示横转机身进入上下对坐，并提供一键视角模式切换（每项 ≥ 44pt）。
    private var verticalFacingGuide: some View {
        let minTouch = DuoInterpreterSessionState.minimumControlTouchTarget
        return HStack(spacing: 8) {
            Image(systemName: "rotate.right")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            Text(DuoInterpreterSessionState.verticalCreaseGuideText)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .minimumScaleFactor(0.85)
            Spacer(minLength: 4)
            HStack(spacing: 4) {
                ForEach(DuoInterpreterFacingMode.allCases) { mode in
                    let selected = controller.state.verticalFacingMode == mode
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            controller.state.verticalFacingMode = mode
                        }
                    } label: {
                        Label(mode.title, systemImage: mode.symbol)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .padding(.horizontal, 10)
                            .frame(minHeight: minTouch)
                            .background(selected ? Color.blue : Color.platformControlBackground.opacity(0.75), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("kown.duoInterpreter.facingMode.\(mode.rawValue)")
                }
            }
            .fixedSize()
        }
        .padding(.horizontal, 14)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.duoInterpreter.verticalFacingGuide")
        .kownEraseToAnyView()
    }

    /// 按侧与折痕轴向旋转半屏：±90° 时先按交换后的宽高排版再旋转，保证旋转后正好铺满原半屏不溢出。
    private func rotatedPane(side: InterpreterSide, splitAxis: DuoInterpreterSplitAxis, size: CGSize) -> AnyView {
        let degrees = controller.state.paneRotationDegrees(side: side, splitAxis: splitAxis)
        let isQuarterTurn = abs(degrees.truncatingRemainder(dividingBy: 180)) == 90
        let layoutSize = isQuarterTurn ? CGSize(width: size.height, height: size.width) : size
        return halfScreenPane(side: side, splitAxis: splitAxis, rotationDegrees: degrees)
            .frame(width: max(0, layoutSize.width), height: max(0, layoutSize.height))
            .rotationEffect(.degrees(degrees))
            .frame(width: max(0, size.width), height: max(0, size.height))
            .clipped()
            .kownEraseToAnyView()
    }

    /// 中央分隔带：内屏展开为 24pt 物理折痕禁区（纯展示、零交互按钮）；外屏 / 普通单屏为 1pt 分隔条。
    private func centralCreaseBar(axis: DuoInterpreterSplitAxis, thickness: CGFloat) -> some View {
        let isVertical = axis == .verticalCrease
        let isPhysical = thickness > DuoInterpreterSessionState.flatDividerThickness
        let gradient = LinearGradient(
            colors: [
                Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.025),
                Color.primary.opacity(colorScheme == .dark ? 0.13 : 0.065),
                Color.primary.opacity(colorScheme == .dark ? 0.05 : 0.025)
            ],
            startPoint: isVertical ? .leading : .top,
            endPoint: isVertical ? .trailing : .bottom
        )

        return ZStack {
            if isPhysical {
                Rectangle().fill(gradient)
                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.22 : 0.12))
                    .frame(width: isVertical ? 1 : nil, height: isVertical ? nil : 1)
                    .padding(isVertical ? .vertical : .horizontal, 18)
            } else {
                Rectangle()
                    .fill(Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.10))
            }
        }
        .frame(
            width: isVertical ? thickness : nil,
            height: isVertical ? nil : thickness
        )
        .frame(
            maxWidth: isVertical ? thickness : .infinity,
            maxHeight: isVertical ? .infinity : thickness
        )
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .accessibilityIdentifier("kown.duoInterpreterCreaseBar")
    }

    /// 我方半屏专属控制工具栏：承载全部 5 颗控制按钮，每颗按钮严格满足 `>= 44×44pt` 热区并支持 Dynamic Type。
    private func selfControlToolbar(splitAxis: DuoInterpreterSplitAxis) -> some View {
        let minTouch = DuoInterpreterSessionState.minimumControlTouchTarget
        let swapSymbol = splitAxis == .verticalCrease ? "arrow.left.arrow.right" : "arrow.up.arrow.down"

        return HStack(spacing: 6) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    Button {
                        controller.swapLanguages()
                    } label: {
                        Label("互换语种", systemImage: swapSymbol)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 12)
                            .frame(minWidth: minTouch, minHeight: minTouch)
                            .background(Color.platformControlBackground.opacity(0.75), in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("kown.duoInterpreter.swapLanguages")

                    if splitAxis == .horizontalCrease {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            controller.state.faceToFaceRotated.toggle()
                        }
                    } label: {
                        Label(
                            controller.state.faceToFaceRotated ? "180° 面对面" : "同向平铺",
                            systemImage: "rectangle.portrait.rotate"
                        )
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                        .foregroundStyle(controller.state.faceToFaceRotated ? Color.blue : Color.primary)
                        .padding(.horizontal, 12)
                        .frame(minWidth: minTouch, minHeight: minTouch)
                        .background(
                            controller.state.faceToFaceRotated
                                ? Color.blue.opacity(0.14)
                                : Color.platformControlBackground.opacity(0.75),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("kown.duoInterpreter.toggleRotation")
                    }

                    Button {
                        controller.state.autoSpeakTranslation.toggle()
                    } label: {
                        Image(systemName: controller.state.autoSpeakTranslation ? "speaker.wave.2.fill" : "speaker.slash")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(controller.state.autoSpeakTranslation ? Color.blue : Color.secondary)
                            .frame(minWidth: minTouch, minHeight: minTouch)
                            .background(
                                controller.state.autoSpeakTranslation
                                    ? Color.blue.opacity(0.14)
                                    : Color.platformControlBackground.opacity(0.75),
                                in: Circle()
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(controller.state.autoSpeakTranslation ? "已开启自动播报译文" : "已关闭自动播报译文")
                    .accessibilityIdentifier("kown.duoInterpreter.toggleAutoSpeak")

                    Button {
                        controller.clearHistory()
                    } label: {
                        Image(systemName: "trash")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(controller.turns.isEmpty ? Color.secondary.opacity(0.45) : Color.secondary)
                            .frame(minWidth: minTouch, minHeight: minTouch)
                            .background(Color.platformControlBackground.opacity(0.75), in: Circle())
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(controller.turns.isEmpty)
                    .accessibilityLabel("清空同传记录")
                    .accessibilityIdentifier("kown.duoInterpreter.clearHistory")
                }
                .padding(.vertical, 1)
            }

            if let onClose {
                Button {
                    controller.shutdown()
                    DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.interpreterToken)
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(minWidth: minTouch, minHeight: minTouch)
                        .background(Color.platformControlBackground.opacity(0.85), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭双屏同传")
                .accessibilityIdentifier("kown.duoInterpreter.close")
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.duoInterpreter.selfToolbar")
    }

    /// 对方半屏内联语种快捷切换条（每项 `>= 44pt` 高，完全避免原生 `Menu` 在 180° 旋转子树中倒置弹出）。
    private func partnerInlineLanguageStrip(
        selection: Binding<InterpreterLanguage>,
        accent: Color
    ) -> some View {
        let minTouch = DuoInterpreterSessionState.minimumControlTouchTarget
        return ScrollViewReader { scrollProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(InterpreterLanguage.presets) { lang in
                        let isSelected = selection.wrappedValue.id == lang.id
                        Button {
                            withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                selection.wrappedValue = lang
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Text(lang.flag)
                                Text(lang.nativeName)
                                    .font(.subheadline.weight(isSelected ? .bold : .medium))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(isSelected ? Color.white : Color.primary)
                            .padding(.horizontal, 12)
                            .frame(minWidth: minTouch, minHeight: minTouch)
                            .background(
                                isSelected ? accent : Color.platformControlBackground.opacity(0.75),
                                in: Capsule()
                            )
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .id(lang.id)
                        .accessibilityLabel("\(lang.displayName) \(lang.nativeName)")
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                        .accessibilityIdentifier("kown.duoInterpreter.partnerLang.\(lang.id)")
                    }
                }
                .padding(.vertical, 1)
            }
            .onChange(of: selection.wrappedValue.id) { _, newID in
                withAnimation(.easeInOut(duration: 0.2)) {
                    scrollProxy.scrollTo(newID, anchor: .center)
                }
            }
        }
        .accessibilityIdentifier("kown.duoInterpreter.partnerLanguageStrip")
    }

    private func halfScreenPane(side: InterpreterSide, splitAxis: DuoInterpreterSplitAxis, rotationDegrees: Double) -> some View {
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
        let minTouch = DuoInterpreterSessionState.minimumControlTouchTarget
        // 只有真正 180° 倒置时，未旋转坐标系的 `.bottom` 才会落到物理屏幕顶缘。
        let isPartnerRotated180 = side == .partnerSide && abs(rotationDegrees) == 180
        // 外屏无物理折痕：贴近 1pt 分隔条一侧收紧为 6pt，把垂直高度还给译文区。
        let creaseAdjacentPadding: CGFloat = !duoContext.isInnerUnfolded ? 6 : 12
        #if os(iOS)
        let isIOS = true
        #else
        let isIOS = false
        #endif
        let partnerTopEdgePadding = DuoInterpreterSessionState.partnerTopEdgeSafePadding(
            isRotated180: isPartnerRotated180,
            isIOS: isIOS
        )

        let topPadding: CGFloat
        let bottomPadding: CGFloat
        if side == .partnerSide {
            // 旋转 180° 时，未旋转坐标系的 `.bottom` 会落到物理屏幕顶缘（灵动岛 / Sheet 顶部拖动条），在此施加充足安全避让边距。
            topPadding = isPartnerRotated180 ? creaseAdjacentPadding : partnerTopEdgePadding
            bottomPadding = isPartnerRotated180 ? partnerTopEdgePadding : creaseAdjacentPadding
        } else {
            topPadding = creaseAdjacentPadding
            bottomPadding = 12
        }

        return VStack(spacing: DuoInterpreterSessionState.paneContentSpacing(posture: duoContext.posture)) {
            if side == .selfSide {
                selfControlToolbar(splitAxis: splitAxis)
            }

            // 语种选择栏：我方使用正向 0° Menu（>= 44pt），对方使用内联 >= 44pt 快捷条彻底规避 180° Menu 倒置问题。
            HStack(spacing: 8) {
                if side == .selfSide {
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
                                .lineLimit(1)
                            Image(systemName: "chevron.down")
                                .font(.caption2)
                        }
                        .padding(.horizontal, 12)
                        .frame(minHeight: minTouch)
                        .background(accent.opacity(0.14), in: Capsule())
                        .contentShape(Capsule())
                    }
                    #if os(macOS)
                    .menuStyle(.borderlessButton)
                    #else
                    .buttonStyle(.plain)
                    #endif
                    .accessibilityIdentifier("kown.duoInterpreter.selfLanguageMenu")

                    Spacer(minLength: 4)
                } else {
                    partnerInlineLanguageStrip(selection: langBinding, accent: accent)
                }

                Text(side == .selfSide ? "我方" : "对方")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .fixedSize(horizontal: true, vertical: false)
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

            // 底部大触控麦克风按钮（保证 ≥ 46pt 拇指热区）
            Button {
                controller.toggleMic(for: side)
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: isListening ? "stop.circle.fill" : "mic.fill")
                        .font(.title3.weight(.bold))
                    Text(isListening ? "说完点击翻译" : "按此说话 · \(langBinding.wrappedValue.nativeName)")
                        .font(.callout.weight(.bold))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(maxWidth: .infinity, minHeight: max(46, minTouch))
                .background(isListening ? Color.red : accent,
                            in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("kown.duoInterpreter.mic.\(side.rawValue)")
        }
        .padding(.horizontal, duoContext.isOuterCompact ? 12 : 18)
        .padding(.top, topPadding)
        .padding(.bottom, bottomPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}
