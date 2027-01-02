import SwiftUI

/// Council 投票打分的纯语义排序与对比指标（竞赛排名并列处理、领跑分差、单项最佳高亮与导出文案）。
enum VoteResultsMetrics {
    struct RankedEntry: Identifiable, Equatable, Sendable {
        let id: String
        let name: String
        let rank: Int
        let isTiedForFirst: Bool
        let gapFromLeader: Int
        let score: CouncilVote.Score

        var percentage: Int {
            Int((Double(max(0, min(40, score.total))) / 40.0 * 100.0).rounded())
        }
    }

    struct DimensionLeaders: Equatable, Sendable {
        let accuracy: Int
        let completeness: Int
        let actionability: Int
        let clarity: Int
        let hasSpreadAccuracy: Bool
        let hasSpreadCompleteness: Bool
        let hasSpreadActionability: Bool
        let hasSpreadClarity: Bool
    }

    /// 按总分降序、名称升序确定竞赛名次（同分并列同一名次，例如 38, 38, 34 → #1, #1, #3）。
    nonisolated static func rankedEntries(
        vote: CouncilVote,
        names: [String: String]
    ) -> [RankedEntry] {
        let sorted = vote.scores
            .map { (id: $0.key, name: names[$0.key] ?? "模型", score: $0.value) }
            .sorted { lhs, rhs in
                if lhs.score.total != rhs.score.total {
                    return lhs.score.total > rhs.score.total
                }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
        guard let topTotal = sorted.first?.score.total else { return [] }
        let topCount = sorted.filter { $0.score.total == topTotal }.count

        var result: [RankedEntry] = []
        result.reserveCapacity(sorted.count)
        var currentRank = 1
        for (idx, item) in sorted.enumerated() {
            if idx > 0 && item.score.total < sorted[idx - 1].score.total {
                currentRank = idx + 1
            }
            result.append(
                RankedEntry(
                    id: item.id,
                    name: item.name,
                    rank: currentRank,
                    isTiedForFirst: currentRank == 1 && topCount >= 2,
                    gapFromLeader: topTotal - item.score.total,
                    score: item.score
                )
            )
        }
        return result
    }

    /// 计算各维度最高分与是否存在分差（全员同分时不额外高亮，避免视觉噪音）。
    nonisolated static func dimensionLeaders(in entries: [RankedEntry]) -> DimensionLeaders? {
        guard entries.count >= 2 else { return nil }
        let acc = entries.map(\.score.accuracy)
        let com = entries.map(\.score.completeness)
        let act = entries.map(\.score.actionability)
        let cla = entries.map(\.score.clarity)
        return DimensionLeaders(
            accuracy: acc.max() ?? 0,
            completeness: com.max() ?? 0,
            actionability: act.max() ?? 0,
            clarity: cla.max() ?? 0,
            hasSpreadAccuracy: (acc.max() ?? 0) > (acc.min() ?? 0),
            hasSpreadCompleteness: (com.max() ?? 0) > (com.min() ?? 0),
            hasSpreadActionability: (act.max() ?? 0) > (act.min() ?? 0),
            hasSpreadClarity: (cla.max() ?? 0) > (cla.min() ?? 0)
        )
    }

    /// 生成顶部一句话领先/并列摘要（如 `"Claude 领先 +3 分"` / `"GPT、Claude 并列第 1（36/40）"`）。
    nonisolated static func leadSummary(for entries: [RankedEntry]) -> String? {
        guard entries.count >= 2, let first = entries.first else { return nil }
        let leaders = entries.filter { $0.rank == 1 }
        if leaders.count >= 2 {
            let joined = leaders.prefix(3).map(\.name).joined(separator: "、")
            return "\(joined) 并列第 1（\(first.score.total)/40）"
        }
        if let second = entries.dropFirst().first {
            let margin = first.score.total - second.score.total
            return "\(first.name) 领先 +\(margin) 分"
        }
        return nil
    }

    /// 导出可复制的投票评分报告。
    nonisolated static func exportSummary(vote: CouncilVote, names: [String: String]) -> String {
        let entries = rankedEntries(vote: vote, names: names)
        var lines: [String] = ["【Council 投票打分】"]
        for entry in entries {
            let s = entry.score
            lines.append("#\(entry.rank) \(entry.name)：\(s.total)/40（准 \(s.accuracy) · 整 \(s.completeness) · 行 \(s.actionability) · 晰 \(s.clarity)）")
        }
        if !vote.rationale.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            lines.append("总评：\(vote.rationale)")
        }
        return lines.joined(separator: "\n")
    }
}

