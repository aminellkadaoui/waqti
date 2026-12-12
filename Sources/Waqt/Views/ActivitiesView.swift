import AppKit
import EventKit
import SwiftUI

/// Timing-style Activities screen: toolbar date navigator, timeline band on top,
/// "All Activities: Xh" header with a 3-way mode switch, and the activity outline below.
struct ActivitiesView: View {
    @Environment(ActivityTracker.self) private var tracker
    @Environment(PrayerStore.self) private var prayers
    @Environment(CalendarSync.self) private var calendar
    @Environment(FocusStore.self) private var focus
    @Environment(EventWorkStore.self) private var eventWork
    @Environment(ProjectModel.self) private var projects
    @Environment(PrayerLogStore.self) private var prayerLog

    enum Mode: String, CaseIterable { case unified = "موحّد", category = "حسب الفئة", chronological = "زمني"
        var title: String {
            switch self {
            case .unified: String(localized: "موحّد")
            case .category: String(localized: "حسب الفئة")
            case .chronological: String(localized: "زمني")
            }
        }
    }

    @State private var day = Calendar.current.startOfDay(for: .now)
    @State private var mode: Mode = .unified
    @State private var events: [ActivityEvent] = []
    @State private var selection: ClosedRange<Date>?
    @State private var picked: TimelineBand.Picked?
    @State private var editingEvent: EventDraft?
    @State private var summary = DaySummary()

    private var dayEnd: Date { Calendar.current.date(byAdding: .day, value: 1, to: day)! }
    private var isToday: Bool { Calendar.current.isDateInToday(day) }

    private var visible: [ActivityEvent] {
        guard let sel = selection else { return events }
        return events.compactMap { e in
            let s = max(e.start, sel.lowerBound), t = min(e.end, sel.upperBound)
            guard t > s else { return nil }
            var c = e; c.start = s; c.end = t; return c
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !tracker.hasAccessibility { accessibilityBanner }
            summaryTiles
            TimelineBand(day: day, events: events, calendarEvents: calendarEvents(), prayers: prayerMarks(), selection: $selection, picked: $picked, onEditEvent: openEvent, isDistraction: distractionCheck())
                .frame(height: TimelineBand.height(rows: calendarRowsCount))
                .padding(.horizontal, 12)
                .padding(.top, 8)
            TimelineLegend().padding(.horizontal, 20).padding(.bottom, 8)
            if let picked { pickedCard(picked) }
            Divider()
            header
            Divider()
            content
        }
        .toolbar { toolbar }
        .popup(item: $editingEvent) { d in EventEditor(draft: d) { reload() } }
        .onAppear(perform: reload)
        .onChange(of: day) { selection = nil; picked = nil; reload() }
        .onChange(of: projects.filter) { selection = nil; reload() }
        .onChange(of: selection) { computeSummary() }
        .onChange(of: picked) {
            if case .event = picked, projects.filter != nil { projects.filter = nil }
        }
        .onChange(of: tracker.revision) { if isToday && tracker.revision % 15 == 0 { reload() } }
    }

