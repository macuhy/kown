import Foundation
import XCTest
@testable import Kown

/// 覆盖第 09 路全部核心能力：
/// 1) ResilientLLMGateway（429/5xx/529 首包前退避重试、Retry-After、首包后不重试保护、备用线路熔断切换与载荷保留）；
/// 2) 三大 Client 统一思考深度与原生 PDF 直传 + Gemini x-goog-api-key 请求头；
/// 3) ProviderModelCatalog 日期后缀单价匹配修复、自定义单价覆盖与 UsageStore 缓存折扣修复；
/// 4) ModelCatalogSyncService 多厂商 /models 请求构造、响应解析与本地缓存；
/// 5) ResponseState TTFT/TPS 打点、TelemetryStore 跨设备落盘与 P50/P95/429/可用率统计；
/// 6) 四维帕累托最优前沿（ParetoFrontierAnalyzer）筛选算法。
final class ResilientGatewayAndTelemetryTests: XCTestCase {

    // MARK: - Helpers

    private final class MockLLMClient: LLMClient, @unchecked Sendable {
        struct Invocation: Sendable {
            let prompt: String
            let baseURL: String
            let model: String
            let apiKey: String
            let imageCount: Int
            let nativeDocumentCount: Int
            let toolCount: Int
            let hasToolContext: Bool
            let thinkingLevel: ThinkingLevel?
        }

        private let lock = NSLock()
        private(set) var invocations: [Invocation] = []
        private let handler: @Sendable (Int, Invocation) -> AsyncThrowingStream<LLMStreamChunk, Error>

        init(handler: @escaping @Sendable (Int, Invocation) -> AsyncThrowingStream<LLMStreamChunk, Error>) {
            self.handler = handler
        }

        func stream(
            prompt: String,
            options: ChatOptions,
            config: ProviderConfig,
            apiKey: String
        ) -> AsyncThrowingStream<LLMStreamChunk, Error> {
            let invocation = Invocation(
                prompt: prompt,
                baseURL: config.baseURL,
                model: config.model,
                apiKey: apiKey,
                imageCount: options.images.count,
                nativeDocumentCount: options.nativeDocuments.count,
                toolCount: options.tools.count,
                hasToolContext: options.toolContext != nil,
                thinkingLevel: options.thinkingLevel
            )
            lock.lock()
            let index = invocations.count
            invocations.append(invocation)
            lock.unlock()
            return handler(index, invocation)
        }
    }

    private final class Box<T>: @unchecked Sendable {
        private let lock = NSLock()
        private var storage: T
        init(_ value: T) { self.storage = value }
        var value: T {
            get { lock.lock(); defer { lock.unlock() }; return storage }
            set { lock.lock(); defer { lock.unlock() }; storage = newValue }
        }
        func mutate(_ body: (inout T) -> Void) {
            lock.lock()
            body(&storage)
            lock.unlock()
        }
    }

    // MARK: - 1. ResilientLLMGateway: Pre-first-token retry & Retry-After

    func testGatewayRetries429And5xxBeforeFirstTokenWithBackoffAndToolEvents() async throws {
        let recordedSleeps = Box<[TimeInterval]>([])
        let recordedTelemetry = Box<[TelemetrySample]>([])
        let mock = MockLLMClient { attempt, _ in
            AsyncThrowingStream { c in
                switch attempt {
                case 0:
                    c.finish(throwing: LLMError.httpErrorWithRetryAfter(status: 429, body: "rate limited", retryAfter: 1.5))
                case 1:
                    c.finish(throwing: LLMError.httpError(status: 529, body: "overloaded"))
                case 2:
                    c.finish(throwing: LLMError.httpError(status: 503, body: "unavailable"))
                default:
                    c.yield(.text("恢复成功"))
                    c.yield(.usage(inputTokens: 100, outputTokens: 20, cachedInputTokens: 0))
                    c.finish()
                }
            }
        }

        let breaker = EndpointCircuitBreaker(cooldownSeconds: 60)
        let gateway = ResilientLLMGateway(
            base: mock,
            policy: .default,
            circuitBreaker: breaker,
            sleep: { delay in recordedSleeps.mutate { $0.append(delay) } },
            jitterProvider: { _ in 0.0 },
            telemetryRecorder: { sample in recordedTelemetry.mutate { $0.append(sample) } }
        )

        let cfg = ProviderConfig(
            displayName: "Primary",
            kind: .openAICompatible,
            baseURL: "https://primary.example/v1",
            model: "gpt-5.4"
        )

        var collectedText = ""
        var toolEvents: [String] = []
        for try await chunk in gateway.stream(prompt: "hi", options: .default, config: cfg, apiKey: "k-primary") {
            switch chunk {
            case .text(let t): collectedText += t
            case .toolEvent(let e): toolEvents.append(e)
            default: break
            }
        }

        XCTAssertEqual(collectedText, "恢复成功")
        XCTAssertEqual(mock.invocations.count, 4)
        // 第 1 次用 Retry-After: 1.5s；第 2 次退避表 index 1 = 2.0s；第 3 次退避表 index 2 = 4.2s
        XCTAssertEqual(recordedSleeps.value, [1.5, 2.0, 4.2])
        XCTAssertEqual(toolEvents.count, 3)
        XCTAssertTrue(toolEvents[0].contains("429"))
        XCTAssertTrue(toolEvents[1].contains("529"))
        XCTAssertTrue(toolEvents[2].contains("503"))
        XCTAssertEqual(recordedTelemetry.value.count, 1)
        XCTAssertEqual(recordedTelemetry.value.first?.succeeded, true)
        XCTAssertEqual(recordedTelemetry.value.first?.hitRateLimit429, true)
    }

