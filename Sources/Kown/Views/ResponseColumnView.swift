import SwiftUI

/// 回答卡片在 Duo 双屏窄列与桌面宽列下的排版与语义辅助逻辑（纯函数，便于单测验证）。
enum ResponseCardMetrics {
    enum ColumnDensity: Equatable, Sendable {
        case narrow
        case compact
        case regular
    }

    enum EventKind: Equatable, Sendable {
        case warning
        case search
        case completed
        case tool
    }

    /// Duo 内屏双列对照单列通常在 280–360pt；低于该宽度走窄列防挤压排版。
    static let narrowColumnMaximumWidth: CGFloat = 360

    static func density(
        cardWidth: CGFloat,
        chatColumnWidth: CGFloat,
        isCompact: Bool
    ) -> ColumnDensity {
        if cardWidth.isFinite, cardWidth > 0 {
            if cardWidth < narrowColumnMaximumWidth { return .narrow }
            return isCompact ? .compact : .regular
        }
        if chatColumnWidth.isFinite, chatColumnWidth > 0, chatColumnWidth < narrowColumnMaximumWidth {
            return .narrow
        }
        return isCompact ? .compact : .regular
    }

    /// 窄列下精简端点展示（保留主机名或核心标识），避免把模型名挤成不可读截断。
    static func compactEndpoint(_ endpoint: String, isNarrow: Bool) -> String {
        let trimmed = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard isNarrow, !trimmed.isEmpty else { return trimmed }
        if trimmed == "端侧推理 · 不走网络" {
            return "端侧推理"
        }
        // CLI 命令含空格，不做路径截断
        if trimmed.contains(" ") { return trimmed }
        if let slash = trimmed.firstIndex(of: "/"), slash > trimmed.startIndex {
            return String(trimmed[..<slash])
        }
        return trimmed
    }

    /// 流式阶段的动态状态文案：区分建立连接、深度思考、工具调用与正文流式输出。
    static func streamingStatusLabel(
        hasText: Bool,
        hasReasoning: Bool,
        hasEvents: Bool
    ) -> String {
        if hasText { return "生成中" }
        if hasReasoning { return "思考中" }
        if hasEvents { return "调用工具" }
        return "连接中"
    }

    /// 将工具/搜索事件文案归类，决定药丸图标与语义色。
    static func classifyEvent(_ line: String) -> EventKind {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        if trimmed.hasPrefix("⚠")
            || lower.contains("error")
            || lower.contains("failed")
            || lower.contains("timeout")
            || trimmed.contains("错误")
            || trimmed.contains("失败")
            || trimmed.contains("超时")
        {
            return .warning
        }
        if trimmed.hasPrefix("✓")
            || trimmed.hasPrefix("✔")
            || lower.contains("done")
            || trimmed.contains("完成")
            || trimmed.contains("命中")
        {
            return .completed
        }
        if lower.contains("search")
            || lower.contains("web")
            || lower.contains("fetch")
            || lower.contains("http")
            || trimmed.contains("搜索")
            || trimmed.contains("检索")
            || trimmed.contains("联网")
            || trimmed.contains("网页")
            || trimmed.contains("抓取")
        {
            return .search
        }
        return .tool
    }

    static func formattedCharCount(_ count: Int) -> String {
        let safe = max(0, count)
        if safe >= 10_000 {
            return "\(safe / 1_000)k 字"
        }
        if safe >= 1_000 {
            return String(format: "%.1fk 字", Double(safe) / 1_000.0)
        }
        return "\(safe) 字"
    }

    static func formattedElapsed(_ seconds: Double) -> String {
        guard seconds.isFinite, seconds >= 0 else { return "0.0s" }
        if seconds >= 60 {
            let total = Int(seconds.rounded(.down))
            return "\(total / 60)m \(total % 60)s"
        }
        return String(format: "%.1fs", seconds)
    }

    static func formattedTTFT(_ ms: Double) -> String {
        guard ms.isFinite, ms >= 0 else { return "0ms" }
        if ms >= 1_000 {
            return String(format: "%.2fs", ms / 1_000.0)
        }
        return "\(Int(ms.rounded()))ms"
    }

    static func formattedTPS(_ tps: Double) -> String {
        guard tps.isFinite, tps > 0 else { return "0 tok/s" }
        if tps >= 100 {
            return String(format: "%.0f tok/s", tps)
        }
        return String(format: "%.1f tok/s", tps)
    }

