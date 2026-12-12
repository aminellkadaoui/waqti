import SwiftUI
import UIKit
import UniformTypeIdentifiers

/// «من الماك»: today's time on the Mac and the sync folder.
struct MacView: View {
    @Environment(MacSync.self) private var sync
    @Environment(TaskStore.self) private var tasks
    @Environment(FocusStore.self) private var focus
    @Environment(PrayerLogStore.self) private var log
    @Environment(PrayerStore.self) private var prayers
    @State private var picking = false
    @State private var pairing = false
    @State private var message: String?
    @State private var unlocking = false

    var body: some View {
        NavigationStack {
            List {
                if sync.isConnected { linked } else { setup }
            }
            .navigationTitle("من الماك")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
                if sync.isConnected {
                    ToolbarItem(placement: .primaryAction) {
                        Button { Task { await runSync() } } label: { Label("زامن الآن", systemImage: "arrow.triangle.2.circlepath") }
                            .disabled(sync.busy || sync.link.busy)
                    }
                }
            }
            .refreshable { await runSync() }
            .sheet(isPresented: $picking) {
                FolderPicker { url in
                    sync.setFolder(url)
                    Task { await runSync() }
                }
                .ignoresSafeArea()
            }
            .sheet(isPresented: $unlocking) {
                UnlockScanView().environment(\.layoutDirection, AppLanguage.direction)
            }
            .sheet(isPresented: $pairing) {
                PairView { Task { await runSync() } }
                    .environment(\.layoutDirection, AppLanguage.direction)
            }
        }
    }

    // MARK: Not linked yet

    @ViewBuilder private var setup: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "laptopcomputer.and.iphone").font(.system(size: 40)).foregroundStyle(.tint)
                Text("وقتك على الماك، على هاتفك").font(Typo.heading(22))
                Text("بدون إنترنت ولا حساب: يتصل الهاتف بوقتي على الماك مباشرة عندما يكونان على شبكة Wi-Fi نفسها. المهام والجلسات تُزامَن في الاتجاهين.")
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
        Section {
            Label("في وقتي على الماك: الإعدادات › المزامنة مع الآيفون › «ربط آيفون».", systemImage: "1.circle")
            Label("هنا: امسح رمز QR الظاهر على الماك أو اكتب الرقم.", systemImage: "2.circle")
            Button { pairing = true } label: { Label("اربط عبر Wi-Fi", systemImage: "wifi") }
                .buttonStyle(.borderedProminent)
        } header: { Text("عبر شبكة Wi-Fi") }
        folderSetup
        if let s = sync.status { Section { Text(s).foregroundStyle(.orange) } }
    }

    @ViewBuilder private var folderSetup: some View {
        Section {
            Button { picking = true } label: { Label("اختر مجلد وقتي في iCloud Drive", systemImage: "folder.badge.plus") }
        } header: { Text("أو عبر iCloud Drive") } footer: {
            Text("إذا امتلأت مساحة iCloud تتوقف هذه الطريقة، فاستخدم المزامنة عبر Wi-Fi.")
        }
    }

    // MARK: Linked

    @ViewBuilder private var linked: some View {
        Section {
            summaryCard
        } header: { Text("وقتك على الماك اليوم") }
        if let s = sync.summary, s.isToday {
            if !s.apps.isEmpty {
                Section("التطبيقات") {
                    ForEach(s.apps.prefix(8)) { a in bar(a.name, a.seconds, s.total, appColor(a.bundleID)) }
                }
            }
            if !s.sites.isEmpty {
                Section("المواقع") {
                    ForEach(s.sites.prefix(8)) { w in bar(w.domain, w.seconds, s.total, appColor(w.domain)) }
                }
            }
        }
        if sync.link.isPaired {
            Section {
                Button { unlocking = true } label: { Label("افتح قفل الحظر", systemImage: "qrcode.viewfinder") }
            } footer: { Text("امسح رمز QR الذي ألصقته بعيدًا، فيُفتح قفل الحظر على الماك.") }
        }
        if sync.link.isPaired { wifiSection } else {
            Section {
                Button { pairing = true } label: { Label("اربط عبر Wi-Fi", systemImage: "wifi") }
            } header: { Text("عبر شبكة Wi-Fi") }
        }
        if sync.isLinked { folderSection } else { folderSetup }
        if sync.hasPrayerMonths || message != nil {
            Section {
                if let message { Text(message).foregroundStyle(.secondary) }
                if sync.hasPrayerMonths {
                    Button { let n = sync.importPrayerMonths(into: prayers); Notifier.schedulePrayers(prayers)
                        message = String(localized: "تم استيراد \(n) أشهر من مواقيت الصلاة.") } label: {
                        Label("استورد مواقيت الصلاة من الماك", systemImage: "moon.stars")
                    }
                }
            }
        }
    }

    @ViewBuilder private var wifiSection: some View {
        @Bindable var link = sync.link
        Section {
            LabeledContent("الماك", value: link.macName ?? "Mac")
            LabeledContent("آخر مزامنة", value: link.lastSync.map { relativeDay($0, time: true) } ?? String(localized: "لم تتم بعد"))
            if link.busy { ProgressView() }
            if let s = link.status { Text(s).foregroundStyle(.orange) }
            if link.unreachable && link.hasPendingChanges(tasks: tasks, focus: focus) {
                Label("ستُزامَن التعديلات عندما يتصل الماك", systemImage: "clock.arrow.circlepath").foregroundStyle(.secondary)
            }
            TextField("عنوان الماك", text: $link.manualAddress, prompt: Text(verbatim: "192.168.1.20:\(LANWire.preferredPort)"))
                .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                .environment(\.layoutDirection, .leftToRight)
            Button("إلغاء الربط", role: .destructive) { Task { await link.unpair() } }
        } header: { Text("عبر شبكة Wi-Fi") } footer: {
            VStack(alignment: .leading, spacing: 6) {
                Text("تُزامَن المهام وجلسات التركيز عند فتح التطبيق وعند الخروج منه. لا يُرسل شيء إلى أي خادم.")
                Text("خارج البيت؟ ثبّت Tailscale المجاني على الجهازين بنفس الحساب، وستعمل المزامنة من أي مكان.")
            }
        }
    }

    @ViewBuilder private var folderSection: some View {
        Section {
            LabeledContent("المجلد", value: sync.folderName ?? "")
            if let d = sync.lastSync {
                LabeledContent("آخر مزامنة", value: relativeDay(d, time: true))
            }
            if sync.busy { ProgressView() }
            if let s = sync.status { Text(s).foregroundStyle(.orange) }
            Button("تغيير المجلد") { picking = true }
            Button("فصل المجلد", role: .destructive) { sync.unlink() }
        } header: { Text("أو عبر iCloud Drive") } footer: {
            Text("إذا امتلأت مساحة iCloud تتوقف هذه الطريقة، فاستخدم المزامنة عبر Wi-Fi.")
        }
    }

    @ViewBuilder private var summaryCard: some View {
        if let s = sync.summary, s.isToday {
            VStack(alignment: .leading, spacing: 4) {
                Text(durationText(s.total)).font(.system(size: 40, weight: .bold, design: .rounded)).monospacedDigit()
                Text("آخر تحديث من الماك: \(relativeDay(s.generatedAt, time: true))").font(.caption).foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        } else if let s = sync.summary {
            Text("آخر ملخص من الماك ليوم \(s.day). افتح وقتي على الماك ليحدّثه.").foregroundStyle(.secondary)
        } else {
            Text("لا يوجد ملخص بعد. اسحب للأسفل للمزامنة مع الماك.").foregroundStyle(.secondary)
        }
    }

    private func bar(_ title: String, _ seconds: Double, _ total: Double, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title).lineLimit(1)
                Spacer()
                Text(durationText(seconds)).monospacedDigit().foregroundStyle(.secondary)
            }
            GeometryReader { g in
                Capsule().fill(color).frame(width: max(4, g.size.width * (total > 0 ? seconds / total : 0)))
            }
            .frame(height: 6)
        }
    }

    @MainActor private func runSync() async {
        await sync.syncAll(tasks: tasks, focus: focus, log: log)
    }
}

/// UIDocumentPickerViewController in folder mode. The URL it returns is security scoped.
struct FolderPicker: UIViewControllerRepresentable {
    let picked: (URL) -> Void

    func makeUIViewController(context: Context) -> UIDocumentPickerViewController {
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.folder], asCopy: false)
        vc.allowsMultipleSelection = false
        vc.delegate = context.coordinator
        return vc
    }

    func updateUIViewController(_ vc: UIDocumentPickerViewController, context: Context) {}
    func makeCoordinator() -> Coordinator { Coordinator(picked) }

    final class Coordinator: NSObject, UIDocumentPickerDelegate {
        let picked: (URL) -> Void
        init(_ p: @escaping (URL) -> Void) { picked = p }
        func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
            if let u = urls.first { picked(u) }
        }
    }
}
