import XCTest
@testable import Waqt

final class StatsTests: XCTestCase {
    var cal: Calendar = {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        c.firstWeekday = 7 // Saturday
        return c
    }()

    /// 2026-12-12 is a Saturday.
    func date(_ day: Int, _ h: Int, _ m: Int = 0, month: Int = 12) -> Date {
        cal.date(from: DateComponents(year: 2026, month: month, day: day, hour: h, minute: m))!
    }

    func ev(_ id: Int64, _ s: Date, _ e: Date, _ bundle: String = "a", title: String = "", url: String? = nil) -> ActivityEvent {
        ActivityEvent(id: id, start: s, end: e, bundleID: bundle, appName: bundle.uppercased(), title: title, url: url)
    }

    func testSlicesSplitAtHourAndDayBoundaries() {
        let e = ev(1, date(12, 9, 30), date(12, 11, 15))
        let h = Stats.slices(e, unit: .hour, calendar: cal)
        XCTAssertEqual(h.map(\.duration), [1800, 3600, 900])
        XCTAssertEqual(h.first?.bucket, date(12, 9))
        let overnight = ev(2, date(12, 23), date(13, 1))
        XCTAssertEqual(Stats.slices(overnight, unit: .day, calendar: cal).map(\.duration), [3600, 3600])
    }

    func testByHourAndWeekday() {
        let events = [ev(1, date(12, 9, 30), date(12, 10, 30)), ev(2, date(13, 23), date(14, 1))]
        let hours = Stats.byHour(events, calendar: cal)
        XCTAssertEqual(hours[9], 1800); XCTAssertEqual(hours[10], 1800)
        XCTAssertEqual(hours[23], 3600); XCTAssertEqual(hours[0], 3600)
        XCTAssertEqual(hours.reduce(0, +), 3 * 3600)
        let wd = Stats.byWeekday(events, calendar: cal)
        XCTAssertEqual(wd[7], 3600)  // Saturday 12th
        XCTAssertEqual(wd[1], 3600)  // Sunday 13th
        XCTAssertEqual(wd[2], 3600)  // Monday 14th
        XCTAssertEqual(Stats.orderedWeekdays(calendar: cal), [7, 1, 2, 3, 4, 5, 6])
    }

    func testDayCount() {
        XCTAssertEqual(Stats.dayCount(DateInterval(start: date(12, 0), end: date(13, 0)), calendar: cal), 1)
        XCTAssertEqual(Stats.dayCount(DateInterval(start: date(6, 0), end: date(13, 0)), calendar: cal), 7)
        XCTAssertEqual(Stats.dayCount(DateInterval(start: date(12, 0), end: date(12, 15)), calendar: cal), 1)
    }

    func testLongestSessionBridgesSmallGapsAndWindowChanges() {
        let events = [
            ev(1, date(12, 9), date(12, 9, 20), "a", title: "x"),
            ev(2, date(12, 9, 20), date(12, 9, 50), "a", title: "y"),    // window change, same app
            ev(3, date(12, 9, 50), date(12, 10), "b"),
            ev(4, date(12, 10), date(12, 10, 30), "a"),
            ev(5, date(12, 10, 35), date(12, 11), "a"),                 // 5-minute gap breaks it
        ]
        let s = Stats.longestSession(events)
        XCTAssertEqual(s?.bundleID, "a")
        XCTAssertEqual(s?.duration, 50 * 60)
        XCTAssertEqual(s?.start, date(12, 9))
        XCTAssertNil(Stats.longestSession([]))
    }

    func testPlannedCoverage() {
        let planned = [DateInterval(start: date(12, 9), end: date(12, 11)),
                       DateInterval(start: date(12, 10), end: date(12, 12))]   // overlaps → 9–12 = 3h
        let tracked = [ev(1, date(12, 8), date(12, 9, 30)), ev(2, date(12, 11), date(12, 13))] // 30m + 1h inside
        XCTAssertEqual(Stats.plannedCoverage(planned: planned, tracked: tracked)!, 0.5, accuracy: 1e-9)
        XCTAssertNil(Stats.plannedCoverage(planned: [], tracked: tracked))
        XCTAssertEqual(Stats.plannedCoverage(planned: planned, tracked: [])!, 0)
    }

    func testTopAppsFoldsTail() {
        let events = (0..<8).map { i in ev(Int64(i), date(12, 9), date(12, 9, 10 + i), "app\(i)") }
        let top = Stats.topApps(events, top: 6)
        XCTAssertEqual(top.count, 7)
        XCTAssertEqual(top.first?.key, "app7")
        XCTAssertEqual(top.last?.key, Stats.otherLabel)
        XCTAssertEqual(top.last?.duration, TimeInterval((10 + 11) * 60))
        XCTAssertEqual(top.reduce(0) { $0 + $1.duration }, Stats.total(events))
    }

    func testTopSitesOnlyDomains() {
        let events = [ev(1, date(12, 9), date(12, 10), "br", url: "https://www.youtube.com/watch"),
                      ev(2, date(12, 10), date(12, 10, 30), "br", url: "https://github.com/x"),
                      ev(3, date(12, 11), date(12, 12), "xcode")]
        let s = Stats.topSites(events, top: 8)
        XCTAssertEqual(s.map(\.key), ["youtube.com", "github.com"])
    }

