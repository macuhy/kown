import CoreGraphics
import CoreText
import Foundation
import ImageIO
import UniformTypeIdentifiers

// MARK: - 朋友圈防折叠风险检测与短文案精炼模型

/// 朋友圈文案折叠风险等级。
enum MomentsFoldRiskLevel: String, Equatable, Comparable, Sendable {
    /// 安全：行数、字数与符号节奏均处于微信朋友圈默认展开阈值内。
    case safe
    /// 临界：接近 6 行 / 100 字折叠红线，建议进一步精炼。
    case caution
    /// 高危：极大概率被微信折叠为「全文」或单行收起。
    case highRisk

    private var rank: Int {
        switch self {
        case .safe: return 0
        case .caution: return 1
        case .highRisk: return 2
        }
    }

    static func < (lhs: MomentsFoldRiskLevel, rhs: MomentsFoldRiskLevel) -> Bool {
        lhs.rank < rhs.rank
    }

    var displayLabel: String {
        switch self {
        case .safe: return "安全 · 不易折叠"
        case .caution: return "临界 · 建议微调"
        case .highRisk: return "高危 · 极易折叠"
        }
    }
}

/// 朋友圈折叠风险单项告警。
struct MomentsFoldRiskIssue: Identifiable, Equatable, Sendable {
    enum Kind: String, Equatable, Sendable {
        case lineCountExceeded
        case characterCountExceeded
        case consecutiveSpecialSymbols
        case denseParagraphs
    }

    let id: String
    let kind: Kind
    let severity: MomentsFoldRiskLevel
    let message: String
}

/// 朋友圈防折叠检测分析结果。
struct MomentsAntiFoldAnalysis: Equatable, Sendable {
    let originalText: String
    /// 有效字符数（不含首尾空白）。
    let characterCount: Int
    /// 手机端折行后的预估视觉行数（按约 18 全角字/行 + 显式换行估算）。
    let visualLineCount: Int
    /// 检测到的最长连续特殊符号/标点/表情序列长度。
    let consecutiveSymbolRunMax: Int
    /// 综合折叠风险等级。
    let riskLevel: MomentsFoldRiskLevel
    /// 具体风险告警列表。
    let issues: [MomentsFoldRiskIssue]

    /// 是否可能触发微信朋友圈折叠。
    var willLikelyFold: Bool { riskLevel != .safe }

    /// 面向 UI 展示的中文简评。
    var summaryText: String {
        if issues.isEmpty {
            return "预估 \(visualLineCount) 行 · \(characterCount) 字 · 满足朋友圈防折叠规范"
        }
        return "预估 \(visualLineCount) 行 · \(characterCount) 字 · \(issues.map(\.message).joined(separator: "；"))"
    }
}

/// 朋友圈防折叠检测与精炼阈值配置。
struct MomentsAntiFoldConfig: Equatable, Sendable {
    /// 安全最大视觉行数（微信朋友圈通常在第 6 行开始折叠，默认安全线为 5 行）。
    var maxVisualLines: Int
    /// 安全最大字符数（默认 96 字以内，确保单屏一眼看完）。
    var maxSafeCharacters: Int
    /// 高危字符数阈值（默认 130 字）。
    var highRiskCharacters: Int
    /// 手机朋友圈单行可容纳的全角等效字符数（iPhone 标准字号约 18 字）。
    var charsPerVisualLine: Double
    /// 允许的最大连续特殊符号长度（超过 3 个如 `🔥🔥🔥!` / `====` 易触发折叠或视觉杂乱）。
    var maxConsecutiveSymbols: Int
    /// SafeShare 脱敏配置（默认开启）。
    var sanitization: ExportSanitizationOptions

    init(
        maxVisualLines: Int = 5,
        maxSafeCharacters: Int = 96,
        highRiskCharacters: Int = 130,
        charsPerVisualLine: Double = 18.0,
        maxConsecutiveSymbols: Int = 3,
        sanitization: ExportSanitizationOptions = .safeDefault
    ) {
        self.maxVisualLines = max(1, maxVisualLines)
        self.maxSafeCharacters = max(20, maxSafeCharacters)
        self.highRiskCharacters = max(self.maxSafeCharacters + 10, highRiskCharacters)
        self.charsPerVisualLine = max(10.0, charsPerVisualLine)
        self.maxConsecutiveSymbols = max(1, maxConsecutiveSymbols)
        self.sanitization = sanitization
    }
}

/// 朋友圈防折叠精炼产物。
struct MomentsRefinedCopyResult: Equatable, Sendable {
    let refinedText: String
    let beforeAnalysis: MomentsAntiFoldAnalysis
    let afterAnalysis: MomentsAntiFoldAnalysis
    let sanitizationReport: ExportSanitizationReport
}

// MARK: - 朋友圈防折叠短文案精炼器

/// 朋友圈防折叠检测与一键短文案精炼引擎。
///
/// 针对微信朋友圈「超 6 行触发全文折叠」「连续营销符号/长粘贴触发单行收起」两大痛点：
/// 1. 精准估算移动端折行后的视觉行数、总字数与连续特殊符号长度；
/// 2. 自动执行 SafeShare 敏感信息脱敏、Markdown 标记清洗、连续特殊符号收敛与自然句界精简，输出即发不折叠短文案。
enum MomentsAntiFoldRefiner {

