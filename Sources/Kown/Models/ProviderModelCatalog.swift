import Foundation

/// OpenAI 兼容 provider 下的"具体厂商"标签 — 用来索引各家的可用模型清单。
/// `.anthropic` / `.gemini` 由 `ProviderKind` 自带,不在这里。
enum ProviderVendor: String, Codable, CaseIterable, Identifiable, Sendable {
    case openai
    case deepseek
    case glm
    case kimi
    case qwen

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .openai:   return "OpenAI"
        case .deepseek: return "DeepSeek"
        case .glm:      return "智谱 GLM"
        case .kimi:     return "Moonshot Kimi"
        case .qwen:     return "阿里通义 Qwen"
        }
    }

    /// 模型按"通常更想用"的优先顺序排:旗舰 → 廉价 → 旧版兼容。
    /// 2026 H1 现行清单 — 后续厂商发新版本只要更新这里就行。
    var knownModels: [String] {
        switch self {
        case .openai:
            return [
                "gpt-5.5", "gpt-5.5-pro",
                "gpt-5.4", "gpt-5.4-mini", "gpt-5.4-nano",
                "gpt-5.3", "gpt-5.3-codex",
                "o3", "o3-pro",
                "gpt-image-2", "gpt-image-1-mini",
                "gpt-4o", "gpt-4o-mini"
            ]
        case .deepseek:
            return [
                "deepseek-v4-pro", "deepseek-v4-flash",
                "deepseek-chat", "deepseek-reasoner"   // 老 alias,2026-07-24 前仍可用
            ]
        case .glm:
            return [
                "glm-5.1", "glm-5v-turbo",
                "glm-4.7", "glm-4.6",
                "glm-4.5", "glm-4.5-air",
                "glm-z1", "glm-z1-air",
                "glm-4-plus", "glm-4-air", "glm-4-flash"
            ]
        case .kimi:
            return [
                "kimi-k2.6", "kimi-k2.5",
                "kimi-k2-0905-preview", "kimi-k2-vision-preview",
                "moonshot-v1-128k", "moonshot-v1-32k", "moonshot-v1-8k"
            ]
        case .qwen:
            return [
                "qwen3.7-max", "qwen3.7-plus",
                "qwen3-max", "qwen3-max-2026-01-23",
                "qwen3.5-plus", "qwen3.5-flash",
                "qwen-plus", "qwen-turbo", "qwen-max",
                "qwen3-coder-next", "qwen3-vl-flash"
            ]
        }
    }
}

/// 根据 provider 的 kind 和(可选的) vendor 给出可用模型列表。
/// 完全不读 baseURL — vendor 必须显式设定。
enum ProviderModelCatalog {
    static func knownModels(for config: ProviderConfig) -> [String] {
        let builtIn: [String]
        switch config.kind {
        case .cliCommand:
            return []
        case .appleFM:
            // 端侧只有一个系统内置模型,不提供下拉选择。
            return []
        case .anthropic:
            builtIn = [
                "claude-opus-4-7", "claude-opus-4-6",
                "claude-sonnet-4-6", "claude-haiku-4-5"
            ]
        case .gemini:
            builtIn = [
                "gemini-3.1-pro", "gemini-3.5-flash",
                "gemini-3-flash", "gemini-3.1-flash-lite",
                "gemini-2.5-pro", "gemini-2.5-flash", "gemini-2.5-flash-lite"
            ]
        case .openAICompatible:
            builtIn = config.vendor.flatMap { ProviderVendor(rawValue: $0)?.knownModels } ?? []
        }

        let remote = ModelCatalogSyncService.cachedModels(for: config.id)
        guard !remote.isEmpty else { return builtIn }
        var seen = Set<String>()
        var merged: [String] = []
        for m in builtIn + remote where !m.isEmpty {
            if seen.insert(m).inserted {
                merged.append(m)
            }
        }
        return merged
    }
}

