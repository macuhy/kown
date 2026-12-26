#if os(macOS)
import SwiftUI
import AppKit
import Carbon.HIToolbox

/// 菜单栏智能体快问面板：
/// - 顶部集成 `AgentRunExecutor.shared` 待人工审批任务迷你提醒条（一键批准 / 拒绝，无需切主窗口）；
/// - 一键开启「联网/工具增强模式」（复用 `MultiSearchClient` / `fetch_url` / `EventKit` / 已连接 MCP 工具）；
/// - 支持就地流式快答 + 工具步骤/来源展示，以及一键「转入主窗口议会深挖」；
/// - 底部保留剪贴板快捷动作区。
struct QuickAskView: View {
    @Bindable var viewModel: AppViewModel
    @State private var text = ""
    /// 菜单栏智能体快问运行时（支持工具调用与流式回答）。
    @State private var quickRunner = MacQuickAgentRunner()
    /// 菜单栏剪贴板动作(翻译/总结/解释)的运行状态。
    @State private var clipboardRunner = ClipboardActionRunner()
    @State private var focusTask: Task<Void, Never>?
    @FocusState private var focused: Bool

    /// 直接观察全局 `AgentRunExecutor.shared`，实时反映待审批任务队列变化。
    private let agentExecutor: AgentRunExecutor = .shared

    private var pendingApprovals: [PendingApprovalSummary] {
        PendingApprovalSummaryBuilder.pendingSummaries(from: agentExecutor)
    }

    private var capabilities: [MacQuickAgentToolkit.CapabilityBadge] {
        if quickRunner.isRunning || !quickRunner.activeCapabilities.isEmpty {
            return quickRunner.activeCapabilities
        }
        return quickRunner.previewCapabilities(viewModel: viewModel)
    }