    /// 分析一段文案的朋友圈折叠风险。
    static func analyze(
        _ text: String,
        config: MomentsAntiFoldConfig = MomentsAntiFoldConfig()
    ) -> MomentsAntiFoldAnalysis {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let charCount = normalized.count
        let visualLines = estimateVisualLines(normalized, charsPerLine: config.charsPerVisualLine)
        let maxSymbolRun = longestConsecutiveSpecialSymbolRun(in: normalized)

        var issues: [MomentsFoldRiskIssue] = []

        if visualLines > config.maxVisualLines {
            let severity: MomentsFoldRiskLevel = visualLines >= config.maxVisualLines + 2 ? .highRisk : .caution
            issues.append(
                MomentsFoldRiskIssue(
                    id: "lines",
                    kind: .lineCountExceeded,
                    severity: severity,
                    message: "预估占 \(visualLines) 行（建议 ≤\(config.maxVisualLines) 行防折叠）"
                )
            )
        }

        if charCount > config.highRiskCharacters {
            issues.append(
                MomentsFoldRiskIssue(
                    id: "chars-high",
                    kind: .characterCountExceeded,
                    severity: .highRisk,
                    message: "正文字数 \(charCount) 字（超出高危阈值 \(config.highRiskCharacters) 字）"
                )
            )
        } else if charCount > config.maxSafeCharacters {
            issues.append(
                MomentsFoldRiskIssue(
                    id: "chars-caution",
                    kind: .characterCountExceeded,
                    severity: .caution,
                    message: "正文字数 \(charCount) 字（建议精炼至 \(config.maxSafeCharacters) 字内）"
                )
            )
        }

        if maxSymbolRun > config.maxConsecutiveSymbols {
            issues.append(
                MomentsFoldRiskIssue(
                    id: "symbols",
                    kind: .consecutiveSpecialSymbols,
                    severity: maxSymbolRun >= config.maxConsecutiveSymbols + 2 ? .highRisk : .caution,
                    message: "存在连续 \(maxSymbolRun) 个特殊符号/表情（易触发折叠判定）"
                )
            )
        }

        let explicitNewlines = normalized.filter { $0 == "\n" }.count
        if explicitNewlines >= config.maxVisualLines {
            issues.append(
                MomentsFoldRiskIssue(
                    id: "newlines",
                    kind: .denseParagraphs,
                    severity: .highRisk,
                    message: "显式换行过多（\(explicitNewlines) 处换行直接触发折叠）"
                )
            )
        }

        let overall = issues.map(\.severity).max() ?? .safe

        return MomentsAntiFoldAnalysis(
            originalText: normalized,
            characterCount: charCount,
            visualLineCount: visualLines,
            consecutiveSymbolRunMax: maxSymbolRun,
            riskLevel: overall,
            issues: issues
        )
    }

