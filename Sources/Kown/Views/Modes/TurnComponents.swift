import SwiftUI

/// 回答卡片底部操作栏在 Duo 双列窄卡（~280–360pt）、外屏紧凑单列与桌面宽屏下的自适应排版与触控策略。
enum AnswerFooterLayout {
    enum Density: Equatable, Sendable {
        /// 桌面端宽卡或跨栏全宽综合卡（Chair / Judge）。
        case regular
        /// Duo 7.6" 内屏双列并排下的单卡（~270–360pt 列宽）。
        case dualColumnNarrow
        /// Duo 5.4" 外屏单列或分栏收窄后的单列。
        case compactOuter
    }

    /// 双列并排单卡进入窄卡底部排版的列宽阈值。
    nonisolated static let narrowPanelMaxWidth: CGFloat = 365
    /// 单列外屏紧凑排版的聊天列宽阈值。
    nonisolated static let outerCompactMaxWidth: CGFloat = 480
    /// iOS 触控最小尺寸下限（符合 Apple HIG ≥44pt 舒适触控区）。
    nonisolated static let comfortableTouchMinimum: CGFloat = 44

    /// 根据网格单列宽、聊天列宽与紧凑环境解析底部操作栏密度档位。
    nonisolated static func density(
        panelColumnWidth: CGFloat,
        chatColumnWidth: CGFloat,
        isCompactEnvironment: Bool
    ) -> Density {
        if panelColumnWidth > 0 && panelColumnWidth < narrowPanelMaxWidth {
            return .dualColumnNarrow
        }
        if isCompactEnvironment || (chatColumnWidth > 0 && chatColumnWidth < outerCompactMaxWidth) {
            return .compactOuter
        }
        return .regular
    }

    nonisolated static func horizontalSpacing(for density: Density) -> CGFloat {
        switch density {
        case .dualColumnNarrow: return 6
        case .compactOuter:     return 7
        case .regular:          return 8
        }
    }

    nonisolated static func verticalSpacing(for density: Density) -> CGFloat {
        switch density {
        case .dualColumnNarrow: return 6
        case .compactOuter:     return 6
        case .regular:          return 7
        }
    }

    nonisolated static func chipHorizontalPadding(for density: Density) -> CGFloat {
        switch density {
        case .dualColumnNarrow: return 7
        case .compactOuter:     return 8
        case .regular:          return 9
        }
    }

    /// iOS 下确保每个胶囊按钮的最小宽高均 ≥44pt；macOS 保持紧凑鼠标尺寸（nil）。
    nonisolated static func chipMinimumWidth(
        for density: Density,
        touchHeight: CGFloat? = TapTarget.chipHeight
    ) -> CGFloat? {
        _ = density
        guard let touchHeight else { return nil }
        return max(comfortableTouchMinimum, touchHeight)
    }

    /// Duo 双列窄卡下把「引用来源 SourcesChip / 指标」与「操作按钮行」分成上下两层，避免中段折行凌乱。
    nonisolated static func separatesSourcesRow(for density: Density) -> Bool {
        density == .dualColumnNarrow
    }

    /// 窄双列面板把「换模型」缩短为 2 字「重答」，与朗读/收藏/图片/复制/引用/保存/交付等宽，一行稳定排满 4 颗。
    nonisolated static func regenerateTitle(for density: Density) -> String {
        density == .dualColumnNarrow ? "重答" : "换模型"
    }

    /// 窄双列面板把 0.39.0 新增的「转社媒」缩短为 2 字「社媒」，避免双列窄卡底部 9 颗胶囊多出一行孤儿按钮。
    nonisolated static func socialButtonTitle(for density: Density) -> String {
        density == .dualColumnNarrow ? "社媒" : "转社媒"
    }

    /// 双列窄卡把低频动作收进「更多」菜单的单卡列宽阈值。
    nonisolated static let overflowMenuPanelMaxWidth: CGFloat = 360

    /// Duo 双列窄卡（`dualColumnNarrow` 或列宽 < 360pt）时，底栏一级只保留复制 / 收藏 / 重答，
    /// 其余动作收进一颗 ≥44pt 的 `ellipsis.circle`「更多」菜单，把 3 行底栏压回 1 行。
    nonisolated static func usesOverflowMenu(density: Density, panelColumnWidth: CGFloat) -> Bool {
        if density == .dualColumnNarrow { return true }
        return panelColumnWidth > 0 && panelColumnWidth < overflowMenuPanelMaxWidth
    }

    /// 一级常驻动作。
    nonisolated static func primaryActions(usesOverflowMenu: Bool) -> [AnswerFooterAction] {
        usesOverflowMenu ? [.copy, .favorite, .regenerate] : AnswerFooterAction.allCases
    }

    /// 收进「更多」菜单的二级动作（非窄卡为空）。
    nonisolated static func overflowActions(usesOverflowMenu: Bool) -> [AnswerFooterAction] {
        usesOverflowMenu ? [.social, .image, .safeShare, .deliverable, .speech, .podcast, .quote, .save] : []
    }
}

/// 回答卡底栏动作枚举（用于窄卡一级/二级收纳策略与单测）。
enum AnswerFooterAction: String, CaseIterable, Sendable {
    case copy
    case favorite
    case regenerate
    case social
    case image
    case safeShare
    case deliverable
    case speech
    case podcast
    case quote
    case save
}

/// 长回答折叠的统一策略：直播列（ResponseColumnView）与落盘历史卡（HistoricalResponseCard）共用同一阈值与折叠高度，
/// 消除流式刚结束落盘瞬间从「1400 字折叠态」突然弹开、再按另一阈值重新折叠的跳动。
enum LongAnswerFoldPolicy {
    /// 超过该字符数（`String.count`）的已完成回答默认折叠。
    nonisolated static let collapseThreshold = 3_200
    /// 折叠态正文最大可视高度。
    nonisolated static let collapsedMaxHeight: CGFloat = 360

    nonisolated static func isLong(charCount: Int) -> Bool {
        charCount > collapseThreshold
    }
}

/// 底部操作胶囊按钮的轻量弹簧微交互反馈（触控按压缩放 + 透明度响应）。
struct FooterChipButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.80 : 1.0)
            .animation(.spring(response: 0.22, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

/// 回答底部操作胶囊统一外观：支持激活态高亮、图标替换过渡、≥44pt 触控区与双列窄卡密度适配。
struct FooterActionChip: View {
    let title: String
    let systemImage: String
    let tint: Color
    var isActive: Bool = false
    var density: AnswerFooterLayout.Density = .regular
    var compactIconOnly: Bool = false

    private var foreground: Color {
        if compactIconOnly && tint == Color.secondary {
            return Color.primary.opacity(0.76)
        }
        return tint
    }

    private var minWidth: CGFloat? {
        if let touchMin = AnswerFooterLayout.chipMinimumWidth(for: density) {
            return touchMin
        }
        return compactIconOnly ? 32 : nil
    }

    private var minHeight: CGFloat? {
        TapTarget.chipHeight ?? (compactIconOnly ? 32 : nil)
    }

    var body: some View {
        let base = Label {
            Text(title)
        } icon: {
            Image(systemName: systemImage)
                .contentTransition(.symbolEffect(.replace))
        }
        .font(.caption2.weight(isActive ? .bold : .semibold))
        .lineLimit(1)
        .foregroundStyle(foreground)

        Group {
            if compactIconOnly {
                base.labelStyle(.iconOnly)
            } else {
                base.labelStyle(.titleAndIcon)
            }
        }
        .padding(.horizontal, compactIconOnly ? 8 : AnswerFooterLayout.chipHorizontalPadding(for: density))
        .padding(.vertical, compactIconOnly ? 6 : 5)
        .frame(minWidth: minWidth, minHeight: minHeight)
        .background(
            tint.opacity(isActive ? 0.16 : (compactIconOnly ? 0.14 : 0.10)),
            in: Capsule()
        )
        .overlay {
            Capsule()
                .strokeBorder(tint.opacity(isActive ? 0.36 : 0.14), lineWidth: isActive ? 1.1 : 0.75)
        }
        .contentShape(Capsule())
        .fixedSize()
        .accessibilityLabel(title)
    }
}

/// 独立叶子朗读按钮：将 `SpeechService.shared` 的观察范围收束到单颗胶囊按钮，
/// 避免点一次朗读触发整屏多列历史回答卡片全量重绘。
private struct FooterSpeechLeafButton: View {
    let text: String
    let activeTint: Color
    var density: AnswerFooterLayout.Density = .regular
    var compactIconOnly: Bool = false

    @ObservedObject private var speech = SpeechService.shared

    var body: some View {
        let reading = speech.speakingText == text
        Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.78)) {
                speech.toggle(text)
            }
        } label: {
            FooterActionChip(
                title: reading ? "停止" : "朗读",
                systemImage: reading ? "stop.fill" : "speaker.wave.2",
                tint: reading ? activeTint : .secondary,
                isActive: reading,
                density: density,
                compactIconOnly: compactIconOnly
            )
        }
        .buttonStyle(FooterChipButtonStyle())
    }
}

/// 独立叶子收藏按钮：将 `FavoritesStore.shared` 的观察范围收束到单颗胶囊按钮，
/// 避免在 Duo 双列同屏点一次收藏引发整屏所有历史卡片重绘。
private struct FooterFavoriteLeafButton: View {
    let text: String
    let providerName: String
    let model: String
    var density: AnswerFooterLayout.Density = .regular
    var compactIconOnly: Bool = false
    var onToggled: ((Bool) -> Void)? = nil

    @ObservedObject private var favorites = FavoritesStore.shared
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let faved = favorites.contains(text)
        let activeStarTint = KownSemanticContrast.amberForeground(for: colorScheme)
        Button {
            let adding = !faved
            withAnimation(.spring(response: 0.24, dampingFraction: 0.72)) {
                favorites.toggle(text: text, providerName: providerName, model: model)
            }
            onToggled?(adding)
        } label: {
            FooterActionChip(
                title: faved ? "已收藏" : "收藏",
                systemImage: faved ? "star.fill" : "star",
                tint: faved ? activeStarTint : .secondary,
                isActive: faved,
                density: density,
                compactIconOnly: compactIconOnly
            )
        }
        .buttonStyle(FooterChipButtonStyle())
    }
}

/// SourcesChip 的底部槽位包装：在 iOS 上补足 ≥44pt 舒适触控热区并与相邻操作胶囊垂直居中对齐。
struct FooterSourcesChipSlot: View {
    let sources: [SourceRef]
    var density: AnswerFooterLayout.Density = .regular

    var body: some View {
        if !sources.isEmpty {
            SourcesChip(sources: sources)
                .frame(
                    minWidth: AnswerFooterLayout.chipMinimumWidth(for: density),
                    minHeight: TapTarget.chipHeight
                )
                .contentShape(Capsule())
                .fixedSize()
        }
    }
}

/// 回答卡片隐式偏好信号采集与 SafeShare 快捷辅助。
/// 当用户在日常聊天中点击「复制」「收藏」「保存交付物」或「换模型重答」时，
/// 自动向 `PreferenceProfileStore` 沉淀对应正向/负向隐式信号，驱动跨厂商自学习路由持续进化。
enum AnswerImplicitFeedback {
    /// 当调用方未显式传入 `ProviderKind`（例如 `AnswerFooterBar` 旧签名）时，根据模型名与厂商显示名启发式推断。
    static func inferProviderKind(
        explicit: ProviderKind?,
        providerName: String,
        model: String
    ) -> ProviderKind {
        if let explicit { return explicit }
        let m = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let p = providerName.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if m.contains("claude") || p.contains("anthropic") || p.contains("claude") {
            return .anthropic
        }
        if m.contains("gemini") || m.contains("imagen") || p.contains("gemini") || p.contains("google") {
            return .gemini
        }
        if m.contains("apple-on-device") || p.contains("apple") || p.contains("端侧") {
            return .appleFM
        }
        if m.contains("cli") && p.contains("cli") {
            return .cliCommand
        }
        return .openAICompatible
    }

    /// 按提示词 / 交付标题 / 回答前段文本归类任务维度，用于分场景沉淀偏好。
    static func classifyCategory(
        prompt: String? = nil,
        deliverableTitle: String? = nil,
        answerText: String
    ) -> TaskCategory {
        if let prompt {
            let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return TaskCategory.classify(trimmed) }
        }
        if let deliverableTitle {
            let trimmed = deliverableTitle.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty { return TaskCategory.classify(trimmed) }
        }
        return TaskCategory.classify(String(answerText.prefix(600)))
    }

    /// 记录一次回答交互隐式偏好信号至指定 `PreferenceProfileStore`（默认 `.shared`）。
    @MainActor
    @discardableResult
    static func record(
        signal: ImplicitFeedbackSignal,
        providerKind: ProviderKind? = nil,
        providerName: String,
        model: String,
        prompt: String? = nil,
        deliverableTitle: String? = nil,
        answerText: String,
        store: PreferenceProfileStore = .shared,
        at date: Date = Date()
    ) -> (modelKey: String, category: TaskCategory)? {
        let trimmedModel = model.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedModel = trimmedModel.isEmpty
            ? providerName.trimmingCharacters(in: .whitespacesAndNewlines)
            : trimmedModel
        guard !resolvedModel.isEmpty else { return nil }

        let kind = inferProviderKind(explicit: providerKind, providerName: providerName, model: resolvedModel)
        let category = classifyCategory(prompt: prompt, deliverableTitle: deliverableTitle, answerText: answerText)
        let key = PreferenceProfileStore.key(providerKind: kind, model: resolvedModel)
        store.recordImplicitSignal(signal, modelKey: key, category: category, at: date)
        return (key, category)
    }

    /// SafeShare 快捷脱敏文本（供答卡一键安全分享/脱敏复制复用）。
    static func safeShareCopyText(
        _ text: String,
        options: ExportSanitizationOptions = .safeDefault
    ) -> ExportSanitizationResult {
        ExportSanitizer.sanitize(text, options: options)
    }
}

/// 回答操作栏:Sources 小药丸 + 朗读 / 图片(复制) / 复制 / 收藏 / 保存 / 交付。独立 View 自带 @State,
/// 供没有自带 footer 的卡片(如 Direct 气泡)复用。
struct AnswerFooterBar: View {
    let text: String
    let providerName: String
    let model: String
    var providerKind: ProviderKind? = nil
    var promptContext: String? = nil
    var deliverableTitle: String? = nil
    var deliverableSourceKind: DeliverableSourceKind = .answer
    var sources: [SourceRef] = []
    var tint: Color = .secondary
    /// 「换模型重答」候选(空 = 不显示该入口)。
    var regenerateProviders: [ProviderConfig] = []
    /// 选了某个 provider 换答(传入新 provider id)。
    var onRegenerate: ((UUID) -> Void)? = nil
    /// 隐式偏好写入目标（默认全局 `.shared`，单测可注入隔离内存实例）。
    var preferenceStore: PreferenceProfileStore = .shared
    /// 可选自定义「转社媒」回调；未提供时自动走顶层 `@Environment(\.openSocialStudio)`。
    var onOpenSocialStudio: (() -> Void)? = nil

