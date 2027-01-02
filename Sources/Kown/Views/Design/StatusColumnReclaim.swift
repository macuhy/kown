import SwiftUI
#if os(iOS)
import UIKit
#endif

extension EnvironmentValues {
    /// 分带回收修饰符（`.reclaimsStatusColumnBelowTopBand`）注入的顶部首带右侧避让宽度。
    /// 当外屏竖屏存在 84pt 右侧状态列且滚动容器已放宽到 466pt 时，顶部首个卡片/搜索框通过
    /// `.avoidsStatusColumnTopBand()` 自动让开 `y = 64..156pt` 的系统状态图标，下方正文享完整宽。
    @Entry var statusColumnTopBandTrailingAvoidance: CGFloat = 0
}

/// 状态列回收的去抖、动画与几何容差常量（双端可见，便于 macOS 侧单元测试覆盖）。
enum StatusColumnReclaimTiming {
    static let debounceMilliseconds: Int = 120
    static let transitionDuration: Double = 0.16
    static let frameJitterTolerance: CGFloat = 2

    /// 过滤 NaN / Inf 矩形，防止非法几何触发无限 `measurementID` 自增循环。
    static func isValidFiniteRect(_ rect: CGRect) -> Bool {
        rect.minX.isFinite && rect.minY.isFinite && rect.width.isFinite && rect.height.isFinite
    }

    static func isValidFiniteSize(_ size: CGSize) -> Bool {
        size.width.isFinite && size.height.isFinite && size.width >= 0 && size.height >= 0
    }

    /// 窗口坐标里小于 `tolerance`（默认 2pt）的抖动不算位置变化，弹窗停稳后不再推迟放宽决定。
    static func nearlyEqual(_ lhs: CGRect, _ rhs: CGRect, tolerance: CGFloat = frameJitterTolerance) -> Bool {
        guard isValidFiniteRect(lhs), isValidFiniteRect(rhs), tolerance.isFinite else { return false }
        return abs(lhs.minX - rhs.minX) < tolerance
            && abs(lhs.minY - rhs.minY) < tolerance
            && abs(lhs.width - rhs.width) < tolerance
            && abs(lhs.height - rhs.height) < tolerance
    }
}

#if os(iOS)

/// 让弹窗里已经落到状态图标下面的正文，在 Duo 外屏竖屏用满右侧。
/// 编辑表单这类内容从导航栏下面就开始，顶部还和时间和 Wi-Fi 并排，所以整块继续让开状态列。
/// 更新日志列表这类内容从状态图标下面才开始，右侧空着的那一条才用上。
/// 横屏和普通 iPhone 的右侧安全区不够宽，保持系统原来的边距。
private struct StatusColumnReclaimModifier: ViewModifier {
    /// 窗口级真实视口度量（永远不受子节点 `.ignoresSafeArea` 影响），彻底消除外屏竖屏→内屏竖屏展开后 84pt 永久滞留。
    @Environment(\.duoViewportMetrics) private var viewportMetrics
    /// 这块正文在窗口里的位置。顶部还没过状态图标时不放宽。
    @State private var contentFrame: CGRect = .zero
    /// 局部回退测量保存的安全区宽度（仅在窗口度量尚未就绪时兜底）。
    @State private var localTrailingSafeArea: CGFloat = 0
    /// 当前是否已经放宽。只在布局停下来之后改，避免弹窗过渡动画里反复改宽度。
    @State private var reclaims = false
    /// 测量变化的代数。弹窗还在移动时代数一直变，放宽决定会等到停稳再做。
    @State private var measurementID = 0