    /// 将长文本或 Markdown 一键精炼为不易折叠的朋友圈短文案（自动串联 SafeShare 脱敏）。
    static func refine(
        _ text: String,
        config: MomentsAntiFoldConfig = MomentsAntiFoldConfig()
    ) -> MomentsRefinedCopyResult {
        let before = analyze(text, config: config)

        // 1) SafeShare 脱敏保护
        let sanitized = ExportSanitizer.sanitize(text, options: config.sanitization)

        // 2) 剥离 Markdown 标记与多余代码块
        var working = WeChatArticleFormatter.stripMarkdownSyntax(sanitized.text)

        // 3) 清洗连续特殊符号 / 装饰分隔线 / 重复感叹号与表情
        working = sanitizeConsecutiveSpecialSymbols(working, maxAllowed: min(2, config.maxConsecutiveSymbols))

        // 4) 规范化空白与段落：合并多余空行，保留最多 3 段紧凑短行
        let rawParagraphs = working
            .components(separatedBy: "\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }

        // 先按最多 3 行组装，确保留出视觉余量不触碰 6 行折叠红线
        let maxSegments = max(1, min(3, config.maxVisualLines - 1))
        var mergedLines: [String] = []
        for para in rawParagraphs {
            if mergedLines.count < maxSegments {
                mergedLines.append(para)
            } else if var last = mergedLines.last {
                last += " " + para
                mergedLines[mergedLines.count - 1] = last
            }
        }

        var candidate = mergedLines.joined(separator: "\n")

        // 5) 字符数与视觉行数双重收敛（优先在自然句界截断）
        if candidate.count > config.maxSafeCharacters {
            candidate = smartTrim(candidate, maxChars: config.maxSafeCharacters)
        }

        // 若因换行仍超出安全视觉行数，合并换行后再次校验截断
        if estimateVisualLines(candidate, charsPerLine: config.charsPerVisualLine) > config.maxVisualLines {
            let flattened = candidate
                .components(separatedBy: "\n")
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .filter { !$0.isEmpty }
                .joined(separator: " ")
            let lineBudgetChars = Int(floor(Double(config.maxVisualLines) * config.charsPerVisualLine)) - 4
            let targetChars = min(config.maxSafeCharacters, max(24, lineBudgetChars))
            candidate = smartTrim(flattened, maxChars: targetChars)
        }

        let after = analyze(candidate, config: config)
        return MomentsRefinedCopyResult(
            refinedText: candidate,
            beforeAnalysis: before,
            afterAnalysis: after,
            sanitizationReport: sanitized.report
        )
    }

    /// 从 Kown 多模型轮次提炼一段适合配九宫格组图发布的朋友圈防折叠短文案。
    static func refineFromTurn(
        _ turn: Turn,
        mode: ConversationMode = .council,
        config: MomentsAntiFoldConfig = MomentsAntiFoldConfig()
    ) -> MomentsRefinedCopyResult {
        let topic = turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        let coreConclusion = turn.synthesizedConclusion?.text
            ?? turn.chairSummary
            ?? turn.summaryText
            ?? turn.responses.values.first
            ?? ""

        let cleanTopic = String(WeChatArticleFormatter.stripMarkdownSyntax(topic).prefix(26))
        let cleanCore = WeChatArticleFormatter.stripMarkdownSyntax(coreConclusion)
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        let modelCount = max(1, turn.responses.count)
        let draft: String
        if cleanCore.isEmpty {
            draft = "用 Kown 召集 \(modelCount) 个 AI 聊了「\(cleanTopic)」，配图整理了核心观点。"
        } else {
            draft = "问了 \(modelCount) 个 AI「\(cleanTopic)」：\n\(cleanCore)"
        }
        _ = mode
        return refine(draft, config: config)
    }

    // MARK: - 视觉行数与连续符号检测辅助

    /// 估算微信朋友圈移动端视觉行数（全角汉字/中文标点计 1.0，ASCII/数字计 0.55，空行计 1 行）。
    static func estimateVisualLines(_ text: String, charsPerLine: Double = 18.0) -> Int {
        guard !text.isEmpty else { return 0 }
        let safePerLine = max(10.0, charsPerLine)
        let lines = text.components(separatedBy: "\n")
        var total = 0
        for line in lines {
            if line.isEmpty {
                total += 1
                continue
            }
            var width: Double = 0
            for scalar in line.unicodeScalars {
                if scalar.isASCII {
                    width += 0.55
                } else {
                    width += 1.0
                }
            }
            total += max(1, Int(ceil(width / safePerLine)))
        }
        return total
    }

    /// 检测文本中最长的连续特殊符号/标点/表情序列长度。
    static func longestConsecutiveSpecialSymbolRun(in text: String) -> Int {
        var maxRun = 0
        var currentRun = 0
        for ch in text {
            if isSpecialOrDecorativeSymbol(ch) {
                currentRun += 1
                if currentRun > maxRun { maxRun = currentRun }
            } else {
                currentRun = 0
            }
        }
        return maxRun
    }

    private static func isSpecialOrDecorativeSymbol(_ ch: Character) -> Bool {
        if ch.isWhitespace || ch.isNewline { return false }
        if ch.isLetter || ch.isNumber { return false }
        // 标点、符号、Emoji 等均计入连续特殊符号序列
        return true
    }

    private static func sanitizeConsecutiveSpecialSymbols(_ text: String, maxAllowed: Int) -> String {
        let cap = max(1, maxAllowed)
        var result = ""
        result.reserveCapacity(text.count)
        var runCount = 0

        for ch in text {
            if isSpecialOrDecorativeSymbol(ch) {
                // 过滤常见装饰分割符长串
                if "=-_*~#•★☆◆◇■□●○".contains(ch) && runCount >= 1 {
                    continue
                }
                runCount += 1
                if runCount <= cap {
                    result.append(ch)
                }
            } else {
                runCount = 0
                result.append(ch)
            }
        }
        return result
    }

    private static func smartTrim(_ text: String, maxChars: Int) -> String {
        guard text.count > maxChars else { return text }
        let limit = max(10, maxChars - 1)
        let prefix = String(text.prefix(limit))

        // 优先在后半段寻找自然句末标点，避免生硬腰斩词语
        let minCut = Int(Double(limit) * 0.55)
        let breakChars: Set<Character> = ["。", "！", "？", "；", "!", "?", ";", "\n"]
        let chars = Array(prefix)
        for idx in stride(from: chars.count - 1, through: minCut, by: -1) {
            if breakChars.contains(chars[idx]) {
                return String(chars[0...idx]).trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }

        // 次优在逗号处截断并补省略号
        for idx in stride(from: chars.count - 1, through: minCut, by: -1) {
            if chars[idx] == "，" || chars[idx] == "," || chars[idx] == " " {
                let trimmed = String(chars[0..<idx]).trimmingCharacters(in: .whitespacesAndNewlines)
                return trimmed + "…"
            }
        }

        return prefix.trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}

// MARK: - 朋友圈九宫格 / 四宫格高清切图引擎

/// 朋友圈组图宫格规格。
enum MomentsGridLayout: String, CaseIterable, Identifiable, Sendable {
    /// 2×2 四宫格（4 张正方切片）。
    case grid2x2
    /// 3×3 九宫格（9 张正方切片）。
    case grid3x3

    var id: String { rawValue }

    var rows: Int {
        switch self {
        case .grid2x2: return 2
        case .grid3x3: return 3
        }
    }

    var columns: Int { rows }

    var tileCount: Int { rows * columns }

    var displayName: String {
        switch self {
        case .grid2x2: return "四宫格 (2×2)"
        case .grid3x3: return "九宫格 (3×3)"
        }
    }

    var shortName: String {
        switch self {
        case .grid2x2: return "2×2 四宫格"
        case .grid3x3: return "3×3 九宫格"
        }
    }
}

/// 切片顺序编号角标位置。
enum MomentsBadgePosition: String, CaseIterable, Identifiable, Sendable {
    case topLeading
    case topTrailing
    case bottomLeading
    case bottomTrailing

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .topLeading: return "左上角"
        case .topTrailing: return "右上角"
        case .bottomLeading: return "左下角"
        case .bottomTrailing: return "右下角"
        }
    }
}

/// 九宫格 / 四宫格切图参数。
struct MomentsSliceOptions: Equatable, Sendable {
    /// 宫格布局（2×2 或 3×3）。
    var layout: MomentsGridLayout
    /// 目标单张切片边长像素；`nil` 表示保持原图无损原生像素（居中最大正方形按宫格数整除）。
    var targetTilePixelSize: Int?
    /// 是否在切片角落绘制高清顺序编号角标（如 `01`–`09`），方便按顺序选图发朋友圈。
    var showSequenceBadge: Bool
    /// 编号角标位置。
    var badgePosition: MomentsBadgePosition

