import SwiftUI
import WidgetKit

/// 桌面与锁屏快捷中心小组件（保持原 kind `KownQuickAsk` 向后兼容）。
///
/// - 小尺寸（`.systemSmall`）：高信息密度快捷提问主卡（`kown://ask`）与高频能力胶囊预览；
/// - 中尺寸（`.systemMedium`）：2x2 高频入口网格，一键直达「新建议会对比」「语音速问」「打开工作台」「快捷提问」；
/// - 锁屏（`.accessoryCircular` / `.accessoryRectangular` / `.accessoryInline`）：锁屏直达提问与议会对比。
struct QuickAskWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "KownQuickAsk", provider: QuickAskProvider()) { _ in
            QuickAskView()
        }
        .configurationDisplayName("Kown 快捷中心")
        .description("一键直达新建议会对比、语音速问、打开工作台与快捷提问。")
        .supportedFamilies([
            .systemSmall,
            .systemMedium,
            .accessoryCircular,
            .accessoryRectangular,
            .accessoryInline
        ])
    }
}

struct QuickAskEntry: TimelineEntry {
    let date: Date
}

struct QuickAskProvider: TimelineProvider {
    func placeholder(in context: Context) -> QuickAskEntry { QuickAskEntry(date: .now) }

    func getSnapshot(in context: Context, completion: @escaping (QuickAskEntry) -> Void) {
        completion(QuickAskEntry(date: .now))
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<QuickAskEntry>) -> Void) {
        // 纯静态入口,无需刷新。
        completion(Timeline(entries: [QuickAskEntry(date: .now)], policy: .never))
    }
}

private enum QuickAskLinks {
    static let ask = URL(string: "kown://ask")!
    static let newCouncil = URL(string: "kown://new?mode=council")!
    static let voice = URL(string: "kown://voice")!
    static let workspace = URL(string: "kown://workspace")!
}

