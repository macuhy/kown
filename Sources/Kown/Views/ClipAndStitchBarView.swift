import SwiftUI

/// Compare / Council 历史轮次的视图切换模式:标准原卡 / 差异洞察 / 摘录拼装。
enum TurnComparisonViewMode: String, CaseIterable, Hashable {
    case standard
    case diffInsights
    case clipAndStitch

    var title: String {
        switch self {
        case .standard:      return "标准卡片"
        case .diffInsights:  return "差异洞察"
        case .clipAndStitch: return "摘录拼装"
        }
    }

    var systemImage: String {
        switch self {
        case .standard:      return "rectangle.split.2x1"
        case .diffInsights:  return "sparkles.rectangle.stack"
        case .clipAndStitch: return "scissors.badge.ellipsis"
        }
    }
}

/// 轮次顶部的「标准卡片 / 差异洞察 / 摘录拼装」分段切换条(Compare & Council 共用)。
struct TurnDiffModePicker: View {
    @Binding var mode: TurnComparisonViewMode
    let clipCount: Int
    let tint: Color

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(TurnComparisonViewMode.allCases, id: \.self) { item in
                    let selected = mode == item
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) { mode = item }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: item.systemImage)
                                .font(.caption2.weight(.bold))
                            Text(item.title)
                                .font(.caption2.weight(.bold))
                            if item == .clipAndStitch, clipCount > 0 {
                                Text("\(clipCount)")
                                    .font(.caption2.weight(.heavy).monospacedDigit())
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        selected ? Color.white.opacity(0.24) : tint.opacity(0.18),
                                        in: Capsule()
                                    )
                            }
                        }
                        .foregroundStyle(selected ? Color.white : .secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(minHeight: TapTarget.chipHeight)
                        .background {
                            if selected {
                                Capsule().fill(tint)
                            }
                        }
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(3)
            .background(Color.secondary.opacity(0.10), in: Capsule())
        }
    }
}

/// 回答语义级差异洞察 + 摘录勾选工作区(Compare & Council 共用)。
struct TurnDiffAndClipWorkspace: View {
    @Bindable var viewModel: AppViewModel
    let turn: Turn
    let mode: TurnComparisonViewMode
    let maxModels: Int?
    let tint: Color

    @State private var filterKind: AnswerDiffEngine.SegmentKind? = nil
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    /// 7.6" 书本展开态：≥ 2 模型组时启用 2 列折痕对齐对照。
    static func usesTwoColumnComparisonGrid(
        duoContext: iPhoneDuoLayoutContext,
        groupCount: Int,
        availableWidth: CGFloat
    ) -> Bool {
        guard duoContext.hasVerticalHinge, groupCount >= 2 else { return false }
        return availableWidth <= 0 || availableWidth >= 560
    }

