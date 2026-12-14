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

    /// Days begin after Fajr (WorkDay): «اليوم» at 02:00 is still yesterday's day, until Fajr.
    func range(now: Date = .now, calendar: Calendar = .current) -> DateInterval {
        let today = WorkDay.label(now, calendar: calendar)
        func days(_ from: Int, _ count: Int) -> DateInterval {
            let s = calendar.date(byAdding: .day, value: from, to: today)!
            return WorkDay.span(from: s, to: calendar.date(byAdding: .day, value: count, to: s)!, calendar: calendar)
        }
        func whole(_ i: DateInterval) -> DateInterval { WorkDay.span(from: i.start, to: i.end, calendar: calendar) }
        switch self {
        case .today: return days(0, 1)
        case .yesterday: return days(-1, 1)
        case .thisWeek: return whole(calendar.dateInterval(of: .weekOfYear, for: today)!)
        case .lastWeek:
            let w = calendar.dateInterval(of: .weekOfYear, for: today)!
            return whole(calendar.dateInterval(of: .weekOfYear, for: w.start.addingTimeInterval(-3600))!)
        case .thisMonth: return whole(calendar.dateInterval(of: .month, for: today)!)
        case .last7: return days(-6, 7)
        case .last30: return days(-29, 30)
        }
    }

    /// Preset name when the range matches one, otherwise "d MMMM – d MMMM".
    static func title(for range: DateInterval, now: Date = .now, calendar: Calendar = .current) -> String {
        if let p = allCases.first(where: { $0.range(now: now, calendar: calendar) == range }) { return p.title }
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.calendar = calendar
        let l = WorkDay.labels(of: range, calendar: calendar)
        let first = l.from, last = calendar.date(byAdding: .day, value: -1, to: l.to)!
        if first == last {
            f.dateFormat = "EEEE d MMMM"
            return f.string(from: first)
        }
        let sameYear = calendar.component(.year, from: first) == calendar.component(.year, from: last)
        f.dateFormat = sameYear ? "d MMMM" : "d MMMM yyyy"
        let a = f.string(from: first)
        f.dateFormat = "d MMMM yyyy"
        return "\(a) – \(f.string(from: last))"
    }
}

extension DateInterval {
    /// Moves the range one step back (-1) or forward (+1): whole months move by a month, anything else by its own length in days.
    func shifted(_ direction: Int, calendar: Calendar = .current) -> DateInterval {
        let l = WorkDay.labels(of: self, calendar: calendar)
        if let m = calendar.dateInterval(of: .month, for: l.from), m.start == l.from, m.end == l.to {
            let s = calendar.date(byAdding: .month, value: direction, to: l.from)!
            let nm = calendar.dateInterval(of: .month, for: s)!
            return WorkDay.span(from: nm.start, to: nm.end, calendar: calendar)
        }
        let n = Stats.dayCount(self, calendar: calendar)
        let s = calendar.date(byAdding: .day, value: direction * n, to: l.from)!
        let e = calendar.date(byAdding: .day, value: direction * n, to: l.to)!
        return WorkDay.span(from: s, to: e, calendar: calendar)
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
        Binding(get: { WorkDay.labels(of: range).from }, set: { v in
            let s = cal.startOfDay(for: v)
            let to = WorkDay.labels(of: range).to
            range = WorkDay.span(from: s, to: max(to, cal.date(byAdding: .day, value: 1, to: s)!))
        })
    }

