import SwiftUI

/// Direct 模式：ChatGPT 风格的竖向气泡列表
struct DirectTurnsView: View {
    /// 驱动头部标签 / 主题色的模式。Translate 模式复用本视图(单模型气泡列表),只换标签与色。
    var mode: ConversationMode = .direct
    let conversation: Conversation
    let liveStates: [UUID: ResponseState]
    let livePrompt: String?
    var liveImages: [TurnImage] = []
    let livePanel: [ProviderConfig]
    /// 历史 turn 的分支/编辑/追问/导出动作(由持有 viewModel 的父视图注入)。
    var onForkTurn: ((UUID) -> Void)? = nil
    var onEditTurn: ((UUID) -> Void)? = nil
    var onFollowUpTurn: ((UUID) -> Void)? = nil
    var onExportTurn: ((UUID) -> Void)? = nil
    var onShareTurn: ((UUID) -> Void)? = nil
    /// 「换模型重答」候选 + 回调(turnID, 新 providerID)。
    var regenerateProviders: [ProviderConfig] = []
    var onRegenerate: ((UUID, UUID) -> Void)? = nil
    /// 应用某轮的待确认 workspace 写入(turnID, write)。
    var onApplyWrite: ((UUID, AppliedWrite) -> Void)? = nil
    /// 撤销某轮的 workspace 写入(turnID, write)。
    var onUndoWrite: ((UUID, AppliedWrite) -> Void)? = nil
    /// 自动升级建议:换更强模型重答 / 转议会重答(turnID)。
    var onEscalateStronger: ((UUID) -> Void)? = nil
    var onEscalateCouncil: ((UUID) -> Void)? = nil
    /// 撤销「全新上下文」截断(分隔线上的撤销按钮)。
    var onClearContextCutoff: (() -> Void)? = nil

