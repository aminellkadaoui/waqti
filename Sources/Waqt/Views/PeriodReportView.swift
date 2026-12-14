import AppKit
import Charts
import SwiftUI

/// Reports by period: day, week, month, quarter, year. Each shows the time on the device,
/// focus time and focus %, tasks done, the change from the previous period, a chart split
/// into smaller units (hours, days, weeks, months), focus progress over the period, and top
/// apps, sites and projects.
struct PeriodReportView: View {
    @Environment(ActivityTracker.self) private var tracker
    @Environment(FocusStore.self) private var focus
    @Environment(TaskStore.self) private var tasks
    @Environment(ProjectModel.self) private var projects
    @Environment(CalendarSync.self) private var calendar
    @Environment(PrayerStore.self) private var prayers
    @Environment(PrayerLogStore.self) private var prayerLog
    @Environment(PlanSlipStore.self) private var planSlips
    @State private var series: Set<Series> = [.focus, .distraction, .device]

    /// Lines the person can switch on and off in the trends chart.
    enum Series: String, CaseIterable, Identifiable {
        case device, focus, distraction, away, prayers
        var id: String { rawValue }
        var title: String {
            switch self {
            case .device: String(localized: "على الجهاز")
            case .focus: String(localized: "تركيز")
            case .distraction: String(localized: "تشتت")
            case .away: String(localized: "بعيد عن الجهاز")
            case .prayers: String(localized: "صلوات في وقتها")
            }
        }
        var color: Color { switch self { case .device: ChartPalette.primary; case .focus: ChartPalette.focus; case .distraction: ChartPalette.distraction; case .away: ChartPalette.other; case .prayers: ChartPalette.prayer } }
        func value(_ b: Bucket) -> Double {
            switch self {
            case .device: b.device / 3600; case .focus: b.focus / 3600; case .distraction: b.distraction / 3600
            case .away: b.away / 3600; case .prayers: Double(b.prayersOnTime)
            }
        }
    }

    enum Period: String, CaseIterable, Identifiable {
        case day, week, month, quarter, year
        var id: String { rawValue }
        var title: String {
            switch self {
            case .day: String(localized: "يومي")
            case .week: String(localized: "أسبوعي")
            case .month: String(localized: "شهري")
            case .quarter: String(localized: "ربع سنوي")
            case .year: String(localized: "سنوي")
            }
        }
        var component: Calendar.Component { switch self { case .day: .day; case .week: .weekOfYear; case .month: .month; case .quarter: .quarter; case .year: .year } }
        /// The unit each bar in the chart stands for.
        var unit: Calendar.Component { switch self { case .day: .hour; case .week, .month: .day; case .quarter: .weekOfYear; case .year: .month } }
    }

    struct Bucket: Identifiable { var id: Date { start }; var start: Date; var label: String; var device: Double; var focus: Double; var focusPct: Double?
        var distraction: Double = 0; var away: Double = 0; var prayersOnTime = 0; var prayersTotal = 0 }
    struct Summary {
        var device: TimeInterval = 0, focusOn: TimeInterval = 0, focusOff: TimeInterval = 0
        var sessions = 0, tasksDone = 0
        var buckets: [Bucket] = []
        var apps: [ActivityRow] = [], sites: [ActivityRow] = [], projects: [(String, TimeInterval)] = []
        var focusPct: Int? { focusOn + focusOff > 0 ? Int(focusOn / (focusOn + focusOff) * 100) : nil }
    }

