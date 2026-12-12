import AVFoundation
import SwiftUI
import UIKit

/// «افتح قفل الحظر»: scan the «رمز QR» lock's code (printed and stuck far away) and send it to the paired
/// Mac over Wi-Fi. The Mac opens that block for 15 minutes.
struct UnlockScanView: View {
    @Environment(MacSync.self) private var sync
    @Environment(\.dismiss) private var dismiss
    @State private var camera = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var busy = false
    @State private var result: MacLink.UnlockOutcome?
    @State private var wrongCode = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text("امسح رمز QR الذي طبعته من وقتي على الماك (القفل «رمز QR في غرفة أخرى»). يجب أن يكون الجهازان على شبكة Wi-Fi نفسها.")
                        .foregroundStyle(.secondary)
                }
                if let result { Section { feedback(result) } }
                if result == nil || !isSuccess {
                    Section("امسح رمز QR") {
                        if camera == .denied || camera == .restricted {
                            Text("اسمح لوقتي باستخدام الكاميرا من الإعدادات.").foregroundStyle(.secondary)
                        } else {
                            QRScanner { text in
                                guard !busy else { return }
                                guard let token = LANWire.parseUnlockQR(text) else { wrongCode = true; return }
                                wrongCode = false
                                send(token)
                            }
                            .frame(height: 280)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .listRowInsets(EdgeInsets())
                        }
                    }
                }
                if busy { Section { HStack { ProgressView(); Text("جارٍ الاتصال بالماك…") } } }
                if wrongCode { Section { Text("هذا الرمز ليس رمز قفل من وقتي.").foregroundStyle(.orange) } }
            }
            .navigationTitle("افتح قفل الحظر")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button(isSuccess ? "تم" : "إلغاء") { dismiss() } } }
            .task {
                if camera == .notDetermined {
                    _ = await AVCaptureDevice.requestAccess(for: .video)
                    camera = AVCaptureDevice.authorizationStatus(for: .video)
                }
            }
        }
    }

    private var isSuccess: Bool { if case .unlocked = result { return true }; return false }

    private func send(_ token: String) {
        busy = true
        Task { @MainActor in
            let r = await sync.link.unlock(token: token)
            result = r
            busy = false
            UINotificationFeedbackGenerator().notificationOccurred(r == .unknown || r == .notReachable || r == .notPaired ? .error : .success)
        }
    }

    @ViewBuilder private func feedback(_ r: MacLink.UnlockOutcome) -> some View {
        switch r {
        case .unlocked(let name):
            Label("فُتح قفل «\(name)» على الماك. لديك 15 دقيقة لتعديله أو إيقافه.", systemImage: "lock.open.fill").foregroundStyle(.green)
        case .notLocked(let name):
            Label("«\(name)» ليس مقفلًا الآن على الماك.", systemImage: "checkmark.circle").foregroundStyle(.secondary)
        case .unknown:
            Label("لم يتعرّف الماك على هذا الرمز. ربما أنشأت رمزًا جديدًا بعده.", systemImage: "xmark.octagon").foregroundStyle(.orange)
        case .notReachable:
            Label("الماك غير متاح على هذه الشبكة. تأكد أن وقتي مفتوح عليه، ثم امسح مرة أخرى.", systemImage: "wifi.exclamationmark").foregroundStyle(.orange)
        case .notPaired:
            Label("هذا الآيفون غير مربوط بالماك. اربطه من «من الماك» أولًا.", systemImage: "iphone.slash").foregroundStyle(.orange)
        }
    }
}
