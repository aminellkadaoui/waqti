import AppKit
import SwiftUI

/// Horizontal day timeline (Timing's top band): an hour ruler, a lane of app usage coloured
/// per app, a lane of calendar events, and prayer lines across all lanes.
/// Drag to draw a selection rectangle like Finder: the blocks it touches get selected (⌘-click adds or removes one,
/// Shift-drag adds more, Esc or a click on empty space clears). Right-click the selection to label it (distraction, work, note).
/// Option-drag selects a time range instead (the list below filters to it). Hover shows what was open.
/// Time runs left → right like a clock ruler, also in the Arabic interface.
struct TimelineBand: View {
    struct Block: Identifiable {
        var id = UUID()
        var start: Date
        var end: Date
        var color: Color
        var label: String
        var detail: String
        var ref: String? = nil
    }

    /// The day's real bounds (WorkDay: from Fajr to the next Fajr).
    let day: Date
    let dayEnd: Date
    let events: [ActivityEvent]
    let calendarEvents: [Block]
    let prayers: [(String, Date)]
    @Binding var selection: ClosedRange<Date>?
    /// What was clicked on the timeline: an activity or a calendar event.
    @Binding var picked: Picked?
    /// Right-click on a calendar event: edit it and choose the apps/sites used in it.
    var onEditEvent: ((String) -> Void)? = nil
    /// Activity that was off-task during a focus session or a planned event: drawn red.
    var isDistraction: (ActivityEvent) -> Bool = { _ in false }
    /// Blocks selected with the rectangle or ⌘-click (keys from `pickKey`).
    @Binding var picks: Set<String>

    static func pickKey(_ e: ActivityEvent) -> String { "\(e.id)@\(e.start.timeIntervalSince1970)" }

    enum Picked: Equatable {
        case activity(ActivityEvent)
        case event(title: String, detail: String, start: Date, end: Date)
    }

    @State private var dragStart: Date?
    /// Rubber band being drawn: start and current point; the picks it started from (Shift-drag keeps them).
    @State private var band: (from: CGPoint, to: CGPoint)?
    @State private var bandBase: Set<String> = []
    @State private var rangeDrag = false
    @State private var hover: (x: CGFloat, date: Date)?

    private let labelWidth: CGFloat = 64

    /// Overlapping calendar events get their own rows, so each one can be seen and clicked.
    var calendarRows: [UUID: Int] {
        var rowsEnd: [Date] = [], out: [UUID: Int] = [:]
        for b in calendarEvents.sorted(by: { $0.start < $1.start }) {
            if let i = rowsEnd.firstIndex(where: { $0 <= b.start }) { rowsEnd[i] = b.end; out[b.id] = i }
            else { rowsEnd.append(b.end); out[b.id] = rowsEnd.count - 1 }
        }
        return out
    }
    var calendarRowCount: Int { max(1, (calendarRows.values.max() ?? 0) + 1) }
    /// Height the band needs.
    static func height(rows: Int) -> CGFloat { 22 + 26 + 8 + CGFloat(rows) * 29 + 40 }
    private var bottomY: CGFloat { 22 + 26 + 8 + CGFloat(calendarRowCount) * 29 - 3 }
    private let lanes = [String(localized: "الجهاز"), String(localized: "التقويم")]

    /// Visible hours: zoomed to the day's activity like Timing's "zoom to hours worked", at least 06–22.
    /// Starts at the hour the day begins (after Fajr, or midnight); runs at least to 22:00 and as late
    /// as the day's activity goes (past midnight when you stay up), never past the day's end.
    private var range: (start: Date, end: Date) {
        let cal = Calendar.current
        func floorHour(_ d: Date) -> Date { cal.dateInterval(of: .hour, for: d)!.start }
        func ceilHour(_ d: Date) -> Date { let f = floorHour(d); return f == d ? d : cal.date(byAdding: .hour, value: 1, to: f)! }
        let all = (events.map(\.start) + events.map(\.end) + calendarEvents.map(\.start) + calendarEvents.map(\.end) + prayers.map(\.1))
            .filter { $0 >= day && $0 <= dayEnd }
        let start = floorHour(day)
        let minEnd = min(dayEnd, cal.date(byAdding: .hour, value: 22, to: cal.startOfDay(for: day))!)
        let end = min(ceilHour(dayEnd), ceilHour(max(minEnd, all.max() ?? minEnd)))
        return (start, max(end, cal.date(byAdding: .hour, value: 1, to: start)!))
    }

