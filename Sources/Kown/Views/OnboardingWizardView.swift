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

/// 60 秒快配向导的跨视图状态同步与模型合并策略（纯逻辑 + 落盘封装，便于单元测试）。
enum OnboardingProviderSupport {
    /// 快配成功保存模型后发送的全局通知，供空状态页与模型快捷条及时刷新。
    static let providersDidQuickConfigureNotification = Notification.Name("kown.providersDidQuickConfigure")

    /// 多模型议会推荐凑齐的阶梯目标数（0 → 1 → 4）。
    static let recommendedCouncilTargetCount = 4

    /// 将快配模型合并进模型列表：
    /// - 同 `kind` 且 (`vendor` 相同或 `baseURL` 相同) 时原地更新并置 `enabled = true`；
    /// - 否则追加新配置并置 `enabled = true`；
    /// - 若列表中尚无任何 `isChair` 模型，自动将本次配置设为 `isChair = true`。
    @discardableResult
    static func merge(config: ProviderConfig, into list: inout [ProviderConfig]) -> ProviderConfig {
        if let idx = list.firstIndex(where: {
            $0.kind == config.kind && ($0.vendor == config.vendor || $0.baseURL == config.baseURL)
        }) {
            list[idx].displayName = config.displayName
            list[idx].baseURL = config.baseURL
            list[idx].model = config.model
            list[idx].vendor = config.vendor
            list[idx].enabled = true
            if !list.contains(where: \.isChair) {
                list[idx].isChair = true
            }
            return list[idx]
        } else {
            var added = config
            added.enabled = true
            if !list.contains(where: \.isChair) {
                added.isChair = true
            }
            list.append(added)
            return added
        }
    }

    /// 无 `viewModel` 时的落盘分支：合并配置、自动补齐 `isChair`、持久化并广播通知。
    @MainActor
    @discardableResult
    static func upsertIntoStore(
        config: ProviderConfig,
        load: () -> [ProviderConfig] = { ProviderConfigStore.load() },
        save: ([ProviderConfig]) -> Void = { ProviderConfigStore.save($0) },
        postNotification: (Notification.Name) -> Void = { NotificationCenter.default.post(name: $0, object: nil) }
    ) -> ProviderConfig {
        var stored = load()
        let saved = merge(config: config, into: &stored)
        save(stored)
        postNotification(providersDidQuickConfigureNotification)
        return saved
    }

    /// 0 → 1 → 4 阶梯进度标签（例如 `1/4 已就绪`）。
    static func readinessProgressText(
        enabledCount: Int,
        target: Int = recommendedCouncilTargetCount
    ) -> String {
        let clampedTarget = max(1, target)
        let clampedCount = max(0, min(enabledCount, clampedTarget))
        return "\(clampedCount)/\(clampedTarget) 已就绪"
    }

    /// 按当前已启用模型数返回阶梯引导提示文案。
    static func readinessMilestoneHint(enabledCount: Int) -> String {
        switch enabledCount {
        case ...0:
            return "粘贴第 1 把 Key 即可立即单聊；凑齐 2~4 家可解锁多模型议会与辩论"
        case 1:
            return "已可立即单聊！再添加 1~3 家即可解锁多模型议会、对比与辩论"
        case 2...3:
            return "已解锁多模型对比与议会！可继续补齐至 4 家获得完整四模型视角"
        default:
            return "4 家多模型阵容已就绪，可直接开启完整四模型协同决策"
        }
    }
}

/// 预览舞台「一键提问」的模式与发送策略（供视图与单测共用）。
enum OnboardingStageLaunchPolicy {
    struct Plan: Equatable, Sendable {
        let mode: ConversationMode
        let sendsImmediately: Bool
    }

    /// - 0 个已启用模型：仍新建议会会话并只填入草稿，不发送（等用户配好模型）；
    /// - 1 个：`.direct` 单模型直答（议会至少要 2 个模型才有意义）；
    /// - ≥ 2 个：`.council` 多模型议会。
    static func plan(enabledProvidersCount: Int) -> Plan {
        if enabledProvidersCount >= 2 {
            return Plan(mode: .council, sendsImmediately: true)
        }
        if enabledProvidersCount == 1 {
            return Plan(mode: .direct, sendsImmediately: true)
        }
        return Plan(mode: .council, sendsImmediately: false)
    }
}

