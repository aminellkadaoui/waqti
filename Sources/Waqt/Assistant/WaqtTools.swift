import AppKit
import EventKit
import Foundation

/// The one tool layer shared by the MCP server (`Waqt --mcp`, for Claude Desktop / Claude Code) and the
/// in-app assistant. Tools are described once here (name, Arabic + English description, JSON schema,
/// effect); `WaqtToolbox` runs them against the app's stores, or read-only against the files when the
/// app is closed. Every block change goes through `BlockEdits`, so a locked block can never be loosened.
struct ToolSpec {
    enum Effect: String { case read, write, destructive }
    var name: String
    var en: String
    var ar: String
    var schema: JSONValue
    var effect: Effect
    /// Runs from the files when Waqti is closed (read-only tools only).
    var offline: Bool { effect == .read && !["calendar_events_today", "get_focus_status"].contains(name) }

    var description: String { "\(en)\n\(ar)" }

    var mcp: JSONValue {
        ["name": .string(name), "description": .string(description), "inputSchema": schema,
         "annotations": ["readOnlyHint": .bool(effect == .read), "destructiveHint": .bool(effect == .destructive),
                         "idempotentHint": .bool(effect == .read), "openWorldHint": false]]
    }
}

struct ToolResult {
    var value: JSONValue
    var isError = false
    /// One line for the chat («أُضيفت مهمة: …»), in the interface language.
    var summary: String

    static func error(_ message: String) -> ToolResult { ToolResult(value: ["error": .string(message)], isError: true, summary: message) }
    var text: String { value.text(pretty: false) }
}

// MARK: - Catalog

enum ToolCatalog {
    private static func obj(_ props: [String: JSONValue], required: [String] = []) -> JSONValue {
        var o: [String: JSONValue] = ["type": "object", "properties": .object(props)]
        if !required.isEmpty { o["required"] = .array(required.map { .string($0) }) }
        return .object(o)
    }
    private static func str(_ d: String, _ values: [String]? = nil) -> JSONValue {
        var o: [String: JSONValue] = ["type": "string", "description": .string(d)]
        if let values { o["enum"] = .array(values.map { .string($0) }) }
        return .object(o)
    }
    private static func int(_ d: String, _ min: Int, _ max: Int) -> JSONValue {
        ["type": "integer", "description": .string(d), "minimum": .num(min), "maximum": .num(max)]
    }
    private static func bool(_ d: String) -> JSONValue { ["type": "boolean", "description": .string(d)] }
    private static func strings(_ d: String) -> JSONValue { ["type": "array", "description": .string(d), "items": ["type": "string"]] }

    static let blockFields: [String: JSONValue] = [
        "name": str("List name, e.g. «الدراسة»"),
        "sites": strings("Replace the blocked sites/pages, e.g. instagram.com, youtube.com/shorts"),
        "add_sites": strings("Sites or pages to add to the block"),
        "remove_sites": strings("Sites to remove (refused while locked)"),
        "exceptions": strings("Replace the allowed pages inside blocked sites, e.g. instagram.com/natgeo"),
        "add_exceptions": strings("Allowed pages to add (refused while locked)"),
        "remove_exceptions": strings("Allowed pages to remove"),
        "apps": strings("Replace the blocked apps: app names as in /Applications (e.g. Telegram) or bundle ids"),
        "add_apps": strings("Apps to add"),
        "remove_apps": strings("Apps to remove (refused while locked)"),
        "keywords": strings("Replace blocked words (any page or window title containing them)"),
        "add_keywords": strings("Blocked words to add"),
        "block_all_web": bool("Block the whole web except the exceptions"),
        "schedule": obj([
            "mode": str("always, weekly (time slots) or calendar (during events of calendar_ids)", ["always", "weekly", "calendar"]),
            "slots": ["type": "array", "description": "Weekly slots", "items": obj([
                "days": strings("sun, mon, tue, wed, thu, fri, sat (empty = every day)"),
                "start": str("HH:mm"), "end": str("HH:mm (24:00 = midnight)"),
            ], required: ["start", "end"])],
            "calendar_ids": strings("Calendar identifiers for calendar mode"),
        ]),
        "break": obj([
            "kind": str("none, pomodoro or allowance (minutes allowed per day)", ["none", "pomodoro", "allowance"]),
            "work_minutes": int("Pomodoro work minutes", 5, 240), "rest_minutes": int("Pomodoro break minutes", 1, 120),
            "allowance_minutes": int("Allowed minutes per day", 0, 600),
        ]),
        "prayer_pause_minutes": int("Minutes the block pauses at each adhan (0 = keeps blocking)", 0, 60),
        "lock": obj([
            "kind": str("none, timer, random_text, range, delay or restart", ["none", "timer", "random_text", "range", "delay", "restart"]),
            "minutes": int("timer: locked for this many minutes from now", 1, 60 * 24 * 30),
            "until": str("timer: ISO date-time the lock ends"),
            "text_length": int("random_text: characters to type", 20, 1000),
            "range_start": str("range: edits allowed from HH:mm"), "range_end": str("range: until HH:mm"),
            "delay_minutes": int("delay: minutes after asking to unlock", 1, 1440),
        ], required: ["kind"]),
    ]

