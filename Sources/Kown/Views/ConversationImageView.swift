import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 多模型生图画廊与拉帘对比的 Duo 折痕排版策略（纯函数，可直接单测）。
enum ImageArenaDuoLayoutPolicy {
    struct GridSpec: Equatable, Sendable {
        let columns: Int
        let spacing: CGFloat
    }

    static func gridSpec(
        orderCount: Int,
        duoContext: iPhoneDuoLayoutContext,
        containerWidth: CGFloat,
        embeddedInHalfPane: Bool
    ) -> GridSpec {
        guard orderCount > 1 else {
            return GridSpec(columns: 1, spacing: 12)
        }
        if !embeddedInHalfPane && duoContext.isInnerUnfolded && duoContext.hasVerticalHinge {
            return GridSpec(columns: 2, spacing: duoContext.hingeGutter)
        }
        if embeddedInHalfPane {
            if containerWidth >= 420 && orderCount >= 2 {
                return GridSpec(columns: 2, spacing: 10)
            }
            return GridSpec(columns: 1, spacing: 12)
        }
        if duoContext.isOuterCompact || (containerWidth > 0 && containerWidth < 460) {
            return GridSpec(columns: 1, spacing: 12)
        }
        if duoContext.isInnerUnfolded {
            return GridSpec(columns: 2, spacing: 14)
        }
        let usable = containerWidth > 0 ? containerWidth : 720
        let cols = max(2, min(orderCount, Int((usable + 16) / 300)))
        return GridSpec(columns: cols, spacing: 16)
    }

    /// 951×669 竖直折痕下将拉帘默认分割线偏置至 0.38（避开 0.5 物理折痕槽）。
    static func initialCompareSplitRatio(hasVerticalHinge: Bool) -> CGFloat {
        hasVerticalHinge ? 0.38 : 0.50
    }
}

/// 渲染对话里的一张图片缩略图。
/// 从 `ConversationImageStore` 异步加载;对端首次是 iCloud 占位文件时触发下载并轮询重试。
/// 点击放大全屏查看（支持双指缩放、双击放大与拖拽），并支持「以此图继续微调」。
struct ConversationImageView: View {
    let image: TurnImage
    var maxThumb: CGFloat = 150
    /// 设为 true 时充满卡片宽度按原图比例铺开（用于生图对比卡片，替代 150pt 小邮票）。
    var fillsContainerWidth: Bool = false
    var onRefine: ((TurnImage) -> Void)? = nil

    @Environment(\.duoViewportMetrics) private var viewportMetrics
    @State private var data: Data?
    @State private var failed = false
    @State private var showFull = false
    @State private var zoomScale: CGFloat = 1.0
    @State private var baseZoomScale: CGFloat = 1.0
    @State private var panOffset: CGSize = .zero
    @State private var lastPanOffset: CGSize = .zero

    private var aspect: CGFloat {
        guard image.pixelWidth > 0, image.pixelHeight > 0 else { return 1 }
        return CGFloat(image.pixelWidth) / CGFloat(image.pixelHeight)
    }
    private var thumbW: CGFloat { aspect >= 1 ? maxThumb : max(48, maxThumb * aspect) }
    private var thumbH: CGFloat { aspect >= 1 ? max(48, maxThumb / aspect) : maxThumb }

