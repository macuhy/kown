import SwiftUI

struct RootView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showSettings = false
    @State private var showConversations = false
    @State private var columnVisibility: NavigationSplitViewVisibility = .all
    /// 内置 iPhone Duo 形态预览模式（auto / 外屏 5.4" / 内屏 7.6"）。
    @AppStorage(DuoPreviewMode.storageKey) private var duoPreviewModeRaw: String = DuoPreviewMode.auto.rawValue
    /// 跨平台窗口尺寸，用于实时解析 `iPhoneDuoLayoutContext`。
    @State private var rootWindowSize: CGSize = .zero
    /// 记录内屏分栏下用户偏好的侧栏展开状态，确保外屏↔内屏折展往返与双栏工作台开关时不丢失用户习惯。
    @State private var rememberedInnerSidebarVisible = true
    /// 上一次已完成折展事务落定的状态快照，用于屏蔽折展瞬态 1 帧窗口宽与 posture 不同步导致的 Sheet 闪弹。
    @State private var lastSettledFoldState: DuoFoldShellState?
    /// Duo 折痕双栏 Studio 工作台与外屏展开一键升舱协调器。
    @State private var duoWorkbench = DuoWorkbenchCoordinator.shared
    /// 内外屏所有 SidebarView 共享的搜索词 / 标签 / 折叠文件夹 / 回收站视图状态，折展或开关工作台重建侧栏时不丢失。
    @State private var sidebarFilterState = SidebarFilterState()
    /// 程序编排（折展事务 / 工作台联动）写入 columnVisibility 的目标侧栏可见性；对应的 onChange 不记为用户偏好。
    @State private var programmaticSidebarTarget: Bool?
    // [MeetingNotes] 录音/会议转写工具 sheet 开关。
    @State private var showMeetingNotes = false
    // [VoiceJournal] 语音随手记 sheet 开关(跨平台)。
    @State private var showVoiceJournal = false
    /// 669×951 笔记本上下分屏工作台比例预设（默认 50/50 锁定物理折痕）。
    @State private var workbenchSplitRatio: DuoWorkbenchSplitRatioPreset = .balanced
    /// 空会话页上收的稳定弹窗路由（60 秒向导 / 预览舞台 / 小程序表单），避免新轮次到达销毁子视图闪退。
    @State private var emptyStateModalRoute: EmptyStateModalRoute? = nil
    #if os(macOS)
    // [ScreenCopilot] 实时屏幕副驾 sheet 开关(macOS 专属)。
    @State private var showScreenCopilot = false
    /// 深链 `kown://workspace` 在 macOS 端打开 AI 工作台中心的顶层 sheet 开关。
    @State private var showWorkspaceHub = false
    #endif
    #if os(iOS)
    /// 从侧栏打开的工具页。放在最外层，折叠和展开时不会跟着侧栏一起消失。
    @State private var sidebarSheet: SidebarSheet?
    /// 工具页关掉后要不要回到会话列表。
    @State private var reopensConversations = false
    /// 当前窗口横向 size class。iPhone Duo 外屏是 compact，内屏是 regular。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    /// 当前窗口纵向 size class。大屏手机横屏常见 compact，这时不开侧栏。
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    /// 内屏 / iPad 等宽高都够的窗口走分栏；外屏和普通 iPhone 继续单栏。
    /// 若用户开启内置形态预览，则按预览形态联动切换单栏/分栏壳层。
    private var usesSplitNavigation: Bool {
        switch duoPreviewMode {
        case .outer54:
            return false
        case .inner76, .inner76Laptop:
            return true
        case .auto:
            return AdaptiveLayoutPolicy.usesSplitNavigation(
                horizontal: horizontalSizeClass,
                vertical: verticalSizeClass
            )
        }
    }

    /// 当前窗口可用宽度。由 onGeometryChange 上报，折叠、旋转、分屏都会更新。
    /// 初始为 0：首帧还没测到宽度时先不要开 inspector，避免误挤对话列。
    /// 宽度仍为 0 时，分栏先走并排列，避免 Duo 内屏竖屏先画出叠层侧栏。
    @State private var availableWindowWidth: CGFloat = 0
    /// 当前窗口可用高度。和宽度一起判断是不是横屏。分栏左侧不再按右侧状态条补外边距。
    @State private var availableWindowHeight: CGFloat = 0
    /// 窗口四边安全区。折痕几何真源必须基于「含安全区的完整窗口尺寸」计算，避免非零安全区下折痕漂移。
    @State private var windowSafeAreaTop: CGFloat = 0
    @State private var windowSafeAreaLeading: CGFloat = 0
    @State private var windowSafeAreaBottom: CGFloat = 0
    @State private var windowSafeAreaTrailing: CGFloat = 0
    /// 对话列报上来的右侧内容边距。含状态条让位和 16 点内边距。
    @State private var splitChatTrailingMargin: CGFloat = 0
    /// 已经加在分栏左侧的补齐。测量时要减掉，避免左右边距来回跳。
    @State private var splitLeadingBalance: CGFloat = 0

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

    /// 分栏但窗口不够宽且未启用 Duo 双栏 Studio 时，Artifacts 仍走 sheet；折展瞬态 1 帧内严禁闪弹 sheet。
    private var artifactSheetPresented: Binding<Bool> {
        Binding(
            get: {
                DuoFoldContinuityTransition.shouldPresentArtifactSheet(
                    showArtifactPanel: viewModel.showArtifactPanel,
                    usesArtifactInspector: usesArtifactInspector,
                    usesDuoSplitWorkbench: usesDuoSplitWorkbench,
                    isFoldTransitioning: isFoldTransitionPending,
                    isWorkbenchCollapsedToPill: duoWorkbench.isCollapsedToPill,
                    posture: duoLayoutContext.posture,
                    usesSplitNavigation: usesSplitNavigation
                )
            },
            set: { isPresented in
                if !isPresented {
                    duoWorkbench.closeWorkbench(on: viewModel)
                }
            }
        )
    }

    /// 分栏左侧不再按右侧内容边距补齐。右侧状态图标仍由对话列自己让开。
    private func refreshSplitLandscapeLeadingBalance() {
        guard usesSplitNavigation else {
            if splitLeadingBalance != 0 { splitLeadingBalance = 0 }
            return
        }
        let size = CGSize(width: availableWindowWidth, height: availableWindowHeight)
        // 侧栏内容从窗口左侧再留 16 点。安全区已经让开时，把这段也算进左边距。
        let leadingMargin = windowSafeAreaLeading + AdaptiveLayoutPolicy.splitColumnHorizontalInset
        let fallbackTrailing = windowSafeAreaTrailing
            + AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: size,
                safeArea: windowSafeAreaTrailing
            )
            + AdaptiveLayoutPolicy.splitColumnHorizontalInset
        // 对话列还没报边距时，先按安全区和状态条补齐估算，避免首帧左右差一截。
        let trailingMargin = splitChatTrailingMargin > 0 ? splitChatTrailingMargin : fallbackTrailing
        let balance = AdaptiveLayoutPolicy.splitLandscapeLeadingBalance(
            windowSize: size,
            leadingMargin: leadingMargin,
            trailingMargin: trailingMargin
        )
        if abs(splitLeadingBalance - balance) > 0.5 {
            splitLeadingBalance = balance
        }
    }

    /// 够宽时才把 Artifacts 交给 inspector。宽度变化时不重建 MainContentView，避免对话滚动和输入状态丢失。
    private var artifactInspectorPresented: Binding<Bool> {
        Binding(
            get: { viewModel.showArtifactPanel && usesArtifactInspector },
            set: { isPresented in
                if !isPresented {
                    duoWorkbench.closeWorkbench(on: viewModel)
                }
            }
        )
    }
    #endif

    /// 含安全区的完整物理窗口尺寸（折痕真源入参）。
    private var fullPhysicalWindowSize: CGSize {
        #if os(iOS)
        if duoPreviewMode != .auto, let simulated = duoPreviewMode.simulatedViewportSize {
            return simulated
        }
        if availableWindowWidth > 0, availableWindowHeight > 0 {
            return CGSize(
                width: availableWindowWidth + windowSafeAreaLeading + windowSafeAreaTrailing,
                height: availableWindowHeight + windowSafeAreaTop + windowSafeAreaBottom
            )
        }
        return rootWindowSize
        #else
        return duoLayoutContext.containerSize
        #endif
    }

    /// 用于判定 Duo 折痕工作台与物理折痕分栏的有效完整窗口宽度。
    private var duoWorkbenchEffectiveWidth: CGFloat {
        let width = fullPhysicalWindowSize.width
        return width > 0 ? width : duoLayoutContext.containerSize.width
    }

    /// 用于判定折痕走向与上下分屏的有效完整窗口高度（与 `duoWorkbenchEffectiveWidth` 同源）。
    private var duoWorkbenchEffectiveHeight: CGFloat {
        let height = fullPhysicalWindowSize.height
        return height > 0 ? height : duoLayoutContext.containerSize.height
    }

    /// 当前 7.6" 内屏工作台分屏壳层形态：
    /// - 951×669 书本横展：`.sideBySide`（左对话 + 右工作台）；
    /// - 669×951 笔记本竖持：`.clamshellTopBottom`（上工作台 + 下对话）；
    /// - 其余形态：`.none`。
    private var duoWorkbenchSplitLayout: DuoWorkbenchSplitLayout {
        AdaptiveLayoutPolicy.duoWorkbenchSplitLayout(
            posture: duoLayoutContext.posture,
            availableWidth: duoWorkbenchEffectiveWidth,
            availableHeight: duoWorkbenchEffectiveHeight
        )
    }

    /// 是否处于 iPhone Duo 7.6" 内屏工作台分屏条件（含 951×669 左右分屏与 669×951 笔记本上下分屏）。
    private var usesDuoSplitWorkbench: Bool {
        duoWorkbenchSplitLayout.isActive
    }

    /// 生成式交互工具弹窗绑定：7.6" 内屏分屏态下不弹全屏 `.sheet`，改为自动路由到双栏 Studio `.tool` 标签页。
    private var generativeToolSheetPresented: Binding<Bool> {
        Binding(
            get: {
                viewModel.showGenerativeToolPanel
                    && !DuoRootIntegrationPolicy.shouldRouteGenerativeToolToWorkbench(splitLayout: duoWorkbenchSplitLayout)
            },
            set: { viewModel.showGenerativeToolPanel = $0 }
        )
    }

    private struct OverlayNavigationSignal: Equatable {
        let dismissRequest: Int
        let openWorkspaceHubRequest: Int
    }

    private var overlayNavigationSignal: OverlayNavigationSignal {
        OverlayNavigationSignal(
            dismissRequest: viewModel.dismissAllOverlaysRequest,
            openWorkspaceHubRequest: viewModel.openWorkspaceHubRequest
        )
    }

    /// 程序编排侧栏显隐：记下目标值，让 columnVisibility 的 onChange 不把它误记为用户偏好。
    private func applyProgrammaticSidebarVisibility(_ visible: Bool, animation: Animation) {
        let target: NavigationSplitViewVisibility = visible ? .all : .detailOnly
        guard columnVisibility != target else { return }
        programmaticSidebarTarget = visible
        withAnimation(animation) {
            columnVisibility = target
        }
    }

    /// Duo 折痕双栏 Studio 当前是否处于展开激活状态。
    private var duoWorkbenchActive: Bool {
        usesDuoSplitWorkbench && viewModel.showArtifactPanel
    }

    #if os(macOS)
    /// macOS 在宽屏下继续用系统 `.inspector`，切到 Duo 内屏预览/窄宽内屏态时改走中央折痕双栏 Studio。
    private var desktopInspectorPresented: Binding<Bool> {
        Binding(
            get: { viewModel.showArtifactPanel && !usesDuoSplitWorkbench },
            set: { isPresented in
                if !isPresented {
                    duoWorkbench.closeWorkbench(on: viewModel)
                }
            }
        )
    }
    #endif

    private var duoPreviewMode: DuoPreviewMode {
        DuoPreviewMode(rawValue: duoPreviewModeRaw) ?? .auto
    }

    private var duoLayoutContext: iPhoneDuoLayoutContext {
        #if os(iOS)
        let physicalSize = availableWindowWidth > 0 && availableWindowHeight > 0
            ? CGSize(
                width: availableWindowWidth + windowSafeAreaLeading + windowSafeAreaTrailing,
                height: availableWindowHeight + windowSafeAreaTop + windowSafeAreaBottom
            )
            : rootWindowSize
        return iPhoneDuoLayoutContext.resolve(
            containerSize: physicalSize,
            horizontalSizeClass: horizontalSizeClass,
            verticalSizeClass: verticalSizeClass,
            previewMode: duoPreviewMode,
            isMacOS: false
        )
        #else
        return iPhoneDuoLayoutContext.resolve(
            containerSize: rootWindowSize,
            horizontalSizeClass: nil,
            verticalSizeClass: nil,
            previewMode: duoPreviewMode,
            isMacOS: true
        )
        #endif
    }

    private struct DuoFoldShellState: Equatable {
        let usesSplitNavigation: Bool
        let posture: DuoDisplayPosture
    }

    private var currentFoldState: DuoFoldShellState {
        #if os(iOS)
        return DuoFoldShellState(
            usesSplitNavigation: usesSplitNavigation,
            posture: duoLayoutContext.posture
        )
        #else
        return DuoFoldShellState(
            usesSplitNavigation: !duoLayoutContext.isOuterCompact,
            posture: duoLayoutContext.posture
        )
        #endif
    }

    /// 折展瞬态判定：当前壳层状态已变化但单一权威折展事务尚未落定。
    private var isFoldTransitionPending: Bool {
        guard let settled = lastSettledFoldState else { return false }
        return settled != currentFoldState
    }

    var body: some View {
        DuoPreviewStage(
            context: duoLayoutContext,
            onResetAuto: {
                withAnimation(DuoMotionCurve.stageSpring) {
                    duoPreviewModeRaw = DuoPreviewMode.auto.rawValue
                }
            }
        ) {
            Group {
                #if os(iOS)
                // 折叠切屏时按 size class 换壳，会话选中状态留在 viewModel 里。
                // 外屏和内屏共用同一套结构，只有 iPad 横屏这类更宽的窗口才换成系统分栏。
                iOSSheets(
                    Group {
                        if usesSplitNavigation && !usesManualSplitColumns {
                            iOSRegularBody.kownEraseToAnyView()
                        } else {
                            iOSSharedBody.kownEraseToAnyView()
                        }
                    }
                    .tint(iOSModeTint)
                    .kownEraseToAnyView()
                )
                #else
                desktopBody.kownEraseToAnyView()
                #endif
            }
        }
        .duoLayoutContext(duoLayoutContext)
        .environment(\.isDuoWorkbenchSplitActive, duoWorkbenchActive)
        .environment(\.duoWorkbenchSplitLayout, duoWorkbenchActive ? duoWorkbenchSplitLayout : .none)
        .onAppear {
            if lastSettledFoldState == nil {
                lastSettledFoldState = currentFoldState
            }
        }
        .kownEraseToAnyView()
        // 双栏工作台开/关与用户手动侧栏偏好拆离：打开时临时收起侧栏不覆盖 rememberedInnerSidebarVisible，关闭后自动恢复。
        .onChange(of: duoWorkbenchActive) { wasActive, isActive in
            guard wasActive != isActive else { return }
            #if os(iOS)
            guard usesSplitNavigation, !isFoldTransitionPending else { return }
            #else
            guard !duoLayoutContext.isOuterCompact, !isFoldTransitionPending else { return }
            #endif
            let targetVisible = DuoFoldContinuityTransition.sidebarVisibilityForWorkbenchToggle(
                isWorkbenchActive: isActive,
                rememberedInnerSidebarVisible: rememberedInnerSidebarVisible
            )
            applyProgrammaticSidebarVisibility(
                targetVisible,
                animation: DuoMotionCurve.layoutSpring
            )
        }
        // 单一权威折展事务：合并 usesSplitNavigation 与 duoLayoutContext.posture 监听，彻底消除多路竞态与闪弹 Sheet。
        .onChange(of: currentFoldState) { oldState, newState in
            handleFoldStateChange(from: oldState, to: newState)
        }
        // 合并跨平台窗口尺寸监听并补齐有限值校验与 >= 0.5pt 容差，消除双注册与亚像素抖动重排。
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            guard size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0 else { return }
            let widthChanged = abs(rootWindowSize.width - size.width) >= 0.5
            let heightChanged = abs(rootWindowSize.height - size.height) >= 0.5
            guard widthChanged || heightChanged else { return }
            rootWindowSize = size
            #if os(iOS)
            availableWindowWidth = size.width
            availableWindowHeight = size.height
            refreshSplitLandscapeLeadingBalance()
            #endif
        }
        .kownEraseToAnyView()
        #if os(iOS)
        // 安全区用来计算完整物理窗口宽度与左右内容边距。量在补齐之前，补齐不会改安全区读数。
        .onGeometryChange(for: EdgeInsets.self) { proxy in
            proxy.safeAreaInsets
        } action: { insets in
            guard insets.top.isFinite, insets.leading.isFinite, insets.bottom.isFinite, insets.trailing.isFinite else { return }
            let topChanged = abs(windowSafeAreaTop - insets.top) >= 0.5
            let leadingChanged = abs(windowSafeAreaLeading - insets.leading) >= 0.5
            let bottomChanged = abs(windowSafeAreaBottom - insets.bottom) >= 0.5
            let trailingChanged = abs(windowSafeAreaTrailing - insets.trailing) >= 0.5
            guard topChanged || leadingChanged || bottomChanged || trailingChanged else { return }
            windowSafeAreaTop = insets.top
            windowSafeAreaLeading = insets.leading
            windowSafeAreaBottom = insets.bottom
            windowSafeAreaTrailing = insets.trailing
            refreshSplitLandscapeLeadingBalance()
        }
        .onChange(of: columnVisibility) { _, next in
            // 仅在非工作台激活、非折展瞬态、且不是程序编排写入的分栏切换才更新用户记忆偏好。
            let nextVisible = next != .detailOnly
            let programmaticTarget = programmaticSidebarTarget
            programmaticSidebarTarget = nil
            guard DuoFoldContinuityTransition.shouldRecordSidebarPreference(
                nextSidebarVisible: nextVisible,
                programmaticTargetVisible: programmaticTarget,
                usesSplitNavigation: usesSplitNavigation,
                isWorkbenchActive: duoWorkbenchActive,
                isFoldTransitionPending: isFoldTransitionPending
            ) else { return }
            rememberedInnerSidebarVisible = nextVisible
        }
        // 真机物理折展（horizontalSizeClass 跃迁）时自动退出模拟形态预览，避免被锁死在模拟视口。
        .onChange(of: horizontalSizeClass) { oldClass, newClass in
            let next = DuoPreviewMode.resolvedAfterRealSizeClassChange(
                current: duoPreviewMode,
                oldHorizontal: oldClass,
                newHorizontal: newClass,
                isPhysicalDevice: DuoPreviewMode.isRunningOnPhysicalDevice
            )
            if next != duoPreviewMode {
                duoPreviewModeRaw = next.rawValue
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
        .kownEraseToAnyView()
        // 深链全局弹窗清场与工作台直达（合并单监听，保证先关遮挡层再开目标页）+ 生成式工具自动切入 Duo Studio `.tool` 标签页。
        .onChange(of: overlayNavigationSignal) { oldSignal, newSignal in
            handleOverlayNavigationChange(from: oldSignal, to: newSignal)
        }
        .onChange(of: viewModel.showGenerativeToolPanel) { _, isPresented in
            if isPresented {
                routeGenerativeToolToWorkbenchIfNeeded()
            }
        }
        .onChange(of: duoWorkbenchSplitLayout) { _, _ in
            routeGenerativeToolToWorkbenchIfNeeded()
        }
        .kownEraseToAnyView()
    }

    private var desktopBody: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                viewModel: viewModel,
                onOpenSettings: {
                    showSettings = true // pragma: allowlist secret
                },
                sharedFilterState: sidebarFilterState
            )
        } detail: {
            desktopDetailArea
                #if os(macOS)
                .inspector(isPresented: desktopInspectorPresented) {
                    DuoWorkbenchHostView(viewModel: viewModel, coordinator: duoWorkbench)
                        .inspectorColumnWidth(min: 300, ideal: 440, max: 760)
                }
                #else
                .inspector(isPresented: $viewModel.showArtifactPanel) {
                    DuoWorkbenchHostView(viewModel: viewModel, coordinator: duoWorkbench)
                        .inspectorColumnWidth(min: 300, ideal: 420, max: 720)
                }
                #endif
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
        .kownEraseToAnyView()
        .sheet(isPresented: $viewModel.showCommandPalette) {
            CommandPaletteView(viewModel: viewModel)
        }
        // [MeetingNotes] 录音/会议转写工具。
        .sheet(isPresented: $showMeetingNotes) {
            MeetingNotesView(viewModel: viewModel)
        }
        .kownEraseToAnyView()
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
        .kownEraseToAnyView()
        // [生成式 UI] AI 现做交互工具面板(macOS sheet,与 Artifacts inspector 互不抢位；内屏分屏预览时自动进 Studio `.tool`)。
        .sheet(isPresented: generativeToolSheetPresented) {
            GenerativeToolPanel(viewModel: viewModel)
                #if os(macOS)
                .frame(width: 540, height: 640)
                #endif
        }
        .kownEraseToAnyView()
        #if os(macOS)
        .sheet(isPresented: $showWorkspaceHub) {
            WorkspaceHubView(
                viewModel: viewModel,
                onOpenSettings: {
                    showSettings = true // pragma: allowlist secret
                }
            )
            .frame(minWidth: 760, minHeight: 620)
        }
        .kownEraseToAnyView()
        #endif
    }

    // MARK: - Duo 折展姿态与双栏工作台编排

    @ViewBuilder
    private var desktopDetailArea: some View {
        if duoWorkbenchActive {
            let paneWidths = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(
                totalWidth: duoWorkbenchEffectiveWidth,
                hingeGutter: duoLayoutContext.hingeGutter
            )
            HStack(spacing: 0) {
                MainContentView(viewModel: viewModel, showSettings: $showSettings)
                    .kownEraseToAnyView()
                    .frame(width: paneWidths.chatWidth > 0 ? paneWidths.chatWidth : nil)
                    .frame(maxWidth: paneWidths.chatWidth > 0 ? nil : .infinity)
                DuoHingeGutterDivider(width: duoLayoutContext.hingeGutter)
                DuoWorkbenchHostView(
                    viewModel: viewModel,
                    coordinator: duoWorkbench,
                    onClose: {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            duoWorkbench.closeWorkbench(on: viewModel)
                        }
                    }
                )
                .kownEraseToAnyView()
                .frame(width: paneWidths.workbenchWidth > 0 ? paneWidths.workbenchWidth : nil)
                .frame(maxWidth: paneWidths.workbenchWidth > 0 ? nil : .infinity)
                .transition(.move(edge: .trailing).combined(with: .opacity))
            }
        } else {
            MainContentView(viewModel: viewModel, showSettings: $showSettings)
                .kownEraseToAnyView()
        }
    }

    /// 折展状态机单一权威事务：统一编排侧栏偏好、会话抽屉承接、工作台胶囊收纳/恢复与外屏展开一键升舱。
    private func handleFoldStateChange(from oldState: DuoFoldShellState, to newState: DuoFoldShellState) {
        lastSettledFoldState = newState
        guard oldState != newState else { return }

        let crossedSplitBoundary = oldState.usesSplitNavigation != newState.usesSplitNavigation
        let enteredOuter = newState.posture == .outerCompact
        let unfoldedFromOuter = DuoDisplayPosture.isFoldEscalationTransition(
            from: oldState.posture,
            to: newState.posture
        )

        guard crossedSplitBoundary || enteredOuter || unfoldedFromOuter else {
            #if os(iOS)
            refreshSplitLandscapeLeadingBalance()
            #endif
            return
        }

        let movingToSplit = newState.usesSplitNavigation && !enteredOuter
        let wasWorkbenchActive = viewModel.showArtifactPanel
        let wasWorkbenchCollapsedToPill = duoWorkbench.isCollapsedToPill
        #if os(iOS)
        let wasShowingConversations = showConversations
        #else
        let wasShowingConversations = false
        #endif
        let effectivePriorSidebarVisible = oldState.usesSplitNavigation
            ? (columnVisibility != .detailOnly)
            : rememberedInnerSidebarVisible

        let transition = DuoFoldContinuityTransition.resolve(
            movingToSplit: movingToSplit,
            wasShowingConversationsSheet: wasShowingConversations,
            wasShowingInlineSidebar: effectivePriorSidebarVisible,
            rememberedInnerSidebarVisible: rememberedInnerSidebarVisible,
            wasWorkbenchActive: wasWorkbenchActive,
            wasWorkbenchCollapsedToPill: wasWorkbenchCollapsedToPill,
            previousPosture: oldState.posture,
            nextPosture: newState.posture
        )

        rememberedInnerSidebarVisible = transition.rememberedInnerSidebarVisible
        #if os(iOS)
        if movingToSplit && wasShowingConversations && sidebarFilterState.isSearchFieldFocused {
            sidebarFilterState.pendingSearchFocusRestore = true
        }
        showConversations = transition.showConversationsSheet
        #endif

        if !movingToSplit {
            // 折叠回 5.4" 外屏：若工作台正在显示，自动收纳为顶栏可恢复胶囊（记住 Tab 与 PDF 页码），不弹 Sheet 盖死对话。
            if viewModel.showArtifactPanel {
                duoWorkbench.collapseToOuterPill(on: viewModel)
            }
            duoWorkbench.clearEscalationBanner()
        } else {
            // 从 5.4" 外屏物理展开到 7.6" 内屏：
            // 1. 若折叠前收纳了工作台胶囊且姿态已落定为非外屏，立即恢复双栏 Studio 与上次页码；
            //    外屏正开着会话抽屉时侧栏优先，工作台继续留在顶栏胶囊里待用户恢复。
            if transition.collapsedWorkbenchToPill, viewModel.showArtifactPanel {
                duoWorkbench.collapseToOuterPill(on: viewModel)
            } else if transition.showWorkbench, duoWorkbench.isCollapsedToPill, newState.posture != .outerCompact {
                duoWorkbench.restoreFromOuterPill(on: viewModel)
            }
            // 2. 评估是否滑出「外屏速查一键升舱」胶囊横幅（Direct 模式 + 最近一轮已完成或刚提问）。
            if transition.didUnfoldFromOuterCompact {
                viewModel.evaluateFoldEscalationOnUnfold(coordinator: duoWorkbench)
            }
        }

        applyProgrammaticSidebarVisibility(
            transition.showInlineSidebar,
            animation: DuoMotionCurve.stageSpring
        )
        #if os(iOS)
        refreshSplitLandscapeLeadingBalance()
        #endif
    }

    /// 深链 / Handoff 到达时统一收起遮挡主对话的模态层，并按需衔接打开工作台中心。
    private func handleOverlayNavigationChange(
        from oldSignal: OverlayNavigationSignal,
        to newSignal: OverlayNavigationSignal
    ) {
        let shouldDismiss = oldSignal.dismissRequest != newSignal.dismissRequest
        let shouldOpenWorkspaceHub = oldSignal.openWorkspaceHubRequest != newSignal.openWorkspaceHubRequest
        guard shouldDismiss || shouldOpenWorkspaceHub else { return }

        #if os(iOS)
        let hadBlockingSheet = showSettings
            || showConversations
            || sidebarSheet != nil
            || showMeetingNotes
            || showVoiceJournal
            || emptyStateModalRoute != nil
            || viewModel.showCommandPalette
            || viewModel.showGenerativeToolPanel
            || (DuoRootIntegrationPolicy.shouldDismissArtifactPanelOnOverlayClear(splitLayout: duoWorkbenchSplitLayout)
                && viewModel.showArtifactPanel)
        #else
        let hadBlockingSheet = showSettings
            || showWorkspaceHub
            || showMeetingNotes
            || showVoiceJournal
            || showScreenCopilot
            || viewModel.showCommandPalette
            || viewModel.showGenerativeToolPanel
            || (DuoRootIntegrationPolicy.shouldDismissArtifactPanelOnOverlayClear(splitLayout: duoWorkbenchSplitLayout)
                && viewModel.showArtifactPanel)
        #endif

        if shouldDismiss {
            showSettings = false
            showConversations = false
            showMeetingNotes = false
            showVoiceJournal = false
            #if os(iOS)
            sidebarSheet = nil
            reopensConversations = false
            emptyStateModalRoute = nil
            #else
            showScreenCopilot = false
            showWorkspaceHub = false
            #endif
            DuoRootIntegrationPolicy.clearViewModelOverlays(
                viewModel: viewModel,
                coordinator: duoWorkbench,
                splitLayout: duoWorkbenchSplitLayout
            )
        }

        if shouldOpenWorkspaceHub {
            #if os(iOS)
            if hadBlockingSheet {
                SheetTransitionCoordinator.dismissThenRun(
                    dismiss: {},
                    followUp: { presentSidebarSheet(.workspaceHub) }
                )
            } else {
                presentSidebarSheet(.workspaceHub)
            }
            #else
            if hadBlockingSheet {
                SheetTransitionCoordinator.dismissThenRun(
                    dismiss: {},
                    followUp: { showWorkspaceHub = true } // pragma: allowlist secret
                )
            } else {
                showWorkspaceHub = true // pragma: allowlist secret
            }
            #endif
        }
    }

    /// 7.6" 内屏分屏态（书本左右或笔记本上下）触发生成式交互工具时，自动切入双栏 Studio `.tool` 标签页，不弹全屏 sheet。
    private func routeGenerativeToolToWorkbenchIfNeeded() {
        guard viewModel.showGenerativeToolPanel,
              DuoRootIntegrationPolicy.shouldRouteGenerativeToolToWorkbench(splitLayout: duoWorkbenchSplitLayout) else {
            return
        }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            _ = DuoRootIntegrationPolicy.applyGenerativeToolRoute(
                splitLayout: duoWorkbenchSplitLayout,
                viewModel: viewModel,
                coordinator: duoWorkbench
            )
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
            #if os(iOS)
            .reclaimsStatusColumnBelowTopBand(topBandHeight: 96)
            #endif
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
        .presentationSizing(.page)
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(.regularMaterial)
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
    /// 外屏单栏和内屏并排共用这一套结构，只有左侧会话栏或右侧/上方 Duo Studio 工作台会随窗口形态出现或收起。
    /// 对话页与工作台由 `AnyLayout`（`HStackLayout` ⇄ 笔记本上下布局）保持同一结构身份，旋转 90° 不销毁 WebView/PDFView。
    private var iOSSharedBody: some View {
        let effectiveWidth = duoWorkbenchEffectiveWidth
        let effectiveHeight = duoWorkbenchEffectiveHeight
        let safeLeading = duoPreviewMode == .auto ? windowSafeAreaLeading : 0
        let safeTrailing = duoPreviewMode == .auto ? windowSafeAreaTrailing : 0
        let safeTop = duoPreviewMode == .auto ? windowSafeAreaTop : 0
        let safeBottom = duoPreviewMode == .auto ? windowSafeAreaBottom : 0
        // 内屏横向展开（竖直折痕）时以含安全区的完整窗口宽定位物理折痕中线，确保折痕槽严格居中。
        let sidebarLayout = DuoFoldContinuityTransition.hingeAwareSidebarLayout(
            availableWidth: effectiveWidth,
            hingeAxis: usesSplitNavigation ? duoLayoutContext.hingeAxis : nil,
            hingeGutter: duoLayoutContext.hingeGutter,
            safeLeading: safeLeading,
            safeTrailing: safeTrailing
        )
        let sidebarWidth = sidebarLayout.sidebarWidth
        let showSidebar = usesSplitNavigation && manualSidebarVisible && !duoWorkbenchActive
        let activeSplitLayout: DuoWorkbenchSplitLayout = duoWorkbenchActive ? duoWorkbenchSplitLayout : .none
        let isClamshell = activeSplitLayout == .clamshellTopBottom
        let isSideBySide = activeSplitLayout == .sideBySide
        let paneExtents = iPhoneDuoLayoutContext.duoWorkbenchPaneExtents(
            layout: activeSplitLayout,
            fullWindowSize: CGSize(width: effectiveWidth, height: effectiveHeight),
            safeLeading: safeLeading,
            safeTrailing: safeTrailing,
            safeTop: safeTop,
            safeBottom: safeBottom,
            hingeGutter: duoLayoutContext.hingeGutter,
            ratioPreset: workbenchSplitRatio
        )
        let splitContainerLayout = isClamshell
            ? AnyLayout(DuoClamshellTopWorkbenchLayout())
            : AnyLayout(HStackLayout(spacing: 0))

        return HStack(spacing: 0) {
            if showSidebar {
                NavigationStack {
                    SidebarView(
                        viewModel: viewModel,
                        onOpenSettings: {
                            showSettings = true // pragma: allowlist secret
                        },
                        onPresentSheet: { presentSidebarSheet($0) },
                        sharedFilterState: sidebarFilterState
                    )
                    .kownEraseToAnyView()
                    // 侧栏自己画顶栏。空导航栏会把「会话库」往下推，搜索框就对不上模式栏。
                    .toolbar(.hidden, for: .navigationBar)
                }
                // 黄金比例侧栏宽度 + 裁切保护，杜绝 669×951 下 256pt 容器内容溢出侵占对话列。
                .frame(width: sidebarWidth)
                .clipped()
                // 手动并排时同样把侧栏收成容器，子按钮保留自己的名称和标识。
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("kown.sidebar")
                .transition(.move(edge: .leading).combined(with: .opacity))
                if sidebarLayout.dividerWidth > 1 {
                    DuoHingeGutterDivider(width: sidebarLayout.dividerWidth)
                } else {
                    Rectangle()
                        .fill(Color.primary.opacity(0.08))
                        .frame(width: 1)
                        .ignoresSafeArea()
                }
            }
            splitContainerLayout {
                NavigationStack {
                    MainContentView(
                        viewModel: viewModel,
                        showSettings: $showSettings,
                        onOpenMeetingNotes: {
                            showMeetingNotes = true // pragma: allowlist secret
                        },
                        onOpenVoiceJournal: {
                            showVoiceJournal = true // pragma: allowlist secret
                        },
                        // 只有分栏时才有侧栏开关。单栏改用会话列表按钮；工作台激活时点开侧栏自动收起工作台避免三列挤扁。
                        onToggleSidebar: usesSplitNavigation ? {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                                if columnVisibility == .detailOnly || duoWorkbenchActive {
                                    if duoWorkbenchActive {
                                        // 收纳为顶栏胶囊而非销毁工作台：保留 Tab / PDF 页码，随时一键恢复。
                                        duoWorkbench.collapseToOuterPill(on: viewModel)
                                    }
                                    rememberedInnerSidebarVisible = true // pragma: allowlist secret
                                    columnVisibility = .all
                                } else {
                                    rememberedInnerSidebarVisible = false
                                    columnVisibility = .detailOnly
                                }
                            }
                        } : nil,
                        sidebarVisible: showSidebar,
                        onOpenConversations: {
                            showConversations = true // pragma: allowlist secret
                        },
                        onPresentEmptyStateModal: { route in
                            emptyStateModalRoute = route
                        }
                    )
                    .kownEraseToAnyView()
                    .navigationBarTitleDisplayMode(.inline)
                    // 顶栏改由对话列自己画。系统导航栏的左右边距和卡片不一致，会话列表按钮会对不齐模式栏。
                    .toolbar(.hidden, for: .navigationBar)
                    .toolbarBackground(.hidden, for: .navigationBar)
                }
                .frame(width: isSideBySide && paneExtents.primaryExtent > 0 ? paneExtents.primaryExtent : nil)
                .frame(maxWidth: isSideBySide && paneExtents.primaryExtent > 0 ? nil : .infinity, maxHeight: .infinity)

                if duoWorkbenchActive {
                    duoWorkbenchHingeDivider(isClamshell: isClamshell, thickness: paneExtents.dividerExtent)
                    DuoWorkbenchHostView(
                        viewModel: viewModel,
                        coordinator: duoWorkbench,
                        isClamshellTopPane: isClamshell,
                        onClose: {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                duoWorkbench.closeWorkbench(on: viewModel)
                            }
                        }
                    )
                    .kownEraseToAnyView()
                    .frame(
                        width: isSideBySide && paneExtents.secondaryExtent > 0 ? paneExtents.secondaryExtent : nil,
                        height: isClamshell && paneExtents.primaryExtent > 0 ? paneExtents.primaryExtent : nil
                    )
                    .frame(
                        maxWidth: isSideBySide && paneExtents.secondaryExtent > 0 ? nil : .infinity,
                        maxHeight: isClamshell && paneExtents.primaryExtent > 0 ? nil : .infinity
                    )
                    // 左栏打字时右栏保持原尺寸不被键盘压扁；右栏工作台输入框聚焦时动态让出键盘安全区抬升可见；
                    // 669×951 笔记本上半屏位于折痕上方，持续忽略底部键盘安全区保持稳定。
                    .ignoresSafeArea(
                        .keyboard,
                        edges: DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges(
                            splitLayout: activeSplitLayout,
                            hasFocusedInputInWorkbench: duoWorkbench.hasFocusedInputInWorkbench
                        )
                    )
                    .transition(.move(edge: isClamshell ? .top : .trailing).combined(with: .opacity))
                }
            }
        }
        // 容器标识不能盖掉侧栏自己的 kown.sidebar，否则端到端测试找不到会话栏。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier(usesSplitNavigation ? "kown.layout.split" : "kown.layout.compact")
    }

    @ViewBuilder
    private func duoWorkbenchHingeDivider(isClamshell: Bool, thickness: CGFloat) -> some View {
        let dividerThickness = max(duoLayoutContext.hingeGutter, thickness)
        if isClamshell {
            DuoHingeGutterDivider(width: dividerThickness, axis: .horizontalCrease)
                .overlay {
                    Button {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            workbenchSplitRatio = workbenchSplitRatio.nextPreset
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "rectangle.split.1x2")
                                .font(.system(size: 10, weight: .bold))
                            Text(workbenchSplitRatio.label)
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 3)
                        .background(.regularMaterial, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                        }
                        .frame(minWidth: 68, minHeight: iPhoneDuoChromeMetrics.minimumTouchTarget)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换上下分屏比例")
                    .accessibilityValue(workbenchSplitRatio.label)
                    .accessibilityIdentifier("kown.clamshellSplitRatioToggle")
                }
                .zIndex(2)
        } else {
            DuoHingeGutterDivider(width: dividerThickness, axis: .verticalCrease)
        }
    }

    /// 打开侧栏里的工具页。紧凑布局先收起会话列表，再由最外层弹出，折叠和展开都不会把它关掉。
    private func presentSidebarSheet(_ sheet: SidebarSheet) {
        reopensConversations = showConversations && sheet.returnsToConversationList
        if showConversations {
            SheetTransitionCoordinator.dismissThenRun(
                dismiss: { showConversations = false },
                followUp: { sidebarSheet = sheet }
            )
        } else {
            sidebarSheet = sheet
        }
    }

    @ViewBuilder
    private func sidebarSheetContent(_ sheet: SidebarSheet) -> some View {
        switch sheet {
        case .conversationTree:
            ConversationTreeView(viewModel: viewModel)
        case .knowledgeGraph:
            KnowledgeGraphView(viewModel: viewModel)
        case .workspaceHub:
            WorkspaceHubView(
                viewModel: viewModel,
                onOpenSettings: {
                    showSettings = true // pragma: allowlist secret
                }
            )
        case .miniAppForm(let personaID):
            if let bot = viewModel.personaStore.personas.first(where: { $0.id == personaID }) {
                MiniAppFormLauncherView(
                    persona: bot,
                    onLaunchPrompt: { assembled in
                        SidebarBotLauncher.launch(
                            viewModel: viewModel,
                            bot: bot,
                            initialPrompt: assembled
                        )
                    },
                    onSendDirectly: { assembled in
                        SidebarBotLauncher.launch(
                            viewModel: viewModel,
                            bot: bot,
                            initialPrompt: assembled
                        )
                        viewModel.send()
                    }
                )
            } else {
                Color.clear
                    .onAppear { sidebarSheet = nil }
            }
        case .conversationPrompt(let id):
            ConversationPromptSheet(viewModel: viewModel, conversationID: id)
        case .projectSettings(let id):
            ProjectSettingsSheet(viewModel: viewModel, folderID: id)
        }
    }

    /// iOS 的弹窗都挂在最外层。挂在某一套布局里时，折叠换布局会把弹窗一起关掉。
    private func iOSSheets(_ content: some View) -> some View {
        content
        .sheet(isPresented: $showConversations) {
            NavigationStack {
                SidebarView(
                    viewModel: viewModel,
                    onOpenSettings: {
                        SheetTransitionCoordinator.dismissThenRun(
                            dismiss: { showConversations = false },
                            followUp: { showSettings = true } // pragma: allowlist secret
                        )
                    },
                    onSelectConversation: {
                        showConversations = false
                    },
                    onClose: { showConversations = false },
                    onPresentSheet: { presentSidebarSheet($0) },
                    sharedFilterState: sidebarFilterState
                )
                // 拖动条占住弹窗最上面一小段，顶栏从它下面开始。
                .padding(.top, 10)
                // 标题和关闭按钮都在侧栏顶栏里。系统导航栏再写一遍「会话」，会多占一整行。
                .toolbar(.hidden, for: .navigationBar)
            }
            .presentationDetents([.medium, .large])
            .presentationSizing(.page)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(.regularMaterial)
        }
        .sheet(item: $sidebarSheet, onDismiss: {
            // 改完单条会话的设置后回到会话列表。中途已经展开成分栏时，侧栏本来就在，不用再弹。
            if reopensConversations && !usesSplitNavigation { showConversations = true } // pragma: allowlist secret
            reopensConversations = false
        }) { sheet in
            sidebarSheetContent(sheet)
                .presentationDetents([.large])
                .presentationSizing(.page)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
                .presentationContentInteraction(.scrolls)
        }
        .kownEraseToAnyView()
        // 窗口不够宽且未启用 Duo 双栏 Studio 时，工作台（Canvas / PDF）走整页 sheet，样式保持一致。
        .sheet(isPresented: artifactSheetPresented) {
            DuoWorkbenchHostView(
                viewModel: viewModel,
                coordinator: duoWorkbench,
                onClose: { duoWorkbench.closeWorkbench(on: viewModel) },
                // 引用 PDF 后自动收为顶栏胶囊，让用户立刻看到输入框里的引用，追问完再一键恢复原页。
                onQuoteInserted: {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        duoWorkbench.collapseToOuterPill(on: viewModel)
                    }
                }
            )
            .presentationDetents([.large])
            .presentationSizing(.page)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(.regularMaterial)
            .presentationContentInteraction(.scrolls)
        }
        .kownEraseToAnyView()
        .sheet(isPresented: $showSettings) {
            SettingsView(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationSizing(.page)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
                .presentationContentInteraction(.scrolls)
        }
        .sheet(isPresented: $viewModel.showCommandPalette) {
            CommandPaletteView(viewModel: viewModel)
                .presentationDetents([.medium, .large])
                .presentationSizing(.page)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
                .presentationContentInteraction(.scrolls)
        }
        .kownEraseToAnyView()
        // [生成式 UI] AI 现做交互工具面板(iOS 外屏 / 宽窗口 sheet；7.6" 内屏分屏时自动路由至 Duo Studio `.tool` 标签页)。
        .sheet(isPresented: generativeToolSheetPresented) {
            GenerativeToolPanel(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationSizing(.page)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
                .presentationContentInteraction(.scrolls)
        }
        .kownEraseToAnyView()
        // [MeetingNotes] 录音/会议转写工具(iOS)。
        .sheet(isPresented: $showMeetingNotes) {
            MeetingNotesView(viewModel: viewModel)
                .presentationDetents([.large])
                .presentationSizing(.page)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
                .presentationContentInteraction(.scrolls)
        }
        // [VoiceJournal] 语音随手记(iOS)。
        .sheet(isPresented: $showVoiceJournal) {
            voiceJournalSheet
                .presentationSizing(.page)
                .presentationBackground(.regularMaterial)
                .presentationContentInteraction(.scrolls)
        }
        .kownEraseToAnyView()
        // 空会话页上收的稳定弹窗宿主（向导 / 小程序表单 / 预览舞台）：新轮次到达或折展切换不再闪退丢草稿。
        .sheet(item: $emptyStateModalRoute) { route in
            emptyStateModalContent(route)
                .presentationDetents([.large])
                .presentationSizing(.page)
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
                .presentationContentInteraction(.scrolls)
        }
        .kownEraseToAnyView()
    }

    /// iPad 横屏这类更宽的窗口：左侧会话栏 + 右侧对话。
    /// 窗口够宽时 Artifacts 用 inspector；Duo 内屏不够宽时改回与紧凑壳相同的 sheet。
    /// 窄的 regular 窗口不用 NavigationSplitView，避免 iPhone 把侧栏叠在对话上。
    private var iOSRegularBody: some View {
        iOSNavigationSplitBody
        // 横屏右侧要躲开状态图标。左侧保持侧栏原来的边距，不再跟着空出同样宽的一条。
        .padding(.leading, splitLeadingBalance)
        // 容器标识不能盖掉侧栏自己的 kown.sidebar，否则端到端测试找不到会话栏。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.layout.split")
    }

    /// 够宽的分栏窗口继续用系统 NavigationSplitView。
    private var iOSNavigationSplitBody: some View {
        NavigationSplitView(columnVisibility: $columnVisibility) {
            SidebarView(
                viewModel: viewModel,
                onOpenSettings: {
                    showSettings = true // pragma: allowlist secret
                },
                onPresentSheet: { presentSidebarSheet($0) },
                sharedFilterState: sidebarFilterState
            )
            .kownEraseToAnyView()
            // 侧栏自己画顶栏。系统导航栏会把「会话库」往下推，横屏时标题和搜索框都对不齐。
            .toolbar(.hidden, for: .navigationBar)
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

    /// 系统分栏右侧的对话列。Artifacts 仍按宽度决定 inspector 或 sheet。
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
            },
            onToggleSidebar: {
                let nextVisible = columnVisibility == .detailOnly
                rememberedInnerSidebarVisible = nextVisible
                columnVisibility = nextVisible ? .all : .detailOnly
            },
            sidebarVisible: columnVisibility != .detailOnly,
            onLandscapeTrailingMargin: { margin in
                // 对话列报的是补齐后的右边距。左侧补齐不改变右边距，可以直接拿来对齐。
                if abs(splitChatTrailingMargin - margin) > 0.5 {
                    splitChatTrailingMargin = margin
                    refreshSplitLandscapeLeadingBalance()
                }
            },
            onPresentEmptyStateModal: { route in
                emptyStateModalRoute = route
            }
        )
        .kownEraseToAnyView()
        .inspector(isPresented: artifactInspectorPresented) {
            DuoWorkbenchHostView(
                viewModel: viewModel,
                coordinator: duoWorkbench,
                onClose: { duoWorkbench.closeWorkbench(on: viewModel) }
            )
            .inspectorColumnWidth(min: 280, ideal: 380, max: 540)
        }
        // 分栏标题收进导航栏，不再用大标题把模式栏压到搜索框下面。
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        // 对话列改用和侧栏同高的自绘顶栏。系统导航栏留着会把标题和模式栏整体错开。
        .toolbar(.hidden, for: .navigationBar)
        // 分栏对话列仍保留导航栏占位。去掉尾部按钮后，窄分栏会把标题挤到模式栏上。
        .toolbar {
            if #available(iOS 26.0, *) {
                ToolbarItem(placement: .topBarTrailing) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityHidden(true) // pragma: allowlist secret
                }
                // 占位不要画出系统按钮底，否则横屏右上角会多一个空圆。
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .topBarTrailing) {
                    Color.clear
                        .frame(width: 1, height: 1)
                        .accessibilityHidden(true) // pragma: allowlist secret
                }
            }
        }
    }

    private var iOSNavigationIdentity: some View {
        let tint = viewModel.currentMode.kownTint
        return HStack(spacing: 9) {
            KownBrandIcon(size: 26, cornerRadius: 7, tint: tint)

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
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(iOSConversationTitle)，\(viewModel.currentMode.localizedDisplayName)模式")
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
            Image(systemName: "rectangle.righthalf.inset.filled")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                .frame(minWidth: iPhoneDuoChromeMetrics.headerButtonSide, minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                .contentShape(Rectangle())
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel(viewModel.showArtifactPanel ? "关闭 Artifacts 预览" : "打开 Artifacts 预览")
        .help("Artifacts 预览")
    }

    // [MeetingNotes] 工具栏按钮:打开录音/会议转写工具。
    private var meetingNotesButton: some View {
        Button {
            showMeetingNotes = true // pragma: allowlist secret
        } label: {
            Image(systemName: "waveform.badge.mic")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                .frame(minWidth: iPhoneDuoChromeMetrics.headerButtonSide, minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                .contentShape(Rectangle())
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("会议纪要与录音转写")
        .help("录音 / 会议转写 → AI 纪要")
    }

    // [VoiceJournal] 工具栏按钮:打开语音随手记。
    private var voiceJournalButton: some View {
        Button {
            showVoiceJournal = true // pragma: allowlist secret
        } label: {
            Image(systemName: "mic.badge.plus")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 36, height: 36)
                .background(.thinMaterial, in: Circle())
                .frame(minWidth: iPhoneDuoChromeMetrics.headerButtonSide, minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                .contentShape(Rectangle())
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("语音随手记")
        .help("语音随手记 → 自动打标归档")
    }

    #if os(macOS)
    // [ScreenCopilot] 工具栏按钮:打开实时屏幕副驾(macOS)。
    private var screenCopilotButton: some View {
        Button {
            showScreenCopilot = true // pragma: allowlist secret
        } label: {
            Image(systemName: "eye")
        }
        .accessibilityLabel("实时屏幕副驾")
        .help("实时屏幕副驾:看屏 + 基于屏幕内容提问")
    }
    #endif

    private var settingsButton: some View {
        Button {
            showSettings = true // pragma: allowlist secret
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
                .frame(minWidth: iPhoneDuoChromeMetrics.headerButtonSide, minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                .contentShape(Rectangle())
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("打开设置")
        .help("设置")
    }

    private var commandPaletteButton: some View {
        Button {
            viewModel.showCommandPalette = true // pragma: allowlist secret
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
                .frame(minWidth: iPhoneDuoChromeMetrics.headerButtonSide, minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                .contentShape(Rectangle())
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("打开命令面板")
        .help("命令面板")
    }

    private var conversationsButton: some View {
        Button {
            showConversations = true // pragma: allowlist secret
        } label: {
            Image(systemName: "sidebar.left")
                #if os(iOS)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.primary)
                .frame(width: 44, height: 44)
                .background(.thinMaterial, in: Circle())
                .overlay {
                    Circle().strokeBorder(viewModel.currentMode.kownTint.opacity(0.12), lineWidth: 1)
                }
                .contentShape(Circle())
                #endif
        }
        #if os(iOS)
        .buttonStyle(.plain)
        #endif
        .accessibilityLabel("会话列表")
        .help("会话列表")
    }

    #if os(iOS)
    private var utilityMenuButton: some View {
        Menu {
            Button {
                viewModel.showCommandPalette = true // pragma: allowlist secret
            } label: {
                Label("命令面板", systemImage: "command")
            }
            Button {
                viewModel.showArtifactPanel = true // pragma: allowlist secret
            } label: {
                Label("Artifacts 预览", systemImage: "rectangle.righthalf.inset.filled")
            }
            // [MeetingNotes] iOS「更多操作」菜单入口。
            Button {
                showMeetingNotes = true // pragma: allowlist secret
            } label: {
                Label("会议纪要", systemImage: "waveform.badge.mic")
            }
            // [VoiceJournal] iOS「更多操作」菜单入口。
            Button {
                showVoiceJournal = true // pragma: allowlist secret
            } label: {
                Label("语音随手记", systemImage: "mic.badge.plus")
            }
            Button {
                showSettings = true // pragma: allowlist secret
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
                .frame(minWidth: iPhoneDuoChromeMetrics.headerButtonSide, minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("更多操作")
        .help("更多操作")
    }
    #endif

    #if os(iOS)
    @ViewBuilder
    private func emptyStateModalContent(_ route: EmptyStateModalRoute) -> some View {
        switch route {
        case .onboardingWizard:
            OnboardingWizardView(
                viewModel: viewModel,
                onOpenSettings: { showSettings = true },
                onCompleted: {
                    let latest = ProviderConfigStore.load()
                    if viewModel.providers != latest {
                        viewModel.providers = latest
                    }
                }
            )
        case .storePreviewStage:
            StorePreviewStageView(
                onAskQuestion: { question in
                    viewModel.prompt = question
                    viewModel.focusInputRequest &+= 1
                }
            )
        case .miniAppForm(let bot):
            MiniAppFormLauncherView(persona: bot) { assembled in
                let scenario = ScenarioTemplate(
                    id: bot.id.uuidString,
                    name: bot.name,
                    icon: bot.iconIsSystemSymbol ? bot.icon : "sparkles",
                    mode: bot.preferredMode ?? viewModel.currentMode,
                    systemPrompt: bot.systemPrompt
                )
                viewModel.startScenario(mode: scenario.mode, systemPrompt: scenario.systemPrompt)
                if !assembled.isEmpty {
                    viewModel.prompt = assembled
                    viewModel.focusInputRequest &+= 1
                }
            }
        }
    }

    private var iOSModeTint: Color { viewModel.currentMode.kownTint }
    #endif
}

/// 跨路集成策略真源（纯函数，双端共用、全单测覆盖）：
/// 统一编排深链弹窗清场、7.6" 内屏生成式交互工具 `.tool` 工作台路由与焦点感知键盘安全区避让。
enum DuoRootIntegrationPolicy {
    /// 仅在 7.6" 内屏左右分屏或笔记本上下分屏态下，把生成式交互工具接入双栏 Studio 的 `.tool` 标签页。
    static func shouldRouteGenerativeToolToWorkbench(splitLayout: DuoWorkbenchSplitLayout) -> Bool {
        splitLayout.isActive
    }

    /// 当 `viewModel.showGenerativeToolPanel == true` 且处于内屏分屏工作台形态时，
    /// 切换协调器到 `.tool` 标签页、展开工作台并关闭全屏 sheet 标志。
    @MainActor
    @discardableResult
    static func applyGenerativeToolRoute(
        splitLayout: DuoWorkbenchSplitLayout,
        viewModel: AppViewModel,
        coordinator: DuoWorkbenchCoordinator
    ) -> Bool {
        guard viewModel.showGenerativeToolPanel,
              shouldRouteGenerativeToolToWorkbench(splitLayout: splitLayout) else {
            return false
        }
        coordinator.openToolWorkbench(on: viewModel)
        viewModel.showGenerativeToolPanel = false
        return true
    }

    /// 工作台面板在软键盘弹起时应忽略的安全区边缘：
    /// - `.sideBySide`：仅在工作台内无聚焦输入框时忽略键盘安全区，确保左栏打字右栏纹丝不动、右栏编辑时自动抬升；
    /// - `.clamshellTopBottom`：工作台位于水平折痕上半屏，始终忽略底部键盘安全区保持稳定；
    /// - `.none`：不忽略。
    static func workbenchKeyboardIgnoredEdges(
        splitLayout: DuoWorkbenchSplitLayout,
        hasFocusedInputInWorkbench: Bool
    ) -> Edge.Set {
        switch splitLayout {
        case .sideBySide:
            return hasFocusedInputInWorkbench ? [] : .all
        case .clamshellTopBottom:
            return .all
        case .none:
            return []
        }
    }

    /// 外屏 / 非分屏态下深链清场需一并关闭 `showArtifactPanel`（避免全屏 sheet 盖死目标会话）；
    /// 内屏双栏分屏态保留工作台可见，不影响左栏对话浏览。
    static func shouldDismissArtifactPanelOnOverlayClear(splitLayout: DuoWorkbenchSplitLayout) -> Bool {
        !splitLayout.isActive
    }

    /// 深链 / Handoff 触发全局清场时同步收敛 `AppViewModel` 与工作台协调器上的模态开关。
    @MainActor
    static func clearViewModelOverlays(
        viewModel: AppViewModel,
        coordinator: DuoWorkbenchCoordinator,
        splitLayout: DuoWorkbenchSplitLayout
    ) {
        viewModel.showCommandPalette = false
        viewModel.showGenerativeToolPanel = false
        if shouldDismissArtifactPanelOnOverlayClear(splitLayout: splitLayout), viewModel.showArtifactPanel {
            coordinator.closeWorkbench(on: viewModel)
        }
    }
}

#if os(iOS)
/// 669×951 笔记本上下分屏专用纵向容器：
/// 子视图在声明顺序上与 `HStackLayout` 保持完全一致（`[chatPane, hingeDivider, workbenchPane]`），
/// 配合 `AnyLayout` 实现 90° 旋转零视图销毁（WebView / PDFView 状态完整保留），
/// 同时在视觉排布上把工作台置顶、折痕分隔条居中、对话区置底。
private struct DuoClamshellTopWorkbenchLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard !subviews.isEmpty else { return }
        if subviews.count == 1 {
            subviews[0].place(
                at: bounds.origin,
                anchor: .topLeading,
                proposal: ProposedViewSize(width: bounds.width, height: bounds.height)
            )
            return
        }
        guard subviews.count >= 3 else {
            var y = bounds.minY
            for subview in subviews {
                let fitted = subview.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil))
                subview.place(
                    at: CGPoint(x: bounds.minX, y: y),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(width: bounds.width, height: fitted.height)
                )
                y += fitted.height
            }
            return
        }
        let chatPane = subviews[0]
        let divider = subviews[1]
        let workbenchPane = subviews[2]

        let dividerHeight = divider.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
        let rawWorkbenchHeight = workbenchPane.sizeThatFits(ProposedViewSize(width: bounds.width, height: nil)).height
        let maxWorkbenchHeight = max(0, bounds.height - dividerHeight)
        let workbenchHeight = min(rawWorkbenchHeight, maxWorkbenchHeight)
        let chatHeight = max(0, bounds.height - workbenchHeight - dividerHeight)

        workbenchPane.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: workbenchHeight)
        )
        divider.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + workbenchHeight),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: dividerHeight)
        )
        chatPane.place(
            at: CGPoint(x: bounds.minX, y: bounds.minY + workbenchHeight + dividerHeight),
            anchor: .topLeading,
            proposal: ProposedViewSize(width: bounds.width, height: chatHeight)
        )
    }
}
#endif
