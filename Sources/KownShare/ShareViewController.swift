import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Kown 分享扩展:遍历收集全部共享附件（多段文字 / 多个网址 / 图片 / PDF），
/// 文本写入 App Group UserDefaults，图片（安全降采样）与 PDF 落盘至 App Group `SharedInbox/`，
/// 主 app 前台时自动消费预填到输入框与附件栏。独立编译 —— 不依赖主 app 模块。
final class ShareViewController: UIViewController {
    /// 与主 app 共享的 App Group(两端硬编码一致)。
    private static let appGroup = "group.com.xiaobo.kown"
    private static let pendingKey = "kown.share.pendingText.v1"
    private static let pendingFilesKey = "kown.share.pendingFiles.v1"
    private static let sharedInboxFolderName = "SharedInbox"
    private static let maxSharedImagePixels = 2048
    /// 单个分享文件体积硬上限（25MB），防止超大 PDF/视频把 Share 扩展内存撑爆。
    static let maxSingleFileBytes = 25 * 1024 * 1024
    /// 单次批量分享总落盘体积上限（60MB）。
    static let maxTotalBatchBytes = 60 * 1024 * 1024
    /// 单次分享纯文本长度上限（200K 字符），避免 UserDefaults 膨胀超限。
    static let maxPendingTextChars = 200_000

    private var hasHandledShare = false

    private struct ExtractedPayload {
        var textSegments: [String] = []
        var savedFileNames: [String] = []
        var totalSavedBytes: Int = 0
        var skippedOversizedCount: Int = 0

        var itemCount: Int { textSegments.count + savedFileNames.count }
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .clear
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard !hasHandledShare else { return }
        hasHandledShare = true
        Task { await handleShare() }
    }

    private func handleShare() async {
        let payload = await extractAllSharedItems()
        let defaults = UserDefaults(suiteName: Self.appGroup)

        let combinedText = Self.deduplicateTextAndURLSegments(payload.textSegments)
            .joined(separator: "\n\n")
        if !combinedText.isEmpty {
            // 追加而不是覆盖,避免连续分享丢内容；同时智能去重与限长保护。
            let existing = defaults?.string(forKey: Self.pendingKey) ?? ""
            let mergedSegments = Self.deduplicateTextAndURLSegments(
                (existing.isEmpty ? [] : [existing]) + [combinedText]
            )
            var merged = mergedSegments.joined(separator: "\n\n")
            if merged.count > Self.maxPendingTextChars {
                merged = String(merged.prefix(Self.maxPendingTextChars))
            }
            defaults?.set(merged, forKey: Self.pendingKey)
        }

        if !payload.savedFileNames.isEmpty {
            var existingFiles = defaults?.stringArray(forKey: Self.pendingFilesKey) ?? []
            var seenFiles = Set(existingFiles)
            for name in payload.savedFileNames where seenFiles.insert(name).inserted {
                existingFiles.append(name)
            }
            defaults?.set(existingFiles, forKey: Self.pendingFilesKey)
        }

        if payload.itemCount > 0 || payload.skippedOversizedCount > 0 {
            showConfirmationHUD(
                count: payload.itemCount,
                skippedOversizedCount: payload.skippedOversizedCount
            )
            try? await Task.sleep(for: .milliseconds(payload.skippedOversizedCount > 0 ? 750 : 420))
        }
        finish()
    }

    /// URL 与正文智能去重：
    /// - 归一化 URL（忽略 scheme/host 大小写、尾部斜杠）；
    /// - 若某独立 URL 已完整包含在另一段正文文本中，自动去除冗余独立 URL，避免 Safari/微信双附件重复。
    static func deduplicateTextAndURLSegments(_ rawSegments: [String]) -> [String] {
        let trimmedSegments = rawSegments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
        guard !trimmedSegments.isEmpty else { return [] }

        var unique: [String] = []
        var seenExact = Set<String>()
        var seenCanonicalURLs = Set<String>()

        // 先收集非纯 URL 的长正文，供后续识别「正文已包含某 URL」
        let bodySegments = trimmedSegments.filter { canonicalURLKey($0) == nil }

        for segment in trimmedSegments {
            if let canonicalURL = canonicalURLKey(segment) {
                guard seenCanonicalURLs.insert(canonicalURL).inserted else { continue }
                let alreadyEmbeddedInBody = bodySegments.contains { body in
                    let loweredBody = body.lowercased()
                    return loweredBody.contains(canonicalURL)
                }
                if alreadyEmbeddedInBody { continue }
                unique.append(segment)
            } else {
                guard seenExact.insert(segment).inserted else { continue }
                unique.append(segment)
            }
        }
        return unique
    }

    private static func canonicalURLKey(_ raw: String) -> String? {
        guard !raw.contains("\n"), !raw.contains(" "),
              let url = URL(string: raw),
              let scheme = url.scheme?.lowercased(),
              (scheme == "http" || scheme == "https"),
              let host = url.host?.lowercased(), !host.isEmpty else {
            return nil
        }
        var normalized = "\(scheme)://\(host)"
        if let port = url.port {
            normalized += ":\(port)"
        }
        var path = url.path
        while path.hasSuffix("/") && path.count > 1 {
            path.removeLast()
        }
        if path != "/" {
            normalized += path
        }
        if let query = url.query, !query.isEmpty {
            normalized += "?\(query)"
        }
        return normalized
    }

