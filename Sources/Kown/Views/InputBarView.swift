import SwiftUI
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#endif
#if os(iOS)
import PhotosUI
import UIKit
#endif

/// iPhone Duo 内外屏与桌面端的输入坞布局形态。只按 size class / 紧凑壳判断，不绑定具体机型名。
enum DuoDockSurfaceMode: Equatable, Sendable {
    /// Duo 5.4" 外屏竖屏 / 标准紧凑手机单手握持：紧凑外边距，最大化输入宽度。
    case outerCompact
    /// Duo 5.4" 外屏横屏等矮窗口：压缩垂直留白与输入高度，给上方内容与示例提问让路。
    case outerShortLandscape
    /// Duo 7.6" 内屏展开 / 分栏宽窗：舒适阅读最大宽度与圆润悬浮坞层次。
    case innerExpanded
    /// macOS 桌面端输入坞。
    case desktop
}

/// iPhone Duo 输入坞尺寸与边距策略（纯值计算，便于跨平台单元测试覆盖）。
enum DuoComposerDockMetrics {
    /// 内屏 / 宽屏下的舒适输入最大宽度（7.6" 内屏分栏列约 570–630pt 全宽贴合，超宽屏居中不拉伸过长）。
    static let innerExpandedMaxWidth: CGFloat = 760

    /// 7.6" 书本展开且工具行横跨物理折痕时，启用「折痕分翼双拇指工具栏」（左翼输入/上下文 + 24pt 折痕留白槽 + 右翼润色/语音/更多/发送）。
    static func usesSplitThumbToolBar(
        duoContext: iPhoneDuoLayoutContext,
        usesCompactToolRow: Bool,
        measuredShellWidth: CGFloat
    ) -> Bool {
        guard duoContext.hasVerticalHinge, !usesCompactToolRow else { return false }
        return measuredShellWidth <= 0 || measuredShellWidth >= 600
    }

    /// 5.4" 外屏竖屏软键盘紧凑态：将听写键迁入键盘工具栏，释放 ~51pt 给主输入区并消除与发送键贴身误触。
    static func movesMicToKeyboardToolbar(
        isKeyboardCompact: Bool,
        mode: DuoDockSurfaceMode
    ) -> Bool {
        isKeyboardCompact && mode == .outerCompact
    }

    /// 几何宽度更新容差（默认 ≥ 0.5pt），防止折展动画期间亚像素抖动触发无效重排。
    static func shouldUpdateMeasuredWidth(
        previous: CGFloat,
        next: CGFloat,
        tolerance: CGFloat = 0.5
    ) -> Bool {
        next.isFinite && next > 0 && abs(previous - next) >= tolerance
    }

    /// 按平台、紧凑手机壳和矮横屏标志确定当前输入坞形态。
    static func surfaceMode(
        isIOS: Bool,
        usesCompactPhoneChrome: Bool,
        compactChrome: Bool
    ) -> DuoDockSurfaceMode {
        guard isIOS else { return .desktop }
        if usesCompactPhoneChrome {
            return compactChrome ? .outerShortLandscape : .outerCompact
        }
        return .innerExpanded
    }

    /// 输入坞外层左右边距，保证与模式栏、示例提问及上方模型快捷条严格同线。
    static func outerHorizontalInset(for mode: DuoDockSurfaceMode) -> CGFloat {
        switch mode {
        case .outerCompact, .outerShortLandscape:
            return AdaptiveLayoutPolicy.phoneContentHorizontalInset(compactChrome: true)
        case .innerExpanded:
            return AdaptiveLayoutPolicy.phoneContentHorizontalInset(compactChrome: false)
        case .desktop:
            return 16
        }
    }

    /// 悬浮输入坞内容区最大宽度；外屏与桌面不限宽以最大化输入空间，内屏宽窗给舒适阅读上限。
    static func contentMaxWidth(for mode: DuoDockSurfaceMode) -> CGFloat? {
        switch mode {
        case .innerExpanded:
            return innerExpandedMaxWidth
        case .outerCompact, .outerShortLandscape, .desktop:
            return nil
        }
    }

    /// 悬浮输入坞外卡圆角半径。
    static func dockCornerRadius(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? 16 : 18
        case .outerCompact:
            return isKeyboardCompact ? 18 : 20
        case .innerExpanded:
            return isKeyboardCompact ? 20 : 22
        case .desktop:
            return 18
        }
    }

    /// 悬浮输入坞外卡内边距（水平 / 垂直）。
    static func dockInnerPadding(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> (horizontal: CGFloat, vertical: CGFloat) {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? (7, 5) : (8, 5)
        case .outerCompact:
            return isKeyboardCompact ? (8, 6) : (9, 7)
        case .innerExpanded:
            return isKeyboardCompact ? (10, 7) : (12, 9)
        case .desktop:
            return (12, 10)
        }
    }

    /// 整个输入栏外层垂直留白。
    static func shellVerticalPadding(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? 3 : 4
        case .outerCompact:
            return isKeyboardCompact ? 4 : 6
        case .innerExpanded:
            return isKeyboardCompact ? 5 : 8
        case .desktop:
            return 10
        }
    }

    /// 输入坞内部各元素（附件条、提示条、编辑区）的竖直间距。
    static func shellSpacing(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return 4
        case .outerCompact:
            return isKeyboardCompact ? 4 : 6
        case .innerExpanded:
            return isKeyboardCompact ? 5 : 8
        case .desktop:
            return 10
        }
    }

    /// 常规 TextField 的输入区内边距。
    static func promptPadding(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> (horizontal: CGFloat, vertical: CGFloat) {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? (10, 6) : (11, 7)
        case .outerCompact:
            return isKeyboardCompact ? (11, 7) : (13, 9)
        case .innerExpanded:
            return isKeyboardCompact ? (13, 8) : (15, 10)
        case .desktop:
            return (15, 11)
        }
    }

    /// 大文本 TextEditor 自带底层容器内缩（UITextView / NSTextView），补偿内边距使切换时文字首行位置保持一致。
    static func editorContentPadding(
        for mode: DuoDockSurfaceMode,
        isKeyboardCompact: Bool,
        isLargeEditor: Bool
    ) -> (horizontal: CGFloat, vertical: CGFloat) {
        let base = promptPadding(for: mode, isKeyboardCompact: isKeyboardCompact)
        guard isLargeEditor else { return base }
        let horizontalCompensation: CGFloat = mode == .desktop ? 3 : 4
        let verticalCompensation: CGFloat = mode == .desktop ? 4 : 6
        return (
            horizontal: max(5, base.horizontal - horizontalCompensation),
            vertical: max(3, base.vertical - verticalCompensation)
        )
    }

    /// 输入框最小高度。
    static func promptMinHeight(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? 36 : 38
        case .outerCompact:
            return isKeyboardCompact ? 40 : 44
        case .innerExpanded:
            return isKeyboardCompact ? 42 : 46
        case .desktop:
            return 46
        }
    }

    /// 常规多行 TextField 的最大行数。
    static func promptMaxLines(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> Int {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? 2 : 3
        case .outerCompact:
            return isKeyboardCompact ? 3 : 5
        case .innerExpanded:
            return isKeyboardCompact ? 4 : 6
        case .desktop:
            return 5
        }
    }

    /// 大文本 TextEditor 的内部滚动最大高度。
    static func largePromptMaxHeight(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? 82 : 104
        case .outerCompact:
            return isKeyboardCompact ? 110 : 176
        case .innerExpanded:
            return isKeyboardCompact ? 132 : 208
        case .desktop:
            return 220
        }
    }

    /// 根据隐藏镜像文本实测高度，将大文本 `TextEditor` 高度限制在 `[promptMinHeight, largePromptMaxHeight]` 区间内平滑增长。
    /// 测量值无效（<= 0 或非有限数）时回退至 `promptMinHeight`，避免首次进入大文本分支直接撑爆 Duo 外屏可视区。
    static func resolvedLargeEditorHeight(
        measuredTextHeight: CGFloat,
        mode: DuoDockSurfaceMode,
        isKeyboardCompact: Bool,
        verticalPaddingAllowance: CGFloat = 16
    ) -> CGFloat {
        let minH = promptMinHeight(for: mode, isKeyboardCompact: isKeyboardCompact)
        let maxH = largePromptMaxHeight(for: mode, isKeyboardCompact: isKeyboardCompact)
        guard measuredTextHeight.isFinite, measuredTextHeight > 0 else {
            return minH
        }
        let allowance = verticalPaddingAllowance.isFinite ? max(0, verticalPaddingAllowance) : 0
        return min(max(measuredTextHeight + allowance, minH), maxH)
    }

    /// 构造 `ZStack` 高度镜像测量文本：超长粘贴文本按字符/行数上限截断（足够撑满最大高度），避免主线程排版卡顿；
    /// 末尾为换行时补空格以准确计入空行高度。
    static func mirrorMeasurementText(
        for prompt: String,
        maxCharacters: Int = 1200,
        maxLines: Int = 16
    ) -> String {
        guard !prompt.isEmpty else { return " " }
        let charLimit = max(1, maxCharacters)
        let lineLimit = max(1, maxLines)
        var result = String(prompt.prefix(charLimit))
        let lines = result.components(separatedBy: "\n")
        if lines.count > lineLimit {
            result = lines.prefix(lineLimit).joined(separator: "\n")
        }
        if result.hasSuffix("\n") {
            result.append(" ")
        }
        return result
    }

    /// 输入框内层圆角半径（与外层悬浮坞同心协调）。
    static func promptCornerRadius(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return 14
        case .outerCompact:
            return isKeyboardCompact ? 16 : 15
        case .innerExpanded:
            return 16
        case .desktop:
            return 14
        }
    }

    /// 根据外框实测宽度计算工具行可用宽度；未测到(<= 0)时返回 0。
    static func toolRowAvailableWidth(
        shellWidth: CGFloat,
        mode: DuoDockSurfaceMode,
        isKeyboardCompact: Bool
    ) -> CGFloat {
        guard shellWidth.isFinite, shellWidth > 0 else { return 0 }
        let afterOuter = max(0, shellWidth - outerHorizontalInset(for: mode) * 2)
        let clamped = contentMaxWidth(for: mode).map { min(afterOuter, $0) } ?? afterOuter
        let dockInset = dockInnerPadding(for: mode, isKeyboardCompact: isKeyboardCompact).horizontal
        return max(0, clamped - dockInset * 2)
    }

    /// iOS 拇指热区最低点击尺寸（Apple HIG 44pt）。
    static let minimumIOSTapTarget: CGFloat = 44

    /// 工具按钮视觉直径：在紧凑屏保持轻盈不拥挤，热区由 `toolButtonHitTarget` 保证 ≥44pt。
    static func toolButtonVisualSize(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? 34 : 36
        case .outerCompact:
            return isKeyboardCompact ? 36 : 38
        case .innerExpanded:
            return isKeyboardCompact ? 38 : 40
        case .desktop:
            return 30
        }
    }

    /// 工具按钮等效点击热区：iOS 任意形态均 ≥44pt，macOS 保持 30pt。
    static func toolButtonHitTarget(for mode: DuoDockSurfaceMode) -> CGFloat {
        mode == .desktop ? 30 : minimumIOSTapTarget
    }

    /// 发送 / 停止按钮视觉直径：iOS 拇指热区明显加大（42–46pt），兼顾视觉份量与按压手感。
    static func sendButtonVisualSize(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? 40 : 42
        case .outerCompact:
            return isKeyboardCompact ? 42 : 44
        case .innerExpanded:
            return isKeyboardCompact ? 42 : 46
        case .desktop:
            return 38
        }
    }

    /// 发送 / 停止按钮等效点击热区：iOS 始终 ≥44pt（内屏 46pt）。
    static func sendButtonHitTarget(for mode: DuoDockSurfaceMode) -> CGFloat {
        switch mode {
        case .outerShortLandscape, .outerCompact:
            return minimumIOSTapTarget
        case .innerExpanded:
            return 46
        case .desktop:
            return 38
        }
    }

    /// 工具行是否足够宽以展开次级直达快捷项（如知识库 / 润色按钮），避免 Duo 外屏窄栏拥挤。
    static func showsExpandedSecondaryTools(rowWidth: CGFloat, mode: DuoDockSurfaceMode) -> Bool {
        switch mode {
        case .desktop:
            return true
        case .innerExpanded:
            return rowWidth <= 0 || rowWidth >= 460
        case .outerCompact, .outerShortLandscape:
            return rowWidth >= 490
        }
    }

    /// 计算收折在「更多 / 加号」菜单内的已激活上下文/工具数量，用于统一高光角标提示。
    static func activeOverflowCount(
        deviceTools: Bool,
        mcp: Bool,
        deepAgent: Bool,
        deepResearch: Bool,
        hasSkill: Bool,
        hasPersona: Bool,
        hasGitHubRepo: Bool,
        hasKnowledgeInOverflow: Bool
    ) -> Int {
        [
            deviceTools,
            mcp,
            deepAgent,
            deepResearch,
            hasSkill,
            hasPersona,
            hasGitHubRepo,
            hasKnowledgeInOverflow
        ].filter { $0 }.count
    }

    /// 附件芯片文件名最大展示宽度：紧凑外屏防撑宽，内屏与桌面展示更完整文件名。
    static func attachmentTitleMaxWidth(for mode: DuoDockSurfaceMode) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return 104
        case .outerCompact:
            return 124
        case .innerExpanded:
            return 164
        case .desktop:
            return 172
        }
    }

    /// 附件缩略图 / 类型图标边长。
    static func attachmentThumbSide(for mode: DuoDockSurfaceMode) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return 30
        case .outerCompact:
            return 34
        case .innerExpanded:
            return 36
        case .desktop:
            return 32
        }
    }

    /// 窄屏下发送受阻提示条是否纵向堆叠（文字在上、按钮在下），避免窄栏按钮挤压提示语成多行。
    static func stacksSendBlockedBanner(rowWidth: CGFloat, mode: DuoDockSurfaceMode) -> Bool {
        guard mode != .desktop else { return false }
        if rowWidth > 0 {
            return rowWidth < 380
        }
        return mode == .outerCompact || mode == .outerShortLandscape
    }

    /// 润色建议内联卡片滚动区最大高度：按外屏矮横屏 / 外屏竖屏 / 内屏展开分级。
    static func improvePreviewMaxHeight(for mode: DuoDockSurfaceMode, isKeyboardCompact: Bool) -> CGFloat {
        switch mode {
        case .outerShortLandscape:
            return isKeyboardCompact ? 76 : 98
        case .outerCompact:
            return isKeyboardCompact ? 104 : 138
        case .innerExpanded:
            return isKeyboardCompact ? 132 : 176
        case .desktop:
            return 168
        }
    }

    /// Prompt Enhancer 对比弹窗是否改用上下堆叠（Duo 外屏及窄分栏上下对比，宽屏左右对照）。
    static func stacksPromptEnhancerColumns(isCompactHorizontal: Bool, availableWidth: CGFloat) -> Bool {
        if isCompactHorizontal { return true }
        guard availableWidth.isFinite, availableWidth > 0 else { return false }
        return availableWidth < 560
    }
}

/// 输入栏纯辅助:附件类型、发送禁用原因、workspace 展示名。不碰 UI,方便单测。
enum ComposerSupport {
    /// Mac / iOS 文件选择器共用的可附加类型,与原先 Mac `fileImporter` 列表一致。
    static let attachFileContentTypes: [UTType] = [
        .plainText, .utf8PlainText, .text, .json, .yaml, .sourceCode,
        .swiftSource, .pythonScript, .shellScript, .xml, .html, .pdf
    ]

    /// iOS 文件选择器在文本/PDF 之外再允许图片,相册入口继续保留。
    static var attachFileAndImageContentTypes: [UTType] {
        attachFileContentTypes + [.image]
    }

    /// 输入非空且本轮发送面板没有模型时给出中文原因;空白输入保持静默。
    static func sendBlockedReason(promptIsBlank: Bool, sendPanelEmpty: Bool) -> String? {
        guard !promptIsBlank, sendPanelEmpty else { return nil }
        return "还没有启用模型，发送前先去设置里打开一个。"
    }

    /// workspace chip 只显示文件夹名,与 Mac 路径 chip 一致。
    static func workspaceChipTitle(displayPath: String) -> String {
        let name = (displayPath as NSString).lastPathComponent
        return name.isEmpty ? displayPath : name
    }

    /// 文件选择器里点到的图片按图片附件处理,其它走文本/PDF。
    static func isImageAttachment(url: URL) -> Bool {
        if let type = UTType(filenameExtension: url.pathExtension), type.conforms(to: .image) {
            return true // pragma: allowlist secret
        }
        // 与输入栏拖拽识别用同一组后缀,避免依赖 View 上的 MainActor 静态属性。
        let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif"]
        return imageExtensions.contains(url.pathExtension.lowercased())
    }

    /// 附件字节数的紧凑可读格式化（小于 1KB 显示精确 B，避免原先 `byteCount / 1024` 出现 `0KB`）。
    static func formattedByteCount(_ byteCount: Int) -> String {
        guard byteCount > 0 else { return "0 B" }
        if byteCount < 1024 {
            return "\(byteCount) B"
        }
        let kb = Double(byteCount) / 1024.0
        if kb < 10 {
            return String(format: "%.1f KB", kb)
        }
        if byteCount < 1024 * 1024 {
            return "\(Int(kb.rounded())) KB"
        }
        let mb = Double(byteCount) / (1024.0 * 1024.0)
        return String(format: "%.1f MB", mb)
    }

    /// 按文件后缀选择语义化图标（代码 / 结构化数据 / Markdown / 普通文本）。
    static func attachmentFileSymbol(fileName: String) -> String {
        let ext = (fileName as NSString).pathExtension.lowercased()
        let codeExtensions: Set<String> = [
            "swift", "py", "js", "ts", "tsx", "jsx", "go", "rs", "c", "cpp", "cc",
            "h", "hpp", "m", "mm", "java", "kt", "rb", "sh", "zsh", "bash", "sql", "html", "css"
        ]
        if codeExtensions.contains(ext) {
            return "chevron.left.forwardslash.chevron.right"
        }
        let dataExtensions: Set<String> = ["json", "yaml", "yml", "toml", "xml", "plist", "csv"]
        if dataExtensions.contains(ext) {
            return "curlybraces"
        }
        if ext == "md" || ext == "markdown" {
            return "doc.richtext"
        }
        return "doc.text"
    }