    @State private var copied = false
    @State private var imageCopied = false
    @State private var showDeliverableStudio = false
    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.panelColumnWidth) private var panelColumnWidth
    @Environment(\.openSocialStudio) private var openSocialStudio
    @Environment(\.colorScheme) private var colorScheme

    private var isCompactEnvironment: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(
            horizontal: hSizeClass,
            columnWidth: chatColumnWidth
        )
        #else
        return false
        #endif
    }

    private var density: AnswerFooterLayout.Density {
        AnswerFooterLayout.density(
            panelColumnWidth: panelColumnWidth,
            chatColumnWidth: chatColumnWidth,
            isCompactEnvironment: isCompactEnvironment
        )
    }

    var body: some View {
        let hSpacing = AnswerFooterLayout.horizontalSpacing(for: density)
        let vSpacing = AnswerFooterLayout.verticalSpacing(for: density)
        Group {
            if AnswerFooterLayout.usesOverflowMenu(density: density, panelColumnWidth: panelColumnWidth) {
                VStack(alignment: .leading, spacing: vSpacing) {
                    if !sources.isEmpty {
                        HStack(spacing: hSpacing) {
                            FooterSourcesChipSlot(sources: sources, density: density)
                            Spacer(minLength: 0)
                        }
                    }
                    HStack(spacing: hSpacing) {
                        narrowFooterActions
                        Spacer(minLength: 0)
                    }
                }
            } else if AnswerFooterLayout.separatesSourcesRow(for: density) {
                VStack(alignment: .leading, spacing: vSpacing) {
                    if !sources.isEmpty {
                        HStack(spacing: hSpacing) {
                            FooterSourcesChipSlot(sources: sources, density: density)
                            Spacer(minLength: 0)
                        }
                    }
                    WrappingHStack(horizontalSpacing: hSpacing, verticalSpacing: vSpacing) {
                        footerActions
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: hSpacing) {
                        if !sources.isEmpty { FooterSourcesChipSlot(sources: sources, density: density) }
                        Spacer(minLength: 6)
                        footerActions
                    }
                    WrappingHStack(horizontalSpacing: hSpacing, verticalSpacing: vSpacing) {
                        if !sources.isEmpty { FooterSourcesChipSlot(sources: sources, density: density) }
                        footerActions
                    }
                }
            }
        }
        .sheet(isPresented: $showDeliverableStudio) {
            DeliverableStudioView(
                request: DeliverableRequest(
                    title: deliverableTitle ?? "\(providerName) 回答",
                    sourceKind: deliverableSourceKind,
                    targetKind: deliverableSourceKind == .research ? .webpage : .markdown,
                    sourceText: text
                ),
                showsCloseButton: true
            )
        }
    }

    /// 供按钮动作与单测共用的隐式偏好上报入口：复制回答（正向）。
    @MainActor
    @discardableResult
    func recordCopySignal(at date: Date = Date()) -> (modelKey: String, category: TaskCategory)? {
        AnswerImplicitFeedback.record(
            signal: .copyAnswer,
            providerKind: providerKind,
            providerName: providerName,
            model: model,
            prompt: promptContext,
            deliverableTitle: deliverableTitle,
            answerText: text,
            store: preferenceStore,
            at: date
        )
    }

    /// 供按钮动作与单测共用的隐式偏好上报入口：收藏回答（仅新增收藏时记录正向，取消收藏不计）。
    @MainActor
    @discardableResult
    func recordFavoriteSignal(addingToFavorites: Bool, at date: Date = Date()) -> (modelKey: String, category: TaskCategory)? {
        guard addingToFavorites else { return nil }
        return AnswerImplicitFeedback.record(
            signal: .favoriteAnswer,
            providerKind: providerKind,
            providerName: providerName,
            model: model,
            prompt: promptContext,
            deliverableTitle: deliverableTitle,
            answerText: text,
            store: preferenceStore,
            at: date
        )
    }

    /// 供按钮动作与单测共用的隐式偏好上报入口：保存交付物（强正向）。
    @MainActor
    @discardableResult
    func recordDeliverableSignal(at date: Date = Date()) -> (modelKey: String, category: TaskCategory)? {
        AnswerImplicitFeedback.record(
            signal: .createDeliverable,
            providerKind: providerKind,
            providerName: providerName,
            model: model,
            prompt: promptContext,
            deliverableTitle: deliverableTitle,
            answerText: text,
            store: preferenceStore,
            at: date
        )
    }

    /// 供按钮动作与单测共用的隐式偏好上报入口：换模型重答（对原模型记录负向）。
    @MainActor
    @discardableResult
    func recordRegenerateSignal(at date: Date = Date()) -> (modelKey: String, category: TaskCategory)? {
        AnswerImplicitFeedback.record(
            signal: .retryWithOtherModel,
            providerKind: providerKind,
            providerName: providerName,
            model: model,
            prompt: promptContext,
            deliverableTitle: deliverableTitle,
            answerText: text,
            store: preferenceStore,
            at: date
        )
    }

    /// 窄卡一级动作：复制、收藏、重答 + 「更多」二级菜单。
    @ViewBuilder
    private var narrowFooterActions: some View {
        Button {
            Platform.copyText(text)
            recordCopySignal()
            withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { copied = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.easeInOut(duration: 0.2)) { copied = false }
            }
        } label: {
            FooterActionChip(
                title: copied ? "已复制" : "复制",
                systemImage: copied ? "checkmark" : "doc.on.doc",
                tint: copied ? .green : .secondary,
                isActive: copied,
                density: density
            )
        }
        .buttonStyle(FooterChipButtonStyle())
        FooterFavoriteLeafButton(
            text: text,
            providerName: providerName,
            model: model,
            density: density
        ) { adding in
            recordFavoriteSignal(addingToFavorites: adding)
        }
        if let onRegenerate, !regenerateProviders.isEmpty {
            Menu {
                ForEach(regenerateProviders) { p in
                    Button("\(p.displayName) · \(p.model)") {
                        recordRegenerateSignal()
                        onRegenerate(p.id)
                    }
                }
            } label: {
                FooterActionChip(
                    title: AnswerFooterLayout.regenerateTitle(for: density),
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .secondary,
                    density: density
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        if !text.isEmpty {
            FooterOverflowMenu(
                text: text,
                tint: tint,
                density: density,
                onCopyImage: {
                    let ok = AnswerImageExporter.copyToClipboard(providerName: providerName, model: model, text: text)
                    if ok { recordCopySignal() }
                    return ok
                },
                onOpenDeliverable: {
                    recordDeliverableSignal()
                    showDeliverableStudio = true
                },
                onOpenSocial: {
                    if let onOpenSocialStudio {
                        onOpenSocialStudio()
                    } else {
                        openSocialStudio(
                            SocialStudioTurnRequest(
                                sourceTitle: deliverableTitle ?? promptContext ?? "\(providerName) 回答",
                                sourceText: text
                            )
                        )
                    }
                },
                onSaved: { recordDeliverableSignal() },
                onSafeShareCopied: { recordCopySignal() }
            )
        }
    }

    @ViewBuilder
    private var footerActions: some View {
        if let onRegenerate, !regenerateProviders.isEmpty {
            Menu {
                ForEach(regenerateProviders) { p in
                    Button("\(p.displayName) · \(p.model)") {
                        recordRegenerateSignal()
                        onRegenerate(p.id)
                    }
                }
            } label: {
                FooterActionChip(
                    title: AnswerFooterLayout.regenerateTitle(for: density),
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .secondary,
                    density: density
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        FooterSpeechLeafButton(
            text: text,
            activeTint: tint,
            density: density
        )
        FooterFavoriteLeafButton(
            text: text,
            providerName: providerName,
            model: model,
            density: density
        ) { adding in
            recordFavoriteSignal(addingToFavorites: adding)
        }
        Button {
            if AnswerImageExporter.copyToClipboard(providerName: providerName, model: model, text: text) {
                recordCopySignal()
                withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { imageCopied = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.4))
                    withAnimation(.easeInOut(duration: 0.2)) { imageCopied = false }
                }
            }
        } label: {
            FooterActionChip(
                title: imageCopied ? "已复制" : "图片",
                systemImage: imageCopied ? "checkmark" : "photo",
                tint: imageCopied ? .green : .secondary,
                isActive: imageCopied,
                density: density
            )
        }
        .buttonStyle(FooterChipButtonStyle())
        Button {
            Platform.copyText(text)
            recordCopySignal()
            withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { copied = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.easeInOut(duration: 0.2)) { copied = false }
            }
        } label: {
            FooterActionChip(
                title: copied ? "已复制" : "复制",
                systemImage: copied ? "checkmark" : "doc.on.doc",
                tint: copied ? .green : .secondary,
                isActive: copied,
                density: density
            )
        }
        .buttonStyle(FooterChipButtonStyle())
        if !text.isEmpty { QuoteReplyMenu(text: text) }
        if !text.isEmpty {
            SaveToDeviceMenu(
                text: text,
                onSaved: { recordDeliverableSignal() },
                onSafeShareCopied: { _ in recordCopySignal() }
            )
        }
        if !text.isEmpty {
            Button {
                recordDeliverableSignal()
                showDeliverableStudio = true
            } label: {
                FooterActionChip(
                    title: "交付",
                    systemImage: "shippingbox.and.arrow.backward",
                    tint: tint,
                    isActive: true,
                    density: density
                )
            }
            .buttonStyle(FooterChipButtonStyle())
            .accessibilityLabel("整理为交付物")
            .help("整理为交付物并发布/导出")

            Button {
                if let onOpenSocialStudio {
                    onOpenSocialStudio()
                } else {
                    openSocialStudio(
                        SocialStudioTurnRequest(
                            sourceTitle: deliverableTitle ?? promptContext ?? "\(providerName) 回答",
                            sourceText: text
                        )
                    )
                }
            } label: {
                FooterActionChip(
                    title: AnswerFooterLayout.socialButtonTitle(for: density),
                    systemImage: "sparkles.rectangle.stack",
                    tint: KownSemanticContrast.socialCoralForeground(for: colorScheme),
                    density: density
                )
            }
            .buttonStyle(FooterChipButtonStyle())
            .accessibilityLabel("转社媒创作")
            .help("一键转小红书轮播、公众号排版、X 串推或短视频提词")
        }
    }
}

/// 「更多」二级菜单弹出的 sheet 类型。
enum FooterOverflowSheet: String, Identifiable, Sendable {
    case podcast
    case quote

    var id: String { rawValue }
}

/// Duo 双列窄卡底栏的「更多」二级菜单：把转社媒、生成图片、安全分享、交付物、朗读 / 播客、引用、保存
/// 整齐收纳进一颗 ≥44pt 热区的 `ellipsis.circle` 胶囊，一级底栏只保留复制 / 收藏 / 重答。
struct FooterOverflowMenu: View {
    let text: String
    let tint: Color
    let density: AnswerFooterLayout.Density
    let onCopyImage: () -> Bool
    let onOpenDeliverable: () -> Void
    let onOpenSocial: () -> Void
    let onSaved: () -> Void
    let onSafeShareCopied: () -> Void

    @ObservedObject private var speech = SpeechService.shared
    @State private var activeSheet: FooterOverflowSheet?
    @State private var status: String?
    @State private var showAlert = false
    @State private var imageFlash = false

    init(
        text: String,
        tint: Color,
        density: AnswerFooterLayout.Density,
        onCopyImage: @escaping () -> Bool,
        onOpenDeliverable: @escaping () -> Void,
        onOpenSocial: @escaping () -> Void,
        onSaved: @escaping () -> Void,
        onSafeShareCopied: @escaping () -> Void
    ) {
        self.text = text
        self.tint = tint
        self.density = density
        self.onCopyImage = onCopyImage
        self.onOpenDeliverable = onOpenDeliverable
        self.onOpenSocial = onOpenSocial
        self.onSaved = onSaved
        self.onSafeShareCopied = onSafeShareCopied
    }

    var body: some View {
        let reading = speech.speakingText == text
        Menu {
            Section {
                Button { onOpenSocial() } label: { Label("转社媒创作", systemImage: "sparkles.rectangle.stack") }
                Button { copyImage() } label: { Label("生成图片并复制", systemImage: "photo") }
                Button { safeShareCopy() } label: { Label("安全分享（脱敏复制）", systemImage: "shield.checkered") }
                Button { onOpenDeliverable() } label: { Label("整理为交付物", systemImage: "shippingbox.and.arrow.backward") }
            }
            Section {
                Button {
                    speech.toggle(text)
                } label: {
                    Label(reading ? "停止朗读" : "朗读", systemImage: reading ? "stop.fill" : "speaker.wave.2")
                }
                Button { activeSheet = .podcast } label: { Label("打开播客简报台", systemImage: "headphones") }
            }
            Section {
                Button { activeSheet = .quote } label: { Label("引用片段…", systemImage: "text.quote") }
                Button { QuoteReplyCenter.shared.quote(text, action: .ask) } label: {
                    Label("引用整条回答", systemImage: "quote.opening")
                }
            }
            Section("保存") {
                Button { saveReminder() } label: { Label("存为提醒", systemImage: "checklist") }
                Button { saveNote() } label: { Label("存为备忘", systemImage: "note.text") }
            }
        } label: {
            FooterActionChip(
                title: "更多",
                systemImage: imageFlash ? "checkmark" : "ellipsis.circle",
                tint: imageFlash ? .green : (reading ? tint : .secondary),
                isActive: imageFlash || reading,
                density: density,
                compactIconOnly: true
            )
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("更多操作：转社媒、生成图片、安全分享、交付物、朗读、引用、保存")
        .alert("设备与安全分享", isPresented: $showAlert) {
            Button("好") {}
        } message: {
            Text(status ?? "")
        }
        .kownEraseToAnyView()
        .sheet(item: $activeSheet) { sheet in
            switch sheet {
            case .podcast:
                PodcastStudioSheet(controller: PodcastPlayerController.shared)
            case .quote:
                QuoteReplySheet(fullText: text)
            }
        }
    }

    private func copyImage() {
        guard onCopyImage() else {
            report("图片生成失败，请稍后重试。")
            return
        }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { imageFlash = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(.easeInOut(duration: 0.2)) { imageFlash = false }
        }
    }

    private func deviceTitle() -> String {
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? text
        return String(firstLine.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    }

    private func saveReminder() {
        #if canImport(EventKit)
        Task {
            do {
                _ = try await EventKitService.shared.createReminder(title: deviceTitle(), notes: text, due: nil)
                await MainActor.run {
                    onSaved()
                    report("已存入「提醒事项」。")
                }
            } catch {
                await MainActor.run {
                    report(error.localizedDescription)
                }
            }
        }
        #else
        report("当前平台不支持提醒事项。")
        #endif
    }

    private func saveNote() {
        Task { @MainActor in
            do {
                let r = try NotesService.createNote(title: deviceTitle(), body: text)
                onSaved()
                report(r.pastedFallback ? "已复制内容并打开备忘录,请粘贴保存。" : "已存入「备忘录」。")
            } catch {
                report(error.localizedDescription)
            }
        }
    }

    private func safeShareCopy() {
        let result = AnswerImplicitFeedback.safeShareCopyText(text, options: ExportSanitizer.defaultOptions)
        Platform.copyText(result.text)
        onSafeShareCopied()
        report("已脱敏复制到剪贴板 · \(result.report.summaryText)")
    }

    @MainActor private func report(_ msg: String) {
        status = msg
        showAlert = true
    }
}

/// 把一段回答手动「存为提醒 / 存为备忘 / SafeShare 脱敏复制 / 打开播客简报台」。各答卡 footer 复用。
struct SaveToDeviceMenu: View {
    let text: String
    var compact: Bool = false
    var onSaved: (() -> Void)? = nil
    var onSafeShareCopied: ((ExportSanitizationReport) -> Void)? = nil

    @State private var status: String?
    @State private var showAlert = false
    @State private var showPodcastSheet = false

    var body: some View {
        Menu {
            Button { saveReminder() } label: { Label("存为提醒", systemImage: "checklist") }
            Button { saveNote() } label: { Label("存为备忘", systemImage: "note.text") }
            Divider()
            Button { safeShareCopy() } label: { Label("SafeShare 脱敏复制", systemImage: "shield.checkered") }
            Button { showPodcastSheet = true } label: { Label("打开播客简报台", systemImage: "headphones") }
        } label: {
            let base = Label("保存", systemImage: "tray.and.arrow.down")
                .font(.caption2.weight(.semibold)).lineLimit(1)
                // 紧凑图标和旁边的朗读、复制用同一档前景色，避免保存按钮看起来像禁用。
                .foregroundStyle(compact ? Color.primary.opacity(0.76) : Color.secondary)
            Group {
                if compact { base.labelStyle(.iconOnly) }
                else { base.labelStyle(.titleAndIcon) }
            }
            .padding(.horizontal, 8).padding(.vertical, compact ? 6 : 5)
            // iOS 上「保存」和旁边的回答操作一样，宽高均至少 44 点。
            .frame(
                minWidth: TapTarget.chipHeight ?? (compact ? 32 : nil),
                minHeight: TapTarget.chipHeight ?? (compact ? 32 : nil)
            )
            .background(Color.secondary.opacity(compact ? 0.14 : 0.10), in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.secondary.opacity(0.14), lineWidth: 0.75)
            }
            .contentShape(Capsule())
            .fixedSize()
            .accessibilityLabel("保存")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        .alert("设备与安全分享", isPresented: $showAlert) {
            Button("好") {}
        } message: {
            Text(status ?? "")
        }
        .sheet(isPresented: $showPodcastSheet) {
            PodcastStudioSheet(controller: PodcastPlayerController.shared)
        }
    }

    /// 标题取首行(截断),正文用全文。
    private func deviceTitle() -> String {
        let firstLine = text.split(separator: "\n").first.map(String.init) ?? text
        return String(firstLine.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60))
    }

    private func saveReminder() {
        #if canImport(EventKit)
        Task {
            do {
                _ = try await EventKitService.shared.createReminder(title: deviceTitle(), notes: text, due: nil)
                await MainActor.run {
                    onSaved?()
                    report("已存入「提醒事项」。")
                }
            } catch {
                await MainActor.run {
                    report(error.localizedDescription)
                }
            }
        }
        #else
        report("当前平台不支持提醒事项。")
        #endif
    }

    private func saveNote() {
        Task { @MainActor in
            do {
                let r = try NotesService.createNote(title: deviceTitle(), body: text)
                onSaved?()
                report(r.pastedFallback ? "已复制内容并打开备忘录,请粘贴保存。" : "已存入「备忘录」。")
            } catch {
                report(error.localizedDescription)
            }
        }
    }

    private func safeShareCopy() {
        let opts = ExportSanitizer.defaultOptions
        let result = AnswerImplicitFeedback.safeShareCopyText(text, options: opts)
        Platform.copyText(result.text)
        onSafeShareCopied?(result.report)
        report("已脱敏复制到剪贴板 · \(result.report.summaryText)")
    }

    @MainActor private func report(_ msg: String) {
        status = msg
        showAlert = true
    }
}

/// 整轮折叠的共享小工具(各模式视图共用 collapsedTurns: Set<UUID>)。
enum TurnFold {
    static func preview(_ turn: Turn) -> String {
        let p = turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !p.isEmpty else { return "(已折叠)" }
        return "“" + String(p.prefix(40)) + (p.count > 40 ? "…" : "") + "”"
    }

    /// 折叠态摘要胶囊文案：浓缩本轮参与模型数、附图数与综合/裁决状态，方便 Duo 双屏快速扫读。
    static func summaryMeta(
        panelCount: Int,
        imageCount: Int = 0,
        badge: String? = nil
    ) -> String {
        var parts: [String] = []
        if panelCount > 0 { parts.append("\(panelCount) 模型") }
        if imageCount > 0 { parts.append("\(imageCount) 附图") }
        if let badge, !badge.isEmpty { parts.append(badge) }
        return parts.joined(separator: " · ")
    }

    static func toggle(_ id: UUID, in set: inout Set<UUID>) {
        if set.contains(id) { set.remove(id) } else { set.insert(id) }
    }
}

/// 展开为完整「看对比」多模型长文视图后，固定展示在轮次顶部的紧凑返回条：
/// 左侧保留一句速览结论摘要，右侧提供一键「收起为一眼看结论」胶囊，支持随时丝滑切回 2×2 速览卡。
struct TurnGlanceCollapseBar: View {
    /// 收起条位置：顶部完整摘要条，或正文底部的轻巧胶囊条（读完长文后无需回滚到顶部即可收起）。
    enum Placement: Equatable, Sendable {
        case top
        case bottom
    }

    let summary: String
    let hasDisagreement: Bool
    /// 开放题 / 代码题无立场速览：改用深蓝石板色，不再以琥珀色提示分歧。
    var isNeutralOverview: Bool = false
    var placement: Placement = .top
    var onCollapseToGlance: () -> Void

    @Environment(\.horizontalSizeClass) private var hSizeClass
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.colorScheme) private var colorScheme

    private var isCompact: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(
            horizontal: hSizeClass,
            columnWidth: chatColumnWidth
        )
        #else
        return chatColumnWidth > 0 && chatColumnWidth < 520
        #endif
    }

    /// 收起条主色：有立场时琥珀金，开放题 / 代码题方案速览时深蓝石板色。
    private var barTint: Color {
        isNeutralOverview ? InlineGlancePalette.overviewSlate : InlineGlancePalette.bannerAmber
    }

    var body: some View {
        if placement == .bottom {
            HStack {
                Spacer(minLength: 0)
                collapsePill
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("kown.glance.collapseBar.bottom")
        } else {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    summaryBadge
                    Spacer(minLength: 8)
                    collapsePill
                }
                VStack(alignment: .leading, spacing: 8) {
                    summaryBadge
                    collapsePill
                }
            }
            .padding(.horizontal, isCompact ? 11 : 13)
            .padding(.vertical, isCompact ? 8 : 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(barTint.opacity(0.14))
            )
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(barTint.opacity(0.38), lineWidth: 1)
            }
        }
    }

    private var summaryBadge: some View {
        HStack(spacing: 7) {
            Image(systemName: isNeutralOverview
                  ? "square.grid.2x2.fill"
                  : (hasDisagreement ? "bolt.horizontal.circle.fill" : "checkmark.seal.fill"))
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(isNeutralOverview ? Color.accentColor : KownSemanticContrast.amberForeground(for: colorScheme))
            Text(summary)
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(isCompact ? 2 : 1)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var collapsePill: some View {
        Button {
            onCollapseToGlance()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: placement == .bottom ? "chevron.up.circle.fill" : "rectangle.grid.2x2.fill")
                    .font(.system(size: 10, weight: .bold))
                Text(placement == .bottom ? "收起为速览卡" : "收起为一眼看结论")
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(isNeutralOverview ? InlineGlancePalette.overviewInk : InlineGlancePalette.inkPrimary)
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .frame(minHeight: TapTarget.chipHeight ?? 28)
            .background(barTint.opacity(placement == .bottom ? 0.92 : 1), in: Capsule(style: .continuous))
            .contentShape(Capsule())
            .fixedSize()
        }
        .buttonStyle(FooterChipButtonStyle())
        .accessibilityLabel(placement == .bottom ? "收起为速览卡" : "收起为一眼看结论")
        .accessibilityIdentifier(placement == .bottom ? "kown.glance.collapseToGlance.bottom" : "kown.glance.collapseToGlance")
    }
}

