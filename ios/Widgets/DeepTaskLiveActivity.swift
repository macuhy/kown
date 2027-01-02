#if canImport(ActivityKit)
import ActivityKit
import SwiftUI
import WidgetKit

/// 全模式交互式 Live Activity 的 UI：锁屏卡片 + 灵动岛（compact / minimal / expanded）。
///
/// 支持模式：议会并发、多轮辩论、擂台淘汰赛、深入研究、实时会议纪要。
/// - 轻点锁屏卡片或灵动岛通过 `kown://open?id=<conversationID>` 直达对应会话；
/// - 运行中展示多模型/轮次进度与交互式 `StopLiveActivityTaskIntent`「停止任务」按钮。
struct DeepTaskLiveActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: DeepTaskActivityAttributes.self) { context in
            LockScreenActivityView(context: context)
                .widgetURL(context.attributes.deepLinkURL)
                .activityBackgroundTint(Color(red: 0.08, green: 0.10, blue: 0.15).opacity(0.90))
                .activitySystemActionForegroundColor(.white)
        } dynamicIsland: { context in
            let mode = context.state.resolvedMode(fallback: context.attributes.mode)
            let accent = activityAccentColor(mode: mode, state: context.state)
            let icon = activitySymbolName(mode: mode, state: context.state)

            return DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    HStack(spacing: 5) {
                        Image(systemName: icon)
                            .font(.caption.weight(.bold))
                        Text(mode.displayName)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                    }
                    .foregroundStyle(accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(accent.opacity(0.18), in: Capsule())
                }

                DynamicIslandExpandedRegion(.trailing) {
                    Text(context.state.compactTrailingText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(0.92))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }

                DynamicIslandExpandedRegion(.center) {
                    Text(context.attributes.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                }

                DynamicIslandExpandedRegion(.bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(context.state.statusSummaryText)
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                Text(activityPhaseText(state: context.state, isStale: context.isStale))
                                    .font(.caption2)
                                    .foregroundStyle(activityIsPausedInBackground(state: context.state, isStale: context.isStale) ? Color.orange.opacity(0.92) : .white.opacity(0.75))
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if !context.state.completed && !context.state.cancelled {
                                Button(
                                    intent: StopLiveActivityTaskIntent(
                                        taskID: context.attributes.taskID,
                                        conversationID: context.attributes.conversationID
                                    )
                                ) {
                                    Label("停止", systemImage: "stop.fill")
                                        .font(.caption2.weight(.bold))
                                        .foregroundStyle(.white)
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 5)
                                        .background(Color.red.opacity(0.85), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            } else {
                                Text(context.state.cancelled ? "已停止" : "查看结果")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(accent.opacity(0.18), in: Capsule())
                            }
                        }

                        if context.state.totalModels > 0 || context.state.totalRounds > 0 || context.state.completed {
                            ProgressView(value: context.state.progressFraction)
                                .tint(accent)
                        }
                    }
                    .padding(.top, 2)
                }
            } compactLeading: {
                Image(systemName: icon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accent)
            } compactTrailing: {
                Text(context.state.compactTrailingText)
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(context.state.completed || context.state.cancelled ? accent : .white)
            } minimal: {
                Image(systemName: icon)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(accent)
            }
            .widgetURL(context.attributes.deepLinkURL)
            .keylineTint(accent)
        }
    }
}

/// 运行中卡片过了 staleDate 仍无新帧时的温和提示文案。
private let activityStalePhaseText = "后台已暂停 · 轻点返回继续"

/// 是否处于「运行中但已过期」态(已完成 / 已停止的终态不提示)。
private func activityIsPausedInBackground(
    state: DeepTaskActivityAttributes.ContentState,
    isStale: Bool
) -> Bool {
    isStale && !state.completed && !state.cancelled
}

/// 灵动岛展开区的阶段文案:过期时换成暂停提示,否则展示原 phase。
private func activityPhaseText(
    state: DeepTaskActivityAttributes.ContentState,
    isStale: Bool
) -> String {
    activityIsPausedInBackground(state: state, isStale: isStale) ? activityStalePhaseText : state.phase
}

private func activitySymbolName(
    mode: DeepTaskActivityMode,
    state: DeepTaskActivityAttributes.ContentState
) -> String {
    if state.cancelled { return "stop.circle.fill" }
    if state.completed { return "checkmark.circle.fill" }
    return mode.symbolName
}

