import SwiftUI

/// Standalone renderer for Meeting Close-loop 2.0.
///
/// It does not depend on navigation, settings, or `AppViewModel`, so the main
/// app can embed it later from any sheet, inspector, or detail route.
enum MeetingActionChecklistExporter {
    static func openActionCount(in workflow: MeetingWorkflow) -> Int {
        workflow.inMeeting.actionItems.filter { $0.status != .done }.count
    }

    /// 将会议行动项（与关键决策）导出为 GitHub / Notion 兼容的 Markdown 任务清单（`- [ ]` / `- [x]`）。
    static func exportMarkdownChecklist(
        workflow: MeetingWorkflow,
        onlyOpen: Bool = false
    ) -> String {
        let items = onlyOpen
            ? workflow.inMeeting.actionItems.filter { $0.status != .done }
            : workflow.inMeeting.actionItems

        var lines: [String] = [
            "# \(workflow.title) · 会议行动项清单",
            ""
        ]
        if !workflow.inMeeting.decisions.isEmpty {
            lines.append("## 关键决策")
            for decision in workflow.inMeeting.decisions {
                let ownerSuffix = (decision.owner?.isEmpty == false) ? "（负责人：\(decision.owner!)）" : ""
                lines.append("- \(decision.text)\(ownerSuffix)")
            }
            lines.append("")
        }
        lines.append("## 行动项（共 \(items.count) 项）")
        if items.isEmpty {
            lines.append("- _当前无待办行动项_")
        } else {
            for item in items {
                let box = item.status == .done ? "[x]" : "[ ]"
                var meta: [String] = []
                if let owner = item.owner?.trimmingCharacters(in: .whitespacesAndNewlines), !owner.isEmpty {
                    meta.append("@\(owner)")
                }
                if let due = item.dueText?.trimmingCharacters(in: .whitespacesAndNewlines), !due.isEmpty {
                    meta.append("截止：\(due)")
                }
                let suffix = meta.isEmpty ? "" : " （\(meta.joined(separator: " · "))）"
                lines.append("- \(box) \(item.title)\(suffix)")
            }
        }
        return lines.joined(separator: "\n")
    }
}

struct MeetingWorkflowView: View {
    @State private var workflow: MeetingWorkflow
    let embeddedInSettings: Bool
    /// 设置页演示使用示例模式:页面标明转写是样例,不是用户自己的会议。
    let isExample: Bool
    private let sourceTitle: String
    private let sourceAttendees: [String]
    private let sourceTranscript: String?
    private let sourceNotes: MeetingNotes?
    private let preferredProvider: ProviderConfig?
    private let autoRunLLM: Bool

    @Bindable private var workflowStore = MeetingWorkflowStore.shared
    @Environment(\.duoLayoutContext) private var duoContext
    @State private var showingDeliverable = false
    @State private var isGeneratingLLM = false
    @State private var llmStatusBanner: String?
    @State private var llmUsedRealModel = false
    @State private var eventKitFeedback: String?
    @State private var eventKitIsError = false
    @State private var writingItemIDs: Set<UUID> = []
    @State private var writtenReminderIDs: Set<UUID> = []
    @State private var writtenCalendarIDs: Set<UUID> = []
    @State private var copiedDraftID: UUID?
    @State private var copiedActionChecklist = false
    @State private var hasTriggeredAutoLLM = false

    private let preTint = Color(red: 0.18, green: 0.48, blue: 0.74)
    private let inTint = Color(red: 0.85, green: 0.42, blue: 0.18)
    private let postTint = Color(red: 0.24, green: 0.58, blue: 0.35)

    init(workflow: MeetingWorkflow, embeddedInSettings: Bool = false, isExample: Bool = false) {
        _workflow = State(initialValue: workflow)
        self.embeddedInSettings = embeddedInSettings
        self.isExample = isExample
        self.sourceTitle = workflow.title
        self.sourceAttendees = workflow.attendees.map(\.name)
        self.sourceTranscript = nil
        self.sourceNotes = nil
        self.preferredProvider = nil
        self.autoRunLLM = false
    }

