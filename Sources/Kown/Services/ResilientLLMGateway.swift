import Foundation

/// 端点级熔断器：故障端点进入 60s 冷却期，冷却期内自动跳过并直连健康备用线路。
final class EndpointCircuitBreaker: @unchecked Sendable {
    static let shared = EndpointCircuitBreaker()

    private let lock = NSLock()
    private let cooldownSeconds: TimeInterval
    private let nowProvider: @Sendable () -> Date
    private var openUntilByKey: [String: Date] = [:]

    init(
        cooldownSeconds: TimeInterval = 60.0,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.cooldownSeconds = max(1, cooldownSeconds)
        self.nowProvider = now
    }

    static func endpointKey(providerID: UUID, baseURL: String, model: String) -> String {
        let normURL = baseURL.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let normModel = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return "\(providerID.uuidString)::\(normURL)::\(normModel)"
    }

    func isOpen(for key: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let until = openUntilByKey[key] else { return false }
        if nowProvider() < until {
            return true
        }
        openUntilByKey.removeValue(forKey: key)
        return false
    }

    func remainingCooldown(for key: String) -> TimeInterval {
        lock.lock()
        defer { lock.unlock() }
        guard let until = openUntilByKey[key] else { return 0 }
        let rem = until.timeIntervalSince(nowProvider())
        if rem <= 0 {
            openUntilByKey.removeValue(forKey: key)
            return 0
        }
        return rem
    }

    func trip(for key: String, duration: TimeInterval? = nil) {
        let secs = max(1, duration ?? cooldownSeconds)
        lock.lock()
        openUntilByKey[key] = nowProvider().addingTimeInterval(secs)
        lock.unlock()
    }

    func recordSuccess(for key: String) {
        lock.lock()
        openUntilByKey.removeValue(forKey: key)
        lock.unlock()
    }

    func resetAll() {
        lock.lock()
        openUntilByKey.removeAll()
        lock.unlock()
    }
}

/// 内部协议：允许 `ResilientLLMGateway` 解包已内置网关装饰的客户端，避免双重重试/双重遥测。
protocol ResilientGatewayUnwrappable: LLMClient {
    func unwrappedDirectClient() -> LLMClient
}

/// 内置智能容灾 LLM 网关（Decorator 模式）：
/// 1) 首包前幂等指数退避重试（HTTP 429 / 500 / 502 / 503 / 504 / 529 或网络瞬断，支持解析 `Retry-After`，否则 `0.8s → 2.0s → 4.2s + 随机抖动`）；
/// 2) 首包后严禁重试保护（一旦吐出首个正文/思考 token 后发生断流，直接透传错误，避免重复文本）；
/// 3) 同厂商备用线路自动故障转移 + 60s 熔断冷却（完整保留 `images`、`nativeDocuments`、`tools`、`toolContext`）；
/// 4) 全链路 TTFT / TPS / 429 限流率 / 可用率自动记录至 `TelemetryStore`。
struct ResilientLLMGateway: LLMClient {

    struct Policy: Sendable {
        /// 首包前重试退避时间表（秒）。默认 3 次重试：`0.8s → 2.0s → 4.2s`。
        var retryDelays: [TimeInterval] = [0.8, 2.0, 4.2]
        /// 随机抖动比例（0...jitterFraction * delay）。
        var jitterFraction: Double = 0.20
        /// `Retry-After` 最大可接受等待时长（秒），防止异常超大响应头无限卡死。
        var maxRetryAfterSeconds: TimeInterval = 30.0
        /// 熔断冷却时长（秒）。
        var circuitBreakerCooldown: TimeInterval = 60.0
        /// 触发首包前退避重试的可恢复 HTTP 状态码。
        var retryableStatusCodes: Set<Int> = [429, 500, 502, 503, 504, 529]

        static let `default` = Policy()
    }

    private let base: LLMClient
    private let policy: Policy
    private let circuitBreaker: EndpointCircuitBreaker
    private let sleep: @Sendable (TimeInterval) async throws -> Void
    private let jitterProvider: @Sendable (ClosedRange<Double>) -> Double
    private let nowProvider: @Sendable () -> Date
    private let fallbackAPIKeyResolver: @Sendable (UUID, String) async -> String
    private let telemetryRecorder: @Sendable (TelemetrySample) async -> Void

