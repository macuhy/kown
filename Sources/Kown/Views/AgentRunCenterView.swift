import SwiftUI

/// Standalone MVP screen for monitoring and controlling agent runs.
struct AgentRunCenterView: View {
    let store: AgentRunStore
    let executor: AgentRunExecutor
    let embeddedInSettings: Bool
    var onPause: (@MainActor (AgentRun) -> Void)?
    var onCancel: (@MainActor (AgentRun) -> Void)?
    var onRerun: (@MainActor (AgentRun) -> Void)?
    var onForkFromStep: (@MainActor (AgentRun, AgentRun.Step) -> Void)?
    var onApprove: (@MainActor (AgentRun) -> Void)?
    var onReject: (@MainActor (AgentRun) -> Void)?

    @State private var selectedRunID: UUID?
    @State private var statusFilter: AgentRun.Status?
    @State private var kindFilter: AgentRun.Kind?
    @State private var searchText = ""
    @State private var forkDraft: ForkStepDraft?
    #if os(iOS)
    /// 设置页里当前推进去看的运行记录。
    @State private var pushedRunID: UUID?
    #endif

    init(
        store: AgentRunStore = .shared,
        executor: AgentRunExecutor = .shared,
        embeddedInSettings: Bool = false,
        onPause: (@MainActor (AgentRun) -> Void)? = nil,
        onCancel: (@MainActor (AgentRun) -> Void)? = nil,
        onRerun: (@MainActor (AgentRun) -> Void)? = nil,
        onForkFromStep: (@MainActor (AgentRun, AgentRun.Step) -> Void)? = nil,
        onApprove: (@MainActor (AgentRun) -> Void)? = nil,
        onReject: (@MainActor (AgentRun) -> Void)? = nil
    ) {
        self.store = store
        self.executor = executor
        self.embeddedInSettings = embeddedInSettings
        self.onPause = onPause
        self.onCancel = onCancel
        self.onRerun = onRerun
        self.onForkFromStep = onForkFromStep
        self.onApprove = onApprove
        self.onReject = onReject
    }

    private let tint = Color(red: 0.10, green: 0.45, blue: 0.72)

    private var filteredRuns: [AgentRun] {
        store.filteredRuns(status: statusFilter, kind: kindFilter, query: searchText)
    }

    private var selectedRun: AgentRun? {
        if let selectedRunID, let run = store.run(id: selectedRunID) { return run }
        return filteredRuns.first
    }

    var body: some View {
        let contentStage = eraseView(platformBody)
            #if os(macOS)
            .frame(minWidth: embeddedInSettings ? 0 : 880, minHeight: embeddedInSettings ? 0 : 560)
            #endif
            .onAppear {
                if selectedRunID == nil {
                    selectedRunID = filteredRuns.first?.id
                }
            }
            .onChange(of: filteredRuns.map(\.id)) { _, ids in
                guard let selectedRunID, ids.contains(selectedRunID) else {
                    self.selectedRunID = ids.first
                    return
                }
            }

        eraseView(contentStage)
            .sheet(item: $forkDraft) { draft in
                ForkStepPromptSheet(
                    draft: draft,
                    tint: tint,
                    onConfirm: { updatedPrompt in
                        forkDraft = nil
                        if let fork = executor.forkFromStep(
                            runID: draft.run.id,
                            stepID: draft.step.id,
                            updatedPrompt: updatedPrompt
                        ) {
                            showRun(fork.id)
                        }
                    },
                    onCancel: { forkDraft = nil }
                )
            }
    }

    @ViewBuilder
    private var platformBody: some View {
        #if os(iOS)
        // iOS 设置页自己已经有导航栈。里面再放分栏导航，系统会整页不画，只剩一片空白。
        if embeddedInSettings {
            embeddedBody
        } else {
            splitBody
        }
        #else
        splitBody
        #endif
    }