    static let all: [ToolSpec] = [
        ToolSpec(name: "list_tasks", en: "List the user's tasks (Notion-like database).", ar: "عرض المهام.",
                 schema: obj(["status": str("open (default), done or all", ["open", "done", "all"]),
                              "search": str("Words in the title"), "project": str("Project name"),
                              "due": str("any (default), today, week, overdue", ["any", "today", "week", "overdue"]),
                              "limit": int("Max tasks (default 30)", 1, 200)]), effect: .read),
        ToolSpec(name: "get_task", en: "One task with its notes, checklist and sub-tasks.", ar: "تفاصيل مهمة واحدة.",
                 schema: obj(["task": str("Task id or exact title")], required: ["task"]), effect: .read),
        ToolSpec(name: "add_task", en: "Add a task.", ar: "إضافة مهمة.",
                 schema: obj(["title": str("Task title"), "due": str("Due date YYYY-MM-DD or ISO date-time"),
                              "project": str("Project name"), "notes": str("Text for the task page"),
                              "status": str("not_started (default), in_progress, postponed", ["not_started", "in_progress", "postponed"]),
                              "parent": str("Parent task id or title (makes it a sub-task)")], required: ["title"]), effect: .write),
        ToolSpec(name: "complete_task", en: "Mark a task as done.", ar: "إنجاز مهمة (Done).",
                 schema: obj(["task": str("Task id or exact title")], required: ["task"]), effect: .write),
        ToolSpec(name: "list_block_lists", en: "Block lists with sites, exceptions, apps, schedule, break, lock and live status.", ar: "قوائم الحظر وحالتها.",
                 schema: obj([:]), effect: .read),
        ToolSpec(name: "list_block_templates", en: "Ready-made site lists (social media, video, news, games, shopping) to build block lists from.", ar: "القوائم الجاهزة للحظر.",
                 schema: obj([:]), effect: .read),
        ToolSpec(name: "create_block_list", en: "Create a block list. Locks and enabling with a lock are strict: confirm with the user first.", ar: "إنشاء قائمة حظر.",
                 schema: obj(blockFields.merging(["enabled": bool("Switch it on now (default false)")]) { a, _ in a }, required: ["name"]), effect: .write),
        ToolSpec(name: "update_block_list", en: "Change a block list. A locked list can only get stricter (adding is fine; removing or loosening is refused).", ar: "تعديل قائمة حظر (المقفلة تُشدَّد فقط).",
                 schema: obj(blockFields.merging(["list": str("Block list id or name")]) { a, _ in a }, required: ["list"]), effect: .write),
        ToolSpec(name: "set_block_enabled", en: "Switch a block list on or off. A locked list can't be switched off.", ar: "تشغيل قائمة حظر أو إيقافها.",
                 schema: obj(["list": str("Block list id or name"), "enabled": bool("true = on, false = off")], required: ["list", "enabled"]), effect: .write),
        ToolSpec(name: "get_focus_status", en: "The running focus session (title, time left, paused, block list), if any.", ar: "الجلسة الجارية.",
                 schema: obj([:]), effect: .read),
        ToolSpec(name: "start_focus_session", en: "Start a focus session that blocks distractions with a block list (ends the running one).", ar: "بدء جلسة تركيز.",
                 schema: obj(["title": str("What the user will work on"), "minutes": int("Length in minutes", 1, 600),
                              "block_list": str("Block list id or name; \"all\" = every list (default); \"none\" = don't block"),
                              "task": str("Task id or title this session is for")], required: ["title", "minutes"]), effect: .write),
        ToolSpec(name: "pause_focus_session", en: "Pause the running session (time left is kept, blocking stops).", ar: "إيقاف الجلسة مؤقتًا.",
                 schema: obj([:]), effect: .write),
        ToolSpec(name: "resume_focus_session", en: "Resume a paused session.", ar: "استئناف الجلسة.",
                 schema: obj([:]), effect: .write),
        ToolSpec(name: "finish_focus_session", en: "End the running session now (opens its review in Waqti).", ar: "إنهاء الجلسة.",
                 schema: obj([:]), effect: .destructive),
        ToolSpec(name: "prayer_times_today", en: "Prayer times for a day with each prayer's status (prayed on time, late, missed, upcoming) and the next prayer.", ar: "مواقيت الصلاة وحالتها.",
                 schema: obj(["date": str("YYYY-MM-DD (default today)")]), effect: .read),
        ToolSpec(name: "mark_prayer", en: "Mark a prayer as prayed on time, late or missed (or clear the mark).", ar: "تسجيل صلاة.",
                 schema: obj(["prayer": str("fajr, dhuhr, asr, maghrib or isha", ["fajr", "dhuhr", "asr", "maghrib", "isha"]),
                              "status": str("on_time, late, missed or clear", ["on_time", "late", "missed", "clear"]),
                              "date": str("YYYY-MM-DD (default today)")], required: ["prayer", "status"]), effect: .write),
        ToolSpec(name: "report", en: "Focus report for today or the last 7 days: device time, focus %, distraction time, sessions, top apps and sites, tasks done, prayers.", ar: "تقرير اليوم أو الأسبوع.",
                 schema: obj(["period": str("today (default) or week", ["today", "week"])]), effect: .read),
        ToolSpec(name: "calendar_events_today", en: "Calendar events for a day (needs Waqti open and calendar access).", ar: "أحداث التقويم اليوم.",
                 schema: obj(["date": str("YYYY-MM-DD (default today)")]), effect: .read),
        ToolSpec(name: "app_guide", en: "How to do something in Waqti: where each screen, feature and setting is and how to use it.", ar: "دليل وقتي: كيف أسوي…",
                 schema: obj(["question": str("The user's question, e.g. «كيف أحظر الريلز؟»")], required: ["question"]), effect: .read),
        ToolSpec(name: "feature_usage_audit", en: "Which Waqti features are set up and used, and a one-line how-to for each unused one.", ar: "هل أستخدم كل قوة التطبيق؟",
                 schema: obj([:]), effect: .read),
    ]

