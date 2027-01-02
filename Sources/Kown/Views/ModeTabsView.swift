import SwiftUI

/// 七模式导航栏在窄宽分页窗口下的纯计算辅助（供视图与单元测试共用）。
enum DuoModeTabPagination {
    struct IndicatorState: Equatable, Sendable {
        let canGoBack: Bool
        let canGoForward: Bool
        let pageIndex: Int
        let pageCount: Int
    }

    /// 保证当前激活模式始终落在可见图标窗口内；若已在窗口内则保持原起点避免抖动。
    static func adjustedStartIndex(
        currentStart: Int,
        activeIndex: Int,
        capacity: Int,
        totalCount: Int
    ) -> Int {
        guard totalCount > 0, capacity > 0 else { return 0 }
        if capacity >= totalCount { return 0 }
        let maxStart = max(0, totalCount - capacity)
        let clampedStart = min(max(currentStart, 0), maxStart)
        let clampedActive = min(max(activeIndex, 0), totalCount - 1)
        if clampedActive < clampedStart {
            return clampedActive
        }
        if clampedActive >= clampedStart + capacity {
            return min(maxStart, clampedActive - capacity + 1)
        }
        return clampedStart
    }

    /// 计算分页左右可翻页状态与指示器页码。
    static func indicatorState(
        startIndex: Int,
        capacity: Int,
        totalCount: Int
    ) -> IndicatorState {
        guard totalCount > 0, capacity > 0, capacity < totalCount else {
            return IndicatorState(canGoBack: false, canGoForward: false, pageIndex: 0, pageCount: 1)
        }
        let maxStart = max(0, totalCount - capacity)
        let clamped = min(max(startIndex, 0), maxStart)
        let pageCount = max(1, Int(ceil(Double(totalCount) / Double(capacity))))
        let pageIndex: Int
        if clamped == 0 {
            pageIndex = 0
        } else if clamped >= maxStart {
            pageIndex = pageCount - 1
        } else {
            pageIndex = min(pageCount - 1, Int(round(Double(clamped) / Double(maxStart) * Double(pageCount - 1))))
        }
        return IndicatorState(
            canGoBack: clamped > 0,
            canGoForward: clamped < maxStart,
            pageIndex: pageIndex,
            pageCount: pageCount
        )
    }

    /// 单按钮翻页的下一个起点：按「页」（`capacity` 个图标）步进；已在末页时循环回到 0（Council）。
    /// 修复旧版逐格步进在末页退一格后 `canGoForward` 立刻又变回 `true`、永远回不到首页的死循环。
    static func nextPageStart(currentStart: Int, capacity: Int, totalCount: Int) -> Int {
        guard totalCount > 0, capacity > 0, capacity < totalCount else { return 0 }
        let maxStart = max(0, totalCount - capacity)
        let clamped = min(max(currentStart, 0), maxStart)
        if clamped >= maxStart { return 0 }
        return min(clamped + capacity, maxStart)
    }

    /// 向前翻一页的起点（拖动手势右滑）：按页回退，到首页停住。
    static func previousPageStart(currentStart: Int, capacity: Int, totalCount: Int) -> Int {
        guard totalCount > 0, capacity > 0, capacity < totalCount else { return 0 }
        let maxStart = max(0, totalCount - capacity)
        let clamped = min(max(currentStart, 0), maxStart)
        return max(0, clamped - capacity)
    }

    /// 单按钮翻页控件是否处于「回到首页」状态（已在末页，再点循环回 Council）。
    static func pagingButtonWrapsToStart(startIndex: Int, capacity: Int, totalCount: Int) -> Bool {
        guard totalCount > 0, capacity > 0, capacity < totalCount else { return false }
        return min(max(startIndex, 0), totalCount - capacity) >= totalCount - capacity
    }

    /// 窄列可见容量 ≤ 3 时，翻页按钮附带「展开全部模式」菜单（长按 / 次要操作），一步直达任意模式。
    static func offersAllModesMenu(capacity: Int, totalCount: Int) -> Bool {
        capacity > 0 && capacity < totalCount && capacity <= 3
    }

    /// 局部坐标下的拖动翻页方向判定：只看水平位移是否主导（不再依赖视口坐标的起点 x）。
    static func localDragPageDelta(translation: CGSize) -> Int {
        dragPageDelta(startX: .greatestFiniteMagnitude, translation: translation, leadingEdgeExclusion: 0)
    }

