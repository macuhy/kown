import SwiftUI

/// 多模型并发与 Duo 矮横屏自适应深度思考展示策略（纯函数，便于单测）。
enum ReasoningDisplayPolicy {
    enum Mode: Equatable, Sendable {
        case collapsed
        case liveTicker(maxLines: Int)
        case expandedScrollable(maxHeight: CGFloat)
    }

    static let concurrentNarrowColumnThreshold: CGFloat = 500
    static let shortViewportHeightThreshold: CGFloat = 520
    static let defaultTickerLines: Int = 4

    /// 多模型并发列（`panelColumnWidth ∈ (0, 500)` 或 `concurrentPanelCount >= 2`）或矮横屏（`viewportHeight < 520`）
    /// 在流式思考期默认使用零嵌套 `ScrollView` 的 3–4 行实时尾窗，防止首屏被思考链撑爆与滚动手势劫持。
    static func usesCompactLiveTicker(
        panelColumnWidth: CGFloat,
        viewportHeight: CGFloat,
        concurrentPanelCount: Int = 1
    ) -> Bool {
        if concurrentPanelCount >= 2 { return true }
        if panelColumnWidth.isFinite, panelColumnWidth > 0, panelColumnWidth < concurrentNarrowColumnThreshold {
            return true
        }
        if viewportHeight.isFinite, viewportHeight > 0, viewportHeight < shortViewportHeightThreshold {
            return true
        }
        return false
    }

    static func maxExpandedHeight(viewportHeight: CGFloat, isNarrow: Bool) -> CGFloat {
        let baseCap: CGFloat = isNarrow ? 200 : 260
        guard viewportHeight.isFinite, viewportHeight > 0 else { return baseCap }
        return min(baseCap, max(120, (viewportHeight * 0.30).rounded()))
    }

    static func resolve(
        isThinkingActive: Bool,
        userExpanded: Bool?,
        panelColumnWidth: CGFloat,
        viewportHeight: CGFloat,
        concurrentPanelCount: Int = 1,
        isNarrow: Bool = false
    ) -> Mode {
        if let userExpanded {
            if userExpanded {
                return .expandedScrollable(maxHeight: maxExpandedHeight(viewportHeight: viewportHeight, isNarrow: isNarrow))
            }
            return .collapsed
        }
        guard isThinkingActive else { return .collapsed }
        if usesCompactLiveTicker(
            panelColumnWidth: panelColumnWidth,
            viewportHeight: viewportHeight,
            concurrentPanelCount: concurrentPanelCount
        ) {
            return .liveTicker(maxLines: defaultTickerLines)
        }
        return .expandedScrollable(maxHeight: maxExpandedHeight(viewportHeight: viewportHeight, isNarrow: isNarrow))
    }

    /// 抽取流式思考末尾 `maxLines` 行非空实时摘录（仅扫描尾段 1,200 字符，零全量扫描开销）。
    static func liveTailExcerpt(from reasoning: String, maxLines: Int = defaultTickerLines) -> String {
        guard !reasoning.isEmpty, maxLines > 0 else { return "" }
        let tailSlice = reasoning.count > 1_200 ? String(reasoning.suffix(1_200)) : reasoning
        let nonEmpty = tailSlice
            .split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        guard !nonEmpty.isEmpty else { return "" }
        return nonEmpty.suffix(maxLines).joined(separator: "\n")
    }
}

/// 可折叠的「💭 思考过程」区块。供 live 回答卡(ResponseColumnView)、历史卡
/// (HistoricalResponseCard)、Chair/Summary 卡复用。
/// - 单模型正常竖屏 streaming 期间默认展开（动态封顶高度并自动滚底）；
/// - 多模型并发列或 Duo 矮横屏默认展示零嵌套 ScrollView 的 3–4 行实时尾窗，点击即可展开全文；
/// - 生成结束自动收起。
struct ReasoningDisclosure: View {
    let reasoning: String
    var streaming: Bool = false
    var tint: Color = .purple

    @State private var userExpanded: Bool? = nil
    @Environment(\.panelColumnWidth) private var panelColumnWidth
    @Environment(\.duoViewportMetrics) private var viewportMetrics
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    /// 流式时只渲染最新一段思考文本。完整 reasoning 仍保存在 ResponseState 里,结束后可展开查看。
    /// 这样扩展思考模型输出几十 KB 时,不会每次 UI flush 都让单个 Text 重测全文。
    private static let liveVisibleReasoningChars = 8_000

    private var isNarrow: Bool {
        horizontalSizeClass == .compact || (panelColumnWidth.isFinite && panelColumnWidth > 0 && panelColumnWidth < 500)
    }

    private var displayMode: ReasoningDisplayPolicy.Mode {
        ReasoningDisplayPolicy.resolve(
            isThinkingActive: streaming,
            userExpanded: userExpanded,
            panelColumnWidth: panelColumnWidth,
            viewportHeight: viewportMetrics.size.height,
            isNarrow: isNarrow
        )
    }

    private var isFullExpanded: Bool {
        if case .expandedScrollable = displayMode { return true }
        return false
    }

