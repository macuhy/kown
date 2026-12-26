import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 社媒工坊跨平台 Sheet 尺寸、键盘收起与 Duo 统一规范

/// 0.39.0 全部 9 大社媒工坊与总控台统一的跨平台尺寸、窄屏断点与关闭/键盘交互规范（纯值类型，便于单测）。
enum SocialStudioSheetChromeSpec {
    /// macOS 社媒总控台 Sheet 最小与默认理想尺寸（兼容 13" MacBook 且舒展不局促）。
    static let macHubMinSize = CGSize(width: 780, height: 620)
    static let macHubIdealSize = CGSize(width: 1000, height: 740)

    /// macOS 9 大专项社媒工坊 Sheet 最小与默认理想尺寸。
    static let macWorkshopMinSize = CGSize(width: 760, height: 620)
    static let macWorkshopIdealSize = CGSize(width: 960, height: 740)

    /// 紧凑顶栏切换阈值：低于此宽度时自动双行折行，防止 375–466pt 窄屏顶栏按钮溢出或标题挤成竖排单字。
    static let compactHeaderBreakpoint: CGFloat = 480

    /// 双栏工作区最小容器宽度：低于此宽度即使在展开/桌面态也平滑退化为单列。
    static let minimumDualPaneWidth: CGFloat = 600

    /// 给定容器宽度与 Duo 形态，判断是否启用紧凑顶栏布局。
    static func usesCompactHeader(posture: DuoDisplayPosture, containerWidth: CGFloat) -> Bool {
        if posture == .outerCompact { return true }
        if containerWidth.isFinite, containerWidth > 0, containerWidth < compactHeaderBreakpoint {
            return true
        }
        return false
    }

    /// 给定容器宽度与 Duo 形态，判断是否可安全启用双栏布局（避免窄窗挤压）。
    static func usesDualPane(posture: DuoDisplayPosture, containerWidth: CGFloat) -> Bool {
        guard posture != .outerCompact else { return false }
        if containerWidth.isFinite, containerWidth > 0 {
            return containerWidth >= minimumDualPaneWidth
        }
        return true
    }

    /// 在 iOS 端主动收起当前第一响应者键盘。
    @MainActor
    static func dismissKeyboard() {
        #if os(iOS)
        UIApplication.shared.sendAction(
            #selector(UIResponder.resignFirstResponder),
            to: nil,
            from: nil,
            for: nil
        )
        #endif
    }
}

extension View {
    /// 为社媒工坊长文本 `TextEditor` / 表单滚动容器补齐 iOS 交互式下滑收起键盘能力（单层类型擦除，不增加泛型栈深）。
    func kownSocialScrollKeyboardDismiss() -> AnyView {
        #if os(iOS)
        return self
            .scrollDismissesKeyboard(.interactively)
            .kownEraseToAnyView()
        #else
        return self.kownEraseToAnyView()
        #endif
    }

    /// 在 iOS 端为 `TextEditor` 附加标准键盘顶部「收起键盘」按钮，防止长文本编辑遮挡底部操作栏。
    func kownSocialTextEditorKeyboardAccessory() -> AnyView {
        #if os(iOS)
        return self
            .toolbar {
                ToolbarItemGroup(placement: .keyboard) {
                    Spacer()
                    Button("收起键盘") {
                        SocialStudioSheetChromeSpec.dismissKeyboard()
                    }
                    .font(.subheadline.weight(.semibold))
                }
            }
            .kownEraseToAnyView()
        #else
        return self.kownEraseToAnyView()
        #endif
    }
}

// MARK: - 顶层「转社媒」透传请求与 Environment Action

/// 从任意聊天轮次、单模型回答卡片或工作台入口拉起「社媒创作中心」的标准化载荷。
struct SocialStudioTurnRequest: Identifiable, Sendable {
    let id = UUID()
    let conversation: Conversation?
    let targetTurn: Turn?
    let sourceTitle: String
    let sourceText: String
    let mode: ConversationMode
    let initialWorkshop: SocialWorkshopSlot?

