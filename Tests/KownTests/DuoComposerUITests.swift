import XCTest
@testable import Kown

/// 覆盖 iPhone Duo 底部输入坞（InputBarView）在内外屏、矮横屏、键盘态、
/// 拇指热区、附件预览芯片、发送受阻引导与提示词润色面板下的纯布局逻辑。
final class DuoComposerUITests: XCTestCase {

    // MARK: - Round 13: Duo 内外屏输入坞形态与编辑器一致性

    func testSurfaceModeClassificationForDuoScreensAndDesktop() {
        // Duo 5.4" 外屏竖屏
        XCTAssertEqual(
            DuoComposerDockMetrics.surfaceMode(isIOS: true, usesCompactPhoneChrome: true, compactChrome: false),
            .outerCompact
        )
        // Duo 5.4" 外屏矮横屏
        XCTAssertEqual(
            DuoComposerDockMetrics.surfaceMode(isIOS: true, usesCompactPhoneChrome: true, compactChrome: true),
            .outerShortLandscape
        )
        // Duo 7.6" 内屏展开（regular × regular）
        XCTAssertEqual(
            DuoComposerDockMetrics.surfaceMode(isIOS: true, usesCompactPhoneChrome: false, compactChrome: false),
            .innerExpanded
        )
        // macOS 桌面端
        XCTAssertEqual(
            DuoComposerDockMetrics.surfaceMode(isIOS: false, usesCompactPhoneChrome: false, compactChrome: false),
            .desktop
        )
    }

    func testOuterAndInnerScreenHorizontalInsetsAndMaxWidth() {
        // 外屏紧凑边距 12pt 且不限最大宽度以最大化单手输入区
        XCTAssertEqual(DuoComposerDockMetrics.outerHorizontalInset(for: .outerCompact), 12)
        XCTAssertEqual(DuoComposerDockMetrics.outerHorizontalInset(for: .outerShortLandscape), 12)
        XCTAssertNil(DuoComposerDockMetrics.contentMaxWidth(for: .outerCompact))
        XCTAssertNil(DuoComposerDockMetrics.contentMaxWidth(for: .outerShortLandscape))

        // 内屏 16pt 边距 + 760pt 舒适阅读上限
        XCTAssertEqual(DuoComposerDockMetrics.outerHorizontalInset(for: .innerExpanded), 16)
        XCTAssertEqual(DuoComposerDockMetrics.contentMaxWidth(for: .innerExpanded), 760)
        XCTAssertGreaterThan(
            DuoComposerDockMetrics.dockCornerRadius(for: .innerExpanded, isKeyboardCompact: false),
            DuoComposerDockMetrics.dockCornerRadius(for: .outerShortLandscape, isKeyboardCompact: false)
        )
    }

    func testShortLandscapeCompressesHeightRelativeToOuterAndInner() {
        let shortMinH = DuoComposerDockMetrics.promptMinHeight(for: .outerShortLandscape, isKeyboardCompact: false)
        let outerMinH = DuoComposerDockMetrics.promptMinHeight(for: .outerCompact, isKeyboardCompact: false)
        let innerMinH = DuoComposerDockMetrics.promptMinHeight(for: .innerExpanded, isKeyboardCompact: false)

        XCTAssertLessThan(shortMinH, outerMinH)
        XCTAssertLessThanOrEqual(outerMinH, innerMinH)

        XCTAssertLessThan(
            DuoComposerDockMetrics.largePromptMaxHeight(for: .outerShortLandscape, isKeyboardCompact: false),
            DuoComposerDockMetrics.largePromptMaxHeight(for: .outerCompact, isKeyboardCompact: false)
        )
        XCTAssertLessThan(
            DuoComposerDockMetrics.largePromptMaxHeight(for: .outerCompact, isKeyboardCompact: false),
            DuoComposerDockMetrics.largePromptMaxHeight(for: .innerExpanded, isKeyboardCompact: false)
        )
    }

