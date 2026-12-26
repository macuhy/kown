import SwiftUI

/// 界面显示密度与渐进体验开关：轻量（Lite）隐藏低频高级运维项，专业（Pro）呈现完整控制面。
enum KownExperienceMode: String, CaseIterable, Identifiable, Sendable {
    case lite
    case pro

    static let storageKey = "kown.ui.experienceMode"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .lite: return "轻量 (Lite)"
        case .pro:  return "专业 (Pro)"
        }
    }

    var shortLabel: String {
        switch self {
        case .lite: return "Lite"
        case .pro:  return "Pro"
        }
    }

    var subtitle: String {
        switch self {
        case .lite: return "聚焦模型、Persona、技能与隐私同步，界面更清爽"
        case .pro:  return "展示全部 42 项工作台、评测、路由与高阶安全配置"
        }
    }

    /// 轻量模式下默认保留的高频设置页签（搜索时始终全量命中，不隐藏任何项）。
    static let liteSettingsTabs: Set<SettingsView.Tab> = [
        .providers, .modelDoctor, .webSearch,
        .prompts, .personas, .skills, .tts,
        .projectLaunchpad, .deliverables,
        .memory, .sync, .backup, .usage,
        .performance, .privacy, .updates
    ]
}

/// Workspace Hub 透传的活跃会话上下文快照（纯值类型，便于测试与跨工具复用）。
struct WorkspaceHubContext: Equatable, Sendable {
    let conversationID: UUID?
    let title: String
    let mode: ConversationMode?
    let turnCount: Int
    let isLiveContext: Bool
    let sourceText: String
    let deliverableSourceKind: DeliverableSourceKind
    let meetingTranscript: String
    let extractedTableCount: Int
    let supportsInteractiveBattle: Bool

    static func build(from conversation: Conversation?) -> WorkspaceHubContext {
        guard let conversation, !conversation.turns.isEmpty else {
            return WorkspaceHubContext(
                conversationID: conversation?.id,
                title: conversation?.title ?? MeetingWorkflowExampleCopy.title,
                mode: conversation?.mode,
                turnCount: 0,
                isLiveContext: false,
                sourceText: "# 结论\n当前会话暂无问答内容。开始任意对话后，Workspace Hub 会自动将活跃会话上下文透传至会议闭环与交付物工作台。",
                deliverableSourceKind: .research,
                meetingTranscript: MeetingWorkflowExampleCopy.transcript,
                extractedTableCount: 0,
                supportsInteractiveBattle: false
            )
        }

        let cleanTitle = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let title = cleanTitle.isEmpty ? "当前会话" : cleanTitle
        let markdown = ConversationExporter.markdown(for: conversation, sanitization: .disabled)
        let tables = TableDataExporter.extractTables(from: conversation, sanitization: .disabled).tables

        let transcriptLines = conversation.turns.enumerated().map { idx, turn -> String in
            let q = turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            let answer = turn.chairSummary
                ?? turn.summaryText
                ?? turn.synthesizedConclusion?.text
                ?? turn.responses.values.first(where: { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty })
                ?? ""
            return "第\(idx + 1)轮 议题：\(q)\n结论要点：\(String(answer.prefix(600)))"
        }.joined(separator: "\n\n")

        let sourceKind: DeliverableSourceKind
        switch conversation.mode {
        case .council, .debate, .compare, .tournament:
            sourceKind = .research
        case .direct, .structured, .translate:
            sourceKind = .answer
        }

        let battleCapable: Bool
        switch conversation.mode {
        case .compare, .council, .debate, .tournament:
            battleCapable = true
        default:
            battleCapable = conversation.turns.contains { $0.responses.count >= 2 }
        }

        return WorkspaceHubContext(
            conversationID: conversation.id,
            title: title,
            mode: conversation.mode,
            turnCount: conversation.turns.count,
            isLiveContext: true,
            sourceText: markdown,
            deliverableSourceKind: sourceKind,
            meetingTranscript: transcriptLines,
            extractedTableCount: tables.count,
            supportsInteractiveBattle: battleCapable
        )
    }
}