    init(
        conversation: Conversation? = nil,
        targetTurn: Turn? = nil,
        sourceTitle: String = "",
        sourceText: String = "",
        mode: ConversationMode? = nil,
        initialWorkshop: SocialWorkshopSlot? = nil
    ) {
        self.conversation = conversation
        self.targetTurn = targetTurn ?? conversation?.turns.last
        let resolvedTitle: String = {
            let trimmed = sourceTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return trimmed }
            if let turnPrompt = (targetTurn ?? conversation?.turns.last)?.prompt
                .trimmingCharacters(in: .whitespacesAndNewlines), !turnPrompt.isEmpty {
                return String(turnPrompt.prefix(48))
            }
            if let convTitle = conversation?.title.trimmingCharacters(in: .whitespacesAndNewlines),
               !convTitle.isEmpty {
                return convTitle
            }
            return "Kown 社媒创作"
        }()
        self.sourceTitle = resolvedTitle
        self.sourceText = sourceText
        self.mode = mode ?? conversation?.mode ?? .council
        self.initialWorkshop = initialWorkshop
    }
}

/// 顶层拉起社媒创作中心的 Environment Action，避免在每个回答卡片叶子节点挂载 `.sheet` 导致栈深膨胀。
struct OpenSocialStudioAction: Sendable {
    let handler: @MainActor @Sendable (SocialStudioTurnRequest) -> Void

    @MainActor
    func callAsFunction(_ request: SocialStudioTurnRequest) {
        handler(request)
    }

    static let noop = OpenSocialStudioAction { _ in }
}

private struct OpenSocialStudioActionKey: EnvironmentKey {
    static let defaultValue: OpenSocialStudioAction = .noop
}

extension EnvironmentValues {
    var openSocialStudio: OpenSocialStudioAction {
        get { self[OpenSocialStudioActionKey.self] }
        set { self[OpenSocialStudioActionKey.self] = newValue }
    }
}

// MARK: - 活跃会话 / 指定轮次 → 社媒工坊统一上下文解析

/// 面向全部 9 大专项社媒工坊的统一上下文快照（纯值类型，便于单测验证）。
struct SocialStudioContextSnapshot: Sendable {
    let conversation: Conversation?
    let targetTurn: Turn?
    let mode: ConversationMode
    let sourceTitle: String
    let sourceText: String
    let providers: [ProviderConfig]
    let webSearchConfig: WebSearchConfig

    /// 从当前活跃会话或指定 `Turn` 自动抽取提问、多模型回答与主席/综合结论，供 9 大专项工坊共享。
    static func build(
        conversation: Conversation?,
        targetTurn: Turn? = nil,
        overrideTitle: String? = nil,
        overrideText: String? = nil,
        mode: ConversationMode? = nil,
        providers: [ProviderConfig] = [],
        webSearchConfig: WebSearchConfig = .defaultConfig
    ) -> SocialStudioContextSnapshot {
        let resolvedTurn = targetTurn ?? conversation?.turns.last
        let resolvedMode = mode ?? conversation?.mode ?? .council

        let cleanOverrideTitle = overrideTitle?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedTitle: String = {
            if !cleanOverrideTitle.isEmpty { return cleanOverrideTitle }
            if let prompt = resolvedTurn?.prompt.trimmingCharacters(in: .whitespacesAndNewlines), !prompt.isEmpty {
                return String(prompt.prefix(48))
            }
            if let convTitle = conversation?.title.trimmingCharacters(in: .whitespacesAndNewlines), !convTitle.isEmpty {
                return convTitle
            }
            return "多模型深度洞察"
        }()

        let cleanOverrideText = overrideText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let resolvedText: String = {
            if !cleanOverrideText.isEmpty { return cleanOverrideText }
            if let turn = resolvedTurn {
                return composeSourceText(from: turn)
            }
            if let conv = conversation, !conv.turns.isEmpty {
                return ConversationExporter.markdown(for: conv, sanitization: .disabled)
            }
            return "尚未选中具体问答。可直接在这里输入你的观点、素材或任意 Markdown，一键生成跨平台社媒内容。"
        }()

        return SocialStudioContextSnapshot(
            conversation: conversation,
            targetTurn: resolvedTurn,
            mode: resolvedMode,
            sourceTitle: resolvedTitle,
            sourceText: resolvedText,
            providers: providers,
            webSearchConfig: webSearchConfig
        )
    }

