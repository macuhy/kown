import UIKit
import Observation

// MARK: - 配置(主 app 经 App Group 写入)

/// 主 app `KeyboardConfigBridge` 写入 App Group UserDefaults 的精简 provider 配置。
/// 字段必须与主 app 侧 `KeyboardConfigBridge.Payload` 保持一致(JSON 编码)。
struct KeyboardProviderConfig: Codable, Sendable {
    var name: String
    /// "openAICompatible" / "anthropic"
    var kind: String
    var baseURL: String
    var apiKey: String
    var model: String

    var isAnthropic: Bool { kind == "anthropic" }
}

/// 主 app `SkillsStore` 经 `KeyboardConfigBridge` 写入 App Group 的自定义技能快照。
/// 字段必须与 `Sources/Kown/Services/KeyboardConfigBridge.swift` 中的 `KeyboardSkillSnapshot` 一致。
struct KeyboardSkillItem: Codable, Identifiable, Equatable, Sendable {
    let id: UUID
    var name: String
    var summary: String
    var instructions: String
    var icon: String

    var effectiveSystemPrompt: String {
        "\(instructions)\n\n[AI 键盘输出约束] 直接输出可插入或发送的最终文字，不要附加寒暄、解释或多余标记。"
    }
}

/// 键盘扩展侧读取配置。注意:未授予「完全访问」时,键盘进程访问不到 App Group 容器,
/// 这里会直接读不到 —— UI 层先判 hasFullAccess 再判配置。
enum KeyboardConfigStore {
    static let appGroupID = "group.com.xiaobo.kown"
    static let configKey = "kown.keyboard.provider.v1"
    static let skillsKey = "kown.keyboard.skills.v1"

    static func load() -> KeyboardProviderConfig? {
        guard let ud = UserDefaults(suiteName: appGroupID),
              let data = ud.data(forKey: configKey),
              let cfg = try? JSONDecoder().decode(KeyboardProviderConfig.self, from: data),
              !cfg.apiKey.isEmpty, !cfg.baseURL.isEmpty, !cfg.model.isEmpty
        else { return nil }
        return cfg
    }

    static func loadSkills() -> [KeyboardSkillItem] {
        guard let ud = UserDefaults(suiteName: appGroupID),
              let data = ud.data(forKey: skillsKey),
              let items = try? JSONDecoder().decode([KeyboardSkillItem].self, from: data)
        else { return [] }
        return items.filter {
            !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                && !$0.instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }
}

// MARK: - 操作

/// 键盘顶部一排 AI 操作:对「正在输入的文字」做的事,不是打字按键。
enum KeyboardAction: String, CaseIterable, Identifiable, Sendable {
    case polish
    case translate
    case reply
    case formal
    case casual

    var id: String { rawValue }

    var label: String {
        switch self {
        case .polish:    return "润色"
        case .translate: return "翻译"
        case .reply:     return "回复建议"
        case .formal:    return "转正式"
        case .casual:    return "转口语"
        }
    }

    var icon: String {
        switch self {
        case .polish:    return "wand.and.stars"
        case .translate: return "globe.asia.australia"
        case .reply:     return "arrowshape.turn.up.left"
        case .formal:    return "briefcase"
        case .casual:    return "bubble.left.and.bubble.right"
        }
    }

    var systemPrompt: String {
        switch self {
        case .polish:
            return "你是文字润色助手。把用户给的文字改得更通顺、自然、有表达力,保持原意、原语言和大致篇幅。只输出润色后的文字,不要任何解释或前后缀。"
        case .translate:
            return "你是翻译助手。在中文与英文之间智能互译:输入主要是中文就译成地道英文,主要是英文就译成地道简体中文。只输出译文本身,不加任何解释。"
        case .reply:
            return "你是回复建议助手。用户给的是别人发来的消息或一段对话上下文;若上下文以「我:」「对方:」标注发言人,「我」就是用户本人,请针对对方最新的发言、延续「我」此前的语气拟回复。OCR 来源可能有少量错字,按语境理解。站在用户的立场输出一条得体、自然、可直接发送的回复(与对方语言一致),只输出回复内容本身,不要解释。"
        case .formal:
            return "把用户给的文字改写成正式、书面、礼貌的语气,保持原意和原语言。只输出改写后的文字,不要任何解释。"
        case .casual:
            return "把用户给的文字改写成轻松、自然、口语化的语气,保持原意和原语言。只输出改写后的文字,不要任何解释。"
        }
    }
}

// MARK: - 状态机

/// 键盘 AI 面板状态机:取材(输入框上下文 / 剪贴板)→ 流式请求 → 插入/复制结果。
@MainActor
@Observable
final class KeyboardModel {
    var config: KeyboardProviderConfig?
    var customSkills: [KeyboardSkillItem] = []
    var hasFullAccess = false
    var needsGlobe = true