    /// 窄列合并展示首字延迟与吐字速度，宽列拆开展示，严守 Duo 双屏防挤压排版。
    static func compactTelemetrySummary(
        ttftMs: Double?,
        tokensPerSecond: Double?,
        isNarrow: Bool
    ) -> String? {
        var parts: [String] = []
        if let ttftMs, ttftMs.isFinite, ttftMs >= 0 {
            parts.append(isNarrow ? formattedTTFT(ttftMs) : "首字 \(formattedTTFT(ttftMs))")
        }
        if let tps = tokensPerSecond, tps.isFinite, tps > 0 {
            if isNarrow {
                let speed = tps >= 100 ? String(format: "%.0ft/s", tps) : String(format: "%.1ft/s", tps)
                parts.append(speed)
            } else {
                parts.append(formattedTPS(tps))
            }
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func extractHTTPStatus(_ msg: String) -> Int? {
        let pattern = #"HTTP (\d{3})"#
        guard let range = msg.range(of: pattern, options: .regularExpression) else { return nil }
        let sub = String(msg[range])
        return sub.components(separatedBy: " ").compactMap(Int.init).first
    }

    /// 思考抽屉顶部字数/状态摘要。
    static func reasoningSummary(charCount: Int, isThinkingActive: Bool) -> String {
        let safe = max(0, charCount)
        if isThinkingActive {
            return safe > 0 ? "推理中 · \(formattedCharCount(safe))" : "推理中"
        }
        return formattedCharCount(safe)
    }

    /// 思考抽屉收起态的单行预览摘录（取首条非空行并裁剪过长内容）。
    static func reasoningPreviewLine(_ reasoning: String, maxChars: Int = 72) -> String? {
        for rawLine in reasoning.split(whereSeparator: \.isNewline) {
            let collapsed = rawLine
                .split(whereSeparator: \.isWhitespace)
                .joined(separator: " ")
                .trimmingCharacters(in: .whitespacesAndNewlines)
            guard !collapsed.isEmpty else { continue }
            if collapsed.count > maxChars {
                return String(collapsed.prefix(maxChars)) + "…"
            }
            return collapsed
        }
        return nil
    }

    struct ErrorDiagnosis: Equatable, Sendable {
        let title: String
        let suggestion: String
        let symbol: String
        let httpStatus: Int?
        let isWarningLevel: Bool
        var isRetryable: Bool = true
        var recoveryHint: String = "可原地重试"
    }

    /// 将原始请求错误归类为面向用户的友好诊断信息与排查建议。
    static func diagnoseError(_ message: String) -> ErrorDiagnosis {
        let status = extractHTTPStatus(message)
        if let status {
            switch status {
            case 401, 403:
                return ErrorDiagnosis(
                    title: "鉴权或权限不足",
                    suggestion: "请检查 API Key 是否有效、未过期，或当前账号是否具备该模型访问权限。",
                    symbol: "key.slash.fill",
                    httpStatus: status,
                    isWarningLevel: false,
                    isRetryable: false,
                    recoveryHint: "需检查 Key / 权限"
                )
            case 404:
                return ErrorDiagnosis(
                    title: "模型或接口地址不可用",
                    suggestion: "请核对模型 ID 拼写是否正确，以及 Base URL 路径配置是否匹配服务商要求。",
                    symbol: "questionmark.app.dashed",
                    httpStatus: status,
                    isWarningLevel: true,
                    isRetryable: false,
                    recoveryHint: "需核对模型 ID"
                )
            case 429:
                return ErrorDiagnosis(
                    title: "触发速率或额度限制",
                    suggestion: "当前请求频率过高或账户额度不足，建议稍后重试或切换其他模型。",
                    symbol: "gauge.with.dots.needle.100percent",
                    httpStatus: status,
                    isWarningLevel: true,
                    isRetryable: true,
                    recoveryHint: "稍后可原地重试"
                )
            case 400, 422:
                return ErrorDiagnosis(
                    title: "请求参数被服务商拒绝",
                    suggestion: "可能是输入超出上下文限制，或该模型暂不支持当前附加参数与附件类型。",
                    symbol: "exclamationmark.circle.fill",
                    httpStatus: status,
                    isWarningLevel: true,
                    isRetryable: false,
                    recoveryHint: "建议精简输入或换模型"
                )
            case 500...599:
                return ErrorDiagnosis(
                    title: "上游服务暂时异常",
                    suggestion: "模型服务商返回了服务端错误，通常等待片刻后重新发送即可恢复。",
                    symbol: "server.rack",
                    httpStatus: status,
                    isWarningLevel: false,
                    isRetryable: true,
                    recoveryHint: "上游抖动 · 可重试"
                )
            default:
                break
            }
        }

        let lower = message.lowercased()
        if lower.contains("timed out") || lower.contains("timeout") || message.contains("超时") {
            return ErrorDiagnosis(
                title: "请求响应超时",
                suggestion: "网络连接较慢或模型排队时间过长，可检查代理配置后重试。",
                symbol: "clock.badge.exclamationmark",
                httpStatus: status,
                isWarningLevel: true,
                isRetryable: true,
                recoveryHint: "可立即重试"
            )
        }
        if lower.contains("offline")
            || lower.contains("network")
            || lower.contains("cannot connect")
            || lower.contains("connection")
            || lower.contains("dns")
            || message.contains("网络")
        {
            return ErrorDiagnosis(
                title: "网络连接异常",
                suggestion: "无法连接到目标接口，请检查本机网络、代理或防火墙设置。",
                symbol: "wifi.exclamationmark",
                httpStatus: status,
                isWarningLevel: true,
                isRetryable: true,
                recoveryHint: "检查网络后重试"
            )
        }
        if lower.contains("context")
            || lower.contains("too long")
            || lower.contains("max_tokens")
            || message.contains("上下文")
            || message.contains("过长")
        {
            return ErrorDiagnosis(
                title: "上下文长度超出限制",
                suggestion: "本轮输入或历史消息超过模型窗口上限，建议精简内容或开启新会话。",
                symbol: "doc.text.magnifyingglass",
                httpStatus: status,
                isWarningLevel: true,
                isRetryable: false,
                recoveryHint: "建议精简上下文"
            )
        }
        if lower.contains("cancel") || message.contains("取消") {
            return ErrorDiagnosis(
                title: "生成已中止",
                suggestion: "本次请求已被提前停止，可随时再次发送。",
                symbol: "stop.circle.fill",
                httpStatus: status,
                isWarningLevel: true,
                isRetryable: true,
                recoveryHint: "可重新发送"
            )
        }

        return ErrorDiagnosis(
            title: "请求未能完成",
            suggestion: "可查看下方接口返回详情排查配置，或切换到其他模型继续对话。",
            symbol: "exclamationmark.triangle.fill",
            httpStatus: status,
            isWarningLevel: false,
            isRetryable: true,
            recoveryHint: "可重试或换模型"
        )
    }
}

struct ResponseColumnView: View {
    let config: ProviderConfig
    @Bindable var state: ResponseState
    /// 实测卡片宽度（仅变化 > 1pt 时更新，避免流式高度增长触发多余重绘）。
    @State private var cardWidth: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.colorScheme) private var colorScheme
    /// 对话列实测宽度。窄聊天列里回答卡走紧凑内边距，避免 footer 被挤扁。
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    private var isCompact: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(
            horizontal: hSizeClass,
            columnWidth: chatColumnWidth
        )
        #else
        return false
        #endif
    }

    private var density: ResponseCardMetrics.ColumnDensity {
        ResponseCardMetrics.density(
            cardWidth: cardWidth,
            chatColumnWidth: chatColumnWidth,
            isCompact: isCompact
        )
    }

    private var isNarrow: Bool { density == .narrow }
    private var isTightLayout: Bool { density != .regular }
    private var horizontalPadding: CGFloat {
        switch density {
        case .narrow: return 12
        case .compact: return 14
        case .regular: return 18
        }
    }
    private var cardCorner: CGFloat { isTightLayout ? 18 : 22 }
    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let cardStack = VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(accentGradient)
                .frame(height: isNarrow ? 3 : 3.5)

            eraseView(header)
                .padding(.horizontal, horizontalPadding)
                .padding(.top, isTightLayout ? 11 : 14)
                .padding(.bottom, isTightLayout ? 9 : 11)