/// 60 秒快配向导的 API Key 输入净化校验与首问快捷模板（纯逻辑，双端可测）。
enum OnboardingKeyValidationPolicy {
    struct NormalizedInput: Equatable, Sendable {
        let cleanedKey: String
        let strippedBearer: Bool
        let warningMessage: String?
        let canSubmit: Bool
    }

    /// 冷启动完成后的 1 拍首问推荐（让用户从配好 Key 到收到第一条 AI 回答仅需一次轻点）。
    static let quickStarterPrompts: [String] = [
        "对比 SQLite 和 PostgreSQL 在独立项目里的取舍",
        "帮我把一个新想法拆成 3 步可执行计划",
        "用通俗类比讲清楚 Swift 的 async/await"
    ]

    /// 自动去除首尾空白/换行与误粘贴的 `Bearer ` 前缀，并对空格污染或过短密钥给出温和提醒。
    static func normalize(_ raw: String) -> NormalizedInput {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = trimmed.lowercased()
        let strippedBearer = lower.hasPrefix("bearer ")
        let cleaned = strippedBearer
            ? String(trimmed.dropFirst(7)).trimmingCharacters(in: .whitespacesAndNewlines)
            : trimmed

        guard !cleaned.isEmpty else {
            return NormalizedInput(cleanedKey: "", strippedBearer: false, warningMessage: nil, canSubmit: false)
        }
        if cleaned.contains(where: \.isWhitespace) {
            return NormalizedInput(
                cleanedKey: cleaned,
                strippedBearer: strippedBearer,
                warningMessage: "密钥中似乎包含多余空格或换行，请检查是否误粘贴了说明文字",
                canSubmit: false
            )
        }
        if cleaned.count < 8 {
            return NormalizedInput(
                cleanedKey: cleaned,
                strippedBearer: strippedBearer,
                warningMessage: "密钥长度偏短（\(cleaned.count) 位），请确认已复制完整 API Key",
                canSubmit: true
            )
        }
        let notice = strippedBearer ? "已自动去除开头的 Bearer 前缀，可直接测试连通" : nil
        return NormalizedInput(
            cleanedKey: cleaned,
            strippedBearer: strippedBearer,
            warningMessage: notice,
            canSubmit: true
        )
    }
}

/// iOS Sheet 跨弹窗安全衔接调度器：先关闭当前 Sheet，待转场动画完成后再执行后续弹窗跳转，防止冲突被系统吞掉。
@MainActor
enum SheetTransitionCoordinator {
    static let dismissFollowUpDelay: TimeInterval = 0.35

    /// 仅在 MainActor 上存取待执行回调，避免非 Sendable 的 SwiftUI 回调跨并发域传递。
    private static var pendingFollowUps: [UUID: () -> Void] = [:]

