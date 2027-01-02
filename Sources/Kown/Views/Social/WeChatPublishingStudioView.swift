import CoreGraphics
import SwiftUI
import UniformTypeIdentifiers
import WebKit

// MARK: - 微信生态发布工坊模式与 iPhone Duo 适配策略

/// 微信生态发布工坊双模式 Tab。
enum WeChatStudioTab: String, CaseIterable, Identifiable, Sendable {
    /// 微信公众号 100% 内联 CSS 手机仿真预览与一键带样式复制。
    case officialAccount
    /// 朋友圈防折叠短文案精炼 + 九宫格/四宫格高清切图导出。
    case momentsWorkshop

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .officialAccount: return "公众号排版"
        case .momentsWorkshop: return "朋友圈工坊"
        }
    }

    var symbol: String {
        switch self {
        case .officialAccount: return "doc.richtext"
        case .momentsWorkshop: return "square.grid.3x3.fill"
        }
    }
}

/// iPhone Duo 内外屏与桌面端布局度量策略（纯函数，便于单测校验）。
enum WeChatStudioLayoutMetrics {
    /// 是否启用双栏并排（7.6" 内屏展开态与桌面宽屏态双栏；5.4" 外屏单列堆叠）。
    static func usesSplitTwoColumn(for context: iPhoneDuoLayoutContext) -> Bool {
        switch context.posture {
        case .outerCompact:
            return false
        case .innerUnfolded, .desktopWide:
            return true
        }
    }

    /// 中央折痕安全槽宽度：内屏展开态严格保留 24pt 折痕避让区，桌面端 16pt，外屏 0pt。
    static func hingeSafeGutter(for context: iPhoneDuoLayoutContext) -> CGFloat {
        context.hingeGutter
    }

    /// 手机仿真预览框最大逻辑宽度（贴合微信客户端 iPhone 阅读宽度 375–390pt）。
    static func phonePreviewMaxWidth(for context: iPhoneDuoLayoutContext) -> CGFloat {
        switch context.posture {
        case .outerCompact:
            return max(300, min(390, context.containerSize.width - 28))
        case .innerUnfolded:
            return 372
        case .desktopWide:
            return 390
        }
    }

    /// 朋友圈组图九宫格/四宫格预览间距（复刻微信朋友圈紧凑 4pt 格距）。
    static func gridTileSpacing(for layout: MomentsGridLayout) -> CGFloat {
        layout == .grid2x2 ? 6 : 4
    }

    /// 折痕轴向感知分屏：951×669 严格 50/50 避让 24pt 竖折痕，669×951 上下 24pt 横折痕分屏。
    static func resolveSplitMode(
        context: iPhoneDuoLayoutContext,
        viewport: DuoViewportMetrics,
        containerFrameInGlobal: CGRect
    ) -> SocialWorkshopSplitMode {
        SocialStudioSheetChromeSpec.resolveSplitMode(
            context: context,
            viewport: viewport,
            containerFrameInGlobal: containerFrameInGlobal,
            desktopInspectorWidth: 410
        )
    }
}

// MARK: - 跨平台公众号手机仿真 WebView

#if os(macOS)
private struct WeChatPhonePreviewWebView: NSViewRepresentable {
    let htmlFragment: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.setValue(false, forKey: "drawsBackground")
        return web
    }

    func updateNSView(_ web: WKWebView, context: Context) {
        let document = Self.wrapForPhoneViewport(htmlFragment)
        guard context.coordinator.lastDocument != document else { return }
        context.coordinator.lastDocument = document
        web.loadHTMLString(document, baseURL: nil)
    }

    final class Coordinator { var lastDocument: String? }

    private static func wrapForPhoneViewport(_ fragment: String) -> String {
        """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0">
        </head>
        <body style="margin:0;padding:12px 14px 28px;background-color:#FFFFFF;-webkit-font-smoothing:antialiased;">
        \(fragment)
        </body>
        </html>
        """
    }
}
#else
private struct WeChatPhonePreviewWebView: UIViewRepresentable {
    let htmlFragment: String

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> WKWebView {
        let web = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        web.isOpaque = false
        web.backgroundColor = .white
        web.scrollView.backgroundColor = .white
        return web
    }

    func updateUIView(_ web: WKWebView, context: Context) {
        let document = Self.wrapForPhoneViewport(htmlFragment)
        guard context.coordinator.lastDocument != document else { return }
        context.coordinator.lastDocument = document
        web.loadHTMLString(document, baseURL: nil)
    }

    final class Coordinator { var lastDocument: String? }

    private static func wrapForPhoneViewport(_ fragment: String) -> String {
        """
        <!doctype html>
        <html lang="zh-CN">
        <head>
        <meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=1.0">
        </head>
        <body style="margin:0;padding:12px 14px 28px;background-color:#FFFFFF;-webkit-font-smoothing:antialiased;">
        \(fragment)
        </body>
        </html>
        """
    }
}
#endif

// MARK: - 微信生态发布工坊主视图（严格 AnyView 浅栈 + Duo 内外屏适配）

