import IOKit.pwr_mgt
import AppKit
import ApplicationServices
import Foundation
import Observation

/// Samples what you are doing every 2 seconds: the frontmost app, its focused window title
/// (Accessibility) and, for browsers, the current page (AppleScript). Consecutive identical
/// samples are merged into one event ("heartbeat" merging, the ActivityWatch approach).
@Observable
final class ActivityTracker {
    var isTracking = true { didSet { UserDefaults.standard.set(!isTracking, forKey: "trackingPaused"); if !isTracking { current = nil } } }
    var isAway = false
    /// Set when you come back after being away; the app asks «وش سويت؟».
    var pendingAway: AwayPeriod?
    /// Called once per absence when you come back (the app shows the floating «ماذا فعلت أثناء غيابك؟» window).
    var onCameBack: ((AwayPeriod) -> Void)?
    /// The screen is locked, or the Mac/display is asleep: away even if the idle timer says otherwise.
    private var screenLocked = false
    private var asleep = false
    var askWhenBack = UserDefaults.standard.object(forKey: "askWhenBack") as? Bool ?? true { didSet { UserDefaults.standard.set(askWhenBack, forKey: "askWhenBack") } }
    private var awayStart: Date?
    var hasAccessibility = AXIsProcessTrusted()
    /// Bumped when new data is written, so screens can refresh.
    var revision = 0
    var lastError: String?
    /// Off until the user turns it on: reading the browser's page asks macOS for permission (a dialog per browser).
    var trackBrowserURLs = UserDefaults.standard.bool(forKey: "trackBrowserURLs") { didSet { UserDefaults.standard.set(trackBrowserURLs, forKey: "trackBrowserURLs") } }

    let db: ActivityDB?
    static let interval: TimeInterval = 2
    /// No keyboard or mouse input for this long = away, and tracking pauses.
    var idleThreshold: TimeInterval = 5 * 60

    private var timer: Timer?
    private var current: (id: Int64, key: String, end: Date)?

    init(db: ActivityDB? = try? ActivityDB(url: ActivityDB.defaultURL)) {
        self.db = db
        isTracking = !UserDefaults.standard.bool(forKey: "trackingPaused")
    }

    func start() {
        guard timer == nil else { return }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in self?.tick() }
        timer?.tolerance = 0.5
        let ws = NSWorkspace.shared.notificationCenter
        ws.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.wentAway { $0.asleep = true } }
        ws.addObserver(forName: NSWorkspace.screensDidSleepNotification, object: nil, queue: .main) { [weak self] _ in self?.wentAway { $0.asleep = true } }
        ws.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.asleep = false; self?.tick() }
        ws.addObserver(forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in self?.asleep = false; self?.tick() }
        let dc = DistributedNotificationCenter.default()
        dc.addObserver(forName: .init("com.apple.screenIsLocked"), object: nil, queue: .main) { [weak self] _ in self?.wentAway { $0.screenLocked = true } }
        dc.addObserver(forName: .init("com.apple.screenIsUnlocked"), object: nil, queue: .main) { [weak self] _ in self?.screenLocked = false; self?.tick() }
    }

    /// Screen locked or Mac asleep: the absence starts now (unless the idle timer already started it).
    private func wentAway(_ change: (ActivityTracker) -> Void) {
        change(self)
        current = nil
        if !isAway { isAway = true; awayStart = Date() }
    }

    static func displayKeptAwake() -> Bool {
        var dict: Unmanaged<CFDictionary>?
        guard IOPMCopyAssertionsStatus(&dict) == kIOReturnSuccess, let d = dict?.takeRetainedValue() as? [String: Int] else { return false }
        return (d["PreventUserIdleDisplaySleep"] ?? 0) > 0 || (d["NoDisplaySleepAssertion"] ?? 0) > 0
    }

    /// Saves what you did while away as a manual entry («وش سويت؟»).
    /// The optional note goes in the event's `title` (older entries have «أُضيف يدويًا» there; see `manualNote`).
    func addManual(title: String, start: Date, end: Date, note: String = "") {
        guard end > start else { return }
        _ = try? db?.insert(ActivityEvent(id: 0, start: start, end: end, bundleID: ActivityLabels.manualBundle, appName: title, title: note, url: nil))
        revision &+= 1
    }

    /// Clears a stale permission entry (left by an older build of the app) and asks again.
    func resetAccessibility() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
        p.arguments = ["reset", "Accessibility", Bundle.main.bundleIdentifier ?? "app.waqt.mac"]
        try? p.run(); p.waitUntilExit()
        requestAccessibility()
    }

    func requestAccessibility() {
        let key = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        hasAccessibility = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
    }

    private func tick() {
        hasAccessibility = AXIsProcessTrusted()
        guard isTracking, let db else { return }
        let idle = CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
        let wasAway = isAway
        // Watching a video or dictating keeps the display awake (a power assertion): that is not "away".
        isAway = screenLocked || asleep || (idle >= idleThreshold && !Self.displayKeptAwake())
        if isAway {
            if !wasAway { awayStart = Date().addingTimeInterval(-idle) }
            current = nil
            return
        }
        // Back after an absence at least as long as the away threshold (a quick lock and unlock doesn't ask).
        if wasAway, let s = awayStart, askWhenBack, Date().timeIntervalSince(s) >= idleThreshold {
            let p = AwayPeriod(start: s, end: Date())
            pendingAway = p
            onCameBack?(p)
        }
        awayStart = nil

        guard let app = NSWorkspace.shared.frontmostApplication, let bundle = app.bundleIdentifier else { return }
        let name = app.localizedName ?? bundle
        let title = windowTitle(pid: app.processIdentifier) ?? ""
        let url = trackBrowserURLs ? BrowserURL.current(bundleID: bundle) : nil
        let key = [bundle, title, url ?? ""].joined(separator: "\u{1F}")
        let now = Date()
        do {
            if let c = current, c.key == key, now.timeIntervalSince(c.end) <= Self.interval * 2.5 {
                try db.extend(id: c.id, to: now)
                current = (c.id, key, now)
            } else {
                // Start the new event where the previous one ended, so there are no 2-second gaps between switches.
                let start = current.map { now.timeIntervalSince($0.end) <= Self.interval * 2.5 ? $0.end : now } ?? now
                let id = try db.insert(ActivityEvent(id: 0, start: start, end: now, bundleID: bundle, appName: name, title: title, url: url))
                current = (id, key, now)
            }
            revision &+= 1
        } catch {
            lastError = error.localizedDescription
        }
    }

    func windowTitle(pid: pid_t) -> String? {
        guard hasAccessibility else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var win: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &win) == .success, let win else { return nil }
        var title: CFTypeRef?
        guard AXUIElementCopyAttributeValue(win as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success else { return nil }
        return title as? String
    }
}