    private var trailingStatusClearance: CGFloat {
        AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
            windowSize: viewportMetrics.size,
            safeArea: viewportMetrics.safeAreaTrailing
        )
    }

    var body: some View {
        let sized = Group {
            if fillsContainerWidth {
                content
                    .aspectRatio(aspect, contentMode: .fit)
                    .frame(maxWidth: .infinity)
            } else {
                content
                    .frame(width: thumbW, height: thumbH)
            }
        }
        sized
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .onTapGesture {
                if data != nil {
                    resetFullScreenTransform()
                    showFull = true
                }
            }
            .task(id: image.fileName) { await load() }
            .sheet(isPresented: $showFull) { fullScreen }
    }

    private func resetFullScreenTransform() {
        zoomScale = 1.0
        baseZoomScale = 1.0
        panOffset = .zero
        lastPanOffset = .zero
    }

    @ViewBuilder
    private var content: some View {
        if let data, let img = Self.makeImage(from: data) {
            img.resizable().aspectRatio(contentMode: fillsContainerWidth ? .fit : .fill)
        } else {
            ZStack {
                Rectangle().fill(Color.secondary.opacity(0.12))
                if failed {
                    Image(systemName: "exclamationmark.triangle")
                        .foregroundStyle(.secondary)
                } else {
                    ProgressView().controlSize(.small)
                }
            }
        }
    }

    private var fullScreen: some View {
        let side = iPhoneDuoChromeMetrics.headerButtonSide
        let zoomable = ZStack {
            Color.black.ignoresSafeArea()
            if let data, let img = Self.makeImage(from: data) {
                img.resizable()
                    .aspectRatio(contentMode: .fit)
                    .scaleEffect(zoomScale)
                    .offset(panOffset)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                let next = min(max(baseZoomScale * value.magnification, 1.0), 4.0)
                                zoomScale = next
                                if next <= 1.01 {
                                    panOffset = .zero
                                    lastPanOffset = .zero
                                }
                            }
                            .onEnded { _ in
                                baseZoomScale = zoomScale
                                if zoomScale <= 1.01 {
                                    withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                        resetFullScreenTransform()
                                    }
                                }
                            }
                    )
                    .simultaneousGesture(
                        DragGesture(minimumDistance: 8)
                            .onChanged { value in
                                guard zoomScale > 1.01 else { return }
                                panOffset = CGSize(
                                    width: lastPanOffset.width + value.translation.width,
                                    height: lastPanOffset.height + value.translation.height
                                )
                            }
                            .onEnded { _ in
                                lastPanOffset = panOffset
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                            if zoomScale > 1.2 {
                                resetFullScreenTransform()
                            } else {
                                zoomScale = 2.5
                                baseZoomScale = 2.5
                            }
                        }
                    }
            }
            VStack {
                HStack(spacing: 10) {
                    Text("\(image.pixelWidth) × \(image.pixelHeight)\(zoomScale > 1.05 ? " · \(Int((zoomScale * 100).rounded()))%" : "")")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.white.opacity(0.90))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(.ultraThinMaterial, in: Capsule())
                    Spacer()
                    if let onRefine {
                        Button {
                            showFull = false
                            onRefine(image)
                        } label: {
                            Label("以此图继续微调", systemImage: "wand.and.stars")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 12)
                                .frame(minHeight: side)
                                .background(Color.accentColor, in: Capsule())
                                .foregroundStyle(.white)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    Button { showFull = false } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.title2)
                            .foregroundStyle(.white.opacity(0.90))
                            .frame(width: side, height: side)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("关闭全屏看图")
                }
                .padding(.leading, 14)
                .padding(.trailing, 14 + trailingStatusClearance)
                .padding(.top, 12)
                Spacer()
            }
        }
        return zoomable
            #if os(macOS)
            .frame(minWidth: 520, minHeight: 400)
            #endif
            .kownEraseToAnyView()
    }

    private func load() async {
        failed = false
        data = nil
        // 重试几次,给 iCloud 下载占位文件留时间。
        for attempt in 0..<12 {
            let url = ConversationImageStore.url(for: image.fileName)
            if let d = await Task.detached(priority: .utility, operation: {
                ConversationImageStore.loadData(at: url)
            }).value {
                data = d
                return
            }
            // 第一次读会触发下载;之后等一会儿再试。
            try? await Task.sleep(for: .seconds(attempt < 3 ? 0.4 : 1.0))
        }
        failed = true
    }

    static func makeImage(from data: Data) -> Image? {
        #if os(macOS)
        guard let ns = NSImage(data: data) else { return nil }
        return Image(nsImage: ns)
        #else
        guard let ui = UIImage(data: data) else { return nil }
        return Image(uiImage: ui)
        #endif
    }
}