    var result = ""
    var errorText: String?
    var isStreaming = false
    /// 正在读最近截图 + OCR(还没开始流式请求)的过渡态,UI 显示「读取最近截图…」。
    var isPreparingShot = false
    var runningAction: KeyboardAction?
    var runningSkillID: UUID?
    /// 「取材:输入框文字」/「取材:剪贴板」,告诉用户这次 AI 处理的是哪段内容。
    var sourceNote = ""
    var inserted = false
    var copied = false
    /// 最近一次触发失败时的网络异常标志，用于 UI 展示内联重试与一键复制降级按钮。
    var lastErrorIsNetwork = false
    /// 失败前成功采集的输入/OCR 原文（用于网络异常时一键重试或降级复制到剪贴板）。
    var lastSourceText = ""
    /// 本地降级复制反馈（例如未开完全访问或网络失败时复制原文）。
    var fallbackCopied = false

    /// 由 KeyboardViewController 注入:插入文字到宿主输入框(textDocumentProxy.insertText)。
    var insertText: (String) -> Void = { _ in }
    /// 由 KeyboardViewController 注入:拼出光标附近的段落文字(before + selected + after)。
    var fetchContext: () -> String = { "" }
    /// 由 KeyboardViewController 注入:向宿主输入框发送 Return(发送/换行)。
    var sendAction: () -> Void = {}
    /// 由 KeyboardViewController 注入:删除宿主输入框光标前一个字符(textDocumentProxy.deleteBackward)。
    var deleteBackward: () -> Void = {}
    /// 由 KeyboardViewController 注入:重新检查完全访问与共享配置状态。
    var requestRefreshState: () -> Void = {}
    /// 宿主输入框当前 Return 键的文案(发送 / 换行 / 完成 / …)。
    var returnKeyLabel: String = "换行"

    @ObservationIgnored private var task: Task<Void, Never>?
    /// 截屏读取与 OCR 后台任务（切走键盘或收到内存警告时立即取消，守住 48MB 内存墙）。
    @ObservationIgnored private var screenshotTask: Task<Void, Never>?
    @ObservationIgnored private var lastSystemPrompt: String?
    @ObservationIgnored private var lastAction: KeyboardAction?
    @ObservationIgnored private var lastSkillID: UUID?
    @ObservationIgnored private var lastNote: String = ""
    /// 100ms 流式缓冲，把 50-80Hz SSE chunk 聚合压回 ≤10Hz 重排。
    @ObservationIgnored private var pendingDelta = ""
    @ObservationIgnored private var flushTask: Task<Void, Never>?
    static let streamFlushIntervalNanoseconds: UInt64 = 100_000_000

    func reload(hasFullAccess: Bool, needsGlobe: Bool) {
        self.hasFullAccess = hasFullAccess
        self.needsGlobe = needsGlobe
        // 没有完全访问时读 App Group 也会失败,直接置空走引导文案。
        config = hasFullAccess ? KeyboardConfigStore.load() : nil
        customSkills = hasFullAccess ? KeyboardConfigStore.loadSkills() : []
    }

    /// 跑一个内置 AI 操作。正在跑时再点 = 取消。
    func run(_ action: KeyboardAction) {
        if isStreaming {
            cancel()
            return
        }
        guard config != nil else { return }
        guard let (source, note) = resolveInputSource() else { return }
        startStream(systemPrompt: action.systemPrompt, action: action, skillID: nil, source: source, note: note)
    }

    /// 跑一个从主 App 技能库同步过来的自定义技能。正在跑时再点 = 取消。
    func run(skill: KeyboardSkillItem) {
        if isStreaming {
            cancel()
            return
        }
        guard config != nil else { return }
        guard let (source, note) = resolveInputSource() else { return }
        startStream(
            systemPrompt: skill.effectiveSystemPrompt,
            action: nil,
            skillID: skill.id,
            source: source,
            note: "\(note) · 技能:\(skill.name)"
        )
    }

