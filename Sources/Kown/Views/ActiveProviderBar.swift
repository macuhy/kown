import SwiftUI
#if os(iOS)
import UIKit
#endif

/// 模型快捷条（ActiveProviderBar）纯布局与展示策略，保证在 iPhone Duo 内外屏下与下方输入坞严格对齐。
enum ActiveProviderBarLayout {
    /// 左右外边距与 `InputBarView` 走同一套 `DuoComposerDockMetrics`，确保左右边线零像素错位。
    static func outerHorizontalInset(for mode: DuoDockSurfaceMode) -> CGFloat {
        DuoComposerDockMetrics.outerHorizontalInset(for: mode)
    }

    /// 最大内容宽度与 `InputBarView` 完全一致（内屏 760pt，外屏与桌面铺满）。
    static func contentMaxWidth(for mode: DuoDockSurfaceMode) -> CGFloat? {
        DuoComposerDockMetrics.contentMaxWidth(for: mode)
    }

    /// 快捷条卡片圆角，与输入坞圆角同心协调。
    static func cardCornerRadius(for mode: DuoDockSurfaceMode) -> CGFloat {
        switch mode {
        case .outerShortLandscape: return 15
        case .outerCompact: return 17
        case .innerExpanded: return 19
        case .desktop: return 18
        }
    }

    /// 模型名称展示宽度上限。
    static func providerNameMaxWidth(for mode: DuoDockSurfaceMode) -> CGFloat {
        switch mode {
        case .outerShortLandscape: return 112
        case .outerCompact: return 134
        case .innerExpanded: return 176
        case .desktop: return 196
        }
    }

    /// 内屏展开与桌面端在胶囊内展示紧凑模型 ID 副标题；外屏保持单行轻巧。
    static func showsModelSubtitle(for mode: DuoDockSurfaceMode) -> Bool {
        mode == .innerExpanded || mode == .desktop
    }

    /// 快捷切换按钮与配置引导按钮的等效点击高度（iOS 全形态含矮横屏严格保证 ≥ 44pt HIG 热区）。
    static func actionHitTargetHeight(for mode: DuoDockSurfaceMode) -> CGFloat {
        switch mode {
        case .outerShortLandscape, .outerCompact, .innerExpanded:
            return DuoComposerDockMetrics.minimumIOSTapTarget
        case .desktop:
            return 30
        }
    }

    /// 快捷切换按钮的视觉胶囊高度（矮横屏保持 30pt 轻盈，外层热区维持 44pt）。
    static func actionVisualCapsuleHeight(for mode: DuoDockSurfaceMode) -> CGFloat {
        switch mode {
        case .outerShortLandscape: return 30
        case .outerCompact: return 34
        case .innerExpanded: return 36
        case .desktop: return 28
        }
    }

    /// Direct / Compare / Translate 允许直接点击模型胶囊或右侧按钮切换；Structured / Tournament 只读展示参赛池。
    static func allowsQuickSwitching(for mode: ConversationMode) -> Bool {
        switch mode {
        case .direct, .compare, .translate:
            return true
        case .structured, .tournament, .council, .debate:
            return false
        }
    }

    /// 精简冗长模型路径前缀（如 `models/`、`accounts/.../models/`），提升窄屏胶囊可读性。
    static func compactModelSlug(_ model: String, maxCharacters: Int = 26) -> String {
        let trimmed = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let leaf: String
        if let last = trimmed.split(separator: "/").last, !last.isEmpty {
            leaf = String(last)
        } else {
            leaf = trimmed
        }
        guard leaf.count > maxCharacters, maxCharacters > 8 else { return leaf }
        return String(leaf.prefix(maxCharacters - 1)) + "…"
    }

    /// Compare 模式下多模型胶囊的槽位标记（A / B），方便对应下方双栏回答。
    static func compareSlotTag(index: Int, total: Int, mode: ConversationMode) -> String? {
        guard mode == .compare, total >= 2 else { return nil }
        let labels = ["A", "B", "C", "D"]
        return index >= 0 && index < labels.count ? labels[index] : "\(index + 1)"
    }

    /// 模型胶囊的 VoiceOver 无障碍播报文案（含槽位、角色与是否支持直点切换）。
    static func providerChipAccessibilityLabel(
        displayName: String,
        model: String,
        slotTag: String?,
        isChair: Bool = false,
        isSummary: Bool = false,
        interactive: Bool
    ) -> String {
        var parts: [String] = []
        if let slotTag, !slotTag.isEmpty {
            parts.append("槽位 \(slotTag)")
        }
        parts.append(displayName)
        if !model.isEmpty {
            parts.append(compactModelSlug(model))
        }
        if isChair { parts.append("主席") }
        if isSummary { parts.append("总结") }
        if interactive { parts.append("可点击切换") }
        return parts.joined(separator: "，")
    }
}

/// 多模型模式（Council / Debate / Compare / Tournament）在可用模型数 < 2 时的前置准备度状态。
enum MultiModelReadinessState: Equatable, Sendable {
    /// 已就绪（单模型模式，或当前多模型模式已具备 >= 2 个模型）。
    case ready
    /// 尚未启用任何可用模型（0 个）。
    case needsFirstProvider(mode: ConversationMode)
    /// 仅有 1 个模型：引导再添 1 家；Compare 模式若当前唯一厂商目录含 >=2 款模型，附带可一键加入的第二款模型名。
    case singleProvider(mode: ConversationMode, sameVendorSecondModel: String?)
}

