import XCTest
@testable import Waqt

/// The Mac side of the iPhone sync (ios/SYNC.md): three-way merge of tasks.json / sessions.json.
final class SyncTests: XCTestCase {
    let t0 = Date(timeIntervalSinceReferenceDate: 800_000_000)
    let local = Date(timeIntervalSinceReferenceDate: 800_000_100)
    let remote = Date(timeIntervalSinceReferenceDate: 800_000_200)

    func task(_ title: String, id: UUID = UUID(), updated: Date? = nil) -> TaskItem {
        var t = TaskItem(title: title, createdAt: t0)
        t.id = id; t.updatedAt = updated
        return t
    }

    func merge(_ l: [TaskItem], _ r: [TaskItem], base: [TaskItem], deleted: Set<UUID> = [],
               localDate: Date? = nil, remoteDate: Date? = nil) -> [TaskItem] {
        SyncMerge.merge(local: l, localFileDate: localDate ?? local, remote: r, remoteFileDate: remoteDate ?? remote,
                        base: SyncMerge.base(of: base), deletedHere: deleted)
    }

    func testSameContentIsKept() {
        let a = task("A")
        XCTAssertEqual(merge([a], [a], base: [a]), [a])
    }

    func testEditOnTheMacWins() {
        let a = task("A")
        var mine = a; mine.title = "A (Mac)"; mine.updatedAt = t0
        // The folder copy is older by time but unchanged since the base, so the Mac's edit wins.
        XCTAssertEqual(merge([mine], [a], base: [a], localDate: t0, remoteDate: remote).map(\.title), ["A (Mac)"])
    }

    func testEditOnTheIPhoneWins() {
        let a = task("A")
        var theirs = a; theirs.title = "A (iPhone)"; theirs.updatedAt = t0
        XCTAssertEqual(merge([a], [theirs], base: [a], localDate: remote, remoteDate: t0).map(\.title), ["A (iPhone)"])
    }

    func testBothEditedNewerUpdatedAtWins() {
        let a = task("A")
        var mine = a; mine.title = "Mac"; mine.updatedAt = Date(timeIntervalSinceReferenceDate: 800_000_500)
        var theirs = a; theirs.title = "iPhone"; theirs.updatedAt = Date(timeIntervalSinceReferenceDate: 800_000_400)
        XCTAssertEqual(merge([mine], [theirs], base: [a]).map(\.title), ["Mac"])
        theirs.updatedAt = Date(timeIntervalSinceReferenceDate: 800_000_600)
        XCTAssertEqual(merge([mine], [theirs], base: [a]).map(\.title), ["iPhone"])
    }

    func testBothEditedWithoutUpdatedAtUsesFileTimes() {
        let a = task("A")
        var mine = a; mine.title = "Mac"
        var theirs = a; theirs.title = "iPhone"
        XCTAssertEqual(merge([mine], [theirs], base: [a], localDate: local, remoteDate: remote).map(\.title), ["iPhone"])
        XCTAssertEqual(merge([mine], [theirs], base: [a], localDate: remote, remoteDate: local).map(\.title), ["Mac"])
    }

    func testDeletedOnTheIPhoneIsDroppedHere() {
        let a = task("A"), b = task("B")
        XCTAssertEqual(merge([a, b], [b], base: [a, b]).map(\.title), ["B"])
    }

    func testEditHereBeatsDeleteOnTheIPhone() {
        let a = task("A")
        var mine = a; mine.title = "A edited"
        XCTAssertEqual(merge([mine], [], base: [a]).map(\.title), ["A edited"])
    }

    func testDeletedOnTheMacStaysDeleted() {
        let a = task("A"), b = task("B")
        // In the base and unchanged in the folder → we deleted it.
        XCTAssertEqual(merge([b], [a, b], base: [a, b]).map(\.title), ["B"])
        // Explicit tombstone, even with no base (first sync with a new folder).
        XCTAssertEqual(merge([b], [a, b], base: [], deleted: [a.id]).map(\.title), ["B"])
    }

    func testEditOnTheIPhoneBeatsDeleteOnTheMac() {
        let a = task("A")
        var theirs = a; theirs.title = "A edited on iPhone"
        XCTAssertEqual(merge([], [theirs], base: [a]).map(\.title), ["A edited on iPhone"])
    }

    func testNewOnEachSideIsAdded() {
        let mine = task("new on Mac"), theirs = task("new on iPhone"), shared = task("shared")
        let out = merge([shared, mine], [shared, theirs], base: [shared])
        XCTAssertEqual(Set(out.map(\.title)), ["shared", "new on Mac", "new on iPhone"])
    }

