import SwiftUI

struct RootView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showSettings = false
    @State private var showConversations = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    // [MeetingNotes] 录音/会议转写工具 sheet 开关。
    @State private var showMeetingNotes = false
    // [VoiceJournal] 语音随手记 sheet 开关(跨平台)。
    @State private var showVoiceJournal = false
    #if os(macOS)
    // [ScreenCopilot] 实时屏幕副驾 sheet 开关(macOS 专属)。
    @State private var showScreenCopilot = false
    #endif
    #if os(iOS)
    /// 当前窗口横向 size class。iPhone Duo 外屏是 compact，内屏是 regular。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// 当前窗口纵向 size class。大屏手机横屏常见 compact，这时不开侧栏。
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// 内屏 / iPad 等宽高都够的窗口走分栏；外屏和普通 iPhone 继续单栏。
    private var usesSplitNavigation: Bool {
        AdaptiveLayoutPolicy.usesSplitNavigation(
            horizontal: horizontalSizeClass,
            vertical: verticalSizeClass
        )
    }

    /// 当前窗口可用宽度。由 onGeometryChange 上报，折叠、旋转、分屏都会更新。
    /// 初始为 0：首帧还没测到宽度时先不要开 inspector，避免误挤对话列。
    /// 宽度仍为 0 时，分栏先走并排列，避免 Duo 内屏竖屏先画出叠层侧栏。
    @State private var availableWindowWidth: CGFloat = 0

    /// 窄的 regular 窗口里，系统分栏会叠住对话。这时改用自己的并排列。
    private var usesManualSplitColumns: Bool {
        AdaptiveLayoutPolicy.usesManualSplitColumns(
            usesSplitNavigation: usesSplitNavigation,
            availableWidth: availableWindowWidth
        )
    }

    /// 并排侧栏是否展开。系统分栏用 columnVisibility；窄窗口并排也跟同一个开关。
    private var manualSidebarVisible: Bool {
        columnVisibility != .detailOnly
    }

    /// Duo 内屏虽然是 regular 分栏，但宽度不够同时放下侧栏、对话和 Artifacts inspector。
    private var usesArtifactInspector: Bool {
        AdaptiveLayoutPolicy.usesArtifactInspector(
            usesSplitNavigation: usesSplitNavigation,
            availableWidth: availableWindowWidth
        )
    }

    /// 分栏但窗口不够宽时，Artifacts 仍走 sheet；够宽时交给 inspector，避免两边同时弹出。
    private var artifactSheetPresented: Binding<Bool> {
        Binding(
            get: { viewModel.showArtifactPanel && !usesArtifactInspector },
            set: { isPresented in
                if !isPresented {
                    viewModel.showArtifactPanel = false
                }
            }
        )
    }

    /// 够宽时才把 Artifacts 交给 inspector。宽度变化时不重建 MainContentView，避免对话滚动和输入状态丢失。
    private var artifactInspectorPresented: Binding<Bool> {
        Binding(
            get: { viewModel.showArtifactPanel && usesArtifactInspector },
            set: { isPresented in
                if !isPresented {
                    viewModel.showArtifactPanel = false
                }
            }
        )
    }
    #endif

    var body: some View {
        Group {
            #if os(iOS)
            // 折叠切屏时按 size class 换壳，会话选中状态留在 viewModel 里。
            if usesSplitNavigation {
                iOSRegularBody
            } else {
                iOSBody
            }
            #else
            desktopBody
            #endif
        }
        #if os(iOS)
        // 用窗口实际宽度决定分栏方式和 Artifacts 走 inspector 还是 sheet；不看设备型号、idiom 或朝向。
        // 背景 GeometryReader 在 Duo 上会一直报 0，旋转后也不会更新，所以改读当前视图尺寸。
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            availableWindowWidth = width
        }
        // 切进内屏分栏时收起外屏打开的会话 sheet，避免折叠回外屏后又冒出来。
        .onChange(of: usesSplitNavigation) { _, isSplit in
            if isSplit {
                showConversations = false
                // 进入分栏时展开侧栏，避免 Duo 内屏刚打开时只剩对话列、找不到会话列表。
                columnVisibility = .all
            }
        }
        #endif
        // 设备码授权:从输入栏发起(设置已关)时用这个全局 sheet 展示验证码。
        // 从设置页发起时,设置本身是 sheet,再叠一个 sheet 会被 macOS 排到设置关闭后才显示 ——
        // 那种情况改由设置页 GitHubConnectionCard 内联展示;这里用 !showSettings 门控避免重复弹出。
        .sheet(item: Binding(
            get: { showSettings ? nil : viewModel.gitHubPendingDeviceCode },
            set: { if $0 == nil { viewModel.cancelGitHubDeviceFlow() } }
        )) { device in
            GitHubDeviceCodeSheet(device: device) {
                viewModel.cancelGitHubDeviceFlow()
            }
        }
    }

    private var desktopBody: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(viewModel: viewModel, onOpenSettings: {
                showSettings = true
            })
        } detail: {
            MainContentView(viewModel: viewModel, showSettings: $showSettings)
                .inspector(isPresented: $viewModel.showArtifactPanel) {
                    ArtifactPreviewPanel(viewModel: viewModel)
                        .inspectorColumnWidth(min: 300, ideal: 420, max: 720)
                }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                ModeTabsView(viewModel: viewModel)
                    .frame(maxWidth: 500)
            }
            #if os(iOS)
            ToolbarItem(placement: .topBarTrailing) {
                settingsButton
            }
            #else
            // [ScreenCopilot] Mac 工具栏入口:实时屏幕副驾。
            ToolbarItem(placement: .primaryAction) {
                screenCopilotButton
            }
            // [VoiceJournal] Mac 工具栏入口:语音随手记。
            ToolbarItem(placement: .primaryAction) {
                voiceJournalButton
            }
            // [MeetingNotes] Mac 工具栏入口:录音/会议转写。
            ToolbarItem(placement: .primaryAction) {
                meetingNotesButton
            }
            ToolbarItem(placement: .primaryAction) {
                artifactToggleButton
            }
            ToolbarItem(placement: .primaryAction) {
                settingsButton
            }
            #endif
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(viewModel: viewModel)
                #if os(macOS)
                .frame(width: 960, height: 660)
                #endif
        }
        .sheet(isPresented: $viewModel.showCommandPalette) {
            CommandPaletteView(viewModel: viewModel)
        }
        // [MeetingNotes] 录音/会议转写工具。
        .sheet(isPresented: $showMeetingNotes) {
            MeetingNotesView(viewModel: viewModel)
        }
        // [VoiceJournal] 语音随手记(跨平台)。
        .sheet(isPresented: $showVoiceJournal) {
            voiceJournalSheet
        }
        #if os(macOS)
        // [ScreenCopilot] 实时屏幕副驾(macOS 专属)。
        .sheet(isPresented: $showScreenCopilot) {
            screenCopilotSheet
        }
        #endif
        // [生成式 UI] AI 现做交互工具面板(macOS sheet,与 Artifacts inspector 互不抢位)。
        .sheet(isPresented: $viewModel.showGenerativeToolPanel) {
            GenerativeToolPanel(viewModel: viewModel)
                #if os(macOS)
                .frame(width: 540, height: 640)
                #endif
        }
    }

    // [VoiceJournal] 语音随手记 sheet 内容(两端共用主体,平台各自包装)。
    private var voiceJournalSheet: some View {
        NavigationStack {
            ScrollView {
                VoiceJournalView(viewModel: viewModel)
                    .padding(.horizontal, 20).padding(.vertical, 18)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("语音随手记")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        if SpeechRecognizer.shared.isRecording { SpeechRecognizer.shared.stop() }
                        showVoiceJournal = false
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 620)
        #else
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        #endif
    }

    #if os(macOS)
    // [ScreenCopilot] 实时屏幕副驾 sheet 内容。
    private var screenCopilotSheet: some View {
        NavigationStack {
            ScrollView {
                ScreenCopilotView(viewModel: viewModel)
                    .padding(.horizontal, 20).padding(.vertical, 18)
            }
            .scrollIndicators(.hidden)
            .navigationTitle("实时屏幕副驾")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") {
                        // 关面板默认停掉看屏(隐私:不留后台偷看)。
                        ScreenCopilotService.shared.stop()
                        showScreenCopilot = false
                    }
                }
            }
        }
        .frame(minWidth: 600, minHeight: 660)
    }
    #endif

    #if os(iOS)
    private var iOSBody: some View {
        NavigationStack {
            MainContentView(
                viewModel: viewModel,
                showSettings: $showSettings,
                onOpenMeetingNotes: {
                    showMeetingNotes = true // pragma: allowlist secret
                },
                onOpenVoiceJournal: {
                    showVoiceJournal = true // pragma: allowlist secret
                }
            )
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        conversationsButton
                    }
                    ToolbarItem(placement: .principal) {
                        iOSNavigationIdentity
                    }
                    // 更多工具已并进对话列的「更多操作」，窄导航栏只留新建，避免按钮掉出工具栏。
                    ToolbarItem(placement: .topBarTrailing) {
                        newConversationButton
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        .tint(iOSModeTint)
        .accessibilityIdentifier("kown.layout.compact")
        .sheet(isPresented: $showConversations) {
            NavigationStack {
                SidebarView(
                    viewModel: viewModel,
                    onOpenSettings: {
                        showConversations = false
                        showSettings = true
                    },
                    onSelectConversation: {
                        showConversations = false
                    }
                )
                .navigationTitle("会话")
                .navigationBarTitleDisplayMode(.inline)
                .toolbarBackground(.hidden, for: .navigationBar)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { showConversations = false }
                            .font(.callout.weight(.semibold))
                    }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(.regularMaterial)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
        }
        .sheet(isPresented: $viewModel.showCommandPalette) {
            CommandPaletteView(viewModel: viewModel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
        }
        .sheet(isPresented: $viewModel.showArtifactPanel) {
            ArtifactPreviewPanel(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        // [生成式 UI] AI 现做交互工具面板(iOS sheet)。
        .sheet(isPresented: $viewModel.showGenerativeToolPanel) {
            GenerativeToolPanel(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        // [MeetingNotes] 录音/会议转写工具(iOS)。
        .sheet(isPresented: $showMeetingNotes) {
            MeetingNotesView(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        // [VoiceJournal] 语音随手记(iOS 紧凑布局)。
        .sheet(isPresented: $showVoiceJournal) {
            voiceJournalSheet
        }
    }

    /// 内屏 / iPad 宽窗口：左侧会话栏 + 右侧对话。
    /// 窗口够宽时 Artifacts 用 inspector；Duo 内屏不够宽时改回与紧凑壳相同的 sheet。
    /// 窄的 regular 窗口不用 NavigationSplitView，避免 iPhone 把侧栏叠在对话上。
    private var iOSRegularBody: some View {
        Group {
            if usesManualSplitColumns {
                iOSManualSplitBody
            } else {
                iOSNavigationSplitBody
            }
        }
        .tint(iOSModeTint)
        // 容器标识不能盖掉侧栏自己的 kown.sidebar，否则端到端测试找不到会话栏。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.layout.split")
        // 窗口不够宽时，Artifacts 与紧凑布局一样用整页 sheet，样式保持一致。
        .sheet(isPresented: artifactSheetPresented) {
            ArtifactPreviewPanel(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
        }
        .sheet(isPresented: $viewModel.showCommandPalette) {
            CommandPaletteView(viewModel: viewModel)
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
        }
        // [生成式 UI] 宽窗口仍用 sheet，避免和 Artifacts inspector 抢同一列。
        .sheet(isPresented: $viewModel.showGenerativeToolPanel) {
            GenerativeToolPanel(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        // [MeetingNotes] 录音/会议转写工具(iOS 宽窗口)。
        .sheet(isPresented: $showMeetingNotes) {
            MeetingNotesView(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
        }
        // [VoiceJournal] 语音随手记(iOS 宽窗口)。
        .sheet(isPresented: $showVoiceJournal) {
            voiceJournalSheet
        }
    }

    /// 够宽的分栏窗口继续用系统 NavigationSplitView。
    private var iOSNavigationSplitBody: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                viewModel: viewModel,
                onOpenSettings: {
                    showSettings = true // pragma: allowlist secret
                }
            )
            // 限制侧栏宽度，给中间对话列留下可用空间，避免 Duo 内屏被挤扁。
            .navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 380)
            // 容器标识不能盖掉侧栏里的设置、搜索和新建按钮，否则端到端测试点不到这些入口。
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("kown.sidebar")
        } detail: {
            iOSSplitDetail
        }
        // iPhone 上默认样式可能改回叠层。够宽时也要求并排，避免旋转后侧栏盖住对话。
        .navigationSplitViewStyle(.balanced)
    }

    /// 窄的 regular 窗口：侧栏和对话并排，对话列不再被侧栏盖住。
    private var iOSManualSplitBody: some View {
        HStack(spacing: 0) {
            if manualSidebarVisible {
                NavigationStack {
                    SidebarView(
                        viewModel: viewModel,
                        onOpenSettings: {
                            showSettings = true // pragma: allowlist secret
                        }
                    )
                }
                // 侧栏固定宽度，把剩下的空间留给对话列。
                .frame(width: 300)
                // 手动并排时同样把侧栏收成容器，子按钮保留自己的名称和标识。
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("kown.sidebar")
                Divider()
            }
            NavigationStack {
                iOSSplitDetail
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            // 窄窗口也保留收起侧栏，对话列可以暂时占满内屏。
                            Button {
                                columnVisibility = manualSidebarVisible ? .detailOnly : .all
                            } label: {
                                Image(systemName: "sidebar.left")
                            }
                            .accessibilityLabel(manualSidebarVisible ? "Hide Sidebar" : "Show Sidebar")
                        }
                    }
            }
        }
    }

    /// 分栏右侧的对话列。宽窗口和窄窗口共用，Artifacts 仍按宽度决定 inspector 或 sheet。
    private var iOSSplitDetail: some View {
        // 对话列保持同一个 MainContentView。窗口够宽时 inspector 才展开；
        // Duo 内屏不够宽时 inspector 保持关闭，Artifacts 改走下方 sheet。
        MainContentView(
            viewModel: viewModel,
            showSettings: $showSettings,
            onOpenMeetingNotes: {
                showMeetingNotes = true // pragma: allowlist secret
            },
            onOpenVoiceJournal: {
                showVoiceJournal = true // pragma: allowlist secret
            }
        )
        .inspector(isPresented: artifactInspectorPresented) {
            ArtifactPreviewPanel(viewModel: viewModel)
                .inspectorColumnWidth(min: 280, ideal: 360, max: 520)
        }
        .toolbar {
            // 分栏对话列同样只留新建；更多工具在「更多操作」菜单里。
            ToolbarItem(placement: .topBarTrailing) {
                newConversationButton
            }
        }
    }

    private var iOSNavigationIdentity: some View {
        let tint = viewModel.currentMode.kownTint
        return HStack(spacing: 9) {
            Image("AppIcon")
                .resizable()
                .scaledToFill()
                .frame(width: 26, height: 26)
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
                }

            VStack(alignment: .leading, spacing: 1) {
                Text(iOSConversationTitle)
                    .font(.subheadline.weight(.heavy))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(viewModel.currentMode.localizedDisplayName)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
        .frame(maxWidth: usesSplitNavigation ? 280 : 156, alignment: .leading)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(tint.opacity(0.14), lineWidth: 1)
        }
    }

    private var iOSConversationTitle: String {
        let title = viewModel.selectedConversation?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty || title == "New Conversation" ? "Kown" : title
    }
    #endif

    /// 切换 Artifacts 预览面板。常驻显示(不依赖检测),无 artifact 时面板给空态。
    private var artifactToggleButton: some View {
        Button {
            viewModel.showArtifactPanel.toggle()
        } label: {
            Image(systemName: viewModel.showArtifactPanel ? "rectangle.righthalf.inset.filled" : "rectangle.righthalf.inset.filled")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                #endif
        }
        .help("Artifacts 预览")
    }

    // [MeetingNotes] 工具栏按钮:打开录音/会议转写工具。
    private var meetingNotesButton: some View {
        Button {
            showMeetingNotes = true
        } label: {
            Image(systemName: "waveform.badge.mic")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                #endif
        }
        .help("录音 / 会议转写 → AI 纪要")
    }

    // [VoiceJournal] 工具栏按钮:打开语音随手记。
    private var voiceJournalButton: some View {
        Button {
            showVoiceJournal = true
        } label: {
            Image(systemName: "mic.badge.plus")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                #endif
        }
        .help("语音随手记 → 自动打标归档")
    }

    #if os(macOS)
    // [ScreenCopilot] 工具栏按钮:打开实时屏幕副驾(macOS)。
    private var screenCopilotButton: some View {
        Button {
            showScreenCopilot = true
        } label: {
            Image(systemName: "eye")
        }
        .help("实时屏幕副驾:看屏 + 基于屏幕内容提问")
    }
    #endif

    private var settingsButton: some View {
        Button {
            showSettings = true
        } label: {
            Image(systemName: "gearshape")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                .overlay {
                    Circle().strokeBorder(viewModel.currentMode.kownTint.opacity(0.12), lineWidth: 1)
                }
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .help("设置")
    }

    private var commandPaletteButton: some View {
        Button {
            viewModel.showCommandPalette = true
        } label: {
            Image(systemName: "command")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                .overlay {
                    Circle().strokeBorder(viewModel.currentMode.kownTint.opacity(0.12), lineWidth: 1)
                }
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .help("命令面板")
    }

    private var conversationsButton: some View {
        Button {
            showConversations = true
        } label: {
            Image(systemName: "sidebar.left")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                .overlay {
                    Circle().strokeBorder(viewModel.currentMode.kownTint.opacity(0.12), lineWidth: 1)
                }
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        .accessibilityLabel("会话列表")
        #endif
        .help("会话列表")
    }

    #if os(iOS)
    private var utilityMenuButton: some View {
        Menu {
            Button {
                viewModel.showCommandPalette = true
            } label: {
                Label("命令面板", systemImage: "command")
            }
            Button {
                viewModel.showArtifactPanel = true
            } label: {
                Label("Artifacts 预览", systemImage: "rectangle.righthalf.inset.filled")
            }
            // [MeetingNotes] iOS「更多操作」菜单入口。
            Button {
                showMeetingNotes = true
            } label: {
                Label("会议纪要", systemImage: "waveform.badge.mic")
            }
            // [VoiceJournal] iOS「更多操作」菜单入口。
            Button {
                showVoiceJournal = true
            } label: {
                Label("语音随手记", systemImage: "mic.badge.plus")
            }
            Button {
                showSettings = true
            } label: {
                Label("厂商配置", systemImage: "gearshape")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                .overlay {
                    Circle().strokeBorder(viewModel.currentMode.kownTint.opacity(0.12), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .help("更多操作")
    }
    #endif

    private var newConversationButton: some View {
        Button {
            viewModel.newConversation(mode: viewModel.currentMode)
        } label: {
            Image(systemName: "square.and.pencil")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 36, height: 36)
                .background(
                    LinearGradient(
                        colors: [iOSModeTint.opacity(0.98), viewModel.currentMode.kownSecondaryTint.opacity(0.78)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Circle()
                )
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                }
                .shadow(color: iOSModeTint.opacity(0.20), radius: 10, x: 0, y: 5)
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .help("新建会话")
    }

    #if os(iOS)
    private var iOSModeTint: Color { viewModel.currentMode.kownTint }
    #endif
}