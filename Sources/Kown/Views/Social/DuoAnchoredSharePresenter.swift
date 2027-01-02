import SwiftUI
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

// MARK: - Popover 锚点安全落点计算（跨平台纯函数）

/// Popover 锚点在缺少触发按钮视图时的安全兜底计算：自动避开 iPhone Duo 7.6" 24pt 物理折痕。
enum DuoSharePopoverAnchorPolicy {
    /// 计算避开物理折痕的安全锚点矩形（宽/高 1pt）。
    static func fallbackSourceRect(
        hostBounds: CGRect,
        hingeRectInWindow: CGRect?,
        edgeMargin: CGFloat = 44,
        bottomInset: CGFloat = 88
    ) -> CGRect {
        let safeWidth = hostBounds.width.isFinite && hostBounds.width > 0 ? hostBounds.width : 466
        let safeHeight = hostBounds.height.isFinite && hostBounds.height > 0 ? hostBounds.height : 678
        var safeX = safeWidth * 0.75
        var safeY = max(edgeMargin, safeHeight - bottomInset)

        if let hinge = hingeRectInWindow {
            let isVerticalHinge = hinge.height >= hinge.width
            if isVerticalHinge {
                if abs(safeX - hinge.midX) < 32 {
                    safeX = min(safeWidth - edgeMargin, hinge.maxX + edgeMargin)
                }
            } else {
                if abs(safeY - hinge.midY) < 32 {
                    safeY = min(safeHeight - edgeMargin, hinge.maxY + edgeMargin)
                }
            }
        }

        let clampedX = min(max(edgeMargin, safeX), max(edgeMargin, safeWidth - edgeMargin))
        let clampedY = min(max(edgeMargin, safeY), max(edgeMargin, safeHeight - edgeMargin))
        return CGRect(x: clampedX, y: clampedY, width: 1, height: 1)
    }
}

// MARK: - 跨平台按钮锚点引用盒与呈现器

#if os(iOS)
/// 弱引用持有分享/导出触发按钮对应的 `UIView`，不触发 SwiftUI 视图重绘。
@MainActor
final class DuoShareAnchorBox {
    weak var view: UIView?
    init() {}
}

/// 挂载在分享/导出按钮背景的零交互透明桥接视图，记录实际按钮的 `UIView` 以锚定 Popover。
struct DuoShareAnchorReader: UIViewRepresentable {
    let box: DuoShareAnchorBox

    func makeUIView(context: Context) -> UIView {
        let view = UIView(frame: .zero)
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        box.view = view
        return view
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        box.view = uiView
    }
}

/// 统一的 iOS 锚点安全系统分享呈现器：
/// - 杜绝在已嵌套 1~2 层 Sheet 的工坊内再弹第 3 层裸 `.sheet` 包裹 `UIActivityViewController`；
/// - 精确配置 `popoverPresentationController.sourceView / sourceRect`，在无锚点时自动避开中央 24pt 物理折痕；
/// - 分享完成后自动清理临时导出文件（PNG / MP4 / 字幕等）。
@MainActor
enum DuoAnchoredSharePresenter {
    static func present(
        items: [Any],
        from anchorBox: DuoShareAnchorBox?,
        hingeRectInWindow: CGRect? = nil,
        cleanupURLs: [URL] = []
    ) {
        present(
            items: items,
            from: anchorBox?.view,
            hingeRectInWindow: hingeRectInWindow,
            cleanupURLs: cleanupURLs
        )
    }

    static func present(
        items: [Any],
        from anchorView: UIView?,
        hingeRectInWindow: CGRect? = nil,
        cleanupURLs: [URL] = []
    ) {
        guard !items.isEmpty else { return }
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive })
                ?? UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }).first,
              let rootVC = scene.windows.first(where: \.isKeyWindow)?.rootViewController
                ?? scene.windows.first?.rootViewController else {
            return
        }

        var presenter = rootVC
        while let presented = presenter.presentedViewController, !presented.isBeingDismissed {
            presenter = presented
        }

        let activityVC = UIActivityViewController(activityItems: items, applicationActivities: nil)
        if !cleanupURLs.isEmpty {
            let urlsToRemove = cleanupURLs
            activityVC.completionWithItemsHandler = { _, _, _, _ in
                for url in urlsToRemove {
                    try? FileManager.default.removeItem(at: url)
                }
            }
        }

        if let popover = activityVC.popoverPresentationController {
            if let anchorView, anchorView.window != nil {
                popover.sourceView = anchorView
                popover.sourceRect = anchorView.bounds
            } else if let hostView = presenter.view {
                popover.sourceView = hostView
                popover.sourceRect = DuoSharePopoverAnchorPolicy.fallbackSourceRect(
                    hostBounds: hostView.bounds,
                    hingeRectInWindow: hingeRectInWindow
                )
            }
            popover.permittedArrowDirections = [.up, .down]
        }

        presenter.present(activityVC, animated: true)
    }
}
#else
/// macOS 轻量占位锚点盒，让跨平台社媒工坊无需大量 `#if os(iOS)` 状态分支。
@MainActor
final class DuoShareAnchorBox {
    init() {}
}

/// macOS 对应导出辅助：在 Finder 中展示导出的文件 URL。
@MainActor
enum DuoAnchoredSharePresenter {
    static func reveal(urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.activateFileViewerSelecting(urls)
    }

    static func present(
        items: [Any],
        from anchorBox: DuoShareAnchorBox? = nil,
        hingeRectInWindow: CGRect? = nil,
        cleanupURLs: [URL] = []
    ) {
        let urls = items.compactMap { $0 as? URL }
        if !urls.isEmpty {
            NSWorkspace.shared.activateFileViewerSelecting(urls)
        }
    }
}
#endif

extension View {
    /// 为分享/导出按钮绑定 iOS Popover 锚点捕获器（单层类型擦除，符合 SwiftUI 栈深护栏）。
    func kownDuoShareAnchor(_ box: DuoShareAnchorBox) -> AnyView {
        #if os(iOS)
        return self
            .background(DuoShareAnchorReader(box: box))
            .kownEraseToAnyView()
        #else
        return self.kownEraseToAnyView()
        #endif
    }
}