/// 对话里被选中的某一个 (provider, model) 组合。
struct ProviderModelChoice: Codable, Hashable, Sendable {
    let providerID: UUID
    let model: String
}

// MARK: - 模型单价表(成本估算用)

/// 一个模型的单价 — 每百万(1M)token 的美元价,分 input / output 与提示缓存折扣系数。
struct ModelPrice: Hashable, Sendable {
    /// 输入(prompt)单价,$ / 1M token
    let inputPerMTok: Double
    /// 输出(completion)单价,$ / 1M token
    let outputPerMTok: Double
    /// 命中提示缓存读取的输入单价倍率（相对于 `inputPerMTok`，如 Anthropic 0.1 / Gemini 0.25 / OpenAI 0.5）。
    let cachedInputMultiplier: Double

    /// 命中提示缓存的输入单价,$ / 1M token
    var cachedInputPerMTok: Double {
        inputPerMTok * cachedInputMultiplier
    }

    init(inputPerMTok: Double, outputPerMTok: Double, cachedInputMultiplier: Double = 0.5) {
        self.inputPerMTok = inputPerMTok
        self.outputPerMTok = outputPerMTok
        self.cachedInputMultiplier = max(0, min(1, cachedInputMultiplier))
    }

    static func defaultCachedMultiplier(for providerKind: ProviderKind?) -> Double {
        switch providerKind {
        case .anthropic: return 0.1
        case .gemini:    return 0.25
        default:         return 0.5
        }
    }
}

/// 线程安全的用户自定义单价注册表（从 `ProviderConfig.customInputPricePerM / customOutputPricePerM` 同步）。
private final class CustomPriceRegistry: @unchecked Sendable {
    static let shared = CustomPriceRegistry()

    private let lock = NSLock()
    /// `providerKind::normalizedModel` → ModelPrice
    private var scopedPrices: [String: ModelPrice] = [:]
    /// `normalizedModel` → ModelPrice
    private var modelPrices: [String: ModelPrice] = [:]

    func replaceAll(from configs: [ProviderConfig]) {
        var newScoped: [String: ModelPrice] = [:]
        var newByModel: [String: ModelPrice] = [:]
        for cfg in configs {
            guard let price = ProviderModelCatalog.customPrice(from: cfg) else { continue }
            let normalized = ProviderModelCatalog.normalizeModelName(cfg.model)
            guard !normalized.isEmpty else { continue }
            newScoped["\(cfg.kind.rawValue)::\(normalized)"] = price
            newByModel[normalized] = price
        }
        lock.lock()
        scopedPrices = newScoped
        modelPrices = newByModel
        lock.unlock()
    }

    func set(_ price: ModelPrice?, forModel model: String, providerKind: ProviderKind?) {
        let normalized = ProviderModelCatalog.normalizeModelName(model)
        guard !normalized.isEmpty else { return }
        lock.lock()
        if let price {
            if let providerKind {
                scopedPrices["\(providerKind.rawValue)::\(normalized)"] = price
            }
            modelPrices[normalized] = price
        } else {
            if let providerKind {
                scopedPrices.removeValue(forKey: "\(providerKind.rawValue)::\(normalized)")
            }
            modelPrices.removeValue(forKey: normalized)
        }
        lock.unlock()
    }

    func clear() {
        lock.lock()
        scopedPrices.removeAll()
        modelPrices.removeAll()
        lock.unlock()
    }

    func lookup(normalizedModel: String, providerKind: ProviderKind?) -> ModelPrice? {
        lock.lock()
        defer { lock.unlock() }
        if let providerKind, let exact = scopedPrices["\(providerKind.rawValue)::\(normalizedModel)"] {
            return exact
        }
        if let exact = modelPrices[normalizedModel] {
            return exact
        }
        if let providerKind {
            let prefix = "\(providerKind.rawValue)::"
            let scopedMatch = ProviderModelCatalog.bestPrefixMatch(
                in: Dictionary(uniqueKeysWithValues: scopedPrices.compactMap { k, v -> (String, ModelPrice)? in
                    guard k.hasPrefix(prefix) else { return nil }
                    return (String(k.dropFirst(prefix.count)), v)
                }),
                forNormalizedModel: normalizedModel
            )
            if let scopedMatch { return scopedMatch }
        }
        return ProviderModelCatalog.bestPrefixMatch(in: modelPrices, forNormalizedModel: normalizedModel)
    }
}

