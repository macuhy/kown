import SwiftUI

// MARK: - 视觉色板与宫格布局度量（1:1 复刻视觉参考图）

/// 「四个 AI，一眼看结论」速览卡片专属配色常量。
enum GlanceVerdictPalette {
    /// 外层深色圆角黑框底座 `#0B101B`。
    static let outerBezelHex: UInt32 = 0x0B101B
    /// 内层浅灰白卡片托盘（卡片与横幅之间干净留白缝隙）`#E8EDF4`。
    static let innerSurfaceHex: UInt32 = 0xE8EDF4
    /// 顶部醒目琥珀金结论横幅 `#F7B519`。
    static let bannerAmberHex: UInt32 = 0xF7B519
    /// 顶部横幅深墨色文字 `#121A2E`。
    static let bannerInkHex: UInt32 = 0x121A2E
    /// 多数派卡片清爽浅灰白底 `#F5F7FA`。
    static let majorityCardHex: UInt32 = 0xF5F7FA
    /// 少数异议派卡片暖鹅黄高亮底 `#FCE39C`。
    static let minorityCardHex: UInt32 = 0xFCE39C
    /// 卡片左上角模型标签灰蓝小字 `#4B5872`。
    static let cardLabelHex: UInt32 = 0x4B5872
    /// 卡片超大核心结论深海军蓝 `#0F1D3A`。
    static let heroVerdictHex: UInt32 = 0x0F1D3A
    /// 卡片一句话理由深墨色 `#1C273D`。
    static let reasonTextHex: UInt32 = 0x1C273D
    /// 底部深海军蓝提问坞 `#0D1B36`。
    static let bottomDockHex: UInt32 = 0x0D1B36
    /// 底部提问坞白色问题文案 `#F4F7FC`。
    static let dockPromptHex: UInt32 = 0xF4F7FC

    static let outerBezel = color(outerBezelHex)
    static let innerSurface = color(innerSurfaceHex)
    static let bannerAmber = color(bannerAmberHex)
    static let bannerInk = color(bannerInkHex)
    static let majorityCard = color(majorityCardHex)
    static let minorityCard = color(minorityCardHex)
    static let majorityCardBorder = color(0xDCE3EE).opacity(0.75)
    static let minorityCardBorder = color(0xEBC96E).opacity(0.75)
    static let cardLabel = color(cardLabelHex)
    static let heroVerdict = color(heroVerdictHex)
    static let reasonText = color(reasonTextHex)
    static let bottomDock = color(bottomDockHex)
    static let dockPrompt = color(dockPromptHex)

    static func color(_ hex: UInt32) -> Color {
        let r = Double((hex >> 16) & 0xFF) / 255.0
        let g = Double((hex >> 8) & 0xFF) / 255.0
        let b = Double(hex & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: 1.0)
    }
}

/// 自适应卡片宫格计算（支持 2 张=1×2、3~4 张=2×2、5~6 张=2×3）。
enum GlanceVerdictGridMetrics {
    /// 列数：单张为 1 列，2~6+ 张固定 2 列形成 1×2 / 2×2 / 2×3 宫格。
    static func columnCount(for cardCount: Int) -> Int {
        cardCount <= 1 ? 1 : 2
    }

    /// 结合可用宽度与 Dynamic Type 的自适应列数：极窄屏（< 290pt）或特大辅助字号（>= .accessibility2）降级为单列防止截断。
    static func columnCount(
        for cardCount: Int,
        availableWidth: CGFloat,
        dynamicTypeSize: DynamicTypeSize
    ) -> Int {
        guard cardCount > 1 else { return 1 }
        if dynamicTypeSize >= .accessibility2 { return 1 }
        if availableWidth.isFinite, availableWidth > 0, availableWidth < 290 { return 1 }
        return 2
    }

    /// 将卡片切分为等高行数组。
    static func rows(for cards: [GlanceVerdictCardItem], columns: Int? = nil) -> [[GlanceVerdictCardItem]] {
        guard !cards.isEmpty else { return [] }
        let cols = max(1, columns ?? columnCount(for: cards.count))
        if cols == 1 {
            return cards.map { [$0] }
        }
        var result: [[GlanceVerdictCardItem]] = []
        var idx = 0
        while idx < cards.count {
            let end = min(idx + cols, cards.count)
            result.append(Array(cards[idx..<end]))
            idx = end
        }
        return result
    }
}

// MARK: - 1:1 像素级 2×2 速览卡片核心组件

