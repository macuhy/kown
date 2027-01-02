import SwiftUI

// MARK: - 提词器纯值状态机与 iPhone Duo 双屏折痕布局策略（可直接单测）

/// 短视频工坊两大主工作态：分镜表编辑态 ⇄ 全屏高对比滚动提词态。
enum ShortVideoWorkbenchMode: String, CaseIterable, Identifiable, Hashable, Sendable {
    case storyboard
    case teleprompter

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .storyboard:   return "分镜脚本"
        case .teleprompter: return "滚动提词"
        }
    }

    var symbol: String {
        switch self {
        case .storyboard:   return "tablecells"
        case .teleprompter: return "text.viewfinder"
        }
    }
}

/// 高对比度提词器视觉主题。
enum TeleprompterTheme: String, Codable, CaseIterable, Identifiable, Hashable, Sendable {
    case pureBlackGold
    case pureBlackGreen
    case studioDarkSlate

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .pureBlackGold:   return "纯黑金带"
        case .pureBlackGreen:  return "护眼亮绿"
        case .studioDarkSlate: return "演播暗灰"
        }
    }

    var backgroundColor: Color {
        switch self {
        case .pureBlackGold, .pureBlackGreen:
            return Color.black
        case .studioDarkSlate:
            return Color(red: 0.07, green: 0.08, blue: 0.11)
        }
    }

    var activeTextColor: Color {
        switch self {
        case .pureBlackGold:   return Color.white
        case .pureBlackGreen:  return Color(red: 0.65, green: 0.99, blue: 0.72)
        case .studioDarkSlate: return Color(red: 0.96, green: 0.97, blue: 1.0)
        }
    }

    var focusAccentColor: Color {
        switch self {
        case .pureBlackGold:   return Color(red: 1.0, green: 0.78, blue: 0.24)
        case .pureBlackGreen:  return Color(red: 0.22, green: 0.88, blue: 0.50)
        case .studioDarkSlate: return Color(red: 0.34, green: 0.68, blue: 1.0)
        }
    }
}

/// 提词器分段高度与滚速同步引擎（纯函数，可直接单测）：
/// 按每条分镜的实际测量高度（未测量时按等效中文视觉宽度与字号精确估算）做分段线性插值，
/// 彻底消除长短分镜混排时的滚动漂移，让当前正在念的句子始终稳停在黄金视线聚焦带内。
enum TeleprompterScrollEngine {
    /// 当几何高度尚未回传时的保底高度估算（精确考虑每条分镜台词实际长度与行距）。
    static func estimatedShotHeight(
        shot: ShortVideoShot,
        fontSize: CGFloat,
        containerWidth: CGFloat
    ) -> CGFloat {
        let usableWidth = max(180, containerWidth - 52)
        let charsPerLine = max(5.0, Double(usableWidth / max(18, fontSize * 1.04)))
        let visualChars = max(1.0, SpeechDurationEstimator.visualChineseWidth(of: shot.spokenLine))
        let estimatedLines = max(1, Int(ceil(visualChars / charsPerLine)))
        let lineHeight = fontSize * 1.25 + max(8, fontSize * 0.25)
        let badgeHeaderHeight: CGFloat = 24
        return badgeHeaderHeight + CGFloat(estimatedLines) * lineHeight
    }

    /// 计算当前播放时刻 `elapsedSeconds` 对应的滚动容器 `offsetY`，使活跃句精准落入 `focusAnchorY`。
    static func scrollOffsetY(
        shots: [ShortVideoShot],
        measuredHeights: [Int: CGFloat],
        elapsedSeconds: Double,
        fontSize: CGFloat,
        containerWidth: CGFloat,
        focusAnchorY: CGFloat,
        shotSpacing: CGFloat = 26
    ) -> CGFloat {
        guard !shots.isEmpty else { return focusAnchorY }

        var blockHeights: [CGFloat] = []
        blockHeights.reserveCapacity(shots.count)
        var cumulativeTops: [CGFloat] = []
        cumulativeTops.reserveCapacity(shots.count)

        var cursorY: CGFloat = 0
        for (idx, shot) in shots.enumerated() {
            let h = measuredHeights[idx]
                ?? estimatedShotHeight(shot: shot, fontSize: fontSize, containerWidth: containerWidth)
            cumulativeTops.append(cursorY)
            blockHeights.append(max(32, h))
            cursorY += max(32, h) + shotSpacing
        }

        let t = max(0, elapsedSeconds)
        // 找到当前时间所处的分镜或停顿气口区间
        var activeIdx = shots.count - 1
        var intraFraction: CGFloat = 1.0
        for (idx, shot) in shots.enumerated() {
            if t <= shot.startSeconds {
                activeIdx = idx
                intraFraction = 0
                break
            } else if t <= shot.endSeconds {
                activeIdx = idx
                let span = max(0.05, shot.endSeconds - shot.startSeconds)
                intraFraction = CGFloat(min(1.0, max(0.0, (t - shot.startSeconds) / span)))
                break
            } else if idx + 1 < shots.count && t < shots[idx + 1].startSeconds {
                // 处于两镜之间的自然气口停顿：平滑过渡到下一镜开头（取 0.85 处停顿缓冲）
                activeIdx = idx
                let gap = max(0.05, shots[idx + 1].startSeconds - shot.endSeconds)
                let gapProgress = CGFloat(min(1.0, max(0.0, (t - shot.endSeconds) / gap)))
                let yFrom = cumulativeTops[idx] + blockHeights[idx] * 0.82
                let yTo = cumulativeTops[idx + 1]
                let interpolated = yFrom + (yTo - yFrom) * gapProgress
                return focusAnchorY - interpolated
            }
        }

        // 在当前分镜内部按 0...0.82 的有效行区平滑推进，留出尾部视觉缓冲
        let shotScrollSpan = max(0, blockHeights[activeIdx] - fontSize * 1.4)
        let targetY = cumulativeTops[activeIdx] + shotScrollSpan * intraFraction
        return focusAnchorY - targetY
    }
}

/// 专业提词器参数配置（无级 WPM 滚速、大字号、水平镜像翻转、黄金视线聚焦带）。
struct TeleprompterSettings: Codable, Equatable, Hashable, Sendable {
    static let wpmRange: ClosedRange<Double> = 100...340
    static let fontSizeRange: ClosedRange<CGFloat> = 24...68
    static let focusBandRange: ClosedRange<Double> = 0.18...0.45

    /// 无级滚词语速（中文 CPM / 统一 WPM）。
    var wpm: Double
    /// 提词大字号（pt）。
    var fontSize: CGFloat
    /// 光学提词器分光镜水平镜像翻转模式（左右镜像 `scaleEffect(x: -1, y: 1)`）。
    var isMirroredHorizontally: Bool
    /// 黄金视线聚焦带垂直比例位置（默认 0.24，贴近屏幕顶部前置镜头减少视线偏移）。
    var focusBandRatio: Double
    /// 倒计时开拍秒数（0 / 3 / 5）。
    var countdownSeconds: Int
    /// 高对比度配色主题。
    var theme: TeleprompterTheme

    init(
        wpm: Double = 220,
        fontSize: CGFloat = 40,
        isMirroredHorizontally: Bool = false,
        focusBandRatio: Double = 0.24,
        countdownSeconds: Int = 3,
        theme: TeleprompterTheme = .pureBlackGold
    ) {
        self.wpm = Self.clampWPM(wpm)
        self.fontSize = Self.clampFontSize(fontSize)
        self.isMirroredHorizontally = isMirroredHorizontally
        self.focusBandRatio = Self.clampFocusRatio(focusBandRatio)
        self.countdownSeconds = max(0, min(5, countdownSeconds))
        self.theme = theme
    }

    /// 水平镜像缩放因子：开启光学镜像时为 `-1.0`，否则 `1.0`。
    var horizontalScaleX: CGFloat {
        isMirroredHorizontally ? -1.0 : 1.0
    }

    mutating func adjustWPM(by delta: Double) {
        wpm = Self.clampWPM(wpm + delta)
    }

    mutating func adjustFontSize(by delta: CGFloat) {
        fontSize = Self.clampFontSize(fontSize + delta)
    }

    static func clampWPM(_ value: Double) -> Double {
        guard value.isFinite else { return 220 }
        return min(wpmRange.upperBound, max(wpmRange.lowerBound, value))
    }

    static func clampFontSize(_ value: CGFloat) -> CGFloat {
        guard value.isFinite else { return 40 }
        return min(fontSizeRange.upperBound, max(fontSizeRange.lowerBound, value))
    }

    static func clampFocusRatio(_ value: Double) -> Double {
        guard value.isFinite else { return 0.24 }
        return min(focusBandRange.upperBound, max(focusBandRange.lowerBound, value))
    }
}