    static func spec(_ name: String) -> ToolSpec? { all.first { $0.name == name } }

    /// Checks the arguments against the tool's schema: required keys, types, enums and ranges.
    /// Returns problems in plain words (empty = valid).
    static func validate(_ args: JSONValue, for spec: ToolSpec) -> [String] {
        var out: [String] = []
        check(args, spec.schema, path: "arguments", into: &out)
        return out
    }

    private static func check(_ v: JSONValue, _ schema: JSONValue, path: String, into out: inout [String]) {
        let type = schema["type"]?.string
        switch type {
        case "object":
            guard let o = v.object else { out.append("\(path) must be an object"); return }
            for r in schema["required"]?.array?.compactMap(\.string) ?? [] {
                if o[r] == nil || o[r] == .null || o[r]?.string?.trimmingCharacters(in: .whitespaces).isEmpty == true {
                    out.append("\(path).\(r) is required")
                }
            }
            let props = schema["properties"]?.object ?? [:]
            for (k, val) in o where val != .null {
                guard let p = props[k] else { out.append("\(path).\(k) is not a known argument"); continue }
                check(val, p, path: "\(path).\(k)", into: &out)
            }
        case "array":
            guard let a = v.array else { out.append("\(path) must be an array"); return }
            if let items = schema["items"] { for (i, x) in a.enumerated() { check(x, items, path: "\(path)[\(i)]", into: &out) } }
        case "string":
            guard let s = v.string else { out.append("\(path) must be a string"); return }
            if let e = schema["enum"]?.array?.compactMap(\.string), !e.contains(s) { out.append("\(path) must be one of \(e.joined(separator: ", "))") }
        case "integer":
            guard let n = v.int else { out.append("\(path) must be a whole number"); return }
            if let lo = schema["minimum"]?.int, n < lo { out.append("\(path) must be ≥ \(lo)") }
            if let hi = schema["maximum"]?.int, n > hi { out.append("\(path) must be ≤ \(hi)") }
        case "boolean":
            if v.bool == nil { out.append("\(path) must be true or false") }
        default: break
        }
    }
}

// MARK: - Toolbox

/// Runs the tools. Live in the app (stores, engine, calendar); or read-only from the data files.
/// Not thread-safe: call on the main thread (the stores are main-thread objects).
final class WaqtToolbox {
    /// Set when the app's stores are ready (MenuBarLabel); used by the assistant and the local bridge.
    static var live: WaqtToolbox?

    let isLive: Bool
    let tasks: TaskStore
    let focus: FocusStore
    let prayers: PrayerStore
    let prayerLog: PrayerLogStore
    weak var engine: BlockEngine?
    var calendar: CalendarSync?
    /// Block lists: the engine's in the app, the file's when read-only, an array in tests.
    var getBlocks: () -> [BlockList]
    var setBlocks: (([BlockList]) -> Void)?
    var lockState: (BlockList) -> LockCheck
    var blockStatus: (BlockList) -> String
    var events: (Date, Date) -> [ActivityEvent]
    var resolveApp: (String) -> BlockedApp? = WaqtToolbox.findApp
    var now: () -> Date = Date.init

    init(live: Bool, tasks: TaskStore, focus: FocusStore, prayers: PrayerStore, prayerLog: PrayerLogStore,
         getBlocks: @escaping () -> [BlockList], setBlocks: (([BlockList]) -> Void)?,
         lockState: @escaping (BlockList) -> LockCheck, blockStatus: @escaping (BlockList) -> String,
         events: @escaping (Date, Date) -> [ActivityEvent]) {
        self.isLive = live
        self.tasks = tasks; self.focus = focus; self.prayers = prayers; self.prayerLog = prayerLog
        self.getBlocks = getBlocks; self.setBlocks = setBlocks; self.lockState = lockState; self.blockStatus = blockStatus
        self.events = events
    }

    /// The running app's stores.
    static func app(tasks: TaskStore, focus: FocusStore, engine: BlockEngine, prayers: PrayerStore, prayerLog: PrayerLogStore,
                    tracker: ActivityTracker, calendar: CalendarSync) -> WaqtToolbox {
        let t = WaqtToolbox(live: true, tasks: tasks, focus: focus, prayers: prayers, prayerLog: prayerLog,
                            getBlocks: { [weak engine] in engine?.blocks ?? [] },
                            setBlocks: { [weak engine] in engine?.blocks = $0 },
                            lockState: { [weak engine] b in engine?.lockState(b) ?? LockCheck.check(b.lock) },
                            blockStatus: { [weak engine] b in engine?.status(b).text() ?? "" },
                            events: { [weak tracker] a, b in (try? tracker?.db?.events(from: a, to: b)) ?? [] })
        t.engine = engine
        t.calendar = calendar
        return t
    }

