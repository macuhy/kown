import SwiftUI

/// 自我反思修订结果卡:展示「批评」+「修订答案」。视觉对齐 `SourcesStrip`(material + 渐变描边)。
struct SelfRevisionCard: View {
    let revision: SelfRevision
    /// providerID(uuidString) → 展示名。
    let providerName: String?
    @State private var showCritique = false

    private var tint: Color { Color(red: 0.55, green: 0.36, blue: 0.86) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.caption.weight(.bold)).foregroundStyle(tint)
                Text("自我反思修订").font(.caption.weight(.bold)).foregroundStyle(tint)
                Spacer()
                if let name = providerName {
                    Text(name).font(.caption2.weight(.bold)).foregroundStyle(tint)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(tint.opacity(0.11), in: Capsule())
                }
            }

            if !revision.critique.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showCritique.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showCritique ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.bold))
                        Text("查看批评意见").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .frame(minHeight: TapTarget.chipHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showCritique ? "收起批评意见" : "查看批评意见")
                if showCritique {
                    MarkdownText(text: revision.critique)
                        .font(.callout)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            Text("修订后的答案").font(.caption.weight(.bold)).foregroundStyle(.secondary)
            MarkdownText(text: revision.revised)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
    }
}

/// 事实核查结果卡:逐条论断 + 判定徽章(已验证 / 存疑 / 无法核实)+ 来源。
/// 当存在「存疑(doubtful)」条目时,底部提供「按上述结论一键修订终稿」闭环按钮与修订前后对比视图。
struct FactCheckCard: View {
    let result: FactCheckResult
    let providerName: String?
    var turnID: UUID? = nil

    @Environment(\.colorScheme) private var colorScheme

    private var tint: Color { KownSemanticContrast.positiveGreenForeground(for: colorScheme) }
    private var warningColor: Color { KownSemanticContrast.warningOrangeForeground(for: colorScheme) }

    /// 存疑条目数 —— 存在存疑条目时开启一键修订闭环。
    private var doubtfulCount: Int {
        result.claims.filter { $0.verdict == "doubtful" }.count
    }

    private var resolvedTurnID: UUID? {
        MoAAndStitchStore.shared.resolveTurnID(forFactCheck: result, explicitTurnID: turnID)
    }

    private var patchKey: String? {
        resolvedTurnID.map { MoAAndStitchStore.patchKey(turnID: $0, source: .factCheck) }
    }

