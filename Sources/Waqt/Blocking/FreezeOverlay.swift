import AppKit
import SwiftUI

/// Full-screen cover on every display, above other apps, with a countdown.
/// Used by "freeze the Mac" and by the prayer freeze. It ends by itself.
final class FreezeOverlay {
    static let shared = FreezeOverlay()
    private var windows: [NSWindow] = []
    private var timer: Timer?

    func update(until: Date?, title: String) {
        guard let until, until > Date() else { close(); return }
        close()
        for screen in NSScreen.screens {
            let w = NSWindow(contentRect: screen.frame, styleMask: [.borderless], backing: .buffered, defer: false, screen: screen)
            w.level = .screenSaver
            w.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            w.isOpaque = true
            w.backgroundColor = .black
            w.contentView = NSHostingView(rootView: FreezeView(until: until, title: title).environment(\.layoutDirection, AppLanguage.direction))
            w.setFrame(screen.frame, display: true)
            w.orderFrontRegardless()
            windows.append(w)
        }
        NSApp.activate(ignoringOtherApps: true)
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            if Date() >= until { self?.close() } else { self?.windows.forEach { $0.orderFrontRegardless() } }
        }
    }

    func close() {
        timer?.invalidate(); timer = nil
        windows.forEach { $0.orderOut(nil) }
        windows = []
    }
}

private struct FreezeView: View {
    let until: Date
    let title: String
    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { ctx in
            VStack(spacing: 18) {
                Text(title).font(Typo.heading(44)).foregroundStyle(.white)
                Text(remaining(ctx.date)).font(.system(size: 72, weight: .light)).monospacedDigit().foregroundStyle(.white.opacity(0.85))
                Text("يعود الجهاز إلى وضعه الطبيعي عند انتهاء الوقت.").foregroundStyle(.white.opacity(0.5))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(.black)
        }
    }
    private func remaining(_ now: Date) -> String {
        let s = max(0, Int(until.timeIntervalSince(now)))
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}