    init(
        layout: MomentsGridLayout = .grid3x3,
        targetTilePixelSize: Int? = nil,
        showSequenceBadge: Bool = true,
        badgePosition: MomentsBadgePosition = .bottomTrailing
    ) {
        self.layout = layout
        self.targetTilePixelSize = targetTilePixelSize
        self.showSequenceBadge = showSequenceBadge
        self.badgePosition = badgePosition
    }
}

/// 单张高清正方切片产物。
struct MomentsGridTile: Identifiable, Sendable {
    /// 1-based 顺序编号（四宫格 1...4，九宫格 1...9）。
    let index: Int
    /// 0-based 行号（从上到下）。
    let row: Int
    /// 0-based 列号（从左到右）。
    let column: Int
    /// 切片像素宽度。
    let pixelWidth: Int
    /// 切片像素高度。
    let pixelHeight: Int
    /// 切片 CoreGraphics 位图。
    let cgImage: CGImage
    /// 无损 PNG 编码字节。
    let pngData: Data
    /// 建议导出文件名（如 `moments_3x3_01.png`）。
    let suggestedFileName: String

    var id: Int { index }

    /// 两位顺序编号标签（`01`...`09`）。
    var sequenceBadgeText: String {
        String(format: "%02d", index)
    }
}

/// 九宫格 / 四宫格切图汇总结果。
struct MomentsSliceResult: Sendable {
    let layout: MomentsGridLayout
    let sourcePixelSize: CGSize
    let croppedSquareRect: CGRect
    let tilePixelSize: CGSize
    let tiles: [MomentsGridTile]
}

/// 切图引擎错误类型。
enum MomentsSlicerError: Error, LocalizedError, Equatable, Sendable {
    case invalidSourceImage
    case sourceTooSmall(minRequired: Int)
    case croppingFailed
    case contextCreationFailed
    case pngEncodingFailed

    var errorDescription: String? {
        switch self {
        case .invalidSourceImage:
            return "无法解码源图片数据，请确认图片格式有效。"
        case .sourceTooSmall(let minRequired):
            return "源图片尺寸过小，至少需要 \(minRequired)×\(minRequired) 像素。"
        case .croppingFailed:
            return "CoreGraphics 图像裁切失败。"
        case .contextCreationFailed:
            return "无法创建 CoreGraphics 渲染画布。"
        case .pngEncodingFailed:
            return "无损 PNG 图像编码失败。"
        }
    }
}

/// 基于 CoreGraphics 的朋友圈九宫格 / 四宫格高清切图引擎与多模型总结海报生成器。
///
/// 特点：
/// 1. 任意长宽比大图自动无损居中裁切为最大内切正方形（边长按宫格数对齐，确保每格像素严格一致）；
/// 2. 支持 2×2 四宫格与 3×3 九宫格，可选高清顺序编号角标（`01`–`09`）与目标分辨率输出；
/// 3. 内置纯 CoreGraphics + CoreText 多模型总结海报渲染器，无图像素材时也能一键生成高颜值九宫格组图。
enum MomentsNineGridSlicer {

    // MARK: - 核心切图入口

    /// 从 PNG / JPEG / HEIC 二进制数据解码并切分为 2×2 或 3×3 高清正方切片。
    static func slice(
        imageData: Data,
        options: MomentsSliceOptions = MomentsSliceOptions()
    ) throws -> MomentsSliceResult {
        guard let source = CGImageSourceCreateWithData(imageData as CFData, nil),
              let cgImage = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw MomentsSlicerError.invalidSourceImage
        }
        return try slice(cgImage: cgImage, options: options)
    }

