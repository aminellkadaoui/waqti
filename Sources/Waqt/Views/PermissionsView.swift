import AppKit
import EventKit
import SwiftUI

/// Every permission the app needs, each with why, its state, and one button. A green check when done.
struct PermissionsView: View {
    @Environment(ActivityTracker.self) private var tracker
    @Environment(CalendarSync.self) private var calendar
    @Environment(BlockerService.self) private var service
    @State private var browser: BrowserPermission.State = .unknown
    @State private var notifications = Notifier.status
    private let tick = Timer.publish(every: 2, on: .main, in: .common).autoconnect()

    var body: some View {
        VStack(spacing: 0) {
            row("macwindow", "عناوين النوافذ والملفات", "لمعرفة اسم الملف أو المشروع الذي تعمل عليه (Accessibility).", tracker.hasAccessibility) {
                HStack {
                    Button("تفعيل") { tracker.requestAccessibility() }
                    Button("مفعّل ولا يعمل؟") { tracker.resetAccessibility() }.buttonStyle(.link)
                        .help("يحذف الإذن القديم ويطلبه من جديد. فعّل «وقتي» مرة أخرى في الإعدادات.")
                }
            }
            Divider()
            row("globe", "روابط المتصفح وشعارات المواقع", "لمعرفة الموقع المفتوح في Brave أو Safari أو Chrome.", browser == .granted && tracker.trackBrowserURLs) {
                Button(browser == .denied ? "فتح الإعدادات" : "سماح") {
                    tracker.trackBrowserURLs = true
                    if browser == .denied { BrowserPermission.openSettings() } else { browser = BrowserPermission.ask() }
                }
            }
            Divider()
            row("calendar", "التقويم", "لعرض تقويمك ومزامنته وكتابة مواقيت الصلاة فيه.", calendar.authorized) {
                Button("سماح") { Task { await calendar.requestAccess() } }
            }
            Divider()
            // ✓ only when macOS really allows Waqti's notifications (not for Waqti's own fallback banners).
            row("bell", "الإشعارات", "لتنبيهك عند حظر تطبيق وعند نهاية الجلسة. إن لم يسمح النظام، يعرض وقتي تنبيهاته بنفسه أعلى الشاشة.", notifications == .authorized) {
                if notifications == .denied {
                    VStack(alignment: .trailing, spacing: 4) {
                        Label("macOS يمنع إشعارات وقتي", systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).fontWeight(.semibold)
                        Button("افتح إعدادات الإشعارات") { Notifier.openSystemSettings() }
                        Text("فعّل \"السماح بالإشعارات\" لـ Waqti واختر نمط \"تنبيهات\"").font(.caption).foregroundStyle(.secondary)
                    }
                } else {
                    Button("سماح") {
                        Notifier.requestSystem { _ in
                            notifications = Notifier.status
                            Self.sample()
                        }
                    }
                }
            }
            HStack {
                Spacer()
                Button { Self.sample() } label: { Label("عرض مثال على الإشعار", systemImage: "bell.badge") }
                    .buttonStyle(.link).font(.callout)
            }
            .padding(.horizontal, 12).padding(.bottom, 8)
            Divider()
            row("hand.raised", "خدمة حظر المواقع", "لحظر المواقع في كل المتصفحات. تطلب كلمة سر الجهاز مرة واحدة.", service.installed) {
                Button("تثبيت") { service.install() }
            }
        }
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 10))
        .onAppear(perform: refresh)
        .onReceive(tick) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: Notifier.statusChanged)) { _ in notifications = Notifier.status }
    }

    /// Shows what a Waqti notification looks like.
    static func sample() {
        Notifier.show(String(localized: "مثال: Instagram محظور"), String(localized: "بواسطة «دراسة». ركّز، وعُد إليه لاحقًا."), kind: .blocked)
    }

    private func refresh() {
        tracker.hasAccessibility = AXIsProcessTrusted()
        calendar.refreshAuthorization()
        service.refresh()
        browser = BrowserPermission.state()
        notifications = Notifier.status
        Notifier.checkStatus(ask: false)
    }

    private func row<A: View>(_ icon: String, _ title: LocalizedStringKey, _ why: LocalizedStringKey, _ done: Bool, @ViewBuilder action: () -> A) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).frame(width: 22).foregroundStyle(.secondary)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).fontWeight(.medium)
                Text(why).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if done {
                Label("تم", systemImage: "checkmark.circle.fill").foregroundStyle(.green).fontWeight(.semibold)
            } else {
                action()
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 10)
        .animation(.easeOut(duration: 0.2), value: done)
    }
}

/// Automation permission for reading the browser's page (macOS "wants to control <your browser>").
enum BrowserPermission {
    enum State { case granted, denied, notAsked, unknown }
    static let browsers = ["com.brave.Browser", "com.google.Chrome", "com.apple.Safari", "com.microsoft.edgemac", "company.thebrowser.Browser"]

    /// The first installed/running browser decides the shown state.
    private static var target: String? {
        let running = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        return browsers.first { running.contains($0) } ?? browsers.first { NSWorkspace.shared.urlForApplication(withBundleIdentifier: $0) != nil }
    }

    static func state() -> State { check(ask: false) }
    static func ask() -> State {
        if let t = target, !NSWorkspace.shared.runningApplications.contains(where: { $0.bundleIdentifier == t }),
           let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: t) {
            NSWorkspace.shared.openApplication(at: url, configuration: .init())   // the browser must be open to ask
            Thread.sleep(forTimeInterval: 1.5)
        }
        return check(ask: true)
    }

    private static func check(ask: Bool) -> State {
        guard let t = target else { return .unknown }
        let desc = NSAppleEventDescriptor(bundleIdentifier: t)
        let status = AEDeterminePermissionToAutomateTarget(desc.aeDesc, typeWildCard, typeWildCard, ask)
        switch status {
        case noErr: return .granted
        case OSStatus(errAEEventNotPermitted): return .denied
        case OSStatus(errAEEventWouldRequireUserConsent): return .notAsked
        default: return .unknown
        }
    }

    static func openSettings() {
        NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation")!)
    }
}
