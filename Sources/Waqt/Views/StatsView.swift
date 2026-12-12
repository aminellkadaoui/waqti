import AppKit
import Charts
import EventKit
import SwiftUI

// MARK: - Shared date range (used by Stats and Reports)

enum DateRangePreset: String, CaseIterable, Identifiable {
    case today = "اليوم", yesterday = "أمس", thisWeek = "هذا الأسبوع", lastWeek = "الأسبوع الماضي",
         thisMonth = "هذا الشهر", last7 = "آخر 7 أيام", last30 = "آخر 30 يوم"
    var id: String { rawValue }

    var title: String {
        switch self {
        case .today: String(localized: "اليوم")
        case .yesterday: String(localized: "أمس")
        case .thisWeek: String(localized: "هذا الأسبوع")
        case .lastWeek: String(localized: "الأسبوع الماضي")
        case .thisMonth: String(localized: "هذا الشهر")
        case .last7: String(localized: "آخر 7 أيام")
        case .last30: String(localized: "آخر 30 يومًا")
        }
    }

    func range(now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let today = calendar.startOfDay(for: now)
        func days(_ from: Int, _ count: Int) -> DateInterval {
            let s = calendar.date(byAdding: .day, value: from, to: today)!
            return DateInterval(start: s, end: calendar.date(byAdding: .day, value: count, to: s)!)
        }
        switch self {
        case .today: return days(0, 1)
        case .yesterday: return days(-1, 1)
        case .thisWeek: return calendar.dateInterval(of: .weekOfYear, for: now)!
        case .lastWeek:
            let w = calendar.dateInterval(of: .weekOfYear, for: now)!
            return calendar.dateInterval(of: .weekOfYear, for: w.start.addingTimeInterval(-3600))!
        case .thisMonth: return calendar.dateInterval(of: .month, for: now)!
        case .last7: return days(-6, 7)
        case .last30: return days(-29, 30)
        }
    }

    /// Preset name when the range matches one, otherwise "d MMMM – d MMMM".
    static func title(for range: DateInterval, now: Date = .now, calendar: Calendar = .current) -> String {
        if let p = allCases.first(where: { $0.range(now: now, calendar: calendar) == range }) { return p.title }
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.calendar = calendar
        let last = range.end.addingTimeInterval(-1)
        if calendar.isDate(range.start, inSameDayAs: last) {
            f.dateFormat = "EEEE d MMMM"
            return f.string(from: range.start)
        }
        let sameYear = calendar.component(.year, from: range.start) == calendar.component(.year, from: last)
        f.dateFormat = sameYear ? "d MMMM" : "d MMMM yyyy"
        let a = f.string(from: range.start)
        f.dateFormat = "d MMMM yyyy"
        return "\(a) – \(f.string(from: last))"
    }
}

extension DateInterval {
    /// Moves the range one step back (-1) or forward (+1): whole months move by a month, anything else by its own length in days.
    func shifted(_ direction: Int, calendar: Calendar = .current) -> DateInterval {
        if let m = calendar.dateInterval(of: .month, for: start), m == self {
            let s = calendar.date(byAdding: .month, value: direction, to: start)!
            return calendar.dateInterval(of: .month, for: s)!
        }
        let n = Stats.dayCount(self, calendar: calendar)
        let s = calendar.date(byAdding: .day, value: direction * n, to: start)!
        let e = calendar.date(byAdding: .day, value: direction * n, to: end)!
        return DateInterval(start: s, end: e)
    }
}

/// Timing-style period control for the toolbar: [‹] [period ▾] [›]; the period opens presets + from/to pickers.
struct DateRangeControl: View {
    @Binding var range: DateInterval
    @State private var showPicker = false

    var body: some View {
        HStack(spacing: 4) {
            Button { range = range.shifted(-1) } label: { Image(systemName: "chevron.backward") }.help("الفترة السابقة")
            Button(DateRangePreset.title(for: range)) { showPicker.toggle() }
                .frame(minWidth: 140)
                .popover(isPresented: $showPicker, arrowEdge: .bottom) {
                    DateRangePopover(range: $range) { showPicker = false }
                }
            Button { range = range.shifted(1) } label: { Image(systemName: "chevron.forward") }
                .help("الفترة التالية")
                .disabled(range.end > .now)
        }
    }
}

