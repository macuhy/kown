import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 分享海报编辑弹窗在浅色 / 深色系统外观下的高对比色策略（纯逻辑，便于单测验证）。
/// 海报画布本身维持所选皮肤的锁定配色，不随系统外观反色；
/// 弹窗自身的编辑控件与半透明徽标胶囊则根据系统外观自动切换高对比前景色，根治深色模式下黑底黑字问题。
enum PosterShareSheetContrast {
    enum Tone: Equatable, Sendable {
        /// 锁定不透明浅色底（如暖鹅黄 `#FCE39C`）上的深海主墨色。
        case darkInkOnOpaqueLight
        /// 系统自适应半透明胶囊上的语义主色（浅色深字 / 深色白字）。
        case semanticPrimary
        /// 深色模式下琥珀半透明底上的高亮琥珀金文字。
        case brightAmberOnDarkSurface
        /// 浅色模式下琥珀半透明底上的深海主墨色文字。
        case darkInkOnAmberTint
        /// 浅色模式下琥珀半透明底上的深海蓝文字。
        case royalBlueOnAmberTint
    }

    static func formatBadgeTone(colorScheme: ColorScheme) -> Tone {
        colorScheme == .dark ? .brightAmberOnDarkSurface : .royalBlueOnAmberTint
    }

    static func cardHeaderTone(isDissenting: Bool, colorScheme: ColorScheme) -> Tone {
        _ = colorScheme
        return isDissenting ? .darkInkOnOpaqueLight : .semanticPrimary
    }

    static func dissentToggleTone(isDissenting: Bool, colorScheme: ColorScheme) -> Tone {
        guard isDissenting else { return .semanticPrimary }
        return colorScheme == .dark ? .brightAmberOnDarkSurface : .darkInkOnAmberTint
    }

    static func foregroundColor(for tone: Tone) -> Color {
        switch tone {
        case .darkInkOnOpaqueLight, .darkInkOnAmberTint:
            return PosterGlancePalette.inkPrimary
        case .semanticPrimary:
            return .primary
        case .brightAmberOnDarkSurface:
            return PosterGlancePalette.amberBanner
        case .royalBlueOnAmberTint:
            return PosterGlancePalette.royalBlueCanvas
        }
    }

    static func primaryExportTint(colorScheme: ColorScheme) -> Color {
        colorScheme == .dark
            ? Color(red: 0.18, green: 0.40, blue: 0.90)
            : PosterGlancePalette.royalBlueCanvas
    }

    static func swatchCardBackground(isSelected: Bool, colorScheme: ColorScheme) -> Color {
        if isSelected {
            return colorScheme == .dark
                ? Color(red: 0.16, green: 0.28, blue: 0.56).opacity(0.60)
                : PosterGlancePalette.royalBlueCanvas.opacity(0.10)
        }
        return Color.platformControlBackground.opacity(colorScheme == .dark ? 0.78 : 0.72)
    }

    static func swatchCardBorder(isSelected: Bool, colorScheme: ColorScheme) -> Color {
        if isSelected {
            return colorScheme == .dark
                ? PosterGlancePalette.amberBanner
                : PosterGlancePalette.royalBlueCanvas
        }
        return Color.primary.opacity(colorScheme == .dark ? 0.16 : 0.10)
    }

    /// 卡片编辑区超长文案预警提示色（深浅色均维持 ≥ 4.5:1 可读对比度）。
    static func overflowWarningColor(isOverBudget: Bool, colorScheme: ColorScheme) -> Color {
        guard isOverBudget else { return .secondary }
        return colorScheme == .dark
            ? PosterGlancePalette.amberBanner
            : Color(red: 0.72, green: 0.32, blue: 0.02)
    }
}

/// 打开「一眼看结论」分享海报弹窗的请求载荷。
struct PosterGlanceShareRequest: Identifiable, Sendable {
    let id = UUID()
    let conversationTitle: String
    let mode: ConversationMode
    let turns: [Turn]
    let initialTurnID: UUID
    var initialLabelMode: PosterGlanceLabelMode = .anonymous

    var initialTurn: Turn? {
        turns.first(where: { $0.id == initialTurnID }) ?? turns.last
    }
}

/// 高清「四个 AI，一眼看结论」社交海报工坊弹窗：支持 6 款皮肤色卡秒切、4 大社媒画幅比例、创作者 IP 二维码与一键配套发帖文案。
struct GlancePosterShareSheetView: View {
    let request: PosterGlanceShareRequest
    /// 内嵌于工作台 / 社媒总控台时由父容器注入：「完成」与 `Esc` 返回上一级而非系统 dismiss 关掉整个工作台。
    let onClose: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var duoViewport
    @Environment(\.socialWorkshopChromeHost) private var chromeHost
    @State private var selectedTurnID: UUID
    @State private var payload: PosterGlancePayload
    @State private var options: PosterGlanceRenderOptions
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var isExporting = false
    @State private var expandCreatorEditor: Bool
    @State private var expandCardEditors = false
    @State private var previewViewportWidth: CGFloat = 460
    @State private var previewViewportHeight: CGFloat = 580
    @State private var sheetContainerWidth: CGFloat = 0
    @State private var bodyFrameInGlobal: CGRect = .zero
    // 外屏紧凑单列「看预览也能打字」：软键盘弹起或手动收起时预览缩为顶部迷你横条
    @State private var isSoftKeyboardVisible = false
    @State private var userCollapsedPreview = false
    @State private var shareAnchor = DuoShareAnchorBox()

    init(request: PosterGlanceShareRequest, onClose: (() -> Void)? = nil) {
        self.request = request
        self.onClose = onClose
        let initialTurn = request.initialTurn ?? Turn(prompt: "", systemPrompt: "")
        let savedCreator = SocialPosterCreatorStore.load()
        let initialOptions = PosterGlanceRenderOptions(
            labelMode: request.initialLabelMode,
            skin: SocialPosterSkinCatalog.defaultSkinID,
            aspectStyle: .portrait3x4,
            creatorSignature: savedCreator
        )
        _selectedTurnID = State(initialValue: initialTurn.id)
        _options = State(initialValue: initialOptions)
        _expandCreatorEditor = State(initialValue: savedCreator.isEnabled)
        _payload = State(
            initialValue: PosterGlanceBuilder.build(
                from: initialTurn,
                mode: request.mode,
                labelMode: initialOptions.labelMode
            )
        )
    }

