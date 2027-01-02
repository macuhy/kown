import SwiftUI
#if os(macOS)
import AppKit
#endif

struct SettingsView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    /// 设置中心的逻辑分类组:把 42 个配置页收敛成 5 个清晰分区,在 Duo 外屏与内屏都能快速定位。
    enum TabGroup: String, CaseIterable, Identifiable, Hashable {
        case modelsAndConnections
        case promptsAndCapabilities
        case workspaceAndAutomation
        case knowledgeAndSync
        case advancedAndSecurity

        var id: String { rawValue }

        var title: String {
            switch self {
            case .modelsAndConnections:   return "模型与连接"
            case .promptsAndCapabilities: return "提示词与能力"
            case .workspaceAndAutomation: return "AI 工作台与自动化"
            case .knowledgeAndSync:       return "知识与同步"
            case .advancedAndSecurity:    return "高级与安全"
            }
        }

        /// 外屏紧凑分组条使用的短标题。
        var shortTitle: String {
            switch self {
            case .modelsAndConnections:   return "模型连接"
            case .promptsAndCapabilities: return "提示能力"
            case .workspaceAndAutomation: return "工作台"
            case .knowledgeAndSync:       return "知识同步"
            case .advancedAndSecurity:    return "高级安全"
            }
        }

        var symbol: String {
            switch self {
            case .modelsAndConnections:   return "cpu"
            case .promptsAndCapabilities: return "sparkles"
            case .workspaceAndAutomation: return "square.grid.2x2.fill"
            case .knowledgeAndSync:       return "brain.head.profile"
            case .advancedAndSecurity:    return "shield.lefthalf.filled"
            }
        }

        var summary: String {
            switch self {
            case .modelsAndConnections:   return "模型厂商、体检路由与外部连接器"
            case .promptsAndCapabilities: return "Prompt 模板、Persona、技能与语音朗读"
            case .workspaceAndAutomation: return "项目启动、Agent 运行、工作流与定时任务"
            case .knowledgeAndSync:       return "记忆审计、知识证据、同步备份与成本预算"
            case .advancedAndSecurity:    return "性能布局、评测榜、密钥隐私与调试日志"
            }
        }

        var tint: Color {
            switch self {
            case .modelsAndConnections:   return Color(red: 0.10, green: 0.66, blue: 0.56)
            case .promptsAndCapabilities: return Color(red: 0.56, green: 0.40, blue: 0.86)
            case .workspaceAndAutomation: return Color(red: 0.18, green: 0.52, blue: 0.84)
            case .knowledgeAndSync:       return Color(red: 0.18, green: 0.58, blue: 0.92)
            case .advancedAndSecurity:    return Color(red: 0.88, green: 0.35, blue: 0.22)
            }
        }

        var accessibilityIdentifier: String {
            "kown.settings.group.\(rawValue)"
        }

        /// 返回当前平台可用页签中属于该分组的条目,保持组内有序排布。
        func tabs(from availableTabs: [Tab]) -> [Tab] {
            let allowed = Set(availableTabs)
            return orderedTabs.filter { allowed.contains($0) }
        }

        /// 组内推荐浏览顺序(高频在前)。
        var orderedTabs: [Tab] {
            switch self {
            case .modelsAndConnections:
                return [.providers, .modelDoctor, .routing, .connectorHub, .mcp, .github, .webSearch, .deviceTools]
            case .promptsAndCapabilities:
                return [.prompts, .promptQuality, .personas, .skills, .skillPackages, .tts, .favorites]
            case .workspaceAndAutomation:
                return [.projectLaunchpad, .taskInbox, .agentRuns, .meetingWorkflow, .deliverables, .chains, .workflowTemplates, .automationTemplates, .scheduler]
            case .knowledgeAndSync:
                return [.memory, .memoryAudit, .knowledgeIntake, .evidenceCoverage, .sync, .backup, .usage, .dashboard, .costBudget]
            case .advancedAndSecurity:
                return [.performance, .leaderboard, .eval, .secretStore, .privacy, .releaseReadiness, .updates, .changelog, .debugLog]
            }
        }
    }

    struct TabSection: Identifiable, Hashable {
        let group: TabGroup
        let tabs: [Tab]
        var id: TabGroup { group }
    }

    /// Duo 内屏或宽弹窗至少达到该宽度时,设置页采用左右分栏导航。
    static let splitSettingsMinimumWidth: CGFloat = 620

    /// 设置页是否使用双栏弹窗布局:仅在 regular×regular 分栏窗口且实测宽度足够时开启。
    ///
    /// 首帧尚未量到宽度(`availableWidth <= 0`)时不再无条件返回双栏:
    /// - 有上次实测宽度提示(`widthHint > 0`,例如本次进程上一次打开设置时量到的宽度)→ 按提示判定;
    /// - 否则按 `horizontal == .regular` 保守判定。
    /// 这样外屏首帧不会先画双栏再跳单栏。
    static func usesSplitSettingsLayout(
        horizontal: UserInterfaceSizeClass?,
        vertical: UserInterfaceSizeClass?,
        availableWidth: CGFloat,
        widthHint: CGFloat = 0
    ) -> Bool {
        guard AdaptiveLayoutPolicy.usesSplitNavigation(horizontal: horizontal, vertical: vertical) else {
            return false
        }
        if availableWidth > 0 {
            return availableWidth >= splitSettingsMinimumWidth
        }
        if widthHint > 0 {
            return widthHint >= splitSettingsMinimumWidth
        }
        return horizontal == .regular
    }

    /// `onGeometryChange` 去抖容差:折展动画 / 键盘弹出时几何会抖动亚像素,
    /// 变化小于该值就不写回 `@State`,避免整棵设置页无意义重算。
    static let geometryChangeTolerance: CGFloat = 0.5

    static func exceedsGeometryTolerance(_ old: CGSize, _ new: CGSize) -> Bool {
        abs(old.width - new.width) >= geometryChangeTolerance
            || abs(old.height - new.height) >= geometryChangeTolerance
    }

    static func exceedsGeometryTolerance(_ old: CGFloat, _ new: CGFloat) -> Bool {
        abs(old - new) >= geometryChangeTolerance
    }

    /// 本进程最近一次实测的设置内容宽度,作为下次打开设置时首帧单双栏判定的提示。
    @MainActor static var lastMeasuredContentWidth: CGFloat = 0

    /// 外屏紧凑竖屏的设置头部折叠策略(纯值类型,单测覆盖)。
    ///
    /// 原紧凑头部固定约 330pt(标题行 + AI 工作台大卡 + Lite/Pro 分段 + 搜索框 + 分组芯片 + 页签胶囊),
    /// 外屏 678pt 高只剩一半给正文。现在:
    /// - AI 工作台中心与 Lite/Pro 收进标题行右侧的快捷菜单,不再常驻;
    /// - 搜索框默认收成标题行里的放大镜,点开 / 有搜索词 / 聚焦时才展开;
    /// - 正文上滑或搜索框聚焦(键盘弹出)时折叠分组芯片与副标题,只留标题行 + 页签胶囊。
    struct CompactHeaderPolicy: Equatable {
        struct Visibility: Equatable {
            let showsSubtitle: Bool
            let showsSearchField: Bool
            let showsGroupChips: Bool
            let showsTabPills: Bool
            let showsSearchHits: Bool
        }

        static let titleRowHeight: CGFloat = 44
        static let searchFieldHeight: CGFloat = 40
        static let groupChipRowHeight: CGFloat = 44
        static let tabPillRowHeight: CGFloat = 48
        static let searchHitRowHeight: CGFloat = 24
        static let rowSpacing: CGFloat = 6
        static let verticalPadding: CGFloat = 10
        /// 上滑 / 下拉超过该位移才切换折叠态,防止轻微抖动来回闪。
        static let collapseDragThreshold: CGFloat = 24

        static func visibility(
            collapsed: Bool,
            searchFocused: Bool,
            searchExpanded: Bool,
            isSearching: Bool
        ) -> Visibility {
            let showsSearch = searchExpanded || isSearching || searchFocused
            return Visibility(
                showsSubtitle: !collapsed && !showsSearch,
                showsSearchField: showsSearch,
                showsGroupChips: !collapsed && !searchFocused && !isSearching,
                showsTabPills: true,
                showsSearchHits: isSearching
            )
        }

        static func estimatedHeight(for v: Visibility) -> CGFloat {
            var rows: [CGFloat] = [titleRowHeight]
            if v.showsSearchField { rows.append(searchFieldHeight) }
            if v.showsGroupChips { rows.append(groupChipRowHeight) }
            if v.showsTabPills { rows.append(tabPillRowHeight) }
            if v.showsSearchHits { rows.append(searchHitRowHeight) }
            return rows.reduce(0, +) + CGFloat(max(0, rows.count - 1)) * rowSpacing + verticalPadding
        }

        /// 正文在给定容器高度(已扣导航栏)下的可视占比。
        static func contentFraction(containerHeight: CGFloat, navigationBarHeight: CGFloat = 44, v: Visibility) -> CGFloat {
            let total = containerHeight
            guard total > 0 else { return 0 }
            let content = total - navigationBarHeight - estimatedHeight(for: v)
            return max(0, content) / total
        }

        /// 根据正文拖动位移决定折叠态:上滑超阈值折叠,下拉超阈值展开,其余保持。
        static func collapsedState(afterDragTranslation dy: CGFloat, currentlyCollapsed: Bool) -> Bool {
            if dy <= -collapseDragThreshold { return true }
            if dy >= collapseDragThreshold { return false }
            return currentlyCollapsed
        }
    }

    /// 移动端最近访问页签历史栈:支持顶部一键「返回上一页签」。
    struct TabHistory: Equatable {
        static let capacity = 12
        private(set) var stack: [Tab]

        init(stack: [Tab] = []) {
            self.stack = Array(stack.suffix(Self.capacity))
        }

        var canGoBack: Bool { !stack.isEmpty }
        var previous: Tab? { stack.last }

        /// 从 `old` 切到 `new` 时记录 `old`;同页签或与栈顶重复时不入栈。
        mutating func record(from old: Tab, to new: Tab) {
            guard old != new else { return }
            if stack.last == old { return }
            stack.append(old)
            if stack.count > Self.capacity {
                stack.removeFirst(stack.count - Self.capacity)
            }
        }

        /// 弹出上一页签(跳过与当前页签相同的条目);没有可返回的返回 nil。
        mutating func popPrevious(current: Tab) -> Tab? {
            while let last = stack.popLast() {
                if last != current { return last }
            }
            return nil
        }
    }

    /// Provider 卡片状态摘要(用于模型厂商卡片徽章渲染与单测验证)。
    struct ProviderCardSummary: Equatable {
        enum Readiness: Equatable {
            case disabled
            case ready
            case missingKey
            case incomplete

            var label: String {
                switch self {
                case .disabled:   return "关闭"
                case .ready:      return "就绪"
                case .missingKey: return "缺 Key"
                case .incomplete: return "待补全"
                }
            }

            var tint: Color {
                switch self {
                case .disabled:   return .secondary
                case .ready:      return Color(red: 0.14, green: 0.68, blue: 0.44)
                case .missingKey: return Color(red: 0.92, green: 0.62, blue: 0.14)
                case .incomplete: return Color(red: 0.92, green: 0.42, blue: 0.16)
                }
            }

            var symbol: String {
                switch self {
                case .disabled:   return "pause.circle.fill"
                case .ready:      return "checkmark.seal.fill"
                case .missingKey: return "key.slash.fill"
                case .incomplete: return "exclamationmark.triangle.fill"
                }
            }

            var detailHint: String {
                switch self {
                case .disabled:   return "当前已停用，打开开关即可重新参与回答"
                case .ready:      return "端点与密钥已就绪，可立即参与对话"
                case .missingKey: return "缺少 API Key，填写并保存后即可生效"
                case .incomplete: return "配置不完整，请先补全 Base URL 与 Model"
                }
            }
        }

        let readiness: Readiness
        let modelCountBadge: String
        let roleBadges: [String]

        static func make(config: ProviderConfig, hasStoredKey: Bool) -> ProviderCardSummary {
            let knownCount = ProviderModelCatalog.knownModels(for: config).count
            let modelCountBadge: String
            if config.kind.isAppleFM {
                modelCountBadge = "端侧"
            } else if config.kind.isCLI {
                modelCountBadge = "CLI"
            } else if knownCount > 0 {
                modelCountBadge = "\(knownCount) 模型"
            } else {
                modelCountBadge = "自定义"
            }

            let isEndpointComplete: Bool
            if config.kind.isAppleFM {
                isEndpointComplete = true
            } else if config.kind.isCLI {
                isEndpointComplete = !(config.cliCommand ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            } else {
                isEndpointComplete = !config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    && !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            }

            let readiness: Readiness
            if !config.enabled {
                readiness = .disabled
            } else if !isEndpointComplete {
                readiness = .incomplete
            } else if config.kind.needsAPIKey && !hasStoredKey {
                readiness = .missingKey
            } else {
                readiness = .ready
            }

            var roles: [String] = []
            if config.isChair { roles.append("主席") }
            if config.isSummary { roles.append("总结") }
            if config.isKeyboardModel { roles.append("键盘") }

            return ProviderCardSummary(
                readiness: readiness,
                modelCountBadge: modelCountBadge,
                roleBadges: roles
            )
        }
    }

    enum Tab: String, CaseIterable, Identifiable, Hashable {
        case providers
        case modelDoctor
        case prompts
        case skills
        case connectorHub
        case projectLaunchpad
        case taskInbox
        case agentRuns
        case meetingWorkflow
        case deliverables
        case skillPackages
        case personas
        case workflowTemplates
        case automationTemplates
        case promptQuality
        case deviceTools
        case mcp
        case github
        case chains
        case webSearch
        case tts
        case secretStore
        case sync
        case backup
        case usage
        case dashboard
        case costBudget
        case memory
        case memoryAudit
        case knowledgeIntake
        case evidenceCoverage
        case favorites
        case leaderboard
        case routing
        case eval
        case scheduler
        case performance
        case releaseReadiness
        case updates
        case changelog
        case debugLog
        // MARK: - [PII]
        case privacy
        // MARK: - [PII] end

        var id: String { rawValue }
        /// iOS 胶囊按钮上展示的短标题,与无障碍标签使用同一文案。
        var pillTitle: String { label }
        /// 设置页胶囊的稳定无障碍标识,供 UI 测试定位。
        var settingsTabAccessibilityIdentifier: String { "kown.settings.tab.\(rawValue)" }
        /// iOS 设置页实际展示的 tab。「软件更新」只在 macOS 出现。
        static var iOSSettingsTabs: [Tab] { allCases.filter { $0 != .updates } }
        var label: String {
            switch self {
            case .providers:   return "厂商"
            case .modelDoctor: return "模型体检"
            case .prompts:     return "Prompt 库"
            case .skills:      return "技能"
            case .connectorHub: return "连接器"
            case .projectLaunchpad: return "项目启动"
            case .taskInbox:   return "AI 待办"
            case .agentRuns:    return "Agent 运行"
            case .meetingWorkflow: return "会议闭环"
            case .deliverables: return "交付物"
            case .skillPackages: return "技能包"
            case .personas:    return "Persona"
            case .workflowTemplates: return "流程模板"
            case .automationTemplates: return "自动化模板"
            case .promptQuality: return "Prompt 质检"
            case .deviceTools: return "设备工具"
            case .mcp:         return "MCP"
            case .github:      return "GitHub"
            case .chains:      return "工作流"
            case .webSearch:   return "Web Search"
            case .tts:         return "朗读"
            case .secretStore:  return "密钥存储"
            case .sync:        return "iCloud 同步"
            case .backup:      return "导入/导出"
            case .usage:       return "Token 用量"
            case .dashboard:   return "仪表盘"
            case .costBudget:  return "成本预算"
            case .memory:      return "记忆"
            case .memoryAudit: return "记忆审计"
            case .knowledgeIntake: return "知识摄取"
            case .evidenceCoverage: return "证据覆盖"
            case .favorites:   return "收藏"
            case .leaderboard: return "排行榜"
            case .routing:     return "模型路由"
            case .eval:        return "评测台"
            case .scheduler:   return "定时任务"
            case .performance: return "性能"
            case .releaseReadiness: return "发布检查"
            case .updates:     return "软件更新"
            case .changelog:   return "更新日志"
            case .debugLog:    return "调试日志"
            // MARK: - [PII]
            case .privacy:     return "隐私脱敏"
            // MARK: - [PII] end
            }
        }
        var symbol: String {
            switch self {
            case .providers:   return "square.stack.3d.up"
            case .modelDoctor: return "stethoscope"
            case .prompts:     return "text.badge.plus"
            case .skills:      return "wand.and.stars"
            case .connectorHub: return "point.3.connected.trianglepath.dotted"
            case .projectLaunchpad: return "rectangle.3.group.bubble.left.fill"
            case .taskInbox:   return "tray.full.fill"
            case .agentRuns:    return "list.bullet.rectangle.portrait"
            case .meetingWorkflow: return "person.2.wave.2"
            case .deliverables: return "shippingbox.and.arrow.backward.fill"
            case .skillPackages: return "shippingbox.fill"
            case .personas:    return "theatermasks"
            case .workflowTemplates: return "square.stack.3d.up.badge.plus"
            case .automationTemplates: return "calendar.badge.plus"
            case .promptQuality: return "text.badge.checkmark"
            case .deviceTools: return "wrench.and.screwdriver.fill"
            case .mcp:         return "powerplug"
            case .github:      return "chevron.left.forwardslash.chevron.right"
            case .chains:      return "arrow.triangle.branch"
            case .webSearch:   return "globe"
            case .tts:         return "waveform"
            case .secretStore:  return "key.fill"
            case .sync:        return "icloud"
            case .backup:      return "square.and.arrow.up.on.square"
            case .usage:       return "chart.bar.xaxis"
            case .dashboard:   return "chart.line.uptrend.xyaxis"
            case .costBudget:  return "chart.pie.fill"
            case .memory:      return "brain"
            case .memoryAudit: return "brain.head.profile"
            case .knowledgeIntake: return "tray.and.arrow.down.fill"
            case .evidenceCoverage: return "checkmark.shield.fill"
            case .favorites:   return "star"
            case .leaderboard: return "trophy.fill"
            case .routing:     return "arrow.triangle.branch"
            case .eval:        return "checklist"
            case .scheduler:   return "clock.badge"
            case .performance: return "speedometer"
            case .releaseReadiness: return "checklist.checked"
            case .updates:     return "arrow.down.circle"
            case .changelog:   return "sparkles"
            case .debugLog:    return "ladybug"
            // MARK: - [PII]
            case .privacy:     return "hand.raised.fill"
            // MARK: - [PII] end
            }
        }
        var tint: Color {
            switch self {
            case .providers:   return Color(red: 0.10, green: 0.66, blue: 0.56)
            case .modelDoctor: return Color(red: 0.10, green: 0.66, blue: 0.56)
            case .prompts:     return Color(red: 0.56, green: 0.40, blue: 0.86)
            case .skills:      return Color(red: 0.48, green: 0.36, blue: 0.90)
            case .connectorHub: return Color(red: 0.12, green: 0.58, blue: 0.62)
            case .projectLaunchpad: return Color(red: 0.14, green: 0.58, blue: 0.56)
            case .taskInbox:   return Color(red: 0.18, green: 0.52, blue: 0.84)
            case .agentRuns:    return Color(red: 0.10, green: 0.45, blue: 0.72)
            case .meetingWorkflow: return Color(red: 0.85, green: 0.42, blue: 0.18)
            case .deliverables: return Color(red: 0.88, green: 0.46, blue: 0.18)
            case .skillPackages: return Color(red: 0.10, green: 0.62, blue: 0.70)
            case .personas:    return Color(red: 0.72, green: 0.34, blue: 0.62)
            case .workflowTemplates: return Color(red: 0.36, green: 0.50, blue: 0.88)
            case .automationTemplates: return Color(red: 0.88, green: 0.46, blue: 0.20)
            case .promptQuality: return Color(red: 0.58, green: 0.40, blue: 0.86)
            case .deviceTools: return Color(red: 0.20, green: 0.60, blue: 0.62)
            case .mcp:         return Color(red: 0.26, green: 0.54, blue: 0.80)
            case .github:      return Color(red: 0.18, green: 0.62, blue: 0.58)
            case .chains:      return Color(red: 0.30, green: 0.52, blue: 0.88)
            case .webSearch:   return Color(red: 0.16, green: 0.48, blue: 0.94)
            case .tts:         return Color(red: 0.36, green: 0.46, blue: 0.92)
            case .secretStore:  return Color(red: 0.18, green: 0.54, blue: 0.48)
            case .sync:        return Color(red: 0.18, green: 0.58, blue: 0.92)
            case .backup:      return Color(red: 0.91, green: 0.55, blue: 0.20)
            case .usage:       return Color(red: 0.24, green: 0.63, blue: 0.36)
            case .dashboard:   return Color(red: 0.18, green: 0.52, blue: 0.92)
            case .costBudget:  return Color(red: 0.22, green: 0.62, blue: 0.36)
            case .memory:      return Color(red: 0.56, green: 0.40, blue: 0.86)
            case .memoryAudit: return Color(red: 0.46, green: 0.38, blue: 0.82)
            case .knowledgeIntake: return Color(red: 0.22, green: 0.56, blue: 0.82)
            case .evidenceCoverage: return Color(red: 0.16, green: 0.54, blue: 0.76)
            case .favorites:   return Color(red: 0.92, green: 0.70, blue: 0.18)
            case .leaderboard: return Color(red: 0.85, green: 0.60, blue: 0.14)
            case .routing:     return Color(red: 0.46, green: 0.40, blue: 0.90)
            case .eval:        return Color(red: 0.40, green: 0.52, blue: 0.92)
            case .scheduler:   return Color(red: 0.20, green: 0.56, blue: 0.78)
            case .performance: return Color(red: 0.88, green: 0.35, blue: 0.22)
            case .releaseReadiness: return Color(red: 0.82, green: 0.46, blue: 0.22)
            case .updates:     return Color(red: 0.57, green: 0.42, blue: 0.82)
            case .changelog:   return Color(red: 0.95, green: 0.57, blue: 0.16)
            case .debugLog:    return Color(red: 0.46, green: 0.49, blue: 0.55)
            // MARK: - [PII]
            case .privacy:     return Color(red: 0.16, green: 0.52, blue: 0.50)
            // MARK: - [PII] end
            }
        }
        var group: TabGroup {
            switch self {
            case .providers, .modelDoctor, .routing, .connectorHub, .mcp, .github, .webSearch, .deviceTools:
                return .modelsAndConnections
            case .prompts, .promptQuality, .personas, .skills, .skillPackages, .tts, .favorites:
                return .promptsAndCapabilities
            case .projectLaunchpad, .taskInbox, .agentRuns, .meetingWorkflow, .deliverables, .chains, .workflowTemplates, .automationTemplates, .scheduler:
                return .workspaceAndAutomation
            case .memory, .memoryAudit, .knowledgeIntake, .evidenceCoverage, .sync, .backup, .usage, .dashboard, .costBudget:
                return .knowledgeAndSync
            case .performance, .leaderboard, .eval, .secretStore, .privacy, .releaseReadiness, .updates, .changelog, .debugLog:
                return .advancedAndSecurity
            }
        }

        var subtitle: String {
            switch self {
            case .providers:   return "管理连接、密钥和每个模型的默认生成参数。"
            case .modelDoctor: return "批量检测模型是否真能用,并给出 Key、模型名、Base URL、限流和 CLI 的修复建议。"
            case .prompts:     return "保存可复用的 Prompt 模板,用 {{变量}} 占位,填充后一键复制。"
            case .skills:      return "技能 = 系统提示 + 可用工具。可按输入自动触发,也可绑定到当前会话。"
            case .connectorHub: return "统一查看 GitHub、Web、MCP、知识库、iCloud、日历提醒和设备工具的连接状态与权限。"
            case .projectLaunchpad: return "把当前会话的模型、项目空间、知识库、Workspace 和 Agent 连接器准备度放到一张启动台。"
            case .taskInbox:   return "把 Agent 审批、失败任务、定时任务异常和记忆健康提醒汇成一个可处理的收件箱。"
            case .agentRuns:   return "集中查看长任务、深度研究、定时任务、工具调用和会议任务的运行记录、步骤、审批和成本。"
            case .meetingWorkflow: return MeetingWorkflowExampleCopy.settingsSubtitle
            case .deliverables: return "把回答、研究或会议内容整理成 Markdown、HTML、网页、PDF/PPT 大纲。"
            case .skillPackages: return "导入、导出和预览 .kownskill 技能包,包含提示词、变量、示例和所需工具权限。"
            case .personas:    return "Persona = 系统提示词 + 默认模型 + 工具/技能/知识库 打包成档案,输入栏按会话一键切换。"
            case .workflowTemplates: return "把常见多步流程一键安装成 Prompt Chain,例如调研交付、会议闭环和红队审稿。"
            case .automationTemplates: return "一键安装晨报、周报、竞品监控、会议追踪和技术雷达等定时任务模板。"
            case .promptQuality: return "扫描 Prompt 库的变量、重复标题、输出格式和证据要求,找出可优化模板。"
            case .deviceTools: return "让模型在你的系统「提醒事项 / 备忘录」里创建条目。需授权;iOS 备忘录走剪贴板+跳转。"
            case .mcp:         return "挂载外部 MCP server,把任意第三方工具暴露给模型。支持远程 HTTP/SSE,macOS 还支持本地 stdio 命令。"
            case .github:      return "连接 GitHub 后,对话里可选仓库,把定稿内容直接提交;聊天显示改动行数与 commit 链接。"
            case .chains:      return "把多个「模型 + 指示」步骤串成流水线,用 {{prev}} / {{input}} 接力,逐步执行。"
            case .webSearch:   return "配置 Firecrawl 让模型在需要时调用 web_search。"
            case .tts:         return "选择朗读引擎与音色:硅基流动 CosyVoice、讯飞语音(均国内直连)或系统语音。"
            case .secretStore: return "显式迁移 API Key / token 的本机存储后端;默认 JSON,可选择系统 Keychain。"
            case .sync:        return "iCloud 同步会话、Provider 配置与 Web Search 配置;API Key 留在本机 secret store。"
            case .backup:      return "把当前配置(不含会话)导出成 JSON 文件,或从备份恢复。可作为多设备同步的离线备选。"
            case .usage:       return "按天 + 模型查看 token 用量。input / output 分别计,辅助估算成本。"
            case .dashboard:   return "用图表对比各模型的用量与成本:成本排行、每日 token 走势与输入/输出内訳。"
            case .costBudget:  return "查看月度成本、预算阈值、未知价格模型和自动路由 / 省钱级联建议。"
            case .memory:      return "管理跨会话长期记忆:开关注入、查看与删除已抽取的记忆条目。默认关闭(隐私优先)。"
            case .memoryAudit: return "审计长期记忆的归属、重复、过期和来源缺口,决定哪些该置顶、修订或清理。"
            case .knowledgeIntake: return "审计知识库摄取质量:空文档、重复名、大文档未切块、来源线索和过旧资料。"
            case .evidenceCoverage: return "扫描近期回答是否有 Web 来源、知识来源、事实核查或可信度报告,并标记证据缺口会话。"
            case .favorites:   return "收藏过的回答片段,点星可在回答卡上收藏 / 取消。"
            case .leaderboard: return "Compare 模式裁判判定累计出的模型胜率榜:按胜率排名,看哪家模型更常赢。"
            case .routing:     return "个人口味盲测 + Direct 模式的模型路由开关:盲选攒出你的偏好画像,让「用我的偏好」按类别替你选模型。"
            case .eval:        return "保存「问题 + 期望关键词」评测集,在多个模型上重跑比对,检测版本更新后的回归漂移。"
            case .scheduler:   return "让指定提问在每天固定时刻自动发送、结果存成新会话并发通知。仅在 app 运行期间触发。"
            case .performance: return "流式响应刷新节奏、每行面板数布局与多模型智能开关。"
            case .releaseReadiness: return "发版前核对版本号、更新日志、连接器、Provider、密钥存储和手动验证项。"
            case .updates:     return "通过 Sparkle 检查、下载并自动安装最新版本。"
            case .changelog:   return "查看每个版本的新功能、修复和改进。"
            case .debugLog:    return "记录每个网络请求的完整请求体与原始返回,排查空响应等问题。"
            // MARK: - [PII]
            case .privacy:     return "发往云端模型前,在本机把手机号 / 邮箱 / 身份证 / 银行卡(可选人名)替换成占位符,返回时还原。本地模型自动跳过。默认关闭。"
            // MARK: - [PII] end
            }
        }

        /// 实时搜索补充别名,覆盖常见中英文高频词。
        var searchKeywords: [String] {
            switch self {
            case .providers:   return ["provider", "api", "key", "openai", "anthropic", "claude", "gemini", "deepseek", "模型", "厂商", "接口", "主席", "watch", "键盘"]
            case .modelDoctor: return ["doctor", "健康", "检测", "诊断", "报错", "限流", "连通"]
            case .prompts:     return ["prompt", "模板", "提示词", "变量"]
            case .skills:      return ["skill", "工具", "能力"]
            case .connectorHub: return ["connector", "连接", "权限", "集成"]
            case .projectLaunchpad: return ["project", "launchpad", "启动台", "工作区", "workspace"]
            case .taskInbox:   return ["inbox", "todo", "审批", "待办", "任务"]
            case .agentRuns:   return ["agent", "run", "运行", "步骤", "深度研究"]
            case .meetingWorkflow: return ["meeting", "会议", "纪要", "转写"]
            case .deliverables: return ["deliverable", "交付", "报告", "markdown", "html", "pdf", "ppt"]
            case .skillPackages: return ["kownskill", "市场", "技能包", "插件"]
            case .personas:    return ["persona", "角色", "人设", "档案"]
            case .workflowTemplates: return ["workflow", "模板", "流程", "红队"]
            case .automationTemplates: return ["automation", "自动化", "晨报", "周报", "监控"]
            case .promptQuality: return ["quality", "质检", "优化", "检查"]
            case .deviceTools: return ["reminders", "notes", "提醒事项", "备忘录", "系统工具"]
            case .mcp:         return ["mcp", "stdio", "sse", "server", "协议"]
            case .github:      return ["github", "git", "repo", "仓库", "代码", "commit"]
            case .chains:      return ["chain", "pipeline", "流水线", "接力", "工作流"]
            case .webSearch:   return ["search", "firecrawl", "联网", "网页", "搜索"]
            case .tts:         return ["tts", "voice", "语音", "朗读", "cosyvoice", "讯飞"]
            case .secretStore: return ["keychain", "secret", "密钥", "钥匙串", "token", "安全"]
            case .sync:        return ["icloud", "sync", "云同步", "多设备"]
            case .backup:      return ["backup", "export", "import", "json", "备份", "恢复", "导入", "导出"]
            case .usage:       return ["usage", "token", "用量", "费用", "月度预算", "上限", "花费"]
            case .dashboard:   return ["dashboard", "chart", "图表", "趋势", "统计"]
            case .costBudget:  return ["budget", "cost", "预算", "成本", "省钱", "级联"]
            case .memory:      return ["memory", "长期记忆", "上下文"]
            case .memoryAudit: return ["audit", "记忆审计", "清理", "去重"]
            case .knowledgeIntake: return ["rag", "knowledge", "知识库", "切块", "文档"]
            case .evidenceCoverage: return ["evidence", "citation", "引用", "来源", "核查"]
            case .favorites:   return ["favorite", "star", "收藏", "星标"]
            case .leaderboard: return ["leaderboard", "rank", "胜率", "排行", "裁判"]
            case .routing:     return ["routing", "blind", "盲测", "路由", "偏好"]
            case .eval:        return ["eval", "benchmark", "评测", "回归"]
            case .scheduler:   return ["cron", "schedule", "定时", "日程", "通知"]
            case .performance: return ["performance", "fps", "cpu", "刷新", "面板", "布局", "每行面板数", "列数", "容错", "思考", "thinking"]
            case .releaseReadiness: return ["release", "发版", "检查清单"]
            case .updates:     return ["sparkle", "update", "版本", "升级", "更新"]
            case .changelog:   return ["changelog", "whats new", "更新日志", "版本记录"]
            case .debugLog:    return ["debug", "log", "网络", "日志", "抓包", "排错"]
            case .privacy:     return ["pii", "privacy", "隐私", "脱敏", "手机号", "邮箱"]
            }
        }

        /// 设置项级子关键字与中英文功能别名：让用户按具体配置项（如「温度」「Bearer」「Keychain」「流式」「脱敏」）直达对应页签。
        var subSettingAliases: [String] {
            switch self {
            case .providers:
                return ["temperature", "温度", "max tokens", "base url", "ollama", "qwen", "通义", "kimi", "glm", "智谱", "openrouter", "groq", "xai", "apple", "本地模型", "端侧", "总结员", "键盘模型", "手表", "api key", "密钥填写"]
            case .modelDoctor:
                return ["连通测试", "401", "429", "超时", "网络诊断", "修复建议", "批量检测"]
            case .prompts:
                return ["变量填充", "快捷复制", "system prompt", "系统提示词", "模板库"]
            case .skills:
                return ["自动触发", "会话绑定", "工具权限", "指令技能"]
            case .connectorHub:
                return ["权限诊断", "日历", "提醒", "连接状态", "集成总览"]
            case .projectLaunchpad:
                return ["准备度", "工作目录", "项目启动台", "上下文检查"]
            case .taskInbox:
                return ["待审批", "失败重试", "异常提醒", "收件箱"]
            case .agentRuns:
                return ["长任务", "工具调用", "步骤回放", "执行记录", "审批记录"]
            case .meetingWorkflow:
                return ["会议模板", "纪要样例", "行动项", "参会人", "录音转写"]
            case .deliverables:
                return ["网页导出", "大纲", "汇报", "文档生成"]
            case .skillPackages:
                return ["导入技能包", "导出技能包", "离线分享", "包预览"]
            case .personas:
                return ["小程序", "miniapp", "置顶助手", "默认模型", "专属角色"]
            case .workflowTemplates:
                return ["调研交付", "红队审稿", "一键安装", "多步流程"]
            case .automationTemplates:
                return ["每日晨报", "竞品追踪", "技术雷达", "定时模板"]
            case .promptQuality:
                return ["重复标题", "变量检查", "输出规范", "模板体检"]
            case .deviceTools:
                return ["苹果提醒", "备忘录权限", "系统授权", "eventkit"]
            case .mcp:
                return ["http", "本地命令", "工具暴露", "第三方工具", "jsonrpc"]
            case .github:
                return ["设备码", "oauth", "分支提交", "代码写入", "token"]
            case .chains:
                return ["prev", "input", "多模型接力", "步骤编排"]
            case .webSearch:
                return ["联网搜索", "实时资料", "网页抓取", "搜索引擎"]
            case .tts:
                return ["音色", "语速", "朗读引擎", "系统语音", "硅基流动", "播报"]
            case .secretStore:
                return ["后端迁移", "json", "本地密钥库", "钥匙串迁移", "安全存储"]
            case .sync:
                return ["云端同步", "跨设备", "cloudkit", "同步开关"]
            case .backup:
                return ["配置迁移", "离线备份", "导入配置", "导出配置"]
            case .usage:
                return ["输入输出", "每日消耗", "费用估算", "按模型统计"]
            case .dashboard:
                return ["成本排行", "走势图", "可视化", "token 趋势"]
            case .costBudget:
                return ["月度上限", "预算告警", "预警阈值", "未知价格", "省钱建议"]
            case .memory:
                return ["记忆注入", "隐私优先", "跨会话记忆", "删除记忆"]
            case .memoryAudit:
                return ["过期记忆", "重复记忆", "置顶记忆", "来源缺口"]
            case .knowledgeIntake:
                return ["大文档", "空文档", "切块质量", "资料健康度"]
            case .evidenceCoverage:
                return ["可信度报告", "事实核查", "证据缺口", "来源覆盖"]
            case .favorites:
                return ["星标回答", "片段收藏", "精选回答"]
            case .leaderboard:
                return ["elo", "盲测排行", "模型对比榜", "裁判胜率"]
            case .routing:
                return ["个人偏好", "自动选模型", "类别路由", "口味画像"]
            case .eval:
                return ["回归测试", "期望关键词", "批量评测", "漂移检测"]
            case .scheduler:
                return ["每天自动", "定时提问", "推送通知", "自动任务"]
            case .performance:
                return ["流式刷新", "节流", "智能开关", "低功耗", "并发上限", "列数布局"]
            case .releaseReadiness:
                return ["版本号", "发版核对", "上线检查", "打包前检查"]
            case .updates:
                return ["检查更新", "自动下载", "安装新版"]
            case .changelog:
                return ["新功能", "修复记录", "版本历史"]
            case .debugLog:
                return ["原始响应", "请求体", "空响应排查", "接口调试"]
            case .privacy:
                return ["身份证", "银行卡", "人名脱敏", "本地模型跳过", "敏感信息"]
            }
        }

        /// 判断当前页签是否命中搜索词(支持空格分隔的多关键词 AND 过滤、子设置别名与温和模糊子序列匹配)。
        func matches(query: String) -> Bool {
            SettingsSearchIndex.score(tab: self, query: query) > 0
        }

        /// 搜索命中的功能项标签:返回页签名 / 子设置别名里包含任一搜索词的条目(去重、最多 `limit` 个),
        /// 用于在页签顶部提示「为什么命中这一页」。
        func matchedSearchTerms(query: String, limit: Int = 4) -> [String] {
            let tokens = query.trimmingCharacters(in: .whitespacesAndNewlines)
                .split(whereSeparator: \.isWhitespace).map(String.init)
            guard !tokens.isEmpty, limit > 0 else { return [] }
            var seen = Set<String>()
            var hits: [String] = []
            let candidates = [label, pillTitle] + searchKeywords + subSettingAliases + [subtitle]
            for candidate in candidates {
                let directHit = tokens.contains(where: { candidate.localizedCaseInsensitiveContains($0) })
                let fuzzyHit = !directHit && tokens.contains(where: {
                    SettingsSearchIndex.isDisciplinedSubsequence(query: $0, in: candidate)
                })
                guard directHit || fuzzyHit else { continue }
                let key = candidate.lowercased()
                guard seen.insert(key).inserted else { continue }
                hits.append(candidate)
                if hits.count >= limit { break }
            }
            return hits
        }

        /// 按关键词过滤并按相关度排序可用页签（空查询保持原序）。
        static func filter(_ tabs: [Tab], query: String) -> [Tab] {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return tabs }
            return SettingsSearchIndex.search(tabs: tabs, query: trimmed).map(\.tab)
        }

        /// 按逻辑分组输出设置目录。搜索态下忽略单组筛选,跨全部 5 组实时汇总并按相关度排优。
        static func groupedSections(
            from tabs: [Tab],
            query: String = "",
            selectedGroup: TabGroup? = nil
        ) -> [TabSection] {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                let targetGroups = selectedGroup.map { [$0] } ?? TabGroup.allCases
                return targetGroups.compactMap { group in
                    let groupTabs = group.tabs(from: tabs)
                    guard !groupTabs.isEmpty else { return nil }
                    return TabSection(group: group, tabs: groupTabs)
                }
            }
            let ranked = SettingsSearchIndex.search(tabs: tabs, query: trimmed)
            let scoreByTab = Dictionary(uniqueKeysWithValues: ranked.map { ($0.tab, $0.score) })
            let matched = Set(scoreByTab.keys)
            let sections: [(section: TabSection, bestScore: Int, groupIndex: Int)] = TabGroup.allCases.enumerated().compactMap { index, group in
                let groupTabs = group.tabs(from: tabs)
                    .filter { matched.contains($0) }
                    .sorted { lhs, rhs in
                        let ls = scoreByTab[lhs] ?? 0
                        let rs = scoreByTab[rhs] ?? 0
                        if ls != rs { return ls > rs }
                        return false
                    }
                guard !groupTabs.isEmpty else { return nil }
                let best = groupTabs.compactMap { scoreByTab[$0] }.max() ?? 0
                return (TabSection(group: group, tabs: groupTabs), best, index)
            }
            return sections
                .sorted { lhs, rhs in
                    if lhs.bestScore != rhs.bestScore { return lhs.bestScore > rhs.bestScore }
                    return lhs.groupIndex < rhs.groupIndex
                }
                .map(\.section)
        }
    }

    /// 42 页设置中心多维搜索与相关度排序引擎（纯值逻辑，双端共用、全单测覆盖）。
    struct SettingsSearchMatch: Identifiable, Equatable, Sendable {
        let tab: Tab
        let score: Int
        let matchedTerms: [String]
        var id: Tab { tab }
    }

    enum SettingsSearchIndex {
        /// 零匹配或快捷跳转推荐的热门高频设置页签。
        static let hotRecommendedTabs: [Tab] = [
            .providers, .modelDoctor, .routing, .costBudget, .sync, .privacy, .performance
        ]

        /// 计算单个页签对查询词的相关度得分（0 = 不匹配）。
        /// 支持多词 AND、页签标题精确/前缀/包含、设置项子别名精确/包含、分组与副标题命中、以及严格受控的缩写子序列模糊匹配。
        static func score(tab: Tab, query: String) -> Int {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return 1 }
            let tokens = trimmed.split(whereSeparator: \.isWhitespace).map { String($0).lowercased() }
            guard !tokens.isEmpty else { return 1 }

            let lowerLabel = tab.label.lowercased()
            let lowerRaw = tab.rawValue.lowercased()
            let lowerKeywords = (tab.searchKeywords + tab.subSettingAliases).map { $0.lowercased() }
            let secondaryFields = [
                tab.subtitle.lowercased(),
                tab.group.title.lowercased(),
                tab.group.shortTitle.lowercased(),
                tab.symbol.lowercased()
            ]

            var totalScore = 0
            for token in tokens {
                let tokenScore = scoreSingleToken(
                    token,
                    lowerLabel: lowerLabel,
                    lowerRaw: lowerRaw,
                    lowerKeywords: lowerKeywords,
                    secondaryFields: secondaryFields
                )
                guard tokenScore > 0 else { return 0 }
                totalScore += tokenScore
            }

            let lowerFull = trimmed.lowercased()
            if lowerLabel == lowerFull || lowerRaw == lowerFull {
                totalScore += 40
            } else if lowerLabel.hasPrefix(lowerFull) || lowerRaw.hasPrefix(lowerFull) {
                totalScore += 20
            }
            return totalScore
        }

        /// 按相关度降序返回匹配页签（同分保持 `tabs` 原始顺序）。
        static func search(tabs: [Tab], query: String) -> [SettingsSearchMatch] {
            let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                return tabs.map { SettingsSearchMatch(tab: $0, score: 1, matchedTerms: []) }
            }
            let scored: [(match: SettingsSearchMatch, originalIndex: Int)] = tabs.enumerated().compactMap { idx, tab in
                let s = score(tab: tab, query: trimmed)
                guard s > 0 else { return nil }
                return (
                    SettingsSearchMatch(
                        tab: tab,
                        score: s,
                        matchedTerms: tab.matchedSearchTerms(query: trimmed, limit: 3)
                    ),
                    idx
                )
            }
            return scored
                .sorted { lhs, rhs in
                    if lhs.match.score != rhs.match.score { return lhs.match.score > rhs.match.score }
                    return lhs.originalIndex < rhs.originalIndex
                }
                .map(\.match)
        }

        private static func scoreSingleToken(
            _ token: String,
            lowerLabel: String,
            lowerRaw: String,
            lowerKeywords: [String],
            secondaryFields: [String]
        ) -> Int {
            if lowerLabel == token || lowerRaw == token { return 100 }
            if lowerLabel.hasPrefix(token) || lowerRaw.hasPrefix(token) { return 82 }
            if lowerLabel.contains(token) || lowerRaw.contains(token) { return 68 }
            if lowerKeywords.contains(where: { $0 == token }) { return 58 }
            if lowerKeywords.contains(where: { $0.hasPrefix(token) }) { return 50 }
            if lowerKeywords.contains(where: { $0.contains(token) }) { return 42 }
            if secondaryFields.contains(where: { $0.contains(token) }) { return 28 }
            if isDisciplinedSubsequence(query: token, in: lowerLabel)
                || isDisciplinedSubsequence(query: token, in: lowerRaw)
                || lowerKeywords.contains(where: { isDisciplinedSubsequence(query: token, in: $0) }) {
                return 16
            }
            return 0
        }

        /// 受控子序列模糊匹配：要求 query 长度 ≥ 2、所有字符按序出现于候选词内且覆盖密度 ≥ 45%，
        /// 既支持 `mddoc`→`modelDoctor`、`kychain`→`keychain`、`prmt`→`prompt`，又杜绝乱码误命中。
        static func isDisciplinedSubsequence(query: String, in candidate: String) -> Bool {
            let q = query.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            let c = candidate.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            guard q.count >= 2, q.count <= c.count else { return false }
            guard (q.count * 100) / max(1, c.count) >= 45 else { return false }
            var qi = q.startIndex
            for ch in c {
                if ch == q[qi] {
                    qi = q.index(after: qi)
                    if qi == q.endIndex { return true }
                }
            }
            return false
        }
    }

    /// 设置页 API Key 输入实时净化与可读反馈策略（纯逻辑，双端可测）。
    enum SettingsAPIKeyFeedbackPolicy {
        struct Evaluation: Equatable, Sendable {
            let sanitizedKey: String
            let strippedBearerPrefix: Bool
            let maskedPreview: String
            let detectedVendorName: String?
            let hintMessage: String
        }

        /// 自动去除首尾空白与误粘贴的 `Bearer ` 前缀，返回脱敏预览与识别出的厂商提示。
        static func evaluate(rawInput: String) -> Evaluation {
            let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
            let lower = trimmed.lowercased()
            let strippedBearer = lower.hasPrefix("bearer ")
            let cleaned = strippedBearer
                ? String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
                : trimmed

            guard !cleaned.isEmpty else {
                return Evaluation(
                    sanitizedKey: "",
                    strippedBearerPrefix: false,
                    maskedPreview: "",
                    detectedVendorName: nil,
                    hintMessage: "密钥仅保存于本机安全存储，不会同步到 iCloud"
                )
            }

            let preview = maskedKeyPreview(cleaned)
            let detected = APIKeySmartDetector.detect(apiKey: cleaned)
            let vendorName = detected?.confidence == .unknown ? nil : detected?.matched.displayName
            var parts: [String] = []
            if strippedBearer {
                parts.append("已自动去除 Bearer 前缀")
            }
            if let vendorName {
                parts.append("格式匹配 \(vendorName)")
            }
            parts.append("指纹 \(preview)")
            return Evaluation(
                sanitizedKey: cleaned,
                strippedBearerPrefix: strippedBearer,
                maskedPreview: preview,
                detectedVendorName: vendorName,
                hintMessage: parts.joined(separator: " · ")
            )
        }

        static func maskedKeyPreview(_ key: String) -> String {
            guard key.count > 10 else {
                return String(repeating: "•", count: max(4, key.count))
            }
            return "\(key.prefix(6))…\(key.suffix(4))"
        }
    }

    @State private var tab: Tab = .providers
    @State private var selectedGroup: TabGroup = .modelsAndConnections
    @State private var collapsedGroups: Set<TabGroup> = []
    @State private var promptLibrary = PromptLibraryStore()
    @State private var settingsSearchQuery = ""
    @AppStorage(KownExperienceMode.storageKey) private var experienceModeRaw: String = KownExperienceMode.pro.rawValue
    @State private var showWorkspaceHub = false
    @State private var showOnboardingWizard = false
    #if os(iOS)
    @Namespace private var mobileTabNamespace
    @Namespace private var mobileGroupNamespace
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @State private var showDirectorySheet = false
    /// 设置内容区的尺寸和右侧安全区。竖屏弹窗右侧留着状态列时，用它把正文放宽到右边缘。
    @State private var mobileContentSize: CGSize = .zero
    @State private var mobileTrailingSafeArea: CGFloat = 0
    /// 紧凑头部折叠态(正文上滑 / 搜索聚焦时折叠分组芯片)。
    @State private var compactHeaderCollapsed = false
    /// 紧凑头部的搜索框是否被放大镜按钮展开。
    @State private var compactSearchExpanded = false

    private var compactHeaderVisibility: CompactHeaderPolicy.Visibility {
        CompactHeaderPolicy.visibility(
            collapsed: compactHeaderCollapsed,
            searchFocused: focusedSearchSlot == .compactHeader,
            searchExpanded: compactSearchExpanded,
            isSearching: isSearchingSettings
        )
    }

    /// Duo 外屏竖屏的时间和 Wi-Fi 在弹窗右上角。标签栏以下已经没有状态图标，正文可以用满整个宽度。
    private var usesTrailingStatusColumn: Bool {
        AdaptiveLayoutPolicy.reclaimsTrailingStatusColumn(
            contentSize: mobileContentSize,
            trailingSafeArea: mobileTrailingSafeArea
        )
    }

    /// Duo 内屏展开双栏设置布局;外屏保持紧凑分组胶囊导航。
    private var usesMobileSplitLayout: Bool {
        Self.usesSplitSettingsLayout(
            horizontal: horizontalSizeClass,
            vertical: verticalSizeClass,
            availableWidth: mobileContentSize.width,
            widthHint: Self.lastMeasuredContentWidth
        )
    }
    #endif
    /// 同一设置页里有多个搜索框(紧凑头部 / 双栏侧栏 / 目录弹窗 / macOS 侧栏),按位置区分焦点。
    private enum SearchFieldSlot: Hashable {
        case compactHeader
        case splitSidebar
        case directory
        case desktop
    }
    @FocusState private var focusedSearchSlot: SearchFieldSlot?
    @State private var tabHistory = TabHistory()
    /// 点「返回上一页签」触发的切换不再入历史栈。
    @State private var isNavigatingBackInHistory = false
    private static let desktopWidth: CGFloat = 960
    private static let desktopHeight: CGFloat = 660
    private static let desktopSheetTopPadding: CGFloat = 14
    private static let quickSearchSuggestions: [String] = ["模型", "预算", "同步", "性能", "隐私"]

    /// 实际展示的 tab — 「软件更新」(Sparkle) 仅 macOS 有,iOS 过滤掉。
    private var availableTabs: [Tab] {
        #if os(macOS)
        return Tab.allCases
        #else
        return Tab.iOSSettingsTabs
        #endif
    }

    /// 可添加的 provider 类型 — iOS 排除 CLI(沙箱起不了子进程)
    private var addableKinds: [ProviderKind] {
        #if os(macOS)
        return ProviderKind.allCases
        #else
        return ProviderKind.allCases.filter { $0 != .cliCommand }
        #endif
    }

    var body: some View {
        Group {
            #if os(iOS)
            mobileBody.kownEraseToAnyView()
            #else
            desktopBody.kownEraseToAnyView()
            #endif
        }
        .onChange(of: settingsSearchQuery) { _, _ in
            selectFirstVisibleTabIfNeeded()
        }
        .onChange(of: tab) { oldTab, newTab in
            if selectedGroup != newTab.group {
                selectedGroup = newTab.group
            }
            collapsedGroups.remove(newTab.group)
            if isNavigatingBackInHistory {
                isNavigatingBackInHistory = false
            } else {
                tabHistory.record(from: oldTab, to: newTab)
            }
        }
        .kownEraseToAnyView()
        .sheet(isPresented: $showWorkspaceHub) {
            WorkspaceHubView(viewModel: viewModel)
        }
        .sheet(isPresented: $showOnboardingWizard) {
            OnboardingWizardView(viewModel: viewModel)
        }
        .kownEraseToAnyView()
    }

    private var experienceMode: KownExperienceMode {
        KownExperienceMode(rawValue: experienceModeRaw) ?? .pro
    }

    private var experienceModeBinding: Binding<KownExperienceMode> {
        Binding(
            get: { experienceMode },
            set: { experienceModeRaw = $0.rawValue }
        )
    }

    /// 根据当前 Lite/Pro 偏好过滤设置分组（搜索态始终跨全部分组展示全部命中项）。
    private var displayedTabSections: [TabSection] {
        guard !isSearchingSettings, experienceMode == .lite else {
            return filteredTabSections
        }
        return filteredTabSections.compactMap { section in
            let liteTabs = section.tabs.filter {
                KownExperienceMode.liteSettingsTabs.contains($0) || $0 == tab
            }
            guard !liteTabs.isEmpty else { return nil }
            return TabSection(group: section.group, tabs: liteTabs)
        }
    }

    private var displayedVisibleGroupTabs: [Tab] {
        if isSearchingSettings || experienceMode == .pro {
            return visibleGroupTabs
        }
        let filtered = visibleGroupTabs.filter {
            KownExperienceMode.liteSettingsTabs.contains($0) || $0 == tab
        }
        return filtered.isEmpty ? visibleGroupTabs : filtered
    }

    /// 顶部一键进入「AI 工作台中心」+「Lite / Pro」渐进体验切换条。
    private var workspaceHubAndModeControls: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                showWorkspaceHub = true
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: "square.grid.2x2.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 26, height: 26)
                        .background(
                            LinearGradient(
                                colors: [Color(red: 0.18, green: 0.52, blue: 0.84), Color(red: 0.10, green: 0.66, blue: 0.56)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            ),
                            in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                        )
                    VStack(alignment: .leading, spacing: 1) {
                        Text("AI 工作台中心")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.primary)
                        Text("4 大分区 · 透传当前会话")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.platformControlBackground.opacity(0.70), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .strokeBorder(Color(red: 0.18, green: 0.52, blue: 0.84).opacity(0.24), lineWidth: 1)
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("kown.settings.openWorkspaceHub")

            Picker("界面体验", selection: experienceModeBinding) {
                ForEach(KownExperienceMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .controlSize(.small)
            .accessibilityLabel("切换轻量或专业界面模式")
        }
    }

    private var normalizedSettingsSearchQuery: String {
        settingsSearchQuery.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private var isSearchingSettings: Bool {
        !normalizedSettingsSearchQuery.isEmpty
    }

    private var filteredTabs: [Tab] {
        Tab.filter(availableTabs, query: normalizedSettingsSearchQuery)
    }

    private var filteredTabSections: [TabSection] {
        Tab.groupedSections(from: availableTabs, query: normalizedSettingsSearchQuery)
    }

    private var visibleGroupTabs: [Tab] {
        if isSearchingSettings {
            return filteredTabs
        }
        return selectedGroup.tabs(from: availableTabs)
    }

    private func selectGroup(_ group: TabGroup) {
        let groupTabs = group.tabs(from: availableTabs)
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            selectedGroup = group
            if let first = groupTabs.first, !groupTabs.contains(tab) {
                tab = first
            }
        }
    }

    private func selectFirstVisibleTabIfNeeded() {
        let tabs = filteredTabs
        guard !tabs.isEmpty, !tabs.contains(tab) else { return }
        withAnimation(.easeInOut(duration: 0.16)) {
            tab = tabs[0]
        }
    }

    private func jumpToHotTab(_ target: Tab) {
        withAnimation(.spring(response: 0.26, dampingFraction: 0.85)) {
            settingsSearchQuery = ""
            selectedGroup = target.group
            collapsedGroups.remove(target.group)
            tab = target
        }
    }

    private var allNonCurrentGroupsCollapsed: Bool {
        let otherGroups = Set(displayedTabSections.map(\.group)).subtracting([tab.group])
        return !otherGroups.isEmpty && otherGroups.isSubset(of: collapsedGroups)
    }

    private func toggleCollapseOtherGroups() {
        let otherGroups = Set(displayedTabSections.map(\.group)).subtracting([tab.group])
        withAnimation(.easeInOut(duration: 0.18)) {
            if allNonCurrentGroupsCollapsed {
                collapsedGroups.removeAll()
            } else {
                collapsedGroups = otherGroups
            }
        }
    }

    private func goBackToPreviousTab() {
        guard let previous = tabHistory.popPrevious(current: tab) else { return }
        isNavigatingBackInHistory = true
        withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
            if selectedGroup != previous.group {
                selectedGroup = previous.group
            }
            collapsedGroups.remove(previous.group)
            tab = previous
        }
    }

    private var desktopBody: some View {
        // 顶部对齐:避免侧栏(高度可能与右栏不一致)被 .center 垂直居中后头部上浮到 sheet 顶被裁。
        HStack(alignment: .top, spacing: 0) {
            desktopSidebar
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(width: 1)
            VStack(spacing: 0) {
                desktopHeader
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(height: 1)
                desktopContent
            }
            .background(SettingsBackdrop())
        }
        .frame(width: Self.desktopWidth, height: Self.desktopHeight, alignment: .topLeading)
    }

    #if os(iOS)
    private var mobileBody: some View {
        NavigationStack {
            mobileAdaptiveLayout
                .onGeometryChange(for: CGSize.self) { proxy in
                    proxy.size
                } action: { size in
                    // ≥ 0.5pt 才写回:折展动画 / 键盘弹出的亚像素抖动不触发整页重算。
                    guard Self.exceedsGeometryTolerance(mobileContentSize, size) else { return }
                    mobileContentSize = size
                    if size.width > 0 { Self.lastMeasuredContentWidth = size.width }
                }
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.safeAreaInsets.trailing
                } action: { inset in
                    guard Self.exceedsGeometryTolerance(mobileTrailingSafeArea, inset) else { return }
                    mobileTrailingSafeArea = inset
                }
            .background(SettingsBackdrop())
            .kownEraseToAnyView()
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("完成") { dismiss() }
                }
                // 右侧是状态列时，系统会把这个按钮放到 Wi-Fi 下面，正好压住标签栏。这时改画在标题行里。
                if tab == .providers && !usesTrailingStatusColumn && !usesMobileSplitLayout {
                    ToolbarItem(placement: .primaryAction) {
                        addProviderMenu
                    }
                }
            }
            .toolbarBackground(.hidden, for: .navigationBar)
            .sheet(isPresented: $showDirectorySheet) {
                mobileDirectorySheet
                    .presentationDetents([.medium, .large])
                    .presentationSizing(.page)
                    .presentationDragIndicator(.visible)
                    .presentationCornerRadius(28)
                    .presentationBackground(.regularMaterial)
                    .presentationContentInteraction(.scrolls)
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    /// 单双栏共用同一棵结构:外层 HStack 第 1 槽是可选侧栏,第 2 槽固定是「头部 + 正文」列。
    /// 折展跨过 620pt 时只切换侧栏与头部,正文 `mobileTabContent` 始终在同一结构位置、
    /// 同一 `.id(tab)` 标识下,当前页签里的编辑态(输入框、滚动位置、展开项)不会被重建丢失。
    private var mobileAdaptiveLayout: some View {
        let split = usesMobileSplitLayout
        return HStack(alignment: .top, spacing: 0) {
            if split {
                mobileSplitSidebar.kownEraseToAnyView()
                Rectangle()
                    .fill(Color.primary.opacity(0.08))
                    .frame(width: 1)
            }
            VStack(spacing: 0) {
                if split {
                    mobileSplitDetailHeader.kownEraseToAnyView()
                    Rectangle()
                        .fill(tab.tint.opacity(0.14))
                        .frame(height: 1)
                } else {
                    mobileTabBar.kownEraseToAnyView()
                }
                if split && isSearchingSettings {
                    settingsSearchHitStrip
                        .padding(.horizontal, 16)
                        .padding(.vertical, 4)
                        .kownEraseToAnyView()
                }
                mobileTabContent
                    // 状态图标停在标签栏上方。正文从标签栏下面开始，右侧空着的那一条也用上。
                    .ignoresSafeArea(.container, edges: (!split && usesTrailingStatusColumn) ? .trailing : [])
                    // 紧凑外屏:正文上滑折叠分组头、下拉展开(simultaneous,不抢子视图滚动)。
                    .simultaneousGesture(compactHeaderDragGesture, including: split ? .subviews : .all)
            }
        }
        .kownEraseToAnyView()
    }

    private var compactHeaderDragGesture: some Gesture {
        DragGesture(minimumDistance: 16)
            .onEnded { value in
                let next = CompactHeaderPolicy.collapsedState(
                    afterDragTranslation: value.translation.height,
                    currentlyCollapsed: compactHeaderCollapsed
                )
                guard next != compactHeaderCollapsed else { return }
                withAnimation(.easeInOut(duration: 0.2)) {
                    compactHeaderCollapsed = next
                }
            }
    }

    private var mobileTabContent: some View {
        resolvedMobileTabView
            // 稳定标识只跟页签走,不随单双栏布局变化。
            .id(tab)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .kownEraseToAnyView()
    }

    private var resolvedMobileTabView: AnyView {
        switch tab {
        case .providers:
            return mobileProvidersList.kownEraseToAnyView()
        case .modelDoctor:
            return ModelDoctorView(viewModel: viewModel).kownEraseToAnyView()
        case .prompts:
            return PromptLibraryView(viewModel: promptLibrary).kownEraseToAnyView()
        case .skills:
            return SkillsLibraryView(store: viewModel.skillsStore, viewModel: viewModel).kownEraseToAnyView()
        case .connectorHub:
            return ConnectorHubView().kownEraseToAnyView()
        case .projectLaunchpad:
            return ProjectLaunchpadView(viewModel: viewModel).kownEraseToAnyView()
        case .taskInbox:
            return TaskInboxView().kownEraseToAnyView()
        case .agentRuns:
            return AgentRunCenterView(embeddedInSettings: true).kownEraseToAnyView()
        case .meetingWorkflow:
            // 设置页仍保留会议闭环样例,但标明这是示例而不是用户自己的会议。
            return MeetingWorkflowView(
                title: MeetingWorkflowExampleCopy.title,
                attendees: MeetingWorkflowExampleCopy.attendees,
                transcript: MeetingWorkflowExampleCopy.transcript,
                embeddedInSettings: true, // pragma: allowlist secret
                isExample: true // pragma: allowlist secret
            ).kownEraseToAnyView()
        case .deliverables:
            return DeliverableStudioView(request: DeliverableRequest(title: "路线图交付物", sourceKind: .research, sourceText: "# 结论\nKown 下一步应把连接器、Agent 运行、会议闭环、交付物和技能包串成闭环。")).kownEraseToAnyView()
        case .skillPackages:
            return SkillPackageMarketView(onInstallPackage: installSkillPackage).kownEraseToAnyView()
        case .personas:
            return PersonaSettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .workflowTemplates:
            return WorkflowTemplateMarketView().kownEraseToAnyView()
        case .automationTemplates:
            return AutomationTemplateHubView(viewModel: viewModel).kownEraseToAnyView()
        case .promptQuality:
            return PromptQualityView(store: promptLibrary).kownEraseToAnyView()
        case .deviceTools:
            return DeviceToolsSettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .mcp:
            return MCPSettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .github:
            return gitHubTab.kownEraseToAnyView()
        case .chains:
            return ChainView().kownEraseToAnyView()
        case .webSearch:
            return WebSearchSettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .tts:
            return TTSSettingsView().kownEraseToAnyView()
        case .secretStore:
            return SecretStoreSettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .sync:
            return ICloudSyncSettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .backup:
            return BackupSettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .usage:
            return UsageSettingsView().kownEraseToAnyView()
        case .dashboard:
            return UsageDashboardView().kownEraseToAnyView()
        case .costBudget:
            return CostBudgetCenterView(viewModel: viewModel).kownEraseToAnyView()
        case .memory:
            return MemorySettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .memoryAudit:
            return MemoryAuditView(viewModel: viewModel).kownEraseToAnyView()
        case .knowledgeIntake:
            return KnowledgeIntakeAuditView(viewModel: viewModel).kownEraseToAnyView()
        case .evidenceCoverage:
            return EvidenceCoverageView(viewModel: viewModel).kownEraseToAnyView()
        case .favorites:
            return FavoritesSettingsView().kownEraseToAnyView()
        case .leaderboard:
            return LeaderboardView(viewModel: viewModel).kownEraseToAnyView()
        case .routing:
            return ModelRoutingSettingsView(viewModel: viewModel).kownEraseToAnyView()
        case .eval:
            return EvalView(viewModel: viewModel).kownEraseToAnyView()
        case .scheduler:
            return SchedulerView(viewModel: viewModel).kownEraseToAnyView()
        case .performance:
            return PerformanceSettingsView().kownEraseToAnyView()
        case .releaseReadiness:
            return ReleaseReadinessView(viewModel: viewModel).kownEraseToAnyView()
        case .updates:
            return EmptyView().kownEraseToAnyView()   // iOS 不展示;.updates 已从 availableTabs 过滤
        case .changelog:
            return ChangelogView(embeddedInSettings: true).kownEraseToAnyView()
        case .debugLog:
            return DebugLogSettingsView().kownEraseToAnyView()
        // MARK: - [PII]
        case .privacy:
            return PrivacySettingsView().kownEraseToAnyView()
        // MARK: - [PII] end
        }
    }

    /// Duo 内屏双栏的左侧:分组目录与实时搜索(右侧详情由 `mobileAdaptiveLayout` 的固定正文槽承载)。
    private var mobileSplitSidebar: some View {
        let sidebarWidth: CGFloat = mobileContentSize.width >= 820 ? 248 : 224
        return VStack(alignment: .leading, spacing: 10) {
            workspaceHubAndModeControls
            settingsSearchField(slot: .splitSidebar)

            if isSearchingSettings {
                HStack(spacing: 6) {
                    Text("匹配 \(filteredTabs.count) 项")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(tab.tint)
                    Spacer(minLength: 0)
                    Button("重置") {
                        settingsSearchQuery = ""
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 4)
            } else if displayedTabSections.count > 1 {
                HStack(spacing: 6) {
                    Text("\(displayedTabSections.count) 大分组 · \(availableTabs.count) 项")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Button(allNonCurrentGroupsCollapsed ? "展开全部" : "只看当前组") {
                        toggleCollapseOtherGroups()
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tab.tint)
                    .buttonStyle(.plain)
                    .accessibilityLabel(allNonCurrentGroupsCollapsed ? "展开全部设置分组" : "折叠其他设置分组")
                }
                .padding(.horizontal, 4)
            }

            ScrollView {
                LazyVStack(alignment: .leading, spacing: 10) {
                    if displayedTabSections.isEmpty {
                        settingsSearchEmptyState
                    } else {
                        ForEach(displayedTabSections) { section in
                            mobileSplitGroupSection(section)
                        }
                    }

                    sidebarStatusCard
                        .padding(.top, 4)
                }
                .padding(.bottom, 16)
            }
            .scrollIndicators(.hidden)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
        .frame(width: sidebarWidth)
        .background(.ultraThinMaterial)
    }

    private func mobileSplitGroupSection(_ section: TabSection) -> some View {
        let collapsed = !isSearchingSettings && collapsedGroups.contains(section.group)
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.18)) {
                    if collapsed {
                        collapsedGroups.remove(section.group)
                    } else {
                        collapsedGroups.insert(section.group)
                    }
                }
            } label: {
                HStack(spacing: 7) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                    Image(systemName: section.group.symbol)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(section.group.tint)
                    Text(section.group.title)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    if collapsed && section.tabs.contains(tab) {
                        Circle()
                            .fill(section.group.tint)
                            .frame(width: 6, height: 6)
                            .accessibilityHidden(true)
                    }
                    Text("\(section.tabs.count)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(section.group.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(section.group.tint.opacity(0.12), in: Capsule())
                }
                .padding(.horizontal, 8)
                .frame(minHeight: 36)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier(section.group.accessibilityIdentifier)

            if !collapsed {
                ForEach(section.tabs) { t in
                    mobileSplitTabRow(t)
                }
            }
        }
    }

    private func mobileSplitTabRow(_ t: Tab) -> some View {
        let selected = tab == t
        return Button {
            withAnimation(.spring(response: 0.25, dampingFraction: 0.84)) {
                tab = t
            }
        } label: {
            HStack(spacing: 9) {
                Image(systemName: t.symbol)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(selected ? .white : t.tint)
                    .frame(width: 28, height: 28)
                    .background(
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(selected ? t.tint : t.tint.opacity(0.12))
                    )
                Text(t.label)
                    .font(.callout.weight(selected ? .bold : .medium))
                    .foregroundStyle(selected ? .primary : .secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                if selected {
                    Circle()
                        .fill(t.tint)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 8)
            .frame(minHeight: 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? t.tint.opacity(0.13) : Color.clear)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? t.tint.opacity(0.28) : Color.clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t.label)
        .accessibilityIdentifier(t.settingsTabAccessibilityIdentifier)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var mobileSplitDetailHeader: some View {
        HStack(alignment: .center, spacing: 11) {
            if let previous = tabHistory.previous {
                Button {
                    goBackToPreviousTab()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(previous.tint)
                        .frame(width: 40, height: 44)
                        .background(previous.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回上一页签：\(previous.label)")
                .accessibilityIdentifier("kown.settings.historyBack")
            }

            ZStack {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tab.tint.opacity(0.24), tab.tint.opacity(0.09)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: tab.symbol)
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(tab.tint)
            }
            .frame(width: 38, height: 38)
            .overlay {
                RoundedRectangle(cornerRadius: 13, style: .continuous)
                    .strokeBorder(tab.tint.opacity(0.22), lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tab.label)
                        .font(.headline.weight(.bold))
                        .lineLimit(1)
                    Text(tab.group.shortTitle)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tab.group.tint)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(tab.group.tint.opacity(0.12), in: Capsule())
                }
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 8)

            if tab == .providers {
                addProviderMenu
                    .labelStyle(.titleAndIcon)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 38)
                    .background(tab.tint, in: Capsule())
                    .accessibilityIdentifier("kown.settings.addProvider")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.thinMaterial)
    }

    private var mobileTabBar: some View {
        let visibility = compactHeaderVisibility
        return ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: CompactHeaderPolicy.rowSpacing) {
                mobileCompactTitleRow(showsSubtitle: visibility.showsSubtitle)
                    .kownEraseToAnyView()

                if visibility.showsSearchField {
                    settingsSearchField(slot: .compactHeader)
                        .transition(.move(edge: .top).combined(with: .opacity))
                }

                if isSearchingSettings {
                    if filteredTabs.isEmpty {
                        settingsSearchEmptyState
                            .padding(.vertical, 2)
                    } else {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 7) {
                                ForEach(filteredTabs) { t in
                                    mobileTabPill(t, showGroupTag: true)
                                        .id(t.id)
                                }
                            }
                            .padding(.horizontal, 14)
                            .padding(.vertical, 2)
                        }
                        .padding(.horizontal, -14)
                        settingsSearchHitStrip
                    }
                } else {
                    if visibility.showsGroupChips {
                        mobileGroupChipRow
                            .transition(.move(edge: .top).combined(with: .opacity))
                    }

                    // 当前分组内的设置页签胶囊(折叠态也保留,一指切页签)。
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 7) {
                            ForEach(displayedVisibleGroupTabs) { t in
                                mobileTabPill(t, showGroupTag: false)
                                    .id(t.id)
                            }
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 2)
                    }
                    .padding(.horizontal, -14)
                }
            }
            .padding(.horizontal, 14)
            .padding(.top, 4)
            .padding(.bottom, 6)
            .background {
                Rectangle()
                    .fill(.ultraThinMaterial)
                    .ignoresSafeArea(.container, edges: .horizontal)
            }
            .overlay(alignment: .bottom) {
                Rectangle()
                    .fill(tab.tint.opacity(0.16))
                    .frame(height: 1)
                    .ignoresSafeArea(.container, edges: .horizontal)
            }
            .onChange(of: tab) { _, newTab in
                withAnimation(.easeInOut(duration: 0.18)) {
                    proxy.scrollTo(newTab.id, anchor: .center)
                }
            }
            .kownEraseToAnyView()
            .onChange(of: focusedSearchSlot) { _, slot in
                // 失焦且没有搜索词时收起搜索框,头部回到最省空间的形态。
                guard slot != .compactHeader, !isSearchingSettings else { return }
                withAnimation(.easeInOut(duration: 0.18)) {
                    compactSearchExpanded = false
                }
            }
        }
    }

    /// 紧凑头部标题行:返回上一页签 / 图标、标题(轻点切换折叠)、搜索、快捷菜单、目录。
    private func mobileCompactTitleRow(showsSubtitle: Bool) -> some View {
        HStack(spacing: 8) {
            if let previous = tabHistory.previous {
                Button {
                    goBackToPreviousTab()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(previous.tint)
                        .frame(width: 36, height: 44)
                        .background(previous.tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回上一页签：\(previous.label)")
                .accessibilityIdentifier("kown.settings.historyBack")
            } else {
                SettingsAppIcon()
                    .frame(width: 28, height: 28)
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(tab.tint.opacity(0.18), lineWidth: 1)
                    }
            }

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tab.label)
                        .font(.subheadline.weight(.bold))
                        .lineLimit(1)
                    Text(tab.group.shortTitle)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tab.group.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tab.group.tint.opacity(0.12), in: Capsule())
                        .lineLimit(1)
                }
                if showsSubtitle {
                    Text(headerSubtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.86)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture {
                withAnimation(.easeInOut(duration: 0.2)) {
                    compactHeaderCollapsed.toggle()
                }
            }
            .accessibilityAddTraits(.isButton)
            .accessibilityHint(compactHeaderCollapsed ? "展开设置分组" : "折叠设置分组")

            Spacer(minLength: 0)

            if !compactHeaderVisibility.showsSearchField {
                mobileHeaderIconButton(symbol: "magnifyingglass", tint: tab.tint) {
                    withAnimation(.easeInOut(duration: 0.18)) {
                        compactSearchExpanded = true
                    }
                    focusedSearchSlot = .compactHeader
                }
                .accessibilityLabel("搜索设置")
                .accessibilityIdentifier("kown.settings.searchToggle")
            }

            mobileQuickMenu

            mobileHeaderIconButton(symbol: "square.grid.2x2", tint: selectedGroup.tint) {
                showDirectorySheet = true
            }
            .accessibilityLabel("展开全部设置分组目录")
            .accessibilityIdentifier("kown.settings.directory")

            if tab == .providers && usesTrailingStatusColumn {
                addProviderMenu
                    .labelStyle(.iconOnly)
                    .font(.headline.weight(.bold))
                    .foregroundStyle(tab.tint)
                    .frame(width: 40, height: 44)
                    .background(tab.tint.opacity(0.12), in: Circle())
                    .contentShape(Circle())
                    .accessibilityIdentifier("kown.settings.addProvider")
            }
        }
    }

    private func mobileHeaderIconButton(symbol: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 40, height: 44)
                .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    /// 外屏把「AI 工作台中心」大卡与 Lite/Pro 分段收进一个菜单,省出约 80pt 正文高度。
    private var mobileQuickMenu: some View {
        Menu {
            Button {
                showWorkspaceHub = true
            } label: {
                Label("AI 工作台中心", systemImage: "square.grid.2x2.fill")
            }
            .accessibilityIdentifier("kown.settings.openWorkspaceHub")

            Picker("界面体验", selection: experienceModeBinding) {
                ForEach(KownExperienceMode.allCases) { mode in
                    Text(mode.label).tag(mode)
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Color(red: 0.18, green: 0.52, blue: 0.84))
                .frame(width: 40, height: 44)
                .background(Color(red: 0.18, green: 0.52, blue: 0.84).opacity(0.11), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .accessibilityLabel("AI 工作台与界面体验（当前：\(experienceMode.label)）")
        .accessibilityIdentifier("kown.settings.quickMenu")
    }

    /// 第一层:5 个逻辑分组芯片,先选大类再看 7-9 个子项,避免 41 个平铺胶囊无限横滑。
    private var mobileGroupChipRow: some View {
        ScrollViewReader { groupProxy in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(TabGroup.allCases) { group in
                        let count = group.tabs(from: availableTabs).count
                        if count > 0 {
                            mobileGroupChip(group, count: count)
                                .id(group.id)
                        }
                    }
                }
                .padding(.horizontal, 14)
            }
            .padding(.horizontal, -14)
            .onChange(of: selectedGroup) { _, newGroup in
                withAnimation(.easeInOut(duration: 0.18)) {
                    groupProxy.scrollTo(newGroup.id, anchor: .center)
                }
            }
        }
    }

    /// 搜索时在页签顶部展示当前页签命中的功能项标签,说明「为什么搜到这一页」。
    @ViewBuilder
    private var settingsSearchHitStrip: some View {
        let hits = tab.matchedSearchTerms(query: normalizedSettingsSearchQuery)
        if !hits.isEmpty {
            HStack(spacing: 6) {
                Image(systemName: "text.magnifyingglass")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tab.tint)
                Text("「\(tab.pillTitle)」命中")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                ForEach(hits, id: \.self) { hit in
                    Text(hit)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(tab.tint)
                        .lineLimit(1)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(tab.tint.opacity(0.12), in: Capsule())
                }
                Spacer(minLength: 0)
            }
            .frame(minHeight: CompactHeaderPolicy.searchHitRowHeight)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("kown.settings.searchHits")
        }
    }

    private func mobileGroupChip(_ group: TabGroup, count: Int) -> some View {
        let active = selectedGroup == group
        return Button {
            selectGroup(group)
        } label: {
            HStack(spacing: 5) {
                Image(systemName: group.symbol)
                    .font(.system(size: 11, weight: .bold))
                Text(group.shortTitle)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Text("\(count)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        (active ? Color.white.opacity(0.22) : group.tint.opacity(0.14)),
                        in: Capsule()
                    )
            }
            .foregroundStyle(active ? Color.white : group.tint)
            .padding(.horizontal, 10)
            .frame(minHeight: 36)
            .background {
                if active {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [group.tint, group.tint.opacity(0.76)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .matchedGeometryEffect(id: "mobile-selected-group", in: mobileGroupNamespace)
                } else {
                    Capsule(style: .continuous)
                        .fill(group.tint.opacity(0.10))
                }
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(active ? Color.white.opacity(0.25) : group.tint.opacity(0.20), lineWidth: 1)
            }
            // 视觉高度保持紧凑 36pt,上下扩展到 44pt 触控热区。
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(group.title)，共 \(count) 项")
        .accessibilityIdentifier(group.accessibilityIdentifier)
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func mobileTabPill(_ t: Tab, showGroupTag: Bool = false) -> some View {
        let selected = tab == t
        return Button {
            withAnimation(.spring(response: 0.28, dampingFraction: 0.82)) {
                tab = t
            }
        } label: {
            // 图标旁显示短中文标签,方便找到「定时任务」「导入/导出」等入口。
            HStack(spacing: 6) {
                Image(systemName: t.symbol)
                    .font(.system(size: 13, weight: .bold))
                Text(t.pillTitle)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                if showGroupTag {
                    Text(t.group.shortTitle)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(selected ? Color.white.opacity(0.86) : t.group.tint)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            (selected ? Color.white.opacity(0.18) : t.group.tint.opacity(0.12)),
                            in: Capsule()
                        )
                }
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .padding(.horizontal, 12)
            .frame(minWidth: 44, minHeight: 44)
            .background {
                Capsule(style: .continuous)
                    .fill(Color.platformControlBackground.opacity(selected ? 0 : 0.72))
                if selected {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [t.tint, t.tint.opacity(0.72)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .matchedGeometryEffect(id: "mobile-selected-tab", in: mobileTabNamespace)
                }
            }
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(selected ? Color.white.opacity(0.28) : Color.primary.opacity(0.08), lineWidth: 1)
            }
            .shadow(color: selected ? t.tint.opacity(0.24) : .clear, radius: 12, x: 0, y: 7)
            .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(t.label)
        .accessibilityIdentifier(t.settingsTabAccessibilityIdentifier)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    /// 紧凑外屏下的全部分组索引弹窗:一屏纵向扫览 5 个分组与全部配置页说明。
    private var mobileDirectorySheet: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    settingsSearchField(slot: .directory)
                        .avoidsStatusColumnTopBand()

                    if filteredTabSections.isEmpty {
                        settingsSearchEmptyState
                    } else {
                        ForEach(filteredTabSections) { section in
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Image(systemName: section.group.symbol)
                                        .font(.caption.weight(.bold))
                                        .foregroundStyle(section.group.tint)
                                        .frame(width: 24, height: 24)
                                        .background(section.group.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(section.group.title)
                                            .font(.subheadline.weight(.bold))
                                        Text(section.group.summary)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer(minLength: 8)
                                    Text("\(section.tabs.count) 项")
                                        .font(.caption2.weight(.bold))
                                        .monospacedDigit()
                                        .foregroundStyle(section.group.tint)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(section.group.tint.opacity(0.12), in: Capsule())
                                }

                                VStack(spacing: 6) {
                                    ForEach(section.tabs) { t in
                                        let isCurrent = tab == t
                                        Button {
                                            tab = t
                                            selectedGroup = t.group
                                            showDirectorySheet = false
                                        } label: {
                                            HStack(spacing: 10) {
                                                Image(systemName: t.symbol)
                                                    .font(.system(size: 14, weight: .bold))
                                                    .foregroundStyle(isCurrent ? .white : t.tint)
                                                    .frame(width: 32, height: 32)
                                                    .background(
                                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                            .fill(isCurrent ? t.tint : t.tint.opacity(0.12))
                                                    )
                                                VStack(alignment: .leading, spacing: 2) {
                                                    Text(t.label)
                                                        .font(.subheadline.weight(.semibold))
                                                        .foregroundStyle(.primary)
                                                    Text(t.subtitle)
                                                        .font(.caption2)
                                                        .foregroundStyle(.secondary)
                                                        .lineLimit(1)
                                                }
                                                Spacer(minLength: 8)
                                                if isCurrent {
                                                    Image(systemName: "checkmark.circle.fill")
                                                        .foregroundStyle(t.tint)
                                                } else {
                                                    Image(systemName: "chevron.right")
                                                        .font(.caption2.weight(.bold))
                                                        .foregroundStyle(.tertiary)
                                                }
                                            }
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 8)
                                            .frame(minHeight: 48)
                                            .background(
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .fill(isCurrent ? t.tint.opacity(0.11) : Color.platformControlBackground.opacity(0.55))
                                            )
                                            .overlay {
                                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                                    .strokeBorder(isCurrent ? t.tint.opacity(0.28) : Color.primary.opacity(0.06), lineWidth: 1)
                                            }
                                            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                            .padding(12)
                            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay {
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(section.group.tint.opacity(0.14), lineWidth: 1)
                            }
                        }
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
            }
            .reclaimsStatusColumnBelowTopBand(topBandHeight: 96)
            .background(SettingsBackdrop())
            .navigationTitle("设置目录")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { showDirectorySheet = false }
                }
            }
        }
    }

    private var mobileProvidersList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                mobileProviderHero
                mobileProviderMetrics

                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("模型厂商卡片")
                            .font(.headline.weight(.bold))
                        Text("右侧开关可一键启停，点卡片编辑模型、Key 与 Council 角色。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    Text("\(viewModel.providers.filter(\.enabled).count)/\(viewModel.providers.count) 启用")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(tab.tint)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(tab.tint.opacity(0.12), in: Capsule(style: .continuous))
                }

                if viewModel.providers.isEmpty {
                    mobileEmptyProvidersCard
                } else {
                    let columns = [GridItem(.adaptive(minimum: 310), spacing: 12, alignment: .top)]
                    LazyVGrid(columns: columns, spacing: 12) {
                        ForEach($viewModel.providers) { $cfg in
                            MobileProviderCardTile(
                                config: $cfg,
                                onToggleEnabled: { viewModel.saveProviders() },
                                destination: {
                                    MobileProviderEditorView(
                                        config: $cfg,
                                        onDelete: {
                                            viewModel.removeProvider(cfg.id)
                                        },
                                        onSave: {
                                            viewModel.saveProviders()
                                        },
                                        onToggleChair: { newValue in
                                            viewModel.setChair(cfg.id, isChair: newValue)
                                        },
                                        onToggleSummary: { newValue in
                                            viewModel.setSummary(cfg.id, isSummary: newValue)
                                        },
                                        onToggleKeyboard: { newValue in
                                            viewModel.setKeyboardModel(cfg.id, newValue)
                                        }
                                    )
                                }
                            )
                        }
                    }
                }

                watchSyncCard
                // AI 键盘:配置共享开关(卡片实现在 KeyboardConfigBridge.swift,此处只挂一行)。
                KeyboardBridgeSettingsCard { viewModel.setKeyboardBridgeEnabled($0) }
            }
            .padding(.horizontal, 14)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    @State private var watchSyncDone = false
    /// Apple Watch 独立表盘:把当前 OpenAI 兼容模型推送到表盘(共享 App Group)。
    private var watchSyncCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "applewatch")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tab.tint)
                    .frame(width: 28, height: 28)
                    .background(tab.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text("Apple Watch 同步")
                    .font(.headline)
            }
            Text("把一个 OpenAI 兼容、已填 API Key 的模型同步给表盘,即可在手表上独立提问(语音输入 + 朗读回答)。改动模型会自动同步,也可手动推送。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Button {
                watchSyncDone = viewModel.syncWatchProvider()
            } label: {
                Label(watchSyncDone ? "已同步到表盘" : "同步到 Apple Watch",
                      systemImage: watchSyncDone ? "checkmark.circle.fill" : "arrow.up.circle")
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity)
                    .frame(minHeight: 40)
            }
            .buttonStyle(.borderedProminent)
            .tint(watchSyncDone ? .green : tab.tint)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tab.tint.opacity(0.14), lineWidth: 1)
        }
    }

    private var mobileProviderHero: some View {
        let total = viewModel.providers.count
        let enabled = viewModel.providers.filter(\.enabled).count
        let readyCount = viewModel.providers.filter { cfg in
            ProviderCardSummary.make(config: cfg, hasStoredKey: KeychainStore.hasKey(id: cfg.id)).readiness == .ready
        }.count
        let tint = enabled == 0 ? Color.orange : tab.tint
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.24), tint.opacity(0.08)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    Image(systemName: enabled == 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(tint)
                }
                .frame(width: 44, height: 44)
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .strokeBorder(tint.opacity(0.22), lineWidth: 1)
                }

                VStack(alignment: .leading, spacing: 3) {
                    Text(enabled == 0 ? "先启用一个模型" : "模型配置已就绪")
                        .font(.headline.weight(.bold))
                    Text(enabled == 0 ? "添加或打开任意 Provider 后即可开始对话。" : "\(readyCount) 家已就绪，共 \(enabled)/\(total) 家启用。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }

                Spacer(minLength: 4)

                if enabled == 0 {
                    Button {
                        showOnboardingWizard = true
                    } label: {
                        Label("快配", systemImage: "bolt.shield.fill")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 36)
                            .background(tint, in: Capsule())
                    }
                    .buttonStyle(.plain)
                }

                addProviderMenu
                    .labelStyle(.iconOnly)
                    .font(.headline.weight(.bold))
                    .frame(width: 44, height: 44)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(tint.opacity(0.22), lineWidth: 1)
                    }
                    .foregroundStyle(tint)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        }
        .shadow(color: tint.opacity(0.06), radius: 12, x: 0, y: 8)
    }

    private var mobileProviderMetrics: some View {
        let enabled = viewModel.providers.filter(\.enabled).count
        let total = viewModel.providers.count
        let chair = viewModel.providers.first(where: \.isChair)?.displayName ?? "未设置"
        let summary = viewModel.providers.first(where: \.isSummary)?.displayName ?? "未设置"
        let totalKnownModels = viewModel.providers.reduce(0) { sum, cfg in
            sum + max(1, ProviderModelCatalog.knownModels(for: cfg).count)
        }
        return BalancedMetricLayout(minimumItemWidth: 148, spacing: 10) {
            mobileMetricCard(title: "可用厂商", value: "\(enabled)/\(total)", icon: "bolt.fill", color: enabled == 0 ? .orange : .green)
            mobileMetricCard(title: "Chair 主席", value: chair, icon: "crown.fill", color: .orange)
            mobileMetricCard(title: "Summary", value: summary, icon: "list.bullet.rectangle.fill", color: .teal)
            mobileMetricCard(title: "目录模型", value: "\(totalKnownModels) 个", icon: "cpu", color: .blue)
        }
    }

    private func mobileMetricCard(title: String, value: String, icon: String, color: Color) -> some View {
        HStack(spacing: 9) {
            Image(systemName: icon)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(color)
                .frame(width: 30, height: 30)
                .background(color.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 2) {
                Text(value)
                    .font(.subheadline.weight(.bold))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .minimumScaleFactor(0.76)
                    .monospacedDigit()
                Text(title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(color.opacity(0.14), lineWidth: 1)
        }
    }

    private var mobileEmptyProvidersCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(.system(size: 30, weight: .bold))
                .foregroundStyle(Color.orange)
                .frame(width: 64, height: 64)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text("还没有 Provider")
                .font(.headline)
            Text("添加 OpenAI 兼容、Anthropic 或 Gemini Provider 后即可开始使用。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            addProviderMenu
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
        }
        .padding(28)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }
    #endif

    private func settingsSearchField(slot: SearchFieldSlot) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption.weight(.semibold))
                .foregroundStyle(isSearchingSettings ? tab.tint : .secondary)
                .accessibilityHidden(true)
            TextField("搜索设置、功能项或别名(如 温度、预算、同步…)", text: $settingsSearchQuery)
                .textFieldStyle(.plain)
                .focused($focusedSearchSlot, equals: slot)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                #endif
                .onSubmit {
                    if let top = filteredTabs.first {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            tab = top
                            selectedGroup = top.group
                        }
                        #if os(iOS)
                        if slot == .directory {
                            showDirectorySheet = false
                        }
                        #endif
                    }
                }
                #if os(macOS)
                .onKeyPress(.escape) {
                    guard isSearchingSettings else { return .ignored }
                    settingsSearchQuery = ""
                    return .handled
                }
                #endif
            if isSearchingSettings {
                Text("\(filteredTabs.count)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(filteredTabs.isEmpty ? Color.orange : tab.tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(
                        (filteredTabs.isEmpty ? Color.orange : tab.tint).opacity(0.12),
                        in: Capsule()
                    )
                Button {
                    settingsSearchQuery = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                        #if os(iOS)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                        #endif
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空设置搜索")
            }
        }
        .font(.callout)
        .padding(.horizontal, 10)
        #if os(iOS)
        .frame(minHeight: 40)
        #else
        .padding(.vertical, 8)
        #endif
        .background(Color.platformControlBackground.opacity(0.62), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 13, style: .continuous)
                .strokeBorder(isSearchingSettings ? tab.tint.opacity(0.28) : Color.primary.opacity(0.08), lineWidth: 1)
        }
        .accessibilityLabel("搜索设置")
        .accessibilityIdentifier("kown.settings.search")
    }

    private var settingsSearchEmptyState: some View {
        let hotTabs = SettingsSearchIndex.hotRecommendedTabs.filter { availableTabs.contains($0) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
                Text("未找到「\(normalizedSettingsSearchQuery)」相关设置")
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Button {
                    settingsSearchQuery = ""
                } label: {
                    Text("一键清空")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        #if os(iOS)
                        .frame(minHeight: 36)
                        #endif
                        .background(tab.tint, in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清空设置搜索关键词")
                .accessibilityIdentifier("kown.settings.clearEmptySearch")
            }
            .font(.caption.weight(.semibold))

            VStack(alignment: .leading, spacing: 6) {
                Text("热门设置直达")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(hotTabs) { target in
                            Button {
                                jumpToHotTab(target)
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: target.symbol)
                                        .font(.system(size: 11, weight: .bold))
                                        .foregroundStyle(target.tint)
                                    Text(target.label)
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.primary)
                                }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 6)
                                #if os(iOS)
                                .frame(minHeight: 36)
                                #endif
                                .background(target.tint.opacity(0.11), in: Capsule())
                                .overlay {
                                    Capsule().strokeBorder(target.tint.opacity(0.22), lineWidth: 1)
                                }
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("直达设置：\(target.label)")
                        }
                    }
                }
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.quickSearchSuggestions, id: \.self) { keyword in
                        Button {
                            settingsSearchQuery = keyword
                        } label: {
                            Text("# \(keyword)")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.platformControlBackground.opacity(0.76), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("尝试搜索 \(keyword)")
                    }
                }
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var desktopSidebar: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(spacing: 12) {
                SettingsAppIcon()
                .frame(width: 40, height: 40)
                .shadow(color: Color.primary.opacity(0.10), radius: 12, x: 0, y: 6)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Kown")
                        .font(.system(.headline, design: .rounded).weight(.bold))
                    Text("偏好设置 · \(availableTabs.count) 项")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                }
            }

            workspaceHubAndModeControls

            settingsSearchField(slot: .desktop)

            if !isSearchingSettings && displayedTabSections.count > 1 {
                HStack(spacing: 6) {
                    Text("\(displayedTabSections.count) 个分组")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .monospacedDigit()
                    Spacer(minLength: 0)
                    Button(allNonCurrentGroupsCollapsed ? "展开全部" : "只看当前组") {
                        toggleCollapseOtherGroups()
                    }
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tab.tint)
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 6)
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 11) {
                    if displayedTabSections.isEmpty {
                        settingsSearchEmptyState
                    } else {
                        ForEach(displayedTabSections) { section in
                            desktopTabSection(section)
                        }
                    }

                    if experienceMode == .lite && !isSearchingSettings {
                        Button {
                            experienceModeRaw = KownExperienceMode.pro.rawValue
                        } label: {
                            Label("切换到专业模式 (查看全部 \(availableTabs.count) 项)", systemImage: "slider.horizontal.3")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 6)
                    }

                    sidebarStatusCard
                }
                .padding(.bottom, 4)
            }
            .scrollIndicators(.automatic)
        }
        // macOS sheet 会压在宿主窗口工具栏下方,这里额外下移,避免顶部控件贴边或被裁。
        .padding(.top, Self.desktopSheetTopPadding)
        .padding(.leading, 18)
        .padding(.trailing, 16)
        .padding(.bottom, 16)
        .frame(width: 242)
        .background(.ultraThinMaterial)
    }

    private func desktopTabSection(_ section: TabSection) -> some View {
        let collapsed = !isSearchingSettings && collapsedGroups.contains(section.group)
        return VStack(alignment: .leading, spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    if collapsed {
                        collapsedGroups.remove(section.group)
                    } else {
                        collapsedGroups.insert(section.group)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(collapsed ? 0 : 90))
                    Image(systemName: section.group.symbol)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(section.group.tint)
                    Text(section.group.title)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    if collapsed && section.tabs.contains(tab) {
                        Circle()
                            .fill(section.group.tint)
                            .frame(width: 6, height: 6)
                    }
                    Text("\(section.tabs.count)")
                        .font(.caption2.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(section.group.tint)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1)
                        .background(section.group.tint.opacity(0.12), in: Capsule())
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if !collapsed {
                ForEach(section.tabs) { t in
                    desktopTabButton(t)
                }
            }
        }
    }

    private func desktopTabButton(_ t: Tab) -> some View {
        let selected = tab == t
        return Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                tab = t
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: t.symbol)
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 22, height: 22)
                    .foregroundStyle(selected ? t.tint : .secondary)
                Text(t.label)
                    .font(.callout.weight(selected ? .semibold : .medium))
                    .foregroundStyle(selected ? .primary : .secondary)
                Spacer(minLength: 0)
                if selected {
                    Circle()
                        .fill(t.tint)
                        .frame(width: 6, height: 6)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? t.tint.opacity(0.13) : Color.clear)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? t.tint.opacity(0.26) : Color.clear, lineWidth: 1)
            }
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .help(t.label)
    }

    private var sidebarStatusCard: some View {
        let enabled = viewModel.providers.filter(\.enabled).count
        let total = viewModel.providers.count
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: enabled == 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .foregroundStyle(enabled == 0 ? .orange : .green)
                Text(enabled == 0 ? "需要启用模型" : "模型可用")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(enabled == 0 ? .orange : .green)
            }
            Text("\(enabled)/\(total) 家 Provider 已启用")
                .font(.caption)
                .foregroundStyle(.secondary)
                .monospacedDigit()
            if let chair = viewModel.providers.first(where: \.isChair) {
                Text("Chair · \(chair.displayName)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.58), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var desktopHeader: some View {
        HStack(alignment: .center, spacing: 14) {
            if let previous = tabHistory.previous {
                Button {
                    goBackToPreviousTab()
                } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(previous.tint)
                        .frame(width: 30, height: 30)
                        .background(previous.tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("返回上一页签：\(previous.label)")
                .accessibilityLabel("返回上一页签：\(previous.label)")
            }

            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tab.tint.opacity(0.24), tab.tint.opacity(0.10)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: tab.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(tab.tint)
            }
            .frame(width: 44, height: 44)
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(tab.tint.opacity(0.22), lineWidth: 1)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text(tab.label)
                        .font(.system(.title3, design: .rounded).weight(.bold))
                    Label(tab.group.title, systemImage: tab.group.symbol)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(tab.group.tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(tab.group.tint.opacity(0.12), in: Capsule())
                }
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 16)

            if tab == .providers {
                activeBadge
                Button {
                    showOnboardingWizard = true
                } label: {
                    Label("粘贴 Key 快配", systemImage: "bolt.shield.fill")
                }
                .buttonStyle(.bordered)
                .controlSize(.large)
                addProviderMenu
                    .menuStyle(.borderlessButton)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                    .fixedSize()
            }

            Button("完成") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .buttonStyle(.bordered)
                .controlSize(.large)
                .accessibilityLabel("完成并关闭设置")
        }
        .padding(.horizontal, 20)
        // 与侧栏一致:避开宿主窗口工具栏下缘,给顶部标题和按钮留出呼吸感。
        .padding(.top, Self.desktopSheetTopPadding)
        .padding(.bottom, 13)
        .background(.thinMaterial)
    }

    @ViewBuilder
    private var desktopContent: some View {
        Group {
            switch tab {
            case .providers:
                providersList
            case .modelDoctor:
                ModelDoctorView(viewModel: viewModel)
            case .prompts:
                PromptLibraryView(viewModel: promptLibrary)
            case .skills:
                SkillsLibraryView(store: viewModel.skillsStore, viewModel: viewModel)
            case .connectorHub:
                ConnectorHubView()
            case .projectLaunchpad:
                ProjectLaunchpadView(viewModel: viewModel)
            case .taskInbox:
                TaskInboxView()
            case .agentRuns:
                AgentRunCenterView(embeddedInSettings: true)
            case .meetingWorkflow:
                // 桌面设置同样使用会议闭环样例,并打开示例模式以免误当成真实会议。
                MeetingWorkflowView(
                    title: MeetingWorkflowExampleCopy.title,
                    attendees: MeetingWorkflowExampleCopy.attendees,
                    transcript: MeetingWorkflowExampleCopy.transcript,
                    embeddedInSettings: true, // pragma: allowlist secret
                    isExample: true // pragma: allowlist secret
                )
            case .deliverables:
                DeliverableStudioView(request: DeliverableRequest(title: "路线图交付物", sourceKind: .research, sourceText: "# 结论\nKown 下一步应把连接器、Agent 运行、会议闭环、交付物和技能包串成闭环。"))
            case .skillPackages:
                SkillPackageMarketView(onInstallPackage: installSkillPackage)
            case .personas:
                PersonaSettingsView(viewModel: viewModel)
            case .workflowTemplates:
                WorkflowTemplateMarketView()
            case .automationTemplates:
                AutomationTemplateHubView(viewModel: viewModel)
            case .promptQuality:
                PromptQualityView(store: promptLibrary)
            case .deviceTools:
                DeviceToolsSettingsView(viewModel: viewModel)
            case .mcp:
                MCPSettingsView(viewModel: viewModel)
            case .github:
                gitHubTab
            case .chains:
                ChainView()
            case .webSearch:
                WebSearchSettingsView(viewModel: viewModel)
            case .tts:
                TTSSettingsView()
            case .secretStore:
                SecretStoreSettingsView(viewModel: viewModel)
            case .sync:
                ICloudSyncSettingsView(viewModel: viewModel)
            case .backup:
                BackupSettingsView(viewModel: viewModel)
            case .usage:
                UsageSettingsView()
            case .dashboard:
                UsageDashboardView()
            case .costBudget:
                CostBudgetCenterView(viewModel: viewModel)
            case .memory:
                MemorySettingsView(viewModel: viewModel)
            case .memoryAudit:
                MemoryAuditView(viewModel: viewModel)
            case .knowledgeIntake:
                KnowledgeIntakeAuditView(viewModel: viewModel)
            case .evidenceCoverage:
                EvidenceCoverageView(viewModel: viewModel)
            case .favorites:
                FavoritesSettingsView()
            case .leaderboard:
                LeaderboardView(viewModel: viewModel)
            case .routing:
                ModelRoutingSettingsView(viewModel: viewModel)
            case .eval:
                EvalView(viewModel: viewModel)
            case .scheduler:
                SchedulerView(viewModel: viewModel)
            case .performance:
                PerformanceSettingsView()
            case .releaseReadiness:
                ReleaseReadinessView(viewModel: viewModel)
            case .updates:
                #if os(macOS)
                UpdateSettingsView(onRequestUpdate: {
                    // 先关掉设置 sheet,再触发 Sparkle —— 否则 modal sheet 挡住安装/重启的 terminate。
                    dismiss()
                    UpdaterService.shared.checkForUpdates()
                })
                #else
                EmptyView()
                #endif
            case .changelog:
                ChangelogView(embeddedInSettings: true)
            case .debugLog:
                DebugLogSettingsView()
            // MARK: - [PII]
            case .privacy:
                PrivacySettingsView()
            // MARK: - [PII] end
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var tabBar: some View {
        HStack(spacing: 8) {
            // 标签放得下就显示「图标+文字」,放不下就退化成「只显示图标」(文字进 tooltip),
            // 永远不换行 / 不挤成两行。
            ViewThatFits(in: .horizontal) {
                tabRow(iconOnly: false)
                tabRow(iconOnly: true)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    private func tabRow(iconOnly: Bool) -> some View {
        HStack(spacing: 8) {
            ForEach(availableTabs) { t in
                Button {
                    tab = t
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: t.symbol)
                        if !iconOnly {
                            Text(t.label)
                                .lineLimit(1)
                                .fixedSize()
                        }
                    }
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(tab == t ? Color.accentColor : .secondary)
                    .padding(.horizontal, iconOnly ? 10 : 12)
                    .padding(.vertical, 6)
                    .background(
                        Capsule().fill((tab == t ? Color.accentColor : .secondary).opacity(0.10))
                    )
                    .overlay(
                        Capsule().strokeBorder((tab == t ? Color.accentColor : .secondary).opacity(0.25), lineWidth: 1)
                    )
                }
                .buttonStyle(.plain)
                .help(t.label)
            }
        }
    }

    private var providersList: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                providerSetupCard
                providerDashboard
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Provider 配置")
                            .font(.headline)
                        Text("启用、角色、连接和模型参数都在这里直接编辑。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text("\(viewModel.providers.count) 家")
                        .font(.caption.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 5)
                        .background(Color.secondary.opacity(0.10), in: Capsule())
                }

                if viewModel.providers.isEmpty {
                    emptyProvidersCard
                } else {
                    LazyVStack(spacing: 14) {
                        ForEach($viewModel.providers) { $cfg in
                            ProviderRowView(
                                config: $cfg,
                                onDelete: { viewModel.removeProvider(cfg.id) },
                                onSave:   { viewModel.saveProviders() },
                                onToggleChair: { newValue in viewModel.setChair(cfg.id, isChair: newValue) },
                                onToggleSummary: { newValue in viewModel.setSummary(cfg.id, isSummary: newValue) }
                            )
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 1040, alignment: .topLeading)
        }
    }

    private var providerSetupCard: some View {
        let enabled = viewModel.providers.filter(\.enabled).count
        let total = viewModel.providers.count
        let tint = enabled == 0 ? Color.orange : Color.green
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                providerSetupTitle(enabled: enabled, total: total, tint: tint)
                Spacer(minLength: 8)
                providerSetupSteps(tint: tint)
                addProviderMenu
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
            }

            VStack(alignment: .leading, spacing: 14) {
                providerSetupTitle(enabled: enabled, total: total, tint: tint)
                providerSetupSteps(tint: tint)
                addProviderMenu
                    .buttonStyle(.borderedProminent)
                    .fixedSize()
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.11), Color.platformControlBackground.opacity(0.20), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        }
    }

    private func providerSetupTitle(enabled: Int, total: Int, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 11) {
            Image(systemName: enabled == 0 ? "wand.and.rays" : "checkmark.seal.fill")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(tint)
                .frame(width: 36, height: 36)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                Text(enabled == 0 ? "三步完成模型配置" : "模型配置已就绪")
                    .font(.headline.weight(.bold))
                Text(enabled == 0 ? "先添加厂商,再填 Model / API Key,最后保存并测试。" : "\(enabled)/\(total) 家 Provider 已启用,仍可继续补充备用模型。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(minWidth: 220, alignment: .leading)
    }

    private func providerSetupSteps(tint: Color) -> some View {
        HStack(spacing: 8) {
            setupStep("1", "添加厂商", tint: tint)
            setupStep("2", "填模型和 Key", tint: tint)
            setupStep("3", "保存后测试", tint: tint)
        }
    }

    private func setupStep(_ number: String, _ title: String, tint: Color) -> some View {
        HStack(spacing: 7) {
            Text(number)
                .font(.caption2.weight(.black))
                .foregroundStyle(.white)
                .frame(width: 18, height: 18)
                .background(tint, in: Circle())
            Text(title)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 7)
        .background(Color.platformControlBackground.opacity(0.58), in: Capsule(style: .continuous))
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(Color.primary.opacity(0.07), lineWidth: 1)
        }
    }

    private var providerDashboard: some View {
        let total = viewModel.providers.count
        let enabled = viewModel.providers.filter(\.enabled).count
        let chair = viewModel.providers.first(where: \.isChair)?.displayName ?? "未设置"
        let summary = viewModel.providers.first(where: \.isSummary)?.displayName ?? "未设置"
        return BalancedMetricLayout(minimumItemWidth: 180, spacing: 12) {
            metricTile(
                title: "已启用",
                value: "\(enabled)/\(total)",
                detail: enabled == 0 ? "发送前至少启用一家" : "当前可参与回答",
                icon: enabled == 0 ? "exclamationmark.triangle.fill" : "checkmark.seal.fill",
                tint: enabled == 0 ? .orange : .green
            )
            metricTile(
                title: "Chair",
                value: chair,
                detail: "Council / Compare 结论角色",
                icon: "crown.fill",
                tint: .orange
            )
            metricTile(
                title: "Summary",
                value: summary,
                detail: "Council 中立总结角色",
                icon: "list.bullet.rectangle.fill",
                tint: .teal
            )
            metricTile(
                title: "CLI Provider",
                value: "\(viewModel.providers.filter { $0.kind.isCLI }.count)",
                detail: "Claude / Gemini / Codex 等命令",
                icon: "terminal.fill",
                tint: Color(red: 0.55, green: 0.45, blue: 0.78)
            )
        }
    }

    private func metricTile(title: String, value: String, detail: String, icon: String, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(tint)
                    .frame(width: 30, height: 30)
                    .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                Spacer()
            }
            Text(value)
                .font(.system(.title3, design: .rounded).weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.middle)
                .minimumScaleFactor(0.78)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(2)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 128, alignment: .topLeading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.16), lineWidth: 1)
        }
    }

    private var emptyProvidersCard: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up.slash")
                .font(.system(size: 36, weight: .semibold))
                .foregroundStyle(Color.orange)
                .frame(width: 70, height: 70)
                .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            Text("还没有 Provider")
                .font(.headline)
            Text("添加 OpenAI 兼容、Anthropic、Gemini 或 CLI Provider 后即可开始使用。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            addProviderMenu
                .buttonStyle(.borderedProminent)
        }
        .padding(34)
        .frame(maxWidth: .infinity)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 4) {
                Text("设置")
                    .font(.system(.title2, design: .serif).weight(.semibold))
                Text(headerSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer()

            if tab == .providers {
                activeBadge

                addProviderMenu
                .menuStyle(.borderlessButton)
                .fixedSize()
            }

            Button("完成") { dismiss() }
                .keyboardShortcut(.defaultAction)
                .buttonStyle(.borderedProminent)
                .controlSize(.regular)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 16)
        .background(.thinMaterial)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(Color.primary.opacity(0.08))
                .frame(height: 1)
        }
    }

    /// GitHub 连接设置页:连接卡片 + 用法说明。(macOS / iOS 共用)
    private var gitHubTab: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                GitHubConnectionCard(viewModel: viewModel)
                VStack(alignment: .leading, spacing: 8) {
                    Label("怎么用", systemImage: "info.circle")
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text("""
                    1. 点「连接」,在浏览器输入验证码完成授权(授权范围 repo,可读写你的仓库)。
                    2. 回到对话,在输入栏的「选仓库」里选一个目标仓库。
                    3. 让模型把定稿内容写进文件 —— 它会用 kown:write 块,系统自动提交到该仓库,\
                    并在聊天里显示每个文件的 +/- 行数与 commit 链接。

                    提示:本会话同时设了本地 workspace 时,以本地写入优先。
                    """)
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .padding(20)
            .frame(maxWidth: 760, alignment: .topLeading)
        }
        .scrollIndicators(.automatic)
    }

    private var headerSubtitle: String { tab.subtitle }

    private var activeBadge: some View {
        let active = viewModel.providers.filter(\.enabled).count
        return HStack(spacing: 6) {
            Image(systemName: "checkmark.seal.fill")
            Text("\(active)/\(viewModel.providers.count) 已启用")
                .monospacedDigit()
        }
        .font(.caption.weight(.semibold))
        .foregroundStyle(active == 0 ? .orange : .green)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background((active == 0 ? Color.orange : Color.green).opacity(0.10), in: Capsule())
    }

    private func installSkillPackage(_ package: SkillPackage) {
        viewModel.skillsStore.upsert(package.makeSkill(enabled: true, isPreset: false))
    }

    private var addProviderMenu: some View {
        Menu {
            ForEach(addableKinds, id: \.self) { kind in
                Button("添加 \(kind.displayName)") {
                    viewModel.addProvider(kind: kind)
                }
            }
            Divider()
            Section("国内预设") {
                ForEach(ProviderPreset.allCases) { preset in
                    Button("添加 \(preset.menuLabel)") {
                        viewModel.addPreset(preset)
                    }
                }
            }
        } label: {
            Label("添加", systemImage: "plus")
        }
    }
}

