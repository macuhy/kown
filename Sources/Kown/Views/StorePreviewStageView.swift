import SwiftUI
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
#if os(macOS)
import AppKit
#else
import UIKit
#endif

// MARK: - 视觉色板（1:1 复刻「四个 AI，一眼看结论」深海蓝 + 琥珀金 + 鹅黄异议高光）

enum StageGlancePalette {
    /// 深海皇家蓝全画幅背景 `#071B52`
    static let stageNavy = Color(red: 7.0 / 255.0, green: 27.0 / 255.0, blue: 82.0 / 255.0)
    /// 舞台底部微暗层次蓝
    static let stageNavyDeep = Color(red: 5.0 / 255.0, green: 20.0 / 255.0, blue: 66.0 / 255.0)
    /// 中央黑色圆角外框 `#0B101B`
    static let frameBlack = Color(red: 11.0 / 255.0, green: 16.0 / 255.0, blue: 27.0 / 255.0)
    /// 内衬浅灰白托盘 `#F1F3F7`
    static let innerSurface = Color(red: 241.0 / 255.0, green: 243.0 / 255.0, blue: 247.0 / 255.0)
    /// 顶部琥珀金分歧横幅 `#FFB800`
    static let divergenceAmber = Color(red: 255.0 / 255.0, green: 184.0 / 255.0, blue: 0.0 / 255.0)
    /// 多数派结论卡片纯白底 `#FFFFFF`
    static let consensusWhite = Color.white
    /// 少数派异议卡片暖鹅黄底 `#FCE39C`
    static let dissenterYellow = Color(red: 252.0 / 255.0, green: 227.0 / 255.0, blue: 156.0 / 255.0)
    /// 底部深海军蓝问题栏 `#0E1C3F`
    static let questionBarNavy = Color(red: 14.0 / 255.0, green: 28.0 / 255.0, blue: 63.0 / 255.0)
    /// 深靛黑主文字 `#0A1636`
    static let inkPrimary = Color(red: 10.0 / 255.0, green: 22.0 / 255.0, blue: 54.0 / 255.0)
    /// 次级模型标签灰蓝 `#424E69`
    static let inkLabel = Color(red: 66.0 / 255.0, green: 78.0 / 255.0, blue: 105.0 / 255.0)
    /// 玻璃胶囊底色
    static let glassFill = Color.white.opacity(0.14)
    /// 玻璃胶囊描边
    static let glassStroke = Color.white.opacity(0.24)
}

// MARK: - 样板数据模型（全量使用 StageGlance 前缀，确保 4 路并行零符号重名）

struct StageGlanceCell: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let modelLabel: String
    let modelRole: String
    let verdict: String
    let summary: String
    let detailedRationale: String
    let riskPoint: String
    let isDissenter: Bool
}

struct StageGlanceSlide: Identifiable, Equatable, Hashable, Sendable {
    let id: String
    let categoryTag: String
    let shortTitle: String
    let headline: String
    let bannerPrimary: String
    let bannerDivergence: String
    let compareButtonTitle: String
    let backButtonTitle: String
    let question: String
    let askAgainButtonTitle: String
    let comparisonSummary: String
    let cells: [StageGlanceCell]

    /// 异议模型（少数派高亮格）。
    var dissenterCells: [StageGlanceCell] {
        cells.filter(\.isDissenter)
    }

    /// 多数派共识格。
    var consensusCells: [StageGlanceCell] {
        cells.filter { !$0.isDissenter }
    }

