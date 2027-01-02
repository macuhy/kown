import SwiftUI

struct ConversationRowView: View {
    let conversation: Conversation
    let isSelected: Bool
    let isRenaming: Bool
    @Binding var renameDraft: String
    let onSelect: () -> Void
    let onStartRename: () -> Void
    let onCommitRename: () -> Void
    let onCancelRename: () -> Void
    let onDelete: () -> Void
    var onEditSystemPrompt: () -> Void = {}
    var onTogglePin: () -> Void = {}
    var onEditTags: () -> Void = {}
    /// 回收站态:菜单改为「恢复 / 永久删除」。
    var inTrash: Bool = false
    var onRestore: () -> Void = {}
    var onPurge: () -> Void = {}
    /// 「移动到文件夹」子菜单数据(空 = 不显示该项)。
    var folders: [ConversationFolder] = []
    var onMoveToFolder: (UUID?) -> Void = { _ in }
    /// 分支血缘:与本会话相关的会话(父 + 兄弟分支),用于「切换分支」子菜单。空 = 不显示。
    var branchRelatives: [(id: UUID, title: String, isParent: Bool)] = []
    var onSwitchTo: (UUID) -> Void = { _ in }
    /// 该会话是否正在后台或前台流式生成回复。
    var isStreaming: Bool = false
    /// 是否运行在 Duo 外屏抽屉弹窗中(提供更舒展的触控留白)。
    var isDrawerPresentation: Bool = false
    /// 是否运行在 951×669 书本展开态 463pt 宽侧栏中（展示 2 行摘要、轮次徽章与最多 4 个标签，消除大面积留白）。
    var isWideSidebar: Bool = false

    @State private var confirmPurge = false
    @FocusState private var renameFocused: Bool

    private var summaryLineLimit: Int {
        ConversationRowPresentationPolicy.summaryLineLimit(
            isDrawerPresentation: isDrawerPresentation,
            isWideSidebar: isWideSidebar
        )
    }

    private var maxVisibleTagCount: Int {
        ConversationRowPresentationPolicy.maxVisibleTags(isWideSidebar: isWideSidebar)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            // 左侧模式色彩标识竖条:一眼分辨会话所属模式,选中或流式生成时点亮。
            Capsule(style: .continuous)
                .fill(modeColor.opacity(isSelected || isStreaming ? 0.95 : (conversation.pinned ? 0.55 : 0.28)))
                .frame(width: isSelected || isStreaming ? 3.5 : 2.5)
                .padding(.vertical, 4)

            ZStack(alignment: .bottomTrailing) {
                KownModeMark(mode: conversation.mode, size: iconSize, selected: isSelected)
                if isStreaming {
                    SidebarStreamingDot(tint: modeColor)
                        .padding(2)
                        .background(Color.platformWindowBackground, in: Circle())
                        .offset(x: 3, y: 3)
                }
            }

            VStack(alignment: .leading, spacing: 5) {
                if isRenaming {
                    let baseField = TextField("会话标题", text: $renameDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.subheadline.weight(.semibold))
                        .focused($renameFocused)
                        .onSubmit { onCommitRename() }
                        .onAppear { renameFocused = true }
                    #if os(macOS)
                    baseField.onExitCommand { onCancelRename() }
                    #else
                    baseField
                    #endif
                } else {
                    HStack(spacing: 5) {
                        if conversation.pinned {
                            Image(systemName: "pin.fill")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(modeColor)
                                .rotationEffect(.degrees(45))
                        }
                        if conversation.parentConversationID != nil {
                            Image(systemName: "arrow.triangle.branch")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(modeColor)
                                .help("分支会话")
                        }
                        Text(displayTitle)
                            .font(.system(.subheadline, design: .rounded).weight(.bold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        if isStreaming {
                            SidebarStreamingPill(tint: modeColor)
                                .fixedSize()
                        }
                    }
                }

                if !conversation.lastPromptPreview.isEmpty {
                    Text(conversation.lastPromptPreview)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(summaryLineLimit)
                } else if !isRenaming {
                    Text(isStreaming ? "正在流式生成回答…" : "新会话")
                        .font(.caption)
                        .foregroundStyle(isStreaming ? modeColor : .secondary)
                }

                if !isRenaming {
                    metadataLine
                }
            }

            Spacer(minLength: 0)

            #if os(iOS)
            if !isRenaming {
                HStack(spacing: 0) {
                    rowActionsMenu
                    if !inTrash {
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(isSelected ? modeColor.opacity(0.95) : Color.secondary.opacity(0.45))
                            .accessibilityHidden(true)
                    }
                }
            }
            #endif
        }
        .padding(.leading, 8)
        .padding(.trailing, 10)
        .padding(.vertical, rowVerticalPadding)
        .frame(minHeight: minimumRowHeight)
        .kownEraseToAnyView()
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: rowCorner, style: .continuous)
                    .fill(
                        isSelected
                            ? modeColor.opacity(0.13)
                            : (isStreaming ? modeColor.opacity(0.08) : Color.platformControlBackground.opacity(0.28))
                    )
                RoundedRectangle(cornerRadius: rowCorner, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [modeColor.opacity(isSelected ? 0.12 : (isStreaming ? 0.08 : 0.026)), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: rowCorner, style: .continuous)
                .strokeBorder(
                    isSelected
                        ? modeColor.opacity(0.38)
                        : (isStreaming ? modeColor.opacity(0.32) : KownTheme.quietStroke),
                    lineWidth: isSelected || isStreaming ? 1.25 : 1
                )
        )
        .shadow(color: modeColor.opacity(isSelected ? 0.14 : (isStreaming ? 0.09 : 0.025)), radius: isSelected ? 14 : 7, x: 0, y: isSelected ? 7 : 4)
        .kownEraseToAnyView()
        // 整行可点 = 选中（重命名状态下不响应，避免点 TextField 退出 rename）
        .contentShape(RoundedRectangle(cornerRadius: rowCorner, style: .continuous))
        .onTapGesture {
            if !isRenaming && !inTrash { onSelect() }
        }
        .contextMenu { rowActionItems }
        .accessibilityLabel(
            ConversationRowAccessibility.summaryLabel(
                title: displayTitle,
                modeLabel: modeLabel,
                pinned: conversation.pinned,
                isStreaming: isStreaming,
                turnCount: conversation.turns.count,
                tags: conversation.tags,
                inTrash: inTrash
            )
        )
        .accessibilityValue(
            ConversationRowAccessibility.statusValue(
                isSelected: isSelected,
                isStreaming: isStreaming,
                inTrash: inTrash
            )
        )
        .kownEraseToAnyView()
        .accessibilityHint(inTrash ? "打开更多操作可恢复或永久删除" : "点按打开会话，更多操作里可置顶、重命名或移动")
        .confirmationDialog("永久删除「\(displayTitle)」?此操作不可恢复。", isPresented: $confirmPurge) {
            Button("永久删除", role: .destructive) { onPurge() }
            Button("取消", role: .cancel) { }
        }
        .kownEraseToAnyView()
    }