    @MainActor
    static func build(
        from viewModel: AppViewModel,
        request: SocialStudioTurnRequest? = nil
    ) -> SocialStudioContextSnapshot {
        let conv = request?.conversation ?? viewModel.selectedConversation
        let matchedTurn: Turn? = {
            if let explicit = request?.targetTurn { return explicit }
            guard let conv else { return nil }
            let snippet = (request?.sourceText ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !snippet.isEmpty {
                let probe = String(snippet.prefix(64))
                if let hit = conv.turns.reversed().first(where: { turn in
                    if let chair = turn.chairSummary, chair.contains(probe) { return true }
                    if let summary = turn.summaryText, summary.contains(probe) { return true }
                    if let synth = turn.synthesizedConclusion?.text, synth.contains(probe) { return true }
                    return turn.responses.values.contains(where: { $0.contains(probe) })
                }) {
                    return hit
                }
            }
            return conv.turns.last
        }()

        return build(
            conversation: conv,
            targetTurn: matchedTurn,
            overrideTitle: request?.sourceTitle,
            overrideText: request?.sourceText,
            mode: request?.mode ?? conv?.mode,
            providers: viewModel.providers,
            webSearchConfig: viewModel.webSearchConfig
        )
    }

    /// 将一轮 `Turn` 的提问、主席综合结论与各模型观点组装为结构化 Markdown。
    static func composeSourceText(from turn: Turn) -> String {
        var sections: [String] = []
        let prompt = turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !prompt.isEmpty {
            sections.append("# \(prompt)")
        }
        if let conclusion = turn.synthesizedConclusion?.text.trimmingCharacters(in: .whitespacesAndNewlines),
           !conclusion.isEmpty {
            sections.append("## 核心综合结论\n\n\(conclusion)")
        } else if let chair = turn.chairSummary?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !chair.isEmpty {
            sections.append("## 主席综合结论\n\n\(chair)")
        } else if let summary = turn.summaryText?.trimmingCharacters(in: .whitespacesAndNewlines),
                  !summary.isEmpty {
            sections.append("## 汇总结论\n\n\(summary)")
        }

        let orderedConfigs = turn.orderedPanelConfigs
        if !orderedConfigs.isEmpty {
            var modelBlocks: [String] = []
            for cfg in orderedConfigs {
                let body = (turn.responses[cfg.id.uuidString] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                guard !body.isEmpty else { continue }
                modelBlocks.append("### \(cfg.displayName)\n\n\(body)")
            }
            if !modelBlocks.isEmpty {
                sections.append(modelBlocks.joined(separator: "\n\n"))
            }
        } else {
            let fallbackResponses = turn.responses.values
                .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty }
            if !fallbackResponses.isEmpty {
                sections.append(fallbackResponses.joined(separator: "\n\n---\n\n"))
            }
        }
        return sections.joined(separator: "\n\n")
    }

    /// 为海报 / 盲测网页构造兜底对话，确保空会话下也能预览和编辑。
    func syntheticTurnForPosterOrBattle() -> Turn {
        if let targetTurn { return targetTurn }
        let fallbackProvider = ProviderConfig(
            displayName: "Kown AI",
            kind: .openAICompatible,
            baseURL: "",
            model: "gpt-4o"
        )
        return Turn(
            prompt: sourceTitle,
            systemPrompt: "",
            responses: [fallbackProvider.id.uuidString: sourceText],
            chairSummary: sourceText,
            providerSnapshot: [fallbackProvider.id.uuidString: fallbackProvider],
            panelOrder: [fallbackProvider.id.uuidString]
        )
    }

    func syntheticConversationForBattle() -> Conversation {
        if let conversation, !conversation.turns.isEmpty {
            return conversation
        }
        let turn = syntheticTurnForPosterOrBattle()
        return Conversation(
            title: sourceTitle,
            mode: mode,
            turns: [turn]
        )
    }
}

// MARK: - 单一枚举驱动的 9 大社媒工坊路由项

/// 严守单一 `.sheet(item:)` 浅栈铁律：9 大专项工坊统一收敛到这一个 `Identifiable` 路由项。
struct SocialStudioWorkshopSheetItem: Identifiable, Sendable {
    let id = UUID()
    let slot: SocialWorkshopSlot
    let payload: SocialWorkshopLaunchPayload?

