import AppKit
import SwiftUI

/// Start a focus session: what is work in THIS session, project keywords, duration.
struct StartSessionSheet: View {
    @Store private var focus: FocusStore
    @Store private var tracker: ActivityTracker
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.closePopup) private var closePopup
    private func dismiss() { if let c = closePopup { c() } else { systemDismiss() } }
    @State private var title = ""
    @State private var minutes = 50
    @State private var durationMode = 0
    @State private var endAt = Date().addingTimeInterval(3600)
    @State private var pickedApps: [BlockedApp] = []
    @State private var pickedSites: [String] = []
    @State private var pickedExcluded: [String] = []
    @State private var keywords = ""
    @State private var blockDistractions = true
    @State private var recentApps: [ActivityRow] = []
    @State private var recentSites: [ActivityRow] = []
    @State private var extraSite = ""
    @State private var endBeforePrayer = false
    @State private var preset: UUID?
    @State private var presetTouched = false
    @Store private var prayers: PrayerStore
    @Store private var engine: BlockEngine

    /// Set when this sheet edits the running session instead of starting a new one.
    private var editing: FocusSession? { focus.editingID.flatMap { id in focus.sessions.first { $0.id == id } } }

    /// Editing a session whose block list is locked: the edit may only make it stricter (like the list itself).
    private var lockedEdit: Bool { editing.map { $0.blockDistractions && engine.presetLocked($0.presetID) } ?? false }

    private var plannedEnd: Date {
        durationMode == 1 ? max(endAt, Date().addingTimeInterval(300)) : Date().addingTimeInterval(TimeInterval(max(5, minutes) * 60))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(editing == nil ? "جلسة تركيز جديدة" : "تعديل الجلسة").font(Typo.heading(22))
            Form {
                TextField("على ماذا ستعمل؟", text: $title, prompt: Text("مثال: مذاكرة الفصل الثالث"))
                Picker("المدة", selection: $durationMode) {
                    Text("مدة محددة").tag(0)
                    Text("حتى ساعة معينة").tag(1)
                }
                .pickerStyle(.segmented)
                if durationMode == 0 {
                    HStack {
                        ForEach([25, 50, 90], id: \.self) { m in
                            Button("\(m) د") { minutes = m }.buttonStyle(.bordered).tint(minutes == m ? .accentColor : .secondary)
                        }
                        Spacer()
                        TextField("", value: $minutes, format: .number).frame(width: 56).multilineTextAlignment(.center)
                        Stepper("", value: $minutes, in: 5...600, step: 5).labelsHidden()
                        Text("دقيقة")
                    }
                } else {
                    DatePicker("تنتهي الجلسة عند", selection: $endAt, in: Date()..., displayedComponents: [.hourAndMinute])
                }
                PrayerCrossingNotice(end: plannedEnd, endBefore: $endBeforePrayer)
                Section {
                    if lockedEdit {
                        Label("قائمة الحظر مقفلة: تقدر تزيد الحظر أو تمدّد الجلسة، لكن ما تقدر تخففه. ما يفتح محظورًا لن يُضاف كعمل.", systemImage: "lock.fill")
                            .font(.callout).foregroundStyle(.orange)
                    }
                    Toggle("احجب المشتتات طوال الجلسة (من قوائم الحظر، ما عدا ما اخترته كعمل)", isOn: $blockDistractions)
                        .disabled(lockedEdit)
                    if blockDistractions {
                        PresetPicker(selection: Binding(get: { preset }, set: { preset = $0; presetTouched = true }))
                            .disabled(lockedEdit)
                        let rules = engine.contents(preset: preset).webRules
                        if rules.needsExtension && !ExtensionBridge.shared.installed { ExtensionNotice() }
                    }
                }
                Section {
                    TextField("كلمات المشروع", text: $keywords, prompt: Text("مثال: اسم المشروع، التقرير"))
                    Text("اكتب كلمات تظهر في اسم الملف أو المجلد أو عنوان الصفحة. هكذا يُحسب وقتك في التطبيق على هذا المشروع فقط، لا على أي مشروع آخر.")
                        .font(.caption).foregroundStyle(.secondary)
                } header: { Text("ما المشروع؟") }
                Section {
                    WorkPicker(apps: $pickedApps, sites: $pickedSites, excluded: $pickedExcluded, keywords: $keywords)
                } header: { Text("ما الذي يُعدّ عملًا في هذه الجلسة؟") } footer: {
                    Text("كل شيء آخر يُحسب تشتتًا. مثلًا: إن كنت تكتب تقريرًا وتحتاج Instagram للبحث، اختره هنا.").font(.caption)
                }
            }
            .formStyle(.grouped)
            .onChange(of: title) {
                // A title used before (a calendar event's title) brings back the list used with it.
                if !presetTouched, let p = FocusStore.rememberedPreset(for: title), engine.presets.contains(where: { $0.id == p }) { preset = p }
            }
            HStack {
                Button("إلغاء") { focus.editingID = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(editing == nil ? "ابدأ الجلسة" : "حفظ التعديلات") { if editing == nil { start() } else { saveEdit() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                    .disabled(title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(20)
        .frame(width: 600, height: 640)
        .onAppear(perform: load)
    }

    private func chips(_ rows: [ActivityRow], selection: Binding<Set<String>>, isSite: Bool) -> some View {
        FlowLayout(spacing: 6) {
            ForEach(rows) { r in
                let key = isSite ? r.title : (r.bundleID ?? r.id)
                let on = selection.wrappedValue.contains(key)
                Button {
                    if on { selection.wrappedValue.remove(key) } else { selection.wrappedValue.insert(key) }
                } label: {
                    HStack(spacing: 5) {
                        if isSite { SiteIcon(domain: r.title, size: 14) } else { AppIcon(bundleID: key, size: 14) }
                        Text(verbatim: chipLabel(r.title)).lineLimit(1).help(r.title)
                        if on { Image(systemName: "checkmark").font(.caption.bold()) }
                    }
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(on ? Color.green.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func load() {
        if let e = editing {
            // Editing the running session: start from what it has now; the length counts from now.
            title = e.title
            durationMode = 0
            minutes = max(5, Int((e.plannedEnd.timeIntervalSinceNow / 60).rounded()))
            endAt = max(e.plannedEnd, Date().addingTimeInterval(300))
            pickedApps = e.workApps; pickedSites = e.workSites; pickedExcluded = e.excludedSites ?? []
            keywords = e.keywords.joined(separator: String(localized: "، "))
            blockDistractions = e.blockDistractions; preset = e.presetID; presetTouched = true
            let since = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
            let evs = (try? tracker.db?.events(from: since, to: .now)) ?? []
            recentApps = Array(ActivitySummary.applications(evs).prefix(14))
            recentSites = Array(ActivitySummary.websites(evs).prefix(14))
            return
        }
        title = focus.startTitle
        if let m = focus.startMinutes { minutes = m; durationMode = 0 }
        endBeforePrayer = focus.startEndBeforePrayer; focus.startEndBeforePrayer = false
        if AppDelegate.snapshotRun, CommandLine.arguments.contains("--demo-preset") {
            engine.addDemoPreset(); focus.startPresetID = engine.presets.first { $0.name == "الكتابة" }?.id; focus.startPresetPicked = true
        }
        if focus.startPresetPicked { preset = focus.startPresetID; presetTouched = true }
        else if let p = FocusStore.rememberedPreset(for: title), engine.presets.contains(where: { $0.id == p }) { preset = p }
        focus.startPresetPicked = false; focus.startPresetID = nil
        let since = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
        let evs = (try? tracker.db?.events(from: since, to: .now)) ?? []
        recentApps = Array(ActivitySummary.applications(evs).prefix(14))
        recentSites = Array(ActivitySummary.websites(evs).prefix(14))
        // Last session's choices as a starting point.
        if let last = focus.sessions.last {
            pickedApps = last.workApps; pickedSites = last.workSites
            keywords = last.keywords.joined(separator: String(localized: "، "))
        }
    }

    private func addSite() {
        if let s = normalizeSite(extraSite) {
            if !pickedSites.contains(s) { pickedSites.append(s) }
            if !recentSites.contains(where: { $0.title == s }) { recentSites.insert(ActivityRow(id: "w|" + s, title: s, duration: 0, kind: .site), at: 0) }
        }
        extraSite = ""
    }

    private func saveEdit() {
        guard let e = editing else { return }
        let kw = keywords.split(whereSeparator: { "،,".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var end = plannedEnd
        if endBeforePrayer, let o = PrayerPause.crossing(start: Date(), end: end, occurrences: PrayerPause.occurrences(prayers)) {
            end = max(Date().addingTimeInterval(60), PrayerPause.prepTime(o))
        }
        var apps = pickedApps, sites = pickedSites, excluded = pickedExcluded
        var block = blockDistractions, list = blockDistractions ? preset : nil
        if lockedEdit {
            // A locked list may only get stricter: same list, blocking stays on, no earlier end, and nothing new
            // counted as work may open what the list blocks.
            let blocked = engine.contents(preset: e.presetID)
            func opens(_ w: String) -> Bool { blocked.sites.contains { $0 == w || $0.hasPrefix(w + "/") || w.hasPrefix($0) } }
            sites = sites.filter { e.workSites.contains($0) || !opens($0) }
            apps = apps.filter { a in e.workApps.contains { $0.bundleID == a.bundleID } || !blocked.apps.contains { $0.bundleID == a.bundleID } }
            excluded = Array(Set(excluded).union(e.excludedSites ?? [])).sorted()
            block = true; list = e.presetID
            end = max(end, e.plannedEnd)
        }
        focus.edit(e.id) { s in
            s.title = title.trimmingCharacters(in: .whitespaces)
            s.plannedEnd = end
            s.workApps = apps; s.workSites = sites; s.excludedSites = excluded; s.keywords = kw
            s.blockDistractions = block; s.presetID = list
        }
        if blockDistractions { FocusStore.rememberPreset(preset, for: title) }
        focus.editingID = nil
        dismiss()
    }

    private func start() {
        let apps = pickedApps
        let kw = keywords.split(whereSeparator: { "،,".contains($0) }).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var end = plannedEnd
        // «اجعلها تنتهي قبل الصلاة»: the session ends at the get-ready time.
        if endBeforePrayer, let o = PrayerPause.crossing(start: Date(), end: end, occurrences: PrayerPause.occurrences(prayers)) {
            end = max(Date().addingTimeInterval(60), PrayerPause.prepTime(o))
        }
        let s = FocusSession(title: title, taskID: focus.startTaskID, start: Date(), plannedEnd: end,
                             workApps: apps, workSites: pickedSites, keywords: kw, excludedSites: pickedExcluded, blockDistractions: blockDistractions,
                             presetID: blockDistractions ? preset : nil)
        if blockDistractions { FocusStore.rememberPreset(preset, for: title) }
        focus.start(s)
        focus.startTitle = ""; focus.startTaskID = nil; focus.startMinutes = nil; focus.startEndBeforePrayer = false
        dismiss()
    }
}

/// End-of-session review: the numbers, what took the time, and the person's own rating.
struct SessionReviewSheet: View {
    @Store private var focus: FocusStore
    @Store private var tracker: ActivityTracker
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.closePopup) private var closePopup
    private func dismiss() { if let c = closePopup { c() } else { systemDismiss() } }
    @State var session: FocusSession
    @State private var report = SessionReport()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("كيف كانت الجلسة؟").font(Typo.heading(22))
            Text("\(session.title) · \(clockFormatter.string(from: session.start))–\(clockFormatter.string(from: session.end))").foregroundStyle(.secondary)
            HStack(spacing: 12) {
                stat("التركيز", "\(report.focusPercent)%", report.focusPercent >= 70 ? .green : .orange)
                stat("وقت العمل", durationText(report.onTask), .primary)
                stat("التشتت", durationText(report.offTask), .red)
                stat("أطول تركيز متواصل", durationText(report.longestStreak), .primary)
            }
            GroupBox("أين ذهب الوقت") {
                ScrollView {
                    VStack(spacing: 4) {
                        ForEach(report.items.prefix(12)) { it in
                            HStack(spacing: 8) {
                                Text(durationText(it.duration)).monospacedDigit().foregroundStyle(.secondary).frame(width: 60, alignment: .trailing)
                                if let d = it.domain { SiteIcon(domain: d, size: 15) } else if let b = it.bundleID { AppIcon(bundleID: b, size: 15) }
                                Text(verbatim: chipLabel(it.title, max: 48)).lineLimit(1).help(it.title)
                                Text(it.onTask ? "عمل" : "تشتت").font(.caption.weight(.semibold))
                                    .padding(.horizontal, 7).padding(.vertical, 1)
                                    .background((it.onTask ? Color.green : Color.red).opacity(0.2), in: Capsule())
                                if let k = ActivityLabels.shared.current(spans(it)) { LabelTag(kind: k).help("صنّفته بنفسك لهذه الفترة") }
                                Spacer()
                                if !it.onTask {
                                    Button("كان عملًا") { focus.markAsWork(session.id, item: it); refresh() }.controlSize(.small)
                                        .help("أضفه إلى ما يُعدّ عملًا في هذه الجلسة وأعد الحساب")
                                }
                                LabelMenuButton(spans: spans(it))
                            }
                            .contextMenu { LabelMenuItems(spans: spans(it)) }
                        }
                    }
                }
                .frame(height: 180)
            }
            Form {
                Picker("تقييمك للجلسة", selection: Binding(get: { session.rating ?? 0 }, set: { session.rating = $0 == 0 ? nil : $0 })) {
                    Text("—").tag(0)
                    ForEach(1...5, id: \.self) { Text(String(repeating: "★", count: $0)).tag($0) }
                }
                Picker("هل تشتّتّ؟", selection: Binding(get: { session.distraction ?? .none }, set: { session.distraction = $0 })) {
                    ForEach(FocusSession.Distraction.allCases, id: \.self) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                TextField("ملاحظة لنفسك", text: $session.note, prompt: Text("ما الذي ساعدك أو شتّتك؟"), axis: .vertical)
            }
            .formStyle(.grouped)
            HStack {
                Spacer()
                Button("حفظ") { focus.saveReview(session); dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 620)
        .onAppear(perform: refresh)
        .onChange(of: ActivityLabels.shared.revision) { refresh() }
    }

    /// This app or site during the session, for a label set by hand.
    private func spans(_ it: SessionReport.Item) -> [LabelSpan] {
        [LabelSpan(target: it.domain ?? it.bundleID, start: session.start, end: session.end)]
    }

    private func refresh() {
        if let s = focus.sessions.first(where: { $0.id == session.id }) {
            session.workApps = s.workApps; session.workSites = s.workSites
        }
        let evs = (try? tracker.db?.events(from: session.start, to: session.end)) ?? []
        report = FocusRules.report(session, events: evs)
    }

    private func stat(_ label: LocalizedStringKey, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label).font(.caption).foregroundStyle(.secondary)
            Text(value).font(.title2.weight(.semibold)).foregroundStyle(color).monospacedDigit()
        }
        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
    }
}

/// «الجلسات»: history of focus sessions with their focus % and the person's own rating.
struct SessionsView: View {
    @Store private var focus: FocusStore
    @Store private var tracker: ActivityTracker
    @Store private var planSlips: PlanSlipStore
    @Store private var blocks: BlockEngine
    @Store private var prayers: PrayerStore
    @Store private var prayerLog: PrayerLogStore
    @AppStorage("focusScreenMinutes") private var minutes = 25
    @State private var cardEndBeforePrayer = false
    @State private var cardPreset: UUID?

    /// The cards grow when the prayer warning shows (it used to push «ابدأ الجلسة» out of the card).
    private var cardsHeight: CGFloat {
        guard focus.running == nil else { return 320 }
        let base: CGFloat = 352
        let now = Date(), occs = PrayerPause.occurrences(prayers)
        let inside = PrayerPause.current(at: now, occurrences: occs, graceMinutes: prayerLog.graceMinutes).flatMap { prayerLog.manual[$0.id] == true ? nil : $0 }
        let cross = PrayerPause.crossing(start: now, end: now.addingTimeInterval(TimeInterval(minutes * 60)), occurrences: occs)
        return base + (inside != nil ? 34 : 0) + (cross != nil ? 84 : 0)
    }

    private var todaySessions: [FocusSession] { focus.sessions.filter { Calendar.current.isDateInToday($0.start) } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .firstTextBaseline) {
                Text("جلسات التركيز").screenTitle()
                Text("اليوم · \(todaySessions.count)").font(.callout).foregroundStyle(.secondary)
                    .padding(.horizontal, 8).padding(.vertical, 2)
                    .background(.quaternary.opacity(0.6), in: Capsule())
                Spacer()
                if let r = focus.running, r.isPaused {
                    Text("متوقفة للصلاة: \(r.title) · بقي \(durationText(r.remaining()))").foregroundStyle(.orange)
                    Button("استئناف") { focus.resume(r.id) }.buttonStyle(.borderedProminent)
                    Button("تعديل") { focus.openEdit(r.id) }
                    Button("إنهاء الجلسة") { focus.finish(r.id) }
                } else if let r = focus.running {
                    Text("جارية: \(r.title) · تنتهي \(clockFormatter.string(from: r.plannedEnd))").foregroundStyle(.green)
                    Button("تعديل") { focus.openEdit(r.id) }
                    Button("إنهاء الجلسة") { focus.finish(r.id) }
                } else {
                    Button { focus.showStart = true } label: { Label("ابدأ جلسة", systemImage: "scope") }.buttonStyle(.borderedProminent)
                }
            }
            .padding(20)
            HStack(alignment: .top, spacing: 14) {
                startCard
                detailsCard
            }
            // grows with its content (the prayer warning used to push «ابدأ الجلسة» out of the card); both cards keep equal height
            .frame(height: cardsHeight)
            .padding(.horizontal, 20).padding(.bottom, 12)
            Text("في كل جلسة تحدد بنفسك ما يُعدّ عملًا وما يُعدّ تشتتًا، فيُقاس تركيزك على ما يجب أن تعمل عليه، لا على التطبيق المفتوح فقط.")
                .foregroundStyle(.secondary).padding(.horizontal, 20).padding(.bottom, 10)
            if !planSlips.slips.isEmpty {
                DisclosureGroup {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(planSlips.slips.suffix(10).reversed()) { p in
                            HStack(alignment: .firstTextBaseline) {
                                Image(systemName: "arrow.uturn.forward.circle").foregroundStyle(.orange)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text("«\(p.title)» · \(relativeDay(p.originalStart, time: true)) ← \(relativeDay(p.newStart, time: true))").fontWeight(.medium)
                                    Text(p.instead.isEmpty ? String(localized: "لم يُسجَّل نشاط على الجهاز في الوقت الأصلي.")
                                                           : String(localized: "بدلًا منه: \(p.instead.joined(separator: "، "))"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if let off = p.offTask { Text("تشتت \(durationText(off))").font(.caption).foregroundStyle(.red) }
                                Text("على الجهاز \(durationText(p.deviceTime))").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.top, 6)
                } label: {
                    Label("ما فات من خططك: \(planSlips.slips.count) تأجيل", systemImage: "calendar.badge.exclamationmark").font(.headline)
                }
                .padding(.horizontal, 20).padding(.bottom, 10)
            }
            Divider()
            if focus.sessions.isEmpty {
                ContentUnavailableView("لا توجد جلسات بعد", systemImage: "scope", description: Text("ابدأ جلسة من هنا، أو من شريط القائمة، أو من أي مهمة."))
            } else {
                Table(focus.sessions.reversed()) {
                    TableColumn("الجلسة") { s in Text(s.title) }.width(min: 160, ideal: 240)
                    TableColumn("اليوم") { s in Text(relativeDay(s.start, time: true)) }.width(min: 100, ideal: 130)
                    TableColumn("المدة") { s in Text(durationText(s.activeTime())).monospacedDigit() }.width(70)
                    TableColumn("التركيز") { s in
                        let p = FocusRules.report(s, events: (try? tracker.db?.events(from: s.start, to: s.end)) ?? []).focusPercent
                        Text("\(p)%").monospacedDigit().foregroundStyle(p >= 70 ? .green : .orange)
                    }.width(70)
                    TableColumn("تقييمك") { s in Text(s.rating.map { String(repeating: "★", count: $0) } ?? "—") }.width(80)
                    TableColumn("") { s in
                        HStack(spacing: 6) {
                            Button("مراجعة") { focus.reviewing = s }.controlSize(.small)
                            SessionLabelMenu(session: s)
                        }
                    }.width(110)
                }
            }
        }
    }
}

// MARK: - Focus screen cards (same order as the landing-page demo)

extension SessionsView {
    /// «ماذا ستنجز؟»: the title, a ring timer, the duration and the start button.
    var startCard: some View {
        VStack(spacing: 12) {
            Text("ماذا ستنجز؟").font(.caption).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
            if let r = focus.running {
                Text(r.title).font(.headline).lineLimit(1)
            } else {
                @Bindable var focus = focus
                TextField("على ماذا ستعمل؟", text: $focus.startTitle).textFieldStyle(.roundedBorder).multilineTextAlignment(.center)
            }
            TimelineView(.periodic(from: .now, by: 1)) { ctx in ring(now: ctx.date) }
                .frame(width: 140, height: 140)
            if focus.running == nil {
                Picker("المدة", selection: $minutes) {
                    ForEach([25, 50, 90], id: \.self) { Text("\($0) د").tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().frame(width: 200)
                PresetPicker(selection: $cardPreset, compact: true).frame(width: 240)
                PrayerCrossingNotice(end: Date().addingTimeInterval(TimeInterval(minutes * 60)), endBefore: $cardEndBeforePrayer, compact: true)
                Button {
                    focus.startMinutes = minutes; focus.startEndBeforePrayer = cardEndBeforePrayer
                    focus.startPresetID = cardPreset; focus.startPresetPicked = true
                    focus.showStart = true
                } label: { Text("ابدأ الجلسة").padding(.horizontal, 10) }
                    .buttonStyle(.borderedProminent)
            } else if let r = focus.running, r.isPaused {
                HStack {
                    Button("استئناف") { focus.resume(r.id) }.buttonStyle(.borderedProminent)
                    Button("تعديل") { focus.openEdit(r.id) }
                    Button("إنهاء الجلسة") { focus.finish(r.id) }
                }
            } else if let r = focus.running {
                HStack {
                    Button("تعديل الجلسة") { focus.openEdit(r.id) }
                    Button("إنهاء الجلسة") { focus.finish(r.id) }
                }
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }

    @ViewBuilder private func ring(now: Date) -> some View {
        let r = focus.running
        let total = r.map { $0.plannedEnd.timeIntervalSince($0.start) - ($0.pauseIntervals(now: now).reduce(0) { $0 + $1.duration }) } ?? TimeInterval(minutes * 60)
        let left = r.map { $0.remaining(at: now) } ?? total
        let progress = r == nil ? 0 : 1 - left / max(1, total)
        ZStack {
            Circle().stroke(.quaternary, lineWidth: 9)
            Circle().trim(from: 0, to: progress).stroke(.purple, style: StrokeStyle(lineWidth: 9, lineCap: .round)).rotationEffect(.degrees(-90))
            VStack(spacing: 2) {
                Text(verbatim: String(format: "%d:%02d", Int(left) / 60, Int(left) % 60)).font(.system(size: 30, weight: .medium)).monospacedDigit()
                Text(r == nil ? "جاهز" : r?.isPaused == true ? "متوقفة للصلاة" : "جارية").font(.caption).foregroundStyle(r?.isPaused == true ? .orange : .secondary)
            }
        }
        .padding(5)
        .environment(\.layoutDirection, .leftToRight)
    }

    /// Work apps, what gets blocked, and today's sessions.
    var detailsCard: some View {
        let ref = focus.running ?? focus.sessions.last
        let workSites = Set(ref?.workSites ?? [])
        let workApps = Set((ref?.workApps ?? []).map(\.bundleID))
        // The running session's list, or the one picked on the card.
        let content = blocks.contents(preset: focus.running.map(\.presetID) ?? cardPreset)
        let blockedSites = Array(Set(content.sites).subtracting(workSites)).sorted().prefix(8)
        let blockedApps = content.apps.filter { !workApps.contains($0.bundleID) }.prefix(6)
        return VStack(alignment: .leading, spacing: 10) {
            Text("تطبيقات العمل").font(.caption).foregroundStyle(.secondary)
            if (ref?.workApps ?? []).isEmpty && workSites.isEmpty {
                Text("تختارها عند بدء الجلسة.").font(.callout).foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(ref?.workApps ?? []) { a in chip { AppIcon(bundleID: a.bundleID, size: 14) } text: { Text(a.name) } }
                    ForEach(ref?.workSites ?? [], id: \.self) { s in chip { SiteIcon(domain: s, size: 14) } text: { Text(s) } }
                }
            }
            Text("محظور أثناء الجلسة · \(content.name)").font(.caption).foregroundStyle(.secondary).padding(.top, 2)
            if blockedSites.isEmpty && blockedApps.isEmpty {
                Text("لا توجد قوائم حظر بعد.").font(.callout).foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(Array(blockedApps)) { a in chip(off: true) { AppIcon(bundleID: a.bundleID, size: 14) } text: { Text(a.name) } }
                    ForEach(Array(blockedSites), id: \.self) { s in chip(off: true) { SiteIcon(domain: s, size: 14) } text: { Text(s) } }
                }
            }
            Text("جلسات اليوم").font(.caption).foregroundStyle(.secondary).padding(.top, 2)
            if todaySessions.isEmpty {
                Text("لا توجد جلسات اليوم بعد.").font(.callout).foregroundStyle(.secondary)
            }
            ForEach(todaySessions.suffix(4)) { s in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 1.5).fill(.purple).frame(width: 3, height: 18)
                    Text(verbatim: "\u{2066}\(clockFormatter.string(from: s.start))–\(clockFormatter.string(from: s.end))\u{2069}").monospacedDigit()
                    Spacer()
                    Text(s.title).foregroundStyle(.secondary).lineLimit(1)
                }
                .font(.callout)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }

    private func chip<I: View, T: View>(off: Bool = false, @ViewBuilder icon: () -> I, @ViewBuilder text: () -> T) -> some View {
        HStack(spacing: 5) { icon(); text().lineLimit(1).truncationMode(.middle).frame(maxWidth: 200, alignment: .leading).fixedSize(horizontal: false, vertical: true).strikethrough(off).foregroundStyle(off ? .secondary : .primary) }
            .font(.callout)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.primary.opacity(0.06), in: Capsule())
    }
}

/// Wrapping row of chips.
struct FlowLayout: Layout {
    var spacing: CGFloat = 6
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 500
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > w, x > 0 { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
        return CGSize(width: w, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for s in subviews {
            let sz = s.sizeThatFits(.unspecified)
            if x + sz.width > bounds.maxX, x > bounds.minX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            s.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}

/// History row: the apps and sites used during a session, each one can be labelled for that session's time.
struct SessionLabelMenu: View {
    @Store private var tracker: ActivityTracker
    let session: FocusSession
    var body: some View {
        Menu {
            let whole = [LabelSpan(target: nil, start: session.start, end: session.end, exact: true)]
            Menu("كل الجلسة") { LabelMenuItems(spans: whole, wholeTime: true) }
            let items = FocusRules.report(session, events: (try? tracker.db?.events(from: session.start, to: session.end)) ?? []).items
            let targets = Dictionary(items.map { ($0.domain ?? $0.bundleID ?? $0.id, $0.title) }, uniquingKeysWith: { a, _ in a })
            if !targets.isEmpty { Divider() }
            ForEach(targets.sorted { $0.value < $1.value }.prefix(15), id: \.key) { t, title in
                Menu(title) { LabelMenuItems(spans: [LabelSpan(target: t, start: session.start, end: session.end)]) }
            }
        } label: { Image(systemName: "tag") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("صنّف ما استُخدم في هذه الجلسة: تشتت أو عمل")
    }
}

/// «الصلاة أولًا» in the start UI: a session that would run over a prayer's get-ready time
/// stops for it (default) or ends before it; starting inside a prayer's time says so.
struct PrayerCrossingNotice: View {
    @Store private var prayers: PrayerStore
    @Store private var log: PrayerLogStore
    let end: Date
    @Binding var endBefore: Bool
    var compact = false

    var body: some View {
        let now = Date()
        let occs = PrayerPause.occurrences(prayers)
        let inside = PrayerPause.current(at: now, occurrences: occs, graceMinutes: log.graceMinutes).flatMap { log.manual[$0.id] == true ? nil : $0 }
        let cross = PrayerPause.crossing(start: now, end: end, occurrences: occs)
        if inside != nil || cross != nil {
            VStack(alignment: .leading, spacing: 6) {
                if let o = inside {
                    Label("أنت في وقت صلاة \(o.prayer.localizedName) الآن", systemImage: "moon.stars.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(.orange)
                }
                if let o = cross {
                    let m = PrayerPause.minutesBefore(o, from: now)
                    Label("ستقاطعها صلاة \(o.prayer.localizedName) بعد \(m) د", systemImage: "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold)).foregroundStyle(.orange)
                    choice(String(localized: "ابدأ، وتتوقف الجلسة للصلاة ثم أكملها"), on: !endBefore) { endBefore = false }
                    choice(String(localized: "اجعلها تنتهي قبل الصلاة (\(m) د)"), on: endBefore) { endBefore = true }
                }
            }
            .padding(compact ? 8 : 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Color.orange.opacity(0.35)))
        }
    }

    private func choice(_ text: String, on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Image(systemName: on ? "largecircle.fill.circle" : "circle").foregroundStyle(on ? Color.accentColor : .secondary)
                Text(verbatim: text).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
            }
            .font(compact ? .caption : .callout)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
