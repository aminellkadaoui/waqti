import SwiftUI
import UIKit

/// Same rule as the Mac: Thmanyah Sans for main titles only (if installed), system font for the rest.
enum Typo {
    static func heading(_ size: CGFloat) -> Font {
        if UIFont(name: "thmanyahsans-Bold", size: size) != nil {
            return .custom("thmanyahsans-Bold", size: size)
        }
        return .system(size: size, weight: .bold)
    }
}

extension View {
    func screenTitle() -> some View { font(Typo.heading(26)) }
}

/// Countdown text like "0:42" or "3:05".
func countdown(from now: Date, to target: Date) -> String {
    let mins = max(0, Int(target.timeIntervalSince(now) / 60))
    return String(format: "%d:%02d", mins / 60, mins % 60)
}

let clockFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f
}()

/// "5س 12د", "12د", "<1د" (same strings as the Mac).
func durationText(_ t: TimeInterval) -> String {
    let m = Int(t / 60)
    if m < 1 { return String(localized: "<1د") }
    if m < 60 { return String(localized: "\(m)د") }
    return m % 60 == 0 ? String(localized: "\(m / 60)س") : String(localized: "\(m / 60)س \(m % 60)د")
}

/// Stable colour per app (same hash as the Mac's timeline).
func appColor(_ key: String) -> Color {
    var h: UInt64 = 5381
    for b in key.utf8 { h = (h &* 33) &+ UInt64(b) }
    return Color(hue: Double(h % 360) / 360, saturation: 0.55, brightness: 0.9)
}

/// Rounded card used across screens (the Mac's `.quaternary.opacity(0.4)` panels).
struct Card<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 10) { content }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
    }
}
