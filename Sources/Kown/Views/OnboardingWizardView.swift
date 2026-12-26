import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// 智能识别粘贴的 API Key 前缀/格式，自动匹配厂商、Base URL 与推荐默认模型。
enum APIKeySmartDetector {

    enum Confidence: String, Equatable, Sendable {
        case exactPrefix
        case patternMatch
        case ambiguousOpenAICompatible
        case unknown
    }

    struct ProviderCandidate: Identifiable, Equatable, Sendable {
        var id: String
        var displayName: String
        var kind: ProviderKind
        var vendor: String?
        var baseURL: String
        var defaultModel: String
        var note: String
    }

    struct DetectionResult: Equatable, Sendable {
        var matched: ProviderCandidate
        var confidence: Confidence
        var reason: String
        /// 当 Key 前缀可能属于多家 OpenAI 兼容厂商（如 `sk-`）时，提供一键切换候选列表。
        var alternatives: [ProviderCandidate]
    }

    // MARK: - 厂商候选目录

    static let openAICandidate = ProviderCandidate(
        id: "openai",
        displayName: "OpenAI GPT-4o",
        kind: .openAICompatible,
        vendor: "openai",
        baseURL: "https://api.openai.com/v1",
        defaultModel: "gpt-4o",
        note: "官方 OpenAI 接口"
    )

    static let anthropicCandidate = ProviderCandidate(
        id: "anthropic",
        displayName: "Anthropic Claude",
        kind: .anthropic,
        vendor: nil,
        baseURL: "https://api.anthropic.com/v1",
        defaultModel: "claude-sonnet-4-6",
        note: "Anthropic 官方 Claude 接口"
    )

    static let geminiCandidate = ProviderCandidate(
        id: "gemini",
        displayName: "Google Gemini",
        kind: .gemini,
        vendor: nil,
        baseURL: "https://generativelanguage.googleapis.com/v1beta",
        defaultModel: "gemini-2.5-pro",
        note: "Google AI Studio Gemini 接口"
    )

    static let openRouterCandidate = ProviderCandidate(
        id: "openrouter",
        displayName: "OpenRouter",
        kind: .openAICompatible,
        vendor: "openrouter",
        baseURL: "https://openrouter.ai/api/v1",
        defaultModel: "openai/gpt-4o",
        note: "OpenRouter 多模型聚合网关"
    )

    static let deepSeekCandidate = ProviderCandidate(
        id: "deepseek",
        displayName: "DeepSeek V4 Flash",
        kind: .openAICompatible,
        vendor: "deepseek",
        baseURL: "https://api.deepseek.com/v1",
        defaultModel: "deepseek-v4-flash",
        note: "国内直连 · 高性价比"
    )

    static let glmCandidate = ProviderCandidate(
        id: "glm",
        displayName: "智谱 GLM-4.7",
        kind: .openAICompatible,
        vendor: "glm",
        baseURL: "https://open.bigmodel.cn/api/paas/v4",
        defaultModel: "glm-4.7",
        note: "国内直连 · 智谱清言开放平台"
    )

    static let kimiCandidate = ProviderCandidate(
        id: "kimi",
        displayName: "Moonshot Kimi K2.6",
        kind: .openAICompatible,
        vendor: "kimi",
        baseURL: "https://api.moonshot.cn/v1",
        defaultModel: "kimi-k2.6",
        note: "国内直连 · 月之暗面"
    )

    static let qwenCandidate = ProviderCandidate(
        id: "qwen",
        displayName: "通义 Qwen3.7 Max",
        kind: .openAICompatible,
        vendor: "qwen",
        baseURL: "https://dashscope.aliyuncs.com/compatible-mode/v1",
        defaultModel: "qwen3.7-max",
        note: "国内直连 · 阿里云百炼"
    )

    static let siliconFlowCandidate = ProviderCandidate(
        id: "siliconflow",
        displayName: "硅基流动 SiliconFlow",
        kind: .openAICompatible,
        vendor: "siliconflow",
        baseURL: "https://api.siliconflow.cn/v1",
        defaultModel: "deepseek-ai/DeepSeek-V3",
        note: "国内直连 · 开源模型托管"
    )