    private var modelAnswers: [AnswerDiffEngine.ModelAnswer] {
        let configs = maxModels.map { Array(turn.orderedPanelConfigs.prefix($0)) } ?? turn.orderedPanelConfigs
        return configs.compactMap { cfg in
            let key = cfg.id.uuidString
            let text = (turn.responses[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { return nil }
            return AnswerDiffEngine.ModelAnswer(id: key, name: cfg.displayName, text: text)
        }
    }

    var body: some View {
        let analysis = AnswerDiffEngine.analyze(modelAnswers)
        VStack(alignment: .leading, spacing: 12) {
            if mode == .diffInsights {
                diffSummaryHeader(analysis)
            } else {
                clipInstructionHeader
            }

            if analysis.groups.isEmpty {
                Text("当前轮次暂无可分析的多模型回答。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if Self.usesTwoColumnComparisonGrid(
                duoContext: duoContext,
                groupCount: analysis.groups.count,
                availableWidth: chatColumnWidth
            ) {
                AdaptivePanelGrid(
                    minColumnWidth: 420,
                    dualColumnThreshold: 560,
                    spacing: 12,
                    count: analysis.groups.count
                ) {
                    ForEach(analysis.groups) { group in
                        modelGroupCard(group)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(analysis.groups) { group in
                        modelGroupCard(group)
                    }
                }
            }

            ClipAndStitchBarView(viewModel: viewModel, turnID: turn.id, tint: tint)
        }
    }

    private func diffSummaryHeader(_ analysis: AnswerDiffEngine.AnalysisResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("语义差异高亮", systemImage: "sparkles.rectangle.stack")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Spacer(minLength: 4)
                Text("共 \(analysis.totalSegments) 段")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    filterPill(title: "全部 (\(analysis.totalSegments))", kind: nil, color: tint)
                    filterPill(title: "多数共识 (\(analysis.consensusCount))", kind: .consensus, color: kindColor(.consensus))
                    filterPill(title: "独家补充 (\(analysis.uniqueCount))", kind: .unique, color: kindColor(.unique))
                    filterPill(title: "潜在冲突 (\(analysis.conflictCount))", kind: .conflict, color: kindColor(.conflict))
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        }
    }

    private var clipInstructionHeader: some View {
        HStack(spacing: 8) {
            Image(systemName: "scissors")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text("勾选不同模型回答中满意的段落或代码块加入下方摘录篮，支持排序、直接拼接或 AI 锁定润色。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }

    private func filterPill(title: String, kind: AnswerDiffEngine.SegmentKind?, color: Color) -> some View {
        let selected = filterKind == kind
        return Button {
            withAnimation(.easeInOut(duration: 0.14)) { filterKind = kind }
        } label: {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(selected ? Color.white : color)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .frame(minHeight: TapTarget.chipHeight)
                .background(selected ? color : color.opacity(0.12), in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func modelGroupCard(_ group: AnswerDiffEngine.ModelSegmentGroup) -> some View {
        let visibleSegments = group.segments.filter { seg in
            guard mode == .diffInsights, let filterKind else { return true }
            return seg.kind == filterKind
        }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text(group.modelName)
                    .font(.caption.weight(.heavy))
                    .foregroundStyle(.primary)
                Text("\(visibleSegments.count) 段")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            if visibleSegments.isEmpty {
                Text("当前筛选条件下该模型无对应片段。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .padding(.vertical, 4)
            } else {
                ForEach(visibleSegments) { seg in
                    segmentRow(seg)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private func segmentRow(_ seg: AnswerDiffEngine.AnnotatedSegment) -> some View {
        let clipped = viewModel.isClipped(segmentID: seg.id, in: turn.id)
        let color = kindColor(seg.kind)

        return HStack(alignment: .top, spacing: 10) {
            // 左侧色条(差异洞察按共识/独家/冲突着色;摘录模式下选中即高亮)。
            RoundedRectangle(cornerRadius: 2, style: .continuous)
                .fill(clipped ? tint : color)
                .frame(width: 3.5)

            VStack(alignment: .leading, spacing: 6) {
                let badges = HStack(spacing: 6) {
                    Label(seg.kind.label, systemImage: kindIcon(seg.kind))
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(color)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(color.opacity(0.13), in: Capsule())
                        .fixedSize()

                    if seg.isCodeBlock {
                        Label("代码块", systemImage: "chevron.left.forwardslash.chevron.right")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.10), in: Capsule())
                            .fixedSize()
                    }
                }

                let clipButton = Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        viewModel.toggleClip(segment: seg, in: turn.id)
                    }
                } label: {
                    Label(clipped ? "已摘录" : "加入摘录",
                          systemImage: clipped ? "checkmark.circle.fill" : "plus.circle")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(clipped ? Color.white : tint)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .frame(minHeight: TapTarget.chipHeight)
                        .background(clipped ? tint : tint.opacity(0.12), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .fixedSize()

                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        badges
                        Spacer(minLength: 4)
                        clipButton
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        badges
                        clipButton
                    }
                }

                if seg.isCodeBlock {
                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(seg.text)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(.primary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(8)
                    .background(Color.platformTextBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                } else {
                    Text(seg.text)
                        .font(.callout)
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if mode == .diffInsights, !seg.detailNote.isEmpty {
                    Text(seg.detailNote)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            (clipped ? tint.opacity(0.08) : color.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(clipped ? tint.opacity(0.40) : color.opacity(0.18), lineWidth: clipped ? 1.2 : 0.8)
        }
    }

    private func kindColor(_ kind: AnswerDiffEngine.SegmentKind) -> Color {
        switch kind {
        case .consensus: return Color(red: 0.16, green: 0.62, blue: 0.40)
        case .unique:    return Color(red: 0.20, green: 0.50, blue: 0.88)
        case .conflict:  return Color(red: 0.88, green: 0.46, blue: 0.14)
        }
    }

    private func kindIcon(_ kind: AnswerDiffEngine.SegmentKind) -> String {
        switch kind {
        case .consensus: return "checkmark.seal.fill"
        case .unique:    return "sparkle"
        case .conflict:  return "exclamationmark.triangle.fill"
        }
    }
}

/// 人机协同「摘录拼装终稿（Clip & Stitch）」交互篮与润色终稿展示卡。
/// 摘录篮「撤销上一次移除」的内存快照（不落盘）。
struct ClipRemovalSnapshot: Equatable, Sendable {
    let clip: ClippedSnippet
    let index: Int
    let turnID: UUID

    /// 轻提示条自动消失时长。
    static let undoWindowSeconds: Double = 6

    /// 把快照里的摘录按原位置插回列表；已存在同 ID 时不重复插入（纯函数，便于单测）。
    func restoring(into list: [ClippedSnippet]) -> [ClippedSnippet] {
        guard !list.contains(where: { $0.id == clip.id }) else { return list }
        var next = list
        next.insert(clip, at: min(max(0, index), next.count))
        return next
    }
}

/// 摘录拼接实时预览与统计构建器（纯函数，便于单测验证拼接排序、来源归属与字数统计）。
enum ClipStitchPreviewBuilder {
    struct PreviewStats: Equatable, Sendable {
        let clipCount: Int
        let uniqueModelCount: Int
        let totalChars: Int
        let codeBlockCount: Int
    }

    nonisolated static func stats(for clips: [ClippedSnippet]) -> PreviewStats {
        let uniqueModels = Set(clips.map(\.modelName)).count
        let totalChars = clips.reduce(0) { $0 + $1.text.count }
        let codeBlocks = clips.filter(\.isCodeBlock).count
        return PreviewStats(
            clipCount: clips.count,
            uniqueModelCount: uniqueModels,
            totalChars: totalChars,
            codeBlockCount: codeBlocks
        )
    }

    /// 将摘录篮按当前顺序拼接成可读 Markdown 预览（支持可选模型归属标题与序号）。
    nonisolated static func composeMarkdown(
        clips: [ClippedSnippet],
        includeModelHeaders: Bool = true,
        includeNumbering: Bool = true
    ) -> String {
        guard !clips.isEmpty else { return "" }
        return clips.enumerated().map { idx, clip in
            let body: String
            if clip.isCodeBlock, !clip.text.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("```") {
                body = "```\n\(clip.text)\n```"
            } else {
                body = clip.text
            }
            guard includeModelHeaders else { return body }
            let prefix = includeNumbering ? "\(idx + 1). " : ""
            return "### \(prefix)\(clip.modelName)\n\n\(body)"
        }.joined(separator: "\n\n")
    }
}

/// 摘录行操作按钮布局：删除按钮与上下移动按钮之间拉开间距，防单手误删。
enum ClipRowActionLayout {
    /// 上移 / 下移按钮之间的间距。
    static let moveButtonSpacing: CGFloat = 4
    /// 删除按钮与移动按钮组之间的防误触间距。
    static let removeButtonSeparation: CGFloat = 14
}

struct ClipAndStitchBarView: View {
    @Bindable var viewModel: AppViewModel
    let turnID: UUID
    var tint: Color = Color(red: 0.20, green: 0.56, blue: 0.78)

    @State private var expanded = true
    @State private var showStitchPreview = false
    @State private var includeModelHeaders = true
    @State private var copiedDirect = false
    @State private var copiedStitched = false
    @State private var sentToComposer = false
    /// 最近一次移除的摘录快照，用于「撤销」。
    @State private var lastRemoval: ClipRemovalSnapshot?

    var body: some View {
        let clips = viewModel.clips(for: turnID)
        let isStitching = viewModel.isStitchingClips(turnID: turnID)
        let stitched = viewModel.stitchedDraft(for: turnID)
        let stitchError = viewModel.stitchError(for: turnID)

        if !clips.isEmpty || stitched != nil || stitchError != nil || lastRemoval != nil {
            let clipStats = ClipStitchPreviewBuilder.stats(for: clips)
            VStack(alignment: .leading, spacing: 10) {
                header(stats: clipStats)

                if let lastRemoval {
                    undoRemovalToast(lastRemoval)
                }

                if expanded {
                    if !clips.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(clips.enumerated()), id: \.element.id) { idx, clip in
                                clipRow(index: idx, total: clips.count, clip: clip)
                            }
                        }

                        if showStitchPreview {
                            liveStitchPreviewCard(clips: clips)
                        }

                        actionRow(clips: clips, isStitching: isStitching)
                    }

                    if let stitchError {
                        Label(stitchError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    if let stitched {
                        stitchedResultCard(stitched)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.regularMaterial)
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(LinearGradient(colors: [tint.opacity(0.10), .clear],
                                             startPoint: .topLeading, endPoint: .bottomTrailing))
                }
            )
            .overlay {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(tint.opacity(0.28), lineWidth: 1)
            }
        }
    }

    /// 移除前先拍内存快照，随后弹出「撤销上一次移除」轻提示条，超时自动消失。
    private func removeClipWithUndo(_ clip: ClippedSnippet, at index: Int) {
        let snapshot = ClipRemovalSnapshot(clip: clip, index: index, turnID: turnID)
        lastRemoval = snapshot
        viewModel.removeClip(id: clip.id, in: turnID)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(ClipRemovalSnapshot.undoWindowSeconds))
            if lastRemoval == snapshot {
                withAnimation(.easeInOut(duration: 0.18)) { lastRemoval = nil }
            }
        }
    }

    private func undoLastRemoval() {
        guard let snapshot = lastRemoval else { return }
        let store = MoAAndStitchStore.shared
        store.clipsByTurn[snapshot.turnID] = snapshot.restoring(into: store.clipsByTurn[snapshot.turnID] ?? [])
        store.persist()
        lastRemoval = nil
    }

    private func undoRemovalToast(_ snapshot: ClipRemovalSnapshot) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "trash")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
            Text("已移除「\(snapshot.clip.modelName)」的摘录")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 6)
            Button {
                withAnimation(.easeInOut(duration: 0.16)) { undoLastRemoval() }
            } label: {
                Label("撤销", systemImage: "arrow.uturn.backward")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 10)
                    .frame(minHeight: TapTarget.iconSide)
                    .background(tint.opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("撤销上一次移除")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .transition(.opacity.combined(with: .move(edge: .top)))
    }

    private func header(stats: ClipStitchPreviewBuilder.PreviewStats) -> some View {
        let titleButton = Button {
            withAnimation(.easeInOut(duration: 0.16)) { expanded.toggle() }
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "scissors.badge.ellipsis")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text("摘录拼装篮 (\(stats.clipCount))")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                if stats.clipCount > 0 {
                    Text("\(stats.uniqueModelCount) 家 · \(stats.totalChars) 字")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Image(systemName: expanded ? "chevron.up" : "chevron.down")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(expanded ? "收起摘录拼装篮，共 \(stats.clipCount) 条" : "展开摘录拼装篮，共 \(stats.clipCount) 条")

        let trailingControls = HStack(spacing: 8) {
            if stats.clipCount > 0 {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) {
                        if !expanded { expanded = true }
                        showStitchPreview.toggle()
                    }
                } label: {
                    Label(showStitchPreview ? "收起预览" : "预览拼接", systemImage: showStitchPreview ? "eye.slash" : "eye")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(showStitchPreview ? Color.white : tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3.5)
                        .background(showStitchPreview ? tint : tint.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showStitchPreview ? "收起摘录拼接预览" : "展开摘录拼接实时预览")

                Button("清空") {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        showStitchPreview = false
                        viewModel.clearClips(for: turnID)
                    }
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
                .buttonStyle(.plain)
                .accessibilityLabel("清空全部摘录")
            }
        }

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                titleButton
                Spacer(minLength: 4)
                trailingControls
            }
            VStack(alignment: .leading, spacing: 6) {
                titleButton
                trailingControls
            }
        }
    }

    private func liveStitchPreviewCard(clips: [ClippedSnippet]) -> some View {
        let composed = ClipStitchPreviewBuilder.composeMarkdown(
            clips: clips,
            includeModelHeaders: includeModelHeaders
        )
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Label("实时拼接预览", systemImage: "doc.text.magnifyingglass")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
                Spacer(minLength: 4)
                Button {
                    withAnimation(.easeInOut(duration: 0.14)) { includeModelHeaders.toggle() }
                } label: {
                    Label(includeModelHeaders ? "含来源标题" : "纯正文拼接", systemImage: includeModelHeaders ? "tag.fill" : "tag")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(includeModelHeaders ? tint : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((includeModelHeaders ? tint : Color.secondary).opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
            ScrollView {
                Text(composed)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 160)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformTextBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        }
    }

    private func clipRow(index: Int, total: Int, clip: ClippedSnippet) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text("\(index + 1)")
                .font(.caption2.weight(.heavy).monospacedDigit())
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(tint, in: Circle())

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(clip.modelName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                    if clip.isCodeBlock {
                        Text("代码块")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                    }
                }
                Text(clip.text)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack(spacing: ClipRowActionLayout.moveButtonSpacing) {
                if total >= 3 && index >= 2 {
                    Button {
                        withAnimation(.easeInOut(duration: 0.14)) {
                            for step in stride(from: index, through: 1, by: -1) {
                                viewModel.moveClip(in: turnID, from: step, offset: -1)
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.to.line")
                            .font(.caption2.weight(.bold))
                            .frame(width: 24, height: 24)
                            .background(tint.opacity(0.12), in: Circle())
                            .foregroundStyle(tint)
                            .frame(minWidth: TapTarget.iconSide, minHeight: TapTarget.iconSide)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .help("置顶此摘录")
                    .accessibilityLabel("置顶摘录")
                }

                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        viewModel.moveClip(in: turnID, from: index, offset: -1)
                    }
                } label: {
                    Image(systemName: "arrow.up")
                        .font(.caption2.weight(.bold))
                        .frame(width: 24, height: 24)
                        .background(Color.secondary.opacity(0.10), in: Circle())
                        .frame(minWidth: TapTarget.iconSide, minHeight: TapTarget.iconSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(index == 0)
                .opacity(index == 0 ? 0.35 : 1)
                .accessibilityLabel("上移摘录")

                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        viewModel.moveClip(in: turnID, from: index, offset: 1)
                    }
                } label: {
                    Image(systemName: "arrow.down")
                        .font(.caption2.weight(.bold))
                        .frame(width: 24, height: 24)
                        .background(Color.secondary.opacity(0.10), in: Circle())
                        .frame(minWidth: TapTarget.iconSide, minHeight: TapTarget.iconSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(index == total - 1)
                .opacity(index == total - 1 ? 0.35 : 1)
                .accessibilityLabel("下移摘录")

                Button {
                    withAnimation(.easeInOut(duration: 0.14)) {
                        removeClipWithUndo(clip, at: index)
                    }
                } label: {
                    Image(systemName: "xmark")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .frame(width: 24, height: 24)
                        .background(Color.secondary.opacity(0.10), in: Circle())
                        .frame(minWidth: TapTarget.iconSide, minHeight: TapTarget.iconSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .padding(.leading, ClipRowActionLayout.removeButtonSeparation)
                .accessibilityLabel("移除摘录")
            }
        }
        .padding(9)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func actionRow(clips: [ClippedSnippet], isStitching: Bool) -> some View {
        let clipCount = clips.count
        return WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
            Button {
                let merged = includeModelHeaders
                    ? viewModel.directStitchedMarkdown(for: turnID)
                    : ClipStitchPreviewBuilder.composeMarkdown(clips: clips, includeModelHeaders: false)
                Platform.copyText(merged)
                withAnimation(.easeInOut(duration: 0.16)) { copiedDirect = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation(.easeInOut(duration: 0.16)) { copiedDirect = false }
                }
            } label: {
                Label(copiedDirect ? "已拼接复制" : "直接拼接复制",
                      systemImage: copiedDirect ? "checkmark" : "doc.on.doc")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(copiedDirect ? .green : tint)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background((copiedDirect ? Color.green : tint).opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(clipCount == 0)

            Button {
                let merged = ClipStitchPreviewBuilder.composeMarkdown(
                    clips: clips,
                    includeModelHeaders: includeModelHeaders
                )
                QuoteReplyCenter.shared.prefill(merged)
                withAnimation(.easeInOut(duration: 0.16)) { sentToComposer = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation(.easeInOut(duration: 0.16)) { sentToComposer = false }
                }
            } label: {
                Label(sentToComposer ? "已送入输入框" : "送入输入框",
                      systemImage: sentToComposer ? "checkmark.circle.fill" : "text.insert")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(sentToComposer ? .green : .secondary)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background((sentToComposer ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(clipCount == 0)
            .accessibilityLabel("将拼接结果送入输入框继续编辑")

            Button {
                viewModel.stitchClipsWithAI(turnID: turnID)
            } label: {
                HStack(spacing: 6) {
                    if isStitching {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "wand.and.stars")
                            .font(.caption.weight(.bold))
                    }
                    Text(isStitching ? "AI 锁定润色中…" : "锁定核心内容 AI 润色终稿")
                        .font(.caption.weight(.bold))
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .frame(minHeight: TapTarget.chipHeight)
                .background(tint, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isStitching || clipCount == 0)
        }
    }

    private func stitchedResultCard(_ result: StitchedDraftResult) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Label("AI 润色拼装终稿 · \(result.clipCount) 条摘录", systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(red: 0.16, green: 0.62, blue: 0.42))
                Spacer(minLength: 4)
                Text(result.providerLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Button {
                    Platform.copyText(result.text)
                    withAnimation(.easeInOut(duration: 0.16)) { copiedStitched = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation(.easeInOut(duration: 0.16)) { copiedStitched = false }
                    }
                } label: {
                    Label(copiedStitched ? "已复制" : "复制", systemImage: copiedStitched ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(copiedStitched ? .green : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background((copiedStitched ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if !result.rationale.isEmpty {
                Text(result.rationale)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            MarkdownText(text: result.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformTextBackground.opacity(0.50), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(red: 0.16, green: 0.62, blue: 0.42).opacity(0.24), lineWidth: 1)
        }
    }
}

/// Council 模式的「交叉审稿精炼（MoA）」一键触发按钮与结果展示卡。
struct MoACrossReviewSection: View {
    @Bindable var viewModel: AppViewModel
    let turn: Turn

    private var tint: Color { Color(red: 0.34, green: 0.46, blue: 0.90) }

    var body: some View {
        let isRunning = viewModel.isRunningMoACrossReview(turnID: turn.id)
        let result = viewModel.moaCrossReviewResult(for: turn.id)
        let error = viewModel.moaCrossReviewError(for: turn.id)

        VStack(alignment: .leading, spacing: 8) {
            if let result {
                MoACrossReviewCard(result: result, tint: tint)
            }
            if let error {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                viewModel.runCouncilCrossReviewMoA(turnID: turn.id)
            } label: {
                HStack(spacing: 6) {
                    if isRunning {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    }
                    Text(isRunning ? "Layer 2 匿名交叉审稿中…" : (result == nil ? "交叉审稿精炼（MoA）" : "重新交叉审稿精炼"))
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(minHeight: TapTarget.chipHeight)
                .background(tint.opacity(0.12), in: Capsule())
                .foregroundStyle(tint)
            }
            .buttonStyle(.plain)
            .disabled(isRunning)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct MoACrossReviewCard: View {
    let result: RelayService.MoACrossReviewResult
    let tint: Color

    @State private var showPeerReviews = false
    @State private var revealMapping = false
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text("多层 MoA 匿名交叉审稿终稿")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Spacer(minLength: 4)
                Text("\(result.drafts.count) 初稿 → \(result.peerReviews.count) 审稿")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { revealMapping.toggle() }
                } label: {
                    Label(revealMapping ? "隐藏匿名映射" : "查看 #A/#B/#C 对应模型",
                          systemImage: revealMapping ? "eye.slash" : "eye")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)

                Button {
                    withAnimation(.easeInOut(duration: 0.16)) { showPeerReviews.toggle() }
                } label: {
                    Label(showPeerReviews ? "收起 Layer 2 审稿意见" : "展开 Layer 2 审稿意见 (\(result.peerReviews.count))",
                          systemImage: showPeerReviews ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                }
                .buttonStyle(.plain)

                Spacer(minLength: 4)

                Button {
                    Platform.copyText(result.finalAnswer)
                    withAnimation(.easeInOut(duration: 0.16)) { copied = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        withAnimation(.easeInOut(duration: 0.16)) { copied = false }
                    }
                } label: {
                    Label(copied ? "已复制" : "复制终稿", systemImage: copied ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(copied ? .green : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background((copied ? Color.green : Color.secondary).opacity(0.11), in: Capsule())
                }
                .buttonStyle(.plain)
            }

            if revealMapping {
                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(result.drafts) { item in
                        Text("\(item.label) = \(item.displayName)")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(Color.secondary.opacity(0.09), in: Capsule())
                    }
                }
            }

            if showPeerReviews {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(result.peerReviews) { review in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                Text("审稿人 \(review.reviewerLabel)")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(tint, in: Capsule())
                                Text(review.modelLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            if let err = review.error, review.text.isEmpty {
                                Text("审稿失败: \(err)")
                                    .font(.caption)
                                    .foregroundStyle(.orange)
                            } else {
                                MarkdownText(text: review.text)
                                    .font(.callout)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    }
                }
            }

            if !result.summaryNote.isEmpty {
                Text(result.summaryNote)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(9)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            MarkdownText(text: result.finalAnswer)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                Spacer(minLength: 0)
                Text("聚合精炼 · \(result.aggregatorLabel)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.11), .clear],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.26), lineWidth: 1)
        }
    }
}