    var body: some View {
        GeometryReader { geo in
            let width = geo.size.width - labelWidth
            let r = range
            let span = r.end.timeIntervalSince(r.start)
            let x: (Date) -> CGFloat = { labelWidth + CGFloat($0.timeIntervalSince(r.start) / span) * width }
            let date: (CGFloat) -> Date = { r.start.addingTimeInterval(Double(min(max($0 - labelWidth, 0), width) / width) * span) }
            let laneH: CGFloat = 26, top: CGFloat = 22

            ZStack(alignment: .topLeading) {
                // Hour ruler
                ForEach(hours(r), id: \.self) { h in
                    let hx = x(h)
                    Path { p in p.move(to: CGPoint(x: hx, y: 16)); p.addLine(to: CGPoint(x: hx, y: geo.size.height)) }
                        .stroke(.quaternary, lineWidth: 1)
                    Text(clockFormatter.string(from: h)).font(.system(size: 10)).foregroundStyle(.secondary)
                        .position(x: hx, y: 7)
                }
                // Lane labels
                ForEach(Array(lanes.enumerated()), id: \.offset) { i, name in
                    Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                        .frame(width: labelWidth - 8, alignment: .leading)
                        .position(x: (labelWidth - 8) / 2, y: top + CGFloat(i) * (laneH + 8) + laneH / 2)
                }
                // App usage lane
                ForEach(events) { e in
                    let w = max(1, x(e.end) - x(e.start))
                    Rectangle().fill(Self.kindColor(e, distraction: isDistraction(e)))
                        .frame(width: w, height: laneH)
                        .offset(x: x(e.start), y: top)
                }
                // Selected blocks: a bar above and below each one, so its own colour (red when labelled) stays visible.
                ForEach(events.filter { picks.contains(Self.pickKey($0)) }) { e in
                    let w = max(2, x(e.end) - x(e.start))
                    VStack(spacing: laneH + 2) {
                        Rectangle().fill(Color.primary).frame(height: 3)
                        Rectangle().fill(Color.primary).frame(height: 3)
                    }
                    .frame(width: w)
                    .offset(x: x(e.start), y: top - 4)
                    .allowsHitTesting(false)
                }
                // Right-click on the device lane: label the selected blocks (or the block under the pointer).
                Color.clear
                    .frame(width: width, height: laneH)
                    .contentShape(Rectangle())
                    .offset(x: labelWidth, y: top)
                    .contextMenu { laneMenu }
                // Calendar lane
                ForEach(calendarEvents) { b in
                    let w = max(2, x(b.end) - x(b.start))
                    let row = CGFloat(calendarRows[b.id] ?? 0)
                    RoundedRectangle(cornerRadius: 4).fill(b.color.opacity(0.85))
                        .overlay(alignment: .leading) {
                            Text(b.label).font(.system(size: 10, weight: .medium)).foregroundStyle(.white)
                                .lineLimit(1).padding(.horizontal, 4)
                        }
                        .frame(width: w, height: laneH)
                        .offset(x: x(b.start), y: top + laneH + 8 + row * (laneH + 3))
                        .contextMenu {
                            if let r = b.ref, let edit = onEditEvent {
                                Button("ما الذي تستخدمه في هذا الحدث؟…") { edit(r) }
                                Button("تعديل الحدث…") { edit(r) }
                            }
                        }
                }
                // Prayer lines
                ForEach(prayers, id: \.1) { name, d in
                    let px = x(d)
                    Path { p in p.move(to: CGPoint(x: px, y: top - 4)); p.addLine(to: CGPoint(x: px, y: bottomY + 14)) }
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    Text(name).font(.system(size: 10, weight: .semibold)).foregroundStyle(Color.accentColor)
                        .position(x: px, y: bottomY + 24)
                }
                // Now: a red line like Calendar, showing where the day has reached.
                if Date.now >= day && Date.now < dayEnd {
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        let nx = x(ctx.date)
                        ZStack(alignment: .topLeading) {
                            Path { p in p.move(to: CGPoint(x: nx, y: 14)); p.addLine(to: CGPoint(x: nx, y: geo.size.height)) }
                                .stroke(Color.red, lineWidth: 1.5)
                            Circle().fill(Color.red).frame(width: 8, height: 8).offset(x: nx - 4, y: 10)
                        }
                    }
                    .allowsHitTesting(false)
                }
                // Selection
                if let sel = selection {
                    Rectangle().fill(Color.accentColor.opacity(0.18))
                        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                        .frame(width: max(2, x(sel.upperBound) - x(sel.lowerBound)), height: geo.size.height - 16)
                        .offset(x: x(sel.lowerBound), y: 16)
                }
                // Rubber band
                if let b = band {
                    let rect = CGRect(x: min(b.from.x, b.to.x), y: min(b.from.y, b.to.y), width: abs(b.to.x - b.from.x), height: abs(b.to.y - b.from.y))
                    Rectangle().fill(Color.accentColor.opacity(0.12))
                        .overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                        .frame(width: max(1, rect.width), height: max(1, rect.height))
                        .offset(x: rect.minX, y: rect.minY)
                        .allowsHitTesting(false)
                }
                // Hover
                if let h = hover {
                    Path { p in p.move(to: CGPoint(x: h.x, y: 16)); p.addLine(to: CGPoint(x: h.x, y: geo.size.height)) }
                        .stroke(.primary.opacity(0.5), lineWidth: 1)
                    hoverBubble(at: h.date)
                        .fixedSize()
                        .position(x: min(max(h.x, labelWidth + 90), geo.size.width - 90), y: geo.size.height - 18)
                }
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 3)
                    .onChanged { g in
                        if dragStart == nil && band == nil {
                            let mods = NSEvent.modifierFlags
                            rangeDrag = mods.contains(.option)
                            bandBase = mods.contains(.shift) || mods.contains(.command) ? picks : []
                        }
                        if rangeDrag {
                            // Option-drag: a time range that filters the list.
                            let a = dragStart ?? date(g.startLocation.x)
                            dragStart = a
                            let b = date(g.location.x)
                            selection = min(a, b)...max(a, b)
                            return
                        }
                        band = (g.startLocation, g.location)
                        let minY = min(g.startLocation.y, g.location.y), maxY = max(g.startLocation.y, g.location.y)
                        var touched = bandBase
                        if maxY >= top && minY <= top + laneH {
                            let x0 = min(g.startLocation.x, g.location.x), x1 = max(g.startLocation.x, g.location.x)
                            for e in events where e.bundleID != ActivityLabels.manualBundle && x(e.end) >= x0 && x(e.start) <= x1 {
                                touched.insert(Self.pickKey(e))
                            }
                        }
                        if touched != picks { picks = touched }
                        if picked != nil { picked = nil }
                        if selection != nil { selection = nil }
                    }
                    .onEnded { _ in dragStart = nil; band = nil; rangeDrag = false }
            )
            .onTapGesture(coordinateSpace: .local) { p in
                let d = date(p.x)
                let laneTop = top, calTop = top + laneH + 8
                let cmd = NSEvent.modifierFlags.contains(.command)
                if p.y >= laneTop, p.y < laneTop + laneH, let e = events.first(where: { $0.start <= d && $0.end >= d }) {
                    // Merge the neighbouring pieces of the same app+page into one block.
                    let group = self.group(of: e)
                    let keys = Set(group.map(Self.pickKey))
                    if cmd {
                        // ⌘-click adds or removes one block.
                        if keys.isSubset(of: picks) { picks.subtract(keys) } else { picks.formUnion(keys) }
                        picked = nil; selection = nil
                        return
                    }
                    var m = e; m.start = group.map(\.start).min() ?? e.start; m.end = group.map(\.end).max() ?? e.end
                    picks = keys; picked = .activity(m); selection = nil
                } else if cmd {
                    return
                } else if p.y >= calTop, p.y < calTop + CGFloat(calendarRowCount) * (laneH + 3),
                          let b = calendarEvents.first(where: { $0.start <= d && $0.end >= d && (calendarRows[$0.id] ?? 0) == Int((p.y - calTop) / (laneH + 3)) }) {
                    picked = .event(title: b.label, detail: b.detail, start: b.start, end: b.end); selection = b.start...b.end; picks = []
                } else {
                    picked = nil; selection = nil; picks = []
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let p) where p.x >= labelWidth: hover = (p.x, date(p.x))
                default: hover = nil
                }
            }
        }
        .environment(\.layoutDirection, .leftToRight)
        .help("اضغط على أي جزء لترى تفاصيله. اسحب لتحديد أجزاء ثم انقر بالزر الأيمن لتصنيفها. ⌥ مع السحب يحدد فترة زمنية.")
    }

    /// The pieces of the same app and page next to this one (one block on screen).
    private func group(of e: ActivityEvent) -> [ActivityEvent] {
        let same = events.filter { $0.bundleID == e.bundleID && ($0.domain ?? $0.title) == (e.domain ?? e.title) }.sorted { $0.start < $1.start }
        guard let i = same.firstIndex(of: e) else { return [e] }
        var lo = i, hi = i
        while lo > 0, same[lo].start.timeIntervalSince(same[lo - 1].end) <= 30 { lo -= 1 }
        while hi < same.count - 1, same[hi + 1].start.timeIntervalSince(same[hi].end) <= 30 { hi += 1 }
        return Array(same[lo...hi])
    }

    /// Right-click menu of the device lane.
    @ViewBuilder private var laneMenu: some View {
        let under = hover.flatMap { h in events.first { $0.start <= h.date && $0.end >= h.date && $0.bundleID != ActivityLabels.manualBundle } }
        let chosen: [ActivityEvent] = {
            if let u = under, !picks.contains(Self.pickKey(u)) { return group(of: u) }
            return events.filter { picks.contains(Self.pickKey($0)) }
        }()
        if chosen.isEmpty {
            Text("اسحب لتحديد أجزاء من الشريط ثم صنّفها")
        } else {
            let names = Dictionary(chosen.map { ($0.domain ?? $0.bundleID, $0.domain ?? $0.appName) }, uniquingKeysWith: { a, _ in a })
            LabelMenuItems(spans: LabelSpan.from(chosen), names: names)
        }
    }

    private func hours(_ r: (start: Date, end: Date)) -> [Date] {
        let cal = Calendar.current
        let step = r.end.timeIntervalSince(r.start) > 14 * 3600 ? 2 : 1
        var out: [Date] = [], d = r.start
        while d <= r.end { out.append(d); d = cal.date(byAdding: .hour, value: step, to: d)! }
        return out
    }

    private func hoverBubble(at d: Date) -> some View {
        let e = events.first { $0.start <= d && $0.end >= d }
        return VStack(alignment: .leading, spacing: 1) {
            Text(clockFormatter.string(from: d)).font(.system(size: 12, weight: .bold)).monospacedDigit()
            if let e {
                Text(e.appName).font(.system(size: 11, weight: .semibold))
                if e.bundleID == ActivityLabels.manualBundle {
                    if let n = e.manualNote { Text(n).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(3).frame(maxWidth: 220, alignment: .leading) }
                } else {
                    Text(e.domain ?? e.title).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).frame(maxWidth: 220, alignment: .leading)
                }
                if let l = ActivityLabels.shared.entry(for: e) {
                    HStack(spacing: 4) {
                        LabelTag(kind: l.label)
                        if let n = l.note { Text(n).font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(2).frame(maxWidth: 200, alignment: .leading) }
                    }
                }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 6))
        .environment(\.layoutDirection, AppLanguage.direction)
    }
}

