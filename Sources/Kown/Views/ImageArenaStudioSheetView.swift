import SwiftUI
import UniformTypeIdentifiers

// MARK: - 画廊盲测工坊参数校验（纯值类型，可直接单测）

/// 画廊盲测工坊参数校验问题项。
enum ImageArenaValidationIssue: Equatable, Hashable, Sendable {
    case emptyPrompt
    case promptTooLong(maxChars: Int)
    case noEligibleProviders
    case emptyReferenceImage
    case referenceImageTooLarge(maxBytes: Int)
    case unsupportedReferenceMimeType(String)

    var message: String {
        switch self {
        case .emptyPrompt:
            return "请输入生图提示词后再发起并发出图。"
        case .promptTooLong(let maxChars):
            return "生图提示词过长，请精简至 \(maxChars) 字以内。"
        case .noEligibleProviders:
            return "尚未启用支持生图的厂商（需启用 OpenAI 兼容或 Google Gemini 模型）。"
        case .emptyReferenceImage:
            return "上传的参考图内容为空，请重新选择图片。"
        case .referenceImageTooLarge(let maxBytes):
            let mb = max(1, maxBytes / (1024 * 1024))
            return "参考图体积超过 \(mb) MB 上限，请压缩后再上传。"
        case .unsupportedReferenceMimeType(let mime):
            return "参考图格式不支持（\(mime.isEmpty ? "未知类型" : mime)），请使用 PNG/JPEG/WebP/HEIC。"
        }
    }
}

/// 画廊盲测工坊校验结果快照。
struct ImageArenaStudioValidationResult: Equatable, Sendable {
    let isValid: Bool
    let trimmedPrompt: String
    let aspectRatio: ImageAspectRatio
    let resolvedLineup: [ProviderConfig]
    let effectiveBlindMode: Bool
    let issues: [ImageArenaValidationIssue]
    let warnings: [String]

    var firstErrorMessage: String? {
        issues.first?.message
    }
}

/// 画廊盲测工坊入参封装与纯函数校验器。
struct ImageArenaStudioParameters: Equatable, Sendable {
    static let maxPromptChars = 4_000
    static let maxReferenceBytes = 20 * 1024 * 1024

    var prompt: String
    var aspectRatio: ImageAspectRatio
    var blindModeEnabled: Bool
    var selectedProviderIDs: Set<UUID>
    var referenceImage: ImageReferenceInput?

    init(
        prompt: String,
        aspectRatio: ImageAspectRatio = .square,
        blindModeEnabled: Bool = true,
        selectedProviderIDs: Set<UUID> = [],
        referenceImage: ImageReferenceInput? = nil
    ) {
        self.prompt = prompt
        self.aspectRatio = aspectRatio
        self.blindModeEnabled = blindModeEnabled
        self.selectedProviderIDs = selectedProviderIDs
        self.referenceImage = referenceImage
    }

    /// 结合当前已配置厂商解析出图阵容并执行完整参数校验。
    func validate(availableProviders: [ProviderConfig]) -> ImageArenaStudioValidationResult {
        Self.validate(
            prompt: prompt,
            aspectRatio: aspectRatio,
            blindModeEnabled: blindModeEnabled,
            selectedProviderIDs: selectedProviderIDs,
            availableProviders: availableProviders,
            referenceImage: referenceImage
        )
    }

