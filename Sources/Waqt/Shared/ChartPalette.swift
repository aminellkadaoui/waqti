import AppKit
import Charts
import SwiftUI

/// Colours and labels shared by every chart, so each one reads the same way.
///
/// Categorical order (checked for colour-blind separation, light and dark):
/// blue, yellow, aqua, violet, magenta, green. Red stays for distraction, orange for prayer.
/// Anything past the fifth item folds into «غير ذلك» in grey.
enum ChartPalette {
    private static func dynamic(_ light: UInt32, _ dark: UInt32) -> Color {
        func ns(_ v: UInt32) -> NSColor {
            NSColor(srgbRed: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
        }
        return Color(nsColor: NSColor(name: nil) { a in
            a.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua ? ns(dark) : ns(light)
        })
    }

    static let slots: [Color] = [
        dynamic(0x257DE0, 0x338CED),   // blue
        dynamic(0xF2A600, 0xD28E05),   // yellow
        dynamic(0x00B894, 0x00A888),   // aqua
        dynamic(0x6A4CE2, 0x9887EF),   // violet
        dynamic(0xEE7FAC, 0xE24D8B),   // magenta
        dynamic(0x008A17, 0x0AAC23),   // green
    ]
    /// «غير ذلك» and everything outside the named items.
    static let other = Color(nsColor: .systemGray)
    /// How many items get their own colour before the rest folds into «غير ذلك».
    static let named = 5

    static func color(rank: Int) -> Color { rank >= 0 && rank < named ? slots[rank] : other }

    static let focus = Color.green
    static let distraction = Color.red
    static let prayer = Color.orange
    static let primary = Color.accentColor
}

/// Short weekday name for chart axes: ح ن ث ر خ ج س in Arabic, Sun… in other languages.
/// `weekday` is Calendar's (1 = Sunday … 7 = Saturday).
func shortWeekday(_ weekday: Int) -> String {
    if AppLanguage.isRightToLeft {
        let letters = ["ح", "ن", "ث", "ر", "خ", "ج", "س"]
        return letters.indices.contains(weekday - 1) ? letters[weekday - 1] : "\(weekday)"
    }
    let f = DateFormatter(); f.locale = AppLanguage.locale
    let names = f.shortWeekdaySymbols ?? []
    return names.indices.contains(weekday - 1) ? names[weekday - 1] : "\(weekday)"
}

/// Full weekday name, for hover cards.
func fullWeekday(_ weekday: Int) -> String {
    let f = DateFormatter(); f.locale = AppLanguage.locale
    let names = f.weekdaySymbols ?? []
    return names.indices.contains(weekday - 1) ? names[weekday - 1] : "\(weekday)"
}

/// Hours on a chart axis: "0", "30د", "1س", "1س 30د".
func axisHours(_ h: Double) -> String {
    guard h > 0 else { return "0" }
    // Chart axes are laid out left to right; keep "1س 30د" reading as it does in the rest of the Arabic UI.
    return AppLanguage.isRightToLeft ? "\u{2067}" + durationText(h * 3600) + "\u{2069}" : durationText(h * 3600)
}

/// An hours axis whose labels read as durations instead of 0.5 / 1.5.
func hoursAxis() -> some AxisContent {
    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
        AxisGridLine().foregroundStyle(Color.secondary.opacity(0.18))
        AxisValueLabel { Text(axisHours(v.as(Double.self) ?? 0)).font(.caption2).monospacedDigit() }
    }
}

/// At most `max` evenly spaced labels from a category axis (first and last kept when possible).
func thinnedLabels(_ labels: [String], max: Int = 8) -> [String] {
    guard labels.count > max, max > 1 else { return labels }
    let step = Int((Double(labels.count - 1) / Double(max - 1)).rounded(.up))
    return labels.enumerated().filter { $0.offset % step == 0 }.map(\.element)
}

/// A colour swatch, a name and a value: the legend row used under charts.
struct LegendChip: View {
    let color: Color
    let label: String
    var value: String? = nil
    var body: some View {
        HStack(spacing: 5) {
            RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 9, height: 9)
            Text(label).lineLimit(1)
            if let value { Text(value).monospacedDigit().foregroundStyle(.secondary) }
        }
        .font(.caption)
    }
}
