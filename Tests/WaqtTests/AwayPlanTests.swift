import XCTest
@testable import Waqt

final class AwayPlanTests: XCTestCase {
    let t0 = Date(timeIntervalSince1970: 1_700_000_000)   // a whole minute
    func at(_ m: Double) -> Date { t0.addingTimeInterval(m * 60) }
    func plan(_ minutes: Double, _ names: [String]) -> AwayPlan {
        var p = AwayPlan(period: AwayPeriod(start: t0, end: at(minutes)))
        for n in names { p.add(n) }
        return p
    }

    func assertContiguous(_ p: AwayPlan, file: StaticString = #filePath, line: UInt = #line) {
        guard let f = p.items.first, let l = p.items.last else { return }
        XCTAssertGreaterThanOrEqual(f.start, p.period.start, file: file, line: line)
        XCTAssertLessThanOrEqual(l.end, p.period.end, file: file, line: line)
        for (a, b) in zip(p.items, p.items.dropFirst()) { XCTAssertEqual(a.end, b.start, file: file, line: line) }
        for it in p.items { XCTAssertGreaterThanOrEqual(it.duration, AwayPlan.minLength, file: file, line: line) }
    }

    func testEvenSplitInSelectionOrder() {
        let p = plan(45, ["صلاة العصر", "استراحة", "طعام"])
        XCTAssertEqual(p.items.map(\.name), ["صلاة العصر", "استراحة", "طعام"])
        XCTAssertEqual(p.items.map(\.start), [at(0), at(15), at(30)])
        XCTAssertEqual(p.items.map(\.end), [at(15), at(30), at(45)])
        assertContiguous(p)
    }

    func testUnevenSplitRoundsToMinutesAndCoversThePeriod() {
        let p = plan(50, ["a", "b", "c"])
        XCTAssertEqual(p.items.map(\.end), [at(17), at(33), at(50)])
        assertContiguous(p)
    }

    func testToggleRemovesAndResplits() {
        var p = plan(40, ["a", "b"])
        p.toggle("c")
        XCTAssertEqual(p.items.count, 3)
        p.toggle("a")
        XCTAssertEqual(p.items.map(\.name), ["b", "c"])
        XCTAssertEqual(p.items.map(\.end), [at(20), at(40)])
        p.add("b")   // already there: nothing changes
        XCTAssertEqual(p.items.count, 2)
    }

    func testAdjustKeepsRowsContiguousAndInside() {
        var p = plan(45, ["a", "b", "c"])
        p.adjust(0, by: 300)                       // a +5 → b starts later
        XCTAssertEqual(p.items[0].end, at(20)); XCTAssertEqual(p.items[1].start, at(20))
        assertContiguous(p)
        p.adjust(2, by: 300)                       // last row grows backwards, taking from b
        XCTAssertEqual(p.items[2].start, at(25)); XCTAssertEqual(p.items[2].end, at(45))
        assertContiguous(p)
        for _ in 0..<20 { p.adjust(0, by: 300) }   // can't swallow b: b keeps its minimum
        XCTAssertEqual(p.items[1].duration, AwayPlan.minLength)
        assertContiguous(p)
        p.setEnd(2, to: at(90))                    // never past the period
        XCTAssertEqual(p.items[2].end, at(45))
        p.setStart(0, to: at(-30))                 // never before it
        XCTAssertEqual(p.items[0].start, at(0))
        p.setStart(0, to: at(5))                   // the first row may start later (unlogged time before it)
        XCTAssertEqual(p.items[0].start, at(5))
        p.setEnd(2, to: at(40))
        XCTAssertEqual(p.items[2].end, at(40))
        assertContiguous(p)
    }

    func testEntriesOnePerRowWithNotes() {
        var p = plan(30, ["صلاة المغرب", "طعام"])
        p.setNote("  مع العائلة ", for: p.items[1].id)
        let e = p.entries(sharedNote: "يوم الجمعة", fallbackName: "بعيد عن الجهاز")
        XCTAssertEqual(e, [
            AwayPlan.Entry(name: "صلاة المغرب", start: at(0), end: at(15), note: "يوم الجمعة"),
            AwayPlan.Entry(name: "طعام", start: at(15), end: at(30), note: "مع العائلة · يوم الجمعة"),
        ])
        XCTAssertEqual(p.entries(sharedNote: "", fallbackName: "x")[0].note, "")
    }

    func testNothingSelectedSavesTheWholePeriod() {
        let p = plan(20, [])
        XCTAssertEqual(p.entries(sharedNote: "ن", fallbackName: "بعيد عن الجهاز"),
                       [AwayPlan.Entry(name: "بعيد عن الجهاز", start: at(0), end: at(20), note: "ن")])
    }

    /// Entries saved by older versions have «أُضيف يدويًا» (or its translation) as the title: no note.
    @MainActor func testOldManualEntriesStillReadWithoutANote() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("waqt-away-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: url) }
        let db = try ActivityDB(url: url)
        let m = ActivityLabels.manualBundle
        _ = try db.insert(ActivityEvent(id: 0, start: at(0), end: at(10), bundleID: m, appName: "صلاة الظهر", title: "أُضيف يدويًا", url: nil))
        _ = try db.insert(ActivityEvent(id: 0, start: at(10), end: at(20), bundleID: m, appName: "Lunch", title: "Added manually", url: nil))
        _ = try db.insert(ActivityEvent(id: 0, start: at(20), end: at(30), bundleID: m, appName: "طعام", title: "مع العائلة", url: nil))
        _ = try db.insert(ActivityEvent(id: 0, start: at(30), end: at(40), bundleID: m, appName: "استراحة", title: "", url: nil))
        let evs = try db.events(from: at(-1), to: at(60))
        XCTAssertEqual(evs.map(\.manualNote), [nil, nil, "مع العائلة", nil])
        XCTAssertEqual(evs.map { TimelineBand.awayKind($0.appName) }, [.prayer, .food, .food, .rest])
        // The activity list shows one line per activity, with the note when there is one.
        let kids = ActivitySummary.unified(evs).first { $0.bundleID == m }?.children?.map(\.title).sorted()
        XCTAssertEqual(kids, ["Lunch", "استراحة", "صلاة الظهر", "طعام · مع العائلة"].sorted())
        // A non-manual event never has a note.
        XCTAssertNil(ActivityEvent(id: 0, start: at(0), end: at(1), bundleID: "x", appName: "x", title: "Doc", url: nil).manualNote)
    }
}
