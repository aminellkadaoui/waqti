import AppKit
import SwiftUI

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case tasks, assistant, activities, sessions, stats, reports, blocks, schedule, prayer, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: String(localized: "المهام")
        case .assistant: String(localized: "المساعد")
        case .activities: String(localized: "النشاطات")
        case .sessions: String(localized: "جلسات التركيز")
        case .stats: String(localized: "الإحصائيات")
        case .reports: String(localized: "التقارير")
        case .blocks: String(localized: "الحظر")
        case .schedule: String(localized: "التقويم")
        case .prayer: String(localized: "الصلاة")
        case .settings: String(localized: "الإعدادات")
        }
    }

    var symbol: String {
        switch self {
        case .tasks: "checklist"
        case .assistant: "bubble.left.and.text.bubble.right"
        case .activities: "calendar.day.timeline.right"
        case .sessions: "scope"
        case .stats: "chart.bar.xaxis"
        case .reports: "chart.pie"
        case .blocks: "hand.raised"
        case .schedule: "calendar"
        case .prayer: "moon.stars"
        case .settings: "gearshape"
        }
    }

    /// Which build phase brings the screen (shown on placeholders).
    var phase: String? {
        switch self {
        case .activities, .tasks, .sessions, .assistant: nil
        case .stats, .reports: String(localized: "المرحلة 3 · الإحصائيات والتقارير")
        case .blocks, .schedule: String(localized: "المرحلة 4 · الحظر")
        case .prayer, .settings: nil
        }
    }
}

struct MainView: View {
    /// `--section prayer` (hidden launch argument) opens a screen directly, for screenshots.
    @State private var selection: AppSection? = {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--section"), i + 1 < a.count, let s = AppSection(rawValue: a[i + 1]) { return s }
        return .activities
    }()
    @Store private var projects: ProjectModel
    @Store private var calendar: CalendarSync
    @Store private var tracker: ActivityTracker
    @State private var totals: [String: TimeInterval] = [:]
    @State private var showOnboarding = false
    @State private var showPrayerMissing = false
    @State private var showPrayerSetup = false
    @State private var serviceCard: ServiceCardItem?
    private static var checkedPrayersAtLaunch = false
    private static var checkedServiceAtLaunch = false
    @Store private var service: BlockerService
    @Store private var focus: FocusStore
    @Store private var prayers: PrayerStore

    var body: some View {
        @Bindable var tracker = tracker
        @Bindable var focusBinding = focus
        @Bindable var labels = ActivityLabels.shared
        @Bindable var updater = Updater.shared
        // Coming back is asked in its own floating window (AwayPanel); a snapshot run shows it here instead.
        split.popup(item: AppDelegate.snapshotRun ? $tracker.pendingAway : .constant(nil)) { AwaySheet(period: $0) }
            .popup(isPresented: $focusBinding.showStart) { StartSessionSheet() }
            .popup(item: $focusBinding.reviewing) { SessionReviewSheet(session: $0) }
            .popup(isPresented: $showOnboarding) { OnboardingView() }
            .popup(isPresented: $showPrayerMissing) { PrayerMissingPopup(onAdd: openPrayerSetup) }
            .popup(isPresented: $showPrayerSetup) { PrayerSetupSheet() }
            .popup(item: $labels.noteRequest) { LabelNoteEditor(request: $0) }
            .popup(isPresented: $updater.showPopup, dismissable: !updater.critical) { UpdatePopup() }
            .popup(isPresented: $updater.showWhatsNew) { WhatsNewPopup() }
            .popup(item: $serviceCard) { ServiceSetupCard(kind: $0.kind) }
            .task { await checkServiceAtLaunch() }
            .onAppear { if !UserDefaults.standard.bool(forKey: "onboarded") { showOnboarding = true } }
            .task {
                // Give the launch refresh a moment before saying the times are missing.
                try? await Task.sleep(for: .seconds(2))
                for _ in 0..<20 where prayers.refreshing { try? await Task.sleep(for: .seconds(1)) }
                checkPrayersAtLaunch()
            }
            .onChange(of: showOnboarding) {
                if !showOnboarding { checkPrayersAtLaunch(); Self.checkedServiceAtLaunch = false; Task { await checkServiceAtLaunch() } }
            }
            .task { await Self.snapshotIfAsked() }
            // `--fake-prayer-warning` (hidden, with --snapshot): the start sheet with a prayer 16 minutes away.
            .task { if CommandLine.arguments.contains("--fake-prayer-warning") { focus.startTitle = "مذاكرة"; focus.startMinutes = 50; if !CommandLine.arguments.contains("--no-sheet") { focus.showStart = true } } }
            // `--open-start-sheet` (hidden, with --snapshot): the session start sheet with its «قائمة الحظر» picker.
            // `--open-edit-sheet`: the same sheet editing the running session.
            .task {
                if CommandLine.arguments.contains("--open-start-sheet") { focus.startTitle = "الكتابة"; focus.showStart = true }
                if CommandLine.arguments.contains("--open-edit-sheet"), let r = focus.running { focus.openEdit(r.id) }
            }
            .task { Updater.shared.start() }
            .onReceive(NotificationCenter.default.publisher(for: .showOnboarding)) { _ in showOnboarding = true }
    }

