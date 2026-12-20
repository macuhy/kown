import SwiftUI

/// Direct / Compare 显示当前选中的 provider,点击可改;Structured / Tournament 只读展示参赛池。
/// Council / Debate 隐藏(用各自的模式内配置,不需要在输入栏上方再选)。
struct ActiveProviderBar: View {
    @Bindable var viewModel: AppViewModel
    var onOpenSettings: (() -> Void)?
    /// 外屏横屏这类矮窗口收紧模型条高度，把首屏让给示例提问。
    var compactChrome: Bool = false
    #if os(iOS)
    /// 模型条左右边距和输入坞一致，避免模型胶囊比下面的输入框更靠里。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    #endif

    var body: some View {
        let mode = viewModel.currentMode
        if mode == .council || mode == .debate {
            EmptyView()
        } else {
            content(mode: mode)
                .padding(.horizontal, outerHorizontalPadding)
                // 矮窗口少留上下边距，模型条不要把第二条示例提问挤进输入坞。
                .padding(.vertical, compactChrome ? 2 : outerVerticalPadding)
                .background {
                    // 模型条底色和下面的输入坞走同一条左右边线，避免这一条比卡片更宽。
                    ZStack(alignment: .bottom) {
                        Rectangle().fill(.thinMaterial)
                        LinearGradient(
                            colors: [mode.kownTint.opacity(0.07), mode.kownSecondaryTint.opacity(0.035), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                        Rectangle()
                            .fill(Color.primary.opacity(0.08))
                            .frame(height: 1)
                    }
                    .padding(.horizontal, outerHorizontalPadding)
                }
        }
    }

    @ViewBuilder
    private func content(mode: ConversationMode) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                label(mode)
                Spacer(minLength: 12)
                chips(mode)
                trailingAction(mode)
            }
            VStack(alignment: .leading, spacing: compactStackSpacing) {
                HStack {
                    label(mode)
                    Spacer(minLength: 8)
                    trailingAction(mode)
                }
                chips(mode)
            }
        }
        .padding(.horizontal, contentHorizontalPadding)
        .padding(.vertical, compactChrome ? 4 : contentVerticalPadding)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [mode.kownTint.opacity(0.12), mode.kownSecondaryTint.opacity(0.05), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(mode.kownTint.opacity(0.20), lineWidth: 1)
        }
    }

    private func label(_ mode: ConversationMode) -> some View {
        HStack(spacing: 9) {
            Image(systemName: mode.symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(mode.kownTint)
                .frame(width: compactChrome ? 22 : 28, height: compactChrome ? 22 : 28)
                .background(mode.kownTint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .strokeBorder(mode.kownTint.opacity(0.20), lineWidth: 1)
                }
            VStack(alignment: .leading, spacing: 1) {
                Text(labelTitle(for: mode))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                #if !os(iOS)
                Text(labelSubtitle(for: mode))
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                #endif
            }
        }
        .fixedSize(horizontal: labelFixedHorizontal, vertical: false)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func chips(_ mode: ConversationMode) -> some View {
        // 只展示本轮真正会回答的模型(Direct = 1,Compare = ≤2,Structured/Tournament = 自动参赛池)。
        // Direct/Compare 的增删 / 换模型走右侧菜单,Structured/Tournament 只读避免误以为能切换。
        let chipList = chipProviders()
        if chipList.isEmpty {
            statusChip("无可用模型", icon: "exclamationmark.triangle.fill", tint: .orange)
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(chipList) { cfg in
                        providerChip(cfg)
                    }
                }
                .padding(.vertical, 1)
            }
            .frame(maxWidth: 520)
        }
    }

    @ViewBuilder
    private func trailingAction(_ mode: ConversationMode) -> some View {
        if chipProviders().isEmpty, let onOpenSettings {
            configureModelButton(mode: mode, action: onOpenSettings)
        } else {
            picker(mode)
        }
    }

    private func configureModelButton(mode: ConversationMode, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 10, weight: .bold))
                Text("配置模型")
                    .font(.caption.weight(.bold))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .background(mode.kownTint, in: Capsule())
            .overlay {
                Capsule().strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help("打开设置并配置可用模型")
        .accessibilityLabel("配置模型")
    }

    /// chip 列表 = 本轮真正会回答的模型(Direct 1 个 / Compare ≤2 个)。
    /// 之前还把其余 enabled 的也一并列出「随手停用」,但在 Direct/Compare 下会让人误以为
    /// 没选中的模型也参与回答 → 困惑。选择交给右侧菜单,这里只反映实际参与的模型。
    private func chipProviders() -> [ProviderConfig] {
        viewModel.providersForCurrentSend().panel
    }

    private func statusChip(_ text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
            Text(text)
                .font(.caption.weight(.semibold))
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 1)
        }
    }

    /// 参与本轮回答的模型 chip(纯展示)。增删 / 换模型走右侧菜单。
    private func providerChip(_ cfg: ProviderConfig) -> some View {
        let tint = cfg.kownTint
        return HStack(spacing: 8) {
            Image(systemName: cfg.kownSymbol)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.13), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                HStack(spacing: 5) {
                    Text(cfg.displayName)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(Color.primary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .frame(maxWidth: providerNameMaxWidth, alignment: .leading)
                    if cfg.isChair { roleBadge("主席", icon: "crown.fill", tint: chairTint) }
                    if cfg.isSummary { roleBadge("总结", icon: "list.bullet.rectangle.fill", tint: summaryTint) }
                }
                #if !os(iOS)
                Text(cfg.model)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                #endif
            }
        }
        .padding(.leading, 6)
        .padding(.trailing, chipTrailingPadding)
        .padding(.vertical, chipVerticalPadding)
        .background { Capsule().fill(tint.opacity(0.10)) }
        .overlay { Capsule().strokeBorder(tint.opacity(0.24), lineWidth: 1) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(cfg.displayName), \(cfg.model)")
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
    private func picker(_ mode: ConversationMode) -> some View {
        if mode == .structured || mode == .tournament {
            readOnlyPickerLabel(mode)
        } else {
            let enabled = viewModel.providers.filter(\.enabled)
            let selected = currentSelectedChoices(mode: mode)
            Menu {
                if enabled.isEmpty {
                    Text("没有启用的 provider — 去设置启用一个")
                } else {
                    ForEach(enabled) { cfg in
                        providerMenuItem(cfg: cfg, mode: mode, selected: selected)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(mode == .compare ? "选择 ≤2" : "切换模型")
                        .font(.caption.weight(.bold))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 10, weight: .bold))
                }
                .foregroundStyle(enabled.isEmpty ? Color.secondary : mode.kownTint)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background((enabled.isEmpty ? Color.secondary : mode.kownTint).opacity(0.11), in: Capsule())
                .overlay {
                    Capsule().strokeBorder((enabled.isEmpty ? Color.secondary : mode.kownTint).opacity(0.22), lineWidth: 1)
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(enabled.isEmpty)
        }
    }

    private func readOnlyPickerLabel(_ mode: ConversationMode) -> some View {
        let enabledCount = chipProviders().count
        let text = mode == .structured ? "自动选择" : "参赛池"
        let detail = enabledCount > 0 ? "\(enabledCount) 个" : "无可用"
        return HStack(spacing: 6) {
            Image(systemName: enabledCount > 0 ? "lock.fill" : "exclamationmark.triangle.fill")
                .font(.system(size: 10, weight: .bold))
            Text(text)
                .font(.caption.weight(.bold))
            Text(detail)
                .font(.caption2.weight(.semibold))
                .monospacedDigit()
        }
        .foregroundStyle(enabledCount > 0 ? mode.kownTint : Color.orange)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background((enabledCount > 0 ? mode.kownTint : Color.orange).opacity(0.11), in: Capsule())
        .overlay {
            Capsule().strokeBorder((enabledCount > 0 ? mode.kownTint : Color.orange).opacity(0.22), lineWidth: 1)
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

    private var outerHorizontalPadding: CGFloat {
        #if os(iOS)
        return AdaptiveLayoutPolicy.phoneContentHorizontalInset(
            compactChrome: AdaptiveLayoutPolicy.usesCompactPhoneChrome(
                horizontal: horizontalSizeClass,
                vertical: verticalSizeClass
            )
        )
        #else
        return 14
        #endif
    }

    private var outerVerticalPadding: CGFloat {
        #if os(iOS)
        return 5
        #else
        return 9
        #endif
    }

    private var contentHorizontalPadding: CGFloat {
        #if os(iOS)
        return 10
        #else
        return 12
        #endif
    }

    private var contentVerticalPadding: CGFloat {
        #if os(iOS)
        return 7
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
        return 8
        #else
        return 10
        #endif
    }

    private var chipVerticalPadding: CGFloat {
        #if os(iOS)
        return 4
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

    private var providerNameMaxWidth: CGFloat {
        #if os(iOS)
        return 132
        #else
        return 190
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
            switch mode {
            case .direct, .translate:
                viewModel.setDirectChoice(providerID: cfg.id, model: model)
            case .compare:
                viewModel.toggleCompareChoice(providerID: cfg.id, model: model)
            case .council, .debate, .structured, .tournament:
                break
            }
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

}
