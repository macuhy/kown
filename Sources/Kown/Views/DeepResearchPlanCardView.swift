import SwiftUI

/// 可编辑的深度研究计划卡片（搭配 `DeepResearchEngine.generatePlan` 使用）。
///
/// 支持：
/// - 增 / 删 / 改 / 勾选启用研究子问题；
/// - 选择检索源（公网 + 本地知识库 / 仅公网 / 仅本地知识库）与目标知识库资料夹；
/// - 选择可选的异构审稿模型（用不同厂商模型做缺口查验与终稿审校）；
/// - 确认后启动有界并发深度研究。
struct DeepResearchPlanCardView: View {
    @Binding var plan: ResearchPlan
    let availableFolders: [KnowledgeFolder]
    let availableReviewers: [ProviderConfig]
    var isRunning: Bool = false
    var onStart: (ResearchPlan) -> Void
    var onCancel: (() -> Void)? = nil

    @State private var newSubQuestion: String = ""

    private let tint = Color(red: 0.36, green: 0.50, blue: 0.92)

    private var eligibleReviewers: [ProviderConfig] {
        availableReviewers.filter { $0.enabled && !$0.kind.isCLI }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            subQuestionsSection
            Divider()
            optionsSection
            footerActions
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.22), lineWidth: 1)
        }
    }

    // MARK: - 顶部标题

    private var header: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "list.bullet.clipboard")
                .font(.title3.weight(.semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 34)
                .background(tint.opacity(0.12), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 8) {
                    Text("研究计划大纲")
                        .font(.headline)
                    Text("\(plan.activeQuestions.count)/\(plan.subQuestions.count) 项启用")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(tint)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(tint.opacity(0.12), in: Capsule())
                }
                Text(plan.question)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - 子问题列表（增删改）

    private var subQuestionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("子问题拆解（每轮最多 3 路并发检索）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)

            ForEach($plan.subQuestions) { $sub in
                HStack(spacing: 8) {
                    Button {
                        sub.enabled.toggle()
                    } label: {
                        Image(systemName: sub.enabled ? "checkmark.circle.fill" : "circle")
                            .foregroundStyle(sub.enabled ? tint : .secondary)
                            .frame(width: TapTarget.iconSide, height: TapTarget.iconSide)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(sub.enabled ? "禁用此子问题" : "启用此子问题")

                    TextField("输入研究子问题", text: $sub.text, axis: .vertical)
                        .textFieldStyle(.roundedBorder)
                        .lineLimit(1...3)
                        .opacity(sub.enabled ? 1.0 : 0.55)

                    Button(role: .destructive) {
                        removeSubQuestion(id: sub.id)
                    } label: {
                        Image(systemName: "minus.circle.fill")
                            .foregroundStyle(.red.opacity(0.8))
                            .frame(width: TapTarget.iconSide, height: TapTarget.iconSide)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .padding(.leading, 4)
                    .disabled(plan.subQuestions.count <= 1)
                    .accessibilityLabel("删除子问题")
                }
            }

            if plan.subQuestions.count < DeepResearchEngine.maxSubQuestions {
                HStack(spacing: 8) {
                    TextField("补充新的研究子问题…", text: $newSubQuestion)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { appendSubQuestion() }
                    Button {
                        appendSubQuestion()
                    } label: {
                        Label("添加", systemImage: "plus")
                    }
                    .buttonStyle(.bordered)
                    .disabled(newSubQuestion.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - 检索源 & 异构审稿配置

    private var optionsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    sourceScopePicker
                    if plan.sourceScope.includesLocal, !availableFolders.isEmpty {
                        knowledgeFolderPicker
                    }
                }
                VStack(alignment: .leading, spacing: 8) {
                    sourceScopePicker
                    if plan.sourceScope.includesLocal, !availableFolders.isEmpty {
                        knowledgeFolderPicker
                    }
                }
            }

            if !eligibleReviewers.isEmpty {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 12) {
                        reviewerPicker
                        roundsStepper
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        reviewerPicker
                        roundsStepper
                    }
                }
            } else {
                roundsStepper
            }
        }
    }

    private var sourceScopePicker: some View {
        HStack(spacing: 6) {
            Text("检索源")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Picker("检索源", selection: $plan.sourceScope) {
                ForEach(ResearchSourceScope.allCases) { scope in
                    Label(scope.displayName, systemImage: scope.symbolName).tag(scope)
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private var knowledgeFolderPicker: some View {
        HStack(spacing: 6) {
            Text("知识库")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Picker("本地知识库", selection: $plan.knowledgeFolderID) {
                Text("当前会话绑定").tag(UUID?.none)
                ForEach(availableFolders) { folder in
                    Text("\(folder.name) (\(folder.docs.count) 篇)").tag(UUID?.some(folder.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private var reviewerPicker: some View {
        HStack(spacing: 6) {
            Text("异构审稿")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Picker("异构审稿模型", selection: Binding(
                get: { plan.enableHeterogeneousReview ? plan.reviewerProviderID : nil },
                set: { newID in
                    plan.reviewerProviderID = newID
                    plan.enableHeterogeneousReview = (newID != nil)
                }
            )) {
                Text("不启用").tag(UUID?.none)
                ForEach(eligibleReviewers) { cfg in
                    Text("\(cfg.displayName) · \(cfg.model)").tag(UUID?.some(cfg.id))
                }
            }
            .labelsHidden()
            .pickerStyle(.menu)
        }
    }

    private var roundsStepper: some View {
        Stepper(value: $plan.maxRounds, in: 1...DeepResearchEngine.maxRounds) {
            Text("最多 \(plan.maxRounds) 轮深挖")
                .font(.caption)
                .monospacedDigit()
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - 底部操作栏

    private var footerActions: some View {
        HStack(spacing: 10) {
            if let onCancel {
                Button("取消", role: .cancel) {
                    onCancel()
                }
                .buttonStyle(.bordered)
                .disabled(isRunning)
            }
            Spacer()
            Button {
                onStart(plan)
            } label: {
                if isRunning {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("正在研究中…")
                    }
                } else {
                    Label("按计划开始研究", systemImage: "play.fill")
                }
            }
            .buttonStyle(.borderedProminent)
            .disabled(isRunning || plan.activeQuestions.isEmpty)
        }
    }

    // MARK: - 动作

    private func appendSubQuestion() {
        let trimmed = newSubQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, plan.subQuestions.count < DeepResearchEngine.maxSubQuestions else { return }
        plan.subQuestions.append(ResearchPlan.SubQuestion(text: trimmed, enabled: true))
        newSubQuestion = ""
    }

    private func removeSubQuestion(id: UUID) {
        guard plan.subQuestions.count > 1 else { return }
        plan.subQuestions.removeAll { $0.id == id }
    }
}