    private var split: some View {
        NavigationSplitView {
            List(selection: $selection) {
                SwiftUI.Section {
                    row(.tasks)
                    row(.assistant)
                }
                SwiftUI.Section("التتبع") {
                    ForEach([AppSection.activities, .sessions, .stats, .reports]) { row($0) }
                }
                SwiftUI.Section("التحكم") {
                    ForEach([AppSection.blocks, .schedule, .prayer]) { row($0) }
                }
                SwiftUI.Section("المشاريع (من تقاويمك)") {
                    projectRow(nil, String(localized: "كل النشاطات"), .secondary)
                    ForEach(projects.projects(calendar)) { p in projectRow(p.id, p.title, p.color) }
                    projectRow(ProjectModel.unassigned, String(localized: "غير مصنّف"), .gray)
                    if !calendar.authorized {
                        Button("اسمح بالوصول إلى التقويم لتظهر مشاريعك") { Task { await calendar.requestAccess() } }
                            .buttonStyle(.link).font(.callout)
                    }
                }
                SwiftUI.Section {
                    row(.settings)
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    UpdateBanner().padding(.horizontal, 10).padding(.bottom, 8)
                    SidebarPrayerFooter()
                }
            }
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            VStack(spacing: 0) {
                PrayerAlertBanner(onAdd: openPrayerSetup)
                detail
            }
        }
    }