    static func validate(
        prompt: String,
        aspectRatio: ImageAspectRatio = .square,
        blindModeEnabled: Bool = true,
        selectedProviderIDs: Set<UUID> = [],
        availableProviders: [ProviderConfig],
        referenceImage: ImageReferenceInput? = nil
    ) -> ImageArenaStudioValidationResult {
        let trimmed = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        var issues: [ImageArenaValidationIssue] = []
        var warnings: [String] = []

        if trimmed.isEmpty {
            issues.append(.emptyPrompt)
        } else if trimmed.count > maxPromptChars {
            issues.append(.promptTooLong(maxChars: maxPromptChars))
        }

        let eligible = ImageArenaModelFilter.eligibleProviders(from: availableProviders)
        let resolvedLineup: [ProviderConfig] = {
            if !selectedProviderIDs.isEmpty {
                let picked = eligible.filter { selectedProviderIDs.contains($0.id) }
                if !picked.isEmpty { return picked }
            }
            let imageDefaults = ImageArenaModelFilter.defaultImageProviders(from: availableProviders)
            return imageDefaults.isEmpty ? eligible : imageDefaults
        }()

        if resolvedLineup.isEmpty {
            issues.append(.noEligibleProviders)
        } else {
            let textOnlyCount = resolvedLineup.filter { !ImageArenaModelFilter.isLikelyImageCapable($0) }.count
            if textOnlyCount > 0 {
                warnings.append("当前阵容含 \(textOnlyCount) 个非常规生图模型，请确认其端点支持图像生成。")
            }
        }

        if let ref = referenceImage {
            if ref.data.isEmpty {
                issues.append(.emptyReferenceImage)
            } else if ref.data.count > maxReferenceBytes {
                issues.append(.referenceImageTooLarge(maxBytes: maxReferenceBytes))
            }
            let normalizedMime = ref.mimeType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            if !normalizedMime.hasPrefix("image/") {
                issues.append(.unsupportedReferenceMimeType(ref.mimeType))
            }
        }

        let effectiveBlindMode = blindModeEnabled && resolvedLineup.count >= 2
        if blindModeEnabled && resolvedLineup.count == 1 {
            warnings.append("盲测投票至少需要 2 个模型；单模型出图将直接展示结果。")
        }

        return ImageArenaStudioValidationResult(
            isValid: issues.isEmpty,
            trimmedPrompt: trimmed,
            aspectRatio: aspectRatio,
            resolvedLineup: resolvedLineup,
            effectiveBlindMode: effectiveBlindMode,
            issues: issues,
            warnings: warnings
        )
    }

    /// 根据原始图片字节自动探测 MIME 类型并构造参考图输入。
    static func makeReferenceInput(data: Data, fileName: String) -> ImageReferenceInput? {
        guard !data.isEmpty else { return nil }
        let meta = ImageGenerationClient.inspectImageMetadata(data)
        let safeName = fileName.trimmingCharacters(in: .whitespacesAndNewlines)
        return ImageReferenceInput(
            data: data,
            mimeType: meta.mimeType,
            fileName: safeName.isEmpty ? "reference.png" : safeName
        )
    }
}

// MARK: - 多模型并发画廊盲测独立工坊弹窗