    /// 判定模式栏拖拽手势的翻页方向（`+1` 下一页、`-1` 上一页、`0` 忽略）。
    /// - 避开左侧 20pt 系统边缘返回热区，防止与 iOS 边缘右滑返回冲突；
    /// - 要求水平位移主导（`abs(dx) > max(24, abs(dy) * 1.6)`），防止纵向滚动页面时误翻页。
    static func dragPageDelta(
        startX: CGFloat,
        translation: CGSize,
        leadingEdgeExclusion: CGFloat = 20
    ) -> Int {
        guard startX.isFinite, translation.width.isFinite, translation.height.isFinite else { return 0 }
        guard startX >= leadingEdgeExclusion else { return 0 }
        let dx = translation.width
        let dy = translation.height
        guard abs(dx) > max(24, abs(dy) * 1.6) else { return 0 }
        return dx < 0 ? 1 : -1
    }
}

/// 模式切换标签的 VoiceOver 无障碍语义与切换确认文案构造器（纯函数，便于单元测试覆盖）。
enum DuoModeTabAccessibility {
    static func label(for mode: ConversationMode) -> String {
        mode.localizedDisplayName
    }

    static func value(isActive: Bool) -> String {
        isActive ? "当前模式" : "未选中"
    }

    static func hint(for mode: ConversationMode, isActive: Bool, hasActiveTurns: Bool) -> String {
        if isActive {
            return "当前正在使用\(mode.localizedDisplayName)模式，\(mode.kownModeDescription)"
        }
        if hasActiveTurns {
            return "切换到\(mode.localizedDisplayName)模式将新建会话，\(mode.kownModeDescription)"
        }
        return "切换到\(mode.localizedDisplayName)模式，\(mode.kownModeDescription)"
    }

    static func switchConfirmationMessage(for target: ConversationMode?) -> String {
        guard let target else {
            return "当前会话已有问答记录，切换模式会新建一个会话。"
        }
        return "当前会话已有问答记录，切到 \(target.localizedDisplayName) 模式会新建一个会话（\(target.kownModeDescription)）。"
    }
}

struct ModeTabsView: View {
    @Bindable var viewModel: AppViewModel
    /// 父视图量到的模式条可用宽度。大于 0 时以它为准，避免只量到图标内容宽度后一直不显示文字。
    var offeredWidth: CGFloat = 0
    /// 右侧状态轨里改成竖排。横排模式栏继续用默认方向。
    var axis: Axis = .horizontal
    @State private var pendingMode: ConversationMode?
    @State private var confirmSwitch = false
    /// 模式条自己量到的宽度。父视图还没给出宽度时作为后备。
    @State private var availableWidth: CGFloat = 0
    /// 窄格子里图标从第几个模式开始显示。横滑裁切在 Duo 上不可靠，改成只画出放得下的那几个。
    @State private var iconStartIndex = 0
    @Namespace private var activeTabNamespace
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    /// 用来决定文字、图标或横滑的宽度。
    private var layoutWidth: CGFloat {
        offeredWidth > 0 ? offeredWidth : availableWidth
    }

    private var showsLabels: Bool {
        axis == .horizontal && ModeTabBarLayout.showsLabels(
            availableWidth: layoutWidth,
            dynamicTypeSize: dynamicTypeSize
        )
    }

    private var activeModeIndex: Int {
        ConversationMode.allCases.firstIndex(of: viewModel.activeConversationMode) ?? 0
    }