    /// PDF 页数标签文案。
    static func attachmentPDFBadgeText(pageCount: Int) -> String {
        pageCount > 0 ? "\(pageCount) 页" : "PDF"
    }

    /// 图片分辨率标签文案。
    static func attachmentImageBadgeText(pixelWidth: Int, pixelHeight: Int) -> String {
        (pixelWidth > 0 && pixelHeight > 0) ? "\(pixelWidth)×\(pixelHeight)" : "图片"
    }

    /// 提示词润色前后的字数变化摘要；未生成有效润色文本时返回 nil。
    static func promptComparisonSummary(original: String, improved: String?) -> String? {
        guard let improved else { return nil }
        let cleanImproved = improved.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanImproved.isEmpty else { return nil }
        let origCount = original.trimmingCharacters(in: .whitespacesAndNewlines).count
        let impCount = cleanImproved.count
        let delta = impCount - origCount
        let deltaText = delta > 0 ? "+\(delta)" : "\(delta)"
        return "\(origCount) → \(impCount) 字 (\(deltaText))"
    }

    /// iOS 软键盘顶部快捷栏左侧的紧凑状态文案（当前模式 + 可选已挂载附件数）。
    static func keyboardToolbarStatusText(mode: ConversationMode, attachmentCount: Int) -> String {
        let modeName = mode.localizedDisplayName
        guard attachmentCount > 0 else { return modeName }
        return "\(modeName) · \(attachmentCount) 附件"
    }

    /// 估算全部已挂载附件的总字节数（文件与 PDF 取精确 `byteCount`，图片按 Base64 长度换算约 3/4）。
    nonisolated static func totalAttachmentBytes(_ attachments: [Attachment]) -> Int {
        attachments.reduce(0) { acc, att in
            switch att {
            case .file(let f): return acc + max(0, f.byteCount)
            case .pdf(let p):  return acc + max(0, p.byteCount)
            case .image(let i): return acc + max(0, (i.base64.utf8.count * 3) / 4)
            }
        }
    }

    /// 多附件汇总胶囊文案（如 `"3 附件 · 1.4 MB"`）。
    nonisolated static func attachmentBatchSummary(_ attachments: [Attachment]) -> String {
        guard !attachments.isEmpty else { return "" }
        let bytes = totalAttachmentBytes(attachments)
        if bytes > 0 {
            return "\(attachments.count) 附件 · \(formattedByteCount(bytes))"
        }
        return "\(attachments.count) 附件"
    }
}

/// 软键盘 / 外接硬键盘与输入坞、模型条的协同策略（纯函数，便于单测）。
/// 只有「真实软键盘贴底且遮挡 > 100pt」才进入键盘紧凑态；外接蓝牙键盘（仅快捷栏 ~55pt）、
/// iPad 浮动键盘（不贴底）打字时保留完整工具栏与已开启的深度研究 / 联网等 Context Chips。
enum DuoKeyboardDockPolicy {
    /// 视为软键盘遮挡的最小高度。
    static let softKeyboardMinimumOverlap: CGFloat = 100
    /// 软键盘弹起后视口剩余可视高度低于该值时，模型条收敛为单行紧凑胶囊条。
    static let providerBarCollapseVisibleHeight: CGFloat = 420
    /// 判定键盘贴底的容差。
    static let dockedTolerance: CGFloat = 2

    /// 软键盘在完整视口坐标系下的底部遮挡高度；不贴底（浮动 / 已收起 / 尺寸未知）返回 0。
    static func softKeyboardOverlap(
        keyboardMinY: CGFloat,
        keyboardHeight: CGFloat,
        viewportHeight: CGFloat
    ) -> CGFloat {
        guard keyboardMinY.isFinite, keyboardHeight.isFinite, viewportHeight.isFinite,
              keyboardHeight > 0, viewportHeight > 0 else { return 0 }
        let isDocked = keyboardMinY + keyboardHeight >= viewportHeight - dockedTolerance
        guard isDocked else { return 0 }
        return max(0, min(viewportHeight, viewportHeight - keyboardMinY))
    }

    /// 是否真实软键盘贴底且遮挡 > 100pt。
    static func isSoftKeyboardDockOverlapping(
        keyboardMinY: CGFloat,
        keyboardHeight: CGFloat,
        viewportHeight: CGFloat
    ) -> Bool {
        softKeyboardOverlap(
            keyboardMinY: keyboardMinY,
            keyboardHeight: keyboardHeight,
            viewportHeight: viewportHeight
        ) > softKeyboardMinimumOverlap
    }

    /// 输入坞是否进入键盘紧凑态：必须聚焦且软键盘确实遮挡底部。
    static func usesKeyboardCompactDock(inputFocused: Bool, softKeyboardOverlap: CGFloat) -> Bool {
        inputFocused && softKeyboardOverlap > softKeyboardMinimumOverlap
    }

    /// 模型条是否收敛为单行紧凑胶囊条：软键盘弹起且剩余可视高度紧张（如 Duo 内屏横屏 669pt 高）。
    static func collapsesProviderBar(softKeyboardOverlap: CGFloat, viewportHeight: CGFloat) -> Bool {
        guard softKeyboardOverlap > softKeyboardMinimumOverlap, viewportHeight > 0 else { return false }
        return viewportHeight - softKeyboardOverlap < providerBarCollapseVisibleHeight
    }

    /// 语音输入（听写）与实时语音对话按钮之间的防误触间距。
    static let voiceButtonSeparation: CGFloat = 12
}

/// 监听软键盘帧变化，按 `kown.duoViewport` 完整视口坐标换算底部遮挡高度并写回绑定（macOS 为空操作）。
struct SoftKeyboardOverlapReader: ViewModifier {
    @Binding var overlap: CGFloat
    @Environment(\.duoViewportMetrics) private var viewportMetrics

    init(overlap: Binding<CGFloat>) {
        self._overlap = overlap
    }

    func body(content: Content) -> some View {
        #if os(iOS)
        content
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillChangeFrameNotification)) { note in
                update(DuoKeyboardDockPolicy.softKeyboardOverlap(
                    keyboardMinY: keyboardFrameInViewport(note).minY,
                    keyboardHeight: keyboardFrameInViewport(note).height,
                    viewportHeight: viewportMetrics.size.height
                ))
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                update(0)
            }
        #else
        content
        #endif
    }

    private func update(_ next: CGFloat) {
        if abs(next - overlap) >= 0.5 { overlap = next }
    }

    #if os(iOS)
    private func keyboardFrameInViewport(_ notification: Notification) -> CGRect {
        guard let screenFrame = notification.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else {
            return .zero
        }
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        let windowFrame: CGRect
        if let window = windows.first(where: \.isKeyWindow) ?? windows.first {
            windowFrame = window.convert(screenFrame, from: window.screen.coordinateSpace)
        } else {
            windowFrame = screenFrame
        }
        let minY = viewportMetrics.keyboardMinYInFullViewport(windowKeyboardMinY: windowFrame.minY)
        return CGRect(x: windowFrame.minX, y: minY, width: windowFrame.width, height: windowFrame.height)
    }
    #endif
}

extension View {
    /// 读取软键盘在 Duo 视口底部的真实遮挡高度。
    func readsSoftKeyboardOverlap(_ overlap: Binding<CGFloat>) -> some View {
        modifier(SoftKeyboardOverlapReader(overlap: overlap))
    }
}

struct InputBarView: View {
    @Bindable var viewModel: AppViewModel
    @Binding var showSystemPromptDrawer: Bool
    @FocusState.Binding var inputFocused: Bool
    /// 打开设置。Council / Debate 会藏起 ActiveProviderBar,无模型时从输入栏跳转设置。
    var onOpenSettings: (() -> Void)? = nil
    /// 矮窗口收紧翻译选项和输入栏边距，示例提问才能整颗留在输入坞上方。
    var compactChrome: Bool = false
    #if os(iOS)
    /// 左右边距跟模式栏、示例提问走同一套，旋转后输入框也不会比上面的卡片更宽或更窄。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.verticalSizeClass) private var verticalSizeClass
    @Environment(\.duoLayoutContext) private var duoContext
    #endif

    /// 发送历史回溯(↑/↓ 调取最近输入)。视图本地持有即可,跨会话靠自身持久化。
    @State private var history = PromptHistoryStore()

    @State private var pickerError: String?
    @State private var showEnhancer = false
    @State private var showPromptLibrary = false
    @State private var showKnowledge = false
    @State private var showURLScrape = false
    @State private var urlDraft = ""
    @State private var scraping = false
    @State private var showVoice = false
    /// 文件选择器开关。Mac / iOS 共用同一套 security-scoped 读取路径。
    @State private var showFileImporter = false
    #if os(macOS)
    @State private var showImageImporter = false
    /// ⌘V 本地事件监听:抢在字段编辑器前拦截图片/文件粘贴(否则 file-url 会被当文本贴成路径)。
    @State private var pasteMonitor: Any?
    /// 截图提问:框选 → OCR 进行中。
    @State private var ocrRunning = false
    #endif
    #if os(iOS)
    @State private var showPhotoPicker = false
    @State private var photoItem: PhotosPickerItem?
    /// OCR 扫描:从相册选图后跑 Vision 文字识别,把抽取的文字追加进输入框。
    @State private var showOCRPicker = false
    @State private var ocrItem: PhotosPickerItem?
    @State private var ocrRunning = false
    /// iOS 文件夹选择器:选定本会话 workspace。
    @State private var showWorkspaceImporter = false
    /// 输入栏外框实测宽度。旋转或展开时实时更新，驱动工具行自适应收折。
    @State private var measuredShellWidth: CGFloat = 0
    /// 软键盘在视口底部的真实遮挡高度（外接键盘 / 浮动键盘为 0）。
    @State private var softKeyboardOverlap: CGFloat = 0
    /// 提升自 `PersonaMenuSection` 的小程序表单目标，避免挂在 `Menu` 内部随菜单关闭闪失。
    @State private var personaFormLaunchTarget: Persona? = nil
    #endif

    /// 语音听写(STT)。录音中把识别文本接在 dictationBase 后面写入 prompt。
    @ObservedObject private var dictation = SpeechRecognizer.shared
    @State private var dictationBase = ""
    /// 流式生成中停止按钮呼吸环动效状态。
    @State private var stopRingPulsing = false
    /// 大文本 TextEditor 隐藏镜像文本的实测高度，用于按实际行数平滑撑开至 `largePromptMaxHeight`。
    @State private var measuredLargeEditorTextHeight: CGFloat = 0

