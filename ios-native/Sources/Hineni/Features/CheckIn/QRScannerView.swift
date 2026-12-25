#if canImport(SwiftUI) && canImport(AVFoundation) && canImport(UIKit)
import AppLanguage
import SwiftUI
@preconcurrency import AVFoundation
import UIKit

struct QRScannerContainerView: View {
    let isPaused: Bool
    let onScan: (String) -> Void

    @State private var torchOn = false
    @State private var cameraAuthorized = AVCaptureDevice.authorizationStatus(for: .video) == .authorized
    @State private var permissionDenied = AVCaptureDevice.authorizationStatus(for: .video) == .denied

    var body: some View {
        ZStack {
            if cameraAuthorized {
                QRScannerRepresentable(isPaused: isPaused, torchOn: torchOn, onScan: onScan)
                scannerOverlay
            } else if permissionDenied {
                VStack(spacing: 12) {
                    Image(systemName: "camera.fill")
                        .font(.largeTitle)
                        .foregroundStyle(HineniTheme.warning)
                    Text(tr("Camera Permission Needed"))
                        .font(.headline)
                    Text(tr("Allow camera access in Settings to scan the event QR code."))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                        .multilineTextAlignment(.center)
                    Button(tr("Open Settings")) {
                        if let url = URL(string: UIApplication.openSettingsURLString) {
                            UIApplication.shared.open(url)
                        }
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(HineniTheme.brandPink)
                }
                .padding()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(HineniTheme.secondarySurface)
            } else {
                VStack(spacing: 10) {
                    ProgressView().tint(HineniTheme.brandPink)
                    Text(tr("Requesting camera access…"))
                        .font(.caption)
                        .foregroundStyle(HineniTheme.mutedForeground)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(HineniTheme.secondarySurface)
            }
        }
        .task {
            let status = AVCaptureDevice.authorizationStatus(for: .video)
            if status == .notDetermined {
                let granted = await AVCaptureDevice.requestAccess(for: .video)
                cameraAuthorized = granted
                permissionDenied = !granted
            } else {
                cameraAuthorized = status == .authorized
                permissionDenied = status == .denied || status == .restricted
            }
        }
    }

    private var scannerOverlay: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .stroke(HineniTheme.brandPink, lineWidth: 3)
                .frame(width: 210, height: 210)
            VStack {
                HStack {
                    Spacer()
                    Button {
                        torchOn.toggle()
                    } label: {
                        Image(systemName: torchOn ? "flashlight.on.fill" : "flashlight.off.fill")
                            .padding(10)
                            .background(.black.opacity(0.6))
                            .foregroundStyle(.white)
                            .clipShape(Circle())
                    }
                    .padding(12)
                }
                Spacer()
                if isPaused {
                    Text(tr("Verifying QR…"))
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(.black.opacity(0.75))
                        .foregroundStyle(.white)
                        .clipShape(Capsule())
                        .padding(.bottom, 12)
                }
            }
        }
    }
}

struct QRScannerRepresentable: UIViewControllerRepresentable {
    let isPaused: Bool
    let torchOn: Bool
    let onScan: (String) -> Void

    func makeUIViewController(context: Context) -> QRScannerViewController {
        let vc = QRScannerViewController()
        vc.onScan = onScan
        return vc
    }

    func updateUIViewController(_ uiViewController: QRScannerViewController, context: Context) {
        uiViewController.onScan = onScan
        uiViewController.isPaused = isPaused
        uiViewController.setTorch(torchOn)
    }
}