    init(slot: SocialWorkshopSlot, payload: SocialWorkshopLaunchPayload? = nil) {
        self.slot = slot
        self.payload = payload
    }
}

// MARK: - SocialStudioRouterSheet：打通 SocialMediaHubView 与全部 9 大工坊

/// 社媒创作总控台路由外壳：
/// - 承接当前活跃会话 / 指定 `Turn` 的上下文并注入 `SocialMediaHubView` 与全部 9 大专项社媒工坊；
/// - 严守 iOS 1MB 主线程栈红线：仅挂载 **1 个** `.sheet(item: $activeWorkshop)`，各层均以 `.kownEraseToAnyView()` 截断泛型树。
struct SocialStudioRouterSheet: View {
    @Bindable var viewModel: AppViewModel
    let request: SocialStudioTurnRequest?
    var store: SocialPublishDraftStore = .shared
    var embedded: Bool = false
    var onDismissParent: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var activeWorkshop: SocialStudioWorkshopSheetItem?
    @State private var didApplyInitialWorkshop = false

    private var context: SocialStudioContextSnapshot {
        SocialStudioContextSnapshot.build(from: viewModel, request: request)
    }

    var body: some View {
        let ctx = context
        return hubContent(ctx: ctx)
            .kownEraseToAnyView()
            .onAppear {
                if !didApplyInitialWorkshop, let initial = request?.initialWorkshop {
                    didApplyInitialWorkshop = true
                    activeWorkshop = SocialStudioWorkshopSheetItem(slot: initial)
                }
            }
            .sheet(item: $activeWorkshop) { item in
                SocialStudioWorkshopContainer(
                    slot: item.slot,
                    context: resolvedContext(for: item, base: ctx),
                    onLaunchInCouncil: { prompt in
                        launchTopicInCouncil(prompt)
                    },
                    onDismiss: {
                        activeWorkshop = nil
                    }
                )
                #if os(macOS)
                .frame(
                    minWidth: SocialStudioSheetChromeSpec.macWorkshopMinSize.width,
                    idealWidth: SocialStudioSheetChromeSpec.macWorkshopIdealSize.width,
                    minHeight: SocialStudioSheetChromeSpec.macWorkshopMinSize.height,
                    idealHeight: SocialStudioSheetChromeSpec.macWorkshopIdealSize.height
                )
                #else
                .presentationDetents([.large])
                .presentationSizing(.page)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationContentInteraction(.scrolls)
                #endif
                .kownEraseToAnyView()
            }
            #if os(macOS)
            .onExitCommand {
                if !embedded { dismiss() }
            }
            #endif
            .kownEraseToAnyView()
    }

