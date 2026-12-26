import XCTest
import SwiftUI
@testable import Kown

/// 覆盖 iPhone Duo 设置中心分组/搜索、厂商卡片摘要、预算四档分级、侧栏分区以及空状态网格决策。
final class DuoSettingsAndSidebarUITests: XCTestCase {

    // MARK: - Settings 分组信息架构

    /// 每个 Tab 都必须精确归属到 5 个逻辑分组之一,且不遗漏任何页签(包含 .routing)。
    func testEverySettingsTabBelongsToExactlyOneGroup() {
        let groups = SettingsView.TabGroup.allCases
        XCTAssertEqual(groups.count, 5)

        var seen = Set<SettingsView.Tab>()
        for group in groups {
            XCTAssertFalse(group.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(group.shortTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(group.summary.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            XCTAssertFalse(group.symbol.isEmpty)

            let groupTabs = group.orderedTabs
            XCTAssertFalse(groupTabs.isEmpty, "\(group.title) 分组不应为空")
            for tab in groupTabs {
                XCTAssertEqual(tab.group, group, "\(tab.rawValue) 的 group 与 orderedTabs 不一致")
                XCTAssertTrue(seen.insert(tab).inserted, "\(tab.rawValue) 不应在多个分组重复出现")
            }
        }

        XCTAssertEqual(seen, Set(SettingsView.Tab.allCases))
        XCTAssertTrue(seen.contains(.routing))
    }

    /// iOS 可用页签应排除 macOS 专属 .updates,并且按分组聚合后总数与 iOSSettingsTabs 一致。
    func testIOSSettingsGroupedSectionsExcludeUpdatesAndCoverAllIOSTabs() {
        let iosTabs = SettingsView.Tab.iOSSettingsTabs
        let sections = SettingsView.Tab.groupedSections(from: iosTabs)
        let flattened = sections.flatMap(\.tabs)

        XCTAssertEqual(sections.count, 5)
        XCTAssertFalse(flattened.contains(.updates))
        XCTAssertEqual(Set(flattened), Set(iosTabs))
        XCTAssertEqual(flattened.count, iosTabs.count)
    }

    // MARK: - Settings 实时搜索过滤

    /// 实时搜索应支持中文标签、英文 rawValue、副标题、分组名及扩展别名关键词。
    func testSettingsSearchMatchesLabelsKeywordsAndGroups() {
        let iosTabs = SettingsView.Tab.iOSSettingsTabs

        // 中文标签匹配
        XCTAssertTrue(SettingsView.Tab.filter(iosTabs, query: "定时任务").contains(.scheduler))
        XCTAssertTrue(SettingsView.Tab.filter(iosTabs, query: "导入/导出").contains(.backup))

        // 扩展关键词别名匹配
        XCTAssertTrue(SettingsView.Tab.filter(iosTabs, query: "每行面板数").contains(.performance))
        XCTAssertTrue(SettingsView.Tab.filter(iosTabs, query: "月度预算").contains(.usage))
        XCTAssertTrue(SettingsView.Tab.filter(iosTabs, query: "脱敏").contains(.privacy))
        XCTAssertTrue(SettingsView.Tab.filter(iosTabs, query: "Firecrawl").contains(.webSearch))

        // 大小写不敏感与前后空格裁剪
        XCTAssertTrue(SettingsView.Tab.filter(iosTabs, query: "  GITHUB  ").contains(.github))

        // 多词 AND 搜索
        let multiWord = SettingsView.Tab.filter(iosTabs, query: "模型 路由")
        XCTAssertTrue(multiWord.contains(.routing))

        // 分组名匹配
        let securityMatches = SettingsView.Tab.filter(iosTabs, query: "高级与安全")
        XCTAssertTrue(securityMatches.contains(.privacy))
        XCTAssertTrue(securityMatches.contains(.secretStore))

        // 无匹配返回空数组
        XCTAssertTrue(SettingsView.Tab.filter(iosTabs, query: "不存在的xyz设置项").isEmpty)
        XCTAssertTrue(SettingsView.Tab.groupedSections(from: iosTabs, query: "不存在的xyz设置项").isEmpty)
    }

    /// 搜索态下 groupedSections 应忽略当前单组筛选,跨全部分组汇总结果。
    func testSettingsSearchOverridesSelectedGroupFilter() {
        let iosTabs = SettingsView.Tab.iOSSettingsTabs

        // 无搜索时仅返回选中的单组
        let onlyModels = SettingsView.Tab.groupedSections(
            from: iosTabs,
            query: "",
            selectedGroup: .modelsAndConnections
        )
        XCTAssertEqual(onlyModels.map(\.group), [.modelsAndConnections])

        // 输入搜索词后即使选中的是模型组,也应找到高级与安全组的隐私脱敏
        let searchSections = SettingsView.Tab.groupedSections(
            from: iosTabs,
            query: "隐私脱敏",
            selectedGroup: .modelsAndConnections
        )
        XCTAssertTrue(searchSections.flatMap(\.tabs).contains(.privacy))
    }

    // MARK: - Settings Duo 自适应双栏弹窗

    func testSettingsSplitLayoutMatchesDuoFormFactors() {
        // Duo 外屏竖屏 (compact × regular) → 紧凑分组顶栏
        XCTAssertFalse(
            SettingsView.usesSplitSettingsLayout(horizontal: .compact, vertical: .regular, availableWidth: 466)
        )
        // 外屏横屏 / 矮窗口 (regular × compact) → 不走双栏
        XCTAssertFalse(
            SettingsView.usesSplitSettingsLayout(horizontal: .regular, vertical: .compact, availableWidth: 678)
        )
        // Duo 内屏竖屏 (regular × regular, 669pt) & 横屏 (951pt) → 双栏弹窗
        XCTAssertTrue(
            SettingsView.usesSplitSettingsLayout(horizontal: .regular, vertical: .regular, availableWidth: 669)
        )
        XCTAssertTrue(
            SettingsView.usesSplitSettingsLayout(horizontal: .regular, vertical: .regular, availableWidth: 951)
        )
        // 宽度太窄的 regular 弹窗回退到紧凑顶栏
        XCTAssertFalse(
            SettingsView.usesSplitSettingsLayout(horizontal: .regular, vertical: .regular, availableWidth: 580)
        )
    }

    // MARK: - Provider 卡片摘要 & 预算四档分级

    func testProviderCardSummaryReflectsReadinessRolesAndModelCount() {
        var openAI = ProviderConfig(
            displayName: "OpenAI",
            kind: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            model: "gpt-4o",
            enabled: true,
            isChair: true,
            isSummary: false
        )
        openAI.isKeyboardModel = true

        let ready = SettingsView.ProviderCardSummary.make(config: openAI, hasStoredKey: true)
        XCTAssertEqual(ready.readiness, .ready)
        XCTAssertEqual(ready.roleBadges, ["主席", "键盘"])
        XCTAssertFalse(ready.modelCountBadge.isEmpty)

        let missingKey = SettingsView.ProviderCardSummary.make(config: openAI, hasStoredKey: false)
        XCTAssertEqual(missingKey.readiness, .missingKey)

        openAI.enabled = false
        let disabled = SettingsView.ProviderCardSummary.make(config: openAI, hasStoredKey: true)
        XCTAssertEqual(disabled.readiness, .disabled)

        let appleFM = ProviderConfig(
            displayName: "Apple 本地模型",
            kind: .appleFM,
            baseURL: "",
            model: "apple-fm",
            enabled: true
        )
        let appleSummary = SettingsView.ProviderCardSummary.make(config: appleFM, hasStoredKey: false)
        XCTAssertEqual(appleSummary.readiness, .ready)
        XCTAssertEqual(appleSummary.modelCountBadge, "端侧")
    }

    func testUsageBudgetHealthFourTierSeverity() {
        XCTAssertEqual(UsageBudgetHealth.evaluate(usedUSD: 12, capUSD: 0, warnPercent: 80), .unlimited)
        XCTAssertEqual(UsageBudgetHealth.evaluate(usedUSD: 20, capUSD: 100, warnPercent: 80), .healthy)
        // 80% * 0.75 = 60% -> elevated
        XCTAssertEqual(UsageBudgetHealth.evaluate(usedUSD: 65, capUSD: 100, warnPercent: 80), .elevated)
        XCTAssertEqual(UsageBudgetHealth.evaluate(usedUSD: 80, capUSD: 100, warnPercent: 80), .warning)
        XCTAssertEqual(UsageBudgetHealth.evaluate(usedUSD: 100, capUSD: 100, warnPercent: 80), .exceeded)
        XCTAssertEqual(UsageBudgetHealth.evaluate(usedUSD: 125, capUSD: 100, warnPercent: 80), .exceeded)

        XCTAssertEqual(UsageBudgetHealth.progressRatio(usedUSD: 0, capUSD: 0), 0)
        XCTAssertEqual(UsageBudgetHealth.progressRatio(usedUSD: 50, capUSD: 100), 0.5, accuracy: 0.001)
        XCTAssertEqual(UsageBudgetHealth.progressRatio(usedUSD: 180, capUSD: 100), 1.0, accuracy: 0.001)
    }

    // MARK: - Sidebar 分区与后台流式检测

    func testSidebarSectionsSeparatePinnedWithoutDuplicatingInFolders() {
        let folderID = UUID()
        var pinnedInFolder = Conversation(title: "置顶议会", mode: .council)
        pinnedInFolder.pinned = true
        pinnedInFolder.folderID = folderID

        var regularInFolder = Conversation(title: "项目对比", mode: .compare)
        regularInFolder.folderID = folderID

        let ungrouped = Conversation(title: "日常直聊", mode: .direct)

        let sections = SidebarConversationSections.build(
            displayed: [pinnedInFolder, regularInFolder, ungrouped],
            groupingActive: true,
            isViewingTrash: false
        )

        XCTAssertEqual(sections.pinned.map(\.id), [pinnedInFolder.id])
        XCTAssertEqual(sections.byFolder[folderID]?.map(\.id), [regularInFolder.id])
        XCTAssertEqual(sections.ungrouped.map(\.id), [ungrouped.id])

        // 后台流式生成状态检测(折叠文件夹徽标与置顶区共用)
        XCTAssertTrue(
            SidebarConversationSections.containsStreamingConversation(
                sections.byFolder[folderID] ?? [],
                isRunning: true,
                runningConversationID: regularInFolder.id
            )
        )
        XCTAssertFalse(
            SidebarConversationSections.containsStreamingConversation(
                sections.byFolder[folderID] ?? [],
                isRunning: false,
                runningConversationID: regularInFolder.id
            )
        )
    }

    func testSidebarSectionsKeepDefaultUnpinnedListFlatForHeroAlignment() {
        let c1 = Conversation(title: "会话一", mode: .council)
        let c2 = Conversation(title: "会话二", mode: .debate)

        let sections = SidebarConversationSections.build(
            displayed: [c1, c2],
            groupingActive: false,
            isViewingTrash: false
        )

        XCTAssertTrue(sections.pinned.isEmpty)
        XCTAssertEqual(sections.ungrouped.map(\.id), [c1.id, c2.id])

        // 回收站模式禁用置顶与文件夹分组
        var trashedPinned = Conversation(title: "已删置顶", mode: .direct)
        trashedPinned.pinned = true
        let trashSections = SidebarConversationSections.build(
            displayed: [trashedPinned],
            groupingActive: true,
            isViewingTrash: true
        )
        XCTAssertTrue(trashSections.pinned.isEmpty)
        XCTAssertTrue(trashSections.byFolder.isEmpty)
        XCTAssertEqual(trashSections.ungrouped.map(\.id), [trashedPinned.id])
    }

    // MARK: - EmptyStateCard Duo 双列/单列网格决策

    func testEmptyStatePromptGridUsesTwoColumnsOnlyOnWideSplitScreen() {
        // 外屏紧凑单栏始终 1 列
        XCTAssertEqual(EmptyStatePromptGridLayout.columnCount(availableWidth: 560, compactChrome: true, dense: false), 1)
        // 极矮窗口始终 1 列
        XCTAssertEqual(EmptyStatePromptGridLayout.columnCount(availableWidth: 640, compactChrome: false, dense: true), 1)
        // 内屏竖屏窄对话列 (< 500pt) → 1 列
        XCTAssertEqual(EmptyStatePromptGridLayout.columnCount(availableWidth: 360, compactChrome: false, dense: false), 1)
        // 内屏横屏 / 宽对话列 (>= 500pt) → 2 列网格
        XCTAssertEqual(EmptyStatePromptGridLayout.columnCount(availableWidth: 580, compactChrome: false, dense: false), 2)
        // 未测到宽度或非法值 → 1 列
        XCTAssertEqual(EmptyStatePromptGridLayout.columnCount(availableWidth: 0, compactChrome: false, dense: false), 1)
        XCTAssertEqual(EmptyStatePromptGridLayout.columnCount(availableWidth: .infinity, compactChrome: false, dense: false), 1)
    }
}
