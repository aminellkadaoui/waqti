import SwiftUI

/// A prayer drawn on the timeline: getting ready (the Mac's «الاستعداد قبل الأذان» minutes) before
/// the adhan, then the on-time window after it, coloured by how it went (see PrayerLogStore.color).
struct PrayerBlock: Identifiable, Hashable {
    var occ: PrayerStore.Occurrence
    var start: Date
    var end: Date
    var state: PrayerState
    var color: Color { state.color }
    var id: String { occ.id }
}

enum TimelineItem: Identifiable {
    case event(CalEvent), prayer(PrayerBlock)
    var id: String { switch self { case .event(let e): e.id; case .prayer(let p): "prayer-" + p.id } }
    var start: Date { switch self { case .event(let e): e.start; case .prayer(let p): p.start } }
    var end: Date { switch self { case .event(let e): e.end; case .prayer(let p): p.end } }
}

/// Everything one day column shows (events of the visible calendars + prayer blocks).
struct DayContent {
    var allDay: [CalEvent]
    var timed: [TimelineItem]

    init(day: Date, calendar: CalendarStore, prayers: PrayerStore, log: PrayerLogStore) {
        let events = calendar.events(on: day)
        let showPrayers = calendar.showPrayers
        allDay = events.filter(\.allDay)
        var items: [TimelineItem] = events.filter { !$0.allDay && !(showPrayers && $0.prayerMirror) }.map { .event($0) }
        if showPrayers {
            let end = addDays(1, to: day)
            let prep = TimeInterval(Notifier.prepMinutes * 60)
            let grace = TimeInterval(PrayerLogStore.graceMinutes * 60)
            for o in prayers.occurrences() where o.date >= day && o.date < end {
                items.append(.prayer(PrayerBlock(occ: o, start: o.date.addingTimeInterval(-prep), end: o.date.addingTimeInterval(grace),
                                                 state: log.state(o))))
            }
        }
        timed = items.sorted { $0.start < $1.start }
    }
}

/// One page of the day or week view: the all-day row, then the scrolling 24-hour grid.
struct DayTimelinePage: View {
    var days: [Date]
    var open: (TimelineItem) -> Void
    @Environment(CalendarStore.self) private var calendar
    @Environment(PrayerStore.self) private var prayers
    @Environment(PrayerLogStore.self) private var log

    var body: some View {
        let _ = calendar.revision
        let contents = days.map { DayContent(day: $0, calendar: calendar, prayers: prayers, log: log) }
        VStack(spacing: 0) {
            if contents.contains(where: { !$0.allDay.isEmpty }) {
                AllDayRow(contents: contents, compact: days.count > 1, open: open)
                Divider()
            }
            HourGrid(days: days, contents: contents, open: open)
        }
    }
}

struct AllDayRow: View {
    var contents: [DayContent]
    var compact: Bool
    var open: (TimelineItem) -> Void
    @State private var expanded = false

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            Text("طوال اليوم")
                .font(.system(size: 10)).foregroundStyle(.secondary)
                .multilineTextAlignment(.trailing)
                .frame(width: HourGrid.gutter - 6, alignment: .trailing)
                .padding(.trailing, 6).padding(.top, 5)
            ForEach(contents.indices, id: \.self) { i in
                let all = contents[i].allDay
                let shown = expanded ? all : Array(all.prefix(2))
                VStack(spacing: 2) {
                    ForEach(shown) { e in
                        Button { open(.event(e)) } label: {
                            Text(e.title.isEmpty ? String(localized: "بدون عنوان") : e.title)
                                .font(.system(size: compact ? 10 : 12, weight: .semibold))
                                .lineLimit(1)
                                .foregroundStyle(.primary)
                                .padding(.horizontal, 5).padding(.vertical, 3)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(e.color.opacity(0.25), in: RoundedRectangle(cornerRadius: 4))
                        }
                        .buttonStyle(.plain)
                    }
                    if all.count > shown.count {
                        Button { withAnimation { expanded = true } } label: {
                            Text(verbatim: "+\(all.count - shown.count)").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 1)
            }
        }
        .padding(.vertical, 4).padding(.trailing, 4)
    }
}

/// The 24-hour grid: hour labels in the gutter (on the right in Arabic), events as tinted blocks
/// with a bar in their calendar's colour, overlapping ones side by side, and the red now-line.
struct HourGrid: View {
    static let gutter: CGFloat = 48
    static let hourHeight: CGFloat = 54

    var days: [Date]
    var contents: [DayContent]
    var open: (TimelineItem) -> Void

    private var hh: CGFloat { Self.hourHeight }
    private let topPad: CGFloat = 10