    init(
        title: String,
        attendees: [String] = [],
        transcript: String? = nil,
        notes: MeetingNotes? = nil,
        embeddedInSettings: Bool = false,
        isExample: Bool = false,
        preferredProvider: ProviderConfig? = nil,
        autoRunLLM: Bool = false
    ) {
        let initial = MeetingWorkflowService.generate(
            title: title,
            attendees: attendees,
            transcript: transcript,
            notes: notes
        )
        _workflow = State(initialValue: initial)
        self.embeddedInSettings = embeddedInSettings
        self.isExample = isExample
        self.sourceTitle = title
        self.sourceAttendees = attendees
        self.sourceTranscript = transcript
        self.sourceNotes = notes
        self.preferredProvider = preferredProvider
        self.autoRunLLM = autoRunLLM
    }

    private var usesDuoHingeSplit: Bool {
        !embeddedInSettings && duoContext.isInnerUnfolded && duoContext.hasVerticalHinge
    }

    var body: some View {
        let contentStage = Group {
            if usesDuoHingeSplit {
                GeometryReader { geo in
                    let gutter = duoContext.hingeGutter
                    let panes = iPhoneDuoLayoutContext.duoWorkbenchPaneWidths(
                        totalWidth: geo.size.width,
                        hingeGutter: gutter
                    )
                    HStack(alignment: .top, spacing: 0) {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                eraseView(workflowTopBanners)
                                eraseView(preMeetingSection)
                                eraseView(inMeetingSection)
                            }
                            .padding(16)
                        }
                        .scrollIndicators(.hidden)
                        .frame(width: panes.chatWidth)

                        DuoHingeGutterDivider(width: gutter, axis: .verticalCrease)

                        ScrollView {
                            VStack(alignment: .leading, spacing: 14) {
                                eraseView(postMeetingSection)
                            }
                            .padding(16)
                        }
                        .scrollIndicators(.hidden)
                        .frame(width: panes.workbenchWidth)
                    }
                }
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        eraseView(workflowTopBanners)
                        eraseView(preMeetingSection)
                        eraseView(inMeetingSection)
                        eraseView(postMeetingSection)
                    }
                    .padding(duoContext.isOuterCompact ? 14 : 20)
                }
                .scrollIndicators(.hidden)
            }
        }
        .background(Color.platformWindowBackground.ignoresSafeArea())
        .task {
            if autoRunLLM && !hasTriggeredAutoLLM {
                hasTriggeredAutoLLM = true
                await runLLMUpgrade()
            }
        }

        let sheetStage = eraseView(contentStage)
            .sheet(isPresented: $showingDeliverable) {
                DeliverableStudioView(request: DeliverableRequest(
                    title: "\(workflow.title) 会议交付物",
                    sourceKind: .meeting,
                    targetKind: .webpage,
                    sourceText: MeetingWorkflowService.deliverableSource(from: workflow),
                    audience: workflow.attendees.map(\.name).joined(separator: "、"),
                    goal: "把会前准备、会中捕获和会后追踪整理成可分享页面"
                ), showsCloseButton: true)
            }
            #if os(macOS)
            .frame(minWidth: 580, minHeight: embeddedInSettings ? 0 : 680)
            #endif

        #if os(iOS)
        if !embeddedInSettings && duoContext.isOuterCompact {
            eraseView(sheetStage).reclaimsStatusColumn()
        } else {
            eraseView(sheetStage)
        }
        #else
        eraseView(sheetStage)
        #endif
    }

    @ViewBuilder
    private var workflowTopBanners: some View {
        if isExample {
            eraseView(exampleNoticeCard)
        }
        if !workflowStore.workflows.isEmpty {
            eraseView(savedWorkflowsStrip)
        }
        eraseView(heroCard)
        if let llmStatusBanner {
            eraseView(feedbackBanner(llmStatusBanner, isError: !llmUsedRealModel && llmStatusBanner.contains("降级")))
        }
        if let eventKitFeedback {
            eraseView(feedbackBanner(eventKitFeedback, isError: eventKitIsError))
        }
        eraseView(phaseStrip)
    }
}

private extension MeetingWorkflowView {
    /// 示例模式横幅:告诉用户当前页是样例转写,不是本人会议。
    var exampleNoticeCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("示例演示", systemImage: "text.badge.star")
                .font(.subheadline.weight(.bold))
                .foregroundStyle(inTint)
            Text(MeetingWorkflowExampleCopy.transcriptNotice)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(inTint.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(inTint.opacity(0.22), lineWidth: 1)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(MeetingWorkflowExampleCopy.transcriptNotice)
    }

