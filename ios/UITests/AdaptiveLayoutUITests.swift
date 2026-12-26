import XCTest

/// iOS 端到端：启动后必须落到紧凑壳或分栏壳之一，并露出主对话界面。
final class AdaptiveLayoutUITests: XCTestCase {
    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    /// 启动后如果弹出更新日志，弹窗必须能关掉，主界面按钮也必须还能点。
    /// Duo 外屏上，状态列放宽如果跟着安全区读数来回跳，弹窗会卡在过渡动画里，主线程一直不返回。
    func testLaunchWhatsNewSheetDoesNotFreezeTheApp() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-kownUITestShowChangelog")
        app.launch()

        let acknowledge = app.buttons["知道了"]
        XCTAssertTrue(acknowledge.waitForExistence(timeout: 12), "启动后应弹出更新日志") // pragma: allowlist secret
        XCTAssertTrue(acknowledge.isHittable, "更新日志的知道了按钮应能点击，不能卡在弹出动画里") // pragma: allowlist secret
        acknowledge.tap()
        XCTAssertFalse(acknowledge.waitForExistence(timeout: 4), "点过知道了之后，更新日志应关掉")

        let council = app.buttons["议会"].firstMatch
        XCTAssertTrue(council.waitForExistence(timeout: 6), "关掉更新日志后应回到对话页") // pragma: allowlist secret
        XCTAssertTrue(council.isHittable, "启动完成后对话页按钮应能点击") // pragma: allowlist secret
        council.tap()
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
            // 分栏模式改到右侧轨。搜索框改和对面的当前模式行对齐，会话卡片仍和介绍卡顶边对齐。
            let search = measuredElement(app, identifier: "kown.sidebar.search")
            let modeBar = measuredElement(app, identifier: "kown.modeBar")
            let modeRail = measuredElement(app, identifier: "kown.modeRail")
            let modeStatus = measuredElement(app, identifier: "kown.splitModeStatus")
            XCTAssertTrue(search.waitForExistence(timeout: 3), "分栏侧栏应露出搜索框") // pragma: allowlist secret
            XCTAssertTrue(modeRail.waitForExistence(timeout: 3), "分栏大屏应把模式放到右侧轨") // pragma: allowlist secret
            XCTAssertFalse(modeBar.exists, "右侧模式轨出现后，分栏对话列不应再留顶部模式栏")
            XCTAssertTrue(modeStatus.waitForExistence(timeout: 3), "分栏标题下应留当前模式行，好和搜索框对齐") // pragma: allowlist secret
            XCTAssertGreaterThan(
                modeRail.frame.minX,
                frame.midX,
                "分栏模式选择应停在窗口右侧，当前轨 \(modeRail.frame) 窗口 \(frame)"
            )
            XCTAssertLessThanOrEqual(
                modeRail.frame.maxX,
                frame.maxX + 1,
                "分栏模式轨不应画出窗口右侧，当前 \(modeRail.frame) 窗口 \(frame)"
            )
            // 分栏竖屏的 Wi-Fi 在窗口顶部，横屏的圆点大约停在 97 点。轨顶跟着各自的状态图标，不再沿用外屏的 164。
            assertSplitModeRailClearsStatusIcons(modeRail, frame: frame)
            // 说明行的辅助功能框会收成文字大小。中线和搜索框对齐，两条就落在同一条水平带上。
            XCTAssertEqual(
                search.frame.midY,
                modeStatus.frame.midY,
                accuracy: 4,
                "分栏搜索框应和当前模式行落在同一条中线上，搜索 \(search.frame) 模式行 \(modeStatus.frame)"
            )
            XCTAssertEqual(
                search.frame.height,
                44,
                accuracy: 1,
                "分栏搜索框高度应为 44 点，当前 \(search.frame)"
            )
            let sidebarTitle = measuredElement(app, identifier: "kown.sidebar.title")
            let splitTitle = measuredElement(app, identifier: "kown.splitTitle")
            XCTAssertTrue(sidebarTitle.waitForExistence(timeout: 3), "分栏侧栏应露出「会话库」") // pragma: allowlist secret
            XCTAssertTrue(splitTitle.waitForExistence(timeout: 3), "分栏对话列应露出标题") // pragma: allowlist secret
            XCTAssertEqual(
                sidebarTitle.frame.midY,
                splitTitle.frame.midY,
                accuracy: 3,
                "「会话库」应和对话标题落在同一条中线上，侧栏 \(sidebarTitle.frame) 对话 \(splitTitle.frame)"
            )
            XCTAssertEqual(
                search.frame.minX,
                sidebar.frame.minX + 16,
                accuracy: 4,
                "搜索框左边距应为 16 点，搜索 \(search.frame) 侧栏 \(sidebar.frame)"
            )
            // 三张会话卡片共用一个标识。取最上面那张，才能和介绍卡比顶边。
            let conversationCard = topmostCard(app, identifier: "kown.sidebar.conversation")
            let hero = measuredElement(app, identifier: "kown.emptyState.hero")
            if conversationCard.waitForExistence(timeout: 2), hero.waitForExistence(timeout: 2) {
                // 说明行文字从介绍卡同一条左边线开始。辅助功能框只包住文字，不拿右边缘和介绍卡比。
                XCTAssertEqual(
                    modeStatus.frame.minX,
                    hero.frame.minX,
                    accuracy: 4,
                    "分栏当前模式行左边缘应对齐介绍卡，模式行 \(modeStatus.frame) 介绍卡 \(hero.frame)"
                )
                // 介绍卡停在模式轨左侧，不能伸进右侧轨。
                XCTAssertLessThanOrEqual(
                    hero.frame.maxX,
                    modeRail.frame.minX + 1,
                    "分栏介绍卡不应伸进右侧模式轨，介绍卡 \(hero.frame) 轨 \(modeRail.frame)"
                )
                XCTAssertEqual(
                    conversationCard.frame.minY,
                    hero.frame.minY,
                    accuracy: 4,
                    "分栏会话卡片应和介绍卡顶边对齐，卡片 \(conversationCard.frame) 介绍卡 \(hero.frame)"
                )
                XCTAssertEqual(
                    conversationCard.frame.minX,
                    search.frame.minX,
                    accuracy: 3,
                    "会话卡片左边缘应对齐搜索框，卡片 \(conversationCard.frame) 搜索 \(search.frame)"
                )
            }
            // 侧栏顶栏要比 300 点栏宽更窄。图标或新建按钮探出左右缘时，内屏竖屏会裁掉一截。
            let sidebarMark = app.descendants(matching: .any)["kown.sidebar.mark"]
            let sidebarCompose = app.buttons["kown.sidebar.新建会话"]
            if sidebarMark.waitForExistence(timeout: 2), sidebarCompose.waitForExistence(timeout: 2) {
                XCTAssertGreaterThanOrEqual(
                    sidebarMark.frame.minX,
                    sidebar.frame.minX + 12,
                    "侧栏模式图标应完整留在侧栏内，图标 \(sidebarMark.frame) 侧栏 \(sidebar.frame)"
                )
                XCTAssertEqual(
                    sidebarMark.frame.minX,
                    search.frame.minX,
                    accuracy: 4,
                    "侧栏模式图标左边缘应对齐搜索框，图标 \(sidebarMark.frame) 搜索 \(search.frame)"
                )
                XCTAssertLessThanOrEqual(
                    sidebarCompose.frame.maxX,
                    sidebar.frame.maxX - 12,
                    "侧栏新建按钮应完整留在侧栏内，按钮 \(sidebarCompose.frame) 侧栏 \(sidebar.frame)"
                )
                XCTAssertEqual(
                    sidebarCompose.frame.maxX,
                    search.frame.maxX,
                    accuracy: 4,
                    "侧栏新建按钮右边缘应对齐搜索框，按钮 \(sidebarCompose.frame) 搜索 \(search.frame)"
                )
            }
            // 侧栏已经占住窗口左侧。对话列再让开一整段状态条，模式栏会离侧栏太远。
            let splitSample = app.buttons["帮我头脑风暴一个面向开发者的副业产品,列 5 个方向并各给一句话理由"]
            // 竖屏对话列窄，长提问要折行。一行高度大约 34 点，折成两行后会明显高于这条线。
            if frame.height >= frame.width {
                let wrappedPrompt = app.buttons["对比 PostgreSQL、MongoDB、SQLite 在中小型项目里的取舍"]
                if wrappedPrompt.waitForExistence(timeout: 2) {
                    XCTAssertGreaterThan(
                        wrappedPrompt.frame.height,
                        40,
                        "分栏竖屏示例提问应折行显示完整句子，当前 \(wrappedPrompt.frame)"
                    )
                }
            }
            if splitSample.waitForExistence(timeout: 2) {
                XCTAssertLessThan(
                    splitSample.frame.minX - sidebar.frame.maxX,
                    40,
                    "分栏示例提问应靠近侧栏，提问 \(splitSample.frame) 侧栏 \(sidebar.frame)"
                )
                // 横屏右侧仍躲开状态图标。左侧只留侧栏自己的边距，不再空出和右侧一样宽的一条。
                if frame.width > frame.height {
                    let leadingMargin = search.frame.minX - frame.minX
                    let trailingMargin = frame.maxX - splitSample.frame.maxX
                    XCTAssertLessThan(
                        leadingMargin,
                        36,
                        "分栏横屏搜索框应靠近窗口左边，左 \(leadingMargin) 搜索 \(search.frame) 窗口 \(frame)"
                    )
                    XCTAssertGreaterThan(
                        trailingMargin,
                        40,
                        "分栏横屏示例提问应停在右侧状态图标内侧，右 \(trailingMargin) 提问 \(splitSample.frame) 窗口 \(frame)"
                    )
                }
            }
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
            // 会话列表按钮和模式栏走同一条左边线。系统导航栏的边距和卡片不是同一个值。
            // 右侧状态轨接手模式选择后，主屏不再留模式栏，改和介绍卡比左边线。
            let sessions = app.buttons["会话列表"]
            // 标题对齐内容列正中。左右让开不一样时，标题和下面的介绍卡共用这一列的中线。
            let compactTitle = measuredElement(app, identifier: "kown.compactTitle")
            XCTAssertTrue(compactTitle.waitForExistence(timeout: 3), "紧凑布局应露出标题") // pragma: allowlist secret
            let titleColumn = measuredElement(app, identifier: "kown.emptyState.hero")
            if titleColumn.waitForExistence(timeout: 2) {
                XCTAssertEqual(
                    compactTitle.frame.midX,
                    titleColumn.frame.midX,
                    accuracy: 8,
                    "紧凑壳标题应落在介绍卡正中，标题 \(compactTitle.frame) 介绍卡 \(titleColumn.frame)"
                )
            }
            if sessions.waitForExistence(timeout: 2) {
                XCTAssertGreaterThanOrEqual(
                    compactTitle.frame.minX,
                    sessions.frame.maxX + 4,
                    "标题不应压住会话列表，标题 \(compactTitle.frame) 会话列表 \(sessions.frame)"
                )
            }
            let modeRail = measuredElement(app, identifier: "kown.modeRail")
            if modeRail.waitForExistence(timeout: 1) {
                XCTAssertLessThanOrEqual(
                    compactTitle.frame.maxX,
                    modeRail.frame.minX - 4,
                    "标题不应压住右侧模式轨，标题 \(compactTitle.frame) 轨 \(modeRail.frame)"
                )
                // 外屏竖屏的 Wi-Fi 圆点大约停在 149 点。轨顶低于 164，圆点才不会压在轨上。
                XCTAssertGreaterThanOrEqual(
                    modeRail.frame.minY,
                    164,
                    "模式轨应停在时间和 Wi-Fi 下面，当前轨 \(modeRail.frame)"
                )
            }
            let compactModeBar = measuredElement(app, identifier: "kown.modeBar")
            let compactHero = measuredElement(app, identifier: "kown.emptyState.hero")
            if modeRail.waitForExistence(timeout: 2) {
                XCTAssertFalse(compactModeBar.exists, "右侧状态轨出现后，主屏不应再留模式栏")
                // Wi-Fi 落在介绍卡右侧的状态列正中。模式轨中线要和这条列的中线重合。
                if compactHero.waitForExistence(timeout: 2) {
                    let columnMid = (compactHero.frame.maxX + frame.maxX) / 2
                    XCTAssertEqual(
                        modeRail.frame.midX,
                        columnMid,
                        accuracy: 4,
                        "模式轨应和 Wi-Fi 所在状态列居中对齐，轨 \(modeRail.frame) 介绍卡 \(compactHero.frame) 窗口 \(frame)"
                    )
                }
                XCTAssertGreaterThan(
                    modeRail.frame.minX,
                    frame.midX,
                    "模式选择应停在窗口右侧，当前轨 \(modeRail.frame) 窗口 \(frame)"
                )
                XCTAssertLessThanOrEqual(
                    modeRail.frame.maxX,
                    frame.maxX + 1,
                    "模式轨不应画出窗口右侧，当前 \(modeRail.frame) 窗口 \(frame)"
                )
                if sessions.waitForExistence(timeout: 2), compactHero.waitForExistence(timeout: 2) {
                    XCTAssertEqual(
                        sessions.frame.minX,
                        compactHero.frame.minX,
                        accuracy: 6,
                        "会话列表按钮应对齐介绍卡左边缘，按钮 \(sessions.frame) 介绍卡 \(compactHero.frame)"
                    )
                    // 模式栏拿掉后，介绍卡应紧挨标题，主屏多出原来模式栏那一段高度。
                    XCTAssertLessThan(
                        compactHero.frame.minY,
                        sessions.frame.maxY + 28,
                        "介绍卡应紧挨标题下方，介绍卡 \(compactHero.frame) 会话列表 \(sessions.frame)"
                    )
                }
            } else if sessions.waitForExistence(timeout: 2), compactModeBar.waitForExistence(timeout: 2) {
                XCTAssertEqual(
                    sessions.frame.minX,
                    compactModeBar.frame.minX,
                    accuracy: 4,
                    "会话列表按钮应对齐模式栏左边缘，按钮 \(sessions.frame) 模式栏 \(compactModeBar.frame)"
                )
            }
            // 没有右侧状态轨时，竖屏两侧边距仍然对齐。有状态轨时，左侧保持普通边距。
            if frame.height > frame.width, compactModeBar.exists {
                let leftMargin = compactModeBar.frame.minX - frame.minX
                let rightMargin = frame.maxX - compactModeBar.frame.maxX
                XCTAssertEqual(
                    leftMargin,
                    rightMargin,
                    accuracy: 8,
                    "紧凑竖屏模式栏左右边距应对齐，左 \(leftMargin) 右 \(rightMargin) 模式栏 \(compactModeBar.frame) 窗口 \(frame)"
                )
            } else if frame.height > frame.width, compactHero.exists {
                let leftMargin = compactHero.frame.minX - frame.minX
                let rightMargin = frame.maxX - compactHero.frame.maxX
                // 左侧保持普通边距。右侧状态轨更宽，介绍卡停在轨的左边，左边不再空出同样宽的一条。
                XCTAssertLessThan(
                    leftMargin,
                    28,
                    "模式轨打开后，介绍卡应靠近窗口左边，左 \(leftMargin) 介绍卡 \(compactHero.frame) 窗口 \(frame)"
                )
                XCTAssertGreaterThan(
                    rightMargin,
                    leftMargin + 40,
                    "模式轨打开后，介绍卡右侧应留给状态轨，左 \(leftMargin) 右 \(rightMargin) 介绍卡 \(compactHero.frame)"
                )
                // 介绍卡右边缘要停在模式轨左侧，不能伸进状态轨。
                XCTAssertLessThanOrEqual(
                    compactHero.frame.maxX,
                    modeRail.frame.minX + 1,
                    "介绍卡不应伸进右侧模式轨，介绍卡 \(compactHero.frame) 轨 \(modeRail.frame)"
                )
            }
        }

        // 更多操作必须留在模式栏或右侧状态轨，不能掉到内容区；最后一个模式也不能画出窗口。
        let more = app.buttons["更多操作"]
        let modeRail = measuredElement(app, identifier: "kown.modeRail")
        XCTAssertTrue(more.waitForExistence(timeout: 4), "应保留更多操作") // pragma: allowlist secret
        if modeRail.exists {
            XCTAssertGreaterThan(more.frame.minX, frame.midX, "更多操作应停在右侧状态轨，当前 \(more.frame)")
        } else {
            XCTAssertLessThan(more.frame.minY, 160, "更多操作应留在顶部模式栏，当前 \(more.frame)")
        }
        XCTAssertLessThanOrEqual(more.frame.maxX, frame.maxX + 1, "更多操作不应画出窗口")

        var translate = modeButton(app, label: "翻译", frame: frame)
        // 窄对话列放不下全部模式时，模式条只画出当前这一页。向左拖或点更多模式，直到翻译露出来。
        // 右侧状态轨会把七个模式全部竖排，不用翻页。
        var modePages = 0
        while !modeRail.exists && (!translate.exists || translate.frame.maxX > more.frame.minX) && modePages < 6 {
            let moreModes = app.buttons["更多模式"]
            if moreModes.exists && moreModes.isHittable {
                moreModes.tap()
            } else {
                let dragStart = more.coordinate(withNormalizedOffset: CGVector(dx: -1.2, dy: 0.5))
                let dragEnd = more.coordinate(withNormalizedOffset: CGVector(dx: -4.5, dy: 0.5))
                dragStart.press(forDuration: 0.05, thenDragTo: dragEnd)
            }
            modePages += 1
            translate = modeButton(app, label: "翻译", frame: frame)
            _ = translate.waitForExistence(timeout: 1)
        }
        XCTAssertTrue(translate.waitForExistence(timeout: 3), "模式栏应能露出翻译") // pragma: allowlist secret
        XCTAssertGreaterThanOrEqual(translate.frame.minX, frame.minX - 1, "翻译不应画出窗口左侧")
        if modeRail.exists {
            // 竖排时翻译在更多操作上方，两者都停在右侧状态轨里。
            XCTAssertLessThanOrEqual(
                translate.frame.maxY,
                more.frame.minY + 1,
                "翻译应停在更多操作上方，翻译 \(translate.frame) 更多 \(more.frame)"
            )
            XCTAssertGreaterThan(translate.frame.minX, frame.midX, "翻译应停在窗口右侧，当前 \(translate.frame)")
        } else {
            XCTAssertLessThanOrEqual(
                translate.frame.maxX,
                more.frame.minX + 1,
                "翻译应能完整停在更多操作左侧，翻译 \(translate.frame) 更多 \(more.frame)"
            )
        }
        let composeInBar = app.buttons["kown.newConversation"]
        if composeInBar.waitForExistence(timeout: 2) {
            if modeRail.exists {
                XCTAssertLessThanOrEqual(
                    more.frame.maxY,
                    composeInBar.frame.minY + 1,
                    "更多操作不应压住新建会话，更多 \(more.frame) 新建 \(composeInBar.frame)"
                )
            } else {
                XCTAssertLessThanOrEqual(
                    more.frame.maxX,
                    composeInBar.frame.minX + 1,
                    "更多操作不应压住新建会话，更多 \(more.frame) 新建 \(composeInBar.frame)"
                )
            }
        }

        // 空会话页的示例提问必须留在窗口内。窄分栏里长句子以前会画出右边缘。
        let sample = app.buttons["帮我头脑风暴一个面向开发者的副业产品,列 5 个方向并各给一句话理由"]
        if sample.waitForExistence(timeout: 2) {
            XCTAssertLessThanOrEqual(
                sample.frame.maxX,
                frame.maxX + 1,
                "示例提问不应画出窗口，当前 \(sample.frame) 窗口 \(frame)"
            )
            XCTAssertGreaterThanOrEqual(
                sample.frame.minX,
                frame.minX - 1,
                "示例提问不应画出窗口左侧，当前 \(sample.frame) 窗口 \(frame)"
            )
            // 模式栏底色和示例提问共用左右边距。底色铺满整列时，外屏横屏会比下面的卡片宽出一截。
            let alignedModeBar = measuredElement(app, identifier: "kown.modeBar")
            if alignedModeBar.waitForExistence(timeout: 2) {
                XCTAssertEqual(
                    alignedModeBar.frame.minX,
                    sample.frame.minX,
                    accuracy: 6,
                    "模式栏左边缘应对齐示例提问，模式栏 \(alignedModeBar.frame) 提问 \(sample.frame)"
                )
                XCTAssertEqual(
                    alignedModeBar.frame.maxX,
                    sample.frame.maxX,
                    accuracy: 6,
                    "模式栏右边缘应对齐示例提问，模式栏 \(alignedModeBar.frame) 提问 \(sample.frame)"
                )
            }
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
            // 输入坞从提示条就开始，示例提问要整颗停在坞的上沿，不能只避开输入框。
            let dock = app.descendants(matching: .any)["kown.composerDock"]
            if dock.waitForExistence(timeout: 2), sample.frame.minY < dock.frame.minY {
                XCTAssertLessThanOrEqual(
                    sample.frame.maxY,
                    dock.frame.minY + 1,
                    "示例提问不应被输入坞盖住，提问 \(sample.frame) 输入坞 \(dock.frame)"
                )
            }
            // 外屏横屏更矮，示例提问必须整颗露在输入框上方，不能只在辅助功能树里存在。
            if frame.height < 520 {
                let promptField = app.textFields["kown.prompt"]
                let promptEditor = app.textViews["kown.prompt"]
                let prompt = promptField.exists ? promptField : promptEditor
                XCTAssertTrue(prompt.waitForExistence(timeout: 2), "矮窗口应露出问题输入框") // pragma: allowlist secret
                // 矮窗口示例提问上下收到 6 点，实测高度大约 26 点。再按 28 点卡，横屏会被误判成不可点。
                XCTAssertGreaterThanOrEqual(sample.frame.height, 26, "示例提问应保持可点高度，当前 \(sample.frame)")
                XCTAssertLessThan(
                    sample.frame.maxY,
                    prompt.frame.minY + 1,
                    "外屏横屏示例提问应停在输入框上方，提问 \(sample.frame) 输入框 \(prompt.frame)"
                )
                XCTAssertGreaterThanOrEqual(sample.frame.minY, frame.minY - 1, "示例提问不应画出窗口顶部")
            }
            // 外屏横屏的系统状态列只占一侧。另一侧回到普通边距，不再为了左右一样宽把空边补齐。
            if frame.width > frame.height, frame.width < 800 {
                let leftMargin = sample.frame.minX - frame.minX
                let rightMargin = frame.maxX - sample.frame.maxX
                XCTAssertLessThan(
                    min(leftMargin, rightMargin),
                    28,
                    "外屏横屏空着的一侧应回到普通边距，左 \(leftMargin) 右 \(rightMargin) 提问 \(sample.frame) 窗口 \(frame)"
                )
                XCTAssertGreaterThan(
                    max(leftMargin, rightMargin),
                    min(leftMargin, rightMargin) + 20,
                    "外屏横屏应只让开状态列那一侧，左 \(leftMargin) 右 \(rightMargin) 提问 \(sample.frame)"
                )
                XCTAssertGreaterThanOrEqual(leftMargin, 8, "外屏横屏提问不应贴住窗口左边，提问 \(sample.frame)")
                XCTAssertGreaterThanOrEqual(rightMargin, 8, "外屏横屏提问不应贴住窗口右边，提问 \(sample.frame)")
                XCTAssertEqual(
                    send.frame.maxX,
                    sample.frame.maxX,
                    accuracy: 3,
                    "外屏横屏发送按钮右边缘应对齐示例提问，发送 \(send.frame) 提问 \(sample.frame)"
                )
            }
        }

        // 横屏新建按钮要让开右上角状态图标，不能贴到窗口右缘。
        if frame.width > frame.height {
            let compose = app.buttons["kown.newConversation"].exists
                ? app.buttons["kown.newConversation"]
                : app.buttons["新建会话"]
            XCTAssertTrue(compose.waitForExistence(timeout: 2), "横屏应露出新建会话") // pragma: allowlist secret
            // 外屏横屏的新建停在标题下面的模式栏里，顶边大约 57 点。内屏横屏的顶栏更高，按钮会再往下一点。
            // 两种横屏都要完整留在窗口内，并且让开左右边缘。
            XCTAssertGreaterThanOrEqual(
                compose.frame.minY,
                frame.minY + 44,
                "新建会话应停在标题下方，当前 \(compose.frame) 窗口 \(frame)"
            )
            XCTAssertGreaterThanOrEqual(
                compose.frame.minX,
                frame.minX + 8,
                "新建会话不应贴住窗口左边，当前 \(compose.frame) 窗口 \(frame)"
            )
            XCTAssertLessThanOrEqual(
                compose.frame.maxX,
                frame.maxX - 8,
                "新建会话不应画出窗口，当前 \(compose.frame) 窗口 \(frame)"
            )
            XCTAssertGreaterThanOrEqual(compose.frame.height, 40, "新建按钮点击高度应接近 44 点")
        }

        // 模式按钮要么完整显示文字，要么收成图标，不能停在被挤扁的中间宽度。
        let direct = app.buttons["直接"].firstMatch
        if direct.waitForExistence(timeout: 2) {
            XCTAssertTrue( // pragma: allowlist secret
                direct.frame.width >= 52 || direct.frame.width <= 44,
                "模式按钮不应把文字挤成半截，当前 \(direct.frame)"
            )
            XCTAssertGreaterThanOrEqual(direct.frame.height, 36, "模式按钮点击高度应接近 40 点，当前 \(direct.frame)")
        }

        // 空会话页已经露出来的场景芯片和「快速开始」，底边要停在输入坞上方，不能只剩半截。
        assertEmptyStateControlsClearComposer(app)

        // 窄对话列里工具条会横滑。滑到尽头后，「更多」必须停在发送按钮左侧，点它不能点到发送。
        let moreTools = app.buttons["更多工具"]
        let sendButton = app.buttons["发送"]
        if moreTools.waitForExistence(timeout: 2), sendButton.exists {
            if moreTools.frame.maxX > sendButton.frame.minX {
                let toolStart = sendButton.coordinate(withNormalizedOffset: CGVector(dx: -1.4, dy: 0.5))
                let toolEnd = sendButton.coordinate(withNormalizedOffset: CGVector(dx: -4.2, dy: 0.5))
                toolStart.press(forDuration: 0.05, thenDragTo: toolEnd)
            }
            XCTAssertLessThanOrEqual(
                moreTools.frame.maxX,
                sendButton.frame.minX + 1,
                "更多工具不应压住发送，更多 \(moreTools.frame) 发送 \(sendButton.frame)"
            )
        }

        // 外屏横屏的更多操作是可滚动列表，导出项要能滚进窗口。
        if frame.height > 0 && frame.height < 520 {
            more.tap()
            let export = app.buttons["导出为 Markdown"]
            // 导出在列表里。对整个窗口上滑不会带动这张矮窗口列表，要滑列表本身。
            let identifiedList = app.descendants(matching: .any)["kown.sessionActionsList"]
            let actionsList = identifiedList.exists ? identifiedList : (app.collectionViews.firstMatch.exists ? app.collectionViews.firstMatch : app.tables.firstMatch)
            if !export.waitForExistence(timeout: 1) {
                _ = actionsList.waitForExistence(timeout: 2)
            }
            // 系统上滑一次只滚一小段。导出刚露进辅助功能树时，底边可能还在窗口外，要继续滚到整行都在窗口里。
            var exportScrolls = 0
            while exportScrolls < 6 {
                let exportInsideWindow = export.exists
                    && export.frame.maxY <= frame.maxY + 1
                    && export.frame.minY > frame.minY
                if exportInsideWindow { break }
                if actionsList.exists {
                    let start = actionsList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.86))
                    let end = actionsList.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18))
                    start.press(forDuration: 0.05, thenDragTo: end)
                } else {
                    app.swipeUp()
                }
                exportScrolls += 1
                _ = export.waitForExistence(timeout: 0.6)
            }
            XCTAssertTrue(export.waitForExistence(timeout: 3), "矮窗口更多操作应能滚到导出") // pragma: allowlist secret
            XCTAssertLessThanOrEqual(export.frame.maxY, frame.maxY + 1, "导出项应停在窗口内，当前 \(export.frame)")
            XCTAssertGreaterThan(export.frame.minY, frame.minY, "导出项应留在窗口内，当前 \(export.frame)")
            // 滚到导出后，关闭按钮也要留在顶部，不能跟着列表滚走。
            let done = app.buttons["完成"]
            XCTAssertTrue(done.waitForExistence(timeout: 2), "滚到导出后仍应看到完成") // pragma: allowlist secret
            XCTAssertLessThan(done.frame.minY, 90, "完成应留在列表顶部，当前 \(done.frame)")
            XCTAssertTrue(done.isHittable, "完成按钮应能点到") // pragma: allowlist secret
            done.tap()
        }
    }

    /// 分栏大屏切换会话时，模式选择继续停在窗口右侧，顶部不再回到模式栏。
    func testSplitConversationSwitchKeepsModeRailOnTheRight() throws {
        let app = XCUIApplication()
        app.launch()
        dismissLaunchChrome(app)

        let frame = app.windows.firstMatch.frame
        let split = app.descendants(matching: .any)["kown.layout.split"]
        // 窄窗口仍走紧凑壳。这条只检查大屏分栏，紧凑壳的右侧轨由启动用例覆盖。
        guard frame.width >= 600, frame.height >= 500, split.waitForExistence(timeout: 4) else {
            throw XCTSkip("当前窗口不是分栏大屏，当前 \(frame.size)")
        }

        let rail = measuredElement(app, identifier: "kown.modeRail")
        XCTAssertTrue(rail.waitForExistence(timeout: 4), "分栏大屏应露出右侧模式轨") // pragma: allowlist secret
        assertModeRailStaysOnTheRight(rail, frame: frame, app: app)

        let cards = app.descendants(matching: .any).matching(identifier: "kown.sidebar.conversation")
        XCTAssertGreaterThan(cards.count, 0, "分栏侧栏应有可切换的会话")
        // 标题标识同时落在收起侧栏按钮和标题文字上。只读标题文字，避免一次匹配到两个元素。
        let firstTitle = app.staticTexts["kown.splitTitle"]
        let titleBefore = firstTitle.label
        // 点第二张会话。只有一张时点第一张，确认切换动作本身不会把模式轨收回顶部。
        let targetIndex = cards.count > 1 ? 1 : 0
        cards.element(boundBy: targetIndex).tap()
        XCTAssertTrue(rail.waitForExistence(timeout: 3), "切换会话后右侧模式轨应仍在") // pragma: allowlist secret
        assertModeRailStaysOnTheRight(rail, frame: app.windows.firstMatch.frame, app: app)
        if cards.count > 1 {
            XCTAssertTrue(firstTitle.waitForExistence(timeout: 3), "切换后对话列应仍有标题") // pragma: allowlist secret
            XCTAssertNotEqual(firstTitle.label, "", "切换后标题不应空白，切换前 \(titleBefore)")
        }

        // 再切回另一张，模式轨仍停在右侧。
        if cards.count > 2 {
            cards.element(boundBy: 0).tap()
            XCTAssertTrue(rail.waitForExistence(timeout: 3), "再次切换会话后右侧模式轨应仍在") // pragma: allowlist secret
            assertModeRailStaysOnTheRight(rail, frame: app.windows.firstMatch.frame, app: app)
        }
    }

    /// 分栏模式轨要低于当前方向的状态图标，同时不要沿用外屏竖屏那条偏低的起点。
    private func assertSplitModeRailClearsStatusIcons(_ rail: XCUIElement, frame: CGRect) {
        if frame.height >= frame.width {
            // 内屏竖屏圆点大约停在 65 点。轨顶落在顶栏一带，右侧不会空到介绍卡才开始。
            XCTAssertGreaterThanOrEqual(
                rail.frame.minY,
                72,
                "分栏竖屏模式轨应停在顶部 Wi-Fi 下面，轨 \(rail.frame)"
            )
            XCTAssertLessThanOrEqual(
                rail.frame.minY,
                128,
                "分栏竖屏模式轨应靠近顶栏，轨 \(rail.frame)"
            )
        } else {
            // 内屏横屏圆点大约停在 97 点。轨顶低于圆点，并停在搜索框这一带。
            XCTAssertGreaterThanOrEqual(
                rail.frame.minY,
                100,
                "分栏横屏模式轨应停在右侧 Wi-Fi 下面，轨 \(rail.frame)"
            )
            XCTAssertLessThanOrEqual(
                rail.frame.minY,
                148,
                "分栏横屏模式轨应靠近搜索框，轨 \(rail.frame)"
            )
        }
    }

    /// 模式轨在窗口右半边，并且更多、新建也跟着停在轨里。
    private func assertModeRailStaysOnTheRight(_ rail: XCUIElement, frame: CGRect, app: XCUIApplication) {
        XCTAssertFalse(app.descendants(matching: .any)["kown.modeBar"].exists, "分栏切换会话时不应再出现顶部模式栏")
        XCTAssertGreaterThan(rail.frame.minX, frame.midX, "模式轨应停在窗口右侧，轨 \(rail.frame) 窗口 \(frame)")
        XCTAssertLessThanOrEqual(rail.frame.maxX, frame.maxX + 1, "模式轨不应画出窗口，轨 \(rail.frame) 窗口 \(frame)")
        // 切换会话后，轨顶仍停在当前方向的状态图标下面。
        assertSplitModeRailClearsStatusIcons(rail, frame: frame)
        let more = app.buttons["更多操作"]
        let compose = app.buttons["kown.newConversation"]
        XCTAssertTrue(more.waitForExistence(timeout: 2), "右侧模式轨应保留更多操作") // pragma: allowlist secret
        XCTAssertTrue(compose.waitForExistence(timeout: 2), "右侧模式轨应保留新建会话") // pragma: allowlist secret
        XCTAssertGreaterThan(more.frame.minX, frame.midX, "更多操作应停在右侧模式轨，当前 \(more.frame)")
        XCTAssertGreaterThan(compose.frame.minX, frame.midX, "新建会话应停在右侧模式轨，当前 \(compose.frame)")
    }

    /// 外屏横屏切到翻译后，模型条和语言选项会抬高输入坞。示例提问仍要留在输入坞上方，不能只剩标题。
    func testTranslateComposerKeepsSamplePromptsVisible() throws {
        let app = XCUIApplication()
        app.launch()
        dismissLaunchChrome(app)

        var frame = app.windows.firstMatch.frame
        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original == .unknown ? .portrait : original }
        // 竖屏窗口高于 520 时，先转到横屏再检查。普通 iPhone 横屏也会低于这条线，第二条示例提问不能被输入坞挡住。
        if frame.height >= 520 {
            device.orientation = .landscapeLeft
            let landscapeReady = expectation(for: NSPredicate { _, _ in
                let next = app.windows.firstMatch.frame
                return next.width > next.height && next.height > 0
            }, evaluatedWith: app)
            _ = XCTWaiter.wait(for: [landscapeReady], timeout: 4)
            frame = app.windows.firstMatch.frame
        }
        // 转不过去的窗口继续跳过。更高的窗口本来就放得下介绍卡和示例提问。
        guard frame.height > 0 && frame.height < 520 else { return }

        let translate = modeButton(app, label: "翻译", frame: frame)
        XCTAssertTrue(translate.waitForExistence(timeout: 4), "模式栏应能切到翻译") // pragma: allowlist secret
        translate.tap()

        let sample = app.buttons["把这段产品介绍翻译成地道英文"]
        XCTAssertTrue(sample.waitForExistence(timeout: 4), "翻译模式首屏应露出示例提问") // pragma: allowlist secret
        let dock = app.descendants(matching: .any)["kown.composerDock"]
        XCTAssertTrue(dock.waitForExistence(timeout: 3), "翻译模式应保留输入坞") // pragma: allowlist secret
        XCTAssertLessThanOrEqual(
            sample.frame.maxY,
            dock.frame.minY + 1,
            "翻译模式示例提问应停在输入坞上方，提问 \(sample.frame) 输入坞 \(dock.frame)"
        )
        // 横屏示例提问收紧后大约 26 点高。这里确认整颗还在，避免被压成一条线。
        XCTAssertGreaterThanOrEqual(sample.frame.height, 26, "示例提问应保持可点高度，当前 \(sample.frame)")
        // 翻译模式输入坞更高。第二条示例也要整颗露出来，不能只剩被模型条切掉的一半。
        let secondSample = app.buttons["Translate this paragraph into natural Simplified Chinese"]
        XCTAssertTrue(secondSample.waitForExistence(timeout: 3), "翻译模式首屏应露出第二条示例提问") // pragma: allowlist secret
        XCTAssertLessThanOrEqual(
            secondSample.frame.maxY,
            dock.frame.minY + 1,
            "翻译模式第二条示例提问应停在输入坞上方，提问 \(secondSample.frame) 输入坞 \(dock.frame)"
        )
        XCTAssertGreaterThanOrEqual(secondSample.frame.height, 26, "第二条示例提问应保持可点高度，当前 \(secondSample.frame)")

        // 点示例提问会弹出键盘。外屏横屏的键盘会浮在输入框上，问题框和发送按钮都要停在键盘上方。
        sample.tap()
        let keyboard = app.keyboards.firstMatch
        XCTAssertTrue(keyboard.waitForExistence(timeout: 4), "点示例提问后应弹出键盘") // pragma: allowlist secret
        let promptField = app.textFields["kown.prompt"]
        let promptEditor = app.textViews["kown.prompt"]
        let prompt = promptField.exists ? promptField : promptEditor
        XCTAssertTrue(prompt.waitForExistence(timeout: 3), "键盘弹出后仍应看到问题输入框") // pragma: allowlist secret
        XCTAssertLessThanOrEqual(
            prompt.frame.maxY,
            keyboard.frame.minY + 1,
            "键盘弹出后问题框应停在键盘上方，输入框 \(prompt.frame) 键盘 \(keyboard.frame)"
        )
        let send = app.buttons["发送"]
        XCTAssertTrue(send.waitForExistence(timeout: 2), "键盘弹出后应保留发送按钮") // pragma: allowlist secret
        XCTAssertLessThanOrEqual(
            send.frame.maxY,
            keyboard.frame.minY + 1,
            "键盘弹出后发送按钮应停在键盘上方，发送 \(send.frame) 键盘 \(keyboard.frame)"
        )
    }

    /// 会话列表里每张卡片都叫同一个标识。留下高度够的那几张，再取最上面一张。
    private func topmostCard(_ app: XCUIApplication, identifier: String) -> XCUIElement {
        let query = app.descendants(matching: .any).matching(identifier: identifier)
        var best = query.firstMatch
        var bestY = CGFloat.greatestFiniteMagnitude
        for index in 0..<query.count {
            let candidate = query.element(boundBy: index)
            guard candidate.frame.height >= 40 else { continue }
            if candidate.frame.minY < bestY {
                best = candidate
                bestY = candidate.frame.minY
            }
        }
        return best
    }

    /// 同一个标识有时会落到子控件上。取面积最大的那个，量到的才是整条搜索框、模式栏或卡片。
    private func measuredElement(_ app: XCUIApplication, identifier: String) -> XCUIElement {
        let query = app.descendants(matching: .any).matching(identifier: identifier)
        let count = query.count
        guard count > 1 else { return query.firstMatch }
        var best = query.element(boundBy: 0)
        var bestArea = best.frame.width * best.frame.height
        for index in 1..<count {
            let candidate = query.element(boundBy: index)
            let area = candidate.frame.width * candidate.frame.height
            if area > bestArea {
                best = candidate
                bestArea = area
            }
        }
        return best
    }

    /// 已经进入首屏的场景芯片和快速开始，不能被输入坞切掉下半截。
    /// 整颗还在输入坞下面的控件可以继续滚动查看，不算切开。
    private func assertEmptyStateControlsClearComposer(_ app: XCUIApplication) {
        let dock = app.descendants(matching: .any)["kown.composerDock"]
        guard dock.waitForExistence(timeout: 2) else { return }
        let frame = app.windows.firstMatch.frame
        let chipLabels = ["代码审查", "写作润色", "头脑风暴", "学习讲解", "决策分析", "翻译"]
        for label in chipLabels {
            guard let chip = scenarioChip(app, label: label, frame: frame) else { continue }
            assertControlClearOfDock(chip, dock: dock, name: label)
        }
        // 已经露出来的示例提问也要整颗停在输入坞上方，外屏横屏不能只剩半截胶囊。
        let promptLabels = [
            "帮我头脑风暴一个面向开发者的副业产品,列 5 个方向并各给一句话理由",
            "对比 PostgreSQL、MongoDB、SQLite 在中小型项目里的取舍",
            "用 Swift 写一个带重试和超时的异步网络请求封装",
            "我想三个月内提升英语口语,请给一份可执行的周计划",
            "评审这段产品文案,指出问题并给出改写版本",
            "解释一下 Swift 的 async/await 和 GCD 有什么区别",
            "帮我把这段需求拆成可执行的开发任务清单",
            "写一个 Python 脚本,批量重命名目录下的图片文件",
            "帮我润色这封求职邮件,语气专业且简洁",
            "把这段产品介绍翻译成地道英文",
            "Translate this paragraph into natural Simplified Chinese",
            "帮我把这封邮件翻成日语,语气礼貌得体",
            "润色这段中文,让它更流畅自然(开启润色)"
        ]
        for label in promptLabels {
            let prompt = app.buttons[label]
            if prompt.exists {
                assertControlClearOfDock(prompt, dock: dock, name: label)
            }
        }
        // 场景模板标题露出来时，底边也要停在输入坞上方，外屏横屏辩论不能只剩半截标题。
        let scenarioTitle = app.staticTexts["场景模板"]
        if scenarioTitle.exists {
            assertControlClearOfDock(scenarioTitle, dock: dock, name: "场景模板")
        }
        let quickStart = app.staticTexts["快速开始"]
        if quickStart.exists {
            assertControlClearOfDock(quickStart, dock: dock, name: "快速开始")
        }
        // 快速开始标题下面的第一条提示也要整行露出，不能只剩被输入坞切掉的一半。
        let firstTip = app.staticTexts["直接描述目标、背景和你希望比较的标准"]
        if firstTip.exists {
            assertControlClearOfDock(firstTip, dock: dock, name: "快速开始第一条提示")
        }
        // 模型状态卡露出来时，标题也不能被模型条切掉。
        let providerSummary = app.staticTexts["模型未就绪"]
        if providerSummary.exists {
            assertControlClearOfDock(providerSummary, dock: dock, name: "模型未就绪")
        }
        // 模型状态说明折行后，最后一行也不能被输入坞切掉。
        let providerHint = app.staticTexts["先启用一个模型再开始"]
        if providerHint.exists {
            assertControlClearOfDock(providerHint, dock: dock, name: "模型状态说明")
        }
        // 结构化空会话的校验行要整行停在模型条上方。
        let schemaStatus = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Schema 合法")).firstMatch
        if schemaStatus.exists {
            assertControlClearOfDock(schemaStatus, dock: dock, name: "Schema 校验")
        }
    }

    /// 控件顶边已经进到输入坞上方时，底边也必须停在坞的上沿，避免只露出一半。
    private func assertControlClearOfDock(_ element: XCUIElement, dock: XCUIElement, name: String) {
        guard element.frame.minY < dock.frame.minY - 1 else { return }
        XCTAssertLessThanOrEqual(
            element.frame.maxY,
            dock.frame.minY + 1,
            "\(name) 不应被输入坞切开，控件 \(element.frame) 输入坞 \(dock.frame)"
        )
    }

    /// 场景芯片停在对话列里。同名的模式按钮在顶部栏或右侧轨，这里要排除掉。
    private func scenarioChip(_ app: XCUIApplication, label: String, frame: CGRect) -> XCUIElement? {
        let matches = app.buttons.matching(NSPredicate(format: "label == %@", label))
        for index in 0..<matches.count {
            let button = matches.element(boundBy: index)
            guard button.exists else { continue }
            let inTrailingRail = button.frame.minX > frame.midX && button.frame.width <= 48
            let inTopBar = button.frame.maxY < 180 && button.frame.minX < frame.midX
            if !inTrailingRail && !inTopBar && button.frame.width > 48 {
                return button
            }
        }
        return nil
    }

    /// 模式按钮和场景模板可能同名。只取模式栏高度里的那一个，避免点到下面的场景芯片。
    private func modeButton(_ app: XCUIApplication, label: String, frame: CGRect) -> XCUIElement {
        let matches = app.buttons.matching(NSPredicate(format: "label == %@", label))
        for index in 0..<matches.count {
            let button = matches.element(boundBy: index)
            // 顶部模式栏里的按钮靠上。右侧状态轨里的按钮靠右，而且会排到 170 点下面。
            let inTopBar = button.frame.minY < 170
            let inTrailingRail = button.frame.minX > frame.midX
            if button.exists && (inTopBar || inTrailingRail) && button.frame.maxX <= frame.maxX + 1 {
                return button
            }
        }
        return app.buttons[label].firstMatch
    }

    /// 普通 iPhone 横屏议会和辩论会留下介绍卡时，最后一条示例提问会被输入坞切开。
    /// 转到横屏后，已经露出来的提问必须整颗停在输入坞上方。
    func testLandscapeCouncilAndDebateKeepSamplePromptsAboveDock() throws {
        let app = XCUIApplication()
        app.launch()
        dismissLaunchChrome(app)

        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original == .unknown ? .portrait : original }

        var frame = app.windows.firstMatch.frame
        // 竖屏窗口偏高时先转到横屏。已经是横屏的窗口直接检查。
        if frame.height >= frame.width {
            device.orientation = .landscapeLeft
            let landscapeReady = expectation(for: NSPredicate { _, _ in
                let next = app.windows.firstMatch.frame
                return next.width > next.height && next.height > 0
            }, evaluatedWith: app)
            _ = XCTWaiter.wait(for: [landscapeReady], timeout: 4)
            frame = app.windows.firstMatch.frame
        }
        // 转不过去，或窗口仍然很高时，这条矮横屏规则不适用。
        guard frame.width > frame.height, frame.height > 0, frame.height < 520 else { return }

        let dock = app.descendants(matching: .any)["kown.composerDock"]
        XCTAssertTrue(dock.waitForExistence(timeout: 3), "横屏应保留输入坞") // pragma: allowlist secret

        // 议会有五条提问。横屏介绍卡收起后，露出来的每一条都要整颗停在输入坞上方。
        let council = modeButton(app, label: "议会", frame: frame)
        XCTAssertTrue(council.waitForExistence(timeout: 4), "横屏应能切到议会") // pragma: allowlist secret
        council.tap()
        let councilPrompt = app.buttons["我想三个月内提升英语口语,请给一份可执行的周计划"]
        XCTAssertTrue(councilPrompt.waitForExistence(timeout: 4), "横屏议会应露出靠后的示例提问") // pragma: allowlist secret
        assertControlClearOfDock(councilPrompt, dock: dock, name: "横屏议会示例提问")

        // 辩论的最后一条提问同样不能只剩被输入坞切掉的一半。
        let debate = modeButton(app, label: "辩论", frame: frame)
        XCTAssertTrue(debate.waitForExistence(timeout: 4), "横屏应能切到辩论") // pragma: allowlist secret
        debate.tap()
        let debatePrompt = app.buttons["辩一辩:AI 编程助手会让初级工程师更强还是更弱"]
        XCTAssertTrue(debatePrompt.waitForExistence(timeout: 4), "横屏辩论应露出最后一条示例提问") // pragma: allowlist secret
        assertControlClearOfDock(debatePrompt, dock: dock, name: "横屏辩论示例提问")

        // 结构化校验行要整行停在模型条上方。普通 iPhone 横屏以前会把它整行藏到输入坞下面。
        var structured = modeButton(app, label: "结构化", frame: frame)
        var structuredPages = 0
        while (!structured.exists || !structured.isHittable) && structuredPages < 4 {
            let moreModes = app.buttons["更多模式"]
            guard moreModes.exists else { break }
            moreModes.tap()
            structuredPages += 1
            structured = modeButton(app, label: "结构化", frame: app.windows.firstMatch.frame)
        }
        XCTAssertTrue(structured.waitForExistence(timeout: 4), "横屏应能切到结构化") // pragma: allowlist secret
        structured.tap()
        let schemaStatus = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Schema 合法")).firstMatch
        XCTAssertTrue(schemaStatus.waitForExistence(timeout: 4), "横屏结构化应露出 Schema 校验行") // pragma: allowlist secret
        XCTAssertLessThanOrEqual(
            schemaStatus.frame.maxY,
            dock.frame.minY + 1,
            "横屏结构化校验行应停在输入坞上方，校验 \(schemaStatus.frame) 输入坞 \(dock.frame)"
        )
    }

    /// 外屏从横屏转回竖屏后，模式、示例提问和发送按钮都要回到窗口内。
    func testRotationKeepsComposerAndSamplesInsideWindow() throws {
        let app = XCUIApplication()
        app.launch()
        dismissLaunchChrome(app)

        let device = XCUIDevice.shared
        let original = device.orientation
        defer { device.orientation = original == .unknown ? .portrait : original }

        // 先横屏再转回竖屏。Duo 外屏以前会把横屏宽度留在竖屏上，内容被裁到窗口左边。
        device.orientation = .landscapeLeft
        let landscapeReady = expectation(for: NSPredicate { _, _ in
            app.windows.firstMatch.frame.width > app.windows.firstMatch.frame.height
        }, evaluatedWith: app)
        _ = XCTWaiter.wait(for: [landscapeReady], timeout: 4)

        device.orientation = .portrait
        let portraitReady = expectation(for: NSPredicate { _, _ in
            let frame = app.windows.firstMatch.frame
            return frame.height > frame.width && frame.width > 0
        }, evaluatedWith: app)
        let portraitWait = XCTWaiter.wait(for: [portraitReady], timeout: 4)
        let frame = app.windows.firstMatch.frame
        // 有的模拟器不允许旋转。窗口没转过来时，只确认当前内容仍在窗口内。
        if portraitWait != .completed {
            XCTAssertGreaterThan(frame.width, 0, "旋转后仍应读到窗口尺寸")
        }

        let council = app.buttons["议会"].firstMatch
        XCTAssertTrue(council.waitForExistence(timeout: 4), "旋转后应仍能看到议会模式") // pragma: allowlist secret
        XCTAssertGreaterThanOrEqual(council.frame.minX, frame.minX - 1, "旋转后议会模式不应画出窗口左侧，当前 \(council.frame)")
        XCTAssertLessThanOrEqual(council.frame.maxX, frame.maxX + 1, "旋转后议会模式不应画出窗口右侧，当前 \(council.frame)")

        let sample = app.buttons["帮我头脑风暴一个面向开发者的副业产品,列 5 个方向并各给一句话理由"]
        if sample.waitForExistence(timeout: 3) {
            XCTAssertGreaterThanOrEqual(sample.frame.minX, frame.minX - 1, "旋转后示例提问不应画出窗口左侧，当前 \(sample.frame)")
            XCTAssertLessThanOrEqual(sample.frame.maxX, frame.maxX + 1, "旋转后示例提问不应画出窗口右侧，当前 \(sample.frame)")
        }

        // 紧凑壳标题在旋转后仍应对齐内容列正中，和下面的介绍卡落在同一条中线上。
        let compactTitle = measuredElement(app, identifier: "kown.compactTitle")
        let rotatedHero = measuredElement(app, identifier: "kown.emptyState.hero")
        if compactTitle.waitForExistence(timeout: 2), rotatedHero.waitForExistence(timeout: 2) {
            XCTAssertEqual(
                compactTitle.frame.midX,
                rotatedHero.frame.midX,
                accuracy: 8,
                "旋转后标题应落在介绍卡正中，标题 \(compactTitle.frame) 介绍卡 \(rotatedHero.frame)"
            )
        }

        let send = app.buttons["发送"]
        XCTAssertTrue(send.waitForExistence(timeout: 3), "旋转后应保留发送按钮") // pragma: allowlist secret
        XCTAssertGreaterThanOrEqual(send.frame.minX, frame.minX - 1, "旋转后发送按钮不应画出窗口左侧，当前 \(send.frame)")
        XCTAssertLessThanOrEqual(send.frame.maxX, frame.maxX + 1, "旋转后发送按钮不应画出窗口右侧，当前 \(send.frame)")
        XCTAssertTrue(send.isHittable, "旋转后发送按钮应能点到") // pragma: allowlist secret

        // 竖屏放不下七个模式时，露出来的模式图标不能压住更多和新建。
        // 横滑出去的模式按钮仍可能留在辅助功能树里，只检查当前能点到的那些。
        let more = app.buttons["更多操作"].firstMatch
        // 分栏侧栏也有「新建会话」。这里要量模式栏里的那一颗，右边缘才能和发送按钮对齐。
        let newConversation = app.buttons["kown.newConversation"].exists
            ? app.buttons["kown.newConversation"]
            : app.buttons["新建会话"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 2), "模式栏应保留更多操作") // pragma: allowlist secret
        XCTAssertTrue(newConversation.waitForExistence(timeout: 2), "模式栏应保留新建会话") // pragma: allowlist secret
        XCTAssertFalse(
            more.frame.intersects(newConversation.frame),
            "更多操作不应和新建会话重叠，更多 \(more.frame) 新建 \(newConversation.frame)"
        )
        for label in ["议会", "直接", "对比", "辩论", "结构化", "擂台", "翻译"] {
            let button = modeButton(app, label: label, frame: frame)
            guard button.exists, button.isHittable else { continue }
            XCTAssertFalse(
                button.frame.intersects(more.frame),
                "\(label) 不应和更多操作重叠，模式 \(button.frame) 更多 \(more.frame)"
            )
            XCTAssertFalse(
                button.frame.intersects(newConversation.frame),
                "\(label) 不应和新建会话重叠，模式 \(button.frame) 新建 \(newConversation.frame)"
            )
        }
        XCTAssertLessThanOrEqual(more.frame.maxX, frame.maxX + 1, "更多操作应留在窗口内，当前 \(more.frame)")
        XCTAssertLessThanOrEqual(newConversation.frame.maxX, frame.maxX + 1, "新建会话应留在窗口内，当前 \(newConversation.frame)")

        // 示例提问左右边缘对齐，不能一条长一条短。
        let firstSample = app.buttons["帮我头脑风暴一个面向开发者的副业产品,列 5 个方向并各给一句话理由"]
        let secondSample = app.buttons["对比 PostgreSQL、MongoDB、SQLite 在中小型项目里的取舍"]
        if firstSample.waitForExistence(timeout: 2), secondSample.exists {
            XCTAssertEqual(firstSample.frame.minX, secondSample.frame.minX, accuracy: 1.5, "示例提问左边缘应对齐")
            XCTAssertEqual(firstSample.frame.maxX, secondSample.frame.maxX, accuracy: 1.5, "示例提问右边缘应对齐")
            // 示例提问、发送按钮和新建会话的右边缘要落在同一条线上，不能一条宽一条窄。
            XCTAssertEqual(
                firstSample.frame.maxX,
                send.frame.maxX,
                accuracy: 3,
                "示例提问右边缘应对齐发送按钮，提问 \(firstSample.frame) 发送 \(send.frame)"
            )
            let rail = measuredElement(app, identifier: "kown.modeRail")
            if rail.exists {
                // 新建会话跟着模式轨停在右侧。发送按钮仍和示例提问对齐，主屏内容不被轨挤窄。
                XCTAssertGreaterThan(
                    newConversation.frame.minX,
                    send.frame.maxX,
                    "新建会话应停在发送按钮右侧的状态轨里，新建 \(newConversation.frame) 发送 \(send.frame)"
                )
                XCTAssertGreaterThan(
                    council.frame.minX,
                    firstSample.frame.maxX,
                    "议会模式应停在示例提问右侧的状态轨里，提问 \(firstSample.frame) 议会 \(council.frame)"
                )
            } else {
                XCTAssertEqual(
                    newConversation.frame.maxX,
                    send.frame.maxX,
                    accuracy: 3,
                    "新建会话右边缘应对齐发送按钮，新建 \(newConversation.frame) 发送 \(send.frame)"
                )
                XCTAssertEqual(
                    firstSample.frame.minX,
                    council.frame.minX,
                    accuracy: 8,
                    "示例提问左边缘应靠近模式按钮，提问 \(firstSample.frame) 议会 \(council.frame)"
                )
            }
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
                // 窄列加号菜单里，添加文件和 Workspace 都只应出现一次。
                XCTAssertEqual(
                    app.buttons.matching(NSPredicate(format: "label == %@", "添加文件")).count,
                    1,
                    "更多工具里添加文件应只出现一次"
                )
                XCTAssertEqual(
                    app.buttons.matching(NSPredicate(format: "label == %@", "选择 Workspace 文件夹")).count,
                    1,
                    "更多工具里 Workspace 入口应只出现一次"
                )
                // 菜单从输入坞向上展开。分栏时点侧栏上半，单栏时点标题附近，都避开菜单本身。
                let sidebar = app.descendants(matching: .any)["kown.sidebar"].firstMatch
                if sidebar.waitForExistence(timeout: 1) {
                    sidebar.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.18)).tap()
                } else {
                    app.coordinate(withNormalizedOffset: CGVector(dx: 0.50, dy: 0.16)).tap()
                }
                let workspaceItem = app.buttons["选择 Workspace 文件夹"]
                XCTAssertFalse(
                    workspaceItem.waitForExistence(timeout: 2),
                    "点空白后应关掉更多工具菜单，窗口 \(app.windows.firstMatch.frame) 菜单 \(workspaceItem.frame)"
                )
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
        // 菜单刚关掉时，第一次点击有时只收起菜单。键盘没出来就再点一次。
        if !app.keyboards.firstMatch.waitForExistence(timeout: 1) {
            prompt.tap()
        }
        prompt.typeText("先确认没有模型时不能发送")

        let reason = app.descendants(matching: .any)["kown.sendBlockedReason"]
        XCTAssertTrue( // pragma: allowlist secret
            reason.waitForExistence(timeout: 4),
            "没有启用模型时，输入问题后应说明发送被禁用的原因"
        )
        XCTAssertFalse(app.buttons["发送"].isEnabled, "没有模型时发送按钮应保持不可用")
    }

    /// 打开一条已有回答的会话后，轮次标题、用户称呼和时间都应是中文界面的写法。
    func testConversationPageShowsChineseTurnChrome() throws {
        let app = XCUIApplication()
        // 启动参数会写入一条固定会话。测完移到回收站，避免后面的空会话用例被这条记录占住。
        app.launchArguments.append("-kownUITestSeedChat")
        app.launch()
        dismissLaunchChrome(app)

        openSeededConversation(app)

        let user = app.descendants(matching: .any)["kown.turn.user"]
        XCTAssertTrue(user.waitForExistence(timeout: 6), "提问气泡应显示用户称呼") // pragma: allowlist secret
        XCTAssertEqual(user.label, "你", "提问气泡上的用户称呼应为「你」，当前 \(user.label)")
        XCTAssertFalse(app.staticTexts["You"].exists, "对话页不应再出现英文 You")
        XCTAssertFalse(app.staticTexts["Council"].exists, "对话页不应再出现英文 Council")
        XCTAssertTrue( // pragma: allowlist secret
            app.staticTexts["议会"].waitForExistence(timeout: 3),
            "议会会话的轮次卡片应显示中文标题"
        )

        let time = app.descendants(matching: .any)["kown.turn.time"]
        XCTAssertTrue(time.waitForExistence(timeout: 3), "提问气泡旁应显示时间") // pragma: allowlist secret
        let timeText = time.label
        XCTAssertNotNil(
            timeText.range(of: #"^\d{2}:\d{2}$"#, options: .regularExpression),
            "对话时间应为 24 小时的 HH:mm，当前 \(timeText)"
        )
        XCTAssertFalse(timeText.contains("PM") || timeText.contains("AM"), "对话时间不应带 AM/PM，当前 \(timeText)")

        // 回答卡片底部至少要能找到复制。窄列里它可能只显示图标，但辅助功能名称仍是「复制」。
        let copy = app.buttons["复制"]
        if !copy.waitForExistence(timeout: 3) {
            app.swipeUp()
        }
        XCTAssertTrue(copy.waitForExistence(timeout: 3), "回答卡片底部应露出复制操作") // pragma: allowlist secret
        // 窄列也要看见「复制」「保存」短标题。只剩图标时，保存会单独换行，不好和交付分开。
        if !app.staticTexts["保存"].waitForExistence(timeout: 2) {
            app.swipeUp()
        }
        XCTAssertTrue(app.staticTexts["复制"].waitForExistence(timeout: 3), "回答操作应显示「复制」短标题") // pragma: allowlist secret
        XCTAssertTrue(app.staticTexts["保存"].waitForExistence(timeout: 3), "回答操作应显示「保存」短标题") // pragma: allowlist secret

        removeSeededConversation(app)
    }

    /// 紧凑壳先打开会话列表；分栏壳直接点侧栏里的固定会话。
    private func openSeededConversation(_ app: XCUIApplication) {
        let title = "端到端对话页"
        if app.staticTexts[title].waitForExistence(timeout: 2) {
            app.staticTexts[title].tap()
            return
        }
        let list = app.buttons["会话列表"]
        XCTAssertTrue(list.waitForExistence(timeout: 4), "紧凑布局应能打开会话列表") // pragma: allowlist secret
        list.tap()
        let row = app.staticTexts[title]
        XCTAssertTrue(row.waitForExistence(timeout: 4), "会话列表应出现端到端对话页") // pragma: allowlist secret
        // 列表日期不应再是英文月份缩写。
        XCTAssertFalse(app.staticTexts["Dec 19"].exists, "会话列表日期不应再显示英文月份")
        row.tap()
    }

    /// 把测试会话移到回收站，后面的用例仍从空会话页开始。
    private func removeSeededConversation(_ app: XCUIApplication) {
        let title = "端到端对话页"
        if !app.staticTexts[title].exists {
            let list = app.buttons["会话列表"]
            if list.waitForExistence(timeout: 2) {
                list.tap()
            }
        }
        let more = app.buttons["\(title) 的更多操作"]
        guard more.waitForExistence(timeout: 3) else { return }
        more.tap()
        let trash = app.buttons["移到回收站"]
        if trash.waitForExistence(timeout: 2) {
            trash.tap()
        }
        let close = app.buttons["关闭"]
        if close.waitForExistence(timeout: 2) {
            close.tap()
        }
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

    /// 弹出软键盘后，标题仍在屏幕里，模式轨不压住时间和 Wi-Fi，对话区还留着能看的高度。
    func testKeyboardKeepsPageInsideWindow() throws {
        let app = XCUIApplication()
        defer { XCUIDevice.shared.orientation = .portrait }

        for orientation in [UIDeviceOrientation.portrait, .landscapeLeft] {
            XCUIDevice.shared.orientation = orientation
            // 每个方向都重新启动，从没有键盘的页面开始量。
            app.launch()
            dismissLaunchChrome(app)
            RunLoop.current.run(until: Date().addingTimeInterval(1.2))
            let frame = app.windows.firstMatch.frame
            let rail = measuredElement(app, identifier: "kown.modeRail")
            let railTop = rail.waitForExistence(timeout: 2) ? rail.frame.minY : nil

            let prompt = focusPrompt(app)
            let keyboard = app.keyboards.firstMatch
            guard keyboard.waitForExistence(timeout: 3), keyboard.frame.height > 100 else {
                throw XCTSkip("模拟器接着外接键盘，没有弹出软键盘")
            }
            RunLoop.current.run(until: Date().addingTimeInterval(0.8))

            if let railTop {
                XCTAssertEqual(rail.frame.minY, railTop, accuracy: 2, "键盘弹起后模式轨应留在原位，当前 \(rail.frame)")
            }
            let split = app.descendants(matching: .any)["kown.layout.split"].exists
            if split {
                let title = measuredElement(app, identifier: "kown.splitTitle")
                XCTAssertGreaterThanOrEqual(title.frame.minY, 0, "键盘弹起后标题不应被顶出窗口，当前 \(title.frame)")
            } else if frame.height > 520 {
                let list = app.buttons["会话列表"]
                XCTAssertTrue(list.exists, "键盘弹起后会话列表按钮应还在") // pragma: allowlist secret
                XCTAssertGreaterThanOrEqual(list.frame.minY, 0, "键盘弹起后顶栏不应被顶出窗口，当前 \(list.frame)")
            } else {
                XCTAssertFalse(app.buttons["会话列表"].exists, "矮窗口弹出键盘后应收起标题行，把高度让给对话")
            }
            // 输入坞的底色会铺到键盘下面，所以只看输入框有没有停在键盘上方。
            XCTAssertLessThanOrEqual(prompt.frame.maxY, keyboard.frame.minY + 2, "输入框不应被键盘盖住，当前 \(prompt.frame)")
        }
    }

    /// 紧凑布局的会话列表只有一行标题，关闭按钮和每一行的更多按钮都不小于 44 点。
    func testConversationListHasOneHeaderAndLargeTargets() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-kownUITestSeedChat")
        app.launch()
        dismissLaunchChrome(app)

        // 普通 iPhone 的半屏弹窗会被系统整体缩到约 96%，44 点的按钮量出来是 42.2 点。
        let minimumTarget: CGFloat = 42

        let compact = app.descendants(matching: .any)["kown.layout.compact"].exists
        if compact {
            app.buttons["会话列表"].tap()
            let close = app.buttons["kown.sidebar.close"]
            XCTAssertTrue(close.waitForExistence(timeout: 4), "会话列表应有关闭按钮") // pragma: allowlist secret
            XCTAssertGreaterThanOrEqual(close.frame.height, minimumTarget, "关闭按钮高度应够 44 点，当前 \(close.frame)")
            XCTAssertFalse(app.navigationBars["会话"].exists, "会话列表不应再多一层系统标题")
        }
        let more = app.buttons["端到端对话页 的更多操作"]
        XCTAssertTrue(more.waitForExistence(timeout: 4), "会话行应有更多操作") // pragma: allowlist secret
        XCTAssertGreaterThanOrEqual(more.frame.width, minimumTarget, "更多操作宽度应够 44 点，当前 \(more.frame)")
        XCTAssertGreaterThanOrEqual(more.frame.height, minimumTarget, "更多操作高度应够 44 点，当前 \(more.frame)")
        if compact { app.buttons["kown.sidebar.close"].tap() }
        removeSeededConversation(app)
    }

    /// 厂商列表的状态标签要露出文字；添加按钮不压住标签栏；Agent 运行中心不能是空白页。
    func testSettingsPagesStayReadable() throws {
        let app = XCUIApplication()
        app.launch()
        dismissLaunchChrome(app)
        openSettings(app)

        let status = app.staticTexts.matching(identifier: "kown.provider.status").firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 6), "厂商行应露出启用状态") // pragma: allowlist secret
        XCTAssertTrue(["启用", "关闭"].contains(status.label), "状态标签应显示启用或关闭，当前 \(status.label)") // pragma: allowlist secret
        XCTAssertGreaterThan(status.frame.width, 30, "启用状态不应被压成空标签，当前 \(status.frame)")

        let add = app.buttons["kown.settings.addProvider"]
        let tab = app.descendants(matching: .any)["kown.settings.tab.providers"].firstMatch
        if add.exists, tab.exists {
            XCTAssertFalse(add.frame.intersects(tab.frame), "添加按钮不应压住标签栏，按钮 \(add.frame) 标签 \(tab.frame)")
        }

        let search = app.textFields["搜索设置或输入关键字"]
        XCTAssertTrue(search.waitForExistence(timeout: 3), "设置页应能搜索入口") // pragma: allowlist secret
        search.tap()
        search.typeText("Agent 运行")
        let runs = app.descendants(matching: .any)["kown.settings.tab.agentRuns"].firstMatch
        XCTAssertTrue(runs.waitForExistence(timeout: 4), "搜索后应露出 Agent 运行中心") // pragma: allowlist secret
        runs.tap()
        let runSearch = app.textFields["kown.agentRuns.search"]
        XCTAssertTrue(runSearch.waitForExistence(timeout: 5), "Agent 运行中心应画出内容，不能是空白页") // pragma: allowlist secret
        XCTAssertGreaterThan(runSearch.frame.width, 150, "运行记录搜索框应有正常宽度，当前 \(runSearch.frame)")
    }

    /// 点进问题输入框。侧栏搜索框也是输入框，不能直接取第一个。
    private func focusPrompt(_ app: XCUIApplication) -> XCUIElement {
        let field = app.textFields["kown.prompt"]
        let editor = app.textViews["kown.prompt"]
        _ = field.waitForExistence(timeout: 4) || editor.waitForExistence(timeout: 2)
        let prompt = field.exists ? field : editor
        prompt.tap()
        if !app.keyboards.firstMatch.waitForExistence(timeout: 1.5) { prompt.tap() }
        return prompt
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
        // 先点厂商配置。矮窗口列表如果先上滑去找导出，厂商配置会滚出可见区域。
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
        // 首次安装可能先出英文引导。不点掉的话，后面的模式栏和示例提问都找不到。
        let startDebate = app.buttons["Start a Debate"]
        if startDebate.waitForExistence(timeout: 1) {
            startDebate.tap()
        }
        let done = app.buttons["完成"]
        if done.waitForExistence(timeout: 1) {
            done.tap()
        }
    }

    /// 对话页的折叠箭头、「本轮问题操作」和回答下方的操作按钮都不小于 44 点。
    /// 「更多操作」列表落到状态图标下面时用满右侧；「编辑并重发」的输入框还和 Wi-Fi 并排，右边缘让开状态列。
    func testConversationButtonsAndSheetsUseTheFullWidth() throws {
        let app = XCUIApplication()
        app.launchArguments.append("-kownUITestSeedChat")
        app.launch()
        dismissLaunchChrome(app)
        openSeededConversation(app)

        // 普通 iPhone 的弹窗会被系统整体缩小一点，44 点量出来约 42 点。
        let minimumTarget: CGFloat = 42

        let collapse = app.buttons["折叠本轮"]
        XCTAssertTrue(collapse.waitForExistence(timeout: 6), "提问旁边应有折叠按钮") // pragma: allowlist secret
        XCTAssertGreaterThanOrEqual(collapse.frame.height, minimumTarget, "折叠按钮高度应够 44 点，当前 \(collapse.frame)")
        let turnMenu = app.buttons["本轮问题操作"]
        XCTAssertTrue(turnMenu.waitForExistence(timeout: 3), "提问旁边应有本轮问题操作") // pragma: allowlist secret
        XCTAssertGreaterThanOrEqual(turnMenu.frame.width, minimumTarget, "本轮问题操作宽度应够 44 点，当前 \(turnMenu.frame)")
        XCTAssertGreaterThanOrEqual(turnMenu.frame.height, minimumTarget, "本轮问题操作高度应够 44 点，当前 \(turnMenu.frame)")
        let copy = app.buttons["复制"]
        XCTAssertTrue(copy.waitForExistence(timeout: 3), "回答下方应有复制按钮") // pragma: allowlist secret
        XCTAssertGreaterThanOrEqual(copy.frame.height, minimumTarget, "复制按钮高度应够 44 点，当前 \(copy.frame)")
        let followUp = app.buttons["继续生成"]
        if followUp.exists {
            XCTAssertGreaterThanOrEqual(followUp.frame.height, minimumTarget, "继续生成高度应够 44 点，当前 \(followUp.frame)")
        }

        let window = app.windows.firstMatch.frame
        let outerPortrait = app.descendants(matching: .any)["kown.layout.compact"].exists && window.height > window.width
        // 外屏竖屏右侧留着约 84 点的状态列。落到图标下面的列表用满后，右边缘离窗口右边不到 40 点。
        func assertUsesTrailingColumn(_ element: XCUIElement, _ name: String) {
            guard outerPortrait else { return }
            XCTAssertGreaterThan(element.frame.maxX, window.maxX - 40, "\(name) 应延伸到窗口右侧，当前 \(element.frame)，窗口 \(window)")
        }
        // 还和 Wi-Fi 并排的输入框不能伸进状态列，右边缘至少让开 56 点。
        func assertClearsStatusColumn(_ element: XCUIElement, _ name: String) {
            guard outerPortrait else { return }
            XCTAssertLessThanOrEqual(element.frame.maxX, window.maxX - 56, "\(name) 应让开状态列，当前 \(element.frame)，窗口 \(window)")
        }

        // 先打开更多操作。矮窗口是可滚动列表，外屏竖屏是菜单。
        let more = app.buttons["更多操作"].firstMatch
        if app.descendants(matching: .any)["kown.layout.compact"].exists {
            XCTAssertTrue(more.waitForExistence(timeout: 3), "紧凑布局应有更多操作") // pragma: allowlist secret
            more.tap()
            let list = app.descendants(matching: .any)["kown.sessionActionsList"]
            if list.waitForExistence(timeout: 3) {
                // 列表顶部已经过了状态图标，才要求用满右侧。
                if list.frame.minY >= 156 {
                    assertUsesTrailingColumn(list, "更多操作列表")
                } else {
                    assertClearsStatusColumn(list, "更多操作列表")
                }
                app.buttons["完成"].tap()
            } else if app.buttons["厂商配置"].waitForExistence(timeout: 2) {
                // 菜单盖在对话上，先点空白处关掉，再打开本轮问题操作。
                app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.35)).tap()
            }
        }

        // 再打开编辑并重发，量输入框。
        turnMenu.tap()
        let edit = app.buttons["编辑并重发"]
        XCTAssertTrue(edit.waitForExistence(timeout: 3), "本轮问题操作里应有编辑并重发") // pragma: allowlist secret
        edit.tap()
        let editor = app.textViews.firstMatch
        XCTAssertTrue(editor.waitForExistence(timeout: 4), "编辑弹窗应有输入框") // pragma: allowlist secret
        assertClearsStatusColumn(editor, "编辑输入框")
        app.buttons["取消"].tap()
        removeSeededConversation(app)
    }
}
