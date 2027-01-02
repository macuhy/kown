import SwiftUI

/// 小程序助手（Mini-App Bot）表单启动器：
/// 根据 `Persona.resolvedFormFields` 渲染 `{{变量}}` 结构化填空表单，实时预览并一键组装提示词，
/// 同时支持导出脱敏 `.kownbot` 分享包。
struct MiniAppFormLauncherView: View {
    let persona: Persona
    /// 提交组装后的提示词回调（由调用方填入输入框或直接发送）。
    let onLaunchPrompt: (String) -> Void
    /// 可选：直接发送回调；nil 时只提供「填入输入框」。
    var onSendDirectly: ((String) -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.duoLayoutContext) private var duoContext
    @State private var fieldValues: [String: String]
    @State private var validationError: String?
    @State private var exportNotice: String?

    private let tint = PersonaSettingsView.tint

    /// 7.6" 书本展开态：左栏表单 + 24pt 折痕槽 + 右栏实时组装预览。
    static func usesHingeSplitPreview(duoContext: iPhoneDuoLayoutContext) -> Bool {
        duoContext.hasVerticalHinge
    }

    init(
        persona: Persona,
        onLaunchPrompt: @escaping (String) -> Void,
        onSendDirectly: ((String) -> Void)? = nil
    ) {
        self.persona = persona
        self.onLaunchPrompt = onLaunchPrompt
        self.onSendDirectly = onSendDirectly
        var initial: [String: String] = [:]
        for field in persona.resolvedFormFields {
            initial[field.key] = field.defaultValue
        }
        _fieldValues = State(initialValue: initial)
    }

    private var fields: [MiniAppFormField] {
        persona.resolvedFormFields
    }

    private var assembledPrompt: String {
        persona.renderFormPrompt(values: fieldValues)
    }