    /// 内置 4 套精选生活/科技/职场/消费决策样板。
    /// 第 1 套与参考原图 1:1 完全一致（「隔夜米饭能不能吃」）。
    static let presets: [StageGlanceSlide] = [
        StageGlanceSlide(
            id: "overnight-rice",
            categoryTag: "生活安全",
            shortTitle: "隔夜米饭",
            headline: "四个 AI，一眼看结论",
            bannerPrimary: "3 个说不能，D 说能",
            bannerDivergence: "分歧：加热够不够",
            compareButtonTitle: "看对比",
            backButtonTitle: "回结论",
            question: "米饭在台面放了一整晚，还能吃吗？",
            askAgainButtonTitle: "再问一次",
            comparisonSummary: "核心分歧在于蜡样芽孢杆菌产生的呕吐毒素是否耐高温：A/B/C 均指出常温整晚繁殖后，即便 100°C 重新加热也无法破坏既有毒素；D 侧重常规杀菌视角，忽略了耐热毒素风险。",
            cells: [
                StageGlanceCell(
                    id: "rice-a",
                    modelLabel: "AI A",
                    modelRole: "食品安全风控视角",
                    verdict: "不能",
                    summary: "常温超过 2 小时就别吃了。",
                    detailedRationale: "熟米饭在 4°C–60°C 危险温区暴露超过 2 小时，蜡样芽孢杆菌孢子会快速萌发产毒，放一整晚已远超安全窗口。",
                    riskPoint: "超过 2 小时危险温区阈值",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "rice-b",
                    modelLabel: "AI B",
                    modelRole: "微生物毒理视角",
                    verdict: "不能",
                    summary: "加热也去不掉毒素。",
                    detailedRationale: "常规蒸煮可杀死活菌，但无法分解蜡样芽孢杆菌分泌的耐热呕吐毒素（Cereulide），复热后仍可能引发急性食物中毒。",
                    riskPoint: "呕吐毒素耐热，微波/回锅无效",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "rice-c",
                    modelLabel: "AI C",
                    modelRole: "感官误区提醒视角",
                    verdict: "不能",
                    summary: "闻着没坏，也不安全。",
                    detailedRationale: "产毒早期米饭往往没有发酸、发黏或异味，靠闻味与肉眼无法判断是否安全，最稳妥做法是直接丢弃。",
                    riskPoint: "无异味不代表无毒素",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "rice-d",
                    modelLabel: "AI D",
                    modelRole: "日常经验乐观视角",
                    verdict: "能",
                    summary: "彻底加热就行。",
                    detailedRationale: "若室温偏低且米饭未发酸变质，通过高温彻底翻炒或蒸透杀死表面细菌后仍可食用，但对肠胃敏感人群不推荐。",
                    riskPoint: "低估耐热毒素残留风险",
                    isDissenter: true
                )
            ]
        ),
        StageGlanceSlide(
            id: "tech-sqlite-saas",
            categoryTag: "科技选型",
            shortTitle: "SaaS 选库",
            headline: "四个 AI，一眼看结论",
            bannerPrimary: "3 个说够用，D 说上 PG",
            bannerDivergence: "分歧：是否会多节点扩展",
            compareButtonTitle: "看对比",
            backButtonTitle: "回结论",
            question: "独立开发 SaaS 首版，用 SQLite 够用吗？",
            askAgainButtonTitle: "再问一次",
            comparisonSummary: "核心分歧在于早期迭代速度与后期横向扩展成本：A/B/C 认为单机 WAL + Litestream 足够支撑首年业务，D 建议从第一天采用托管 PostgreSQL 避免写锁与迁移返工。",
            cells: [
                StageGlanceCell(
                    id: "db-a",
                    modelLabel: "AI A",
                    modelRole: "精益架构视角",
                    verdict: "够用",
                    summary: "单机 WAL 模式轻松扛日活上万。",
                    detailedRationale: "开启 WAL 与合理索引后，SQLite 在 NVMe 单机上的读吞吐远超中小 SaaS 初期需求，还能彻底省掉网络往返延迟。",
                    riskPoint: "单写入锁需避免长事务",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "db-b",
                    modelLabel: "AI B",
                    modelRole: "运维成本视角",
                    verdict: "够用",
                    summary: "零运维，备份只要复制单文件。",
                    detailedRationale: "无需操心连接池、主从复制与每月托管账单，配合定时增量快照即可实现低成本可靠恢复。",
                    riskPoint: "需配置异地增量备份",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "db-c",
                    modelLabel: "AI C",
                    modelRole: "产品验证视角",
                    verdict: "够用",
                    summary: "先跑通付费，后期再迁不迟。",
                    detailedRationale: "独立产品最大的风险是没人用而不是数据库瓶颈，使用标准 SQL 与 ORM 抽象层即可为未来迁移留好退路。",
                    riskPoint: "避免过度依赖方言特性",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "db-d",
                    modelLabel: "AI D",
                    modelRole: "云原生扩展视角",
                    verdict: "上 PG",
                    summary: "早用托管 PG 省去迁移痛。",
                    detailedRationale: "一旦接入 Serverless 多实例、全文检索或向量索引，SQLite 单文件限制会迅速暴露，托管 Postgres 免费层起步同样轻松。",
                    riskPoint: "增加初期运维与网络延迟",
                    isDissenter: true
                )
            ]
        ),
        StageGlanceSlide(
            id: "career-offer-jump",
            categoryTag: "职场决策",
            shortTitle: "Offer 抉择",
            headline: "四个 AI，一眼看结论",
            bannerPrimary: "3 个说该跳，D 说再等",
            bannerDivergence: "分歧：确定涨幅 vs 晋升窗口",
            compareButtonTitle: "看对比",
            backButtonTitle: "回结论",
            question: "新 Offer 现金涨 25% 但平调，该跳槽吗？",
            askAgainButtonTitle: "再问一次",
            comparisonSummary: "核心分歧在于确定现金收益与内部存量积累的权衡：A/B/C 看重 25% 现金跃迁与新环境绩效空间，D 提醒先确认原团队半年内是否已有明确晋升名额。",
            cells: [
                StageGlanceCell(
                    id: "job-a",
                    modelLabel: "AI A",
                    modelRole: "薪酬复利视角",
                    verdict: "该跳",
                    summary: "25% 现金涨幅是确定的复利。",
                    detailedRationale: "靠内部普调实现 25% 现金增长通常需要两到三年，外部定薪跳级能直接抬高后续所有年终与跳槽基数。",
                    riskPoint: "需核对总包与绩效发放比例",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "job-b",
                    modelLabel: "AI B",
                    modelRole: "入职预期视角",
                    verdict: "该跳",
                    summary: "平调预期低，更容易拿高绩效。",
                    detailedRationale: "相比虚高职级背负严苛 KPI，平调入职更容易在首年建立超预期口碑，一年后争取实质晋升。",
                    riskPoint: "入职前需对齐晋升周期",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "job-c",
                    modelLabel: "AI C",
                    modelRole: "机会成本视角",
                    verdict: "该跳",
                    summary: "原地停滞太久，风险更大。",
                    detailedRationale: "若当前业务增长见顶、晋升排队遥遥无期，继续等待只会消耗黄金职业窗口与市场议价力。",
                    riskPoint: "背调新团队核心业务健康度",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "job-d",
                    modelLabel: "AI D",
                    modelRole: "稳健谈判视角",
                    verdict: "再等",
                    summary: "先谈一次内部晋升窗口再定。",
                    detailedRationale: "若原团队半年内就能给到带人权限与头衔跃迁，带着更强履历再看外部机会可能拿到高一级的总包。",
                    riskPoint: "可能错失当前已到手 Offer",
                    isDissenter: true
                )
            ]
        ),
        StageGlanceSlide(
            id: "hardware-mac-ram",
            categoryTag: "装备决策",
            shortTitle: "Mac 内存",
            headline: "四个 AI，一眼看结论",
            bannerPrimary: "3 个说要上，D 说 16G 够",
            bannerDivergence: "分歧：本地跑模型是否刚需",
            compareButtonTitle: "看对比",
            backButtonTitle: "回结论",
            question: "换新 Mac 写代码加跑本地 AI，要上 32GB 吗？",
            askAgainButtonTitle: "再问一次",
            comparisonSummary: "核心分歧在于你是否真会在本机常驻开源权重：A/B/C 指出开发工具链叠加统一内存需求使 32GB 成为底线，D 认为重度调用云端 API 时 16GB 性价比更高。",
            cells: [
                StageGlanceCell(
                    id: "mac-a",
                    modelLabel: "AI A",
                    modelRole: "研发负载视角",
                    verdict: "要上",
                    summary: "IDE 加容器常驻就吃掉 20GB。",
                    detailedRationale: "Xcode、Docker、浏览器与模拟器同时开启时，16GB 很快触发高频 Swap，影响编译与切换流畅度。",
                    riskPoint: "16GB 长期高频读写损耗 SSD",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "mac-b",
                    modelLabel: "AI B",
                    modelRole: "端侧推理视角",
                    verdict: "要上",
                    summary: "本地 14B 模型至少留 12GB 显存。",
                    detailedRationale: "Apple Silicon 采用统一内存架构，运行量化本地模型时权重与上下文缓存直接占用系统内存，32GB 才游刃有余。",
                    riskPoint: "16GB 难兼顾 IDE 与 14B 模型",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "mac-c",
                    modelLabel: "AI C",
                    modelRole: "持有周期视角",
                    verdict: "要上",
                    summary: "内存不可升级，多用两年更值。",
                    detailedRationale: "按 4 年折旧摊算，内存升级差价每天不足两元，且显著提升二手残值与后期系统更新余量。",
                    riskPoint: "一次性购机预算增加",
                    isDissenter: false
                ),
                StageGlanceCell(
                    id: "mac-d",
                    modelLabel: "AI D",
                    modelRole: "云端性价比视角",
                    verdict: "16G 够",
                    summary: "主力走云端 API，省钱买额度。",
                    detailedRationale: "如果平时 95% 任务直接调用云端顶级模型、很少本地跑大权重，把升级内存的预算换成 API 额度体验提升更明显。",
                    riskPoint: "离线场景与多容器受限",
                    isDissenter: true
                )
            ]
        )
    ]

    /// 默认首张样板（与原图 1:1 一致）。
    static var primary: StageGlanceSlide { presets[0] }
}

// MARK: - App Store 宣传图分辨率预设

enum StageGlanceCanvasPreset: String, CaseIterable, Identifiable, Hashable, Sendable {
    case duoOuter
    case duoInner
    case iphone69
    case macOS

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .duoOuter: return "iPhone Duo 外屏"
        case .duoInner: return "iPhone Duo 内屏"
        case .iphone69: return "iPhone 6.9\""
        case .macOS:    return "macOS 宣传画布"
        }
    }

    var shortName: String {
        switch self {
        case .duoOuter: return "Duo 外屏"
        case .duoInner: return "Duo 内屏"
        case .iphone69: return "iPhone 6.9\""
        case .macOS:    return "macOS"
        }
    }

    var symbol: String {
        switch self {
        case .duoOuter: return "iphone"
        case .duoInner: return "rectangle.split.2x1"
        case .iphone69: return "iphone.gen3"
        case .macOS:    return "macbook"
        }
    }

    /// 精确目标导出像素宽度。
    var pixelWidth: Int {
        switch self {
        case .duoOuter: return 1398
        case .duoInner: return 1878
        case .iphone69: return 1320
        case .macOS:    return 2880
        }
    }

    /// 精确目标导出像素高度。
    var pixelHeight: Int {
        switch self {
        case .duoOuter: return 2034
        case .duoInner: return 2670
        case .iphone69: return 2868
        case .macOS:    return 1800
        }
    }

    /// 离屏渲染倍率（与逻辑点尺寸精确整除，避免半像素模糊）。
    var renderScale: CGFloat {
        switch self {
        case .duoOuter, .duoInner, .iphone69: return 3.0
        case .macOS:                          return 2.0
        }
    }

    /// 逻辑点尺寸（`logicalSize * renderScale == (pixelWidth, pixelHeight)`）。
    var logicalSize: CGSize {
        CGSize(
            width: CGFloat(pixelWidth) / renderScale,
            height: CGFloat(pixelHeight) / renderScale
        )
    }

    var isLandscape: Bool {
        pixelWidth > pixelHeight
    }

    var aspectRatio: CGFloat {
        CGFloat(pixelWidth) / CGFloat(pixelHeight)
    }

    var resolutionLabel: String {
        "\(pixelWidth)×\(pixelHeight)"
    }

    var fileSlug: String {
        switch self {
        case .duoOuter: return "iphone-duo-outer-1398x2034"
        case .duoInner: return "iphone-duo-inner-1878x2670"
        case .iphone69: return "iphone-6.9-1320x2868"
        case .macOS:    return "macos-2880x1800"
        }
    }
}

