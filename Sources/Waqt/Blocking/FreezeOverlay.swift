import AppKit
import SwiftUI

/// Full-screen cover on every display, above other apps, with a countdown.
/// Used by «تجميد الجهاز» (now or on a schedule) and by the prayer freeze. It ends by itself.
/// Allowed apps (Frozen Turkey-like): a button opens one, the cover steps aside while it is in front,
/// and comes back (hiding the other app) as soon as anything else is brought to the front.
final class FreezeOverlay {
    static let shared = FreezeOverlay()
    private var windows: [NSWindow] = []
    private var timer: Timer?
    private var until: Date?
    private var title = ""
    private var allowed: [BlockedApp] = []
    /// An allowed app was opened from the cover: since when (grace while it comes to the front).
    private var stepAsideAt: Date?

    var isShown: Bool { until != nil }

    func update(until: Date?, title: String, allowed: [BlockedApp] = []) {
        guard let until, until > Date() else { close(); return }
        if self.until == until, self.title == title, self.allowed == allowed, !windows.isEmpty { return }
        close()
        self.until = until; self.title = title; self.allowed = allowed
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.isOpaque = true
            w.backgroundColor = .black
            w.isReleasedWhenClosed = false
            let view = FreezeView(until: until, title: title, allowed: allowed) { [weak self] app in self?.open(app) }
            w.contentView = NSHostingView(rootView: PanelEnvironment.wrap(AnyView(view.environment(\.layoutDirection, AppLanguage.direction))))
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in self?.keepCovering() }
    }

    func close() {
        timer?.invalidate(); timer = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
        until = nil; stepAsideAt = nil
    }

    private func open(_ a: BlockedApp) {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: a.bundleID) else { return }
        stepAsideAt = Date()
        windows.forEach { $0.orderOut(nil) }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    private func keepCovering() {
        guard let until else { return }
        if Date() >= until { close(); return }
        if let at = stepAsideAt {
            let front = NSWorkspace.shared.frontmostApplication
            let id = front?.bundleIdentifier
            if let id, allowed.contains(where: { $0.bundleID == id }) { return }
            // The allowed app is still opening.
            if Date().timeIntervalSince(at) < 4, id == nil || id == Bundle.main.bundleIdentifier { return }
            // Something else came to the front (⌘-Tab, the Dock): hide it and cover again.
            if let front, id != Bundle.main.bundleIdentifier { front.hide() }
            stepAsideAt = nil
            NSApp.activate(ignoringOtherApps: true)
        }
        windows.forEach { $0.orderFrontRegardless() }
    }
}

private struct FreezeView: View {
    let until: Date
    let title: String
    let allowed: [BlockedApp]
    let onOpen: (BlockedApp) -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(spacing: 18) {
                Text(title).font(Typo.heading(44)).foregroundStyle(.white)
                Text(remaining(ctx.date)).font(.system(size: 72, weight: .light)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                    .environment(\.layoutDirection, .leftToRight)
                Text("يعود الجهاز إلى وضعه الطبيعي عند انتهاء الوقت.").foregroundStyle(.white.opacity(0.5))
                if !allowed.isEmpty {
                    VStack(spacing: 10) {
                        Text("مسموح أثناء التجميد").font(.callout).foregroundStyle(.white.opacity(0.5))
                        HStack(spacing: 14) {
                            ForEach(allowed) { a in
                                Button { onOpen(a) } label: {
                                    VStack(spacing: 6) {
                                        AppIconView(bundleID: a.bundleID, size: 40)
                                        Text(a.name).font(.callout).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                                    }
                                    .frame(width: 96)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    .padding(.top, 24)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
        }
    }

    private func remaining(_ now: Date) -> String {
        let s = max(0, Int(until.timeIntervalSince(now)))
        return s >= 3600 ? String(format: "%d:%02d:%02d", s / 3600, (s % 3600) / 60, s % 60) : String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// An app's icon from its bundle id (blank when it is not installed).
struct AppIconView: View {
    let bundleID: String
    var size: CGFloat = 18
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "app.dashed").resizable().frame(width: size, height: size).foregroundStyle(.secondary)
        }
    }
}