    private var effectiveTrailingSafeArea: CGFloat {
        AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
            windowSize: viewportMetrics.size,
            windowSafeAreaTrailing: viewportMetrics.safeAreaTrailing,
            previousLocal: localTrailingSafeArea,
            measuredLocal: localTrailingSafeArea,
            contentSize: contentFrame.size
        )
    }

    func body(content: Content) -> some View {
        content
            // 位置只记录下来。放宽决定放到布局停稳之后，避免测量回调里当场改宽度。
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                guard StatusColumnReclaimTiming.isValidFiniteRect(frame),
                      !StatusColumnReclaimTiming.nearlyEqual(contentFrame, frame) else { return }
                contentFrame = frame
                measurementID &+= 1
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.trailing
            } action: { inset in
                guard inset.isFinite else { return }
                let stable = AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
                    windowSize: viewportMetrics.size,
                    windowSafeAreaTrailing: viewportMetrics.safeAreaTrailing,
                    previousLocal: localTrailingSafeArea,
                    measuredLocal: inset,
                    contentSize: contentFrame.size
                )
                guard abs(localTrailingSafeArea - stable) > 0.5 else { return }
                localTrailingSafeArea = stable
                measurementID &+= 1
            }
            .onChange(of: viewportMetrics) { _, _ in
                let resolved = AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
                    windowSize: viewportMetrics.size,
                    windowSafeAreaTrailing: viewportMetrics.safeAreaTrailing,
                    previousLocal: localTrailingSafeArea,
                    measuredLocal: localTrailingSafeArea,
                    contentSize: contentFrame.size
                )
                if abs(localTrailingSafeArea - resolved) > 0.5 {
                    localTrailingSafeArea = resolved
                }
                measurementID &+= 1
            }
            // 布局停稳后再放宽。弹窗滑上来的过程中立刻改安全区，过渡动画会一直重排，主线程回不来。
            .ignoresSafeArea(.container, edges: reclaims ? .trailing : [])
            .task(id: measurementID) {
                try? await Task.sleep(for: .milliseconds(StatusColumnReclaimTiming.debounceMilliseconds))
                guard !Task.isCancelled else { return }
                refreshReclaim()
            }
    }

    /// 布局停稳后，按位置和窗口真实安全区决定要不要用满右侧。
    private func refreshReclaim() {
        let next = AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: contentFrame,
            trailingSafeArea: effectiveTrailingSafeArea,
            previouslyReclaiming: reclaims
        )
        if reclaims != next {
            withAnimation(.easeOut(duration: StatusColumnReclaimTiming.transitionDuration)) {
                reclaims = next
            }
        }
    }

    /// 窗口坐标里小于 2 点的抖动不算位置变化。弹窗停稳后如果还在抖，放宽决定会一直被推迟。
    private static func nearlyEqual(_ lhs: CGRect, _ rhs: CGRect) -> Bool {
        StatusColumnReclaimTiming.nearlyEqual(lhs, rhs)
    }
}

/// 分带状态列回收修饰符：
/// 解决 `NavigationStack` 根 `ScrollView`（`minY ≈ 56..64pt < 156pt`）无法触发整块回收的问题。
/// 在外屏竖屏存在 84pt 右侧状态列时，对 `ScrollView` 整体施加 `.ignoresSafeArea(.container, edges: .trailing)`，
/// 并向子树注入 `statusColumnTopBandTrailingAvoidance`，让顶部首带（`y = 64..156pt`）通过
/// `.avoidsStatusColumnTopBand()` 精准避让时间/Wi-Fi，下方全部内容享受完整 466pt 宽度。
private struct TopBandStatusColumnReclaimModifier: ViewModifier {
    let topBandHeight: CGFloat
    @Environment(\.duoViewportMetrics) private var viewportMetrics
    @State private var containerSize: CGSize = .zero
    @State private var localTrailingSafeArea: CGFloat = 0
    @State private var reclaims = false
    @State private var measurementID = 0

    private var effectiveViewportSize: CGSize {
        if viewportMetrics.size.width > 0, viewportMetrics.size.height > 0 {
            return viewportMetrics.size
        }
        return containerSize
    }

