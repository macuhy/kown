import SwiftUI

/// iPhone Duo / iPad 等可缩放窗口的布局策略。
/// 只根据当前窗口的 size class 做决定，不看设备型号、朝向或 idiom。
/// 外屏竖屏是 compact×regular，内屏是 regular×regular；折叠、旋转、Split View 都会改 size class。
enum AdaptiveLayoutPolicy {
    /// 宽且够高时使用侧栏分栏。
    /// - 内屏、iPad 全屏：regular × regular → 分栏
    /// - 外屏竖屏、普通 iPhone：compact → 手机单栏
    /// - 横向很宽但高度 compact（大屏手机横屏）：高度不够开侧栏，仍走单栏
    static func usesSplitNavigation(
        horizontal: UserInterfaceSizeClass?,
        vertical: UserInterfaceSizeClass?
    ) -> Bool {
        horizontal == .regular && vertical != .compact
    }

    /// 窄窗口或矮窗口继续用手机顶栏、会话 sheet 和底部输入坞。
    static func usesCompactPhoneChrome(
        horizontal: UserInterfaceSizeClass?,
        vertical: UserInterfaceSizeClass?
    ) -> Bool {
        !usesSplitNavigation(horizontal: horizontal, vertical: vertical)
    }

    /// Council / Compare 等多列回答：横向 compact 时改成纵向堆叠，避免窄窗口被挤扁。
    /// size class 未知时保持并排，与改动前 `horizontalSizeClass == .compact` 的判断一致。
    static func stacksResponsePanels(horizontal: UserInterfaceSizeClass?) -> Bool {
        horizontal == .compact
    }

    /// Artifacts inspector 所需的最小窗口宽度。
    /// iPhone Duo 内屏大约 669 / 951 点：size class 已是 regular，但不够同时放下侧栏、对话和 inspector。
    /// 阈值只看可用宽度，不看设备型号或朝向。
    static let artifactInspectorMinimumWidth: CGFloat = 1100

    /// 是否把 Artifacts 做成右侧 inspector。
    /// 规则：分栏已打开，并且当前窗口可用宽度 ≥ 1100。
    /// 否则 Artifacts 继续走整页 sheet，和紧凑手机壳一致，避免 Duo 内屏第三列把对话挤扁。
    static func usesArtifactInspector(
        usesSplitNavigation: Bool,
        availableWidth: CGFloat
    ) -> Bool {
        usesSplitNavigation && availableWidth >= artifactInspectorMinimumWidth
    }
}
