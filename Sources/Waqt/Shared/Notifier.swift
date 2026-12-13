import AppKit
import OSLog
import SwiftUI
import UserNotifications

/// `log stream --predicate 'subsystem == "app.waqt.mac" AND category == "notify"' --level debug`
let notifyLog = Logger(subsystem: "app.waqt.mac", category: "notify")

/// Notifications that always work. Uses macOS notifications when macOS allows them; otherwise
/// (permission denied or never asked) shows Waqti's own banners at the top corner of the screen.
/// Exactly one visible notice per event. The old classic `NSUserNotificationCenter` path is gone:
/// usernoted refuses it for apps that also use the modern API ("Legacy client … connecting to
/// modern client … Denying message"), so it never showed anything and only delayed the banner 1 s.
enum Notifier {
    /// Each kind of notification has its own icon.
    enum Kind: String {
        case adhan, prayerPrep, reminder, distraction, blocked, session, report, general
        /// Image shown in the banner and attached to macOS notifications: Resources/NotificationIcons/<kind>.svg,
        /// drawn in the app-icon style. `general` is the app icon itself.
        var image: NSImage? {
            // Prayer notices keep their own icons; every other notice uses the app icon, like any app.
            if self != .adhan && self != .prayerPrep { return NSApp.applicationIconImage }
            if let cached = Self.cache[self] { return cached }
            let img = Bundle.main.url(forResource: rawValue, withExtension: "svg").flatMap(NSImage.init(contentsOf:)) ?? NSApp.applicationIconImage
            Self.cache[self] = img
            return img
        }
        private static var cache: [Kind: NSImage] = [:]

        /// The get-ready notice stays until closed or until the adhan card replaces it.
        var sticky: Bool { self == .prayerPrep }
        /// Seconds an in-app banner stays (paused while the mouse is over it); nil = until closed.
        var lifetime: TimeInterval? { sticky ? nil : 8 }
    }

    /// What macOS says about Waqti's notifications.
    enum SystemStatus: String { case unknown, notDetermined, denied, authorized }
    private(set) static var status: SystemStatus = .unknown
    static var systemAllowed: Bool { status == .authorized }
    static let statusChanged = Notification.Name("waqt.notify.statusChanged")

    /// Snapshot runs (a second, hidden copy of the app) must never notify or play sounds:
    /// their banners were not hidden and vanished when the copy quit a few seconds later.
    static var muted = AppDelegate.snapshotRun
    /// `--test-notify`: banners off screen, no sound, no macOS notifications.
    static var testMode = false

    private static var observing = false

    static func refresh() {
        UNUserNotificationCenter.current().delegate = ForegroundPresenter.shared
        if !observing {
            observing = true
            // A change in System Settings takes effect when Waqti comes back, no relaunch.
            NotificationCenter.default.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main) { _ in
                checkStatus(ask: false)
            }
        }
        checkStatus(ask: true)
    }

    /// Reads the permission from macOS; asks once if it was never asked.
    static func checkStatus(ask: Bool) {
        UNUserNotificationCenter.current().getNotificationSettings { s in
            let raw = s.authorizationStatus
            DispatchQueue.main.async {
                let st: SystemStatus
                switch raw {
                case .authorized, .provisional: st = .authorized
                case .denied: st = .denied
                case .notDetermined: st = .notDetermined
                default: st = .unknown
                }
                UserDefaults.standard.set(raw.rawValue, forKey: "debug.notifStatus")
                setStatus(st)
                if ask, st == .notDetermined { requestSystem { _ in } }
            }
        }
    }

    private static func setStatus(_ st: SystemStatus) {
        guard st != status else { return }
        notifyLog.notice("status \(status.rawValue, privacy: .public) -> \(st.rawValue, privacy: .public)")
        status = st
        NotificationCenter.default.post(name: statusChanged, object: nil)
    }

    /// Asks macOS. Returns false when macOS refuses or never shows the prompt.
    static func requestSystem(_ done: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, err in
            notifyLog.notice("requestAuthorization ok=\(ok, privacy: .public) err=\(err.map { String(describing: $0) } ?? "-", privacy: .public)")
            DispatchQueue.main.async { checkStatus(ask: false); done(ok) }
        }
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? "app.waqt.mac"
        let urls = ["x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)",
                    "x-apple.systempreferences:com.apple.preference.notifications"]
        for u in urls { if let url = URL(string: u), NSWorkspace.shared.open(url) { return } }
    }

    /// `inAppBanner: false`: when macOS notifications are off, show nothing because another
    /// reminder already shows this event on screen (the adhan card of PrayerNag).
    static func show(_ title: String, _ body: String, kind: Kind = .general, inAppBanner: Bool = true) {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { show(title, body, kind: kind, inAppBanner: inAppBanner) }
            return
        }
        if muted { notifyLog.debug("show \(kind.rawValue, privacy: .public) muted (snapshot run)"); return }
        // The adhan replaces the get-ready notice.
        if kind == .adhan { BannerCenter.shared.dismiss(kind: .prayerPrep, reason: "adhan") }
        // macOS banners vanish after a few seconds, so the get-ready notice is always Waqti's own.
        let useSystem = systemAllowed && !kind.sticky && !testMode
        let path = useSystem ? "UN" : (inAppBanner ? "banner" : "none")
        notifyLog.notice("show kind=\(kind.rawValue, privacy: .public) path=\(path, privacy: .public) status=\(status.rawValue, privacy: .public) title=\(title, privacy: .private)")
        // The adhan sound is played by the prayer reminder itself.
        if !testMode {
            if kind == .prayerPrep { SoundPrefs.play(.prep) } else if kind != .adhan { SoundPrefs.play(.other) }
        }
        if useSystem {
            let c = UNMutableNotificationContent(); c.title = title; c.body = body
            if let img = kind.image, let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("waqti-\(kind.rawValue).png")
                try? png.write(to: url)
                if let a = try? UNNotificationAttachment(identifier: kind.rawValue, url: url) { c.attachments = [a] }
            }
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil)) { err in
                if let err { notifyLog.error("UN add failed: \(String(describing: err), privacy: .public)") }
            }
        } else if inAppBanner {
            BannerCenter.shared.post(title, body, kind: kind)
        }
    }

    /// Close the in-app banners of one kind (e.g. the get-ready notice when the adhan card appears).
    static func dismiss(kind: Kind, reason: String) {
        DispatchQueue.main.async { BannerCenter.shared.dismiss(kind: kind, reason: reason) }
    }

    /// Re-stack the banners (the adhan card appeared, changed size or hid).
    static func relayout() {
        DispatchQueue.main.async { BannerCenter.shared.layout(animated: true) }
    }
}

