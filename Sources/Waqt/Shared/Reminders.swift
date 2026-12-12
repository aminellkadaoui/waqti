import AppKit
import CoreText
import SwiftUI

/// A short Qur'an verse or a hadith from Sahih al-Bukhari / Sahih Muslim, shown on the Prayer screen.
/// The texts are fixed in Resources/Reminders/reminders.json (sources in docs/reminders-sources.md); never edited here.
struct Reminder: Codable, Identifiable, Equatable {
    enum Kind: String, Codable { case quran, hadith }
    var id: String
    var kind: Kind
    var ar: String
    var refAr: String
    /// Verbatim English (Saheeh International / sunnah.com). Other languages show the Arabic.
    var en: String?
    var refEn: String?

    var text: String { AppLanguage.code == "en" ? (en ?? ar) : ar }
    var reference: String { AppLanguage.code == "en" && en != nil ? (refEn ?? refAr) : refAr }
    var isArabic: Bool { text == ar }

    /// The text as shown: a Qur'an verse between ﴿ ﴾, and its pause marks (U+06D6–06DC) kept on the
    /// line of the word before them (no-break space), so a mark never starts a line. Letters are untouched.
    var display: String {
        guard isArabic else { return text }
        var t = text
        for m in 0x06D6...0x06DC { if let u = Unicode.Scalar(m) { t = t.replacingOccurrences(of: " \(Character(u))", with: "\u{00A0}\(Character(u))") } }
        return kind == .quran ? "﴿\(t)﴾" : t
    }

    static let all: [Reminder] = {
        guard let url = Bundle.main.url(forResource: "reminders", withExtension: "json"), let d = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Reminder].self, from: d)) ?? []
    }()

    /// The same mixed order on every Mac (fixed seed), so a verse doesn't come back for a long while.
    static let order: [Reminder] = {
        var rng = SeededRandom(seed: 0x5741_5154_4932)
        return all.shuffled(using: &rng)
    }()

    /// One step per hour and one per app open.
    static func index(at date: Date, launches: Int, offset: Int) -> Int {
        guard !order.isEmpty else { return 0 }
        let hours = Int(date.timeIntervalSince1970 / 3600)
        let i = (hours + launches + offset) % order.count
        return i < 0 ? i + order.count : i
    }
}

/// SplitMix64: a tiny deterministic generator for the fixed shuffle.
struct SeededRandom: RandomNumberGenerator {
    var state: UInt64
    init(seed: UInt64) { state = seed }
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Thmanyah fonts bundled in the app (Resources/Fonts), registered for this process only.
enum BrandFonts {
    static let display = "thmanyahserifdisplay-Medium"
    static let sans = "thmanyahsans-Regular"

    static func register() {
        for name in [display, sans] {
            guard let url = Bundle.main.url(forResource: name, withExtension: "otf") else { continue }
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
    }

    private static func available(_ name: String) -> Bool { NSFont(name: name, size: 12) != nil }

    /// The serif display with OpenType swashes («swsh») on, for the verse/hadith only.
    static func displaySwash(_ size: CGFloat) -> Font {
        guard available(display) else { return .system(size: size, weight: .medium) }
        let swash: [CFString: Any] = [kCTFontOpenTypeFeatureTag: "swsh", kCTFontOpenTypeFeatureValue: 1]
        let desc = CTFontDescriptorCreateWithAttributes([
            kCTFontNameAttribute: display,
            kCTFontFeatureSettingsAttribute: [swash],
        ] as CFDictionary)
        return Font(CTFontCreateWithFontDescriptor(desc, size, nil))
    }

    static func sans(_ size: CGFloat) -> Font {
        available(sans) ? .custom(sans, size: size) : .system(size: size)
    }
}

/// «تذكير»: a verse or hadith that changes every hour and on every app open; ‹ › browse, a click copies it.
struct ReminderCard: View {
    @State private var offset = 0
    @State private var copied = false
    private static let launches: Int = {
        let n = UserDefaults.standard.integer(forKey: "reminderLaunches") + 1
        UserDefaults.standard.set(n, forKey: "reminderLaunches")
        return n
    }()

    var body: some View {
        TimelineView(.periodic(from: .now, by: 60)) { ctx in
            if Reminder.order.isEmpty { Color.clear } else {
                card(Reminder.order[Reminder.index(at: ctx.date, launches: Self.launches, offset: offset)])
            }
        }
    }

    private func card(_ r: Reminder) -> some View {
        VStack(spacing: 10) {
            Text(verbatim: r.display)
                .font(r.isArabic ? BrandFonts.displaySwash(26) : BrandFonts.sans(17))
                .lineSpacing(r.isArabic ? 8 : 4)
                .multilineTextAlignment(.center)
                .minimumScaleFactor(0.55)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .environment(\.layoutDirection, r.isArabic ? .rightToLeft : .leftToRight)
                .id(r.id)
                .transition(.opacity)
            ornament
            HStack(spacing: 10) {
                arrow("chevron.backward") { offset -= 1 }
                Text(verbatim: copied ? String(localized: "تم النسخ") : r.reference)
                    .font(BrandFonts.sans(13)).foregroundStyle(.secondary)
                    .lineLimit(1).minimumScaleFactor(0.8)
                    .environment(\.layoutDirection, r.reference == r.refAr ? .rightToLeft : .leftToRight)
                arrow("chevron.forward") { offset += 1 }
            }
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
        .contentShape(RoundedRectangle(cornerRadius: 12))
        .onTapGesture { copy(r) }
        .help("انقر للنسخ")
        .animation(.easeInOut(duration: 0.25), value: r.id)
    }

    private var ornament: some View {
        HStack(spacing: 8) {
            Rectangle().fill(.tertiary).frame(width: 36, height: 0.5)
            Image(systemName: "diamond.fill").font(.system(size: 5)).foregroundStyle(.tertiary)
            Rectangle().fill(.tertiary).frame(width: 36, height: 0.5)
        }
    }

    private func arrow(_ symbol: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) { Image(systemName: symbol).font(.caption.weight(.semibold)) }
            .buttonStyle(.borderless).foregroundStyle(.tertiary)
    }

    private func copy(_ r: Reminder) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString("\(r.text)\n\(r.reference)", forType: .string)
        copied = true
        Task { try? await Task.sleep(for: .seconds(1.5)); copied = false }
    }
}
