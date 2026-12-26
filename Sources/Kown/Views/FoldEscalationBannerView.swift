import SwiftUI

/// iPhone Duo「外屏速查 → 物理展开一键升舱（Fold-to-Escalate）」非侵入式顶部胶囊横幅：
/// 监测到 `.outerCompact -> .innerUnfolded` 展开跃迁且当前 `.direct` 会话已有最近一轮回答时滑出，
/// 支持一键「升舱双模型并排对比」（复用首模型回答省 50% Token）或「转议会多模型裁决」，可随时忽略或 8 秒自动轻收。
struct FoldEscalationBannerView: View {
    let candidate: DuoFoldEscalationCandidate
    let isEscalatingCompare: Bool
    let errorMessage: String?
    var onEscalateCompare: () -> Void
    var onEscalateCouncil: () -> Void
    var onDismiss: () -> Void

    private var compareTint: Color { ConversationMode.compare.kownTint }
    private var councilTint: Color { ConversationMode.council.kownTint }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "rectangle.split.2x1.fill")
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: 28, height: 28)
                    .background(
                        LinearGradient(
                            colors: [compareTint, councilTint],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: Circle()
                    )

                VStack(alignment: .leading, spacing: 2) {
                    Text("已展开 7.6\" 内屏 · 一键升舱")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Text(subtitleText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                Button(action: onDismiss) {
                    Image(systemName: "xmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.secondary)
                        .frame(
                            width: iPhoneDuoChromeMetrics.findControlButtonSide,
                            height: iPhoneDuoChromeMetrics.findControlButtonSide
                        )
                        .background(Color.primary.opacity(0.06), in: Circle())
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("忽略升舱提示")
                .accessibilityIdentifier("kown.foldEscalationDismiss")
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    actionButtons
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    actionButtons
                }
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(2)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(.regularMaterial)
                .overlay {
                    LinearGradient(
                        colors: [compareTint.opacity(0.11), councilTint.opacity(0.06), Color.clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(compareTint.opacity(0.24), lineWidth: 1)
        }
        .shadow(color: compareTint.opacity(0.10), radius: 12, x: 0, y: 5)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.foldEscalationBanner")
    }

    private var subtitleText: String {
        if let secondary = candidate.secondaryProvider {
            return "复用 \(candidate.primaryProvider.displayName) 回答作左栏，仅补跑 \(secondary.displayName)（省 50% Token）"
        }
        return "可带入原问题一键开启多模型议会并发裁决"
    }

    @ViewBuilder
    private var actionButtons: some View {
        if let secondary = candidate.secondaryProvider {
            Button(action: onEscalateCompare) {
                HStack(spacing: 6) {
                    if isEscalatingCompare {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: "rectangle.split.2x1")
                            .font(.caption.weight(.bold))
                    }
                    Text("升舱双模型对比 · +\(secondary.displayName)")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .frame(minHeight: max(34, iPhoneDuoChromeMetrics.findControlButtonSide))
                .background(
                    LinearGradient(
                        colors: [compareTint, compareTint.opacity(0.84)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: Capsule()
                )
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isEscalatingCompare)
            .accessibilityIdentifier("kown.foldEscalateCompare")
        }

        if candidate.canEscalateToCouncil {
            Button(action: onEscalateCouncil) {
                HStack(spacing: 6) {
                    Image(systemName: "person.3.fill")
                        .font(.caption.weight(.bold))
                    Text("转议会多模型裁决")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(councilTint)
                .padding(.horizontal, 12)
                .frame(minHeight: max(34, iPhoneDuoChromeMetrics.findControlButtonSide))
                .background(councilTint.opacity(0.12), in: Capsule())
                .overlay {
                    Capsule().strokeBorder(councilTint.opacity(0.24), lineWidth: 1)
                }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .disabled(isEscalatingCompare)
            .accessibilityIdentifier("kown.foldEscalateCouncil")
        }
    }
}