    var body: some View {
        let splitPreview = Self.usesHingeSplitPreview(duoContext: duoContext)
        let contentInset: CGFloat = duoContext.isOuterCompact ? 14 : 20
        NavigationStack {
            ScrollView {
                Group {
                    if splitPreview {
                        PanelGridRowLayout(
                            columnCount: 2,
                            columnSpacing: iPhoneDuoSpec.innerHingeSafeGutter,
                            rowSpacing: 16,
                            equalizesRowHeights: false
                        ) {
                            formColumn
                            previewColumn
                        }
                        .padding(contentInset)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    } else {
                        VStack(alignment: .leading, spacing: 16) {
                            formColumn
                            previewColumn
                        }
                        .padding(contentInset)
                        .frame(maxWidth: 660, alignment: .leading)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
            #if os(iOS)
            .scrollDismissesKeyboard(.interactively)
            #endif
            .background(Color.platformWindowBackground)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    Divider()
                    actionBar
                        .padding(.horizontal, contentInset)
                        .padding(.vertical, 10)
                        .frame(maxWidth: splitPreview ? .infinity : 660)
                        .frame(maxWidth: .infinity)
                }
                .background(.regularMaterial)
            }
            .navigationTitle(persona.name.isEmpty ? "小程序助手" : persona.name)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                }
                ToolbarItem(placement: .automatic) {
                    Button {
                        copySanitizedKownBot()
                    } label: {
                        Label("复制 .kownbot", systemImage: "square.and.arrow.up")
                    }
                }
            }
        }
        #if os(iOS)
        .reclaimsStatusColumn()
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        #else
        .frame(minWidth: 520, minHeight: 500)
        #endif
    }

    private var formColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            botHeaderCard

            if !persona.starterPrompts.isEmpty {
                starterPromptsSection
            }

            if !fields.isEmpty {
                formFieldsSection
            } else {
                Text("此助手尚未配置结构化变量字段，可直接点选上方示例开场词，或在下方导出 .kownbot 分享包。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    private var previewColumn: some View {
        VStack(alignment: .leading, spacing: 12) {
            previewCard

            if let validationError {
                Label(validationError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
            }

            if let exportNotice {
                Label(exportNotice, systemImage: "checkmark.seal.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.green)
            }
        }
    }

    private var botHeaderCard: some View {
        HStack(alignment: .top, spacing: 12) {
            PersonaIconView(persona: persona, side: 44, tint: tint)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 6) {
                    Text(persona.name.isEmpty ? "小程序助手" : persona.name)
                        .font(.headline.weight(.bold))
                    if let mode = persona.preferredMode {
                        Label(mode.localizedDisplayName, systemImage: mode.symbol)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(mode.kownTint)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(mode.kownTint.opacity(0.12), in: Capsule())
                    }
                }
                if !persona.summary.isEmpty {
                    Text(persona.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.20), lineWidth: 1)
        }
    }

    private var starterPromptsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("快捷开场词")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(persona.starterPrompts, id: \.self) { starter in
                    Button {
                        if Persona.extractVariables(from: starter).isEmpty {
                            onLaunchPrompt(starter)
                            dismiss()
                        } else {
                            // 含变量的开场词，填充默认值提醒用户补全表单
                            validationError = nil
                        }
                    } label: {
                        Text(starter)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(minHeight: TapTarget.chipHeight)
                            .background(tint.opacity(0.11), in: Capsule())
                            .foregroundStyle(tint)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var formFieldsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("填写结构化参数", systemImage: "list.bullet.rectangle.portrait")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(tint)

            ForEach(fields) { field in
                fieldRow(field)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        }
    }

    @ViewBuilder
    private func fieldRow(_ field: MiniAppFormField) -> some View {
        let binding = Binding<String>(
            get: { fieldValues[field.key] ?? field.defaultValue },
            set: {
                fieldValues[field.key] = $0
                validationError = nil
            }
        )
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 4) {
                Text(field.label)
                    .font(.caption.weight(.bold))
                if field.required {
                    Text("*")
                        .font(.caption.weight(.black))
                        .foregroundStyle(.red)
                }
                Spacer()
                Text("{{\(field.key)}}")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.tertiary)
            }

            switch field.kind {
            case .text:
                TextField(field.placeholder.isEmpty ? "请输入\(field.label)" : field.placeholder, text: binding)
                    .textFieldStyle(.roundedBorder)
            case .multiline:
                TextEditor(text: binding)
                    .frame(minHeight: 72)
                    .padding(6)
                    .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    }
            case .select:
                let options = field.options.isEmpty ? ["默认"] : field.options
                WrappingHStack(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(options, id: \.self) { opt in
                        let active = (fieldValues[field.key] ?? field.defaultValue) == opt
                        Button {
                            fieldValues[field.key] = opt
                            validationError = nil
                        } label: {
                            Text(opt)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(active ? .white : .primary)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .frame(minHeight: TapTarget.chipHeight)
                                .background(active ? tint : Color.platformControlBackground.opacity(0.75), in: Capsule())
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            case .toggle:
                Toggle(field.placeholder.isEmpty ? field.label : field.placeholder, isOn: Binding(
                    get: {
                        let raw = (fieldValues[field.key] ?? field.defaultValue).lowercased()
                        return raw == "true" || raw == "是" || raw == "1" || raw == "yes"
                    },
                    set: { isOn in
                        fieldValues[field.key] = isOn ? "是" : "否"
                    }
                ))
                .tint(tint)
            }
        }
    }

    private var previewCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("组装预览", systemImage: "text.viewfinder")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            Text(assembledPrompt.isEmpty ? "填写上方参数后，这里将实时生成最终提问文本。" : assembledPrompt)
                .font(.callout)
                .foregroundStyle(assembledPrompt.isEmpty ? .tertiary : .primary)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(12)
                .background(Color.platformControlBackground.opacity(0.55), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
    }

    private var actionBar: some View {
        HStack(spacing: 10) {
            Button {
                submit(sendNow: false)
            } label: {
                Label("填入输入框", systemImage: "square.and.pencil")
                    .frame(maxWidth: .infinity, minHeight: TapTarget.chipHeight ?? 32)
            }
            .buttonStyle(.borderedProminent)
            .tint(tint)

            if onSendDirectly != nil {
                Button {
                    submit(sendNow: true)
                } label: {
                    Label("立即发送", systemImage: "paperplane.fill")
                        .frame(maxWidth: .infinity, minHeight: TapTarget.chipHeight ?? 32)
                }
                .buttonStyle(.borderedProminent)
                .tint(.blue)
            }
        }
    }

    private func submit(sendNow: Bool) {
        let missing = persona.missingRequiredFields(values: fieldValues)
        if !missing.isEmpty {
            let names = missing.map(\.label).joined(separator: "、")
            validationError = "请先填写必填项：\(names)"
            return
        }
        let finalPrompt = assembledPrompt
        guard !finalPrompt.isEmpty else {
            validationError = "组装结果为空，请至少填写一项内容"
            return
        }
        if sendNow, let onSendDirectly {
            onSendDirectly(finalPrompt)
        } else {
            onLaunchPrompt(finalPrompt)
        }
        dismiss()
    }

    private func copySanitizedKownBot() {
        let (pkg, report) = persona.exportKownBotPackage(sanitization: ExportSanitizer.defaultOptions)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        guard let data = try? encoder.encode(pkg),
              let json = String(data: data, encoding: .utf8) else {
            return
        }
        Platform.copyText(json)
        exportNotice = "已复制脱敏 .kownbot JSON 包（\(report.summaryText)）"
    }
}
