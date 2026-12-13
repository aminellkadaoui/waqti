import AppKit
import SwiftUI

/// At the adhan: a strong reminder that stays on screen and comes back every few minutes
/// until you confirm you prayed, or the prayer's on-time window ends.
/// No answer by the end of the window → recorded as not prayed on time (unless the tracker saw you leave to pray).
final class PrayerNag {
    static let shared = PrayerNag()
    weak var log: PrayerLogStore?
    weak var tracker: ActivityTracker?
    /// Called after «صلّيت» (or the prayer was counted another way), so a paused focus session can offer «استئناف».
    var onAnswered: (() -> Void)?

    /// «استئناف الجلسة»: shown in this same card after the prayer, until answered or closed.
    struct ResumeOffer {
        var title: String
        var prayer: String?
        var minutesLeft: Int
        var resume: () -> Void
        var end: () -> Void
    }
    private var resumeOffer: ResumeOffer?

    static var repeatMinutes: Int {
        get { UserDefaults.standard.object(forKey: "prayerNagRepeat") as? Int ?? 5 }
        set { UserDefaults.standard.set(newValue, forKey: "prayerNagRepeat") }
    }

    private var current: PrayerStore.Occurrence?
    private var nextShow = Date.distantFuture
    private var panel: NSPanel?
    private var host: NSHostingView<AnyView>?
    /// Where the card is on screen, so Waqti's banners stack below it.
    var visibleFrame: NSRect? { panel.flatMap { $0.isVisible ? $0.frame : nil } }
    private var timer: Timer?
    private var collapsed = false
    /// «أنا ذاهب الآن»: when he said he is going, and whether the computer has really gone quiet since.
    private var goingSince: Date?
    private var wentAway = false
    private var caught = false

