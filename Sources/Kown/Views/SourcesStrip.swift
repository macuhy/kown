import SwiftUI

/// 一组「引用来源」卡片 —— web_search 命中的来源结构化留痕。
/// 在 Turn 回答下方展示:标题 + 域名,点击用系统浏览器打开 url。
/// 视觉风格对齐 `AppliedWritesStrip`(regularMaterial + 圆角 + tinted 渐变 + 描边)。
struct SourcesStrip: View {
    let sources: [SourceRef]
    /// 默认收起,点标题展开。
    @State private var expanded = false

    /// 与 AppliedWrites 的 teal 区分开,来源用蓝色。
    private var tint: Color { Color(red: 0.26, green: 0.52, blue: 0.96) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) { expanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "link")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint)
                    Text("引用来源(\(sources.count))")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(tint)
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                    Spacer()
                    Text("Web Search")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(tint.opacity(0.11), in: Capsule())
                }
                .frame(minHeight: TapTarget.chipHeight)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(expanded ? "收起" : "展开")引用来源，共 \(sources.count) 条")
            if expanded {
                ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                    SourceCard(source: source, index: index, tint: tint)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.10), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        )
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        }
    }
}

/// 紧凑「Sources」小药丸 —— 放回答卡 footer。点开 popover 展示来源列表。
/// 像 ChatGPT/Perplexity 那样:小图标 + Sources + 数量,不占正文空间。
struct SourcesChip: View {
    let sources: [SourceRef]
    @State private var showPopover = false
    @Environment(\.duoLayoutContext) private var duoContext
    private var tint: Color { Color(red: 0.26, green: 0.52, blue: 0.96) }

    /// 5.4" 外屏紧凑态改用 `.sheet` 承载来源列表，避免外屏横屏 popover 被压扁裁切。
    static func usesSheetPresentation(duoContext: iPhoneDuoLayoutContext) -> Bool {
        duoContext.isOuterCompact
    }

    var body: some View {
        if !sources.isEmpty {
            let chipButton = Button {
                showPopover = true
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "link")
                        .font(.system(size: 10, weight: .bold))
                    Text("Sources \(sources.count)")
                        .font(.caption2.weight(.semibold))
                }
                .foregroundStyle(tint)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .frame(minHeight: TapTarget.chipHeight)
                .background(tint.opacity(0.10), in: Capsule())
                .overlay { Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 1) }
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("查看 \(sources.count) 条引用来源")

            #if os(iOS)
            if Self.usesSheetPresentation(duoContext: duoContext) {
                chipButton
                    .sheet(isPresented: $showPopover) {
                        NavigationStack {
                            sourceList(maxWidth: .infinity, maxHeight: nil)
                                .navigationTitle("引用来源 (\(sources.count))")
                                .navigationBarTitleDisplayMode(.inline)
                                .toolbar {
                                    ToolbarItem(placement: .cancellationAction) {
                                        Button("关闭") { showPopover = false }
                                    }
                                }
                        }
                        .presentationDetents([.medium, .large])
                        .presentationDragIndicator(.visible)
                    }
            } else {
                chipButton
                    .popover(isPresented: $showPopover) {
                        sourceList(maxWidth: 340, maxHeight: 360)
                            .frame(idealWidth: 340)
                            .presentationCompactAdaptation(.popover)
                    }
            }
            #else
            chipButton
                .popover(isPresented: $showPopover) {
                    sourceList(maxWidth: 340, maxHeight: 360)
                        .frame(idealWidth: 340)
                }
            #endif
        }
    }

    private func sourceList(maxWidth: CGFloat, maxHeight: CGFloat?) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("引用来源(\(sources.count))")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                ForEach(Array(sources.enumerated()), id: \.element.id) { index, source in
                    SourceCard(source: source, index: index, tint: tint)
                }
            }
            .padding(14)
            .frame(maxWidth: maxWidth, alignment: .leading)
        }
        .frame(maxHeight: maxHeight)
    }
}

/// 单条来源卡片:标题 + 域名。整卡可点,用 `Link` 打开 url(跨 macOS / iOS)。
private struct SourceCard: View {
    let source: SourceRef
    /// 来源在列表中的 0-based 序号,展示为 `[index+1]` 角标。
    let index: Int
    let tint: Color

    var body: some View {
        if let url = URL(string: source.url) {
            Link(destination: url) { cardBody }
                .buttonStyle(.plain)
        } else {
            cardBody
        }
    }

    private var cardBody: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "globe")
                .foregroundStyle(tint)
                .font(.body.weight(.semibold))
            VStack(alignment: .leading, spacing: 3) {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Text("[\(index + 1)]")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(tint)
                    Text(displayTitle)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                Text(domain)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: 0)
            Image(systemName: "arrow.up.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.secondary)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.platformControlBackground.opacity(0.48),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
        .contentShape(Rectangle())
    }

    private var displayTitle: String {
        let t = source.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty ? source.url : t
    }

    /// 从 url 提取域名展示(去掉 www. 前缀);解析失败回退原始 url。
    private var domain: String {
        guard let host = URL(string: source.url)?.host else { return source.url }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}