/// iPhone Duo 7.6" 内屏近镜头录制双屏布局度量与判定器（纯函数，可直接单测）。
struct TeleprompterDuoLayout: Equatable, Sendable {
    /// 中央折痕安全留白高度，严格对齐 `iPhoneDuoSpec.innerHingeSafeGutter` (24pt)。
    static let creaseSafeHeight: CGFloat = iPhoneDuoSpec.innerHingeSafeGutter
    /// 下半屏超大盲操主启停按钮最小边长（76pt，确保不看屏幕也能一指盲按）。
    static let blindPrimaryControlHeight: CGFloat = 76
    /// 下半屏盲操调速 / 跳句按钮最小高度（56pt，大于标准 44pt 触控热区）。
    static let blindSecondaryControlHeight: CGFloat = max(56, iPhoneDuoChromeMetrics.minimumTouchTarget)

    /// 是否启用「上半屏近前置镜头滚词 + 24pt 折痕留白 + 下半屏超大盲操控制台」双屏录制布局。
    let usesNearCameraSplit: Bool
    /// 上半屏滚词视口分配高度（pt）。
    let upperTeleprompterHeight: CGFloat
    /// 中央折痕安全留白高度（启用双屏时严格为 24pt，否则 0）。
    let creaseHeight: CGFloat
    /// 下半屏盲操控制台分配高度（pt）。
    let lowerConsoleHeight: CGFloat
    /// 7.6" 内屏纵向折痕（左右分屏）态自动退回全屏提词，并提示「旋转机身半折即可启用近镜头双屏提词」。
    let showsRotateForSplitHint: Bool

    /// 纵向折痕态的引导文案。
    static let rotateForSplitHintText = "旋转机身半折即可启用近镜头双屏提词"
    /// 上半屏滚词区最小高度（保证至少 3 行大字）。
    static let minimumUpperHeight: CGFloat = 160
    /// 下半屏盲操控制台最小高度。
    static let minimumLowerHeight: CGFloat = 120
    /// 无物理折痕（手动强制双屏）时的上半屏比例。
    static let forcedSplitUpperRatio: CGFloat = 0.54

    init(
        usesNearCameraSplit: Bool,
        upperTeleprompterHeight: CGFloat,
        creaseHeight: CGFloat,
        lowerConsoleHeight: CGFloat,
        showsRotateForSplitHint: Bool = false
    ) {
        self.usesNearCameraSplit = usesNearCameraSplit
        self.upperTeleprompterHeight = upperTeleprompterHeight
        self.creaseHeight = creaseHeight
        self.lowerConsoleHeight = lowerConsoleHeight
        self.showsRotateForSplitHint = showsRotateForSplitHint
    }

    /// 根据当前 `iPhoneDuoLayoutContext` 与容器尺寸解算近镜头双屏布局。
    /// - 仅在 7.6" 内屏横向折痕态（上下半折桌面支架，窗口竖长 `height > width`）自动启用，或用户显式开启双屏；
    /// - 纵向折痕（左右分屏）态自动采用全屏提词并给出旋转引导；
    /// - 提供 `containerOriginInWindow` 与 `windowMidline`（窗口 `.global` 坐标）时，24pt 折痕带中心精确对齐物理中线，
    ///   不再写死局部 54% / 46%，避免最后一行台词掉进弯折处。
    static func resolve(
        context: iPhoneDuoLayoutContext,
        containerSize: CGSize,
        forceDuoSplit: Bool = false,
        containerOriginInWindow: CGFloat? = nil,
        windowMidline: CGFloat? = nil
    ) -> TeleprompterDuoLayout {
        let safeHeight = containerSize.height.isFinite && containerSize.height > 0
            ? containerSize.height
            : max(600, context.containerSize.height)
        let windowSize = context.containerSize.width > 0 && context.containerSize.height > 0
            ? context.containerSize
            : containerSize
        let axis = DuoInterpreterSessionState.resolveSplitAxis(posture: context.posture, containerSize: windowSize)
        let hasPhysicalHorizontalCrease = context.isInnerUnfolded && axis == .horizontalCrease
        let shouldSplit = hasPhysicalHorizontalCrease || forceDuoSplit

        guard shouldSplit else {
            return TeleprompterDuoLayout(
                usesNearCameraSplit: false,
                upperTeleprompterHeight: safeHeight,
                creaseHeight: 0,
                lowerConsoleHeight: 0,
                showsRotateForSplitHint: context.isInnerUnfolded && axis == .verticalCrease
            )
        }

        let crease = creaseSafeHeight
        let usable = max(240, safeHeight - crease)
        var upper: CGFloat
        if hasPhysicalHorizontalCrease {
            // 物理折痕：以窗口真实中线为准；缺失全局度量时退回容器局部中线。
            var center = safeHeight / 2
            if let origin = containerOriginInWindow, let midline = windowMidline,
               origin.isFinite, midline.isFinite {
                center = midline - origin
            }
            upper = (center - crease / 2).rounded()
        } else {
            upper = (usable * forcedSplitUpperRatio).rounded()
        }
        let upperCap = max(minimumUpperHeight, usable - minimumLowerHeight)
        upper = min(max(upper, minimumUpperHeight), upperCap)
        let lower = max(minimumLowerHeight, usable - upper)
        return TeleprompterDuoLayout(
            usesNearCameraSplit: true,
            upperTeleprompterHeight: upper,
            creaseHeight: crease,
            lowerConsoleHeight: lower
        )
    }
}

/// 盲拍防误触「返回分镜」二次确认：录制滚词 / 倒计时期间第一次点击仅武装，
/// `confirmWindow` 秒内再点一次才真正退出，防止盲拍误碰中断录制。
struct TeleprompterExitConfirmation: Equatable, Sendable {
    static let confirmWindow: TimeInterval = 3

    private(set) var armedAt: Date?

    init(armedAt: Date? = nil) {
        self.armedAt = armedAt
    }

    func isArmed(at now: Date = Date()) -> Bool {
        guard let armedAt else { return false }
        let elapsed = now.timeIntervalSince(armedAt)
        return elapsed >= 0 && elapsed <= Self.confirmWindow
    }

    /// 登记一次「返回分镜」点击，返回 `true` 表示应立即退出。
    mutating func registerExitTap(isRecordingActive: Bool, now: Date = Date()) -> Bool {
        guard isRecordingActive else {
            armedAt = nil
            return true
        }
        if isArmed(at: now) {
            armedAt = nil
            return true
        }
        armedAt = now
        return false
    }

    mutating func disarm() {
        armedAt = nil
    }
}

/// 提词器时间轴播放与跳句状态机（纯值类型，可直接单测）。
struct TeleprompterPlaybackState: Equatable, Sendable {
    var isPlaying: Bool = false
    /// 当前已播放的时间轴位置（秒）。
    var elapsedSeconds: TimeInterval = 0
    /// 倒计时剩余秒数（0 表示未处于倒计时）。
    var countdownRemaining: Int = 0

    /// 按当前经过时间定位处于哪一条分镜索引（0-based）。
    func activeShotIndex(in shots: [ShortVideoShot]) -> Int {
        guard !shots.isEmpty else { return 0 }
        for (idx, shot) in shots.enumerated() {
            if elapsedSeconds <= shot.endSeconds {
                return idx
            }
        }
        return shots.count - 1
    }

    /// 计算全片进度（0.0 ~ 1.0）。
    func progress(totalDuration: TimeInterval) -> Double {
        guard totalDuration > 0 else { return 0 }
        return min(1.0, max(0.0, elapsedSeconds / totalDuration))
    }

    /// 计算剩余时长（秒）。
    func remainingSeconds(totalDuration: TimeInterval) -> TimeInterval {
        max(0, totalDuration - elapsedSeconds)
    }

    /// 推进一步实时播放时间（按提词器当前 WPM 相对工程基准语速的倍率精确联动滚速）。
    mutating func advance(
        deltaSeconds: TimeInterval,
        projectPaceWPM: Double,
        teleprompterWPM: Double,
        totalDuration: TimeInterval
    ) {
        guard isPlaying, deltaSeconds > 0, totalDuration > 0 else { return }
        let baseWPM = max(100, projectPaceWPM)
        let speedMultiplier = max(0.4, min(2.5, teleprompterWPM / baseWPM))
        let next = elapsedSeconds + deltaSeconds * speedMultiplier
        if next >= totalDuration {
            elapsedSeconds = totalDuration
            isPlaying = false
        } else {
            elapsedSeconds = SpeechDurationEstimator.roundToMilliseconds(next)
        }
    }

    /// 跳到指定分镜开头（0-based）。
    mutating func jumpToShot(at index: Int, in shots: [ShortVideoShot]) {
        guard !shots.isEmpty else { return }
        let safeIdx = min(shots.count - 1, max(0, index))
        elapsedSeconds = shots[safeIdx].startSeconds
    }

    /// 跳至上一镜（若当前已播超过本镜 1.2 秒则先回到本镜开头）。
    mutating func jumpToPreviousShot(in shots: [ShortVideoShot]) {
        guard !shots.isEmpty else { return }
        let current = activeShotIndex(in: shots)
        if elapsedSeconds - shots[current].startSeconds > 1.2 {
            elapsedSeconds = shots[current].startSeconds
        } else {
            jumpToShot(at: max(0, current - 1), in: shots)
        }
    }

    /// 跳至下一镜。
    mutating func jumpToNextShot(in shots: [ShortVideoShot]) {
        guard !shots.isEmpty else { return }
        let current = activeShotIndex(in: shots)
        jumpToShot(at: min(shots.count - 1, current + 1), in: shots)
    }

