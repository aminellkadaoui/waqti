import SwiftUI

enum AppSection: String, CaseIterable, Identifiable, Hashable {
    case tasks, activities, sessions, stats, reports, blocks, schedule, prayer, settings
    var id: String { rawValue }

    var title: String {
        switch self {
        case .tasks: String(localized: "المهام")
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
        case .activities, .tasks, .sessions: nil
        case .stats, .reports: String(localized: "المرحلة 3 · الإحصائيات والتقارير")
        case .blocks, .schedule: String(localized: "المرحلة 4 · الحظر")
        case .prayer, .settings: nil
        }
    }
}

struct MainView: View {
    @State private var selection: AppSection? = .activities
    @Environment(ProjectModel.self) private var projects
    @Environment(CalendarSync.self) private var calendar
    @Environment(ActivityTracker.self) private var tracker
    @State private var totals: [String: TimeInterval] = [:]
    @State private var showOnboarding = false
    @State private var showPrayerMissing = false
    @State private var showPrayerSetup = false
    private static var checkedPrayersAtLaunch = false
    @Environment(FocusStore.self) private var focus
    @Environment(PrayerStore.self) private var prayers

    var body: some View {
        @Bindable var tracker = tracker
        @Bindable var focusBinding = focus
        split.popup(item: $tracker.pendingAway) { AwaySheet(period: $0) }
            .popup(isPresented: $focusBinding.showStart) { StartSessionSheet() }
            .popup(item: $focusBinding.reviewing) { SessionReviewSheet(session: $0) }
            .popup(isPresented: $showOnboarding) { OnboardingView() }
            .popup(isPresented: $showPrayerMissing) { PrayerMissingPopup(onAdd: openPrayerSetup) }
            .popup(isPresented: $showPrayerSetup) { PrayerSetupSheet() }
            .onAppear { if !UserDefaults.standard.bool(forKey: "onboarded") { showOnboarding = true } }
            .task {
                // Give the launch refresh a moment before saying the times are missing.
                try? await Task.sleep(for: .seconds(2))
                for _ in 0..<20 where prayers.refreshing { try? await Task.sleep(for: .seconds(1)) }
                checkPrayersAtLaunch()
            }
            .onChange(of: showOnboarding) { if !showOnboarding { checkPrayersAtLaunch() } }
            .onReceive(NotificationCenter.default.publisher(for: .showOnboarding)) { _ in showOnboarding = true }
    }

    private var split: some View {
        NavigationSplitView {
            List(selection: $selection) {
                SwiftUI.Section {
                    row(.tasks)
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
            .navigationSplitViewColumnWidth(min: 200, ideal: 230)
        } detail: {
            VStack(spacing: 0) {
                PrayerAlertBanner(onAdd: openPrayerSetup)
                detail
            }
        }
    }

    /// Once per launch, while there are no prayer times for today (and not during onboarding).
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
        let day = Calendar.current.startOfDay(for: .now)
        guard let all = try? tracker.db?.events(from: day, to: .now) else { return }
        let spans = projects.spans(calendar, from: day, to: day.addingTimeInterval(86_400))
        var t: [String: TimeInterval] = ["__all__": ActivitySummary.total(all)]
        for p in projects.projects(calendar) { t[p.id] = ActivitySummary.total(ProjectModel.pieces(all, spans: spans, project: p.id)) }
        t[ProjectModel.unassigned] = ActivitySummary.total(ProjectModel.pieces(all, spans: spans, project: ProjectModel.unassigned))
        if t != totals { totals = t }
    }

    private func row(_ s: AppSection) -> some View {
        Label(s.title, systemImage: s.symbol).tag(s)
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
    @Environment(ActivityTracker.self) private var tracker

    var body: some View {
        @Bindable var tracker = tracker
        Form {
            SwiftUI.Section("اللغة") {
                LanguagePicker()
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
            }
            SwiftUI.Section("الأصوات") {
                SoundSettings()
            }
            SwiftUI.Section("يومك والتقارير") {
                DayReportSettings()
            }
            SwiftUI.Section("المزامنة مع الآيفون") {
                SyncSettings()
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

/// «المزامنة مع الآيفون»: the folder in iCloud Drive that the iPhone app reads (ios/SYNC.md).
struct SyncSettings: View {
    @Environment(SyncFolder.self) private var sync

    var body: some View {
        Text("مجانًا وبدون خادم: يكتب وقتي مهامك وجلساتك وملخص يومك ومواقيت الصلاة في مجلد على iCloud Drive، ويقرؤها تطبيق الآيفون من هناك. المهام والجلسات تُزامَن في الاتجاهين كل دقيقتين.")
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
    }
}
