import Foundation
import CryptoKit
#if canImport(CoreImage)
import CoreImage
import CoreImage.CIFilterBuiltins
#endif
#if canImport(CoreGraphics)
import CoreGraphics
#endif
#if os(iOS)
import UIKit
#endif

/// 跨设备离线加密同步 API Key 服务（60 秒过期、AES-256-GCM、零明文上云）。
///
/// 设计要点：
/// - 每次生成配对码都会创建全新的一次性 256-bit 随机密钥（或结合 6 位配对口令经 HKDF-SHA256 派生）。
/// - 所有 API Key 打包进 `PairingPayload` 后使用 `AES.GCM` + 固定 AAD 加密密封；
///   过期时间 `expiresAt` 位于密文内部，任何篡改都会直接破坏 GCM 认证标签。
/// - 接收端扫码或粘贴配对串后仅在本机内存解密，并直接写入本机当前 `KeychainStore` 后端，全程不经 iCloud 或第三方服务器。
enum DevicePairingSyncService {
    static let schemePrefix = "kown-pair://v1/"
    static let defaultTTL: TimeInterval = 60
    static let maxFutureSkew: TimeInterval = 120
    static let payloadVersion = 1

    private static let aad = Data("com.xiaobo.kown.device-pairing.v1".utf8)

    struct PairingPayload: Codable, Equatable, Sendable {
        var version: Int
        var createdAt: Date
        var expiresAt: Date
        var deviceName: String
        /// UUID 字符串 -> API Key / Token
        var keys: [String: String]
        /// UUID 字符串 -> 人类可读展示名（如 "OpenAI GPT-4o" / "Firecrawl 联网搜索"）
        var labels: [String: String]

        init(
            version: Int = DevicePairingSyncService.payloadVersion,
            createdAt: Date,
            expiresAt: Date,
            deviceName: String,
            keys: [String: String],
            labels: [String: String] = [:]
        ) {
            self.version = version
            self.createdAt = createdAt
            self.expiresAt = expiresAt
            self.deviceName = deviceName
            self.keys = keys
            self.labels = labels
        }
    }

    /// 发送端生成结果，包含可编码为二维码或复制的加密配对串与过期信息。
    struct PairingBundle: Equatable, Sendable {
        let pairingString: String
        let createdAt: Date
        let expiresAt: Date
        let keyCount: Int
        let requiresPasscode: Bool
        let passcode: String?

        func isExpired(at now: Date = Date()) -> Bool {
            now > expiresAt
        }

        func remainingSeconds(at now: Date = Date()) -> Int {
            max(0, Int(ceil(expiresAt.timeIntervalSince(now))))
        }
    }

    /// 接收端导入结果摘要。
    struct ImportReport: Equatable, Sendable {
        let importedCount: Int
        let skippedCount: Int
        let totalInPackage: Int
        let sourceDevice: String
        let labels: [String]
    }

    enum PairingError: Error, LocalizedError, Equatable {
        case emptySecrets
        case invalidFormat
        case unsupportedVersion(Int)
        case passcodeRequired
        case decryptionFailed
        case expired(expiredAt: Date)
        case clockSkewTooLarge
        case invalidKeyIdentifier(String)

        var errorDescription: String? {
            switch self {
            case .emptySecrets:
                return "当前设备没有已配置的 API Key 或 Token 可供同步。"
            case .invalidFormat:
                return "配对码格式无效，请确认完整扫描了二维码或粘贴了以 \(DevicePairingSyncService.schemePrefix) 开头的配对串。"
            case .unsupportedVersion(let v):
                return "不支持的配对协议版本（v\(v)），请将两端 Kown 更新到最新版本。"
            case .passcodeRequired:
                return "该配对码已启用 6 位口令保护，请先输入发送端显示的 6 位口令。"
            case .decryptionFailed:
                return "解密失败：配对码可能已损坏、被篡改，或 6 位口令不正确。"
            case .expired:
                return "该配对码已超过 60 秒有效期，请在发送端重新生成后再试。"
            case .clockSkewTooLarge:
                return "两台设备系统时间偏差过大，无法验证配对码有效期，请检查自动设置时间。"
            case .invalidKeyIdentifier(let id):
                return "配对包包含无效的密钥标识（\(id)），已拒绝导入。"
            }
        }
    }

    private struct Envelope: Codable {
        /// 协议版本
        let v: Int
        /// 是否需要 6 位配对口令（true 时 k 为 32 字节 HKDF salt；false 时 k 为一次性 256-bit AES 密钥）
        let pin: Bool
        /// 32 字节随机密钥或随机盐
        let k: Data
        /// AES.GCM.SealedBox.combined (12B nonce + ciphertext + 16B tag)
        let ct: Data
    }

    // MARK: - 加密与解密（纯函数，不依赖主线程或磁盘）

