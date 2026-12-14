import ServiceManagement
import AppKit
import SwiftUI

struct WaqtApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @State private var prayers: PrayerStore
    @State private var calendar: CalendarSync
    @State private var tracker: ActivityTracker
    @State private var blocks: BlockEngine
    @State private var service: BlockerService
    @State private var projects: ProjectModel
    @State private var tasks: TaskStore
    @State private var focus: FocusStore
    @State private var prayerLog: PrayerLogStore
    @State private var eventWork: EventWorkStore
    @State private var workPresets: WorkPresetStore
    @State private var planSlips: PlanSlipStore
    @State private var sync: SyncFolder

    init() {
        BrandFonts.register()
        let store = PrayerStore()
        store.feedsWorkDay = true
        // `Waqt --import file.csv` imports a monthly sheet from the command line (handy for scripts and testing).
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--import"), i + 1 < args.count {
            do { try store.importFile(URL(fileURLWithPath: args[i + 1])) }
            catch { store.lastError = error.localizedDescription }
        }
        _prayers = State(initialValue: store)
        let calendar = CalendarSync(); _calendar = State(initialValue: calendar)
        let tracker = ActivityTracker(); _tracker = State(initialValue: tracker)
        let blocks = BlockEngine(); _blocks = State(initialValue: blocks)
        let service = BlockerService(); _service = State(initialValue: service)
        let projects = ProjectModel(); _projects = State(initialValue: projects)
        let tasks = TaskStore(); _tasks = State(initialValue: tasks)
        let focus = FocusStore(); _focus = State(initialValue: focus)
        let prayerLog = PrayerLogStore(); _prayerLog = State(initialValue: prayerLog)
        let eventWork = EventWorkStore(); _eventWork = State(initialValue: eventWork)
        let workPresets = WorkPresetStore(); _workPresets = State(initialValue: workPresets)
        let planSlips = PlanSlipStore(); _planSlips = State(initialValue: planSlips)
        let sync = SyncFolder(); _sync = State(initialValue: sync)
        StoreRegistry.register(store); StoreRegistry.register(calendar); StoreRegistry.register(tracker)
        StoreRegistry.register(blocks); StoreRegistry.register(service); StoreRegistry.register(projects)
        StoreRegistry.register(tasks); StoreRegistry.register(focus); StoreRegistry.register(prayerLog)
        StoreRegistry.register(eventWork); StoreRegistry.register(workPresets); StoreRegistry.register(planSlips)
        StoreRegistry.register(sync)
        // Every popup, sheet and floating window gets all the stores attached directly (see PanelEnvironment),
        // set here before any view exists.
        PanelEnvironment.wrap = { v in AnyView(v.waqtEnvironment(store, calendar, tracker, blocks, service, projects, tasks, focus, prayerLog, eventWork, workPresets, planSlips, sync)) }
    }

    var body: some Scene {
        Window("وقتي", id: "main") {
            MainView()
                .waqtEnvironment(prayers, calendar, tracker, blocks, service, projects, tasks, focus, prayerLog, eventWork, workPresets, planSlips, sync)
                .frame(minWidth: 960, minHeight: 600)
        }
        .defaultSize(width: 1180, height: 760)

        MenuBarExtra {
            MenuBarView().waqtEnvironment(prayers, calendar, tracker, blocks, service, projects, tasks, focus, prayerLog, eventWork, workPresets, planSlips, sync)
        } label: {
            MenuBarLabel(prayers: prayers, tracker: tracker, engine: blocks, calendar: calendar, focus: focus, eventWork: eventWork, taskStore: tasks, planSlips: planSlips, prayerLog: prayerLog, sync: sync, projects: projects, service: service, workPresets: workPresets)
                .environment(\.layoutDirection, AppLanguage.direction)
        }
        .menuBarExtraStyle(.window)
    }
}

