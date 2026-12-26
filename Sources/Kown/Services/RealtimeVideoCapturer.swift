import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
#if os(iOS)
import AVFoundation
import CoreImage
#endif

/// 低功耗节流器（默认 ~1fps）：限制画面帧上行速率，避免耗尽带宽与 token 预算。
struct RealtimeFrameThrottle: Sendable, Equatable {
    let minInterval: TimeInterval
    private(set) var lastAcceptedAt: Date?

    init(minInterval: TimeInterval = 1.0) {
        self.minInterval = max(0.1, minInterval)
    }

    mutating func shouldAccept(now: Date = Date()) -> Bool {
        if let last = lastAcceptedAt, now.timeIntervalSince(last) < minInterval {
            return false
        }
        lastAcceptedAt = now
        return true
    }

    mutating func reset() {
        lastAcceptedAt = nil
    }
}

/// 实时语音副驾的低功耗视觉画面采集器（~1fps、最长边 768px JPEG）：
/// - macOS：通过 `ScreenCaptureService.captureMainDisplay(maxDimension: 768)` 周期抓取主屏快照；
/// - iOS：支持后置/前置摄像头低帧率取帧，或直接提交静态拍图帧（`submitSnapshot(_:)`）。
@MainActor
final class RealtimeVideoCapturer: NSObject, ObservableObject {
    nonisolated static let defaultMaxDimension = 768
    nonisolated static let defaultFPSInterval: TimeInterval = 1.0
    nonisolated static let defaultJPEGQuality: CGFloat = 0.65

    @Published private(set) var isCapturing = false
    @Published private(set) var framesSent = 0
    @Published private(set) var latestPreviewJPEG: Data?
    @Published private(set) var lastError: String?

    var onFrame: ((Data) -> Void)?

    private let maxDimension: Int
    private let frameInterval: TimeInterval
    private let jpegQuality: CGFloat
    private var throttle: RealtimeFrameThrottle
    private var captureTask: Task<Void, Never>?

    #if os(iOS)
    private var cameraBridge: IOSCameraCaptureBridge?
    #endif

    init(maxDimension: Int = RealtimeVideoCapturer.defaultMaxDimension,
         frameInterval: TimeInterval = RealtimeVideoCapturer.defaultFPSInterval,
         jpegQuality: CGFloat = RealtimeVideoCapturer.defaultJPEGQuality) {
        self.maxDimension = maxDimension
        self.frameInterval = frameInterval
        self.jpegQuality = jpegQuality
        self.throttle = RealtimeFrameThrottle(minInterval: frameInterval)
        super.init()
    }

    // MARK: - 生命周期