    private var currentTurn: Turn? {
        request.turns.first(where: { $0.id == selectedTurnID }) ?? request.initialTurn
    }

    private var activeSkin: SocialPosterSkinTokens {
        SocialPosterSkinCatalog.tokens(for: options.skin)
    }

    private var resolvedOutput: (payload: PosterGlancePayload, report: ExportSanitizationReport) {
        payload.resolvedForDisplay(options: options)
    }

    private var activeCanvasWidth: CGFloat {
        PosterGlanceRenderer.canvasWidth(for: options)
    }

    private var activeFixedCanvasSize: CGSize? {
        PosterGlanceRenderer.fixedCanvasPointSize(for: options)
    }

    private var generatedSocialCopy: GeneratedSocialPosterCopy {
        SocialPosterCopyGenerator.generate(payload: payload, options: options)
    }

    private var isCompactHeader: Bool {
        SocialStudioSheetChromeSpec.usesCompactHeader(
            posture: duoContext.posture,
            containerWidth: sheetContainerWidth
        )
    }

    private var isNarrowControls: Bool {
        let effectiveWidth = sheetContainerWidth > 0 ? sheetContainerWidth : duoContext.containerSize.width
        return duoContext.isOuterCompact || (effectiveWidth.isFinite && effectiveWidth > 0 && effectiveWidth < 460)
    }

