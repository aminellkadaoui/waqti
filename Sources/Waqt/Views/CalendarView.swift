import AppKit
import EventKit
import SwiftUI

/// «التقويم»: your real calendar (the Mac's Calendar database, which also holds Google, iCloud,
/// Outlook… accounts added in System Settings), as a week. Events can be added, changed and
/// deleted here and sync back everywhere. Prayer times and block hours are layered on top.
struct CalendarView: View {
    @Environment(CalendarSync.self) private var calendar
    @Environment(PrayerStore.self) private var prayers
    @Environment(BlockEngine.self) private var engine
    @Environment(PlanSlipStore.self) private var planSlips
    @Environment(PrayerLogStore.self) private var prayerLog
    @Environment(ActivityTracker.self) private var tracker

    @State private var weekStart = CalendarView.sunday(of: .now)

    /// Weeks always start on Sunday here, to match the grid (Sunday is the rightmost column).
    static func sunday(of d: Date) -> Date {
        let cal = Calendar.current, day = cal.startOfDay(for: d)
        return cal.date(byAdding: .day, value: -(cal.component(.weekday, from: day) - 1), to: day)!
    }
    @State private var hidden: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "hiddenCalendars") ?? [])
    @State private var showPrayers = true
    @State private var showBlocks = true
    @State private var editing: EventDraft?
    @State private var revision = 0
    @State private var showNewCalendar = false

    private var weekEnd: Date { Calendar.current.date(byAdding: .day, value: 7, to: weekStart)! }

    var body: some View {
        Group {
            if calendar.authorized { content } else { ConnectCalendarView() }
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                HStack(spacing: 4) {
                    Button { shift(-7) } label: { Image(systemName: "chevron.backward") }
                    Button(weekTitle) { weekStart = CalendarView.sunday(of: .now) }
                        .frame(minWidth: 170)
                    Button { shift(7) } label: { Image(systemName: "chevron.forward") }
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Button { newEvent(at: nextHalfHour()) } label: { Label("حدث جديد", systemImage: "plus") }
                    .disabled(!calendar.authorized)
            }
        }
        .popup(item: $editing) { d in EventEditor(draft: d) { revision += 1 } }
        .onReceive(NotificationCenter.default.publisher(for: .EKEventStoreChanged)) { _ in revision += 1 }
    }

    // MARK: Layout: calendars list on the side, week on the rest (like Apple Calendar)

    private var content: some View {
        HStack(spacing: 0) {
            ScrollView {
                WeekGridView(ghosts: blockGhosts, boxes: boxes, hourH: 34,
                             dayTitles: dayTitles, todayColumn: todayColumn,
                             dayPrayers: [],
                             onBoxTap: { b in if let id = b.ref, !id.hasPrefix("prayer:") { open(id) } },
                             onEmptyTap: { c in newEvent(at: date(for: c)) },
                             selectionMenu: { boxes in AnyView(LabelMenuItems(spans: boxes.map(span), wholeTime: true)) },
                             isSelectable: { $0.ref.map { !$0.hasPrefix("prayer:") } ?? false })
                    .padding(12)
                    .id(revision)
            }
            .defaultScrollAnchor(.center)
            Divider()
            calendarList.frame(width: 220)
        }
        .popup(isPresented: $showNewCalendar) { NewCalendarSheet { revision += 1 } }
    }

    private var calendarList: some View {
        List {
            Section("التقاويم") {
                // One row per calendar name: «الدراسة» in iCloud and in Google is one row.
                ForEach(mergedCalendars, id: \.title) { m in
                    Toggle(isOn: Binding(get: { !m.ids.allSatisfy { hidden.contains($0) } }, set: { on in
                        for id in m.ids { if on { hidden.remove(id) } else { hidden.insert(id) } }
                        UserDefaults.standard.set(Array(hidden), forKey: "hiddenCalendars")
                    })) {
                        HStack { Circle().fill(m.color).frame(width: 9, height: 9); Text(m.title).lineLimit(1) }
                    }
                    .toggleStyle(.checkbox)
                }
                Button { showNewCalendar = true } label: { Label("تقويم جديد…", systemImage: "plus") }
                    .buttonStyle(.borderless).foregroundStyle(Color.accentColor)
            }
            Section("فوق التقويم") {
                Toggle("مواقيت الصلاة", isOn: $showPrayers).toggleStyle(.checkbox)
                Toggle("أوقات الحظر", isOn: $showBlocks).toggleStyle(.checkbox)
            }
            Section {
                Button("إضافة حساب Google أو Outlook…") { ConnectCalendarView.openInternetAccounts() }
                    .buttonStyle(.link)
                Text("أي حساب تضيفه إلى الماك يظهر هنا ويتزامن في الاتجاهين، ومعه Notion Calendar لأنه يستخدم حساب Google نفسه.")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .listStyle(.sidebar)
    }

    private var mergedCalendars: [(title: String, color: Color, ids: [String])] {
        let all = calendar.store.calendars(for: .event).sorted { $0.title < $1.title }
        var order: [String] = [], map: [String: (Color, [String])] = [:]
        for c in all {
            if map[c.title] == nil { order.append(c.title); map[c.title] = (Color(cgColor: c.cgColor), []) }
            map[c.title]!.1.append(c.calendarIdentifier)
        }
        return order.map { ($0, map[$0]!.0, map[$0]!.1) }
    }

    private var groupedCalendars: [(String, [EKCalendar])] {
        let all = calendar.store.calendars(for: .event).sorted { $0.title < $1.title }
        return Dictionary(grouping: all) { $0.source.title }.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
    }

    // MARK: Data

    private var boxes: [WeekGridView.Box] {
        _ = revision
        let cal = Calendar.current
        let cals = calendar.store.calendars(for: .event).filter { !hidden.contains($0.calendarIdentifier) }
        guard !cals.isEmpty else { return [] }
        let pred = calendar.store.predicateForEvents(withStart: weekStart, end: weekEnd, calendars: cals)
        // The same event in two accounts (iCloud and Google) is shown once.
        var seen = Set<String>()
        let events = calendar.store.events(matching: pred).filter { !$0.isAllDay }
            .sorted { ($0.calendar.source.title.localizedCaseInsensitiveContains("icloud") ? 1 : 0) < ($1.calendar.source.title.localizedCaseInsensitiveContains("icloud") ? 1 : 0) }
            .filter { e in seen.insert("\(e.title ?? "")|\(e.startDate.timeIntervalSince1970)|\(e.endDate.timeIntervalSince1970)").inserted }
        let raw = events.flatMap { e -> [WeekGridView.Box] in
            // Split events that cross midnight into one box per day.
            var out: [WeekGridView.Box] = []
            var s = max(e.startDate, weekStart)
            let end = min(e.endDate, weekEnd)
            while s < end {
                let dayEnd = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: s))!
                let segEnd = min(end, dayEnd)
                let sm = cal.component(.hour, from: s) * 60 + cal.component(.minute, from: s)
                let em = segEnd == dayEnd ? 1440 : cal.component(.hour, from: segEnd) * 60 + cal.component(.minute, from: segEnd)
                out.append(.init(weekday: cal.component(.weekday, from: s), start: sm, end: max(em, sm + 15),
                                 color: Color(cgColor: e.calendar.cgColor), label: e.title ?? "", ref: e.eventIdentifier))
                s = segEnd
            }
            return out
        }
        return Self.sideBySide(raw + prayerBoxes + slipBoxes)
    }

    /// Events that overlap on the same day share the column width, side by side.
    static func sideBySide(_ boxes: [WeekGridView.Box]) -> [WeekGridView.Box] {
        var out: [WeekGridView.Box] = []
        for day in 1...7 {
            let list = boxes.filter { $0.weekday == day }.sorted { ($0.start, -$0.end) < ($1.start, -$1.end) }
            var cluster: [WeekGridView.Box] = [], clusterEnd = -1
            func flush() {
                var ends: [Int] = []
                var placed: [WeekGridView.Box] = []
                for var b in cluster {
                    if let i = ends.firstIndex(where: { $0 <= b.start }) { ends[i] = b.end; b.slot = i } else { ends.append(b.end); b.slot = ends.count - 1 }
                    placed.append(b)
                }
                out += placed.map { var b = $0; b.slots = max(1, ends.count); return b }
                cluster = []
            }
            for b in list {
                if !cluster.isEmpty && b.start >= clusterEnd { flush() }
                cluster.append(b); clusterEnd = max(clusterEnd, b.end)
            }
            flush()
        }
        return out
    }

    /// Where a postponed event was originally planned: kept visible so the slip is not forgotten.
    private var slipBoxes: [WeekGridView.Box] {
        let cal = Calendar.current
        return planSlips.slips(from: weekStart, to: weekEnd).map { s in
            let m = cal.component(.hour, from: s.originalStart) * 60 + cal.component(.minute, from: s.originalStart)
            let e = cal.isDate(s.originalStart, inSameDayAs: s.originalEnd) ? cal.component(.hour, from: s.originalEnd) * 60 + cal.component(.minute, from: s.originalEnd) : 1440
            return WeekGridView.Box(weekday: cal.component(.weekday, from: s.originalStart), start: m, end: max(e, m + 15),
                                    color: .gray.opacity(0.6), label: String(localized: "أُجّل · \(s.title)"))
        }
    }

    /// Each prayer as a time block: getting ready (wudu) before the adhan, then the prayer itself.
    private var prayerBoxes: [WeekGridView.Box] {
        guard showPrayers else { return [] }
        let cal = Calendar.current
        return prayers.occurrences().filter { $0.date >= weekStart && $0.date < weekEnd }.map { o in
            let m = cal.component(.hour, from: o.date) * 60 + cal.component(.minute, from: o.date)
            // The block covers the on-time window (the grace minutes after the adhan, 1 hour by default).
            let dur = o.prayer.isPrayer ? prayerLog.graceMinutes : prayers.settings.options(for: o.prayer).durationMinutes
            return WeekGridView.Box(weekday: cal.component(.weekday, from: o.date), start: max(0, m - BlockEngine.prepMinutes), end: min(1440, m + dur),
                                    color: prayerColor(o), label: o.prayer.localizedName, ref: "prayer:" + o.id)
        }
    }

    /// Green = prayed on time, orange = late (or still upcoming / inside its window), red = not prayed.
    private func prayerColor(_ o: PrayerStore.Occurrence) -> Color {
        guard o.prayer.isPrayer else { return .orange }
        if let m = prayerLog.mark(for: o.id) { return Self.color(m) }
        let now = Date(), end = o.date.addingTimeInterval(TimeInterval(prayerLog.graceMinutes * 60))
        guard o.date <= now else { return .orange }
        let evs = (try? tracker.db?.events(from: o.date.addingTimeInterval(-600), to: min(now, end.addingTimeInterval(3600)))) ?? []
        return prayerLog.check(o, events: evs, now: now).shown.map(Self.color) ?? .orange
    }

    static func color(_ m: PrayerMark) -> Color {
        switch m { case .onTime: .green; case .late: .orange; case .missed: .red }
    }

    private var prayerMarks: [(weekday: Int, name: String, minute: Int)] {
        let cal = Calendar.current
        return prayers.occurrences().filter { $0.date >= weekStart && $0.date < weekEnd }.map {
            (cal.component(.weekday, from: $0.date), $0.prayer.localizedName, cal.component(.hour, from: $0.date) * 60 + cal.component(.minute, from: $0.date))
        }
    }

    private var blockGhosts: [(cells: Set<WeekCell>, color: Color)] {
        guard showBlocks else { return [] }
        return engine.blocks.filter { $0.enabled && $0.schedule.mode == .weekly }.map { ($0.schedule.cells, Color.red.opacity(0.6)) }
    }

    private var dayTitles: [String] {
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "EEEE d"
        return (0..<7).map { i in
            // Column i is weekday i+1 (Sunday first).
            let d = Calendar.current.date(byAdding: .day, value: i, to: sundayOfWeek)!
            return f.string(from: d)
        }
    }

    private var sundayOfWeek: Date { weekStart }

    private var todayColumn: Int? {
        let now = Date()
        guard now >= weekStart && now < weekEnd else { return nil }
        return Calendar.current.component(.weekday, from: now) - 1
    }

    private var weekTitle: String {
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "d MMMM"
        let end = Calendar.current.date(byAdding: .day, value: 6, to: weekStart)!
        return "\(f.string(from: weekStart)) – \(f.string(from: end))"
    }

    /// A calendar box as a time span: everything used in that time.
    private func span(_ b: WeekGridView.Box) -> LabelSpan {
        let dayStart = Calendar.current.date(byAdding: .day, value: b.weekday - 1, to: weekStart)!
        return LabelSpan(target: nil, start: dayStart.addingTimeInterval(TimeInterval(b.start * 60)),
                         end: dayStart.addingTimeInterval(TimeInterval(b.end * 60)), exact: true)
    }

    private func shift(_ days: Int) { weekStart = Calendar.current.date(byAdding: .day, value: days, to: weekStart)! }

    private func date(for c: WeekCell) -> Date {
        Calendar.current.date(byAdding: .day, value: c.weekday - 1, to: sundayOfWeek)!.addingTimeInterval(TimeInterval(c.minute * 60))
    }

    private func nextHalfHour() -> Date {
        let t = Date().timeIntervalSinceReferenceDate
        return Date(timeIntervalSinceReferenceDate: (t / 1800).rounded(.up) * 1800)
    }

    private func newEvent(at start: Date) {
        let defaultCal = calendar.store.defaultCalendarForNewEvents?.calendarIdentifier
        editing = EventDraft(id: nil, title: "", start: start, end: start.addingTimeInterval(3600), calendarID: defaultCal ?? "", notes: "")
    }

    private func open(_ eventID: String) {
        guard let e = calendar.store.event(withIdentifier: eventID) else { return }
        editing = EventDraft(id: eventID, title: e.title ?? "", start: e.startDate, end: e.endDate, calendarID: e.calendar.calendarIdentifier, notes: e.notes ?? "")
    }
}