extension TimelineBand {
    /// What a stretch of time was, by colour: time added by hand while away (prayer, movement, rest, sleep, food…),
    /// distraction (red), or the app's own colour.
    enum Kind: CaseIterable { case prayer, movement, rest, sleep, food, otherAway, distraction
        var color: Color {
            switch self {
            case .prayer: .orange
            case .movement: .green
            case .rest: .teal
            case .sleep: .indigo
            case .food: .yellow
            case .otherAway: .purple
            case .distraction: .red
            }
        }
        var title: LocalizedStringKey {
            switch self {
            case .prayer: "صلاة"; case .movement: "مشي/رياضة"; case .rest: "راحة"; case .sleep: "نوم/قيلولة"; case .food: "طعام"
            case .otherAway: "نشاط بعيدًا عن الجهاز"; case .distraction: "تشتت"
            }
        }
    }

    static func kind(of e: ActivityEvent, distraction: Bool) -> Kind? {
        if e.bundleID == "waqt.manual" { return awayKind(e.appName) }
        return distraction ? .distraction : nil
    }

    /// What a hand-added away entry was, from its name (prayer, food, sleep, movement, rest, other).
    /// Arabic words match anywhere (they take prefixes: ال، و، بـ); Latin words match the start of a word,
    /// so «brunch» is not a run and «snap» is not a nap.
    nonisolated static func awayKind(_ name: String) -> Kind {
        let t = name.lowercased()
        let words = t.split { !$0.isLetter }.map(String.init)
        func has(_ arabic: [String], _ latin: [String]) -> Bool {
            arabic.contains(where: t.contains) || latin.contains { k in words.contains { $0.hasPrefix(k) } }
        }
        if has(["صلا", "وضوء"], ["pray", "salat", "rezar", "prière", "priere", "oración", "oracion"]) { return .prayer }
        if has(["طعام", "أكل", "اكل", "غداء", "عشاء", "فطور", "سحور", "إفطار"],
               ["food", "lunch", "dinner", "breakfast", "brunch", "meal", "eat", "restaurant", "repas", "déjeuner", "dîner", "manger", "comida", "almuerzo", "cena", "desayuno", "comer"]) { return .food }
        if has(["نوم", "قيلول", "نمت", "غفوة"], ["sleep", "nap", "sieste", "dormir", "sommeil", "siesta", "sueño"]) { return .sleep }
        if has(["مشي", "تمشى", "رياض", "جري", "ركض", "تمرين", "نادي", "جيم", "سباح", "دراج", "يوغا"],
               ["walk", "sport", "gym", "run", "jog", "exercise", "workout", "swim", "bike", "cycling", "yoga", "hike",
                "marche", "promenade", "courir", "footing", "entraînement", "natation", "vélo",
                "caminar", "caminata", "paseo", "correr", "deporte", "ejercicio", "gimnasio", "natación", "bici"]) { return .movement }
        if has(["استراح", "راحة"], ["rest", "break", "pause", "descanso", "repos"]) { return .rest }
        return .otherAway
    }