final class QRScannerViewController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    var onScan: ((String) -> Void)?
    var isPaused = false

    private nonisolated(unsafe) let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: "com.firstlovecenter.hineni.qr.session", qos: .userInitiated)
    private let metadataQueue = DispatchQueue(label: "com.firstlovecenter.hineni.qr.metadata", qos: .userInitiated)
    private nonisolated(unsafe) var isSessionConfigured = false
    private var desiredTorchOn = false
    private var previewLayer: AVCaptureVideoPreviewLayer?
    private var lastValue: String?
    private var lastScanTime: Date = .distantPast

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black

        let preview = AVCaptureVideoPreviewLayer(session: session)
        preview.videoGravity = .resizeAspectFill
        preview.frame = view.bounds
        view.layer.addSublayer(preview)
        previewLayer = preview

        sessionQueue.async { [weak self] in
            self?.configureSessionIfNeeded()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        previewLayer?.frame = view.bounds
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        sessionQueue.async { [weak self] in
            guard let self else { return }
            self.configureSessionIfNeeded()
            if !self.session.isRunning {
                self.session.startRunning()
            }
        }
    }

    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        sessionQueue.async { [weak self] in
            guard let self else { return }
            if self.session.isRunning {
                self.session.stopRunning()
            }
        }
    }

    func setTorch(_ on: Bool) {
        guard on != desiredTorchOn else { return }
        desiredTorchOn = on
        let target: AVCaptureDevice.TorchMode = on ? .on : .off
        sessionQueue.async {
            guard let device = AVCaptureDevice.default(for: .video),
                  device.hasTorch,
                  device.torchMode != target
            else { return }
            try? device.lockForConfiguration()
            device.torchMode = target
            device.unlockForConfiguration()
        }
    }

    nonisolated private func configureSessionIfNeeded() {
        guard !isSessionConfigured else { return }
        guard let device = AVCaptureDevice.default(for: .video),
              let input = try? AVCaptureDeviceInput(device: device)
        else { return }

        session.beginConfiguration()
        defer { session.commitConfiguration() }

        if session.canSetSessionPreset(.hd1280x720) {
            session.sessionPreset = .hd1280x720
        } else if session.canSetSessionPreset(.high) {
            session.sessionPreset = .high
        }

        if (try? device.lockForConfiguration()) != nil {
            if device.isFocusModeSupported(.continuousAutoFocus) {
                device.focusMode = .continuousAutoFocus
            }
            if device.isAutoFocusRangeRestrictionSupported {
                device.autoFocusRangeRestriction = .none
            }
            if device.isSmoothAutoFocusSupported {
                device.isSmoothAutoFocusEnabled = false
            }
            if device.isExposureModeSupported(.continuousAutoExposure) {
                device.exposureMode = .continuousAutoExposure
            }
            device.isSubjectAreaChangeMonitoringEnabled = true
            device.unlockForConfiguration()
        }

        guard session.canAddInput(input) else { return }
        session.addInput(input)

        let output = AVCaptureMetadataOutput()
        guard session.canAddOutput(output) else { return }
        session.addOutput(output)
        output.setMetadataObjectsDelegate(self, queue: metadataQueue)
        if output.availableMetadataObjectTypes.contains(.qr) {
            output.metadataObjectTypes = [.qr]
        }

        isSessionConfigured = true
    }

    nonisolated func metadataOutput(
        _ output: AVCaptureMetadataOutput,
        didOutput metadataObjects: [AVMetadataObject],
        from connection: AVCaptureConnection
    ) {
        guard let obj = metadataObjects.first as? AVMetadataMachineReadableCodeObject,
              let value = obj.stringValue,
              !value.isEmpty
        else { return }

        Task { @MainActor [weak self] in
            self?.handleScannedValue(value)
        }
    }

    private func handleScannedValue(_ value: String) {
        guard !isPaused else { return }
        let now = Date()
        if value == lastValue && now.timeIntervalSince(lastScanTime) < 2.0 {
            return
        }
        lastValue = value
        lastScanTime = now
        onScan?(value)
    }
}
#elseif canImport(SwiftUI)
import SwiftUI

struct QRScannerContainerView: View {
    let isPaused: Bool
    let onScan: (String) -> Void

    var body: some View {
        EmptyStateView(icon: "qrcode.viewfinder", title: "Camera Unavailable", message: "QR scanning requires an iOS device camera.")
    }
}
#endif