    private func hubContent(ctx: SocialStudioContextSnapshot) -> AnyView {
        let handlers = SocialWorkshopLaunchHandlers(
            onOpenWorkshop: { payload in
                activeWorkshop = SocialStudioWorkshopSheetItem(slot: payload.slot, payload: payload)
            }
        )
        let hub = SocialMediaHubView(
            store: store,
            sourceTitle: ctx.sourceTitle,
            sourceText: ctx.sourceText,
            sourceConversationID: ctx.conversation?.id,
            workshopHandlers: handlers,
            onClose: embedded ? nil : { dismiss() }
        )
        #if os(macOS)
        if !embedded {
            return hub
                .frame(
                    minWidth: SocialStudioSheetChromeSpec.macHubMinSize.width,
                    idealWidth: SocialStudioSheetChromeSpec.macHubIdealSize.width,
                    minHeight: SocialStudioSheetChromeSpec.macHubMinSize.height,
                    idealHeight: SocialStudioSheetChromeSpec.macHubIdealSize.height
                )
                .kownEraseToAnyView()
        }
        #endif
        return hub.kownEraseToAnyView()
    }

    private func resolvedContext(
        for item: SocialStudioWorkshopSheetItem,
        base: SocialStudioContextSnapshot
    ) -> SocialStudioContextSnapshot {
        guard let payload = item.payload else { return base }
        let draftTitle = payload.draft?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let draftBody = payload.draft?.body.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let title = !draftTitle.isEmpty ? draftTitle : payload.sourceTitle
        let text = !draftBody.isEmpty ? draftBody : payload.sourceText
        return SocialStudioContextSnapshot(
            conversation: base.conversation,
            targetTurn: base.targetTurn,
            mode: base.mode,
            sourceTitle: title.isEmpty ? base.sourceTitle : title,
            sourceText: text.isEmpty ? base.sourceText : text,
            providers: base.providers,
            webSearchConfig: base.webSearchConfig
        )
    }

    /// 热点雷达「送入多模型议会深聊」贯通：切到 `.council` 模式、预填话题并关闭工坊。
    private func launchTopicInCouncil(_ topicPrompt: String) {
        let cleaned = topicPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return }
        activeWorkshop = nil
        viewModel.newConversation(mode: .council)
        viewModel.prompt = cleaned
        if viewModel.providers.contains(where: \.enabled) {
            viewModel.send()
        }
        if let onDismissParent {
            onDismissParent()
        } else if !embedded {
            dismiss()
        }
    }
}

// MARK: - 9 大专项工坊统一切换器（每分支独立 AnyView 擦除）

/// 按 `SocialWorkshopSlot` 路由渲染对应专项社媒工坊，严格用 `.kownEraseToAnyView()` 截断泛型分支。
struct SocialStudioWorkshopContainer: View {
    let slot: SocialWorkshopSlot
    let context: SocialStudioContextSnapshot
    var onLaunchInCouncil: ((String) -> Void)? = nil
    var onDismiss: (() -> Void)? = nil

    var body: some View {
        switch slot {
        case .xhsCarousel:
            carouselView.kownEraseToAnyView()
        case .xThreadWeibo:
            threadComposerView.kownEraseToAnyView()
        case .wechatMoments:
            wechatStudioView.kownEraseToAnyView()
        case .videoTeleprompter:
            videoTeleprompterView.kownEraseToAnyView()
        case .glanceViralSkins:
            glancePosterView.kownEraseToAnyView()
        case .hotTopicRadar:
            hotTopicRadarView.kownEraseToAnyView()
        case .voiceCloneRewriter:
            voiceMatrixView.kownEraseToAnyView()
        case .podcastAudiogram:
            audiogramView.kownEraseToAnyView()
        case .battleLandingOG:
            battleLandingView.kownEraseToAnyView()
        }
    }

    private var firstPolishCredentials: (config: ProviderConfig?, apiKey: String) {
        for cfg in context.providers where cfg.enabled {
            if !cfg.kind.needsAPIKey {
                return (cfg, "")
            }
            if let key = try? KeychainStore.load(id: cfg.id), !key.isEmpty {
                return (cfg, key)
            }
        }
        return (nil, "")
    }