    private func resolveInputSource() -> (source: String, note: String)? {
        var source = fetchContext().trimmingCharacters(in: .whitespacesAndNewlines)
        var note = "取材:输入框文字"
        if source.isEmpty {
            source = (UIPasteboard.general.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            note = source.isEmpty ? "" : "取材:剪贴板"
        }
        guard !source.isEmpty else {
            errorText = "输入框和剪贴板里都没有文字。先在输入框打几个字,或复制一段内容再试。"
            return nil
        }
        return (source, note)
    }

    /// 全自动:键盘打开 → 读最近一张截图 → Vision OCR → 直接生成回复建议。
    /// 命中守卫(已授权 + 新鲜 + 未处理过)才真正跑;否则静默,不打扰、不花 token。
    func autoReplyFromLatestScreenshot() {
        replyFromLatestScreenshot(showMissingErrors: false)
    }

    /// 手动/自动截图回复:读最近截图 → OCR → 生成回复建议。
    /// 自动触发时不把「没有新截图」当错误;手动点击时给用户明确反馈。
    func replyFromLatestScreenshot(showMissingErrors: Bool = true) {
        guard !isStreaming, !isPreparingShot, config != nil else { return }
        isPreparingShot = true
        errorText = nil
        sourceNote = "读取最近截图…"

        screenshotTask?.cancel()
        screenshotTask = Task { [weak self] in
            var shotID: String?
            let replyOCR: OCRService.ScreenshotReplyResult
            do {
                guard let freshShot = try await KeyboardScreenshot.latestFresh() else {
                    if showMissingErrors {
                        self?.errorText = "未找到 3 分钟内的新截图。请先截一张对话图,再点「截屏回复」。"
                        self?.lastErrorIsNetwork = false
                    }
                    self?.cancelShotPrep()
                    return
                }
                guard !Task.isCancelled else {
                    self?.cancelShotPrep()
                    return
                }
                shotID = freshShot.localIdentifier
                // 单遍 Vision 推理同时覆盖双栏聊天识别与平铺文本回退，识别完毕立即释放位图内存。
                replyOCR = try await OCRService.recognizeScreenshotForReply(in: freshShot.image, maxMessages: 30)
            } catch is CancellationError {
                self?.cancelShotPrep()
                return
            } catch let shotError as KeyboardScreenshot.ScreenshotError {
                self?.errorText = shotError.localizedDescription
                self?.lastErrorIsNetwork = false
                self?.cancelShotPrep()
                return
            } catch {
                // OCR 没识别到文字等:标记已处理避免同一张图反复自动尝试。
                if let shotID { KeyboardScreenshot.lastHandledID = shotID }
                if showMissingErrors {
                    self?.errorText = "截图识别失败:\(error.localizedDescription)"
                    self?.lastErrorIsNetwork = false
                }
                self?.cancelShotPrep()
                return
            }

            let text = replyOCR.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            let note: String
            if replyOCR.isChatConversation {
                note = replyOCR.usedSplitPaneFocus ? "取材:双栏截图(已聚焦右栏对话)" : "取材:最近截图(已识别对话)"
            } else {
                note = "取材:最近截图"
            }
            // 标记这张已处理:同一张重复开键盘不再自动跑。
            if let shotID { KeyboardScreenshot.lastHandledID = shotID }
            guard let self, !Task.isCancelled, !text.isEmpty else {
                self?.cancelShotPrep()
                return
            }
            self.screenshotTask = nil
            self.isPreparingShot = false
            self.startStream(systemPrompt: KeyboardAction.reply.systemPrompt, action: .reply, skillID: nil, source: text, note: note)
        }
    }

    private func cancelShotPrep() {
        screenshotTask?.cancel()
        screenshotTask = nil
        isPreparingShot = false
        if sourceNote == "读取最近截图…" { sourceNote = "" }
    }

    /// 真正发起一次流式请求:把已确定的取材文字喂给模型。
    private func startStream(
        systemPrompt: String,
        action: KeyboardAction?,
        skillID: UUID?,
        source: String,
        note: String
    ) {
        guard let cfg = config else { return }
        flushTask?.cancel()
        flushTask = nil
        pendingDelta = ""
        result = ""
        errorText = nil
        lastErrorIsNetwork = false
        fallbackCopied = false
        inserted = false
        copied = false
        sourceNote = note
        lastSourceText = source
        lastSystemPrompt = systemPrompt
        lastAction = action
        lastSkillID = skillID
        lastNote = note
        isStreaming = true
        runningAction = action
        runningSkillID = skillID

        let client = KeyboardChatClient(config: cfg)
        task = Task { [weak self] in
            do {
                try await client.stream(system: systemPrompt, user: source) { [weak self] delta in
                    await self?.append(delta)
                }
                self?.finish(error: nil)
            } catch is CancellationError {
                self?.finish(error: nil)
            } catch {
                self?.finish(error: error)
            }
        }
    }

    func cancel() {
        task?.cancel()
        task = nil
        screenshotTask?.cancel()
        screenshotTask = nil
        isPreparingShot = false
        flushPendingDelta()
        isStreaming = false
        runningAction = nil
        runningSkillID = nil
    }

    /// 收到系统内存警告时立即取消在途请求与 OCR 并清理非必要缓冲，守住 48MB 内存上限。
    func handleMemoryWarning() {
        cancel()
        pendingDelta = ""
        if result.count > 4_000 {
            result = String(result.prefix(4_000))
        }
    }

    /// 网络失败后一键重跑上次请求（复用已取材上下文，避免重复截图/复制）。
    func retryLastRequest() {
        guard !isStreaming,
              let sys = lastSystemPrompt,
              !lastSourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        startStream(
            systemPrompt: sys,
            action: lastAction,
            skillID: lastSkillID,
            source: lastSourceText,
            note: lastNote
        )
    }

    /// 网络失败或未开完全访问时的一键复制降级：优先复制已生成的部分回复，否则复制当前取材/输入框原文。
    func copyFallbackContent() {
        let partial = result.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate: String
        if !partial.isEmpty {
            candidate = partial
        } else if !lastSourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            candidate = lastSourceText
        } else {
            candidate = fetchContext().trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard !candidate.isEmpty else { return }
        UIPasteboard.general.string = candidate
        fallbackCopied = true
    }

    /// 清除错误提示回到常规结果/待命视图。
    func dismissError() {
        errorText = nil
        lastErrorIsNetwork = false
    }

    func insertResult() {
        guard !result.isEmpty else { return }
        insertText(result)
        inserted = true
    }

    func sendResult() {
        guard !result.isEmpty else { return }
        // 发送按钮走两段式:先把 AI 结果填到宿主输入框,再次点击才触发宿主的发送/换行。
        guard inserted else {
            insertResult()
            return
        }
        sendAction()
    }

    func copyResult() {
        guard !result.isEmpty else { return }
        UIPasteboard.general.string = result
        copied = true
    }

    private func append(_ delta: String) {
        guard !delta.isEmpty else { return }
        pendingDelta += delta
        guard flushTask == nil else { return }
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: Self.streamFlushIntervalNanoseconds)
            guard let self, !Task.isCancelled else { return }
            self.flushPendingDelta()
        }
    }

