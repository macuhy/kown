import SwiftUI

/// iPhone Duo「外屏速查 → 物理展开一键升舱（Fold-to-Escalate）」非侵入式顶部胶囊横幅：
/// 监测到 `.outerCompact -> .innerUnfolded` 展开跃迁且当前 `.direct` 会话已有最近一轮回答时滑出，
/// 支持一键「升舱双模型并排对比」（复用首模型回答省 50% Token）或「转议会多模型裁决」，可随时忽略或 8 秒自动轻收。
/// 触摸 / 悬停 / 辅助功能聚焦横幅时通过 `onInteractionChanged(true)` 通知外层暂停自动倒计时，松手后恢复。
struct FoldEscalationBannerView: View {
    let candidate: DuoFoldEscalationCandidate
    let isEscalatingCompare: Bool
    let errorMessage: String?
    var onEscalateCompare: () -> Void
    var onEscalateCouncil: () -> Void
    var onDismiss: () -> Void
    /// 用户正在与横幅交互（`true`）或交互结束（`false`）。缺省 nil 保持旧调用方零改动。
    var onInteractionChanged: ((Bool) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @AccessibilityFocusState private var isAccessibilityFocused: Bool
    @State private var isTouching = false

    init(
        candidate: DuoFoldEscalationCandidate,
        isEscalatingCompare: Bool,
        errorMessage: String?,
        onEscalateCompare: @escaping () -> Void,
        onEscalateCouncil: @escaping () -> Void,
        onDismiss: @escaping () -> Void,
        onInteractionChanged: ((Bool) -> Void)? = nil
    ) {
        self.candidate = candidate
        self.isEscalatingCompare = isEscalatingCompare
        self.errorMessage = errorMessage
        self.onEscalateCompare = onEscalateCompare
        self.onEscalateCouncil = onEscalateCouncil
        self.onDismiss = onDismiss
        self.onInteractionChanged = onInteractionChanged
    }

    private var compareTint: Color { KownSemanticContrast.warningOrangeForeground(for: colorScheme) }
    private var compareSolidFill: Color { KownSemanticContrast.compareSolidButtonFill(for: colorScheme) }
    private var councilTint: Color { KownSemanticContrast.councilTealForeground(for: colorScheme) }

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
                        .minimumScaleFactor(0.85)
                        .allowsTightening(true)
                    Text(subtitleText)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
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
                    actionButtons(isStacked: false)
                    Spacer(minLength: 0)
                }
                VStack(alignment: .leading, spacing: 6) {
                    actionButtons(isStacked: true)
                }
            }

            if let errorMessage, !errorMessage.isEmpty {
                Text(errorMessage)
                    .font(.caption2)
                    .foregroundStyle(.red)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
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
        .kownEraseToAnyView()
        // 手指按住横幅（含按钮）期间暂停 8 秒倒计时；零距离拖动手势与按钮点击并行识别，不吞点击。
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !isTouching else { return }
                    isTouching = true // pragma: allowlist secret
                    onInteractionChanged?(true)
                }
                .onEnded { _ in
                    isTouching = false
                    onInteractionChanged?(false)
                }
        )
        .onHover { hovering in
            onInteractionChanged?(hovering)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.foldEscalationBanner")
        .accessibilityFocused($isAccessibilityFocused)
        .onChange(of: isAccessibilityFocused) { _, focused in
            onInteractionChanged?(focused)
        }
        .kownEraseToAnyView()
    }

    private var subtitleText: String {
        if let secondary = candidate.secondaryProvider {
            return "复用 \(candidate.primaryProvider.displayName) 回答作左栏，仅补跑 \(secondary.displayName)（省 50% Token）"
        }
        return "可带入原问题一键开启多模型议会并发裁决"
    }

    @ViewBuilder
    private func actionButtons(isStacked: Bool) -> some View {
        let minButtonHeight = max(34, iPhoneDuoChromeMetrics.findControlButtonSide)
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
                        .lineLimit(isStacked ? 2 : 1)
                        .minimumScaleFactor(0.85)
                        .allowsTightening(true)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: isStacked)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 12)
                .padding(.vertical, isStacked ? 6 : 0)
                .frame(maxWidth: isStacked ? .infinity : nil, minHeight: minButtonHeight, alignment: .leading)
                .background(
                    LinearGradient(
                        colors: [compareSolidFill, compareSolidFill.opacity(0.92)],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: RoundedRectangle(cornerRadius: isStacked ? 16 : 999, style: .continuous)
                )
                .contentShape(RoundedRectangle(cornerRadius: isStacked ? 16 : 999, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isEscalatingCompare)
            .accessibilityLabel("升舱双模型对比，补跑 \(secondary.displayName)")
            .accessibilityIdentifier("kown.foldEscalateCompare")
        }

        if candidate.canEscalateToCouncil {
            Button(action: onEscalateCouncil) {
                HStack(spacing: 6) {
                    Image(systemName: "person.3.fill")
                        .font(.caption.weight(.bold))
                    Text("转议会多模型裁决")
                        .font(.caption.weight(.bold))
                        .lineLimit(isStacked ? 2 : 1)
                        .minimumScaleFactor(0.85)
                        .allowsTightening(true)
                        .multilineTextAlignment(.leading)
                        .fixedSize(horizontal: false, vertical: isStacked)
                }
                .foregroundStyle(councilTint)
                .padding(.horizontal, 12)
                .padding(.vertical, isStacked ? 6 : 0)
                .frame(maxWidth: isStacked ? .infinity : nil, minHeight: minButtonHeight, alignment: .leading)
                .background(
                    councilTint.opacity(0.12),
                    in: RoundedRectangle(cornerRadius: isStacked ? 16 : 999, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: isStacked ? 16 : 999, style: .continuous)
                        .strokeBorder(councilTint.opacity(0.24), lineWidth: 1)
                }
                .contentShape(RoundedRectangle(cornerRadius: isStacked ? 16 : 999, style: .continuous))
            }
            .buttonStyle(.plain)
            .disabled(isEscalatingCompare)
            .accessibilityLabel("转议会多模型裁决")
            .accessibilityIdentifier("kown.foldEscalateCouncil")
        }
    }
}
