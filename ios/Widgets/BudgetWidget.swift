import SwiftUI
import WidgetKit

/// 用量 / 预算小组件：本月花费 vs 预算上限仪表盘 + 锁屏仪表 + 工作台快捷入口。
/// 数据来自 App Group 容器里的 JSON 快照（主 app 的 WidgetBridge 在用量更新时写入）。
struct BudgetWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KownBudget", provider: BudgetProvider()) { entry in
            BudgetView(entry: entry)
        }
        .configurationDisplayName("本月用量")
        .description("本月 API 花费与预算上限，支持桌面与锁屏一眼掌握开销。")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular
        ])
    }
}

struct BudgetEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetBridge.BudgetSnapshot?
}

struct BudgetProvider: TimelineProvider {
    func placeholder(in context: Context) -> BudgetEntry {
        BudgetEntry(date: .now, snapshot: WidgetBridge.BudgetSnapshot(
            monthSpendUSD: 3.42, monthlyCapUSD: 10, updatedAt: .now))
    }

    func getSnapshot(in context: Context, completion: @escaping (BudgetEntry) -> Void) {
        completion(BudgetEntry(date: .now, snapshot: WidgetBridge.loadBudget()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BudgetEntry>) -> Void) {
        // 主要靠主 app 用量更新后 reloadAllTimelines;这里兜底每小时自刷一次。
        let entry = BudgetEntry(date: .now, snapshot: WidgetBridge.loadBudget())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
    }
}

private enum BudgetLinks {
    static let workspace = URL(string: "kown://workspace")!
    static let newCouncil = URL(string: "kown://new?mode=council")!
}

private struct BudgetView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: BudgetEntry

    private var isDark: Bool { colorScheme == .dark }
    private var isAccented: Bool { renderingMode == .accented }

    private var isAccessory: Bool {
        family == .accessoryCircular || family == .accessoryRectangular
    }

    private var primaryText: Color {
        if isAccented { return .primary }
        return isDark ? .white : Color(red: 0.09, green: 0.12, blue: 0.18)
    }

    private var secondaryText: Color {
        if isAccented { return .secondary }
        return isDark ? Color.white.opacity(0.76) : Color(red: 0.34, green: 0.39, blue: 0.48)
    }

