import XCTest
import SwiftUI
@testable import Kown

/// 验证 iPhone Duo 屏幕形态感知基座（5.4" 外屏 / 7.6" 内屏 / 宽屏画布、铰链安全间距与形态预览）。
final class iPhoneDuoLayoutContextTests: XCTestCase {

    func testOuter54AutoResolvesToOuterCompactWithZeroHinge() {
        let ctx = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.outerLogicalSize,
            horizontalSizeClass: .compact,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(ctx.posture, .outerCompact)
        XCTAssertTrue(ctx.isOuterCompact)
        XCTAssertFalse(ctx.showsHingeGutter)
        XCTAssertEqual(ctx.hingeGutter, 0)
        XCTAssertEqual(ctx.recommendedComparisonColumns(modelCount: 4, availableWidth: 440), 1)
    }

    func testInner76AutoResolvesToInnerUnfoldedWithHingeGutter() {
        let portrait = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.innerLogicalPortraitSize,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(portrait.posture, .innerUnfolded)
        XCTAssertTrue(portrait.isInnerUnfolded)
        XCTAssertTrue(portrait.showsHingeGutter)
        XCTAssertEqual(portrait.hingeGutter, iPhoneDuoSpec.innerHingeSafeGutter)
        // 内屏展开态下，聊天列够宽时固定 2 列（2-up 或 2×2），避开中央折痕。
        XCTAssertEqual(portrait.recommendedComparisonColumns(modelCount: 2, availableWidth: 620), 2)
        XCTAssertEqual(portrait.recommendedComparisonColumns(modelCount: 4, availableWidth: 620), 2)
        // 若被侧栏挤到窄于阈值，自动退回 1 列避免卡片被压扁。
        XCTAssertEqual(portrait.recommendedComparisonColumns(modelCount: 2, availableWidth: 360), 1)

        let landscape = iPhoneDuoLayoutContext.resolve(
            containerSize: iPhoneDuoSpec.innerLogicalLandscapeSize,
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(landscape.posture, .innerUnfolded)
        XCTAssertEqual(landscape.hingeGutter, 24)
        XCTAssertEqual(landscape.recommendedComparisonColumns(modelCount: 3, availableWidth: 600), 2)
    }

    func testWideIPadAndDesktopResolveToDesktopWide() {
        let iPad = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1180, height: 820),
            horizontalSizeClass: .regular,
            verticalSizeClass: .regular,
            previewMode: .auto,
            isMacOS: false
        )
        XCTAssertEqual(iPad.posture, .desktopWide)
        XCTAssertFalse(iPad.showsHingeGutter)

        let mac = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1440, height: 900),
            horizontalSizeClass: nil,
            verticalSizeClass: nil,
            previewMode: .auto,
            isMacOS: true
        )
        XCTAssertEqual(mac.posture, .desktopWide)
        XCTAssertEqual(mac.recommendedComparisonColumns(modelCount: 3, availableWidth: 1500), 3)
    }

    func testPreviewModesOverrideAutoDetection() {
        let outerPreview = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1440, height: 900),
            horizontalSizeClass: nil,
            verticalSizeClass: nil,
            previewMode: .outer54,
            isMacOS: true
        )
        XCTAssertEqual(outerPreview.posture, .outerCompact)
        XCTAssertTrue(outerPreview.isSimulatedPreview)
        XCTAssertEqual(outerPreview.containerSize, iPhoneDuoSpec.outerLogicalSize)
        XCTAssertEqual(outerPreview.hingeGutter, 0)

        let innerPreview = iPhoneDuoLayoutContext.resolve(
            containerSize: CGSize(width: 1440, height: 900),
            horizontalSizeClass: nil,
            verticalSizeClass: nil,
            previewMode: .inner76,
            isMacOS: true
        )
        XCTAssertEqual(innerPreview.posture, .innerUnfolded)
        XCTAssertTrue(innerPreview.isSimulatedPreview)
        XCTAssertEqual(innerPreview.containerSize, iPhoneDuoSpec.innerLogicalLandscapeSize)
        XCTAssertEqual(innerPreview.hingeGutter, 24)
    }
}
