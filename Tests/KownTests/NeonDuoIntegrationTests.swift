import CoreGraphics
import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// Neon 5 路跨路总集成回归测试：
/// 覆盖 Track 01（主壳层 / 物理折痕 / 笔记本上下分屏）、Track 02（5 大模式与双拇指输入坞）、
/// Track 03（Duo Studio `.tool` 标签页 / 焦点感知键盘避让 / 紧凑悬浮播客条）、
/// Track 04（社媒工坊折痕轴向引擎）与 Track 05（深链弹窗清场 / 工作台直达 / 滚底定位）的跨路胶水契约。
@MainActor
final class NeonDuoIntegrationTests: XCTestCase {

    // MARK: - Helpers

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KownTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private func makeSampleTool(title: String = "房贷月供计算器") -> StoredGenerativeTool {
        StoredGenerativeTool(
            sourceTurnID: nil,
            spec: GenerativeToolSpec(
                title: title,
                summary: "双栏互动计算器",
                html: "<html><body><h1>\(title)</h1></body></html>",
                callbacks: []
            )
        )
    }

    // MARK: - 1. Track 05 ↔ Track 01：深链清场、工作台直达与滚底定位

    func testDeepLinkWorkspaceTriggersDismissAndOpenWorkspaceHubRequests() throws {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        vm.showCommandPalette = true
        vm.showGenerativeToolPanel = true
        vm.showArtifactPanel = true

        let beforeDismiss = vm.dismissAllOverlaysRequest
        let beforeWorkspace = vm.openWorkspaceHubRequest

        let url = try XCTUnwrap(URL(string: "kown://workspace"))
        vm.handleDeepLink(url)

        XCTAssertEqual(vm.dismissAllOverlaysRequest, beforeDismiss + 1)
        XCTAssertEqual(vm.openWorkspaceHubRequest, beforeWorkspace + 1)

        // 外屏非分屏态执行深链清场时，命令面板、生成式工具与 Artifact 全屏 sheet 必须全部关闭。
        DuoRootIntegrationPolicy.clearViewModelOverlays(
            viewModel: vm,
            coordinator: coordinator,
            splitLayout: .none
        )
        XCTAssertFalse(vm.showCommandPalette)
        XCTAssertFalse(vm.showGenerativeToolPanel)
        XCTAssertFalse(vm.showArtifactPanel)
        XCTAssertFalse(coordinator.hasFocusedInputInWorkbench)
    }

    func testDeepLinkOpenTriggersDismissAndScrollToBottomRequest() throws {
        let vm = AppViewModel()
        vm.newConversation(mode: .direct)
        let convID = try XCTUnwrap(vm.selectedConversationID)
        addTeardownBlock {
            Task { @MainActor in
                vm.deleteConversation(convID)
            }
        }

        let beforeDismiss = vm.dismissAllOverlaysRequest
        let beforeScroll = vm.pendingScrollToBottomRequest

        let url = try XCTUnwrap(URL(string: "kown://open?id=\(convID.uuidString)"))
        vm.handleDeepLink(url)

        XCTAssertEqual(vm.selectedConversationID, convID)
        XCTAssertEqual(vm.dismissAllOverlaysRequest, beforeDismiss + 1)
        XCTAssertEqual(vm.pendingScrollToBottomRequest, beforeScroll + 1)
    }

    func testClearViewModelOverlaysPreservesSplitWorkbenchOnInnerScreen() {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        coordinator.openCanvas(on: vm)
        vm.showCommandPalette = true
        vm.showGenerativeToolPanel = true

        // 7.6" 内屏左右分屏与笔记本上下分屏：清场关闭遮挡弹窗，但不销毁并排工作台。
        XCTAssertFalse(DuoRootIntegrationPolicy.shouldDismissArtifactPanelOnOverlayClear(splitLayout: .sideBySide))
        XCTAssertFalse(DuoRootIntegrationPolicy.shouldDismissArtifactPanelOnOverlayClear(splitLayout: .clamshellTopBottom))
        XCTAssertTrue(DuoRootIntegrationPolicy.shouldDismissArtifactPanelOnOverlayClear(splitLayout: .none))

        DuoRootIntegrationPolicy.clearViewModelOverlays(
            viewModel: vm,
            coordinator: coordinator,
            splitLayout: .sideBySide
        )
        XCTAssertFalse(vm.showCommandPalette)
        XCTAssertFalse(vm.showGenerativeToolPanel)
        XCTAssertTrue(vm.showArtifactPanel, "7.6 英寸内屏双栏工作台不应被深链弹窗清场误关闭")

        // 折叠回 5.4" 外屏（.none）后清场则同步关闭全屏 sheet 形态的 Artifact 面板。
        DuoRootIntegrationPolicy.clearViewModelOverlays(
            viewModel: vm,
            coordinator: coordinator,
            splitLayout: .none
        )
        XCTAssertFalse(vm.showArtifactPanel)
    }

