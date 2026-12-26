import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Kown

/// 第二批第 5 路（五大方向新功能全界面入口贯通）单测套件：
/// 1. WorkspaceHub 工具目录完整性与四大旗舰新功能直达卡片（画廊盲测 / 双人播客 / 双屏同传 / 扫码配对）；
/// 2. AnswerFooterBar 隐式偏好信号采集（复制 / 收藏 / 保存交付物正反馈、换模型重答负反馈）驱动 PreferenceProfileStore 与跨厂商自学习路由；
/// 3. ImageArenaStudioSheetView 参数校验（提示词 / 画幅 / 阵容 / 盲测 / 参考图大小与 MIME）；
/// 4. KnowledgeView 知识库一键播客校验与 SafeShare 快捷脱敏复制。
final class Wave2DeepWiringTests: XCTestCase {

    // MARK: - Helpers

    private func makeTestPNG(width: Int, height: Int) throws -> Data {
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            throw XCTSkip("无法创建测试 CGContext")
        }
        ctx.setFillColor(red: 0.15, green: 0.55, blue: 0.80, alpha: 1.0)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(ctx.makeImage())
        let out = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(out, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return out as Data
    }

    // MARK: - 1. WorkspaceHub 工具目录完整性与四大旗舰入口

    func testWorkspaceHubCatalogIntegrityAndFlagshipLaunchers() {
        // 既有四大业务分区保持 4 分区兼容
        XCTAssertEqual(WorkspaceHubSection.allCases.count, 4)

        var seenTools = Set<WorkspaceHubTool>()
        for section in WorkspaceHubSection.allCases {
            XCTAssertFalse(section.tools.isEmpty)
            for tool in section.tools {
                XCTAssertEqual(tool.section, section, "工具 \(tool.rawValue) 所属分区与 section.tools 不一致")
                XCTAssertTrue(seenTools.insert(tool).inserted, "工具 \(tool.rawValue) 在多个分区重复出现")
                XCTAssertFalse(tool.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                XCTAssertFalse(tool.symbol.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        XCTAssertEqual(seenTools, Set(WorkspaceHubTool.allCases))

        // 四大旗舰新功能工具均已进入 WorkspaceHubTool 目录
        let requiredFlagshipTools: Set<WorkspaceHubTool> = [
            .imageArena,
            .podcastStudio,
            .duoInterpreter,
            .devicePairing
        ]
        XCTAssertTrue(requiredFlagshipTools.isSubset(of: seenTools))

        // 顶部直达启动卡片 1-to-1 覆盖全部四大旗舰新功能
        let launchers = WorkspaceHubFlagshipLauncher.allCases
        XCTAssertEqual(launchers.count, 4)
        XCTAssertEqual(Set(launchers.map(\.tool)), requiredFlagshipTools)
        for launcher in launchers {
            XCTAssertFalse(launcher.title.isEmpty)
            XCTAssertFalse(launcher.shortTitle.isEmpty)
            XCTAssertFalse(launcher.subtitle.isEmpty)
            XCTAssertFalse(launcher.badge.isEmpty)
            XCTAssertEqual(launcher.symbol, launcher.tool.symbol)
        }
    }

    // MARK: - 2. AnswerFooterBar 隐式偏好信号采集与 PreferenceProfileStore 分值变化

    @MainActor
    func testAnswerFooterBarImplicitSignalsUpdatePreferenceProfileScores() throws {
        let store = PreferenceProfileStore(storageURL: nil)
        let now = Date()

        let footer = AnswerFooterBar(
            text: "请看重构后的 Swift 异步函数代码：\n```swift\nfunc fetch() async throws {}\n```",
            providerName: "Anthropic Claude",
            model: "claude-sonnet-4-6",
            providerKind: .anthropic,
            promptContext: "帮我重构这段 Swift 函数并修复编译报错",
            preferenceStore: store
        )

        let expectedKey = PreferenceProfileStore.key(providerKind: .anthropic, model: "claude-sonnet-4-6")

        // 1) 点击「复制」记录轻量正向信号 (+0.35)
        let copyMeta = try XCTUnwrap(footer.recordCopySignal(at: now))
        XCTAssertEqual(copyMeta.modelKey, expectedKey)
        XCTAssertEqual(copyMeta.category, .code)

        let afterCopy = try XCTUnwrap(store.record(forModelKey: expectedKey, category: .code))
        XCTAssertEqual(afterCopy.implicitPositive, ImplicitFeedbackSignal.copyAnswer.defaultWeight, accuracy: 0.0001)
        XCTAssertEqual(afterCopy.implicitNegative, 0, accuracy: 0.0001)
        let scoreAfterCopy = afterCopy.decayedPreferenceScore(asOf: now)
        XCTAssertGreaterThan(scoreAfterCopy, 0.5)

        // 2) 点击「收藏」（取消收藏不应加分，新增收藏记录 +0.70）
        XCTAssertNil(footer.recordFavoriteSignal(addingToFavorites: false, at: now))
        let afterUnfav = try XCTUnwrap(store.record(forModelKey: expectedKey, category: .code))
        XCTAssertEqual(afterUnfav.implicitPositive, ImplicitFeedbackSignal.copyAnswer.defaultWeight, accuracy: 0.0001)

        _ = try XCTUnwrap(footer.recordFavoriteSignal(addingToFavorites: true, at: now))
        let afterFav = try XCTUnwrap(store.record(forModelKey: expectedKey, category: .code))
        XCTAssertEqual(
            afterFav.implicitPositive,
            ImplicitFeedbackSignal.copyAnswer.defaultWeight + ImplicitFeedbackSignal.favoriteAnswer.defaultWeight,
            accuracy: 0.0001
        )
        let scoreAfterFav = afterFav.decayedPreferenceScore(asOf: now)
        XCTAssertGreaterThan(scoreAfterFav, scoreAfterCopy)

        // 3) 点击「保存交付物」记录强正向信号 (+0.85)
        _ = try XCTUnwrap(footer.recordDeliverableSignal(at: now))
        let afterDeliverable = try XCTUnwrap(store.record(forModelKey: expectedKey, category: .code))
        XCTAssertEqual(
            afterDeliverable.implicitPositive,
            ImplicitFeedbackSignal.copyAnswer.defaultWeight
                + ImplicitFeedbackSignal.favoriteAnswer.defaultWeight
                + ImplicitFeedbackSignal.createDeliverable.defaultWeight,
            accuracy: 0.0001
        )
        XCTAssertGreaterThan(afterDeliverable.decayedPreferenceScore(asOf: now), scoreAfterFav)

        // 4) 对另一模型点击「换模型重答」记录负向信号 (-0.60)，使原模型分值降至 0.5 以下
        let weakFooter = AnswerFooterBar(
            text: "这是一段不够准确的回答",
            providerName: "OpenAI",
            model: "gpt-4o-mini",
            promptContext: "帮我重构这段 Swift 函数并修复编译报错",
            preferenceStore: store
        )
        let regenMeta = try XCTUnwrap(weakFooter.recordRegenerateSignal(at: now))
        let weakKey = PreferenceProfileStore.key(providerKind: .openAICompatible, model: "gpt-4o-mini")
        XCTAssertEqual(regenMeta.modelKey, weakKey)
        XCTAssertEqual(regenMeta.category, .code)

        let afterRegen = try XCTUnwrap(store.record(forModelKey: weakKey, category: .code))
        XCTAssertEqual(afterRegen.implicitPositive, 0, accuracy: 0.0001)
        XCTAssertEqual(afterRegen.implicitNegative, abs(ImplicitFeedbackSignal.retryWithOtherModel.defaultWeight), accuracy: 0.0001)
        XCTAssertLessThan(afterRegen.decayedPreferenceScore(asOf: now), 0.5)

        // 5) 端到端验证：累计隐式偏好信号可驱动 CrossVendorRouter (.personalTaste) 选中正向模型
        let claude = ProviderConfig(displayName: "Anthropic Claude", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let mini = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, model: "gpt-4o-mini", enabled: true, vendor: "openai")
        let decision = CrossVendorRouter.selectBest(
            prompt: "帮我重构这段 Swift 函数并修复编译报错",
            candidates: [mini, claude],
            strategy: .personalTaste,
            leaderboard: ModelLeaderboardStore(storageURL: nil),
            preferenceStore: store,
            healthTracker: CrossVendorRouter.HealthTracker(),
            now: now
        )
        XCTAssertEqual(decision?.selected.id, claude.id)
    }

    func testImplicitFeedbackProviderKindInferenceAndSafeShareCopy() {
        XCTAssertEqual(
            AnswerImplicitFeedback.inferProviderKind(explicit: nil, providerName: "Claude", model: "claude-sonnet-4-6"),
            .anthropic
        )
        XCTAssertEqual(
            AnswerImplicitFeedback.inferProviderKind(explicit: nil, providerName: "Google", model: "gemini-2.5-pro"),
            .gemini
        )
        XCTAssertEqual(
            AnswerImplicitFeedback.inferProviderKind(explicit: nil, providerName: "DeepSeek", model: "deepseek-chat"),
            .openAICompatible
        )
        XCTAssertEqual(
            AnswerImplicitFeedback.inferProviderKind(explicit: .appleFM, providerName: "Custom", model: "custom"),
            .appleFM
        )

        let safe = AnswerImplicitFeedback.safeShareCopyText(
            "请联系 13800138000 或 dev@example.com，密钥 sk-ant-secret1234567890",
            options: .safeDefault
        )
        XCTAssertTrue(safe.report.hasSensitiveContent)
        XCTAssertFalse(safe.text.contains("13800138000"))
        XCTAssertFalse(safe.text.contains("dev@example.com"))
        XCTAssertFalse(safe.text.contains("sk-ant-secret1234567890"))
    }

    // MARK: - 3. 画廊盲测工坊参数校验

    func testImageArenaStudioParametersValidationCoversPromptLineupBlindModeAndReferenceImage() throws {
        let openAIImg = ProviderConfig(displayName: "OpenAI Image", kind: .openAICompatible, model: "gpt-image-2", enabled: true)
        let geminiImg = ProviderConfig(displayName: "Gemini Image", kind: .gemini, model: "gemini-2.5-flash-image", enabled: true)
        let anthropicOnly = ProviderConfig(displayName: "Claude", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let cliOnly = ProviderConfig(displayName: "CLI", kind: .cliCommand, enabled: true)
        let disabledImg = ProviderConfig(displayName: "Disabled", kind: .openAICompatible, model: "gpt-image-2", enabled: false)

        // 空提示词 + 无可用生图厂商
        let emptyAndNoProvider = ImageArenaStudioParameters(
            prompt: "   \n  ",
            aspectRatio: .square,
            blindModeEnabled: true
        ).validate(availableProviders: [anthropicOnly, cliOnly, disabledImg])
        XCTAssertFalse(emptyAndNoProvider.isValid)
        XCTAssertTrue(emptyAndNoProvider.issues.contains(.emptyPrompt))
        XCTAssertTrue(emptyAndNoProvider.issues.contains(.noEligibleProviders))
        XCTAssertNotNil(emptyAndNoProvider.firstErrorMessage)

        // 超长提示词
        let tooLongPrompt = String(repeating: "画", count: ImageArenaStudioParameters.maxPromptChars + 10)
        let longRes = ImageArenaStudioParameters(prompt: tooLongPrompt)
            .validate(availableProviders: [openAIImg, geminiImg])
        XCTAssertFalse(longRes.isValid)
        XCTAssertTrue(longRes.issues.contains(.promptTooLong(maxChars: ImageArenaStudioParameters.maxPromptChars)))

        // 正常多厂商并发 + 盲测模式生效
        let validMulti = ImageArenaStudioParameters(
            prompt: "  京都秋日银杏小径，暖阳逆光  ",
            aspectRatio: .landscape16x9,
            blindModeEnabled: true
        ).validate(availableProviders: [openAIImg, geminiImg, anthropicOnly])
        XCTAssertTrue(validMulti.isValid)
        XCTAssertEqual(validMulti.trimmedPrompt, "京都秋日银杏小径，暖阳逆光")
        XCTAssertEqual(validMulti.aspectRatio, .landscape16x9)
        XCTAssertEqual(validMulti.resolvedLineup.count, 2)
        XCTAssertTrue(validMulti.effectiveBlindMode)
        XCTAssertTrue(validMulti.issues.isEmpty)

        // 单模型开启盲测：合法但自动降级 effectiveBlindMode = false 并给出提示
        let singleModel = ImageArenaStudioParameters(
            prompt: "极简建筑摄影",
            aspectRatio: .portrait9x16,
            blindModeEnabled: true,
            selectedProviderIDs: [openAIImg.id]
        ).validate(availableProviders: [openAIImg, geminiImg])
        XCTAssertTrue(singleModel.isValid)
        XCTAssertEqual(singleModel.resolvedLineup.map(\.id), [openAIImg.id])
        XCTAssertFalse(singleModel.effectiveBlindMode)
        XCTAssertFalse(singleModel.warnings.isEmpty)

        // 参考图异常：空数据 / 非图片 MIME / 超出 20MB 上限
        let badEmptyRef = ImageArenaStudioParameters(
            prompt: "改水彩风格",
            referenceImage: ImageReferenceInput(data: Data(), mimeType: "application/pdf", fileName: "bad.pdf")
        ).validate(availableProviders: [openAIImg])
        XCTAssertFalse(badEmptyRef.isValid)
        XCTAssertTrue(badEmptyRef.issues.contains(.emptyReferenceImage))
        XCTAssertTrue(badEmptyRef.issues.contains(.unsupportedReferenceMimeType("application/pdf")))

        let oversizedData = Data(repeating: 0xFF, count: ImageArenaStudioParameters.maxReferenceBytes + 1)
        let oversizedRes = ImageArenaStudioParameters(
            prompt: "微调背景光影",
            referenceImage: ImageReferenceInput(data: oversizedData, mimeType: "image/png", fileName: "huge.png")
        ).validate(availableProviders: [openAIImg])
        XCTAssertFalse(oversizedRes.isValid)
        XCTAssertTrue(oversizedRes.issues.contains(.referenceImageTooLarge(maxBytes: ImageArenaStudioParameters.maxReferenceBytes)))

        // 合法真实 PNG 参考图通过校验
        let png = try makeTestPNG(width: 96, height: 64)
        let validRef = try XCTUnwrap(ImageArenaStudioParameters.makeReferenceInput(data: png, fileName: "draft.png"))
        XCTAssertEqual(validRef.mimeType, "image/png")
        let withValidRef = ImageArenaStudioParameters(
            prompt: "加强电影感暖色高光",
            aspectRatio: .standard4x3,
            referenceImage: validRef
        ).validate(availableProviders: [openAIImg, geminiImg])
        XCTAssertTrue(withValidRef.isValid)
        XCTAssertTrue(withValidRef.issues.isEmpty)
    }

    // MARK: - 4. 知识库一键生成双人播客辅助校验

    func testKnowledgePodcastHelperValidatesFolderContentAndExtractsMaterial() {
        XCTAssertFalse(KnowledgePodcastHelper.canGeneratePodcast(for: nil))

        let emptyFolder = KnowledgeFolder(name: "空资料夹", docs: [])
        XCTAssertFalse(KnowledgePodcastHelper.canGeneratePodcast(for: emptyFolder))

        let whitespaceFolder = KnowledgeFolder(
            name: "空白文档",
            docs: [KnowledgeDoc(name: "empty.md", text: "   \n\t  ")]
        )
        XCTAssertFalse(KnowledgePodcastHelper.canGeneratePodcast(for: whitespaceFolder))

        let readyFolder = KnowledgeFolder(
            name: "Swift 6 指南",
            docs: [KnowledgeDoc(name: "concurrency.md", text: "StrictConcurrency 保护跨线程共享状态。")]
        )
        XCTAssertTrue(KnowledgePodcastHelper.canGeneratePodcast(for: readyFolder))
        let material = KnowledgePodcastHelper.extractSourceMaterial(for: readyFolder)
        XCTAssertTrue(material.contains("Swift 6 指南"))
        XCTAssertTrue(material.contains("StrictConcurrency"))
    }
}