    private var rowActionsMenu: some View {
        Menu {
            rowActionItems
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(.secondary)
                .frame(width: 30, height: 30)
                .background(Color.primary.opacity(0.05), in: Circle())
                // 圆点仍画 30 点，点击范围放大到 44 点，不容易误点成打开会话。
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .accessibilityLabel("\(displayTitle) 的更多操作")
    }

    @ViewBuilder
    private var rowActionItems: some View {
        if inTrash {
            Button { onRestore() } label: {
                Label("恢复", systemImage: "arrow.uturn.backward")
            }
            Button(role: .destructive) { confirmPurge = true } label: {
                Label("永久删除", systemImage: "trash.slash")
            }
        } else {
            Button { onTogglePin() } label: {
                Label(conversation.pinned ? "取消置顶" : "置顶",
                      systemImage: conversation.pinned ? "pin.slash" : "pin")
            }
            Button { onEditTags() } label: {
                Label("编辑标签…", systemImage: "tag")
            }
            Button { onStartRename() } label: {
                Label("重命名", systemImage: "pencil")
            }
            Button { onEditSystemPrompt() } label: {
                Label("会话设置(提示 / 参数)…", systemImage: "slider.horizontal.3")
            }
            if !branchRelatives.isEmpty {
                Menu("切换分支") {
                    ForEach(branchRelatives, id: \.id) { rel in
                        Button {
                            onSwitchTo(rel.id)
                        } label: {
                            Label(rel.isParent ? "↑ \(rel.title)" : rel.title,
                                  systemImage: rel.isParent ? "arrow.up.left" : "arrow.triangle.branch")
                        }
                    }
                }
            }
            if !folders.isEmpty {
                Menu("移动到文件夹") {
                    ForEach(folders) { f in
                        Button {
                            onMoveToFolder(f.id)
                        } label: {
                            if conversation.folderID == f.id {
                                Label(f.name, systemImage: "checkmark")
                            } else {
                                Text(f.name)
                            }
                        }
                    }
                    Divider()
                    Button("移出(未分组)") { onMoveToFolder(nil) }
                }
            }
            Button(role: .destructive) { onDelete() } label: {
                Label("移到回收站", systemImage: "trash")
            }
        }
    }

    private var iconSize: CGFloat {
        #if os(iOS)
        return 34
        #else
        return 34
        #endif
    }

    private var rowCorner: CGFloat {
        #if os(iOS)
        return 16
        #else
        return 16
        #endif
    }

    private var rowVerticalPadding: CGFloat {
        #if os(iOS)
        return isDrawerPresentation ? 12 : 10
        #else
        return 10
        #endif
    }

    private var minimumRowHeight: CGFloat {
        #if os(iOS)
        return isDrawerPresentation ? 66 : 60
        #else
        return 52
        #endif
    }

    private var modeColor: Color {
        conversation.mode.kownTint
    }

    private var displayTitle: String {
        let title = conversation.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return title.isEmpty || title == "New Conversation" ? "新会话" : title
    }

    private var metadataLine: some View {
        ViewThatFits(in: .horizontal) {
            metadataRow(showTags: true)
            metadataRow(showTags: false)
            modePill
        }
    }

    private func metadataRow(showTags: Bool) -> some View {
        HStack(spacing: 6) {
            modePill
            if ConversationRowPresentationPolicy.showsTurnCountBadge(
                isWideSidebar: isWideSidebar,
                turnCount: conversation.turns.count
            ) {
                turnCountPill
            }
            datePill
            if showTags {
                tagPills
            }
        }
    }

    private var turnCountPill: some View {
        Text("\(conversation.turns.count) 轮")
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private var modePill: some View {
        Text(modeLabel)
            .font(.caption2.weight(.bold))
            .foregroundStyle(modeColor)
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(modeColor.opacity(0.11), in: Capsule())
    }

    private var datePill: some View {
        Text(formattedDate)
            .font(.caption2.weight(.medium))
            .foregroundStyle(.tertiary)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize(horizontal: true, vertical: false)
    }

    @ViewBuilder
    private var tagPills: some View {
        ForEach(conversation.tags.prefix(maxVisibleTagCount), id: \.self) { tag in
            Text(tag)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.12), in: Capsule())
        }
    }

