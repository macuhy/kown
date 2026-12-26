import XCTest
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
@testable import Kown

/// 覆盖 Track 3（Duo 内外屏输入坞、软键盘收起栏、冷启动 60s 快配闭环与侧栏/工作台体验打磨）核心纯逻辑与组件契约。
final class DuoComposerAndOnboardingOptTests: XCTestCase {

    // MARK: - 1. 60s 快配落盘自动补齐 isChair、广播通知与 0→1→4 阶梯进度

    @MainActor
    func testOnboardingNilViewModelUpsertAutoAssignsChairAndPostsNotification() {
        var persistedStore: [ProviderConfig] = [
            ProviderConfig(
                displayName: "OpenAI",
                kind: .openAICompatible,
                baseURL: "https://api.openai.com/v1",
                model: "gpt-4o",
                enabled: false,
                isChair: false,
                vendor: "openai"
            )
        ]
        var postedNotifications: [Notification.Name] = []

        // 首次快配匹配已有厂商（无任何 chair）：原地启用并自动补齐 isChair = true，且发送刷新通知
        let firstDraft = ProviderConfig(
            displayName: "OpenAI GPT-4o",
            kind: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            model: "gpt-5.4",
            enabled: true,
            isChair: false,
            vendor: "openai"
        )
        let savedFirst = OnboardingProviderSupport.upsertIntoStore(
            config: firstDraft,
            load: { persistedStore },
            save: { persistedStore = $0 },
            postNotification: { postedNotifications.append($0) }
        )

        XCTAssertTrue(savedFirst.enabled)
        XCTAssertTrue(savedFirst.isChair, "无任何 chair 时，viewModel == nil 落盘分支必须自动补齐 isChair = true")
        XCTAssertEqual(persistedStore.count, 1)
        XCTAssertEqual(persistedStore[0].model, "gpt-5.4")
        XCTAssertEqual(postedNotifications, [Notification.Name("kown.providersDidQuickConfigure")])

        // 新增第二家厂商时，已有 chair 不应被覆盖或重复设置
        let secondDraft = ProviderConfig(
            displayName: "Anthropic Claude",
            kind: .anthropic,
            baseURL: "https://api.anthropic.com/v1",
            model: "claude-sonnet-4-6",
            enabled: true,
            isChair: false
        )
        let savedSecond = OnboardingProviderSupport.upsertIntoStore(
            config: secondDraft,
            load: { persistedStore },
            save: { persistedStore = $0 },
            postNotification: { postedNotifications.append($0) }
        )

        XCTAssertTrue(savedSecond.enabled)
        XCTAssertFalse(savedSecond.isChair, "已有 chair 时追加新厂商不应重复设为 chair")
        XCTAssertEqual(persistedStore.filter(\.isChair).count, 1)
        XCTAssertEqual(postedNotifications.count, 2)

        // 空库直接新增第一家厂商同样自动设为 chair
        var emptyStore: [ProviderConfig] = []
        let firstInserted = OnboardingProviderSupport.upsertIntoStore(
            config: secondDraft,
            load: { emptyStore },
            save: { emptyStore = $0 },
            postNotification: { _ in }
        )
        XCTAssertTrue(firstInserted.isChair)
        XCTAssertEqual(emptyStore.count, 1)
    }

    func testOnboardingReadinessLadderZeroToFourProgressAndMilestones() {
        XCTAssertEqual(OnboardingProviderSupport.readinessProgressText(enabledCount: 0), "0/4 已就绪")
        XCTAssertEqual(OnboardingProviderSupport.readinessProgressText(enabledCount: 1), "1/4 已就绪")
        XCTAssertEqual(OnboardingProviderSupport.readinessProgressText(enabledCount: 2), "2/4 已就绪")
        XCTAssertEqual(OnboardingProviderSupport.readinessProgressText(enabledCount: 4), "4/4 已就绪")
        XCTAssertEqual(OnboardingProviderSupport.readinessProgressText(enabledCount: 7), "4/4 已就绪")

        XCTAssertTrue(OnboardingProviderSupport.readinessMilestoneHint(enabledCount: 0).contains("第 1 把 Key"))
        XCTAssertTrue(OnboardingProviderSupport.readinessMilestoneHint(enabledCount: 1).contains("多模型"))
        XCTAssertTrue(OnboardingProviderSupport.readinessMilestoneHint(enabledCount: 3).contains("4 家"))
        XCTAssertTrue(OnboardingProviderSupport.readinessMilestoneHint(enabledCount: 4).contains("已就绪"))
    }