    func testGatewayDoesNotRetryAfterFirstTokenIsEmitted() async {
        let recordedSleeps = Box<[TimeInterval]>([])
        let recordedTelemetry = Box<[TelemetrySample]>([])
        let mock = MockLLMClient { _, _ in
            AsyncThrowingStream { c in
                c.yield(.text("已经吐出首包正文"))
                c.finish(throwing: LLMError.httpError(status: 503, body: "mid-stream drop"))
            }
        }

        let gateway = ResilientLLMGateway(
            base: mock,
            policy: .default,
            circuitBreaker: EndpointCircuitBreaker(cooldownSeconds: 60),
            sleep: { delay in recordedSleeps.mutate { $0.append(delay) } },
            jitterProvider: { _ in 0.0 },
            telemetryRecorder: { sample in recordedTelemetry.mutate { $0.append(sample) } }
        )

        let fb = ProviderFallbackEndpoint(label: "备用中转", baseURL: "https://backup.example/v1")
        let cfg = ProviderConfig(
            displayName: "Primary",
            kind: .openAICompatible,
            baseURL: "https://primary.example/v1",
            model: "gpt-5.4",
            fallbackEndpoints: [fb]
        )

        var received = ""
        var caughtError: Error?
        do {
            for try await chunk in gateway.stream(prompt: "hi", options: .default, config: cfg, apiKey: "k1") {
                if case .text(let t) = chunk { received += t }
            }
        } catch {
            caughtError = error
        }

        XCTAssertEqual(received, "已经吐出首包正文")
        XCTAssertNotNil(caughtError)
        // 首包后严禁重试、严禁切换备用线路
        XCTAssertEqual(mock.invocations.count, 1)
        XCTAssertTrue(recordedSleeps.value.isEmpty)
        XCTAssertEqual(recordedTelemetry.value.first?.succeeded, false)
    }

