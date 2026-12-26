import SwiftUI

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

    /// 用来决定文字、图标或横滑的宽度。
    private var layoutWidth: CGFloat {
        offeredWidth > 0 ? offeredWidth : availableWidth
    }

    var body: some View {
        let tint = viewModel.currentMode.kownTint
        // 按实测宽度选排版。按内容自适应会把带文字的标签压窄，Duo 内屏侧栏打开时文字只剩半截。
        Group {
            if axis == .vertical {
                // 右侧状态轨够高时七个模式全部竖排，不用再分页。
                verticalTabs
            } else if ModeTabBarLayout.showsLabels(availableWidth: layoutWidth) {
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
            availableWidth = width
        }
        .background {
            ZStack {
                // 竖排用圆角矩形，横排继续用胶囊，两端才不会把第一个和最后一个模式裁成半圆。
                railBackground(tint: tint)
            }
        }
        .overlay {
            railBorder(tint: tint)
        }
        .shadow(color: tint.opacity(0.10), radius: 18, x: 0, y: 9)
        .animation(.spring(response: 0.26, dampingFraction: 0.82), value: viewModel.currentMode)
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
            Text("当前会话已有问答记录，切到 \(pendingMode?.localizedDisplayName ?? "") 模式会新建一个会话。")
        }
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
            colors: [tint.opacity(0.12), viewModel.currentMode.kownSecondaryTint.opacity(0.05), Color.clear],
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

    /// 图标窗口。放不下时用拖动换下一组，名称仍留给辅助功能。
    private var iconWindow: some View {
        let modes = visibleIconModes
        let canPage = iconCapacity < ConversationMode.allCases.count
        return HStack(spacing: 4) {
            ForEach(modes, id: \.self) { mode in
                tab(for: mode, showLabel: false)
            }
            if canPage {
                // 还有模式没露出来时给出方向提示，拖动或点一下都能换页。
                Button {
                    pageIcons(forward: iconStartIndex + iconCapacity < ConversationMode.allCases.count)
                } label: {
                    Image(systemName: iconStartIndex + iconCapacity < ConversationMode.allCases.count ? "chevron.right" : "chevron.left")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.secondary)
                        // 翻页箭头保持可点宽度，避免被旁边的模式按钮挤成一条缝。
                        .frame(width: 28, height: 40)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .accessibilityLabel(iconStartIndex + iconCapacity < ConversationMode.allCases.count ? "更多模式" : "前面的模式")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .gesture(
            DragGesture(minimumDistance: 16).onEnded { value in
                guard canPage else { return }
                if value.translation.width < -20 {
                    pageIcons(forward: true) // pragma: allowlist secret
                } else if value.translation.width > 20 {
                    pageIcons(forward: false)
                }
            }
        )
        .onChange(of: iconCapacity) { _, _ in
            // 旋转后格子变宽或变窄，窗口不能停在已经越界的起点。
            let maxStart = max(0, ConversationMode.allCases.count - iconCapacity)
            if iconStartIndex > maxStart {
                iconStartIndex = maxStart
            }
        }
    }

    /// 图标窗口向前或向后翻一页。到头就停住。
    private func pageIcons(forward: Bool) {
        let maxStart = max(0, ConversationMode.allCases.count - iconCapacity)
        if forward {
            iconStartIndex = min(iconStartIndex + 1, maxStart)
        } else {
            iconStartIndex = max(iconStartIndex - 1, 0)
        }
    }

    private func tab(for mode: ConversationMode, showLabel: Bool) -> some View {
        let isActive = viewModel.currentMode == mode
        let tint = mode.kownTint
        return Button {
            handleTap(mode)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: mode.symbol)
                    .font(.system(size: tabIconSize, weight: .bold))
                if showLabel {
                    Text(mode.localizedDisplayName)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)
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
                                colors: [tint.opacity(0.98), mode.kownSecondaryTint.opacity(0.78)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                } else {
                    Capsule().fill(Color.clear)
                }
            }
            .overlay {
                Capsule()
                    .strokeBorder(isActive ? Color.white.opacity(0.24) : Color.clear, lineWidth: 1)
            }
            .shadow(color: isActive ? tint.opacity(0.18) : Color.clear, radius: 10, x: 0, y: 5)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .help(mode.localizedDisplayName)
        .accessibilityLabel(mode.localizedDisplayName)
        .accessibilityValue(isActive ? "当前模式" : "未选中")
        .accessibilityHint(isActive ? "已选择" : "切换到此模式")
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
        guard viewModel.currentMode != mode else { return }
        if let id = viewModel.selectedConversationID,
           let conv = viewModel.conversations.first(where: { $0.id == id }),
           !conv.turns.isEmpty {
            pendingMode = mode
            confirmSwitch = true // pragma: allowlist secret
        } else {
            _ = viewModel.switchMode(to: mode)
        }
    }

}
