import Charts
import SwiftUI

/// «العافية» in Reports: movement, sitting, breaks, meals, rest, prayers as natural breaks and late nights,
/// from computer activity and the away entries added by hand (`Wellbeing`). Gentle wording, no medical claims.
struct WellbeingCard: View {
    @Environment(ActivityTracker.self) private var tracker
    let interval: DateInterval
    let period: PeriodReportView.Period

    @State private var days: [Wellbeing.Day] = []
    @State private var hover: [String: String] = [:]

    /// One bar: a day, or (for a quarter or a year) the average day of a week or a month.
    struct Bucket: Identifiable {
        var id: Date { start }
        var start: Date
        var label: String
        var title: String
        var movement: Double = 0, longest: Double = 0, breaks: Double = 0, late: Double = 0
    }

    private var goal: TimeInterval { TimeInterval(Wellbeing.moveGoal * 60) }
    private var active: [Wellbeing.Day] { days.filter(\.hasData) }
    private var single: Bool { period == .day }

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 14) {
                if active.isEmpty {
                    Text("لا توجد بيانات في هذه الفترة بعد. سجّل ما تفعله عند عودتك إلى الجهاز (مشي، رياضة، طعام، راحة) ليظهر هنا.")
                        .foregroundStyle(.secondary).frame(maxWidth: .infinity, minHeight: 80)
                } else {
                    tiles
                    insights
                    if single { stretchesChart } else { charts }
                }
                Text("يُحسب من نشاطك على الجهاز ومما تسجّله عند عودتك، ويبقى على جهازك. للتوعية فقط، وليس نصيحة طبية.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        } label: {
            Label("العافية", systemImage: "heart.text.square").font(.headline)
        }
        .onAppear(perform: reload)
        .onChange(of: interval) { reload() }
        .onChange(of: ActivityLabels.shared.revision) { reload() }
    }

    private func reload() {
        let end = min(interval.end.addingTimeInterval(86_400), Date())
        let evs = (try? tracker.db?.events(from: interval.start, to: end)) ?? []
        days = Wellbeing.days(in: interval, events: evs, idleCredit: tracker.idleThreshold)
    }

    // MARK: Tiles

    private func avg(_ f: (Wellbeing.Day) -> Double) -> Double {
        active.isEmpty ? 0 : active.reduce(0) { $0 + f($1) } / Double(active.count)
    }

    private var tiles: some View {
        let perDay = single ? nil : String(localized: "متوسط اليوم")
        let longest = active.map(\.longest).max() ?? 0
        let move = avg(\.movement)
        return LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 10) {
            tile("الحركة", "figure.walk", TimelineBand.Kind.movement.color, durationOrZero(move),
                 String(localized: "الهدف \(Wellbeing.moveGoal) دقيقة") + (perDay.map { " · " + $0 } ?? ""))
            tile("أطول جلوس متواصل", "chair.lounge.fill", ChartPalette.primary, durationOrZero(longest),
                 single ? nil : String(localized: "الأطول في الفترة"))
            tile("استراحات (5 د أو أكثر)", "cup.and.saucer.fill", TimelineBand.Kind.rest.color, number(avg { Double($0.breaks) }), perDay)
            tile("وجبات مسجّلة", "fork.knife", TimelineBand.Kind.food.color, number(avg { Double($0.meals) }), perDay)
            tile("راحة ونوم", "bed.double.fill", TimelineBand.Kind.sleep.color, durationOrZero(avg { $0.rest + $0.sleep }), perDay)
            tile("صلوات (استراحات طبيعية)", "moon.stars.fill", ChartPalette.prayer, number(avg { Double($0.prayers) }), perDay)
            tile("السهر", "moon.zzz.fill", TimelineBand.Kind.sleep.color, durationOrZero(avg(\.lateNight)),
                 String(localized: "بعد \(Wellbeing.clock(Wellbeing.bedtime))") + (perDay.map { " · " + $0 } ?? ""))
            tile("أول وآخر نشاط", "clock", .secondary, firstLast, perDay)
        }
    }

    private func durationOrZero(_ t: TimeInterval) -> String { t >= 60 ? durationText(t) : String(localized: "\(0)د") }
    private func number(_ x: Double) -> String { x == x.rounded() ? String(Int(x)) : String(format: "%.1f", x) }

    /// "08:10 – 23:40" (for several days: the average first and last times).
    private var firstLast: String {
        let cal = Calendar.current
        func minutes(_ d: Date, _ day: Date) -> Double { d.timeIntervalSince(cal.startOfDay(for: day)) / 60 }
        let f = active.compactMap { d in d.first.map { minutes($0, d.day) } }
        let l = active.compactMap { d in d.last.map { minutes($0, d.day) } }
        guard !f.isEmpty, !l.isEmpty else { return "—" }
        let a = Int(f.reduce(0, +) / Double(f.count)), b = Int(l.reduce(0, +) / Double(l.count))
        return "\u{2066}\(Wellbeing.clock(a)) – \(Wellbeing.clock(b))\u{2069}"
    }

    private func tile(_ title: LocalizedStringKey, _ symbol: String, _ color: Color, _ value: String, _ note: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 5) {
                Image(systemName: symbol).foregroundStyle(color).font(.caption)
                Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(value).font(.title3.weight(.semibold)).monospacedDigit()
            Text(note ?? " ").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Insights

    private var insights: some View {
        let lines = Wellbeing.insights(days)
        let icons = ["chair.lounge.fill", "figure.walk", "moon.zzz.fill"]
        return VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(lines.enumerated()), id: \.offset) { i, line in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: icons[min(i, icons.count - 1)]).foregroundStyle(.secondary).frame(width: 16)
                    Text(line).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Charts (several days)

    private var buckets: [Bucket] {
        let cal = Calendar.current
        let f = DateFormatter(); f.locale = AppLanguage.locale
        if days.count <= 31 {
            return days.map { d in
                let label = period == .week ? shortWeekday(cal.component(.weekday, from: d.day)) : String(cal.component(.day, from: d.day))
                return Bucket(start: d.day, label: label, title: relativeDay(d.day, time: false), movement: d.movement / 3600, longest: d.longest / 3600,
                              breaks: Double(d.breaks), late: d.lateNight / 3600)
            }
        }
        // A quarter or a year: the average active day of each week or month.
        let unit: Calendar.Component = period == .year ? .month : .weekOfYear
        f.dateFormat = unit == .month ? "MMM" : "d MMM"
        let groups = Dictionary(grouping: days) { cal.dateInterval(of: unit, for: $0.day)?.start ?? $0.day }
        return groups.keys.sorted().map { k in
            let ds = groups[k]!.filter(\.hasData), n = Double(max(1, ds.count))
            let label = f.string(from: k)
            return Bucket(start: k, label: label, title: String(localized: "\(label) (متوسط اليوم)"),
                          movement: ds.reduce(0) { $0 + $1.movement } / n / 3600, longest: ds.reduce(0) { $0 + $1.longest } / n / 3600,
                          breaks: ds.reduce(0) { $0 + Double($1.breaks) } / n, late: ds.reduce(0) { $0 + $1.lateNight } / n / 3600)
        }
    }

    private var charts: some View {
        let b = buckets
        return Grid(horizontalSpacing: 16, verticalSpacing: 14) {
            GridRow {
                barChart("الحركة كل يوم", b, key: "move", color: TimelineBand.Kind.movement.color, value: \.movement, hours: true,
                         reference: (goal / 3600, String(localized: "الهدف \(durationText(goal))")))
                barChart("أطول جلوس متواصل كل يوم", b, key: "sit", color: ChartPalette.primary, value: \.longest, hours: true,
                         reference: (Wellbeing.sittingLimit / 3600, String(localized: "90 دقيقة")))
            }
            GridRow {
                barChart("الاستراحات كل يوم", b, key: "breaks", color: TimelineBand.Kind.rest.color, value: \.breaks, hours: false, reference: nil)
                barChart("السهر بعد \(Wellbeing.clock(Wellbeing.bedtime))", b, key: "late", color: TimelineBand.Kind.sleep.color, value: \.late, hours: true, reference: nil)
            }
        }
    }

    private func barChart(_ title: LocalizedStringKey, _ b: [Bucket], key: String, color: Color, value: KeyPath<Bucket, Double>, hours: Bool,
                          reference: (Double, String)?) -> some View {
        let labels = b.map(\.label)
        let ratio = b.count <= 7 ? 0.4 : 0.6
        let sel = Binding<String?>(get: { hover[key] }, set: { hover[key] = $0 })
        return VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.subheadline.weight(.semibold))
            Chart {
                ForEach(b) { x in
                    BarMark(x: .value("اليوم", x.label), y: .value("القيمة", x[keyPath: value]), width: .ratio(ratio))
                        .foregroundStyle(color).cornerRadius(3)
                }
                if let (y, text) = reference {
                    RuleMark(y: .value("الهدف", y))
                        .foregroundStyle(Color.secondary.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .annotation(position: .top, alignment: .leading, spacing: 2) {
                            Text(text).font(.caption2).foregroundStyle(.secondary)
                        }
                }
                if let s = hover[key], let x = b.first(where: { $0.label == s }) {
                    let v = x[keyPath: value]
                    hoverRule(s, HoverCard(title: x.title, rows: [(color, String(localized: "القيمة"), hours ? durationOrZero(v * 3600) : number((v * 10).rounded() / 10))]))
                }
            }
            .hoverCategory(sel, labels)
            .chartXScale(domain: labels.isEmpty ? [""] : labels)
            .chartXAxis { AxisMarks(values: thinnedLabels(labels, max: 10)) { AxisValueLabel().font(.caption) } }
            .chartYScale(domain: 0...max(reference.map { $0.0 * 1.25 } ?? 0, (b.map { $0[keyPath: value] }.max() ?? 0) * 1.1, hours ? 0.25 : 2))
            .chartYAxis {
                if hours { hoursAxis() } else {
                    AxisMarks(position: .leading, values: .automatic(desiredCount: 3)) { AxisGridLine().foregroundStyle(Color.secondary.opacity(0.18)); AxisValueLabel().font(.caption2) }
                }
            }
            .frame(height: 140)
            .environment(\.layoutDirection, .leftToRight)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: One day: each stretch at the computer

    private var stretchesChart: some View {
        let st = active.first?.stretches.filter { $0.duration >= 60 } ?? []
        let rows = st.map { (clockFormatter.string(from: $0.start), $0) }
        let labels = rows.map(\.0)
        let sel = Binding<String?>(get: { hover["day"] }, set: { hover["day"] = $0 })
        return VStack(alignment: .leading, spacing: 4) {
            Text("فترات الجلوس المتواصل اليوم").font(.subheadline.weight(.semibold))
            if rows.isEmpty {
                Text("لا شيء").foregroundStyle(.secondary)
            } else {
                Chart {
                    ForEach(rows, id: \.0) { r in
                        BarMark(x: .value("البداية", r.0), y: .value("المدة", r.1.duration / 3600), width: .ratio(rows.count <= 7 ? 0.4 : 0.6))
                            .foregroundStyle(r.1.duration >= Wellbeing.sittingLimit ? Color.orange : ChartPalette.primary).cornerRadius(3)
                    }
                    RuleMark(y: .value("الحد", Wellbeing.sittingLimit / 3600))
                        .foregroundStyle(Color.secondary.opacity(0.7))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [4, 3]))
                        .annotation(position: .top, alignment: .leading, spacing: 2) { Text("90 دقيقة").font(.caption2).foregroundStyle(.secondary) }
                    if let s = hover["day"], let r = rows.first(where: { $0.0 == s }) {
                        hoverRule(s, HoverCard(title: "\(clockFormatter.string(from: r.1.start)) – \(clockFormatter.string(from: r.1.end))",
                                               rows: [(ChartPalette.primary, String(localized: "جلوس متواصل"), durationText(r.1.duration))]))
                    }
                }
                .hoverCategory(sel, labels)
                .chartXScale(domain: labels.isEmpty ? [""] : labels)
                .chartXAxis { AxisMarks(values: thinnedLabels(labels, max: 12)) { AxisValueLabel().font(.caption) } }
                .chartYScale(domain: 0...max(Wellbeing.sittingLimit / 3600 * 1.25, (st.map(\.duration).max() ?? 0) / 3600 * 1.1))
                .chartYAxis { hoursAxis() }
                .frame(height: 160)
                .environment(\.layoutDirection, .leftToRight)
                Text("كل عمود فترة أمام الجهاز بلا استراحة (5 دقائق أو أكثر). البرتقالي أطول من 90 دقيقة.").font(.caption).foregroundStyle(.secondary)
            }
        }
    }
}