extension ProviderModelCatalog {
    /// 内置单价表,key 是模型 API 名称(小写,跟 usage 记录里存的 model 字符串对齐)。
    /// 已补齐 2026 主流新模型参考公开价与对应厂商提示缓存折扣系数。
    static let priceTable: [String: ModelPrice] = [
        // MARK: OpenAI(GPT-5 / GPT-4 / o 系列)
        "gpt-5.5":       ModelPrice(inputPerMTok: 3.0,  outputPerMTok: 15.0, cachedInputMultiplier: 0.25),
        "gpt-5.5-pro":   ModelPrice(inputPerMTok: 15.0, outputPerMTok: 60.0, cachedInputMultiplier: 0.25),
        "gpt-5.4":       ModelPrice(inputPerMTok: 2.5,  outputPerMTok: 10.0, cachedInputMultiplier: 0.25),
        "gpt-5.4-mini":  ModelPrice(inputPerMTok: 0.4,  outputPerMTok: 1.6,  cachedInputMultiplier: 0.25),
        "gpt-5.4-nano":  ModelPrice(inputPerMTok: 0.1,  outputPerMTok: 0.4,  cachedInputMultiplier: 0.25),
        "gpt-5.3":       ModelPrice(inputPerMTok: 2.0,  outputPerMTok: 8.0,  cachedInputMultiplier: 0.25),
        "gpt-5.3-codex": ModelPrice(inputPerMTok: 2.5,  outputPerMTok: 10.0, cachedInputMultiplier: 0.25),
        "gpt-4.1":       ModelPrice(inputPerMTok: 2.0,  outputPerMTok: 8.0,  cachedInputMultiplier: 0.25),
        "gpt-4.1-mini":  ModelPrice(inputPerMTok: 0.4,  outputPerMTok: 1.6,  cachedInputMultiplier: 0.25),
        "gpt-4.1-nano":  ModelPrice(inputPerMTok: 0.1,  outputPerMTok: 0.4,  cachedInputMultiplier: 0.25),
        "gpt-4o":        ModelPrice(inputPerMTok: 2.5,  outputPerMTok: 10.0, cachedInputMultiplier: 0.5),
        "gpt-4o-mini":   ModelPrice(inputPerMTok: 0.15, outputPerMTok: 0.6,  cachedInputMultiplier: 0.5),
        "o3":            ModelPrice(inputPerMTok: 2.0,  outputPerMTok: 8.0,  cachedInputMultiplier: 0.25),
        "o3-pro":        ModelPrice(inputPerMTok: 20.0, outputPerMTok: 80.0, cachedInputMultiplier: 0.25),
        "o4-mini":       ModelPrice(inputPerMTok: 1.1,  outputPerMTok: 4.4,  cachedInputMultiplier: 0.25),

        // MARK: Anthropic(Claude 系列 — 提示缓存读取为 10%)
        "claude-opus-4-7":   ModelPrice(inputPerMTok: 15.0, outputPerMTok: 75.0, cachedInputMultiplier: 0.1),
        "claude-opus-4-6":   ModelPrice(inputPerMTok: 15.0, outputPerMTok: 75.0, cachedInputMultiplier: 0.1),
        "claude-sonnet-4-6": ModelPrice(inputPerMTok: 3.0,  outputPerMTok: 15.0, cachedInputMultiplier: 0.1),
        "claude-sonnet-4-5": ModelPrice(inputPerMTok: 3.0,  outputPerMTok: 15.0, cachedInputMultiplier: 0.1),
        "claude-haiku-4-5":  ModelPrice(inputPerMTok: 1.0,  outputPerMTok: 5.0,  cachedInputMultiplier: 0.1),

        // MARK: Google(Gemini 3.x / 2.5 — 提示缓存读取为 25%)
        "gemini-3.5-flash":      ModelPrice(inputPerMTok: 0.35, outputPerMTok: 2.5,  cachedInputMultiplier: 0.25),
        "gemini-3.1-pro":        ModelPrice(inputPerMTok: 1.5,  outputPerMTok: 12.0, cachedInputMultiplier: 0.25),
        "gemini-3.1-flash-lite": ModelPrice(inputPerMTok: 0.1,  outputPerMTok: 0.4,  cachedInputMultiplier: 0.25),
        "gemini-3-flash":        ModelPrice(inputPerMTok: 0.3,  outputPerMTok: 2.5,  cachedInputMultiplier: 0.25),
        "gemini-2.5-pro":        ModelPrice(inputPerMTok: 1.25, outputPerMTok: 10.0, cachedInputMultiplier: 0.25),
        "gemini-2.5-flash":      ModelPrice(inputPerMTok: 0.3,  outputPerMTok: 2.5,  cachedInputMultiplier: 0.25),
        "gemini-2.5-flash-lite": ModelPrice(inputPerMTok: 0.1,  outputPerMTok: 0.4,  cachedInputMultiplier: 0.25),

        // MARK: DeepSeek(提示缓存命中低至 ~10–25%)
        "deepseek-v4-pro":   ModelPrice(inputPerMTok: 0.55, outputPerMTok: 2.19, cachedInputMultiplier: 0.1),
        "deepseek-v4-flash": ModelPrice(inputPerMTok: 0.14, outputPerMTok: 0.55, cachedInputMultiplier: 0.1),
        "deepseek-chat":     ModelPrice(inputPerMTok: 0.27, outputPerMTok: 1.1,  cachedInputMultiplier: 0.25),
        "deepseek-reasoner": ModelPrice(inputPerMTok: 0.55, outputPerMTok: 2.19, cachedInputMultiplier: 0.25),

        // MARK: 智谱 GLM
        "glm-5.1":       ModelPrice(inputPerMTok: 1.4,  outputPerMTok: 4.2,  cachedInputMultiplier: 0.25),
        "glm-5v-turbo":  ModelPrice(inputPerMTok: 0.6,  outputPerMTok: 1.8,  cachedInputMultiplier: 0.25),
        "glm-4.7":       ModelPrice(inputPerMTok: 1.0,  outputPerMTok: 3.0,  cachedInputMultiplier: 0.25),
        "glm-4.6":       ModelPrice(inputPerMTok: 0.8,  outputPerMTok: 2.4,  cachedInputMultiplier: 0.25),
        "glm-4.5":       ModelPrice(inputPerMTok: 0.6,  outputPerMTok: 2.2,  cachedInputMultiplier: 0.25),
        "glm-4.5-air":   ModelPrice(inputPerMTok: 0.2,  outputPerMTok: 0.8,  cachedInputMultiplier: 0.25),
        "glm-z1":        ModelPrice(inputPerMTok: 0.7,  outputPerMTok: 2.8,  cachedInputMultiplier: 0.25),
        "glm-z1-air":    ModelPrice(inputPerMTok: 0.15, outputPerMTok: 0.6,  cachedInputMultiplier: 0.25),
        "glm-4-plus":    ModelPrice(inputPerMTok: 0.7,  outputPerMTok: 0.7,  cachedInputMultiplier: 0.5),
        "glm-4-air":     ModelPrice(inputPerMTok: 0.14, outputPerMTok: 0.14, cachedInputMultiplier: 0.5),
        "glm-4-flash":   ModelPrice(inputPerMTok: 0.02, outputPerMTok: 0.02, cachedInputMultiplier: 0.5),

        // MARK: Moonshot Kimi
        "kimi-k2.6":        ModelPrice(inputPerMTok: 0.6, outputPerMTok: 2.5, cachedInputMultiplier: 0.25),
        "kimi-k2.5":        ModelPrice(inputPerMTok: 0.5, outputPerMTok: 2.0, cachedInputMultiplier: 0.25),
        "kimi-k2":          ModelPrice(inputPerMTok: 0.6, outputPerMTok: 2.5, cachedInputMultiplier: 0.25),
        "moonshot-v1-8k":   ModelPrice(inputPerMTok: 0.2, outputPerMTok: 0.2, cachedInputMultiplier: 0.5),
        "moonshot-v1-32k":  ModelPrice(inputPerMTok: 0.7, outputPerMTok: 0.7, cachedInputMultiplier: 0.5),
        "moonshot-v1-128k": ModelPrice(inputPerMTok: 2.0, outputPerMTok: 2.0, cachedInputMultiplier: 0.5),

        // MARK: 阿里通义 Qwen
        "qwen3.7-max":      ModelPrice(inputPerMTok: 1.6,  outputPerMTok: 6.4,  cachedInputMultiplier: 0.25),
        "qwen3.7-plus":     ModelPrice(inputPerMTok: 0.4,  outputPerMTok: 1.2,  cachedInputMultiplier: 0.25),
        "qwen3-max":        ModelPrice(inputPerMTok: 1.6,  outputPerMTok: 6.4,  cachedInputMultiplier: 0.25),
        "qwen3.5-plus":     ModelPrice(inputPerMTok: 0.4,  outputPerMTok: 1.2,  cachedInputMultiplier: 0.25),
        "qwen3.5-flash":    ModelPrice(inputPerMTok: 0.08, outputPerMTok: 0.32, cachedInputMultiplier: 0.25),
        "qwen3-coder-next": ModelPrice(inputPerMTok: 0.5,  outputPerMTok: 2.0,  cachedInputMultiplier: 0.25),
        "qwen3-vl-flash":   ModelPrice(inputPerMTok: 0.1,  outputPerMTok: 0.4,  cachedInputMultiplier: 0.25),
        "qwen-turbo":       ModelPrice(inputPerMTok: 0.05, outputPerMTok: 0.2,  cachedInputMultiplier: 0.5),
        "qwen-plus":        ModelPrice(inputPerMTok: 0.4,  outputPerMTok: 1.2,  cachedInputMultiplier: 0.5),
        "qwen-max":         ModelPrice(inputPerMTok: 1.6,  outputPerMTok: 6.4,  cachedInputMultiplier: 0.5),
    ]

