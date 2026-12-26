import XCTest
@testable import Kown

/// 覆盖指标卡、知识图谱、交付物工作台和侧栏弹窗在 Duo 各种窗口下的排布。
final class DuoLayoutTests: XCTestCase {

    /// 四张卡一行只放得下三张时改成 2×2，不能排成 3+1。
    func testFourMetricCardsNeverLeaveOneAlone() {
        XCTAssertEqual(columns(items: 4, width: 640), 4)
        XCTAssertEqual(columns(items: 4, width: 500), 2)
        XCTAssertEqual(columns(items: 4, width: 350), 2)
        XCTAssertEqual(columns(items: 4, width: 200), 1)
    }

    /// 三张和五张卡：放得下就排一行，放不下时按能放的列数排。
    func testOddMetricCardCounts() {
        XCTAssertEqual(columns(items: 3, width: 500), 3)
        XCTAssertEqual(columns(items: 3, width: 350), 2)
        XCTAssertEqual(columns(items: 5, width: 500), 3)
        XCTAssertEqual(columns(items: 6, width: 640), 3)
    }

    /// 宽度读数无效或只有一张卡时退回单列。
    func testMetricColumnsHandleInvalidInput() {
        XCTAssertEqual(columns(items: 0, width: 500), 1)
        XCTAssertEqual(columns(items: 1, width: 500), 1)
        XCTAssertEqual(columns(items: 4, width: 0), 1)
        XCTAssertEqual(columns(items: 4, width: .infinity), 1)
    }

    /// 节点少时画布正好等于可见区域，图谱居中，不用滚动去找。
    func testGraphCanvasFillsViewportForSmallGraphs() {
        let portrait = CGSize(width: 466, height: 560)
        XCTAssertEqual(KnowledgeGraphLayout.canvasSize(viewport: portrait, nodeCount: 7), portrait)
        XCTAssertEqual(KnowledgeGraphLayout.canvasSize(viewport: portrait, nodeCount: 0), portrait)
    }

    /// 节点很多时按原来的宽高比放大，面积至少够每个节点放下名称。
    func testGraphCanvasGrowsForLargeGraphs() {
        let viewport = CGSize(width: 466, height: 560)
        let canvas = KnowledgeGraphLayout.canvasSize(viewport: viewport, nodeCount: 80)
        XCTAssertGreaterThan(canvas.width, viewport.width)
        XCTAssertGreaterThan(canvas.height, viewport.height)
        XCTAssertEqual(canvas.width / canvas.height, viewport.width / viewport.height, accuracy: 0.01)
        XCTAssertGreaterThan(canvas.width * canvas.height, 80 * KnowledgeGraphLayout.areaPerNode * 0.99)
    }

    /// 还没量到可见区域时先用固定画布。
    func testGraphCanvasFallsBackBeforeMeasurement() {
        XCTAssertEqual(KnowledgeGraphLayout.canvasSize(viewport: .zero, nodeCount: 7), KnowledgeGraphLayout.fallbackCanvas)
        XCTAssertEqual(
            KnowledgeGraphLayout.canvasSize(viewport: CGSize(width: CGFloat.infinity, height: 500), nodeCount: 7),
            KnowledgeGraphLayout.fallbackCanvas
        )
    }

    /// 交付物工作台够宽才左右并排。Duo 四种窗口都用整页滚动。
    func testDeliverableStudioUsesSideBySideOnlyWhenWideEnough() {
        for width: CGFloat in [0, 466, 669, 678, 951] {
            XCTAssertFalse(DeliverableStudioLayout.usesSideBySide(availableWidth: width), "宽 \(width) 不够左右并排")
        }
        XCTAssertTrue(DeliverableStudioLayout.usesSideBySide(availableWidth: 964)) // pragma: allowlist secret
        XCTAssertTrue(DeliverableStudioLayout.usesSideBySide(availableWidth: 1180)) // pragma: allowlist secret
    }

    /// 改完单条会话或项目后回到会话列表；对话树、知识图谱、工作台中心和小程序表单关掉后留在对话页。
    func testSidebarSheetReturnTarget() {
        let id = UUID()
        XCTAssertTrue(SidebarSheet.conversationPrompt(id).returnsToConversationList) // pragma: allowlist secret
        XCTAssertTrue(SidebarSheet.projectSettings(id).returnsToConversationList) // pragma: allowlist secret
        XCTAssertFalse(SidebarSheet.conversationTree.returnsToConversationList)
        XCTAssertFalse(SidebarSheet.knowledgeGraph.returnsToConversationList)
        XCTAssertFalse(SidebarSheet.workspaceHub.returnsToConversationList)
        XCTAssertFalse(SidebarSheet.miniAppForm(id).returnsToConversationList)
        // 同一个标识下的会话设置、项目设置与小程序表单要能分开，弹窗才会换内容。
        XCTAssertNotEqual(SidebarSheet.conversationPrompt(id).id, SidebarSheet.projectSettings(id).id)
        XCTAssertNotEqual(SidebarSheet.miniAppForm(id).id, SidebarSheet.conversationPrompt(id).id)
        XCTAssertNotEqual(SidebarSheet.miniAppForm(id).id, SidebarSheet.projectSettings(id).id)
        XCTAssertEqual(SidebarSheet.workspaceHub.id, "workspace-hub")
    }

    private func columns(items: Int, width: CGFloat) -> Int {
        BalancedMetricGrid.columnCount(itemCount: items, availableWidth: width, minimumItemWidth: 150, spacing: 12)
    }

    /// 对话页里只有图标的按钮、带文字的小按钮，iOS 上都按 44 点点击。Mac 保持原来的紧凑尺寸。
    func testConversationTapTargetsReachFortyFourPointsOniOS() {
        #if os(iOS)
        XCTAssertEqual(TapTarget.iconSide, 44)
        XCTAssertEqual(TapTarget.chipHeight, 44)
        // 示例提问 42 点加上点击范围 4 点，也到 44 点。
        XCTAssertEqual(EmptyStateLayout.samplePromptMinimumHeight(availableHeight: 482) + 4, 44)
        #else
        XCTAssertEqual(TapTarget.iconSide, 22)
        XCTAssertNil(TapTarget.chipHeight)
        #endif
    }
}
