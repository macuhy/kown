import ImageIO
import Photos
import UIKit

/// 键盘扩展侧:取「最近一张截图」并降采样,供 OCR → 自动回复用。
///
/// ⚠️ 平台限制:授权优先在主 app 完成(见主 app 的「允许读取截图」按钮);
/// 如果扩展侧仍是 notDetermined,这里会触发一次系统授权。只有完整照片权限(authorized)可用;
/// 权限异常会交给 UI 提示,没有新截图时由模型层静默回退到输入框/剪贴板取材。
/// ⚠️ 内存:键盘扩展内存上限很低,绝不能塞全分辨率图进 Vision —— 统一降采样到 ~1080 宽再 OCR。
enum KeyboardScreenshot {
    static let appGroupID = "group.com.xiaobo.kown"
    /// 上次已自动处理过的截图 localIdentifier —— 同一张不重复自动跑(省 token)。
    static let lastIDKey = "kown.keyboard.lastScreenshotID.v1"
    /// 键盘扩展 48MB 内存墙保护：ImageIO 缩略图长边像素硬上限（2853×2007 → 1280×900，RGBA 位图 ≤ 4.6MB）。
    static let maxThumbnailPixelSize: Int = 1280
    /// 超长滚动聊天截屏的最大 RGBA 位图内存预算（6MB），守住 48MB 扩展内存墙同时避免超长截屏宽度被压糊。
    static let maxDecodedBitmapBytes: Int = 6 * 1024 * 1024
    /// 触发长截图底部聚焦裁剪的高宽比阈值（普通竖屏约 2.16，长截屏通常 > 2.6）。
    static let tallScreenshotAspectThreshold: Double = 2.6
    /// 单张待解码截图原始数据上限（24MB），防止异常巨图直接撑爆扩展进程。
    static let maxRawImageDataBytes: Int = 24 * 1024 * 1024

    enum ScreenshotError: LocalizedError {
        case photoAccessDenied
        case limitedPhotoAccess
        case imageUnavailable

        var errorDescription: String? {
            switch self {
            case .photoAccessDenied:
                return "没有照片权限。请在系统设置里给 Kown 完整照片权限,再回到键盘重试。"
            case .limitedPhotoAccess:
                return "当前是「部分照片」权限,无法自动读取最新截图。请到系统设置把 Kown 的照片权限改为「完整访问」。"
            case .imageUnavailable:
                return "读取最近截图失败,请重新截一张图后再试。"
            }
        }
    }

    struct Shot {
        let image: UIImage
        let localIdentifier: String
    }

    private static var defaults: UserDefaults? { UserDefaults(suiteName: appGroupID) }

    static var lastHandledID: String? {
        get { defaults?.string(forKey: lastIDKey) }
        set { defaults?.set(newValue, forKey: lastIDKey) }
    }

