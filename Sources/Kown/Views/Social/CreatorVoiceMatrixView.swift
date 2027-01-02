import SwiftUI
import Observation

// MARK: - 视图状态模型（与 SwiftUI 树解耦，保持视图层极浅泛型栈深）

/// 创作者语感训练营与一稿六改矩阵的交互状态控制器。
@Observable
@MainActor
final class CreatorVoiceMatrixViewModel {
    enum DuoPaneTab: String, CaseIterable, Identifiable {
        case voiceLab
        case matrix

        var id: String { rawValue }

        var title: String {
            switch self {
            case .voiceLab: return "语感训练营"
            case .matrix:   return "六平台矩阵"
            }
        }

        var symbol: String {
            switch self {
            case .voiceLab: return "waveform.badge.magnifyingglass"
            case .matrix:   return "square.grid.3x2"
            }
        }
    }

    let store: CreatorVoiceProfileStore
    let rewriter: SocialCrossPlatformRewriter

    var sourceText: String
    var sourceDiagnosis: DeAIDiagnosisReport
    var deAIIntensity: DeAIHumanizerOptions.Intensity = .balanced
    var safeShareEnabled: Bool = ExportSanitizer.isDefaultEnabled {
        didSet {
            ExportSanitizer.isDefaultEnabled = safeShareEnabled
        }
    }

    var drafts: [SocialPlatformChannel: PlatformRewriteDraft] = [:]
    var streamingPreviews: [SocialPlatformChannel: String] = [:]
    var busyPlatforms: Set<SocialPlatformChannel> = []
    var platformTweaks: [SocialPlatformChannel: String] = [:]
    var focusedPlatform: SocialPlatformChannel? = nil
    var activeOuterTab: DuoPaneTab = .voiceLab

    var statusBanner: String? = nil
    var isBatchRunning: Bool = false

    /// 自定义语感训练草稿（支持粘贴 1～5 段代表作）
    var showCustomTrainer: Bool = false
    var draftProfileName: String = ""
    var draftProfileIcon: String = "🎙️"
    var draftProfileTagline: String = ""
    var draftSamples: [String] = ["", "", ""]
    var draftAvoidPhrasesText: String = ""

    /// `.kownvoice` 语感包导入弹窗状态
    var showImportVoiceSheet: Bool = false
    var importVoiceJSONText: String = ""
    var importVoiceError: String? = nil

    @ObservationIgnored private var runningTask: Task<Void, Never>?

    init(
        store: CreatorVoiceProfileStore = CreatorVoiceProfileStore(),
        rewriter: SocialCrossPlatformRewriter = SocialCrossPlatformRewriter(fallbackChunkDelayNanoseconds: 14_000_000),
        initialSourceText: String = ""
    ) {
        self.store = store
        self.rewriter = rewriter
        self.sourceText = initialSourceText
        self.sourceDiagnosis = DeAIHumanizer.diagnose(
            initialSourceText,
            extraTabooPhrases: store.selectedProfile.avoidPhrases
        )
    }

    var selectedProfile: CreatorVoiceProfile {
        store.selectedProfile
    }

    /// 实时刷新源文本的「去 AI 味」诊断评分。
    func refreshSourceDiagnosis() {
        sourceDiagnosis = DeAIHumanizer.diagnose(
            sourceText,
            extraTabooPhrases: selectedProfile.avoidPhrases
        )
    }

    /// 从当前活跃对话一键载入最新回答作为源文本。
    @discardableResult
    func loadFromConversation(_ conversation: Conversation?) -> Bool {
        guard let extracted = SocialCrossPlatformRewriter.extractLatestSourceText(from: conversation) else {
            statusBanner = "当前对话还没有可载入的回答内容"
            return false
        }
        sourceText = extracted
        refreshSourceDiagnosis()
        statusBanner = "已从当前对话载入 \(extracted.count) 字源文本（自然度 \(sourceDiagnosis.naturalnessScore)/100）"
        return true
    }

    /// 一键净化当前源文本。
    func humanizeSourceInPlace() {
        let options = DeAIHumanizerOptions(
            intensity: deAIIntensity,
            preserveMarkdownFormatting: true,
            applyVoiceProfileHints: true
        )
        let result = DeAIHumanizer.humanize(sourceText, profile: selectedProfile, options: options)
        sourceText = result.humanizedText
        sourceDiagnosis = result.afterReport
        let deltaPrefix = result.scoreDelta >= 0 ? "+\(result.scoreDelta)" : "\(result.scoreDelta)"
        statusBanner = "源文本净化完成：自然度 \(result.beforeReport.naturalnessScore) → \(result.afterReport.naturalnessScore)（\(deltaPrefix) 分）"
    }