    func testEmptyStateQuickOnboardingEntryAlwaysVisibleWhenZeroProviders() {
        // 高窗口 0 模型 -> 完整突出快配卡片
        XCTAssertEqual(
            EmptyStateQuickOnboardingPolicy.style(
                enabledProvidersCount: 0,
                isCompactLayout: false,
                isDenseLayout: false,
                hidesHero: false
            ),
            .prominentCard
        )
        // 矮屏 / 横屏 / 甚至 hero 隐藏时 0 模型 -> 保持紧凑单行快配条，绝不丢入口
        XCTAssertEqual(
            EmptyStateQuickOnboardingPolicy.style(
                enabledProvidersCount: 0,
                isCompactLayout: true,
                isDenseLayout: false,
                hidesHero: false
            ),
            .compactStrip
        )
        XCTAssertEqual(
            EmptyStateQuickOnboardingPolicy.style(
                enabledProvidersCount: 0,
                isCompactLayout: true,
                isDenseLayout: true,
                hidesHero: true
            ),
            .compactStrip
        )
        // 已有 >= 1 个可用模型 -> 隐藏
        XCTAssertEqual(
            EmptyStateQuickOnboardingPolicy.style(
                enabledProvidersCount: 1,
                isCompactLayout: false,
                isDenseLayout: false,
                hidesHero: false
            ),
            .hidden
        )
    }

    // MARK: - 2. TextEditor 自适应高度、镜像测量文本、键盘栏文案与缩略图降采样

    func testLargeEditorAdaptiveHeightClampsBetweenMinAndMax() {
        let modes: [DuoDockSurfaceMode] = [.outerShortLandscape, .outerCompact, .innerExpanded, .desktop]
        for mode in modes {
            let minH = DuoComposerDockMetrics.promptMinHeight(for: mode, isKeyboardCompact: false)
            let maxH = DuoComposerDockMetrics.largePromptMaxHeight(for: mode, isKeyboardCompact: false)

            // 未测到 / 非法高度回退到 minH，绝不直接撑爆到 maxH
            XCTAssertEqual(
                DuoComposerDockMetrics.resolvedLargeEditorHeight(measuredTextHeight: 0, mode: mode, isKeyboardCompact: false),
                minH
            )
            XCTAssertEqual(
                DuoComposerDockMetrics.resolvedLargeEditorHeight(measuredTextHeight: .nan, mode: mode, isKeyboardCompact: false),
                minH
            )

            // 极短文本（如 18pt）钳制到 minH
            XCTAssertEqual(
                DuoComposerDockMetrics.resolvedLargeEditorHeight(measuredTextHeight: 18, mode: mode, isKeyboardCompact: false),
                minH
            )

            // 中等行数文本（例如 64pt + 16pt = 80pt）按实际高度平滑增长，不直接跳满 maxH
            let mid = DuoComposerDockMetrics.resolvedLargeEditorHeight(
                measuredTextHeight: 64,
                mode: mode,
                isKeyboardCompact: false,
                verticalPaddingAllowance: 16
            )
            XCTAssertEqual(mid, min(max(80, minH), maxH))
            if maxH > 80 {
                XCTAssertLessThan(mid, maxH, "\(mode) 中等高度不应直接跳满 largePromptMaxHeight")
            }

            // 超长文本钳制到 maxH 交由内部滚动
            XCTAssertEqual(
                DuoComposerDockMetrics.resolvedLargeEditorHeight(measuredTextHeight: 900, mode: mode, isKeyboardCompact: false),
                maxH
            )
        }
    }

    func testMirrorMeasurementTextCapsHugePromptsAndPreservesTrailingNewline() {
        XCTAssertEqual(DuoComposerDockMetrics.mirrorMeasurementText(for: ""), " ")
        XCTAssertEqual(DuoComposerDockMetrics.mirrorMeasurementText(for: "第一行\n"), "第一行\n ")

        let hugeSingleLine = String(repeating: "a", count: 5000)
        let cappedChars = DuoComposerDockMetrics.mirrorMeasurementText(for: hugeSingleLine, maxCharacters: 300, maxLines: 16)
        XCTAssertEqual(cappedChars.count, 300)

        let manyLines = (1...40).map { "line \($0)" }.joined(separator: "\n")
        let cappedLines = DuoComposerDockMetrics.mirrorMeasurementText(for: manyLines, maxCharacters: 2000, maxLines: 10)
        XCTAssertEqual(cappedLines.components(separatedBy: "\n").count, 10)
    }

