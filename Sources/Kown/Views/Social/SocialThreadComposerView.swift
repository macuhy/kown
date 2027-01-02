import SwiftUI
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 跨平台串推（X Thread / Threads / 微博 / 即刻）仿真时间线编辑器。
///
/// 布局与安全特性：
/// - 仿真头像 + 纵向时间线连接线，实时渲染每楼编号后缀与字符环形进度条；
/// - 超字数楼层内置「一键拆成两楼」「一键瘦身」及可选流式 AI 润色精简；
/// - 集成首推 Hook 0–100 评分卡与 3 套备选钩子一键替换、SafeShare 脱敏保护；
/// - 深度适配 iPhone Duo 5.4" 外屏单列 / 7.6" 内屏 24pt 折痕安全双栏 / 桌面宽屏；
/// - 严守 iOS 1MB 主线程栈红线：单个修饰符链 ≤ 5 层并通过 `.kownEraseToAnyView()` 截断深层泛型。
struct SocialThreadComposerView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoLayoutContext) private var duoLayout
    @Environment(\.duoViewportMetrics) private var duoViewport
    @Environment(\.socialWorkshopChromeHost) private var chromeHost

    @State private var draft: SocialThreadDraft
    @State private var rawSourceText: String
    @State private var feedbackMessage: String?
    @State private var feedbackIsError = false
    @State private var showHookDrawer = false
    @State private var polishingPostID: UUID?
    @State private var activePolishTask: Task<Void, Never>?
    @State private var isRenderingImage = false
    @State private var containerWidth: CGFloat = 0
    @State private var bodyFrameInGlobal: CGRect = .zero
    @State private var shareAnchor = DuoShareAnchorBox()

    /// 可选流式 LLM 润色配置（提供时解锁单楼「AI 润色瘦身」流式交互）。
    let polishConfig: ProviderConfig?
    let polishAPIKey: String
    /// 内嵌于工作台 / 社媒总控台时由父容器注入：「完成」与 `Esc` 返回上一级而非系统 dismiss 关掉整个工作台。
    let onClose: (() -> Void)?

    init(
        draft: SocialThreadDraft,
        rawSourceText: String? = nil,
        polishConfig: ProviderConfig? = nil,
        polishAPIKey: String = "",
        onClose: (() -> Void)? = nil
    ) {
        _draft = State(initialValue: draft)
        let fallbackSource = rawSourceText ?? draft.posts.map(\.body).joined(separator: "\n\n")
        _rawSourceText = State(initialValue: fallbackSource)
        self.polishConfig = polishConfig
        self.polishAPIKey = polishAPIKey
        self.onClose = onClose
    }

    init(
        sourceText: String,
        title: String = "Kown 串推草稿",
        platform: SocialThreadPlatform = .x,
        polishConfig: ProviderConfig? = nil,
        polishAPIKey: String = "",
        onClose: (() -> Void)? = nil
    ) {
        let initial = SocialThreadSplitterService.split(
            text: sourceText,
            title: title,
            platform: platform,
            includeClosingCTA: true
        )
        self.init(
            draft: initial,
            rawSourceText: sourceText,
            polishConfig: polishConfig,
            polishAPIKey: polishAPIKey,
            onClose: onClose
        )
    }

    init(
        turn: Turn,
        platform: SocialThreadPlatform = .x,
        polishConfig: ProviderConfig? = nil,
        polishAPIKey: String = "",
        onClose: (() -> Void)? = nil
    ) {
        let initial = SocialThreadSplitterService.buildMultiModelDebateThread(
            from: turn,
            platform: platform
        )
        self.init(
            draft: initial,
            rawSourceText: turn.prompt,
            polishConfig: polishConfig,
            polishAPIKey: polishAPIKey,
            onClose: onClose
        )
    }

    private var hookAnalysis: SocialThreadHookAnalysis {
        SocialThreadSplitterService.evaluateHook(draft.posts.first?.body ?? "")
    }

    private var sanitizationReport: ExportSanitizationReport {
        draft.resolvedForExport().report
    }

    private var resolvedSplitMode: SocialWorkshopSplitMode {
        let frame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: bodyFrameInGlobal,
            fallbackContext: duoLayout
        )
        return SocialStudioSheetChromeSpec.resolveSplitMode(
            context: duoLayout,
            viewport: duoViewport,
            containerFrameInGlobal: frame,
            desktopInspectorWidth: 332
        )
    }

    private var isCompactHeader: Bool {
        SocialStudioSheetChromeSpec.usesCompactHeader(
            posture: duoLayout.posture,
            containerWidth: containerWidth
        )
    }

    var body: some View {
        let base = VStack(spacing: 0) {
            headerBar.kownEraseToAnyView()
            Divider()
            mainAdaptiveContent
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
            Divider()
            statusFooterBar.kownEraseToAnyView()
        }
        .kownSocialFullBleedWindowBackground()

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
            .onDisappear {
                activePolishTask?.cancel()
                activePolishTask = nil
            }
            .kownEraseToAnyView()
    }

    // MARK: - 顶部标题与平台快切栏

    private var headerBar: some View {
        let embeddedHost = chromeHost.isEmbedded
        return HStack(spacing: 10) {
            headerBrandIcon.kownEraseToAnyView()
            headerTitleBlock.kownEraseToAnyView()
            Spacer(minLength: 6)
            headerActionButtons.kownEraseToAnyView()
        }
        .padding(.horizontal, duoLayout.contentHorizontalInset)
        .padding(.vertical, embeddedHost ? 6 : 10)
        .background(.bar)
        .kownEraseToAnyView()
    }

    private var headerBrandIcon: some View {
        let embeddedHost = chromeHost.isEmbedded
        return ZStack {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(platformTint(for: draft.platform).gradient)
            Image(systemName: draft.platform.systemImage)
                .font(.system(size: embeddedHost ? 12 : 14, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: embeddedHost ? 28 : 34, height: embeddedHost ? 28 : 34)
        .kownEraseToAnyView()
    }

    private var headerTitleBlock: some View {
        let embeddedHost = chromeHost.isEmbedded
        return VStack(alignment: .leading, spacing: 2) {
            Text("\(isCompactHeader || embeddedHost ? "拆楼工坊" : "裂变拆楼工坊") · \(draft.platform.shortLabel)")
                .font(.system(embeddedHost ? .subheadline : .headline, design: .rounded).weight(.bold))
                .lineLimit(1)
                .minimumScaleFactor(0.84)
            if !embeddedHost {
                Text("\(draft.posts.count) 楼 · 上限 \(draft.platform.maxCharacterLimit) \(draft.platform.unitLabel)\(draft.hasOverLimitPosts ? " · \(draft.overLimitPostIndices.count) 楼超限" : " · 全部合规")")
                    .font(.caption)
                    .foregroundStyle(draft.hasOverLimitPosts ? Color.red : Color.secondary)
                    .lineLimit(1)
            }
        }
        .kownEraseToAnyView()
    }

    private var headerActionButtons: some View {
        let btnHeight = iPhoneDuoChromeMetrics.headerButtonSide
        let embeddedHost = chromeHost.isEmbedded
        return HStack(spacing: 8) {
            Button {
                appendNewPost()
            } label: {
                Label(isCompactHeader || embeddedHost ? "加楼" : "加一楼", systemImage: "plus")
                    .font(.caption.weight(.semibold))
                    .frame(minHeight: btnHeight)
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .fixedSize()

            if !embeddedHost {
                Button {
                    activePolishTask?.cancel()
                    SocialWorkshopCloseRouting.close(onClose: onClose, dismiss: dismiss)
                } label: {
                    Text("完成")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 4)
                        .frame(minHeight: btnHeight)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .fixedSize()
                .keyboardShortcut(.cancelAction)
                .accessibilityLabel("完成并关闭裂变拆楼工坊")
            }
        }
        .kownEraseToAnyView()
    }

    // MARK: - Duo 外屏单列 / 内屏折痕轴向双栏主体

    private var mainAdaptiveContent: some View {
        let mode = resolvedSplitMode
        if mode.isSingleColumn {
            return compactSingleColumnBody.kownEraseToAnyView()
        }
        return multiPaneBody(splitMode: mode)
    }

    private func multiPaneBody(splitMode: SocialWorkshopSplitMode) -> AnyView {
        let inset = duoLayout.contentHorizontalInset
        let isHorizontalCrease = splitMode.isHorizontalHingeSplit
        let stackLayout = isHorizontalCrease
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))

        let leftW: CGFloat? = {
            if case .verticalHingeSideBySide(let w, _, _) = splitMode { return w }
            return nil
        }()
        let upperH: CGFloat? = {
            if case .horizontalHingeTopBottom(let h, _, _) = splitMode { return h }
            return nil
        }()
        let rightW: CGFloat? = {
            switch splitMode {
            case .verticalHingeSideBySide(_, _, let w): return w
            case .desktopAsymmetric(_, let inspectorW): return inspectorW
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let lowerH: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let h) = splitMode { return h }
            return nil
        }()

        return stackLayout {
            ScrollView {
                timelineCardsStack
                    .padding(.horizontal, inset)
                    .padding(.vertical, 14)
            }
            .kownSocialScrollKeyboardDismiss()
            .frame(width: leftW, height: upperH)
            .frame(
                maxWidth: leftW == nil ? .infinity : nil,
                maxHeight: upperH == nil ? .infinity : nil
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
                inspectorColumn
                    .padding(.horizontal, inset)
                    .padding(.vertical, 14)
            }
            .kownSocialScrollKeyboardDismiss()
            .frame(width: rightW, height: lowerH)
            .frame(
                maxWidth: rightW == nil ? .infinity : nil,
                maxHeight: lowerH == nil ? .infinity : nil
            )
            .kownEraseToAnyView()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kownEraseToAnyView()
    }

    private var compactSingleColumnBody: some View {
        ScrollView {
            VStack(spacing: 14) {
                inspectorColumn.kownEraseToAnyView()
                timelineCardsStack.kownEraseToAnyView()
            }
            .padding(.horizontal, duoLayout.contentHorizontalInset)
            .padding(.vertical, 12)
        }
        .kownSocialScrollKeyboardDismiss()
        .kownSocialReclaimOuterStatusColumn()
    }

    private var timelineEditorScrollView: some View {
        ScrollView {
            timelineCardsStack
                .padding(.vertical, 14)
        }
        .kownSocialScrollKeyboardDismiss()
    }

    // MARK: - 仿真时间线楼层列表

    private var timelineCardsStack: some View {
        LazyVStack(spacing: 0) {
            if draft.posts.isEmpty {
                emptyTimelineCard.kownEraseToAnyView()
            } else {
                ForEach(Array(draft.posts.enumerated()), id: \.element.id) { idx, post in
                    timelineRow(index: idx, post: post)
                        .kownEraseToAnyView()
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var emptyTimelineCard: some View {
        VStack(spacing: 10) {
            Image(systemName: "text.badge.plus")
                .font(.system(size: 28))
                .foregroundStyle(.secondary)
            Text("还没有串推楼层")
                .font(.subheadline.weight(.semibold))
            Button("新建首楼") {
                appendNewPost()
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
        }
        .frame(maxWidth: .infinity)
        .padding(28)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private func timelineRow(index: Int, post: SocialThreadPost) -> some View {
        let total = draft.posts.count
        let meter = draft.meter(at: index)
        let isLast = (index == total - 1)

        return HStack(alignment: .top, spacing: 10) {
            timelineRail(index: index, post: post, isLast: isLast)
                .kownEraseToAnyView()

            postCardContent(index: index, total: total, post: post, meter: meter)
                .kownEraseToAnyView()
        }
        .padding(.bottom, isLast ? 4 : 10)
        .kownEraseToAnyView()
    }

    /// 左侧仿真头像 + 纵向时间线连接线。
    private func timelineRail(index: Int, post: SocialThreadPost, isLast: Bool) -> some View {
        let tint = roleTint(for: post.role)

        return VStack(spacing: 4) {
            ZStack {
                Circle()
                    .fill(tint.gradient)
                Text("\(index + 1)")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)
            .kownEraseToAnyView()

            if !isLast {
                Rectangle()
                    .fill(Color.primary.opacity(0.14))
                    .frame(width: 2)
                    .frame(maxHeight: .infinity, alignment: .center)
                    .padding(.vertical, 2)
            }
        }
        .frame(width: 36)
        .kownEraseToAnyView()
    }

    /// 右侧单楼仿真卡片：作者头栏 + 文本编辑器 + 编号预览 + 环形进度条 + 超限瘦身条。
    private func postCardContent(
        index: Int,
        total: Int,
        post: SocialThreadPost,
        meter: SocialThreadMeterResult
    ) -> some View {
        let borderColor: Color = meter.isOverLimit
            ? Color.red.opacity(0.55)
            : KownTheme.hairline

        return VStack(alignment: .leading, spacing: 8) {
            postCardHeader(index: index, total: total, post: post)
                .kownEraseToAnyView()

            postBodyEditor(index: index, post: post)
                .kownEraseToAnyView()

            if meter.isOverLimit {
                overLimitActionBanner(index: index, post: post, meter: meter)
                    .kownEraseToAnyView()
            }

            postCardFooter(index: index, total: total, post: post, meter: meter)
                .kownEraseToAnyView()
        }
        .padding(12)
        .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(borderColor, lineWidth: meter.isOverLimit ? 1.5 : 1)
        }
        .kownEraseToAnyView()
    }

    private func postCardHeader(index: Int, total: Int, post: SocialThreadPost) -> some View {
        HStack(spacing: 6) {
            Text(post.speakerLabel ?? draft.authorName)
                .font(.subheadline.weight(.bold))
                .lineLimit(1)

            Text(draft.authorHandle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)

            Text(post.role.badgeLabel)
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(roleTint(for: post.role).opacity(0.14), in: Capsule())
                .kownEraseToAnyView()

            Spacer(minLength: 4)

            postReorderButtons(index: index, total: total)
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private func postReorderButtons(index: Int, total: Int) -> some View {
        #if os(iOS)
        return Menu {
            Button {
                movePost(from: index, offset: -1)
            } label: {
                Label("上移一楼", systemImage: "chevron.up")
            }
            .disabled(index == 0)

            Button {
                movePost(from: index, offset: 1)
            } label: {
                Label("下移一楼", systemImage: "chevron.down")
            }
            .disabled(index >= total - 1)

            Button {
                insertPost(after: index)
            } label: {
                Label("在此楼后插入新楼", systemImage: "plus.circle")
            }

            Divider()

            Button(role: .destructive) {
                deletePost(at: index)
            } label: {
                Label("删除此楼", systemImage: "trash")
            }
            .disabled(total <= 1)
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.callout.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: iPhoneDuoChromeMetrics.minimumTouchTarget, height: iPhoneDuoChromeMetrics.minimumTouchTarget)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("第 \(index + 1) 楼排序与管理操作")
        .kownEraseToAnyView()
        #else
        return HStack(spacing: 4) {
            Button {
                movePost(from: index, offset: -1)
            } label: {
                Image(systemName: "chevron.up")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .disabled(index == 0)
            .help("上移一楼")

            Button {
                movePost(from: index, offset: 1)
            } label: {
                Image(systemName: "chevron.down")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .disabled(index >= total - 1)
            .help("下移一楼")

            Button {
                insertPost(after: index)
            } label: {
                Image(systemName: "plus.circle")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .help("在此楼后插入新楼")

            Button(role: .destructive) {
                deletePost(at: index)
            } label: {
                Image(systemName: "trash")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.borderless)
            .disabled(total <= 1)
            .help("删除此楼")
        }
        .kownEraseToAnyView()
        #endif
    }

    private func postBodyEditor(index: Int, post: SocialThreadPost) -> some View {
        let binding = Binding<String>(
            get: {
                guard draft.posts.indices.contains(index) else { return "" }
                return draft.posts[index].body
            },
            set: { next in
                guard draft.posts.indices.contains(index) else { return }
                draft.posts[index].body = next
                draft.updatedAt = Date()
            }
        )

        return TextEditor(text: binding)
            .font(.system(.body))
            .scrollContentBackground(.hidden)
            .frame(minHeight: 74, maxHeight: 170)
            .padding(6)
            .kownEraseToAnyView()
            .background(KownTheme.quietFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .kownSocialTextEditorKeyboardAccessory()
    }

    /// 超字数楼层内联警示与「一键拆成两楼 / 一键瘦身 / AI 润色瘦身」交互条。
    private func overLimitActionBanner(
        index: Int,
        post: SocialThreadPost,
        meter: SocialThreadMeterResult
    ) -> some View {
        let isPolishing = polishingPostID == post.id
        let warningLabel = HStack(spacing: 6) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.caption)
                .foregroundStyle(.red)
            Text("超出 \(meter.overflowAmount) \(draft.platform.unitLabel)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.red)
                .lineLimit(1)
        }
        .kownEraseToAnyView()

        let actionCluster = HStack(spacing: 6) {
            Button {
                splitSinglePost(at: index)
            } label: {
                Label("一键拆楼", systemImage: "scissors")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            Button {
                condenseSinglePost(at: index)
            } label: {
                Label("一键瘦身", systemImage: "wand.and.stars")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .tint(.orange)
            .controlSize(.mini)

            if polishConfig != nil {
                Button {
                    triggerAIPolish(at: index, mode: .condense)
                } label: {
                    if isPolishing {
                        ProgressView().controlSize(.mini)
                    } else {
                        Label("AI 瘦身", systemImage: "sparkles")
                            .font(.caption2.weight(.semibold))
                    }
                }
                .buttonStyle(.bordered)
                .controlSize(.mini)
                .disabled(isPolishing)
            }
        }
        .kownEraseToAnyView()

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                warningLabel
                Spacer(minLength: 4)
                actionCluster
            }
            VStack(alignment: .leading, spacing: 6) {
                warningLabel
                actionCluster
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(Color.red.opacity(0.09), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .kownEraseToAnyView()
    }

    private func postCardFooter(
        index: Int,
        total: Int,
        post: SocialThreadPost,
        meter: SocialThreadMeterResult
    ) -> some View {
        let suffixBadge = draft.numberingStyle.badgeText(index: index + 1, total: total)

        return HStack(spacing: 8) {
            if !suffixBadge.isEmpty {
                Text("后缀 \(suffixBadge)")
                    .font(.system(.caption2, design: .monospaced).weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(KownTheme.quietFill, in: Capsule())
                    .kownEraseToAnyView()
            }

            if meter.urlCount > 0 && draft.platform.usesXWeightedCounting {
                Text("\(meter.urlCount) URL×23")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            Button {
                copySinglePost(at: index)
            } label: {
                Label("复制本楼", systemImage: "doc.on.doc")
                    .font(.caption2.weight(.medium))
                    .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)

            if draft.platform == .x {
                Button {
                    launchXIntent(forPostAt: index)
                } label: {
                    Label("发 X", systemImage: "arrow.up.right.square")
                        .font(.caption2.weight(.medium))
                        .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.borderless)
            }

            SocialThreadMeterRingView(meter: meter, platform: draft.platform)
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    // MARK: - 右侧 / 顶部控制面板（平台规格 + 编号 + Hook 评分 + SafeShare）

    private var inspectorColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            platformAndNumberingCard.kownEraseToAnyView()
            hookScoreCard.kownEraseToAnyView()
            safeShareCard.kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private var platformAndNumberingCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("平台与楼层规格")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            Picker("目标平台", selection: $draft.platform) {
                ForEach(SocialThreadPlatform.allCases) { p in
                    Text(p.shortLabel).tag(p)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .kownEraseToAnyView()

            HStack(spacing: 8) {
                Text("编号后缀")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("编号后缀", selection: $draft.numberingStyle) {
                    ForEach(SocialThreadNumberingStyle.allCases) { style in
                        Text(style.displayName).tag(style)
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }

            HStack(spacing: 8) {
                Button {
                    resplitFromSource()
                } label: {
                    Label("按当前平台重拆", systemImage: "arrow.triangle.branch")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    appendClosingCTA()
                } label: {
                    Label("补尾楼 CTA", systemImage: "text.append")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .kownEraseToAnyView()
        }
        .padding(12)
        .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(KownTheme.hairline, lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    private var hookScoreCard: some View {
        let analysis = hookAnalysis

        return VStack(alignment: .leading, spacing: 10) {
            hookScoreHeader(analysis: analysis).kownEraseToAnyView()
            hookDimensionBars(analysis: analysis).kownEraseToAnyView()

            if let firstTip = analysis.suggestions.first {
                Text("💡 \(firstTip)")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showHookDrawer.toggle()
                }
            } label: {
                HStack {
                    Label("3 套备选黄金 Hook", systemImage: "sparkles")
                        .font(.caption.weight(.semibold))
                    Spacer()
                    Image(systemName: showHookDrawer ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                }
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .kownEraseToAnyView()

            if showHookDrawer {
                hookCandidatesList.kownEraseToAnyView()
            }
        }
        .padding(12)
        .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(KownTheme.hairline, lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    private func hookScoreHeader(analysis: SocialThreadHookAnalysis) -> some View {
        let scoreColor = hookScoreTint(for: analysis.score)

        return HStack(spacing: 8) {
            Text("首推 Hook 吸引力")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            Spacer()

            Text("\(analysis.score)/100 · \(analysis.grade.label)")
                .font(.system(.caption, design: .rounded).weight(.bold))
                .foregroundStyle(scoreColor)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(scoreColor.opacity(0.14), in: Capsule())
                .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }

    private func hookDimensionBars(analysis: SocialThreadHookAnalysis) -> some View {
        HStack(spacing: 6) {
            hookMiniPill(title: "悬念", value: analysis.suspenseScore, max: 35)
            hookMiniPill(title: "数字", value: analysis.numericContrastScore, max: 30)
            hookMiniPill(title: "反常识", value: analysis.counterIntuitiveScore, max: 25)
            hookMiniPill(title: "节奏", value: analysis.punchinessScore, max: 10)
        }
        .kownEraseToAnyView()
    }

    private func hookMiniPill(title: String, value: Int, max: Int) -> some View {
        VStack(spacing: 3) {
            Text(title)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.secondary)
            Text("\(value)/\(max)")
                .font(.system(size: 11, weight: .bold, design: .monospaced))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 5)
        .background(KownTheme.quietFill, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .kownEraseToAnyView()
    }

    private var hookCandidatesList: some View {
        let candidates = draft.hookCandidates.isEmpty
            ? SocialThreadSplitterService.generateHookCandidates(
                from: rawSourceText,
                topic: draft.title,
                platform: draft.platform,
                numberingStyle: draft.numberingStyle,
                estimatedThreadCount: max(3, draft.posts.count)
            )
            : draft.hookCandidates

        return VStack(spacing: 8) {
            ForEach(candidates) { candidate in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Label(candidate.style.title, systemImage: candidate.style.symbol)
                            .font(.caption2.weight(.bold))
                        Spacer()
                        Text("\(candidate.analysis.score) 分")
                            .font(.system(.caption2, design: .monospaced).weight(.semibold))
                            .foregroundStyle(hookScoreTint(for: candidate.analysis.score))
                        Button("采用") {
                            applyHookCandidate(candidate)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.mini)
                    }
                    Text(candidate.text)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(8)
                .background(KownTheme.quietFill, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }

    private var safeShareCard: some View {
        let report = sanitizationReport

        return VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $draft.sanitizePII) {
                Label("SafeShare 隐私与密钥脱敏", systemImage: "checkmark.shield.fill")
                    .font(.caption.weight(.bold))
            }
            .toggleStyle(.switch)

            Text(report.summaryText)
                .font(.caption2)
                .foregroundStyle(report.hasSensitiveContent ? Color.orange : Color.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(12)
        .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(KownTheme.hairline, lineWidth: 1)
        }
        .kownEraseToAnyView()
    }

    // MARK: - 底部状态与导出动作条

    private var statusFooterBar: some View {
        VStack(alignment: .leading, spacing: 8) {
            statusFeedbackLine.kownEraseToAnyView()
            exportActionButtonsRow.kownEraseToAnyView()
        }
        .padding(.horizontal, duoLayout.contentHorizontalInset)
        .padding(.vertical, 10)
        .background(.bar)
        .kownEraseToAnyView()
    }

    private var statusFeedbackLine: some View {
        HStack(spacing: 8) {
            if let message = feedbackMessage {
                Label(message, systemImage: feedbackIsError ? "xmark.circle.fill" : "checkmark.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(feedbackIsError ? Color.red : Color.green)
                    .lineLimit(1)
            } else {
                Text("总计 \(draft.posts.count) 楼 · \(draft.totalWeightedLength) \(draft.platform.unitLabel)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 4)
        }
        .kownEraseToAnyView()
    }

    private var exportActionButtonsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Button {
                    copyEntireThread()
                } label: {
                    Label("复制整串", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    copyThreadLongImage()
                } label: {
                    Label("复制 3× 长图", systemImage: "photo.on.rectangle.angled")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isRenderingImage || draft.posts.isEmpty)

                Button {
                    exportThreadLongImageFile()
                } label: {
                    #if os(macOS)
                    Label("保存长图…", systemImage: "square.and.arrow.down")
                        .font(.caption.weight(.semibold))
                    #else
                    Label("分享长图…", systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                    #endif
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(isRenderingImage || draft.posts.isEmpty)
                .kownDuoShareAnchor(shareAnchor)

                Button {
                    enqueueThreadToPublishHub()
                } label: {
                    Label("入排期库", systemImage: "calendar.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(draft.posts.isEmpty)
                .accessibilityLabel("将当前串推草稿送入社媒排期总控台并自动预检")

                Button {
                    launchXIntent(forPostAt: 0)
                } label: {
                    Label("首推一键发 X", systemImage: "paperplane.fill")
                        .font(.caption.weight(.bold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .disabled(draft.posts.isEmpty)
            }
        }
        .kownEraseToAnyView()
    }

    // MARK: - 交互逻辑

    private func appendNewPost() {
        let role: SocialThreadPost.Role = draft.posts.isEmpty ? .hook : .body
        draft.posts.append(SocialThreadPost(role: role, body: ""))
        draft.updatedAt = Date()
        showFeedback("已新增第 \(draft.posts.count) 楼", isError: false)
    }

    private func insertPost(after index: Int) {
        let insertionIndex = min(draft.posts.count, index + 1)
        draft.posts.insert(SocialThreadPost(role: .body, body: ""), at: insertionIndex)
        draft.updatedAt = Date()
        showFeedback("已在第 \(index + 1) 楼后插入新楼层", isError: false)
    }

    private func deletePost(at index: Int) {
        guard draft.posts.count > 1, draft.posts.indices.contains(index) else { return }
        draft.posts.remove(at: index)
        if !draft.posts.isEmpty && draft.posts[0].role != .hook {
            draft.posts[0].role = .hook
        }
        draft.updatedAt = Date()
        showFeedback("已删除第 \(index + 1) 楼", isError: false)
    }

    private func movePost(from index: Int, offset: Int) {
        let target = index + offset
        guard draft.posts.indices.contains(index),
              draft.posts.indices.contains(target) else { return }
        draft.posts.swapAt(index, target)
        draft.updatedAt = Date()
    }

    private func splitSinglePost(at index: Int) {
        guard draft.posts.indices.contains(index) else { return }
        let pieces = SocialThreadSplitterService.splitOverLimitPost(
            draft.posts[index],
            platform: draft.platform,
            numberingStyle: draft.numberingStyle,
            index: index + 1,
            total: draft.posts.count
        )
        draft.posts.replaceSubrange(index...index, with: pieces)
        draft.updatedAt = Date()
        showFeedback("已将超限楼层无损拆分为 \(pieces.count) 楼", isError: false)
    }

    private func condenseSinglePost(at index: Int) {
        guard draft.posts.indices.contains(index) else { return }
        let slimmed = SocialThreadSplitterService.condensePostLocally(
            draft.posts[index],
            platform: draft.platform,
            numberingStyle: draft.numberingStyle,
            index: index + 1,
            total: draft.posts.count
        )
        draft.posts[index] = slimmed
        draft.updatedAt = Date()
        showFeedback("已完成第 \(index + 1) 楼一键瘦身", isError: false)
    }

    private func triggerAIPolish(at index: Int, mode: SocialThreadSplitterService.SocialThreadPolishMode) {
        guard let config = polishConfig,
              draft.posts.indices.contains(index) else { return }
        let targetPost = draft.posts[index]
        let postID = targetPost.id
        let platform = draft.platform
        let numbering = draft.numberingStyle
        let total = draft.posts.count

        activePolishTask?.cancel()
        polishingPostID = postID
        activePolishTask = Task {
            do {
                let stream = SocialThreadSplitterService.streamPolishPost(
                    targetPost,
                    platform: platform,
                    numberingStyle: numbering,
                    index: index + 1,
                    total: total,
                    mode: mode,
                    config: config,
                    apiKey: polishAPIKey
                )
                for try await partial in stream {
                    if Task.isCancelled { break }
                    if let currentIdx = draft.posts.firstIndex(where: { $0.id == postID }) {
                        draft.posts[currentIdx].body = partial
                    }
                }
                if let currentIdx = draft.posts.firstIndex(where: { $0.id == postID }),
                   draft.meter(at: currentIdx).isOverLimit {
                    draft.posts[currentIdx] = SocialThreadSplitterService.condensePostLocally(
                        draft.posts[currentIdx],
                        platform: platform,
                        numberingStyle: numbering,
                        index: currentIdx + 1,
                        total: draft.posts.count
                    )
                }
                polishingPostID = nil
                showFeedback("AI 流式润色完成", isError: false)
            } catch {
                polishingPostID = nil
                showFeedback("AI 润色失败：\(error.localizedDescription)", isError: true)
            }
        }
    }

    private func applyHookCandidate(_ candidate: SocialThreadHookCandidate) {
        if draft.posts.isEmpty {
            draft.posts = [SocialThreadPost(role: .hook, body: candidate.text)]
        } else {
            draft.posts[0].body = candidate.text
            draft.posts[0].role = .hook
        }
        draft.hookAnalysis = candidate.analysis
        draft.updatedAt = Date()
        showFeedback("已应用「\(candidate.style.title)」首推钩子（\(candidate.analysis.score) 分）", isError: false)
    }

    private func resplitFromSource() {
        let source = rawSourceText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? draft.posts.map(\.body).joined(separator: "\n\n")
            : rawSourceText
        let rebuilt = SocialThreadSplitterService.split(
            text: source,
            title: draft.title,
            platform: draft.platform,
            numberingStyle: draft.numberingStyle,
            includeClosingCTA: true,
            authorName: draft.authorName,
            authorHandle: draft.authorHandle
        )
        var next = rebuilt
        next.sanitizePII = draft.sanitizePII
        draft = next
        showFeedback("已按 \(draft.platform.shortLabel) 规则重新拆分为 \(draft.posts.count) 楼", isError: false)
    }

    private func appendClosingCTA() {
        let nextIndex = draft.posts.count + 1
        let closing = SocialThreadSplitterService.buildClosingCTA(
            from: rawSourceText,
            topic: draft.title,
            platform: draft.platform,
            numberingStyle: draft.numberingStyle,
            index: nextIndex,
            total: nextIndex
        )
        draft.posts.append(closing)
        draft.updatedAt = Date()
        showFeedback("已追加尾楼 TL;DR 互动引导", isError: false)
    }

    private func copySinglePost(at index: Int) {
        let resolved = draft.resolvedForExport()
        let text = resolved.draft.renderedPost(at: index)
        guard !text.isEmpty else {
            showFeedback("本楼正文为空", isError: true)
            return
        }
        Platform.copyText(text)
        showFeedback("已复制第 \(index + 1) 楼（\(resolved.report.hasSensitiveContent ? "已 SafeShare 脱敏" : "可直接发布")）", isError: false)
    }

    private func copyEntireThread() {
        let exported = draft.exportPlainText()
        guard !exported.text.isEmpty else {
            showFeedback("暂无可复制内容", isError: true)
            return
        }
        Platform.copyText(exported.text)
        showFeedback("已复制整串 \(draft.posts.count) 楼带分隔符文本", isError: false)
    }

    private func enqueueThreadToPublishHub() {
        let exported = draft.exportPlainText()
        guard !exported.text.isEmpty else {
            showFeedback("暂无可入库的串推内容", isError: true)
            return
        }
        let firstHook = draft.posts.first?.body ?? draft.title
        let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
            title: draft.title.isEmpty ? "X 串推草稿" : draft.title,
            platform: .xThread,
            hookLine: firstHook,
            body: exported.text,
            tags: ["X串推", draft.platform.shortLabel],
            notes: "来源：X/Twitter 串推与微博长文工坊（共 \(draft.posts.count) 楼）",
            sourceTitle: draft.title,
            sourceExcerpt: firstHook,
            sanitize: draft.sanitizePII
        )
        showFeedback(receipt.feedbackMessage, isError: false)
    }

    private func launchXIntent(forPostAt index: Int) {
        guard let url = draft.xIntentTweetURL(forPostAt: index) else {
            showFeedback("第 \(index + 1) 楼正文为空，无法唤起发推", isError: true)
            return
        }
        Platform.open(url)
        showFeedback("已通过 X Intent 唤起第 \(index + 1) 楼发推页面", isError: false)
    }

    private func copyThreadLongImage() {
        isRenderingImage = true
        let ok = SocialThreadImageRenderer.copyToClipboard(draft: draft)
        isRenderingImage = false
        if ok {
            showFeedback("已复制整串 3× 高清长图 PNG 到剪贴板", isError: false)
        } else {
            showFeedback("长图渲染失败，请重试", isError: true)
        }
    }

    private func exportThreadLongImageFile() {
        #if os(macOS)
        isRenderingImage = true
        guard let output = SocialThreadImageRenderer.renderPNG(draft: draft) else {
            isRenderingImage = false
            showFeedback("长图渲染失败，无法保存", isError: true)
            return
        }
        isRenderingImage = false

        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = SocialThreadImageRenderer.suggestedFileName(for: draft)
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try output.pngData.write(to: url, options: .atomic)
                showFeedback("已保存 3× 串推长图（\(output.pixelWidth)×\(output.pixelHeight)px）", isError: false)
            } catch {
                showFeedback("保存长图失败：\(error.localizedDescription)", isError: true)
            }
        }
        #else
        isRenderingImage = true
        defer { isRenderingImage = false }
        guard let fileURL = SocialThreadImageRenderer.writeTemporaryPNG(draft: draft) else {
            showFeedback("长图渲染失败，无法调用系统分享", isError: true)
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
        #endif
    }

    private func showFeedback(_ message: String, isError: Bool) {
        withAnimation(.easeInOut(duration: 0.18)) {
            feedbackMessage = message
            feedbackIsError = isError
        }
    }

    // MARK: - 主题语义色辅助

    private func platformTint(for platform: SocialThreadPlatform) -> Color {
        switch platform {
        case .x: return Color(red: 0.11, green: 0.58, blue: 0.94)
        case .threads: return Color(red: 0.22, green: 0.22, blue: 0.26)
        case .weibo: return Color(red: 0.90, green: 0.24, blue: 0.18)
        case .jike: return Color(red: 0.95, green: 0.76, blue: 0.08)
        }
    }

    private func roleTint(for role: SocialThreadPost.Role) -> Color {
        switch role {
        case .hook: return Color(red: 0.12, green: 0.52, blue: 0.96)
        case .body: return Color(red: 0.34, green: 0.44, blue: 0.62)
        case .aiStance: return Color(red: 0.10, green: 0.66, blue: 0.56)
        case .closingCTA: return Color(red: 0.88, green: 0.52, blue: 0.16)
        }
    }

    private func hookScoreTint(for score: Int) -> Color {
        switch score {
        case 85...: return .green
        case 70..<85: return .blue
        case 50..<70: return .orange
        default: return .red
        }
    }
}

// MARK: - 单楼实时字符环形进度条组件

/// 单楼实时字符权重环形进度条（安全绿 → 预警琥珀 → 超限红）。
struct SocialThreadMeterRingView: View {
    let meter: SocialThreadMeterResult
    let platform: SocialThreadPlatform

    private var ringColor: Color {
        if meter.isOverLimit { return .red }
        if meter.usageRatio >= 0.85 { return .orange }
        return .accentColor
    }

    private var clampedProgress: CGFloat {
        CGFloat(min(1.0, max(0.0, meter.usageRatio)))
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(meter.isOverLimit ? "-\(meter.overflowAmount)" : "\(meter.remaining)")
                .font(.system(.caption2, design: .monospaced).weight(.semibold))
                .foregroundStyle(meter.isOverLimit ? Color.red : Color.secondary)

            ZStack {
                Circle()
                    .stroke(Color.primary.opacity(0.12), lineWidth: 2.5)
                Circle()
                    .trim(from: 0, to: clampedProgress)
                    .stroke(ringColor, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 18, height: 18)
        }
        .accessibilityLabel(meter.statusSummary(platform: platform))
        .kownEraseToAnyView()
    }
}

// MARK: - 整串 Thread 3× 高清长图画布与渲染器

/// 整串 Thread 导出用高清时间线长图画布（强制浅色高对比编辑纸张配色，避免深色模式渲染发白）。
struct SocialThreadLongImageCanvasView: View {
    let draft: SocialThreadDraft
    let sanitizationReport: ExportSanitizationReport

    private let canvasTop = Color(red: 0.948, green: 0.960, blue: 0.982)
    private let canvasBottom = Color(red: 0.976, green: 0.978, blue: 0.990)
    private let inkPrimary = Color(red: 0.09, green: 0.11, blue: 0.15)
    private let inkSecondary = Color(red: 0.40, green: 0.44, blue: 0.51)

    private var accent: Color {
        switch draft.platform {
        case .x: return Color(red: 0.11, green: 0.56, blue: 0.92)
        case .threads: return Color(red: 0.16, green: 0.18, blue: 0.24)
        case .weibo: return Color(red: 0.88, green: 0.24, blue: 0.18)
        case .jike: return Color(red: 0.86, green: 0.64, blue: 0.05)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            topAccentStrip.kownEraseToAnyView()
            cardInterior.kownEraseToAnyView()
        }
        .frame(width: SocialThreadImageRenderer.canvasWidth, alignment: .leading)
        .background(Color.white, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .padding(22)
        .background(LinearGradient(colors: [canvasTop, canvasBottom], startPoint: .topLeading, endPoint: .bottomTrailing))
        .environment(\.colorScheme, .light)
        .kownEraseToAnyView()
    }

    private var topAccentStrip: some View {
        LinearGradient(
            colors: [accent, accent.opacity(0.45)],
            startPoint: .leading,
            endPoint: .trailing
        )
        .frame(height: 5)
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22))
        .kownEraseToAnyView()
    }

    private var cardInterior: some View {
        VStack(alignment: .leading, spacing: 14) {
            canvasHeader.kownEraseToAnyView()
            Divider()
            canvasTimelinePosts.kownEraseToAnyView()
            Divider()
            canvasFooter.kownEraseToAnyView()
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 18)
        .kownEraseToAnyView()
    }

    private var canvasHeader: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle().fill(accent.gradient)
                Image(systemName: draft.platform.systemImage)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(draft.title.isEmpty ? "Kown 串推精选" : draft.title)
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(inkPrimary)
                    .lineLimit(2)
                Text("\(draft.authorName) \(draft.authorHandle) · \(draft.platform.shortLabel) · 共 \(draft.posts.count) 楼")
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(inkSecondary)
            }

            Spacer(minLength: 4)
        }
        .kownEraseToAnyView()
    }

    private var canvasTimelinePosts: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(draft.posts.enumerated()), id: \.element.id) { idx, post in
                canvasPostRow(index: idx, post: post, isLast: idx == draft.posts.count - 1)
                    .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }

    private func canvasPostRow(index: Int, post: SocialThreadPost, isLast: Bool) -> some View {
        let rendered = draft.renderedPost(at: index)

        return HStack(alignment: .top, spacing: 10) {
            VStack(spacing: 4) {
                ZStack {
                    Circle().fill(accent.opacity(index == 0 ? 1.0 : 0.80))
                    Text("\(index + 1)")
                        .font(.system(size: 11, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                }
                .frame(width: 24, height: 24)

                if !isLast {
                    Rectangle()
                        .fill(accent.opacity(0.24))
                        .frame(width: 2)
                        .frame(maxHeight: .infinity)
                }
            }
            .frame(width: 26)

            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(post.speakerLabel ?? draft.authorName)
                        .font(.system(size: 12.5, weight: .bold))
                        .foregroundStyle(inkPrimary)
                    Text(post.role.badgeLabel)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(accent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(accent.opacity(0.10), in: Capsule())
                        .kownEraseToAnyView()
                }

                Text(rendered)
                    .font(.system(size: 13.5, weight: .regular))
                    .foregroundStyle(inkPrimary)
                    .lineSpacing(4)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.bottom, isLast ? 2 : 14)
        }
        .kownEraseToAnyView()
    }

    private var canvasFooter: some View {
        HStack(spacing: 8) {
            Text("Kown · 裂变拆楼工坊")
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(inkPrimary)

            Spacer(minLength: 4)

            Text(sanitizationReport.hasSensitiveContent ? "SafeShare 已脱敏" : "3× 高清串推长图")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(inkSecondary)
        }
        .kownEraseToAnyView()
    }
}

/// 整串 Thread 3× 高清 PNG 长图渲染与跨平台导出器。
enum SocialThreadImageRenderer {
    static let defaultExportScale: CGFloat = 3.0
    static let canvasWidth: CGFloat = 460

    struct RenderOutput: Sendable {
        let pngData: Data
        let pixelWidth: Int
        let pixelHeight: Int
        let pointSize: CGSize
        let appliedScale: CGFloat
        let sanitizationReport: ExportSanitizationReport
    }

    /// 将整串 `SocialThreadDraft` 渲染为 3× 高清 PNG（自动应用 SafeShare 脱敏保护与 16,000px 位图安全上限）。
    @MainActor
    static func renderPNG(
        draft: SocialThreadDraft,
        exportScale: CGFloat = defaultExportScale,
        sanitizationOptions: ExportSanitizationOptions? = nil
    ) -> RenderOutput? {
        guard !draft.posts.isEmpty else { return nil }
        let resolved = draft.resolvedForExport(options: sanitizationOptions)
        let canvas = SocialThreadLongImageCanvasView(
            draft: resolved.draft,
            sanitizationReport: resolved.report
        )

        let renderer = ImageRenderer(content: canvas)
        var contentSize: CGSize = .zero
        renderer.render { size, _ in contentSize = size }
        guard contentSize.width > 1, contentSize.height > 1 else { return nil }

        let targetScale = AnswerCardExportLayout.renderScale(
            for: contentSize,
            preferredScale: exportScale
        )
        renderer.scale = targetScale

        guard let cgImage = renderer.cgImage,
              let pngData = encodePNG(cgImage) else {
            return nil
        }
        return RenderOutput(
            pngData: pngData,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            pointSize: contentSize,
            appliedScale: targetScale,
            sanitizationReport: resolved.report
        )
    }

    /// 一键渲染 3× 长图并写入系统剪贴板。
    @discardableResult
    @MainActor
    static func copyToClipboard(
        draft: SocialThreadDraft,
        exportScale: CGFloat = defaultExportScale
    ) -> Bool {
        guard let output = renderPNG(draft: draft, exportScale: exportScale) else { return false }
        #if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(output.pngData, forType: .png)
        if let nsImage = NSImage(data: output.pngData), let tiff = nsImage.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        if pb.writeObjects([item]) {
            return true
        }
        if let nsImage = NSImage(data: output.pngData) {
            return pb.writeObjects([nsImage])
        }
        return false
        #else
        guard let uiImage = UIImage(data: output.pngData) else { return false }
        UIPasteboard.general.image = uiImage
        return true
        #endif
    }

    /// 将 3× 高清长图写入临时目录并返回文件 URL（供 iOS 系统分享使用）。
    @MainActor
    static func writeTemporaryPNG(
        draft: SocialThreadDraft,
        exportScale: CGFloat = defaultExportScale
    ) -> URL? {
        guard let output = renderPNG(draft: draft, exportScale: exportScale) else { return nil }
        let fileName = suggestedFileName(for: draft)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        do {
            try output.pngData.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }

    /// 生成安全导出文件名（`.png`）。
    static func suggestedFileName(for draft: SocialThreadDraft) -> String {
        let cleaned = draft.title
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: ":", with: "-")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "Kown-串推长图" : String(cleaned.prefix(24))
        return "\(base)-\(draft.platform.rawValue)-thread.png"
    }

    private static func encodePNG(_ cgImage: CGImage) -> Data? {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            return nil
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return mutableData as Data
    }
}