    /// 并发触发一稿六改矩阵生成。
    func generateAllSixPlatforms(providers: [ProviderConfig] = []) {
        let cleanSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSource.isEmpty else {
            statusBanner = "请先粘贴源文本，或点击「载入当前对话」"
            return
        }

        runningTask?.cancel()
        isBatchRunning = true
        busyPlatforms = Set(SocialPlatformChannel.allCases)
        streamingPreviews = [:]
        activeOuterTab = .matrix

        let profile = selectedProfile
        let options = DeAIHumanizerOptions(intensity: deAIIntensity)
        let tweaks = platformTweaks
        let executor = ProviderLLMRewriteExecutor.makeAvailable(from: providers)
        let engine = rewriter

        runningTask = Task { [weak self] in
            let results = await engine.rewriteAllPlatforms(
                sourceText: cleanSource,
                profile: profile,
                platforms: SocialPlatformChannel.allCases,
                deAIOptions: options,
                customTweaks: tweaks,
                executor: executor
            ) { update in
                await MainActor.run {
                    guard let self else { return }
                    self.streamingPreviews[update.platform] = update.accumulatedText
                    if update.isCompleted {
                        self.busyPlatforms.remove(update.platform)
                        if let draft = update.draft {
                            self.drafts[update.platform] = draft
                        }
                    }
                }
            }
            await MainActor.run {
                guard let self else { return }
                for (platform, draft) in results {
                    self.drafts[platform] = draft
                    self.busyPlatforms.remove(platform)
                }
                self.isBatchRunning = false
                let avgScore = results.values.isEmpty
                    ? 0
                    : results.values.map(\.naturalnessReport.naturalnessScore).reduce(0, +) / results.count
                let modeTag = executor != nil ? "模型并发流式" : "离线结构化引擎"
                self.statusBanner = "已完成 6 平台改写（\(modeTag)）· 矩阵平均自然度 \(avgScore)/100"
            }
        }
    }

    /// 针对单个平台应用微调指令并重生成。
    func regenerateSinglePlatform(_ platform: SocialPlatformChannel, providers: [ProviderConfig] = []) {
        let cleanSource = sourceText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanSource.isEmpty else {
            statusBanner = "请先输入源文本后再微调重生成"
            return
        }

        busyPlatforms.insert(platform)
        streamingPreviews[platform] = ""
        let profile = selectedProfile
        let options = DeAIHumanizerOptions(intensity: deAIIntensity)
        let tweak = platformTweaks[platform]
        let executor = ProviderLLMRewriteExecutor.makeAvailable(from: providers)
        let engine = rewriter

        Task { [weak self] in
            let draft = await engine.rewriteSinglePlatform(
                sourceText: cleanSource,
                platform: platform,
                profile: profile,
                deAIOptions: options,
                customTweak: tweak,
                executor: executor
            ) { update in
                await MainActor.run {
                    guard let self else { return }
                    self.streamingPreviews[update.platform] = update.accumulatedText
                }
            }
            await MainActor.run {
                guard let self else { return }
                self.drafts[platform] = draft
                self.busyPlatforms.remove(platform)
                self.statusBanner = "\(platform.displayName)已微调重生成 · 真人自然度 \(draft.naturalnessReport.naturalnessScore)/100"
            }
        }
    }

    /// SafeShare 脱敏复制单平台成稿到系统剪贴板。
    @discardableResult
    func copyDraftWithSafeShare(_ platform: SocialPlatformChannel) -> ExportSanitizationResult? {
        guard let draft = drafts[platform] else { return nil }
        let sanitized = SocialCrossPlatformRewriter.safeShareCopyPayload(
            for: draft,
            sanitizePII: safeShareEnabled
        )
        Platform.copyText(sanitized.text)
        statusBanner = "已复制「\(platform.shortName)」· \(sanitized.report.summaryText)"
        return sanitized
    }