    init(
        base: LLMClient,
        policy: Policy = .default,
        circuitBreaker: EndpointCircuitBreaker = .shared,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { seconds in
            guard seconds > 0 else { return }
            let nanos = UInt64((seconds * 1_000_000_000).rounded())
            try await Task.sleep(nanoseconds: nanos)
        },
        jitterProvider: @escaping @Sendable (ClosedRange<Double>) -> Double = { Double.random(in: $0) },
        now: @escaping @Sendable () -> Date = { Date() },
        fallbackAPIKeyResolver: @escaping @Sendable (UUID, String) async -> String = { endpointID, primaryKey in
            await MainActor.run {
                (try? KeychainStore.load(id: endpointID)) ?? primaryKey
            }
        },
        telemetryRecorder: @escaping @Sendable (TelemetrySample) async -> Void = { sample in
            await MainActor.run {
                TelemetryStore.shared.record(sample)
            }
        }
    ) {
        if let unwrappable = base as? ResilientGatewayUnwrappable {
            self.base = unwrappable.unwrappedDirectClient()
        } else if let nested = base as? ResilientLLMGateway {
            self.base = nested.base
        } else {
            self.base = base
        }
        self.policy = policy
        self.circuitBreaker = circuitBreaker
        self.sleep = sleep
        self.jitterProvider = jitterProvider
        self.nowProvider = now
        self.fallbackAPIKeyResolver = fallbackAPIKeyResolver
        self.telemetryRecorder = telemetryRecorder
    }

    // MARK: - 错误分类与退避计算（纯函数，便于单测）

    static func isRetryableError(_ error: Error, policy: Policy = .default) -> Bool {
        if error is CancellationError { return false }
        if let urlError = error as? URLError {
            switch urlError.code {
            case .cancelled:
                return false
            case .timedOut,
                 .networkConnectionLost,
                 .notConnectedToInternet,
                 .cannotConnectToHost,
                 .cannotFindHost,
                 .dnsLookupFailed,
                 .secureConnectionFailed,
                 .internationalRoamingOff,
                 .callIsActive,
                 .dataNotAllowed,
                 .resourceUnavailable:
                return true
            default:
                return false
            }
        }
        if let llmError = error as? LLMError, let status = llmError.httpStatusCode {
            return policy.retryableStatusCodes.contains(status)
        }
        return false
    }

    static func isRateLimit429(_ error: Error) -> Bool {
        guard let llmError = error as? LLMError else { return false }
        return llmError.httpStatusCode == 429
    }

    func computedRetryDelay(for error: Error, retryIndex: Int) -> TimeInterval {
        if let llmError = error as? LLMError, let retryAfter = llmError.retryAfterSeconds {
            return max(0, min(retryAfter, policy.maxRetryAfterSeconds))
        }
        let baseDelay = retryIndex < policy.retryDelays.count
            ? policy.retryDelays[retryIndex]
            : (policy.retryDelays.last ?? 4.2)
        guard baseDelay > 0, policy.jitterFraction > 0 else { return max(0, baseDelay) }
        let jitter = jitterProvider(0...(baseDelay * policy.jitterFraction))
        return max(0, baseDelay + jitter)
    }

    // MARK: - 候选路由表构造

    private struct RouteCandidate: Sendable {
        let label: String
        let isPrimary: Bool
        let endpointID: UUID?
        let config: ProviderConfig
        let breakerKey: String
    }

    private func buildRoutes(for config: ProviderConfig) -> [RouteCandidate] {
        var routes: [RouteCandidate] = [
            RouteCandidate(
                label: config.displayName,
                isPrimary: true,
                endpointID: nil,
                config: config,
                breakerKey: EndpointCircuitBreaker.endpointKey(
                    providerID: config.id,
                    baseURL: config.baseURL,
                    model: config.model
                )
            )
        ]

        if let fallbacks = config.fallbackEndpoints {
            for fb in fallbacks where fb.enabled {
                let trimmedURL = fb.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !trimmedURL.isEmpty else { continue }
                var fbConfig = config
                fbConfig.baseURL = trimmedURL
                if let overrideModel = fb.model?.trimmingCharacters(in: .whitespacesAndNewlines),
                   !overrideModel.isEmpty {
                    fbConfig.model = overrideModel
                }
                routes.append(RouteCandidate(
                    label: fb.label.isEmpty ? "备用线路" : fb.label,
                    isPrimary: false,
                    endpointID: fb.id,
                    config: fbConfig,
                    breakerKey: EndpointCircuitBreaker.endpointKey(
                        providerID: config.id,
                        baseURL: fbConfig.baseURL,
                        model: fbConfig.model
                    )
                ))
            }
        }
        return routes
    }

