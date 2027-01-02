import SwiftUI
#if os(macOS)
import AppKit
#else
import UIKit
#endif

/// Settings → 「评测台」tab。
///
/// 评测台(回归 / Eval harness + Prompt A/B Playground):
/// - 支持多断言（关键词包含 / AND / OR / 正则 / JSON Schema / LLM-as-a-Judge 1-10 分语义 Rubric）；
/// - 支持多版本 Prompt 变体横评（`providers × variants` 并发矩阵）与逐格 Token / 成本 / 耗时统计；
/// - 内置历史运行快照（`EvalRunHistoryStore`）切换与「对比上次基线（高亮 `↑ 提升 / ↓ 退化`）」回归漂移分析。
enum EvalSummaryMarkdownExporter {
    struct ColumnDigest: Equatable, Sendable {
        let title: String
        let pass: Int
        let judged: Int
        let averageRubricScore: Double?
        let averageElapsed: Double
        let totalTokens: Int
        let totalCostUSD: Double?
    }

    static func export(suiteName: String, caseCount: Int, columns: [ColumnDigest]) -> String {
        var lines: [String] = [
            "# 评测摘要：\(suiteName)（共 \(caseCount) 题）",
            "",
            "| 模型 / 变体 | 通过率 | AI 均分 | 平均耗时 | Token | 估算成本 |",
            "| --- | --- | --- | --- | --- | --- |"
        ]
        for col in columns {
            let passCell: String
            if col.judged > 0 {
                let pct = Int((Double(col.pass) / Double(col.judged) * 100).rounded())
                passCell = "\(col.pass)/\(col.judged) (\(pct)%)"
            } else {
                passCell = "无判定"
            }
            let rubricCell = col.averageRubricScore.map { String(format: "%.1f/10", $0) } ?? "—"
            let elapsedCell = col.averageElapsed > 0 ? String(format: "%.1fs", col.averageElapsed) : "—"
            let tokCell = col.totalTokens > 0 ? "\(col.totalTokens)" : "—"
            let costCell = (col.totalCostUSD ?? 0) > 0 ? String(format: "$%.4f", col.totalCostUSD!) : "—"
            let escapedTitle = col.title.replacingOccurrences(of: "|", with: "\\|")
            lines.append("| \(escapedTitle) | \(passCell) | \(rubricCell) | \(elapsedCell) | \(tokCell) | \(costCell) |")
        }
        return lines.joined(separator: "\n")
    }
}

struct EvalView: View {
    @Bindable var viewModel: AppViewModel

    @State private var store = EvalSuiteStore()
    @State private var runner = EvalRunner()
    @State private var historyStore = EvalRunHistoryStore()

    @State private var selectedSuiteID: UUID?
    /// 勾选参与运行的模型(provider id)。
    @State private var selectedProviderIDs: Set<UUID> = []
    /// LLM-as-a-Judge 裁判模型 ID（nil 表示自动选首个可用非 CLI 模型）。
    @State private var judgeProviderID: UUID?
    /// 当前检视的历史快照 ID（nil = 显示本次实时/最新运行）。
    @State private var viewingHistoryRunID: UUID?
    /// 是否开启基线漂移对比。
    @State private var compareWithBaseline: Bool = true
    /// 指定用于对比的基线快照 ID（nil = 自动对比「上次基线」）。
    @State private var selectedBaselineRunID: UUID?
    /// 是否展开 Prompt A/B 变体编辑区。
    @State private var showVariantsEditor: Bool = false
    /// 结果矩阵仅显示含失败或退化的题目。
    @State private var showOnlyFailedOrRegressed: Bool = false
    @State private var copiedSummaryToast: Bool = false

    #if os(iOS)
    @State private var shareSheet: EvalShareSheetPayload?
    #endif

    private let tint = Color(red: 0.40, green: 0.52, blue: 0.92)
    @Environment(\.horizontalSizeClass) private var hSizeClass

    private var isCompact: Bool {
        #if os(iOS)
        return AdaptiveLayoutPolicy.stacksResponsePanels(horizontal: hSizeClass)
        #else
        return false
        #endif
    }

    /// 可参与评测的模型:已启用;iOS 排除 CLI(沙箱起不了子进程)。
    private var evalProviders: [ProviderConfig] {
        viewModel.providers.filter { cfg in
            guard cfg.enabled else { return false }
            #if os(iOS)
            return !cfg.kind.isCLI
            #else
            return true
            #endif
        }
    }

    /// 可作 LLM-as-a-Judge 的非 CLI 模型。
    private var judgeCandidates: [ProviderConfig] {
        evalProviders.filter { !$0.kind.isCLI }
    }

    private var selectedJudgeProvider: ProviderConfig? {
        if let id = judgeProviderID, let found = judgeCandidates.first(where: { $0.id == id }) {
            return found
        }
        return judgeCandidates.first(where: \.isChair) ?? judgeCandidates.first
    }

    private var selectedSuite: EvalSuite? {
        guard let id = selectedSuiteID else { return store.suites.first }
        return store.suites.first(where: { $0.id == id }) ?? store.suites.first
    }

    private var chosenProviders: [ProviderConfig] {
        evalProviders.filter { selectedProviderIDs.contains($0.id) }
    }

    private func suiteHistoryRuns(_ suite: EvalSuite) -> [EvalRunSnapshot] {
        historyStore.runs(forSuite: suite.id)
    }

    /// 当前界面正在展示的快照（若是历史回看则取指定历史；否则取 runner 最新完成快照）。
    private func displayedSnapshot(for suite: EvalSuite) -> EvalRunSnapshot? {
        if let runID = viewingHistoryRunID,
           let hist = suiteHistoryRuns(suite).first(where: { $0.id == runID }) {
            return hist
        }
        if runner.totalCount > 0, !runner.isRunning, let snap = runner.lastSnapshot {
            return snap
        }
        if runner.totalCount == 0 {
            return suiteHistoryRuns(suite).first
        }
        return nil
    }

    /// 供漂移对比使用的基线快照（默认取早于当前快照的最近一次记录）。
    private func baselineSnapshot(for suite: EvalSuite, current: EvalRunSnapshot?) -> EvalRunSnapshot? {
        guard compareWithBaseline, let current else { return nil }
        let all = suiteHistoryRuns(suite)
        if let customID = selectedBaselineRunID,
           customID != current.id,
           let custom = all.first(where: { $0.id == customID }) {
            return custom
        }
        return historyStore.previousBaseline(for: current)
    }

