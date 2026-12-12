import SwiftUI

/// Month view: months one under the other (scroll up and down, as in Apple's Calendar), each a grid
/// of days with today in a red circle and a dot per calendar that has events. Tap a day to open it.
struct MonthScroller: View {
    var selected: Date
    var todayTap: Int
    var pick: (Date) -> Void
    @Environment(CalendarStore.self) private var calendar
    private let base: Date = {
        let cal = Calendar.current
        return cal.date(from: cal.dateComponents([.year, .month], from: .now))!
    }()

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(0..<7, id: \.self) { i in
                    Text(verbatim: symbol(addDays(i, to: weekStart(of: .now))))
                        .font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity)
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 4)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 0) {
                        ForEach(-24...24, id: \.self) { m in
                            MonthGrid(month: Calendar.current.date(byAdding: .month, value: m, to: base)!, pick: pick).id(m)
                        }
                    }
                }
                .onAppear { proxy.scrollTo(offset(of: selected), anchor: .top) }
                .onChange(of: todayTap) { withAnimation { proxy.scrollTo(0, anchor: .top) } }
            }
        }
    }

    private func offset(of d: Date) -> Int {
        Calendar.current.dateComponents([.month], from: base, to: d).month ?? 0
    }

    private func symbol(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = AppLanguage.locale
        return f.veryShortWeekdaySymbols[Calendar.current.component(.weekday, from: d) - 1]
    }
}

struct MonthGrid: View {
    var month: Date
    var pick: (Date) -> Void
    @Environment(CalendarStore.self) private var calendar

    var body: some View {
        let _ = calendar.revision
        let cal = Calendar.current
        let n = cal.range(of: .day, in: .month, for: month)!.count
        let lead = cal.component(.weekday, from: month) - 1      // Sunday first
        let cells: [Date?] = Array(repeating: nil, count: lead) + (0..<n).map { Optional(addDays($0, to: month)) }
        let rows = stride(from: 0, to: cells.count, by: 7).map { Array(cells[$0..<min($0 + 7, cells.count)]) }
        let isThisMonth = cal.isDate(month, equalTo: .now, toGranularity: .month)
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(verbatim: CalFmt.fixed(month, cal.isDate(month, equalTo: .now, toGranularity: .year) ? "MMMM" : "MMMM y"))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(isThisMonth ? .red : .primary)
                Spacer()
            }
            .padding(.horizontal, 12).padding(.top, 14).padding(.bottom, 6)
            ForEach(rows.indices, id: \.self) { r in
                VStack(spacing: 0) {
                    Divider()
                    HStack(spacing: 0) {
                        ForEach(0..<7, id: \.self) { i in
                            if i < rows[r].count, let d = rows[r][i] { cell(d) } else { Color.clear.frame(maxWidth: .infinity, minHeight: 58) }
                        }
                    }
                }
            }
        }
    }

    private func cell(_ d: Date) -> some View {
        let events = calendar.events(on: d)
        var seen = Set<String>()
        let colors = events.filter { seen.insert($0.calendarID).inserted }.prefix(3).map(\.color)
        return Button { pick(d) } label: {
            VStack(spacing: 3) {
                DayNumber(day: d, selected: Calendar.current.isDateInToday(d), size: 30)
                HStack(spacing: 3) {
                    ForEach(Array(colors.enumerated()), id: \.offset) { _, c in Circle().fill(c).frame(width: 6, height: 6) }
                }
                .frame(height: 6)
                Spacer(minLength: 0)
            }
            .padding(.top, 4)
            .frame(maxWidth: .infinity, minHeight: 58)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
