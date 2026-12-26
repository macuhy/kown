import XCTest
import CoreGraphics
import ImageIO
@testable import Kown

/// 覆盖第 4 路「启动引导页 / 空状态互动样板与 App Store 宣传图预览舞台」核心逻辑：
/// 1. 4 套预置样板数据结构完整性与首张样板 1:1 复刻原图文案校验；
/// 2. 4 套 App Store 宣传图画布分辨率与逻辑缩放精确性校验；
/// 3. 离屏高清 PNG 渲染（正面 2×2 结论宫格 + 翻转「看对比」详情面）与批量导出落盘校验；
/// 4. WorkspaceHub 宣传预览舞台工具目录挂载校验。
final class StorePreviewStageTests: XCTestCase {

    // MARK: - 1. 预置样板与首张 1:1 原图文案校验

    func testPrimarySlideMatchesReferenceScreenshotCopyExactly() {
        let primary = StageGlanceSlide.primary
        XCTAssertEqual(primary.id, "overnight-rice")
        XCTAssertEqual(primary.headline, "四个 AI，一眼看结论")
        XCTAssertEqual(primary.bannerPrimary, "3 个说不能，D 说能")
        XCTAssertEqual(primary.bannerDivergence, "分歧：加热够不够")
        XCTAssertEqual(primary.compareButtonTitle, "看对比")
        XCTAssertEqual(primary.question, "米饭在台面放了一整晚，还能吃吗？")
        XCTAssertEqual(primary.askAgainButtonTitle, "再问一次")

        XCTAssertEqual(primary.cells.count, 4)

        let a = primary.cells[0]
        XCTAssertEqual(a.modelLabel, "AI A")
        XCTAssertEqual(a.verdict, "不能")
        XCTAssertEqual(a.summary, "常温超过 2 小时就别吃了。")
        XCTAssertFalse(a.isDissenter)

        let b = primary.cells[1]
        XCTAssertEqual(b.modelLabel, "AI B")
        XCTAssertEqual(b.verdict, "不能")
        XCTAssertEqual(b.summary, "加热也去不掉毒素。")
        XCTAssertFalse(b.isDissenter)

        let c = primary.cells[2]
        XCTAssertEqual(c.modelLabel, "AI C")
        XCTAssertEqual(c.verdict, "不能")
        XCTAssertEqual(c.summary, "闻着没坏，也不安全。")
        XCTAssertFalse(c.isDissenter)

        let d = primary.cells[3]
        XCTAssertEqual(d.modelLabel, "AI D")
        XCTAssertEqual(d.verdict, "能")
        XCTAssertEqual(d.summary, "彻底加热就行。")
        XCTAssertTrue(d.isDissenter)
    }

    func testAllCuratedSlidesHaveFourCellsAndSingleHighlightedDissenter() {
        let slides = StageGlanceSlide.presets
        XCTAssertEqual(slides.count, 4)
        XCTAssertEqual(Set(slides.map(\.id)).count, slides.count)

        for slide in slides {
            XCTAssertEqual(slide.headline, "四个 AI，一眼看结论")
            XCTAssertFalse(slide.categoryTag.isEmpty)
            XCTAssertFalse(slide.shortTitle.isEmpty)
            XCTAssertFalse(slide.bannerPrimary.isEmpty)
            XCTAssertFalse(slide.bannerDivergence.isEmpty)
            XCTAssertFalse(slide.question.isEmpty)
            XCTAssertFalse(slide.comparisonSummary.isEmpty)

            XCTAssertEqual(slide.cells.count, 4, "\(slide.id) 应包含 4 个模型结论格")
            XCTAssertEqual(slide.cells.map(\.modelLabel), ["AI A", "AI B", "AI C", "AI D"])
            XCTAssertEqual(slide.consensusCells.count, 3)
            XCTAssertEqual(slide.dissenterCells.count, 1)
            XCTAssertEqual(slide.dissenterCells.first?.modelLabel, "AI D")

            for cell in slide.cells {
                XCTAssertFalse(cell.verdict.isEmpty)
                XCTAssertFalse(cell.summary.isEmpty)
                XCTAssertFalse(cell.detailedRationale.isEmpty)
                XCTAssertFalse(cell.riskPoint.isEmpty)
            }
        }
    }

    // MARK: - 2. App Store 4 套宣传图分辨率精确校验