    static func normalizeModelName(_ model: String) -> String {
        model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// 同步所有 `ProviderConfig` 上设置的自定义单价，供全仓计价（含 `UsageStore`、`TokenCostPill`）优先使用。
    static func registerCustomPrices(from configs: [ProviderConfig]) {
        CustomPriceRegistry.shared.replaceAll(from: configs)
    }

    /// 显式设置或移除单个模型的自定义单价（亦便于单测覆盖）。
    static func setCustomPrice(_ price: ModelPrice?, forModel model: String, providerKind: ProviderKind? = nil) {
        CustomPriceRegistry.shared.set(price, forModel: model, providerKind: providerKind)
    }

    static func clearCustomPrices() {
        CustomPriceRegistry.shared.clear()
    }

    /// 从单个 `ProviderConfig` 提取自定义单价（若用户只填了输入或输出其中一项，另一项回退内置表或 0）。
    static func customPrice(from config: ProviderConfig) -> ModelPrice? {
        guard config.customInputPricePerM != nil || config.customOutputPricePerM != nil else {
            return nil
        }
        let fallback = builtInPrice(forModel: config.model)
        let input = max(0, config.customInputPricePerM ?? fallback?.inputPerMTok ?? 0)
        let output = max(0, config.customOutputPricePerM ?? fallback?.outputPerMTok ?? 0)
        let cachedMult = fallback?.cachedInputMultiplier ?? ModelPrice.defaultCachedMultiplier(for: config.kind)
        return ModelPrice(inputPerMTok: input, outputPerMTok: output, cachedInputMultiplier: cachedMult)
    }

    /// 从表里查找满足 `normalized.hasPrefix(key)` 的最长 key（修复原先 `key.hasPrefix(model)` 方向写反的 Bug）。
    /// 优先匹配带分隔符边界（`-` / `:` / `@` / `/` / `_` / `.`）的后缀（如 `gpt-4o-mini-2025-01-01` 命中 `gpt-4o-mini` 而非 `gpt-4o`）。
    fileprivate static func bestPrefixMatch(
        in table: [String: ModelPrice],
        forNormalizedModel normalized: String
    ) -> ModelPrice? {
        let delimiters: Set<Character> = ["-", ":", "@", "/", "_", "."]
        var bestDelimited: (len: Int, price: ModelPrice)?
        var bestAny: (len: Int, price: ModelPrice)?

        for (key, price) in table where !key.isEmpty && normalized.hasPrefix(key) {
            if normalized.count == key.count {
                return price
            }
            let nextIdx = normalized.index(normalized.startIndex, offsetBy: key.count)
            let nextChar = normalized[nextIdx]
            if delimiters.contains(nextChar) {
                if bestDelimited == nil || key.count > bestDelimited!.len {
                    bestDelimited = (key.count, price)
                }
            } else {
                if bestAny == nil || key.count > bestAny!.len {
                    bestAny = (key.count, price)
                }
            }
        }
        return bestDelimited?.price ?? bestAny?.price
    }

    private static func builtInPrice(forModel model: String) -> ModelPrice? {
        let normalized = normalizeModelName(model)
        guard !normalized.isEmpty else { return nil }
        if let exact = priceTable[normalized] { return exact }
        return bestPrefixMatch(in: priceTable, forNormalizedModel: normalized)
    }

    /// 查询某模型的单价。
    /// 优先级：
    /// 1) 调用方传入的 `config` 自定义单价；
    /// 2) 已注册的 `ProviderConfig` 用户自定义单价；
    /// 3) 内置价格表精确命中；
    /// 4) 内置价格表最长前缀匹配（`model.hasPrefix(key)`，修复日期/快照后缀模型匹配不到价格的 Bug）。
    static func price(
        forModel model: String,
        providerKind: ProviderKind? = nil,
        config: ProviderConfig? = nil
    ) -> ModelPrice? {
        if let config, let custom = customPrice(from: config) {
            return custom
        }
        let normalized = normalizeModelName(model)
        guard !normalized.isEmpty else { return nil }
        if let registered = CustomPriceRegistry.shared.lookup(
            normalizedModel: normalized,
            providerKind: providerKind ?? config?.kind
        ) {
            return registered
        }
        return builtInPrice(forModel: normalized)
    }

    /// 估算一次调用的成本(美元)，正确计入 `cached` 提示缓存读取折扣（`input` 已含 `cached`）。
    /// 查不到单价返回 nil(UI 侧只显示 token 数)。
    static func estimatedCost(
        model: String,
        providerKind: ProviderKind? = nil,
        input: Int,
        output: Int,
        cached: Int = 0,
        config: ProviderConfig? = nil
    ) -> Double? {
        guard let price = price(forModel: model, providerKind: providerKind, config: config) else { return nil }
        let safeInput = max(0, input)
        let safeOutput = max(0, output)
        let clampedCached = min(max(0, cached), safeInput)
        let uncachedInput = safeInput - clampedCached

        let inputCost = Double(uncachedInput) / 1_000_000 * price.inputPerMTok
            + Double(clampedCached) / 1_000_000 * price.cachedInputPerMTok
        let outputCost = Double(safeOutput) / 1_000_000 * price.outputPerMTok
        return inputCost + outputCost
    }
}