    var body: some View {
        VStack(spacing: 0) {
            sheetHeader
            Divider()
            #if os(macOS)
            macSplitBody
            #else
            iosAdaptiveBody
            #endif
            Divider()
            exportActionFooter
        }
        .kownSocialFullBleedWindowBackground()
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if width > 120, abs(sheetContainerWidth - width) > 2 {
                sheetContainerWidth = width
            }
        }
        .kownTrackSoftKeyboard(isVisible: $isSoftKeyboardVisible)
        #if os(macOS)
        .frame(minWidth: 780, idealWidth: 1020, minHeight: 640, idealHeight: 780)
        #else
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        #endif
        .onChange(of: selectedTurnID) { _, nextID in
            guard let turn = request.turns.first(where: { $0.id == nextID }) else { return }
            payload = PosterGlanceBuilder.build(
                from: turn,
                mode: request.mode,
                labelMode: options.labelMode
            )
        }
        .onChange(of: options.creatorSignature) { _, updated in
            SocialPosterCreatorStore.save(updated)
        }
        .kownEraseToAnyView()
    }

    // MARK: - 顶部标题栏

    private var sheetHeader: some View {
        let compact = isCompactHeader
        let embeddedHost = chromeHost.isEmbedded
        let btnHeight = iPhoneDuoChromeMetrics.headerButtonSide
        let titleCluster = HStack(spacing: 10) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(activeSkin.canvasGradient)
                Image(systemName: activeSkin.symbolName)
                    .font(.system(size: embeddedHost ? 12 : 14, weight: .bold))
                    .foregroundStyle(activeSkin.bannerFill.color)
            }
            .frame(width: embeddedHost ? 28 : 34, height: embeddedHost ? 28 : 34)
            .kownEraseToAnyView()

            VStack(alignment: .leading, spacing: 2) {
                Text(compact || embeddedHost ? "爆款海报工坊" : "一眼看结论 · 爆款海报工坊")
                    .font(.system(embeddedHost ? .subheadline : .headline, design: .rounded).weight(.bold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                if !embeddedHost {
                    Text("\(request.mode.localizedDisplayName)模式 · \(activeSkin.name) · 3× PNG")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .kownEraseToAnyView()

        let resetBtn = Button {
            resetPayloadFromTurn()
        } label: {
            Label(compact || embeddedHost ? "重置" : "重置文案", systemImage: "arrow.counterclockwise")
                .font(.caption.weight(.semibold))
                .frame(minHeight: btnHeight)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .fixedSize()
        .accessibilityLabel("重置海报文案")
        .kownEraseToAnyView()

        let doneBtn = Button {
            SocialWorkshopCloseRouting.close(onClose: onClose, dismiss: dismiss)
        } label: {
            Text("完成")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
                .frame(minHeight: btnHeight)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .fixedSize()
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("完成并关闭爆款海报工坊")
        .kownEraseToAnyView()

        let turnPicker: AnyView = {
            guard request.turns.count > 1 else { return EmptyView().kownEraseToAnyView() }
            return Picker("选择轮次", selection: $selectedTurnID) {
                ForEach(Array(request.turns.enumerated()), id: \.element.id) { idx, turn in
                    Text("第 \(idx + 1) 轮 · \(String(turn.prompt.prefix(12)))")
                        .tag(turn.id)
                }
            }
            .labelsHidden()
            .frame(maxWidth: compact ? .infinity : 180)
            .accessibilityLabel("选择要生成海报的对话轮次")
            .kownEraseToAnyView()
        }()

        return VStack(spacing: compact && request.turns.count > 1 ? 8 : 0) {
            HStack(spacing: 8) {
                titleCluster
                Spacer(minLength: 6)
                if !compact && request.turns.count > 1 {
                    turnPicker
                }
                resetBtn
                if !embeddedHost {
                    doneBtn
                }
            }
            if compact && request.turns.count > 1 {
                turnPicker
            }
        }
        .padding(.horizontal, compact ? 14 : 18)
        .padding(.vertical, embeddedHost ? 6 : 10)
        .background(.bar)
        .kownEraseToAnyView()
    }

    // MARK: - 主体布局（macOS 双栏 / iOS 自适应）

    #if os(macOS)
    private var macSplitBody: some View {
        HStack(spacing: 0) {
            previewStage
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            Divider()
            ScrollView {
                controlsPanel
                    .padding(18)
            }
            .frame(width: 392)
            .background(Color.platformWindowBackground)
        }
        .kownEraseToAnyView()
    }
    #else
    /// iOS 自适应主体：
    /// - 951×669 纵向物理折痕：严格对称避让 24pt 竖折痕（废弃偏心 +71.5pt 的 0.46/392pt 规则）；
    /// - 669×951 横向物理折痕：上预览舞台 + 24pt 水平折痕槽 + 下调参区（`AnyLayout` 保持结构身份不断焦）；
    /// - 5.4" 外屏紧凑单列：去除同向嵌套 ScrollView 并回收右侧 84pt 状态列。
    private var iosAdaptiveBody: some View {
        let effectiveFrame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: bodyFrameInGlobal,
            fallbackContext: duoContext
        )
        let splitMode = GlancePosterWorkshopLayout.resolveSplitMode(
            context: duoContext,
            viewport: duoViewport,
            containerFrameInGlobal: effectiveFrame
        )
        return Group {
            if splitMode.isSingleColumn {
                iosCompactBody
            } else {
                iosMultiPaneBody(splitMode: splitMode)
            }
        }
        .onGeometryChange(for: CGRect.self) { proxy in
            proxy.frame(in: .global)
        } action: { frame in
            if frame.width > 100, frame.height > 100,
               abs(bodyFrameInGlobal.width - frame.width) > 1
                || abs(bodyFrameInGlobal.height - frame.height) > 1
                || abs(bodyFrameInGlobal.minX - frame.minX) > 1
                || abs(bodyFrameInGlobal.minY - frame.minY) > 1 {
                bodyFrameInGlobal = frame
            }
        }
        .kownEraseToAnyView()
    }

    private func iosMultiPaneBody(splitMode: SocialWorkshopSplitMode) -> AnyView {
        let isHorizontalCrease = splitMode.isHorizontalHingeSplit
        let stackLayout = isHorizontalCrease
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))

        let previewWidth: CGFloat? = {
            if case .verticalHingeSideBySide(let leftWidth, _, _) = splitMode { return leftWidth }
            return nil
        }()
        let previewHeight: CGFloat? = {
            if case .horizontalHingeTopBottom(let upperHeight, _, _) = splitMode { return upperHeight }
            return nil
        }()
        let controlsWidth: CGFloat? = {
            switch splitMode {
            case .verticalHingeSideBySide(_, _, let rightWidth): return rightWidth
            case .desktopAsymmetric(_, let inspectorWidth): return inspectorWidth
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let controlsHeight: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let lowerHeight) = splitMode { return lowerHeight }
            return nil
        }()

        return stackLayout {
            previewStage
                .frame(width: previewWidth, height: previewHeight)
                .frame(
                    maxWidth: previewWidth == nil ? .infinity : nil,
                    maxHeight: previewHeight == nil ? .infinity : nil
                )
                .kownEraseToAnyView()

            switch splitMode {
            case .verticalHingeSideBySide(_, let gutterWidth, _):
                DuoHingeGutterDivider(width: gutterWidth, axis: .verticalCrease)
            case .horizontalHingeTopBottom(_, let gutterHeight, _):
                DuoHingeGutterDivider(width: gutterHeight, axis: .horizontalCrease)
            case .desktopAsymmetric:
                Divider()
            case .singleColumn:
                EmptyView()
            }

            ScrollView {
                controlsPanel
                    .padding(16)
            }
            .kownSocialScrollKeyboardDismiss()
            .frame(width: controlsWidth, height: controlsHeight)
            .frame(
                maxWidth: controlsWidth == nil ? .infinity : nil,
                maxHeight: controlsHeight == nil ? .infinity : nil
            )
            .background(Color.platformWindowBackground)
            .kownEraseToAnyView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kownEraseToAnyView()
    }

    /// 外屏紧凑单列：单一纵向 ScrollView（预览不再自带同向 ScrollView）；
    /// 预览条与大预览均为可选分支，键盘弹起切换时调参区身份稳定、不丢输入焦点。
    private var iosCompactBody: AnyView {
        let collapsed = SocialWorkshopPreviewStripSpec.isCollapsed(
            usesCompactLayout: true,
            keyboardVisible: isSoftKeyboardVisible,
            userCollapsed: userCollapsedPreview
        )
        let compactStageHeight = max(280, min(460, previewViewportHeight * 0.56))
        return VStack(spacing: 0) {
            if collapsed {
                glanceMiniPreviewStrip
                    .transition(.move(edge: .top).combined(with: .opacity))
                Divider()
            }
            ScrollView {
                VStack(spacing: 18) {
                    if !collapsed {
                        SocialWorkshopCollapsePreviewButton(tint: activeSkin.swatchPrimary.color) {
                            withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = true }
                        }
                        previewStageContent(availableHeight: compactStageHeight)
                            .background(previewStageBackdrop)
                    }
                    controlsPanel
                        .padding(.horizontal, 16)
                        .padding(.bottom, 16)
                }
                .padding(.top, collapsed ? 12 : 4)
            }
            .kownSocialScrollKeyboardDismiss()
            .onGeometryChange(for: CGSize.self) { proxy in
                proxy.size
            } action: { size in
                if size.width > 100, abs(previewViewportWidth - size.width) > 1 {
                    previewViewportWidth = size.width
                }
                if size.height > 150, abs(previewViewportHeight - size.height) > 1 {
                    previewViewportHeight = size.height
                }
            }
            .kownSocialReclaimOuterStatusColumn()
            .background(Color.platformWindowBackground, ignoresSafeAreaEdges: .all)
        }
        .animation(.easeInOut(duration: 0.22), value: collapsed)
        .kownEraseToAnyView()
    }

    private var glanceMiniPreviewStrip: AnyView {
        let resolved = resolvedOutput
        let fixed = activeFixedCanvasSize
        let thumbHeight = SocialWorkshopPreviewStripSpec.thumbnailMaxHeight(keyboardVisible: isSoftKeyboardVisible)
        let thumbWidth: CGFloat = {
            guard let fixed, fixed.height > 0 else { return 80 }
            return min(160, fixed.width * thumbHeight / fixed.height)
        }()
        let thumbnail = PosterGlanceFittedPreview(
            payload: resolved.payload,
            options: options,
            canvasWidth: activeCanvasWidth,
            fixedCanvasSize: fixed,
            availableWidth: thumbWidth,
            availableHeight: thumbHeight
        )
        .kownEraseToAnyView()
        return SocialWorkshopMiniPreviewStrip(
            thumbnail: thumbnail,
            title: "实时预览 · \(activeSkin.shortName)",
            subtitle: isSoftKeyboardVisible ? "边打字边看效果，收起键盘恢复大图" : "已收起预览，点右侧按钮恢复大图",
            tint: activeSkin.swatchPrimary.color,
            isKeyboardCompact: isSoftKeyboardVisible
        ) {
            withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = false }
        }
        .kownEraseToAnyView()
    }
    #endif

    // MARK: - 实时海报预览舞台

    /// 预览舞台内容（不含滚动容器）：双栏 / 桌面由 `previewStage` 包一层独立 ScrollView，外屏紧凑态直接嵌入单一纵向 ScrollView。
    private func previewStageContent(availableHeight: CGFloat) -> some View {
        let resolved = resolvedOutput
        return VStack(spacing: 14) {
            previewStageHeader
            PosterGlanceFittedPreview(
                payload: resolved.payload,
                options: options,
                canvasWidth: activeCanvasWidth,
                fixedCanvasSize: activeFixedCanvasSize,
                availableWidth: max(220, previewViewportWidth - (isCompactHeader ? 28 : 40)),
                availableHeight: max(280, availableHeight - 110)
            )
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .shadow(color: Color.black.opacity(0.22), radius: 22, x: 0, y: 12)
            .kownEraseToAnyView()

            sanitizationBadge(report: resolved.report)
                .padding(.horizontal, 16)
        }
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity)
        .kownEraseToAnyView()
    }

    private var previewStage: some View {
        ScrollView([.vertical]) {
            previewStageContent(
                availableHeight: min(isCompactHeader ? 460 : previewViewportHeight, previewViewportHeight)
            )
        }
        .kownEraseToAnyView()
        .background(previewStageBackdrop)
        .onGeometryChange(for: CGSize.self) { proxy in
            proxy.size
        } action: { size in
            if size.width > 100, abs(previewViewportWidth - size.width) > 1 {
                previewViewportWidth = size.width
            }
            if size.height > 150, abs(previewViewportHeight - size.height) > 1 {
                previewViewportHeight = size.height
            }
        }
        .kownEraseToAnyView()
    }

    private var previewStageHeader: some View {
        let formatTone = PosterShareSheetContrast.formatBadgeTone(colorScheme: colorScheme)
        let ratioTitle = options.aspectStyle?.title ?? options.style.title
        let specText = options.aspectStyle.map { "\($0.pixelSpecLabel) · 3× PNG" } ?? "3× PNG"

        return HStack(spacing: 8) {
            Label("\(activeSkin.shortName) · \(ratioTitle)", systemImage: options.aspectStyle?.symbolName ?? "photo.artframe")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 4)
            Text(specText)
                .font(.system(.caption2, design: .monospaced).weight(.bold))
                .foregroundStyle(PosterShareSheetContrast.foregroundColor(for: formatTone))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .kownEraseToAnyView()
                .background(
                    PosterGlancePalette.amberBanner.opacity(colorScheme == .dark ? 0.20 : 0.24),
                    in: Capsule()
                )
                .overlay {
                    if colorScheme == .dark {
                        Capsule()
                            .strokeBorder(PosterGlancePalette.amberBanner.opacity(0.42), lineWidth: 0.8)
                    }
                }
        }
        .padding(.horizontal, 16)
        .kownEraseToAnyView()
    }

    private var previewStageBackdrop: some View {
        LinearGradient(
            colors: [
                Color.primary.opacity(0.03),
                activeSkin.swatchPrimary.color.opacity(colorScheme == .dark ? 0.14 : 0.08)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        .ignoresSafeArea()
        .kownEraseToAnyView()
    }

    private func sanitizationBadge(report: ExportSanitizationReport) -> some View {
        let icon: String
        let tint: Color
        if !report.sanitizationEnabled {
            icon = "exclamationmark.shield"
            tint = .orange
        } else if report.hasSensitiveContent {
            icon = "checkmark.shield.fill"
            tint = .green
        } else {
            icon = "lock.shield"
            tint = .secondary
        }
        return HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
            Text(report.summaryText)
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
                .lineLimit(2)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .kownEraseToAnyView()
    }

    // MARK: - 实时控制与文案微调面板

    private var controlsPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            skinPickerSection
            aspectRatioSection
            stylePickerSection
            creatorSignatureSection
            socialCopySection
            labelModeSection
            privacyToggleSection
            posterCopyEditorSection
            cardEditorsSection
        }
        .kownEraseToAnyView()
    }

    // MARK: - 1. 可视化 6 皮肤色卡选择器

    private var skinPickerSection: some View {
        let columns = isNarrowControls ? 2 : 3
        let rows = AnswerCardExportLayout.chunkedRows(SocialPosterSkinCatalog.allSkins, columns: columns)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("主题皮肤（6 款色卡秒切）", systemImage: "paintpalette.fill")
                Spacer(minLength: 4)
                Text(activeSkin.recommendedPlatform)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
            }

            VStack(spacing: 8) {
                ForEach(Array(rows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 8) {
                        ForEach(row, id: \.id) { skin in
                            skinSwatchButton(skin)
                        }
                    }
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func skinSwatchButton(_ skin: SocialPosterSkinTokens) -> some View {
        let selected = options.skin == skin.id
        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                options.skin = skin.id
            }
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 0) {
                    skin.swatchPrimary.color
                    skin.swatchSecondary.color.frame(width: 24)
                    skin.swatchAccent.color.frame(width: 16)
                }
                .frame(height: 18)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.14), lineWidth: 0.6)
                }
                .kownEraseToAnyView()

                HStack(spacing: 3) {
                    Text(skin.shortName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(colorScheme == .dark ? PosterGlancePalette.amberBanner : PosterGlancePalette.royalBlueCanvas)
                    }
                }

                Text(skin.recommendedPlatform)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            .padding(8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kownEraseToAnyView()
            .background(
                PosterShareSheetContrast.swatchCardBackground(isSelected: selected, colorScheme: colorScheme),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        PosterShareSheetContrast.swatchCardBorder(isSelected: selected, colorScheme: colorScheme),
                        lineWidth: selected ? 1.6 : 0.9
                    )
            }
            .kownEraseToAnyView()
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    // MARK: - 2. 四社媒画幅比例切换

    private var aspectRatioSection: some View {
        let aspectRows = isNarrowControls
            ? AnswerCardExportLayout.chunkedRows(PosterGlanceAspectStyle.allCases, columns: 2)
            : [PosterGlanceAspectStyle.allCases]
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("社媒画幅比例", systemImage: "aspectratio.fill")
                Spacer(minLength: 4)
                if let aspect = options.aspectStyle {
                    Text(aspect.pixelSpecLabel)
                        .font(.system(.caption2, design: .monospaced).weight(.semibold))
                        .foregroundStyle(.secondary)
                }
            }

            VStack(spacing: 7) {
                ForEach(Array(aspectRows.enumerated()), id: \.offset) { _, row in
                    HStack(spacing: 7) {
                        ForEach(row) { aspect in
                            aspectRatioButton(aspect)
                        }
                    }
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func aspectRatioButton(_ aspect: PosterGlanceAspectStyle) -> some View {
        let selected = options.aspectStyle == aspect
        let miniSize = aspectPreviewGlyphSize(for: aspect)

        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                options.aspectStyle = aspect
            }
        } label: {
            VStack(spacing: 4) {
                ZStack {
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .strokeBorder(
                            selected
                                ? (colorScheme == .dark ? PosterGlancePalette.amberBanner : PosterGlancePalette.royalBlueCanvas)
                                : Color.secondary.opacity(0.65),
                            lineWidth: selected ? 1.8 : 1.2
                        )
                        .frame(width: miniSize.width, height: miniSize.height)
                }
                .frame(height: 22)

                Text(aspect.ratioLabel)
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundStyle(.primary)

                Text(aspect.platformSubtitle)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .kownEraseToAnyView()
            .background(
                PosterShareSheetContrast.swatchCardBackground(isSelected: selected, colorScheme: colorScheme),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(
                        PosterShareSheetContrast.swatchCardBorder(isSelected: selected, colorScheme: colorScheme),
                        lineWidth: selected ? 1.5 : 0.9
                    )
            }
            .kownEraseToAnyView()
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private func aspectPreviewGlyphSize(for aspect: PosterGlanceAspectStyle) -> CGSize {
        switch aspect {
        case .square1x1: return CGSize(width: 15, height: 15)
        case .portrait3x4: return CGSize(width: 13.5, height: 18)
        case .story9x16: return CGSize(width: 11, height: 20)
        case .landscape16x9: return CGSize(width: 22, height: 12.5)
        }
    }

    // MARK: - 3. 版式风格

    private var stylePickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("版式构图", systemImage: "paintbrush.pointed.fill")
            HStack(spacing: 8) {
                ForEach(PosterGlanceStyle.allCases) { style in
                    styleCardButton(style)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func styleCardButton(_ style: PosterGlanceStyle) -> some View {
        let selected = options.style == style
        return Button {
            withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
                options.style = style
            }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 5) {
                    Image(systemName: style == .royalPoster ? "rectangle.portrait.inset.filled" : "square.grid.2x2")
                        .font(.caption.weight(.bold))
                    Text(style.shortTitle)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                }
                Text(style.subtitle)
                    .font(.caption2)
                    .foregroundStyle(selected ? Color.white.opacity(0.84) : .secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .foregroundStyle(selected ? Color.white : Color.primary)
            .kownEraseToAnyView()
            .background(
                selected
                    ? PosterShareSheetContrast.primaryExportTint(colorScheme: colorScheme)
                    : Color.platformControlBackground.opacity(0.75),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(
                        selected ? PosterGlancePalette.amberBanner : Color.primary.opacity(0.10),
                        lineWidth: selected ? 1.5 : 1
                    )
            }
            .kownEraseToAnyView()
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    // MARK: - 4. 创作者个人 IP 署名与二维码折叠配置

    private var creatorSignatureSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandCreatorEditor.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    sectionTitle("创作者个人 IP 署名与二维码", systemImage: "person.badge.shield.checkmark.fill")
                    Spacer(minLength: 4)
                    if options.creatorSignature.isEnabled {
                        Text(options.creatorSignature.shouldRenderQRCode ? "已启用 · 含码" : "已启用")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(colorScheme == .dark ? PosterGlancePalette.amberBanner : PosterGlancePalette.royalBlueCanvas)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(PosterGlancePalette.amberBanner.opacity(0.20), in: Capsule())
                    }
                    Image(systemName: expandCreatorEditor ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .kownEraseToAnyView()

            if expandCreatorEditor {
                creatorEditorCard
            }
        }
        .kownEraseToAnyView()
    }

    private var creatorEditorCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Toggle(isOn: $options.creatorSignature.isEnabled) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("在海报底部展示创作者署名角标")
                        .font(.subheadline.weight(.medium))
                    Text("自动记住本次填写内容，下次生成海报自动带出")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)

            if options.creatorSignature.isEnabled {
                HStack(spacing: 8) {
                    labeledField("创作者昵称") {
                        TextField("例如：Kown 评测君", text: $options.creatorSignature.displayName)
                            .textFieldStyle(.roundedBorder)
                    }
                    labeledField("@账号") {
                        TextField("@kown_ai", text: $options.creatorSignature.handle)
                            .textFieldStyle(.roundedBorder)
                    }
                }

                labeledField("一句话 Slogan") {
                    TextField("多模型实测，一眼看清分歧", text: $options.creatorSignature.slogan)
                        .textFieldStyle(.roundedBorder)
                }

                Toggle(isOn: $options.creatorSignature.showQRCode) {
                    Text("右下角嵌入 CoreImage 原生分享二维码")
                        .font(.caption.weight(.semibold))
                }
                .toggleStyle(.switch)

                if options.creatorSignature.showQRCode {
                    labeledField("主页 / 文章 / 公开对战页链接") {
                        TextField("https://kown.app/...", text: $options.creatorSignature.shareURLString)
                            .textFieldStyle(.roundedBorder)
                    }
                    labeledField("二维码引导词") {
                        TextField("扫码看原文", text: $options.creatorSignature.qrCaption)
                            .textFieldStyle(.roundedBorder)
                    }
                }
            }
        }
        .padding(12)
        .background(
            Color.platformControlBackground.opacity(0.68),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.10), lineWidth: 0.9)
        }
        .kownEraseToAnyView()
    }

    // MARK: - 5. 配套社媒发帖文案一键生成

    private var socialCopySection: some View {
        let copy = generatedSocialCopy
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                sectionTitle("配套社媒发帖文案", systemImage: "text.bubble.fill")
                Spacer(minLength: 4)
                Button {
                    copySocialPostText()
                } label: {
                    Label("一键复制文案", systemImage: "doc.on.clipboard.fill")
                        .font(.caption2.weight(.bold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text(copy.hookTitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)

                Text(copy.hashtags.joined(separator: " "))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .kownEraseToAnyView()
            .background(
                Color.platformControlBackground.opacity(0.65),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(Color.primary.opacity(0.09), lineWidth: 0.85)
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    // MARK: - 6. 模型名显示与隐私脱敏

    private var labelModeSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("模型名称显示", systemImage: "person.text.rectangle")
            Picker("模型名称显示", selection: $options.labelMode) {
                ForEach(PosterGlanceLabelMode.allCases) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            Text("当前预览：\(options.labelMode.subtitle)")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .kownEraseToAnyView()
    }

    private var privacyToggleSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("SafeShare 隐私脱敏", systemImage: "hand.raised.shield")
            Toggle(isOn: $options.sanitizePII) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("自动脱敏提问与结论中的敏感信息")
                        .font(.subheadline.weight(.medium))
                    Text("自动拦截手机号、邮箱、身份证、人名与 API 密钥")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.switch)
            .padding(12)
            .background(Color.platformControlBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .kownEraseToAnyView()
    }

    private var posterCopyEditorSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            sectionTitle("标题与顶部汇总微调", systemImage: "text.cursor")

            if options.style == .royalPoster {
                labeledField("海报大标题") {
                    TextField("四个 AI，一眼看结论", text: $payload.posterTitle)
                        .textFieldStyle(.roundedBorder)
                }
            }

            labeledField("顶部横幅汇总语") {
                HStack(spacing: 6) {
                    TextField(
                        "例如：3 个说不能，D 说能",
                        text: Binding(
                            get: {
                                payload.hasCustomBannerSummary
                                    ? payload.bannerSummary
                                    : PosterGlanceBuilder.buildBannerSummary(
                                        cards: payload.cards,
                                        labelMode: options.labelMode
                                    )
                            },
                            set: { newValue in
                                payload.bannerSummary = newValue
                                payload.hasCustomBannerSummary = true
                            }
                        )
                    )
                    .textFieldStyle(.roundedBorder)

                    if payload.hasCustomBannerSummary {
                        Button("自动") {
                            payload.hasCustomBannerSummary = false
                            payload.bannerSummary = PosterGlanceBuilder.buildBannerSummary(
                                cards: payload.cards,
                                labelMode: options.labelMode
                            )
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }
            }

            labeledField("分歧 / 焦点说明") {
                TextField("例如：分歧：加热够不够", text: $payload.bannerDivergence)
                    .textFieldStyle(.roundedBorder)
            }

            labeledField("底部提问原文") {
                TextField("输入或精简提问文案", text: $payload.promptText)
                    .textFieldStyle(.roundedBorder)
            }
        }
        .kownEraseToAnyView()
    }

    private var cardEditorsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    expandCardEditors.toggle()
                }
            } label: {
                HStack {
                    sectionTitle("各模型结论词微调（\(payload.cards.count) 张卡）", systemImage: "square.grid.2x2.fill")
                    Spacer()
                    Image(systemName: expandCardEditors ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if expandCardEditors {
                VStack(spacing: 10) {
                    ForEach($payload.cards) { $card in
                        singleCardEditorRow(card: $card)
                    }
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func singleCardEditorRow(card: Binding<PosterGlanceCardItem>) -> some View {
        let current = card.wrappedValue
        let headerTone = PosterShareSheetContrast.cardHeaderTone(
            isDissenting: current.isDissenting,
            colorScheme: colorScheme
        )
        let toggleTone = PosterShareSheetContrast.dissentToggleTone(
            isDissenting: current.isDissenting,
            colorScheme: colorScheme
        )

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(current.headerLabel(for: options.labelMode))
                    .font(.caption.weight(.bold))
                    .foregroundStyle(PosterShareSheetContrast.foregroundColor(for: headerTone))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .kownEraseToAnyView()
                    .background(
                        current.isDissenting
                            ? PosterGlancePalette.dissentCardFill
                            : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                        in: Capsule()
                    )
                    .overlay {
                        if !current.isDissenting {
                            Capsule()
                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.08), lineWidth: 0.75)
                        }
                    }

                Text(current.realDisplayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                Button {
                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                        card.wrappedValue.isDissenting.toggle()
                    }
                } label: {
                    Label(
                        current.isDissenting ? "异议高亮" : "多数派",
                        systemImage: current.isDissenting ? "sun.max.fill" : "circle.grid.2x2"
                    )
                    .font(.caption2.weight(.semibold))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .kownEraseToAnyView()
                    .background(
                        current.isDissenting
                            ? PosterGlancePalette.amberBanner.opacity(colorScheme == .dark ? 0.20 : 0.28)
                            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06),
                        in: Capsule()
                    )
                    .foregroundStyle(
                        current.isDissenting
                            ? PosterShareSheetContrast.foregroundColor(for: toggleTone)
                            : Color.secondary
                    )
                }
                .buttonStyle(.plain)
            }

            HStack(spacing: 8) {
                TextField("大字结论", text: card.verdict)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 96)
                TextField("一句话理由", text: card.rationale)
                    .textFieldStyle(.roundedBorder)
            }

            if current.verdict.count > 6 || current.rationale.count > 36 {
                let overBudget = current.verdict.count > 6 || current.rationale.count > 36
                Text("当前结论 \(current.verdict.count) 字 · 理由 \(current.rationale.count) 字（建议 ≤6 字结论 / ≤36 字理由，确保 1:1 与 16:9 画幅不裁切）")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(PosterShareSheetContrast.overflowWarningColor(isOverBudget: overBudget, colorScheme: colorScheme))
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .background(
            Color.platformControlBackground.opacity(0.62),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    current.isDissenting
                        ? PosterGlancePalette.amberBanner.opacity(0.75)
                        : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
        }
        .kownEraseToAnyView()
    }

    // MARK: - 底部高清导出操作栏

    private var exportActionFooter: some View {
        VStack(spacing: 8) {
            if let feedbackMessage {
                HStack(spacing: 6) {
                    Image(systemName: feedbackIsError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .foregroundStyle(feedbackIsError ? Color.orange : Color.green)
                    Text(feedbackMessage)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(feedbackIsError ? Color.orange : Color.primary)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
            }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    classicTurnImageButton
                    copySocialCaptionButton
                    Spacer(minLength: 6)
                    primaryExportButtons
                }
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        primaryExportButtons
                    }
                    HStack(spacing: 8) {
                        copySocialCaptionButton
                        classicTurnImageButton
                        Spacer(minLength: 0)
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(.bar)
        .kownEraseToAnyView()
    }

    private var copySocialCaptionButton: some View {
        HStack(spacing: 6) {
            Button {
                copySocialPostText()
            } label: {
                Label("复制发帖文案", systemImage: "text.badge.plus")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(isExporting)
            .accessibilityLabel("复制配套爆款发帖文案")

            Button {
                enqueuePosterToPublishHub()
            } label: {
                Label("入排期库", systemImage: "calendar.badge.plus")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(isExporting)
            .accessibilityLabel("将当前多模型海报文案送入社媒排期总控台并自动预检")
        }
        .kownEraseToAnyView()
    }

    @ViewBuilder
    private var classicTurnImageButton: some View {
        if let turn = currentTurn {
            Button {
                copyClassicTurnImage(turn)
            } label: {
                Label("复制传统并排长图", systemImage: "photo.on.rectangle")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .disabled(isExporting)
        }
    }

    @ViewBuilder
    private var primaryExportButtons: some View {
        Button {
            copyPosterPNG()
        } label: {
            Label("复制 3× 高清 PNG", systemImage: "doc.on.doc.fill")
                .font(.subheadline.weight(.bold))
        }
        .buttonStyle(.bordered)
        .disabled(isExporting)

        #if os(macOS)
        Button {
            savePosterPNGOnMac()
        } label: {
            Label("保存图片文件…", systemImage: "square.and.arrow.down.fill")
                .font(.subheadline.weight(.bold))
        }
        .buttonStyle(.borderedProminent)
        .tint(PosterShareSheetContrast.primaryExportTint(colorScheme: colorScheme))
        .disabled(isExporting)
        #else
        Button {
            sharePosterPNGOnIOS()
        } label: {
            Label("系统分享海报…", systemImage: "square.and.arrow.up")
                .font(.subheadline.weight(.bold))
        }
        .buttonStyle(.borderedProminent)
        .tint(PosterShareSheetContrast.primaryExportTint(colorScheme: colorScheme))
        .disabled(isExporting)
        .kownDuoShareAnchor(shareAnchor)
        #endif
    }

    // MARK: - 导出与交互动作

    private func resetPayloadFromTurn() {
        guard let turn = currentTurn else { return }
        withAnimation(.spring(response: 0.24, dampingFraction: 0.85)) {
            payload = PosterGlanceBuilder.build(
                from: turn,
                mode: request.mode,
                labelMode: options.labelMode
            )
        }
        showFeedback("已重新从本轮回答提炼结论与分歧", isError: false)
    }

    private func copySocialPostText() {
        let generated = generatedSocialCopy
        #if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setString(generated.fullText, forType: .string)
        #else
        UIPasteboard.general.string = generated.fullText
        #endif
        showFeedback("已复制配套爆款发帖文案与标签（\(generated.hashtags.count) 个标签）", isError: false)
    }

    private func enqueuePosterToPublishHub() {
        let generated = generatedSocialCopy
        guard !generated.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showFeedback("暂无可入库的文案", isError: true)
            return
        }
        let targetPlatform: SocialPlatform = options.aspectStyle == .square1x1 ? .wechatMoments : .xiaohongshu
        let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
            title: payload.promptText.isEmpty ? "多模型决策结论海报" : payload.promptText,
            platform: targetPlatform,
            hookLine: payload.promptText,
            body: generated.fullText,
            tags: generated.hashtags,
            notes: "来源：一眼看结论海报工坊（\(activeSkin.shortName) · \(options.aspectStyle?.pixelSpecLabel ?? "高清")）",
            sourceTitle: payload.promptText,
            sourceExcerpt: payload.cards.first?.verdict ?? ""
        )
        showFeedback(receipt.feedbackMessage, isError: false)
    }

    private func copyPosterPNG() {
        isExporting = true
        let ok = PosterGlanceRenderer.copyToClipboard(payload: payload, options: options)
        isExporting = false
        if ok {
            let ratioText = options.aspectStyle?.pixelSpecLabel ?? "高清"
            showFeedback("已复制 \(activeSkin.shortName) \(ratioText) 3× PNG 到剪贴板", isError: false)
        } else {
            showFeedback("海报渲染失败，请重试", isError: true)
        }
    }

    private func copyClassicTurnImage(_ turn: Turn) {
        let ok = AnswerImageExporter.copyTurnToClipboard(turn: turn, mode: request.mode)
        if ok {
            showFeedback("已复制传统并排完整长图到剪贴板", isError: false)
        } else {
            showFeedback("长图复制失败，请重试", isError: true)
        }
    }

    #if os(macOS)
    private func savePosterPNGOnMac() {
        isExporting = true
        guard let output = PosterGlanceRenderer.renderPNG(payload: payload, options: options) else {
            isExporting = false
            showFeedback("海报渲染失败，无法保存", isError: true)
            return
        }
        isExporting = false

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = PosterGlanceRenderer.suggestedFileName(
            for: payload,
            options: options
        )
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try output.pngData.write(to: url, options: .atomic)
                showFeedback("已保存 3× 高清海报（\(output.pixelWidth)×\(output.pixelHeight)px）", isError: false)
            } catch {
                showFeedback("保存失败：\(error.localizedDescription)", isError: true)
            }
        }
    }
    #else
    private func sharePosterPNGOnIOS() {
        isExporting = true
        defer { isExporting = false }
        guard let fileURL = PosterGlanceRenderer.writeTemporaryPNG(payload: payload, options: options) else {
            showFeedback("海报渲染失败，无法调用系统分享", isError: true)
            return
        }
        var items: [Any] = [fileURL]
        if let data = try? Data(contentsOf: fileURL), let image = UIImage(data: data) {
            items = [image, fileURL]
        }
        DuoAnchoredSharePresenter.present(
            items: items,
            from: shareAnchor,
            hingeRectInWindow: duoViewport.hingeRectInViewport,
            cleanupURLs: [fileURL]
        )
    }
    #endif

    private func showFeedback(_ message: String, isError: Bool) {
        withAnimation(.easeInOut(duration: 0.2)) {
            feedbackMessage = message
            feedbackIsError = isError
        }
    }

    // MARK: - 小组件辅助

    private func sectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.caption.weight(.bold))
            .foregroundStyle(.secondary)
    }

    private func labeledField<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
        .kownEraseToAnyView()
    }
}