    /// 生成加密安全随机的 6 位数字口令。
    static func generateSixDigitPasscode() -> String {
        var rng = SystemRandomNumberGenerator()
        let number = Int.random(in: 0..<1_000_000, using: &rng)
        return String(format: "%06d", number)
    }

    /// 探测配对串是否启用了 6 位口令保护（无需解密即可供 UI 决定是否展开口令输入框）。
    static func requiresPasscode(for raw: String) -> Bool {
        guard let env = try? decodeEnvelope(from: raw) else { return false }
        return env.pin
    }

    /// 生成一次性加密离线配对包（默认 60 秒过期）。
    static func createPairingBundle(
        keys: [String: String],
        labels: [String: String] = [:],
        deviceName: String = defaultDeviceName(),
        passcode: String? = nil,
        ttl: TimeInterval = defaultTTL,
        now: Date = Date()
    ) throws -> PairingBundle {
        var cleanKeys: [String: String] = [:]
        for (rawID, rawValue) in keys {
            let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !value.isEmpty else { continue }
            guard UUID(uuidString: rawID) != nil else {
                throw PairingError.invalidKeyIdentifier(rawID)
            }
            cleanKeys[rawID] = value
        }
        guard !cleanKeys.isEmpty else { throw PairingError.emptySecrets }

        let safeTTL = max(5, ttl)
        let expiresAt = now.addingTimeInterval(safeTTL)
        let payload = PairingPayload(
            version: payloadVersion,
            createdAt: now,
            expiresAt: expiresAt,
            deviceName: deviceName,
            keys: cleanKeys,
            labels: labels.filter { cleanKeys[$0.key] != nil }
        )

        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        let plaintext = try encoder.encode(payload)

        // 每次生成全新 256-bit 随机材料。
        let randomMaterial = SymmetricKey(size: .bits256)
        let randomData = randomMaterial.withUnsafeBytes { Data($0) }

        let trimmedPasscode = passcode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let usePIN = !trimmedPasscode.isEmpty
        let sealingKey: SymmetricKey
        if usePIN {
            sealingKey = deriveKey(passcode: trimmedPasscode, salt: randomData)
        } else {
            sealingKey = randomMaterial
        }

        let sealed = try AES.GCM.seal(plaintext, using: sealingKey, authenticating: aad)
        guard let combined = sealed.combined else {
            throw PairingError.decryptionFailed
        }

        let envelope = Envelope(v: payloadVersion, pin: usePIN, k: randomData, ct: combined)
        let envData = try JSONEncoder().encode(envelope)
        let pairingString = schemePrefix + base64URLEncode(envData)

        return PairingBundle(
            pairingString: pairingString,
            createdAt: now,
            expiresAt: expiresAt,
            keyCount: cleanKeys.count,
            requiresPasscode: usePIN,
            passcode: usePIN ? trimmedPasscode : nil
        )
    }

    /// 本地解密配对串并验证 60 秒有效期（密文内时间戳不可篡改）。
    static func decryptPairingString(
        _ raw: String,
        passcode: String? = nil,
        now: Date = Date()
    ) throws -> PairingPayload {
        let envelope = try decodeEnvelope(from: raw)
        guard envelope.v == payloadVersion else {
            throw PairingError.unsupportedVersion(envelope.v)
        }
        guard envelope.k.count == 32 else {
            throw PairingError.invalidFormat
        }

        let openingKey: SymmetricKey
        if envelope.pin {
            let trimmed = passcode?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !trimmed.isEmpty else { throw PairingError.passcodeRequired }
            openingKey = deriveKey(passcode: trimmed, salt: envelope.k)
        } else {
            openingKey = SymmetricKey(data: envelope.k)
        }

        let plaintext: Data
        do {
            let box = try AES.GCM.SealedBox(combined: envelope.ct)
            plaintext = try AES.GCM.open(box, using: openingKey, authenticating: aad)
        } catch {
            throw PairingError.decryptionFailed
        }

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let payload: PairingPayload
        do {
            payload = try decoder.decode(PairingPayload.self, from: plaintext)
        } catch {
            throw PairingError.decryptionFailed
        }

        guard payload.version == payloadVersion else {
            throw PairingError.unsupportedVersion(payload.version)
        }
        if payload.createdAt > now.addingTimeInterval(maxFutureSkew) {
            throw PairingError.clockSkewTooLarge
        }
        if now > payload.expiresAt {
            throw PairingError.expired(expiredAt: payload.expiresAt)
        }
        for keyID in payload.keys.keys where UUID(uuidString: keyID) == nil {
            throw PairingError.invalidKeyIdentifier(keyID)
        }
        return payload
    }

    // MARK: - 本机密钥采集与一键导入