/// 多模型准备度评估纯逻辑（无 UI 依赖，方便单元测试覆盖）。
enum MultiModelReadinessPolicy {
    static func isMultiModelMode(_ mode: ConversationMode) -> Bool {
        switch mode {
        case .council, .debate, .compare, .tournament:
            return true
        case .direct, .structured, .translate:
            return false
        }
    }

    static func evaluate(
        mode: ConversationMode,
        panelProviders: [ProviderConfig],
        enabledProviders: [ProviderConfig],
        catalogModelsForProvider: (ProviderConfig) -> [String] = { ProviderModelCatalog.knownModels(for: $0) }
    ) -> MultiModelReadinessState {
        guard isMultiModelMode(mode) else { return .ready }

        if panelProviders.isEmpty {
            return .needsFirstProvider(mode: mode)
        }
        if panelProviders.count == 1 {
            var secondModel: String? = nil
            if mode == .compare,
               enabledProviders.count == 1,
               let sole = enabledProviders.first {
                let currentModel = panelProviders.first?.model ?? sole.model
                let candidates = catalogModelsForProvider(sole)
                secondModel = candidates.first(where: { !$0.isEmpty && $0 != currentModel })
            }
            return .singleProvider(mode: mode, sameVendorSecondModel: secondModel)
        }
        return .ready
    }

    /// Council / Debate 在模型数 < 2 时不再返回 EmptyView，而是展示准备度引导条；>= 2 时继续保持隐藏。
    static func shouldShowBar(
        mode: ConversationMode,
        panelProviders: [ProviderConfig],
        enabledProviders: [ProviderConfig],
        catalogModelsForProvider: (ProviderConfig) -> [String] = { ProviderModelCatalog.knownModels(for: $0) }
    ) -> Bool {
        if mode == .council || mode == .debate {
            return evaluate(
                mode: mode,
                panelProviders: panelProviders,
                enabledProviders: enabledProviders,
                catalogModelsForProvider: catalogModelsForProvider
            ) != .ready
        }
        return true
    }

    static func message(for state: MultiModelReadinessState) -> String? {
        switch state {
        case .ready:
            return nil
        case .needsFirstProvider(let mode):
            return "尚未启用模型，60 秒粘贴 Key 即可开启\(modeDisplayAction(for: mode))"
        case .singleProvider(let mode, let sameVendorSecondModel):
            if mode == .compare, let second = sameVendorSecondModel {
                let slug = ActiveProviderBarLayout.compactModelSlug(second, maxCharacters: 20)
                return "当前仅 1 个模型，可一键加入 \(slug) 开启双模型对比，或再添 1 家厂商"
            }
            return "当前仅 1 个模型，再添 1 家即可开启多模型\(modeDisplayAction(for: mode))"
        }
    }

    private static func modeDisplayAction(for mode: ConversationMode) -> String {
        switch mode {
        case .council:    return "议会"
        case .debate:     return "辩论"
        case .compare:    return "对比"
        case .tournament: return "擂台赛"
        default:          return mode.localizedDisplayName
        }
    }
}

/// Direct / Compare 显示当前选中的 provider,点击可改;Structured / Tournament 只读展示参赛池。
/// Council / Debate 在模型数 >= 2 时隐藏；模型数 < 2 时展示 Duo 自适应准备度引导条。
struct ActiveProviderBar: View {
    @Bindable var viewModel: AppViewModel
    var onOpenSettings: (() -> Void)?
    /// 外屏横屏这类矮窗口收紧模型条高度，把首屏让给示例提问。
    var compactChrome: Bool = false
    #if os(iOS)
    /// 模型条左右边距和输入坞一致，避免模型胶囊比下面的输入框更靠里。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.duoLayoutContext) private var duoContext
    #endif
    /// 切换模型后短暂高亮新选中的胶囊，提供清晰视觉反馈。
    @State private var lastSwitchedProviderID: UUID?
    /// 60 秒粘贴 Key 快速配置向导弹窗。
    @State private var showQuickOnboarding = false
    /// 软键盘在视口底部的真实遮挡高度（外接 / 浮动键盘为 0）。
    @State private var softKeyboardOverlap: CGFloat = 0
    @Environment(\.duoViewportMetrics) private var viewportMetrics

    /// 软键盘弹起且剩余可视高度紧张（如 Duo 内屏横屏 669pt 高）：收敛为单行紧凑模型切换胶囊条。
    private var collapsesForKeyboard: Bool {
        DuoKeyboardDockPolicy.collapsesProviderBar(
            softKeyboardOverlap: softKeyboardOverlap,
            viewportHeight: viewportMetrics.size.height
        )
    }

    /// 矮窗口或软键盘挤压可视高度时统一走紧凑尺寸。
    private var isChromeCompact: Bool {
        compactChrome || collapsesForKeyboard
    }

