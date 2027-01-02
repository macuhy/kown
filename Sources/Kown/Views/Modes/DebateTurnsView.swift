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
    @State private var collapsedRounds: Set<String> = []
    @State private var steeringDrafts: [UUID: String] = [:]
    @State private var expandedSteeringTurns: Set<UUID> = []
    @State private var liveSteeringDraft: String = ""
    @State private var showLiveSteeringComposer: Bool = false
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。Duo 内屏虽是 regular，侧栏占宽后聊天列可能不够并排两块回答。
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.duoLayoutContext) private var duoContext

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
        let listStage = LazyVStack(alignment: .leading, spacing: turnSpacing) {
            ForEach(conversation.turns) { turn in
                // 显式稳定身份:切换会话时 conversation 整体替换,靠 turn.id 让 SwiftUI 做增量 diff,避免全量重建。
                eraseView(historicalTurn(turn))
                    .id(turn.id)
                // 「全新上下文」截断点:分隔线提示以上轮次不再随请求发送,可点击撤销。
                if conversation.contextCutoffTurnID == turn.id {
                    ContextCutoffDivider { viewModel.clearContextCutoff() }
                }
            }
            if let livePrompt {
                eraseView(liveTurn(prompt: livePrompt))
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)

        eraseView(listStage)
            .onChange(of: conversation.turns.count) { _, _ in
                viewModel.consumePendingLiveDebateActionIfNeeded(for: conversation.id)
            }
            .onChange(of: isRunning) { _, runningNow in
                if !runningNow {
                    viewModel.consumePendingLiveDebateActionIfNeeded(for: conversation.id)
                }
            }
    }

    private func historicalTurn(_ turn: Turn) -> some View {
        let isCollapsed = collapsedTurns.contains(turn.id)
        let rounds = (turn.debateRounds ?? []).sorted { $0.index < $1.index }
        let roundCount = max(rounds.count, 1)
        let convergenceReports = DebateConvergenceAnalyzer.analyzeCached(rounds: rounds)
        let convergenceByRound = Dictionary(uniqueKeysWithValues: convergenceReports.map { ($0.currentRoundIndex, $0) })
        let latestConvergence = convergenceReports.last
        let summaryBadge = (latestConvergence?.isHighlyConverged == true)
            ? "\(roundCount) 轮 · 已高度收敛"
            : "\(roundCount) 轮交锋"
        return ModeTurnCard(
            title: ConversationMode.debate.turnCardTitle,
            subtitle: isCollapsed ? TurnFold.preview(turn) : "\(roundCount) 轮立论 / 反驳 / 修正",
            icon: "quote.bubble.fill",
            tint: debateTint,
            collapsed: isCollapsed,
            summaryMeta: TurnFold.summaryMeta(
                panelCount: turn.orderedPanelConfigs.count,
                imageCount: turn.images?.count ?? 0,
                badge: summaryBadge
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
                    historicalRound(round, turn: turn, convergence: convergenceByRound[round.index])
                }
            }

            if let report = latestConvergence, report.isHighlyConverged {
                eraseView(convergenceBanner(report: report, isLive: false))
            }

            eraseView(historicalSteeringPanel(for: turn))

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

    private func historicalRound(
        _ round: DebateRound,
        turn: Turn,
        convergence: DebateConvergenceAnalyzer.RoundConvergenceReport?
    ) -> some View {
        let cfgs = configs(for: round, snapshot: turn.providerSnapshot, fallbackOrder: turn.panelOrder)
        let tint = phaseTint(for: round.index)
        let roundKey = "\(turn.id.uuidString)#\(round.index)"
        let isRoundCollapsed = collapsedRounds.contains(roundKey)
        return VStack(alignment: .leading, spacing: stacksVertically ? 10 : 12) {
            HStack(alignment: .top, spacing: 6) {
                roundHeader(
                    index: round.index,
                    title: round.title,
                    participantCount: cfgs.count,
                    live: false,
                    convergence: convergence
                )
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if isRoundCollapsed { collapsedRounds.remove(roundKey) }
                        else { collapsedRounds.insert(roundKey) }
                    }
                } label: {
                    Image(systemName: isRoundCollapsed ? "chevron.down" : "chevron.up")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: TapTarget.iconSide, height: TapTarget.iconSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isRoundCollapsed ? "展开第 \(round.index) 轮辩论" : "折叠第 \(round.index) 轮辩论")
            }
            if !isRoundCollapsed {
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
        let convergenceReports = DebateConvergenceAnalyzer.analyzeCached(rounds: completed)
        let convergenceByRound = Dictionary(uniqueKeysWithValues: convergenceReports.map { ($0.currentRoundIndex, $0) })
        let latestConvergence = convergenceReports.last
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
                liveCompletedRound(round, convergence: convergenceByRound[round.index])
            }

            if let latestConvergence, latestConvergence.isHighlyConverged {
                convergenceBanner(report: latestConvergence, isLive: isRunning)
            }

            if isRunning {
                liveSteeringBar(completedCount: completed.count)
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
                        live: isRunning,
                        convergence: nil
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
                LiveDebateModeratorCard(
                    config: moderator,
                    state: chairState
                )
            }
        }
    }

    private func liveCompletedRound(
        _ round: DebateRound,
        convergence: DebateConvergenceAnalyzer.RoundConvergenceReport?
    ) -> some View {
        let cfgs = configs(for: round, snapshot: liveSnapshot, fallbackOrder: livePanel.map { $0.id.uuidString })
        let tint = phaseTint(for: round.index)
        return VStack(alignment: .leading, spacing: stacksVertically ? 10 : 12) {
            roundHeader(
                index: round.index,
                title: round.title,
                participantCount: cfgs.count,
                live: false,
                convergence: convergence
            )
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

    private func roundHeader(
        index: Int,
        title: String,
        participantCount: Int,
        live: Bool,
        convergence: DebateConvergenceAnalyzer.RoundConvergenceReport?
    ) -> some View {
        let tint = phaseTint(for: index)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                roundIndexBadge(index: index, tint: tint)
                Text(title)
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .lineLimit(1)
                phaseStageBadge(index: index, tint: tint)
                if let convergence {
                    convergencePill(report: convergence)
                }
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
                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 5) {
                    phaseStageBadge(index: index, tint: tint)
                    if let convergence {
                        convergencePill(report: convergence)
                    }
                    if participantCount > 0 {
                        participantPill(count: participantCount)
                    }
                }
            }
        }
    }

    // MARK: - 立场收敛徽章 & 主持人插话引导面板

    private var convergenceGreen: Color {
        Color(red: 0.10, green: 0.64, blue: 0.44)
    }

    private func convergencePill(report: DebateConvergenceAnalyzer.RoundConvergenceReport) -> some View {
        let accent: Color = report.isHighlyConverged ? convergenceGreen : .secondary
        return HStack(spacing: 4) {
            Image(systemName: report.isHighlyConverged ? "checkmark.seal.fill" : "chart.line.uptrend.xyaxis")
                .font(.system(size: 10, weight: .bold))
            Text(report.isHighlyConverged
                 ? "\(report.badgeText) · \(report.overlapPercentage)%"
                 : "收敛度 \(report.overlapPercentage)%")
                .font(.caption2.weight(.bold))
        }
        .foregroundStyle(accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(accent.opacity(report.isHighlyConverged ? 0.14 : 0.10), in: Capsule())
        .overlay {
            Capsule().strokeBorder(accent.opacity(report.isHighlyConverged ? 0.30 : 0.16), lineWidth: 1)
        }
        .fixedSize()
    }

    private func convergenceBanner(
        report: DebateConvergenceAnalyzer.RoundConvergenceReport,
        isLive: Bool
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    convergenceBannerSummary(report: report)
                    Spacer(minLength: 8)
                    if isLive && report.shouldRecommendEarlyStop {
                        earlyStopButton
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    convergenceBannerSummary(report: report)
                    if isLive && report.shouldRecommendEarlyStop {
                        earlyStopButton
                    }
                }
            }

            if !report.sharedKeywords.isEmpty {
                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 4) {
                    Text("共识焦点")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    ForEach(report.sharedKeywords, id: \.self) { kw in
                        Text(kw)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(convergenceGreen)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(convergenceGreen.opacity(0.11), in: Capsule())
                    }
                }
            }
        }
        .padding(stacksVertically ? 10 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(convergenceGreen.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(convergenceGreen.opacity(0.28), lineWidth: 1)
        }
    }

    private func convergenceBannerSummary(report: DebateConvergenceAnalyzer.RoundConvergenceReport) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .font(.callout.weight(.bold))
                .foregroundStyle(convergenceGreen)
            VStack(alignment: .leading, spacing: 2) {
                Text("观点已高度收敛 · 核心论点重合度 \(report.overlapPercentage)%")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                Text("第 \(report.previousRoundIndex) → \(report.currentRoundIndex) 轮论点已趋同，可直接采纳结论或切入新焦点追问。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// 控场按钮标题：外屏窄列精简，避免 29 字中英混排在 326pt 卡片内爆行。
    static func steeringHeaderTitle(isCompact: Bool) -> String {
        isCompact ? "主持人引导下一轮" : "主持人追问 / 焦点引导"
    }

    private var earlyStopButton: some View {
        let pill = Label("提前收敛并总结", systemImage: "flag.checkered")
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(convergenceGreen, in: Capsule())

        return Button {
            viewModel.requestDebateEarlyStop(for: conversation.id)
        } label: {
            eraseView(pill)
                .frame(minHeight: TapTarget.chipHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
    }

    private func historicalSteeringPanel(for turn: Turn) -> some View {
        let isSteering = viewModel.isSteeringDebate(turnID: turn.id)
        let statusText = viewModel.debateSteeringStatus(for: turn.id)
        let errorText = viewModel.debateSteeringError(for: turn.id)
        let history = viewModel.debateSteeringDirectives(for: turn.id)
        let isExpanded = expandedSteeringTurns.contains(turn.id) || isSteering || errorText != nil
        let draftBinding = Binding<String>(
            get: { steeringDrafts[turn.id] ?? "" },
            set: { steeringDrafts[turn.id] = $0 }
        )
        let trimmedDraft = (steeringDrafts[turn.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)

        let togglePill = HStack(spacing: 6) {
            Image(systemName: "megaphone.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(debateTint)
            Text(Self.steeringHeaderTitle(isCompact: stacksVertically || duoContext.isOuterCompact))
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
            Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(debateTint.opacity(0.10), in: Capsule())
        .overlay {
            Capsule().strokeBorder(debateTint.opacity(0.24), lineWidth: 1)
        }

        let toggleButton = Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                if expandedSteeringTurns.contains(turn.id) {
                    expandedSteeringTurns.remove(turn.id)
                } else {
                    expandedSteeringTurns.insert(turn.id)
                }
            }
        } label: {
            eraseView(togglePill)
                .frame(minHeight: TapTarget.chipHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()

        let countBadge = Text("已引导 \(history.count) 次")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.secondary.opacity(0.10), in: Capsule())
            .fixedSize()

        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    toggleButton
                    if !history.isEmpty { countBadge }
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    toggleButton
                    if !history.isEmpty { countBadge }
                }
            }

            if !history.isEmpty {
                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 5) {
                    ForEach(Array(history.enumerated()), id: \.offset) { idx, item in
                        Label("焦点 #\(idx + 1)：\(PromptBuilders.shorten(item, max: 28))", systemImage: "scope")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(debateTint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 3)
                            .background(debateTint.opacity(0.08), in: Capsule())
                    }
                }
            }

            if isExpanded {
                VStack(alignment: .leading, spacing: 8) {
                    let steeringFieldBase = TextField("输入新焦点指令（例如：请聚焦成本与容灾边界再交锋一轮）", text: draftBinding, axis: .vertical)
                        .lineLimit(1...3)
                        .textFieldStyle(.plain)
                        .font(.callout)
                        .padding(.horizontal, 10)

                    eraseView(steeringFieldBase)
                        .padding(.vertical, 8)
                        .background(Color.platformTextBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .strokeBorder(debateTint.opacity(0.24), lineWidth: 1)
                        }
                        .disabled(isSteering)

                    WrappingHStack(horizontalSpacing: 6, verticalSpacing: 5) {
                        ForEach(DebateSteeringPlanner.quickDirectives, id: \.self) { preset in
                            Button {
                                steeringDrafts[turn.id] = preset
                            } label: {
                                debatePresetChip(preset)
                            }
                            .buttonStyle(.plain)
                            .disabled(isSteering)
                        }
                    }

                    HStack(spacing: 10) {
                        Button {
                            let directive = trimmedDraft
                            guard !directive.isEmpty else { return }
                            steeringDrafts[turn.id] = ""
                            viewModel.steerDebateRound(turnID: turn.id, directive: directive)
                        } label: {
                            let submitPill = HStack(spacing: 6) {
                                if isSteering {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                        .font(.caption.weight(.bold))
                                }
                                Text(isSteering ? "正在推进引导轮…" : "追加引导轮并更新总结")
                                    .font(.caption.weight(.bold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 7)
                            .background(
                                (trimmedDraft.isEmpty || isSteering) ? Color.secondary.opacity(0.45) : debateTint,
                                in: Capsule()
                            )

                            eraseView(submitPill)
                                .frame(minHeight: TapTarget.chipHeight)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .disabled(trimmedDraft.isEmpty || isSteering)

                        if let statusText {
                            Text(statusText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }
                        Spacer(minLength: 0)
                    }

                    if let errorText {
                        Label(errorText, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.red)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(11)
                .background(Color.platformControlBackground.opacity(0.36), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(debateTint.opacity(0.20), lineWidth: 1)
                }
            }
        }
    }

    private func debatePresetChip(_ preset: String) -> some View {
        let base = Text(preset)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            .background(Color.platformControlBackground.opacity(0.65), in: Capsule())

        return eraseView(base)
            .overlay { Capsule().strokeBorder(Color.secondary.opacity(0.20), lineWidth: 1) }
            .frame(minHeight: TapTarget.chipHeight)
            .contentShape(Capsule())
    }

    private func liveSteeringBar(completedCount: Int) -> some View {
        let queued = viewModel.queuedLiveDebateDirective(for: conversation.id)
        let trimmed = liveSteeringDraft.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(alignment: .leading, spacing: 8) {
            if let queued {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) {
                        queuedDirectiveLabel(queued)
                        Spacer(minLength: 6)
                        queuedDirectiveActions(queued: queued, completedCount: completedCount)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        queuedDirectiveLabel(queued)
                        queuedDirectiveActions(queued: queued, completedCount: completedCount)
                    }
                }
                .padding(10)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.30), lineWidth: 1)
                }
            } else {
                HStack(spacing: 8) {
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                            showLiveSteeringComposer.toggle()
                        }
                    } label: {
                        let pill = Label("中途插话 / 引导下一轮", systemImage: "hand.raised.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(debateTint)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(debateTint.opacity(0.10), in: Capsule())

                        eraseView(pill)
                            .overlay { Capsule().strokeBorder(debateTint.opacity(0.24), lineWidth: 1) }
                            .frame(minHeight: TapTarget.chipHeight)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    Spacer(minLength: 0)
                }

                if showLiveSteeringComposer {
                    VStack(alignment: .leading, spacing: 8) {
                        let liveFieldBase = TextField("输入中途引导焦点，将在本轮结束后自动切入定向交锋…", text: $liveSteeringDraft, axis: .vertical)
                            .lineLimit(1...3)
                            .textFieldStyle(.plain)
                            .font(.callout)
                            .padding(.horizontal, 10)

                        eraseView(liveFieldBase)
                            .padding(.vertical, 8)
                            .background(Color.platformTextBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(debateTint.opacity(0.24), lineWidth: 1)
                            }

                        WrappingHStack(horizontalSpacing: 6, verticalSpacing: 5) {
                            ForEach(DebateSteeringPlanner.quickDirectives, id: \.self) { preset in
                                Button {
                                    liveSteeringDraft = preset
                                } label: {
                                    debatePresetChip(preset)
                                }
                                .buttonStyle(.plain)
                            }
                        }

                        WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                            Button {
                                guard !trimmed.isEmpty else { return }
                                viewModel.queueLiveDebateSteering(trimmed, for: conversation.id)
                                liveSteeringDraft = ""
                                showLiveSteeringComposer = false
                            } label: {
                                let queuePill = Label("排队注入下一轮", systemImage: "text.badge.plus")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .background(trimmed.isEmpty ? Color.secondary.opacity(0.45) : debateTint, in: Capsule())

                                eraseView(queuePill)
                                    .frame(minHeight: TapTarget.chipHeight)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                            .disabled(trimmed.isEmpty)

                            if completedCount >= 1 {
                                Button {
                                    guard !trimmed.isEmpty else { return }
                                    viewModel.interruptAndSteerLiveDebate(trimmed, for: conversation.id)
                                    liveSteeringDraft = ""
                                    showLiveSteeringComposer = false
                                } label: {
                                    let cutInPill = Label("立即切入此焦点", systemImage: "bolt.fill")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(debateTint)
                                        .padding(.horizontal, 11)
                                        .padding(.vertical, 6)
                                        .background(debateTint.opacity(0.14), in: Capsule())

                                    eraseView(cutInPill)
                                        .frame(minHeight: TapTarget.chipHeight)
                                        .contentShape(Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(trimmed.isEmpty)
                            }
                        }
                    }
                    .padding(10)
                    .background(Color.platformControlBackground.opacity(0.36), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .strokeBorder(debateTint.opacity(0.20), lineWidth: 1)
                    }
                }
            }
        }
    }

    private func queuedDirectiveLabel(_ directive: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "clock.badge.checkmark.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(.orange)
            Text("已排队主持人引导：「\(PromptBuilders.shorten(directive, max: 40))」")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
    }

    private func queuedDirectiveActions(queued: String, completedCount: Int) -> some View {
        HStack(spacing: 8) {
            if completedCount >= 1 {
                Button {
                    viewModel.interruptAndSteerLiveDebate(queued, for: conversation.id)
                } label: {
                    let pill = Text("立即切入")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(Color.orange, in: Capsule())

                    eraseView(pill)
                        .frame(minHeight: TapTarget.chipHeight)
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            Button {
                viewModel.clearQueuedLiveDebateSteering(for: conversation.id)
            } label: {
                let pill = Text("取消")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.12), in: Capsule())

                eraseView(pill)
                    .frame(minHeight: TapTarget.chipHeight)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
        }
        .fixedSize()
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
        let base = Text(Self.phaseTag(for: index))
            .font(.caption2.weight(.bold))
            .foregroundStyle(tint)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)

        return eraseView(base)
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
            if duoContext.hasVerticalHinge {
                Rectangle()
                    .fill(tint.opacity(0.22))
                    .frame(width: 24, height: 1)
            } else {
                Rectangle()
                    .fill(tint.opacity(0.22))
                    .frame(height: 1)
                    .frame(maxWidth: .infinity)
            }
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
}

/// 隔离直播态主持总结卡片的流式观察孤岛：
/// 内部读取 `state.text / reasoning / phase`，防止主持流式吐字触发整个 `DebateTurnsView.body` 重算。
@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

/// 轻量指纹记忆化缓存：避免 `DebateTurnsView.body` 重算时对历史轮次重复切分中英文 bigram。
@MainActor
private enum DebateConvergenceMemo {
    private static var cache: [String: [DebateConvergenceAnalyzer.RoundConvergenceReport]] = [:]

    static func analyze(rounds: [DebateRound]) -> [DebateConvergenceAnalyzer.RoundConvergenceReport] {
        guard rounds.count >= 2 else { return [] }
        let key = fingerprint(for: rounds)
        if let cached = cache[key] { return cached }
        let result = DebateConvergenceAnalyzer.analyze(rounds: rounds)
        if cache.count >= 64 { cache.removeAll(keepingCapacity: true) }
        cache[key] = result
        return result
    }

    static func cacheCountForTesting() -> Int { cache.count }

    static func resetForTesting() { cache.removeAll(keepingCapacity: false) }

    static func fingerprint(for rounds: [DebateRound]) -> String {
        var parts: [String] = []
        parts.reserveCapacity(rounds.count)
        for r in rounds {
            var respHash = Hasher()
            for key in r.responses.keys.sorted() {
                respHash.combine(key)
                if let val = r.responses[key] {
                    respHash.combine(val.utf8.count)
                    respHash.combine(val)
                }
            }
            parts.append("\(r.id.uuidString):\(r.index):\(r.responses.count):\(respHash.finalize())")
        }
        return parts.joined(separator: "|")
    }
}

extension DebateConvergenceAnalyzer {
    @MainActor
    static func analyzeCached(rounds: [DebateRound]) -> [RoundConvergenceReport] {
        DebateConvergenceMemo.analyze(rounds: rounds)
    }

    @MainActor
    static var convergenceCacheCountForTesting: Int {
        DebateConvergenceMemo.cacheCountForTesting()
    }

    @MainActor
    static func resetConvergenceCacheForTesting() {
        DebateConvergenceMemo.resetForTesting()
    }
}

private struct LiveDebateModeratorCard: View {
    let config: ProviderConfig
    let state: ResponseState

    private var isStreaming: Bool {
        if case .streaming = state.phase { return true }
        return false
    }

    private var errorMessage: String? {
        if case .failed(let msg) = state.phase { return msg }
        return nil
    }

    var body: some View {
        ChairSummaryCard(
            config: config,
            text: nil,
            error: errorMessage,
            liveText: state.text,
            isStreaming: isStreaming,
            role: .moderator,
            reasoning: state.reasoning
        )
    }
}