    var body: some View {
        let dockMode = currentDockMode
        let dockRadius = DuoComposerDockMetrics.dockCornerRadius(
            for: dockMode,
            isKeyboardCompact: isKeyboardCompactLayout
        )
        let dockInset = DuoComposerDockMetrics.dockInnerPadding(
            for: dockMode,
            isKeyboardCompact: isKeyboardCompactLayout
        )
        let modeTint = viewModel.currentMode.kownTint
        let modeSecondaryTint = viewModel.currentMode.kownSecondaryTint

        VStack(spacing: shellSpacing) {
            if showSystemPromptDrawer {
                systemPromptEditor
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                    .kownEraseToAnyView()
            }
            if !viewModel.attachments.isEmpty {
                attachmentsRow.kownEraseToAnyView()
            }
            if let err = pickerError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.red)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.red.opacity(0.18), lineWidth: 1)
                    }
                    .kownEraseToAnyView()
            }
            // 输入已有内容但本轮没有模型:所有模式(含 Council / Debate)都给出可见原因。
            if let reason = sendBlockedReason {
                sendBlockedBanner(reason).kownEraseToAnyView()
            }
            if scraping {
                HStack(spacing: 8) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在抓取网页正文…")
                        .font(.caption.weight(.semibold))
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.secondary)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
                .kownEraseToAnyView()
            }
            #if os(iOS)
            if hasIOSContextChips && !iOSKeyboardCompact {
                iOSContextChips.kownEraseToAnyView()
            }
            #endif
            if viewModel.currentMode == .translate {
                translateOptionsBar.kownEraseToAnyView()
            }
            promptImprovePreview.kownEraseToAnyView()
            barRow.kownEraseToAnyView()
        }
        .padding(.horizontal, dockInset.horizontal)
        .padding(.vertical, dockInset.vertical)
        .background {
            // 悬浮输入坞卡片：外屏紧凑轻盈，内屏圆润更有层次；聚焦时透出轻柔主题色氛围光。
            ZStack {
                RoundedRectangle(cornerRadius: dockRadius, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: dockRadius, style: .continuous)
                    .fill(Color.platformTextBackground.opacity(dockMode == .innerExpanded ? 0.42 : 0.34))
                RoundedRectangle(cornerRadius: dockRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                modeTint.opacity(inputFocused ? 0.11 : 0.06),
                                modeSecondaryTint.opacity(inputFocused ? 0.05 : 0.025),
                                Color.clear
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: dockRadius, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            inputFocused ? modeTint.opacity(0.36) : Color.white.opacity(0.24),
                            inputFocused ? modeSecondaryTint.opacity(0.22) : Color.primary.opacity(0.09)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1
                )
        }
        .shadow(
            color: inputFocused
                ? modeTint.opacity(dockMode == .innerExpanded ? 0.16 : 0.12)
                : Color.black.opacity(dockMode == .innerExpanded ? 0.08 : 0.05),
            radius: dockMode == .innerExpanded ? (inputFocused ? 16 : 10) : (inputFocused ? 11 : 7),
            x: 0,
            y: dockMode == .innerExpanded ? 5 : 3
        )
        .kownEraseToAnyView()
        .animation(.easeOut(duration: 0.2), value: inputFocused)
        .frame(maxWidth: DuoComposerDockMetrics.contentMaxWidth(for: dockMode) ?? .infinity)
        .frame(maxWidth: .infinity)
        .padding(.horizontal, shellHorizontalPadding)
        .padding(.vertical, shellVerticalPadding)
        #if os(iOS)
        // 外框接受窗口给的宽度，实时记录外框宽度，增加 ≥ 0.5pt 容差避免折展动画亚像素抖动重排。
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if DuoComposerDockMetrics.shouldUpdateMeasuredWidth(previous: measuredShellWidth, next: width) {
                measuredShellWidth = width
            }
        }
        .readsSoftKeyboardOverlap($softKeyboardOverlap)
        #endif
        .kownEraseToAnyView()
        .onChange(of: viewModel.focusInputRequest) { _, _ in
            inputFocused = true // pragma: allowlist secret
            #if os(iOS)
            // 示例按钮点完后，SwiftUI 焦点有时只亮光标、不弹键盘。再让底层输入框成为第一响应者。
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                presentPromptKeyboard()
            }
            #endif
        }
        // 语音对话直达(深链 kown://voice / App Intent / 控制中心控件):
        // 监听计数变化打开语音界面;冷启动时深链先于本视图挂载 → onAppear 消费 pending 兜底。
        .onChange(of: viewModel.voiceConversationRequest) { _, _ in
            viewModel.pendingVoiceConversation = false
            showVoice = true // pragma: allowlist secret
        }
        .onAppear {
            if viewModel.pendingVoiceConversation {
                viewModel.pendingVoiceConversation = false
                showVoice = true // pragma: allowlist secret
            }
        }
        // 划词引用追问:答卡的「引用」动作把格式化好的引用块发到 QuoteReplyCenter,
        // 这里写入输入框(已有草稿则接在其后)并聚焦,等用户补完问题手动发送。
        .onReceive(QuoteReplyCenter.shared.$pendingPrompt) { pending in
            guard let pending, !pending.isEmpty else { return }
            if viewModel.promptIsBlank {
                viewModel.prompt = pending
            } else {
                let existing = viewModel.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
                viewModel.prompt = existing + "\n\n" + pending
            }
            inputFocused = true // pragma: allowlist secret
            QuoteReplyCenter.shared.pendingPrompt = nil
        }
        .kownEraseToAnyView()
        .alert("抓取网页", isPresented: $showURLScrape) {
            TextField("https://…", text: $urlDraft)
                #if os(iOS)
                .textInputAutocapitalization(.never)
                .keyboardType(.URL)
                #endif
            Button("抓取并总结") { startURLScrape(summarize: true) } // pragma: allowlist secret
            Button("仅抓取入上下文") { startURLScrape(summarize: false) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("用 Firecrawl 抓取该网页正文。「抓取并总结」会直接发问并生成总结;「仅抓取」只作为附件并入上下文。")
        }
        .sheet(isPresented: $showPromptLibrary) {
            PromptInsertSheet { rendered in
                if viewModel.promptIsBlank {
                    viewModel.prompt = rendered
                } else {
                    viewModel.prompt += "\n\n" + rendered
                }
                inputFocused = true // pragma: allowlist secret
            }
        }
        .kownEraseToAnyView()
        .sheet(isPresented: $showEnhancer, onDismiss: { viewModel.dismissEnhancer() }) {
            PromptEnhancerSheet(viewModel: viewModel, isPresented: $showEnhancer)
                #if os(macOS)
                // 桌面保留 Prompt Enhancer 的最小窗口尺寸,左右对照改写结果。
                .frame(minWidth: 640, minHeight: 420)
                #else
                // iOS 尤其是 iPhone Duo 外屏窄于 640pt,去掉桌面最小宽度。
                // 只保留可用的最小高度,sheet 跟随当前窗口宽度铺开。
                .frame(maxWidth: .infinity, minHeight: 360)
                #endif
        }
        .sheet(isPresented: $showKnowledge) {
            KnowledgeView(viewModel: viewModel)
        }
        .kownEraseToAnyView()
        #if os(iOS)
        .fullScreenCover(isPresented: $showVoice) {
            VoiceConversationView(viewModel: viewModel)
        }
        #else
        .sheet(isPresented: $showVoice) {
            VoiceConversationView(viewModel: viewModel)
        }
        #endif
        .kownEraseToAnyView()
        .fileImporter(
            isPresented: $showFileImporter,
            allowedContentTypes: {
                #if os(iOS)
                // iOS 文本/PDF 之外顺便收图片;相册按钮继续单独存在。
                ComposerSupport.attachFileAndImageContentTypes
                #else
                ComposerSupport.attachFileContentTypes
                #endif
            }()
        ) { result in
            handlePicked(result, isImage: false)
        }
        #if os(macOS)
        .kownEraseToAnyView()
        .fileImporter(
            isPresented: $showImageImporter,
            allowedContentTypes: [.image]
        ) { result in
            handlePicked(result, isImage: true) // pragma: allowlist secret
        }
        #endif
        #if os(iOS)
        .background {
            // 第二个 fileImporter 不能挂在同一节点上,挂到 background 空视图。
            Color.clear
                .fileImporter(
                    isPresented: $showWorkspaceImporter,
                    allowedContentTypes: [.folder]
                ) { result in
                    handlePickedWorkspace(result)
                }
        }
        #endif
        .kownEraseToAnyView()
        #if os(iOS)
        .sheet(item: $personaFormLaunchTarget) { bot in
            MiniAppFormLauncherView(
                persona: bot,
                onLaunchPrompt: { assembled in
                    viewModel.setSelectedPersona(bot.id)
                    viewModel.prompt = assembled
                },
                onSendDirectly: { assembled in
                    viewModel.setSelectedPersona(bot.id)
                    viewModel.prompt = assembled
                    viewModel.send()
                }
            )
        }
        .photosPicker(isPresented: $showPhotoPicker, selection: $photoItem, matching: .images)
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                defer { photoItem = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self) else {
                        pickerError = "读取图片失败"
                        return
                    }
                    try viewModel.attachImageNormalized(data, name: "photo")
                    pickerError = nil
                } catch {
                    pickerError = error.localizedDescription
                }
            }
        }
        // OCR 扫描:选图 → Vision 识别 → 抽取文字追加到输入框(不入附件)。
        .photosPicker(isPresented: $showOCRPicker, selection: $ocrItem, matching: .images)
        .onChange(of: ocrItem) { _, item in
            guard let item else { return }
            ocrRunning = true // pragma: allowlist secret
            Task {
                defer { ocrItem = nil }
                do {
                    guard let data = try await item.loadTransferable(type: Data.self),
                          let image = UIImage(data: data) else {
                        await MainActor.run {
                            ocrRunning = false
                            pickerError = "读取图片失败"
                        }
                        return
                    }
                    let text = try await OCRService.recognizeText(in: image)
                    await MainActor.run {
                        appendOCRText(text)
                        ocrRunning = false
                        pickerError = nil
                        inputFocused = true // pragma: allowlist secret
                    }
                } catch {
                    await MainActor.run {
                        ocrRunning = false
                        pickerError = error.localizedDescription
                    }
                }
            }
        }
        .kownEraseToAnyView()
        #endif
    }

    #if os(iOS)
    /// 把 OCR 抽取的文字追加进 prompt:空则直接填,非空则换行接在后面。
    private func appendOCRText(_ text: String) {
        if viewModel.promptIsBlank {
            viewModel.prompt = text
        } else {
            viewModel.prompt += "\n\n" + text
        }
    }
    #endif

    #if os(macOS)
    /// 截图提问:系统框选 → OCR → 文字填入输入框。取消框选静默忽略。
    private func captureScreenOCR() {
        ocrRunning = true // pragma: allowlist secret
        Task {
            defer { Task { @MainActor in ocrRunning = false } }
            do {
                let text = try await ScreenCaptureService.captureRegionAndRecognize()
                await MainActor.run {
                    appendOCRText(text)
                    pickerError = nil
                    inputFocused = true // pragma: allowlist secret
                }
            } catch ScreenCaptureService.CaptureError.cancelled {
                // 用户取消框选,不报错。
            } catch {
                await MainActor.run { pickerError = error.localizedDescription }
            }
        }
    }

    private func appendOCRText(_ text: String) {
        if viewModel.promptIsBlank {
            viewModel.prompt = text
        } else {
            viewModel.prompt += "\n\n" + text
        }
    }

    #endif

    /// 文件选择器回调:先进入 security-scoped 读取,再按图片 / 文本 / PDF 分流。Mac 与 iOS 共用。
    private func handlePicked(_ result: Result<URL, Error>, isImage: Bool) {
        switch result {
        case .success(let url):
            let needsScope = url.startAccessingSecurityScopedResource()
            defer { if needsScope { url.stopAccessingSecurityScopedResource() } }
            do {
                if isImage || ComposerSupport.isImageAttachment(url: url) {
                    try viewModel.attachImage(at: url)
                } else {
                    try viewModel.attachFile(at: url)
                }
                pickerError = nil
            } catch {
                pickerError = error.localizedDescription
            }
        case .failure(let err):
            pickerError = err.localizedDescription // pragma: allowlist secret
        }
    }

    #if os(iOS)
    /// iOS 文件夹选择器回调。没有会话时与发送路径一样先新建;安全作用域本会话保持。
    private func handlePickedWorkspace(_ result: Result<URL, Error>) {
        switch result {
        case .success(let url):
            let needsScope = url.startAccessingSecurityScopedResource()
            if viewModel.selectedConversationID == nil {
                // 发送路径在无会话时会 newConversation;这里同样先建会话,并保住当前草稿。
                let draft = viewModel.prompt
                viewModel.newConversation(mode: viewModel.currentMode)
                viewModel.prompt = draft
            }
            guard viewModel.selectedConversationID != nil else {
                if needsScope { url.stopAccessingSecurityScopedResource() }
                pickerError = "请先选择或新建一个会话，再设置 Workspace。"
                return
            }
            viewModel.setWorkspace(url)
            // iOS 书签不是 security-scoped:本会话保持访问,不额外落盘。
            viewModel.retainIOSWorkspaceSecurityScope(url, alreadyStarted: needsScope)
            if viewModel.currentWorkspaceDisplayPath == nil {
                viewModel.releaseIOSWorkspaceSecurityScope()
                pickerError = "无法把该文件夹设为 Workspace"
                return
            }
            pickerError = nil
        case .failure(let err):
            pickerError = err.localizedDescription // pragma: allowlist secret
        }
    }
    #endif

    @ViewBuilder
    private var barRow: some View {
        #if os(iOS)
        // promptField 必须在 compact 切换时保持同一个结构身份(始终是顶部 HStack 的固定一项)。
        // 若让它在 VStack/HStack 两个分支间跳转,聚焦瞬间 SwiftUI 会销毁并重建 TextField →
        // 新字段无焦点 → inputFocused 被打回 false → 布局又切回去 → 重入死循环(点击输入框即卡死)。
        // 这里只增删 promptField 周围的工具条,字段本体位置不变。
        let moveMicToKeyboardBar = DuoComposerDockMetrics.movesMicToKeyboardToolbar(
            isKeyboardCompact: iOSKeyboardCompact,
            mode: currentDockMode
        )
        let usesSplitThumbBar = DuoComposerDockMetrics.usesSplitThumbToolBar(
            duoContext: duoContext,
            usesCompactToolRow: usesCompactToolRow,
            measuredShellWidth: measuredShellWidth
        )
        VStack(spacing: 6) {
            HStack(alignment: .bottom, spacing: 7) {
                if iOSKeyboardCompact {
                    iOSCompactToolsMenu
                }
                promptField
                    .layoutPriority(1)
                if iOSKeyboardCompact {
                    if !moveMicToKeyboardBar {
                        micButton
                    }
                    sendButton
                }
            }
            if !iOSKeyboardCompact {
                // 窄对话列放不下整排工具时，收成精简拇指组并直接平铺在悬浮坞内（去掉冗余多层白胶囊框），
                // 保证左侧工具按钮与右侧发送按钮严格中线对齐。
                if usesSplitThumbBar {
                    iOSSplitThumbToolBar
                } else {
                    HStack(alignment: .center, spacing: 8) {
                        if usesCompactToolRow {
                            HStack(spacing: 4) {
                                iOSCompactToolsMenu
                                if viewModel.canEnableWebSearch {
                                    webSearchToggle
                                }
                                micButton
                            }
                            Spacer(minLength: 0)
                        } else {
                            ScrollView(.horizontal, showsIndicators: false) {
                                toolButtons
                                    .padding(.vertical, 2)
                            }
                            // 横滑区跟着当前工具行走，旋转后窗口变窄时一起收窄，避免把整页撑出屏幕。
                            .frame(minWidth: 0, maxWidth: pinnedMoreScrollWidth ?? .infinity, alignment: .leading)
                            .clipped()
                            // 「更多」固定在横滑区右侧，不随工具横滑滑出屏外。
                            moreToolsMenu(knowledgeHiddenInOverflow: !iOSKnowledgeShownInline)
                                .fixedSize()
                        }
                        sendButton
                    }
                }
            }
        }
        #else
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                promptField
                    .frame(minWidth: 260)
                toolButtons
                sendButton
            }
            VStack(spacing: 8) {
                promptField
                HStack(spacing: 8) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        toolButtons
                            .padding(.vertical, 1)
                    }
                    sendButton
                }
            }
        }
        #endif
    }

    private var promptField: some View {
        // 普通长度走多行 TextField;超过阈值(viewModel.promptIsLarge)切到 TextEditor(NSTextView)。
        // macOS 的 axis:.vertical TextField 在大文本下每次按键都同步重排全文 → 卡死主线程;
        // TextEditor 有真正的文本系统,长文本远比多行 TextField 抗造。
        Group {
            if viewModel.promptIsLarge {
                let resolvedLargeHeight = DuoComposerDockMetrics.resolvedLargeEditorHeight(
                    measuredTextHeight: measuredLargeEditorTextHeight,
                    mode: currentDockMode,
                    isKeyboardCompact: isKeyboardCompactLayout
                )
                let mirrorText = DuoComposerDockMetrics.mirrorMeasurementText(for: viewModel.prompt)
                decoratedPromptEditor(
                    ZStack(alignment: .topLeading) {
                        // 隐藏同字体高度镜像：按实际行数计算自然高度，限制在 [promptMinHeight, largePromptMaxHeight] 间平滑增长，
                        // 避免一进入 TextEditor 分支就直接撑满 176–220pt 顶飞 Duo 5.4" 外屏可视区。
                        Text(mirrorText)
                            .font(.body)
                            .lineSpacing(2)
                            .padding(.horizontal, 5)
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                            .fixedSize(horizontal: false, vertical: true)
                            .onGeometryChange(for: CGFloat.self) { proxy in
                                proxy.size.height
                            } action: { height in
                                if abs(height - measuredLargeEditorTextHeight) > 0.5 {
                                    measuredLargeEditorTextHeight = height
                                }
                            }
                            .opacity(0)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                            .frame(height: resolvedLargeHeight, alignment: .topLeading)
                            .clipped()

                        TextEditor(text: $viewModel.prompt)
                            .font(.body)
                            .lineSpacing(2)
                            .scrollContentBackground(.hidden)
                            .frame(height: resolvedLargeHeight)
                            // 标识只挂在真正的输入控件上，避免占位文字也继承同一个标识。
                            .accessibilityIdentifier("kown.prompt")
                    }
                    .frame(minHeight: promptMinHeight, maxHeight: largePromptMaxHeight, alignment: .topLeading),
                    isLargeEditor: true
                )
            } else {
                decoratedPromptEditor(
                    // 注意:title 必须是空常量。给多行 TextField(axis:.vertical) 传非空 placeholder,
                    // 在 macOS 聚焦态下会触发 setPlaceholderString → _restartEditingWithTextView →
                    // endEditing → textDidEndEditing → 再布局 的重入死循环(整核 100% CPU)。
                    // 占位文字改用 SwiftUI Text 叠层手动渲染,绕开 AppKit 的占位路径。
                    TextField("", text: $viewModel.prompt, axis: .vertical)
                        .textFieldStyle(.plain)
                        .font(.body)
                        .lineSpacing(2)
                        .lineLimit(1...promptMaxLines)
                        // 标识只挂在真正的输入控件上，避免占位文字也继承同一个标识。
                        .accessibilityIdentifier("kown.prompt"),
                    isLargeEditor: false
                )
                .submitLabel(.send)
                .onSubmit { sendIfCan() }
                // ↑ 取更早一条:仅当输入框为空、或正在浏览历史时拦截,避免破坏正常多行编辑的光标上移。
                .onKeyPress(.upArrow) {
                    guard inputFocused, canBrowseHistory else { return .ignored }
                    if let text = history.older(current: viewModel.prompt) {
                        viewModel.prompt = text
                        return .handled
                    }
                    return .ignored
                }
                // ↓ 取更晚一条:仅当正在浏览历史时拦截,否则放行给正常多行编辑。
                .onKeyPress(.downArrow) {
                    guard inputFocused, history.isBrowsing else { return .ignored }
                    if let text = history.newer() {
                        viewModel.prompt = text
                        return .handled
                    }
                    return .ignored
                }
                // 外接硬件键盘 Esc：优先关闭润色弹窗或退出输入框焦点，提升键盘流效率。
                .onKeyPress(.escape) {
                    if showEnhancer {
                        showEnhancer = false
                        return .handled
                    }
                    if inputFocused {
                        inputFocused = false
                        return .handled
                    }
                    return .ignored
                }
            }
        }
        .focused($inputFocused)
        #if os(iOS)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                HStack(spacing: 6) {
                    Image(systemName: viewModel.currentMode.symbol)
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(viewModel.currentMode.kownTint)
                    Text(ComposerSupport.keyboardToolbarStatusText(
                        mode: viewModel.currentMode,
                        attachmentCount: viewModel.attachments.count
                    ))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)

                    if hasIOSContextChips && iOSKeyboardCompact {
                        iOSKeyboardCompactContextPill
                    }
                }
                Spacer(minLength: 6)
                if DuoComposerDockMetrics.movesMicToKeyboardToolbar(
                    isKeyboardCompact: iOSKeyboardCompact,
                    mode: currentDockMode
                ) {
                    micButton
                }
                Button {
                    showPromptLibrary = true
                } label: {
                    Label("提示词", systemImage: "text.badge.plus")
                        .font(.caption.weight(.semibold))
                }
                .accessibilityLabel("插入提示词模板")
                Button {
                    inputFocused = false
                    dismissPromptKeyboard()
                } label: {
                    Label("收起键盘", systemImage: "keyboard.chevron.compact.down")
                        .font(.caption.weight(.semibold))
                }
                .accessibilityLabel("收起键盘")
                .accessibilityIdentifier("kown.keyboard.dismiss")
            }
        }
        #endif
        .kownEraseToAnyView()
        // 拖拽文件/图片到输入框 → 分流成附件(图片走缩略图、其它走文本/PDF)。
        .onDrop(of: [.fileURL], isTargeted: nil) { providers in handleDrop(providers) }
        // 用户改动文本就退出历史浏览态(下次 ↑ 从最新一条重新数起)。
        // 历史回填本身也会改 prompt,这里用 isBrowsing 把回填动作排除掉。
        .onChange(of: viewModel.prompt) { _, newValue in
            if !history.isBrowsing { history.resetBrowsing() }
            if newValue.isEmpty {
                measuredLargeEditorTextHeight = 0
            }
        }
        // iOS 不要再加 .onTapGesture 抢焦点:TextField/TextEditor 原生点击即聚焦,
        // 额外的 tap 手势会吞掉用来定位光标/激活键盘的那一击 → 输入框点了没反应。
        #if os(macOS)
        // ⌘V 粘贴图片(位图字节)兜底 — file-url 由下面的 NSEvent monitor 抢在字段编辑器前拦。
        .onPasteCommand(of: ["public.image", "public.png", "public.jpeg", "public.tiff"]) { _ in
            handlePasteImage()
        }
        // 关键:聚焦时装 local keyDown monitor。聚焦的字段编辑器会先把 file-url
        // 当文本吃掉 ⌘V(只贴路径、无缩略图),onPasteCommand 根本轮不到 → 这里抢在它前面。
        .onAppear { installPasteMonitor() }
        .onDisappear { removePasteMonitor() }
        #endif
        .kownEraseToAnyView()
    }

    /// 输入框外观装饰(占位 / 内边距补偿 / 高对比背景 / 聚焦微光描边),compact(TextField)与 large(TextEditor)共用。
    private func decoratedPromptEditor<Editor: View>(_ editor: Editor, isLargeEditor: Bool) -> some View {
        let tint = viewModel.currentMode.kownTint
        let secondaryTint = viewModel.currentMode.kownSecondaryTint
        let contentPadding = DuoComposerDockMetrics.editorContentPadding(
            for: currentDockMode,
            isKeyboardCompact: isKeyboardCompactLayout,
            isLargeEditor: isLargeEditor
        )
        let cornerRadius = promptCornerRadius
        return editor
            .overlay(alignment: .topLeading) {
                if viewModel.prompt.isEmpty {   // large 模式不会为空,占位只对 compact 生效
                    Text(placeholder)
                        .font(.body)
                        .foregroundStyle(.secondary.opacity(0.85))
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, contentPadding.horizontal)
            .padding(.vertical, contentPadding.vertical)
            .frame(minHeight: promptMinHeight, alignment: .topLeading)
            // idealWidth 关键:macOS 把 promptField 包在 ViewThatFits(in:.horizontal) 里,
            // ViewThatFits 会用「无限宽度」探测候选理想尺寸 → 文本编辑器把全文按一行铺开算宽度 → 大文本卡死。
            // 给一个有限 idealWidth,探测时返回有限尺寸,真正布局仍可撑满(maxWidth:.infinity)。
            .frame(idealWidth: 360, maxWidth: .infinity, alignment: .topLeading)
            .kownEraseToAnyView()
            .overlay(alignment: .bottomTrailing) {
                if isLargeEditor {
                    Text("\(viewModel.prompt.count) 字")
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(tint.opacity(0.18), lineWidth: 0.75)
                        }
                        .padding(.trailing, 8)
                        .padding(.bottom, 6)
                        .allowsHitTesting(false)
                }
            }
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.platformTextBackground.opacity(inputFocused ? 0.96 : 0.86))
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    inputFocused ? tint.opacity(0.09) : Color.white.opacity(0.05),
                                    inputFocused ? secondaryTint.opacity(0.03) : Color.clear,
                                    Color.clear
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
            .overlay {
                ZStack {
                    // 聚焦态柔和外环微光，提升单手输入时的焦点辨识度。
                    if inputFocused {
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .stroke(tint.opacity(0.16), lineWidth: 3.5)
                    }
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(
                            inputFocused
                                ? LinearGradient(
                                    colors: [tint.opacity(0.76), secondaryTint.opacity(0.52), tint.opacity(0.36)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                )
                                : LinearGradient(
                                    colors: [Color.primary.opacity(0.13), Color.primary.opacity(0.08)],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                            lineWidth: inputFocused ? 1.5 : 1
                        )
                }
            }
            .shadow(color: inputFocused ? tint.opacity(0.16) : Color.black.opacity(0.04), radius: inputFocused ? 14 : 5, x: 0, y: inputFocused ? 6 : 2)
            .shadow(color: inputFocused ? tint.opacity(0.08) : Color.clear, radius: 3, x: 0, y: 1)
            .animation(.easeOut(duration: 0.2), value: inputFocused)
            .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
            .kownEraseToAnyView()
    }

    /// 是否允许 ↑ 进入历史回溯:输入框为空(光标必在首行)或已经在浏览中。
    /// 输入框有内容时不拦截 ↑,让它当作正常的多行光标上移。
    private var canBrowseHistory: Bool {
        history.isBrowsing || viewModel.prompt.isEmpty
    }

    @ViewBuilder
    private var toolButtons: some View {
        #if os(iOS)
        iOSToolButtons
        #else
        macToolButtons
        #endif
    }

    #if os(macOS)
    private var macToolButtons: some View {
        toolButtonCluster {
            iconButton("slider.horizontal.3", help: "System Prompt") {
                withAnimation(.easeInOut(duration: 0.18)) { showSystemPromptDrawer.toggle() }
            }
            iconButton("photo", help: viewModel.anyProviderSupportsImage
                               ? "附加图片（OpenAI 兼容 / Anthropic / Gemini 支持视觉）"
                               : "附加图片（当前面板里没有支持视觉的 provider，发送时会忽略）") { pickImage() }
            iconButton(ocrRunning ? "hourglass" : "text.viewfinder",
                       help: ocrRunning ? "正在识别文字" : "截图提问:框选屏幕区域,识别文字填入输入框") {
                captureScreenOCR()
            }
            .disabled(ocrRunning)
            ContextUsageBadge(viewModel: viewModel, buttonSize: toolButtonSize)
            webSearchToggle
            deviceToolsToggle
            mcpToggle
            deepAgentToggle
            deepResearchToggle
            skillPicker
            PersonaPickerControl(viewModel: viewModel, buttonSize: toolButtonSize)
            if viewModel.currentMode == .debate {
                debateRoundsPicker
            }
            iconButton("text.badge.plus", help: "从提示词库插入(可填充 {{变量}})") {
                showPromptLibrary = true // pragma: allowlist secret
            }
            knowledgeButton
            GitHubRepoButton(viewModel: viewModel, tint: viewModel.currentMode.kownTint)
            if viewModel.canEnableWebSearch {
                iconButton(scraping ? "hourglass" : "link.badge.plus", help: "抓取网页正文入上下文") {
                    urlDraft = ""
                    showURLScrape = true // pragma: allowlist secret
                }
                .disabled(scraping)
            }
            iconButton("wand.and.stars", help: viewModel.prompt.isEmpty ? "先输入问题再增强" : "用 AI 改写问题") {
                viewModel.enhancePrompt()
                showEnhancer = true // pragma: allowlist secret
            }
            .disabled(viewModel.promptIsBlank)
            promptImproveButton
            micButton
            voiceButton
            if viewModel.currentMode == .direct {
                iconButton(viewModel.isGeneratingImage ? "hourglass" : "photo.badge.plus",
                           help: "生成图片(用当前模型,需选支持出图的模型)") {
                    viewModel.generateImage()
                }
                .disabled(viewModel.isGeneratingImage || viewModel.promptIsBlank)
                if viewModel.imageGenComparableProviders.count >= 2 {
                    iconButton(viewModel.isGeneratingImage ? "hourglass" : "photo.stack",
                               help: "图像生成对比(所有启用模型用同一描述各出一张并排比较,需各自选好出图模型)") {
                        viewModel.generateImageComparison()
                    }
                    .disabled(viewModel.isGeneratingImage || viewModel.promptIsBlank)
                }
            }
            workspaceButton
        }
    }
    #endif

    #if os(iOS)
    /// iOS 拇指热区分组工具栏：按「附件与识别 / 上下文与能力 / 语音与更多」清晰分组，避免窄屏堆挤。
    private var iOSToolButtons: some View {
        let showSecondaryInline = DuoComposerDockMetrics.showsExpandedSecondaryTools(
            rowWidth: toolRowWidth,
            mode: currentDockMode
        )
        let showKnowledgeInline = iOSKnowledgeShownInline
        let showPromptImproveInline = showSecondaryInline || !viewModel.promptIsBlank
        return HStack(spacing: 6) {
            // 分组 1：附件与图像识别
            toolButtonCluster {
                iconButton("photo", help: "从相册添加图片") { showPhotoPicker = true } // pragma: allowlist secret
                iconButton("doc.badge.plus", help: "添加文件") { showFileImporter = true } // pragma: allowlist secret
                    .accessibilityIdentifier("kown.attachFile")
                iconButton(ocrRunning ? "hourglass" : "doc.viewfinder",
                           help: ocrRunning ? "正在识别文字" : "扫描图片文字 OCR") {
                    showOCRPicker = true // pragma: allowlist secret
                }
                .disabled(ocrRunning)
            }

            // 分组 2：联网、工作区、知识库、润色与用量
            toolButtonCluster {
                if viewModel.canEnableWebSearch {
                    webSearchToggle
                }
                workspaceButton
                if showKnowledgeInline {
                    knowledgeButton
                }
                if showPromptImproveInline {
                    promptImproveButton
                }
                if viewModel.currentMode == .debate {
                    debateRoundsPicker
                }
                ContextUsageBadge(viewModel: viewModel, buttonSize: toolButtonSize)
            }

            // 分组 3：语音输入与实时语音对话（拉开间距防误触）；「更多」固定在横滑区外右侧。
            toolButtonCluster {
                micButton
                voiceButton
                    .padding(.leading, DuoKeyboardDockPolicy.voiceButtonSeparation)
            }
        }
    }

    /// 7.6" 书本展开「折痕分翼双拇指工具栏」：
    /// 左翼（左手拇指区）：相册 / 文件 / OCR / 联网 / 工作区 / 知识库 / 辩论轮数 / 用量；
    /// 中央：`iPhoneDuoSpec.innerHingeSafeGutter`（24pt）物理折痕留白槽，零按钮压线；
    /// 右翼（右手拇指区）：润色 / 听写 / 实时语音 / 更多 / 发送。
    private var iOSSplitThumbToolBar: some View {
        let showSecondaryInline = DuoComposerDockMetrics.showsExpandedSecondaryTools(
            rowWidth: toolRowWidth,
            mode: currentDockMode
        )
        let showKnowledgeInline = iOSKnowledgeShownInline
        let showPromptImproveInline = showSecondaryInline || !viewModel.promptIsBlank
        return HStack(alignment: .center, spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    toolButtonCluster {
                        iconButton("photo", help: "从相册添加图片") { showPhotoPicker = true } // pragma: allowlist secret
                        iconButton("doc.badge.plus", help: "添加文件") { showFileImporter = true } // pragma: allowlist secret
                            .accessibilityIdentifier("kown.attachFile")
                        iconButton(ocrRunning ? "hourglass" : "doc.viewfinder",
                                   help: ocrRunning ? "正在识别文字" : "扫描图片文字 OCR") {
                            showOCRPicker = true // pragma: allowlist secret
                        }
                        .disabled(ocrRunning)
                    }
                    toolButtonCluster {
                        if viewModel.canEnableWebSearch {
                            webSearchToggle
                        }
                        workspaceButton
                        if showKnowledgeInline {
                            knowledgeButton
                        }
                        if viewModel.currentMode == .debate {
                            debateRoundsPicker
                        }
                        ContextUsageBadge(viewModel: viewModel, buttonSize: toolButtonSize)
                    }
                }
                .padding(.vertical, 2)
            }
            .frame(minWidth: 0, maxWidth: .infinity, alignment: .leading)
            .clipped()

            Spacer(minLength: iPhoneDuoSpec.innerHingeSafeGutter)

            HStack(alignment: .center, spacing: 6) {
                toolButtonCluster {
                    if showPromptImproveInline {
                        promptImproveButton
                    }
                    micButton
                    voiceButton
                        .padding(.leading, DuoKeyboardDockPolicy.voiceButtonSeparation)
                }
                moreToolsMenu(knowledgeHiddenInOverflow: !iOSKnowledgeShownInline)
                    .fixedSize()
                sendButton
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// 5.4" 外屏软键盘态精简上下文状态胶囊：保留已激活工具的可见反馈与一键关闭能力，不占滚动区垂直高度。
    private var iOSKeyboardCompactContextPill: some View {
        let activeLabels = activeIOSContextLabels
        let summary = activeLabels.count <= 1
            ? (activeLabels.first ?? "上下文")
            : "\(activeLabels[0]) +\(activeLabels.count - 1)"
        return Menu {
            if viewModel.deepResearchEnabledForNextSend && viewModel.currentMode == .direct && viewModel.canEnableWebSearch {
                Button("关闭深度研究", role: .destructive) { viewModel.deepResearchEnabledForNextSend = false }
            }
            if viewModel.deepAgentEnabledForNextSend && viewModel.currentMode == .direct {
                Button("关闭深入模式", role: .destructive) { viewModel.deepAgentEnabledForNextSend = false }
            }
            if viewModel.mcpEnabledForNextSend {
                Button("关闭 MCP", role: .destructive) { viewModel.mcpEnabledForNextSend = false }
            }
            if viewModel.deviceToolsEnabledForNextSend {
                Button("关闭设备工具", role: .destructive) { viewModel.deviceToolsEnabledForNextSend = false }
            }
            if let skill = viewModel.currentBoundSkill {
                Button("取消技能：\(skill.name)", role: .destructive) { viewModel.setSelectedSkill(nil) }
            }
            if let persona = viewModel.currentPersona {
                Button("取消 Persona：\(persona.name)", role: .destructive) { viewModel.setSelectedPersona(nil) }
            }
            if viewModel.currentGitHubRepo != nil {
                Button("取消 GitHub 仓库", role: .destructive) { viewModel.clearGitHubRepo() }
            }
        } label: {
            HStack(spacing: 3) {
                Circle().fill(viewModel.currentMode.kownTint).frame(width: 5, height: 5)
                Text(summary)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(viewModel.currentMode.kownTint)
                    .lineLimit(1)
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(viewModel.currentMode.kownTint.opacity(0.12), in: Capsule())
        }
        .accessibilityLabel("已激活上下文：\(activeLabels.joined(separator: "、"))")
    }

    private var activeIOSContextLabels: [String] {
        var labels: [String] = []
        if viewModel.deepResearchEnabledForNextSend && viewModel.currentMode == .direct && viewModel.canEnableWebSearch {
            labels.append("深度研究")
        }
        if viewModel.deepAgentEnabledForNextSend && viewModel.currentMode == .direct {
            labels.append("深入模式")
        }
        if viewModel.mcpEnabledForNextSend { labels.append("MCP") }
        if viewModel.deviceToolsEnabledForNextSend { labels.append("设备工具") }
        if let skill = viewModel.currentBoundSkill { labels.append(skill.name) }
        if let persona = viewModel.currentPersona { labels.append(persona.name) }
        if let repo = viewModel.currentGitHubRepo { labels.append(repoShortName(repo)) }
        return labels
    }

    /// 知识库按钮是否直接平铺在工具行（否则收进「更多」并计入角标）。
    private var iOSKnowledgeShownInline: Bool {
        DuoComposerDockMetrics.showsExpandedSecondaryTools(rowWidth: toolRowWidth, mode: currentDockMode)
            || viewModel.currentKnowledgeFolder != nil
    }

    /// 横滑区宽度再扣掉固定在右侧的「更多」胶囊（约 72pt）与间距。
    private var pinnedMoreScrollWidth: CGFloat? {
        toolScrollWidth.map { max(0, $0 - 72 - 8) }
    }

    /// 键盘弹起或窄列时只保留一个紧凑入口，把次要动作收进菜单，并用激活计数徽标提示已开上下文。
    private var iOSCompactToolsMenu: some View {
        let tint = viewModel.currentMode.kownTint
        let overflowCount = activeOverflowToolCount(includeKnowledge: true)
        let active = overflowCount > 0 ||
            (viewModel.canEnableWebSearch && viewModel.webSearchEnabledForNextSend) ||
            (viewModel.currentMode == .debate && viewModel.debateRoundsForNextSend > 1)
        return Menu {
            Button {
                showPhotoPicker = true // pragma: allowlist secret
            } label: {
                Label("添加图片", systemImage: "photo")
            }
            Button {
                showFileImporter = true // pragma: allowlist secret
            } label: {
                Label("添加文件", systemImage: "doc.badge.plus")
            }
            .accessibilityLabel("添加文件")
            .accessibilityIdentifier("kown.attachFile")
            Button {
                showOCRPicker = true // pragma: allowlist secret
            } label: {
                Label(ocrRunning ? "正在识别文字" : "扫描图片文字", systemImage: ocrRunning ? "hourglass" : "doc.viewfinder")
            }
            .disabled(ocrRunning)
            if viewModel.canEnableWebSearch {
                Button {
                    viewModel.webSearchEnabledForNextSend.toggle()
                } label: {
                    Label(viewModel.webSearchEnabledForNextSend ? "关闭网页搜索" : "开启网页搜索",
                          systemImage: viewModel.webSearchEnabledForNextSend ? "checkmark.circle" : "globe")
                }
            }
            if viewModel.currentMode == .debate {
                Menu {
                    ForEach(1...4, id: \.self) { n in
                        Button {
                            viewModel.debateRoundsForNextSend = n
                        } label: {
                            if n == viewModel.debateRoundsForNextSend {
                                Label(roundsLabel(n), systemImage: "checkmark")
                            } else {
                                Text(roundsLabel(n))
                            }
                        }
                    }
                } label: {
                    Label("Debate 轮数", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            Divider()
            workspaceMenuButtons
            Divider()
            // 添加文件和 Workspace 已经在上面，后面只补库、上下文和改写，避免同一项出现两次。
            iOSMoreToolsLibraryContent
            iOSMoreToolsActionContent
        } label: {
            ZStack(alignment: .topTrailing) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(active ? Color.white : .secondary)
                    .frame(width: toolButtonSize, height: toolButtonSize)
                    .background {
                        toolCircleBackground(isActive: active, tint: tint)
                    }
                    .overlay {
                        Circle().strokeBorder(
                            active ? Color.white.opacity(0.28) : Color.primary.opacity(0.08),
                            lineWidth: 1
                        )
                    }
                    .shadow(color: active ? tint.opacity(0.24) : Color.clear, radius: 6, x: 0, y: 2)
                if overflowCount > 0 {
                    Text("\(overflowCount)")
                        .font(.system(size: 9, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white)
                        .padding(.horizontal, 4)
                        .frame(minWidth: 15, minHeight: 15)
                        .background(tint, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.platformWindowBackground, lineWidth: 1.5))
                        .offset(x: 2, y: -2)
                } else if active {
                    Circle()
                        .fill(tint)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(Color.platformWindowBackground, lineWidth: 1.5))
                        .offset(x: 0, y: 0)
                }
            }
            .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(active ? "更多工具,有已启用上下文" : "更多工具")
    }

    private func moreToolsMenu(knowledgeHiddenInOverflow: Bool) -> some View {
        let tint = viewModel.currentMode.kownTint
        let overflowCount = activeOverflowToolCount(includeKnowledge: knowledgeHiddenInOverflow)
        let isActive = overflowCount > 0
        return Menu {
            iOSMoreToolsMenuContent
        } label: {
            HStack(spacing: 4) {
                Image(systemName: isActive ? "slider.horizontal.3" : "ellipsis")
                    .font(.system(size: 13, weight: .bold))
                Text(isActive ? "更多·\(overflowCount)" : "更多")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
            }
            .foregroundStyle(isActive ? Color.white : .secondary)
            .padding(.horizontal, 10)
            .frame(height: toolButtonSize)
            .background {
                toolCapsuleBackground(isActive: isActive, tint: tint)
            }
            .overlay {
                Capsule().strokeBorder(
                    isActive ? Color.white.opacity(0.26) : Color.primary.opacity(0.08),
                    lineWidth: 1
                )
            }
            .shadow(color: isActive ? tint.opacity(0.20) : Color.clear, radius: 6, x: 0, y: 2)
            .frame(minHeight: toolButtonHitSize)
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .accessibilityLabel(isActive ? "更多工具，已启用 \(overflowCount) 项" : "更多工具")
    }

    private func activeOverflowToolCount(includeKnowledge: Bool) -> Int {
        DuoComposerDockMetrics.activeOverflowCount(
            deviceTools: viewModel.deviceToolsEnabledForNextSend,
            mcp: viewModel.mcpEnabledForNextSend,
            deepAgent: viewModel.deepAgentEnabledForNextSend && viewModel.currentMode == .direct,
            deepResearch: viewModel.deepResearchEnabledForNextSend && viewModel.currentMode == .direct && viewModel.canEnableWebSearch,
            hasSkill: viewModel.currentBoundSkill != nil,
            hasPersona: viewModel.currentPersona != nil,
            hasGitHubRepo: viewModel.currentGitHubRepo != nil,
            hasKnowledgeInOverflow: includeKnowledge && viewModel.currentKnowledgeFolder != nil
        )
    }

    @ViewBuilder
    private var iOSMoreToolsMenuContent: some View {
        iOSMoreToolsLibraryContent
        Button {
            showFileImporter = true // pragma: allowlist secret
        } label: {
            Label("添加文件", systemImage: "doc.badge.plus")
        }
        .accessibilityLabel("添加文件")
        .accessibilityIdentifier("kown.attachFile")
        workspaceMenuButtons
        Divider()
        iOSMoreToolsActionContent
    }

    /// 更多菜单里的库入口。紧凑加号菜单复用这一段，添加文件仍留在加号菜单前半段。
    @ViewBuilder
    private var iOSMoreToolsLibraryContent: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.18)) { showSystemPromptDrawer.toggle() }
        } label: {
            Label("System Prompt", systemImage: "slider.horizontal.3")
        }
        Button {
            showPromptLibrary = true // pragma: allowlist secret
        } label: {
            Label("提示词库", systemImage: "text.badge.plus")
        }
        Button {
            showKnowledge = true // pragma: allowlist secret
        } label: {
            Label("知识库", systemImage: "books.vertical")
        }
    }

    /// 更多菜单里的上下文开关和问题处理。紧凑加号菜单接在 Workspace 后面。
    @ViewBuilder
    private var iOSMoreToolsActionContent: some View {
        let promptEmpty = viewModel.promptIsBlank
        Button {
            viewModel.deviceToolsEnabledForNextSend.toggle()
        } label: {
            Label(viewModel.deviceToolsEnabledForNextSend ? "关闭设备工具" : "启用设备工具",
                  systemImage: viewModel.deviceToolsEnabledForNextSend ? "checkmark.circle" : "wrench.and.screwdriver.fill")
        }
        if !viewModel.mcpStore.enabledServers.isEmpty {
            Button {
                viewModel.mcpEnabledForNextSend.toggle()
            } label: {
                Label(viewModel.mcpEnabledForNextSend ? "关闭 MCP 工具" : "启用 MCP 工具",
                      systemImage: viewModel.mcpEnabledForNextSend ? "checkmark.circle" : "powerplug.fill")
            }
        }
        if viewModel.currentMode == .direct {
            Button {
                viewModel.deepAgentEnabledForNextSend.toggle()
            } label: {
                Label(viewModel.deepAgentEnabledForNextSend ? "关闭深入模式" : "启用深入模式",
                      systemImage: viewModel.deepAgentEnabledForNextSend ? "checkmark.circle" : "brain.head.profile")
            }
            if viewModel.canEnableWebSearch {
                Button {
                    viewModel.deepResearchEnabledForNextSend.toggle()
                } label: {
                    Label(viewModel.deepResearchEnabledForNextSend ? "关闭深度研究" : "启用深度研究",
                          systemImage: viewModel.deepResearchEnabledForNextSend ? "checkmark.circle" : "doc.text.magnifyingglass")
                }
            }
        }
        #if os(macOS)
        if LocalFileToolState.shared.isAuthorized {
            Button {
                viewModel.fileToolsEnabledForNextSend.toggle()
            } label: {
                Label(viewModel.fileToolsEnabledForNextSend ? "关闭本地文件工具" : "启用本地文件工具",
                      systemImage: viewModel.fileToolsEnabledForNextSend ? "checkmark.circle" : "folder.fill")
            }
        }
        #endif
        iOSSkillBindingMenu
        PersonaMenuSection(viewModel: viewModel, onLaunchForm: { bot in
            personaFormLaunchTarget = bot
        })
        iOSGitHubMenu
        if !viewModel.canEnableWebSearch {
            Label("网页搜索未配置", systemImage: "globe.badge.exclamationmark")
        }
        if viewModel.canEnableWebSearch {
            Button {
                urlDraft = ""
                showURLScrape = true // pragma: allowlist secret
            } label: {
                Label(scraping ? "正在抓取网页" : "抓取网页正文",
                      systemImage: scraping ? "hourglass" : "link.badge.plus")
            }
            .disabled(scraping)
        }
        Divider()
        Button {
            showVoice = true // pragma: allowlist secret
        } label: {
            Label("语音对话", systemImage: "waveform")
        }
        Button {
            viewModel.enhancePrompt()
            showEnhancer = true // pragma: allowlist secret
        } label: {
            Label("AI 改写问题", systemImage: "wand.and.stars")
        }
        .disabled(promptEmpty)
        Button {
            viewModel.improvePrompt()
        } label: {
            Label(viewModel.improvingPrompt ? "正在润色" : "润色问题",
                  systemImage: viewModel.improvingPrompt ? "hourglass" : "wand.and.rays")
        }
        .disabled(promptEmpty || viewModel.improvingPrompt)
        if viewModel.currentMode == .direct {
            Divider()
            Button {
                viewModel.generateImage()
            } label: {
                Label(viewModel.isGeneratingImage ? "正在生成图片" : "生成图片",
                      systemImage: viewModel.isGeneratingImage ? "hourglass" : "photo.badge.plus")
            }
            .disabled(viewModel.isGeneratingImage || promptEmpty)
            if viewModel.imageGenComparableProviders.count >= 2 {
                Button {
                    viewModel.generateImageComparison()
                } label: {
                    Label(viewModel.isGeneratingImage ? "正在生成对比" : "图像生成对比",
                          systemImage: viewModel.isGeneratingImage ? "hourglass" : "photo.stack")
                }
                .disabled(viewModel.isGeneratingImage || promptEmpty)
            }
        }
    }

    private var iOSSkillBindingMenu: some View {
        let bound = viewModel.currentBoundSkill
        return Menu {
            Button {
                viewModel.setSelectedSkill(nil)
            } label: {
                if bound == nil {
                    Label("自动匹配", systemImage: "checkmark")
                } else {
                    Text("自动匹配")
                }
            }
            if viewModel.skillsStore.enabledSkills.isEmpty {
                Text("没有启用的技能")
            } else {
                Divider()
                ForEach(viewModel.skillsStore.enabledSkills) { skill in
                    Button {
                        viewModel.setSelectedSkill(skill.id)
                    } label: {
                        if bound?.id == skill.id {
                            Label(skill.name, systemImage: "checkmark")
                        } else {
                            Text(skill.name)
                        }
                    }
                }
            }
        } label: {
            Label(bound == nil ? "技能：自动匹配" : "技能：\(bound?.name ?? "")",
                  systemImage: bound == nil ? "wand.and.stars" : "wand.and.stars.inverse")
        }
    }

    private var iOSGitHubMenu: some View {
        Group {
            if viewModel.gitHubConnected {
                Menu {
                    if viewModel.gitHubReposLoading {
                        Text("加载仓库中…")
                    } else if viewModel.gitHubRepos.isEmpty {
                        Text("没有可用仓库")
                    } else {
                        ForEach(viewModel.gitHubRepos) { repo in
                            Button {
                                viewModel.setGitHubRepo(repo)
                            } label: {
                                let title = abbreviatedMiddle(repo.fullName, maxCharacters: 42)
                                if viewModel.currentGitHubRepo == repo.fullName {
                                    Label("\(title)\(repo.isPrivate ? " 🔒" : "")", systemImage: "checkmark")
                                } else {
                                    Text("\(title)\(repo.isPrivate ? " 🔒" : "")")
                                }
                            }
                        }
                    }
                    Divider()
                    Button("重新加载") {
                        Task { await viewModel.loadGitHubRepos(force: true) } // pragma: allowlist secret
                    }
                    if viewModel.currentGitHubRepo != nil {
                        Button("解除绑定", role: .destructive) { viewModel.clearGitHubRepo() }
                    }
                } label: {
                    Label(iOSGitHubMenuTitle, systemImage: "arrow.triangle.branch")
                }
                .task { await viewModel.loadGitHubRepos() }
            } else {
                Button {
                    viewModel.startGitHubDeviceFlow()
                } label: {
                    Label("连接 GitHub", systemImage: "arrow.triangle.branch")
                }
            }
        }
    }

    private var iOSGitHubMenuTitle: String {
        if let repo = viewModel.currentGitHubRepo {
            return "GitHub：\(repoShortName(repo))"
        }
        return "选择 GitHub 仓库"
    }
    #endif

    private func toolButtonCluster<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        HStack(spacing: currentDockMode == .desktop ? 4 : 3) {
            content()
        }
        .padding(.horizontal, currentDockMode == .desktop ? 4 : 2)
        .padding(.vertical, currentDockMode == .desktop ? 4 : 0)
        .background {
            if currentDockMode == .desktop {
                Capsule()
                    .fill(.thinMaterial)
                    .overlay {
                        Capsule().fill(Color.platformTextBackground.opacity(0.28))
                    }
            } else {
                Capsule()
                    .fill(Color.primary.opacity(0.035))
            }
        }
        .overlay {
            if currentDockMode == .desktop {
                Capsule().strokeBorder(viewModel.currentMode.kownTint.opacity(0.14), lineWidth: 1)
            }
        }
    }

    /// 统一激活态圆形工具底纹：高亮渐变 + 轻柔通透感，非激活保持克制灰阶。
    private func toolCircleBackground(isActive: Bool, tint: Color, enabled: Bool = true) -> some View {
        Circle().fill(
            isActive
                ? LinearGradient(
                    colors: [tint, tint.opacity(0.76)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                : LinearGradient(
                    colors: [
                        Color.primary.opacity(enabled ? 0.065 : 0.025),
                        Color.primary.opacity(enabled ? 0.035 : 0.015)
                    ],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
        )
    }

    /// 统一激活态胶囊工具底纹，与圆形工具按钮保持一致的高光语言。
    private func toolCapsuleBackground(isActive: Bool, tint: Color) -> some View {
        Capsule().fill(
            isActive
                ? LinearGradient(
                    colors: [tint, tint.opacity(0.78)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
                : LinearGradient(
                    colors: [Color.primary.opacity(0.06), Color.primary.opacity(0.035)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                )
        )
    }

    // MARK: - 提示词润色(Prompt Improver)
    // 与 Prompt Enhancer(wand.and.stars sheet)、follow-up 互不相干:独立按钮 + 输入栏内联预览,
    // 走 viewModel.improvePrompt / acceptImprovedPrompt / dismissImprovement。

    /// 「润色」按钮:用小模型把当前输入改写得更清晰、具体、结构化(内联预览,非 sheet)。
    private var promptImproveButton: some View {
        let empty = viewModel.promptIsBlank
        let active = viewModel.improvingPrompt || viewModel.promptImprovement != nil
        let tint = Color.purple
        return Button {
            viewModel.improvePrompt()
        } label: {
            Image(systemName: viewModel.improvingPrompt ? "hourglass" : "wand.and.rays")
                .font(.system(size: 14, weight: active ? .bold : .semibold))
                .foregroundStyle(active ? Color.white : (empty ? .secondary : tint))
                .frame(width: toolButtonSize, height: toolButtonSize)
                .background {
                    toolCircleBackground(isActive: active, tint: tint, enabled: !empty)
                }
                .overlay {
                    Circle().strokeBorder(
                        active ? Color.white.opacity(0.28) : (empty ? Color.primary.opacity(0.07) : tint.opacity(0.24)),
                        lineWidth: 1
                    )
                }
                .shadow(color: active ? tint.opacity(0.24) : Color.clear, radius: 6, x: 0, y: 2)
                .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(DuoComposerPressStyle())
        .disabled(empty || viewModel.improvingPrompt)
        .opacity(empty ? 0.5 : 1)
        .help(empty ? "先输入问题再润色" : "润色:让提问更清晰、具体、结构化")
        .accessibilityLabel(viewModel.improvingPrompt ? "正在润色" : "润色提问")
    }

    /// Translate 模式专属:目标语言选择 + 润色开关。语言写当前会话(粘性),回退全局默认。
    private static let translateLanguages: [(label: String, value: String)] = [
        ("自动互译(中⇄英)", ""),
        ("English", "English"),
        ("简体中文", "简体中文"),
        ("繁體中文", "繁體中文"),
        ("日本語", "日本語"),
        ("한국어", "한국어"),
        ("Français", "Français"),
        ("Deutsch", "Deutsch"),
        ("Español", "Español"),
        ("Русский", "Русский")
    ]

    private var translateOptionsBar: some View {
        let tint = ConversationMode.translate.kownTint
        // 语言菜单和改写开关保持固有宽度;窄输入栏(如 Duo 外屏)放不下时改成上下两行,
        // 避免整条选项栏被挤出屏幕。宽度够时仍走原来的单行 HStack。
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                translateGlobeIcon(tint: tint)
                translateLanguageMenu(tint: tint)
                translateRewriteToggle(tint: tint)
                Spacer(minLength: 0)
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    translateGlobeIcon(tint: tint)
                    translateLanguageMenu(tint: tint)
                    Spacer(minLength: 0)
                }
                translateRewriteToggle(tint: tint)
            }
        }
        .padding(.horizontal, 4)
    }

    /// 翻译选项栏左侧的地球图标。
    private func translateGlobeIcon(tint: Color) -> some View {
        Image(systemName: "globe")
            .font(.caption.weight(.bold))
            .foregroundStyle(tint)
    }

    /// 目标语言菜单。fixedSize 保证文案不被压扁,放不下时由外层 ViewThatFits 换行。
    private func translateLanguageMenu(tint: Color) -> some View {
        Menu {
            ForEach(Self.translateLanguages, id: \.value) { item in
                Button {
                    viewModel.translateTargetLanguage = item.value
                } label: {
                    if currentTranslateLabel == item.label {
                        Label(item.label, systemImage: "checkmark")
                    } else {
                        Text(item.label)
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Text("译为：\(currentTranslateLabel)")
                    .font(.caption.weight(.semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.caption2)
            }
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            // 矮窗口把视觉胶囊收紧凑，外层补齐 iOS 44pt 触控热区避免误触。
            .padding(.vertical, compactChrome ? 3 : 5)
            .background(tint.opacity(0.10), in: Capsule())
            .overlay(Capsule().strokeBorder(tint.opacity(0.24), lineWidth: 1))
            #if os(iOS)
            .frame(minHeight: DuoComposerDockMetrics.minimumIOSTapTarget)
            .contentShape(Rectangle())
            #endif
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
    }

    /// 「润色/改语气」开关。同样保持固有宽度,窄栏时落到第二行。
    private func translateRewriteToggle(tint: Color) -> some View {
        Toggle(isOn: Binding(
            get: { viewModel.translateRewrite },
            set: { viewModel.translateRewrite = $0 }
        )) {
            Text("润色/改语气")
                .font(.caption.weight(.semibold))
                // 窄对话列不要把「语气」挤到下一行。放不下时由外层改成上下两行。
                .lineLimit(1)
                .fixedSize(horizontal: true, vertical: false) // pragma: allowlist secret
        }
        .toggleStyle(.switch)
        .controlSize(.mini)
        .fixedSize()
        .tint(tint)
    }

    /// 当前目标语言对应的展示文案(匹配预设;自定义/未命中回退到原值或「自动互译」)。
    private var currentTranslateLabel: String {
        let v = viewModel.translateTargetLanguage
        if let hit = Self.translateLanguages.first(where: { $0.value == v }) { return hit.label }
        return v.isEmpty ? "自动互译(中⇄英)" : v
    }

    /// 润色结果的内联对比预览(带原提问对照、「采用润色」「却下」按钮)、运行中指示与错误提示。
    @ViewBuilder
    private var promptImprovePreview: some View {
        if let err = viewModel.promptImproveError {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.orange)
                    .frame(width: 26, height: 26)
                    .background(Color.orange.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                Text(err)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    viewModel.dismissImprovement()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 16))
                        .foregroundStyle(.secondary)
                        .frame(width: currentDockMode == .desktop ? 24 : 44, height: currentDockMode == .desktop ? 24 : 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(DuoComposerPressStyle())
                .help("关闭")
                .accessibilityLabel("关闭润色错误提示")
            }
            .padding(.leading, 10)
            .padding(.trailing, currentDockMode == .desktop ? 10 : 4)
            .padding(.vertical, currentDockMode == .desktop ? 8 : 4)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(Color.orange.opacity(0.24), lineWidth: 1)
            }
        } else if viewModel.improvingPrompt || viewModel.promptImprovement != nil {
            let trimmedOriginal = viewModel.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
            let summary = ComposerSupport.promptComparisonSummary(
                original: viewModel.prompt,
                improved: viewModel.promptImprovement
            )
            let previewMaxHeight = DuoComposerDockMetrics.improvePreviewMaxHeight(
                for: currentDockMode,
                isKeyboardCompact: isKeyboardCompactLayout
            )
            let canAccept = !viewModel.improvingPrompt
                && !(viewModel.promptImprovement?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Image(systemName: "wand.and.rays")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Color.purple)
                        .frame(width: 24, height: 24)
                        .background(Color.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 6) {
                            Text("润色建议")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(.primary)
                            if viewModel.improvingPrompt {
                                HStack(spacing: 4) {
                                    ProgressView().controlSize(.mini)
                                    Text("生成中")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.purple)
                                }
                            } else if let summary {
                                Text(summary)
                                    .font(.caption2.weight(.semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(Color.purple)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.purple.opacity(0.12), in: Capsule())
                            }
                        }
                    }
                    Spacer(minLength: 4)
                    Button {
                        viewModel.dismissImprovement()
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                            .frame(width: currentDockMode == .desktop ? 26 : 44, height: currentDockMode == .desktop ? 26 : 44)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DuoComposerPressStyle())
                    .help("却下(不采用)")
                    .accessibilityLabel("关闭润色建议")
                }

                // 窄屏下将原提问压缩为紧凑对照条，方便直接比较润色前后差异。
                if !trimmedOriginal.isEmpty {
                    HStack(alignment: .top, spacing: 6) {
                        Text("原文")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        Text(trimmedOriginal)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.035), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }

                ScrollView {
                    Text(viewModel.promptImprovement?.isEmpty == false
                         ? (viewModel.promptImprovement ?? "")
                         : "正在润色…")
                        .font(.callout)
                        .foregroundStyle(viewModel.promptImprovement?.isEmpty == false ? .primary : .secondary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 8)
                }
                .frame(maxHeight: previewMaxHeight)
                .background(Color.platformTextBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .strokeBorder(Color.purple.opacity(0.18), lineWidth: 1)
                }

                #if os(iOS)
                HStack(spacing: 8) {
                    Button {
                        viewModel.dismissImprovement()
                    } label: {
                        Text("却下")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color.primary.opacity(0.10), lineWidth: 1))
                            .frame(minHeight: DuoComposerDockMetrics.minimumIOSTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DuoComposerPressStyle())

                    Button {
                        viewModel.acceptImprovedPrompt()
                        inputFocused = true // pragma: allowlist secret
                    } label: {
                        Label("采用润色", systemImage: "checkmark")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 40)
                            .background(
                                canAccept
                                    ? LinearGradient(colors: [Color.purple, Color.indigo], startPoint: .topLeading, endPoint: .bottomTrailing)
                                    : LinearGradient(colors: [Color.secondary.opacity(0.28), Color.secondary.opacity(0.20)], startPoint: .topLeading, endPoint: .bottomTrailing),
                                in: Capsule()
                            )
                            .overlay(Capsule().strokeBorder(Color.white.opacity(canAccept ? 0.24 : 0.08), lineWidth: 1))
                            .frame(minHeight: DuoComposerDockMetrics.minimumIOSTapTarget)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(DuoComposerPressStyle())
                    .disabled(!canAccept)
                }
                #else
                HStack(spacing: 8) {
                    Spacer()
                    Button("却下") {
                        viewModel.dismissImprovement()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    Button("采用") {
                        viewModel.acceptImprovedPrompt()
                        inputFocused = true // pragma: allowlist secret
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(.purple)
                    .controlSize(.small)
                    .disabled(!canAccept)
                }
                #endif
            }
            .padding(11)
            .background {
                ZStack {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(.regularMaterial)
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [Color.purple.opacity(0.10), Color.indigo.opacity(0.03), Color.clear],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                }
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Color.purple.opacity(0.24), lineWidth: 1)
            }
            .transition(.opacity.combined(with: .move(edge: .bottom)))
        }
    }

    /// 语音对话模式入口:听 → 发 → 朗读 → 再听的免手循环。
    /// 无可用 provider 或设备不支持语音识别时禁用。
    private var voiceButton: some View {
        let ready = dictation.isAvailable && viewModel.providers.contains(where: \.enabled)
        let tint = viewModel.currentMode.kownTint
        return Button {
            showVoice = true // pragma: allowlist secret
        } label: {
            Image(systemName: "waveform")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(ready ? tint : .secondary)
                .frame(width: toolButtonSize, height: toolButtonSize)
                .background {
                    Circle().fill((ready ? tint : Color.primary).opacity(ready ? 0.14 : 0.055))
                }
                .overlay {
                    Circle().strokeBorder((ready ? tint : Color.primary).opacity(ready ? 0.30 : 0.08), lineWidth: 1)
                }
                .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(DuoComposerPressStyle())
        .disabled(!ready)
        .opacity(ready ? 1 : 0.5)
        .help(ready ? "语音对话(免手连续对话)" : "语音对话(需启用 provider 且设备支持语音识别)")
        .accessibilityLabel(ready ? "语音对话" : "语音对话不可用")
    }

    /// 工作目录按钮 — 未设置时打开文件夹选择器;已设置时显示路径 chip + 关闭按钮。Mac / iOS 共用外观。
    @ViewBuilder
    private var workspaceButton: some View {
        if let displayPath = viewModel.currentWorkspaceDisplayPath {
            let tint = viewModel.currentMode.kownTint
            HStack(spacing: 2) {
                Button {
                    pickWorkspace()
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "folder.fill")
                            .font(.system(size: 11, weight: .bold))
                        Text(ComposerSupport.workspaceChipTitle(displayPath: displayPath))
                            .font(.caption.weight(.bold))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .frame(maxWidth: 132)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 10)
                    .frame(height: toolButtonSize)
                    .background { toolCapsuleBackground(isActive: true, tint: tint) }
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.26), lineWidth: 1))
                    .shadow(color: tint.opacity(0.22), radius: 6, x: 0, y: 2)
                    .frame(minHeight: toolButtonHitSize)
                    .contentShape(Rectangle())
                }
                .buttonStyle(DuoComposerPressStyle())
                .help("Workspace: \(displayPath)\n点击切换文件夹")
                .accessibilityLabel("Workspace \(ComposerSupport.workspaceChipTitle(displayPath: displayPath))")

                Button {
                    viewModel.clearWorkspace()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(.secondary)
                        // iOS 上移除按钮的点击范围补到 44 点，和旁边的标签一样高。
                        #if os(iOS)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                        #else
                        .frame(width: 24, height: 30)
                        #endif
                }
                .buttonStyle(DuoComposerPressStyle())
                .help("移除 workspace")
                .accessibilityLabel("移除 workspace")
            }
        } else {
            iconButton("folder", help: "选 workspace 文件夹 — model 会看到内容,可写回") {
                pickWorkspace()
            }
            // 端到端测试靠这个标识找到 Workspace 入口,不依赖较长的 help 文案。
            .accessibilityIdentifier("kown.workspacePicker")
        }
    }

    /// 打开文件夹选择器。Mac 走 NSOpenPanel,iOS 走 fileImporter。
    private func pickWorkspace() {
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true // pragma: allowlist secret
        panel.allowsMultipleSelection = false
        panel.canCreateDirectories = false
        panel.prompt = "选定为 Workspace"
        panel.message = "选一个文件夹作为本会话的 workspace。model 看到里面的内容,可写文件;只能写本目录内。"
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.setWorkspace(url)
        }
        #else
        showWorkspaceImporter = true // pragma: allowlist secret
        #endif
    }

    #if os(iOS)
    /// 紧凑菜单 / 更多菜单里的 workspace 入口,已设置时提供切换与清除。
    @ViewBuilder
    private var workspaceMenuButtons: some View {
        if let displayPath = viewModel.currentWorkspaceDisplayPath {
            Button {
                pickWorkspace()
            } label: {
                Label("Workspace：\(ComposerSupport.workspaceChipTitle(displayPath: displayPath))",
                      systemImage: "folder.fill")
            }
            Button(role: .destructive) {
                viewModel.clearWorkspace()
            } label: {
                Label("移除 Workspace", systemImage: "folder.badge.minus")
            }
        } else {
            Button {
                pickWorkspace()
            } label: {
                Label("选择 Workspace", systemImage: "folder")
                    // 菜单仍用完整名称，窄窗口里的可见文字收短，避免「文件夹」被拆成两行。
                    .accessibilityLabel("选择 Workspace 文件夹")
            }
        }
    }
    #endif

    private var attachmentsRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                if viewModel.attachments.count > 1 {
                    let summary = ComposerSupport.attachmentBatchSummary(viewModel.attachments)
                    HStack(spacing: 6) {
                        HStack(spacing: 4) {
                            Image(systemName: "paperclip")
                                .font(.system(size: 11, weight: .bold))
                            Text(summary)
                                .font(.caption2.weight(.bold))
                                .monospacedDigit()
                        }
                        .foregroundStyle(.secondary)

                        Button {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                for att in viewModel.attachments {
                                    viewModel.removeAttachment(att.id)
                                }
                            }
                        } label: {
                            Text("清空")
                                .font(.caption2.weight(.bold))
                                .foregroundStyle(.orange)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.orange.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空全部 \(viewModel.attachments.count) 个附件")
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 5)
                    .background(Color.primary.opacity(0.055), in: Capsule())
                    .overlay(Capsule().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
                    .accessibilityElement(children: .contain)
                    .accessibilityLabel("已添加 \(summary)")
                }
                ForEach(viewModel.attachments) { att in
                    attachmentChip(att)
                        .transition(.scale(scale: 0.92).combined(with: .opacity))
                }
            }
            .padding(.vertical, 2)
        }
        .animation(.spring(response: 0.25, dampingFraction: 0.82), value: viewModel.attachments.count)
    }

    @ViewBuilder
    private func attachmentChip(_ att: Attachment) -> some View {
        let thumbSide = DuoComposerDockMetrics.attachmentThumbSide(for: currentDockMode)
        switch att {
        case .file(let f):
            let symbol = ComposerSupport.attachmentFileSymbol(fileName: f.name)
            let detail = ComposerSupport.formattedByteCount(f.byteCount)
            chipShell(label: f.name, detail: detail, kindLabel: "文件", id: f.id, color: .blue) {
                chipIconBox(symbol, color: .blue, side: thumbSide)
            }
        case .pdf(let p):
            let detail = ComposerSupport.attachmentPDFBadgeText(pageCount: p.pageCount)
            chipShell(label: p.name, detail: detail, kindLabel: "PDF", id: p.id, color: .red) {
                chipIconBox("doc.richtext.fill", color: .red, side: thumbSide)
            }
        case .image(let i):
            // 图片附件:展示真实缩略图(粘贴 / 拖入 / 选取都走这里),带圆角微边与分辨率胶囊。
            let detail = ComposerSupport.attachmentImageBadgeText(pixelWidth: i.pixelWidth, pixelHeight: i.pixelHeight)
            chipShell(label: i.name, detail: detail, kindLabel: "图片", id: i.id, color: .purple) {
                AttachmentImageThumb(payload: i, side: thumbSide)
            }
        }
    }

    /// 文件/PDF 附件用的彩色图标方块(图片附件改用真实缩略图,见 AttachmentImageThumb)。
    private func chipIconBox(_ icon: String, color: Color, side: CGFloat) -> some View {
        Image(systemName: icon)
            .font(.system(size: 13, weight: .bold))
            .foregroundStyle(color)
            .frame(width: side, height: side)
            .background {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.18), color.opacity(0.09)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(color.opacity(0.24), lineWidth: 1)
            }
    }

    private func chipShell<Leading: View>(
        label: String,
        detail: String,
        kindLabel: String,
        id: UUID,
        color: Color,
        @ViewBuilder leading: () -> Leading
    ) -> some View {
        let titleMaxWidth = DuoComposerDockMetrics.attachmentTitleMaxWidth(for: currentDockMode)
        let cornerRadius: CGFloat = 13
        return HStack(spacing: 8) {
            leading()
            VStack(alignment: .leading, spacing: 2) {
                Text(label)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .frame(maxWidth: titleMaxWidth, alignment: .leading)
                HStack(spacing: 4) {
                    Text(detail)
                        .font(.system(size: 10, weight: .bold, design: .monospaced))
                        .monospacedDigit()
                        .foregroundStyle(color)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(color.opacity(0.12), in: Capsule())
                }
            }
            Button {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.84)) {
                    viewModel.removeAttachment(id)
                }
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(.secondary)
                    #if os(iOS)
                    // 附件一键移除按钮保持 44pt 等效触控热区，卡片本身仍保持紧凑高度。
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    #else
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
                    #endif
            }
            .buttonStyle(DuoComposerPressStyle())
            .help("移除附件 \(label)")
            .accessibilityLabel("移除\(kindLabel)附件 \(label)")
        }
        .padding(.leading, 6)
        .padding(.trailing, currentDockMode == .desktop ? 8 : 2)
        .padding(.vertical, currentDockMode == .desktop ? 5 : 2)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [color.opacity(0.08), Color.clear],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(color.opacity(0.26), lineWidth: 1)
        }
    }

    private var placeholder: String {
        viewModel.currentMode.kownPromptPlaceholder
    }

    private var debateRoundsPicker: some View {
        let tint = viewModel.currentMode.kownTint
        let isCustomRounds = viewModel.debateRoundsForNextSend > 1
        let menu = Menu {
            ForEach(1...4, id: \.self) { n in
                Button {
                    viewModel.debateRoundsForNextSend = n
                } label: {
                    if n == viewModel.debateRoundsForNextSend {
                        Label(roundsLabel(n), systemImage: "checkmark")
                    } else {
                        Text(roundsLabel(n))
                    }
                }
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "arrow.triangle.2.circlepath")
                    .font(.system(size: 12, weight: .bold))
                Text("\(viewModel.debateRoundsForNextSend)轮")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
            }
            .foregroundStyle(isCustomRounds ? Color.white : tint)
            .padding(.horizontal, 10)
            .frame(height: toolButtonSize)
            .background {
                if isCustomRounds {
                    toolCapsuleBackground(isActive: true, tint: tint)
                } else {
                    Capsule().fill(tint.opacity(0.12))
                }
            }
            .overlay(
                Capsule().strokeBorder(
                    isCustomRounds ? Color.white.opacity(0.26) : tint.opacity(0.24),
                    lineWidth: 1
                )
            )
            .shadow(color: isCustomRounds ? tint.opacity(0.22) : Color.clear, radius: 6, x: 0, y: 2)
            .frame(minHeight: toolButtonHitSize)
            .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .fixedSize()

        #if os(macOS)
        return menu
            .menuStyle(.borderlessButton)
            .help("Debate 轮数(1=仅立论, 2=+反驳, 3-4=多轮收敛)")
        #else
        return menu
            .accessibilityLabel("Debate 轮数 \(viewModel.debateRoundsForNextSend) 轮")
        #endif
    }

    private func roundsLabel(_ n: Int) -> String {
        switch n {
        case 1: return "1 轮 · 仅立论"
        case 2: return "2 轮 · 立论 + 反驳"
        case 3: return "3 轮 · +一轮反驳后收敛"
        case 4: return "4 轮 · 两轮反驳后收敛"
        default: return "\(n) 轮"
        }
    }

    @ViewBuilder
    private var webSearchToggle: some View {
        let canEnable = viewModel.canEnableWebSearch
        let isOn = canEnable && viewModel.webSearchEnabledForNextSend
        Button {
            if canEnable {
                withAnimation(.spring(response: 0.24, dampingFraction: 0.8)) {
                    viewModel.webSearchEnabledForNextSend.toggle()
                }
            }
        } label: {
            Image(systemName: "globe")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(isOn ? Color.white : .secondary)
                .frame(width: toolButtonSize, height: toolButtonSize)
                .background {
                    toolCircleBackground(isActive: isOn, tint: Color.blue, enabled: canEnable)
                }
                .overlay {
                    Circle().strokeBorder(isOn ? Color.white.opacity(0.28) : Color.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: isOn ? Color.blue.opacity(0.26) : Color.clear, radius: 6, x: 0, y: 2)
                .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(DuoComposerPressStyle())
        .disabled(!canEnable)
        .opacity(canEnable ? 1 : 0.45)
        .help(canEnable
              ? (isOn ? "下一条消息会带 web_search 工具(再按关闭)" : "本次发送启用 Firecrawl web_search")
              : "请先到 设置 → Web Search 启用并填好 API Key")
        .accessibilityLabel(canEnable ? (isOn ? "关闭网页搜索" : "启用网页搜索") : "网页搜索不可用")
    }

    /// 设备工具开关 — 让模型本次发送可调用提醒/备忘录工具。仿 webSearchToggle 样式。
    @ViewBuilder
    private var deviceToolsToggle: some View {
        let isOn = viewModel.deviceToolsEnabledForNextSend
        Button {
            viewModel.deviceToolsEnabledForNextSend.toggle()
        } label: {
            Image(systemName: "wrench.and.screwdriver.fill")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(isOn ? Color.white : .secondary)
                .frame(width: toolButtonSize, height: toolButtonSize)
                .background {
                    Circle().fill(
                        isOn
                            ? LinearGradient(colors: [Color(red: 0.20, green: 0.60, blue: 0.62), Color.teal.opacity(0.82)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
                            : LinearGradient(colors: [Color.primary.opacity(0.06), Color.primary.opacity(0.035)],
                                             startPoint: .topLeading, endPoint: .bottomTrailing)
                    )
                }
                .overlay {
                    Circle().strokeBorder(isOn ? Color.white.opacity(0.24) : Color.primary.opacity(0.08), lineWidth: 1)
                }
                .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(isOn ? "关闭设备工具" : "启用设备工具")
        .help(isOn ? "下一条消息可创建提醒/备忘录(再按关闭)" : "本次发送启用设备工具(提醒/备忘录)")
    }

    /// MCP 工具开关 — 本次发送连接已挂载的 MCP server。仅当至少挂载了一个 server 时显示。
    @ViewBuilder
    private var mcpToggle: some View {
        if !viewModel.mcpStore.enabledServers.isEmpty {
            let isOn = viewModel.mcpEnabledForNextSend
            Button {
                viewModel.mcpEnabledForNextSend.toggle()
            } label: {
                Image(systemName: "powerplug.fill")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isOn ? Color.white : .secondary)
                    .frame(width: toolButtonSize, height: toolButtonSize)
                    .background {
                        Circle().fill(
                            isOn
                                ? LinearGradient(colors: [Color(red: 0.26, green: 0.54, blue: 0.80), Color.blue.opacity(0.78)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
                                : LinearGradient(colors: [Color.primary.opacity(0.06), Color.primary.opacity(0.035)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    }
                    .overlay {
                        Circle().strokeBorder(isOn ? Color.white.opacity(0.24) : Color.primary.opacity(0.08), lineWidth: 1)
                    }
                    .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOn ? "关闭 MCP 工具" : "启用 MCP 工具")
            .help(isOn ? "本次发送已挂载 MCP 工具(再按关闭)" : "本次发送启用 MCP 工具(\(viewModel.mcpStore.enabledServers.count) 个 server)")
        }
    }

    /// 深入模式开关(仅 Direct)— 本次发送走多步 Agent:规划→多轮工具→自检→交付。
    @ViewBuilder
    private var deepAgentToggle: some View {
        if viewModel.currentMode == .direct {
            let isOn = viewModel.deepAgentEnabledForNextSend
            Button {
                viewModel.deepAgentEnabledForNextSend.toggle()
            } label: {
                Image(systemName: "brain.head.profile")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isOn ? Color.white : .secondary)
                    .frame(width: toolButtonSize, height: toolButtonSize)
                    .background {
                        Circle().fill(
                            isOn
                                ? LinearGradient(colors: [Color(red: 0.52, green: 0.36, blue: 0.86), Color.purple.opacity(0.78)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
                                : LinearGradient(colors: [Color.primary.opacity(0.06), Color.primary.opacity(0.035)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    }
                    .overlay {
                        Circle().strokeBorder(isOn ? Color.white.opacity(0.24) : Color.primary.opacity(0.08), lineWidth: 1)
                    }
                    .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOn ? "关闭深入模式" : "启用深入模式")
            .help(isOn ? "深入模式:多步规划+多轮工具+自检(再按关闭)" : "本次发送启用深入模式(配合工具效果最佳)")
        }
    }

    /// 深度研究开关(仅 Direct,需 Web Search 已配置)— 本次发送走深度研究引擎:
    /// 大纲→搜索→抓正文→提炼→缺口自查 多轮循环,产出带引用角标与参考文献的长报告。
    @ViewBuilder
    private var deepResearchToggle: some View {
        if viewModel.currentMode == .direct {
            let canEnable = viewModel.canEnableWebSearch
            let isOn = canEnable && viewModel.deepResearchEnabledForNextSend
            Button {
                if canEnable {
                    viewModel.deepResearchEnabledForNextSend.toggle()
                }
            } label: {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(isOn ? Color.white : .secondary)
                    .frame(width: toolButtonSize, height: toolButtonSize)
                    .background {
                        Circle().fill(
                            isOn
                                ? LinearGradient(colors: [Color(red: 0.86, green: 0.42, blue: 0.22), Color.orange.opacity(0.80)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
                                : LinearGradient(colors: [Color.primary.opacity(canEnable ? 0.06 : 0.025),
                                                          Color.primary.opacity(canEnable ? 0.035 : 0.015)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
                        )
                    }
                    .overlay {
                        Circle().strokeBorder(isOn ? Color.white.opacity(0.24) : Color.primary.opacity(0.08), lineWidth: 1)
                    }
                    .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(!canEnable)
            .opacity(canEnable ? 1 : 0.45)
            .help(canEnable
                  ? (isOn ? "深度研究:大纲→多轮搜索抓取→带引用的长报告(再按关闭)" : "本次发送启用深度研究(多轮搜索,耗时较长)")
                  : "深度研究需要先到 设置 → Web Search 启用并填好 API Key")
            .accessibilityLabel(canEnable ? (isOn ? "关闭深度研究" : "启用深度研究") : "深度研究不可用")
        }
    }

    /// 技能选择 — 手动给当前会话绑定一个技能,或留空走自动触发。
    @ViewBuilder
    private var skillPicker: some View {
        let bound = viewModel.currentBoundSkill
        Menu {
            Button {
                viewModel.setSelectedSkill(nil)
            } label: {
                if bound == nil { Label("自动(按输入匹配)", systemImage: "checkmark") }
                else { Text("自动(按输入匹配)") }
            }
            Divider()
            ForEach(viewModel.skillsStore.enabledSkills) { skill in
                Button {
                    viewModel.setSelectedSkill(skill.id)
                } label: {
                    if bound?.id == skill.id { Label(skill.name, systemImage: "checkmark") }
                    else { Text(skill.name) }
                }
            }
        } label: {
            Image(systemName: bound == nil ? "wand.and.stars" : "wand.and.stars.inverse")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(bound == nil ? .secondary : Color(red: 0.48, green: 0.36, blue: 0.90))
                .frame(width: toolButtonSize, height: toolButtonSize)
                .background {
                    Circle().fill(bound == nil
                                  ? Color.primary.opacity(0.05)
                                  : Color(red: 0.48, green: 0.36, blue: 0.90).opacity(0.16))
                }
                .overlay { Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1) }
                .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                .contentShape(Rectangle())
        }
        .menuIndicator(.hidden)
        .fixedSize()
        .accessibilityLabel(bound == nil ? "选择技能，当前自动匹配" : "当前技能 \(bound!.name)")
        #if os(macOS)
        .menuStyle(.borderlessButton)
        .help(bound == nil ? "技能:自动匹配(点选可固定到本会话)" : "本会话技能:\(bound!.name)")
        #endif
    }

    /// 知识库按钮。绑定了资料夹时高亮显示。点开管理 / 绑定 sheet。
    @ViewBuilder
    private var knowledgeButton: some View {
        let bound = viewModel.currentKnowledgeFolder != nil
        let tint = viewModel.currentMode.kownTint
        Button {
            showKnowledge = true // pragma: allowlist secret
        } label: {
            Image(systemName: bound ? "books.vertical.fill" : "books.vertical")
                .font(.system(size: 14, weight: bound ? .bold : .semibold))
                .foregroundStyle(bound ? Color.white : .secondary)
                .frame(width: toolButtonSize, height: toolButtonSize)
                .background {
                    toolCircleBackground(isActive: bound, tint: tint)
                }
                .overlay {
                    Circle().strokeBorder(bound ? Color.white.opacity(0.28) : Color.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: bound ? tint.opacity(0.24) : Color.clear, radius: 6, x: 0, y: 2)
                .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(DuoComposerPressStyle())
        .help(bound ? "知识库:已绑定「\(viewModel.currentKnowledgeFolder?.name ?? "")」" : "知识库 / 资料夹")
        .accessibilityLabel(bound ? "知识库已绑定" : "知识库")
    }

    /// 语音听写按钮。点一下开始录音(首次弹权限),边说边把文字写进输入框;再点停止。
    @ViewBuilder
    private var micButton: some View {
        let recording = dictation.isRecording
        Button {
            if recording {
                dictation.stop()
            } else {
                dictationBase = viewModel.prompt
                dictation.toggle { text in
                    let base = dictationBase.trimmingCharacters(in: .whitespacesAndNewlines)
                    viewModel.prompt = base.isEmpty ? text : base + " " + text
                }
            }
        } label: {
            Image(systemName: recording ? "stop.fill" : "mic.fill")
                .font(.system(size: 14, weight: recording ? .bold : .semibold))
                .foregroundStyle(recording ? Color.white : .secondary)
                .frame(width: toolButtonSize, height: toolButtonSize)
                .background {
                    toolCircleBackground(isActive: recording, tint: Color.red)
                }
                .overlay {
                    Circle().strokeBorder(recording ? Color.white.opacity(0.28) : Color.primary.opacity(0.08), lineWidth: 1)
                }
                .shadow(color: recording ? Color.red.opacity(0.28) : Color.clear, radius: 6, x: 0, y: 2)
                .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(DuoComposerPressStyle())
        .help(recording ? "停止听写" : "语音听写(中文)")
        .accessibilityLabel(recording ? "停止听写" : "语音听写")
    }

    private func iconButton(_ symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: toolButtonSize, height: toolButtonSize)
                .background {
                    Circle().fill(Color.primary.opacity(0.055))
                }
                .overlay {
                    Circle().strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
                }
                .frame(minWidth: toolButtonHitSize, minHeight: toolButtonHitSize)
                .contentShape(Rectangle())
        }
        .buttonStyle(DuoComposerPressStyle())
        .help(help)
        .accessibilityLabel(help)
    }

    #if os(iOS)
    /// 示例提问写入后，把问题输入框重新设为第一响应者，软件键盘才会出来。
    private func presentPromptKeyboard() {
        let windows = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
        guard let window = windows.first(where: \.isKeyWindow) ?? windows.first else { return }
        let field = promptInputView(in: window) ?? visibleTextInput(in: window)
        guard let field else { return }
        if !field.isFirstResponder {
            field.becomeFirstResponder()
        }
    }

    /// 在窗口里找到带问题框标识的输入控件。SwiftUI 的 TextField 和 TextEditor 都会落到 UIKit 输入视图上。
    private func promptInputView(in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == "kown.prompt", view.canBecomeFirstResponder {
            return view
        }
        for child in view.subviews {
            if let found = promptInputView(in: child) {
                return found
            }
        }
        return nil
    }

    /// 标识没落到 UIKit 视图上时，退回当前看得见的文本输入框。
    private func visibleTextInput(in view: UIView) -> UIView? {
        if (view is UITextField || view is UITextView), view.canBecomeFirstResponder, !view.isHidden, view.alpha > 0.1, view.bounds.height > 8 {
            return view
        }
        for child in view.subviews {
            if let found = visibleTextInput(in: child) {
                return found
            }
        }
        return nil
    }

    /// 兜底释放 UIKit 第一响应者，确保软键盘快捷栏点击「收起键盘」在 Duo 外屏空态/短对话中必定收起。
    private func dismissPromptKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    /// 只有真实软键盘贴底遮挡时才进入紧凑态；外接蓝牙键盘 / 浮动键盘打字时保留完整工具栏与 Context Chips。
    private var iOSKeyboardCompact: Bool {
        DuoKeyboardDockPolicy.usesKeyboardCompactDock(
            inputFocused: inputFocused,
            softKeyboardOverlap: softKeyboardOverlap
        )
    }

    private var hasIOSContextChips: Bool {
        viewModel.deviceToolsEnabledForNextSend ||
        viewModel.mcpEnabledForNextSend ||
        (viewModel.deepAgentEnabledForNextSend && viewModel.currentMode == .direct) ||
        (viewModel.deepResearchEnabledForNextSend && viewModel.currentMode == .direct && viewModel.canEnableWebSearch) ||
        viewModel.currentBoundSkill != nil ||
        viewModel.currentPersona != nil ||
        viewModel.currentGitHubRepo != nil
    }

    private var iOSContextChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 7) {
                if viewModel.deviceToolsEnabledForNextSend {
                    contextChip(
                        "设备工具",
                        icon: "wrench.and.screwdriver.fill",
                        tint: Color(red: 0.20, green: 0.60, blue: 0.62)
                    ) {
                        viewModel.deviceToolsEnabledForNextSend = false
                    }
                }
                if viewModel.mcpEnabledForNextSend {
                    contextChip(
                        "MCP",
                        icon: "powerplug.fill",
                        tint: Color(red: 0.26, green: 0.54, blue: 0.80)
                    ) {
                        viewModel.mcpEnabledForNextSend = false
                    }
                }
                if viewModel.deepAgentEnabledForNextSend && viewModel.currentMode == .direct {
                    contextChip(
                        "深入模式",
                        icon: "brain.head.profile",
                        tint: Color(red: 0.52, green: 0.36, blue: 0.86)
                    ) {
                        viewModel.deepAgentEnabledForNextSend = false
                    }
                }
                if viewModel.deepResearchEnabledForNextSend && viewModel.currentMode == .direct
                    && viewModel.canEnableWebSearch {
                    contextChip(
                        "深度研究",
                        icon: "doc.text.magnifyingglass",
                        tint: Color(red: 0.86, green: 0.42, blue: 0.22)
                    ) {
                        viewModel.deepResearchEnabledForNextSend = false
                    }
                }
                if let skill = viewModel.currentBoundSkill {
                    contextChip(
                        "技能：\(skill.name)",
                        icon: "wand.and.stars.inverse",
                        tint: Color(red: 0.48, green: 0.36, blue: 0.90)
                    ) {
                        viewModel.setSelectedSkill(nil)
                    }
                }
                if let persona = viewModel.currentPersona {
                    contextChip(
                        "Persona：\(persona.name)",
                        icon: "theatermasks",
                        tint: PersonaSettingsView.tint
                    ) {
                        viewModel.setSelectedPersona(nil)
                    }
                }
                if let repo = viewModel.currentGitHubRepo {
                    contextChip(
                        "GitHub：\(repoShortName(repo))",
                        icon: "arrow.triangle.branch",
                        tint: .teal
                    ) {
                        viewModel.clearGitHubRepo()
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .accessibilityLabel("当前发送上下文")
    }

    private func contextChip(_ title: String, icon: String, tint: Color, onRemove: @escaping () -> Void) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon)
                .font(.caption2.weight(.bold))
            Text(title)
                .font(.caption.weight(.bold))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: 160, alignment: .leading)
            Button(action: onRemove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(tint.opacity(0.76))
                    #if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    #else
                    .frame(width: 32, height: 34)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(DuoComposerPressStyle())
            .accessibilityLabel("移除 \(title)")
        }
        .foregroundStyle(tint)
        .padding(.leading, 10)
        .padding(.trailing, 3)
        .frame(minHeight: 34)
        .background {
            Capsule(style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [tint.opacity(0.16), tint.opacity(0.09)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                )
        }
        .overlay {
            Capsule(style: .continuous)
                .strokeBorder(tint.opacity(0.28), lineWidth: 1)
        }
        .frame(minHeight: toolButtonHitSize)
        .contentShape(Rectangle())
    }
    #endif

    private func startURLScrape(summarize: Bool) {
        guard let normalized = normalizedWebURLString(from: urlDraft) else {
            pickerError = "请输入有效的 http(s) 网页链接"
            return
        }

        pickerError = nil
        scraping = true // pragma: allowlist secret
        Task {
            let err: String?
            if summarize {
                err = await viewModel.summarizeURL(normalized)
            } else {
                err = await viewModel.attachScrapedURL(normalized)
            }
            await MainActor.run {
                scraping = false
                pickerError = err
            }
        }
    }

    private func normalizedWebURLString(from draft: String) -> String? {
        var text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if !text.contains("://") {
            text = "https://" + text
        }
        guard var components = URLComponents(string: text),
              let scheme = components.scheme?.lowercased(),
              scheme == "http" || scheme == "https",
              let host = components.host,
              !host.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return nil
        }
        components.scheme = scheme
        return components.url?.absoluteString
    }

    private var currentDockMode: DuoDockSurfaceMode {
        #if os(iOS)
        let usesCompactPhone = duoContext.isSimulatedPreview
            ? duoContext.isOuterCompact
            : AdaptiveLayoutPolicy.usesCompactPhoneChrome(
                horizontal: horizontalSizeClass,
                vertical: verticalSizeClass
            )
        return DuoComposerDockMetrics.surfaceMode(
            isIOS: true,
            usesCompactPhoneChrome: usesCompactPhone,
            compactChrome: compactChrome
        )
        #else
        return DuoComposerDockMetrics.surfaceMode(
            isIOS: false,
            usesCompactPhoneChrome: false,
            compactChrome: compactChrome
        )
        #endif
    }

    private var isKeyboardCompactLayout: Bool {
        #if os(iOS)
        return iOSKeyboardCompact
        #else
        return false
        #endif
    }

    private var shellSpacing: CGFloat {
        DuoComposerDockMetrics.shellSpacing(for: currentDockMode, isKeyboardCompact: isKeyboardCompactLayout)
    }

    private var shellHorizontalPadding: CGFloat {
        // 键盘升起时也保持同一左右边距，输入框左右边线继续和模型快捷条、上方卡片对齐。
        DuoComposerDockMetrics.outerHorizontalInset(for: currentDockMode)
    }

    private var shellVerticalPadding: CGFloat {
        DuoComposerDockMetrics.shellVerticalPadding(for: currentDockMode, isKeyboardCompact: isKeyboardCompactLayout)
    }

    private var promptMinHeight: CGFloat {
        DuoComposerDockMetrics.promptMinHeight(for: currentDockMode, isKeyboardCompact: isKeyboardCompactLayout)
    }

    private var promptMaxLines: Int {
        DuoComposerDockMetrics.promptMaxLines(for: currentDockMode, isKeyboardCompact: isKeyboardCompactLayout)
    }

    private var largePromptMaxHeight: CGFloat {
        DuoComposerDockMetrics.largePromptMaxHeight(for: currentDockMode, isKeyboardCompact: isKeyboardCompactLayout)
    }

    private var promptCornerRadius: CGFloat {
        DuoComposerDockMetrics.promptCornerRadius(for: currentDockMode, isKeyboardCompact: isKeyboardCompactLayout)
    }

    private var toolButtonSize: CGFloat {
        DuoComposerDockMetrics.toolButtonVisualSize(for: currentDockMode, isKeyboardCompact: isKeyboardCompactLayout)
    }

    private var toolButtonHitSize: CGFloat {
        DuoComposerDockMetrics.toolButtonHitTarget(for: currentDockMode)
    }

    /// 当前选中的会话是否就是后台正在跑的那个 — 决定停止按钮的行为/显示。
    /// 用户切到别的会话时,这里 = false,按钮回到普通"发送"语义,不会误取消另一会话的请求。
    private var isViewingRunningConv: Bool {
        viewModel.isRunning && viewModel.runningConvID == viewModel.selectedConversationID
    }

    private var sendButton: some View {
        let isRunning = isViewingRunningConv
        let isEnabled = viewModel.canSend || isRunning
        let tint = isRunning ? Color.red : viewModel.currentMode.kownTint
        let secondaryTint = isRunning ? Color(red: 0.88, green: 0.22, blue: 0.24) : viewModel.currentMode.kownSecondaryTint
        let visualSize = sendButtonSize
        let hitSize = sendButtonHitSize
        return Button {
            #if os(iOS)
            UIImpactFeedbackGenerator(style: isRunning ? .medium : .light).impactOccurred()
            #endif
            sendIfCan()
        } label: {
            ZStack {
                if isRunning {
                    Circle()
                        .stroke(Color.red.opacity(stopRingPulsing ? 0.08 : 0.34), lineWidth: stopRingPulsing ? 3.5 : 2)
                        .frame(width: visualSize + 4, height: visualSize + 4)
                        .scaleEffect(stopRingPulsing ? 1.18 : 0.98)
                        .allowsHitTesting(false)
                }
                Circle()
                    .fill(
                        isEnabled
                            ? LinearGradient(
                                colors: [tint, secondaryTint],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                            : LinearGradient(
                                colors: [Color.secondary.opacity(0.22), Color.secondary.opacity(0.14)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                    )
                    .frame(width: visualSize, height: visualSize)
                    .overlay {
                        Circle()
                            .strokeBorder(
                                isEnabled ? Color.white.opacity(0.30) : Color.primary.opacity(0.08),
                                lineWidth: 1
                            )
                    }
                    .shadow(color: isEnabled ? tint.opacity(0.28) : Color.clear, radius: isRunning ? 14 : 10, x: 0, y: 5)
                Image(systemName: isRunning ? "stop.fill" : "arrow.up")
                    .font(.system(size: isRunning ? 13 : 15, weight: .bold))
                    .foregroundStyle(isEnabled ? Color.white : Color.secondary.opacity(0.75))
                    .contentTransition(.symbolEffect(.replace))
            }
            .frame(minWidth: hitSize, minHeight: hitSize)
            .contentShape(Circle())
            .animation(.spring(response: 0.28, dampingFraction: 0.78), value: isRunning)
            .animation(.easeOut(duration: 0.18), value: isEnabled)
        }
        .buttonStyle(DuoComposerPressStyle())
        .keyboardShortcut(.return, modifiers: .command)
        .disabled(!viewModel.canSend && !isRunning)
        .onAppear { syncStopPulseAnimation(running: isRunning) }
        .onChange(of: isRunning) { _, running in
            syncStopPulseAnimation(running: running)
        }
        .help(isRunning ? "停止生成" : (sendBlockedReason ?? "⌘↩ 发送"))
        .accessibilityLabel(isRunning ? "停止生成" : "发送")
        .accessibilityHint(sendBlockedReason ?? "")
        .accessibilityValue(sendBlockedReason ?? "")
    }

    private func syncStopPulseAnimation(running: Bool) {
        if running {
            stopRingPulsing = false
            withAnimation(.easeInOut(duration: 1.05).repeatForever(autoreverses: true)) {
                stopRingPulsing = true
            }
        } else {
            withAnimation(.easeOut(duration: 0.18)) {
                stopRingPulsing = false
            }
        }
    }

    /// 输入非空且本轮没有可用模型时的中文原因;空白输入返回 nil。
    private var sendBlockedReason: String? {
        ComposerSupport.sendBlockedReason(
            promptIsBlank: viewModel.promptIsBlank,
            sendPanelEmpty: viewModel.providersForCurrentSend().panel.isEmpty
        )
    }

    /// 输入栏旁的禁用发送说明,Council / Debate 也能看见,并可跳到设置打开模型。
    /// 窄屏（如 Duo 外屏或分栏窄列）自动改为上下排版，防止文案与「去设置」按钮互相挤压。
    private func sendBlockedBanner(_ reason: String) -> some View {
        #if os(iOS)
        let shouldStack = DuoComposerDockMetrics.stacksSendBlockedBanner(
            rowWidth: toolRowWidth,
            mode: currentDockMode
        )
        #else
        let shouldStack = false
        #endif
        return Group {
            if shouldStack {
                VStack(alignment: .leading, spacing: 8) {
                    sendBlockedMessageRow(reason)
                    if let onOpenSettings {
                        sendBlockedSettingsCTA(fullWidth: true, action: onOpenSettings)
                    }
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .center, spacing: 10) {
                        sendBlockedMessageRow(reason)
                        if let onOpenSettings {
                            sendBlockedSettingsCTA(fullWidth: false, action: onOpenSettings)
                        }
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        sendBlockedMessageRow(reason)
                        if let onOpenSettings {
                            sendBlockedSettingsCTA(fullWidth: true, action: onOpenSettings)
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .background {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.regularMaterial)
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.orange.opacity(0.14), Color.orange.opacity(0.06)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            }
        }
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(Color.orange.opacity(0.28), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(reason)
    }

    private func sendBlockedMessageRow(_ reason: String) -> some View {
        HStack(alignment: .center, spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(.orange)
                .frame(width: 26, height: 26)
                .background(Color.orange.opacity(0.15), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            Text(reason)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityIdentifier("kown.sendBlockedReason")
        }
    }

    private func sendBlockedSettingsCTA(fullWidth: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 11, weight: .bold))
                Text(fullWidth ? "去设置打开模型" : "去设置")
                    .font(.caption.weight(.bold))
                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .frame(maxWidth: fullWidth ? .infinity : nil, minHeight: currentDockMode == .desktop ? 28 : 36)
            .background(
                LinearGradient(
                    colors: [Color.orange, Color(red: 0.90, green: 0.44, blue: 0.14)],
                    startPoint: .topLeading,
                    endPoint: .bottomTrailing
                ),
                in: Capsule()
            )
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.26), lineWidth: 1))
            .frame(minHeight: currentDockMode == .desktop ? 28 : DuoComposerDockMetrics.minimumIOSTapTarget)
            .contentShape(Rectangle())
        }
        .buttonStyle(DuoComposerPressStyle())
        .fixedSize(horizontal: !fullWidth, vertical: true)
        .accessibilityLabel("去设置打开模型")
    }

    private var sendButtonSize: CGFloat {
        DuoComposerDockMetrics.sendButtonVisualSize(for: currentDockMode, isKeyboardCompact: isKeyboardCompactLayout)
    }

    private var sendButtonHitSize: CGFloat {
        DuoComposerDockMetrics.sendButtonHitTarget(for: currentDockMode)
    }

    #if os(iOS)
    /// 工具行当前可用宽度（扣除输入栏外边距与悬浮坞内边距，并遵循内屏舒适最大宽度）。
    private var toolRowWidth: CGFloat {
        DuoComposerDockMetrics.toolRowAvailableWidth(
            shellWidth: measuredShellWidth,
            mode: currentDockMode,
            isKeyboardCompact: isKeyboardCompactLayout
        )
    }

    /// 工具横滑区宽度。首帧还没测到时先不限制，测到后扣掉发送按钮热区和间距。
    private var toolScrollWidth: CGFloat? {
        ComposerToolRowLayout.scrollWidth(rowWidth: toolRowWidth, sendButtonSize: max(sendButtonSize, sendButtonHitSize))
    }

    /// 工具行窄于大约一排完整按钮时，改用紧凑菜单。宽度为 0 表示还没测到，先保持原来的工具排。
    private var usesCompactToolRow: Bool {
        ComposerToolRowLayout.usesCompactTools(rowWidth: toolRowWidth)
    }
    #endif

    private func sendIfCan() {
        if isViewingRunningConv {
            viewModel.cancel()
        } else if viewModel.canSend {
            // 发送前把当前文本记进历史(record 内部会去重相邻重复 + 重置浏览游标)。
            history.record(viewModel.prompt)
            viewModel.send()
        }
    }

    private var systemPromptEditor: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Image(systemName: "text.alignleft")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(Color.teal)
                    .frame(width: 28, height: 28)
                    .background(Color.teal.opacity(0.12), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                Text("SYSTEM PROMPT")
                    .font(.caption.weight(.bold))
                    .tracking(0.5)
                    .foregroundStyle(.secondary)
                Spacer()
                if !viewModel.systemPrompt.isEmpty {
                    Button("清空") { viewModel.systemPrompt = "" }
                        .buttonStyle(.borderless)
                        .font(.caption)
                }
            }

            TextEditor(text: $viewModel.systemPrompt)
                .scrollContentBackground(.hidden)
                .font(.system(.caption, design: .monospaced))
                .frame(minHeight: 60, maxHeight: 130)
                .padding(10)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.platformTextBackground.opacity(0.66))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .strokeBorder(Color.teal.opacity(0.25), lineWidth: 1)
                )

            if viewModel.systemPrompt.isEmpty {
                Text("例如：你是一个严谨的产品顾问，先给结论，再列风险。")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }
        }
        .padding(12)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.teal.opacity(0.18), lineWidth: 1)
        }
    }

    // MARK: - 附件分流(粘贴 / 拖拽共用,跨平台)

    /// 把若干文件 URL 按扩展名分流成附件:图片 → attachImageNormalized(HEIC 转 JPEG、缩略图);
    /// 其它 → attachFile(文本 / PDF)。粘贴 file-url 与拖拽共用。
    func attachFileURLs(_ urls: [URL]) {
        var attached = false
        for url in urls {
            do {
                if Self.pasteImageExtensions.contains(url.pathExtension.lowercased()) {
                    let data = try Data(contentsOf: url)
                    try viewModel.attachImageNormalized(data, name: url.lastPathComponent)
                } else {
                    try viewModel.attachFile(at: url)
                }
                attached = true // pragma: allowlist secret
            } catch {
                pickerError = error.localizedDescription
            }
        }
        if attached { pickerError = nil }
    }

    /// 拖拽/粘贴文件时按扩展名识别图片(走缩略图路径)。
    static let pasteImageExtensions: Set<String> =
        ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tiff", "tif"]

    /// `.onDrop` 处理:从 NSItemProvider 取 file URL,分流到 attachFileURLs。
    func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        var handled = false
        for p in providers where p.canLoadObject(ofClass: URL.self) {
            handled = true // pragma: allowlist secret
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                guard let url, url.isFileURL else { return }
                Task { @MainActor in attachFileURLs([url]) }
            }
        }
        return handled
    }

    // MARK: - 文件/图片选择 (macOS only — iOS 移除附件入口)

    #if os(macOS)
    private func pickFile()  { showFileImporter = true } // pragma: allowlist secret
    private func pickImage() { showImageImporter = true } // pragma: allowlist secret

    /// 从 NSPasteboard 拿图片/文件塞进 attachments — 触发条件:用户在输入框聚焦 ⌘V。
    /// 优先位图数据(截图 / 浏览器复制图片):PNG → TIFF→PNG;
    /// 再退到文件引用(从 Finder 复制的图片/文件):按扩展名分流成图片或文件附件。
    private func handlePasteImage() {
        let pb = NSPasteboard.general
        // 1) 剪贴板里就是位图字节(截图 / 浏览器「复制图片」)。
        if let pngData = pb.data(forType: .png),
           (try? viewModel.attachImageData(pngData, name: pastedName(ext: "png"), mime: "image/png")) != nil {
            pickerError = nil
            return
        }
        if let tiff = pb.data(forType: .tiff),
           let bitmap = NSBitmapImageRep(data: tiff),
           let png = bitmap.representation(using: .png, properties: [:]),
           (try? viewModel.attachImageData(png, name: pastedName(ext: "png"), mime: "image/png")) != nil {
            pickerError = nil
            return
        }
        // 2) 剪贴板里是文件引用(从 Finder 复制了图片/文件)。
        if let urls = pb.readObjects(forClasses: [NSURL.self],
                                     options: [.urlReadingFileURLsOnly: true]) as? [URL], // pragma: allowlist secret
           !urls.isEmpty {
            attachFileURLs(urls)
            return
        }
        // 真没图片/文件就给个兜底提示(普通文本粘贴不会进到这里)。
        pickerError = "剪贴板里没有可识别的图片或文件"
    }

    /// 装/卸 ⌘V 本地监听:聚焦输入框时,⌘V 且剪贴板含图片字节或 file-url → 自己处理并吞掉事件
    /// (返回 nil),抢在字段编辑器把 file-url 当文本贴进来之前。普通文本 → 放行,正常粘贴。
    private func installPasteMonitor() {
        guard pasteMonitor == nil else { return }
        pasteMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard inputFocused,
                  event.modifierFlags.intersection(.deviceIndependentFlagsMask) == .command,
                  event.charactersIgnoringModifiers?.lowercased() == "v" else { return event }
            let pb = NSPasteboard.general
            let hasImage = pb.data(forType: .png) != nil || pb.data(forType: .tiff) != nil
            let hasFileURL = ((pb.readObjects(forClasses: [NSURL.self],
                              options: [.urlReadingFileURLsOnly: true]) as? [URL])?.isEmpty == false) // pragma: allowlist secret
            guard hasImage || hasFileURL else { return event }  // 纯文本等 → 放行
            handlePasteImage()
            return nil  // 吞掉,字段编辑器不再把路径当文本贴
        }
    }

    private func removePasteMonitor() {
        if let m = pasteMonitor { NSEvent.removeMonitor(m); pasteMonitor = nil }
    }

    private func pastedName(ext: String) -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyyMMdd-HHmmss"
        return "Pasted-\(f.string(from: Date())).\(ext)"
    }
    #endif

    private func repoShortName(_ repo: String) -> String {
        if let leaf = repo.split(separator: "/", omittingEmptySubsequences: true).last, !leaf.isEmpty { // pragma: allowlist secret
            return String(leaf)
        }
        return repo
    }

    private func abbreviatedMiddle(_ value: String, maxCharacters: Int) -> String {
        guard value.count > maxCharacters, maxCharacters > 12 else { return value }
        let headCount = max(6, (maxCharacters - 1) / 2)
        let tailCount = max(6, maxCharacters - headCount - 1)
        return "\(value.prefix(headCount))…\(value.suffix(tailCount))"
    }
}

// MARK: - 拇指按压动效样式

/// 输入坞工具与发送按钮统一的按压微缩反馈样式，提供明确的触觉与视觉确认。
private struct DuoComposerPressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.92 : 1.0)
            .opacity(configuration.isPressed ? 0.84 : 1.0)
            .animation(.spring(response: 0.20, dampingFraction: 0.72), value: configuration.isPressed)
    }
}

// MARK: - 附件缩略图

/// 后台 ImageIO 流式降采样解码器：将大图按目标像素边长直接生成缩略 CGImage，避免主线程全尺寸解码导致打字掉帧。
enum AttachmentThumbnailDecoder {
    /// 默认缩略图降采样最大像素边长（3x 屏下对应 48pt，足够覆盖 30–36pt 附件缩略图且极大降低内存与解码耗时）。
    static let defaultMaxPixelSize: Int = 144

    nonisolated static func downsampleCGImage(
        from data: Data,
        maxPixelSize: Int = defaultMaxPixelSize
    ) -> CGImage? {
        let clampedMax = max(16, maxPixelSize)
        let sourceOptions: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
            return nil
        }
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: clampedMax
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary)
    }

    nonisolated static func downsampleCGImage(
        fromBase64 base64: String,
        maxPixelSize: Int = defaultMaxPixelSize
    ) -> CGImage? {
        guard let data = Data(base64Encoded: base64) else { return nil }
        return downsampleCGImage(from: data, maxPixelSize: maxPixelSize)
    }

    @MainActor
    static func makeSwiftUIImage(from cgImage: CGImage) -> Image {
        #if os(macOS)
        let nsImage = NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
        return Image(nsImage: nsImage)
        #else
        return Image(uiImage: UIImage(cgImage: cgImage))
        #endif
    }
}

/// 输入区图片附件的缩略图。
/// base64 在后台 `Task.detached` 中使用 `CGImageSourceCreateThumbnailAtIndex` 降采样解码一次并缓存，避免主线程解码大图卡顿。
private struct AttachmentImageThumb: View {
    let payload: Attachment.ImagePayload
    var side: CGFloat = 30

    @State private var image: Image?

    var body: some View {
        Group {
            if let image {
                image.resizable().aspectRatio(contentMode: .fill)
            } else {
                // 解码完成前的占位(也兜底解码失败)。
                Rectangle()
                    .fill(Color.purple.opacity(0.12))
                    .overlay {
                        Image(systemName: "photo")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.purple)
                    }
            }
        }
        .frame(width: side, height: side)
        .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 9, style: .continuous)
                .strokeBorder(Color.white.opacity(0.24), lineWidth: 1)
        }
        .shadow(color: Color.purple.opacity(0.14), radius: 3, x: 0, y: 1)
        .task(id: payload.id) {
            guard image == nil else { return }
            let base64 = payload.base64
            let targetPixels = max(
                AttachmentThumbnailDecoder.defaultMaxPixelSize,
                Int((side * 3).rounded(.up))
            )
            let cgImage = await Task.detached(priority: .userInitiated) {
                AttachmentThumbnailDecoder.downsampleCGImage(fromBase64: base64, maxPixelSize: targetPixels)
            }.value
            guard !Task.isCancelled, let cgImage else { return }
            image = AttachmentThumbnailDecoder.makeSwiftUIImage(from: cgImage)
        }
    }
}

