import Foundation
import Vision
#if os(iOS)
import UIKit
#elseif os(macOS)
import AppKit
#endif

/// OCR 文字识别(跨平台)。用 Vision 的 `VNRecognizeTextRequest` 从图片里提取文字。
/// 识别语言固定中文简体 + 英文,开启语言纠错;按视觉行序拼接结果。
enum OCRService {

    enum OCRError: LocalizedError {
        case invalidImage          // 拿不到 CGImage(无法送进 Vision)
        case noText                // 识别成功但没找到任何文字

        var errorDescription: String? {
            switch self {
            case .invalidImage: return "无法读取该图片"
            case .noText:       return "没有在图片里识别到文字"
            }
        }
    }

    /// 核心:对一张 `CGImage` 做文字识别,返回拼好的多行文本。两平台共用。
    /// 使用同步 `VNImageRequestHandler.perform`（不挂 completionHandler），避免系统框架异常时
    /// `CheckedContinuation` 被重复 resume；并在无 GPU / 受限沙箱下自动尝试 CPU 计算设备降级。
    static func recognizeText(in cgImage: CGImage, orientation: CGImagePropertyOrientation = .up) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                func performRecognition(cpuOnly: Bool, level: VNRequestTextRecognitionLevel) throws -> String? {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = level
                    request.recognitionLanguages = ["zh-Hans", "en-US"]
                    request.usesLanguageCorrection = true
                    if cpuOnly {
                        applyCPUComputeDevice(to: request)
                    }
                    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
                    try handler.perform([request])
                    guard let observations = request.results else { return nil }
                    let lines = observations.compactMap { $0.topCandidates(1).first?.string }
                    let text = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
                    return text.isEmpty ? nil : text
                }