    static let groqCandidate = ProviderCandidate(
        id: "groq",
        displayName: "Groq",
        kind: .openAICompatible,
        vendor: "groq",
        baseURL: "https://api.groq.com/openai/v1",
        defaultModel: "llama-3.3-70b-versatile",
        note: "极速推理网关"
    )

    static let xaiCandidate = ProviderCandidate(
        id: "xai",
        displayName: "xAI Grok",
        kind: .openAICompatible,
        vendor: "xai",
        baseURL: "https://api.x.ai/v1",
        defaultModel: "grok-3",
        note: "xAI 官方接口"
    )

    static let genericSKAlternatives: [ProviderCandidate] = [
        openAICandidate,
        deepSeekCandidate,
        qwenCandidate,
        kimiCandidate,
        siliconFlowCandidate,
        glmCandidate
    ]

    // MARK: - 识别主逻辑

    /// 根据 API Key 前缀与结构特征识别对应厂商。空字符串返回 `nil`。
    static func detect(apiKey rawKey: String) -> DetectionResult? {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { return nil }

        // 1) Anthropic: sk-ant-...
        if key.hasPrefix("sk-ant-") {
            return DetectionResult(
                matched: anthropicCandidate,
                confidence: .exactPrefix,
                reason: "检测到 sk-ant- 前缀，已匹配 Anthropic Claude",
                alternatives: []
            )
        }

        // 2) Google Gemini: AIza...
        if key.hasPrefix("AIza") {
            return DetectionResult(
                matched: geminiCandidate,
                confidence: .exactPrefix,
                reason: "检测到 AIza 前缀，已匹配 Google Gemini",
                alternatives: []
            )
        }

        // 3) OpenRouter: sk-or-...
        if key.hasPrefix("sk-or-") {
            return DetectionResult(
                matched: openRouterCandidate,
                confidence: .exactPrefix,
                reason: "检测到 sk-or- 前缀，已匹配 OpenRouter 聚合网关",
                alternatives: [openAICandidate, deepSeekCandidate]
            )
        }

        // 4) OpenAI 新版项目/服务账号密钥: sk-proj- / sk-svcacct-
        if key.hasPrefix("sk-proj-") || key.hasPrefix("sk-svcacct-") {
            return DetectionResult(
                matched: openAICandidate,
                confidence: .exactPrefix,
                reason: "检测到 \(key.hasPrefix("sk-proj-") ? "sk-proj-" : "sk-svcacct-") 前缀，已匹配 OpenAI",
                alternatives: [openRouterCandidate]
            )
        }

        // 5) Groq: gsk_...
        if key.hasPrefix("gsk_") {
            return DetectionResult(
                matched: groqCandidate,
                confidence: .exactPrefix,
                reason: "检测到 gsk_ 前缀，已匹配 Groq",
                alternatives: [openAICandidate]
            )
        }

        // 6) xAI: xai-...
        if key.hasPrefix("xai-") {
            return DetectionResult(
                matched: xaiCandidate,
                confidence: .exactPrefix,
                reason: "检测到 xai- 前缀，已匹配 xAI Grok",
                alternatives: [openAICandidate]
            )
        }

        // 7) 智谱 GLM 特征：<hex>.<secret>（无空格，左侧 >= 16 位十六进制，右侧 >= 8 位）
        if isZhipuGLMKey(key) {
            return DetectionResult(
                matched: glmCandidate,
                confidence: .patternMatch,
                reason: "检测到「32位十六进制.密钥段」格式，已匹配智谱 GLM",
                alternatives: [deepSeekCandidate, qwenCandidate, kimiCandidate]
            )
        }

        // 8) 通用 sk- 前缀：区分 32 位十六进制（常见 DeepSeek / 百炼）与通用 OpenAI
        if key.hasPrefix("sk-") {
            let suffix = String(key.dropFirst(3))
            if suffix.count == 32 && suffix.allSatisfy({ $0.isHexDigit }) {
                return DetectionResult(
                    matched: deepSeekCandidate,
                    confidence: .ambiguousOpenAICompatible,
                    reason: "检测到 sk- + 32 位十六进制密钥，优先匹配 DeepSeek（可一键切换通义 / OpenAI / Kimi）",
                    alternatives: genericSKAlternatives
                )
            }
            return DetectionResult(
                matched: openAICandidate,
                confidence: .ambiguousOpenAICompatible,
                reason: "检测到 sk- 前缀，默认匹配 OpenAI（也支持一键切换 DeepSeek / 通义 / Kimi / 硅基流动）",
                alternatives: genericSKAlternatives
            )
        }

        // 9) 其他格式：回退通用 OpenAI 兼容并允许手动选择国内厂商
        return DetectionResult(
            matched: openAICandidate,
            confidence: .unknown,
            reason: "未命中固定前缀，可在下方点选厂商预设或自定义 Base URL",
            alternatives: genericSKAlternatives
        )
    }

