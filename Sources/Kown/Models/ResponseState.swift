import Foundation
import Observation

enum ResponsePhase: Sendable {
    case idle
    case streaming
    case finished
    case failed(String)
}

@Observable
@MainActor
final class ResponseState: Identifiable {
    let id: UUID
    var text: String = ""
    /// `text.count` 的缓存。`String.count` 是 O(N);回答卡 body 每次求值要读 3 次(折叠阈值 / 展开角标 / footer 字数),
    /// 超长回答 + Council 多卡重渲染下累积成可观开销。只在 flush/finish/reset 时更新一次,view 直接读这个。
    var charCount: Int = 0
    /// 模型「思考过程」累计文本(reasoning / thinking / thought)。与 `text` 同样走节流 flush。
    /// 上限 `maxReasoningChars`:扩展思考模型(o1 / DeepSeek thinking / Claude thinking)能流出 50–200KB,
    /// 而 reasoning 走单个 `Text(reasoning)` 渲染(无 markdown 路径的 maxFinishedChars 截断),
    /// 每 50ms flush 都整段重新测量 → 烧 CPU。到顶后停止追加(同 markdown 的封顶哲学)。
    var reasoning: String = ""
    /// 思考文本上限,与 MarkdownText.MD.maxFinishedChars 对齐。
    static let maxReasoningChars = 40_000
    var phase: ResponsePhase = .idle
    var startedAt: Date?
    /// 首个非空正文或思考 token 抵达时刻（在 chunk 到达瞬间打点，不受 100ms UI 节流影响）。
    var firstTokenAt: Date?
    var finishedAt: Date?
    /// 可选：显式绑定遥测元信息时，`finish()` / `fail()` 会自动上报至 `TelemetryStore`。
    @ObservationIgnored var telemetryProviderKind: ProviderKind?
    @ObservationIgnored var telemetryModel: String?
    @ObservationIgnored var telemetryStore: TelemetryStore?
    @ObservationIgnored private var telemetryRecorded: Bool = false
    /// 工具调用/搜索进度等附加事件,在 UI 顶部以 chip 形式渲染。
    var events: [String] = []
    /// 结构化工具步骤(Agent 步骤可视化),按 round 分组渲染成步骤树。非空时优先于 `events` chips。
    var toolSteps: [ToolStep] = []
    /// 本轮 token 用量(流末尾的 usage chunk 填充)。用于回答卡的成本角标 + 落盘进 Turn。
    var inputTokens: Int = 0
    var outputTokens: Int = 0
    /// 命中提示缓存的输入 token 数(input 已含缓存,缓存比 = cached/input)。
    var cachedInputTokens: Int = 0
    /// 本卡(provider)自己 web_search 命中的来源(按 url 去重)。用于 panel 小卡显示各自引用。
    var sources: [SourceRef] = []

    /// 流式 chunk 缓冲。每次 `append(_:)` 写这里、不立刻碰 `text`(避免触发 SwiftUI invalidate)。
    /// 一个 throttle 的 task 把 buffer 一次性 flush 到 `text`,把 layout pass 从几十次/秒
    /// 降到几十 Hz 这个量级。Council 多列并发流式时,CPU 占用从 100% 降到通常 < 30%。
    @ObservationIgnored private var pendingChunks: String = ""
    /// 思考文本的同款缓冲,与 `pendingChunks` 共用同一个 flushTask 一起提交。
    @ObservationIgnored private var pendingReasoning: String = ""
    @ObservationIgnored private var reasoningCharCount: Int = 0
    @ObservationIgnored private var flushTask: Task<Void, Never>?

    /// UserDefaults 里存的刷新间隔(毫秒)。Settings → 性能 可调。
    /// 默认 100ms ≈ 10Hz;比逐 chunk 刷新轻很多,视觉上仍保持流式感。
    /// 低性能机器可以调到 200 / 500ms 以进一步降负载。
    /// 30ms 在多列流式 + Markdown 布局下会放大主线程压力,旧偏好值会自动回落到默认值。
    static let flushIntervalKey = "kown.stream.flushIntervalMs.v1"
    static let defaultFlushIntervalMs: Int = 100
    static let allowedFlushIntervalsMs: [Int] = [50, 100, 200, 500]

    /// 当前生效的刷新间隔(纳秒),每次 scheduleFlush 时实时从 UserDefaults 取,
    /// 用户改 Settings 后下一次 chunk 就立刻应用,不用重启。
    private static func currentFlushIntervalNanos() -> UInt64 {
        let raw = UserDefaults.standard.integer(forKey: flushIntervalKey)
        let ms = allowedFlushIntervalsMs.contains(raw) ? raw : defaultFlushIntervalMs
        return UInt64(ms) * 1_000_000
    }

    init(id: UUID) {
        self.id = id
    }

    func reset() {
        flushTask?.cancel()
        flushTask = nil
        pendingChunks = ""
        pendingReasoning = ""
        text = ""
        charCount = 0
        reasoning = ""
        reasoningCharCount = 0
        events = []
        toolSteps = []
        inputTokens = 0
        outputTokens = 0
        cachedInputTokens = 0
        sources = []
        phase = .streaming
        startedAt = Date()
        firstTokenAt = nil
        finishedAt = nil
        telemetryRecorded = false
    }

    /// 绑定遥测目标（可选）：绑定后在 `finish()` / `fail()` 时自动写入 `TelemetryStore`。
    func configureTelemetry(
        providerKind: ProviderKind,
        model: String,
        store: TelemetryStore = .shared
    ) {
        telemetryProviderKind = providerKind
        telemetryModel = model
        telemetryStore = store
        telemetryRecorded = false
    }