private struct QuickAskView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.widgetRenderingMode) private var renderingMode

    private var isDark: Bool { colorScheme == .dark }
    private var isAccented: Bool { renderingMode == .accented }

    var body: some View {
        Group {
            switch family {
            case .systemMedium:
                mediumView
            case .accessoryCircular:
                accessoryCircularView
            case .accessoryRectangular:
                accessoryRectangularView
            case .accessoryInline:
                accessoryInlineView
            default:
                smallView
            }
        }
        .containerBackground(for: .widget) {
            if isAccessoryFamily {
                Color.clear
            } else {
                widgetCanvasBackground
            }
        }
    }

    private var isAccessoryFamily: Bool {
        switch family {
        case .accessoryCircular, .accessoryRectangular, .accessoryInline:
            return true
        default:
            return false
        }
    }

    private var widgetCanvasBackground: some View {
        LinearGradient(
            colors: isDark
                ? [
                    Color(red: 0.08, green: 0.10, blue: 0.15),
                    Color(red: 0.11, green: 0.13, blue: 0.20)
                ]
                : [
                    Color(red: 0.96, green: 0.97, blue: 1.00),
                    Color(red: 0.93, green: 0.95, blue: 0.99)
                ],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    private var primaryText: Color {
        if isAccented { return .primary }
        return isDark ? .white : Color(red: 0.09, green: 0.12, blue: 0.18)
    }

    private var secondaryText: Color {
        if isAccented { return .secondary }
        return isDark ? Color.white.opacity(0.76) : Color(red: 0.30, green: 0.35, blue: 0.44)
    }

    private var tileSurface: Color {
        // 着色（Tinted/Accented）模式下把卡片底色降至 0.08，避免 0.86 实心蒙版糊死文字。
        if isAccented { return Color.white.opacity(0.08) }
        return isDark ? Color.white.opacity(0.09) : Color.white.opacity(0.86)
    }

    private var tileStroke: Color {
        if isAccented { return Color.white.opacity(0.22) }
        return isDark ? Color.white.opacity(0.16) : Color.black.opacity(0.07)
    }

    // MARK: - 小尺寸：高密度主卡 + 能力速览

    private var smallView: some View {
        let heroAccent = isDark
            ? Color(red: 0.46, green: 0.72, blue: 1.00)
            : Color(red: 0.12, green: 0.42, blue: 0.92)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(heroAccent)
                    .frame(width: 22, height: 22)
                    .background(heroAccent.opacity(isAccented ? 0.16 : (isDark ? 0.22 : 0.14)), in: RoundedRectangle(cornerRadius: 6))
                    .widgetAccentable()

                Text("Kown")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(primaryText)

                Spacer(minLength: 0)

                Text("快捷中心")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(secondaryText)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2.5)
                    .background(tileSurface, in: Capsule())
            }

            Spacer(minLength: 0)

            VStack(alignment: .leading, spacing: 2) {
                Text("立即开问")
                    .font(.headline.weight(.bold))
                    .foregroundStyle(primaryText)
                Text("多模型并发 · 一键聚焦")
                    .font(.caption2)
                    .foregroundStyle(secondaryText)
                    .lineLimit(1)
            }

            HStack(spacing: 5) {
                smallChip("议会", icon: "person.3.fill", tint: isDark ? Color(red: 0.56, green: 0.62, blue: 1.0) : .indigo)
                smallChip("语音", icon: "waveform", tint: isDark ? Color(red: 0.28, green: 0.88, blue: 0.80) : .teal)
                smallChip("工作台", icon: "square.grid.2x2.fill", tint: isDark ? Color(red: 1.0, green: 0.68, blue: 0.28) : .orange)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .widgetURL(QuickAskLinks.ask)
    }

    private func smallChip(_ text: String, icon: String, tint: Color) -> some View {
        HStack(spacing: 2.5) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .bold))
                .foregroundStyle(tint)
                .widgetAccentable()
            Text(text)
                .font(.system(size: 9.5, weight: .semibold))
                .foregroundStyle(primaryText)
                .lineLimit(1)
        }
        .padding(.horizontal, 5.5)
        .padding(.vertical, 3.5)
        .frame(maxWidth: .infinity)
        .background(tileSurface, in: RoundedRectangle(cornerRadius: 7))
        .overlay {
            RoundedRectangle(cornerRadius: 7)
                .strokeBorder(tileStroke, lineWidth: 0.75)
        }
    }

    // MARK: - 中尺寸：2x2 高频快捷中心网格

    private var mediumView: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                shortcutTile(
                    url: QuickAskLinks.newCouncil,
                    icon: "person.3.fill",
                    title: "新建议会对比",
                    subtitle: "多模型并发综合",
                    accent: isDark ? Color(red: 0.56, green: 0.62, blue: 1.00) : Color(red: 0.27, green: 0.34, blue: 0.88)
                )
                shortcutTile(
                    url: QuickAskLinks.voice,
                    icon: "waveform.circle.fill",
                    title: "语音速问",
                    subtitle: "免手实时对讲",
                    accent: isDark ? Color(red: 0.26, green: 0.88, blue: 0.80) : Color(red: 0.04, green: 0.58, blue: 0.56)
                )
            }
            HStack(spacing: 8) {
                shortcutTile(
                    url: QuickAskLinks.workspace,
                    icon: "square.grid.2x2.fill",
                    title: "打开工作台",
                    subtitle: "晨报 · 任务 · 工具",
                    accent: isDark ? Color(red: 1.00, green: 0.68, blue: 0.28) : Color(red: 0.84, green: 0.44, blue: 0.06)
                )
                shortcutTile(
                    url: QuickAskLinks.ask,
                    icon: "sparkles",
                    title: "快捷提问",
                    subtitle: "聚焦输入马上问",
                    accent: isDark ? Color(red: 0.44, green: 0.74, blue: 1.00) : Color(red: 0.10, green: 0.44, blue: 0.90)
                )
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func shortcutTile(
        url: URL,
        icon: String,
        title: String,
        subtitle: String,
        accent: Color
    ) -> some View {
        Link(destination: url) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(accent)
                    .frame(width: 32, height: 32)
                    .background(accent.opacity(isAccented ? 0.16 : (isDark ? 0.22 : 0.14)), in: RoundedRectangle(cornerRadius: 9))
                    .widgetAccentable()

                VStack(alignment: .leading, spacing: 1.5) {
                    Text(title)
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(primaryText)
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(secondaryText)
                        .lineLimit(1)
                }

                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(tileSurface, in: RoundedRectangle(cornerRadius: 12))
            .overlay {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(tileStroke, lineWidth: 0.8)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 锁屏小组件家族

    private var accessoryCircularView: some View {
        ZStack {
            AccessoryWidgetBackground()
            VStack(spacing: 1) {
                Image(systemName: "sparkles")
                    .font(.system(size: 18, weight: .bold))
                Text("问 Kown")
                    .font(.system(size: 8.5, weight: .bold))
                    .lineLimit(1)
            }
        }
        .widgetURL(QuickAskLinks.ask)
    }

    private var accessoryRectangularView: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 4) {
                Image(systemName: "person.3.fill")
                    .font(.caption2.weight(.bold))
                Text("Kown · 议会对比")
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
            }
            Text("一键新建多模型并发对比")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .lineLimit(2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .widgetURL(QuickAskLinks.newCouncil)
    }

    private var accessoryInlineView: some View {
        Label("Kown 快捷提问", systemImage: "sparkles")
            .widgetURL(QuickAskLinks.ask)
    }
}