    /// 基于 CoreGraphics 将任意 `CGImage` 无损居中裁切为 2×2 四宫格或 3×3 九宫格高清切片。
    static func slice(
        cgImage: CGImage,
        options: MomentsSliceOptions = MomentsSliceOptions()
    ) throws -> MomentsSliceResult {
        let srcWidth = cgImage.width
        let srcHeight = cgImage.height
        let gridCount = options.layout.columns

        guard srcWidth >= gridCount, srcHeight >= gridCount else {
            throw MomentsSlicerError.sourceTooSmall(minRequired: gridCount)
        }

        // 计算居中最大正方形（边长向下对齐到宫格数的整数倍，保证所有切片像素尺寸完全相等、零误差）
        let rawSide = min(srcWidth, srcHeight)
        let alignedSide = (rawSide / gridCount) * gridCount
        let nativeTileSide = alignedSide / gridCount
        guard alignedSide > 0, nativeTileSide > 0 else {
            throw MomentsSlicerError.sourceTooSmall(minRequired: gridCount)
        }

        let originX = (srcWidth - alignedSide) / 2
        let originY = (srcHeight - alignedSide) / 2
        let croppedSquareRect = CGRect(x: originX, y: originY, width: alignedSide, height: alignedSide)

        let outputTileSide: Int
        if let requested = options.targetTilePixelSize, requested >= 32 {
            outputTileSide = min(requested, 4096)
        } else {
            outputTileSide = nativeTileSide
        }

        let gridTag = options.layout == .grid2x2 ? "2x2" : "3x3"
        var tiles: [MomentsGridTile] = []
        tiles.reserveCapacity(options.layout.tileCount)

        for row in 0..<gridCount {
            for col in 0..<gridCount {
                let tile: MomentsGridTile = try autoreleasepool {
                    let index = row * gridCount + col + 1
                    let tileRect = CGRect(
                        x: originX + col * nativeTileSide,
                        y: originY + row * nativeTileSide,
                        width: nativeTileSide,
                        height: nativeTileSide
                    )

                    guard let rawTile = cgImage.cropping(to: tileRect) else {
                        throw MomentsSlicerError.croppingFailed
                    }

                    let finalTile: CGImage
                    if outputTileSide == nativeTileSide && !options.showSequenceBadge {
                        // 纯无损原像素直出，零重采样
                        finalTile = rawTile
                    } else {
                        finalTile = try renderProcessedTile(
                            rawTile,
                            targetSide: outputTileSide,
                            sequenceIndex: index,
                            totalCount: options.layout.tileCount,
                            showBadge: options.showSequenceBadge,
                            badgePosition: options.badgePosition
                        )
                    }

                    let pngData = try encodePNG(finalTile)
                    let fileName = String(format: "moments_%@_%02d.png", gridTag, index)
                    return MomentsGridTile(
                        index: index,
                        row: row,
                        column: col,
                        pixelWidth: finalTile.width,
                        pixelHeight: finalTile.height,
                        cgImage: finalTile,
                        pngData: pngData,
                        suggestedFileName: fileName
                    )
                }
                tiles.append(tile)
            }
        }

        return MomentsSliceResult(
            layout: options.layout,
            sourcePixelSize: CGSize(width: srcWidth, height: srcHeight),
            croppedSquareRect: croppedSquareRect,
            tilePixelSize: CGSize(width: outputTileSide, height: outputTileSide),
            tiles: tiles
        )
    }

    // MARK: - 组图落盘导出

    /// 将切片组图按顺序号写入目标目录，返回所有已生成的 PNG 文件 URL。
    static func exportTiles(
        _ result: MomentsSliceResult,
        to directoryURL: URL,
        filePrefix: String = "kown_moments"
    ) throws -> [URL] {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let gridTag = result.layout == .grid2x2 ? "2x2" : "3x3"
        let safePrefix = filePrefix
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
        let prefix = safePrefix.isEmpty ? "kown_moments" : safePrefix

        var urls: [URL] = []
        urls.reserveCapacity(result.tiles.count)
        for tile in result.tiles {
            let fileName = String(format: "%@_%@_%02d.png", prefix, gridTag, tile.index)
            let url = directoryURL.appendingPathComponent(fileName)
            try tile.pngData.write(to: url, options: .atomic)
            urls.append(url)
        }
        return urls
    }

    // MARK: - 纯 CoreGraphics 多模型总结海报生成器（可直接送入 2×2 / 3×3 切图）

    /// 生成一张 1:1 高清多模型总结海报（纯 CoreGraphics + CoreText，无 UI 依赖），适合直接切分为朋友圈九宫格/四宫格。
    static func renderSummaryPoster(
        title: String,
        subtitle: String,
        highlights: [String],
        footer: String = "Kown 多模型圆桌 · 原图切分不压糊",
        canvasPixels: Int = 1800,
        accentHex: String = "#1D4ED8"
    ) throws -> CGImage {
        let side = max(360, min(canvasPixels, 3600))
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: side,
            height: side,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw MomentsSlicerError.contextCreationFailed
        }

        let s = CGFloat(side)
        let accent = parseHexColor(accentHex) ?? (r: 0.11, g: 0.31, b: 0.85)

