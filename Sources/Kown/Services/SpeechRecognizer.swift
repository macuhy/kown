import Foundation
import Speech
import AVFoundation

/// 语音听写(STT)。麦克风 + `SFSpeechRecognizer`，支持动态多语种 `Locale` 切换，边说边出文字。
///
/// **不能标 `@MainActor`**:Speech / TCC 权限 / 音频 tap 的回调都在后台线程触发,
/// 若闭包被推断成 MainActor 隔离,Swift 6 运行时会在后台线程做执行器断言 → SIGTRAP 崩溃。
/// 所以本类不隔离到 MainActor;`@Published` 的变更统一派发回主线程,音频 tap 只碰局部 request。
final class SpeechRecognizer: NSObject, ObservableObject, @unchecked Sendable {
    @MainActor static let shared = SpeechRecognizer()

    /// 同传与多语种听写常用语种清单。
    static let defaultLocaleIdentifier = "zh-CN"

    @Published private(set) var isRecording = false
    @Published private(set) var currentLocale: Locale = Locale(identifier: SpeechRecognizer.defaultLocaleIdentifier)
    @Published var lastError: String?

    private let lock = NSLock()
    private var recognizer: SFSpeechRecognizer? = SFSpeechRecognizer(
        locale: Locale(identifier: SpeechRecognizer.defaultLocaleIdentifier)
    ) ?? SFSpeechRecognizer()
    private let audioEngine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var onPartial: ((String) -> Void)?

    var isAvailable: Bool {
        lock.lock()
        let ok = recognizer?.isAvailable ?? false
        lock.unlock()
        return ok
    }

