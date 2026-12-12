import Foundation
import Observation
import SwiftUI

/// Notion-style task database («مهام»), kept in tasks.json.
///
/// iPhone copy of Sources/Waqt/Tasks/TaskModels.swift. Same file format (TaskStore.File), plus:
/// - `TaskItem.updatedAt` (optional, ignored by the Mac's decoder) so sync can pick the newest
///   version of each task;
/// - deletions are remembered (`deletedIDs`) so a task deleted here is not brought back by sync.
/// Keep the types below in step with the Mac file.
enum TaskStatus: String, Codable, CaseIterable, Identifiable {
    case notStarted, inProgress, postponed, done
    var id: String { rawValue }
    var title: String {
        switch self {
        case .notStarted: "Not started"
        case .inProgress: "In progress"
        case .postponed: "مؤجل"
        case .done: "Done"
        }
    }
    /// Same colours as the Notion database: grey, blue, red, green.
    var color: Color {
        switch self {
        case .notStarted: .gray
        case .inProgress: .blue
        case .postponed: .red
        case .done: .green
        }
    }
    var isOpen: Bool { self != .done }
}

struct TaskBlock: Codable, Hashable, Identifiable {
    enum Kind: String, Codable { case text, check }
    var id = UUID()
    var kind: Kind
    var text: String = ""
    var checked = false
}

struct TaskItem: Codable, Hashable, Identifiable {
    var id = UUID()
    var title: String
    var status: TaskStatus = .notStarted
    var due: Date? = nil
    var dueHasTime = false
    var project: String? = nil
    var blocks: [TaskBlock] = []
    var createdAt = Date()
    var completedAt: Date? = nil
    /// When this task last changed (iPhone addition, for sync; optional so Mac files still decode).
    var updatedAt: Date? = nil
    /// The calendar event this task is planned in.
    var eventID: String? = nil
    /// The task this one is a sub-task of (like Notion's Sub-items). Optional so older files still decode.
    var parentID: UUID? = nil
    /// Position among its parent's sub-tasks (drag to reorder in the side peek).
    var order: Double? = nil


    var checklistProgress: (done: Int, total: Int)? {
        let checks = blocks.filter { $0.kind == .check && !$0.text.isEmpty }
        return checks.isEmpty ? nil : (checks.filter(\.checked).count, checks.count)
    }
}

/// A saved view, like a Notion database view tab.
struct TaskViewConfig: Codable, Hashable, Identifiable {
    enum Layout: String, Codable, CaseIterable { case list, table, board }
    enum DueFilter: String, Codable, CaseIterable { case any, today, week, overdue, none }
    enum SortKey: String, Codable, CaseIterable { case created, due, title, status }

    var id = UUID()
    var name: String
    var layout: Layout = .list
    var statuses: Set<TaskStatus> = Set(TaskStatus.allCases)
    var project: String? = nil
    var due: DueFilter = .any
    var sort: SortKey = .created
    var ascending = false

    func apply(_ tasks: [TaskItem], search: String, now: Date = Date()) -> [TaskItem] {
        var out = filter(tasks, search: search, now: now)
        out.sort(by: inOrder)
        return out
    }

