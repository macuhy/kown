import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// Neon 5×5 深度优化 · 第 01/05 路全链路回归测试：
/// 覆盖 Round 1 主壳层几何/动态字号顶栏/长对话位置追踪/状态列有限值护栏、
/// Round 2 42 页设置中心多维搜索排序与 API Key 净化反馈、
/// Round 3 侧栏置顶筛选/会话行无障碍摘要/命令面板模糊排序与键盘游标、
/// Round 4 冷启动密钥净化/模式切换无障碍/空会话提示与全量栈深红线审计。
final class NeonR5Track01ShellSettingsTests: XCTestCase {

    private static var repoRootURL: URL {
        URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent() // KownTests
            .deletingLastPathComponent() // Tests
            .deletingLastPathComponent() // repo root
    }

    private func readSource(_ relativePath: String) throws -> String {
        let url = Self.repoRootURL.appendingPathComponent(relativePath)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path), "Missing file: \(relativePath)")
        return try String(contentsOf: url, encoding: .utf8)
    }

    // MARK: - Round 1: 主壳层几何、动态字号顶栏与长对话滚动追踪

    func testDuoMotionCurveConstantsAreConsistentAndBounded() {
        XCTAssertEqual(DuoMotionCurve.layoutSpringResponse, 0.28, accuracy: 0.001)
        XCTAssertEqual(DuoMotionCurve.stageSpringResponse, 0.30, accuracy: 0.001)
        XCTAssertEqual(DuoMotionCurve.quickRevealSpringResponse, 0.24, accuracy: 0.001)
        XCTAssertEqual(DuoMotionCurve.springDamping, 0.86, accuracy: 0.001)
        XCTAssertEqual(DuoMotionCurve.quickScrollDuration, 0.18, accuracy: 0.001)
        XCTAssertEqual(DuoMotionCurve.panelFadeDuration, 0.16, accuracy: 0.001)
    }

    func testSimulatedPreviewSizeSanitizesZeroAndNonFiniteDimensions() {
        let target = iPhoneDuoSpec.outerLogicalSize

        // 单边高度为 0 或 NaN 时，仅回退该边为目标规格，不再把整个预览视口压塌成 0。
        let zeroHeight = iPhoneDuoLayoutContext.sanitizedSimulatedSize(
            containerSize: CGSize(width: 400, height: 0),
            target: target
        )
        XCTAssertEqual(zeroHeight.width, 400)
        XCTAssertEqual(zeroHeight.height, target.height)

        let nanWidth = iPhoneDuoLayoutContext.sanitizedSimulatedSize(
            containerSize: CGSize(width: CGFloat.nan, height: 600),
            target: target
        )
        XCTAssertEqual(nanWidth.width, target.width)
        XCTAssertEqual(nanWidth.height, 600)

        let resolved = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: CGFloat.infinity, height: CGFloat.nan),
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(resolved.containerSize, .zero)
        XCTAssertEqual(resolved.posture, .outerCompact)
    }

    func testClampedNonBalancedPaneExtentProtectsExtremeSplitScreens() {
        // 正常 951×669（可用内容宽 927）：60% = 556pt，两栏均远大于 160pt，保持原比例。
        let normal = iPhoneDuoLayoutContext.clampedNonBalancedPaneExtent(556, totalContent: 927)
        XCTAssertEqual(normal, 556)

        // 极端分屏窄窗（总内容宽 360）：40% = 144 < 160，自动钳到 160pt，副栏 200pt 保持可读。
        let tight = iPhoneDuoLayoutContext.clampedNonBalancedPaneExtent(144, totalContent: 360)
        XCTAssertEqual(tight, 160)

        // 超极端窄窗（总内容宽 280 < 320）：自动退回 50/50 均分避免某栏被挤爆。
        let ultraTight = iPhoneDuoLayoutContext.clampedNonBalancedPaneExtent(50, totalContent: 280)
        XCTAssertEqual(ultraTight, 140)

        // 非法总宽兜底 0。
        XCTAssertEqual(iPhoneDuoLayoutContext.clampedNonBalancedPaneExtent(100, totalContent: .nan), 0)
    }

    func testCompactTitleMaxWidthAdaptsToRestorePillAndDynamicType() {
        // 有恢复工作台胶囊时自动收窄标题胶囊，防止居中标题压住右侧恢复胶囊。
        let withoutPill = AdaptiveLayoutPolicy.compactTitleMaxWidth(availableWidth: 466, hasRestorePill: false)
        let withPill = AdaptiveLayoutPolicy.compactTitleMaxWidth(availableWidth: 466, hasRestorePill: true)
        XCTAssertGreaterThan(withoutPill, withPill)
        XCTAssertLessThanOrEqual(withoutPill, 188)

        // 特大字号在宽窗口下适度放宽上限减少截断。
        let largeType = AdaptiveLayoutPolicy.compactTitleMaxWidth(
            availableWidth: 678,
            hasRestorePill: false,
            dynamicTypeSize: .accessibility1
        )
        XCTAssertEqual(largeType, 216)

        // 极窄或未知宽度安全兜底。
        XCTAssertEqual(AdaptiveLayoutPolicy.compactTitleMaxWidth(availableWidth: 0, hasRestorePill: true), 128)
        XCTAssertEqual(AdaptiveLayoutPolicy.compactTitleMaxWidth(availableWidth: 260, hasRestorePill: true), 104)
    }

    func testDesktopHeaderMetricsAndSubtitleHideOnNarrowOrLargeDynamicType() {
        XCTAssertTrue(AdaptiveLayoutPolicy.showsDesktopHeaderMetrics(columnWidth: 760, dynamicTypeSize: .large))
        XCTAssertFalse(AdaptiveLayoutPolicy.showsDesktopHeaderMetrics(columnWidth: 620, dynamicTypeSize: .large))
        XCTAssertFalse(AdaptiveLayoutPolicy.showsDesktopHeaderMetrics(columnWidth: 1000, dynamicTypeSize: .accessibility1))

        XCTAssertTrue(AdaptiveLayoutPolicy.showsDesktopHeaderSubtitle(columnWidth: 600, dynamicTypeSize: .large))
        XCTAssertFalse(AdaptiveLayoutPolicy.showsDesktopHeaderSubtitle(columnWidth: 520, dynamicTypeSize: .large))
        XCTAssertFalse(AdaptiveLayoutPolicy.showsDesktopHeaderSubtitle(columnWidth: 900, dynamicTypeSize: .accessibility2))
    }

    func testConversationScrollPositionTrackerTracksProgressAndNavigationPills() {
        let turns = (0..<8).map { _ in UUID() }

        // 正在顶部浏览第 1 轮（index 0）：显示 1/8 位置胶囊与到底部按钮，不显示回顶部按钮。
        let atTop = ConversationScrollPositionTracker.evaluate(
            turnIDs: turns,
            scrolledTurnID: turns[0],
            hasLive: false,
            collapsesChrome: false
        )
        XCTAssertEqual(atTop.currentTurnNumber, 1)
        XCTAssertEqual(atTop.totalTurns, 8)
        XCTAssertEqual(atTop.compactLabel, "1/8")
        XCTAssertTrue(atTop.showsPositionPill)
        XCTAssertFalse(atTop.showsJumpToTop)
        XCTAssertTrue(atTop.showsJumpToBottom)
        XCTAssertFalse(atTop.isNearBottom)

        // 中段浏览第 4 轮（index 3）：同时提供回顶部 + 4/8 + 到底部。
        let middle = ConversationScrollPositionTracker.evaluate(
            turnIDs: turns,
            scrolledTurnID: turns[3],
            hasLive: false,
            collapsesChrome: false
        )
        XCTAssertEqual(middle.compactLabel, "4/8")
        XCTAssertTrue(middle.showsJumpToTop)
        XCTAssertTrue(middle.showsJumpToBottom)
        XCTAssertEqual(middle.progressFraction, 0.5, accuracy: 0.001)

        // 已在末轮且非流式：自动隐藏「到底部」，保留回顶部 + 8/8。
        let atBottom = ConversationScrollPositionTracker.evaluate(
            turnIDs: turns,
            scrolledTurnID: turns[7],
            hasLive: false,
            collapsesChrome: false
        )
        XCTAssertTrue(atBottom.isNearBottom)
        XCTAssertTrue(atBottom.showsJumpToTop)
        XCTAssertFalse(atBottom.showsJumpToBottom)

        // 矮窗键盘折叠时全部隐藏，绝不遮挡输入框。
        let collapsed = ConversationScrollPositionTracker.evaluate(
            turnIDs: turns,
            scrolledTurnID: turns[2],
            hasLive: true,
            collapsesChrome: true
        )
        XCTAssertFalse(collapsed.showsPositionPill)
        XCTAssertFalse(collapsed.showsJumpToTop)
        XCTAssertFalse(collapsed.showsJumpToBottom)
    }

    func testStatusColumnReclaimTimingRejectsNonFiniteGeometry() {
        let valid = CGRect(x: 0, y: 160, width: 382, height: 500)
        let jittered = CGRect(x: 0.5, y: 161.2, width: 382.5, height: 500.5)
        let moved = CGRect(x: 0, y: 170, width: 382, height: 500)
        let nanRect = CGRect(x: CGFloat.nan, y: 160, width: 382, height: 500)

        XCTAssertTrue(StatusColumnReclaimTiming.isValidFiniteRect(valid))
        XCTAssertFalse(StatusColumnReclaimTiming.isValidFiniteRect(nanRect))
        XCTAssertTrue(StatusColumnReclaimTiming.nearlyEqual(valid, jittered))
        XCTAssertFalse(StatusColumnReclaimTiming.nearlyEqual(valid, moved))
        XCTAssertFalse(StatusColumnReclaimTiming.nearlyEqual(valid, nanRect))

        XCTAssertTrue(StatusColumnReclaimTiming.isValidFiniteSize(CGSize(width: 466, height: 678)))
        XCTAssertFalse(StatusColumnReclaimTiming.isValidFiniteSize(CGSize(width: -1, height: 678)))
        XCTAssertFalse(StatusColumnReclaimTiming.isValidFiniteSize(CGSize(width: CGFloat.infinity, height: 678)))
    }

    // MARK: - Round 2: 42 页设置中心多维搜索排序与 API Key 反馈

    func testSettingsSearchIndexCoversSubSettingAliasesAcrossAll42Tabs() {
        for tab in SettingsView.Tab.allCases {
            XCTAssertFalse(
                tab.subSettingAliases.isEmpty,
                "\(tab.rawValue) 应提供设置项子关键字别名以便用户按功能搜索"
            )
        }
        let allTabs = SettingsView.Tab.allCases
        // 按具体子设置项别名精准命中
        XCTAssertEqual(SettingsView.Tab.filter(allTabs, query: "temperature").first, .providers)
        XCTAssertEqual(SettingsView.Tab.filter(allTabs, query: "人名脱敏").first, .privacy)
        XCTAssertEqual(SettingsView.Tab.filter(allTabs, query: "流式刷新").first, .performance)
        XCTAssertEqual(SettingsView.Tab.filter(allTabs, query: "音色").first, .tts)
        XCTAssertTrue(SettingsView.Tab.filter(allTabs, query: "钥匙串迁移").contains(.secretStore))
        XCTAssertFalse(SettingsView.Tab.providers.matchedSearchTerms(query: "temperature").isEmpty)
    }

    func testSettingsSearchIndexRanksExactAndPrefixMatchesAboveSubstrings() {
        let allTabs = SettingsView.Tab.allCases

        // 搜「模型路由」时精确标题匹配 `.routing` 必须排第 1，高于仅在副标题里含「模型」的页签。
        let routingHits = SettingsView.Tab.filter(allTabs, query: "模型路由")
        XCTAssertEqual(routingHits.first, .routing)

        // 搜「隐私脱敏」精确排第 1。
        XCTAssertEqual(SettingsView.Tab.filter(allTabs, query: "隐私脱敏").first, .privacy)

        // 搜「记忆」时，标题完全匹配 `.memory` 必须高于前缀匹配 `.memoryAudit`。
        let memoryHits = SettingsView.Tab.filter(allTabs, query: "记忆")
        XCTAssertEqual(memoryHits.first, .memory)
        XCTAssertTrue(memoryHits.contains(.memoryAudit))
        let memoryScore = SettingsView.SettingsSearchIndex.score(tab: .memory, query: "记忆")
        let auditScore = SettingsView.SettingsSearchIndex.score(tab: .memoryAudit, query: "记忆")
        XCTAssertGreaterThan(memoryScore, auditScore)
    }

    func testSettingsSearchIndexSupportsDisciplinedFuzzySubsequenceAndRejectsNoise() {
        let allTabs = SettingsView.Tab.allCases

        // 缩写子序列命中：kychain -> keychain (.secretStore)，prmt -> prompt (.prompts)
        XCTAssertTrue(SettingsView.Tab.filter(allTabs, query: "kychain").contains(.secretStore))
        XCTAssertTrue(SettingsView.Tab.filter(allTabs, query: "prmt").contains(.prompts))

        // 严格防噪声：无意义字符串不得误匹配任何页签。
        XCTAssertTrue(SettingsView.Tab.filter(allTabs, query: "不存在的xyz设置项").isEmpty)
        XCTAssertFalse(SettingsView.SettingsSearchIndex.isDisciplinedSubsequence(query: "a", in: "anthropic"))
        XCTAssertFalse(SettingsView.SettingsSearchIndex.isDisciplinedSubsequence(query: "ab", in: "a_very_long_unrelated_string_b"))
    }

    func testSettingsGroupedSectionsSortByBestRelevanceWhenSearching() {
        let sections = SettingsView.Tab.groupedSections(from: SettingsView.Tab.allCases, query: "隐私脱敏")
        XCTAssertEqual(sections.first?.group, .advancedAndSecurity)
        XCTAssertEqual(sections.first?.tabs.first, .privacy)
    }

    func testSettingsHotRecommendedTabsAndProviderReadinessHints() {
        XCTAssertGreaterThanOrEqual(SettingsView.SettingsSearchIndex.hotRecommendedTabs.count, 5)
        XCTAssertTrue(SettingsView.SettingsSearchIndex.hotRecommendedTabs.contains(.providers))
        XCTAssertTrue(SettingsView.SettingsSearchIndex.hotRecommendedTabs.contains(.privacy))

        let states: [SettingsView.ProviderCardSummary.Readiness] = [.disabled, .ready, .missingKey, .incomplete]
        for state in states {
            XCTAssertFalse(state.symbol.isEmpty)
            XCTAssertFalse(state.detailHint.isEmpty)
        }
    }

    func testSettingsAPIKeyFeedbackPolicyStripsBearerAndMasksFingerprint() {
        let bearerEval = SettingsView.SettingsAPIKeyFeedbackPolicy.evaluate(
            rawInput: "  Bearer sk-ant-api03-1234567890abcdef  \n"
        )
        XCTAssertTrue(bearerEval.strippedBearerPrefix)
        XCTAssertEqual(bearerEval.sanitizedKey, "sk-ant-api03-1234567890abcdef")
        XCTAssertEqual(bearerEval.maskedPreview, "sk-ant…cdef")
        XCTAssertEqual(bearerEval.detectedVendorName, "Anthropic Claude")
        XCTAssertTrue(bearerEval.hintMessage.contains("Bearer"))

        let emptyEval = SettingsView.SettingsAPIKeyFeedbackPolicy.evaluate(rawInput: "   ")
        XCTAssertEqual(emptyEval.sanitizedKey, "")
        XCTAssertFalse(emptyEval.strippedBearerPrefix)
    }

    // MARK: - Round 3: 侧栏筛选、会话行无障碍与命令面板排序

    @MainActor
    func testSidebarFilterStateAndPipelineSupportPinnedModeTagAndSearch() {
        let state = SidebarFilterState()
        XCTAssertFalse(state.hasActiveFilters)

        state.pinnedOnly = true
        state.selectedTag = "研发"
        state.selectedMode = .council
        state.searchText = "SwiftUI"
        XCTAssertTrue(state.hasActiveFilters)

        var c1 = Conversation(title: "置顶议会", mode: .council)
        c1.pinned = true
        c1.tags = ["研发"]
        var c2 = Conversation(title: "普通议会", mode: .council)
        c2.tags = ["研发"]
        var c3 = Conversation(title: "置顶直聊", mode: .direct)
        c3.pinned = true
        c3.tags = ["研发"]

        let hits: [UUID: ConversationSearchHit] = [
            c1.id: ConversationSearchHit(id: c1.id, snippet: "SwiftUI", highlight: nil),
            c2.id: ConversationSearchHit(id: c2.id, snippet: "SwiftUI", highlight: nil)
        ]

        let filtered = SidebarFilterPipeline.filter(
            conversations: [c2, c3, c1],
            selectedTag: "研发",
            pinnedOnly: true,
            selectedMode: .council,
            isSearching: true,
            hitsByID: hits
        )
        XCTAssertEqual(filtered.map(\.id), [c1.id])

        // 取消仅置顶时，置顶会话仍排在普通会话前面。
        let unpinnedFiltered = SidebarFilterPipeline.filter(
            conversations: [c2, c1],
            selectedTag: "研发",
            pinnedOnly: false,
            selectedMode: .council,
            isSearching: true,
            hitsByID: hits
        )
        XCTAssertEqual(unpinnedFiltered.map(\.id), [c1.id, c2.id])

        state.clearAllFilters()
        XCTAssertFalse(state.hasActiveFilters)
        XCTAssertNil(state.selectedTag)
        XCTAssertNil(state.selectedMode)
        XCTAssertFalse(state.pinnedOnly)
        XCTAssertEqual(state.searchText, "")
    }

    func testSidebarActiveFilterSummaryDescribesCombinedConditions() {
        let summary = SidebarFilterPipeline.activeFilterSummary(
            searchText: " 折痕 ",
            selectedTag: "工作",
            pinnedOnly: true,
            selectedMode: .compare
        )
        XCTAssertTrue(summary.contains("关键词「折痕」"))
        XCTAssertTrue(summary.contains("仅看置顶"))
        XCTAssertTrue(summary.contains("标签 #工作"))
        XCTAssertTrue(summary.contains("模式"))
    }

    func testConversationRowAccessibilityProducesCoherentSummaryAndStatus() {
        let label = ConversationRowAccessibility.summaryLabel(
            title: "架构评审",
            modeLabel: "议会",
            pinned: true,
            isStreaming: true,
            turnCount: 5,
            tags: ["后端", "P0"],
            inTrash: false
        )
        XCTAssertTrue(label.contains("已置顶"))
        XCTAssertTrue(label.contains("架构评审"))
        XCTAssertTrue(label.contains("议会模式"))
        XCTAssertTrue(label.contains("5 轮"))
        XCTAssertTrue(label.contains("正在生成回答"))

        XCTAssertEqual(
            ConversationRowAccessibility.statusValue(isSelected: true, isStreaming: true, inTrash: false),
            "当前会话，生成中"
        )
        XCTAssertEqual(
            ConversationRowAccessibility.statusValue(isSelected: false, isStreaming: false, inTrash: true),
            "已删除"
        )
    }

    func testCommandPaletteRankerPrioritizesExactPrefixPinnedAndFuzzyMatches() {
        let exact = CommandPaletteRanker.score(query: "新建会话", primary: "新建会话", category: .quickAction)
        let prefix = CommandPaletteRanker.score(query: "新建", primary: "新建会话", category: .quickAction)
        let contains = CommandPaletteRanker.score(query: "会话", primary: "新建会话", category: .quickAction)
        let alias = CommandPaletteRanker.score(query: "canvas", primary: "打开 Artifacts 画布", aliases: ["canvas", "画布"], category: .quickAction)
        let fuzzy = CommandPaletteRanker.score(query: "cnvs", primary: "打开 Artifacts 画布", aliases: ["canvas"], category: .quickAction)

        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, contains)
        XCTAssertGreaterThan(alias, fuzzy)
        XCTAssertGreaterThan(fuzzy, 0)

        // 置顶会话在同等匹配度下得分更高。
        let pinnedConv = CommandPaletteRanker.score(query: "架构", primary: "架构评审", category: .conversation, isPinned: true)
        let regularConv = CommandPaletteRanker.score(query: "架构", primary: "架构评审", category: .conversation, isPinned: false)
        XCTAssertGreaterThan(pinnedConv, regularConv)

        // 无关词返回 0。
        XCTAssertEqual(CommandPaletteRanker.score(query: "完全不相关词xyz", primary: "新建会话", category: .quickAction), 0)
    }

    func testCommandPaletteSelectionIndexClampsAndCyclesSafely() {
        XCTAssertEqual(CommandPaletteRanker.clampedSelectionIndex(5, count: 3), 2)
        XCTAssertEqual(CommandPaletteRanker.clampedSelectionIndex(-2, count: 3), 0)
        XCTAssertEqual(CommandPaletteRanker.clampedSelectionIndex(3, count: 0), 0)

        XCTAssertEqual(CommandPaletteRanker.nextSelectionIndex(current: 0, delta: -1, count: 4), 3)
        XCTAssertEqual(CommandPaletteRanker.nextSelectionIndex(current: 3, delta: 1, count: 4), 0)
        XCTAssertEqual(CommandPaletteRanker.nextSelectionIndex(current: 9, delta: 1, count: 4), 0)
        XCTAssertEqual(CommandPaletteRanker.nextSelectionIndex(current: 0, delta: 1, count: 0), 0)
    }

    // MARK: - Round 4: 冷启动转化、模式无障碍与空态引导

    func testOnboardingKeyValidationPolicyNormalizesBearerAndFlagsInvalidKeys() {
        let stripped = OnboardingKeyValidationPolicy.normalize("  Bearer sk-proj-1234567890  ")
        XCTAssertEqual(stripped.cleanedKey, "sk-proj-1234567890")
        XCTAssertTrue(stripped.strippedBearer)
        XCTAssertTrue(stripped.canSubmit)
        XCTAssertNotNil(stripped.warningMessage)

        let whitespacePolluted = OnboardingKeyValidationPolicy.normalize("sk-1234 5678")
        XCTAssertFalse(whitespacePolluted.canSubmit)
        XCTAssertNotNil(whitespacePolluted.warningMessage)

        let shortKey = OnboardingKeyValidationPolicy.normalize("sk-123")
        XCTAssertTrue(shortKey.canSubmit)
        XCTAssertNotNil(shortKey.warningMessage)

        let empty = OnboardingKeyValidationPolicy.normalize("   \n ")
        XCTAssertFalse(empty.canSubmit)
        XCTAssertNil(empty.warningMessage)

        XCTAssertGreaterThanOrEqual(OnboardingKeyValidationPolicy.quickStarterPrompts.count, 3)
    }

    func testDuoModeTabAccessibilityReflectsActiveStateAndTurnWarning() {
        XCTAssertEqual(DuoModeTabAccessibility.label(for: .council), ConversationMode.council.localizedDisplayName)
        XCTAssertEqual(DuoModeTabAccessibility.value(isActive: true), "当前模式")
        XCTAssertEqual(DuoModeTabAccessibility.value(isActive: false), "未选中")

        let activeHint = DuoModeTabAccessibility.hint(for: .council, isActive: true, hasActiveTurns: true)
        XCTAssertTrue(activeHint.contains("当前正在使用"))

        let switchWithTurnsHint = DuoModeTabAccessibility.hint(for: .debate, isActive: false, hasActiveTurns: true)
        XCTAssertTrue(switchWithTurnsHint.contains("将新建会话"))

        let switchEmptyHint = DuoModeTabAccessibility.hint(for: .compare, isActive: false, hasActiveTurns: false)
        XCTAssertFalse(switchEmptyHint.contains("将新建会话"))

        let dialogMsg = DuoModeTabAccessibility.switchConfirmationMessage(for: .tournament)
        XCTAssertTrue(dialogMsg.contains(ConversationMode.tournament.localizedDisplayName))
        XCTAssertTrue(dialogMsg.contains(ConversationMode.tournament.kownModeDescription))
    }

    func testEmptyStateAccessibilityProvidesClearColdStartAndScenarioHints() {
        XCTAssertTrue(EmptyStateAccessibility.samplePromptHint(enabledProvidersCount: 0).contains("快配向导"))
        XCTAssertTrue(EmptyStateAccessibility.samplePromptHint(enabledProvidersCount: 2).contains("填入输入框"))

        let scenario = ScenarioTemplate.builtIn[0]
        let hint = EmptyStateAccessibility.scenarioHint(for: scenario)
        XCTAssertTrue(hint.contains(scenario.name))
        XCTAssertTrue(hint.contains(scenario.mode.localizedDisplayName))

        let summary = EmptyStateAccessibility.heroModeSummary(mode: .council, enabledProvidersCount: 3)
        XCTAssertTrue(summary.contains("3 个模型"))
    }

    // MARK: - Round 5: 全链路栈深与工程红线审计

    func testTrack01WhitelistedViewsPassStrictStackDepthAndRedLineAudit() throws {
        let whitelistedSources = [
            "Sources/Kown/Views/Design/iPhoneDuoLayoutContext.swift",
            "Sources/Kown/Views/Design/AdaptiveLayoutPolicy.swift",
            "Sources/Kown/Views/Design/StatusColumnReclaim.swift",
            "Sources/Kown/Views/RootView.swift",
            "Sources/Kown/Views/MainContentView.swift",
            "Sources/Kown/Views/ModeTabsView.swift",
            "Sources/Kown/Views/Sidebar/SidebarView.swift",
            "Sources/Kown/Views/Sidebar/ConversationRowView.swift",
            "Sources/Kown/Views/EmptyStateCard.swift",
            "Sources/Kown/Views/OnboardingWizardView.swift",
            "Sources/Kown/Views/StorePreviewStageView.swift",
            "Sources/Kown/Views/SettingsView.swift",
            "Sources/Kown/Views/CommandPaletteView.swift"
        ]

        var violations: [String] = []
        for path in whitelistedSources {
            let source = try readSource(path)
            let codeOnly = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.stripAllComments(from: source)

            if codeOnly.contains("Bundle.module") {
                violations.append("[\(path)] 严禁使用 Bundle.module")
            }

            let report = SwiftUIStackDepthGuardTests.SwiftUIModifierChainScanner.scan(source: source, relativePath: path)
            if let longest = report.maxChain, longest.count > 12 {
                violations.append("[\(path):L\(longest.startLine)] 修饰符链长达 \(longest.count) 层（上限 ≤ 12）：\(longest.summary)")
            }
            if let pres = report.maxPresentationChain, pres.presentationModifiers.count > 2 {
                violations.append("[\(path):L\(pres.startLine)] 连续弹窗修饰符 \(pres.presentationModifiers.count) 个（上限 ≤ 2）")
            }
        }
        XCTAssertTrue(violations.isEmpty, "Track 01 红线审计发现违规：\n" + violations.joined(separator: "\n"))
    }
}
