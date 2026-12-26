import SwiftUI

#if os(iOS)
/// 让弹窗里已经落到状态图标下面的正文，在 Duo 外屏竖屏用满右侧。
/// 编辑表单这类内容从导航栏下面就开始，顶部还和时间和 Wi-Fi 并排，所以整块继续让开状态列。
/// 更新日志列表这类内容从状态图标下面才开始，右侧空着的那一条才用上。
/// 横屏和普通 iPhone 的右侧安全区不够宽，保持系统原来的边距。
private struct StatusColumnReclaimModifier: ViewModifier {
    /// 这块正文在窗口里的位置。顶部还没过状态图标时不放宽。
    @State private var contentFrame: CGRect = .zero
    /// 弹窗右侧的安全区宽度。Duo 外屏竖屏大约 84 点。
    /// 放宽之后这个读数可能掉成 0，所以只保存稳定后的宽度。
    @State private var trailingSafeArea: CGFloat = 0
    /// 当前是否已经放宽。只在布局停下来之后改，避免弹窗过渡动画里反复改宽度。
    @State private var reclaims = false
    /// 测量变化的代数。弹窗还在移动时代数一直变，放宽决定会等到停稳再做。
    @State private var measurementID = 0

    func body(content: Content) -> some View {
        content
            // 位置只记录下来。放宽决定放到布局停稳之后，避免测量回调里当场改宽度。
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                guard !Self.nearlyEqual(contentFrame, frame) else { return }
                contentFrame = frame
                measurementID &+= 1
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.trailing
            } action: { inset in
                // 竖屏放宽后读到的 0 是放宽自己造成的，不能拿来关掉放宽。
                let stable = AdaptiveLayoutPolicy.stableStatusColumnTrailingInset(
                    previous: trailingSafeArea,
                    measured: inset,
                    contentSize: contentFrame.size
                )
                guard abs(trailingSafeArea - stable) > 0.5 else { return }
                trailingSafeArea = stable
                measurementID &+= 1
            }
            // 布局停稳后再放宽。弹窗滑上来的过程中立刻改安全区，过渡动画会一直重排，主线程回不来。
            .ignoresSafeArea(.container, edges: reclaims ? .trailing : [])
            .task(id: measurementID) {
                try? await Task.sleep(for: .milliseconds(240))
                guard !Task.isCancelled else { return }
                refreshReclaim()
            }
    }

    /// 布局停稳后，按位置和稳定后的安全区决定要不要用满右侧。
    private func refreshReclaim() {
        let next = AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: contentFrame,
            trailingSafeArea: trailingSafeArea,
            previouslyReclaiming: reclaims
        )
        if reclaims != next {
            reclaims = next
        }
    }

    /// 窗口坐标里小于 2 点的抖动不算位置变化。弹窗停稳后如果还在抖，放宽决定会一直被推迟。
    private static func nearlyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        abs(lhs.minX - rhs.minX) < 2
            && abs(lhs.minY - rhs.minY) < 2
            && abs(lhs.width - rhs.width) < 2
            && abs(lhs.height - rhs.height) < 2
    }
}

extension View {
    /// 这块内容已经在状态图标下面时，用满右侧宽度。还和时间和 Wi-Fi 并排时，继续让开状态列。
    func reclaimsStatusColumn() -> some View {
        modifier(StatusColumnReclaimModifier())
    }

    /// 把偏小的按钮补到 44 点的点击高度。外观不变，只扩大可点范围。
    /// 上下各补出的部分会占用相邻间距，调用处要确认不会和旁边的按钮重叠。
    func minimumTapHeight(_ height: CGFloat = 44) -> some View {
        frame(minHeight: height)
            .contentShape(Rectangle())
    }
}
#endif

/// 对话页里几个常用按钮的点击尺寸。iOS 按 44 点，Mac 用鼠标点击，保持原来的紧凑尺寸。
enum TapTarget {
    /// 折叠箭头、「本轮问题操作」这类只有图标的按钮。
    static var iconSide: CGFloat {
        #if os(iOS)
        return 44
        #else
        return 22
        #endif
    }

    /// 回答下方「复制」「朗读」这类带文字的小按钮，至少要有这么高。
    static var chipHeight: CGFloat? {
        #if os(iOS)
        return 44
        #else
        return nil
        #endif
    }
}