    private var to: Binding<Date> {
        Binding(get: { cal.date(byAdding: .day, value: -1, to: WorkDay.labels(of: range).to)! }, set: { v in
            let d = cal.startOfDay(for: v)
            range = WorkDay.span(from: min(WorkDay.labels(of: range).from, d), to: cal.date(byAdding: .day, value: 1, to: d)!)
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
    @Store private var tracker: ActivityTracker
    @Store private var calendar: CalendarSync
    @State private var hoverDay: String?
    @State private var hoverHour: Double?
    @State private var hoverBar: Date?
    @State private var hoverAppHour: String?
    @State private var hoverApp: String?

    /// How the per-app card splits the time: the whole period, per day, or per hour of the day.
    enum ChartUnit: String, CaseIterable { case all, day, hour
        var title: String {
            switch self {
            case .all: String(localized: "الكل")
            case .day: String(localized: "يوم")
            case .hour: String(localized: "ساعة")
            }
        }
    }

    @State private var range = DateRangePreset.last7.range()
    @State private var data = StatsData()
    /// Inside the assistant's chat: the same dashboard for a fixed period, stacked for the narrow column,
    /// without its own scroll view or toolbar.
    var embeddedRange: DateInterval? = nil
    @State private var loadedRevision = 0
    /// `--chart-unit day|hour` (hidden launch argument) opens the per-app card on that split, for screenshots.
    @State private var unit: ChartUnit = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--chart-unit"), i + 1 < a.count, let u = ChartUnit(rawValue: a[i + 1]) { return u }
        return .all
    }()

    var body: some View {
        if let fixed = embeddedRange { embedded(fixed) } else { screen }
    }

    @ViewBuilder private func embedded(_ fixed: DateInterval) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if data.total > 0 {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow { totalTile; weekdayTile; hoursTile }
                    GridRow { focusTile; plannedTile; appCountTile }
                }
                perAppChart
                StatsRankCard(title: "التطبيقات", symbol: "app", list: data.appsList, total: data.total, isApp: true)
                if !data.sitesList.isEmpty {
                    StatsRankCard(title: "المواقع", symbol: "globe", list: data.sitesList, total: data.sitesTotal, isApp: false)
                }
            }
        }
        .onAppear { range = fixed; reload() }
    }

    private var screen: some View {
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
        .onChange(of: range) { reload() }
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
                StatsRankCard(title: "التطبيقات", symbol: "app", list: data.appsList, total: data.total, isApp: true)
                StatsRankCard(title: "المواقع", symbol: "globe", list: data.sitesList, total: data.sitesTotal, isApp: false,
                              emptyText: tracker.trackBrowserURLs ? "لا توجد مواقع في هذه الفترة" : "تتبع المواقع متوقف. شغّله من الإعدادات.")
            }
        }
    }

    private var totalTile: some View {
        StatsTile(title: "الوقت على الجهاز") {
            Text(durationText(data.total)).font(.system(size: 28, weight: .semibold)).monospacedDigit()
            Text("\(durationText(data.total / Double(data.days))) لكل يوم").foregroundStyle(.secondary)
            if data.activeDays < data.days {
                Text("سُجّل نشاط في \(data.activeDays) من \(data.days) أيام").font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    /// Seven columns (the week, left to right), the busiest day in full colour and named above.
    private var weekdayTile: some View {
        StatsTile(title: "أكثر الأيام") {
            if data.days < 7 {
                StatsTileEmpty(text: "اختر 7 أيام على الأقل ليظهر هذا الرسم")
            } else {
                let peak = data.weekdays.max { $0.duration < $1.duration }
                if let peak, peak.duration > 0 {
                    Text("\(fullWeekday(peak.weekday)) · \(durationText(peak.duration))").font(.caption.weight(.semibold))
                }
                Chart {
                    ForEach(data.weekdays, id: \.weekday) { d in
                        BarMark(x: .value("اليوم", d.label), y: .value("ساعات", d.duration / 3600), width: .ratio(0.62))
                            .foregroundStyle(ChartPalette.primary.opacity(d.weekday == peak?.weekday ? 1 : 0.4))
                            .cornerRadius(3)
                    }
                    if let sel = hoverDay, let d = data.weekdays.first(where: { $0.label == sel }) {
                        hoverRule(sel, HoverCard(title: fullWeekday(d.weekday), rows: [(ChartPalette.primary, String(localized: "على الجهاز"), durationText(d.duration))]))
                    }
                }
                .hoverCategory($hoverDay, data.weekdays.map(\.label))
                .chartYAxis(.hidden)
                .chartXAxis { AxisMarks { AxisValueLabel().font(.caption2) } }
                .environment(\.layoutDirection, .leftToRight)
                if data.activeDays <= 1 {
                    Text("بيانات يوم واحد فقط حتى الآن").font(.caption2).foregroundStyle(.secondary)
                }
            }
        }
    }

    /// 24 columns, 0 → 23 left to right, the peak hour in full colour and named above.
    private var hoursTile: some View {
        StatsTile(title: "أكثر الساعات") {
            let peak = data.hours.indices.max { data.hours[$0] < data.hours[$1] }
            if let peak, data.hours[peak] > 0 {
                Text("\(hourRange(peak)) · \(durationText(data.hours[peak]))").font(.caption.weight(.semibold)).monospacedDigit()
            }
            // Numeric x (hour h spans h…h+1) so the 0/6/12/18 labels are never squeezed into one thin column.
            Chart {
                RuleMark(y: .value("ساعات", 0)).foregroundStyle(Color.secondary.opacity(0.3)).lineStyle(StrokeStyle(lineWidth: 1))
                ForEach(hourColumns(peak: peak)) { c in
                    RectangleMark(xStart: .value("الساعة", c.x0), xEnd: .value("الساعة", c.x1), yStart: .value("ساعات", 0.0), yEnd: .value("ساعات", c.hours))
                        .foregroundStyle(c.color)
                        .cornerRadius(2)
                }
                if let sel = hoverHour, data.hours.indices.contains(Int(sel)) {
                    let h = Int(sel)
                    hoverRule(Double(h) + 0.5, HoverCard(title: hourRange(h), rows: [(ChartPalette.primary, String(localized: "على الجهاز"), durationText(data.hours[h]))]))
                }
            }
            .hoverNumber($hoverHour, in: 0...24)
            .chartXScale(domain: 0...24)
            .chartYAxis(.hidden)
            .chartXAxis {
                AxisMarks(values: [0.5, 6.5, 12.5, 18.5]) { v in
                    AxisValueLabel { Text(verbatim: "\(Int(v.as(Double.self) ?? 0))").font(.caption2).monospacedDigit() }
                }
            }
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    struct HourColumn: Identifiable { var id: Int; var x0: Double; var x1: Double; var hours: Double; var color: Color }
    private func hourColumns(peak: Int?) -> [HourColumn] {
        (0..<24).filter { data.hours[$0] > 0 }.map { h in
            HourColumn(id: h, x0: Double(h) + 0.15, x1: Double(h) + 0.85, hours: data.hours[h] / 3600,
                       color: ChartPalette.primary.opacity(h == peak ? 1 : 0.4))
        }
    }

    /// "12:00–13:00", kept left to right inside Arabic text.
    private func hourRange(_ h: Int) -> String { "\u{2066}" + String(format: "%02d:00–%02d:00", h, (h + 1) % 24) + "\u{2069}" }

    private var focusTile: some View {
        StatsTile(title: "أطول جلسة تركيز") {
            if let s = data.longest, s.duration >= 60 {
                Text(durationText(s.duration)).font(.system(size: 28, weight: .semibold)).monospacedDigit()
                Text(s.appName).lineLimit(1)
                Text("\(dayLabel(s.start)) \("\u{2066}" + clockFormatter.string(from: s.start) + "–" + clockFormatter.string(from: s.end) + "\u{2069}")")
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

    // MARK: Per-app card

    /// With one day of data, a per-day chart is one meaningless block: show that day's ranking instead.
    private var effectiveUnit: ChartUnit { unit == .day && data.activeDays <= 1 ? .all : unit }

    private var perAppChart: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("الوقت لكل تطبيق").font(.headline)
                Spacer()
                Picker("التقسيم", selection: $unit) {
                    ForEach(ChartUnit.allCases, id: \.self) { Text($0.title) }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 170)
            }
            Group {
                if unit == .day && data.activeDays <= 1 {
                    Label("بيانات يوم واحد فقط حتى الآن، فهذا ترتيب التطبيقات في ذلك اليوم.", systemImage: "info.circle")
                } else {
                    switch effectiveUnit {
                    case .all: Text("مجموع الوقت لكل تطبيق في الفترة")
                    case .day: Text("الوقت في كل يوم، مقسّمًا حسب التطبيق")
                    case .hour: Text(data.days > 1 ? "الوقت في كل ساعة من اليوم (مجموع أيام الفترة)" : "الوقت في كل ساعة، مقسّمًا حسب التطبيق")
                    }
                }
            }
            .font(.caption).foregroundStyle(.secondary)
            switch effectiveUnit {
            case .all: rankedAppsChart
            case .day: perDayChart
            case .hour: perHourChart
            }
        }
        .padding(12)
        .frame(height: 312, alignment: .top)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    /// Horizontal ranked bars, the value written at the end of each bar.
    private var rankedAppsChart: some View {
        let total = max(1, data.total)
        return Chart {
            ForEach(Array(data.ranked.enumerated()), id: \.element.key) { i, s in
                BarMark(x: .value("ساعات", s.duration / 3600), y: .value("التطبيق", s.label), height: .ratio(0.62))
                    .foregroundStyle(s.key == Stats.otherLabel ? ChartPalette.other : ChartPalette.color(rank: i))
                    .cornerRadius(3)
                    .opacity(hoverApp == nil || hoverApp == s.label ? 1 : 0.45)
                    .annotation(position: .trailing, spacing: 6) {
                        Text("\(durationText(s.duration)) · \(Text(s.duration / total, format: .percent.precision(.fractionLength(0))))")
                            .font(.caption).monospacedDigit().foregroundStyle(.secondary)
                    }
            }
        }
        .hoverCategory($hoverApp, data.ranked.map(\.label), vertical: true)
        .chartXAxis(.hidden)
        .chartXScale(domain: 0...(data.ranked.map(\.duration).max() ?? 1) / 3600 * 1.3)
        .chartYAxis { AxisMarks { AxisValueLabel().font(.callout) } }
        .frame(maxHeight: .infinity)
    }

    private var legendGrid: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), spacing: 8, alignment: .leading)], alignment: .leading, spacing: 4) {
            ForEach(data.legend, id: \.label) { l in LegendChip(color: l.color, label: l.label, value: durationText(l.total)) }
        }
    }

    /// Columns per day (the whole period on the axis), stacked by the top apps + «غير ذلك», total on top.
    private var perDayChart: some View {
        let colors = data.legend
        let cal = Calendar.current
        return VStack(alignment: .leading, spacing: 6) {
            Chart {
                ForEach(data.barsDay) { b in
                    BarMark(x: .value("اليوم", b.bucket, unit: .day), y: .value("ساعات", b.duration / 3600), width: .ratio(0.6))
                        .foregroundStyle(by: .value("التطبيق", b.label))
                }
                ForEach(data.dayTotals, id: \.day) { t in
                    PointMark(x: .value("اليوم", t.day, unit: .day), y: .value("ساعات", t.total / 3600))
                        .opacity(0)
                        .annotation(position: .top, spacing: 2) {
                            Text(durationText(t.total)).font(.caption2).monospacedDigit().foregroundStyle(.secondary)
                        }
                }
                if let sel = hoverBar {
                    let same = data.barsDay.filter { cal.isDate($0.bucket, inSameDayAs: sel) }.sorted { $0.duration > $1.duration }
                    if let first = same.first {
                        hoverRule(first.bucket, HoverCard(title: relativeDay(first.bucket, time: false),
                                                          rows: same.map { b in (colors.first { $0.label == b.label }?.color ?? .secondary, b.label, durationText(b.duration)) },
                                                          note: String(localized: "المجموع: \(durationText(same.reduce(0) { $0 + $1.duration }))")))
                    }
                }
            }
            .hoverDate($hoverBar, in: data.range.start...max(data.range.end, data.range.start.addingTimeInterval(60)))
            .chartXScale(domain: data.range.start...data.range.end)
            .chartXAxis {
                AxisMarks(values: .stride(by: .day, count: max(1, data.days / 7))) { v in
                    AxisValueLabel {
                        if let d = v.as(Date.self) {
                            Text(data.days <= 8 ? "\(shortWeekday(cal.component(.weekday, from: d))) \(cal.component(.day, from: d))" : "\(cal.component(.day, from: d))/\(cal.component(.month, from: d))")
                                .font(.caption2)
                        }
                    }
                }
            }
            .chartYAxis { hoursAxis() }
            .chartForegroundStyleScale(domain: colors.map(\.label), range: colors.map(\.color))
            .chartLegend(.hidden)
            .environment(\.layoutDirection, .leftToRight)
            legendGrid
        }
    }

    /// 24 columns (0 → 23, left to right) stacked by app.
    private var perHourChart: some View {
        let colors = data.legend
        return VStack(alignment: .leading, spacing: 6) {
            Chart {
                ForEach(data.hourApps) { b in
                    BarMark(x: .value("الساعة", String(b.hour)), y: .value("ساعات", b.duration / 3600), width: .ratio(0.7))
                        .foregroundStyle(by: .value("التطبيق", b.label))
                }
                if let sel = hoverAppHour, let h = Int(sel) {
                    let same = data.hourApps.filter { $0.hour == h }.sorted { $0.duration > $1.duration }
                    if !same.isEmpty {
                        hoverRule(sel, HoverCard(title: hourRange(h),
                                                 rows: same.map { b in (colors.first { $0.label == b.label }?.color ?? .secondary, b.label, durationText(b.duration)) },
                                                 note: String(localized: "المجموع: \(durationText(same.reduce(0) { $0 + $1.duration }))")))
                    }
                }
            }
            .hoverCategory($hoverAppHour, (0..<24).map(String.init))
            .chartXScale(domain: (0..<24).map(String.init))
            .chartXAxis { AxisMarks(values: ["0", "3", "6", "9", "12", "15", "18", "21"]) { AxisTick(); AxisValueLabel().font(.caption2) } }
            .chartYAxis { hoursAxis() }
            .chartForegroundStyleScale(domain: colors.map(\.label), range: colors.map(\.color))
            .chartLegend(.hidden)
            .environment(\.layoutDirection, .leftToRight)
            legendGrid
        }
    }

    private func dayLabel(_ d: Date) -> String {
        let c = Calendar.current
        let today = WorkDay.label(.now)
        if c.startOfDay(for: d) == today { return String(localized: "اليوم") }
        if c.startOfDay(for: d) == c.date(byAdding: .day, value: -1, to: today) { return String(localized: "أمس") }
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEEE d/M"
        return f.string(from: d)
    }
}

