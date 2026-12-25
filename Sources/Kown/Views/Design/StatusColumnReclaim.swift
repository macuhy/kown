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
    @State private var trailingSafeArea: CGFloat = 0

    /// 正文已经落到状态图标下面，并且右侧留着状态列时，才放宽到右边缘。
    private var reclaims: Bool {
        AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: contentFrame,
            trailingSafeArea: trailingSafeArea
        )
    }

    func body(content: Content) -> some View {
        content
            // 位置和安全区量在放宽之前，放宽不会把测量结果改掉。
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                contentFrame = frame
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.trailing
            } action: { inset in
                trailingSafeArea = inset
            }
            .ignoresSafeArea(.container, edges: reclaims ? .trailing : [])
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
