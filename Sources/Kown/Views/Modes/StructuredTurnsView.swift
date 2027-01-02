import SwiftUI

/// 结构化 JSON 校验增强诊断工具（纯函数，便于单测验证缺失必填键、字段计数与压缩 JSON 生成）。
enum StructuredValidationDiagnostics {
    struct Summary: Equatable, Sendable {
        let isValid: Bool
        let keyCount: Int
        let missingRequiredKeys: [String]
        let extraKeys: [String]
        let minifiedJSON: String?
        let statusCaption: String
    }

    nonisolated static func analyze(rawText: String, schema: String) -> Summary {
        let validation = StructuredOutput.validate(responseText: rawText, schema: schema)
        let requiredKeys = StructuredOutput.requiredTopLevelKeys(from: schema)
        let sourceForParse = validation.prettyJSON ?? rawText
        guard let data = sourceForParse.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) else {
            return Summary(
                isValid: false,
                keyCount: 0,
                missingRequiredKeys: requiredKeys,
                extraKeys: [],
                minifiedJSON: nil,
                statusCaption: validation.error ?? "JSON 解析失败"
            )
        }

        let minified: String? = (try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]))
            .flatMap { String(data: $0, encoding: .utf8) }

        if let dict = obj as? [String: Any] {
            let present = Set(dict.keys)
            let requiredSet = Set(requiredKeys)
            let missing = requiredKeys.filter { !present.contains($0) }
            let extra = dict.keys.filter { !requiredSet.contains($0) }.sorted()
            let caption: String
            if validation.isValid {
                caption = "校验通过 · \(dict.count) 字段"
            } else if !missing.isEmpty {
                caption = "缺少必填字段 \(missing.count) 项"
            } else {
                caption = validation.error ?? "校验未通过"
            }
            return Summary(
                isValid: validation.isValid,
                keyCount: dict.count,
                missingRequiredKeys: missing,
                extraKeys: extra,
                minifiedJSON: minified,
                statusCaption: caption
            )
        }

        return Summary(
            isValid: validation.isValid,
            keyCount: 0,
            missingRequiredKeys: requiredKeys,
            extraKeys: [],
            minifiedJSON: minified,
            statusCaption: validation.isValid ? "JSON 有效" : (validation.error ?? "根结构非对象")
        )
    }
}

/// Structured 模式:顶部一个 JSON Schema 编辑器,下面每个 turn = 用户问题 +
/// 各启用模型按 schema 返回的「结构化 JSON」并排对照。每张卡片自带校验(剥围栏 → 解析 →
/// 必须键检查),解析失败回退展示原文 + 错误角标。
struct StructuredTurnsView: View {
    @Bindable var viewModel: AppViewModel
    let conversation: Conversation
    let liveStates: [UUID: ResponseState]
    let livePrompt: String?
    var liveImages: [TurnImage] = []
    let livePanel: [ProviderConfig]
    /// 历史 turn 的编辑 / 追问 / 导出 / 分享动作(由父视图注入)。
    var onEditTurn: ((UUID) -> Void)? = nil
    var onFollowUpTurn: ((UUID) -> Void)? = nil
    var onExportTurn: ((UUID) -> Void)? = nil
    var onShareTurn: ((UUID) -> Void)? = nil
    /// 空会话滚动区高度。0 表示还没测到，编辑器保持原来的高度。
    var availableHeight: CGFloat = 0

    @State private var collapsedTurns: Set<UUID> = []
    /// 每轮是否切换到「字段对照表(Field Matrix)」视图模式。
    @State private var matrixModeTurns: Set<UUID> = []
    @State private var schemaDraft: String = ""
    @State private var schemaLoadedForConv: UUID?
    /// 会话已有轮次时 Schema 编辑器默认折叠，用户可手动切换展开/收起。
    @State private var schemaExpandedOverride: Bool? = nil
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度。Duo 内屏虽是 regular，侧栏占宽后聊天列可能不够并排两块回答。
    @Environment(\.chatColumnWidth) private var chatColumnWidth

    /// 会话已有轮次时默认折叠 Schema 编辑器为单行摘要胶囊，省出约 300pt 首屏空间。
    static func shouldCollapseSchemaByDefault(turnCount: Int) -> Bool {
        turnCount > 0
    }

    /// 窄列（< 460pt 或 compact）采用「按字段堆叠卡片（Field-First Card）」避免横向滚动丢失字段路径。
    static func usesFieldFirstCardLayout(
        columnWidth: CGFloat,
        horizontalSizeClass: UserInterfaceSizeClass?
    ) -> Bool {
        if horizontalSizeClass == .compact { return true }
        return columnWidth.isFinite && columnWidth > 0 && columnWidth < 460
    }

    private var isSchemaEditorCollapsed: Bool {
        if let override = schemaExpandedOverride {
            return !override
        }
        return Self.shouldCollapseSchemaByDefault(turnCount: conversation.turns.count)
    }

