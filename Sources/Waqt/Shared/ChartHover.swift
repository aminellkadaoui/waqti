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

// MARK: - Safe hover selection

/// Hover selection worked out by hand from the plot frame. Swift Charts' own `chartXSelection` crashed
/// the app (CGFloat → Int out of range inside Charts) when the pointer moved over some report charts, so
/// every chart uses this instead: a fraction across the plot is mapped to a value, never to an infinite one.
private struct ChartHoverModifier: ViewModifier {
    let vertical: Bool
    let pick: (Double) -> Void
    let clear: () -> Void
    @Environment(\.layoutDirection) private var direction

    func body(content: Content) -> some View {
        content.chartOverlay { proxy in
            GeometryReader { g in
                Rectangle().fill(.clear).contentShape(Rectangle())
                    .onContinuousHover { phase in
                        guard case .active(let p) = phase, let anchor = proxy.plotFrame else { clear(); return }
                        let f = g[anchor]
                        let len = vertical ? f.height : f.width
                        guard len.isFinite, len > 1 else { clear(); return }
                        var t = Double(((vertical ? p.y - f.minY : p.x - f.minX)) / len)
                        guard t.isFinite, t >= 0, t <= 1 else { clear(); return }
                        if !vertical, direction == .rightToLeft { t = 1 - t }
                        pick(t)
                    }
            }
        }
    }
}

extension View {
    /// Hover over a category (text) axis: the label under the pointer.
    func hoverCategory(_ value: Binding<String?>, _ labels: [String], vertical: Bool = false) -> some View {
        modifier(ChartHoverModifier(vertical: vertical, pick: { t in
            guard !labels.isEmpty else { value.wrappedValue = nil; return }
            let i = Swift.min(labels.count - 1, Swift.max(0, Int((t * Double(labels.count)).rounded(.down))))
            if value.wrappedValue != labels[i] { value.wrappedValue = labels[i] }
        }, clear: { if value.wrappedValue != nil { value.wrappedValue = nil } }))
    }

    /// Hover over a number axis (e.g. hours 0…24).
    func hoverNumber(_ value: Binding<Double?>, in range: ClosedRange<Double>) -> some View {
        modifier(ChartHoverModifier(vertical: false, pick: { t in
            let v = range.lowerBound + t * (range.upperBound - range.lowerBound)
            value.wrappedValue = v.isFinite ? v : nil
        }, clear: { if value.wrappedValue != nil { value.wrappedValue = nil } }))
    }

    /// Hover over a date axis.
    func hoverDate(_ value: Binding<Date?>, in range: ClosedRange<Date>) -> some View {
        modifier(ChartHoverModifier(vertical: false, pick: { t in
            let span = range.upperBound.timeIntervalSince(range.lowerBound)
            value.wrappedValue = span > 0 ? range.lowerBound.addingTimeInterval(t * span) : nil
        }, clear: { if value.wrappedValue != nil { value.wrappedValue = nil } }))
    }
}