private func activityAccentColor(
    mode: DeepTaskActivityMode,
    state: DeepTaskActivityAttributes.ContentState
) -> Color {
    if state.cancelled { return Color(red: 0.98, green: 0.38, blue: 0.42) }
    if state.completed { return Color(red: 0.28, green: 0.88, blue: 0.52) }
    switch mode {
    case .council:
        return Color(red: 0.48, green: 0.56, blue: 1.00)
    case .debate:
        return Color(red: 1.00, green: 0.60, blue: 0.24)
    case .tournament:
        return Color(red: 0.98, green: 0.78, blue: 0.24)
    case .deepResearch:
        return Color(red: 0.76, green: 0.52, blue: 1.00)
    case .meetingTranscription:
        return Color(red: 0.26, green: 0.88, blue: 0.80)
    }
}

private struct LockScreenActivityView: View {
    @Environment(\.isLuminanceReduced) private var isLuminanceReduced
    let context: ActivityViewContext<DeepTaskActivityAttributes>

    var body: some View {
        let mode = context.state.resolvedMode(fallback: context.attributes.mode)
        let accent = activityAccentColor(mode: mode, state: context.state)
        let icon = activitySymbolName(mode: mode, state: context.state)
        let titleOpacity: Double = isLuminanceReduced ? 0.78 : 1.0
        let subtitleOpacity: Double = isLuminanceReduced ? 0.68 : 0.92
        let phaseOpacity: Double = isLuminanceReduced ? 0.56 : 0.72
        let badgeFillOpacity: Double = isLuminanceReduced ? 0.10 : 0.18

        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                HStack(spacing: 5) {
                    Image(systemName: icon)
                        .font(.caption.weight(.bold))
                    Text("Kown · \(mode.displayName)")
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                .foregroundStyle(accent.opacity(isLuminanceReduced ? 0.80 : 1.0))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(accent.opacity(badgeFillOpacity), in: Capsule())

                Spacer(minLength: 4)

                Text(context.state.compactTrailingText)
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.70 : 0.88))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(Color.white.opacity(isLuminanceReduced ? 0.08 : 0.12), in: Capsule())
            }

            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(context.attributes.title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.white.opacity(titleOpacity))
                        .lineLimit(1)

                    Text(context.state.statusSummaryText)
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(.white.opacity(subtitleOpacity))
                        .lineLimit(1)

                    if activityIsPausedInBackground(state: context.state, isStale: context.isStale) {
                        // staleDate 已过仍未收到新帧:App 多半被系统挂起,温和提示用户回 App 继续。
                        Label(activityStalePhaseText, systemImage: "pause.circle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(Color.orange.opacity(isLuminanceReduced ? 0.72 : 0.92))
                            .lineLimit(1)
                    } else if context.state.phase != context.state.statusSummaryText {
                        Text(context.state.phase)
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(phaseOpacity))
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 0)

                if !context.state.completed && !context.state.cancelled {
                    Button(
                        intent: StopLiveActivityTaskIntent(
                            taskID: context.attributes.taskID,
                            conversationID: context.attributes.conversationID
                        )
                    ) {
                        HStack(spacing: 4) {
                            Image(systemName: "stop.fill")
                                .font(.caption2.weight(.bold))
                            Text("停止任务")
                                .font(.caption2.weight(.bold))
                        }
                        .foregroundStyle(.white.opacity(isLuminanceReduced ? 0.80 : 1.0))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 7)
                        .background(
                            Color.red.opacity(isLuminanceReduced ? 0.28 : 0.84),
                            in: Capsule()
                        )
                        .overlay {
                            Capsule()
                                .strokeBorder(
                                    isLuminanceReduced ? Color.red.opacity(0.55) : Color.white.opacity(0.18),
                                    lineWidth: isLuminanceReduced ? 1.0 : 0.75
                                )
                        }
                    }
                    .buttonStyle(.plain)
                } else {
                    HStack(spacing: 4) {
                        Image(systemName: context.state.cancelled ? "xmark.circle.fill" : "arrow.up.forward.circle.fill")
                            .font(.caption.weight(.bold))
                        Text(context.state.cancelled ? "已停止" : "打开会话")
                            .font(.caption2.weight(.semibold))
                    }
                    .foregroundStyle(accent.opacity(isLuminanceReduced ? 0.80 : 1.0))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 6)
                    .background(accent.opacity(badgeFillOpacity), in: Capsule())
                }
            }

            if context.state.totalModels > 0 || context.state.totalRounds > 0 || context.state.completed {
                ProgressView(value: context.state.progressFraction)
                    .tint(accent.opacity(isLuminanceReduced ? 0.72 : 1.0))
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
    }
}
#endif
