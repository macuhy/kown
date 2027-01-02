import SwiftUI

/// 分歧雷达:把 `ConsensusAnalysis` 的逐家立场做成一个**只看分歧**的醒目视图 ——
/// 多模型回答后,「哪几家一个立场、哪几家另一个立场,各自理由」一屏直给,共识默认折叠收进底部。
///
/// 复用 `ConsensusAnalyzer` 现成输出(`disagreementPoints`,每点带 `positions[{model, stance}]`),
/// **不重算**;只在视图层把重心从「共识+分歧并列」反转成「分歧优先、共识次要」。
/// 仅当分析含结构化分歧点(`disagreementPoints`)时才有意义;没有结构化分歧点时调用方不应展示本视图。
/// 环境键:供 CompareTurnsView / CouncilTurnsView 穿透 `ConsensusSection` 向 `DisagreementRadarView`
/// 注入「就此分歧定向追问」输入框填充回调(零侵入 `ConsensusPanel.swift`)。
private struct DisagreementFollowUpHandlerKey: EnvironmentKey {
    static let defaultValue: (@MainActor (String) -> Void)? = nil
}

extension EnvironmentValues {
    var disagreementFollowUpHandler: (@MainActor (String) -> Void)? {
        get { self[DisagreementFollowUpHandlerKey.self] }
        set { self[DisagreementFollowUpHandlerKey.self] = newValue }
    }
}

/// 共识与分歧差异词高亮引擎（供 `DisagreementRadarView` 与 `ConsensusPanel` 共用，纯函数便于单测）。
enum ConsensusDifferenceHighlighter {
    /// 从一个分歧点的各家立场中提取最具辨识度的差异关键词（带单位数值、高对比立场词、独占技术名词）。
    nonisolated static func extractKeyTerms(for point: ConsensusDisagreement, maxTerms: Int = 6) -> [String] {
        guard !point.positions.isEmpty, maxTerms > 0 else { return [] }
        var orderedTerms: [String] = []
        var seenLower: Set<String> = []

        func appendTerm(_ term: String) {
            let cleaned = term.trimmingCharacters(in: .whitespacesAndNewlines)
            guard cleaned.count >= 2, orderedTerms.count < maxTerms else { return }
            let key = cleaned.lowercased()
            guard !seenLower.contains(key) else { return }
            seenLower.insert(key)
            orderedTerms.append(cleaned)
        }

        // 1) 提取带单位的数值差异（如 2小时、100ms、30%、$50）
        if let numRegex = try? NSRegularExpression(
            pattern: #"(?:\$|¥|€)?\d+(?:\.\d+)?\s*(?:%|ms|s|秒|分钟|小时|天|年|元|万|亿|GB|MB|KB|倍|次|美元)?"#,
            options: [.caseInsensitive]
        ) {
            var numCounts: [String: Int] = [:]
            var numOrder: [String] = []
            for pos in point.positions {
                let ns = pos.stance as NSString
                let matches = numRegex.matches(in: pos.stance, range: NSRange(location: 0, length: ns.length))
                var seenInPos: Set<String> = []
                for m in matches {
                    let token = ns.substring(with: m.range).trimmingCharacters(in: .whitespaces)
                    // 忽略单个裸数字，保留带单位/货币或两位以上数字
                    guard token.count >= 2 || token.contains(where: { !$0.isNumber }) else { continue }
                    if seenInPos.insert(token).inserted {
                        if numCounts[token] == nil { numOrder.append(token) }
                        numCounts[token, default: 0] += 1
                    }
                }
            }
            for token in numOrder where (numCounts[token] ?? 0) < point.positions.count {
                appendTerm(token)
            }
        }

        // 2) 提取仅出现在部分模型立场中的核心对比/立场信号词
        let contrastLexicon = [
            "不能", "不建议", "不推荐", "不可", "禁止", "必须", "仅限", "彻底加热", "耐热毒素", "无法消除",
            "可以", "推荐", "建议", "可行", "安全", "风险", "低延迟", "高并发", "高成本", "性价比",
            "有条件", "取决于", "维护成本", "复杂度", "兼容性", "稳定性",
            "unsafe", "not recommended", "recommended", "avoid", "only if", "never", "always",
            "faster", "slower", "cheaper", "expensive", "scalable", "simpler"
        ]
        for token in contrastLexicon {
            let hitCount = point.positions.filter {
                $0.stance.localizedCaseInsensitiveContains(token)
            }.count
            if hitCount > 0 && hitCount < point.positions.count {
                appendTerm(token)
            }
        }

        // 3) 提取仅在部分立场出现的英文技术专词（如 Redis / PostgreSQL / Actor / GraphQL）
        if let techRegex = try? NSRegularExpression(pattern: ##"\b[A-Za-z][A-Za-z0-9\+#\.\-]{2,18}\b"##) {
            var techCounts: [String: Int] = [:]
            var techOrder: [String] = []
            let stopWords: Set<String> = [
                "the", "and", "for", "with", "that", "this", "from", "have", "will", "should",
                "would", "could", "more", "most", "very", "also", "into", "than", "when", "only"
            ]
            for pos in point.positions {
                let ns = pos.stance as NSString
                let matches = techRegex.matches(in: pos.stance, range: NSRange(location: 0, length: ns.length))
                var seenInPos: Set<String> = []
                for m in matches {
                    let word = ns.substring(with: m.range)
                    let low = word.lowercased()
                    guard !stopWords.contains(low) else { continue }
                    if seenInPos.insert(low).inserted {
                        if techCounts[low] == nil { techOrder.append(word) }
                        techCounts[low, default: 0] += 1
                    }
                }
            }
            for word in techOrder where (techCounts[word.lowercased()] ?? 0) < point.positions.count {
                appendTerm(word)
            }
        }

        return orderedTerms
    }

