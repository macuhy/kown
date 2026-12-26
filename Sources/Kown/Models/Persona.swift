import Foundation

/// 小程序助手（Mini-App Bot）的结构化表单字段：渲染 `{{key}}` 填空表单并一键组装提示词。
struct MiniAppFormField: Identifiable, Codable, Hashable, Sendable {
    enum FieldKind: String, Codable, CaseIterable, Hashable, Sendable {
        case text
        case multiline
        case select
        case toggle
    }

    var id: UUID
    /// 对应模板中的变量占位名（如 `"topic"` 对应 `{{topic}}`）。
    var key: String
    /// 展示给用户的字段标题（如 `"主题"`）。
    var label: String
    /// 输入占位提示。
    var placeholder: String
    /// 控件类型（单行 / 多行 / 单选 / 开关）。
    var kind: FieldKind
    /// `.select` 时的可选项列表。
    var options: [String]
    /// 默认值（未填写时兜底）。
    var defaultValue: String
    /// 是否必填。
    var required: Bool

    init(
        id: UUID = UUID(),
        key: String,
        label: String,
        placeholder: String = "",
        kind: FieldKind = .text,
        options: [String] = [],
        defaultValue: String = "",
        required: Bool = false
    ) {
        self.id = id
        self.key = key
        self.label = label
        self.placeholder = placeholder
        self.kind = kind
        self.options = options
        self.defaultValue = defaultValue
        self.required = required
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        self.key = try c.decode(String.self, forKey: .key)
        self.label = try c.decodeIfPresent(String.self, forKey: .label) ?? self.key
        self.placeholder = try c.decodeIfPresent(String.self, forKey: .placeholder) ?? ""
        self.kind = try c.decodeIfPresent(FieldKind.self, forKey: .kind) ?? .text
        self.options = try c.decodeIfPresent([String].self, forKey: .options) ?? []
        self.defaultValue = try c.decodeIfPresent(String.self, forKey: .defaultValue) ?? ""
        self.required = try c.decodeIfPresent(Bool.self, forKey: .required) ?? false
    }
}

/// 脱敏后的 `.kownbot` 可分享小程序助手 JSON 包。
///
/// 导出时自动剥离本机私有绑定 UUID（providerID / panelProviderIDs / chairProviderID /
/// mcpServerIDs / skillIDs / knowledgeFolderID），并默认经 `ExportSanitizer` 脱敏 PII。
struct KownBotPackage: Codable, Equatable, Sendable {
    static let currentSchemaVersion = 1
    static let fileExtension = "kownbot"

    var schemaVersion: Int
    var exportedAt: Date
    var name: String
    var icon: String
    var summary: String
    var systemPrompt: String
    var preferredMode: ConversationMode?
    var modelOverride: String?
    var enableWebSearch: Bool
    var enableDeviceTools: Bool
    var enableMCP: Bool
    var memoryEnabled: Bool
    var pinnedToSidebar: Bool
    var starterPrompts: [String]
    var formFields: [MiniAppFormField]
    var promptTemplate: String?

    init(
        schemaVersion: Int = KownBotPackage.currentSchemaVersion,
        exportedAt: Date = Date(),
        name: String,
        icon: String = "🎭",
        summary: String = "",
        systemPrompt: String,
        preferredMode: ConversationMode? = nil,
        modelOverride: String? = nil,
        enableWebSearch: Bool = false,
        enableDeviceTools: Bool = false,
        enableMCP: Bool = false,
        memoryEnabled: Bool = true,
        pinnedToSidebar: Bool = false,
        starterPrompts: [String] = [],
        formFields: [MiniAppFormField] = [],
        promptTemplate: String? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.exportedAt = exportedAt
        self.name = name
        self.icon = icon
        self.summary = summary
        self.systemPrompt = systemPrompt
        self.preferredMode = preferredMode
        self.modelOverride = modelOverride
        self.enableWebSearch = enableWebSearch
        self.enableDeviceTools = enableDeviceTools
        self.enableMCP = enableMCP
        self.memoryEnabled = memoryEnabled
        self.pinnedToSidebar = pinnedToSidebar
        self.starterPrompts = starterPrompts
        self.formFields = formFields
        self.promptTemplate = promptTemplate
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        self.exportedAt = try c.decodeIfPresent(Date.self, forKey: .exportedAt) ?? Date()
        self.name = try c.decode(String.self, forKey: .name)
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "🎭"
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        self.systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        self.preferredMode = try c.decodeIfPresent(ConversationMode.self, forKey: .preferredMode)
        self.modelOverride = try c.decodeIfPresent(String.self, forKey: .modelOverride)
        self.enableWebSearch = try c.decodeIfPresent(Bool.self, forKey: .enableWebSearch) ?? false
        self.enableDeviceTools = try c.decodeIfPresent(Bool.self, forKey: .enableDeviceTools) ?? false
        self.enableMCP = try c.decodeIfPresent(Bool.self, forKey: .enableMCP) ?? false
        self.memoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .memoryEnabled) ?? true
        self.pinnedToSidebar = try c.decodeIfPresent(Bool.self, forKey: .pinnedToSidebar) ?? false
        self.starterPrompts = try c.decodeIfPresent([String].self, forKey: .starterPrompts) ?? []
        self.formFields = try c.decodeIfPresent([MiniAppFormField].self, forKey: .formFields) ?? []
        self.promptTemplate = try c.decodeIfPresent(String.self, forKey: .promptTemplate)
    }
}

