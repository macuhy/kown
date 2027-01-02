import Foundation
import ImageIO
import UniformTypeIdentifiers
import CoreGraphics
#if os(iOS)
import AVFoundation
import CoreImage
import SwiftUI
import UIKit
#endif

/// 实时视觉共享镜头朝向（跨平台值类型，便于 UI 状态与单测）。
enum RealtimeCameraFacing: String, Equatable, Sendable {
    case back
    case front

    var toggled: RealtimeCameraFacing {
        self == .back ? .front : .back
    }

    var displayName: String {
        self == .back ? "后置镜头" : "前置镜头"
    }

    var switchButtonTitle: String {
        self == .back ? "切前置" : "切后置"
    }
}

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
    @Published private(set) var cameraFacing: RealtimeCameraFacing = .back

    var onFrame: ((Data) -> Void)?

    private let maxDimension: Int
    private let frameInterval: TimeInterval
    private let jpegQuality: CGFloat
    private var throttle: RealtimeFrameThrottle
    private var captureTask: Task<Void, Never>?

    #if os(iOS)
    private var cameraBridge: IOSCameraCaptureBridge?

    /// 供 `RealtimeCameraPreviewView` 挂载的实时预览会话。
    var captureSessionForPreview: AVCaptureSession? {
        cameraBridge?.captureSession
    }

    /// 绑定实时取景层的 `AVCaptureDevice.RotationCoordinator`，保证预览与上行帧方向一致。
    func attachPreviewLayer(_ previewLayer: AVCaptureVideoPreviewLayer?) {
        cameraBridge?.attachPreviewLayer(previewLayer)
    }
    #endif

    /// 切换前置 / 后置摄像头（iOS 实时生效，自动更新旋转协调器与前置镜像）。
    func switchCameraPosition() {
        cameraFacing = cameraFacing.toggled
        #if os(iOS)
        cameraBridge?.switchPosition(to: cameraFacing == .front ? .front : .back)
        #endif
    }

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
        let initialPosition: AVCaptureDevice.Position = (cameraFacing == .front) ? .front : .back
        let bridge = IOSCameraCaptureBridge(
            initialPosition: initialPosition,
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
/// 承载 `AVCaptureVideoPreviewLayer` 的轻量 UIView（自动铺满并保持取景比例）。
@MainActor
final class RealtimeCameraPreviewUIView: UIView {
    override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }

    var previewLayer: AVCaptureVideoPreviewLayer {
        layer as! AVCaptureVideoPreviewLayer
    }

    override init(frame: CGRect) {
        super.init(frame: frame)
        previewLayer.videoGravity = .resizeAspectFill
        backgroundColor = .black
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        previewLayer.videoGravity = .resizeAspectFill
        backgroundColor = .black
    }
}

/// 供 `RealtimeVoiceView` 嵌入的实时相机取景框：
/// 自动绑定 `AVCaptureSession` 与 `AVCaptureDevice.RotationCoordinator`，
/// 在 `466×678`、`951×669` 与 `669×951` 任意 90° 旋转下保持正向水平取景。
struct RealtimeCameraPreviewView: UIViewRepresentable {
    @ObservedObject var capturer: RealtimeVideoCapturer

    func makeUIView(context: Context) -> RealtimeCameraPreviewUIView {
        let view = RealtimeCameraPreviewUIView()
        view.previewLayer.session = capturer.captureSessionForPreview
        capturer.attachPreviewLayer(view.previewLayer)
        return view
    }

    func updateUIView(_ uiView: RealtimeCameraPreviewUIView, context: Context) {
        if uiView.previewLayer.session !== capturer.captureSessionForPreview {
            uiView.previewLayer.session = capturer.captureSessionForPreview
        }
        capturer.attachPreviewLayer(uiView.previewLayer)
    }

    static func dismantleUIView(_ uiView: RealtimeCameraPreviewUIView, coordinator: ()) {
        uiView.previewLayer.session = nil
    }
}

