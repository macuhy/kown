import SwiftUI

/// 空状态示例提问在 Duo 外屏单列与内屏双列之间的网格决策。
enum EmptyStatePromptGridLayout {
    /// 对话列宽达到该阈值且非紧凑/极矮窗口时,示例提问切换为双列均衡网格。
    static let twoColumnMinimumWidth: CGFloat = 500

    static func columnCount(
        availableWidth: CGFloat,
        compactChrome: Bool,
        dense: Bool
    ) -> Int {
        guard !compactChrome, !dense else { return 1 }
        guard availableWidth.isFinite, availableWidth >= twoColumnMinimumWidth else { return 1 }
        return 2
    }
}

/// iOS / Duo 空会话页「60 秒粘贴 Key 快速配置」快捷入口形态决策（确保 0 模型时矮屏/横屏也不会丢失入口）。
enum EmptyStateQuickOnboardingStyle: Equatable, Sendable {
    case hidden
    case compactStrip
    case prominentCard
}

enum EmptyStateQuickOnboardingPolicy {
    static func style(
        enabledProvidersCount: Int,
        isCompactLayout: Bool,
        isDenseLayout: Bool,
        hidesHero: Bool
    ) -> EmptyStateQuickOnboardingStyle {
        guard enabledProvidersCount <= 0 else { return .hidden }
        if isCompactLayout || isDenseLayout || hidesHero {
            return .compactStrip
        }
        return .prominentCard
    }
}

/// 示例提问与场景芯片的触控按压反馈样式:轻缩放 + 微亮反馈,让空状态首屏交互更跟手。
private struct EmptyStateCardPressStyle: ButtonStyle {
    let tint: Color

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.975 : 1)
            .brightness(configuration.isPressed ? 0.03 : 0)
            .animation(.spring(response: 0.20, dampingFraction: 0.78), value: configuration.isPressed)
    }
}

/// 空会话页上收到稳定宿主（`MainContentView` / `RootView.iOSSheets`）的弹窗路由，
/// 避免新轮次到达或模式切换销毁 `EmptyStateCard` 时把正在填写的向导/小程序表单闪退。
enum EmptyStateModalRoute: Identifiable {
    case onboardingWizard
    case storePreviewStage
    case miniAppForm(Persona)

    var id: String {
        switch self {
        case .onboardingWizard: return "empty-state-onboarding-wizard"
        case .storePreviewStage: return "empty-state-store-preview-stage"
        case .miniAppForm(let bot): return "empty-state-mini-app-\(bot.id.uuidString)"
        }
    }
}

/// 空会话页在 `dense` 介绍卡与非 `dense` 介绍卡下的预览舞台入口槽位决策（纯值逻辑，杜绝 520..<760pt 盲区）。
enum EmptyStateHeroPreviewSlot: Equatable, Sendable {
    /// 标题行尾部 44pt 图标按钮（极矮 < 520pt）。
    case headerIcon
    /// 介绍卡内单行精巧胶囊（520..<760pt，含 dense 短介绍卡）。
    case inlineCapsule
    /// 介绍卡内完整大入口卡片（>= 760pt 或高度未知）。
    case fullCard
}

extension EmptyStateLayout {
    /// 无论介绍卡是否处于 `dense` 态，任意高度都保证返回一个明确渲染的入口槽位，彻底消除 520..<760pt 盲区。
    static func heroStorePreviewSlot(availableHeight: CGFloat, dense: Bool) -> EmptyStateHeroPreviewSlot {
        switch storePreviewStageEntryStyle(availableHeight: availableHeight) {
        case .icon:
            return .headerIcon
        case .capsule:
            return .inlineCapsule
        case .card:
            return dense ? .inlineCapsule : .fullCard
        }
    }
}

/// 预设「场景」:一键用某个模式 + 系统提示开聊(代码审查 / 写作 / 头脑风暴等)。
struct ScenarioTemplate: Identifiable, Hashable {
    let id: String
    let name: String
    let icon: String
    let mode: ConversationMode
    let systemPrompt: String

    static let builtIn: [ScenarioTemplate] = [
        .init(id: "code-review", name: "代码审查", icon: "checkmark.shield.fill", mode: .direct,
              systemPrompt: "你是资深软件工程师。审查我贴出的代码:指出 bug、安全与性能风险、可读性问题,并给出改进后的完整代码与简要理由。"),
        .init(id: "writing", name: "写作润色", icon: "pencil.line", mode: .direct,
              systemPrompt: "你是专业的中文写作编辑。润色我给的文字,使其更清晰、流畅、专业,保留原意与语气;先给修改版,再用要点说明改了什么。"),
        .init(id: "brainstorm", name: "头脑风暴", icon: "lightbulb.fill", mode: .council,
              systemPrompt: "你是富有创造力的头脑风暴伙伴。围绕我的主题尽量发散出多样、具体、可执行的点子,并对每个点子用一句话点评优劣。"),
        .init(id: "tutor", name: "学习讲解", icon: "graduationcap.fill", mode: .direct,
              systemPrompt: "你是耐心的老师。用通俗的例子由浅入深讲解我问的概念,适当类比,最后出一道小练习帮我检验理解。"),
        .init(id: "decision", name: "决策分析", icon: "scalemass.fill", mode: .council,
              systemPrompt: "帮我做决策。先澄清目标与约束,列出可选方案及各自利弊与关键权衡,最后给出有明确理由的建议。"),
        .init(id: "translate", name: "翻译", icon: "character.book.closed.fill", mode: .translate,
              systemPrompt: "你是专业译者。在中英之间准确、自然地翻译我给的内容,保留语气、格式与专业术语;只输出译文,必要处可加简短注释。"),
    ]
}

struct EmptyStateCard: View {
    let mode: ConversationMode
    let providers: [ProviderConfig]
    let onOpenSettings: () -> Void
    /// 点击示例提问时回调,调用方负责新建会话并填入/发送(默认空实现,老调用方无需改动)
    var onUseSamplePrompt: (String) -> Void = { _ in }
    /// 点击场景模板时回调(默认空实现)。
    var onUseScenario: (ScenarioTemplate) -> Void = { _ in }
    /// 父视图测到的可用高度。0 表示还没测到，iOS 先保持原来的高窗口排版。
    var availableHeight: CGFloat = 0
    /// 可选外部传入的 Persona 列表（缺省自动读取本地 PersonaStore）。
    var personas: [Persona]? = nil
    /// 可选透传 AppViewModel 给「60 秒粘贴 Key 向导」，缺省为 nil 以保持所有既有调用点零改动。
    var viewModel: AppViewModel? = nil
    /// 可选由外层稳定宿主接管 3 个弹窗，避免新轮次到达销毁空会话页时闪退；未传时退回本地 Sheet 兜底。
    var onPresentOnboardingWizard: (() -> Void)? = nil
    var onPresentStorePreviewStage: (() -> Void)? = nil
    var onPresentMiniAppForm: ((Persona) -> Void)? = nil
    @State private var showOnboardingWizard = false
    @State private var showStorePreviewStage = false
    @State private var formLaunchBot: Persona? = nil
    @State private var localPersonaStore = PersonaStore()
    @State private var localRefreshedProviders: [ProviderConfig]? = nil
    @Environment(\.colorScheme) private var colorScheme
    #if os(iOS)
    /// 和模式栏、输入坞用同一套左右边距，卡片外沿才不会一边宽一边窄。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.duoLayoutContext) private var duoContext
    #endif