// MARK: - Prompt Enhancer Sheet

private struct PromptEnhancerSheet: View {
    @Bindable var viewModel: AppViewModel
    @Binding var isPresented: Bool
    /// 只看横向 size class 与实测宽度:Duo 外屏及窄分栏上下对比，内屏宽窗及桌面左右对照。
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @State private var measuredWidth: CGFloat = 0

    private var stacksColumns: Bool {
        DuoComposerDockMetrics.stacksPromptEnhancerColumns(
            isCompactHorizontal: horizontalSizeClass == .compact,
            availableWidth: measuredWidth
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if stacksColumns {
                VStack(alignment: .leading, spacing: 10) {
                    column(title: "原问题", text: viewModel.enhancerOriginal ?? "", accent: .secondary)
                    column(title: "改写后", text: viewModel.enhancerOutput,
                           accent: .purple,
                           streaming: viewModel.enhancerRunning,
                           error: viewModel.enhancerError)
                }
                .padding(12)
            } else {
                HStack(alignment: .top, spacing: 12) {
                    column(title: "原问题", text: viewModel.enhancerOriginal ?? "", accent: .secondary)
                    column(title: "改写后", text: viewModel.enhancerOutput,
                           accent: .purple,
                           streaming: viewModel.enhancerRunning,
                           error: viewModel.enhancerError)
                }
                .padding(14)
            }
            Divider()
            footer
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            measuredWidth = width
        }
        #if os(iOS)
        // iOS sheet 吃满当前可用尺寸,避免再受桌面 minWidth 约束。
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        #endif
    }

