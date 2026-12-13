import AppKit
import SwiftUI

/// Menu bar text: next prayer countdown ("العصر 0:42"). Tracked time and focus state join in later phases.
struct MenuBarLabel: View {
    // The stores come in directly, not through the SwiftUI environment: the menu bar label lives in the
    // system's status bar and redraws for hours, and macOS can lose its environment there, which crashed the app.
    let prayers: PrayerStore
    let tracker: ActivityTracker
    let engine: BlockEngine
    let calendar: CalendarSync
    let focus: FocusStore
    let eventWork: EventWorkStore
    let taskStore: TaskStore
    let planSlips: PlanSlipStore
    let prayerLog: PrayerLogStore
    let sync: SyncFolder
    let projects: ProjectModel
    let service: BlockerService
    let workPresets: WorkPresetStore
    init(prayers: PrayerStore, tracker: ActivityTracker, engine: BlockEngine, calendar: CalendarSync, focus: FocusStore, eventWork: EventWorkStore, taskStore: TaskStore, planSlips: PlanSlipStore, prayerLog: PrayerLogStore, sync: SyncFolder, projects: ProjectModel, service: BlockerService, workPresets: WorkPresetStore) {
        self.prayers = prayers
        self.tracker = tracker
        self.engine = engine
        self.calendar = calendar
        self.focus = focus
        self.eventWork = eventWork
        self.taskStore = taskStore
        self.planSlips = planSlips
        self.prayerLog = prayerLog
        self.sync = sync
        self.projects = projects
        self.service = service
        self.workPresets = workPresets
    }
    @Environment(\.openWindow) private var openWindow
    @State private var now = Date()
    private static var openedAtLaunch = false
    // A TimelineView inside a MenuBarExtra label re-renders without end and freezes launch, so tick with a timer.
    private let tick = Timer.publish(every: 30, on: .main, in: .common).autoconnect()