    /// Sort order of this view (used inside each level of the tree too).
    func inOrder(_ a: TaskItem, _ b: TaskItem) -> Bool {
        let r: Bool
        switch sort {
        case .created: r = a.createdAt < b.createdAt
        case .due: r = (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
        case .title: r = a.title.localizedStandardCompare(b.title) == .orderedAscending
        case .status: r = TaskStatus.allCases.firstIndex(of: a.status)! < TaskStatus.allCases.firstIndex(of: b.status)!
        }
        return ascending ? r : !r
    }

    /// Tasks that match the filters and the search themselves (no sorting).
    func filter(_ tasks: [TaskItem], search: String, now: Date = Date()) -> [TaskItem] {
        let cal = Calendar.current
        var out = tasks.filter { statuses.contains($0.status) }
        if let p = project { out = out.filter { $0.project == p } }
        switch due {
        case .any: break
        case .today: out = out.filter { $0.due.map { cal.isDateInToday($0) } ?? false }
        case .week: out = out.filter { $0.due.map { cal.isDate($0, equalTo: now, toGranularity: .weekOfYear) } ?? false }
        case .overdue: out = out.filter { t in t.status.isOpen && (t.due.map { $0 < cal.startOfDay(for: now) } ?? false) }
        case .none: out = out.filter { $0.due == nil }
        }
        let q = search.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { out = out.filter { $0.title.localizedCaseInsensitiveContains(q) || $0.blocks.contains { $0.text.localizedCaseInsensitiveContains(q) } } }
        return out
    }

    /// Rows for the list and table: sub-tasks indented under their parent, sorted inside each level.
    /// A sub-task that matches is shown under its parent; a parent shown only for its sub-tasks is `dimmed`.
    /// `expanded` holds the parents the user opened; parents of matches that are not shown otherwise open too.
    func tree(_ tasks: [TaskItem], search: String, expanded: Set<UUID>, now: Date = Date()) -> [TaskTreeRow] {
        let h = TaskHierarchy(tasks)
        let matched = Set(filter(tasks, search: search, now: now).map(\.id))
        var visible = matched
        for id in matched { visible.formUnion(h.ancestors(of: id)) }
        let searching = !search.trimmingCharacters(in: .whitespaces).isEmpty
        var out: [TaskTreeRow] = []
        func walk(_ items: [TaskItem], depth: Int) {
            for t in items.sorted(by: inOrder) {
                let kids = h.children(of: t.id).filter { visible.contains($0.id) }
                let all = h.children(of: t.id)
                let dimmed = !matched.contains(t.id)
                let open = !kids.isEmpty && (expanded.contains(t.id) || dimmed || searching)
                out.append(TaskTreeRow(task: t, depth: depth, dimmed: dimmed,
                                       childCount: all.count, doneCount: all.filter { $0.status == .done }.count,
                                       canExpand: !kids.isEmpty, expanded: open))
                if open { walk(kids, depth: depth + 1) }
            }
        }
        walk(tasks.filter { visible.contains($0.id) && h.parent(of: $0.id) == nil }, depth: 0)
        return out
    }
}

/// One row of the list/table tree.
struct TaskTreeRow: Identifiable, Hashable {
    var task: TaskItem
    var depth: Int
    /// Shown only because a sub-task matches the filter/search.
    var dimmed: Bool
    var childCount: Int
    var doneCount: Int
    /// Has sub-tasks shown by this view (the chevron).
    var canExpand: Bool
    var expanded: Bool
    var id: UUID { task.id }
    var hasChildren: Bool { childCount > 0 }
}

/// Parent/child links of a task list. A parent that no longer exists, or a loop (possible after a
/// sync between two devices), makes the task top-level, so nothing is ever hidden.
struct TaskHierarchy {
    private let byID: [UUID: TaskItem]
    private let kids: [UUID: [TaskItem]]
    private let effectiveParent: [UUID: UUID]

    init(_ tasks: [TaskItem]) {
        let byID = Dictionary(tasks.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        var parent: [UUID: UUID] = [:]
        for t in tasks {
            guard let p = t.parentID, byID[p] != nil, p != t.id else { continue }
            // Walk up; a loop back to this task means the link is ignored.
            var seen: Set<UUID> = [t.id], cur: UUID? = p, ok = true
            while let c = cur {
                if seen.contains(c) { ok = false; break }
                seen.insert(c)
                cur = byID[c]?.parentID.flatMap { byID[$0] != nil ? $0 : nil }
            }
            if ok { parent[t.id] = p }
        }
        var kids: [UUID: [TaskItem]] = [:]
        for t in tasks { if let p = parent[t.id] { kids[p, default: []].append(t) } }
        for (k, v) in kids {
            kids[k] = v.enumerated().sorted { a, b in
                let ao = a.element.order ?? Double(a.offset), bo = b.element.order ?? Double(b.offset)
                return ao != bo ? ao < bo : a.offset < b.offset
            }.map(\.element)
        }
        self.byID = byID; self.kids = kids; self.effectiveParent = parent
    }

    func parent(of id: UUID) -> UUID? { effectiveParent[id] }
    /// Direct sub-tasks, in their saved order.
    func children(of id: UUID) -> [TaskItem] { kids[id] ?? [] }
    func ancestors(of id: UUID) -> [UUID] {
        var out: [UUID] = [], cur = effectiveParent[id]
        while let c = cur, !out.contains(c) { out.append(c); cur = effectiveParent[c] }
        return out
    }
    func descendants(of id: UUID) -> [UUID] {
        var out: [UUID] = [], stack = [id]
        while let c = stack.popLast() { for k in children(of: c) where !out.contains(k.id) { out.append(k.id); stack.append(k.id) } }
        return out
    }
    func hasDescendant(of id: UUID, in set: Set<UUID>) -> Bool { descendants(of: id).contains { set.contains($0) } }
    func task(_ id: UUID) -> TaskItem? { byID[id] }
}

struct TaskTemplate: Identifiable {
    var id: String { name }
    var name: String
    var blocks: [TaskBlock]