    private var header: some View {
        HStack(spacing: 8) {
            Image(systemName: "wand.and.stars")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(.purple)
                .frame(width: 28, height: 28)
                .background(Color.purple.opacity(0.14), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            VStack(alignment: .leading, spacing: 1) {
                Text("Prompt Enhancer")
                    .font(.headline)
                    .lineLimit(1)
                if let p = viewModel.enhancerProvider {
                    Text(p.displayName)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            Spacer(minLength: 8)
            if viewModel.enhancerRunning {
                ProgressView().controlSize(.small)
            } else if let summary = ComposerSupport.promptComparisonSummary(
                original: viewModel.enhancerOriginal ?? "",
                improved: viewModel.enhancerOutput
            ) {
                Text(summary)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(.purple)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(Color.purple.opacity(0.12), in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private func column(title: String, text: String, accent: Color, streaming: Bool = false, error: String? = nil) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accent)
                Spacer()
                let charCount = text.trimmingCharacters(in: .whitespacesAndNewlines).count
                if charCount > 0 {
                    Text("\(charCount) 字")
                        .font(.caption2.weight(.semibold))
                        .monospacedDigit()
                        .foregroundStyle(.tertiary)
                }
            }
            ScrollView {
                if let error {
                    Label(error, systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.red)
                        .font(.callout)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else {
                    Text(text.isEmpty && streaming ? "正在改写…" : text)
                        .font(.callout)
                        .foregroundStyle(text.isEmpty && streaming ? .secondary : .primary)
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.platformTextBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(accent.opacity(accent == .purple ? 0.24 : 0.12), lineWidth: 1)
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            Button("取消") {
                viewModel.cancelEnhancer()
                isPresented = false
            }
            .keyboardShortcut(.escape, modifiers: [])
            #if os(iOS)
            .frame(minHeight: DuoComposerDockMetrics.minimumIOSTapTarget)
            #endif
            Spacer()
            if viewModel.enhancerRunning {
                Button("停止") { viewModel.cancelEnhancer() }
                    #if os(iOS)
                    .frame(minHeight: DuoComposerDockMetrics.minimumIOSTapTarget)
                    #endif
            }
            Button("用这个改写") {
                viewModel.acceptEnhancedPrompt()
                isPresented = false
            }
            .keyboardShortcut(.return, modifiers: .command)
            .buttonStyle(.borderedProminent)
            .tint(.purple)
            #if os(iOS)
            .controlSize(.regular)
            #endif
            .disabled(viewModel.enhancerOutput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || viewModel.enhancerRunning)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}
