import SwiftUI

/// iPhone Duo 折痕双栏 Studio 统一工作台宿主：
/// 承载 Artifact 实时画布预览（Canvas）、原生 PDF 对照阅读器与生成式交互工具（Tool），
/// 支持书本左右分屏、笔记本上下分屏（Clamshell Top Pane）紧凑单行集成栏与焦点追踪。
struct DuoWorkbenchHostView: View {
    @Bindable var viewModel: AppViewModel
    @Bindable var coordinator: DuoWorkbenchCoordinator
    var isClamshellTopPane: Bool = false
    var onClose: (() -> Void)? = nil
    var onQuoteInserted: (() -> Void)? = nil

    @Environment(\.duoLayoutContext) private var duoContext
    @State private var headerWidth: CGFloat = 0
    @State private var hostHeight: CGFloat = 0

    private var tint: Color { viewModel.currentMode.kownTint }

    private var effectiveClamshellCompact: Bool {
        DuoPDFWorkbenchPolicy.usesClamshellCompactLayout(
            isExplicitClamshellTopPane: isClamshellTopPane,
            isInnerUnfolded: duoContext.isInnerUnfolded,
            hingeAxis: duoContext.hingeAxis,
            containerHeight: hostHeight
        )
    }

    var body: some View {
        let base = VStack(spacing: 0) {
            workbenchHeader
            Divider()
            Group {
                switch coordinator.activeTab {
                case .canvas:
                    ArtifactPreviewPanel(
                        viewModel: viewModel,
                        embeddedInWorkbench: true,
                        coordinator: coordinator,
                        isCompactClamshell: effectiveClamshellCompact,
                        onClose: handleClose
                    )
                case .pdf:
                    PDFWorkbenchView(
                        viewModel: viewModel,
                        coordinator: coordinator,
                        isClamshellTopPane: effectiveClamshellCompact,
                        onQuoteInserted: onQuoteInserted
                    )
                case .tool:
                    GenerativeToolPanel(
                        viewModel: viewModel,
                        embeddedInWorkbench: true,
                        coordinator: coordinator,
                        isCompactClamshell: effectiveClamshellCompact
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.platformWindowBackground.ignoresSafeArea())
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            if abs(hostHeight - newHeight) >= 1 {
                hostHeight = newHeight
            }
        }
        .onDisappear {
            coordinator.clearWorkbenchInputFocus()
        }
        .kownEraseToAnyView()

        let finalView = base
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("kown.duoWorkbenchHost")

        #if os(iOS)
        if duoContext.isOuterCompact {
            finalView.reclaimsStatusColumn()
        } else {
            finalView
        }
        #else
        finalView
        #endif
    }

    private var workbenchHeader: some View {
        let buttonSide = iPhoneDuoChromeMetrics.headerButtonSide
        let isClamshell = effectiveClamshellCompact
        let showBadgeByWidth = !isClamshell && DuoPDFWorkbenchPolicy.showsStudioBadge(
            isInnerUnfolded: duoContext.isInnerUnfolded,
            availableWidth: headerWidth
        )
        return ViewThatFits(in: .horizontal) {
            workbenchHeaderRow(
                buttonSide: buttonSide,
                showsStudioBadge: showBadgeByWidth,
                isCompact: isClamshell
            )
            workbenchHeaderRow(
                buttonSide: buttonSide,
                showsStudioBadge: false,
                isCompact: true
            )
        }
        .padding(.horizontal, 12)
        .padding(.vertical, isClamshell ? 4 : 8)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { newWidth in
            if abs(headerWidth - newWidth) >= 0.5 {
                headerWidth = newWidth
            }
        }
        .background {
            ZStack {
                Rectangle().fill(.thinMaterial)
                LinearGradient(
                    colors: [tint.opacity(0.10), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
            .ignoresSafeArea(edges: .horizontal)
        }
    }

    private func workbenchHeaderRow(
        buttonSide: CGFloat,
        showsStudioBadge: Bool,
        isCompact: Bool
    ) -> some View {
        HStack(spacing: isCompact ? 6 : 8) {
            HStack(spacing: 4) {
                ForEach(DuoWorkbenchTab.allCases) { tab in
                    let isSelected = coordinator.activeTab == tab
                    Button {
                        withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                            coordinator.activeTab = tab
                            if tab == .pdf, coordinator.activePDF == nil,
                               let attached = viewModel.latestAttachedPDFTarget() {
                                coordinator.selectPDF(attached)
                            }
                        }
                    } label: {
                        HStack(spacing: isCompact ? 4 : 5) {
                            Image(systemName: tab.symbol)
                                .font(.caption.weight(.bold))
                            Text(tabLabel(tab, isCompact: isCompact))
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                                .allowsTightening(true)
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.80))
                        .padding(.horizontal, isCompact ? 9 : 10)
                        .frame(minHeight: buttonSide)
                        .background(
                            isSelected ? tint : Color.platformControlBackground.opacity(0.55),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: !isCompact, vertical: false)
                    .accessibilityIdentifier("kown.duoWorkbenchTab.\(tab.rawValue)")
                }
            }

            Spacer(minLength: 4)

            if effectiveClamshellCompact,
               coordinator.activeTab == .pdf,
               let activePDF = coordinator.activePDF {
                Text(activePDF.title)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: 180, alignment: .trailing)
            }

            if showsStudioBadge {
                Text("Duo Studio")
                    .font(.caption2.weight(.black))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(tint.opacity(0.11), in: Capsule())
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
            }

            Button {
                handleClose()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(.secondary)
                    .frame(width: buttonSide, height: buttonSide)
                    .background(Color.platformControlBackground.opacity(0.62), in: Circle())
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭工作台")
            .accessibilityIdentifier("kown.duoWorkbenchClose")
            .help("关闭工作台")
        }
    }

    private func tabLabel(_ tab: DuoWorkbenchTab, isCompact: Bool = false) -> String {
        switch tab {
        case .canvas:
            return tab.title
        case .pdf:
            if let pdf = coordinator.activePDF {
                if !isCompact && pdf.totalPages > 1 {
                    return "PDF · \(coordinator.currentPDFPage)/\(pdf.totalPages)"
                }
                return "PDF · P.\(coordinator.currentPDFPage)"
            }
            return isCompact ? "PDF" : tab.title
        case .tool:
            return isCompact ? "工具" : tab.title
        }
    }

    private func handleClose() {
        if let onClose {
            onClose()
        } else {
            coordinator.closeWorkbench(on: viewModel)
        }
    }
}

/// 折痕安全槽方向：纵向折痕（左右分栏，默认）或横向折痕（上下分屏）。
enum DuoHingeGutterAxis: String, Equatable, Sendable {
    /// 折痕竖直，分隔条只占横向 `thickness` 宽度、纵向铺满。
    case verticalCrease
    /// 折痕水平，分隔条只占纵向 `thickness` 高度、横向铺满，不再在竖向额外撑开 24pt 以外的空间。
    case horizontalCrease
}

/// iPhone Duo 7.6" 内屏中央 24pt 物理折痕安全槽分隔条：
/// 确保左对话列与右工作台列完全避开屏幕物理折痕，同时提供克制的视觉中心线提示。
struct DuoHingeGutterDivider: View {
    let width: CGFloat
    var axis: DuoHingeGutterAxis = .verticalCrease
    @Environment(\.colorScheme) private var colorScheme

    init(width: CGFloat, axis: DuoHingeGutterAxis = .verticalCrease) {
        self.width = width
        self.axis = axis
    }

    /// 分隔条在布局中实际占用的固定尺寸（`nil` 表示该方向随容器铺满）。
    static func fixedExtent(axis: DuoHingeGutterAxis, thickness: CGFloat) -> (width: CGFloat?, height: CGFloat?) {
        let safe = max(1, thickness.isFinite ? thickness : 1)
        switch axis {
        case .verticalCrease: return (safe, nil)
        case .horizontalCrease: return (nil, safe)
        }
    }

    var body: some View {
        let isVertical = axis == .verticalCrease
        let extent = Self.fixedExtent(axis: axis, thickness: width)
        return ZStack {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03),
                            Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.07),
                            Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03)
                        ],
                        startPoint: isVertical ? .leading : .top,
                        endPoint: isVertical ? .trailing : .bottom
                    )
                )
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.20 : 0.12))
                .frame(width: isVertical ? 1 : nil, height: isVertical ? nil : 1)
                .padding(isVertical ? .vertical : .horizontal, 16)
        }
        .frame(width: extent.width, height: extent.height)
        .frame(maxWidth: isVertical ? nil : .infinity, maxHeight: isVertical ? .infinity : nil)
        .ignoresSafeArea(edges: isVertical ? .vertical : .horizontal)
        .accessibilityHidden(true)
        .accessibilityIdentifier("kown.duoHingeGutter")
    }
}

/// 折叠回 5.4" 外屏后停留在顶栏的可恢复工作台胶囊：
/// 轻点可直接在 Sheet 中查看，再次物理展开内屏时自动恢复双栏工作台与上次页码。
struct DuoWorkbenchRestorePill: View {
    let label: String
    let symbol: String
    let tint: Color
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 11, weight: .bold))
                Text(label)
                    .font(.caption2.weight(.bold))
                    .lineLimit(1)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .frame(minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay {
                Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("恢复工作台：\(label)")
        .accessibilityIdentifier("kown.duoWorkbenchRestorePill")
        .help("恢复工作台（再次展开内屏也将自动恢复）")
    }
}