extension View {
    func waqtEnvironment(_ p: PrayerStore, _ c: CalendarSync, _ t: ActivityTracker, _ b: BlockEngine, _ s: BlockerService, _ pr: ProjectModel, _ tk: TaskStore, _ f: FocusStore, _ pl: PrayerLogStore, _ ew: EventWorkStore, _ wp: WorkPresetStore, _ ps: PlanSlipStore, _ sy: SyncFolder) -> some View {
        environment(p).environment(c).environment(t).environment(b).environment(s).environment(pr).environment(tk).environment(f).environment(pl).environment(ew).environment(wp).environment(ps).environment(sy)
            .environment(\.layoutDirection, AppLanguage.direction)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Set only by «إنهاء وقتي» in the menu bar (or a language restart): a real quit.
    static var reallyQuit = false
    /// Launched at login (or with --background): don't open the window or take focus.
    static var quietLaunch = false
    /// An update or a language change opens a new copy right after quitting: allowed even while locked.
    static var relaunching = false
    /// Log out, restart or shut down: always allowed (the «until restart» lock needs it).
    static var poweringOff = false

    func applicationWillFinishLaunching(_ notification: Notification) {
        if Self.snapshotRun { NSApp.setActivationPolicy(.prohibited) }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Built with SwiftPM (no Xcode project), so make it a regular app with a Dock icon and focus.
        let ev = NSAppleEventManager.shared().currentAppleEvent
        Self.quietLaunch = CommandLine.arguments.contains("--background")
            || (ev?.eventID == kAEOpenApplication && ev?.paramDescriptor(forKeyword: keyAEPropData)?.enumCodeValue == keyAELaunchedAsLogInItem)
        if Self.snapshotRun { hideForSnapshot(); return }
        NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main) { _ in
            AppDelegate.poweringOff = true
        }
        NSApp.setActivationPolicy(Self.quietLaunch ? .accessory : .regular)
        Notifier.refresh()
        if !Self.quietLaunch { NSApp.activate(ignoringOtherApps: true) }
        // Start with the Mac (once; the user can turn it off in Settings › General › Login Items).
        if !UserDefaults.standard.bool(forKey: "loginItemAsked") {
            UserDefaults.standard.set(true, forKey: "loginItemAsked")
            try? SMAppService.mainApp.register()
        }
        NotificationCenter.default.addObserver(forName: NSWindow.willCloseNotification, object: nil, queue: .main) { _ in
            DispatchQueue.main.async {
                // No window left: keep running in the menu bar only (like WhatsApp), reminders keep working.
                if !NSApp.windows.contains(where: { $0.isVisible && $0.styleMask.contains(.titled) }) { NSApp.setActivationPolicy(.accessory) }
            }
        }
        NotificationCenter.default.addObserver(forName: NSWindow.didBecomeKeyNotification, object: nil, queue: .main) { n in
            if let w = n.object as? NSWindow, w.styleMask.contains(.titled), NSApp.activationPolicy() != .regular { NSApp.setActivationPolicy(.regular) }
        }
    }

    /// `--snapshot file.png` (see MainView): render the window off screen, never take focus, then quit.
    static let snapshotRun = CommandLine.arguments.contains("--snapshot")

    private func hideForSnapshot() {
        NSApp.setActivationPolicy(.prohibited)
        let hide = {
            for w in NSApp.windows where w.styleMask.contains(.titled) {
                w.alphaValue = 0; w.ignoresMouseEvents = true
                w.setFrameOrigin(NSPoint(x: -30000, y: -30000))
            }
        }
        hide()
        var n = 0
        Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { t in
            hide(); n += 1
            if n > 600 { t.invalidate() }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    /// Set by the menu-bar scene: opens the main window (SwiftUI's openWindow).
    static var openMainWindow: (() -> Void)?

    /// Clicking Waqti in the Dock, Launchpad, Spotlight or Finder while it runs in the background
    /// must bring the window back (it used to do nothing).
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag, !Self.snapshotRun {
            NSApp.setActivationPolicy(.regular)
            if let open = Self.openMainWindow { open() }
            else { NSApp.windows.first { $0.styleMask.contains(.titled) }?.makeKeyAndOrderFront(nil) }
            NSApp.activate(ignoringOtherApps: true)
        }
        return true
    }

    /// «إنهاء وقتي» (app menu, ⌘Q or the menu-bar icon) really quits, like any Mac app.
    /// Closing the window (red button) is what keeps Waqti running in the background.
    /// While a locked block is on or the Mac is frozen, Waqti can't be quit (like Cold Turkey); the root
    /// service also opens it again if it is force-quit. Log out / restart / shut down and updates still work.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        let reason = NSAppleEventManager.shared().currentAppleEvent?.attributeDescriptor(forKeyword: kAEQuitReason)?.enumCodeValue
        let systemQuit = reason.map { [kAELogOut, kAEReallyLogOut, kAEShowRestartDialog, kAERestart, kAEShowShutdownDialog, kAEShutDown].map { OSType($0) }.contains($0) } ?? false
        guard !Self.snapshotRun, !Self.relaunching, !Self.poweringOff, !systemQuit,
              let engine = BlockEngine.current, engine.hasActiveLock else { return .terminateNow }
        Notifier.show(String(localized: "لا يمكن إنهاء وقتي الآن"),
                      String(localized: "يوجد حظر مقفل أو تجميد يعمل. يمكنك إنهاء وقتي بعد انتهاء القفل."), kind: .blocked)
        return .terminateCancel
    }
}