    /// 将单平台六改成品一键送入社媒排期总控台并自动跑隐私脱敏与合规预检。
    @discardableResult
    func enqueueDraftToPublishHub(_ platform: SocialPlatformChannel) -> SocialPublishDraftStore.WorkshopEnqueueReceipt? {
        guard let draft = drafts[platform] else { return nil }
        let mappedPlatform: SocialPlatform = {
            switch platform {
            case .xiaohongshu:    return .xiaohongshu
            case .xThread:        return .xThread
            case .zhihu:          return .wechatArticle
            case .wechatOfficial: return .wechatArticle
            case .linkedIn:       return .xThread
            case .bilibiliScript: return .shortVideo
            }
        }()
        let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
            title: draft.title.isEmpty ? "\(platform.shortName)定制稿" : draft.title,
            platform: mappedPlatform,
            hookLine: draft.title.isEmpty ? String(draft.body.prefix(36)) : draft.title,
            body: draft.body,
            tags: draft.hashtags,
            notes: "来源：个人语感与一稿多平台工坊（原平台：\(platform.displayName) · 真人自然度 \(draft.naturalnessReport.naturalnessScore)/100）",
            sourceTitle: draft.title,
            sourceExcerpt: String(draft.body.prefix(100)),
            sanitize: safeShareEnabled
        )
        statusBanner = receipt.feedbackMessage
        return receipt
    }

    /// 保存用户在语感训练营粘贴的 1～5 段代表作并生成新语感档案。
    @discardableResult
    func saveCustomProfileFromTrainer() -> CreatorVoiceProfile? {
        let validSamples = VoiceFingerprintExtractor.normalizedSamples(draftSamples)
        guard !validSamples.isEmpty else {
            statusBanner = "请至少粘贴 1 段代表作样本再提取语感指纹"
            return nil
        }
        let cleanName = draftProfileName.trimmingCharacters(in: .whitespacesAndNewlines)
        let finalName = cleanName.isEmpty ? "我的专属语感 \(store.profiles.count + 1)" : cleanName
        let avoids = draftAvoidPhrasesText
            .components(separatedBy: CharacterSet(charactersIn: "，,、\n"))
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        let profile = CreatorVoiceProfile.fromSamples(
            name: finalName,
            icon: draftProfileIcon.isEmpty ? "🎙️" : draftProfileIcon,
            tagline: draftProfileTagline.isEmpty ? "个人代表作提取的定制语感" : draftProfileTagline,
            personaSummary: "基于 \(validSamples.count) 段原创代表作自动提取的个人 IP 语感指纹。",
            samples: validSamples,
            avoidPhrases: avoids,
            toneTags: ["原创克隆"]
        )
        let saved = store.add(profile)
        refreshSourceDiagnosis()
        showCustomTrainer = false
        draftProfileName = ""
        draftProfileTagline = ""
        draftSamples = ["", "", ""]
        draftAvoidPhrasesText = ""
        statusBanner = "已提取「\(saved.name)」语感指纹：\(saved.metrics.styleDigest)"
        return saved
    }

    func appendTrainerSampleSlotIfAllowed() {
        guard draftSamples.count < VoiceFingerprintExtractor.maxSampleCount else { return }
        draftSamples.append("")
    }

    /// 预览当前训练营草稿样本的实时量化指标。
    var trainerPreviewMetrics: VoiceFingerprintMetrics {
        VoiceFingerprintExtractor.extract(from: draftSamples)
    }

    /// 导出当前选中语感档案为脱敏 `.kownvoice` JSON 并复制到剪贴板。
    @discardableResult
    func exportSelectedProfileAsKownVoiceJSON() -> String? {
        let options = safeShareEnabled ? ExportSanitizer.defaultOptions : .disabled
        do {
            let (json, report) = try selectedProfile.exportKownVoiceJSONString(sanitization: options)
            Platform.copyText(json)
            statusBanner = "已复制「\(selectedProfile.name).kownvoice」配置 · \(report.summaryText)"
            return json
        } catch {
            statusBanner = "导出 .kownvoice 失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// 从粘贴的 `.kownvoice` JSON 字符串导入语感档案并立即生效。
    @discardableResult
    func importKownVoiceFromText(_ rawJSON: String? = nil) -> CreatorVoiceProfile? {
        let input = (rawJSON ?? importVoiceJSONText).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !input.isEmpty else {
            importVoiceError = "请先粘贴 .kownvoice JSON 配置内容"
            return nil
        }
        do {
            let imported = try store.importKownVoiceJSONString(input)
            importVoiceError = nil
            importVoiceJSONText = ""
            showImportVoiceSheet = false
            refreshSourceDiagnosis()
            statusBanner = "已导入语感包「\(imported.name)」· \(imported.metrics.styleDigest)"
            return imported
        } catch {
            importVoiceError = error.localizedDescription
            return nil
        }
    }
}

// MARK: - 颜色辅助（按自然度评分与平台语义着色）

private enum SocialVoiceColorPalette {
    static func scoreColor(_ score: Int) -> Color {
        switch score {
        case 85...100: return Color(red: 0.10, green: 0.66, blue: 0.48)
        case 65...84:  return Color(red: 0.18, green: 0.52, blue: 0.92)
        case 40...64:  return Color(red: 0.90, green: 0.56, blue: 0.16)
        default:       return Color(red: 0.86, green: 0.28, blue: 0.24)
        }
    }

    static func platformTint(_ platform: SocialPlatformChannel) -> Color {
        switch platform {
        case .xiaohongshu:    return Color(red: 0.96, green: 0.24, blue: 0.34)
        case .xThread:        return Color(red: 0.16, green: 0.54, blue: 0.92)
        case .zhihu:          return Color(red: 0.04, green: 0.45, blue: 0.95)
        case .wechatOfficial: return Color(red: 0.08, green: 0.68, blue: 0.40)
        case .linkedIn:       return Color(red: 0.07, green: 0.40, blue: 0.72)
        case .bilibiliScript: return Color(red: 0.95, green: 0.42, blue: 0.62)
        }
    }
}

// MARK: - 主视图：Duo 双屏友好的语感训练营与六平台矩阵

/// 个人 IP 语感训练营 + 去 AI 味诊断 + 一稿六改矩阵对照主视图。
///
/// 严格遵循 iOS 1MB 主线程栈安全红线：
/// - 单个连续 SwiftUI 修饰符链 ≤ 5 层，子视图与分支边界统一使用 `.kownEraseToAnyView()` 截断泛型链；
/// - 自适应 `iPhoneDuoLayoutContext`：外屏 5.4" 单列分段切换、内屏 7.6" 避开中央 24pt 折痕双栏对照、桌面宽屏 2 列矩阵画布。
struct CreatorVoiceMatrixView: View {
    @Environment(\.duoLayoutContext) private var duoLayout
    @Environment(\.duoViewportMetrics) private var duoViewport
    @Environment(\.socialWorkshopChromeHost) private var chromeHost
    @Environment(\.dismiss) private var dismiss
    @State private var vm: CreatorVoiceMatrixViewModel
    @State private var containerWidth: CGFloat = 0
    @State private var bodyFrameInGlobal: CGRect = .zero

    let currentConversation: Conversation?
    let availableProviders: [ProviderConfig]
    let onClose: (() -> Void)?

    init(
        currentConversation: Conversation? = nil,
        availableProviders: [ProviderConfig] = [],
        initialSourceText: String = "",
        store: CreatorVoiceProfileStore = CreatorVoiceProfileStore(),
        onClose: (() -> Void)? = nil
    ) {
        self.currentConversation = currentConversation
        self.availableProviders = availableProviders
        self.onClose = onClose
        let seedText: String
        if !initialSourceText.isEmpty {
            seedText = initialSourceText
        } else {
            seedText = SocialCrossPlatformRewriter.extractLatestSourceText(from: currentConversation) ?? ""
        }
        self._vm = State(initialValue: CreatorVoiceMatrixViewModel(
            store: store,
            initialSourceText: seedText
        ))
    }

    private var isCompactHeader: Bool {
        SocialStudioSheetChromeSpec.usesCompactHeader(
            posture: duoLayout.posture,
            containerWidth: containerWidth
        )
    }

    private func closeWorkshop() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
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
            desktopInspectorWidth: max(380, (frame.width * 0.58).rounded())
        )
    }

    var body: some View {
        let content = VStack(spacing: 0) {
            CreatorVoiceHeaderBar(
                vm: vm,
                hasConversation: currentConversation != nil,
                compactHeader: isCompactHeader,
                embeddedHost: chromeHost.isEmbedded,
                onLoadConversation: { vm.loadFromConversation(currentConversation) },
                onGenerateAll: { vm.generateAllSixPlatforms(providers: availableProviders) },
                onClose: closeWorkshop
            )
            .kownEraseToAnyView()

            Divider()

            statusBannerStrip
            adaptiveWorkspaceBody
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
        }
        .kownSocialFullBleedWindowBackground()

        let sized: AnyView = {
            #if os(macOS)
            return content
                .frame(
                    minWidth: SocialStudioSheetChromeSpec.macWorkshopMinSize.width,
                    idealWidth: SocialStudioSheetChromeSpec.macWorkshopIdealSize.width,
                    minHeight: SocialStudioSheetChromeSpec.macWorkshopMinSize.height,
                    idealHeight: SocialStudioSheetChromeSpec.macWorkshopIdealSize.height
                )
                .kownEraseToAnyView()
            #else
            return content
            #endif
        }()

        return sized
            .sheet(isPresented: $vm.showCustomTrainer) {
                VoiceSampleTrainerSheet(vm: vm)
                    .kownEraseToAnyView()
            }
            .sheet(isPresented: $vm.showImportVoiceSheet) {
                KownVoiceImportSheet(vm: vm)
                    .kownEraseToAnyView()
            }
            .kownEraseToAnyView()
    }

    private var statusBannerStrip: AnyView {
        guard let message = vm.statusBanner, !message.isEmpty else {
            return EmptyView().kownEraseToAnyView()
        }
        return HStack(spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .foregroundStyle(Color.accentColor)
            Text(message)
                .font(.caption)
                .lineLimit(2)
            Spacer(minLength: 8)
            Button("关闭") { vm.statusBanner = nil }
                .font(.caption2.weight(.semibold))
                .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.accentColor.opacity(0.09))
        .kownEraseToAnyView()
    }

    private var adaptiveWorkspaceBody: AnyView {
        let mode = resolvedSplitMode
        if mode.isSingleColumn {
            return outerCompactLayout
        }
        return multiPaneLayout(splitMode: mode)
    }

    /// 7.6" 内屏（951×669 竖折痕左右 / 669×951 横折痕上下）与桌面宽屏：AnyLayout 稳定结构保活，严格避让 24pt 折痕。
    private func multiPaneLayout(splitMode: SocialWorkshopSplitMode) -> AnyView {
        let inset = duoLayout.contentHorizontalInset
        let isHorizontalCrease = splitMode.isHorizontalHingeSplit
        let stackLayout = isHorizontalCrease
            ? AnyLayout(VStackLayout(spacing: 0))
            : AnyLayout(HStackLayout(spacing: 0))
        let matrixCols: Int = {
            if case .desktopAsymmetric = splitMode { return 2 }
            return 1
        }()

        let leftW: CGFloat? = {
            if case .verticalHingeSideBySide(let w, _, _) = splitMode { return w }
            return nil
        }()
        let rightW: CGFloat? = {
            switch splitMode {
            case .verticalHingeSideBySide(_, _, let w): return w
            case .desktopAsymmetric(_, let inspectorW): return inspectorW
            case .horizontalHingeTopBottom, .singleColumn: return nil
            }
        }()
        let upperH: CGFloat? = {
            if case .horizontalHingeTopBottom(let h, _, _) = splitMode { return h }
            return nil
        }()
        let lowerH: CGFloat? = {
            if case .horizontalHingeTopBottom(_, _, let h) = splitMode { return h }
            return nil
        }()

        return stackLayout {
            VoiceLabLeftPane(
                vm: vm,
                hasConversation: currentConversation != nil,
                onLoadConversation: { vm.loadFromConversation(currentConversation) },
                onGenerateAll: { vm.generateAllSixPlatforms(providers: availableProviders) }
            )
            .padding(.horizontal, inset)
            .padding(.vertical, 12)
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

            SixPlatformMatrixRightPane(
                vm: vm,
                columnsCount: matrixCols,
                onRegenerate: { platform in
                    vm.regenerateSinglePlatform(platform, providers: availableProviders)
                }
            )
            .padding(.horizontal, inset)
            .padding(.vertical, 12)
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

    /// 5.4" 外屏紧凑单列：顶部两段式切换「语感训练营」与「六平台矩阵」，补齐水平边距并回收右侧 84pt 状态列。
    private var outerCompactLayout: AnyView {
        let inset = duoLayout.contentHorizontalInset
        return VStack(spacing: 10) {
            Picker("工作区切换", selection: $vm.activeOuterTab) {
                ForEach(CreatorVoiceMatrixViewModel.DuoPaneTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.symbol).tag(tab)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, inset)
            .padding(.top, 10)
            .kownEraseToAnyView()

            if vm.activeOuterTab == .voiceLab {
                VoiceLabLeftPane(
                    vm: vm,
                    hasConversation: currentConversation != nil,
                    onLoadConversation: { vm.loadFromConversation(currentConversation) },
                    onGenerateAll: { vm.generateAllSixPlatforms(providers: availableProviders) }
                )
                .padding(.horizontal, inset)
                .kownSocialReclaimOuterStatusColumn()
            } else {
                SixPlatformMatrixRightPane(
                    vm: vm,
                    columnsCount: 1,
                    onRegenerate: { platform in
                        vm.regenerateSinglePlatform(platform, providers: availableProviders)
                    }
                )
                .padding(.horizontal, inset)
                .kownSocialReclaimOuterStatusColumn()
            }
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 顶栏工具条

private struct CreatorVoiceHeaderBar: View {
    @Bindable var vm: CreatorVoiceMatrixViewModel
    let hasConversation: Bool
    let compactHeader: Bool
    let embeddedHost: Bool
    let onLoadConversation: () -> Void
    let onGenerateAll: () -> Void
    let onClose: () -> Void

    var body: some View {
        let layout: AnyView = {
            if compactHeader {
                return VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        titleBlock
                        Spacer(minLength: 6)
                        if !embeddedHost {
                            closeButton
                        }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        actionButtons
                    }
                }
                .kownEraseToAnyView()
            } else {
                return HStack(spacing: 10) {
                    titleBlock
                    Spacer(minLength: 8)
                    actionButtons
                    if !embeddedHost {
                        closeButton
                    }
                }
                .kownEraseToAnyView()
            }
        }()

        return layout
            .padding(.horizontal, 14)
            .padding(.vertical, embeddedHost ? 6 : 10)
            .background(Color.platformControlBackground.opacity(0.6))
            .kownEraseToAnyView()
    }

    private var titleBlock: AnyView {
        HStack(spacing: 8) {
            Text(vm.selectedProfile.icon)
                .font(embeddedHost ? .callout : .title3)
            VStack(alignment: .leading, spacing: 2) {
                Text(compactHeader || embeddedHost ? "IP 语感与一稿六改" : "个人 IP 语感与一稿六改矩阵")
                    .font(embeddedHost ? .subheadline.weight(.bold) : .headline)
                    .lineLimit(1)
                    .minimumScaleFactor(0.84)
                if !embeddedHost {
                    Text("当前语感：\(vm.selectedProfile.name)")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private var closeButton: AnyView {
        Button(action: onClose) {
            Text("完成")
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 6)
                .frame(minHeight: iPhoneDuoChromeMetrics.headerButtonSide)
        }
        .buttonStyle(.bordered)
        .fixedSize()
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("完成并关闭人设声线改写工坊")
        .kownEraseToAnyView()
    }

    private var actionButtons: AnyView {
        HStack(spacing: 8) {
            if hasConversation {
                Button(action: onLoadConversation) {
                    Label("载入当前对话", systemImage: "arrow.down.doc")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .kownEraseToAnyView()
            }

            Toggle(isOn: $vm.safeShareEnabled) {
                Label("SafeShare", systemImage: "shield.lefthalf.filled")
                    .font(.caption.weight(.medium))
            }
            .toggleStyle(.button)
            .kownEraseToAnyView()

            Button(action: onGenerateAll) {
                Label(vm.isBatchRunning ? "改写中…" : "一稿六改", systemImage: "sparkles")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .disabled(vm.isBatchRunning)
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 左栏：语感训练营 + 源文本与去 AI 味诊断

private struct VoiceLabLeftPane: View {
    @Bindable var vm: CreatorVoiceMatrixViewModel
    let hasConversation: Bool
    let onLoadConversation: () -> Void
    let onGenerateAll: () -> Void

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                VoicePresetSelectorCard(vm: vm)
                    .kownEraseToAnyView()

                VoiceFingerprintMetricsCard(profile: vm.selectedProfile)
                    .kownEraseToAnyView()

                SourceAndDeAICard(
                    vm: vm,
                    hasConversation: hasConversation,
                    onLoadConversation: onLoadConversation,
                    onGenerateAll: onGenerateAll
                )
                .kownEraseToAnyView()
            }
            .padding(.bottom, 16)
        }
        .kownSocialScrollKeyboardDismiss()
    }
}

private struct VoicePresetSelectorCard: View {
    @Bindable var vm: CreatorVoiceMatrixViewModel
    @Environment(\.duoViewportMetrics) private var duoViewport
    @State private var shareAnchor = DuoShareAnchorBox()

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            headerRow
            profilePills
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(KownTheme.hairline, lineWidth: 1)
        )
        .kownEraseToAnyView()
    }

    private var headerRow: AnyView {
        let titleLabel = Label("创作者语感库", systemImage: "person.wave.2")
            .font(.subheadline.weight(.semibold))
            .lineLimit(1)
            .kownEraseToAnyView()

        let actionsCluster = HStack(spacing: 6) {
            Button {
                let json = vm.exportSelectedProfileAsKownVoiceJSON()
                #if os(iOS)
                if let json, let data = json.data(using: .utf8) {
                    let safeName = vm.selectedProfile.name.replacingOccurrences(of: "/", with: "-")
                    let tempURL = FileManager.default.temporaryDirectory
                        .appendingPathComponent("\(safeName).kownvoice")
                    if (try? data.write(to: tempURL, options: .atomic)) != nil {
                        DuoAnchoredSharePresenter.present(
                            items: [tempURL],
                            from: shareAnchor,
                            hingeRectInWindow: duoViewport.hingeRectInViewport,
                            cleanupURLs: [tempURL]
                        )
                    }
                }
                #else
                _ = json
                #endif
            } label: {
                Label("导出", systemImage: "square.and.arrow.up")
                    .font(.caption2.weight(.medium))
            }
            .buttonStyle(.bordered)
            .kownDuoShareAnchor(shareAnchor)

            Button {
                vm.importVoiceError = nil
                vm.showImportVoiceSheet = true
            } label: {
                Label("导入", systemImage: "square.and.arrow.down")
                    .font(.caption2.weight(.medium))
            }
            .buttonStyle(.bordered)
            .kownEraseToAnyView()

            Button {
                vm.showCustomTrainer = true
            } label: {
                Label("克隆", systemImage: "plus.circle.fill")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.borderedProminent)
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) {
                titleLabel
                Spacer(minLength: 4)
                actionsCluster
            }
            VStack(alignment: .leading, spacing: 8) {
                titleLabel
                actionsCluster
            }
        }
        .kownEraseToAnyView()
    }

    private var profilePills: AnyView {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 126), spacing: 8)], spacing: 8) {
            ForEach(vm.store.profiles) { profile in
                VoiceProfileChipButton(
                    profile: profile,
                    isSelected: profile.id == vm.selectedProfile.id,
                    onSelect: {
                        vm.store.select(id: profile.id)
                        vm.refreshSourceDiagnosis()
                    }
                )
                .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }
}

private struct VoiceProfileChipButton: View {
    let profile: CreatorVoiceProfile
    let isSelected: Bool
    let onSelect: () -> Void

    var body: some View {
        Button(action: onSelect) {
            HStack(spacing: 6) {
                Text(profile.icon)
                VStack(alignment: .leading, spacing: 1) {
                    Text(profile.name)
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                    Text(profile.metrics.rhythmLabel)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(
                isSelected ? Color.accentColor.opacity(0.16) : Color.platformWindowBackground,
                in: RoundedRectangle(cornerRadius: KownTheme.Radius.sm, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: KownTheme.Radius.sm, style: .continuous)
                    .strokeBorder(isSelected ? Color.accentColor : KownTheme.hairline, lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }
}

private struct VoiceFingerprintMetricsCard: View {
    let profile: CreatorVoiceProfile

    var body: some View {
        let m = profile.metrics
        VStack(alignment: .leading, spacing: 10) {
            Text("语感指纹特征 · \(profile.tagline)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .lineLimit(2)

            metricsGrid(metrics: m)
            catchphraseStrip
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(KownTheme.hairline, lineWidth: 1)
        )
        .kownEraseToAnyView()
    }

    private func metricsGrid(metrics: VoiceFingerprintMetrics) -> AnyView {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
            MetricMiniTile(label: "平均句长", value: String(format: "%.1f 字", metrics.averageSentenceLength))
            MetricMiniTile(label: "段落呼吸度", value: "\(Int(metrics.paragraphBreathScore.rounded())) / 100")
            MetricMiniTile(label: "主导人称", value: metrics.dominantPerspective.shortLabel)
            MetricMiniTile(label: "Emoji 习惯", value: metrics.emojiDensity.displayName)
        }
        .kownEraseToAnyView()
    }

    private var catchphraseStrip: AnyView {
        let phrases = Array(profile.effectiveCatchphrases.prefix(5))
        guard !phrases.isEmpty else { return EmptyView().kownEraseToAnyView() }
        return VStack(alignment: .leading, spacing: 4) {
            Text("高频口头禅")
                .font(.caption2.weight(.medium))
                .foregroundStyle(.secondary)
            Text(phrases.map { "「\($0)」" }.joined(separator: " "))
                .font(.caption)
                .foregroundStyle(.primary)
                .lineLimit(2)
        }
        .kownEraseToAnyView()
    }
}

private struct MetricMiniTile: View {
    let label: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
            Text(value)
                .font(.caption.weight(.semibold))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(Color.platformWindowBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .kownEraseToAnyView()
    }
}

private struct SourceAndDeAICard: View {
    @Bindable var vm: CreatorVoiceMatrixViewModel
    let hasConversation: Bool
    let onLoadConversation: () -> Void
    let onGenerateAll: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            sourceHeader
            sourceEditor
            deAIDiagnosisStrip
            actionFooter
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(KownTheme.hairline, lineWidth: 1)
        )
        .kownEraseToAnyView()
    }

    private var sourceHeader: AnyView {
        HStack(spacing: 8) {
            Label("源回答 / 草稿", systemImage: "doc.text")
                .font(.subheadline.weight(.semibold))
            Spacer()
            NaturalnessScorePill(report: vm.sourceDiagnosis)
        }
        .kownEraseToAnyView()
    }

    private var sourceEditor: AnyView {
        TextEditor(text: $vm.sourceText)
            .font(.callout)
            .frame(minHeight: 132, maxHeight: 200)
            .padding(6)
            .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            .kownSocialTextEditorKeyboardAccessory()
            .onChange(of: vm.sourceText) { _, _ in
                vm.refreshSourceDiagnosis()
            }
            .kownEraseToAnyView()
    }

    private var deAIDiagnosisStrip: AnyView {
        VStack(alignment: .leading, spacing: 6) {
            Text(vm.sourceDiagnosis.summary)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            if !vm.sourceDiagnosis.hits.isEmpty {
                let hitNames = vm.sourceDiagnosis.hits.prefix(4).map { "⚠︎ \($0.matchedPhrase)" }.joined(separator: "  ")
                Text(hitNames)
                    .font(.caption2)
                    .foregroundStyle(SocialVoiceColorPalette.scoreColor(vm.sourceDiagnosis.naturalnessScore))
                    .lineLimit(2)
            }
        }
        .kownEraseToAnyView()
    }

    private var actionFooter: AnyView {
        VStack(spacing: 8) {
            Picker("去 AI 味强度", selection: $vm.deAIIntensity) {
                ForEach(DeAIHumanizerOptions.Intensity.allCases) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .kownEraseToAnyView()

            HStack(spacing: 8) {
                Button {
                    vm.humanizeSourceInPlace()
                } label: {
                    Label("一键去 AI 味", systemImage: "wand.and.stars")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .kownEraseToAnyView()

                Button(action: onGenerateAll) {
                    Label("并发一稿六改", systemImage: "square.grid.3x2.fill")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(vm.isBatchRunning)
                .kownEraseToAnyView()
            }
            .kownEraseToAnyView()

            if hasConversation && vm.sourceText.isEmpty {
                Button(action: onLoadConversation) {
                    Label("从当前对话一键载入最新回答", systemImage: "arrow.down.doc.fill")
                        .font(.caption)
                }
                .buttonStyle(.borderless)
                .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 右栏：六平台矩阵对照视图

private struct SixPlatformMatrixRightPane: View {
    @Bindable var vm: CreatorVoiceMatrixViewModel
    let columnsCount: Int
    let onRegenerate: (SocialPlatformChannel) -> Void

    var body: some View {
        let gridColumns = Array(repeating: GridItem(.flexible(), spacing: 12), count: max(1, columnsCount))
        ScrollView {
            LazyVGrid(columns: gridColumns, spacing: 12) {
                ForEach(SocialPlatformChannel.allCases) { platform in
                    PlatformMatrixCard(
                        platform: platform,
                        draft: vm.drafts[platform],
                        streamingText: vm.streamingPreviews[platform],
                        isBusy: vm.busyPlatforms.contains(platform),
                        safeShareEnabled: vm.safeShareEnabled,
                        tweakText: Binding(
                            get: { vm.platformTweaks[platform] ?? "" },
                            set: { vm.platformTweaks[platform] = $0 }
                        ),
                        onRegenerate: { onRegenerate(platform) },
                        onSafeCopy: { _ = vm.copyDraftWithSafeShare(platform) },
                        onEnqueueHub: { _ = vm.enqueueDraftToPublishHub(platform) }
                    )
                    .kownEraseToAnyView()
                }
            }
            .padding(.bottom, 16)
        }
        .kownSocialScrollKeyboardDismiss()
    }
}

private struct PlatformMatrixCard: View {
    let platform: SocialPlatformChannel
    let draft: PlatformRewriteDraft?
    let streamingText: String?
    let isBusy: Bool
    let safeShareEnabled: Bool
    @Binding var tweakText: String
    let onRegenerate: () -> Void
    let onSafeCopy: () -> Void
    let onEnqueueHub: () -> Void

    var body: some View {
        let tint = SocialVoiceColorPalette.platformTint(platform)
        VStack(alignment: .leading, spacing: 10) {
            cardHeader(tint: tint)
            cardContentBody
            tweakAndActionRow
        }
        .padding(12)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(tint.opacity(0.24), lineWidth: 1)
        )
        .kownEraseToAnyView()
    }

    private func cardHeader(tint: Color) -> AnyView {
        HStack(spacing: 8) {
            Image(systemName: platform.systemSymbol)
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 1) {
                Text(platform.displayName)
                    .font(.subheadline.weight(.semibold))
                Text(platform.targetLengthHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 4)
            if isBusy {
                ProgressView()
                    .controlSize(.small)
            } else if let draft {
                NaturalnessScorePill(report: draft.naturalnessReport)
            }
        }
        .kownEraseToAnyView()
    }

    private var cardContentBody: AnyView {
        if let draft {
            return VStack(alignment: .leading, spacing: 6) {
                if !draft.title.isEmpty {
                    Text(draft.title)
                        .font(.callout.weight(.semibold))
                        .textSelection(.enabled)
                }
                Text(draft.body)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .textSelection(.enabled)
                    .lineSpacing(3)
                if !draft.hashtags.isEmpty {
                    Text(draft.hashtags.joined(separator: " "))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(SocialVoiceColorPalette.platformTint(platform))
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(10)
            .background(Color.platformWindowBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .kownEraseToAnyView()
        }

        if let live = streamingText, !live.isEmpty {
            return Text(live)
                .font(.caption)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(Color.platformWindowBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .kownEraseToAnyView()
        }

        return Text("点击「一稿六改」生成 \(platform.displayName) 原生成稿")
            .font(.caption)
            .foregroundStyle(.secondary)
            .frame(maxWidth: .infinity, minHeight: 72, alignment: .center)
            .background(Color.platformWindowBackground.opacity(0.6), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .kownEraseToAnyView()
    }

    private var tweakAndActionRow: AnyView {
        VStack(spacing: 8) {
            TextField("单平台微调指令（如：更犀利 / 缩短到 300 字）", text: $tweakText)
                .textFieldStyle(.roundedBorder)
                .font(.caption)
                .kownEraseToAnyView()

            HStack(spacing: 8) {
                Button(action: onRegenerate) {
                    Label("微调重生成", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.medium))
                }
                .buttonStyle(.bordered)
                .disabled(isBusy)
                .kownEraseToAnyView()

                Spacer(minLength: 4)

                Button(action: onEnqueueHub) {
                    Label("入排期库", systemImage: "calendar.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .disabled(draft == nil)
                .accessibilityLabel("将\(platform.displayName)成稿送入社媒排期总控台")
                .kownEraseToAnyView()

                Button(action: onSafeCopy) {
                    Label(safeShareEnabled ? "脱敏复制" : "复制原文", systemImage: safeShareEnabled ? "shield.checkered" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .disabled(draft == nil)
                .kownEraseToAnyView()
            }
            .kownEraseToAnyView()
        }
        .kownEraseToAnyView()
    }
}

// MARK: - 真人自然度评分胶囊

private struct NaturalnessScorePill: View {
    let report: DeAIDiagnosisReport

    var body: some View {
        let tint = SocialVoiceColorPalette.scoreColor(report.naturalnessScore)
        HStack(spacing: 4) {
            Text("自然度")
                .font(.caption2)
            Text("\(report.naturalnessScore)")
                .font(.caption.weight(.bold).monospacedDigit())
        }
        .foregroundStyle(tint)
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(tint.opacity(0.14), in: Capsule())
        .kownEraseToAnyView()
    }
}

// MARK: - 自定义语感克隆弹窗（粘贴 1～5 段代表作实时量化）

private struct VoiceSampleTrainerSheet: View {
    @Bindable var vm: CreatorVoiceMatrixViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    metaFields
                    sampleEditors
                    liveMetricsPreview
                }
                .padding(16)
            }
            .kownSocialScrollKeyboardDismiss()
            .navigationTitle("语感指纹克隆训练营")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存语感档案") {
                        if vm.saveCustomProfileFromTrainer() != nil {
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 460, idealWidth: 540, minHeight: 460, idealHeight: 540)
        #endif
        .kownEraseToAnyView()
    }

    private var metaFields: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                TextField("图标", text: $vm.draftProfileIcon)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 56)
                TextField("语感名称（如：毒舌产品经理）", text: $vm.draftProfileName)
                    .textFieldStyle(.roundedBorder)
            }
            TextField("一句话定位（可选）", text: $vm.draftProfileTagline)
                .textFieldStyle(.roundedBorder)
            TextField("个人禁用词（逗号分隔，如：赋能,抓手）", text: $vm.draftAvoidPhrasesText)
                .textFieldStyle(.roundedBorder)
        }
        .kownEraseToAnyView()
    }

    private var sampleEditors: AnyView {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("粘贴 1～5 段你的代表作")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if vm.draftSamples.count < VoiceFingerprintExtractor.maxSampleCount {
                    Button("新增样本段") {
                        vm.appendTrainerSampleSlotIfAllowed()
                    }
                    .font(.caption)
                }
            }

            ForEach(vm.draftSamples.indices, id: \.self) { index in
                VStack(alignment: .leading, spacing: 4) {
                    Text("代表作 #\(index + 1)")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    TextEditor(text: $vm.draftSamples[index])
                        .font(.caption)
                        .frame(minHeight: 74, maxHeight: 110)
                        .padding(4)
                        .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                        .kownSocialTextEditorKeyboardAccessory()
                }
                .kownEraseToAnyView()
            }
        }
        .kownEraseToAnyView()
    }

    private var liveMetricsPreview: AnyView {
        let preview = vm.trainerPreviewMetrics
        return VStack(alignment: .leading, spacing: 6) {
            Text("实时提取指纹预览")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(preview.sampleCount == 0 ? "粘贴至少一段文本后自动计算句长、呼吸度、口头禅与人称视角" : preview.styleDigest)
                .font(.caption)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color.platformControlBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .kownEraseToAnyView()
    }
}


// MARK: - .kownvoice 语感包导入弹窗

private struct KownVoiceImportSheet: View {
    @Bindable var vm: CreatorVoiceMatrixViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            VStack(alignment: .leading, spacing: 12) {
                Text("粘贴 `.kownvoice` JSON 语感配置文件，一键导入为本地个人 IP 语感档案：")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                TextEditor(text: $vm.importVoiceJSONText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 200)
                    .padding(6)
                    .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .kownSocialTextEditorKeyboardAccessory()

                if let error = vm.importVoiceError {
                    Text(error)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                Spacer(minLength: 0)
            }
            .padding(16)
            .navigationTitle("导入 .kownvoice 语感包")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("导入语感包") {
                        if vm.importKownVoiceFromText() != nil {
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 440, idealWidth: 500, minHeight: 360, idealHeight: 420)
        #endif
        .kownEraseToAnyView()
    }
}