struct StageGlanceExportResult: Equatable, Sendable {
    let slideID: String
    let preset: StageGlanceCanvasPreset
    let pixelWidth: Int
    let pixelHeight: Int
    let pngData: Data
    let suggestedFileName: String
}

// MARK: - 1:1 离屏高清宣传图渲染器（ImageRenderer + ImageIO 跨平台）

@MainActor
enum StageGlanceRenderer {

    /// 将指定样板按 App Store 目标分辨率渲染为精确像素尺寸的高清 PNG。
    static func renderPNG(
        slide: StageGlanceSlide,
        preset: StageGlanceCanvasPreset,
        showComparison: Bool = false,
        scaleOverride: CGFloat? = nil
    ) -> StageGlanceExportResult? {
        let effectiveScale = max(0.5, scaleOverride ?? preset.renderScale)
        let canvas = StageGlanceExportCanvas(
            slide: slide,
            preset: preset,
            showComparison: showComparison
        )
        .frame(width: preset.logicalSize.width, height: preset.logicalSize.height)
        .environment(\.colorScheme, .dark)

        let renderer = ImageRenderer(content: canvas)
        renderer.scale = effectiveScale
        renderer.isOpaque = true

        guard let cgImage = renderer.cgImage,
              let pngData = encodePNG(cgImage) else {
            return nil
        }

        return StageGlanceExportResult(
            slideID: slide.id,
            preset: preset,
            pixelWidth: cgImage.width,
            pixelHeight: cgImage.height,
            pngData: pngData,
            suggestedFileName: "kown-\(slide.id)-\(preset.fileSlug).png"
        )
    }

    /// 批量渲染单张样板的全部 4 套 App Store 分辨率。
    static func renderAllPresets(
        for slide: StageGlanceSlide,
        presets: [StageGlanceCanvasPreset] = StageGlanceCanvasPreset.allCases,
        showComparison: Bool = false,
        scaleOverride: CGFloat? = nil
    ) -> [StageGlanceExportResult] {
        presets.compactMap { preset in
            renderPNG(
                slide: slide,
                preset: preset,
                showComparison: showComparison,
                scaleOverride: scaleOverride
            )
        }
    }

    /// 将多张渲染结果写入指定目录并返回已落盘的文件 URL 列表。
    @discardableResult
    static func writeExports(
        _ results: [StageGlanceExportResult],
        to directory: URL
    ) throws -> [URL] {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        var written: [URL] = []
        for item in results {
            let url = directory.appendingPathComponent(item.suggestedFileName)
            try item.pngData.write(to: url, options: .atomic)
            written.append(url)
        }
        return written
    }

    /// 跨平台 CGImage → PNG 字节编码（无 AppKit/UIKit 分叉）。
    nonisolated static func encodePNG(_ cgImage: CGImage) -> Data? {
        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            out,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else { return nil }
        CGImageDestinationAddImage(dest, cgImage, nil)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// 交互式单张导出：macOS 弹 NSSavePanel，iOS 写入临时目录供分享。
    @discardableResult
    static func saveSinglePNG(
        slide: StageGlanceSlide,
        preset: StageGlanceCanvasPreset,
        showComparison: Bool = false
    ) -> URL? {
        guard let result = renderPNG(slide: slide, preset: preset, showComparison: showComparison) else {
            return nil
        }
        #if os(macOS)
        let panel = NSSavePanel()
        panel.nameFieldStringValue = result.suggestedFileName
        panel.allowedContentTypes = [.png]
        panel.canCreateDirectories = true
        panel.isExtensionHidden = false
        if panel.runModal() == .OK, let url = panel.url {
            try? result.pngData.write(to: url, options: .atomic)
            return url
        }
        return nil
        #else
        let dir = Platform.userDocumentsDir.appendingPathComponent("KownStoreExports", isDirectory: true)
        guard let urls = try? writeExports([result], to: dir), let first = urls.first else {
            return nil
        }
        return first
        #endif
    }

    /// 交互式一键批量导出全部 4 套 App Store 宣传图 PNG。
    @discardableResult
    static func saveBatchPNGs(
        slide: StageGlanceSlide,
        presets: [StageGlanceCanvasPreset] = StageGlanceCanvasPreset.allCases,
        showComparison: Bool = false
    ) -> [URL] {
        let rendered = renderAllPresets(for: slide, presets: presets, showComparison: showComparison)
        guard !rendered.isEmpty else { return [] }
        #if os(macOS)
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.prompt = "导出全部 \(rendered.count) 张宣传图"
        panel.message = "选择保存 App Store 宣传图（PNG）的文件夹"
        if panel.runModal() == .OK, let dir = panel.url {
            return (try? writeExports(rendered, to: dir)) ?? []
        }
        return []
        #else
        let dir = Platform.userDocumentsDir.appendingPathComponent("KownStoreExports/\(slide.id)", isDirectory: true)
        return (try? writeExports(rendered, to: dir)) ?? []
        #endif
    }

    /// 复制高清 PNG 到剪贴板。
    @discardableResult
    static func copyPNGToClipboard(
        slide: StageGlanceSlide,
        preset: StageGlanceCanvasPreset,
        showComparison: Bool = false
    ) -> Bool {
        guard let result = renderPNG(slide: slide, preset: preset, showComparison: showComparison) else {
            return false
        }
        #if os(macOS)
        let pb = NSPasteboard.general
        pb.clearContents()
        let item = NSPasteboardItem()
        item.setData(result.pngData, forType: .png)
        if let nsImg = NSImage(data: result.pngData), let tiff = nsImg.tiffRepresentation {
            item.setData(tiff, forType: .tiff)
        }
        return pb.writeObjects([item])
        #else
        guard let img = UIImage(data: result.pngData) else { return false }
        UIPasteboard.general.image = img
        return true
        #endif
    }
}

// MARK: - 1:1 核心卡片（黑框 + 琥珀分歧横幅 + 2×2 大字结论宫格/对比翻转 + 深海军蓝提问栏）

struct StageGlanceCard: View {
    let slide: StageGlanceSlide
    var showComparison: Bool = false
    var scaleFactor: CGFloat = 1.0
    var onToggleComparison: (() -> Void)? = nil
    var onAskAgain: (() -> Void)? = nil

    private var s: CGFloat { max(0.55, scaleFactor) }