    /// Read-only, from ~/Library/Application Support/Waqt (Waqti is closed). Never writes.
    static func files(folder: URL = PrayerStore.defaultFolder) -> WaqtToolbox {
        let blocks = (try? Data(contentsOf: folder.appendingPathComponent("blocks.json"))).flatMap { try? JSONDecoder().decode([BlockList].self, from: $0) } ?? []
        let db = try? ActivityDB(url: folder.appendingPathComponent("activity.sqlite"))
        let prayers = PrayerStore(folder: folder)
        if folder == PrayerStore.defaultFolder { prayers.feedsWorkDay = true }
        return WaqtToolbox(live: false, tasks: TaskStore(folder: folder), focus: FocusStore(folder: folder),
                           prayers: prayers, prayerLog: PrayerLogStore(folder: folder),
                           getBlocks: { blocks }, setBlocks: nil,
                           lockState: { b in b.enabled ? LockCheck.check(b.lock) : .free },
                           blockStatus: { b in b.enabled ? String(localized: "يعمل الآن") : String(localized: "متوقف") },
                           events: { a, b in (try? db?.events(from: a, to: b)) ?? [] })
    }

    // MARK: Confirmation

    /// Actions that lock something, end a session or replace a running one: the in-app assistant asks first.
    func needsConfirmation(_ name: String, _ args: JSONValue) -> Bool {
        switch name {
        case "finish_focus_session": return focus.running != nil
        case "start_focus_session": return focus.running != nil
        case "create_block_list": return BlockEdits.isLocking(args, existing: nil)
        case "update_block_list":
            return BlockEdits.isLocking(args, existing: try? findBlock(args["list"]?.string ?? ""))
        case "set_block_enabled":
            guard let b = try? findBlock(args["list"]?.string ?? "") else { return false }
            return args["enabled"]?.bool == true ? b.lock.kind != .none : true
        default: return false
        }
    }

    // MARK: Run

    func call(_ name: String, _ args: JSONValue) -> ToolResult {
        guard let spec = ToolCatalog.spec(name) else { return .error("Unknown tool \(name).") }
        let args = args.object == nil ? JSONValue.object([:]) : args
        let problems = ToolCatalog.validate(args, for: spec)
        guard problems.isEmpty else { return .error("Invalid arguments: " + problems.joined(separator: "; ")) }
        if !isLive && spec.effect != .read {
            return .error("Waqti is not open, so it can't do this now. Ask the user to open Waqti (وقتي), then try again. / وقتي غير مفتوح: افتحه ثم أعد المحاولة.")
        }
        do { return try run(name, args) }
        catch let r as BlockEdits.Refused { return .error(r.message) }
        catch { return .error(error.localizedDescription) }
    }

    private func run(_ name: String, _ a: JSONValue) throws -> ToolResult {
        switch name {
        case "list_tasks": return listTasks(a)
        case "get_task": return try getTask(a)
        case "add_task": return try addTask(a)
        case "complete_task": return try completeTask(a)
        case "list_block_lists":
            let lists = getBlocks().filter { !BlockList.isQuickFocus($0) || $0.enabled }
            return ToolResult(value: ["block_lists": .array(lists.map(blockJSON))], summary: String(localized: "قرأ قوائم الحظر"))
        case "list_block_templates":
            let t: [JSONValue] = SiteCategories.all.map { ["name": .string($0.0), "sites": .array($0.1.map { .string($0) })] }
            return ToolResult(value: ["templates": .array(t),
                                      "page_rules_examples": ["instagram.com/reels", "instagram.com/explore", "youtube.com/shorts", "youtube.com (hide recommendations needs the extension)"]],
                              summary: String(localized: "قرأ القوائم الجاهزة"))
        case "create_block_list": return try createBlock(a)
        case "update_block_list": return try updateBlock(a)
        case "set_block_enabled": return try setEnabled(a)
        case "get_focus_status": return focusStatus()
        case "start_focus_session": return try startSession(a)
        case "pause_focus_session": return try pauseSession()
        case "resume_focus_session": return try resumeSession()
        case "finish_focus_session": return try finishSession()
        case "prayer_times_today": return try prayerTimes(a)
        case "mark_prayer": return try markPrayer(a)
        case "report": return report(a)
        case "calendar_events_today": return try calendarEvents(a)
        case "app_guide":
            return ToolResult(value: AppGuide.answer(a["question"]?.string ?? ""), summary: String(localized: "بحث في دليل وقتي"))
        case "feature_usage_audit":
            let facts = AuditFacts.gather(tasks: tasks.tasks, blocks: getBlocks(), sessions: focus.sessions, prayers: prayers, now: now())
            return ToolResult(value: FeatureAudit.result(facts), summary: String(localized: "فحص استخدامك لميزات وقتي"))
        default: return .error("Unknown tool \(name).")
        }
    }

    // MARK: Tasks

    static let statusNames: [TaskStatus: String] = [.notStarted: "not_started", .inProgress: "in_progress", .postponed: "postponed", .done: "done"]

    private func taskJSON(_ t: TaskItem, full: Bool = false) -> JSONValue {
        var o: [String: JSONValue] = ["id": .string(t.id.uuidString), "title": .string(t.title),
                                      "status": .string(Self.statusNames[t.status] ?? t.status.rawValue)]
        if let d = t.due { o["due"] = .string(t.dueHasTime ? ISO8601DateFormatter.local.string(from: d) : Self.day.string(from: d)) }
        if let p = t.project { o["project"] = .string(p) }
        if let p = t.parentID { o["parent_id"] = .string(p.uuidString) }
        if full {
            let notes = t.blocks.map { $0.kind == .check ? "[\($0.checked ? "x" : " ")] \($0.text)" : $0.text }.joined(separator: "\n")
            if !notes.isEmpty { o["notes"] = .string(notes) }
            o["subtasks"] = .array(tasks.subtasks(of: t.id).map { taskJSON($0) })
            o["created"] = .date(t.createdAt)
            if let c = t.completedAt { o["completed"] = .date(c) }
        }
        return .object(o)
    }