    var body: some View {
        let mode = viewModel.currentMode
        let dockMode = currentDockMode
        let panel = chipProviders()
        let enabled = viewModel.providers.filter(\.enabled)
        let readiness = MultiModelReadinessPolicy.evaluate(
            mode: mode,
            panelProviders: panel,
            enabledProviders: enabled
        )

        Group {
            if mode == .council || mode == .debate {
                if readiness == .ready {
                    EmptyView()
                } else {
                    multiModelReadinessBar(mode: mode, readiness: readiness, dockMode: dockMode)
                        .frame(maxWidth: ActiveProviderBarLayout.contentMaxWidth(for: dockMode) ?? .infinity)
                        .frame(maxWidth: .infinity)
                        .padding(.horizontal, outerHorizontalPadding)
                        .padding(.top, isChromeCompact ? 3 : outerVerticalPadding)
                        .padding(.bottom, 0)
                }
            } else {
                content(mode: mode, dockMode: dockMode, readiness: readiness)
                    .frame(maxWidth: ActiveProviderBarLayout.contentMaxWidth(for: dockMode) ?? .infinity)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, outerHorizontalPadding)
                    // 与下方 InputBarView 共享 MainContentView 统一底托，去掉重复矩形底纹与双横线，保持紧凑 6–8pt 呼吸间距。
                    .padding(.top, isChromeCompact ? 3 : outerVerticalPadding)
                    .padding(.bottom, 0)
            }
        }
        .sheet(isPresented: $showQuickOnboarding) {
            OnboardingWizardView(
                viewModel: viewModel,
                onOpenSettings: onOpenSettings
            )
        }
        .onReceive(NotificationCenter.default.publisher(for: OnboardingProviderSupport.providersDidQuickConfigureNotification)) { _ in
            let latest = ProviderConfigStore.load()
            if viewModel.providers != latest {
                viewModel.providers = latest
            }
        }
        .readsSoftKeyboardOverlap($softKeyboardOverlap)
        .kownEraseToAnyView()
    }

    @ViewBuilder
    private func content(
        mode: ConversationMode,
        dockMode: DuoDockSurfaceMode,
        readiness: MultiModelReadinessState
    ) -> some View {
        let cardRadius = ActiveProviderBarLayout.cardCornerRadius(for: dockMode)
        let chipsKey = chipProviders().map { "\($0.id.uuidString):\($0.model)" }.joined(separator: ",")
        VStack(alignment: .leading, spacing: isChromeCompact ? 5 : 7) {
            if collapsesForKeyboard {
                // 软键盘挤压可视高度：去掉模式标签，只留单行模型胶囊 + 切换按钮，把垂直高度还给对比区。
                HStack(alignment: .center, spacing: 8) {
                    chips(mode, dockMode: dockMode)
                    trailingAction(mode, dockMode: dockMode)
                }
                .accessibilityIdentifier("kown.providerBar.keyboardCompact")
            } else {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .center, spacing: 10) {
                    label(mode, dockMode: dockMode)
                    Spacer(minLength: 8)
                    chips(mode, dockMode: dockMode)
                    trailingAction(mode, dockMode: dockMode)
                }
                VStack(alignment: .leading, spacing: compactStackSpacing) {
                    HStack(alignment: .center, spacing: 8) {
                        label(mode, dockMode: dockMode)
                        Spacer(minLength: 8)
                        trailingAction(mode, dockMode: dockMode)
                    }
                    chips(mode, dockMode: dockMode)
                }
            }
            }
            if !collapsesForKeyboard, case .singleProvider(_, let sameVendorSecondModel) = readiness {
                inlineSingleProviderReadinessStrip(
                    mode: mode,
                    readiness: readiness,
                    sameVendorSecondModel: sameVendorSecondModel,
                    dockMode: dockMode
                )
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.spring(response: 0.28, dampingFraction: 0.82), value: chipsKey)
        .padding(.horizontal, contentHorizontalPadding)
        .padding(.vertical, isChromeCompact ? 4 : contentVerticalPadding)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(Color.platformTextBackground.opacity(dockMode == .innerExpanded ? 0.36 : 0.28))
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [mode.kownTint.opacity(0.11), mode.kownSecondaryTint.opacity(0.045), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [mode.kownTint.opacity(0.28), mode.kownSecondaryTint.opacity(0.14)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(
            color: mode.kownTint.opacity(dockMode == .innerExpanded ? 0.09 : 0.05),
            radius: dockMode == .innerExpanded ? 10 : 6,
            x: 0,
            y: 3
        )
    }

    private func label(_ mode: ConversationMode, dockMode: DuoDockSurfaceMode) -> some View {
        HStack(spacing: 8) {
            Image(systemName: mode.symbol)
                .font(.system(size: isChromeCompact ? 11 : 13, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: isChromeCompact ? 22 : 28, height: isChromeCompact ? 22 : 28)
                .background(
                    LinearGradient(
                        colors: [mode.kownTint, mode.kownSecondaryTint],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: RoundedRectangle(cornerRadius: isChromeCompact ? 7 : 9, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: isChromeCompact ? 7 : 9, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.26), lineWidth: 1)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(labelTitle(for: mode))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                if dockMode == .desktop {
                    Text(labelSubtitle(for: mode))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .fixedSize(horizontal: labelFixedHorizontal, vertical: false)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func chips(_ mode: ConversationMode, dockMode: DuoDockSurfaceMode) -> some View {
        // 只展示本轮真正会回答的模型(Direct = 1,Compare = ≤2,Structured/Tournament = 自动参赛池)。
        // Direct/Compare/Translate 允许直接点胶囊或右侧按钮换模型;Structured/Tournament 只读展示参赛池。
        let chipList = chipProviders()
        if chipList.isEmpty {
            emptyModelStatusChip(mode: mode, dockMode: dockMode)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(chipList.enumerated()), id: \.element.id) { index, cfg in
                        let slotTag = ActiveProviderBarLayout.compareSlotTag(
                            index: index,
                            total: chipList.count,
                            mode: mode
                        )
                        if ActiveProviderBarLayout.allowsQuickSwitching(for: mode) {
                            Menu {
                                providerPickerMenuContent(mode: mode)
                            } label: {
                                providerChip(
                                    cfg,
                                    dockMode: dockMode,
                                    slotTag: slotTag,
                                    interactive: true
                                )
                            }
                            .menuStyle(.borderlessButton)
                            .menuIndicator(.hidden)
                            .buttonStyle(ProviderBarPressStyle())
                            .transition(.scale(scale: 0.92).combined(with: .opacity))
                        } else {
                            providerChip(
                                cfg,
                                dockMode: dockMode,
                                slotTag: slotTag,
                                interactive: false
                            )
                            .transition(.scale(scale: 0.92).combined(with: .opacity))
                        }
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: dockMode == .desktop ? 520 : .infinity, alignment: .leading)
        }
    }

    @ViewBuilder
    private func trailingAction(_ mode: ConversationMode, dockMode: DuoDockSurfaceMode) -> some View {
        if chipProviders().isEmpty {
            HStack(spacing: 6) {
                quickConfigureButton(mode: mode, dockMode: dockMode, title: "60 秒快配")
                if let onOpenSettings {
                    configureModelButton(mode: mode, dockMode: dockMode, action: onOpenSettings)
                }
            }
        } else {
            picker(mode, dockMode: dockMode)
        }
    }

    /// Council / Debate 在可用模型数 < 2 时展示的 Duo 自适应准备度引导条。
    private func multiModelReadinessBar(
        mode: ConversationMode,
        readiness: MultiModelReadinessState,
        dockMode: DuoDockSurfaceMode
    ) -> some View {
        let cardRadius = ActiveProviderBarLayout.cardCornerRadius(for: dockMode)
        let isZero = (readiness == .needsFirstProvider(mode: mode))
        let accent: Color = isZero ? .orange : mode.kownTint
        let guidanceText = MultiModelReadinessPolicy.message(for: readiness) ?? ""

        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 10) {
                readinessHeaderRow(
                    icon: isZero ? "exclamationmark.triangle.fill" : "person.2.badge.plus",
                    accent: accent,
                    text: guidanceText
                )
                Spacer(minLength: 6)
                readinessActionButtons(mode: mode, isZero: isZero, dockMode: dockMode)
            }
            VStack(alignment: .leading, spacing: 7) {
                readinessHeaderRow(
                    icon: isZero ? "exclamationmark.triangle.fill" : "person.2.badge.plus",
                    accent: accent,
                    text: guidanceText
                )
                readinessActionButtons(mode: mode, isZero: isZero, dockMode: dockMode)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, contentHorizontalPadding)
        .padding(.vertical, isChromeCompact ? 5 : contentVerticalPadding)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [accent.opacity(0.12), mode.kownSecondaryTint.opacity(0.04), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cardRadius, style: .continuous)
                .strokeBorder(accent.opacity(0.30), lineWidth: 1)
        }
        .shadow(
            color: accent.opacity(dockMode == .innerExpanded ? 0.08 : 0.05),
            radius: dockMode == .innerExpanded ? 9 : 6,
            x: 0,
            y: 3
        )
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.activeProviderBar.readinessGuidance")
    }

    private func readinessHeaderRow(icon: String, accent: Color, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: isChromeCompact ? 11 : 12, weight: .bold))
                .foregroundStyle(accent)
                .frame(width: isChromeCompact ? 22 : 26, height: isChromeCompact ? 22 : 26)
                .background(accent.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(text)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func readinessActionButtons(
        mode: ConversationMode,
        isZero: Bool,
        dockMode: DuoDockSurfaceMode
    ) -> some View {
        HStack(spacing: 6) {
            quickConfigureButton(
                mode: mode,
                dockMode: dockMode,
                title: isZero ? "60 秒快配" : "+ 添一家模型"
            )
            if isZero, let onOpenSettings {
                Button(action: onOpenSettings) {
                    Text("设置")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(mode.kownTint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, isChromeCompact ? 5 : 7)
                        .background(mode.kownTint.opacity(0.12), in: Capsule())
                        .overlay(Capsule().strokeBorder(mode.kownTint.opacity(0.24), lineWidth: 1))
                        .frame(minHeight: ActiveProviderBarLayout.actionHitTargetHeight(for: dockMode))
                        .contentShape(Rectangle())
                }
                .buttonStyle(ProviderBarPressStyle())
                .fixedSize()
                .accessibilityLabel("打开设置")
            }
        }
    }

    /// Compare / Tournament 在仅 1 个可用模型时展示的内联准备度提示条（含 Compare 同厂商一键双模型快捷操作）。
    private func inlineSingleProviderReadinessStrip(
        mode: ConversationMode,
        readiness: MultiModelReadinessState,
        sameVendorSecondModel: String?,
        dockMode: DuoDockSurfaceMode
    ) -> some View {
        let hint = MultiModelReadinessPolicy.message(for: readiness) ?? ""
        let hitHeight = ActiveProviderBarLayout.actionHitTargetHeight(for: dockMode)

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(mode.kownTint)
                Text(hint)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                singleProviderInlineActions(
                    mode: mode,
                    sameVendorSecondModel: sameVendorSecondModel,
                    dockMode: dockMode,
                    hitHeight: hitHeight
                )
            }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Image(systemName: "sparkles")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(mode.kownTint)
                    Text(hint)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                singleProviderInlineActions(
                    mode: mode,
                    sameVendorSecondModel: sameVendorSecondModel,
                    dockMode: dockMode,
                    hitHeight: hitHeight
                )
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, isChromeCompact ? 4 : 6)
        .background(mode.kownTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .strokeBorder(mode.kownTint.opacity(0.18), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.activeProviderBar.singleModelHint")
    }

    @ViewBuilder
    private func singleProviderInlineActions(
        mode: ConversationMode,
        sameVendorSecondModel: String?,
        dockMode: DuoDockSurfaceMode,
        hitHeight: CGFloat
    ) -> some View {
        HStack(spacing: 6) {
            if mode == .compare, let secondModel = sameVendorSecondModel {
                let slug = ActiveProviderBarLayout.compactModelSlug(secondModel, maxCharacters: 16)
                Button {
                    enableSameVendorSecondCompareModel(secondModel)
                } label: {
                    Label("对比 \(slug)", systemImage: "plus.rectangle.on.rectangle")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(
                            LinearGradient(
                                colors: [mode.kownTint, mode.kownSecondaryTint],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                        .frame(minHeight: hitHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(ProviderBarPressStyle())
                .fixedSize()
                .accessibilityLabel("一键加入同厂商第二款模型 \(secondModel) 开启双模型对比")
                .accessibilityIdentifier("kown.activeProviderBar.addSameVendorCompareModel")
            }

            Button {
                #if os(iOS)
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                #endif
                showQuickOnboarding = true
            } label: {
                Label("添一家", systemImage: "plus.circle.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(mode.kownTint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .background(mode.kownTint.opacity(0.13), in: Capsule())
                    .overlay(Capsule().strokeBorder(mode.kownTint.opacity(0.26), lineWidth: 1))
                    .frame(minHeight: hitHeight)
                    .contentShape(Rectangle())
            }
            .buttonStyle(ProviderBarPressStyle())
            .fixedSize()
            .accessibilityLabel("60 秒粘贴 Key 添加下一家模型")
        }
    }

    private func quickConfigureButton(
        mode: ConversationMode,
        dockMode: DuoDockSurfaceMode,
        title: String
    ) -> some View {
        let hitHeight = ActiveProviderBarLayout.actionHitTargetHeight(for: dockMode)
        return Button {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            showQuickOnboarding = true
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 11, weight: .bold))
                Text(title)
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 11)
            .padding(.vertical, isChromeCompact ? 5 : 7)
            .background(
                LinearGradient(
                    colors: [mode.kownTint, mode.kownSecondaryTint],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: mode.kownTint.opacity(0.22), radius: 6, x: 0, y: 2)
            .frame(minHeight: hitHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ProviderBarPressStyle())
        .fixedSize()
        .help("打开 60 秒粘贴 Key 快速配置向导")
        .accessibilityLabel(title)
    }

    /// Compare 模式仅启用 1 家厂商时，一键将当前默认模型与该厂商第二款模型组成双模型对比面板。
    private func enableSameVendorSecondCompareModel(_ secondModel: String) {
        guard let sole = viewModel.providers.first(where: \.enabled) else { return }
        #if os(iOS)
        UISelectionFeedbackGenerator().selectionChanged()
        #endif
        withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
            let existing = viewModel.activeModelChoicesForCurrent
            if existing.isEmpty {
                viewModel.toggleCompareChoice(providerID: sole.id, model: sole.model)
                viewModel.toggleCompareChoice(providerID: sole.id, model: secondModel)
            } else if existing.count == 1 {
                let secondChoice = ProviderModelChoice(providerID: sole.id, model: secondModel)
                if existing[0] != secondChoice {
                    viewModel.toggleCompareChoice(providerID: sole.id, model: secondModel)
                }
            }
        }
        triggerSwitchFeedback(for: sole.id)
    }

    /// 无可用模型时的醒目引导胶囊，与右侧「配置模型」主按钮形成清晰的视觉动线。
    private func emptyModelStatusChip(mode: ConversationMode, dockMode: DuoDockSurfaceMode) -> some View {
        HStack(spacing: 7) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(.orange)
                .frame(width: 22, height: 22)
                .background(Color.orange.opacity(0.16), in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text("尚未启用模型")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                if dockMode == .innerExpanded || dockMode == .desktop {
                    Text("启用任意模型后即可发起\(labelTitle(for: mode).replacingOccurrences(of: "模型", with: ""))")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, 11)
        .padding(.vertical, isChromeCompact ? 3 : 5)
        .background {
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color.orange.opacity(0.16), Color.orange.opacity(0.08)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.orange.opacity(0.32), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("尚未启用模型")
    }

    private func configureModelButton(
        mode: ConversationMode,
        dockMode: DuoDockSurfaceMode,
        action: @escaping () -> Void
    ) -> some View {
        let hitHeight = ActiveProviderBarLayout.actionHitTargetHeight(for: dockMode)
        return Button {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            #endif
            action()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11, weight: .bold))
                Text("配置模型")
                    .font(.caption.weight(.bold))
                Image(systemName: "arrow.right")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, isChromeCompact ? 5 : 7)
            .background(
                LinearGradient(
                    colors: [mode.kownTint, mode.kownSecondaryTint],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: mode.kownTint.opacity(0.26), radius: 7, x: 0, y: 3)
            .frame(minHeight: hitHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(ProviderBarPressStyle())
        .fixedSize()
        .help("打开设置并配置可用模型")
        .accessibilityLabel("配置模型")
    }

    /// chip 列表 = 本轮真正会回答的模型(Direct 1 个 / Compare ≤2 个 / Structured & Tournament 参赛池)。
    private func chipProviders() -> [ProviderConfig] {
        viewModel.providersForCurrentSend().panel
    }

    /// 参与本轮回答的模型胶囊：强化厂商主题色徽章与边界辨识度，Direct/Compare/Translate 支持直点切换。
    private func providerChip(
        _ cfg: ProviderConfig,
        dockMode: DuoDockSurfaceMode,
        slotTag: String?,
        interactive: Bool
    ) -> some View {
        let tint = cfg.kownTint
        let isHighlighted = lastSwitchedProviderID == cfg.id
        let showModelSlug = ActiveProviderBarLayout.showsModelSubtitle(for: dockMode)
        let compactSlug = ActiveProviderBarLayout.compactModelSlug(cfg.model)
        let iconSize: CGFloat = isChromeCompact ? 22 : 26
        let cornerRadius: CGFloat = isChromeCompact ? 7 : 9

        return HStack(spacing: 7) {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint, tint.opacity(0.76)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: cfg.kownSymbol)
                    .font(.system(size: isChromeCompact ? 10 : 11, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: iconSize, height: iconSize)
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
            }
            .shadow(color: tint.opacity(0.24), radius: 4, x: 0, y: 1.5)

            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    if let slotTag {
                        Text(slotTag)
                            .font(.system(size: 9, weight: .black, design: .rounded))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 4.5)
                            .padding(.vertical, 1)
                            .background(tint.opacity(0.16), in: Capsule())
                            .overlay(Capsule().strokeBorder(tint.opacity(0.32), lineWidth: 0.75))
                    }
                    Text(cfg.displayName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: ActiveProviderBarLayout.providerNameMaxWidth(for: dockMode), alignment: .leading)
                    if cfg.isChair { roleBadge("主席", icon: "crown.fill", tint: chairTint) }
                    if cfg.isSummary { roleBadge("总结", icon: "list.bullet.rectangle.fill", tint: summaryTint) }
                }
                if showModelSlug, !compactSlug.isEmpty {
                    Text(compactSlug)
                        .font(.system(size: 10, weight: .medium, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            if interactive && dockMode != .outerShortLandscape {
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundStyle(tint.opacity(0.72))
            }
        }
        .padding(.leading, 5)
        .padding(.trailing, chipTrailingPadding)
        .padding(.vertical, isChromeCompact ? 3 : chipVerticalPadding)
        .background {
            ZStack {
                Capsule(style: .continuous)
                    .fill(.ultraThinMaterial)
                Capsule(style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                tint.opacity(isHighlighted ? 0.24 : 0.16),
                                tint.opacity(isHighlighted ? 0.12 : 0.07)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(
                    tint.opacity(isHighlighted ? 0.62 : 0.34),
                    lineWidth: isHighlighted ? 1.5 : 1
                )
        }
        .shadow(
            color: tint.opacity(isHighlighted ? 0.22 : 0.08),
            radius: isHighlighted ? 8 : 3,
            x: 0,
            y: isHighlighted ? 3 : 1
        )
        .scaleEffect(isHighlighted ? 1.02 : 1.0)
        .animation(.spring(response: 0.26, dampingFraction: 0.72), value: isHighlighted)
        .kownEraseToAnyView()
        .accessibilityElement(children: .combine)
        .accessibilityLabel(
            ActiveProviderBarLayout.providerChipAccessibilityLabel(
                displayName: cfg.displayName,
                model: cfg.model,
                slotTag: slotTag,
                isChair: cfg.isChair,
                isSummary: cfg.isSummary,
                interactive: interactive
            )
        )
        .accessibilityHint(interactive ? "点击切换模型" : "")
    }

    /// Chair / Summary 角色小徽标 — 紧凑 capsule,跟 chip 内文对齐。
    private func roleBadge(_ text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 2) {
            Image(systemName: icon)
                .font(.system(size: 8, weight: .bold))
            Text(text)
                .font(.system(size: 9, weight: .bold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(tint.opacity(0.16), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.30), lineWidth: 0.5)
        }
    }

    @ViewBuilder
    private func providerPickerMenuContent(mode: ConversationMode) -> some View {
        let enabled = viewModel.providers.filter(\.enabled)
        let selected = currentSelectedChoices(mode: mode)
        if enabled.isEmpty {
            Text("没有启用的 provider — 去设置启用一个")
        } else {
            ForEach(enabled) { cfg in
                providerMenuItem(cfg: cfg, mode: mode, selected: selected)
            }
        }
    }

    @ViewBuilder
    private func picker(_ mode: ConversationMode, dockMode: DuoDockSurfaceMode) -> some View {
        if mode == .structured || mode == .tournament {
            readOnlyPickerLabel(mode, dockMode: dockMode)
        } else {
            let enabled = viewModel.providers.filter(\.enabled)
            let hitHeight = ActiveProviderBarLayout.actionHitTargetHeight(for: dockMode)
            Menu {
                providerPickerMenuContent(mode: mode)
            } label: {
                HStack(spacing: 5) {
                    Text(mode == .compare ? "选择 ≤2" : "切换模型")
                        .font(.caption.weight(.bold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(enabled.isEmpty ? Color.secondary : mode.kownTint)
                .padding(.horizontal, 11)
                .padding(.vertical, isChromeCompact ? 5 : 7)
                .background(
                    (enabled.isEmpty ? Color.secondary : mode.kownTint).opacity(0.13),
                    in: Capsule()
                )
                .overlay {
                    Capsule().strokeBorder(
                        (enabled.isEmpty ? Color.secondary : mode.kownTint).opacity(0.28),
                        lineWidth: 1
                    )
                }
                .frame(minHeight: hitHeight)
                .contentShape(Rectangle())
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .buttonStyle(ProviderBarPressStyle())
            .fixedSize()
            .disabled(enabled.isEmpty)
        }
    }

    private func readOnlyPickerLabel(_ mode: ConversationMode, dockMode: DuoDockSurfaceMode) -> some View {
        let enabledCount = chipProviders().count
        let text = mode == .structured ? "自动选择" : "参赛池"
        let detail = enabledCount > 0 ? "\(enabledCount) 个" : "无可用"
        let tint = enabledCount > 0 ? mode.kownTint : Color.orange
        let iconName = enabledCount > 0
            ? (mode == .tournament ? "trophy.fill" : "lock.fill")
            : "exclamationmark.triangle.fill"
        return HStack(spacing: 5) {
            Image(systemName: iconName)
                .font(.system(size: 10, weight: .bold))
            Text(text)
                .font(.caption.weight(.bold))
            Text(detail)
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(tint.opacity(0.16), in: Capsule())
        }
        .foregroundStyle(tint)
        .padding(.leading, 10)
        .padding(.trailing, 7)
        .padding(.vertical, isChromeCompact ? 4 : 6)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.26), lineWidth: 1)
        }
        .fixedSize()
        .accessibilityLabel(readOnlyAccessibilityLabel(for: mode, enabledCount: enabledCount))
    }

    private func labelTitle(for mode: ConversationMode) -> String {
        switch mode {
        case .direct: return "对话模型"
        case .compare: return "对比模型"
        case .structured: return "结构化模型"
        case .tournament: return "参赛模型"
        case .council: return "参议模型"
        case .debate: return "辩论模型"
        case .translate: return "翻译模型"
        }
    }

    private func labelSubtitle(for mode: ConversationMode) -> String {
        switch mode {
        case .direct: return "Single responder"
        case .compare: return "Same prompt, two reads"
        case .structured: return "Strict JSON from enabled API models"
        case .tournament: return "Non-CLI players judged in bracket"
        case .council: return "Enabled panel with chair summary"
        case .debate: return "Enabled panel in rebuttal rounds"
        case .translate: return "Single responder, translate/rewrite"
        }
    }

    private func readOnlyAccessibilityLabel(for mode: ConversationMode, enabledCount: Int) -> String {
        switch mode {
        case .structured:
            return "结构化模式自动选择 \(enabledCount) 个可用模型"
        case .tournament:
            return "锦标赛模式参赛池 \(enabledCount) 个可用模型"
        default:
            return "\(labelTitle(for: mode)) \(enabledCount) 个可用模型"
        }
    }

    private var currentDockMode: DuoDockSurfaceMode {
        #if os(iOS)
        let usesCompactPhone = duoContext.isSimulatedPreview
            ? duoContext.isOuterCompact
            : AdaptiveLayoutPolicy.usesCompactPhoneChrome(
                horizontal: horizontalSizeClass,
                vertical: verticalSizeClass
            )
        return DuoComposerDockMetrics.surfaceMode(
            isIOS: true,
            usesCompactPhoneChrome: usesCompactPhone,
            compactChrome: compactChrome
        )
        #else
        return DuoComposerDockMetrics.surfaceMode(
            isIOS: false,
            usesCompactPhoneChrome: false,
            compactChrome: compactChrome
        )
        #endif
    }

    private var outerHorizontalPadding: CGFloat {
        ActiveProviderBarLayout.outerHorizontalInset(for: currentDockMode)
    }

    private var outerVerticalPadding: CGFloat {
        #if os(iOS)
        return currentDockMode == .innerExpanded ? 6 : 5
        #else
        return 9
        #endif
    }

    private var contentHorizontalPadding: CGFloat {
        #if os(iOS)
        return currentDockMode == .innerExpanded ? 12 : 10
        #else
        return 12
        #endif
    }

    private var contentVerticalPadding: CGFloat {
        #if os(iOS)
        return currentDockMode == .innerExpanded ? 8 : 6
        #else
        return 10
        #endif
    }

    private var compactStackSpacing: CGFloat {
        #if os(iOS)
        return 7
        #else
        return 10
        #endif
    }

    private var chipTrailingPadding: CGFloat {
        #if os(iOS)
        return 9
        #else
        return 11
        #endif
    }

    private var chipVerticalPadding: CGFloat {
        #if os(iOS)
        return 5
        #else
        return 6
        #endif
    }

    private var labelFixedHorizontal: Bool {
        #if os(iOS)
        return false
        #else
        return true // pragma: allowlist secret
        #endif
    }

    /// 为单个 provider 生成菜单项 — 已知厂商展开成"厂商 → 模型列表"子菜单,
    /// 未知厂商 / CLI 只列已配置的那一个 model。
    @ViewBuilder
    private func providerMenuItem(cfg: ProviderConfig, mode: ConversationMode, selected: Set<ProviderModelChoice>) -> some View {
        let known = ProviderModelCatalog.knownModels(for: cfg)
        // 已知模型 ∪ 用户当前在设置里硬填的 model(去重)
        let union = uniqueOrdered([cfg.model] + known)
        if union.count <= 1 {
            choiceButton(cfg: cfg, model: cfg.model, mode: mode, selected: selected)
        } else {
            Menu(cfg.displayName) {
                ForEach(union, id: \.self) { model in
                    choiceButton(cfg: cfg, model: model, mode: mode, selected: selected)
                }
            }
        }
    }

    private func choiceButton(cfg: ProviderConfig, model: String, mode: ConversationMode, selected: Set<ProviderModelChoice>) -> some View {
        let choice = ProviderModelChoice(providerID: cfg.id, model: model)
        let isPicked = selected.contains(choice)
        let label = ProviderModelCatalog.knownModels(for: cfg).count <= 1
            ? "\(cfg.displayName) · \(model)"
            : model
        return Button {
            #if os(iOS)
            UISelectionFeedbackGenerator().selectionChanged()
            #endif
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                switch mode {
                case .direct, .translate:
                    viewModel.setDirectChoice(providerID: cfg.id, model: model)
                case .compare:
                    viewModel.toggleCompareChoice(providerID: cfg.id, model: model)
                case .council, .debate, .structured, .tournament:
                    break
                }
            }
            triggerSwitchFeedback(for: cfg.id)
        } label: {
            if isPicked {
                Label(label, systemImage: "checkmark")
            } else {
                Text(label)
            }
        }
    }

    /// 当前真正会被发送的 (provider, model) 组合(用于打勾)。
    private func currentSelectedChoices(mode: ConversationMode) -> Set<ProviderModelChoice> {
        let active = viewModel.activeModelChoicesForCurrent
        if !active.isEmpty { return Set(active) }
        // 回退到 active provider ids(老数据) → 用 provider 的默认 model
        let activeIDs = viewModel.activeProviderIDsForCurrent
        if !activeIDs.isEmpty {
            return Set(activeIDs.compactMap { id in
                viewModel.providers.first(where: { $0.id == id })
                    .map { ProviderModelChoice(providerID: $0.id, model: $0.model) }
            })
        }
        // 完全没选 → 缺省的 first N enabled,各用其默认 model
        let enabled = viewModel.providers.filter(\.enabled)
        let count = mode == .compare ? 2 : (mode == .direct ? 1 : enabled.count)
        return Set(enabled.prefix(count).map { ProviderModelChoice(providerID: $0.id, model: $0.model) })
    }

    private func uniqueOrdered(_ arr: [String]) -> [String] {
        var seen = Set<String>()
        var result: [String] = []
        for item in arr where !item.isEmpty {
            if seen.insert(item).inserted { result.append(item) }
        }
        return result
    }

    /// Chair 角色徽标色（金/橙系，呼应「主席」)。
    private var chairTint: Color { Color(red: 0.84, green: 0.60, blue: 0.13) }

    /// Summary 角色徽标色(青/绿系,呼应 Council 主色)。
    private var summaryTint: Color { Color(red: 0.10, green: 0.62, blue: 0.55) }

    /// 模型切换后的短暂高亮反馈，0.45s 后自然回落。
    private func triggerSwitchFeedback(for providerID: UUID) {
        lastSwitchedProviderID = providerID
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(450))
            if lastSwitchedProviderID == providerID {
                lastSwitchedProviderID = nil
            }
        }
    }
}

/// 模型快捷条点击微缩反馈样式，提供清晰的拇指按压质感。
private struct ProviderBarPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1.0)
            .opacity(configuration.isPressed ? 0.86 : 1.0)
            .animation(.spring(response: 0.20, dampingFraction: 0.74), value: configuration.isPressed)
    }
}
