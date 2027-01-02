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

    private var hasHandledShare = false

    private struct ExtractedPayload {
        var textSegments: [String] = []
        var savedFileNames: [String] = []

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

        let combinedText = payload.textSegments
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n\n")
        if !combinedText.isEmpty {
            // 追加而不是覆盖,避免连续分享丢内容
            var existing = defaults?.string(forKey: Self.pendingKey) ?? ""
            if !existing.isEmpty { existing += "\n\n" }
            existing += combinedText
            defaults?.set(existing, forKey: Self.pendingKey)
        }

        if !payload.savedFileNames.isEmpty {
            var existingFiles = defaults?.stringArray(forKey: Self.pendingFilesKey) ?? []
            existingFiles.append(contentsOf: payload.savedFileNames)
            defaults?.set(existingFiles, forKey: Self.pendingFilesKey)
        }

        if payload.itemCount > 0 {
            showConfirmationHUD(count: payload.itemCount)
            try? await Task.sleep(for: .milliseconds(420))
        }
        finish()
    }

    /// 遍历全部 `inputItems` 与 `attachments`，完整收集文本、URL、图片与 PDF（不再遇首项即 return）。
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

        for item in items {
            for provider in item.attachments ?? [] {
                if provider.hasItemConformingToTypeIdentifier(UTType.pdf.identifier) {
                    if let saved = await savePDF(from: provider) {
                        payload.savedFileNames.append(saved)
                        continue
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.image.identifier) {
                    if let saved = await saveImage(from: provider) {
                        payload.savedFileNames.append(saved)
                        continue
                    }
                }
                if provider.hasItemConformingToTypeIdentifier(UTType.url.identifier) {
                    if let url = await loadURL(from: provider) {
                        if url.isFileURL {
                            if let saved = saveFileURL(url) {
                                payload.savedFileNames.append(saved)
                            }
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
        return payload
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

    private func savePDF(from provider: NSItemProvider) async -> String? {
        guard let obj = try? await provider.loadItem(forTypeIdentifier: UTType.pdf.identifier) else {
            return nil
        }
        if let url = obj as? URL {
            return saveFileURL(url, fallbackExtension: "pdf")
        }
        if let data = obj as? Data, !data.isEmpty {
            return writeSharedData(data, fileExtension: "pdf")
        }
        return nil
    }

    private func saveImage(from provider: NSItemProvider) async -> String? {
        guard let obj = try? await provider.loadItem(forTypeIdentifier: UTType.image.identifier) else {
            return nil
        }
        let rawData: Data?
        if let url = obj as? URL {
            rawData = try? Data(contentsOf: url)
        } else if let data = obj as? Data {
            rawData = data
        } else if let image = obj as? UIImage {
            rawData = image.jpegData(compressionQuality: 0.85)
        } else {
            rawData = nil
        }
        guard let rawData, !rawData.isEmpty else { return nil }
        let normalized = downsampleToJPEG(rawData, maxPixelSize: Self.maxSharedImagePixels) ?? rawData
        return writeSharedData(normalized, fileExtension: "jpg")
    }

    private func saveFileURL(_ url: URL, fallbackExtension: String? = nil) -> String? {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url), !data.isEmpty else { return nil }
        let ext = url.pathExtension.isEmpty ? (fallbackExtension ?? "bin") : url.pathExtension.lowercased()
        let imageExts: Set<String> = ["jpg", "jpeg", "png", "heic", "webp"]
        if imageExts.contains(ext), let jpeg = downsampleToJPEG(data, maxPixelSize: Self.maxSharedImagePixels) {
            return writeSharedData(jpeg, fileExtension: "jpg")
        }
        return writeSharedData(data, fileExtension: ext)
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
        guard let inboxDir = sharedInboxDirectory() else { return nil }
        let safeExt = fileExtension.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        let ext = safeExt.isEmpty ? "dat" : safeExt
        let fileName = "share-\(UUID().uuidString).\(ext)"
        let targetURL = inboxDir.appendingPathComponent(fileName)
        do {
            try data.write(to: targetURL, options: .atomic)
            return fileName
        } catch {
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

    private func showConfirmationHUD(count: Int) {
        let hud = UIVisualEffectView(effect: UIBlurEffect(style: .systemMaterial))
        hud.translatesAutoresizingMaskIntoConstraints = false
        hud.layer.cornerRadius = 16
        hud.clipsToBounds = true

        let label = UILabel()
        label.translatesAutoresizingMaskIntoConstraints = false
        label.text = count > 1 ? "已将 \(count) 项内容送入 Kown" : "已送入 Kown 收件箱"
        label.font = .preferredFont(forTextStyle: .subheadline)
        label.textColor = .label
        label.textAlignment = .center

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
