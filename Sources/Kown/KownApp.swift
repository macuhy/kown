import SwiftUI
#if os(macOS)
import AppKit
#endif

#if os(macOS)
private class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        // 系统级划词 AI(NSServices):尽早注册,冷启动被服务唤起时也能收到回调。
        MacServicesProvider.shared.register()
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag {
            for window in NSApp.windows where window.canBecomeMain {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate(ignoringOtherApps: true)
                return false
            }
        }
        return true
    }
}
#endif

@main
struct KownApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    #endif
    /// 启动闪屏开关 — 两端通用。
    @State private var showLaunchSplash = true
    @State private var viewModel = AppViewModel()
    /// 更新日志弹窗 — 启动时若 app 版本 > 上次看到版本则自动弹
    @State private var showChangelog = false
    /// 监听 app 前后台切换 — 从 background 切回 .active 时主动从 iCloud 拉一次最新数据,
    /// 否则另一端写入的会话/总结/Chair 输出永远只在 app 启动那一刻被读到。
    @Environment(\.scenePhase) private var scenePhase
    /// 跳过启动时第一次 .active 触发的 refresh — AppViewModel.init 的延迟 task 会兜底,
    /// 否则两个 refresh 同时跑,把 main thread 卡住,UI 启动几秒不响应。
    @State private var hasSeenInitialActive = false

    init() {
        CrashLogger.install()
        #if os(iOS)
        // BGTaskScheduler 必须在应用启动完成前注册处理器（幂等）。
        BackgroundSchedulerBridge.shared.register()
        #endif
        #if os(macOS)
        captureCLIPromptIfAny()
        #endif
    }

    var body: some Scene {
        WindowGroup {
            ZStack {
                RootView(viewModel: viewModel)
                #if os(macOS)
                    .frame(minWidth: 1100, minHeight: 720)
                #endif
                    .kownEraseToAnyView()

                if showLaunchSplash {
                    LaunchSplashView()
                        .transition(.opacity)
                        .zIndex(10)
                        .kownEraseToAnyView()
                }
            }
            .kownEraseToAnyView()
            .task {
                // 启动简易定时任务调度器(仅 app 运行期间发火;后台常驻执行受 OS 限制)。
                SchedulerService.shared.start(viewModel: viewModel)
                // 深入模式 & 全模式 Live Activity(灵动岛):激活 iOS target 侧控制器(SwiftPM/mac 下 no-op)。
                DeepTaskEvents.activateLiveActivityControllerIfAvailable()
                MultiModeActivityBridge.shared.activateIfAvailable()
                let vm = viewModel
                // 灵动岛 / 锁屏「停止任务」:按 taskID 或 conversationID 严格命中当前这一轮才真正 cancel。
                // 深入模式此前只发 DeepTaskEvents(无 ID),Activity 带随机 taskID,旧逻辑永远匹配不上 → 假停止。
                MultiModeActivityBridge.shared.onCancelRequested = { record in
                    Self.cancelActiveRunIfMatched(record, viewModel: vm)
                }
                // 冷启动补偿:Intent 在 App 未运行时写入的共享信号,这里补一次消费。
                if let pending = MultiModeActivityBridge.shared.pendingCancelSignal() {
                    Self.cancelActiveRunIfMatched(pending, viewModel: vm)
                }
                // iOS 后台定时简报/任务刷新桥接：确保注册并刷新下一次唤醒计划（macOS 下为空安全兼容）。
                BackgroundSchedulerBridge.shared.register()
                _ = BackgroundSchedulerBridge.shared.scheduleNextRefresh()
                #if os(macOS)
                // 注册全局热键 ⌃⌥K(唤起主窗口 + 聚焦输入框)。
                MacQuickAsk.registerHotKey(viewModel: viewModel)
                // 系统级划词 AI:注入 viewModel(补发冷启动积压的服务请求)。
                MacServicesProvider.shared.attach(viewModel: viewModel)
                // 划词助手:全局热键 ⌃⌥L 弹迷你面板(纠错/润色/翻译 + 提示词库)。
                MacSelectionAssistant.shared.registerHotKey(viewModel: viewModel)
                // 日历到点自动开会捕获:注入 viewModel,按持久化开关起轮询(关则 no-op)。
                CalendarMeetingWatcher.shared.start(viewModel: viewModel)
                // 启动即拉起 Sparkle 更新器(按 SUScheduledCheckInterval 定时检查)。
                _ = UpdaterService.shared
                // 再额外强制一次后台静默检查 —— Sparkle 定时器要等满间隔才查,
                // 这里保证「每次打开 App 都检测」。稍等让启动稳定再查。
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(3))
                    UpdaterService.shared.checkInBackground()
                }
                #endif
                guard showLaunchSplash else { return }
                try? await Task.sleep(for: .milliseconds(1750))
                withAnimation(.easeInOut(duration: 0.42)) {
                    showLaunchSplash = false
                }
                // 闪屏消失后稍等一下,如果有未看过的更新,弹"What's New"
                try? await Task.sleep(for: .milliseconds(500))
                if ChangelogService.shared.hasUnseenChanges {
                    showChangelog = true
                }
            }
            .sheet(isPresented: $showChangelog) {
                #if os(iOS)
                NavigationStack {
                    ChangelogView(autoOpenedForVersion: ChangelogService.shared.currentVersion)
                }
                .presentationDetents([.large])
                .presentationSizing(.page)
                .presentationCornerRadius(28)
                .presentationBackground(.regularMaterial)
                #else
                ChangelogView(autoOpenedForVersion: ChangelogService.shared.currentVersion)
                #endif
            }
            .onOpenURL { url in
                showLaunchSplash = false
                viewModel.handleDeepLink(url)
            }
            .onKownConversationHandoff { payload in
                _ = viewModel.handleHandoff(payload)
            }
            .kownEraseToAnyView()
        }
        .onChange(of: scenePhase) { _, newPhase in
            // app 进入后台 / 失焦时强制刷掉 conversation save 缓冲,
            // 防止节流期内 app 被 SIGKILL 丢最后一波内容
            if newPhase == .background || newPhase == .inactive {
                ConversationStore.flushAll()
                UsageStore.shared.flushPendingWrites()
                AgentRunStore.shared.flushPendingWrites()
            }
            if newPhase == .background {
                // 退入后台时根据当前定时任务重新计算并提交下一次 BGAppRefreshTaskRequest。
                _ = BackgroundSchedulerBridge.shared.scheduleNextRefresh()
            }
            guard newPhase == .active else { return }
            // 回前台补偿:后台期间点了灵动岛「停止任务」但通知没送达时,按共享信号补一次取消。
            if let pending = MultiModeActivityBridge.shared.pendingCancelSignal() {
                Self.cancelActiveRunIfMatched(pending, viewModel: viewModel)
            }
            #if os(iOS)
            // 分享扩展 / 快捷指令送来的文字与多附件（图片/PDF/文件）:取出预填到输入框并聚焦。
            var consumedSharedPayload = false
            if let shared = SharedInbox.takePending() {
                consumedSharedPayload = true
                // 「用指定模式问」会带模式 → 新建该模式会话再预填;否则预填到当前输入框。
                if let raw = SharedInbox.takePendingMode(), let mode = ConversationMode(rawValue: raw) {
                    viewModel.newConversation(mode: mode)
                    viewModel.prompt = shared
                } else if viewModel.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    viewModel.prompt = shared
                } else {
                    viewModel.prompt += "\n\n" + shared
                }
            }
            if Self.consumeSharedInboxFiles(into: viewModel) > 0 {
                consumedSharedPayload = true
            }
            if consumedSharedPayload {
                viewModel.focusInputRequest &+= 1
            }
            // 「开始语音对话」App Intent(快捷指令 / Siri / Action Button)送来的直达标记:
            // 取出后请求打开语音对话界面(冷启动由 pending 暂存兜底)。
            if SharedInbox.takePendingVoice() {
                viewModel.requestVoiceConversation()
            }
            #endif
            // 启动第一次 .active 不 refresh — AppViewModel.init 里的延迟 2s task 已经会兜底。
            // 否则两条 refresh 路径同时跑,卡住 MainActor,UI 启动几秒不响应。
            if !hasSeenInitialActive {
                hasSeenInitialActive = true
                return
            }
            viewModel.refreshFromICloudOnForegroundIfNeeded()
        }
        #if os(macOS)
        // 不用 .windowResizability(.contentSize):复杂动态视图在 preferredContentSize 期间改状态会触发 AppKit 约束重入崩溃。
        .defaultSize(width: 1100, height: 720)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("新建会话") {
                    viewModel.newConversation(mode: viewModel.activeMode)
                }
                .keyboardShortcut("n", modifiers: .command)
                Button("命令面板…") {
                    viewModel.showCommandPalette = true
                }
                .keyboardShortcut("k", modifiers: .command)
            }
            // 「Kown ▸ 检查更新…」(紧跟「关于 Kown」之后)
            CommandGroup(after: .appInfo) {
                CheckForUpdatesMenuItem()
            }
            // 「对话」菜单 —— 模式切换 + 停止 + 删除当前会话。
            // 这里只调用 AppViewModel 已暴露的 public 接口,不触碰其它文件。
            CommandMenu("对话") {
                // ⌘1~⌘4 切换对话模式。固定顺序与 InputBar 上的 tab 一致:
                // 直接 / 对比 / 议会 / 辩论。switchMode(to:) 自身会处理「空会话原地切 / 非空开新会话」。
                Button("直接问答") { _ = viewModel.switchMode(to: .direct) }
                    .keyboardShortcut("1", modifiers: .command)
                Button("模型对比") { _ = viewModel.switchMode(to: .compare) }
                    .keyboardShortcut("2", modifiers: .command)
                Button("模型议会") { _ = viewModel.switchMode(to: .council) }
                    .keyboardShortcut("3", modifiers: .command)
                Button("模型辩论") { _ = viewModel.switchMode(to: .debate) }
                    .keyboardShortcut("4", modifiers: .command)

                Divider()

                Button("会话内查找…") { viewModel.showFind = true }
                    .keyboardShortcut("f", modifiers: .command)

                // ⌘. 停止正在生成的回复(等价于输入栏的「停止」)。
                Button("停止生成") {
                    viewModel.cancel()
                }
                .keyboardShortcut(".", modifiers: .command)
                .disabled(!viewModel.isRunning)

                Divider()

                // ⌘⇧⌫ 删除当前选中的会话。
                Button("删除当前会话") {
                    if let id = viewModel.selectedConversationID {
                        viewModel.deleteConversation(id)
                    }
                }
                .keyboardShortcut(.delete, modifiers: [.command, .shift])
                .disabled(viewModel.selectedConversationID == nil)
            }
        }
        #endif

        #if os(macOS)
        // 菜单栏快速提问(点图标弹面板;全局热键 ⌃⌥K 唤起主窗口)。
        MenuBarExtra("Kown", systemImage: "bubble.left.and.bubble.right.fill") {
            QuickAskView(viewModel: viewModel)
        }
        .menuBarExtraStyle(.window)
        #endif
    }

    /// 灵动岛 / 锁屏「停止任务」→ 命中当前运行轮次才 `vm.cancel()`,并清掉共享信号防 TTL 内误伤下一轮。
    @MainActor
    static func cancelActiveRunIfMatched(
        _ record: MultiModeActivityCancelSignalStore.CancelSignalRecord,
        viewModel vm: AppViewModel
    ) {
        guard MultiModeActivityBridge.shouldCancelActiveRun(
            record: record,
            activeTaskID: vm.activeRunTaskID,
            activeConversationID: vm.runningConvID,
            isRunning: vm.isRunning
        ) else { return }
        vm.cancel()
        MultiModeActivityBridge.shared.clearPendingCancelSignal()
    }

    #if os(iOS)
    /// 消费分享扩展写入 App Group `SharedInbox/` 的图片 / PDF / 文件附件并导入当前输入框。
    @MainActor
    @discardableResult
    static func consumeSharedInboxFiles(into viewModel: AppViewModel) -> Int {
        let defaults = UserDefaults(suiteName: SharedInbox.appGroup)
        let pendingFilesKey = "kown.share.pendingFiles.v1"
        let queuedNames = defaults?.stringArray(forKey: pendingFilesKey) ?? []
        guard let containerURL = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: SharedInbox.appGroup
        ) else {
            return 0
        }
        let inboxDir = containerURL.appendingPathComponent("SharedInbox", isDirectory: true)
        let fm = FileManager.default
        var candidateURLs: [URL] = []
        var seenPaths = Set<String>()

        for name in queuedNames {
            let safeName = (name as NSString).lastPathComponent
            guard !safeName.isEmpty else { continue }
            let url = inboxDir.appendingPathComponent(safeName)
            if fm.fileExists(atPath: url.path), seenPaths.insert(url.path).inserted {
                candidateURLs.append(url)
            }
        }
        if let listed = try? fm.contentsOfDirectory(
            at: inboxDir,
            includingPropertiesForKeys: [.creationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            for url in listed.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                if seenPaths.insert(url.path).inserted {
                    candidateURLs.append(url)
                }
            }
        }
        defaults?.removeObject(forKey: pendingFilesKey)
        guard !candidateURLs.isEmpty else { return 0 }

        var imported = 0
        let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "webp", "gif"]
        for fileURL in candidateURLs {
            defer { try? fm.removeItem(at: fileURL) }
            let ext = fileURL.pathExtension.lowercased()
            do {
                if imageExtensions.contains(ext) {
                    let data = try Data(contentsOf: fileURL)
                    try viewModel.attachImageNormalized(data, name: fileURL.lastPathComponent)
                    imported += 1
                } else if ext == "pdf" {
                    try viewModel.attachPDF(at: fileURL)
                    imported += 1
                } else {
                    try viewModel.attachFile(at: fileURL)
                    imported += 1
                }
            } catch {
                continue
            }
        }
        return imported
    }
    #endif
}