    // MARK: - 2. Track 03 ↔ Track 01：生成式工具自动路由至 Duo Studio `.tool` 标签页

    func testGenerativeToolAutoRoutesToWorkbenchToolTabInSideBySideSplit() {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        coordinator.activeTab = .canvas
        coordinator.isCollapsedToPill = true

        let tool = makeSampleTool(title: "折痕对照工具")
        vm.openGenerativeTool(tool)
        XCTAssertTrue(vm.showGenerativeToolPanel)
        XCTAssertEqual(vm.activeGenerativeTool?.id, tool.id)

        let routed = DuoRootIntegrationPolicy.applyGenerativeToolRoute(
            splitLayout: .sideBySide,
            viewModel: vm,
            coordinator: coordinator
        )
        XCTAssertTrue(routed)
        XCTAssertEqual(coordinator.activeTab, .tool)
        XCTAssertFalse(coordinator.isCollapsedToPill)
        XCTAssertTrue(vm.showArtifactPanel)
        XCTAssertFalse(vm.showGenerativeToolPanel, "切入双栏 Studio .tool 后应关闭全屏 sheet 开关")
    }

    func testGenerativeToolAutoRoutesToWorkbenchToolTabInClamshellTopBottom() {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        let tool = makeSampleTool(title: "笔记本上半屏工具")
        vm.openGenerativeTool(tool)

        let routed = DuoRootIntegrationPolicy.applyGenerativeToolRoute(
            splitLayout: .clamshellTopBottom,
            viewModel: vm,
            coordinator: coordinator
        )
        XCTAssertTrue(routed)
        XCTAssertEqual(coordinator.activeTab, .tool)
        XCTAssertTrue(vm.showArtifactPanel)
        XCTAssertFalse(vm.showGenerativeToolPanel)
    }

    func testGenerativeToolRemainsSheetOnOuterCompactAndDesktop() {
        let vm = AppViewModel()
        let coordinator = DuoWorkbenchCoordinator()
        coordinator.activeTab = .pdf
        vm.openGenerativeTool(makeSampleTool(title: "外屏弹窗工具"))

        let routed = DuoRootIntegrationPolicy.applyGenerativeToolRoute(
            splitLayout: .none,
            viewModel: vm,
            coordinator: coordinator
        )
        XCTAssertFalse(routed)
        XCTAssertTrue(vm.showGenerativeToolPanel, "外屏与桌面形态应保留原 .sheet 展示")
        XCTAssertFalse(vm.showArtifactPanel)
        XCTAssertEqual(coordinator.activeTab, .pdf)
    }

    // MARK: - 3. Track 03 ↔ Track 01：右栏焦点感知键盘安全区避让

    func testWorkbenchKeyboardIgnoredEdgesRespondsToFocusedInputInSideBySide() {
        let coordinator = DuoWorkbenchCoordinator()
        XCTAssertFalse(coordinator.hasFocusedInputInWorkbench)

        // 左栏聊天打字时：右栏工作台忽略键盘安全区（保持全高纹丝不动）。
        XCTAssertEqual(
            DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges(
                splitLayout: .sideBySide,
                hasFocusedInputInWorkbench: coordinator.hasFocusedInputInWorkbench
            ),
            .all
        )

        // 点击右栏 aiReviseBar / sourceEditor / reviseBar / pageJumpInput：右栏动态让出键盘安全区。
        coordinator.setWorkbenchInputFocused(true, source: "aiReviseBar")
        XCTAssertTrue(coordinator.hasFocusedInputInWorkbench)
        XCTAssertEqual(
            DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges(
                splitLayout: .sideBySide,
                hasFocusedInputInWorkbench: coordinator.hasFocusedInputInWorkbench
            ),
            []
        )

        // 两个右栏输入框交错切换焦点：只有全部失焦后才恢复忽略键盘安全区。
        coordinator.setWorkbenchInputFocused(true, source: "pageJumpInput")
        coordinator.setWorkbenchInputFocused(false, source: "aiReviseBar")
        XCTAssertTrue(coordinator.hasFocusedInputInWorkbench)
        XCTAssertEqual(
            DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges(
                splitLayout: .sideBySide,
                hasFocusedInputInWorkbench: coordinator.hasFocusedInputInWorkbench
            ),
            []
        )

        coordinator.setWorkbenchInputFocused(false, source: "pageJumpInput")
        XCTAssertFalse(coordinator.hasFocusedInputInWorkbench)
        XCTAssertEqual(
            DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges(
                splitLayout: .sideBySide,
                hasFocusedInputInWorkbench: coordinator.hasFocusedInputInWorkbench
            ),
            .all
        )
    }

