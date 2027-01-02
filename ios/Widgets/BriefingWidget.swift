import SwiftUI
import WidgetKit

/// 晨间简报小组件：显示最近一份晨报的标题、核心要点与快捷深链入口。
/// 数据来自 App Group 容器里的 JSON 快照（主 app 的 WidgetBridge 在晨报生成后写入）。
struct BriefingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KownBriefing", provider: BriefingProvider()) { entry in
            BriefingView(entry: entry)
        }
        .configurationDisplayName("晨间简报")
        .description("最近一份晨报的核心要点，并支持一键进入工作台或议会深入追问。")
        .supportedFamilies([.systemMedium, .systemLarge, .accessoryRectangular])
    }
}

struct BriefingEntry: TimelineEntry {
    let date: Date
    let snapshot: WidgetBridge.BriefingSnapshot?
}

struct BriefingProvider: TimelineProvider {
    func placeholder(in context: Context) -> BriefingEntry {
        BriefingEntry(date: .now, snapshot: WidgetBridge.BriefingSnapshot(
            title: "今日晨报",
            points: [
                "09:30 产品周会，提前备好进度页",
                "订阅话题：Swift 6.2 发布要点",
                "AI 动态：多模型并发评估基准更新"
            ],
            generatedAt: .now
        ))
    }

    func getSnapshot(in context: Context, completion: @escaping (BriefingEntry) -> Void) {
        completion(BriefingEntry(date: .now, snapshot: WidgetBridge.loadBriefing()))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<BriefingEntry>) -> Void) {
        // 主要靠主 app 写完快照后 reloadAllTimelines;这里再兜底每小时自刷一次。
        let entry = BriefingEntry(date: .now, snapshot: WidgetBridge.loadBriefing())
        completion(Timeline(entries: [entry], policy: .after(.now.addingTimeInterval(3600))))
    }
}

private enum BriefingLinks {
    static let workspace = URL(string: "kown://workspace")!
    static let newCouncil = URL(string: "kown://new?mode=council")!
    static let voice = URL(string: "kown://voice")!
}

private struct BriefingView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode
    let entry: BriefingEntry

    private var isDark: Bool { colorScheme == .dark }
    private var isAccented: Bool { renderingMode == .accented }
    private var maxPoints: Int { family == .systemLarge ? 5 : 3 }

    private var primaryText: Color {
        if isAccented { return .primary }
        return isDark ? .white : Color(red: 0.10, green: 0.12, blue: 0.18)
    }

    private var secondaryText: Color {
        if isAccented { return .secondary }
        return isDark ? Color.white.opacity(0.75) : Color(red: 0.34, green: 0.39, blue: 0.48)
    }

    private var pillBackground: Color {
        if isAccented { return Color.white.opacity(0.08) }
        return isDark ? Color.white.opacity(0.11) : Color.black.opacity(0.06)
    }

    var body: some View {
        Group {
            if family == .accessoryRectangular {
                accessoryView
            } else if let snap = entry.snapshot {
                content(snap)
            } else {
                empty
            }
        }
        .containerBackground(for: .widget) {
            if family == .accessoryRectangular {
                Color.clear
            } else {
                LinearGradient(
                    colors: isDark
                        ? [Color(red: 0.10, green: 0.11, blue: 0.16), Color(red: 0.13, green: 0.12, blue: 0.18)]
                        : [Color(red: 0.99, green: 0.97, blue: 0.94), Color(red: 0.96, green: 0.97, blue: 1.00)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
        .widgetURL(BriefingLinks.workspace)
    }

    private func isSnapshotStale(_ snap: WidgetBridge.BriefingSnapshot) -> Bool {
        !Calendar.current.isDate(snap.generatedAt, inSameDayAs: entry.date)
            || entry.date.timeIntervalSince(snap.generatedAt) > 24 * 3600
    }

    private func staleBadgeLabel(for generatedAt: Date) -> String {
        if Calendar.current.isDateInYesterday(generatedAt) {
            return "昨日缓存"
        }
        return "待更新"
    }

    private func content(_ snap: WidgetBridge.BriefingSnapshot) -> some View {
        let accent = isDark ? Color(red: 1.0, green: 0.72, blue: 0.30) : Color(red: 0.88, green: 0.48, blue: 0.06)
        let isStale = isSnapshotStale(snap)

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: isStale ? "clock.arrow.circlepath" : "sun.max.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(isStale ? secondaryText : accent)
                    .widgetAccentable()
                Text(snap.title)
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if isStale {
                    Text(staleBadgeLabel(for: snap.generatedAt))
                        .font(.system(size: 9.5, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(pillBackground, in: Capsule())
                } else {
                    Text(snap.generatedAt, style: .date)
                        .font(.caption2)
                        .foregroundStyle(secondaryText)
                }
            }

            Rectangle()
                .fill(isDark ? Color.white.opacity(0.14) : Color.black.opacity(0.08))
                .frame(height: 0.75)

            if snap.points.isEmpty {
                Text("本次简报暂无要点摘要，轻点打开工作台查看完整内容或重新生成。")
                    .font(.caption)
                    .foregroundStyle(secondaryText)
                    .lineLimit(2)
            } else {
                VStack(alignment: .leading, spacing: family == .systemLarge ? 6 : 4) {
                    ForEach(Array(snap.points.prefix(maxPoints).enumerated()), id: \.offset) { _, point in
                        HStack(alignment: .top, spacing: 6) {
                            Circle()
                                .fill(accent)
                                .frame(width: 4.5, height: 4.5)
                                .padding(.top, 5)
                                .widgetAccentable()
                            Text(point)
                                .font(.caption)
                                .foregroundStyle(primaryText.opacity(0.94))
                                .lineLimit(family == .systemLarge ? 2 : 1)
                        }
                    }
                }
            }

            Spacer(minLength: 2)

            HStack(spacing: 6) {
                footerLink(url: BriefingLinks.workspace, icon: "square.grid.2x2.fill", title: isStale ? "刷新晨报" : "打开工作台")
                footerLink(url: BriefingLinks.newCouncil, icon: "person.3.fill", title: "议会追问")
                if family == .systemLarge {
                    footerLink(url: BriefingLinks.voice, icon: "waveform", title: "语音速问")
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func footerLink(url: URL, icon: String, title: String) -> some View {
        Link(destination: url) {
            HStack(spacing: 4) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .bold))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .lineLimit(1)
            }
            .foregroundStyle(primaryText)
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(pillBackground, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private var empty: some View {
        VStack(spacing: 8) {
            Image(systemName: "sun.haze.fill")
                .font(.title2)
                .foregroundStyle(isDark ? Color(red: 1.0, green: 0.72, blue: 0.30) : .orange)
                .widgetAccentable()
            Text("还没有晨间简报")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(primaryText)
            Text("前往工作台开启每日定时晨报")
                .font(.caption2)
                .foregroundStyle(secondaryText)
            HStack(spacing: 8) {
                footerLink(url: BriefingLinks.workspace, icon: "square.grid.2x2.fill", title: "打开工作台")
                footerLink(url: BriefingLinks.newCouncil, icon: "person.3.fill", title: "新建议会")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var accessoryView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "sun.max.fill")
                    .font(.caption2.weight(.bold))
                Text(entry.snapshot?.title ?? "Kown 晨间简报")
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            Text(entry.snapshot?.points.first ?? "轻点打开工作台配置每日晨报")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