    func testFingerprintIgnoresUpdatedAt() {
        let a = task("A")
        var b = a; b.updatedAt = Date()
        XCTAssertEqual(SyncMerge.contentFingerprint(a), SyncMerge.contentFingerprint(b))
        // Same content, one side has updatedAt: the copy with updatedAt is kept.
        XCTAssertEqual(merge([a], [b], base: [a]).first?.updatedAt, b.updatedAt)
    }

    func testTaskFileProjectsAndViews() {
        let l = TaskStore.File(tasks: [], projects: ["Work", "Mac only"], views: [TaskViewConfig(name: "Mac view")])
        let r = TaskStore.File(tasks: [], projects: ["Work", "iPhone only"], views: [TaskViewConfig(name: "iPhone view")])
        let out = SyncMerge.mergeTasks(local: l, localDate: local, remote: r, remoteDate: remote, base: [:], deletedHere: [])
        XCTAssertEqual(out.views.map(\.name), ["iPhone view"])                       // folder changed last
        XCTAssertEqual(Set(out.projects), ["Work", "Mac only", "iPhone only"])      // no project lost
        let out2 = SyncMerge.mergeTasks(local: l, localDate: remote, remote: r, remoteDate: local, base: [:], deletedHere: [])
        XCTAssertEqual(out2.views.map(\.name), ["Mac view"])
    }

    func testSessionsMergeAndSort() {
        var s1 = FocusSession(title: "early", start: t0, plannedEnd: t0.addingTimeInterval(1500))
        let s2 = FocusSession(title: "late", start: t0.addingTimeInterval(3600), plannedEnd: t0.addingTimeInterval(5000))
        let base = SyncMerge.base(of: [s1])
        var reviewed = s1; reviewed.rating = 5; reviewed.updatedAt = t0
        let out = SyncMerge.mergeSessions(local: [s2, s1], localDate: local, remote: [reviewed], remoteDate: remote, base: base, deletedHere: [])
        XCTAssertEqual(out.map(\.title), ["early", "late"])
        XCTAssertEqual(out.first?.rating, 5) // reviewed on the iPhone
        s1.note = "x"
        XCTAssertEqual(SyncMerge.mergeSessions(local: [s1], localDate: local, remote: [], remoteDate: remote, base: base, deletedHere: []).count, 1)
    }

    func testOldFilesWithoutUpdatedAtStillDecode() throws {
        let json = #"[{"id":"7C9E6679-7425-40DE-944B-E07FC1F90AE7","title":"x","start":0,"plannedEnd":60,"workApps":[],"workSites":[],"keywords":[],"blockDistractions":true,"note":""}]"#
        let s = try JSONDecoder().decode([FocusSession].self, from: Data(json.utf8))
        XCTAssertNil(s.first?.updatedAt)
    }

    func testSummaryFields() throws {
        let ev = ActivityEvent(id: 0, start: t0, end: t0.addingTimeInterval(600), bundleID: "com.apple.Safari", appName: "Safari", title: "", url: "https://www.youtube.com/watch")
        let s = SyncSummary.make(events: [ev], day: t0, device: "Mac")
        XCTAssertEqual(s.total, 600)
        XCTAssertEqual(s.apps.first?.bundleID, "com.apple.Safari")
        XCTAssertEqual(s.sites.first?.domain, "youtube.com")
        let obj = try JSONSerialization.jsonObject(with: JSONEncoder().encode(s)) as? [String: Any]
        XCTAssertEqual(obj?["version"] as? Int, 1)
        XCTAssertNotNil(obj?["generatedAt"] as? Double)
    }

    /// Placeholder files are reported as pending, never overwritten.
    func testICloudPlaceholderIsPending() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let sync = SyncFolder()
        if case .missing = try sync.read(dir, "tasks.json", acceptStale: false) {} else { XCTFail("expected missing") }
        try Data().write(to: dir.appendingPathComponent(".tasks.json.icloud"))
        if case .pending = try sync.read(dir, "tasks.json", acceptStale: false) {} else { XCTFail("expected pending") }
        try sync.write(dir, "sessions.json", Data("[]".utf8))
        if case let .file(d, _) = try sync.read(dir, "sessions.json", acceptStale: false) { XCTAssertEqual(d, Data("[]".utf8)) } else { XCTFail("expected file") }
    }
}