    private func listTasks(_ a: JSONValue) -> ToolResult {
        let status = a["status"]?.string ?? "open"
        let search = (a["search"]?.string ?? "").lowercased()
        let cal = Calendar.current, today = cal.startOfDay(for: now())
        var list = tasks.tasks.filter { t in
            switch status { case "done": t.status == .done; case "all": true; default: t.status.isOpen }
        }
        if !search.isEmpty { list = list.filter { $0.title.lowercased().contains(search) } }
        if let p = a["project"]?.string, !p.isEmpty { list = list.filter { $0.project?.caseInsensitiveCompare(p) == .orderedSame } }
        switch a["due"]?.string ?? "any" {
        case "today": list = list.filter { $0.due.map { cal.isDate($0, inSameDayAs: today) } ?? false }
        case "week": list = list.filter { $0.due.map { $0 >= today && $0 < today.addingTimeInterval(7 * 86_400) } ?? false }
        case "overdue": list = list.filter { t in t.status.isOpen && (t.due.map { $0 < today } ?? false) }
        default: break
        }
        list.sort { ($0.due ?? .distantFuture, $0.createdAt) < ($1.due ?? .distantFuture, $1.createdAt) }
        let limit = a["limit"]?.int ?? 30
        return ToolResult(value: ["count": .num(list.count), "tasks": .array(list.prefix(limit).map { taskJSON($0) })],
                          summary: String(localized: "قرأ \(list.count) مهمة"))
    }

    func findTask(_ key: String) throws -> TaskItem {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        if let id = UUID(uuidString: k), let t = tasks.tasks.first(where: { $0.id == id }) { return t }
        let exact = tasks.tasks.filter { $0.title.caseInsensitiveCompare(k) == .orderedSame }
        if exact.count == 1 { return exact[0] }
        let open = exact.filter { $0.status.isOpen }
        if open.count == 1 { return open[0] }
        let partial = tasks.tasks.filter { $0.title.localizedCaseInsensitiveContains(k) && $0.status.isOpen }
        if exact.isEmpty, partial.count == 1 { return partial[0] }
        let candidates = (exact.isEmpty ? partial : exact).prefix(8).map { "\($0.title) (\($0.id.uuidString))" }
        throw BlockEdits.Refused(message: candidates.isEmpty ? "No task matches «\(k)». / لا توجد مهمة بهذا الاسم."
                                 : "Several tasks match «\(k)»: \(candidates.joined(separator: "; ")). Use the id.")
    }

    private func getTask(_ a: JSONValue) throws -> ToolResult {
        let t = try findTask(a["task"]?.string ?? "")
        return ToolResult(value: taskJSON(t, full: true), summary: String(localized: "فتح المهمة «\(t.title)»"))
    }

