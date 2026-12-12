import XCTest
@testable import Waqt

/// Sub-tasks (TaskItem.parentID): store operations, delete behaviour, tree rows, sync and old files.
final class SubtaskTests: XCTestCase {
    var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("waqt-subtasks-\(UUID().uuidString)")
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    func store() -> TaskStore {
        let s = TaskStore(folder: folder)
        s.tasks = []
        return s
    }

    func testAddSubtaskInheritsProjectAndKeepsOrder() {
        let s = store()
        let p = s.add(title: "Parent")
        s.update(p) { $0.project = "Work" }
        let a = s.addSubtask(to: p, title: "A")!, b = s.addSubtask(to: p, title: "B")!
        XCTAssertEqual(s.subtasks(of: p).map(\.title), ["A", "B"])
        XCTAssertEqual(s.tasks.first { $0.id == a }?.project, "Work")
        XCTAssertEqual(s.tasks.first { $0.id == b }?.parentID, p)
        s.moveSubtask(b, to: 0)
        XCTAssertEqual(s.subtasks(of: p).map(\.title), ["B", "A"])
    }

    func testNoCycles() {
        let s = store()
        let a = s.add(title: "A")
        let b = s.addSubtask(to: a, title: "B")!
        let c = s.addSubtask(to: b, title: "C")!
        XCTAssertFalse(s.setParent(a, to: c), "a task cannot go under its own sub-task")
        XCTAssertFalse(s.setParent(a, to: a))
        XCTAssertNil(s.tasks.first { $0.id == a }?.parentID)
        XCTAssertTrue(s.setParent(c, to: a))
        XCTAssertEqual(Set(s.subtasks(of: a).map(\.title)), ["B", "C"])
        XCTAssertTrue(s.setParent(c, to: nil))
        XCTAssertNil(s.tasks.first { $0.id == c }?.parentID)
    }

    func testLoopFromSyncShowsTasksAtTopLevel() {
        var a = TaskItem(title: "A"), b = TaskItem(title: "B")
        a.parentID = b.id; b.parentID = a.id
        let h = TaskHierarchy([a, b])
        XCTAssertTrue(h.ancestors(of: a.id).count <= 1)
        let rows = TaskViewConfig(name: "x").tree([a, b], search: "", expanded: [])
        XCTAssertFalse(rows.isEmpty, "a loop must never hide both tasks")
    }

    func testDeleteKeepsOrDeletesSubtasks() {
        let s = store()
        let p = s.add(title: "P")
        let a = s.addSubtask(to: p, title: "A")!
        _ = s.addSubtask(to: a, title: "A1")
        s.delete(p)
        XCTAssertEqual(Set(s.tasks.map(\.title)), ["A", "A1"])
        XCTAssertNil(s.tasks.first { $0.id == a }?.parentID, "kept sub-tasks become top-level")

        let q = s.add(title: "Q")
        let b = s.addSubtask(to: q, title: "B")!
        _ = s.addSubtask(to: b, title: "B1")
        s.delete(q, withSubtasks: true)
        XCTAssertEqual(Set(s.tasks.map(\.title)), ["A", "A1"])
        XCTAssertTrue(s.deletedIDs.contains(b))
    }

    func testAllSubtasksDoneHint() {
        let s = store()
        let p = s.add(title: "P")
        let a = s.addSubtask(to: p, title: "A")!, b = s.addSubtask(to: p, title: "B")!
        XCTAssertFalse(s.allSubtasksDone(p))
        s.update(a) { $0.status = .done }; s.update(b) { $0.status = .done }
        XCTAssertTrue(s.allSubtasksDone(p))
        XCTAssertEqual(s.tasks.first { $0.id == p }?.status, .notStarted, "the parent is never changed automatically")
        s.update(p) { $0.status = .done }
        XCTAssertFalse(s.allSubtasksDone(p))
    }

    func testConvertChecklistLine() {
        let s = store()
        let p = s.add(title: "P")
        let line = TaskBlock(kind: .check, text: "Write script", checked: true)
        s.update(p) { $0.blocks = [line] }
        let id = s.convertBlockToSubtask(p, block: line.id)!
        let k = s.tasks.first { $0.id == id }!
        XCTAssertEqual(k.title, "Write script"); XCTAssertEqual(k.status, .done); XCTAssertEqual(k.parentID, p)
        XCTAssertTrue(s.tasks.first { $0.id == p }!.blocks.isEmpty)
    }

