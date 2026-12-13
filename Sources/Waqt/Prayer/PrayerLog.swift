import Charts
import Foundation
import Observation
import SwiftUI

/// Did you get up to pray on time? For each prayer, Waqti looks at the tracked activity after the
/// adhan: the first time you left the computer (a gap with no activity) inside the grace window
/// means you went to pray. You can always confirm or correct it yourself.
struct PrayerCheck: Identifiable, Equatable {
    enum Status: Equatable { case onTime(delay: TimeInterval, away: TimeInterval), late(delay: TimeInterval), stayed, deviceOff, upcoming, inWindow }
    var id: String { occurrence.id }
    var occurrence: PrayerStore.Occurrence
    var status: Status
    var manual: Bool?          // true = prayed, false = missed (set by the user)
    var late = false           // the user said «prayed late» (manual == true)
    var leftAt: Date?

    var prayed: Bool? {
        if let m = manual { return m }
        switch status { case .onTime, .late: return true; case .stayed: return false; default: return nil }
    }

    /// The user's own mark, if any.
    var mark: PrayerMark? { manual.map { $0 ? (late ? .late : .onTime) : .missed } }

    /// What a past prayer shows: the user's mark first, then what the tracker saw.
    /// Once the on-time window is over with nothing seen (no break, no hand-added prayer), it is «missed».
    var shown: PrayerMark? {
        if let m = mark { return m }
        switch status {
        case .onTime: return .onTime
        case .late: return .late
        case .stayed, .deviceOff: return .missed
        case .upcoming, .inWindow: return nil
        }
    }

    var isOnTime: Bool { shown == .onTime }
}

/// How a prayer went: on time, late, or not prayed.
enum PrayerMark: String, CaseIterable { case onTime, late, missed }

@Observable
final class PrayerLogStore {
    /// Minutes after the adhan in which getting up counts as "on time".
    var graceMinutes = UserDefaults.standard.object(forKey: "prayerGrace") as? Int ?? 60 { didSet { UserDefaults.standard.set(graceMinutes, forKey: "prayerGrace") } }
    /// A gap this long without activity counts as leaving the computer.
    var minAwayMinutes = 4
    /// prayer-log.json keeps its old format (occurrence id → prayed), shared with the iPhone and Windows apps.
    private(set) var manual: [String: Bool] = [:]
    /// Ids the user marked «prayed late» (each also `true` in `manual`), in prayer-late.json.
    private(set) var late: Set<String> = []
    private let url: URL
    private let lateURL: URL

    init(folder: URL = PrayerStore.defaultFolder) {
        url = folder.appendingPathComponent("prayer-log.json")
        lateURL = folder.appendingPathComponent("prayer-late.json")
        if let d = try? Data(contentsOf: url), let m = try? JSONDecoder().decode([String: Bool].self, from: d) { manual = m }
        if let d = try? Data(contentsOf: lateURL), let l = try? JSONDecoder().decode([String].self, from: d) {
            late = Set(l.filter { manual[$0] == true })
        }
    }

    func set(_ occ: PrayerStore.Occurrence, prayed: Bool?) {
        set(occ.id, mark: prayed.map { $0 ? .onTime : .missed })
    }

    func set(_ occ: PrayerStore.Occurrence, mark: PrayerMark?) { set(occ.id, mark: mark) }

    func set(_ id: String, mark: PrayerMark?) {
        manual[id] = mark.map { $0 != .missed }
        let wasLate = late.contains(id)
        if mark == .late { late.insert(id) } else { late.remove(id) }
        try? JSONEncoder().encode(manual).write(to: url, options: .atomic)
        if wasLate != late.contains(id) { try? JSONEncoder().encode(late.sorted()).write(to: lateURL, options: .atomic) }
    }

    /// Adds marks from the iPhone that this Mac does not have yet (marks made here win).
    func addMissing(_ other: [String: Bool]) {
        var changed = false
        for (k, v) in other where manual[k] == nil { manual[k] = v; changed = true }
        if changed { try? JSONEncoder().encode(manual).write(to: url, options: .atomic) }
    }

    /// The user's own mark for an occurrence id.
    func mark(for id: String) -> PrayerMark? { manual[id].map { $0 ? (late.contains(id) ? .late : .onTime) : .missed } }