/// 一行水平排列的对话图片缩略图(PromptBubble / 用户气泡里复用)。
struct ConversationImagesRow: View {
    let images: [TurnImage]
    var fillsSingleCardWidth: Bool = false
    var onRefine: ((TurnImage) -> Void)? = nil

    var body: some View {
        if fillsSingleCardWidth && images.count == 1, let only = images.first {
            ConversationImageView(image: only, fillsContainerWidth: true, onRefine: onRefine)
        } else if !images.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(images) { img in
                        ConversationImageView(image: img, onRefine: onRefine)
                    }
                }
            }
        }
    }
}

/// 图像生成对比（画廊盲测工坊 Image Arena）：
/// 多个模型用同一 prompt 并发出图，按模型分组并排展示；
/// 支持：
/// - 盲测遮罩投票（隐藏厂商品牌为画作 A/B/C → 投票选优揭晓并记入偏好）
/// - 双图全屏拉帘滑块对比（Before/After Slider）
/// - 单卡独立进度 / 失败重试 / 「以此图继续微调」
struct GeneratedImageComparison: View {
    /// 渲染顺序的 providerID(uuidString);来自 `Turn.panelOrder`。
    let order: [String]
    /// providerID → provider 快照(取名字 / model 展示)。来自 `Turn.providerSnapshot`。
    let snapshot: [String: ProviderConfig]
    /// providerID → 该模型出的图。
    let imagesByProvider: [String: [TurnImage]]
    /// providerID → 该模型失败原因。
    let errors: [String: String]
    /// 可选：单卡实时状态（并发工坊直播时传入）。
    var cardStates: [String: ImageArenaCardStatus]? = nil
    /// 可选：是否默认开启盲测遮罩。
    var initialBlindMode: Bool = false
    /// 可选：是否已嵌入 Duo 折痕右半屏（463.5pt），此时按半屏宽自动选择 1 列大图或紧凑 2 列。
    var embeddedInHalfPane: Bool = false
    /// 可选：单卡重试回调。
    var onRetryProvider: ((String) -> Void)? = nil
    /// 可选：「以此图继续微调」回调。
    var onRefineImage: ((TurnImage, String) -> Void)? = nil

    @Environment(\.duoLayoutContext) private var duoContext
    @State private var containerWidth: CGFloat = 0
    @State private var blindSession: ImageArenaBlindSession
    @State private var blindMaskActive: Bool
    @State private var showSliderCompare = false
    @State private var refineToast: String?

    init(order: [String],
         snapshot: [String: ProviderConfig],
         imagesByProvider: [String: [TurnImage]],
         errors: [String: String],
         cardStates: [String: ImageArenaCardStatus]? = nil,
         initialBlindMode: Bool = false,
         embeddedInHalfPane: Bool = false,
         onRetryProvider: ((String) -> Void)? = nil,
         onRefineImage: ((TurnImage, String) -> Void)? = nil) {
        self.order = order
        self.snapshot = snapshot
        self.imagesByProvider = imagesByProvider
        self.errors = errors
        self.cardStates = cardStates
        self.initialBlindMode = initialBlindMode
        self.embeddedInHalfPane = embeddedInHalfPane
        self.onRetryProvider = onRetryProvider
        self.onRefineImage = onRefineImage
        _blindSession = State(initialValue: ImageArenaBlindSession(providerIDs: order, shuffle: initialBlindMode))
        _blindMaskActive = State(initialValue: initialBlindMode && order.count >= 2)
    }

    private var gridSpec: ImageArenaDuoLayoutPolicy.GridSpec {
        ImageArenaDuoLayoutPolicy.gridSpec(
            orderCount: renderedOrder.count,
            duoContext: duoContext,
            containerWidth: containerWidth,
            embeddedInHalfPane: embeddedInHalfPane
        )
    }

    private var columns: [GridItem] {
        let spec = gridSpec
        return Array(
            repeating: GridItem(.flexible(), spacing: spec.spacing, alignment: .top),
            count: max(1, spec.columns)
        )
    }

