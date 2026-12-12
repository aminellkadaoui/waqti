import SwiftUI

/// «التقويم»: the phone's calendars drawn like Apple's Calendar app (day, week, month), with the
/// prayer times on top as blocks: getting ready before the adhan, then the on-time window.
/// Tap an event to see, edit or delete it; «+» adds one; changes sync back through iCloud, Google…
struct CalendarView: View {
    enum Mode: String, CaseIterable { case day, week, month }

    /// Sheets shown over the calendar (one at a time; switching item swaps the sheet).
    enum Sheet: Identifiable {
        case detail(CalEvent), edit(EventDraft), prayer(PrayerBlock), calendars
        var id: String {
            switch self {
            case .detail(let e): "d" + e.id
            case .edit(let d): "e" + d.sheetID
            case .prayer(let p): "p" + p.id
            case .calendars: "c"
            }
        }
    }

    @Environment(CalendarStore.self) private var calendar
    @State private var mode = Mode(rawValue: UserDefaults.standard.string(forKey: "WaqtiCalendarMode")
                                            ?? UserDefaults.standard.string(forKey: "calendarMode") ?? "") ?? .day
    @State private var selected = Calendar.current.startOfDay(for: .now)
    @State private var sheet: Sheet?
    @State private var todayTap = 0

    var body: some View {
        NavigationStack {
            Group {
                if calendar.authorized { content } else { connect }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { backButton }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    SettingsButton()
                    Button { newEvent() } label: { Label("حدث جديد", systemImage: "plus") }.disabled(!calendar.authorized)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { if calendar.authorized { bottomBar } }
            .sheet(item: $sheet) { s in sheetView(s).environment(\.layoutDirection, AppLanguage.direction) }
            .onAppear { calendar.refreshAuthorization() }
            .onChange(of: mode) { UserDefaults.standard.set(mode.rawValue, forKey: "calendarMode") }
        }
        .tint(.red)
    }

    // MARK: Pieces

    @ViewBuilder private var content: some View {
        let _ = calendar.revision
        switch mode {
        case .day:
            DayPager(selected: $selected, open: open)
        case .week:
            WeekPager(selected: $selected, open: open, pickDay: { selected = $0; mode = .day })
        case .month:
            MonthScroller(selected: selected, todayTap: todayTap) { d in
                selected = d
                withAnimation(.snappy) { mode = .day }
            }
        }
    }

    @ViewBuilder private var backButton: some View {
        if calendar.authorized {
            if mode == .month {
                Text(verbatim: yearText(selected)).font(.headline).foregroundStyle(.red).fixedSize().padding(.horizontal, 6)
            } else {
                Button { withAnimation(.snappy) { mode = .month } } label: {
                    HStack(spacing: 3) {
                        Image(systemName: "chevron.backward").fontWeight(.semibold)
                        Text(verbatim: monthText(selected))
                    }
                }
            }
        }
    }

    private var bottomBar: some View {
        HStack(spacing: 10) {
            Button("اليوم") {
                selected = Calendar.current.startOfDay(for: .now)
                todayTap += 1
            }
            .fontWeight(.medium)
            Spacer(minLength: 0)
            Picker("", selection: $mode.animation(.snappy)) {
                Text(verbatim: String(localized: "يوم").localizedCapitalized).tag(Mode.day)
                Text(verbatim: String(localized: "أسبوع").localizedCapitalized).tag(Mode.week)
                Text(verbatim: String(localized: "شهر").localizedCapitalized).tag(Mode.month)
            }
            .pickerStyle(.segmented).labelsHidden().frame(maxWidth: 200)
            Spacer(minLength: 0)
            Button("التقاويم") { sheet = .calendars }.fontWeight(.medium)
        }
        .padding(.horizontal, 16).padding(.vertical, 8)
        .background(.bar)
        .overlay(alignment: .top) { Divider() }
    }

    private var connect: some View {
        ContentUnavailableView {
            Label("التقويم", systemImage: "calendar")
        } description: {
            switch calendar.access {
            case .writeOnly:
                Text("منحتَ وقتي إذن إضافة الأحداث فقط، لذلك لا يرى أحداثك. اختر «الوصول الكامل» في الإعدادات › وقتي › التقاويم.")
            case .denied:
                Text("الوصول إلى التقويم مرفوض. فعّله في الإعدادات › وقتي › التقاويم › الوصول الكامل.")
            default:
                Text("يقرأ وقتي أحداث تقاويمك على هذا الجهاز، ويضيفها ويعدّلها.")
            }
        } actions: {
            if calendar.access == .notDetermined {
                Button("السماح بالوصول إلى التقويم") { Task { await calendar.requestAccess() } }.buttonStyle(.borderedProminent)
            } else {
                Button("فتح الإعدادات") { calendar.openSettings() }.buttonStyle(.borderedProminent)
            }
            if let s = calendar.status { Text(s).font(.callout).foregroundStyle(.orange) }
        }
    }

    @ViewBuilder private func sheetView(_ s: Sheet) -> some View {
        switch s {
        case .detail(let e):
            EventDetailView(event: e, onEdit: { sheet = .edit(EventDraft(e)) })
        case .edit(let d):
            EventEditor(draft: d)
        case .prayer(let p):
            PrayerBlockSheet(block: p).presentationDetents([.height(330)])
        case .calendars:
            CalendarsSheet()
        }
    }

    // MARK: Actions

    private func open(_ item: TimelineItem) {
        switch item {
        case .event(let e): sheet = .detail(e)
        case .prayer(let p): sheet = .prayer(p)
        }
    }

    private func newEvent() {
        let cal = Calendar.current
        var start = Date()
        let m = cal.component(.minute, from: start)
        start = cal.date(byAdding: .minute, value: m < 30 ? 30 - m : 60 - m, to: start)!
        start = cal.date(bySetting: .second, value: 0, of: start) ?? start
        if !cal.isDateInToday(selected) {
            start = cal.date(bySettingHour: cal.component(.hour, from: start), minute: cal.component(.minute, from: start), second: 0, of: selected)!
        }
        sheet = .edit(EventDraft(title: "", start: start, end: start.addingTimeInterval(3600), calendarID: calendar.defaultCalendarID,
                                 notes: "", alarmMinutes: nil))
    }
}

// MARK: - Shared helpers

enum CalFmt {
    static func string(_ d: Date, _ format: String) -> String {
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.setLocalizedDateFormatFromTemplate(format)
        return f.string(from: d)
    }
    static func fixed(_ d: Date, _ format: String) -> String {
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = format
        return f.string(from: d)
    }
}

func monthText(_ d: Date) -> String { CalFmt.fixed(d, "MMMM") }
func yearText(_ d: Date) -> String { CalFmt.fixed(d, "y") }

/// Weeks start on Sunday, as on the Mac.
func weekStart(of d: Date) -> Date {
    let cal = Calendar.current
    let day = cal.startOfDay(for: d)
    return cal.date(byAdding: .day, value: -(cal.component(.weekday, from: day) - 1), to: day)!
}

func addDays(_ n: Int, to d: Date) -> Date { Calendar.current.date(byAdding: .day, value: n, to: d)! }

/// Day header used in the week strip and the week view: today in red, the selected day in a circle.
struct DayNumber: View {
    var day: Date
    var selected: Bool
    var size: CGFloat = 34