    /// `--report-period day|week|month|quarter|year` (hidden, for snapshots) opens that period.
    @State private var period: Period = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--report-period"), i + 1 < a.count, let p = Period(rawValue: a[i + 1]) { return p }
        return .week
    }()
    @State private var anchor = Date()
    @State private var now = Summary()
    @State private var previous = Summary()
    @State private var showCustom = false
    @State private var hoverHours: String?
    @State private var hoverTrend: String?
    @State private var hoverFocus: String?
    @State private var hoverPrayers: String?

    private var interval: DateInterval { Calendar.current.dateInterval(of: period.component, for: anchor)! }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                kpis
                progressCard
                chartCard
                trendsCard
                focusCard
                WellbeingCard(interval: interval, period: period).id("wellbeing")
                HStack(alignment: .top, spacing: 12) {
                    rankCard("التطبيقات", rows: now.apps.map { ($0.title, $0.duration, $0.bundleID, nil) })
                    rankCard("المواقع", rows: now.sites.map { ($0.title, $0.duration, nil, $0.title) })
                    rankCard("المشاريع", rows: now.projects.map { ($0.0, $0.1, nil, nil) })
                }
            }
            .padding(20)
        }
        // For the assistant's feature check («هل أستخدم كل قوة التطبيق؟»): reports were opened.
        .onAppear { if !AppDelegate.snapshotRun { UserDefaults.standard.set(Date(), forKey: "assistant.reportsViewedAt") } }
        .task {
            // `--report-focus wellbeing` (hidden, for snapshots) scrolls to the «العافية» card.
            guard CommandLine.arguments.contains("--report-focus") else { return }
            try? await Task.sleep(for: .seconds(1))
            proxy.scrollTo("wellbeing", anchor: .top)
        }
        }
        .sheet(isPresented: $showCustom) {
            VStack(spacing: 0) {
                HStack { Spacer(); Button("إغلاق") { showCustom = false }.keyboardShortcut(.cancelAction) }.padding(10)
                ReportsView()
            }
            .frame(width: 980, height: 640)
            .environment(\.layoutDirection, AppLanguage.direction)
            .allStores()
        }
        .onAppear(perform: reload)
        .onChange(of: period) { reload() }
        .onChange(of: anchor) { reload() }
        .onChange(of: ActivityLabels.shared.revision) { reload() }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            Text("التقارير").screenTitle()
            Spacer()
            Picker("", selection: $period) { ForEach(Period.allCases) { Text($0.title).tag($0) } }
                .pickerStyle(.segmented).labelsHidden().frame(width: 360)
            HStack(spacing: 4) {
                Button { move(-1) } label: { Image(systemName: "chevron.backward") }
                Text(periodTitle(interval)).frame(minWidth: 150)
                Button { move(1) } label: { Image(systemName: "chevron.forward") }.disabled(interval.end > Date())
            }
            Button("تصدير…", action: export)
            Button("تقرير مخصص…") { showCustom = true }
        }
    }

    private func move(_ n: Int) { anchor = Calendar.current.date(byAdding: period.component, value: n, to: anchor) ?? anchor }

    // MARK: KPIs with change vs previous period

    private var kpis: some View {
        HStack(spacing: 10) {
            kpi("الوقت على الجهاز", durationText(now.device), change(now.device, previous.device))
            kpi("وقت التركيز", durationText(now.focusOn), change(now.focusOn, previous.focusOn))
            kpi("متوسط التركيز", now.focusPct.map { "\($0)%" } ?? "—", now.focusPct.flatMap { a in previous.focusPct.map { b in (a - b, "%") } }.map { String(localized: "\($0.0 >= 0 ? "+" : "")\($0.0) نقطة") })
            kpi("جلسات التركيز", "\(now.sessions)", nil)
            kpi("مهام أُنجزت", "\(now.tasksDone)", nil)
            kpi("تأجيلات", "\(planSlips.slips(from: interval.start, to: interval.end).count)", nil)
        }
    }

    private func change(_ a: Double, _ b: Double) -> String? {
        guard b > 60 else { return nil }
        let p = Int(((a - b) / b * 100).rounded())
        return String(localized: "\(p >= 0 ? "+" : "")\(p)% عن الفترة السابقة")
    }

    private func kpi(_ title: LocalizedStringKey, _ value: String, _ delta: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit()
            if let delta { Text(delta).font(.caption).foregroundStyle(delta.hasPrefix("-") ? .orange : .green) }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Charts

    /// Thinner bars when there are few of them, so a week doesn't turn into seven big blocks.
    private var barRatio: Double { now.buckets.count <= 7 ? 0.4 : 0.6 }

    /// Labels shown under the bars: all of them for a week, fewer for 24 hours or a month.
    private var axisLabels: [String] {
        let labels = now.buckets.map(\.label)
        return period.unit == .hour ? labels.enumerated().filter { $0.offset % 3 == 0 }.map(\.element) : thinnedLabels(labels, max: 10)
    }

    /// Each bar is the time on the device: its focus part in green, the rest in blue (stacked, so the top is the total).
    private var chartCard: some View {
        let rest = String(localized: "باقي الوقت على الجهاز"), focusName = String(localized: "تركيز")
        let totalFocus = now.buckets.reduce(0) { $0 + $1.focus }
        return GroupBox {
            VStack(alignment: .leading, spacing: 8) {
                Chart {
                    ForEach(now.buckets) { b in
                        BarMark(x: .value("الفترة", b.label), y: .value("ساعات", min(b.focus, b.device) / 3600), width: .ratio(barRatio))
                            .foregroundStyle(by: .value("النوع", focusName))
                        BarMark(x: .value("الفترة", b.label), y: .value("ساعات", max(0, b.device - b.focus) / 3600), width: .ratio(barRatio))
                            .foregroundStyle(by: .value("النوع", rest))
                    }
                    if let sel = hoverHours, let b = now.buckets.first(where: { $0.label == sel }) {
                        hoverRule(sel, HoverCard(title: hoverTitle(b), rows: [
                            (ChartPalette.primary, String(localized: "على الجهاز"), durationText(b.device)),
                            (ChartPalette.focus, String(localized: "تركيز"), durationText(b.focus)),
                            (ChartPalette.distraction, String(localized: "تشتت"), durationText(b.distraction)),
                        ], note: b.focusPct.map { String(localized: "نسبة التركيز في الجلسات: \(Int($0))%") }))
                    }
                }
                .hoverCategory($hoverHours, now.buckets.map(\.label))
                .chartXScale(domain: now.buckets.map(\.label))
                .chartXAxis { AxisMarks(values: axisLabels) { AxisValueLabel().font(.caption) } }
                .chartYAxis { hoursAxis() }
                .chartForegroundStyleScale(domain: [focusName, rest], range: [ChartPalette.focus, ChartPalette.primary.opacity(0.55)])
                .chartLegend(.hidden)
                .frame(height: 220)
                .environment(\.layoutDirection, .leftToRight)
                HStack(spacing: 16) {
                    LegendChip(color: ChartPalette.focus, label: focusName, value: durationText(totalFocus))
                    LegendChip(color: ChartPalette.primary.opacity(0.55), label: rest, value: durationText(max(0, now.device - totalFocus)))
                    Text("طول العمود = كل الوقت على الجهاز").font(.caption).foregroundStyle(.secondary)
                }
            }
        } label: { Text("الساعات في كل \(unitName)").font(.headline) }
    }

    /// One simple score out of 100 for the period:
    /// 50% focus share in sessions, 30% prayers on time, 20% time present (not away) during sessions.
    /// Compared with the previous period, and projected one period ahead at the same pace.
    static func score(_ s: Summary) -> Int? {
        let focusTotal = s.buckets.reduce(0) { $0 + $1.focus + $1.distraction }
        let focusPart = focusTotal > 0 ? s.buckets.reduce(0) { $0 + $1.focus } / focusTotal : nil
        let prayersTotal = s.buckets.reduce(0) { $0 + $1.prayersTotal }
        let prayerPart = prayersTotal > 0 ? Double(s.buckets.reduce(0) { $0 + $1.prayersOnTime }) / Double(prayersTotal) : nil
        let sessTotal = focusTotal + s.buckets.reduce(0) { $0 + $1.away }
        let presentPart = sessTotal > 0 ? focusTotal / sessTotal : nil
        let parts: [(Double?, Double)] = [(focusPart, 0.5), (prayerPart, 0.3), (presentPart, 0.2)]
        let used = parts.compactMap { p in p.0.map { ($0, p.1) } }
        guard !used.isEmpty else { return nil }
        let w = used.reduce(0) { $0 + $1.1 }
        return Int((used.reduce(0) { $0 + $1.0 * $1.1 } / w * 100).rounded())
    }

    private var progressCard: some View {
        let a = Self.score(now), b = Self.score(previous)
        return GroupBox {
            HStack(alignment: .center, spacing: 24) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("مؤشر التقدم").font(.caption).foregroundStyle(.secondary)
                    Text(a.map { "\($0)/100" } ?? "—").font(.system(size: 34, weight: .bold)).monospacedDigit()
                }
                if let a, let b {
                    let d = a - b
                    VStack(alignment: .leading, spacing: 4) {
                        Label(d >= 0 ? String(localized: "تتحسن: +\(d) نقطة عن الفترة السابقة") : String(localized: "تراجع: \(d) نقطة عن الفترة السابقة"),
                              systemImage: d >= 0 ? "arrow.up.right" : "arrow.down.right")
                            .foregroundStyle(d >= 0 ? .green : .orange).font(.headline)
                        Text("إذا استمررت بنفس الوتيرة: حوالي \(min(100, max(0, a + d)))/100 في الفترة القادمة.").foregroundStyle(.secondary)
                    }
                } else {
                    Text("ابدأ جلسات تركيز وسجّل صلواتك ليظهر مؤشر تقدمك ومقارنته بالفترة السابقة.").foregroundStyle(.secondary)
                }
                Spacer()
                Text("المؤشر = 50% نسبة التركيز في الجلسات + 30% الصلوات في وقتها + 20% الحضور أمام الجهاز أثناء الجلسات.")
                    .font(.caption).foregroundStyle(.secondary).frame(maxWidth: 260, alignment: .leading)
            }
        } label: { Text("هل تتطور؟").font(.headline) }
    }

    /// Trends: choose the lines (focus, distraction, device, away, prayers) and see if each goes up or down.
    /// Small totals (under an hour) read better in minutes than as 0.03 hours.
    private var trendInMinutes: Bool {
        let hourSeries = series.filter { $0 != .prayers }
        guard !hourSeries.isEmpty else { return false }
        // (prayers are counted, not timed: they have their own chart below the lines)
        let mx = now.buckets.flatMap { b in hourSeries.map { $0.value(b) } }.max() ?? 0
        return mx < 1
    }
    private func plotValue(_ s: Series, _ b: Bucket) -> Double {
        s != .prayers && trendInMinutes ? s.value(b) * 60 : s.value(b)
    }

    private var trendsCard: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    ForEach(Series.allCases) { s in
                        let on = series.contains(s)
                        Button { if on { series.remove(s) } else { series.insert(s) } } label: {
                            HStack(spacing: 6) {
                                Circle().fill(s.color).frame(width: 9, height: 9)
                                Text(s.title)
                                trend(s)
                            }
                            .padding(.horizontal, 10).padding(.vertical, 5)
                            .background(on ? s.color.opacity(0.22) : Color.primary.opacity(0.05), in: Capsule())
                            .opacity(on ? 1 : 0.6)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if !lineSeries.isEmpty {
                Chart {
                    ForEach(lineSeries) { s in
                        ForEach(now.buckets) { b in
                            LineMark(x: .value("الفترة", b.label), y: .value("القيمة", plotValue(s, b)), series: .value("السلسلة", s.title))
                                .foregroundStyle(s.color).interpolationMethod(.monotone)
                            PointMark(x: .value("الفترة", b.label), y: .value("القيمة", plotValue(s, b))).foregroundStyle(s.color).symbolSize(18)
                        }
                    }
                    // Drawn after the data so the hovered day never becomes the first category on the axis.
                    if let sel = hoverTrend, let b = now.buckets.first(where: { $0.label == sel }) {
                        hoverRule(sel, HoverCard(title: hoverTitle(b), rows: lineSeries.map { s in (s.color, s.title, durationText(s.value(b) * 3600)) }))
                    }
                }
                .chartXScale(domain: now.buckets.map(\.label))
                .chartXAxis { AxisMarks(values: axisLabels) { AxisValueLabel().font(.caption) } }
                .chartYAxis {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 4)) { v in
                        AxisGridLine().foregroundStyle(Color.secondary.opacity(0.18))
                        AxisValueLabel { Text(axisHours((v.as(Double.self) ?? 0) / (trendInMinutes ? 60 : 1))).font(.caption2).monospacedDigit() }
                    }
                }
                .hoverCategory($hoverTrend, now.buckets.map(\.label))
                .frame(height: 220)
                .environment(\.layoutDirection, .leftToRight)
                }
                if series.contains(.prayers) { prayersChart }
                Text("السهم يقارن هذه الفترة بالفترة السابقة. مرّر الفأرة على الرسم لترى القيم.").font(.caption).foregroundStyle(.secondary)
            }
        } label: { Text("الاتجاهات: هل تتحسن؟").font(.headline) }
        // `--fake-hover` (hidden, with --snapshot): shows the hover cards so their placement can be checked.
        .task(id: now.buckets.count) {
            guard CommandLine.arguments.contains("--fake-hover"), now.buckets.count > 1 else { return }
            let label = now.buckets[now.buckets.count - 2].label
            hoverTrend = label; hoverHours = label
        }
    }

    /// Hover-card title: the full day name for a week ("الاثنين 8"), the hour range for a day, else the bar label.
    private func hoverTitle(_ b: Bucket) -> String {
        let cal = Calendar.current
        switch period.unit {
        case .hour: return String(format: "%02d:00–%02d:00", cal.component(.hour, from: b.start), (cal.component(.hour, from: b.start) + 1) % 24)
        case .day: return relativeDay(b.start, time: false)
        default: return b.label
        }
    }

    private var lineSeries: [Series] { Series.allCases.filter { series.contains($0) && $0 != .prayers } }

    /// Prayers on time per bar, as a count (own chart: a count can't share the hours axis).
    private var prayersChart: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("صلوات في وقتها (عدد)").font(.subheadline.weight(.semibold))
            Chart {
                ForEach(now.buckets) { b in
                    BarMark(x: .value("الفترة", b.label), y: .value("صلوات", b.prayersOnTime), width: .ratio(barRatio))
                        .foregroundStyle(ChartPalette.prayer)
                        .cornerRadius(3)
                }
                if let sel = hoverPrayers, let b = now.buckets.first(where: { $0.label == sel }) {
                    hoverRule(sel, HoverCard(title: hoverTitle(b), rows: [(ChartPalette.prayer, String(localized: "في وقتها"), "\(b.prayersOnTime)/\(b.prayersTotal)")]))
                }
            }
            .hoverCategory($hoverPrayers, now.buckets.map(\.label))
            .chartXScale(domain: now.buckets.map(\.label))
            .chartXAxis { AxisMarks(values: axisLabels) { AxisValueLabel().font(.caption) } }
            .chartYAxis { AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { AxisGridLine().foregroundStyle(Color.secondary.opacity(0.18)); AxisValueLabel().font(.caption2) } }
            .frame(height: 110)
            .environment(\.layoutDirection, .leftToRight)
        }
    }

    /// ▲ / ▼ versus the previous period (for distraction and away, going down is good).
    @ViewBuilder private func trend(_ s: Series) -> some View {
        let a = now.buckets.reduce(0) { $0 + s.value($1) }
        let b = previous.buckets.reduce(0) { $0 + s.value($1) }
        if b > 0 {
            let pct = Int(((a - b) / b * 100).rounded())
            let good = (s == .distraction || s == .away) ? pct <= 0 : pct >= 0
            Text("\(pct >= 0 ? "▲" : "▼")\(abs(pct))%").font(.caption.weight(.semibold)).monospacedDigit()
                .foregroundStyle(good ? .green : .red)
        }
    }

    private var focusCard: some View {
        GroupBox {
            let pts = now.buckets.filter { $0.focusPct != nil }
            if pts.isEmpty {
                Text("لا توجد جلسات تركيز في هذه الفترة. ابدأ جلسة لترى تقدّمك هنا.").foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
            } else {
                Chart {
                    ForEach(pts) { b in
                        LineMark(x: .value("الفترة", b.label), y: .value("التركيز", b.focusPct ?? 0)).interpolationMethod(.monotone)
                        PointMark(x: .value("الفترة", b.label), y: .value("التركيز", b.focusPct ?? 0))
                    }
                    if let sel = hoverFocus, let b = pts.first(where: { $0.label == sel }) {
                        hoverRule(sel, HoverCard(title: hoverTitle(b), rows: [
                            (.green, String(localized: "التركيز"), "\(Int(b.focusPct ?? 0))%"),
                            (.green, String(localized: "وقت التركيز"), durationText(b.focus)),
                            (.red, String(localized: "تشتت"), durationText(b.distraction)),
                        ], note: String(localized: "النسبة = وقت العمل ÷ (العمل + التشتت) داخل الجلسات.")))
                    }
                }
                .hoverCategory($hoverFocus, pts.map(\.label))
                .chartXScale(domain: pts.map(\.label))
                .chartXAxis { AxisMarks(values: thinnedLabels(pts.map(\.label), max: 10)) { AxisValueLabel().font(.caption) } }
                .chartYScale(domain: 0...100)
                .foregroundStyle(ChartPalette.focus)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { v in
                        AxisGridLine()
                        AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") }
                    }
                }
                .frame(height: 160)
                .environment(\.layoutDirection, .leftToRight)
            }
        } label: { Text("تقدّمك في التركيز (%)").font(.headline) }
    }

    private func rankCard(_ title: LocalizedStringKey, rows: [(String, TimeInterval, String?, String?)]) -> some View {
        let maxD = rows.map(\.1).max() ?? 1
        return GroupBox {
            VStack(alignment: .leading, spacing: 6) {
                if rows.isEmpty { Text("لا شيء").foregroundStyle(.secondary) }
                ForEach(Array(rows.prefix(8).enumerated()), id: \.offset) { _, r in
                    HStack(spacing: 6) {
                        if let b = r.2, b == "waqt.manual" { AwayIcon(title: r.0, size: 14) } else if let b = r.2 { AppIcon(bundleID: b, size: 14) } else if let d = r.3 { SiteIcon(domain: d, size: 14) }
                        Text(r.0).lineLimit(1)
                        Spacer()
                        Text(durationText(r.1)).monospacedDigit().foregroundStyle(.secondary)
                    }
                    .font(.callout)
                    GeometryReader { g in Capsule().fill(.blue.opacity(0.35)).frame(width: g.size.width * r.1 / max(maxD, 1)) }.frame(height: 3)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        } label: { Text(title).font(.headline) }
    }

    // MARK: Data

    private var unitName: String {
        switch period.unit { case .hour: String(localized: "ساعة"); case .day: String(localized: "يوم"); case .weekOfYear: String(localized: "أسبوع"); default: String(localized: "شهر") }
    }

    private func reload() {
        let i = interval
        now = summarize(i)
        let prevStart = Calendar.current.date(byAdding: period.component, value: -1, to: i.start)!
        previous = summarize(DateInterval(start: prevStart, end: i.start))
    }

    private func summarize(_ i: DateInterval, buckets: Bool = true) -> Summary {
        var s = Summary()
        let end = min(i.end, Date())
        guard end > i.start else { return s }
        let evs = (try? tracker.db?.events(from: i.start, to: end)) ?? []
        s.device = ActivitySummary.total(evs)
        let sess = focus.sessions.filter { $0.start >= i.start && $0.start < i.end }
        s.sessions = sess.count
        var perSession: [(FocusSession, SessionReport)] = []
        for x in sess {
            let r = FocusRules.report(x, events: evs.filter { $0.end > x.start && $0.start < x.end })
            s.focusOn += r.onTask; s.focusOff += r.offTask
            perSession.append((x, r))
        }
        s.tasksDone = tasks.tasks.filter { t in t.completedAt.map { $0 >= i.start && $0 < i.end } ?? false }.count
        s.apps = ActivitySummary.applications(evs)
        s.sites = ActivitySummary.websites(evs)
        let spans = projects.spans(calendar, from: i.start, to: end)
        s.projects = projects.projects(calendar).map { p in (p.title, ActivitySummary.total(ProjectModel.pieces(evs, spans: spans, project: p.id))) }
            .filter { $0.1 >= 60 }.sorted { $0.1 > $1.1 }
        guard buckets else { return s }
        let cal = Calendar.current
        var t = cal.dateInterval(of: period.unit, for: i.start)?.start ?? i.start
        let f = DateFormatter(); f.locale = AppLanguage.locale
        switch period.unit {
        case .hour: f.dateFormat = "H"
        case .day: f.dateFormat = "d"
        case .weekOfYear: f.dateFormat = "d MMM"
        default: f.dateFormat = "MMM"
        }
        while t < i.end {
            let next = cal.date(byAdding: period.unit, value: 1, to: t)!
            let part = evs.compactMap { e -> ActivityEvent? in
                let a = max(e.start, t), b = min(e.end, next)
                guard b > a else { return nil }
                var c = e; c.start = a; c.end = b; return c
            }
            var on = 0.0, off = 0.0, away = 0.0
            for (x, _) in perSession where x.start < next && x.end > t {
                let r = FocusRules.report(x, events: part.filter { $0.end > x.start && $0.start < x.end })
                on += r.onTask; off += r.offTask
                // Prayer pauses count neither as focus nor as away.
                away += max(0, x.activeTime(from: t, to: next) - r.onTask - r.offTask)
            }
            let occ = prayers.occurrences().filter { $0.date >= t && $0.date < next && $0.date <= Date() }
            let checks = occ.map { prayerLog.check($0, events: evs) }
            let onTime = checks.filter { $0.isOnTime }.count
            let label = period == .week ? shortWeekday(cal.component(.weekday, from: t)) : f.string(from: t)
            var b = Bucket(start: t, label: label, device: ActivitySummary.total(part), focus: on,
                           focusPct: on + off > 0 ? on / (on + off) * 100 : nil)
            // Time labelled as distraction by hand outside any session counts too (inside sessions FocusRules already did).
            let labelledOutside = part.filter { e in
                let mid = e.start.addingTimeInterval(e.duration / 2)
                return !perSession.contains { $0.0.covers(mid) } && ActivityLabels.shared.label(for: e) == .distraction
            }
            b.distraction = off + ActivitySummary.total(labelledOutside); b.away = away; b.prayersOnTime = onTime; b.prayersTotal = checks.filter { $0.prayed != nil }.count
            s.buckets.append(b)
            t = next
        }
        return s
    }

    private func periodTitle(_ i: DateInterval) -> String {
        let f = DateFormatter()
        switch period {
        case .day: f.dateFormat = "EEEE d MMMM"
        case .week: f.dateFormat = "d MMM"; return "\(f.string(from: i.start)) – \(f.string(from: i.end.addingTimeInterval(-1)))"
        case .month: f.dateFormat = "MMMM yyyy"
        case .quarter: return String(localized: "الربع \(Calendar.current.component(.quarter, from: i.start).description) \(Calendar.current.component(.year, from: i.start).description)")
        case .year: f.dateFormat = "yyyy"
        }
        return f.string(from: i.start)
    }

    private func export() {
        var csv = "\u{FEFF}" + [String(localized: "الفترة"), String(localized: "على الجهاز (ساعات)"), String(localized: "تركيز (ساعات)"), String(localized: "التركيز %")].joined(separator: ",") + "\n"
        for b in now.buckets {
            csv += "\(b.label),\(String(format: "%.2f", b.device / 3600)),\(String(format: "%.2f", b.focus / 3600)),\(b.focusPct.map { String(Int($0)) } ?? "")\n"
        }
        let p = NSSavePanel()
        p.nameFieldStringValue = "waqti-report-\(period.rawValue).csv"
        if p.runModal() == .OK, let u = p.url { try? csv.write(to: u, atomically: true, encoding: .utf8) }
    }
}