    var body: some View {
        GeometryReader { geo in
            let colW = (geo.size.width - Self.gutter - 4) / CGFloat(days.count)
            ScrollViewReader { proxy in
                ScrollView {
                    TimelineView(.periodic(from: .now, by: 60)) { ctx in
                        ZStack(alignment: .topLeading) {
                            hourLines(now: ctx.date)
                            HStack(alignment: .top, spacing: 0) {
                                Color.clear.frame(width: Self.gutter, height: 1)
                                ForEach(days.indices, id: \.self) { i in
                                    column(contents[i], day: days[i], width: colW)
                                        .overlay(alignment: .leading) {
                                            if days.count > 1, i > 0 { Rectangle().fill(Color(.separator)).frame(width: 0.5) }
                                        }
                                }
                            }
                            .padding(.top, topPad)
                            nowLine(now: ctx.date, colW: colW)
                        }
                        .frame(height: 24 * hh + topPad * 2, alignment: .top)
                    }
                }
                .onAppear { proxy.scrollTo("h\(firstHour)", anchor: .top) }
            }
        }
    }

    private var showsToday: Bool { days.contains { Calendar.current.isDateInToday($0) } }

    /// Opens on the hour before now, or on the day's first event (8:00 when empty).
    private var firstHour: Int {
        if showsToday { return max(0, Calendar.current.component(.hour, from: .now) - 1) }
        let first = contents.flatMap(\.timed).compactMap { item -> Date? in
            if case .event = item { return item.start } else { return nil }
        }.min()
        return first.map { max(0, Calendar.current.component(.hour, from: $0) - 1) } ?? 7
    }

    private func hourLines(now: Date) -> some View {
        let nowMin = minutes(now)
        return VStack(spacing: 0) {
            ForEach(0...24, id: \.self) { h in
                HStack(spacing: 6) {
                    Text(verbatim: String(format: "%02d:00", h % 24))
                        .font(.system(size: 11)).monospacedDigit()
                        .foregroundStyle(.secondary)
                        .opacity(showsToday && abs(nowMin - Double(h * 60)) < 12 ? 0 : 1)
                        .frame(width: Self.gutter - 6, alignment: .trailing)
                    Rectangle().fill(Color(.separator)).frame(height: 0.5)
                }
                .frame(height: 14)
                .frame(height: h == 24 ? 14 : hh, alignment: .top)
                .id("h\(h)")
            }
        }
        .padding(.top, topPad - 7)
    }