    func testPerAppBarsPerDay() {
        let events = (0..<8).map { i in ev(Int64(i), date(12, 9), date(12, 9, 10 + i), "app\(i)") }
            + [ev(99, date(13, 23), date(14, 1), "app7")]
        let bars = Stats.perApp(events, unit: .day, top: 6, calendar: cal)
        XCTAssertEqual(Set(bars.map(\.bucket)), [date(12, 0), date(13, 0), date(14, 0)])
        XCTAssertEqual(bars.reduce(0) { $0 + $1.duration }, Stats.total(events))
        XCTAssertTrue(bars.contains { $0.key == Stats.otherLabel && $0.bucket == date(12, 0) })
        XCTAssertEqual(bars.first { $0.key == "app7" && $0.bucket == date(14, 0) }?.duration, 3600)
    }

    // MARK: Date ranges

    func testPresetsAndShift() {
        let now = date(12, 15)  // Saturday
        XCTAssertEqual(DateRangePreset.today.range(now: now, calendar: cal), DateInterval(start: date(12, 0), end: date(13, 0)))
        XCTAssertEqual(DateRangePreset.yesterday.range(now: now, calendar: cal).start, date(11, 0))
        XCTAssertEqual(DateRangePreset.thisWeek.range(now: now, calendar: cal), DateInterval(start: date(12, 0), end: date(19, 0)))
        XCTAssertEqual(DateRangePreset.lastWeek.range(now: now, calendar: cal), DateInterval(start: date(5, 0), end: date(12, 0)))
        XCTAssertEqual(DateRangePreset.last7.range(now: now, calendar: cal), DateInterval(start: date(6, 0), end: date(13, 0)))
        XCTAssertEqual(DateRangePreset.last30.range(now: now, calendar: cal).duration, 30 * 86_400)
        let month = DateRangePreset.thisMonth.range(now: now, calendar: cal)
        XCTAssertEqual(month.start, date(1, 0))
        XCTAssertEqual(month.shifted(-1, calendar: cal), DateInterval(start: date(1, 0, month: 11), end: date(1, 0)))
        let week = DateRangePreset.last7.range(now: now, calendar: cal)
        XCTAssertEqual(week.shifted(-1, calendar: cal), DateInterval(start: date(29, 0, month: 11), end: date(6, 0)))
        XCTAssertEqual(DateRangePreset.title(for: week, now: now, calendar: cal), "آخر 7 أيام")
    }

    // MARK: Reports

    func testReportTimesheetGroupsByDayThenApp() {
        let events = [ev(1, date(12, 9), date(12, 10), "a"),
                      ev(2, date(12, 10), date(12, 10, 2), "b"),       // short → folded
                      ev(3, date(12, 23), date(13, 1), "a")]            // crosses midnight
        let nodes = Report.build(events, group: .day, then: .app, includeShort: false, calendar: cal)
        XCTAssertEqual(nodes.count, 2)
        XCTAssertEqual(nodes[0].duration, 2 * 3600 + 120)
        XCTAssertEqual(nodes[0].children?.map(\.title), ["A", Report.shortLabel])
        XCTAssertEqual(nodes[1].duration, 3600)
        XCTAssertEqual(Report.total(nodes), Stats.total(events))

        let all = Report.build(events, group: .day, then: .app, includeShort: true, calendar: cal)
        XCTAssertEqual(all[0].children?.map(\.title), ["A", "B"])
    }

    func testReportPerAppThenItem() {
        let events = [ev(1, date(12, 9), date(12, 10), "br", url: "https://youtube.com/a"),
                      ev(2, date(12, 10), date(12, 10, 30), "br", title: "Docs"),
                      ev(3, date(12, 11), date(12, 13), "xcode", title: "Waqt")]
        let nodes = Report.build(events, group: .app, then: .item, includeShort: true, calendar: cal)
        XCTAssertEqual(nodes.map(\.title), ["XCODE", "BR"])
        XCTAssertEqual(nodes[1].children?.map(\.title), ["youtube.com", "Docs"])
        XCTAssertEqual(nodes[1].start, date(12, 9)); XCTAssertEqual(nodes[1].end, date(12, 10, 30))
    }

    func testRawMergesConsecutiveAndDropsUnderAMinute() {
        let events = [ev(1, date(12, 9), date(12, 9, 5), "a", title: "x"),
                      ev(2, date(12, 9, 5), date(12, 9, 10), "a", title: "x"),
                      ev(3, date(12, 9, 10), date(12, 9, 10), "b"),
                      ev(4, date(12, 9, 10), date(12, 9, 20), "b", title: "y")]
        let rows = Report.raw(events, includeShort: false)
        XCTAssertEqual(rows.count, 2)
        XCTAssertEqual(rows[0].duration, 600)
        XCTAssertEqual(rows[0].end, date(12, 9, 10))
    }

    func testCSVEscapingAndHTML() {
        XCTAssertEqual(Report.csvField("a,b"), "\"a,b\"")
        XCTAssertEqual(Report.csvField("say \"hi\""), "\"say \"\"hi\"\"\"")
        XCTAssertEqual(Report.csvField("plain"), "plain")
        let nodes = Report.build([ev(1, date(12, 9), date(12, 10, 30), "a", title: "T, 1")], group: .app, then: .item,
                                 includeShort: true, calendar: cal)
        let csv = Report.csv(nodes, timespans: false)
        XCTAssertTrue(csv.hasPrefix("\u{FEFF}المجموعة,الفرعي"))
        XCTAssertTrue(csv.contains("A,\"T, 1\",90.0,1س 30د"))
        let html = Report.html(nodes, title: "تقرير <x>", timespans: true)
        XCTAssertTrue(html.contains("dir=\"\(AppLanguage.isRightToLeft ? "rtl" : "ltr")\""))
        XCTAssertTrue(html.contains("تقرير &lt;x&gt;"))
    }
}