    func testGatewayFailoverPreservesPayloadAndCircuitBreakerCooldown() async throws {
        let clock = Box<Date>(Date(timeIntervalSince1970: 1_700_000_000))
        let breaker = EndpointCircuitBreaker(cooldownSeconds: 60, now: { clock.value })
        let primaryShouldFail = Box<Bool>(true)

        let mock = MockLLMClient { _, inv in
            AsyncThrowingStream { c in
                if inv.baseURL.contains("primary") && primaryShouldFail.value {
                    c.finish(throwing: LLMError.httpError(status: 502, body: "bad gateway"))
                    return
                }
                c.yield(.text("OK from \(inv.baseURL)"))
                c.finish()
            }
        }

        let fallbackID = UUID()
        let fallback = ProviderFallbackEndpoint(
            id: fallbackID,
            label: "新加坡备用",
            baseURL: "https://backup.example/v1",
            model: "claude-sonnet-4-6"
        )
        let cfg = ProviderConfig(
            displayName: "Anthropic",
            kind: .anthropic,
            baseURL: "https://primary.example/v1",
            model: "claude-opus-4-7",
            fallbackEndpoints: [fallback]
        )

        var policy = ResilientLLMGateway.Policy.default
        policy.retryDelays = [0.1] // 单次重试加速测试

        let gateway = ResilientLLMGateway(
            base: mock,
            policy: policy,
            circuitBreaker: breaker,
            sleep: { _ in },
            jitterProvider: { _ in 0 },
            now: { clock.value },
            fallbackAPIKeyResolver: { id, primaryKey in
                id == fallbackID ? "k-fallback" : primaryKey
            },
            telemetryRecorder: { _ in }
        )

        var opts = ChatOptions()
        opts.images = [
            Attachment.ImagePayload(
                id: UUID(),
                name: "chart.png",
                mimeType: "image/png",
                base64: "iVBORw0KGgo=",
                pixelWidth: 120,
                pixelHeight: 80,
                url: URL(fileURLWithPath: "/tmp/chart.png")
            )
        ]
        opts.nativeDocuments = [NativeDocumentPayload(fileName: "spec.pdf", data: Data("%PDF-1.4".utf8))]
        opts.tools = [ToolCatalog.webSearch]
        opts.toolContext = ToolContext(codeExec: true)
        opts.thinkingLevel = .high

        // 第一次调用：主线路重试耗尽 → 触发 60s 熔断 → 无缝切至备用线路且完整保留所有载荷
        var out1 = ""
        for try await chunk in gateway.stream(prompt: "analyze", options: opts, config: cfg, apiKey: "k-primary") {
            if case .text(let t) = chunk { out1 += t }
        }
        XCTAssertEqual(out1, "OK from https://backup.example/v1")
        XCTAssertEqual(mock.invocations.count, 3) // primary x2 + backup x1
        let backupInv = mock.invocations[2]
        XCTAssertEqual(backupInv.baseURL, "https://backup.example/v1")
        XCTAssertEqual(backupInv.model, "claude-sonnet-4-6")
        XCTAssertEqual(backupInv.apiKey, "k-fallback")
        XCTAssertEqual(backupInv.imageCount, 1)
        XCTAssertEqual(backupInv.nativeDocumentCount, 1)
        XCTAssertEqual(backupInv.toolCount, 1)
        XCTAssertTrue(backupInv.hasToolContext)
        XCTAssertEqual(backupInv.thinkingLevel, .high)

        // 30s 后（仍在 60s 熔断期内）：直接跳过主线路，零重试直连备用线路
        clock.value = clock.value.addingTimeInterval(30)
        var out2 = ""
        var events2: [String] = []
        for try await chunk in gateway.stream(prompt: "analyze2", options: opts, config: cfg, apiKey: "k-primary") {
            if case .text(let t) = chunk { out2 += t }
            if case .toolEvent(let e) = chunk { events2.append(e) }
        }
        XCTAssertEqual(out2, "OK from https://backup.example/v1")
        XCTAssertEqual(mock.invocations.count, 4) // 仅调用一次 backup
        XCTAssertEqual(mock.invocations[3].baseURL, "https://backup.example/v1")
        XCTAssertTrue(events2.contains { $0.contains("熔断冷却期") })

        // 再过 35s（总计 65s > 60s 冷却结束）且主线路恢复：自动回切主线路
        clock.value = clock.value.addingTimeInterval(35)
        primaryShouldFail.value = false
        var out3 = ""
        for try await chunk in gateway.stream(prompt: "analyze3", options: opts, config: cfg, apiKey: "k-primary") {
            if case .text(let t) = chunk { out3 += t }
        }
        XCTAssertEqual(out3, "OK from https://primary.example/v1")
        XCTAssertEqual(mock.invocations.count, 5)
        XCTAssertEqual(mock.invocations[4].baseURL, "https://primary.example/v1")
    }

    func testRetryAfterHeaderParsingSupportsSecondsAndHTTPDate() {
        let now = Date(timeIntervalSince1970: 1_761_031_600) // Tue, 21 Oct 2025 07:26:40 GMT
        XCTAssertEqual(LLMError.parseRetryAfter("3", now: now) ?? -1, 3.0, accuracy: 0.001)
        XCTAssertEqual(LLMError.parseRetryAfter(" 1.75 ", now: now) ?? -1, 1.75, accuracy: 0.001)
        XCTAssertEqual(
            LLMError.parseRetryAfter("Tue, 21 Oct 2025 07:27:00 GMT", now: now) ?? -1,
            20.0,
            accuracy: 0.5
        )
        XCTAssertNil(LLMError.parseRetryAfter(nil, now: now))
    }

    func testProviderConfigBackwardCompatibleDecodingWithLegacyJSON() throws {
        let id = UUID()
        let legacyJSON = """
        {
            "id": "\(id.uuidString)",
            "displayName": "Legacy OpenAI",
            "kind": "openAICompatible",
            "baseURL": "https://api.openai.com/v1",
            "model": "gpt-4o",
            "enabled": true
        }
        """
        let decoded = try JSONDecoder().decode(ProviderConfig.self, from: Data(legacyJSON.utf8))
        XCTAssertEqual(decoded.id, id)
        XCTAssertNil(decoded.fallbackEndpoints)
        XCTAssertEqual(decoded.thinkingLevel, .auto)
        XCTAssertNil(decoded.customInputPricePerM)
        XCTAssertNil(decoded.customOutputPricePerM)
    }

