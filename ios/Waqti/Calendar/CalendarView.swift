import EventKit
import SwiftUI

/// «التقويم»: today or the week from the phone's calendars, with the prayer times on top.
/// Tap an event to change it, + to add one; changes sync back to Google, iCloud, Notion Calendar…
struct CalendarView: View {
    @Environment(CalendarStore.self) private var calendar
    @Environment(PrayerStore.self) private var prayers
    @State private var mode = 0
    @State private var anchor = Calendar.current.startOfDay(for: .now)
    @State private var editing: EventDraft?

    /// Weeks start on Sunday, as on the Mac.
    private var weekStart: Date {
        let cal = Calendar.current
        return cal.date(byAdding: .day, value: -(cal.component(.weekday, from: anchor) - 1), to: anchor)!
    }

    private var days: [Date] {
        mode == 0 ? [anchor] : (0..<7).map { Calendar.current.date(byAdding: .day, value: $0, to: weekStart)! }
    }

    var body: some View {
        NavigationStack {
            Group {
                if calendar.authorized { content } else { connect }
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("التقويم")
            .toolbar {
                ToolbarItem(placement: .primaryAction) {
                    Button { newEvent() } label: { Label("حدث جديد", systemImage: "plus") }.disabled(!calendar.authorized)
                }
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
            }
            .sheet(item: $editing) { d in EventEditor(draft: d).environment(\.layoutDirection, AppLanguage.direction) }
            .onAppear { calendar.refreshAuthorization() }
        }
    }

    private var connect: some View {
        ContentUnavailableView {
            Label("التقويم", systemImage: "calendar")
        } description: {
            Text("يقرأ وقتي أحداث تقاويمك على هذا الجهاز، ويضيفها ويعدّلها.")
        } actions: {
            Button("السماح بالوصول إلى التقويم") { Task { await calendar.requestAccess() } }.buttonStyle(.borderedProminent)
            if let s = calendar.status { Text(s).font(.callout).foregroundStyle(.orange) }
        }
    }

    private var content: some View {
        List {
            Section {
                Picker("", selection: $mode) {
                    Text("اليوم").tag(0)
                    Text("الأسبوع").tag(1)
                }
                .pickerStyle(.segmented).labelsHidden()
                HStack {
                    Button { shift(-1) } label: { Image(systemName: "chevron.backward") }
                    Spacer()
                    Button(title) { anchor = Calendar.current.startOfDay(for: .now) }.font(.headline)
                    Spacer()
                    Button { shift(1) } label: { Image(systemName: "chevron.forward") }
                }
                .buttonStyle(.borderless)
            }
            let _ = calendar.revision
            ForEach(days, id: \.self) { day in
                Section(dayTitle(day)) {
                    let items = rows(for: day)
                    if items.isEmpty { Text("لا أحداث").foregroundStyle(.secondary) }
                    ForEach(items) { r in row(r) }
                }
            }
        }
    }

    // MARK: Rows (events + prayer times)

    struct Row: Identifiable {
        var id: String
        var title: String
        var start: Date
        var end: Date
        var allDay: Bool
        var color: Color
        var eventID: String?
        var isPrayer: Bool
    }

    private func rows(for day: Date) -> [Row] {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        let events = calendar.events(from: day, to: end)
        var out = events.map { e in
            Row(id: (e.eventIdentifier ?? UUID().uuidString) + "\(e.startDate.timeIntervalSince1970)", title: e.title ?? "",
                start: e.startDate, end: e.endDate, allDay: e.isAllDay, color: Color(cgColor: e.calendar.cgColor),
                eventID: e.eventIdentifier, isPrayer: false)
        }
        // Prayer events the Mac wrote (URL waqt://prayer/<day>/<prayer>) are already there; add the other times.
        let written = Set(events.compactMap { e -> String? in
            guard let u = e.url?.absoluteString, u.hasPrefix("waqt://prayer/") else { return nil }
            return u.components(separatedBy: "/").last
        })
        for o in prayers.occurrences() where o.date >= day && o.date < end {
            if written.contains(o.prayer.rawValue) { continue }
            out.append(Row(id: o.id, title: String(localized: "صلاة \(o.prayer.localizedName)"), start: o.date, end: o.date,
                           allDay: false, color: .gray, eventID: nil, isPrayer: true))
        }
        return out.sorted { ($0.allDay ? 0 : 1, $0.start) < ($1.allDay ? 0 : 1, $1.start) }
    }

    private func row(_ r: Row) -> some View {
        Button {
            if let id = r.eventID { open(id) }
        } label: {
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 2).fill(r.color).frame(width: 4, height: 32)
                VStack(alignment: .leading, spacing: 2) {
                    Text(r.title.isEmpty ? String(localized: "بدون عنوان") : r.title)
                        .foregroundStyle(r.isPrayer ? .secondary : .primary)
                    Text(r.allDay ? String(localized: "طوال اليوم")
                         : r.isPrayer ? clockFormatter.string(from: r.start)
                         : "\(clockFormatter.string(from: r.start))–\(clockFormatter.string(from: r.end))")
                        .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
                Spacer()
                if r.isPrayer { Image(systemName: "moon.stars").foregroundStyle(.secondary) }
            }
        }
        .buttonStyle(.plain)
        .disabled(r.eventID == nil)
    }