    private func flushPendingDelta() {
        flushTask?.cancel()
        flushTask = nil
        guard !pendingDelta.isEmpty else { return }
        result += pendingDelta
        pendingDelta = ""
    }

    private func finish(error: Error?) {
        flushPendingDelta()
        isStreaming = false
        runningAction = nil
        runningSkillID = nil
        if let error, !Task.isCancelled {
            let classified = Self.classifyError(error)
            errorText = classified.message
            lastErrorIsNetwork = classified.isNetwork
        }
    }

    private static func classifyError(_ error: Error) -> (message: String, isNetwork: Bool) {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                return ("网络连接已断开。检查网络后可点击重试，或一键复制当前内容。", true)
            case .timedOut:
                return ("请求超时。可点击重试，或一键复制当前内容稍后发送。", true)
            case .cannotFindHost, .cannotConnectToHost, .dnsLookupFailed:
                return ("无法连接模型服务，请检查网络或服务地址后重试。", true)
            default:
                return ("网络异常（\(urlError.localizedDescription)）。可重试或一键复制内容。", true)
            }
        }
        let desc = error.localizedDescription
        let lower = desc.lowercased()
        let looksNetwork = lower.contains("timeout") || lower.contains("timed out")
            || lower.contains("offline") || lower.contains("network")
            || lower.contains("429") || lower.contains("502") || lower.contains("503") || lower.contains("504")
        return (desc, looksNetwork)
    }
}