    var body: some View {
        let mode = viewModel.activeMode
        return VStack(alignment: .leading, spacing: 11) {
            if !pendingApprovals.isEmpty {
                pendingApprovalBar
            }

            headerBar(mode: mode)

            if quickRunner.toolEnhancedEnabled, !capabilities.isEmpty {
                capabilityStrip
            }

            TextField("输入问题，回车就地快答…", text: $text, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...5)
                .padding(.horizontal, 12)
                .padding(.vertical, 9)
                .background(Color.platformControlBackground.opacity(0.48), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(focused ? mode.kownTint.opacity(0.42) : Color.primary.opacity(0.10), lineWidth: focused ? 1.5 : 1)
                }
                .focused($focused)
                .onSubmit(runQuickAsk)

            actionRow(mode: mode)

            if quickRunner.isRunning || quickRunner.hasOutput {
                quickAnswerArea(mode: mode)
            }

            Divider()

            ClipboardActionsSection(viewModel: viewModel, runner: clipboardRunner)
        }
        .padding(15)
        .frame(width: 400)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [mode.kownTint.opacity(0.10), mode.kownSecondaryTint.opacity(0.05), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .onAppear {
            focusTask?.cancel()
            focusTask = Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(120))
                guard !Task.isCancelled else { return }
                focused = true
            }
        }
        .onDisappear {
            focusTask?.cancel()
            focusTask = nil
            focused = false
        }
    }

    // MARK: - 顶部待人工审批任务迷你提醒条

    private var pendingApprovalBar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "exclamationmark.shield.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
                Text("待人工审批 (\(pendingApprovals.count))")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                Spacer()
                Text("无需切回主窗口")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            ForEach(pendingApprovals.prefix(2)) { item in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 5) {
                        Text(item.riskLevel.displayName)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(riskColor(for: item.riskLevel))
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(riskColor(for: item.riskLevel).opacity(0.15), in: Capsule())

                        Text(item.runTitle)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .truncationMode(.tail)

                        Spacer(minLength: 4)
                    }

                    Text(item.compactBannerLine)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)

                    HStack(spacing: 6) {
                        Text(item.riskReason)
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 4)
                        Button {
                            _ = agentExecutor.reject(item.runID, reason: "菜单栏快捷拒绝审批")
                        } label: {
                            Label("拒绝", systemImage: "xmark")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .tint(.red)
                        .controlSize(.mini)
                        .accessibilityLabel("拒绝审批 \(item.runTitle)")

                        Button {
                            _ = agentExecutor.approve(item.runID)
                        } label: {
                            Label("批准", systemImage: "checkmark")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(.green)
                        .controlSize(.mini)
                        .accessibilityLabel("批准审批 \(item.runTitle)")
                    }
                }
                .padding(8)
                .background(Color.platformControlBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if pendingApprovals.count > 2 {
                Text("还有 \(pendingApprovals.count - 2) 项高危调用待审批，可在主窗口运行中心查看全部。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.orange.opacity(0.11))
        )
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        }
    }

    // MARK: - 标题栏 & 工具增强开关

    private func headerBar(mode: ConversationMode) -> some View {
        HStack(spacing: 10) {
            KownModeMark(mode: mode, size: 32)
            VStack(alignment: .leading, spacing: 2) {
                Text("快速提问")
                    .font(.headline.weight(.bold))
                Text(quickRunner.toolEnhancedEnabled ? "智能体模式：可联网、读网页、写提醒与调 MCP" : "轻量模式：纯模型直答（无工具调用）")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    quickRunner.toolEnhancedEnabled.toggle()
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: quickRunner.toolEnhancedEnabled ? "sparkles" : "bolt.slash")
                        .font(.caption2.weight(.bold))
                    Text(quickRunner.toolEnhancedEnabled ? "工具增强" : "纯聊")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(quickRunner.toolEnhancedEnabled ? mode.kownTint : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(
                    (quickRunner.toolEnhancedEnabled ? mode.kownTint.opacity(0.14) : Color.primary.opacity(0.06)),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(
                        quickRunner.toolEnhancedEnabled ? mode.kownTint.opacity(0.28) : Color.primary.opacity(0.12),
                        lineWidth: 1
                    )
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(quickRunner.toolEnhancedEnabled ? "关闭工具增强，切换纯聊模式" : "开启工具增强智能体模式")
            .help("开启后菜单栏快问自动装配联网搜索、网页精读、日程提醒与已连接 MCP 工具")
        }
    }

    private var capabilityStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 5) {
                ForEach(capabilities) { badge in
                    HStack(spacing: 3) {
                        Image(systemName: badge.symbol)
                            .font(.system(size: 9, weight: .semibold))
                        Text(badge.title)
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(Color.platformControlBackground.opacity(0.65), in: Capsule())
                }
            }
        }
    }

    // MARK: - 操作按钮区

    private func actionRow(mode: ConversationMode) -> some View {
        HStack(spacing: 8) {
            Button {
                handoffToMainCouncil()
            } label: {
                Label("转入主窗口议会深挖", systemImage: "person.3.sequence.fill")
                    .font(.caption.weight(.medium))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .accessibilityLabel("转入主窗口多模型议会深挖")
            .help("在主窗口开启多模型议会，围绕当前问题与快答初稿交叉深挖")

            Spacer()

            if quickRunner.isRunning {
                Button {
                    quickRunner.cancel()
                } label: {
                    Label("停止", systemImage: "stop.fill")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .tint(.red)
                .controlSize(.small)
                .accessibilityLabel("停止快速提问生成")
            } else {
                Button("快答", action: runQuickAsk)
                    .buttonStyle(.borderedProminent)
                    .tint(mode.kownTint)
                    .controlSize(.small)
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .accessibilityLabel("发送快速提问")
            }
        }
    }

    // MARK: - 就地流式快答 & 工具步骤展示区

    @ViewBuilder
    private func quickAnswerArea(mode: ConversationMode) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if quickRunner.isConnectingMCP {
                    ProgressView().controlSize(.mini)
                    Text("正在连接 MCP 工具…")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if quickRunner.isRunning {
                    ProgressView().controlSize(.mini)
                    Text(quickRunner.isThinking ? "思考中…" : (quickRunner.toolSteps.last(where: { $0.status == .running })?.displayName ?? "生成中…"))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                } else if !quickRunner.providerName.isEmpty {
                    Text("由 \(quickRunner.providerName) 生成")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    quickRunner.clear()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空快答结果")
                .help("清空快答结果")
            }

            if !quickRunner.toolSteps.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(quickRunner.toolSteps) { step in
                            HStack(spacing: 3) {
                                Image(systemName: stepIcon(for: step))
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(stepColor(for: step))
                                Text(step.resultSummary ?? step.displayName)
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(Color.platformControlBackground.opacity(0.9), in: Capsule())
                        }
                    }
                }
            }

            if let err = quickRunner.errorText {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            } else {
                ScrollView {
                    Text(quickRunner.answer.isEmpty && quickRunner.isRunning
                         ? (quickRunner.isThinking ? "思考中…" : "正在调动工具与模型…")
                         : quickRunner.answer)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                        .foregroundStyle(quickRunner.answer.isEmpty ? .secondary : .primary)
                }
                .frame(minHeight: 48, maxHeight: 180)
            }

            if !quickRunner.sources.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(Array(quickRunner.sources.prefix(5).enumerated()), id: \.element.url) { idx, src in
                            if let url = URL(string: src.url) {
                                Link(destination: url) {
                                    Text("[\(idx + 1)] \(src.title)")
                                        .font(.caption2)
                                        .lineLimit(1)
                                        .frame(maxWidth: 150)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(mode.kownTint.opacity(0.10), in: Capsule())
                                }
                            }
                        }
                    }
                }
            }

            if !quickRunner.answer.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                HStack(spacing: 6) {
                    Spacer()
                    Button {
                        Platform.copyText(quickRunner.answer.trimmingCharacters(in: .whitespacesAndNewlines))
                    } label: {
                        Label("复制", systemImage: "doc.on.doc")
                            .font(.caption2)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)

                    Button {
                        handoffToMainCouncil()
                    } label: {
                        Label("议会深挖", systemImage: "arrow.up.forward.app")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(mode.kownTint)
                    .controlSize(.mini)
                }
            }
        }
        .padding(9)
        .background(Color.platformControlBackground.opacity(0.82), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 动作

    private func runQuickAsk() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        quickRunner.run(question: trimmed, viewModel: viewModel)
        text = ""
    }

    private func handoffToMainCouncil() {
        let inputTrimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let question = inputTrimmed.isEmpty ? quickRunner.lastQuestion : inputTrimmed
        let quickAnswer = inputTrimmed.isEmpty ? quickRunner.answer : ""
        let sources = inputTrimmed.isEmpty ? quickRunner.sources : []

        viewModel.newConversation(mode: .council)
        if quickRunner.toolEnhancedEnabled && viewModel.canEnableWebSearch {
            viewModel.webSearchEnabledForNextSend = true
        }

        let prompt = MacQuickAgentToolkit.buildCouncilHandoffPrompt(
            question: question,
            quickAnswer: quickAnswer,
            sources: sources
        )
        if !prompt.isEmpty {
            viewModel.prompt = prompt
            viewModel.send()
            text = ""
        } else {
            viewModel.focusInputRequest &+= 1
        }
        MacQuickAsk.activateMainWindow()
    }

    private func riskColor(for level: ToolRiskLevel) -> Color {
        switch level {
        case .critical: return .red
        case .high: return .orange
        case .medium: return .yellow
        case .safe: return .blue
        }
    }

    private func stepIcon(for step: ToolStep) -> String {
        switch step.status {
        case .running: return "hourglass"
        case .done: return "checkmark.circle.fill"
        case .error: return "exclamationmark.triangle.fill"
        }
    }

    private func stepColor(for step: ToolStep) -> Color {
        switch step.status {
        case .running: return .orange
        case .done: return .green
        case .error: return .red
        }
    }
}

