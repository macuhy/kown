import SwiftUI

/// 提示词模板 `{{变量}}` 智能默认值解析与实时高亮预览引擎（纯函数，便于单测）。
/// 支持标准 `{{变量名}}` 与带显式默认值的 `{{变量名:默认值}}` / `{{变量名=默认值}}` 语法。
enum PromptVariableEngine {
    struct VariableSpec: Identifiable, Equatable, Sendable {
        let rawToken: String
        let name: String
        let explicitDefault: String?
        let suggestedDefault: String?
        let quickOptions: [String]

        var id: String { name }
        var effectiveDefault: String? { explicitDefault ?? suggestedDefault }
    }

    private nonisolated static let tokenRegex = try! NSRegularExpression(
        pattern: #"\{\{\s*([^{}:=|]+?)(?:\s*[:=]\s*([^{}]+?))?\s*\}\}"#
    )

    /// 从模板正文提取去重后的有序变量规格，自动识别显式默认值与常见变量语义默认/快选值。
    nonisolated static func extractVariables(from body: String, referenceDate: Date = Date()) -> [VariableSpec] {
        let ns = body as NSString
        let matches = tokenRegex.matches(in: body, range: NSRange(location: 0, length: ns.length))
        var specs: [VariableSpec] = []
        var seen: Set<String> = []

        for m in matches {
            guard m.numberOfRanges >= 2 else { continue }
            let rawToken = ns.substring(with: m.range(at: 0))
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty, seen.insert(name).inserted else { continue }

            var explicitDefault: String? = nil
            if m.numberOfRanges >= 3, m.range(at: 2).location != NSNotFound {
                let rawDef = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                if !rawDef.isEmpty { explicitDefault = rawDef }
            }
            let suggestion = smartSuggestion(for: name, referenceDate: referenceDate)
            specs.append(
                VariableSpec(
                    rawToken: rawToken,
                    name: name,
                    explicitDefault: explicitDefault,
                    suggestedDefault: suggestion.defaultValue,
                    quickOptions: suggestion.options
                )
            )
        }
        return specs
    }

    /// 构造初始表单值字典：自动预填模板内显式 `{{变量:默认值}}`，其余留空由用户填写或一键填入智能默认值。
    nonisolated static func initialValues(for specs: [VariableSpec]) -> [String: String] {
        var map: [String: String] = [:]
        for spec in specs {
            map[spec.name] = spec.explicitDefault ?? ""
        }
        return map
    }