    /// 归一化 BCP-47 Locale 标识符（如 `zh_cn` → `zh-CN`）。
    static func normalizedLocaleIdentifier(_ raw: String) -> String {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "_", with: "-")
        guard !trimmed.isEmpty else { return defaultLocaleIdentifier }
        let parts = trimmed.split(separator: "-")
        if parts.count == 2 {
            return "\(parts[0].lowercased())-\(parts[1].uppercased())"
        }
        return trimmed
    }

    /// 为指定 Locale 创建对应的 `SFSpeechRecognizer`（若系统不支持则安全回退默认识别器）。
    static func makeRecognizer(for locale: Locale) -> SFSpeechRecognizer? {
        SFSpeechRecognizer(locale: locale) ?? SFSpeechRecognizer()
    }

    /// 动态切换识别语种 `Locale`。若正在录音则先平稳停录再重建识别器。
    func setLocale(_ locale: Locale) {
        let normalized = Locale(identifier: Self.normalizedLocaleIdentifier(locale.identifier))
        let nextRecognizer = Self.makeRecognizer(for: normalized)
        lock.lock()
        let wasRecording = isRecording
        recognizer = nextRecognizer
        lock.unlock()
        if wasRecording {
            stop()
        }
        onMain { [weak self] in
            self?.currentLocale = normalized
        }
    }

    private func onMain(_ block: @escaping @Sendable () -> Void) {
        if Thread.isMainThread { block() } else { DispatchQueue.main.async(execute: block) }
    }

    /// 切换:正在录就停,否则申请权限后开始(保持既有接口 100% 兼容)。
    func toggle(onPartial: @escaping (String) -> Void) {
        if isRecording { stop() } else { start(onPartial: onPartial) }
    }

    /// 指定语种开始听写（用于双屏面对面实时同传按说话方瞬切 Locale）。
    func start(locale: Locale, onPartial: @escaping (String) -> Void) {
        setLocale(locale)
        start(onPartial: onPartial)
    }

    func start(onPartial: @escaping (String) -> Void) {
        self.onPartial = onPartial
        onMain { [weak self] in self?.lastError = nil }
        // 权限回调在后台线程 → 全部切回主线程再动引擎 / 状态
        requestAuthorization { [weak self] granted, message in
            DispatchQueue.main.async {
                guard let self else { return }
                guard granted else {
                    self.lastError = message ?? "麦克风 / 语音识别权限被拒绝"
                    return
                }
                do {
                    try self.beginRecording()
                    self.isRecording = true
                } catch {
                    self.lastError = "无法开始录音: \(error.localizedDescription)"
                    self.teardown()
                }
            }
        }
    }

    func stop() {
        onMain { [weak self] in
            guard let self else { return }
            if self.audioEngine.isRunning { self.audioEngine.stop() }
            // 无条件摘 tap:即使引擎没在跑(上次 start 抛错),tap 也可能还挂着。
            self.audioEngine.inputNode.removeTap(onBus: 0)
            self.request?.endAudio()
            self.task?.finish()
            self.teardown()
            self.isRecording = false
        }
    }

    // MARK: - 录音(在主线程调用)

    private func beginRecording() throws {
        task?.cancel()
        task = nil

        // 防御:无论之前是什么状态,先停引擎、摘掉可能残留的 tap。
        // installTap 在同一 bus 上重复安装会抛 NSException("nullptr == Tap()") → 整个 App 崩溃。
        // 上一次 audioEngine.start() 抛错时 tap 已装但 teardown() 不摘,下一次就会撞上这条路径。
        if audioEngine.isRunning { audioEngine.stop() }
        audioEngine.inputNode.removeTap(onBus: 0)

        #if os(iOS)
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(.record, mode: .measurement, options: .duckOthers)
        try session.setActive(true, options: .notifyOthersOnDeactivation)
        #endif

        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        self.request = req

        let inputNode = audioEngine.inputNode
        let format = inputNode.outputFormat(forBus: 0)
        // macOS 上输入设备未就绪 / 没有麦克风时,format 可能是 0Hz、0 声道,
        // installTap 会抛 NSException("IsFormatSampleRateAndChannelCountValid") → 崩溃。提前拦掉。
        guard format.sampleRate > 0, format.channelCount > 0 else {
            throw NSError(domain: "Kown.SpeechRecognizer", code: -1,
                          userInfo: [NSLocalizedDescriptionKey: "音频输入设备不可用,请检查麦克风"])
        }
        // tap 在音频线程回调:只 append 局部 req(线程安全),不碰 self,避免隔离断言。
        inputNode.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            req.append(buffer)
        }

        audioEngine.prepare()
        try audioEngine.start()

        lock.lock()
        let activeRecognizer = recognizer
        lock.unlock()

        task = activeRecognizer?.recognitionTask(with: req) { [weak self] result, error in
            guard let self else { return }
            if let result {
                let text = result.bestTranscription.formattedString
                self.onMain { [weak self] in self?.onPartial?(text) }
            }
            if error != nil || (result?.isFinal ?? false) {
                self.stop()
            }
        }
    }

    private func teardown() {
        request = nil
        task = nil
        #if os(iOS)
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        #endif
    }

    // MARK: - 权限(回调在后台线程,闭包非隔离)

    private func requestAuthorization(_ completion: @escaping @Sendable (Bool, String?) -> Void) {
        SFSpeechRecognizer.requestAuthorization { status in
            guard status == .authorized else {
                completion(false, "请在系统设置里允许 Kown 使用语音识别")
                return
            }
            Self.requestMic { granted in
                completion(granted, granted ? nil : "请在系统设置里允许 Kown 使用麦克风")
            }
        }
    }

    private static func requestMic(_ completion: @escaping @Sendable (Bool) -> Void) {
        #if os(iOS)
        if #available(iOS 17.0, *) {
            AVAudioApplication.requestRecordPermission { completion($0) }
        } else {
            AVAudioSession.sharedInstance().requestRecordPermission { completion($0) }
        }
        #else
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized: completion(true)
        case .notDetermined: AVCaptureDevice.requestAccess(for: .audio) { completion($0) }
        default: completion(false)
        }
        #endif
    }
}
