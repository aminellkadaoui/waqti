import SwiftUI

/// When to show the «فعّل الحظر في كل المتصفحات» card (pure, tested in `ServiceCardTests`).
enum ServiceCardLogic {
    enum Kind: Equatable { case install, update }

    /// - Missing service: after onboarding, at every launch, until it is installed or the person picks
    ///   «لا تسألني مرة أخرى» (`never`).
    /// - Installed but older than the app (after an app update): always, once per launch; the install
    ///   starts by itself with one password prompt (never silently).
    static func card(installed: Bool, outdated: Bool, onboarded: Bool, never: Bool) -> Kind? {
        guard onboarded else { return nil }
        if installed { return outdated ? .update : nil }
        return never ? nil : .install
    }
}

/// The card: one button, one macOS password prompt (the existing `BlockerService.install()`), no manual steps.
struct ServiceSetupCard: View {
    let kind: ServiceCardLogic.Kind
    @Environment(BlockerService.self) private var service
    @Environment(\.closePopup) private var closePopup
    @State private var tried = false
    static let neverKey = "serviceCard.never"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: kind == .install ? "checkmark.shield.fill" : "arrow.triangle.2.circlepath")
                    .font(.system(size: 28)).foregroundStyle(Color.accentColor)
                Text(kind == .install ? "فعّل الحظر في كل المتصفحات" : "تحديث خدمة الحظر").font(Typo.heading(20))
            }
            Text(kind == .install
                 ? "تُحظر التطبيقات الآن. لتُحظر المواقع أيضًا في كل المتصفحات، يثبّت وقتي «خدمة الحظر». يطلب macOS كلمة سر الجهاز مرة واحدة، ولا تحتاج إلى أي خطوة أخرى."
                 : "تحدّث وقتي، ويجب تحديث «خدمة الحظر» معه لتبقى المواقع محظورة كما يجب. يطلب macOS كلمة سر الجهاز مرة واحدة.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if tried, !service.lastInstallOK, let m = service.message {
                Text(verbatim: m).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if kind == .install {
                    Button("لا تسألني مرة أخرى") {
                        UserDefaults.standard.set(true, forKey: Self.neverKey)
                        closePopup?()
                    }
                    .buttonStyle(.link)
                }
                Spacer()
                Button("لاحقًا") { closePopup?() }.keyboardShortcut(.cancelAction)
                Button(kind == .install ? "فعّل الحظر" : (tried ? "حاول مرة أخرى" : "حدّث الآن")) { run() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 500)
        .task {
            // After an app update: start at once (the password prompt is the one step), never in a snapshot.
            guard kind == .update, !tried, !AppDelegate.snapshotRun else { return }
            try? await Task.sleep(for: .seconds(1.2))
            run()
        }
    }

    private func run() {
        guard !AppDelegate.snapshotRun else { return }
        tried = true
        service.install()
        if service.lastInstallOK { closePopup?() }
    }
}