    @State private var collapsedTurns: Set<UUID> = []
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。Duo 内屏 regular 但聊天列很窄时，气泡也改用紧凑边距。
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            ForEach(conversation.turns) { turn in
                // 显式稳定身份:切换会话时 conversation 整体替换,靠 turn.id 让 SwiftUI 做增量 diff,避免全量重建。
                historicalTurn(turn)
                    .id(turn.id)
                // 「全新上下文」截断点:分隔线提示以上轮次不再随请求发送,可点击撤销。
                if conversation.contextCutoffTurnID == turn.id {
                    ContextCutoffDivider(onUndo: onClearContextCutoff)
                }
            }
            if let livePrompt {
                liveTurn(prompt: livePrompt)
            }
        }
        .padding(.horizontal, listHorizontalPadding)
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
    }

    private func historicalTurn(_ turn: Turn) -> some View {
        let isCollapsed = collapsedTurns.contains(turn.id)
        return directTurnShell(
            isLive: false,
            collapsed: isCollapsed,
            collapsedPreview: TurnFold.preview(turn),
            onToggleCollapse: { TurnFold.toggle(turn.id, in: &collapsedTurns) }
        ) {
            userBubble(prompt: turn.prompt, timestamp: turn.timestamp, images: turn.images ?? [],
                       onFork: onForkTurn.map { f in { f(turn.id) } },
                       onEdit: onEditTurn.map { f in { f(turn.id) } },
                       onFollowUp: onFollowUpTurn.map { f in { f(turn.id) } },
                       onExportReport: onExportTurn.map { f in { f(turn.id) } },
                       onShareImage: onShareTurn.map { f in { f(turn.id) } })
            if isImageComparisonTurn(turn) {
                GeneratedImageComparison(
                    order: turn.panelOrder,
                    snapshot: turn.providerSnapshot,
                    imagesByProvider: turn.generatedImagesByProvider ?? [:],
                    errors: turn.imageGenErrors ?? [:]
                )
            } else {
                // 历史回看:有留痕的工具步骤树就展示(深入模式 / 带工具的回答)。
                if let steps = turn.toolSteps, !steps.isEmpty {
                    AgentStepsView(steps: steps)
                }
                if let cfg = turn.orderedPanelConfigs.first {
                    let key = cfg.id.uuidString
                    let sourceKind: DeliverableSourceKind = isDeepResearchTurn(turn) ? .research : .answer
                    assistantBubble(
                        config: cfg,
                        text: turn.responses[key] ?? "",
                        error: turn.errors[key],
                        streaming: false,
                        reasoning: turn.reasoningByProvider?[key],
                        tokenUsage: turn.tokenUsage?[key],
                        showActions: true,
                        sources: turn.sourcesByProvider?[key] ?? (turn.sources ?? []),
                        knowledgeSources: turn.knowledgeSources ?? [],
                        onRegenerate: onRegenerate.map { f in { pid in f(turn.id, pid) } },
                        routeNote: turn.routeNote,
                        deliverableTitle: deliverableTitle(for: turn, sourceKind: sourceKind),
                        deliverableSourceKind: sourceKind
                    )
                }
                // 省钱级联(实验):初答被裁判打了低分、已自动旗舰档重答 → 升级答单独一张卡,标注「已自动升级」。
                if let esc = turn.autoEscalation {
                    AutoEscalationCard(escalation: esc)
                }
                if let gen = turn.generatedImages, !gen.isEmpty {
                    ConversationImagesRow(images: gen)
                }
            }
            if let writes = turn.appliedWrites, !writes.isEmpty {
                AppliedWritesStrip(
                    writes: writes,
                    onApply: onApplyWrite.map { cb in { cb(turn.id, $0) } },
                    onUndo: onUndoWrite.map { cb in { cb(turn.id, $0) } }
                )
            }
            if let suggestion = turn.escalationSuggestion, onEscalateStronger != nil || onEscalateCouncil != nil {
                EscalationBanner(
                    suggestion: suggestion,
                    onStronger: onEscalateStronger.map { cb in { cb(turn.id) } },
                    onCouncil: onEscalateCouncil.map { cb in { cb(turn.id) } }
                )
            }
            TurnSourcesStrip(turn: turn)
        }
    }

    private func liveTurn(prompt: String) -> some View {
        directTurnShell(isLive: true) {
            userBubble(prompt: prompt, timestamp: Date(), images: liveImages)
            if let cfg = livePanel.first, let state = liveStates[cfg.id] {
                if !state.toolSteps.isEmpty {
                    AgentStepsView(steps: state.toolSteps)
                }
                assistantBubble(
                    config: cfg,
                    text: state.text,
                    error: errorMessage(state.phase),
                    streaming: isStreaming(state.phase),
                    reasoning: state.reasoning,
                    tokenUsage: (state.inputTokens > 0 || state.outputTokens > 0)
                        ? TurnTokenUsage(input: state.inputTokens, output: state.outputTokens) : nil
                )
            }
        }
    }

    private func directTurnShell<Content: View>(
        isLive: Bool,
        collapsed: Bool = false,
        collapsedPreview: String = "",
        onToggleCollapse: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                if let onToggleCollapse {
                    Button { onToggleCollapse() } label: {
                        Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(directTint)
                            // iOS 上折叠箭头的点击范围补到 44 点，图标大小不变。
                            .frame(width: TapTarget.iconSide, height: TapTarget.iconSide)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                Image(systemName: mode == .direct ? "bubble.left.and.text.bubble.right.fill" : mode.symbol)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(directTint)
                Text(mode.localizedDisplayName)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(directTint)
                if isLive {
                    Text("生成中")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(directTint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(directTint.opacity(0.11), in: Capsule())
                }
                if collapsed, !collapsedPreview.isEmpty {
                    Text(collapsedPreview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer()
            }
            if !collapsed {
                content()
            }
        }
        .padding(.horizontal, turnShellHorizontalPadding)
        .padding(.vertical, turnShellVerticalPadding)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [directTint.opacity(isLive ? 0.12 : 0.07), Color.platformControlBackground.opacity(0.24), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(directTint.opacity(isLive ? 0.26 : 0.12), lineWidth: 1)
        }
        .shadow(color: directTint.opacity(isLive ? 0.10 : 0.05), radius: 22, x: 0, y: 10)
    }

    private func userBubble(prompt: String, timestamp: Date, images: [TurnImage] = [],
                            onFork: (() -> Void)? = nil, onEdit: (() -> Void)? = nil,
                            onFollowUp: (() -> Void)? = nil, onExportReport: (() -> Void)? = nil,
                            onShareImage: (() -> Void)? = nil) -> some View {
        HStack {
            Spacer(minLength: userLeadingGutter)
            VStack(alignment: .trailing, spacing: 4) {
                if !images.isEmpty {
                    ConversationImagesRow(images: images)
                }
                if !prompt.isEmpty {
                    Text(prompt)
                        .font(.body)
                        .textSelection(.enabled)
                        .padding(.horizontal, 15)
                        .padding(.vertical, 11)
                        .background(
                            LinearGradient(
                                colors: [directTint.opacity(0.22), directTint.opacity(0.11)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(directTint.opacity(0.24), lineWidth: 1)
                        }
                }
                HStack(spacing: 6) {
                    if onFork != nil || onEdit != nil || onFollowUp != nil || onExportReport != nil || onShareImage != nil {
                        Menu {
                            if let onEdit {
                                Button { onEdit() } label: { Label("编辑并重发", systemImage: "pencil") }
                            }
                            if let onFollowUp {
                                Button { onFollowUp() } label: { Label("追问", systemImage: "arrowshape.turn.up.left") }
                            }
                            if let onFork {
                                Button { onFork() } label: { Label("从这里分支", systemImage: "arrow.triangle.branch") }
                            }
                            if let onShareImage {
                                Button { onShareImage() } label: { Label("复制本轮为图片", systemImage: "photo.on.rectangle") }
                            }
                            if let onExportReport {
                                Button { onExportReport() } label: { Label("导出本轮报告", systemImage: "square.and.arrow.up") }
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(.secondary)
                                // iOS 上点击范围补到 44 点，圆点图标保持原来大小。
                                .frame(width: TapTarget.iconSide == 22 ? 30 : 44, height: TapTarget.iconSide == 22 ? 30 : 44)
                                .contentShape(Circle())
                        }
                        .menuStyle(.borderlessButton)
                        .menuIndicator(.hidden)
                        .fixedSize()
                        .accessibilityLabel("本轮问题操作")
                    }
                    // 直接模式的时间也固定成 24 小时，避免和状态栏一个 12 小时、一个 24 小时。
                    Text(ConversationChromeCopy.messageTime(timestamp))
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .accessibilityIdentifier("kown.turn.time")
                }
            }
        }
    }

    private func assistantBubble(config: ProviderConfig, text: String, error: String?, streaming: Bool,
                                 reasoning: String? = nil, tokenUsage: TurnTokenUsage? = nil,
                                 showActions: Bool = false, sources: [SourceRef] = [],
                                 knowledgeSources: [KnowledgeSourceRef] = [],
                                 onRegenerate: ((UUID) -> Void)? = nil,
                                 routeNote: String? = nil,
                                 deliverableTitle: String? = nil,
                                 deliverableSourceKind: DeliverableSourceKind = .answer) -> some View {
        HStack(alignment: .top, spacing: assistantSpacing) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor(config).opacity(0.90), accentColor(config).opacity(0.46)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: providerSymbol(config))
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: assistantAvatarSize, height: assistantAvatarSize)
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: accentColor(config).opacity(0.16), radius: 10, x: 0, y: 5)

            VStack(alignment: .leading, spacing: 8) {
                assistantHeader(config: config, streaming: streaming, tokenUsage: tokenUsage)
                // 学习型成本路由的可解释理由角标(仅自动选模型 + 学习决策生效的轮有)。
                if let routeNote, !routeNote.isEmpty {
                    Label(routeNote, systemImage: "arrow.triangle.branch")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(accentColor(config).opacity(0.08), in: Capsule())
                        .overlay { Capsule().strokeBorder(accentColor(config).opacity(0.16), lineWidth: 1) }
                }
                if let reasoning, !reasoning.isEmpty {
                    ReasoningDisclosure(reasoning: reasoning, streaming: streaming, tint: accentColor(config))
                }
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .font(.callout)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                } else if text.isEmpty {
                    Text(streaming ? "正在思考..." : "(空响应)")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    MarkdownText(text: streaming ? text : citationLinkified(text, sources: sources, knowledgeSources: knowledgeSources),
                                 streaming: streaming)
                        .knowledgeCitationHost(streaming ? [] : knowledgeSources)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if showActions, error == nil, !text.isEmpty {
                    AnswerFooterBar(text: text, providerName: config.displayName, model: config.model,
                                    deliverableTitle: deliverableTitle,
                                    deliverableSourceKind: deliverableSourceKind,
                                    sources: sources, tint: accentColor(config),
                                    regenerateProviders: onRegenerate == nil ? [] : regenerateProviders,
                                    onRegenerate: onRegenerate)
                        .padding(.top, 2)
                }
            }
            .padding(.horizontal, messageHorizontalPadding)
            .padding(.vertical, 12)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color.platformControlBackground.opacity(0.55))
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [accentColor(config).opacity(0.08), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(accentColor(config).opacity(0.20), lineWidth: 1)
            }
            Spacer(minLength: assistantTrailingGutter)
        }
    }

    private func isDeepResearchTurn(_ turn: Turn) -> Bool {
        turn.toolSteps?.contains { $0.toolName.hasPrefix("research_") } == true
    }

    private func deliverableTitle(for turn: Turn, sourceKind: DeliverableSourceKind) -> String {
        let prompt = turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let prefix = sourceKind == .research ? "深度研究" : "回答"
        guard !prompt.isEmpty else { return "\(prefix)交付物" }
        return "\(prefix) · \(String(prompt.prefix(36)))"
    }

    private func assistantHeader(config: ProviderConfig, streaming: Bool, tokenUsage: TurnTokenUsage?) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                Text(config.displayName)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Text(config.model)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if let tokenUsage, tokenUsage.input > 0 || tokenUsage.output > 0 {
                    TokenCostPill(usage: tokenUsage, model: config.model, providerKind: config.kind)
                }
                if streaming {
                    streamingBadge(config: config)
                }
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(config.displayName)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    if streaming {
                        streamingBadge(config: config)
                    }
                }
                Text(config.model)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if let tokenUsage, tokenUsage.input > 0 || tokenUsage.output > 0 {
                    TokenCostPill(usage: tokenUsage, model: config.model, providerKind: config.kind)
                }
            }
        }
    }

    private func streamingBadge(config: ProviderConfig) -> some View {
        HStack(spacing: 5) {
            ProgressView().controlSize(.small)
            Text("生成中")
        }
        .font(.caption2.weight(.semibold))
        .foregroundStyle(accentColor(config))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(accentColor(config).opacity(0.10), in: Capsule())
    }

    private var usesCompactChatLayout: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(
            horizontal: hSizeClass,
            columnWidth: chatColumnWidth
        )
        #else
        return false
        #endif
    }

    private var listHorizontalPadding: CGFloat {
        usesCompactChatLayout ? 10 : 18
    }

    private var turnShellHorizontalPadding: CGFloat {
        usesCompactChatLayout ? 10 : 14
    }

    private var turnShellVerticalPadding: CGFloat {
        usesCompactChatLayout ? 12 : 14
    }

    private var userLeadingGutter: CGFloat {
        usesCompactChatLayout ? 20 : 60
    }

    private var assistantTrailingGutter: CGFloat {
        usesCompactChatLayout ? 8 : 60
    }

    private var assistantSpacing: CGFloat {
        usesCompactChatLayout ? 9 : 12
    }

    private var assistantAvatarSize: CGFloat {
        usesCompactChatLayout ? 30 : 34
    }

    private var messageHorizontalPadding: CGFloat {
        usesCompactChatLayout ? 13 : 15
    }

    private func isStreaming(_ phase: ResponsePhase) -> Bool {
        if case .streaming = phase { return true }
        return false
    }

    private func errorMessage(_ phase: ResponsePhase) -> String? {
        if case .failed(let m) = phase { return m }
        return nil
    }

    /// 多模型图像生成对比的轮:有按 provider 分组的出图或出图错误。
    private func isImageComparisonTurn(_ turn: Turn) -> Bool {
        !(turn.generatedImagesByProvider?.isEmpty ?? true) || !(turn.imageGenErrors?.isEmpty ?? true)
    }

    private func accentColor(_ cfg: ProviderConfig) -> Color {
        cfg.kownTint
    }

    private func providerSymbol(_ cfg: ProviderConfig) -> String {
        cfg.kownSymbol
    }

    private var directTint: Color {
        mode.kownTint
    }
}