/// 按预览舞台可用宽高比等比缩放海报画布，保证 1:1 / 3:4 / 9:16 / 16:9 在窄屏 iPhone 与桌面宽屏都能完整一屏看清。
/// 海报工坊 iOS 布局：7.6" 内屏 / 宽幅启用左右双栏实时预览 + 右侧调参（内屏中央 24pt 折痕槽），外屏紧凑单列。
struct GlancePosterWorkshopLayout: Equatable, Sendable {
    let usesDualPane: Bool
    let gutterWidth: CGFloat
    let controlsWidth: CGFloat

    static let minimumControlsWidth: CGFloat = 300
    static let maximumControlsWidth: CGFloat = 392

    static func resolve(posture: DuoDisplayPosture, containerWidth: CGFloat) -> GlancePosterWorkshopLayout {
        guard SocialStudioSheetChromeSpec.usesDualPane(posture: posture, containerWidth: containerWidth),
              containerWidth.isFinite, containerWidth > 0 else {
            return GlancePosterWorkshopLayout(usesDualPane: false, gutterWidth: 0, controlsWidth: 0)
        }
        let gutter: CGFloat = posture == .innerUnfolded ? iPhoneDuoSpec.innerHingeSafeGutter : 1
        let usable = max(0, containerWidth - gutter)
        let controls = min(maximumControlsWidth, max(minimumControlsWidth, (usable * 0.46).rounded()))
        return GlancePosterWorkshopLayout(usesDualPane: true, gutterWidth: gutter, controlsWidth: controls)
    }

