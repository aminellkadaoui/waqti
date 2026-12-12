import AppKit
import SwiftUI

/// The app's interface language. Arabic is the source language; translations live in
/// Resources/Localization/<code>.lproj/Localizable.strings and are copied into Waqt.app by scripts/build-app.sh.
/// Every lookup (SwiftUI literals and `String(localized:)`) goes through Bundle.main, i.e. the app bundle.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, ar, en, fr, es
    var id: String { rawValue }

    /// Language codes shipped in the app bundle (keep in sync with build-app.sh and CFBundleLocalizations).
    static let supported = ["ar", "en", "fr", "es"]

    /// Shown in the language picker: each language in its own name, so anyone can find theirs.
    var title: String {
        switch self {
        case .system: String(localized: "تلقائي (لغة النظام)")
        case .ar: "العربية"
        case .en: "English"
        case .fr: "Français"
        case .es: "Español"
        }
    }

    // MARK: Choice (stored per app in AppleLanguages)

    private static let choiceKey = "waqtLanguage"

    /// What the user picked in Settings (not necessarily active until the app relaunches).
    static var chosen: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: choiceKey) ?? "") ?? .system
    }

    /// Saves the choice. `.system` removes the app's own AppleLanguages so macOS decides.
    static func choose(_ lang: AppLanguage) {
        let d = UserDefaults.standard
        if lang == .system {
            d.removeObject(forKey: choiceKey)
            d.removeObject(forKey: "AppleLanguages")
        } else {
            d.set(lang.rawValue, forKey: choiceKey)
            d.set([lang.rawValue], forKey: "AppleLanguages")
        }
    }

    /// Opens a fresh copy of the app, then quits this one, so the new language applies everywhere.
    static func relaunch() {
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: config) { _, _ in
            DispatchQueue.main.async { AppDelegate.reallyQuit = true; AppDelegate.relaunching = true; NSApp.terminate(nil) }
        }
    }

    // MARK: Active language

    /// The language the interface is actually showing ("ar", "en", "fr", "es").
    static var code: String {
        // Outside the .app (swift run, tests) there are no .lproj folders: the Arabic source strings show.
        guard Bundle.main.localizations.contains(where: supported.contains),
              let first = Bundle.main.preferredLocalizations.first, supported.contains(first) else { return "ar" }
        return first
    }

    static var isRightToLeft: Bool { code == "ar" }

    /// App-wide layout direction: right-to-left for Arabic, left-to-right otherwise.
    static var direction: LayoutDirection { isRightToLeft ? .rightToLeft : .leftToRight }

    /// Locale for dates shown in the interface (Moroccan Arabic month names for Arabic, as before).
    static var locale: Locale { Locale(identifier: code == "ar" ? "ar_MA" : code) }
}

/// Language picker for Settings and the first onboarding page. The change applies after a relaunch.
struct LanguagePicker: View {
    @State private var selection = AppLanguage.chosen
    @State private var changed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("اللغة", selection: $selection) {
                ForEach(AppLanguage.allCases) { Text(verbatim: $0.title).tag($0) }
            }
            .onChange(of: selection) {
                AppLanguage.choose(selection)
                changed = true
            }
            if changed {
                HStack {
                    Text("تُطبَّق اللغة الجديدة بعد إعادة تشغيل التطبيق.").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("إعادة التشغيل الآن") { AppLanguage.relaunch() }
                }
            }
        }
    }
}
