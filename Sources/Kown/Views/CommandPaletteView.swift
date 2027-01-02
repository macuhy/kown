import SwiftUI

/// 命令面板模糊匹配排序引擎与键盘选区游标（纯值逻辑，双端共用、全单测覆盖）。
enum CommandPaletteRanker {
    enum Category: String, Equatable, Sendable {
        case quickAction
        case mode
        case provider
        case conversation

        var badgeLabel: String {
            switch self {
            case .quickAction:  return "快捷"
            case .mode:         return "模式"
            case .provider:     return "模型"
            case .conversation: return "会话"
            }
        }
    }

    /// 计算候选项相对当前查询词的加权相关度得分（0 = 不匹配）。
    /// 支持多词 AND、精确/前缀/子串命中、中英文别名与严格受控子序列模糊匹配，并为置顶会话与快捷命令提供合理权重。
    static func score(
        query: String,
        primary: String,
        secondary: String = "",
        aliases: [String] = [],
        category: Category,
        isPinned: Bool = false
    ) -> Int {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            return defaultEmptyScore(category: category, isPinned: isPinned)
        }
        let tokens = trimmed.split(whereSeparator: \.isWhitespace).map { String($0).lowercased() }
        guard !tokens.isEmpty else {
            return defaultEmptyScore(category: category, isPinned: isPinned)
        }

        let lowerPrimary = primary.lowercased()
        let lowerSecondary = secondary.lowercased()
        let lowerAliases = aliases.map { $0.lowercased() }

        var total = 0
        for token in tokens {
            let tokenScore: Int
            if lowerPrimary == token {
                tokenScore = 120
            } else if lowerPrimary.hasPrefix(token) {
                tokenScore = 96
            } else if lowerPrimary.contains(token) {
                tokenScore = 76
            } else if lowerAliases.contains(where: { $0 == token }) {
                tokenScore = 72
            } else if lowerAliases.contains(where: { $0.hasPrefix(token) }) {
                tokenScore = 60
            } else if lowerAliases.contains(where: { $0.contains(token) }) {
                tokenScore = 48
            } else if lowerSecondary.contains(token) {
                tokenScore = 36
            } else if isSubsequence(query: token, in: lowerPrimary)
                || lowerAliases.contains(where: { isSubsequence(query: token, in: $0) }) {
                tokenScore = 20
            } else {
                return 0
            }
            total += tokenScore
        }

        let lowerFull = trimmed.lowercased()
        if lowerPrimary == lowerFull {
            total += 40
        } else if lowerPrimary.hasPrefix(lowerFull) {
            total += 18
        }
        if isPinned {
            total += 12
        }
        return total
    }

    private static func defaultEmptyScore(category: Category, isPinned: Bool) -> Int {
        switch category {
        case .quickAction:  return 40
        case .conversation: return isPinned ? 36 : 30
        case .mode:         return 20
        case .provider:     return 10
        }
    }

    static func isSubsequence(query: String, in candidate: String) -> Bool {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let c = candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard q.count >= 2, q.count <= c.count else { return false }
        guard (q.count * 100) / max(1, c.count) >= 40 else { return false }
        var qi = q.startIndex
        for ch in c {
            if ch == q[qi] {
                qi = q.index(after: qi)
                if qi == q.endIndex { return true }
            }
        }
        return false
    }

    static func clampedSelectionIndex(_ current: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(max(current, 0), count - 1)
    }

    static func nextSelectionIndex(current: Int, delta: Int, count: Int) -> Int {
        guard count > 0 else { return 0 }
        let safeCurrent = clampedSelectionIndex(current, count: count)
        return ((safeCurrent + delta) % count + count) % count
    }
}