        // 1) 柔和深邃背景渐变
        let bgTop = CGColor(
            colorSpace: colorSpace,
            components: [accent.r * 0.22, accent.g * 0.26, accent.b * 0.42, 1.0]
        )!
        let bgBottom = CGColor(
            colorSpace: colorSpace,
            components: [0.06, 0.09, 0.16, 1.0]
        )!
        if let gradient = CGGradient(colorsSpace: colorSpace, colors: [bgTop, bgBottom] as CFArray, locations: [0.0, 1.0]) {
            ctx.drawLinearGradient(
                gradient,
                start: CGPoint(x: 0, y: s),
                end: CGPoint(x: s, y: 0),
                options: []
            )
        }

        // 2) 装饰性几何网格底纹（切分成九宫格后每格都有细腻视觉层次）
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.055])!)
        ctx.setLineWidth(max(1.5, s * 0.0014))
        for step in 1..<6 {
            let pos = s * CGFloat(step) / 6.0
            ctx.move(to: CGPoint(x: pos, y: 0))
            ctx.addLine(to: CGPoint(x: pos, y: s))
            ctx.move(to: CGPoint(x: 0, y: pos))
            ctx.addLine(to: CGPoint(x: s, y: pos))
        }
        ctx.strokePath()
        ctx.restoreGState()

        // 3) 居中主卡片容器（纯白高对比纸面）
        let outerInset = s * 0.065
        let cardRect = CGRect(
            x: outerInset,
            y: outerInset,
            width: s - outerInset * 2,
            height: s - outerInset * 2
        )
        let cardRadius = s * 0.032
        let cardPath = CGPath(roundedRect: cardRect, cornerWidth: cardRadius, cornerHeight: cardRadius, transform: nil)
        ctx.saveGState()
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.985, 0.990, 0.998, 1.0])!)
        ctx.addPath(cardPath)
        ctx.fillPath()
        ctx.restoreGState()

        // 4) 顶部主题色条
        let barHeight = s * 0.022
        let barRect = CGRect(
            x: cardRect.minX + s * 0.05,
            y: cardRect.maxY - s * 0.075,
            width: s * 0.22,
            height: barHeight
        )
        ctx.saveGState()
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [accent.r, accent.g, accent.b, 1.0])!)
        ctx.addPath(CGPath(roundedRect: barRect, cornerWidth: barHeight / 2, cornerHeight: barHeight / 2, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()

        // 5) 标题、副标题与要点列表（CoreText 自动换行，支持中英文混排）
        let innerX = cardRect.minX + s * 0.055
        let innerWidth = cardRect.width - s * 0.11

        let sanitizedTitle = SocialTextSanitizer.cleanInlineForCard(title)
        let cleanTitle = sanitizedTitle.isEmpty ? "多模型圆桌 · 核心结论" : sanitizedTitle
        drawCoreText(
            SocialTypographyGuard.applyCJKLineBreakPolish(cleanTitle),
            in: CGRect(x: innerX, y: cardRect.maxY - s * 0.24, width: innerWidth, height: s * 0.145),
            fontSize: s * 0.044,
            bold: true,
            color: CGColor(colorSpace: colorSpace, components: [0.06, 0.10, 0.18, 1.0])!,
            context: ctx
        )

        let cleanSubtitle = SocialTextSanitizer.cleanInlineForCard(subtitle)
        if !cleanSubtitle.isEmpty {
            drawCoreText(
                SocialTypographyGuard.applyCJKLineBreakPolish(cleanSubtitle),
                in: CGRect(x: innerX, y: cardRect.maxY - s * 0.31, width: innerWidth, height: s * 0.065),
                fontSize: s * 0.024,
                bold: false,
                color: CGColor(colorSpace: colorSpace, components: [accent.r, accent.g, accent.b, 1.0])!,
                context: ctx
            )
        }

        // 要点卡片列表（最多 4 条，均匀分布在画布中部，九宫格切开每张均有内容）
        let visibleHighlights = Array(
            highlights
                .map { SocialTextSanitizer.cleanInlineForCard($0) }
                .filter { !$0.isEmpty }
                .prefix(4)
        )
        let items = visibleHighlights.isEmpty ? ["多模型并行分析，收敛核心共识与关键分歧。"] : visibleHighlights
        let listTopY = cardRect.maxY - s * 0.335
        let listBottomY = cardRect.minY + s * 0.11
        let availableHeight = max(s * 0.2, listTopY - listBottomY)
        let rowGap = s * 0.022
        let rowHeight = (availableHeight - rowGap * CGFloat(max(0, items.count - 1))) / CGFloat(items.count)

        for (idx, item) in items.enumerated() {
            let yTop = listTopY - CGFloat(idx) * (rowHeight + rowGap)
            let boxRect = CGRect(x: innerX, y: yTop - rowHeight, width: innerWidth, height: rowHeight)
            let boxPath = CGPath(roundedRect: boxRect, cornerWidth: s * 0.018, cornerHeight: s * 0.018, transform: nil)
            ctx.saveGState()
            ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.945, 0.962, 0.988, 1.0])!)
            ctx.addPath(boxPath)
            ctx.fillPath()

            // 左侧强调竖条
            let stripe = CGRect(x: boxRect.minX, y: boxRect.minY + rowHeight * 0.18, width: s * 0.008, height: rowHeight * 0.64)
            ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [accent.r, accent.g, accent.b, 0.90])!)
            ctx.addPath(CGPath(roundedRect: stripe, cornerWidth: s * 0.004, cornerHeight: s * 0.004, transform: nil))
            ctx.fillPath()
            ctx.restoreGState()

            let numbered = String(format: "%02d  %@", idx + 1, SocialTypographyGuard.applyCJKLineBreakPolish(item))
            let textInsetX = s * 0.028
            let textInsetY = rowHeight * 0.14
            drawCoreText(
                numbered,
                in: CGRect(
                    x: boxRect.minX + textInsetX,
                    y: boxRect.minY + textInsetY,
                    width: boxRect.width - textInsetX * 1.5,
                    height: rowHeight - textInsetY * 2
                ),
                fontSize: s * 0.024,
                bold: false,
                color: CGColor(colorSpace: colorSpace, components: [0.14, 0.17, 0.23, 1.0])!,
                context: ctx
            )
        }

        // 6) 底部品牌与署名栏
        drawCoreText(
            footer,
            in: CGRect(x: innerX, y: cardRect.minY + s * 0.032, width: innerWidth, height: s * 0.05),
            fontSize: s * 0.020,
            bold: false,
            color: CGColor(colorSpace: colorSpace, components: [0.42, 0.46, 0.54, 1.0])!,
            context: ctx
        )

        guard let output = ctx.makeImage() else {
            throw MomentsSlicerError.contextCreationFailed
        }
        return output
    }

    /// 直接从 Kown 多模型轮次（`Turn`）生成总结海报 `CGImage`。
    static func renderSummaryPoster(
        from turn: Turn,
        mode: ConversationMode = .council,
        canvasPixels: Int = 1800,
        theme: WeChatArticleTheme = .techDeepBlue
    ) throws -> CGImage {
        let title = String(turn.prompt.trimmingCharacters(in: .whitespacesAndNewlines).prefix(34))
        let subtitle = "Kown \(mode.localizedDisplayName)模式 · \(max(1, turn.responses.count)) 模型联合推演"

        let orderedIDs = !turn.panelOrder.isEmpty ? turn.panelOrder : turn.responses.keys.sorted()
        var highlights: [String] = orderedIDs.prefix(4).compactMap { id in
            guard let raw = turn.responses[id]?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
                return nil
            }
            let name = turn.providerSnapshot[id]?.displayName ?? "AI"
            let clean = WeChatArticleFormatter.stripMarkdownSyntax(raw)
                .replacingOccurrences(of: "\n", with: " ")
            let snippet = clean.count > 56 ? String(clean.prefix(56)) + "…" : clean
            return "\(name)：\(snippet)"
        }

        if highlights.isEmpty, let chair = turn.chairSummary, !chair.isEmpty {
            highlights = [String(WeChatArticleFormatter.stripMarkdownSyntax(chair).prefix(70))]
        }

        return try renderSummaryPoster(
            title: title.isEmpty ? "多模型圆桌总结" : title,
            subtitle: subtitle,
            highlights: highlights,
            canvasPixels: canvasPixels,
            accentHex: theme.accentHex
        )
    }

    // MARK: - 内部 CoreGraphics 切片渲染与 PNG 编码

    private static func renderProcessedTile(
        _ tile: CGImage,
        targetSide: Int,
        sequenceIndex: Int,
        totalCount: Int,
        showBadge: Bool,
        badgePosition: MomentsBadgePosition
    ) throws -> CGImage {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: targetSide,
            height: targetSide,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw MomentsSlicerError.contextCreationFailed
        }

        let side = CGFloat(targetSide)
        ctx.interpolationQuality = .high
        ctx.draw(tile, in: CGRect(x: 0, y: 0, width: side, height: side))

        if showBadge {
            drawSequenceBadge(
                index: sequenceIndex,
                totalCount: totalCount,
                in: ctx,
                tileSide: side,
                position: badgePosition,
                colorSpace: colorSpace
            )
        }

        guard let out = ctx.makeImage() else {
            throw MomentsSlicerError.contextCreationFailed
        }
        return out
    }

    private static func drawSequenceBadge(
        index: Int,
        totalCount: Int,
        in ctx: CGContext,
        tileSide: CGFloat,
        position: MomentsBadgePosition,
        colorSpace: CGColorSpace
    ) {
        let margin = max(8, tileSide * 0.045)
        let badgeHeight = max(20, tileSide * 0.115)
        let badgeWidth = max(36, tileSide * 0.21)
        let corner = badgeHeight * 0.45

        let x: CGFloat
        let y: CGFloat
        switch position {
        case .topLeading:
            x = margin
            y = tileSide - margin - badgeHeight
        case .topTrailing:
            x = tileSide - margin - badgeWidth
            y = tileSide - margin - badgeHeight
        case .bottomLeading:
            x = margin
            y = margin
        case .bottomTrailing:
            x = tileSide - margin - badgeWidth
            y = margin
        }

        let pillRect = CGRect(x: x, y: y, width: badgeWidth, height: badgeHeight)
        let pillPath = CGPath(roundedRect: pillRect, cornerWidth: corner, cornerHeight: corner, transform: nil)

        ctx.saveGState()
        ctx.setFillColor(CGColor(colorSpace: colorSpace, components: [0.06, 0.09, 0.16, 0.78])!)
        ctx.addPath(pillPath)
        ctx.fillPath()
        ctx.setStrokeColor(CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.35])!)
        ctx.setLineWidth(max(1, tileSide * 0.004))
        ctx.addPath(pillPath)
        ctx.strokePath()
        ctx.restoreGState()

        let label = "\(index)/\(totalCount)"
        let fontSize = max(11, badgeHeight * 0.56)
        let font = CTFontCreateWithName("Helvetica-Bold" as CFString, fontSize, nil)
        let white = CGColor(colorSpace: colorSpace, components: [1, 1, 1, 0.96])!
        let attrs: [NSAttributedString.Key: Any] = [
            NSAttributedString.Key(kCTFontAttributeName as String): font,
            NSAttributedString.Key(kCTForegroundColorAttributeName as String): white
        ]
        let attrString = NSAttributedString(string: label, attributes: attrs)
        let line = CTLineCreateWithAttributedString(attrString)
        let bounds = CTLineGetBoundsWithOptions(line, .useOpticalBounds)

        let textX = pillRect.midX - bounds.width / 2 - bounds.origin.x
        let textY = pillRect.midY - bounds.height / 2 - bounds.origin.y

        ctx.saveGState()
        ctx.textMatrix = .identity
        ctx.textPosition = CGPoint(x: textX, y: textY)
        CTLineDraw(line, ctx)
        ctx.restoreGState()
    }

    private static func drawCoreText(
        _ text: String,
        in rect: CGRect,
        fontSize: CGFloat,
        bold: Bool,
        color: CGColor,
        context: CGContext
    ) {
        let fontName = bold ? "PingFangSC-Semibold" : "PingFangSC-Regular"
        let minFontSize = max(10, fontSize * 0.64)
        var resolvedFontSize = fontSize

        func buildFramesetter(size: CGFloat) -> (CTFramesetter, Int) {
            let font = CTFontCreateWithName(fontName as CFString, size, nil)
            var lineSpacing = size * 0.32
            let paragraphStyle: CTParagraphStyle = withUnsafePointer(to: &lineSpacing) { spacingPtr in
                let setting = CTParagraphStyleSetting(
                    spec: .lineSpacingAdjustment,
                    valueSize: MemoryLayout<CGFloat>.size,
                    value: spacingPtr
                )
                return withUnsafePointer(to: setting) { settingPtr in
                    CTParagraphStyleCreate(settingPtr, 1)
                }
            }
            let attrs: [NSAttributedString.Key: Any] = [
                NSAttributedString.Key(kCTFontAttributeName as String): font,
                NSAttributedString.Key(kCTForegroundColorAttributeName as String): color,
                NSAttributedString.Key(kCTParagraphStyleAttributeName as String): paragraphStyle
            ]
            let attrStr = NSAttributedString(string: text, attributes: attrs)
            return (CTFramesetterCreateWithAttributedString(attrStr), attrStr.length)
        }

        // 若文本在基准字号下超出容器高度，逐步自适应缩减字号防纵轴裁切溢出
        var (framesetter, length) = buildFramesetter(size: resolvedFontSize)
        while resolvedFontSize > minFontSize {
            let suggested = CTFramesetterSuggestFrameSizeWithConstraints(
                framesetter,
                CFRange(location: 0, length: length),
                nil,
                CGSize(width: rect.width, height: CGFloat.greatestFiniteMagnitude),
                nil
            )
            if suggested.height <= rect.height {
                break
            }
            resolvedFontSize = max(minFontSize, resolvedFontSize * 0.88)
            (framesetter, length) = buildFramesetter(size: resolvedFontSize)
        }

        let path = CGPath(rect: rect, transform: nil)
        let frame = CTFramesetterCreateFrame(framesetter, CFRange(location: 0, length: length), path, nil)

        context.saveGState()
        context.textMatrix = .identity
        CTFrameDraw(frame, context)
        context.restoreGState()
    }

    /// 将 `CGImage` 无损编码为 PNG Data（纯 ImageIO，跨 macOS / iOS）。
    static func encodePNG(_ image: CGImage) throws -> Data {
        let data = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            data as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw MomentsSlicerError.pngEncodingFailed
        }
        CGImageDestinationAddImage(dest, image, nil)
        guard CGImageDestinationFinalize(dest) else {
            throw MomentsSlicerError.pngEncodingFailed
        }
        return data as Data
    }

    private static func parseHexColor(_ hex: String) -> (r: CGFloat, g: CGFloat, b: CGFloat)? {
        let cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).replacingOccurrences(of: "#", with: "")
        guard cleaned.count == 6, let val = UInt64(cleaned, radix: 16) else { return nil }
        let r = CGFloat((val >> 16) & 0xFF) / 255.0
        let g = CGFloat((val >> 8) & 0xFF) / 255.0
        let b = CGFloat(val & 0xFF) / 255.0
        return (r, g, b)
    }
}