/// 独立一级「AI 工作台中心（Workspace Hub）」四大业务分区。
enum WorkspaceHubSection: String, CaseIterable, Identifiable, Hashable, Sendable {
    case inboxAndAutonomous
    case meetingAndDeliverables
    case modelInsightsAndEval
    case skillsAndAutomation

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inboxAndAutonomous:     return "收件箱与自主运行"
        case .meetingAndDeliverables: return "会议与交付创作"
        case .modelInsightsAndEval:   return "模型洞察与评测"
        case .skillsAndAutomation:    return "技能与自动化模板"
        }
    }

    var shortTitle: String {
        switch self {
        case .inboxAndAutonomous:     return "自主运行"
        case .meetingAndDeliverables: return "会议交付"
        case .modelInsightsAndEval:   return "洞察评测"
        case .skillsAndAutomation:    return "技能模板"
        }
    }

    var subtitle: String {
        switch self {
        case .inboxAndAutonomous:     return "项目启动台、AI 待办、Agent 运行审批与连接器"
        case .meetingAndDeliverables: return "透传当前会话上下文的会议闭环、交付物与 SafeShare 对战分享"
        case .modelInsightsAndEval:   return "模型体检、胜率榜、回归评测、用量与成本预算"
        case .skillsAndAutomation:    return "技能库、技能包市场、流程模板、自动化与定时任务"
        }
    }

    var symbol: String {
        switch self {
        case .inboxAndAutonomous:     return "tray.full.fill"
        case .meetingAndDeliverables: return "doc.text.magnifyingglass"
        case .modelInsightsAndEval:   return "chart.bar.xaxis"
        case .skillsAndAutomation:    return "wand.and.stars"
        }
    }

    var tint: Color {
        switch self {
        case .inboxAndAutonomous:     return Color(red: 0.18, green: 0.52, blue: 0.84)
        case .meetingAndDeliverables: return Color(red: 0.88, green: 0.46, blue: 0.18)
        case .modelInsightsAndEval:   return Color(red: 0.10, green: 0.66, blue: 0.56)
        case .skillsAndAutomation:    return Color(red: 0.56, green: 0.40, blue: 0.86)
        }
    }

    var tools: [WorkspaceHubTool] {
        switch self {
        case .inboxAndAutonomous:
            return [.projectLaunchpad, .taskInbox, .agentRuns, .connectorHub]
        case .meetingAndDeliverables:
            return [.meetingWorkflow, .deliverables, .safeShareStudio]
        case .modelInsightsAndEval:
            return [.modelDoctor, .leaderboard, .eval, .usageDashboard, .costBudget, .evidenceCoverage]
        case .skillsAndAutomation:
            return [.skillsLibrary, .skillPackages, .workflowTemplates, .automationTemplates, .scheduler, .chains]
        }
    }
}

/// Workspace Hub 内的具体生产力工作台工具。
enum WorkspaceHubTool: String, CaseIterable, Identifiable, Hashable, Sendable {
    // 1. 收件箱与自主运行
    case projectLaunchpad
    case taskInbox
    case agentRuns
    case connectorHub
    // 2. 会议与交付创作
    case meetingWorkflow
    case deliverables
    case safeShareStudio
    // 3. 模型洞察与评测
    case modelDoctor
    case leaderboard
    case eval
    case usageDashboard
    case costBudget
    case evidenceCoverage
    // 4. 技能与自动化模板
    case skillsLibrary
    case skillPackages
    case workflowTemplates
    case automationTemplates
    case scheduler
    case chains

    var id: String { rawValue }