    /// 折痕轴向感知分屏：951×669 严格 50/50 对齐 24pt 竖折痕，669×951 切为上下 24pt 横折痕分屏。
    static func resolveSplitMode(
        context: iPhoneDuoLayoutContext,
        viewport: DuoViewportMetrics,
        containerFrameInGlobal: CGRect
    ) -> SocialWorkshopSplitMode {
        SocialStudioSheetChromeSpec.resolveSplitMode(
            context: context,
            viewport: viewport,
            containerFrameInGlobal: containerFrameInGlobal,
            desktopInspectorWidth: maximumControlsWidth
        )
    }
}

struct PosterGlanceFittedPreview: View {
    let payload: PosterGlancePayload
    let options: PosterGlanceRenderOptions
    let canvasWidth: CGFloat
    let fixedCanvasSize: CGSize?
    let availableWidth: CGFloat
    let availableHeight: CGFloat

    @State private var measuredHeight: CGFloat = 620

    init(
        payload: PosterGlancePayload,
        options: PosterGlanceRenderOptions,
        canvasWidth: CGFloat,
        fixedCanvasSize: CGSize?,
        availableWidth: CGFloat,
        availableHeight: CGFloat
    ) {
        self.payload = payload
        self.options = options
        self.canvasWidth = canvasWidth
        self.fixedCanvasSize = fixedCanvasSize
        self.availableWidth = availableWidth
        self.availableHeight = availableHeight
    }