    static var all: [TaskTemplate] { [
        TaskTemplate(name: String(localized: "الدراسة"), blocks: [.init(kind: .text, text: String(localized: "الدرس")),
                                                                 .init(kind: .check), .init(kind: .check), .init(kind: .check)]),
        TaskTemplate(name: String(localized: "الكتابة"), blocks: [.init(kind: .text, text: String(localized: "الفكرة")),
                                                                 .init(kind: .text, text: String(localized: "المسودة")), .init(kind: .check), .init(kind: .check)]),
        TaskTemplate(name: String(localized: "البحث"), blocks: [.init(kind: .text, text: String(localized: "السؤال")),
                                                               .init(kind: .text, text: String(localized: "المصادر")), .init(kind: .check)]),
        TaskTemplate(name: String(localized: "العمل العميق"), blocks: [.init(kind: .text, text: String(localized: "الهدف")),
                                                                      .init(kind: .check), .init(kind: .check)]),
    ] }
}

@Observable
final class TaskStore {
    var tasks: [TaskItem] = [] { didSet { save() } }
    var projects: [String] = [String(localized: "العمل"), String(localized: "الدراسة"), String(localized: "شخصي")] { didSet { save() } }
    var views: [TaskViewConfig] = TaskStore.defaultViews { didSet { save() } }

    private let url: URL
    private var loading = false

    static var defaultViews: [TaskViewConfig] { [
        TaskViewConfig(name: String(localized: "لم تُنجز بعد"), statuses: [.notStarted, .inProgress]),
        TaskViewConfig(name: "To Do", statuses: Set(TaskStatus.allCases), sort: .status, ascending: true),
        TaskViewConfig(name: "Done", statuses: [.done]),
        TaskViewConfig(name: String(localized: "اللوحة"), layout: .board),
    ] }

    struct File: Codable { var tasks: [TaskItem]; var projects: [String]; var views: [TaskViewConfig] }