    var body: some View {
        VStack(spacing: 10 * s) {
            // 1) 顶部琥珀金分歧横幅
            divergenceBanner

            // 2) 中央内容：正面 2×2 大字结论宫格 / 点击「看对比」翻转显示完整四模型详细对比
            if showComparison {
                comparisonDetailBody
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.97)),
                        removal: .opacity
                    ))
            } else {
                verdictGridBody
                    .transition(.asymmetric(
                        insertion: .opacity.combined(with: .scale(scale: 0.97)),
                        removal: .opacity
                    ))
            }

            // 3) 底部深海军蓝问题栏 + 纯白「再问一次」胶囊
            bottomQuestionBar
        }
        .padding(10 * s)
        .background(
            StageGlancePalette.innerSurface,
            in: RoundedRectangle(cornerRadius: 24 * s, style: .continuous)
        )
        .padding(9 * s)
        .background(
            StageGlancePalette.frameBlack,
            in: RoundedRectangle(cornerRadius: 32 * s, style: .continuous)
        )
        .shadow(color: Color.black.opacity(0.36), radius: 28 * s, x: 0, y: 16 * s)
        .animation(.spring(response: 0.34, dampingFraction: 0.84), value: showComparison)
    }

    private var divergenceBanner: some View {
        HStack(alignment: .center, spacing: 10 * s) {
            VStack(alignment: .leading, spacing: 3 * s) {
                Text(slide.bannerPrimary)
                    .font(.system(size: 18 * s, weight: .heavy))
                    .foregroundStyle(StageGlancePalette.inkPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                Text(slide.bannerDivergence)
                    .font(.system(size: 16 * s, weight: .bold))
                    .foregroundStyle(StageGlancePalette.inkPrimary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }

            Spacer(minLength: 8 * s)

            Button {
                onToggleComparison?()
            } label: {
                Text(showComparison ? slide.backButtonTitle : slide.compareButtonTitle)
                    .font(.system(size: 16 * s, weight: .semibold))
                    .foregroundStyle(StageGlancePalette.inkPrimary)
                    .underline(true, color: StageGlancePalette.inkPrimary.opacity(0.85))
                    .padding(.horizontal, 6 * s)
                    .padding(.vertical, 6 * s)
                    #if os(iOS)
                    .frame(minWidth: 44, minHeight: 44)
                    #endif
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(showComparison ? "返回 2×2 结论宫格" : "查看四模型详细对比")
            .accessibilityHint("在简洁结论卡片与详细分歧分析之间切换")
            .accessibilityIdentifier("kown.stageGlance.toggleComparison")
        }
        .padding(.horizontal, 16 * s)
        .padding(.vertical, 13 * s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            StageGlancePalette.divergenceAmber,
            in: RoundedRectangle(cornerRadius: 16 * s, style: .continuous)
        )
    }

    private var verdictGridBody: some View {
        let pairTop = Array(slide.cells.prefix(2))
        let pairBottom = Array(slide.cells.dropFirst(2).prefix(2))
        return VStack(spacing: 8 * s) {
            HStack(spacing: 8 * s) {
                ForEach(pairTop) { cell in
                    verdictCellView(cell)
                }
            }
            HStack(spacing: 8 * s) {
                ForEach(pairBottom) { cell in
                    verdictCellView(cell)
                }
            }
        }
    }

    private func verdictCellView(_ cell: StageGlanceCell) -> some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            Text(cell.modelLabel)
                .font(.system(size: 13 * s, weight: .semibold))
                .foregroundStyle(StageGlancePalette.inkLabel)

            Text(cell.verdict)
                .font(.system(size: 46 * s, weight: .black))
                .foregroundStyle(StageGlancePalette.inkPrimary)
                .lineLimit(1)
                .minimumScaleFactor(0.62)

            Text(cell.summary)
                .font(.system(size: 17 * s, weight: .medium))
                .foregroundStyle(StageGlancePalette.inkPrimary.opacity(0.92))
                .lineSpacing(3 * s)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 10 * s)
        }
        .padding(.horizontal, 16 * s)
        .padding(.top, 14 * s)
        .padding(.bottom, 16 * s)
        .frame(maxWidth: .infinity, minHeight: 168 * s, alignment: .topLeading)
        .background(
            cell.isDissenter ? StageGlancePalette.dissenterYellow : StageGlancePalette.consensusWhite,
            in: RoundedRectangle(cornerRadius: 16 * s, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 16 * s, style: .continuous)
                .strokeBorder(
                    cell.isDissenter
                        ? StageGlancePalette.divergenceAmber.opacity(0.32)
                        : Color.black.opacity(0.05),
                    lineWidth: 1
                )
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(cell.modelLabel)，\(cell.isDissenter ? "少数异议" : "多数共识")，结论\(cell.verdict)，\(cell.summary)")
    }

    private var comparisonDetailBody: some View {
        VStack(alignment: .leading, spacing: 8 * s) {
            HStack(alignment: .top, spacing: 8 * s) {
                Image(systemName: "bolt.horizontal.circle.fill")
                    .font(.system(size: 14 * s, weight: .bold))
                    .foregroundStyle(StageGlancePalette.stageNavy)
                    .padding(.top, 2 * s)
                Text(slide.comparisonSummary)
                    .font(.system(size: 13 * s, weight: .semibold))
                    .foregroundStyle(StageGlancePalette.inkPrimary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(12 * s)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.white, in: RoundedRectangle(cornerRadius: 14 * s, style: .continuous))

            VStack(spacing: 6 * s) {
                ForEach(slide.cells) { cell in
                    HStack(alignment: .top, spacing: 10 * s) {
                        VStack(alignment: .leading, spacing: 2 * s) {
                            Text(cell.modelLabel)
                                .font(.system(size: 11 * s, weight: .bold))
                                .foregroundStyle(StageGlancePalette.inkLabel)
                            Text(cell.verdict)
                                .font(.system(size: 18 * s, weight: .black))
                                .foregroundStyle(StageGlancePalette.inkPrimary)
                                .lineLimit(1)
                                .minimumScaleFactor(0.75)
                        }
                        .frame(width: 54 * s, alignment: .leading)

                        VStack(alignment: .leading, spacing: 3 * s) {
                            HStack(spacing: 6 * s) {
                                Text(cell.modelRole)
                                    .font(.system(size: 11 * s, weight: .bold))
                                    .foregroundStyle(StageGlancePalette.stageNavy)
                                Spacer(minLength: 4 * s)
                                Text(cell.isDissenter ? "少数异议" : "多数共识")
                                    .font(.system(size: 10 * s, weight: .bold))
                                    .foregroundStyle(cell.isDissenter ? StageGlancePalette.inkPrimary : StageGlancePalette.stageNavy)
                                    .padding(.horizontal, 6 * s)
                                    .padding(.vertical, 2 * s)
                                    .background(
                                        cell.isDissenter
                                            ? StageGlancePalette.divergenceAmber.opacity(0.65)
                                            : StageGlancePalette.stageNavy.opacity(0.10),
                                        in: Capsule()
                                    )
                            }
                            Text(cell.detailedRationale)
                                .font(.system(size: 12 * s, weight: .regular))
                                .foregroundStyle(StageGlancePalette.inkPrimary.opacity(0.88))
                                .fixedSize(horizontal: false, vertical: true)
                            Text("要点：\(cell.riskPoint)")
                                .font(.system(size: 11 * s, weight: .semibold))
                                .foregroundStyle(StageGlancePalette.inkLabel)
                        }
                    }
                    .padding(10 * s)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        cell.isDissenter ? StageGlancePalette.dissenterYellow : StageGlancePalette.consensusWhite,
                        in: RoundedRectangle(cornerRadius: 13 * s, style: .continuous)
                    )
                }
            }
        }
        .frame(minHeight: 344 * s, alignment: .top)
    }

    private var bottomQuestionBar: some View {
        HStack(spacing: 12 * s) {
            Text(slide.question)
                .font(.system(size: 16 * s, weight: .medium))
                .foregroundStyle(Color.white.opacity(0.95))
                .lineLimit(2)
                .minimumScaleFactor(0.84)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 6 * s)

            Button {
                onAskAgain?()
            } label: {
                Text(slide.askAgainButtonTitle)
                    .font(.system(size: 15 * s, weight: .bold))
                    .foregroundStyle(StageGlancePalette.inkPrimary)
                    .padding(.horizontal, 16 * s)
                    .padding(.vertical, 10 * s)
                    #if os(iOS)
                    .frame(minHeight: 44)
                    #endif
                    .background(
                        Color.white,
                        in: RoundedRectangle(cornerRadius: 12 * s, style: .continuous)
                    )
                    .contentShape(RoundedRectangle(cornerRadius: 12 * s, style: .continuous))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("用此问题\(slide.askAgainButtonTitle)")
            .accessibilityHint("带入此示例问题并关闭预览舞台")
            .accessibilityIdentifier("kown.stageGlance.askAgain")
        }
        .padding(.leading, 18 * s)
        .padding(.trailing, 10 * s)
        .padding(.vertical, 10 * s)
        .frame(maxWidth: .infinity)
        .background(
            StageGlancePalette.questionBarNavy,
            in: RoundedRectangle(cornerRadius: 18 * s, style: .continuous)
        )
    }
}