    private var effectiveProviders: [ProviderConfig] {
        if let viewModel {
            return viewModel.providers
        }
        return localRefreshedProviders ?? providers
    }
    private var enabledProviders: [ProviderConfig] { effectiveProviders.filter(\.enabled) }
    private var modeTint: Color { mode.kownTint }
    private var miniAppBots: [Persona] {
        (personas ?? localPersonaStore.personas).filter { $0.hasMiniAppForm || $0.pinnedToSidebar }
    }

    /// 覆盖不同模式典型用法的示例提问(对比 / 头脑风暴 / 代码 / 决策等)
    private var samplePrompts: [String] {
        switch mode {
        case .council:
            return [
                "帮我头脑风暴一个面向开发者的副业产品,列 5 个方向并各给一句话理由",
                "对比 PostgreSQL、MongoDB、SQLite 在中小型项目里的取舍",
                "用 Swift 写一个带重试和超时的异步网络请求封装",
                "我想三个月内提升英语口语,请给一份可执行的周计划",
                "评审这段产品文案,指出问题并给出改写版本"
            ]
        case .direct:
            return [
                "解释一下 Swift 的 async/await 和 GCD 有什么区别",
                "帮我把这段需求拆成可执行的开发任务清单",
                "写一个 Python 脚本,批量重命名目录下的图片文件",
                "帮我润色这封求职邮件,语气专业且简洁"
            ]
        case .compare:
            return [
                "对比 SwiftUI 和 UIKit,分别适合什么场景",
                "对比 REST 和 GraphQL 的优缺点,给出选型建议",
                "对比远程办公和坐班对团队协作的影响",
                "对比三种缓存策略:本地缓存、Redis、CDN"
            ]
        case .debate:
            return [
                "辩一辩:创业初期应该先做 MVP 还是先打磨完整体验",
                "辩一辩:大型项目该用单体架构还是微服务",
                "辩一辩:团队是否值得为了类型安全全面迁移到 TypeScript",
                "辩一辩:AI 编程助手会让初级工程师更强还是更弱"
            ]
        case .structured:
            return [
                "评估 SwiftUI 作为跨平台 UI 框架的优缺点并打分",
                "从这段文字里抽取人物、地点、时间等实体",
                "把「上线一个待办 App」拆解成可执行步骤",
                "分析这条用户评论的情感倾向"
            ]
        case .tournament:
            return [
                "写一首关于秋天的现代诗,让各家比拼谁写得更好",
                "用一句话解释什么是闭包,看哪家讲得最清楚",
                "给「程序员的一天」写一个 100 字微小说,擂台决出冠军",
                "设计一个 App 启动页的文案,各家 PK 选最佳"
            ]
        case .translate:
            return [
                "把这段产品介绍翻译成地道英文",
                "Translate this paragraph into natural Simplified Chinese",
                "帮我把这封邮件翻成日语,语气礼貌得体",
                "润色这段中文,让它更流畅自然(开启润色)"
            ]
        }
    }