    private var carouselView: some View {
        let request: SocialCarouselStudioRequest
        if let conv = context.conversation, !conv.turns.isEmpty {
            request = SocialCarouselStudioRequest(
                conversationTitle: context.sourceTitle,
                mode: context.mode,
                turns: conv.turns,
                initialTurnID: context.targetTurn?.id,
                availableProviders: context.providers
            )
        } else if let turn = context.targetTurn {
            request = SocialCarouselStudioRequest(
                conversationTitle: context.sourceTitle,
                mode: context.mode,
                turns: [turn],
                initialTurnID: turn.id,
                availableProviders: context.providers
            )
        } else {
            request = SocialCarouselStudioRequest(
                title: context.sourceTitle,
                rawText: context.sourceText,
                mode: context.mode,
                availableProviders: context.providers
            )
        }
        return SocialCarouselStudioView(request: request)
    }

    private var threadComposerView: some View {
        let creds = firstPolishCredentials
        if let turn = context.targetTurn, turn.responses.values.filter({ !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }).count >= 2 {
            return SocialThreadComposerView(
                turn: turn,
                platform: .x,
                polishConfig: creds.config,
                polishAPIKey: creds.apiKey
            )
        }
        return SocialThreadComposerView(
            sourceText: context.sourceText,
            title: context.sourceTitle,
            platform: .x,
            polishConfig: creds.config,
            polishAPIKey: creds.apiKey
        )
    }

    private var wechatStudioView: some View {
        if let turn = context.targetTurn {
            return WeChatPublishingStudioView(
                turn: turn,
                mode: context.mode,
                articleTitle: context.sourceTitle
            )
        }
        return WeChatPublishingStudioView(
            initialMarkdown: context.sourceText,
            articleTitle: context.sourceTitle
        )
    }

    private var videoTeleprompterView: some View {
        if let turn = context.targetTurn {
            return ShortVideoTeleprompterView(
                turn: turn,
                mode: context.mode,
                onClose: onDismiss
            )
        }
        let source = ShortVideoSourceInput(
            topic: context.sourceTitle,
            singleAnswer: context.sourceText,
            finalConclusion: context.sourceText
        )
        let project = ShortVideoScriptService.generateInstant(from: source)
        return ShortVideoTeleprompterView(
            project: project,
            sourceInput: source,
            onClose: onDismiss
        )
    }

    private var glancePosterView: some View {
        let turns: [Turn]
        let initialID: UUID
        if let conv = context.conversation, !conv.turns.isEmpty {
            turns = conv.turns
            initialID = context.targetTurn?.id ?? conv.turns.last!.id
        } else {
            let synthetic = context.syntheticTurnForPosterOrBattle()
            turns = [synthetic]
            initialID = synthetic.id
        }
        return GlancePosterShareSheetView(
            request: PosterGlanceShareRequest(
                conversationTitle: context.sourceTitle,
                mode: context.mode,
                turns: turns,
                initialTurnID: initialID
            )
        )
    }

    private var hotTopicRadarView: some View {
        SocialHotTopicRadarView(
            providers: context.providers,
            webSearchConfig: context.webSearchConfig,
            onLaunchInCouncil: onLaunchInCouncil,
            onClose: onDismiss
        )
    }

    private var voiceMatrixView: some View {
        CreatorVoiceMatrixView(
            currentConversation: context.conversation,
            availableProviders: context.providers,
            initialSourceText: context.sourceText,
            onClose: onDismiss
        )
    }

    private var audiogramView: some View {
        if let turn = context.targetTurn {
            return SocialQuoteAndAudiogramView(
                turn: turn,
                mode: context.mode,
                conversationTitle: context.sourceTitle
            )
        }
        if let conv = context.conversation, !conv.turns.isEmpty {
            return SocialQuoteAndAudiogramView(conversation: conv)
        }
        return SocialQuoteAndAudiogramView(
            text: context.sourceText,
            contextTitle: context.sourceTitle
        )
    }