private struct DateRangePopover: View {
    @Binding var range: DateInterval
    var close: () -> Void
    private let cal = Calendar.current

    private var from: Binding<Date> {
        Binding(get: { range.start }, set: { v in
            let s = cal.startOfDay(for: v)
            range = DateInterval(start: s, end: max(range.end, cal.date(byAdding: .day, value: 1, to: s)!))
        })
    }

    private var to: Binding<Date> {
        Binding(get: { range.end.addingTimeInterval(-1) }, set: { v in
            let e = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: v))!
            range = DateInterval(start: min(range.start, cal.startOfDay(for: v)), end: e)
        })
    }

    var body: some View {
        HStack(alignment: .top, spacing: 16) {
            VStack(alignment: .leading, spacing: 2) {
                ForEach(DateRangePreset.allCases) { p in
                    let selected = p.range() == range
                    Button { range = p.range(); close() } label: {
                        Text(p.title)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 4).padding(.horizontal, 8)
                            .background(selected ? Color.accentColor.opacity(0.18) : .clear, in: RoundedRectangle(cornerRadius: 5))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .frame(width: 130)
            Divider()
            VStack(alignment: .leading, spacing: 6) {
                Text("من").font(.subheadline.weight(.semibold))
                DatePicker("من", selection: from, displayedComponents: .date).labelsHidden().datePickerStyle(.graphical)
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("إلى").font(.subheadline.weight(.semibold))
                DatePicker("إلى", selection: to, in: range.start..., displayedComponents: .date).labelsHidden().datePickerStyle(.graphical)
            }
        }
        .padding(14)
    }
}

// MARK: - Stats screen

struct StatsView: View {
    @Environment(ActivityTracker.self) private var tracker
    @Environment(CalendarSync.self) private var calendar
    @State private var hoverDay: String?
    @State private var hoverHour: Int?
    @State private var hoverBar: Date?

    enum ChartUnit: String, CaseIterable { case hour = "ساعة", day = "يوم"
        var title: String { self == .hour ? String(localized: "ساعة") : String(localized: "يوم") }
    }

    @State private var range = DateRangePreset.last7.range()
    @State private var data = StatsData()
    @State private var loadedRevision = 0
    @State private var unit: ChartUnit = .day

    var body: some View {
        Group {
            if data.total == 0 {
                ContentUnavailableView {
                    Label("لا يوجد نشاط في هذه الفترة", systemImage: "chart.bar.xaxis")
                } description: {
                    Text("اختر فترة أخرى من الأعلى، أو اعمل قليلًا ثم عُد.")
                }
            } else {
                ScrollView { dashboard.padding(16) }
            }
        }
        .toolbar {
            ToolbarItem(placement: .principal) { DateRangeControl(range: $range) }
        }
        .onAppear(perform: reload)
        .onChange(of: range) {
            unit = Stats.dayCount(range) <= 1 ? .hour : .day
            reload()
        }
        .onChange(of: tracker.revision) {
            if range.contains(.now), abs(tracker.revision - loadedRevision) >= 30 { reload() }
        }
    }

    // MARK: Data

    private func reload() {
        loadedRevision = tracker.revision
        let end = min(range.end, .now)
        let events = end > range.start ? ((try? tracker.db?.events(from: range.start, to: end)) ?? []) : []
        data = StatsData(events: events, range: range, planned: plannedIntervals(until: end), calendarAuthorized: calendar.authorized)
    }

    private func plannedIntervals(until end: Date) -> [DateInterval] {
        guard calendar.authorized, end > range.start else { return [] }
        let pred = calendar.store.predicateForEvents(withStart: range.start, end: end, calendars: nil)
        return calendar.store.events(matching: pred)
            .filter { !$0.isAllDay && $0.url?.absoluteString.hasPrefix(CalendarSync.marker) != true }
            .compactMap { e in
                let s = max(e.startDate, range.start), t = min(e.endDate, end)
                return t > s ? DateInterval(start: s, end: t) : nil
            }
    }

    // MARK: Layout

    private var dashboard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("الإحصائيات: \(durationText(data.total))").font(Typo.heading(22))
            HStack(alignment: .top, spacing: 12) {
                Grid(horizontalSpacing: 12, verticalSpacing: 12) {
                    GridRow { totalTile; weekdayTile; hoursTile }
                    GridRow { focusTile; plannedTile; appCountTile }
                }
                .frame(maxWidth: .infinity)
                perAppChart.frame(maxWidth: .infinity)
            }
            HStack(alignment: .top, spacing: 12) {
                StatsDonutCard(title: "التطبيقات", symbol: "app", donut: data.appsDonut, list: data.appsList, isApp: true)
                StatsDonutCard(title: "المواقع", symbol: "globe", donut: data.sitesDonut, list: data.sitesList, isApp: false,
                               emptyText: tracker.trackBrowserURLs ? "لا توجد مواقع في هذه الفترة" : "تتبع المواقع متوقف. شغّله من الإعدادات.")
            }
        }
    }

    private var totalTile: some View {
        StatsTile(title: "الوقت على الجهاز") {
            Text(durationText(data.total)).font(.system(size: 28, weight: .semibold)).monospacedDigit()
            Text("\(durationText(data.total / Double(data.days))) لكل يوم").foregroundStyle(.secondary)
        }
    }

    private var weekdayTile: some View {
        StatsTile(title: "أكثر الأيام") {
            if data.days < 7 {
                StatsTileEmpty(text: "اختر 7 أيام على الأقل ليظهر هذا الرسم")
            } else {
                Chart {
                    ForEach(data.weekdays, id: \.weekday) { d in
                        BarMark(x: .value("اليوم", d.label), y: .value("ساعات", d.duration / 3600))
                            .foregroundStyle(Color.accentColor)
                    }
                    if let sel = hoverDay, let d = data.weekdays.first(where: { $0.label == sel }) {
                        hoverRule(sel, HoverCard(title: sel, rows: [(.accentColor, String(localized: "على الجهاز"), durationText(d.duration))]))
                    }
                }
                .chartXSelection(value: $hoverDay)
                .chartYAxis(.hidden)
                .chartXAxis { AxisMarks { AxisValueLabel().font(.caption2) } }
            }
        }
    }

    private var hoursTile: some View {
        StatsTile(title: "أكثر الساعات") {
            Chart {
                ForEach(Array(data.hours.enumerated()), id: \.offset) { h in
                    BarMark(x: .value("الساعة", h.offset), y: .value("ساعات", h.element / 3600))
                        .foregroundStyle(Color.accentColor)
                }
                if let sel = hoverHour, data.hours.indices.contains(sel) {
                    hoverRule(sel, HoverCard(title: String(format: "%02d:00–%02d:00", sel, (sel + 1) % 24),
                                             rows: [(.accentColor, String(localized: "على الجهاز"), durationText(data.hours[sel]))]))
                }
            }
            .chartXSelection(value: $hoverHour)
            .chartXScale(domain: 0...23)
            .chartYAxis(.hidden)
            .chartXAxis { AxisMarks(values: [0, 6, 12, 18]) { AxisValueLabel().font(.caption2) } }
        }
    }

    private var focusTile: some View {
        StatsTile(title: "أطول جلسة تركيز") {
            if let s = data.longest, s.duration >= 60 {
                Text(durationText(s.duration)).font(.system(size: 28, weight: .semibold)).monospacedDigit()
                Text(s.appName).lineLimit(1)
                Text("\(dayLabel(s.start)) \(clockFormatter.string(from: s.start))–\(clockFormatter.string(from: s.end))")
                    .font(.caption).foregroundStyle(.secondary).monospacedDigit()
            } else {
                Text("—").font(.system(size: 28, weight: .semibold))
            }
        }
    }

    private var plannedTile: some View {
        StatsTile(title: "المخطط مقابل الفعلي") {
            if !data.calendarAuthorized {
                Text("—").font(.system(size: 28, weight: .semibold))
                Text("التقويم غير مربوط. اربطه من شاشة الصلاة.").font(.caption).foregroundStyle(.secondary)
            } else if let c = data.coverage {
                Text(c, format: .percent.precision(.fractionLength(0)))
                    .font(.system(size: 28, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(c >= 0.5 ? Color.green : Color.orange)
                Text("من وقت مواعيدك كنت تعمل فيه على الجهاز").font(.caption).foregroundStyle(.secondary)
            } else {
                Text("—").font(.system(size: 28, weight: .semibold))
                Text("لا توجد مواعيد في التقويم خلال هذه الفترة").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private var appCountTile: some View {
        StatsTile(title: "عدد التطبيقات") {
            Text(verbatim: "\(data.appCount)").font(.system(size: 28, weight: .semibold)).monospacedDigit()
            Text(data.appCount == 1 ? "تطبيق واحد" : "تطبيقات استخدمتها").foregroundStyle(.secondary)
        }
    }

    private var perAppChart: some View {
        let bars = unit == .hour ? data.barsHour : data.barsDay
        let legend = data.legend
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("الوقت لكل تطبيق").font(.headline)
                Spacer()
                Text("لكل").foregroundStyle(.secondary)
                Picker("لكل", selection: $unit) {
                    ForEach(ChartUnit.allCases, id: \.self) { Text($0.title) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 120)
            }
            Chart {
                ForEach(bars) { b in
                    BarMark(x: .value("الوقت", b.bucket, unit: unit == .hour ? .hour : .day),
                            y: .value("ساعات", b.duration / 3600))
                        .foregroundStyle(by: .value("التطبيق", b.label))
                }
                if let sel = hoverBar {
                    let cal = Calendar.current
                    let same = bars.filter { unit == .hour ? cal.isDate($0.bucket, equalTo: sel, toGranularity: .hour) : cal.isDate($0.bucket, inSameDayAs: sel) }
                        .sorted { $0.duration > $1.duration }
                    if let first = same.first {
                        hoverRule(first.bucket, HoverCard(title: unit == .hour ? clockFormatter.string(from: first.bucket) : relativeDay(first.bucket, time: false),
                                                           rows: same.prefix(6).map { b in (legend.first(where: { l in l.label == b.label })?.color ?? .secondary, b.label, durationText(b.duration)) }))
                    }
                }
            }
            .chartXSelection(value: $hoverBar)
            .chartForegroundStyleScale(domain: legend.map(\.label), range: legend.map(\.color))
            .chartLegend(position: .bottom, alignment: .leading)
            .chartYAxisLabel("ساعات")
            .frame(minHeight: 240)
        }
        .padding(12)
        .frame(height: 312)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func dayLabel(_ d: Date) -> String {
        let c = Calendar.current
        if c.isDateInToday(d) { return String(localized: "اليوم") }
        if c.isDateInYesterday(d) { return String(localized: "أمس") }
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEEE d/M"
        return f.string(from: d)
    }
}

/// Everything the dashboard shows, computed once per reload.
struct StatsData {
    struct Weekday { var weekday: Int; var label: String; var duration: TimeInterval }
    struct LegendItem { var label: String; var color: Color }

    var total: TimeInterval = 0
    var days = 1
    var weekdays: [Weekday] = []
    var hours: [TimeInterval] = Array(repeating: 0, count: 24)
    var longest: Stats.Session?
    var coverage: Double?
    var calendarAuthorized = false
    var appCount = 0
    var barsHour: [Stats.Bar] = []
    var barsDay: [Stats.Bar] = []
    var legend: [LegendItem] = []
    var appsDonut: [Stats.Slice] = []
    var appsList: [Stats.Slice] = []
    var sitesDonut: [Stats.Slice] = []
    var sitesList: [Stats.Slice] = []

    init() {}

    init(events: [ActivityEvent], range: DateInterval, planned: [DateInterval], calendarAuthorized: Bool, calendar: Calendar = .current) {
        total = Stats.total(events)
        days = Stats.dayCount(range, calendar: calendar)
        let byDay = Stats.byWeekday(events, calendar: calendar)
        let f = DateFormatter(); f.locale = AppLanguage.locale
        let names = f.shortWeekdaySymbols ?? []
        weekdays = Stats.orderedWeekdays(calendar: calendar).map {
            Weekday(weekday: $0, label: names.indices.contains($0 - 1) ? names[$0 - 1] : "\($0)", duration: byDay[$0] ?? 0)
        }
        hours = Stats.byHour(events, calendar: calendar)
        longest = Stats.longestSession(events)
        self.calendarAuthorized = calendarAuthorized
        coverage = calendarAuthorized ? Stats.plannedCoverage(planned: planned, tracked: events) : nil
        appCount = Set(events.map(\.bundleID)).count
        barsHour = Stats.perApp(events, unit: .hour, calendar: calendar)
        barsDay = Stats.perApp(events, unit: .day, calendar: calendar)
        legend = Stats.topApps(events, top: 6).map {
            LegendItem(label: $0.label, color: $0.key == Stats.otherLabel ? Color.secondary : appColor($0.key))
        }
        appsDonut = Stats.topApps(events, top: 8)
        appsList = Stats.topApps(events, top: 50)
        sitesDonut = Stats.topSites(events, top: 8)
        sitesList = Stats.topSites(events, top: 50)
    }
}

// MARK: - Building blocks

private struct StatsTile<Content: View>: View {
    let title: LocalizedStringKey
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) { content }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
        .padding(12)
        .frame(minWidth: 150, maxWidth: .infinity, minHeight: 150, maxHeight: 150, alignment: .topLeading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }
}

private struct StatsTileEmpty: View {
    let text: LocalizedStringKey
    var body: some View {
        Text(text)
            .font(.callout).foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Donut + ranked list (Timing's Applications / Projects cards).
private struct StatsDonutCard: View {
    let title: LocalizedStringKey
    let symbol: String
    let donut: [Stats.Slice]
    let list: [Stats.Slice]
    let isApp: Bool
    var emptyText: LocalizedStringKey = "لا شيء"

    private func color(_ s: Stats.Slice) -> Color { s.key == Stats.otherLabel ? .secondary : appColor(s.key) }
    @State private var hoverSlice: Double?
    /// The slice under the mouse (angle selection gives a running total).
    private var selectedSlice: Stats.Slice? {
        guard let v = hoverSlice else { return nil }
        var acc = 0.0
        for s in donut { acc += s.duration; if v <= acc { return s } }
        return nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: symbol).font(.headline)
            if list.isEmpty {
                StatsTileEmpty(text: emptyText)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    Chart(donut) { s in
                        SectorMark(angle: .value("المدة", s.duration), innerRadius: .ratio(0.62), angularInset: 1)
                            .foregroundStyle(color(s))
                            .opacity(hoverSlice == nil || selectedSlice?.id == s.id ? 1 : 0.4)
                    }
                    .chartAngleSelection(value: $hoverSlice)
                    .chartBackground { _ in
                        if let s = selectedSlice {
                            VStack(spacing: 1) {
                                Text(s.label).font(.caption2.weight(.semibold)).lineLimit(1)
                                Text(durationText(s.duration)).font(.caption).monospacedDigit()
                                Text("\(Int(s.duration / max(1, donut.reduce(0) { $0 + $1.duration }) * 100))%").font(.caption2).foregroundStyle(.secondary)
                            }
                            .frame(width: 80)
                        }
                    }
                    .frame(width: 140, height: 140)
                    ScrollView {
                        VStack(spacing: 6) {
                            ForEach(list) { s in row(s) }
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 220, maxHeight: 220, alignment: .topLeading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ s: Stats.Slice) -> some View {
        HStack(spacing: 8) {
            RoundedRectangle(cornerRadius: 2).fill(color(s)).frame(width: 9, height: 9)
            if isApp, s.key != Stats.otherLabel, let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: s.key) {
                Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 16, height: 16)
            }
            Text(s.label).lineLimit(1)
            Spacer()
            Text(durationText(s.duration)).monospacedDigit().foregroundStyle(.secondary)
        }
        .font(.callout)
    }
}