    private var stacksVertically: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(
            horizontal: hSizeClass,
            columnWidth: chatColumnWidth
        )
        #else
        return false
        #endif
    }

    private var turnSpacing: CGFloat { stacksVertically ? 16 : 22 }
    private var horizontalPadding: CGFloat { stacksVertically ? 10 : 18 }
    private var verticalPadding: CGFloat {
        // 外屏横屏先收掉上下留白，Schema 校验行才能停在模型条上方。
        if usesCompactEditor { return 4 }
        return stacksVertically ? 12 : 18
    }

    /// 滚动区很矮时收起说明并压低编辑器，避免模型条切掉 JSON 下半截。
    private var usesCompactEditor: Bool {
        EmptyStateLayout.usesCompactStructuredEditor(availableHeight: availableHeight)
    }

    /// 普通 iPhone 横屏比 Duo 外屏横屏更矮。编辑器再收一行，校验结果才能停在模型条上方。
    private var usesTightEditor: Bool {
        EmptyStateLayout.usesTightStructuredEditor(availableHeight: availableHeight)
    }

    /// 竖屏滚动区够高时加高编辑器，默认 Schema 的最后一行不再被切成半截。
    private var usesTallEditor: Bool {
        EmptyStateLayout.usesTallStructuredEditor(availableHeight: availableHeight)
    }

    /// 内屏竖屏列更窄，同一段 Schema 会折成更多行。
    private var usesNarrowSchemaColumn: Bool {
        EmptyStateLayout.usesNarrowStructuredEditorColumn(columnWidth: chatColumnWidth)
    }

    /// 编辑器高度。最矮窗口只留一行，完整 Schema 仍可在框里滚动。
    private var schemaEditorHeight: CGFloat {
        if usesTightEditor { return 28 }
        if usesCompactEditor { return 52 }
        if usesTallEditor { return usesNarrowSchemaColumn ? 270 : 210 }
        return 120
    }

    /// 竖屏加高后仍给编辑器一个上限，避免长 Schema 把校验行推出首屏。
    private var schemaEditorMaxHeight: CGFloat {
        if usesCompactEditor { return schemaEditorHeight }
        if usesTallEditor { return usesNarrowSchemaColumn ? 300 : 240 }
        return 260
    }

    private var structuredTint: Color {
        Color(red: 0.36, green: 0.42, blue: 0.92)
    }

    var body: some View {
        let listStage = LazyVStack(alignment: .leading, spacing: turnSpacing) {
            eraseView(schemaEditorCard)
            ForEach(conversation.turns) { turn in
                // 显式稳定身份:切换会话时 conversation 整体替换,靠 turn.id 让 SwiftUI 做增量 diff,避免全量重建。
                eraseView(historicalTurn(turn))
                    .id(turn.id)
                // 「全新上下文」截断点:分隔线提示以上轮次不再随请求发送,可点击撤销。
                if conversation.contextCutoffTurnID == turn.id {
                    ContextCutoffDivider { viewModel.clearContextCutoff() }
                }
            }
            if let livePrompt {
                eraseView(liveTurn(prompt: livePrompt))
            }
        }
        .padding(.horizontal, horizontalPadding)
        .padding(.vertical, verticalPadding)

        eraseView(listStage)
            .onAppear { loadSchemaIfNeeded() }
            .onChange(of: conversation.id) { _, _ in loadSchemaIfNeeded(force: true) } // pragma: allowlist secret
    }

    /// 切会话 / 首次出现时,把会话里的 schema 灌进编辑草稿。
    private func loadSchemaIfNeeded(force: Bool = false) {
        if force || schemaLoadedForConv != conversation.id {
            schemaDraft = conversation.structuredSchema ?? StructuredOutput.defaultSchema
            schemaLoadedForConv = conversation.id
            schemaExpandedOverride = nil
        }
    }

    // MARK: - Schema 编辑器

    @ViewBuilder
    private var schemaEditorCard: some View {
        if isSchemaEditorCollapsed {
            collapsedSchemaBanner
        } else {
            expandedSchemaEditorCard
        }
    }

    private var collapsedSchemaBanner: some View {
        let hasError = (viewModel.structuredSchemaError ?? StructuredOutput.schemaError(schemaDraft)) != nil
        let keys = StructuredOutput.requiredTopLevelKeys(from: schemaDraft)
        let statusTint: Color = hasError ? .orange : .green
        let statusLabel = hasError ? "有误" : "合法"
        let fieldsSummary = keys.isEmpty ? "自定义结构" : "\(keys.count) 字段"

        let row = HStack(spacing: 8) {
            Image(systemName: "curlybraces")
                .font(.caption.weight(.bold))
                .foregroundStyle(structuredTint)
            Text("JSON Schema · \(statusLabel) · \(fieldsSummary)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.primary)
                .lineLimit(1)
                .truncationMode(.tail)
            Circle()
                .fill(statusTint)
                .frame(width: 6, height: 6)
            Spacer(minLength: 4)
            Label("编辑", systemImage: "chevron.down")
                .font(.caption2.weight(.bold))
                .foregroundStyle(structuredTint)
                .padding(.horizontal, 9)
                .padding(.vertical, 4)
                .background(structuredTint.opacity(0.12), in: Capsule())
                .fixedSize()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: TapTarget.chipHeight, alignment: .leading)

        return Button {
            withAnimation(.easeInOut(duration: 0.18)) { schemaExpandedOverride = true }
        } label: {
            eraseView(row)
                .background(Color.platformControlBackground.opacity(0.55), in: Capsule())
                .overlay { Capsule().strokeBorder(structuredTint.opacity(0.24), lineWidth: 1) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("展开 JSON Schema 编辑器")
    }

    private var expandedSchemaEditorCard: some View {
        ModeTurnCard(
            title: "JSON Schema",
            // 矮窗口去掉说明行，编辑器和校验结果才能整段停在输入坞上方。
            subtitle: usesCompactEditor ? "" : "定义结构,各模型将严格按此返回 JSON",
            icon: "curlybraces",
            tint: structuredTint
        ) {
            VStack(alignment: .leading, spacing: usesCompactEditor ? 6 : 10) {
                if !conversation.turns.isEmpty {
                    HStack {
                        Spacer(minLength: 0)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) { schemaExpandedOverride = false }
                        } label: {
                            let pill = Label("收起 Schema", systemImage: "chevron.up")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(structuredTint)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 4)
                                .background(structuredTint.opacity(0.12), in: Capsule())

                            eraseView(pill)
                                .frame(minHeight: TapTarget.chipHeight)
                                .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                // 外屏横屏高度不够同时放下预设和校验行。预设仍可滚动查看，首屏先留给编辑器和校验结果。
                if !usesCompactEditor {
                // 预设模板
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(StructuredOutput.presets) { preset in
                            let isSelected = schemaDraft.trimmingCharacters(in: .whitespacesAndNewlines)
                                == preset.schema.trimmingCharacters(in: .whitespacesAndNewlines)
                            Button {
                                schemaDraft = preset.schema
                                viewModel.setStructuredSchema(preset.schema)
                            } label: {
                                let presetBase = Text(preset.title)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(isSelected ? Color.white : structuredTint)
                                    .lineLimit(1)
                                    .padding(.horizontal, 11)

                                eraseView(presetBase)
                                    .padding(.vertical, 6)
                                    .background(
                                        isSelected ? structuredTint : structuredTint.opacity(0.12),
                                        in: Capsule()
                                    )
                                    .overlay {
                                        Capsule().strokeBorder(structuredTint.opacity(isSelected ? 0.0 : 0.24), lineWidth: 1)
                                    }
                                    .fixedSize()
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 1)
                }
                }

                // schema 文本编辑器
                let editorBase = TextEditor(text: $schemaDraft)
                    .font(.system(usesCompactEditor ? .caption : .callout, design: .monospaced))
                    // 外屏横屏只留两行编辑高度。普通 iPhone 横屏再收成一行，校验行才不会落到输入坞下面。
                    // 完整 Schema 仍可在编辑器里滚动查看。
                    .frame(minHeight: schemaEditorHeight, maxHeight: schemaEditorMaxHeight)
                    .scrollContentBackground(.hidden)
                    .padding(usesTightEditor ? 4 : 8)

                eraseView(editorBase)
                    .background(Color.platformControlBackground.opacity(0.5),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(structuredTint.opacity(0.20), lineWidth: 1)
                    }
                    .onChange(of: schemaDraft) { _, newValue in
                        viewModel.setStructuredSchema(newValue)
                    }

                // 实时合法性提示
                schemaStatusBar
            }
        }
    }

    @ViewBuilder
    private var schemaStatusBar: some View {
        if let err = viewModel.structuredSchemaError ?? StructuredOutput.schemaError(schemaDraft) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label("Schema 有误", systemImage: "exclamationmark.triangle.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.orange)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.orange.opacity(0.12), in: Capsule())
                    .fixedSize()
                Text(err)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(usesCompactEditor ? 1 : 2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        } else {
            let keys = StructuredOutput.requiredTopLevelKeys(from: schemaDraft)
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Label("Schema 合法", systemImage: "checkmark.seal.fill")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.green)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(Color.green.opacity(0.12), in: Capsule())
                    .fixedSize()
                if !keys.isEmpty {
                    Text("字段：\(keys.joined(separator: "、"))")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(usesCompactEditor ? 1 : 2)
                        .truncationMode(.tail)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Spacer(minLength: 0)
                }
            }
        }
    }

    // MARK: - 历史轮

    private func historicalTurn(_ turn: Turn) -> some View {
        let isCollapsed = collapsedTurns.contains(turn.id)
        let schema = conversation.structuredSchema ?? StructuredOutput.defaultSchema
        let validCount = turn.orderedPanelConfigs.filter { cfg in
            let raw = turn.responses[cfg.id.uuidString] ?? ""
            guard turn.errors[cfg.id.uuidString] == nil,
                  !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
            return StructuredOutput.validate(responseText: raw, schema: schema).isValid
        }.count
        let total = turn.orderedPanelConfigs.count
        return ModeTurnCard(
            title: ConversationMode.structured.turnCardTitle,
            subtitle: isCollapsed ? TurnFold.preview(turn) : "各模型按结构约定返回 JSON，已自动校验",
            icon: "curlybraces",
            tint: structuredTint,
            collapsed: isCollapsed,
            summaryMeta: TurnFold.summaryMeta(
                panelCount: total,
                imageCount: turn.images?.count ?? 0,
                badge: total > 0 ? "\(validCount)/\(total) 有效" : nil
            ),
            onToggleCollapse: { TurnFold.toggle(turn.id, in: &collapsedTurns) }
        ) {
            PromptBubble(prompt: turn.prompt, timestamp: turn.timestamp, images: turn.images ?? [],
                         onFork: { viewModel.forkConversation(fromTurnID: turn.id) },
                         onEdit: onEditTurn.map { f in { f(turn.id) } },
                         onFollowUp: onFollowUpTurn.map { f in { f(turn.id) } },
                         onExportReport: onExportTurn.map { f in { f(turn.id) } },
                         onShareImage: onShareTurn.map { f in { f(turn.id) } })
            let showMatrixToggle = turn.orderedPanelConfigs.count >= 2
            let inMatrixMode = showMatrixToggle && matrixModeTurns.contains(turn.id)
            if showMatrixToggle {
                structuredViewModeToggle(turnID: turn.id, inMatrixMode: inMatrixMode)
            }
            if inMatrixMode {
                StructuredFieldMatrixView(
                    turn: turn,
                    schema: schema,
                    tint: structuredTint
                )
            } else {
                panelGrid(count: turn.orderedPanelConfigs.count) {
                    ForEach(turn.orderedPanelConfigs) { cfg in
                        let key = cfg.id.uuidString
                        StructuredResultCard(
                            config: cfg,
                            rawText: turn.responses[key] ?? "",
                            error: turn.errors[key],
                            streaming: false,
                            schema: schema,
                            tint: accentColor(cfg),
                            symbol: providerSymbol(cfg),
                            onRetry: turn.errors[key] != nil ? {
                                viewModel.retryProvider(turnID: turn.id, configID: cfg.id)
                            } : nil,
                            isRetrying: viewModel.isRetrying(turnID: turn.id, configID: cfg.id)
                        )
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func liveTurn(prompt: String) -> some View {
        let schema = conversation.structuredSchema ?? StructuredOutput.defaultSchema
        return ModeTurnCard(
            title: ConversationMode.structured.turnCardTitle,
            subtitle: "\(livePanel.count) 个模型正在生成结构化结果",
            icon: "curlybraces",
            tint: structuredTint,
            isLive: true // pragma: allowlist secret
        ) {
            PromptBubble(prompt: prompt, timestamp: Date(), images: liveImages)
            panelGrid(count: livePanel.count) {
                ForEach(livePanel) { cfg in
                    if let state = liveStates[cfg.id] {
                        LiveStructuredResultCard(
                            config: cfg,
                            state: state,
                            schema: schema,
                            tint: accentColor(cfg),
                            symbol: providerSymbol(cfg)
                        )
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
    }

    private func structuredViewModeToggle(turnID: UUID, inMatrixMode: Bool) -> some View {
        HStack(spacing: 4) {
            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    _ = matrixModeTurns.remove(turnID)
                }
            } label: {
                Label("JSON 卡片", systemImage: "rectangle.grid.2x2")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(!inMatrixMode ? Color.white : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background {
                        if !inMatrixMode { Capsule().fill(structuredTint) }
                    }
            }
            .buttonStyle(.plain)

            Button {
                withAnimation(.easeInOut(duration: 0.16)) {
                    _ = matrixModeTurns.insert(turnID)
                }
            } label: {
                Label("字段对照表", systemImage: "tablecells")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(inMatrixMode ? Color.white : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background {
                        if inMatrixMode { Capsule().fill(structuredTint) }
                    }
            }
            .buttonStyle(.plain)
        }
        .padding(3)
        .background(Color.secondary.opacity(0.10), in: Capsule())
    }

    @ViewBuilder
    private func panelGrid<Content: View>(count: Int, @ViewBuilder content: () -> Content) -> some View {
        if stacksVertically {
            VStack(alignment: .leading, spacing: 14) { content() }
        } else {
            AdaptivePanelGrid(minColumnWidth: 460, dualColumnThreshold: 520, count: count) { content() }
        }
    }

    // MARK: - 小工具

    private func accentColor(_ cfg: ProviderConfig) -> Color {
        switch cfg.kind {
        case .openAICompatible: return Color(red: 0.06, green: 0.64, blue: 0.50)
        case .anthropic:        return Color(red: 0.83, green: 0.38, blue: 0.18)
        case .gemini:           return Color(red: 0.26, green: 0.52, blue: 0.96)
        case .cliCommand:       return Color(red: 0.55, green: 0.45, blue: 0.78)
        case .appleFM:          return Color(red: 0.78, green: 0.40, blue: 0.86)
        }
    }

    private func providerSymbol(_ cfg: ProviderConfig) -> String {
        switch cfg.kind {
        case .openAICompatible: return "sparkles"
        case .anthropic:        return "text.book.closed"
        case .gemini:           return "diamond.fill"
        case .cliCommand:       return "terminal"
        case .appleFM:          return "apple.logo"
        }
    }
}

/// 隔离直播态结构化卡片的流式观察孤岛：
/// 4 路模型并发吐字时各自仅刷新自身 `LiveStructuredResultCard`，彻底切断父级 `StructuredTurnsView.body` 与历史轮次的观察依赖。
@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

private struct LiveStructuredResultCard: View {
    let config: ProviderConfig
    let state: ResponseState
    let schema: String
    let tint: Color
    let symbol: String

    private var isStreaming: Bool {
        if case .streaming = state.phase { return true } // pragma: allowlist secret
        return false
    }

    private var errorMessage: String? {
        if case .failed(let m) = state.phase { return m }
        return nil
    }

    var body: some View {
        StructuredResultCard(
            config: config,
            rawText: state.text,
            error: errorMessage,
            streaming: isStreaming,
            schema: schema,
            tint: tint,
            symbol: symbol
        )
    }
}

/// 单个模型的结构化结果卡片:头部模型名 + 校验角标;主体为美化后的 JSON(成功)或原文(失败兜底)。
private struct StructuredResultCard: View {
    let config: ProviderConfig
    let rawText: String
    let error: String?
    let streaming: Bool
    let schema: String
    let tint: Color
    let symbol: String
    var onRetry: (() -> Void)? = nil
    var isRetrying: Bool = false
    @State private var copiedJSON = false
    @State private var copiedMinified = false
    @Environment(\.horizontalSizeClass) private var hSizeClass
    /// 对话列实测宽度，窄聊天列里结构化结果卡也走紧凑间距。
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    /// 多模型网格中单卡估算宽度（Duo 内屏双列约 270–350pt）。
    @Environment(\.panelColumnWidth) private var panelColumnWidth

    private var isCompact: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(
            horizontal: hSizeClass,
            columnWidth: chatColumnWidth
        )
        #else
        return false
        #endif
    }

    /// 外屏单列或 Duo 内屏双列窄卡（< 360pt）启用窄卡头部与间距优化，消除文字挤压。
    private var isNarrowCard: Bool {
        isCompact || (panelColumnWidth > 0 && panelColumnWidth < 360)
    }

    private func computeValidation() -> StructuredOutput.ValidationResult? {
        // 流式过程中不校验(JSON 还没拼完),只在完成且有内容时算。
        guard !streaming, !rawText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return nil }
        return StructuredOutput.validate(responseText: rawText, schema: schema)
    }

    private func statusAccentColor(for validation: StructuredOutput.ValidationResult?) -> Color {
        if streaming { return tint }
        if error != nil { return .red }
        if let v = validation { return v.isValid ? .green : .orange }
        return tint
    }

    var body: some View {
        // 单次 body 求值仅执行一次 JSON Schema 校验并向下透传，消除单帧重复 4 次 JSON 解析。
        let resolvedValidation = computeValidation()
        let accent = statusAccentColor(for: resolvedValidation)
        let corner: CGFloat = isNarrowCard ? 16 : 18
        VStack(alignment: .leading, spacing: 0) {
            // 顶部校验状态色条：一眼区分通过（绿）/ 缺键（橙）/ 失败（红）。
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [accent.opacity(0.90), accent.opacity(0.28)],
                        startPoint: .leading,
                        endPoint: .trailing
                    )
                )
                .frame(height: 3.5)

            VStack(alignment: .leading, spacing: isNarrowCard ? 9 : 11) {
                header(validation: resolvedValidation)
                Rectangle()
                    .fill(Color.primary.opacity(0.06))
                    .frame(height: 1)

                if let error {
                    ResponseErrorDiagnosisCard(
                        errorMessage: error,
                        tint: tint,
                        onRetry: onRetry,
                        isRetrying: isRetrying
                    )
                } else if streaming {
                    Text(rawText.isEmpty ? "正在生成 JSON…" : rawText)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(rawText.isEmpty ? .tertiary : .secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .textSelection(.enabled)
                } else if let v = resolvedValidation {
                    resultBody(v)
                } else {
                    Text("(空响应)")
                        .font(.body)
                        .foregroundStyle(.tertiary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .padding(isNarrowCard ? 11 : 14)
        }
        .background(
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(Color.platformControlBackground.opacity(0.55))
        )
        .clipShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(accent.opacity(0.24), lineWidth: 1)
        }
    }

    private func header(validation: StructuredOutput.ValidationResult?) -> some View {
        Group {
            if isNarrowCard {
                stackedHeader(validation: validation)
            } else {
                ViewThatFits(in: .horizontal) {
                    wideHeader(validation: validation)
                    stackedHeader(validation: validation)
                }
            }
        }
    }

    private func wideHeader(validation: StructuredOutput.ValidationResult?) -> some View {
        HStack(spacing: 8) {
            providerGlyph
            VStack(alignment: .leading, spacing: 2) {
                Text(config.displayName)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                Text(config.model)
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            Spacer(minLength: 6)
            statusBadge(validation: validation)
        }
    }

    private func stackedHeader(validation: StructuredOutput.ValidationResult?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                providerGlyph
                Text(config.displayName)
                    .font(.caption.weight(.bold))
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
                statusBadge(validation: validation)
            }
            Text(config.model)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.middle)
        }
    }

    private var providerGlyph: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .fill(LinearGradient(colors: [tint.opacity(0.9), tint.opacity(0.5)],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: isCompact ? 24 : 26, height: isCompact ? 24 : 26)
    }

    @ViewBuilder
    private func statusBadge(validation: StructuredOutput.ValidationResult?) -> some View {
        if streaming {
            HStack(spacing: 5) {
                ProgressView().controlSize(.small)
                Text("生成中")
            }
            .font(.caption2.weight(.semibold))
            .foregroundStyle(tint)
            .fixedSize()
        } else if error != nil {
            badge("失败", color: .red, symbol: "xmark.octagon.fill")
        } else if let v = validation {
            if v.isValid {
                badge("JSON 有效", color: .green, symbol: "checkmark.seal.fill")
            } else {
                badge("校验未通过", color: .orange, symbol: "exclamationmark.triangle.fill")
            }
        }
    }

    private func badge(_ text: String, color: Color, symbol: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
            .fixedSize()
    }

    @ViewBuilder
    private func resultBody(_ v: StructuredOutput.ValidationResult) -> some View {
        let diag = StructuredValidationDiagnostics.analyze(rawText: rawText, schema: schema)
        // 校验未通过(JSON 解析失败或缺键)时,先给一条诊断警告 + 缺失必填键胶囊,再尽量展示已解析/原始内容。
        if !v.isValid {
            VStack(alignment: .leading, spacing: 6) {
                if let err = v.error {
                    Label(err, systemImage: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(.orange)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                if !diag.missingRequiredKeys.isEmpty {
                    WrappingHStack(horizontalSpacing: 5, verticalSpacing: 4) {
                        ForEach(diag.missingRequiredKeys, id: \.self) { missingKey in
                            Text("缺: \(missingKey)")
                                .font(.system(.caption2, design: .monospaced).weight(.bold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                        }
                    }
                }
            }
            .padding(8)
            .background(Color.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        let shown = v.prettyJSON ?? rawText
        ScrollView(.horizontal, showsIndicators: false) {
            Text(shown)
                .font(.system(isNarrowCard ? .caption : .callout, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .fixedSize(horizontal: false, vertical: true) // pragma: allowlist secret
        }
        .padding(isNarrowCard ? 9 : 11)
        .background(
            Color.platformTextBackground.opacity(0.45),
            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
        HStack(spacing: 8) {
            Text(diag.keyCount > 0 ? "\(diag.keyCount) 字段 · \(shown.utf16.count) 字" : "\(shown.utf16.count) 字符")
                .font(.caption2.weight(.medium).monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
            Spacer(minLength: 4)
            if let minified = diag.minifiedJSON {
                Button {
                    Platform.copyText(minified)
                    withAnimation(.easeInOut(duration: 0.16)) { copiedMinified = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation(.easeInOut(duration: 0.16)) { copiedMinified = false }
                    }
                } label: {
                    let miniBase = Label(copiedMinified ? "已复制" : "压缩", systemImage: copiedMinified ? "checkmark" : "arrow.down.right.and.arrow.up.left")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(copiedMinified ? .green : .secondary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                    eraseView(miniBase)
                        .frame(minHeight: TapTarget.chipHeight)
                        .background((copiedMinified ? Color.green : Color.secondary).opacity(0.10), in: Capsule())
                        .fixedSize()
                }
                .buttonStyle(.plain)
                .accessibilityLabel("复制压缩 JSON")
            }
            Button {
                Platform.copyText(shown)
                withAnimation(.easeInOut(duration: 0.16)) { copiedJSON = true }
                Task { @MainActor in
                    try? await Task.sleep(for: .seconds(1.4))
                    withAnimation(.easeInOut(duration: 0.16)) { copiedJSON = false }
                }
            } label: {
                let copyBase = Label(copiedJSON ? "已复制" : "复制 JSON", systemImage: copiedJSON ? "checkmark" : "doc.on.doc")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(copiedJSON ? .green : .secondary)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 5)

                eraseView(copyBase)
                    .frame(minHeight: TapTarget.chipHeight)
                    .background((copiedJSON ? Color.green : Color.secondary).opacity(0.11), in: Capsule())
                    .fixedSize()
            }
            .buttonStyle(.plain)
            .accessibilityLabel("复制格式化 JSON")
        }
    }
}

/// Structured 模式的「字段对照表（Field Matrix）」视图:
/// 将多模型 JSON 顶层与嵌套键值按行并排对照,自动高亮取值不一致的冲突字段,
/// 并支持逐字段点击勾选模型取值实时合成共识 JSON。
private struct StructuredFieldMatrixView: View {
    let turn: Turn
    let schema: String
    let tint: Color

    @State private var onlyConflicts = false
    /// 用户逐字段选择的取值来源: fieldPath → providerID。
    @State private var selections: [String: String] = [:]
    @State private var copiedConsensus = false
    @State private var copiedFieldPath: String? = nil
    @State private var measuredRowHeights: [String: CGFloat] = [:]
    @Environment(\.chatColumnWidth) private var chatColumnWidth
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    private var conflictColor: Color { Color(red: 0.88, green: 0.45, blue: 0.14) }
    private var agreeColor: Color { Color(red: 0.16, green: 0.62, blue: 0.40) }

    private var usesFieldFirstCards: Bool {
        StructuredTurnsView.usesFieldFirstCardLayout(
            columnWidth: chatColumnWidth,
            horizontalSizeClass: horizontalSizeClass
        )
    }

    private var matrix: StructuredFieldMatrix.MatrixResult {
        let inputs = turn.orderedPanelConfigs.map { cfg in
            StructuredFieldMatrix.ModelJSONInput(
                providerID: cfg.id.uuidString,
                modelName: cfg.displayName,
                rawText: turn.responses[cfg.id.uuidString] ?? ""
            )
        }
        return StructuredFieldMatrix.build(inputs: inputs, schema: schema)
    }

    var body: some View {
        let result = matrix
        let visibleRows = onlyConflicts ? result.rows.filter(\.hasConflict) : result.rows
        let consensusJSON = StructuredFieldMatrix.synthesizeConsensusJSON(
            rows: result.rows,
            selections: selections
        )

        VStack(alignment: .leading, spacing: 12) {
            // 顶部统计与筛选条（ViewThatFits 防窄列截断，按钮满足 44pt 热区）
            matrixHeaderBar(result: result)

            if result.rows.isEmpty {
                Text("当前各模型回答中未能解析出可对照的 JSON 字段。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else if visibleRows.isEmpty {
                Label("所有字段在各模型间取值完全一致，没有冲突字段。", systemImage: "checkmark.seal.fill")
                    .font(.caption)
                    .foregroundStyle(agreeColor)
                    .padding(10)
            } else if usesFieldFirstCards {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(visibleRows) { row in
                        eraseView(fieldFirstCardView(row: row, columns: result.columns))
                    }
                }
            } else {
                // 宽屏矩阵：冻结左侧 fieldPath 首列，右侧各模型列独立横向滚动。
                frozenColumnMatrixView(rows: visibleRows, columns: result.columns)
            }

            // 合成共识 JSON 预览与复制
            if !result.rows.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Label("逐字段合成共识 JSON", systemImage: "wand.and.stars")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(tint)
                        Spacer(minLength: 4)
                        if !selections.isEmpty {
                            Button("重置默认") {
                                withAnimation(.easeInOut(duration: 0.14)) { selections.removeAll() }
                            }
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .buttonStyle(.plain)
                        }
                        Button {
                            Platform.copyText(consensusJSON)
                            withAnimation(.easeInOut(duration: 0.16)) { copiedConsensus = true }
                            Task { @MainActor in
                                try? await Task.sleep(for: .seconds(1.5))
                                withAnimation(.easeInOut(duration: 0.16)) { copiedConsensus = false }
                            }
                        } label: {
                            Label(copiedConsensus ? "已复制共识 JSON" : "复制共识 JSON",
                                  systemImage: copiedConsensus ? "checkmark" : "doc.on.doc")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(copiedConsensus ? .green : tint)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .frame(minHeight: TapTarget.chipHeight)
                                .background((copiedConsensus ? Color.green : tint).opacity(0.13), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        Text(consensusJSON)
                            .font(.system(.caption, design: .monospaced))
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(10)
                    .background(Color.platformTextBackground.opacity(0.50),
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(tint.opacity(0.18), lineWidth: 1)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.platformControlBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        }
    }

    private func matrixHeaderBar(result: StructuredFieldMatrix.MatrixResult) -> some View {
        let stats = HStack(spacing: 8) {
            Label("字段对照表 (\(result.rows.count) 项)", systemImage: "tablecells")
                .font(.caption.weight(.bold))
                .foregroundStyle(tint)
                .lineLimit(1)

            if result.conflictCount > 0 {
                Text("\(result.conflictCount) 冲突")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(conflictColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(conflictColor.opacity(0.14), in: Capsule())
                    .fixedSize()
            }
            if result.consistentCount > 0 {
                Text("\(result.consistentCount) 一致")
                    .font(.caption2.weight(.bold).monospacedDigit())
                    .foregroundStyle(agreeColor)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(agreeColor.opacity(0.13), in: Capsule())
                    .fixedSize()
            }
        }

        let filterPill = Label(
            onlyConflicts ? "显示全部" : "仅看冲突",
            systemImage: onlyConflicts ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle"
        )
        .font(.caption2.weight(.semibold))
        .foregroundStyle(onlyConflicts ? Color.white : conflictColor)
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(onlyConflicts ? conflictColor : conflictColor.opacity(0.12), in: Capsule())

        let filterButton = Button {
            withAnimation(.easeInOut(duration: 0.15)) { onlyConflicts.toggle() }
        } label: {
            eraseView(filterPill)
                .frame(minHeight: TapTarget.chipHeight)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                stats
                Spacer(minLength: 4)
                filterButton
            }
            VStack(alignment: .leading, spacing: 6) {
                stats
                filterButton
            }
        }
    }

    /// 外屏窄列专用「按字段堆叠卡片（Field-First Card）」：每卡顶行展示字段路径与状态，下方全宽列各模型取值。
    private func fieldFirstCardView(
        row: StructuredFieldMatrix.FieldRow,
        columns: [StructuredFieldMatrix.ModelColumn]
    ) -> some View {
        let activeProviderID = selections[row.path] ?? row.recommendedProviderID
        let rowTint = row.hasConflict ? conflictColor : agreeColor

        let cardBody = VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text(row.path)
                    .font(.system(.caption, design: .monospaced).weight(.bold))
                    .foregroundStyle(.primary)
                    .lineLimit(2)
                Spacer(minLength: 4)
                if let activeID = activeProviderID, let activeCell = row.cells[activeID], !activeCell.isMissing {
                    fieldCopyButton(path: row.path, value: activeCell.displayValue)
                }
                Text(row.hasConflict ? "冲突" : "一致")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(rowTint)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2)
                    .background(rowTint.opacity(0.13), in: Capsule())
                    .fixedSize()
            }

            VStack(alignment: .leading, spacing: 6) {
                ForEach(columns) { col in
                    if let cell = row.cells[col.providerID] {
                        let isSelected = !cell.isMissing && activeProviderID == col.providerID
                        fieldFirstCellButton(rowPath: row.path, col: col, cell: cell, isSelected: isSelected)
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)

        return eraseView(cardBody)
            .background(
                row.hasConflict ? conflictColor.opacity(0.07) : Color.secondary.opacity(0.04),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay {
                if row.hasConflict {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(conflictColor.opacity(0.24), lineWidth: 1)
                }
            }
    }

    private func fieldFirstCellButton(
        rowPath: String,
        col: StructuredFieldMatrix.ModelColumn,
        cell: StructuredFieldMatrix.FieldCell,
        isSelected: Bool
    ) -> some View {
        let iconName = isSelected ? "checkmark.circle.fill" : (cell.isMissing ? "minus.circle" : "circle")
        let iconStyle: AnyShapeStyle = isSelected
            ? AnyShapeStyle(tint)
            : (cell.isMissing ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
        let textStyle: AnyShapeStyle = cell.isMissing ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary)

        let labelBox = HStack(alignment: .top, spacing: 6) {
            Image(systemName: iconName)
                .font(.caption.weight(.bold))
                .foregroundStyle(iconStyle)
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(col.modelName)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    if !col.isValidJSON {
                        Image(systemName: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(.orange)
                    }
                }
                Text(cell.displayValue)
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(textStyle)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: TapTarget.chipHeight, alignment: .leading)

        return Button {
            guard !cell.isMissing else { return }
            withAnimation(.easeInOut(duration: 0.14)) {
                selections[rowPath] = col.providerID
            }
        } label: {
            eraseView(labelBox)
                .background(
                    isSelected ? tint.opacity(0.12) : Color.platformTextBackground.opacity(0.50),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(isSelected ? tint.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: isSelected ? 1.2 : 0.8)
                }
                .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(cell.isMissing)
    }

    /// 宽屏冻结首列矩阵：左侧固定 `fieldPath` 列，右侧各模型取值横向滚动且行高实时同步。
    private func frozenColumnMatrixView(
        rows: [StructuredFieldMatrix.FieldRow],
        columns: [StructuredFieldMatrix.ModelColumn]
    ) -> some View {
        HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .leading, spacing: 6) {
                Text("JSON 字段路径")
                    .font(.caption2.weight(.heavy))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(width: 150, height: 30, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                ForEach(rows) { row in
                    let rowTint = row.hasConflict ? conflictColor : agreeColor
                    let syncedHeight = max(56, measuredRowHeights[row.path] ?? 56)
                    let activeID = selections[row.path] ?? row.recommendedProviderID
                    let cell = VStack(alignment: .leading, spacing: 4) {
                        Text(row.path)
                            .font(.system(.caption, design: .monospaced).weight(.bold))
                            .foregroundStyle(.primary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 6) {
                            Text(row.hasConflict ? "冲突" : "一致")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(rowTint)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(rowTint.opacity(0.13), in: Capsule())
                            if let activeID, let activeCell = row.cells[activeID], !activeCell.isMissing {
                                fieldCopyButton(path: row.path, value: activeCell.displayValue)
                            }
                        }
                    }
                    .padding(8)
                    .frame(minWidth: 150, maxWidth: 150, minHeight: syncedHeight, alignment: .topLeading)

                    eraseView(cell)
                        .background(
                            row.hasConflict ? conflictColor.opacity(0.07) : Color.secondary.opacity(0.04),
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay {
                            if row.hasConflict {
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .strokeBorder(conflictColor.opacity(0.24), lineWidth: 1)
                            }
                        }
                }
            }

            ScrollView(.horizontal, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        ForEach(columns) { col in
                            HStack(spacing: 4) {
                                Text(col.modelName)
                                    .font(.caption2.weight(.heavy))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                if !col.isValidJSON {
                                    Image(systemName: "exclamationmark.triangle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                }
                            }
                            .frame(width: 190, alignment: .leading)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(height: 30)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    ForEach(rows) { row in
                        fieldModelsRowView(row: row, columns: columns)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { h in
                                guard h.isFinite, h > 0 else { return }
                                let prev = measuredRowHeights[row.path] ?? 0
                                if abs(prev - h) >= 0.5 {
                                    measuredRowHeights[row.path] = h
                                }
                            }
                    }
                }
            }
        }
    }

    private func fieldCopyButton(path: String, value: String) -> some View {
        let isCopied = copiedFieldPath == path
        return Button {
            Platform.copyText(value)
            withAnimation(.easeInOut(duration: 0.14)) { copiedFieldPath = path }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(1.2))
                if copiedFieldPath == path {
                    withAnimation(.easeInOut(duration: 0.14)) { copiedFieldPath = nil }
                }
            }
        } label: {
            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                .font(.caption2.weight(.bold))
                .foregroundStyle(isCopied ? .green : .secondary)
                .frame(width: 24, height: 24)
                .background((isCopied ? Color.green : Color.secondary).opacity(0.12), in: Circle())
        }
        .buttonStyle(.plain)
        .help("复制字段 \(path) 的取值")
        .accessibilityLabel(isCopied ? "已复制字段 \(path)" : "复制字段 \(path) 的取值")
    }

    private func fieldModelsRowView(
        row: StructuredFieldMatrix.FieldRow,
        columns: [StructuredFieldMatrix.ModelColumn]
    ) -> some View {
        let activeProviderID = selections[row.path] ?? row.recommendedProviderID

        return HStack(alignment: .top, spacing: 8) {
            ForEach(columns) { col in
                if let cell = row.cells[col.providerID] {
                    let isSelected = !cell.isMissing && activeProviderID == col.providerID
                    let iconName = isSelected ? "checkmark.circle.fill" : (cell.isMissing ? "minus.circle" : "circle")
                    let iconStyle: AnyShapeStyle = isSelected
                        ? AnyShapeStyle(tint)
                        : (cell.isMissing ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.secondary))
                    let textStyle: AnyShapeStyle = cell.isMissing ? AnyShapeStyle(.tertiary) : AnyShapeStyle(.primary)
                    let cellBox = HStack(alignment: .top, spacing: 5) {
                        Image(systemName: iconName)
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(iconStyle)
                            .padding(.top, 2)
                        Text(cell.displayValue)
                            .font(.system(.caption, design: .monospaced))
                            .foregroundStyle(textStyle)
                            .multilineTextAlignment(.leading)
                            .fixedSize(horizontal: false, vertical: true)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(8)
                    .frame(minWidth: 190, maxWidth: 190, minHeight: TapTarget.chipHeight ?? 36, alignment: .topLeading)

                    Button {
                        guard !cell.isMissing else { return }
                        withAnimation(.easeInOut(duration: 0.14)) {
                            selections[row.path] = col.providerID
                        }
                    } label: {
                        eraseView(cellBox)
                            .background(
                                isSelected ? tint.opacity(0.12) : Color.platformTextBackground.opacity(0.45),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .overlay {
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(isSelected ? tint.opacity(0.55) : Color.primary.opacity(0.06), lineWidth: isSelected ? 1.2 : 0.8)
                            }
                    }
                    .buttonStyle(.plain)
                    .disabled(cell.isMissing)
                }
            }
        }
        .padding(8)
        .frame(minHeight: 56, alignment: .topLeading)
        .background(row.hasConflict ? conflictColor.opacity(0.07) : Color.secondary.opacity(0.04),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            if row.hasConflict {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(conflictColor.opacity(0.24), lineWidth: 1)
            }
        }
    }
}