private struct LaunchSplashView: View {
    @Environment(\.colorScheme) private var colorScheme
    @State private var appeared = false
    @State private var breathing = false

    private static let showcaseModes: [(mode: ConversationMode, title: String)] = [
        (.council, "模型议会"),
        (.compare, "并排对比"),
        (.debate, "多轮辩论")
    ]

    var body: some View {
        GeometryReader { proxy in
            let compact = LaunchSplashLayout.usesCompactMetrics(height: proxy.size.height)
            let markSize = LaunchSplashLayout.logoWidth(in: proxy.size)

            ZStack {
                SplashBackdrop(appeared: appeared, isDark: colorScheme == .dark)

                // 矮窗口（Duo 内屏横屏）内容高于屏幕时允许滚动，避免元素被裁掉。
                ScrollView {
                    VStack(spacing: compact ? 14 : 22) {
                        Spacer(minLength: proxy.size.height * (compact ? 0.06 : 0.14))

                        ZStack {
                            // 深海蓝 + 琥珀金双同心光环，呼应「四个 AI，一眼看结论」舞台视觉。
                            Circle()
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [
                                            StageGlancePalette.divergenceAmber.opacity(0.45),
                                            StageGlancePalette.stageNavy.opacity(0.32),
                                            ConversationMode.council.kownTint.opacity(0.28)
                                        ],
                                        startPoint: .topLeading,
                                        endPoint: .bottomTrailing
                                    ),
                                    lineWidth: 1.5
                                )
                                .frame(width: markSize * (compact ? 0.86 : 0.96), height: markSize * (compact ? 0.86 : 0.96))
                                .scaleEffect(breathing ? 1.04 : 0.96)
                                .opacity(appeared ? 0.85 : 0)

                            StageGlanceSplashCard(
                                compact: compact,
                                appeared: appeared,
                                breathing: breathing
                            )
                        }

                        VStack(spacing: compact ? 8 : 10) {
                            Text("Kown")
                                .font(.system(size: compact ? 32 : 38, weight: .black, design: .rounded))
                                .tracking(-1.0)
                                .foregroundStyle(
                                    LinearGradient(
                                        colors: colorScheme == .dark
                                            ? [Color.white, StageGlancePalette.dissenterYellow]
                                            : [StageGlancePalette.stageNavy, Color(red: 0.08, green: 0.36, blue: 0.72)],
                                        startPoint: .leading,
                                        endPoint: .trailing
                                    )
                                )
                                .opacity(appeared ? 1 : 0)
                                .offset(y: appeared ? 0 : 10)

                            HStack(spacing: 6) {
                                StageGlanceMicroGridIcon(size: 12)
                                Text("四个 AI，一眼看结论")
                                    .font(.caption.weight(.black))
                                    .tracking(0.4)
                            }
                            .foregroundStyle(.white)
                            .padding(.horizontal, 13)
                            .padding(.vertical, 6)
                            .background(StageGlancePalette.stageNavy, in: Capsule())
                            .overlay {
                                Capsule()
                                    .strokeBorder(StageGlancePalette.divergenceAmber.opacity(0.65), lineWidth: 1)
                            }
                            .opacity(appeared ? 1 : 0)
                            .offset(y: appeared ? 0 : 10)

                            Text("多数共识与关键异议一眼分明 · 双屏自适应洞察")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .opacity(appeared ? 1 : 0)
                                .offset(y: appeared ? 0 : 10)
                        }

                        // 多模型核心模式动态胶囊条(替代旧版假英文按钮)。
                        HStack(spacing: compact ? 8 : 10) {
                            ForEach(Array(Self.showcaseModes.enumerated()), id: \.offset) { index, item in
                                HStack(spacing: 6) {
                                    Image(systemName: item.mode.symbol)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(item.mode.kownTint)
                                    Text(item.title)
                                        .font(.caption.weight(.semibold))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                }
                                .padding(.horizontal, compact ? 10 : 12)
                                .padding(.vertical, compact ? 7 : 8)
                                .background(.regularMaterial, in: Capsule())
                                .overlay {
                                    Capsule()
                                        .strokeBorder(item.mode.kownTint.opacity(0.24), lineWidth: 1)
                                }
                                .shadow(color: item.mode.kownTint.opacity(0.10), radius: 10, x: 0, y: 5)
                                .scaleEffect(appeared ? 1 : 0.84)
                                .opacity(appeared ? 1 : 0)
                                .animation(
                                    .spring(response: 0.56, dampingFraction: 0.78).delay(0.12 + Double(index) * 0.08),
                                    value: appeared
                                )
                            }
                        }
                        .padding(.top, compact ? 2 : 6)

                        // 动态三节点呼吸进度指示
                        VStack(spacing: 8) {
                            HStack(spacing: 8) {
                                ForEach(0..<3, id: \.self) { index in
                                    let nodeTint = index == 2
                                        ? StageGlancePalette.divergenceAmber
                                        : Self.showcaseModes[index].mode.kownTint
                                    Circle()
                                        .fill(nodeTint)
                                        .frame(width: 7, height: 7)
                                        .scaleEffect(breathing ? (index == 1 ? 1.25 : 0.85) : (index == 1 ? 0.85 : 1.15))
                                        .opacity(appeared ? 0.88 : 0)
                                        .animation(
                                            .easeInOut(duration: 0.85)
                                                .repeatForever(autoreverses: true)
                                                .delay(Double(index) * 0.16),
                                            value: breathing
                                        )
                                }
                            }
                            Text("正在唤醒工作台…")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.tertiary)
                                .opacity(appeared ? 1 : 0)
                        }
                        .padding(.top, compact ? 4 : 10)

                        Spacer(minLength: proxy.size.height * (compact ? 0.06 : 0.12))
                    }
                    .padding(.horizontal, 24)
                    .frame(maxWidth: .infinity, minHeight: proxy.size.height)
                }
                .scrollIndicators(.hidden)
            }
            .onAppear {
                withAnimation(.spring(response: 0.72, dampingFraction: 0.84)) {
                    appeared = true
                }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    breathing = true
                }
            }
        }
        .kownEraseToAnyView()
    }
}