/// Everything the dashboard shows, computed once per reload.
struct StatsData {
    struct Weekday { var weekday: Int; var label: String; var duration: TimeInterval }
    struct LegendItem { var key: String; var label: String; var color: Color; var total: TimeInterval }
    struct HourApp: Identifiable { var hour: Int; var key: String; var label: String; var duration: TimeInterval; var id: String { "\(hour)|\(key)" } }

    var range = DateInterval()
    var total: TimeInterval = 0
    var days = 1
    /// Days in the range that have any tracked time.
    var activeDays = 0
    var weekdays: [Weekday] = []
    var hours: [TimeInterval] = Array(repeating: 0, count: 24)
    var longest: Stats.Session?
    var coverage: Double?
    var calendarAuthorized = false
    var appCount = 0
    /// Top apps + «غير ذلك», in rank order (the colours of every per-app chart come from this order).
    var ranked: [Stats.Slice] = []
    var barsDay: [Stats.Bar] = []
    var dayTotals: [(day: Date, total: TimeInterval)] = []
    var hourApps: [HourApp] = []
    var legend: [LegendItem] = []
    var appsList: [Stats.Slice] = []
    var sitesList: [Stats.Slice] = []
    var sitesTotal: TimeInterval = 0

    init() {}

    init(events all: [ActivityEvent], range: DateInterval, planned: [DateInterval], calendarAuthorized: Bool, calendar: Calendar = .current) {
        // Time away from the computer (sleep, prayer, food… added in «وش سويت؟») is not time on the device.
        let events = all.filter { $0.bundleID != ActivityLabels.manualBundle }
        self.range = range
        total = Stats.total(events)
        days = Stats.dayCount(range, calendar: calendar)
        let byDay = Stats.byWeekday(events, calendar: calendar)
        weekdays = Stats.orderedWeekdays(calendar: calendar).map {
            Weekday(weekday: $0, label: shortWeekday($0), duration: byDay[$0] ?? 0)
        }
        hours = Stats.byHour(events, calendar: calendar)
        longest = Stats.longestSession(events)
        self.calendarAuthorized = calendarAuthorized
        coverage = calendarAuthorized ? Stats.plannedCoverage(planned: planned, tracked: events) : nil
        appCount = Set(events.map(\.bundleID)).count

        let top = ChartPalette.named
        ranked = Stats.topApps(events, top: top)
        let rank = Dictionary(uniqueKeysWithValues: ranked.enumerated().map { ($0.element.key, $0.offset) })
        legend = ranked.enumerated().map { i, s in
            LegendItem(key: s.key, label: s.label, color: s.key == Stats.otherLabel ? ChartPalette.other : ChartPalette.color(rank: i), total: s.duration)
        }
        // Biggest app at the bottom of each stack, «غير ذلك» on top.
        let order: (Stats.Bar, Stats.Bar) -> Bool = { a, b in (rank[a.key] ?? 99) < (rank[b.key] ?? 99) }
        barsDay = Stats.perApp(events, unit: .day, top: top, calendar: calendar).sorted { $0.bucket != $1.bucket ? $0.bucket < $1.bucket : order($0, $1) }
        dayTotals = Dictionary(grouping: barsDay, by: \.bucket).map { ($0.key, $0.value.reduce(0) { $0 + $1.duration }) }.sorted { $0.0 < $1.0 }
        activeDays = dayTotals.filter { $0.total >= 60 }.count
        var perHour: [String: HourApp] = [:]
        for b in Stats.perApp(events, unit: .hour, top: top, calendar: calendar) {
            let h = calendar.component(.hour, from: b.bucket)
            perHour["\(h)|\(b.key)", default: HourApp(hour: h, key: b.key, label: b.label, duration: 0)].duration += b.duration
        }
        hourApps = perHour.values.sorted { $0.hour != $1.hour ? $0.hour < $1.hour : (rank[$0.key] ?? 99) < (rank[$1.key] ?? 99) }

        appsList = Stats.topApps(events, top: 50)
        sitesList = Stats.topSites(events, top: 50)
        sitesTotal = sitesList.reduce(0) { $0 + $1.duration }
    }
}

