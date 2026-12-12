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
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                if sync.isLinked { linked } else { setup }
            }
            .navigationTitle("من الماك")
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
                if sync.isLinked {
                    ToolbarItem(placement: .primaryAction) {
                        Button { runSync() } label: { Label("زامن الآن", systemImage: "arrow.triangle.2.circlepath") }
                            .disabled(sync.busy)
                    }
                }
            }
            .refreshable { runSync() }
            .sheet(isPresented: $picking) {
                FolderPicker { url in
                    sync.setFolder(url)
                    runSync()
                }
                .ignoresSafeArea()
            }
        }
    }

    // MARK: Not linked yet

    @ViewBuilder private var setup: some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: "laptopcomputer.and.iphone").font(.system(size: 40)).foregroundStyle(.tint)
                Text("وقتك على الماك، على هاتفك").font(Typo.heading(22))
                Text("مجانًا وبدون خادم: يكتب وقتي على الماك بياناته في مجلد على iCloud Drive، ويقرأها الهاتف من هناك. المهام والجلسات تُزامَن في الاتجاهين.")
                    .foregroundStyle(.secondary)
            }
            .padding(.vertical, 6)
        }
        Section {
            Label("في وقتي على الماك: الإعدادات › المزامنة مع الآيفون، واختر مجلدًا في iCloud Drive (مثلًا iCloud Drive/Waqti).", systemImage: "1.circle")
            Label("هنا: اختر المجلد نفسه مرة واحدة.", systemImage: "2.circle")
            Button { picking = true } label: { Label("اختر مجلد وقتي في iCloud Drive", systemImage: "folder.badge.plus") }
                .buttonStyle(.borderedProminent)
        }
        if let s = sync.status { Section { Text(s).foregroundStyle(.orange) } }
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
        Section {
            LabeledContent("المجلد", value: sync.folderName ?? "")
            if let d = sync.lastSync {
                LabeledContent("آخر مزامنة", value: relativeDay(d, time: true))
            }
            if sync.busy { ProgressView() }
            if let s = sync.status { Text(s).foregroundStyle(.orange) }
            if let message { Text(message).foregroundStyle(.secondary) }
            if sync.hasPrayerMonths {
                Button { let n = sync.importPrayerMonths(into: prayers); Notifier.schedulePrayers(prayers)
                    message = String(localized: "تم استيراد \(n) أشهر من مواقيت الصلاة.") } label: {
                    Label("استورد مواقيت الصلاة من الماك", systemImage: "moon.stars")
                }
            }
            Button("تغيير المجلد") { picking = true }
            Button("فصل المجلد", role: .destructive) { sync.unlink() }
        } header: { Text("المزامنة") } footer: {
            Text("تُزامَن المهام وجلسات التركيز عند فتح التطبيق وعند الخروج منه. يُقرأ ملخص اليوم فقط، ولا يُرسل شيء إلى أي خادم.")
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
            Text("لا يوجد ملخص بعد. تأكد أن وقتي على الماك يكتب في هذا المجلد.").foregroundStyle(.secondary)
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

    private func runSync() {
        sync.sync(tasks: tasks, focus: focus, log: log)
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