    private static func isZhipuGLMKey(_ key: String) -> Bool {
        guard !key.contains(" ") else { return false }
        let parts = key.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return false }
        let left = parts[0]
        let right = parts[1]
        guard left.count >= 16, right.count >= 8 else { return false }
        return left.allSatisfy { $0.isHexDigit }
            && right.allSatisfy { $0.isLetter || $0.isNumber || $0 == "_" || $0 == "-" }
    }
}

/// 60 秒智能粘贴 Key 冷启动向导：
/// 粘贴一把 API Key 自动识别厂商、预填 Base URL、保存密钥、测试连通并启用模型；
/// 若本机支持 Apple 端侧模型，还提供一键零密钥启用选项。
struct OnboardingWizardView: View {
    var viewModel: AppViewModel? = nil
    var onOpenSettings: (() -> Void)? = nil
    var onCompleted: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss

    @State private var apiKeyInput: String = ""
    @State private var selectedCandidate: APIKeySmartDetector.ProviderCandidate = APIKeySmartDetector.openAICandidate
    @State private var customDisplayName: String = APIKeySmartDetector.openAICandidate.displayName
    @State private var customBaseURL: String = APIKeySmartDetector.openAICandidate.baseURL
    @State private var customModel: String = APIKeySmartDetector.openAICandidate.defaultModel
    @State private var isTesting = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var completedSuccessfully = false
    @State private var showStorePreviewStage = false
    @State private var openStageInStoreMode = false

    private let tint = Color(red: 0.10, green: 0.66, blue: 0.56)

    private var detection: APIKeySmartDetector.DetectionResult? {
        APIKeySmartDetector.detect(apiKey: apiKeyInput)
    }

    private var appleFMNotice: String? {
        AppleFMClient.availabilityNotice
    }