    /// 将立场正文中的关键差异词加粗着色，帮助用户在扫读多模型立场时一眼锁定冲突焦点。
    static func highlightedStance(
        _ stance: String,
        terms: [String],
        highlightColor: Color
    ) -> AttributedString {
        var attributed = AttributedString(stance)
        guard !terms.isEmpty, !stance.isEmpty else { return attributed }
        let sortedTerms = terms.sorted { $0.count > $1.count }
        for term in sortedTerms {
            var searchStart = attributed.startIndex
            while searchStart < attributed.endIndex,
                  let range = attributed[searchStart..<attributed.endIndex].range(of: term, options: [.caseInsensitive]) {
                attributed[range].foregroundColor = highlightColor
                attributed[range].inlinePresentationIntent = .stronglyEmphasized
                searchStart = range.upperBound
            }
        }
        return attributed
    }

    /// 导出整份共识与分歧结构化摘要，支持一键复制分享或粘贴复盘。
    nonisolated static func fullReportMarkdown(for analysis: ConsensusAnalysis) -> String {
        var lines: [String] = []
        if let score = analysis.agreementScore {
            lines.append("【共识与分歧分析 · 一致度 \(score)%】")
        } else {
            lines.append("【共识与分歧分析】")
        }
        if !analysis.agreements.isEmpty {
            lines.append("")
            lines.append("共识：")
            for item in analysis.agreements {
                lines.append("- \(item)")
            }
        }
        if let points = analysis.disagreementPoints, !points.isEmpty {
            lines.append("")
            lines.append("核心分歧：")
            for (idx, point) in points.enumerated() {
                lines.append("\(idx + 1). \(point.point)")
                for pos in point.positions {
                    let prefix = pos.model.isEmpty ? "立场" : pos.model
                    lines.append("   - \(prefix)：\(pos.stance)")
                }
            }
        } else if !analysis.disagreements.isEmpty {
            lines.append("")
            lines.append("分歧：")
            for item in analysis.disagreements {
                lines.append("- \(item)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

struct DisagreementRadarView: View {
    let analysis: ConsensusAnalysis
    /// 可选显式追问回调;为空时自动回退读取 SwiftUI 环境中的 `disagreementFollowUpHandler`。
    var onFollowUpPoint: (@MainActor (String) -> Void)? = nil

    @Environment(\.disagreementFollowUpHandler) private var envFollowUpHandler
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.duoLayoutContext) private var duoContext
    @State private var showAgreements = false
    @State private var copiedPointIndex: Int? = nil
    @State private var prefilledPointIndex: Int? = nil

    private var tint: Color { KownSemanticContrast.warningOrangeForeground(for: colorScheme) }
    private var agreeColor: Color { KownSemanticContrast.positiveGreenForeground(for: colorScheme) }

    /// 7.6" 书本展开态：≥ 2 个分歧点时接入 2 列折痕对齐网格，避免卡片跨越物理折痕。
    static func usesTwoColumnRadarGrid(
        duoContext: iPhoneDuoLayoutContext,
        pointCount: Int
    ) -> Bool {
        duoContext.hasVerticalHinge && pointCount >= 2
    }

    /// 结构化分歧点(本视图的核心);空数组时整体不渲染主体。
    private var points: [ConsensusDisagreement] {
        analysis.disagreementPoints ?? []
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            if points.isEmpty {
                // 没有结构化分歧点(可能各家高度一致)。给一句轻提示,而不是空卡。
                Label("各模型在主要结论上未现明显分歧。", systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(agreeColor)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else if Self.usesTwoColumnRadarGrid(duoContext: duoContext, pointCount: points.count) {
                AdaptivePanelGrid(
                    minColumnWidth: 340,
                    dualColumnThreshold: 560,
                    spacing: 12,
                    count: points.count
                ) {
                    ForEach(Array(points.enumerated()), id: \.offset) { idx, point in
                        pointCard(index: idx + 1, point: point)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            } else {
                ForEach(Array(points.enumerated()), id: \.offset) { idx, point in
                    pointCard(index: idx + 1, point: point)
                }
            }

            // 共识折叠在底部 —— 想看一致点能展开,但不抢分歧的视觉重心。
            if !analysis.agreements.isEmpty {
                agreementsDisclosure
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.12), .clear],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(tint.opacity(0.30), lineWidth: 1)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.5)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "dot.radiowaves.left.and.right")
                    .foregroundStyle(.white).font(.system(size: 13, weight: .bold))
            }
            .frame(width: 34, height: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("分歧雷达")
                    .font(.system(.subheadline, design: .rounded).weight(.bold))
                    .foregroundStyle(.primary)
                if !points.isEmpty {
                    Text("\(points.count) 个分歧点 · 各家立场对照")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            Spacer()
            if let score = analysis.agreementScore {
                Text("\(score)% 一致")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(scoreColor(score))
                    .padding(.horizontal, 7).padding(.vertical, 3)
                    .background(scoreColor(score).opacity(0.14), in: Capsule())
            }
        }
    }

    /// 单个分歧点卡:点题 + 「N 家表态」摘要 + 关键差异词胶囊 + 各家立场逐行(模型徽章 + 差异高亮立场)。
    private func pointCard(index: Int, point: ConsensusDisagreement) -> some View {
        let keyTerms = ConsensusDifferenceHighlighter.extractKeyTerms(for: point, maxTerms: 4)
        return VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 8) {
                Text("\(index)")
                    .font(.caption.weight(.heavy)).monospacedDigit()
                    .foregroundStyle(.white)
                    .frame(width: 20, height: 20)
                    .background(tint, in: Circle())
                Text(point.point)
                    .font(.callout.weight(.bold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            if !point.positions.isEmpty {
                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 4) {
                    Text(positionsSummary(point.positions))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tint)
                    ForEach(keyTerms.prefix(3), id: \.self) { term in
                        Text(term)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(tint)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(tint.opacity(0.14), in: Capsule())
                    }
                }

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(point.positions.enumerated()), id: \.offset) { _, pos in
                        positionRow(pos, highlightTerms: keyTerms)
                    }
                }
            }

            // 可操作分歧雷达交互条:定向追问 + 复制分歧摘要。
            pointActionBar(index: index, point: point)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        }
    }

    private func pointActionBar(index: Int, point: ConsensusDisagreement) -> some View {
        let followUpHandler = onFollowUpPoint ?? envFollowUpHandler
        let isCopied = copiedPointIndex == index
        let isPrefilled = prefilledPointIndex == index

        return WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
            if let followUpHandler {
                Button {
                    let prompt = Self.followUpPrompt(for: point)
                    followUpHandler(prompt)
                    withAnimation(.easeInOut(duration: 0.16)) { prefilledPointIndex = index }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        if prefilledPointIndex == index {
                            withAnimation(.easeInOut(duration: 0.16)) { prefilledPointIndex = nil }
                        }
                    }
                } label: {
                    Label(isPrefilled ? "已填入输入框" : "就此分歧定向追问",
                          systemImage: isPrefilled ? "checkmark.circle.fill" : "arrowshape.turn.up.left.fill")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(isPrefilled ? Color.white : tint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .frame(minHeight: TapTarget.chipHeight)
                        .background(isPrefilled ? tint : tint.opacity(0.14), in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 1)
                        }
                }
                .buttonStyle(.plain)
            }

            Button {
                Platform.copyText(Self.summaryText(for: point))
                withAnimation(.easeInOut(duration: 0.16)) { copiedPointIndex = index }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    if copiedPointIndex == index {
                        withAnimation(.easeInOut(duration: 0.16)) { copiedPointIndex = nil }
                    }
                }
            } label: {
                Label(isCopied ? "已复制摘要" : "复制分歧摘要",
                      systemImage: isCopied ? "checkmark" : "doc.on.doc")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(isCopied ? agreeColor : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background((isCopied ? agreeColor : Color.secondary).opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.top, 2)
    }

    /// 构造「就此分歧定向追问」提示词(纯函数,便于测试与跨视图复用)。
    nonisolated static func followUpPrompt(for point: ConsensusDisagreement) -> String {
        var lines: [String] = []
        lines.append("请聚焦以下核心分歧点展开深入辨析：\(point.point)")
        if !point.positions.isEmpty {
            lines.append("")
            lines.append("各模型此前立场：")
            for pos in point.positions {
                let prefix = pos.model.isEmpty ? "观点" : pos.model
                lines.append("- \(prefix)：\(pos.stance)")
            }
        }
        lines.append("")
        lines.append("请逐一评估上述立场的适用前提、关键证据与反例，并给出明确可落地的取舍建议。")
        return lines.joined(separator: "\n")
    }

    /// 构造「复制分歧摘要」纯文本摘要。
    nonisolated static func summaryText(for point: ConsensusDisagreement) -> String {
        var lines: [String] = ["【分歧点】\(point.point)"]
        for pos in point.positions {
            let prefix = pos.model.isEmpty ? "立场" : pos.model
            lines.append("- \(prefix)：\(pos.stance)")
        }
        return lines.joined(separator: "\n")
    }

    private func positionRow(_ pos: ConsensusDisagreement.Position, highlightTerms: [String] = []) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "arrowtriangle.right.fill")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(tint.opacity(0.7))
                .padding(.top, 5)
            VStack(alignment: .leading, spacing: 3) {
                if !pos.model.isEmpty {
                    Text(pos.model)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(tint, in: Capsule())
                        .fixedSize()
                }
                Text(
                    ConsensusDifferenceHighlighter.highlightedStance(
                        pos.stance,
                        terms: highlightTerms,
                        highlightColor: tint
                    )
                )
                .font(.callout)
                .foregroundStyle(.primary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .textSelection(.enabled)
            }
        }
    }