    private var renderedOrder: [String] {
        if blindMaskActive {
            let slotIDs = blindSession.slots.map(\.providerID)
            if slotIDs.count == order.count { return slotIDs }
        }
        return order
    }

    /// 所有已有图片可供拉帘对比的条目。
    private var comparableItems: [ImageCompareEntry] {
        renderedOrder.compactMap { pid in
            guard let first = resolvedImages(for: pid).first else { return nil }
            let label = displayLabel(for: pid)
            return ImageCompareEntry(id: pid, label: label, image: first)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if order.count >= 2 {
                arenaToolbar
            }
            if let toast = refineToast {
                Label(toast, systemImage: "wand.and.stars")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            LazyVGrid(columns: columns, alignment: .leading, spacing: gridSpec.spacing) {
                ForEach(renderedOrder, id: \.self) { pid in
                    card(pid: pid)
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(containerWidth - newWidth) >= 1 {
                containerWidth = newWidth
            }
        }
        .sheet(isPresented: $showSliderCompare) {
            BeforeAfterImageCompareSheet(entries: comparableItems)
        }
    }

    private var arenaToolbar: some View {
        HStack(spacing: 8) {
            Button {
                if blindMaskActive {
                    blindSession.revealWithoutVoting()
                    blindMaskActive = false
                } else {
                    blindSession = ImageArenaBlindSession(providerIDs: order, shuffle: true)
                    blindMaskActive = true
                }
            } label: {
                Label(
                    blindMaskActive && !blindSession.isRevealed ? "揭晓画作身份" : "盲测遮罩",
                    systemImage: blindMaskActive && !blindSession.isRevealed ? "eye.fill" : "eye.slash.fill"
                )
                .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            if comparableItems.count >= 2 {
                Button {
                    showSliderCompare = true
                } label: {
                    Label("拉帘对比", systemImage: "slider.horizontal.below.square.and.square.filled")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            if let winnerID = blindSession.winnerProviderID,
               let cfg = snapshot[winnerID] {
                Label("已投票：\(cfg.displayName) 胜出", systemImage: "trophy.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.orange.opacity(0.12), in: Capsule())
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func card(pid: String) -> some View {
        let cfg = snapshot[pid]
        let isMasked = blindMaskActive && !blindSession.isRevealed
        let isWinner = blindSession.winnerProviderID == pid
        let imgs = resolvedImages(for: pid)
        let err = resolvedError(for: pid)
        let isGenerating: Bool = {
            if case .generating = cardStates?[pid] { return true }
            if case .queued = cardStates?[pid] { return true }
            return false
        }()

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: isWinner ? "trophy.fill" : "photo.artframe")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isWinner ? .orange : .secondary)
                Text(displayLabel(for: pid))
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                if !isMasked, let model = cfg?.model, !model.isEmpty {
                    Text(model)
                        .font(.system(.caption2, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if case .succeeded(_, let elapsed) = cardStates?[pid] {
                    Text(String(format: "%.1fs", elapsed))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if isGenerating {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("并发出图中…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity, minHeight: 110, alignment: .center)
                .background(Color.secondary.opacity(0.06),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else if !imgs.isEmpty {
                ConversationImagesRow(images: imgs, fillsSingleCardWidth: true) { img in
                    triggerRefine(img, pid: pid)
                }
                HStack(spacing: 8) {
                    if let first = imgs.first {
                        Text("\(first.pixelWidth)×\(first.pixelHeight)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    if isMasked {
                        Button {
                            castBlindVote(for: pid)
                        } label: {
                            Label("投票选优", systemImage: "hand.thumbsup.fill")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    if let first = imgs.first {
                        Button {
                            triggerRefine(first, pid: pid)
                        } label: {
                            Label("以此图微调", systemImage: "wand.and.stars")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
            } else if let err {
                VStack(alignment: .leading, spacing: 6) {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if let onRetryProvider {
                        Button {
                            onRetryProvider(pid)
                        } label: {
                            Label("重试此模型", systemImage: "arrow.clockwise")
                                .font(.caption2.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }
                }
                .padding(8)
                .background(Color.red.opacity(0.07),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            } else {
                Text("(无图片)")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.45),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(isWinner ? Color.orange.opacity(0.75) : Color.primary.opacity(0.10),
                              lineWidth: isWinner ? 2 : 1)
        }
    }

    private func displayLabel(for pid: String) -> String {
        if blindMaskActive && !blindSession.isRevealed {
            return blindSession.slot(for: pid)?.anonymousTitle ?? "画作"
        }
        return snapshot[pid]?.displayName ?? "模型"
    }

    private func resolvedImages(for pid: String) -> [TurnImage] {
        if let stateImgs = cardStates?[pid]?.images, !stateImgs.isEmpty {
            return stateImgs
        }
        return imagesByProvider[pid] ?? []
    }

    private func resolvedError(for pid: String) -> String? {
        cardStates?[pid]?.errorMessage ?? errors[pid]
    }

    private func castBlindVote(for pid: String) {
        guard let outcome = blindSession.vote(providerID: pid) else { return }
        if let winnerCfg = snapshot[outcome.winnerProviderID] {
            let winnerKey = PreferenceProfileStore.key(providerKind: winnerCfg.kind, model: winnerCfg.model)
            for loserID in outcome.loserProviderIDs {
                guard let loserCfg = snapshot[loserID] else { continue }
                let loserKey = PreferenceProfileStore.key(providerKind: loserCfg.kind, model: loserCfg.model)
                PreferenceProfileStore.shared.recordVote(
                    winnerKey: winnerKey,
                    loserKey: loserKey,
                    category: .writing
                )
            }
        }
    }

    private func triggerRefine(_ image: TurnImage, pid: String) {
        let label = displayLabel(for: pid)
        if let onRefineImage {
            onRefineImage(image, label)
        } else {
            let ok = ImageArenaCoordinator.shared.stageForRefinement(turnImage: image, sourceLabel: label)
            refineToast = ok ? "已载入「\(label)」作为图生图微调参考图" : "参考图尚未加载完成，请稍后重试"
        }
    }
}

// MARK: - 双图全屏拉帘滑块对比（Before/After Slider）

struct ImageCompareEntry: Identifiable, Equatable {
    let id: String
    let label: String
    let image: TurnImage
}

/// 全屏拉帘滑块对比视图：拖拽中间分割线即时对比两张画作的细节、构图与光影。
struct BeforeAfterImageCompareSheet: View {
    let entries: [ImageCompareEntry]
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var viewportMetrics

    @State private var leftIndex = 0
    @State private var rightIndex = 1
    @State private var splitRatio: CGFloat = 0.5
    @State private var hasAppliedInitialRatio = false
    @State private var leftData: Data?
    @State private var rightData: Data?

    private var trailingStatusClearance: CGFloat {
        AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
            windowSize: viewportMetrics.size,
            safeArea: viewportMetrics.safeAreaTrailing
        )
    }

    private var safeLeft: ImageCompareEntry? {
        entries.indices.contains(leftIndex) ? entries[leftIndex] : entries.first
    }

    private var safeRight: ImageCompareEntry? {
        if entries.indices.contains(rightIndex) { return entries[rightIndex] }
        return entries.count > 1 ? entries[1] : entries.first
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            GeometryReader { geo in
                let width = max(geo.size.width, 1)
                let dividerX = width * splitRatio
                ZStack {
                    Color.black
                    if let rightData, let rImg = ConversationImageView.makeImage(from: rightData) {
                        rImg.resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: geo.size.width, height: geo.size.height)
                    }
                    if let leftData, let lImg = ConversationImageView.makeImage(from: leftData) {
                        lImg.resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: geo.size.width, height: geo.size.height)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: dividerX)
                            }
                    }

                    // 拉帘竖线与拖拽手柄
                    Rectangle()
                        .fill(Color.white.opacity(0.9))
                        .frame(width: 2, height: geo.size.height)
                        .position(x: dividerX, y: geo.size.height / 2)
                        .shadow(color: .black.opacity(0.5), radius: 3)

                    ZStack {
                        Circle()
                            .fill(Color.white)
                            .frame(width: 34, height: 34)
                            .overlay {
                                Image(systemName: "arrow.left.and.right")
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(.black)
                            }
                            .shadow(color: .black.opacity(0.35), radius: 5)
                    }
                    .frame(width: 44, height: 44)
                    .contentShape(Circle())
                    .position(x: dividerX, y: geo.size.height / 2)

                    // 左右角标
                    VStack {
                        HStack {
                            if let safeLeft {
                                badge(safeLeft.label)
                            }
                            Spacer()
                            if let safeRight {
                                badge(safeRight.label)
                            }
                        }
                        .padding(14)
                        Spacer()
                    }
                }
                .contentShape(Rectangle())
                // 轻点直接定位分割线；水平主导拖拽（≥ 10pt）才拉帘，纵向下拉仍可关闭 Sheet。
                .onTapGesture { location in
                    splitRatio = min(max(location.x / width, 0.05), 0.95)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: ScrollFriendlyDragPolicy.minimumDistance)
                        .onChanged { value in
                            guard ScrollFriendlyDragPolicy.isHorizontallyDominant(value.translation) else { return }
                            splitRatio = min(max(value.location.x / width, 0.05), 0.95)
                        }
                )
            }
        }
        #if os(macOS)
        .frame(minWidth: 700, minHeight: 520)
        #endif
        .onAppear {
            if !hasAppliedInitialRatio {
                hasAppliedInitialRatio = true
                splitRatio = ImageArenaDuoLayoutPolicy.initialCompareSplitRatio(
                    hasVerticalHinge: duoContext.hasVerticalHinge
                )
            }
        }
        .task(id: "\(safeLeft?.image.fileName ?? "")|\(safeRight?.image.fileName ?? "")") {
            await loadBoth()
        }
    }

    private var topBar: some View {
        let side = iPhoneDuoChromeMetrics.headerButtonSide
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 12) {
                Text("双图拉帘对比")
                    .font(.headline)
                    .lineLimit(1)
                if entries.count > 2 {
                    comparePickers
                }
                Spacer(minLength: 8)
                compareTrailingControls(buttonMinHeight: side)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Text("双图拉帘对比")
                        .font(.headline)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    compareTrailingControls(buttonMinHeight: side)
                }
                if entries.count > 2 {
                    comparePickers
                }
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, 16 + trailingStatusClearance)
        .padding(.vertical, 10)
    }

    private var comparePickers: some View {
        HStack(spacing: 6) {
            Picker("左图", selection: $leftIndex) {
                ForEach(entries.indices, id: \.self) { i in
                    Text(entries[i].label).tag(i)
                }
            }
            .labelsHidden()
            Text("vs")
                .font(.caption)
                .foregroundStyle(.secondary)
            Picker("右图", selection: $rightIndex) {
                ForEach(entries.indices, id: \.self) { i in
                    Text(entries[i].label).tag(i)
                }
            }
            .labelsHidden()
        }
    }

    private func compareTrailingControls(buttonMinHeight: CGFloat) -> some View {
        HStack(spacing: 10) {
            Text("\(Int((splitRatio * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: buttonMinHeight)
                    .background(Color.accentColor, in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("完成双图拉帘对比")
        }
    }

    private func badge(_ text: String) -> some View {
        Text(text)
            .font(.caption.weight(.bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(.black.opacity(0.6), in: Capsule())
    }

    private func loadBoth() async {
        let leftFile = safeLeft?.image.fileName
        let rightFile = safeRight?.image.fileName
        if let leftFile {
            let url = ConversationImageStore.url(for: leftFile)
            leftData = await Task.detached(priority: .utility) {
                ConversationImageStore.loadData(at: url)
            }.value
        }
        if let rightFile {
            let url = ConversationImageStore.url(for: rightFile)
            rightData = await Task.detached(priority: .utility) {
                ConversationImageStore.loadData(at: url)
            }.value
        }
    }
}

// MARK: - 画廊盲测工坊工作台（Image Arena Studio）

/// 独立可弹出的多模型生图 / 图生图画廊盲测工坊视图。
struct ImageArenaStudioSheet: View {
    let viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var promptText = ""

    private var arena: ImageArenaCoordinator { viewModel.imageArena }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("画廊盲测工坊", systemImage: "photo.stack.fill")
                    .font(.headline)
                Spacer()
                Button("关闭") { dismiss() }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            // 画幅比例 + 盲测模式开关
            HStack(spacing: 10) {
                Picker("画幅", selection: Binding(
                    get: { arena.aspectRatio },
                    set: { arena.aspectRatio = $0 }
                )) {
                    ForEach(ImageAspectRatio.allCases) { ratio in
                        Text(ratio.displayName).tag(ratio)
                    }
                }
                .pickerStyle(.segmented)

                Toggle("盲测遮罩", isOn: Binding(
                    get: { arena.blindModeEnabled },
                    set: { arena.blindModeEnabled = $0 }
                ))
                .toggleStyle(.switch)
                .controlSize(.small)
            }

            // 生图模型阵容勾选条
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    let selectedIDs = Set(arena.resolvedLineup(from: viewModel.providers).map(\.id))
                    ForEach(viewModel.imageArenaCandidateProviders) { cfg in
                        let isSelected = selectedIDs.contains(cfg.id)
                        let isImageModel = ImageArenaModelFilter.isLikelyImageCapable(cfg)
                        Button {
                            arena.toggleProviderSelection(cfg.id, allProviders: viewModel.providers)
                        } label: {
                            HStack(spacing: 4) {
                                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                Text(cfg.displayName)
                                if !isImageModel {
                                    Text("文本模型")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            .font(.caption.weight(.medium))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(
                                isSelected ? Color.accentColor.opacity(0.16) : Color.platformControlBackground,
                                in: Capsule()
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 图生图参考图提示条
            if let refLabel = arena.referenceSourceLabel {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.stars")
                        .foregroundStyle(.purple)
                    Text("图生图微调参考：\(refLabel)")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Button("清除参考图") { arena.clearReferenceImage() }
                        .font(.caption)
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                }
                .padding(8)
                .background(Color.purple.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            // 提示词输入 + 并发出图按钮
            HStack(spacing: 10) {
                TextField(
                    arena.referenceImage == nil ? "描述你想生成的画面…" : "输入微调指令（例如：改成黄昏暖色调、增加电影感景深）…",
                    text: $promptText
                )
                .textFieldStyle(.roundedBorder)
                Button {
                    let trimmed = promptText.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !trimmed.isEmpty else { return }
                    viewModel.runImageArena(prompt: trimmed)
                } label: {
                    if arena.isRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Label("并发出图", systemImage: "sparkles")
                    }
                }
                .buttonStyle(.borderedProminent)
                .disabled(promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || arena.isRunning)
            }

            Divider()

            ScrollView {
                if arena.cardOrder.isEmpty {
                    Text("选择生图模型阵容并输入提示词，即可并发生成画作、盲测投票与双图拉帘对比。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.vertical, 24)
                } else {
                    GeneratedImageComparison(
                        order: arena.cardOrder,
                        snapshot: arena.cardSnapshots,
                        imagesByProvider: [:],
                        errors: [:],
                        cardStates: arena.cardStates,
                        initialBlindMode: arena.blindModeEnabled,
                        onRetryProvider: { pid in viewModel.retryImageArenaCard(providerID: pid) },
                        onRefineImage: { img, label in
                            _ = viewModel.refineGeneratedImage(img, sourceLabel: label)
                        }
                    )
                }
            }
        }
        .padding(18)
        #if os(macOS)
        .frame(minWidth: 740, minHeight: 540)
        #endif
    }
}
