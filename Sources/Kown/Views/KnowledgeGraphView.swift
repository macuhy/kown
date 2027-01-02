import SwiftUI

/// [知识图谱自动连线] 把「知识条目 ↔ 对话 ↔ 长期记忆」之间由向量相似度发现的暗线渲染成关系图。
/// 节点按类型分簇环形排布,边按相似度权重画线;点节点跳到对应会话 / 打开知识库。
///
/// 计算(向量相似度)全在 `KnowledgeGraphService`(actor,后台);本视图只做布局(纯几何,
/// 一次性 + 轻量松弛迭代,O(边数 × 常数),不在每帧跑)与渲染。结果与布局都自管 @State。
struct KnowledgeGraphView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoLayoutContext) private var duoContext

    @State private var graph: KnowledgeGraph = KnowledgeGraph(nodes: [], edges: [])
    @State private var positions: [String: CGPoint] = [:]
    @State private var loading = true
    @State private var selectedNodeID: String?
    @State private var threshold: Double = Double(KnowledgeGraphService.defaultThreshold)
    @State private var zoomScale: CGFloat = 1.0
    @State private var baseZoomScale: CGFloat = 1.0
    @State private var showThresholdPopover = false
    @State private var copiedNodeToast: String?
    @State private var searchQuery = ""
    @State private var activeSearchIndex: Int?

    /// 是否打开知识库(点知识节点时)。
    @State private var openKnowledge = false

    /// 图谱可见区域的大小。折叠、旋转或拉伸窗口后重新排一次节点。
    @State private var viewportSize: CGSize = .zero

    private static let minZoom: CGFloat = 0.5
    private static let maxZoom: CGFloat = 2.4

    /// 画布大小。节点少时正好铺满可见区域，节点多时再放大并允许滚动。
    private var canvasSize: CGSize {
        KnowledgeGraphLayout.canvasSize(viewport: viewportSize, nodeCount: graph.nodes.count)
    }

    /// 结合当前相似度阈值过滤后的边集合（支持 iOS/macOS 即时减噪）。
    private var visibleEdges: [GraphEdge] {
        let minWeight = Float(threshold)
        return graph.edges.filter { $0.weight >= minWeight }
    }

    private var selectedNode: GraphNode? {
        guard let id = selectedNodeID else { return nil }
        return graph.nodes.first(where: { $0.id == id })
    }

    private var matchedSearchNodes: [GraphNode] {
        KnowledgeGraphSearchEngine.matchingNodes(query: searchQuery, in: graph)
    }

    private var matchedSearchNodeIDs: Set<String> {
        Set(matchedSearchNodes.map(\.id))
    }

    private var isSearchActive: Bool {
        !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        platformBody
            .task { await rebuild(force: false) }
            .sheet(isPresented: $openKnowledge) {
                KnowledgeView(viewModel: viewModel)
            }
    }

    @ViewBuilder
    private var platformBody: some View {
        #if os(iOS)
        NavigationStack {
            graphBody
                .navigationTitle("知识图谱")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
                    ToolbarItemGroup(placement: .cancellationAction) {
                        rebuildButton
                        iosThresholdButton
                    }
                }
                .toolbarBackground(.hidden, for: .navigationBar)
        }
        .reclaimsStatusColumn()
        #else
        VStack(spacing: 0) {
            titleBar
            Rectangle().fill(KownTheme.hairline).frame(height: 1)
            graphBody
        }
        .frame(minWidth: 680, idealWidth: 900, maxWidth: 1140, minHeight: 540, idealHeight: 720)
        .background(backdrop)
        #endif
    }

    private var titleBar: some View {
        HStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 17, weight: .black))
                .foregroundStyle(tint)
                .frame(width: 38, height: 38)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text("知识图谱")
                    .font(.headline.weight(.black))
                Text(subtitleText)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
            }
            Spacer(minLength: 12)
            thresholdControl
            rebuildButton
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

    private var subtitleText: String {
        if loading { return "正在计算关系…" }
        return "\(graph.nodes.count) 个节点 · \(visibleEdges.count) 条关联 · \(graph.connectedNodeCount) 个相连"
    }

    private var rebuildButton: some View {
        Button {
            Task { await rebuild(force: true) }
        } label: {
            Label("重新发现", systemImage: "arrow.clockwise")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(tint.opacity(0.12), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(loading)
        .help("重新计算节点之间的关联")
    }

    #if os(macOS)
    private var thresholdControl: some View {
        HStack(spacing: 8) {
            Image(systemName: "slider.horizontal.3")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            Slider(value: $threshold, in: 0.4...0.8, step: 0.05) { editing in
                if !editing { Task { await rebuild(force: true) } }
            }
            .frame(width: 120)
            Text("阈值 \(threshold, format: .number.precision(.fractionLength(2)))")
                .font(.caption2.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(.secondary)
                .frame(width: 64, alignment: .leading)
        }
    }
    #else
    private var thresholdControl: some View { EmptyView() }

    private var iosThresholdButton: some View {
        Button {
            showThresholdPopover.toggle()
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tint)
                .frame(minWidth: iPhoneDuoChromeMetrics.headerButtonSide, minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("调整关联相似度阈值，当前 \(String(format: "%.2f", threshold))")
        .popover(isPresented: $showThresholdPopover) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("关联相似度阈值")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    Text(threshold, format: .number.precision(.fractionLength(2)))
                        .font(.caption.weight(.bold).monospacedDigit())
                        .foregroundStyle(tint)
                }
                Slider(value: $threshold, in: 0.40...0.80, step: 0.05)
                Text("调高阈值可过滤弱连线，让高密度知识图谱更清晰。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .padding(16)
            .frame(minWidth: 250)
            .presentationCompactAdaptation(.popover)
        }
    }
    #endif

    @ViewBuilder
    private var graphBody: some View {
        if loading {
            loadingState
        } else if graph.nodes.count < 2 {
            emptyState
        } else {
            let scaledW = canvasSize.width * zoomScale
            let scaledH = canvasSize.height * zoomScale
            let scrollStage = ScrollView([.horizontal, .vertical], showsIndicators: true) {
                graphCanvas
                    .scaleEffect(zoomScale, anchor: .topLeading)
                    .frame(width: scaledW, height: scaledH, alignment: .topLeading)
            }
            .defaultScrollAnchor(.center)
            .simultaneousGesture(
                MagnifyGesture()
                    .onChanged { value in
                        zoomScale = KnowledgeGraphLayout.clampedZoom(baseZoomScale * value.magnification)
                    }
                    .onEnded { _ in
                        baseZoomScale = zoomScale
                    }
            )
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                guard viewportSize != size else { return }
                viewportSize = size
                recomputeNodePositions()
            }
            .onChange(of: duoContext.hasVerticalHinge) { _, _ in
                recomputeNodePositions()
            }
            .kownEraseToAnyView()

            scrollStage
                .safeAreaInset(edge: .top, spacing: 0) {
                    graphSearchBar
                }
                .overlay(alignment: .bottomTrailing) {
                    zoomControlCapsule
                        .padding(.trailing, 14)
                        .padding(.bottom, 12)
                }
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 8) {
                        if let node = selectedNode {
                            selectedNodeDetailCard(node)
                                .padding(.horizontal, 14)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                        legend.frame(maxWidth: .infinity)
                    }
                }
                .onChange(of: searchQuery) { _, newValue in
                    let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else {
                        activeSearchIndex = nil
                        return
                    }
                    let matches = KnowledgeGraphSearchEngine.matchingNodes(query: trimmed, in: graph)
                    if let first = matches.first {
                        activeSearchIndex = 0
                        selectedNodeID = first.id
                    } else {
                        activeSearchIndex = nil
                    }
                }
                .background(backdrop)
        }
    }

    private var graphSearchBar: some View {
        let side = iPhoneDuoChromeMetrics.findControlButtonSide
        let matches = matchedSearchNodes
        return HStack(spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索知识图谱节点（标题/正文/来源）…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .onSubmit { stepGraphSearch(by: 1) }
                if isSearchActive {
                    Text(matches.isEmpty
                         ? "0 命中"
                         : "\((activeSearchIndex ?? 0) + 1)/\(matches.count)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(matches.isEmpty ? .orange : tint)
                    Button {
                        searchQuery = ""
                        activeSearchIndex = nil
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空图谱搜索")
                }
            }
            .padding(.horizontal, 10)
            .frame(minHeight: side)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().strokeBorder(isSearchActive ? tint.opacity(0.35) : Color.primary.opacity(0.08), lineWidth: 1)
            }

            if isSearchActive && !matches.isEmpty {
                Button {
                    stepGraphSearch(by: -1)
                } label: {
                    Image(systemName: "chevron.up")
                        .font(.caption.weight(.bold))
                        .frame(width: side, height: side)
                        .background(.ultraThinMaterial, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上一个命中节点")

                Button {
                    stepGraphSearch(by: 1)
                } label: {
                    Image(systemName: "chevron.down")
                        .font(.caption.weight(.bold))
                        .frame(width: side, height: side)
                        .background(.ultraThinMaterial, in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一个命中节点")
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(maxWidth: 520)
        .accessibilityIdentifier("kown.knowledgeGraphSearchBar")
    }

    private func stepGraphSearch(by delta: Int) {
        let matches = matchedSearchNodes
        guard let next = KnowledgeGraphSearchEngine.nextMatchIndex(
            current: activeSearchIndex,
            total: matches.count,
            step: delta
        ) else { return }
        activeSearchIndex = next
        selectedNodeID = matches[next].id
    }

    private var zoomControlCapsule: some View {
        let side = iPhoneDuoChromeMetrics.headerButtonSide
        return HStack(spacing: 2) {
            Button {
                applyZoom(zoomScale - 0.25)
            } label: {
                Image(systemName: "minus")
                    .font(.caption.weight(.bold))
                    .frame(width: side, height: side)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("缩小图谱")

            Button {
                applyZoom(1.0)
            } label: {
                Text("\(Int((zoomScale * 100).rounded()))%")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .padding(.horizontal, 6)
                    .frame(minHeight: side)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("重置图谱缩放为 100%")

            Button {
                applyZoom(zoomScale + 0.25)
            } label: {
                Image(systemName: "plus")
                    .font(.caption.weight(.bold))
                    .frame(width: side, height: side)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("放大图谱")
        }
        .foregroundStyle(.primary)
        .padding(.horizontal, 4)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay {
            Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1)
        }
        .accessibilityIdentifier("kown.knowledgeGraphZoomControls")
    }

    private func applyZoom(_ next: CGFloat) {
        let clamped = KnowledgeGraphLayout.clampedZoom(next)
        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
            zoomScale = clamped
            baseZoomScale = clamped
        }
    }

    private func selectedNodeDetailCard(_ node: GraphNode) -> some View {
        let color = kindColor(node.kind)
        let degree = degreeOf(node.id)
        let snippet = node.embedText.trimmingCharacters(in: .whitespacesAndNewlines)
        let side = iPhoneDuoChromeMetrics.findControlButtonSide
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: kindIcon(node.kind))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .frame(width: 26, height: 26)
                    .background(color, in: Circle())
                VStack(alignment: .leading, spacing: 2) {
                    Text(node.title)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(2)
                    Text("\(node.subtitle) · \(degree) 条关联")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Button {
                    selectedNodeID = nil
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: side, height: side)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("关闭节点详情")
            }

            if !snippet.isEmpty {
                Text(snippet)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(3)
                    .textSelection(.enabled)
            }

            HStack(spacing: 8) {
                if node.kind == .conversation || node.kind == .knowledge {
                    Button {
                        activate(node)
                    } label: {
                        Label(node.kind == .conversation ? "跳转到对话" : "打开知识库", systemImage: "arrow.up.right.square")
                            .font(.caption.weight(.semibold))
                            .padding(.horizontal, 12)
                            .frame(minHeight: side)
                            .background(color, in: Capsule())
                            .foregroundStyle(.white)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    let quote = snippet.isEmpty ? node.title : "\(node.title)：\(String(snippet.prefix(240)))"
                    Platform.copyText(quote)
                    copiedNodeToast = "已复制节点内容"
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.8))
                        if copiedNodeToast == "已复制节点内容" { copiedNodeToast = nil }
                    }
                } label: {
                    Label(copiedNodeToast ?? "复制内容", systemImage: "doc.on.doc")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .frame(minHeight: side)
                        .background(Color.platformControlBackground.opacity(0.85), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)

                Spacer(minLength: 0)
            }
        }
        .padding(12)
        .frame(maxWidth: 520, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(color.opacity(0.28), lineWidth: 1)
        }
        .accessibilityIdentifier("kown.knowledgeGraphNodeDetailCard")
    }

    private var graphCanvas: some View {
        ZStack(alignment: .topLeading) {
            // 边:相似度越高线越亮越粗。点击穿透到节点。
            let searchActive = isSearchActive
            let matchedIDs = matchedSearchNodeIDs
            Canvas { ctx, _ in
                for edge in visibleEdges {
                    guard let p1 = positions[edge.a], let p2 = positions[edge.b] else { continue }
                    let highlighted = selectedNodeID == edge.a || selectedNodeID == edge.b
                    let touchesSearch = searchActive && (matchedIDs.contains(edge.a) || matchedIDs.contains(edge.b))
                    let strength = Double(max(0, min(1, (edge.weight - 0.4) / 0.4)))
                    var path = Path()
                    path.move(to: p1)
                    path.addLine(to: p2)
                    let baseOpacity = 0.18 + strength * 0.5
                    let opacity: Double
                    if highlighted {
                        opacity = min(1, baseOpacity + 0.3)
                    } else if searchActive {
                        opacity = touchesSearch ? min(0.85, baseOpacity + 0.15) : 0.08
                    } else {
                        opacity = baseOpacity
                    }
                    ctx.stroke(path,
                               with: .color(tint.opacity(opacity)),
                               style: StrokeStyle(lineWidth: highlighted ? 2.4 : (1 + strength * 1.6),
                                                  lineCap: .round))
                }
            }
            .frame(width: canvasSize.width, height: canvasSize.height)
            .allowsHitTesting(false)

            ForEach(graph.nodes) { node in
                if let pos = positions[node.id] {
                    nodeView(node)
                        .position(pos)
                }
            }
        }
        .frame(width: canvasSize.width, height: canvasSize.height, alignment: .topLeading)
    }

    private func nodeView(_ node: GraphNode) -> some View {
        let selected = selectedNodeID == node.id
        let isSearchHit = isSearchActive && matchedSearchNodeIDs.contains(node.id)
        let isDimmed = isSearchActive && !isSearchHit && !selected
        let color = kindColor(node.kind)
        let degree = degreeOf(node.id)
        // 度数越高节点越大(更显眼),夹在 [40, 72]。
        let size = min(72, 40 + CGFloat(degree) * 5)
        return Button {
            if selected {
                activate(node)
            } else {
                selectedNodeID = node.id
            }
        } label: {
            VStack(spacing: 3) {
                ZStack {
                    Circle()
                        .fill(LinearGradient(colors: [color.opacity(0.95), color.opacity(0.6)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                    Image(systemName: kindIcon(node.kind))
                        .font(.system(size: size * 0.34, weight: .black))
                        .foregroundStyle(.white)
                }
                .frame(width: size, height: size)
                .overlay {
                    Circle().strokeBorder(
                        selected ? Color.white : (isSearchHit ? Color.yellow : color.opacity(0.4)),
                        lineWidth: selected ? 3 : (isSearchHit ? 2.6 : 1)
                    )
                }
                .shadow(color: color.opacity(selected || isSearchHit ? 0.48 : 0.18), radius: selected || isSearchHit ? 12 : 5, x: 0, y: 4)
                .scaleEffect(isSearchHit && !selected ? 1.08 : 1.0)
                Text(node.title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(selected || isSearchHit ? 3 : 1)
                    .multilineTextAlignment(.center)
                    .frame(width: 110)
                    .fixedSize(horizontal: false, vertical: true)
                if selected {
                    Text(node.kind == .memory ? "\(node.subtitle) · 下方查看详情" : "\(node.subtitle) · 点击打开")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .opacity(isDimmed ? 0.28 : 1.0)
        }
        .buttonStyle(.plain)
        .help("\(node.title) — \(node.subtitle)")
        .accessibilityLabel("\(node.title),\(node.subtitle),\(degree) 条关联")
    }

    private var legend: some View {
        HStack(spacing: 14) {
            legendItem(.knowledge, "知识")
            legendItem(.conversation, "对话")
            legendItem(.memory, "记忆")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(.ultraThinMaterial, in: Capsule(style: .continuous))
        .overlay { Capsule(style: .continuous).strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
        .padding(.bottom, 14)
    }

    private func legendItem(_ kind: GraphNodeKind, _ label: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(kindColor(kind)).frame(width: 10, height: 10)
            Text(label).font(.caption2.weight(.bold)).foregroundStyle(.secondary)
        }
    }

    private var loadingState: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large)
            Text("正在用本地向量发现关联…")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
            Text("首次计算需要为各条目算句向量,稍候。")
                .font(.caption)
                .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdrop)
    }

    private var emptyState: some View {
        VStack(spacing: 12) {
            Image(systemName: "point.3.connected.trianglepath.dotted")
                .font(.system(size: 34, weight: .black))
                .foregroundStyle(.secondary)
                .frame(width: 72, height: 72)
                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text("内容还不够画图")
                .font(.headline.weight(.black))
            Text("知识库文档、会话、长期记忆加起来至少要有两条,Kown 才能发现它们之间的暗线。多用一阵子再来看。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.horizontal, 30)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(backdrop)
    }

    // MARK: - 交互

    /// 点击已选中节点 → 跳转到来源。
    private func activate(_ node: GraphNode) {
        switch node.kind {
        case .conversation:
            if let id = node.refID {
                viewModel.selectConversation(id)
                dismiss()
            }
        case .knowledge:
            openKnowledge = true
        case .memory:
            selectedNodeID = node.id
        }
    }

    private func degreeOf(_ id: String) -> Int {
        visibleEdges.reduce(0) { $0 + (($1.a == id || $1.b == id) ? 1 : 0) }
    }

    // MARK: - 重算 + 布局

    private func recomputeNodePositions() {
        positions = Self.computeLayout(
            graph: graph,
            canvas: canvasSize,
            avoidVerticalHinge: duoContext.hasVerticalHinge
        )
    }

    private func rebuild(force: Bool) async {
        loading = true
        let g = await viewModel.buildKnowledgeGraph(force: force)
        let canvas = KnowledgeGraphLayout.canvasSize(viewport: viewportSize, nodeCount: g.nodes.count)
        let layout = Self.computeLayout(
            graph: g,
            canvas: canvas,
            avoidVerticalHinge: duoContext.hasVerticalHinge
        )
        graph = g
        positions = layout
        selectedNodeID = nil
        loading = false
    }

    private var tint: Color { Color(red: 0.10, green: 0.66, blue: 0.56) }

    private func kindColor(_ kind: GraphNodeKind) -> Color {
        switch kind {
        case .knowledge:    return Color(red: 0.10, green: 0.66, blue: 0.56)
        case .conversation: return Color(red: 0.16, green: 0.48, blue: 0.94)
        case .memory:       return Color(red: 0.56, green: 0.40, blue: 0.86)
        }
    }

    private func kindIcon(_ kind: GraphNodeKind) -> String {
        switch kind {
        case .knowledge:    return "doc.text.fill"
        case .conversation: return "bubble.left.and.bubble.right.fill"
        case .memory:       return "brain"
        }
    }

    private var backdrop: some View {
        ZStack {
            Color.platformWindowBackground
            RadialGradient(colors: [tint.opacity(0.10), Color.clear],
                           center: .center, startRadius: 40, endRadius: 520)
        }
        .ignoresSafeArea()
    }
}

/// 图谱画布大小的计算。只看可见区域和节点数，不看设备型号。
enum KnowledgeGraphLayout {
    /// 还没量到可见区域时先用的画布。
    static let fallbackCanvas = CGSize(width: 900, height: 700)
    /// 每个节点连同名称大约占用的面积。
    static let areaPerNode: CGFloat = 12_000

    /// 缩放倍率下限 / 上限与安全钳制（纯函数，供手势与按钮共用）。
    static let minZoomScale: CGFloat = 0.5
    static let maxZoomScale: CGFloat = 2.4

    static func clampedZoom(_ scale: CGFloat) -> CGFloat {
        guard scale.isFinite, scale > 0 else { return 1.0 }
        return min(maxZoomScale, max(minZoomScale, scale))
    }

    /// 边缘防裁切留白常量（容纳最大 72pt 节点圆 + 110pt 宽 3 行标题 + 副标题）。
    static let horizontalMargin: CGFloat = 72
    static let topMargin: CGFloat = 56
    static let bottomMargin: CGFloat = 92
    /// 951×669 竖直折痕排斥半宽（确保圆心与标签避开中央 24pt 物理折痕槽）。
    static let defaultVerticalHingeHalfClearance: CGFloat = 36

    /// 节点放得下时返回可见区域本身，节点整体居中。放不下时按原来的宽高比放大。
    static func canvasSize(viewport: CGSize, nodeCount: Int) -> CGSize {
        guard viewport.width > 1, viewport.height > 1,
              viewport.width.isFinite, viewport.height.isFinite else { return fallbackCanvas }
        let needed = CGFloat(max(0, nodeCount)) * areaPerNode
        let scale = max(1, (needed / (viewport.width * viewport.height)).squareRoot())
        return CGSize(width: (viewport.width * scale).rounded(.down), height: (viewport.height * scale).rounded(.down))
    }
}

// MARK: - 布局算法(纯几何,与 SwiftUI 解耦)

extension KnowledgeGraphView {
    /// 确定性布局:三类节点各占一条同心环带(知识内环 / 对话中环 / 记忆外环),
    /// 然后做少量弹簧松弛(相连节点相互靠拢、所有节点相互排斥)让相关簇聚拢。
    /// 一次性算完(非每帧),迭代数固定,O(节点² + 边×迭代),节点已在 actor 端截断,开销可控。
    static func computeLayout(
        graph: KnowledgeGraph,
        canvas: CGSize,
        avoidVerticalHinge: Bool = false,
        hingeHalfClearance: CGFloat = KnowledgeGraphLayout.defaultVerticalHingeHalfClearance
    ) -> [String: CGPoint] {
        let nodes = graph.nodes
        guard !nodes.isEmpty else { return [:] }
        let center = CGPoint(x: canvas.width / 2, y: canvas.height / 2)
        let minX = min(KnowledgeGraphLayout.horizontalMargin, max(16, canvas.width * 0.25))
        let maxX = max(minX, canvas.width - minX)
        let minY = min(KnowledgeGraphLayout.topMargin, max(16, canvas.height * 0.20))
        let maxY = max(minY, canvas.height - min(KnowledgeGraphLayout.bottomMargin, max(24, canvas.height * 0.28)))
        // 外屏横屏的画布很矮，半径至少留 40 点，节点不会全部叠在正中。
        let maxR = max(40, min(maxX - center.x, maxY - center.y))

        // 1) 初始位置:按类型分环,环内均匀铺角度(稳定、可复现)。
        let byKind: [GraphNodeKind: [GraphNode]] = Dictionary(grouping: nodes, by: \.kind)
        let ringRadius: [GraphNodeKind: CGFloat] = [
            .knowledge: maxR * 0.42,
            .conversation: maxR * 0.72,
            .memory: maxR * 1.0
        ]
        var pos: [String: CGPoint] = [:]
        for (kind, group) in byKind {
            let r = ringRadius[kind] ?? maxR * 0.7
            let n = max(1, group.count)
            for (i, node) in group.enumerated() {
                let angle = (Double(i) / Double(n)) * 2 * .pi
                pos[node.id] = CGPoint(x: center.x + r * CGFloat(cos(angle)),
                                       y: center.y + r * CGFloat(sin(angle)))
            }
        }

        // 2) 弹簧松弛:相连节点吸引,所有节点轻微排斥,迭代少量步。
        let ids = nodes.map(\.id)
        let idSet = Set(ids)
        let edges = graph.edges.filter { idSet.contains($0.a) && idSet.contains($0.b) }
        let iterations = 60
        let kRepel: CGFloat = 9000      // 排斥强度
        let kAttract: CGFloat = 0.012   // 吸引强度
        let safeHingeHalf = max(0, hingeHalfClearance)
        for _ in 0..<iterations {
            var disp: [String: CGVector] = [:]
            // 排斥(O(n²),n 已截断)。
            for i in 0..<ids.count {
                var dx: CGFloat = 0, dy: CGFloat = 0
                guard let pi = pos[ids[i]] else { continue }
                for j in 0..<ids.count where j != i {
                    guard let pj = pos[ids[j]] else { continue }
                    var ddx = pi.x - pj.x, ddy = pi.y - pj.y
                    var dist2 = ddx * ddx + ddy * ddy
                    if dist2 < 1 { dist2 = 1; ddx = (i < j ? -1 : 1); ddy = (i.isMultiple(of: 2) ? 1 : -1) }
                    let force = kRepel / dist2
                    let dist = max(1, dist2.squareRoot())
                    dx += ddx / dist * force
                    dy += ddy / dist * force
                }
                if avoidVerticalHinge && safeHingeHalf > 0 {
                    let offsetFromHinge = pi.x - center.x
                    if abs(offsetFromHinge) < safeHingeHalf {
                        let direction: CGFloat = offsetFromHinge == 0
                            ? (i.isMultiple(of: 2) ? -1 : 1)
                            : (offsetFromHinge < 0 ? -1 : 1)
                        dx += direction * (safeHingeHalf - abs(offsetFromHinge)) * 0.65
                    }
                }
                disp[ids[i]] = CGVector(dx: dx, dy: dy)
            }
            // 吸引(沿边)。
            for e in edges {
                guard let pa = pos[e.a], let pb = pos[e.b] else { continue }
                let ddx = pb.x - pa.x, ddy = pb.y - pa.y
                let pull = kAttract * (1 + CGFloat(e.weight))
                disp[e.a]?.dx += ddx * pull
                disp[e.a]?.dy += ddy * pull
                disp[e.b]?.dx -= ddx * pull
                disp[e.b]?.dy -= ddy * pull
            }
            // 应用位移(限幅,避免抖飞),并夹回安全边距内（容纳最大节点圆与 3 行标签）。
            for (index, id) in ids.enumerated() {
                guard var p = pos[id], let d = disp[id] else { continue }
                let cap: CGFloat = 18
                p.x += max(-cap, min(cap, d.dx))
                p.y += max(-cap, min(cap, d.dy))
                p.x = max(minX, min(maxX, p.x))
                p.y = max(minY, min(maxY, p.y))
                if avoidVerticalHinge && safeHingeHalf > 0 && (maxX - minX) > safeHingeHalf * 2.5 {
                    let offset = p.x - center.x
                    if abs(offset) < safeHingeHalf {
                        let goLeft = offset < 0 || (offset == 0 && index.isMultiple(of: 2))
                        p.x = goLeft
                            ? max(minX, center.x - safeHingeHalf)
                            : min(maxX, center.x + safeHingeHalf)
                    }
                }
                pos[id] = p
            }
        }
        return pos
    }
}

// MARK: - 知识图谱关键词搜索与节点定位引擎（纯函数，可单测）

enum KnowledgeGraphSearchEngine {
    /// 按空格分词 AND 逻辑匹配图谱节点（覆盖标题、副标题与正文摘要），
    /// 标题命中优先，其次按图谱连线度数降序排列。
    static func matchingNodes(query: String, in graph: KnowledgeGraph) -> [GraphNode] {
        let tokens = query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .map { String($0).lowercased() }
        guard !tokens.isEmpty else { return [] }

        var degreeByID: [String: Int] = [:]
        for edge in graph.edges {
            degreeByID[edge.a, default: 0] += 1
            degreeByID[edge.b, default: 0] += 1
        }

        let matched = graph.nodes.filter { node in
            let haystack = "\(node.title) \(node.subtitle) \(node.embedText)".lowercased()
            return tokens.allSatisfy { haystack.contains($0) }
        }

        return matched.sorted { lhs, rhs in
            let lhsTitle = tokens.allSatisfy { lhs.title.lowercased().contains($0) }
            let rhsTitle = tokens.allSatisfy { rhs.title.lowercased().contains($0) }
            if lhsTitle != rhsTitle { return lhsTitle }
            let lhsDeg = degreeByID[lhs.id] ?? 0
            let rhsDeg = degreeByID[rhs.id] ?? 0
            if lhsDeg != rhsDeg { return lhsDeg > rhsDeg }
            return lhs.title.localizedStandardCompare(rhs.title) == .orderedAscending
        }
    }

    static func nextMatchIndex(current: Int?, total: Int, step: Int) -> Int? {
        guard total > 0 else { return nil }
        guard let current else { return step >= 0 ? 0 : total - 1 }
        let raw = (current + step) % total
        return raw >= 0 ? raw : raw + total
    }
}