    var body: some View {
        HStack(spacing: 4) {
            if let img = MenuBarLabel.glyph { Image(nsImage: img) }
            Text(title).monospacedDigit()
        }
            .onReceive(tick) { now = $0 }
            .task {
                // The menu bar label always exists at launch: open the main window from it once.
                guard !Self.openedAtLaunch else { return }
                Self.openedAtLaunch = true
                tracker.start()
                // Back at the Mac after being away: ask «ماذا فعلت أثناء غيابك؟» in a small floating window,
                // even when the main window is closed (snapshot runs show it inside the window instead).
                // Every floating window (away, prayer card, notices, freeze) gets all of the app's stores,
                // so no view inside one can ever miss one (a missing store crashes SwiftUI).
                let (t, p, l, pr, c, b, sv, tk, f, ew, wp, ps, sy) = (tracker, prayers, prayerLog, projects, calendar, engine, service,
                                                                      taskStore, focus, eventWork, workPresets, planSlips, sync)
                PanelEnvironment.wrap = { v in AnyView(v.waqtEnvironment(p, c, t, b, sv, pr, tk, f, l, ew, wp, ps, sy)) }
                if !AppDelegate.snapshotRun {
                    tracker.onCameBack = { period in AwayPanel.shared.show(AnyView(AwaySheet(period: period))) }
                }
                // `--fake-away 45` (hidden): pretend you just came back after 45 minutes away.
                let a = CommandLine.arguments
                if let i = a.firstIndex(of: "--fake-away"), i + 1 < a.count, let m = Double(a[i + 1]) {
                    let period = AwayPeriod(start: Date().addingTimeInterval(-m * 60), end: Date())
                    tracker.pendingAway = period
                    tracker.onCameBack?(period)
                }
                engine.start(prayers: prayers, calendar: calendar, tracker: tracker)
                focus.tasks = taskStore; focus.prayers = prayers; focus.prayerLog = prayerLog; focus.planSlips = planSlips
                focus.openMain = { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                AppDelegate.openMainWindow = { if !AppDelegate.snapshotRun { NSApp.setActivationPolicy(.regular) }; openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }
                PrayerNag.shared.log = prayerLog; PrayerNag.shared.tracker = tracker
                focus.attach(engine, calendar: calendar, eventWork: eventWork, tracker: tracker)
                // The assistant and `Waqt --mcp` (Claude) act on these same stores through one tool layer.
                WaqtToolbox.live = .app(tasks: taskStore, focus: focus, engine: engine, prayers: prayers, prayerLog: prayerLog,
                                        tracker: tracker, calendar: calendar)
                AssistantBridge.shared.start()
                sync.start(tasks: taskStore, focus: focus, log: prayerLog, tracker: tracker)
                PrayerAutoRefresh.run(prayers)
                Updater.shared.start()
                Timer.scheduledTimer(withTimeInterval: 3 * 3600, repeats: true) { _ in PrayerAutoRefresh.run(prayers) }
                // Started with the Mac, or relaunched in the background: stay quietly in the menu bar.
                if !AppDelegate.quietLaunch {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
            }
    }

    static let glyph: NSImage? = {
        guard let url = Bundle.main.url(forResource: "menubar", withExtension: "png"), let img = NSImage(contentsOf: url) else { return nil }
        img.isTemplate = true
        img.size = NSSize(width: 18, height: 18)
        return img
    }()

    private var title: String {
        if let s = focus.running { return (s.isPaused ? "⏸ " : "◉ ") + String(s.title.prefix(28)) }
        guard let next = prayers.next(after: now) else { return "" }
        return "\(next.prayer.localizedName) \(countdown(from: now, to: next.date))"
    }
}

struct MenuBarView: View {
    @Environment(FocusStore.self) private var focus
    @Environment(PrayerStore.self) private var prayers
    @Environment(ActivityTracker.self) private var tracker
    @Environment(BlockEngine.self) private var engine
    @Environment(\.openWindow) private var openWindow
    @State private var todayTotal: TimeInterval = 0
    @State private var focusMinutes = 25
    @State private var quickEndBeforePrayer = false
    @State private var quickPreset: UUID? = UserDefaults.standard.string(forKey: "quickFocusPreset").flatMap(UUID.init)

    var body: some View {
        @Bindable var tracker = tracker
        VStack(alignment: .leading, spacing: 12) {
            UpdateBanner { Updater.shared.showPopup = true; openMain() }
            HStack {
                Text("على الجهاز اليوم: \(durationText(todayTotal))").font(Typo.heading(18))
                Spacer()
                Toggle("", isOn: $tracker.isTracking).toggleStyle(.switch).labelsHidden().controlSize(.mini)
                    .help(tracker.isTracking ? "التتبع يعمل" : "التتبع متوقف")
            }
            let today = todays()
            if today.isEmpty {
                Text("لا توجد مواقيت لهذا اليوم. استورد ملف الشهر من شاشة الصلاة.").foregroundStyle(.secondary)
            } else {
                Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 6) {
                    ForEach(today) { occ in
                        let isNext = occ.id == prayers.next()?.id
                        GridRow {
                            Text(occ.prayer.localizedName)
                            Text(clockFormatter.string(from: occ.date)).monospacedDigit()
                        }
                        .fontWeight(isNext ? .bold : .regular)
                        .foregroundStyle(occ.date < .now ? .secondary : .primary)
                    }
                }
            }
            Divider()
            if engine.active.isEmpty {
                Text("لا يوجد حظر يعمل الآن.").foregroundStyle(.secondary)
            } else {
                ForEach(engine.active) { b in
                    HStack {
                        Circle().fill(.green).frame(width: 7, height: 7)
                        Text("«\(b.name)» يعمل")
                        Spacer()
                        if let c = engine.nextChange(b) { Text("استراحة \(clockFormatter.string(from: c))").foregroundStyle(.secondary).font(.caption) }
                    }
                }
            }
            if let s = focus.running {
                SessionLiveCard(session: s) { openMain() }
            } else {
                Button { focus.showStart = true; openMain() } label: { Label("ابدأ جلسة تركيز…", systemImage: "scope") }
            }
            if let q = engine.quickPause {
                HStack {
                    Image(systemName: "pause.circle.fill").foregroundStyle(.orange)
                    Text("الحظر السريع متوقف للصلاة · بقي \(durationText(q.remaining))").font(.callout)
                    Spacer()
                    Button("استئناف") { engine.resumeQuickFocus(); PrayerNag.shared.closeResume() }.controlSize(.small)
                }
            }
            HStack {
                Picker("", selection: $focusMinutes) { ForEach([15, 25, 45, 60, 90], id: \.self) { Text("\($0) د").tag($0) } }
                    .labelsHidden().frame(width: 80)
                Button("حظر سريع") { startFocus() }
                    .help("يشغّل حظر «تركيز سريع» بقائمة الحظر المختارة، لمدة محددة ومقفلًا بمؤقت")
            }
            PresetPicker(selection: $quickPreset, compact: true).controlSize(.small)
            PrayerCrossingNotice(end: Date().addingTimeInterval(TimeInterval(focusMinutes * 60)), endBefore: $quickEndBeforePrayer, compact: true)
            Divider()
            HStack {
                Button("فتح وقتي") {
                    openWindow(id: "main")
                    NSApp.activate(ignoringOtherApps: true)
                }
                Spacer()
                Button("إنهاء وقتي") { AppDelegate.reallyQuit = true; NSApp.terminate(nil) }
            }
        }
        .padding(16)
        .frame(width: 280)
        .onAppear {
            let day = Calendar.current.startOfDay(for: .now)
            todayTotal = ActivitySummary.total((try? tracker.db?.events(from: day, to: .now)) ?? [])
        }
    }

    private func openMain() { openWindow(id: "main"); NSApp.activate(ignoringOtherApps: true) }

    private func startFocus() {
        var m = focusMinutes
        // «اجعلها تنتهي قبل الصلاة»: quick focus ends at the get-ready time.
        if quickEndBeforePrayer, let o = PrayerPause.crossing(start: Date(), end: Date().addingTimeInterval(TimeInterval(m * 60)), occurrences: PrayerPause.occurrences(prayers)) {
            m = PrayerPause.minutesBefore(o, from: Date())
        }
        engine.startQuickFocus(minutes: m, preset: quickPreset)
    }

    private func todays() -> [PrayerStore.Occurrence] {
        let cal = Calendar.current
        return prayers.occurrences(includeSunrise: true).filter { cal.isDateInToday($0.date) }
    }
}

/// The running session in the menu-bar panel: time passed and left, focus vs distraction, and controls.
struct SessionLiveCard: View {
    let session: FocusSession
    let openMain: () -> Void
    @Environment(FocusStore.self) private var focus
    @Environment(ActivityTracker.self) private var tracker
    @State private var report = SessionReport()
    @State private var now = Date()
    private let tick = Timer.publish(every: 10, on: .main, in: .common).autoconnect()