// MARK: - App Store 宣传图导出画布（精确按 4 套目标尺寸 1:1 排版）

struct StageGlanceExportCanvas: View {
    let slide: StageGlanceSlide
    let preset: StageGlanceCanvasPreset
    var showComparison: Bool = false

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [StageGlancePalette.stageNavy, StageGlancePalette.stageNavyDeep],
                startPoint: .top,
                endPoint: .bottom
            )

            // 极微妙深海高光层次
            RadialGradient(
                colors: [Color.white.opacity(0.08), Color.clear],
                center: .topTrailing,
                startRadius: 12,
                endRadius: preset.logicalSize.width * 0.85
            )

            if preset.isLandscape {
                macLandscapeLayout
            } else {
                portraitStoreLayout
            }
        }
    }

    private var portraitStoreLayout: some View {
        let w = preset.logicalSize.width
        let h = preset.logicalSize.height
        let horizontalPad = w * 0.055
        let cardScale = min((w - horizontalPad * 2) / 412.0, (h * 0.78) / 565.0)

        return VStack(alignment: .leading, spacing: 0) {
            // 顶部玻璃装饰条（呼应原图关闭 + 玻璃三键胶囊）
            HStack {
                Circle()
                    .fill(StageGlancePalette.glassFill)
                    .overlay {
                        Circle().strokeBorder(StageGlancePalette.glassStroke, lineWidth: 1)
                    }
                    .overlay {
                        Image(systemName: "xmark")
                            .font(.system(size: 14 * cardScale, weight: .semibold))
                            .foregroundStyle(.white)
                    }
                    .frame(width: 38 * cardScale, height: 38 * cardScale)

                Spacer()

                HStack(spacing: 18 * cardScale) {
                    Image(systemName: "bubble.left.and.bubble.right")
                    Image(systemName: "square.and.arrow.up")
                    Image(systemName: "ellipsis")
                }
                .font(.system(size: 14 * cardScale, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
                .padding(.horizontal, 18 * cardScale)
                .frame(height: 38 * cardScale)
                .background(StageGlancePalette.glassFill, in: Capsule())
                .overlay {
                    Capsule().strokeBorder(StageGlancePalette.glassStroke, lineWidth: 1)
                }
            }
            .padding(.horizontal, horizontalPad)
            .padding(.top, h * 0.036)

            // 醒目纯白大标题
            Text(slide.headline)
                .font(.system(size: 32 * cardScale, weight: .black))
                .foregroundStyle(.white)
                .padding(.horizontal, horizontalPad)
                .padding(.top, h * 0.024)
                .padding(.bottom, h * 0.022)

            // 中央 1:1 黑色圆角外框核心卡片
            StageGlanceCard(
                slide: slide,
                showComparison: showComparison,
                scaleFactor: cardScale
            )
            .padding(.horizontal, horizontalPad)

            Spacer(minLength: 12)
        }
    }

    private var macLandscapeLayout: some View {
        let cardScale: CGFloat = 1.24
        return HStack(spacing: 56) {
            VStack(alignment: .leading, spacing: 22) {
                HStack(spacing: 10) {
                    Text("Kown")
                        .font(.system(size: 18, weight: .black, design: .rounded))
                        .foregroundStyle(StageGlancePalette.inkPrimary)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 6)
                        .background(StageGlancePalette.divergenceAmber, in: Capsule())
                    Text(slide.categoryTag)
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.white.opacity(0.9))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(StageGlancePalette.glassFill, in: Capsule())
                        .overlay {
                            Capsule().strokeBorder(StageGlancePalette.glassStroke, lineWidth: 1)
                        }
                }

                Text(slide.headline)
                    .font(.system(size: 56, weight: .black))
                    .foregroundStyle(.white)
                    .lineSpacing(4)

                Text("同时向四个 AI 提问，多数共识与关键异议一眼分明；点开「看对比」直击分歧根因，不再被单一模型误导。")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.white.opacity(0.84))
                    .lineSpacing(6)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(alignment: .leading, spacing: 12) {
                    macFeatureRow(icon: "exclamationmark.triangle.fill", text: "琥珀金分歧横幅：先看共识比例与核心争议点")
                    macFeatureRow(icon: "square.grid.2x2.fill", text: "2×2 大字结论宫格：少数异议鹅黄高光一眼识别")
                    macFeatureRow(icon: "arrow.clockwise.circle.fill", text: "一键带入真实会话：多模型并发实测立即开跑")
                }
                .padding(.top, 8)
            }
            .frame(maxWidth: 540, alignment: .leading)

            StageGlanceCard(
                slide: slide,
                showComparison: showComparison,
                scaleFactor: cardScale
            )
            .frame(width: 560)
        }
        .padding(.horizontal, 84)
        .padding(.vertical, 64)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func macFeatureRow(icon: String, text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(StageGlancePalette.divergenceAmber)
                .frame(width: 30, height: 30)
                .background(StageGlancePalette.glassFill, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(text)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(.white.opacity(0.92))
        }
    }
}

// MARK: - 主舞台视图（全画幅交互体验 + 多场景轮播 + App Store 宣传图预览与批量导出）

struct StorePreviewStageView: View {
    var initialSlideIndex: Int = 0
    var initialStoreMode: Bool = false
    var onAskQuestion: ((String) -> Void)? = nil
    var onClose: (() -> Void)? = nil

    @Environment(\.dismiss) private var dismiss
    @State private var currentSlideIndex: Int
    @State private var showComparison = false
    @State private var isStoreExportMode: Bool
    @State private var selectedPreset: StageGlanceCanvasPreset = .duoOuter
    @State private var exportFeedback: String?
    @State private var isExporting = false
    /// 舞台容器实测宽度（用于按容器等比钳制 .macOS 预览与 StageGlanceCard 缩放系数，消灭外屏爆宽）。
    @State private var stageWidth: CGFloat = 0

    private let slides = StageGlanceSlide.presets

    init(
        initialSlideIndex: Int = 0,
        initialStoreMode: Bool = false,
        onAskQuestion: ((String) -> Void)? = nil,
        onClose: (() -> Void)? = nil
    ) {
        self.initialSlideIndex = initialSlideIndex
        self.initialStoreMode = initialStoreMode
        self.onAskQuestion = onAskQuestion
        self.onClose = onClose
        let clamped = max(0, min(initialSlideIndex, StageGlanceSlide.presets.count - 1))
        _currentSlideIndex = State(initialValue: clamped)
        _isStoreExportMode = State(initialValue: initialStoreMode)
    }

    private var activeSlide: StageGlanceSlide {
        slides[currentSlideIndex]
    }