/// iOS 摄像头低帧率采帧桥接（运行在独立串行队列，接入 `AVCaptureDevice.RotationCoordinator`
/// 实时校准竖屏/横屏/支架态视频帧方向，并支持前后摄无缝切换与前置镜像）。
private final class IOSCameraCaptureBridge: NSObject, AVCaptureVideoDataOutputSampleBufferDelegate, @unchecked Sendable {
    private let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "kown.realtime.video.capture")
    private let ciContext = CIContext()
    private let maxDimension: Int
    private let jpegQuality: CGFloat
    private var throttle: RealtimeFrameThrottle
    private let onFrame: @Sendable (Data) -> Void
    private let onFailure: @Sendable (String) -> Void

    private var videoOutput: AVCaptureVideoDataOutput?
    private var currentInput: AVCaptureDeviceInput?
    private var currentDevice: AVCaptureDevice?
    private weak var attachedPreviewLayer: AVCaptureVideoPreviewLayer?
    private var rotationCoordinator: AVCaptureDevice.RotationCoordinator?
    private var captureRotationObservation: NSKeyValueObservation?
    private var previewRotationObservation: NSKeyValueObservation?
    private(set) var cameraPosition: AVCaptureDevice.Position

    var captureSession: AVCaptureSession { session }

    init(initialPosition: AVCaptureDevice.Position = .back,
         maxDimension: Int,
         minInterval: TimeInterval,
         jpegQuality: CGFloat,
         onFrame: @escaping @Sendable (Data) -> Void,
         onFailure: @escaping @Sendable (String) -> Void) {
        self.cameraPosition = initialPosition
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
        DispatchQueue.main.async { [weak self] in
            self?.clearRotationCoordinator()
            self?.attachedPreviewLayer = nil
        }
        queue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    @MainActor
    func attachPreviewLayer(_ previewLayer: AVCaptureVideoPreviewLayer?) {
        guard attachedPreviewLayer !== previewLayer else { return }
        attachedPreviewLayer = previewLayer
        if let device = currentDevice {
            bindRotationCoordinatorOnMain(for: device, previewLayer: previewLayer)
        }
    }

    func switchPosition(to targetPosition: AVCaptureDevice.Position) {
        queue.async { [weak self] in
            guard let self else { return }
            self.cameraPosition = targetPosition
            guard self.videoOutput != nil else { return }
            guard let newDevice = Self.resolveCamera(position: targetPosition),
                  let newInput = try? AVCaptureDeviceInput(device: newDevice) else {
                self.onFailure("无法切换至\(targetPosition == .front ? "前置" : "后置")摄像头。")
                return
            }

            self.session.beginConfiguration()
            if let existing = self.currentInput {
                self.session.removeInput(existing)
            }
            if self.session.canAddInput(newInput) {
                self.session.addInput(newInput)
                self.currentInput = newInput
                self.currentDevice = newDevice
            } else if let existing = self.currentInput, self.session.canAddInput(existing) {
                self.session.addInput(existing)
            }
            self.session.commitConfiguration()

            let resolvedDevice = self.currentDevice
            DispatchQueue.main.async { [weak self] in
                guard let self, let device = resolvedDevice else { return }
                self.bindRotationCoordinatorOnMain(for: device, previewLayer: self.attachedPreviewLayer)
            }
        }
    }

    private static func resolveCamera(position: AVCaptureDevice.Position) -> AVCaptureDevice? {
        AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: position)
            ?? AVCaptureDevice.default(for: .video)
    }

    private func configureAndRun() {
        queue.async { [weak self] in
            guard let self else { return }
            self.session.beginConfiguration()
            self.session.sessionPreset = .medium
            guard let device = Self.resolveCamera(position: self.cameraPosition),
                  let input = try? AVCaptureDeviceInput(device: device),
                  self.session.canAddInput(input) else {
                self.session.commitConfiguration()
                self.onFailure("当前设备无可用摄像头。")
                return
            }
            self.session.addInput(input)
            self.currentInput = input
            self.currentDevice = device

            let output = AVCaptureVideoDataOutput()
            output.alwaysDiscardsLateVideoFrames = true
            output.setSampleBufferDelegate(self, queue: self.queue)
            guard self.session.canAddOutput(output) else {
                self.session.commitConfiguration()
                self.onFailure("无法创建视频帧输出通道。")
                return
            }
            self.session.addOutput(output)
            self.videoOutput = output
            self.session.commitConfiguration()

            DispatchQueue.main.async { [weak self] in
                guard let self else { return }
                self.bindRotationCoordinatorOnMain(for: device, previewLayer: self.attachedPreviewLayer)
            }
            self.session.startRunning()
        }
    }

    private func clearRotationCoordinator() {
        captureRotationObservation?.invalidate()
        captureRotationObservation = nil
        previewRotationObservation?.invalidate()
        previewRotationObservation = nil
        rotationCoordinator = nil
    }

    private func bindRotationCoordinatorOnMain(
        for device: AVCaptureDevice,
        previewLayer: AVCaptureVideoPreviewLayer?
    ) {
        clearRotationCoordinator()
        let coordinator = AVCaptureDevice.RotationCoordinator(device: device, previewLayer: previewLayer)
        self.rotationCoordinator = coordinator

        let initialCaptureAngle = coordinator.videoRotationAngleForHorizonLevelCapture
        queue.async { [weak self] in
            self?.applyCaptureRotationAngle(initialCaptureAngle)
        }
        applyPreviewRotationAngleOnMain(coordinator.videoRotationAngleForHorizonLevelPreview)

        captureRotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelCapture,
            options: [.new]
        ) { [weak self] _, change in
            guard let self, let angle = change.newValue else { return }
            self.queue.async {
                self.applyCaptureRotationAngle(angle)
            }
        }

        previewRotationObservation = coordinator.observe(
            \.videoRotationAngleForHorizonLevelPreview,
            options: [.new]
        ) { [weak self] _, change in
            guard let self, let angle = change.newValue else { return }
            DispatchQueue.main.async {
                self.applyPreviewRotationAngleOnMain(angle)
            }
        }
    }

    private func applyCaptureRotationAngle(_ angle: CGFloat) {
        guard let conn = videoOutput?.connection(with: .video),
              conn.isVideoRotationAngleSupported(angle) else { return }
        conn.videoRotationAngle = angle
        if conn.isVideoMirroringSupported {
            conn.isVideoMirrored = (cameraPosition == .front)
        }
    }

    private func applyPreviewRotationAngleOnMain(_ angle: CGFloat) {
        guard let conn = attachedPreviewLayer?.connection,
              conn.isVideoRotationAngleSupported(angle) else { return }
        conn.videoRotationAngle = angle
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