enum KownBotPackageError: Error, LocalizedError, Equatable {
    case invalidData
    case emptyName

    var errorDescription: String? {
        switch self {
        case .invalidData: return "无效的 .kownbot 助手包 JSON 格式"
        case .emptyName:   return ".kownbot 助手包缺少有效的名称"
        }
    }
}

/// 一个「Persona(Agent 档案)」:把 系统提示词 + 默认模型 + 默认工具开关 + 绑定的技能/知识库
/// 打包成可一键切换的人格,如「翻译官」「代码审查员」「理财助手」。
/// 支持升级为「侧栏置顶小程序助手（Pinned Bot / `.kownbot` 表单应用）」。
/// 与 Skill 的区别:Skill 是单点能力(一段提示 + 工具白名单,可自动触发);
/// Persona 是会话级"整套工作方式"(提示词 + 模型 + 多个技能 + 知识库 + 工具开关),按会话手动选择。
struct Persona: Identifiable, Codable, Equatable, Sendable {
    var id: UUID
    /// 展示名,如「翻译官」。
    var name: String
    /// 图标:emoji(如 "🎭")或 SF Symbol 名(如 "person.text.rectangle")。
    /// 渲染时用 `iconIsSystemSymbol` 区分。
    var icon: String
    /// 一句话说明这个 Persona 是干什么的(列表/菜单里展示)。
    var summary: String
    /// 系统提示词 — 激活时注入到本次发送 system prompt 的最前段。
    var systemPrompt: String
    /// 可选的 provider 覆盖(对应 `ProviderConfig.id`)。非 nil 时,Direct / Translate
    /// 单模型路径会改用该 provider 发送;nil = 跟随会话当前选择。
    var providerID: UUID?
    /// 可选的 model 覆盖(配合 providerID;空/nil 用该 provider 配置的默认 model)。
    var modelOverride: String?
    /// 默认点亮「联网搜索」(仍需在设置里配好 Firecrawl,未配置时静默忽略)。
    var enableWebSearch: Bool
    /// 默认点亮「设备工具」(提醒 / 备忘录)。
    var enableDeviceTools: Bool
    /// 默认点亮「MCP 工具」(连接已挂载且启用的 MCP server)。
    var enableMCP: Bool
    /// 绑定的技能 id 列表(对应 `Skill.id`)— 激活时这些技能的指示与工具白名单一并生效。
    var skillIDs: [UUID]
    /// 绑定的知识库资料夹 id(对应 `KnowledgeFolder.id`)。会话自己绑了资料夹时以会话为准。
    var knowledgeFolderID: UUID?
    /// 长期记忆(默认开):开着时,该 Persona 的会话抽取的记忆归属它专属,
    /// 发送时注入「全局 + 该 Persona」的记忆;关掉则不抽取、也不注入它的专属记忆
    /// (全局记忆仍按「设置 ▸ 记忆」总开关生效)。
    var memoryEnabled: Bool
    /// 是否置顶到侧栏「置顶助手 (Bots)」常驻快捷区。
    var pinnedToSidebar: Bool
    /// 推荐/绑定的对话模式（如 Council / Compare / Debate / Direct）；nil = 跟随当前模式。
    var preferredMode: ConversationMode?
    /// 多模型参赛阵容（ProviderConfig.id 列表）；nil = 使用当前启用模型。
    var panelProviderIDs: [UUID]?
    /// 指定主席/裁判模型（ProviderConfig.id）；nil = 跟随全局设置。
    var chairProviderID: UUID?
    /// 绑定的 MCP server IDs；nil = 跟随全局已启用 MCP server。
    var mcpServerIDs: [UUID]?
    /// 开场示例提示词（可包含 `{{变量}}` 占位符）。
    var starterPrompts: [String]
    /// 结构化填空表单字段定义（配合 `MiniAppFormLauncherView` 一键组装提示词）。
    var formFields: [MiniAppFormField]
    /// 可选的表单组装模板（含 `{{key}}` 占位符）；未填时自动回退到含变量的 `starterPrompts` 或键值对汇总。
    var promptTemplate: String?
    var createdAt: Date
    var updatedAt: Date

