import SwiftUI

/// Tournament(擂台 / 淘汰赛)模式:所有启用的模型先各自回答(种子),
/// 再由裁判用单淘汰赛两两对决,逐轮裁定胜者晋级,直到决出最终冠军。
/// 结构 / 样式对齐 `DebateTurnsView` / `CompareTurnsView`。
struct TournamentTurnsView: View {
    @Bindable var viewModel: AppViewModel
    let conversation: Conversation
    let liveStates: [UUID: ResponseState]
    let liveTournamentRounds: [TournamentRound]
    let livePrompt: String?
    var liveImages: [TurnImage] = []
    let isRunning: Bool
    let livePanel: [ProviderConfig]
    /// 历史 turn 的「编辑并重发」动作(由父视图注入,打开编辑 sheet)。
    var onEditTurn: ((UUID) -> Void)? = nil
    /// 历史 turn 的追问 / 导出报告动作(由父视图注入)。
    var onFollowUpTurn: ((UUID) -> Void)? = nil
    var onExportTurn: ((UUID) -> Void)? = nil
    var onShareTurn: ((UUID) -> Void)? = nil

    @State private var collapsedTurns: Set<UUID> = []
    @State private var anonymousRecapTurns: Set<UUID> = []
    @State private var copiedSummaryTurnID: UUID? = nil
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
    }

    // MARK: - 历史 turn

    private func historicalTurn(_ turn: Turn) -> some View {
        let isCollapsed = collapsedTurns.contains(turn.id)
        let rounds = (turn.tournamentRounds ?? []).sorted { $0.index < $1.index }
        let podium = TournamentRecapMapper.extractPodium(
            rounds: rounds,
            snapshot: turn.providerSnapshot,
            totalContenders: turn.orderedPanelConfigs.count
        )
        let isAnonymous = anonymousRecapTurns.contains(turn.id)
        let anonymousLabels = isAnonymous ? Self.anonymousLabelMap(for: turn) : [:]
        return ModeTurnCard(
            title: ConversationMode.tournament.turnCardTitle,
            subtitle: isCollapsed ? TurnFold.preview(turn) : "\(turn.orderedPanelConfigs.count) 位选手 · \(max(rounds.count, 1)) 轮淘汰赛",
            icon: "trophy",
            tint: tournamentTint,
            collapsed: isCollapsed,
            summaryMeta: TurnFold.summaryMeta(
                panelCount: turn.orderedPanelConfigs.count,
                imageCount: turn.images?.count ?? 0,
                badge: podium != nil ? "已决冠军" : "\(max(rounds.count, 1)) 轮赛程"
            ),
            onToggleCollapse: { TurnFold.toggle(turn.id, in: &collapsedTurns) }
        ) {
            PromptBubble(prompt: turn.prompt, timestamp: turn.timestamp, images: turn.images ?? [],
                         onFork: { viewModel.forkConversation(fromTurnID: turn.id) },
                         onEdit: onEditTurn.map { f in { f(turn.id) } },
                         onFollowUp: onFollowUpTurn.map { f in { f(turn.id) } },
                         onExportReport: onExportTurn.map { f in { f(turn.id) } },
                         onShareImage: onShareTurn.map { f in { f(turn.id) } })

            // 冠军横幅(最终冠军 + 亚军 + 胜率榜同步 / 赛况摘要复制分享 / 匿名复盘切换)。
            if let podium {
                eraseView(
                    championBanner(
                        turn: turn,
                        podium: podium,
                        isAnonymous: isAnonymous,
                        anonymousLabels: anonymousLabels
                    )
                )
            }

            // 种子回答(各家对原问题的回答)。
            seedHeader(count: turn.orderedPanelConfigs.count)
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

            // 对决赛程。
            if !rounds.isEmpty {
                FullWidthConvergenceDivider(
                    label: isAnonymous ? "匿名淘汰赛晋级对阵" : "淘汰赛晋级对阵",
                    icon: "trophy.fill",
                    tint: tournamentTint
                )
            }
            ForEach(Array(rounds.enumerated()), id: \.element.id) { offset, round in
                if offset > 0 {
                    bracketConnector(label: "晋级下一轮 · \(round.title)")
                }
                eraseView(
                    roundBracket(
                        round,
                        isFinal: offset == rounds.count - 1 && rounds.count > 1,
                        snapshot: turn.providerSnapshot,
                        anonymousLabels: anonymousLabels
                    )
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

    // MARK: - 直播 turn

    private func liveTurn(prompt: String) -> some View {
        let rounds = liveTournamentRounds.sorted { $0.index < $1.index }
        return ModeTurnCard(
            title: ConversationMode.tournament.turnCardTitle,
            subtitle: rounds.isEmpty ? "选手正在各自作答" : "裁判正在裁定对决",
            icon: "trophy",
            tint: tournamentTint,
            isLive: isRunning
        ) {
            PromptBubble(prompt: prompt, timestamp: Date(), images: liveImages)

            seedHeader(count: livePanel.count)
            if !liveStates.isEmpty {
                panelStack(count: livePanel.count) {
                    ForEach(livePanel) { cfg in
                        if let state = liveStates[cfg.id] {
                            ResponseColumnView(config: cfg, state: state)
                                .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                    }
                }
            }

            if !rounds.isEmpty {
                FullWidthConvergenceDivider(
                    label: "实时淘汰赛对阵",
                    icon: "trophy.fill",
                    tint: tournamentTint
                )
            }
            ForEach(Array(rounds.enumerated()), id: \.element.id) { offset, round in
                if offset > 0 {
                    bracketConnector(label: "晋级下一轮 · \(round.title)")
                }
                roundBracket(round, isFinal: false, snapshot: liveSnapshot)
            }
        }
    }

    // MARK: - 赛程渲染

    /// 判断对阵卡片在当前宽度下是否应采用 Duo 双列并排网格展示（每场对阵至少约 270pt，>= 2 场且宽度 >= 580pt）。
    /// 7.6" 内屏旋转态（669×951 横向折痕）不强拆双列堆叠，改走单列横向 A-VS-B。
    static func usesTwoColumnBracketGrid(
        matchCount: Int,
        availableWidth: CGFloat,
        stacksVertically: Bool,
        duoContext: iPhoneDuoLayoutContext? = nil
    ) -> Bool {
        guard !stacksVertically, matchCount >= 2 else { return false }
        if let duoContext, duoContext.isInnerUnfolded && !duoContext.hasVerticalHinge {
            return false
        }
        return availableWidth >= 580
    }

    /// 7.6" 书本展开态单场决赛：左右选手沿 24pt 中央折痕分栏，避免 VS 徽章落于 x=475pt 铰链。
    static func usesHingeSplitParticipants(
        duoContext: iPhoneDuoLayoutContext,
        availableWidth: CGFloat,
        preferStacked: Bool
    ) -> Bool {
        !preferStacked && duoContext.hasVerticalHinge && availableWidth >= 600
    }

    /// 7.6" 书本展开态冠军横幅：拆分为左翼奖杯信息 + 24pt 折痕槽 + 右翼 2×2 操作区。
    static func usesSplitChampionBanner(
        duoContext: iPhoneDuoLayoutContext,
        availableWidth: CGFloat
    ) -> Bool {
        duoContext.hasVerticalHinge && availableWidth >= 640
    }

    private func roundBracket(
        _ round: TournamentRound,
        isFinal: Bool,
        snapshot: [String: ProviderConfig],
        anonymousLabels: [String: String] = [:]
    ) -> some View {
        let accent = isFinal ? championGold : tournamentTint
        let useTwoColMatches = Self.usesTwoColumnBracketGrid(
            matchCount: round.matches.count,
            availableWidth: chatColumnWidth,
            stacksVertically: stacksVertically,
            duoContext: duoContext
        )
        return VStack(alignment: .leading, spacing: stacksVertically ? 10 : 12) {
            roundHeader(index: round.index, title: round.title, matchCount: round.matches.count, isFinal: isFinal)
            if useTwoColMatches {
                AdaptivePanelGrid(
                    minColumnWidth: 360,
                    dualColumnThreshold: 560,
                    spacing: 12,
                    count: round.matches.count
                ) {
                    ForEach(Array(round.matches.enumerated()), id: \.element.id) { idx, match in
                        matchCard(
                            match,
                            matchIndex: idx,
                            isFinal: isFinal,
                            preferStackedParticipants: true,
                            snapshot: snapshot,
                            anonymousLabels: anonymousLabels
                        )
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(round.matches.enumerated()), id: \.element.id) { idx, match in
                        matchCard(
                            match,
                            matchIndex: idx,
                            isFinal: isFinal,
                            preferStackedParticipants: stacksVertically,
                            snapshot: snapshot,
                            anonymousLabels: anonymousLabels
                        )
                    }
                }
            }
        }
        .padding(stacksVertically ? 10 : 14)
        .background(roundBackground(accent: accent))
        .overlay {
            RoundedRectangle(cornerRadius: stacksVertically ? 16 : 18, style: .continuous)
                .strokeBorder(accent.opacity(isFinal ? 0.30 : 0.18), lineWidth: isFinal ? 1.2 : 1)
        }
    }

    private func matchCard(
        _ match: TournamentRound.Match,
        matchIndex: Int,
        isFinal: Bool,
        preferStackedParticipants: Bool,
        snapshot: [String: ProviderConfig],
        anonymousLabels: [String: String] = [:]
    ) -> some View {
        let aWon = match.winnerProviderID == match.aProviderID
        let bWon = match.bProviderID != nil && match.winnerProviderID == match.bProviderID
        let isBye = match.bProviderID == nil
        let hasError = !(match.error ?? "").isEmpty
        let accent = isFinal ? championGold : tournamentTint
        let hingeSplit = Self.usesHingeSplitParticipants(
            duoContext: duoContext,
            availableWidth: chatColumnWidth,
            preferStacked: preferStackedParticipants
        )
        return VStack(alignment: .leading, spacing: 9) {
            // 对阵序号 + 状态徽章（fixedSize 防止窄列断行）；折痕分栏时将 VS 徽章移至卡头避开 x=475pt 铰链。
            HStack(spacing: 8) {
                Text(isFinal ? "FINAL" : "MATCH \(matchIndex + 1)")
                    .font(.system(.caption2, design: .monospaced).weight(.heavy))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(accent.opacity(0.12), in: Capsule())
                    .fixedSize()
                if hingeSplit {
                    vsMedallion
                }
                Spacer(minLength: 4)
                matchStatusBadge(hasError: hasError, isBye: isBye, hasWinner: aWon || bWon, accent: accent)
            }

            matchParticipants(
                match,
                snapshot: snapshot,
                aWon: aWon,
                bWon: bWon,
                preferStacked: preferStackedParticipants,
                anonymousLabels: anonymousLabels
            )

            if let err = match.error, !err.isEmpty {
                Label("裁判调用失败：\(err)", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if !match.rationale.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    Capsule()
                        .fill(accent.opacity(0.45))
                        .frame(width: 2.5)
                    Text(match.rationale)
                        .font(.callout)
                        .lineSpacing(2)
                        .foregroundStyle(.primary.opacity(0.86))
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.top, 2)
            }
        }
        .padding(stacksVertically ? 11 : 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.38),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(accent.opacity(isFinal ? 0.28 : 0.14), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func matchStatusBadge(hasError: Bool, isBye: Bool, hasWinner: Bool, accent: Color) -> some View {
        if hasError {
            Label("裁定异常", systemImage: "xmark.octagon.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.red)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.red.opacity(0.11), in: Capsule())
                .fixedSize()
        } else if isBye {
            Label("轮空晋级", systemImage: "forward.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.secondary.opacity(0.11), in: Capsule())
                .fixedSize()
        } else if hasWinner {
            Label("已决胜负", systemImage: "checkmark.seal.fill")
                .font(.caption2.weight(.bold))
                .foregroundStyle(accent)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(accent.opacity(0.12), in: Capsule())
                .fixedSize()
        }
    }

    @ViewBuilder
    private func matchParticipants(
        _ match: TournamentRound.Match,
        snapshot: [String: ProviderConfig],
        aWon: Bool,
        bWon: Bool,
        preferStacked: Bool,
        anonymousLabels: [String: String] = [:]
    ) -> some View {
        if preferStacked {
            stackedMatchParticipants(match, snapshot: snapshot, aWon: aWon, bWon: bWon, anonymousLabels: anonymousLabels)
        } else {
            ViewThatFits(in: .horizontal) {
                wideMatchParticipants(match, snapshot: snapshot, aWon: aWon, bWon: bWon, anonymousLabels: anonymousLabels)
                stackedMatchParticipants(match, snapshot: snapshot, aWon: aWon, bWon: bWon, anonymousLabels: anonymousLabels)
            }
        }
    }

    @ViewBuilder
    private func wideMatchParticipants(
        _ match: TournamentRound.Match,
        snapshot: [String: ProviderConfig],
        aWon: Bool,
        bWon: Bool,
        anonymousLabels: [String: String]
    ) -> some View {
        if Self.usesHingeSplitParticipants(
            duoContext: duoContext,
            availableWidth: chatColumnWidth,
            preferStacked: false
        ) {
            PanelGridRowLayout(
                columnCount: 2,
                columnSpacing: iPhoneDuoSpec.innerHingeSafeGutter,
                rowSpacing: 8,
                equalizesRowHeights: true
            ) {
                contenderChip(providerID: match.aProviderID, snapshot: snapshot, won: aWon, fullWidth: true, anonymousLabels: anonymousLabels)
                secondContender(match, snapshot: snapshot, bWon: bWon, fullWidth: true, anonymousLabels: anonymousLabels)
            }
        } else {
            HStack(alignment: .center, spacing: 10) {
                contenderChip(providerID: match.aProviderID, snapshot: snapshot, won: aWon, fullWidth: true, anonymousLabels: anonymousLabels)
                vsMedallion
                secondContender(match, snapshot: snapshot, bWon: bWon, fullWidth: true, anonymousLabels: anonymousLabels)
            }
        }
    }

    private func stackedMatchParticipants(
        _ match: TournamentRound.Match,
        snapshot: [String: ProviderConfig],
        aWon: Bool,
        bWon: Bool,
        anonymousLabels: [String: String]
    ) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            contenderChip(providerID: match.aProviderID, snapshot: snapshot, won: aWon, fullWidth: true, anonymousLabels: anonymousLabels)
            HStack(spacing: 8) {
                Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 1)
                vsMedallion
                Rectangle().fill(Color.secondary.opacity(0.18)).frame(height: 1)
            }
            .padding(.horizontal, 4)
            secondContender(match, snapshot: snapshot, bWon: bWon, fullWidth: true, anonymousLabels: anonymousLabels)
        }
    }

    @ViewBuilder
    private func secondContender(
        _ match: TournamentRound.Match,
        snapshot: [String: ProviderConfig],
        bWon: Bool,
        fullWidth: Bool,
        anonymousLabels: [String: String]
    ) -> some View {
        if let bID = match.bProviderID {
            contenderChip(providerID: bID, snapshot: snapshot, won: bWon, fullWidth: fullWidth, anonymousLabels: anonymousLabels)
        } else {
            byeChip(fullWidth: fullWidth)
        }
    }

    private var vsMedallion: some View {
        let base = Text("VS")
            .font(.system(.caption2, design: .monospaced).weight(.black))
            .foregroundStyle(tournamentTint)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)

        return eraseView(base)
            .background(tournamentTint.opacity(0.11), in: Capsule())
            .overlay {
                Capsule().strokeBorder(tournamentTint.opacity(0.22), lineWidth: 1)
            }
            .fixedSize()
    }

    private func contenderChip(
        providerID: String,
        snapshot: [String: ProviderConfig],
        won: Bool,
        fullWidth: Bool,
        anonymousLabels: [String: String] = [:]
    ) -> some View {
        let name = anonymousLabels[providerID]
            ?? snapshot[providerID].map { PromptBuilders.providerLabel($0) }
            ?? "选手"
        return HStack(spacing: 6) {
            Image(systemName: won ? "crown.fill" : "circle.fill")
                .font(.system(size: won ? 11 : 6, weight: .bold))
                .foregroundStyle(won ? championGold : Color.secondary.opacity(0.45))
                .fixedSize()
            Text(name)
                .font(.caption.weight(won ? .bold : .semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(won ? Color.primary : Color.secondary)
            Spacer(minLength: 4)
            if won {
                Text("晋级")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(championGold)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(championGold.opacity(0.16), in: Capsule())
                    .fixedSize()
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .frame(maxWidth: fullWidth ? .infinity : 240, alignment: .leading)
        .background(
            (won ? championGold.opacity(0.15) : Color.platformControlBackground.opacity(0.45)),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder((won ? championGold : Color.primary).opacity(won ? 0.42 : 0.08), lineWidth: won ? 1.2 : 1)
        }
        .opacity(won ? 1.0 : 0.84)
    }

    private func byeChip(fullWidth: Bool) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "forward.end.fill")
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text("轮空")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .frame(maxWidth: fullWidth ? .infinity : nil, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.36), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(Color.secondary.opacity(0.14), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        }
    }

    private func championBanner(
        turn: Turn,
        podium: TournamentRecapMapper.PodiumSummary,
        isAnonymous: Bool,
        anonymousLabels: [String: String]
    ) -> some View {
        let cfg = podium.champion
        let champName = anonymousLabels[cfg.id.uuidString] ?? PromptBuilders.providerLabel(cfg)
        let runnerUpName = podium.runnerUp.map { ru in
            anonymousLabels[ru.id.uuidString] ?? PromptBuilders.providerLabel(ru)
        }
        let isSynced = viewModel.isTournamentSyncedToLeaderboard(turnID: turn.id)
        let syncNotice = viewModel.tournamentSyncNotice(for: turn.id)
        let summaryText = TournamentRecapMapper.buildMatchSummaryText(turn: turn)
        let isCopied = copiedSummaryTurnID == turn.id
        let corner: CGFloat = stacksVertically ? 16 : 18
        let splitBanner = Self.usesSplitChampionBanner(duoContext: duoContext, availableWidth: chatColumnWidth)
        let compactTitles = stacksVertically || duoContext.isOuterCompact

        let podiumInfo = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [championGold, championGold.opacity(0.62)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: "trophy.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                }
                .frame(width: 38, height: 38)
                .shadow(color: championGold.opacity(0.28), radius: 10, x: 0, y: 5)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("最终冠军")
                            .font(.caption2.weight(.heavy))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(championGold, in: Capsule())
                            .fixedSize()
                        Text(isAnonymous ? "匿名盲测复盘" : cfg.kind.displayName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(champName)
                        .font(.system(.headline, design: .rounded).weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if let runnerUpName {
                        HStack(spacing: 5) {
                            Text("亚军")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.secondary.opacity(0.12), in: Capsule())
                            Text(runnerUpName)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.middle)
                        }
                    }
                }
                Spacer(minLength: 0)
            }

            if let syncNotice, !syncNotice.isEmpty {
                Label(syncNotice, systemImage: isSynced ? "checkmark.seal.fill" : "info.circle.fill")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(isSynced ? Color(red: 0.10, green: 0.64, blue: 0.44) : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        let bannerActions = eraseView(
            championBannerActions(
                turn: turn,
                podium: podium,
                isSynced: isSynced,
                isCopied: isCopied,
                isAnonymous: isAnonymous,
                summaryText: summaryText,
                compactTitles: compactTitles,
                asTwoByTwoGrid: splitBanner
            )
        )

        let bodyContent = VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [championGold, championGold.opacity(0.55), championGold.opacity(0.16)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 4)
            Group {
                if splitBanner {
                    PanelGridRowLayout(
                        columnCount: 2,
                        columnSpacing: iPhoneDuoSpec.innerHingeSafeGutter,
                        rowSpacing: 10,
                        equalizesRowHeights: false
                    ) {
                        podiumInfo
                        bannerActions
                    }
                } else {
                    VStack(alignment: .leading, spacing: 11) {
                        podiumInfo
                        bannerActions
                    }
                }
            }
            .padding(stacksVertically ? 12 : 15)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .fill(LinearGradient(colors: [championGold.opacity(0.20), championGold.opacity(0.05), Color.clear],
                                         startPoint: .leading, endPoint: .trailing))
            }
        }

        return eraseView(bodyContent)
            .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: corner, style: .continuous)
                    .strokeBorder(championGold.opacity(0.42), lineWidth: 1.25)
            }
            .shadow(color: championGold.opacity(0.12), radius: 16, x: 0, y: 8)
    }

    @ViewBuilder
    private func championBannerActions(
        turn: Turn,
        podium: TournamentRecapMapper.PodiumSummary,
        isSynced: Bool,
        isCopied: Bool,
        isAnonymous: Bool,
        summaryText: String,
        compactTitles: Bool,
        asTwoByTwoGrid: Bool
    ) -> some View {
        let syncButton = Button {
            _ = viewModel.syncTournamentPodiumToLeaderboard(turn: turn)
        } label: {
            championChipLabel(
                title: isSynced ? (compactTitles ? "已同步" : "已同步至胜率榜") : (compactTitles ? "同步胜率榜" : "同步冠亚军入胜率榜"),
                systemImage: isSynced ? "checkmark.circle.fill" : "chart.bar.fill",
                foreground: isSynced ? Color(red: 0.10, green: 0.64, blue: 0.44) : .white,
                fill: isSynced
                    ? Color(red: 0.10, green: 0.64, blue: 0.44).opacity(0.14)
                    : (podium.runnerUp == nil ? Color.secondary.opacity(0.35) : championGold),
                stroke: isSynced ? Color(red: 0.10, green: 0.64, blue: 0.44).opacity(0.32) : .clear,
                bold: true,
                fillWidth: asTwoByTwoGrid
            )
        }
        .buttonStyle(.plain)
        .disabled(isSynced || podium.runnerUp == nil)

        let copyButton = Button {
            copyMatchSummary(summaryText, turnID: turn.id)
        } label: {
            championChipLabel(
                title: isCopied ? "已复制" : (compactTitles ? "复制赛况" : "复制赛况摘要"),
                systemImage: isCopied ? "checkmark" : "doc.on.doc",
                foreground: isCopied ? Color(red: 0.10, green: 0.64, blue: 0.44) : .primary,
                fill: Color.platformControlBackground.opacity(0.75),
                stroke: Color.primary.opacity(0.12),
                bold: false,
                fillWidth: asTwoByTwoGrid
            )
        }
        .buttonStyle(.plain)

        let shareButton = ShareLink(item: summaryText) {
            championChipLabel(
                title: compactTitles ? "分享" : "分享赛况",
                systemImage: "square.and.arrow.up",
                foreground: .primary,
                fill: Color.platformControlBackground.opacity(0.75),
                stroke: Color.primary.opacity(0.12),
                bold: false,
                fillWidth: asTwoByTwoGrid
            )
        }
        .buttonStyle(.plain)

        let anonymousButton = Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                if anonymousRecapTurns.contains(turn.id) {
                    anonymousRecapTurns.remove(turn.id)
                } else {
                    anonymousRecapTurns.insert(turn.id)
                }
            }
        } label: {
            championChipLabel(
                title: isAnonymous ? (compactTitles ? "显示模型" : "显示真实模型") : "匿名复盘",
                systemImage: isAnonymous ? "eye.fill" : "eye.slash.fill",
                foreground: isAnonymous ? tournamentTint : .secondary,
                fill: isAnonymous ? tournamentTint.opacity(0.14) : Color.platformControlBackground.opacity(0.60),
                stroke: (isAnonymous ? tournamentTint : Color.secondary).opacity(0.22),
                bold: false,
                fillWidth: asTwoByTwoGrid
            )
        }
        .buttonStyle(.plain)

        if asTwoByTwoGrid {
            LazyVGrid(
                columns: [
                    GridItem(.flexible(minimum: 110), spacing: 8),
                    GridItem(.flexible(minimum: 110), spacing: 8)
                ],
                spacing: 8
            ) {
                syncButton
                copyButton
                shareButton
                anonymousButton
            }
        } else {
            WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                syncButton
                copyButton
                shareButton
                anonymousButton
            }
        }
    }

    private func championChipLabel(
        title: String,
        systemImage: String,
        foreground: Color,
        fill: Color,
        stroke: Color,
        bold: Bool,
        fillWidth: Bool
    ) -> some View {
        let pill = Label(title, systemImage: systemImage)
            .font(.caption2.weight(bold ? .bold : .semibold))
            .lineLimit(1)
            .foregroundStyle(foreground)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)

        let styled = eraseView(pill)
            .frame(maxWidth: fillWidth ? .infinity : nil)
            .background(fill, in: Capsule())
            .overlay { Capsule().strokeBorder(stroke, lineWidth: 1) }

        return eraseView(styled)
            .frame(minHeight: TapTarget.chipHeight)
            .contentShape(Capsule())
    }

    private func copyMatchSummary(_ text: String, turnID: UUID) {
        Platform.copyText(text)
        copiedSummaryTurnID = turnID
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if copiedSummaryTurnID == turnID {
                copiedSummaryTurnID = nil
            }
        }
    }

    static func anonymousLabelMap(for turn: Turn) -> [String: String] {
        let mapping = PromptBuilders.AnonymousJudgeMapping.build(panel: turn.orderedPanelConfigs)
        return Dictionary(uniqueKeysWithValues: mapping.entries.map { ($0.realID, "匿名选手 #\($0.displayIndex)") })
    }

    private func seedHeader(count: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "person.3.fill")
                .font(.caption.weight(.bold))
                .foregroundStyle(tournamentTint)
            Text("种子回答")
                .font(.system(.subheadline, design: .rounded).weight(.bold))
            Text("\(count) 位选手")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(tournamentTint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(tournamentTint.opacity(0.11), in: Capsule())
                .fixedSize()
            Rectangle()
                .fill(tournamentTint.opacity(0.16))
                .frame(height: 1)
                .frame(maxWidth: .infinity)
        }
    }

    private func roundHeader(index: Int, title: String, matchCount: Int, isFinal: Bool) -> some View {
        let accent = isFinal ? championGold : tournamentTint
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                roundBadge(index: index, isFinal: isFinal, accent: accent)
                Text(title)
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text("\(matchCount) 场对决")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.secondary.opacity(0.10), in: Capsule())
                    .fixedSize()
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 8) {
                    roundBadge(index: index, isFinal: isFinal, accent: accent)
                    Text(title)
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                Text("\(matchCount) 场对决")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    private func roundBadge(index: Int, isFinal: Bool, accent: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: isFinal ? "crown.fill" : "flag.2.crossed.fill")
                .font(.system(size: 10, weight: .bold))
            Text("ROUND \(index)")
                .font(.system(.caption2, design: .monospaced).weight(.heavy))
        }
        .foregroundStyle(isFinal ? .white : accent)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(
            isFinal ? AnyShapeStyle(LinearGradient(colors: [accent, accent.opacity(0.70)], startPoint: .leading, endPoint: .trailing))
                    : AnyShapeStyle(accent.opacity(0.12)),
            in: Capsule()
        )
        .overlay {
            if !isFinal {
                Capsule().strokeBorder(accent.opacity(0.22), lineWidth: 1)
            }
        }
        .fixedSize()
    }

    private func bracketConnector(label: String) -> some View {
        HStack(spacing: 8) {
            if duoContext.hasVerticalHinge {
                Rectangle().fill(tournamentTint.opacity(0.20)).frame(width: 24, height: 1)
            } else {
                Rectangle().fill(tournamentTint.opacity(0.20)).frame(height: 1)
            }
            HStack(spacing: 4) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(label)
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(tournamentTint)
            .padding(.horizontal, 9)
            .padding(.vertical, 3)
            .background(tournamentTint.opacity(0.09), in: Capsule())
            .fixedSize()
            Rectangle().fill(tournamentTint.opacity(0.20)).frame(height: 1)
        }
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

    private func roundBackground(accent: Color) -> some View {
        let corner: CGFloat = stacksVertically ? 16 : 18
        return ZStack {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.platformControlBackground.opacity(0.28))
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.08), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }

    // MARK: - 工具

    /// 冠军 = 最后一轮(决赛)唯一对决的胜者。
    private func champion(rounds: [TournamentRound], snapshot: [String: ProviderConfig]) -> ProviderConfig? {
        guard let last = rounds.max(by: { $0.index < $1.index }),
              let winner = last.matches.last?.winnerProviderID else { return nil }
        return snapshot[winner]
    }

    private var liveSnapshot: [String: ProviderConfig] {
        Dictionary(uniqueKeysWithValues: livePanel.map { ($0.id.uuidString, $0) })
    }

    private var tournamentTint: Color {
        Color(red: 0.85, green: 0.62, blue: 0.13)
    }

    private var championGold: Color {
        Color(red: 0.90, green: 0.68, blue: 0.15)
    }
}

@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}