    @ViewBuilder private func nowLine(now: Date, colW: CGFloat) -> some View {
        if showsToday {
            let y = topPad + CGFloat(minutes(now) / 60) * hh
            HStack(spacing: 0) {
                Text(verbatim: clockFormatter.string(from: now))
                    .font(.system(size: 11, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(.red)
                    .frame(width: Self.gutter - 6, alignment: .trailing)
                    .padding(.trailing, 2)
                Circle().fill(.red).frame(width: 7, height: 7)
                Rectangle().fill(.red).frame(height: 1.5)
            }
            .frame(height: 14)
            .padding(.top, y - 7)
            .allowsHitTesting(false)
        }
    }

    private func minutes(_ d: Date) -> Double {
        let c = Calendar.current.dateComponents([.hour, .minute], from: d)
        return Double((c.hour ?? 0) * 60 + (c.minute ?? 0))
    }

    // MARK: Column

    private struct Placed: Identifiable {
        var item: TimelineItem
        var y: CGFloat, h: CGFloat, x: CGFloat, w: CGFloat
        var id: String { item.id }
    }

    private func column(_ content: DayContent, day: Date, width: CGFloat) -> some View {
        let placed = layout(content.timed, day: day, width: width)
        return ZStack(alignment: .topLeading) {
            Color.clear
            ForEach(placed) { p in
                block(p.item, height: p.h, compact: days.count > 1)
                    .frame(width: max(0, p.w - 2), height: max(0, p.h - 1))
                    .padding(.leading, p.x + 1)
                    .padding(.top, p.y)
            }
        }
        .frame(width: width, height: 24 * hh, alignment: .topLeading)
    }

    /// Side by side when they overlap: each cluster of overlapping items shares the column width.
    private func layout(_ items: [TimelineItem], day: Date, width: CGFloat) -> [Placed] {
        let dayEnd = addDays(1, to: day)
        let minH: CGFloat = 22
        struct Span { var item: TimelineItem; var y: CGFloat; var h: CGFloat; var col = 0 }
        var spans = items.map { it -> Span in
            let s = max(it.start, day), e = min(max(it.end, it.start), dayEnd)
            let y = CGFloat(s.timeIntervalSince(day) / 3600) * hh
            let h = max(minH, CGFloat(e.timeIntervalSince(s) / 3600) * hh)
            return Span(item: it, y: y, h: h)
        }.sorted { $0.y < $1.y }
        var out: [Placed] = []
        var i = 0
        while i < spans.count {
            // Build one cluster.
            var j = i, bottom = spans[i].y + spans[i].h
            var colEnds: [CGFloat] = []
            while j < spans.count && (j == i || spans[j].y < bottom) {
                if let c = colEnds.firstIndex(where: { $0 <= spans[j].y + 0.5 }) {
                    spans[j].col = c; colEnds[c] = spans[j].y + spans[j].h
                } else {
                    spans[j].col = colEnds.count; colEnds.append(spans[j].y + spans[j].h)
                }
                bottom = max(bottom, spans[j].y + spans[j].h)
                j += 1
            }
            let w = width / CGFloat(max(1, colEnds.count))
            for k in i..<j { out.append(Placed(item: spans[k].item, y: spans[k].y, h: spans[k].h, x: CGFloat(spans[k].col) * w, w: w)) }
            i = j
        }
        return out
    }

    @ViewBuilder private func block(_ item: TimelineItem, height: CGFloat, compact: Bool) -> some View {
        switch item {
        case .event(let e):
            Button { open(item) } label: {
                EventBlock(title: e.title.isEmpty ? String(localized: "بدون عنوان") : e.title,
                           subtitle: e.location.map { $0.isEmpty ? nil : $0 } ?? nil,
                           time: "\(clockFormatter.string(from: e.start))–\(clockFormatter.string(from: e.end))",
                           color: e.color, height: height, compact: compact)
            }
            .buttonStyle(.plain)
        case .prayer(let p):
            Button { open(item) } label: { PrayerBlockView(block: p, height: height, compact: compact) }
                .buttonStyle(.plain)
        }
    }
}

/// An event as Apple draws it: a tinted rounded block with a solid bar on its leading edge.
struct EventBlock: View {
    var title: String
    var subtitle: String?
    var time: String
    var color: Color
    var height: CGFloat
    var compact: Bool
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 0) {
            Rectangle().fill(color).frame(width: 3)
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: compact ? 10 : 12, weight: .semibold)).lineLimit(height > 44 ? 2 : 1)
                if height > 40 && !compact { Text(verbatim: time).font(.system(size: 11)).monospacedDigit().opacity(0.8) }
                if let subtitle, height > 62, !compact { Text(subtitle).font(.system(size: 11)).lineLimit(1).opacity(0.8) }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, compact ? 3 : 5).padding(.vertical, 2)
            Spacer(minLength: 0)
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .background(color.opacity(scheme == .dark ? 0.32 : 0.2))
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// A prayer on the timeline: the lighter top part is getting ready, the line is the adhan.
struct PrayerBlockView: View {
    var block: PrayerBlock
    var height: CGFloat
    var compact: Bool

    var body: some View {
        let total = block.end.timeIntervalSince(block.start)
        let prepShare = total > 0 ? block.occ.date.timeIntervalSince(block.start) / total : 0
        GeometryReader { g in
            let prepH = g.size.height * prepShare
            ZStack(alignment: .topLeading) {
                block.color.opacity(0.16)
                block.color.opacity(0.10).frame(height: prepH)
                    .overlay { StripeFill().stroke(block.color.opacity(0.25), lineWidth: 1).clipped() }
                Rectangle().fill(block.color.opacity(0.7)).frame(height: 1).padding(.top, prepH)
                HStack(spacing: 0) {
                    Rectangle().fill(block.color).frame(width: 3)
                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 3) {
                            if !compact { Image(systemName: "moon.stars.fill").font(.system(size: 9)) }
                            Text(block.occ.prayer.localizedName).font(.system(size: compact ? 10 : 12, weight: .semibold)).lineLimit(1)
                        }
                        if !compact {
                            Text(verbatim: "\(clockFormatter.string(from: block.occ.date)) · \(block.state.label)")
                                .font(.system(size: 11)).monospacedDigit().lineLimit(1).opacity(0.85)
                        }
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, compact ? 3 : 5).padding(.top, max(2, prepH + 2))
                    Spacer(minLength: 0)
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}

/// Diagonal hatching for the getting-ready part.
struct StripeFill: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        var x = -r.height
        while x < r.width {
            p.move(to: CGPoint(x: x, y: r.maxY)); p.addLine(to: CGPoint(x: x + r.height, y: r.minY))
            x += 7
        }
        return p
    }
}