// MARK: - Banner rules (pure, unit-tested)

/// Which banners are on screen, newest on top. No duplicates: the same notice again keeps the
/// visible one (only its timer restarts); a new get-ready notice updates the old one in place.
struct BannerQueue {
    struct Item: Equatable {
        let id: Int
        var title: String
        var body: String
        let kind: Notifier.Kind
    }
    enum Change: Equatable {
        case added(Item, evicted: [Item])
        case updated(Item)
        case unchanged(Item)
    }

    static let maxVisible = 3
    private(set) var items: [Item] = []
    private var nextID = 1

    mutating func push(title: String, body: String, kind: Notifier.Kind) -> Change {
        if let i = items.firstIndex(where: { $0.title == title && $0.body == body && $0.kind == kind }) { return .unchanged(items[i]) }
        if kind.sticky, let i = items.firstIndex(where: { $0.kind == kind }) {
            items[i].title = title; items[i].body = body
            return .updated(items[i])
        }
        let item = Item(id: nextID, title: title, body: body, kind: kind)
        nextID += 1
        items.insert(item, at: 0)
        var evicted: [Item] = []
        while items.count > Self.maxVisible, let j = items.lastIndex(where: { !$0.kind.sticky }) {
            evicted.append(items.remove(at: j))
        }
        return .added(item, evicted: evicted)
    }

    @discardableResult
    mutating func remove(id: Int) -> Item? {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return nil }
        return items.remove(at: i)
    }

    func ids(of kind: Notifier.Kind) -> [Int] { items.filter { $0.kind == kind }.map(\.id) }

    /// Frames top to bottom on the Notification-Center side (left in RTL), below `reserved`
    /// (the adhan card) when it is on screen in the same column.
    static func frames(count: Int, size: NSSize, in screen: NSRect, rightToLeft: Bool, below reserved: NSRect?,
                       margin: CGFloat = 14, top: CGFloat = 10, gap: CGFloat = 8) -> [NSRect] {
        let x = rightToLeft ? screen.minX + margin : screen.maxX - size.width - margin
        var y = screen.maxY - top
        if let r = reserved, r.maxX > x, r.minX < x + size.width { y = min(y, r.minY - gap) }
        var out: [NSRect] = []
        for _ in 0..<max(0, count) {
            y -= size.height
            out.append(NSRect(x: x, y: y, width: size.width, height: size.height))
            y -= gap
        }
        return out
    }
}

// MARK: - Banner windows

/// Waqti's own banners: one panel per notice, created once, faded and slid in and out, stacked.
final class BannerCenter {
    static let shared = BannerCenter()
    static let size = NSSize(width: 340, height: 74)