    func check(_ occ: PrayerStore.Occurrence, events: [ActivityEvent], now: Date = Date()) -> PrayerCheck {
        let grace = TimeInterval(graceMinutes * 60)
        let windowEnd = occ.date.addingTimeInterval(grace)
        var c = PrayerCheck(occurrence: occ, status: .upcoming, manual: manual[occ.id], late: late.contains(occ.id))
        if occ.date > now { return c }
        // Activity from a little before the adhan to the end of a wider window.
        let evs = events.filter { $0.end > occ.date.addingTimeInterval(-600) && $0.start < windowEnd.addingTimeInterval(grace) }
            .sorted { $0.start < $1.start }
        // A prayer/wudu entry he added by hand after the adhan counts like a detected break.
        if let p = evs.first(where: { $0.end > occ.date && TimelineBand.kind(of: $0, distraction: false) == .prayer }) {
            let delay = max(0, p.start.timeIntervalSince(occ.date))
            c.leftAt = max(p.start, occ.date)
            c.status = p.start <= windowEnd ? .onTime(delay: delay, away: p.end.timeIntervalSince(c.leftAt!)) : .late(delay: delay)
            return c
        }
        guard !evs.isEmpty else { c.status = now < windowEnd ? .inWindow : .deviceOff; return c }
        // First gap (≥ minAway) that starts after the adhan.
        var cursor = max(occ.date, evs.first!.start)
        let minAway = TimeInterval(minAwayMinutes * 60)
        for e in evs where e.end > cursor {
            if e.start.timeIntervalSince(cursor) >= minAway {
                let delay = cursor.timeIntervalSince(occ.date)
                c.leftAt = cursor
                c.status = cursor <= windowEnd ? .onTime(delay: max(0, delay), away: e.start.timeIntervalSince(cursor)) : .late(delay: delay)
                return c
            }
            cursor = max(cursor, e.end)
        }
        // Still away now (no activity since cursor)?
        if now.timeIntervalSince(cursor) >= minAway {
            let delay = cursor.timeIntervalSince(occ.date)
            c.leftAt = cursor
            c.status = cursor <= windowEnd ? .onTime(delay: max(0, delay), away: now.timeIntervalSince(cursor)) : .late(delay: delay)
            return c
        }
        c.status = now < windowEnd ? .inWindow : .stayed
        return c
    }
}

/// «سجل الصلاة»: today's prayers with what happened, and the week's on-time rate per prayer.
struct PrayerLogView: View {
    @Environment(PrayerStore.self) private var prayers
    @Environment(ActivityTracker.self) private var tracker
    @Environment(PrayerLogStore.self) private var log
    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var checks: [PrayerCheck] = []
    @State private var hoverPrayer: String?
    @State private var week: [(name: String, onTime: Int, total: Int, avgDelay: TimeInterval)] = []

    var body: some View {
        @Bindable var log = log
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                HStack {
                    Button { day = Calendar.current.date(byAdding: .day, value: -1, to: day)! } label: { Image(systemName: "chevron.backward") }
                    Text(relativeDay(day, time: false)).font(.headline).frame(minWidth: 110)
                    Button { day = Calendar.current.date(byAdding: .day, value: 1, to: day)! } label: { Image(systemName: "chevron.forward") }
                        .disabled(Calendar.current.isDateInToday(day))
                    Spacer()
                    Picker("مهلة الذهاب للصلاة", selection: $log.graceMinutes) {
                        ForEach([15, 30, 45, 60, 90], id: \.self) { Text("\($0) دقيقة").tag($0) }
                    }
                    .frame(width: 260)
                }
                if checks.isEmpty {
                    Text("لا توجد مواقيت لهذا اليوم. استورد مواقيت مدينتك أولًا.").foregroundStyle(.secondary)
                }
                ForEach(checks) { c in row(c) }
                Text("هذا الأسبوع").font(.headline).padding(.top, 8)
                Chart {
                    ForEach(week, id: \.name) { w in
                        BarMark(x: .value("الصلاة", w.name), y: .value("في وقتها", w.total > 0 ? Double(w.onTime) / Double(w.total) * 100 : 0), width: .ratio(0.5))
                            .foregroundStyle(ChartPalette.prayer)
                            .cornerRadius(3)
                            .annotation(position: .top) {
                                Text(w.total > 0 ? "\(w.onTime)/\(w.total)" : "—").font(.caption.weight(.semibold)).monospacedDigit().foregroundStyle(.secondary)
                            }
                    }
                    if let sel = hoverPrayer, let w = week.first(where: { $0.name == sel }) {
                        hoverRule(sel, HoverCard(title: sel, rows: [
                            (ChartPalette.prayer, String(localized: "في وقتها"), "\(w.onTime)/\(w.total)"),
                            (.secondary, String(localized: "متوسط القيام بعد الأذان"), "\(Int(w.avgDelay / 60)) د"),
                        ]))
                    }
                }
                .hoverCategory($hoverPrayer, week.map(\.name))
                .chartYScale(domain: 0...100)
                .chartYAxis {
                    AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { v in
                        AxisGridLine()
                        AxisValueLabel { Text("\(v.as(Int.self) ?? 0)%") }
                    }
                }
                .chartYAxisLabel("% في وقتها")
                .chartXScale(domain: week.map(\.name))
                .frame(height: 180)
                // Prayers follow the day: Fajr on the left, Isha on the right, like every time axis.
                .environment(\.layoutDirection, .leftToRight)
                HStack {
                    ForEach(week, id: \.name) { w in
                        VStack {
                            Text(w.name).font(.caption).foregroundStyle(.secondary)
                            Text(w.total > 0 ? "متوسط القيام بعد \(Int(w.avgDelay / 60)) د" : "—").font(.callout)
                        }
                        .multilineTextAlignment(.center)
                        .environment(\.layoutDirection, AppLanguage.direction)
                        .frame(maxWidth: .infinity)
                    }
                }
                .padding(.leading, 40)   // under the bars, past the % axis
                .environment(\.layoutDirection, .leftToRight)
                Text("كيف يعمل: عندما تقوم عن الجهاز \(log.minAwayMinutes) دقائق أو أكثر بعد الأذان وداخل المهلة، تُحسب الصلاة «في وقتها». يمكنك دائمًا التأكيد أو التصحيح بنفسك.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(20)
        }
        .onAppear(perform: reload)
        .onChange(of: day) { reload() }
        .onChange(of: log.graceMinutes) { reload() }
        .onChange(of: tracker.revision) { if tracker.revision % 30 == 0 { reload() } }
    }