/// ⌘K 命令面板:一个输入框统一过滤「快捷动作 / 跳会话 / 切模式 / 切 provider」。
/// 会话跳转复用 `ConversationSearchIndex`(标题 + 正文全文);支持多维模糊权重排序与硬件键盘 `↑/↓/Tab/Enter/Esc` 流畅操作。
struct CommandPaletteView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @State private var searchIndex = ConversationSearchIndex()
    @State private var searchIndexRevision: Int = 0
    @FocusState private var fieldFocused: Bool

    /// 一条可执行动作。
    private struct Action: Identifiable {
        let id: String
        let icon: String
        let tint: Color
        let category: CommandPaletteRanker.Category
        let title: String
        let subtitle: String
        let score: Int
        let run: () -> Void
    }

    var body: some View {
        VStack(spacing: 0) {
            field
            Divider()
            results
                #if os(iOS)
                .reclaimsStatusColumn()
                #endif
            Divider()
            footerHintBar
        }
        #if os(macOS)
        // 桌面窗口保留命令面板的最小尺寸,方便键盘操作和结果阅读。
        .frame(minWidth: 480, idealWidth: 560, minHeight: 380, idealHeight: 450)
        .onExitCommand { dismiss() }
        #else
        // iPhone Duo 外屏窄于 460pt,去掉桌面最小宽度,让 sheet 吃满可用宽度。
        // 仍保留合理最小高度,结果列表继续可滚动。
        .frame(maxWidth: .infinity, minHeight: 380)
        #endif
        .kownEraseToAnyView()
        .onAppear {
            // 索引重建挪到后台(见 ConversationSearchIndex.rebuild),不卡命令面板的弹出动画。
            Task {
                await searchIndex.rebuild(viewModel.conversations)
                searchIndexRevision &+= 1
            }
            fieldFocused = true
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .onChange(of: filteredActions.count) { _, newCount in
            let clamped = CommandPaletteRanker.clampedSelectionIndex(selectedIndex, count: newCount)
            if clamped != selectedIndex {
                selectedIndex = clamped
            }
        }
        .kownEraseToAnyView()
    }

    // MARK: - 输入框

    private var field: some View {
        HStack(spacing: 10) {
            Image(systemName: "command")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(.secondary)
                .accessibilityHidden(true)
            TextField("搜索动作、会话、模式或模型…", text: $query)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($fieldFocused)
                .accessibilityLabel("命令面板搜索框")
                .accessibilityHint("输入关键词过滤快捷动作、会话或模型，按回车执行")
                .kownEraseToAnyView()
                #if os(iOS)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .submitLabel(.go)
                #endif
                .onSubmit { runSelected() }
                .kownEraseToAnyView()
                .onKeyPress(.downArrow) { move(1); return .handled }
                .onKeyPress(.upArrow) { move(-1); return .handled }
                .onKeyPress(.tab) { move(1); return .handled }
                .onKeyPress(.escape) {
                    if !query.isEmpty {
                        query = ""
                    } else {
                        dismiss()
                    }
                    return .handled
                }
                .kownEraseToAnyView()

            if !query.isEmpty {
                Button {
                    query = ""
                    fieldFocused = true
                } label: {
                    Image(systemName: "delete.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(
                            width: iPhoneDuoChromeMetrics.findControlButtonSide,
                            height: iPhoneDuoChromeMetrics.findControlButtonSide
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空命令搜索词")
            }

            Button {
                dismiss()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(
                        width: iPhoneDuoChromeMetrics.findControlButtonSide,
                        height: iPhoneDuoChromeMetrics.findControlButtonSide
                    )
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭命令面板")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
    }

    // MARK: - 结果列表

    private var results: some View {
        let items = filteredActions
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 3) {
                    if items.isEmpty {
                        emptyResultsState
                    }
                    ForEach(Array(items.enumerated()), id: \.element.id) { idx, action in
                        row(action, isSelected: idx == selectedIndex)
                            .id(idx)
                            .contentShape(Rectangle())
                            .onTapGesture { execute(action) }
                    }
                }
                .padding(8)
            }
            .onChange(of: selectedIndex) { _, new in
                withAnimation(.easeOut(duration: 0.12)) { proxy.scrollTo(new, anchor: .center) }
            }
        }
    }

    private var emptyResultsState: some View {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(spacing: 10) {
            Text("没有匹配「\(trimmed)」的命令或会话")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Button {
                    query = ""
                    fieldFocused = true
                } label: {
                    Label("清空关键词", systemImage: "arrow.counterclockwise")
                        .font(.caption.weight(.bold))
                        #if os(iOS)
                        .frame(minHeight: 36)
                        #endif
                }
                .buttonStyle(.bordered)

                if !trimmed.isEmpty {
                    Button {
                        viewModel.newConversation(mode: viewModel.currentMode)
                        viewModel.prompt = trimmed
                        viewModel.focusInputRequest &+= 1
                        dismiss()
                    } label: {
                        Label("用此关键词新建会话", systemImage: "square.and.pencil")
                            .font(.caption.weight(.bold))
                            #if os(iOS)
                            .frame(minHeight: 36)
                            #endif
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 28)
    }

    private var footerHintBar: some View {
        let count = filteredActions.count
        return HStack(spacing: 10) {
            Text("↑↓ 选择 · ↵ 执行 · Esc \(query.isEmpty ? "关闭" : "清空")")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text("\(count) 项")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .background(.ultraThinMaterial)
    }

    private func row(_ action: Action, isSelected: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: action.icon)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(action.tint)
                .frame(width: 30, height: 30)
                .background(action.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 1) {
                Text(action.title)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if !action.subtitle.isEmpty {
                    Text(action.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 6)
            Text(action.category.badgeLabel)
                .font(.caption2.weight(.bold))
                .foregroundStyle(action.tint)
                .padding(.horizontal, 7)
                .padding(.vertical, 2)
                .background(action.tint.opacity(0.10), in: Capsule())
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        #if os(iOS)
        .frame(minHeight: 44)
        #endif
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(isSelected ? Color.accentColor.opacity(0.16) : Color.clear)
        )
        .overlay {
            if isSelected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.accentColor.opacity(0.28), lineWidth: 1)
            }
        }
        .kownEraseToAnyView()
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(action.category.badgeLabel)，\(action.title)")
        .accessibilityValue(action.subtitle)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    // MARK: - 动作组装

    private var filteredActions: [Action] {
        _ = searchIndexRevision
        let all = quickActions + conversationActions + modeActions + providerActions
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return all }
        return all.enumerated()
            .sorted { lhs, rhs in
                if lhs.element.score != rhs.element.score { return lhs.element.score > rhs.element.score }
                return lhs.offset < rhs.offset
            }
            .map(\.element)
    }

    private var quickActions: [Action] {
        let currentConv = viewModel.selectedConversation
        let isPinned = currentConv?.pinned ?? false
        var candidates: [(id: String, icon: String, tint: Color, title: String, subtitle: String, aliases: [String], run: () -> Void)] = [
            (
                id: "quick.newConversation",
                icon: "square.and.pencil",
                tint: .teal,
                title: "新建会话",
                subtitle: "以当前模式（\(modeLabel(viewModel.currentMode))）开启新对话",
                aliases: ["new", "create", "chat", "新建", "新对话", "开始"],
                run: { viewModel.newConversation(mode: viewModel.currentMode) }
            ),
            (
                id: "quick.findInConversation",
                icon: viewModel.showFind ? "xmark.circle" : "magnifyingglass",
                tint: .indigo,
                title: viewModel.showFind ? "关闭会话内查找" : "会话内查找",
                subtitle: "在当前会话的问题与回答中搜索关键词",
                aliases: ["find", "search", "查找", "搜索", "定位"],
                run: { viewModel.showFind.toggle() }
            ),
            (
                id: "quick.openCanvas",
                icon: "rectangle.righthalf.inset.filled",
                tint: .purple,
                title: viewModel.showArtifactPanel ? "关闭 Artifacts 画布" : "打开 Artifacts 画布",
                subtitle: "在侧栏/双栏工作台实时预览代码与页面",
                aliases: ["artifact", "canvas", "画布", "工作台", "预览"],
                run: {
                    if viewModel.showArtifactPanel {
                        DuoWorkbenchCoordinator.shared.closeWorkbench(on: viewModel)
                    } else {
                        DuoWorkbenchCoordinator.shared.openCanvas(on: viewModel)
                    }
                }
            ),
            (
                id: "quick.openPDF",
                icon: "doc.richtext",
                tint: .orange,
                title: "PDF 对照工作台",
                subtitle: "打开 PDF 文档与对话并排对照阅读",
                aliases: ["pdf", "doc", "文档", "对照"],
                run: { DuoWorkbenchCoordinator.shared.openPDFWorkbench(on: viewModel) }
            ),
            (
                id: "quick.workspaceHub",
                icon: "square.grid.2x2.fill",
                tint: .blue,
                title: "AI 工作台中心",
                subtitle: "待办审批、会议交付、评测与自动化入口",
                aliases: ["workspace", "hub", "工作台", "待办", "中心"],
                run: { viewModel.openWorkspaceHubRequest &+= 1 }
            )
        ]

        if let convID = currentConv?.id {
            candidates.append((
                id: "quick.togglePin",
                icon: isPinned ? "pin.slash" : "pin.fill",
                tint: .pink,
                title: isPinned ? "取消置顶当前会话" : "置顶当前会话",
                subtitle: currentConv?.title.isEmpty == false ? (currentConv?.title ?? "") : "当前会话",
                aliases: ["pin", "star", "置顶", "星标", "固定"],
                run: { viewModel.togglePinned(convID) }
            ))
        }

        return candidates.compactMap { item in
            let s = CommandPaletteRanker.score(
                query: query,
                primary: item.title,
                secondary: item.subtitle,
                aliases: item.aliases,
                category: .quickAction
            )
            guard s > 0 else { return nil }
            return Action(
                id: item.id,
                icon: item.icon,
                tint: item.tint,
                category: .quickAction,
                title: item.title,
                subtitle: item.subtitle,
                score: s,
                run: item.run
            )
        }
    }

    private var modeActions: [Action] {
        ConversationMode.allCases.compactMap { mode in
            let name = modeLabel(mode)
            let title = "切换到 \(name)"
            let s = CommandPaletteRanker.score(
                query: query,
                primary: title,
                secondary: mode.kownModeDescription,
                aliases: [name, mode.rawValue, mode.localizedDisplayName, "切换模式", "mode"],
                category: .mode
            )
            guard s > 0 else { return nil }
            return Action(
                id: "mode.\(mode.rawValue)",
                icon: mode.symbol,
                tint: .teal,
                category: .mode,
                title: title,
                subtitle: "对话模式 · \(mode.kownModeDescription)",
                score: s
            ) {
                _ = viewModel.switchMode(to: mode)
            }
        }
    }

    /// 仅 Direct / Compare 模式有「选模型」语义;Council / Debate 用全部 enabled,不在此列。
    private var providerActions: [Action] {
        let mode = viewModel.currentMode
        guard mode == .direct || mode == .compare else { return [] }
        let active = Set(viewModel.activeModelChoicesForCurrent.map(\.providerID))
        return viewModel.providers.filter { $0.enabled }.compactMap { p in
            let on = active.contains(p.id)
            let verb = mode == .direct ? "选用模型" : (on ? "取消对比" : "加入对比")
            let title = "\(verb) · \(p.displayName)"
            let s = CommandPaletteRanker.score(
                query: query,
                primary: title,
                secondary: p.model,
                aliases: [p.displayName, p.model, p.vendor ?? "", "provider", "模型"],
                category: .provider
            )
            guard s > 0 else { return nil }
            return Action(
                id: "provider.\(p.id.uuidString)",
                icon: on ? "checkmark.circle.fill" : "cpu",
                tint: .blue,
                category: .provider,
                title: title,
                subtitle: p.model,
                score: s
            ) {
                if mode == .direct { viewModel.setDirectProvider(p.id) }
                else { viewModel.toggleCompareProvider(p.id) }
            }
        }
    }

    private var conversationActions: [Action] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let active = viewModel.activeConversations
        if q.isEmpty {
            let ordered = active.enumerated()
                .sorted { lhs, rhs in
                    if lhs.element.pinned != rhs.element.pinned { return lhs.element.pinned }
                    return lhs.offset < rhs.offset
                }
                .map(\.element)
            return Array(ordered.prefix(8)).map { conv in
                let title = conv.title.isEmpty ? "未命名会话" : conv.title
                let prefix = conv.pinned ? "置顶 · " : ""
                return Action(
                    id: "conv.\(conv.id.uuidString)",
                    icon: conv.pinned ? "pin.fill" : conv.mode.symbol,
                    tint: .orange,
                    category: .conversation,
                    title: title,
                    subtitle: "\(prefix)\(modeLabel(conv.mode)) · \(conv.turns.count) 轮",
                    score: CommandPaletteRanker.score(query: "", primary: title, category: .conversation, isPinned: conv.pinned)
                ) {
                    viewModel.selectConversation(conv.id)
                }
            }
        }

        // 全文命中(内存倒排 + SQLite FTS5 万级历史)优先;再并上标题/标签模糊命中,去重封顶 10 条。
        let byID = Dictionary(uniqueKeysWithValues: active.map { ($0.id, $0) })
        let hits = Array(searchIndex.search(q).prefix(10))
        var seen = Set<UUID>()
        var actions: [Action] = []

        for hit in hits {
            seen.insert(hit.id)
            if let conv = byID[hit.id] {
                let matched = matchingTurn(in: conv, query: q)
                let turnID = hit.turnID ?? matched?.turnID
                let title = conv.title.isEmpty ? "未命名会话" : conv.title
                let subtitle = matched?.snippet ?? (hit.snippet.isEmpty ? "\(modeLabel(conv.mode)) · \(conv.turns.count) 轮" : hit.snippet)
                let baseScore = CommandPaletteRanker.score(
                    query: q,
                    primary: title,
                    secondary: subtitle,
                    aliases: conv.tags,
                    category: .conversation,
                    isPinned: conv.pinned
                )
                actions.append(Action(
                    id: "conv.\(conv.id.uuidString)",
                    icon: conv.pinned ? "pin.fill" : conv.mode.symbol,
                    tint: .orange,
                    category: .conversation,
                    title: title,
                    subtitle: subtitle,
                    score: max(baseScore, conv.pinned ? 62 : 52)
                ) {
                    if let turnID {
                        viewModel.selectConversationAndTurn(conv.id, turnID)
                    } else {
                        viewModel.selectConversation(conv.id)
                    }
                })
            } else {
                // 尚未加载进内存的磁盘历史命中：点击时经 ConversationStore.loadOne 按需拉回并定位。
                let title = (hit.conversationTitle?.isEmpty == false) ? hit.conversationTitle! : "历史会话"
                let subtitle = hit.snippet.isEmpty ? "磁盘历史会话" : hit.snippet
                actions.append(Action(
                    id: "disk.\(hit.id.uuidString)",
                    icon: "clock.arrow.circlepath",
                    tint: .orange,
                    category: .conversation,
                    title: title,
                    subtitle: subtitle,
                    score: 48
                ) {
                    _ = viewModel.openConversationByID(hit.id, scrollToTurnID: hit.turnID)
                })
            }
        }

        for conv in active where actions.count < 10 && !seen.contains(conv.id) {
            let title = conv.title.isEmpty ? "未命名会话" : conv.title
            let s = CommandPaletteRanker.score(
                query: q,
                primary: title,
                secondary: conv.lastPromptPreview,
                aliases: conv.tags,
                category: .conversation,
                isPinned: conv.pinned
            )
            guard s > 0 else { continue }
            seen.insert(conv.id)
            actions.append(Action(
                id: "conv.\(conv.id.uuidString)",
                icon: conv.pinned ? "pin.fill" : conv.mode.symbol,
                tint: .orange,
                category: .conversation,
                title: title,
                subtitle: "\(modeLabel(conv.mode)) · \(conv.turns.count) 轮",
                score: s
            ) {
                viewModel.selectConversation(conv.id)
            })
        }

        return actions
    }

    /// 在会话里找首条包含 query 的轮,返回 (turnID, 命中片段)。扫 prompt / 各回答 / chair / summary / 辩论各轮。
    private func matchingTurn(in conv: Conversation, query: String) -> (turnID: UUID, snippet: String)? {
        for turn in conv.turns {
            var texts: [String] = [turn.prompt]
            texts.append(contentsOf: turn.responses.values)
            if let c = turn.chairSummary { texts.append(c) }
            if let s = turn.summaryText { texts.append(s) }
            if let rounds = turn.debateRounds {
                for r in rounds { texts.append(contentsOf: r.responses.values) }
            }
            for t in texts {
                if let range = t.range(of: query, options: .caseInsensitive) {
                    return (turn.id, Self.snippet(t, around: range))
                }
            }
        }
        return nil
    }

    /// 截取命中词周围一小段上下文用于展示。
    private static func snippet(_ text: String, around range: Range<String.Index>, pad: Int = 24) -> String {
        let lower = text.index(range.lowerBound, offsetBy: -pad, limitedBy: text.startIndex) ?? text.startIndex
        let upper = text.index(range.upperBound, offsetBy: pad, limitedBy: text.endIndex) ?? text.endIndex
        var s = String(text[lower..<upper]).replacingOccurrences(of: "\n", with: " ")
        if lower > text.startIndex { s = "…" + s }
        if upper < text.endIndex { s = s + "…" }
        return s
    }

    private func modeLabel(_ mode: ConversationMode) -> String {
        switch mode {
        case .direct:  return "直接问答"
        case .compare: return "模型对比"
        case .council: return "模型议会"
        case .debate:  return "模型辩论"
        case .structured: return "结构化输出"
        case .tournament: return "模型擂台"
        case .translate: return "翻译 / 改写"
        }
    }

    // MARK: - 键盘

    private func move(_ delta: Int) {
        let count = filteredActions.count
        guard count > 0 else { return }
        selectedIndex = CommandPaletteRanker.nextSelectionIndex(current: selectedIndex, delta: delta, count: count)
    }

    private func runSelected() {
        let items = filteredActions
        guard items.indices.contains(selectedIndex) else { return }
        execute(items[selectedIndex])
    }

    private func execute(_ action: Action) {
        action.run()
        dismiss()
    }
}