    private func addTask(_ a: JSONValue) throws -> ToolResult {
        let title = (a["title"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let status: TaskStatus = ["in_progress": .inProgress, "postponed": .postponed][a["status"]?.string ?? ""] ?? .notStarted
        var due: Date?, dueHasTime = false
        if let d = a["due"]?.string, !d.isEmpty {
            guard let parsed = BlockEdits.parseDate(d) else { throw BlockEdits.Refused(message: "due must be YYYY-MM-DD or an ISO date-time.") }
            due = parsed; dueHasTime = d.contains("T") || d.contains(" ")
        }
        let parent = try a["parent"]?.string.map { try findTask($0) }
        let id: UUID
        if let parent { guard let s = tasks.addSubtask(to: parent.id, title: title, status: status) else { throw BlockEdits.Refused(message: "Parent task not found.") }; id = s }
        else { id = tasks.add(title: title, status: status) }
        tasks.update(id) { t in
            t.due = due; t.dueHasTime = dueHasTime
            if let p = a["project"]?.string, !p.isEmpty { t.project = p }
            if let n = a["notes"]?.string, !n.isEmpty { t.blocks = [TaskBlock(kind: .text, text: n)] }
        }
        if let p = a["project"]?.string, !p.isEmpty, !tasks.projects.contains(p) { tasks.projects.append(p) }
        let t = tasks.tasks.first { $0.id == id }!
        return ToolResult(value: ["added": taskJSON(t)], summary: String(localized: "أضاف مهمة: \(title)"))
    }

    private func completeTask(_ a: JSONValue) throws -> ToolResult {
        let t = try findTask(a["task"]?.string ?? "")
        tasks.update(t.id) { $0.status = .done; if $0.completedAt == nil { $0.completedAt = Date() } }
        return ToolResult(value: ["done": taskJSON(tasks.tasks.first { $0.id == t.id } ?? t)], summary: String(localized: "أنجز المهمة: \(t.title)"))
    }

    // MARK: Blocks

    /// "randomText" → "random_text" (the tools' spelling of every lock kind, including newer ones).
    static func lockName(_ k: BlockLock.Kind) -> String {
        k.rawValue.reduce(into: "") { s, c in if c.isUppercase { s += "_" + c.lowercased() } else { s.append(c) } }
    }

    private func blockJSON(_ b: BlockList) -> JSONValue {
        let state = lockState(b)
        var o: [String: JSONValue] = [
            "id": .string(b.id.uuidString), "name": .string(b.name), "enabled": .bool(b.enabled),
            "status": .string(blockStatus(b)), "locked_now": .bool(state != .free),
            "sites": .array(b.sites.map { .string($0) }), "exceptions": .array(b.exceptions.map { .string($0) }),
            "apps": .array(b.apps.map { .string($0.name) }),
            "schedule": .string(b.schedule.mode.rawValue), "schedule_label": .string(b.schedule.label),
            "break": .string(b.breakRule.label),
            "lock": .string(Self.lockName(b.lock.kind)), "lock_label": .string(b.lock.label),
        ]
        if let k = b.keywords, !k.isEmpty { o["keywords"] = .array(k.map { .string($0) }) }
        if b.blockAllWeb == true { o["block_all_web"] = true }
        if b.prayerPauseMinutes > 0 { o["prayer_pause_minutes"] = .num(b.prayerPauseMinutes) }
        if b.schedule.mode == .weekly {
            let names = ["", "sun", "mon", "tue", "wed", "thu", "fri", "sat"]
            o["slots"] = .array(b.schedule.slots.map { s in
                ["day": .string(names[max(1, min(7, s.weekday))]), "start": .string(BlockLock.hm(s.start)), "end": .string(s.end == 1440 ? "24:00" : BlockLock.hm(s.end))]
            })
        }
        return .object(o)
    }

    func findBlock(_ key: String) throws -> BlockList {
        let k = key.trimmingCharacters(in: .whitespacesAndNewlines)
        let all = getBlocks()
        if let id = UUID(uuidString: k), let b = all.first(where: { $0.id == id }) { return b }
        let m = all.filter { $0.name.caseInsensitiveCompare(k) == .orderedSame }
        if m.count == 1 { return m[0] }
        let names = all.filter { !BlockList.isQuickFocus($0) }.map(\.name)
        throw BlockEdits.Refused(message: m.isEmpty ? "No block list named «\(k)». Lists: \(names.joined(separator: "، ")). / لا توجد قائمة بهذا الاسم."
                                 : "Several lists are named «\(k)»: use the id.")
    }

    private func store(_ b: BlockList) throws {
        guard let set = setBlocks else { throw BlockEdits.Refused(message: "Read-only: open Waqti first.") }
        var all = getBlocks()
        if let i = all.firstIndex(where: { $0.id == b.id }) { all[i] = b } else { all.append(b) }
        set(all)
    }

    private func createBlock(_ a: JSONValue) throws -> ToolResult {
        let name = (a["name"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !getBlocks().contains(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else {
            throw BlockEdits.Refused(message: "A block list named «\(name)» already exists: use update_block_list. / توجد قائمة بهذا الاسم.")
        }
        var b = try BlockEdits.apply(a, to: BlockList.new(name), now: now(), resolveApp: resolveApp)
        if a["enabled"]?.bool == true {
            b.enabled = true
            if b.lock.kind != .none { b.lock.lockedAt = now(); b.lock.lockedBoot = ClockGuard.bootSession() }
        }
        try store(b)
        return ToolResult(value: ["created": blockJSON(b)], summary: String(localized: "أنشأ قائمة الحظر «\(b.name)»"))
    }

    private func updateBlock(_ a: JSONValue) throws -> ToolResult {
        let old = try findBlock(a["list"]?.string ?? "")
        var n = try BlockEdits.apply(a, to: old, now: now(), resolveApp: resolveApp)
        try BlockEdits.checkSafe(old: old, new: n, lockState: lockState(old))
        n.enabled = old.enabled
        try store(n)
        return ToolResult(value: ["updated": blockJSON(n)], summary: String(localized: "عدّل قائمة الحظر «\(n.name)»"))
    }

    private func setEnabled(_ a: JSONValue) throws -> ToolResult {
        var b = try findBlock(a["list"]?.string ?? "")
        let on = a["enabled"]?.bool ?? false
        try BlockEdits.checkSwitch(b, on: on, lockState: lockState(b))
        if on {
            b.enabled = true
            if b.lock.kind != .none { b.lock.lockedAt = now(); b.lock.lockedBoot = ClockGuard.bootSession() }
        } else {
            b.enabled = false; b.lock.unlockRequestedAt = nil
        }
        try store(b)
        return ToolResult(value: ["block_list": blockJSON(b)],
                          summary: on ? String(localized: "شغّل الحظر «\(b.name)»") : String(localized: "أوقف الحظر «\(b.name)»"))
    }

    // MARK: Focus

    private func sessionJSON(_ s: FocusSession) -> JSONValue {
        let list = s.blockDistractions ? (s.presetID.flatMap { id in getBlocks().first { $0.id == id }?.name } ?? "all") : "none"
        return ["id": .string(s.id.uuidString), "title": .string(s.title), "started": .date(s.start), "ends": .date(s.plannedEnd),
                "minutes_left": .num(Int((s.remaining(at: now()) / 60).rounded(.up))), "paused": .bool(s.isPaused), "block_list": .string(list)]
    }

    private func focusStatus() -> ToolResult {
        guard let s = focus.running else { return ToolResult(value: ["running": false], summary: String(localized: "لا توجد جلسة جارية")) }
        return ToolResult(value: ["running": true, "session": sessionJSON(s)], summary: String(localized: "قرأ الجلسة الجارية"))
    }

    private func startSession(_ a: JSONValue) throws -> ToolResult {
        let title = (a["title"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        let minutes = a["minutes"]?.int ?? 25
        let listKey = a["block_list"]?.string ?? "all"
        var preset: UUID? = nil
        let block = listKey.lowercased() != "none"
        if block, !["all", ""].contains(listKey.lowercased()) { preset = try findBlock(listKey).id }
        let task = try a["task"]?.string.map { try findTask($0) }
        let start = now()
        var s = FocusSession(title: title, taskID: task?.id, start: start, plannedEnd: start.addingTimeInterval(TimeInterval(minutes * 60)))
        s.blockDistractions = block
        s.presetID = preset
        FocusStore.rememberPreset(preset, for: title)
        focus.start(s)
        return ToolResult(value: ["started": sessionJSON(focus.running ?? s)], summary: String(localized: "بدأ جلسة «\(title)» لمدة \(minutes) دقيقة"))
    }

    private func pauseSession() throws -> ToolResult {
        guard let s = focus.running else { throw BlockEdits.Refused(message: "No session is running. / لا توجد جلسة جارية.") }
        guard !s.isPaused else { throw BlockEdits.Refused(message: "The session is already paused.") }
        focus.update(s.id) { PrayerPause.pause(&$0, at: Date(), prayerID: nil) }
        engine?.sessionBlock = nil
        return ToolResult(value: ["paused": sessionJSON(focus.running ?? s)], summary: String(localized: "أوقف الجلسة مؤقتًا"))
    }

    private func resumeSession() throws -> ToolResult {
        guard let s = focus.running, s.isPaused else { throw BlockEdits.Refused(message: "No paused session. / لا توجد جلسة متوقفة.") }
        focus.resume(s.id)
        return ToolResult(value: ["resumed": sessionJSON(focus.running ?? s)], summary: String(localized: "استأنف الجلسة"))
    }

    private func finishSession() throws -> ToolResult {
        guard let s = focus.running else { throw BlockEdits.Refused(message: "No session is running. / لا توجد جلسة جارية.") }
        focus.finish(s.id)
        return ToolResult(value: ["finished": .string(s.title)], summary: String(localized: "أنهى الجلسة «\(s.title)»"))
    }

    // MARK: Prayer

    static let day: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"; return f }()
    static let hm: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "HH:mm"; return f }()

    private func dayArg(_ a: JSONValue) throws -> Date {
        guard let s = a["date"]?.string, !s.isEmpty else { return Calendar.current.startOfDay(for: now()) }
        guard let d = Self.day.date(from: s) else { throw BlockEdits.Refused(message: "date must be YYYY-MM-DD.") }
        return d
    }

    private func prayerTimes(_ a: JSONValue) throws -> ToolResult {
        let day = try dayArg(a), cal = Calendar.current
        let occ = prayers.occurrences(includeSunrise: true).filter { cal.isDate($0.date, inSameDayAs: day) }
        guard !occ.isEmpty else {
            return ToolResult(value: ["date": .string(Self.day.string(from: day)), "times": [],
                                      "note": "No prayer times for this day. The user can set them up in Waqti › Prayer › «Set up times». / لا توجد مواقيت لهذا اليوم."],
                              summary: String(localized: "لا توجد مواقيت لهذا اليوم"))
        }
        let evs = events(day, day.addingTimeInterval(86_400 + 7200))
        let t = now()
        let list: [JSONValue] = occ.map { o in
            var x: [String: JSONValue] = ["prayer": .string(o.prayer.rawValue), "name": .string(o.prayer.localizedName), "time": .string(Self.hm.string(from: o.date))]
            if o.prayer.isPrayer {
                let c = prayerLog.check(o, events: evs, now: t)
                x["status"] = .string(o.date > t ? "upcoming" : (c.shown.map { ["onTime": "prayed_on_time", "late": "prayed_late", "missed": "missed"][$0.rawValue] ?? $0.rawValue } ?? "unknown"))
                x["confirmed_by_user"] = .bool(c.manual != nil)
            }
            return .object(x)
        }
        var out: [String: JSONValue] = ["date": .string(Self.day.string(from: day)), "city": .string(occ.first?.city ?? ""), "times": .array(list)]
        if let n = prayers.next(after: t) {
            out["next"] = ["prayer": .string(n.prayer.localizedName), "at": .string(Self.hm.string(from: n.date)), "minutes_left": .num(Int(n.date.timeIntervalSince(t) / 60))]
        }
        return ToolResult(value: .object(out), summary: String(localized: "قرأ مواقيت الصلاة"))
    }

    private func markPrayer(_ a: JSONValue) throws -> ToolResult {
        let day = try dayArg(a)
        guard let p = Prayer(rawValue: a["prayer"]?.string ?? ""), p.isPrayer else { throw BlockEdits.Refused(message: "Unknown prayer.") }
        guard let o = prayers.occurrences().first(where: { $0.prayer == p && Calendar.current.isDate($0.date, inSameDayAs: day) }) else {
            throw BlockEdits.Refused(message: "No time for this prayer on that day. / لا يوجد وقت لهذه الصلاة في ذلك اليوم.")
        }
        guard o.date <= now() else { throw BlockEdits.Refused(message: "This prayer's time hasn't come yet. / لم يدخل وقت هذه الصلاة بعد.") }
        let status = a["status"]?.string ?? ""
        let mark: PrayerMark? = ["on_time": .onTime, "late": .late, "missed": .missed][status]
        prayerLog.set(o, mark: mark)
        if mark != .missed, mark != nil { focus.offerResumeIfReady() }
        let summary: String
        switch mark {
        case .onTime: summary = String(localized: "سجّل صلاة \(p.localizedName) في وقتها")
        case .late: summary = String(localized: "سجّل صلاة \(p.localizedName) متأخرة")
        case .missed: summary = String(localized: "سجّل أن صلاة \(p.localizedName) فاتت")
        case nil: summary = String(localized: "مسح تسجيل صلاة \(p.localizedName)")
        }
        return ToolResult(value: ["prayer": .string(p.rawValue), "date": .string(Self.day.string(from: day)), "status": .string(status)], summary: summary)
    }

    // MARK: Reports

    private func report(_ a: JSONValue) -> ToolResult {
        let cal = Calendar.current, t = now()
        let week = a["period"]?.string == "week"
        let today = WorkDay.label(t)   // the day begins after Fajr (WorkDay), not at midnight
        let from = WorkDay.boundary(week ? cal.date(byAdding: .day, value: -6, to: today)! : today)
        let evs = events(from, t)
        var on = 0.0, off = 0.0, away = 0.0
        let sessions = focus.sessions.filter { $0.start >= from && $0.start < t }
        for s in sessions {
            let r = FocusRules.report(s, events: s.activeEvents(evs.filter { $0.end > s.start && $0.start < s.end }, now: t))
            on += r.onTask; off += r.offTask; away += r.away
        }
        func minutes(_ x: TimeInterval) -> JSONValue { .num(Int((x / 60).rounded())) }
        func rows(_ r: [ActivityRow]) -> JSONValue { .array(r.prefix(6).map { ["name": .string($0.title), "minutes": minutes($0.duration)] }) }
        let done = tasks.tasks.filter { $0.completedAt.map { $0 >= from && $0 < t } ?? false }
        let occ = prayers.occurrences().filter { $0.date >= from && $0.date <= t }
        let checks = occ.map { prayerLog.check($0, events: evs, now: t) }
        let human = evs.filter { $0.bundleID != "waqt.manual" }
        var out: [String: JSONValue] = [
            "period": .string(week ? "last 7 days" : "today"), "from": .date(from), "to": .date(t),
            "device_minutes": minutes(ActivitySummary.total(human)),
            "focus_sessions": .num(sessions.count),
            "focus_minutes": minutes(on), "distraction_minutes_in_sessions": minutes(off),
            "top_apps": rows(ActivitySummary.applications(human)), "top_sites": rows(ActivitySummary.websites(human)),
            "tasks_done": .array(done.prefix(15).map { .string($0.title) }),
            "prayers": ["total": .num(checks.count), "prayed": .num(checks.filter { $0.prayed == true }.count),
                        "on_time": .num(checks.filter(\.isOnTime).count)],
        ]
        if on + off > 0 { out["focus_percent"] = .num(Int((on / (on + off) * 100).rounded())) }
        if !sessions.isEmpty {
            out["sessions"] = .array(sessions.suffix(10).map { s in
                ["title": .string(s.title), "start": .date(s.start), "minutes": minutes(s.activeTime(now: t)),
                 "rating": s.rating.map { .num($0) } ?? .null]
            })
        }
        return ToolResult(value: .object(out), summary: week ? String(localized: "قرأ تقرير الأسبوع") : String(localized: "قرأ تقرير اليوم"))
    }

    // MARK: Calendar

    private func calendarEvents(_ a: JSONValue) throws -> ToolResult {
        guard let cal = calendar else { throw BlockEdits.Refused(message: "Calendar events need Waqti open. / افتح وقتي أولًا.") }
        guard cal.authorized else { throw BlockEdits.Refused(message: "Waqti has no calendar access. The user can allow it in Waqti › Settings › Permissions. / لا يوجد إذن للتقويم.") }
        let day = try dayArg(a)
        let pred = cal.store.predicateForEvents(withStart: day, end: day.addingTimeInterval(86_400), calendars: nil)
        let evs = cal.store.events(matching: pred).sorted { $0.startDate < $1.startDate }
        let list: [JSONValue] = evs.map { e in
            var o: [String: JSONValue] = ["title": .string(e.title ?? ""), "calendar": .string(e.calendar?.title ?? ""), "all_day": .bool(e.isAllDay)]
            if !e.isAllDay { o["start"] = .string(Self.hm.string(from: e.startDate)); o["end"] = .string(Self.hm.string(from: e.endDate)) }
            if e.url?.absoluteString.hasPrefix(CalendarSync.marker) == true { o["prayer_event"] = true }
            return .object(o)
        }
        return ToolResult(value: ["date": .string(Self.day.string(from: day)), "events": .array(list)], summary: String(localized: "قرأ أحداث التقويم"))
    }

    // MARK: Apps

    /// «Telegram» or «org.telegram.desktop» → an installed app.
    static func findApp(_ s: String) -> BlockedApp? {
        let ws = NSWorkspace.shared
        if s.contains("."), !s.contains(" "), let url = ws.urlForApplication(withBundleIdentifier: s) {
            return BlockedApp(bundleID: s, name: url.deletingPathExtension().lastPathComponent)
        }
        let name = s.hasSuffix(".app") ? String(s.dropLast(4)) : s
        let dirs = ["/Applications", "/System/Applications", "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        for d in dirs {
            let url = URL(fileURLWithPath: d).appendingPathComponent(name + ".app")
            if let id = Bundle(url: url)?.bundleIdentifier { return BlockedApp(bundleID: id, name: name) }
        }
        for d in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: d) else { continue }
            if let hit = items.first(where: { $0.hasSuffix(".app") && $0.dropLast(4).caseInsensitiveCompare(name) == .orderedSame }),
               let id = Bundle(url: URL(fileURLWithPath: d).appendingPathComponent(hit))?.bundleIdentifier {
                return BlockedApp(bundleID: id, name: String(hit.dropLast(4)))
            }
        }
        return BlockEdits.bundleIDOnly(s)
    }
}