    private var queue = BannerQueue()
    private final class Slot {
        let panel: NSPanel
        let host: NSHostingView<AnyView>
        var hideWork: DispatchWorkItem?
        var deadline: Date?
        var remaining: TimeInterval?
        /// Where the window is going (its frame is still moving during an animation).
        var target: NSRect?
        init(panel: NSPanel, host: NSHostingView<AnyView>) { self.panel = panel; self.host = host }
    }
    private var slots: [Int: Slot] = [:]

    /// Overridable for `--test-notify` (off screen).
    var screenFrame: () -> NSRect? = { NSScreen.main?.visibleFrame }
    var reservedFrame: () -> NSRect? = { PrayerNag.shared.visibleFrame }
    var visibleIDs: [Int] { queue.items.map(\.id) }

    func post(_ title: String, _ body: String, kind: Notifier.Kind) {
        switch queue.push(title: title, body: body, kind: kind) {
        case .unchanged(let it):
            notifyLog.notice("banner #\(it.id) same notice again: kept on screen, timer restarted")
            startTimer(it)
        case .updated(let it):
            notifyLog.notice("banner #\(it.id) updated in place kind=\(kind.rawValue, privacy: .public)")
            slots[it.id]?.host.rootView = view(for: it)
            startTimer(it)
        case .added(let it, let evicted):
            for e in evicted { closeSlot(e, reason: "too many") }
            let host = NSHostingView(rootView: view(for: it))
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: Self.size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.hidesOnDeactivate = false
            p.isReleasedWhenClosed = false
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.contentView = host
            p.alphaValue = 0
            slots[it.id] = Slot(panel: p, host: host)
            notifyLog.notice("banner #\(it.id) created kind=\(kind.rawValue, privacy: .public) lifetime=\(kind.lifetime ?? -1, privacy: .public)s")
            layout(animated: true, appearing: it.id)
            startTimer(it)
        }
    }

    func dismiss(kind: Notifier.Kind, reason: String) {
        for id in queue.ids(of: kind) { close(id, reason: reason) }
    }

    /// Hover: pause the countdown, resume with what was left.
    func hover(_ id: Int, _ inside: Bool) {
        guard let s = slots[id], let it = queue.items.first(where: { $0.id == id }), it.kind.lifetime != nil else { return }
        if inside {
            guard s.hideWork != nil else { return }
            s.hideWork?.cancel(); s.hideWork = nil
            s.remaining = max(2, s.deadline.map { $0.timeIntervalSinceNow } ?? 2)
            notifyLog.debug("banner #\(id) hover: paused, \(s.remaining ?? 0, privacy: .public)s left")
        } else if s.hideWork == nil {
            notifyLog.debug("banner #\(id) hover end: resumed")
            schedule(id, after: s.remaining ?? 2)
        }
    }

    private func view(for it: BannerQueue.Item) -> AnyView {
        PanelEnvironment.wrap(AnyView(BannerView(title: it.title, text: it.body, icon: it.kind.image,
                           close: { [weak self] in self?.close(it.id, reason: "close button") },
                           hover: { [weak self] in self?.hover(it.id, $0) })
            .environment(\.layoutDirection, AppLanguage.direction)))
    }

    private func startTimer(_ it: BannerQueue.Item) {
        guard let life = it.kind.lifetime else { return }
        schedule(it.id, after: life)
    }

    private func schedule(_ id: Int, after seconds: TimeInterval) {
        guard let s = slots[id] else { return }
        s.hideWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.close(id, reason: "timer") }
        s.hideWork = w
        s.deadline = Date().addingTimeInterval(seconds)
        s.remaining = nil
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    private func close(_ id: Int, reason: String) {
        guard let it = queue.remove(id: id) else { return }
        closeSlot(it, reason: reason)
    }

    /// Fades out the window of a notice already taken out of the queue, then re-stacks the rest.
    private func closeSlot(_ it: BannerQueue.Item, reason: String) {
        let id = it.id
        guard let s = slots.removeValue(forKey: id) else { return }
        s.hideWork?.cancel()
        notifyLog.notice("banner #\(id) hide kind=\(it.kind.rawValue, privacy: .public) reason=\(reason, privacy: .public)")
        let p = s.panel
        NSAnimationContext.runAnimationGroup({ ctx in
            ctx.duration = 0.2
            ctx.timingFunction = CAMediaTimingFunction(name: .easeIn)
            p.animator().alphaValue = 0
            p.animator().setFrame(p.frame.offsetBy(dx: 0, dy: 8), display: true)
        }, completionHandler: { p.orderOut(nil); p.close() })
        layout(animated: true)
    }