    /// Details of the clicked timeline block.
    @ViewBuilder private func pickedCard(_ p: TimelineBand.Picked) -> some View {
        HStack(spacing: 12) {
            switch p {
            case .activity(let e):
                if let d = e.domain { SiteIcon(domain: d, size: 30) } else { AppIcon(bundleID: e.bundleID, size: 30) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(e.domain ?? e.appName).font(.headline)
                    Text(cleanWindowTitle(e.title, app: e.appName)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(clockFormatter.string(from: e.start))–\(clockFormatter.string(from: e.end))").monospacedDigit()
                    Text(durationText(e.duration)).foregroundStyle(.secondary)
                }
            case .event(let title, let detail, let s, let en):
                Image(systemName: "calendar").font(.title2).foregroundStyle(.secondary)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.headline)
                    Text("حدث في تقويم \(detail)").foregroundStyle(.secondary)
                }
                Spacer()
                VStack(alignment: .trailing, spacing: 2) {
                    Text("\(clockFormatter.string(from: s))–\(clockFormatter.string(from: en))").monospacedDigit()
                    Text("على الجهاز: \(durationText(ActivitySummary.total(visible)))").font(.caption).foregroundStyle(.secondary)
                }
                // What you did during this event, at a glance.
                HStack(spacing: 6) {
                    ForEach(Array(ActivitySummary.applications(visible).prefix(4))) { r in
                        HStack(spacing: 4) {
                            AppIcon(bundleID: r.bundleID ?? r.id, size: 16)
                            Text(durationText(r.duration)).font(.caption).monospacedDigit()
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.quaternary.opacity(0.5), in: Capsule())
                        .help(r.title)
                    }
                    ForEach(Array(ActivitySummary.websites(visible).prefix(3))) { r in
                        HStack(spacing: 4) {
                            SiteIcon(domain: r.title, size: 16)
                            Text(durationText(r.duration)).font(.caption).monospacedDigit()
                        }
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.quaternary.opacity(0.5), in: Capsule())
                        .help(r.title)
                    }
                }
            }
            Button { picked = nil; selection = nil } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.borderless).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 10))
        .padding(.horizontal, 12).padding(.bottom, 8)
    }

    private var calendarRowsCount: Int {
        let evs = calendarEvents().sorted { $0.start < $1.start }
        var ends: [Date] = []
        for b in evs { if let i = ends.firstIndex(where: { $0 <= b.start }) { ends[i] = b.end } else { ends.append(b.end) } }
        return max(1, ends.count)
    }

    private func openEvent(_ id: String) {
        guard let e = calendar.store.event(withIdentifier: id) else { return }
        editingEvent = EventDraft(id: id, title: e.title ?? "", start: e.startDate, end: e.endDate, calendarID: e.calendar.calendarIdentifier, notes: e.notes ?? "")
    }

    private func reload() {
        let all = (try? tracker.db?.events(from: day, to: min(dayEnd, isToday ? .now : dayEnd))) ?? []
        if let f = projects.filter {
            events = ProjectModel.pieces(all, spans: projects.spans(calendar, from: day, to: dayEnd), project: f)
        } else {
            events = all
        }
        computeSummary()
    }

    // MARK: Summary: productive · distractions · prayer (like the landing-page demo)

    struct DaySummary: Equatable {
        var productive: TimeInterval = 0
        var distraction: TimeInterval = 0
        var prayer: TimeInterval = 0
        /// Apps whose time today was mostly off-task.
        var distractingApps: Set<String> = []
    }

    private var summaryTiles: some View {
        HStack(spacing: 10) {
            summaryTile("وقت منتج", summary.productive, .blue)
            summaryTile("مشتتات", summary.distraction, .red)
            summaryTile("صلاة", summary.prayer, .orange)
        }
        .padding(.horizontal, 12)
        .padding(.top, 10)
    }

    private func summaryTile(_ title: LocalizedStringKey, _ value: TimeInterval, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(durationText(value)).font(.title3.weight(.bold)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12).padding(.vertical, 8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    /// Productive = every app time that is not a distraction.
    /// Prayer = prayer entries added by hand + prayer breaks detected after the adhan.
    private func computeSummary() {
        let evs = visible
        let plans = workPlans()
        let isBad = distractionCheck(plans)
        var s = DaySummary()
        var badByApp: [String: TimeInterval] = [:], allByApp: [String: TimeInterval] = [:]
        for e in evs {
            if let k = TimelineBand.kind(of: e, distraction: false) {
                if k == .prayer { s.prayer += e.duration }
                continue
            }
            allByApp[e.bundleID, default: 0] += e.duration
            if isBad(e) {
                s.distraction += e.duration
                badByApp[e.bundleID, default: 0] += e.duration
            } else {
                // Any computer time that isn't a distraction counts as productive.
                s.productive += e.duration
            }
        }
        s.distractingApps = Set(badByApp.filter { $0.value * 2 >= (allByApp[$0.key] ?? 0) }.keys)
        // Prayer breaks detected from leaving the computer after the adhan.
        let range = selection ?? (day...min(dayEnd, .now))
        let dayEvents = projects.filter == nil ? events : ((try? tracker.db?.events(from: day, to: min(dayEnd, isToday ? .now : dayEnd))) ?? [])
        for occ in prayers.occurrences() where occ.date >= range.lowerBound && occ.date < range.upperBound {
            if case .onTime(_, let away) = prayerLog.check(occ, events: dayEvents).status { s.prayer += away }
        }
        if s != summary { summary = s }
    }

    private func inside(_ e: ActivityEvent, _ plans: [FocusSession]) -> Bool {
        let mid = e.start.addingTimeInterval(e.duration / 2)
        return plans.contains { mid >= $0.start && mid < ($0.endedAt ?? $0.plannedEnd) }
    }

    private var projectTitle: String {
        guard let f = projects.filter else { return String(localized: "كل النشاطات") }
        if f == ProjectModel.unassigned { return String(localized: "غير مصنّف") }
        return projects.projects(calendar).first { $0.id == f }?.title ?? String(localized: "مشروع")
    }

    // MARK: Toolbar: [‹] [Today] [›] centred, tracking switch on the side

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .principal) {
            HStack(spacing: 4) {
                Button { shift(-1) } label: { Image(systemName: "chevron.backward") }.help("اليوم السابق")
                Button(dayTitle) { day = Calendar.current.startOfDay(for: .now) }
                    .frame(minWidth: 120)
                Button { shift(1) } label: { Image(systemName: "chevron.forward") }.help("اليوم التالي").disabled(isToday)
            }
        }
        ToolbarItem(placement: .primaryAction) {
            @Bindable var tracker = tracker
            Toggle(isOn: $tracker.isTracking) {
                Label(tracker.isTracking ? "التتبع يعمل" : "التتبع متوقف", systemImage: tracker.isTracking ? "record.circle" : "pause.circle")
            }
            .toggleStyle(.button)
            .help("إيقاف أو تشغيل التتبع")
        }
    }

    private func shift(_ d: Int) { day = Calendar.current.date(byAdding: .day, value: d, to: day)! }

    private var dayTitle: String {
        let cal = Calendar.current
        if cal.isDateInToday(day) { return String(localized: "اليوم") }
        if cal.isDateInYesterday(day) { return String(localized: "أمس") }
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEEE d MMMM"
        return f.string(from: day)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text("\(projectTitle): \(durationText(ActivitySummary.total(events)))").font(Typo.heading(22))
                if let sel = selection {
                    HStack(spacing: 6) {
                        Text("المحدد \(clockFormatter.string(from: sel.lowerBound))–\(clockFormatter.string(from: sel.upperBound)): \(durationText(ActivitySummary.total(visible)))")
                        Button("إلغاء التحديد") { selection = nil }.buttonStyle(.link)
                    }
                    .font(.callout).foregroundStyle(.secondary)
                }
            }
            Spacer()
            if tracker.isAway { Label("بعيد عن الجهاز", systemImage: "moon.zzz").foregroundStyle(.secondary).font(.callout) }
            Picker("العرض", selection: $mode) {
                ForEach(Mode.allCases, id: \.self) { Text($0.title) }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 260)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        if events.isEmpty {
            ContentUnavailableView {
                Label(isToday ? "لا يوجد نشاط اليوم بعد" : "لا يوجد نشاط في هذا اليوم", systemImage: "clock")
            } description: {
                Text(tracker.isTracking ? "يسجّل وقتي التطبيق الذي أمامك كل ثانيتين. اعمل قليلًا ثم عُد." : "التتبع متوقف. شغّله من الزر في الأعلى.")
            }
        } else {
            switch mode {
            case .unified:
                let rows = ActivitySummary.unified(visible)
                let longest = rows.map(\.duration).max() ?? 1
                List(rows, children: \.children) { r in
                    ActivityRowView(row: r, longest: longest, distracting: r.kind == .app && summary.distractingApps.contains(r.bundleID ?? r.id))
                }
                    .listStyle(.inset)
            case .category:
                ScrollView {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 260), spacing: 12)], spacing: 12) {
                        CategoryCard(title: String(localized: "المواقع"), symbol: "globe", rows: ActivitySummary.websites(visible))
                        CategoryCard(title: String(localized: "التطبيقات"), symbol: "app", rows: ActivitySummary.applications(visible))
                        CategoryCard(title: String(localized: "العناوين"), symbol: "macwindow", rows: ActivitySummary.titles(visible))
                    }
                    .padding(16)
                }
            case .chronological:
                List(ActivitySummary.chronological(visible), id: \.start) { r in
                    HStack(spacing: 10) {
                        Text("\(clockFormatter.string(from: r.start))–\(clockFormatter.string(from: r.end))")
                            .monospacedDigit().foregroundStyle(.secondary).frame(width: 100, alignment: .leading)
                        Circle().fill(appColor(r.bundle)).frame(width: 8, height: 8)
                        Text(r.app).fontWeight(.medium)
                        Text(r.detail).foregroundStyle(.secondary).lineLimit(1)
                        Spacer()
                        Text(durationText(r.end.timeIntervalSince(r.start))).monospacedDigit().foregroundStyle(.secondary)
                    }
                }
                .listStyle(.inset)
            }
        }
    }

    private var accessibilityBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
            Text("لتسجيل أسماء الملفات والنوافذ يحتاج وقتي إذن تسهيلات الاستخدام (Accessibility). بدونه يُسجَّل اسم التطبيق فقط.")
            Spacer()
            Button("تفعيل") { tracker.requestAccessibility() }
            Button("مفعّل ولا يعمل؟") { tracker.resetAccessibility() }.buttonStyle(.link)
        }
        .font(.callout)
        .padding(10)
        .background(.orange.opacity(0.12))
    }

    // MARK: Lanes data

    private func calendarEvents() -> [TimelineBand.Block] {
        guard calendar.authorized else { return [] }
        let pred = calendar.store.predicateForEvents(withStart: day, end: dayEnd, calendars: nil)
        return calendar.store.events(matching: pred)
            .filter { !$0.isAllDay && $0.url?.absoluteString.hasPrefix(CalendarSync.marker) != true }
            .map { TimelineBand.Block(start: $0.startDate, end: $0.endDate, color: Color(cgColor: $0.calendar.cgColor), label: $0.title ?? "", detail: $0.calendar.title, ref: $0.eventIdentifier) }
    }

    /// Every focus session and every calendar event that has a work definition on this day:
    /// activity inside them that is not part of the work counts as distraction.
    private func distractionCheck() -> (ActivityEvent) -> Bool { distractionCheck(workPlans()) }

    private func workPlans() -> [FocusSession] {
        var plans = focus.sessions.filter { s in
            (s.endedAt ?? s.plannedEnd) > day && s.start < dayEnd && !(s.workApps.isEmpty && s.workSites.isEmpty && s.keywords.isEmpty)
        }
        if calendar.authorized {
            let pred = calendar.store.predicateForEvents(withStart: day, end: dayEnd, calendars: nil)
            for e in calendar.store.events(matching: pred) where !e.isAllDay {
                if let r = eventWork.rule(for: e) { plans.append(r.session(for: e)) }
            }
        }
        return plans
    }

    private func distractionCheck(_ plans: [FocusSession]) -> (ActivityEvent) -> Bool {
        guard !plans.isEmpty else { return { _ in false } }
        return { ev in
            let mid = ev.start.addingTimeInterval(ev.end.timeIntervalSince(ev.start) / 2)
            let inside = plans.filter { mid >= $0.start && mid < ($0.endedAt ?? $0.plannedEnd) }
            return !inside.isEmpty && !inside.contains { FocusRules.isOnTask(ev, $0) }
        }
    }

    private func prayerMarks() -> [(String, Date)] {
        prayers.occurrences().filter { $0.date >= day && $0.date < dayEnd }.map { ($0.prayer.localizedName, $0.date) }
    }
}