    func start() {
        guard !isCapturing else { return }
        lastError = nil
        framesSent = 0
        throttle.reset()
        isCapturing = true

        #if os(macOS)
        let maxDim = maxDimension
        let quality = jpegQuality
        let interval = frameInterval
        captureTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self, self.isCapturing else { break }
                do {
                    let cgImage = try await ScreenCaptureService.captureMainDisplay(maxDimension: maxDim)
                    let jpeg = await Task.detached(priority: .utility) {
                        Self.encodeScaledJPEG(from: cgImage, maxDimension: maxDim, quality: quality)
                    }.value
                    if let jpeg, self.isCapturing {
                        self.deliverFrame(jpeg)
                    }
                } catch {
                    if self.isCapturing {
                        self.lastError = error.localizedDescription
                        self.stop()
                    }
                    break
                }
                let nanos = UInt64(max(0.2, interval) * 1_000_000_000)
                try? await Task.sleep(nanoseconds: nanos)
            }
        }
        #else
        let bridge = IOSCameraCaptureBridge(
            maxDimension: maxDimension,
            minInterval: frameInterval,
            jpegQuality: jpegQuality
        ) { [weak self] jpeg in
            Task { @MainActor [weak self] in
                guard let self, self.isCapturing else { return }
                self.deliverFrame(jpeg)
            }
        } onFailure: { [weak self] msg in
            Task { @MainActor [weak self] in
                guard let self else { return }
                self.lastError = msg
                self.stop()
            }
        }
        cameraBridge = bridge
        bridge.start()
        #endif
    }

    func stop() {
        isCapturing = false
        captureTask?.cancel()
        captureTask = nil
        #if os(iOS)
        cameraBridge?.stop()
        cameraBridge = nil
        #endif
    }

    /// 手动提交一张静态拍图 / 截图帧（缩放至 768px JPEG 后立即上行，不受持续采集限制）。
    @discardableResult
    func submitSnapshot(_ imageData: Data) -> Bool {
        guard let jpeg = Self.encodeScaledJPEG(
            from: imageData,
            maxDimension: maxDimension,
            quality: jpegQuality
        ) else {
            lastError = "无法编码视觉快照帧"
            return false
        }
        deliverFrame(jpeg, bypassThrottle: true)
        return true
    }

    private func deliverFrame(_ jpeg: Data, bypassThrottle: Bool = false) {
        if !bypassThrottle && !throttle.shouldAccept() { return }
        latestPreviewJPEG = jpeg
        framesSent += 1
        onFrame?(jpeg)
    }

    // MARK: - 跨平台 ImageIO 缩放压缩（纯函数，可单测）

    /// 将 `CGImage` 按最长边 `maxDimension` 等比缩放并编码为 JPEG。
    nonisolated static func encodeScaledJPEG(from cgImage: CGImage,
                                             maxDimension: Int = defaultMaxDimension,
                                             quality: CGFloat = defaultJPEGQuality) -> Data? {
        let width = cgImage.width
        let height = cgImage.height
        guard width > 0, height > 0 else { return nil }

        let targetImage: CGImage
        let longest = max(width, height)
        if longest > maxDimension, maxDimension > 0 {
            let scale = Double(maxDimension) / Double(longest)
            let newW = max(1, Int((Double(width) * scale).rounded()))
            let newH = max(1, Int((Double(height) * scale).rounded()))
            let colorSpace = cgImage.colorSpace ?? CGColorSpaceCreateDeviceRGB()
            guard let ctx = CGContext(
                data: nil,
                width: newW,
                height: newH,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
            ) else { return nil }
            ctx.interpolationQuality = .medium
            ctx.draw(cgImage, in: CGRect(x: 0, y: 0, width: newW, height: newH))
            guard let scaled = ctx.makeImage() else { return nil }
            targetImage = scaled
        } else {
            targetImage = cgImage
        }

        let out = NSMutableData()
        guard let dest = CGImageDestinationCreateWithData(
            out, UTType.jpeg.identifier as CFString, 1, nil
        ) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageDestinationLossyCompressionQuality: max(0.1, min(1.0, quality))
        ]
        CGImageDestinationAddImage(dest, targetImage, opts as CFDictionary)
        guard CGImageDestinationFinalize(dest) else { return nil }
        return out as Data
    }

    /// 将原始图片字节缩放至最长边 `maxDimension` 并编码为 JPEG。
    nonisolated static func encodeScaledJPEG(from data: Data,
                                             maxDimension: Int = defaultMaxDimension,
                                             quality: CGFloat = defaultJPEGQuality) -> Data? {
        guard let src = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceThumbnailMaxPixelSize: max(1, maxDimension),
            kCGImageSourceCreateThumbnailWithTransform: true
        ]
        if let thumb = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) {
            return encodeScaledJPEG(from: thumb, maxDimension: maxDimension, quality: quality)
        }
        guard let full = CGImageSourceCreateImageAtIndex(src, 0, nil) else { return nil }
        return encodeScaledJPEG(from: full, maxDimension: maxDimension, quality: quality)
    }
}

#if os(iOS)
/// iOS 摄像头低帧率采帧桥接（运行在独立串行队列，避免阻塞主线程）。
private final class IOSCameraCaptureBridge: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "kown.realtime.video.capture")
    private let ciContext = CIContext()
    private let maxDimension: Int
    private let jpegQuality: CGFloat
    private var throttle: RealtimeFrameThrottle
    private let onFrame: @Sendable (Data) -> Void
    private let onFailure: @Sendable (String) -> Void

    init(maxDimension: Int,
         minInterval: TimeInterval,
         jpegQuality: CGFloat,
         onFrame: @escaping @Sendable (Data) -> Void,
         onFailure: @escaping @Sendable (String) -> Void) {
        self.maxDimension = maxDimension
        self.jpegQuality = jpegQuality
        self.throttle = RealtimeFrameThrottle(minInterval: minInterval)
        self.onFrame = onFrame
        self.onFailure = onFailure
        super.init()
    }

    func start() {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            configureAndRun()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                guard let self else { return }
                if granted {
                    self.configureAndRun()
                } else {
                    self.onFailure("未获得相机权限，无法开启实时画面共享。")
                }
            }
        default:
            onFailure("相机权限被拒绝，请在系统设置中允许 Kown 使用相机。")
        }
    }

    func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    private func configureAndRun() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .medium
            guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                self.onFailure("当前设备无可用摄像头。")
                return
            }
            self.session.addInput(input)

            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: self.queue)
            guard self.session.canAddOutput(output) else {
                self.session.commitConfiguration()
                self.onFailure("无法创建视频帧输出通道。")
                return
            }
            self.session.addOutput(output)
            self.session.commitConfiguration()
            self.session.startRunning()
        }
    }

    func captureOutput(_ output: AVCaptureOutput,
                       didOutput sampleBuffer: CMSampleBuffer,
                       from connection: AVCaptureConnection) {
        guard throttle.shouldAccept(),
              let pixelBuffer = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let ciImage = CIImage(cvPixelBuffer: pixelBuffer)
        guard let cg = ciContext.createCGImage(ciImage, from: ciImage.extent),
              let jpeg = RealtimeVideoCapturer.encodeScaledJPEG(
                from: cg, maxDimension: maxDimension, quality: jpegQuality
              ) else { return }
        onFrame(jpeg)
    }
}
#endif