/// Compare / Council 等模式中「多列模型面板」与「跨栏全宽综合/裁判卡」之间的视觉收束分隔线。
struct FullWidthConvergenceDivider: View {
    let label: String
    let icon: String
    let tint: Color

    var body: some View {
        HStack(spacing: 10) {
            hairline(leading: true)
            HStack(spacing: 5) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                Text(label)
                    .font(.caption2.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(tint.opacity(0.11), in: Capsule())
            .overlay {
                Capsule().strokeBorder(tint.opacity(0.24), lineWidth: 1)
            }
            .fixedSize()
            hairline(leading: false)
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity)
    }

    private func hairline(leading: Bool) -> some View {
        Rectangle()
            .fill(
                LinearGradient(
                    colors: leading
                        ? [tint.opacity(0.04), tint.opacity(0.32)]
                        : [tint.opacity(0.32), tint.opacity(0.04)],
                    startPoint: .leading,
                    endPoint: .trailing
                )
            )
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }
}

/// 用户提问气泡（每个 turn 顶部）
struct PromptBubble: View {
    let prompt: String
    let timestamp: Date?
    var images: [TurnImage] = []
    /// 历史 turn 才传:从这条消息分支出新会话。live turn 不传(为 nil 时不显示)。
    var onFork: (() -> Void)? = nil
    /// 历史 turn 才传:编辑这条消息并从此处重新生成(截断其后各轮)。
    var onEdit: (() -> Void)? = nil
    /// 历史 turn 才传:基于该轮结论追问(聚焦输入,必要时先分支)。
    var onFollowUp: (() -> Void)? = nil
    /// 历史 turn 才传:把该轮导出成单轮报告。
    var onExportReport: (() -> Void)? = nil
    /// 历史 turn 才传:把该轮(并排各模型回答)复制成图片到剪贴板。
    var onShareImage: (() -> Void)? = nil

    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。窄聊天列里提问气泡走紧凑尺寸。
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

    private var hasMenu: Bool {
        onFork != nil || onEdit != nil || onFollowUp != nil || onExportReport != nil || onShareImage != nil
    }

    private var bubbleCorner: CGFloat { isCompact ? 17 : 20 }

    var body: some View {
        HStack(alignment: .top, spacing: isCompact ? 10 : 13) {
            ZStack {
                RoundedRectangle(cornerRadius: isCompact ? 12 : 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.95), Color.accentColor.opacity(0.56)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "person.fill")
                    .font(.system(size: isCompact ? 13 : 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: isCompact ? 30 : 35, height: isCompact ? 30 : 35)
            .overlay {
                RoundedRectangle(cornerRadius: isCompact ? 12 : 13, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: Color.accentColor.opacity(0.18), radius: 10, x: 0, y: 5)

            VStack(alignment: .leading, spacing: isCompact ? 7 : 9) {
                promptHeaderRow
                if !prompt.isEmpty {
                    Text(prompt)
                        .font(isCompact ? .body : .body.weight(.regular))
                        .lineSpacing(isCompact ? 2 : 3)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !images.isEmpty {
                    attachmentStrip
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, isCompact ? 12 : 16)
        .padding(.vertical, isCompact ? 11 : 14)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: bubbleCorner, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: bubbleCorner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.10), Color.accentColor.opacity(0.03), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay(alignment: .leading) {
            // 双列宽屏下用轻盈左缘导视条锚定整轮提问起点，提升层次区分。
            if !isCompact {
                Capsule()
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor.opacity(0.82), Color.accentColor.opacity(0.28)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .frame(width: 3)
                    .padding(.vertical, 12)
                    .padding(.leading, 4)
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: bubbleCorner, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
        }
    }

    private var promptHeaderRow: some View {
        HStack(spacing: 6) {
            Text(ConversationChromeCopy.userLabel)
                .font(.caption.weight(.bold))
                .foregroundStyle(Color.accentColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.accentColor.opacity(0.12), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(Color.accentColor.opacity(0.18), lineWidth: 1)
                }
                .accessibilityIdentifier("kown.turn.user")
            if let timestamp {
                Text("·")
                    .foregroundStyle(.tertiary)
                // 时间固定成 24 小时，和状态栏、会话列表用同一套写法。
                Text(ConversationChromeCopy.messageTime(timestamp))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .accessibilityIdentifier("kown.turn.time")
            }
            if !images.isEmpty {
                HStack(spacing: 3) {
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 9, weight: .bold))
                    Text("\(images.count)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                }
                .foregroundStyle(Color.accentColor.opacity(0.88))
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.accentColor.opacity(0.09), in: Capsule())
                .fixedSize()
            }
            if hasMenu {
                Spacer(minLength: 8)
                promptQuickActionMenu
            }
        }
    }

    private var promptQuickActionMenu: some View {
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
            if (onEdit != nil || onFollowUp != nil || onFork != nil) && (onShareImage != nil || onExportReport != nil) {
                Divider()
            }
            if let onShareImage {
                Button { onShareImage() } label: { Label("复制本轮为图片", systemImage: "photo.on.rectangle") }
            }
            if let onExportReport {
                Button { onExportReport() } label: { Label("导出本轮报告", systemImage: "square.and.arrow.up") }
            }
        } label: {
            Group {
                if isCompact {
                    ZStack {
                        Circle()
                            .fill(Color.secondary.opacity(0.11))
                            .frame(width: 28, height: 28)
                        Image(systemName: "ellipsis")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(.secondary)
                    }
                    // iOS 上点击范围补到 44 点，图标外观保持克制紧凑。
                    .frame(width: TapTarget.iconSide == 22 ? 30 : 44, height: TapTarget.iconSide == 22 ? 30 : 44)
                    .contentShape(Circle())
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: "slider.horizontal.3")
                            .font(.system(size: 11, weight: .semibold))
                        Text("操作")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(Color.secondary.opacity(0.10), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(Color.secondary.opacity(0.16), lineWidth: 1)
                    }
                    .frame(minHeight: TapTarget.chipHeight ?? 28)
                    .contentShape(Capsule())
                }
            }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel("本轮问题操作")
    }

    private var attachmentStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 5) {
                Image(systemName: "paperclip")
                    .font(.system(size: 10, weight: .bold))
                Text("附图（\(images.count)）")
                    .font(.caption2.weight(.semibold))
            }
            .foregroundStyle(.secondary)
            ConversationImagesRow(images: images)
        }
        .padding(isCompact ? 8 : 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.platformControlBackground.opacity(0.45),
            in: RoundedRectangle(cornerRadius: 13, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.12), lineWidth: 1)
        }
    }
}

/// 长回答章节折叠导览解析器：提取 Markdown 标题章节（跳过代码围栏），
/// 供多模型历史卡片与 Direct 长回答提供可折叠章节目录与单章聚焦阅读。
enum LongAnswerSectionExtractor {
    struct Section: Identifiable, Equatable, Sendable {
        let id: Int
        let level: Int
        let title: String
        let body: String

        var charCount: Int { body.count }
    }

    /// 触发章节导览条的最小回答字符数（需同时含 ≥ 2 个 Markdown 标题）。
    nonisolated static let minimumCharsForOutline = 900

    nonisolated static func shouldShowOutline(for markdown: String) -> Bool {
        guard markdown.count >= minimumCharsForOutline else { return false }
        return extractSections(from: markdown).count >= 2
    }

    /// 扫描 Markdown 文本中的 `#`–`####` 章节（严格跳过 ` ``` ` / `~~~` 代码围栏）。
    nonisolated static func extractSections(from markdown: String) -> [Section] {
        let lines = markdown.components(separatedBy: .newlines)
        var sections: [Section] = []
        var inFence = false
        var fenceChar: Character = "`"
        var fenceLen = 3

        var currentTitle: String? = nil
        var currentLevel = 2
        var currentLines: [String] = []

        func flushSection() {
            guard let title = currentTitle else { return }
            let body = currentLines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
            sections.append(
                Section(
                    id: sections.count,
                    level: currentLevel,
                    title: title,
                    body: body
                )
            )
            currentTitle = nil
            currentLines = []
        }

        for rawLine in lines {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if !inFence {
                if let first = trimmed.first, first == "`" || first == "~" {
                    let count = trimmed.prefix(while: { $0 == first }).count
                    if count >= 3 {
                        inFence = true
                        fenceChar = first
                        fenceLen = count
                        if currentTitle != nil { currentLines.append(rawLine) }
                        continue
                    }
                }
            } else {
                let count = trimmed.prefix(while: { $0 == fenceChar }).count
                if count >= fenceLen && trimmed.dropFirst(count).trimmingCharacters(in: .whitespaces).isEmpty {
                    inFence = false
                }
                if currentTitle != nil { currentLines.append(rawLine) }
                continue
            }

            if !inFence, let heading = parseHeading(trimmed) {
                flushSection()
                currentTitle = heading.title
                currentLevel = heading.level
                currentLines = [rawLine]
                continue
            }

            if currentTitle != nil {
                currentLines.append(rawLine)
            }
        }
        flushSection()
        return sections
    }

    private nonisolated static func parseHeading(_ trimmed: String) -> (level: Int, title: String)? {
        guard trimmed.hasPrefix("#") else { return nil }
        let hashes = trimmed.prefix(while: { $0 == "#" }).count
        guard hashes >= 1, hashes <= 4 else { return nil }
        let rest = trimmed.dropFirst(hashes)
        guard rest.first == " " || rest.first == "\t" else { return nil }
        var title = String(rest).trimmingCharacters(in: .whitespaces)
        while title.hasSuffix("#") { title.removeLast() }
        title = title
            .replacingOccurrences(of: "**", with: "")
            .replacingOccurrences(of: "`", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return (hashes, title)
    }
}

/// 长回答章节折叠导览条：支持展开章节目录、点选聚焦单章阅读与一键复制当前章节。
struct LongAnswerSectionOutlineBar: View {
    let sections: [LongAnswerSectionExtractor.Section]
    @Binding var selectedSectionID: Int?
    let tint: Color

    @State private var isExpanded = false
    @State private var copiedSectionID: Int? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { isExpanded.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "list.bullet.indent")
                            .font(.caption2.weight(.bold))
                        Text("章节导览 · \(sections.count) 节")
                            .font(.caption2.weight(.bold))
                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background(tint.opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isExpanded ? "收起章节导览" : "展开章节导览，共 \(sections.count) 节")