    func testLargeTextEditorCompensatesNativeInsetsWithoutCollapsing() {
        for mode in [DuoDockSurfaceMode.outerShortLandscape, .outerCompact, .innerExpanded, .desktop] {
            let regular = DuoComposerDockMetrics.editorContentPadding(for: mode, isKeyboardCompact: false, isLargeEditor: false)
            let large = DuoComposerDockMetrics.editorContentPadding(for: mode, isKeyboardCompact: false, isLargeEditor: true)
            XCTAssertLessThan(large.horizontal, regular.horizontal)
            XCTAssertLessThan(large.vertical, regular.vertical)
            XCTAssertGreaterThanOrEqual(large.horizontal, 5)
            XCTAssertGreaterThanOrEqual(large.vertical, 3)
        }
    }

    func testToolRowAvailableWidthRespectsOuterInsetsDockPaddingAndInnerCap() {
        // Duo 5.4" 外屏竖屏 466pt：扣 24 外边距 + 18 坞内边距 = 424pt
        XCTAssertEqual(
            DuoComposerDockMetrics.toolRowAvailableWidth(shellWidth: 466, mode: .outerCompact, isKeyboardCompact: false),
            424
        )
        // 超宽内屏 1100pt：先钳制到 760pt 再扣 24 坞内边距 = 736pt
        XCTAssertEqual(
            DuoComposerDockMetrics.toolRowAvailableWidth(shellWidth: 1100, mode: .innerExpanded, isKeyboardCompact: false),
            736
        )
        // 未测量或无效宽度返回 0
        XCTAssertEqual(DuoComposerDockMetrics.toolRowAvailableWidth(shellWidth: 0, mode: .outerCompact, isKeyboardCompact: false), 0)
        XCTAssertEqual(DuoComposerDockMetrics.toolRowAvailableWidth(shellWidth: .nan, mode: .outerCompact, isKeyboardCompact: false), 0)
    }

    // MARK: - Round 14: 拇指热区、分组展开策略与发送按钮尺寸

    func testIOSTapTargetsAlwaysMeet44ptMinimum() {
        for mode in [DuoDockSurfaceMode.outerShortLandscape, .outerCompact, .innerExpanded] {
            XCTAssertGreaterThanOrEqual(DuoComposerDockMetrics.toolButtonHitTarget(for: mode), 44)
            XCTAssertGreaterThanOrEqual(DuoComposerDockMetrics.sendButtonHitTarget(for: mode), 44)
            // 非键盘紧凑态发送按钮视觉尺寸在 iOS 上也显著大于旧版 30pt
            XCTAssertGreaterThanOrEqual(
                DuoComposerDockMetrics.sendButtonVisualSize(for: mode, isKeyboardCompact: false),
                42
            )
        }
        // 内屏展开态发送按钮热区进一步加宽到 46pt
        XCTAssertEqual(DuoComposerDockMetrics.sendButtonHitTarget(for: .innerExpanded), 46)
        // 桌面端保持紧凑鼠标尺寸
        XCTAssertEqual(DuoComposerDockMetrics.toolButtonHitTarget(for: .desktop), 30)
        XCTAssertEqual(DuoComposerDockMetrics.sendButtonHitTarget(for: .desktop), 38)
    }

    func testSecondaryToolsExpandOnWideInnerAndStayCleanOnNarrowOuter() {
        // Duo 外屏竖屏常见 424pt 不展开次级按钮，避免工具行拥挤
        XCTAssertFalse(DuoComposerDockMetrics.showsExpandedSecondaryTools(rowWidth: 424, mode: .outerCompact))
        // Duo 外屏横屏宽至 600pt 允许展开
        XCTAssertTrue(DuoComposerDockMetrics.showsExpandedSecondaryTools(rowWidth: 600, mode: .outerShortLandscape))
        // Duo 内屏分栏窄列（340pt）收折次级项，横屏宽列（560pt）展开
        XCTAssertFalse(DuoComposerDockMetrics.showsExpandedSecondaryTools(rowWidth: 340, mode: .innerExpanded))
        XCTAssertTrue(DuoComposerDockMetrics.showsExpandedSecondaryTools(rowWidth: 560, mode: .innerExpanded))
    }

    func testActiveOverflowCountAccumulatesAllEnabledContexts() {
        XCTAssertEqual(
            DuoComposerDockMetrics.activeOverflowCount(
                deviceTools: false, mcp: false, deepAgent: false, deepResearch: false,
                hasSkill: false, hasPersona: false, hasGitHubRepo: false, hasKnowledgeInOverflow: false
            ),
            0
        )
        XCTAssertEqual(
            DuoComposerDockMetrics.activeOverflowCount(
                deviceTools: true, mcp: true, deepAgent: false, deepResearch: true,
                hasSkill: true, hasPersona: false, hasGitHubRepo: true, hasKnowledgeInOverflow: true
            ),
            6
        )
    }