    func testAppStoreCanvasPresetsMatchRequiredDimensions() {
        let presets = StageGlanceCanvasPreset.allCases
        XCTAssertEqual(presets.count, 4)

        XCTAssertEqual(StageGlanceCanvasPreset.duoOuter.pixelWidth, 1398)
        XCTAssertEqual(StageGlanceCanvasPreset.duoOuter.pixelHeight, 2034)
        XCTAssertFalse(StageGlanceCanvasPreset.duoOuter.isLandscape)

        XCTAssertEqual(StageGlanceCanvasPreset.duoInner.pixelWidth, 1878)
        XCTAssertEqual(StageGlanceCanvasPreset.duoInner.pixelHeight, 2670)
        XCTAssertFalse(StageGlanceCanvasPreset.duoInner.isLandscape)

        XCTAssertEqual(StageGlanceCanvasPreset.iphone69.pixelWidth, 1320)
        XCTAssertEqual(StageGlanceCanvasPreset.iphone69.pixelHeight, 2868)
        XCTAssertFalse(StageGlanceCanvasPreset.iphone69.isLandscape)

        XCTAssertEqual(StageGlanceCanvasPreset.macOS.pixelWidth, 2880)
        XCTAssertEqual(StageGlanceCanvasPreset.macOS.pixelHeight, 1800)
        XCTAssertTrue(StageGlanceCanvasPreset.macOS.isLandscape)

        // 逻辑尺寸 * 渲染倍率精确等于目标像素，无小数像素裁切
        for preset in presets {
            XCTAssertEqual(
                Int((preset.logicalSize.width * preset.renderScale).rounded()),
                preset.pixelWidth,
                "\(preset.rawValue) 逻辑宽度 × 倍率应精确匹配目标像素宽"
            )
            XCTAssertEqual(
                Int((preset.logicalSize.height * preset.renderScale).rounded()),
                preset.pixelHeight,
                "\(preset.rawValue) 逻辑高度 × 倍率应精确匹配目标像素高"
            )
            XCTAssertEqual(preset.resolutionLabel, "\(preset.pixelWidth)×\(preset.pixelHeight)")
        }
    }

    // MARK: - 3. 高清 PNG 离屏渲染与批量导出落盘校验

    @MainActor
    func testRenderAllAppStorePresetsProducesExactResolutionValidPNGs() throws {
        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        let results = StageGlanceRenderer.renderAllPresets(for: .primary, showComparison: false)
        XCTAssertEqual(results.count, StageGlanceCanvasPreset.allCases.count)

        for result in results {
            XCTAssertEqual(result.slideID, StageGlanceSlide.primary.id)
            XCTAssertEqual(result.pixelWidth, result.preset.pixelWidth)
            XCTAssertEqual(result.pixelHeight, result.preset.pixelHeight)
            XCTAssertGreaterThan(result.pngData.count, 4096)
            XCTAssertEqual(Array(result.pngData.prefix(8)), pngSignature)

            // 通过 ImageIO 解码校验真实图片宽高
            let source = try XCTUnwrap(CGImageSourceCreateWithData(result.pngData as CFData, nil))
            let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
            XCTAssertEqual(cgImage.width, result.preset.pixelWidth, "\(result.preset.rawValue) 渲染 PNG 宽度不符")
            XCTAssertEqual(cgImage.height, result.preset.pixelHeight, "\(result.preset.rawValue) 渲染 PNG 高度不符")
        }

        // 批量落盘校验
        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-stage-glance-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let writtenURLs = try StageGlanceRenderer.writeExports(results, to: tempDir)
        XCTAssertEqual(writtenURLs.count, 4)
        for url in writtenURLs {
            XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
            XCTAssertEqual(url.pathExtension.lowercased(), "png")
            let fileData = try Data(contentsOf: url)
            XCTAssertEqual(Array(fileData.prefix(8)), pngSignature)
        }
    }

    @MainActor
    func testRenderComparisonFlippedFaceProducesValidPNG() throws {
        let flipped = try XCTUnwrap(
            StageGlanceRenderer.renderPNG(
                slide: StageGlanceSlide.presets[1],
                preset: .duoOuter,
                showComparison: true,
                scaleOverride: 1.0
            )
        )
        XCTAssertEqual(flipped.slideID, "tech-sqlite-saas")
        XCTAssertEqual(flipped.pixelWidth, 466)
        XCTAssertEqual(flipped.pixelHeight, 678)
        XCTAssertGreaterThan(flipped.pngData.count, 2048)

        let source = try XCTUnwrap(CGImageSourceCreateWithData(flipped.pngData as CFData, nil))
        let cgImage = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(cgImage.width, 466)
        XCTAssertEqual(cgImage.height, 678)
    }

    // MARK: - 4. WorkspaceHub 入口目录挂载校验

    func testWorkspaceHubIncludesStorePreviewStageToolInMeetingAndDeliverables() {
        XCTAssertTrue(WorkspaceHubTool.allCases.contains(.storePreviewStage))
        XCTAssertEqual(WorkspaceHubTool.storePreviewStage.section, .meetingAndDeliverables)
        XCTAssertTrue(WorkspaceHubSection.meetingAndDeliverables.tools.contains(.storePreviewStage))
        XCTAssertEqual(WorkspaceHubTool.storePreviewStage.title, "宣传预览舞台")
    }
}