    private var battleLandingView: some View {
        SocialBattleLandingExportSheet(
            conversation: context.syntheticConversationForBattle(),
            onClose: onDismiss
        )
    }
}

// MARK: - 4 模型盲测互动落地页 2.0 导出工坊弹窗

/// 第 9 路「4 模型盲测互动落地页 2.0 & OG 社媒分享卡」工坊视图。
struct SocialBattleLandingExportSheet: View {
    let conversation: Conversation
    var onClose: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var startInBlindMode = true
    @State private var sanitizeEnabled = ExportSanitizer.isDefaultEnabled
    @State private var showGlanceSummary = true
    @State private var autoRevealOnVote = true
    @State private var enableScorecard = true
    @State private var customPageURL = "https://kown.ai/battle"
    @State private var statusBanner: String?
    @State private var statusIsError = false

    private let accent = SocialWorkshopSlot.battleLandingOG.tint

    private var exportOptions: InteractiveBattleExportOptions {
        InteractiveBattleExportOptions(
            startInBlindMode: startInBlindMode,
            sanitization: sanitizeEnabled ? ExportSanitizer.defaultOptions : .disabled,
            includeScores: true,
            includeBracket: true,
            showGlanceSummary: showGlanceSummary,
            autoRevealOnVote: autoRevealOnVote,
            enableScorecardGenerator: enableScorecard
        )
    }

    private var previewResult: InteractiveBattleExportResult {
        InteractiveBattleHTMLExporter.export(conversation: conversation, options: exportOptions)
    }

    private var shareMetadata: SocialShareMetadata {
        SocialShareMetadata.derive(from: conversation, isBattle: true)
    }