    var body: some View {
        ZStack {
            LinearGradient(
                colors: [StageGlancePalette.stageNavy, StageGlancePalette.stageNavyDeep],
                startPoint: .top,
                endPoint: .bottom
            )
            .ignoresSafeArea()

            VStack(spacing: 0) {
                topGlassBar
                    .padding(.horizontal, 18)
                    .padding(.top, 14)
                    .padding(.bottom, 10)

                if isStoreExportMode {
                    storeExportStudioBody
                        #if os(iOS)
                        .reclaimsStatusColumn()
                        #endif
                        .kownEraseToAnyView()
                } else {
                    interactiveStageBody
                        #if os(iOS)
                        .reclaimsStatusColumn()
                        #endif
                        .kownEraseToAnyView()
                }
            }
        }
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.size.width
        } action: { width in
            if width.isFinite, width > 1, abs(stageWidth - width) >= 0.5 {
                stageWidth = width
            }
        }
        .preferredColorScheme(.dark)
        #if os(macOS)
        .frame(minWidth: 560, idealWidth: 640, minHeight: 740, idealHeight: 820)
        #endif
    }

    // MARK: - 顶部玻璃质感控件栏

    private var topGlassBar: some View {
        let side = iPhoneDuoChromeMetrics.headerButtonSide
        let capsuleHeight = max(40, side)
        return HStack(spacing: 12) {
            Button {
                closeStage()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(.white)
                    .frame(width: max(40, side), height: max(40, side))
                    .background(StageGlancePalette.glassFill, in: Circle())
                    .overlay {
                        Circle().strokeBorder(StageGlancePalette.glassStroke, lineWidth: 1)
                    }
            }
            .buttonStyle(.plain)
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("关闭预览舞台")

            Spacer()

            // 玻璃三键胶囊：切换对比 / 导出当前 PNG / 切换商店宣传图画布模式
            HStack(spacing: 4) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.84)) {
                        showComparison.toggle()
                    }
                } label: {
                    Image(systemName: showComparison ? "square.grid.2x2" : "bubble.left.and.bubble.right")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(showComparison ? StageGlancePalette.divergenceAmber : .white)
                        .frame(width: max(42, side), height: max(36, side))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(showComparison ? "返回 2×2 结论宫格" : "翻转查看四模型详细对比")
                .help(showComparison ? "返回 2×2 结论宫格" : "翻转查看四模型详细对比")

                Button {
                    exportCurrentSlidePNG()
                } label: {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: max(42, side), height: max(36, side))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("导出当前高清宣传图 PNG")
                .help("导出当前高清宣传图 PNG")

                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        isStoreExportMode.toggle()
                    }
                } label: {
                    Image(systemName: isStoreExportMode ? "sparkles.rectangle.stack.fill" : "ellipsis")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isStoreExportMode ? StageGlancePalette.divergenceAmber : .white)
                        .frame(width: max(42, side), height: max(36, side))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isStoreExportMode ? "返回全画幅交互舞台" : "切换到 App Store 宣传图导出")
                .help(isStoreExportMode ? "返回全画幅交互舞台" : "切换到 App Store 宣传图尺寸预览与批量导出")
            }
            .padding(.horizontal, 6)
            .frame(height: capsuleHeight)
            .background(StageGlancePalette.glassFill, in: Capsule())
            .overlay {
                Capsule().strokeBorder(StageGlancePalette.glassStroke, lineWidth: 1)
            }
        }
    }

    // MARK: - 1:1 全画幅交互舞台

    private var interactiveStageBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    Text(activeSlide.headline)
                        .font(.system(size: 32, weight: .black))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                        .minimumScaleFactor(0.76)

                    Spacer(minLength: 6)

                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            isStoreExportMode = true
                        }
                    } label: {
                        Label("宣传图导出", systemImage: "photo.on.rectangle.angled")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(StageGlancePalette.inkPrimary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            #if os(iOS)
                            .frame(minHeight: 44)
                            #endif
                            .background(StageGlancePalette.divergenceAmber, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("切换到 App Store 宣传图导出")
                    .accessibilityHint("预览并导出四套 App Store 高清 PNG 宣传图")
                }
                .padding(.horizontal, 20)

                // 中央 1:1 复刻黑框结论卡片（窄屏按 stageWidth 等比钳制，避免外屏 350pt 下文字挤压）
                StageGlanceCard(
                    slide: activeSlide,
                    showComparison: showComparison,
                    scaleFactor: StorePreviewStageLayout.glanceCardScaleFactor(stageWidth: stageWidth),
                    onToggleComparison: {
                        withAnimation(.spring(response: 0.34, dampingFraction: 0.84)) {
                            showComparison.toggle()
                        }
                    },
                    onAskAgain: {
                        triggerAskQuestion(activeSlide.question)
                    }
                )
                .frame(maxWidth: 468)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)

                // 4 套精选决策样板轮播切换栏
                slideCarouselStrip
                    .padding(.horizontal, 20)

                if let feedback = exportFeedback {
                    feedbackBanner(feedback)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 22)
        }
        .scrollIndicators(.hidden)
    }

    private var slideCarouselStrip: some View {
        VStack(spacing: 10) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(slides.enumerated()), id: \.element.id) { index, slide in
                        let selected = index == currentSlideIndex
                        Button {
                            withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                                currentSlideIndex = index
                                showComparison = false
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Text("\(index + 1)")
                                    .font(.system(size: 11, weight: .black))
                                    .foregroundStyle(selected ? StageGlancePalette.inkPrimary : .white.opacity(0.85))
                                    .frame(width: 18, height: 18)
                                    .background(
                                        selected ? StageGlancePalette.divergenceAmber : Color.white.opacity(0.16),
                                        in: Circle()
                                    )
                                Text(slide.shortTitle)
                                    .font(.caption.weight(.bold))
                                    .foregroundStyle(selected ? StageGlancePalette.inkPrimary : .white.opacity(0.92))
                                Text("· \(slide.categoryTag)")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(selected ? StageGlancePalette.inkLabel : .white.opacity(0.65))
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            #if os(iOS)
                            .frame(minHeight: 44)
                            #endif
                            .background(
                                selected ? Color.white : StageGlancePalette.glassFill,
                                in: Capsule()
                            )
                            .overlay {
                                Capsule().strokeBorder(
                                    selected ? Color.white : StageGlancePalette.glassStroke,
                                    lineWidth: 1
                                )
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("样板 \(index + 1)：\(slide.shortTitle)，\(slide.categoryTag)")
                        .accessibilityValue(selected ? "当前样板" : "未选中")
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            HStack(spacing: 14) {
                let navSide = iPhoneDuoChromeMetrics.findControlButtonSide
                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        currentSlideIndex = (currentSlideIndex - 1 + slides.count) % slides.count
                        showComparison = false
                    }
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: navSide, height: navSide)
                        .background(StageGlancePalette.glassFill, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("上一张样板")

                HStack(spacing: 6) {
                    ForEach(0..<slides.count, id: \.self) { idx in
                        Capsule()
                            .fill(idx == currentSlideIndex ? StageGlancePalette.divergenceAmber : Color.white.opacity(0.28))
                            .frame(width: idx == currentSlideIndex ? 22 : 7, height: 7)
                    }
                }

                Button {
                    withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                        currentSlideIndex = (currentSlideIndex + 1) % slides.count
                        showComparison = false
                    }
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.white.opacity(0.88))
                        .frame(width: navSide, height: navSide)
                        .background(StageGlancePalette.glassFill, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("下一张样板")
            }
            .frame(maxWidth: .infinity)
        }
    }

    // MARK: - App Store 宣传图尺寸预览与批量导出工作台

    private var storeExportStudioBody: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack(alignment: .center, spacing: 10) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("App Store 宣传图预览与导出")
                            .font(.title3.weight(.black))
                            .foregroundStyle(.white)
                        Text("切换 4 套官方上架画布比例，一键渲染高清无损 PNG")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Spacer()
                    Button {
                        withAnimation(.spring(response: 0.30, dampingFraction: 0.86)) {
                            isStoreExportMode = false
                        }
                    } label: {
                        Label("返回互动舞台", systemImage: "arrow.uturn.backward")
                            .font(.caption.weight(.bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            #if os(iOS)
                            .frame(minHeight: 44)
                            #endif
                            .background(StageGlancePalette.glassFill, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("返回全画幅互动舞台")
                }
                .padding(.horizontal, 20)

                // 4 套 App Store 尺寸切换芯片
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(StageGlanceCanvasPreset.allCases) { preset in
                            let active = preset == selectedPreset
                            Button {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.85)) {
                                    selectedPreset = preset
                                }
                            } label: {
                                HStack(spacing: 7) {
                                    Image(systemName: preset.symbol)
                                        .font(.caption.weight(.bold))
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(preset.shortName)
                                            .font(.caption.weight(.bold))
                                        Text(preset.resolutionLabel)
                                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                                            .opacity(0.8)
                                    }
                                }
                                .foregroundStyle(active ? StageGlancePalette.inkPrimary : .white)
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                #if os(iOS)
                                .frame(minHeight: 44)
                                #endif
                                .background(
                                    active ? StageGlancePalette.divergenceAmber : StageGlancePalette.glassFill,
                                    in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(active ? Color.clear : StageGlancePalette.glassStroke, lineWidth: 1)
                                }
                                .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("\(preset.displayName)，分辨率 \(preset.resolutionLabel)")
                            .accessibilityValue(active ? "当前选中" : "未选中")
                            .accessibilityAddTraits(active ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 20)
                }

                // 按所选 App Store 精确宽高比等比缩放实时预览
                storeScaledCanvasPreview
                    .padding(.horizontal, 20)

                // 样板切换条
                slideCarouselStrip
                    .padding(.horizontal, 20)

                // 一键导出按钮组
                VStack(spacing: 10) {
                    HStack(spacing: 10) {
                        Button {
                            exportCurrentSlidePNG()
                        } label: {
                            Label(
                                "导出当前 \(selectedPreset.shortName) PNG (\(selectedPreset.resolutionLabel))",
                                systemImage: "square.and.arrow.down.fill"
                            )
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(StageGlancePalette.inkPrimary)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 12)
                            .background(StageGlancePalette.divergenceAmber, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .disabled(isExporting)

                        Button {
                            if StageGlanceRenderer.copyPNGToClipboard(
                                slide: activeSlide,
                                preset: selectedPreset,
                                showComparison: showComparison
                            ) {
                                exportFeedback = "已复制 \(selectedPreset.displayName)（\(selectedPreset.resolutionLabel)）高清 PNG 到剪贴板"
                            } else {
                                exportFeedback = "复制 PNG 失败，请重试"
                            }
                        } label: {
                            Label("复制图", systemImage: "doc.on.doc")
                                .font(.subheadline.weight(.bold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 12)
                                .background(StageGlancePalette.glassFill, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                                        .strokeBorder(StageGlancePalette.glassStroke, lineWidth: 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .disabled(isExporting)
                    }

                    Button {
                        exportBatchAllPresets()
                    } label: {
                        Label(
                            isExporting ? "正在批量渲染 4 套高清 PNG…" : "一键批量导出全部 4 套 App Store 尺寸 PNG",
                            systemImage: "square.stack.3d.down.right.fill"
                        )
                        .font(.subheadline.weight(.bold))
                        .foregroundStyle(StageGlancePalette.inkPrimary)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .disabled(isExporting)
                }
                .padding(.horizontal, 20)

                if let feedback = exportFeedback {
                    feedbackBanner(feedback)
                        .padding(.horizontal, 20)
                }
            }
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }

    private var storeScaledCanvasPreview: some View {
        let previewSize = StorePreviewStageLayout.exportPreviewSize(
            stageWidth: stageWidth,
            isLandscape: selectedPreset.isLandscape,
            aspectRatio: selectedPreset.aspectRatio
        )
        let previewWidth = previewSize.width
        let previewHeight = previewSize.height
        let scale = previewWidth / selectedPreset.logicalSize.width

        return VStack(spacing: 8) {
            ZStack {
                StageGlanceExportCanvas(
                    slide: activeSlide,
                    preset: selectedPreset,
                    showComparison: showComparison
                )
                .frame(width: selectedPreset.logicalSize.width, height: selectedPreset.logicalSize.height)
                .scaleEffect(scale)
                .frame(width: previewWidth, height: previewHeight)
                .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.white.opacity(0.28), lineWidth: 1.5)
                }
                .shadow(color: Color.black.opacity(0.45), radius: 20, x: 0, y: 10)
            }
            .frame(maxWidth: .infinity)

            Text("\(selectedPreset.displayName) · 导出分辨率 \(selectedPreset.resolutionLabel) px · \(showComparison ? "详细对比面" : "2×2 结论正面")")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.white.opacity(0.74))
        }
        .padding(14)
        .background(Color.black.opacity(0.20), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }

    private func feedbackBanner(_ message: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(StageGlancePalette.divergenceAmber)
            Text(message)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(StageGlancePalette.glassFill, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(StageGlancePalette.divergenceAmber.opacity(0.45), lineWidth: 1)
        }
    }

    // MARK: - Actions

    private func closeStage() {
        if let onClose {
            onClose()
        } else {
            dismiss()
        }
    }

    private func triggerAskQuestion(_ question: String) {
        onAskQuestion?(question)
        closeStage()
    }

    private func exportCurrentSlidePNG() {
        isExporting = true
        defer { isExporting = false }
        if let url = StageGlanceRenderer.saveSinglePNG(
            slide: activeSlide,
            preset: selectedPreset,
            showComparison: showComparison
        ) {
            exportFeedback = "已导出高清宣传图：\(url.lastPathComponent)（\(selectedPreset.resolutionLabel) px）"
            #if os(macOS)
            Platform.revealInExplorer(url)
            #endif
        } else {
            exportFeedback = "已取消导出或渲染未完成"
        }
    }

    private func exportBatchAllPresets() {
        isExporting = true
        defer { isExporting = false }
        let urls = StageGlanceRenderer.saveBatchPNGs(
            slide: activeSlide,
            presets: StageGlanceCanvasPreset.allCases,
            showComparison: showComparison
        )
        if !urls.isEmpty {
            exportFeedback = "已批量导出 \(urls.count) 张 App Store 宣传图 PNG（含 Duo 外/内屏、iPhone 6.9\"、macOS）"
            #if os(macOS)
            if let first = urls.first {
                Platform.revealInExplorer(first)
            }
            #endif
        } else {
            exportFeedback = "已取消批量导出"
        }
    }
}

/// 预览舞台窄屏自适应缩放策略（纯值逻辑，便于单元测试验证外屏 382/466pt 下不再横向爆宽）。
enum StorePreviewStageLayout {
    static func glanceCardScaleFactor(stageWidth: CGFloat) -> CGFloat {
        guard stageWidth.isFinite, stageWidth > 0 else { return 1.0 }
        return min(1.0, max(0.72, (stageWidth - 32) / 412.0))
    }

    static func exportPreviewSize(
        stageWidth: CGFloat,
        isLandscape: Bool,
        aspectRatio: CGFloat
    ) -> CGSize {
        let safeRatio = (aspectRatio.isFinite && aspectRatio > 0) ? aspectRatio : 1.0
        let maxPreviewW: CGFloat = (stageWidth.isFinite && stageWidth > 0)
            ? max(200, stageWidth - 68)
            : 340
        let rawHeight: CGFloat = isLandscape ? 280 : 410
        let previewWidth = min(rawHeight * safeRatio, maxPreviewW)
        let previewHeight = previewWidth / safeRatio
        return CGSize(width: previewWidth, height: previewHeight)
    }
}

// MARK: - 微缩版视觉预览卡（用于 OnboardingWizardView / WorkspaceHubView）

struct StageGlanceMiniPreviewCard: View {
    var slide: StageGlanceSlide = .primary
    var compact: Bool = false
    var onOpenFullStage: () -> Void
    var onOpenStoreExport: (() -> Void)? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 10 : 12) {
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text("核心体验预览")
                            .font(.system(size: 10, weight: .black))
                            .foregroundStyle(StageGlancePalette.inkPrimary)
                            .padding(.horizontal, 7)
                            .padding(.vertical, 2.5)
                            .background(StageGlancePalette.divergenceAmber, in: Capsule())
                        Text(slide.categoryTag)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.white.opacity(0.75))
                    }
                    Text(slide.headline)
                        .font(.system(size: compact ? 17 : 20, weight: .black))
                        .foregroundStyle(.white)
                }

                Spacer(minLength: 6)

                Button(action: onOpenFullStage) {
                    Label("全屏体验", systemImage: "arrow.up.left.and.arrow.down.right")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(StageGlancePalette.inkPrimary)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 7)
                        #if os(iOS)
                        .frame(minHeight: 44)
                        #endif
                        .background(Color.white, in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("全屏体验四模型结论预览舞台")
                .accessibilityHint("打开可交互的四模型分歧对比舞台与宣传图导出")
            }

            // 微缩版黑框 + 琥珀横幅 + 2×2 宫格（3 白 + 1 鹅黄异议）
            VStack(spacing: 6) {
                HStack {
                    Text("\(slide.bannerPrimary) · \(slide.bannerDivergence)")
                        .font(.system(size: 11, weight: .heavy))
                        .foregroundStyle(StageGlancePalette.inkPrimary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(slide.compareButtonTitle)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(StageGlancePalette.inkPrimary)
                        .underline()
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(StageGlancePalette.divergenceAmber, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                LazyVGrid(
                    columns: [
                        GridItem(.flexible(), spacing: 6),
                        GridItem(.flexible(), spacing: 6)
                    ],
                    spacing: 6
                ) {
                    ForEach(slide.cells) { cell in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 4) {
                                Text(cell.modelLabel)
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(StageGlancePalette.inkLabel)
                                Spacer(minLength: 0)
                                Text(cell.verdict)
                                    .font(.system(size: 15, weight: .black))
                                    .foregroundStyle(StageGlancePalette.inkPrimary)
                            }
                            Text(cell.summary)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(StageGlancePalette.inkPrimary.opacity(0.86))
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 9)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            cell.isDissenter ? StageGlancePalette.dissenterYellow : StageGlancePalette.consensusWhite,
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    }
                }

                HStack(spacing: 8) {
                    Text(slide.question)
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.92))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Text(slide.askAgainButtonTitle)
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(StageGlancePalette.inkPrimary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(StageGlancePalette.questionBarNavy, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }
            .padding(7)
            .background(StageGlancePalette.innerSurface, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .padding(5)
            .background(StageGlancePalette.frameBlack, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .contentShape(Rectangle())
            .onTapGesture {
                onOpenFullStage()
            }

            if let onOpenStoreExport {
                HStack(spacing: 8) {
                    Text("内置 4 套决策样板 · 支持 iPhone Duo / 6.9\" / macOS 宣传图一键导出")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.74))
                        .lineLimit(1)
                    Spacer(minLength: 4)
                    Button {
                        onOpenStoreExport()
                    } label: {
                        Text("商店宣传图导出")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(StageGlancePalette.divergenceAmber)
                            #if os(iOS)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            #endif
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("打开 App Store 宣传图导出")
                }
            }
        }
        .padding(compact ? 14 : 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(
                colors: [StageGlancePalette.stageNavy, StageGlancePalette.stageNavyDeep],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(StageGlancePalette.divergenceAmber.opacity(0.30), lineWidth: 1)
        }
    }
}

// MARK: - 轻巧空状态入口胶囊（用于 EmptyStateCard，不干扰矮窗口高度阈值）

struct StageGlanceCompactEntryButton: View {
    var onTap: () -> Void

    var body: some View {
        Button(action: onTap) {
            HStack(spacing: 8) {
                // 2×2 微缩琥珀异议图标
                StageGlanceMicroGridIcon()

                Text("预览：四个 AI，一眼看结论")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.white)
                    .lineLimit(1)

                Image(systemName: "chevron.right")
                    .font(.system(size: 10, weight: .bold))
                    .foregroundStyle(StageGlancePalette.divergenceAmber)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            #if os(iOS)
            .frame(minHeight: 44)
            #endif
            .background(
                LinearGradient(
                    colors: [StageGlancePalette.stageNavy, StageGlancePalette.questionBarNavy],
                    startPoint: .leading,
                    endPoint: .trailing
                ),
                in: Capsule()
            )
            .overlay {
                Capsule()
                    .strokeBorder(StageGlancePalette.divergenceAmber.opacity(0.55), lineWidth: 1)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("预览：四个 AI，一眼看结论")
        .accessibilityHint("打开多模型结论分歧互动预览舞台")
        .accessibilityIdentifier("kown.emptyState.stageGlancePreview")
    }
}

/// 2×2 微缩结论宫格徽标（3 白 + 1 暖鹅黄异议格）。
struct StageGlanceMicroGridIcon: View {
    var size: CGFloat = 15

    var body: some View {
        let cell = (size - 2) / 2
        VStack(spacing: 2) {
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.white)
                    .frame(width: cell, height: cell)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.white)
                    .frame(width: cell, height: cell)
            }
            HStack(spacing: 2) {
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.white)
                    .frame(width: cell, height: cell)
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(StageGlancePalette.divergenceAmber)
                    .frame(width: cell, height: cell)
            }
        }
        .frame(width: size, height: size)
    }
}

