import SwiftUI

/// Compare 模式:每个 turn = 用户问题 + 2 列回答并排 + 可选的裁判结论。
/// iPhone compact 宽度下两列改成垂直堆叠,避免固定高度 pager 裁切长回答。
struct CompareTurnsView: View {
    @Bindable var viewModel: AppViewModel
    let conversation: Conversation
    let liveStates: [UUID: ResponseState]
    let liveChairState: ResponseState?
    let livePrompt: String?
    var liveImages: [TurnImage] = []
    let livePanel: [ProviderConfig]
    let liveChair: ProviderConfig?
    /// 历史 turn 的「编辑并重发」动作(由父视图注入,打开编辑 sheet)。
    var onEditTurn: ((UUID) -> Void)? = nil
    /// 历史 turn 的追问 / 导出报告动作(由父视图注入)。
    var onFollowUpTurn: ((UUID) -> Void)? = nil
    var onExportTurn: ((UUID) -> Void)? = nil
    var onShareTurn: ((UUID) -> Void)? = nil
    /// 从「一眼看结论」速览卡一键直达 1:1 深海蓝分享海报预览弹窗（同步匿名/实名视角）。
    var onSharePoster: ((UUID, PosterGlanceLabelMode) -> Void)? = nil

    @State private var collapsedTurns: Set<UUID> = []
    /// 每轮的「标准卡片 / 差异洞察 / 摘录拼装」视图切换态。
    @State private var turnViewModes: [UUID: TurnComparisonViewMode] = [:]
    /// 对话内默认以「一眼看结论」速览预览卡呈现（每轮可独立点击展开/收起）。
    @AppStorage(InlineGlanceTogglePolicy.defaultGlanceStorageKey) private var defaultGlanceMode: Bool = true
    /// 速览卡视角：模型短名 vs 匿名 `AI A/B/C/D`。
    @AppStorage(InlineGlanceTogglePolicy.anonymousNamesStorageKey) private var glanceAnonymousNames: Bool = false
    /// 单轮手动展开/收起覆写态（true = 速览卡，false = 展开看对比全文）。按进程内会话记忆恢复，视图重建后不丢失。
    @State private var glanceOverrides: [UUID: Bool] = InlineGlanceSessionMemory.shared.overridesSnapshot()
    /// 本会话内刚从直播落盘的新轮次：默认保持全文展开，避免正读到一半时整屏正文突然坍缩成速览卡。
    @State private var freshTurnIDs: Set<UUID> = InlineGlanceSessionMemory.shared.freshTurnIDsSnapshot()
    /// 是否观察到过本会话的直播轮次（用于区分「直播完成落盘」与「冷加载 / 切换会话」）。
    @State private var observedLiveTurn = false
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。Duo 内屏虽是 regular，侧栏占宽后聊天列可能不够并排两块回答。
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.openSocialStudio) private var openSocialStudio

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
        .kownEraseToAnyView()
        .onAppear {
            if livePrompt != nil { observedLiveTurn = true }
        }
        .onChange(of: livePrompt != nil) { _, isLive in
            if isLive { observedLiveTurn = true }
        }
        .onChange(of: conversation.turns.last?.id) { previousID, newID in
            if let fresh = InlineGlanceTogglePolicy.freshlyCompletedTurnID(
                previousLastTurnID: previousID,
                newLastTurnID: newID,
                observedLiveTurn: observedLiveTurn
            ) {
                freshTurnIDs.insert(fresh)
                InlineGlanceSessionMemory.shared.markFresh(fresh)
            }
            if livePrompt == nil { observedLiveTurn = false }
        }
        .onChange(of: glanceOverrides) { _, latest in
            InlineGlanceSessionMemory.shared.mergeOverrides(latest)
        }
    }

    private func historicalTurn(_ turn: Turn) -> some View {
        let isCollapsed = collapsedTurns.contains(turn.id)
        let panelCount = min(2, turn.orderedPanelConfigs.count)
        let glanceData = InlineGlanceBuilder.buildCached(turn: turn, maxPanels: 2)
        let showsGlance = !isCollapsed && InlineGlanceTogglePolicy.showsGlancePreview(
            for: turn.id,
            eligible: glanceData != nil,
            defaultGlanceMode: InlineGlanceTogglePolicy.resolvedDefaultGlanceMode(
                defaultGlanceMode: defaultGlanceMode,
                isFreshlyCompleted: freshTurnIDs.contains(turn.id),
                prefersFullCompare: glanceData?.prefersFullCompare ?? false
            ),
            overrides: glanceOverrides
        )
        let statusTag: String? = (turn.compareVerdict != nil || turn.chairConfig != nil) ? "已裁决" : nil
        return Group {
            if showsGlance, let glanceData {
                InlineGlanceCardView(
                    data: glanceData,
                    useAnonymousNames: $glanceAnonymousNames,
                    isAskAgainDisabled: viewModel.isRunning,
                    onExpandCompare: {
                        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                            InlineGlanceTogglePolicy.expandToCompare(turnID: turn.id, in: &glanceOverrides)
                        }
                    },
                    onAskAgain: { reaskTurn(turn) },
                    onSharePoster: { shareTurnPoster(turn) },
                    onOpenSocialStudio: {
                        openSocialStudio(SocialStudioTurnRequest(conversation: conversation, targetTurn: turn))
                    },
                    onFollowUpDivergence: glanceData.hasDisagreement ? {
                        let followUp = InlineGlanceBuilder.disagreementFollowUpPrompt(
                            for: glanceData,
                            anonymous: glanceAnonymousNames
                        )
                        viewModel.prefillFollowUpPrompt(followUp)
                    } : nil,
                    onEditTurn: onEditTurn.map { f in { f(turn.id) } },
                    onFoldTurn: {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.84)) {
                            TurnFold.toggle(turn.id, in: &collapsedTurns)
                        }
                    }
                )
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .scale(scale: 0.985, anchor: .top)),
                    removal: .opacity
                ))
            } else {
                ModeTurnCard(
                    title: ConversationMode.compare.turnCardTitle,
                    subtitle: isCollapsed ? TurnFold.preview(turn) : "双模型并排对照，裁判给出结论",
                    icon: "rectangle.split.2x1.fill",
                    tint: compareTint,
                    collapsed: isCollapsed,
                    summaryMeta: TurnFold.summaryMeta(
                        panelCount: panelCount,
                        imageCount: turn.images?.count ?? 0,
                        badge: statusTag
                    ),
                    onToggleCollapse: { TurnFold.toggle(turn.id, in: &collapsedTurns) }
                ) {
                    if let glanceData {
                        TurnGlanceCollapseBar(
                            summary: glanceData.compactBannerSummary(anonymous: glanceAnonymousNames),
                            hasDisagreement: glanceData.hasDisagreement,
                            isNeutralOverview: glanceData.isNeutralOverview
                        ) {
                            withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                                InlineGlanceTogglePolicy.collapseToGlance(turnID: turn.id, in: &glanceOverrides)
                            }
                        }
                    }
                    PromptBubble(prompt: turn.prompt, timestamp: turn.timestamp, images: turn.images ?? [],
                                 onFork: { viewModel.forkConversation(fromTurnID: turn.id) },
                                 onEdit: onEditTurn.map { f in { f(turn.id) } },
                                 onFollowUp: onFollowUpTurn.map { f in { f(turn.id) } },
                                 onExportReport: onExportTurn.map { f in { f(turn.id) } },
                                 onShareImage: onShareTurn.map { f in { f(turn.id) } })
            let nonEmptyCount = turn.orderedPanelConfigs.prefix(2).filter { cfg in
                !(turn.responses[cfg.id.uuidString] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.count
            let activeViewMode = turnViewModes[turn.id] ?? .standard
            if nonEmptyCount >= 2 {
                TurnDiffModePicker(
                    mode: Binding(
                        get: { turnViewModes[turn.id] ?? .standard },
                        set: { turnViewModes[turn.id] = $0 }
                    ),
                    clipCount: viewModel.clips(for: turn.id).count,
                    tint: compareTint
                )
            }
            if nonEmptyCount >= 2, activeViewMode != .standard {
                TurnDiffAndClipWorkspace(
                    viewModel: viewModel,
                    turn: turn,
                    mode: activeViewMode,
                    maxModels: 2,
                    tint: compareTint
                )
            } else {
                comparePanels(count: panelCount) {
                    ForEach(Array(turn.orderedPanelConfigs.prefix(2))) { cfg in
                        let key = cfg.id.uuidString
                        HistoricalResponseCard(
                            config: cfg,
                            text: turn.responses[key] ?? "",
                            error: turn.errors[key],
                            onRetry: turn.errors[key] != nil ? {
                                viewModel.retryProvider(turnID: turn.id, configID: cfg.id)
                            } : nil,
                            isRetrying: viewModel.isRetrying(turnID: turn.id, configID: cfg.id),
                            regenerateProviders: viewModel.regenerateCandidates,
                            onRegenerate: { viewModel.regenerateWithModel(turnID: turn.id, newProviderID: $0) },
                            reasoning: turn.reasoningByProvider?[key],
                            tokenUsage: turn.tokenUsage?[key],
                            sources: turn.sourcesByProvider?[key] ?? [],
                            knowledgeSources: turn.knowledgeSources ?? []
                        )
                        .frame(maxWidth: .infinity)
                    }
                }
                ClipAndStitchBarView(viewModel: viewModel, turnID: turn.id, tint: compareTint)
            }
            // 读完长文后在正文底部就近「收起为速览卡」，无需回滚到轮次顶部。
            if let glanceData {
                TurnGlanceCollapseBar(
                    summary: glanceData.compactBannerSummary(anonymous: glanceAnonymousNames),
                    hasDisagreement: glanceData.hasDisagreement,
                    isNeutralOverview: glanceData.isNeutralOverview,
                    placement: .bottom
                ) {
                    withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) {
                        InlineGlanceTogglePolicy.collapseToGlance(turnID: turn.id, in: &glanceOverrides)
                    }
                }
            }
            eraseView(
                VStack(alignment: .leading, spacing: 12) {
                    if turn.compareVerdict != nil || turn.chairConfig != nil {
                        FullWidthConvergenceDivider(
                            label: "跨栏综合裁决",
                            icon: "scale.3d",
                            tint: verdictTint
                        )
                    }
                    eraseView(compareVerdictSection(turn))
                    if let judge = turn.chairConfig {
                        ChairSummaryCard(
                            config: judge,
                            text: turn.chairSummary,
                            error: turn.chairError,
                            liveText: nil,
                            isStreaming: false,
                            role: .judge,
                            onRetry: turn.chairError != nil ? {
                                viewModel.retryChair(turnID: turn.id, target: .chair)
                            } : nil,
                            isRetrying: viewModel.isRetryingChair(turnID: turn.id, target: .chair),
                            reasoning: turn.reasoningByProvider?[judge.id.uuidString],
                            tokenUsage: turn.tokenUsage?[judge.id.uuidString],
                            sources: turn.sources ?? [],
                            knowledgeSources: turn.knowledgeSources ?? [],
                            regenerateProviders: viewModel.regenerateCandidates,
                            onRegenerate: { viewModel.regenerateChairWithModel(turnID: turn.id, target: .chair, newProviderID: $0) }
                        )
                    }
                }
            )
            eraseView(
                VStack(alignment: .leading, spacing: 12) {
                    // 合成最优终稿 —— opt-in「合成最优答案」按钮 + 结果卡。≥2 家非空回答才显示。
                    if turn.responses.values.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count >= 2 {
                        SynthesisSection(
                            conclusion: turn.synthesizedConclusion,
                            providerName: turn.synthesizedConclusion.flatMap { turn.providerSnapshot[$0.providerID]?.displayName },
                            isSynthesizing: viewModel.isSynthesizing(turnID: turn.id),
                            error: viewModel.synthesisErrors[turn.id],
                            onSynthesize: { viewModel.synthesizeTurn(turnID: turn.id) }
                        )
                    }
                    // 答案差异分析(共識/分歧)—— opt-in「分析分歧」按钮 + 结果面板(注入定向追问回调到分歧雷达)。
                    ConsensusSection(
                        analysis: turn.consensusAnalysis,
                        isAnalyzing: viewModel.isAnalyzingConsensus(turnID: turn.id),
                        error: viewModel.consensusErrors[turn.id],
                        onAnalyze: { viewModel.analyzeConsensus(turnID: turn.id) }
                    )
                    .environment(\.disagreementFollowUpHandler) { followUpPrompt in
                        viewModel.prefillFollowUpPrompt(followUpPrompt)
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
            )
                }
                .transition(.asymmetric(
                    insertion: .opacity.combined(with: .move(edge: .top)),
                    removal: .opacity
                ))
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.84), value: showsGlance)
    }

    private func reaskTurn(_ turn: Turn) {
        let trimmed = turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !viewModel.isRunning else { return }
        if !viewModel.providersForCurrentSend().panel.isEmpty {
            viewModel.prompt = trimmed
            viewModel.send()
        } else if let onEditTurn {
            onEditTurn(turn.id)
        } else {
            viewModel.prefillFollowUpPrompt(trimmed)
        }
    }

    private func shareTurnPoster(_ turn: Turn) {
        if let onSharePoster {
            onSharePoster(turn.id, glanceAnonymousNames ? .anonymous : .realModel)
        } else if let onShareTurn {
            onShareTurn(turn.id)
        } else {
            AnswerImageExporter.copyTurnToClipboard(turn: turn, mode: .compare)
        }
    }

    private func liveTurn(prompt: String) -> some View {
        ModeTurnCard(
            title: ConversationMode.compare.turnCardTitle,
            subtitle: "\(min(livePanel.count, 2)) 个回答正在对照生成",
            icon: "rectangle.split.2x1.fill",
            tint: compareTint,
            isLive: true
        ) {
            PromptBubble(prompt: prompt, timestamp: Date(), images: liveImages)
            comparePanels(count: min(2, livePanel.count)) {
                ForEach(Array(livePanel.prefix(2))) { cfg in
                    if let state = liveStates[cfg.id] {
                        ResponseColumnView(config: cfg, state: state)
                            .frame(maxWidth: .infinity)
                    }
                }
            }
            if let judge = liveChair, let judgeState = liveChairState {
                FullWidthConvergenceDivider(
                    label: "裁判实时裁决",
                    icon: "scale.3d",
                    tint: verdictTint
                )
                LiveCompareJudgeCard(
                    config: judge,
                    state: judgeState
                )
            }
        }
    }

    /// iPhone 紧凑单列用 VStack; Duo 7.6" 内屏（>=540pt）及桌面端并排双列对照。
    @ViewBuilder
    private func comparePanels<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        if stacksVertically {
            VStack(alignment: .leading, spacing: 14) { content() }
        } else {
            AdaptivePanelGrid(minColumnWidth: 520, dualColumnThreshold: 540, count: count) { content() }
        }
    }

    // MARK: - 裁判评判(verdict badge + 「让裁判评判」按钮)

    /// 已有判定 → 显示胜者徽章 + 理由;否则(两家回答都齐了)→ 显示「让裁判评判」按钮。
    @ViewBuilder
    private func compareVerdictSection(_ turn: Turn) -> some View {
        if let verdict = turn.compareVerdict {
            verdictBadge(turn: turn, verdict: verdict)
        } else if canJudge(turn) {
            judgeButton(turn: turn)
        }
    }

    /// 是否具备评判条件:取前两列、两家都有非空回答。
    private func canJudge(_ turn: Turn) -> Bool {
        let panel = Array(turn.orderedPanelConfigs.prefix(2))
        guard panel.count == 2 else { return false }
        return panel.allSatisfy { cfg in
            !(turn.responses[cfg.id.uuidString] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private func judgeButton(turn: Turn) -> some View {
        let judging = viewModel.isJudgingCompare(turnID: turn.id)
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                viewModel.judgeCompare(turnID: turn.id)
            } label: {
                let buttonBase = HStack(spacing: 7) {
                    if judging {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "scalemass.fill")
                    }
                    Text(judging ? "裁判评判中…" : "让裁判评判")
                        .font(.caption.weight(.bold))
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 8)
                .frame(minHeight: TapTarget.chipHeight)
                .foregroundStyle(compareTint)

                eraseView(buttonBase)
                    .background(
                        LinearGradient(
                            colors: [compareTint.opacity(0.16), compareTint.opacity(0.08)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Capsule()
                    )
                    .overlay { Capsule().strokeBorder(compareTint.opacity(0.32), lineWidth: 1) }
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(judging)

            if let err = viewModel.judgeCompareErrors[turn.id] {
                Text(err)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func verdictBadge(turn: Turn, verdict: CompareVerdict) -> some View {
        let winner = turn.providerSnapshot[verdict.winnerProviderID]
        let winnerName = winner?.displayName ?? "未知模型"
        let cardCorner: CGFloat = stacksVertically ? 16 : 18
        return VStack(alignment: .leading, spacing: 0) {
            // 顶部金色渐变冠标条，强化裁判结论的跨栏收束感。
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [verdictTint.opacity(0.95), verdictTint.opacity(0.55), verdictTint.opacity(0.18)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 4)

            VStack(alignment: .leading, spacing: stacksVertically ? 9 : 11) {
                verdictHeader(winnerName: winnerName)
                if !verdict.rationale.isEmpty {
                    Text(verdict.rationale)
                        .font(.callout)
                        .lineSpacing(2)
                        .foregroundStyle(.primary)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if let scores = verdict.scores, !scores.isEmpty {
                    Rectangle()
                        .fill(verdictTint.opacity(0.18))
                        .frame(height: 1)
                        .padding(.vertical, 2)
                    HStack(spacing: 6) {
                        Image(systemName: "chart.bar.xaxis")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(verdictTint)
                        Text("四维评分 · 准确 / 完整 / 可执行 / 清晰")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(scoreRows(turn: turn, scores: scores), id: \.id) { item in
                            scoreRow(name: item.name, score: item.score,
                                     isWinner: item.id == verdict.winnerProviderID)
                        }
                    }
                }
            }
            .padding(stacksVertically ? 13 : 16)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [verdictTint.opacity(0.13), verdictTint.opacity(0.04), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: cardCorner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                .strokeBorder(verdictTint.opacity(0.34), lineWidth: 1.2)
        }
        .shadow(color: verdictTint.opacity(0.09), radius: 16, x: 0, y: 8)
    }

    private func verdictHeader(winnerName: String) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 9) {
                verdictCrestIcon
                Text("裁判判定")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                    .fixedSize()
                winnerPill(winnerName)
                Text("胜出")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(verdictTint)
                    .fixedSize()
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 8) {
                    verdictCrestIcon
                    Text("裁判判定 · 胜出")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(verdictTint)
                    Spacer(minLength: 0)
                }
                winnerPill(winnerName)
            }
        }
    }

    private var verdictCrestIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [verdictTint, verdictTint.opacity(0.60)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: "trophy.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 26, height: 26)
        .shadow(color: verdictTint.opacity(0.22), radius: 8, x: 0, y: 4)
    }

    private func winnerPill(_ name: String) -> some View {
        HStack(spacing: 5) {
            Image(systemName: "crown.fill")
                .font(.system(size: 10, weight: .bold))
            Text(name)
                .font(.caption.weight(.heavy))
                .lineLimit(1)
                .truncationMode(.middle)
        }
        .foregroundStyle(verdictTint)
        .padding(.horizontal, 9)
        .padding(.vertical, 4)
        .background(verdictTint.opacity(0.15), in: Capsule())
        .overlay {
            Capsule().strokeBorder(verdictTint.opacity(0.26), lineWidth: 1)
        }
    }

    private var verdictTint: Color {
        Color(red: 0.85, green: 0.60, blue: 0.14)
    }

    /// 把 verdict.scores 排成「按总分降序」的行(带展示名)。
    private func scoreRows(turn: Turn, scores: [String: CouncilVote.Score])
        -> [(id: String, name: String, score: CouncilVote.Score)] {
        scores.map { (id: $0.key,
                      name: turn.providerSnapshot[$0.key]?.displayName ?? "模型",
                      score: $0.value) }
            .sorted { $0.score.total > $1.score.total }
    }

    private func scoreRow(name: String, score: CouncilVote.Score, isWinner: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                if isWinner {
                    Image(systemName: "crown.fill").font(.caption2).foregroundStyle(verdictTint)
                }
                Text(name)
                    .font(.caption.weight(isWinner ? .bold : .semibold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 0)
                Text("\(score.total)").font(.caption.weight(.bold).monospacedDigit())
                    .foregroundStyle(isWinner ? verdictTint : .primary)
                Text("/40").font(.caption2).foregroundStyle(.tertiary)
            }
            if stacksVertically {
                // Duo 外屏单列较窄：四维条形改为 2×2 网格，避免数字和标签挤成一团。
                VStack(spacing: 5) {
                    HStack(spacing: 10) {
                        dimBar("准确", score.accuracy)
                        dimBar("完整", score.completeness)
                    }
                    HStack(spacing: 10) {
                        dimBar("执行", score.actionability)
                        dimBar("清晰", score.clarity)
                    }
                }
            } else {
                HStack(spacing: 8) {
                    dimBar("准", score.accuracy)
                    dimBar("整", score.completeness)
                    dimBar("行", score.actionability)
                    dimBar("晰", score.clarity)
                }
            }
        }
        .padding(stacksVertically ? 9 : 10)
        .background(
            (isWinner ? verdictTint.opacity(0.09) : Color.secondary.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            if isWinner {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(verdictTint.opacity(0.24), lineWidth: 1)
            }
        }
    }

    private func dimBar(_ label: String, _ v: Int) -> some View {
        HStack(spacing: 3) {
            Text(label).font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(verdictTint.opacity(0.8))
                        .frame(width: geo.size.width * CGFloat(v) / 10.0)
                }
            }
            .frame(height: 5)
            Text("\(v)").font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
    }

    private var compareTint: Color {
        ConversationMode.compare.kownTint
    }
}

/// 隔离直播态裁判卡片的流式观察孤岛：
/// 内部读取 `state.text / reasoning / phase`，确保 Compare 直播吐字期间历史轮次零重算。
@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

private struct LiveCompareJudgeCard: View {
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
            role: .judge,
            reasoning: state.reasoning
        )
    }
}
