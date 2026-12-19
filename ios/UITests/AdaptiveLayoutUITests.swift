import XCTest

/// iOS 端到端：启动后必须落到紧凑壳或分栏壳之一，并露出主对话界面。
final class AdaptiveLayoutUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 启动 App，等启动闪屏结束，按窗口尺寸确认紧凑壳或分栏壳。
    func testLaunchShowsAdaptiveLayoutShell() throws {
        let app = XCUIApplication()
        app.launch()

        // 闪屏大约 2 秒；What's New 若弹出也不应挡住布局壳标识。
        let compact = app.descendants(matching: .any)["kown.layout.compact"]
        let split = app.descendants(matching: .any)["kown.layout.split"]
        let appeared = compact.waitForExistence(timeout: 10) || split.waitForExistence(timeout: 2)
        XCTAssertTrue(appeared, "启动后应出现紧凑布局或分栏布局") // pragma: allowlist secret

        // 用窗口点数近似 size class：
        // Duo 外屏 / 普通 iPhone 竖屏偏窄；Duo 内屏和 iPad 偏宽。
        // 大屏手机横屏宽度可能够，但高度不够开侧栏，仍应走单栏。
        let frame = app.windows.firstMatch.frame
        let expectSplit = frame.width >= 600 && frame.height >= 500
        if expectSplit {
            XCTAssertTrue(split.exists, "宽且够高的窗口应使用分栏布局，当前窗口 \(frame.size)") // pragma: allowlist secret
            XCTAssertFalse(compact.exists, "分栏窗口不应同时挂上紧凑壳")
            XCTAssertTrue( // pragma: allowlist secret
                app.descendants(matching: .any)["kown.sidebar"].waitForExistence(timeout: 4),
                "分栏布局下应显示会话侧栏"
            )
            // 侧栏必须和对话并排。叠在对话上时，模式按钮会落到侧栏宽度以内。
            let sidebar = app.descendants(matching: .any)["kown.sidebar"]
            let council = app.buttons["议会"].firstMatch
            XCTAssertTrue(council.waitForExistence(timeout: 3), "分栏对话列应露出议会模式") // pragma: allowlist secret
            XCTAssertGreaterThanOrEqual(
                council.frame.minX,
                sidebar.frame.maxX - 1,
                "分栏时议会模式应在侧栏右侧，当前议会 \(council.frame) 侧栏 \(sidebar.frame)"
            )
        } else {
            XCTAssertTrue(compact.exists, "窄窗口或矮窗口应使用紧凑布局，当前窗口 \(frame.size)") // pragma: allowlist secret
            XCTAssertFalse(split.exists, "紧凑窗口不应同时挂上分栏壳")
            // 窄窗口：会话列表走按钮 + sheet，不应常驻侧栏。
            XCTAssertTrue(app.buttons["会话列表"].waitForExistence(timeout: 4) || app.buttons["sidebar.left"].exists) // pragma: allowlist secret
            // 紧凑壳必须继续露出「会话列表」入口，折叠回外屏后用户才能再打开会话。
            XCTAssertTrue( // pragma: allowlist secret
                app.buttons["会话列表"].waitForExistence(timeout: 2) || app.buttons["sidebar.left"].exists,
                "紧凑布局仍应有会话列表"
            )
            XCTAssertFalse(app.descendants(matching: .any)["kown.sidebar"].exists, "紧凑布局不应常驻会话侧栏")
        }

        // 更多操作必须留在顶部工具栏，不能掉到内容区；最后一个模式也不能画出窗口。
        let more = app.buttons["更多操作"]
        XCTAssertTrue(more.waitForExistence(timeout: 4), "顶部应保留更多操作") // pragma: allowlist secret
        XCTAssertLessThan(more.frame.minY, 160, "更多操作应留在顶部模式栏，当前 \(more.frame)")
        XCTAssertLessThanOrEqual(more.frame.maxX, frame.maxX + 1, "更多操作不应画出窗口")

        let translate = app.buttons["翻译"].firstMatch
        XCTAssertTrue(translate.waitForExistence(timeout: 3), "模式栏应露出翻译") // pragma: allowlist secret
        XCTAssertGreaterThanOrEqual(translate.frame.minX, frame.minX - 1, "翻译不应画出窗口左侧")
        XCTAssertLessThanOrEqual(translate.frame.maxX, frame.maxX + 1, "翻译不应被右侧裁切，当前 \(translate.frame) 窗口 \(frame)")

        // 空会话页的示例提问必须留在窗口内。窄分栏里长句子以前会画出右边缘。
        let sample = app.buttons["帮我头脑风暴一个面向开发者的副业产品,列 5 个方向并各给一句话理由"]
        if sample.waitForExistence(timeout: 2) {
            XCTAssertLessThanOrEqual(
                sample.frame.maxX,
                frame.maxX + 1,
                "示例提问不应画出窗口，当前 \(sample.frame) 窗口 \(frame)"
            )
        }
    }
}