/// 多模型并发画廊盲测独立工坊弹窗（Image Arena Studio）：
/// 封装 `AppViewModel+ImageArena` 与 `ConversationImageView`，提供：
/// - 生图提示词编辑与快捷风格预设
/// - 画幅比例切换（1:1 / 16:9 / 9:16 / 4:3）
/// - 本地参考图上传与「以此图继续微调」图生图工作流
/// - 多厂商并发出图进度、盲测遮罩投票选优（自动沉淀至 `PreferenceProfileStore`）与双图拉帘对比
struct ImageArenaStudioSheetView: View {
    @Bindable var viewModel: AppViewModel
    var initialPrompt: String = ""
    var embedded: Bool = false

    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoLayoutContext) private var duoContext
    @State private var promptText: String
    @State private var showReferenceImporter = false
    @State private var uploadError: String?
    @State private var validationBanner: String?

    private let accentTint = Color(red: 0.86, green: 0.42, blue: 0.22)

    private static let stylePresets: [(title: String, prompt: String)] = [
        ("电影感海报", "赛博朋克雨夜东京街头，霓虹水洼倒影，35mm 电影镜头浅景深，高动态范围光影"),
        ("极简产品", "磨砂钛金属无线耳机悬浮在柔和暖白影棚灯光下，极简工业设计，微距材质质感"),
        ("水彩插画", "京都初秋银杏小径，温暖日落逆光，手绘水彩质感与细腻留白，绘本插画风格"),
        ("建筑光影", "安藤忠雄风格清水混凝土美术馆中庭，午后几何天窗光束穿透空间，极简建筑摄影")
    ]

    init(
        viewModel: AppViewModel,
        initialPrompt: String = "",
        embedded: Bool = false
    ) {
        self.viewModel = viewModel
        self.initialPrompt = initialPrompt
        self.embedded = embedded
        _promptText = State(initialValue: initialPrompt)
    }

    private var arena: ImageArenaCoordinator { viewModel.imageArena }

    private var currentValidation: ImageArenaStudioValidationResult {
        ImageArenaStudioParameters.validate(
            prompt: promptText,
            aspectRatio: arena.aspectRatio,
            blindModeEnabled: arena.blindModeEnabled,
            selectedProviderIDs: arena.selectedProviderIDs,
            availableProviders: viewModel.providers,
            referenceImage: arena.referenceImage
        )
    }

    /// 若当前批次尚未运行，尝试展示当前活跃会话里最近一轮生成的图片对比。
    private var latestConversationImageTurn: Turn? {
        viewModel.selectedConversation?.turns.last(where: { turn in
            let hasImgs = !(turn.generatedImagesByProvider ?? [:]).values.flatMap({ $0 }).isEmpty
            let hasErrs = !(turn.imageGenErrors ?? [:]).isEmpty
            return hasImgs || hasErrs
        })
    }

    var body: some View {
        Group {
            if embedded {
                studioContent
            } else {
                NavigationStack {
                    studioContent
                        .navigationTitle("多模型画廊盲测工坊")
                        #if os(iOS)
                        .navigationBarTitleDisplayMode(.inline)
                        #endif
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("完成") { dismiss() }
                                    .keyboardShortcut(.cancelAction)
                                    .accessibilityLabel("完成并关闭多模型画廊盲测工坊")
                            }
                        }
                }
                #if os(macOS)
                .frame(minWidth: 780, idealWidth: 920, minHeight: 620, idealHeight: 720)
                #endif
            }
        }
        .fileImporter(
            isPresented: $showReferenceImporter,
            allowedContentTypes: [.image],
            allowsMultipleSelection: false
        ) { result in
            handleReferenceImport(result)
        }
    }

    private var usesDuoHingeSplit: Bool {
        duoContext.isInnerUnfolded && duoContext.hingeAxis == .vertical
    }

    private var studioContent: some View {
        let base = Group {
            if usesDuoHingeSplit {
                GeometryReader { geo in
                    let gutter = duoContext.hingeGutter
                    let panes = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(
                        totalWidth: geo.size.width,
                        hingeGutter: gutter
                    )
                    HStack(spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                heroHeader
                                controlsCard
                                promptAndLaunchCard
                            }
                            .padding(16)
                        }
                        .kownSocialScrollKeyboardDismiss()
                        .frame(width: panes.chatWidth)

                        DuoHingeGutterDivider(width: gutter, axis: .verticalCrease)

                        ScrollView {
                            gallerySection(embeddedInHalfPane: true)
                                .padding(16)
                        }
                        .kownSocialScrollKeyboardDismiss()
                        .frame(width: panes.workbenchWidth)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        heroHeader
                        controlsCard
                        promptAndLaunchCard
                        gallerySection(embeddedInHalfPane: false)
                    }
                    .padding(embedded ? 20 : 18)
                    .frame(maxWidth: 960, alignment: .leading)
                    .frame(maxWidth: .infinity)
                }
                .kownSocialScrollKeyboardDismiss()
            }
        }
        .background(Color.platformWindowBackground.ignoresSafeArea())
        .kownEraseToAnyView()

        return Group {
            #if os(iOS)
            if !embedded && duoContext.isOuterCompact {
                base.reclaimsStatusColumn()
            } else {
                base
            }
            #else
            base
            #endif
        }
    }

    // MARK: - 1. 顶部工坊横幅

    private var heroHeader: some View {
        let lineupCount = currentValidation.resolvedLineup.count
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "photo.stack.fill")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .background(accentTint.gradient, in: RoundedRectangle(cornerRadius: 13, style: .continuous))

            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 8) {
                    Text("多模型画廊盲测工坊（Image Arena）")
                        .font(.headline.weight(.bold))
                    Text(arena.isRunning ? "并发出图中…" : "\(lineupCount) 模型就绪")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(arena.isRunning ? .orange : (lineupCount > 0 ? .green : .secondary))
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background((arena.isRunning ? Color.orange : accentTint).opacity(0.14), in: Capsule())
                }
                Text("支持跨 OpenAI / Gemini 多厂商并发文生图与参考图微调；开启盲测遮罩后投票选优将自动写入个人口味画像。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(accentTint.opacity(0.18), lineWidth: 1)
        }
    }

    // MARK: - 2. 画幅比例 + 盲测开关 + 模型阵容 + 参考图上传

    private var controlsCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            // 画幅比例 + 盲测模式开关
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    aspectRatioPicker
                    blindModeToggle
                }
                VStack(alignment: .leading, spacing: 10) {
                    aspectRatioPicker
                    blindModeToggle
                }
            }

            Divider().opacity(0.5)

            // 参战生图模型阵容
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Label("并发模型阵容", systemImage: "cpu.fill")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("已选 \(currentValidation.resolvedLineup.count) / \(viewModel.imageArenaCandidateProviders.count)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if viewModel.imageArenaCandidateProviders.isEmpty {
                    Label("暂无协议兼容的生图厂商，请在「设置 ▸ 模型」中启用至少一个 OpenAI 兼容或 Google Gemini 模型。",
                          systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .padding(10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                } else {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            let selectedIDs = Set(arena.resolvedLineup(from: viewModel.providers).map(\.id))
                            ForEach(viewModel.imageArenaCandidateProviders) { cfg in
                                let isSelected = selectedIDs.contains(cfg.id)
                                let isImageModel = ImageArenaModelFilter.isLikelyImageCapable(cfg)
                                Button {
                                    arena.toggleProviderSelection(cfg.id, allProviders: viewModel.providers)
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                                            .foregroundStyle(isSelected ? accentTint : .secondary)
                                        Text(cfg.displayName)
                                            .fontWeight(isSelected ? .semibold : .regular)
                                        if !cfg.model.isEmpty {
                                            Text(cfg.model)
                                                .font(.system(.caption2, design: .monospaced))
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        if !isImageModel {
                                            Text("文本模型")
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.orange)
                                                .padding(.horizontal, 5)
                                                .padding(.vertical, 1)
                                                .background(Color.orange.opacity(0.12), in: Capsule())
                                        }
                                    }
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? accentTint.opacity(0.14) : Color.platformControlBackground.opacity(0.75),
                                        in: Capsule()
                                    )
                                    .overlay {
                                        Capsule()
                                            .strokeBorder(isSelected ? accentTint.opacity(0.38) : Color.primary.opacity(0.08), lineWidth: 1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            Divider().opacity(0.5)

            // 参考图上传 / 以图微调槽位
            referenceImageRow
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var aspectRatioPicker: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("画幅比例（OpenAI 尺寸：\(arena.aspectRatio.openAISize)）")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            Picker("画幅比例", selection: Binding(
                get: { arena.aspectRatio },
                set: { arena.aspectRatio = $0 }
            )) {
                ForEach(ImageAspectRatio.allCases) { ratio in
                    Text(ratio.displayName).tag(ratio)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
        }
    }

    private var blindModeToggle: some View {
        Toggle(isOn: Binding(
            get: { arena.blindModeEnabled },
            set: { arena.blindModeEnabled = $0 }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("盲测遮罩投票")
                    .font(.caption.weight(.bold))
                Text("隐藏厂商品牌为画作 A/B/C，投票后揭晓")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.switch)
        .tint(accentTint)
    }

    private var referenceImageRow: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Label("参考图（图生图 / 风格微调，可选）", systemImage: "photo.badge.plus")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    uploadError = nil
                    showReferenceImporter = true
                } label: {
                    Label(arena.referenceImage == nil ? "上传参考图" : "更换参考图",
                          systemImage: "square.and.arrow.up")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel(arena.referenceImage == nil ? "上传参考图" : "更换参考图")

                if arena.referenceImage != nil {
                    Button(role: .destructive) {
                        arena.clearReferenceImage()
                        uploadError = nil
                    } label: {
                        Label("清除", systemImage: "xmark.circle")
                            .font(.caption.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .accessibilityLabel("清除已上传的参考图")
                }
            }

            if let ref = arena.referenceImage {
                let meta = ImageGenerationClient.inspectImageMetadata(ref.data, fallbackMime: ref.mimeType)
                HStack(spacing: 10) {
                    if let img = ConversationImageView.makeImage(from: ref.data) {
                        img.resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 56, height: 56)
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(arena.referenceSourceLabel ?? ref.fileName)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                        Text("\(meta.width) × \(meta.height) · \(ref.mimeType) · \(ByteCountFormatter.string(fromByteCount: Int64(ref.data.count), countStyle: .file))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                    Text("图生图已激活")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.purple)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.purple.opacity(0.12), in: Capsule())
                }
                .padding(10)
                .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }

            if let uploadError {
                Label(uploadError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    // MARK: - 3. 提示词与并发出图触发

    private var promptAndLaunchCard: some View {
        let validation = currentValidation
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("生图提示词", systemImage: "sparkles")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("\(promptText.trimmingCharacters(in: .whitespacesAndNewlines).count) / \(ImageArenaStudioParameters.maxPromptChars)")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            TextEditor(text: $promptText)
                .font(.body)
                .frame(minHeight: 74, maxHeight: 120)
                .padding(8)
                .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .kownEraseToAnyView()
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                }
                .kownSocialTextEditorKeyboardAccessory()

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.stylePresets, id: \.title) { preset in
                        Button {
                            promptText = preset.prompt
                            validationBanner = nil
                        } label: {
                            Text(preset.title)
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 9)
                                .padding(.vertical, 5)
                                .background(Color.platformControlBackground.opacity(0.85), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            if let warning = validation.warnings.first {
                Label(warning, systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }

            if let banner = validationBanner {
                Label(banner, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            HStack(spacing: 10) {
                Button {
                    launchGeneration()
                } label: {
                    if arena.isRunning {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("并发出图中…")
                        }
                    } else {
                        Label(
                            arena.referenceImage == nil ? "多模型并发出图" : "多模型图生图微调",
                            systemImage: "sparkles"
                        )
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(accentTint)
                .disabled(arena.isRunning || !validation.isValid)

                if arena.isRunning {
                    Button(role: .destructive) {
                        arena.cancelBatch()
                    } label: {
                        Label("停止", systemImage: "stop.circle")
                    }
                    .buttonStyle(.bordered)
                }

                Spacer(minLength: 0)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    // MARK: - 4. 画廊盲测结果区

    @ViewBuilder
    private func gallerySection(embeddedInHalfPane: Bool = false) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if !arena.cardOrder.isEmpty {
                HStack {
                    Label("本轮画廊结果", systemImage: "rectangle.grid.2x2.fill")
                        .font(.subheadline.weight(.bold))
                    Spacer()
                    if !arena.activePrompt.isEmpty {
                        Text(arena.activePrompt)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                GeneratedImageComparison(
                    order: arena.cardOrder,
                    snapshot: arena.cardSnapshots,
                    imagesByProvider: [:],
                    errors: [:],
                    cardStates: arena.cardStates,
                    initialBlindMode: arena.blindModeEnabled,
                    embeddedInHalfPane: embeddedInHalfPane,
                    onRetryProvider: { pid in viewModel.retryImageArenaCard(providerID: pid) },
                    onRefineImage: { img, label in
                        _ = viewModel.refineGeneratedImage(img, sourceLabel: label)
                    }
                )
                .id("arena-live-\(arena.lastTurnID?.uuidString ?? "batch")-\(arena.blindModeEnabled)-\(arena.cardOrder.joined(separator: ","))")
            } else if let prevTurn = latestConversationImageTurn {
                Label("当前会话最近一次画廊作品", systemImage: "clock.arrow.circlepath")
                    .font(.subheadline.weight(.bold))
                GeneratedImageComparison(
                    order: prevTurn.panelOrder,
                    snapshot: prevTurn.providerSnapshot,
                    imagesByProvider: prevTurn.generatedImagesByProvider ?? [:],
                    errors: prevTurn.imageGenErrors ?? [:],
                    initialBlindMode: false,
                    embeddedInHalfPane: embeddedInHalfPane,
                    onRefineImage: { img, label in
                        _ = viewModel.refineGeneratedImage(img, sourceLabel: label)
                    }
                )
                .id("arena-prev-\(prevTurn.id.uuidString)")
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    Label("准备开启多厂商盲测对比", systemImage: "wand.and.stars")
                        .font(.subheadline.weight(.semibold))
                    Text("输入提示词或先上传参考图，点击「多模型并发出图」后，所有选定模型将并行渲染；你可以匿名盲测投票、拖拽双图拉帘对比细节，或选中任意画作继续微调。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(16)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
    }

    // MARK: - Actions

    private func launchGeneration() {
        let validation = currentValidation
        guard validation.isValid else {
            validationBanner = validation.firstErrorMessage
            return
        }
        validationBanner = nil
        viewModel.runImageArena(prompt: validation.trimmedPrompt)
    }

    private func handleReferenceImport(_ result: Result<[URL], Error>) {
        uploadError = nil
        switch result {
        case .failure(let error):
            uploadError = "读取参考图失败：\(error.localizedDescription)"
        case .success(let urls):
            guard let url = urls.first else { return }
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                guard let ref = ImageArenaStudioParameters.makeReferenceInput(data: data, fileName: url.lastPathComponent) else {
                    uploadError = ImageArenaValidationIssue.emptyReferenceImage.message
                    return
                }
                if data.count > ImageArenaStudioParameters.maxReferenceBytes {
                    uploadError = ImageArenaValidationIssue.referenceImageTooLarge(
                        maxBytes: ImageArenaStudioParameters.maxReferenceBytes
                    ).message
                    return
                }
                arena.referenceImage = ref
                arena.referenceSourceLabel = url.lastPathComponent
            } catch {
                uploadError = "无法读取图片文件：\(error.localizedDescription)"
            }
        }
    }
}