    var body: some View {
        let store = MoAAndStitchStore.shared
        let isPatching = patchKey.map { store.patchingKeys.contains($0) } ?? false
        let patchResult = patchKey.flatMap { store.qualityPatchesByKey[$0] }
        let patchError = patchKey.flatMap { store.patchErrorsByKey[$0] }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "checkmark.shield")
                    .font(.caption.weight(.bold)).foregroundStyle(tint)
                Text("事实核查(\(result.claims.count))").font(.caption.weight(.bold)).foregroundStyle(tint)
                if doubtfulCount > 0 {
                    Text("\(doubtfulCount) 条存疑")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(warningColor)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(warningColor.opacity(0.14), in: Capsule())
                }
                Spacer()
                if let name = providerName {
                    Text(name).font(.caption2.weight(.bold)).foregroundStyle(tint)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(tint.opacity(0.11), in: Capsule())
                }
            }
            ForEach(result.claims) { claim in
                claimRow(claim)
            }

            if doubtfulCount > 0 {
                QualityPatchFooterSection(
                    tint: tint,
                    issueDescription: "发现 \(doubtfulCount) 条存疑论断",
                    isPatching: isPatching,
                    error: patchError,
                    patch: patchResult,
                    onPatch: {
                        store.triggerFactCheckPatch(result: result, explicitTurnID: turnID)
                    }
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
    }

    private func claimRow(_ claim: FactCheckResult.Claim) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                verdictBadge(claim.verdict)
                Text(claim.claim)
                    .font(.callout)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !claim.note.isEmpty {
                Text(claim.note)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !claim.sources.isEmpty {
                SourcesChip(sources: claim.sources)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func verdictBadge(_ verdict: String) -> some View {
        let (label, color, icon): (String, Color, String) = {
            switch verdict {
            case "verified":  return ("已验证", tint, "checkmark.seal.fill")
            case "doubtful":  return ("存疑", warningColor, "exclamationmark.triangle.fill")
            default:           return ("无法核实", .secondary, "questionmark.circle.fill")
            }
        }()
        return Label(label, systemImage: icon)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

/// 可信度 / 证据锁定卡:本地列出关键事实句是否绑定来源。
struct AnswerTrustCard: View {
    let report: AnswerTrustReport

    @Environment(\.colorScheme) private var colorScheme

    private var tint: Color {
        switch report.verdict {
        case "high": return KownSemanticContrast.positiveGreenForeground(for: colorScheme)
        case "medium": return KownSemanticContrast.warningOrangeForeground(for: colorScheme)
        default: return KownSemanticContrast.dangerRedForeground(for: colorScheme)
        }
    }

    private var scoreLabel: String {
        switch report.verdict {
        case "high": return "可信度高"
        case "medium": return "中等可信"
        default: return "需要补证据"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "checkmark.shield.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Text("可信度 / 证据锁定")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                Spacer()
                Text("\(report.score)")
                    .font(.caption.weight(.black))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(tint.opacity(0.12), in: Capsule())
            }
            Text("\(scoreLabel) · \(report.summary)")
                .font(.callout)
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)

            WrappingHStack(horizontalSpacing: 8, verticalSpacing: 6) {
                metaChip("Web \(report.sourceCount)", icon: "globe")
                metaChip("知识库 \(report.knowledgeSourceCount)", icon: "books.vertical")
                metaChip(report.evidenceLocked ? "证据锁定" : "普通分析", icon: "lock.shield")
            }

            if report.claims.isEmpty {
                Text("没有发现明显需要逐句补证据的事实性强论断。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(report.claims) { claim in
                        claimRow(claim)
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
    }

    private func claimRow(_ claim: AnswerTrustReport.Claim) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                claimBadge(claim.verdict)
                Text(claim.text)
                    .font(.callout)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Text(claim.reason)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func claimBadge(_ verdict: String) -> some View {
        let (label, color, icon): (String, Color, String) = {
            switch verdict {
            case "supported": return ("有证据", KownSemanticContrast.positiveGreenForeground(for: colorScheme), "link.badge.plus")
            case "weak": return ("弱证据", KownSemanticContrast.warningOrangeForeground(for: colorScheme), "exclamationmark.triangle")
            default: return ("缺证据", KownSemanticContrast.dangerRedForeground(for: colorScheme), "lock.slash")
            }
        }()
        return Label(label, systemImage: icon)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }

    private func metaChip(_ title: String, icon: String) -> some View {
        Label(title, systemImage: icon)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.09), in: Capsule())
            .fixedSize()
    }
}

/// 合成最优终稿结果卡:展示「最优答案」+ 可展开的「合成说明」。视觉对齐 `SelfRevisionCard`。
struct SynthesisCard: View {
    let conclusion: SynthesizedConclusion
    /// 执行合成的 provider 展示名。
    let providerName: String?
    @State private var showRationale = false

    private var tint: Color { Color(red: 0.20, green: 0.62, blue: 0.52) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "wand.and.stars")
                    .font(.caption.weight(.bold)).foregroundStyle(tint)
                Text("合成最优答案").font(.caption.weight(.bold)).foregroundStyle(tint)
                Spacer()
                if let name = providerName {
                    Text(name).font(.caption2.weight(.bold)).foregroundStyle(tint)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(tint.opacity(0.11), in: Capsule())
                }
            }

            if !conclusion.rationale.isEmpty {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { showRationale.toggle() }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: showRationale ? "chevron.down" : "chevron.right")
                            .font(.caption2.weight(.bold))
                        Text("查看合成说明").font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(.secondary)
                    .frame(minHeight: TapTarget.chipHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showRationale ? "收起合成说明" : "查看合成说明")
                if showRationale {
                    MarkdownText(text: conclusion.rationale)
                        .font(.callout)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }

            MarkdownText(text: conclusion.text)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
    }
}

/// 合成区:opt-in「合成最优答案」按钮 + 结果卡。Council / Compare 共用。
struct SynthesisSection: View {
    let conclusion: SynthesizedConclusion?
    let providerName: String?
    let isSynthesizing: Bool
    let error: String?
    let onSynthesize: () -> Void

    private var tint: Color { Color(red: 0.20, green: 0.62, blue: 0.52) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let conclusion {
                SynthesisCard(conclusion: conclusion, providerName: providerName)
            }
            if let error {
                Text(error).font(.caption).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button(action: onSynthesize) {
                HStack(spacing: 6) {
                    if isSynthesizing {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "wand.and.stars")
                    }
                    Text(isSynthesizing ? "合成中…" : (conclusion == nil ? "合成最优答案" : "重新合成"))
                        .font(.callout.weight(.medium))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(minHeight: TapTarget.chipHeight)
                .background(tint.opacity(0.12), in: Capsule())
                .foregroundStyle(tint)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isSynthesizing)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// 红队压测结果卡:逐条「攻击 → 辩护/改口」+ 类型徽章 + 红队整体结论。视觉对齐 `FactCheckCard`(红色调=对抗)。
/// 当存在「改口(conceded)」条目时,底部提供「按上述结论一键修订终稿」闭环按钮与修订前后对比视图。
struct RedTeamCard: View {
    let result: RedTeamResult
    /// 红队(对手模型)展示名。
    let redName: String?
    /// 辩护方展示名。
    let defenderName: String?
    var turnID: UUID? = nil

    private var tint: Color { Color(red: 0.82, green: 0.30, blue: 0.26) }

    /// 改口(承认问题)的攻击数 —— 头部摘要与闭环修订触发条件共用。
    private var concededCount: Int {
        result.attacks.filter { $0.resolution == "conceded" }.count
    }

    private var resolvedTurnID: UUID? {
        MoAAndStitchStore.shared.resolveTurnID(forRedTeam: result, explicitTurnID: turnID)
    }

    private var patchKey: String? {
        resolvedTurnID.map { MoAAndStitchStore.patchKey(turnID: $0, source: .redTeam) }
    }

    var body: some View {
        let store = MoAAndStitchStore.shared
        let isPatching = patchKey.map { store.patchingKeys.contains($0) } ?? false
        let patchResult = patchKey.flatMap { store.qualityPatchesByKey[$0] }
        let patchError = patchKey.flatMap { store.patchErrorsByKey[$0] }

        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "shield.lefthalf.filled.badge.checkmark")
                    .font(.caption.weight(.bold)).foregroundStyle(tint)
                Text("红队压测(\(result.attacks.count))").font(.caption.weight(.bold)).foregroundStyle(tint)
                if concededCount > 0 {
                    Text("\(concededCount) 处改口")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(Color(red: 0.86, green: 0.45, blue: 0.16))
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Color(red: 0.86, green: 0.45, blue: 0.16).opacity(0.14), in: Capsule())
                }
                Spacer()
                if let red = redName {
                    Label(red, systemImage: "burst.fill")
                        .font(.caption2.weight(.bold)).foregroundStyle(tint)
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(tint.opacity(0.11), in: Capsule())
                }
            }

            if !result.verdict.isEmpty {
                Text(result.verdict)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            ForEach(result.attacks) { attack in
                attackRow(attack)
            }

            if concededCount > 0 {
                QualityPatchFooterSection(
                    tint: tint,
                    issueDescription: "存在 \(concededCount) 处改口项",
                    isPatching: isPatching,
                    error: patchError,
                    patch: patchResult,
                    onPatch: {
                        store.triggerRedTeamPatch(result: result, explicitTurnID: turnID)
                    }
                )
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(cardBackground(tint))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
    }

    private func attackRow(_ attack: RedTeamResult.Attack) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                kindBadge(attack.kind)
                if !attack.claim.isEmpty {
                    Text(attack.claim)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(.primary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
            if !attack.attack.isEmpty {
                Label(attack.attack, systemImage: "exclamationmark.bubble")
                    .font(.caption)
                    .foregroundStyle(tint)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if !attack.defense.isEmpty {
                HStack(alignment: .top, spacing: 6) {
                    resolutionBadge(attack.resolution)
                    Text(attack.defense)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func kindBadge(_ kind: String) -> some View {
        let (color, icon): (Color, String) = {
            switch kind {
            case "hallucination": return (Color(red: 0.82, green: 0.30, blue: 0.26), "wand.and.stars.inverse")
            case "unsourced":     return (Color(red: 0.55, green: 0.36, blue: 0.86), "link.badge.plus")
            default:               return (Color(red: 0.86, green: 0.55, blue: 0.16), "questionmark.diamond.fill")
            }
        }()
        return Label(RedTeamService.kindLabel(kind), systemImage: icon)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }

    private func resolutionBadge(_ resolution: String) -> some View {
        let (label, color, icon): (String, Color, String) = {
            if resolution == "conceded" {
                return ("改口", Color(red: 0.86, green: 0.45, blue: 0.16), "arrow.uturn.left")
            }
            return ("辩护", Color(red: 0.18, green: 0.60, blue: 0.42), "checkmark.shield.fill")
        }()
        return Label(label, systemImage: icon)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }
}

/// 红队压测 / 事实核查底部的「按上述结论一键修订终稿」闭环操作条与修订前后对比视图。
private struct QualityPatchFooterSection: View {
    let tint: Color
    let issueDescription: String
    let isPatching: Bool
    let error: String?
    let patch: QualityPatchResult?
    let onPatch: () -> Void

    private enum DisplayMode { case diff, revised }
    @State private var displayMode: DisplayMode = .diff
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Rectangle()
                .fill(tint.opacity(0.18))
                .frame(height: 1)
                .padding(.top, 2)

            let patchButton = Button(action: onPatch) {
                HStack(spacing: 6) {
                    if isPatching {
                        ProgressView().controlSize(.small)
                    } else {
                        Image(systemName: "wrench.and.screwdriver.fill")
                            .font(.caption.weight(.bold))
                    }
                    Text(isPatching ? "正在定向修订终稿…" : (patch == nil ? "按上述结论一键修订终稿" : "重新按结论修订"))
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .frame(minHeight: TapTarget.chipHeight)
                .background(
                    LinearGradient(
                        colors: [tint, tint.opacity(0.78)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isPatching)
            .fixedSize()

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    patchButton
                    Text(issueDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    patchButton
                    Text(issueDescription)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }

            if let error {
                Label(error, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let patch {
                patchComparisonCard(patch)
            }
        }
    }

    private func patchComparisonCard(_ patch: QualityPatchResult) -> some View {
        let diffLines = TextDiff.diff(old: patch.originalAnswer, new: patch.revisedAnswer)
        let stats = TextDiff.stats(diffLines)
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Label(patch.source.title, systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color(red: 0.16, green: 0.62, blue: 0.42))
                Text("+\(stats.added) / -\(stats.removed) 行")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(Color.secondary.opacity(0.12), in: Capsule())
                Spacer(minLength: 4)
                Text(patch.providerLabel)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            if !patch.changeSummary.isEmpty {
                Text(patch.changeSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            let modeSwitcher = HStack(spacing: 0) {
                modeTab("修订前后对比", mode: .diff)
                modeTab("修补后终稿", mode: .revised)
            }
            .padding(2.5)
            .background(Color.secondary.opacity(0.10), in: Capsule())
            .fixedSize()

            let copyRevisedButton = Button {
                Platform.copyText(patch.revisedAnswer)
                withAnimation(.easeInOut(duration: 0.16)) { copied = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.5))
                    withAnimation(.easeInOut(duration: 0.16)) { copied = false }
                }
            } label: {
                Label(copied ? "已复制" : "复制修订稿", systemImage: copied ? "checkmark" : "doc.on.doc")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(copied ? .green : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background((copied ? Color.green : Color.secondary).opacity(0.12), in: Capsule())
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .fixedSize()
            .accessibilityLabel(copied ? "已复制修订稿" : "复制修订稿")

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    modeSwitcher
                    Spacer(minLength: 4)
                    copyRevisedButton
                }
                VStack(alignment: .leading, spacing: 6) {
                    modeSwitcher
                    copyRevisedButton
                }
            }

            if displayMode == .diff {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(diffLines) { line in
                        HStack(alignment: .top, spacing: 6) {
                            Text(prefixSymbol(line.kind))
                                .font(.system(.caption2, design: .monospaced).weight(.bold))
                                .foregroundStyle(lineColor(line.kind))
                                .frame(width: 12, alignment: .center)
                            Text(line.text.isEmpty ? " " : line.text)
                                .font(.system(.caption, design: .monospaced))
                                .foregroundStyle(line.kind == .equal ? .secondary : .primary)
                                .textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(lineBackground(line.kind), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                    }
                }
                .padding(8)
                .background(Color.platformTextBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            } else {
                MarkdownText(text: patch.revisedAnswer)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.platformTextBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color(red: 0.16, green: 0.62, blue: 0.42).opacity(0.26), lineWidth: 1)
        }
    }

    private func modeTab(_ title: String, mode: DisplayMode) -> some View {
        let selected = displayMode == mode
        return Button {
            withAnimation(.easeInOut(duration: 0.15)) { displayMode = mode }
        } label: {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(selected ? Color.white : .secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(minHeight: TapTarget.chipHeight)
                .background {
                    if selected { Capsule().fill(tint) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func prefixSymbol(_ kind: TextDiff.Kind) -> String {
        switch kind {
        case .equal:  return " "
        case .insert: return "+"
        case .delete: return "-"
        }
    }

    private func lineColor(_ kind: TextDiff.Kind) -> Color {
        switch kind {
        case .equal:  return .secondary
        case .insert: return Color(red: 0.16, green: 0.62, blue: 0.40)
        case .delete: return Color(red: 0.84, green: 0.28, blue: 0.24)
        }
    }

    private func lineBackground(_ kind: TextDiff.Kind) -> Color {
        switch kind {
        case .equal:  return .clear
        case .insert: return Color(red: 0.16, green: 0.62, blue: 0.40).opacity(0.11)
        case .delete: return Color(red: 0.84, green: 0.28, blue: 0.24).opacity(0.11)
        }
    }
}

/// 两张卡共用的 material + 渐变背景。
private func cardBackground(_ tint: Color) -> some View {
    ZStack {
        RoundedRectangle(cornerRadius: 18, style: .continuous).fill(.regularMaterial)
        RoundedRectangle(cornerRadius: 18, style: .continuous)
            .fill(LinearGradient(colors: [tint.opacity(0.10), .clear],
                                 startPoint: .topLeading, endPoint: .bottomTrailing))
    }
}