    private var effectiveTrailingSafeArea: CGFloat {
        AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
            windowSize: viewportMetrics.size,
            windowSafeAreaTrailing: viewportMetrics.safeAreaTrailing,
            previousLocal: localTrailingSafeArea,
            measuredLocal: localTrailingSafeArea,
            contentSize: containerSize
        )
    }

    private var avoidanceWidth: CGFloat {
        guard reclaims, topBandHeight > 0 else { return 0 }
        return AdaptiveLayoutPolicy.topBandStatusColumnTrailingAvoidance(
            viewportSize: effectiveViewportSize,
            trailingSafeArea: effectiveTrailingSafeArea
        )
    }

    func body(content: Content) -> some View {
        content
            .environment(\.statusColumnTopBandTrailingAvoidance, avoidanceWidth)
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                guard StatusColumnReclaimTiming.isValidFiniteSize(size) else { return }
                guard abs(containerSize.width - size.width) >= 2 || abs(containerSize.height - size.height) >= 2 else { return }
                containerSize = size
                measurementID &+= 1
            }
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.safeAreaInsets.trailing
            } action: { inset in
                guard inset.isFinite else { return }
                let resolved = AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
                    windowSize: viewportMetrics.size,
                    windowSafeAreaTrailing: viewportMetrics.safeAreaTrailing,
                    previousLocal: localTrailingSafeArea,
                    measuredLocal: inset,
                    contentSize: containerSize
                )
                guard abs(localTrailingSafeArea - resolved) > 0.5 else { return }
                localTrailingSafeArea = resolved
                measurementID &+= 1
            }
            .onChange(of: viewportMetrics) { _, _ in
                let resolved = AdaptiveLayoutPolicy.resolvedStatusColumnTrailingInset(
                    windowSize: viewportMetrics.size,
                    windowSafeAreaTrailing: viewportMetrics.safeAreaTrailing,
                    previousLocal: localTrailingSafeArea,
                    measuredLocal: localTrailingSafeArea,
                    contentSize: containerSize
                )
                if abs(localTrailingSafeArea - resolved) > 0.5 {
                    localTrailingSafeArea = resolved
                }
                measurementID &+= 1
            }
            .ignoresSafeArea(.container, edges: reclaims ? .trailing : [])
            .task(id: measurementID) {
                try? await Task.sleep(for: .milliseconds(StatusColumnReclaimTiming.debounceMilliseconds))
                guard !Task.isCancelled else { return }
                let next = AdaptiveLayoutPolicy.topBandStatusColumnTrailingAvoidance(
                    viewportSize: effectiveViewportSize,
                    trailingSafeArea: effectiveTrailingSafeArea
                ) > 0
                if reclaims != next {
                    withAnimation(.easeOut(duration: StatusColumnReclaimTiming.transitionDuration)) {
                        reclaims = next
                    }
                }
            }
    }
}

private struct StatusColumnTopBandAvoidanceModifier: ViewModifier {
    @Environment(\.statusColumnTopBandTrailingAvoidance) private var trailingAvoidance

    func body(content: Content) -> some View {
        content.padding(.trailing, trailingAvoidance)
    }
}

/// 为 `UIActivityViewController` 补齐 `popoverPresentationController` 锚点，
/// 防止 iPhone Duo 内屏 / iPad 等 `regular` SizeClass 下无锚点崩溃或弹窗正压中央 24pt 折痕。
@MainActor
func configureDuoSharePopover(
    for controller: UIActivityViewController,
    hingeRect: CGRect? = nil
) {
    guard let popover = controller.popoverPresentationController else { return }
    let window = UIApplication.shared.connectedScenes
        .compactMap { $0 as? UIWindowScene }
        .flatMap(\.windows)
        .first(where: \.isKeyWindow)
    let anchorView = window?.rootViewController?.view ?? controller.view
    popover.sourceView = anchorView
    let bounds = anchorView?.bounds ?? CGRect(x: 0, y: 0, width: 466, height: 678)
    let insets = anchorView?.safeAreaInsets ?? .zero
    let swiftUIInsets = EdgeInsets(
        top: insets.top,
        leading: insets.left,
        bottom: insets.bottom,
        trailing: insets.right
    )
    popover.sourceRect = AdaptiveLayoutPolicy.sharePopoverAnchorRect(
        in: bounds,
        safeAreaInsets: swiftUIInsets,
        hingeRect: hingeRect
    )
    popover.permittedArrowDirections = [.down, .up]
}

extension View {
    /// 这块内容已经在状态图标下面时，用满右侧宽度。还和时间和 Wi-Fi 并排时，继续让开状态列。
    func reclaimsStatusColumn() -> some View {
        modifier(StatusColumnReclaimModifier())
    }

    /// 分带回收修饰符：用于 `NavigationStack` 根 `ScrollView`（从 `y ≈ 64pt` 起步），
    /// 放宽整个滚动区到右侧边缘并向首带注入状态图标右侧避让量。
    func reclaimsStatusColumnBelowTopBand(topBandHeight: CGFloat = 96) -> some View {
        modifier(TopBandStatusColumnReclaimModifier(topBandHeight: topBandHeight))
    }

    /// 配合 `.reclaimsStatusColumnBelowTopBand` 使用：给顶部首带卡片/搜索框追加右侧状态列避让边距。
    func avoidsStatusColumnTopBand() -> some View {
        modifier(StatusColumnTopBandAvoidanceModifier())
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
