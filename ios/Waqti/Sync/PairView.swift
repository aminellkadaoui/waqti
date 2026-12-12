import AVFoundation
import SwiftUI
import UIKit

/// «اربط عبر Wi-Fi»: scan the QR code shown on the Mac, or type its 6-digit code.
struct PairView: View {
    @Environment(MacSync.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @State private var code = ""
    @State private var error: String?
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var scanned = false
    let onPaired: () -> Void

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("في وقتي على الماك: الإعدادات › المزامنة مع الآيفون › «ربط آيفون». يجب أن يكون الجهازان على شبكة Wi-Fi نفسها.")
                        .foregroundStyle(.secondary)
                }
                Section("امسح رمز QR") {
                    if camera == .denied || camera == .restricted {
                        Text("اسمح لوقتي باستخدام الكاميرا من الإعدادات، أو اكتب الرقم.").foregroundStyle(.secondary)
                    } else {
                        QRScanner { text in
                            guard !scanned, !sync.link.busy else { return }
                            guard let p = LANWire.parsePairing(text) else { error = String(localized: "هذا الرمز ليس رمز ربط وقتي."); return }
                            scanned = true
                            pair(p.code, p)
                        }
                        .frame(height: 260)
                        .clipShape(RoundedRectangle(cornerRadius: 12))
                        .listRowInsets(EdgeInsets())
                    }
                }
                Section("أو اكتب الرقم") {
                    TextField(String("123456"), text: $code)
                        .keyboardType(.numberPad).textContentType(.oneTimeCode)
                        .font(.system(.title2, design: .monospaced))
                        .environment(\.layoutDirection, .leftToRight)
                        .onChange(of: code) { code = String(code.filter(\.isNumber).prefix(6)) }
                    Button("اربط") { pair(code, nil) }
                        .disabled(!LANWire.isCode(code) || sync.link.busy)
                }
                if sync.link.busy {
                    Section { HStack { ProgressView(); Text("جارٍ البحث عن الماك…") } }
                }
                if let error { Section { Text(error).foregroundStyle(.orange) } }
            }
            .navigationTitle("اربط عبر Wi-Fi")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } } }
            .task {
                if camera == .notDetermined {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    camera = AVCaptureDevice.authorizationStatus(for: .video)
                }
            }
        }
    }

    private func pair(_ code: String, _ qr: LANWire.Pairing?) {
        error = nil
        Task { @MainActor in
            switch await sync.link.pair(code: code, qr: qr) {
            case nil:
                onPaired()
                dismiss()
            case .wrongCode?:
                error = String(localized: "الرقم غير صحيح أو انتهت صلاحيته. افتح «ربط آيفون» على الماك من جديد.")
            default:
                error = String(localized: "لم يُعثر على الماك. تأكد أن الجهازين على شبكة Wi-Fi نفسها وأن «ربط آيفون» مفتوح على الماك.")
            }
            scanned = false
        }
    }
}

/// Camera preview that reports QR codes (AVFoundation).
struct QRScanner: UIViewControllerRepresentable {
    let found: (String) -> Void

    func makeUIViewController(context: Context) -> ScannerController {
        let vc = ScannerController()
        vc.found = found
        return vc
    }

    func updateUIViewController(_ vc: ScannerController, context: Context) {}

    final class ScannerController: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
        var found: ((String) -> Void)?
        private let session = AVCaptureSession()
        private var preview: AVCaptureVideoPreviewLayer?

        override func viewDidLoad() {
            super.viewDidLoad()
            view.backgroundColor = .black
            guard let cam = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: cam),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let out = AVCaptureMetadataOutput()
            guard session.canAddOutput(out) else { return }
            session.addOutput(out)
            out.setMetadataObjectsDelegate(self, queue: .main)
            out.metadataObjectTypes = [.qr]
            let p = AVCaptureVideoPreviewLayer(session: session)
            p.videoGravity = .resizeAspectFill
            view.layer.addSublayer(p)
            preview = p
        }

        override func viewDidLayoutSubviews() {
            super.viewDidLayoutSubviews()
            preview?.frame = view.bounds
        }

        override func viewWillAppear(_ animated: Bool) {
            super.viewWillAppear(animated)
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { if !s.isRunning { s.startRunning() } }
        }

        override func viewWillDisappear(_ animated: Bool) {
            super.viewWillDisappear(animated)
            let s = session
            DispatchQueue.global(qos: .userInitiated).async { s.stopRunning() }
        }

        func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            if let s = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue { found?(s) }
        }
    }
}
