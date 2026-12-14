import AppKit
import SwiftUI

/// Timing's "What did you do?": shown when you come back after being away.
/// Pick one or more activities in the order you did them (prayer, rest, food, walk, sport, calendar events, your own);
/// each gets its own part of the away time, which you can adjust.
struct AwaySheet: View {
    @Store private var tracker: ActivityTracker
    @Store private var prayers: PrayerStore
    @Store private var prayerLog: PrayerLogStore
    @Store private var projects: ProjectModel
    @Store private var calendar: CalendarSync
    @Environment(\.dismiss) private var systemDismiss
    @Environment(\.closePopup) private var closePopup
    private func dismiss() { if let c = closePopup { c() } else { systemDismiss() } }
    let period: AwayPeriod
    @State private var plan: AwayPlan
    @State private var notes = ""
    @State private var customs: [String] = []
    @State private var addingOther = false
    @State private var otherName = ""
    @State private var suggestions: [Suggestion] = []

    struct Suggestion: Hashable { var name: String; var prayerID: String? }

    init(period: AwayPeriod) {
        self.period = period
        _plan = State(initialValue: AwayPlan(period: period))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("ماذا فعلت أثناء غيابك؟").font(Typo.heading(20))
            Text("كنت بعيدًا \(durationText(period.end.timeIntervalSince(period.start))) (من \(clockFormatter.string(from: period.start)) إلى \(clockFormatter.string(from: period.end))). اختر ما فعلته بالترتيب، ويمكنك اختيار أكثر من نشاط.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            chips
            if !plan.items.isEmpty {
                splitBar
                VStack(spacing: 6) {
                    ForEach(Array(plan.items.enumerated()), id: \.element.id) { i, item in row(i, item) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text("ملاحظات (اختياري)").font(.callout.weight(.medium))
                TextField("مثلًا: زيارة الأهل، مكالمة مع عميل", text: $notes, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.roundedBorder)
            }
            HStack {
                Button("تجاهل") { tracker.pendingAway = nil; dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button("إضافة") { save() }
                    .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
            }
        }
        .padding(22)
        .frame(width: 560)
        .onAppear {
            suggestions = makeSuggestions()
            guard plan.items.isEmpty else { return }
            // `--fake-away-picks N` (hidden, for snapshots) selects the first N suggestions; normally the first one.
            let a = CommandLine.arguments
            let n = a.firstIndex(of: "--fake-away-picks").flatMap { $0 + 1 < a.count ? Int(a[$0 + 1]) : nil } ?? 1
            // A long absence (3 h or more) is most likely sleep: pick «نوم», not the first prayer or calendar event.
            if n == 1, period.duration >= 3 * 3600, let sleep = suggestions.first(where: { TimelineBand.awayKind($0.name) == .sleep }) {
                plan.add(sleep.name, prayerID: sleep.prayerID)
            } else {
                for s in suggestions.prefix(n) { plan.add(s.name, prayerID: s.prayerID) }
            }
        }
    }

    // MARK: Chips

    private var chips: some View {
        FlowLayout(spacing: 6) {
            ForEach(suggestions + customs.map { Suggestion(name: $0) }, id: \.self) { s in chip(s) }
            if addingOther {
                HStack(spacing: 4) {
                    TextField("اسم النشاط", text: $otherName).textFieldStyle(.roundedBorder).frame(width: 140)
                        .onSubmit(addOther)
                    Button("أضف", action: addOther).controlSize(.small).disabled(otherName.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            } else {
                Button { addingOther = true } label: { Label("أخرى…", systemImage: "plus") }
                    .buttonStyle(.plain).padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Capsule().strokeBorder(.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1, dash: [3])))
            }
        }
    }

    private func chip(_ s: Suggestion) -> some View {
        let order = plan.items.firstIndex { $0.name == s.name }
        let color = TimelineBand.awayKind(s.name).color
        return Button { plan.toggle(s.name, prayerID: s.prayerID) } label: {
            HStack(spacing: 6) {
                if let order {
                    Text(verbatim: "\(order + 1)").font(.caption2.weight(.bold)).monospacedDigit().foregroundStyle(.white)
                        .frame(width: 16, height: 16).background(Circle().fill(color))
                } else {
                    AwayIcon(title: s.name, size: 16)
                }
                Text(s.name).lineLimit(1)
            }
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Capsule().fill(order != nil ? color.opacity(0.2) : Color.secondary.opacity(0.1)))
            .overlay(Capsule().strokeBorder(order != nil ? color.opacity(0.8) : .clear, lineWidth: 1))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func addOther() {
        let name = otherName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        if !customs.contains(name) && !suggestions.contains(where: { $0.name == name }) { customs.append(name) }
        if !plan.contains(name) { plan.add(name) }
        otherName = ""; addingOther = false
    }

    // MARK: Split

    /// The away time as one bar, each activity in its colour (grey: time not given to any activity).
    private var splitBar: some View {
        let total = max(1, period.end.timeIntervalSince(period.start))
        var parts: [(id: String, length: TimeInterval, color: Color)] = []
        if let f = plan.items.first, f.start > period.start { parts.append(("gap-start", f.start.timeIntervalSince(period.start), .secondary.opacity(0.25))) }
        for it in plan.items { parts.append((it.id.uuidString, it.duration, TimelineBand.awayKind(it.name).color)) }
        if let l = plan.items.last, l.end < period.end { parts.append(("gap-end", period.end.timeIntervalSince(l.end), .secondary.opacity(0.25))) }
        return VStack(spacing: 3) {
            GeometryReader { g in
                let space = CGFloat(max(0, parts.count - 1)) * 2
                HStack(spacing: 2) {
                    ForEach(parts, id: \.id) { p in
                        RoundedRectangle(cornerRadius: 3).fill(p.color)
                            .frame(width: max(2, (g.size.width - space) * p.length / total))
                    }
                }
            }
            .frame(height: 10)
            HStack {
                Text(clockFormatter.string(from: period.start)); Spacer(); Text(clockFormatter.string(from: period.end))
            }
            .font(.caption2).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    private func row(_ i: Int, _ item: AwayPlan.Item) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                AwayIcon(title: item.name, size: 18)
                Text(item.name).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
                DatePicker("", selection: Binding(get: { item.start }, set: { plan.setStart(i, to: $0) }), displayedComponents: .hourAndMinute)
                    .labelsHidden().fixedSize()
                Text("–").foregroundStyle(.secondary)
                DatePicker("", selection: Binding(get: { item.end }, set: { plan.setEnd(i, to: $0) }), displayedComponents: .hourAndMinute)
                    .labelsHidden().fixedSize()
                Text(durationText(item.duration)).monospacedDigit().foregroundStyle(.secondary).frame(width: 52, alignment: .trailing)
                Button("−5د") { plan.adjust(i, by: -300) }.controlSize(.small)
                Button("+5د") { plan.adjust(i, by: 300) }.controlSize(.small)
            }
            TextField("ملاحظة لهذا النشاط (اختياري)", text: Binding(get: { item.note }, set: { plan.setNote($0, for: item.id) }))
                .textFieldStyle(.plain).font(.caption).foregroundStyle(.secondary).padding(.leading, 24)
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8).fill(Color.secondary.opacity(0.08)))
    }

    // MARK: Save

    private func save() {
        for e in plan.entries(sharedNote: notes, fallbackName: String(localized: "بعيد عن الجهاز")) {
            tracker.addManual(title: e.name, start: e.start, end: e.end, note: e.note)
        }
        // A prayer row inside that prayer's on-time window marks it as prayed (unless he already marked it).
        let occ = prayers.occurrences()
        let grace = TimeInterval(prayerLog.graceMinutes * 60)
        for it in plan.items {
            guard let id = it.prayerID, let o = occ.first(where: { $0.id == id }), prayerLog.mark(for: id) == nil else { continue }
            if it.end > o.date && it.start <= o.date.addingTimeInterval(grace) { prayerLog.set(id, mark: .onTime) }
        }
        tracker.pendingAway = nil
        dismiss()
    }

    private func makeSuggestions() -> [Suggestion] {
        var s: [Suggestion] = []
        for p in prayers.occurrences() where p.prayer.isPrayer && p.date >= period.start.addingTimeInterval(-3600) && p.date <= period.end {
            s.append(Suggestion(name: String(localized: "صلاة \(p.prayer.localizedName)"), prayerID: p.id))
        }
        for sp in projects.spans(calendar, from: period.start, to: period.end) where !sp.title.isEmpty && !s.contains(where: { $0.name == sp.title }) {
            s.append(Suggestion(name: sp.title))
        }
        // Prayers and calendar events first (at most 4), then the everyday ones, always offered.
        s = Array(s.prefix(4))
        if period.duration >= 3 * 3600 { s.insert(Suggestion(name: String(localized: "نوم")), at: 0) }
        for x in [String(localized: "نوم"), String(localized: "استراحة"), String(localized: "طعام"), String(localized: "مشي"), String(localized: "رياضة")] where !s.contains(where: { $0.name == x }) {
            s.append(Suggestion(name: x))
        }
        return s
    }
}

/// The «ماذا فعلت أثناء غيابك؟» window shown by itself when you come back, even with the main window closed:
/// small, floating, centred on the active screen. It takes the keyboard (so you can type a note)
/// without activating the app or bringing its other windows forward.
@MainActor
final class AwayPanel {
    static let shared = AwayPanel()
    private var panel: NSPanel?
    private var host: NSHostingView<AnyView>?
    private var fitTimer: Timer?

    /// Borderless panels can't take the keyboard unless they say so.
    private final class KeyPanel: NSPanel {
        override var canBecomeKey: Bool { true }
    }

    func show(_ content: AnyView) {
        close()
        let host = NSHostingView(rootView: PanelEnvironment.wrap(AnyView(
            content
                .environment(\.closePopup, { AwayPanel.shared.close() })
                .environment(\.layoutDirection, AppLanguage.direction)
        )))
        let size = host.fittingSize
        let p = KeyPanel(contentRect: NSRect(origin: .zero, size: size), styleMask: [.nonactivatingPanel, .borderless], backing: .buffered, defer: false)
        p.level = .floating; p.isOpaque = false; p.backgroundColor = .clear; p.hasShadow = true
        p.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        p.hidesOnDeactivate = false; p.isMovableByWindowBackground = true; p.isReleasedWhenClosed = false
        let effect = NSVisualEffectView(frame: NSRect(origin: .zero, size: size))
        effect.material = .popover; effect.blendingMode = .behindWindow; effect.state = .active
        effect.wantsLayer = true; effect.layer?.cornerRadius = 14; effect.layer?.masksToBounds = true
        host.frame = effect.bounds; host.autoresizingMask = [.width, .height]
        effect.addSubview(host)
        p.contentView = effect
        // Centred on the screen with the mouse (where he is looking), else the main one.
        let mouse = NSEvent.mouseLocation
        if let s = (NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main)?.visibleFrame {
            p.setFrame(NSRect(x: s.midX - size.width / 2, y: s.midY - size.height / 2, width: size.width, height: size.height), display: true)
        }
        p.makeKeyAndOrderFront(nil)
        panel = p; self.host = host
        // The content grows when activities are picked: keep the window fitted, its top edge in place.
        fitTimer = Timer.scheduledTimer(withTimeInterval: 0.2, repeats: true) { _ in MainActor.assumeIsolated { AwayPanel.shared.fit() } }
    }

    private func fit() {
        guard let p = panel, let host else { return }
        let size = host.fittingSize
        guard abs(size.height - p.frame.height) > 0.5 || abs(size.width - p.frame.width) > 0.5 else { return }
        let f = p.frame
        p.setFrame(NSRect(x: f.midX - size.width / 2, y: f.maxY - size.height, width: size.width, height: size.height), display: true)
    }

    func close() {
        fitTimer?.invalidate(); fitTimer = nil
        panel?.orderOut(nil); panel = nil; host = nil
    }
}
