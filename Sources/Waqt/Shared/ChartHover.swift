import Charts
import SwiftUI

/// The small card that appears when the mouse is over a point of a chart.
struct HoverCard: View {
    let title: String
    let rows: [(color: Color, label: String, value: String)]
    var note: String? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.caption.weight(.bold))
            ForEach(Array(rows.enumerated()), id: \.offset) { _, r in
                HStack(spacing: 6) {
                    Circle().fill(r.color).frame(width: 7, height: 7)
                    Text(r.label).font(.caption)
                    Spacer(minLength: 10)
                    Text(r.value).font(.caption.weight(.semibold)).monospacedDigit()
                }
            }
            if let note { Text(note).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
        }
        .padding(8)
        .frame(minWidth: 150, maxWidth: 230)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(.white.opacity(0.08)))
        .environment(\.layoutDirection, AppLanguage.direction)
    }
}

/// A vertical guide line at the hovered x value, with its card on top. The card always stays inside
/// the plot area, so it never covers the chart title, legend or series chips above the chart.
func hoverRule<V: Plottable>(_ x: V, _ card: HoverCard) -> some ChartContent {
    RuleMark(x: .value("x", x))
        .foregroundStyle(Color.secondary.opacity(0.35))
        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
        .annotation(position: .top, spacing: 4, overflowResolution: .init(x: .fit(to: .plot), y: .fit(to: .plot))) { card }
}

/// "1.5 س" style hours for cards.
func hoursText(_ h: Double) -> String { durationText(h * 3600) }