    private var isAppleFMAvailable: Bool {
        appleFMNotice == nil
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    StageGlanceMiniPreviewCard(
                        slide: .primary,
                        compact: true,
                        onOpenFullStage: {
                            openStageInStoreMode = false
                            showStorePreviewStage = true
                        },
                        onOpenStoreExport: {
                            openStageInStoreMode = true
                            showStorePreviewStage = true
                        }
                    )
                    heroBanner
                    apiKeyInputCard
                    if detection != nil {
                        detectedConfigCard
                    } else {
                        quickVendorPickerCard
                    }
                    appleOnDeviceCard
                    feedbackSection
                    actionFooter
                }
                .padding(20)
                .frame(maxWidth: 680, alignment: .leading)
                .frame(maxWidth: .infinity)
            }
            .background(Color.platformWindowBackground)
            .navigationTitle("60 秒快速配置")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                if let onOpenSettings {
                    ToolbarItem(placement: .automatic) {
                        Button("完整设置") {
                            dismiss()
                            onOpenSettings()
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
        #endif
        .onChange(of: apiKeyInput) { _, newValue in
            if let result = APIKeySmartDetector.detect(apiKey: newValue) {
                applyCandidate(result.matched)
            }
        }
        .sheet(isPresented: $showStorePreviewStage) {
            StorePreviewStageView(
                initialStoreMode: openStageInStoreMode,
                onAskQuestion: { question in
                    launchStageQuestion(question)
                }
            )
        }
    }

    private var heroBanner: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(LinearGradient(colors: [tint, Color.blue.opacity(0.75)], startPoint: .topLeading, endPoint: .bottomTrailing))
                Image(systemName: "bolt.shield.fill")
                    .font(.system(size: 22, weight: .bold))
                    .foregroundStyle(.white)
            }
            .frame(width: 50, height: 50)

            VStack(alignment: .leading, spacing: 4) {
                Text("粘贴一把 API Key，自动完成配置")
                    .font(.headline.weight(.bold))
                Text("自动识别 Anthropic、Gemini、OpenRouter、OpenAI、DeepSeek、智谱 GLM、Kimi、通义等厂商，一键保存密钥、连通测试并启用。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        }
    }

    private var apiKeyInputCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("第 1 步 · 粘贴 API Key", systemImage: "key.fill")
                    .font(.subheadline.weight(.bold))
                    .foregroundStyle(tint)
                Spacer()
                Button {
                    pasteFromClipboard()
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }

            SecureField("支持 sk-ant- / AIza / sk-or- / sk- / 智谱密钥…", text: $apiKeyInput)
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif

            if let det = detection {
                HStack(spacing: 8) {
                    Image(systemName: det.confidence == .exactPrefix ? "checkmark.seal.fill" : "sparkles")
                        .foregroundStyle(det.confidence == .exactPrefix ? .green : tint)
                    Text(det.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text("密钥仅保存在本机安全存储（Keychain / 本地密钥库），不会上传或写入 iCloud。")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    private var detectedConfigCard: some View {
        let alternatives = detection?.alternatives ?? []
        return VStack(alignment: .leading, spacing: 12) {
            Label("第 2 步 · 确认自动匹配的厂商参数", systemImage: "slider.horizontal.3")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)

            if !alternatives.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("一键切换兼容厂商")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                        ForEach(alternatives) { candidate in
                            let selected = selectedCandidate.id == candidate.id
                            Button {
                                applyCandidate(candidate)
                            } label: {
                                Text(candidate.displayName)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(selected ? .white : .primary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(selected ? tint : Color.platformControlBackground.opacity(0.72), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                labeledField("显示名称", text: $customDisplayName)
                labeledField("Base URL", text: $customBaseURL)
                labeledField("默认模型", text: $customModel)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        }
    }

    private var quickVendorPickerCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("支持的常见密钥前缀")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            WrappingHStack(horizontalSpacing: 8, verticalSpacing: 8) {
                prefixChip("sk-ant- → Anthropic")
                prefixChip("AIza → Gemini")
                prefixChip("sk-or- → OpenRouter")
                prefixChip("sk- → OpenAI / DeepSeek / 通义 / Kimi")
                prefixChip("hex.secret → 智谱 GLM")
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func prefixChip(_ text: String) -> some View {
        Text(text)
            .font(.caption2.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color.platformControlBackground.opacity(0.8), in: Capsule())
    }

    private var appleOnDeviceCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "cpu.fill")
                    .font(.title3.weight(.bold))
                    .foregroundStyle(isAppleFMAvailable ? Color.purple : .secondary)
                    .frame(width: 34, height: 34)
                    .background((isAppleFMAvailable ? Color.purple : Color.secondary).opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                VStack(alignment: .leading, spacing: 2) {
                    Text("Apple 端侧模型 · 零密钥启用")
                        .font(.subheadline.weight(.bold))
                    Text(appleFMNotice ?? "当前设备已就绪，免 API Key、零成本、全离线即可直接开聊。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Spacer(minLength: 8)

                if isAppleFMAvailable {
                    Button("一键启用") {
                        enableAppleFM()
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .controlSize(.small)
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder((isAppleFMAvailable ? Color.purple : Color.secondary).opacity(0.20), lineWidth: 1)
        }
    }

    @ViewBuilder
    private var feedbackSection: some View {
        if let err = errorMessage {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        if let ok = statusMessage {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(.green)
                Text(ok)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var actionFooter: some View {
        HStack(spacing: 12) {
            if completedSuccessfully {
                Button {
                    onCompleted?()
                    dismiss()
                } label: {
                    Label("立即开始对话", systemImage: "arrow.right.circle.fill")
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
            } else {
                Button {
                    saveTestAndEnable()
                } label: {
                    HStack(spacing: 8) {
                        if isTesting {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: "checkmark.shield.fill")
                        }
                        Text(isTesting ? "正在连通测试并启用…" : "保存密钥、连通测试并启用")
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .disabled(isTesting || apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
    }

    private func labeledField(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
        }
    }

    // MARK: - Actions

    private func applyCandidate(_ candidate: APIKeySmartDetector.ProviderCandidate) {
        selectedCandidate = candidate
        customDisplayName = candidate.displayName
        customBaseURL = candidate.baseURL
        customModel = candidate.defaultModel
    }

    private func pasteFromClipboard() {
        #if os(macOS)
        if let str = NSPasteboard.general.string(forType: .string) {
            apiKeyInput = str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #else
        if let str = UIPasteboard.general.string {
            apiKeyInput = str.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        #endif
    }

    private func upsertProvider(config: ProviderConfig) -> ProviderConfig {
        if let vm = viewModel {
            if let idx = vm.providers.firstIndex(where: {
                $0.kind == config.kind && ($0.vendor == config.vendor || $0.baseURL == config.baseURL)
            }) {
                vm.providers[idx].displayName = config.displayName
                vm.providers[idx].baseURL = config.baseURL
                vm.providers[idx].model = config.model
                vm.providers[idx].vendor = config.vendor
                vm.providers[idx].enabled = true
                if !vm.providers.contains(where: \.isChair) {
                    vm.providers[idx].isChair = true
                }
                vm.saveProviders()
                return vm.providers[idx]
            } else {
                var added = config
                added.enabled = true
                if !vm.providers.contains(where: \.isChair) {
                    added.isChair = true
                }
                vm.providers.append(added)
                vm.saveProviders()
                return added
            }
        } else {
            var stored = ProviderConfigStore.load()
            if let idx = stored.firstIndex(where: {
                $0.kind == config.kind && ($0.vendor == config.vendor || $0.baseURL == config.baseURL)
            }) {
                stored[idx].displayName = config.displayName
                stored[idx].baseURL = config.baseURL
                stored[idx].model = config.model
                stored[idx].vendor = config.vendor
                stored[idx].enabled = true
                ProviderConfigStore.save(stored)
                return stored[idx]
            } else {
                var added = config
                added.enabled = true
                stored.append(added)
                ProviderConfigStore.save(stored)
                return added
            }
        }
    }

    private func saveTestAndEnable() {
        let trimmedKey = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedKey.isEmpty else { return }

        errorMessage = nil
        statusMessage = nil
        isTesting = true

        let draft = ProviderConfig(
            displayName: customDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? selectedCandidate.displayName
                : customDisplayName.trimmingCharacters(in: .whitespacesAndNewlines),
            kind: selectedCandidate.kind,
            baseURL: customBaseURL.trimmingCharacters(in: .whitespacesAndNewlines),
            model: customModel.trimmingCharacters(in: .whitespacesAndNewlines),
            enabled: true,
            vendor: selectedCandidate.vendor
        )

        let savedConfig = upsertProvider(config: draft)

        do {
            try KeychainStore.save(id: savedConfig.id, apiKey: trimmedKey)
        } catch {
            isTesting = false
            errorMessage = "保存密钥失败：\(error.localizedDescription)"
            return
        }

        Task { @MainActor in
            do {
                let sample = try await AppViewModel.testProvider(config: savedConfig, apiKey: trimmedKey)
                let preview = sample.trimmingCharacters(in: .whitespacesAndNewlines)
                statusMessage = "已启用「\(savedConfig.displayName)」并通过连通测试" + (preview.isEmpty ? "" : "（响应：\(String(preview.prefix(40)))）")
                completedSuccessfully = true
            } catch {
                errorMessage = "密钥已保存并启用「\(savedConfig.displayName)」，但连通测试返回错误：\(error.localizedDescription)。你可核对模型名或 Base URL 后重试。"
            }
            isTesting = false
        }
    }

    private func enableAppleFM() {
        errorMessage = nil
        let appleConfig = ProviderConfig(
            displayName: "Apple 本地模型",
            kind: .appleFM,
            enabled: true
        )
        let saved = upsertProvider(config: appleConfig)
        statusMessage = "已零密钥启用「\(saved.displayName)」，离线即可立即对话！"
        completedSuccessfully = true
    }

    private func launchStageQuestion(_ question: String) {
        if let vm = viewModel {
            vm.newConversation(mode: .council)
            vm.prompt = question
            if vm.providers.contains(where: \.enabled) {
                vm.send()
            }
        }
        onCompleted?()
        dismiss()
    }
}