private struct SplashBackdrop: View {
    let appeared: Bool
    let isDark: Bool

    var body: some View {
        ZStack {
            LinearGradient(
                colors: isDark
                    ? [
                        StageGlancePalette.stageNavyDeep,
                        Color(red: 0.04, green: 0.09, blue: 0.22),
                        Color(red: 0.06, green: 0.08, blue: 0.16)
                    ]
                    : [
                        Color(red: 0.95, green: 0.97, blue: 1.0),
                        Color.white,
                        Color(red: 0.99, green: 0.97, blue: 0.92)
                    ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            Circle()
                .fill(StageGlancePalette.stageNavy.opacity(isDark ? 0.34 : 0.12))
                .frame(width: 360, height: 360)
                .blur(radius: 56)
                .offset(x: -90, y: appeared ? -100 : -64)

            Circle()
                .fill(StageGlancePalette.divergenceAmber.opacity(isDark ? 0.16 : 0.18))
                .frame(width: 300, height: 300)
                .blur(radius: 54)
                .offset(x: 118, y: -120)

            Circle()
                .fill(ConversationMode.compare.kownTint.opacity(isDark ? 0.14 : 0.10))
                .frame(width: 280, height: 280)
                .blur(radius: 52)
                .offset(x: -110, y: 240)

            Circle()
                .stroke(StageGlancePalette.divergenceAmber.opacity(isDark ? 0.22 : 0.18), lineWidth: 1)
                .frame(width: appeared ? 400 : 330, height: appeared ? 400 : 330)
                .scaleEffect(x: 1.15, y: 0.78)
                .offset(y: -36)
                .opacity(appeared ? 1 : 0)
        }
        .ignoresSafeArea()
    }
}

#if os(macOS)
/// macOS: 启动时如果 stdin / --prompt 有内容就存进 pending file,让 AppViewModel 启动后自动发送。
private func captureCLIPromptIfAny() {
    let argv = Array(CommandLine.arguments.dropFirst())
    for flag in ["-p", "--prompt"] {
        if let i = argv.firstIndex(of: flag), i + 1 < argv.endIndex {
            CLIPendingPrompt.store(argv[i + 1])
            return
        }
    }
    if isatty(STDIN_FILENO) == 0,
       let data = FileHandle.standardInput.readDataToEndOfFile() as Data?,
       !data.isEmpty,
       let text = String(data: data, encoding: .utf8)?
           .trimmingCharacters(in: .whitespacesAndNewlines),
       !text.isEmpty {
        CLIPendingPrompt.store(text)
    }
}
#endif