    static func dismissThenRun(
        delay: TimeInterval = dismissFollowUpDelay,
        dismiss: () -> Void,
        followUp: @escaping () -> Void
    ) {
        dismiss()
        let token = UUID()
        pendingFollowUps[token] = followUp
        DispatchQueue.main.asyncAfter(deadline: .now() + max(0, delay)) {
            MainActor.assumeIsolated {
                pendingFollowUps.removeValue(forKey: token)?()
            }
        }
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
    @Environment(\.colorScheme) private var colorScheme

    @State private var apiKeyInput: String = ""
    @State private var revealApiKey: Bool = false
    @State private var manualVendorSelected: Bool = false
    @State private var selectedCandidate: APIKeySmartDetector.ProviderCandidate = APIKeySmartDetector.openAICandidate
    @State private var customDisplayName: String = APIKeySmartDetector.openAICandidate.displayName
    @State private var customBaseURL: String = APIKeySmartDetector.openAICandidate.baseURL
    @State private var customModel: String = APIKeySmartDetector.openAICandidate.defaultModel
    @State private var isTesting = false
    @State private var statusMessage: String?
    @State private var errorMessage: String?
    @State private var completedSuccessfully = false
    @State private var configuredEnabledCount: Int = 0
    @State private var showStorePreviewStage = false
    @State private var openStageInStoreMode = false
    /// 预览舞台里点的提问：等舞台 Sheet 完全退场后再新建会话并发送，避免叠层动画中途切会话。
    @State private var pendingStageQuestion: String?

    private var tint: Color { KownSemanticContrast.councilTealForeground(for: colorScheme) }
    private var positiveColor: Color { KownSemanticContrast.positiveGreenForeground(for: colorScheme) }
    private var warningColor: Color { KownSemanticContrast.warningOrangeForeground(for: colorScheme) }

    private var normalizedKey: OnboardingKeyValidationPolicy.NormalizedInput {
        OnboardingKeyValidationPolicy.normalize(apiKeyInput)
    }

    private var detection: APIKeySmartDetector.DetectionResult? {
        APIKeySmartDetector.detect(apiKey: normalizedKey.cleanedKey)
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
                    #if os(iOS)
                    .avoidsStatusColumnTopBand()
                    #endif
                    heroBanner
                    apiKeyInputCard
                    if detection != nil || manualVendorSelected {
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
            #if os(iOS)
            .reclaimsStatusColumnBelowTopBand(topBandHeight: 96)
            #endif
            .background(Color.platformWindowBackground.ignoresSafeArea())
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
                            SheetTransitionCoordinator.dismissThenRun(
                                dismiss: { dismiss() },
                                followUp: onOpenSettings
                            )
                        }
                    }
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 560, minHeight: 560)
        #endif
        .onAppear {
            refreshEnabledProvidersCount()
        }
        .onChange(of: apiKeyInput) { _, newValue in
            let norm = OnboardingKeyValidationPolicy.normalize(newValue)
            if let result = APIKeySmartDetector.detect(apiKey: norm.cleanedKey) {
                applyCandidate(result.matched)
            }
        }
        .sheet(isPresented: $showStorePreviewStage, onDismiss: {
            flushPendingStageQuestion()
        }) {
            StorePreviewStageView(
                initialStoreMode: openStageInStoreMode,
                onAskQuestion: { question in
                    launchStageQuestion(question)
                }
            )
            #if os(iOS)
            .presentationDetents([.large])
            .presentationSizing(.page)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(28)
            .presentationBackground(.regularMaterial)
            .presentationContentInteraction(.scrolls)
            #endif
        }
        .kownEraseToAnyView()
    }

    private var heroBanner: some View {
        let targetCount = OnboardingProviderSupport.recommendedCouncilTargetCount
        let progressText = OnboardingProviderSupport.readinessProgressText(
            enabledCount: configuredEnabledCount,
            target: targetCount
        )
        let milestoneHint = OnboardingProviderSupport.readinessMilestoneHint(
            enabledCount: configuredEnabledCount
        )

        return VStack(alignment: .leading, spacing: 12) {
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

            // 0 → 1 → 4 模型阶梯进度条
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) {
                    Label(progressText, systemImage: configuredEnabledCount >= 2 ? "checkmark.seal.fill" : "sparkles")
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(configuredEnabledCount >= 2 ? positiveColor : tint)
                    Spacer(minLength: 8)
                    HStack(spacing: 4) {
                        ForEach(0..<targetCount, id: \.self) { index in
                            Capsule(style: .continuous)
                                .fill(index < configuredEnabledCount ? (configuredEnabledCount >= 2 ? Color.green : tint) : Color.primary.opacity(0.12))
                                .frame(width: 22, height: 5)
                        }
                    }
                    .accessibilityHidden(true)
                }
                Text(milestoneHint)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 8)
            .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .accessibilityElement(children: .combine)
            .accessibilityLabel("多模型配置进度")
            .accessibilityValue("\(progressText)，\(milestoneHint)")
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
                        .frame(minHeight: TapTarget.chipHeight)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .accessibilityLabel("从剪贴板粘贴 API Key")
            }

            HStack(spacing: 8) {
                Group {
                    if revealApiKey {
                        TextField("支持 sk-ant- / AIza / sk-or- / sk- / 智谱密钥…", text: $apiKeyInput)
                    } else {
                        SecureField("支持 sk-ant- / AIza / sk-or- / sk- / 智谱密钥…", text: $apiKeyInput)
                    }
                }
                .textFieldStyle(.roundedBorder)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                #endif
                .accessibilityLabel("API Key 输入框")
                .accessibilityHint("粘贴或输入厂商 API Key，系统将自动识别厂商与默认模型")

                if !apiKeyInput.isEmpty {
                    Button {
                        apiKeyInput = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .frame(
                                width: iPhoneDuoChromeMetrics.findControlButtonSide,
                                height: iPhoneDuoChromeMetrics.findControlButtonSide
                            )
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空 API Key 输入")
                }

                Button {
                    revealApiKey.toggle()
                } label: {
                    Image(systemName: revealApiKey ? "eye.slash" : "eye")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .frame(
                            width: iPhoneDuoChromeMetrics.findControlButtonSide,
                            height: iPhoneDuoChromeMetrics.findControlButtonSide
                        )
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(revealApiKey ? "隐藏密钥明文" : "显示密钥明文")
            }

            if let warn = normalizedKey.warningMessage {
                HStack(spacing: 6) {
                    Image(systemName: normalizedKey.canSubmit ? "info.circle.fill" : "exclamationmark.triangle.fill")
                        .foregroundStyle(warningColor)
                    Text(warn)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(warningColor)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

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
                                    .padding(.horizontal, 11)
                                    .padding(.vertical, 6)
                                    .frame(minHeight: TapTarget.chipHeight)
                                    .background(selected ? tint : Color.platformControlBackground.opacity(0.72), in: Capsule())
                                    .contentShape(Capsule())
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
        let quickPresets: [(label: String, candidate: APIKeySmartDetector.ProviderCandidate)] = [
            ("sk-ant- · Anthropic", APIKeySmartDetector.anthropicCandidate),
            ("AIza · Gemini", APIKeySmartDetector.geminiCandidate),
            ("sk-or- · OpenRouter", APIKeySmartDetector.openRouterCandidate),
            ("sk- · DeepSeek", APIKeySmartDetector.deepSeekCandidate),
            ("sk- · OpenAI", APIKeySmartDetector.openAICandidate),
            ("hex.secret · 智谱 GLM", APIKeySmartDetector.glmCandidate)
        ]
        return VStack(alignment: .leading, spacing: 10) {
            Text("也可先点选常用厂商预设，再粘贴对应密钥")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            WrappingHStack(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach(quickPresets, id: \.candidate.id) { item in
                    Button {
                        applyCandidate(item.candidate)
                        manualVendorSelected = true
                    } label: {
                        Text(item.label)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            #if os(iOS)
                            .frame(minHeight: 44)
                            #endif
                            .background(Color.platformControlBackground.opacity(0.85), in: Capsule())
                            .overlay {
                                Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 1)
                            }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("预选厂商：\(item.candidate.displayName)")
                    .accessibilityHint("预填 \(item.candidate.displayName) 的接口地址与推荐模型")
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private var appleOnDeviceCard: some View {
        let headerBlock = HStack(spacing: 10) {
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
        }

        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    headerBlock
                    Spacer(minLength: 8)
                    if isAppleFMAvailable {
                        appleFMEnableButton
                    }
                }
                VStack(alignment: .leading, spacing: 10) {
                    headerBlock
                    if isAppleFMAvailable {
                        appleFMEnableButton
                    }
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

    private var appleFMEnableButton: some View {
        Button {
            enableAppleFM()
        } label: {
            Text("一键启用")
                .font(.caption.weight(.bold))
                .frame(minHeight: TapTarget.chipHeight)
        }
        .buttonStyle(.borderedProminent)
        .tint(.purple)
        .controlSize(.small)
        .accessibilityLabel("一键启用 Apple 端侧模型")
    }

    @ViewBuilder
    private var feedbackSection: some View {
        if let err = errorMessage {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(warningColor)
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(warningColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        if let ok = statusMessage {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(positiveColor)
                Text(ok)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(positiveColor.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var actionFooter: some View {
        VStack(spacing: 10) {
            if completedSuccessfully {
                let progressText = OnboardingProviderSupport.readinessProgressText(enabledCount: configuredEnabledCount)
                let addMoreTitle = configuredEnabledCount < OnboardingProviderSupport.recommendedCouncilTargetCount
                    ? "+ 继续添加下一家模型（凑齐 2~4 家解锁多模型议会）"
                    : "+ 继续添加下一家模型"

                Button {
                    onCompleted?()
                    dismiss()
                } label: {
                    HStack(spacing: 8) {
                        Label("立即开始对话", systemImage: "arrow.right.circle.fill")
                        Text(progressText)
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2)
                            .background(Color.white.opacity(0.22), in: Capsule())
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 6)
                    #if os(iOS)
                    .frame(minHeight: 44)
                    #endif
                }
                .buttonStyle(.borderedProminent)
                .tint(.green)
                .accessibilityHint("关闭配置向导并返回对话页")

                if viewModel != nil {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("或直接一拍发出首问")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(OnboardingKeyValidationPolicy.quickStarterPrompts, id: \.self) { prompt in
                                    Button {
                                        launchStageQuestion(prompt)
                                    } label: {
                                        HStack(spacing: 5) {
                                            Image(systemName: "sparkles")
                                                .font(.caption2.weight(.bold))
                                                .foregroundStyle(tint)
                                            Text(prompt)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(.primary)
                                                .lineLimit(1)
                                        }
                                        .padding(.horizontal, 10)
                                        .padding(.vertical, 7)
                                        #if os(iOS)
                                        .frame(minHeight: 44)
                                        #endif
                                        .background(tint.opacity(0.10), in: Capsule())
                                        .overlay {
                                            Capsule().strokeBorder(tint.opacity(0.22), lineWidth: 1)
                                        }
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("发送推荐首问：\(prompt)")
                                    .accessibilityHint("关闭向导并立即向已启用模型提问")
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }

                Button {
                    prepareForNextProvider()
                } label: {
                    Label(addMoreTitle, systemImage: "plus.circle.fill")
                        .font(.caption.weight(.bold))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        #if os(iOS)
                        .frame(minHeight: 44)
                        #endif
                }
                .buttonStyle(.bordered)
                .tint(tint)
                .accessibilityIdentifier("kown.onboarding.addAnotherProvider")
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
                    #if os(iOS)
                    .frame(minHeight: 44)
                    #endif
                }
                .buttonStyle(.borderedProminent)
                .tint(tint)
                .disabled(isTesting || !normalizedKey.canSubmit)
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
            apiKeyInput = OnboardingKeyValidationPolicy.normalize(str).cleanedKey
        }
        #else
        if let str = UIPasteboard.general.string {
            apiKeyInput = OnboardingKeyValidationPolicy.normalize(str).cleanedKey
        }
        #endif
    }

    private func refreshEnabledProvidersCount() {
        let list = viewModel?.providers ?? ProviderConfigStore.load()
        configuredEnabledCount = list.filter(\.enabled).count
    }

    private func prepareForNextProvider() {
        apiKeyInput = ""
        errorMessage = nil
        statusMessage = nil
        completedSuccessfully = false
        applyCandidate(APIKeySmartDetector.openAICandidate)
        refreshEnabledProvidersCount()
    }

    private func upsertProvider(config: ProviderConfig) -> ProviderConfig {
        let saved: ProviderConfig
        if let vm = viewModel {
            saved = OnboardingProviderSupport.merge(config: config, into: &vm.providers)
            vm.saveProviders()
            NotificationCenter.default.post(
                name: OnboardingProviderSupport.providersDidQuickConfigureNotification,
                object: nil
            )
        } else {
            saved = OnboardingProviderSupport.upsertIntoStore(config: config)
        }
        refreshEnabledProvidersCount()
        return saved
    }

    private func saveTestAndEnable() {
        let trimmedKey = normalizedKey.cleanedKey
        guard normalizedKey.canSubmit, !trimmedKey.isEmpty else { return }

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

    /// 预览舞台提问：先记下问题并收起舞台，真正的新建会话与发送放到舞台退场回调里。
    private func launchStageQuestion(_ question: String) {
        pendingStageQuestion = question
        if showStorePreviewStage {
            showStorePreviewStage = false
        } else {
            flushPendingStageQuestion()
        }
    }

    /// 舞台退场后：按已启用模型数智能选模式（1 个走 Direct，≥2 个走 Council），收起向导后再平滑发送。
    private func flushPendingStageQuestion() {
        guard let question = pendingStageQuestion else { return }
        pendingStageQuestion = nil
        let vm = viewModel
        let enabledCount = vm?.providers.filter(\.enabled).count ?? 0
        let plan = OnboardingStageLaunchPolicy.plan(enabledProvidersCount: enabledCount)
        if let vm {
            vm.newConversation(mode: plan.mode)
            vm.prompt = question
        }
        onCompleted?()
        SheetTransitionCoordinator.dismissThenRun(
            dismiss: { dismiss() },
            followUp: {
                guard plan.sendsImmediately, let vm else { return }
                vm.send()
            }
        )
    }
}