    private var modeLabel: String {
        switch conversation.mode {
        case .council: return "议会"
        case .direct:  return "直接"
        case .compare: return "对比"
        case .debate:  return "辩论"
        case .structured: return "结构化"
        case .tournament: return "擂台"
        case .translate: return "翻译"
        }
    }

    private var formattedDate: String {
        // 会话列表日期改成中文月日，避免窄卡片上出现 Dec 19 这种英文缩写。
        ConversationChromeCopy.sidebarDate(conversation.updatedAt)
    }
}

/// 侧栏后台流式生成脉冲圆点(用于折叠文件夹角标与会话图标)。
struct SidebarStreamingDot: View {
    let tint: Color
    @State private var pulsing = false

    var body: some View {
        ZStack {
            Circle()
                .fill(tint.opacity(0.35))
                .frame(width: 10, height: 10)
                .scaleEffect(pulsing ? 1.45 : 0.75)
                .opacity(pulsing ? 0.15 : 0.75)
            Circle()
                .fill(tint)
                .frame(width: 6, height: 6)
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 0.95).repeatForever(autoreverses: true)) {
                pulsing = true
            }
        }
        .accessibilityHidden(true)
    }
}

/// 侧栏会话行内的动态「生成中」状态胶囊。
struct SidebarStreamingPill: View {
    let tint: Color

    var body: some View {
        HStack(spacing: 4) {
            SidebarStreamingDot(tint: tint)
            Text("生成中")
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(tint.opacity(0.13), in: Capsule())
        .overlay {
            Capsule()
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
        .accessibilityLabel("正在后台流式生成")
    }
}

/// 会话行在紧凑侧栏与 951×669 宽侧栏（463pt）下的展示策略（纯值逻辑，便于单元测试验证）。
enum ConversationRowPresentationPolicy {
    static func summaryLineLimit(isDrawerPresentation: Bool, isWideSidebar: Bool) -> Int {
        (isDrawerPresentation || isWideSidebar) ? 2 : 1
    }

    static func maxVisibleTags(isWideSidebar: Bool) -> Int {
        isWideSidebar ? 4 : 2
    }

    static func showsTurnCountBadge(isWideSidebar: Bool, turnCount: Int) -> Bool {
        isWideSidebar && turnCount > 0
    }
}

/// 会话卡片 VoiceOver 无障碍摘要构造器（纯函数，避免朗读碎裂）。
enum ConversationRowAccessibility {
    static func summaryLabel(
        title: String,
        modeLabel: String,
        pinned: Bool,
        isStreaming: Bool,
        turnCount: Int,
        tags: [String],
        inTrash: Bool
    ) -> String {
        var parts: [String] = []
        if inTrash { parts.append("回收站会话") }
        if pinned && !inTrash { parts.append("已置顶") }
        parts.append(title)
        parts.append("\(modeLabel)模式")
        if turnCount > 0 { parts.append("\(turnCount) 轮") }
        if !tags.isEmpty { parts.append("标签 " + tags.prefix(3).joined(separator: "、")) }
        if isStreaming && !inTrash { parts.append("正在生成回答") }
        return parts.joined(separator: "，")
    }

    static func statusValue(isSelected: Bool, isStreaming: Bool, inTrash: Bool) -> String {
        if inTrash { return "已删除" }
        if isSelected && isStreaming { return "当前会话，生成中" }
        if isSelected { return "当前会话" }
        if isStreaming { return "后台生成中" }
        return ""
    }
}
