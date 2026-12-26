import SwiftUI
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 分享海报编辑弹窗在浅色 / 深色系统外观下的高对比色策略（纯逻辑，便于单测验证）。
/// 1:1 海报画布本身维持皇家深海蓝 + 纯白 / 鹅黄锁定配色，不随系统外观反色；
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

/// 1:1 高清「四个 AI，一眼看结论」分享海报实时预览与导出弹窗。
struct GlancePosterShareSheetView: View {
    let request: PosterGlanceShareRequest

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @State private var selectedTurnID: UUID
    @State private var payload: PosterGlancePayload
    @State private var options = PosterGlanceRenderOptions()
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var isExporting = false
    @State private var expandCardEditors = true
    @State private var previewViewportWidth: CGFloat = 460
    #if os(iOS)
    @State private var activityPayload: PosterGlanceActivityPayload?
    #endif

    init(request: PosterGlanceShareRequest) {
        self.request = request
        let initialTurn = request.initialTurn ?? Turn(prompt: "", systemPrompt: "")
        let initialOptions = PosterGlanceRenderOptions(labelMode: request.initialLabelMode)
        _selectedTurnID = State(initialValue: initialTurn.id)
        _options = State(initialValue: initialOptions)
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

    private var resolvedOutput: (payload: PosterGlancePayload, report: ExportSanitizationReport) {
        payload.resolvedForDisplay(options: options)
    }

    private var activeCanvasWidth: CGFloat {
        options.style == .royalPoster
            ? PosterGlanceRenderer.posterCanvasWidth
            : PosterGlanceRenderer.compactCanvasWidth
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
        #if os(macOS)
        .frame(minWidth: 900, idealWidth: 980, minHeight: 700, idealHeight: 780)
        #else
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .sheet(item: $activityPayload) { item in
            PosterGlanceActivitySheet(activityItems: item.items)
        }
        #endif
        .onChange(of: selectedTurnID) { _, nextID in
            guard let turn = request.turns.first(where: { $0.id == nextID }) else { return }
            payload = PosterGlanceBuilder.build(
                from: turn,
                mode: request.mode,
                labelMode: options.labelMode
            )
        }
    }

    // MARK: - 顶部标题栏

    private var sheetHeader: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .fill(PosterGlancePalette.royalBlueCanvas)
                Image(systemName: "rectangle.grid.2x2.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(PosterGlancePalette.amberBanner)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text("一眼看结论 · 分享海报")
                    .font(.system(.headline, design: .rounded).weight(.bold))
                Text("\(request.mode.localizedDisplayName)模式 · 3× 高清 PNG 实时预览")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if request.turns.count > 1 {
                Picker("选择轮次", selection: $selectedTurnID) {
                    ForEach(Array(request.turns.enumerated()), id: \.element.id) { idx, turn in
                        Text("第 \(idx + 1) 轮 · \(String(turn.prompt.prefix(12)))")
                            .tag(turn.id)
                    }
                }
                .labelsHidden()
                .frame(maxWidth: 190)
            }

            Button {
                resetPayloadFromTurn()
            } label: {
                Label("重置文案", systemImage: "arrow.counterclockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)

            Button {
                dismiss()
            } label: {
                Text("完成")
                    .font(.subheadline.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .keyboardShortcut(.cancelAction)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .background(.bar)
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
            .frame(width: 368)
            .background(Color.platformWindowBackground)
        }
    }
    #else
    private var iosAdaptiveBody: some View {
        ScrollView {
            VStack(spacing: 18) {
                previewStage
                controlsPanel
                    .padding(.horizontal, 16)
                    .padding(.bottom, 16)
            }
            .padding(.top, 12)
        }
        .background(Color.platformWindowBackground)
    }
    #endif

    // MARK: - 实时海报预览舞台

    private var previewStage: some View {
        let resolved = resolvedOutput
        return ScrollView([.vertical]) {
            VStack(spacing: 14) {
                HStack(spacing: 8) {
                    Label(options.style.title, systemImage: options.style == .royalPoster ? "photo.artframe" : "rectangle.on.rectangle")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    let formatTone = PosterShareSheetContrast.formatBadgeTone(colorScheme: colorScheme)
                    Text("3× PNG")
                        .font(.system(.caption2, design: .monospaced).weight(.bold))
                        .foregroundStyle(PosterShareSheetContrast.foregroundColor(for: formatTone))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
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

                PosterGlanceFittedPreview(
                    payload: resolved.payload,
                    options: options,
                    canvasWidth: activeCanvasWidth,
                    availableWidth: max(260, previewViewportWidth - 36)
                )
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: Color.black.opacity(0.20), radius: 22, x: 0, y: 12)

                sanitizationBadge(report: resolved.report)
                    .padding(.horizontal, 16)
            }
            .padding(.vertical, 16)
            .frame(maxWidth: .infinity)
        }
        .background(
            LinearGradient(
                colors: [
                    Color.primary.opacity(0.03),
                    PosterGlancePalette.royalBlueCanvas.opacity(0.06)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if width > 100, abs(previewViewportWidth - width) > 1 {
                previewViewportWidth = width
            }
        }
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
    }

    // MARK: - 实时控制与文案微调面板

    private var controlsPanel: some View {
        VStack(alignment: .leading, spacing: 18) {
            stylePickerSection
            labelModeSection
            privacyToggleSection
            posterCopyEditorSection
            cardEditorsSection
        }
    }

    private var stylePickerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            sectionTitle("海报风格", systemImage: "paintbrush.pointed.fill")
            HStack(spacing: 8) {
                ForEach(PosterGlanceStyle.allCases) { style in
                    let selected = options.style == style
                    Button {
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
                        .background(
                            selected
                                ? PosterGlancePalette.royalBlueCanvas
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
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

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

            labeledField("琥珀横幅汇总语") {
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
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                let headerTone = PosterShareSheetContrast.cardHeaderTone(
                                    isDissenting: card.isDissenting,
                                    colorScheme: colorScheme
                                )
                                Text(card.headerLabel(for: options.labelMode))
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(PosterShareSheetContrast.foregroundColor(for: headerTone))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(
                                        card.isDissenting
                                            ? PosterGlancePalette.dissentCardFill
                                            : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                                        in: Capsule()
                                    )
                                    .overlay {
                                        if !card.isDissenting {
                                            Capsule()
                                                .strokeBorder(Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.08), lineWidth: 0.75)
                                        }
                                    }
                                Text(card.realDisplayName)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Spacer(minLength: 4)
                                let toggleTone = PosterShareSheetContrast.dissentToggleTone(
                                    isDissenting: card.isDissenting,
                                    colorScheme: colorScheme
                                )
                                Button {
                                    withAnimation(.spring(response: 0.22, dampingFraction: 0.85)) {
                                        card.isDissenting.toggle()
                                    }
                                } label: {
                                    Label(
                                        card.isDissenting ? "异议高亮" : "多数派",
                                        systemImage: card.isDissenting ? "sun.max.fill" : "circle.grid.2x2"
                                    )
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(
                                        card.isDissenting
                                            ? PosterGlancePalette.amberBanner.opacity(colorScheme == .dark ? 0.20 : 0.28)
                                            : Color.primary.opacity(colorScheme == .dark ? 0.12 : 0.06),
                                        in: Capsule()
                                    )
                                    .overlay {
                                        if card.isDissenting && colorScheme == .dark {
                                            Capsule()
                                                .strokeBorder(PosterGlancePalette.amberBanner.opacity(0.45), lineWidth: 0.8)
                                        }
                                    }
                                    .foregroundStyle(
                                        card.isDissenting
                                            ? PosterShareSheetContrast.foregroundColor(for: toggleTone)
                                            : Color.secondary
                                    )
                                }
                                .buttonStyle(.plain)
                            }

                            HStack(spacing: 8) {
                                TextField("大字结论", text: $card.verdict)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 96)
                                TextField("一句话理由", text: $card.rationale)
                                    .textFieldStyle(.roundedBorder)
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
                                    card.isDissenting
                                        ? PosterGlancePalette.amberBanner.opacity(0.75)
                                        : Color.primary.opacity(0.08),
                                    lineWidth: 1
                                )
                        }
                    }
                }
            }
        }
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
                    Spacer(minLength: 6)
                    primaryExportButtons
                }
                VStack(spacing: 8) {
                    HStack(spacing: 10) {
                        primaryExportButtons
                    }
                    if currentTurn != nil {
                        HStack {
                            classicTurnImageButton
                            Spacer(minLength: 0)
                        }
                    }
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
        }
        .background(.bar)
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

    private func copyPosterPNG() {
        isExporting = true
        let ok = PosterGlanceRenderer.copyToClipboard(payload: payload, options: options)
        isExporting = false
        if ok {
            showFeedback("已复制 3× 高清海报 PNG 到剪贴板", isError: false)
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
            style: options.style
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
        activityPayload = PosterGlanceActivityPayload(items: items)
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
    }
}

/// 按预览舞台可用宽度等比缩放海报画布，保证窄屏 iPhone 与桌面宽屏都能完整一屏看清。
private struct PosterGlanceFittedPreview: View {
    let payload: PosterGlancePayload
    let options: PosterGlanceRenderOptions
    let canvasWidth: CGFloat
    let availableWidth: CGFloat

    @State private var measuredHeight: CGFloat = 620

    private var scaleFactor: CGFloat {
        guard canvasWidth > 0, availableWidth > 0 else { return 1 }
        return min(1.0, availableWidth / canvasWidth)
    }

    var body: some View {
        let scale = scaleFactor
        PosterGlanceCanvasView(payload: payload, options: options)
            .onGeometryChange(for: CGFloat.self) { proxy in
                proxy.size.height
            } action: { height in
                if height > 10, abs(measuredHeight - height) > 1 {
                    measuredHeight = height
                }
            }
            .scaleEffect(scale, anchor: .topLeading)
            .frame(
                width: canvasWidth * scale,
                height: measuredHeight * scale,
                alignment: .topLeading
            )
    }
}

#if os(iOS)
private struct PosterGlanceActivityPayload: Identifiable {
    let id = UUID()
    let items: [Any]
}

private struct PosterGlanceActivitySheet: UIViewControllerRepresentable {
    let activityItems: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}
#endif
