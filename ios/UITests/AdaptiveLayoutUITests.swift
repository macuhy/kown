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
            // 侧栏容器标识可能同时落在子元素上，取第一个匹配来量宽度。
            let sidebar = app.descendants(matching: .any)["kown.sidebar"].firstMatch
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

        // 矮窗口要把示例提问提前到首屏，不能只露出标题、内容被输入坞挡住。
        if frame.height > 0 && frame.height < 760 {
            XCTAssertTrue( // pragma: allowlist secret
                sample.waitForExistence(timeout: 3),
                "矮窗口首屏应露出示例提问，当前窗口 \(frame.size)"
            )
            let send = app.buttons["发送"]
            XCTAssertTrue(send.waitForExistence(timeout: 2), "输入坞应保留发送按钮") // pragma: allowlist secret
            XCTAssertLessThan(
                sample.frame.maxY,
                send.frame.minY + 1,
                "矮窗口示例提问应停在发送按钮上方，提问 \(sample.frame) 发送 \(send.frame)"
            )
        }
    }

    /// 输入栏能添加文件、选择 Workspace；没有启用模型时，写了问题要说明为什么不能发送。
    func testComposerShowsAttachWorkspaceAndSendBlockedReason() throws {
        let app = XCUIApplication()
        app.launch()
        dismissLaunchChrome(app)

        let attach = app.descendants(matching: .any)["kown.attachFile"]
        if !attach.waitForExistence(timeout: 8) {
            // 键盘收起前工具条可能横滑，先确认更多入口仍在，再展开查找。
            XCTAssertTrue( // pragma: allowlist secret
                app.buttons["添加文件"].waitForExistence(timeout: 2) || app.buttons["更多工具"].exists,
                "输入栏应提供添加文件"
            )
        }

        let workspace = app.descendants(matching: .any)["kown.workspacePicker"]
        if !workspace.waitForExistence(timeout: 2) {
            let more = app.buttons["更多工具"]
            if more.waitForExistence(timeout: 2) {
                more.tap()
                XCTAssertTrue( // pragma: allowlist secret
                    app.buttons["选择 Workspace 文件夹"].waitForExistence(timeout: 3),
                    "更多工具里应能选择 Workspace"
                )
                app.tap()
            } else {
                XCTFail("输入栏应提供 Workspace 选择")
            }
        }

        // 必须打到问题输入框。侧栏搜索框也是 TextField，直接取 firstMatch 会打错地方。
        let promptField = app.textFields["kown.prompt"]
        let promptEditor = app.textViews["kown.prompt"]
        let promptReady = promptField.waitForExistence(timeout: 4) || promptEditor.waitForExistence(timeout: 2)
        XCTAssertTrue(promptReady, "应出现问题输入框") // pragma: allowlist secret
        let prompt = promptField.exists ? promptField : promptEditor
        prompt.tap()
        prompt.typeText("先确认没有模型时不能发送")

        let reason = app.descendants(matching: .any)["kown.sendBlockedReason"]
        XCTAssertTrue( // pragma: allowlist secret
            reason.waitForExistence(timeout: 4),
            "没有启用模型时，输入问题后应说明发送被禁用的原因"
        )
        XCTAssertFalse(app.buttons["发送"].isEnabled, "没有模型时发送按钮应保持不可用")
    }

    /// 设置页胶囊要露出中文标签，会议闭环要标明这是示例。
    func testSettingsTabsShowChineseLabelsAndMeetingExample() throws {
        let app = XCUIApplication()
        app.launch()
        dismissLaunchChrome(app)

        openSettings(app)

        let scheduler = app.descendants(matching: .any)["kown.settings.tab.scheduler"]
        XCTAssertTrue(scheduler.waitForExistence(timeout: 6), "设置胶囊应带稳定标识") // pragma: allowlist secret
        XCTAssertTrue( // pragma: allowlist secret
            app.staticTexts["定时任务"].waitForExistence(timeout: 2) || scheduler.label.contains("定时任务"),
            "设置胶囊应直接显示「定时任务」"
        )

        // 胶囊很多，会议闭环在窄屏上会排到窗口右侧。用设置搜索把它筛到当前可见区域再点。
        let search = app.textFields["搜索设置或输入关键字"]
        XCTAssertTrue(search.waitForExistence(timeout: 3), "设置页应能搜索入口") // pragma: allowlist secret
        search.tap()
        search.typeText("会议闭环")
        let meeting = app.descendants(matching: .any)["kown.settings.tab.meetingWorkflow"]
        XCTAssertTrue(meeting.waitForExistence(timeout: 4), "搜索后应露出会议闭环入口") // pragma: allowlist secret
        meeting.tap()
        XCTAssertTrue( // pragma: allowlist secret
            app.staticTexts["会议闭环示例"].waitForExistence(timeout: 4)
                || app.staticTexts["示例演示"].waitForExistence(timeout: 2),
            "会议闭环应标明这是示例"
        )
    }

    /// 分栏从侧栏打开设置；紧凑布局的设置在更多操作里，名称是「厂商配置」。
    /// 空会话页底部也有一个「设置」，矮窗口里它可能点不到，所以紧凑布局不走那个按钮。
    private func openSettings(_ app: XCUIApplication) {
        let compact = app.descendants(matching: .any)["kown.layout.compact"]
        if !compact.exists {
            let sidebarSettings = app.buttons["kown.openSettings"]
            if sidebarSettings.waitForExistence(timeout: 3) {
                sidebarSettings.tap()
                return
            }
        }
        let more = app.buttons["更多操作"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 4), "应能从更多操作打开设置") // pragma: allowlist secret
        more.tap()
        let providers = app.buttons["厂商配置"]
        XCTAssertTrue(providers.waitForExistence(timeout: 3), "更多操作里应有厂商配置") // pragma: allowlist secret
        providers.tap()
    }

    /// 等闪屏结束，并关掉可能挡住主界面的更新日志。启动弹窗的关闭按钮是「知道了」。
    private func dismissLaunchChrome(_ app: XCUIApplication) {
        let compact = app.descendants(matching: .any)["kown.layout.compact"]
        let split = app.descendants(matching: .any)["kown.layout.split"]
        _ = compact.waitForExistence(timeout: 10) || split.waitForExistence(timeout: 2)
        let acknowledge = app.buttons["知道了"]
        if acknowledge.waitForExistence(timeout: 2) {
            acknowledge.tap()
            return
        }
        let done = app.buttons["完成"]
        if done.waitForExistence(timeout: 1) {
            done.tap()
        }
    }
}