    var body: some View {
        let passed = session.activeTime(now: now)
        let total = passed + session.remaining(at: now)
        VStack(alignment: .leading, spacing: 8) {
            Label(session.title, systemImage: session.isPaused ? "pause.circle.fill" : "scope").font(.headline).foregroundStyle(session.isPaused ? .orange : .green)
            if session.isPaused {
                Text("متوقفة للصلاة").font(.caption.weight(.semibold)).foregroundStyle(.orange)
            }
            ProgressView(value: passed, total: max(total, 1)).tint(.green)
            HStack {
                Text("مضى \(durationText(passed))")
                Spacer()
                Text("بقي \(durationText(max(0, total - passed)))")
            }
            .font(.caption).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                bar(String(localized: "تركيز"), report.onTask, .green)
                bar(String(localized: "تشتت"), report.offTask, .red)
                bar(String(localized: "بعيد"), report.away, .gray)
            }
            Toggle("احجب المشتتات", isOn: Binding(get: { focus.running?.blockDistractions ?? false },
                                                 set: { v in focus.update(session.id) { $0.blockDistractions = v } }))
            Toggle("تنبيهات التشتت", isOn: Binding(get: { focus.distractionWarnings }, set: { focus.distractionWarnings = $0 }))
            HStack {
                if session.isPaused {
                    Button("استئناف") { focus.resume(session.id) }.buttonStyle(.borderedProminent)
                } else {
                    Button("+10 د") { focus.update(session.id) { $0.plannedEnd = $0.plannedEnd.addingTimeInterval(600) } }
                }
                Spacer()
                Button("إنهاء ومراجعة") { focus.finish(session.id); openMain() }
            }
        }
        .toggleStyle(.switch).controlSize(.small)
        .padding(10)
        .background((session.isPaused ? Color.orange : .green).opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
    }

    private func bar(_ title: String, _ t: TimeInterval, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.caption2).foregroundStyle(.secondary)
            Text(durationText(t)).font(.callout.weight(.semibold)).monospacedDigit().foregroundStyle(color)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func refresh() {
        now = Date()
        let evs = (try? tracker.db?.events(from: session.start, to: now)) ?? []
        var live = FocusSession(title: session.title, start: session.start, plannedEnd: now,
                                workApps: session.workApps, workSites: session.workSites,
                                keywords: session.keywords, excludedSites: session.excludedSites)
        live.pauses = session.pauses
        report = FocusRules.report(live, events: evs)
    }
}
