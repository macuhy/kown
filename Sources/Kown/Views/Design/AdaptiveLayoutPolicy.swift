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
}