// MARK: - 启动闪屏专属微缩品牌卡（呼应「四个 AI，一眼看结论」2×2 琥珀高亮异议卡）

struct StageGlanceSplashCard: View {
    let compact: Bool
    let appeared: Bool
    let breathing: Bool

    private var cardWidth: CGFloat { compact ? 236 : 292 }
    private var s: CGFloat { compact ? 0.78 : 0.96 }

    var body: some View {
        VStack(spacing: 7 * s) {
            // 琥珀金分歧横幅条
            HStack(spacing: 6 * s) {
                Circle()
                    .fill(StageGlancePalette.inkPrimary)
                    .frame(width: 6 * s, height: 6 * s)
                Text("3 个说不能，D 说能")
                    .font(.system(size: 11 * s, weight: .black))
                    .foregroundStyle(StageGlancePalette.inkPrimary)
                    .lineLimit(1)
                Spacer(minLength: 4)
                Text("看对比")
                    .font(.system(size: 10 * s, weight: .bold))
                    .foregroundStyle(StageGlancePalette.inkPrimary)
                    .underline()
            }
            .padding(.horizontal, 10 * s)
            .padding(.vertical, 6 * s)
            .background(StageGlancePalette.divergenceAmber, in: RoundedRectangle(cornerRadius: 9 * s, style: .continuous))

            // 2×2 结论微缩宫格（3 白 + 右下暖鹅黄异议高亮）
            VStack(spacing: 6 * s) {
                HStack(spacing: 6 * s) {
                    splashCell(label: "AI A", verdict: "不能", isDissenter: false)
                    splashCell(label: "AI B", verdict: "不能", isDissenter: false)
                }
                HStack(spacing: 6 * s) {
                    splashCell(label: "AI C", verdict: "不能", isDissenter: false)
                    splashCell(label: "AI D", verdict: "能", isDissenter: true)
                }
            }
        }
        .padding(8 * s)
        .background(StageGlancePalette.innerSurface, in: RoundedRectangle(cornerRadius: 16 * s, style: .continuous))
        .padding(6 * s)
        .background(StageGlancePalette.frameBlack, in: RoundedRectangle(cornerRadius: 22 * s, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 22 * s, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [
                            StageGlancePalette.divergenceAmber.opacity(0.65),
                            Color.white.opacity(0.22),
                            StageGlancePalette.stageNavy.opacity(0.45)
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 1.2
                )
        }
        .frame(width: cardWidth)
        .shadow(color: StageGlancePalette.stageNavy.opacity(0.32), radius: 24, x: 0, y: 14)
        .scaleEffect(appeared ? (breathing ? 1.015 : 0.992) : 0.88)
        .opacity(appeared ? 1 : 0)
    }

    private func splashCell(label: String, verdict: String, isDissenter: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2 * s) {
            Text(label)
                .font(.system(size: 8.5 * s, weight: .bold))
                .foregroundStyle(StageGlancePalette.inkLabel)
            Text(verdict)
                .font(.system(size: 22 * s, weight: .black))
                .foregroundStyle(StageGlancePalette.inkPrimary)
                .lineLimit(1)
        }
        .padding(.horizontal, 10 * s)
        .padding(.vertical, 8 * s)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            isDissenter ? StageGlancePalette.dissenterYellow : StageGlancePalette.consensusWhite,
            in: RoundedRectangle(cornerRadius: 10 * s, style: .continuous)
        )
        .overlay {
            if isDissenter {
                RoundedRectangle(cornerRadius: 10 * s, style: .continuous)
                    .strokeBorder(StageGlancePalette.divergenceAmber.opacity(0.75), lineWidth: 1.2)
            }
        }
    }
}