    private func activeBaselineDiff(for suite: EvalSuite) -> EvalBaselineDiff? {
        guard let current = displayedSnapshot(for: suite),
              let baseline = baselineSnapshot(for: suite, current: current) else { return nil }
        return EvalBaselineDiff.compare(current: current, baseline: baseline)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                suitePicker
                if let suite = selectedSuite {
                    casesEditor(suite)
                    promptVariantsSection(suite)
                    modelSelector(suite)
                    runControls(suite)
                    if !suiteHistoryRuns(suite).isEmpty {
                        historyAndBaselineBar(suite)
                    }
                    if runner.isRunning || runner.totalCount > 0 || displayedSnapshot(for: suite) != nil {
                        resultMatrix(suite)
                    }
                } else {
                    emptyState
                }
            }
            .padding(isCompact ? 14 : 20)
            .frame(maxWidth: 1080, alignment: .topLeading)
        }
        #if os(iOS)
        .scrollDismissesKeyboard(.interactively)
        #endif
        .onAppear {
            if selectedSuiteID == nil { selectedSuiteID = store.suites.first?.id }
            if selectedProviderIDs.isEmpty {
                selectedProviderIDs = Set(evalProviders.map(\.id))
            }
            if judgeProviderID == nil {
                judgeProviderID = selectedJudgeProvider?.id
            }
            if let suite = selectedSuite, !suite.promptVariants.isEmpty {
                showVariantsEditor = true
            }
        }
        #if os(iOS)
        .sheet(item: $shareSheet) { payload in
            EvalShareSheet(activityItems: [payload.url])
        }
        #endif
    }

    // MARK: - 评测集选择

    private var suitePicker: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    suitePickerCopy
                    Spacer()
                    addSuiteButton
                }
                VStack(alignment: .leading, spacing: 10) {
                    suitePickerCopy
                    addSuiteButton
                }
            }

            if !store.suites.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(store.suites) { suite in
                            suitePill(suite)
                        }
                    }
                    .padding(.vertical, 2)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var suitePickerCopy: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("评测台 · Prompt A/B 与回归矩阵")
                .font(.headline)
            Text("支持多断言（关键词 AND/OR、正则、JSON Schema、AI 语义 Rubric）、多版本 Prompt 变体横评，以及历史基线漂移对比。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var addSuiteButton: some View {
        Button {
            let suite = store.addSuite()
            selectedSuiteID = suite.id
            viewingHistoryRunID = nil
            selectedBaselineRunID = nil
            runner.clear()
        } label: {
            Label("新建评测集", systemImage: "plus")
        }
        .buttonStyle(.borderedProminent)
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "checklist")
                .font(.system(size: 34, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 66, height: 66)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            Text("还没有评测集")
                .font(.headline)
            Text("点「新建评测集」后,添加几道带期望关键词的题目,即可在多个模型上重跑比对。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(34)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    // MARK: - 用例编辑

    private func casesEditor(_ suite: EvalSuite) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    suiteNameField(suite)
                        .frame(maxWidth: 280)
                    Spacer()
                    deleteSuiteButton(suite)
                }
                VStack(alignment: .leading, spacing: 10) {
                    suiteNameField(suite)
                    deleteSuiteButton(suite)
                }
            }

            if suite.cases.isEmpty {
                Text("还没有题目。点下面的「添加题目」开始。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .padding(.vertical, 6)
            } else {
                ForEach(suite.cases) { c in
                    caseRow(suite: suite, evalCase: c)
                }
            }

            Button {
                store.addCase(toSuite: suite.id)
            } label: {
                Label("添加题目", systemImage: "plus.circle")
            }
            .buttonStyle(.bordered)
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private func suiteNameField(_ suite: EvalSuite) -> some View {
        TextField("评测集名称", text: Binding(
            get: { suite.name },
            set: { store.renameSuite(suite.id, to: $0) }
        ))
        .textFieldStyle(.roundedBorder)
    }

    private func deleteSuiteButton(_ suite: EvalSuite) -> some View {
        Button(role: .destructive) {
            historyStore.clearSuite(suite.id)
            store.removeSuite(suite.id)
            selectedSuiteID = store.suites.first?.id
            viewingHistoryRunID = nil
            selectedBaselineRunID = nil
            runner.clear()
        } label: {
            Label("删除评测集", systemImage: "trash")
        }
        .buttonStyle(.bordered)
    }

    private func caseRow(suite: EvalSuite, evalCase: EvalCase) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 8) {
                    caseFields(suite: suite, evalCase: evalCase)
                    removeCaseButton(suite: suite, evalCase: evalCase)
                }
                VStack(alignment: .leading, spacing: 8) {
                    caseFields(suite: suite, evalCase: evalCase)
                    removeCaseButton(suite: suite, evalCase: evalCase)
                }
            }
        }
        .padding(10)
        .background(Color.platformControlBackground.opacity(0.5), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func caseFields(suite: EvalSuite, evalCase: EvalCase) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("题目 / Prompt", text: bindingForPrompt(suite: suite, caseID: evalCase.id), axis: .vertical)
                .textFieldStyle(.roundedBorder)
                .lineLimit(1...4)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 8) {
                    assertionKindPicker(suite: suite, evalCase: evalCase)
                        .frame(width: 145)
                    expectedField(suite: suite, evalCase: evalCase)
                    if evalCase.assertionKind == .llmJudge {
                        rubricThresholdPicker(suite: suite, caseID: evalCase.id)
                            .frame(width: 96)
                    }
                    noteField(suite: suite, caseID: evalCase.id)
                        .frame(maxWidth: 160)
                }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        assertionKindPicker(suite: suite, evalCase: evalCase)
                        if evalCase.assertionKind == .llmJudge {
                            rubricThresholdPicker(suite: suite, caseID: evalCase.id)
                        }
                    }
                    expectedField(suite: suite, evalCase: evalCase)
                    noteField(suite: suite, caseID: evalCase.id)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func assertionKindPicker(suite: EvalSuite, evalCase: EvalCase) -> some View {
        Picker("断言类型", selection: bindingForAssertionKind(suite: suite, caseID: evalCase.id)) {
            ForEach(EvalAssertionKind.allCases) { kind in
                Text(kind.displayName).tag(kind)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }

    private func rubricThresholdPicker(suite: EvalSuite, caseID: UUID) -> some View {
        Picker("通过门槛", selection: bindingForRubricMinScore(suite: suite, caseID: caseID)) {
            ForEach(1...10, id: \.self) { score in
                Text("≥ \(score) 分").tag(score)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }

    private func expectedField(suite: EvalSuite, evalCase: EvalCase) -> some View {
        TextField(evalCase.assertionKind.placeholder, text: bindingForExpected(suite: suite, caseID: evalCase.id))
            .textFieldStyle(.roundedBorder)
    }

    private func noteField(suite: EvalSuite, caseID: UUID) -> some View {
        TextField("备注(可选)", text: bindingForNote(suite: suite, caseID: caseID))
            .textFieldStyle(.roundedBorder)
    }

    private func removeCaseButton(suite: EvalSuite, evalCase: EvalCase) -> some View {
        Button {
            store.removeCase(evalCase.id, fromSuite: suite.id)
        } label: {
            Group {
                if isCompact {
                    Label("删除题目", systemImage: "minus.circle.fill")
                        .labelStyle(.titleAndIcon)
                } else {
                    Label("删除题目", systemImage: "minus.circle.fill")
                        .labelStyle(.iconOnly)
                }
            }
            .foregroundStyle(.red.opacity(0.85))
            .frame(minWidth: isCompact ? 0 : 30, minHeight: 30)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("删除这道评测题目")
    }

    private func suitePill(_ suite: EvalSuite) -> some View {
        let selected = selectedSuite?.id == suite.id
        return Button {
            selectedSuiteID = suite.id
            viewingHistoryRunID = nil
            selectedBaselineRunID = nil
            showVariantsEditor = !suite.promptVariants.isEmpty
            runner.clear()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "checklist")
                    .font(.caption.weight(.bold))
                Text(suite.name)
                    .font(.callout.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
                Text("\(suite.cases.count)")
                    .font(.caption2.weight(.bold))
                    .monospacedDigit()
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background((selected ? tint : Color.secondary).opacity(0.18), in: Capsule())
            }
            .foregroundStyle(selected ? tint : .secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .background((selected ? tint : Color.secondary).opacity(selected ? 0.12 : 0.06), in: Capsule())
            .overlay {
                Capsule().strokeBorder((selected ? tint : Color.secondary).opacity(0.22), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    private func bindingForPrompt(suite: EvalSuite, caseID: UUID) -> Binding<String> {
        Binding(
            get: { suite.cases.first(where: { $0.id == caseID })?.prompt ?? "" },
            set: { newValue in
                guard var c = suite.cases.first(where: { $0.id == caseID }) else { return }
                c.prompt = newValue
                store.updateCase(c, inSuite: suite.id)
            }
        )
    }

    private func bindingForExpected(suite: EvalSuite, caseID: UUID) -> Binding<String> {
        Binding(
            get: { suite.cases.first(where: { $0.id == caseID })?.expected ?? "" },
            set: { newValue in
                guard var c = suite.cases.first(where: { $0.id == caseID }) else { return }
                c.expected = newValue
                store.updateCase(c, inSuite: suite.id)
            }
        )
    }

    private func bindingForNote(suite: EvalSuite, caseID: UUID) -> Binding<String> {
        Binding(
            get: { suite.cases.first(where: { $0.id == caseID })?.note ?? "" },
            set: { newValue in
                guard var c = suite.cases.first(where: { $0.id == caseID }) else { return }
                c.note = newValue.isEmpty ? nil : newValue
                store.updateCase(c, inSuite: suite.id)
            }
        )
    }

    private func bindingForAssertionKind(suite: EvalSuite, caseID: UUID) -> Binding<EvalAssertionKind> {
        Binding(
            get: { suite.cases.first(where: { $0.id == caseID })?.assertionKind ?? .keywordContains },
            set: { newValue in
                guard var c = suite.cases.first(where: { $0.id == caseID }) else { return }
                c.assertionKind = newValue
                store.updateCase(c, inSuite: suite.id)
            }
        )
    }

    private func bindingForRubricMinScore(suite: EvalSuite, caseID: UUID) -> Binding<Int> {
        Binding(
            get: { suite.cases.first(where: { $0.id == caseID })?.rubricMinScore ?? 7 },
            set: { newValue in
                guard var c = suite.cases.first(where: { $0.id == caseID }) else { return }
                c.rubricMinScore = newValue
                store.updateCase(c, inSuite: suite.id)
            }
        )
    }

    // MARK: - Prompt A/B Playground 变体编辑

    private func promptVariantsSection(_ suite: EvalSuite) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button {
                    showVariantsEditor.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: showVariantsEditor ? "chevron.down" : "chevron.right")
                            .font(.caption.weight(.bold))
                        Text("Prompt A/B 变体")
                            .font(.headline)
                        Text(suite.promptVariants.isEmpty ? "默认单版本" : "\(suite.promptVariants.count) 个变体横评")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(suite.promptVariants.isEmpty ? .secondary : tint)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 2)
                            .background((suite.promptVariants.isEmpty ? Color.secondary : tint).opacity(0.12), in: Capsule())
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                Button {
                    showVariantsEditor = true
                    store.addVariant(toSuite: suite.id)
                } label: {
                    Label("新增变体", systemImage: "plus")
                }
                .font(.caption)
                .buttonStyle(.bordered)
            }

            if showVariantsEditor {
                Text("添加 2 个及以上 Prompt 变体（不同 System Prompt 或含 `{{prompt}}` 模板）即可在同一模型上自动展开 A/B 横评矩阵。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                if suite.promptVariants.isEmpty {
                    Text("当前未配置变体，评测时直接发送原始题目。")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(suite.promptVariants) { variant in
                        variantRow(suite: suite, variant: variant)
                    }
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private func variantRow(suite: EvalSuite, variant: PromptVariant) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                TextField("变体名称（如 版本 A · 严谨版）", text: Binding(
                    get: { suite.promptVariants.first(where: { $0.id == variant.id })?.name ?? "" },
                    set: { newValue in
                        guard var v = suite.promptVariants.first(where: { $0.id == variant.id }) else { return }
                        v.name = newValue
                        store.updateVariant(v, inSuite: suite.id)
                    }
                ))
                .textFieldStyle(.roundedBorder)

                Button(role: .destructive) {
                    store.removeVariant(variant.id, fromSuite: suite.id)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .foregroundStyle(.red.opacity(0.85))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除 Prompt 变体")
            }

            TextField("System Prompt（可选）", text: Binding(
                get: { suite.promptVariants.first(where: { $0.id == variant.id })?.systemPrompt ?? "" },
                set: { newValue in
                    guard var v = suite.promptVariants.first(where: { $0.id == variant.id }) else { return }
                    v.systemPrompt = newValue
                    store.updateVariant(v, inSuite: suite.id)
                }
            ), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...3)

            TextField("Prompt 包装模板（可选，用 {{prompt}} 注入题目）", text: Binding(
                get: { suite.promptVariants.first(where: { $0.id == variant.id })?.promptTemplate ?? "" },
                set: { newValue in
                    guard var v = suite.promptVariants.first(where: { $0.id == variant.id }) else { return }
                    v.promptTemplate = newValue
                    store.updateVariant(v, inSuite: suite.id)
                }
            ), axis: .vertical)
            .textFieldStyle(.roundedBorder)
            .lineLimit(1...3)
        }
        .padding(10)
        .background(Color.platformControlBackground.opacity(0.45), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: - 模型选择

    private func modelSelector(_ suite: EvalSuite) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("参与模型")
                    .font(.headline)
                Spacer()
                if !evalProviders.isEmpty {
                    Button(selectedProviderIDs.count == evalProviders.count ? "全不选" : "全选") {
                        if selectedProviderIDs.count == evalProviders.count {
                            selectedProviderIDs = []
                        } else {
                            selectedProviderIDs = Set(evalProviders.map(\.id))
                        }
                    }
                    .font(.caption)
                    .buttonStyle(.bordered)
                }
            }

            if evalProviders.isEmpty {
                Label("没有可用模型 — 先在「厂商」里启用至少一个非 CLI 模型。", systemImage: "exclamationmark.triangle.fill")
                    .font(.callout)
                    .foregroundStyle(.orange)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 200), spacing: 8)], spacing: 8) {
                    ForEach(evalProviders) { cfg in
                        providerToggle(cfg)
                    }
                }
            }

            if suite.requiresLLMJudge && !judgeCandidates.isEmpty {
                HStack(spacing: 8) {
                    Image(systemName: "sparkles")
                        .foregroundStyle(tint)
                    Text("语义评分裁判模型")
                        .font(.caption.weight(.semibold))
                    Picker("语义评分裁判模型", selection: Binding(
                        get: { selectedJudgeProvider?.id },
                        set: { judgeProviderID = $0 }
                    )) {
                        ForEach(judgeCandidates) { cfg in
                            Text("\(cfg.displayName) · \(cfg.model)").tag(UUID?.some(cfg.id))
                        }
                    }
                    .labelsHidden()
                    .pickerStyle(.menu)
                    Spacer()
                }
                .padding(.top, 4)
            }
        }
    }

    private func providerToggle(_ cfg: ProviderConfig) -> some View {
        let selected = selectedProviderIDs.contains(cfg.id)
        return Button {
            if selected { selectedProviderIDs.remove(cfg.id) }
            else { selectedProviderIDs.insert(cfg.id) }
        } label: {
            HStack(spacing: 8) {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? tint : .secondary)
                VStack(alignment: .leading, spacing: 1) {
                    Text(cfg.displayName)
                        .font(.callout.weight(.semibold))
                        .lineLimit(1)
                    Text(cfg.model)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background((selected ? tint : Color.secondary).opacity(selected ? 0.10 : 0.04), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder((selected ? tint : Color.secondary).opacity(0.20), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
    }

    // MARK: - 运行控制

    private func runControls(_ suite: EvalSuite) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if runner.isRunning {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        cancelRunButton
                        runProgressView
                            .frame(maxWidth: 220)
                        runProgressLabel
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        cancelRunButton
                            .frame(maxWidth: isCompact ? .infinity : nil)
                        runProgressView
                        runProgressLabel
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 10) {
                        runButton(suite)
                        if displayedSnapshot(for: suite) != nil || runner.totalCount > 0 {
                            exportResultsMenu(suite)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        runButton(suite)
                            .frame(maxWidth: isCompact ? .infinity : nil)
                        if displayedSnapshot(for: suite) != nil || runner.totalCount > 0 {
                            exportResultsMenu(suite)
                                .frame(maxWidth: isCompact ? .infinity : nil)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var cancelRunButton: some View {
        Button(role: .destructive) {
            runner.cancel()
        } label: {
            Label("取消", systemImage: "stop.circle")
        }
        .buttonStyle(.borderedProminent)
        .controlSize(isCompact ? .large : .regular)
    }

    private var runProgressView: some View {
        ProgressView(value: Double(runner.completedCount), total: Double(max(1, runner.totalCount)))
    }

    private var runProgressLabel: some View {
        Text("\(runner.completedCount)/\(runner.totalCount)")
            .font(.caption.monospacedDigit())
            .foregroundStyle(.secondary)
    }

    private func runButton(_ suite: EvalSuite) -> some View {
        Button {
            viewingHistoryRunID = nil
            runner.run(
                cases: suite.cases,
                providers: chosenProviders,
                variants: suite.promptVariants,
                judgeProvider: selectedJudgeProvider,
                suiteID: suite.id,
                suiteName: suite.name
            ) { snapshot in
                historyStore.record(snapshot)
                viewingHistoryRunID = snapshot.id
            }
        } label: {
            Label(suite.promptVariants.isEmpty ? "运行评测" : "并发运行 A/B 评测", systemImage: "play.fill")
                .frame(maxWidth: isCompact ? .infinity : nil)
        }
        .buttonStyle(.borderedProminent)
        .controlSize(isCompact ? .large : .regular)
        .disabled(chosenProviders.isEmpty || suite.cases.allSatisfy {
            $0.prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        })
        .accessibilityHint("使用当前评测集、断言配置和已选择模型并发运行回归评测")
    }

    private func exportResultsMenu(_ suite: EvalSuite) -> some View {
        Menu {
            Button("导出 CSV") { exportCSV(suite) }
            Button("导出 Markdown") { exportMarkdown(suite) }
        } label: {
            Label("导出结果", systemImage: "square.and.arrow.up")
                .frame(maxWidth: isCompact ? .infinity : nil)
        }
        .buttonStyle(.bordered)
        .controlSize(isCompact ? .large : .regular)
        .fixedSize(horizontal: !isCompact, vertical: false)
        .accessibilityHint("将当前评测结果导出为 CSV 或 Markdown")
    }

    // MARK: - 历史记录切换 & 基线漂移对比栏

    private func historyAndBaselineBar(_ suite: EvalSuite) -> some View {
        let runs = suiteHistoryRuns(suite)
        let activeSnap = displayedSnapshot(for: suite)
        let diff = activeBaselineDiff(for: suite)

        return VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    historyRunPicker(runs: runs, activeSnap: activeSnap)
                    Spacer()
                    baselineComparisonControls(runs: runs, activeSnap: activeSnap)
                }
                VStack(alignment: .leading, spacing: 8) {
                    historyRunPicker(runs: runs, activeSnap: activeSnap)
                    baselineComparisonControls(runs: runs, activeSnap: activeSnap)
                }
            }

            if let diff {
                HStack(spacing: 10) {
                    driftCounterPill(text: "↑ \(diff.improvedCount) 提升", color: .green)
                    driftCounterPill(text: "↓ \(diff.regressedCount) 退化", color: .red)
                    driftCounterPill(text: "— \(diff.unchangedCount) 持平", color: .secondary)

                    let deltaPct = Int((diff.passRateDelta * 100).rounded())
                    if deltaPct != 0 {
                        Text("通过率 \(deltaPct > 0 ? "+\(deltaPct)" : "\(deltaPct)")%")
                            .font(.caption2.weight(.semibold))
                            .monospacedDigit()
                            .foregroundStyle(deltaPct > 0 ? .green : .red)
                    }
                    if abs(diff.costDeltaUSD) >= 0.0001 {
                        Text(String(format: "成本 %@%.4f$", diff.costDeltaUSD > 0 ? "+" : "", diff.costDeltaUSD))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
            }
        }
        .padding(14)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private func historyRunPicker(runs: [EvalRunSnapshot], activeSnap: EvalRunSnapshot?) -> some View {
        HStack(spacing: 6) {
            Image(systemName: "clock.arrow.circlepath")
                .foregroundStyle(tint)
            Text("历史快照")
                .font(.caption.weight(.semibold))
            Picker("历史快照", selection: Binding(
                get: { viewingHistoryRunID ?? activeSnap?.id },
                set: { viewingHistoryRunID = $0 }
            )) {
                ForEach(runs) { snap in
                    let summary = snap.overallPassSummary
                    let scorePart = summary.judged > 0 ? " · \(summary.pass)/\(summary.judged)" : ""
                    Text("\(snap.formattedTimestamp)\(scorePart)").tag(UUID?.some(snap.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private func baselineComparisonControls(runs: [EvalRunSnapshot], activeSnap: EvalRunSnapshot?) -> some View {
        HStack(spacing: 8) {
            Toggle("对比基线", isOn: $compareWithBaseline)
                .toggleStyle(.switch)
                .controlSize(.small)
                .font(.caption)
                .disabled(runs.count < 2)

            if compareWithBaseline, runs.count >= 2, let activeID = activeSnap?.id {
                let candidates = runs.filter { $0.id != activeID }
                Picker("基线版本", selection: $selectedBaselineRunID) {
                    Text("上次基线").tag(UUID?.none)
                    ForEach(candidates) { snap in
                        Text(snap.formattedTimestamp).tag(UUID?.some(snap.id))
                    }
                }
                .labelsHidden()
                .pickerStyle(.menu)
            }
        }
    }

    private func driftCounterPill(text: String, color: Color) -> some View {
        Text(text)
            .font(.caption2.weight(.bold))
            .monospacedDigit()
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(color.opacity(0.12), in: Capsule())
    }

    // MARK: - 结果矩阵

    /// 供矩阵统一渲染的抽象列视图模型（实时运行与历史回看共用同一套布局）。
    private struct DisplayColumn: Identifiable {
        let columnKey: String
        let providerID: UUID
        let variantID: UUID?
        let title: String
        let subtitle: String
        let stats: EvalColumnStats
        var id: String { columnKey }
    }

    /// 供矩阵统一渲染的抽象格子视图模型。
    private struct DisplayCell {
        let cellKey: String
        let phase: EvalRunner.CellPhase
        let output: String
        let errorText: String?
        let elapsed: TimeInterval
        let totalTokens: Int
        let estimatedCostUSD: Double?
        let rubricScore: Int?
        let rubricRationale: String?
        let assertionDetails: [EvalAssertionOutcome]
    }

    private func displayCases(for suite: EvalSuite) -> [EvalCase] {
        if runner.isRunning || (viewingHistoryRunID == nil && !runner.runCases.isEmpty) {
            return runner.runCases
        }
        return displayedSnapshot(for: suite)?.cases ?? runner.runCases
    }

    private func displayColumns(for suite: EvalSuite) -> [DisplayColumn] {
        if runner.isRunning || (viewingHistoryRunID == nil && !runner.runColumns.isEmpty) {
            return runner.runColumns.map { col in
                DisplayColumn(
                    columnKey: col.columnKey,
                    providerID: col.provider.id,
                    variantID: col.variant?.id,
                    title: col.displayTitle,
                    subtitle: col.provider.model,
                    stats: runner.stats(for: col.provider.id, variantID: col.variant?.id)
                )
            }
        }
        if let snap = displayedSnapshot(for: suite) {
            return snap.columns.map { col in
                DisplayColumn(
                    columnKey: col.columnKey,
                    providerID: col.providerID,
                    variantID: col.variantID,
                    title: col.displayTitle,
                    subtitle: col.model,
                    stats: snap.stats(for: col)
                )
            }
        }
        return []
    }

    private func displayCell(for suite: EvalSuite, caseID: UUID, column: DisplayColumn) -> DisplayCell? {
        let key = EvalRunner.cellKey(caseID: caseID, providerID: column.providerID, variantID: column.variantID)
        if runner.isRunning || (viewingHistoryRunID == nil && !runner.cells.isEmpty) {
            guard let cell = runner.cell(caseID: caseID, providerID: column.providerID, variantID: column.variantID) else { return nil }
            return DisplayCell(
                cellKey: key,
                phase: cell.phase,
                output: cell.output,
                errorText: cell.errorText,
                elapsed: cell.elapsed,
                totalTokens: cell.totalTokens,
                estimatedCostUSD: cell.estimatedCostUSD,
                rubricScore: cell.rubricScore,
                rubricRationale: cell.rubricRationale,
                assertionDetails: cell.assertionDetails
            )
        }
        guard let snap = displayedSnapshot(for: suite),
              let c = snap.cell(caseID: caseID, providerID: column.providerID, variantID: column.variantID) else { return nil }
        let phase: EvalRunner.CellPhase
        switch c.status {
        case .passed:          phase = .done(pass: true)
        case .failedAssertion: phase = .done(pass: false)
        case .unjudged:        phase = .done(pass: nil)
        case .error:           phase = .failed
        }
        return DisplayCell(
            cellKey: key,
            phase: phase,
            output: c.output,
            errorText: c.errorText,
            elapsed: c.elapsed,
            totalTokens: c.totalTokens,
            estimatedCostUSD: c.estimatedCostUSD,
            rubricScore: c.rubricScore,
            rubricRationale: c.rubricRationale,
            assertionDetails: c.assertionDetails
        )
    }

    private func resultMatrix(_ suite: EvalSuite) -> some View {
        let cols = displayColumns(for: suite)
        let allCases = displayCases(for: suite)
        let diff = activeBaselineDiff(for: suite)
        let cases: [EvalCase] = showOnlyFailedOrRegressed
            ? allCases.filter { c in
                cols.contains { col in
                    guard let cell = displayCell(for: suite, caseID: c.id, column: col) else { return false }
                    if case .failed = cell.phase { return true }
                    if case .done(let pass) = cell.phase, pass == false { return true }
                    if diff?.cellDiffs[cell.cellKey]?.drift == .regressed { return true }
                    return false
                }
            }
            : allCases

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("结果矩阵")
                    .font(.headline)
                if let snap = displayedSnapshot(for: suite), !runner.isRunning {
                    Text(snap.formattedTimestamp)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Toggle("仅看失败/退化", isOn: $showOnlyFailedOrRegressed)
                    .toggleStyle(.button)
                    .controlSize(.small)
                Button {
                    let md = EvalSummaryMarkdownExporter.export(
                        suiteName: suite.name,
                        caseCount: allCases.count,
                        columns: cols.map {
                            EvalSummaryMarkdownExporter.ColumnDigest(
                                title: $0.title,
                                pass: $0.stats.pass,
                                judged: $0.stats.judged,
                                averageRubricScore: $0.stats.averageRubricScore,
                                averageElapsed: $0.stats.averageElapsed,
                                totalTokens: $0.stats.totalTokens,
                                totalCostUSD: $0.stats.totalCostUSD
                            )
                        }
                    )
                    Platform.copyText(md)
                    copiedSummaryToast = true
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.8))
                        copiedSummaryToast = false
                    }
                } label: {
                    Label(copiedSummaryToast ? "已复制摘要" : "复制摘要", systemImage: copiedSummaryToast ? "checkmark" : "doc.on.doc")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(cols.isEmpty)
            }

            resultSummaryStrip(columns: cols)

            if cases.isEmpty && showOnlyFailedOrRegressed {
                Text("当前所有题目均通过且无退化")
                    .font(.caption)
                    .foregroundStyle(.green)
                    .padding(.vertical, 8)
            } else if isCompact {
                compactResultCards(suite: suite, cases: cases, columns: cols, diff: diff)
            } else {
                matrixResultTable(suite: suite, cases: cases, columns: cols, diff: diff)
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private func resultSummaryStrip(columns: [DisplayColumn]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(columns) { col in
                    let s = col.stats
                    VStack(alignment: .leading, spacing: 3) {
                        Text(col.title)
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                        HStack(spacing: 6) {
                            Text(s.judged > 0 ? "\(s.pass)/\(s.judged) 通过" : "无判定")
                                .font(.caption2)
                                .foregroundStyle(s.judged > 0 && s.pass == s.judged ? .green : .secondary)
                                .monospacedDigit()
                            if let avgRubric = s.averageRubricScore {
                                Text(String(format: "均分 %.1f", avgRubric))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(tint)
                                    .monospacedDigit()
                            }
                        }
                        if s.totalTokens > 0 || s.averageElapsed > 0 {
                            Text(summaryMetaText(s))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .frame(minWidth: 145, alignment: .leading)
                    .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
            }
        }
    }

    private func summaryMetaText(_ stats: EvalColumnStats) -> String {
        var parts: [String] = []
        if stats.averageElapsed > 0 {
            parts.append(String(format: "均 %.1fs", stats.averageElapsed))
        }
        if stats.totalTokens > 0 {
            parts.append("\(stats.totalTokens) tok")
        }
        if let cost = stats.totalCostUSD, cost > 0 {
            parts.append(String(format: "$%.4f", cost))
        }
        return parts.joined(separator: " · ")
    }

    private func matrixResultTable(
        suite: EvalSuite,
        cases: [EvalCase],
        columns: [DisplayColumn],
        diff: EvalBaselineDiff?
    ) -> some View {
        ScrollView(.horizontal, showsIndicators: true) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 0) {
                    matrixCellFrame { Text("题目与断言").font(.caption.weight(.bold)) }
                        .frame(width: 230)
                    ForEach(columns) { col in
                        matrixCellFrame {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(col.title)
                                    .font(.caption.weight(.bold))
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                                Text(col.subtitle)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                        .frame(width: 190)
                    }
                }
                Divider()
                ForEach(cases) { c in
                    HStack(spacing: 0) {
                        matrixCellFrame {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(c.prompt)
                                    .font(.caption)
                                    .lineLimit(2)
                                if !c.expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                                    Text("\(c.assertionKind.displayName): \(c.expected)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                        .frame(width: 230)
                        ForEach(columns) { col in
                            let cell = displayCell(for: suite, caseID: c.id, column: col)
                            let cellDiff = cell.flatMap { diff?.cellDiffs[$0.cellKey] }
                            matrixCellFrame {
                                resultCell(cell: cell, diff: cellDiff)
                            }
                            .frame(width: 190)
                            .background(driftHighlightBackground(cellDiff?.drift))
                        }
                    }
                    Divider()
                }
            }
        }
        .frame(maxHeight: 460)
    }

    private func compactResultCards(
        suite: EvalSuite,
        cases: [EvalCase],
        columns: [DisplayColumn],
        diff: EvalBaselineDiff?
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("按题目分组查看，每张卡片展示模型/变体状态、AI 语义分、漂移标记、成本与耗时。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            ForEach(Array(cases.enumerated()), id: \.element.id) { index, evalCase in
                compactCaseResultGroup(suite: suite, index: index, evalCase: evalCase, columns: columns, diff: diff)
            }
        }
    }

    private func compactCaseResultGroup(
        suite: EvalSuite,
        index: Int,
        evalCase: EvalCase,
        columns: [DisplayColumn],
        diff: EvalBaselineDiff?
    ) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("第 \(index + 1) 题")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tint.opacity(0.12), in: Capsule())

                Text(evalCase.assertionKind.displayName)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }

            Text(evalCase.prompt)
                .font(.callout.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)

            if !evalCase.expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Label("\(evalCase.assertionKind.displayName): \(evalCase.expected)", systemImage: "target")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            } else {
                Label("未设置断言规则，仅记录输出", systemImage: "doc.text.magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            if let note = evalCase.note, !note.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Text(note)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            VStack(alignment: .leading, spacing: 8) {
                ForEach(columns) { col in
                    let cell = displayCell(for: suite, caseID: evalCase.id, column: col)
                    let cellDiff = cell.flatMap { diff?.cellDiffs[$0.cellKey] }
                    compactProviderResultCard(column: col, cell: cell, diff: cellDiff)
                }
            }
        }
        .padding(12)
        .background(Color.platformControlBackground.opacity(0.50), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.06), lineWidth: 1)
        }
    }

    private func compactProviderResultCard(
        column: DisplayColumn,
        cell: DisplayCell?,
        diff: EvalCellDiff?
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(column.title)
                        .font(.caption.weight(.bold))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(column.subtitle)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
                Spacer(minLength: 6)
                HStack(spacing: 4) {
                    if let drift = diff?.drift, drift == .improved || drift == .regressed {
                        driftBadge(drift, scoreDelta: diff?.scoreDelta)
                    }
                    if let cell {
                        cellBadge(cell.phase)
                    } else {
                        label("未开始", "clock", .secondary)
                    }
                }
            }

            if let cell {
                compactCellBody(cell)
            } else {
                Text("尚未生成结果")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .background(phaseBackground(cell?.phase, drift: diff?.drift), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(phaseBorder(cell?.phase, drift: diff?.drift), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(column.title) 评测结果")
    }

    @ViewBuilder
    private func compactCellBody(_ cell: DisplayCell) -> some View {
        if let score = cell.rubricScore {
            HStack(spacing: 6) {
                Text("AI 评分 \(score)/10")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(tint)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(tint.opacity(0.12), in: Capsule())
                if let rationale = cell.rubricRationale, !rationale.isEmpty {
                    Text(rationale)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
        }

        if case .failed = cell.phase {
            resultOutputBlock(title: "错误", text: cell.errorText ?? "失败", titleColor: .red, bodyColor: .red)
        } else if !cell.output.isEmpty {
            resultOutputBlock(title: "输出", text: cell.output, titleColor: .secondary, bodyColor: .primary)
        } else {
            Text(emptyResultText(for: cell.phase))
                .font(.caption)
                .foregroundStyle(.secondary)
        }

        let meta = cellMetaLine(cell)
        if !meta.isEmpty {
            Label(meta, systemImage: "timer")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
        }
    }

    private func cellMetaLine(_ cell: DisplayCell) -> String {
        var parts: [String] = []
        if cell.elapsed > 0 { parts.append(String(format: "%.1fs", cell.elapsed)) }
        if cell.totalTokens > 0 { parts.append("\(cell.totalTokens) tok") }
        if let cost = cell.estimatedCostUSD, cost > 0 { parts.append(String(format: "$%.4f", cost)) }
        return parts.joined(separator: " · ")
    }

    private func resultOutputBlock(title: String, text: String, titleColor: Color, bodyColor: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption2.weight(.bold))
                .foregroundStyle(titleColor)
            Text(text)
                .font(.caption)
                .foregroundStyle(bodyColor)
                .lineLimit(8)
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func emptyResultText(for phase: EvalRunner.CellPhase) -> String {
        switch phase {
        case .pending: return "等待运行"
        case .running: return "正在生成输出..."
        case .done: return "无输出"
        case .failed: return "失败"
        }
    }

    private func driftHighlightBackground(_ drift: EvalCellDrift?) -> Color {
        switch drift {
        case .improved:  return Color.green.opacity(0.07)
        case .regressed: return Color.red.opacity(0.08)
        default:         return Color.clear
        }
    }

    private func phaseBackground(_ phase: EvalRunner.CellPhase?, drift: EvalCellDrift?) -> Color {
        if drift == .improved { return Color.green.opacity(0.09) }
        if drift == .regressed { return Color.red.opacity(0.10) }
        guard let phase else { return Color.secondary.opacity(0.05) }
        switch phase {
        case .done(let pass):
            if let pass { return (pass ? Color.green : Color.red).opacity(0.08) }
            return tint.opacity(0.07)
        case .failed:
            return Color.red.opacity(0.08)
        case .running:
            return tint.opacity(0.08)
        case .pending:
            return Color.secondary.opacity(0.05)
        }
    }

    private func phaseBorder(_ phase: EvalRunner.CellPhase?, drift: EvalCellDrift?) -> Color {
        if drift == .improved { return Color.green.opacity(0.35) }
        if drift == .regressed { return Color.red.opacity(0.38) }
        guard let phase else { return Color.primary.opacity(0.06) }
        switch phase {
        case .done(let pass):
            if let pass { return (pass ? Color.green : Color.red).opacity(0.22) }
            return tint.opacity(0.18)
        case .failed:
            return Color.red.opacity(0.22)
        case .running:
            return tint.opacity(0.22)
        case .pending:
            return Color.primary.opacity(0.06)
        }
    }

    private func matrixCellFrame<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        content()
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
    }

    @ViewBuilder
    private func resultCell(cell: DisplayCell?, diff: EvalCellDiff?) -> some View {
        if let cell {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    cellBadge(cell.phase)
                    if let score = cell.rubricScore {
                        Text("\(score)/10")
                            .font(.caption2.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(tint)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(tint.opacity(0.12), in: Capsule())
                    }
                    if let drift = diff?.drift, drift == .improved || drift == .regressed {
                        driftBadge(drift, scoreDelta: diff?.scoreDelta)
                    }
                }
                if case .failed = cell.phase {
                    Text(cell.errorText ?? "失败")
                        .font(.caption2)
                        .foregroundStyle(.red)
                        .lineLimit(2)
                } else if !cell.output.isEmpty {
                    Text(cell.output)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(3)
                        .textSelection(.enabled)
                }
                if let detail = cell.assertionDetails.first?.detail, !detail.isEmpty {
                    Text(detail)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                let meta = cellMetaLine(cell)
                if !meta.isEmpty {
                    Text(meta)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        } else {
            Text("—").foregroundStyle(.tertiary)
        }
    }

    private func driftBadge(_ drift: EvalCellDrift, scoreDelta: Int?) -> some View {
        let color: Color = drift == .improved ? .green : .red
        let text: String = {
            if let d = scoreDelta, d != 0 {
                return "\(drift.badgeText) (\(d > 0 ? "+\(d)" : "\(d)"))"
            }
            return drift.badgeText
        }()
        return Text(text)
            .font(.caption2.weight(.bold))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(color.opacity(0.14), in: Capsule())
    }

    @ViewBuilder
    private func cellBadge(_ phase: EvalRunner.CellPhase) -> some View {
        switch phase {
        case .pending:
            label("等待", "clock", .secondary)
        case .running:
            HStack(spacing: 4) {
                ProgressView().controlSize(.small)
                Text("运行中").font(.caption2).foregroundStyle(.secondary)
            }
        case .done(let pass):
            if let pass {
                label(pass ? "通过" : "未通过", pass ? "checkmark.seal.fill" : "xmark.seal.fill", pass ? .green : .red)
            } else {
                label("已完成", "circle.dashed", .secondary)
            }
        case .failed:
            label("失败", "exclamationmark.triangle.fill", .red)
        }
    }

    private func label(_ text: String, _ symbol: String, _ color: Color) -> some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
            Text(text)
        }
        .font(.caption2.weight(.bold))
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .background(color.opacity(0.12), in: Capsule())
    }

    // MARK: - 导出

    private func exportCSV(_ suite: EvalSuite) {
        let text = buildCSV(suite)
        let name = sanitizedFileName(suite.name) + "-eval.csv"
        saveText(text, fileName: name)
    }

    private func exportMarkdown(_ suite: EvalSuite) {
        let text = buildMarkdown(suite)
        let name = sanitizedFileName(suite.name) + "-eval.md"
        saveText(text, fileName: name)
    }

    private func sanitizedFileName(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let base = cleaned.isEmpty ? "评测集" : cleaned
        let illegal = CharacterSet(charactersIn: "/\\:?%*|\"<>")
        let safe = base.components(separatedBy: illegal).joined(separator: "-")
        return safe.count > 60 ? String(safe.prefix(60)) : safe
    }

    private func phaseText(_ phase: EvalRunner.CellPhase) -> String {
        switch phase {
        case .pending: return "等待"
        case .running: return "运行中"
        case .failed:  return "失败"
        case .done(let pass):
            if let pass { return pass ? "通过" : "未通过" }
            return "已完成"
        }
    }

    private func buildCSV(_ suite: EvalSuite) -> String {
        let cols = displayColumns(for: suite)
        let cases = displayCases(for: suite)
        let diff = activeBaselineDiff(for: suite)
        var rows: [String] = []
        var header = ["题目", "断言类型", "期望规则"]
        for col in cols {
            header.append("\(col.title) 合否")
            header.append("\(col.title) Rubric分")
            header.append("\(col.title) 基线漂移")
            header.append("\(col.title) Token")
            header.append("\(col.title) 输出")
        }
        rows.append(header.map(csvField).joined(separator: ","))
        for c in cases {
            var line = [c.prompt, c.assertionKind.displayName, c.expected]
            for col in cols {
                if let cell = displayCell(for: suite, caseID: c.id, column: col) {
                    line.append(phaseText(cell.phase))
                    line.append(cell.rubricScore.map { "\($0)/10" } ?? "")
                    line.append(diff?.cellDiffs[cell.cellKey]?.drift.badgeText ?? "")
                    line.append(cell.totalTokens > 0 ? "\(cell.totalTokens)" : "")
                    line.append(cell.errorText ?? cell.output)
                } else {
                    line.append(contentsOf: ["—", "", "", "", ""])
                }
            }
            rows.append(line.map(csvField).joined(separator: ","))
        }
        return rows.joined(separator: "\n")
    }

    private func csvField(_ s: String) -> String {
        let escaped = s.replacingOccurrences(of: "\"", with: "\"\"")
        return "\"\(escaped)\""
    }

    private func buildMarkdown(_ suite: EvalSuite) -> String {
        let cols = displayColumns(for: suite)
        let cases = displayCases(for: suite)
        let diff = activeBaselineDiff(for: suite)

        var out = "# 评测台报告 · \(suite.name)\n\n"
        out += "- 模型 / 变体: \(cols.map(\.title).joined(separator: ", "))\n"
        out += "- 题目数: \(cases.count)\n"
        if let diff {
            out += "- 基线漂移: ↑ \(diff.improvedCount) 提升 / ↓ \(diff.regressedCount) 退化 / — \(diff.unchangedCount) 持平\n"
        }
        out += "\n"

        // 汇总
        out += "## 合否与成本汇总\n\n"
        out += "| 模型 / 变体 | 通过 / 判定 | AI 均分 | Token | 预估成本 |\n|---|---|---|---|---|\n"
        for col in cols {
            let s = col.stats
            let passCol = s.judged > 0 ? "\(s.pass)/\(s.judged)" : "无判定"
            let rubricCol = s.averageRubricScore.map { String(format: "%.1f/10", $0) } ?? "—"
            let tokCol = s.totalTokens > 0 ? "\(s.totalTokens)" : "—"
            let costCol = s.totalCostUSD.map { String(format: "$%.4f", $0) } ?? "—"
            out += "| \(col.title) | \(passCol) | \(rubricCol) | \(tokCol) | \(costCol) |\n"
        }
        out += "\n"

        // 逐题
        for (i, c) in cases.enumerated() {
            out += "## 第 \(i + 1) 题\n\n"
            out += "**题目**: \(c.prompt)\n\n"
            if !c.expected.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                out += "**断言（\(c.assertionKind.displayName)）**: \(c.expected)\n\n"
            }
            for col in cols {
                out += "### \(col.title)\n\n"

                if let cell = displayCell(for: suite, caseID: c.id, column: col) {
                    out += "- 合否: \(phaseText(cell.phase))"
                    if let score = cell.rubricScore { out += " · AI 评分 \(score)/10" }
                    if let drift = diff?.cellDiffs[cell.cellKey]?.drift { out += " · \(drift.badgeText)" }
                    let meta = cellMetaLine(cell)
                    if !meta.isEmpty { out += " · \(meta)" }
                    out += "\n\n"

                    if let err = cell.errorText {
                        out += "> 错误: \(err)\n\n"
                    } else {
                        out += "\(cell.output.isEmpty ? "_(无输出)_" : cell.output)\n\n"
                    }
                }
            }
            out += "---\n\n"
        }
        return out
    }

    /// 存文本到文件:macOS 弹 NSSavePanel,iOS 落临时文件后系统分享。
    /// 作法对齐 `MainContentView.saveText`。
    private func saveText(_ text: String, fileName: String) {
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = fileName
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? text.data(using: .utf8)?.write(to: url, options: .atomic)
        }
        #else
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        try? text.data(using: .utf8)?.write(to: url, options: .atomic)
        shareSheet = EvalShareSheetPayload(url: url)
        #endif
    }
}

#if os(iOS)
/// iOS 导出分享载荷(Identifiable 驱动 .sheet(item:))。
private struct EvalShareSheetPayload: Identifiable {
    let id = UUID()
    let url: URL
}

private struct EvalShareSheet: UIViewControllerRepresentable {
    let activityItems: [Any]
    @Environment(\.duoViewportMetrics) private var viewportMetrics

    func makeUIViewController(context: Context) -> UIActivityViewController {
        let controller = UIActivityViewController(activityItems: activityItems, applicationActivities: nil)
        configureDuoSharePopover(for: controller, hingeRect: viewportMetrics.hingeRectInViewport)
        return controller
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {
        configureDuoSharePopover(for: controller, hingeRect: viewportMetrics.hingeRectInViewport)
    }
}
#endif
