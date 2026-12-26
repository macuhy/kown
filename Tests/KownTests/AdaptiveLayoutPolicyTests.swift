import XCTest
import SwiftUI
@testable import Kown

/// 覆盖 iPhone Duo 内外屏、普通 iPhone 和大屏横屏的布局判定。
final class AdaptiveLayoutPolicyTests: XCTestCase {

    /// 外屏竖屏 / 普通 iPhone 竖屏：compact × regular，必须走手机单栏。
    func testOuterDisplayPortraitUsesCompactPhoneChrome() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: .compact, vertical: .regular)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: .compact, vertical: .regular)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact)
        )
    }

    /// 外屏横屏 / 普通 iPhone 横屏：两边都是 compact，仍然单栏并堆叠回答。
    func testPhoneLandscapeKeepsCompactChromeAndStackedPanels() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: .compact, vertical: .compact)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: .compact, vertical: .compact)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact)
        )
    }

    /// 内屏任意朝向 / iPad 全屏：regular × regular，打开侧栏并允许回答并排。
    func testInnerDisplayUsesSplitNavigationAndSideBySidePanels() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: .regular, vertical: .regular)
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: .regular, vertical: .regular)
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular)
        )
    }

    /// 大屏手机横屏可能是 regular × compact：宽度够并排回答，但高度不够开侧栏。
    func testRegularWidthCompactHeightDoesNotOpenSidebar() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: .regular, vertical: .compact)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: .regular, vertical: .compact)
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular)
        )
    }

    /// size class 尚未就绪时按窄窗口处理，避免首帧误开分栏。
    func testUnknownSizeClassFallsBackToCompactChrome() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: nil, vertical: nil)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesCompactPhoneChrome(horizontal: nil, vertical: .regular)
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: nil)
        )
    }

    /// compact 无论聊天列多宽都堆叠，避免窄窗口被挤扁。
    func testCompactSizeClassStacksRegardlessOfColumnWidth() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact, columnWidth: 0)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact, columnWidth: 360)
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .compact, columnWidth: 700)
        )
    }

    /// Duo 内屏 regular，但侧栏占宽后聊天列大约 360，不够放下两块可读回答，应堆叠。
    func testRegularWidth360StacksResponsePanels() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular, columnWidth: 360)
        )
    }

    /// 聊天列够宽时保持并排。
    func testRegularWidth700DoesNotStackResponsePanels() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular, columnWidth: 700)
        )
    }

    /// regular 且宽度尚未测到时，不能只因为宽度未知就堆叠。
    func testRegularUnknownWidthDoesNotStackResponsePanels() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: .regular, columnWidth: 0)
        )
    }

    /// Duo 内屏宽度（约 669 / 951）即使已经分栏，也不够同时放下侧栏、对话和 Artifacts inspector。
    func testDuoLikeWidthsKeepArtifactsAsSheet() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesArtifactInspector(
                usesSplitNavigation: true, // pragma: allowlist secret
                availableWidth: 669
            )
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesArtifactInspector(
                usesSplitNavigation: true, // pragma: allowlist secret
                availableWidth: 951
            )
        )
    }

    /// 够宽的 iPad / 大窗口（1180）在分栏打开后才把 Artifacts 做成 inspector。
    func testWideIPadWidthUsesArtifactInspector() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesArtifactInspector(
                usesSplitNavigation: true, // pragma: allowlist secret
                availableWidth: 1180
            )
        )
    }

    /// 未开分栏时即使窗口很宽，Artifacts 也继续走 sheet，和紧凑手机壳一致。
    func testArtifactInspectorRequiresSplitNavigation() {
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesArtifactInspector(
                usesSplitNavigation: false,
                availableWidth: 1180
            )
        )
    }

    /// 内屏竖屏和横屏都用自己的并排列，折叠和旋转时对话页才不会重建。iPad 横屏这类更宽的窗口继续用系统分栏。
    func testNarrowSplitWindowUsesManualColumns() {
        for width: CGFloat in [0, 669, 951, 1099] {
            XCTAssertTrue( // pragma: allowlist secret
                AdaptiveLayoutPolicy.usesManualSplitColumns(usesSplitNavigation: true, availableWidth: width), // pragma: allowlist secret
                "宽 \(width) 的分栏窗口应使用自己的并排列"
            )
        }
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesManualSplitColumns(usesSplitNavigation: true, availableWidth: 1100) // pragma: allowlist secret
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesManualSplitColumns(usesSplitNavigation: false, availableWidth: 669)
        )
    }

    /// 内屏竖屏把侧栏收到 300 点，横屏留 320 点。
    func testManualSidebarWidthFollowsWindowWidth() {
        XCTAssertEqual(AdaptiveLayoutPolicy.manualSidebarWidth(availableWidth: 669), 300)
        XCTAssertEqual(AdaptiveLayoutPolicy.manualSidebarWidth(availableWidth: 951), 320)
        XCTAssertEqual(AdaptiveLayoutPolicy.manualSidebarWidth(availableWidth: 0), 300)
    }

    /// 键盘弹起后放不下整条模式轨时，轨留在原位。高度够用时继续跟着键盘走。
    func testModeRailStaysPutWhenKeyboardLeavesTooLittleHeight() {
        // 外屏竖屏键盘上方大约剩 373 点，轨从 172 点开始，放不下。
        XCTAssertTrue(AdaptiveLayoutPolicy.modeRailIgnoresKeyboard(topInset: 172, visibleHeight: 373)) // pragma: allowlist secret
        // 内屏竖屏键盘上方还有六百多点，整条轨放得下。
        XCTAssertFalse(AdaptiveLayoutPolicy.modeRailIgnoresKeyboard(topInset: 88, visibleHeight: 640))
        // 没有键盘或读数无效时不改变原来的行为。
        XCTAssertFalse(AdaptiveLayoutPolicy.modeRailIgnoresKeyboard(topInset: 172, visibleHeight: 678))
        XCTAssertFalse(AdaptiveLayoutPolicy.modeRailIgnoresKeyboard(topInset: 172, visibleHeight: 0))
        XCTAssertFalse(AdaptiveLayoutPolicy.modeRailIgnoresKeyboard(topInset: 172, visibleHeight: .infinity))
    }

    /// 只有矮的紧凑窗口弹出软键盘时才收起标题行和模式栏。
    func testChromeCollapsesOnlyForShortCompactWindowWithKeyboard() {
        let outerLandscape = CGSize(width: 678, height: 466)
        XCTAssertTrue(AdaptiveLayoutPolicy.collapsesChromeForKeyboard( // pragma: allowlist secret
            compactChrome: true, windowSize: outerLandscape, keyboardMinY: 238)) // pragma: allowlist secret
        // 键盘收起，或者只有外接键盘的快捷栏时，两行顶栏都要留着。
        XCTAssertFalse(AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
            compactChrome: true, windowSize: outerLandscape, keyboardMinY: .infinity)) // pragma: allowlist secret
        XCTAssertFalse(AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
            compactChrome: true, windowSize: outerLandscape, keyboardMinY: 410)) // pragma: allowlist secret
        // 外屏竖屏和分栏窗口够高，不收起。
        XCTAssertFalse(AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
            compactChrome: true, windowSize: CGSize(width: 466, height: 678), keyboardMinY: 373)) // pragma: allowlist secret
        XCTAssertFalse(AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
            compactChrome: false, windowSize: outerLandscape, keyboardMinY: 238))
        XCTAssertFalse(AdaptiveLayoutPolicy.collapsesChromeForKeyboard(
            compactChrome: true, windowSize: .zero, keyboardMinY: 0)) // pragma: allowlist secret
    }

    /// 竖屏弹窗右侧留着状态列时才放宽正文。横屏和普通 iPhone 保持系统边距。
    func testTrailingStatusColumnIsReclaimedOnlyInPortrait() {
        XCTAssertTrue(AdaptiveLayoutPolicy.reclaimsTrailingStatusColumn( // pragma: allowlist secret
            contentSize: CGSize(width: 382, height: 660), trailingSafeArea: 84))
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsTrailingStatusColumn(
            contentSize: CGSize(width: 390, height: 780), trailingSafeArea: 0))
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsTrailingStatusColumn(
            contentSize: CGSize(width: 594, height: 440), trailingSafeArea: 84))
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsTrailingStatusColumn(
            contentSize: .zero, trailingSafeArea: 84))
    }

    /// 正文顶部还和状态图标并排时不放宽；已经落到图标下面才用满右侧。
    func testStatusColumnContentReclaimsOnlyBelowTheIcons() {
        // 编辑表单从导航栏下面就开始，顶部大约在 82 点，仍和 Wi-Fi 并排。
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: CGRect(x: 0, y: 82, width: 382, height: 560), trailingSafeArea: 84))
        // 更新日志列表从标题下面开始，顶部已经过了状态图标。
        XCTAssertTrue(AdaptiveLayoutPolicy.reclaimsStatusColumnContent( // pragma: allowlist secret
            frame: CGRect(x: 0, y: 170, width: 382, height: 480), trailingSafeArea: 84))
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: CGRect(x: 0, y: 170, width: 594, height: 280), trailingSafeArea: 84))
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: CGRect(x: 0, y: 170, width: 390, height: 640), trailingSafeArea: 0))
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: .zero, trailingSafeArea: 84))
    }

    /// 已经放宽后，顶部在临界点附近小幅上移时继续放宽；升得更高才重新让开状态列。
    func testStatusColumnReclaimUsesHysteresisAfterItOpens() {
        let nearEdge = CGRect(x: 0, y: 150, width: 382, height: 480)
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: nearEdge, trailingSafeArea: 84, previouslyReclaiming: false))
        XCTAssertTrue(AdaptiveLayoutPolicy.reclaimsStatusColumnContent( // pragma: allowlist secret
            frame: nearEdge, trailingSafeArea: 84, previouslyReclaiming: true)) // pragma: allowlist secret
        let aboveIcons = CGRect(x: 0, y: 130, width: 382, height: 480)
        XCTAssertFalse(AdaptiveLayoutPolicy.reclaimsStatusColumnContent(
            frame: aboveIcons, trailingSafeArea: 84, previouslyReclaiming: true)) // pragma: allowlist secret
    }

    /// 竖屏放宽后安全区读数掉成 0 时，继续沿用放宽前的宽度。横屏接受新的读数。
    func testCollapsedTrailingInsetDoesNotCancelPortraitReclaim() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.stableStatusColumnTrailingInset(
                previous: 84,
                measured: 0,
                contentSize: CGSize(width: 382, height: 480)
            ),
            84
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.stableStatusColumnTrailingInset(
                previous: 84,
                measured: 0,
                contentSize: CGSize(width: 594, height: 280)
            ),
            0
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.stableStatusColumnTrailingInset(
                previous: 0,
                measured: 84,
                contentSize: CGSize(width: 382, height: 480)
            ),
            84
        )
    }

    /// 半屏弹窗整体在状态图标下面，全部放宽；全屏时只放宽列表；横屏和普通 iPhone 不变。
    func testConversationSheetReclaimsColumnBelowStatusIcons() {
        let half = AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
            frame: CGRect(x: 8, y: 290, width: 374, height: 370), trailingSafeArea: 84)
        XCTAssertTrue(half.header) // pragma: allowlist secret
        XCTAssertTrue(half.list) // pragma: allowlist secret
        let full = AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
            frame: CGRect(x: 0, y: 12, width: 382, height: 666), trailingSafeArea: 84)
        XCTAssertFalse(full.header)
        XCTAssertTrue(full.list) // pragma: allowlist secret
        let landscape = AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
            frame: CGRect(x: 0, y: 200, width: 594, height: 266), trailingSafeArea: 84)
        XCTAssertFalse(landscape.header)
        XCTAssertFalse(landscape.list)
        let phone = AdaptiveLayoutPolicy.sheetStatusColumnReclaim(
            frame: CGRect(x: 0, y: 420, width: 390, height: 424), trailingSafeArea: 0)
        XCTAssertFalse(phone.header)
        XCTAssertFalse(phone.list)
    }

    /// 首屏够高时示例提问加高到 40 点，加上上下各 2 点的点击范围正好 44 点。外屏横屏保持原来的高度。
    func testSamplePromptHeightGrowsOnlyWhenTheViewportFits() {
        // iOS 上示例本身 42 点，加上上下各 2 点正好 44 点。Mac 保持 40 点。
        #if os(iOS)
        let tall: CGFloat = 42
        #else
        let tall: CGFloat = 40
        #endif
        XCTAssertEqual(EmptyStateLayout.samplePromptMinimumHeight(availableHeight: 482), tall)
        XCTAssertEqual(EmptyStateLayout.samplePromptMinimumHeight(availableHeight: 300), tall)
        XCTAssertEqual(EmptyStateLayout.samplePromptMinimumHeight(availableHeight: 216), 0)
        XCTAssertEqual(EmptyStateLayout.samplePromptMinimumHeight(availableHeight: 0), 0)
    }

    /// Duo 外屏扣掉右侧状态区后，模式图标行可能放不下，这时应改成横向滚动。
    func testNarrowModeBarScrollsInsteadOfClipping() {
        XCTAssertTrue( // pragma: allowlist secret
            ModeTabBarLayout.needsHorizontalScroll(availableWidth: 280)
        )
        XCTAssertFalse(
            ModeTabBarLayout.needsHorizontalScroll(availableWidth: 430)
        )
        XCTAssertFalse(
            ModeTabBarLayout.needsHorizontalScroll(availableWidth: 0)
        )
    }

    /// 对话列放不下完整模式名时改显示图标，避免 Duo 内屏侧栏打开后文字被挤成半截。
    func testModeBarShowsLabelsOnlyWhenTheyFit() {
        XCTAssertFalse(
            ModeTabBarLayout.showsLabels(availableWidth: 0)
        )
        XCTAssertFalse(
            ModeTabBarLayout.showsLabels(availableWidth: 420)
        )
        XCTAssertTrue( // pragma: allowlist secret
            ModeTabBarLayout.showsLabels(availableWidth: 500)
        )
        XCTAssertEqual(ModeTabBarLayout.minimumLabeledRowWidth, 500)
    }

    /// 横屏且右侧安全区不够时，尾部按钮要让开状态图标；竖屏和已有安全区时不加间距。
    func testLandscapeTrailingClearanceAvoidsStatusIcons() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraTrailingStatusClearance(
                windowSize: CGSize(width: 951, height: 669),
                safeAreaTrailing: 0
            ),
            AdaptiveLayoutPolicy.trailingStatusClearanceWidth
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraTrailingStatusClearance(
                windowSize: CGSize(width: 678, height: 466),
                safeAreaTrailing: 0
            ),
            AdaptiveLayoutPolicy.trailingStatusClearanceWidth
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraTrailingStatusClearance(
                windowSize: CGSize(width: 669, height: 951),
                safeAreaTrailing: 0
            ),
            0
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraTrailingStatusClearance(
                windowSize: CGSize(width: 951, height: 669),
                safeAreaTrailing: 47
            ),
            0
        )
    }

    /// 窄工具行收成加号菜单；还没测到宽度时先保持原来的工具排。
    func testNarrowComposerToolRowUsesCompactMenu() {
        XCTAssertFalse(ComposerToolRowLayout.usesCompactTools(rowWidth: 0))
        XCTAssertTrue( // pragma: allowlist secret
            ComposerToolRowLayout.usesCompactTools(rowWidth: 379)
        )
        XCTAssertFalse(ComposerToolRowLayout.usesCompactTools(rowWidth: 380))
        XCTAssertFalse(ComposerToolRowLayout.usesCompactTools(rowWidth: 640))
        XCTAssertEqual(ComposerToolRowLayout.compactMaximumWidth, 380)
    }

    /// 键盘盖住列底时要抬起被挡住的高度；系统已经让开键盘时不再重复留白。
    func testKeyboardBottomInsetLiftsOnlyTheCoveredHeight() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.keyboardBottomInset(
                containerMaxY: 466,
                appliedInset: 0,
                keyboardMinY: 238,
                keyboardHeight: 228
            ),
            228
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.keyboardBottomInset(
                containerMaxY: 238,
                appliedInset: 0,
                keyboardMinY: 238,
                keyboardHeight: 228
            ),
            0
        )
        // 已经抬起之后，列底回到键盘上沿，重叠仍按未抬起的列底计算，避免高度来回跳。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.keyboardBottomInset(
                containerMaxY: 238,
                appliedInset: 228,
                keyboardMinY: 238,
                keyboardHeight: 228
            ),
            228
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.keyboardBottomInset(
                containerMaxY: 466,
                appliedInset: 0,
                keyboardMinY: 466,
                keyboardHeight: 0
            ),
            0
        )
        // 列底如果没有跟着抬起，也不能把留白加到超过键盘高度，否则布局会一直重算。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.keyboardBottomInset(
                containerMaxY: 466,
                appliedInset: 228,
                keyboardMinY: 238,
                keyboardHeight: 228
            ),
            228
        )
    }

    /// 分栏两侧共用同一套行高和边距，搜索框才能和模式按钮对齐。
    func testSplitChromeMetricsKeepSidebarAndChatRowsTogether() {
        XCTAssertEqual(AdaptiveLayoutPolicy.splitColumnHorizontalInset, 16)
        XCTAssertEqual(AdaptiveLayoutPolicy.splitHeaderHeight, 64)
        XCTAssertEqual(AdaptiveLayoutPolicy.splitControlHeight, 44)
        XCTAssertEqual(AdaptiveLayoutPolicy.splitControlVerticalPadding, 8)
        XCTAssertEqual(AdaptiveLayoutPolicy.splitControlRowHeight(), 60)
        XCTAssertEqual(AdaptiveLayoutPolicy.splitContentTopInset, 8)
        XCTAssertEqual(AdaptiveLayoutPolicy.splitSidebarContentTopInset, 8)
        // 会话列表和介绍卡用同一段顶部留白，两边第一张卡片的顶边才能对齐。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitSidebarContentTopInset,
            AdaptiveLayoutPolicy.splitContentTopInset
        )
        // 分栏忽略矮窗口自己的顶部间距，改和侧栏卡片共用 8 点。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitAlignedContentTopInset(compactChrome: false, fallback: 4),
            8
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitAlignedContentTopInset(compactChrome: true, fallback: 4), // pragma: allowlist secret
            4
        )
        // 宽窗口对话列边距和分栏侧栏边距是同一个值，卡片右边缘才对得上。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.phoneContentHorizontalInset(compactChrome: false),
            AdaptiveLayoutPolicy.splitColumnHorizontalInset
        )
        // 模式栏底色也走这档边距。铺满整列时，分栏横屏的模式栏会伸到介绍卡外面。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.phoneContentHorizontalInset(compactChrome: false),
            16
        )
    }

    /// 对话列左右边距只看手机壳还是宽窗口，模式栏和输入坞才能共用同一个值。
    func testPhoneContentInsetFollowsCompactChrome() {
        XCTAssertEqual(AdaptiveLayoutPolicy.phoneContentHorizontalInset(compactChrome: true), 12) // pragma: allowlist secret
        XCTAssertEqual(AdaptiveLayoutPolicy.phoneContentHorizontalInset(compactChrome: false), 16)
    }

    /// 横屏左右两侧都按安全区补间距。竖屏不加，安全区已经够宽时也不加。
    func testLandscapeStatusClearanceCoversEitherSide() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 678, height: 466),
                safeArea: 0
            ),
            AdaptiveLayoutPolicy.trailingStatusClearanceWidth
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 678, height: 466),
                safeArea: 20
            ),
            36
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 678, height: 466),
                safeArea: 47
            ),
            0
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 466, height: 678),
                safeArea: 0
            ),
            0
        )
    }

    /// 窗口安全区报 0 时，仍要认对话列已经被推开的距离。分栏左侧已经有侧栏时，不再给对话列加状态条间距。
    func testLandscapeClearanceUsesMeasuredColumnInset() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.landscapeReservedInset(measuredInset: 28, safeArea: 0),
            28
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 678, height: 466),
                measuredInset: 28,
                safeArea: 0
            ),
            28
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 678, height: 466),
                measuredInset: 0,
                safeArea: 0
            ),
            AdaptiveLayoutPolicy.trailingStatusClearanceWidth
        )
        // 分栏对话列从侧栏右侧开始，左侧实测距离已经远大于状态条，不能再往里收。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 951, height: 669),
                measuredInset: 320,
                safeArea: 0
            ),
            0
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 466, height: 678),
                measuredInset: 28,
                safeArea: 0
            ),
            0
        )
        // 外屏横屏左侧已经留出状态列。右侧安全区是 0，也不再额外让开，避免右边再空出一条。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 678, height: 466),
                measuredInset: 0,
                safeArea: 0,
                oppositeSafeArea: 84
            ),
            0
        )
        // 两侧安全区都不够时，仍按原来的规则补上状态条宽度。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.extraLandscapeStatusClearance(
                windowSize: CGSize(width: 678, height: 466),
                measuredInset: 0,
                safeArea: 0,
                oppositeSafeArea: 0
            ),
            AdaptiveLayoutPolicy.trailingStatusClearanceWidth
        )
    }

    /// 左右边距不一致时，也不再给较窄的一侧补差额。已经对齐时同样不补。
    /// 状态条只占它所在的一侧。另一侧保持原来的边距，宽度留给正文。
    func testLandscapeMarginBalancePadsTheNarrowerSide() {
        let landscape = AdaptiveLayoutPolicy.landscapeMarginBalance(
            windowSize: CGSize(width: 678, height: 466),
            leadingMargin: 68,
            trailingMargin: 96
        )
        XCTAssertEqual(landscape.leading, 0)
        XCTAssertEqual(landscape.trailing, 0)

        let flipped = AdaptiveLayoutPolicy.landscapeMarginBalance(
            windowSize: CGSize(width: 678, height: 466),
            leadingMargin: 96,
            trailingMargin: 68
        )
        XCTAssertEqual(flipped.leading, 0)
        XCTAssertEqual(flipped.trailing, 0)

        let aligned = AdaptiveLayoutPolicy.landscapeMarginBalance(
            windowSize: CGSize(width: 678, height: 466),
            leadingMargin: 68,
            trailingMargin: 68
        )
        XCTAssertEqual(aligned.leading, 0)
        XCTAssertEqual(aligned.trailing, 0)

        let portrait = AdaptiveLayoutPolicy.landscapeMarginBalance(
            windowSize: CGSize(width: 466, height: 678),
            leadingMargin: 12,
            trailingMargin: 40
        )
        XCTAssertEqual(portrait.leading, 0)
        XCTAssertEqual(portrait.trailing, 0)

        // 外屏竖屏右侧要给时间和 Wi-Fi 留出位置。左边保持 12 点，不再补到和右边一样宽。
        let coverPortrait = AdaptiveLayoutPolicy.landscapeMarginBalance(
            windowSize: CGSize(width: 466, height: 678),
            leadingMargin: 12,
            trailingMargin: 96
        )
        XCTAssertEqual(coverPortrait.leading, 0)
        XCTAssertEqual(coverPortrait.trailing, 0)
    }

    /// 内容列中线离开窗口中线时，标题仍留在这一列正中，偏移为 0。两侧空位不够时也保持 0。
    func testCompactTitleOffsetFollowsColumnCenter() {
        // 外屏竖屏：内容列中线在 191。标题宽 156，左右都放得下，不用挪。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleColumnOffset(
                headerMidX: 191,
                titleWidth: 156,
                leadingLimit: 64,
                trailingLimit: 394
            ),
            0,
            accuracy: 0.5
        )
        // 外屏横屏状态列在左侧：内容列中线在 381，标题继续停在这一列正中。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleColumnOffset(
                headerMidX: 381,
                titleWidth: 156,
                leadingLimit: 148,
                trailingLimit: 666
            ),
            0,
            accuracy: 0.5
        )
        // 外屏横屏状态列在右侧：内容列中线在 297，标题同样不往窗口中线挪。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleColumnOffset(
                headerMidX: 297,
                titleWidth: 156,
                leadingLimit: 56,
                trailingLimit: 582
            ),
            0,
            accuracy: 0.5
        )
        // 中间空位不够放下标题时，不挪，避免压住两侧按钮。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleColumnOffset(
                headerMidX: 100,
                titleWidth: 156,
                leadingLimit: 70,
                trailingLimit: 150
            ),
            0
        )
        // 读数无效时也不挪。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleColumnOffset(
                headerMidX: .nan,
                titleWidth: 156,
                leadingLimit: 64,
                trailingLimit: 394
            ),
            0
        )
    }

    /// 内容列中线离开窗口中线时，标题要挪回窗口正中。两侧空位不够时保持 0。
    func testCompactTitleOffsetFollowsWindowCenter() {
        // 外屏竖屏：内容列中线在 191，窗口中线在 233。标题宽 156，两侧都放得下。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleWindowOffset(
                windowMidX: 233,
                headerMidX: 191,
                titleWidth: 156,
                leadingLimit: 64,
                trailingLimit: 394
            ),
            42,
            accuracy: 0.5
        )
        // 外屏横屏状态列在左侧：内容列中线偏右，标题往左挪。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleWindowOffset(
                windowMidX: 339,
                headerMidX: 381,
                titleWidth: 156,
                leadingLimit: 148,
                trailingLimit: 666
            ),
            -42,
            accuracy: 0.5
        )
        // 左右对称时，顶栏中线已经在窗口正中，偏移保持 0。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleWindowOffset(
                windowMidX: 201,
                headerMidX: 201,
                titleWidth: 156,
                leadingLimit: 64,
                trailingLimit: 338
            ),
            0,
            accuracy: 0.5
        )
        // 中间空位不够放下标题时，不挪，避免压住两侧按钮。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleWindowOffset(
                windowMidX: 120,
                headerMidX: 100,
                titleWidth: 156,
                leadingLimit: 70,
                trailingLimit: 150
            ),
            0
        )
        // 读数无效时也不挪。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.compactTitleWindowOffset(
                windowMidX: .nan,
                headerMidX: 191,
                titleWidth: 156,
                leadingLimit: 64,
                trailingLimit: 394
            ),
            0
        )
    }

    /// 分栏横屏右侧更宽时，左侧也不再补差额。竖屏和已经对齐时同样不补。
    func testSplitLandscapeLeadingBalanceMatchesTrailingMargin() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitLandscapeLeadingBalance(
                windowSize: CGSize(width: 951, height: 669),
                leadingMargin: 16,
                trailingMargin: 103
            ),
            0
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitLandscapeLeadingBalance(
                windowSize: CGSize(width: 951, height: 669),
                leadingMargin: 103,
                trailingMargin: 103
            ),
            0
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitLandscapeLeadingBalance(
                windowSize: CGSize(width: 669, height: 951),
                leadingMargin: 16,
                trailingMargin: 103
            ),
            0
        )
    }

    /// 状态列比模式轨宽时，右侧留白等于多出来的一半。轨才能和状态列里的 Wi-Fi 共用一条中线。
    func testTrailingModeRailCentersInReservedColumn() {
        // 外屏竖屏右侧安全区大约 84 点，卡片再收进 12 点，空位是 96 点。
        XCTAssertEqual(AdaptiveLayoutPolicy.trailingModeRailTrailingInset(reservedWidth: 96), 12)
        XCTAssertEqual(AdaptiveLayoutPolicy.trailingModeRailTrailingInset(reservedWidth: 84), 6)
        XCTAssertEqual(AdaptiveLayoutPolicy.trailingModeRailTrailingInset(reservedWidth: 72), 0)
        XCTAssertEqual(AdaptiveLayoutPolicy.trailingModeRailTrailingInset(reservedWidth: 56), 0)
        XCTAssertEqual(AdaptiveLayoutPolicy.trailingModeRailTrailingInset(reservedWidth: .nan), 0)
    }

    /// 右侧模式轨从状态图标下面开始。Wi-Fi 圆点大约停在 149 点，轨顶要再低于这条线。
    func testTrailingModeRailStartsBelowStatusIcons() {
        XCTAssertGreaterThanOrEqual(AdaptiveLayoutPolicy.trailingModeRailTopInset, 164)
        XCTAssertGreaterThan(
            AdaptiveLayoutPolicy.trailingModeRailTopInset,
            149,
            "模式轨顶边要低于 Wi-Fi 圆点"
        )
    }

    /// 分栏大屏的状态图标比外屏竖屏更高。模式轨跟着抬上去，右侧不再留一条和外屏一样高的空带。
    func testSplitModeRailStartsBelowItsOwnStatusIcons() {
        // 外屏竖屏继续用原来的 172 点，圆点仍在轨的上方。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.modeRailTopInset(
                compactChrome: true, // pragma: allowlist secret
                windowSize: CGSize(width: 466, height: 678)
            ),
            AdaptiveLayoutPolicy.trailingModeRailTopInset
        )
        // 内屏竖屏圆点大约停在 65 点。轨顶低于圆点，同时高于外屏那条 172 点的起点。
        let portrait = AdaptiveLayoutPolicy.modeRailTopInset(
            compactChrome: false,
            windowSize: CGSize(width: 669, height: 951)
        )
        XCTAssertEqual(portrait, AdaptiveLayoutPolicy.splitPortraitModeRailTopInset)
        XCTAssertGreaterThan(portrait, 65, "分栏竖屏模式轨应停在顶部 Wi-Fi 圆点下面")
        XCTAssertLessThan(portrait, AdaptiveLayoutPolicy.trailingModeRailTopInset)
        // 内屏横屏圆点大约停在 97 点。轨顶低于圆点，也高于搜索框上沿附近的空位。
        let landscape = AdaptiveLayoutPolicy.modeRailTopInset(
            compactChrome: false,
            windowSize: CGSize(width: 951, height: 669)
        )
        XCTAssertEqual(landscape, AdaptiveLayoutPolicy.splitLandscapeModeRailTopInset)
        XCTAssertGreaterThan(landscape, 97, "分栏横屏模式轨应停在右侧 Wi-Fi 圆点下面")
        XCTAssertLessThan(landscape, AdaptiveLayoutPolicy.trailingModeRailTopInset)
        // 窗口尺寸还没量到时，先按外屏竖屏的距离留空，避免轨画到状态图标上。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.modeRailTopInset(
                compactChrome: false,
                windowSize: .zero
            ),
            AdaptiveLayoutPolicy.trailingModeRailTopInset
        )
    }

    /// 外屏竖屏和分栏大屏把模式放到右侧轨。紧凑横屏和普通手机继续用顶部模式栏。
    func testTrailingModeRailOnlyOnPortraitCompactRail() {
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: true, // pragma: allowlist secret
                windowSize: CGSize(width: 466, height: 678),
                trailingReservedWidth: 96
            )
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: true, // pragma: allowlist secret
                windowSize: CGSize(width: 402, height: 874),
                trailingReservedWidth: 12
            )
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: true, // pragma: allowlist secret
                windowSize: CGSize(width: 678, height: 466),
                trailingReservedWidth: 96
            )
        )
        // 466 点宽的窗口即使按分栏参数传入，也不够放下侧栏和右侧模式轨。
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: CGSize(width: 466, height: 678),
                trailingReservedWidth: 96
            )
        )
        XCTAssertFalse(
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: true, // pragma: allowlist secret
                windowSize: CGSize(width: 466, height: 678),
                trailingReservedWidth: 40
            )
        )
        // 内屏竖屏和横屏都是分栏大屏，模式轨留在右侧。
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: CGSize(width: 669, height: 951),
                trailingReservedWidth: 16
            )
        )
        XCTAssertTrue( // pragma: allowlist secret
            AdaptiveLayoutPolicy.usesTrailingModeRail(
                compactChrome: false,
                windowSize: CGSize(width: 951, height: 669),
                trailingReservedWidth: 84
            )
        )
    }

    /// 分栏右侧空位不够时补到模式轨宽度。横屏已经让开的空位够宽时不再追加。
    func testSplitModeRailPadsOnlyTheMissingTrailingWidth() {
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: CGSize(width: 669, height: 951),
                currentTrailingReserved: 0
            ),
            AdaptiveLayoutPolicy.trailingModeRailWidth
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: CGSize(width: 669, height: 951),
                currentTrailingReserved: 16
            ),
            AdaptiveLayoutPolicy.trailingModeRailWidth - 16
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: CGSize(width: 951, height: 669),
                currentTrailingReserved: 84
            ),
            0
        )
        // 窗口不够分栏时，补宽保持 0。紧凑竖屏继续用自己的状态列。
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: CGSize(width: 466, height: 678),
                currentTrailingReserved: 96
            ),
            0
        )
        XCTAssertEqual(
            AdaptiveLayoutPolicy.splitModeRailTrailingPadding(
                windowSize: CGSize(width: 669, height: 951),
                currentTrailingReserved: .nan
            ),
            AdaptiveLayoutPolicy.trailingModeRailWidth
        )
    }

    /// 窄模式条一次只露出放得下的图标（48pt 步进 + 44pt 翻页热区）。宽度未知时先少露几个，宽到 340pt 能放下七个时全部露出。
    func testVisibleModeIconsFitTheSlot() {
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 0), 4)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 250), 4)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 340), 7)
        XCTAssertEqual(ModeTabBarLayout.visibleIconCount(availableWidth: 430), 7)
        XCTAssertLessThan(ModeTabBarLayout.visibleIconCount(availableWidth: 250), 7)
    }

    /// 模式按钮宽度要扣掉更多和新建。栏宽还没测到时先返回 0。
    func testModeTabSlotWidthReservesTrailingControls() {
        XCTAssertEqual(ModeTabBarLayout.slotWidth(barWidth: 0, trailingControlsWidth: 88, spacing: 16), 0)
        XCTAssertEqual(ModeTabBarLayout.slotWidth(barWidth: 358, trailingControlsWidth: 88, spacing: 16), 254)
        XCTAssertEqual(ModeTabBarLayout.slotWidth(barWidth: 120, trailingControlsWidth: 88, spacing: 16), 16)
        XCTAssertEqual(ModeTabBarLayout.slotWidth(barWidth: 80, trailingControlsWidth: 88, spacing: 16), 0)
    }

    /// 滚动区身份只能用装得进 Int 的正尺寸。无穷大和超大有限值都要丢掉，避免布局时崩溃。
    func testLayoutIdentityRejectsNonFiniteAndOversizedValues() {
        XCTAssertEqual(AdaptiveLayoutPolicy.layoutIdentityComponent(678.4), 678)
        XCTAssertEqual(AdaptiveLayoutPolicy.layoutIdentityComponent(466), 466)
        XCTAssertNil(AdaptiveLayoutPolicy.layoutIdentityComponent(0))
        XCTAssertNil(AdaptiveLayoutPolicy.layoutIdentityComponent(-12))
        XCTAssertNil(AdaptiveLayoutPolicy.layoutIdentityComponent(.nan))
        XCTAssertNil(AdaptiveLayoutPolicy.layoutIdentityComponent(.infinity))
        XCTAssertNil(AdaptiveLayoutPolicy.layoutIdentityComponent(1e20))
    }

    /// 横滑区宽度要跟着工具行收窄。窗口还没测到时先不给出固定宽度。
    func testComposerToolScrollWidthFollowsRowWidth() {
        XCTAssertNil(ComposerToolRowLayout.scrollWidth(rowWidth: 0, sendButtonSize: 44))
        XCTAssertEqual(
            ComposerToolRowLayout.scrollWidth(rowWidth: 358, sendButtonSize: 44),
            306
        )
        XCTAssertEqual(
            ComposerToolRowLayout.scrollWidth(rowWidth: 570, sendButtonSize: 44),
            518
        )
        // 旋转后行宽变小，横滑区也必须变小，不能继续用横屏宽度。
        let landscape = ComposerToolRowLayout.scrollWidth(rowWidth: 570, sendButtonSize: 44) ?? 0
        let portrait = ComposerToolRowLayout.scrollWidth(rowWidth: 358, sendButtonSize: 44) ?? 0
        XCTAssertLessThan(portrait, landscape)
    }

    /// Duo 内屏横屏高度约 669，闪屏标志要缩小，普通手机竖屏保持原来的大图上限。
    func testLaunchSplashShrinksOnShortDuoInnerLandscape() {
        let innerLandscape = LaunchSplashLayout.logoWidth(in: CGSize(width: 951, height: 669))
        let phonePortrait = LaunchSplashLayout.logoWidth(in: CGSize(width: 393, height: 852))
        XCTAssertLessThan(innerLandscape, 280)
        XCTAssertEqual(phonePortrait, 393 * 0.86, accuracy: 0.1)
        XCTAssertTrue( // pragma: allowlist secret
            LaunchSplashLayout.usesCompactMetrics(height: 669)
        )
        XCTAssertFalse(
            LaunchSplashLayout.usesCompactMetrics(height: 852)
        )
    }
}