    /// 遍历全部 `inputItems` 与 `attachments`，完整收集文本、URL、图片与 PDF（不再遇首项即 return），
    /// 同时执行单文件/批量体积保护与 URL/正文去重。
    private func extractAllSharedItems() async -> ExtractedPayload {
        guard let items = extensionContext?.inputItems as? [NSExtensionItem] else {
            return ExtractedPayload()
        }
        var payload = ExtractedPayload()
        var seenTexts = Set<String>()

        func appendText(_ raw: String) {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, seenTexts.insert(trimmed).inserted else { return }
            payload.textSegments.append(trimmed)
        }

        func recordSavedFile(_ outcome: FileSaveOutcome) {
            switch outcome {
            case .saved(let fileName, let byteCount):
                payload.savedFileNames.append(fileName)
                payload.totalSavedBytes += byteCount
            case .skippedOversized:
                payload.skippedOversizedCount += 1
            case .failed:
                break
            }
        }

        for item in items {
            for provider in item.attachments ?? [] {
                let remainingBudget = max(0, Self.maxTotalBatchBytes - payload.totalSavedBytes)
                if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                    let outcome = await savePDF(from: provider, remainingBatchBytes: remainingBudget)
                    if case .failed = outcome {
                        // 继续尝试其它表示
                    } else {
                        recordSavedFile(outcome)
                        continue
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    let outcome = await saveImage(from: provider, remainingBatchBytes: remainingBudget)
                    if case .failed = outcome {
                        // 继续尝试其它表示
                    } else {
                        recordSavedFile(outcome)
                        continue
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = await loadURL(from: provider) {
                        if url.isFileURL {
                            recordSavedFile(saveFileURL(url, remainingBatchBytes: remainingBudget))
                        } else {
                            appendText(url.absoluteString)
                        }
                        continue
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) {
                    if let text = await loadPlainText(from: provider) {
                        appendText(text)
                    }
                }
            }
            // 部分 app 直接把文字塞在 attributedContentText 里
            if let attributed = item.attributedContentText?.string {
                appendText(attributed)
            }
        }
        payload.textSegments = Self.deduplicateTextAndURLSegments(payload.textSegments)
        return payload
    }

    private enum FileSaveOutcome {
        case saved(fileName: String, byteCount: Int)
        case skippedOversized
        case failed
    }

    private func loadPlainText(from provider: NSItemProvider) async -> String? {
        guard let obj = try? await provider.loadItem(forTypeIdentifier: UTType.plainText.identifier) else {
            return nil
        }
        if let str = obj as? String { return str }
        if let attr = obj as? NSAttributedString { return attr.string }
        if let data = obj as? Data { return String(data: data, encoding: .utf8) }
        return nil
    }

    private func loadURL(from provider: NSItemProvider) async -> URL? {
        guard let obj = try? await provider.loadItem(forTypeIdentifier: UTType.url.identifier) else {
            return nil
        }
        if let url = obj as? URL { return url }
        if let str = obj as? String { return URL(string: str) }
        if let data = obj as? Data, let str = String(data: data, encoding: .utf8) {
            return URL(string: str)
        }
        return nil
    }

    private func savePDF(from provider: NSItemProvider, remainingBatchBytes: Int) async -> FileSaveOutcome {
        guard let obj = try? await provider.loadItem(forTypeIdentifier: UTType.pdf.identifier) else {
            return .failed
        }
        if let url = obj as? URL {
            return saveFileURL(url, fallbackExtension: "pdf", remainingBatchBytes: remainingBatchBytes)
        }
        if let data = obj as? Data, !data.isEmpty {
            return writeSharedDataWithGuard(data, fileExtension: "pdf", remainingBatchBytes: remainingBatchBytes)
        }
        return .failed
    }

    private func saveImage(from provider: NSItemProvider, remainingBatchBytes: Int) async -> FileSaveOutcome {
        guard let obj = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier) else {
            return .failed
        }
        let rawData: Data?
        if let url = obj as? URL {
            let accessed = url.startAccessingSecurityScopedResource()
            defer { if accessed { url.stopAccessingSecurityScopedResource() } }
            if let fileSize = fileSizeBytes(at: url), fileSize > Self.maxSingleFileBytes * 2 {
                // 原图超过 50MB 仍拒绝整文件读入，防 OOM
                return .skippedOversized
            }
            rawData = try? Data(contentsOf: url, options: .mappedIfSafe)
        } else if let data = obj as? Data {
            rawData = data
        } else if let image = obj as? UIImage {
            rawData = image.jpegData(compressionQuality: 0.85)
        } else {
            rawData = nil
        }
        guard let rawData, !rawData.isEmpty else { return .failed }
        let normalized = downsampleToJPEG(rawData, maxPixelSize: Self.maxSharedImagePixels) ?? rawData
        return writeSharedDataWithGuard(normalized, fileExtension: "jpg", remainingBatchBytes: remainingBatchBytes)
    }

    private func saveFileURL(
        _ url: URL,
        fallbackExtension: String? = nil,
        remainingBatchBytes: Int
    ) -> FileSaveOutcome {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }

        let ext = url.pathExtension.isEmpty ? (fallbackExtension ?? "bin") : url.pathExtension.lowercased()
        let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "webp"]

