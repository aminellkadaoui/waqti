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
        out.sort { a, b in
            let r: Bool
            switch sort {
            case .created: r = a.createdAt < b.createdAt
            case .due: r = (a.due ?? .distantFuture) < (b.due ?? .distantFuture)
            case .title: r = a.title.localizedStandardCompare(b.title) == .orderedAscending
            case .status: r = TaskStatus.allCases.firstIndex(of: a.status)! < TaskStatus.allCases.firstIndex(of: b.status)!
            }
            return ascending ? r : !r
        }
        return out
    }
}

struct TaskTemplate: Identifiable {
    var id: String { name }
    var name: String
    var blocks: [TaskBlock]

    static let all: [TaskTemplate] = [
        TaskTemplate(name: "VSL Tasks", blocks: [.init(kind: .text, text: "خطة العمل DR"), .init(kind: .text, text: "سكربت VSL"),
                                                .init(kind: .check), .init(kind: .check), .init(kind: .check)]),
        TaskTemplate(name: "video", blocks: [.init(kind: .check), .init(kind: .check), .init(kind: .check)]),
        TaskTemplate(name: "البكلوريا", blocks: [.init(kind: .text, text: "الحصة الأولى"), .init(kind: .check), .init(kind: .check)]),
    ]
}

@Observable
final class TaskStore {
    var tasks: [TaskItem] = [] { didSet { save() } }
    var projects: [String] = ["VSL", "كوميونتي", "مشروع الكورس"] { didSet { save() } }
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

    func delete(_ id: UUID) {
        deletedIDs.insert(id)
        tasks.removeAll { $0.id == id }
    }

    /// Imports a Notion database export (CSV with "Task name", "Status", "Due date" columns).
    func importNotionCSV(_ text: String) -> Int {
        let rows = CSV.parse(text)
        guard let header = rows.first else { return 0 }
        func col(_ names: [String]) -> Int? { header.firstIndex { h in names.contains { h.trimmingCharacters(in: .whitespaces).caseInsensitiveCompare($0) == .orderedSame } } }
        guard let ti = col(["Task name", "Name", "الاسم", "المهمة"]) else { return 0 }
        let si = col(["Status", "الحالة"]), di = col(["Due date", "Due", "التاريخ"])
        let df = DateFormatter(); df.locale = Locale(identifier: "en_US"); df.dateFormat = "MMMM d, yyyy"
        var n = 0
        for r in rows.dropFirst() where r.count > ti && !r[ti].isEmpty {
            var t = TaskItem(title: r[ti])
            if let si, r.count > si { t.status = TaskStatus.allCases.first { $0.title == r[si] } ?? .notStarted }
            if let di, r.count > di, !r[di].isEmpty { t.due = df.date(from: String(r[di].prefix(while: { $0 != "(" })).trimmingCharacters(in: .whitespaces)) }
            tasks.append(t); n += 1
        }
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
