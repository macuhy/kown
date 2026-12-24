import SwiftUI

/// 指标卡的列数计算。只看可用宽度和卡片张数，不看设备型号。
enum BalancedMetricGrid {
    /// 一行放几张卡。先按最小宽度算出最多能放几张，再避免最后一行只剩一张。
    /// 四张卡一行只放得下三张时，改成 2×2，不会排成 3+1。
    static func columnCount(
        itemCount: Int,
        availableWidth: CGFloat,
        minimumItemWidth: CGFloat,
        spacing: CGFloat
    ) -> Int {
        guard itemCount > 1 else { return 1 }
        guard availableWidth.isFinite, availableWidth > 0, minimumItemWidth > 0 else { return 1 }
        let fitting = Int(((availableWidth + spacing) / (minimumItemWidth + spacing)).rounded(.down))
        let upper = min(itemCount, max(1, fitting))
        guard upper > 2 else { return upper }
        // 从最多的列数往下找能整除的排法。找不到时保留原列数，最后一行由卡片拉宽填满。
        for columns in stride(from: upper, through: 2, by: -1) where itemCount.isMultiple(of: columns) {
            return columns
        }
        return upper
    }
}

/// 几张指标卡的均衡网格。同一行等高；最后一行不满时，剩下的卡片平分整行宽度。
struct BalancedMetricLayout: Layout {
    var minimumItemWidth: CGFloat = 150
    var spacing: CGFloat = 12

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let width = resolvedWidth(proposal: proposal, itemCount: subviews.count)
        let rows = rowFrames(width: width, subviews: subviews)
        return CGSize(width: width, height: rows.last?.last?.maxY ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var index = subviews.startIndex
        for row in rowFrames(width: bounds.width, subviews: subviews) {
            for frame in row {
                subviews[index].place(
                    at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY),
                    anchor: .topLeading,
                    proposal: ProposedViewSize(frame.size)
                )
                index = subviews.index(after: index)
            }
        }
    }

    /// 父视图没给宽度时，按每张卡都用最小宽度排成一行估算。
    private func resolvedWidth(proposal: ProposedViewSize, itemCount: Int) -> CGFloat {
        if let width = proposal.width, width.isFinite { return max(0, width) }
        let count = CGFloat(max(1, itemCount))
        return count * minimumItemWidth + (count - 1) * spacing
    }

    private func rowFrames(width: CGFloat, subviews: Subviews) -> [[CGRect]] {
        guard !subviews.isEmpty else { return [] }
        let columns = BalancedMetricGrid.columnCount(
            itemCount: subviews.count,
            availableWidth: width,
            minimumItemWidth: minimumItemWidth,
            spacing: spacing
        )
        var rows: [[CGRect]] = []
        var y: CGFloat = 0
        for start in stride(from: 0, to: subviews.count, by: columns) {
            let end = min(start + columns, subviews.count)
            let rowCount = CGFloat(end - start)
            let itemWidth = max(0, (width - spacing * (rowCount - 1)) / rowCount)
            let height = (start..<end)
                .map { subviews[$0].sizeThatFits(ProposedViewSize(width: itemWidth, height: nil)).height }
                .max() ?? 0
            rows.append((0..<(end - start)).map { column in
                CGRect(x: CGFloat(column) * (itemWidth + spacing), y: y, width: itemWidth, height: height)
            })
            y += height + spacing
        }
        return rows
    }
}
