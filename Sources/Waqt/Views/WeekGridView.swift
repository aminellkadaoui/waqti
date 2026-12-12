import AppKit
import SwiftUI

/// Week grid like Cold Turkey's schedule editor: 7 day columns (Sunday at the start: right in Arabic, left otherwise), hours down,
/// 15-minute cells. Drag on it to paint blocked time; drag on painted cells to erase.
/// Other blocks show as striped ghosts, calendar events as labelled boxes, prayers as orange lines.
struct WeekGridView: View {
    struct Box: Identifiable { var id = UUID(); var weekday: Int; var start: Int; var end: Int; var color: Color; var label: String; var ref: String? = nil; var slot = 0; var slots = 1
        /// Stable across redraws (the id is new each time), for the selection.
        var key: String { "\(ref ?? label)|\(weekday)|\(start)" }
    }

    var cells: Set<WeekCell> = []
    var cellColor: Color = .green
    var ghosts: [(cells: Set<WeekCell>, color: Color)] = []
    var boxes: [Box] = []
    var prayerLines: [(name: String, minute: Int)] = []
    var editable = false
    var hourH: CGFloat = 26
    /// Minutes painted per cell when dragging (15, or 30 like Cold Turkey's schedule). Stored cells stay 15 minutes.
    var step = 15
    var onChange: (Set<WeekCell>) -> Void = { _ in }
    /// Day headers with dates ("الأحد 13"); defaults to day names.
    var dayTitles: [String]? = nil
    /// Column (0 = Sunday) to highlight as today.
    var todayColumn: Int? = nil
    /// Prayer marks per day (weekday 1…7), drawn as short orange ticks in that day's column.
    var dayPrayers: [(weekday: Int, name: String, minute: Int)] = []
    var onBoxTap: ((Box) -> Void)? = nil
    var onEmptyTap: ((WeekCell) -> Void)? = nil
    /// Right-click menu for the selected boxes (drag a rectangle or ⌘-click to select several). Nil: no selection.
    var selectionMenu: (([Box]) -> AnyView)? = nil
    /// Which boxes can be selected (calendar events, not prayers).
    var isSelectable: (Box) -> Bool = { $0.ref != nil }

    @State private var painting: Bool?
    @State private var draft: Set<WeekCell>?
    @State private var selectedKeys: Set<String> = []
    @State private var band: (from: CGPoint, to: CGPoint)?
    @State private var bandBase: Set<String> = []

    /// Weekday names, Sunday first, in the interface language.
    static let days: [String] = { let f = DateFormatter(); f.locale = AppLanguage.locale; return f.standaloneWeekdaySymbols }()
    /// Drawn by hand, so the direction is applied here: Sunday and the time ruler follow the reading direction.
    private let rtl = AppLanguage.isRightToLeft
    private let ruler: CGFloat = 40
    private let head: CGFloat = 22