    var body: some View {
        let result = previewResult
        let meta = shareMetadata
        let content = VStack(spacing: 0) {
            headerBar(result: result)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ogPreviewCard(meta: meta, result: result)
                    optionsCard
                    actionsCard(result: result)
                    promoCopySection(meta: meta, modelCount: max(2, result.modelCount))
                }
                .padding(16)
            }
            .kownSocialScrollKeyboardDismiss()
        }
        .background(Color.platformWindowBackground)
        .kownEraseToAnyView()

        #if os(macOS)
        return content
            .frame(
                minWidth: SocialStudioSheetChromeSpec.macWorkshopMinSize.width,
                idealWidth: 900,
                minHeight: SocialStudioSheetChromeSpec.macWorkshopMinSize.height,
                idealHeight: 720
            )
            .kownEraseToAnyView()
        #else
        return content
        #endif
    }

    private func headerBar(result: InteractiveBattleExportResult) -> AnyView {
        HStack(spacing: 10) {
            Image(systemName: SocialWorkshopSlot.battleLandingOG.symbol)
                .font(.headline.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 34, height: 34)
                .background(accent, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("4 模型盲测互动落地页 2.0")
                    .font(.headline.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                Text("\(result.modelCount) 家模型 · \(result.turnCount) 轮对话 · 内置战绩卡与 OG 预览")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            Button {
                if let onClose { onClose() } else { dismiss() }
            } label: {
                Text("完成")
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 6)
                    .frame(minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
            }
            .buttonStyle(.borderedProminent)
            .tint(accent)
            .fixedSize()
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("完成并关闭盲测落地页工坊")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color.platformControlBackground.opacity(0.45))
        .kownEraseToAnyView()
    }

    private func ogPreviewCard(
        meta: SocialShareMetadata,
        result: InteractiveBattleExportResult
    ) -> AnyView {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("OpenGraph / Twitter 社媒卡片预览", systemImage: "safari.fill")
                    .font(.subheadline.weight(.bold))
                Spacer()
                Text("CSP 离线安全")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.green.opacity(0.12), in: Capsule())
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(meta.title)
                    .font(.callout.weight(.bold))
                    .lineLimit(2)
                Text(meta.description)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                Text("\(meta.siteName) · \(result.sanitizationReport.summaryText)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.platformControlBackground.opacity(0.72), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .kownEraseToAnyView()
    }

    private var optionsCard: AnyView {
        VStack(alignment: .leading, spacing: 10) {
            Label("互动盲测与安全配置", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.bold))
            Toggle("默认盲测猜模型（模型 A/B/C/D 匿名投票）", isOn: $startInBlindMode)
            Toggle("访客投票后自动翻转揭晓 + 礼花动效", isOn: $autoRevealOnVote)
            Toggle("顶部嵌入匿名「一眼看结论」摘要条", isOn: $showGlanceSummary)
            Toggle("内置纯前端 Canvas「我的评审战绩卡」下载", isOn: $enableScorecard)
            Toggle("SafeShare 自动脱敏隐私与 API Key", isOn: $sanitizeEnabled)
        }
        .font(.callout)
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .kownEraseToAnyView()
    }

    private func actionsCard(result: InteractiveBattleExportResult) -> AnyView {
        let copyBtn = Button {
            Platform.copyText(result.html)
            statusIsError = false
            statusBanner = "已复制完整单文件互动盲测 HTML（\(result.html.utf8.count / 1024) KB）"
        } label: {
            Label("一键复制单文件 HTML", systemImage: "doc.on.doc")
                .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
        }
        .buttonStyle(.borderedProminent)
        .tint(accent)
        .kownEraseToAnyView()

        let saveBtn = Button {
            saveHTMLToDisk(result.html)
        } label: {
            Label("保存 .html 落地页", systemImage: "square.and.arrow.down")
                .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
        }
        .buttonStyle(.bordered)
        .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    copyBtn
                    saveBtn
                }
                VStack(alignment: .leading, spacing: 8) {
                    copyBtn
                    saveBtn
                }
            }

            if let statusBanner {
                Label(
                    statusBanner,
                    systemImage: statusIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundStyle(statusIsError ? .orange : .green)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .kownEraseToAnyView()
    }

    private func promoCopySection(meta: SocialShareMetadata, modelCount: Int) -> AnyView {
        let copies = GitHubPagesPublisher.generateAllSocialPromoCopies(
            title: meta.title,
            pageURL: customPageURL,
            modelCount: modelCount,
            highlight: meta.description,
            isBlindBattle: startInBlindMode
        )
        return VStack(alignment: .leading, spacing: 10) {
            Label("配套 5 平台引流短文案", systemImage: "megaphone.fill")
                .font(.subheadline.weight(.bold))
            TextField("发布后的公开链接（选填）", text: $customPageURL)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
            ForEach(copies, id: \.platform) { copy in
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(copy.platform.displayName)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(accent)
                        Text(copy.body)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(3)
                    }
                    Spacer(minLength: 6)
                    Button("复制") {
                        Platform.copyText(copy.body)
                        statusIsError = false
                        statusBanner = "已复制「\(copy.platform.displayName)」推广短文案"
                    }
                    .font(.caption2.weight(.semibold))
                    .buttonStyle(.bordered)
                }
                .padding(10)
                .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .kownEraseToAnyView()
    }

    private func saveHTMLToDisk(_ html: String) {
        let safeTitle = GitHubPagesPublisher.normalizedSlug(conversation.title, fallbackSeed: "battle")
        let fileName = "kown-battle-\(safeTitle).html"
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try html.data(using: .utf8)?.write(to: url, options: .atomic)
                statusIsError = false
                statusBanner = "已保存至 \(url.lastPathComponent)"
            } catch {
                statusIsError = true
                statusBanner = "保存失败：\(error.localizedDescription)"
            }
        }
        #else
        let dir = Platform.userDocumentsDir.appendingPathComponent("KownSocialExports", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(fileName)
        do {
            try html.data(using: .utf8)?.write(to: url, options: .atomic)
            statusIsError = false
            statusBanner = "已保存至文档目录：\(fileName)"
        } catch {
            statusIsError = true
            statusBanner = "保存失败：\(error.localizedDescription)"
        }
        #endif
    }
}
