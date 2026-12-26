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

    static func extractHTTPStatus(_ msg: String) -> Int? {
        let pattern = #"HTTP (\d{3})"#
        guard let range = msg.range(of: pattern, options: .regularExpression) else { return nil }
        let sub = String(msg[range])
        return sub.components(separatedBy: " ").compactMap(Int.init).first
    }
}

struct ResponseColumnView: View {
    let config: ProviderConfig
    @Bindable var state: ResponseState
    @State private var copied = false
    // 折叠/展开:超长「已完成」回答默认折叠,点按展开。
    // 仅作用于 finished 阶段的纯展示;streaming 期间不折叠,保证自动滚动正常。
    @State private var expanded = false
    /// 自动滚底节流闸:flush 每 ~50ms 触发一次 text 变更,N 列 Council 并发时 = N×20Hz 次 scrollTo,
    /// 每次都强制一次 anchor 解析 + 布局。用它把每列 scrollTo 合并到 ~8Hz。
    @State private var scrollPending = false
    /// 实测卡片宽度（仅变化 > 1pt 时更新，避免流式高度增长触发多余重绘）。
    @State private var cardWidth: CGFloat = 0
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.colorScheme) private var colorScheme
    /// 对话列实测宽度。窄聊天列里回答卡走紧凑内边距，避免 footer 被挤扁。
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    /// 超过该字符数的已完成回答默认折叠。
    private let collapseThreshold = 1_400
    /// 内容超过该字符数后,渲染高度必然远超 textBody 的 minHeight(即使被折叠成
    /// `collapsedLineLimit` 行也够),此时省略 minHeight 约束。
    /// 否则 minHeight 会逼着布局系统同步测量整列内容(含 MarkdownText)再与最小值
    /// 比较,Council/Compare 多列并发时切回会话瞬间主线程被 N 列测量卡住。
    private let minHeightSkipThreshold = 2_000
    /// 折叠态最多显示的行数。
    private let collapsedLineLimit = 14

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
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(accentGradient)
                .frame(height: isNarrow ? 3 : 3.5)

            header
                .padding(.horizontal, horizontalPadding)
                .padding(.top, isTightLayout ? 11 : 14)
                .padding(.bottom, isTightLayout ? 9 : 11)

            separator
            textBody
            separator
            footer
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
        HStack(spacing: 6) {
            httpStatusBadge
            if !isStreamingPhase {
                statusDot
            }
        }
        .fixedSize()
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

    @ViewBuilder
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

    // MARK: - Body

    @ViewBuilder
    private var textBody: some View {
        if isStreamingPhase {
            ScrollViewReader { proxy in
                responseScrollContent
                    .onChange(of: state.text) { _, _ in scheduleScrollToBottom(proxy) }
                    .onChange(of: state.events.count) { _, _ in scheduleScrollToBottom(proxy) }
            }
        } else {
            responseScrollContent
        }
    }

    private var responseScrollContent: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                toolEventsBlock
                if !state.reasoning.isEmpty {
                    ReasoningDisclosure(reasoning: state.reasoning, streaming: isStreamingPhase, tint: accentColor)
                }
                bodyContent
                if isStreamingPhase {
                    Color.clear.frame(height: 1).id("bottom")
                }
            }
            .padding(horizontalPadding)
        }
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
            if case .streaming = state.phase { proxy.scrollTo("bottom") }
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
        VStack(alignment: .leading, spacing: 10) {
            Label("请求失败", systemImage: "exclamationmark.triangle.fill")
                .font(.headline)
                .foregroundStyle(.red)
            Text(message)
                .font(.body)
                .foregroundStyle(.red)
                .textSelection(.enabled)
        }
        .padding(14)
        .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.red.opacity(0.18), lineWidth: 1)
        }
        .frame(maxWidth: .infinity, minHeight: 230, alignment: .topLeading)
    }

    @ViewBuilder
    private var responseText: some View {
        if state.text.isEmpty {
            Text("...")
                .font(.system(.body, design: .rounded))
                .foregroundStyle(.tertiary)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                // 回答列已有复制/导出入口;这里关闭 textSelection,避开 TextLayout
                // 选择层与 ScrollViewReader 锚点互相触发布局。
                MarkdownText(text: state.text, streaming: isStreamingPhase, selectable: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    // 折叠态:限制行数 + 底部渐隐,提示「下面还有内容」。
                    .lineLimit(isCollapsed ? collapsedLineLimit : nil)
                    .mask(isCollapsed ? AnyView(collapseMask) : AnyView(Rectangle()))

                if canCollapse {
                    expandToggle
                }
            }
        }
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

    /// 折叠态底部渐隐遮罩。
    private var collapseMask: some View {
        LinearGradient(
            colors: [.black, .black, .black.opacity(0.08)],
            startPoint: .top,
            endPoint: .bottom
        )
    }

    private var expandToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.system(size: 10, weight: .bold))
                Text(expanded ? "收起" : "展开全部 (\(state.charCount) 字)")
                    .font(.caption.weight(.semibold))
            }
            .foregroundStyle(accentColor)
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(accentColor.opacity(0.10), in: Capsule())
            .overlay {
                Capsule().strokeBorder(accentColor.opacity(0.22), lineWidth: 1)
            }
        }
        .buttonStyle(.borderless)
        .frame(maxWidth: .infinity, alignment: .center)
        .padding(.top, 2)
    }

    private var isStreamingPhase: Bool {
        if case .streaming = state.phase { return true }
        return false
    }

    // MARK: - Footer

    private var footer: some View {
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
            Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.caption.weight(.semibold))
                .foregroundStyle(copied ? .green : .secondary)
                .lineLimit(1)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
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
        Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(highlighted ? accentColor : Color.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 8)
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

    private var phaseColor: Color {
        switch state.phase {
        case .idle:      return .gray.opacity(0.4)
        case .streaming: return accentColor
        case .finished:  return .green
        case .failed:    return .red
        }
    }

    private var providerSymbol: String {
        config.kownSymbol
    }

    private var phaseKey: String {
        switch state.phase {
        case .idle: return "idle"
        case .streaming: return "streaming"
        case .finished: return "finished"
        case .failed: return "failed"
        }
    }

    private var separator: some View {
        Rectangle()
            .fill(isDark ? Color.white.opacity(0.08) : Color.primary.opacity(0.07))
            .frame(height: 1)
    }
}
