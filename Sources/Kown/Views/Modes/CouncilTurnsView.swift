import SwiftUI

/// Council 模式：每个 turn = 用户问题 + 横向多列回答 + 可选 Chair 综合
struct CouncilTurnsView: View {
    @Bindable var viewModel: AppViewModel
    let conversation: Conversation
    let liveStates: [UUID: ResponseState]
    let liveChairState: ResponseState?
    let liveSummaryState: ResponseState?
    let livePrompt: String?
    var liveImages: [TurnImage] = []
    let isRunning: Bool
    /// 用于 live turn 推断当前 panel/chair/summary
    let livePanel: [ProviderConfig]
    let liveChair: ProviderConfig?
    let liveSummary: ProviderConfig?
    /// 历史 turn 的「编辑并重发」动作(由父视图注入,打开编辑 sheet)。
    var onEditTurn: ((UUID) -> Void)? = nil
    /// 历史 turn 的追问 / 导出报告动作(由父视图注入)。
    var onFollowUpTurn: ((UUID) -> Void)? = nil
    var onExportTurn: ((UUID) -> Void)? = nil
    var onShareTurn: ((UUID) -> Void)? = nil
    /// 从「一眼看结论」速览卡一键直达 1:1 深海蓝分享海报预览弹窗（同步匿名/实名视角）。
    var onSharePoster: ((UUID, PosterGlanceLabelMode) -> Void)? = nil

