import SwiftUI
import UIKit

/// 键盘面板 UI:顶部操作按钮 → 中间结果区 → 底部地球键 + 插入/复制。
struct KeyboardRootView: View {
    let model: KeyboardModel
    /// 地球键需要直接给 UIInputViewController 发 handleInputModeList(必须由按钮事件触发)。
    weak var controller: UIInputViewController?

    /// 宽屏阈值（覆盖 iPhone Duo 展开内屏 / 横屏 / iPad），启用更舒展的双层/宽距排版。
    private static let wideScreenWidthThreshold: CGFloat = 500
    /// 7.6" 内屏展开横屏阈值：启用「左动作 + 中央 24pt 折痕留白槽 + 右结果/发送」对称双栏布局。
    private static let dualPaneWidthThreshold: CGFloat = 760
    /// iPhone Duo 物理折痕留白槽宽度（零文字/零按钮压线）。
    private static let hingeGutterWidth: CGFloat = 24
    /// 流式滚底节流间隔（120ms），将 50-80Hz 滚动重排压回 ≤10Hz。
    private static let scrollThrottleInterval: TimeInterval = 0.12

    @State private var lastScrollAt: Date = .distantPast
    @State private var trailingScrollTask: Task<Void, Never>?

    var body: some View {
        GeometryReader { geo in
            let isDualPane = geo.size.width >= Self.dualPaneWidthThreshold
            let isWide = geo.size.width >= Self.wideScreenWidthThreshold
            let isCompactLandscape = isWide && !isDualPane && geo.size.height < 200
            Group {
                if !model.hasFullAccess {
                    singleColumnShell(isWide: isWide, isCompactLandscape: isCompactLandscape) {
                        fullAccessGuide
                    }
                } else if model.config == nil {
                    singleColumnShell(isWide: isWide, isCompactLandscape: isCompactLandscape) {
                        configGuide
                    }
                } else if isDualPane {
                    hingeSymmetricDualPane(totalWidth: geo.size.width)
                } else {
                    singleColumnShell(isWide: isWide, isCompactLandscape: isCompactLandscape) {
                        actionsArea(isWide: isWide && !isCompactLandscape)
                        resultArea
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .onDisappear {
            trailingScrollTask?.cancel()
            trailingScrollTask = nil
        }
    }

    private func singleColumnShell<Content: View>(
        isWide: Bool,
        isCompactLandscape: Bool,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(spacing: isCompactLandscape ? 6 : (isWide ? 10 : 8)) {
            content()
            bottomBar(isWide: isWide)
        }
        .padding(.horizontal, isWide ? 16 : 10)
        .padding(.top, isCompactLandscape ? 6 : (isWide ? 10 : 8))
        .padding(.bottom, isCompactLandscape ? 5 : (isWide ? 8 : 6))
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 7.6" 内屏展开横屏对称双栏键盘：
    /// 左半屏 2 列快捷动作+地球/退格键 | 中央 24pt 折痕留白槽 | 右半屏结果区+插入/复制/发送键。
    private func hingeSymmetricDualPane(totalWidth: CGFloat) -> some View {
        let horizontalInset: CGFloat = 14
        let usableWidth = max(0, totalWidth - horizontalInset * 2 - Self.hingeGutterWidth)
        let paneWidth = usableWidth * 0.5
        let gridColumns = [
            GridItem(.flexible(), spacing: 8),
            GridItem(.flexible(), spacing: 8)
        ]

        return HStack(spacing: Self.hingeGutterWidth) {
            VStack(spacing: 8) {
                ScrollView(showsIndicators: false) {
                    LazyVGrid(columns: gridColumns, spacing: 7) {
                        dualPaneScreenshotTile
                        ForEach(KeyboardAction.allCases) { action in
                            dualPaneActionTile(action)
                        }
                        ForEach(model.customSkills) { skill in
                            dualPaneSkillTile(skill)
                        }
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)

                dualPaneLeadingControls
            }
            .frame(width: paneWidth, alignment: .leading)

            VStack(spacing: 8) {
                resultArea
                dualPaneTrailingControls
            }
            .frame(width: paneWidth, alignment: .leading)
        }
        .padding(.horizontal, horizontalInset)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var dualPaneScreenshotTile: some View {
        Button {
            model.replyFromLatestScreenshot()
        } label: {
            HStack(spacing: 5) {
                if model.isPreparingShot {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: "photo.on.rectangle.angled").font(.caption)
                }
                Text(model.isPreparingShot ? "读取截图" : "截屏回复")
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                model.isPreparingShot ? Color.accentColor.opacity(0.18) : Color(uiColor: .secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(model.isStreaming || model.isPreparingShot)
    }

    private func dualPaneActionTile(_ action: KeyboardAction) -> some View {
        let isRunning = model.runningAction == action
        return Button {
            model.run(action)
        } label: {
            HStack(spacing: 5) {
                if isRunning {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: action.icon).font(.caption)
                }
                Text(isRunning ? "停止" : action.label)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isRunning ? Color.accentColor.opacity(0.18) : Color(uiColor: .secondarySystemBackground),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
        }
        .buttonStyle(.plain)
        .disabled(model.isStreaming && !isRunning)
    }

    private func dualPaneSkillTile(_ skill: KeyboardSkillItem) -> some View {
        let isRunning = model.runningSkillID == skill.id
        return Button {
            model.run(skill: skill)
        } label: {
            HStack(spacing: 5) {
                if isRunning {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: skill.icon).font(.caption).foregroundStyle(.teal)
                }
                Text(isRunning ? "停止" : skill.name)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                isRunning ? Color.teal.opacity(0.24) : Color.teal.opacity(0.11),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(Color.teal.opacity(isRunning ? 0.55 : 0.25), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.isStreaming && !isRunning)
    }

    private var dualPaneLeadingControls: some View {
        HStack(spacing: 8) {
            if model.needsGlobe {
                GlobeKey(controller: controller)
                    .frame(width: 42, height: 32)
                    .background(Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            Button {
                model.deleteBackward()
            } label: {
                Image(systemName: "delete.left")
                    .font(.body)
                    .foregroundStyle(.primary)
                    .frame(width: 42, height: 32)
                    .background(Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }
            .buttonStyle(.plain)
            if !model.sourceNote.isEmpty {
                Text(model.sourceNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
    }

    private var dualPaneTrailingControls: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            resultActionButtons
        }
    }

    // MARK: 引导态

    /// 未授予「完全访问」:键盘进程没网络、也读不到 App Group 配置,内联展示 3 步开启路径 + 重新检测 + 本地复制降级。
    private var fullAccessGuide: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "lock.shield")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.orange)
                Text("需要开启「完全访问」")
                    .font(.subheadline.weight(.semibold))
            }
            Text("前往 设置 → 通用 → 键盘 → 键盘 → Kown，打开「允许完全访问」以启用联网 AI 与截屏回复。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            HStack(spacing: 8) {
                Button {
                    model.requestRefreshState()
                } label: {
                    Label("已开启，重新检测", systemImage: "arrow.clockwise")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)

                Button {
                    model.copyFallbackContent()
                } label: {
                    Label(model.fallbackCopied ? "已复制原文" : "复制当前输入",
                          systemImage: model.fallbackCopied ? "checkmark" : "doc.on.clipboard")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    /// 主 app 还没共享模型配置。
    private var configGuide: some View {
        VStack(spacing: 7) {
            HStack(spacing: 6) {
                Image(systemName: "app.badge")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("还没有可用的模型配置")
                    .font(.subheadline.weight(.semibold))
            }
            Text("打开 Kown 主 app → 设置 → 模型，开启「AI 键盘」开关共享模型后即可使用。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
            Button {
                model.requestRefreshState()
            } label: {
                Label("刷新配置", systemImage: "arrow.clockwise")
                    .font(.caption.weight(.semibold))
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(uiColor: .secondarySystemBackground),
                    in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    // MARK: 操作按钮排（紧凑单行 / 宽屏如 Duo 内屏舒展双层排版）

    @ViewBuilder
    private func actionsArea(isWide: Bool) -> some View {
        if isWide {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 10) {
                        screenshotReplyChip(isWide: true)
                        ForEach(KeyboardAction.allCases) { action in
                            actionChip(action, isWide: true)
                        }
                        if model.customSkills.isEmpty {
                            Spacer(minLength: 0)
                        }
                    }
                }
                if !model.customSkills.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            Label("自定义技能", systemImage: "sparkles")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(.teal)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 5)
                                .background(Color.teal.opacity(0.12), in: Capsule(style: .continuous))
                            ForEach(model.customSkills) { skill in
                                customSkillChip(skill, isWide: true)
                            }
                        }
                    }
                }
            }
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    screenshotReplyChip(isWide: false)
                    ForEach(KeyboardAction.allCases) { action in
                        actionChip(action, isWide: false)
                    }
                    if !model.customSkills.isEmpty {
                        Capsule()
                            .fill(Color.secondary.opacity(0.28))
                            .frame(width: 1, height: 18)
                            .padding(.horizontal, 2)
                        ForEach(model.customSkills) { skill in
                            customSkillChip(skill, isWide: false)
                        }
                    }
                }
            }
        }
    }

    private func screenshotReplyChip(isWide: Bool) -> some View {
        Button {
            model.replyFromLatestScreenshot()
        } label: {
            HStack(spacing: isWide ? 5 : 4) {
                if model.isPreparingShot {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.caption)
                }
                Text(model.isPreparingShot ? "读取截图" : "截屏回复")
                    .font(.footnote.weight(.medium))
            }
            .padding(.horizontal, isWide ? 14 : 11)
            .padding(.vertical, isWide ? 8 : 7)
            .background(model.isPreparingShot ? Color.accentColor.opacity(0.18)
                                              : Color(uiColor: .secondarySystemBackground),
                        in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.isStreaming || model.isPreparingShot)
    }

    private func actionChip(_ action: KeyboardAction, isWide: Bool) -> some View {
        let isRunning = model.runningAction == action
        return Button {
            model.run(action)
        } label: {
            HStack(spacing: isWide ? 5 : 4) {
                if isRunning {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: action.icon)
                        .font(.caption)
                }
                Text(isRunning ? "停止" : action.label)
                    .font(.footnote.weight(.medium))
            }
            .padding(.horizontal, isWide ? 14 : 11)
            .padding(.vertical, isWide ? 8 : 7)
            .background(isRunning ? Color.accentColor.opacity(0.18)
                                  : Color(uiColor: .secondarySystemBackground),
                        in: Capsule(style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(model.isStreaming && !isRunning)
    }

    private func customSkillChip(_ skill: KeyboardSkillItem, isWide: Bool) -> some View {
        let isRunning = model.runningSkillID == skill.id
        return Button {
            model.run(skill: skill)
        } label: {
            HStack(spacing: isWide ? 5 : 4) {
                if isRunning {
                    ProgressView()
                        .controlSize(.mini)
                } else {
                    Image(systemName: skill.icon)
                        .font(.caption)
                        .foregroundStyle(.teal)
                }
                Text(isRunning ? "停止" : skill.name)
                    .font(.footnote.weight(.medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, isWide ? 14 : 11)
            .padding(.vertical, isWide ? 8 : 7)
            .background(
                isRunning ? Color.teal.opacity(0.24) : Color.teal.opacity(0.11),
                in: Capsule(style: .continuous)
            )
            .overlay {
                Capsule(style: .continuous)
                    .strokeBorder(Color.teal.opacity(isRunning ? 0.55 : 0.25), lineWidth: 1)
            }
        }
        .buttonStyle(.plain)
        .disabled(model.isStreaming && !isRunning)
    }

    // MARK: 结果区

    private var resultArea: some View {
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color(uiColor: .secondarySystemBackground))
            if let err = model.errorText {
                errorFallbackView(err)
            } else if model.isPreparingShot {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.mini)
                    Text("读取最近截图…")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
            } else if model.result.isEmpty && !model.isStreaming {
                Text("选中或输入文字后点上面的操作;输入框没有文字时会改用剪贴板内容。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(10)
            } else if model.isStreaming {
                ScrollViewReader { scroll in
                    ScrollView {
                        Text(model.result + " ▍")
                            .font(.footnote)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .id("kown.keyboard.result")
                    }
                    .onChange(of: model.result) { _, _ in
                        scheduleThrottledScrollToBottom(using: scroll)
                    }
                }
            } else {
                EditableResultTextView(
                    text: Binding(get: { model.result }, set: { model.result = $0 })
                )
                .padding(6)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    /// 错误与网络异常内联降级视图：支持一键重试、一键复制已生成/取材原文，以及忽略返回。
    private func errorFallbackView(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: model.lastErrorIsNetwork ? "wifi.exclamationmark" : "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .lineLimit(3)
            }
            HStack(spacing: 8) {
                if !model.lastSourceText.isEmpty {
                    Button {
                        model.retryLastRequest()
                    } label: {
                        Label("重试", systemImage: "arrow.clockwise")
                            .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.mini)

                    Button {
                        model.copyFallbackContent()
                    } label: {
                        Label(
                            model.fallbackCopied ? "已复制" : (model.result.isEmpty ? "复制原文" : "复制已生成"),
                            systemImage: model.fallbackCopied ? "checkmark" : "doc.on.clipboard"
                        )
                        .font(.caption2.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
                Button {
                    model.dismissError()
                } label: {
                    Text("关闭")
                        .font(.caption2.weight(.medium))
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func scheduleThrottledScrollToBottom(using scroll: ScrollViewProxy) {
        let now = Date()
        if now.timeIntervalSince(lastScrollAt) >= Self.scrollThrottleInterval {
            trailingScrollTask?.cancel()
            trailingScrollTask = nil
            lastScrollAt = now
            scroll.scrollTo("kown.keyboard.result", anchor: .bottom)
            return
        }
        guard trailingScrollTask == nil else { return }
        trailingScrollTask = Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            lastScrollAt = Date()
            trailingScrollTask = nil
            scroll.scrollTo("kown.keyboard.result", anchor: .bottom)
        }
    }

    // MARK: 底部栏

    @ViewBuilder
    private var resultActionButtons: some View {
        Button {
            model.insertResult()
        } label: {
            Label(model.inserted ? "已插入" : "插入",
                  systemImage: model.inserted ? "checkmark" : "text.insert")
                .font(.footnote.weight(.semibold))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .disabled(model.result.isEmpty || model.isStreaming)

        Button {
            model.copyResult()
        } label: {
            Label(model.copied ? "已替换" : "替换剪贴板",
                  systemImage: model.copied ? "checkmark" : "doc.on.clipboard")
                .font(.footnote.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .disabled(model.result.isEmpty || model.isStreaming)

        Button {
            model.sendResult()
        } label: {
            Label(model.returnKeyLabel,
                  systemImage: "paperplane.fill")
                .font(.footnote.weight(.semibold))
        }
        .buttonStyle(.borderedProminent)
        .controlSize(.small)
        .tint(.green)
        .disabled(model.result.isEmpty || model.isStreaming)
    }

    private func bottomBar(isWide: Bool) -> some View {
        HStack(spacing: isWide ? 10 : 8) {
            // 地球键:切换输入法 —— Apple 审核硬性要求(needsInputModeSwitchKey 时必须提供)。
            if model.needsGlobe {
                GlobeKey(controller: controller)
                    .frame(width: isWide ? 44 : 40, height: isWide ? 34 : 32)
                    .background(Color(uiColor: .secondarySystemBackground),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            // 删除键:这是 AI 操作面板没有普通打字键,提供一个退格删除宿主输入框文字的入口。
            if model.hasFullAccess && model.config != nil {
                Button {
                    model.deleteBackward()
                } label: {
                    Image(systemName: "delete.left")
                        .font(.body)
                        .foregroundStyle(.primary)
                        .frame(width: isWide ? 44 : 40, height: isWide ? 34 : 32)
                        .background(Color(uiColor: .secondarySystemBackground),
                                    in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }

            if !model.sourceNote.isEmpty {
                Text(model.sourceNote)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            if model.hasFullAccess && model.config != nil {
                resultActionButtons
            }
        }
    }
}

/// 键盘内可编辑文本区:inputView 设为空 View,防止焦点时弹出第二层键盘。
/// 用户可通过长按/双击使用系统原生选择/复制/粘贴/删除。
private struct EditableResultTextView: UIViewRepresentable {
    @Binding var text: String

    func makeCoordinator() -> Coordinator { Coordinator(text: $text) }

    func makeUIView(context: Context) -> UITextView {
        let tv = UITextView()
        tv.inputView = UIView()           // 空 inputView → 获得焦点不弹第二层键盘
        tv.font = .preferredFont(forTextStyle: .footnote)
        tv.backgroundColor = .clear
        tv.isEditable = true
        tv.isSelectable = true
        tv.isScrollEnabled = true
        tv.delegate = context.coordinator
        return tv
    }

    func updateUIView(_ uiView: UITextView, context: Context) {
        if uiView.text != text { uiView.text = text }
    }

    final class Coordinator: NSObject, UITextViewDelegate {
        var text: Binding<String>
        init(text: Binding<String>) { self.text = text }
        func textViewDidChange(_ textView: UITextView) {
            text.wrappedValue = textView.text
        }
    }
}

/// 系统地球键:必须是真 UIButton 并把触摸事件直接交给 handleInputModeList(长按弹输入法列表)。
private struct GlobeKey: UIViewRepresentable {
    weak var controller: UIInputViewController?

    func makeUIView(context: Context) -> UIButton {
        let button = UIButton(type: .system)
        button.setImage(UIImage(systemName: "globe"), for: .normal)
        button.tintColor = .label
        if let controller {
            button.addTarget(controller,
                             action: #selector(UIInputViewController.handleInputModeList(from:with:)),
                             for: .allTouchEvents)
        }
        return button
    }

    func updateUIView(_ uiView: UIButton, context: Context) {}
}
