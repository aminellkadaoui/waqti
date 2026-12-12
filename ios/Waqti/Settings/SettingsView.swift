import SwiftUI
import UserNotifications

/// Gear in every screen's toolbar: opens the settings sheet.
struct SettingsButton: View {
    @State private var show = false
    var body: some View {
        Button { show = true } label: { Label("الإعدادات", systemImage: "gearshape") }
            .sheet(isPresented: $show) { SettingsView().environment(\.layoutDirection, AppLanguage.direction) }
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var notif: UNAuthorizationStatus = .notDetermined

    var body: some View {
        NavigationStack {
            Form {
                Section("اللغة") { LanguagePicker() }
                Section("التنبيهات") {
                    switch notif {
                    case .authorized, .provisional, .ephemeral:
                        Label("التنبيهات مفعّلة", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .denied:
                        Text("التنبيهات متوقفة. فعّلها من الإعدادات › وقتي › الإشعارات.").foregroundStyle(.secondary)
                        Button("فتح الإعدادات") { if let u = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(u) } }
                    default:
                        Button("السماح بالتنبيهات") { Notifier.requestAuthorization { _ in refresh() } }
                    }
                }
                Section("الخصوصية") {
                    Text("كل بياناتك محفوظة على هاتفك فقط، وفي مجلد iCloud Drive الذي تختاره للمزامنة. لا يوجد خادم ولا حساب.")
                        .foregroundStyle(.secondary)
                }
                Section {
                    LabeledContent("وقتي", value: Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "")
                    Text("تطبيق مجاني ومفتوح المصدر (MIT).").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("الإعدادات").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
            .onAppear(perform: refresh)
        }
    }

    private func refresh() { Notifier.status { notif = $0 } }
}
