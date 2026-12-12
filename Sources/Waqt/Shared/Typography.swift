import AppKit
import SwiftUI

/// Identity comes later. For now: Thmanyah Sans for main titles only (if installed), system font for everything else.
enum Typo {
    static let headingFamily = "thmanyah sans"

    static func heading(_ size: CGFloat) -> Font {
        if NSFontManager.shared.availableMembers(ofFontFamily: headingFamily) != nil {
            return .custom("thmanyahsans-Bold", size: size)
        }
        return .system(size: size, weight: .bold)
    }
}

extension View {
    /// Page title used at the top of every main screen.
    func screenTitle() -> some View { font(Typo.heading(26)) }
}

/// Countdown text like "0:42" or "3:05".
func countdown(from now: Date, to target: Date) -> String {
    let mins = max(0, Int(target.timeIntervalSince(now) / 60))
    return String(format: "%d:%02d", mins / 60, mins % 60)
}

/// "1:14:55": hours, minutes and seconds left (live countdowns).
func countdownSeconds(from now: Date, to target: Date) -> String {
    let secs = max(0, Int(target.timeIntervalSince(now)))
    return String(format: "%d:%02d:%02d", secs / 3600, secs % 3600 / 60, secs % 60)
}

let clockFormatter: DateFormatter = {
    let f = DateFormatter()
    f.dateFormat = "HH:mm"
    f.locale = Locale(identifier: "en_US_POSIX")
    return f
}()