    // MARK: - Round 15: 附件芯片格式化、发送受阻排版与润色面板

    func testFormattedByteCountHandlesSmallMediumAndLargeFiles() {
        XCTAssertEqual(ComposerSupport.formattedByteCount(-5), "0 B")
        XCTAssertEqual(ComposerSupport.formattedByteCount(0), "0 B")
        XCTAssertEqual(ComposerSupport.formattedByteCount(512), "512 B")
        XCTAssertEqual(ComposerSupport.formattedByteCount(1536), "1.5 KB")
        XCTAssertEqual(ComposerSupport.formattedByteCount(48 * 1024), "48 KB")
        XCTAssertEqual(ComposerSupport.formattedByteCount(2 * 1024 * 1024 + 512 * 1024), "2.5 MB")
    }

    func testAttachmentSymbolsAndBadges() {
        XCTAssertEqual(ComposerSupport.attachmentFileSymbol(fileName: "InputBarView.swift"), "chevron.left.forwardslash.chevron.right")
        XCTAssertEqual(ComposerSupport.attachmentFileSymbol(fileName: "config.json"), "curlybraces")
        XCTAssertEqual(ComposerSupport.attachmentFileSymbol(fileName: "README.md"), "doc.richtext")
        XCTAssertEqual(ComposerSupport.attachmentFileSymbol(fileName: "notes.txt"), "doc.text")

        XCTAssertEqual(ComposerSupport.attachmentPDFBadgeText(pageCount: 12), "12 页")
        XCTAssertEqual(ComposerSupport.attachmentPDFBadgeText(pageCount: 0), "PDF")

        XCTAssertEqual(ComposerSupport.attachmentImageBadgeText(pixelWidth: 1398, pixelHeight: 2034), "1398×2034")
        XCTAssertEqual(ComposerSupport.attachmentImageBadgeText(pixelWidth: 0, pixelHeight: 100), "图片")
    }

    func testAttachmentChipWidthsScaleBySurfaceMode() {
        XCTAssertLessThan(
            DuoComposerDockMetrics.attachmentTitleMaxWidth(for: .outerShortLandscape),
            DuoComposerDockMetrics.attachmentTitleMaxWidth(for: .outerCompact)
        )
        XCTAssertLessThan(
            DuoComposerDockMetrics.attachmentTitleMaxWidth(for: .outerCompact),
            DuoComposerDockMetrics.attachmentTitleMaxWidth(for: .innerExpanded)
        )
    }

    func testSendBlockedBannerStacksOnlyOnNarrowMobileWidths() {
        XCTAssertTrue(DuoComposerDockMetrics.stacksSendBlockedBanner(rowWidth: 340, mode: .outerCompact))
        XCTAssertFalse(DuoComposerDockMetrics.stacksSendBlockedBanner(rowWidth: 420, mode: .outerCompact))
        XCTAssertTrue(DuoComposerDockMetrics.stacksSendBlockedBanner(rowWidth: 350, mode: .innerExpanded))
        XCTAssertFalse(DuoComposerDockMetrics.stacksSendBlockedBanner(rowWidth: 560, mode: .innerExpanded))
        XCTAssertFalse(DuoComposerDockMetrics.stacksSendBlockedBanner(rowWidth: 300, mode: .desktop))
    }

    func testPromptComparisonSummaryAndEnhancerStacking() {
        XCTAssertNil(ComposerSupport.promptComparisonSummary(original: "你好", improved: nil))
        XCTAssertNil(ComposerSupport.promptComparisonSummary(original: "你好", improved: "   "))
        XCTAssertEqual(
            ComposerSupport.promptComparisonSummary(original: "写一个计划", improved: "请帮我写一个可执行的三周计划"),
            "5 → 14 字 (+9)"
        )
        XCTAssertEqual(
            ComposerSupport.promptComparisonSummary(original: "请帮我精简一下这段重复的话", improved: "请精简这段话"),
            "13 → 6 字 (-7)"
        )

        XCTAssertTrue(DuoComposerDockMetrics.stacksPromptEnhancerColumns(isCompactHorizontal: true, availableWidth: 700))
        XCTAssertTrue(DuoComposerDockMetrics.stacksPromptEnhancerColumns(isCompactHorizontal: false, availableWidth: 466))
        XCTAssertFalse(DuoComposerDockMetrics.stacksPromptEnhancerColumns(isCompactHorizontal: false, availableWidth: 669))
        XCTAssertLessThan(
            DuoComposerDockMetrics.improvePreviewMaxHeight(for: .outerShortLandscape, isKeyboardCompact: true),
            DuoComposerDockMetrics.improvePreviewMaxHeight(for: .innerExpanded, isKeyboardCompact: false)
        )
    }

