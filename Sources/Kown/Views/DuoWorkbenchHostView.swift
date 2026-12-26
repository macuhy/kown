import SwiftUI

/// iPhone Duo 折痕双栏 Studio 统一工作台宿主：
/// 承载 Artifact 实时画布预览（Canvas）与原生 PDF 对照阅读器，支持跨折展状态与页码记忆。
struct DuoWorkbenchHostView: View {
    @Bindable var viewModel: AppViewModel
    @Bindable var coordinator: DuoWorkbenchCoordinator
    var onClose: (() -> Void)? = nil
    var onQuoteInserted: (() -> Void)? = nil

    @Environment(\.duoLayoutContext) private var duoContext

    private var tint: Color { viewModel.currentMode.kownTint }

    var body: some View {
        VStack(spacing: 0) {
            workbenchHeader
            Divider()
            Group {
                switch coordinator.activeTab {
                case .canvas:
                    ArtifactPreviewPanel(
                        viewModel: viewModel,
                        embeddedInWorkbench: true,
                        onClose: handleClose
                    )
                case .pdf:
                    PDFWorkbenchView(
                        viewModel: viewModel,
                        coordinator: coordinator,
                        onQuoteInserted: onQuoteInserted
                    )
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(Color.platformWindowBackground)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("kown.duoWorkbenchHost")
    }

    private var workbenchHeader: some View {
        let buttonSide = iPhoneDuoChromeMetrics.headerButtonSide
        return HStack(spacing: 8) {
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
                        HStack(spacing: 5) {
                            Image(systemName: tab.symbol)
                                .font(.caption.weight(.bold))
                            Text(tabLabel(tab))
                                .font(.caption.weight(.bold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.primary.opacity(0.80))
                        .padding(.horizontal, 10)
                        .frame(minHeight: max(32, buttonSide - 6))
                        .background(
                            isSelected ? tint : Color.platformControlBackground.opacity(0.55),
                            in: Capsule()
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("kown.duoWorkbenchTab.\(tab.rawValue)")
                }
            }

            Spacer(minLength: 4)

            if duoContext.isInnerUnfolded {
                Text("Duo Studio")
                    .font(.caption2.weight(.black))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(tint.opacity(0.11), in: Capsule())
                    .lineLimit(1)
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
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background {
            ZStack {
                Rectangle().fill(.thinMaterial)
                LinearGradient(
                    colors: [tint.opacity(0.10), Color.clear],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
            }
        }
    }

    private func tabLabel(_ tab: DuoWorkbenchTab) -> String {
        switch tab {
        case .canvas:
            return tab.title
        case .pdf:
            if coordinator.activePDF != nil {
                return "PDF · P.\(coordinator.currentPDFPage)"
            }
            return tab.title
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

/// iPhone Duo 7.6" 内屏中央 24pt 物理折痕安全槽分隔条：
/// 确保左对话列与右工作台列完全避开屏幕物理折痕，同时提供克制的视觉中心线提示。
struct DuoHingeGutterDivider: View {
    let width: CGFloat
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        ZStack {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03),
                            Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.07),
                            Color.primary.opacity(colorScheme == .dark ? 0.06 : 0.03)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
            Rectangle()
                .fill(Color.primary.opacity(colorScheme == .dark ? 0.20 : 0.12))
                .frame(width: 1)
                .padding(.vertical, 16)
        }
        .frame(width: max(1, width))
        .ignoresSafeArea(edges: .vertical)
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