/// 全局热键 + 主窗口唤起。用 Carbon RegisterEventHotKey(不需要辅助功能权限,零三方依赖)。
@MainActor
enum MacQuickAsk {
    private static var hotKey: GlobalHotKey?

    /// 注册全局热键 ⌃⌥K:唤起 Kown 主窗口并聚焦输入框。
    static func registerHotKey(viewModel: AppViewModel) {
        guard hotKey == nil else { return }
        // keyCode 40 = 'K';modifiers = control + option
        hotKey = GlobalHotKey(keyCode: UInt32(kVK_ANSI_K),
                              modifiers: UInt32(controlKey | optionKey)) {
            Task { @MainActor in
                activateMainWindow()
                // 触发输入框聚焦(InputBarView 监听该计数器)
                viewModel.focusInputRequest &+= 1
            }
        }
    }

    /// 把主窗口拉到前台并激活 App。
    static func activateMainWindow() {
        NSApp.activate(ignoringOtherApps: true)
        for window in NSApp.windows where window.canBecomeMain {
            window.makeKeyAndOrderFront(nil)
            break
        }
    }
}

/// Carbon 全局热键的轻封装。
/// 同一 app 可注册多个实例(`id` 必须互不相同):handler 里按事件携带的
/// EventHotKeyID 过滤,不是自己的热键就返回 eventNotHandledErr 让下一个 handler 接手。
final class GlobalHotKey {
    private var ref: EventHotKeyRef?
    private var handlerRef: EventHandlerRef?
    private let callback: () -> Void
    private let hotKeyID: EventHotKeyID

    init(keyCode: UInt32, modifiers: UInt32, id: UInt32 = 1, callback: @escaping () -> Void) {
        self.callback = callback
        self.hotKeyID = EventHotKeyID(signature: OSType(0x4B574E31), id: id) // 'KWN1'

        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard),
                                      eventKind: UInt32(kEventHotKeyPressed))
        let selfPtr = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, event, userData in
            guard let userData, let event else { return noErr }
            // 取出事件里的 EventHotKeyID,只响应自己注册的那一个。
            var pressedID = EventHotKeyID()
            GetEventParameter(event,
                              EventParamName(kEventParamDirectObject),
                              EventParamType(typeEventHotKeyID),
                              nil,
                              MemoryLayout<EventHotKeyID>.size,
                              nil,
                              &pressedID)
            let me = Unmanaged<GlobalHotKey>.fromOpaque(userData).takeUnretainedValue()
            guard pressedID.signature == me.hotKeyID.signature,
                  pressedID.id == me.hotKeyID.id else {
                return OSStatus(eventNotHandledErr)
            }
            me.callback()
            return noErr
        }, 1, &eventType, selfPtr, &handlerRef)

        RegisterEventHotKey(keyCode, modifiers, hotKeyID, GetApplicationEventTarget(), 0, &ref)
    }

    deinit {
        if let ref { UnregisterEventHotKey(ref) }
        if let handlerRef { RemoveEventHandler(handlerRef) }
    }
}
#endif