                if let activeID = selectedSectionID, let active = sections.first(where: { $0.id == activeID }) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { selectedSectionID = nil }
                    } label: {
                        Label("显示全文", systemImage: "doc.plaintext")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .frame(minHeight: TapTarget.chipHeight)
                            .background(Color.secondary.opacity(0.11), in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Spacer(minLength: 4)

                    Button {
                        Platform.copyText(active.body)
                        withAnimation(.easeInOut(duration: 0.14)) { copiedSectionID = active.id }
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.2))
                            if copiedSectionID == active.id { copiedSectionID = nil }
                        }
                    } label: {
                        Label(
                            copiedSectionID == active.id ? "已复制本节" : "复制本节",
                            systemImage: copiedSectionID == active.id ? "checkmark" : "doc.on.doc"
                        )
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(copiedSectionID == active.id ? .green : .secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Spacer(minLength: 0)
                }
            }

            if isExpanded {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) { selectedSectionID = nil }
                        } label: {
                            Text("全部章节")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(selectedSectionID == nil ? Color.white : tint)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .frame(minHeight: TapTarget.chipHeight)
                                .background(selectedSectionID == nil ? tint : tint.opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)

                        ForEach(sections) { sec in
                            let isSelected = selectedSectionID == sec.id
                            Button {
                                withAnimation(.easeInOut(duration: 0.16)) {
                                    selectedSectionID = isSelected ? nil : sec.id
                                }
                            } label: {
                                Text("\(sec.id + 1). \(sec.title)")
                                    .font(.caption2.weight(.semibold))
                                    .lineLimit(1)
                                    .foregroundStyle(isSelected ? Color.white : .primary)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 4)
                                    .frame(minHeight: TapTarget.chipHeight)
                                    .background(isSelected ? tint : Color.secondary.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("第 \(sec.id + 1) 节：\(sec.title)")
                            .accessibilityHint(isSelected ? "点击恢复显示全文" : "点击聚焦阅读本节内容")
                        }
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
    }
}

/// 统一的单模型异常诊断与原地恢复卡片（Council / Compare / Debate / Tournament / Structured / Relay / Direct 共用）：
/// 自动复用 `ResponseCardMetrics.diagnoseError` 提供分类诊断标题、HTTP 状态码、排查建议、折叠原始详情、复制与原地重试。
struct ResponseErrorDiagnosisCard: View {
    let errorMessage: String
    var tint: Color = .accentColor
    var onRetry: (() -> Void)? = nil
    var isRetrying: Bool = false

    @State private var showRawDetail = false
    @State private var copiedError = false
    @Environment(\.colorScheme) private var colorScheme

    private var isDark: Bool { colorScheme == .dark }