    /// 渲染用文本:实时流式已在 ResponseState.flushPending 封顶,但更早落盘的历史 reasoning 可能超长。
    /// 再兜一层,避免单个 Text(reasoning) 整段测量烧 CPU(与 ResponseState.maxReasoningChars 对齐)。
    private var displayReasoning: String {
        if streaming, Self.isLonger(reasoning, than: Self.liveVisibleReasoningChars) {
            return "…\n" + String(reasoning.suffix(Self.liveVisibleReasoningChars))
        }
        if Self.isLonger(reasoning, than: ResponseState.maxReasoningChars) {
            return String(reasoning.prefix(ResponseState.maxReasoningChars)) + "…"
        }
        return reasoning
    }

    private var countLabel: String {
        let count = reasoning.utf16.count
        return count >= 10_000 ? "\(count / 1000)k 字" : "\(count) 字"
    }

    var body: some View {
        if !reasoning.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        userExpanded = !isFullExpanded
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "brain")
                            .font(.caption.weight(.bold))
                        Text("思考过程")
                            .font(.caption.weight(.bold))
                        if streaming {
                            ProgressView().controlSize(.mini)
                        } else {
                            Text(countLabel)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 4)
                        if case .liveTicker = displayMode {
                            Text("展开全文")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(tint.opacity(0.85))
                        }
                        Image(systemName: isFullExpanded ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.bold))
                    }
                    .foregroundStyle(tint)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background(tint.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(tint.opacity(0.20), lineWidth: 1)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isFullExpanded ? "收起思考过程" : "展开思考过程")

                switch displayMode {
                case .collapsed:
                    EmptyView()
                case .liveTicker(let maxLines):
                    let excerpt = ReasoningDisplayPolicy.liveTailExcerpt(from: reasoning, maxLines: maxLines)
                    if !excerpt.isEmpty {
                        Text(excerpt)
                            .font(.system(.caption, design: .default))
                            .lineSpacing(3)
                            .foregroundStyle(.secondary)
                            .lineLimit(maxLines)
                            .truncationMode(.head)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(tint.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .contentShape(Rectangle())
                            .onTapGesture {
                                withAnimation(.easeInOut(duration: 0.18)) { userExpanded = true }
                            }
                    }
                case .expandedScrollable(let maxHeight):
                    ScrollView {
                        Text(displayReasoning)
                            .font(.system(.caption, design: .default))
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                    }
                    .defaultScrollAnchor(.bottom)
                    .frame(maxHeight: maxHeight)
                    .background(tint.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onChange(of: streaming) { _, nowStreaming in
                if !nowStreaming {
                    withAnimation(.easeInOut(duration: 0.18)) { userExpanded = nil }
                }
            }
        }
    }

    private static func isLonger(_ text: String, than limit: Int) -> Bool {
        guard let idx = text.index(text.startIndex, offsetBy: limit, limitedBy: text.endIndex) else {
            return false
        }
        return idx < text.endIndex
    }
}

/// 单轮成本 / token 角标。查得到单价显示「$0.0012 · 1.2k tok」,查不到只显示 token 数。
struct TokenCostPill: View {
    let usage: TurnTokenUsage
    let model: String
    let providerKind: ProviderKind

    var body: some View {
        let total = usage.input + usage.output
        let cost = ProviderModelCatalog.estimatedCost(
            model: model, providerKind: providerKind,
            input: usage.input, output: usage.output
        )
        Label(label(total: total, cost: cost), systemImage: "dollarsign.circle")
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .monospacedDigit()
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.secondary.opacity(0.08), in: Capsule())
            .help(helpText(cost: cost))
    }

    private func label(total: Int, cost: Double?) -> String {
        var s = Self.formatTokens(total)
        if let cost { s = "\(Self.formatCost(cost)) · \(s)" }
        if usage.cachedInput > 0 {
            let pct = usage.input > 0 ? Int((Double(usage.cachedInput) * 100 / Double(usage.input)).rounded()) : 0
            let n = usage.cachedInput >= 1000 ? String(format: "%.1fk", Double(usage.cachedInput) / 1000) : "\(usage.cachedInput)"
            s += " · 缓存 \(n)(\(pct)%)"
        }
        return s
    }

    private func helpText(cost: Double?) -> String {
        var t = "输入 \(usage.input) · 输出 \(usage.output) token"
        if usage.cachedInput > 0 { t += " · 命中缓存 \(usage.cachedInput)(输入里已含)" }
        t += cost != nil ? "(估算成本,实际以账单为准)" : "(该模型无内置单价)"
        return t
    }

    static func formatTokens(_ n: Int) -> String {
        if n >= 1000 {
            return String(format: "%.1fk tok", Double(n) / 1000)
        }
        return "\(n) tok"
    }

    static func formatCost(_ usd: Double) -> String {
        if usd >= 0.01 {
            return String(format: "$%.2f", usd)
        } else if usd > 0 {
            return String(format: "$%.4f", usd)
        }
        return "$0"
    }
}