    var body: some View {
        GeometryReader { geo in
            let colW = (geo.size.width - ruler) / 7
            // Column 0 (Sunday) is the rightmost one in Arabic (ruler on the right), the leftmost otherwise.
            let gridLeft: CGFloat = rtl ? 0 : ruler
            let colX: (Int) -> CGFloat = { gridLeft + CGFloat(rtl ? 6 - $0 : $0) * colW }
            let y: (Int) -> CGFloat = { head + CGFloat($0) / 60 * hourH }
            let shown = draft ?? cells
            ZStack(alignment: .topLeading) {
                Canvas { ctx, size in
                    if let t = todayColumn {
                        ctx.fill(Path(CGRect(x: colX(t), y: head, width: colW, height: y(1440) - head)), with: .color(.accentColor.opacity(0.07)))
                    }
                    for h in 0...24 {
                        let yy = y(h * 60)
                        ctx.stroke(Path { $0.move(to: CGPoint(x: gridLeft, y: yy)); $0.addLine(to: CGPoint(x: gridLeft + size.width - ruler, y: yy)) },
                                   with: .color(.secondary.opacity(h % 6 == 0 ? 0.35 : 0.15)), lineWidth: 0.5)
                    }
                    for d in 0...7 {
                        let xx = gridLeft + CGFloat(d) * colW
                        ctx.stroke(Path { $0.move(to: CGPoint(x: xx, y: head)); $0.addLine(to: CGPoint(x: xx, y: y(1440))) },
                                   with: .color(.secondary.opacity(0.2)), lineWidth: 0.5)
                    }
                    for g in ghosts {
                        for c in g.cells {
                            let r = CGRect(x: colX(c.weekday - 1) + 1, y: y(c.minute), width: colW - 2, height: hourH / 4)
                            ctx.fill(Path(r), with: .color(editable ? g.color.opacity(0.22) : g.color))
                        }
                    }
                    for c in shown {
                        let r = CGRect(x: colX(c.weekday - 1) + 1, y: y(c.minute), width: colW - 2, height: hourH / 4)
                        ctx.fill(Path(r), with: .color(cellColor.opacity(0.85)))
                    }
                    for p in dayPrayers {
                        let x0 = colX(p.weekday - 1), yy = y(p.minute)
                        ctx.stroke(Path { $0.move(to: CGPoint(x: x0 + 2, y: yy)); $0.addLine(to: CGPoint(x: x0 + colW - 2, y: yy)) },
                                   with: .color(.orange), style: StrokeStyle(lineWidth: 1.5, dash: [3, 2]))
                    }
                    for p in prayerLines {
                        let yy = y(p.minute)
                        ctx.stroke(Path { $0.move(to: CGPoint(x: gridLeft, y: yy)); $0.addLine(to: CGPoint(x: gridLeft + size.width - ruler, y: yy)) },
                                   with: .color(.orange), style: StrokeStyle(lineWidth: 1.2, dash: [4, 3]))
                    }
                }
                ForEach(boxes) { b in
                    // Apple Calendar style: soft tinted fill, solid bar on the side, title in the calendar colour, time under it.
                    let h = y(b.end) - y(b.start)
                    RoundedRectangle(cornerRadius: 5).fill(b.color.opacity(0.24))
                        .overlay(alignment: rtl ? .trailing : .leading) {
                            RoundedRectangle(cornerRadius: 1.5).fill(b.color).frame(width: 3).padding(.vertical, 1)
                        }
                        .overlay(alignment: rtl ? .topTrailing : .topLeading) {
                            VStack(alignment: rtl ? .trailing : .leading, spacing: 1) {
                                Text(b.label).font(.system(size: 10, weight: .semibold)).lineLimit(h > 34 ? 2 : 1)
                                if h > 28 {
                                    Text(String(format: "%02d:%02d–%02d:%02d", b.start / 60, b.start % 60, (b.end / 60) % 24, b.end % 60))
                                        .font(.system(size: 9)).monospacedDigit().opacity(0.85)
                                }
                            }
                            .foregroundStyle(lighter(b.color))
                            .padding(.horizontal, 6).padding(.vertical, 3)
                        }
                        .clipShape(RoundedRectangle(cornerRadius: 5))
                        .frame(width: (colW - 4) / CGFloat(b.slots) - (b.slots > 1 ? 1 : 0), height: max(8, y(b.end) - y(b.start)))
                        .offset(x: colX(b.weekday - 1) + 2 + (colW - 4) / CGFloat(b.slots) * CGFloat(b.slots - 1 - b.slot), y: y(b.start))
                        .overlay {
                            if selectedKeys.contains(b.key) { RoundedRectangle(cornerRadius: 5).stroke(Color.primary, lineWidth: 2) }
                        }
                        .allowsHitTesting(onBoxTap != nil)
                        .onTapGesture {
                            if selectionMenu != nil, isSelectable(b), NSEvent.modifierFlags.contains(.command) {
                                if selectedKeys.contains(b.key) { selectedKeys.remove(b.key) } else { selectedKeys.insert(b.key) }
                            } else {
                                selectedKeys = []
                                onBoxTap?(b)
                            }
                        }
                        .contextMenu {
                            if let menu = selectionMenu, isSelectable(b) {
                                menu(selectedKeys.contains(b.key) ? boxes.filter { selectedKeys.contains($0.key) } : [b])
                                Divider()
                            }
                            if onBoxTap != nil {
                                Button("ما الذي تستخدمه في هذا الحدث؟…") { onBoxTap?(b) }
                                Button("تعديل الحدث…") { onBoxTap?(b) }
                            }
                        }
                }
                if let t = todayColumn {
                    TimelineView(.periodic(from: .now, by: 30)) { ctx in
                        let c = Calendar.current
                        let ny = y(c.component(.hour, from: ctx.date) * 60 + c.component(.minute, from: ctx.date))
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(Color.red).frame(width: colW, height: 1.5).offset(x: colX(t), y: ny)
                            Circle().fill(Color.red).frame(width: 8, height: 8).offset(x: colX(t) + (AppLanguage.isRightToLeft ? colW - 4 : -4), y: ny - 3.25)
                        }
                    }
                    .allowsHitTesting(false)
                }
                ForEach(dayPrayers.indices, id: \.self) { i in
                    let p = dayPrayers[i]
                    Text(p.name).font(.system(size: 8.5, weight: .bold)).foregroundStyle(.orange)
                        .offset(x: colX(p.weekday - 1) + 3, y: y(p.minute) - 11)
                        .allowsHitTesting(false)
                }
                ForEach(0..<7, id: \.self) { d in
                    Text(dayTitles?[d] ?? Self.days[d]).font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                        .frame(width: colW).offset(x: colX(d), y: 2)
                }
                ForEach(Array(stride(from: 0, through: 24, by: 2)), id: \.self) { h in
                    Text(String(format: "%02d:00", h)).font(.system(size: 9.5)).monospacedDigit().foregroundStyle(.secondary)
                        .frame(width: ruler - 4, alignment: .leading)
                        .offset(x: (rtl ? geo.size.width - ruler : 0) + 4, y: y(h * 60) - 6)
                }
                ForEach(Array(prayerLines.enumerated()), id: \.offset) { _, p in
                    Text(p.name).font(.system(size: 9, weight: .bold)).foregroundStyle(.orange)
                        .offset(x: gridLeft + 2, y: y(p.minute) - 12)
                }
                if let b = band {
                    let r = CGRect(x: min(b.from.x, b.to.x), y: min(b.from.y, b.to.y), width: abs(b.to.x - b.from.x), height: abs(b.to.y - b.from.y))
                    Rectangle().fill(Color.accentColor.opacity(0.12)).overlay(Rectangle().stroke(Color.accentColor, lineWidth: 1))
                        .frame(width: max(1, r.width), height: max(1, r.height)).offset(x: r.minX, y: r.minY)
                        .allowsHitTesting(false)
                }
                if !selectedKeys.isEmpty {
                    Button("") { selectedKeys = [] }.keyboardShortcut(.cancelAction).opacity(0).frame(width: 0, height: 0)
                }
            }
            .contentShape(Rectangle())
            .highPriorityGesture(editable ? paintGesture(colW: colW, width: geo.size.width) : nil)
            .gesture(!editable && selectionMenu != nil ? bandGesture(colW: colW, colX: colX, y: y) : nil)
            .onTapGesture(coordinateSpace: .local) { p in
                if !selectedKeys.isEmpty { selectedKeys = []; return }
                if !editable, let c = cell(at: p, colW: colW, width: geo.size.width) { onEmptyTap?(c) }
            }
        }
        .frame(height: head + 24 * hourH + 4)
        .environment(\.layoutDirection, .leftToRight)
    }

    /// Finder-like rectangle: the boxes it touches get selected (Shift or ⌘ keeps the earlier selection).
    private func bandGesture(colW: CGFloat, colX: @escaping (Int) -> CGFloat, y: @escaping (Int) -> CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 4)
            .onChanged { g in
                if band == nil {
                    let m = NSEvent.modifierFlags
                    bandBase = m.contains(.shift) || m.contains(.command) ? selectedKeys : []
                }
                band = (g.startLocation, g.location)
                let r = CGRect(x: min(g.startLocation.x, g.location.x), y: min(g.startLocation.y, g.location.y),
                               width: abs(g.location.x - g.startLocation.x), height: abs(g.location.y - g.startLocation.y))
                var keys = bandBase
                for b in boxes where isSelectable(b) {
                    let w = (colW - 4) / CGFloat(b.slots)
                    let box = CGRect(x: colX(b.weekday - 1) + 2 + w * CGFloat(b.slots - 1 - b.slot), y: y(b.start), width: w, height: max(8, y(b.end) - y(b.start)))
                    if box.intersects(r) { keys.insert(b.key) }
                }
                if keys != selectedKeys { selectedKeys = keys }
            }
            .onEnded { _ in band = nil }
    }

    private func cell(at p: CGPoint, colW: CGFloat, width: CGFloat) -> WeekCell? {
        let fromStart = rtl ? width - ruler - p.x : p.x - ruler
        guard fromStart >= 0, p.y >= head else { return nil }
        let col = Int(fromStart / colW)
        let minute = Int((p.y - head) / hourH * 60) / step * step
        guard (0..<7).contains(col), (0..<1440).contains(minute) else { return nil }
        return WeekCell(weekday: col + 1, minute: minute)
    }

    private func paintGesture(colW: CGFloat, width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                var set = draft ?? cells
                if painting == nil, let c = cell(at: g.startLocation, colW: colW, width: width) { painting = !set.contains(c) }
                guard let paint = painting,
                      let a = cell(at: g.startLocation, colW: colW, width: width),
                      let b = cell(at: g.location, colW: colW, width: width) else { return }
                // Fill the rectangle between the start cell and the current cell (days × times).
                set = cells
                for day in min(a.weekday, b.weekday)...max(a.weekday, b.weekday) {
                    for m in stride(from: min(a.minute, b.minute), through: max(a.minute, b.minute), by: step) {
                        for q in stride(from: m, to: min(1440, m + step), by: 15) {
                            let c = WeekCell(weekday: day, minute: q)
                            if paint { set.insert(c) } else { set.remove(c) }
                        }
                    }
                }
                draft = set
            }
            .onEnded { _ in
                if let d = draft { onChange(d) }
                draft = nil; painting = nil
            }
    }
}

/// A lighter tint of a colour for text on its soft background (macOS 14-compatible).
func lighter(_ c: Color, by f: CGFloat = 0.35) -> Color {
    let n = NSColor(c).usingColorSpace(.sRGB) ?? .white
    return Color(red: n.redComponent + (1 - n.redComponent) * f, green: n.greenComponent + (1 - n.greenComponent) * f,
                 blue: n.blueComponent + (1 - n.blueComponent) * f, opacity: 1)
}