    var body: some View {
        let diagnosis = ResponseCardMetrics.diagnoseError(errorMessage)
        let tone: Color = diagnosis.isWarningLevel ? .orange : .red
        let isLongRaw = errorMessage.count > 120

        VStack(alignment: .leading, spacing: 9) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 8) {
                    errorHeaderIdentity(diagnosis: diagnosis, tone: tone)
                    Spacer(minLength: 4)
                    errorRetryButton
                }
                VStack(alignment: .leading, spacing: 8) {
                    errorHeaderIdentity(diagnosis: diagnosis, tone: tone)
                    errorRetryButton
                }
            }

            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "lightbulb.min")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tone)
                    .padding(.top, 1)
                Text(diagnosis.suggestion)
                    .font(.caption)
                    .foregroundStyle(.primary.opacity(isDark ? 0.88 : 0.80))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(tone.opacity(isDark ? 0.12 : 0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack(spacing: 8) {
                if isLongRaw {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { showRawDetail.toggle() }
                    } label: {
                        Label(showRawDetail ? "收起原始错误" : "查看原始错误", systemImage: showRawDetail ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text("错误详情")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 4)
                Button {
                    Platform.copyText(errorMessage)
                    withAnimation(.easeInOut(duration: 0.15)) { copiedError = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation(.easeInOut(duration: 0.15)) { copiedError = false }
                    }
                } label: {
                    Label(copiedError ? "已复制" : "复制详情", systemImage: copiedError ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(copiedError ? .green : tone)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((copiedError ? Color.green : tone).opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !isLongRaw || showRawDetail {
                Text(errorMessage)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.primary.opacity(isDark ? 0.82 : 0.76))
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.platformTextBackground.opacity(isDark ? 0.36 : 0.62), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(tone.opacity(isDark ? 0.10 : 0.06), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tone.opacity(isDark ? 0.28 : 0.20), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("请求异常：\(diagnosis.title)")
    }

    private func errorHeaderIdentity(diagnosis: ResponseCardMetrics.ErrorDiagnosis, tone: Color) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: diagnosis.symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(tone)
                .frame(width: 26, height: 26)
                .background(tone.opacity(isDark ? 0.22 : 0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(diagnosis.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(tone)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let status = diagnosis.httpStatus {
                        Text("HTTP \(status)")
                            .font(.system(.caption2, design: .monospaced).weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(tone)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(tone.opacity(0.14), in: Capsule())
                    }
                }
                Text(diagnosis.recoveryHint)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder
    private var errorRetryButton: some View {
        if let onRetry {
            Button(action: onRetry) {
                HStack(spacing: 4) {
                    if isRetrying {
                        ProgressView().controlSize(.small)
                        Text("重试中")
                    } else {
                        Image(systemName: "arrow.clockwise")
                        Text("原地重试")
                    }
                }
                .font(.caption.weight(.bold))
                .padding(.horizontal, 11)
                .padding(.vertical, 6)
                .frame(minHeight: TapTarget.chipHeight)
                .background(tint.opacity(0.15), in: Capsule())
                .overlay { Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 1) }
                .foregroundStyle(tint)
                .contentShape(Capsule())
            }
            .buttonStyle(FooterChipButtonStyle())
            .disabled(isRetrying)
            .accessibilityLabel(isRetrying ? "正在重试" : "原地重试该模型")
            .accessibilityHint("重新向该模型发送本轮请求")
        }
    }
}

/// 历史回答卡片（已落盘文本，纯展示）
struct HistoricalResponseCard: View {
    let config: ProviderConfig
    let text: String
    let error: String?
    /// 失败时显示的"重试"按钮回调。nil 表示不显示重试。
    var onRetry: (() -> Void)? = nil
    /// 正在重试该卡片(从外部传入,UI 显示加载态)。
    var isRetrying: Bool = false
    /// 「换模型重答」候选 provider。空 = 不显示该入口。
    var regenerateProviders: [ProviderConfig] = []
    /// 选了某个 provider 换答的回调(传入新 provider id)。
    var onRegenerate: ((UUID) -> Void)? = nil
    /// 本轮该 provider 的思考过程(可选)。
    var reasoning: String? = nil
    /// 本轮该 provider 的 token 用量(可选,用于成本角标)。
    var tokenUsage: TurnTokenUsage? = nil
    /// 本轮引用来源(footer 显示 Sources 小药丸)。
    var sources: [SourceRef] = []
    /// 本轮知识库引用来源(句级溯源)。非空时答案里的 [n] 角标可点开原文片段。
    var knowledgeSources: [KnowledgeSourceRef] = []

    @State private var copied = false
    @State private var imageCopied = false
    @State private var expanded = false
    @State private var bodyCollapsed = false
    @State private var selectedSectionID: Int? = nil
    @State private var showDeliverableStudio = false
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。窄聊天列里历史回答卡走紧凑间距。
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    /// 多模型网格中单卡估算宽度（Duo 7.6" 内屏双列约 270–360pt）。
    @Environment(\.panelColumnWidth) private var panelColumnWidth
    @Environment(\.openSocialStudio) private var openSocialStudio
    @Environment(\.colorScheme) private var colorScheme
    /// iOS 紧凑宽度:footer 动作按钮只显示图标,避免窄卡片里文字被逐字竖排。
    /// 窄列也改回短标题。只显示图标时，保存会单独换到下一行，和交付分不清。
    private var compactFooter: Bool {
        !AnswerActionChrome.showsTitles(compactColumn: isCompact)
    }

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

    private var footerDensity: AnswerFooterLayout.Density {
        AnswerFooterLayout.density(
            panelColumnWidth: panelColumnWidth,
            chatColumnWidth: chatColumnWidth,
            isCompactEnvironment: isCompact
        )
    }

    /// 外屏单列或 Duo 内屏双列窄卡（~270–360pt）统一采用克制内边距，留出更多正文阅读宽度。
    private var isNarrowCard: Bool {
        footerDensity != .regular
    }

    private var cardCorner: CGFloat { isNarrowCard ? 18 : 20 }
    /// 超过此长度的回答默认折叠(底部渐隐 + 展开全部),防超长回答撑爆布局。与直播列共用 `LongAnswerFoldPolicy`。
    private static let collapseThreshold = LongAnswerFoldPolicy.collapseThreshold

    /// Duo 双列窄卡：底栏一级只留复制 / 收藏 / 重答，其余收进「更多」。
    private var usesOverflowMenu: Bool {
        AnswerFooterLayout.usesOverflowMenu(density: footerDensity, panelColumnWidth: panelColumnWidth)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Rectangle()
                .fill(accentGradient)
                .frame(height: 4)
            header
                .padding(.horizontal, isNarrowCard ? 12 : 16)
                .padding(.top, isNarrowCard ? 11 : 13)
                .padding(.bottom, isNarrowCard ? 10 : 11)
            if !bodyCollapsed {
                softDivider
                VStack(alignment: .leading, spacing: 10) {
                    if let reasoning, !reasoning.isEmpty {
                        ReasoningDisclosure(reasoning: reasoning, streaming: false, tint: accentColor)
                    }
                    body_
                }
                .padding(isNarrowCard ? 12 : 16)
                .background(bodyBackground)
                // 双列同行等高时把多出的高度放在正文与底栏之间，底栏始终贴底。
                Spacer(minLength: 0)
                softDivider
                footer
                    .padding(.horizontal, isNarrowCard ? 11 : 16)
                    .padding(.vertical, isNarrowCard ? 9 : 10)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, maxHeight: bodyCollapsed ? nil : .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accentColor.opacity(0.08), Color.platformControlBackground.opacity(0.34), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: cardCorner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                .strokeBorder(accentColor.opacity(error == nil ? 0.20 : 0.42), lineWidth: 1)
        }
        .shadow(color: accentColor.opacity(0.06), radius: 18, x: 0, y: 10)
        .sheet(isPresented: $showDeliverableStudio) {
            DeliverableStudioView(
                request: DeliverableRequest(
                    title: "\(config.displayName) 回答",
                    sourceKind: .answer,
                    targetKind: .markdown,
                    sourceText: text
                ),
                showsCloseButton: true
            )
        }
    }

    @MainActor
    private func recordCardImplicit(_ signal: ImplicitFeedbackSignal) {
        AnswerImplicitFeedback.record(
            signal: signal,
            providerKind: config.kind,
            providerName: config.displayName,
            model: config.model,
            answerText: text
        )
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: isCompact ? 10 : 12) {
                providerIdentity
                Spacer(minLength: 8)
                statusControls
            }
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: isCompact ? 10 : 12) {
                    providerIcon
                    providerTitleBlock
                    Spacer(minLength: 4)
                    collapseButton
                }
                if error != nil {
                    statusBadge("失败", icon: "xmark.octagon.fill", color: .red)
                } else {
                    statusBadge("已完成", icon: "checkmark.seal.fill", color: .green)
                }
            }
        }
    }

    private var providerIdentity: some View {
        HStack(spacing: isCompact ? 10 : 12) {
            providerIcon
            providerTitleBlock
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private var providerIcon: some View {
        ZStack {
            RoundedRectangle(cornerRadius: isCompact ? 11 : 12, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [accentColor.opacity(0.88), accentColor.opacity(0.42)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: providerSymbol)
                .font(.system(size: isCompact ? 13 : 14, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: isCompact ? 31 : 34, height: isCompact ? 31 : 34)
        .overlay {
            RoundedRectangle(cornerRadius: isCompact ? 11 : 12, style: .continuous)
                .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
        }
    }

    private var providerTitleBlock: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(config.displayName)
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .lineLimit(1)
            HStack(spacing: 6) {
                providerKindBadge
                Text(config.model)
                    .font(.system(.caption2, design: .monospaced).weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
    }

    private var statusControls: some View {
        HStack(spacing: 8) {
            if error != nil {
                statusBadge("失败", icon: "xmark.octagon.fill", color: .red)
            } else {
                statusBadge("已完成", icon: "checkmark.seal.fill", color: .green)
            }
            collapseButton
        }
        .fixedSize()
    }

    private var collapseButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { bodyCollapsed.toggle() }
        } label: {
            Image(systemName: bodyCollapsed ? "chevron.down" : "chevron.up")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                // iOS 上点击范围补到 44 点，图标大小不变。
                .frame(width: TapTarget.iconSide, height: TapTarget.iconSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(bodyCollapsed ? "展开这条回答" : "折叠这条回答")
        .accessibilityLabel(bodyCollapsed ? "展开这条回答" : "折叠这条回答")
    }

    @ViewBuilder
    private var body_: some View {
        if let error {
            ResponseErrorDiagnosisCard(
                errorMessage: error,
                tint: accentColor,
                onRetry: onRetry,
                isRetrying: isRetrying
            )
        } else if text.isEmpty {
            Label("(空响应)", systemImage: "text.bubble")
                .font(.system(.body, design: .rounded).weight(.medium))
                .foregroundStyle(.tertiary)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
        } else {
            let displayCount = text.count
            let isLong = displayCount > Self.collapseThreshold
            let sections = LongAnswerSectionExtractor.shouldShowOutline(for: text)
                ? LongAnswerSectionExtractor.extractSections(from: text)
                : []
            let activeSection = selectedSectionID.flatMap { id in sections.first(where: { $0.id == id }) }
            let shownBodyText = activeSection?.body ?? text
            let isFolded = isLong && !expanded && activeSection == nil

            VStack(alignment: .leading, spacing: 8) {
                if sections.count >= 2 {
                    LongAnswerSectionOutlineBar(
                        sections: sections,
                        selectedSectionID: $selectedSectionID,
                        tint: accentColor
                    )
                }
                MarkdownText(text: citationLinkified(shownBodyText, sources: sources, knowledgeSources: knowledgeSources))
                    .knowledgeCitationHost(knowledgeSources)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(maxHeight: isFolded ? LongAnswerFoldPolicy.collapsedMaxHeight : nil, alignment: .top)
                    .clipped()
                    .overlay(alignment: .bottom) {
                        if isFolded {
                            LinearGradient(colors: [.clear, Color.platformControlBackground],
                                           startPoint: .top, endPoint: .bottom)
                                .frame(height: 48)
                                .allowsHitTesting(false)
                        }
                    }
                if isLong && activeSection == nil {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() }
                    } label: {
                        Label(
                            expanded ? "收起" : "展开全部（\(displayCount) 字）",
                            systemImage: expanded ? "chevron.up" : "chevron.down"
                        )
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .frame(minHeight: TapTarget.chipHeight)
                        .background(accentColor.opacity(0.10), in: Capsule())
                        .contentShape(Capsule())
                    }
                    .buttonStyle(FooterChipButtonStyle())
                }
            }
        }
    }

    private var hasFooterMetricsOrSources: Bool {
        !text.isEmpty || (tokenUsage.map { $0.input > 0 || $0.output > 0 } ?? false) || !sources.isEmpty
    }

    private var footer: some View {
        let hSpacing = AnswerFooterLayout.horizontalSpacing(for: footerDensity)
        let vSpacing = AnswerFooterLayout.verticalSpacing(for: footerDensity)
        return Group {
            if usesOverflowMenu {
                // Duo 内屏双列窄卡：一级只留 3 颗高频动作 + 「更多」，放得下时与元信息同排 1 行，否则元信息与动作各占 1 行。
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: hSpacing) {
                        footerMetrics
                        if !sources.isEmpty {
                            FooterSourcesChipSlot(sources: sources, density: footerDensity)
                        }
                        Spacer(minLength: 6)
                        narrowPrimaryActions
                    }
                    VStack(alignment: .leading, spacing: vSpacing) {
                        if hasFooterMetricsOrSources {
                            WrappingHStack(horizontalSpacing: hSpacing, verticalSpacing: 5) {
                                footerMetrics
                                if !sources.isEmpty {
                                    FooterSourcesChipSlot(sources: sources, density: footerDensity)
                                }
                            }
                        }
                        HStack(spacing: hSpacing) {
                            narrowPrimaryActions
                            Spacer(minLength: 0)
                        }
                    }
                }
            } else if AnswerFooterLayout.separatesSourcesRow(for: footerDensity) {
                // Duo 内屏双列窄卡（~270–360pt）：元信息+引用来源与操作按钮分两层排布，视觉整洁不串行。
                VStack(alignment: .leading, spacing: vSpacing) {
                    if hasFooterMetricsOrSources {
                        WrappingHStack(horizontalSpacing: hSpacing, verticalSpacing: 5) {
                            footerMetrics
                            if !sources.isEmpty {
                                FooterSourcesChipSlot(sources: sources, density: footerDensity)
                            }
                        }
                    }
                    WrappingHStack(horizontalSpacing: hSpacing, verticalSpacing: vSpacing) {
                        footerActions(includeSources: false)
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: hSpacing) {
                        footerMetrics
                        Spacer(minLength: 6)
                        footerActions(includeSources: true)
                    }
                    WrappingHStack(horizontalSpacing: hSpacing, verticalSpacing: vSpacing) {
                        footerMetrics
                        footerActions(includeSources: true)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var footerMetrics: some View {
        if !text.isEmpty {
            metricPill("\(text.utf16.count) 字", icon: "text.alignleft")
        }
        if let tokenUsage, tokenUsage.input > 0 || tokenUsage.output > 0 {
            TokenCostPill(usage: tokenUsage, model: config.model, providerKind: config.kind)
        }
    }

    /// 窄卡一级动作：复制、收藏、重答 + 「更多」二级菜单（转社媒 / 生成图片 / 安全分享 / 交付物 / 朗读播客 / 引用 / 保存）。
    @ViewBuilder
    private var narrowPrimaryActions: some View {
        copyAnswerButton
        if !text.isEmpty {
            FooterFavoriteLeafButton(
                text: text,
                providerName: config.displayName,
                model: config.model,
                density: footerDensity,
                compactIconOnly: compactFooter
            ) { adding in
                if adding { recordCardImplicit(.favoriteAnswer) }
            }
        }
        regenerateMenu
        if !text.isEmpty {
            FooterOverflowMenu(
                text: text,
                tint: accentColor,
                density: footerDensity,
                onCopyImage: {
                    let ok = AnswerImageExporter.copyToClipboard(providerName: config.displayName, model: config.model, text: text)
                    if ok { recordCardImplicit(.copyAnswer) }
                    return ok
                },
                onOpenDeliverable: {
                    recordCardImplicit(.createDeliverable)
                    showDeliverableStudio = true
                },
                onOpenSocial: {
                    openSocialStudio(
                        SocialStudioTurnRequest(
                            sourceTitle: "\(config.displayName) 观点精华",
                            sourceText: text
                        )
                    )
                },
                onSaved: { recordCardImplicit(.createDeliverable) },
                onSafeShareCopied: { recordCardImplicit(.copyAnswer) }
            )
        }
    }

    @ViewBuilder
    private var regenerateMenu: some View {
        if let onRegenerate, !regenerateProviders.isEmpty {
            Menu {
                ForEach(regenerateProviders) { p in
                    Button("\(p.displayName) · \(p.model)") {
                        recordCardImplicit(.retryWithOtherModel)
                        onRegenerate(p.id)
                    }
                }
            } label: {
                chipLabel(
                    AnswerFooterLayout.regenerateTitle(for: footerDensity),
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .secondary
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
    }

    private var copyAnswerButton: some View {
        Button {
            Platform.copyText(text)
            recordCardImplicit(.copyAnswer)
            withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { copied = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.easeInOut(duration: 0.2)) { copied = false }
            }
        } label: {
            chipLabel(copied ? "已复制" : "复制",
                      systemImage: copied ? "checkmark" : "doc.on.doc",
                      tint: copied ? .green : .secondary,
                      isActive: copied)
        }
        .buttonStyle(FooterChipButtonStyle())
        .disabled(text.isEmpty)
    }

    @ViewBuilder
    private func footerActions(includeSources: Bool) -> some View {
        if includeSources, !sources.isEmpty {
            FooterSourcesChipSlot(sources: sources, density: footerDensity)
        }
        if let onRegenerate, !regenerateProviders.isEmpty {
            Menu {
                ForEach(regenerateProviders) { p in
                    Button("\(p.displayName) · \(p.model)") {
                        recordCardImplicit(.retryWithOtherModel)
                        onRegenerate(p.id)
                    }
                }
            } label: {
                chipLabel(
                    AnswerFooterLayout.regenerateTitle(for: footerDensity),
                    systemImage: "arrow.triangle.2.circlepath",
                    tint: .secondary
                )
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        if !text.isEmpty {
            Button {
                if AnswerImageExporter.copyToClipboard(providerName: config.displayName, model: config.model, text: text) {
                    recordCardImplicit(.copyAnswer)
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { imageCopied = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation(.easeInOut(duration: 0.2)) { imageCopied = false }
                    }
                }
            } label: {
                chipLabel(imageCopied ? "已复制" : "图片", systemImage: imageCopied ? "checkmark" : "photo",
                          tint: imageCopied ? .green : .secondary, isActive: imageCopied)
            }
            .buttonStyle(FooterChipButtonStyle())
        }
        if !text.isEmpty {
            FooterSpeechLeafButton(
                text: text,
                activeTint: Color.accentColor,
                density: footerDensity,
                compactIconOnly: compactFooter
            )
        }
        if !text.isEmpty {
            FooterFavoriteLeafButton(
                text: text,
                providerName: config.displayName,
                model: config.model,
                density: footerDensity,
                compactIconOnly: compactFooter
            ) { adding in
                if adding { recordCardImplicit(.favoriteAnswer) }
            }
        }
        Button {
            Platform.copyText(text)
            recordCardImplicit(.copyAnswer)
            withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { copied = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.easeInOut(duration: 0.2)) { copied = false }
            }
        } label: {
            chipLabel(copied ? "已复制" : "复制",
                      systemImage: copied ? "checkmark" : "doc.on.doc",
                      tint: copied ? .green : .secondary,
                      isActive: copied)
        }
        .buttonStyle(FooterChipButtonStyle())
        .disabled(text.isEmpty)
        if !text.isEmpty { QuoteReplyMenu(text: text, compact: compactFooter) }
        if !text.isEmpty {
            SaveToDeviceMenu(
                text: text,
                compact: compactFooter,
                onSaved: { recordCardImplicit(.createDeliverable) },
                onSafeShareCopied: { _ in recordCardImplicit(.copyAnswer) }
            )
        }
        if !text.isEmpty {
            Button {
                recordCardImplicit(.createDeliverable)
                showDeliverableStudio = true
            } label: {
                // 与其余底栏胶囊统一走 FooterActionChip，受 compactIconOnly 控制，不再写死带文字。
                chipLabel("交付", systemImage: "shippingbox.and.arrow.backward", tint: accentColor, isActive: true)
            }
            .buttonStyle(FooterChipButtonStyle())
            .accessibilityLabel("整理为交付物")
            .help("整理为交付物并发布/导出")

            Button {
                openSocialStudio(
                    SocialStudioTurnRequest(
                        sourceTitle: "\(config.displayName) 观点精华",
                        sourceText: text
                    )
                )
            } label: {
                chipLabel(
                    AnswerFooterLayout.socialButtonTitle(for: footerDensity),
                    systemImage: "sparkles.rectangle.stack",
                    tint: KownSemanticContrast.socialCoralForeground(for: colorScheme)
                )
            }
            .buttonStyle(FooterChipButtonStyle())
            .accessibilityLabel("转社媒创作")
            .help("一键转小红书轮播、公众号排版、X 串推或短视频提词")
        }
    }

    /// footer 动作按钮的统一外观：与 AnswerFooterBar 共用 FooterActionChip，保证 ≥44pt 触控区与激活态反馈。
    private func chipLabel(_ title: String, systemImage: String, tint: Color, isActive: Bool = false) -> some View {
        FooterActionChip(
            title: title,
            systemImage: systemImage,
            tint: tint,
            isActive: isActive,
            density: footerDensity,
            compactIconOnly: compactFooter
        )
    }

    private var accentColor: Color {
        config.kownTint
    }

    private var accentGradient: LinearGradient {
        LinearGradient(
            colors: [accentColor.opacity(0.95), accentColor.opacity(0.30)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    private var bodyBackground: some View {
        LinearGradient(
            colors: [Color.platformTextBackground.opacity(0.26), accentColor.opacity(0.035)],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var softDivider: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.07))
            .frame(height: 1)
    }

    private var providerKindBadge: some View {
        Text(config.kind.displayName)
            .font(.caption2.weight(.bold))
            .foregroundStyle(accentColor)
            .lineLimit(1)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(accentColor.opacity(0.11), in: Capsule())
            .overlay {
                Capsule()
                    .strokeBorder(accentColor.opacity(0.18), lineWidth: 1)
            }
    }

    private func statusBadge(_ text: String, icon: String, color: Color) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(color.opacity(0.11), in: Capsule())
            .overlay {
                Capsule().strokeBorder(color.opacity(0.18), lineWidth: 1)
            }
    }

    private func metricPill(_ text: String, icon: String) -> some View {
        Label(text, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.08), in: Capsule())
            .fixedSize()
    }

    private var providerSymbol: String {
        config.kownSymbol
    }
}

/// 一组 workspace / GitHub 写入卡片。
/// 本地 workspace 写入先展示为待确认 diff,用户点「应用」后才真正落盘。
struct AppliedWritesStrip: View {
    let writes: [AppliedWrite]
    /// 应用某条待确认改动的回调(nil = 不显示应用按钮)。
    var onApply: ((AppliedWrite) -> Void)? = nil
    /// 撤销某条改动的回调(历史 turn 才传;nil = 不显示撤销按钮)。
    var onUndo: ((AppliedWrite) -> Void)? = nil
    @State private var expandedIDs: Set<UUID> = []
    /// 整组默认收起,点标题展开。
    @State private var expanded = false

    /// 写入目标是 GitHub(任一条带 remoteURL)→ 标题/图标/徽标切成 GitHub 提交样式。
    private var isRemote: Bool { writes.contains { $0.remoteURL != nil } }
    private var hasPending: Bool { writes.contains { $0.pendingConfirmation == true } }
    private var themeColor: Color { hasPending ? .orange : .teal }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                headerLabel
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if expanded {
                ForEach(writes) { w in
                    AppliedWriteCard(write: w,
                                     expanded: expandedIDs.contains(w.id),
                                     onToggleExpand: {
                                         if expandedIDs.contains(w.id) {
                                             expandedIDs.remove(w.id)
                                         } else {
                                             expandedIDs.insert(w.id)
                                         }
                                     },
                                     onApply: onApply.map { cb in { cb(w) } },
                                     onUndo: onUndo.map { cb in { cb(w) } })
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [themeColor.opacity(0.10), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(themeColor.opacity(0.24), lineWidth: 1)
        }
    }

    private var headerLabel: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                headerTitle
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                headerStatus
            }
            WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                headerTitle
                headerStatus
            }
        }
    }

    private var headerTitle: some View {
        HStack(spacing: 6) {
            Image(systemName: isRemote ? "arrow.triangle.branch" : (hasPending ? "doc.badge.clock" : "tray.and.arrow.down.fill"))
                .font(.caption.weight(.bold))
                .foregroundStyle(themeColor)
            Text(isRemote ? "GitHub 提交(\(writes.count))" : (hasPending ? "Workspace 待确认(\(writes.count))" : "Workspace 写入(\(writes.count))"))
                .font(.caption.weight(.bold))
                .foregroundStyle(themeColor)
                .lineLimit(1)
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(themeColor)
        }
    }

    private var headerStatus: some View {
        Text(isRemote ? "Committed" : (hasPending ? "Review" : "Applied"))
            .font(.caption2.weight(.bold))
            .foregroundStyle(themeColor)
            .lineLimit(1)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(themeColor.opacity(0.11), in: Capsule())
            .fixedSize()
    }
}

/// 在 Turn 回答下方渲染「引用来源」卡片 —— 当 `turn.sources` 非空时显示 `SourcesStrip`。
/// 与 `AppliedWritesStrip` 同构,各模式视图(Direct / Council / Compare / Debate)在
/// 渲染完回答(及 AppliedWritesStrip)后,直接 `TurnSourcesStrip(turn: turn)` 即可。
/// turn.sources 为 nil / 空时返回 EmptyView,不占布局。
struct TurnSourcesStrip: View {
    let turn: Turn

    var body: some View {
        // 来源改为只在回答正文内联展示(模型已把来源写进内容,裸 URL 现在会渲染成可点击链接),
        // 不再在回答下方单独成块,避免重复占屏。
        EmptyView()
    }
}

/// 单条 AppliedWrite 卡片。点 path 那一行展开看新内容。
struct AppliedWriteCard: View {
    let write: AppliedWrite
    let expanded: Bool
    let onToggleExpand: () -> Void
    /// 应用暂存改动(nil = 不显示应用按钮)。
    var onApply: (() -> Void)? = nil
    /// 撤销回调(nil = 不显示撤销按钮,例如非历史 turn 或无 workspace)。
    var onUndo: (() -> Void)? = nil
    @State private var copied = false
    @State private var showDiff = false
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。窄聊天列里写入卡片改成纵向排布。
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    private var isReverted: Bool { write.reverted == true }
    private var isPending: Bool { write.pendingConfirmation == true }
    private var canDiff: Bool { write.action == .update && (write.oldContent != nil) }
    // GitHub 提交(remoteURL 非 nil)不走本地 revert,不显示撤销按钮。
    private var canUndo: Bool { onUndo != nil && write.success && write.action != .skipped && !isPending && !isReverted && write.remoteURL == nil }
    private var canApply: Bool { onApply != nil && write.success && isPending && write.action != .skipped && write.remoteURL == nil }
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

    /// 本次写入影响的行数(+新增 / −删除),成功且非 skipped 时计算。
    private var diffStats: (added: Int, removed: Int)? {
        guard write.success, write.action != .skipped else { return nil }
        let s = TextDiff.stats(TextDiff.diff(old: write.oldContent ?? "", new: write.newContent))
        return (s.added, s.removed)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if let warning = write.warning, !warning.isEmpty {
                Label(warning, systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .textSelection(.enabled)
            }
            if let err = write.error, !write.success {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            if expanded {
                VStack(alignment: .leading, spacing: 6) {
                    previewToolbar
                    if showDiff && canDiff {
                        diffView
                    } else {
                        ScrollView {
                            Text(write.newContent)
                                .font(.system(.caption, design: .monospaced))
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(8)
                        }
                        .frame(maxHeight: 200)
                        .background(Color.platformTextBackground.opacity(0.5),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }
        }
        .padding(10)
        .background(
            Color.platformControlBackground.opacity(0.48),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(statusColor.opacity(write.success ? 0.16 : 0.34), lineWidth: 1)
        }
    }

    private var header: some View {
        Group {
            if isCompact {
                compactHeader
            } else {
                ViewThatFits(in: .horizontal) {
                    regularHeader
                    compactHeader
                }
            }
        }
    }

    private var regularHeader: some View {
        HStack(spacing: 8) {
            statusImage
            pathLabel(lineLimit: 1)
                .layoutPriority(1)
            actionBadge
            diffStatsBadge
            commitLink(compact: false)
            revertedBadge
            Spacer(minLength: 6)
            disclosureButton
        }
    }

    private var compactHeader: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(alignment: .top, spacing: 8) {
                statusImage
                    .padding(.top, 2)
                pathLabel(lineLimit: 2)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                disclosureButton
            }
            WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                actionBadge
                diffStatsBadge
                commitLink(compact: true)
                revertedBadge
            }
        }
    }

    private var statusImage: some View {
        Image(systemName: statusIcon)
            .foregroundStyle(statusColor)
            .font(.body.weight(.semibold))
            .fixedSize()
    }

    private func pathLabel(lineLimit: Int) -> some View {
        Text(write.relativePath)
            .font(.system(.body, design: .monospaced))
            .lineLimit(lineLimit)
            .truncationMode(.middle)
            .textSelection(.enabled)
    }

    private var disclosureButton: some View {
        Button {
            onToggleExpand()
        } label: {
            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: 28, height: 28)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "收起写入内容" : "展开写入内容")
    }

    @ViewBuilder
    private var diffStatsBadge: some View {
        if let s = diffStats {
            HStack(spacing: 5) {
                Text("+\(s.added)").foregroundStyle(.green)
                Text("−\(s.removed)").foregroundStyle(.red)
            }
            .font(.caption2.weight(.bold).monospacedDigit())
            .lineLimit(1)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.secondary.opacity(0.08), in: Capsule())
            .fixedSize()
            .accessibilityLabel("新增 \(s.added) 行,删除 \(s.removed) 行")
        }
    }

    @ViewBuilder
    private func commitLink(compact: Bool) -> some View {
        if let urlStr = write.remoteURL, let url = URL(string: urlStr) {
            Link(destination: url) {
                Group {
                    if compact {
                        Image(systemName: "arrow.up.right.square")
                    } else {
                        Label("commit", systemImage: "arrow.up.right.square")
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.teal)
                .lineLimit(1)
                .padding(.horizontal, compact ? 7 : 8)
                .padding(.vertical, 3)
                .background(Color.teal.opacity(0.10), in: Capsule())
            }
            .fixedSize()
            .accessibilityLabel("打开 GitHub commit")
        }
    }

    @ViewBuilder
    private var revertedBadge: some View {
        if isReverted {
            Text("已撤销")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.16), in: Capsule())
                .fixedSize()
        }
    }

    private var previewToolbar: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                previewModeControl
                Spacer(minLength: 8)
                applyButton
                undoButton
                copyButton
            }
            WrappingHStack(horizontalSpacing: 8, verticalSpacing: 7) {
                previewModeControl
                applyButton
                undoButton
                copyButton
            }
        }
    }

    @ViewBuilder
    private var previewModeControl: some View {
        if canDiff {
            Picker("", selection: $showDiff) {
                Text("新内容").tag(false)
                Text("Diff").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(maxWidth: isCompact ? 170 : nil)
            .fixedSize(horizontal: !isCompact, vertical: true)
            .accessibilityLabel("写入预览模式")
        } else {
            Text("新内容(\(write.newContent.count) 字)")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
    }

    @ViewBuilder
    private var applyButton: some View {
        if canApply, let onApply {
            Button {
                onApply()
            } label: {
                Label("应用", systemImage: "checkmark.circle.fill")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .help("确认后写入 workspace 磁盘")
        }
    }

    @ViewBuilder
    private var undoButton: some View {
        if canUndo, let onUndo {
            Button(role: .destructive) {
                onUndo()
            } label: {
                Label("撤销", systemImage: "arrow.uturn.backward")
                    .font(.caption2.weight(.semibold))
                    .lineLimit(1)
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .help(write.action == .update ? "把文件还原到本轮修改前的内容" : "删除本轮新建的文件")
        }
    }

    private var copyButton: some View {
        Button {
            Platform.copyText(write.newContent)
            withAnimation { copied = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation { copied = false }
            }
        } label: {
            Label(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc")
                .font(.caption2)
                .foregroundStyle(copied ? .green : .secondary)
                .lineLimit(1)
        }
        .buttonStyle(.borderless)
        .fixedSize()
    }

    @ViewBuilder
    private var diffView: some View {
        let lines = TextDiff.diff(old: write.oldContent ?? "", new: write.newContent)
        let stats = TextDiff.stats(lines)
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Text("+\(stats.added)").foregroundStyle(.green)
                Text("−\(stats.removed)").foregroundStyle(.red)
            }
            .font(.caption2.weight(.bold).monospacedDigit())
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(lines) { line in
                        Text((prefix(line.kind)) + line.text)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(color(line.kind))
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8).padding(.vertical, 1)
                            .background(bg(line.kind))
                            .textSelection(.enabled)
                    }
                }
                .padding(.vertical, 4)
            }
            .frame(maxHeight: 240)
            .background(Color.platformTextBackground.opacity(0.5),
                        in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        }
    }

    private func prefix(_ k: TextDiff.Kind) -> String {
        switch k {
        case .equal:  return "  "
        case .insert: return "+ "
        case .delete: return "- "
        }
    }
    private func color(_ k: TextDiff.Kind) -> Color {
        switch k {
        case .equal:  return .secondary
        case .insert: return .green
        case .delete: return .red
        }
    }
    private func bg(_ k: TextDiff.Kind) -> Color {
        switch k {
        case .equal:  return .clear
        case .insert: return Color.green.opacity(0.10)
        case .delete: return Color.red.opacity(0.10)
        }
    }

    private var statusIcon: String {
        if isPending && write.success { return "clock.fill" }
        if !write.success { return "exclamationmark.triangle.fill" }
        switch write.action {
        case .create:  return "plus.square.fill"
        case .update:  return "pencil.tip.crop.circle.fill"
        case .skipped: return "minus.circle.fill"
        }
    }
    private var statusColor: Color {
        if isPending && write.success { return .orange }
        if !write.success { return .red }
        switch write.action {
        case .create:  return .green
        case .update:  return Color.accentColor
        case .skipped: return .orange
        }
    }
    private var actionLabel: String {
        if isPending { return "pending" }
        switch write.action {
        case .create:  return "create"
        case .update:  return "update"
        case .skipped: return "skipped"
        }
    }
    private var actionBadge: some View {
        Text(actionLabel)
            .font(.caption2.weight(.bold))
            .foregroundStyle(statusColor)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(statusColor.opacity(0.14), in: Capsule())
    }
}

/// Chair 综合块（金色边框 + 王冠）。Council 显示"综合",Compare 显示"裁判"。
struct ChairSummaryCard: View {
    let config: ProviderConfig
    /// nil = 正在生成（用 liveState 渲染），text = 完成的文本
    let text: String?
    let error: String?
    /// 流式中的 live state（非 nil 时优先显示）
    let liveText: String?
    let isStreaming: Bool
        /// 角色身份。.chair = "主席 · 综合"; .judge = "裁判 · 裁判"; .summary = "总结 · 汇总"; .moderator = "主持 · 评审"
    var role: Role = .chair
    /// 失败时的重试回调。nil 表示不显示重试按钮(例如 live 阶段)。
    var onRetry: (() -> Void)? = nil
    /// 正在重试 — UI 显示加载态。
    var isRetrying: Bool = false
    /// 思考过程(live 传 liveState.reasoning,历史传 turn.reasoningByProvider[id])。
    var reasoning: String? = nil
    /// token 用量(可选,用于成本角标)。
    var tokenUsage: TurnTokenUsage? = nil
    /// 本轮引用来源(footer Sources 小药丸)。
    var sources: [SourceRef] = []
    /// 本轮知识库引用来源(句级溯源)。
    var knowledgeSources: [KnowledgeSourceRef] = []
    /// 「换模型」候选 + 回调(空 / nil = 不显示)。
    var regenerateProviders: [ProviderConfig] = []
    var onRegenerate: ((UUID) -> Void)? = nil

    @State private var copied = false
    @State private var imageCopied = false
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。窄聊天列里 Chair / Judge 卡片走紧凑间距。
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    /// 最终可朗读 / 复制的文本(历史 text 或流式 liveText)。
    private var shownText: String { (text ?? liveText) ?? "" }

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

    private var cardCorner: CGFloat { isCompact ? 18 : 20 }

    enum Role {
        case chair, judge, summary, moderator
        var prefix: String {
            switch self {
            case .chair: return "主席"
            case .judge: return "裁判"
            case .summary: return "总结"
            case .moderator: return "主持"
            }
        }
        var badge: String {
            switch self {
            case .chair: return "综合"
            case .judge: return "裁判"
            case .summary: return "汇总"
            case .moderator: return "评审"
            }
        }
        var streamingHint: String {
            switch self {
            case .chair: return "综合中"
            case .judge: return "评判中"
            case .summary: return "汇总中"
            case .moderator: return "主持总结中"
            }
        }
        var icon: String {
            switch self {
            case .chair: return "crown.fill"
            case .judge: return "scale.3d"
            case .summary: return "list.bullet.rectangle.fill"
            case .moderator: return "person.2.wave.2.fill"
            }
        }
        var tint: Color {
            switch self {
            case .chair, .judge: return .orange
            case .summary: return .teal
            case .moderator: return .indigo
            }
        }
    }

    private var crownRibbonGradient: LinearGradient {
        LinearGradient(
            colors: [role.tint.opacity(0.95), role.tint.opacity(0.55), role.tint.opacity(0.18)],
            startPoint: .leading,
            endPoint: .trailing
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // 顶部精致渐变冠标条：强化全宽综合/裁判卡与普通参赛模型面板的视觉收束层级。
            Rectangle()
                .fill(crownRibbonGradient)
                .frame(height: isCompact ? 4 : 5)

            VStack(alignment: .leading, spacing: isCompact ? 11 : 14) {
                chairHeader

                Rectangle()
                    .fill(
                        LinearGradient(
                            colors: [role.tint.opacity(0.28), Color.primary.opacity(0.06)],
                            startPoint: .leading,
                            endPoint: .trailing
                        )
                    )
                    .frame(height: 1)

                if let reasoning, !reasoning.isEmpty {
                    ReasoningDisclosure(reasoning: reasoning, streaming: isStreaming, tint: role.tint)
                }

                content
                    .frame(maxWidth: .infinity, alignment: .leading)

                if !isStreaming, error == nil, !shownText.isEmpty {
                    Rectangle()
                        .fill(Color.primary.opacity(0.06))
                        .frame(height: 1)
                    chairFooter
                }
            }
            .padding(.horizontal, isCompact ? 13 : 18)
            .padding(.vertical, isCompact ? 13 : 16)
        }
        .frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                role.tint.opacity(0.15),
                                role.tint.opacity(0.04),
                                Color.platformControlBackground.opacity(0.26)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .clipShape(RoundedRectangle(cornerRadius: cardCorner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [role.tint.opacity(0.46), role.tint.opacity(0.20)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.25
                )
        }
        .shadow(color: role.tint.opacity(0.11), radius: 22, x: 0, y: 10)
    }

    private var chairHeader: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: isCompact ? 10 : 12) {
                chairIdentity
                Spacer(minLength: 8)
                chairHeaderTrailing
            }
            VStack(alignment: .leading, spacing: 8) {
                chairIdentity
                if hasHeaderTrailing {
                    HStack(spacing: 8) {
                        chairHeaderTrailing
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }

    private var hasHeaderTrailing: Bool {
        isStreaming || (tokenUsage.map { $0.input > 0 || $0.output > 0 } ?? false)
    }

    private var chairIdentity: some View {
        HStack(spacing: isCompact ? 10 : 12) {
            ZStack {
                RoundedRectangle(cornerRadius: isCompact ? 12 : 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [role.tint, role.tint.opacity(0.58)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: role.icon)
                    .foregroundStyle(.white)
                    .font(.system(size: isCompact ? 14 : 16, weight: .bold))
            }
            .frame(width: isCompact ? 36 : 40, height: isCompact ? 36 : 40)
            .overlay {
                RoundedRectangle(cornerRadius: isCompact ? 12 : 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.36), lineWidth: 1)
            }
            .shadow(color: role.tint.opacity(0.24), radius: 12, x: 0, y: 6)

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text("\(role.prefix) · \(config.displayName)")
                        .font(.system(.subheadline, design: .rounded).weight(.bold))
                        .lineLimit(1)
                    Text(role.badge)
                        .font(.caption2.weight(.heavy))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(
                            LinearGradient(
                                colors: [role.tint.opacity(0.92), role.tint.opacity(0.68)],
                                startPoint: .leading,
                                endPoint: .trailing
                            ),
                            in: Capsule()
                        )
                        .fixedSize()
                }
                Text(config.model)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private var chairHeaderTrailing: some View {
        HStack(spacing: 8) {
            if let tokenUsage, tokenUsage.input > 0 || tokenUsage.output > 0 {
                TokenCostPill(usage: tokenUsage, model: config.model, providerKind: config.kind)
            }
            if isStreaming {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(role.streamingHint)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(role.tint)
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(role.tint.opacity(0.11), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(role.tint.opacity(0.20), lineWidth: 1)
                }
            }
        }
        .fixedSize()
    }

    /// 综合 / 总结 卡的操作栏:朗读 / 图片(复制) / 复制 + Sources。
    private var chairFooterDensity: AnswerFooterLayout.Density {
        AnswerFooterLayout.density(
            panelColumnWidth: 0,
            chatColumnWidth: chatColumnWidth,
            isCompactEnvironment: isCompact
        )
    }

    private var chairFooter: some View {
        let hSpacing = AnswerFooterLayout.horizontalSpacing(for: chairFooterDensity)
        let vSpacing = AnswerFooterLayout.verticalSpacing(for: chairFooterDensity)
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: hSpacing) {
                if !sources.isEmpty { FooterSourcesChipSlot(sources: sources, density: chairFooterDensity) }
                Spacer(minLength: 6)
                chairFooterActions
            }
            WrappingHStack(horizontalSpacing: hSpacing, verticalSpacing: vSpacing) {
                if !sources.isEmpty { FooterSourcesChipSlot(sources: sources, density: chairFooterDensity) }
                chairFooterActions
            }
        }
    }

    @ViewBuilder
    private var chairFooterActions: some View {
        if let onRegenerate, !regenerateProviders.isEmpty {
            Menu {
                ForEach(regenerateProviders) { p in
                    Button("\(p.displayName) · \(p.model)") { onRegenerate(p.id) }
                }
            } label: {
                footerChip("换模型", systemImage: "arrow.triangle.2.circlepath", tint: .secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
        }
        FooterSpeechLeafButton(
            text: shownText,
            activeTint: role.tint,
            density: chairFooterDensity
        )
        FooterFavoriteLeafButton(
            text: shownText,
            providerName: "\(role.prefix) · \(config.displayName)",
            model: config.model,
            density: chairFooterDensity
        )
        Button {
            if AnswerImageExporter.copyToClipboard(providerName: "\(role.prefix) · \(config.displayName)", model: config.model, text: shownText) {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { imageCopied = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.4))
                    withAnimation(.easeInOut(duration: 0.2)) { imageCopied = false }
                }
            }
        } label: {
            footerChip(imageCopied ? "已复制" : "图片", systemImage: imageCopied ? "checkmark" : "photo",
                       tint: imageCopied ? .green : .secondary, isActive: imageCopied)
        }
        .buttonStyle(FooterChipButtonStyle())
        Button {
            Platform.copyText(shownText)
            withAnimation(.spring(response: 0.24, dampingFraction: 0.75)) { copied = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.4))
                withAnimation(.easeInOut(duration: 0.2)) { copied = false }
            }
        } label: {
            footerChip(copied ? "已复制" : "复制", systemImage: copied ? "checkmark" : "doc.on.doc",
                       tint: copied ? .green : .secondary, isActive: copied)
        }
        .buttonStyle(FooterChipButtonStyle())
        if !shownText.isEmpty { QuoteReplyMenu(text: shownText) }
        if !shownText.isEmpty { SaveToDeviceMenu(text: shownText) }
    }

    private func footerChip(_ title: String, systemImage: String, tint: Color, isActive: Bool = false) -> some View {
        FooterActionChip(
            title: title,
            systemImage: systemImage,
            tint: tint,
            isActive: isActive,
            density: chairFooterDensity
        )
    }

    @ViewBuilder
    private var content: some View {
        if let error {
            ResponseErrorDiagnosisCard(
                errorMessage: error,
                tint: role.tint,
                onRetry: onRetry,
                isRetrying: isRetrying
            )
        } else if let liveText, !liveText.isEmpty {
            MarkdownText(text: liveText, streaming: isStreaming)
        } else if isStreaming {
            HStack(spacing: 10) {
                ProgressView()
                    .controlSize(.small)
                Text("正在综合各模型回答...")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(role.tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        } else if let text, !text.isEmpty {
            MarkdownText(text: citationLinkified(text, sources: sources, knowledgeSources: knowledgeSources))
                .knowledgeCitationHost(knowledgeSources)
        }
    }
}

/// Shared outer shell for a complete turn in Council / Compare / Debate modes.
struct ModeTurnCard<Content: View>: View {
    let title: String
    let subtitle: String
    let icon: String
    let tint: Color
    let isLive: Bool
    /// 整轮折叠:nil = 不可折叠;非 nil 时头部显示折叠箭头,collapsed 时只留头部与摘要胶囊。
    var collapsed: Bool = false
    /// 折叠态或头部右侧的轻量元信息胶囊（例如「2 模型 · 已裁决」「3 成员 · 主席综合」）。
    var summaryMeta: String? = nil
    var onToggleCollapse: (() -> Void)? = nil
    private let content: Content
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。窄聊天列里整轮卡片走紧凑圆角和内边距。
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

    private var cardCorner: CGFloat { isCompact ? 22 : 26 }

    init(
        title: String,
        subtitle: String,
        icon: String,
        tint: Color,
        isLive: Bool = false,
        collapsed: Bool = false,
        summaryMeta: String? = nil,
        onToggleCollapse: (() -> Void)? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.title = title
        self.subtitle = subtitle
        self.icon = icon
        self.tint = tint
        self.isLive = isLive
        self.collapsed = collapsed
        self.summaryMeta = summaryMeta
        self.onToggleCollapse = onToggleCollapse
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 12 : 15) {
            turnHeader

            if collapsed {
                collapsedSummaryPill
            } else {
                content
            }
        }
        .padding(isCompact ? 12 : 17)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(isLive ? 0.13 : 0.08), Color.platformControlBackground.opacity(0.30), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay {
            RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                .strokeBorder(tint.opacity(isLive ? 0.30 : (collapsed ? 0.22 : 0.15)), lineWidth: 1)
        }
        .shadow(color: tint.opacity(isLive ? 0.11 : 0.06), radius: 24, x: 0, y: 12)
    }

    private var turnHeader: some View {
        HStack(spacing: isCompact ? 9 : 11) {
            if let onToggleCollapse {
                Button { onToggleCollapse() } label: {
                    Image(systemName: collapsed ? "chevron.right" : "chevron.down")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(tint)
                        // iOS 上点击范围补到 44 点，图标大小不变。
                        .frame(width: TapTarget.iconSide, height: TapTarget.iconSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(collapsed ? "展开本轮" : "折叠本轮")
            }
            ZStack {
                RoundedRectangle(cornerRadius: isCompact ? 12 : 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.88), tint.opacity(0.46)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: icon)
                    .font(.system(size: isCompact ? 14 : 15, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: isCompact ? 34 : 38, height: isCompact ? 34 : 38)
            .overlay {
                RoundedRectangle(cornerRadius: isCompact ? 12 : 14, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
            }
            .shadow(color: tint.opacity(0.16), radius: 12, x: 0, y: 6)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(.headline, design: .rounded).weight(.bold))
                    .lineLimit(1)
                if !collapsed, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(isCompact ? 2 : 1)
                        .truncationMode(.tail)
                }
            }
            .layoutPriority(1)
            Spacer(minLength: isCompact ? 6 : 10)
            if isLive {
                HStack(spacing: 6) {
                    ProgressView()
                        .controlSize(.small)
                    Text(ConversationChromeCopy.liveBadge)
                }
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(tint.opacity(0.11), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(tint.opacity(0.20), lineWidth: 1)
                }
                .fixedSize()
            } else if let summaryMeta, !summaryMeta.isEmpty, !isCompact || collapsed {
                Text(summaryMeta)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(tint.opacity(0.10), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 1)
                    }
                    .fixedSize()
            }
        }
    }

    @ViewBuilder
    private var collapsedSummaryPill: some View {
        let previewText = subtitle.isEmpty ? "(已折叠)" : subtitle
        let bodyRow = HStack(spacing: 8) {
            Label("已折叠", systemImage: "rectangle.compress.vertical")
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(tint.opacity(0.12), in: Capsule())
                .fixedSize()
            Text(previewText)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(isCompact ? 2 : 1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if onToggleCollapse != nil {
                Text("展开")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(tint)
                    .fixedSize()
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color.platformControlBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }

        if let onToggleCollapse {
            Button(action: onToggleCollapse) {
                bodyRow
                    .frame(minHeight: TapTarget.chipHeight)
                    .contentShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("展开本轮摘要：\(previewText)")
        } else {
            bodyRow
        }
    }
}

private struct PanelColumnWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// 多模型网格中单个面板的估算列宽（0 表示非网格内或首帧尚未测得）。
    var panelColumnWidth: CGFloat {
        get { self[PanelColumnWidthKey.self] }
        set { self[PanelColumnWidthKey.self] = newValue }
    }
}

/// Multi-model panels should fill available width, then wrap instead of overflowing horizontally.
struct AdaptivePanelGrid<Content: View>: View {
    /// 「每行显示几个面板」设置 key(设置 ▸ 性能)。0 = 自动按宽度;>=1 = 固定列数。
    static var panelsPerRowKey: String { "kown.panelsPerRow.v1" }
    /// 与 GridItem.flexible(minimum:) 对齐的列宽下限。固定列数时用它按实测宽度封顶,
    /// 避免 Duo 内屏被侧栏吃掉宽度后仍硬塞更多列。
    nonisolated static var panelMinimumWidth: CGFloat { 220 }
    /// iPhone Duo 7.6" 内屏（626–890pt）及中等双栏宽度下，自动升级为 2 列并排对照的默认阈值。
    /// 560pt 搭配 20pt 中央折痕间距，每列约 270pt，兼顾可读性与双列对比体验。
    nonisolated static var duoDualColumnMinWidth: CGFloat { 560 }
    /// 双列模式下中央折痕呼吸间距（gutter spacing）的分档值。
    nonisolated static var compactDualColumnCreaseGutter: CGFloat { 20 }
    nonisolated static var dualColumnCreaseGutter: CGFloat { 22 }
    nonisolated static var wideDualColumnCreaseGutter: CGFloat { 24 }

    /// 解析后的网格度量：列数、列间距（双列时含中央折痕呼吸间距）、行间距与估算单列宽度。
    struct GridMetrics: Equatable, Sendable {
        let columnCount: Int
        let columnSpacing: CGFloat
        let rowSpacing: CGFloat
        let estimatedColumnWidth: CGFloat
        let usesDualColumnCreaseGutter: Bool
    }

    var minColumnWidth: CGFloat = 540
    /// 自动档允许升级到 2 列对照的最小宽度（nil 或 <= 0 表示仅按 minColumnWidth 计算）。
    var dualColumnThreshold: CGFloat = AdaptivePanelGrid.duoDualColumnMinWidth
    var spacing: CGFloat = 14
    /// 可选显式双列中央间距覆盖；nil 表示按宽度自动采用折痕呼吸间距。
    var creaseGutterSpacing: CGFloat? = nil
    /// 实际面板数。自动模式下用它给列数封顶 —— 否则宽屏会算出比面板还多的列,
    /// 多出来的空列让面板「占不满整宽」(Compare 永远 2 张时尤其明显)。
    var count: Int? = nil
    private let content: Content

    /// 首帧尚未完成几何测量时，用 `chatColumnWidth` 估算网格可用宽度时扣除的典型水平边距。
    nonisolated static var fallbackHorizontalInset: CGFloat { 32 }

    /// 解析当前有效网格可用宽度：优先采用实测 `measuredWidth`；首帧尚未测得（<= 0）且父级已注入 `chatColumnWidth` 时，
    /// 直接按 `max(0, chatColumnWidth - fallbackInset)` 估算，消除 Duo 7.6" 内屏滚动历史会话时首帧「1 列 → 2 列」高度跳变。
    nonisolated static func effectiveWidth(
        measuredWidth: CGFloat,
        chatColumnWidth: CGFloat,
        fallbackInset: CGFloat = fallbackHorizontalInset
    ) -> CGFloat {
        if measuredWidth.isFinite, measuredWidth > 0 {
            return measuredWidth
        }
        if chatColumnWidth.isFinite, chatColumnWidth > 0 {
            return max(0, chatColumnWidth - max(0, fallbackInset))
        }
        return 0
    }

    /// 用户在设置里选的每行面板数。0(默认)= 自动按宽度铺(历史行为)。
    @AppStorage("kown.panelsPerRow.v1") private var panelsPerRow: Int = 0
    /// 测得的可用宽度(经 onGeometryChange 上报),用于自动模式算列数。
    /// 背景 GeometryReader 在 Duo 上会一直报 0，旋转后也不会更新，所以改用 onGeometryChange。
    @State private var measuredWidth: CGFloat = 0
    /// 父级注入的聊天列实测宽度：用于首帧 `measuredWidth == 0` 时的零跳变宽度预估。
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    /// RootView / DuoPreviewStage 注入的视口度量（`kown.duoViewport` 命名坐标空间）。
    @Environment(\.duoViewportMetrics) private var viewportMetrics
    /// iPhone Duo 形态上下文：仅 7.6" 内屏展开态启用物理折痕感知排布。
    @Environment(\.duoLayoutContext) private var duoContext
    /// 网格在 `kown.duoViewport` 命名坐标空间中的实测外框（用于换算物理折痕的本地位置）。
    @State private var gridFrameInViewport: CGRect = .zero

    init(
        minColumnWidth: CGFloat = 540,
        dualColumnThreshold: CGFloat = AdaptivePanelGrid.duoDualColumnMinWidth,
        spacing: CGFloat = 14,
        creaseGutterSpacing: CGFloat? = nil,
        count: Int? = nil,
        @ViewBuilder content: () -> Content
    ) {
        self.minColumnWidth = minColumnWidth
        self.dualColumnThreshold = dualColumnThreshold
        self.spacing = spacing
        self.creaseGutterSpacing = creaseGutterSpacing
        self.count = count
        self.content = content()
    }

    /// 按测得宽度和列宽下限,算出当前聊天列最多能放下几列。宽度未知时返回 1。
    nonisolated static func maxColumnsFitting(
        width: CGFloat,
        spacing: CGFloat,
        minimumColumnWidth: CGFloat = panelMinimumWidth
    ) -> Int {
        guard width > 0 else { return 1 }
        return max(1, Int((width + spacing) / (minimumColumnWidth + spacing)))
    }

    /// 计算水平列间距：双列模式在足够宽时放大中央折痕呼吸间距，单列或 3 列以上保持基础间距。
    nonisolated static func resolvedColumnSpacing(
        columnCount: Int,
        measuredWidth: CGFloat,
        baseSpacing: CGFloat,
        creaseGutterOverride: CGFloat? = nil
    ) -> CGFloat {
        guard columnCount == 2, measuredWidth > 0 else { return baseSpacing }
        let ideal: CGFloat
        if let creaseGutterOverride {
            ideal = max(baseSpacing, creaseGutterOverride)
        } else if measuredWidth >= 720 {
            ideal = max(baseSpacing, wideDualColumnCreaseGutter)
        } else if measuredWidth >= 620 {
            ideal = max(baseSpacing, dualColumnCreaseGutter)
        } else if measuredWidth >= 520 {
            ideal = max(baseSpacing, compactDualColumnCreaseGutter)
        } else {
            ideal = baseSpacing
        }
        // 确保扩大中央折痕间距后，每列仍不低于 220pt 下限。
        let maxSafeGutter = max(baseSpacing, measuredWidth - panelMinimumWidth * 2)
        return min(ideal, maxSafeGutter)
    }

    /// 解析实际列数（保持既有 5 参数签名与纯 minColumnWidth 语义兼容）。
    /// 自动档仍按 minColumnWidth 计算,再按面板数封顶,保持原有换列行为。
    /// 固定档继续尊重用户的 panelsPerRow,但要用实测宽度和 220pt 下限封顶,
    /// 否则 Duo 内屏在侧栏占宽后会把多列回答挤扁。
    /// 宽度尚未测到时固定档也先单列,与自动档一致,避免 Duo 上报 0 时仍按用户多列排。
    nonisolated static func resolvedColumnCount(
        panelsPerRow: Int,
        measuredWidth: CGFloat,
        minColumnWidth: CGFloat,
        spacing: CGFloat,
        panelCount: Int?
    ) -> Int {
        if panelsPerRow >= 1 {
            let requested = max(1, panelsPerRow)
            // 宽度为 0 时不能保留多列请求,先单列,测到后再封顶。
            guard measuredWidth > 0 else { return 1 }
            return min(requested, maxColumnsFitting(width: measuredWidth, spacing: spacing))
        }

        let byWidth: Int
        if measuredWidth > 0 {
            byWidth = max(1, Int((measuredWidth + spacing) / (minColumnWidth + spacing)))
        } else {
            byWidth = 1   // 首帧还没测到宽度,先单列,测到后立刻回流
        }
        if let panelCount, panelCount > 0 { return min(byWidth, panelCount) }
        return byWidth
    }

    /// Duo 适配版列数解析：
    /// - 桌面宽屏（>= 2*minColumnWidth+spacing）完全沿用 minColumnWidth 档位，不会挤成过窄的 3~4 列；
    /// - Duo 内屏 regular / 中等双栏宽度（>= dualColumnThreshold，如 560–900pt）自动升级为舒适的 2 列并排；
    /// - 固定档依然按 220pt 下限封顶，单面板自动收束为 1 列。
    nonisolated static func resolvedColumnCount(
        panelsPerRow: Int,
        measuredWidth: CGFloat,
        minColumnWidth: CGFloat,
        dualColumnThreshold: CGFloat,
        spacing: CGFloat,
        creaseGutterOverride: CGFloat? = nil,
        panelCount: Int?
    ) -> Int {
        if panelsPerRow >= 1 {
            return resolvedColumnCount(
                panelsPerRow: panelsPerRow,
                measuredWidth: measuredWidth,
                minColumnWidth: minColumnWidth,
                spacing: spacing,
                panelCount: panelCount
            )
        }
        guard measuredWidth > 0 else { return 1 }

        var byWidth = max(1, Int((measuredWidth + spacing) / (minColumnWidth + spacing)))
        if byWidth == 1, dualColumnThreshold > 0, measuredWidth >= dualColumnThreshold {
            let gutter = resolvedColumnSpacing(
                columnCount: 2,
                measuredWidth: measuredWidth,
                baseSpacing: spacing,
                creaseGutterOverride: creaseGutterOverride
            )
            if measuredWidth >= panelMinimumWidth * 2 + gutter {
                byWidth = 2
            }
        }
        if let panelCount, panelCount > 0 { return min(byWidth, panelCount) }
        return byWidth
    }

    /// 一次性解析列数、折痕列间距、行间距和单列估算宽度。
    nonisolated static func resolvedMetrics(
        panelsPerRow: Int,
        measuredWidth: CGFloat,
        minColumnWidth: CGFloat = 540,
        dualColumnThreshold: CGFloat = duoDualColumnMinWidth,
        spacing: CGFloat = 14,
        creaseGutterOverride: CGFloat? = nil,
        panelCount: Int? = nil,
        chatColumnWidth: CGFloat = 0
    ) -> GridMetrics {
        let resolvedWidth = effectiveWidth(
            measuredWidth: measuredWidth,
            chatColumnWidth: chatColumnWidth
        )
        let cols = resolvedColumnCount(
            panelsPerRow: panelsPerRow,
            measuredWidth: resolvedWidth,
            minColumnWidth: minColumnWidth,
            dualColumnThreshold: dualColumnThreshold,
            spacing: spacing,
            creaseGutterOverride: creaseGutterOverride,
            panelCount: panelCount
        )
        let colSpacing = resolvedColumnSpacing(
            columnCount: cols,
            measuredWidth: resolvedWidth,
            baseSpacing: spacing,
            creaseGutterOverride: creaseGutterOverride
        )
        let estimatedWidth: CGFloat
        if resolvedWidth > 0 {
            let totalGutter = CGFloat(max(0, cols - 1)) * colSpacing
            estimatedWidth = max(0, (resolvedWidth - totalGutter) / CGFloat(max(1, cols)))
        } else {
            estimatedWidth = 0
        }
        return GridMetrics(
            columnCount: cols,
            columnSpacing: colSpacing,
            rowSpacing: spacing,
            estimatedColumnWidth: estimatedWidth,
            usesDualColumnCreaseGutter: cols == 2 && colSpacing > spacing
        )
    }

    private var resolvedGridMetrics: GridMetrics {
        Self.resolvedMetrics(
            panelsPerRow: panelsPerRow,
            measuredWidth: measuredWidth,
            minColumnWidth: minColumnWidth,
            dualColumnThreshold: dualColumnThreshold,
            spacing: spacing,
            creaseGutterOverride: creaseGutterSpacing,
            panelCount: count,
            chatColumnWidth: chatColumnWidth
        )
    }

    /// flexible 均分填满整宽;minimum 给下限,双列时使用中央折痕呼吸间距（保留给外部兼容调用）。
    private func columns(for metrics: GridMetrics) -> [GridItem] {
        Array(
            repeating: GridItem(
                .flexible(minimum: Self.panelMinimumWidth),
                spacing: metrics.columnSpacing,
                alignment: .top
            ),
            count: max(1, metrics.columnCount)
        )
    }

    /// 当前视图实际采用的折痕感知排布计划。
    private var resolvedHingePlan: HingeLayoutPlan {
        let base = resolvedGridMetrics
        guard InlineGlanceLayout.appliesHingeAlignment(
            isInnerUnfolded: duoContext.isInnerUnfolded,
            isSimulatedPreview: duoContext.isSimulatedPreview
        ) else {
            return .standard(base)
        }
        let full = viewportMetrics.fullViewportRect(from: gridFrameInViewport)
        let gridWidth = full.width > 0 ? full.width : Self.effectiveWidth(measuredWidth: measuredWidth, chatColumnWidth: chatColumnWidth)
        return Self.hingeLayoutPlan(
            base: base,
            gridWidth: gridWidth,
            gridMinXInViewport: full.width > 0 ? full.minX : .nan,
            viewportSize: viewportMetrics.size,
            isInnerUnfolded: true,
            panelsPerRow: panelsPerRow
        )
    }

    var body: some View {
        let plan = resolvedHingePlan
        PanelGridRowLayout(
            columnCount: plan.columnCount,
            columnWidths: plan.columnWidths,
            columnSpacing: plan.columnSpacing,
            rowSpacing: plan.rowSpacing,
            equalizesRowHeights: plan.columnCount >= 2
        ) {
            content
        }
        .environment(\.panelColumnWidth, plan.estimatedColumnWidth)
        .padding(.leading, plan.leadingInset)
        .padding(.trailing, plan.trailingInset)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        // 与 RootView 测量窗口宽度同一做法：直接读当前视图在 kown.duoViewport 命名坐标空间的外框，折叠和旋转后也会更新；
        // 宽度变化超过 1pt 或水平位置变化超过 0.5pt 才写入状态，避免亚像素波动触发无效回流。
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .named(iPhoneDuoSpec.viewportCoordinateSpaceName))
        } action: { frame in
            guard frame.width.isFinite, frame.width > 0 else { return }
            if abs(measuredWidth - frame.width) > 1 {
                measuredWidth = frame.width
            }
            if abs(gridFrameInViewport.width - frame.width) > 1 || abs(gridFrameInViewport.minX - frame.minX) > 0.5 {
                gridFrameInViewport = frame
            }
        }
    }
}

// MARK: - 物理折痕感知排布

/// `AdaptivePanelGrid` / 速览 2×2 宫格在 iPhone Duo 7.6" 内屏上的折痕感知排布计划。
struct HingeLayoutPlan: Equatable, Sendable {
    enum Kind: Equatable, Sendable {
        /// 沿用既有按宽度均分的列数与间距。
        case standard
        /// 669×951 旋转竖屏：物理折痕为水平线，不再切成 2×270pt 窄列，改为单列满宽。
        case portraitFoldSingleColumn
        /// 951×669 书本展开：两列精确列宽，使 24pt 中缝骑在物理折痕上。
        case hingeAlignedColumns
        /// 折痕贴近网格左/右边缘：补安全内边距让卡片边框离开折痕区。
        case hingeSafeInsets
        /// 侧栏展开后折痕穿过卡片且无法双列对齐：保留均分列宽（不额外挤压正文）。
        case hingeCrossesCard
    }

    let kind: Kind
    let columnCount: Int
    /// 精确列宽（空 = 按可用宽度均分）。
    let columnWidths: [CGFloat]
    let columnSpacing: CGFloat
    let rowSpacing: CGFloat
    let leadingInset: CGFloat
    let trailingInset: CGFloat
    let estimatedColumnWidth: CGFloat
    /// 物理折痕中线在网格本地坐标中的 X（未知时为 nil）。
    let localHingeMidX: CGFloat?

    init(
        kind: Kind,
        columnCount: Int,
        columnWidths: [CGFloat],
        columnSpacing: CGFloat,
        rowSpacing: CGFloat,
        leadingInset: CGFloat,
        trailingInset: CGFloat,
        estimatedColumnWidth: CGFloat,
        localHingeMidX: CGFloat?
    ) {
        self.kind = kind
        self.columnCount = columnCount
        self.columnWidths = columnWidths
        self.columnSpacing = columnSpacing
        self.rowSpacing = rowSpacing
        self.leadingInset = leadingInset
        self.trailingInset = trailingInset
        self.estimatedColumnWidth = estimatedColumnWidth
        self.localHingeMidX = localHingeMidX
    }

    static func standard<Content: View>(_ base: AdaptivePanelGrid<Content>.GridMetrics, localHingeMidX: CGFloat? = nil, kind: Kind = .standard) -> HingeLayoutPlan {
        HingeLayoutPlan(
            kind: kind,
            columnCount: max(1, base.columnCount),
            columnWidths: [],
            columnSpacing: base.columnSpacing,
            rowSpacing: base.rowSpacing,
            leadingInset: 0,
            trailingInset: 0,
            estimatedColumnWidth: base.estimatedColumnWidth,
            localHingeMidX: localHingeMidX
        )
    }
}

extension AdaptivePanelGrid {
    /// 物理折痕安全区半宽（`[hingeMidX - 12, hingeMidX + 12]`，与 `iPhoneDuoSpec.innerHingeSafeGutter` 对齐）。
    nonisolated static var hingeSafeHalfWidth: CGFloat { iPhoneDuoSpec.innerHingeSafeGutter / 2 }
    /// 折痕对齐双列时每列的最小可读宽度。
    nonisolated static var hingeMinimumReadableColumnWidth: CGFloat { 250 }
    /// 竖屏旋转态单列退化只适用于总宽 < 900pt 的 Duo 内屏（不影响 iPad 等更宽竖屏）。
    nonisolated static var portraitFoldMaxViewportWidth: CGFloat { 900 }
    /// 折痕距网格边缘不足该距离时补安全内边距。
    nonisolated static var hingeEdgeProximity: CGFloat { 24 }

    /// 计算物理折痕感知排布（纯函数，便于单测）：
    /// - 视口 `height >= width` 且宽 < 900pt（669×951 旋转态，折痕为水平线）：自动档双列退化为单列满宽；
    /// - 视口 `width > height`（951×669 书本展开态，折痕为 `hingeMidX = width * 0.5`）：换算 `localHingeMidX = hingeMidX - gridMinX`，
    ///   两列都满足最小可读宽度时输出精确列宽 `[localHingeMidX - 12, gridWidth - (localHingeMidX + 12)]` + 24pt 中缝；
    /// - 折痕贴近网格左右边缘时补安全内边距；折痕穿过卡片且无法对齐时保留均分列宽。
    nonisolated static func hingeLayoutPlan(
        base: GridMetrics,
        gridWidth: CGFloat,
        gridMinXInViewport: CGFloat,
        viewportSize: CGSize,
        isInnerUnfolded: Bool,
        panelsPerRow: Int = 0,
        allowsPortraitSingleColumn: Bool = true,
        minimumReadableColumnWidth: CGFloat = hingeMinimumReadableColumnWidth
    ) -> HingeLayoutPlan {
        let standard = HingeLayoutPlan.standard(base)
        guard isInnerUnfolded,
              gridWidth.isFinite, gridWidth > 0,
              viewportSize.width.isFinite, viewportSize.height.isFinite,
              viewportSize.width > 0, viewportSize.height > 0 else {
            return standard
        }

        // 1. 669×951 旋转竖屏：折痕横向，左右窄列只剩无效竖缝。
        if viewportSize.height >= viewportSize.width {
            guard allowsPortraitSingleColumn,
                  viewportSize.width < portraitFoldMaxViewportWidth,
                  base.columnCount == 2,
                  panelsPerRow == 0 else {
                return standard
            }
            return HingeLayoutPlan(
                kind: .portraitFoldSingleColumn,
                columnCount: 1,
                columnWidths: [],
                columnSpacing: base.rowSpacing,
                rowSpacing: base.rowSpacing,
                leadingInset: 0,
                trailingInset: 0,
                estimatedColumnWidth: gridWidth,
                localHingeMidX: nil
            )
        }

        // 2. 951×669 书本展开：物理折痕为视口水平中线。
        guard gridMinXInViewport.isFinite else { return standard }
        let half = hingeSafeHalfWidth
        let hingeMidX = viewportSize.width * 0.5
        let local = hingeMidX - gridMinXInViewport

        if base.columnCount == 2 {
            let leftCol = (local - half).rounded(.down)
            let rightCol = (gridWidth - (local + half)).rounded(.down)
            if leftCol >= minimumReadableColumnWidth, rightCol >= minimumReadableColumnWidth {
                return HingeLayoutPlan(
                    kind: .hingeAlignedColumns,
                    columnCount: 2,
                    columnWidths: [leftCol, rightCol],
                    columnSpacing: half * 2,
                    rowSpacing: base.rowSpacing,
                    leadingInset: 0,
                    trailingInset: 0,
                    estimatedColumnWidth: min(leftCol, rightCol),
                    localHingeMidX: local
                )
            }
        }

        // 3. 折痕贴近网格左右边缘：补安全内边距，让卡片描边离开折痕安全区。
        let proximity = hingeEdgeProximity
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
        if local > -half, local <= proximity {
            leading = min(proximity + half, max(0, local + half))
        }
        if local >= gridWidth - proximity, local < gridWidth + half {
            trailing = min(proximity + half, max(0, gridWidth - (local - half)))
        }
        if leading > 0 || trailing > 0 {
            let cols = max(1, base.columnCount)
            let usable = max(0, gridWidth - leading - trailing - CGFloat(cols - 1) * base.columnSpacing)
            return HingeLayoutPlan(
                kind: .hingeSafeInsets,
                columnCount: cols,
                columnWidths: [],
                columnSpacing: base.columnSpacing,
                rowSpacing: base.rowSpacing,
                leadingInset: leading,
                trailingInset: trailing,
                estimatedColumnWidth: usable / CGFloat(cols),
                localHingeMidX: local
            )
        }

        if local > proximity, local < gridWidth - proximity {
            return HingeLayoutPlan.standard(base, localHingeMidX: local, kind: .hingeCrossesCard)
        }
        return HingeLayoutPlan.standard(base, localHingeMidX: local)
    }

    /// 折痕对齐双列计划对应的精确 `GridItem`：`[.fixed(leftCol) spacing 24, .fixed(rightCol) spacing 0]`；其余计划返回 nil。
    nonisolated static func hingeAlignedGridItems(for plan: HingeLayoutPlan, alignment: Alignment = .top) -> [GridItem]? {
        guard plan.kind == .hingeAlignedColumns, plan.columnWidths.count == 2 else { return nil }
        return [
            GridItem(.fixed(plan.columnWidths[0]), spacing: plan.columnSpacing, alignment: alignment),
            GridItem(.fixed(plan.columnWidths[1]), spacing: 0, alignment: alignment)
        ]
    }
}

/// 多模型面板行布局：按列宽（精确或均分）逐行排布，并把同一行内短卡的提议高度撑齐到行内最高卡，
/// 让声明了 `maxHeight: .infinity` 的回答卡背景框自动等高、底栏贴底，消除双列短卡下方大面积悬空断裂感。
struct PanelGridRowLayout: Layout {
    let columnCount: Int
    let columnWidths: [CGFloat]
    let columnSpacing: CGFloat
    let rowSpacing: CGFloat
    let equalizesRowHeights: Bool

    init(
        columnCount: Int,
        columnWidths: [CGFloat] = [],
        columnSpacing: CGFloat,
        rowSpacing: CGFloat,
        equalizesRowHeights: Bool = true
    ) {
        self.columnCount = max(1, columnCount)
        self.columnWidths = columnWidths
        self.columnSpacing = max(0, columnSpacing)
        self.rowSpacing = max(0, rowSpacing)
        self.equalizesRowHeights = equalizesRowHeights
    }

    /// 解析每列实际宽度：精确列宽能放进可用宽度时直接采用，否则按可用宽度均分（纯函数，便于单测）。
    static func resolvedColumnWidths(
        totalWidth: CGFloat,
        columnCount: Int,
        columnWidths: [CGFloat],
        columnSpacing: CGFloat
    ) -> [CGFloat] {
        let cols = max(1, columnCount)
        let gutters = CGFloat(cols - 1) * columnSpacing
        if columnWidths.count == cols {
            let required = columnWidths.reduce(0, +) + gutters
            if !totalWidth.isFinite || required <= totalWidth + 1 {
                return columnWidths
            }
        }
        let fallback = AdaptivePanelGrid<EmptyView>.panelMinimumWidth
        guard totalWidth.isFinite, totalWidth > 0 else {
            return Array(repeating: fallback, count: cols)
        }
        let each = max(0, (totalWidth - gutters) / CGFloat(cols))
        return Array(repeating: each, count: cols)
    }

    private func rowHeights(widths: [CGFloat], subviews: Subviews) -> [CGFloat] {
        var heights: [CGFloat] = []
        var index = 0
        while index < subviews.count {
            var rowHeight: CGFloat = 0
            for column in 0..<columnCount where index + column < subviews.count {
                let size = subviews[index + column].sizeThatFits(ProposedViewSize(width: widths[column], height: nil))
                rowHeight = max(rowHeight, size.height.isFinite ? size.height : 0)
            }
            heights.append(rowHeight)
            index += columnCount
        }
        return heights
    }

    // 不缓存行高：子卡展开/收起长文时高度会变化，缓存可能导致等高行使用过期高度。
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let widths = Self.resolvedColumnWidths(
            totalWidth: proposal.width ?? .infinity,
            columnCount: columnCount,
            columnWidths: columnWidths,
            columnSpacing: columnSpacing
        )
        let heights = rowHeights(widths: widths, subviews: subviews)
        let totalHeight = heights.reduce(0, +) + CGFloat(max(0, heights.count - 1)) * rowSpacing
        let contentWidth = widths.reduce(0, +) + CGFloat(max(0, columnCount - 1)) * columnSpacing
        let width: CGFloat
        if let proposed = proposal.width, proposed.isFinite {
            width = proposed
        } else {
            width = contentWidth
        }
        return CGSize(width: width, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let widths = Self.resolvedColumnWidths(
            totalWidth: bounds.width,
            columnCount: columnCount,
            columnWidths: columnWidths,
            columnSpacing: columnSpacing
        )
        let heights = rowHeights(widths: widths, subviews: subviews)
        var y = bounds.minY
        var index = 0
        var row = 0
        while index < subviews.count {
            var x = bounds.minX
            let rowHeight = row < heights.count ? heights[row] : 0
            for column in 0..<columnCount where index + column < subviews.count {
                subviews[index + column].place(
                    at: CGPoint(x: x, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(
                        width: widths[column],
                        height: equalizesRowHeights ? rowHeight : nil
                    )
                )
                x += widths[column] + columnSpacing
            }
            y += rowHeight + rowSpacing
            index += columnCount
            row += 1
        }
    }
}

// MARK: - 「全新上下文」截断分隔线

/// 显示在截断点 turn 之后的分隔线:以上轮次不再随请求发送(原文仍可见,只是不进上下文)。
/// 点「撤销」恢复携带完整上下文。各模式的 TurnsView 在 `conversation.contextCutoffTurnID`
/// 对应的轮后面插入本视图。
struct ContextCutoffDivider: View {
    var onUndo: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 10) {
            line
            HStack(spacing: 6) {
                Image(systemName: "scissors")
                    .font(.caption2.weight(.bold))
                Text("以上内容不再随请求发送")
                    .font(.caption.weight(.semibold))
                if let onUndo {
                    Button("撤销", action: onUndo)
                        .buttonStyle(.plain)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.orange)
                        #if os(macOS)
                        .help("撤销截断,恢复携带完整上下文")
                        #endif
                }
            }
            .foregroundStyle(.secondary)
            .fixedSize()
            line
        }
        .padding(.vertical, 2)
        .frame(maxWidth: .infinity)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("上下文截断:以上内容不再随请求发送")
    }

    private var line: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.25))
            .frame(height: 1)
            .frame(maxWidth: .infinity)
    }
}