        // 零读取预检文件体积：非图片直接卡 25MB，防止超大视频/归档文件把扩展直接 OOM 杀掉。
        if let size = fileSizeBytes(at: url) {
            let preReadCap = imageExts.contains(ext) ? (Self.maxSingleFileBytes * 2) : min(Self.maxSingleFileBytes, remainingBatchBytes)
            if size <= 0 { return .failed }
            if size > preReadCap { return .skippedOversized }
        }

        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), !data.isEmpty else {
            return .failed
        }
        if imageExts.contains(ext), let jpeg = downsampleToJPEG(data, maxPixelSize: Self.maxSharedImagePixels) {
            return writeSharedDataWithGuard(jpeg, fileExtension: "jpg", remainingBatchBytes: remainingBatchBytes)
        }
        return writeSharedDataWithGuard(data, fileExtension: ext, remainingBatchBytes: remainingBatchBytes)
    }

    private func fileSizeBytes(at url: URL) -> Int? {
        try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize
    }

    private func writeSharedDataWithGuard(
        _ data: Data,
        fileExtension: String,
        remainingBatchBytes: Int
    ) -> FileSaveOutcome {
        guard !data.isEmpty else { return .failed }
        guard data.count <= Self.maxSingleFileBytes, data.count <= remainingBatchBytes else {
            return .skippedOversized
        }
        guard let saved = writeSharedData(data, fileExtension: fileExtension) else {
            return .failed
        }
        return .saved(fileName: saved, byteCount: data.count)
    }

    private func downsampleToJPEG(_ data: Data, maxPixelSize: Int) -> Data? {
        autoreleasepool {
            guard let source = CGImageSourceCreateWithData(
                data as CFData,
                [kCGImageSourceShouldCache: false] as CFDictionary
            ) else {
                return nil
            }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: false,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixelSize
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) else {
                return nil
            }
            return UIImage(cgImage: cgImage).jpegData(compressionQuality: 0.85)
        }
    }

    private func writeSharedData(_ data: Data, fileExtension: String) -> String? {
        guard !data.isEmpty, data.count <= Self.maxSingleFileBytes else { return nil }
        guard let inboxDir = sharedInboxDirectory() else { return nil }
        let safeExt = fileExtension.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let ext = safeExt.isEmpty ? "dat" : safeExt
        let fileName = "share-\(UUID().uuidString).\(ext)"
        let targetURL = inboxDir.appendingPathComponent(fileName)
        do {
            try data.write(to: targetURL, options: .atomic)
            // 落盘完整性校验：确认目标文件真实存在且落盘字节数与写入内容完全一致。
            let writtenSize = (try? targetURL.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? -1
            guard writtenSize == data.count else {
                try? FileManager.default.removeItem(at: targetURL)
                return nil
            }
            return fileName
        } catch {
            try? FileManager.default.removeItem(at: targetURL)
            return nil
        }
    }

    private func sharedInboxDirectory() -> URL? {
        guard let container = FileManager.default.containerURL(
            forSecurityApplicationGroupIdentifier: Self.appGroup
        ) else {
            return nil
        }
        let dir = container.appendingPathComponent(Self.sharedInboxFolderName, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    private func showConfirmationHUD(count: Int, skippedOversizedCount: Int = 0) {
        let hud = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        hud.translatesAutoresizingMaskIntoConstraints = false
        hud.layer.cornerRadius = 16
        hud.clipsToBounds = true

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        if count > 0 && skippedOversizedCount > 0 {
            label.text = "已送入 \(count) 项（跳过 \(skippedOversizedCount) 个超大文件）"
        } else if count == 0 && skippedOversizedCount > 0 {
            label.text = "文件超过 25MB 上限，已跳过"
        } else {
            label.text = count > 1 ? "已将 \(count) 项内容送入 Kown" : "已送入 Kown 收件箱"
        }
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .label
        label.textAlignment = .center
        label.numberOfLines = 2

        hud.contentView.addSubview(label)
        view.addSubview(hud)
        NSLayoutConstraint.activate([
            label.topAnchor.constraint(equalTo: hud.contentView.topAnchor, constant: 12),
            label.bottomAnchor.constraint(equalTo: hud.contentView.bottomAnchor, constant: -12),
            label.leadingAnchor.constraint(equalTo: hud.contentView.leadingAnchor, constant: 18),
            label.trailingAnchor.constraint(equalTo: hud.contentView.trailingAnchor, constant: -18),
            hud.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            hud.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])
    }

    private func finish() {
        extensionContext?.completeRequest(returningItems: [], completionHandler: nil)
    }
}