/// 省钱级联(实验)的升级答卡:初答(便宜档)被裁判打了低分后,自动用旗舰档重答的结果。
/// 初答保留在上方原位,本卡标注「已自动升级」+ 评分上下文 + 升级答全文(+ 成本角标)。
struct AutoEscalationCard: View {
    let escalation: AutoEscalation

    private var tint: Color { Color(red: 0.55, green: 0.36, blue: 0.92) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("已自动升级", systemImage: "arrow.up.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.12), in: Capsule())
                Text(escalation.toModel)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if let usage = escalation.tokenUsage, usage.input > 0 || usage.output > 0 {
                    TokenCostPill(usage: usage, model: escalation.toModel,
                                  providerKind: ProviderKind(rawValue: escalation.providerKind) ?? .openAICompatible)
                }
            }
            Text("初答(\(escalation.fromModel))评分 \(escalation.score)/10,低于阈值 \(escalation.threshold),已自动用旗舰档重答。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            if let error = escalation.error {
                Label("升级重答失败:\(error)", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else if escalation.text.isEmpty {
                Text("(空响应)")
                    .font(.body)
                    .foregroundStyle(.tertiary)
            } else {
                MarkdownText(text: escalation.text, streaming: false)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(Color.platformControlBackground.opacity(0.55))
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.10), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
    }
}

/// 自动升级建议横幅(建议式):答卡下方非侵入提示,点按钮才重答,默认仅建议。
struct EscalationBanner: View {
    let suggestion: EscalationSuggestion
    /// nil 表示不提供该动作(隐藏对应按钮)。
    var onStronger: (() -> Void)? = nil
    var onCouncil: (() -> Void)? = nil

    private var tint: Color { Color(red: 0.92, green: 0.55, blue: 0.22) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "wand.and.stars")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                    .padding(.top, 1)
                Text("可能想更稳一点?\(suggestion.reason),要不要换更强的方式再答一次?")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                if let onStronger {
                    actionButton("换更强模型重答", icon: "arrow.up.circle.fill", action: onStronger)
                }
                if let onCouncil {
                    actionButton("转议会重答", icon: "person.3.fill", action: onCouncil)
                }
                Spacer(minLength: 0)
            }
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 1)
        }
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .background(tint.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(tint.opacity(0.30), lineWidth: 1))
                .foregroundStyle(tint)
        }
        .buttonStyle(.plain)
    }
}
