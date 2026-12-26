import Foundation
import XCTest
@testable import Kown

/// 验证 10 路合入后的跨路胶水衔接（Cross-Track Glue Wiring）：
/// 1) feat-06 ToolDefinition `rawInputSchemaJSON` / 递归 Schema → feat-09 三大 LLM 客户端工具序列化（含 Gemini 元字段自动清理）；
/// 2) feat-07 `Attachment.PDFPayload.rawPDFData` → feat-09 `ChatOptions.nativeDocuments` + `thinkingLevel` 透传；
/// 3) feat-02 `KownHandoff` → `AppViewModel.handleHandoff`（联动 feat-07 按需加载 + 草稿恢复）。
final class CrossTrackIntegrationGlueTests: XCTestCase {

    // MARK: - 1. Recursive MCP Schema Passthrough (feat-06 -> feat-09)

    func testThreeClientsPreserveNestedRawInputSchemaAndGeminiSanitizesMetaKeys() throws {
        let rawSchemaObj: [String: Any] = [
            "$schema": "https://json-schema.org/draft/2020-12/schema",
            "$id": "urn:kown:test-tool",
            "type": "object",
            "additionalProperties": false,
            "properties": [
                "filter": [
                    "type": "object",
                    "additionalProperties": false,
                    "properties": [
                        "tags": [
                            "type": "array",
                            "items": [
                                "type": "string",
                                "enum": ["urgent", "research", "review"]
                            ]
                        ],
                        "additionalProperties": [
                            "type": "string",
                            "description": "A literal user property named additionalProperties"
                        ]
                    ],
                    "required": ["tags"]
                ]
            ],
            "required": ["filter"]
        ]
        let rawData = try JSONSerialization.data(withJSONObject: rawSchemaObj, options: [.sortedKeys])
        let tool = LLMTool(
            name: "mcp_search_items",
            description: "Search items with nested filter",
            parameters: ToolParameters(
                properties: [:],
                required: ["filter"],
                rawInputSchemaJSON: rawData
            )
        )

        // OpenAI: preserves complete nested schema
        let openAITool = OpenAICompatibleClient.serializeTool(tool)
        let openAIFn = try XCTUnwrap(openAITool["function"] as? [String: Any])
        let openAIParams = try XCTUnwrap(openAIFn["parameters"] as? [String: Any])
        let openAIFilter = try XCTUnwrap((openAIParams["properties"] as? [String: Any])?["filter"] as? [String: Any])
        let openAITags = try XCTUnwrap((openAIFilter["properties"] as? [String: Any])?["tags"] as? [String: Any])
        let openAIItems = try XCTUnwrap(openAITags["items"] as? [String: Any])
        XCTAssertEqual(openAIItems["enum"] as? [String], ["urgent", "research", "review"])

        // Anthropic: preserves complete nested input_schema
        let anthropicTool = AnthropicClient.serializeTool(tool)
        let anthropicSchema = try XCTUnwrap(anthropicTool["input_schema"] as? [String: Any])
        let anthropicFilter = try XCTUnwrap((anthropicSchema["properties"] as? [String: Any])?["filter"] as? [String: Any])
        XCTAssertEqual(anthropicFilter["required"] as? [String], ["tags"])

        // Gemini: strips unsupported $schema / $id / additionalProperties meta-keys recursively,
        // while keeping nested items/enum AND keeping a literal property inside "properties".
        let geminiTool = GeminiClient.serializeTool(tool)
        let geminiParams = try XCTUnwrap(geminiTool["parameters"] as? [String: Any])
        XCTAssertNil(geminiParams["$schema"])
        XCTAssertNil(geminiParams["$id"])
        XCTAssertNil(geminiParams["additionalProperties"])
        XCTAssertEqual(geminiParams["type"] as? String, "object")

        let geminiFilter = try XCTUnwrap((geminiParams["properties"] as? [String: Any])?["filter"] as? [String: Any])
        XCTAssertNil(geminiFilter["additionalProperties"])
        let geminiFilterProps = try XCTUnwrap(geminiFilter["properties"] as? [String: Any])
        XCTAssertNotNil(geminiFilterProps["additionalProperties"], "Literal property inside properties map must not be stripped")
        let geminiTags = try XCTUnwrap(geminiFilterProps["tags"] as? [String: Any])
        let geminiItems = try XCTUnwrap(geminiTags["items"] as? [String: Any])
        XCTAssertEqual(geminiItems["enum"] as? [String], ["urgent", "research", "review"])
    }