    /// 「N 家就此表态」摘要文案 —— 立场是自由文本无法可靠聚类,故只给表态家数(诚实不臆断)。
    private func positionsSummary(_ positions: [ConsensusDisagreement.Position]) -> String {
        let named = positions.filter { !$0.model.isEmpty }
        let count = named.isEmpty ? positions.count : named.count
        return "\(count) 家就此各执一词"
    }

    private var agreementsDisclosure: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { showAgreements.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: showAgreements ? "chevron.down" : "chevron.right")
                        .font(.caption2.weight(.bold))
                    Image(systemName: "checkmark.seal.fill")
                        .font(.caption.weight(.bold))
                    Text("共識 \(analysis.agreements.count) 条")
                        .font(.caption.weight(.semibold))
                }
                .foregroundStyle(agreeColor)
                .frame(minHeight: TapTarget.chipHeight, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(showAgreements ? "收起" : "展开")共识，共 \(analysis.agreements.count) 条")

            if showAgreements {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(analysis.agreements.enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 8) {
                            Circle().fill(agreeColor.opacity(0.8))
                                .frame(width: 5, height: 5).padding(.top, 6)
                            Text(item)
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .textSelection(.enabled)
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(agreeColor.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(.top, 2)
    }

    private func scoreColor(_ score: Int) -> Color {
        if score >= 70 { return agreeColor }
        if score >= 40 { return KownSemanticContrast.amberForeground(for: colorScheme) }
        return KownSemanticContrast.dangerRedForeground(for: colorScheme)
    }
}