struct EventDraft: Identifiable {
    var id: String?
    var title: String
    var start: Date
    var end: Date
    var calendarID: String
    var notes: String
    var sheetID: String { id ?? "new" }
}
extension EventDraft: Hashable {}

/// New / edit event sheet. Saving writes to the Mac's calendar, which syncs to Google, iCloud, Notion Calendar…
struct EventEditor: View {
    @Environment(CalendarSync.self) private var calendar
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.closePopup) private var closePopup
    private func dismiss() { if let c = closePopup { c() } else { systemDismiss() } }
    @State var draft: EventDraft
    let saved: () -> Void
    @State private var error: String?
    @Environment(EventWorkStore.self) private var eventWork
    @Environment(ActivityTracker.self) private var tracker
    @State private var work = EventWork(key: "", scope: .sameTitle)
    @State private var keywords = ""
    @State private var recentApps: [ActivityRow] = []
    @Environment(PrayerStore.self) private var prayerTimes
    @Environment(PrayerLogStore.self) private var prayerLogForEditor
    /// The event falls in a prayer's time (getting ready → end of its on-time window): don't ask for work apps.
    private var duringPrayer: String? {
        prayerTimes.occurrences().first { o in
            o.prayer.isPrayer && draft.start < o.date.addingTimeInterval(TimeInterval(prayerLogForEditor.graceMinutes * 60))
                && draft.end > o.date.addingTimeInterval(TimeInterval(-BlockEngine.prepMinutes * 60))
                && draft.start >= o.date.addingTimeInterval(TimeInterval(-BlockEngine.prepMinutes * 60))
        }?.prayer.localizedName
    }
    @State private var recentSites: [ActivityRow] = []
    @State private var showUsed = true
    @State private var showPlan = true

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.id == nil ? "حدث جديد" : "تعديل الحدث").font(Typo.heading(20))
                .contentShape(Rectangle())
                .onTapGesture { NSApp.keyWindow?.makeFirstResponder(nil) }
            TextField("العنوان", text: $draft.title).textFieldStyle(.roundedBorder)
            Form {
                DatePicker("من", selection: $draft.start)
                DatePicker("إلى", selection: $draft.end, in: draft.start...)
                Picker("التقويم", selection: $draft.calendarID) {
                    ForEach(calendar.calendars, id: \.calendarIdentifier) { c in
                        HStack { Circle().fill(Color(cgColor: c.cgColor)).frame(width: 8, height: 8); Text("\(c.title) · \(c.source.title)") }
                            .tag(c.calendarIdentifier)
                    }
                }
                TextField("ملاحظات", text: $draft.notes, axis: .vertical).lineLimit(2...5)
                if draft.start < Date() {
                    Section {
                        let used = (try? tracker.db?.events(from: draft.start, to: min(draft.end, Date()))) ?? []
                        if !showUsed {
                            Text("على الجهاز: \(durationText(ActivitySummary.total(used)))").foregroundStyle(.secondary)
                        } else if used.isEmpty {
                            Text("لم يُسجَّل نشاط على الجهاز في هذا الوقت.").foregroundStyle(.secondary)
                        } else {
                            LabeledContent("على الجهاز", value: durationText(ActivitySummary.total(used)))
                            FlowLayout(spacing: 6) {
                                ForEach(Array(ActivitySummary.userApplications(used).prefix(8))) { r in usedChip(AnyView(AppIcon(bundleID: r.bundleID ?? r.id, size: 14)), r.title, r.duration) }
                                ForEach(Array(ActivitySummary.websites(used).prefix(8))) { r in usedChip(AnyView(SiteIcon(domain: r.title, size: 14)), r.title, r.duration) }
                            }
                        }
                    } header: { foldHeader("ما الذي استخدمته في هذا الوقت؟", $showUsed) }
                }
                if let p = duringPrayer {
                    Section { Label("هذا وقت صلاة \(p): لا حاجة لتحديد تطبيقات للعمل.", systemImage: "moon.stars").foregroundStyle(.secondary) }
                } else {
                Section {
                    if showPlan {
                    WorkPicker(apps: $work.workApps, sites: $work.workSites,
                               excluded: Binding(get: { work.excludedSites ?? [] }, set: { work.excludedSites = $0 }), keywords: $keywords)
                    TextField("كلمات المشروع", text: $keywords, prompt: Text("مثال: اسم المشروع، التقرير"))
                    Toggle("احجب المشتتات أثناء هذا الحدث", isOn: $work.blockDistractions)
                        .onChange(of: work.blockDistractions) { NSApp.keyWindow?.makeFirstResponder(nil) }
                    Picker("ينطبق على", selection: $work.scope) {
                        Text("كل الأحداث بنفس الاسم").tag(EventWork.Scope.sameTitle)
                        Text("هذا الحدث فقط").tag(EventWork.Scope.thisEvent)
                    }
                    }
                } header: { foldHeader(draft.end < Date() ? "ما الذي خطّطت لاستخدامه في هذا الوقت؟" : "ما الذي ستستخدمه في هذا الوقت؟", $showPlan) } footer: {
                    Text("أثناء الحدث يقيس وقتي تركيزك على هذه التطبيقات والمواقع وكلمات المشروع، ويطلب منك تقييمًا قصيرًا في نهايته.").font(.caption)
                }
                }
            }
            .formStyle(.grouped)
            if let error { Text(error).foregroundStyle(.red).font(.callout) }
            HStack {
                if draft.id != nil {
                    Button("حذف", role: .destructive) { remove() }
                }
                Spacer()
                Button("إلغاء") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("حفظ") { save() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(draft.title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 560, height: 680)
        .onAppear {
            calendar.loadCalendars()
            let since = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
            let evs = (try? tracker.db?.events(from: since, to: .now)) ?? []
            recentApps = Array(ActivitySummary.userApplications(evs).prefix(12))
            recentSites = Array(ActivitySummary.websites(evs).prefix(10))
            if let id = draft.id, let e = calendar.store.event(withIdentifier: id), let r = eventWork.rule(for: e) {
                work = r; keywords = r.keywords.joined(separator: "، ")
            }
        }
    }

    private func save() {
        let store = calendar.store
        let e = draft.id.flatMap { store.event(withIdentifier: $0) } ?? EKEvent(eventStore: store)
        e.title = draft.title
        e.startDate = draft.start
        e.endDate = max(draft.end, draft.start.addingTimeInterval(900))
        e.notes = draft.notes.isEmpty ? nil : draft.notes
        if let c = store.calendar(withIdentifier: draft.calendarID) { e.calendar = c } else { e.calendar = store.defaultCalendarForNewEvents }
        do {
            try store.save(e, span: .thisEvent)
            var w = work
            w.key = EventWork.key(for: e, scope: w.scope)
            w.keywords = keywords.split(whereSeparator: { "،,".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
            eventWork.remove(for: e)
            eventWork.set(w)
            saved(); dismiss()
        } catch { self.error = error.localizedDescription }
    }

    /// Section title with a fold/unfold toggle.
    private func foldHeader(_ title: LocalizedStringKey, _ open: Binding<Bool>) -> some View {
        Button { withAnimation(.easeOut(duration: 0.18)) { open.wrappedValue.toggle() } } label: {
            HStack {
                Text(title)
                Spacer()
                Image(systemName: "chevron.down").rotationEffect(.degrees(open.wrappedValue ? 0 : (AppLanguage.isRightToLeft ? 90 : -90)))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func usedChip(_ icon: AnyView, _ title: String, _ d: TimeInterval) -> some View {
        HStack(spacing: 5) {
            icon
            Text(title).lineLimit(1)
            Text(durationText(d)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
        .padding(.horizontal, 8).padding(.vertical, 4)
        .background(Color.primary.opacity(0.06), in: Capsule())
    }

    private func workChips(_ rows: [ActivityRow], isSite: Bool) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(rows) { r in
                let key = isSite ? r.title : (r.bundleID ?? r.id)
                let on = isSite ? work.workSites.contains(key) : work.workApps.contains { $0.bundleID == key }
                Button {
                    // Clicking elsewhere must leave the date fields: otherwise typed digits change the time.
                    NSApp.keyWindow?.makeFirstResponder(nil)
                    if isSite {
                        if on { work.workSites.removeAll { $0 == key } } else { work.workSites.append(key) }
                    } else {
                        if on { work.workApps.removeAll { $0.bundleID == key } } else { work.workApps.append(BlockedApp(bundleID: key, name: r.title)) }
                    }
                } label: {
                    HStack(spacing: 5) {
                        if isSite { SiteIcon(domain: r.title, size: 14) } else { AppIcon(bundleID: key, size: 14) }
                        Text(r.title).lineLimit(1)
                        if on { Image(systemName: "checkmark").font(.caption.bold()) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(on ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func remove() {
        guard let id = draft.id, let e = calendar.store.event(withIdentifier: id) else { return }
        do { try calendar.store.remove(e, span: .thisEvent); saved(); dismiss() } catch { self.error = error.localizedDescription }
    }
}

/// Shown until the calendar is connected: what to do for each kind of calendar.
struct ConnectCalendarView: View {
    @Environment(CalendarSync.self) private var calendar

    static func openInternetAccounts() {
        let urls = ["x-apple.systempreferences:com.apple.Internet-Accounts-Settings.extension",
                    "x-apple.systempreferences:com.apple.preferences.internetaccounts"]
        for u in urls { if let url = URL(string: u), NSWorkspace.shared.open(url) { return } }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("اربط تقويمك").screenTitle()
            Text("يستخدم وقتي تقويم الماك نفسه، لذلك يظهر هنا أي تقويم مربوط به ويتزامن في الاتجاهين: الحدث الذي تضيفه هنا يظهر في هاتفك وفي Google وNotion Calendar.")
                .foregroundStyle(.secondary).frame(maxWidth: 560, alignment: .leading)
            row(1, "اسمح لوقتي بالوصول إلى التقويم", "مرة واحدة فقط.") {
                Button("السماح بالوصول إلى التقويم") { Task { await calendar.requestAccess() } }.buttonStyle(.borderedProminent)
            }
            row(2, "هل تستخدم Google Calendar أو Notion Calendar؟", "أضف حساب Google في إعدادات الماك › Internet Accounts، وفعّل «التقويمات». يقرأ Notion Calendar من حساب Google نفسه، فيتزامن كل شيء.") {
                Button("فتح Internet Accounts") { Self.openInternetAccounts() }
            }
            row(3, "Outlook أو حساب عمل؟", "الطريقة نفسها: أضفه من Internet Accounts (Microsoft Exchange).") { EmptyView() }
            row(4, "iCloud", "إذا كنت مسجّل الدخول بحساب Apple، فتقويم iCloud مربوط مسبقًا.") { EmptyView() }
            if let s = calendar.status { Text(s).foregroundStyle(.orange) }
        }
        .padding(28)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row<A: View>(_ n: Int, _ title: LocalizedStringKey, _ detail: LocalizedStringKey, @ViewBuilder action: () -> A) -> some View {
        HStack(alignment: .top, spacing: 14) {
            Text(verbatim: "\(n)").font(.headline).frame(width: 28, height: 28).background(.tint.opacity(0.18), in: Circle())
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.headline)
                Text(detail).foregroundStyle(.secondary).frame(maxWidth: 520, alignment: .leading)
                action().padding(.top, 4)
            }
        }
    }
}

/// «تقويم جديد…»: creates a real calendar in one of the accounts on this Mac (iCloud, Google…).
struct NewCalendarSheet: View {
    var onDone: () -> Void
    @Environment(CalendarSync.self) private var calendar
    @Environment(\.closePopup) private var closePopup
    @State private var name = ""
    @State private var color = Color.blue
    @State private var sourceID = ""
    @State private var error: String?

    private var sources: [EKSource] {
        calendar.store.sources.filter { s in
            s.sourceType != .birthdays && s.sourceType != .subscribed &&
            !s.calendars(for: .event).isEmpty || s.sourceType == .local
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("تقويم جديد").font(.title2.weight(.semibold))
            Form {
                TextField("الاسم", text: $name, prompt: Text("مثال: الدراسة"))
                ColorPicker("اللون", selection: $color, supportsOpacity: false)
                Picker("الحساب", selection: $sourceID) {
                    ForEach(sources, id: \.sourceIdentifier) { s in Text(s.title).tag(s.sourceIdentifier) }
                }
            }
            .formStyle(.grouped)
            if let error { Text(error).font(.caption).foregroundStyle(.red) }
            HStack {
                Button("إلغاء") { closePopup?() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("إنشاء") { create() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty || sourceID.isEmpty)
            }
        }
        .padding(20).frame(width: 420)
        .onAppear { sourceID = calendar.store.defaultCalendarForNewEvents?.source.sourceIdentifier ?? sources.first?.sourceIdentifier ?? "" }
    }

    private func create() {
        guard let src = calendar.store.sources.first(where: { $0.sourceIdentifier == sourceID }) else { return }
        let c = EKCalendar(for: .event, eventStore: calendar.store)
        c.title = name.trimmingCharacters(in: .whitespaces)
        c.cgColor = NSColor(color).cgColor
        c.source = src
        do { try calendar.store.saveCalendar(c, commit: true); onDone(); closePopup?() }
        catch { self.error = String(localized: "تعذّر إنشاء التقويم في هذا الحساب. جرّب حسابًا آخر.") }
    }
}
