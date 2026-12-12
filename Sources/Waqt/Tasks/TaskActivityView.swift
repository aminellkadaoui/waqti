import SwiftUI

/// Inside a task: what happened while you worked on it. Built from the focus sessions started
/// for this task: focus %, the apps and sites used, distraction, time away, and your notes.
struct TaskActivityView: View {
    @Environment(FocusStore.self) private var focus
    @Environment(ActivityTracker.self) private var tracker
    let taskID: UUID
    @Environment(TaskStore.self) private var store
    @Environment(CalendarSync.self) private var calendar

    private var sessions: [FocusSession] { focus.sessions.filter { $0.taskID == taskID } }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("النشاط أثناء هذه المهمة").font(.headline)
            if let id = store.tasks.first(where: { $0.id == taskID })?.eventID, let e = calendar.store.event(withIdentifier: id), e.startDate < Date() {
                let used = (try? tracker.db?.events(from: e.startDate, to: min(e.endDate, Date()))) ?? []
                VStack(alignment: .leading, spacing: 6) {
                    Text("في وقت الحدث «\(e.title ?? "")»: على الجهاز \(durationText(ActivitySummary.total(used)))").font(.callout)
                    FlowLayout(spacing: 6) {
                        ForEach(Array(ActivitySummary.applications(used).prefix(6))) { r in
                            HStack(spacing: 4) { AppIcon(bundleID: r.bundleID ?? r.id, size: 14); Text(r.title).lineLimit(1); Text(durationText(r.duration)).font(.caption).foregroundStyle(.secondary) }
                                .padding(.horizontal, 7).padding(.vertical, 3).background(.quaternary.opacity(0.5), in: Capsule())
                        }
                        ForEach(Array(ActivitySummary.websites(used).prefix(6))) { r in
                            HStack(spacing: 4) { SiteIcon(domain: r.title, size: 14); Text(r.title).lineLimit(1); Text(durationText(r.duration)).font(.caption).foregroundStyle(.secondary) }
                                .padding(.horizontal, 7).padding(.vertical, 3).background(.quaternary.opacity(0.5), in: Capsule())
                        }
                    }
                }
            }
            if sessions.isEmpty {
                Text("لم تبدأ جلسة تركيز لهذه المهمة بعد. ابدأ جلسة من الزر بالأعلى، وسيظهر هنا ما استخدمته وكيف مرّ الوقت.")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                let all = sessions.map { s in (s, FocusRules.report(s, events: (try? tracker.db?.events(from: s.start, to: s.end)) ?? [])) }
                let on = all.reduce(0) { $0 + $1.1.onTask }, off = all.reduce(0) { $0 + $1.1.offTask }, away = all.reduce(0) { $0 + $1.1.away }
                HStack(spacing: 10) {
                    stat("وقت العمل", durationText(on), .green)
                    stat("التشتت", durationText(off), .red)
                    stat("بعيد عن الجهاز", durationText(away), .secondary)
                    stat("التركيز", on + off > 0 ? "\(Int(on / (on + off) * 100))%" : "—", .primary)
                }
                Text("ما استخدمته").font(.subheadline.weight(.semibold)).padding(.top, 4)
                let items = merge(all.flatMap { $0.1.items })
                ForEach(items.prefix(10)) { it in
                    HStack(spacing: 8) {
                        if let d = it.domain { SiteIcon(domain: d, size: 15) } else if let b = it.bundleID { AppIcon(bundleID: b, size: 15) }
                        Text(it.title).lineLimit(1)
                        Spacer()
                        Text(it.onTask ? "عمل" : "تشتت").font(.caption)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background((it.onTask ? Color.green : Color.red).opacity(0.2), in: Capsule())
                        Text(durationText(it.duration)).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                    }
                    .font(.callout)
                }
                Text("الجلسات").font(.subheadline.weight(.semibold)).padding(.top, 4)
                ForEach(all, id: \.0.id) { s, r in
                    VStack(alignment: .leading, spacing: 2) {
                        HStack {
                            Text(relativeDay(s.start, time: true))
                            Text("· \(durationText(s.end.timeIntervalSince(s.start))) · تركيز \(r.focusPercent)%").foregroundStyle(.secondary)
                            Spacer()
                            if let rt = s.rating { Text(String(repeating: "★", count: rt)).foregroundStyle(.yellow) }
                            Button("مراجعة") { focus.reviewing = s }.controlSize(.small)
                        }
                        if !s.note.isEmpty { Text(s.note).font(.caption).foregroundStyle(.secondary) }
                    }
                    .font(.callout)
                }
            }
        }
    }

    private func merge(_ items: [SessionReport.Item]) -> [SessionReport.Item] {
        var d: [String: SessionReport.Item] = [:]
        for i in items { var x = d[i.id] ?? i; if d[i.id] != nil { x.duration += i.duration }; d[i.id] = x }
        return d.values.sorted { $0.duration > $1.duration }
    }

    private func stat(_ label: LocalizedStringKey, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.headline).foregroundStyle(color).monospacedDigit()
        }
        .padding(8).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}
