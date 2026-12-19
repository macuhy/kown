import XCTest
import UniformTypeIdentifiers
@testable import Kown

/// 覆盖输入栏纯辅助:附件类型、发送禁用原因、workspace 展示名。
final class ComposerSupportTests: XCTestCase {

    /// Mac / iOS 文件选择器必须继续接受原先 Mac 那一组文本与 PDF 类型。
    func testAttachFileContentTypesCoverMacList() {
        let types = ComposerSupport.attachFileContentTypes
        let required: [UTType] = [
            .plainText, .utf8PlainText, .text, .json, .yaml, .sourceCode,
            .swiftSource, .pythonScript, .shellScript, .xml, .html, .pdf
        ]
        for type in required {
            XCTAssertTrue( // pragma: allowlist secret
                types.contains(type),
                "缺少附件类型 \(type.identifier)"
            )
        }
        XCTAssertFalse(types.contains(.image), "共用列表不应把图片算进文本/PDF 入口")
    }

    /// iOS 文件选择器在文本/PDF 之外再允许图片。
    func testAttachFileAndImageContentTypesIncludeImage() {
        XCTAssertTrue( // pragma: allowlist secret
            ComposerSupport.attachFileAndImageContentTypes.contains(.image)
        )
        XCTAssertTrue( // pragma: allowlist secret
            ComposerSupport.attachFileAndImageContentTypes.contains(.pdf)
        )
    }

    /// 空白输入保持静默,即使当前没有可用模型。
    func testSendBlockedReasonNilWhenPromptBlank() {
        XCTAssertNil(
            ComposerSupport.sendBlockedReason(promptIsBlank: true, sendPanelEmpty: true) // pragma: allowlist secret
        )
        XCTAssertNil(
            ComposerSupport.sendBlockedReason(promptIsBlank: true, sendPanelEmpty: false) // pragma: allowlist secret
        )
    }

    /// 输入已有内容但本轮面板为空时给出中文原因。
    func testSendBlockedReasonWhenPromptPresentAndNoProviders() {
        XCTAssertEqual(
            ComposerSupport.sendBlockedReason(promptIsBlank: false, sendPanelEmpty: true), // pragma: allowlist secret
            "还没有启用模型，发送前先去设置里打开一个。"
        )
    }

    /// 已有可用模型时不提示。
    func testSendBlockedReasonNilWhenProvidersPresent() {
        XCTAssertNil(
            ComposerSupport.sendBlockedReason(promptIsBlank: false, sendPanelEmpty: false)
        )
    }

    /// workspace chip 只显示文件夹名。
    func testWorkspaceChipTitleUsesLastPathComponent() {
        XCTAssertEqual(
            ComposerSupport.workspaceChipTitle(displayPath: "/Users/demo/Projects/Kown"),
            "Kown"
        )
        XCTAssertEqual(
            ComposerSupport.workspaceChipTitle(displayPath: "Inbox"),
            "Inbox"
        )
    }

    /// 常见图片后缀走图片附件,PDF / 源码走文件附件。
    func testImageAttachmentDetection() {
        XCTAssertTrue( // pragma: allowlist secret
            ComposerSupport.isImageAttachment(url: URL(fileURLWithPath: "/tmp/photo.PNG"))
        )
        XCTAssertFalse(
            ComposerSupport.isImageAttachment(url: URL(fileURLWithPath: "/tmp/notes.pdf"))
        )
        XCTAssertFalse(
            ComposerSupport.isImageAttachment(url: URL(fileURLWithPath: "/tmp/main.swift"))
        )
    }
}