    /// Seconds since the last keyboard/mouse input.
    private var idleSeconds: TimeInterval {
        CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: CGEventType(rawValue: ~0)!)
    }

    func start(_ occ: PrayerStore.Occurrence) {
        // Wait until the prayer log is connected (right after launch), so an already-prayed prayer never shows.
        guard !AppDelegate.snapshotRun, let log, current?.id != occ.id, log.manual[occ.id] == nil else { return }
        if prayedAlready(occ) { log.set(occ, prayed: true); return }
        let grace = TimeInterval(log.graceMinutes * 60)
        guard Date() < occ.date.addingTimeInterval(grace) else { return }
        if let cur = current, cur.date > occ.date { return }   // a newer prayer is already being reminded
        current = occ
        notifyLog.notice("nag start \(occ.id, privacy: .public)")
        show()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 20, repeats: true) { [weak self] _ in self?.tick() }
    }

    private var windowEnd: Date? {
        guard let o = current else { return nil }
        return o.date.addingTimeInterval(TimeInterval((log?.graceMinutes ?? 60) * 60))
    }

    private func tick() {
        guard let o = current, let end = windowEnd else { stop(); return }
        if log?.manual[o.id] == true { stop(); return }
        if prayedAlready(o) { answer(true); return }
        let now = Date()
        if let g = goingSince {
            let idle = idleSeconds
            if !wentAway {
                if idle >= 120 { wentAway = true }                       // the computer went quiet: he left
                else if now.timeIntervalSince(g) > 90, idle < 20 {      // still using the mouse after saying he left
                    goingSince = nil; caught = true; show(); return
                }
            } else if idle < 10 {
                // Back at the computer after leaving: count the prayer as done on time.
                answer(true)
                Notifier.show(String(localized: "تقبّل الله"), String(localized: "سُجّلت صلاة \(o.prayer.localizedName) في وقتها."), kind: .general)
                return
            }
            return
        }
        if now >= end {
            // Window over without "صلّيت": keep it as a fault unless the tracker saw a prayer-length break.
            let evs = (try? tracker?.db?.events(from: o.date.addingTimeInterval(-600), to: now)) ?? []
            if let log, log.manual[o.id] == nil {
                if case .onTime = log.check(o, events: evs, now: now).status {} else { log.set(o, prayed: false) }
            }
            stop(); return
        }
        if now >= nextShow { show() } else if collapsed { render() }
    }

    private func show() {
        guard current != nil else { return }
        nextShow = Date().addingTimeInterval(TimeInterval(Self.repeatMinutes * 60))
        SoundPrefs.play(.adhan)
        collapsed = false
        // The card replaces the get-ready notice.
        Notifier.dismiss(kind: .prayerPrep, reason: "adhan card")
        render()
    }

    /// Offer to continue a session that stopped for the prayer (replaces the card once the prayer is done).
    func offerResume(title: String, prayer: String?, minutesLeft: Int, resume: @escaping () -> Void, end: @escaping () -> Void) {
        resumeOffer = ResumeOffer(title: title, prayer: prayer, minutesLeft: minutesLeft, resume: resume, end: end)
        if current == nil { render() }
    }

    func closeResume() {
        guard resumeOffer != nil else { return }
        resumeOffer = nil
        if current == nil { hide() }
    }

    /// Full card, or (after ✕) a small pill that stays on screen until the prayer is done.
    private func render() {
        guard let o = current else {
            if let r = resumeOffer {
                place(AnyView(ResumeView(offer: r, close: { [weak self] in self?.closeResume() })
                    .environment(\.layoutDirection, AppLanguage.direction)))
            }
            return
        }
        let left = max(0, Int((windowEnd ?? Date()).timeIntervalSinceNow / 60))
        let view = NagView(prayer: o.prayer.localizedName, adhan: clockFormatter.string(from: o.date), adhanDate: o.date, minutesLeft: left, collapsed: collapsed,
                           prayed: { [weak self] in self?.answer(true) },
                           later: { [weak self] in self?.hide() },
                           toggle: { [weak self] in guard let self else { return }; self.collapsed.toggle(); self.render() },
                           close: { [weak self] in self?.hide() },
                           going: { [weak self] in self?.going() }, caught: caught)
            .environment(\.layoutDirection, AppLanguage.direction)
        place(AnyView(view))
    }

    private func place(_ raw: AnyView) {
        let view = PanelEnvironment.wrap(raw)
        // Update the same view instead of creating a new one each tick (no flicker).
        let host = self.host ?? NSHostingView(rootView: view)
        host.rootView = view
        self.host = host
        let size = host.fittingSize
        let p = panel ?? {
            let p = NSPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
            p.level = .screenSaver - 1; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
            p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
            p.becomesKeyOnlyIfNeeded = true; p.hidesOnDeactivate = false
            return p
        }()
        if p.contentView !== host { p.contentView = host }
        if let s = NSScreen.main?.visibleFrame {
            let f = NSRect(x: NSApp.userInterfaceLayoutDirection == .rightToLeft ? s.minX + 16 : s.maxX - size.width - 16, y: s.maxY - size.height - 12, width: size.width, height: size.height)
            if p.frame != f { p.setFrame(f, display: true) }
        }
        let wasVisible = p.isVisible
        p.orderFrontRegardless()
        panel = p
        notifyLog.debug("nag render collapsed=\(self.collapsed, privacy: .public) wasVisible=\(wasVisible, privacy: .public) frame=\(NSStringFromRect(p.frame), privacy: .public)")
        Notifier.relayout()
    }

    /// Already prayed without pressing «صلّيت»: a hand-added away entry for prayer/wudu after the adhan,
    /// or the tracker saw him leave the computer for a prayer-length break inside the window.
    func prayedAlready(_ o: PrayerStore.Occurrence) -> Bool {
        guard let log else { return false }
        let now = Date(), end = o.date.addingTimeInterval(TimeInterval(log.graceMinutes * 60))
        let evs = (try? tracker?.db?.events(from: o.date.addingTimeInterval(-600), to: min(now, end.addingTimeInterval(3600)))) ?? []
        if evs.contains(where: { $0.end > o.date && $0.start < end && TimelineBand.kind(of: $0, distraction: false) == .prayer }) { return true }
        if case .onTime = log.check(o, events: evs, now: now).status { return true }
        return false
    }

    /// He says he is going to pray: hide the reminder and watch the mouse/keyboard to check.
    private func going() {
        SoundPrefs.stop()
        goingSince = Date(); wentAway = false; caught = false
        hide()
    }

    private func answer(_ prayed: Bool) {
        SoundPrefs.stop()
        if let o = current { log?.set(o, prayed: prayed) }
        stop()
        if prayed { onAnswered?() }
    }

    private func hide() {
        guard panel?.isVisible == true else { return }
        notifyLog.notice("nag hide")
        panel?.orderOut(nil)
        Notifier.relayout()
    }

    private func stop() {
        timer?.invalidate(); timer = nil
        current = nil; nextShow = .distantFuture
        goingSince = nil; wentAway = false; caught = false
        if resumeOffer != nil { collapsed = false; render() } else { hide() }
    }
}

private struct NagView: View {
    let prayer: String
    let adhan: String
    let adhanDate: Date
    let minutesLeft: Int
    let collapsed: Bool
    let prayed: () -> Void
    let later: () -> Void
    let toggle: () -> Void
    let close: () -> Void
    let going: () -> Void
    let caught: Bool