            separator
            ResponseBodyScrollView(
                config: config,
                state: state,
                accentColor: accentColor,
                isNarrow: isNarrow,
                isTightLayout: isTightLayout,
                horizontalPadding: horizontalPadding,
                isDark: isDark
            )
            separator
            ResponseFooterBarView(
                config: config,
                state: state,
                accentColor: accentColor,
                isNarrow: isNarrow,
                isDark: isDark
            )
            .padding(.horizontal, horizontalPadding)
            .padding(.vertical, isTightLayout ? 8 : 10)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            guard newWidth.isFinite, newWidth > 0 else { return }
            if abs(newWidth - cardWidth) > 1 {
                cardWidth = newWidth
            }
        }

        eraseView(cardStack)
            .background(cardBackground)
            .clipShape(RoundedRectangle(cornerRadius: cardCorner, style: .continuous))
            .overlay { cardBorderOverlay }
            .shadow(
                color: isDark
                    ? Color.black.opacity(isStreamingPhase ? 0.42 : 0.28)
                    : accentColor.opacity(isStreamingPhase ? 0.13 : 0.08),
                radius: isDark ? 14 : 20,
                x: 0,
                y: isDark ? 6 : 10
            )
    }

    private var cardBackground: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                .fill(.regularMaterial)
            if isDark {
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(Color.black.opacity(0.26))
            }
            RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [
                            accentColor.opacity(isDark ? (isStreamingPhase ? 0.15 : 0.09) : (isStreamingPhase ? 0.11 : 0.07)),
                            Color.platformControlBackground.opacity(isDark ? 0.16 : 0.30),
                            Color.clear
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }

    private var cardBorderOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            accentColor.opacity(isStreamingPhase ? (isDark ? 0.50 : 0.38) : (isDark ? 0.30 : 0.22)),
                            isDark ? Color.white.opacity(0.11) : accentColor.opacity(0.14),
                            isDark ? Color.white.opacity(0.06) : Color.primary.opacity(0.06)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: isStreamingPhase ? 1.25 : 1
                )
        }
    }

    // MARK: - Header

    private var header: some View {
        VStack(alignment: .leading, spacing: isNarrow ? 8 : 9) {
            // 第一行：厂商图标 + 厂商名（优先保宽） + 实时状态组
            HStack(alignment: .center, spacing: isNarrow ? 9 : 11) {
                providerMark
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 8) {
                        providerName
                        Spacer(minLength: 6)
                        responseStatusGroup
                    }
                    VStack(alignment: .leading, spacing: 4) {
                        providerName
                        responseStatusGroup
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // 第二行：全宽元信息行（窄列不缩进，把 40pt+ 空间完整让给模型名与端点）
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    modelPill
                    endpointPill
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 5) {
                    modelPill
                    endpointPill
                }
            }
            .padding(.leading, isTightLayout ? 0 : 49)
        }
    }

    private var providerName: some View {
        Text(config.displayName)
            .font(.system(isNarrow ? .subheadline : .headline, design: .rounded).weight(.bold))
            .foregroundStyle(.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.88)
            .truncationMode(.tail)
            .layoutPriority(1)
    }

    private var responseStatusGroup: some View {
        ResponseHeaderStatusBadge(
            state: state,
            accentColor: accentColor,
            isNarrow: isNarrow,
            isDark: isDark
        )
    }

    private var modelPill: some View {
        metadataPill(
            config.model,
            icon: "cpu",
            emphasized: true
        )
        .layoutPriority(1)
        .help(config.model)
    }

    private var endpointPill: some View {
        let shown = ResponseCardMetrics.compactEndpoint(endpointDisplay, isNarrow: isNarrow)
        return metadataPill(
            shown,
            icon: endpointIcon,
            prefix: endpointPrefix,
            emphasized: false
        )
        .help(endpointDisplay)
    }

    private var endpointDisplay: String {
        if config.kind.isCLI {
            let cmd  = config.cliCommand ?? ""
            let args = config.cliArgs ?? ""
            return [cmd, args].filter { !$0.isEmpty }.joined(separator: " ")
        }
        if config.kind.isAppleFM {
            return "端侧推理 · 不走网络"
        }
        let base = config.baseURL
        guard let comps = URLComponents(string: base),
              let host = comps.host else { return base }
        let path = comps.path.isEmpty ? "" : comps.path
        return host + path
    }

    /// 端点 pill 的图标 / 前缀:CLI 是本机命令,Apple 本地模型是端侧推理,其余走 HTTP。
    private var endpointIcon: String {
        if config.kind.isCLI { return "terminal" }
        if config.kind.isAppleFM { return "apple.logo" }
        return "network"
    }

    private var endpointPrefix: String {
        if config.kind.isCLI { return "EXEC" }
        if config.kind.isAppleFM { return "本地" }
        return "POST"
    }

    private var providerMark: some View {
        let side: CGFloat = isNarrow ? 34 : 38
        let corner: CGFloat = isNarrow ? 10 : 12
        return ZStack {
            if isStreamingPhase {
                RoundedRectangle(cornerRadius: corner + 2, style: .continuous)
                    .strokeBorder(accentColor.opacity(isDark ? 0.48 : 0.34), lineWidth: 1.5)
                    .frame(width: side + 5, height: side + 5)
            }
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accentColor.opacity(0.96), accentColor.opacity(0.56)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: providerSymbol)
                .font(.system(size: isNarrow ? 14 : 16, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: side, height: side)
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(Color.white.opacity(isDark ? 0.24 : 0.32), lineWidth: 1)
        }
        .shadow(color: accentColor.opacity(isStreamingPhase ? 0.26 : 0.16), radius: isStreamingPhase ? 10 : 8, x: 0, y: 4)
    }

    private func metadataPill(
        _ text: String,
        icon: String,
        prefix: String? = nil,
        emphasized: Bool = false
    ) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(emphasized ? accentColor : Color.secondary)
            if let prefix {
                Text(prefix)
                    .font(.system(.caption2, design: .monospaced).weight(.bold))
                    .foregroundStyle(accentColor)
            }
            Text(text)
                .font(.system(.caption2, design: .monospaced).weight(emphasized ? .semibold : .regular))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(
            emphasized
                ? Color.primary.opacity(isDark ? 0.88 : 0.78)
                : Color.primary.opacity(isDark ? 0.62 : 0.52)
        )
        .padding(.horizontal, isNarrow ? 7 : 8)
        .padding(.vertical, 3.5)
        .background(
            emphasized
                ? accentColor.opacity(isDark ? 0.14 : 0.08)
                : Color.secondary.opacity(isDark ? 0.14 : 0.07),
            in: Capsule()
        )
        .overlay {
            Capsule().strokeBorder(
                emphasized
                    ? accentColor.opacity(isDark ? 0.28 : 0.18)
                    : (isDark ? Color.white.opacity(0.10) : Color.primary.opacity(0.07)),
                lineWidth: 1
            )
        }
    }

    private var isStreamingPhase: Bool {
        if case .streaming = state.phase { return true }
        return false
    }

    // MARK: - Colors

    private var accentColor: Color {
        config.kownTint
    }

    private var accentGradient: LinearGradient {
        LinearGradient(
            colors: [
                accentColor.opacity(0.98),
                accentColor.opacity(isStreamingPhase ? 0.72 : 0.48),
                accentColor.opacity(0.18)
            ],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var providerSymbol: String {
        config.kownSymbol
    }

    private var separator: some View {
        Rectangle()
            .fill(isDark ? Color.white.opacity(0.08) : Color.primary.opacity(0.07))
            .frame(height: 1)
    }
}

// MARK: - 独立流式观察子视图（头部阶段徽章 / 稳定 ScrollViewReader 正文 / 底部实时指标）

/// 高频刷新的头部状态徽章独立观察子视图：隔离 `state.text / reasoning / events / charCount` 观察，
/// 避免单列流式吐字期间引起外层卡片头部模型信息、背景与几何监听重复求值。
private struct ResponseHeaderStatusBadge: View {
    let state: ResponseState
    let accentColor: Color
    let isNarrow: Bool
    let isDark: Bool

    private var isStreamingPhase: Bool {
        if case .streaming = state.phase { return true }
        return false
    }

    private var phaseColor: Color {
        switch state.phase {
        case .idle:      return .gray.opacity(0.4)
        case .streaming: return accentColor
        case .finished:  return .green
        case .failed:    return .red
        }
    }

    private var phaseKey: String {
        switch state.phase {
        case .idle: return "idle"
        case .streaming: return "streaming"
        case .finished: return "finished"
        case .failed: return "failed"
        }
    }

    var body: some View {
        HStack(spacing: 6) {
            httpStatusBadge
            if !isStreamingPhase {
                statusDot
            }
        }
        .fixedSize()
    }

    @ViewBuilder
    private var httpStatusBadge: some View {
        switch state.phase {
        case .finished:
            httpBadge(code: 200, text: "OK", color: .green)
        case .failed(let msg):
            if let code = ResponseCardMetrics.extractHTTPStatus(msg) {
                httpBadge(code: code, text: code < 500 ? "Client" : "Server",
                          color: code < 500 ? .orange : .red)
            } else {
                httpBadge(code: nil, text: "Error", color: .red)
            }
        case .streaming:
            liveStreamingBadge
        case .idle:
            EmptyView()
        }
    }

    /// 升级版流式实时指示药丸：复用系统轻量化 ProgressView（避免多列并发 .repeatForever 占满 CPU），
    /// 并实时反映「连接中 / 思考中 / 调用工具 / 生成中」与已输出字数。
    private var liveStreamingBadge: some View {
        let statusText = ResponseCardMetrics.streamingStatusLabel(
            hasText: !state.text.isEmpty,
            hasReasoning: !state.reasoning.isEmpty,
            hasEvents: !state.events.isEmpty || !state.toolSteps.isEmpty
        )
        return HStack(spacing: 5) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(isDark ? 0.28 : 0.18))
                    .frame(width: 14, height: 14)
                ProgressView()
                    .controlSize(.mini)
                    .tint(accentColor)
                    .scaleEffect(0.75)
            }
            .frame(width: 14, height: 14)
            .id(phaseKey)

            Text(statusText)
                .font(.caption2.weight(.bold))
                .foregroundStyle(accentColor)

            if !isNarrow, state.charCount > 0 {
                Text("· \(ResponseCardMetrics.formattedCharCount(state.charCount))")
                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(accentColor.opacity(0.82))
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(accentColor.opacity(isDark ? 0.18 : 0.11), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(accentColor.opacity(isDark ? 0.36 : 0.24), lineWidth: 1)
        }
    }

    private func httpBadge(code: Int?, text: String, color: Color) -> some View {
        HStack(spacing: 4) {
            if let code {
                Text("\(code)")
                    .font(.system(.caption2, design: .monospaced).weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(color)
            }
            Text(text)
                .font(.caption2.weight(.bold))
                .foregroundStyle(color)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(color.opacity(isDark ? 0.16 : 0.10), in: Capsule())
        .overlay { Capsule().strokeBorder(color.opacity(isDark ? 0.30 : 0.20), lineWidth: 1) }
    }

    private var statusDot: some View {
        ZStack {
            Circle()
                .fill(phaseColor.opacity(isDark ? 0.24 : 0.14))
            Circle()
                .fill(phaseColor)
                .frame(width: 7, height: 7)
        }
        .frame(width: 16, height: 16)
        .id(phaseKey)
    }
}

/// 直播列内层滚动锚点 ID：每列唯一，不与外层会话列表锚点冲突。
enum ResponseBodyScrollAnchor {
    static func id(for configID: UUID) -> String {
        "kown.response.bottom.\(configID)"
    }
}

/// 流式正文与滚动区域独立观察子视图：
/// 始终保持统一的 `ScrollViewReader` 包裹结构，不在 `isStreamingPhase` 变为 `false` 时切换 `if/else`
/// 分支销毁内部 `ScrollView`，彻底消除流式完成瞬间跳回顶部的体验断裂。
private struct ResponseBodyScrollView: View {
    let config: ProviderConfig
    let state: ResponseState
    let accentColor: Color
    let isNarrow: Bool
    let isTightLayout: Bool
    let horizontalPadding: CGFloat
    let isDark: Bool

    @State private var copiedError = false
    @State private var expanded = false
    /// 自动滚底节流闸:flush 每 ~50ms 触发一次 text 变更,N 列 Council 并发时 = N×20Hz 次 scrollTo,
    /// 每次都强制一次 anchor 解析 + 布局。用它把每列 scrollTo 合并到 ~8Hz。
    @State private var scrollPending = false

    /// 与落盘历史卡 `HistoricalResponseCard` 共用 `LongAnswerFoldPolicy`（3200 字 / 360pt），
    /// 消除流式结束落盘瞬间「1400 字折叠 → 弹开 → 再按另一阈值折叠」的三次变脸跳动。
    private let collapseThreshold = LongAnswerFoldPolicy.collapseThreshold
    private let minHeightSkipThreshold = 2_000

    /// 每列唯一的内层滚动锚点 ID，避免与外层会话列表的 `"bottom"` 锚点冲突导致整屏误滚。
    private var bottomAnchorID: String {
        Self.bottomAnchorID(for: config.id)
    }

    static func bottomAnchorID(for configID: UUID) -> String {
        ResponseBodyScrollAnchor.id(for: configID)
    }

    private var isStreamingPhase: Bool {
        if case .streaming = state.phase { return true }
        return false
    }

    var body: some View {
        ScrollViewReader { proxy in
            responseScrollContent
                .onChange(of: state.text) { _, _ in
                    guard isStreamingPhase else { return }
                    scheduleScrollToBottom(proxy)
                }
                .onChange(of: state.events.count) { _, _ in
                    guard isStreamingPhase else { return }
                    scheduleScrollToBottom(proxy)
                }
        }
    }

    private var responseScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                toolEventsBlock
                if !state.reasoning.isEmpty {
                    ResponseReasoningDrawer(
                        reasoning: state.reasoning,
                        streaming: isStreamingPhase,
                        hasAnswerStarted: !state.text.isEmpty,
                        tint: accentColor,
                        isNarrow: isNarrow
                    )
                }
                bodyContent
                Color.clear.frame(height: 1).id(bottomAnchorID)
            }
            .padding(horizontalPadding)
        }
        // 内容不足一屏时不回弹，避免短回答在卡内被拖拽出空白与外层列表滚动手势打架。
        .scrollBounceBehavior(.basedOnSize)
        .background(
            ZStack {
                Color.platformTextBackground.opacity(isDark ? 0.22 : 0.28)
                LinearGradient(
                    colors: [accentColor.opacity(isDark ? 0.045 : 0.03), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        )
        // minHeight 只为空态/短内容撑住列卡高度;内容够长时必然超过最小值,
        // 传 nil 跳过约束,避免无谓的多列同步内容测高(见 minHeightSkipThreshold)。
        .frame(minHeight: bodyMinHeight)
    }

    /// textBody 的最小高度:仅空态/短内容需要(空态、连接中、失败、短回答时列卡
    /// 不至于太矮);长内容直接返回 nil 不加约束。始终经同一个 `.frame` 修饰符传入
    /// (nil = 不约束),保证跨越阈值时 ScrollView 视图身份稳定、滚动位置不丢。
    private var bodyMinHeight: CGFloat? {
        state.charCount > minHeightSkipThreshold ? nil : (isTightLayout ? 210 : 270)
    }

    /// 节流自动滚底:首次变更后 ~120ms 内的连续 flush 合并为一次 scrollTo(尾沿取当前底部)。
    /// 仅 streaming 期间生效;把多列并发下的 scrollTo 频率从 N×20Hz 降到每列 ~8Hz。
    private func scheduleScrollToBottom(_ proxy: ScrollViewProxy) {
        guard case .streaming = state.phase, !scrollPending else { return }
        scrollPending = true
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 120_000_000)
            scrollPending = false
            if case .streaming = state.phase { proxy.scrollTo(bottomAnchorID) }
        }
    }

    @ViewBuilder
    private var toolEventsBlock: some View {
        if !state.toolSteps.isEmpty {
            // 有结构化步骤时优先渲染步骤树(替代平铺 chips)。
            AgentStepsView(steps: state.toolSteps)
        } else if !state.events.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if state.events.count > 1 {
                    HStack(spacing: 5) {
                        Image(systemName: "bolt.horizontal.circle.fill")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(accentColor)
                        Text("执行进度 · \(state.events.count)")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.leading, 2)
                }
                ForEach(Array(state.events.enumerated()), id: \.offset) { index, line in
                    let isLatestLive = isStreamingPhase && index == state.events.count - 1
                    eventPill(line, isLatestLive: isLatestLive)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func eventPill(_ line: String, isLatestLive: Bool) -> some View {
        let kind = ResponseCardMetrics.classifyEvent(line)
        let tint = eventColor(for: kind)
        let icon = eventIcon(for: kind)
        return HStack(alignment: .top, spacing: 6) {
            if isLatestLive && kind != .warning && kind != .completed {
                ProgressView()
                    .controlSize(.mini)
                    .tint(tint)
                    .scaleEffect(0.75)
                    .frame(width: 13, height: 13)
                    .padding(.top, 1)
            } else {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(tint)
                    .frame(width: 13, height: 13)
                    .padding(.top, 1)
            }
            Text(line)
                .font(.caption.weight(.semibold))
                .foregroundStyle(isDark ? tint.opacity(0.95) : tint)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            tint.opacity(isDark ? (isLatestLive ? 0.18 : 0.13) : (isLatestLive ? 0.12 : 0.08)),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(tint.opacity(isDark ? 0.30 : 0.22), lineWidth: 1)
        }
    }

    private func eventColor(for kind: ResponseCardMetrics.EventKind) -> Color {
        switch kind {
        case .warning:   return .orange
        case .search:    return .blue
        case .completed: return .green
        case .tool:      return accentColor
        }
    }

    private func eventIcon(for kind: ResponseCardMetrics.EventKind) -> String {
        switch kind {
        case .warning:   return "exclamationmark.triangle.fill"
        case .search:    return "magnifyingglass"
        case .completed: return "checkmark.circle.fill"
        case .tool:      return "wrench.and.screwdriver.fill"
        }
    }

    @ViewBuilder
    private var bodyContent: some View {
        switch state.phase {
        case .idle:
            idleContent
        case .failed(let message):
            failedContent(message)
        case .streaming:
            if state.text.isEmpty {
                connectingContent
            } else {
                responseText
            }
        case .finished:
            responseText
        }
    }

    private var idleContent: some View {
        VStack(spacing: 12) {
            Image(systemName: "tray.and.arrow.down")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(accentColor.opacity(0.72))
                .frame(width: 58, height: 58)
                .background(accentColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(spacing: 4) {
                Text("等待本轮发送")
                    .font(.system(.headline, design: .rounded).weight(.bold))
                Text("发送后会自动流式滚动到底部。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 230)
    }

    private var connectingContent: some View {
        VStack(spacing: 12) {
            ZStack {
                Circle()
                    .fill(accentColor.opacity(isDark ? 0.16 : 0.10))
                    .frame(width: 44, height: 44)
                ProgressView()
                    .controlSize(.small)
                    .tint(accentColor)
            }
            VStack(spacing: 4) {
                Text(state.reasoning.isEmpty ? "正在建立连接..." : "正在等待正文输出...")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.primary.opacity(0.84))
                Text(config.model)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 200)
    }

    private func failedContent(_ message: String) -> some View {
        let diagnosis = ResponseCardMetrics.diagnoseError(message)
        let tone: Color = diagnosis.isWarningLevel ? .orange : .red

        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(tone.opacity(isDark ? 0.22 : 0.14))
                    Image(systemName: diagnosis.symbol)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(tone)
                }
                .frame(width: 34, height: 34)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(diagnosis.title)
                            .font(.system(.subheadline, design: .rounded).weight(.bold))
                            .foregroundStyle(tone)
                            .lineLimit(2)
                        if let status = diagnosis.httpStatus {
                            Text("HTTP \(status)")
                                .font(.system(.caption2, design: .monospaced).weight(.bold))
                                .monospacedDigit()
                                .foregroundStyle(tone)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(tone.opacity(isDark ? 0.20 : 0.12), in: Capsule())
                        }
                    }
                    Text(config.displayName)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }

            HStack(alignment: .top, spacing: 7) {
                Image(systemName: "lightbulb.min")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tone.opacity(0.9))
                    .padding(.top, 1)
                Text(diagnosis.suggestion)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(isDark ? 0.86 : 0.78))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone.opacity(isDark ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Text("原始错误详情")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Button {
                        Platform.copyText(message)
                        withAnimation(.easeInOut(duration: 0.15)) { copiedError = true }
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.5))
                            withAnimation(.easeInOut(duration: 0.15)) { copiedError = false }
                        }
                    } label: {
                        Label(copiedError ? "已复制" : "复制详情", systemImage: copiedError ? "checkmark" : "doc.on.doc")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(copiedError ? .green : tone)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .frame(minHeight: TapTarget.chipHeight ?? 26)
                            .background((copiedError ? Color.green : tone).opacity(isDark ? 0.16 : 0.10), in: Capsule())
                    }
                    .buttonStyle(.borderless)
                }

                let errorBody = Text(message)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary.opacity(isDark ? 0.80 : 0.74))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)

                eraseView(errorBody)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(
                        Color.platformTextBackground.opacity(isDark ? 0.36 : 0.65),
                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(tone.opacity(isDark ? 0.22 : 0.14), lineWidth: 1)
                    }
            }
        }
        .padding(isNarrow ? 12 : 14)
        .background(tone.opacity(isDark ? 0.10 : 0.055), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(tone.opacity(isDark ? 0.28 : 0.18), lineWidth: 1)
        }
        .frame(maxWidth: .infinity, minHeight: 200, alignment: .topLeading)
    }

    @ViewBuilder
    private var responseText: some View {
        if state.text.isEmpty {
            Text("...")
                .font(.system(.body, design: .rounded))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 10) {
                // 回答列已有复制/导出入口;这里关闭 textSelection,避开 TextLayout
                // 选择层与 ScrollViewReader 锚点互相触发布局。
                MarkdownText(text: state.text, streaming: isStreamingPhase, selectable: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // 折叠态:同时限制行数与最大视觉高度 + 多段底部渐隐,避免多段落长文在折叠态依然过长。
                    .frame(maxHeight: isCollapsed ? collapsedMaxHeight : nil, alignment: .top)
                    .clipped()
                    .mask(isCollapsed ? AnyView(collapseMask) : AnyView(Rectangle()))

                if canCollapse {
                    expandToggle
                }
            }
        }
    }

    private var collapsedMaxHeight: CGFloat {
        LongAnswerFoldPolicy.collapsedMaxHeight
    }

    /// 是否具备折叠能力:已完成且文本超过阈值(streaming 期间不折叠,避免影响自动滚动)。
    private var canCollapse: Bool {
        guard case .finished = state.phase else { return false }
        return state.charCount > collapseThreshold
    }

    /// 当前是否处于折叠态。
    private var isCollapsed: Bool {
        canCollapse && !expanded
    }

    /// 折叠态多段底部渐隐遮罩：前 62% 完全清晰，后 38% 平滑消融，自然引导点击展开。
    private var collapseMask: some View {
        LinearGradient(
            stops: [
                .init(color: .black, location: 0.0),
                .init(color: .black, location: 0.62),
                .init(color: .black.opacity(0.84), location: 0.76),
                .init(color: .black.opacity(0.24), location: 0.91),
                .init(color: .clear, location: 1.0)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var expandToggle: some View {
        Button {
            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                expanded.toggle()
            }
        } label: {
            let toggleLabel = HStack(spacing: 6) {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 11, weight: .bold))
                Text(
                    expanded
                        ? "收起长文"
                        : "展开全文 · \(ResponseCardMetrics.formattedCharCount(state.charCount))"
                )
                .font(.caption.weight(.semibold))
                .monospacedDigit()
            }
            .foregroundStyle(accentColor)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(minHeight: TapTarget.chipHeight ?? 32)

            eraseView(toggleLabel)
                .background {
                    ZStack {
                        Capsule().fill(.ultraThinMaterial)
                        Capsule().fill(accentColor.opacity(isDark ? 0.18 : 0.10))
                    }
                }
                .overlay {
                    Capsule()
                        .strokeBorder(accentColor.opacity(isDark ? 0.38 : 0.25), lineWidth: 1)
                }
                .shadow(color: accentColor.opacity(isDark ? 0.18 : 0.10), radius: 8, x: 0, y: 3)
                .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, isCollapsed ? -14 : 2)
        .accessibilityLabel(expanded ? "收起长文" : "展开全文")
    }
}