/// 「四个 AI，一眼看结论」2×2 速览 Bento 卡片核心视图组件。
///
/// 视觉结构 1:1 还原设计原图：
/// - 外层深邃藏青黑圆角底座（`#0B101B`，28pt 大圆角 + 8pt 紧凑内衬）
/// - 顶部琥珀金结论横幅（`#F7B519`），左侧两行深墨色粗体共识/分歧，右侧下划线「看对比」按钮
/// - 中部自适应等高卡片宫格（2 张 1×2 / 3~4 张 2×2 / 5~6 张 2×3），少数异议派自动暖鹅黄高亮（`#FCE39C`）
/// - 底部深海军蓝提问坞（`#0D1B36`），左侧白色原问题，右侧纯白胶囊实心「再问一次」按钮
struct GlanceVerdictBentoCardView: View {
    let summary: GlanceVerdictSummary
    /// 紧凑模式：用于窄栏嵌入式展示时微调卡片最小高度与字号。
    var compact: Bool = false
    /// 顶部右侧对比按钮文案。
    var compareButtonTitle: String = "看对比"
    /// 底部右侧重问按钮文案。
    var askAgainButtonTitle: String = "再问一次"
    /// 是否展示底部提问坞（默认展示）。
    var showBottomDock: Bool = true
    /// 点击顶部「看对比」回调。
    var onTapCompare: (() -> Void)? = nil
    /// 点击底部「再问一次」回调。
    var onTapAskAgain: (() -> Void)? = nil
    /// 点击分享海报回调（非 nil 时在横幅右侧显示精致分享按钮）。
    var onTapSharePoster: (() -> Void)? = nil
    /// 点击单张模型卡片回调（可选，便于跳转对应模型全文）。
    var onTapCard: ((GlanceVerdictCardItem) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    private var outerCornerRadius: CGFloat { compact ? 24 : 28 }
    private var innerCornerRadius: CGFloat { compact ? 18 : 20 }
    private var tileCornerRadius: CGFloat { compact ? 13 : 15 }
    private var gridSpacing: CGFloat { 8 }
    private var cardMinHeight: CGFloat { compact ? 142 : 172 }
    private var heroFontSize: CGFloat { compact ? 36 : 42 }
    private var actionHitTarget: CGFloat { TapTarget.chipHeight ?? 32 }

    var body: some View {
        let innerCard = VStack(spacing: gridSpacing) {
            topVerdictBanner
            verdictCardGrid
            if showBottomDock {
                bottomPromptDock
            }
        }
        .padding(gridSpacing)
        .background(
            RoundedRectangle(cornerRadius: innerCornerRadius, style: .continuous)
                .fill(GlanceVerdictPalette.innerSurface)
        )
        .kownEraseToAnyView()

        innerCard
            .padding(8)
            .background(
                RoundedRectangle(cornerRadius: outerCornerRadius, style: .continuous)
                    .fill(GlanceVerdictPalette.outerBezel)
            )
            .overlay {
                RoundedRectangle(cornerRadius: outerCornerRadius, style: .continuous)
                    .strokeBorder(
                        Color.white.opacity(colorScheme == .dark ? 0.14 : 0.06),
                        lineWidth: 1
                    )
            }
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.42 : 0.24), radius: 18, x: 0, y: 10)
            .kownEraseToAnyView()
    }

    // MARK: - 顶部琥珀金结论横幅

    private var topVerdictBanner: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                bannerTextBlock
                Spacer(minLength: 8)
                bannerActionButtons
            }
            VStack(alignment: .leading, spacing: 8) {
                bannerTextBlock
                HStack {
                    Spacer(minLength: 0)
                    bannerActionButtons
                }
            }
        }
        .padding(.horizontal, compact ? 14 : 16)
        .padding(.vertical, compact ? 11 : 13)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
                .fill(GlanceVerdictPalette.bannerAmber)
        )
    }

    private var bannerTextBlock: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(summary.consensusHeadline)
                .font(.system(size: compact ? 16 : 17, weight: .bold))
                .foregroundStyle(GlanceVerdictPalette.bannerInk)
                .lineLimit(2)
                .fixedSize(horizontal: false, vertical: true)

            if let divergence = summary.divergenceSubtitle,
               !divergence.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(divergence)
                    .font(.system(size: compact ? 15 : 16, weight: .bold))
                    .foregroundStyle(GlanceVerdictPalette.bannerInk)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var bannerActionButtons: some View {
        HStack(spacing: 10) {
            if let onTapSharePoster {
                Button(action: onTapSharePoster) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(GlanceVerdictPalette.bannerInk)
                        .frame(width: 28, height: 28)
                        .background(
                            Circle()
                                .fill(GlanceVerdictPalette.bannerInk.opacity(0.10))
                        )
                        .frame(minWidth: actionHitTarget, minHeight: actionHitTarget)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("分享结论海报")
            }

            Button {
                onTapCompare?()
            } label: {
                Text(compareButtonTitle)
                    .font(.system(size: compact ? 14 : 15, weight: .semibold))
                    .foregroundStyle(GlanceVerdictPalette.bannerInk)
                    .underline(true, color: GlanceVerdictPalette.bannerInk)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 4)
                    .frame(minWidth: actionHitTarget, minHeight: actionHitTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(compareButtonTitle)
        }
        .fixedSize()
    }

    // MARK: - 中部自适应等高卡片宫格

    private var verdictCardGrid: some View {
        let columns = GlanceVerdictGridMetrics.columnCount(
            for: summary.cards.count,
            availableWidth: chatColumnWidth,
            dynamicTypeSize: dynamicTypeSize
        )
        let rows = GlanceVerdictGridMetrics.rows(for: summary.cards, columns: columns)

        return Grid(alignment: .topLeading, horizontalSpacing: gridSpacing, verticalSpacing: gridSpacing) {
            ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                GridRow {
                    ForEach(row) { item in
                        verdictCardCell(item)
                            .gridCellColumns(columns == 2 && row.count == 1 ? 2 : 1)
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func verdictCardCell(_ item: GlanceVerdictCardItem) -> some View {
        let content = VStack(alignment: .leading, spacing: 6) {
            Text(item.displayLabel)
                .font(.system(size: compact ? 12 : 13, weight: .semibold))
                .foregroundStyle(GlanceVerdictPalette.cardLabel)
                .lineLimit(1)

            Text(item.heroVerdict)
                .font(.system(size: heroFontSize, weight: .heavy))
                .foregroundStyle(GlanceVerdictPalette.heroVerdict)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
                .allowsTightening(true)
                .padding(.top, 1)

            Text(item.oneLineReason)
                .font(.system(size: compact ? 15 : 16, weight: .medium))
                .foregroundStyle(GlanceVerdictPalette.reasonText)
                .lineSpacing(3)
                .lineLimit(3)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
                .padding(.top, 2)

            Spacer(minLength: compact ? 8 : 14)
        }
        .padding(compact ? 12 : 15)
        .frame(maxWidth: .infinity, minHeight: cardMinHeight, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
                .fill(item.isMinorityDissent ? GlanceVerdictPalette.minorityCard : GlanceVerdictPalette.majorityCard)
        )
        .overlay(
            RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
                .strokeBorder(
                    item.isMinorityDissent ? GlanceVerdictPalette.minorityCardBorder : GlanceVerdictPalette.majorityCardBorder,
                    lineWidth: 0.75
                )
        )

        if let onTapCard {
            Button {
                onTapCard(item)
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityElement(children: .combine)
        } else {
            content
                .accessibilityElement(children: .combine)
        }
    }

    // MARK: - 底部深海军蓝提问坞

    private var bottomPromptDock: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 12) {
                dockPromptLabel
                askAgainButton
            }
            VStack(alignment: .leading, spacing: 9) {
                dockPromptLabel
                HStack {
                    Spacer(minLength: 0)
                    askAgainButton
                }
            }
        }
        .padding(.horizontal, compact ? 14 : 16)
        .padding(.vertical, compact ? 10 : 12)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: tileCornerRadius, style: .continuous)
                .fill(GlanceVerdictPalette.bottomDock)
        )
    }

    private var dockPromptLabel: some View {
        Text(summary.prompt)
            .font(.system(size: compact ? 14 : 15, weight: .medium))
            .foregroundStyle(GlanceVerdictPalette.dockPrompt)
            .lineLimit(2)
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var askAgainButton: some View {
        Button {
            onTapAskAgain?()
        } label: {
            Text(askAgainButtonTitle)
                .font(.system(size: compact ? 14 : 15, weight: .bold))
                .foregroundStyle(GlanceVerdictPalette.heroVerdict)
                .padding(.horizontal, compact ? 14 : 16)
                .padding(.vertical, compact ? 9 : 10)
                .frame(minHeight: TapTarget.chipHeight ?? 36)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.white)
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize(horizontal: true, vertical: true)
        .accessibilityLabel(askAgainButtonTitle)
    }
}

// MARK: - SwiftUI Previews

#Preview("隔夜米饭原图 1:1 复刻") {
    ZStack {
        GlanceVerdictPalette.color(0x0B2464).ignoresSafeArea()
        VStack(alignment: .leading, spacing: 18) {
            Text("四个 AI，一眼看结论")
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.white)
            GlanceVerdictBentoCardView(summary: .riceOvernightSample)
        }
        .padding(20)
        .frame(maxWidth: 420)
    }
}

#Preview("全票一致与纯电车样板") {
    ScrollView {
        VStack(spacing: 24) {
            GlanceVerdictBentoCardView(
                summary: .electricCarCommuteSample,
                onTapCompare: {},
                onTapAskAgain: {},
                onTapSharePoster: {}
            )
            GlanceVerdictBentoCardView(
                summary: .microserviceArchitectureSample,
                compact: true
            )
        }
        .padding(20)
        .frame(maxWidth: 420)
    }
    .background(GlanceVerdictPalette.color(0x0B2464))
}