    var title: String {
        switch self {
        case .projectLaunchpad:    return "项目启动台"
        case .taskInbox:           return "AI 待办收件箱"
        case .agentRuns:           return "Agent 运行中心"
        case .connectorHub:        return "连接器总览"
        case .meetingWorkflow:     return "会议闭环工作台"
        case .deliverables:        return "交付物工作室"
        case .safeShareStudio:     return "SafeShare 对战分享 & 表格导出"
        case .modelDoctor:         return "模型体检"
        case .leaderboard:         return "模型胜率榜"
        case .eval:                return "回归评测台"
        case .usageDashboard:      return "用量仪表盘"
        case .costBudget:          return "成本预算中心"
        case .evidenceCoverage:    return "证据覆盖审计"
        case .skillsLibrary:       return "技能库"
        case .skillPackages:       return "技能包市场"
        case .workflowTemplates:   return "流程模板市场"
        case .automationTemplates: return "自动化模板"
        case .scheduler:           return "定时任务"
        case .chains:              return "Prompt 流水线"
        }
    }

    var symbol: String {
        switch self {
        case .projectLaunchpad:    return "rectangle.3.group.bubble.left.fill"
        case .taskInbox:           return "tray.full.fill"
        case .agentRuns:           return "list.bullet.rectangle.portrait"
        case .connectorHub:        return "point.3.connected.trianglepath.dotted"
        case .meetingWorkflow:     return "person.2.wave.2"
        case .deliverables:        return "shippingbox.and.arrow.backward.fill"
        case .safeShareStudio:     return "shield.checkered"
        case .modelDoctor:         return "stethoscope"
        case .leaderboard:         return "trophy.fill"
        case .eval:                return "checklist"
        case .usageDashboard:      return "chart.line.uptrend.xyaxis"
        case .costBudget:          return "chart.pie.fill"
        case .evidenceCoverage:    return "checkmark.shield.fill"
        case .skillsLibrary:       return "wand.and.stars"
        case .skillPackages:       return "shippingbox.fill"
        case .workflowTemplates:   return "square.stack.3d.up.badge.plus"
        case .automationTemplates: return "calendar.badge.plus"
        case .scheduler:           return "clock.badge"
        case .chains:              return "arrow.triangle.branch"
        }
    }

    var section: WorkspaceHubSection {
        switch self {
        case .projectLaunchpad, .taskInbox, .agentRuns, .connectorHub:
            return .inboxAndAutonomous
        case .meetingWorkflow, .deliverables, .safeShareStudio:
            return .meetingAndDeliverables
        case .modelDoctor, .leaderboard, .eval, .usageDashboard, .costBudget, .evidenceCoverage:
            return .modelInsightsAndEval
        case .skillsLibrary, .skillPackages, .workflowTemplates, .automationTemplates, .scheduler, .chains:
            return .skillsAndAutomation
        }
    }
}

/// 独立一级「AI 工作台中心（Workspace Hub）」。
/// 以四大业务分区整合全部高频生产力工作台，并自动将当前活跃会话上下文透传给会议、交付物与安全分享模块。
struct WorkspaceHubView: View {
    @Bindable var viewModel: AppViewModel
    var initialSection: WorkspaceHubSection = .inboxAndAutonomous
    var initialTool: WorkspaceHubTool? = nil
    var onOpenSettings: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var selectedSection: WorkspaceHubSection
    @State private var selectedTool: WorkspaceHubTool
    @State private var showOnboarding = false
    @State private var safeShareStatus: String?
    @State private var safeShareSanitizeEnabled: Bool = ExportSanitizer.isDefaultEnabled
    @State private var battleBlindDefault: Bool = true

    init(
        viewModel: AppViewModel,
        initialSection: WorkspaceHubSection = .inboxAndAutonomous,
        initialTool: WorkspaceHubTool? = nil,
        onOpenSettings: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.initialSection = initialSection
        self.initialTool = initialTool
        self.onOpenSettings = onOpenSettings
        let resolvedTool = initialTool ?? initialSection.tools.first ?? .projectLaunchpad
        _selectedSection = State(initialValue: resolvedTool.section)
        _selectedTool = State(initialValue: resolvedTool)
    }