    private func row(_ c: PrayerCheck) -> some View {
        HStack(spacing: 12) {
            Text(c.occurrence.prayer.localizedName).font(.headline).frame(width: 70, alignment: .leading)
            Text(clockFormatter.string(from: c.occurrence.date)).monospacedDigit().foregroundStyle(.secondary)
            statusPill(c)
            Spacer()
            if c.occurrence.date <= Date() {
                Button { log.set(c.occurrence, prayed: c.manual == true ? nil : true); reload() } label: {
                    Label("صلّيت", systemImage: c.prayed == true ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .foregroundStyle(c.prayed == true ? .green : .secondary)
                Button { log.set(c.occurrence, prayed: c.manual == false ? nil : false); reload() } label: {
                    Label("لم أصلِّ", systemImage: c.manual == false ? "xmark.circle.fill" : "xmark.circle")
                }
                .foregroundStyle(c.manual == false ? .red : .secondary)
            }
        }
        .buttonStyle(.borderless)
        .padding(12)
        .background(.quaternary.opacity(0.3), in: RoundedRectangle(cornerRadius: 10))
    }

    @ViewBuilder private func statusPill(_ c: PrayerCheck) -> some View {
        let (text, color): (String, Color) = {
            if c.manual == true { return (String(localized: "صلّيت (أكّدتَ ذلك)"), .green) }
            if c.manual == false { return (String(localized: "لم تصلِّ (أكّدتَ ذلك)"), .red) }
            switch c.status {
            case .onTime(let d, let a): return (String(localized: "في وقتها · قمت بعد \(Int(d / 60)) د · غبت \(Int(a / 60)) د"), .green)
            case .late(let d): return (String(localized: "قمت متأخرًا · بعد \(Int(d / 60)) د"), .orange)
            case .stayed: return (String(localized: "لم تقم عن الجهاز في المهلة"), .red)
            case .deviceOff: return (String(localized: "الجهاز مطفأ · أكّد بنفسك"), .gray)
            case .inWindow: return (String(localized: "المهلة جارية"), .blue)
            case .upcoming: return (String(localized: "لم يحن بعد"), .gray)
            }
        }()
        Text(text).font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(color.opacity(0.18), in: Capsule())
            .foregroundStyle(color)
    }

    private func reload() {
        let end = Calendar.current.date(byAdding: .day, value: 1, to: day)!
        let evs = (try? tracker.db?.events(from: day.addingTimeInterval(-3600), to: end.addingTimeInterval(4 * 3600))) ?? []
        checks = prayers.occurrences().filter { $0.date >= day && $0.date < end }.map { log.check($0, events: evs) }
        // Week summary per prayer.
        let wStart = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: .now))!
        let wEvs = (try? tracker.db?.events(from: wStart, to: .now)) ?? []
        let occ = prayers.occurrences().filter { $0.date >= wStart && $0.date <= .now }
        week = Prayer.allCases.filter(\.isPrayer).map { p in
            let cs = occ.filter { $0.prayer == p }.map { log.check($0, events: wEvs) }
            let done = cs.filter(\.isOnTime)
            let delays = cs.compactMap { c -> TimeInterval? in if case .onTime(let d, _) = c.status { return d }; return nil }
            let total = cs.filter { $0.prayed != nil }.count
            return (p.localizedName, done.count, total, delays.isEmpty ? 0 : delays.reduce(0, +) / Double(delays.count))
        }
    }
}