    mutating func reset() {
        isPlaying = false
        countdownRemaining = 0
        elapsedSeconds = 0
    }
}

// MARK: - 短视频分镜脚本与 Duo 双屏提词器主视图（严格 AnyView 浅栈安全）

/// 短视频分镜脚本工坊与专业滚动提词器：
/// - 支持分镜表编辑态 ⇄ 全屏高对比滚动提词态一键切换；
/// - 提词器提供无级 WPM 滚速、大字号调节、光学分光镜水平镜像翻转与黄金视线聚焦带；
/// - 针对 iPhone Duo 7.6" 内屏自动启用「上半屏近前置镜头大字滚词 + 24pt 折痕留白 + 下半屏超大盲操控制台」；
/// - 严守 iOS 1MB 主线程栈安全红线：单个连续修饰符链不超过 5 层，子视图边界统一以 `kownEraseToAnyView()` 截断。
struct ShortVideoTeleprompterView: View {
    @State private var project: ShortVideoScriptProject
    private let sourceInput: ShortVideoSourceInput?
    private let onClose: (() -> Void)?

    @State private var workbenchMode: ShortVideoWorkbenchMode = .storyboard
    @State private var settings: TeleprompterSettings
    @State private var playback = TeleprompterPlaybackState()
    @State private var forceDuoNearCameraSplit = false
    @State private var exitConfirmation = TeleprompterExitConfirmation()

    // 流式大模型精编状态
    @State private var isRefining = false
    @State private var streamingPreviewText = ""
    @State private var statusBanner: String?
    @State private var errorBanner: String?
    @State private var showSubtitlePreview = false
    @State private var showPublishPack = false

    // 提词器滚动帧时间锚点、分镜真实高度缓存与倒计时任务
    @State private var lastTickDate: Date?
    @State private var measuredShotHeights: [Int: CGFloat] = [:]
    @State private var countdownTask: Task<Void, Never>?
    @State private var refineTask: Task<Void, Never>?