    private var effectiveHeight: CGFloat {
        fixedCanvasSize?.height ?? measuredHeight
    }

    /// 等比缩放倍率封顶 1.0，杜绝小画布在宽舞台下被非整数倍向上拉伸发虚。
    static func resolvedScaleFactor(
        canvasWidth: CGFloat,
        fixedCanvasSize: CGSize?,
        availableWidth: CGFloat,
        availableHeight: CGFloat
    ) -> CGFloat {
        guard canvasWidth.isFinite, availableWidth.isFinite, canvasWidth > 0, availableWidth > 0 else { return 1 }
        let widthScale = availableWidth / canvasWidth
        if let fixed = fixedCanvasSize, fixed.height > 0, availableHeight.isFinite, availableHeight > 0 {
            let heightScale = availableHeight / fixed.height
            return min(1.0, min(widthScale, heightScale))
        }
        return min(1.0, widthScale)
    }

    private var scaleFactor: CGFloat {
        Self.resolvedScaleFactor(
            canvasWidth: canvasWidth,
            fixedCanvasSize: fixedCanvasSize,
            availableWidth: availableWidth,
            availableHeight: availableHeight
        )
    }

    var body: some View {
        let scale = scaleFactor
        let targetHeight = effectiveHeight
        PosterGlanceCanvasView(payload: payload, options: options)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                if fixedCanvasSize == nil, height > 10, abs(measuredHeight - height) > 1 {
                    measuredHeight = height
                }
            }
            .scaleEffect(scale, anchor: .topLeading)
            .frame(
                width: canvasWidth * scale,
                height: targetHeight * scale,
                alignment: .topLeading
            )
            .kownEraseToAnyView()
    }
}