    /// `--snapshot file.png` (hidden launch argument): saves the window as a picture after a few seconds,
    /// for checking the layout without screen-recording permission.
    @MainActor private static func snapshotIfAsked() async {
        let a = CommandLine.arguments
        guard let i = a.firstIndex(of: "--snapshot"), i + 1 < a.count else { return }
        try? await Task.sleep(for: .seconds(4))
        let main = NSApp.windows.first(where: { $0.isVisible && $0.frame.width > 500 && $0.sheetParent == nil })
        // An open sheet (e.g. the block-list editor) is its own window: capture it instead.
        guard let view = (main?.attachedSheet ?? main)?.contentView?.superview,
              let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: a[i + 1]))
        // A snapshot run is a second copy of the app: quit so only the normal one stays open.
        exit(0)
    }

    /// Once per launch, while there are no prayer times for today (and not during onboarding).
    /// «فعّل الحظر في كل المتصفحات» (or «تحديث خدمة الحظر» after an app update), once per launch, after the
    /// other launch popups. `--fake-service-card install|update` (hidden, with --snapshot) shows it at once.
    private func checkServiceAtLaunch() async {
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--fake-service-card"), i + 1 < a.count {
            serviceCard = ServiceCardItem(kind: a[i + 1] == "update" ? .update : .install); return
        }
        guard !AppDelegate.snapshotRun, !Self.checkedServiceAtLaunch else { return }
        Self.checkedServiceAtLaunch = true
        try? await Task.sleep(for: .seconds(3))
        var waited = 0
        while waited < 120, showOnboarding || showPrayerMissing || showPrayerSetup || Updater.shared.showPopup
            || Updater.shared.showWhatsNew || focus.showStart || focus.reviewing != nil {
            try? await Task.sleep(for: .seconds(1)); waited += 1
        }
        service.refresh()
        let d = UserDefaults.standard
        if let k = ServiceCardLogic.card(installed: service.installed, outdated: service.needsUpdate,
                                         onboarded: d.bool(forKey: "onboarded"), never: d.bool(forKey: ServiceSetupCard.neverKey)) {
            serviceCard = ServiceCardItem(kind: k)
        }
    }

    private func checkPrayersAtLaunch() {
        guard !Self.checkedPrayersAtLaunch, !showOnboarding else { return }
        Self.checkedPrayersAtLaunch = true
        if !prayers.covers() { showPrayerMissing = true }
    }

    private func openPrayerSetup() {
        selection = .prayer
        showPrayerSetup = true
    }

    @ViewBuilder private var detail: some View {
        switch selection ?? .activities {
        case .tasks: TasksView()
        case .assistant: AssistantView()
        case .activities: ActivitiesView()
        case .sessions: SessionsView()
        case .stats: StatsView()
        case .reports: PeriodReportView()
        case .blocks: BlocksView()
        case .schedule: CalendarView()
        case .prayer: PrayerView()
        case .settings: SettingsView()
        }
    }

    /// A project row: clicking it opens Activities filtered to that project (like Timing's sidebar).
    private func projectRow(_ id: String?, _ title: String, _ color: Color) -> some View {
        Button {
            projects.filter = id
            selection = .activities
        } label: {
            HStack {
                Circle().fill(color).frame(width: 8, height: 8)
                Text(title).fontWeight(projects.filter == id && selection == .activities ? .semibold : .regular)
                Spacer()
                if let t = totals[id ?? "__all__"], t >= 60 {
                    Text(durationText(t)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                        .padding(.horizontal, 6).padding(.vertical, 1).background(.quaternary, in: Capsule())
                }
            }
        }
        .buttonStyle(.plain)
        .onAppear(perform: computeTotals)
        .onChange(of: tracker.revision) { if tracker.revision % 30 == 0 { computeTotals() } }
    }

    /// Today's time per project for the sidebar badges.
    private func computeTotals() {
        let today = WorkDay.interval(WorkDay.label(.now))   // the day begins after Fajr
        let day = today.start
        guard let all = try? tracker.db?.events(from: day, to: .now) else { return }
        let spans = projects.spans(calendar, from: day, to: today.end)
        var t: [String: TimeInterval] = ["__all__": ActivitySummary.total(all)]
        for p in projects.projects(calendar) { t[p.id] = ActivitySummary.total(ProjectModel.pieces(all, spans: spans, project: p.id)) }
        t[ProjectModel.unassigned] = ActivitySummary.total(ProjectModel.pieces(all, spans: spans, project: ProjectModel.unassigned))
        if t != totals { totals = t }
    }

    private func row(_ s: AppSection) -> some View {
        Label(s.title, systemImage: s.symbol).tag(s)
    }
}

/// Bottom of the sidebar: «العصر بعد 1:14:55» and «الاستعداد عند 14:40».
struct SidebarPrayerFooter: View {
    @Store private var prayers: PrayerStore