    /// Last time anything changed on this device (used when a task has no `updatedAt`).
    private(set) var lastLocalChange: Date {
        get { UserDefaults.standard.object(forKey: "tasksLastLocalChange") as? Date ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "tasksLastLocalChange") }
    }
    /// Tasks deleted on this iPhone (so sync does not bring them back from the Mac's file).
    var deletedIDs: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: "tasksDeletedIDs") ?? []).compactMap(UUID.init)) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: "tasksDeletedIDs") }
    }

    init(folder: URL = PrayerStore.defaultFolder) {
        url = folder.appendingPathComponent("tasks.json")
        loading = true
        if let d = try? Data(contentsOf: url), let f = try? JSONDecoder().decode(File.self, from: d) {
            tasks = f.tasks; projects = f.projects; views = f.views.isEmpty ? Self.defaultViews : f.views
        }
        loading = false
    }

    var file: File { File(tasks: tasks, projects: projects, views: views) }

    static func encode(_ f: File) -> Data? {
        let enc = JSONEncoder(); enc.outputFormatting = .prettyPrinted
        return try? enc.encode(f)
    }

    private func save() {
        guard !loading else { return }
        lastLocalChange = Date()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.encode(file)?.write(to: url, options: .atomic)
    }

    /// Replaces everything with the result of a sync, in one save.
    func replace(with f: File) {
        loading = true
        tasks = f.tasks; projects = f.projects; views = f.views.isEmpty ? Self.defaultViews : f.views
        loading = false
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.encode(file)?.write(to: url, options: .atomic)
    }

    @discardableResult
    func add(title: String = "", template: TaskTemplate? = nil, status: TaskStatus = .notStarted) -> UUID {
        var t = TaskItem(title: title.isEmpty ? (template?.name ?? "") : title, status: status, blocks: template?.blocks.map { var b = $0; b.id = UUID(); return b } ?? [])
        t.updatedAt = Date()
        tasks.append(t)
        return t.id
    }

    func update(_ id: UUID, _ change: (inout TaskItem) -> Void) {
        guard let i = tasks.firstIndex(where: { $0.id == id }) else { return }
        var t = tasks[i]
        let was = t.status
        change(&t)
        if t.status == .done && was != .done { t.completedAt = Date() }
        if t.status != .done { t.completedAt = nil }
        guard t != tasks[i] else { return }
        t.updatedAt = Date()
        tasks[i] = t
    }

    /// Deletes a task. Its sub-tasks are deleted too (`withSubtasks`) or kept as top-level tasks.
    func delete(_ id: UUID, withSubtasks: Bool = false) {
        let h = TaskHierarchy(tasks)
        let gone = Set([id] + (withSubtasks ? h.descendants(of: id) : []))
        deletedIDs.formUnion(gone)
        var list = tasks.filter { !gone.contains($0.id) }
        let now = Date()
        for i in list.indices where list[i].parentID.map(gone.contains) == true {
            list[i].parentID = nil; list[i].order = nil; list[i].updatedAt = now
        }
        tasks = list
    }

    // MARK: Sub-tasks

    var hierarchy: TaskHierarchy { TaskHierarchy(tasks) }
    func subtasks(of id: UUID) -> [TaskItem] { hierarchy.children(of: id) }
    func subtaskProgress(_ id: UUID) -> (done: Int, total: Int)? {
        let k = subtasks(of: id)
        return k.isEmpty ? nil : (k.filter { $0.status == .done }.count, k.count)
    }
    /// True when the task has sub-tasks, all done, and is itself still open (the side peek suggests finishing it).
    func allSubtasksDone(_ id: UUID) -> Bool {
        guard let t = tasks.first(where: { $0.id == id }), t.status.isOpen, let p = subtaskProgress(id) else { return false }
        return p.done == p.total
    }

    /// Whether `id` may become a sub-task of `parent` (not itself, not one of its own sub-tasks).
    func canNest(_ id: UUID, under parent: UUID) -> Bool {
        id != parent && tasks.contains { $0.id == parent } && !hierarchy.descendants(of: id).contains(parent)
    }

    /// Adds a sub-task at the end of the parent's list; it takes the parent's project.
    @discardableResult
    func addSubtask(to parent: UUID, title: String = "", status: TaskStatus = .notStarted) -> UUID? {
        guard let p = tasks.first(where: { $0.id == parent }) else { return nil }
        var t = TaskItem(title: title, status: status, project: p.project)
        t.parentID = parent
        t.order = nextOrder(under: parent)
        t.updatedAt = Date()
        if status == .done { t.completedAt = Date() }
        tasks.append(t)
        return t.id
    }

    /// Makes `id` a sub-task of `parent`, or a top-level task with `nil`. Refuses loops.
    @discardableResult
    func setParent(_ id: UUID, to parent: UUID?) -> Bool {
        if let parent {
            guard canNest(id, under: parent) else { return false }
            let o = nextOrder(under: parent)
            update(id) { $0.parentID = parent; $0.order = o }
        } else {
            update(id) { $0.parentID = nil; $0.order = nil }
        }
        return true
    }

    /// Moves a sub-task to `index` among its parent's sub-tasks.
    func moveSubtask(_ id: UUID, to index: Int) {
        guard let p = hierarchy.parent(of: id) else { return }
        var ids = subtasks(of: p).map(\.id)
        guard let from = ids.firstIndex(of: id) else { return }
        ids.remove(at: from)
        ids.insert(id, at: max(0, min(index, ids.count)))
        for (i, k) in ids.enumerated() { update(k) { $0.order = Double(i) } }
    }

    /// Turns a checklist line into a real sub-task (same text, done if it was ticked).
    @discardableResult
    func convertBlockToSubtask(_ taskID: UUID, block: UUID) -> UUID? {
        guard let t = tasks.first(where: { $0.id == taskID }), let b = t.blocks.first(where: { $0.id == block }) else { return nil }
        let id = addSubtask(to: taskID, title: b.text, status: b.checked ? .done : .notStarted)
        update(taskID) { $0.blocks.removeAll { $0.id == block } }
        return id
    }

    private func nextOrder(under parent: UUID) -> Double {
        let k = subtasks(of: parent)
        return (k.enumerated().map { $0.element.order ?? Double($0.offset) }.max() ?? -1) + 1
    }

    /// Imports a Notion database export (CSV with "Task name", "Status", "Due date" columns).
    func importNotionCSV(_ text: String) -> Int {
        let rows = CSV.parse(text)
        guard let header = rows.first else { return 0 }
        func col(_ names: [String]) -> Int? { header.firstIndex { h in names.contains { h.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare($0) == .orderedSame } } }
        guard let ti = col(["Task name", "Name", "الاسم", "المهمة"]) else { return 0 }
        let si = col(["Status", "الحالة"]), di = col(["Due date", "Due", "التاريخ"])
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US"); df.dateFormat = "MMMM d, yyyy"
        let pi = col(["Parent item", "Parent task", "المهمة الرئيسية"]), ci = col(["Sub-items", "Sub-tasks", "المهام الفرعية"])
        var n = 0
        var added: [TaskItem] = [], links: [(child: String, parent: String)] = []
        for r in rows.dropFirst() where r.count > ti && !r[ti].isEmpty {
            var t = TaskItem(title: r[ti])
            if let si, r.count > si { t.status = TaskStatus.allCases.first { $0.title == r[si] } ?? .notStarted }
            if let di, r.count > di, !r[di].isEmpty { t.due = df.date(from: String(r[di].prefix(while: { $0 != "(" })).trimmingCharacters(in: .whitespaces)) }
            t.updatedAt = Date()
            if t.status == .done { t.completedAt = t.updatedAt }
            if let pi, r.count > pi, let p = CSV.relationTitles(r[pi]).first { links.append((t.title, p)) }
            if let ci, r.count > ci { for c in CSV.relationTitles(r[ci]) { links.append((c, t.title)) } }
            added.append(t); n += 1
        }
        // Sub-items: link rows of this file by title ("Parent item" / "Sub-items" columns of a Notion export).
        let byTitle = Dictionary(added.map { ($0.title, $0.id) }, uniquingKeysWith: { a, _ in a })
        var parentOf: [UUID: UUID] = [:]
        for l in links {
            guard let c = byTitle[l.child], let p = byTitle[l.parent], c != p, parentOf[c] == nil else { continue }
            var up: UUID? = p, loop = false
            while let u = up { if u == c { loop = true; break }; up = parentOf[u] }
            if !loop { parentOf[c] = p }
        }
        var order: [UUID: Double] = [:]
        for i in added.indices {
            if let p = parentOf[added[i].id] {
                added[i].parentID = p
                added[i].order = order[p, default: 0]; order[p, default: 0] += 1
            }
        }
        tasks.append(contentsOf: added)
        return n
    }
}