    func testWorkbenchKeyboardIgnoredEdgesStaysStableInClamshellTopBottom() {
        // 669×951 笔记本上半屏位于水平折痕上方，软键盘始终在下半屏底部，上半屏保持稳定。
        XCTAssertEqual(
            DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges(
                splitLayout: .clamshellTopBottom,
                hasFocusedInputInWorkbench: false
            ),
            .all
        )
        XCTAssertEqual(
            DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges(
                splitLayout: .clamshellTopBottom,
                hasFocusedInputInWorkbench: true
            ),
            .all
        )
        XCTAssertEqual(
            DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges(
                splitLayout: .none,
                hasFocusedInputInWorkbench: false
            ),
            []
        )
    }

    // MARK: - 4. Track 03 ↔ Track 01：全局悬浮紧凑播客条显隐契约

    func testPodcastCompactFloatingDockPolicyVisibility() {
        XCTAssertFalse(
            DuoPodcastDockPolicy.shouldDisplayCompactFloatingBar(
                hasEpisode: false,
                isGenerating: false,
                collapsesChrome: false
            )
        )
        XCTAssertTrue(
            DuoPodcastDockPolicy.shouldDisplayCompactFloatingBar(
                hasEpisode: true,
                isGenerating: false,
                collapsesChrome: false
            )
        )
        XCTAssertTrue(
            DuoPodcastDockPolicy.shouldDisplayCompactFloatingBar(
                hasEpisode: false,
                isGenerating: true,
                collapsesChrome: false
            )
        )
        XCTAssertFalse(
            DuoPodcastDockPolicy.shouldDisplayCompactFloatingBar(
                hasEpisode: true,
                isGenerating: true,
                collapsesChrome: true
            ),
            "外屏横屏或笔记本下半屏弹出键盘折叠顶栏时，必须同步隐藏悬浮播客条释放高度"
        )
    }

    // MARK: - 5. 跨五路几何与路由协同验证