    func testKeyboardToolbarStatusTextShowsModeAndAttachmentCount() {
        XCTAssertEqual(
            ComposerSupport.keyboardToolbarStatusText(mode: .council, attachmentCount: 0),
            ConversationMode.council.localizedDisplayName
        )
        XCTAssertEqual(
            ComposerSupport.keyboardToolbarStatusText(mode: .direct, attachmentCount: 2),
            "\(ConversationMode.direct.localizedDisplayName) · 2 附件"
        )
    }

    func testAttachmentThumbnailDecoderDownsamplesLargeImageToMaxPixelSize() throws {
        // 生成一张 800×400 的测试 PNG 字节流
        let pngData = try makeSolidPNGData(width: 800, height: 400)
        let base64 = pngData.base64EncodedString()

        let thumb = try XCTUnwrap(
            AttachmentThumbnailDecoder.downsampleCGImage(fromBase64: base64, maxPixelSize: 144)
        )
        XCTAssertLessThanOrEqual(max(thumb.width, thumb.height), 144, "降采样缩略图最长边必须不超过 144px")
        XCTAssertGreaterThan(thumb.width, thumb.height, "应保持 2:1 横图宽高比")
        XCTAssertEqual(Double(thumb.width) / Double(thumb.height), 2.0, accuracy: 0.05)

        // 非法数据安全返回 nil
        XCTAssertNil(AttachmentThumbnailDecoder.downsampleCGImage(from: Data("not-an-image".utf8), maxPixelSize: 144))
        XCTAssertNil(AttachmentThumbnailDecoder.downsampleCGImage(fromBase64: "!!!invalid!!!", maxPixelSize: 144))
    }

    // MARK: - 3. 多模型模式 < 2 模型准备度判定与同厂商双模型快捷对比

    func testMultiModelReadinessPolicyCouncilAndDebateShowBarUnderTwoProviders() {
        let p1 = ProviderConfig(displayName: "Claude", kind: .anthropic, model: "claude-sonnet-4-6", enabled: true)
        let p2 = ProviderConfig(displayName: "Gemini", kind: .gemini, model: "gemini-2.5-pro", enabled: true)

        for mode in [ConversationMode.council, .debate] {
            // 0 模型：展示引导条
            XCTAssertEqual(
                MultiModelReadinessPolicy.evaluate(mode: mode, panelProviders: [], enabledProviders: []),
                .needsFirstProvider(mode: mode)
            )
            XCTAssertTrue(
                MultiModelReadinessPolicy.shouldShowBar(mode: mode, panelProviders: [], enabledProviders: [])
            )

            // 1 模型：仍展示温和提示条
            XCTAssertEqual(
                MultiModelReadinessPolicy.evaluate(mode: mode, panelProviders: [p1], enabledProviders: [p1]),
                .singleProvider(mode: mode, sameVendorSecondModel: nil)
            )
            XCTAssertTrue(
                MultiModelReadinessPolicy.shouldShowBar(mode: mode, panelProviders: [p1], enabledProviders: [p1])
            )
            XCTAssertNotNil(MultiModelReadinessPolicy.message(for: .singleProvider(mode: mode, sameVendorSecondModel: nil)))

            // >= 2 模型：就绪，Council/Debate 恢复隐藏模型条
            XCTAssertEqual(
                MultiModelReadinessPolicy.evaluate(mode: mode, panelProviders: [p1, p2], enabledProviders: [p1, p2]),
                .ready
            )
            XCTAssertFalse(
                MultiModelReadinessPolicy.shouldShowBar(mode: mode, panelProviders: [p1, p2], enabledProviders: [p1, p2])
            )
        }
    }

    func testMultiModelReadinessPolicyCompareOffersSameVendorSecondModelShortcut() {
        let openAI = ProviderConfig(
            displayName: "OpenAI",
            kind: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            model: "gpt-5.5",
            enabled: true,
            vendor: "openai"
        )

        // Compare 仅启用 1 家 OpenAI 且目录含多款模型 -> 推荐一键加入第二款同厂商模型
        let state = MultiModelReadinessPolicy.evaluate(
            mode: .compare,
            panelProviders: [openAI],
            enabledProviders: [openAI],
            catalogModelsForProvider: { _ in ["gpt-5.5", "gpt-5.4", "gpt-4o"] }
        )
        XCTAssertEqual(state, .singleProvider(mode: .compare, sameVendorSecondModel: "gpt-5.4"))
        let msg = MultiModelReadinessPolicy.message(for: state) ?? ""
        XCTAssertTrue(msg.contains("gpt-5.4"))

        // 同厂商已凑齐两款对比模型后 -> ready
        var secondSlot = openAI
        secondSlot.model = "gpt-5.4"
        XCTAssertEqual(
            MultiModelReadinessPolicy.evaluate(
                mode: .compare,
                panelProviders: [openAI, secondSlot],
                enabledProviders: [openAI],
                catalogModelsForProvider: { _ in ["gpt-5.5", "gpt-5.4"] }
            ),
            .ready
        )

        // 目录仅 1 款模型（例如 Apple 端侧）时，不提供同厂商快捷项
        let apple = ProviderConfig(displayName: "Apple 本地模型", kind: .appleFM, enabled: true)
        XCTAssertEqual(
            MultiModelReadinessPolicy.evaluate(
                mode: .compare,
                panelProviders: [apple],
                enabledProviders: [apple],
                catalogModelsForProvider: { _ in [] }
            ),
            .singleProvider(mode: .compare, sameVendorSecondModel: nil)
        )
    }

