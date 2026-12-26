import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

struct MainContentView: View {
    @Bindable var viewModel: AppViewModel
    @State private var showSystemPromptDrawer = false
    @FocusState private var inputFocused: Bool
    @Binding var showSettings: Bool
    /// iOS 合并菜单里打开会议纪要。macOS 仍走自己的工具栏，默认空操作。
    var onOpenMeetingNotes: () -> Void = {}
    /// iOS 合并菜单里打开语音随手记。
    var onOpenVoiceJournal: () -> Void = {}
    /// 分栏时收起或展开侧栏。导航栏隐藏后，开关改画在对话列顶栏里。
    var onToggleSidebar: (() -> Void)? = nil
    /// 侧栏当前是否展开。只用来切换开关的辅助功能名称。
    var sidebarVisible: Bool = true // pragma: allowlist secret
    /// 分栏横屏时把对话列右侧内容边距报给外层。左侧不再按这个宽度补齐，右侧让开状态图标的距离保持不变。
    var onLandscapeTrailingMargin: ((CGFloat) -> Void)? = nil
    /// 紧凑壳打开会话列表。系统导航栏藏起来后，入口改画在和卡片对齐的顶栏里。
    var onOpenConversations: () -> Void = {}
    /// 正在编辑/重发的历史轮(nil = 未打开)。
    @State private var editRequest: EditTurnRequest?
    /// 会话内查找状态。
    @State private var findQuery: String = ""
    @State private var findIndex: Int = 0
    @State private var scrollTarget: UUID?
    @FocusState private var findFocused: Bool
    /// 内置 iPhone Duo 形态预览模式（供顶栏和更多操作菜单快速切换）。
    @AppStorage(DuoPreviewMode.storageKey) private var duoPreviewModeRaw: String = DuoPreviewMode.auto.rawValue
    /// 当前 iPhone Duo 形态上下文。
    @Environment(\.duoLayoutContext) private var duoContext
    /// iPhone Duo 折痕双栏 Studio 工作台与外屏展开一键升舱协调器。
    @State private var duoWorkbench = DuoWorkbenchCoordinator.shared
    /// 批量执行 / 提示词队列 sheet 开关。
    @State private var showBatch = false
    /// 「一眼看结论」多模型分享海报实时预览弹窗载荷。
    @State private var glancePosterRequest: PosterGlanceShareRequest?
    #if os(iOS)
    /// 很矮的窗口里，更多操作改用可滚动列表，避免菜单底部的导出项落到屏幕外。
    @State private var showSessionActionsSheet = false
    #endif
    #if os(iOS)
    /// iOS 导出时待分享的文件(包成 Identifiable 以驱动 .sheet(item:))。
    @State private var shareSheet: ShareSheetPayload?
    /// 内屏 / iPad 宽窗口时加大边距，外屏继续用紧凑间距。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private var usesCompactPhoneChrome: Bool {
        if duoContext.isSimulatedPreview {
            return duoContext.isOuterCompact
        }
        return AdaptiveLayoutPolicy.usesCompactPhoneChrome(
            horizontal: horizontalSizeClass,
            vertical: verticalSizeClass
        )
    }

    /// 对话列可用高度。由 onGeometryChange 上报；首帧为 0 时，空会话页先保持原来的高窗口排版。
    @State private var emptyStateAvailableHeight: CGFloat = 0
    #endif
    /// 对话列实测宽度。分栏后聊天列可能远窄于窗口，回答面板要按这一列来决定是否堆叠。
    @State private var chatColumnWidth: CGFloat = 0
    #if os(iOS)
    /// 模式栏实测宽度。用来决定模式按钮显示文字还是图标。
    @State private var modeBarWidth: CGFloat = 0
    /// 模式按钮这一段实际分到的宽度。比整条模式栏更准，窄对话列才不会把图标画到更多和新建下面。
    @State private var modeTabSlotWidth: CGFloat = 0
    /// 空会话滚动区的高度。输入坞变高时，用这块高度决定要不要收紧示例提问。
    @State private var emptyStateViewportHeight: CGFloat = 0
    /// 键盘盖住对话列时额外抬起的高度。Duo 外屏横屏的键盘会浮在输入框上，系统安全区不会自己让开。
    @State private var keyboardBottomInset: CGFloat = 0
    /// 对话列当前在屏幕上的位置。用来判断键盘有没有盖住列底。
    @State private var composerColumnFrame: CGRect = .zero
    /// 最近一次键盘框。列高变化时用它重新计算要抬起多少。
    @State private var lastKeyboardFrame: CGRect = .null
    /// 对话列当前尺寸。旋转后滚动区高度可能还停在上一个方向，尺寸一变就丢掉旧高度重新测。
    @State private var columnLayoutSize: CGSize = .zero
    /// 横屏时状态图标那一侧要额外让开的宽度。系统安全区已经够宽时保持 0。
    @State private var leadingStatusClearance: CGFloat = 0
    @State private var trailingStatusClearance: CGFloat = 0
    /// 对话列自己收到的安全区。窗口安全区报 0 时，用它判断系统是不是已经让开。
    @State private var columnSafeAreaLeading: CGFloat = 0
    @State private var columnSafeAreaTrailing: CGFloat = 0
    /// 对话列在补白之前离窗口左右边缘的距离。导航容器有时会先让开一侧，安全区却仍报 0。
    @State private var columnMeasuredLeading: CGFloat = 0
    @State private var columnMeasuredTrailing: CGFloat = 0
    /// 左右边距补齐量。状态条只占一侧，这里保持 0，空着的一侧不再跟着拉开。
    @State private var leadingMarginBalance: CGFloat = 0
    @State private var trailingMarginBalance: CGFloat = 0
    /// 当前窗口尺寸。竖屏且右侧状态轨够宽时，模式选择改放到这条轨上。
    @State private var compactWindowSize: CGSize = .zero
    /// 紧凑壳标题相对顶栏中线的偏移。标题留在内容列正中，和下面的卡片对齐。
    /// 左右让开不一样时，也不再为了窗口中线把标题挪出这一列。
    @State private var compactTitleOffset: CGFloat = 0
    /// 紧凑壳标题实测宽度。偏移时用它判断会不会压住会话列表或右侧状态轨。
    @State private var compactTitleWidth: CGFloat = 156
    /// 紧凑壳顶栏在屏幕上的位置。标题宽度变化时，用这块位置重新计算偏移。
    @State private var compactHeaderFrame: CGRect = .zero
    /// 对话列右边缘离窗口右边的距离。含系统已经让开的状态轨。
    @State private var compactTrailingReserved: CGFloat = 0
    /// 分栏对话列在补模式轨之前，右边缘离窗口右边的距离。已经够宽时不再追加留白。
    @State private var splitContentTrailingGap: CGFloat = 0
    #endif

    var body: some View {
        ZStack {
            MainWorkspaceBackdrop(mode: viewModel.currentMode)
            #if os(iOS)
            // 输入坞放回纵向排列，键盘升起时整列跟着上移，输入框不会被键盘盖住。
            // 叠在底部的写法量不到键盘安全区，Duo 外屏横屏会把问题框压进键盘里。
            VStack(spacing: 0) {
                // 分栏时系统导航栏和侧栏顶栏不在同一高度。自己画标题行，搜索框才能和模式栏对齐。
                // 紧凑壳也自己画顶栏。系统按钮的左右边距和卡片不是同一个值，会话列表按钮会对不齐下面的模式栏。
                // 外屏横屏弹出键盘时先收起标题行，剩下的高度留给对话。
                if !collapsesChromeForKeyboard {
                    if usesCompactPhoneChrome {
                        compactSessionHeader
                    } else {
                        splitSessionHeader
                    }
                }
                // 右侧状态轨够宽时，模式选择改放到轨上。
                // 紧凑壳从标题下面直接开始。分栏仍留一行和搜索框同高的当前模式，会话卡片才能和介绍卡齐平。
                if !usesTrailingModeRail {
                    // 键盘弹起后模式栏和标题行一起让位，键盘收起再回来。
                    if !collapsesChromeForKeyboard {
                        mobileModeBar
                    }
                } else if !usesCompactPhoneChrome {
                    splitModeStatusRow
                }
                workspacePathBar
                if viewModel.showFind {
                    findBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(2)
                }
                foldEscalationBanner
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .clipped()
                    .environment(\.chatColumnWidth, chatColumnWidth)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { width in
                        chatColumnWidth = width
                    }
                mobileComposerDock
            }
            // 列底量在键盘留白之前。留白加在外层后外框底边不动，再用旧底边计算会把主线程拖进布局循环。
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                if composerColumnFrame != frame {
                    composerColumnFrame = frame
                }
                refreshKeyboardBottomInset(keyboardFrame: lastKeyboardFrame)
            }
            // 只抬起仍被键盘盖住的高度。系统安全区已经让开时，这里保持 0。
            .padding(.bottom, keyboardBottomInset)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                // 旋转或折叠后，上一方向的滚动区高度和模式条宽度都不能继续用。
                if columnLayoutSize != .zero && columnLayoutSize != size {
                    emptyStateViewportHeight = 0
                    modeTabSlotWidth = 0
                    modeBarWidth = 0
                }
                if columnLayoutSize != size {
                    columnLayoutSize = size
                }
                refreshLandscapeStatusClearance()
                refreshTrailingModeRail()
            }
            // 先量系统安全区和列的位置，再决定还要补多少。量在补白之前，补白不会反过来改测量结果。
            .onGeometryChange(for: EdgeInsets.self) { proxy in
                proxy.safeAreaInsets
            } action: { insets in
                if abs(columnSafeAreaLeading - insets.leading) > 0.5 {
                    columnSafeAreaLeading = insets.leading
                }
                if abs(columnSafeAreaTrailing - insets.trailing) > 0.5 {
                    columnSafeAreaTrailing = insets.trailing
                }
                refreshLandscapeStatusClearance()
                refreshTrailingModeRail()
            }
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                updateMeasuredColumnInsets(frame)
                refreshTrailingModeRail()
            }
            // 横屏状态图标可能落在左侧或右侧。系统安全区不够时，整列一起让开，模式栏和输入坞仍对齐。
            .padding(.leading, leadingStatusClearance)
            .padding(.trailing, trailingStatusClearance)
            // 量的是补齐之前的内容边缘。补齐加在外层，测量结果不会跟着来回变。
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                refreshLandscapeMarginBalance(contentFrame: frame)
            }
            .padding(.leading, leadingMarginBalance)
            .padding(.trailing, trailingMarginBalance)
            // 分栏右侧空位不够时，对话列再让开模式轨。已经够宽的横屏空位不再追加，右侧不会空出第二条。
            .padding(.trailing, splitModeRailTrailingPadding)
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { notification in
                let frame = keyboardFrame(from: notification)
                lastKeyboardFrame = frame
                refreshKeyboardBottomInset(keyboardFrame: frame)
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                lastKeyboardFrame = .null
                keyboardBottomInset = 0
            }
            #else
            VStack(spacing: 0) {
                desktopSessionHeader
                workspacePathBar
                if viewModel.showFind {
                    findBar
                        .transition(.move(edge: .top).combined(with: .opacity))
                        .zIndex(2)
                }
                foldEscalationBanner
                content
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    // 用对话列实际宽度决定回答是否堆叠；背景 GeometryReader 在 Duo 上会一直报 0。
                    .environment(\.chatColumnWidth, chatColumnWidth)
                    .onGeometryChange(for: CGFloat.self) { proxy in
                        proxy.size.width
                    } action: { width in
                        chatColumnWidth = width
                    }
                PendingFileWritesView()
                    .padding(.horizontal, 14)
                    .padding(.bottom, 6)
                VStack(spacing: 0) {
                    ActiveProviderBar(viewModel: viewModel, onOpenSettings: { showSettings = true }) // pragma: allowlist secret
                    InputBarView(
                        viewModel: viewModel,
                        showSystemPromptDrawer: $showSystemPromptDrawer,
                        inputFocused: $inputFocused,
                        onOpenSettings: { showSettings = true } // pragma: allowlist secret
                    )
                }
                .background {
                    Rectangle()
                        .fill(.ultraThinMaterial)
                        .overlay {
                            LinearGradient(
                                colors: [modeTint.opacity(0.05), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        }
                }
                .overlay(alignment: .top) {
                    Rectangle()
                        .fill(Color.primary.opacity(0.07))
                        .frame(height: 1)
                }
            }
            #endif
        }
        #if os(iOS)
        // 模式轨叠在对话页上，不参与对话页的高度计算。放进同一层时，轨比键盘上方的空间高，会把整页顶出屏幕。
        .overlay(alignment: .topTrailing) {
            // 模式轨画进右侧状态列。对话列已经让开这条状态列，轨再往左会盖住示例提问。
            // 状态列比轨宽时，轨在这条列里居中，按钮中线和上面的 Wi-Fi 对齐。
            if usesTrailingModeRail {
                trailingModeRail
                    .padding(.trailing, AdaptiveLayoutPolicy.trailingModeRailTrailingInset(reservedWidth: modeRailCenteringWidth))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    // 轨顶按窗口顶部计算。分栏竖屏的安全区会把 88 点再往下推，右侧又空出一截。
                    .ignoresSafeArea(.container, edges: [.top, .trailing])
                    // 键盘上方放不下整条轨时，轨留在原位。放得下时，更多和新建仍停在键盘上方。
                    .ignoresSafeArea(.keyboard, edges: modeRailIgnoresKeyboard ? .bottom : [])
            }
        }
        #endif
        // 对话列跟着当前窗口宽度走。旋转后如果子视图还停在旧宽度，这里把它收回窗口内。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .navigationTitle(currentConversationTitle)
        // Duo 的导航栏会把额外按钮挤出工具栏、叠到内容上。更多操作改画在模式栏里，位置由当前窗口宽度决定。
        .sheet(isPresented: $showBatch) {
            BatchView(viewModel: viewModel)
        }
        #if os(iOS)
        .sheet(item: $shareSheet) { payload in
            ShareSheet(activityItems: [payload.url])
        }
        #endif
        .sheet(item: $editRequest) { req in
            EditTurnSheet(viewModel: viewModel, turnID: req.id, initialText: req.text)
        }
        .sheet(item: $glancePosterRequest) { req in
            GlancePosterShareSheetView(request: req)
        }
        .alert(viewModel.budgetGate?.isHardLimit == true ? "已超出本月预算上限" : "成本预算提醒", isPresented: Binding( // pragma: allowlist secret
            get: { viewModel.budgetGate != nil },
            set: { if !$0 { viewModel.budgetGate = nil } }
        ), presenting: viewModel.budgetGate) { gate in
            Button(gate.isHardLimit ? "仍要发送(超预算)" : "仍要发送", role: .destructive) { viewModel.confirmBudgetAndSend() }
            Button("取消", role: .cancel) { viewModel.budgetGate = nil }
        } message: { gate in
            Text(gate.message)
        }
        #if os(iOS)
        // 用对话列实际高度决定空会话页顺序。不看设备型号；背景 GeometryReader 在 Duo 上会一直报 0。
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { height in
            emptyStateAvailableHeight = height
        }
        #endif
        .onAppear {
            #if !os(iOS)
            // iOS 上不 auto-focus(避免 NavigationStack push 动画与 @FocusState 抢占),
            // 让用户点输入框自然唤起键盘
            inputFocused = true // pragma: allowlist secret
            #endif
        }
        .onChange(of: viewModel.showFind) { _, showing in
            if showing {
                DispatchQueue.main.async { findFocused = true } // pragma: allowlist secret
            } else {
                findQuery = ""
                findFocused = false
            }
        }
        .onChange(of: viewModel.isRunning) { _, running in
            if !running,
               duoWorkbench.pendingEscalationConversationID == viewModel.selectedConversationID,
               duoContext.isInnerUnfolded {
                viewModel.evaluateFoldEscalationOnUnfold(coordinator: duoWorkbench)
            }
        }
        .onChange(of: viewModel.selectedConversationID) { _, nextID in
            if duoWorkbench.escalationCandidate?.conversationID != nextID {
                duoWorkbench.clearEscalationBanner()
            }
        }
        .animation(.spring(response: 0.26, dampingFraction: 0.86), value: viewModel.showFind)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: duoWorkbench.escalationCandidate?.id)
        .kownConversationHandoff(
            conversation: viewModel.selectedConversation,
            draftPrompt: viewModel.prompt
        )
    }

    /// 外屏速查展开到 7.6" 内屏时的非侵入式「一键升舱」顶部胶囊横幅。
    @ViewBuilder
    private var foldEscalationBanner: some View {
        if let candidate = duoWorkbench.escalationCandidate,
           candidate.conversationID == viewModel.selectedConversationID {
            FoldEscalationBannerView(
                candidate: candidate,
                isEscalatingCompare: duoWorkbench.isEscalatingCompare,
                errorMessage: duoWorkbench.escalationError,
                onEscalateCompare: {
                    viewModel.escalateDirectTurnToCompare(
                        turnID: candidate.turnID,
                        secondaryProviderID: candidate.secondaryProvider?.id,
                        coordinator: duoWorkbench
                    )
                },
                onEscalateCouncil: {
                    viewModel.escalateDirectTurnToCouncil(
                        turnID: candidate.turnID,
                        coordinator: duoWorkbench
                    )
                },
                onDismiss: {
                    withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                        duoWorkbench.dismissEscalation(turnID: candidate.turnID)
                    }
                }
            )
            .padding(.horizontal, duoContext.contentHorizontalInset)
            .padding(.top, 6)
            .transition(.move(edge: .top).combined(with: .opacity))
        }
    }

    /// 传给空会话页的可用高度。优先用滚动区实测高度；还没测到时退回整页高度。
    /// macOS 不使用这项，保持原来的空状态。
    private var emptyStateHeightForLayout: CGFloat {
        #if os(iOS)
        emptyStateViewportHeight > 0 ? emptyStateViewportHeight : emptyStateAvailableHeight
        #else
        0
        #endif
    }

    #if !os(iOS)
    private var desktopSessionHeader: some View {
        let mode = viewModel.currentMode
        let tint = mode.kownTint
        let turnCount = viewModel.selectedConversation?.turns.count ?? 0
        let providerCount = viewModel.providersForCurrentSend().panel.count
        return HStack(spacing: 14) {
            KownModeMark(mode: mode, size: 42)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text(currentConversationTitle)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                        .lineLimit(1)
                    Text(mode.localizedDisplayName)
                        .font(.caption.weight(.black))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.11), in: Capsule())
                }
                Text(mode.kownModeDescription)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 12)
            headerMetric("\(turnCount)", label: "轮次", tint: tint)
            headerMetric("\(providerCount)", label: "模型", tint: providerCount == 0 ? .orange : tint)
            if viewModel.isRunning {
                headerMetric("进行中", label: "状态", tint: .green)
            }
            HStack(spacing: 8) {
                if duoWorkbench.isCollapsedToPill {
                    DuoWorkbenchRestorePill(
                        label: duoWorkbench.collapsedPillLabel,
                        symbol: duoWorkbench.collapsedPillSymbol,
                        tint: tint
                    ) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            duoWorkbench.restoreFromOuterPill(on: viewModel)
                        }
                    }
                }
                DuoPreviewSwitcherMenu(tint: tint, compactIconOnly: false)
                desktopHeaderButton("doc.richtext", tint: tint, help: "PDF 对照工作台") {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        duoWorkbench.openPDFWorkbench(on: viewModel)
                    }
                }
                desktopHeaderButton(viewModel.showFind ? "xmark" : "magnifyingglass", tint: tint, help: "会话内查找") {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) { viewModel.showFind.toggle() }
                }
                desktopHeaderButton("command", tint: tint, help: "命令面板") {
                    viewModel.showCommandPalette = true // pragma: allowlist secret
                }
                desktopExportMenu(tint: tint)
                desktopHeaderButton("square.and.pencil", tint: tint, filled: true, help: "新建会话") { // pragma: allowlist secret
                    viewModel.newConversation(mode: viewModel.currentMode)
                }
            }
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background {
            ZStack {
                Rectangle().fill(.thinMaterial)
                LinearGradient(
                    colors: [tint.opacity(0.11), mode.kownSecondaryTint.opacity(0.05), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle().fill(tint.opacity(0.12)).frame(height: 1)
        }
    }

    private func headerMetric(_ value: String, label: String, tint: Color) -> some View {
        VStack(alignment: .trailing, spacing: 1) {
            Text(value)
                .font(.caption.weight(.black))
                .foregroundStyle(tint)
                .monospacedDigit()
            Text(label)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
    }

    private func desktopHeaderButton(
        _ symbol: String,
        tint: Color,
        filled: Bool = false,
        help: String,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(filled ? Color.white : tint)
                .frame(width: 32, height: 32)
                .background {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(filled ? tint : Color.platformControlBackground.opacity(0.58))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(filled ? Color.white.opacity(0.24) : tint.opacity(0.16), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .help(help)
    }

    private func desktopExportMenu(tint: Color) -> some View {
        Menu {
            exportMenuItems(conversation: viewModel.selectedConversation)
        } label: {
            Image(systemName: "square.and.arrow.up")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 32, height: 32)
                .background {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .fill(Color.platformControlBackground.opacity(0.58))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(tint.opacity(0.16), lineWidth: 1)
                }
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("导出会话")
    }
    #endif

    // MARK: - 会话内查找

    /// 当前会话里命中 query 的 turn id 列表(在 prompt / 各回答 / chair / summary 里找)。
    private var findMatches: [UUID] {
        let q = findQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 1, let turns = viewModel.selectedConversation?.turns else { return [] }
        return turns.filter { turn in
            if turn.prompt.lowercased().contains(q) { return true } // pragma: allowlist secret
            if turn.responses.values.contains(where: { $0.lowercased().contains(q) }) { return true } // pragma: allowlist secret
            if (turn.chairSummary ?? "").lowercased().contains(q) { return true } // pragma: allowlist secret
            if (turn.summaryText ?? "").lowercased().contains(q) { return true } // pragma: allowlist secret
            return false
        }.map(\.id)
    }

    private var findBar: some View {
        let matches = findMatches
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                findInput
                findControls(matches: matches)
            }
            VStack(spacing: 6) {
                findInput
                HStack {
                    Spacer(minLength: 0)
                    findControls(matches: matches)
                }
            }
        }
        #if os(iOS)
        .padding(.horizontal, phoneContentInset)
        #else
        .padding(.horizontal, 14)
        #endif
        .padding(.vertical, 6)
        .background(.regularMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(modeTint.opacity(0.14))
                .frame(height: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.findBar")
    }

    private var findInput: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.semibold))
                .foregroundStyle(modeTint.opacity(0.85))
                .accessibilityHidden(true) // pragma: allowlist secret
            TextField("在本会话内查找", text: $findQuery)
                .textFieldStyle(.plain)
                .focused($findFocused)
                #if os(iOS)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.search)
                #endif
                .onChange(of: findQuery) { _, _ in
                    findIndex = 0
                    if let first = findMatches.first { scrollTarget = first }
                }
                .onSubmit { jumpFind(+1, findMatches) }
            if !findQuery.isEmpty {
                Button {
                    findQuery = ""
                    findFocused = true // pragma: allowlist secret
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(
                            width: iPhoneDuoChromeMetrics.findControlButtonSide,
                            height: iPhoneDuoChromeMetrics.findControlButtonSide
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空查找关键词")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, findQuery.isEmpty ? 10 : 2)
        .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
        .background(Color.platformControlBackground.opacity(0.62), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(findFocused ? modeTint.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
        }
        .frame(minWidth: 150)
    }

    private func findControls(matches: [UUID]) -> some View {
        let side = iPhoneDuoChromeMetrics.findControlButtonSide
        return HStack(spacing: 4) {
            if !findQuery.isEmpty {
                Text(findStatus(matches: matches))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(matches.isEmpty ? .orange : .secondary)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 44, alignment: .trailing)
            }
            Button { jumpFind(-1, matches) } label: {
                Image(systemName: "chevron.up")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(matches.isEmpty ? Color.secondary.opacity(0.4) : Color.primary)
                    .frame(width: side, height: side)
                    .background(Color.primary.opacity(0.05), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(matches.isEmpty)
            .accessibilityLabel("上一处匹配")
            Button { jumpFind(+1, matches) } label: {
                Image(systemName: "chevron.down")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(matches.isEmpty ? Color.secondary.opacity(0.4) : Color.primary)
                    .frame(width: side, height: side)
                    .background(Color.primary.opacity(0.05), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(matches.isEmpty)
            .accessibilityLabel("下一处匹配")
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                    closeFind()
                }
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: side, height: side)
                    .background(Color.primary.opacity(0.06), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭会话内查找")
        }
    }

    private func findStatus(matches: [UUID]) -> String {
        if findQuery.isEmpty { return "" }
        if matches.isEmpty { return "无匹配" }
        return "\(min(findIndex + 1, matches.count))/\(matches.count)"
    }

    private func jumpFind(_ delta: Int, _ matches: [UUID]) {
        guard !matches.isEmpty else { return }
        findIndex = (findIndex + delta + matches.count) % matches.count
        scrollTarget = matches[findIndex]
    }

    private func closeFind() {
        viewModel.showFind = false
        findQuery = ""
        findFocused = false
    }

    /// 打开「编辑并重发」sheet,初值用该轮原始 prompt。
    private func requestEdit(_ turnID: UUID) {
        guard let t = viewModel.selectedConversation?.turns.first(where: { $0.id == turnID }) else { return }
        editRequest = EditTurnRequest(id: turnID, text: t.prompt)
    }

    /// 追问:聚焦输入框继续在该轮结论之上提问。若该轮不是最新轮,先分支再聚焦。
    private func requestFollowUp(_ turnID: UUID) {
        if let conv = viewModel.selectedConversation, conv.turns.last?.id != turnID {
            viewModel.forkConversation(fromTurnID: turnID)
        }
        inputFocused = true // pragma: allowlist secret
    }

    /// 导出单轮报告:复用整会话导出的存盘 / 分享管线。
    private func exportTurnReport(_ turnID: UUID) {
        guard let report = viewModel.turnReport(turnID: turnID) else { return }
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = report.fileName
        panel.canCreateDirectories = true // pragma: allowlist secret
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? report.text.data(using: .utf8)?.write(to: url, options: .atomic)
        }
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(report.fileName)
        try? report.text.data(using: .utf8)?.write(to: url, options: .atomic)
        shareSheet = ShareSheetPayload(url: url)
        #endif
    }

    /// 打开多模型「一眼看结论」分享海报实时预览弹窗。
    private func presentGlancePoster(
        for conversation: Conversation?,
        turnID: UUID? = nil,
        initialLabelMode: PosterGlanceLabelMode = .anonymous
    ) {
        guard let conversation,
              PosterGlanceBuilder.supportsGlancePoster(mode: conversation.mode),
              let targetTurn = turnID.flatMap({ id in conversation.turns.first(where: { $0.id == id }) })
                ?? PosterGlanceBuilder.latestEligibleTurn(in: conversation) else {
            return
        }
        glancePosterRequest = PosterGlanceShareRequest(
            conversationTitle: conversation.title,
            mode: conversation.mode,
            turns: conversation.turns,
            initialTurnID: targetTurn.id,
            initialLabelMode: initialLabelMode
        )
    }

    /// 复制单轮为图片：多模型会话（Council / Compare / Debate / Tournament）打开「一眼看结论」海报实时预览，其余模式直接复制并排长图。
    private func shareTurnImage(_ turnID: UUID) {
        guard let conv = viewModel.selectedConversation,
              let turn = conv.turns.first(where: { $0.id == turnID }) else { return }
        if PosterGlanceBuilder.supportsGlancePoster(mode: conv.mode) {
            presentGlancePoster(for: conv, turnID: turn.id)
            return
        }
        AnswerImageExporter.copyTurnToClipboard(turn: turn, mode: conv.mode)
    }

    /// 复制整会话为一张长图到剪贴板。
    private func shareSessionImage() {
        guard let conv = viewModel.selectedConversation else { return }
        AnswerImageExporter.copySessionToClipboard(conversation: conv)
    }

    // MARK: - 整会话导出

    #if os(iOS)
    /// 窗口够高时用系统菜单；外屏横屏这类矮窗口改用可滚动列表，导出项不会掉到屏幕下面。
    private var usesScrollableSessionActions: Bool {
        EmptyStateLayout.usesDenseShortWindow(availableHeight: emptyStateAvailableHeight)
    }

    private var sessionActionsMenu: some View {
        Group {
            if usesScrollableSessionActions {
                Button {
                    showSessionActionsSheet = true // pragma: allowlist secret
                } label: {
                    sessionActionsLabel
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多操作")
                .sheet(isPresented: $showSessionActionsSheet) {
                    sessionActionsSheet
                }
            } else {
                Menu {
                    sessionActionButtons
                    Divider()
                    exportMenuItems(conversation: viewModel.selectedConversation)
                } label: {
                    sessionActionsLabel
                }
                .buttonStyle(.plain)
                .accessibilityLabel("更多操作")
            }
        }
    }

    private var sessionActionsLabel: some View {
        Image(systemName: "ellipsis.circle")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.primary)
            // 更多操作和模式切换一样，点击区域提到 44 点。
            .frame(width: 44, height: 44)
            .background(.thinMaterial, in: Circle())
            .overlay {
                Circle().strokeBorder(viewModel.currentMode.kownTint.opacity(0.12), lineWidth: 1)
            }
    }

    /// 先关掉矮窗口的操作列表，再打开下一层，避免两个 sheet 叠在一起。
    private func runSessionAction(_ action: @escaping () -> Void) {
        if showSessionActionsSheet {
            showSessionActionsSheet = false
            DispatchQueue.main.async(execute: action)
        } else {
            action()
        }
    }

    @ViewBuilder
    private var sessionActionButtons: some View {
            // 窄窗口放不下两个尾部菜单，会话操作和更多工具收进同一个菜单，避免按钮掉到内容上。
            Button {
                runSessionAction { viewModel.showCommandPalette = true } // pragma: allowlist secret
            } label: {
                Label("命令面板", systemImage: "command")
            }
            Button {
                runSessionAction { duoWorkbench.openCanvas(on: viewModel) }
            } label: {
                Label("Artifacts 画布", systemImage: "rectangle.righthalf.inset.filled")
            }
            Button {
                runSessionAction { duoWorkbench.openPDFWorkbench(on: viewModel) }
            } label: {
                Label("PDF 对照工作台", systemImage: "doc.richtext")
            }
            Button {
                runSessionAction { onOpenMeetingNotes() }
            } label: {
                Label("会议纪要", systemImage: "waveform.badge.mic")
            }
            Button {
                runSessionAction { onOpenVoiceJournal() }
            } label: {
                Label("语音随手记", systemImage: "mic.badge.plus")
            }
            Button {
                runSessionAction { showSettings = true } // pragma: allowlist secret
            } label: {
                Label("厂商配置", systemImage: "gearshape")
            }
            Divider()
            Button {
                runSessionAction {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        viewModel.showFind.toggle()
                        if !viewModel.showFind { findQuery = "" }
                    }
                }
            } label: {
                Label(viewModel.showFind ? "关闭会话内查找" : "会话内查找",
                      systemImage: viewModel.showFind ? "xmark.circle" : "magnifyingglass")
            }
            Button {
                runSessionAction { showBatch = true } // pragma: allowlist secret
            } label: {
                Label("批量执行 / 提示词队列", systemImage: "square.grid.3x3.fill.square")
            }
            Menu {
                ForEach(DuoPreviewMode.allCases) { mode in
                    Button {
                        runSessionAction {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                duoPreviewModeRaw = mode.rawValue
                            }
                        }
                    } label: {
                        if duoPreviewModeRaw == mode.rawValue {
                            Label(mode.displayName, systemImage: "checkmark")
                        } else {
                            Label(mode.displayName, systemImage: mode.symbol)
                        }
                    }
                }
            } label: {
                Label("iPhone Duo 形态预览", systemImage: "rectangle.split.2x1")
            }
    }

    /// 矮窗口的更多操作列表。内容可以滚动，底部导出不会被屏幕裁掉。
    /// 关闭按钮放在列表外面，滚动到导出时仍留在顶部。
    private var sessionActionsSheet: some View {
        VStack(spacing: 0) {
            HStack {
                Text("更多操作")
                    .font(.headline)
                Spacer()
                Button {
                    showSessionActionsSheet = false
                } label: {
                    Text("完成")
                        .font(.body.weight(.semibold))
                        // 文字按钮本身偏矮，补上内边距后点击区域接近 44 点。
                        .padding(.horizontal, 8)
                        .frame(minWidth: 52, minHeight: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("完成")
            }
            .padding(.horizontal, 20)
            .padding(.top, 18)
            .padding(.bottom, 8)
            List {
                sessionActionButtons
                Section("导出") {
                    exportMenuItems(conversation: viewModel.selectedConversation)
                }
            }
            // 端到端直接滑这张列表。矮窗口里对整个窗口上滑带不动它。
            .accessibilityIdentifier("kown.sessionActionsList")
            .listSectionSpacing(10)
            #if os(iOS)
            // 列表已经落到状态图标下面时，用满右侧；还和 Wi-Fi 并排就继续让开。
            .reclaimsStatusColumn()
            #endif
        }
        // 外屏横屏这类矮窗口直接拉到最高，导出项少滚一段就能看到。
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
    }
    #endif

    @ViewBuilder
    private func exportMenuItems(conversation conv: Conversation?) -> some View {
        if let conv, PosterGlanceBuilder.supportsGlancePoster(mode: conv.mode) {
            Button {
                #if os(iOS)
                runSessionAction { presentGlancePoster(for: conv) }
                #else
                presentGlancePoster(for: conv)
                #endif
            } label: {
                Label("生成「一眼看结论」分享海报", systemImage: "rectangle.grid.2x2.fill")
            }
            .disabled(PosterGlanceBuilder.latestEligibleTurn(in: conv) == nil)
            Divider()
        }
        ForEach(ConversationExporter.Format.allCases, id: \.self) { format in
            Button {
                if let conv { export(conv, as: format) }
            } label: {
                Label(format.menuTitle, systemImage: format.symbol)
            }
            .disabled(conv == nil)
        }
        Divider()
        Button {
            shareSessionImage()
        } label: {
            Label("复制整会话为图片", systemImage: "photo.on.rectangle.angled")
        }
        .disabled(conv?.turns.isEmpty != false)
        Button {
            if let conv { exportSessionPDF(conv) }
        } label: {
            Label("导出会话为 PDF", systemImage: "doc.richtext")
        }
        .disabled(conv?.turns.isEmpty != false)
        Button {
            if let conv { Platform.copyText(ConversationExporter.markdown(for: conv)) }
        } label: {
            Label("复制为 Markdown", systemImage: "doc.on.doc")
        }
        .disabled(conv == nil)
        Button {
            let all = ConversationExporter.markdownForAll(viewModel.activeConversations)
            saveText(all, fileName: "Kown-全部会话.md")
        } label: {
            Label("导出全部会话(Markdown)", systemImage: "tray.full")
        }
        .disabled(viewModel.conversations.isEmpty)
    }

    /// 把会话导出成指定格式:复用 saveText 的存盘 / 分享管线。
    private func export(_ conversation: Conversation, as format: ConversationExporter.Format) {
        saveText(ConversationExporter.text(for: conversation, format: format),
                 fileName: ConversationExporter.suggestedFileName(for: conversation, format: format))
    }

    /// 导出当前会话为多页 PDF(矢量、全文),复用 saveData 的存盘 / 分享管线。
    /// sessionPDF 现在是 async(块之间让出主线程),包进 Task 里跑,导出期间 UI 不卡死。
    private func exportSessionPDF(_ conversation: Conversation) {
        Task { @MainActor in
            guard let pdf = await AnswerImageExporter.sessionPDF(conversation: conversation) else { return }
            let safeTitle = conversation.title
                .replacingOccurrences(of: "/", with: "-")
                .replacingOccurrences(of: ":", with: "-")
            let name = safeTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Kown 会话" : safeTitle
            saveData(pdf, fileName: "\(name).pdf")
        }
    }

    /// 存二进制到文件:macOS 弹 NSSavePanel,iOS 落临时文件后系统分享(PDF / 图片等)。
    private func saveData(_ data: Data, fileName: String) {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.canCreateDirectories = true // pragma: allowlist secret
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? data.write(to: url, options: .atomic)
        }
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? data.write(to: url, options: .atomic)
        shareSheet = ShareSheetPayload(url: url)
        #endif
    }

    /// 存文本到文件:macOS 弹 NSSavePanel,iOS 落临时文件后系统分享。整会话 / 全部 / 单轮报告共用。
    private func saveText(_ text: String, fileName: String) {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.canCreateDirectories = true // pragma: allowlist secret
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? text.data(using: .utf8)?.write(to: url, options: .atomic)
        }
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? text.data(using: .utf8)?.write(to: url, options: .atomic)
        shareSheet = ShareSheetPayload(url: url)
        #endif
    }

    /// 回答后的快捷操作:把继续生成 / 质量增强 / 追问建议收拢到同一行,避免宽屏下散落在大空白里。
    @ViewBuilder
    private var postAnswerTools: some View {
        if let turn = viewModel.selectedConversation?.turns.last {
            let revising = viewModel.isRevising(turnID: turn.id)
            let checking = viewModel.isFactChecking(turnID: turn.id)
            let assessing = viewModel.isAssessingTrust(turnID: turn.id)
            VStack(alignment: .leading, spacing: 10) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        postAnswerActionButtons(for: turn, revising: revising, checking: checking, assessing: assessing)
                        Spacer(minLength: 0)
                    }
                    WrappingHStack(horizontalSpacing: 8, verticalSpacing: 7) {
                        postAnswerActionButtons(for: turn, revising: revising, checking: checking, assessing: assessing)
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(modeTint.opacity(0.12), lineWidth: 1)
                }

                postAnswerStatusAndResults(for: turn)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private func postAnswerActionButtons(for turn: Turn, revising: Bool, checking: Bool, assessing: Bool) -> some View {
        postActionChip("继续生成", systemImage: "arrow.down.circle") {
            viewModel.continueGenerating()
        }
        if turn.answerTrustReport == nil {
            postActionChip(assessing ? "分析中…" : "可信度",
                           systemImage: "checkmark.shield.fill",
                           disabled: assessing) {
                viewModel.assessAnswerTrust(turnID: turn.id)
            }
        }
        if turn.selfRevision == nil {
            postActionChip(revising ? "反思中…" : "自我反思",
                           systemImage: "arrow.triangle.2.circlepath",
                           disabled: revising) {
                viewModel.reviseTurn(turnID: turn.id)
            }
        }
        if turn.factCheck == nil {
            postActionChip(checking ? "核查中…" : "事实核查",
                           systemImage: "checkmark.shield",
                           disabled: checking) {
                viewModel.factCheckTurn(turnID: turn.id)
            }
        }
        if turn.redTeamResult == nil {
            let redTeaming = viewModel.isRedTeaming(turnID: turn.id)
            postActionChip(redTeaming ? "压测中…" : "红队压测",
                           systemImage: "shield.lefthalf.filled.badge.checkmark",
                           disabled: redTeaming) {
                viewModel.redTeamTurn(turnID: turn.id)
            }
        }
        // 接力流水线(MoA)仅 Direct 模式作为子动作出现,避免新增 ConversationMode。
        if viewModel.currentMode == .direct, turn.relayResult == nil {
            let relaying = viewModel.isRelaying(turnID: turn.id)
            postActionChip(relaying ? "接力中…" : "接力精炼",
                           systemImage: "arrow.triangle.turn.up.right.diamond",
                           disabled: relaying) {
                viewModel.relayTurn(turnID: turn.id)
            }
        }
        if viewModel.followUpSuggestions.isEmpty {
            postActionChip(viewModel.suggestingFollowUps ? "生成中…" : "追问建议",
                           systemImage: "sparkles",
                           disabled: viewModel.suggestingFollowUps) {
                viewModel.suggestFollowUps()
            }
        }
        // [生成式 UI] 一键为本轮问答现做交互工具(可回调模型)。改动局部、放在末尾,便于合并。
        if viewModel.canGenerateTool {
            postActionChip(viewModel.generatingTool ? "现做工具中…" : "生成交互工具",
                           systemImage: "wand.and.stars",
                           disabled: viewModel.generatingTool) {
                viewModel.generateTool(fromTurnID: turn.id)
            }
        }
        if PosterGlanceBuilder.supportsGlancePoster(mode: viewModel.currentMode) {
            postActionChip("生成「一眼看结论」分享海报",
                           systemImage: "rectangle.grid.2x2.fill") {
                presentGlancePoster(for: viewModel.selectedConversation, turnID: turn.id)
            }
        }
    }

    private func postActionChip(
        _ title: String,
        systemImage: String,
        disabled: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
                .foregroundStyle(disabled ? Color.secondary : Color.primary.opacity(0.84))
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                // iOS 上「可信度」「继续生成」这些后续操作至少 44 点高。
                .frame(minHeight: TapTarget.chipHeight)
                .background((disabled ? Color.secondary : modeTint).opacity(0.10), in: Capsule())
                .overlay {
                    Capsule().strokeBorder((disabled ? Color.secondary : modeTint).opacity(0.18), lineWidth: 1)
                }
                .fixedSize()
        }
        .buttonStyle(.plain)
        .disabled(disabled)
    }

    /// 追问建议和质量增强结果显示在操作条下方,不再把触发按钮拆成多行。
    @ViewBuilder
    private func postAnswerStatusAndResults(for turn: Turn) -> some View {
        if let err = viewModel.revisionErrors[turn.id] {
            Text(err).font(.caption2).foregroundStyle(.red)
        }
        if let err = viewModel.factCheckErrors[turn.id] {
            Text(err).font(.caption2).foregroundStyle(.red)
        }
        if let err = viewModel.trustReportErrors[turn.id] {
            Text(err).font(.caption2).foregroundStyle(.red)
        }
        if let err = viewModel.redTeamErrors[turn.id] {
            Text(err).font(.caption2).foregroundStyle(.red)
        }
        if let err = viewModel.relayErrors[turn.id] {
            Text(err).font(.caption2).foregroundStyle(.red)
        }
        if let err = viewModel.followUpError {
            Text(err)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret
        }
        if let revision = turn.selfRevision {
            SelfRevisionCard(revision: revision,
                             providerName: turn.providerSnapshot[revision.providerID]?.displayName)
        }
        if let factCheck = turn.factCheck {
            FactCheckCard(result: factCheck,
                          providerName: turn.providerSnapshot[factCheck.providerID]?.displayName)
        }
        if let trust = turn.answerTrustReport {
            AnswerTrustCard(report: trust)
        }
        if let redTeam = turn.redTeamResult {
            RedTeamCard(result: redTeam,
                        redName: turn.providerSnapshot[redTeam.redProviderID]?.displayName
                            ?? viewModel.providers.first(where: { $0.id.uuidString == redTeam.redProviderID })?.displayName,
                        defenderName: turn.providerSnapshot[redTeam.defenderProviderID]?.displayName
                            ?? viewModel.providers.first(where: { $0.id.uuidString == redTeam.defenderProviderID })?.displayName)
        }
        if let relay = turn.relayResult {
            RelayStagesView(result: relay)
        }
        if !viewModel.followUpSuggestions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(viewModel.followUpSuggestions, id: \.self) { q in
                    Button { viewModel.askFollowUp(q) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(modeTint)
                            Text(q)
                                .font(.callout)
                                .foregroundStyle(.primary)
                                .multilineTextAlignment(.leading)
                            Spacer(minLength: 6)
                            Image(systemName: "arrow.up.circle.fill")
                                .foregroundStyle(modeTint.opacity(0.7))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 11)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(modeTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(modeTint.opacity(0.18), lineWidth: 1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    /// 示例提问或场景模板写入后，把焦点交回输入框。
    /// 按钮点击的同一帧里直接聚焦时，输入框会亮起光标，但软件键盘经常不出来。下一拍再聚焦，键盘才能跟上。
    private func focusComposerAfterSample() {
        inputFocused = true // pragma: allowlist secret
        viewModel.focusInputRequest &+= 1
        #if os(iOS)
        // 按钮点击结束前键盘可能被系统收起。稍后再要一次焦点，让软件键盘跟上。
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
            inputFocused = true // pragma: allowlist secret
            viewModel.focusInputRequest &+= 1
        }
        #endif
    }

    @ViewBuilder
    private var content: some View {
        let conv = viewModel.selectedConversation
        let hasTurns = conv?.turns.isEmpty == false
        let hasLive = viewModel.liveTurnPrompt != nil
        // 一次 body 求值只算一遍(纯查询,内部对 providers 做 filter 等遍历),避免下面各分支重复调用。
        let sendProviders = viewModel.providersForCurrentSend()
        if !hasTurns && !hasLive && viewModel.currentMode == .structured {
            // Structured 模式即使还没有任何 turn,也要让用户先编辑 / 校验 JSON Schema。
            ScrollView {
                StructuredTurnsView(
                    viewModel: viewModel,
                    conversation: conv ?? Conversation(),
                    liveStates: [:],
                    livePrompt: nil,
                    livePanel: sendProviders.panel,
                    onEditTurn: { requestEdit($0) },
                    onFollowUpTurn: { requestFollowUp($0) },
                    onExportTurn: { exportTurnReport($0) },
                    onShareTurn: { shareTurnImage($0) },
                    availableHeight: emptyStateHeightForLayout
                )
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            .contentMargins(.bottom, 10, for: .scrollContent)
            // 结构化空会话也要量滚动区高度。整页高度会高估，外屏横屏编辑器就收不起来。
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                emptyStateViewportHeight = height
            }
            .id(emptyStateScrollID)
            #endif
        } else if !hasTurns && !hasLive {
            ScrollView {
                EmptyStateCard(
                    mode: viewModel.currentMode,
                    providers: viewModel.providers,
                    onOpenSettings: { showSettings = true }, // pragma: allowlist secret
                    onUseSamplePrompt: { prompt in
                        viewModel.prompt = prompt
                        focusComposerAfterSample()
                    },
                    onUseScenario: { s in
                        viewModel.startScenario(mode: s.mode, systemPrompt: s.systemPrompt)
                        focusComposerAfterSample()
                    },
                    availableHeight: emptyStateHeightForLayout
                )
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            // 底部多留一点，最后一条示例提问可以完整滚到输入坞上方。
            .contentMargins(.bottom, 16, for: .scrollContent)
            // 顶边距交给空会话页自己的留白，介绍卡才能和侧栏第一张卡片齐平。
            .contentMargins(.top, 0, for: .scrollContent)
            .clipped()
            // 量滚动区自己的高度。整页高度包含模式栏和输入坞，会高估空会话页能放下的内容。
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                emptyStateViewportHeight = height
            }
            // 旋转后重建滚动区，避免继续用竖屏测到的高度，横屏介绍卡才收得起来。
            // 布局过程中宽高可能是无穷大，这时不能转成 Int，否则会直接崩掉。
            .id(emptyStateScrollID)
            #endif
        } else {
            ScrollViewReader { proxy in
                ScrollView {
                    // 当前会话 == 正在跑的会话 时才把直播 state 透给 TurnsView。
                    // 否则用户切到别的会话只看历史,后台任务继续跑(切回原会话自然又看到直播)。
                    let showLive = viewModel.runningConvID == conv?.id
                    let lStates = showLive ? viewModel.liveStates : [:]
                    let lChair = showLive ? viewModel.liveChairState : nil
                    let lSummary = showLive ? viewModel.liveSummaryState : nil
                    let lPrompt = showLive ? viewModel.liveTurnPrompt : nil
                    let lImages = showLive ? viewModel.liveTurnImages : []
                    let lDebateRounds = showLive ? viewModel.liveDebateRounds : []
                    let lTournamentRounds = showLive ? viewModel.liveTournamentRounds : []
                    let lIsRunning = showLive && viewModel.isRunning
                    Group {
                        switch viewModel.currentMode {
                        case .council:
                            CouncilTurnsView(
                                viewModel: viewModel,
                                conversation: conv ?? Conversation(),
                                liveStates: lStates,
                                liveChairState: lChair,
                                liveSummaryState: lSummary,
                                livePrompt: lPrompt,
                                liveImages: lImages,
                                isRunning: lIsRunning,
                                livePanel: sendProviders.panel,
                                liveChair: viewModel.chairProvider,
                                liveSummary: viewModel.summaryProvider,
                                onEditTurn: { requestEdit($0) },
                                onFollowUpTurn: { requestFollowUp($0) },
                                onExportTurn: { exportTurnReport($0) },
                                onShareTurn: { shareTurnImage($0) },
                                onSharePoster: { turnID, labelMode in
                                    presentGlancePoster(for: conv, turnID: turnID, initialLabelMode: labelMode)
                                }
                            )
                        case .direct:
                            DirectTurnsView(
                                conversation: conv ?? Conversation(),
                                liveStates: lStates,
                                livePrompt: lPrompt,
                                liveImages: lImages,
                                livePanel: sendProviders.panel,
                                onForkTurn: { viewModel.forkConversation(fromTurnID: $0) },
                                onEditTurn: { requestEdit($0) },
                                onFollowUpTurn: { requestFollowUp($0) },
                                onExportTurn: { exportTurnReport($0) },
                                onShareTurn: { shareTurnImage($0) },
                                regenerateProviders: viewModel.regenerateCandidates,
                                onRegenerate: { viewModel.regenerateDirectWithModel(turnID: $0, newProviderID: $1) },
                                onApplyWrite: { viewModel.applyWrite(turnID: $0, write: $1) },
                                onUndoWrite: { viewModel.undoWrite(turnID: $0, write: $1) },
                                onEscalateStronger: { viewModel.escalateToStrongerModel(turnID: $0) },
                                onEscalateCouncil: { viewModel.escalateToCouncil(turnID: $0) },
                                onClearContextCutoff: { viewModel.clearContextCutoff() }
                            )
                        case .compare:
                            CompareTurnsView(
                                viewModel: viewModel,
                                conversation: conv ?? Conversation(),
                                liveStates: lStates,
                                liveChairState: lChair,
                                livePrompt: lPrompt,
                                liveImages: lImages,
                                livePanel: sendProviders.panel,
                                liveChair: sendProviders.chair,
                                onEditTurn: { requestEdit($0) },
                                onFollowUpTurn: { requestFollowUp($0) },
                                onExportTurn: { exportTurnReport($0) },
                                onShareTurn: { shareTurnImage($0) },
                                onSharePoster: { turnID, labelMode in
                                    presentGlancePoster(for: conv, turnID: turnID, initialLabelMode: labelMode)
                                }
                            )
                        case .debate:
                            DebateTurnsView(
                                viewModel: viewModel,
                                conversation: conv ?? Conversation(),
                                liveStates: lStates,
                                liveChairState: lChair,
                                liveDebateRounds: lDebateRounds,
                                livePrompt: lPrompt,
                                liveImages: lImages,
                                isRunning: lIsRunning,
                                livePanel: sendProviders.panel,
                                liveChair: viewModel.chairProvider,
                                onEditTurn: { requestEdit($0) },
                                onFollowUpTurn: { requestFollowUp($0) },
                                onExportTurn: { exportTurnReport($0) },
                                onShareTurn: { shareTurnImage($0) }
                            )
                        case .structured:
                            StructuredTurnsView(
                                viewModel: viewModel,
                                conversation: conv ?? Conversation(),
                                liveStates: lStates,
                                livePrompt: lPrompt,
                                liveImages: lImages,
                                livePanel: sendProviders.panel,
                                onEditTurn: { requestEdit($0) },
                                onFollowUpTurn: { requestFollowUp($0) },
                                onExportTurn: { exportTurnReport($0) },
                                onShareTurn: { shareTurnImage($0) }
                            )
                        case .tournament:
                            TournamentTurnsView(
                                viewModel: viewModel,
                                conversation: conv ?? Conversation(),
                                liveStates: lStates,
                                liveTournamentRounds: lTournamentRounds,
                                livePrompt: lPrompt,
                                liveImages: lImages,
                                isRunning: lIsRunning,
                                livePanel: sendProviders.panel,
                                onEditTurn: { requestEdit($0) },
                                onFollowUpTurn: { requestFollowUp($0) },
                                onExportTurn: { exportTurnReport($0) },
                                onShareTurn: { shareTurnImage($0) }
                            )
                        case .translate:
                            // Translate 复用 Direct 的单模型气泡列表(仅换头部标签/主题色)。
                            DirectTurnsView(
                                mode: .translate,
                                conversation: conv ?? Conversation(),
                                liveStates: lStates,
                                livePrompt: lPrompt,
                                liveImages: lImages,
                                livePanel: sendProviders.panel,
                                onForkTurn: { viewModel.forkConversation(fromTurnID: $0) },
                                onEditTurn: { requestEdit($0) },
                                onFollowUpTurn: { requestFollowUp($0) },
                                onExportTurn: { exportTurnReport($0) },
                                onShareTurn: { shareTurnImage($0) },
                                onApplyWrite: { viewModel.applyWrite(turnID: $0, write: $1) },
                                onUndoWrite: { viewModel.undoWrite(turnID: $0, write: $1) },
                                onClearContextCutoff: { viewModel.clearContextCutoff() }
                            )
                        }
                        if hasTurns, !(viewModel.runningConvID == conv?.id && viewModel.isRunning) {
                            postAnswerTools
                        }
                    }
                    Color.clear.frame(height: 12).id("bottom")
                }
                // 滚动用明确的短动画:默认 withAnimation(0.35s easeInOut)会把整个可见子树
                // 拉进隐式动画事务,流式输出时切回会话会明显卡顿。
                .onChange(of: viewModel.liveTurnPrompt) { _, _ in
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: scrollTarget) { _, target in
                    guard let target else { return }
                    withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(target, anchor: .top) }
                }
                // 全局搜索跳转:命令面板先切会话并置 pendingScrollTurnID,这里监听后滚到对应轮。
                // 切会话后新内容需要一帧布局,稍延后再滚,避免目标 turn 还没渲染。
                .onChange(of: viewModel.pendingScrollTurnID) { _, target in
                    guard let target else { return }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                        withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(target, anchor: .top) }
                        viewModel.pendingScrollTurnID = nil
                    }
                }
                #if os(iOS)
                .scrollDismissesKeyboard(.interactively)
                .contentMargins(.bottom, 18, for: .scrollContent)
                #endif
                .overlay(alignment: .bottomTrailing) {
                    if shouldOfferJumpToBottom(conversation: conv, hasLive: hasLive) {
                        jumpToBottomButton {
                            withAnimation(.easeInOut(duration: 0.22)) {
                                proxy.scrollTo("bottom", anchor: .bottom)
                            }
                        }
                        .padding(.trailing, 18)
                        .padding(.bottom, 18)
                    }
                }
            }
        }
    }

    private func shouldOfferJumpToBottom(conversation: Conversation?, hasLive: Bool) -> Bool {
        (conversation?.turns.count ?? 0) >= 3 || hasLive
    }

    private func jumpToBottomButton(action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label("到底部", systemImage: "arrow.down.to.line.compact")
                .font(.caption.weight(.bold))
                .foregroundStyle(modeTint)
                .padding(.horizontal, 14)
                .frame(minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                .background(.regularMaterial, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(modeTint.opacity(0.22), lineWidth: 1)
                }
                .shadow(color: modeTint.opacity(0.14), radius: 14, x: 0, y: 7)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("跳到会话底部")
    }

    /// Workspace 路径条 — 设置了 working folder 时在会话顶端显示完整路径。
    /// 点击在 Finder 里展开;✕ 解除 workspace。
    @ViewBuilder
    private var workspacePathBar: some View {
        if let path = viewModel.currentWorkspaceDisplayPath {
            let tint = viewModel.currentMode.kownTint
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "folder.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint)
                        .frame(width: 28, height: 28)
                        .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    Text("Workspace")
                        .font(.caption2.weight(.black))
                        .tracking(0.5)
                        .foregroundStyle(.secondary)
                    Text(path)
                        .font(.system(.caption, design: .monospaced))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                #if os(macOS)
                Button {
                    let url = URL(fileURLWithPath: path)
                    Platform.revealInExplorer(url)
                } label: {
                    Image(systemName: "arrow.up.right.square")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                        .background(Color.primary.opacity(0.05), in: Circle())
                }
                .buttonStyle(.plain)
                .help("在 Finder 里打开")
                #endif
                Button {
                    viewModel.clearWorkspace()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .frame(
                            width: iPhoneDuoChromeMetrics.findControlButtonSide,
                            height: iPhoneDuoChromeMetrics.findControlButtonSide
                        )
                        .background(Color.primary.opacity(0.04), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .help("移除 workspace")
                .accessibilityLabel("移除 workspace")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(.regularMaterial)
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.10), Color.clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(tint.opacity(0.18), lineWidth: 1)
            }
            .padding(.horizontal, 14)
            #if os(iOS)
            .padding(.vertical, 6)
            #else
            .padding(.vertical, 8)
            #endif
            .background {
                Rectangle().fill(.thinMaterial)
            }
            .overlay(alignment: .bottom) {
                Rectangle().fill(Color.primary.opacity(0.07)).frame(height: 1)
            }
        }
    }

    private var modeTint: Color {
        viewModel.currentMode.kownTint
    }

    private var currentConversationTitle: String {
        let title = viewModel.selectedConversation?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty || title == "New Conversation" ? "新会话" : title
    }

    #if os(iOS)
    /// 紧凑壳顶栏。左右边距和模式栏、介绍卡相同，会话列表按钮的左边缘才能和下面的卡片对齐。
    /// 标题对齐内容列正中。外屏竖屏右侧有状态轨、横屏只有一侧有状态列时，标题仍和下面的卡片共用这一列的中线。
    private var compactSessionHeader: some View {
        let isViewingLive = viewModel.isRunning && viewModel.runningConvID == viewModel.selectedConversationID
        return ZStack {
            HStack(spacing: 0) {
                Button(action: onOpenConversations) {
                    Image(systemName: "sidebar.left")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.primary)
                        .frame(
                            width: iPhoneDuoChromeMetrics.minimumTouchTarget,
                            height: iPhoneDuoChromeMetrics.minimumTouchTarget
                        )
                        .background(.ultraThinMaterial, in: Circle())
                        .overlay {
                            Circle().strokeBorder(modeTint.opacity(0.14), lineWidth: 1)
                        }
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("会话列表")
                .help("会话列表")
                Spacer(minLength: 8)
                if duoWorkbench.isCollapsedToPill {
                    DuoWorkbenchRestorePill(
                        label: duoWorkbench.collapsedPillLabel,
                        symbol: duoWorkbench.collapsedPillSymbol,
                        tint: modeTint
                    ) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            duoWorkbench.restoreFromOuterPill(on: viewModel)
                        }
                    }
                }
            }
            // 标题对齐内容列中线。左右按钮宽度不同时，标题仍停在下面卡片的正中，不跟着会话列表按钮偏到一侧。
            VStack(spacing: 1) {
                HStack(spacing: 5) {
                    if isViewingLive {
                        Circle()
                            .fill(modeTint)
                            .frame(width: 6, height: 6)
                    }
                    Text(compactSessionTitle)
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }
                Text(viewModel.currentMode.localizedDisplayName) // pragma: allowlist secret
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(modeTint)
                    .lineLimit(1)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .frame(maxWidth: 164)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().strokeBorder(modeTint.opacity(isViewingLive ? 0.28 : 0.14), lineWidth: 1)
            }
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("kown.compactTitle")
            // 量标题自己的宽度，偏移后仍用这块宽度判断两侧有没有空位。
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.width
            } action: { width in
                if width > 1, abs(compactTitleWidth - width) > 0.5 {
                    compactTitleWidth = width
                    refreshCompactTitleOffset(headerFrame: compactHeaderFrame)
                }
            }
            .offset(x: compactTitleOffset)
        }
        // 左右内边距和模式栏、示例提问用同一个值，顶栏按钮不会比下面的卡片更靠里或更靠外。
        .padding(.horizontal, phoneContentInset)
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity)
        // 顶栏中线就是内容列中线。标题已经居中时偏移为 0；量的是顶栏外框，标题偏移不会反过来改这次测量。
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            compactHeaderFrame = frame
            refreshCompactTitleOffset(headerFrame: frame)
        }
    }

    /// 紧凑壳标题。还没改名的新会话继续显示 Kown，和原来的导航栏标题一致。
    private var compactSessionTitle: String {
        let title = viewModel.selectedConversation?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return title.isEmpty || title == "New Conversation" ? "Kown" : title
    }

    /// 分栏对话列顶栏。高度和侧栏「会话库」一致，标题和侧栏标题落在同一条水平线上。
    /// 右侧放置轻量化查找与 Duo 形态预览快捷按钮（≥44pt 热区），整列已避开右上角系统状态区与模式轨。
    private var splitSessionHeader: some View {
        let isViewingLive = viewModel.isRunning && viewModel.runningConvID == viewModel.selectedConversationID
        return HStack(spacing: 10) {
            if let onToggleSidebar {
                Button(action: onToggleSidebar) {
                    Image(systemName: sidebarVisible ? "sidebar.leading" : "sidebar.left")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(modeTint)
                        // 侧栏开关和旁边按钮一样，点击范围 44 点。
                        .frame(
                            width: iPhoneDuoChromeMetrics.minimumTouchTarget,
                            height: iPhoneDuoChromeMetrics.minimumTouchTarget
                        )
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(modeTint.opacity(0.18), lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(sidebarVisible ? "Hide Sidebar" : "Show Sidebar")
            }
            HStack(spacing: 6) {
                if isViewingLive {
                    Circle()
                        .fill(modeTint)
                        .frame(width: 7, height: 7)
                }
                Text(currentConversationTitle)
                    .font(.headline.weight(.black))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            HStack(spacing: 6) {
                Button {
                    withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                        viewModel.showFind.toggle()
                        if !viewModel.showFind { findQuery = "" }
                    }
                } label: {
                    Image(systemName: viewModel.showFind ? "xmark" : "magnifyingglass")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(viewModel.showFind ? modeTint : .primary)
                        .frame(
                            width: iPhoneDuoChromeMetrics.minimumTouchTarget,
                            height: iPhoneDuoChromeMetrics.minimumTouchTarget
                        )
                        .background(
                            viewModel.showFind ? modeTint.opacity(0.14) : Color.platformControlBackground.opacity(0.62),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(viewModel.showFind ? modeTint.opacity(0.28) : Color.primary.opacity(0.08), lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(viewModel.showFind ? "关闭会话内查找" : "会话内查找")
                .accessibilityIdentifier("kown.splitFindToggle")

                Button {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        if viewModel.showArtifactPanel {
                            duoWorkbench.closeWorkbench(on: viewModel)
                        } else if duoWorkbench.isCollapsedToPill {
                            duoWorkbench.restoreFromOuterPill(on: viewModel)
                        } else {
                            duoWorkbench.openCanvas(on: viewModel)
                        }
                    }
                } label: {
                    Image(systemName: viewModel.showArtifactPanel ? "rectangle.righthalf.inset.filled" : "rectangle.split.2x1")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(viewModel.showArtifactPanel ? modeTint : .primary)
                        .frame(
                            width: iPhoneDuoChromeMetrics.minimumTouchTarget,
                            height: iPhoneDuoChromeMetrics.minimumTouchTarget
                        )
                        .background(
                            viewModel.showArtifactPanel ? modeTint.opacity(0.14) : Color.platformControlBackground.opacity(0.62),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay {
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(viewModel.showArtifactPanel ? modeTint.opacity(0.28) : Color.primary.opacity(0.08), lineWidth: 1)
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(viewModel.showArtifactPanel ? "关闭双栏工作台" : "打开双栏工作台")
                .accessibilityIdentifier("kown.splitWorkbenchToggle")

                DuoPreviewSwitcherMenu(tint: modeTint, compactIconOnly: true)
            }
        }
        .padding(.horizontal, phoneContentInset)
        .frame(height: AdaptiveLayoutPolicy.splitHeaderHeight)
        .frame(maxWidth: .infinity)
        .background {
            ZStack {
                Rectangle().fill(.thinMaterial)
                LinearGradient(
                    colors: [modeTint.opacity(0.12), viewModel.currentMode.kownSecondaryTint.opacity(0.06), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
        .accessibilityIdentifier("kown.splitTitle")
    }

    private var mobileModeBar: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 更多和新建叠在右侧。模式条先裁进自己的宽度，再给这两个按钮留出空位。
            // Duo 上宽度测量可能晚一帧，留白不依赖测量，图标就不会先画到按钮下面。
            ModeTabsView(
                viewModel: viewModel,
                offeredWidth: resolvedModeTabSlotWidth
            )
            .frame(maxWidth: .infinity, alignment: .leading)
            // 横滑图标会画到格子外面。clipped 在 Duo 上挡不住，改用矩形遮罩把多出来的图标裁掉。
            .mask(Rectangle())
            .padding(.trailing, 104)
            .overlay(alignment: .trailing) {
                HStack(spacing: 8) {
                    // 不走导航栏：Duo 外屏和内屏都会把工具栏按钮甩到内容区。
                    sessionActionsMenu
                        .fixedSize()
                    // 新建也放进模式栏。导航栏右上角在 Duo 横屏和内屏竖屏都会压住时间和 Wi-Fi。
                    newConversationButton
                        .fixedSize()
                }
            }
            .frame(height: 44)
            .clipped()
            // 外屏横屏高度不够时收起模式说明，把首屏留给示例提问。
            // 分栏时侧栏已经写了当前模式，这里再留一行会把介绍卡压到会话卡片下面。
            if usesCompactPhoneChrome && !EmptyStateLayout.usesDenseShortWindow(availableHeight: emptyStateAvailableHeight) {
                HStack(spacing: 5) {
                    Text("当前")
                        .font(.caption2.weight(.black))
                        .foregroundStyle(modeTint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(modeTint.opacity(0.12), in: Capsule())
                    Text("\(viewModel.currentMode.localizedDisplayName) · \(viewModel.currentMode.kownModeDescription)") // pragma: allowlist secret
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.82)
                }
                .accessibilityElement(children: .combine)
                .accessibilityLabel("当前模式 \(viewModel.currentMode.localizedDisplayName)，\(viewModel.currentMode.kownModeDescription)") // pragma: allowlist secret
            }
        }
        // 紧凑壳继续留上下边距。分栏的留白放到标识外面，模式栏量到的高度才和搜索框一样是 44 点。
        .padding(.vertical, usesCompactPhoneChrome ? 5 : 0)
        // 分栏时模式按钮锁成和搜索框一样的 44 点。底色只包住这一行，顶边和底边才能跟搜索框对齐。
        .frame(height: usesCompactPhoneChrome ? nil : AdaptiveLayoutPolicy.splitControlHeight)
        // 底色和分割线先画在内容宽度上，再加左右边距。先拉满再上背景时，模式栏会比下面的介绍卡宽出一截。
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [
                        modeTint.opacity(0.08),
                        viewModel.currentMode.kownSecondaryTint.opacity(viewModel.currentMode == .debate ? 0.05 : 0.02),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
        // 把子控件收进这一块，端到端才能量到模式栏自己的左右边缘，而不是某一颗模式按钮。
        .accessibilityElement(children: .contain)
        // 标识放在左右边距里面。放到外层时，量到的是整列宽度，对不上介绍卡。
        .accessibilityIdentifier("kown.modeBar")
        // 分栏时再补回上下留白。整行仍是 60 点，介绍卡继续和会话卡片顶边齐平。
        .padding(.vertical, usesCompactPhoneChrome ? 0 : AdaptiveLayoutPolicy.splitControlVerticalPadding)
        .frame(height: usesCompactPhoneChrome ? nil : AdaptiveLayoutPolicy.splitControlRowHeight())
        // 左右内边距和示例提问、输入坞用同一个值，避免模式栏比下面的内容更靠里或更靠外。
        .padding(.horizontal, phoneContentInset)
        .frame(maxWidth: .infinity)
        // 端到端测试用量这块模式栏，确认它和侧栏搜索框顶边对齐，左右边缘也和介绍卡对齐。
        // 模式栏跟示例卡片、输入坞走同一列宽。整列已经在安全区里，这里再让一次会把更多和新建收得比下面的卡片更靠里。
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if abs(modeBarWidth - width) > 0.5 {
                modeBarWidth = width
            }
        }
    }

    /// 模式栏里的新建会话。放在这里是为了离开导航栏右上角的状态图标。
    private var newConversationButton: some View {
        Button {
            viewModel.newConversation(mode: viewModel.currentMode)
        } label: {
            Image(systemName: "square.and.pencil")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(
                    LinearGradient(
                        colors: [modeTint.opacity(0.98), viewModel.currentMode.kownSecondaryTint.opacity(0.78)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    in: Circle()
                )
                .overlay {
                    Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 1)
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("新建会话")
        .accessibilityIdentifier("kown.newConversation")
        .help("新建会话")
    }

    /// 对话列左右边距。模式栏、空会话页和输入坞共用。
    private var phoneContentInset: CGFloat {
        AdaptiveLayoutPolicy.phoneContentHorizontalInset(compactChrome: usesCompactPhoneChrome)
    }

    /// 竖屏紧凑窗口或分栏大屏把模式、更多和新建放到右侧轨上。切换会话时这条轨留在原位。
    private var usesTrailingModeRail: Bool {
        AdaptiveLayoutPolicy.usesTrailingModeRail(
            compactChrome: usesCompactPhoneChrome,
            windowSize: compactWindowSize,
            trailingReservedWidth: compactTrailingReserved
        )
    }

    /// 分栏对话列还要再让开多少，模式轨才不会盖住介绍卡和输入坞。
    private var splitModeRailTrailingPadding: CGFloat {
        guard !usesCompactPhoneChrome else { return 0 }
        return AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
            windowSize: compactWindowSize,
            currentTrailingReserved: splitContentTrailingGap
        )
    }

    /// 模式轨居中时用的右侧空位。紧凑壳用状态列宽度；分栏只用对话列右侧已经让开的宽度。
    private var modeRailCenteringWidth: CGFloat {
        if usesCompactPhoneChrome {
            return compactTrailingReserved + phoneContentInset
        }
        // 分栏只在右侧让开的空位里居中。再把卡片内边距算进去，轨会往左压住对话列边缘。
        return splitContentTrailingGap + splitModeRailTrailingPadding
    }

    /// 分栏模式改到右侧后，标题下面仍留一行和侧栏搜索框同高的说明。
    /// 搜索框和这一行落在同一条水平带上，下面的会话卡片也继续和介绍卡顶边对齐。
    private var splitModeStatusRow: some View {
        HStack(spacing: 6) {
            Text(viewModel.currentMode.localizedDisplayName) // pragma: allowlist secret
                .font(.caption.weight(.black))
                .foregroundStyle(modeTint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(modeTint.opacity(0.12), in: Capsule())
            Text(viewModel.currentMode.kownModeDescription)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
            Spacer(minLength: 8)
        }
        // 标识量的是左右内边距以内的说明行，右边缘才能和介绍卡对齐。
        .frame(maxWidth: .infinity, minHeight: AdaptiveLayoutPolicy.splitControlHeight, alignment: .leading)
        .frame(height: AdaptiveLayoutPolicy.splitControlHeight)
        // 收成容器再挂标识。合成一个元素时，辅助功能框会缩成文字大小，对不上搜索框和介绍卡。
        .accessibilityElement(children: .contain)
        .accessibilityLabel("当前模式 \(viewModel.currentMode.localizedDisplayName)，\(viewModel.currentMode.kownModeDescription)") // pragma: allowlist secret
        .accessibilityIdentifier("kown.splitModeStatus")
        .padding(.horizontal, phoneContentInset)
        .frame(height: AdaptiveLayoutPolicy.splitControlHeight)
        .background {
            ZStack {
                Rectangle().fill(.ultraThinMaterial)
                LinearGradient(
                    colors: [
                        modeTint.opacity(0.08),
                        viewModel.currentMode.kownSecondaryTint.opacity(viewModel.currentMode == .debate ? 0.05 : 0.02),
                        Color.clear
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
        // 上下留白和搜索框相同，整行仍是 60 点。
        .padding(.vertical, AdaptiveLayoutPolicy.splitControlVerticalPadding)
        .frame(height: AdaptiveLayoutPolicy.splitControlRowHeight())
    }

    /// 键盘顶边在窗口里的位置。键盘没有弹起时等于窗口高度。
    private var keyboardTopInWindow: CGFloat {
        guard !lastKeyboardFrame.isNull else { return compactWindowSize.height }
        // 键盘开着时旋转，通知里的键盘框还是上一个方向的。对话列底边已经跟着安全区收好，取更靠上的一个。
        guard composerColumnFrame.maxY > 0 else { return lastKeyboardFrame.minY }
        return min(lastKeyboardFrame.minY, composerColumnFrame.maxY)
    }

    /// 矮窗口弹出键盘时，先收起标题行和模式栏。
    private var collapsesChromeForKeyboard: Bool {
        AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
            compactChrome: usesCompactPhoneChrome,
            windowSize: compactWindowSize,
            keyboardMinY: keyboardTopInWindow
        )
    }

    /// 键盘上方放不下整条模式轨时，轨不跟着键盘收高度。
    private var modeRailIgnoresKeyboard: Bool {
        AdaptiveLayoutPolicy.modeRailIgnoresKeyboard(
            topInset: trailingModeRailTopInset,
            visibleHeight: keyboardTopInWindow
        )
    }

    /// 当前窗口里，模式轨顶边离窗口顶部的距离。
    private var trailingModeRailTopInset: CGFloat {
        AdaptiveLayoutPolicy.modeRailTopInset(
            compactChrome: usesCompactPhoneChrome,
            windowSize: compactWindowSize
        )
    }

    /// 窗口右侧的模式轨。时间和 Wi-Fi 留在轨的上方，按钮从状态图标下面开始。分栏切换会话时这条轨不跟着挪走。
    private var trailingModeRail: some View {
        VStack(spacing: 8) {
            ModeTabsView(viewModel: viewModel, axis: .vertical)
            Spacer(minLength: 8)
            // 更多和新建跟着模式一起离开主屏，标题下面就不用再留一排按钮。
            sessionActionsMenu
            newConversationButton
        }
        .padding(.top, trailingModeRailTopInset)
        .padding(.bottom, 16)
        .frame(width: AdaptiveLayoutPolicy.trailingModeRailWidth)
        .frame(maxHeight: .infinity, alignment: .top)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.modeRail")
    }

    /// 按顶栏在窗口里的位置，把标题留在内容列正中。左右空位不够时，标题停在两侧控件之间。
    private func refreshCompactTitleOffset(headerFrame: CGRect) {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        guard headerFrame.width > 1, headerFrame.midX.isFinite else { return }
        // 几何回调给的是屏幕坐标。窗口不在屏幕原点时，先换到窗口坐标再和内容列中线比。
        let headerInWindow = headerFrame.offsetBy(dx: -window.frame.minX, dy: -window.frame.minY)
        // 会话列表按钮在顶栏左侧。标题左缘要停在这颗按钮右边。
        let leadingLimit = headerInWindow.minX + phoneContentInset + 44
        // 右侧状态轨出现时，标题右缘停在轨的左边。轨在状态列里居中后，这条右缘跟着轨一起左移。
        // 卡片比对话列再收进一段内边距。Wi-Fi 落在卡片右缘到窗口右缘的正中，居中宽度要把这段内边距算进去。
        let railTrailingInset = AdaptiveLayoutPolicy.trailingModeRailTrailingInset(reservedWidth: modeRailCenteringWidth)
        let trailingLimit = usesTrailingModeRail
            ? window.bounds.maxX - railTrailingInset - AdaptiveLayoutPolicy.trailingModeRailWidth
            : headerInWindow.maxX - phoneContentInset
        // 目标中线是顶栏自己的中线，也就是下面卡片所在列的中线。
        let offset = AdaptiveLayoutPolicy.compactTitleColumnOffset(
            headerMidX: headerInWindow.midX,
            titleWidth: compactTitleWidth,
            leadingLimit: leadingLimit,
            trailingLimit: trailingLimit
        )
        if abs(compactTitleOffset - offset) > 0.5 {
            compactTitleOffset = offset
        }
    }

    /// 记下窗口尺寸和右侧让开的宽度。安全区报 0 时，用对话列实测边距判断紧凑壳状态轨够不够宽，也用来决定分栏还要不要补轨宽。
    private func refreshTrailingModeRail() {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        let size = window.bounds.size
        if compactWindowSize != size {
            compactWindowSize = size
        }
        let reserved = max(window.safeAreaInsets.right, columnMeasuredTrailing, columnSafeAreaTrailing)
        if abs(compactTrailingReserved - reserved) > 0.5 {
            compactTrailingReserved = reserved
        }
    }

    /// 模式按钮这一段的宽度。优先用这一行的实测宽度，扣掉更多和新建。
    private var resolvedModeTabSlotWidth: CGFloat {
        let measured = modeTabSlotWidth
        // 模式栏还没量到时，先用对话列宽度估算，首帧也不要把图标画到更多下面。
        let barWidth = modeBarWidth > 0 ? modeBarWidth : chatColumnWidth
        let estimated = ModeTabBarLayout.slotWidth(
            // 模式栏宽度含左右内边距，先扣掉再留给更多和新建。
            barWidth: max(0, barWidth - phoneContentInset * 2),
            trailingControlsWidth: 88,
            spacing: 16
        )
        // 实测槽位如果比估算还宽，说明上一轮把图标行量宽了，改回估算，避免继续叠住按钮。
        if measured > 0, estimated > 0 {
            return min(measured, estimated)
        }
        return measured > 0 ? measured : estimated
    }

    /// 横屏时按对话列实际安全区决定左右要再让开多少。竖屏状态栏在顶部，这里保持 0。
    /// 窗口安全区报 0 时，仍看对话列自己收到的安全区，避免和系统已经让开的边距叠两次。
    private func refreshLandscapeStatusClearance() {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        let size = window.bounds.size
        let leading = AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
            windowSize: size,
            measuredInset: max(columnSafeAreaLeading, columnMeasuredLeading),
            safeArea: window.safeAreaInsets.left,
            // 右侧已经留出状态列时，左侧不再额外让开，避免空边叠在系统边距外面。
            oppositeSafeArea: window.safeAreaInsets.right
        )
        let trailing = AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
            windowSize: size,
            measuredInset: max(columnSafeAreaTrailing, columnMeasuredTrailing),
            safeArea: window.safeAreaInsets.right,
            // 左侧已经留出状态列时，右侧不再额外让开。外屏横屏的状态列在左侧，右侧安全区是 0。
            oppositeSafeArea: window.safeAreaInsets.left
        )
        if abs(leadingStatusClearance - leading) > 0.5 {
            leadingStatusClearance = leading
        }
        if abs(trailingStatusClearance - trailing) > 0.5 {
            trailingStatusClearance = trailing
        }
        reportLandscapeTrailingMargin(window: window, size: size)
    }

    /// 对话列内容右边缘离窗口右边的距离。分栏横屏用它决定左侧要补多少。
    private func reportLandscapeTrailingMargin(window: UIWindow, size: CGSize) {
        guard let onLandscapeTrailingMargin else { return }
        // 竖屏状态栏在顶部，右侧不用额外让位，边距回到普通内边距。
        guard size.width > size.height, size.height > 0 else {
            onLandscapeTrailingMargin(phoneContentInset)
            return
        }
        let reserved = AdaptiveLayoutPolicy.landscapeReservedInset(
            measuredInset: max(columnSafeAreaTrailing, columnMeasuredTrailing),
            safeArea: window.safeAreaInsets.right
        )
        // 内容边距 = 已经让开的宽度 + 状态条补齐 + 对话列自己的 16 点内边距。
        let margin = reserved + trailingStatusClearance + phoneContentInset
        onLandscapeTrailingMargin(margin)
    }

    /// 单栏窗口记下右侧状态轨宽度。分栏对话列不贴窗口左边，不能按窗口边缘去量。
    /// 左右不再为了对称互相补齐。状态条占住的那一侧继续让开，另一侧保持普通边距。
    private func refreshLandscapeMarginBalance(contentFrame: CGRect) {
        guard usesCompactPhoneChrome else {
            if leadingMarginBalance != 0 { leadingMarginBalance = 0 }
            if trailingMarginBalance != 0 { trailingMarginBalance = 0 }
            // 分栏也记下对话列右缘离窗口的距离。补白会把右缘往左推，计算时减掉当前留白，空位才不会来回跳。
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            if let window = windows.first(where: \.isKeyWindow) ?? windows.first, contentFrame.width > 1 {
                let local = window.convert(contentFrame, from: nil) // pragma: allowlist secret
                // 外层已经加上模式轨留白时，内容右缘会跟着左移。先减掉当前留白，量到的才是补白前的空位，留白不会在 0 和轨宽之间来回跳。
                let gap = max(0, window.bounds.maxX - local.maxX - splitModeRailTrailingPadding) // pragma: allowlist secret
                if abs(splitContentTrailingGap - gap) > 0.5 {
                    splitContentTrailingGap = gap
                }
                if compactWindowSize != window.bounds.size {
                    compactWindowSize = window.bounds.size
                }
            }
            return
        }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        let size = window.bounds.size
        guard size.width > 0, size.height > 0, contentFrame.width > 1 else {
            if leadingMarginBalance != 0 { leadingMarginBalance = 0 }
            if trailingMarginBalance != 0 { trailingMarginBalance = 0 }
            return
        }
        let local = window.convert(contentFrame, from: nil) // pragma: allowlist secret
        // 测量含当前补齐。先减掉，再用补齐前的边距计算，避免每次回调都继续往上加。
        let leadingMargin = max(0, local.minX - window.bounds.minX) - leadingMarginBalance // pragma: allowlist secret
        let trailingMargin = max(0, window.bounds.maxX - local.maxX) - trailingMarginBalance // pragma: allowlist secret
        let balance = AdaptiveLayoutPolicy.landscapeMarginBalance(
            windowSize: size,
            leadingMargin: leadingMargin,
            trailingMargin: trailingMargin
        )
        if abs(leadingMarginBalance - balance.leading) > 0.5 {
            leadingMarginBalance = balance.leading
        }
        if abs(trailingMarginBalance - balance.trailing) > 0.5 {
            trailingMarginBalance = balance.trailing
        }
        // 右侧距离就是状态轨让开的宽度。左侧不再补成和它一样宽。
        let railWidth = max(trailingMargin, window.safeAreaInsets.right)
        if abs(compactTrailingReserved - railWidth) > 0.5 {
            compactTrailingReserved = railWidth
        }
        if compactWindowSize != size {
            compactWindowSize = size
        }
    }

    /// 把对话列外框换成离窗口左右边缘的距离。外框还没量到时保持 0，先按安全区让位。
    private func updateMeasuredColumnInsets(_ frame: CGRect) {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        guard frame.width > 1 else { return }
        let local = window.convert(frame, from: nil) // pragma: allowlist secret
        let leading = max(0, local.minX - window.bounds.minX) // pragma: allowlist secret
        let trailing = max(0, window.bounds.maxX - local.maxX) // pragma: allowlist secret
        var changed = false
        if abs(columnMeasuredLeading - leading) > 0.5 {
            columnMeasuredLeading = leading
            changed = true // pragma: allowlist secret
        }
        if abs(columnMeasuredTrailing - trailing) > 0.5 {
            columnMeasuredTrailing = trailing
            changed = true // pragma: allowlist secret
        }
        if changed {
            refreshLandscapeStatusClearance()
        }
    }

    /// 空会话滚动区的身份。尺寸还没测到、不是有限值，或大到 Int 装不下时，先用固定名字。
    private var emptyStateScrollID: String {
        guard let width = AdaptiveLayoutPolicy.layoutIdentityComponent(columnLayoutSize.width),
              let height = AdaptiveLayoutPolicy.layoutIdentityComponent(columnLayoutSize.height) else {
            return "empty-unmeasured"
        }
        return "empty-\(width)x\(height)"
    }

    /// 把屏幕坐标里的键盘框换到当前窗口。Duo 横屏时屏幕坐标和窗口坐标可能对不上。
    private func keyboardFrame(from notification: Notification) -> CGRect {
        guard let screenFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return .null
        }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else {
            return screenFrame
        }
        return window.convert(screenFrame, from: window.screen.coordinateSpace) // pragma: allowlist secret
    }

    /// 按键盘和对话列的重叠高度抬起输入坞。列还没量到时先不抬，等几何回调再算一次。
    private func refreshKeyboardBottomInset(keyboardFrame: CGRect) {
        let next = AdaptiveLayoutPolicy.keyboardBottomInset(
            containerMaxY: composerColumnFrame.maxY,
            appliedInset: keyboardBottomInset,
            keyboardMinY: keyboardFrame.minY,
            keyboardHeight: keyboardFrame.isNull ? 0 : keyboardFrame.height
        )
        if abs(next - keyboardBottomInset) > 0.5 {
            keyboardBottomInset = next
        }
    }

    private var mobileComposerDock: some View {
        VStack(spacing: 0) {
            // 矮窗口收紧模型条和输入栏，翻译模式的第二条示例提问才能整颗露出来。
            ActiveProviderBar(
                viewModel: viewModel,
                onOpenSettings: { showSettings = true }, // pragma: allowlist secret
                compactChrome: EmptyStateLayout.usesDenseShortWindow(availableHeight: emptyStateAvailableHeight)
            )
            InputBarView(
                viewModel: viewModel,
                showSystemPromptDrawer: $showSystemPromptDrawer,
                inputFocused: $inputFocused,
                onOpenSettings: { showSettings = true }, // pragma: allowlist secret
                compactChrome: EmptyStateLayout.usesDenseShortWindow(availableHeight: emptyStateAvailableHeight)
            )
        }
        // content 已在上方 VStack 中被 .clipped()，底部输入坞直接悬浮在统一 MainWorkspaceBackdrop 上，
        // 彻底消除分栏右侧模式轨交界处的矩形色块断层与双层横线，让悬浮圆角卡片阴影自然呈现。
        .overlay(alignment: .top) {
            LinearGradient(
                colors: [Color.clear, Color.primary.opacity(0.06), Color.clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(height: 0.5)
            .padding(.horizontal, phoneContentInset)
        }
        // 端到端用这个标识确认示例提问没有被输入坞盖住。
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.composerDock")
    }
    #endif
}

/// 编辑/重发请求 — 携带目标轮 id 与初始文本,Identifiable 以驱动 .sheet(item:)。
struct EditTurnRequest: Identifiable {
    let id: UUID
    let text: String
}

#if os(iOS)
/// iOS 导出分享用的载荷 — 包一个临时文件 URL,Identifiable 以驱动 .sheet(item:)。
private struct ShareSheetPayload: Identifiable {
    let id = UUID()
    let url: URL
}

/// UIActivityViewController 的 SwiftUI 封装(iOS 系统分享面板)。
private struct ShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
#endif

private struct MainWorkspaceBackdrop: View {
    let mode: ConversationMode

    var body: some View {
        ZStack {
            Color.platformWindowBackground
            RadialGradient(
                colors: [mode.kownTint.opacity(0.17), Color.clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 560
            )
            RadialGradient(
                colors: [mode.kownSecondaryTint.opacity(mode == .debate ? 0.16 : 0.10), Color.clear],
                center: .bottomTrailing,
                startRadius: 80,
                endRadius: 620
            )
            LinearGradient(
                colors: [Color.white.opacity(0.035), Color.clear],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }

}