    /// Red counter: how long since the adhan, i.e. how long the prayer has been delayed.
    private func delay(_ now: Date) -> String {
        let t = max(0, Int(now.timeIntervalSince(adhanDate)))
        return String(format: "%d:%02d", t / 60, t % 60)
    }

    var body: some View {
        if collapsed { pill } else { card }
    }

    /// Small reminder that stays on screen; click to open the card again.
    private var pill: some View {
        HStack(spacing: 8) {
            Button(action: toggle) {
                HStack(spacing: 8) {
                    Image(nsImage: Notifier.Kind.adhan.image ?? NSImage()).resizable().frame(width: 24, height: 24)
                    Text("\(prayer) · لم تصلِّ بعد").font(.system(size: 13, weight: .semibold))
                    Spacer(minLength: 4)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("متأخر \(delay(ctx.date))").font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.red)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "افتح التذكير"))
            Button(action: close) {
                Image(systemName: "xmark").font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary)
                    .frame(width: 20, height: 20).background(.quaternary, in: Circle())
            }
            .buttonStyle(.plain)
            .help(String(localized: "إخفاء الآن · سأذكّرك بعد قليل"))
        }
        .padding(.leading, 12).padding(.trailing, 10)
        .frame(width: 290, height: 44)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.white.opacity(0.14)))
    }

    private var card: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(nsImage: Notifier.Kind.adhan.image ?? NSImage()).resizable().frame(width: 42, height: 42)
                VStack(alignment: .leading, spacing: 3) {
                    Text("حان وقت صلاة \(prayer) · قم للصلاة").font(.system(size: 15, weight: .bold))
                    if caught {
                        Text("قلت إنك ذاهب، لكن الماوس ما زال يتحرك.").font(.system(size: 12, weight: .semibold)).foregroundStyle(.orange)
                    }
                    Text("الأذان \(adhan) · سأذكّرك حتى تصلّي.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                    TimelineView(.periodic(from: .now, by: 1)) { ctx in
                        Text("متأخر \(delay(ctx.date))").font(.system(size: 12, weight: .semibold)).monospacedDigit().foregroundStyle(.red)
                    }
                }
                Spacer(minLength: 0)
                Button(action: toggle) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 22, height: 22).background(.quaternary, in: Circle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "صغّره الآن، وسيبقى ظاهرًا صغيرًا حتى تصلّي"))
            }
            HStack(spacing: 8) {
                Button(action: prayed) {
                    Text("صلّيت").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 32).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                Button(action: going) {
                    Text("أنا ذاهب الآن").font(.system(size: 13, weight: .semibold))
                        .frame(maxWidth: .infinity, minHeight: 32).background(Color.green.opacity(0.85), in: RoundedRectangle(cornerRadius: 8)).foregroundStyle(.white)
                }
                .buttonStyle(.plain)
                .help(String(localized: "اترك الجهاز وصلِّ؛ عند عودتك تُسجَّل الصلاة في وقتها تلقائيًا"))
                Button(action: later) {
                    Text("ذكّرني بعد قليل").font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 32).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)))
    }
}

/// After the prayer: continue the session that stopped for it, or end it and review it.
private struct ResumeView: View {
    let offer: PrayerNag.ResumeOffer
    let close: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center, spacing: 12) {
                Image(systemName: "pause.circle.fill").font(.system(size: 34)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 3) {
                    Text(offer.prayer.map { String(localized: "تقبّل الله · الجلسة متوقفة لصلاة \($0)") } ?? String(localized: "الجلسة متوقفة للصلاة"))
                        .font(.system(size: 15, weight: .bold))
                    Text(verbatim: "«\(offer.title)»").font(.system(size: 12)).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Button(action: close) {
                    Image(systemName: "xmark").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
                        .frame(width: 22, height: 22).background(.quaternary, in: Circle())
                }
                .buttonStyle(.plain)
                .help(String(localized: "أبقِها متوقفة الآن"))
            }
            HStack(spacing: 8) {
                Button(action: offer.resume) {
                    Text("استئناف الجلسة (بقي \(offer.minutesLeft) د)").font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 32).background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
                Button(action: offer.end) {
                    Text("إنهاء الجلسة").font(.system(size: 13, weight: .medium))
                        .frame(maxWidth: .infinity, minHeight: 32).background(.quaternary, in: RoundedRectangle(cornerRadius: 8))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 14)
        .frame(width: 440)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(.white.opacity(0.12)))
    }
}