    func append(_ chunk: String) {
        if firstTokenAt == nil, !chunk.isEmpty {
            firstTokenAt = Date()
        }
        pendingChunks += chunk
        scheduleFlushIfNeeded()
    }

    /// 追加一段思考过程增量(与正文共用节流 flush)。
    func appendReasoning(_ chunk: String) {
        if firstTokenAt == nil, !chunk.isEmpty {
            firstTokenAt = Date()
        }
        pendingReasoning += chunk
        scheduleFlushIfNeeded()
    }

    /// 启动一个延迟 flush task,把累积的 chunk 一次性 commit 到 `text`(只触发一次 SwiftUI invalidate)。
    /// 已经有 pending task 就不重复启;flush 完成后会自动清掉自己。
    private func scheduleFlushIfNeeded() {
        guard flushTask == nil else { return }
        let interval = Self.currentFlushIntervalNanos()
        flushTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: interval)
            guard let self else { return }
            self.flushPending()
            self.flushTask = nil
        }
    }

    /// 把 buffer 里所有 chunk 合并提交到 `text` / `reasoning`。`finish() / fail()` 前手动 flush 一次保证最后几个字节不丢。
    private func flushPending() {
        if !pendingReasoning.isEmpty {
            // 到顶后只清空缓冲、不再追加,避免 reasoning 无限增长 + 每次 flush 重测整段。
            if reasoningCharCount < Self.maxReasoningChars {
                let appendedCount = pendingReasoning.count
                reasoning += pendingReasoning
                reasoningCharCount += appendedCount
                if reasoningCharCount > Self.maxReasoningChars {
                    reasoning = String(reasoning.prefix(Self.maxReasoningChars)) + "\n\n[思考内容过长,已截断]"
                    reasoningCharCount = reasoning.count
                }
            }
            pendingReasoning = ""
        }
        guard !pendingChunks.isEmpty else { return }
        let appendedCount = pendingChunks.count
        text += pendingChunks
        pendingChunks = ""
        charCount += appendedCount
    }

    func logEvent(_ message: String) {
        let trimmed = message.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        events.append(trimmed)
    }

    /// 按 id upsert 一步工具进度(running 先插入,done/error 原地更新)。
    func upsertToolStep(_ step: ToolStep) {
        if let idx = toolSteps.firstIndex(where: { $0.id == step.id }) {
            toolSteps[idx] = step
        } else {
            toolSteps.append(step)
        }
    }

    func finish() {
        flushTask?.cancel()
        flushTask = nil
        flushPending()
        phase = .finished
        finishedAt = Date()
        recordTelemetryIfConfigured(succeeded: true, errorMessage: nil)
    }

    func fail(_ message: String) {
        flushTask?.cancel()
        flushTask = nil
        flushPending()
        phase = .failed(message)
        finishedAt = Date()
        let isCancelled = message == "已取消" || message.lowercased().contains("cancel")
        if !isCancelled {
            recordTelemetryIfConfigured(succeeded: false, errorMessage: message)
        }
    }

    private func recordTelemetryIfConfigured(succeeded: Bool, errorMessage: String?) {
        guard !telemetryRecorded,
              let providerKind = telemetryProviderKind,
              let model = telemetryModel, !model.isEmpty else { return }
        telemetryRecorded = true
        let hit429 = errorMessage?.contains("HTTP 429") ?? false
        (telemetryStore ?? .shared).record(TelemetrySample(
            providerKind: providerKind,
            model: model,
            ttftMs: ttftMs,
            tokensPerSecond: tokensPerSecond,
            succeeded: succeeded,
            hitRateLimit429: hit429,
            timestamp: finishedAt ?? Date()
        ))
    }

    var elapsedSeconds: Double? {
        guard let startedAt else { return nil }
        let end = finishedAt ?? Date()
        return end.timeIntervalSince(startedAt)
    }

    /// 首字延迟（毫秒）：从请求发起到首个非空正文或思考 token 抵达的时间差。
    var ttftMs: Double? {
        guard let startedAt, let firstTokenAt else { return nil }
        return max(0, firstTokenAt.timeIntervalSince(startedAt) * 1000.0)
    }

    /// 估算输出 token 数（若末尾已收到精确 `outputTokens` 则优先使用精确值，否则按字符数实时估算）。
    var estimatedOutputTokens: Int {
        if outputTokens > 0 { return outputTokens }
        let totalChars = charCount + pendingChunks.count + reasoningCharCount + pendingReasoning.count
        guard totalChars > 0 else { return 0 }
        return max(1, Int((Double(totalChars) / 2.8).rounded()))
    }

    /// 吐字速度（tokens / sec）：从 `firstTokenAt` 到 `finishedAt`（或当前时刻）的平均生成速率。
    var tokensPerSecond: Double? {
        guard let firstTokenAt else { return nil }
        let tokens = estimatedOutputTokens
        guard tokens > 0 else { return nil }
        let end = finishedAt ?? Date()
        let genSeconds = end.timeIntervalSince(firstTokenAt)
        if genSeconds < 0.05 {
            guard finishedAt != nil else { return nil }
            return Double(tokens) / 0.05
        }
        return Double(tokens) / genSeconds
    }

    /// 历史回看：给定文本和可选错误，构造一个已结束的 ResponseState 用于复用渲染组件
    static func historical(id: UUID, text: String, error: String?, reasoning: String = "") -> ResponseState {
        let s = ResponseState(id: id)
        s.text = text
        s.charCount = text.count
        s.reasoning = reasoning
        s.reasoningCharCount = reasoning.count
        if let error, !error.isEmpty {
            s.phase = .failed(error)
        } else {
            s.phase = .finished
        }
        return s
    }
}
