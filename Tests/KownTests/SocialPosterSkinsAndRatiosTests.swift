import CoreGraphics
import Foundation
import SwiftUI
import XCTest
@testable import Kown

/// 覆盖 6 款社交海报主题皮肤、4 大社媒画幅比例（1:1 / 3:4 / 9:16 / 16:9）3× PNG 渲染、
/// 创作者个人 IP 署名与 UserDefaults 持久化、CoreImage 原生二维码生成及配套社媒发帖文案一键生成。
@MainActor
final class SocialPosterSkinsAndRatiosTests: XCTestCase {

    // MARK: - 夹具

    private static let pngSignature = Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])

    private func makeFourModelDebateTurn() -> Turn {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let pB = ProviderConfig(displayName: "Anthropic", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let pC = ProviderConfig(displayName: "Google Gemini", kind: .gemini, model: "gemini-2.5-pro", enabled: true)
        let pD = ProviderConfig(displayName: "DeepSeek", kind: .openAICompatible, model: "deepseek-chat", enabled: true)

        let configs = [pA, pB, pC, pD]
        let snapshot = Dictionary(uniqueKeysWithValues: configs.map { ($0.id.uuidString, $0) })
        let order = configs.map { $0.id.uuidString }

        return Turn(
            prompt: "米饭在台面放了一整晚，还能吃吗？",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: "不能。常温超过 2 小时就别吃了，蜡样芽孢杆菌繁殖很快。",
                pB.id.uuidString: "不能吃。加热也去不掉毒素，直接倒掉更安全。",
                pC.id.uuidString: "不能，闻着没坏，也不安全。",
                pD.id.uuidString: "能。彻底加热就行，充分热透通常问题不大。"
            ],
            providerSnapshot: snapshot,
            panelOrder: order
        )
    }

    private func makeSampleCreatorSignature() -> SocialPosterCreatorSignature {
        SocialPosterCreatorSignature(
            isEnabled: true,
            displayName: "Kown 评测君",
            handle: "kown_ai_lab",
            slogan: "多模型同题实测，一眼看清分歧",
            showQRCode: true,
            shareURLString: "https://kown.app/battles/overnight-rice",
            qrCaption: "扫码看原文"
        )
    }

    // MARK: - 1. 6 款皮肤目录完整性与 WCAG 高对比校验

    func testSixSkinsCatalogCompletenessAndAccessibleContrast() {
        let allSkins = SocialPosterSkinCatalog.allSkins
        XCTAssertEqual(allSkins.count, 6)
        XCTAssertEqual(SocialPosterSkinID.allCases.count, 6)

        let uniqueIDs = Set(allSkins.map(\.id))
        let uniqueNames = Set(allSkins.map(\.name))
        let uniquePrimaryHex = Set(allSkins.map(\.swatchPrimary.hexString))
        XCTAssertEqual(uniqueIDs.count, 6)
        XCTAssertEqual(uniqueNames.count, 6)
        XCTAssertEqual(uniquePrimaryHex.count, 6)

        // 默认皮肤回退与皇家深海蓝品牌色校验
        let royal = SocialPosterSkinCatalog.tokens(for: .royalOcean)
        XCTAssertEqual(royal.canvasGradientTop.hexString, "#071B52")
        XCTAssertEqual(royal.bannerFill.hexString, "#F7B519")
        XCTAssertEqual(royal.dissentCardFill.hexString, "#FCE39C")
        XCTAssertEqual(SocialPosterSkinCatalog.skin(forRawID: "unknown_skin").id, .royalOcean)

        // 全部 6 套皮肤的核心文字/底色组合均满足高对比可读性（WCAG AA >= 4.5）
        for skin in allSkins {
            XCTAssertGreaterThanOrEqual(
                skin.titleInk.contrastRatio(with: skin.canvasGradientTop),
                4.5,
                "\(skin.name) 标题对比度不足"
            )
            XCTAssertGreaterThanOrEqual(
                skin.bannerInkPrimary.contrastRatio(with: skin.bannerFill),
                4.5,
                "\(skin.name) 横幅对比度不足"
            )
            XCTAssertGreaterThanOrEqual(
                skin.majorityInkPrimary.contrastRatio(with: skin.majorityCardFill),
                7.0,
                "\(skin.name) 多数派卡片大字结论对比度不足"
            )
            XCTAssertGreaterThanOrEqual(
                skin.dissentInkPrimary.contrastRatio(with: skin.dissentCardFill),
                7.0,
                "\(skin.name) 少数派异议卡片大字结论对比度不足"
            )
            XCTAssertGreaterThanOrEqual(
                skin.promptBarInk.contrastRatio(with: skin.promptBarFill),
                7.0,
                "\(skin.name) 底部提问栏对比度不足"
            )
        }
    }

    // MARK: - 2. 四画幅像素规范与排版度量验证

    func testAspectRatioSpecsMatchSocialPlatformPixelTargets() {
        XCTAssertEqual(PosterGlanceAspectStyle.allCases.count, 4)

        XCTAssertEqual(PosterGlanceAspectStyle.square1x1.targetPixelSize3x.width, 1080)
        XCTAssertEqual(PosterGlanceAspectStyle.square1x1.targetPixelSize3x.height, 1080)
        XCTAssertEqual(PosterGlanceAspectStyle.square1x1.aspectRatio, 1.0, accuracy: 0.001)

        XCTAssertEqual(PosterGlanceAspectStyle.portrait3x4.targetPixelSize3x.width, 1080)
        XCTAssertEqual(PosterGlanceAspectStyle.portrait3x4.targetPixelSize3x.height, 1440)
        XCTAssertEqual(PosterGlanceAspectStyle.portrait3x4.aspectRatio, 0.75, accuracy: 0.001)

        XCTAssertEqual(PosterGlanceAspectStyle.story9x16.targetPixelSize3x.width, 1080)
        XCTAssertEqual(PosterGlanceAspectStyle.story9x16.targetPixelSize3x.height, 1920)
        XCTAssertEqual(PosterGlanceAspectStyle.story9x16.aspectRatio, 9.0 / 16.0, accuracy: 0.001)

        XCTAssertEqual(PosterGlanceAspectStyle.landscape16x9.targetPixelSize3x.width, 1600)
        XCTAssertEqual(PosterGlanceAspectStyle.landscape16x9.targetPixelSize3x.height, 900)
        XCTAssertEqual(PosterGlanceAspectStyle.landscape16x9.aspectRatio, 16.0 / 9.0, accuracy: 0.001)

        // 16:9 紧凑纯卡片模式启用 1×4 四列横排，大标题海报模式启用左信息+右 2×2 双区排版
        let landscapeCompact = PosterGlanceCanvasMetrics.resolve(
            aspect: .landscape16x9,
            isCompactStyle: true,
            cardCount: 4,
            hasCreatorFooter: false
        )
        XCTAssertEqual(landscapeCompact.gridColumns, 4)

        let landscapeDual = PosterGlanceCanvasMetrics.resolve(
            aspect: .landscape16x9,
            isCompactStyle: false,
            cardCount: 4,
            hasCreatorFooter: true
        )
        XCTAssertEqual(landscapeDual.gridColumns, 2)
    }

    // MARK: - 3. 6 款皮肤 3× PNG 渲染差异性验证

    func testRender3xPNGForAllSixSkinsProducesDistinctValidImages() throws {
        let payload = PosterGlanceBuilder.build(from: makeFourModelDebateTurn(), mode: .council, labelMode: .realModel)
        var renderedDataBySkin: [SocialPosterSkinID: Data] = [:]

        for skinID in SocialPosterSkinID.allCases {
            let options = PosterGlanceRenderOptions(
                style: .royalPoster,
                labelMode: .realModel,
                sanitizePII: true,
                exportScale: 3.0,
                skin: skinID,
                aspectStyle: .portrait3x4
            )
            let output = try XCTUnwrap(
                PosterGlanceRenderer.renderPNG(payload: payload, options: options),
                "皮肤 \(skinID.rawValue) 渲染失败"
            )
            XCTAssertEqual(output.pngData.prefix(8), Self.pngSignature)
            XCTAssertGreaterThan(output.pngData.count, 10_000)
            XCTAssertEqual(output.appliedScale, 3.0, accuracy: 0.001)
            XCTAssertEqual(output.pixelWidth, 1080, accuracy: 2)
            XCTAssertEqual(output.pixelHeight, 1440, accuracy: 2)
            renderedDataBySkin[skinID] = output.pngData
        }

        // 确保 6 套皮肤渲染出的 PNG 图像互不相同
        let uniquePayloads = Set(renderedDataBySkin.values)
        XCTAssertEqual(uniquePayloads.count, 6)
    }

    // MARK: - 4. 四画幅比例（含 16:9 双区与 1×4 紧凑版）精确像素渲染

    func testRender3xPNGForAllFourAspectRatiosMatchesExactPixelsZeroClipping() throws {
        let payload = PosterGlanceBuilder.build(from: makeFourModelDebateTurn(), mode: .council, labelMode: .anonymous)

        for aspect in PosterGlanceAspectStyle.allCases {
            let options = PosterGlanceRenderOptions(
                style: .royalPoster,
                labelMode: .anonymous,
                sanitizePII: true,
                exportScale: 3.0,
                skin: .xhsCreamMagazine,
                aspectStyle: aspect
            )
            let output = try XCTUnwrap(
                PosterGlanceRenderer.renderPNG(payload: payload, options: options),
                "画幅 \(aspect.ratioLabel) 渲染失败"
            )
            let expected = aspect.targetPixelSize3x
            XCTAssertEqual(output.pngData.prefix(8), Self.pngSignature)
            XCTAssertEqual(output.appliedScale, 3.0, accuracy: 0.001)
            XCTAssertEqual(output.pixelWidth, expected.width, accuracy: 2, "\(aspect.ratioLabel) 宽度不符")
            XCTAssertEqual(output.pixelHeight, expected.height, accuracy: 2, "\(aspect.ratioLabel) 高度不符")
            let renderedRatio = Double(output.pixelWidth) / Double(output.pixelHeight)
            XCTAssertEqual(renderedRatio, Double(aspect.aspectRatio), accuracy: 0.01)
        }

        // 额外校验 16:9 紧凑纯卡片 1×4 横排模式
        let compactLandscapeOptions = PosterGlanceRenderOptions(
            style: .compactCard,
            labelMode: .realModel,
            sanitizePII: true,
            exportScale: 3.0,
            skin: .cyberNeonArena,
            aspectStyle: .landscape16x9
        )
        let compactLandscape = try XCTUnwrap(
            PosterGlanceRenderer.renderPNG(payload: payload, options: compactLandscapeOptions)
        )
        XCTAssertEqual(compactLandscape.pixelWidth, 1600, accuracy: 2)
        XCTAssertEqual(compactLandscape.pixelHeight, 900, accuracy: 2)
    }

    // MARK: - 5. 6 皮肤 × 4 画幅全矩阵（24 组合）3× PNG 渲染全通过

    func testRenderFull6x4MatrixAt3xPNGAllTwentyFourCombinationsSucceed() throws {
        let payload = PosterGlanceBuilder.build(from: makeFourModelDebateTurn(), mode: .council, labelMode: .anonymous)
        var renderedCount = 0

        for skinID in SocialPosterSkinID.allCases {
            for aspect in PosterGlanceAspectStyle.allCases {
                let options = PosterGlanceRenderOptions(
                    style: .royalPoster,
                    labelMode: .anonymous,
                    sanitizePII: true,
                    exportScale: 3.0,
                    skin: skinID,
                    aspectStyle: aspect
                )
                let output = try XCTUnwrap(
                    PosterGlanceRenderer.renderPNG(payload: payload, options: options),
                    "组合 \(skinID.rawValue) × \(aspect.ratioLabel) 渲染失败"
                )
                let expected = aspect.targetPixelSize3x
                XCTAssertEqual(output.pngData.prefix(8), Self.pngSignature)
                XCTAssertEqual(output.pixelWidth, expected.width, accuracy: 2)
                XCTAssertEqual(output.pixelHeight, expected.height, accuracy: 2)
                renderedCount += 1
            }
        }

        XCTAssertEqual(renderedCount, 24)
    }

    // MARK: - 6. 创作者署名规范化与 UserDefaults 持久化

    func testCreatorSignatureNormalizationAndUserDefaultsPersistence() throws {
        let suiteName = "kown.tests.socialPosterCreator.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        // 初始为空
        XCTAssertEqual(SocialPosterCreatorStore.load(from: defaults), .empty)

        let sig = SocialPosterCreatorSignature(
            isEnabled: true,
            displayName: "  Kown 评测君  ",
            handle: "kown_ai",
            slogan: "四个 AI 同题实测",
            showQRCode: true,
            shareURLString: "kown.app/battle/42",
            qrCaption: "扫码围观"
        )
        XCTAssertEqual(sig.trimmedDisplayName, "Kown 评测君")
        XCTAssertEqual(sig.normalizedHandle, "@kown_ai")
        XCTAssertEqual(sig.sanitizedShareURL, "https://kown.app/battle/42")
        XCTAssertEqual(sig.monogramLetter, "K")
        XCTAssertTrue(sig.hasVisibleIdentity)
        XCTAssertTrue(sig.shouldRenderQRCode)
        XCTAssertTrue(sig.shouldRenderCreatorBar)

        // 持久化与读取往返一致
        SocialPosterCreatorStore.save(sig, to: defaults)
        let loaded = SocialPosterCreatorStore.load(from: defaults)
        XCTAssertEqual(loaded, sig)

        // 关闭开关时不再渲染署名栏与二维码
        var disabled = loaded
        disabled.isEnabled = false
        XCTAssertFalse(disabled.shouldRenderCreatorBar)
        XCTAssertFalse(disabled.shouldRenderQRCode)

        SocialPosterCreatorStore.clear(in: defaults)
        XCTAssertEqual(SocialPosterCreatorStore.load(from: defaults), .empty)
    }

    // MARK: - 7. CoreImage 原生二维码生成器清晰度与双色像素校验

    func testCoreImageQRCodeGeneratorCreatesSharpBiToneImage() throws {
        XCTAssertNil(PosterGlanceQRCodeGenerator.makeQRCodeCGImage(content: "   "))

        let qrImage = try XCTUnwrap(
            PosterGlanceQRCodeGenerator.makeQRCodeCGImage(
                content: "https://kown.app/battles/overnight-rice",
                targetPixelSize: 240,
                foreground: SocialPosterRGB(hex: 0x081633),
                background: SocialPosterRGB(hex: 0xFFFFFF)
            )
        )
        XCTAssertGreaterThanOrEqual(qrImage.width, 240)
        XCTAssertEqual(qrImage.width, qrImage.height)

        // 采样位图验证同时包含深色二维码模块与浅色背景，非纯色空白图
        let width = qrImage.width
        let height = qrImage.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("无法创建采样 CGContext")
            return
        }
        ctx.draw(qrImage, in: CGRect(x: 0, y: 0, width: width, height: height))

        var darkPixels = 0
        var lightPixels = 0
        for idx in stride(from: 0, to: pixels.count, by: 4) {
            let luminance = (Int(pixels[idx]) + Int(pixels[idx + 1]) + Int(pixels[idx + 2])) / 3
            if luminance < 80 {
                darkPixels += 1
            } else if luminance > 200 {
                lightPixels += 1
            }
        }
        XCTAssertGreaterThan(darkPixels, 1_000, "二维码缺少足够深色编码模块")
        XCTAssertGreaterThan(lightPixels, 1_000, "二维码缺少足够浅色留白区域")
    }

    // MARK: - 8. 创作者署名 + 原生二维码嵌入全部四画幅零裁切

    func testRenderWithCreatorSignatureAndQRCodeAcrossAllFourRatios() throws {
        let payload = PosterGlanceBuilder.build(from: makeFourModelDebateTurn(), mode: .council, labelMode: .realModel)
        let creator = makeSampleCreatorSignature()

        for aspect in PosterGlanceAspectStyle.allCases {
            let plainOptions = PosterGlanceRenderOptions(
                style: .royalPoster,
                labelMode: .realModel,
                sanitizePII: true,
                exportScale: 3.0,
                skin: .xDarkBlackGold,
                aspectStyle: aspect,
                creatorSignature: .empty
            )
            let brandedOptions = PosterGlanceRenderOptions(
                style: .royalPoster,
                labelMode: .realModel,
                sanitizePII: true,
                exportScale: 3.0,
                skin: .xDarkBlackGold,
                aspectStyle: aspect,
                creatorSignature: creator
            )

            let plainOut = try XCTUnwrap(PosterGlanceRenderer.renderPNG(payload: payload, options: plainOptions))
            let brandedOut = try XCTUnwrap(PosterGlanceRenderer.renderPNG(payload: payload, options: brandedOptions))

            let expected = aspect.targetPixelSize3x
            XCTAssertEqual(brandedOut.pngData.prefix(8), Self.pngSignature)
            XCTAssertEqual(brandedOut.pixelWidth, expected.width, accuracy: 2)
            XCTAssertEqual(brandedOut.pixelHeight, expected.height, accuracy: 2)
            XCTAssertNotEqual(
                plainOut.pngData,
                brandedOut.pngData,
                "画幅 \(aspect.ratioLabel) 开启创作者署名与二维码后画面应发生变化"
            )
        }
    }

    // MARK: - 9. 配套社媒发帖文案一键生成与 SafeShare PII 脱敏校验

    func testSocialCopyGeneratorAdaptsToRatioLabelsCreatorAndPIISanitization() {
        let pA = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o", enabled: true)
        let pB = ProviderConfig(displayName: "DeepSeek", kind: .openAICompatible, model: "deepseek-chat", enabled: true)
        let turn = Turn(
            prompt: "联系 13812345678 讨论，密钥 sk-proj-secret1234567890abcdef 能发公开群吗？",
            systemPrompt: "",
            responses: [
                pA.id.uuidString: "不能，密钥 sk-proj-secret1234567890abcdef 绝不可泄露。",
                pB.id.uuidString: "可以，但必须先脱敏处理。"
            ],
            providerSnapshot: [pA.id.uuidString: pA, pB.id.uuidString: pB],
            panelOrder: [pA.id.uuidString, pB.id.uuidString]
        )
        let payload = PosterGlanceBuilder.build(from: turn, mode: .compare, labelMode: .realModel)
        let creator = makeSampleCreatorSignature()

        let xhsCopy = SocialPosterCopyGenerator.generate(
            payload: payload,
            options: PosterGlanceRenderOptions(
                labelMode: .realModel,
                sanitizePII: true,
                skin: .xhsCreamMagazine,
                aspectStyle: .portrait3x4,
                creatorSignature: creator
            )
        )
        XCTAssertTrue(xhsCopy.hashtags.contains("#小红书AI"))
        XCTAssertTrue(xhsCopy.hashtags.contains("#AI分歧现场"))
        XCTAssertTrue(xhsCopy.fullText.contains("GPT-4o"))
        XCTAssertTrue(xhsCopy.fullText.contains("DeepSeek"))
        XCTAssertTrue(xhsCopy.fullText.contains("@kown_ai_lab"))
        XCTAssertTrue(xhsCopy.fullText.contains("https://kown.app/battles/overnight-rice"))
        // SafeShare PII 脱敏生效：手机号与密钥绝不泄露到发帖文案中
        XCTAssertFalse(xhsCopy.fullText.contains("13812345678"))
        XCTAssertFalse(xhsCopy.fullText.contains("sk-proj-secret1234567890abcdef"))

        let landscapeCopy = SocialPosterCopyGenerator.generate(
            payload: payload,
            options: PosterGlanceRenderOptions(
                labelMode: .anonymous,
                sanitizePII: true,
                skin: .swissMinimalPlatinum,
                aspectStyle: .landscape16x9
            )
        )
        XCTAssertTrue(landscapeCopy.hashtags.contains("#LLM对比"))
        XCTAssertTrue(landscapeCopy.fullText.contains("AI A"))
        XCTAssertNotEqual(xhsCopy.hookTitle, landscapeCopy.hookTitle)
    }

    // MARK: - 10. 导出文件名、色卡深浅色对比度与既有弹窗签名向后兼容

    func testSuggestedFileNameAndShareSheetContrastBackwardCompatibility() {
        let turn = makeFourModelDebateTurn()
        let payload = PosterGlanceBuilder.build(from: turn, mode: .council, labelMode: .anonymous)

        // 既有 suggestedFileName(for:style:) 签名保持向后兼容
        let legacyName = PosterGlanceRenderer.suggestedFileName(for: payload, style: .royalPoster)
        XCTAssertTrue(legacyName.hasSuffix("-海报.png"))

        // 新 overload 携带皮肤短名与画幅 slug
        let richOptions = PosterGlanceRenderOptions(
            style: .royalPoster,
            skin: .warmAmberDaily,
            aspectStyle: .story9x16
        )
        let richName = PosterGlanceRenderer.suggestedFileName(for: payload, options: richOptions)
        XCTAssertTrue(richName.contains("琥珀日报"))
        XCTAssertTrue(richName.contains("9x16"))
        XCTAssertTrue(richName.hasSuffix(".png"))

        // 既有 GlancePosterShareSheetView(request:) 构造签名 100% 兼容
        let req = PosterGlanceShareRequest(
            conversationTitle: "隔夜饭",
            mode: .council,
            turns: [turn],
            initialTurnID: turn.id
        )
        let sheet = GlancePosterShareSheetView(request: req)
        XCTAssertEqual(sheet.request.initialTurn?.id, turn.id)

        // 既有深浅色模式对比度策略无回归
        XCTAssertEqual(PosterShareSheetContrast.formatBadgeTone(colorScheme: .dark), .brightAmberOnDarkSurface)
        XCTAssertEqual(PosterShareSheetContrast.formatBadgeTone(colorScheme: .light), .royalBlueOnAmberTint)
    }
}