                do {
                    if let text = try performRecognition(cpuOnly: false, level: .accurate) {
                        continuation.resume(returning: text)
                    } else {
                        continuation.resume(throwing: OCRError.noText)
                    }
                } catch {
                    do {
                        if let text = try performRecognition(cpuOnly: true, level: .accurate) {
                            continuation.resume(returning: text)
                        } else if let fastText = try performRecognition(cpuOnly: true, level: .fast) {
                            continuation.resume(returning: fastText)
                        } else {
                            continuation.resume(throwing: OCRError.noText)
                        }
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    private static func applyCPUComputeDevice(to request: VNRecognizeTextRequest) {
        if let stageDevices = try? request.supportedComputeStageDevices,
           let cpu = stageDevices[.main]?.first(where: {
               if case .cpu = $0 { return true }
               return false
           }) {
            request.setComputeDevice(cpu, for: .main)
        }
    }

    // MARK: - 聊天转录识别(按气泡左右位置区分发言人 + 宽屏双栏分割)

    /// 聊天截图/窗口里识别出的一条消息。
    struct ChatMessage: Sendable, Equatable {
        enum Side: Sendable, Equatable { case me, other }
        let side: Side
        var text: String
    }

    /// Vision 产出的单个归一化文本框（Sendable 值类型，供单遍推理复用与纯函数单测）。
    struct TextBox: Sendable, Equatable {
        let text: String
        let box: CGRect
        let confidence: Float

        init(text: String, box: CGRect, confidence: Float = 1.0) {
            self.text = text
            self.box = box
            self.confidence = confidence
        }
    }

    /// 单遍 Vision OCR 截屏回复结果：同时涵盖聊天对话转录与非聊天平铺文本回退，彻底避免二次推理爆 48MB 内存墙。
    struct ScreenshotReplyResult: Sendable, Equatable {
        let isChatConversation: Bool
        let messages: [ChatMessage]
        let transcript: String
        let usedSplitPaneFocus: Bool
        let detectedSplitX: CGFloat?
    }

    /// 触发宽屏双栏检测的最小宽高比（覆盖 iPhone Duo 7.6" 内屏横屏 1.42 与 iPad 分栏）。
    static let splitPaneAspectRatioThreshold: Double = 0.78
    /// 长聊天截屏默认送入回复模型的字符预算上限（优先保留最底部最新对话轮次，守住延迟与内存）。
    static let defaultMaxReplyTranscriptChars: Int = 1_800

    /// 系统状态栏 / 顶部导航栏 / 底部输入框等 UI 噪点过滤判定（Vision 坐标系：y=0 在底部，y=1 在顶部）。
    /// 精准去除电量/时间/信号/返回按钮/未读数/按住说话等伪气泡文本，保留真实聊天消息。
    static func isSystemChromeNoise(_ item: TextBox) -> Bool {
        let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return true }
        let box = item.box

        // 1) 顶部系统状态栏安全带（minY >= 0.935）：时间、5G/LTE/Wi-Fi、电量百分比、运营商名。
        if box.minY >= 0.935 {
            return true
        }

        let compact = trimmed.replacingOccurrences(of: " ", with: "")
        let lower = compact.lowercased()

        // 2) 顶部导航栏区域（minY >= 0.885）：返回箭头、未读角标、信号/电量、通用操作词。
        if box.minY >= 0.885 {
            if isStatusBarToken(lower) { return true }
            let navExactNoise: Set<String> = [
                "<", "‹", "«", "←", "返回", "back", "关闭", "取消", "完成", "更多", "详情",
                "...", "•••", "···", "…", "搜索", "通讯录", "发现", "我", "微信", "消息",
                "聊天信息", "置顶", "静音"
            ]
            if navExactNoise.contains(lower) { return true }
            // 形如 "< 微信(12)"、"< 99+"、"(18)"、"微信 (3)" 的导航返回/未读角标
            if trimmed.hasPrefix("<") || trimmed.hasPrefix("‹") {
                if compact.count <= 10 { return true }
            }
            if isUnreadBadgeToken(compact) { return true }
        }

        // 3) 底部输入框 / Home Indicator 区域（maxY <= 0.075）：按住说话、发送、输入占位符。
        if box.maxY <= 0.075 {
            let composerExactNoise: Set<String> = [
                "按住说话", "松开发送", "发送", "发消息", "输入消息", "输入消息...",
                "说点什么", "说点什么...", "语音", "表情", "照片", "拍摄", "文件",
                "send", "message", "typeamessage", "return", "换行", "空格"
            ]
            if composerExactNoise.contains(lower) { return true }
            if lower.contains("按住说话") || lower.hasPrefix("输入") && compact.count <= 8 {
                return true
            }
        }

        return false
    }

    private static func isStatusBarToken(_ lowerCompact: String) -> Bool {
        // 信号/网络/电量：5G / 4G / LTE / Wi-Fi / WLAN / 85% / 中国移动 等
        let statusExact: Set<String> = [
            "5g", "4g", "3g", "lte", "wifi", "wi-fi", "wlan", "sos", "无服务", "中国移动", "中国联通", "中国电信"
        ]
        if statusExact.contains(lowerCompact) { return true }
        if lowerCompact.hasSuffix("%") {
            let digits = lowerCompact.dropLast()
            if !digits.isEmpty && digits.count <= 3 && digits.allSatisfy(\.isNumber) {
                return true
            }
        }
        // 纯时钟格式 HH:mm（如 09:41 / 21:30）
        if isClockTimeToken(lowerCompact) { return true }
        return false
    }

    private static func isClockTimeToken(_ token: String) -> Bool {
        let parts = token.split(separator: ":")
        guard parts.count == 2,
              parts[0].count >= 1, parts[0].count <= 2,
              parts[1].count == 2,
              parts[0].allSatisfy(\.isNumber),
              parts[1].allSatisfy(\.isNumber),
              let h = Int(parts[0]), let m = Int(parts[1]) else {
            return false
        }
        return (0...23).contains(h) && (0...59).contains(m)
    }

    private static func isUnreadBadgeToken(_ compact: String) -> Bool {
        // 形如 "(12)"、"（99+）"、"微信(12)"、"99+"
        if compact.hasSuffix("+") {
            let digits = compact.dropLast()
            if !digits.isEmpty && digits.count <= 3 && digits.allSatisfy(\.isNumber) { return true }
        }
        if (compact.hasPrefix("(") && compact.hasSuffix(")"))
            || (compact.hasPrefix("（") && compact.hasSuffix("）")) {
            let inner = compact.dropFirst().dropLast()
            if !inner.isEmpty && inner.count <= 4 && inner.allSatisfy({ $0.isNumber || $0 == "+" }) {
                return true
            }
        }
        if compact.hasPrefix("微信(") || compact.hasPrefix("微信（") || compact.hasPrefix("消息(") || compact.hasPrefix("消息（") {
            return compact.count <= 10
        }
        return false
    }

    /// 长聊天截屏智能上下文裁剪：从最新消息向前倒序保留高相关对话轮次，
    /// 严守 `maxMessages` 与 `maxChars` 预算；始终确保最新一条消息（尤其是对方最后一句）不被截丢。
    static func cropChatMessages(
        _ messages: [ChatMessage],
        maxMessages: Int = 30,
        maxChars: Int = defaultMaxReplyTranscriptChars
    ) -> [ChatMessage] {
        guard !messages.isEmpty else { return [] }
        let msgCap = max(1, maxMessages)
        let charCap = max(80, maxChars)

        let tailCandidates = Array(messages.suffix(msgCap))
        var keptReversed: [ChatMessage] = []
        keptReversed.reserveCapacity(tailCandidates.count)
        var usedChars = 0

        for msg in tailCandidates.reversed() {
            let prefixCost = (msg.side == .me ? 3 : 4) // "我: " / "对方: "
            let lineCost = prefixCost + msg.text.count + (keptReversed.isEmpty ? 0 : 1)
            if usedChars + lineCost <= charCap {
                keptReversed.append(msg)
                usedChars += lineCost
            } else if keptReversed.isEmpty {
                // 最新单条消息本身就超过预算：保留末尾最核心提问/结论，避免空白。
                let allowedTextChars = max(20, charCap - prefixCost - 1)
                let clipped = "…" + String(msg.text.suffix(allowedTextChars))
                keptReversed.append(ChatMessage(side: msg.side, text: clipped))
                break
            } else {
                break
            }
        }

        return keptReversed.reversed()
    }

    /// Vision 回调里就地提取的一行(observation 本身非 Sendable,不能跨隔离带出来)。
    private struct ChatLine: Sendable {
        let text: String
        let box: CGRect
        let side: ChatMessage.Side
    }

    /// 计算考虑 EXIF 方向后的有效视觉宽高比。
    static func effectiveAspectRatio(
        width: Int,
        height: Int,
        orientation: CGImagePropertyOrientation = .up
    ) -> Double {
        guard width > 0, height > 0 else { return 0 }
        switch orientation {
        case .left, .leftMirrored, .right, .rightMirrored:
            return Double(height) / Double(width)
        default:
            return Double(width) / Double(height)
        }
    }

    /// 宽屏双栏分割检测：在 `x ∈ [0.28, 0.52]` 区间构建 100-bin 水平覆盖直方图，
    /// 寻找贯穿全高且无（或 `< 5%`）文本框穿越的最宽垂直空白槽 `splitX`；
    /// 仅当左右两栏均至少包含 3 条文本块时才确认命中双栏聊天布局。
    static func detectSplitPaneDivider(
        boxes: [TextBox],
        imageAspectRatio: Double
    ) -> CGFloat? {
        guard imageAspectRatio >= splitPaneAspectRatioThreshold, boxes.count >= 6 else {
            return nil
        }

        let binCount = 100
        var coverage = [Int](repeating: 0, count: binCount)
        for item in boxes {
            let minX = max(0, min(1, item.box.minX))
            let maxX = max(0, min(1, item.box.maxX))
            guard maxX > minX else { continue }
            let startBin = max(0, min(binCount - 1, Int(floor(minX * Double(binCount)))))
            let endBin = max(startBin, min(binCount - 1, Int(ceil(maxX * Double(binCount))) - 1))
            for bin in startBin...endBin {
                coverage[bin] += 1
            }
        }

        let searchStart = 28
        let searchEnd = 52
        let maxAllowedCrossings = Double(boxes.count) * 0.05

        var bestRunStart = -1
        var bestRunLength = 0
        var currentRunStart = -1
        var currentRunLength = 0

        for bin in searchStart...searchEnd {
            let isValley = coverage[bin] == 0 || Double(coverage[bin]) < maxAllowedCrossings
            if isValley {
                if currentRunStart < 0 {
                    currentRunStart = bin
                    currentRunLength = 1
                } else {
                    currentRunLength += 1
                }
                if currentRunLength > bestRunLength {
                    bestRunStart = currentRunStart
                    bestRunLength = currentRunLength
                }
            } else {
                currentRunStart = -1
                currentRunLength = 0
            }
        }

        // 至少 2% 宽度的空白槽才视为真正的分栏分割线，避免正文内部偶然空隙误判。
        guard bestRunStart >= 0, bestRunLength >= 2 else { return nil }
        let splitX = (CGFloat(bestRunStart) + CGFloat(bestRunLength) * 0.5) / CGFloat(binCount)

        let leftCount = boxes.filter { $0.box.maxX <= splitX + 0.02 }.count
        let rightCount = boxes.filter { $0.box.minX >= splitX - 0.02 }.count
        guard leftCount >= 3, rightCount >= 3 else { return nil }

        return splitX
    }

    /// 纯函数聊天对话解析：支持单栏与宽屏双栏（自动过滤状态栏/导航栏/输入栏噪点及左侧联系人列表，并将右栏局部坐标重归一化到 `[0, 1]`）。
    static func parseChatMessages(
        from boxes: [TextBox],
        imageAspectRatio: Double,
        stripChromeNoise: Bool = true
    ) -> (messages: [ChatMessage], splitX: CGFloat?) {
        let validBoxes = boxes.compactMap { item -> TextBox? in
            guard item.confidence > 0.3 else { return nil }
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let normalized = TextBox(text: trimmed, box: item.box, confidence: item.confidence)
            if stripChromeNoise && isSystemChromeNoise(normalized) { return nil }
            return normalized
        }
        guard !validBoxes.isEmpty else { return ([], nil) }

        let splitX = detectSplitPaneDivider(boxes: validBoxes, imageAspectRatio: imageAspectRatio)
        let activeBoxes: [TextBox]
        if let splitX {
            activeBoxes = validBoxes.filter { $0.box.minX >= splitX - 0.02 }
        } else {
            activeBoxes = validBoxes
        }

        var lines: [ChatLine] = []
        lines.reserveCapacity(activeBoxes.count)
        for item in activeBoxes {
            let box = item.box
            let leftGap: CGFloat
            let rightGap: CGFloat
            if let splitX {
                let paneWidth = max(0.01, 1.0 - splitX)
                let localMinX = max(0, min(1, (box.minX - splitX) / paneWidth))
                let localMaxX = max(0, min(1, (box.maxX - splitX) / paneWidth))
                leftGap = localMinX
                rightGap = 1.0 - localMaxX
            } else {
                leftGap = box.minX
                rightGap = 1.0 - box.maxX
            }
            // 两边距离差太小视为居中(时间戳「昨天 14:32」、撤回/入群提示),不算发言。
            guard abs(leftGap - rightGap) > 0.08 else { continue }
            lines.append(ChatLine(text: item.text, box: box, side: leftGap < rightGap ? .other : .me))
        }
        guard !lines.isEmpty else { return ([], splitX) }

        // 顶部 → 底部排序后,同侧、纵向间距小于约 1.2 行高的行合并(长气泡内自动换行)。
        var sorted = lines
        sorted.sort { $0.box.maxY > $1.box.maxY }
        var messages: [ChatMessage] = []
        var lastBottom: CGFloat = .greatestFiniteMagnitude
        for line in sorted {
            let gap = lastBottom - line.box.maxY
            let lineHeight = max(line.box.height, 0.012)
            if var last = messages.last, last.side == line.side, gap < lineHeight * 1.2 {
                last.text += line.text
                messages[messages.count - 1] = last
            } else {
                messages.append(ChatMessage(side: line.side, text: line.text))
            }
            lastBottom = line.box.minY
        }
        return (messages, splitX)
    }

    /// 纯函数单遍截屏回复构造：先尝试带发言人聊天解析（自动去系统噪点 + 优先保留最近高相关对话轮次）；
    /// 非聊天界面时直接复用同一批文本框拼平铺文本并按字符预算保留末尾核心内容。
    static func buildScreenshotReply(
        from boxes: [TextBox],
        imageAspectRatio: Double,
        maxMessages: Int = 30,
        maxTranscriptChars: Int = defaultMaxReplyTranscriptChars,
        stripChromeNoise: Bool = true
    ) -> ScreenshotReplyResult? {
        let validBoxes = boxes.compactMap { item -> TextBox? in
            guard item.confidence > 0.3 else { return nil }
            let trimmed = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return nil }
            let normalized = TextBox(text: trimmed, box: item.box, confidence: item.confidence)
            if stripChromeNoise && isSystemChromeNoise(normalized) { return nil }
            return normalized
        }
        guard !validBoxes.isEmpty else { return nil }

        let parsed = parseChatMessages(
            from: validBoxes,
            imageAspectRatio: imageAspectRatio,
            stripChromeNoise: false
        )
        if parsed.messages.contains(where: { $0.side == .other }) {
            let cropped = cropChatMessages(
                parsed.messages,
                maxMessages: max(1, maxMessages),
                maxChars: max(80, maxTranscriptChars)
            )
            return ScreenshotReplyResult(
                isChatConversation: true,
                messages: cropped,
                transcript: chatTranscript(cropped),
                usedSplitPaneFocus: parsed.splitX != nil,
                detectedSplitX: parsed.splitX
            )
        }

        // 回退平铺文本：若已识别双栏结构，优先聚焦右侧主内容区，否则按阅读顺序拼接全部文本。
        let focused: [TextBox]
        if let splitX = parsed.splitX {
            let rightPane = validBoxes.filter { $0.box.minX >= splitX - 0.02 }
            focused = rightPane.isEmpty ? validBoxes : rightPane
        } else {
            focused = validBoxes
        }
        let ordered = focused.sorted { lhs, rhs in
            if abs(lhs.box.maxY - rhs.box.maxY) > 0.012 {
                return lhs.box.maxY > rhs.box.maxY
            }
            return lhs.box.minX < rhs.box.minX
        }
        let joined = ordered.map(\.text)
            .joined(separator: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !joined.isEmpty else { return nil }

        let budget = max(80, maxTranscriptChars)
        let plain: String
        if joined.count > budget {
            plain = "…" + String(joined.suffix(budget - 1))
        } else {
            plain = joined
        }

        return ScreenshotReplyResult(
            isChatConversation: false,
            messages: [],
            transcript: plain,
            usedSplitPaneFocus: parsed.splitX != nil,
            detectedSplitX: parsed.splitX
        )
    }

    /// 单遍 Vision 文本块提取（GPU 优先，受限沙箱自动降级 CPU）。
    private static func extractTextBoxes(
        in cgImage: CGImage,
        orientation: CGImagePropertyOrientation = .up
    ) async throws -> [TextBox] {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                func perform(cpuOnly: Bool) throws -> [TextBox] {
                    let request = VNRecognizeTextRequest()
                    request.recognitionLevel = .accurate
                    request.recognitionLanguages = ["zh-Hans", "zh-Hant", "en-US"]
                    request.usesLanguageCorrection = true
                    if cpuOnly {
                        applyCPUComputeDevice(to: request)
                    }
                    let handler = VNImageRequestHandler(cgImage: cgImage, orientation: orientation, options: [:])
                    try handler.perform([request])
                    let observations = request.results ?? []
                    var boxes: [TextBox] = []
                    boxes.reserveCapacity(observations.count)
                    for obs in observations {
                        guard let candidate = obs.topCandidates(1).first else { continue }
                        let text = candidate.string.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !text.isEmpty else { continue }
                        boxes.append(TextBox(text: text, box: obs.boundingBox, confidence: candidate.confidence))
                    }
                    return boxes
                }

                do {
                    continuation.resume(returning: try perform(cpuOnly: false))
                } catch {
                    do {
                        continuation.resume(returning: try perform(cpuOnly: true))
                    } catch {
                        continuation.resume(throwing: error)
                    }
                }
            }
        }
    }

    /// 单遍 Vision 截屏回复识别：一次推理同时完成双栏聊天解析与非聊天平铺回退。
    static func recognizeScreenshotForReply(
        in cgImage: CGImage,
        orientation: CGImagePropertyOrientation = .up,
        maxMessages: Int = 30
    ) async throws -> ScreenshotReplyResult {
        let boxes = try await extractTextBoxes(in: cgImage, orientation: orientation)
        let aspectRatio = effectiveAspectRatio(width: cgImage.width, height: cgImage.height, orientation: orientation)
        guard let result = buildScreenshotReply(from: boxes, imageAspectRatio: aspectRatio, maxMessages: maxMessages) else {
            throw OCRError.noText
        }
        return result
    }

    /// 对聊天界面的图片做「带发言人」的识别:
    /// 聊天 app 通行布局是 对方气泡靠左、自己的气泡靠右,据此把每个文本块归边;
    /// 宽屏双栏截图会自动识别垂直分割线并聚焦右侧聊天窗重归一化坐标;
    /// 基本居中的(时间戳、撤回提示)跳过;同侧纵向相邻的行合并成一条消息。
    /// 一条带边的消息都没有(不是聊天界面)时抛 `noText`,调用方可回退平铺 OCR。
    static func recognizeChatMessages(in cgImage: CGImage,
                                      orientation: CGImagePropertyOrientation = .up) async throws -> [ChatMessage] {
        let boxes = try await extractTextBoxes(in: cgImage, orientation: orientation)
        let aspectRatio = effectiveAspectRatio(width: cgImage.width, height: cgImage.height, orientation: orientation)
        let parsed = parseChatMessages(from: boxes, imageAspectRatio: aspectRatio)
        guard !parsed.messages.isEmpty else { throw OCRError.noText }
        return parsed.messages
    }

    /// 把消息列表拼成给模型看的转录文本(「我:/对方:」逐行)。
    static func chatTranscript(_ messages: [ChatMessage]) -> String {
        messages.map { ($0.side == .me ? "我: " : "对方: ") + $0.text }
            .joined(separator: "\n")
    }

    #if os(iOS)
    /// iOS:对一张 `UIImage` 做识别(保留 EXIF 旋转)。
    static func recognizeText(in image: UIImage) async throws -> String {
        guard let cgImage = image.cgImage else { throw OCRError.invalidImage }
        return try await recognizeText(in: cgImage, orientation: image.cgImageOrientation)
    }

    /// iOS:对聊天截图做带发言人的识别(保留 EXIF 旋转)。
    static func recognizeChatMessages(in image: UIImage) async throws -> [ChatMessage] {
        guard let cgImage = image.cgImage else { throw OCRError.invalidImage }
        return try await recognizeChatMessages(in: cgImage, orientation: image.cgImageOrientation)
    }

    /// iOS:单遍截屏回复识别（一次 Vision 推理同时支持双栏聊天与平铺回退，守住键盘 48MB 内存墙）。
    static func recognizeScreenshotForReply(in image: UIImage, maxMessages: Int = 30) async throws -> ScreenshotReplyResult {
        guard let cgImage = image.cgImage else { throw OCRError.invalidImage }
        return try await recognizeScreenshotForReply(
            in: cgImage,
            orientation: image.cgImageOrientation,
            maxMessages: maxMessages
        )
    }
    #elseif os(macOS)
    /// macOS:对一张 `NSImage` 做识别。
    static func recognizeText(in image: NSImage) async throws -> String {
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw OCRError.invalidImage
        }
        return try await recognizeText(in: cgImage, orientation: .up)
    }
    #endif
}

#if os(iOS)
private extension UIImage {
    /// 把 `UIImage.imageOrientation` 映射成 Vision/CoreImage 用的 `CGImagePropertyOrientation`,
    /// 否则相机/相册里带 EXIF 旋转的照片会被横着识别,准确率骤降。
    var cgImageOrientation: CGImagePropertyOrientation {
        switch imageOrientation {
        case .up:            return .up
        case .down:          return .down
        case .left:          return .left
        case .right:         return .right
        case .upMirrored:    return .upMirrored
        case .downMirrored:  return .downMirrored
        case .leftMirrored:  return .leftMirrored
        case .rightMirrored: return .rightMirrored
        @unknown default:    return .up
        }
    }
}
#endif