    /// 已折叠的历史轮(整轮收起)。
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
    /// iPhone compact 宽度下 panel 改成垂直堆叠;iPad / Mac 仍并排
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
        let glanceData = InlineGlanceBuilder.buildCached(turn: turn, maxPanels: nil)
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
        let summaryTag: String? = turn.chairConfig != nil
            ? "主席综合"
            : (turn.summaryConfig != nil ? "总结汇总" : nil)
        return Group {
            if showsGlance, let glanceData {
                InlineGlanceCardView(
                    data: glanceData,
                    useAnonymousNames: $glanceAnonymousNames,
                    isAskAgainDisabled: isRunning || viewModel.isRunning,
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
                    title: ConversationMode.council.turnCardTitle,
                    subtitle: isCollapsed ? TurnFold.preview(turn) : "\(turn.orderedPanelConfigs.count) 位模型成员协作回答",
                    icon: "person.3.sequence.fill",
                    tint: councilTint,
                    collapsed: isCollapsed,
                    summaryMeta: TurnFold.summaryMeta(
                        panelCount: turn.orderedPanelConfigs.count,
                        imageCount: turn.images?.count ?? 0,
                        badge: summaryTag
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
            let nonEmptyResponses = turn.responses.values.filter {
                !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }.count
            let activeViewMode = turnViewModes[turn.id] ?? .standard
            if nonEmptyResponses >= 2 {
                TurnDiffModePicker(
                    mode: Binding(
                        get: { turnViewModes[turn.id] ?? .standard },
                        set: { turnViewModes[turn.id] = $0 }
                    ),
                    clipCount: viewModel.clips(for: turn.id).count,
                    tint: councilTint
                )
            }
            if nonEmptyResponses >= 2, activeViewMode != .standard {
                TurnDiffAndClipWorkspace(
                    viewModel: viewModel,
                    turn: turn,
                    mode: activeViewMode,
                    maxModels: nil,
                    tint: councilTint
                )
            } else {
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
                            regenerateProviders: viewModel.regenerateCandidates,
                            onRegenerate: { viewModel.regenerateWithModel(turnID: turn.id, newProviderID: $0) },
                            reasoning: turn.reasoningByProvider?[key],
                            tokenUsage: turn.tokenUsage?[key],
                            sources: turn.sourcesByProvider?[key] ?? [],
                            knowledgeSources: turn.knowledgeSources ?? []
                        )
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
                ClipAndStitchBarView(viewModel: viewModel, turnID: turn.id, tint: councilTint)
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
                    if turn.chairConfig != nil || turn.summaryConfig != nil {
                        FullWidthConvergenceDivider(
                            label: turn.chairConfig != nil ? "主席跨栏综合" : "全员汇总结论",
                            icon: turn.chairConfig != nil ? "crown.fill" : "list.bullet.rectangle.fill",
                            tint: turn.chairConfig != nil ? ChairSummaryCard.Role.chair.tint : ChairSummaryCard.Role.summary.tint
                        )
                    }
                    if let chair = turn.chairConfig {
                        ChairSummaryCard(
                            config: chair,
                            text: turn.chairSummary,
                            error: turn.chairError,
                            liveText: nil,
                            isStreaming: false,
                            onRetry: turn.chairError != nil ? {
                                viewModel.retryChair(turnID: turn.id, target: .chair)
                            } : nil,
                            isRetrying: viewModel.isRetryingChair(turnID: turn.id, target: .chair),
                            reasoning: turn.reasoningByProvider?[chair.id.uuidString],
                            tokenUsage: turn.tokenUsage?[chair.id.uuidString],
                            sources: turn.sources ?? [],
                            knowledgeSources: turn.knowledgeSources ?? [],
                            regenerateProviders: viewModel.regenerateCandidates,
                            onRegenerate: { viewModel.regenerateChairWithModel(turnID: turn.id, target: .chair, newProviderID: $0) }
                        )
                    }
                    if let summary = turn.summaryConfig {
                        ChairSummaryCard(
                            config: summary,
                            text: turn.summaryText,
                            error: turn.summaryError,
                            liveText: nil,
                            isStreaming: false,
                            role: .summary,
                            onRetry: turn.summaryError != nil ? {
                                viewModel.retryChair(turnID: turn.id, target: .summary)
                            } : nil,
                            isRetrying: viewModel.isRetryingChair(turnID: turn.id, target: .summary),
                            reasoning: turn.reasoningByProvider?[summary.id.uuidString],
                            tokenUsage: turn.tokenUsage?[summary.id.uuidString],
                            sources: turn.sources ?? [],
                            knowledgeSources: turn.knowledgeSources ?? [],
                            regenerateProviders: viewModel.regenerateCandidates,
                            onRegenerate: { viewModel.regenerateChairWithModel(turnID: turn.id, target: .summary, newProviderID: $0) }
                        )
                    }
                    if let votes = turn.councilVotes, !votes.scores.isEmpty {
                        VoteResultsCard(vote: votes, names: voteNames(turn))
                    }
                }
            )
            eraseView(
                VStack(alignment: .leading, spacing: 12) {
                    // 合成最优终稿 & 多层 MoA 交叉审稿精炼 —— ≥2 家非空回答才显示。
                    if nonEmptyResponses >= 2 {
                        SynthesisSection(
                            conclusion: turn.synthesizedConclusion,
                            providerName: turn.synthesizedConclusion.flatMap { turn.providerSnapshot[$0.providerID]?.displayName },
                            isSynthesizing: viewModel.isSynthesizing(turnID: turn.id),
                            error: viewModel.synthesisErrors[turn.id],
                            onSynthesize: { viewModel.synthesizeTurn(turnID: turn.id) }
                        )
                        MoACrossReviewSection(viewModel: viewModel, turn: turn)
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
        guard !trimmed.isEmpty, !(isRunning || viewModel.isRunning) else { return }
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
            AnswerImageExporter.copyTurnToClipboard(turn: turn, mode: .council)
        }
    }

    private func liveTurn(prompt: String) -> some View {
        ModeTurnCard(
            title: ConversationMode.council.turnCardTitle,
            subtitle: "\(livePanel.count) 位模型成员正在生成",
            icon: "person.3.sequence.fill",
            tint: councilTint,
            isLive: isRunning
        ) {
            PromptBubble(prompt: prompt, timestamp: Date(), images: liveImages)
            panelStack(count: livePanel.count) {
                ForEach(livePanel) { cfg in
                    if let state = liveStates[cfg.id] {
                        ResponseColumnView(config: cfg, state: state)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                    }
                }
            }
            if (liveChair != nil && liveChairState != nil) || (liveSummary != nil && liveSummaryState != nil) {
                FullWidthConvergenceDivider(
                    label: (liveChair != nil && liveChairState != nil) ? "主席实时综合" : "正在汇总结论",
                    icon: (liveChair != nil && liveChairState != nil) ? "crown.fill" : "list.bullet.rectangle.fill",
                    tint: (liveChair != nil && liveChairState != nil) ? ChairSummaryCard.Role.chair.tint : ChairSummaryCard.Role.summary.tint
                )
            }
            if let chair = liveChair, let chairState = liveChairState {
                LiveCouncilSummaryCard(
                    config: chair,
                    state: chairState,
                    role: .chair
                )
            }
            if let summary = liveSummary, let summaryState = liveSummaryState {
                LiveCouncilSummaryCard(
                    config: summary,
                    state: summaryState,
                    role: .summary
                )
            }
        }
    }

    /// 紧凑(iPhone 外屏)用 VStack,常规(Duo 7.6" 内屏 / iPad / Mac)按可用宽度自动换列并保留折痕间距。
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

    private var councilTint: Color {
        ConversationMode.council.kownTint
    }

    /// providerID → 展示名(供投票卡显示)。
    private func voteNames(_ turn: Turn) -> [String: String] {
        var map: [String: String] = [:]
        for (id, cfg) in turn.providerSnapshot { map[id] = cfg.displayName }
        return map
    }
}

/// 隔离直播态主席综合 / 总结汇总卡片的流式观察孤岛：
/// 将 `state.text / reasoning / phase` 读取收束到子视图内部，切断 `CouncilTurnsView.body` 对高频 token 的依赖。
@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

private struct LiveCouncilSummaryCard: View {
    let config: ProviderConfig
    let state: ResponseState
    let role: ChairSummaryCard.Role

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
            role: role,
            reasoning: state.reasoning
        )
    }
}