    static func kindColor(_ e: ActivityEvent, distraction: Bool) -> Color {
        kind(of: e, distraction: distraction)?.color ?? appColor(e.bundleID)
    }
}

/// Legend under the timeline: what each colour means.
struct TimelineLegend: View {
    var body: some View {
        HStack(spacing: 14) {
            HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(LinearGradient(colors: [.blue, .green, .cyan], startPoint: .leading, endPoint: .trailing)).frame(width: 14, height: 8); Text("تطبيقات") }
            ForEach(TimelineBand.Kind.allCases, id: \.self) { k in
                HStack(spacing: 5) { RoundedRectangle(cornerRadius: 2).fill(k.color).frame(width: 14, height: 8); Text(k.title) }
            }
        }
        .font(.caption).foregroundStyle(.secondary)
    }
}

/// Icon for time spent away from the computer: a minaret for prayer, a walker for movement, a cup for rest,
/// a bed for sleep, cutlery for food.
struct AwayIcon: View {
    let title: String
    var size: CGFloat = 16
    var body: some View {
        let k = TimelineBand.awayKind(title)
        Group {
            if k == .prayer, let img = Notifier.Kind.adhan.image {
                Image(nsImage: img).resizable()
            } else {
                RoundedRectangle(cornerRadius: size * 0.24).fill(k.color.opacity(0.22))
                    .overlay(Image(systemName: Self.symbol(k)).font(.system(size: size * 0.6, weight: .semibold)).foregroundStyle(k.color))
            }
        }
        .frame(width: size, height: size)
    }
    static func symbol(_ k: TimelineBand.Kind) -> String {
        switch k {
        case .rest: "cup.and.saucer.fill"; case .food: "fork.knife"; case .prayer: "moon.stars.fill"
        case .movement: "figure.walk"; case .sleep: "bed.double.fill"; default: "ellipsis.circle.fill"
        }
    }
}