    func testFiveTrackGeometryAndRoutingSynergyAcrossDuoPostures() {
        // 1) 7.6" 书本横展（951×669）：左右分屏 + 竖直折痕 + 工具路由进 .tool + 社媒横向左右分栏
        let bookContext = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 951, height: 669),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        let bookSplit = AdaptiveLayoutPolicy.duoWorkbenchSplitLayout(
            posture: bookContext.posture,
            availableWidth: 951,
            availableHeight: 669
        )
        XCTAssertEqual(bookSplit, .sideBySide)
        XCTAssertTrue(DuoRootIntegrationPolicy.shouldRouteGenerativeToolToWorkbench(splitLayout: bookSplit))
        let bookSocialMode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: bookContext,
            viewport: DuoViewportMetrics(
                size: CGSize(width: 951, height: 669),
                safeAreaTop: 0,
                safeAreaLeading: 0,
                safeAreaBottom: 0,
                safeAreaTrailing: 0,
                globalOriginY: 0
            ),
            containerFrameInGlobal: CGRect(x: 0, y: 0, width: 951, height: 669)
        )
        XCTAssertTrue(bookSocialMode.isSideBySide)

        // 2) 7.6" 笔记本竖持（669×951）：上下分屏 + 水平折痕 + 工具路由进 .tool + 社媒纵向笔记本分屏
        let laptopContext = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 669, height: 951),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        let laptopSplit = AdaptiveLayoutPolicy.duoWorkbenchSplitLayout(
            posture: laptopContext.posture,
            availableWidth: 669,
            availableHeight: 951
        )
        XCTAssertEqual(laptopSplit, .clamshellTopBottom)
        XCTAssertTrue(DuoRootIntegrationPolicy.shouldRouteGenerativeToolToWorkbench(splitLayout: laptopSplit))
        let laptopSocialMode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: laptopContext,
            viewport: DuoViewportMetrics(
                size: CGSize(width: 669, height: 951),
                safeAreaTop: 0,
                safeAreaLeading: 0,
                safeAreaBottom: 0,
                safeAreaTrailing: 0,
                globalOriginY: 0
            ),
            containerFrameInGlobal: CGRect(x: 0, y: 0, width: 669, height: 951)
        )
        XCTAssertTrue(laptopSocialMode.isHorizontalHingeSplit)

        // 3) 5.4" 外屏（350×740）：非分屏 + 工具走 sheet + 社媒单列
        let outerContext = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 350, height: 740),
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        let outerSplit = AdaptiveLayoutPolicy.duoWorkbenchSplitLayout(
            posture: outerContext.posture,
            availableWidth: 350,
            availableHeight: 740
        )
        XCTAssertEqual(outerSplit, .none)
        XCTAssertFalse(DuoRootIntegrationPolicy.shouldRouteGenerativeToolToWorkbench(splitLayout: outerSplit))
        let outerSocialMode = SocialStudioSheetChromeSpec.resolveSplitMode(
            context: outerContext,
            viewport: DuoViewportMetrics(
                size: CGSize(width: 350, height: 740),
                safeAreaTop: 0,
                safeAreaLeading: 0,
                safeAreaBottom: 0,
                safeAreaTrailing: 0,
                globalOriginY: 0
            ),
            containerFrameInGlobal: CGRect(x: 0, y: 0, width: 350, height: 740)
        )
        XCTAssertTrue(outerSocialMode.isSingleColumn)
    }

    // MARK: - 6. 源码级胶水接线与栈深护栏校验

    func testRootViewAndMainContentViewWireAllCrossTrackGlueSymbols() throws {
        let rootSource = try String(
            contentsOf: Self.repoRootURL.appendingPathComponent("Sources/Kown/Views/RootView.swift"),
            encoding: .utf8
        )
        let mainSource = try String(
            contentsOf: Self.repoRootURL.appendingPathComponent("Sources/Kown/Views/MainContentView.swift"),
            encoding: .utf8
        )

        // RootView 必须接线深链清场、工作台直达、.tool 自动路由、焦点感知键盘安全区与 clamshellTopPane 标识。
        XCTAssertTrue(rootSource.contains("viewModel.dismissAllOverlaysRequest"))
        XCTAssertTrue(rootSource.contains("viewModel.openWorkspaceHubRequest"))
        XCTAssertTrue(rootSource.contains("presentSidebarSheet(.workspaceHub)"))
        XCTAssertTrue(rootSource.contains("DuoRootIntegrationPolicy.applyGenerativeToolRoute"))
        XCTAssertTrue(rootSource.contains("duoWorkbench.hasFocusedInputInWorkbench"))
        XCTAssertTrue(rootSource.contains("DuoRootIntegrationPolicy.workbenchKeyboardIgnoredEdges"))
        XCTAssertTrue(rootSource.contains("isClamshellTopPane: isClamshell"))

        // MainContentView 必须接线滚底定位、深链本地弹窗清场以及 Track 03 紧凑悬浮播客条。
        XCTAssertTrue(mainSource.contains("viewModel.pendingScrollToBottomRequest"))
        XCTAssertTrue(mainSource.contains("viewModel.dismissAllOverlaysRequest"))
        XCTAssertTrue(mainSource.contains("compactFloating: true"))
        XCTAssertTrue(mainSource.contains("controller.dismissPlayer()"))
    }

    func testRootViewAndMainContentViewMaintainShallowSwiftUIStackDepth() throws {
        let targets = [
            "Sources/Kown/Views/RootView.swift",
            "Sources/Kown/Views/MainContentView.swift"
        ]
        for relPath in targets {
            let source = try String(
                contentsOf: Self.repoRootURL.appendingPathComponent(relPath),
                encoding: .utf8
            )
            let report = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.scan(
                source: source,
                relativePath: relPath
            )
            XCTAssertTrue(report.hasTypeErasureBoundary, "\(relPath) 必须保留类型擦除边界")
            let maxChain = report.maxChain?.count ?? 0
            XCTAssertLessThanOrEqual(
                maxChain,
                12,
                "\(relPath) 出现超长未擦除修饰符链（\(maxChain) 层）：\(report.maxChain?.summary ?? "")"
            )
            let maxPresentations = report.maxPresentationChain?.presentationModifiers.count ?? 0
            XCTAssertLessThanOrEqual(
                maxPresentations,
                2,
                "\(relPath) 单段连续弹窗修饰符超限（\(maxPresentations) 个）：\(report.maxPresentationChain?.summary ?? "")"
            )
        }
    }
}