    // MARK: - 2. Unified ThinkingLevel & Native PDF Direct Pass-through

    func testOpenAIClientMapsReasoningEffortAndNativePDF() {
        let pdf = NativeDocumentPayload(fileName: "report.pdf", data: Data("PDFDATA".utf8))
        let msg = OpenAICompatibleClient.makeUserMessage(prompt: "总结", images: [], nativeDocuments: [pdf])
        let blocks = msg["content"] as? [[String: Any]]
        XCTAssertEqual(blocks?.count, 2)
        XCTAssertEqual(blocks?[1]["type"] as? String, "file")

        let highBody = OpenAICompatibleClient.buildRequestBody(
            model: "o3",
            messages: [msg],
            thinkingLevel: .high
        )
        XCTAssertEqual(highBody["reasoning_effort"] as? String, "high")

        let autoBody = OpenAICompatibleClient.buildRequestBody(
            model: "gpt-4o",
            messages: [msg],
            thinkingLevel: .auto
        )
        XCTAssertNil(autoBody["reasoning_effort"])
    }

    func testAnthropicClientMapsThinkingBudgetAndNativePDFDocumentBlock() {
        let pdf = NativeDocumentPayload(fileName: "paper.pdf", data: Data("PDF-BYTES".utf8))
        let msg = AnthropicClient.makeUserMessage(prompt: "精读论文", images: [], nativeDocuments: [pdf])
        let content = msg["content"] as? [[String: Any]]
        XCTAssertEqual(content?.count, 2)
        XCTAssertEqual(content?[0]["type"] as? String, "document")
        let source = content?[0]["source"] as? [String: Any]
        XCTAssertEqual(source?["type"] as? String, "base64")
        XCTAssertEqual(source?["media_type"] as? String, "application/pdf")
        XCTAssertEqual(source?["data"] as? String, pdf.base64)
        XCTAssertEqual(content?[0]["title"] as? String, "paper.pdf")

        let budget = AnthropicClient.resolvedThinkingBudget(level: .high, toolsEmpty: true, globalDefaultEnabled: false)
        XCTAssertEqual(budget, 10_240)
        XCTAssertNil(AnthropicClient.resolvedThinkingBudget(level: .off, toolsEmpty: true, globalDefaultEnabled: true))
        XCTAssertNil(AnthropicClient.resolvedThinkingBudget(level: .high, toolsEmpty: false, globalDefaultEnabled: true))

        let body = AnthropicClient.buildRequestBody(
            model: "claude-sonnet-4-6",
            messages: [msg],
            systemPrompt: "sys",
            maxTokens: 4096,
            thinkingBudgetTokens: budget
        )
        let thinking = body["thinking"] as? [String: Any]
        XCTAssertEqual(thinking?["type"] as? String, "enabled")
        XCTAssertEqual(thinking?["budget_tokens"] as? Int, 10_240)
        XCTAssertGreaterThan(body["max_tokens"] as? Int ?? 0, 10_240)
    }

    func testGeminiClientMapsThinkingConfigNativePDFAndHeaderAPIKey() throws {
        let pdf = NativeDocumentPayload(fileName: "deck.pdf", data: Data("GEMINI-PDF".utf8))
        let userContent = GeminiClient.makeUserContent(prompt: "分析 PDF", images: [], nativeDocuments: [pdf])
        let parts = userContent["parts"] as? [[String: Any]]
        XCTAssertEqual(parts?.count, 2)
        let inlineData = parts?[0]["inline_data"] as? [String: Any]
        XCTAssertEqual(inlineData?["mime_type"] as? String, "application/pdf")
        XCTAssertEqual(inlineData?["data"] as? String, pdf.base64)

        let body = GeminiClient.buildRequestBody(
            model: "gemini-2.5-pro",
            contents: [userContent],
            systemPrompt: nil,
            thinkingLevel: .medium
        )
        let gen = body["generationConfig"] as? [String: Any]
        let tc = gen?["thinkingConfig"] as? [String: Any]
        XCTAssertEqual(tc?["includeThoughts"] as? Bool, true)
        XCTAssertEqual(tc?["thinkingBudget"] as? Int, 4_096)

        let offTC = GeminiClient.thinkingConfig(for: .off, model: "gemini-2.5-pro")
        XCTAssertEqual(offTC?["thinkingBudget"] as? Int, 0)
        XCTAssertEqual(offTC?["includeThoughts"] as? Bool, false)

        let req = try GeminiClient.buildURLRequest(
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            model: "gemini-2.5-pro",
            apiKey: "secret-gemini-key",
            body: body
        )
        XCTAssertEqual(req.value(forHTTPHeaderField: "x-goog-api-key"), "secret-gemini-key")
        XCTAssertFalse(req.url?.absoluteString.contains("secret-gemini-key") ?? true)
        XCTAssertTrue(req.url?.absoluteString.contains("alt=sse") ?? false)
    }