    private var pillSurface: Color {
        if isAccented { return Color.white.opacity(0.08) }
        return isDark ? Color.white.opacity(0.10) : Color.black.opacity(0.06)
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                accessoryCircularView
            case .accessoryRectangular:
                accessoryRectangularView
            case .systemMedium:
                mediumView
            default:
                smallView
            }
        }
        .containerBackground(for: .widget) {
            if isAccessory {
                Color.clear
            } else {
                LinearGradient(
                    colors: isDark
                        ? [Color(red: 0.08, green: 0.11, blue: 0.15), Color(red: 0.10, green: 0.14, blue: 0.19)]
                        : [Color(red: 0.95, green: 0.98, blue: 0.99), Color(red: 0.93, green: 0.96, blue: 0.98)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .widgetURL(BudgetLinks.workspace)
    }

    private func gaugeColor(spend: Double, cap: Double) -> Color {
        guard cap > 0 else { return isDark ? Color(red: 0.32, green: 0.82, blue: 0.98) : .blue }
        if spend >= cap { return Color(red: 0.98, green: 0.36, blue: 0.40) }
        if spend >= cap * 0.8 { return Color(red: 1.00, green: 0.66, blue: 0.22) }
        return Color(red: 0.24, green: 0.84, blue: 0.52)
    }

    /// 跨自然月或超过 48 小时的用量快照判定为过期缓存，友好提示用户打开 App 同步最新账单。
    private func isDifferentMonth(_ updatedAt: Date) -> Bool {
        !Calendar.current.isDate(updatedAt, equalTo: entry.date, toGranularity: .month)
    }

    private func isStaleCache(_ updatedAt: Date) -> Bool {
        isDifferentMonth(updatedAt) || entry.date.timeIntervalSince(updatedAt) > 48 * 3600
    }

    private func staleHint(for updatedAt: Date) -> String {
        isDifferentMonth(updatedAt) ? "上月缓存 · 打开同步" : "缓存待同步 · 轻点更新"
    }

    // MARK: - 小尺寸

    @ViewBuilder
    private var smallView: some View {
        if let snap = entry.snapshot {
            let isPrevMonth = isDifferentMonth(snap.updatedAt)
            let spend = isPrevMonth ? 0 : max(0, snap.monthSpendUSD)
            let cap = max(0, snap.monthlyCapUSD)
            let tint = gaugeColor(spend: spend, cap: cap)
            let isOverBudget = cap > 0 && spend >= cap
            let stale = isStaleCache(snap.updatedAt)

            VStack(spacing: 6) {
                HStack(spacing: 4) {
                    Text("本月用量")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(secondaryText)
                    Spacer(minLength: 0)
                    Image(systemName: stale ? "clock.arrow.circlepath" : (isOverBudget ? "exclamationmark.triangle.fill" : "chart.bar.fill"))
                        .font(.caption2)
                        .foregroundStyle(stale ? secondaryText : tint)
                        .widgetAccentable()
                }

                Spacer(minLength: 0)

                if cap > 0 {
                    Gauge(value: min(spend, cap), in: 0...cap) {
                        Text("预算")
                    } currentValueLabel: {
                        Text(verbatim: String(format: "%.0f%%", min(spend / cap * 100, 999)))
                            .font(.system(.callout, design: .rounded).bold())
                            .foregroundStyle(primaryText)
                    }
                    .gaugeStyle(.accessoryCircular)
                    .tint(tint)
                    .widgetAccentable()

                    Text(verbatim: String(format: "$%.2f / $%.0f", spend, cap))
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(primaryText)
                    if stale {
                        Text(staleHint(for: snap.updatedAt))
                            .font(.caption2)
                            .foregroundStyle(secondaryText)
                            .lineLimit(1)
                    } else if isOverBudget {
                        Label("已超预算", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(tint)
                            .widgetAccentable()
                    } else {
                        Text(verbatim: String(format: "剩余 $%.2f", max(0, cap - spend)))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(secondaryText)
                    }
                } else {
                    Image(systemName: "dollarsign.circle.fill")
                        .font(.title2)
                        .foregroundStyle(tint)
                        .widgetAccentable()
                    Text(verbatim: String(format: "$%.2f", spend))
                        .font(.system(.title3, design: .rounded).bold().monospacedDigit())
                        .foregroundStyle(primaryText)
                    Text(stale ? staleHint(for: snap.updatedAt) : "未设月度上限")
                        .font(.caption2)
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            emptySmall
        }
    }

    // MARK: - 中尺寸：仪表盘 + 快捷入口

    @ViewBuilder
    private var mediumView: some View {
        if let snap = entry.snapshot {
            let isPrevMonth = isDifferentMonth(snap.updatedAt)
            let spend = isPrevMonth ? 0 : max(0, snap.monthSpendUSD)
            let cap = max(0, snap.monthlyCapUSD)
            let tint = gaugeColor(spend: spend, cap: cap)
            let isOverBudget = cap > 0 && spend >= cap
            let stale = isStaleCache(snap.updatedAt)

            HStack(spacing: 14) {
                VStack(spacing: 6) {
                    if cap > 0 {
                        Gauge(value: min(spend, cap), in: 0...cap) {
                            Text("预算")
                        } currentValueLabel: {
                            Text(verbatim: String(format: "%.0f%%", min(spend / cap * 100, 999)))
                                .font(.system(.body, design: .rounded).bold())
                                .foregroundStyle(primaryText)
                        }
                        .gaugeStyle(.accessoryCircular)
                        .scaleEffect(1.12)
                        .tint(tint)
                        .widgetAccentable()
                    } else {
                        Image(systemName: "dollarsign.circle.fill")
                            .font(.largeTitle)
                            .foregroundStyle(tint)
                            .widgetAccentable()
                    }
                    Text(isOverBudget ? "超出预算" : "本月预算")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(isOverBudget ? tint : secondaryText)
                        .widgetAccentable(isOverBudget)
                }
                .frame(width: 84)

                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 6) {
                        Text(verbatim: String(format: "$%.2f", spend))
                            .font(.system(.title2, design: .rounded).bold().monospacedDigit())
                            .foregroundStyle(primaryText)
                        if isOverBudget {
                            Image(systemName: "exclamationmark.triangle.fill")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(tint)
                                .widgetAccentable()
                        }
                    }
                    Text(stale
                         ? staleHint(for: snap.updatedAt)
                         : (cap > 0
                            ? String(format: "上限 $%.0f · 剩余 $%.2f", cap, max(0, cap - spend))
                            : "尚未设置月度预算上限"))
                        .font(.caption)
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)

                    Spacer(minLength: 0)

                    HStack(spacing: 6) {
                        Link(destination: BudgetLinks.workspace) {
                            Label(stale ? "同步用量" : "打开工作台", systemImage: stale ? "arrow.clockwise" : "square.grid.2x2.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(primaryText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(pillSurface, in: Capsule())
                        }
                        .buttonStyle(.plain)

                        Link(destination: BudgetLinks.newCouncil) {
                            Label("议会对比", systemImage: "person.3.fill")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(primaryText)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(pillSurface, in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            emptySmall
        }
    }

    private var emptySmall: some View {
        VStack(spacing: 6) {
            Image(systemName: "chart.pie.fill")
                .font(.title2)
                .foregroundStyle(secondaryText)
            Text("暂无用量数据")
                .font(.caption.weight(.semibold))
                .foregroundStyle(primaryText)
            Text("发起一次对话后自动同步")
                .font(.caption2)
                .foregroundStyle(secondaryText)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - 锁屏家族

    private var accessoryCircularView: some View {
        let spend = max(0, entry.snapshot?.monthSpendUSD ?? 0)
        let cap = max(0, entry.snapshot?.monthlyCapUSD ?? 0)
        return Group {
            if cap > 0 {
                Gauge(value: min(spend, cap), in: 0...cap) {
                    Text("Kown")
                } currentValueLabel: {
                    Text(verbatim: String(format: "%.0f%%", min(spend / cap * 100, 999)))
                        .font(.caption2.bold().monospacedDigit())
                }
                .gaugeStyle(.accessoryCircular)
            } else {
                ZStack {
                    AccessoryWidgetBackground()
                    VStack(spacing: 1) {
                        Text("Kown")
                            .font(.system(size: 8.5, weight: .bold))
                        Text(verbatim: String(format: "$%.1f", spend))
                            .font(.caption2.bold().monospacedDigit())
                    }
                }
            }
        }
    }

    private var accessoryRectangularView: some View {
        let spend = max(0, entry.snapshot?.monthSpendUSD ?? 0)
        let cap = max(0, entry.snapshot?.monthlyCapUSD ?? 0)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 4) {
                Image(systemName: "chart.bar.fill")
                    .font(.caption2)
                Text("Kown 本月用量")
                    .font(.caption.weight(.bold))
            }
            if cap > 0 {
                Text(verbatim: String(format: "$%.2f / $%.0f", spend, cap))
                    .font(.caption2.monospacedDigit())
                ProgressView(value: min(spend / cap, 1.0))
            } else {
                Text(verbatim: String(format: "已花费 $%.2f · 未设上限", spend))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
