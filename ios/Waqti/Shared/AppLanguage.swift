import SwiftUI

/// The app's interface language, same choices and same storage as the Mac app
/// (Sources/Waqt/Shared/AppLanguage.swift). Arabic is the source language; translations live in
/// Localization/<code>.lproj/Localizable.strings. iOS cannot relaunch an app by itself, so a new
/// language applies the next time the app is opened.
enum AppLanguage: String, CaseIterable, Identifiable {
    case system, ar, en, fr, es
    var id: String { rawValue }

    static let supported = ["ar", "en", "fr", "es"]

    var title: String {
        switch self {
        case .system: String(localized: "تلقائي (لغة النظام)")
        case .ar: "العربية"
        case .en: "English"
        case .fr: "Français"
        case .es: "Español"
        }
    }

    private static let choiceKey = "waqtLanguage"
    private static let firstRunKey = "waqtLanguageInitialized"

    static var chosen: AppLanguage {
        AppLanguage(rawValue: UserDefaults.standard.string(forKey: choiceKey) ?? "") ?? .system
    }

    static func choose(_ lang: AppLanguage) {
        let d = UserDefaults.standard
        if lang == .system {
            d.set("system", forKey: choiceKey)
            d.removeObject(forKey: "AppleLanguages")
        } else {
            d.set(lang.rawValue, forKey: choiceKey)
            d.set([lang.rawValue], forKey: "AppleLanguages")
        }
    }

    /// Waqti opens in Arabic (right to left) the first time, whatever the phone's language.
    /// Must run before anything reads Bundle.main's localizations (see Entry.main).
    static func applyFirstRunDefault() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: firstRunKey) else { return }
        d.set(true, forKey: firstRunKey)
        if d.string(forKey: choiceKey) == nil { choose(.ar) }
    }

    static var code: String {
        guard let first = Bundle.main.preferredLocalizations.first, supported.contains(first) else { return "ar" }
        return first
    }

    static var isRightToLeft: Bool { code == "ar" }
    static var direction: LayoutDirection { isRightToLeft ? .rightToLeft : .leftToRight }
    static var locale: Locale { Locale(identifier: code == "ar" ? "ar_MA" : code) }
}

/// Language picker, as in the Mac's Settings. The change applies after reopening the app.
struct LanguagePicker: View {
    @State private var selection = AppLanguage.chosen
    @State private var changed = false

    var body: some View {
        Picker("اللغة", selection: $selection) {
            ForEach(AppLanguage.allCases) { Text(verbatim: $0.title).tag($0) }
        }
        .onChange(of: selection) {
            AppLanguage.choose(selection)
            changed = true
        }
        if changed {
            Text("تُطبَّق اللغة الجديدة بعد إعادة تشغيل التطبيق.").font(.callout).foregroundStyle(.secondary)
            Text("أغلق التطبيق من مبدّل التطبيقات ثم افتحه من جديد.").font(.caption).foregroundStyle(.secondary)
        }
    }
}