/// 微信公众号内联 CSS 仿真预览 & 朋友圈防折叠九宫格切图工坊。
///
/// 栈安全设计：严格遵循 iOS 1MB 主线程栈红线，单个连续修饰符链不超过 5 层，
/// 每个功能卡片、面板与分栏边界均通过 `.kownEraseToAnyView()` 截断泛型元数据嵌套深度。
struct WeChatPublishingStudioView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var duoViewport
    @Environment(\.socialWorkshopChromeHost) private var chromeHost

    // MARK: - 双模式状态

    @State private var activeTab: WeChatStudioTab
    @State private var articleTitle: String
    @State private var leadSummary: String
    @State private var authorName: String
    @State private var markdownSource: String
    @State private var selectedTheme: WeChatArticleTheme = .techDeepBlue
    @State private var extractLinksToFootnotes = true
    @State private var includeReadingHeader = true
    @State private var includeRoundtableCard = true
    @State private var safeShareEnabled = true
    @State private var roundtableCard: WeChatRoundtableCard?

    // 朋友圈状态
    @State private var momentsDraft: String
    @State private var gridLayout: MomentsGridLayout = .grid3x3
    @State private var showSequenceBadge = true
    @State private var badgePosition: MomentsBadgePosition = .bottomTrailing
    @State private var sourcePosterImage: CGImage?
    @State private var sliceResult: MomentsSliceResult?
    @State private var showImageImporter = false
    @State private var exportedFolderURL: URL?
    @State private var lastExportedTileURLs: [URL] = []

    // 统一状态反馈条、折痕几何与外屏键盘迷你预览
    @State private var statusMessage: String?
    @State private var statusIsError = false
    @State private var containerWidth: CGFloat = 0
    @State private var bodyFrameInGlobal: CGRect = .zero
    @State private var isSoftKeyboardVisible = false
    @State private var userCollapsedPreview = false
    @State private var shareAnchor = DuoShareAnchorBox()

    private let sourceTurn: Turn?
    private let sourceMode: ConversationMode
    /// 内嵌于工作台 / 社媒总控台时由父容器注入：「完成」与 `Esc` 返回上一级而非系统 dismiss 关掉整个工作台。
    private let onClose: (() -> Void)?

    // MARK: - 构造器

    /// 从任意 Markdown 启动微信生态发布工坊。
    init(
        initialMarkdown: String = WeChatPublishingStudioView.sampleMarkdown,
        articleTitle: String = "多模型圆桌深度观察：AI 工作流如何真正提效",
        leadSummary: String = "对比多家主流大模型的核心观点，浓缩可直接落地的执行清单与避坑要点。",
        authorName: String = "Kown 多模型专栏",
        roundtable: WeChatRoundtableCard? = nil,
        initialTab: WeChatStudioTab = .officialAccount,
        onClose: (() -> Void)? = nil
    ) {
        self.sourceTurn = nil
        self.sourceMode = .council
        self.onClose = onClose
        _activeTab = State(initialValue: initialTab)
        _articleTitle = State(initialValue: articleTitle)
        _leadSummary = State(initialValue: leadSummary)
        _authorName = State(initialValue: authorName)
        _markdownSource = State(initialValue: initialMarkdown)
        _roundtableCard = State(initialValue: roundtable)
        _momentsDraft = State(initialValue: MomentsAntiFoldRefiner.refine(initialMarkdown).refinedText)
    }

    /// 直接从一轮 Kown 多模型对话（`Turn`）启动发布工坊。
    init(
        turn: Turn,
        mode: ConversationMode = .council,
        articleTitle: String? = nil,
        initialTab: WeChatStudioTab = .officialAccount,
        onClose: (() -> Void)? = nil
    ) {
        self.sourceTurn = turn
        self.sourceMode = mode
        self.onClose = onClose

        let resolvedTitle = (articleTitle?.trimmingCharacters(in: .whitespacesAndNewlines)).flatMap { $0.isEmpty ? nil : $0 }
            ?? String(turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(40))
        let roundtable = WeChatArticleFormatter.buildRoundtableCard(from: turn, mode: mode)
        let leadSource = turn.synthesizedConclusion?.text
            ?? turn.chairSummary
            ?? turn.summaryText
            ?? turn.responses.values.first
            ?? ""
        let cleanLead = WeChatArticleFormatter.stripMarkdownSyntax(leadSource)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let combinedMarkdown: String = {
            var blocks: [String] = []
            if let synth = turn.synthesizedConclusion?.text, !synth.isEmpty {
                blocks.append("## 综合结论\n\n\(synth)")
            } else if let chair = turn.chairSummary, !chair.isEmpty {
                blocks.append("## 主席收敛结论\n\n\(chair)")
            }
            let ids = !turn.panelOrder.isEmpty ? turn.panelOrder : turn.responses.keys.sorted()
            for id in ids {
                guard let body = turn.responses[id], !body.isEmpty else { continue }
                let name = turn.providerSnapshot[id]?.displayName ?? "模型"
                blocks.append("### \(name)\n\n\(body)")
            }
            return blocks.isEmpty ? turn.prompt : blocks.joined(separator: "\n\n")
        }()

        let refinedMoments = MomentsAntiFoldRefiner.refineFromTurn(turn, mode: mode).refinedText

        _activeTab = State(initialValue: initialTab)
        _articleTitle = State(initialValue: resolvedTitle)
        _leadSummary = State(initialValue: String(cleanLead.prefix(110)))
        _authorName = State(initialValue: "Kown \(mode.localizedDisplayName)专栏")
        _markdownSource = State(initialValue: combinedMarkdown)
        _roundtableCard = State(initialValue: roundtable)
        _momentsDraft = State(initialValue: refinedMoments)
    }

    // MARK: - 实时编译计算属性

    private var formattingOptions: WeChatFormattingOptions {
        WeChatFormattingOptions(
            theme: selectedTheme,
            extractExternalLinksToFootnotes: extractLinksToFootnotes,
            extractBareURLsToFootnotes: extractLinksToFootnotes,
            includeReadingHeader: includeReadingHeader,
            includeRoundtableCard: includeRoundtableCard,
            articleTitle: articleTitle,
            leadSummary: leadSummary,
            authorName: authorName,
            publishDateText: ConversationChromeCopy.exportDate(Date()),
            sanitization: safeShareEnabled ? .safeDefault : .disabled
        )
    }

    private var formattedArticle: WeChatFormattedArticle {
        WeChatArticleFormatter.format(
            markdown: markdownSource,
            options: formattingOptions,
            roundtable: roundtableCard
        )
    }

    private var momentsAnalysis: MomentsAntiFoldAnalysis {
        MomentsAntiFoldRefiner.analyze(momentsDraft)
    }

    // MARK: - 主视图体（浅栈）

    private var resolvedSplitMode: SocialWorkshopSplitMode {
        let frame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: bodyFrameInGlobal,
            fallbackContext: duoContext
        )
        return WeChatStudioLayoutMetrics.resolveSplitMode(
            context: duoContext,
            viewport: duoViewport,
            containerFrameInGlobal: frame
        )
    }

    var body: some View {
        let base = VStack(spacing: 0) {
            studioTopBar
            Divider()
            activeTabContent
                .onGeometryChange(for: CGRect.self) { proxy in
                    proxy.frame(in: .global)
                } action: { frame in
                    if frame.width > 120, abs(containerWidth - frame.width) > 2 {
                        containerWidth = frame.width
                    }
                    if frame.width > 100, frame.height > 100,
                       abs(bodyFrameInGlobal.width - frame.width) > 1
                        || abs(bodyFrameInGlobal.height - frame.height) > 1
                        || abs(bodyFrameInGlobal.minX - frame.minX) > 1
                        || abs(bodyFrameInGlobal.minY - frame.minY) > 1 {
                        bodyFrameInGlobal = frame
                    }
                }
                .kownEraseToAnyView()
            if let statusMessage {
                statusBanner(statusMessage, isError: statusIsError)
            }
        }
        .kownSocialFullBleedWindowBackground()
        .kownTrackSoftKeyboard(isVisible: $isSoftKeyboardVisible)

        let sized: AnyView = {
            #if os(macOS)
            return base
                .frame(
                    minWidth: SocialStudioSheetChromeSpec.macWorkshopMinSize.width,
                    idealWidth: SocialStudioSheetChromeSpec.macWorkshopIdealSize.width,
                    minHeight: SocialStudioSheetChromeSpec.macWorkshopMinSize.height,
                    idealHeight: SocialStudioSheetChromeSpec.macWorkshopIdealSize.height
                )
                .kownEraseToAnyView()
            #else
            return base
            #endif
        }()

        return sized
            .fileImporter(
                isPresented: $showImageImporter,
                allowedContentTypes: [.image],
                allowsMultipleSelection: false
            ) { result in
                handleImportedImage(result)
            }
            .onAppear {
                if sliceResult == nil {
                    generateDefaultPosterAndSlice()
                }
            }
            .kownEraseToAnyView()
    }

    // MARK: - 顶栏导航与双模式 Tab 切换

    private var isCompactHeader: Bool {
        SocialStudioSheetChromeSpec.usesCompactHeader(
            posture: duoContext.posture,
            containerWidth: containerWidth
        )
    }

    private var usesSplitWorkspace: Bool {
        WeChatStudioLayoutMetrics.usesSplitTwoColumn(for: duoContext)
            && SocialStudioSheetChromeSpec.usesDualPane(posture: duoContext.posture, containerWidth: containerWidth)
    }

    private var studioTopBar: some View {
        let isCompact = isCompactHeader
        let embeddedHost = chromeHost.isEmbedded
        return VStack(spacing: isCompact ? 8 : 0) {
            HStack(spacing: 10) {
                titleCluster
                Spacer(minLength: 6)
                if !isCompact {
                    tabPickerControl
                }
                if !embeddedHost {
                    closeButton
                }
            }
            if isCompact {
                tabPickerControl
            }
        }
        .padding(.horizontal, duoContext.contentHorizontalInset)
        .padding(.vertical, embeddedHost ? 6 : 10)
        .background(.bar)
        .kownEraseToAnyView()
    }

    private var titleCluster: some View {
        let embeddedHost = chromeHost.isEmbedded
        return HStack(spacing: 8) {
            Image(systemName: "bubble.left.and.text.bubble.right.fill")
                .font(.system(size: embeddedHost ? 14 : 16, weight: .bold))
                .foregroundStyle(Color(red: 0.03, green: 0.76, blue: 0.38))
            VStack(alignment: .leading, spacing: 1) {
                Text("微信生态发布工坊")
                    .font(embeddedHost ? .subheadline.weight(.bold) : .headline.weight(.bold))
                    .lineLimit(1)
                if !embeddedHost {
                    Text(duoContext.posture.shortLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var tabPickerControl: some View {
        Picker("发布模式", selection: $activeTab) {
            ForEach(WeChatStudioTab.allCases) { tab in
                Label(tab.displayName, systemImage: tab.symbol)
                    .tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .frame(maxWidth: duoContext.isOuterCompact ? .infinity : 280)
        .kownEraseToAnyView()
    }

    private var closeButton: some View {
        Button {
            SocialWorkshopCloseRouting.close(onClose: onClose, dismiss: dismiss)
        } label: {
            Text("完成")
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 4)
                .frame(minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .fixedSize()
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("完成并关闭微信生态发布工坊")
        .kownEraseToAnyView()
    }

    // MARK: - 双模式主体分发

    private var activeTabContent: some View {
        Group {
            switch activeTab {
            case .officialAccount:
                officialAccountWorkspace
            case .momentsWorkshop:
                momentsWorkshopWorkspace
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kownEraseToAnyView()
    }

    // MARK: - Tab 1: 公众号排版仿真预览（AnyLayout 保活 WKWebView + 折痕轴向对齐 + 外屏键盘迷你条）

    private var officialAccountWorkspace: some View {
        let mode = resolvedSplitMode
        let isCompact = mode.isSingleColumn
        let collapsed = SocialWorkshopPreviewStripSpec.isCollapsed(
            usesCompactLayout: isCompact,
            keyboardVisible: isSoftKeyboardVisible,
            userCollapsed: userCollapsedPreview
        )
        let inset = duoContext.contentHorizontalInset
        let stackLayout = mode.isSideBySide
            ? AnyLayout(HStackLayout(spacing: 0))
            : AnyLayout(VStackLayout(spacing: 0))

        let leftW: CGFloat? = {
            if case .verticalHingeSideBySide(let w, _, _) = mode { return w }
            return nil
        }()
        let rightW: CGFloat? = {
            switch mode {
            case .verticalHingeSideBySide(_, _, let w): return w
            case .desktopAsymmetric(_, let inspectorW): return inspectorW
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let upperH: CGFloat? = {
            if case .horizontalHingeTopBottom(let h, _, _) = mode { return h }
            return nil
        }()
        let lowerH: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let h) = mode { return h }
            return nil
        }()
        let previewCompactH: CGFloat? = isCompact ? (collapsed ? 0 : 280) : upperH

        return VStack(spacing: 0) {
            if collapsed {
                wechatOfficialMiniPreviewStrip
                    .transition(.move(edge: .top).combined(with: .opacity))
                Divider()
            }

            stackLayout {
                // 保持单一稳定结构树：外屏折叠/展开、951×669 ⇄ 669×951 旋转全程不销毁重建 WKWebView。
                ScrollView {
                    VStack(spacing: 8) {
                        if isCompact && !collapsed {
                            SocialWorkshopCollapsePreviewButton(tint: colorFromHex(selectedTheme.accentHex)) {
                                withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = true }
                            }
                        }
                        officialAccountPhonePreviewColumn
                    }
                    .padding(inset)
                }
                .frame(width: rightW, height: previewCompactH)
                .frame(
                    maxWidth: rightW == nil ? .infinity : nil,
                    maxHeight: previewCompactH == nil ? .infinity : nil
                )
                .opacity(collapsed ? 0 : 1)
                .clipped()
                .kownEraseToAnyView()

                switch mode {
                case .verticalHingeSideBySide(_, let gutterWidth, _):
                    DuoHingeGutterDivider(width: gutterWidth, axis: .verticalCrease)
                case .horizontalHingeTopBottom(_, let gutterHeight, _):
                    DuoHingeGutterDivider(width: gutterHeight, axis: .horizontalCrease)
                case .desktopAsymmetric:
                    Divider()
                case .singleColumn:
                    if !collapsed { Divider() }
                }

                ScrollView {
                    officialAccountControlsColumn
                        .padding(inset)
                }
                .kownSocialScrollKeyboardDismiss()
                .frame(width: leftW, height: lowerH)
                .frame(
                    maxWidth: leftW == nil ? .infinity : nil,
                    maxHeight: lowerH == nil ? .infinity : nil
                )
                .kownEraseToAnyView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .kownSocialReclaimOuterStatusColumn()
        }
        .animation(.easeInOut(duration: 0.22), value: collapsed)
        .kownEraseToAnyView()
    }

    private var wechatOfficialMiniPreviewStrip: AnyView {
        let article = formattedArticle
        let accent = colorFromHex(selectedTheme.accentHex)
        let thumb = VStack(alignment: .leading, spacing: 3) {
            Text(articleTitle.isEmpty ? "公众号预览" : articleTitle)
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.black)
                .lineLimit(2)
            Text("\(article.characterCount) 字 · \(selectedTheme.displayName)")
                .font(.system(size: 8, weight: .medium))
                .foregroundStyle(accent)
                .lineLimit(1)
        }
        .padding(6)
        .frame(width: 96, height: SocialWorkshopPreviewStripSpec.thumbnailMaxHeight(keyboardVisible: isSoftKeyboardVisible), alignment: .topLeading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(accent.opacity(0.35), lineWidth: 1)
        }
        .kownEraseToAnyView()

        return SocialWorkshopMiniPreviewStrip(
            thumbnail: thumb,
            title: "公众号实时仿真 · \(selectedTheme.displayName)",
            subtitle: isSoftKeyboardVisible ? "边改 Markdown 边看字数，收起键盘恢复手机预览" : "已收起手机预览，点右侧按钮恢复",
            tint: accent,
            isKeyboardCompact: isSoftKeyboardVisible
        ) {
            withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = false }
        }
        .kownEraseToAnyView()
    }

    private var officialAccountControlsColumn: some View {
        let article = formattedArticle
        return VStack(alignment: .leading, spacing: 14) {
            themePickerCard
            articleMetadataCard
            articleOptionsCard(article: article)
            markdownEditorCard
            copyOfficialAccountButton(article: article)
        }
        .kownEraseToAnyView()
    }

    private var themePickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("5 套精品排版皮肤 · 1.75x 舒适屏读")
                .font(.subheadline.weight(.semibold))

            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 112), spacing: 8)],
                spacing: 8
            ) {
                ForEach(WeChatArticleTheme.allCases) { theme in
                    themeOptionTile(theme)
                }
            }
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md))
        .kownEraseToAnyView()
    }

    private func themeOptionTile(_ theme: WeChatArticleTheme) -> some View {
        let isSelected = selectedTheme == theme
        let tint = colorFromHex(theme.accentHex)
        return Button {
            selectedTheme = theme
        } label: {
            HStack(spacing: 6) {
                Circle()
                    .fill(tint)
                    .frame(width: 10, height: 10)
                Text(theme.displayName)
                    .font(.caption.weight(isSelected ? .bold : .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, minHeight: 36)
            .padding(.horizontal, 8)
            .background(isSelected ? tint.opacity(0.16) : Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8))
        }
        .buttonStyle(.plain)
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(isSelected ? tint : KownTheme.hairline, lineWidth: isSelected ? 1.5 : 1)
        }
        .kownEraseToAnyView()
    }

    private var articleMetadataCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("标题与开头导语")
                .font(.subheadline.weight(.semibold))
            TextField("文章标题", text: $articleTitle)
                .textFieldStyle(.roundedBorder)
            TextField("开头导语摘要（显示在阅读时长栏下方）", text: $leadSummary)
                .textFieldStyle(.roundedBorder)
            TextField("署名 / 专栏名", text: $authorName)
                .textFieldStyle(.roundedBorder)
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md))
        .kownEraseToAnyView()
    }

    private func articleOptionsCard(article: WeChatFormattedArticle) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle("外链自动提取至文末「参考链接」脚注", isOn: $extractLinksToFootnotes)
                .font(.callout)
            Toggle("包含开头导语与阅读时长栏", isOn: $includeReadingHeader)
                .font(.callout)
            if roundtableCard != nil {
                Toggle("附带多模型「AI 圆桌观点对照框」卡片", isOn: $includeRoundtableCard)
                    .font(.callout)
            }
            Toggle("SafeShare 自动脱敏敏感信息", isOn: $safeShareEnabled)
                .font(.callout)

            Text(article.sanitizationReport.summaryText)
                .font(.caption)
                .foregroundStyle(article.sanitizationReport.hasSensitiveContent ? .orange : .secondary)
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md))
        .kownEraseToAnyView()
    }

    private var markdownEditorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Markdown 正文源")
                .font(.subheadline.weight(.semibold))
            TextEditor(text: $markdownSource)
                .font(.system(.callout, design: .monospaced))
                .frame(minHeight: 150, maxHeight: 220)
                .padding(6)
                .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8))
                .kownSocialTextEditorKeyboardAccessory()
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md))
        .kownEraseToAnyView()
    }

    private func copyOfficialAccountButton(article: WeChatFormattedArticle) -> some View {
        HStack(spacing: 8) {
            Button {
                let result = WeChatArticleFormatter.copyToClipboard(article)
                statusMessage = result.statusMessage
                statusIsError = !result.succeeded
            } label: {
                Label("一键复制带样式排版（⌘V 直贴）", systemImage: "doc.on.clipboard.fill")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
            }
            .buttonStyle(.borderedProminent)
            .tint(colorFromHex(selectedTheme.accentHex))

            Button {
                let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
                    title: articleTitle.isEmpty ? "公众号深度专栏" : articleTitle,
                    platform: .wechatArticle,
                    hookLine: leadSummary.isEmpty ? articleTitle : leadSummary,
                    body: article.plainTextFallback,
                    tags: ["公众号", selectedTheme.displayName],
                    notes: "来源：微信排版工坊（皮肤：\(selectedTheme.displayName) · \(article.characterCount) 字 · \(article.footnotes.count) 条脚注）",
                    sourceTitle: articleTitle,
                    sourceExcerpt: leadSummary,
                    sanitize: safeShareEnabled
                )
                statusMessage = receipt.feedbackMessage
                statusIsError = false
            } label: {
                Label("入排期库", systemImage: "calendar.badge.plus")
                    .font(.callout.weight(.semibold))
                    .frame(minHeight: 40)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("将公众号文章送入社媒排期总控台并自动预检")
        }
        .kownEraseToAnyView()
    }

    private var officialAccountPhonePreviewColumn: some View {
        let article = formattedArticle
        let previewWidth = WeChatStudioLayoutMetrics.phonePreviewMaxWidth(for: duoContext)

        return VStack(spacing: 10) {
            HStack(spacing: 8) {
                Label("公众号手机仿真预览", systemImage: "iphone")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("约 \(article.characterCount) 字 · \(article.estimatedReadingMinutes) 分钟 · \(article.footnotes.count) 条脚注")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            wechatPhoneMockupFrame(article: article, width: previewWidth)
        }
        .kownEraseToAnyView()
    }

    private func wechatPhoneMockupFrame(article: WeChatFormattedArticle, width: CGFloat) -> some View {
        VStack(spacing: 0) {
            wechatPhoneTopChrome
            Divider()
            WeChatPhonePreviewWebView(htmlFragment: article.inlineHTML)
                .frame(minHeight: 520, idealHeight: 580)
                .kownEraseToAnyView()
        }
        .frame(maxWidth: width)
        .background(Color.white)
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.14), lineWidth: 2)
        }
        .kownEraseToAnyView()
    }

    private var wechatPhoneTopChrome: some View {
        HStack {
            Text("9:41")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.black)
            Spacer()
            Text(authorName.isEmpty ? "公众号预览" : authorName)
                .font(.caption.weight(.bold))
                .foregroundStyle(.black)
                .lineLimit(1)
            Spacer()
            Image(systemName: "ellipsis")
                .font(.caption.weight(.bold))
                .foregroundStyle(.black)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(red: 0.96, green: 0.96, blue: 0.97))
        .kownEraseToAnyView()
    }

    // MARK: - Tab 2: 朋友圈防折叠文案 + 九宫格切图工坊（AnyLayout + 折痕轴向 + 外屏键盘迷你条）

    private var momentsWorkshopWorkspace: some View {
        let mode = resolvedSplitMode
        let isCompact = mode.isSingleColumn
        let collapsed = SocialWorkshopPreviewStripSpec.isCollapsed(
            usesCompactLayout: isCompact,
            keyboardVisible: isSoftKeyboardVisible,
            userCollapsed: userCollapsedPreview
        )
        let inset = duoContext.contentHorizontalInset
        let stackLayout = mode.isSideBySide
            ? AnyLayout(HStackLayout(spacing: 0))
            : AnyLayout(VStackLayout(spacing: 0))

        let leftW: CGFloat? = {
            if case .verticalHingeSideBySide(let w, _, _) = mode { return w }
            return nil
        }()
        let rightW: CGFloat? = {
            switch mode {
            case .verticalHingeSideBySide(_, _, let w): return w
            case .desktopAsymmetric(_, let inspectorW): return inspectorW
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let upperH: CGFloat? = {
            if case .horizontalHingeTopBottom(let h, _, _) = mode { return h }
            return nil
        }()
        let lowerH: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let h) = mode { return h }
            return nil
        }()
        let gridCompactH: CGFloat? = isCompact ? (collapsed ? 0 : 290) : upperH

        return VStack(spacing: 0) {
            if collapsed {
                momentsMiniPreviewStrip
                    .transition(.move(edge: .top).combined(with: .opacity))
                Divider()
            }

            stackLayout {
                ScrollView {
                    VStack(spacing: 8) {
                        if isCompact && !collapsed {
                            SocialWorkshopCollapsePreviewButton(tint: Color(red: 0.03, green: 0.76, blue: 0.38)) {
                                withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = true }
                            }
                        }
                        momentsGridWorkshopColumn
                    }
                    .padding(inset)
                }
                .frame(width: rightW, height: gridCompactH)
                .frame(
                    maxWidth: rightW == nil ? .infinity : nil,
                    maxHeight: gridCompactH == nil ? .infinity : nil
                )
                .opacity(collapsed ? 0 : 1)
                .clipped()
                .kownEraseToAnyView()

                switch mode {
                case .verticalHingeSideBySide(_, let gutterWidth, _):
                    DuoHingeGutterDivider(width: gutterWidth, axis: .verticalCrease)
                case .horizontalHingeTopBottom(_, let gutterHeight, _):
                    DuoHingeGutterDivider(width: gutterHeight, axis: .horizontalCrease)
                case .desktopAsymmetric:
                    Divider()
                case .singleColumn:
                    if !collapsed { Divider() }
                }

                ScrollView {
                    momentsCopyEditorColumn
                        .padding(inset)
                }
                .kownSocialScrollKeyboardDismiss()
                .frame(width: leftW, height: lowerH)
                .frame(
                    maxWidth: leftW == nil ? .infinity : nil,
                    maxHeight: lowerH == nil ? .infinity : nil
                )
                .kownEraseToAnyView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .kownSocialReclaimOuterStatusColumn()
        }
        .animation(.easeInOut(duration: 0.22), value: collapsed)
        .kownEraseToAnyView()
    }

    private var momentsMiniPreviewStrip: AnyView {
        let accent = Color(red: 0.03, green: 0.76, blue: 0.38)
        let thumbSide = SocialWorkshopPreviewStripSpec.thumbnailMaxHeight(keyboardVisible: isSoftKeyboardVisible)
        let thumb: AnyView = {
            if let firstTile = sliceResult?.tiles.first {
                return Image(decorative: firstTile.cgImage, scale: 1.0, orientation: .up)
                    .resizable()
                    .scaledToFill()
                    .frame(width: thumbSide, height: thumbSide)
                    .clipped()
                    .kownEraseToAnyView()
            }
            return Image(systemName: "square.grid.3x3.fill")
                .font(.title2)
                .foregroundStyle(accent)
                .frame(width: thumbSide, height: thumbSide)
                .background(accent.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
                .kownEraseToAnyView()
        }()
        return SocialWorkshopMiniPreviewStrip(
            thumbnail: thumb,
            title: "朋友圈 \(gridLayout.shortName) · \(momentsAnalysis.riskLevel.displayLabel)",
            subtitle: isSoftKeyboardVisible ? "边精炼防折叠文案边保留九宫格，收起键盘恢复" : "已收起九宫格，点右侧按钮恢复",
            tint: accent,
            isKeyboardCompact: isSoftKeyboardVisible
        ) {
            withAnimation(.easeInOut(duration: 0.22)) { userCollapsedPreview = false }
        }
        .kownEraseToAnyView()
    }

    private var momentsCopyEditorColumn: some View {
        let analysis = momentsAnalysis
        return VStack(alignment: .leading, spacing: 12) {
            momentsRiskHeaderCard(analysis: analysis)
            momentsTextEditorCard
            momentsCopyActionRow
        }
        .kownEraseToAnyView()
    }

    private func momentsRiskHeaderCard(analysis: MomentsAntiFoldAnalysis) -> some View {
        let badgeColor: Color = {
            switch analysis.riskLevel {
            case .safe: return .green
            case .caution: return .orange
            case .highRisk: return .red
            }
        }()

        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("朋友圈防折叠检测")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text(analysis.riskLevel.displayLabel)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(badgeColor)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(badgeColor.opacity(0.14), in: Capsule())
            }
            Text(analysis.summaryText)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md))
        .kownEraseToAnyView()
    }

    private var momentsTextEditorCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("朋友圈短文案")
                .font(.subheadline.weight(.semibold))
            TextEditor(text: $momentsDraft)
                .font(.body)
                .frame(minHeight: 130, maxHeight: 190)
                .padding(6)
                .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8))
                .kownSocialTextEditorKeyboardAccessory()
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md))
        .kownEraseToAnyView()
    }

    private var momentsCopyActionRow: some View {
        HStack(spacing: 10) {
            Button {
                let config = MomentsAntiFoldConfig(
                    sanitization: safeShareEnabled ? .safeDefault : .disabled
                )
                let refined = MomentsAntiFoldRefiner.refine(momentsDraft, config: config)
                momentsDraft = refined.refinedText
                statusMessage = "已完成防折叠精炼：\(refined.afterAnalysis.summaryText)"
                statusIsError = false
            } label: {
                Label("一键防折叠精炼", systemImage: "wand.and.stars")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 38)
            }
            .buttonStyle(.borderedProminent)
            .kownEraseToAnyView()

            Button {
                Platform.copyText(momentsDraft)
                statusMessage = "已复制朋友圈文案（\(momentsAnalysis.visualLineCount) 行 · \(momentsAnalysis.characterCount) 字）"
                statusIsError = false
            } label: {
                Label("复制文案", systemImage: "doc.on.doc")
                    .font(.callout.weight(.semibold))
                    .frame(minHeight: 38)
            }
            .buttonStyle(.bordered)
            .kownEraseToAnyView()

            Button {
                let firstLine = momentsDraft
                    .components(separatedBy: .newlines)
                    .first(where: { !$0.trimmingCharacters(in: .whitespaces).isEmpty }) ?? "朋友圈短评"
                let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
                    title: String(firstLine.prefix(28)),
                    platform: .wechatMoments,
                    hookLine: firstLine,
                    body: momentsDraft,
                    tags: ["朋友圈", gridLayout.displayName],
                    notes: "来源：微信朋友圈防折叠工坊（\(momentsAnalysis.visualLineCount) 行）",
                    sourceTitle: articleTitle,
                    sourceExcerpt: firstLine,
                    sanitize: safeShareEnabled
                )
                statusMessage = receipt.feedbackMessage
                statusIsError = false
            } label: {
                Label("入排期库", systemImage: "calendar.badge.plus")
                    .font(.callout.weight(.semibold))
                    .frame(minHeight: 38)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("将朋友圈文案送入社媒排期总控台并自动预检")
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var momentsGridWorkshopColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            gridControlsCard
            gridPreviewCard
            gridExportActionRow
        }
        .kownEraseToAnyView()
    }

    private var gridControlsCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("九宫格 / 四宫格高清切图引擎")
                .font(.subheadline.weight(.semibold))

            Picker("切图规格", selection: $gridLayout) {
                ForEach(MomentsGridLayout.allCases) { layout in
                    Text(layout.displayName).tag(layout)
                }
            }
            .pickerStyle(.segmented)
            .onChange(of: gridLayout) { _, _ in
                resliceCurrentImage()
            }

            Toggle("切片角落绘制顺序编号角标（1/9…9/9）", isOn: $showSequenceBadge)
                .font(.callout)
                .onChange(of: showSequenceBadge) { _, _ in
                    resliceCurrentImage()
                }

            HStack(spacing: 8) {
                Button {
                    generateDefaultPosterAndSlice()
                } label: {
                    Label("生成多模型海报并切图", systemImage: "sparkles.rectangle.stack")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)

                Button {
                    showImageImporter = true
                } label: {
                    Label("导入本地大图切分", systemImage: "photo.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
            }
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md))
        .kownEraseToAnyView()
    }

    private var gridPreviewCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("朋友圈组图仿真效果（\(gridLayout.shortName)）")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let result = sliceResult {
                    Text("\(Int(result.tilePixelSize.width))×\(Int(result.tilePixelSize.height)) px / 张")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if let result = sliceResult {
                momentsTilesGrid(result)
            } else {
                Text("点击上方按钮生成总结海报或导入图片开始切图")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, minHeight: 200)
            }
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md))
        .kownEraseToAnyView()
    }

    private func momentsTilesGrid(_ result: MomentsSliceResult) -> some View {
        let spacing = WeChatStudioLayoutMetrics.gridTileSpacing(for: result.layout)
        let columns = Array(
            repeating: GridItem(.flexible(), spacing: spacing),
            count: result.layout.columns
        )
        return LazyVGrid(columns: columns, spacing: spacing) {
            ForEach(result.tiles) { tile in
                Image(decorative: tile.cgImage, scale: 1.0, orientation: .up)
                    .resizable()
                    .scaledToFill()
                    .aspectRatio(1, contentMode: .fit)
                    .clipped()
                    .kownEraseToAnyView()
            }
        }
        .frame(maxWidth: 340)
        .padding(8)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 12))
        .kownEraseToAnyView()
    }

    private var gridExportActionRow: some View {
        HStack(spacing: 10) {
            Button {
                exportCurrentGridTiles()
            } label: {
                #if os(iOS)
                Label("一键分享/存相册（\(gridLayout.tileCount) 张 PNG）", systemImage: "square.and.arrow.up.on.square.fill")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                #else
                Label("导出 \(gridLayout.tileCount) 张无损 PNG 组图", systemImage: "square.and.arrow.down.on.square.fill")
                    .font(.callout.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 40)
                #endif
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(red: 0.03, green: 0.76, blue: 0.38))
            .disabled(sliceResult == nil)
            .kownDuoShareAnchor(shareAnchor)

            #if os(macOS)
            if let folder = exportedFolderURL {
                Button {
                    Platform.revealInExplorer(folder)
                } label: {
                    Label("打开目录", systemImage: "folder")
                        .font(.callout.weight(.semibold))
                        .frame(minHeight: 40)
                }
                .buttonStyle(.bordered)
                .kownEraseToAnyView()
            }
            #else
            if !lastExportedTileURLs.isEmpty {
                Button {
                    DuoAnchoredSharePresenter.present(
                        items: lastExportedTileURLs,
                        from: shareAnchor,
                        hingeRectInWindow: duoViewport.hingeRectInViewport
                    )
                } label: {
                    Label("再次分享", systemImage: "square.and.arrow.up")
                        .font(.callout.weight(.semibold))
                        .frame(minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
                }
                .buttonStyle(.bordered)
                .kownEraseToAnyView()
            }
            #endif
        }
        .kownEraseToAnyView()
    }

    // MARK: - 底部状态提示条

    private func statusBanner(_ text: String, isError: Bool) -> some View {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isError ? .red : .green)
            Text(text)
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
            Spacer()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.platformControlBackground)
        .kownEraseToAnyView()
    }

    // MARK: - 切图与文件操作

    private func generateDefaultPosterAndSlice() {
        do {
            let poster: CGImage
            if let turn = sourceTurn {
                poster = try MomentsNineGridSlicer.renderSummaryPoster(
                    from: turn,
                    mode: sourceMode,
                    canvasPixels: 1200,
                    theme: selectedTheme
                )
            } else {
                let highlights = markdownSource
                    .components(separatedBy: "\n")
                    .map { WeChatArticleFormatter.stripMarkdownSyntax($0) }
                    .filter { $0.count >= 6 }
                    .prefix(4)
                poster = try MomentsNineGridSlicer.renderSummaryPoster(
                    title: articleTitle,
                    subtitle: "\(selectedTheme.displayName) · 微信生态一键发布",
                    highlights: Array(highlights),
                    canvasPixels: 1200,
                    accentHex: selectedTheme.accentHex
                )
            }
            sourcePosterImage = poster
            resliceCurrentImage()
        } catch {
            statusMessage = "生成总结海报失败：\(error.localizedDescription)"
            statusIsError = true
        }
    }

    private func resliceCurrentImage() {
        guard let img = sourcePosterImage else { return }
        do {
            let options = MomentsSliceOptions(
                layout: gridLayout,
                targetTilePixelSize: nil,
                showSequenceBadge: showSequenceBadge,
                badgePosition: badgePosition
            )
            sliceResult = try MomentsNineGridSlicer.slice(cgImage: img, options: options)
        } catch {
            statusMessage = "切图失败：\(error.localizedDescription)"
            statusIsError = true
        }
    }

    private func handleImportedImage(_ result: Result<[URL], Error>) {
        switch result {
        case .success(let urls):
            guard let url = urls.first else { return }
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let options = MomentsSliceOptions(
                    layout: gridLayout,
                    targetTilePixelSize: nil,
                    showSequenceBadge: showSequenceBadge,
                    badgePosition: badgePosition
                )
                let sliced = try MomentsNineGridSlicer.slice(imageData: data, options: options)
                if let source = CGImageSourceCreateWithData(data as CFData, nil),
                   let decoded = CGImageSourceCreateImageAtIndex(source, 0, nil) {
                    sourcePosterImage = decoded
                }
                sliceResult = sliced
                statusMessage = "已无损切分 \(sliced.tiles.count) 张 \(Int(sliced.tilePixelSize.width))×\(Int(sliced.tilePixelSize.height)) px 切片"
                statusIsError = false
            } catch {
                statusMessage = "读取图片失败：\(error.localizedDescription)"
                statusIsError = true
            }
        case .failure(let error):
            statusMessage = "选择图片取消或失败：\(error.localizedDescription)"
            statusIsError = true
        }
    }

    private func exportCurrentGridTiles() {
        guard let result = sliceResult else { return }
        let stamp = Int(Date().timeIntervalSince1970)
        let dir = Platform.userDocumentsDir
            .appendingPathComponent("Kown-Moments-Export", isDirectory: true)
            .appendingPathComponent("moments_\(stamp)", isDirectory: true)
        do {
            let urls = try MomentsNineGridSlicer.exportTiles(result, to: dir)
            exportedFolderURL = dir
            lastExportedTileURLs = urls
            #if os(iOS)
            DuoAnchoredSharePresenter.present(
                items: urls,
                from: shareAnchor,
                hingeRectInWindow: duoViewport.hingeRectInViewport
            )
            statusMessage = "已导出 \(urls.count) 张高清 PNG 并调起系统分享（可直接存相册或发微信）"
            #else
            statusMessage = "已导出 \(urls.count) 张高清 PNG 至 \(dir.lastPathComponent)"
            #endif
            statusIsError = false
        } catch {
            statusMessage = "导出组图失败：\(error.localizedDescription)"
            statusIsError = true
        }
    }

    // MARK: - 颜色与默认示例

    private func colorFromHex(_ hex: String) -> Color {
        let cleaned = hex.replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else {
            return .accentColor
        }
        return Color(
            red: Double((val >> 16) & 0xFF) / 255.0,
            green: Double((val >> 8) & 0xFF) / 255.0,
            blue: Double(val & 0xFF) / 255.0
        )
    }

    static let sampleMarkdown: String = """
    # AI 多模型协同的三个落地原则

    在微信公众号发布技术长文时，==100% 内联 CSS== 是保证样式不丢失的唯一可靠路径。参考 [Apple 开发者文档](https://developer.apple.com/documentation/swiftui) 与 [Swift 并发指南](https://docs.swift.org/swift-book/documentation/the-swift-programming-language/concurrency/)。

    > 好工具不是替你写更多废话，而是把多视角共识沉淀成清晰可复用的决策。

    ## 一、核心对比清单

    | 维度 | 单模型直出 | Kown 多模型圆桌 |
    | :--- | :---: | :---: |
    | 盲点覆盖 | 容易单一偏见 | 自动暴露分歧视角 |
    | 发布排版 | 手动调格式耗时 | 一键内联 CSS 复制 |

    ## 二、工程实现片段

    ```swift
    let article = WeChatArticleFormatter.format(markdown: source)
    WeChatArticleFormatter.copyToClipboard(article)
    ```

    - 自动将所有外链替换为上标脚注并在文末汇总
    - 自动串联 SafeShare 脱敏手机号与 API 密钥
    """
}