private struct SettingsAppIcon: View {
    var body: some View {
        #if os(macOS)
        // 用真 app 图标(NSApp.applicationIconImage 始终可取)。关键是 scaledToFit 而非
        // scaledToFill:新版 macOS 的图标是「带透明边距的圆角 squircle」,scaledToFill 会撑满
        // 方框把顶部裁掉 → 图标顶被切。scaledToFit 完整显示、不裁。
        Image(nsImage: NSApp.applicationIconImage)
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            }
        #else
        // iOS 下 `Image("AppIcon")` 取不到 app 图标,改用 LaunchLogo imageset。
        Image("LaunchLogo")
            .resizable()
            .scaledToFit()
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.22), lineWidth: 1)
            }
        #endif
    }
}

private struct SettingsBackdrop: View {
    var body: some View {
        ZStack {
            Color.platformWindowBackground
            RadialGradient(
                colors: [
                    Color.teal.opacity(0.18),
                    Color.clear
                ],
                center: .topLeading,
                startRadius: 0,
                endRadius: 520
            )
            RadialGradient(
                colors: [
                    Color.orange.opacity(0.14),
                    Color.clear
                ],
                center: .bottomTrailing,
                startRadius: 80,
                endRadius: 560
            )
            LinearGradient(
                colors: [
                    Color.white.opacity(0.04),
                    Color.clear
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        }
        .ignoresSafeArea()
    }
}

#if os(iOS)
/// 卡片化模型厂商行:左侧点击进入编辑页,右侧独立启停开关与状态/模型数徽章。
private struct MobileProviderCardTile<Destination: View>: View {
    @Binding var config: ProviderConfig
    let onToggleEnabled: () -> Void
    @ViewBuilder let destination: () -> Destination

    private var summary: SettingsView.ProviderCardSummary {
        SettingsView.ProviderCardSummary.make(
            config: config,
            hasStoredKey: KeychainStore.hasKey(id: config.id)
        )
    }

    var body: some View {
        HStack(spacing: 10) {
            NavigationLink(destination: destination) {
                HStack(spacing: 11) {
                    providerMark

                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 6) {
                            Text(config.displayName)
                                .font(.system(.subheadline, design: .rounded).weight(.bold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            statusBadge
                                .fixedSize()
                                .accessibilityIdentifier("kown.provider.status")
                        }

                        Text("\(config.kind.displayName) · \(config.model)")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        HStack(spacing: 5) {
                            modelCountChip
                            ForEach(summary.roleBadges, id: \.self) { role in
                                roleChip(role, color: role == "主席" ? .orange : (role == "总结" ? .teal : .indigo))
                            }
                        }
                    }
                    .layoutPriority(1)

                    Spacer(minLength: 4)

                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Divider()
                .frame(height: 36)
                .opacity(0.45)

            Toggle("", isOn: Binding(
                get: { config.enabled },
                set: { newValue in
                    config.enabled = newValue
                    onToggleEnabled()
                }
            ))
            .labelsHidden()
            .tint(kindColor)
            .frame(minWidth: 52, minHeight: 44)
            .accessibilityLabel("启用 \(config.displayName)")
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, minHeight: 84, alignment: .leading)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [kindColor.opacity(config.enabled ? 0.08 : 0.02), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(kindColor.opacity(config.enabled ? 0.24 : 0.09), lineWidth: 1)
        }
        .shadow(color: kindColor.opacity(config.enabled ? 0.07 : 0.015), radius: 10, x: 0, y: 5)
    }

    private var providerMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [kindColor.opacity(config.enabled ? 0.24 : 0.12), kindColor.opacity(0.06)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
            Image(systemName: providerSymbol)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(config.enabled ? kindColor : .secondary)
        }
        .frame(width: 40, height: 40)
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(kindColor.opacity(config.enabled ? 0.20 : 0.10), lineWidth: 1)
        }
    }

    private var statusBadge: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(summary.readiness.tint)
                .frame(width: 6, height: 6)
            Text(summary.readiness.label)
                .font(.caption2.weight(.bold))
                .foregroundStyle(summary.readiness.tint)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(summary.readiness.tint.opacity(0.12), in: Capsule(style: .continuous))
    }

    private var modelCountChip: some View {
        Text(summary.modelCountBadge)
            .font(.caption2.weight(.semibold))
            .monospacedDigit()
            .foregroundStyle(kindColor)
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(kindColor.opacity(0.10), in: Capsule(style: .continuous))
    }

    private func roleChip(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(color.opacity(0.14), in: Capsule())
            .foregroundStyle(color)
    }

    private var kindColor: Color {
        config.kownTint
    }

    private var providerSymbol: String {
        config.kownSymbol
    }
}

private struct MobileProviderEditorView: View {
    @Binding var config: ProviderConfig
    let onDelete: () -> Void
    let onSave: () -> Void
    let onToggleChair: (Bool) -> Void
    let onToggleSummary: (Bool) -> Void
    let onToggleKeyboard: (Bool) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var apiKey: String = ""
    @State private var keyDirty: Bool = false
    @State private var revealKey: Bool = false
    @State private var lastError: String?
    @State private var lastSuccess: String?
    @State private var testing: Bool = false
    @State private var confirmingDelete: Bool = false

