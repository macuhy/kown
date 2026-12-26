import SwiftUI
#if os(iOS) && canImport(AVFoundation)
@preconcurrency import AVFoundation
import UIKit
#endif

/// 跨设备离线加密同步 API Key 弹窗（60 秒 AES-256-GCM 配对码 / 二维码）。
/// 全程不经 iCloud 或第三方服务器，仅在本机解密并写入当前 secret store。
struct DevicePairingSheetView: View {
    @Bindable var viewModel: AppViewModel
    @Environment(\.dismiss) private var dismiss

    enum Tab: String, CaseIterable, Identifiable {
        case send = "发送密钥"
        case receive = "扫码/粘贴导入"
        var id: String { rawValue }
    }

    @State private var selectedTab: Tab = .send

    // 发送端状态
    @State private var requirePasscode = false
    @State private var activeBundle: DevicePairingSyncService.PairingBundle?
    @State private var qrImage: CGImage?
    @State private var sendError: String?
    @State private var copiedFeedback = false

    // 接收端状态
    @State private var pastedCode = ""
    @State private var inputPasscode = ""
    @State private var overwriteExisting = true
    @State private var importReport: DevicePairingSyncService.ImportReport?
    @State private var importError: String?
    #if os(iOS) && canImport(AVFoundation)
    @State private var showQRScanner = false
    #endif

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    headerBanner

                    Picker("同步方向", selection: $selectedTab) {
                        ForEach(Tab.allCases) { tab in
                            Text(tab.rawValue).tag(tab)
                        }
                    }
                    .pickerStyle(.segmented)