/// 高频刷新的底部耗时/首字/吐字速度/字数统计独立观察子视图：
/// 仅在底部指标条内读取 `state.charCount / elapsedSeconds / ttftMs / tokensPerSecond / tokens`，
/// 与卡片外框、头部和滚动区域彻底解耦。
private struct ResponseFooterBarView: View {
    let config: ProviderConfig
    let state: ResponseState
    let accentColor: Color
    let isNarrow: Bool
    let isDark: Bool

    @State private var copied = false

    private var isStreamingPhase: Bool {
        if case .streaming = state.phase { return true }
        return false
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                footerMetrics
                Spacer(minLength: 6)
                copyButton
            }
            WrappingHStack(horizontalSpacing: 7, verticalSpacing: 6) {
                footerMetrics
                copyButton
            }
        }
    }

    @ViewBuilder
    private var footerMetrics: some View {
        if let s = state.elapsedSeconds {
            footerPill(ResponseCardMetrics.formattedElapsed(s), icon: "clock")
        }
        if isNarrow {
            if let summary = ResponseCardMetrics.compactTelemetrySummary(
                ttftMs: state.ttftMs,
                tokensPerSecond: state.tokensPerSecond,
                isNarrow: true
            ) {
                footerPill(summary, icon: "bolt.fill", highlighted: isStreamingPhase)
            }
        } else {
            if let ttft = state.ttftMs {
                footerPill("首字 \(ResponseCardMetrics.formattedTTFT(ttft))", icon: "bolt.fill")
            }
            if let tps = state.tokensPerSecond {
                footerPill(
                    ResponseCardMetrics.formattedTPS(tps),
                    icon: "speedometer",
                    highlighted: isStreamingPhase
                )
            }
        }
        if !state.text.isEmpty {
            footerPill(
                ResponseCardMetrics.formattedCharCount(state.charCount),
                icon: "text.alignleft",
                highlighted: isStreamingPhase
            )
        }
        if state.inputTokens > 0 || state.outputTokens > 0 {
            TokenCostPill(
                usage: TurnTokenUsage(input: state.inputTokens, output: state.outputTokens, cachedInput: state.cachedInputTokens),
                model: config.model, providerKind: config.kind
            )
        }
    }

    private var copyButton: some View {
        Button {
            Platform.copyText(state.text)
            withAnimation(.easeInOut(duration: 0.15)) { copied = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.easeInOut(duration: 0.15)) { copied = false }
            }
        } label: {
            let labelBase = Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.caption.weight(.semibold))
                .foregroundStyle(copied ? .green : .secondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)

            eraseView(labelBase)
                .frame(minHeight: TapTarget.chipHeight)
                .background(
                    (copied ? Color.green : Color.secondary).opacity(isDark ? 0.16 : 0.10),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(
                        (copied ? Color.green : (isDark ? Color.white : Color.primary)).opacity(copied ? 0.30 : (isDark ? 0.10 : 0.06)),
                        lineWidth: 1
                    )
                }
                .fixedSize()
        }
        .buttonStyle(.borderless)
        .disabled(state.text.isEmpty)
        .help("复制本列回答")
    }

    private func footerPill(_ text: String, icon: String, highlighted: Bool = false) -> some View {
        let base = Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(highlighted ? accentColor : Color.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 8)

        return eraseView(base)
            .padding(.vertical, 4.5)
            .background(
                highlighted
                    ? accentColor.opacity(isDark ? 0.16 : 0.10)
                    : Color.secondary.opacity(isDark ? 0.14 : 0.08),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(
                    highlighted
                        ? accentColor.opacity(isDark ? 0.30 : 0.20)
                        : (isDark ? Color.white.opacity(0.08) : Color.primary.opacity(0.05)),
                    lineWidth: 1
                )
            }
            .fixedSize()
    }
}