    func testMultiModelReadinessPolicyTournamentAndSingleModelModes() {
        let p1 = ProviderConfig(displayName: "DeepSeek", kind: .openAICompatible, model: "deepseek-v4-flash", enabled: true, vendor: "deepseek")
        let p2 = ProviderConfig(displayName: "Gemini", kind: .gemini, model: "gemini-2.5-pro", enabled: true)

        XCTAssertEqual(
            MultiModelReadinessPolicy.evaluate(mode: .tournament, panelProviders: [], enabledProviders: []),
            .needsFirstProvider(mode: .tournament)
        )
        XCTAssertEqual(
            MultiModelReadinessPolicy.evaluate(mode: .tournament, panelProviders: [p1], enabledProviders: [p1]),
            .singleProvider(mode: .tournament, sameVendorSecondModel: nil)
        )
        XCTAssertEqual(
            MultiModelReadinessPolicy.evaluate(mode: .tournament, panelProviders: [p1, p2], enabledProviders: [p1, p2]),
            .ready
        )

        // 单模型模式不触发多模型准备度提示
        for singleMode in [ConversationMode.direct, .translate, .structured] {
            XCTAssertEqual(
                MultiModelReadinessPolicy.evaluate(mode: singleMode, panelProviders: [p1], enabledProviders: [p1]),
                .ready
            )
            XCTAssertEqual(
                MultiModelReadinessPolicy.evaluate(mode: singleMode, panelProviders: [], enabledProviders: []),
                .ready
            )
        }
    }

    // MARK: - 4. Sidebar 44pt 触控热区、空态工作台入口与安全 Sheet 跨弹窗衔接

    func testSidebarTouchMetricsAndEmptyWorkspaceHubVisibility() {
        XCTAssertGreaterThanOrEqual(SidebarTouchMetrics.pinnedBotFormButtonHitTarget(isIOS: true), 44)
        XCTAssertEqual(SidebarTouchMetrics.pinnedBotFormButtonHitTarget(isIOS: false), 28)

        XCTAssertTrue(SidebarTouchMetrics.showsWorkspaceHubQuickEntry(isViewingTrash: false, isSearching: false))
        XCTAssertFalse(SidebarTouchMetrics.showsWorkspaceHubQuickEntry(isViewingTrash: true, isSearching: false))
        XCTAssertFalse(SidebarTouchMetrics.showsWorkspaceHubQuickEntry(isViewingTrash: false, isSearching: true))
    }

    @MainActor
    func testSheetTransitionCoordinatorDismissesBeforeDelayedFollowUp() {
        XCTAssertEqual(SheetTransitionCoordinator.dismissFollowUpDelay, 0.35, accuracy: 0.001)

        var events: [String] = []
        let expectation = expectation(description: "followUp fires asynchronously after dismiss")

        SheetTransitionCoordinator.dismissThenRun(
            delay: 0.05,
            dismiss: {
                events.append("dismiss")
            },
            followUp: {
                events.append("followUp")
                expectation.fulfill()
            }
        )

        // dismiss 同步执行，followUp 必须尚未同步触发，避免 iOS Sheet 转场冲突被吞
        XCTAssertEqual(events, ["dismiss"])

        wait(for: [expectation], timeout: 1.0)
        XCTAssertEqual(events, ["dismiss", "followUp"])
    }

    // MARK: - Helpers

    private func makeSolidPNGData(width: Int, height: Int) throws -> Data {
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
        ctx.setFillColor(CGColor(red: 0.16, green: 0.52, blue: 0.88, alpha: 1.0))
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let cgImage = try XCTUnwrap(ctx.makeImage())

        let data = NSMutableData()
        let dest = try XCTUnwrap(CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(dest, cgImage, nil)
        XCTAssertTrue(CGImageDestinationFinalize(dest))
        return data as Data
    }
}