                    if selectedTab == .send {
                        sendSection
                    } else {
                        receiveSection
                    }
                }
                .padding(20)
            }
            .kownSocialScrollKeyboardDismiss()
            .navigationTitle("跨设备加密同步密钥")
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("关闭") { dismiss() }
                        .keyboardShortcut(.cancelAction)
                        .accessibilityLabel("关闭跨设备加密同步密钥")
                }
            }
        }
        #if os(macOS)
        .frame(minWidth: 480, idealWidth: 540, minHeight: 540, idealHeight: 600)
        #endif
        #if os(iOS) && canImport(AVFoundation)
        .sheet(isPresented: $showQRScanner) {
            PairingQRScannerSheet { scanned in
                pastedCode = scanned
                importError = nil
                importReport = nil
                showQRScanner = false
            }
        }
        #endif
    }

    private var headerBanner: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: "qrcode.viewfinder")
                .font(.title2.weight(.bold))
                .foregroundStyle(.white)
                .frame(width: 42, height: 42)
                .background(Color.teal.gradient, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 4) {
                Text("端到端离线密钥接力")
                    .font(.headline)
                Text("使用 AES-256-GCM 与一次性随机密钥将本机所有 API Key 打包成 60 秒有效的离线二维码/配对串，全程零明文上云。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    // MARK: - 发送端

    @ViewBuilder
    private var generatePairingButtons: some View {
        Button {
            generatePairingCode()
        } label: {
            Label(activeBundle == nil ? "生成 60 秒加密二维码" : "重新生成配对码",
                  systemImage: "lock.rotation")
                .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
        }
        .buttonStyle(.borderedProminent)
        .accessibilityLabel(activeBundle == nil ? "生成 60 秒加密二维码" : "重新生成加密配对码")

        if let bundle = activeBundle, !bundle.isExpired() {
            Button {
                Platform.copyText(bundle.pairingString)
                copiedFeedback = true
            } label: {
                Label(copiedFeedback ? "已复制配对串" : "复制加密配对串",
                      systemImage: copiedFeedback ? "checkmark" : "doc.on.doc")
                    .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
            }
            .buttonStyle(.bordered)
            .accessibilityLabel("复制加密配对串")
        }
    }

    private var sendSection: some View {
        VStack(alignment: .leading, spacing: 14) {
            Toggle("叠加 6 位口令双重保护", isOn: $requirePasscode)
                .font(.subheadline)
                .onChange(of: requirePasscode) { _, _ in
                    invalidateActiveBundle()
                }

            Text(requirePasscode
                 ? "接收端扫码或粘贴后，还需输入下方 6 位数字口令才能经 HKDF-SHA256 解密。"
                 : "一次性 256-bit 随机密钥随二维码本地直传，60 秒后自动失效。")
                .font(.caption)
                .foregroundStyle(.secondary)

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) {
                    generatePairingButtons
                }
                VStack(alignment: .leading, spacing: 8) {
                    generatePairingButtons
                }
            }

            if let sendError {
                Label(sendError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            if let bundle = activeBundle {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    let remaining = bundle.remainingSeconds(at: context.date)
                    let expired = remaining == 0

                    VStack(spacing: 14) {
                        HStack {
                            Label(
                                expired ? "配对码已过期，请重新生成" : "剩余有效时间：\(remaining) 秒",
                                systemImage: expired ? "clock.badge.exclamationmark" : "timer"
                            )
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(expired ? .orange : (remaining <= 15 ? .orange : .teal))
                            Spacer()
                            Text("含 \(bundle.keyCount) 个密钥")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(.secondary)
                        }

                        if !expired, let qrImage {
                            Image(decorative: qrImage, scale: 1.0)
                                .interpolation(.none)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 220, height: 220)
                                .padding(14)
                                .background(Color.white, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .shadow(color: .black.opacity(0.08), radius: 8, y: 3)
                        } else if expired {
                            VStack(spacing: 8) {
                                Image(systemName: "lock.slash")
                                    .font(.largeTitle)
                                    .foregroundStyle(.secondary)
                                Text("为保护凭据安全，超时配对码已自动隐藏")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity)
                            .frame(height: 160)
                            .background(Color.platformControlBackground.opacity(0.6),
                                        in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                        }

                        if !expired, let pin = bundle.passcode {
                            VStack(spacing: 4) {
                                Text("6 位配对口令")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                Text(pin)
                                    .font(.system(.title, design: .monospaced).weight(.bold))
                                    .tracking(6)
                                    .foregroundStyle(.teal)
                            }
                            .padding(.vertical, 8)
                            .padding(.horizontal, 18)
                            .background(Color.teal.opacity(0.10), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
        }
    }

    // MARK: - 接收端

    private var receiveSection: some View {
        let needsPIN = DevicePairingSyncService.requiresPasscode(for: pastedCode)

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                #if os(iOS) && canImport(AVFoundation)
                Button {
                    showQRScanner = true
                } label: {
                    Label("扫描二维码", systemImage: "qrcode.viewfinder")
                }
                .buttonStyle(.borderedProminent)
                #endif

                Button {
                    pasteFromClipboard()
                } label: {
                    Label("从剪贴板粘贴", systemImage: "doc.on.clipboard")
                        .frame(minHeight: iPhoneDuoChromeMetrics.findControlButtonSide)
                }
                .buttonStyle(.bordered)
                .accessibilityLabel("从剪贴板粘贴加密配对串")
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("加密配对串（\(DevicePairingSyncService.schemePrefix)…）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextEditor(text: $pastedCode)
                    .font(.system(.caption, design: .monospaced))
                    .frame(minHeight: 88, maxHeight: 130)
                    .padding(8)
                    .background(Color.platformTextBackground, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .kownEraseToAnyView()
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.12), lineWidth: 1)
                    }
                    .kownSocialTextEditorKeyboardAccessory()
            }

            if needsPIN || !inputPasscode.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("6 位配对口令")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("输入发送端显示的 6 位数字", text: $inputPasscode)
                        .font(.system(.body, design: .monospaced))
                        .textFieldStyle(.roundedBorder)
                }
            }

            Toggle("覆盖本机已存在的同名密钥", isOn: $overwriteExisting)
                .font(.subheadline)

            Button {
                performImport()
            } label: {
                Label("本地解密并一键导入全部密钥", systemImage: "key.horizontal.fill")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .disabled(pastedCode.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)

            if let importError {
                Label(importError, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let report = importReport {
                VStack(alignment: .leading, spacing: 6) {
                    Label("成功导入 \(report.importedCount) 个密钥（来源：\(report.sourceDevice)）",
                          systemImage: "checkmark.circle.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.green)
                    if report.skippedCount > 0 {
                        Text("已跳过 \(report.skippedCount) 个本机已有或空白项。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !report.labels.isEmpty {
                        Text("已更新：" + report.labels.joined(separator: "、"))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.green.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
        }
    }

    // MARK: - Actions

    private func invalidateActiveBundle() {
        activeBundle = nil
        qrImage = nil
        sendError = nil
        copiedFeedback = false
    }

    private func generatePairingCode() {
        sendError = nil
        copiedFeedback = false
        let pin = requirePasscode ? DevicePairingSyncService.generateSixDigitPasscode() : nil
        do {
            let bundle = try DevicePairingSyncService.createLocalPairingBundle(
                providers: viewModel.providers,
                passcode: pin
            )
            activeBundle = bundle
            #if canImport(CoreImage) && canImport(CoreGraphics)
            qrImage = DevicePairingSyncService.makeQRCodeImage(from: bundle.pairingString)
            #endif
        } catch {
            activeBundle = nil
            qrImage = nil
            sendError = error.localizedDescription
        }
    }

    private func pasteFromClipboard() {
        #if os(macOS)
        if let str = NSPasteboard.general.string(forType: .string) {
            pastedCode = str
        }
        #else
        if let str = UIPasteboard.general.string {
            pastedCode = str
        }
        #endif
        importError = nil
        importReport = nil
    }

    private func performImport() {
        importError = nil
        importReport = nil
        do {
            let payload = try DevicePairingSyncService.decryptPairingString(
                pastedCode,
                passcode: inputPasscode.isEmpty ? nil : inputPasscode
            )
            let report = try DevicePairingSyncService.importPayload(
                payload,
                overwriteExisting: overwriteExisting
            )
            importReport = report
            pastedCode = ""
            inputPasscode = ""
            KeychainStore.reload()
            viewModel.refreshSecretStoreStatus()
            viewModel.refreshHasWebSearchKey()
            viewModel.refreshGitHubConnected()
        } catch {
            importError = error.localizedDescription
        }
    }
}

// MARK: - iOS 二维码扫码器

#if os(iOS) && canImport(AVFoundation)
private struct PairingQRScannerSheet: View {
    let onDetected: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var cameraError: String?

    var body: some View {
        NavigationStack {
            ZStack {
                if let cameraError {
                    VStack(spacing: 12) {
                        Image(systemName: "camera.fill")
                            .font(.largeTitle)
                            .foregroundStyle(.secondary)
                        Text(cameraError)
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 24)
                    }
                } else {
                    QRScannerCameraView(
                        onCode: onDetected,
                        onError: { cameraError = $0 }
                    )
                    .ignoresSafeArea()
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Color.teal, lineWidth: 3)
                        .frame(width: 240, height: 240)
                }
            }
            .navigationTitle("扫描配对二维码")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
            }
        }
    }
}

private struct QRScannerCameraView: UIViewControllerRepresentable {
    let onCode: (String) -> Void
    let onError: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let vc = ScannerController()
        vc.onCode = onCode
        vc.onError = onError
        return vc
    }

    func updateUIViewController(_ uiViewController: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var onCode: ((String) -> Void)?
        var onError: ((String) -> Void)?

        private let session = AVCaptureSession()
        private var previewLayer: AVCaptureVideoPreviewLayer?
        private var didEmit = false

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            configureCapture()
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            previewLayer?.frame = view.bounds
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            if session.isRunning {
                session.stopRunning()
            }
        }

        private func configureCapture() {
            guard let device = AVCaptureDevice.default(for: .video),
                  let input = try? AVCaptureDeviceInput(device: device),
                  session.canAddInput(input) else {
                onError?("当前设备无可用相机，请返回使用「粘贴配对串」导入。")
                return
            }
            session.addInput(input)

            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else {
                onError?("无法启动二维码识别输出，请改用粘贴配对串导入。")
                return
            }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: DispatchQueue.main)
            output.metadataObjectTypes = [.qr]

            let layer = AVCaptureVideoPreviewLayer(session: session)
            layer.videoGravity = .resizeAspectFill
            layer.frame = view.bounds
            view.layer.addSublayer(layer)
            previewLayer = layer

            let sessionBox = UncheckedCaptureSessionBox(session: session)
            DispatchQueue.global(qos: .userInitiated).async {
                sessionBox.session.startRunning()
            }
        }

        private struct UncheckedCaptureSessionBox: @unchecked Sendable {
            let session: AVCaptureSession
        }

        nonisolated func metadataOutput(
            _ output: AVCaptureMetadataOutput,
            didOutput metadataObjects: [AVMetadataObject],
            from connection: AVCaptureConnection
        ) {
            guard let object = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
                  let value = object.stringValue, !value.isEmpty else { return }
            Task { @MainActor [weak self] in
                guard let self, !self.didEmit else { return }
                self.didEmit = true
                self.session.stopRunning()
                self.onCode?(value)
            }
        }
    }
}
#endif