    @Environment(\.duoLayoutContext) private var duoContext
    @Environment(\.duoViewportMetrics) private var viewportMetrics
    @Environment(\.socialWorkshopChromeHost) private var chromeHost
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dismiss) private var dismiss

    @State private var storyboardFrameInGlobal: CGRect = .zero
    @State private var shareAnchor = DuoShareAnchorBox()

    private let accentTint = Color(red: 0.93, green: 0.42, blue: 0.24)

    init(
        project: ShortVideoScriptProject,
        sourceInput: ShortVideoSourceInput? = nil,
        initialMode: ShortVideoWorkbenchMode = .storyboard,
        onClose: (() -> Void)? = nil
    ) {
        _project = State(initialValue: project)
        self.sourceInput = sourceInput
        _workbenchMode = State(initialValue: initialMode)
        _settings = State(initialValue: TeleprompterSettings(wpm: project.pace.unifiedWPM))
        self.onClose = onClose
    }

    init(
        turn: Turn,
        mode: ConversationMode = .council,
        template: ShortVideoTemplate = .tips45s,
        platform: ShortVideoPlatform? = nil,
        onClose: (() -> Void)? = nil
    ) {
        let source = ShortVideoSourceInput.from(turn: turn, mode: mode)
        let generated = ShortVideoScriptService.generateInstant(
            from: source,
            template: template,
            platform: platform
        )
        self.init(project: generated, sourceInput: source, onClose: onClose)
    }

    private func closeWorkshop() {
        cleanupTasks()
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    var body: some View {
        let base = rootContainer
            .onDisappear {
                cleanupTasks()
                DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.teleprompterToken)
            }
            .onChange(of: playback.isPlaying) { _, playing in
                // 滚词期间保持亮屏，暂停 / 退出时恢复系统自动锁屏。
                if playing {
                    DuoScreenAwakeGuard.acquire(DuoScreenAwakeGuard.teleprompterToken)
                } else {
                    DuoScreenAwakeGuard.release(DuoScreenAwakeGuard.teleprompterToken)
                }
            }
            .kownEraseToAnyView()

        #if os(macOS)
        return base
            .frame(
                minWidth: SocialStudioSheetChromeSpec.macWorkshopMinSize.width,
                idealWidth: SocialStudioSheetChromeSpec.macWorkshopIdealSize.width,
                minHeight: SocialStudioSheetChromeSpec.macWorkshopMinSize.height,
                idealHeight: SocialStudioSheetChromeSpec.macWorkshopIdealSize.height
            )
            .kownEraseToAnyView()
        #else
        return base
        #endif
    }

    private var rootContainer: AnyView {
        Group {
            if workbenchMode == .teleprompter {
                teleprompterStage
            } else {
                storyboardWorkspace
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(
            workbenchMode == .teleprompter ? settings.theme.backgroundColor : Color.platformWindowBackground,
            ignoresSafeAreaEdges: .all
        )
        .kownEraseToAnyView()
    }

    // MARK: - 1. 分镜表编辑态（Storyboard Workspace）

    private var storyboardWorkspace: AnyView {
        VStack(spacing: 0) {
            storyboardTopBar
            Divider()
            storyboardScrollBody
        }
        .kownEraseToAnyView()
    }

    private var storyboardTopBar: AnyView {
        VStack(spacing: 8) {
            topPrimaryRow
            topControlsStrip
            if let statusBanner, !statusBanner.isEmpty {
                bannerPill(text: statusBanner, tint: Color.green, isError: false)
            }
            if let errorBanner, !errorBanner.isEmpty {
                bannerPill(text: errorBanner, tint: Color.red, isError: true)
            }
        }
        .padding(.horizontal, duoContext.contentHorizontalInset)
        .padding(.vertical, 10)
        .background(Color.platformControlBackground.opacity(0.45))
        .kownEraseToAnyView()
    }

    private var topPrimaryRow: AnyView {
        HStack(spacing: 8) {
            modeSwitcherControl
            Spacer(minLength: 4)
            durationBudgetBadge
            if !chromeHost.isEmbedded {
                closeButton(action: closeWorkshop)
            }
        }
        .kownEraseToAnyView()
    }

    private var modeSwitcherControl: AnyView {
        HStack(spacing: 4) {
            ForEach(ShortVideoWorkbenchMode.allCases) { mode in
                modeSegmentButton(mode)
            }
        }
        .padding(3)
        .background(Color.primary.opacity(0.06), in: Capsule())
        .kownEraseToAnyView()
    }

    private func modeSegmentButton(_ mode: ShortVideoWorkbenchMode) -> AnyView {
        let active = workbenchMode == mode
        let label = Label(mode.displayName, systemImage: mode.symbol)
            .font(.caption.weight(.semibold))
            .lineLimit(1)
            .foregroundStyle(active ? Color.white : Color.primary)
            .padding(.horizontal, duoContext.isOuterCompact ? 9 : 12)
            .padding(.vertical, 7)
            .kownEraseToAnyView()

        let bg = active ? accentTint : Color.clear
        return Button {
            if mode == .teleprompter {
                settings.wpm = project.pace.unifiedWPM
            } else {
                stopPlayback()
            }
            workbenchMode = mode
        } label: {
            label
                .background(bg, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var durationBudgetBadge: AnyView {
        let inBudget = project.isWithinTemplateBudget
        let tint: Color = inBudget ? Color.green : Color.orange
        let text = "\(project.formattedTotalSecondsShort) / \(project.template.shortBadge)"
        return HStack(spacing: 5) {
            Image(systemName: inBudget ? "checkmark.circle.fill" : "clock.badge.exclamationmark")
                .font(.caption2.weight(.bold))
                .foregroundStyle(tint)
            Text(text)
                .font(.system(.caption, design: .monospaced).weight(.semibold))
                .foregroundStyle(Color.primary)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tint.opacity(0.12), in: Capsule())
        .kownEraseToAnyView()
    }

    private func closeButton(action: @escaping () -> Void) -> AnyView {
        let side = iPhoneDuoChromeMetrics.headerButtonSide
        return Button(action: action) {
            Image(systemName: "xmark")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)
                .frame(width: side, height: side)
                .background(Color.primary.opacity(0.07), in: Circle())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("关闭短视频工坊")
        .kownEraseToAnyView()
    }

    private var topControlsStrip: AnyView {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                templateMenuButton
                platformMenuButton
                aiRefineMenuButton
                subtitleExportMenuButton
                dualExportMenuButton
                enqueueShortVideoToHubButton
                publishPackToggleButton
                subtitlePreviewToggleButton
            }
            .padding(.vertical, 2)
        }
        .kownEraseToAnyView()
    }

    private var enqueueShortVideoToHubButton: AnyView {
        Button {
            enqueueShortVideoToPublishHub()
        } label: {
            toolbarChipLabel(title: "入排期库", symbol: "calendar.badge.plus", tint: .teal)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("将当前短视频口播脚本送入社媒排期总控台并自动预检")
        .kownEraseToAnyView()
    }

    private func enqueueShortVideoToPublishHub() {
        let pack = project.publishPack ?? ShortVideoScriptService.generatePublishPack(for: project)
        let receipt = SocialPublishDraftStore.shared.enqueueFromWorkshop(
            title: project.title,
            platform: .shortVideo,
            hookLine: project.openingHook.spokenLine,
            body: project.fullSpokenScript,
            tags: pack.hashtags,
            notes: "来源：短视频分镜与提词工坊（\(project.template.displayName) · \(project.shots.count) 镜 · 约 \(project.formattedTotalSecondsShort)）",
            sourceTitle: project.topic,
            sourceExcerpt: project.openingHook.spokenLine
        )
        statusBanner = receipt.feedbackMessage
        errorBanner = nil
    }

    private var templateMenuButton: AnyView {
        Menu {
            ForEach(ShortVideoTemplate.allCases) { tpl in
                Button {
                    applyTemplate(tpl)
                } label: {
                    Label("\(tpl.displayName)（约 \(Int(tpl.targetDurationSeconds))s）", systemImage: tpl.symbol)
                }
            }
        } label: {
            toolbarChipLabel(title: project.template.displayName, symbol: project.template.symbol, tint: accentTint)
        }
        .kownEraseToAnyView()
    }

    private var platformMenuButton: AnyView {
        Menu {
            ForEach(ShortVideoPlatform.allCases) { plat in
                Button {
                    project.platform = plat
                    project.updatedAt = Date()
                } label: {
                    Label("\(plat.displayName) · \(plat.aspectRatioLabel)", systemImage: plat.symbol)
                }
            }
        } label: {
            toolbarChipLabel(title: project.platform.displayName, symbol: project.platform.symbol, tint: .blue)
        }
        .kownEraseToAnyView()
    }

    private var aiRefineMenuButton: AnyView {
        Menu {
            ForEach(ShortVideoRewriteStyle.allCases) { style in
                Button {
                    triggerStreamingRefinement(style: style)
                } label: {
                    Text(style.displayName)
                }
            }
        } label: {
            toolbarChipLabel(
                title: isRefining ? "AI 精编中…" : "AI 流式精编",
                symbol: "wand.and.stars",
                tint: .purple
            )
        }
        .disabled(isRefining)
        .kownEraseToAnyView()
    }

    private var subtitleExportMenuButton: AnyView {
        Menu {
            Button("复制 SRT 字幕（剪映 / Premiere）") {
                copySubtitle(format: .srt)
            }
            Button("复制 WebVTT 字幕") {
                copySubtitle(format: .vtt)
            }
            Divider()
            Button("保存 .srt 文件到本地") {
                saveSubtitle(format: .srt)
            }
            Button("保存 .vtt 文件到本地") {
                saveSubtitle(format: .vtt)
            }
        } label: {
            toolbarChipLabel(title: "SRT/VTT 字幕", symbol: "captions.bubble.fill", tint: .teal)
        }
        .kownDuoShareAnchor(shareAnchor)
    }

    private var dualExportMenuButton: AnyView {
        Menu {
            Button("一键双导出（Markdown + SRT 字幕）") {
                runDualExport(format: .srt)
            }
            Button("一键双导出（Markdown + WebVTT 字幕）") {
                runDualExport(format: .vtt)
            }
            Divider()
            Button("复制 Markdown 分镜脚本") {
                copyMarkdownScript()
            }
            Button("仅保存 Markdown 脚本文件") {
                saveMarkdownOnly()
            }
        } label: {
            toolbarChipLabel(title: "双导出 MD+SRT", symbol: "square.and.arrow.up.on.square", tint: .orange)
        }
        .kownDuoShareAnchor(shareAnchor)
    }

    private var publishPackToggleButton: AnyView {
        Button {
            if project.publishPack == nil {
                project.publishPack = ShortVideoScriptService.generatePublishPack(for: project)
            }
            showPublishPack.toggle()
        } label: {
            toolbarChipLabel(
                title: showPublishPack ? "隐藏发布包" : "发布文案与标签",
                symbol: "number.circle.fill",
                tint: showPublishPack ? .pink : .secondary
            )
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private var subtitlePreviewToggleButton: AnyView {
        Button {
            showSubtitlePreview.toggle()
        } label: {
            toolbarChipLabel(
                title: showSubtitlePreview ? "隐藏字幕轨" : "预览呼吸字幕轨",
                symbol: "text.alignleft",
                tint: showSubtitlePreview ? .indigo : .secondary
            )
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    private func toolbarChipLabel(title: String, symbol: String, tint: Color) -> AnyView {
        Label(title, systemImage: symbol)
            .font(.caption.weight(.semibold))
            .foregroundStyle(tint)
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(tint.opacity(0.12), in: Capsule())
            .kownEraseToAnyView()
    }

    private func bannerPill(text: String, tint: Color, isError: Bool) -> AnyView {
        HStack(spacing: 8) {
            Image(systemName: isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .font(.caption)
                .foregroundStyle(tint)
            Text(text)
                .font(.caption)
                .foregroundStyle(Color.primary)
                .lineLimit(2)
            Spacer(minLength: 4)
            Button {
                if isError { errorBanner = nil } else { statusBanner = nil }
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(tint.opacity(0.11), in: RoundedRectangle(cornerRadius: KownTheme.Radius.sm, style: .continuous))
        .kownEraseToAnyView()
    }

    private var storyboardSplitMode: SocialWorkshopSplitMode {
        let frame = SocialStudioSheetChromeSpec.effectiveContainerFrame(
            measuredFrame: storyboardFrameInGlobal,
            fallbackContext: duoContext
        )
        return SocialStudioSheetChromeSpec.resolveSplitMode(
            context: duoContext,
            viewport: viewportMetrics,
            containerFrameInGlobal: frame,
            desktopInspectorWidth: 520
        )
    }

    private var storyboardScrollBody: AnyView {
        let mode = storyboardSplitMode
        let inset = duoContext.contentHorizontalInset
        let bodyContent: AnyView = {
            if mode.isSingleColumn {
                return ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if isRefining && !streamingPreviewText.isEmpty {
                            streamingPreviewCard
                        }
                        paceControlCard
                        coverHeadlinesSection
                        openingHookCard
                        storyboardShotsSection
                        if showPublishPack {
                            publishPackSection
                        }
                        if showSubtitlePreview {
                            subtitleTrackPreviewSection
                        }
                    }
                    .padding(.horizontal, inset)
                    .padding(.vertical, 14)
                }
                .kownSocialScrollKeyboardDismiss()
                .kownSocialReclaimOuterStatusColumn()
            }

            let stackLayout = mode.isHorizontalHingeSplit
                ? AnyLayout(VStackLayout(spacing: 0))
                : AnyLayout(HStackLayout(spacing: 0))

            let leftW: CGFloat? = {
                if case .verticalHingeSideBySide(let w, _, _) = mode { return w }
                return nil
            }()
            let rightW: CGFloat? = {
                switch mode {
                case .verticalHingeSideBySide(_, _, let w): return w
                case .desktopAsymmetric(_, let inspectorW): return inspectorW
                case .horizontalHingeTopBottom, .singleColumn: return nil
                }
            }()
            let upperH: CGFloat? = {
                if case .horizontalHingeTopBottom(let h, _, _) = mode { return h }
                return nil
            }()
            let lowerH: CGFloat? = {
                if case .horizontalHingeTopBottom(_, _, let h) = mode { return h }
                return nil
            }()

            return stackLayout {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        if isRefining && !streamingPreviewText.isEmpty {
                            streamingPreviewCard
                        }
                        paceControlCard
                        coverHeadlinesSection
                        openingHookCard
                    }
                    .padding(.horizontal, inset)
                    .padding(.vertical, 14)
                }
                .kownSocialScrollKeyboardDismiss()
                .frame(width: leftW, height: upperH)
                .frame(
                    maxWidth: leftW == nil ? .infinity : nil,
                    maxHeight: upperH == nil ? .infinity : nil
                )
                .kownEraseToAnyView()

                switch mode {
                case .verticalHingeSideBySide(_, let gutterWidth, _):
                    DuoHingeGutterDivider(width: gutterWidth, axis: .verticalCrease)
                case .horizontalHingeTopBottom(_, let gutterHeight, _):
                    DuoHingeGutterDivider(width: gutterHeight, axis: .horizontalCrease)
                case .desktopAsymmetric:
                    Divider()
                case .singleColumn:
                    EmptyView()
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        storyboardShotsSection
                        if showPublishPack {
                            publishPackSection
                        }
                        if showSubtitlePreview {
                            subtitleTrackPreviewSection
                        }
                    }
                    .padding(.horizontal, inset)
                    .padding(.vertical, 14)
                }
                .kownSocialScrollKeyboardDismiss()
                .frame(width: rightW, height: lowerH)
                .frame(
                    maxWidth: rightW == nil ? .infinity : nil,
                    maxHeight: lowerH == nil ? .infinity : nil
                )
                .kownEraseToAnyView()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .kownEraseToAnyView()
        }()

        return bodyContent
            .onGeometryChange(for: CGRect.self) { proxy in
                proxy.frame(in: .global)
            } action: { frame in
                if frame.width > 100, frame.height > 100,
                   abs(storyboardFrameInGlobal.width - frame.width) > 1
                    || abs(storyboardFrameInGlobal.height - frame.height) > 1
                    || abs(storyboardFrameInGlobal.minX - frame.minX) > 1
                    || abs(storyboardFrameInGlobal.minY - frame.minY) > 1 {
                    storyboardFrameInGlobal = frame
                }
            }
            .kownEraseToAnyView()
    }

    private var streamingPreviewCard: AnyView {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                Text("大模型正在流式重构口播节奏…")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.purple)
            }
            Text(String(streamingPreviewText.suffix(240)))
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .lineLimit(4)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.purple.opacity(0.08), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private var paceControlCard: AnyView {
        let metrics = project.aggregateSpeechMetrics
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("口播语速测算 · \(project.pace.paceLabel)", systemImage: "speedometer")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Text("中文 \(Int(project.pace.chineseCharsPerMinute)) 字/分 · 英文 \(Int(project.pace.englishWordsPerMinute)) WPM")
                    .font(.system(.caption, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { project.pace.unifiedWPM },
                    set: { newVal in
                        project.pace.unifiedWPM = newVal
                        settings.wpm = newVal
                        project.recalculateTimeline()
                    }
                ),
                in: TeleprompterSettings.wpmRange,
                step: 5
            )
            HStack(spacing: 12) {
                Text("汉字 \(metrics.chineseCharCount)")
                Text("英文词 \(metrics.englishWordCount)")
                Text("分镜 \(project.shots.count) 镜")
                Spacer()
                Text(project.template.structureSummary)
                    .lineLimit(1)
            }
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(KownTheme.quietFill, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private var coverHeadlinesSection: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            Label("3 个封面大字备选方案", systemImage: "rectangle.on.rectangle.angled")
                .font(.subheadline.weight(.semibold))
            VStack(spacing: 8) {
                ForEach(project.coverHeadlines.indices, id: \.self) { idx in
                    coverHeadlineCard(index: idx)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func coverHeadlineCard(index: Int) -> AnyView {
        let item = project.coverHeadlines[index]
        let strokeColor = item.isSelected ? accentTint : KownTheme.hairline
        let fillColor = item.isSelected ? accentTint.opacity(0.08) : KownTheme.quietFill

        let header = HStack(spacing: 6) {
            Text(item.styleLabel)
                .font(.caption2.weight(.bold))
                .foregroundStyle(item.isSelected ? accentTint : .secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(accentTint.opacity(item.isSelected ? 0.16 : 0.06), in: Capsule())
            if !item.badgeText.isEmpty {
                Text(item.badgeText)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            Button(item.isSelected ? "已选封面" : "选用") {
                project.selectCoverHeadline(id: item.id)
                project.title = project.coverHeadlines[index].mainTitle
            }
            .font(.caption2.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(item.isSelected ? accentTint : .blue)
        }
        .kownEraseToAnyView()

        let fields = VStack(alignment: .leading, spacing: 4) {
            TextField("封面主大字", text: $project.coverHeadlines[index].mainTitle)
                .font(.callout.weight(.bold))
                .textFieldStyle(.plain)
            TextField("副标题补充", text: $project.coverHeadlines[index].subtitle)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textFieldStyle(.plain)
        }
        .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 6) {
            header
            fields
        }
        .padding(10)
        .background(fillColor, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(strokeColor, lineWidth: item.isSelected ? 1.5 : 1)
        )
        .kownEraseToAnyView()
    }

    private var openingHookCard: AnyView {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("黄金前 3 秒视听钩子", systemImage: "flame.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(accentTint)
                Spacer()
                Text("目标 \(String(format: "%.1fs", project.openingHook.targetSeconds))")
                    .font(.system(.caption2, design: .monospaced))
                    .foregroundStyle(.secondary)
            }
            hookFieldRow(label: "开场台词", text: $project.openingHook.spokenLine)
            hookFieldRow(label: "画面首帧", text: $project.openingHook.visualCue)
            hookFieldRow(label: "花字贴片", text: $project.openingHook.onScreenTitle)
            hookFieldRow(label: "音效节拍", text: $project.openingHook.audioCue)
        }
        .padding(12)
        .background(accentTint.opacity(0.07), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private func hookFieldRow(label: String, text: Binding<String>) -> AnyView {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .frame(width: 58, alignment: .leading)
            TextField(label, text: text, axis: .vertical)
                .font(.caption)
                .textFieldStyle(.plain)
        }
        .kownEraseToAnyView()
    }

    private var storyboardShotsSection: AnyView {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("结构化分镜脚本表", systemImage: "list.bullet.rectangle.portrait")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button {
                    appendNewShot()
                } label: {
                    Label("新增一镜", systemImage: "plus.circle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(accentTint)
                }
                .buttonStyle(.plain)
            }
            VStack(spacing: 10) {
                ForEach(project.shots.indices, id: \.self) { idx in
                    shotEditorCard(index: idx)
                }
            }
        }
        .kownEraseToAnyView()
    }

    private func shotEditorCard(index: Int) -> AnyView {
        let shot = project.shots[index]
        let topHeader = HStack(spacing: 8) {
            Text("镜 \(shot.index)")
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .foregroundStyle(accentTint)
            Text(shot.preciseTimeRangeLabel)
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.06), in: Capsule())
            Label(shot.role.displayName, systemImage: shot.role.symbol)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.secondary)
            if let tag = shot.speakerTag, !tag.isEmpty {
                Text(tag)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.orange)
            }
            Spacer()
            shotCardActions(index: index)
        }
        .kownEraseToAnyView()

        let spokenEditor = TextField(
            "口播台词",
            text: Binding(
                get: { project.shots[index].spokenLine },
                set: { newValue in
                    project.shots[index].spokenLine = newValue
                    project.recalculateTimeline()
                }
            ),
            axis: .vertical
        )
        .font(.callout)
        .padding(8)
        .background(Color.platformTextBackground.opacity(0.75), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .kownEraseToAnyView()

        let metadataGrid = VStack(alignment: .leading, spacing: 6) {
            shotFramingAndVisualRow(index: index)
            shotOverlayAndAudioRow(index: index)
        }
        .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 8) {
            topHeader
            spokenEditor
            metadataGrid
        }
        .padding(12)
        .background(KownTheme.quietFill, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous)
                .strokeBorder(KownTheme.hairline, lineWidth: 1)
        )
        .kownEraseToAnyView()
    }

    private func shotCardActions(index: Int) -> AnyView {
        HStack(spacing: 8) {
            Button {
                playback.jumpToShot(at: index, in: project.shots)
                settings.wpm = project.pace.unifiedWPM
                workbenchMode = .teleprompter
            } label: {
                Label("提词", systemImage: "play.fill")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.blue)
            }
            .buttonStyle(.plain)

            if project.shots.count > 1 {
                Button {
                    project.shots.remove(at: index)
                    project.recalculateTimeline()
                } label: {
                    Image(systemName: "trash")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("删除第 \(index + 1) 镜")
            }
        }
        .kownEraseToAnyView()
    }

    private func shotFramingAndVisualRow(index: Int) -> AnyView {
        HStack(spacing: 8) {
            Menu {
                ForEach(ShortVideoCameraFraming.allCases) { framing in
                    Button(framing.displayName) {
                        project.shots[index].framing = framing
                    }
                }
            } label: {
                Text(project.shots[index].framing.displayName)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.blue.opacity(0.10), in: Capsule())
            }
            TextField("景别与画面提示", text: $project.shots[index].visualPrompt)
                .font(.caption)
                .foregroundStyle(.secondary)
                .textFieldStyle(.plain)
        }
        .kownEraseToAnyView()
    }

    private func shotOverlayAndAudioRow(index: Int) -> AnyView {
        HStack(spacing: 8) {
            TextField("屏幕花字", text: $project.shots[index].onScreenText)
                .font(.caption)
                .textFieldStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            TextField("音效/BGM", text: $project.shots[index].soundEffect)
                .font(.caption)
                .textFieldStyle(.plain)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Color.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
        .kownEraseToAnyView()
    }

    private var publishPackSection: AnyView {
        let pack = project.publishPack ?? ShortVideoScriptService.generatePublishPack(for: project)
        let headerRow = HStack {
            Label("视频发布简介与热门标签包（\(pack.platform.displayName)）", systemImage: "number.circle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.pink)
            Spacer()
            Button("按当前平台刷新") {
                project.publishPack = ShortVideoScriptService.generatePublishPack(for: project)
                statusBanner = "已按「\(project.platform.displayName)」刷新发布简介与标签包"
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.blue)
        }
        .kownEraseToAnyView()

        let actionsRow = HStack(spacing: 8) {
            Button("复制简介 + 标签") {
                Platform.copyText(pack.fullPublishText)
                statusBanner = "已复制视频发布简介与 \(pack.hashtags.count) 个热门标签"
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.pink)

            Button("复制置顶评论") {
                Platform.copyText(pack.pinnedComment)
                statusBanner = "已复制置顶评论互动话术"
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.plain)
            .foregroundStyle(.orange)
        }
        .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 8) {
            headerRow
            Text(pack.caption)
                .font(.caption)
                .foregroundStyle(.primary)
            Text(pack.hashtags.joined(separator: " "))
                .font(.caption.weight(.semibold))
                .foregroundStyle(.blue)
            Text("置顶评论：\(pack.pinnedComment)")
                .font(.caption2)
                .foregroundStyle(.secondary)
            actionsRow
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.pink.opacity(0.06), in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private var subtitleTrackPreviewSection: AnyView {
        let cues = ShortVideoScriptService.buildSubtitleCues(for: project)
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("呼吸短句时间轴字幕预览（共 \(cues.count) 条 · 单行 ≤14 汉字）", systemImage: "captions.bubble")
                    .font(.subheadline.weight(.semibold))
                Spacer()
                Button("复制 SRT") { copySubtitle(format: .srt) }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(.teal)
            }
            VStack(spacing: 4) {
                ForEach(cues.prefix(24)) { cue in
                    subtitleCueRow(cue)
                }
            }
        }
        .padding(12)
        .background(KownTheme.quietFill, in: RoundedRectangle(cornerRadius: KownTheme.Radius.md, style: .continuous))
        .kownEraseToAnyView()
    }

    private func subtitleCueRow(_ cue: SubtitleCue) -> AnyView {
        HStack(spacing: 10) {
            Text("\(ShortVideoScriptService.formatSRTTimecode(cue.startSeconds)) --> \(ShortVideoScriptService.formatSRTTimecode(cue.endSeconds))")
                .font(.system(.caption2, design: .monospaced))
                .foregroundStyle(.secondary)
            Text(cue.text)
                .font(.caption.weight(.medium))
                .foregroundStyle(.primary)
            Spacer(minLength: 4)
        }
        .padding(.vertical, 3)
        .kownEraseToAnyView()
    }

    // MARK: - 2. 全屏高对比滚动提词态（含 iPhone Duo 7.6" 双屏折痕近镜头优化）

    private var teleprompterStage: AnyView {
        GeometryReader { proxy in
            let layout = TeleprompterDuoLayout.resolve(
                context: duoContext,
                containerSize: proxy.size,
                forceDuoSplit: forceDuoNearCameraSplit,
                containerOriginInWindow: proxy.frame(in: .global).minY,
                windowMidline: DuoInterpreterSessionState.windowMidline(viewport: viewportMetrics)
            )
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: !playback.isPlaying)) { timeline in
                teleprompterStageBody(layout: layout)
                    .onChange(of: timeline.date) { _, newDate in
                        handleTimelineTick(newDate)
                    }
            }
        }
        .background(settings.theme.backgroundColor.ignoresSafeArea())
        .kownEraseToAnyView()
    }

    private func teleprompterStageBody(layout: TeleprompterDuoLayout) -> AnyView {
        if layout.usesNearCameraSplit {
            return VStack(spacing: 0) {
                teleprompterReadingViewport(height: layout.upperTeleprompterHeight, isDuoUpperHalf: true)
                duoCreaseSafeSpacer(height: layout.creaseHeight)
                duoBlindControlConsole(height: layout.lowerConsoleHeight)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .kownEraseToAnyView()
        }

        return VStack(spacing: 0) {
            standardTeleprompterHeader
            if layout.showsRotateForSplitHint {
                rotateForSplitHintRow
            }
            teleprompterReadingViewport(height: nil, isDuoUpperHalf: false)
            standardTeleprompterControlsBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .kownEraseToAnyView()
    }

    /// 纵向折痕（左右分屏）态的轻量旋转引导条。
    private var rotateForSplitHintRow: AnyView {
        HStack(spacing: 6) {
            Image(systemName: "rotate.right")
                .font(.caption2.weight(.bold))
            Text(TeleprompterDuoLayout.rotateForSplitHintText)
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .foregroundStyle(settings.theme.focusAccentColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(Color.white.opacity(0.06))
        .accessibilityIdentifier("kown.shortVideoTeleprompter.rotateForSplitHint")
        .kownEraseToAnyView()
    }

    /// 「返回分镜」：滚词 / 倒计时期间需 3 秒内二次确认，防止盲拍误碰中断录制。
    private var isRecordingActive: Bool {
        playback.isPlaying || playback.countdownRemaining > 0
    }

    private var exitButtonTitle: String {
        exitConfirmation.isArmed() ? "再点一次返回" : "返回分镜"
    }

    private func requestExitToStoryboard() {
        let shouldExit = exitConfirmation.registerExitTap(isRecordingActive: isRecordingActive)
        if shouldExit {
            stopPlayback()
            workbenchMode = .storyboard
            return
        }
        let armedAt = exitConfirmation.armedAt
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(TeleprompterExitConfirmation.confirmWindow))
            if exitConfirmation.armedAt == armedAt {
                exitConfirmation.disarm()
            }
        }
    }

    /// 上半屏（或全屏）高对比度滚词视口：内置光学水平镜像、前置镜头视线引导与黄金视线聚焦带。
    private func teleprompterReadingViewport(height: CGFloat?, isDuoUpperHalf: Bool) -> AnyView {
        let activeIdx = playback.activeShotIndex(in: project.shots)
        let scrollContent = teleprompterScrollingText(activeIndex: activeIdx)
            .scaleEffect(x: settings.horizontalScaleX, y: 1.0)
            .kownEraseToAnyView()

        let viewport = ZStack(alignment: .top) {
            settings.theme.backgroundColor
            scrollContent
            goldenFocusBandOverlay(isDuoUpperHalf: isDuoUpperHalf)
            if isDuoUpperHalf {
                nearCameraGazeIndicator
            }
            if playback.countdownRemaining > 0 {
                countdownOverlay
            }
        }
        .clipped()
        .kownEraseToAnyView()

        if let height {
            return viewport
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .kownEraseToAnyView()
        }
        return viewport
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .kownEraseToAnyView()
    }

    private var nearCameraGazeIndicator: AnyView {
        HStack(spacing: 6) {
            Image(systemName: "camera.viewfinder")
                .font(.caption2.weight(.bold))
            Text("视线贴近前置镜头 · 镜 \(playback.activeShotIndex(in: project.shots) + 1)/\(max(1, project.shots.count))")
                .font(.caption2.weight(.semibold))
            if settings.isMirroredHorizontally {
                Text("· 光学镜像")
                    .font(.caption2.weight(.bold))
            }
        }
        .foregroundStyle(settings.theme.focusAccentColor)
        .padding(.horizontal, 12)
        .padding(.vertical, 5)
        .background(Color.white.opacity(0.08), in: Capsule())
        .padding(.top, 8)
        .kownEraseToAnyView()
    }

    private func goldenFocusBandOverlay(isDuoUpperHalf: Bool) -> AnyView {
        let ratio = isDuoUpperHalf ? min(0.28, settings.focusBandRatio) : settings.focusBandRatio
        let accent = settings.theme.focusAccentColor
        return GeometryReader { geo in
            let bandHeight = max(62, settings.fontSize * 1.95)
            let topOffset = max(26, geo.size.height * ratio - bandHeight * 0.5)
            HStack(spacing: 6) {
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accent)
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(accent.opacity(0.08))
                    .overlay(
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .strokeBorder(accent.opacity(0.55), lineWidth: 1.5)
                    )
                Image(systemName: "arrowtriangle.left.fill")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(accent)
            }
            .frame(height: bandHeight)
            .padding(.horizontal, 8)
            .offset(y: topOffset)
        }
        .allowsHitTesting(false)
        .kownEraseToAnyView()
    }

    private func teleprompterScrollingText(activeIndex: Int) -> AnyView {
        return GeometryReader { geo in
            let focusAnchorY = max(36, geo.size.height * settings.focusBandRatio)
            let offsetY = TeleprompterScrollEngine.scrollOffsetY(
                shots: project.shots,
                measuredHeights: measuredShotHeights,
                elapsedSeconds: playback.elapsedSeconds,
                fontSize: settings.fontSize,
                containerWidth: geo.size.width,
                focusAnchorY: focusAnchorY,
                shotSpacing: 26
            )

            VStack(alignment: .leading, spacing: 26) {
                ForEach(project.shots.indices, id: \.self) { idx in
                    teleprompterShotBlock(
                        shotIndex: idx,
                        shot: project.shots[idx],
                        isActive: idx == activeIndex
                    )
                }
                Spacer(minLength: geo.size.height * 0.6)
            }
            .padding(.horizontal, 26)
            .offset(y: offsetY)
            .animation(playback.isPlaying ? nil : .easeOut(duration: 0.22), value: offsetY)
        }
        .kownEraseToAnyView()
    }

    private func teleprompterShotBlock(shotIndex: Int, shot: ShortVideoShot, isActive: Bool) -> AnyView {
        let textColor = isActive
            ? settings.theme.activeTextColor
            : settings.theme.activeTextColor.opacity(0.42)
        let cueColor = settings.theme.focusAccentColor.opacity(isActive ? 0.95 : 0.45)

        let badgeLine = HStack(spacing: 8) {
            Text("镜 \(shot.index) · \(shot.timeRangeLabel) · \(shot.framing.displayName)")
                .font(.system(.caption, design: .monospaced).weight(.bold))
                .foregroundStyle(cueColor)
            if !shot.onScreenText.isEmpty {
                Text("花字：\(shot.onScreenText)")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(cueColor)
            }
        }
        .kownEraseToAnyView()

        let spokenText = Text(shot.spokenLine)
            .font(.system(size: settings.fontSize, weight: .bold, design: .rounded))
            .foregroundStyle(textColor)
            .lineSpacing(max(8, settings.fontSize * 0.25))
            .fixedSize(horizontal: false, vertical: true)
            .kownEraseToAnyView()

        return VStack(alignment: .leading, spacing: 8) {
            badgeLine
            spokenText
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.height
        } action: { newHeight in
            guard newHeight > 10 else { return }
            if abs((measuredShotHeights[shotIndex] ?? 0) - newHeight) > 1.5 {
                measuredShotHeights[shotIndex] = newHeight
            }
        }
        .kownEraseToAnyView()
    }

    private var countdownOverlay: AnyView {
        ZStack {
            Color.black.opacity(0.65)
            VStack(spacing: 8) {
                Text("\(playback.countdownRemaining)")
                    .font(.system(size: 84, weight: .black, design: .rounded))
                    .foregroundStyle(settings.theme.focusAccentColor)
                Text("直视前置镜头 · 准备开拍")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(.white)
            }
        }
        .kownEraseToAnyView()
    }

    /// 中央 24pt 物理折痕安全留白（零交互控件，纯视觉防误触缓冲带）。
    private func duoCreaseSafeSpacer(height: CGFloat) -> AnyView {
        let gradient = LinearGradient(
            colors: [
                Color.white.opacity(0.03),
                Color.white.opacity(0.14),
                Color.white.opacity(0.03)
            ],
            startPoint: .top,
            endPoint: .bottom
        )
        return ZStack {
            Rectangle().fill(gradient)
            Rectangle()
                .fill(settings.theme.focusAccentColor.opacity(0.32))
                .frame(height: 1)
                .padding(.horizontal, 24)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .accessibilityIdentifier("kown.shortVideoTeleprompter.creaseSafeSpacer")
        .kownEraseToAnyView()
    }

    /// iPhone Duo 7.6" 内屏下半屏：超大盲操控制台（眼睛不离镜头也能启停/调速/跳句）。
    private func duoBlindControlConsole(height: CGFloat) -> AnyView {
        let total = project.totalDurationSeconds
        let clockLine = HStack(spacing: 12) {
            Text("\(ShortVideoShot.formatPreciseClock(playback.elapsedSeconds)) / \(ShortVideoShot.formatPreciseClock(total))")
                .font(.system(.callout, design: .monospaced).weight(.bold))
                .foregroundStyle(.white)
            Text("WPM \(Int(settings.wpm))")
                .font(.system(.callout, design: .monospaced).weight(.bold))
                .foregroundStyle(settings.theme.focusAccentColor)
            Text("字号 \(Int(settings.fontSize))pt")
                .font(.system(.caption, design: .monospaced))
                .foregroundStyle(.white.opacity(0.75))
            Spacer()
            Button {
                requestExitToStoryboard()
            } label: {
                Text(exitButtonTitle)
                    .font(.caption.weight(.bold))
                    .foregroundStyle(exitConfirmation.isArmed() ? Color.black : Color.white)
                    .padding(.horizontal, 12)
                    .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                    .background(exitConfirmation.isArmed() ? Color.orange : Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("返回分镜脚本")
        }
        .kownEraseToAnyView()

        let isTightHeight = height < 276
        let primaryPadH: CGFloat = isTightHeight ? 54 : TeleprompterDuoLayout.blindPrimaryControlHeight
        let secondaryPadH: CGFloat = isTightHeight ? 44 : TeleprompterDuoLayout.blindSecondaryControlHeight

        let primaryTransportRow = HStack(spacing: 12) {
            blindActionPad(
                title: "上一镜",
                symbol: "backward.end.fill",
                tint: Color.white.opacity(0.14),
                minHeight: primaryPadH
            ) {
                playback.jumpToPreviousShot(in: project.shots)
            }
            blindActionPad(
                title: playback.isPlaying ? "暂停滚词" : "开始提词",
                symbol: playback.isPlaying ? "pause.fill" : "play.fill",
                tint: playback.isPlaying ? Color.orange : settings.theme.focusAccentColor,
                foreground: .black,
                minHeight: primaryPadH
            ) {
                togglePlayPause()
            }
            blindActionPad(
                title: "下一镜",
                symbol: "forward.end.fill",
                tint: Color.white.opacity(0.14),
                minHeight: primaryPadH
            ) {
                playback.jumpToNextShot(in: project.shots)
            }
        }
        .kownEraseToAnyView()

        let blindSpeedAndUtilityRow = HStack(spacing: 10) {
            blindActionPad(
                title: "减速 -15",
                symbol: "tortoise.fill",
                tint: Color.white.opacity(0.10),
                minHeight: secondaryPadH
            ) {
                updateTeleprompterWPM(settings.wpm - 15)
            }
            blindActionPad(
                title: "加速 +15",
                symbol: "hare.fill",
                tint: Color.white.opacity(0.10),
                minHeight: secondaryPadH
            ) {
                updateTeleprompterWPM(settings.wpm + 15)
            }
            blindActionPad(
                title: settings.isMirroredHorizontally ? "已镜像" : "水平镜像",
                symbol: "arrow.left.and.right.righttriangle.left.righttriangle.right.fill",
                tint: settings.isMirroredHorizontally ? Color.blue.opacity(0.55) : Color.white.opacity(0.10),
                minHeight: secondaryPadH
            ) {
                settings.isMirroredHorizontally.toggle()
            }
            blindActionPad(
                title: "重头",
                symbol: "arrow.counterclockwise",
                tint: Color.white.opacity(0.10),
                minHeight: secondaryPadH
            ) {
                stopPlayback()
                playback.reset()
            }
        }
        .kownEraseToAnyView()

        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: isTightHeight ? 8 : 12) {
                clockLine
                primaryTransportRow
                blindSpeedAndUtilityRow
                teleprompterSlidersRow
            }
            .padding(.horizontal, 18)
            .padding(.vertical, isTightHeight ? 8 : 12)
        }
        .frame(maxWidth: .infinity)
        .frame(height: height)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12))
        .kownEraseToAnyView()
    }

    private func blindActionPad(
        title: String,
        symbol: String,
        tint: Color,
        foreground: Color = .white,
        minHeight: CGFloat,
        action: @escaping () -> Void
    ) -> AnyView {
        let label = VStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.title3.weight(.bold))
            Text(title)
                .font(.caption.weight(.bold))
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .frame(maxWidth: .infinity, minHeight: minHeight)
        .kownEraseToAnyView()

        return Button(action: action) {
            label
                .background(tint, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .kownEraseToAnyView()
    }

    // MARK: - 标准全屏提词器顶栏与底栏（macOS / 外屏 5.4"）

    private var standardTeleprompterHeader: AnyView {
        let backBtn = Button {
            requestExitToStoryboard()
        } label: {
            Label(exitButtonTitle, systemImage: "chevron.left")
                .font(.caption.weight(.bold))
                .foregroundStyle(exitConfirmation.isArmed() ? Color.black : Color.white)
                .padding(.horizontal, 12)
                .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                .background(exitConfirmation.isArmed() ? Color.orange : Color.white.opacity(0.14), in: Capsule())
        }
        .buttonStyle(.plain)
        .keyboardShortcut(.cancelAction)
        .accessibilityLabel("返回分镜脚本")
        .kownEraseToAnyView()

        let clockText = Text("镜 \(playback.activeShotIndex(in: project.shots) + 1)/\(max(1, project.shots.count)) · \(ShortVideoShot.formatPreciseClock(playback.elapsedSeconds)) / \(ShortVideoShot.formatPreciseClock(project.totalDurationSeconds))")
            .font(.system(.caption, design: .monospaced).weight(.semibold))
            .foregroundStyle(.white.opacity(0.85))
            .lineLimit(1)
            .kownEraseToAnyView()

        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                backBtn
                clockText
                Spacer()
                standardHeaderRightToggles
            }
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    backBtn
                    Spacer(minLength: 4)
                    clockText
                }
                ScrollView(.horizontal, showsIndicators: false) {
                    standardHeaderRightToggles
                }
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color.black.opacity(0.85))
        .kownEraseToAnyView()
    }

    private var standardHeaderRightToggles: AnyView {
        HStack(spacing: 8) {
            Button {
                settings.isMirroredHorizontally.toggle()
            } label: {
                Label("镜像", systemImage: "arrow.left.and.right.righttriangle.left.righttriangle.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(settings.isMirroredHorizontally ? .black : .white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        settings.isMirroredHorizontally ? settings.theme.focusAccentColor : Color.white.opacity(0.14),
                        in: Capsule()
                    )
            }
            .buttonStyle(.plain)

            Button {
                forceDuoNearCameraSplit.toggle()
            } label: {
                Label("Duo 双屏录制", systemImage: "rectangle.split.1x2")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
            .buttonStyle(.plain)

            Menu {
                ForEach(TeleprompterTheme.allCases) { t in
                    Button(t.displayName) { settings.theme = t }
                }
            } label: {
                Label(settings.theme.displayName, systemImage: "paintpalette")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(Color.white.opacity(0.14), in: Capsule())
            }
        }
        .kownEraseToAnyView()
    }

    private var standardTeleprompterControlsBar: AnyView {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    playback.jumpToPreviousShot(in: project.shots)
                } label: {
                    Image(systemName: "backward.end.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    togglePlayPause()
                } label: {
                    Label(playback.isPlaying ? "暂停" : "开始滚词", systemImage: playback.isPlaying ? "pause.fill" : "play.fill")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 24)
                        .frame(height: 44)
                        .background(settings.theme.focusAccentColor, in: Capsule())
                }
                .buttonStyle(.plain)

                Button {
                    playback.jumpToNextShot(in: project.shots)
                } label: {
                    Image(systemName: "forward.end.fill")
                        .font(.title3)
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)

                Button {
                    stopPlayback()
                    playback.reset()
                } label: {
                    Image(systemName: "arrow.counterclockwise")
                        .font(.callout.weight(.bold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(Color.white.opacity(0.12), in: Circle())
                }
                .buttonStyle(.plain)
            }
            teleprompterSlidersRow
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(Color(red: 0.08, green: 0.09, blue: 0.12))
        .kownEraseToAnyView()
    }

    private var teleprompterSlidersRow: AnyView {
        HStack(spacing: 16) {
            HStack(spacing: 6) {
                Text("语速 \(Int(settings.wpm))")
                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 64, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { settings.wpm },
                        set: { updateTeleprompterWPM($0) }
                    ),
                    in: TeleprompterSettings.wpmRange
                )
            }
            HStack(spacing: 6) {
                Text("字号 \(Int(settings.fontSize))")
                    .font(.system(.caption2, design: .monospaced).weight(.semibold))
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(width: 56, alignment: .leading)
                Slider(
                    value: Binding(
                        get: { Double(settings.fontSize) },
                        set: { settings.fontSize = TeleprompterSettings.clampFontSize(CGFloat($0)) }
                    ),
                    in: Double(TeleprompterSettings.fontSizeRange.lowerBound)...Double(TeleprompterSettings.fontSizeRange.upperBound)
                )
            }
        }
        .kownEraseToAnyView()
    }

    // MARK: - 交互动作与流式精编编排

    private func applyTemplate(_ template: ShortVideoTemplate) {
        if let sourceInput {
            project = ShortVideoScriptService.generateInstant(
                from: sourceInput,
                template: template,
                platform: project.platform
            )
        } else {
            project.applyTemplate(template, syncDefaultPace: true)
        }
        settings.wpm = project.pace.unifiedWPM
        playback.reset()
        statusBanner = "已切换为「\(template.displayName)」模板（预计 \(project.formattedTotalSecondsShort)）"
    }

    private func appendNewShot() {
        let nextIndex = project.shots.count + 1
        project.shots.append(
            ShortVideoShot(
                index: nextIndex,
                role: .evidence,
                framing: .mediumCloseUp,
                visualPrompt: "中近景自然手势展开补充论点",
                spokenLine: "补充一个大家最容易忽略的关键细节。",
                onScreenText: "关键补充点",
                soundEffect: "提示音 Pop"
            )
        )
        project.recalculateTimeline()
    }

    private func updateTeleprompterWPM(_ newValue: Double) {
        let clamped = TeleprompterSettings.clampWPM(newValue)
        settings.wpm = clamped
        project.pace.unifiedWPM = clamped
    }

    private func togglePlayPause() {
        if playback.isPlaying {
            stopPlayback()
            return
        }
        if playback.elapsedSeconds >= project.totalDurationSeconds {
            playback.elapsedSeconds = 0
        }
        if settings.countdownSeconds > 0 && playback.elapsedSeconds == 0 {
            startCountdownThenPlay()
        } else {
            lastTickDate = Date()
            playback.isPlaying = true
        }
    }

    private func startCountdownThenPlay() {
        countdownTask?.cancel()
        let seconds = settings.countdownSeconds
        playback.countdownRemaining = seconds
        countdownTask = Task { @MainActor in
            var remaining = seconds
            while remaining > 0 {
                try? await Task.sleep(for: .seconds(1))
                if Task.isCancelled { return }
                remaining -= 1
                playback.countdownRemaining = remaining
            }
            lastTickDate = Date()
            playback.isPlaying = true
        }
    }

    private func stopPlayback() {
        countdownTask?.cancel()
        countdownTask = nil
        playback.countdownRemaining = 0
        playback.isPlaying = false
        lastTickDate = nil
    }

    private func handleTimelineTick(_ now: Date) {
        guard playback.isPlaying else {
            lastTickDate = nil
            return
        }
        if let prev = lastTickDate {
            let dt = min(0.25, max(0, now.timeIntervalSince(prev)))
            playback.advance(
                deltaSeconds: dt,
                projectPaceWPM: project.pace.unifiedWPM,
                teleprompterWPM: settings.wpm,
                totalDuration: project.totalDurationSeconds
            )
        }
        lastTickDate = now
    }

    private func triggerStreamingRefinement(style: ShortVideoRewriteStyle) {
        guard let resolved = ShortVideoScriptService.resolveEnabledProvider() else {
            errorBanner = ShortVideoScriptError.noEnabledProvider.localizedDescription
            return
        }
        refineTask?.cancel()
        errorBanner = nil
        statusBanner = nil
        isRefining = true
        streamingPreviewText = ""

        let snapshotProject = project
        let snapshotSource = sourceInput

        refineTask = Task {
            do {
                let refined = try await ShortVideoScriptService.streamRefine(
                    project: snapshotProject,
                    source: snapshotSource,
                    style: style,
                    provider: resolved.config,
                    apiKey: resolved.apiKey,
                    onPartialText: { partial in
                        Task { @MainActor in
                            streamingPreviewText = partial
                        }
                    }
                )
                await MainActor.run {
                    project = refined
                    settings.wpm = refined.pace.unifiedWPM
                    isRefining = false
                    streamingPreviewText = ""
                    statusBanner = "已完成「\(style.displayName)」AI 流式精编（\(refined.shots.count) 镜 · \(refined.formattedTotalSecondsShort)）"
                }
            } catch {
                await MainActor.run {
                    isRefining = false
                    errorBanner = error.localizedDescription
                }
            }
        }
    }

    private func copySubtitle(format: ShortVideoSubtitleFormat) {
        let text = ShortVideoScriptService.exportSubtitle(project: project, format: format)
        Platform.copyText(text)
        statusBanner = "已复制 \(format.shortLabel) 时间轴字幕到剪贴板"
    }

    private func saveSubtitle(format: ShortVideoSubtitleFormat) {
        do {
            let url = try ShortVideoScriptService.saveSubtitleFile(project: project, format: format)
            #if os(iOS)
            DuoAnchoredSharePresenter.present(
                items: [url],
                from: shareAnchor,
                hingeRectInWindow: viewportMetrics.hingeRectInViewport
            )
            statusBanner = "已保存并调起系统分享：\(url.lastPathComponent)"
            #else
            statusBanner = "已保存字幕文件：\(url.lastPathComponent)"
            Platform.revealInExplorer(url)
            #endif
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func copyMarkdownScript() {
        let md = ShortVideoScriptService.exportMarkdown(project: project, includePublishPack: true)
        Platform.copyText(md)
        statusBanner = "已复制完整 Markdown 分镜脚本与发布文案"
    }

    private func saveMarkdownOnly() {
        do {
            let url = try ShortVideoScriptService.saveMarkdownFile(project: project, includePublishPack: true)
            #if os(iOS)
            DuoAnchoredSharePresenter.present(
                items: [url],
                from: shareAnchor,
                hingeRectInWindow: viewportMetrics.hingeRectInViewport
            )
            statusBanner = "已保存并调起系统分享：\(url.lastPathComponent)"
            #else
            statusBanner = "已保存脚本文件：\(url.lastPathComponent)"
            Platform.revealInExplorer(url)
            #endif
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func runDualExport(format: ShortVideoSubtitleFormat) {
        do {
            let bundle = try ShortVideoScriptService.exportDualBundle(project: project, subtitleFormat: format)
            project.publishPack = bundle.publishPack
            #if os(iOS)
            DuoAnchoredSharePresenter.present(
                items: [bundle.markdownURL, bundle.subtitleURL],
                from: shareAnchor,
                hingeRectInWindow: viewportMetrics.hingeRectInViewport
            )
            statusBanner = "已双导出并调起分享：\(bundle.markdownURL.lastPathComponent) + \(bundle.subtitleURL.lastPathComponent)"
            #else
            statusBanner = "已双导出：\(bundle.markdownURL.lastPathComponent) + \(bundle.subtitleURL.lastPathComponent)"
            Platform.revealInExplorer(bundle.subtitleURL)
            #endif
        } catch {
            errorBanner = error.localizedDescription
        }
    }

    private func cleanupTasks() {
        countdownTask?.cancel()
        countdownTask = nil
        refineTask?.cancel()
        refineTask = nil
        playback.isPlaying = false
    }
}