    #if os(iOS)
    /// 设置页里的单列布局。概览、筛选和记录一起滚动，外屏横屏也能看到记录；点一条推进到详情。
    private var embeddedBody: some View {
        ScrollView {
            VStack(spacing: 0) {
                eraseView(overviewBar)
                eraseView(searchField)
                eraseView(filterBar)
                eraseView(kindFilterBar)
                eraseView(attentionStrip)
                Divider()
                if store.runs.isEmpty {
                    emptyState
                        .frame(maxWidth: .infinity)
                        .accessibilityElement(children: .contain)
                        .accessibilityIdentifier("kown.agentRuns.empty")
                } else if filteredRuns.isEmpty {
                    Text(emptyListText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 28)
                } else {
                    LazyVStack(spacing: 0) {
                        ForEach(filteredRuns) { run in
                            Button {
                                showRun(run.id)
                            } label: {
                                HStack(spacing: 8) {
                                    AgentRunRow(run: run, tint: color(for: run.status))
                                    Image(systemName: "chevron.right")
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 4)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            Divider().padding(.leading, 58)
                        }
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.hidden)
        .navigationDestination(item: $pushedRunID) { id in
            // 每次都从仓库取最新记录，运行状态变化时详情跟着更新。
            if let run = store.run(id: id) {
                detailView(for: run, showsToolbarActions: false)
            } else {
                emptyState
            }
        }
    }
    #endif

    /// 选中一条运行记录。设置页里同时推进到详情。
    private func showRun(_ id: UUID) {
        selectedRunID = id
        #if os(iOS)
        if embeddedInSettings { pushedRunID = id }
        #endif
    }

    private func detailView(for run: AgentRun, showsToolbarActions: Bool = true) -> some View { // pragma: allowlist secret
        AgentRunDetailView(
            run: run,
            tint: tint,
            isLiveTask: executor.activeRunIDs.contains(run.id),
            isPausedBarrier: executor.pausedRunIDs.contains(run.id),
            isPendingApprovalGate: executor.pendingApprovalRunIDs.contains(run.id),
            showsToolbarActions: showsToolbarActions,
            onPause: { handlePause(run) },
            onCancel: { handleCancel(run) },
            onRerun: { handleRerun(run) },
            onForkFromStep: { step in handleForkFromStep(run, step: step) },
            onApprove: { handleApprove(run) },
            onReject: { handleReject(run) }
        )
    }

    private var splitBody: some View {
        NavigationSplitView {
            runList
                .navigationTitle("Agent 运行中心")
        } detail: {
            if let selectedRun {
                detailView(for: selectedRun)
            } else {
                emptyState
            }
        }
    }

    private var runList: some View {
        VStack(spacing: 0) {
            eraseView(overviewBar)
            eraseView(searchField)
            eraseView(filterBar)
            eraseView(kindFilterBar)
            eraseView(attentionStrip)
            Divider()
            List(selection: $selectedRunID) {
                if filteredRuns.isEmpty {
                    Text(emptyListText)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .padding(.vertical, 18)
                } else {
                    ForEach(filteredRuns) { run in
                        AgentRunRow(run: run, tint: color(for: run.status))
                            .tag(run.id)
                    }
                }
            }
            .listStyle(.sidebar)
        }
    }

    private var overviewBar: some View {
        HStack(spacing: 8) {
            overviewChip("活跃", value: activeCount, icon: "arrow.triangle.2.circlepath", color: .blue)
            overviewChip("待批", value: approvalCount, icon: "hand.raised.fill", color: .orange)
            overviewChip("失败", value: recentFailureCount, icon: "exclamationmark.triangle.fill", color: .red)
            overviewChip("Token", valueText: compactTokenCount, icon: "number", color: tint)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .padding(.bottom, 6)
    }

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField("搜索运行、步骤、模型或错误", text: $searchText)
                .textFieldStyle(.plain)
                .accessibilityIdentifier("kown.agentRuns.search")
            if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.tertiary)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.callout)
        .padding(.horizontal, 11)
        .padding(.vertical, 8)
        .background(Color.platformControlBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }

    @ViewBuilder
    private var attentionStrip: some View {
        let cards = store.attentionNotifications()
        if !cards.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(cards) { card in
                        AgentRunAttentionCard(
                            card: card,
                            onSelect: { showRun(card.runID) },
                            onApprove: {
                                if let run = store.run(id: card.runID) { handleApprove(run) }
                            },
                            onReject: {
                                if let run = store.run(id: card.runID) { handleReject(run) }
                            }
                        )
                    }
                }
                .padding(.horizontal, 12)
                .padding(.bottom, 10)
            }
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterChip(title: "全部", status: nil,
                           count: store.filteredRuns(kind: kindFilter, query: searchText).count)
                ForEach(AgentRun.Status.allCases, id: \.self) { status in
                    let count = store.filteredRuns(status: status, kind: kindFilter, query: searchText).count
                    if count > 0 {
                        filterChip(title: status.displayName, status: status, count: count)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 10)
        }
    }

    private var kindFilterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                kindFilterChip(title: "全部类型", kind: nil,
                               count: store.filteredRuns(status: statusFilter, query: searchText).count)
                ForEach(AgentRun.Kind.allCases, id: \.self) { kind in
                    let count = store.filteredRuns(status: statusFilter, kind: kind, query: searchText).count
                    if count > 0 {
                        kindFilterChip(title: kind.displayName, kind: kind, count: count)
                    }
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 10)
        }
    }

    private func filterChip(title: String, status: AgentRun.Status?, count: Int) -> some View {
        Button {
            statusFilter = status
        } label: {
            HStack(spacing: 5) {
                Text(title)
                Text("\(count)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.20), in: Capsule())
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(filterColor(for: status).opacity(statusFilter == status ? 0.18 : 0.08), in: Capsule())
            .foregroundStyle(statusFilter == status ? filterColor(for: status) : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func kindFilterChip(title: String, kind: AgentRun.Kind?, count: Int) -> some View {
        Button {
            kindFilter = kind
        } label: {
            HStack(spacing: 5) {
                if let kind {
                    Image(systemName: kind.symbolName)
                }
                Text(title)
                Text("\(count)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(.white.opacity(0.20), in: Capsule())
            }
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(kindColor(for: kind).opacity(kindFilter == kind ? 0.18 : 0.08), in: Capsule())
            .foregroundStyle(kindFilter == kind ? kindColor(for: kind) : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func overviewChip(_ title: String, value: Int, icon: String, color: Color) -> some View {
        overviewChip(title, valueText: "\(value)", icon: icon, color: color)
    }

    private func overviewChip(_ title: String, valueText: String, icon: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(valueText)
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(.primary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .foregroundStyle(color)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(tint.opacity(0.75))
            Text("还没有 Agent 运行")
                .font(.title3.weight(.bold))
            Text("长任务、深度研究、定时任务、工具调用和会议任务都可以写入同一套 AgentRun 记录。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .padding(30)
    }

    private func handlePause(_ run: AgentRun) {
        if let onPause {
            onPause(run)
        } else if run.canResume {
            _ = executor.resume(run.id)
        } else {
            _ = executor.pause(run.id)
        }
    }

    private func handleCancel(_ run: AgentRun) {
        if let onCancel {
            onCancel(run)
        } else {
            _ = executor.cancel(run.id)
        }
    }

    private func handleRerun(_ run: AgentRun) {
        if let onRerun {
            onRerun(run)
        } else if let rerun = executor.rerun(run.id) {
            showRun(rerun.id)
        }
    }

    private func handleForkFromStep(_ run: AgentRun, step: AgentRun.Step) {
        if let onForkFromStep {
            onForkFromStep(run, step)
        } else {
            forkDraft = ForkStepDraft(run: run, step: step)
        }
    }

    private func handleApprove(_ run: AgentRun) {
        if let onApprove {
            onApprove(run)
        } else {
            _ = executor.approve(run.id)
        }
    }

    private func handleReject(_ run: AgentRun) {
        if let onReject {
            onReject(run)
        } else {
            _ = executor.reject(run.id)
        }
    }

    private func filterColor(for status: AgentRun.Status?) -> Color {
        status.map(color(for:)) ?? tint
    }

    private func kindColor(for kind: AgentRun.Kind?) -> Color {
        guard let kind else { return tint }
        switch kind {
        case .longTask: return .indigo
        case .deepResearch: return .blue
        case .scheduledTask: return .teal
        case .toolCall: return .orange
        case .meetingTask: return .green
        }
    }

    private var activeCount: Int {
        store.runs.filter { $0.status.isActive }.count
    }

    private var approvalCount: Int {
        store.runs.filter(\.needsApproval).count
    }

    private var recentFailureCount: Int {
        let cutoff = Date().addingTimeInterval(-86_400)
        return store.runs.filter {
            ($0.status == .failed || $0.status == .cancelled) && $0.updatedAt >= cutoff
        }.count
    }

    private var compactTokenCount: String {
        let total = store.runs.reduce(0) { $0 + $1.cost.totalTokens }
        if total >= 1_000_000 { return String(format: "%.1fM", Double(total) / 1_000_000) }
        if total >= 1_000 { return String(format: "%.1fK", Double(total) / 1_000) }
        return "\(total)"
    }

    private var emptyListText: String {
        if store.runs.isEmpty { return "暂无运行记录" }
        return "没有匹配的运行记录"
    }
}

private struct AgentRunRow: View {
    let run: AgentRun
    let tint: Color

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(tint.opacity(0.12))
                Image(systemName: run.kind.symbolName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(tint)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    Text(run.title.isEmpty ? run.kind.displayName : run.title)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    StatusPill(status: run.status)
                }
                Text(rowSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                HStack(spacing: 8) {
                    Label(run.kind.displayName, systemImage: run.kind.symbolName)
                    if let duration = run.durationSeconds {
                        Label(formatDuration(duration), systemImage: "timer")
                    }
                    if !run.cost.isEmpty {
                        Label(costLabel(run.cost), systemImage: "dollarsign.circle")
                    }
                    if run.approvalStatus != .notRequired {
                        Label(run.approvalStatus.displayName, systemImage: "hand.raised")
                    }
                }
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            }
        }
        .padding(.vertical, 6)
    }

    private var rowSubtitle: String {
        if let summary = run.summary, !summary.isEmpty { return summary }
        if let error = run.errorMessage, !error.isEmpty { return error }
        if !run.prompt.isEmpty { return run.prompt }
        if let latest = run.steps.last { return latest.title }
        return "更新于 \(formatRelative(run.updatedAt))"
    }
}

private struct AgentRunAttentionCard: View {
    let card: AgentRunNotification
    let onSelect: () -> Void
    let onApprove: () -> Void
    let onReject: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(card.title)
                Spacer(minLength: 0)
            }
            .font(.caption.weight(.bold))
            .foregroundStyle(color)
            Text(card.message)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
            if card.level == .approval {
                HStack(spacing: 6) {
                    Button("批准", action: onApprove)
                        .buttonStyle(.borderless)
                    Button("拒绝", role: .destructive, action: onReject)
                        .buttonStyle(.borderless)
                }
                .font(.caption2.weight(.semibold))
            } else if let actionTitle = card.actionTitle {
                Text(actionTitle)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(color)
            }
        }
        .frame(width: 210, alignment: .leading)
        .padding(11)
        .background(color.opacity(0.09), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(color.opacity(0.18), lineWidth: 1)
        }
        .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .onTapGesture(perform: onSelect)
    }

    private var color: Color {
        switch card.level {
        case .approval: return .orange
        case .running: return .blue
        case .success: return .green
        case .failure: return .red
        }
    }

    private var icon: String {
        switch card.level {
        case .approval: return "hand.raised.fill"
        case .running: return "arrow.triangle.2.circlepath"
        case .success: return "checkmark.circle.fill"
        case .failure: return "exclamationmark.triangle.fill"
        }
    }
}

private struct AgentRunDetailView: View {
    let run: AgentRun
    let tint: Color
    var isLiveTask: Bool = false
    var isPausedBarrier: Bool = false
    var isPendingApprovalGate: Bool = false
    /// 设置页的详情里已经有同一排按钮，导航栏不再重复放一遍。
    var showsToolbarActions: Bool = true // pragma: allowlist secret
    let onPause: () -> Void
    let onCancel: () -> Void
    let onRerun: () -> Void
    let onForkFromStep: (AgentRun.Step) -> Void
    let onApprove: () -> Void
    let onReject: () -> Void

    @State private var copied = false
    @State private var replayCopied = false

    var body: some View {
        let scrollContent = ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                eraseView(header)
                eraseView(metricsGrid)
                eraseView(resultActions)
                if !run.prompt.isEmpty { eraseView(textSection("任务输入", text: run.prompt)) }
                if let summary = run.summary, !summary.isEmpty { eraseView(textSection("结果摘要", text: summary)) }
                if let error = run.errorMessage, !error.isEmpty { eraseView(textSection("错误信息", text: error, color: .red)) }
                eraseView(stepsSection)
                eraseView(toolCallsSection)
                eraseView(metadataSection)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        eraseView(scrollContent)
            .navigationTitle(run.title.isEmpty ? run.kind.displayName : run.title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                if showsToolbarActions {
                    ToolbarItemGroup(placement: .primaryAction) {
                        if run.needsApproval {
                            Button("批准") { onApprove() }
                            Button("拒绝", role: .destructive) { onReject() }
                        }
                        Button(run.canResume ? "继续" : "暂停") { onPause() }
                            .disabled(!run.canPause && !run.canResume)
                        Button("取消", role: .destructive) { onCancel() }
                            .disabled(!run.canCancel)
                        Button("重跑") { onRerun() }
                            .disabled(!run.canRerun)
                        Button(replayCopied ? "已复制回放" : "复制回放") { copyReplay() }
                    }
                }
            }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: run.kind.symbolName)
                    .font(.title2.weight(.bold))
                    .foregroundStyle(tint)
                    .frame(width: 42, height: 42)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 8) {
                        Text(run.title.isEmpty ? run.kind.displayName : run.title)
                            .font(.title2.weight(.bold))
                        StatusPill(status: run.status)
                        if isPendingApprovalGate {
                            runtimePill("审批门控挂起中", color: .orange)
                        } else if isPausedBarrier {
                            runtimePill("屏障已挂起", color: .yellow)
                        } else if isLiveTask {
                            runtimePill("真实任务运行中", color: .blue)
                        }
                    }
                    Text("\(run.kind.displayName) · 创建于 \(formatDate(run.createdAt))")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            // 窄屏一行放不下四到六个按钮时自动换行，按钮文字不会被挤成竖排。
            BalancedMetricLayout(minimumItemWidth: 96, spacing: 10) {
                if run.needsApproval {
                    actionButton(title: "批准", systemImage: "hand.thumbsup.fill", roleColor: .green, action: onApprove)
                    actionButton(title: "拒绝", systemImage: "hand.thumbsdown.fill", roleColor: .red, action: onReject)
                }
                actionButton(title: run.canResume ? "继续" : "暂停", systemImage: run.canResume ? "play.fill" : "pause.fill", action: onPause)
                    .disabled(!run.canPause && !run.canResume)
                actionButton(title: "取消", systemImage: "xmark", roleColor: .red, action: onCancel)
                    .disabled(!run.canCancel)
                actionButton(title: "重跑", systemImage: "arrow.clockwise", action: onRerun)
                    .disabled(!run.canRerun)
                actionButton(title: replayCopied ? "已复制回放" : "回放", systemImage: "play.rectangle", action: copyReplay)
            }
        }
        .padding(16)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var resultActions: some View {
        let text = deliverableText
        if !text.isEmpty {
            HStack(spacing: 10) {
                Button {
                    Platform.copyText(text)
                    withAnimation { copied = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation { copied = false }
                    }
                } label: {
                    Label(copied ? "已复制结果" : "复制结果", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.secondary.opacity(0.10), in: Capsule())
                }
                .buttonStyle(.borderless)
                DeliverableStudioSheetButton(
                    title: "\(run.title.isEmpty ? run.kind.displayName : run.title) 交付物",
                    sourceKind: deliverableSourceKind,
                    sourceText: text,
                    targetKind: run.kind == .deepResearch ? .webpage : .markdown,
                    goal: "整理 Agent 运行输入、过程和结果,便于复盘或分享",
                    label: "转交付/发布",
                    systemImage: "shippingbox.and.arrow.backward",
                    tint: tint
                )
                Spacer()
            }
            .sectionCard()
        }
    }

    private var metricsGrid: some View {
        // 六张卡排成 3+3 或 2+2+2，不会在宽窗口里剩两张单独一行。
        BalancedMetricLayout(minimumItemWidth: 140, spacing: 12) {
            metric("审批", value: run.approvalStatus.displayName, icon: "hand.raised")
            metric("步骤", value: "\(run.completedStepCount)/\(run.steps.count)", icon: "checklist")
            metric("工具", value: "\(run.toolCalls.count)", icon: "wrench.and.screwdriver")
            metric("耗时", value: run.durationSeconds.map(formatDuration) ?? "未开始", icon: "timer")
            metric("Token", value: "\(run.cost.totalTokens)", icon: "number")
            metric("费用", value: costLabel(run.cost), icon: "dollarsign.circle")
        }
    }

    private func metric(_ title: String, value: String, icon: String) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .frame(width: 24, height: 24)
                .background(tint.opacity(0.10), in: Circle())
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.caption2).foregroundStyle(.secondary)
                Text(value).font(.callout.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(11)
        .background(Color.platformControlBackground.opacity(0.82), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func textSection(_ title: String, text: String, color: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.headline)
            Text(text)
                .font(.callout)
                .foregroundStyle(color)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .sectionCard()
    }

    private var stepsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("运行步骤").font(.headline)
            if run.steps.isEmpty {
                placeholder("暂无步骤")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(run.steps) { step in
                        stepRow(step)
                    }
                }
            }
        }
        .sectionCard()
    }

    private func stepRow(_ step: AgentRun.Step) -> some View {
        HStack(alignment: .top, spacing: 10) {
            stepIcon(step.status)
                .frame(width: 22, height: 22)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    Text(step.title).font(.callout.weight(.semibold))
                    StepStatusPill(status: step.status)
                    if step.approvalStatus != .notRequired {
                        Text(step.approvalStatus.displayName)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    if step.hasCheckpoint {
                        Label("检查点", systemImage: "bookmark.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                    }
                }
                if !step.detail.isEmpty {
                    Text(step.detail).font(.caption).foregroundStyle(.secondary)
                }
                if let result = step.resultSummary, !result.isEmpty {
                    Text(result).font(.caption).foregroundStyle(.secondary)
                }
                if let error = step.errorMessage, !error.isEmpty {
                    Text(error).font(.caption).foregroundStyle(.red)
                }
            }
            Spacer(minLength: 0)
            Button {
                onForkFromStep(step)
            } label: {
                Label("分叉", systemImage: "arrow.triangle.branch")
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(tint.opacity(0.10), in: Capsule())
            }
            .buttonStyle(.borderless)
            .help("从这个步骤分叉出一个新的 Agent 运行记录")
            if let duration = step.durationSeconds {
                Text(formatDuration(duration))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }
        }
    }

    private var toolCallsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("工具调用").font(.headline)
            if run.toolCalls.isEmpty {
                placeholder("暂无工具调用")
            } else {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(run.toolCalls) { call in
                        toolCallRow(call)
                    }
                }
            }
        }
        .sectionCard()
    }

    private func toolCallRow(_ call: AgentRun.ToolCall) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Image(systemName: "terminal")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text(call.displayName).font(.callout.weight(.semibold))
                StepStatusPill(status: call.status)
                if let riskRaw = call.metadata["riskLevel"], let risk = ToolRiskLevel(rawValue: riskRaw) {
                    Text(risk.displayName)
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .foregroundStyle(riskColor(for: risk))
                        .background(riskColor(for: risk).opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 0)
                if !call.cost.isEmpty {
                    Text(costLabel(call.cost))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }
            if !call.argumentsSummary.isEmpty {
                Text(call.argumentsSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
            }
            if let result = call.resultSummary, !result.isEmpty {
                Text(result).font(.caption).foregroundStyle(.secondary)
            }
            if let error = call.errorMessage, !error.isEmpty {
                Text(error).font(.caption).foregroundStyle(.red)
            }
        }
        .padding(10)
        .background(tint.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func copyReplay() {
        Platform.copyText(AgentRunStore.replayMarkdown(for: run))
        withAnimation { replayCopied = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation { replayCopied = false }
        }
    }

    @ViewBuilder
    private var metadataSection: some View {
        let rows = metadataRows
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Text("关联信息").font(.headline)
                ForEach(rows, id: \.0) { key, value in
                    HStack(alignment: .top) {
                        Text(key).font(.caption).foregroundStyle(.secondary).frame(width: 92, alignment: .leading)
                        Text(value).font(.caption).textSelection(.enabled)
                        Spacer(minLength: 0)
                    }
                }
            }
            .sectionCard()
        }
    }

    private var metadataRows: [(String, String)] {
        var rows: [(String, String)] = []
        if let sourceID = run.sourceID { rows.append(("sourceID", sourceID)) }
        if let retryOf = run.retryOf { rows.append(("retryOf", retryOf.uuidString)) }
        rows.append(contentsOf: run.metadata.sorted { $0.key < $1.key }.map { ($0.key, $0.value) })
        return rows
    }

    private var deliverableSourceKind: DeliverableSourceKind {
        switch run.kind {
        case .deepResearch: return .research
        case .meetingTask: return .meeting
        default: return .custom
        }
    }

    private var deliverableText: String {
        var lines: [String] = [
            "# \(run.title.isEmpty ? run.kind.displayName : run.title)",
            "",
            "## 状态",
            "- 类型：\(run.kind.displayName)",
            "- 状态：\(run.status.displayName)",
            "- 审批：\(run.approvalStatus.displayName)",
            "- 创建：\(formatDate(run.createdAt))"
        ]
        if !run.prompt.isEmpty {
            lines.append(contentsOf: ["", "## 任务输入", run.prompt])
        }
        if let summary = run.summary, !summary.isEmpty {
            lines.append(contentsOf: ["", "## 结果摘要", summary])
        }
        if let error = run.errorMessage, !error.isEmpty {
            lines.append(contentsOf: ["", "## 错误信息", error])
        }
        if !run.steps.isEmpty {
            lines.append(contentsOf: ["", "## 运行步骤"])
            lines.append(contentsOf: run.steps.map { step in
                var text = "- [\(step.status.displayName)] \(step.title)"
                if !step.detail.isEmpty { text += " — \(step.detail)" }
                if let result = step.resultSummary, !result.isEmpty { text += " · \(result)" }
                if let error = step.errorMessage, !error.isEmpty { text += " · \(error)" }
                return text
            })
        }
        if !run.toolCalls.isEmpty {
            lines.append(contentsOf: ["", "## 工具调用"])
            lines.append(contentsOf: run.toolCalls.map { call in
                var text = "- [\(call.status.displayName)] \(call.displayName)"
                if !call.argumentsSummary.isEmpty { text += " — \(call.argumentsSummary)" }
                if let result = call.resultSummary, !result.isEmpty { text += " · \(result)" }
                if let error = call.errorMessage, !error.isEmpty { text += " · \(error)" }
                return text
            })
        }
        let body = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        return body == "# \(run.title.isEmpty ? run.kind.displayName : run.title)\n\n## 状态" ? "" : body
    }

    private func placeholder(_ text: String) -> some View {
        Text(text)
            .font(.callout)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 8)
    }

    private func actionButton(title: String, systemImage: String, roleColor: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.callout.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 10)
        }
        .buttonStyle(.plain)
        .foregroundStyle(roleColor ?? tint)
        .background((roleColor ?? tint).opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func runtimePill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color)
            .background(color.opacity(0.14), in: Capsule())
    }

    private func riskColor(for level: ToolRiskLevel) -> Color {
        switch level {
        case .safe: return .green
        case .medium: return .blue
        case .high: return .orange
        case .critical: return .red
        }
    }

    @ViewBuilder
    private func stepIcon(_ status: AgentRun.StepStatus) -> some View {
        switch status {
        case .running:
            ProgressView().controlSize(.small)
        case .done:
            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
        case .error:
            Image(systemName: "xmark.octagon.fill").foregroundStyle(.red)
        case .cancelled:
            Image(systemName: "minus.circle.fill").foregroundStyle(.secondary)
        case .waitingForApproval:
            Image(systemName: "hand.raised.circle.fill").foregroundStyle(.orange)
        case .queued:
            Image(systemName: "circle.dotted").foregroundStyle(.secondary)
        case .skipped:
            Image(systemName: "forward.circle.fill").foregroundStyle(.secondary)
        }
    }
}