// MARK: - 深度思考折叠抽屉（ResponseColumnView 专用升级版）

/// 面向 Duo 双屏窄列与桌面宽列的深度思考（Reasoning）折叠抽屉：
/// - 流式思考中通过已输出字数驱动轻量动态微光扫掠（零额外定时器，避免多列并发空转 CPU）；
/// - 展示实时字数摘要与收起态单行摘录；
/// - 展开后带左侧渐变引导竖线、柔和衬底与一键复制思考过程。
@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

private struct ResponseReasoningDrawer: View {
    let reasoning: String
    let streaming: Bool
    let hasAnswerStarted: Bool
    let tint: Color
    let isNarrow: Bool

    @State private var userExpanded: Bool? = nil
    @State private var copied = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.panelColumnWidth) private var panelColumnWidth
    @Environment(\.duoViewportMetrics) private var viewportMetrics

    private static let liveVisibleReasoningChars = 8_000

    private var isDark: Bool { colorScheme == .dark }
    private var isThinkingActive: Bool { streaming && !hasAnswerStarted }
    private var charCount: Int { reasoning.utf16.count }

    /// `ResponseColumnView` 主要承载多模型并发列；窄列（含外屏堆叠或内屏双列）或矮横屏默认用 3–4 行实时尾窗。
    private var displayMode: ReasoningDisplayPolicy.Mode {
        ReasoningDisplayPolicy.resolve(
            isThinkingActive: isThinkingActive,
            userExpanded: userExpanded,
            panelColumnWidth: panelColumnWidth,
            viewportHeight: viewportMetrics.size.height,
            concurrentPanelCount: isNarrow ? 2 : 1,
            isNarrow: isNarrow
        )
    }

    private var expanded: Bool {
        if case .expandedScrollable = displayMode { return true }
        return false
    }

    private var isLiveTicker: Bool {
        if case .liveTicker = displayMode { return true }
        return false
    }

    /// 根据实时流入字数计算的轻量微光位置（0.0...1.0），无额外动画计时器开销。
    private var shimmerOffset: CGFloat {
        guard isThinkingActive else { return 0 }
        let bucket = (charCount / 24) % 10
        return CGFloat(bucket) / 9.0
    }

    private var displayReasoning: String {
        if streaming, Self.isLonger(reasoning, than: Self.liveVisibleReasoningChars) {
            return "…\n" + String(reasoning.suffix(Self.liveVisibleReasoningChars))
        }
        if Self.isLonger(reasoning, than: ResponseState.maxReasoningChars) {
            return String(reasoning.prefix(ResponseState.maxReasoningChars)) + "…"
        }
        return reasoning
    }

    private var previewLine: String? {
        guard !expanded, !isLiveTicker, !isThinkingActive else { return nil }
        return ResponseCardMetrics.reasoningPreviewLine(reasoning, maxChars: isNarrow ? 44 : 72)
    }

    var body: some View {
        if !reasoning.isEmpty {
            let styledCard = VStack(alignment: .leading, spacing: 0) {
                drawerHeader
                switch displayMode {
                case .collapsed:
                    EmptyView()
                case .liveTicker(let maxLines):
                    liveTickerBody(maxLines: maxLines)
                case .expandedScrollable(let maxHeight):
                    drawerBody(maxHeight: maxHeight)
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .background(
                tint.opacity(isDark ? (expanded ? 0.085 : 0.065) : (expanded ? 0.048 : 0.038)),
                in: RoundedRectangle(cornerRadius: 13, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(
                        tint.opacity(isThinkingActive ? (isDark ? 0.36 : 0.26) : (isDark ? 0.20 : 0.14)),
                        lineWidth: 1
                    )
            }
            .clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            .frame(maxWidth: .infinity, alignment: .leading)

            eraseView(styledCard)
                .onChange(of: isThinkingActive) { _, active in
                    guard !active, userExpanded == nil else { return }
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        userExpanded = nil
                    }
                }
                .onChange(of: streaming) { _, nowStreaming in
                    if !nowStreaming, userExpanded == nil {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            userExpanded = nil
                        }
                    }
                }
        }
    }

    private var drawerHeader: some View {
        Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                userExpanded = !expanded
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 7, style: .continuous)
                            .fill(tint.opacity(isDark ? 0.24 : 0.14))
                        if isThinkingActive {
                            ProgressView()
                                .controlSize(.mini)
                                .tint(tint)
                                .scaleEffect(0.75)
                        } else {
                            Image(systemName: "brain")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(tint)
                        }
                    }
                    .frame(width: 24, height: 24)

                    Text(isThinkingActive ? "深度思考中" : "深度思考")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint)
                        .lineLimit(1)

                    let summaryBase = Text(ResponseCardMetrics.reasoningSummary(charCount: charCount, isThinkingActive: isThinkingActive))
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(isThinkingActive ? tint.opacity(0.92) : Color.secondary)
                        .lineLimit(1)

                    eraseView(summaryBase)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(
                            (isThinkingActive ? tint : Color.secondary).opacity(isDark ? 0.18 : 0.10),
                            in: Capsule()
                        )

                    Spacer(minLength: 4)

                    HStack(spacing: 3) {
                        if isLiveTicker {
                            Text("展开全文")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(tint.opacity(0.84))
                        } else if !isNarrow {
                            Text(expanded ? "收起" : "展开")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(tint.opacity(0.84))
                        }
                        Image(systemName: "chevron.down")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(tint)
                            .rotationEffect(.degrees(expanded ? 180 : 0))
                    }
                }

                if let snippet = previewLine {
                    Text(snippet)
                        .font(.caption2)
                        .foregroundStyle(.secondary.opacity(0.86))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .padding(.leading, 32)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, minHeight: TapTarget.chipHeight ?? 36, alignment: .leading)
            .background {
                if isThinkingActive {
                    LinearGradient(
                        stops: [
                            .init(color: .clear, location: max(0, shimmerOffset - 0.25)),
                            .init(color: tint.opacity(isDark ? 0.20 : 0.13), location: shimmerOffset),
                            .init(color: .clear, location: min(1, shimmerOffset + 0.25))
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                    .animation(.easeInOut(duration: 0.22), value: shimmerOffset)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "收起深度思考" : "展开深度思考")
    }

    /// 零嵌套 ScrollView 的 3–4 行实时尾部滚动摘录（~68pt），绝不劫持外层聊天滑动。
    private func liveTickerBody(maxLines: Int) -> some View {
        let excerpt = ReasoningDisplayPolicy.liveTailExcerpt(from: reasoning, maxLines: maxLines)
        let tickerContent = VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(tint.opacity(isDark ? 0.16 : 0.10))
                .frame(height: 1)

            HStack(alignment: .top, spacing: 8) {
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(tint.opacity(0.68))
                    .frame(width: 2.5)
                    .padding(.vertical, 2)

                let textNode = Text(excerpt.isEmpty ? "…" : excerpt)
                    .font(.system(.caption, design: .default))
                    .lineSpacing(3)
                    .foregroundStyle(.secondary)
                    .lineLimit(maxLines)

                eraseView(textNode)
                    .truncationMode(.head)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color.platformTextBackground.opacity(isDark ? 0.16 : 0.30))
        }

        return eraseView(tickerContent)
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                    userExpanded = true
                }
            }
    }

    private func drawerBody(maxHeight: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(tint.opacity(isDark ? 0.18 : 0.12))
                .frame(height: 1)

            HStack(alignment: .top, spacing: 10) {
                // 左侧渐变引导竖线
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(isThinkingActive ? 0.88 : 0.62),
                                tint.opacity(0.16)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 3)
                    .padding(.vertical, 2)

                VStack(alignment: .leading, spacing: 6) {
                    ScrollView {
                        let bodyText = Text(displayReasoning)
                            .font(.system(.caption, design: .default))
                            .lineSpacing(4)
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)

                        eraseView(bodyText)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 2)
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(maxHeight: maxHeight)

                    if !streaming {
                        HStack {
                            Spacer(minLength: 0)
                            Button {
                                Platform.copyText(reasoning)
                                withAnimation(.easeInOut(duration: 0.15)) { copied = true }
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(1.4))
                                    withAnimation(.easeInOut(duration: 0.15)) { copied = false }
                                }
                            } label: {
                                let copyPill = Label(copied ? "已复制思考" : "复制思考", systemImage: copied ? "checkmark" : "doc.on.doc")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(copied ? .green : .secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3.5)

                                eraseView(copyPill)
                                    .background(
                                        (copied ? Color.green : Color.secondary).opacity(isDark ? 0.16 : 0.09),
                                        in: Capsule()
                                    )
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 9)
            .background(Color.platformTextBackground.opacity(isDark ? 0.18 : 0.34))
        }
    }

    private static func isLonger(_ text: String, than limit: Int) -> Bool {
        guard let idx = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex) else {
            return false
        }
        return idx < text.endIndex
    }
}