/// Council 投票打分结果卡:按总分排名,每行四维度小条 + 总分,底部一句总评。
struct VoteResultsCard: View {
    let vote: CouncilVote
    /// providerID(uuidString) → 展示名(从 turn.providerSnapshot 取)。
    let names: [String: String]

    @State private var copiedScoreboard = false
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.panelColumnWidth) private var panelColumnWidth
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.duoLayoutContext) private var duoContext

    private var tint: Color { KownSemanticContrast.amberForeground(for: colorScheme) }
    private var agreeColor: Color { KownSemanticContrast.positiveGreenForeground(for: colorScheme) }

    /// 窄列（< 420pt 或 compact）将 4 维评分改为 2×2 网格，让每条进度条从 ~27pt 扩展至 ~92pt。
    static func usesTwoByTwoDimensionGrid(
        columnWidth: CGFloat,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) -> Bool {
        if horizontalSizeClass == .compact { return true }
        return columnWidth.isFinite && columnWidth > 0 && columnWidth < 420
    }

    /// 7.6" 书本展开态：排名行接入 2 列折痕对齐网格。
    static func usesTwoColumnRankingGrid(
        duoContext: iPhoneDuoLayoutContext,
        itemCount: Int
    ) -> Bool {
        duoContext.hasVerticalHinge && itemCount >= 2
    }

    private var ranked: [VoteResultsMetrics.RankedEntry] {
        VoteResultsMetrics.rankedEntries(vote: vote, names: names)
    }

    private var leaders: VoteResultsMetrics.DimensionLeaders? {
        VoteResultsMetrics.dimensionLeaders(in: ranked)
    }

    private var leadSummary: String? {
        VoteResultsMetrics.leadSummary(for: ranked)
    }

    private var effectiveWidth: CGFloat {
        if panelColumnWidth.isFinite, panelColumnWidth > 0 { return panelColumnWidth }
        return chatColumnWidth
    }

    private var usesTwoColRanking: Bool {
        Self.usesTwoColumnRankingGrid(duoContext: duoContext, itemCount: ranked.count)
    }

    private var usesTwoByTwoDims: Bool {
        if usesTwoColRanking {
            // 双列模式下单列宽度约为总宽一半，低于 420pt 时使用 2×2 网格
            let estimatedRowWidth = effectiveWidth > 0 ? (effectiveWidth - 24) / 2 : 380
            return Self.usesTwoByTwoDimensionGrid(columnWidth: estimatedRowWidth, horizontalSizeClass: horizontalSizeClass)
        }
        return Self.usesTwoByTwoDimensionGrid(columnWidth: effectiveWidth, horizontalSizeClass: horizontalSizeClass)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    headerIconAndTitle
                    Spacer()
                    headerTrailing
                }
                VStack(alignment: .leading, spacing: 6) {
                    headerIconAndTitle
                    headerTrailing
                }
            }

            if let leadSummary {
                HStack(spacing: 6) {
                    Image(systemName: "crown.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                    Text(leadSummary)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(tint.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if usesTwoColRanking {
                AdaptivePanelGrid(
                    minColumnWidth: 320,
                    dualColumnThreshold: 560,
                    spacing: 10,
                    count: ranked.count
                ) {
                    ForEach(ranked) { entry in
                        row(entry: entry, twoByTwo: usesTwoByTwoDims)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            } else {
                ForEach(ranked) { entry in
                    row(entry: entry, twoByTwo: usesTwoByTwoDims)
                }
            }

            if !vote.rationale.isEmpty {
                Text(vote.rationale)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.10), .clear],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        }
    }

    private var headerIconAndTitle: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.5)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "checklist")
                    .foregroundStyle(.white).font(.system(size: 14, weight: .bold))
            }
            .frame(width: 34, height: 34)
            Text("投票打分")
                .font(.system(.subheadline, design: .rounded).weight(.bold))
                .lineLimit(1)
        }
    }

    private var headerSubtitle: some View {
        Text("准确·完整·可执行·清晰")
            .font(.caption2)
            .foregroundStyle(.secondary)
            .lineLimit(1)
            .fixedSize()
    }

    private var headerTrailing: some View {
        HStack(spacing: 8) {
            headerSubtitle
            Button {
                Platform.copyText(VoteResultsMetrics.exportSummary(vote: vote, names: names))
                withAnimation(.easeInOut(duration: 0.16)) { copiedScoreboard = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation(.easeInOut(duration: 0.16)) { copiedScoreboard = false }
                }
            } label: {
                Label(copiedScoreboard ? "已复制" : "复制评分", systemImage: copiedScoreboard ? "checkmark" : "doc.on.doc")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(copiedScoreboard ? agreeColor : .secondary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background((copiedScoreboard ? agreeColor : Color.secondary).opacity(0.11), in: Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copiedScoreboard ? "已复制投票评分" : "复制投票评分报告")
        }
    }

    private func row(entry: VoteResultsMetrics.RankedEntry, twoByTwo: Bool) -> some View {
        let score = entry.score
        let isTop = entry.rank == 1
        let bestAcc = (leaders?.hasSpreadAccuracy == true) && score.accuracy == leaders?.accuracy
        let bestCom = (leaders?.hasSpreadCompleteness == true) && score.completeness == leaders?.completeness
        let bestAct = (leaders?.hasSpreadActionability == true) && score.actionability == leaders?.actionability
        let bestCla = (leaders?.hasSpreadClarity == true) && score.clarity == leaders?.clarity

        return VStack(alignment: .leading, spacing: twoByTwo ? 7 : 5) {
            HStack(spacing: 8) {
                Text("#\(entry.rank)")
                    .font(.caption2.weight(.black).monospacedDigit())
                    .foregroundStyle(isTop ? tint : .secondary)
                Text(entry.name)
                    .font(.callout.weight(.semibold))
                    .lineLimit(1)
                if entry.isTiedForFirst {
                    Text("并列")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(tint.opacity(0.14), in: Capsule())
                }
                Spacer()
                if entry.gapFromLeader > 0 {
                    Text("-\(entry.gapFromLeader)")
                        .font(.caption2.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text("\(score.total)")
                    .font(.callout.weight(.bold).monospacedDigit())
                    .foregroundStyle(isTop ? tint : .primary)
                Text("/40").font(.caption2).foregroundStyle(.tertiary)
            }
            if twoByTwo {
                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 8),
                        GridItem(.flexible(), spacing: 8)
                    ],
                    spacing: 6
                ) {
                    dim("准", score.accuracy, isBest: bestAcc)
                    dim("整", score.completeness, isBest: bestCom)
                    dim("行", score.actionability, isBest: bestAct)
                    dim("晰", score.clarity, isBest: bestCla)
                }
            } else {
                HStack(spacing: 6) {
                    dim("准", score.accuracy, isBest: bestAcc)
                    dim("整", score.completeness, isBest: bestCom)
                    dim("行", score.actionability, isBest: bestAct)
                    dim("晰", score.clarity, isBest: bestCla)
                }
            }
        }
        .padding(10)
        .background(
            (isTop ? tint.opacity(0.08) : Color.secondary.opacity(0.06)),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            if isTop {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(tint.opacity(0.24), lineWidth: 1)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("第 \(entry.rank) 名 \(entry.name)，总分 \(score.total) 分，满分 40 分，准确 \(score.accuracy)，完整 \(score.completeness)，可执行 \(score.actionability)，清晰 \(score.clarity)")
    }

    private func dim(_ label: String, _ v: Int, isBest: Bool = false) -> some View {
        let clamped = max(0, min(10, v))
        let barColor = isBest ? agreeColor : tint.opacity(0.8)
        return HStack(spacing: 4) {
            Text(label)
                .font(.caption2.weight(isBest ? .bold : .semibold))
                .foregroundStyle(isBest ? agreeColor : .secondary)
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.secondary.opacity(0.18))
                    Capsule().fill(barColor)
                        .frame(width: geo.size.width * CGFloat(clamped) / 10.0)
                }
            }
            .frame(height: 5)
            Text("\(v)")
                .font(.caption2.weight(isBest ? .bold : .regular).monospacedDigit())
                .foregroundStyle(isBest ? agreeColor : .secondary)
        }
        .frame(maxWidth: .infinity)
    }
}
