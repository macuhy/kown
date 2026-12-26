import Foundation
import Observation

/// 评测用例的断言类型（向后兼容旧版：旧存档缺省为 `.keywordContains`）。
enum EvalAssertionKind: String, Codable, CaseIterable, Identifiable, Sendable {
    /// 旧版默认：包含单个期望关键词（忽略大小写）。
    case keywordContains
    /// 多关键词 AND：逗号 / 换行 / 分号分隔的关键词必须全部命中。
    case keywordsAll
    /// 多关键词 OR：逗号 / 换行 / 分号分隔的关键词命中任一即通过。
    case keywordsAny
    /// 正则表达式匹配（匹配到至少一处即通过）。
    case regex
    /// JSON Schema 校验（复用 `StructuredOutput.validate` 校验合法 JSON 与必须顶层键）。
    case jsonSchema
    /// LLM-as-a-Judge 1–10 分语义 Rubric 评分（得分 ≥ `minScore` 即通过）。
    case llmJudge

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .keywordContains: return "关键词包含"
        case .keywordsAll:     return "关键词 AND"
        case .keywordsAny:     return "关键词 OR"
        case .regex:           return "正则表达式"
        case .jsonSchema:      return "JSON Schema"
        case .llmJudge:        return "AI 语义评分"
        }
    }

    var placeholder: String {
        switch self {
        case .keywordContains: return "期望关键词（留空=不判合否）"
        case .keywordsAll:     return "多个关键词全部命中，用逗号或换行分隔"
        case .keywordsAny:     return "多个关键词命中任一，用逗号或换行分隔"
        case .regex:           return "正则表达式，如 ^\\d{4}-\\d{2}-\\d{2}$"
        case .jsonSchema:      return "期望 JSON Schema，如 {\"summary\":\"string\",\"score\":\"number\"}"
        case .llmJudge:        return "评分 Rubric 标准（如：必须给出复杂度分析与边界条件）"
        }
    }
}

/// 单条评测断言定义（支持一个用例挂多条断言，全部通过才算该用例通过）。
struct EvalAssertion: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var kind: EvalAssertionKind
    /// 断言规则文本：关键词 / 正则 / JSON Schema / 语义 Rubric。
    var value: String
    /// 仅 `.llmJudge` 生效：1–10 分通过门槛（默认 7 分）。
    var minScore: Int

    init(id: UUID = UUID(),
         kind: EvalAssertionKind = .keywordContains,
         value: String = "",
         minScore: Int = 7) {
        self.id = id
        self.kind = kind
        self.value = value
        self.minScore = max(1, min(10, minScore))
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.kind = try c.decodeIfPresent(EvalAssertionKind.self, forKey: .kind) ?? .keywordContains
        self.value = try c.decodeIfPresent(String.self, forKey: .value) ?? ""
        let rawMin = try c.decodeIfPresent(Int.self, forKey: .minScore) ?? 7
        self.minScore = max(1, min(10, rawMin))
    }
}

/// Prompt A/B Playground 变体：对比不同 System Prompt 或 Prompt 模板在同一组用例下的表现。
struct PromptVariant: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    /// 该变体使用的 System Prompt（为空时使用默认无系统提示）。
    var systemPrompt: String
    /// 该变体包装用户题面的模板；包含 `{{prompt}}` 或 `{{input}}` 时替换之，留空表示原样发送题面。
    var promptTemplate: String

    init(id: UUID = UUID(),
         name: String = "变体 A",
         systemPrompt: String = "",
         promptTemplate: String = "") {
        self.id = id
        self.name = name
        self.systemPrompt = systemPrompt
        self.promptTemplate = promptTemplate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? "未命名变体"
        self.systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        self.promptTemplate = try c.decodeIfPresent(String.self, forKey: .promptTemplate) ?? ""
    }

    /// 把用例原始题面渲染成最终发给模型的 Prompt。
    func renderPrompt(casePrompt: String) -> String {
        let tpl = promptTemplate.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !tpl.isEmpty else { return casePrompt }
        if tpl.contains("{{prompt}}") {
            return tpl.replacingOccurrences(of: "{{prompt}}", with: casePrompt)
        }
        if tpl.contains("{{input}}") {
            return tpl.replacingOccurrences(of: "{{input}}", with: casePrompt)
        }
        return "\(tpl)\n\n\(casePrompt)"
    }
}

