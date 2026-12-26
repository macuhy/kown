import SwiftUI

/// Debate 模式：多模型先立论，再读彼此观点做反驳 / 修正，最后由 Chair 做主持总结。
struct DebateTurnsView: View {
    @Bindable var viewModel: AppViewModel
    let conversation: Conversation
    let liveStates: [UUID: ResponseState]
    let liveChairState: ResponseState?
    let liveDebateRounds: [DebateRound]
    let livePrompt: String?
    var liveImages: [TurnImage] = []
    let isRunning: Bool
    let livePanel: [ProviderConfig]
    let liveChair: ProviderConfig?
    /// 历史 turn 的「编辑并重发」动作(由父视图注入,打开编辑 sheet)。
    var onEditTurn: ((UUID) -> Void)? = nil
    /// 历史 turn 的追问 / 导出报告动作(由父视图注入)。
    var onFollowUpTurn: ((UUID) -> Void)? = nil
    var onExportTurn: ((UUID) -> Void)? = nil
    var onShareTurn: ((UUID) -> Void)? = nil

    @State private var collapsedTurns: Set<UUID> = []
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。Duo 内屏虽是 regular，侧栏占宽后聊天列可能不够并排两块回答。
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    private var stacksVertically: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(
            horizontal: hSizeClass,
            columnWidth: chatColumnWidth
        )
        #else
        return false
        #endif
    }

    private var turnSpacing: CGFloat { stacksVertically ? 16 : 22 }
    private var horizontalPadding: CGFloat { stacksVertically ? 10 : 18 }
    private var verticalPadding: CGFloat { stacksVertically ? 12 : 18 }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: turnSpacing) {
            ForEach(conversation.turns) { turn in
                // 显式稳定身份:切换会话时 conversation 整体替换,靠 turn.id 让 SwiftUI 做增量 diff,避免全量重建。
                historicalTurn(turn)
                    .id(turn.id)
                // 「全新上下文」截断点:分隔线提示以上轮次不再随请求发送,可点击撤销。
                if conversation.contextCutoffTurnID == turn.id {
                    ContextCutoffDivider { viewModel.clearContextCutoff() }
                }
            }
            if let livePrompt {
                liveTurn(prompt: livePrompt)
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)
    }

    private func historicalTurn(_ turn: Turn) -> some View {
        let isCollapsed = collapsedTurns.contains(turn.id)
        let rounds = (turn.debateRounds ?? []).sorted { $0.index < $1.index }
        let roundCount = max(rounds.count, 1)
        return ModeTurnCard(
            title: ConversationMode.debate.turnCardTitle,
            subtitle: isCollapsed ? TurnFold.preview(turn) : "\(roundCount) 轮立论 / 反驳 / 修正",
            icon: "quote.bubble.fill",
            tint: debateTint,
            collapsed: isCollapsed,
            summaryMeta: TurnFold.summaryMeta(
                panelCount: turn.orderedPanelConfigs.count,
                imageCount: turn.images?.count ?? 0,
                badge: "\(roundCount) 轮交锋"
            ),
            onToggleCollapse: { TurnFold.toggle(turn.id, in: &collapsedTurns) }
        ) {
            PromptBubble(prompt: turn.prompt, timestamp: turn.timestamp, images: turn.images ?? [],
                         onFork: { viewModel.forkConversation(fromTurnID: turn.id) },
                         onEdit: onEditTurn.map { f in { f(turn.id) } },
                         onFollowUp: onFollowUpTurn.map { f in { f(turn.id) } },
                         onExportReport: onExportTurn.map { f in { f(turn.id) } },
                         onShareImage: onShareTurn.map { f in { f(turn.id) } })

            if rounds.isEmpty {
                // 兼容极早期/异常数据：没有 debateRounds 时展示最终 panel 结果。
                panelStack(count: turn.orderedPanelConfigs.count) {
                    ForEach(turn.orderedPanelConfigs) { cfg in
                        let key = cfg.id.uuidString
                        HistoricalResponseCard(
                            config: cfg,
                            text: turn.responses[key] ?? "",
                            error: turn.errors[key],
                            onRetry: turn.errors[key] != nil ? {
                                viewModel.retryProvider(turnID: turn.id, configID: cfg.id)
                            } : nil,
                            isRetrying: viewModel.isRetrying(turnID: turn.id, configID: cfg.id),
                            reasoning: turn.reasoningByProvider?[key],
                            tokenUsage: turn.tokenUsage?[key],
                            sources: turn.sourcesByProvider?[key] ?? [],
                            knowledgeSources: turn.knowledgeSources ?? []
                        )
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            } else {
                ForEach(Array(rounds.enumerated()), id: \.element.id) { offset, round in
                    if offset > 0 {
                        phaseConnector(nextLabel: "进入第 \(round.index) 轮 · \(round.title)", tint: phaseTint(for: round.index))
                    }
                    historicalRound(round, turn: turn)
                }
            }

            if let moderator = turn.chairConfig {
                FullWidthConvergenceDivider(
                    label: "主持跨栏终评",
                    icon: "person.2.wave.2.fill",
                    tint: ChairSummaryCard.Role.moderator.tint
                )
                ChairSummaryCard(
                    config: moderator,
                    text: turn.chairSummary,
                    error: turn.chairError,
                    liveText: nil,
                    isStreaming: false,
                    role: .moderator,
                    onRetry: turn.chairError != nil ? {
                        viewModel.retryChair(turnID: turn.id, target: .chair)
                    } : nil,
                    isRetrying: viewModel.isRetryingChair(turnID: turn.id, target: .chair),
                    reasoning: turn.reasoningByProvider?[moderator.id.uuidString],
                    tokenUsage: turn.tokenUsage?[moderator.id.uuidString],
                    sources: turn.sources ?? [],
                    knowledgeSources: turn.knowledgeSources ?? [],
                    regenerateProviders: viewModel.regenerateCandidates,
                    onRegenerate: { viewModel.regenerateChairWithModel(turnID: turn.id, target: .chair, newProviderID: $0) }
                )
            }
            if let writes = turn.appliedWrites, !writes.isEmpty {
                AppliedWritesStrip(
                    writes: writes,
                    onApply: { viewModel.applyWrite(turnID: turn.id, write: $0) },
                    onUndo: { viewModel.undoWrite(turnID: turn.id, write: $0) }
                )
            }
            TurnSourcesStrip(turn: turn)
        }
    }

    private func historicalRound(_ round: DebateRound, turn: Turn) -> some View {
        let cfgs = configs(for: round, snapshot: turn.providerSnapshot, fallbackOrder: turn.panelOrder)
        let tint = phaseTint(for: round.index)
        return VStack(alignment: .leading, spacing: stacksVertically ? 10 : 12) {
            roundHeader(index: round.index, title: round.title, participantCount: cfgs.count, live: false)
            panelStack(count: cfgs.count) {
                ForEach(cfgs) { cfg in
                    let key = cfg.id.uuidString
                    HistoricalResponseCard(
                        config: cfg,
                        text: round.responses[key] ?? "",
                        error: round.errors[key],
                        onRetry: round.errors[key] != nil ? {
                            viewModel.retryProvider(turnID: turn.id, configID: cfg.id, roundIndex: round.index)
                        } : nil,
                        isRetrying: viewModel.isRetrying(turnID: turn.id, configID: cfg.id, roundIndex: round.index)
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .padding(stacksVertically ? 10 : 14)
        .background(roundBackground(tint: tint))
        .overlay {
            RoundedRectangle(cornerRadius: stacksVertically ? 16 : 18, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 1)
        }
    }

    private func liveTurn(prompt: String) -> some View {
        let completed = liveDebateRounds.sorted { $0.index < $1.index }
        return ModeTurnCard(
            title: ConversationMode.debate.turnCardTitle,
            subtitle: completed.isEmpty ? "模型正在立论" : "模型正在阅读彼此观点并修正",
            icon: "quote.bubble.fill",
            tint: debateTint,
            isLive: isRunning
        ) {
            PromptBubble(prompt: prompt, timestamp: Date(), images: liveImages)

            ForEach(Array(completed.enumerated()), id: \.element.id) { offset, round in
                if offset > 0 {
                    phaseConnector(nextLabel: "进入第 \(round.index) 轮 · \(round.title)", tint: phaseTint(for: round.index))
                }
                liveCompletedRound(round)
            }

            if !liveStates.isEmpty {
                let nextIndex = completed.count + 1
                let nextTitle = completed.isEmpty ? "立论" : "反驳 / 修正"
                let tint = phaseTint(for: nextIndex)
                if !completed.isEmpty {
                    phaseConnector(nextLabel: "正在进行第 \(nextIndex) 轮 · \(nextTitle)", tint: tint)
                }
                VStack(alignment: .leading, spacing: stacksVertically ? 10 : 12) {
                    roundHeader(
                        index: nextIndex,
                        title: nextTitle,
                        participantCount: livePanel.count,
                        live: isRunning
                    )
                    panelStack(count: livePanel.count) {
                        ForEach(livePanel) { cfg in
                            if let state = liveStates[cfg.id] {
                                ResponseColumnView(config: cfg, state: state)
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                        }
                    }
                }
                .padding(stacksVertically ? 10 : 14)
                .background(roundBackground(tint: tint))
                .overlay {
                    RoundedRectangle(cornerRadius: stacksVertically ? 16 : 18, style: .continuous)
                        .strokeBorder(tint.opacity(0.26), lineWidth: 1)
                }
            }

            if let moderator = liveChair, let chairState = liveChairState {
                FullWidthConvergenceDivider(
                    label: "主持实时总结",
                    icon: "person.2.wave.2.fill",
                    tint: ChairSummaryCard.Role.moderator.tint
                )
                ChairSummaryCard(
                    config: moderator,
                    text: nil,
                    error: chairErrorMessage(chairState),
                    liveText: chairState.text,
                    isStreaming: isChairStreaming(chairState),
                    role: .moderator,
                    reasoning: chairState.reasoning
                )
            }
        }
    }

    private func liveCompletedRound(_ round: DebateRound) -> some View {
        let cfgs = configs(for: round, snapshot: liveSnapshot, fallbackOrder: livePanel.map { $0.id.uuidString })
        let tint = phaseTint(for: round.index)
        return VStack(alignment: .leading, spacing: stacksVertically ? 10 : 12) {
            roundHeader(index: round.index, title: round.title, participantCount: cfgs.count, live: false)
            panelStack(count: cfgs.count) {
                ForEach(cfgs) { cfg in
                    let key = cfg.id.uuidString
                    HistoricalResponseCard(
                        config: cfg,
                        text: round.responses[key] ?? "",
                        error: round.errors[key]
                    )
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .padding(stacksVertically ? 10 : 14)
        .background(roundBackground(tint: tint))
        .overlay {
            RoundedRectangle(cornerRadius: stacksVertically ? 16 : 18, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 1)
        }
    }

    /// 辩论阶段标识：区分初轮立论与后续交锋反驳，避免窄列文字挤压与折行破碎。
    static func phaseTag(for roundIndex: Int) -> String {
        switch roundIndex {
        case ...1: return "正反立论"
        case 2:    return "交锋反驳"
        default:   return "终局修正"
        }
    }

    private func phaseIcon(for roundIndex: Int) -> String {
        switch roundIndex {
        case ...1: return "megaphone.fill"
        case 2:    return "arrow.left.arrow.right"
        default:   return "checkmark.shield.fill"
        }
    }

    private func phaseTint(for roundIndex: Int) -> Color {
        switch roundIndex {
        case ...1: return debateTint
        case 2:    return Color(red: 0.88, green: 0.42, blue: 0.24)
        default:   return Color(red: 0.14, green: 0.62, blue: 0.54)
        }
    }

    private func roundHeader(index: Int, title: String, participantCount: Int, live: Bool) -> some View {
        let tint = phaseTint(for: index)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                roundIndexBadge(index: index, tint: tint)
                Text(title)
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .lineLimit(1)
                phaseStageBadge(index: index, tint: tint)
                Spacer(minLength: 6)
                roundTrailingMeta(participantCount: participantCount, live: live, tint: tint)
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    roundIndexBadge(index: index, tint: tint)
                    Text(title)
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if live {
                        livePill(tint: tint)
                    }
                }
                HStack(spacing: 6) {
                    phaseStageBadge(index: index, tint: tint)
                    if participantCount > 0 {
                        participantPill(count: participantCount)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
    }

    private func roundIndexBadge(index: Int, tint: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: phaseIcon(for: index))
                .font(.system(size: 10, weight: .bold))
            Text("R\(index)")
                .font(.system(.caption2, design: .monospaced).weight(.heavy))
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .leading, endPoint: .trailing),
            in: Capsule()
        )
        .fixedSize()
    }

    private func phaseStageBadge(index: Int, tint: Color) -> some View {
        Text(Self.phaseTag(for: index))
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(tint.opacity(0.11), in: Capsule())
            .overlay {
                Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 1)
            }
            .fixedSize()
    }

    @ViewBuilder
    private func roundTrailingMeta(participantCount: Int, live: Bool, tint: Color) -> some View {
        HStack(spacing: 6) {
            if participantCount > 0 {
                participantPill(count: participantCount)
            }
            if live {
                livePill(tint: tint)
            }
        }
        .fixedSize()
    }

    private func participantPill(count: Int) -> some View {
        Label("\(count) 辩手", systemImage: "person.2.fill")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.10), in: Capsule())
            .fixedSize()
    }

    private func livePill(tint: Color) -> some View {
        HStack(spacing: 5) {
            ProgressView().controlSize(.small)
            Text("交锋中")
                .font(.caption2.weight(.bold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 1)
        }
        .fixedSize()
    }

    private func phaseConnector(nextLabel: String, tint: Color) -> some View {
        HStack(spacing: 8) {
            Rectangle()
                .fill(tint.opacity(0.22))
                .frame(height: 1)
                .frame(maxWidth: .infinity)
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(nextLabel)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(tint.opacity(0.09), in: Capsule())
            .fixedSize()
            Rectangle()
                .fill(tint.opacity(0.22))
                .frame(height: 1)
                .frame(maxWidth: .infinity)
        }
        .padding(.vertical, 1)
    }

    @ViewBuilder
    private func panelStack<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        if stacksVertically {
            VStack(alignment: .leading, spacing: 14) { content() }
        } else {
            AdaptivePanelGrid(
                minColumnWidth: 540,
                dualColumnThreshold: AdaptivePanelGrid<Content>.duoDualColumnMinWidth,
                count: count
            ) { content() }
        }
    }

    private func roundBackground(tint: Color) -> some View {
        let corner: CGFloat = stacksVertically ? 16 : 18
        return ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.platformControlBackground.opacity(0.28))
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.08), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }

    private var debateTint: Color {
        ConversationMode.debate.kownTint
    }

    private func configs(
        for round: DebateRound,
        snapshot: [String: ProviderConfig],
        fallbackOrder: [String]
    ) -> [ProviderConfig] {
        let order = round.panelOrder.isEmpty ? fallbackOrder : round.panelOrder
        return order.compactMap { snapshot[$0] }
    }

    private var liveSnapshot: [String: ProviderConfig] {
        Dictionary(uniqueKeysWithValues: livePanel.map { ($0.id.uuidString, $0) })
    }

    private func isChairStreaming(_ state: ResponseState) -> Bool {
        if case .streaming = state.phase { return true }
        return false
    }

    private func chairErrorMessage(_ state: ResponseState) -> String? {
        if case .failed(let msg) = state.phase { return msg }
        return nil
    }
}
