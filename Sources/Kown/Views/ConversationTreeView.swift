import SwiftUI

/// [对话树画布] 把会话的**分支血缘**(`parentConversationID` / `forkedFromTurnID`)铺成
/// 一棵可缩放、可平移的空间树:一条思路怎么分叉、每个岔路通向哪,一眼看清;点节点跳到该会话。
///
/// 纯前端、只读:从 `viewModel.conversations` 读血缘字段,自己算分层 tidy-tree 布局,
/// 不改 Conversation 模型、不落盘。布局在 `onAppear` / 会话数变化时算一次,渲染用
/// ZStack 摆节点 + Canvas 画连线(连线是纯绘制,不参与命中,节点各自接收点击)。
struct ConversationTreeView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    /// 缩放(手势 + 双击复位)。
    @State private var zoom: CGFloat = 1
    @GestureState private var pinch: CGFloat = 1
    /// 已算好的布局(节点位置 + 边)。
    @State private var layout: TreeLayout = .empty
    /// 是否只看「有分支的树」(过滤掉没有任何父/子的孤立会话,默认开 —— 孤立会话太多会糊)。
    @State private var onlyBranched = true
    /// 是否处于「分支对比与合并」模式(开启后点击节点勾选最多 2 条分支并排对比与合并)。
    @State private var compareMergeMode = false
    /// 已勾选的分支会话 ID(最多 2 个:索引 0 = 分支 A,索引 1 = 分支 B)。
    @State private var selectedBranchIDs: [UUID] = []
    /// 合并时是否调用 AI 智能综合(关则直接本地结构化汇总)。
    @State private var mergeUsesAI = true
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var hSizeClass
    #endif

    private var tint: Color { Color(red: 0.10, green: 0.66, blue: 0.56) }
    private var warmTint: Color { Color(red: 0.20, green: 0.56, blue: 0.78) }
    private var branchBTint: Color { Color(red: 0.44, green: 0.38, blue: 0.88) }

    var body: some View {
        platformBody
            .onAppear { recomputeLayout() }
    }

    @ViewBuilder
    private var platformBody: some View {
        #if os(iOS)
        NavigationStack {
            canvasBody
                .navigationTitle("对话树")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                    ToolbarItemGroup(placement: .cancellationAction) {
                        branchFilterToggle
                        compareModeToggle
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        #else
        VStack(spacing: 0) {
            titleBar
            Rectangle().fill(KownTheme.hairline).frame(height: 1)
            canvasBody
        }
        .frame(minWidth: 640, idealWidth: 860, maxWidth: 1100, minHeight: 520, idealHeight: 700)
        .background(backdrop)
        #endif
    }

    private var titleBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 17, weight: .black))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("对话树画布")
                    .font(.headline.weight(.black))
                Text(compareMergeMode
                     ? "分支对比与合并模式 — 勾选任意 2 条分支并排对比增量问答并合并结论"
                     : "\(layout.nodes.count) 个会话 · \(layout.treeCount) 棵分支树 — 点节点跳到会话")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 12)
            compareModeToggle
            branchFilterToggle
            zoomControls
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.caption.weight(.black))
                    .foregroundStyle(.secondary)
                    .frame(width: 30, height: 30)
                    .background(Color.platformControlBackground.opacity(0.62), in: Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭")
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    private var compareModeToggle: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                compareMergeMode.toggle()
                if !compareMergeMode {
                    selectedBranchIDs.removeAll()
                }
            }
        } label: {
            Label(compareMergeMode ? "退出对比" : "分支对比合并",
                  systemImage: "arrow.triangle.merge")
                .font(.caption.weight(.bold))
                .foregroundStyle(compareMergeMode ? Color.white : branchBTint)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(compareMergeMode ? AnyShapeStyle(branchBTint) : AnyShapeStyle(branchBTint.opacity(0.12)),
                            in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help("勾选树上任意两条分支并排预览增量问答与终轮结论，并一键合并收敛")
    }

    private var branchFilterToggle: some View {
        Button {
            onlyBranched.toggle()
            recomputeLayout()
        } label: {
            Label(onlyBranched ? "只看分支" : "全部会话",
                  systemImage: onlyBranched ? "arrow.triangle.branch" : "square.grid.2x2")
                .font(.caption.weight(.bold))
                .foregroundStyle(onlyBranched ? Color.white : tint)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(onlyBranched ? AnyShapeStyle(tint) : AnyShapeStyle(tint.opacity(0.12)),
                            in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .help(onlyBranched ? "当前只显示有分叉血缘的会话树,点击显示全部会话" : "显示全部会话(含未分支的孤立会话)")
    }

    #if os(macOS)
    private var zoomControls: some View {
        HStack(spacing: 6) {
            zoomButton("minus.magnifyingglass") { setZoom(zoom / 1.25) }
            Text("\(Int((zoom * 100).rounded()))%")
                .font(.caption.weight(.black))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 44)
            zoomButton("plus.magnifyingglass") { setZoom(zoom * 1.25) }
            zoomButton("arrow.counterclockwise") { setZoom(1) }
        }
    }

    private func zoomButton(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption.weight(.black))
                .foregroundStyle(tint)
                .frame(width: 28, height: 28)
                .background(tint.opacity(0.10), in: Circle())
        }
        .buttonStyle(.plain)
    }
    #else
    private var zoomControls: some View { EmptyView() }
    #endif

    @ViewBuilder
    private var canvasBody: some View {
        if layout.nodes.isEmpty {
            emptyState
        } else {
            VStack(spacing: 0) {
                GeometryReader { _ in
                    ScrollView([.horizontal, .vertical], showsIndicators: true) {
                        treeContent
                            .padding(40)
                            .scaleEffect(effectiveZoom, anchor: .topLeading)
                            .frame(
                                width: layout.canvasSize.width * effectiveZoom + 80,
                                height: layout.canvasSize.height * effectiveZoom + 80,
                                alignment: .topLeading
                            )
                    }
                    #if os(iOS)
                    .gesture(magnifyGesture)
                    #endif
                }
                .background(backdrop)

                if compareMergeMode {
                    Rectangle().fill(KownTheme.hairline).frame(height: 1)
                    branchCompareDock
                }
            }
        }
    }

    /// 节点 + 连线叠在一张固定尺寸画布上(缩放由外层 scaleEffect 统一施加)。
    private var treeContent: some View {
        ZStack(alignment: .topLeading) {
            // 连线:纯绘制层,allowsHitTesting(false) 让点击穿透到下面的节点。
            Canvas { ctx, _ in
                let pos = Dictionary(layout.nodes.map { ($0.id, $0.center) },
                                     uniquingKeysWith: { a, _ in a })
                for edge in layout.edges {
                    guard let from = pos[edge.parent], let to = pos[edge.child] else { continue }
                    var path = Path()
                    let start = CGPoint(x: from.x, y: from.y + Self.nodeHeight / 2)
                    let end = CGPoint(x: to.x, y: to.y - Self.nodeHeight / 2)
                    let midY = (start.y + end.y) / 2
                    path.move(to: start)
                    path.addCurve(to: end,
                                  control1: CGPoint(x: start.x, y: midY),
                                  control2: CGPoint(x: end.x, y: midY))
                    ctx.stroke(path, with: .color(tint.opacity(0.45)),
                               style: StrokeStyle(lineWidth: 1.6, lineCap: .round))
                }
            }
            .frame(width: layout.canvasSize.width, height: layout.canvasSize.height)
            .allowsHitTesting(false)

            ForEach(layout.nodes) { node in
                nodeCard(node)
                    .position(x: node.center.x, y: node.center.y)
            }
        }
        .frame(width: layout.canvasSize.width, height: layout.canvasSize.height, alignment: .topLeading)
    }

    private func nodeCard(_ node: TreeNode) -> some View {
        let selected = viewModel.selectedConversationID == node.id
        let branchSlot = selectedBranchIDs.firstIndex(of: node.id)
        let isComparePicked = compareMergeMode && branchSlot != nil
        let slotColor: Color = branchSlot == 0 ? tint : branchBTint
        let mode = node.mode
        return Button {
            if compareMergeMode {
                toggleBranchSelection(node.id)
            } else {
                viewModel.selectConversation(node.id)
                dismiss()
            }
        } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    KownModeMark(mode: mode, size: 22, selected: true)
                    Text(modeLabel(mode))
                        .font(.caption2.weight(.black))
                        .foregroundStyle(mode.kownTint)
                    Spacer(minLength: 0)
                    if let slot = branchSlot, compareMergeMode {
                        Text(slot == 0 ? "分支 A" : "分支 B")
                            .font(.caption2.weight(.black))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(slotColor, in: Capsule())
                    } else if node.isRoot && node.hasChildren {
                        Image(systemName: "asterisk.circle.fill")
                            .font(.caption2.weight(.black))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(node.title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 6) {
                    Label("\(node.turnCount)", systemImage: "bubble.left.and.bubble.right.fill")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    if node.forkedFromTurnID != nil {
                        Label("分支", systemImage: "arrow.triangle.branch")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(warmTint)
                    }
                    Spacer(minLength: 0)
                }
            }
            .padding(10)
            .frame(width: Self.nodeWidth, height: Self.nodeHeight, alignment: .topLeading)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(LinearGradient(
                        colors: [(isComparePicked ? slotColor : mode.kownTint).opacity((isComparePicked || selected) ? 0.24 : 0.10), Color.clear],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(
                        isComparePicked
                            ? slotColor
                            : (selected ? mode.kownTint : mode.kownTint.opacity(0.22)),
                        lineWidth: (isComparePicked || selected) ? 2.2 : 1
                    )
            }
            .shadow(color: (isComparePicked ? slotColor : mode.kownTint).opacity((isComparePicked || selected) ? 0.22 : 0.06),
                    radius: (isComparePicked || selected) ? 12 : 6, x: 0, y: 5)
        }
        .buttonStyle(.plain)
        .help(node.title)
        .accessibilityLabel("会话 \(node.title),\(node.turnCount) 轮" + (node.forkedFromTurnID != nil ? ",分支" : ""))
    }

    // MARK: - 双分支对比与合并收敛面板

    private func toggleBranchSelection(_ id: UUID) {
        withAnimation(.easeInOut(duration: 0.16)) {
            if let existing = selectedBranchIDs.firstIndex(of: id) {
                selectedBranchIDs.remove(at: existing)
            } else if selectedBranchIDs.count < 2 {
                selectedBranchIDs.append(id)
            } else {
                selectedBranchIDs[1] = id
            }
        }
    }

    private var selectedPair: (Conversation, Conversation)? {
        guard selectedBranchIDs.count == 2,
              let a = viewModel.conversations.first(where: { $0.id == selectedBranchIDs[0] }),
              let b = viewModel.conversations.first(where: { $0.id == selectedBranchIDs[1] }) else {
            return nil
        }
        return (a, b)
    }

    @ViewBuilder
    private var branchCompareDock: some View {
        let store = MoAAndStitchStore.shared
        if let (branchA, branchB) = selectedPair {
            let diff = BranchComparisonEngine.compare(
                branchA: branchA,
                branchB: branchB,
                allConversations: viewModel.conversations.filter { $0.deletedAt == nil }
            )
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Label("双分支增量对比", systemImage: "arrow.triangle.merge")
                        .font(.caption.weight(.black))
                        .foregroundStyle(branchBTint)
                    if diff.sharedTurnCount > 0 {
                        Text("共同起点：前 \(diff.sharedTurnCount) 轮")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.11), in: Capsule())
                    } else {
                        Text("独立支线对比")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(Color.secondary.opacity(0.11), in: Capsule())
                    }
                    if let divPrompt = diff.divergencePrompt, !divPrompt.isEmpty {
                        Text("分叉点：\(String(divPrompt.prefix(42)))")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Button("重选") {
                        withAnimation(.easeInOut(duration: 0.15)) {
                            selectedBranchIDs.removeAll()
                        }
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                }

                ScrollView {
                    #if os(iOS)
                    if hSizeClass == .compact {
                        VStack(alignment: .leading, spacing: 10) {
                            branchPreviewCard(label: "分支 A", conv: diff.branchA, deltaTurns: diff.deltaTurnsA,
                                              finalConclusion: diff.finalConclusionA, accent: tint)
                            branchPreviewCard(label: "分支 B", conv: diff.branchB, deltaTurns: diff.deltaTurnsB,
                                              finalConclusion: diff.finalConclusionB, accent: branchBTint)
                        }
                    } else {
                        HStack(alignment: .top, spacing: 10) {
                            branchPreviewCard(label: "分支 A", conv: diff.branchA, deltaTurns: diff.deltaTurnsA,
                                              finalConclusion: diff.finalConclusionA, accent: tint)
                            branchPreviewCard(label: "分支 B", conv: diff.branchB, deltaTurns: diff.deltaTurnsB,
                                              finalConclusion: diff.finalConclusionB, accent: branchBTint)
                        }
                    }
                    #else
                    HStack(alignment: .top, spacing: 10) {
                        branchPreviewCard(label: "分支 A", conv: diff.branchA, deltaTurns: diff.deltaTurnsA,
                                          finalConclusion: diff.finalConclusionA, accent: tint)
                        branchPreviewCard(label: "分支 B", conv: diff.branchB, deltaTurns: diff.deltaTurnsB,
                                          finalConclusion: diff.finalConclusionB, accent: branchBTint)
                    }
                    #endif
                }
                .frame(maxHeight: 210)

                if let err = store.branchMergeError {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(.orange)
                }

                HStack(spacing: 10) {
                    Toggle(isOn: $mergeUsesAI) {
                        Text("AI 智能综合收敛")
                            .font(.caption.weight(.semibold))
                    }
                    .toggleStyle(.switch)
                    .controlSize(.small)

                    Spacer(minLength: 8)

                    Button {
                        Task { @MainActor in
                            if await viewModel.mergeBranches(
                                branchAID: branchA.id,
                                branchBID: branchB.id,
                                appendToBranchAID: true,
                                useAI: mergeUsesAI
                            ) != nil {
                                dismiss()
                            }
                        }
                    } label: {
                        Label("追加综合结论到分支 A", systemImage: "plus.bubble.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 7)
                            .background(tint.opacity(0.13), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.mergingBranches)

                    Button {
                        Task { @MainActor in
                            if await viewModel.mergeBranches(
                                branchAID: branchA.id,
                                branchBID: branchB.id,
                                appendToBranchAID: false,
                                useAI: mergeUsesAI
                            ) != nil {
                                dismiss()
                            }
                        }
                    } label: {
                        HStack(spacing: 6) {
                            if store.mergingBranches {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: "arrow.triangle.merge")
                                    .font(.caption.weight(.bold))
                            }
                            Text(store.mergingBranches ? "正在合并收敛…" : "合并分支结论（新建综合会话）")
                                .font(.caption.weight(.bold))
                        }
                        .foregroundStyle(.white)
                        .padding(.horizontal, 13)
                        .padding(.vertical, 7)
                        .background(branchBTint, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.mergingBranches)
                }
            }
            .padding(14)
            .background(.ultraThinMaterial)
        } else {
            HStack(spacing: 10) {
                Image(systemName: "hand.tap.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(branchBTint)
                Text("已选 \(selectedBranchIDs.count)/2 条分支 — 点击上方树节点勾选任意 2 条分支以并排对比与合并。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 6)
                if !selectedBranchIDs.isEmpty {
                    Button("清空") {
                        withAnimation(.easeInOut(duration: 0.14)) { selectedBranchIDs.removeAll() }
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(branchBTint)
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(.ultraThinMaterial)
        }
    }

    private func branchPreviewCard(
        label: String,
        conv: Conversation,
        deltaTurns: [Turn],
        finalConclusion: String,
        accent: Color
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(label)
                    .font(.caption2.weight(.black))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(accent, in: Capsule())
                Text(conv.title)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("增量 \(deltaTurns.count) 轮")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(accent)
            }

            if deltaTurns.isEmpty {
                Text("自叉点后暂无新增问答轮次。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            } else {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(deltaTurns.prefix(4).enumerated()), id: \.element.id) { idx, turn in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Q\(idx + 1)：\(turn.prompt)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(2)
                            let ans = BranchComparisonEngine.primaryConclusion(of: turn)
                            if !ans.isEmpty {
                                Text(ans)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                        .padding(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    }
                }
            }

            if !finalConclusion.isEmpty {
                VStack(alignment: .leading, spacing: 3) {
                    Text("终轮结论摘要")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(accent)
                    Text(finalConclusion)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(4)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(Color.platformControlBackground.opacity(0.60), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(accent.opacity(0.24), lineWidth: 1)
        }
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "arrow.triangle.branch")
                .font(.system(size: 34, weight: .black))
                .foregroundStyle(.secondary)
                .frame(width: 72, height: 72)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text(onlyBranched ? "还没有分支会话" : "还没有会话")
                .font(.headline.weight(.black))
            Text(onlyBranched
                 ? "在任意回答上点「从这里分支」开新思路,这里就会长出一棵对话树。也可以点上方「全部会话」看所有会话。"
                 : "先开几个会话再来看血缘图。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdrop)
    }

    // MARK: - 缩放

    private var effectiveZoom: CGFloat {
        max(0.3, min(2.5, zoom * pinch))
    }

    #if os(iOS)
    private var magnifyGesture: some Gesture {
        MagnificationGesture()
            .updating($pinch) { value, state, _ in state = value }
            .onEnded { value in setZoom(zoom * value) }
    }
    #endif

    private func setZoom(_ new: CGFloat) {
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) {
            zoom = max(0.3, min(2.5, new))
        }
    }

    // MARK: - 布局计算

    private func recomputeLayout() {
        layout = TreeLayouter.layout(
            conversations: viewModel.conversations.filter { $0.deletedAt == nil },
            onlyBranched: onlyBranched,
            nodeWidth: Self.nodeWidth, nodeHeight: Self.nodeHeight,
            hGap: Self.hGap, vGap: Self.vGap
        )
    }

    private var backdrop: some View {
        ZStack {
            Color.platformWindowBackground
            RadialGradient(colors: [tint.opacity(0.10), Color.clear],
                           center: .topLeading, startRadius: 10, endRadius: 460)
            RadialGradient(colors: [warmTint.opacity(0.10), Color.clear],
                           center: .bottomTrailing, startRadius: 20, endRadius: 540)
        }
        .ignoresSafeArea()
    }

    // 节点尺寸与间距(布局与渲染共用)。
    private static let nodeWidth: CGFloat = 168
    private static let nodeHeight: CGFloat = 86
    private static let hGap: CGFloat = 26
    private static let vGap: CGFloat = 64

    init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }
}

// MARK: - 布局模型

/// 树上一个节点(一个会话的展示快照 + 它在画布上的中心点)。
struct TreeNode: Identifiable {
    let id: UUID
    let title: String
    let mode: ConversationMode
    let turnCount: Int
    let forkedFromTurnID: UUID?
    let isRoot: Bool
    let hasChildren: Bool
    var center: CGPoint
}

/// 一条父→子血缘边(画连线用)。
struct TreeEdge: Hashable {
    let parent: UUID
    let child: UUID
}

/// 一次布局结果:节点(含坐标)+ 边 + 画布尺寸 + 树数量。
struct TreeLayout {
    var nodes: [TreeNode]
    var edges: [TreeEdge]
    var canvasSize: CGSize
    var treeCount: Int

    static let empty = TreeLayout(nodes: [], edges: [], canvasSize: .zero, treeCount: 0)
}

/// 分层 tidy-tree 布局算法:森林(多棵树)按经典「子树宽度递归 + 父节点居中于子节点跨度」摆放。
/// 纯函数 / 无副作用,与 SwiftUI 解耦,易测。深度 = 纵向层级,叶子从左到右铺开,父节点居中。
/// 防御:父指针可能成环或指向已过滤节点 —— 用 visited 集合断环,缺失父按根处理。
enum TreeLayouter {
    static func layout(
        conversations: [Conversation],
        onlyBranched: Bool,
        nodeWidth: CGFloat, nodeHeight: CGFloat,
        hGap: CGFloat, vGap: CGFloat
    ) -> TreeLayout {
        guard !conversations.isEmpty else { return .empty }

        let byID = Dictionary(uniqueKeysWithValues: conversations.map { ($0.id, $0) })
        // 子节点表:parentID → [childID](父必须也在集合内,否则该子按根处理)。
        var childrenOf: [UUID: [UUID]] = [:]
        for conv in conversations {
            if let pid = conv.parentConversationID, byID[pid] != nil {
                childrenOf[pid, default: []].append(conv.id)
            }
        }

        // 只看分支模式:保留「有父(在集合内)或有子」的会话,过滤掉完全孤立的。
        let visibleIDs: Set<UUID>
        if onlyBranched {
            var keep = Set<UUID>()
            for conv in conversations {
                let hasParent = conv.parentConversationID.flatMap { byID[$0] } != nil
                let hasChild = !(childrenOf[conv.id]?.isEmpty ?? true)
                if hasParent || hasChild { keep.insert(conv.id) }
            }
            visibleIDs = keep
        } else {
            visibleIDs = Set(conversations.map(\.id))
        }
        guard !visibleIDs.isEmpty else { return .empty }

        // 根 = 在可见集合里、且没有可见父的节点。稳定排序(updatedAt 新→旧)让布局可复现。
        func visibleChildren(_ id: UUID) -> [UUID] {
            (childrenOf[id] ?? []).filter { visibleIDs.contains($0) }
        }
        let roots = conversations
            .filter { visibleIDs.contains($0.id) }
            .filter { conv in
                guard let pid = conv.parentConversationID, byID[pid] != nil, visibleIDs.contains(pid)
                else { return true }
                return false
            }
            .sorted { $0.updatedAt > $1.updatedAt }
            .map(\.id)

        // 递归摆放:列游标(leafX)从左到右推进;父节点 x = 子节点 x 的均值。
        var centers: [UUID: CGPoint] = [:]
        var visited = Set<UUID>()
        var leafCursor: CGFloat = 0
        let stepX = nodeWidth + hGap
        let stepY = nodeHeight + vGap

        func place(_ id: UUID, depth: Int) {
            guard visited.insert(id).inserted else { return }   // 断环
            let kids = visibleChildren(id).filter { !visited.contains($0) }
            let y = CGFloat(depth) * stepY + nodeHeight / 2
            if kids.isEmpty {
                let x = leafCursor * stepX + nodeWidth / 2
                centers[id] = CGPoint(x: x, y: y)
                leafCursor += 1
            } else {
                for kid in kids { place(kid, depth: depth + 1) }
                let kidXs = kids.compactMap { centers[$0]?.x }
                let x = kidXs.isEmpty
                    ? leafCursor * stepX + nodeWidth / 2
                    : (kidXs.min()! + kidXs.max()!) / 2
                centers[id] = CGPoint(x: x, y: y)
            }
        }

        // 棵与棵之间留一列空隙(leafCursor 自然推进即可,这里每棵树开始前不额外加,靠节点本身间隔)。
        for root in roots {
            place(root, depth: 0)
            leafCursor += 1   // 相邻树之间空一列,避免两棵树贴在一起
        }

        guard !centers.isEmpty else { return .empty }

        // 组装节点 + 边。
        var nodes: [TreeNode] = []
        for (id, center) in centers {
            guard let conv = byID[id] else { continue }
            let kids = visibleChildren(id)
            let title = conv.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "未命名会话" : conv.title
            let parentVisible = conv.parentConversationID.map { visibleIDs.contains($0) && byID[$0] != nil } ?? false
            nodes.append(TreeNode(
                id: id, title: title, mode: conv.mode, turnCount: conv.turns.count,
                forkedFromTurnID: conv.forkedFromTurnID,
                isRoot: !parentVisible, hasChildren: !kids.isEmpty,
                center: center))
        }
        var edges: [TreeEdge] = []
        for id in visibleIDs {
            for kid in visibleChildren(id) where centers[kid] != nil && centers[id] != nil {
                edges.append(TreeEdge(parent: id, child: kid))
            }
        }

        let maxX = centers.values.map(\.x).max() ?? nodeWidth
        let maxY = centers.values.map(\.y).max() ?? nodeHeight
        let size = CGSize(width: maxX + nodeWidth / 2, height: maxY + nodeHeight / 2)
        // 稳定输出顺序(便于 ForEach diff)。
        nodes.sort { ($0.center.y, $0.center.x) < ($1.center.y, $1.center.x) }
        return TreeLayout(nodes: nodes, edges: edges, canvasSize: size, treeCount: roots.count)
    }
}