/// 评测台(回归 / Eval harness)的数据模型。
///
/// 一个 `EvalSuite` 是一组「问题 + 断言（关键词 / 正则 / JSON Schema / LLM-as-a-Judge Rubric）」的测试集，
/// 并支持配置多个 `PromptVariant` 进行 Prompt A/B Playground 横评。
struct EvalCase: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    /// 发给模型的题面 / prompt。
    var prompt: String
    /// 主断言规则文本（兼容旧版关键词字段；也可存正则 / JSON Schema / Rubric）。空 = 不判合否。
    var expected: String
    /// 备注(给人看的,不参与判定)。
    var note: String?
    /// 主断言类型（默认 `.keywordContains`，完全向后兼容旧存档）。
    var assertionKind: EvalAssertionKind
    /// 主断言为 `.llmJudge` 时的通过分数门槛（1–10，默认 7）。
    var rubricMinScore: Int
    /// 可选附加多断言列表（非空时全部生效，与非空 `expected` 合并判定）。
    var assertions: [EvalAssertion]

    init(id: UUID = UUID(),
         prompt: String = "",
         expected: String = "",
         note: String? = nil,
         assertionKind: EvalAssertionKind = .keywordContains,
         rubricMinScore: Int = 7,
         assertions: [EvalAssertion] = []) {
        self.id = id
        self.prompt = prompt
        self.expected = expected
        self.note = note
        self.assertionKind = assertionKind
        self.rubricMinScore = max(1, min(10, rubricMinScore))
        self.assertions = assertions
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.prompt = try c.decodeIfPresent(String.self, forKey: .prompt) ?? ""
        self.expected = try c.decodeIfPresent(String.self, forKey: .expected) ?? ""
        self.note = try c.decodeIfPresent(String.self, forKey: .note)
        self.assertionKind = try c.decodeIfPresent(EvalAssertionKind.self, forKey: .assertionKind) ?? .keywordContains
        let rawMin = try c.decodeIfPresent(Int.self, forKey: .rubricMinScore) ?? 7
        self.rubricMinScore = max(1, min(10, rawMin))
        self.assertions = try c.decodeIfPresent([EvalAssertion].self, forKey: .assertions) ?? []
    }

    /// 实际参与判定的有效断言列表（显式 `assertions` 与主字段 `expected` 无缝合并）。
    var effectiveAssertions: [EvalAssertion] {
        var list: [EvalAssertion] = []
        let primary = expected.trimmingCharacters(in: .whitespacesAndNewlines)
        if !primary.isEmpty {
            list.append(EvalAssertion(
                id: id,
                kind: assertionKind,
                value: primary,
                minScore: rubricMinScore
            ))
        }
        for extra in assertions where !extra.value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            list.append(extra)
        }
        return list
    }

    /// 是否需要 LLM-as-a-Judge 裁判参与评分。
    var requiresLLMJudge: Bool {
        effectiveAssertions.contains { $0.kind == .llmJudge }
    }
}

/// 一组评测用例（可选挂载多个 Prompt A/B 变体进行横评）。
struct EvalSuite: Identifiable, Codable, Hashable, Sendable {
    let id: UUID
    var name: String
    var cases: [EvalCase]
    /// Prompt A/B 变体列表；为空时直接运行原始题面（行为与旧版一致）。
    var promptVariants: [PromptVariant]

    init(id: UUID = UUID(),
         name: String = "新评测集",
         cases: [EvalCase] = [],
         promptVariants: [PromptVariant] = []) {
        self.id = id
        self.name = name
        self.cases = cases
        self.promptVariants = promptVariants
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.name = try c.decodeIfPresent(String.self, forKey: .name) ?? "新评测集"
        self.cases = try c.decodeIfPresent([EvalCase].self, forKey: .cases) ?? []
        self.promptVariants = try c.decodeIfPresent([PromptVariant].self, forKey: .promptVariants) ?? []
    }

    /// 本评测集是否有任一用例启用了 LLM-as-a-Judge 语义评分。
    var requiresLLMJudge: Bool {
        cases.contains(where: \.requiresLLMJudge)
    }
}