/// One row of the app list: icon · name (with a «مشتت» tag) · a thin bar for the share of time · duration.
struct ActivityRowView: View {
    let row: ActivityRow
    var longest: TimeInterval = 0
    var distracting = false
    var body: some View {
        HStack(spacing: 8) {
            icon
            Text(row.title).lineLimit(1).foregroundStyle(row.kind == .small ? .secondary : .primary)
                .frame(minWidth: 80, maxWidth: 220, alignment: .leading)
            if distracting {
                Text("مشتت").font(.caption2.weight(.semibold)).foregroundStyle(.red)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(.red.opacity(0.15), in: Capsule())
            }
            if row.kind == .app, longest > 0 {
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary.opacity(0.6))
                        Capsule().fill(distracting ? Color.red : Color.accentColor)
                            .frame(width: max(3, g.size.width * min(1, row.duration / longest)))
                    }
                }
                .frame(height: 5)
            } else {
                Spacer(minLength: 0)
            }
            Text(durationText(row.duration))
                .monospacedDigit().foregroundStyle(.secondary)
                .frame(width: 64, alignment: .trailing)
        }
    }

    @ViewBuilder private var icon: some View {
        switch row.kind {
        case .app:
            if row.bundleID == "waqt.manual" { AwayIcon(title: row.title) } else { AppIcon(bundleID: row.bundleID ?? row.id) }
        case .site: SiteIcon(domain: row.title)
        case .window: AppIcon(bundleID: row.bundleID ?? "", size: 13).opacity(0.75)
        case .small: EmptyView()
        }
    }
}

struct CategoryCard: View {
    let title: String
    let symbol: String
    let rows: [ActivityRow]
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Label(title, systemImage: symbol).font(.headline)
            if rows.isEmpty { Text("لا شيء").foregroundStyle(.secondary) }
            ForEach(rows.prefix(12)) { r in
                HStack {
                    Text(durationText(r.duration)).monospacedDigit().foregroundStyle(.secondary).frame(width: 56, alignment: .trailing)
                    if r.kind == .site { SiteIcon(domain: r.title, size: 14) } else if let b = r.bundleID { AppIcon(bundleID: b, size: 14) }
                    Text(r.title).lineLimit(1)
                    Spacer()
                }
                .font(.callout)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }
}
