import SwiftUI
import UIKit
import UserNotifications

/// Sets the first-run language before SwiftUI (and Bundle.main) read the localizations.
@main
enum Entry {
    static func main() {
        AppLanguage.applyFirstRunDefault()
        WaqtiApp.main()
    }
}

struct WaqtiApp: App {
    @State private var prayers = PrayerStore()
    @State private var tasks = TaskStore()
    @State private var focus = FocusStore()
    @State private var prayerLog = PrayerLogStore()
    @State private var calendar = CalendarStore()
    @State private var sync = MacSync()
    @Environment(\.scenePhase) private var phase

    init() {
        UNUserNotificationCenter.current().delegate = NotificationDelegate.shared
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(prayers).environment(tasks).environment(focus).environment(prayerLog)
                .environment(calendar).environment(sync)
                .environment(\.layoutDirection, AppLanguage.direction)
                .environment(\.locale, AppLanguage.locale)
                .onAppear { DemoCalendar.seed(prayers: prayers, log: prayerLog) }
        }
        .onChange(of: phase) {
            switch phase {
            case .active:
                YabiladiImport.autoRefresh(prayers)
                Notifier.schedulePrayers(prayers)
                focus.checkEnded()
                calendar.refreshAuthorization()
                Task { await sync.syncAll(tasks: tasks, focus: focus, log: prayerLog) }
            case .background:
                // Leaving the app: ask iOS for a little time so the sync with the Mac can finish.
                let bg = UIApplication.shared.beginBackgroundTask()
                Task {
                    await sync.syncAll(tasks: tasks, focus: focus, log: prayerLog)
                    UIApplication.shared.endBackgroundTask(bg)
                }
            default: break
            }
        }
    }
}

enum AppTab: Hashable { case tasks, prayer, calendar, focus, mac }

struct RootView: View {
    @Environment(FocusStore.self) private var focus
    /// `-WaqtiTab calendar` opens on that tab (simulator screenshots).
    @State private var tab = UserDefaults.standard.string(forKey: "WaqtiTab") == "calendar" ? AppTab.calendar : AppTab.tasks

    var body: some View {
        @Bindable var focus = focus
        TabView(selection: $tab) {
            TasksView().tabItem { Label("المهام", systemImage: "checklist") }.tag(AppTab.tasks)
            PrayerView().tabItem { Label("الصلاة", systemImage: "moon.stars") }.tag(AppTab.prayer)
            CalendarView().tabItem { Label("التقويم", systemImage: "calendar") }.tag(AppTab.calendar)
            FocusView().tabItem { Label("التركيز", systemImage: "scope") }.tag(AppTab.focus)
            MacView().tabItem { Label("من الماك", systemImage: "laptopcomputer") }.tag(AppTab.mac)
        }
        .sheet(isPresented: $focus.showStart) { StartSessionSheet().environment(\.layoutDirection, AppLanguage.direction) }
        .sheet(item: $focus.reviewing) { s in SessionReviewSheet(session: s).environment(\.layoutDirection, AppLanguage.direction) }
        .onChange(of: focus.showStart) { if focus.showStart { tab = .focus } }
    }
}