    // MARK: - LLMClient

    func stream(
        prompt: String,
        options: ChatOptions,
        config: ProviderConfig,
        apiKey: String
    ) -> AsyncThrowingStream<LLMStreamChunk, Error> {
        let base = self.base
        let policy = self.policy
        let circuitBreaker = self.circuitBreaker
        let sleepFn = self.sleep
        let nowFn = self.nowProvider
        let fallbackKeyResolver = self.fallbackAPIKeyResolver
        let telemetryRecorder = self.telemetryRecorder
        let gateway = self

        return AsyncThrowingStream { continuation in
            let task = Task {
                let requestStartedAt = nowFn()
                var firstTokenAt: Date?
                var outputTokens = 0
                var outputChars = 0
                var sawRateLimit429 = false
                var finalModel = config.model

                func recordTelemetry(succeeded: Bool) async {
                    let finishedAt = nowFn()
                    let ttftMs = firstTokenAt.map { max(0, $0.timeIntervalSince(requestStartedAt) * 1000.0) }
                    let tps: Double?
                    if let firstAt = firstTokenAt {
                        let effectiveTokens = outputTokens > 0
                            ? outputTokens
                            : (outputChars > 0 ? max(1, Int((Double(outputChars) / 2.8).rounded())) : 0)
                        if effectiveTokens > 0 {
                            let genSec = max(0.05, finishedAt.timeIntervalSince(firstAt))
                            tps = Double(effectiveTokens) / genSec
                        } else {
                            tps = nil
                        }
                    } else {
                        tps = nil
                    }
                    await telemetryRecorder(TelemetrySample(
                        providerKind: config.kind,
                        model: finalModel,
                        ttftMs: ttftMs,
                        tokensPerSecond: tps,
                        succeeded: succeeded,
                        hitRateLimit429: sawRateLimit429,
                        timestamp: finishedAt
                    ))
                }

                let allRoutes = gateway.buildRoutes(for: config)
                // 优先挑选未熔断的线路；若全部都在冷却中，则按剩余冷却最短的优先探测（half-open）
                let healthyRoutes = allRoutes.filter { !circuitBreaker.isOpen(for: $0.breakerKey) }
                let orderedRoutes: [RouteCandidate]
                let skippedPrimaryDueToCircuit: Bool
                if !healthyRoutes.isEmpty {
                    orderedRoutes = healthyRoutes
                    skippedPrimaryDueToCircuit = !(healthyRoutes.first?.isPrimary ?? true)
                } else {
                    orderedRoutes = allRoutes.sorted {
                        circuitBreaker.remainingCooldown(for: $0.breakerKey)
                            < circuitBreaker.remainingCooldown(for: $1.breakerKey)
                    }
                    skippedPrimaryDueToCircuit = false
                }

                if skippedPrimaryDueToCircuit, let firstFallback = orderedRoutes.first {
                    continuation.yield(.toolEvent("⚠ 主线路处于熔断冷却期，已自动路由至备用线路「\(firstFallback.label)」"))
                }

                var lastError: Error?

                for (routeIndex, route) in orderedRoutes.enumerated() {
                    if Task.isCancelled {
                        continuation.finish(throwing: CancellationError())
                        return
                    }

                    if routeIndex > 0 {
                        continuation.yield(.toolEvent("⚠ 正在自动故障转移至备用线路「\(route.label)」..."))
                    }

                    let resolvedKey: String
                    if let fbID = route.endpointID {
                        resolvedKey = await fallbackKeyResolver(fbID, apiKey)
                    } else {
                        resolvedKey = apiKey
                    }
                    finalModel = route.config.model

                    let maxAttempts = 1 + policy.retryDelays.count
                    var attempt = 0
                    var routeFailedWithRetryableError = false

                    while attempt < maxAttempts {
                        if Task.isCancelled {
                            continuation.finish(throwing: CancellationError())
                            return
                        }

                        var emittedContentTokenInAttempt = false
                        do {
                            for try await chunk in base.stream(
                                prompt: prompt,
                                options: options,
                                config: route.config,
                                apiKey: resolvedKey
                            ) {
                                if Task.isCancelled {
                                    continuation.finish(throwing: CancellationError())
                                    return
                                }
                                switch chunk {
                                case .text(let t):
                                    if !t.isEmpty {
                                        emittedContentTokenInAttempt = true
                                        if firstTokenAt == nil { firstTokenAt = nowFn() }
                                        outputChars += t.count
                                    }
                                case .reasoning(let r):
                                    if !r.isEmpty {
                                        emittedContentTokenInAttempt = true
                                        if firstTokenAt == nil { firstTokenAt = nowFn() }
                                        outputChars += r.count
                                    }
                                case .usage(_, let out, _):
                                    if out > 0 { outputTokens = out }
                                case .toolEvent, .toolStep, .sources:
                                    break
                                }
                                continuation.yield(chunk)
                            }

                            // 完整成功
                            circuitBreaker.recordSuccess(for: route.breakerKey)
                            await recordTelemetry(succeeded: true)
                            continuation.finish()
                            return
                        } catch {
                            if error is CancellationError || Task.isCancelled {
                                continuation.finish(throwing: CancellationError())
                                return
                            }
                            if Self.isRateLimit429(error) {
                                sawRateLimit429 = true
                            }
                            lastError = error

                            // 铁律：首包（正文或思考 token）已吐出后严禁重试或切换线路，防止正文重复！
                            if emittedContentTokenInAttempt {
                                await recordTelemetry(succeeded: false)
                                continuation.finish(throwing: error)
                                return
                            }

                            let retryable = Self.isRetryableError(error, policy: policy)
                            if !retryable {
                                // 非可重试错误（如 400/401/403/404）：若存在备用线路，仅对 401/403/404 或坏网关可尝试切换；400 参数错误不切
                                if let llmErr = error as? LLMError,
                                   let status = llmErr.httpStatusCode,
                                   status == 400 || status == 422 {
                                    await recordTelemetry(succeeded: false)
                                    continuation.finish(throwing: error)
                                    return
                                }
                                routeFailedWithRetryableError = true
                                break
                            }

                            routeFailedWithRetryableError = true
                            let retryNumber = attempt + 1
                            let hasMoreRetriesOnThisRoute = retryNumber < maxAttempts
                            if hasMoreRetriesOnThisRoute {
                                let delay = gateway.computedRetryDelay(for: error, retryIndex: attempt)
                                let reason = Self.shortRetryReason(for: error)
                                let delayStr = String(format: "%.1fs", delay)
                                continuation.yield(.toolEvent(
                                    "⚠ \(reason)，\(delayStr) 后自动退避重试（第 \(retryNumber)/\(policy.retryDelays.count) 次）"
                                ))
                                do {
                                    try await sleepFn(delay)
                                } catch {
                                    continuation.finish(throwing: CancellationError())
                                    return
                                }
                                attempt += 1
                            } else {
                                break
                            }
                        }
                    }

                    // 当前线路重试耗尽或失败 → 触发 60s 熔断冷却，继续尝试下一条备用线路
                    if routeFailedWithRetryableError {
                        circuitBreaker.trip(for: route.breakerKey, duration: policy.circuitBreakerCooldown)
                    }
                }

                await recordTelemetry(succeeded: false)
                continuation.finish(throwing: lastError ?? LLMError.decoding("所有线路均不可用"))
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }

    private static func shortRetryReason(for error: Error) -> String {
        if let llmErr = error as? LLMError, let status = llmErr.httpStatusCode {
            if status == 429 { return "触发速率限制 (HTTP 429)" }
            if status == 529 { return "上游服务过载 (HTTP 529)" }
            return "上游服务暂时异常 (HTTP \(status))"
        }
        if let urlErr = error as? URLError {
            if urlErr.code == .timedOut { return "请求超时" }
            return "网络瞬断"
        }
        return "请求暂时失败"
    }
}

extension ProviderRegistry {
    /// 显式获取带智能容灾网关装饰的 LLMClient（注：`ProviderRegistry.client(for:)` 的三大 HTTP Client
    /// 现已默认透明接入 `ResilientLLMGateway`，调用方零修改即可获得容灾与遥测能力）。
    static func resilientClient(
        for kind: ProviderKind,
        policy: ResilientLLMGateway.Policy = .default,
        circuitBreaker: EndpointCircuitBreaker = .shared
    ) -> LLMClient {
        let inner = client(for: kind)
        switch kind {
        case .openAICompatible, .anthropic, .gemini:
            return ResilientLLMGateway(base: inner, policy: policy, circuitBreaker: circuitBreaker)
        case .appleFM, .cliCommand:
            return inner
        }
    }
}