    // MARK: Helpers

    private var title: String {
        let f = DateFormatter(); f.locale = AppLanguage.locale
        if mode == 0 { return relativeDay(anchor, time: false) }
        f.dateFormat = "d MMMM"
        let last = Calendar.current.date(byAdding: .day, value: 6, to: weekStart)!
        return "\(f.string(from: weekStart)) – \(f.string(from: last))"
    }

    private func dayTitle(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEEE d MMMM"
        return f.string(from: d)
    }

    private func shift(_ n: Int) {
        anchor = Calendar.current.date(byAdding: .day, value: mode == 0 ? n : 7 * n, to: anchor)!
    }

    private func newEvent() {
        let cal = Calendar.current
        var start = Date()
        let m = cal.component(.minute, from: start)
        start = cal.date(byAdding: .minute, value: m < 30 ? 30 - m : 60 - m, to: start)!
        start = cal.date(bySetting: .second, value: 0, of: start) ?? start
        if !cal.isDateInToday(anchor), mode == 0 { start = cal.date(bySettingHour: 9, minute: 0, second: 0, of: anchor)! }
        editing = EventDraft(id: nil, title: "", start: start, end: start.addingTimeInterval(3600),
                             calendarID: calendar.store.defaultCalendarForNewEvents?.calendarIdentifier ?? calendar.calendars.first?.calendarIdentifier ?? "", notes: "")
    }

    private func open(_ id: String) {
        guard let e = calendar.store.event(withIdentifier: id) else { return }
        editing = EventDraft(id: id, title: e.title ?? "", start: e.startDate, end: e.endDate, allDay: e.isAllDay,
                             calendarID: e.calendar.calendarIdentifier, notes: e.notes ?? "")
    }
}

/// New / edit event, same fields as the Mac's EventEditor.
struct EventEditor: View {
    @Environment(CalendarStore.self) private var calendar
    @Environment(\.dismiss) private var dismiss
    @State var draft: EventDraft
    @State private var error: String?
    @State private var confirmDelete = false

    var body: some View {
        NavigationStack {
            Form {
                TextField("العنوان", text: $draft.title)
                Section {
                    Toggle("طوال اليوم", isOn: $draft.allDay)
                    DatePicker("من", selection: $draft.start, displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                    DatePicker("إلى", selection: $draft.end, in: draft.start..., displayedComponents: draft.allDay ? [.date] : [.date, .hourAndMinute])
                }
                Picker("التقويم", selection: $draft.calendarID) {
                    ForEach(calendar.calendars, id: \.calendarIdentifier) { c in
                        Text("\(c.title) · \(c.source.title)").tag(c.calendarIdentifier)
                    }
                }
                TextField("ملاحظات", text: $draft.notes, axis: .vertical).lineLimit(2...6)
                if let error { Text(error).foregroundStyle(.red) }
                if let id = draft.id {
                    Button("حذف الحدث", role: .destructive) { confirmDelete = true }
                        .confirmationDialog("حذف الحدث", isPresented: $confirmDelete) {
                            Button("حذف", role: .destructive) {
                                do { try calendar.delete(id); dismiss() } catch { self.error = error.localizedDescription }
                            }
                        }
                }
            }
            .navigationTitle(draft.id == nil ? "حدث جديد" : "تعديل الحدث")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("إلغاء") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("حفظ") {
                        do { try calendar.save(draft); dismiss() } catch { self.error = error.localizedDescription }
                    }
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
        }
    }
}