    func testTreeShowsMatchingSubtaskUnderDimmedParent() {
        var p = TaskItem(title: "Parent"); p.createdAt = Date(timeIntervalSince1970: 1)
        var a = TaskItem(title: "Alpha"); a.parentID = p.id
        var b = TaskItem(title: "Beta"); b.parentID = p.id
        let other = TaskItem(title: "Other")
        let cfg = TaskViewConfig(name: "x")
        // Collapsed by default.
        XCTAssertEqual(cfg.tree([p, a, b, other], search: "", expanded: []).map(\.task.title).sorted(), ["Other", "Parent"])
        let open = cfg.tree([p, a, b, other], search: "", expanded: [p.id])
        XCTAssertEqual(open.filter { $0.depth == 1 }.count, 2)
        XCTAssertEqual(open.first { $0.id == p.id }?.childCount, 2)
        // Search finds the sub-task and shows it under its parent, which is dimmed.
        let found = cfg.tree([p, a, b, other], search: "Beta", expanded: [])
        XCTAssertEqual(found.map(\.task.title), ["Parent", "Beta"])
        XCTAssertEqual(found.map(\.dimmed), [true, false])
        XCTAssertEqual(found.map(\.depth), [0, 1])
    }

    func testSortAppliesInsideEachLevel() {
        let p = TaskItem(title: "P")
        var b = TaskItem(title: "b"); b.parentID = p.id
        var a = TaskItem(title: "a"); a.parentID = p.id
        var cfg = TaskViewConfig(name: "x"); cfg.sort = .title; cfg.ascending = true
        XCTAssertEqual(cfg.tree([p, b, a], search: "", expanded: [p.id]).map(\.task.title), ["P", "a", "b"])
        cfg.ascending = false
        XCTAssertEqual(cfg.tree([p, b, a], search: "", expanded: [p.id]).map(\.task.title), ["P", "b", "a"])
    }

    func testSyncMergeKeepsParentID() {
        let p = TaskItem(title: "P")
        let k = TaskItem(title: "K")
        var nested = k; nested.parentID = p.id; nested.order = 0; nested.updatedAt = Date()
        // Nested on the iPhone, unchanged here → the folder's parentID wins.
        let out = SyncMerge.mergeTasks(local: .init(tasks: [p, k], projects: [], views: []), localDate: Date(timeIntervalSince1970: 1),
                                       remote: .init(tasks: [p, nested], projects: [], views: []), remoteDate: Date(),
                                       base: SyncMerge.base(of: [p, k]), deletedHere: [])
        XCTAssertEqual(out.tasks.first { $0.id == k.id }?.parentID, p.id)
        // And it survives a JSON round trip.
        let data = TaskStore.encode(out)!
        let back = try! JSONDecoder().decode(TaskStore.File.self, from: data)
        XCTAssertEqual(back.tasks.first { $0.id == k.id }?.parentID, p.id)
        XCTAssertEqual(back.tasks.first { $0.id == k.id }?.order, 0)
    }

    func testOldJSONWithoutParentStillDecodes() throws {
        let json = """
        {"tasks":[{"id":"6F1C2C4E-1111-4A4A-9C9C-000000000001","title":"Old","status":"notStarted","dueHasTime":false,
        "blocks":[],"createdAt":700000000}],"projects":["Work"],"views":[]}
        """
        let f = try JSONDecoder().decode(TaskStore.File.self, from: Data(json.utf8))
        XCTAssertEqual(f.tasks.first?.title, "Old")
        XCTAssertNil(f.tasks.first?.parentID)
        XCTAssertNil(f.tasks.first?.order)
    }

    func testNotionCSVLinksSubItems() {
        let s = store()
        let csv = """
        Task name,Status,Parent item,Sub-items
        Launch,In progress,,"Write copy (https://www.notion.so/Write-copy-0123456789abcdef0123456789abcdef?pvs=21), Record (https://www.notion.so/Record-abcdefabcdefabcdefabcdefabcdefab?pvs=21)"
        Write copy,Done,Launch (https://www.notion.so/Launch-11112222333344445555666677778888?pvs=21),
        Record,Not started,Launch (https://www.notion.so/Launch-11112222333344445555666677778888?pvs=21),
        Alone,Not started,,
        """
        XCTAssertEqual(s.importNotionCSV(csv), 4)
        let launch = s.tasks.first { $0.title == "Launch" }!
        XCTAssertEqual(s.subtasks(of: launch.id).map(\.title), ["Write copy", "Record"])
        XCTAssertNil(s.tasks.first { $0.title == "Alone" }?.parentID)
        XCTAssertEqual(CSV.relationTitles("A, B"), ["A", "B"])
    }
}
