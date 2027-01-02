import SwiftUI

/// 接力流水线(MoA)结果视图:把各阶段(起草 → 批判改写 → 润色定稿)按时间线展示,
/// 每站标注用了哪个厂商模型;最后一个有内容的阶段作为「定稿」高亮、默认展开,前序阶段默认折叠。
/// 视觉对齐 `SynthesisCard` / `SelfRevisionCard`(material + 渐变描边)。
struct RelayStagesView: View {
    let result: RelayResult

    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    private var tint: Color { Color(red: 0.28, green: 0.50, blue: 0.86) }

    /// 7.6" 书本展开态：拆分为「左栏时间线与前序阶段 | 24pt 折痕槽 | 右栏定稿全文」。
    static func usesHingeSplitLayout(
        duoContext: iPhoneDuoLayoutContext,
        stageCount: Int,
        hasFinalStage: Bool,
        availableWidth: CGFloat
    ) -> Bool {
        guard duoContext.hasVerticalHinge, stageCount >= 2, hasFinalStage else { return false }
        return availableWidth <= 0 || availableWidth >= 600
    }

    /// 最后一个有内容的阶段下标(= 定稿),没有则 nil。
    private var finalIndex: Int? {
        for i in stride(from: result.stages.count - 1, through: 0, by: -1) {
            if !result.stages[i].text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return i }
        }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Image(systemName: "arrow.triangle.turn.up.right.diamond")
                    .font(.caption.weight(.bold)).foregroundStyle(tint)
                Text("接力精炼 · 多模型流水线").font(.caption.weight(.bold)).foregroundStyle(tint)
                Spacer()
                Text("\(result.stages.count) 站").font(.caption2.weight(.bold)).foregroundStyle(tint)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(tint.opacity(0.11), in: Capsule())
            }

            if let finalIdx = finalIndex,
               Self.usesHingeSplitLayout(
                   duoContext: duoContext,
                   stageCount: result.stages.count,
                   hasFinalStage: true,
                   availableWidth: chatColumnWidth
               ) {
                let precedingStages = Array(result.stages.enumerated()).filter { $0.offset != finalIdx }
                let finalStage = result.stages[finalIdx]
                PanelGridRowLayout(
                    columnCount: 2,
                    columnSpacing: iPhoneDuoSpec.innerHingeSafeGutter,
                    rowSpacing: 10,
                    equalizesRowHeights: false
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("前序阶段 · 时间线")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        ForEach(precedingStages, id: \.element.id) { _, stage in
                            StageRow(stage: stage, isFinal: false, tint: tint)
                        }
                    }
                    StageRow(stage: finalStage, isFinal: true, tint: tint)
                }
            } else {
                ForEach(Array(result.stages.enumerated()), id: \.element.id) { idx, stage in
                    StageRow(stage: stage, isFinal: idx == finalIndex, tint: tint)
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
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
    }

    private struct StageRow: View {
        let stage: RelayResult.Stage
        let isFinal: Bool
        let tint: Color
        @State private var expanded: Bool
        @State private var copiedStage = false

        init(stage: RelayResult.Stage, isFinal: Bool, tint: Color) {
            self.stage = stage
            self.isFinal = isFinal
            self.tint = tint
            // 定稿默认展开,前序阶段默认折叠(只看定稿的人不被打扰,想看过程能展开)。
            _expanded = State(initialValue: isFinal)
        }

        private var hasText: Bool {
            !stage.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 8) {
                Button {
                    withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: kindIcon)
                            .font(.caption.weight(.bold))
                            .foregroundStyle(tint)
                            .frame(width: 22, height: 22)
                            .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(stage.title).font(.callout.weight(.bold)).foregroundStyle(.primary)
                                if isFinal {
                                    Text("定稿").font(.caption2.weight(.bold)).foregroundStyle(.white)
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(tint, in: Capsule())
                                }
                            }
                            Text(stage.modelLabel).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 6)
                        if hasText {
                            Text(ResponseCardMetrics.formattedCharCount(stage.text.count))
                                .font(.caption2.weight(.medium).monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                        if stage.error != nil && !hasText {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption2.weight(.bold)).foregroundStyle(.orange)
                        }
                        if hasText {
                            Image(systemName: expanded ? "chevron.up" : "chevron.down")
                                .font(.caption2.weight(.bold)).foregroundStyle(.secondary)
                        }
                    }
                    .frame(minHeight: TapTarget.chipHeight)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!hasText)

                if let error = stage.error, !hasText {
                    ResponseErrorDiagnosisCard(
                        errorMessage: error,
                        tint: tint
                    )
                }
                if hasText, expanded {
                    MarkdownText(text: stage.text)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            Platform.copyText(stage.text)
                            withAnimation(.easeInOut(duration: 0.14)) { copiedStage = true }
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.2))
                                withAnimation(.easeInOut(duration: 0.14)) { copiedStage = false }
                            }
                        } label: {
                            Label(copiedStage ? "已复制" : "复制本阶段", systemImage: copiedStage ? "checkmark" : "doc.on.doc")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(copiedStage ? .green : .secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .frame(minHeight: TapTarget.chipHeight)
                                .background((copiedStage ? Color.green : Color.secondary).opacity(0.10), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("复制\(stage.title)阶段输出")
                    }
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                (isFinal ? tint.opacity(0.08) : Color.secondary.opacity(0.06)),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                if isFinal {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(tint.opacity(0.22), lineWidth: 1)
                }
            }
        }

        private var kindIcon: String {
            switch stage.kind {
            case "draft":    return "pencil.line"
            case "critique": return "arrow.triangle.2.circlepath"
            case "polish":   return "wand.and.stars"
            default:          return "circle.fill"
            }
        }
    }
}