    /// 满足全部条件才返回降采样图,否则 nil:
    /// - 相册已授权完整照片权限(authorized)
    /// - 存在「截图」类型的照片
    /// - 最近一张在 `maxAge` 秒内(用户刚截图就用,隔太久不乱抓)
    /// - 不是上次已自动处理过的那张(去重)
    static func latestFresh(maxAge: TimeInterval = 180) async throws -> Shot? {
        try await ensureAuthorized()

        let opts = PHFetchOptions()
        opts.fetchLimit = 1
        opts.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: false)]
        // 只要「截图」子类型,避开普通照片/相机图。
        opts.predicate = NSPredicate(format: "(mediaSubtype & %d) != 0",
                                     PHAssetMediaSubtype.photoScreenshot.rawValue)

        let assets = PHAsset.fetchAssets(with: .image, options: opts)
        guard let asset = assets.firstObject else { return nil }

        if let created = asset.creationDate, Date().timeIntervalSince(created) > maxAge { return nil }
        if asset.localIdentifier == lastHandledID { return nil }

        guard let image = await requestDownsampled(asset) else {
            throw ScreenshotError.imageUnavailable
        }
        return Shot(image: image, localIdentifier: asset.localIdentifier)
    }

    /// 截图自动回复需要未来新截图也可见,所以必须是完整照片权限;limited 只能看到用户手动挑选的旧图。
    private static func ensureAuthorized() async throws {
        let status = PHPhotoLibrary.authorizationStatus(for: .readWrite)
        switch status {
        case .authorized:
            return
        case .limited:
            throw ScreenshotError.limitedPhotoAccess
        case .notDetermined:
            let requested = await requestAuthorization()
            switch requested {
            case .authorized:
                return
            case .limited:
                throw ScreenshotError.limitedPhotoAccess
            default:
                throw ScreenshotError.photoAccessDenied
            }
        default:
            throw ScreenshotError.photoAccessDenied
        }
    }

    private static func requestAuthorization() async -> PHAuthorizationStatus {
        await withCheckedContinuation { cont in
            PHPhotoLibrary.requestAuthorization(for: .readWrite) { status in
                cont.resume(returning: status)
            }
        }
    }

    /// 使用 `ImageIO` 硬上限降采样编码数据（避免全分辨率解码撑爆 48MB 内存墙）。
    /// 对超长滚动聊天截屏（高/宽 > 2.6）：先按 6MB 内存上限保留足够文字宽度，再裁取底部最新对话窗口，
    /// 既防止宽边被压到 <250px 导致 OCR 乱码，又把最终位图内存控制在 ~4MB 以内。
    static func downsampleImageData(_ data: Data, maxPixelSize: Int = maxThumbnailPixelSize) -> UIImage? {
        guard !data.isEmpty, data.count <= maxRawImageDataBytes else { return nil }
        return autoreleasepool {
            let sourceOptions: [CFString: Any] = [
                kCGImageSourceShouldCache: false
            ]
            guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions as CFDictionary) else {
                return nil
            }

            let targetMaxPixel = computeSafeMaxPixelSize(for: source, requestedMaxPixel: max(64, maxPixelSize))
            let thumbOptions: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceShouldCacheImmediately: false,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: targetMaxPixel
            ]
            guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
                return nil
            }
            let focused = cropBottomIfUltraTall(cgImage)
            return UIImage(cgImage: focused)
        }
    }

    /// 零解码读取原图尺寸，计算在 6MB RGBA 预算内的安全最大边长（兼容超长滚动截屏）。
    private static func computeSafeMaxPixelSize(for source: CGImageSource, requestedMaxPixel: Int) -> Int {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawW = props[kCGImagePropertyPixelWidth] as? Double,
              let rawH = props[kCGImagePropertyPixelHeight] as? Double,
              rawW > 0, rawH > 0 else {
            return requestedMaxPixel
        }
        let orientationRaw = (props[kCGImagePropertyOrientation] as? UInt32) ?? 1
        let isRotated = orientationRaw >= 5 && orientationRaw <= 8
        let width = isRotated ? rawH : rawW
        let height = isRotated ? rawW : rawH
        let heightToWidth = height / width

        guard heightToWidth > tallScreenshotAspectThreshold else {
            return requestedMaxPixel
        }
        // 在不超过 6MB RGBA 的前提下适度放宽长边（最高 2400px），保证长截图文字宽度清晰可读。
        let maxPixelsForBudget = Double(maxDecodedBitmapBytes / 4)
        let budgetLongSide = Int(floor(sqrt(maxPixelsForBudget * heightToWidth)))
        return min(2400, max(requestedMaxPixel, budgetLongSide))
    }

    /// 对超高长聊天截屏保留底部最近 2.3 屏高对话区，丢弃顶部久远历史，提升 OCR 准确度并降低 Vision 峰值内存。
    private static func cropBottomIfUltraTall(_ image: CGImage) -> CGImage {
        let w = image.width
        let h = image.height
        guard w > 0, h > 0 else { return image }
        let ratio = Double(h) / Double(w)
        guard ratio > tallScreenshotAspectThreshold else { return image }
        let keepHeight = min(h, max(w, Int(Double(w) * 2.3)))
        let cropRect = CGRect(x: 0, y: h - keepHeight, width: w, height: keepHeight)
        return image.cropping(to: cropRect) ?? image
    }

    /// 请求原始编码数据并通过 `ImageIO` 严格限长边像素 1280px 降采样，
    /// 彻底避免 `PHImageRequestOptions.resizeMode = .fast` 返回 5.73MP 原图位图触发 Jetsam OOM。
    private static func requestDownsampled(_ asset: PHAsset) async -> UIImage? {
        await withCheckedContinuation { (cont: CheckedContinuation<UIImage?, Never>) in
            let opts = PHImageRequestOptions()
            opts.deliveryMode = .highQualityFormat
            opts.isNetworkAccessAllowed = false   // 截图都在本地,不下 iCloud
            opts.isSynchronous = false

            let resumed = ResumeOnce()
            PHImageManager.default().requestImageDataAndOrientation(for: asset, options: opts) { data, _, _, _ in
                guard resumed.fire() else { return }
                guard let data, !data.isEmpty else {
                    cont.resume(returning: nil)
                    return
                }
                let downsampled = downsampleImageData(data, maxPixelSize: maxThumbnailPixelSize)
                cont.resume(returning: downsampled)
            }
        }
    }

    /// 保证 continuation 只 resume 一次。
    private final class ResumeOnce: @unchecked Sendable {
        private var done = false
        private let lock = NSLock()
        func fire() -> Bool {
            lock.lock(); defer { lock.unlock() }
            if done { return false }
            done = true
            return true
        }
    }
}