    var body: some View {
        let today = Calendar.current.isDateInToday(day)
        Text(verbatim: "\(Calendar.current.component(.day, from: day))")
            .font(.system(size: size * 0.55, weight: selected || today ? .semibold : .regular))
            .monospacedDigit()
            .foregroundStyle(selected ? Color.white : today ? .red : .primary)
            .frame(width: size, height: size)
            .background { if selected { Circle().fill(today ? Color.red : Color.primary) } }
    }
}

// MARK: - Day view

/// Week strip on top, the day's title, then the day's timeline; swipe sideways to change day.
struct DayPager: View {
    @Binding var selected: Date
    var open: (TimelineItem) -> Void
    private let base = Calendar.current.startOfDay(for: .now)
    private let range = -730...730

    private var page: Binding<Int> {
        Binding(get: { Calendar.current.dateComponents([.day], from: base, to: selected).day ?? 0 },
                set: { selected = addDays($0, to: base) })
    }

    var body: some View {
        VStack(spacing: 0) {
            WeekStrip(selected: $selected)
            Text(verbatim: CalFmt.string(selected, "EEEEdMMMMy"))
                .font(.subheadline.weight(.medium))
                .padding(.vertical, 6)
            Divider()
            TabView(selection: page) {
                ForEach(range, id: \.self) { i in
                    DayTimelinePage(days: [addDays(i, to: base)], open: open).tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }
}

/// Seven days with the weekday initials; swipe it to move a week, tap a day to open it.
struct WeekStrip: View {
    @Binding var selected: Date
    private let base = weekStart(of: .now)

    private var page: Binding<Int> {
        Binding(get: { (Calendar.current.dateComponents([.day], from: base, to: weekStart(of: selected)).day ?? 0) / 7 },
                set: { n in
                    let offset = Calendar.current.dateComponents([.day], from: weekStart(of: selected), to: selected).day ?? 0
                    selected = addDays(n * 7 + offset, to: base)
                })
    }

    var body: some View {
        VStack(spacing: 2) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(verbatim: weekdayInitial(addDays(i, to: base)))
                        .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.horizontal, 8)
            TabView(selection: page) {
                ForEach(-104...104, id: \.self) { w in
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in
                            let d = addDays(w * 7 + i, to: base)
                            Button { withAnimation(.snappy) { selected = d } } label: {
                                DayNumber(day: d, selected: Calendar.current.isDate(d, inSameDayAs: selected))
                                    .frame(maxWidth: .infinity).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .tag(w)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            .frame(height: 40)
        }
        .padding(.top, 4)
    }

    private func weekdayInitial(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = AppLanguage.locale
        return f.veryShortWeekdaySymbols[Calendar.current.component(.weekday, from: d) - 1]
    }
}

// MARK: - Week view

struct WeekPager: View {
    @Binding var selected: Date
    var open: (TimelineItem) -> Void
    var pickDay: (Date) -> Void
    private let base = weekStart(of: .now)

    private var page: Binding<Int> {
        Binding(get: { (Calendar.current.dateComponents([.day], from: base, to: weekStart(of: selected)).day ?? 0) / 7 },
                set: { selected = addDays($0 * 7, to: base) })
    }

    var body: some View {
        let start = weekStart(of: selected)
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                Color.clear.frame(width: HourGrid.gutter, height: 1)
                ForEach(0..<7, id: \.self) { i in
                    let d = addDays(i, to: start)
                    Button { pickDay(d) } label: {
                        VStack(spacing: 1) {
                            Text(verbatim: CalFmt.fixed(d, "EEE")).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                            DayNumber(day: d, selected: Calendar.current.isDateInToday(d), size: 28)
                        }
                        .frame(maxWidth: .infinity).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4).padding(.trailing, 4)
            Divider()
            TabView(selection: page) {
                ForEach(-104...104, id: \.self) { w in
                    DayTimelinePage(days: (0..<7).map { addDays(w * 7 + $0, to: base) }, open: open).tag(w)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
        }
    }
}