    var body: some View {
        Form {
            editorHeroSection
            identitySection
            if config.kind.isCLI {
                cliSection
            } else if config.kind.isAppleFM {
                appleFMSection
            } else {
                connectionSection
            }
            roleSection
            if config.kind == .openAICompatible || config.kind == .anthropic {
                keyboardSection
            }
            advancedSection
            statusSection
            dangerSection
        }
        .navigationTitle(config.displayName)
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(.hidden)
        .background(SettingsBackdrop())
        .scrollDismissesKeyboard(.interactively)
        .onChange(of: config.displayName) { _, _ in onSave() }
        .onChange(of: config.enabled) { _, _ in onSave() }
        .onChange(of: config.baseURL) { _, _ in onSave() }
        .onChange(of: config.model) { _, _ in onSave() }
        .confirmationDialog("删除 \(config.displayName)?", isPresented: $confirmingDelete) {
            Button("删除", role: .destructive) {
                onDelete()
                dismiss()
            }
            Button("取消", role: .cancel) { }
        } message: {
            Text("该供应商配置会被移除, 对应 API Key 也会删除。")
        }
    }

    private var cardSummary: SettingsView.ProviderCardSummary {
        SettingsView.ProviderCardSummary.make(config: config, hasStoredKey: hasStoredKey)
    }