private struct StatusPill: View {
    let status: AgentRun.Status

    var body: some View {
        Text(status.displayName)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .foregroundStyle(color(for: status))
            .background(color(for: status).opacity(0.13), in: Capsule())
    }
}

private struct StepStatusPill: View {
    let status: AgentRun.StepStatus

    var body: some View {
        Text(status.displayName)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(color(for: status))
            .background(color(for: status).opacity(0.12), in: Capsule())
    }
}

private extension View {
    func sectionCard() -> some View {
        padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

private func color(for status: AgentRun.Status) -> Color {
    switch status {
    case .queued: return .secondary
    case .running: return .blue
    case .waitingForApproval: return .orange
    case .paused: return .yellow
    case .succeeded: return .green
    case .failed: return .red
    case .cancelled: return .secondary
    }
}

private func color(for status: AgentRun.StepStatus) -> Color {
    switch status {
    case .queued: return .secondary
    case .running: return .blue
    case .waitingForApproval: return .orange
    case .done: return .green
    case .error: return .red
    case .cancelled, .skipped: return .secondary
    }
}

private func formatDuration(_ seconds: TimeInterval) -> String {
    let total = max(0, Int(seconds.rounded()))
    let hours = total / 3600
    let minutes = (total % 3600) / 60
    let secs = total % 60
    if hours > 0 { return "\(hours)h \(minutes)m" }
    if minutes > 0 { return "\(minutes)m \(secs)s" }
    return "\(secs)s"
}

private func formatDate(_ date: Date) -> String {
    // 和会话列表用同一套中文日期，系统区域是英文时也不会出现英文月份。
    ConversationChromeCopy.sidebarDate(date)
}

private func formatRelative(_ date: Date) -> String {
    let formatter = RelativeDateTimeFormatter()
    formatter.unitsStyle = .short
    return formatter.localizedString(for: date, relativeTo: Date())
}

private func costLabel(_ cost: AgentRun.Cost) -> String {
    guard cost.estimatedUSD > 0 else { return "\(cost.totalTokens) tok" }
    return String(format: "$%.4f", cost.estimatedUSD)
}

private struct ForkStepDraft: Identifiable {
    var id: String { "\(run.id.uuidString)-\(step.id.uuidString)" }
    let run: AgentRun
    let step: AgentRun.Step
}

@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

private struct ForkStepPromptSheet: View {
    let draft: ForkStepDraft
    let tint: Color
    let onConfirm: (String) -> Void
    let onCancel: () -> Void

    @State private var editedPrompt: String

    init(
        draft: ForkStepDraft,
        tint: Color,
        onConfirm: @escaping (String) -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.draft = draft
        self.tint = tint
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        _editedPrompt = State(initialValue: draft.run.prompt)
    }

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 14) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("从步骤「\(draft.step.title)」分叉续跑")
                        .font(.headline.weight(.bold))
                    Text("可在此修改任务指令；如果该步骤包含 checkpointJSON，续跑时会自动恢复检查点上下文。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                if let cp = draft.step.checkpointJSON, !cp.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Label("已捕获步骤检查点", systemImage: "bookmark.circle.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(tint)
                        Text(cp)
                            .font(.system(.caption2, design: .monospaced))
                            .foregroundStyle(.secondary)
                            .lineLimit(4)
                            .padding(8)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color.platformControlBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }

                Text("分叉后的任务指令")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)

                TextEditor(text: $editedPrompt)
                    .font(.callout)
                    .frame(minHeight: 140)
                    .padding(8)
                    .scrollContentBackground(.hidden)
                    .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))

                Spacer(minLength: 0)

                HStack {
                    Spacer()
                    Button("取消", action: onCancel)
                        .buttonStyle(.bordered)
                    Button("创建分叉并续跑") {
                        onConfirm(editedPrompt)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(tint)
                }
            }
            .padding(20)
            .navigationTitle("分叉续跑")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
        }
        #if os(macOS)
        .frame(minWidth: 460, minHeight: 360)
        #endif
    }
}