    private var hubContext: WorkspaceHubContext {
        WorkspaceHubContext.build(from: viewModel.selectedConversation)
    }

    var body: some View {
        NavigationStack {
            #if os(macOS)
            desktopLayout
                .frame(minWidth: 960, minHeight: 660)
            #else
            mobileLayout
                .navigationTitle("AI 工作台中心")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("完成") { dismiss() }
                    }
                    ToolbarItem(placement: .automatic) {
                        Button {
                            showOnboarding = true
                        } label: {
                            Label("配 Key", systemImage: "key.fill")
                        }
                    }
                }
            #endif
        }
        .sheet(isPresented: $showOnboarding) {
            OnboardingWizardView(viewModel: viewModel, onOpenSettings: onOpenSettings)
        }
    }

    // MARK: - Desktop Split Layout

    #if os(macOS)
    private var desktopLayout: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.title3.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(selectedSection.tint, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text("AI 工作台中心")
                            .font(.headline.weight(.bold))
                        Text("4 大业务分区 · 透传会话上下文")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(WorkspaceHubSection.allCases) { section in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    Image(systemName: section.symbol)
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(section.tint)
                                    Text(section.title)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.secondary)
                                }
                                .padding(.horizontal, 6)

                                ForEach(section.tools) { tool in
                                    let active = selectedTool == tool
                                    Button {
                                        selectedSection = section
                                        selectedTool = tool
                                    } label: {
                                        HStack(spacing: 8) {
                                            Image(systemName: tool.symbol)
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(active ? .white : section.tint)
                                                .frame(width: 24, height: 24)
                                                .background(active ? section.tint : section.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                                            Text(tool.title)
                                                .font(.callout.weight(active ? .semibold : .regular))
                                                .foregroundStyle(active ? .primary : .secondary)
                                                .lineLimit(1)
                                            Spacer(minLength: 0)
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 6)
                                        .background(active ? section.tint.opacity(0.12) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                        .contentShape(Rectangle())
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }

                Divider()

                HStack(spacing: 8) {
                    Button {
                        showOnboarding = true
                    } label: {
                        Label("粘贴 Key", systemImage: "bolt.shield.fill")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)

                    if let onOpenSettings {
                        Button {
                            dismiss()
                            onOpenSettings()
                        } label: {
                            Label("设置", systemImage: "gearshape")
                                .font(.caption.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .padding(16)
            .frame(width: 256)
            .background(.ultraThinMaterial)

            Divider()

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    contextBanner
                    Button("完成") { dismiss() }
                        .buttonStyle(.borderedProminent)
                        .tint(selectedSection.tint)
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .background(.thinMaterial)

                Divider()

                toolContent
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color.platformWindowBackground)
        }
    }
    #endif

    // MARK: - Mobile Layout

    #if os(iOS)
    private var mobileLayout: some View {
        VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                contextBanner

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(WorkspaceHubSection.allCases) { section in
                            let active = selectedSection == section
                            Button {
                                selectedSection = section
                                if !section.tools.contains(selectedTool), let first = section.tools.first {
                                    selectedTool = first
                                }
                            } label: {
                                Label(section.shortTitle, systemImage: section.symbol)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(active ? .white : section.tint)
                                    .padding(.horizontal, 11)
                                    .frame(minHeight: 36)
                                    .background(active ? section.tint : section.tint.opacity(0.12), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .padding(.horizontal, -14)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(selectedSection.tools) { tool in
                            let active = selectedTool == tool
                            Button {
                                selectedTool = tool
                            } label: {
                                Label(tool.title, systemImage: tool.symbol)
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(active ? .white : .primary)
                                    .padding(.horizontal, 10)
                                    .frame(minHeight: 34)
                                    .background(active ? selectedSection.tint : Color.platformControlBackground.opacity(0.75), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 14)
                }
                .padding(.horizontal, -14)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .background(.ultraThinMaterial)

            Divider()

            toolContent
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
    #endif

    // MARK: - Active Conversation Context Banner

    private var contextBanner: some View {
        let ctx = hubContext
        return HStack(spacing: 10) {
            Image(systemName: ctx.isLiveContext ? "link.circle.fill" : "sparkles")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(ctx.isLiveContext ? .green : .secondary)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(ctx.isLiveContext ? "已绑定活跃会话：\(ctx.title)" : "尚未选中含问答的会话")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                    if let mode = ctx.mode {
                        Text(mode.localizedDisplayName)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(mode.kownTint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(mode.kownTint.opacity(0.12), in: Capsule())
                    }
                }
                Text(ctx.isLiveContext
                     ? "\(ctx.turnCount) 轮问答 · 检出 \(ctx.extractedTableCount) 张可导出表格 · 已自动透传至会议与交付工作台"
                     : "会议与交付工作台将暂以示例展示；开始对话后即可直接操作实时上下文。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.platformControlBackground.opacity(0.60), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - Tool Detail Router

    @ViewBuilder
    private var toolContent: some View {
        let ctx = hubContext
        switch selectedTool {
        case .projectLaunchpad:
            ProjectLaunchpadView(viewModel: viewModel)
        case .taskInbox:
            TaskInboxView()
        case .agentRuns:
            AgentRunCenterView(embeddedInSettings: true)
        case .connectorHub:
            ConnectorHubView()
        case .meetingWorkflow:
            MeetingWorkflowView(
                title: ctx.isLiveContext ? ctx.title : MeetingWorkflowExampleCopy.title,
                attendees: ctx.isLiveContext ? ["当前会话参与者"] : MeetingWorkflowExampleCopy.attendees,
                transcript: ctx.meetingTranscript,
                embeddedInSettings: true,
                isExample: !ctx.isLiveContext
            )
            .id("hub-meeting-\(ctx.conversationID?.uuidString ?? "example")-\(ctx.turnCount)")
        case .deliverables:
            DeliverableStudioView(
                request: DeliverableRequest(
                    title: ctx.title,
                    sourceKind: ctx.deliverableSourceKind,
                    sourceText: ctx.sourceText
                )
            )
            .id("hub-deliverable-\(ctx.conversationID?.uuidString ?? "example")-\(ctx.turnCount)")
        case .safeShareStudio:
            safeShareStudioView
        case .modelDoctor:
            ModelDoctorView(viewModel: viewModel)
        case .leaderboard:
            LeaderboardView(viewModel: viewModel)
        case .eval:
            EvalView(viewModel: viewModel)
        case .usageDashboard:
            UsageDashboardView()
        case .costBudget:
            CostBudgetCenterView(viewModel: viewModel)
        case .evidenceCoverage:
            EvidenceCoverageView(viewModel: viewModel)
        case .skillsLibrary:
            SkillsLibraryView(store: viewModel.skillsStore, viewModel: viewModel)
        case .skillPackages:
            SkillPackageMarketView(onInstallPackage: { pkg in
                viewModel.skillsStore.upsert(pkg.makeSkill(enabled: true, isPreset: false))
            })
        case .workflowTemplates:
            WorkflowTemplateMarketView()
        case .automationTemplates:
            AutomationTemplateHubView(viewModel: viewModel)
        case .scheduler:
            SchedulerView(viewModel: viewModel)
        case .chains:
            ChainView()
        }
    }

    // MARK: - SafeShare 对战分享 & 表格导出工作台

    private var safeShareStudioView: some View {
        let conv = viewModel.selectedConversation
        let opts = safeShareSanitizeEnabled ? ExportSanitizer.defaultOptions : .disabled
        let scanReport: ExportSanitizationReport = {
            guard let conv else { return .clean }
            return ExportSanitizer.sanitizeConversation(conv, options: opts).report
        }()
        let extractedTables: [TableDataExporter.ExtractedTable] = {
            guard let conv else { return [] }
            return TableDataExporter.extractTables(from: conv, sanitization: opts).tables
        }()

        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("SafeShare 导出脱敏安检阀", systemImage: "shield.checkered")
                            .font(.headline.weight(.bold))
                        Spacer()
                        Toggle("自动脱敏保护", isOn: $safeShareSanitizeEnabled)
                            .labelsHidden()
                            .onChange(of: safeShareSanitizeEnabled) { _, newValue in
                                ExportSanitizer.isDefaultEnabled = newValue
                            }
                    }
                    Text(scanReport.summaryText)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(scanReport.hasSensitiveContent ? .orange : .green)
                    Text("导出 Markdown / HTML / JSON / 互动对战页 / CSV / TSV 以及公开 GitHub Pages 发布前，均自动拦截手机号、邮箱、身份证、银行卡、人名与 API 密钥。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Label("互动多模型对战分享页 (单文件 HTML)", systemImage: "trophy.fill")
                            .font(.headline.weight(.bold))
                        Spacer()
                        Toggle("默认盲测猜模型", isOn: $battleBlindDefault)
                            .font(.caption)
                    }
                    Text("零外部依赖单文件 HTML：读者可先在匿名「模型 A / B / C」盲测下投票，再点击揭晓模型身份、四维评分条与淘汰赛对阵图。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    Button {
                        guard let conv else { return }
                        let res = InteractiveBattleHTMLExporter.export(
                            conversation: conv,
                            options: InteractiveBattleExportOptions(
                                startInBlindMode: battleBlindDefault,
                                sanitization: opts
                            )
                        )
                        Platform.copyText(res.html)
                        safeShareStatus = "已复制互动对战 HTML（\(res.modelCount) 个模型 · \(res.sanitizationReport.summaryText)）"
                    } label: {
                        Label("复制互动对战 HTML 源码", systemImage: "doc.on.doc")
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(WorkspaceHubSection.meetingAndDeliverables.tint)
                    .disabled(conv == nil)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                VStack(alignment: .leading, spacing: 10) {
                    Label("表格一键导出（UTF-8 BOM CSV / TSV）", systemImage: "tablecells")
                        .font(.headline.weight(.bold))
                    Text(extractedTables.isEmpty
                         ? "当前会话暂未检出 Markdown 表格或 Structured JSON 数据。"
                         : "已在当前会话检出 \(extractedTables.count) 张表格，支持 Excel 直开零乱码 CSV 与直贴飞书/Numbers 的 TSV。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Button {
                            guard let conv else { return }
                            let csv = ConversationExporter.text(for: conv, format: .csv, sanitization: opts)
                            Platform.copyText(csv)
                            safeShareStatus = "已复制 UTF-8 BOM CSV（共 \(extractedTables.count) 张表）"
                        } label: {
                            Label("复制 CSV (UTF-8 BOM)", systemImage: "tablecells")
                        }
                        .buttonStyle(.bordered)
                        .disabled(conv == nil)

                        Button {
                            guard let conv else { return }
                            let tsv = ConversationExporter.text(for: conv, format: .tsv, sanitization: opts)
                            Platform.copyText(tsv)
                            safeShareStatus = "已复制 TSV，可直接粘贴到 Excel / Numbers / 飞书表格"
                        } label: {
                            Label("复制 TSV（直贴表格）", systemImage: "list.bullet.rectangle")
                        }
                        .buttonStyle(.bordered)
                        .disabled(conv == nil)
                    }
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))

                if let safeShareStatus {
                    Label(safeShareStatus, systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.green)
                }
            }
            .padding(20)
            .frame(maxWidth: 880, alignment: .leading)
        }
    }
}