/// Small RFC-4180 CSV reader (quoted fields, commas and new lines inside quotes).
enum CSV {
    static func parse(_ s: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], field = "", quoted = false
        var it = Array(s.replacingOccurrences(of: "\u{FEFF}", with: "")).makeIterator()
        var pending: Character? = nil
        while let c = pending ?? it.next() {
            pending = nil
            if quoted {
                if c == "\"" { if let n = it.next() { if n == "\"" { field.append("\"") } else { quoted = false; pending = n } } else { quoted = false } }
                else { field.append(c) }
            } else if c == "\"" { quoted = true }
            else if c == "," { row.append(field); field = "" }
            else if c == "\n" || c == "\r\n" { row.append(field); rows.append(row); row = []; field = "" }
            else if c != "\r" { field.append(c) }
        }
        if !field.isEmpty || !row.isEmpty { row.append(field); rows.append(row) }
        return rows
    }

    /// Titles in a Notion relation cell: "Title (https://www.notion.so/…), Other (https://…)", or plain "A, B".
    static func relationTitles(_ cell: String) -> [String] {
        let s = cell.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !s.isEmpty else { return [] }
        let re = try! NSRegularExpression(pattern: #"\s*(.+?)\s*\((?:https?://|www\.notion)[^)]*\)\s*(?:,|$)"#)
        let ns = s as NSString
        let found = re.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range(at: 1)) }
        if !found.isEmpty { return found.map { $0.removingPercentEncoding ?? $0 } }
        return s.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}

/// "اليوم", "غدًا", "أمس", or "12 دجنبر", like Notion's relative dates.
func relativeDay(_ d: Date, time: Bool) -> String {
    let cal = Calendar.current
    var s: String
    if cal.isDateInToday(d) { s = String(localized: "اليوم") }
    else if cal.isDateInTomorrow(d) { s = String(localized: "غدًا") }
    else if cal.isDateInYesterday(d) { s = String(localized: "أمس") }
    else {
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "d MMMM"
        s = f.string(from: d)
    }
    if time { s += " " + clockFormatter.string(from: d) }
    return s
}