    /// 一键以显式默认值或语义智能默认值填充所有空变量。
    nonisolated static func fillMissingWithDefaults(
        specs: [VariableSpec],
        current: [String: String]
    ) -> [String: String] {
        var next = current
        for spec in specs {
            let existing = (next[spec.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if existing.isEmpty, let def = spec.effectiveDefault {
                next[spec.name] = def
            }
        }
        return next
    }

    /// 统计当前仍未填写的变量数量。
    nonisolated static func unfilledCount(specs: [VariableSpec], values: [String: String]) -> Int {
        specs.filter { (values[$0.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }.count
    }

    /// 渲染模板正文：同时替换 `{{name}}` 与 `{{name:default}}` / `{{name=default}}`。
    nonisolated static func render(body: String, values: [String: String]) -> String {
        let ns = body as NSString
        let matches = tokenRegex.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return body }

        var out = ""
        var last = 0
        for m in matches {
            if m.range.location > last {
                out += ns.substring(with: NSRange(location: last, length: m.range.location - last))
            }
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawToken = ns.substring(with: m.range(at: 0))
            let val = (values[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !val.isEmpty {
                out += val
            } else if m.numberOfRanges >= 3, m.range(at: 2).location != NSNotFound {
                let explicit = ns.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespacesAndNewlines)
                out += explicit.isEmpty ? rawToken : explicit
            } else {
                out += rawToken
            }
            last = m.range.location + m.range.length
        }
        if last < ns.length {
            out += ns.substring(from: last)
        }
        return out
    }

    /// 生成实时高亮预览 `AttributedString`：已填变量以主色加粗高亮，未填占位符以橙色醒目提示。
    static func highlightedPreview(
        body: String,
        values: [String: String],
        filledColor: Color = .accentColor,
        missingColor: Color = .orange
    ) -> AttributedString {
        let ns = body as NSString
        let matches = tokenRegex.matches(in: body, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return AttributedString(body) }

        var result = AttributedString()
        var last = 0
        for m in matches {
            if m.range.location > last {
                result.append(AttributedString(ns.substring(with: NSRange(location: last, length: m.range.location - last))))
            }
            let name = ns.substring(with: m.range(at: 1)).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawToken = ns.substring(with: m.range(at: 0))
            let val = (values[name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            if !val.isEmpty {
                var seg = AttributedString(val)
                seg.foregroundColor = filledColor
                seg.inlinePresentationIntent = .stronglyEmphasized
                seg.backgroundColor = filledColor.opacity(0.12)
                result.append(seg)
            } else {
                var seg = AttributedString(rawToken)
                seg.foregroundColor = missingColor
                seg.inlinePresentationIntent = .stronglyEmphasized
                seg.backgroundColor = missingColor.opacity(0.14)
                result.append(seg)
            }
            last = m.range.location + m.range.length
        }
        if last < ns.length {
            result.append(AttributedString(ns.substring(from: last)))
        }
        return result
    }

    private nonisolated static func smartSuggestion(
        for name: String,
        referenceDate: Date
    ) -> (defaultValue: String?, options: [String]) {
        let lower = name.lowercased()
        if lower.contains("语言") || lower == "lang" || lower.contains("language") {
            return ("中文", ["中文", "英文", "日文", "双语对照"])
        }
        if lower.contains("语气") || lower.contains("风格") || lower.contains("tone") || lower.contains("style") {
            return ("专业简洁", ["专业简洁", "通俗易懂", "学术严谨", "轻松口语"])
        }
        if lower.contains("受众") || lower.contains("读者") || lower.contains("audience") || lower.contains("role") || lower.contains("角色") {
            return ("产品与研发团队", ["产品与研发团队", "业务高管", "初学者", "普通用户"])
        }
        if lower.contains("格式") || lower.contains("format") || lower.contains("output") {
            return ("Markdown 要点", ["Markdown 要点", "表格对比", "JSON", "分步清单"])
        }
        if lower.contains("长度") || lower.contains("字数") || lower.contains("length") {
            return ("300 字以内", ["100 字以内", "300 字以内", "800 字深度"])
        }
        if lower.contains("日期") || lower.contains("今天") || lower == "date" || lower == "today" {
            let fmt = DateFormatter()
            fmt.locale = Locale(identifier: "en_US_POSIX")
            fmt.dateFormat = "yyyy-MM-dd"
            let today = fmt.string(from: referenceDate)
            return (today, [today])
        }
        return (nil, [])
    }
}

/// 从提示词库选一个模板插入输入栏。无 `{{变量}}` 直接插入正文;有变量则先填值再插入渲染结果。
/// 支持 `{{变量名:默认值}}` 智能预设、快选胶囊与实时变量高亮预览。
struct PromptInsertSheet: View {
    /// 插入回调:把最终文本交给调用方填进输入框。
    let onInsert: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    @State private var library = PromptLibraryStore()
    @State private var filling: PromptTemplate?
    @State private var values: [String: String] = [:]
    @State private var query = ""

    private var filteredTemplates: [PromptTemplate] {
        let q = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !q.isEmpty else { return library.templates }
        return library.templates.filter {
            $0.title.localizedCaseInsensitiveContains(q) || $0.body.localizedCaseInsensitiveContains(q)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if let template = filling {
                    fillForm(template)
                } else {
                    templateList
                }
            }
            .navigationTitle(filling == nil ? "插入提示词" : "填充变量")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(filling == nil ? "取消" : "返回") {
                        if filling == nil { dismiss() } else { filling = nil }
                    }
                }
                if let template = filling {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("插入") {
                            onInsert(PromptVariableEngine.render(body: template.body, values: values))
                            dismiss()
                        }
                    }
                }
            }
        }
        #if os(iOS)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 540, minHeight: 460)
        #endif
    }

    @ViewBuilder
    private var templateList: some View {
        if library.templates.isEmpty {
            ContentUnavailableView("提示词库为空", systemImage: "text.badge.plus",
                                   description: Text("到 设置 ▸ 提示词库 里添加常用 Prompt"))
        } else {
            List(filteredTemplates) { t in
                let specs = PromptVariableEngine.extractVariables(from: t.body)
                Button {
                    if specs.isEmpty {
                        onInsert(t.body)
                        dismiss()
                    } else {
                        values = PromptVariableEngine.initialValues(for: specs)
                        filling = t
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(t.title).font(.body.weight(.semibold))
                        Text(t.body).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        if !specs.isEmpty {
                            Text("变量：" + specs.map { "{{\($0.name)}}" }.joined(separator: " "))
                                .font(.caption2).foregroundStyle(.tertiary)
                        }
                    }
                    .frame(maxWidth: .infinity, minHeight: TapTarget.chipHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .searchable(text: $query, prompt: "搜索提示词模板")
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
        }
    }

    private func fillForm(_ template: PromptTemplate) -> some View {
        let specs = PromptVariableEngine.extractVariables(from: template.body)
        let remaining = PromptVariableEngine.unfilledCount(specs: specs, values: values)
        let hasDefaultsToFill = specs.contains {
            ($0.effectiveDefault != nil)
                && (values[$0.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        return Form {
            Section {
                HStack(spacing: 8) {
                    Label(
                        remaining == 0 ? "所有变量已就绪" : "还剩 \(remaining) 个变量待填",
                        systemImage: remaining == 0 ? "checkmark.seal.fill" : "slider.horizontal.3"
                    )
                    .font(.caption.weight(.bold))
                    .foregroundStyle(remaining == 0 ? Color.green : Color.orange)

                    Spacer(minLength: 4)

                    if hasDefaultsToFill {
                        Button("填充智能默认") {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                values = PromptVariableEngine.fillMissingWithDefaults(specs: specs, current: values)
                            }
                        }
                        .font(.caption.weight(.semibold))
                    }
                }

                ForEach(specs) { spec in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Text(spec.name)
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.secondary)
                            if let def = spec.effectiveDefault,
                               (values[spec.name] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                Button("用「\(def)」") {
                                    values[spec.name] = def
                                }
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(Color.accentColor)
                                .buttonStyle(.plain)
                            }
                            Spacer(minLength: 0)
                            if !(values[spec.name] ?? "").isEmpty {
                                Button {
                                    values[spec.name] = ""
                                } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("清空变量 \(spec.name)")
                            }
                        }

                        TextField(
                            spec.effectiveDefault.map { "例如：\($0)" } ?? "输入 \(spec.name)",
                            text: Binding(
                                get: { values[spec.name] ?? "" },
                                set: { values[spec.name] = $0 }
                            )
                        )

                        if !spec.quickOptions.isEmpty {
                            ScrollView(.horizontal, showsIndicators: false) {
                                HStack(spacing: 6) {
                                    ForEach(spec.quickOptions, id: \.self) { opt in
                                        let isPicked = values[spec.name] == opt
                                        Button {
                                            values[spec.name] = opt
                                        } label: {
                                            Text(opt)
                                                .font(.caption2.weight(.semibold))
                                                .foregroundStyle(isPicked ? Color.white : Color.accentColor)
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(
                                                    isPicked ? Color.accentColor : Color.accentColor.opacity(0.11),
                                                    in: Capsule()
                                                )
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                            }
                        }
                    }
                    .padding(.vertical, 2)
                }
            } header: {
                Text("填充变量")
            }

            Section("实时高亮预览") {
                Text(PromptVariableEngine.highlightedPreview(body: template.body, values: values))
                    .font(.callout)
                    .lineSpacing(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }

            Section {
                Button {
                    onInsert(PromptVariableEngine.render(body: template.body, values: values))
                    dismiss()
                } label: {
                    Label("插入到输入框", systemImage: "text.insert")
                        .frame(maxWidth: .infinity, minHeight: TapTarget.chipHeight, alignment: .leading)
                }
            }
        }
        .formStyle(.grouped)
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
    }
}