// MARK: - Building blocks

struct StatsTile<Content: View>: View {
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

struct StatsTileEmpty: View {
    let text: LocalizedStringKey
    var body: some View {
        Text(text)
            .font(.callout).foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Ranked list with a bar per row: name · bar · time · share. Apps keep the colours of the per-app chart
/// (top five), the rest are grey; sites are one colour (there is nothing to tell apart).
struct StatsRankCard: View {
    let title: LocalizedStringKey
    let symbol: String
    let list: [Stats.Slice]
    let total: TimeInterval
    let isApp: Bool
    var emptyText: LocalizedStringKey = "لا شيء"
    @State private var hover: String?

    private func color(_ i: Int, _ s: Stats.Slice) -> Color {
        guard isApp else { return ChartPalette.primary }
        return s.key == Stats.otherLabel ? ChartPalette.other : ChartPalette.color(rank: i)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                if !list.isEmpty {
                    Text(verbatim: "\(list.count) · \(durationText(total))").font(.caption).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if list.isEmpty {
                StatsTileEmpty(text: emptyText)
            } else {
                let maxD = max(1, list.first?.duration ?? 1)
                ScrollView {
                    VStack(spacing: 2) {
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, s in
                            row(s, color: color(i, s), share: s.duration / max(1, total), width: s.duration / maxD)
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, minHeight: 260, maxHeight: 260, alignment: .topLeading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func row(_ s: Stats.Slice, color: Color, share: Double, width: Double) -> some View {
        HStack(spacing: 8) {
            Group {
                if isApp, s.key == "waqt.manual" { AwayIcon(title: s.label, size: 16) }
                else if isApp, s.key != Stats.otherLabel { AppIcon(bundleID: s.key, size: 16) }
                else if !isApp { SiteIcon(domain: s.key, size: 16) }
                else { Color.clear }
            }
            .frame(width: 16, height: 16)
            Text(s.label).lineLimit(1).frame(width: 150, alignment: .leading)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(.quaternary.opacity(0.5))
                    Capsule().fill(color).frame(width: max(3, g.size.width * width))
                }
            }
            .frame(height: 6)
            Text(durationText(s.duration)).monospacedDigit().frame(width: 62, alignment: .trailing)
            Text(share, format: .percent.precision(.fractionLength(0))).monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 40, alignment: .trailing)
        }
        .font(.callout)
        .padding(.vertical, 3).padding(.horizontal, 4)
        .background(hover == s.id ? Color.primary.opacity(0.07) : .clear, in: RoundedRectangle(cornerRadius: 5))
        .onHover { hover = $0 ? s.id : (hover == s.id ? nil : hover) }
    }
}