    var body: some View {
        Group {
            #if os(iOS)
            mobileBody
            #else
            VStack(spacing: 22) {
                Spacer(minLength: 12)

                heroCard
                    .frame(maxWidth: 760)

                if enabledProviders.isEmpty {
                    quickOnboardingBanner
                        .frame(maxWidth: 920)
                }

                if !miniAppBots.isEmpty {
                    miniAppBotsCard
                        .frame(maxWidth: 920)
                }

                scenarioCard
                    .frame(maxWidth: 920)

                samplePromptCard
                    .frame(maxWidth: 920)

                cardGrid
                    .frame(maxWidth: 920)

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            #endif
        }
        .sheet(isPresented: $showOnboardingWizard, onDismiss: {
            refreshLocalProviders()
        }) {
            OnboardingWizardView(
                viewModel: viewModel,
                onOpenSettings: onOpenSettings,
                onCompleted: {
                    refreshLocalProviders()
                }
            )
            #if os(iOS)
            .presentationDetents([.large])
            .presentationSizing(.page)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(.regularMaterial)
            .presentationContentInteraction(.scrolls)
            #endif
        }
        .onChange(of: providers) { _, _ in
            localRefreshedProviders = nil
        }
        .onReceive(NotificationCenter.default.publisher(for: OnboardingProviderSupport.providersDidQuickConfigureNotification)) { _ in
            refreshLocalProviders()
        }
        .kownEraseToAnyView()
        .sheet(item: $formLaunchBot) { bot in
            MiniAppFormLauncherView(persona: bot) { assembled in
                applyMiniAppLaunch(bot: bot, assembledPrompt: assembled)
            }
            #if os(iOS)
            .presentationDetents([.large])
            .presentationSizing(.page)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(.regularMaterial)
            .presentationContentInteraction(.scrolls)
            #endif
        }
        .sheet(isPresented: $showStorePreviewStage) {
            StorePreviewStageView(
                onAskQuestion: { question in
                    onUseSamplePrompt(question)
                }
            )
            #if os(iOS)
            .presentationDetents([.large])
            .presentationSizing(.page)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(.regularMaterial)
            .presentationContentInteraction(.scrolls)
            #endif
        }
        .kownEraseToAnyView()
    }

    private func triggerOnboardingWizard() {
        if let onPresentOnboardingWizard {
            onPresentOnboardingWizard()
        } else {
            showOnboardingWizard = true
        }
    }

    private func triggerStorePreviewStage() {
        if let onPresentStorePreviewStage {
            onPresentStorePreviewStage()
        } else {
            showStorePreviewStage = true
        }
    }

    private func triggerMiniAppForm(for bot: Persona) {
        if let onPresentMiniAppForm {
            onPresentMiniAppForm(bot)
        } else {
            formLaunchBot = bot
        }
    }

    private func refreshLocalProviders() {
        let latest = ProviderConfigStore.load()
        if let viewModel {
            if viewModel.providers != latest {
                viewModel.providers = latest
            }
            localRefreshedProviders = nil
        } else {
            localRefreshedProviders = latest
        }
    }

    private func applyMiniAppLaunch(bot: Persona, assembledPrompt: String) {
        let scenario = ScenarioTemplate(
            id: bot.id.uuidString,
            name: bot.name,
            icon: bot.iconIsSystemSymbol ? bot.icon : "sparkles",
            mode: bot.preferredMode ?? mode,
            systemPrompt: bot.systemPrompt
        )
        onUseScenario(scenario)
        if !assembledPrompt.isEmpty {
            onUseSamplePrompt(assembledPrompt)
        }
    }

    private var quickOnboardingBanner: some View {
        HStack(spacing: 14) {
            Image(systemName: "bolt.shield.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(
                    LinearGradient(colors: [modeTint, Color.orange], startPoint: .topLeading, endPoint: .bottomTrailing),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 3) {
                Text("还没有可用模型？60 秒粘贴一把 API Key 即刻开聊")
                    .font(.subheadline.weight(.bold))
                Text("自动识别 Anthropic / Gemini / OpenRouter / OpenAI / DeepSeek / 智谱 / Kimi / 通义，也支持 Apple 端侧零密钥启用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            Button {
                triggerOnboardingWizard()
            } label: {
                Label("60 秒快配向导", systemImage: "wand.and.stars")
                    .font(.caption.weight(.bold))
            }
            .buttonStyle(.borderedProminent)
            .tint(modeTint)
            .accessibilityLabel("打开 60 秒快配向导")
            .accessibilityHint("粘贴 API Key 自动识别厂商或一键启用 Apple 端侧模型")
            .accessibilityIdentifier("kown.emptyState.quickOnboarding")
        }
        .padding(16)
        .background(cardBackground(tint: .orange, cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
        }
    }

    private var miniAppBotsCard: some View {
        let botTint = PersonaSettingsView.tint
        return VStack(alignment: .leading, spacing: 10) {
            sectionHeader(
                title: "小程序助手 (Mini-App)",
                subtitle: "支持 {{变量}} 结构化填空表单，一键组装提示词开聊",
                icon: "sparkles.rectangle.stack.fill",
                tint: botTint
            )
            FlowLayout(spacing: 8, lineSpacing: 8) {
                ForEach(miniAppBots) { bot in
                    Button {
                        if bot.hasMiniAppForm {
                            triggerMiniAppForm(for: bot)
                        } else {
                            applyMiniAppLaunch(bot: bot, assembledPrompt: bot.starterPrompts.first ?? "")
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if bot.icon.isEmpty || bot.iconIsSystemSymbol {
                                Image(systemName: bot.icon.isEmpty ? "theatermasks" : bot.icon)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(botTint)
                            } else {
                                Text(bot.icon)
                                    .font(.caption)
                            }
                            Text(bot.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if bot.hasMiniAppForm {
                                Image(systemName: "list.bullet.rectangle.portrait")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(botTint)
                            }
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        #if os(iOS)
                        .frame(minHeight: 44)
                        #endif
                        .background(botTint.opacity(0.11), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(botTint.opacity(0.24), lineWidth: 1)
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(EmptyStateCardPressStyle(tint: botTint))
                    .accessibilityLabel("小程序助手：\(bot.name)")
                    .accessibilityHint(bot.hasMiniAppForm ? "轻点打开结构化填空表单" : "轻点使用该助手开启对话")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint: botTint.opacity(0.85), cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(botTint.opacity(0.16), lineWidth: 1)
        }
    }

    #if os(iOS)
    /// 矮窗口才收紧间距并把示例提问提前；高度为 0 时继续走原来的高窗口排版。
    private var usesShortWindowLayout: Bool {
        EmptyStateLayout.usesShortWindowOrder(availableHeight: availableHeight)
    }

    /// 外屏横屏这类更矮的窗口，介绍卡再收一层，让示例提问留在输入坞上方。
    private var usesDenseShortWindow: Bool {
        EmptyStateLayout.usesDenseShortWindow(availableHeight: availableHeight)
    }

    /// 矮窗口的介绍卡收成标题行。普通手机留下说明时，快速开始标题会被输入坞切开。
    private var usesShortHero: Bool {
        EmptyStateLayout.usesShortSplitHero(
            availableHeight: availableHeight,
            compactChrome: usesCompactPhoneChrome
        )
    }

    /// 输入坞变高、滚动区只剩一条缝时，介绍卡先让位给示例提问。
    private var hidesHero: Bool {
        EmptyStateLayout.hidesEmptyStateHero(availableHeight: availableHeight)
    }

    /// 介绍卡收起后滚动区仍放不下标题和两条示例时，标题也让位。
    private var hidesSampleHeader: Bool {
        usesDenseShortWindow && EmptyStateLayout.hidesSamplePromptHeader(availableHeight: availableHeight)
    }

    /// 矮窗口先收起区块说明。说明行占掉的高度，正好会把场景芯片切在输入坞上沿。
    private var hidesSectionSubtitle: Bool {
        EmptyStateLayout.hidesEmptyStateSectionSubtitle(availableHeight: availableHeight)
    }

    /// 模型条抬高输入坞后，快速开始标题会卡在坞的上沿。这时先不画这块，避免半截标题。
    /// 分栏窄列还要把折行后的提示算进去，普通手机竖屏继续用原来的高度线。
    private var hidesQuickStart: Bool {
        EmptyStateLayout.hidesEmptyStateQuickStart(
            availableHeight: availableHeight,
            compactChrome: usesCompactPhoneChrome
        )
    }

    /// 快速开始让位后，模型状态卡仍可能被输入坞切掉标题。矮窗口先不画这块。
    /// 分栏窄列的说明会折行，比普通手机更早收起。
    private var hidesProviderSummary: Bool {
        EmptyStateLayout.hidesEmptyStateProviderSummary(
            availableHeight: availableHeight,
            compactChrome: usesCompactPhoneChrome
        )
    }

    /// 外屏横屏滚动区放不下场景模板时，标题会从输入坞上沿露出来。这时先不画这块。
    private var hidesScenarios: Bool {
        EmptyStateLayout.hidesEmptyStateScenarios(availableHeight: availableHeight)
    }

    /// 空会话页左右边距。和输入框、发送按钮、新建会话落在同一条竖线上。
    private var contentHorizontalInset: CGFloat {
        AdaptiveLayoutPolicy.phoneContentHorizontalInset(
            compactChrome: usesCompactPhoneChrome
        )
    }

    /// 分栏时走宽窗口边距。单栏手机与内置 5.4" 外屏模拟预览对齐紧凑边距（12pt），与顶栏/输入坞保持一致。
    private var usesCompactPhoneChrome: Bool {
        if duoContext.isSimulatedPreview {
            return duoContext.isOuterCompact
        }
        return AdaptiveLayoutPolicy.usesCompactPhoneChrome(
            horizontal: horizontalSizeClass,
            vertical: verticalSizeClass
        )
    }

    /// 分栏时顶部留白和侧栏会话卡片相同。单栏手机仍按窗口高度收紧。
    private var contentTopInset: CGFloat {
        let fallback: CGFloat = usesDenseShortWindow ? 2 : (usesShortWindowLayout ? 4 : 10)
        return AdaptiveLayoutPolicy.splitAlignedContentTopInset(
            compactChrome: usesCompactPhoneChrome,
            fallback: fallback
        )
    }

    private var mobileBody: some View {
        let compact = usesShortWindowLayout
        let dense = usesDenseShortWindow
        let onboardingStyle = EmptyStateQuickOnboardingPolicy.style(
            enabledProvidersCount: enabledProviders.count,
            isCompactLayout: compact,
            isDenseLayout: dense,
            hidesHero: hidesHero
        )
        // 直接模式会抬高输入坞。矮窗口区块间距再收 2 点，横屏第二排场景芯片才不会被模型条切开。
        return VStack(spacing: dense ? 4 : (compact ? 4 : 10)) {
            // 滚动区太矮时先不画介绍卡。翻译模式的模型条会把外屏横屏压到只剩标题，示例提问会整段看不见。
            if !hidesHero {
                // 分栏窄列用收紧后的介绍卡，场景芯片才能整排停在输入坞上方。
                mobileHeroCard(compact: compact, dense: usesShortHero).kownEraseToAnyView()
            }
            // 0 模型时保留显眼的「60 秒粘贴 Key 快速配置」入口（矮屏/横屏切换紧凑条，不丢入口且不破坏 hero 顶边对齐）。
            if onboardingStyle != .hidden {
                mobileQuickOnboardingEntry(style: onboardingStyle).kownEraseToAnyView()
            }
            // 矮窗口先给可点的示例提问，场景模板仍保留，只是排到后面。
            if compact {
                // 滚动区矮到放不下标题时，示例提问自己占住首屏，场景模板仍排在后面。
                samplePromptSection(compact: true, dense: dense, hidesHeader: hidesSampleHeader).kownEraseToAnyView() // pragma: allowlist secret
                // 矮窗口收起场景说明，第一排模板才能整颗停在输入坞上方。
                // 滚动区再矮到标题都会被输入坞切开时，整块场景模板先让位。
                if !hidesScenarios {
                    scenarioSection(compact: true, hidesSubtitle: hidesSectionSubtitle).kownEraseToAnyView() // pragma: allowlist secret
                }
            } else {
                if !miniAppBots.isEmpty {
                    miniAppBotsCard.kownEraseToAnyView()
                }
                scenarioSection(compact: false).kownEraseToAnyView()
                samplePromptSection(compact: false, dense: false).kownEraseToAnyView()
            }
            // 滚动区矮到放不下快速开始标题时，先留给场景芯片，标题不再被输入坞切开。
            if !hidesQuickStart {
                mobileQuickStartCard.kownEraseToAnyView()
            }
            // 输入坞上已经有模型入口。矮窗口再画状态卡，标题会只剩被模型条切掉的一半。
            if !hidesProviderSummary {
                mobileProviderSummaryCard.kownEraseToAnyView()
            }
        }
        .padding(.horizontal, contentHorizontalInset)
        .padding(.top, contentTopInset)
        .padding(.bottom, compact ? 8 : 14)
        .frame(maxWidth: .infinity, alignment: .top)
        .kownEraseToAnyView()
    }

    private func mobileHeroCard(compact: Bool, dense: Bool) -> some View {
        VStack(alignment: .leading, spacing: dense ? 4 : (compact ? 6 : 10)) {
            HStack(alignment: .center, spacing: dense ? 8 : (compact ? 10 : 12)) {
                ZStack {
                    RoundedRectangle(cornerRadius: compact ? 14 : 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [modeTint.opacity(0.20), mode.kownSecondaryTint.opacity(0.12)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    KownBrandIcon(
                        size: dense ? 28 : (compact ? 36 : 46),
                        cornerRadius: compact ? 10 : 13,
                        tint: modeTint,
                        showBorder: false
                    )
                    .shadow(color: modeTint.opacity(0.16), radius: compact ? 8 : 14, x: 0, y: compact ? 4 : 8)
                }
                .frame(width: dense ? 36 : (compact ? 46 : 60), height: dense ? 36 : (compact ? 46 : 60))
                .overlay {
                    RoundedRectangle(cornerRadius: compact ? 14 : 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
                }

                VStack(alignment: .leading, spacing: compact ? 4 : 6) {
                    if !dense {
                        modeBadge
                    }
                    Text(mode.emptyStateTitle)
                        .font(.system(size: dense ? 17 : (compact ? 20 : 22), weight: .black, design: .rounded))
                        .foregroundStyle(.primary)
                        // 收紧后的介绍卡标题保持一行。窄列先缩小字号，避免折成「开启一次模 / 型议会」。
                        .lineLimit(dense ? 1 : 2)
                        .minimumScaleFactor(dense ? 0.72 : 1)
                        .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                // 很矮的窗口把启用入口收进标题行，下面才能露出示例提问。
                if dense {
                    settingsHeroButton
                    // 极矮窗口（< 520pt）标题行尾部保留 44pt 图标按钮入口。
                    if heroPreviewSlot(dense: true) == .headerIcon {
                        storePreviewStageIconButton
                    }
                }
            }

            // 修复 520..<760pt 区间 `dense == true` 时 `.capsule` 预览舞台入口被吞掉的盲区。
            if dense && heroPreviewSlot(dense: true) == .inlineCapsule {
                storePreviewStageCapsule
            }

            if !dense {
                Text(mode.emptyStateSubtitle)
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(compact ? 2 : nil)
                    .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        heroStartHintPill
                        Spacer(minLength: 0)
                        settingsHeroButton
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        heroStartHintPill
                        settingsHeroButton
                    }
                }

                switch heroPreviewSlot(dense: false) {
                case .fullCard:
                    StageGlanceCompactEntryButton {
                        triggerStorePreviewStage()
                    }
                case .inlineCapsule:
                    // 矮窗口（Duo 内屏横屏 ~669 / 外屏竖屏 ~678）不再永远隐藏入口，改为单行精巧胶囊。
                    storePreviewStageCapsule
                case .headerIcon:
                    EmptyView()
                }
            }
        }
        .padding(dense ? 8 : (compact ? 10 : 14))
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint: modeTint, cornerRadius: compact ? 18 : 22))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 18 : 22, style: .continuous)
                .strokeBorder(modeTint.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: modeTint.opacity(0.08), radius: compact ? 8 : 14, x: 0, y: compact ? 5 : 9)
        // 收成一块，端到端量到的是整张介绍卡，不是里面的图标或标题。
        .accessibilityElement(children: .contain)
        // 分栏时用这张介绍卡的顶边，对照侧栏第一条会话卡片。
        .accessibilityIdentifier("kown.emptyState.hero")
    }

    /// 0 模型时 iOS / Duo 专属「60 秒粘贴 Key 快速配置」快捷入口（高窗突出卡片，矮屏/横屏收敛为单行紧凑条）。
    @ViewBuilder
    private func mobileQuickOnboardingEntry(style: EmptyStateQuickOnboardingStyle) -> some View {
        switch style {
        case .hidden:
            EmptyView()
        case .compactStrip:
            Button {
                triggerOnboardingWizard()
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(
                            LinearGradient(colors: [modeTint, Color.orange], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    Text("60 秒粘贴 Key 快速配置")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text("立即配置")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(modeTint, in: Capsule())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .background(cardBackground(tint: .orange, cornerRadius: 15))
                .overlay {
                    RoundedRectangle(cornerRadius: 15, style: .continuous)
                        .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: 15, style: .continuous))
            }
            .buttonStyle(EmptyStateCardPressStyle(tint: modeTint))
            .accessibilityLabel("60 秒粘贴 Key 快速配置")
            .accessibilityIdentifier("kown.emptyState.quickOnboarding")
        case .prominentCard:
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 10) {
                    Image(systemName: "bolt.shield.fill")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(
                            LinearGradient(colors: [modeTint, Color.orange], startPoint: .topLeading, endPoint: .bottomTrailing),
                            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                        )
                    VStack(alignment: .leading, spacing: 2) {
                        Text("60 秒粘贴 Key 快速配置")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(.primary)
                        Text("自动识别主流厂商密钥，或零密钥一键启用 Apple 端侧模型")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                }

                Button {
                    triggerOnboardingWizard()
                } label: {
                    Label("粘贴 API Key 快速配置", systemImage: "wand.and.stars")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(
                            LinearGradient(
                                colors: [modeTint, mode.kownSecondaryTint],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                }
                .buttonStyle(EmptyStateCardPressStyle(tint: modeTint))
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(cardBackground(tint: .orange, cornerRadius: 20))
            .overlay {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.26), lineWidth: 1)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("kown.emptyState.quickOnboarding")
        }
    }

    /// 空会话介绍卡底部提示药丸。
    private var heroStartHintPill: some View {
        Label("底部输入即可开始", systemImage: "arrow.down.circle.fill")
            .font(.caption.weight(.bold))
            .foregroundStyle(modeTint)
            // 分栏窄列放不下整句时折到第二行，避免收成「底部输入即可...」。
            .lineLimit(2)
            .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(modeTint.opacity(0.12), in: Capsule())
    }

    /// 空会话介绍卡上的模型入口。很矮的窗口把它放进标题行，普通矮窗口仍放在说明下面。
    /// 预览舞台入口样式：按滚动区高度在完整入口 / 精巧胶囊 / 图标按钮之间切换，任何高度都可达。
    private var storePreviewEntryStyle: EmptyStateLayout.StorePreviewStageEntryStyle {
        EmptyStateLayout.storePreviewStageEntryStyle(availableHeight: availableHeight)
    }

    private func heroPreviewSlot(dense: Bool) -> EmptyStateHeroPreviewSlot {
        EmptyStateLayout.heroStorePreviewSlot(availableHeight: availableHeight, dense: dense)
    }

    /// 矮窗口单行预览舞台胶囊（视觉 ~30pt，热区 44pt）。
    private var storePreviewStageCapsule: some View {
        Button {
            triggerStorePreviewStage()
        } label: {
            HStack(spacing: 6) {
                StageGlanceMicroGridIcon(size: 12)
                Text("预览舞台 · 四个 AI 一眼看结论")
                    .font(.caption2.weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(modeTint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(modeTint.opacity(0.10), in: Capsule())
            .overlay {
                Capsule().strokeBorder(modeTint.opacity(0.22), lineWidth: 1)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开 Store 预览舞台")
        .accessibilityIdentifier("kown.emptyState.stageGlancePreview")
    }

    /// 极矮窗口标题行尾部的预览舞台图标按钮。
    private var storePreviewStageIconButton: some View {
        Button {
            triggerStorePreviewStage()
        } label: {
            StageGlanceMicroGridIcon(size: 14)
                .frame(width: 32, height: 32)
                .background(modeTint.opacity(0.12), in: Circle())
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("打开 Store 预览舞台")
        .accessibilityIdentifier("kown.emptyState.stageGlancePreview")
    }

    private var settingsHeroButton: some View {
        Button(action: onOpenSettings) {
            Label(enabledProviders.isEmpty ? "启用模型" : "配置模型", systemImage: "slider.horizontal.3")
                .font(.caption.weight(.black))
                .foregroundStyle(.white)
                .lineLimit(1)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                #if os(iOS)
                // 「启用模型」按钮至少 44 点高。
                .minimumTapHeight()
                #endif
                .background(
                    LinearGradient(
                        colors: [modeTint.opacity(0.98), modeTint.opacity(0.72)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Capsule()
                )
        }
        .buttonStyle(.plain)
        .accessibilityLabel(enabledProviders.isEmpty ? "启用模型" : "配置模型")
        .accessibilityHint("打开设置中心添加或管理 AI 模型厂商")
    }

    private var mobileQuickStartCard: some View {
        // 矮窗口收紧快速开始的行距。外屏竖屏第一条提示才能整行停在输入坞上方。
        VStack(alignment: .leading, spacing: hidesSectionSubtitle ? 4 : 9) {
            sectionHeader(
                title: "快速开始",
                // 矮窗口收起说明行，标题不会只露出一半、说明被输入坞切开。
                subtitle: hidesSectionSubtitle ? "" : "三个小动作让回答更稳定",
                icon: "sparkles",
                tint: modeTint
            )

            VStack(spacing: hidesSectionSubtitle ? 4 : 8) {
                mobileTipRow("1", text: mode == .debate ? "把争议点写清楚，让模型先独立立论" : "直接描述目标、背景和你希望比较的标准")
                // 矮窗口只留第一条。后面的提示会把整张卡片的底边推进输入坞。
                if EmptyStateLayout.emptyStateQuickStartTipCount(availableHeight: availableHeight) >= 2 {
                    mobileTipRow("2", text: "需要上下文时先附图，再在问题里说明重点")
                }
                if EmptyStateLayout.emptyStateQuickStartTipCount(availableHeight: availableHeight) >= 3 {
                    mobileTipRow("3", text: "发送前可用「AI 改写问题」做一次整理")
                }
            }
        }
        // 矮窗口卡片上下再收 4 点，第二条提示的底边离开输入坞，卡片底边也不被切开。
        .padding(.horizontal, hidesSectionSubtitle ? 8 : 12)
        .padding(.vertical, hidesSectionSubtitle ? 4 : 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint: modeTint.opacity(0.88), cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
    }

    private var mobileProviderSummaryCard: some View {
        let enabled = enabledProviders
        return VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                sectionHeader(
                    title: enabled.isEmpty ? "模型未就绪" : "模型已就绪",
                    subtitle: enabled.isEmpty ? "先启用一个模型再开始" : "\(enabled.count) 个模型可参与本轮",
                    icon: enabled.isEmpty ? "exclamationmark.triangle.fill" : "checkmark.seal.fill",
                    tint: enabled.isEmpty ? .orange : modeTint
                )

                Spacer(minLength: 0)

                Button(action: onOpenSettings) {
                    Text("设置")
                        .font(.caption.weight(.black))
                        .foregroundStyle(modeTint)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 7)
                        .frame(minWidth: 44, minHeight: 44)
                        .background(modeTint.opacity(0.11), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("打开模型设置")
            }

            if enabled.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    Text("粘贴一把 API Key 即可自动识别厂商并完成连通测试，或直接零密钥启用 Apple 端侧模型。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Button {
                        triggerOnboardingWizard()
                    } label: {
                        Label("60 秒智能粘贴 Key 向导", systemImage: "bolt.shield.fill")
                            .font(.caption.weight(.bold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 8)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(modeTint)
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            } else {
                WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                    ForEach(Array(enabled.prefix(3))) { cfg in
                        mobileProviderPill(cfg)
                    }

                    if enabled.count > 3 {
                        Text("+\(enabled.count - 3)")
                            .font(.caption.weight(.black))
                            .foregroundStyle(.secondary)
                            .frame(width: 36, height: 36)
                            .background(Color.platformControlBackground.opacity(0.52), in: Circle())
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint: .orange, cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
    }

    private func mobileTipRow(_ number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(number)
                .font(.caption.weight(.black))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(modeTint, in: Circle())
            Text(text)
                .font(.footnote)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret
            Spacer(minLength: 0)
        }
        // 矮窗口提示行少留 3 点。普通手机第二条提示的底边才能离开输入坞。
        .padding(hidesSectionSubtitle ? 5 : 8)
        .background(Color.platformControlBackground.opacity(0.38), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
    }

    private func mobileProviderPill(_ cfg: ProviderConfig) -> some View {
        let tint = providerTint(cfg)
        return HStack(spacing: 7) {
            Image(systemName: providerSymbol(cfg))
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 26, height: 26)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))

            Text(cfg.displayName)
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
        }
        .padding(.leading, 6)
        .padding(.trailing, 10)
        .padding(.vertical, 5)
        .background(Color.platformControlBackground.opacity(0.50), in: Capsule())
        .accessibilityElement(children: .combine)
        .accessibilityLabel("已启用模型：\(cfg.displayName)")
    }
    #endif

    private var heroCard: some View {
        VStack(spacing: 18) {
            heroArtwork

            VStack(spacing: 10) {
                modeBadge
                Text(mode.emptyStateTitle)
                    .font(.system(size: 30, weight: .black, design: .rounded))
                    .multilineTextAlignment(.center)
                Text(mode.emptyStateSubtitle)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret
                    .frame(maxWidth: 560)
                StageGlanceCompactEntryButton {
                    triggerStorePreviewStage()
                }
                .padding(.top, 2)
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 26)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                modeTint.opacity(0.18),
                                mode.kownSecondaryTint.opacity(mode == .debate ? 0.14 : 0.06),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 30, style: .continuous)
                .strokeBorder(modeTint.opacity(0.20), lineWidth: 1)
        }
        .shadow(color: modeTint.opacity(0.10), radius: 28, x: 0, y: 16)
    }

    private var modeBadge: some View {
        HStack(spacing: 7) {
            Image(systemName: mode.symbol)
                .font(.caption.weight(.bold))
            Text("\(mode.localizedDisplayName)模式")
                .font(.caption.weight(.black))
                .tracking(0.7)
            Text("\(enabledProviders.count) 个已启用")
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
        .foregroundStyle(modeTint)
        .padding(.horizontal, 11)
        .padding(.vertical, 6)
        .background(modeTint.opacity(0.12), in: Capsule())
        .overlay {
            Capsule().strokeBorder(modeTint.opacity(0.22), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(EmptyStateAccessibility.heroModeSummary(mode: mode, enabledProvidersCount: enabledProviders.count))
    }

    @ViewBuilder
    private var heroArtwork: some View {
        ZStack {
            Circle()
                .fill(modeTint.opacity(0.14))
                .frame(width: 180, height: 180)
                .blur(radius: 18)
                .offset(x: -26, y: 18)
            Circle()
                .fill(mode.kownSecondaryTint.opacity(0.12))
                .frame(width: 130, height: 130)
                .blur(radius: 16)
                .offset(x: 42, y: -18)

            #if os(iOS)
            Image("LaunchLogo")
                .resizable()
                .scaledToFit()
                .frame(maxWidth: 330)
                .frame(height: 230)
                .shadow(color: Color(red: 0.10, green: 0.35, blue: 0.95).opacity(0.16),
                        radius: 24, x: 0, y: 14)
            #else
            ZStack {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [modeTint.opacity(0.95), mode.kownSecondaryTint.opacity(0.78)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 46, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 112, height: 112)
            .overlay {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.32), lineWidth: 1)
            }
            .shadow(color: modeTint.opacity(0.24), radius: 24, x: 0, y: 14)
            #endif
        }
        #if os(iOS)
        .frame(height: 250)
        #else
        .frame(height: 144)
        #endif
    }

    @ViewBuilder
    private var cardGrid: some View {
        #if os(iOS)
        VStack(spacing: 14) {
            tipsCard
            councilCard
        }
        #else
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .top, spacing: 16) {
                tipsCard
                councilCard
            }
            VStack(spacing: 14) {
                tipsCard
                councilCard
            }
        }
        #endif
    }

    private var tipsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            sectionHeader(
                title: "更稳的第一问",
                subtitle: "这些细节会明显提升整轮质量",
                icon: "sparkles",
                tint: modeTint
            )

            VStack(spacing: 10) {
                tipRow(
                    "lightbulb.fill",
                    text: mode == .debate
                        ? "有取舍、争议或策略冲突的问题,更适合用辩论模式"
                        : "把目标、背景和判断标准写清楚,多模型视角会更有价值",
                    color: KownSemanticContrast.amberForeground(for: colorScheme)
                )
                tipRow("paperclip", text: "把文件或图片拖进输入框,模型会把它们作为上下文", color: .secondary)
                tipRow("wand.and.stars", text: "发送前用「AI 改写问题」整理提示词,减少歧义", color: Color(red: 0.57, green: 0.42, blue: 0.82))
                tipRow(
                    mode == .debate ? "quote.bubble.fill" : "slider.horizontal.3",
                    text: mode == .debate
                        ? "模型会先独立立论,再阅读彼此观点并反驳收敛"
                        : "用输入栏工具切换联网、设备工具、知识库和 Persona",
                    color: .pink
                )
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(cardBackground(tint: modeTint.opacity(0.9), cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var samplePromptCard: some View {
        samplePromptSection(compact: false)
    }

    /// 示例提问区块。矮窗口收紧内边距，内容仍全部保留，可继续滚动查看。
    private func samplePromptSection(compact: Bool, dense: Bool = false, hidesHeader: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: dense ? 6 : (compact ? 8 : 12)) {
            if dense && !hidesHeader {
                // 外屏横屏高度只够标题和示例提问，大图标标题会把第二条提问挤进输入坞。
                Text("试试这些提问")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
            } else if !dense {
                // 很矮的窗口去掉说明行，示例提问本身要完整露在输入坞上方。
                // 矮窗口也去掉这行说明，窄列折行后的场景芯片才不会被输入坞切开。
                // macOS 没有矮窗口收起逻辑，说明行继续保留。
                let promptSubtitle: String = {
                    #if os(iOS)
                    return hidesSectionSubtitle ? "" : "点一下填入输入框,可继续编辑后发送"
                    #else
                    return "点一下填入输入框,可继续编辑后发送"
                    #endif
                }()
                sectionHeader(
                    title: "试试这些提问",
                    subtitle: promptSubtitle,
                    icon: "bolt.fill",
                    tint: modeTint
                )
            }

            #if os(iOS)
            // 手机和 Duo 外屏单列拉满同一宽度;内屏宽对话列且非极矮窗口时切换双列均衡网格。
            let gridColumns = EmptyStatePromptGridLayout.columnCount(
                availableWidth: chatColumnWidth,
                compactChrome: usesCompactPhoneChrome,
                dense: dense
            )
            if gridColumns == 2 {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8, alignment: .top),
                        GridItem(.flexible(), spacing: 8, alignment: .top)
                    ],
                    spacing: 8
                ) {
                    ForEach(samplePrompts, id: \.self) { prompt in
                        samplePromptChip(prompt, compact: compact, dense: dense, tapOutset: 0, fillHeight: true)
                    }
                }
            } else {
                // 外屏横屏输入坞更高。示例提问间距再收一点，第四条不会只露出半截。
                // 间距平分给上下两条提问当点击范围，手指落在缝里也能点中，胶囊之间看起来仍隔着原来的距离。
                let chipSpacing: CGFloat = dense ? 2 : (compact ? 4 : 8)
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(samplePrompts, id: \.self) { prompt in
                        // 分栏竖屏不是最紧排版，但窄列提示会折行。提问上下少 2 点，折行提示才能整段停在输入坞上方。
                        samplePromptChip(prompt, compact: compact, dense: dense, tapOutset: chipSpacing / 2)
                    }
                }
                .padding(.vertical, -chipSpacing / 2)
            }
            #else
            FlowLayout(spacing: compact ? 6 : 8, lineSpacing: compact ? 6 : 8) {
                ForEach(samplePrompts, id: \.self) { prompt in
                    samplePromptChip(prompt, compact: compact)
                }
            }
            #endif
        }
        #if os(iOS)
        // 示例提问拉满内容列。左右不再额外内缩，右边缘才能和输入框、发送按钮对齐。
        // 标题让位后上下再收一点，第二条示例才能整颗停在输入坞上方。
        // 外屏横屏上下再收一点，第四条示例提问整颗停在输入坞上方。
        .padding(.vertical, hidesHeader ? 4 : (dense ? 4 : (compact ? 8 : 14)))
        #else
        .padding(dense ? 8 : (compact ? 10 : 14))
        #endif
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint: modeTint.opacity(0.9), cornerRadius: compact ? 18 : 22))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 18 : 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
        #if os(iOS)
        // 给 UI 测试一个稳定入口，确认示例提问区块出现在空会话页。
        .accessibilityIdentifier("kown.emptyState.samplePrompts")
        #endif
    }

    private var scenarioCard: some View {
        scenarioSection(compact: false)
    }

    /// 场景模板区块。矮窗口只收紧间距，模板本身不删。
    private func scenarioSection(compact: Bool, hidesSubtitle: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 12) {
            if compact {
                // 矮窗口场景标题收成一行，44 点高的芯片才能整排停在输入坞上方。
                Text("场景模板")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(.primary)
            } else {
                sectionHeader(
                    title: "场景模板",
                    // 矮窗口去掉说明行，场景芯片整颗留在输入坞上方，避免只露出半截。
                    subtitle: hidesSubtitle ? "" : "一键用预设系统提示开聊",
                    icon: "square.grid.2x2.fill",
                    tint: modeTint
                )
            }
            // 分栏横屏对话列放得下六个场景。收紧芯片左右内边距，直接模式的「翻译」不用再折到输入坞下面。
            FlowLayout(spacing: compact ? 4 : 8, lineSpacing: compact ? 6 : 8) {
                ForEach(ScenarioTemplate.builtIn) { s in
                    Button { onUseScenario(s) } label: {
                        HStack(spacing: 7) {
                            Image(systemName: s.icon)
                                .font(.system(size: 11, weight: .black))
                                .foregroundStyle(modeTint)
                            Text(s.name)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, compact ? 7 : 12)
                        .padding(.vertical, compact ? 6 : 8)
                        #if os(iOS)
                        // 场景模板标签至少 44 点高，矮窗口里也不缩小点击范围。
                        .minimumTapHeight()
                        #endif
                        .background(
                            LinearGradient(
                                colors: [modeTint.opacity(0.13), mode.kownSecondaryTint.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: Capsule()
                        )
                        .overlay { Capsule().strokeBorder(modeTint.opacity(0.24), lineWidth: 1) }
                    }
                    .buttonStyle(EmptyStateCardPressStyle(tint: modeTint))
                    #if os(iOS)
                    .contentShape(Capsule())
                    #endif
                    .accessibilityLabel("场景模板：\(s.name)")
                    .accessibilityHint(EmptyStateAccessibility.scenarioHint(for: s))
                }
            }
        }
        // 矮窗口场景卡上下少留一点，44 点高的芯片整排停在输入坞上方。
        .padding(compact ? 6 : 14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint: modeTint.opacity(0.9), cornerRadius: compact ? 18 : 22))
        .overlay {
            RoundedRectangle(cornerRadius: compact ? 18 : 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    /// 点击示例提问：先填入草稿；0 个已启用模型时顺势弹出 60 秒快配向导，配好即可直接发送。
    private func useSamplePrompt(_ prompt: String) {
        onUseSamplePrompt(prompt)
        if EmptyStateSamplePromptPolicy.shouldPresentOnboarding(enabledProvidersCount: enabledProviders.count) {
            triggerOnboardingWizard() // pragma: allowlist secret
        }
    }

    private func samplePromptChip(
        _ prompt: String,
        compact: Bool = false,
        dense: Bool = false,
        tapOutset: CGFloat = 0,
        fillHeight: Bool = false
    ) -> some View {
        let cardCorner: CGFloat = dense ? 12 : (compact ? 14 : 16)
        return Button {
            useSamplePrompt(prompt)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "arrow.up.right")
                    .font(.system(size: dense ? 10 : 11, weight: .black))
                    .foregroundStyle(modeTint)
                    .frame(width: dense ? 20 : 24, height: dense ? 20 : 24)
                    .background(modeTint.opacity(0.14), in: Circle())
                Text(prompt)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    // 分栏对话列比较窄。示例提问折成两行，整句都能看见。
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret
                #if os(iOS)
                Spacer(minLength: 4)
                if !dense {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(modeTint.opacity(0.55))
                        .accessibilityHidden(true)
                }
                #endif
            }
            .padding(.horizontal, dense ? 10 : 12)
            // 示例提问是空会话的主操作，上下多留一点，手指更好点中。
            // 矮窗口和最紧窗口都收到 6 点。外屏横屏的最后一条提问才能整颗停在输入坞上方。
            // 分栏竖屏折行后高度仍高于 40 点，整句继续露出来。
            .padding(.vertical, compact ? 6 : 10)
            #if os(iOS)
            // 标题长短不一。拉满一行后，每条提问的右边缘落在同一条线上。
            .frame(maxWidth: .infinity, maxHeight: fillHeight ? .infinity : nil, alignment: .leading)
            // 滚动区够高时，单行提问也加高到 42 点。外屏横屏放不下，保持原来的高度。
            .frame(minHeight: EmptyStateLayout.samplePromptMinimumHeight(availableHeight: availableHeight))
            #endif
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                        .fill(Color.platformControlBackground.opacity(0.54))
                    RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [modeTint.opacity(0.11), mode.kownSecondaryTint.opacity(0.05), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: cardCorner, style: .continuous)
                    .strokeBorder(modeTint.opacity(0.22), lineWidth: 1)
            }
            #if os(iOS)
            .padding(.vertical, tapOutset)
            .contentShape(Rectangle())
            #endif
        }
        .buttonStyle(EmptyStateCardPressStyle(tint: modeTint))
        .accessibilityLabel("示例提问：\(prompt)")
        .accessibilityHint(EmptyStateAccessibility.samplePromptHint(enabledProvidersCount: enabledProviders.count))
    }

    private func sectionHeader(title: String, subtitle: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(tint.opacity(0.20), lineWidth: 1)
                }
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                // 很矮的窗口可以不放说明，避免示例提问被挤到输入坞下面。
                if !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func tipRow(_ symbol: String, text: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 28, height: 28)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(text)
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(Color.platformControlBackground.opacity(0.34), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private var councilCardTitle: String {
        switch mode {
        case .direct: return "对话模型"
        case .compare: return "对比模型"
        case .council: return "本轮议会阵容"
        case .debate: return "本轮辩手"
        case .structured: return "结构化模型"
        case .tournament: return "擂台参赛者"
        case .translate: return "翻译模型"
        }
    }

    private var councilCardIcon: String {
        switch mode {
        case .direct: return "bubble.left.fill"
        case .compare: return "rectangle.split.2x1.fill"
        case .council: return "person.3.fill"
        case .debate: return "quote.bubble.fill"
        case .structured: return "curlybraces"
        case .tournament: return "trophy"
        case .translate: return "globe"
        }
    }

    private var councilCard: some View {
        let enabled = enabledProviders
        let chair = enabled.first { $0.isChair }

        return VStack(spacing: 0) {
            HStack(spacing: 12) {
                sectionHeader(
                    title: councilCardTitle,
                    subtitle: enabled.isEmpty ? "发送前请先启用至少一个模型" : "已准备好参与下一轮",
                    icon: councilCardIcon,
                    tint: modeTint
                )
                Spacer(minLength: 8)
                Button(action: onOpenSettings) {
                    Text("调整")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(modeTint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        #if os(iOS)
                        // 「调整」按钮至少 44 点高。
                        .minimumTapHeight()
                        #endif
                        .background(modeTint.opacity(0.12), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(modeTint.opacity(0.22), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
            }
            .padding(18)

            if enabled.isEmpty {
                emptyCouncilHint
                    .padding(.horizontal, 18)
                    .padding(.bottom, 18)
            } else {
                VStack(spacing: 0) {
                    ForEach(enabled) { cfg in
                        councilRow(cfg: cfg, showChairBadge: false)
                        if cfg.id != enabled.last?.id {
                            Divider().opacity(0.5).padding(.leading, 58).padding(.trailing, 18)
                        }
                    }
                    if let chair {
                        Divider().opacity(0.5).padding(.horizontal, 18).padding(.top, 8)
                        councilRow(cfg: chair, showChairBadge: true) // pragma: allowlist secret
                            .padding(.top, 4)
                    }
                }
                .padding(.bottom, 14)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(cardBackground(tint: modeTint, cornerRadius: 22))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var emptyCouncilHint: some View {
        VStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(.orange)
                .frame(width: 42, height: 42)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            Text("还没启用任何模型")
                .font(.callout.weight(.semibold))
            Text("一键启动 60 秒粘贴 Key 向导自动配置，或点「调整」进入完整设置。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            Button {
                triggerOnboardingWizard()
            } label: {
                Label("粘贴 API Key 快速配置", systemImage: "bolt.shield.fill")
                    .font(.caption.weight(.bold))
            }
            .buttonStyle(.borderedProminent)
            .tint(modeTint)
            .padding(.top, 4)
        }
        .padding(.vertical, 18)
        .frame(maxWidth: .infinity)
        .background(Color.orange.opacity(0.07), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.16), lineWidth: 1)
        }
    }

    private func councilRow(cfg: ProviderConfig, showChairBadge: Bool) -> some View {
        let tint = showChairBadge ? Color.orange : providerTint(cfg)
        return HStack(spacing: 12) {
            Image(systemName: showChairBadge ? "crown.fill" : providerSymbol(cfg))
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(tint.opacity(0.18), lineWidth: 1)
                }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(cfg.displayName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if showChairBadge {
                        Text(mode == .debate ? "主持" : "主席")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.orange.opacity(0.14), in: Capsule())
                            .foregroundStyle(Color.orange)
                    }
                }
                Text(cfg.model)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            Text(cfg.kind.compactName)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(tint.opacity(0.10), in: Capsule())
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func cardBackground(tint: Color, cornerRadius: CGFloat) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(.regularMaterial)
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.08), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
    }

    private func providerTint(_ cfg: ProviderConfig) -> Color {
        cfg.kownTint
    }

    private func providerSymbol(_ cfg: ProviderConfig) -> String {
        cfg.kownSymbol
    }
}

private extension ProviderKind {
    var compactName: String {
        switch self {
        case .openAICompatible: return "openai"
        case .anthropic:        return "anthropic"
        case .gemini:           return "google"
        case .cliCommand:       return "cli"
        case .appleFM:          return "apple"
        }
    }
}

/// 自动换行的流式布局,用于示例提问胶囊(macOS 13 / iOS 16 起可用)
private struct FlowLayout: Layout {
    var spacing: CGFloat = 8
    var lineSpacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var rowWidth: CGFloat = 0
        var rowHeight: CGFloat = 0
        var totalHeight: CGFloat = 0
        var totalWidth: CGFloat = 0

        for subview in subviews {
            // 窄列里长提问不能按完整文字宽度占位，否则胶囊会画出对话列。
            let size = fittedSize(of: subview, maxWidth: maxWidth)
            if rowWidth > 0, rowWidth + spacing + size.width > maxWidth {
                totalHeight += rowHeight + lineSpacing
                totalWidth = max(totalWidth, rowWidth)
                rowWidth = size.width
                rowHeight = size.height
            } else {
                rowWidth += (rowWidth > 0 ? spacing : 0) + size.width
                rowHeight = max(rowHeight, size.height)
            }
        }
        totalHeight += rowHeight
        totalWidth = max(totalWidth, rowWidth)

        let resolvedWidth = proposal.width ?? totalWidth
        return CGSize(width: resolvedWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        let maxWidth = bounds.width
        var x = bounds.minX
        var y = bounds.minY
        var rowHeight: CGFloat = 0

        for subview in subviews {
            // 放置时把可用宽度传给子视图，让单行提问在窄列里截断，而不是画出右边缘。
            let size = fittedSize(of: subview, maxWidth: maxWidth)
            if x > bounds.minX, x + size.width > bounds.minX + maxWidth {
                x = bounds.minX
                y += rowHeight + lineSpacing
                rowHeight = 0
            }
            subview.place(
                at: CGPoint(x: x, y: y),
                anchor: .topLeading,
                proposal: ProposedViewSize(width: size.width, height: size.height)
            )
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
    }

    /// 子视图理想宽度超过一行时，改按容器宽度测量，好让文字截断。
    private func fittedSize(of subview: LayoutSubview, maxWidth: CGFloat) -> CGSize {
        let ideal = subview.sizeThatFits(.unspecified)
        guard maxWidth.isFinite, ideal.width > maxWidth else { return ideal }
        return subview.sizeThatFits(ProposedViewSize(width: maxWidth, height: ideal.height))
    }
}

/// 空会话示例提问的冷启动策略。
enum EmptyStateSamplePromptPolicy {
    /// 0 个已启用模型时，点示例提问在填入草稿后弹出快配向导。
    static func shouldPresentOnboarding(enabledProvidersCount: Int) -> Bool {
        enabledProvidersCount <= 0
    }
}

/// 空会话页无障碍文案构造器（纯函数，确保首屏示例提问、场景芯片与模式摘要均可被 VoiceOver 清晰朗读）。
enum EmptyStateAccessibility {
    static func samplePromptHint(enabledProvidersCount: Int) -> String {
        enabledProvidersCount > 0
            ? "轻点填入输入框并准备发送"
            : "轻点填入草稿并打开 60 秒快配向导"
    }

    static func scenarioHint(for scenario: ScenarioTemplate) -> String {
        "切换至\(scenario.mode.localizedDisplayName)模式并载入「\(scenario.name)」系统提示"
    }

    static func heroModeSummary(mode: ConversationMode, enabledProvidersCount: Int) -> String {
        "\(mode.localizedDisplayName)模式，已启用 \(enabledProvidersCount) 个模型"
    }
}