    var body: some View {
        if let next = prayers.next() {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                let now = ctx.date
                let n = now < next.date ? next : (prayers.next(after: now) ?? next)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(n.prayer.localizedName) بعد \(countdownSeconds(from: now, to: n.date))")
                        .font(.callout.weight(.medium)).monospacedDigit()
                    if BlockEngine.prepMinutes > 0 {
                        Text("الاستعداد عند \(clockFormatter.string(from: n.date.addingTimeInterval(TimeInterval(-BlockEngine.prepMinutes * 60))))")
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.vertical, 10)
                .overlay(alignment: .top) { Divider() }
            }
        }
    }
}

struct ComingSoonView: View {
    let section: AppSection
    var body: some View {
        ContentUnavailableView {
            Label(section.title, systemImage: section.symbol)
        } description: {
            Text("ستتوفر هذه الشاشة في \(section.phase ?? String(localized: "مرحلة قادمة")).")
        }
    }
}

struct SettingsView: View {
    @Store private var tracker: ActivityTracker

    var body: some View {
        @Bindable var tracker = tracker
        Form {
            SwiftUI.Section("اللغة") {
                LanguagePicker()
            }
            SwiftUI.Section("المساعد الذكي") {
                AssistantSettings()
            }
            SwiftUI.Section("الأذونات") {
                PermissionsView()
            }
            SwiftUI.Section("التتبع") {
                Toggle("تسجيل النشاط", isOn: $tracker.isTracking)
                Picker("اعتبرني بعيدًا عن الجهاز إذا مرّت", selection: $tracker.idleThreshold) {
                    ForEach([2, 5, 10, 15], id: \.self) { Text("\($0) دقائق بدون حركة").tag(TimeInterval($0 * 60)) }
                }
                Toggle("اسألني عمّا فعلته عند عودتي", isOn: $tracker.askWhenBack)
                DayBeginsPicker()
            }
            SwiftUI.Section("الأصوات") {
                SoundSettings()
            }
            SwiftUI.Section("يومك والتقارير") {
                DayReportSettings()
            }
            SwiftUI.Section("المزامنة مع الآيفون") {
                LANSyncSettings()
            }
            SwiftUI.Section("أو عبر iCloud Drive") {
                SyncSettings()
            }
            SwiftUI.Section("التحديثات") {
                UpdateSettings()
            }
            SwiftUI.Section("الإعداد") {
                Button("عرض خطوات الإعداد من جديد") { NotificationCenter.default.post(name: .showOnboarding, object: nil) }
            }
            SwiftUI.Section("الخصوصية") {
                Text("كل بياناتك محفوظة على جهازك فقط في ~/Library/Application Support/Waqt. لا يوجد خادم ولا حساب.")
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("الإعدادات")
    }
}

/// «المزامنة مع الآيفون» › «عبر شبكة Wi-Fi»: pairing (code + QR) and paired iPhones (ios/SYNC.md).
struct LANSyncSettings: View {
    @Store private var sync: SyncFolder

    var body: some View {
        @Bindable var lan = sync.lan
        Text("بدون إنترنت ولا حساب: يتصل تطبيق الآيفون بهذا الماك مباشرة عندما يكونان على شبكة Wi-Fi نفسها، وتبقى البيانات داخل شبكتك. المهام والجلسات تُزامَن في الاتجاهين.")
            .foregroundStyle(.secondary)
        Toggle("المزامنة عبر شبكة Wi-Fi", isOn: $lan.enabled)
        if lan.enabled {
            ForEach(lan.devices) { d in
                LabeledContent {
                    Button("إلغاء الربط", role: .destructive) { lan.unpair(d) }
                } label: {
                    Label(d.name, systemImage: "iphone")
                    Text(d.lastSync.map { String(localized: "آخر مزامنة: \(relativeDay($0, time: true))") } ?? String(localized: "لم تتم مزامنة بعد"))
                }
            }
            if let code = lan.pairingCode {
                HStack(alignment: .top, spacing: 18) {
                    if let p = lan.pairingPayload, let img = LANSyncServer.qrImage(p) {
                        Image(nsImage: img).interpolation(.none).resizable().frame(width: 160, height: 160)
                            .padding(8).background(.white, in: RoundedRectangle(cornerRadius: 8))
                    } else {
                        ProgressView().frame(width: 176, height: 176)
                    }
                    VStack(alignment: .leading, spacing: 8) {
                        Text("على الآيفون: افتح «من الماك» › «اربط عبر Wi-Fi»، ثم امسح الرمز أو اكتب الرقم:")
                        Text(code.map { String($0) }.joined(separator: " "))
                            .font(.system(size: 30, weight: .semibold, design: .monospaced)).textSelection(.enabled)
                        Text("الرقم صالح لعشر دقائق ولمرة واحدة.").foregroundStyle(.secondary)
                        Text("قد يسألك الماك أول مرة: «هل تريد السماح لـ Waqti بقبول الاتصالات الواردة؟». اختر «السماح».")
                            .foregroundStyle(.secondary)
                        Button("إلغاء") { lan.endPairing() }
                    }
                }
                .padding(.vertical, 4)
            } else {
                Button(lan.devices.isEmpty ? "ربط آيفون" : "ربط آيفون آخر") { lan.beginPairing() }
            }
            if let p = lan.problem { Text(p).foregroundStyle(.orange) }
            if let port = lan.port, !lan.hosts.isEmpty {
                Text("عنوان هذا الماك: \(lan.hosts.map { "\($0):\(String(port))" }.joined(separator: "، "))")
                    .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
            }
            Text("خارج البيت؟ ثبّت Tailscale المجاني على الجهازين بنفس الحساب، وستعمل المزامنة من أي مكان.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}

/// «أو عبر iCloud Drive»: the folder in iCloud Drive that the iPhone app reads (ios/SYNC.md).
struct SyncSettings: View {
    @Store private var sync: SyncFolder

    var body: some View {
        Text("مجانًا وبدون خادم: يكتب وقتي مهامك وجلساتك وملخص يومك ومواقيت الصلاة في مجلد على iCloud Drive، ويقرؤها تطبيق الآيفون من هناك. المهام والجلسات تُزامَن في الاتجاهين كل دقيقتين.")
            .foregroundStyle(.secondary)
        Text("إذا امتلأت مساحة iCloud تتوقف هذه الطريقة، فاستخدم المزامنة عبر Wi-Fi.")
            .foregroundStyle(.secondary)
        if sync.folderURL != nil {
            LabeledContent("المجلد") { Text(sync.displayPath).lineLimit(1).truncationMode(.middle) }
            LabeledContent("آخر مزامنة") { Text(sync.lastSync.map { relativeDay($0, time: true) } ?? String(localized: "لم تتم بعد")) }
            if let s = sync.status { Text(s).foregroundStyle(.orange) }
            HStack {
                Button("زامن الآن") { sync.sync() }.disabled(sync.busy)
                Button("تغيير المجلد") { sync.chooseFolder() }
                Spacer()
                Button("فصل المجلد", role: .destructive) { sync.unlink() }
            }
            Text("على الآيفون: افتح «من الماك» › «اختر مجلد وقتي في iCloud Drive» واختر المجلد نفسه.")
                .foregroundStyle(.secondary)
        } else {
            if SyncFolder.suggestedFolder != nil {
                Button("استخدم iCloud Drive/Waqti") { sync.useSuggestedFolder() }
                Text("يُنشأ المجلد إن لم يكن موجودًا.").foregroundStyle(.secondary)
            } else {
                Text("iCloud Drive غير مفعّل على هذا الماك. فعّله من إعدادات النظام › حساب Apple › iCloud، أو اختر مجلدًا آخر.")
                    .foregroundStyle(.secondary)
            }
            Button("اختر مجلدًا…") { sync.chooseFolder() }
            if let s = sync.status { Text(s).foregroundStyle(.orange) }
        }
    }
}

extension Notification.Name { static let showOnboarding = Notification.Name("waqt.showOnboarding") }

struct DayReportSettings: View {
    @State private var start = DayReportSettings.date(DailyReport.dayStart)
    @State private var end = DayReportSettings.date(DailyReport.dayEnd)
    @State private var weekday = DailyReport.weeklyDay
    @State private var daily = DailyReport.dailyOn
    @State private var weekly = DailyReport.weeklyOn
    @State private var bedtime = DayReportSettings.date(Wellbeing.bedtime)
    @State private var moveGoal = Wellbeing.moveGoal
    @State private var moveReminder = Wellbeing.moveReminderOn
    @State private var moveAfter = Wellbeing.moveReminderMinutes

    static func date(_ m: Int) -> Date { Calendar.current.startOfDay(for: .now).addingTimeInterval(TimeInterval(m * 60)) }
    static func minutes(_ d: Date) -> Int { Calendar.current.component(.hour, from: d) * 60 + Calendar.current.component(.minute, from: d) }

    var body: some View {
        DatePicker("يبدأ يومي", selection: $start, displayedComponents: .hourAndMinute)
            .onChange(of: start) { DailyReport.dayStart = Self.minutes(start) }
        DatePicker("ينتهي يومي (ويصلني تقرير اليوم)", selection: $end, displayedComponents: .hourAndMinute)
            .onChange(of: end) { DailyReport.dayEnd = Self.minutes(end) }
        Toggle("تقرير يومي في نهاية اليوم", isOn: $daily).onChange(of: daily) { DailyReport.dailyOn = daily }
        Toggle("تقرير أسبوعي", isOn: $weekly).onChange(of: weekly) { DailyReport.weeklyOn = weekly }
        Picker("يوم التقرير الأسبوعي", selection: $weekday) {
            ForEach(1...7, id: \.self) { d in Text(Calendar.current.weekdaySymbols[d - 1]).tag(d) }
        }
        .onChange(of: weekday) { DailyReport.weeklyDay = weekday }
        DatePicker("موعد نومي (الاستخدام بعده يُحسب سهرًا)", selection: $bedtime, displayedComponents: .hourAndMinute)
            .onChange(of: bedtime) { Wellbeing.bedtime = Self.minutes(bedtime) }
        Stepper(value: $moveGoal, in: 10...180, step: 5) { Text("هدف الحركة اليومي: \(moveGoal) دقيقة") }
            .onChange(of: moveGoal) { Wellbeing.moveGoal = moveGoal }
        Toggle("ذكّرني بالحركة بعد جلوس طويل", isOn: $moveReminder).onChange(of: moveReminder) { Wellbeing.moveReminderOn = moveReminder }
        if moveReminder {
            Picker("ذكّرني بعد", selection: $moveAfter) {
                ForEach([45, 60, 90, 120], id: \.self) { Text("\($0) دقيقة متواصلة أمام الجهاز").tag($0) }
            }
            .onChange(of: moveAfter) { Wellbeing.moveReminderMinutes = moveAfter }
        }
    }
}

/// `popup(item:)` needs an identifiable value.
struct ServiceCardItem: Identifiable {
    let kind: ServiceCardLogic.Kind
    var id: Int { kind == .install ? 0 : 1 }
}

/// Where a day begins for the stats, reports and the activity timeline (WorkDay).
struct DayBeginsPicker: View {
    @State private var mode = WorkDay.mode
    var body: some View {
        Picker("يبدأ اليوم", selection: $mode) {
            ForEach(WorkDay.Mode.allCases) { Text($0.title).tag($0) }
        }
        .onChange(of: mode) { WorkDay.mode = mode }
        Text("بعد الفجر: السهر بعد منتصف الليل يُحسب من يومك، واليوم الجديد يبدأ مع الفجر.")
            .font(.caption).foregroundStyle(.secondary)
    }
}