    init(id: UUID = UUID(),
         name: String,
         icon: String = "🎭",
         summary: String = "",
         systemPrompt: String,
         providerID: UUID? = nil,
         modelOverride: String? = nil,
         enableWebSearch: Bool = false,
         enableDeviceTools: Bool = false,
         enableMCP: Bool = false,
         skillIDs: [UUID] = [],
         knowledgeFolderID: UUID? = nil,
         memoryEnabled: Bool = true,
         pinnedToSidebar: Bool = false,
         preferredMode: ConversationMode? = nil,
         panelProviderIDs: [UUID]? = nil,
         chairProviderID: UUID? = nil,
         mcpServerIDs: [UUID]? = nil,
         starterPrompts: [String] = [],
         formFields: [MiniAppFormField] = [],
         promptTemplate: String? = nil,
         createdAt: Date = Date(),
         updatedAt: Date = Date()) {
        self.id = id
        self.name = name
        self.icon = icon
        self.summary = summary
        self.systemPrompt = systemPrompt
        self.providerID = providerID
        self.modelOverride = modelOverride
        self.enableWebSearch = enableWebSearch
        self.enableDeviceTools = enableDeviceTools
        self.enableMCP = enableMCP
        self.skillIDs = skillIDs
        self.knowledgeFolderID = knowledgeFolderID
        self.memoryEnabled = memoryEnabled
        self.pinnedToSidebar = pinnedToSidebar
        self.preferredMode = preferredMode
        self.panelProviderIDs = panelProviderIDs
        self.chairProviderID = chairProviderID
        self.mcpServerIDs = mcpServerIDs
        self.starterPrompts = starterPrompts
        self.formFields = formFields
        self.promptTemplate = promptTemplate
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    /// `icon` 是 SF Symbol 名(纯 ASCII 字母/数字/点)还是 emoji 文本。
    /// SF Symbol 名永远是小写 ASCII + "."(如 "wand.and.stars"),emoji 必含非 ASCII 标量。
    var iconIsSystemSymbol: Bool {
        !icon.isEmpty && icon.unicodeScalars.allSatisfy { $0.isASCII }
    }

    /// 是否具备小程序表单能力（显式声明了 `formFields`，或在模板/示例词中含 `{{变量}}`）。
    var hasMiniAppForm: Bool {
        !formFields.isEmpty || !extractedTemplateVariables.isEmpty
    }

    /// 供表单渲染使用的实际模板文本（优先 `promptTemplate`，其次含 `{{...}}` 的首个 `starterPrompts`）。
    var effectiveFormTemplate: String? {
        if let tpl = promptTemplate?.trimmingCharacters(in: .whitespacesAndNewlines), !tpl.isEmpty {
            return tpl
        }
        return starterPrompts.first { !Self.extractVariables(from: $0).isEmpty }
    }

    /// 从模板或开场提示中按出现顺序提取的 `{{变量}}` 键名（去重）。
    var extractedTemplateVariables: [String] {
        guard let template = effectiveFormTemplate else { return [] }
        return Self.extractVariables(from: template)
    }

    /// 实际渲染的表单字段列表：若显式定义了 `formFields` 则直接使用（并补齐模板里多出的变量）；
    /// 否则自动从 `{{变量}}` 推断出单行文本字段。
    var resolvedFormFields: [MiniAppFormField] {
        var result = formFields
        let existingKeys = Set(result.map(\.key))
        for key in extractedTemplateVariables where !existingKeys.contains(key) {
            result.append(MiniAppFormField(key: key, label: key, placeholder: "请输入\(key)", kind: .text))
        }
        return result
    }

    /// 检查缺失的必填字段。
    func missingRequiredFields(values: [String: String]) -> [MiniAppFormField] {
        resolvedFormFields.filter { field in
            guard field.required else { return false }
            let val = (values[field.key] ?? field.defaultValue).trimmingCharacters(in: .whitespacesAndNewlines)
            return val.isEmpty
        }
    }

    /// 使用填写的表单值渲染 `{{变量}}` 模板，一键组装最终提问文本。
    func renderFormPrompt(values: [String: String]) -> String {
        let fields = resolvedFormFields
        var mergedValues: [String: String] = [:]
        for field in fields {
            let raw = values[field.key] ?? ""
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            mergedValues[field.key] = trimmed.isEmpty ? field.defaultValue : raw
        }
        for (k, v) in values where mergedValues[k] == nil {
            mergedValues[k] = v
        }

        if var template = effectiveFormTemplate {
            for (key, value) in mergedValues {
                template = template.replacingOccurrences(of: "{{\(key)}}", with: value)
                template = template.replacingOccurrences(of: "{{ \(key) }}", with: value)
            }
            return template.trimmingCharacters(in: .whitespacesAndNewlines)
        }

        // 无显式模板时，按结构化「字段名：值」拼接
        let lines = fields.compactMap { field -> String? in
            let val = (mergedValues[field.key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !val.isEmpty else { return nil }
            return "\(field.label)：\(val)"
        }
        return lines.joined(separator: "\n")
    }

    /// 提取字符串中的 `{{变量}}` 占位符名（按出现顺序去重）。
    static func extractVariables(from template: String) -> [String] {
        guard let regex = try? NSRegularExpression(pattern: #"\{\{\s*([^{}\s][^{}]*?)\s*\}\}"#) else {
            return []
        }
        let ns = template as NSString
        let range = NSRange(location: 0, length: ns.length)
        var seen = Set<String>()
        var keys: [String] = []
        for match in regex.matches(in: template, options: [], range: range) where match.numberOfRanges >= 2 {
            let key = ns.substring(with: match.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            if !key.isEmpty, seen.insert(key).inserted {
                keys.append(key)
            }
        }
        return keys
    }

    // MARK: - .kownbot 脱敏导入/导出

    /// 构造脱敏 `.kownbot` 分享包（剥离本机 UUID 绑定并默认经 `ExportSanitizer` 脱敏 PII）。
    func exportKownBotPackage(
        sanitization: ExportSanitizationOptions = .safeDefault
    ) -> (package: KownBotPackage, report: ExportSanitizationReport) {
        var aggregate = sanitization.enabled ? ExportSanitizationReport.clean : ExportSanitizationReport.bypassed

        func clean(_ input: String) -> String {
            guard !input.isEmpty else { return input }
            let res = ExportSanitizer.sanitize(input, options: sanitization)
            aggregate.merge(res.report)
            return res.text
        }

        let cleanedFields = formFields.map { field in
            MiniAppFormField(
                id: field.id,
                key: field.key,
                label: clean(field.label),
                placeholder: clean(field.placeholder),
                kind: field.kind,
                options: field.options.map { clean($0) },
                defaultValue: clean(field.defaultValue),
                required: field.required
            )
        }

        let pkg = KownBotPackage(
            name: clean(name),
            icon: icon,
            summary: clean(summary),
            systemPrompt: clean(systemPrompt),
            preferredMode: preferredMode,
            modelOverride: modelOverride,
            enableWebSearch: enableWebSearch,
            enableDeviceTools: enableDeviceTools,
            enableMCP: enableMCP,
            memoryEnabled: memoryEnabled,
            pinnedToSidebar: pinnedToSidebar,
            starterPrompts: starterPrompts.map { clean($0) },
            formFields: cleanedFields,
            promptTemplate: promptTemplate.map { clean($0) }
        )
        return (pkg, aggregate)
    }

    /// 导出为 `.kownbot` JSON Data（已脱敏，不含本机 provider/mcp/skill/知识库 UUID）。
    func exportKownBotJSON(
        sanitization: ExportSanitizationOptions = .safeDefault
    ) throws -> Data {
        let (pkg, _) = exportKownBotPackage(sanitization: sanitization)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(pkg)
    }

    /// 从 `.kownbot` JSON Data 导入为一个全新 UUID 的本地 `Persona`。
    static func importKownBotJSON(_ data: Data) throws -> Persona {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let pkg = try? decoder.decode(KownBotPackage.self, from: data) else {
            throw KownBotPackageError.invalidData
        }
        let cleanedName = pkg.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanedName.isEmpty else {
            throw KownBotPackageError.emptyName
        }
        return Persona(
            id: UUID(),
            name: cleanedName,
            icon: pkg.icon.isEmpty ? "🎭" : pkg.icon,
            summary: pkg.summary,
            systemPrompt: pkg.systemPrompt,
            providerID: nil,
            modelOverride: pkg.modelOverride,
            enableWebSearch: pkg.enableWebSearch,
            enableDeviceTools: pkg.enableDeviceTools,
            enableMCP: pkg.enableMCP,
            skillIDs: [],
            knowledgeFolderID: nil,
            memoryEnabled: pkg.memoryEnabled,
            pinnedToSidebar: pkg.pinnedToSidebar,
            preferredMode: pkg.preferredMode,
            panelProviderIDs: nil,
            chairProviderID: nil,
            mcpServerIDs: nil,
            starterPrompts: pkg.starterPrompts,
            formFields: pkg.formFields,
            promptTemplate: pkg.promptTemplate
        )
    }

    // 兼容旧 JSON(后续字段演进时 decodeIfPresent 容错)。
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.id = try c.decode(UUID.self, forKey: .id)
        self.name = try c.decode(String.self, forKey: .name)
        self.icon = try c.decodeIfPresent(String.self, forKey: .icon) ?? "🎭"
        self.summary = try c.decodeIfPresent(String.self, forKey: .summary) ?? ""
        self.systemPrompt = try c.decodeIfPresent(String.self, forKey: .systemPrompt) ?? ""
        self.providerID = try c.decodeIfPresent(UUID.self, forKey: .providerID)
        self.modelOverride = try c.decodeIfPresent(String.self, forKey: .modelOverride)
        self.enableWebSearch = try c.decodeIfPresent(Bool.self, forKey: .enableWebSearch) ?? false
        self.enableDeviceTools = try c.decodeIfPresent(Bool.self, forKey: .enableDeviceTools) ?? false
        self.enableMCP = try c.decodeIfPresent(Bool.self, forKey: .enableMCP) ?? false
        self.skillIDs = try c.decodeIfPresent([UUID].self, forKey: .skillIDs) ?? []
        self.knowledgeFolderID = try c.decodeIfPresent(UUID.self, forKey: .knowledgeFolderID)
        self.memoryEnabled = try c.decodeIfPresent(Bool.self, forKey: .memoryEnabled) ?? true
        self.pinnedToSidebar = try c.decodeIfPresent(Bool.self, forKey: .pinnedToSidebar) ?? false
        self.preferredMode = try c.decodeIfPresent(ConversationMode.self, forKey: .preferredMode)
        self.panelProviderIDs = try c.decodeIfPresent([UUID].self, forKey: .panelProviderIDs)
        self.chairProviderID = try c.decodeIfPresent(UUID.self, forKey: .chairProviderID)
        self.mcpServerIDs = try c.decodeIfPresent([UUID].self, forKey: .mcpServerIDs)
        self.starterPrompts = try c.decodeIfPresent([String].self, forKey: .starterPrompts) ?? []
        self.formFields = try c.decodeIfPresent([MiniAppFormField].self, forKey: .formFields) ?? []
        self.promptTemplate = try c.decodeIfPresent(String.self, forKey: .promptTemplate)
        self.createdAt = try c.decodeIfPresent(Date.self, forKey: .createdAt) ?? Date()
        self.updatedAt = try c.decodeIfPresent(Date.self, forKey: .updatedAt) ?? Date()
    }
}
