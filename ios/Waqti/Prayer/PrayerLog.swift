import Charts
import Foundation
import Observation
import SwiftUI

/// «سجل الصلاة» on the iPhone: the phone cannot see whether you left the computer, so here you
/// simply tap «صلّيت» or «لم أصلِّ». Stored in prayer-log.json in the Mac's format
/// (occurrence id → true/false), so the two logs can be merged.
@Observable
final class PrayerLogStore {
    private(set) var manual: [String: Bool] = [:]
    /// Ids marked «prayed late» (each also `true` in `manual`), prayer-late.json as on the Mac.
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
        manual[occ.id] = prayed
        late.remove(occ.id)
        save()
    }

    func setLate(_ occ: PrayerStore.Occurrence) {
        manual[occ.id] = true
        late.insert(occ.id)
        save()
    }

    /// Same rule as the Mac's calendar (CalendarView.prayerColor): the user's mark first; upcoming
    /// or still inside its on-time window = orange; over with no mark = missed (red). The phone
    /// cannot see the Mac's activity, so only marks (made here or synced from the Mac) count.
    func state(_ occ: PrayerStore.Occurrence, now: Date = Date()) -> PrayerState {
        if let m = manual[occ.id] { return m ? (late.contains(occ.id) ? .late : .onTime) : .missed }
        if occ.date > now { return .upcoming }
        return now < occ.date.addingTimeInterval(TimeInterval(Self.graceMinutes * 60)) ? .now : .missed
    }

    /// The on-time window after the adhan (same key and default as the Mac, 60 minutes).
    static var graceMinutes: Int { UserDefaults.standard.object(forKey: "prayerGrace") as? Int ?? 60 }

    /// Adds marks from the Mac without overwriting what was marked here.
    func merge(_ other: [String: Bool], late macLate: [String]? = nil) {
        var changed = false
        for (k, v) in other where manual[k] == nil {
            manual[k] = v
            if v, macLate?.contains(k) == true { late.insert(k) }
            changed = true
        }
        if changed { save() }
    }

    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(manual).write(to: url, options: .atomic)
        try? JSONEncoder().encode(late.sorted()).write(to: lateURL, options: .atomic)
    }
}

enum PrayerState: Hashable {
    case onTime, late, missed, upcoming, now

    /// Green on time, orange late / upcoming / now, red missed (the Mac's colours).
    var color: Color {
        switch self { case .onTime: .green; case .missed: .red; default: .orange }
    }

    var label: String {
        switch self {
        case .onTime: String(localized: "في وقتها")
        case .late: String(localized: "متأخرة")
        case .missed: String(localized: "لم تُصلَّ")
        case .upcoming: String(localized: "قادمة")
        case .now: String(localized: "وقتها الآن")
        }
    }
}

struct PrayerLogView: View {
    @Environment(PrayerStore.self) private var prayers
    @Environment(PrayerLogStore.self) private var log
    @State private var day = Calendar.current.startOfDay(for: .now)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Button { day = Calendar.current.date(byAdding: .day, value: -1, to: day)! } label: { Image(systemName: "chevron.backward") }
                Spacer()
                Text(relativeDay(day, time: false)).font(.headline)
                Spacer()
                Button { day = Calendar.current.date(byAdding: .day, value: 1, to: day)! } label: { Image(systemName: "chevron.forward") }
                    .disabled(Calendar.current.isDateInToday(day))
            }
            .padding(.horizontal, 4)
            let occs = prayers.occurrences().filter { $0.date >= day && $0.date < Calendar.current.date(byAdding: .day, value: 1, to: day)! }
            if occs.isEmpty {
                Text("لا توجد مواقيت لهذا اليوم. استورد مواقيت مدينتك أولًا.").foregroundStyle(.secondary)
            }
            ForEach(occs) { o in row(o) }
            Text("هذا الأسبوع").font(.headline).padding(.top, 8)
            weekChart
        }
    }

    private func row(_ o: PrayerStore.Occurrence) -> some View {
        let m = log.manual[o.id]
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text(o.prayer.localizedName).font(.headline)
                Text(clockFormatter.string(from: o.date)).monospacedDigit().foregroundStyle(.secondary).font(.callout)
            }
            Spacer()
            if o.date <= Date() {
                Button { log.set(o, prayed: m == true ? nil : true) } label: {
                    Label("صلّيت", systemImage: m == true ? "checkmark.circle.fill" : "checkmark.circle")
                }
                .tint(m == true ? .green : .secondary)
                Button { log.set(o, prayed: m == false ? nil : false) } label: {
                    Label("لم أصلِّ", systemImage: m == false ? "xmark.circle.fill" : "xmark.circle")
                }
                .tint(m == false ? .red : .secondary)
            } else {
                Text("لم يحن بعد").font(.caption.weight(.semibold))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.gray.opacity(0.18), in: Capsule()).foregroundStyle(.gray)
            }
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private var week: [(name: String, done: Int, total: Int)] {
        let cal = Calendar.current
        let start = cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: .now))!
        let occ = prayers.occurrences().filter { $0.date >= start && $0.date <= .now }
        return Prayer.allCases.filter(\.isPrayer).map { p in
            let marks = occ.filter { $0.prayer == p }.compactMap { log.manual[$0.id] }
            return (p.localizedName, marks.filter { $0 }.count, marks.count)
        }
    }

    private var weekChart: some View {
        Chart(week, id: \.name) { w in
            BarMark(x: .value("الصلاة", w.name), y: .value("في وقتها", w.total > 0 ? Double(w.done) / Double(w.total) * 100 : 0))
                .foregroundStyle(.green)
                .annotation(position: .top) { Text(verbatim: "\(w.done)/\(w.total)").font(.caption) }
        }
        .chartYScale(domain: 0...100)
        .chartYAxis {
            AxisMarks(position: .leading, values: [0, 25, 50, 75, 100]) { v in
                AxisGridLine()
                AxisValueLabel { Text(verbatim: "\(v.as(Int.self) ?? 0)%") }
            }
        }
        .frame(height: 170)
        .padding(12)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }
}