    /// Puts every banner at its place in the stack; a new one fades and slides in from above.
    func layout(animated: Bool, appearing: Int? = nil) {
        guard let screen = screenFrame() else { return }
        let rtl = NSApp.userInterfaceLayoutDirection == .rightToLeft
        let frames = BannerQueue.frames(count: queue.items.count, size: Self.size, in: screen, rightToLeft: rtl, below: reservedFrame())
        for (it, f) in zip(queue.items, frames) {
            guard let s = slots[it.id] else { continue }
            if it.id == appearing {
                s.target = f
                s.panel.setFrame(f.offsetBy(dx: 0, dy: 12), display: false)
                s.panel.orderFrontRegardless()
                notifyLog.notice("banner #\(it.id) show frame=\(NSStringFromRect(f), privacy: .public)")
                NSAnimationContext.runAnimationGroup { ctx in
                    ctx.duration = 0.25
                    ctx.timingFunction = CAMediaTimingFunction(name: .easeOut)
                    s.panel.animator().alphaValue = 1
                    s.panel.animator().setFrame(f, display: true)
                }
            } else if s.target != f {
                s.target = f
                notifyLog.debug("banner #\(it.id) move to \(NSStringFromRect(f), privacy: .public)")
                if animated {
                    NSAnimationContext.runAnimationGroup { ctx in
                        ctx.duration = 0.2
                        s.panel.animator().setFrame(f, display: true)
                    }
                } else {
                    s.panel.setFrame(f, display: true)
                }
            }
        }
    }
}

private struct BannerView: View {
    let title: String
    let text: String
    var icon: NSImage?
    let close: () -> Void
    let hover: (Bool) -> Void
    @State private var inside = false

    var body: some View {
        HStack(spacing: 10) {
            if let icon = icon ?? NSApp.applicationIconImage { Image(nsImage: icon).resizable().frame(width: 34, height: 34).clipShape(RoundedRectangle(cornerRadius: 8)) }
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.headline).lineLimit(1)
                Text(text).font(.callout).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(width: BannerCenter.size.width, height: BannerCenter.size.height)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .overlay(alignment: .topTrailing) {
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 18, height: 18).background(.quaternary, in: Circle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "إغلاق"))
            .padding(6)
            .opacity(inside ? 1 : 0.55)
        }
        .onHover { inside = $0; hover($0) }
    }
}

/// Without this, macOS hides our notifications while Waqti is the front app.
final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

// MARK: - `Waqt --test-notify` (hidden): replays a prayer-time sequence off screen, logs it, quits after 20 s.

enum NotifyTest {
    static func run() -> Never {
        let app = NSApplication.shared
        app.setActivationPolicy(.prohibited)
        Notifier.testMode = true
        Notifier.muted = false
        let off = NSRect(x: -30000, y: -30000, width: 1440, height: 900)
        let c = BannerCenter.shared
        var nag: NSRect? = nil
        c.screenFrame = { off }
        c.reservedFrame = { nag }
        func at(_ t: Double, _ what: String, _ f: @escaping () -> Void) {
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                f()
                notifyLog.notice("test t=\(t, privacy: .public) \(what, privacy: .public) -> visible \(c.visibleIDs.description, privacy: .public)")
            }
        }
        let prep = ("استعد لصلاة العصر", "الأذان بعد 5 دقائق: وقت الوضوء والاستعداد.")
        at(0, "prep (engine tick)") { Notifier.show(prep.0, prep.1, kind: .prayerPrep) }
        at(1, "prep again (second tick)") { Notifier.show(prep.0, prep.1, kind: .prayerPrep) }
        at(2, "blocked") { Notifier.show("Instagram", "blocked", kind: .blocked) }
        at(3, "blocked again") { Notifier.show("Instagram", "blocked", kind: .blocked) }
        at(4, "hover blocked") { if let id = c.visibleIDs.first { c.hover(id, true) } }
        at(7, "hover end") { if let id = c.visibleIDs.first { c.hover(id, false) } }
        at(8, "report") { Notifier.show("report", "4h", kind: .report) }
        at(9, "distraction") { Notifier.show("distraction", "YouTube", kind: .distraction) }
        at(12, "adhan + card") {
            let rtl = NSApp.userInterfaceLayoutDirection == .rightToLeft
            nag = NSRect(x: rtl ? off.minX + 16 : off.maxX - 456, y: off.maxY - 160, width: 440, height: 148)
            Notifier.show("adhan", "14:42", kind: .adhan, inAppBanner: false)
            Notifier.relayout()
        }
        at(15, "card hidden") { nag = nil; Notifier.relayout() }
        at(20, "end") { exit(0) }
        app.run()
        exit(0)
    }
}