    var body: some View {
        let activeMode = viewModel.activeConversationMode
        let tint = activeMode.kownTint
        // 按实测宽度选排版。按内容自适应会把带文字的标签压窄，Duo 内屏侧栏打开时文字只剩半截。
        Group {
            if axis == .vertical {
                // 右侧状态轨够高时七个模式全部竖排，不用再分页。
                verticalTabs
            } else if showsLabels {
                tabs(showLabels: true) // pragma: allowlist secret
            } else {
                // 窄格子只画出放得下的图标。左右拖动切换窗口，后面的模式不会画到更多和新建下面。
                iconWindow
            }
        }
        // 胶囊内边距算进父视图给的宽度。先加内边距再钉宽度，模式条才不会比格子更宽、盖住更多和新建。
        .padding(axis == .vertical ? 6 : 4)
        // 竖排跟状态轨同宽。横排在父视图已经量出剩余宽度时，模式条就用这个宽度。
        .frame(width: axis == .vertical ? AdaptiveLayoutPolicy.trailingModeRailWidth : (offeredWidth > 0 ? offeredWidth : nil), alignment: axis == .vertical ? .center : .leading)
        .frame(minWidth: 0, maxWidth: axis == .vertical ? AdaptiveLayoutPolicy.trailingModeRailWidth : (offeredWidth > 0 ? offeredWidth : .infinity), alignment: axis == .vertical ? .center : .leading)
        // 图标行比格子宽时裁掉，横滑仍能看到后面的模式。
        // Duo 上 clipped 不一定裁掉横滑内容，矩形遮罩按当前格子裁切。
        .mask(Rectangle())
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if width.isFinite, abs(availableWidth - width) >= 0.5 {
                availableWidth = width
            }
        }
        .kownEraseToAnyView()
        .background {
            ZStack {
                // 竖排用圆角矩形，横排继续用胶囊，两端才不会把第一个和最后一个模式裁成半圆。
                railBackground(tint: tint)
            }
        }
        .overlay {
            railBorder(tint: tint)
        }
        .shadow(color: tint.opacity(colorScheme == .dark ? 0.16 : 0.10), radius: 18, x: 0, y: 9)
        .animation(.spring(response: 0.28, dampingFraction: 0.84), value: activeMode)
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: showsLabels)
        .animation(.spring(response: 0.28, dampingFraction: 0.86), value: iconStartIndex)
        .kownEraseToAnyView()
        .onAppear {
            syncIconWindowToActiveMode()
        }
        .onChange(of: activeMode) { _, _ in
            syncIconWindowToActiveMode()
        }
        .onChange(of: duoContext.posture) { _, _ in
            syncIconWindowToActiveMode()
        }
        .confirmationDialog(
            "切换模式将开始一个新会话",
            isPresented: $confirmSwitch
        ) {
            Button("继续") {
                if let m = pendingMode { viewModel.newConversation(mode: m) }
                pendingMode = nil
            }
            Button("取消", role: .cancel) { pendingMode = nil }
        } message: {
            Text(DuoModeTabAccessibility.switchConfirmationMessage(for: pendingMode))
        }
        .kownEraseToAnyView()
    }

    private func tabs(showLabels: Bool) -> some View {
        HStack(spacing: 4) {
            ForEach(ConversationMode.allCases, id: \.self) { mode in
                tab(for: mode, showLabel: showLabels)
            }
        }
    }

    /// 右侧状态轨里的模式。只显示图标，名称留给辅助功能。
    private var verticalTabs: some View {
        VStack(spacing: 4) {
            ForEach(ConversationMode.allCases, id: \.self) { mode in
                tab(for: mode, showLabel: false)
            }
        }
    }

    /// 横排模式条的底。竖排改成圆角矩形，避免胶囊两端把按钮挤窄。
    @ViewBuilder
    private func railBackground(tint: Color) -> some View {
        let gradient = LinearGradient(
            colors: [tint.opacity(0.12), viewModel.activeConversationMode.kownSecondaryTint.opacity(0.05), Color.clear],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
        if axis == .vertical {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(.regularMaterial)
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(gradient)
        } else {
            Capsule()
                .fill(.regularMaterial)
            Capsule()
                .fill(gradient)
        }
    }

    /// 模式条描边。竖排和横排用同一套颜色，形状跟底一致。
    @ViewBuilder
    private func railBorder(tint: Color) -> some View {
        if axis == .vertical {
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        } else {
            Capsule().strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
    }

    /// 当前格子能放下的图标个数。放不下全部时给翻页箭头留位置。
    private var iconCapacity: Int {
        ModeTabBarLayout.visibleIconCount(availableWidth: layoutWidth)
    }

    /// 窄格子里当前露出的模式。放得下全部时从第一个开始，不再分页。
    private var visibleIconModes: [ConversationMode] {
        let all = Array(ConversationMode.allCases)
        if iconCapacity >= all.count { return all }
        let start = min(max(iconStartIndex, 0), max(0, all.count - iconCapacity))
        return Array(all[start..<min(all.count, start + iconCapacity)])
    }

    /// 图标窗口。放不下时用拖动或翻页引导切换下一组，底部带微缩页点指示，名称留给辅助功能。
    private var iconWindow: some View {
        let modes = visibleIconModes
        let total = ConversationMode.allCases.count
        let canPage = iconCapacity < total
        let indicator = DuoModeTabPagination.indicatorState(
            startIndex: iconStartIndex,
            capacity: iconCapacity,
            totalCount: total
        )
        let tint = viewModel.activeConversationMode.kownTint
        let wrapsToStart = DuoModeTabPagination.pagingButtonWrapsToStart(
            startIndex: iconStartIndex,
            capacity: iconCapacity,
            totalCount: total
        )
        return HStack(spacing: 4) {
            ForEach(modes, id: \.self) { mode in
                tab(for: mode, showLabel: false)
            }
            if canPage {
                pagingControl(indicator: indicator, wrapsToStart: wrapsToStart, tint: tint)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .gesture(
            // 局部坐标 + 水平主导判定：纵向滚动对话时不误翻页，也不受视口原点偏移影响。
            DragGesture(minimumDistance: 16, coordinateSpace: .local).onEnded { value in
                guard canPage else { return }
                let delta = DuoModeTabPagination.localDragPageDelta(translation: value.translation)
                if delta > 0 {
                    pageIcons(forward: true) // pragma: allowlist secret
                } else if delta < 0 {
                    pageIcons(forward: false)
                }
            }
        )
        .onChange(of: iconCapacity) { _, _ in
            // 旋转或侧栏开合后格子变宽或变窄，自动确保当前模式仍在可见窗口内。
            syncIconWindowToActiveMode()
        }
    }

    /// 单按钮翻页控件：点一下按页前进，末页再点循环回 Council；容量 ≤ 3 时长按展开全部模式菜单。
    @ViewBuilder
    private func pagingControl(
        indicator: DuoModeTabPagination.IndicatorState,
        wrapsToStart: Bool,
        tint: Color
    ) -> some View {
        let total = ConversationMode.allCases.count
        if DuoModeTabPagination.offersAllModesMenu(capacity: iconCapacity, totalCount: total) {
            Menu {
                Section("全部 \(total) 种模式") {
                    ForEach(ConversationMode.allCases, id: \.self) { mode in
                        Button {
                            handleTap(mode)
                        } label: {
                            if viewModel.activeConversationMode == mode {
                                Label(mode.localizedDisplayName, systemImage: "checkmark")
                            } else {
                                Label(mode.localizedDisplayName, systemImage: mode.symbol)
                            }
                        }
                    }
                }
            } label: {
                pagingLabel(indicator: indicator, wrapsToStart: wrapsToStart, tint: tint)
            } primaryAction: {
                pageIcons(forward: true) // pragma: allowlist secret
            }
            .menuIndicatorHiddenIfAvailable()
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(wrapsToStart ? "回到首页模式" : "更多模式")
            .accessibilityHint("长按展开全部模式")
            .accessibilityValue("第 \(indicator.pageIndex + 1) 页，共 \(indicator.pageCount) 页")
        } else {
            Button {
                pageIcons(forward: true) // pragma: allowlist secret
            } label: {
                pagingLabel(indicator: indicator, wrapsToStart: wrapsToStart, tint: tint)
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(wrapsToStart ? "回到首页模式" : "更多模式")
            .accessibilityValue("第 \(indicator.pageIndex + 1) 页，共 \(indicator.pageCount) 页")
        }
    }

    private func pagingLabel(
        indicator: DuoModeTabPagination.IndicatorState,
        wrapsToStart: Bool,
        tint: Color
    ) -> some View {
                    VStack(spacing: 3) {
                        Image(systemName: wrapsToStart ? "chevron.left.2" : "chevron.right")
                            .font(.system(size: 11, weight: .black))
                            .foregroundStyle(tint)
                        if indicator.pageCount > 1 {
                            HStack(spacing: 2.5) {
                                ForEach(0..<indicator.pageCount, id: \.self) { idx in
                                    Capsule()
                                        .fill(idx == indicator.pageIndex ? tint : Color.secondary.opacity(0.32))
                                        .frame(width: idx == indicator.pageIndex ? 7 : 3.5, height: 3)
                                }
                            }
                        }
                    }
                    // 翻页按钮保持 44×44pt 触控热区，与模式图标步进公式（48pt 步进 + 44pt 翻页热区）严格一致。
                    .frame(width: ModeTabBarLayout.pagingButtonWidth, height: 44)
                    .background(tint.opacity(0.09), in: Capsule())
                    .overlay {
                        Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 0.8)
                    }
                    .contentShape(Capsule())
    }

    /// 图标窗口按页翻动：前进到末页后再点循环回首页（Council）；后退到首页停住。
    private func pageIcons(forward: Bool) {
        let total = ConversationMode.allCases.count
        let next = forward
            ? DuoModeTabPagination.nextPageStart(currentStart: iconStartIndex, capacity: iconCapacity, totalCount: total)
            : DuoModeTabPagination.previousPageStart(currentStart: iconStartIndex, capacity: iconCapacity, totalCount: total)
        guard next != iconStartIndex else { return }
        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
            iconStartIndex = next
        }
    }

    /// 让当前激活模式始终保留在窄宽图标分页窗口内，防止侧栏开合或外部切模式后高亮消失。
    private func syncIconWindowToActiveMode() {
        let next = DuoModeTabPagination.adjustedStartIndex(
            currentStart: iconStartIndex,
            activeIndex: activeModeIndex,
            capacity: iconCapacity,
            totalCount: ConversationMode.allCases.count
        )
        if next != iconStartIndex {
            iconStartIndex = next
        }
    }

    private func tab(for mode: ConversationMode, showLabel: Bool) -> some View {
        let isActive = viewModel.activeConversationMode == mode
        let tint = mode.kownTint
        return Button {
            handleTap(mode)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: mode.symbol)
                    .font(.system(size: tabIconSize, weight: .bold))
                    .symbolEffect(.bounce, value: isActive)
                if showLabel {
                    Text(mode.localizedDisplayName)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
                        .transition(.opacity.combined(with: .scale(scale: 0.92)))
                }
            }
            .font(tabFont)
            .foregroundStyle(isActive ? Color.white : Color.secondary)
            .padding(.horizontal, tabHorizontalPadding(showLabel: showLabel))
            .padding(.vertical, tabVerticalPadding)
            #if os(iOS)
            // 标签保持完整宽度，放不下时由外层改成图标，避免文字被压成半截。
            .fixedSize(horizontal: showLabel, vertical: false)
            // 模式切换是 Duo 上的高频操作，点击高度提到接近 44 点。
            // 模式按钮点击范围 44 点，右侧模式轨里每个按钮同样大小。
            .frame(minWidth: 44, minHeight: 44)
            #endif
            .background {
                if isActive {
                    Capsule()
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.98), mode.kownSecondaryTint.opacity(0.82)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    LinearGradient(
                                        colors: [Color.white.opacity(0.36), Color.white.opacity(0.10)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    ),
                                    lineWidth: 1
                                )
                        }
                        .shadow(color: tint.opacity(colorScheme == .dark ? 0.34 : 0.22), radius: 10, x: 0, y: 5)
                        .matchedGeometryEffect(id: "kown.modeTab.activePill", in: activeTabNamespace)
                } else {
                    Capsule().fill(Color.clear)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help("\(mode.localizedDisplayName) · \(mode.kownModeDescription)")
        .accessibilityLabel(DuoModeTabAccessibility.label(for: mode))
        .accessibilityValue(DuoModeTabAccessibility.value(isActive: isActive))
        .accessibilityHint(
            DuoModeTabAccessibility.hint(
                for: mode,
                isActive: isActive,
                hasActiveTurns: viewModel.activeConversationHasTurns
            )
        )
        .kownEraseToAnyView()
    }

    private var tabFont: Font {
        #if os(iOS)
        .caption2.weight(.black)
        #else
        .caption.weight(.bold)
        #endif
    }

    private var tabIconSize: CGFloat {
        #if os(iOS)
        12
        #else
        12
        #endif
    }

    private func tabHorizontalPadding(showLabel: Bool) -> CGFloat {
        #if os(iOS)
        showLabel ? 8 : 10
        #else
        showLabel ? 11 : 10
        #endif
    }

    private var tabVerticalPadding: CGFloat {
        #if os(iOS)
        8
        #else
        6
        #endif
    }

    private func handleTap(_ mode: ConversationMode) {
        guard viewModel.activeConversationMode != mode else { return }
        if viewModel.selectedConversationID != nil, viewModel.activeConversationHasTurns {
            pendingMode = mode
            confirmSwitch = true // pragma: allowlist secret
        } else {
            _ = viewModel.switchMode(to: mode)
        }
    }

}

private extension View {
    /// 翻页菜单隐藏系统下拉箭头，保持与普通翻页按钮一致的外观。
    @ViewBuilder
    func menuIndicatorHiddenIfAvailable() -> some View {
        #if os(macOS)
        self.menuStyle(.borderlessButton).menuIndicator(.hidden)
        #else
        self.menuIndicator(.hidden)
        #endif
    }
}
