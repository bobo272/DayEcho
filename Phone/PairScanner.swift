import Foundation
#if os(iOS)
import SwiftUI
import AVFoundation
import VisionKit

struct PairScanner: View {
    let onScan: (Pairing) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @Environment(\.openURL) private var openURL
    @State private var mode = Mode.checking
    private enum Mode { case checking, scanning, denied, unavailable, invalid, closed }

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if mode == .scanning && phase == .active {
                    Text("对准自己 Mac 上的拾声配对码，扫描后请核对证书指纹。")
                        .font(.subheadline).multilineTextAlignment(.center)
                    QRReader { value in
                        guard mode == .scanning, phase == .active else { return }
                        guard let value else { mode = .unavailable; return }
                        guard let pairing = Pairing.scanned(value) else { mode = .invalid; return }
                        mode = .closed
                        onScan(pairing)
                        dismiss()
                    }
                    .clipShape(.rect(cornerRadius: 24))
                    .accessibilityHidden(true)
                } else if mode == .invalid {
                    ContentUnavailableView("无法识别配对码", systemImage: "qrcode",
                                           description: Text("请使用拾声 Mac 服务生成的二维码。"))
                    Button("重新扫描") { mode = .scanning }.primaryAction()
                } else if mode == .denied || mode == .unavailable {
                    ContentUnavailableView("无法使用相机", systemImage: "camera",
                        description: Text(mode == .denied
                            ? "请在系统设置中允许拾声使用相机，或返回粘贴配对信息。"
                            : "当前设备暂时无法扫码。可在 Mac 运行 Pair.command 后粘贴配对信息。"))
                } else {
                    ProgressView("正在准备相机").frame(maxHeight: .infinity)
                }
                if mode == .denied {
                    Button("打开相机权限设置", systemImage: "gear") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { openURL(url) }
                    }
                    .primaryAction()
                }
                Button("返回手动粘贴", systemImage: "doc.on.clipboard", action: close)
                    .buttonStyle(.glass).controlSize(.large)
            }
            .padding()
            .navigationTitle("扫描配对码").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", systemImage: "xmark", action: close)
                }
            }
        }
        .task(id: phase) {
            guard phase == .active, mode != .invalid, mode != .closed else { return }
            guard DataScannerViewController.isSupported else { mode = .unavailable; return }
            if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined {
                _ = await AVCaptureDevice.requestAccess(for: .video)
            }
            guard !Task.isCancelled, mode != .closed else { return }
            guard AVCaptureDevice.authorizationStatus(for: .video) == .authorized else { mode = .denied; return }
            mode = DataScannerViewController.isAvailable ? .scanning : .unavailable
        }
    }

    private func close() {
        mode = .closed
        dismiss()
    }
}

private struct QRReader: UIViewControllerRepresentable {
    let receive: (String?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(receive) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let scanner = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                isHighFrameRateTrackingEnabled: false)
        scanner.delegate = context.coordinator
        Task { @MainActor [weak scanner] in
            guard let scanner, let delegate = scanner.delegate as? Coordinator else { return }
            do { try scanner.startScanning() }
            catch { delegate.finish(scanner, nil) }
        }
        return scanner
    }

    func updateUIViewController(_ scanner: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ scanner: DataScannerViewController, coordinator: Coordinator) {
        scanner.delegate = nil
        scanner.stopScanning()
    }

    @MainActor final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        private let receive: (String?) -> Void
        init(_ receive: @escaping (String?) -> Void) { self.receive = receive }

        func finish(_ scanner: DataScannerViewController, _ value: String?) {
            guard scanner.delegate === self else { return }
            scanner.delegate = nil
            scanner.stopScanning()
            receive(value)
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd added: [RecognizedItem],
                         allItems: [RecognizedItem]) {
            guard case let .barcode(code)? = added.first else { return }
            finish(scanner, code.payloadStringValue ?? "")
        }

        func dataScanner(_ scanner: DataScannerViewController,
                         becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            finish(scanner, nil)
        }
    }
}
#endif
