import SwiftUI

/// Timing's "What did you do?": shown when you come back after being away.
/// Suggests «صلاة» if a prayer fell in that time, else the calendar event you had planned.
struct AwaySheet: View {
    @Environment(ActivityTracker.self) private var tracker
    @Environment(PrayerStore.self) private var prayers
    @Environment(ProjectModel.self) private var projects
    @Environment(CalendarSync.self) private var calendar
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.closePopup) private var closePopup
    private func dismiss() { if let c = closePopup { c() } else { systemDismiss() } }
    let period: AwayPeriod
    @State private var title = ""
    @State private var start = Date()
    @State private var end = Date()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ماذا فعلت أثناء غيابك؟").font(Typo.heading(20))
            Text("كنت بعيدًا \(durationText(period.end.timeIntervalSince(period.start))). سجّل ذلك ليظهر في يومك.").foregroundStyle(.secondary)
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    Text("النشاط").gridColumnAlignment(.trailing)
                    VStack(alignment: .leading, spacing: 6) {
                        TextField("مثلًا: صلاة، اجتماع، استراحة", text: $title).textFieldStyle(.roundedBorder)
                        HStack { ForEach(suggestions, id: \.self) { s in Button { title = s } label: { Label { Text(s) } icon: { AwayIcon(title: s, size: 14) } }.controlSize(.small) } }
                    }
                }
                GridRow {
                    Text("البداية")
                    HStack {
                        DatePicker("", selection: $start, displayedComponents: .hourAndMinute).labelsHidden()
                        Button("−5د") { start -= 300 }; Button("+5د") { start += 300 }
                    }
                }
                GridRow {
                    Text("النهاية")
                    HStack {
                        DatePicker("", selection: $end, displayedComponents: .hourAndMinute).labelsHidden()
                        Button("−5د") { end -= 300 }; Button("+5د") { end += 300 }; Button("الآن") { end = Date() }
                    }
                }
            }
            HStack {
                Button("تجاهل") { tracker.pendingAway = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("إضافة") {
                    tracker.addManual(title: title.isEmpty ? String(localized: "بعيد عن الجهاز") : title, start: start, end: end)
                    tracker.pendingAway = nil; dismiss()
                }
                .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 480)
        .onAppear {
            start = period.start; end = period.end
            title = suggestions.first ?? ""
        }
    }

    private var suggestions: [String] {
        var s: [String] = []
        if let p = prayers.occurrences().last(where: { $0.prayer.isPrayer && $0.date >= period.start.addingTimeInterval(-3600) && $0.date <= period.end }) {
            s.append(String(localized: "صلاة \(p.prayer.localizedName)"))
        }
        let spans = projects.spans(calendar, from: period.start, to: period.end)
        for sp in spans where !sp.title.isEmpty && !s.contains(sp.title) { s.append(sp.title) }
        for x in [String(localized: "استراحة"), String(localized: "طعام")] where !s.contains(x) { s.append(x) }
        return Array(s.prefix(5))
    }
}
