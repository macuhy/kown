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
    /// 设置页自己分栏、尚未量到聊天列宽度时，继续走这条只看 size class 的重载。
    static func stacksResponsePanels(horizontal: UserInterfaceSizeClass?) -> Bool {
        horizontal == .compact
    }

    /// 两列可读面板大约需要 `panelMinimumWidth * 2 + 14`（约 454），聊天列窄于 480 点时改为堆叠。
    /// 阈值只看聊天列宽度，不看设备型号、idiom 或朝向。
    static let responsePanelStackBelowWidth: CGFloat = 480

    /// 回答面板堆叠：compact 一律堆叠；已测到的聊天列宽度不够两列可读时也堆叠。
    /// 宽度为 0 或未知时：compact 仍堆叠，regular 不因宽度未知而堆叠，测到后再走宽度规则。
    static func stacksResponsePanels(
        horizontal: UserInterfaceSizeClass?,
        columnWidth: CGFloat
    ) -> Bool {
        if stacksResponsePanels(horizontal: horizontal) {
            return true // pragma: allowlist secret
        }
        guard columnWidth > 0 else { return false }
        return columnWidth < responsePanelStackBelowWidth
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

    /// 系统 NavigationSplitView 开始稳定并排的最小窗口宽度。
    /// iPhone Duo 内屏竖屏约 669 点，系统会把侧栏叠在对话上并裁掉左侧文字；横屏约 951 点才会并排。
    /// 阈值只看可用宽度，不看设备型号或朝向。
    static let splitSideBySideMinimumWidth: CGFloat = 800

    /// 分栏窗口还不够宽时，不用系统叠层，改由我们自己把侧栏和对话并排放。
    /// 宽度尚未测到（0）时也先并排，避免竖屏内屏首帧先画出被裁切的叠层。
    static func usesManualSplitColumns(
        usesSplitNavigation: Bool,
        availableWidth: CGFloat
    ) -> Bool {
        guard usesSplitNavigation else { return false }
        return availableWidth <= 0 || availableWidth < splitSideBySideMinimumWidth
    }
}

private struct ChatColumnWidthKey: EnvironmentKey {
    static let defaultValue: CGFloat = 0
}

extension EnvironmentValues {
    /// 当前对话列实测宽度。0 表示尚未测到；由 MainContentView 用 onGeometryChange 上报。
    var chatColumnWidth: CGFloat {
        get { self[ChatColumnWidthKey.self] }
        set { self[ChatColumnWidthKey.self] = newValue }
    }
}

/// 模式栏在窄窗口里的排布。只看可用宽度，不看设备型号。
enum ModeTabBarLayout {
    /// 七个模式只显示图标时，大约需要的宽度：按钮、间距和左右内边距。
    static let minimumIconRowWidth: CGFloat = 7 * 36 + 6 * 4 + 24

    /// 可用宽度放不下图标行时，改成横向滚动，避免最后一个模式被裁掉。
    static func needsHorizontalScroll(availableWidth: CGFloat) -> Bool {
        availableWidth > 0 && availableWidth < minimumIconRowWidth
    }
}

/// 启动闪屏在矮窗口里的尺寸。iPhone Duo 内屏横屏高度大约 669，原来的大图会把底部按钮裁掉。
enum LaunchSplashLayout {
    /// 标志宽度同时受窗口宽和高限制，矮窗口优先缩小，给底部按钮留位置。
    static func logoWidth(in size: CGSize) -> CGFloat {
        let widthBound = min(size.width * 0.86, 390)
        // 普通竖屏继续用原来的宽度上限；只有矮窗口才按高度再缩小。
        guard usesCompactMetrics(height: size.height) else { return widthBound }
        return min(widthBound, size.height * 0.34)
    }

    /// 高度不够放下完整闪屏时，缩小间距并允许滚动。
    static func usesCompactMetrics(height: CGFloat) -> Bool {
        height > 0 && height < 760
    }
}

/// iOS 空会话页在矮窗口里的排布。只看可用高度，不看设备型号、idiom 或朝向。
/// 不改分栏导航的宽度阈值。
enum EmptyStateLayout {
    /// 低于此高度时，首屏要把示例提问提前到场景模板前面。
    /// Duo 内屏横屏约 669、外屏约 678，都落在这条线下面；内屏竖屏约 951 则继续用原来的顺序。
    static let shortWindowMaximumHeight: CGFloat = 760

    /// 高度已测到且小于 760 时，改用矮窗口顺序。
    /// 高度为 0 表示首帧还没测到，继续用原来的高窗口顺序，避免先闪一下重排。
    static func usesShortWindowOrder(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < shortWindowMaximumHeight
    }
}