    /// 从当前设备 `KeychainStore` 收集全部已配置的 API Key 与辅助 Token（Provider / Firecrawl / GitHub / TTS）。
    @MainActor
    static func collectLocalSecrets(
        providers: [ProviderConfig]? = nil
    ) -> (keys: [String: String], labels: [String: String]) {
        let allProviders = providers ?? ProviderConfigStore.load()
        var candidateIDs: [(UUID, String)] = allProviders
            .filter { $0.kind.needsAPIKey }
            .map { ($0.id, $0.displayName) }

        candidateIDs.append((WebSearchKey.id, "Firecrawl 联网搜索"))
        candidateIDs.append((GitHubAuth.tokenID, "GitHub Token"))
        candidateIDs.append((TTSConfig.siliconflowKeyID, "硅基流动 TTS"))
        candidateIDs.append((TTSConfig.xunfeiAPIKeyID, "讯飞 TTS APIKey"))
        candidateIDs.append((TTSConfig.xunfeiAPISecretID, "讯飞 TTS APISecret"))

        let loaded = KeychainStore.loadMany(ids: candidateIDs.map(\.0))
        var keys: [String: String] = [:]
        var labels: [String: String] = [:]
        for (id, label) in candidateIDs {
            if let secret = loaded[id], !secret.isEmpty {
                keys[id.uuidString] = secret
                labels[id.uuidString] = label
            }
        }
        return (keys, labels)
    }

    /// 便捷入口：采集本机全部密钥并生成 60 秒加密配对包。
    @MainActor
    static func createLocalPairingBundle(
        providers: [ProviderConfig]? = nil,
        passcode: String? = nil,
        ttl: TimeInterval = defaultTTL,
        now: Date = Date()
    ) throws -> PairingBundle {
        let collected = collectLocalSecrets(providers: providers)
        return try createPairingBundle(
            keys: collected.keys,
            labels: collected.labels,
            deviceName: defaultDeviceName(),
            passcode: passcode,
            ttl: ttl,
            now: now
        )
    }

    /// 将解密后的密钥一键写入当前设备的 `KeychainStore` 后端。
    @MainActor
    @discardableResult
    static func importPayload(
        _ payload: PairingPayload,
        overwriteExisting: Bool = true
    ) throws -> ImportReport {
        var imported = 0
        var skipped = 0
        var importedLabels: [String] = []

        for (rawID, secret) in payload.keys.sorted(by: { $0.key < $1.key }) {
            let trimmed = secret.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else {
                skipped += 1
                continue
            }
            guard let uuid = UUID(uuidString: rawID) else {
                throw PairingError.invalidKeyIdentifier(rawID)
            }
            if !overwriteExisting && KeychainStore.hasKey(id: uuid) {
                skipped += 1
                continue
            }
            try KeychainStore.save(id: uuid, apiKey: trimmed)
            imported += 1
            importedLabels.append(payload.labels[rawID] ?? rawID.prefix(8).description)
        }

        return ImportReport(
            importedCount: imported,
            skippedCount: skipped,
            totalInPackage: payload.keys.count,
            sourceDevice: payload.deviceName,
            labels: importedLabels
        )
    }

    // MARK: - 二维码渲染（macOS / iOS 通用 CoreImage）

    #if canImport(CoreImage) && canImport(CoreGraphics)
    static func makeQRCodeImage(from text: String, scale: CGFloat = 8) -> CGImage? {
        guard let data = text.data(using: .utf8) else { return nil }
        let filter = CIFilter.qrCodeGenerator()
        filter.message = data
        filter.correctionLevel = "M"
        guard let output = filter.outputImage else { return nil }
        let transformed = output.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        let context = CIContext(options: [.useSoftwareRenderer: false])
        return context.createCGImage(transformed, from: transformed.extent)
    }
    #endif

    // MARK: - Helpers

    static func defaultDeviceName() -> String {
        #if os(macOS)
        return Host.current().localizedName ?? "Mac"
        #elseif os(iOS)
        return "iPhone / iPad"
        #else
        return "Apple Device"
        #endif
    }

    private static func deriveKey(passcode: String, salt: Data) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(
            inputKeyMaterial: SymmetricKey(data: Data(passcode.utf8)),
            salt: salt,
            info: aad,
            outputByteCount: 32
        )
    }

    private static func decodeEnvelope(from raw: String) throws -> Envelope {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasPrefix(schemePrefix) else {
            throw PairingError.invalidFormat
        }
        let encoded = String(trimmed.dropFirst(schemePrefix.count))
        guard let data = base64URLDecode(encoded),
              let envelope = try? JSONDecoder().decode(Envelope.self, from: data) else {
            throw PairingError.invalidFormat
        }
        return envelope
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    private static func base64URLDecode(_ text: String) -> Data? {
        var b64 = text
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        let remainder = b64.count % 4
        if remainder > 0 {
            b64 += String(repeating: "=", count: 4 - remainder)
        }
        return Data(base64Encoded: b64)
    }
}
