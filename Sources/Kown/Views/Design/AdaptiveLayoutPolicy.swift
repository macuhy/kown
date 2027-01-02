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

    /// 对话列左右边距。模式栏、示例提问、输入坞和模型条共用，左右边缘才能落在同一条线上。
    /// 窄窗口留 12 点，宽窗口留 16 点。只看是否走手机壳，不看设备型号。
    static func phoneContentHorizontalInset(compactChrome: Bool) -> CGFloat {
        compactChrome ? 12 : 16
    }

    /// 分栏侧栏和对话列共用的左右边距。搜索框、会话卡片和模式栏落在同一条竖线上。
    static let splitColumnHorizontalInset: CGFloat = 16
    /// 分栏顶栏高度。侧栏「会话库」和对话标题用同一高度，下面的搜索框和模式栏才能对齐。
    static let splitHeaderHeight: CGFloat = 64
    /// 分栏里搜索框和模式按钮的高度。两边都按 44 点，手指更好点中。
    static let splitControlHeight: CGFloat = 44
    /// 搜索框和模式栏上下留白。和宽窗口模式栏的 8 点一致。
    static let splitControlVerticalPadding: CGFloat = 8
    /// 分栏介绍卡顶部留白。
    static let splitContentTopInset: CGFloat = 8
    /// 分栏会话列表顶部留白。和介绍卡用同一个 8 点，第一张会话卡片才能和介绍卡顶边齐平。
    static let splitSidebarContentTopInset: CGFloat = 8

    /// 分栏控制行总高度：控件本身加上上下留白。
    static func splitControlRowHeight() -> CGFloat {
        splitControlHeight + splitControlVerticalPadding * 2
    }

    /// 分栏空会话页和会话列表的顶部留白。手机单栏继续按矮窗口自己的间距，不走这一档。
    static func splitAlignedContentTopInset(compactChrome: Bool, fallback: CGFloat) -> CGFloat {
        compactChrome ? fallback : splitContentTopInset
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

    /// iPhone Duo 内屏「折痕双栏 Studio」（左对话 + 右画布/PDF）所需的最小窗口宽度。
    /// 7.6" 内屏竖屏约 669pt、横屏约 951pt；激活工作台时自动收起左侧会话侧栏，两列围绕 24pt 中央折痕槽并排展示。
    static let duoSplitWorkbenchMinimumWidth: CGFloat = 640

    /// 是否启用 iPhone Duo 内屏「折痕双栏 Studio」（左对话列 + 中央折痕槽 + 右侧工作台列）。
    /// - 仅在 `.innerUnfolded` 内屏展开态且可用宽度 ≥ 640pt 时启用；
    /// - 外屏 `.outerCompact` 继续收纳为顶栏胶囊/整页 sheet，桌面宽屏 `.desktopWide` 继续走系统 `.inspector`。
    /// - 传入 `availableHeight`（> 0）时额外校验折痕走向：在 iPhone Duo 内屏尺寸范围（宽 < 1100pt）内，
    ///   仅横向展开（宽 > 高，竖直折痕）才并排 50/50；669×951 旋转态的折痕是水平的，左右切成两条 ~322pt 窄栏
    ///   会让竖槽与水平物理折痕正交，此时退回 Sheet / 顶栏胶囊。
    /// - 不传高度（默认 nil）时保持旧版仅按宽度判定的行为，兼容既有调用方。
    static func usesDuoSplitWorkbench(
        posture: DuoDisplayPosture,
        availableWidth: CGFloat,
        availableHeight: CGFloat? = nil
    ) -> Bool {
        guard posture == .innerUnfolded else { return false }
        guard availableWidth.isFinite, availableWidth >= duoSplitWorkbenchMinimumWidth else { return false }
        if let availableHeight, availableHeight.isFinite, availableHeight > 0,
           availableWidth < artifactInspectorMinimumWidth {
            return availableWidth > availableHeight
        }
        return true
    }

    /// 判定 iPhone Duo 7.6" 内屏工作台的分屏壳层形态：
    /// - 951×669 书本横展（竖直折痕）：`.sideBySide`（左对话 + 24pt 竖直折痕 + 右工作台）；
    /// - 669×951 笔记本竖持（水平折痕）：`.clamshellTopBottom`（上工作台 + 24pt 水平折痕 + 下对话）；
    /// - 外屏 / 桌面宽屏 / 尺寸不足：`.none`。
    static func duoWorkbenchSplitLayout(
        posture: DuoDisplayPosture,
        availableWidth: CGFloat,
        availableHeight: CGFloat
    ) -> DuoWorkbenchSplitLayout {
        guard posture == .innerUnfolded else { return .none }
        guard availableWidth.isFinite, availableHeight.isFinite,
              availableWidth > 0, availableHeight > 0 else { return .none }
        if availableWidth >= artifactInspectorMinimumWidth {
            return .sideBySide
        }
        guard availableWidth >= duoSplitWorkbenchMinimumWidth else { return .none }
        if availableWidth > availableHeight {
            return .sideBySide
        }
        if availableHeight >= duoSplitWorkbenchMinimumWidth {
            return .clamshellTopBottom
        }
        return .none
    }

    /// 系统 NavigationSplitView 开始稳定并排的最小窗口宽度。
    /// iPhone Duo 内屏竖屏约 669 点，系统会把侧栏叠在对话上并裁掉左侧文字；横屏约 951 点才会并排。
    /// 阈值只看可用宽度，不看设备型号或朝向。
    /// Duo 内屏横屏约 951 点也用自己的并排列。折叠、展开和旋转时对话页留在同一套结构里，已经打开的弹窗才不会被关掉。
    static let splitSideBySideMinimumWidth: CGFloat = artifactInspectorMinimumWidth

    /// 自己并排时的侧栏宽度。内屏横屏留 320 点，内屏竖屏收到 300 点，把宽度让给对话列。
    static func manualSidebarWidth(availableWidth: CGFloat) -> CGFloat {
        availableWidth >= 800 ? 320 : 300
    }

    /// 分栏窗口还不够宽时，不用系统叠层，改由我们自己把侧栏和对话并排放。
    /// 宽度尚未测到（0）时也先并排，避免竖屏内屏首帧先画出被裁切的叠层。
    static func usesManualSplitColumns(
        usesSplitNavigation: Bool,
        availableWidth: CGFloat
    ) -> Bool {
        guard usesSplitNavigation else { return false }
        return availableWidth <= 0 || availableWidth < splitSideBySideMinimumWidth
    }

    /// 键盘盖住对话列底部时，还要再抬起的高度。
    /// 系统若已经用安全区把列底收上去，重叠为 0，不再重复留白。
    /// `containerMaxY` 是当前列底，`appliedInset` 是已经加上的抬起高度，两者相加还原未抬起时的列底。
    static func keyboardBottomInset(
        containerMaxY: CGFloat,
        appliedInset: CGFloat,
        keyboardMinY: CGFloat,
        keyboardHeight: CGFloat
    ) -> CGFloat {
        guard keyboardHeight > 1, containerMaxY > 0 else { return 0 }
        let unpaddedBottom = containerMaxY + max(0, appliedInset)
        let overlap = max(0, unpaddedBottom - keyboardMinY)
        // 列底如果量在留白外侧，抬起后底边不动，重叠会一轮轮累加。抬起高度最多等于键盘高度。
        return min(overlap, keyboardHeight)
    }

    /// 把布局尺寸收成滚动区身份里的整数。
    /// 无穷大、NaN、非正数，以及大到 Int 装不下的有限值都返回空，调用方改用固定名字，避免 Int 转换崩溃。
    static func layoutIdentityComponent(_ value: CGFloat) -> Int? {
        guard value.isFinite else { return nil }
        let rounded = value.rounded()
        guard let component = Int(exactly: rounded), component > 0 else { return nil }
        return component
    }

    /// 横屏窗口右侧要给时间、Wi-Fi 留出的宽度。系统若已给出足够的右侧安全区，就不再额外加。
    static let trailingStatusClearanceWidth: CGFloat = 56

    /// 横屏且右侧安全区不足时，尾部按钮要再往左让开状态图标。
    /// 只看窗口宽高和安全区，不看设备型号。竖屏状态栏在顶部，不加这段间距。
    static func extraTrailingStatusClearance(
        windowSize: CGSize,
        safeAreaTrailing: CGFloat
    ) -> CGFloat {
        extraLandscapeStatusClearance(windowSize: windowSize, safeArea: safeAreaTrailing)
    }

    /// 横屏时状态图标可能在左侧或右侧。这一侧安全区不够时，补上差额，避免按钮画进状态条。
    /// 竖屏返回 0。安全区已经够宽时也返回 0，避免和系统边距叠两次。
    static func extraLandscapeStatusClearance(
        windowSize: CGSize,
        safeArea: CGFloat
    ) -> CGFloat {
        guard windowSize.width > windowSize.height, windowSize.height > 0 else { return 0 }
        // 这一侧安全区已经能放下状态图标时，系统边距就够了。
        if safeArea >= 40 { return 0 }
        return max(0, trailingStatusClearanceWidth - safeArea)
    }

    /// 这一侧已经让开的宽度。窗口安全区和对话列离窗口边缘的实测距离取较大值。
    /// Duo 横屏有时把窗口安全区报成 0，但列已经被系统推开；分栏时左侧实测距离里还有侧栏。
    static func landscapeReservedInset(measuredInset: CGFloat, safeArea: CGFloat) -> CGFloat {
        max(0, max(measuredInset, safeArea))
    }

    /// 横屏时这一侧还要再让开多少。已经让开的宽度够放状态图标时返回 0。
    /// 另一侧安全区已经留出状态列时，这一侧也不再补。Duo 外屏横屏只在左侧留 84 点，右侧安全区是 0；再给右侧补一段，右边会空出一条。
    static func extraLandscapeStatusClearance(
        windowSize: CGSize,
        measuredInset: CGFloat,
        safeArea: CGFloat,
        oppositeSafeArea: CGFloat = 0
    ) -> CGFloat {
        // 另一侧已经是状态列时，状态图标不在这一侧，差额保持 0。
        if oppositeSafeArea >= 40 { return 0 }
        return extraLandscapeStatusClearance(
            windowSize: windowSize,
            safeArea: landscapeReservedInset(measuredInset: measuredInset, safeArea: safeArea)
        )
    }

    /// 左右边距不一致时，不再给较窄的一侧补差额。
    /// 状态图标或右侧状态轨只占住它们所在的那一侧。另一侧保持普通内容边距，宽度留给正文。
    /// 横屏和竖屏都返回 0。Duo 外屏竖屏的时间和 Wi-Fi 在右侧，左边不再跟着空出同样宽的一条。
    static func landscapeMarginBalance(
        windowSize: CGSize,
        leadingMargin: CGFloat,
        trailingMargin: CGFloat
    ) -> (leading: CGFloat, trailing: CGFloat) {
        guard windowSize.width > 0, windowSize.height > 0 else { return (0, 0) }
        guard leadingMargin.isFinite, trailingMargin.isFinite else { return (0, 0) }
        // 边距读数只用来确认这次测量有效。真正让开状态条的宽度仍由状态条间距负责。
        return (0, 0)
    }

    /// 右侧状态轨至少要放下 44 点按钮，两侧再留一点空隙。
    static let trailingModeRailMinimumWidth: CGFloat = 56
    /// 右侧模式轨的宽度。轨本身大约 96 点，按钮居中后不会贴住窗口边缘。
    static let trailingModeRailWidth: CGFloat = 72
    /// 模式轨从状态图标下面开始。外屏竖屏的时间和 Wi-Fi 大约停在 141 点。
    /// Wi-Fi 下面的灰色圆点大约停在 149 点。轨顶再往下留出空隙，圆点才不会压在轨的圆角上。
    static let trailingModeRailTopInset: CGFloat = 172
    /// 分栏竖屏的时间和 Wi-Fi 停在窗口顶部，圆点大约停在 65 点。
    /// 轨从顶栏一带开始，右侧不再空出外屏状态列那么高的一段。
    static let splitPortraitModeRailTopInset: CGFloat = 88
    /// 分栏横屏的 Wi-Fi 在窗口右侧，圆点大约停在 97 点。轨从圆点下面开始，标题行右侧不再空一大块。
    static let splitLandscapeModeRailTopInset: CGFloat = 112

    /// 模式轨顶边离窗口顶部的距离。外屏竖屏继续躲开右侧状态列。
    /// 分栏竖屏的状态图标在顶部，分栏横屏的圆点比外屏更高，两种都比 172 点更靠上。
    /// 窗口尺寸还没量到时，先用外屏竖屏的距离，避免轨画到状态图标上。
    static func modeRailTopInset(compactChrome: Bool, windowSize: CGSize) -> CGFloat {
        guard windowSize.width > 0, windowSize.height > 0 else { return trailingModeRailTopInset }
        if compactChrome { return trailingModeRailTopInset }
        if windowSize.height >= windowSize.width {
            return splitPortraitModeRailTopInset
        }
        return splitLandscapeModeRailTopInset
    }

    /// 模式轨从第一个模式到新建按钮，至少要占这么高（7×44 + 6×4 + 内边距与底部操作区 ≈ 480pt）。
    static let modeRailMinimumContentHeight: CGFloat = 480

    /// 模式轨底部安全留白。
    /// 5.4" 外屏竖屏底部已有 Home Indicator 安全区时保留紧凑 8pt 呼吸距，避免叠加后把模式轨顶回顶部状态图标区；
    /// 无底部安全区或分栏大屏时保持 16pt 标准底距。
    static func modeRailBottomPadding(compactChrome: Bool, bottomSafeArea: CGFloat) -> CGFloat {
        let safeBottom = bottomSafeArea.isFinite ? max(0, bottomSafeArea) : 0
        if compactChrome && safeBottom >= 16 {
            return 8
        }
        return 16
    }

    /// 键盘弹起后，剩下的高度放不下整条轨时，轨留在原位，下半截让键盘盖住。
    /// 继续跟着键盘收高度，轨会比对话页还高，整页会被顶出屏幕上沿，按钮也会压到时间和 Wi-Fi。
    static func modeRailIgnoresKeyboard(topInset: CGFloat, visibleHeight: CGFloat) -> Bool {
        guard visibleHeight.isFinite, visibleHeight > 0 else { return false }
        return visibleHeight < topInset + modeRailMinimumContentHeight + 16
    }

    /// 矮窗口或笔记本上下分屏下半屏弹出键盘后，标题行和模式栏先收起，把剩下的高度留给对话。
    /// Duo 外屏横屏高约 466 点，两行顶栏会把对话压到只剩 80 点；669×951 笔记本下半屏约 463pt，
    /// 弹软键盘时折叠顶栏可立释 124pt。外接键盘的快捷栏只有几十点高，不算弹出键盘。
    static func collapsesChromeForKeyboard(
        compactChrome: Bool,
        windowSize: CGSize,
        keyboardMinY: CGFloat,
        isClamshellBottomPane: Bool = false
    ) -> Bool {
        guard keyboardMinY.isFinite, windowSize.height > 0 else { return false }
        let keyboardVisible = windowSize.height - keyboardMinY > 100
        guard keyboardVisible else { return false }
        if isClamshellBottomPane {
            return true
        }
        guard compactChrome else { return false }
        return windowSize.height < EmptyStateLayout.denseShortWindowMaximumHeight
    }

    /// 竖屏弹窗的右侧留着状态列时，状态图标只占上面一段。图标下面的正文可以用到右边缘。
    static func reclaimsTrailingStatusColumn(contentSize: CGSize, trailingSafeArea: CGFloat) -> Bool {
        guard contentSize.width > 0, contentSize.height > contentSize.width else { return false }
        return trailingSafeArea.isFinite && trailingSafeArea >= trailingModeRailMinimumWidth
    }

    /// 弹窗里某一块正文能不能用满右侧。
    /// 这块内容的顶部还停在时间和 Wi-Fi 旁边时，整块继续让开状态列，避免输入框钻到图标下面。
    /// 顶部已经落到状态图标下面，才放宽到右边缘。
    /// 已经放宽时，顶部要再往上收回一段才关掉，避免弹窗动画停在临界点附近来回切换。
    static func reclaimsStatusColumnContent(
        frame: CGRect,
        trailingSafeArea: CGFloat,
        previouslyReclaiming: Bool = false
    ) -> Bool {
        guard reclaimsTrailingStatusColumn(contentSize: frame.size, trailingSafeArea: trailingSafeArea) else {
            return false
        }
        // 放宽后的收回线比打开线低 12 点。动画里顶部在 156 点附近抖一下，不会反复改安全区。
        let threshold = previouslyReclaiming
            ? trailingStatusIconsBottom - statusColumnReclaimHysteresis
            : trailingStatusIconsBottom
        return frame.minY >= threshold
    }

    /// 状态列放宽的收回余量。打开仍看 156 点，已经打开后要升回 144 点以上才重新让开。
    static let statusColumnReclaimHysteresis: CGFloat = 12

    /// 放宽右侧之后，内容自己量到的 trailing safe area 可能掉成 0。
    /// 这个 0 是放宽造成的，竖屏里要继续沿用放宽前的宽度，否则开关会来回跳，启动弹窗卡在过渡动画里。
    /// 横屏或内容尺寸还没量到时，窗口自己的安全区会变，这时接受新的读数。
    static func stableStatusColumnTrailingInset(
        previous: CGFloat,
        measured: CGFloat,
        contentSize: CGSize
    ) -> CGFloat {
        guard measured.isFinite else { return previous.isFinite ? previous : 0 }
        let portrait = contentSize.width > 0 && contentSize.height > contentSize.width
        let keptWideInset = previous.isFinite && previous >= trailingModeRailMinimumWidth
        let measuredCollapsed = measured < trailingModeRailMinimumWidth
        if portrait && keptWideInset && measuredCollapsed {
            return previous
        }
        return max(0, measured)
    }

    /// 结合窗口级真实安全区与局部安全区读数，解析当前有效的右侧状态列宽度。
    /// 窗口级 `viewportMetrics.safeAreaTrailing` 永远不受子节点 `.ignoresSafeArea` 影响：
    /// 当窗口尺寸有效时直接采信窗口级真实值（外屏竖屏→669×951 内屏竖屏展开瞬间精确归零，不永久滞留 84pt）；
    /// 仅在窗口度量尚未就绪时降级使用局部滞回逻辑。
    static func resolvedStatusColumnTrailingInset(
        windowSize: CGSize,
        windowSafeAreaTrailing: CGFloat,
        previousLocal: CGFloat,
        measuredLocal: CGFloat,
        contentSize: CGSize
    ) -> CGFloat {
        if windowSize.width > 0, windowSize.height > 0, windowSafeAreaTrailing.isFinite {
            return max(0, windowSafeAreaTrailing)
        }
        return stableStatusColumnTrailingInset(
            previous: previousLocal,
            measured: measuredLocal,
            contentSize: contentSize
        )
    }

    /// 分带回收判定：对于 `NavigationStack` 根 `ScrollView`（顶部从 `y ≈ 56..64pt` 起步），
    /// 在外屏竖屏存在右侧状态列（`trailingSafeArea >= 56pt`）时允许滚动区用满 466pt 宽度，
    /// 并返回顶部首带需要避让状态图标的右侧留白宽度（否则为 0）。
    static func topBandStatusColumnTrailingAvoidance(
        viewportSize: CGSize,
        trailingSafeArea: CGFloat
    ) -> CGFloat {
        guard reclaimsTrailingStatusColumn(contentSize: viewportSize, trailingSafeArea: trailingSafeArea) else {
            return 0
        }
        return max(0, trailingSafeArea)
    }

    /// 计算 regular SizeClass（iPhone Duo 内屏 / iPad）下 `UIActivityViewController` popover 的安全锚点：
    /// 锚定在右下安全区并避开中央 24pt 竖直物理折痕，防止无锚点崩溃或弹窗正压折痕。
    static func sharePopoverAnchorRect(
        in bounds: CGRect,
        safeAreaInsets: EdgeInsets,
        hingeRect: CGRect? = nil
    ) -> CGRect {
        guard bounds.width.isFinite, bounds.height.isFinite,
              bounds.width > 0, bounds.height > 0 else {
            return CGRect(x: 0, y: 0, width: 1, height: 1)
        }
        let trailingSafe = safeAreaInsets.trailing.isFinite ? max(0, safeAreaInsets.trailing) : 0
        let bottomSafe = safeAreaInsets.bottom.isFinite ? max(0, safeAreaInsets.bottom) : 0
        var anchorX = max(bounds.minX + 24, bounds.maxX - trailingSafe - 24)
        let anchorY = max(bounds.minY + 24, bounds.maxY - bottomSafe - 24)
        if let hinge = hingeRect, hinge.height >= hinge.width {
            if anchorX >= hinge.minX - 8 && anchorX <= hinge.maxX + 8 {
                let rightCandidate = hinge.maxX + 20
                anchorX = rightCandidate <= bounds.maxX - 16
                    ? rightCandidate
                    : max(bounds.minX + 16, hinge.minX - 20)
            }
        }
        return CGRect(x: anchorX, y: anchorY, width: 1, height: 1)
    }

    /// 竖屏的时间和 Wi-Fi 停在窗口上半段，下面的圆点大约到 150 点。
    static let trailingStatusIconsBottom: CGFloat = 156

    /// 从底部弹出的会话列表能不能用满右侧。`frame` 是列表在窗口里的位置，不含右侧安全区。
    /// 半屏时整张弹窗都在状态图标下面，标题、搜索和列表一起放宽。
    /// 拉到全屏时，标题和搜索仍让开图标，只有下面的列表放宽。横屏的图标可能停在任意高度，不放宽。
    /// `previouslyReclaimingHeader` 复用 12pt 滞回线（156pt 打开 / 144pt 收回），消除拖动临界点闪烁。
    static func sheetStatusColumnReclaim(
        frame: CGRect,
        trailingSafeArea: CGFloat,
        previouslyReclaimingHeader: Bool = false
    ) -> (header: Bool, list: Bool) {
        guard trailingSafeArea.isFinite, trailingSafeArea >= trailingModeRailMinimumWidth else { return (false, false) }
        guard frame.width > 0, frame.maxY > frame.width + trailingSafeArea else { return (false, false) }
        let headerThreshold = previouslyReclaimingHeader
            ? trailingStatusIconsBottom - statusColumnReclaimHysteresis
            : trailingStatusIconsBottom
        return (frame.minY >= headerThreshold, true) // pragma: allowlist secret
    }

    /// 模式轨在卡片右侧的空位里左右居中。这块空位比轨宽时，两侧留出同样的空隙，按钮中线才能和 Wi-Fi 中线对齐。
    /// 空位不比轨宽时返回 0，轨继续贴住窗口右侧，避免再往左盖住正文。
    static func trailingModeRailTrailingInset(reservedWidth: CGFloat) -> CGFloat {
        guard reservedWidth.isFinite, reservedWidth > trailingModeRailWidth else { return 0 }
        return (reservedWidth - trailingModeRailWidth) / 2
    }

    /// 分栏对话列给右侧模式轨补的宽度。已经让开的边距够放轨、已激活 Duo 双栏工作台或竖直折痕展开侧栏时返回 0，避免再往左挤出空边。
    static func splitModeRailTrailingPadding(
        windowSize: CGSize,
        currentTrailingReserved: CGFloat,
        isWorkbenchSplitActive: Bool = false,
        isVerticalHingeSidebarActive: Bool = false
    ) -> CGFloat {
        guard usesTrailingModeRail(
            compactChrome: false,
            windowSize: windowSize,
            trailingReservedWidth: currentTrailingReserved,
            isWorkbenchSplitActive: isWorkbenchSplitActive,
            isVerticalHingeSidebarActive: isVerticalHingeSidebarActive
        ) else { return 0 }
        guard currentTrailingReserved.isFinite else { return trailingModeRailWidth }
        // 对话列已经停在窗口右缘内侧时，只补到轨宽。内屏横屏右侧本来就留着状态图标的空位，够放这条轨。
        return max(0, trailingModeRailWidth - max(0, currentTrailingReserved))
    }

    /// 竖屏紧凑窗口右侧状态轨够宽时，模式选择改放到这条轨上。
    /// 分栏大屏同样放到右侧，切换会话时模式轨也留在右边，主屏不再挤一排模式图标。
    /// 7.6" 内屏激活 Duo 双栏工作台（`isWorkbenchSplitActive == true`）或竖直折痕展开且侧栏可见
    /// （`isVerticalHingeSidebarActive == true`）时立即收起右侧模式轨并回退到对话列顶部紧凑模式条，
    /// 将右半屏对话列从 392pt 解放回 464pt（跨越双列对比与 380pt 工具行门槛）。
    /// 紧凑横屏不走这条轨，外屏横屏的状态图标不占右侧整列。普通 iPhone 右侧让开不够，继续用顶部模式栏。
    /// 只看窗口尺寸、是否紧凑壳、右侧让开的宽度和双栏/侧栏激活态，不看设备型号。
    static func usesTrailingModeRail(
        compactChrome: Bool,
        windowSize: CGSize,
        trailingReservedWidth: CGFloat,
        isWorkbenchSplitActive: Bool = false,
        isVerticalHingeSidebarActive: Bool = false
    ) -> Bool {
        guard !isWorkbenchSplitActive, !isVerticalHingeSidebarActive else { return false }
        guard windowSize.width > 0, windowSize.height > 0 else { return false }
        if !compactChrome {
            // 分栏要够宽够高。对话列让出轨宽后，正文仍留在侧栏右侧。
            return windowSize.width >= 600 && windowSize.height >= 500
        }
        // 紧凑壳只在竖屏使用右侧轨。横屏高度不够竖排七个模式和新建按钮。
        guard windowSize.height > windowSize.width else { return false }
        guard trailingReservedWidth.isFinite else { return false }
        return trailingReservedWidth >= trailingModeRailMinimumWidth
    }

    /// 分栏横屏时，右侧仍为了躲开状态图标留出边距。
    /// 左侧保持侧栏自己的边距，不再补成和右侧一样宽。补齐会在侧栏左边空出一条，内屏横屏因此浪费宽度。
    /// 竖屏和横屏都返回 0。右侧让开状态图标的宽度保持不变。
    static func splitLandscapeLeadingBalance(
        windowSize: CGSize,
        leadingMargin: CGFloat,
        trailingMargin: CGFloat
    ) -> CGFloat {
        // 窗口或边距读数无效时也不补。左侧继续用侧栏原来的内边距。
        guard windowSize.width > 0, windowSize.height > 0 else { return 0 }
        guard leadingMargin.isFinite, trailingMargin.isFinite else { return 0 }
        return 0
    }

    /// 紧凑壳标题相对顶栏中线要挪多少，才能落到内容列正中。
    /// 标题默认就在顶栏中间，顶栏和下面的卡片是同一列，所以偏移保持 0。
    /// 标题还要停在左右控件内侧。空位不够或读数无效时返回 0，避免压住会话列表和右侧状态轨。
    static func compactTitleColumnOffset(
        headerMidX: CGFloat,
        titleWidth: CGFloat,
        leadingLimit: CGFloat,
        trailingLimit: CGFloat
    ) -> CGFloat {
        guard headerMidX.isFinite, titleWidth.isFinite, titleWidth > 0 else { return 0 }
        guard leadingLimit.isFinite, trailingLimit.isFinite, trailingLimit > leadingLimit else { return 0 }
        let half = titleWidth / 2
        let minCenter = leadingLimit + half
        let maxCenter = trailingLimit - half
        // 中间空位不够放下标题时，不挪，避免压住两侧按钮。
        guard maxCenter >= minCenter else { return 0 }
        // 内容列中线已经在左右控件之间时，标题留在这一列的正中，和下面的卡片对齐。
        let center = min(max(headerMidX, minCenter), maxCenter)
        return center - headerMidX
    }

    /// 紧凑壳标题相对顶栏中线要挪多少，才能落到窗口正中。
    /// 左右让开的宽度不一样时，内容列的中线会离开窗口中线。标题跟着窗口中线走，才能和底部横条对齐。
    /// 标题还要停在左右控件内侧。窗口或顶栏读数无效时返回 0，标题先留在顶栏中间。
    static func compactTitleWindowOffset(
        windowMidX: CGFloat,
        headerMidX: CGFloat,
        titleWidth: CGFloat,
        leadingLimit: CGFloat,
        trailingLimit: CGFloat
    ) -> CGFloat {
        guard windowMidX.isFinite, headerMidX.isFinite, titleWidth.isFinite, titleWidth > 0 else { return 0 }
        guard leadingLimit.isFinite, trailingLimit.isFinite, trailingLimit > leadingLimit else { return 0 }
        let half = titleWidth / 2
        let minCenter = leadingLimit + half
        let maxCenter = trailingLimit - half
        // 中间空位不够放下标题时，不再往窗口中线挪，避免压住两侧按钮。
        guard maxCenter >= minCenter else { return 0 }
        let center = min(max(windowMidX, minCenter), maxCenter)
        return center - headerMidX
    }

    /// 固定高度分栏顶栏与状态行的 Dynamic Type 上限：保证辅助字号放大时文字清晰且不破坏与侧栏 64pt/44pt 的水平对齐。
    static let headerMaximumDynamicTypeSize: DynamicTypeSize = .accessibility2

    /// 紧凑壳顶栏居中标题胶囊的最大宽度：
    /// 存在「恢复工作台」胶囊或处于极窄分屏时自动收窄，防止居中标题压住左右按钮；
    /// 宽窗口或放大 Dynamic Type 时适度放宽至 216pt 减少截断。
    static func compactTitleMaxWidth(
        availableWidth: CGFloat,
        hasRestorePill: Bool,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> CGFloat {
        guard availableWidth.isFinite, availableWidth > 0 else {
            return hasRestorePill ? 128 : 164
        }
        let sideAllowance: CGFloat = hasRestorePill ? 220 : 124
        let rawBudget = availableWidth - sideAllowance
        let upperCap: CGFloat
        if hasRestorePill {
            upperCap = dynamicTypeSize >= .xxLarge ? 160 : 148
        } else {
            upperCap = dynamicTypeSize >= .xxLarge ? 216 : 188
        }
        let lowerCap: CGFloat = hasRestorePill ? 104 : 120
        guard rawBudget > lowerCap else { return lowerCap }
        return min(upperCap, rawBudget.rounded(.down))
    }

    /// 桌面端顶栏次级指标徽章（轮次 / 模型数）在窄窗口或辅助大字号时自动收起，优先保全标题与操作按钮不被挤压。
    static func showsDesktopHeaderMetrics(
        columnWidth: CGFloat,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> Bool {
        guard dynamicTypeSize < .accessibility1 else { return false }
        guard columnWidth.isFinite, columnWidth > 0 else { return true }
        return columnWidth >= 680
    }

    /// 桌面端顶栏模式副标题在极窄列或特大辅助字号时收起，避免主标题被压成省略号。
    static func showsDesktopHeaderSubtitle(
        columnWidth: CGFloat,
        dynamicTypeSize: DynamicTypeSize = .large
    ) -> Bool {
        guard dynamicTypeSize < .accessibility2 else { return false }
        guard columnWidth.isFinite, columnWidth > 0 else { return true }
        return columnWidth >= 560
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
    /// 单颗模式图标按钮触控宽度（满足 Apple HIG 44pt 热区）。
    static let iconButtonWidth: CGFloat = 44
    /// 相邻模式图标按钮之间的水平间距。
    static let iconSpacing: CGFloat = 4
    /// 模式图标排布步进：44pt 按钮 + 4pt 间距 = 48pt。
    static let iconStride: CGFloat = iconButtonWidth + iconSpacing
    /// 横排胶囊容器左右总内边距（各 4pt）。
    static let containerHorizontalPadding: CGFloat = 8
    /// 分页翻页按钮触控热区宽度（与模式按钮同为 44pt）。
    static let pagingButtonWidth: CGFloat = 44

    /// 七个模式只显示图标时，精确需要的宽度：7 × 44 + 6 × 4 + 8 = 340pt。
    static let minimumIconRowWidth: CGFloat = 7 * iconButtonWidth + 6 * iconSpacing + containerHorizontalPadding

    /// 七个模式都带中文标签时大约需要的宽度。低于这个宽度就改成图标，避免文字被挤成半截。
    /// Duo 内屏横屏打开侧栏后，对话列往往落在这条线附近。
    static let minimumLabeledRowWidth: CGFloat = 500

    /// 可用宽度放不下图标行时，改成分页显示，避免最后一个模式被裁掉。
    static func needsHorizontalScroll(availableWidth: CGFloat) -> Bool {
        availableWidth > 0 && availableWidth < minimumIconRowWidth
    }

    /// 窄模式条一次能放下的图标个数。按 44pt 按钮 + 4pt 间距（48pt 步进）精确计算，
    /// 放不下全部时为右侧 44pt 翻页热区预留空间（含 4pt 间距）。
    /// 宽度还没测到或无效时返回 4，首帧先少画几个，避免图标落到更多和新建下面。
    static func visibleIconCount(availableWidth: CGFloat, modeCount: Int = 7) -> Int {
        guard modeCount > 0 else { return 0 }
        guard availableWidth.isFinite, availableWidth > iconButtonWidth else { return min(4, modeCount) }
        let innerWidth = max(0, availableWidth - containerHorizontalPadding)
        let full = max(1, Int((innerWidth + iconSpacing) / iconStride))
        if full >= modeCount { return modeCount }
        let pagedWidth = max(0, innerWidth - pagingButtonWidth)
        let paged = max(1, Int(pagedWidth / iconStride))
        return min(paged, modeCount)
    }

    /// 宽度已经测到，并且放得下完整标签时，才显示模式名称。
    /// 宽度为 0 表示首帧还没测到，先用图标，避免先画出被挤扁的文字。
    static func showsLabels(availableWidth: CGFloat) -> Bool {
        availableWidth >= minimumLabeledRowWidth
    }

    /// 宽度足够且未处于特大辅助字号（>= .xxxLarge）时才显示文字标签；
    /// 特大辅助字号自动降级为图标分页，防止中文标签在胶囊内切碎。
    static func showsLabels(availableWidth: CGFloat, dynamicTypeSize: DynamicTypeSize) -> Bool {
        guard dynamicTypeSize < .xxxLarge else { return false }
        return showsLabels(availableWidth: availableWidth)
    }

    /// 模式按钮这一段能用的宽度。扣掉更多、新建和它们之间的间距，避免图标画到这两个按钮下面。
    /// 模式栏宽度还没测到时返回 0，调用方继续用图标横滑。
    static func slotWidth(
        barWidth: CGFloat,
        trailingControlsWidth: CGFloat,
        spacing: CGFloat
    ) -> CGFloat {
        guard barWidth > 0 else { return 0 }
        return max(0, barWidth - trailingControlsWidth - spacing)
    }
}

/// iOS 输入坞工具行的排布。只看工具行实测宽度，不看设备型号。
enum ComposerToolRowLayout {
    /// 一排完整工具按钮大约需要的宽度。窄于这个宽度时，横滑后的「更多」会停在发送按钮上。
    /// Duo 内屏竖屏打开侧栏后，对话列经常落在这条线下面。
    static let compactMaximumWidth: CGFloat = 380

    /// 宽度已测到且窄于 380 时，收成加号菜单。
    /// 宽度为 0 表示首帧还没测到，先保持原来的工具排，避免先闪一下再重排。
    static func usesCompactTools(rowWidth: CGFloat) -> Bool {
        rowWidth > 0 && rowWidth < compactMaximumWidth
    }

    /// 工具横滑区宽度。扣掉发送按钮和间距后，剩下的宽度才能跟着窗口收窄。
    /// 宽度还没测到时返回空，首帧先不要把横滑区钉死。
    static func scrollWidth(rowWidth: CGFloat, sendButtonSize: CGFloat, spacing: CGFloat = 8) -> CGFloat? {
        guard rowWidth > 0 else { return nil }
        return max(0, rowWidth - sendButtonSize - spacing)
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

    /// 空会话页「Store 预览舞台」入口的呈现样式。
    enum StorePreviewStageEntryStyle: Equatable, Sendable {
        /// 高窗口：介绍卡内完整入口按钮。
        case card
        /// 矮窗口（Duo 内屏横屏 / 外屏竖屏）：介绍卡内单行精巧胶囊。
        case capsule
        /// 极矮窗口（外屏横屏）：标题行尾部 44pt 图标按钮。
        case icon
    }

    /// 按滚动区高度选择预览舞台入口样式，任何高度都保留入口，Duo 内外屏不再永远看不到。
    static func storePreviewStageEntryStyle(availableHeight: CGFloat) -> StorePreviewStageEntryStyle {
        if usesDenseShortWindow(availableHeight: availableHeight) { return .icon }
        if usesShortWindowOrder(availableHeight: availableHeight) { return .capsule }
        return .card
    }

    /// 高度已测到且小于 760 时，改用矮窗口顺序。
    /// 高度为 0 表示首帧还没测到，继续用原来的高窗口顺序，避免先闪一下重排。
    static func usesShortWindowOrder(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < shortWindowMaximumHeight
    }

    /// 低于这个高度时，介绍卡只留标题和启用入口，把首屏让给示例提问。
    /// Duo 外屏横屏大约 466 点，沿用普通矮窗口介绍卡时，示例提问会整段落到输入坞下面。
    static let denseShortWindowMaximumHeight: CGFloat = 520

    /// 高度已测到且小于 520 时，使用更紧的空会话排版。
    /// 高度为 0 时保持普通排版，等测到高度再收紧。
    static func usesDenseShortWindow(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < denseShortWindowMaximumHeight
    }

    /// 滚动区低于这个高度时，介绍卡会把示例提问挤到输入坞下面。
    /// 翻译模式会多出模型条和语言选项，Duo 外屏横屏的滚动区经常落到这条线下面。
    /// 普通 iPhone 横屏议会大约 166。介绍卡留下时，第四条提问会卡在输入坞上沿。
    /// Duo 外屏横屏议会大约 216，介绍卡和五条提问还能一起停在输入坞上方。
    static let heroHiddenMaximumHeight: CGFloat = 180

    /// 高度已测到且小于 180 时，先收起介绍卡，让示例提问留在首屏。
    /// 高度为 0 时先保留介绍卡，等滚动区测到高度再决定。
    static func hidesEmptyStateHero(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < heroHiddenMaximumHeight
    }

    /// iOS 上示例提问本身加高到 42 点，加上上下各 2 点的点击范围正好 44 点。
    /// 40 点加上点击范围只有 42 点，手指容易点偏。Mac 用鼠标，保持 40 点。
    static let samplePromptMinimumHeight: CGFloat = {
        #if os(iOS)
        return 42
        #else
        return 40
        #endif
    }()
    /// 滚动区低于这个高度时，五条提问加高后放不进首屏，保持原来的高度。
    static let samplePromptTallMinimumViewport: CGFloat = 300

    static func samplePromptMinimumHeight(availableHeight: CGFloat) -> CGFloat {
        availableHeight >= samplePromptTallMinimumViewport ? samplePromptMinimumHeight : 0
    }

    /// 滚动区再矮一截时，标题行会把最后一条示例提问推进输入坞。
    /// Duo 外屏横屏议会大约 216，直接模式大约 175，标题留下时最后一条胶囊会被切开。
    /// 内屏横屏议会的滚动区大约 400。场景芯片加高到 44 点后，标题留下时第一排芯片会压到输入坞上沿。
    static let sampleHeaderHiddenMaximumHeight: CGFloat = 430

    /// 高度已测到且小于 430 时，收起「试试这些提问」，场景芯片才能整颗停在输入坞上方。
    /// 高度为 0 时先保留标题，等滚动区测到高度再决定。
    static func hidesSamplePromptHeader(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < sampleHeaderHiddenMaximumHeight
    }

    /// 矮窗口里场景模板和示例提问的说明行会把第一排芯片推进输入坞。
    /// 和矮窗口顺序用同一条高度线：滚动区低于 760 时先收起说明，芯片本身仍保留。
    static func hidesEmptyStateSectionSubtitle(availableHeight: CGFloat) -> Bool {
        usesShortWindowOrder(availableHeight: availableHeight)
    }

    /// 矮窗口的完整介绍卡会把快速开始标题推进输入坞。
    /// 普通 iPhone 竖屏滚动区大约 541，留下说明后「快速开始」只露出上半截。
    /// 分栏窄列同样收成标题行，折行提问下面的场景芯片才露得全。
    /// 高度为 0 时先保持原样，等滚动区测到高度再收。
    static func usesShortSplitHero(availableHeight: CGFloat, compactChrome: Bool) -> Bool {
        // 紧凑壳和分栏都按滚动区高度收介绍卡。参数留着，调用处不用改测量方式。
        _ = compactChrome
        return usesShortWindowOrder(availableHeight: availableHeight)
    }

    /// 滚动区低于这条线时，快速开始和模型状态会只露出半截。
    /// 外屏竖屏议会大约 482，内屏竖屏直接模式大约 513，都还放不下第一条提示。
    /// 内屏竖屏议会大约 601。窄列里提示会折行，是否收起改由分栏阈值判断。高度为 0 时先保留。
    static let quickStartHiddenMaximumHeight: CGFloat = 520

    static func hidesEmptyStateQuickStart(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < quickStartHiddenMaximumHeight
    }

    /// 快速开始只留一条后，模型状态卡会顶上来。普通 iPhone 竖屏大约 541，标题会被输入坞切开。
    /// 内屏竖屏辩论大约 601，说明行会露出来并被输入坞切开。分栏改用更高的收起线。高度为 0 时先保留。
    static let providerSummaryHiddenMaximumHeight: CGFloat = 580

    static func hidesEmptyStateProviderSummary(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < providerSummaryHiddenMaximumHeight
    }

    /// 内屏竖屏议会大约 601。第二条提示放不进首屏时，卡片底边仍会被输入坞切开。
    /// 低于 700 时只留第一条，整张卡片停在输入坞上方。高度为 0 时先显示三条。
    static let quickStartTwoTipMaximumHeight: CGFloat = 700

    static func emptyStateQuickStartTipCount(availableHeight: CGFloat) -> Int {
        if availableHeight > 0 && availableHeight < quickStartTwoTipMaximumHeight {
            return 1
        }
        return 3
    }

    /// 外屏横屏滚动区大约 141 到 216。辩论只有四条提问，场景模板标题会从输入坞上沿露出来。
    /// 内屏横屏大约 309，场景芯片还能整排停在输入坞上方。高度为 0 时先保留。
    static let scenarioHiddenMaximumHeight: CGFloat = 280

    static func hidesEmptyStateScenarios(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < scenarioHiddenMaximumHeight
    }

    /// 内屏竖屏是分栏窄列，滚动区大约 601。快速开始提示会折成两行，底边被输入坞切开。
    /// 普通 iPhone 竖屏大约 541，一条提示还能整行留下，所以紧凑壳继续用 520。
    static let splitQuickStartHiddenMaximumHeight: CGFloat = 640

    static func hidesEmptyStateQuickStart(availableHeight: CGFloat, compactChrome: Bool) -> Bool {
        guard availableHeight > 0 else { return false }
        // 分栏窄列比普通手机更早放不下折行后的提示，先把快速开始整块收起。
        if !compactChrome && availableHeight < splitQuickStartHiddenMaximumHeight {
            return true // pragma: allowlist secret
        }
        return availableHeight < quickStartHiddenMaximumHeight
    }

    /// 内屏竖屏辩论大约 601。模型状态说明会折行，最后一行被输入坞切开。
    /// 普通 iPhone 竖屏大约 541，原来的 580 已经能收起这张卡。
    static let splitProviderSummaryHiddenMaximumHeight: CGFloat = 640

    static func hidesEmptyStateProviderSummary(availableHeight: CGFloat, compactChrome: Bool) -> Bool {
        guard availableHeight > 0 else { return false }
        if !compactChrome && availableHeight < splitProviderSummaryHiddenMaximumHeight {
            return true // pragma: allowlist secret
        }
        return availableHeight < providerSummaryHiddenMaximumHeight
    }

    /// 外屏横屏结构化滚动区大约 176。完整 Schema 编辑器会被模型条切掉下半截。
    /// 内屏横屏大约 309，编辑器和校验行还能整段留下。高度为 0 时先保持原来的编辑器高度。
    static let structuredEditorCompactMaximumHeight: CGFloat = 280

    static func usesCompactStructuredEditor(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < structuredEditorCompactMaximumHeight
    }

    /// 普通 iPhone 横屏结构化滚动区大约 126。紧凑编辑器仍会把「Schema 合法」整行压到输入坞下面。
    /// Duo 外屏横屏大约 176，紧凑编辑器和校验行还能一起留下。高度为 0 时先不走这一档。
    static let structuredEditorTightMaximumHeight: CGFloat = 150

    static func usesTightStructuredEditor(availableHeight: CGFloat) -> Bool {
        availableHeight > 0 && availableHeight < structuredEditorTightMaximumHeight
    }

    /// 竖屏滚动区大约 480 以上。默认 Schema 会折行，120 点编辑器把最后一行切成半截。
    /// 内屏横屏大约 309，完整 Schema 已经能放下，加高会把校验行推近输入坞。高度为 0 时先保持原来的高度。
    static let structuredEditorTallMinimumHeight: CGFloat = 420

    static func usesTallStructuredEditor(availableHeight: CGFloat) -> Bool {
        availableHeight >= structuredEditorTallMinimumHeight
    }

    /// 内屏竖屏对话列大约 280 点宽，Schema 折行更多。外屏和普通 iPhone 更宽，少加一截就够。
    /// 列宽还是 0 时按较宽的一档，避免首帧把校验行顶出输入坞。
    static let structuredEditorNarrowColumnMaximumWidth: CGFloat = 300

    static func usesNarrowStructuredEditorColumn(columnWidth: CGFloat) -> Bool {
        columnWidth > 0 && columnWidth < structuredEditorNarrowColumnMaximumWidth
    }
}

/// 对话列宽的离散档位：开关侧栏 / 工作台、旋转或折展时只在跨档位后才触发阅读锚点恢复，
/// 折展动画期间的逐帧亚像素宽度变化不会反复触发滚动。
enum ChatColumnWidthBucket: Int, Comparable, Sendable {
    /// 尚未测到宽度。
    case unmeasured
    /// < 420pt：外屏单列 / 分栏窄列。
    case narrow
    /// 420 ..< 600pt：内屏工作台半栏 / 侧栏展开后的对话列。
    case regular
    /// 600 ..< 900pt：内屏满宽 / 普通桌面窗口。
    case wide
    /// ≥ 900pt：宽屏画布。
    case extraWide

    init(width: CGFloat) {
        guard width.isFinite, width > 0 else {
            self = .unmeasured
            return
        }
        switch width {
        case ..<420: self = .narrow
        case ..<600: self = .regular
        case ..<900: self = .wide
        default: self = .extraWide
        }
    }

    static func < (lhs: ChatColumnWidthBucket, rhs: ChatColumnWidthBucket) -> Bool {
        lhs.rawValue < rhs.rawValue
    }

    /// 档位跃迁是否需要恢复阅读锚点：首次测量（从 unmeasured 出发）不恢复，其余跨档位都恢复。
    static func shouldRestoreReadingAnchor(from old: ChatColumnWidthBucket, to new: ChatColumnWidthBucket) -> Bool {
        old != new && old != .unmeasured && new != .unmeasured
    }

    /// 阅读锚点恢复的去抖时长（等折展 / 侧栏动画落定后再滚）。
    static let anchorRestoreDebounce: TimeInterval = 0.22
}

/// 长对话滚动位置指示与快速定位决策器（纯函数，双端共用、全单测覆盖）。
/// 根据当前可见轮次 ID 与总轮次计算阅读进度、是否已在底部、以及是否展示「回顶部 / 到底部 / 进度胶囊」。
enum ConversationScrollPositionTracker {
    struct Snapshot: Equatable, Sendable {
        /// 当前可见轮次（1-based；空会话为 0）。
        let currentTurnNumber: Int
        /// 总轮次数。
        let totalTurns: Int
        /// 阅读进度（0.0 ... 1.0）。
        let progressFraction: Double
        /// 当前是否已接近或停在最后一轮底部。
        let isNearBottom: Bool
        /// 是否显示轮次位置指示胶囊（长对话 ≥ 4 轮且未折叠顶栏）。
        let showsPositionPill: Bool
        /// 是否提供一键回顶部按钮（长对话 ≥ 4 轮且已滚动离开前 2 轮）。
        let showsJumpToTop: Bool
        /// 是否提供一键到底部按钮（未在底部且 ≥ 3 轮，或正流式生成中）。
        let showsJumpToBottom: Bool
        /// 紧凑胶囊文案（例如 `3/12`）。
        let compactLabel: String
        /// VoiceOver 朗读摘要（例如 `当前浏览第 3 轮，共 12 轮`）。
        let accessibilitySummary: String
    }

    static func evaluate(
        turnIDs: [UUID],
        scrolledTurnID: UUID?,
        hasLive: Bool,
        collapsesChrome: Bool
    ) -> Snapshot {
        let total = turnIDs.count
        guard !collapsesChrome else {
            return Snapshot(
                currentTurnNumber: total > 0 ? total : 0,
                totalTurns: total,
                progressFraction: total > 0 ? 1 : 0,
                isNearBottom: true,
                showsPositionPill: false,
                showsJumpToTop: false,
                showsJumpToBottom: false,
                compactLabel: total > 0 ? "\(total)/\(total)" : "",
                accessibilitySummary: ""
            )
        }
        guard total > 0 else {
            return Snapshot(
                currentTurnNumber: 0,
                totalTurns: 0,
                progressFraction: 0,
                isNearBottom: !hasLive,
                showsPositionPill: false,
                showsJumpToTop: false,
                showsJumpToBottom: hasLive,
                compactLabel: "",
                accessibilitySummary: hasLive ? "正在流式生成回答" : ""
            )
        }
        let resolvedIndex: Int
        if let scrolledTurnID, let found = turnIDs.firstIndex(of: scrolledTurnID) {
            resolvedIndex = found
        } else {
            resolvedIndex = total - 1
        }
        let currentNumber = resolvedIndex + 1
        let isNearBottom = (scrolledTurnID == nil) || (resolvedIndex >= total - 1)
        let progress = Double(currentNumber) / Double(total)
        let showsPositionPill = total >= 4
        let showsJumpToTop = total >= 4 && resolvedIndex >= 2
        let showsJumpToBottom = hasLive || (total >= 3 && !isNearBottom)
        let label = "\(currentNumber)/\(total)"
        let summary = "当前浏览第 \(currentNumber) 轮，共 \(total) 轮"
        return Snapshot(
            currentTurnNumber: currentNumber,
            totalTurns: total,
            progressFraction: progress,
            isNearBottom: isNearBottom,
            showsPositionPill: showsPositionPill,
            showsJumpToTop: showsJumpToTop,
            showsJumpToBottom: showsJumpToBottom,
            compactLabel: label,
            accessibilitySummary: summary
        )
    }
}