    // MARK: - 2. Native PDF Mapping & ThinkingLevel Passthrough (feat-07 -> feat-09)

    @MainActor
    func testNativePDFMappingSupportsProviderFilteringAndThinkingLevelPassthrough() {
        let pdfBytes = Data("%PDF-1.4\nhello".utf8)
        let attachments: [Attachment] = [
            .pdf(Attachment.PDFPayload(
                id: UUID(),
                name: "spec.pdf",
                extractedText: "Spec text",
                pageCount: 2,
                byteCount: pdfBytes.count,
                url: URL(fileURLWithPath: "/tmp/spec.pdf"),
                rawPDFData: pdfBytes,
                ocrAppliedPages: 0
            )),
            .pdf(Attachment.PDFPayload(
                id: UUID(),
                name: "legacy.pdf",
                extractedText: "No raw bytes",
                pageCount: 1,
                byteCount: 10,
                url: URL(fileURLWithPath: "/tmp/legacy.pdf"),
                rawPDFData: nil,
                ocrAppliedPages: 0
            ))
        ]

        let docs = AppViewModel.nativeDocuments(from: attachments)
        XCTAssertEqual(docs.count, 1)
        XCTAssertEqual(docs[0].fileName, "spec.pdf")
        XCTAssertEqual(docs[0].mimeType, "application/pdf")
        XCTAssertEqual(docs[0].data, pdfBytes)

        let claude = ProviderConfig(displayName: "Claude", kind: .anthropic, thinkingLevel: .high)
        let gemini = ProviderConfig(displayName: "Gemini", kind: .gemini, thinkingLevel: .medium)
        let openAI = ProviderConfig(displayName: "OpenAI", kind: .openAICompatible, vendor: "openai", thinkingLevel: .low)
        let ollama = ProviderConfig(displayName: "Ollama", kind: .openAICompatible, baseURL: "http://localhost:11434/v1", vendor: "ollama")
        let cli = ProviderConfig(displayName: "CLI", kind: .cliCommand)

        XCTAssertTrue(AppViewModel.supportsNativePDF(claude))
        XCTAssertTrue(AppViewModel.supportsNativePDF(gemini))
        XCTAssertTrue(AppViewModel.supportsNativePDF(openAI))
        XCTAssertFalse(AppViewModel.supportsNativePDF(ollama))
        XCTAssertFalse(AppViewModel.supportsNativePDF(cli))

        let vm = AppViewModel()
        let opts = vm.optionsFor(config: claude, systemPromptOverride: "sys")
        XCTAssertEqual(opts.thinkingLevel, .high)
        XCTAssertEqual(opts.systemPrompt, "sys")
    }

    // MARK: - 3. Handoff Receive Glue (feat-02 + feat-07)

    @MainActor
    func testHandleHandoffSelectsConversationAndRestoresDraftWhenPromptEmpty() {
        let vm = AppViewModel()
        let conv = Conversation(title: "接力测试会话", mode: .direct)
        vm.conversations = [conv]
        vm.selectedConversationID = nil
        vm.prompt = ""

        let payload = KownHandoff.ConversationPayload(
            conversation: conv,
            draftPrompt: "继续刚才的问题"
        )
        let opened = vm.handleHandoff(payload)
        XCTAssertTrue(opened)
        XCTAssertEqual(vm.selectedConversationID, conv.id)
        XCTAssertEqual(vm.prompt, "继续刚才的问题")
    }
}