    var heroCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    heroTitleBlock
                    heroActionButtons
                }
                VStack(alignment: .leading, spacing: 10) {
                    heroTitleBlock
                    heroActionButtons
                }
            }

            if workflow.attendees.isEmpty {
                Label("尚未添加参会人", systemImage: "person.2")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                tagCloud(workflow.attendees.map { "\($0.name) · \($0.role.label)" }, tint: inTint)
            }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [inTint.opacity(0.14), preTint.opacity(0.10), postTint.opacity(0.10)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 18, style: .continuous)
        )
    }

    var heroTitleBlock: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                .font(.system(size: 28))
                .foregroundStyle(inTint)

            VStack(alignment: .leading, spacing: 5) {
                Text(isExample ? MeetingWorkflowExampleCopy.title : workflow.title)
                    .font(.title3.weight(.bold))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(isExample ? "会议闭环 2.0 · 示例 · \(sourceLabel)" : "会议闭环 2.0 · \(sourceLabel)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
            }
        }
    }

    var heroActionButtons: some View {
        let minHeight = iPhoneDuoChromeMetrics.findControlButtonSide
        let aiLabel = HStack(spacing: 5) {
            if isGeneratingLLM {
                ProgressView().controlSize(.mini)
            } else {
                Image(systemName: "sparkles")
            }
            Text(isGeneratingLLM ? "AI 生成中…" : "AI 深度闭环")
                .lineLimit(1)
        }
        .font(.caption.weight(.bold))
        .padding(.horizontal, 12)
        .frame(minHeight: minHeight)
        .background(inTint.opacity(0.15), in: Capsule(style: .continuous))
        .contentShape(Capsule())

        let delivLabel = Label("交付/发布", systemImage: "shippingbox.and.arrow.backward")
            .font(.caption.weight(.bold))
            .lineLimit(1)
            .padding(.horizontal, 12)
            .frame(minHeight: minHeight)
            .background(postTint.opacity(0.14), in: Capsule(style: .continuous))
            .contentShape(Capsule())

        return HStack(spacing: 8) {
            Button {
                Task { await runLLMUpgrade() }
            } label: {
                eraseView(aiLabel)
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(inTint.opacity(0.28), lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .foregroundStyle(inTint)
            .disabled(isGeneratingLLM)
            .fixedSize(horizontal: true, vertical: false)

            Button {
                showingDeliverable = true
            } label: {
                eraseView(delivLabel)
                    .overlay {
                        Capsule(style: .continuous)
                            .strokeBorder(postTint.opacity(0.24), lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .foregroundStyle(postTint)
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    var phaseStrip: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                phasePill(index: 1, title: "会前", subtitle: "\(workflow.preMeeting.agenda.count) 个议程", color: preTint)
                connector
                phasePill(index: 2, title: "会中", subtitle: "\(workflow.inMeeting.decisions.count) 个决策", color: inTint)
                connector
                phasePill(index: 3, title: "会后", subtitle: "\(workflow.postMeeting.reminderSuggestions.count) 个提醒", color: postTint)
            }
            VStack(spacing: 6) {
                phasePill(index: 1, title: "会前", subtitle: "\(workflow.preMeeting.agenda.count) 个议程", color: preTint)
                phasePill(index: 2, title: "会中", subtitle: "\(workflow.inMeeting.decisions.count) 个决策", color: inTint)
                phasePill(index: 3, title: "会后", subtitle: "\(workflow.postMeeting.reminderSuggestions.count) 个提醒", color: postTint)
            }
        }
        .padding(.horizontal, 2)
    }

    var connector: some View {
        Rectangle()
            .fill(Color.secondary.opacity(0.22))
            .frame(width: 18, height: 2)
    }

    func phasePill(index: Int, title: String, subtitle: String, color: Color) -> some View {
        HStack(spacing: 8) {
            Text("\(index)")
                .font(.caption.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 22, height: 22)
                .background(color, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.caption.weight(.bold))
                Text(subtitle).font(.caption2).foregroundStyle(.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(color.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    var preMeetingSection: some View {
        phaseSection(title: "会前准备", icon: "calendar.badge.checkmark", tint: preTint) {
            if !workflow.preMeeting.objective.isEmpty {
                labeledText("目标", workflow.preMeeting.objective)
            }

            if !workflow.preMeeting.agenda.isEmpty {
                subsectionTitle("议程")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(workflow.preMeeting.agenda) { item in
                        agendaRow(item)
                    }
                }
            }

            if !workflow.preMeeting.preparationItems.isEmpty {
                subsectionTitle("准备清单")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(workflow.preMeeting.preparationItems) { item in
                        checklistRow(
                            title: item.title,
                            meta: item.owner,
                            required: item.isRequired,
                            tint: preTint
                        )
                    }
                }
            }

            if !workflow.preMeeting.questionsToResolve.isEmpty {
                subsectionTitle("待解决问题")
                bulletList(workflow.preMeeting.questionsToResolve, tint: preTint)
            }
        }
    }

    var inMeetingSection: some View {
        phaseSection(title: "会中捕获", icon: "waveform.badge.mic", tint: inTint) {
            labeledText("摘要", workflow.inMeeting.summary)

            if !workflow.inMeeting.captureHints.isEmpty {
                subsectionTitle("捕获提示")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(workflow.inMeeting.captureHints) { hint in
                        compactCard(icon: "scope", title: hint.title, detail: hint.detail, tint: inTint)
                    }
                }
            }

            if !workflow.inMeeting.decisions.isEmpty {
                subsectionTitle("决策")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(workflow.inMeeting.decisions) { decision in
                        compactCard(
                            icon: "checkmark.seal",
                            title: decision.text,
                            detail: joinedMeta(["负责人：\(decision.owner ?? "")", decision.evidence]),
                            tint: inTint
                        )
                    }
                }
            }

            if !workflow.inMeeting.risks.isEmpty {
                subsectionTitle("风险")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(workflow.inMeeting.risks) { risk in
                        riskRow(risk)
                    }
                }
            }

            if !workflow.inMeeting.actionItems.isEmpty {
                HStack(spacing: 8) {
                    subsectionTitle("行动项")
                    Spacer()
                    Button {
                        let md = MeetingActionChecklistExporter.exportMarkdownChecklist(workflow: workflow)
                        Platform.copyText(md)
                        copiedActionChecklist = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.8))
                            copiedActionChecklist = false
                        }
                    } label: {
                        Label(
                            copiedActionChecklist ? "已复制清单" : "导出清单",
                            systemImage: copiedActionChecklist ? "checkmark" : "doc.on.doc"
                        )
                        .font(.caption2.weight(.bold))
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background(inTint.opacity(0.12), in: Capsule())
                        .foregroundStyle(inTint)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("kown.meetingExportChecklist")

                    Button {
                        Task { await writeAllActionsToReminders() }
                    } label: {
                        Label("全部写入提醒", systemImage: "checklist.checked")
                            .font(.caption2.weight(.bold))
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(postTint.opacity(0.12), in: Capsule())
                            .foregroundStyle(postTint)
                    }
                    .buttonStyle(.plain)
                }
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(workflow.inMeeting.actionItems) { action in
                        actionRow(action, tint: inTint)
                    }
                }
            }
        }
    }

    var postMeetingSection: some View {
        phaseSection(title: "会后追踪", icon: "checklist.checked", tint: postTint) {
            labeledText("追踪概览", workflow.postMeeting.trackingSummary)

            if !workflow.postMeeting.followUpDrafts.isEmpty {
                subsectionTitle("跟进消息草稿")
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(workflow.postMeeting.followUpDrafts) { draft in
                        draftCard(draft)
                    }
                }
            }

            if !workflow.postMeeting.reminderSuggestions.isEmpty {
                subsectionTitle("提醒建议")
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(workflow.postMeeting.reminderSuggestions) { reminder in
                        reminderRow(reminder)
                    }
                }
            }
        }
    }

    func phaseSection<Content: View>(
        title: String,
        icon: String,
        tint: Color,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.headline.weight(.bold))
                .foregroundStyle(tint)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.background.secondary, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(tint.opacity(0.18), lineWidth: 1)
        }
    }

    func subsectionTitle(_ title: String) -> some View {
        Text(title)
            .font(.subheadline.weight(.bold))
            .foregroundStyle(.secondary)
            .padding(.top, 4)
    }

    func labeledText(_ label: String, _ text: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            Text(text.isEmpty ? "暂无内容" : text)
                .font(.callout)
                .foregroundStyle(text.isEmpty ? .secondary : .primary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    func agendaRow(_ item: MeetingWorkflow.AgendaItem) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "line.3.horizontal.decrease.circle")
                .foregroundStyle(preTint)
                .font(.callout)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline) {
                    Text(item.title).font(.callout.weight(.medium))
                    Spacer(minLength: 8)
                    if let minutes = item.minutes {
                        Text("\(minutes) min")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                if let detail = item.detail, !detail.isEmpty {
                    Text(detail).font(.caption).foregroundStyle(.secondary)
                }
                if let owner = item.owner, !owner.isEmpty {
                    Label(owner, systemImage: "person")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
        }
        .padding(10)
        .background(preTint.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func checklistRow(title: String, meta: String?, required: Bool, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: required ? "checkmark.circle" : "circle")
                .foregroundStyle(tint)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.callout)
                if let meta, !meta.isEmpty {
                    Text(meta).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    func compactCard(icon: String, title: String, detail: String?, tint: Color) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: icon)
                .foregroundStyle(tint)
                .font(.callout)
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.callout.weight(.medium))
                if let detail, !detail.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(10)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func riskRow(_ risk: MeetingWorkflow.Risk) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                Image(systemName: "exclamationmark.triangle")
                    .foregroundStyle(color(for: risk.level))
                Text(risk.text)
                    .font(.callout.weight(.medium))
                    .frame(maxWidth: .infinity, alignment: .leading)
                Text(risk.level.label)
                    .font(.caption2.weight(.bold))
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .foregroundStyle(color(for: risk.level))
                    .background(color(for: risk.level).opacity(0.12), in: Capsule())
            }
            if let mitigation = risk.mitigation, !mitigation.isEmpty {
                Text(mitigation)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.leading, 26)
            }
        }
        .padding(10)
        .background(color(for: risk.level).opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func actionRow(_ action: MeetingWorkflow.ActionItem, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: action.status == .done ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(action.status == .done ? postTint : tint)
                VStack(alignment: .leading, spacing: 5) {
                    Text(action.title)
                        .font(.callout.weight(.medium))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    tagCloud(actionMeta(action), tint: tint)
                }
            }
            HStack(spacing: 8) {
                eventKitActionButton(
                    id: action.id,
                    isCalendar: false,
                    done: writtenReminderIDs.contains(action.id)
                ) {
                    Task {
                        await writeReminder(
                            id: action.id,
                            title: action.reminderTitle,
                            notes: "来自会议「\(workflow.title)」\n\(workflow.inMeeting.summary)",
                            due: action.dueDate
                        )
                    }
                }
                eventKitActionButton(
                    id: action.id,
                    isCalendar: true,
                    done: writtenCalendarIDs.contains(action.id)
                ) {
                    Task {
                        await writeCalendarEvent(
                            id: action.id,
                            title: action.reminderTitle,
                            notes: "来自会议「\(workflow.title)」\n\(workflow.inMeeting.summary)",
                            start: action.dueDate ?? defaultEventStartDate()
                        )
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 26)
        }
        .padding(10)
        .background(tint.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func draftCard(_ draft: MeetingWorkflow.FollowUpDraft) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label(draft.channel.label, systemImage: draft.channel == .email ? "envelope" : "message")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(postTint)
                Spacer()
                Text(draft.audience)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button {
                    Platform.copyText("\(draft.subject)\n\n\(draft.body)")
                    copiedDraftID = draft.id
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.5))
                        if copiedDraftID == draft.id { copiedDraftID = nil }
                    }
                } label: {
                    Label(copiedDraftID == draft.id ? "已复制" : "复制", systemImage: copiedDraftID == draft.id ? "checkmark" : "doc.on.doc")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(postTint.opacity(0.14), in: Capsule())
                        .foregroundStyle(postTint)
                }
                .buttonStyle(.plain)
            }
            Text(draft.subject)
                .font(.callout.weight(.semibold))
            Text(draft.body)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textSelection(.enabled)
        }
        .padding(12)
        .background(postTint.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func reminderRow(_ reminder: MeetingWorkflow.ReminderSuggestion) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "bell.badge")
                    .foregroundStyle(postTint)
                VStack(alignment: .leading, spacing: 4) {
                    Text(reminder.title)
                        .font(.callout.weight(.medium))
                    Text(reminder.reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let date = reminder.suggestedAt {
                        Label(dateLabel(date), systemImage: "clock")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
            HStack(spacing: 8) {
                eventKitActionButton(
                    id: reminder.id,
                    isCalendar: false,
                    done: writtenReminderIDs.contains(reminder.id)
                ) {
                    Task {
                        await writeReminder(
                            id: reminder.id,
                            title: reminder.title,
                            notes: "会议「\(workflow.title)」提醒建议：\(reminder.reason)",
                            due: reminder.suggestedAt
                        )
                    }
                }
                eventKitActionButton(
                    id: reminder.id,
                    isCalendar: true,
                    done: writtenCalendarIDs.contains(reminder.id)
                ) {
                    Task {
                        await writeCalendarEvent(
                            id: reminder.id,
                            title: reminder.title,
                            notes: "会议「\(workflow.title)」提醒建议：\(reminder.reason)",
                            start: reminder.suggestedAt ?? defaultEventStartDate()
                        )
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.leading, 26)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(postTint.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    func bulletList(_ values: [String], tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(values, id: \.self) { value in
                HStack(alignment: .top, spacing: 8) {
                    Text("•").foregroundStyle(tint)
                    Text(value).font(.callout)
                }
            }
        }
    }

    func tagCloud(_ values: [String], tint: Color) -> some View {
        let cleaned = values
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        return FlowLikeTags(values: cleaned, tint: tint)
    }

    func actionMeta(_ action: MeetingWorkflow.ActionItem) -> [String] {
        var values = [action.status.label]
        if let owner = action.owner, !owner.isEmpty { values.append(owner) }
        if let dueText = action.dueText, !dueText.isEmpty { values.append(dueText) }
        if action.dueText == nil, action.dueDate != nil { values.append("有截止日期") }
        return values
    }

    func joinedMeta(_ values: [String?]) -> String? {
        let joined = values
            .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && !$0.hasSuffix("：") }
            .joined(separator: " · ")
        return joined.isEmpty ? nil : joined
    }

    func color(for level: MeetingWorkflow.RiskLevel) -> Color {
        switch level {
        case .low: return postTint
        case .medium: return inTint
        case .high: return Color.red
        }
    }

    var sourceLabel: String {
        switch workflow.source {
        case .manual: return "手动输入"
        case .transcript: return "来自转写"
        case .meetingNotes: return "来自 MeetingNotes"
        case .transcriptAndNotes: return "转写 + MeetingNotes"
        }
    }

    func dateLabel(_ date: Date) -> String {
        date.formatted(.dateTime.month().day().hour().minute())
    }

    var savedWorkflowsStrip: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("已保存会议闭环（\(workflowStore.workflows.count)）")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(workflowStore.workflows.prefix(12)) { saved in
                        let selected = saved.id == workflow.id
                        Button {
                            workflow = saved
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "doc.text.fill")
                                Text(saved.title)
                                    .lineLimit(1)
                            }
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            .background(
                                selected ? preTint : Color.platformControlBackground.opacity(0.75),
                                in: Capsule(style: .continuous)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    func feedbackBanner(_ text: String, isError: Bool) -> some View {
        let color: Color = isError ? .orange : postTint
        return Label(text, systemImage: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(color)
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(color.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(color.opacity(0.22), lineWidth: 1)
            }
    }

    func eventKitActionButton(
        id: UUID,
        isCalendar: Bool,
        done: Bool,
        action: @escaping () -> Void
    ) -> some View {
        let busy = writingItemIDs.contains(id)
        let title = done
            ? (isCalendar ? "已写入日历" : "已写入提醒")
            : (isCalendar ? "写入日历" : "写入提醒")
        let icon = done
            ? "checkmark.circle.fill"
            : (isCalendar ? "calendar.badge.plus" : "checklist")
        let color: Color = done ? postTint : (isCalendar ? preTint : inTint)
        return Button(action: action) {
            HStack(spacing: 4) {
                if busy {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: icon)
                }
                Text(title)
            }
            .font(.caption2.weight(.bold))
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .foregroundStyle(color)
            .background(color.opacity(0.12), in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }

    @MainActor
    func runLLMUpgrade() async {
        guard !isGeneratingLLM else { return }
        isGeneratingLLM = true
        defer { isGeneratingLLM = false }

        let fallbackTranscript = sourceTranscript ?? MeetingWorkflowService.deliverableSource(from: workflow)
        let result = await MeetingWorkflowService.generateWithLLM(
            title: sourceTitle.isEmpty ? workflow.title : sourceTitle,
            attendees: sourceAttendees.isEmpty ? workflow.attendees.map(\.name) : sourceAttendees,
            transcript: fallbackTranscript,
            notes: sourceNotes,
            provider: preferredProvider,
            persistTo: isExample ? nil : workflowStore
        )
        workflow = result.workflow
        llmUsedRealModel = result.usedLLM
        if result.usedLLM {
            let modelName = result.providerName ?? "LLM"
            llmStatusBanner = "已通过 \(modelName) 生成结构化会议闭环" + (isExample ? "" : "并持久化至 meeting_workflows.json")
        } else if let reason = result.fallbackReason {
            llmStatusBanner = reason
        }
    }

    @MainActor
    func writeReminder(id: UUID, title: String, notes: String?, due: Date?) async {
        writingItemIDs.insert(id)
        defer { writingItemIDs.remove(id) }
        #if canImport(EventKit)
        do {
            _ = try await EventKitService.shared.createReminder(title: title, notes: notes, due: due)
            writtenReminderIDs.insert(id)
            eventKitIsError = false
            eventKitFeedback = "已写入系统「提醒事项」：\(title)"
        } catch {
            eventKitIsError = true
            eventKitFeedback = "写入提醒事项失败：\(error.localizedDescription)"
        }
        #else
        eventKitIsError = true
        eventKitFeedback = "当前平台不支持写入系统提醒事项。"
        #endif
    }

    @MainActor
    func writeCalendarEvent(id: UUID, title: String, notes: String?, start: Date) async {
        writingItemIDs.insert(id)
        defer { writingItemIDs.remove(id) }
        #if canImport(EventKit)
        do {
            _ = try await EventKitService.shared.createEvent(
                title: title,
                notes: notes,
                start: start,
                end: nil,
                location: nil
            )
            writtenCalendarIDs.insert(id)
            eventKitIsError = false
            eventKitFeedback = "已写入系统「日历」：\(title)"
        } catch {
            eventKitIsError = true
            eventKitFeedback = "写入日历失败：\(error.localizedDescription)"
        }
        #else
        eventKitIsError = true
        eventKitFeedback = "当前平台不支持写入系统日历。"
        #endif
    }

    @MainActor
    func writeAllActionsToReminders() async {
        #if canImport(EventKit)
        var succeeded = 0
        var firstError: String?
        for action in workflow.inMeeting.actionItems {
            writingItemIDs.insert(action.id)
            do {
                _ = try await EventKitService.shared.createReminder(
                    title: action.reminderTitle,
                    notes: "来自会议「\(workflow.title)」\n\(workflow.inMeeting.summary)",
                    due: action.dueDate
                )
                writtenReminderIDs.insert(action.id)
                succeeded += 1
            } catch {
                if firstError == nil { firstError = error.localizedDescription }
            }
            writingItemIDs.remove(action.id)
        }
        if succeeded > 0 {
            eventKitIsError = false
            eventKitFeedback = "已批量写入 \(succeeded) 条行动项到系统「提醒事项」。"
        } else if let firstError {
            eventKitIsError = true
            eventKitFeedback = "批量写入失败：\(firstError)"
        }
        #else
        eventKitIsError = true
        eventKitFeedback = "当前平台不支持写入系统提醒事项。"
        #endif
    }

    func defaultEventStartDate() -> Date {
        Calendar.current.date(byAdding: .hour, value: 1, to: Date()) ?? Date().addingTimeInterval(3600)
    }
}

@inline(never)
private func eraseView<V: View>(_ view: V) -> AnyView {
    AnyView(view)
}

private struct FlowLikeTags: View {
    let values: [String]
    let tint: Color

    var body: some View {
        if values.isEmpty {
            EmptyView()
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 86), spacing: 6)], alignment: .leading, spacing: 6) {
                ForEach(values, id: \.self) { value in
                    let chipBase = Text(value)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)

                    eraseView(chipBase)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .foregroundStyle(tint)
                        .background(tint.opacity(0.10), in: Capsule())
                }
            }
        }
    }
}

/// 设置页会议闭环示例文案。标题、入口副标题和页内说明都标明这是样例。
enum MeetingWorkflowExampleCopy {
    static let title = "会议闭环示例"
    static let attendees = ["我", "团队"]
    static let transcript = "我们决定先上线连接器中心。下周三前补齐 Agent 运行中心。风险是入口太分散,需要统一到设置页。"
    static let settingsSubtitle = "示例演示:用样例转写展示会前准备、会中捕获到会后行动项追踪,不是你的真实会议。"
    static let transcriptNotice = "以下转写是样例文本,不是你自己的会议记录。生成的议程、决策和行动项仅用于演示会议闭环。"
}