    // MARK: - Round 16: ActiveProviderBar 边线对齐与胶囊交互逻辑

    func testActiveProviderBarStrictlyAlignsWithInputDockEdges() {
        for mode in [DuoDockSurfaceMode.outerShortLandscape, .outerCompact, .innerExpanded, .desktop] {
            XCTAssertEqual(
                ActiveProviderBarLayout.outerHorizontalInset(for: mode),
                DuoComposerDockMetrics.outerHorizontalInset(for: mode),
                "ActiveProviderBar 左右边距必须与 InputBarView 严格一致"
            )
            XCTAssertEqual(
                ActiveProviderBarLayout.contentMaxWidth(for: mode),
                DuoComposerDockMetrics.contentMaxWidth(for: mode),
                "ActiveProviderBar 最大宽度必须与 InputBarView 严格一致"
            )
        }
    }

    func testActiveProviderBarModeSwitchingAndSubtitles() {
        // Direct / Compare / Translate 支持点击切换；Structured / Tournament 只读展示参赛池
        XCTAssertTrue(ActiveProviderBarLayout.allowsQuickSwitching(for: .direct))
        XCTAssertTrue(ActiveProviderBarLayout.allowsQuickSwitching(for: .compare))
        XCTAssertTrue(ActiveProviderBarLayout.allowsQuickSwitching(for: .translate))
        XCTAssertFalse(ActiveProviderBarLayout.allowsQuickSwitching(for: .structured))
        XCTAssertFalse(ActiveProviderBarLayout.allowsQuickSwitching(for: .tournament))

        // 内屏与桌面展示模型副标题，外屏保持紧凑单行
        XCTAssertFalse(ActiveProviderBarLayout.showsModelSubtitle(for: .outerCompact))
        XCTAssertFalse(ActiveProviderBarLayout.showsModelSubtitle(for: .outerShortLandscape))
        XCTAssertTrue(ActiveProviderBarLayout.showsModelSubtitle(for: .innerExpanded))
        XCTAssertTrue(ActiveProviderBarLayout.showsModelSubtitle(for: .desktop))

        // iOS 正常态快捷操作按钮保持 ≥44pt 热区
        XCTAssertEqual(ActiveProviderBarLayout.actionHitTargetHeight(for: .outerCompact), 44)
        XCTAssertEqual(ActiveProviderBarLayout.actionHitTargetHeight(for: .innerExpanded), 44)
    }

    func testCompactModelSlugAndCompareSlotTags() {
        XCTAssertEqual(ActiveProviderBarLayout.compactModelSlug("models/gemini-2.5-pro"), "gemini-2.5-pro")
        XCTAssertEqual(
            ActiveProviderBarLayout.compactModelSlug("accounts/fireworks/models/deepseek-v3"),
            "deepseek-v3"
        )
        let truncated = ActiveProviderBarLayout.compactModelSlug("claude-3-7-sonnet-20250219-extended-thinking", maxCharacters: 20)
        XCTAssertEqual(truncated.count, 20)
        XCTAssertTrue(truncated.hasSuffix("…"))

        // Compare 模式两模型显示 A / B 槽位标签，单模型或非 Compare 模式不显示
        XCTAssertEqual(ActiveProviderBarLayout.compareSlotTag(index: 0, total: 2, mode: .compare), "A")
        XCTAssertEqual(ActiveProviderBarLayout.compareSlotTag(index: 1, total: 2, mode: .compare), "B")
        XCTAssertNil(ActiveProviderBarLayout.compareSlotTag(index: 0, total: 1, mode: .compare))
        XCTAssertNil(ActiveProviderBarLayout.compareSlotTag(index: 0, total: 2, mode: .tournament))
    }
}