/// 评测集持久化 —— 单文件 `eval-suites.json`,放 `Platform.syncedDataDir`(跟得上 iCloud)。
/// 参照 `UsageStore` / `ConversationStore` 的 @MainActor + JSONEncoder + .atomic 写盘作法,
/// 自包含、不依赖其它 store。
@Observable
@MainActor
final class EvalSuiteStore {
    private(set) var suites: [EvalSuite]

    @ObservationIgnored private let storageURL: URL?

    private static let fileName = "eval-suites.json"

    private static let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.prettyPrinted, .sortedKeys]
        return e
    }()

    private static var defaultFileURL: URL {
        Platform.syncedDataDir.appendingPathComponent(fileName)
    }

    init() {
        self.storageURL = Self.defaultFileURL
        self.suites = Self.load(from: Self.defaultFileURL)
    }

    /// 供单元测试创建隔离存储实例（传 `nil` 则纯内存不落盘）。
    init(storageURL: URL?) {
        self.storageURL = storageURL
        self.suites = storageURL.map(Self.load(from:)) ?? []
    }

    private static func load(from url: URL) -> [EvalSuite] {
        guard let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([EvalSuite].self, from: data) else {
            return []
        }
        return decoded
    }

    private func persist() {
        guard let storageURL,
              let data = try? Self.encoder.encode(suites) else { return }
        try? data.write(to: storageURL, options: .atomic)
    }

    /// 重新扫盘(iCloud 同步刷新时可调)。
    func reload() {
        guard let storageURL else { return }
        suites = Self.load(from: storageURL)
    }

    // MARK: - 增删改

    @discardableResult
    func addSuite(name: String = "新评测集") -> EvalSuite {
        let suite = EvalSuite(name: name)
        suites.append(suite)
        persist()
        return suite
    }

    func removeSuite(_ id: UUID) {
        suites.removeAll { $0.id == id }
        persist()
    }

    func renameSuite(_ id: UUID, to name: String) {
        guard let idx = suites.firstIndex(where: { $0.id == id }) else { return }
        suites[idx].name = name
        persist()
    }

    func addCase(toSuite suiteID: UUID) {
        guard let idx = suites.firstIndex(where: { $0.id == suiteID }) else { return }
        suites[idx].cases.append(EvalCase())
        persist()
    }

    func removeCase(_ caseID: UUID, fromSuite suiteID: UUID) {
        guard let idx = suites.firstIndex(where: { $0.id == suiteID }) else { return }
        suites[idx].cases.removeAll { $0.id == caseID }
        persist()
    }

    /// 用例字段就地更新(编辑 prompt / expected / assertionKind / rubricMinScore / note 后调用)。
    func updateCase(_ updated: EvalCase, inSuite suiteID: UUID) {
        guard let sIdx = suites.firstIndex(where: { $0.id == suiteID }),
              let cIdx = suites[sIdx].cases.firstIndex(where: { $0.id == updated.id }) else { return }
        suites[sIdx].cases[cIdx] = updated
        persist()
    }

    // MARK: - Prompt A/B 变体管理

    @discardableResult
    func addVariant(toSuite suiteID: UUID, name: String? = nil, systemPrompt: String = "", promptTemplate: String = "") -> PromptVariant? {
        guard let idx = suites.firstIndex(where: { $0.id == suiteID }) else { return nil }
        let nextLetter = UnicodeScalar(65 + (suites[idx].promptVariants.count % 26)).map { String($0) } ?? "\(suites[idx].promptVariants.count + 1)"
        let variant = PromptVariant(
            name: name ?? "版本 \(nextLetter)",
            systemPrompt: systemPrompt,
            promptTemplate: promptTemplate
        )
        suites[idx].promptVariants.append(variant)
        persist()
        return variant
    }

    func updateVariant(_ updated: PromptVariant, inSuite suiteID: UUID) {
        guard let sIdx = suites.firstIndex(where: { $0.id == suiteID }),
              let vIdx = suites[sIdx].promptVariants.firstIndex(where: { $0.id == updated.id }) else { return }
        suites[sIdx].promptVariants[vIdx] = updated
        persist()
    }

    func removeVariant(_ variantID: UUID, fromSuite suiteID: UUID) {
        guard let idx = suites.firstIndex(where: { $0.id == suiteID }) else { return }
        suites[idx].promptVariants.removeAll { $0.id == variantID }
        persist()
    }

    /// 显式落盘(View 在批量编辑后可主动触发)。
    func save() {
        persist()
    }
}
