import AppKit
import SwiftUI
import UserNotifications

/// Notifications that always work. Uses macOS notifications when the system allows them;
/// otherwise (common for apps not signed by a paid Apple developer account) shows Waqti's own
/// small banner at the top corner of the screen for a few seconds. No permission needed for that.
enum Notifier {
    /// Each kind of notification has its own icon.
    enum Kind: String {
        case adhan, prayerPrep, reminder, distraction, blocked, session, general
        /// Image shown in the banner and attached to macOS notifications.
        var image: NSImage? {
            switch self {
            case .adhan: return Bundle.main.url(forResource: "adhan", withExtension: "svg").flatMap(NSImage.init(contentsOf:))   // minaret + sound waves, app-icon style
            case .general: return NSApp.applicationIconImage
            case .prayerPrep: return Self.glyph("drop.fill")               // wudu
            case .reminder: return Self.glyph("calendar.badge.clock")
            case .distraction: return Self.glyph("clock.badge.exclamationmark.fill")
            case .blocked: return Self.glyph("hand.raised.fill")
            case .session: return Self.glyph("scope")
            }
        }

        /// Same style as the app icon: near-black squircle with a light rim, glyph in the blue gradient.
        static func glyph(_ name: String) -> NSImage? {
            let cfg = NSImage.SymbolConfiguration(pointSize: 30, weight: .semibold)
            guard let sym = NSImage(systemSymbolName: name, accessibilityDescription: nil)?.withSymbolConfiguration(cfg) else { return nil }
            let S: CGFloat = 64
            let tinted = NSImage(size: sym.size, flipped: false) { r in
                NSGradient(colors: [NSColor(red: 0.61, green: 0.83, blue: 1, alpha: 1), NSColor(red: 0.04, green: 0.52, blue: 1, alpha: 1)])?.draw(in: r, angle: -90)
                sym.draw(in: r, from: .zero, operation: .destinationIn, fraction: 1)
                return true
            }
            return NSImage(size: NSSize(width: S, height: S), flipped: false) { r in
                let box = r.insetBy(dx: 2, dy: 2), path = NSBezierPath(roundedRect: box, xRadius: 14, yRadius: 14)
                NSGradient(colors: [NSColor(red: 0.13, green: 0.14, blue: 0.17, alpha: 1), NSColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 1)])?.draw(in: path, angle: -90)
                NSColor.white.withAlphaComponent(0.16).setStroke(); path.lineWidth = 1; path.stroke()
                let s = tinted.size
                tinted.draw(in: NSRect(x: (S - s.width) / 2, y: (S - s.height) / 2, width: s.width, height: s.height))
                return true
            }
        }
    }

    private static var panel: NSPanel?
    private static var hideWork: DispatchWorkItem?
    static var systemAllowed = false

    static func refresh() {
        UNUserNotificationCenter.current().delegate = ForegroundPresenter.shared
        UNUserNotificationCenter.current().getNotificationSettings { s in
            UserDefaults.standard.set(s.authorizationStatus.rawValue, forKey: "debug.notifStatus")
            if s.authorizationStatus == .notDetermined {
                // Ask macOS once, so notifications go to the real Notification Center.
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound, .badge]) { ok, err in
                    UserDefaults.standard.set("\(ok) \(err.map { String(describing: $0) } ?? "")", forKey: "debug.notifRequest")
                    DispatchQueue.main.async { systemAllowed = ok }
                }
            }
            DispatchQueue.main.async { systemAllowed = s.authorizationStatus == .authorized || s.authorizationStatus == .provisional }
        }
    }

    /// Asks macOS. Returns false when macOS refuses or never shows the prompt.
    static func requestSystem(_ done: @escaping (Bool) -> Void) {
        UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { ok, _ in
            DispatchQueue.main.async { systemAllowed = ok; done(ok) }
        }
    }

    static func openSystemSettings() {
        let id = Bundle.main.bundleIdentifier ?? "app.waqt.mac"
        let urls = ["x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(id)",
                    "x-apple.systempreferences:com.apple.preference.notifications"]
        for u in urls { if let url = URL(string: u), NSWorkspace.shared.open(url) { return } }
    }

    static func show(_ title: String, _ body: String, kind: Kind = .general) {
        // The adhan sound is played by the prayer reminder itself.
        if kind == .prayerPrep { SoundPrefs.play(.prep) } else if kind != .adhan { SoundPrefs.play(.other) }
        if systemAllowed {
            let c = UNMutableNotificationContent(); c.title = title; c.body = body
            if let img = kind.image, let tiff = img.tiffRepresentation, let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:]) {
                let url = FileManager.default.temporaryDirectory.appendingPathComponent("waqti-\(kind.rawValue).png")
                try? png.write(to: url)
                if let a = try? UNNotificationAttachment(identifier: kind.rawValue, url: url) { c.attachments = [a] }
            }
            UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
        } else {
            // Apps without a paid Apple signature usually can't use the modern notification API,
            // but the classic Notification Center API still shows a real macOS notification
            // (top right, Mac style) with our icon.
            DispatchQueue.main.async {
                let n = NSUserNotification()
                n.title = title
                n.informativeText = body
                n.contentImage = kind.image
                n.soundName = nil
                NSUserNotificationCenter.default.delegate = PresentAlways.shared
                NSUserNotificationCenter.default.deliver(n)
                // On recent macOS the classic API can silently drop notifications from unsigned apps.
                // If macOS did not take it, show our own Mac-style banner (top right) instead.
                DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                    let taken = NSUserNotificationCenter.default.deliveredNotifications.contains { $0.title == title && $0.informativeText == body }
                    if !taken { banner(title, body, kind) }
                }
            }
        }
    }

    private static func banner(_ title: String, _ body: String, _ kind: Kind) {
        let view = NSHostingView(rootView: BannerView(title: title, text: body, icon: kind.image))
        let size = NSSize(width: 340, height: 74)
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .statusBar
            p.isOpaque = false
            p.backgroundColor = .clear
            p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel = p
            return p
        }()
        p.contentView = view
        if let screen = NSScreen.main?.visibleFrame {
            p.setFrame(NSRect(x: NSApp.userInterfaceLayoutDirection == .rightToLeft ? screen.minX + 14 : screen.maxX - size.width - 14, y: screen.maxY - size.height - 10, width: size.width, height: size.height), display: true)
        }
        p.orderFrontRegardless()
        hideWork?.cancel()
        let w = DispatchWorkItem { p.orderOut(nil) }
        hideWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: w)
    }
}

private struct BannerView: View {
    let title: String
    let text: String
    var icon: NSImage?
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
        .frame(width: 340, height: 74)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
    }
}

/// Show notifications even while Waqti is the frontmost app.
final class PresentAlways: NSObject, NSUserNotificationCenterDelegate {
    static let shared = PresentAlways()
    func userNotificationCenter(_ center: NSUserNotificationCenter, shouldPresent notification: NSUserNotification) -> Bool { true }
}


/// Without this, macOS hides our notifications while Waqti is the front app.
final class ForegroundPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundPresenter()
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}