/// Current page of the frontmost browser window, through the browser's own AppleScript dictionary.
/// macOS asks once per browser ("Waqt wants to control <your browser>").
enum BrowserURL {
    static let chromium: [String: String] = [
        "com.brave.Browser": "Brave Browser",
        "com.google.Chrome": "Google Chrome",
        "com.microsoft.edgemac": "Microsoft Edge",
        "company.thebrowser.Browser": "Arc",
        "com.vivaldi.Vivaldi": "Vivaldi",
    ]

    private static var scripts: [String: NSAppleScript] = [:]

    static func current(bundleID: String) -> String? {
        let source: String
        if let name = chromium[bundleID] {
            source = "tell application \"\(name)\" to if (count of windows) > 0 then return URL of active tab of front window"
        } else if bundleID == "com.apple.Safari" {
            source = "tell application \"Safari\" to if (count of documents) > 0 then return URL of front document"
        } else {
            return nil
        }
        let script = scripts[bundleID] ?? NSAppleScript(source: source)
        scripts[bundleID] = script
        var err: NSDictionary?
        let out = script?.executeAndReturnError(&err).stringValue
        return (out?.isEmpty == false) ? out : nil
    }
}

struct AwayPeriod: Identifiable, Equatable {
    var start: Date
    var end: Date
    var id: Date { start }
    var duration: TimeInterval { end.timeIntervalSince(start) }
}

extension BrowserURL {
    static func isBrowser(_ bundleID: String) -> Bool { chromium[bundleID] != nil || bundleID == "com.apple.Safari" }

    /// Every open tab of a browser (title + address), read through its AppleScript dictionary.
    static func openTabs(bundleID: String) -> [(title: String, url: String)] {
        let body: String
        if let name = chromium[bundleID] {
            body = """
            tell application "\(name)"
              repeat with w in windows
                repeat with t in tabs of w
                  set out to out & (URL of t) & (character id 9) & (title of t) & (character id 10)
                end repeat
              end repeat
            end tell
            """
        } else if bundleID == "com.apple.Safari" {
            body = """
            tell application "Safari"
              repeat with w in windows
                repeat with t in tabs of w
                  set out to out & (URL of t) & (character id 9) & (name of t) & (character id 10)
                end repeat
              end repeat
            end tell
            """
        } else { return [] }
        guard NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == bundleID }) else { return [] }
        let source = "set out to \"\"\n" + body + "\nreturn out"
        var err: NSDictionary?
        let text = NSAppleScript(source: source)?.executeAndReturnError(&err).stringValue ?? ""
        return text.split(separator: "\n").compactMap { line in
            let parts = line.split(separator: "\t", maxSplits: 1).map(String.init)
            guard let u = parts.first, u.hasPrefix("http") else { return nil }
            return (parts.count > 1 ? parts[1] : u, u)
        }
    }
}