    private var editorHeroSection: some View {
        let summary = cardSummary
        return Section {
            VStack(alignment: .leading, spacing: 14) {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .top, spacing: 12) {
                        editorHeroTitle
                        Spacer(minLength: 8)
                        editorStatusChip
                    }
                    VStack(alignment: .leading, spacing: 10) {
                        editorHeroTitle
                        editorStatusChip
                    }
                }

                HStack(spacing: 6) {
                    Image(systemName: summary.readiness.symbol)
                        .font(.caption.weight(.bold))
                        .foregroundStyle(summary.readiness.tint)
                    Text(summary.readiness.detailHint)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .strokeBorder(kindColor.opacity(0.18), lineWidth: 1)
            }
        }
        .listRowInsets(EdgeInsets(top: 16, leading: 16, bottom: 8, trailing: 16))
        .listRowBackground(Color.clear)
    }

    private var editorHeroTitle: some View {
        HStack(alignment: .top, spacing: 12) {
            providerMark
                .frame(width: 46, height: 46)
            VStack(alignment: .leading, spacing: 4) {
                Text(config.displayName)
                    .font(.system(.title3, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.82)
                Text("\(config.kind.displayName) · \(config.model)")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .truncationMode(.middle)
            }
            .layoutPriority(1)
        }
    }

    private var identitySection: some View {
        Section("基础信息") {
            TextField("显示名", text: $config.displayName)
            Toggle("启用此供应商", isOn: $config.enabled)
        }
    }

    private var editorStatusChip: some View {
        let readiness = cardSummary.readiness
        return HStack(spacing: 4) {
            Circle()
                .fill(readiness.tint)
                .frame(width: 6, height: 6)
            Text(readiness.label)
                .font(.caption.weight(.bold))
                .foregroundStyle(readiness.tint)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(readiness.tint.opacity(0.12), in: Capsule(style: .continuous))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("模型就绪状态：\(readiness.label)")
    }

    private var connectionSection: some View {
        Section("连接") {
            TextField("Base URL", text: $config.baseURL)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()

            if config.kind == .openAICompatible {
                Picker("厂商标签", selection: Binding(
                    get: { config.vendor ?? "" },
                    set: { newValue in
                        config.vendor = newValue.isEmpty ? nil : newValue
                        onSave()
                    }
                )) {
                    Text("自定义 / 未指定").tag("")
                    ForEach(ProviderVendor.allCases) { vendor in
                        Text(vendor.displayName).tag(vendor.rawValue)
                    }
                }
            }

            HStack(spacing: 8) {
                TextField("Model", text: $config.model)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                let models = ProviderModelCatalog.knownModels(for: config)
                if !models.isEmpty {
                    Menu {
                        ForEach(models, id: \.self) { m in
                            Button {
                                config.model = m
                                onSave()
                            } label: {
                                if m == config.model {
                                    Label(m, systemImage: "checkmark")
                                } else {
                                    Text(m)
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "chevron.down.circle")
                            .font(.title3)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            VStack(alignment: .leading, spacing: 10) {
                let keyEval = SettingsView.SettingsAPIKeyFeedbackPolicy.evaluate(rawInput: apiKey)
                HStack(spacing: 8) {
                    Text("API Key")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    if hasStoredKey && !keyDirty && apiKey.isEmpty {
                        Label("已安全保存", systemImage: "checkmark.shield.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.green)
                    } else if !keyDirty && !hasStoredKey {
                        Label("未填写", systemImage: "key.slash")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.orange)
                    }
                    Button {
                        if let clip = UIPasteboard.general.string {
                            let cleaned = SettingsView.SettingsAPIKeyFeedbackPolicy.evaluate(rawInput: clip).sanitizedKey
                            if !cleaned.isEmpty {
                                apiKey = cleaned
                                keyDirty = true
                            }
                        }
                    } label: {
                        Label("粘贴", systemImage: "doc.on.clipboard")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 8)
                            .frame(minHeight: 36)
                            .background(kindColor.opacity(0.12), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(kindColor)
                    .accessibilityLabel("从剪贴板粘贴 API Key")
                }

                HStack(spacing: 8) {
                    Group {
                        if revealKey {
                            TextField(keyPlaceholder, text: $apiKey)
                        } else {
                            SecureField(keyPlaceholder, text: $apiKey)
                        }
                    }
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .onChange(of: apiKey) { _, newValue in
                        keyDirty = !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                    }

                    Button {
                        revealKey.toggle()
                    } label: {
                        Image(systemName: revealKey ? "eye.slash" : "eye")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(width: 44, height: 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(revealKey ? "隐藏 API Key" : "显示 API Key")
                }

                Text(keyEval.hintMessage)
                    .font(.caption2)
                    .foregroundStyle(keyEval.strippedBearerPrefix ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)

                ViewThatFits(in: .horizontal) {
                    keyEditorButtons(axis: .horizontal)
                    keyEditorButtons(axis: .vertical)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private enum ButtonAxis {
        case horizontal
        case vertical
    }

    @ViewBuilder
    private func keyEditorButtons(axis: ButtonAxis) -> some View {
        let buttons = Group {
            Button {
                saveKey()
            } label: {
                Label("保存 Key", systemImage: "key.fill")
            }
            .disabled(apiKey.isEmpty || !keyDirty)

            Button {
                runTest()
            } label: {
                if testing {
                    Label("测试中", systemImage: "hourglass")
                } else {
                    Label("测试连接", systemImage: "bolt.horizontal.circle")
                }
            }
            .disabled(!canTest)
        }

        switch axis {
        case .horizontal:
            HStack(spacing: 10) { buttons }
                .buttonStyle(.bordered)
        case .vertical:
            VStack(alignment: .leading, spacing: 8) { buttons }
                .buttonStyle(.bordered)
        }
    }

    /// Apple 本地模型:无 URL / 无 Key,展示说明 + 可用状态 + 测试按钮。
    private var appleFMSection: some View {
        Section("端侧模型") {
            Text("系统内置端侧模型 — 免 API Key、零成本、全离线,数据不出本机。上下文窗口约 4096 token,适合日常问答与短文本处理。")
                .font(.footnote)
                .foregroundStyle(.secondary)
            if let notice = AppleFMClient.availabilityNotice {
                Label(notice, systemImage: "exclamationmark.triangle.fill")
                    .font(.footnote)
                    .foregroundStyle(.orange)
            } else {
                Label("可用 · 端侧运行", systemImage: "checkmark.circle.fill")
                    .font(.footnote)
                    .foregroundStyle(.green)
            }
            Button {
                runTest()
            } label: {
                if testing {
                    Label("测试中", systemImage: "hourglass")
                } else {
                    Label("测试生成", systemImage: "bolt.horizontal.circle")
                }
            }
            .disabled(testing)
        }
    }

    private var cliSection: some View {
        Section("命令") {
            TextField("Command", text: Binding(
                get: { config.cliCommand ?? "" },
                set: { config.cliCommand = $0; onSave() }
            ))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            TextField("Args", text: Binding(
                get: { config.cliArgs ?? "" },
                set: { config.cliArgs = $0; onSave() }
            ))
            .textInputAutocapitalization(.never)
            .autocorrectionDisabled()

            Text("{prompt} 会被替换成实际输入。不带 {prompt} 则通过 stdin 传入。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var roleSection: some View {
        Section("Council 角色") {
            Toggle("主席：综合判断", isOn: Binding(
                get: { config.isChair },
                set: { onToggleChair($0) }
            ))
            Toggle("总结员：中立汇总", isOn: Binding(
                get: { config.isSummary },
                set: { onToggleSummary($0) }
            ))
        }
    }

    private var keyboardSection: some View {
        Section {
            Toggle("设为键盘模型", isOn: Binding(
                get: { config.isKeyboardModel },
                set: { onToggleKeyboard($0) }
            ))
        } header: {
            Text("AI 键盘")
        } footer: {
            Text("AI 键盘的润色、翻译、截图回复都用这个模型。需先在下方「AI 键盘」卡片打开共享开关。单选:只会有一个模型被键盘使用。")
        }
    }

    private var advancedSection: some View {
        Section("高级参数") {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("Temperature")
                        .font(.callout.weight(.semibold))
                    Spacer()
                    Text(String(format: "%.1f", config.temperature ?? 0.7))
                        .font(.callout.weight(.bold))
                        .foregroundStyle(kindColor)
                        .monospacedDigit()
                }
                Slider(value: Binding(
                    get: { config.temperature ?? 0.7 },
                    set: { config.temperature = $0; onSave() }
                ), in: 0...2, step: 0.1)
                .tint(kindColor)

                HStack(spacing: 8) {
                    temperaturePresetChip("精确 0.2", value: 0.2)
                    temperaturePresetChip("均衡 0.7", value: 0.7)
                    temperaturePresetChip("创意 1.2", value: 1.2)
                    Spacer(minLength: 0)
                    Button("默认") {
                        config.temperature = nil
                        onSave()
                    }
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: 36)
                    .disabled(config.temperature == nil)
                }
            }
            .padding(.vertical, 4)
            TextField("Max Tokens (留空使用默认)", value: Binding(
                get: { config.maxTokens },
                set: { config.maxTokens = $0; onSave() }
            ), format: .number)
            .keyboardType(.numberPad)
        }
    }

    private func temperaturePresetChip(_ title: String, value: Double) -> some View {
        let active = abs((config.temperature ?? 0.7) - value) < 0.05
        return Button {
            config.temperature = value
            onSave()
        } label: {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(active ? .white : kindColor)
                .padding(.horizontal, 9)
                .frame(minHeight: 36)
                .background(active ? kindColor : kindColor.opacity(0.11), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var statusSection: some View {
        if let err = lastError {
            Section {
                resultBlock(text: err, icon: "exclamationmark.triangle.fill", color: .red, copyLabel: "复制完整错误")
            }
        } else if let ok = lastSuccess {
            Section {
                resultBlock(text: ok, icon: "checkmark.circle.fill", color: .green, copyLabel: "复制响应")
            }
        } else if config.enabled && !isEndpointComplete {
            Section {
                Label("启用前请补全 Base URL 和 Model", systemImage: "info.circle.fill")
                    .foregroundStyle(.orange)
            }
        }
    }

    /// 测试结果块(成功/失败共用):全文展示 + 复制按钮
    private func resultBlock(text: String, icon: String, color: Color, copyLabel: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: icon)
                    .foregroundStyle(color)
                Text(text)
                    .foregroundStyle(color)
                    .textSelection(.enabled)
                    .lineLimit(nil)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                Platform.copyText(text)
            } label: {
                Label(copyLabel, systemImage: "doc.on.doc")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .tint(color)
        }
    }

    private var dangerSection: some View {
        Section {
            Button("删除供应商", role: .destructive) {
                confirmingDelete = true
            }
        }
    }

    private var providerMark: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(kindColor.opacity(0.13))
            Image(systemName: providerSymbol)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(kindColor)
        }
        .frame(width: 44, height: 44)
    }

    private var keyPlaceholder: String {
        hasStoredKey ? "已保存 (留空表示不变)" : "粘贴 API Key"
    }

    private var hasStoredKey: Bool {
        KeychainStore.hasKey(id: config.id)
    }

    private var isEndpointComplete: Bool {
        // Apple 本地模型不需要 Base URL / Key,始终视为配置完整。
        if config.kind.isAppleFM { return true }
        return !config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !config.model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var canTest: Bool {
        !testing && isEndpointComplete && (!apiKey.isEmpty || hasStoredKey || !config.kind.needsAPIKey)
    }

    private var kindColor: Color {
        config.kownTint
    }

    private var providerSymbol: String {
        config.kownSymbol
    }

    private func saveKey() {
        let cleaned = SettingsView.SettingsAPIKeyFeedbackPolicy.evaluate(rawInput: apiKey).sanitizedKey
        guard !cleaned.isEmpty else { return }
        do {
            try KeychainStore.save(id: config.id, apiKey: cleaned)
            apiKey = ""
            keyDirty = false
            revealKey = false
            onSave()
            flash(success: "API Key 已安全保存（指纹 \(SettingsView.SettingsAPIKeyFeedbackPolicy.maskedKeyPreview(cleaned))）")
        } catch {
            flash(error: "保存失败: \(error.localizedDescription)")
        }
    }

    private func runTest() {
        lastError = nil
        lastSuccess = nil
        testing = true

        let resolvedKey: String
        if !config.kind.needsAPIKey {
            resolvedKey = ""
        } else {
            do {
                let cleanedInput = SettingsView.SettingsAPIKeyFeedbackPolicy.evaluate(rawInput: apiKey).sanitizedKey
                if !cleanedInput.isEmpty {
                    try KeychainStore.save(id: config.id, apiKey: cleanedInput)
                    onSave()
                    resolvedKey = cleanedInput
                    apiKey = ""
                    keyDirty = false
                    revealKey = false
                } else {
                    resolvedKey = try KeychainStore.load(id: config.id)
                }
            } catch {
                testing = false
                flash(error: "读取 Key 失败: \(error.localizedDescription)")
                return
            }
        }

        let snapshot = config
        Task { @MainActor in
            do {
                let sample = try await AppViewModel.testProvider(config: snapshot, apiKey: resolvedKey)
                let preview = sample.isEmpty ? "(空响应)" : "\"\(sample)\""
                flash(success: "连接成功 · 收到 \(preview)")
            } catch {
                flash(error: error.localizedDescription)
            }
            testing = false
        }
    }

    private func flash(success: String) {
        lastSuccess = success
        lastError = nil
    }

    private func flash(error: String) {
        lastError = error
        lastSuccess = nil
    }
}
#endif