    // MARK: - 3. Pricing Prefix Match Fix, Custom Price & Cache Discount Fix

    func testProviderModelCatalogDateSuffixPrefixMatchAndCustomPriceOverride() {
        defer { ProviderModelCatalog.clearCustomPrices() }

        // 修复反转 Bug：model.hasPrefix(key) + 最长前缀优先
        let gpt4oDated = ProviderModelCatalog.price(forModel: "gpt-4o-2024-11-20")
        XCTAssertEqual(gpt4oDated?.inputPerMTok, 2.5)
        XCTAssertEqual(gpt4oDated?.outputPerMTok, 10.0)

        let gpt4oMiniDated = ProviderModelCatalog.price(forModel: "gpt-4o-mini-2024-07-18")
        XCTAssertEqual(gpt4oMiniDated?.inputPerMTok, 0.15)
        XCTAssertEqual(gpt4oMiniDated?.outputPerMTok, 0.6)

        let qwenDated = ProviderModelCatalog.price(forModel: "qwen3-max-2026-01-23")
        XCTAssertEqual(qwenDated?.inputPerMTok, 1.6)

        let claudeDated = ProviderModelCatalog.price(forModel: "claude-sonnet-4-6-20260301")
        XCTAssertEqual(claudeDated?.inputPerMTok, 3.0)
        XCTAssertEqual(claudeDated?.cachedInputMultiplier, 0.1)

        // 2026 新模型单价补齐
        XCTAssertNotNil(ProviderModelCatalog.price(forModel: "gpt-5.5"))
        XCTAssertNotNil(ProviderModelCatalog.price(forModel: "deepseek-v4-flash"))
        XCTAssertNotNil(ProviderModelCatalog.price(forModel: "glm-5.1"))
        XCTAssertNotNil(ProviderModelCatalog.price(forModel: "kimi-k2.6"))
        XCTAssertNotNil(ProviderModelCatalog.price(forModel: "gemini-3.5-flash"))

        // ProviderConfig 自定义单价优先覆盖内置价格
        let customCfg = ProviderConfig(
            displayName: "My Relay",
            kind: .openAICompatible,
            model: "gpt-4o",
            customInputPricePerM: 1.0,
            customOutputPricePerM: 4.0
        )
        let directCustom = ProviderModelCatalog.price(forModel: "gpt-4o", providerKind: .openAICompatible, config: customCfg)
        XCTAssertEqual(directCustom?.inputPerMTok, 1.0)
        XCTAssertEqual(directCustom?.outputPerMTok, 4.0)

        ProviderModelCatalog.registerCustomPrices(from: [customCfg])
        let registeredCustom = ProviderModelCatalog.price(forModel: "gpt-4o-2025-02-01", providerKind: .openAICompatible)
        XCTAssertEqual(registeredCustom?.inputPerMTok, 1.0)
        XCTAssertEqual(registeredCustom?.outputPerMTok, 4.0)
    }

    @MainActor
    func testUsageStoreCostAccountsForPromptCacheDiscount() {
        defer { ProviderModelCatalog.clearCustomPrices() }

        // claude-sonnet-4-6: input=$3/1M, output=$15/1M, cacheRead=10% ($0.3/1M)
        // input=1_000_000 (其中 cached=800_000, uncached=200_000), output=100_000
        // 预期费用 = 0.2 * 3.0 + 0.8 * 0.3 + 0.1 * 15.0 = 0.6 + 0.24 + 1.5 = $2.34
        let entryWithCache = UsageEntry(input: 1_000_000, output: 100_000, callCount: 1, cached: 800_000)
        let entryNoCache = UsageEntry(input: 1_000_000, output: 100_000, callCount: 1, cached: 0)

        let costWithCache = UsageStore.cost(forKey: "anthropic::claude-sonnet-4-6", entry: entryWithCache)
        let costNoCache = UsageStore.cost(forKey: "anthropic::claude-sonnet-4-6", entry: entryNoCache)

        XCTAssertEqual(costWithCache ?? -1, 2.34, accuracy: 0.0001)
        XCTAssertEqual(costNoCache ?? -1, 4.50, accuracy: 0.0001)
        XCTAssertLessThan(costWithCache ?? 99, costNoCache ?? 0)
    }

    // MARK: - 4. ModelCatalogSyncService: Multi-provider /models parsing & cache

    func testModelCatalogSyncBuildsRequestsAndParsesAllFourProviderFormats() throws {
        // 1) OpenAI compatible
        let openAICfg = ProviderConfig(
            displayName: "OpenAI",
            kind: .openAICompatible,
            baseURL: "https://api.openai.com/v1",
            model: "gpt-5.4"
        )
        let openAIReq = try ModelCatalogSyncService.buildRequest(for: openAICfg, apiKey: "sk-1")
        XCTAssertEqual(openAIReq.url?.absoluteString, "https://api.openai.com/v1/models")
        XCTAssertEqual(openAIReq.value(forHTTPHeaderField: "Authorization"), "Bearer sk-1")
        let openAIParsed = try ModelCatalogSyncService.parseModels(
            data: Data(#"{"data":[{"id":"gpt-5.5"},{"id":"gpt-5.4"},{"id":"gpt-5.5"}]}"#.utf8),
            kind: .openAICompatible
        )
        XCTAssertEqual(openAIParsed, ["gpt-5.5", "gpt-5.4"])

        // 2) Anthropic
        let anthropicCfg = ProviderConfig(
            displayName: "Claude",
            kind: .anthropic,
            baseURL: "https://api.anthropic.com",
            model: "claude-sonnet-4-6"
        )
        let anthropicReq = try ModelCatalogSyncService.buildRequest(for: anthropicCfg, apiKey: "sk-ant")
        XCTAssertEqual(anthropicReq.url?.absoluteString, "https://api.anthropic.com/v1/models")
        XCTAssertEqual(anthropicReq.value(forHTTPHeaderField: "x-api-key"), "sk-ant")
        XCTAssertEqual(anthropicReq.value(forHTTPHeaderField: "anthropic-version"), "2023-06-01")
        let anthropicParsed = try ModelCatalogSyncService.parseModels(
            data: Data(#"{"data":[{"id":"claude-opus-4-7","type":"model"},{"id":"claude-sonnet-4-6","type":"model"}]}"#.utf8),
            kind: .anthropic
        )
        XCTAssertEqual(anthropicParsed, ["claude-opus-4-7", "claude-sonnet-4-6"])

        // 3) Gemini
        let geminiCfg = ProviderConfig(
            displayName: "Gemini",
            kind: .gemini,
            baseURL: "https://generativelanguage.googleapis.com/v1beta",
            model: "gemini-2.5-pro"
        )
        let geminiReq = try ModelCatalogSyncService.buildRequest(for: geminiCfg, apiKey: "gk-1")
        XCTAssertEqual(geminiReq.value(forHTTPHeaderField: "x-goog-api-key"), "gk-1")
        XCTAssertTrue(geminiReq.url?.absoluteString.contains("/v1beta/models") ?? false)
        let geminiJSON = """
        {
          "models": [
            {"name": "models/gemini-2.5-pro", "supportedGenerationMethods": ["generateContent", "countTokens"]},
            {"name": "models/text-embedding-004", "supportedGenerationMethods": ["embedContent"]},
            {"name": "models/gemini-3.5-flash", "supportedGenerationMethods": ["generateContent"]}
          ]
        }
        """
        let geminiParsed = try ModelCatalogSyncService.parseModels(data: Data(geminiJSON.utf8), kind: .gemini)
        XCTAssertEqual(geminiParsed, ["gemini-2.5-pro", "gemini-3.5-flash"])

        // 4) Ollama
        let ollamaCfg = ProviderConfig(
            displayName: "Ollama",
            kind: .openAICompatible,
            baseURL: "http://localhost:11434/v1",
            model: "llama3.2",
            vendor: "ollama"
        )
        let ollamaReq = try ModelCatalogSyncService.buildRequest(for: ollamaCfg, apiKey: "")
        XCTAssertEqual(ollamaReq.url?.absoluteString, "http://localhost:11434/api/tags")
        let ollamaParsed = try ModelCatalogSyncService.parseModels(
            data: Data(#"{"models":[{"name":"qwen3:14b"},{"name":"deepseek-r1:8b"}]}"#.utf8),
            kind: .openAICompatible,
            vendor: "ollama",
            baseURL: ollamaCfg.baseURL
        )
        XCTAssertEqual(ollamaParsed, ["qwen3:14b", "deepseek-r1:8b"])
    }

    func testModelCatalogSyncPersistsCacheToDisk() async throws {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-model-sync-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }
        let cacheFile = tmpDir.appendingPathComponent("remote-models.json")

        let cfg = ProviderConfig(
            displayName: "Custom",
            kind: .openAICompatible,
            baseURL: "https://relay.example/v1",
            model: "custom-a"
        )
        let service = ModelCatalogSyncService(cacheFileURL: cacheFile) { req in
            let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            return (Data(#"{"data":[{"id":"model-alpha"},{"id":"model-beta"}]}"#.utf8), resp)
        }

        let fetched = try await service.syncModels(for: cfg, apiKey: "k")
        XCTAssertEqual(fetched, ["model-alpha", "model-beta"])
        XCTAssertEqual(service.cachedModels(for: cfg.id), ["model-alpha", "model-beta"])

        // 新实例从同一磁盘文件冷加载，仍可命中缓存
        let reloaded = ModelCatalogSyncService(cacheFileURL: cacheFile)
        XCTAssertEqual(reloaded.cachedModels(for: cfg.id), ["model-alpha", "model-beta"])
    }

    // MARK: - 5. ResponseState TTFT/TPS & TelemetryStore Persistence

    @MainActor
    func testResponseStateCalculatesTTFTAndTPSAndRecordsTelemetry() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-telemetry-state-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let store = TelemetryStore(directory: tmpDir, deviceID: "dev-A")
        let state = ResponseState(id: UUID())
        state.reset()
        state.configureTelemetry(providerKind: .openAICompatible, model: "gpt-5.4", store: store)

        // 空 chunk 不触发 firstTokenAt
        state.append("")
        XCTAssertNil(state.firstTokenAt)

        // 首个非空 chunk 打点
        state.append("Hello")
        XCTAssertNotNil(state.firstTokenAt)

        // 注入确定时间点校验精确公式
        let t0 = Date(timeIntervalSince1970: 1_700_000_000)
        state.startedAt = t0
        state.firstTokenAt = t0.addingTimeInterval(0.45) // 450 ms
        state.outputTokens = 120
        state.finishedAt = t0.addingTimeInterval(2.45)   // 生成耗时 2.0 s → 60 tok/s

        XCTAssertEqual(state.ttftMs ?? -1, 450.0, accuracy: 0.1)
        XCTAssertEqual(state.tokensPerSecond ?? -1, 60.0, accuracy: 0.1)

        // 格式化辅助
        XCTAssertEqual(ResponseCardMetrics.formattedTTFT(450), "450ms")
        XCTAssertEqual(ResponseCardMetrics.formattedTTFT(1_450), "1.45s")
        XCTAssertEqual(ResponseCardMetrics.formattedTPS(60.2), "60.2 tok/s")
        XCTAssertEqual(ResponseCardMetrics.formattedTPS(128.4), "128 tok/s")
        XCTAssertEqual(
            ResponseCardMetrics.compactTelemetrySummary(ttftMs: 420, tokensPerSecond: 64.2, isNarrow: true),
            "420ms · 64.2t/s"
        )

        // 结束后自动落盘到 TelemetryStore
        state.finish()
        let stats = store.stats(forKey: "openAICompatible::gpt-5.4")
        XCTAssertEqual(stats?.requestCount, 1)
        XCTAssertEqual(stats?.successCount, 1)
        XCTAssertEqual(stats?.availabilityRate, 1.0)
    }

    @MainActor
    func testTelemetryStorePerDevicePersistenceAndPercentileAggregation() {
        let tmpDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("kown-telemetry-multi-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: tmpDir) }

        let storeA = TelemetryStore(directory: tmpDir, deviceID: "mac-studio")
        storeA.record(providerKind: .anthropic, model: "claude-sonnet-4-6", ttftMs: 200, tokensPerSecond: 50, succeeded: true, hitRateLimit429: false)
        storeA.record(providerKind: .anthropic, model: "claude-sonnet-4-6", ttftMs: 400, tokensPerSecond: 70, succeeded: true, hitRateLimit429: true)
        storeA.record(providerKind: .anthropic, model: "claude-sonnet-4-6", ttftMs: nil, tokensPerSecond: nil, succeeded: false, hitRateLimit429: true)
        storeA.persistMineImmediately()

        let storeB = TelemetryStore(directory: tmpDir, deviceID: "iphone-duo")
        storeB.record(providerKind: .anthropic, model: "claude-sonnet-4-6", ttftMs: 1000, tokensPerSecond: 60, succeeded: true, hitRateLimit429: false)
        storeB.persistMineImmediately()

        // 验证两台设备各自独立 JSON 文件存在
        XCTAssertTrue(FileManager.default.fileExists(atPath: TelemetryStore.fileURL(deviceID: "mac-studio", in: tmpDir).path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: TelemetryStore.fileURL(deviceID: "iphone-duo", in: tmpDir).path))

        // 设备 A 重新扫盘合并设备 B：共 4 次请求，3 次成功（75% 可用），2 次 429（50% 限流率）
        storeA.reload()
        let merged = storeA.stats(forKey: "anthropic::claude-sonnet-4-6", scope: .all)
        XCTAssertEqual(merged?.requestCount, 4)
        XCTAssertEqual(merged?.successCount, 3)
        XCTAssertEqual(merged?.failureCount, 1)
        XCTAssertEqual(merged?.availabilityRate ?? -1, 0.75, accuracy: 0.0001)
        XCTAssertEqual(merged?.rateLimit429Rate ?? -1, 0.50, accuracy: 0.0001)
        // TTFT 样本：[200, 400, 1000] → P50 = 400, P95 = 400 + (1000-400)*0.9 = 940
        XCTAssertEqual(merged?.p50TTFTMs ?? -1, 400.0, accuracy: 0.1)
        XCTAssertEqual(merged?.p95TTFTMs ?? -1, 940.0, accuracy: 0.1)
        // TPS 样本：[50, 70, 60] → 平均 60
        XCTAssertEqual(merged?.averageTPS ?? -1, 60.0, accuracy: 0.1)

        // 仅看本机 scope
        let mineOnly = storeA.stats(forKey: "anthropic::claude-sonnet-4-6", scope: .thisDevice)
        XCTAssertEqual(mineOnly?.requestCount, 3)
    }

    // MARK: - 6. 4D Pareto Frontier Screening

    func testParetoFrontierSelectsNonDominatedModelsAndSortsCurveByCost() {
        let candidates: [ParetoModelPoint] = [
            // 极省极快（前沿：最低成本 + 最高速度）
            ParetoModelPoint(
                id: "openAICompatible::deepseek-v4-flash",
                providerKind: .openAICompatible,
                model: "deepseek-v4-flash",
                costPerMTokUSD: 0.45,
                winRate: 0.65,
                matchCount: 20,
                averageTPS: 140,
                p50TTFTMs: 280,
                availabilityRate: 0.99,
                rateLimit429Rate: 0.01
            ),
            // 高性价比均衡甜点（前沿：低成本 + 高胜率 + 快速度 + 高可用）
            ParetoModelPoint(
                id: "gemini::gemini-2.5-flash",
                providerKind: .gemini,
                model: "gemini-2.5-flash",
                costPerMTokUSD: 1.95,
                winRate: 0.82,
                matchCount: 20,
                averageTPS: 110,
                p50TTFTMs: 320,
                availabilityRate: 0.99,
                rateLimit429Rate: 0.01
            ),
            // 被全面支配的模型：比 gemini-2.5-flash 更贵、胜率更低、更慢、可用率更低
            ParetoModelPoint(
                id: "openAICompatible::legacy-expensive",
                providerKind: .openAICompatible,
                model: "legacy-expensive",
                costPerMTokUSD: 8.5,
                winRate: 0.72,
                matchCount: 20,
                averageTPS: 42,
                p50TTFTMs: 900,
                availabilityRate: 0.93,
                rateLimit429Rate: 0.08
            ),
            // 旗舰高胜率（前沿：胜率最高 94%）
            ParetoModelPoint(
                id: "anthropic::claude-opus-4-7",
                providerKind: .anthropic,
                model: "claude-opus-4-7",
                costPerMTokUSD: 60.0,
                winRate: 0.94,
                matchCount: 20,
                averageTPS: 48,
                p50TTFTMs: 650,
                availabilityRate: 0.99,
                rateLimit429Rate: 0.02
            ),
        ]

        let evaluated = ParetoFrontierAnalyzer.evaluate(candidates)
        let optimalIDs = Set(evaluated.filter(\.isParetoOptimal).map(\.id))
        let dominatedIDs = Set(evaluated.filter { !$0.isParetoOptimal }.map(\.id))

        XCTAssertEqual(optimalIDs, [
            "openAICompatible::deepseek-v4-flash",
            "gemini::gemini-2.5-flash",
            "anthropic::claude-opus-4-7"
        ])
        XCTAssertEqual(dominatedIDs, ["openAICompatible::legacy-expensive"])

        // 前沿曲线按成本严格升序排列，适合 Swift Charts LineMark 绘制
        let curve = ParetoFrontierAnalyzer.frontierCurve(from: evaluated)
        XCTAssertEqual(curve.map(\.model), ["deepseek-v4-flash", "gemini-2.5-flash", "claude-opus-4-7"])
    }
}
