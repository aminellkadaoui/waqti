import EventKit
import SwiftUI

/// The task opened in a side peek, like a Notion page: big title, properties, then the body
/// (notes and checklist). Changes save as you type.
struct TaskDetailView: View {
    @Environment(TaskStore.self) private var store
    @Environment(BlockEngine.self) private var engine
    @Environment(FocusStore.self) private var focus
    let taskID: UUID
    let close: () -> Void
    /// Opens another task in the same peek (a sub-task, or the parent from the breadcrumb).
    var open: (UUID) -> Void = { _ in }
    @FocusState private var focused: UUID?
    @State private var focusMinutes = 25
    @Environment(CalendarSync.self) private var calendar
    @State private var editingEvent: EventDraft?
    @State private var newSubtask = ""
    @FocusState private var subtaskFieldFocused: Bool
    @State private var deleting: UUID?

    private var task: TaskItem? { store.tasks.first { $0.id == taskID } }

    var body: some View {
        if let t = task {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack {
                        Button(action: close) { Image(systemName: "sidebar.leading") }.buttonStyle(.borderless).help("إغلاق")
                        if let pid = t.parentID, let parent = store.tasks.first(where: { $0.id == pid }) {
                            Button { open(pid) } label: {
                                Text("↰ \(parent.title.isEmpty ? String(localized: "بدون عنوان") : parent.title)").lineLimit(1)
                            }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).help("العودة إلى المهمة الرئيسية")
                        }
                        Spacer()
                        Menu {
                            if t.parentID != nil {
                                Button("فصلها عن المهمة الرئيسية") { store.setParent(taskID, to: nil) }
                                Divider()
                            }
                            Button("حذف المهمة", role: .destructive) { deleting = taskID }
                        } label: { Image(systemName: "ellipsis") }.menuStyle(.borderlessButton).fixedSize()
                    }
                    TextField("بدون عنوان", text: bind(\.title), axis: .vertical)
                        .font(Typo.heading(28)).textFieldStyle(.plain)
                    properties(t)
                    focusRow(t)
                    Divider()
                    subtasks(t)
                    Divider()
                    blocks(t)
                    Divider()
                    TaskActivityView(taskID: taskID)
                }
                .padding(20)
            }
            .background(.background)
            .popup(item: $editingEvent) { d in EventEditor(draft: d) {} }
            .deleteTaskDialog($deleting) { id in if id == taskID { if let p = t.parentID { open(p) } else { close() } } }
        }
    }

    // MARK: Sub-tasks (real tasks under this one, like Notion's Sub-items)

    private func subtasks(_ t: TaskItem) -> some View {
        let kids = store.subtasks(of: taskID)
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label("المهام الفرعية", systemImage: "list.bullet.indent").font(.callout.weight(.semibold))
                if !kids.isEmpty { SubtaskCount(done: kids.filter { $0.status == .done }.count, total: kids.count) }
            }
            if store.allSubtasksDone(taskID) {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.seal").foregroundStyle(.green)
                    Text("كل المهام الفرعية أُنجزت · أنجز المهمة الرئيسية؟").font(.callout)
                    Spacer(minLength: 4)
                    Button("إنجاز") { store.update(taskID) { $0.status = .done } }.controlSize(.small)
                }
                .padding(8)
                .background(Color.green.opacity(0.1), in: RoundedRectangle(cornerRadius: 8))
            }
            ForEach(Array(kids.enumerated()), id: \.element.id) { i, k in
                HStack(spacing: 8) {
                    StatusDot(status: k.status) { s in store.update(k.id) { $0.status = s } }
                    Button { open(k.id) } label: {
                        Text(k.title.isEmpty ? String(localized: "بدون عنوان") : k.title)
                            .foregroundStyle(k.title.isEmpty || k.status == .done ? .secondary : .primary)
                            .strikethrough(k.status == .done, color: .secondary)
                            .lineLimit(2).multilineTextAlignment(.leading)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if let p = store.subtaskProgress(k.id) { SubtaskCount(done: p.done, total: p.total) }
                    if let d = k.due {
                        DueLabel(date: d, time: k.dueHasTime, open: k.status.isOpen)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(Color.primary.opacity(0.06), in: Capsule())
                    }
                }
                .padding(.vertical, 2)
                .contentShape(Rectangle())
                .draggable(k.id.uuidString)
                .dropDestination(for: String.self) { items, _ in
                    guard let s = items.first, let id = UUID(uuidString: s), id != k.id else { return false }
                    if kids.contains(where: { $0.id == id }) { store.moveSubtask(id, to: i) }
                    else if store.setParent(id, to: taskID) { store.moveSubtask(id, to: i) }
                    return true
                }
                .contextMenu {
                    Button("فتح") { open(k.id) }
                    Button("فصلها عن المهمة الرئيسية") { store.setParent(k.id, to: nil) }
                    Divider()
                    Button("حذف المهمة", role: .destructive) { deleting = k.id }
                }
            }
            HStack(spacing: 8) {
                Image(systemName: "plus").foregroundStyle(.secondary).frame(width: 15)
                TextField("مهمة فرعية", text: $newSubtask)
                    .textFieldStyle(.plain)
                    .focused($subtaskFieldFocused)
                    .onSubmit {
                        let title = newSubtask.trimmingCharacters(in: .whitespaces)
                        guard !title.isEmpty else { return }
                        store.addSubtask(to: taskID, title: title)
                        newSubtask = ""
                        subtaskFieldFocused = true
                    }
            }
            .padding(.top, 2)
        }
    }

    // MARK: Properties

    private func properties(_ t: TaskItem) -> some View {
        Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 10) {
            GridRow {
                Label("في التقويم", systemImage: "calendar.badge.clock").foregroundStyle(.secondary)
                eventLink(t)
            }
            GridRow {
                Label("Due date", systemImage: "calendar").foregroundStyle(.secondary)
                HStack {
                    if t.due != nil {
                        DatePicker("", selection: Binding(get: { t.due ?? .now }, set: { d in store.update(taskID) { $0.due = d } }),
                                   displayedComponents: t.dueHasTime ? [.date, .hourAndMinute] : [.date])
                            .labelsHidden()
                        Toggle("وقت", isOn: bind(\.dueHasTime)).toggleStyle(.checkbox)
                        Button { store.update(taskID) { $0.due = nil } } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                    } else {
                        Button("فارغ") { store.update(taskID) { $0.due = Calendar.current.startOfDay(for: .now) } }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                    }
                }
            }
            GridRow {
                Label("Status", systemImage: "circle.dashed").foregroundStyle(.secondary)
                Menu {
                    ForEach(TaskStatus.allCases) { s in Button(s.title) { store.update(taskID) { $0.status = s } } }
                } label: { StatusPill(status: t.status) }
                .menuStyle(.borderlessButton).fixedSize()
            }
            GridRow {
                Label("المشروع", systemImage: "folder").foregroundStyle(.secondary)
                Menu {
                    Button("بدون") { store.update(taskID) { $0.project = nil } }
                    ForEach(store.projects, id: \.self) { p in Button(p) { store.update(taskID) { $0.project = p } } }
                } label: { Text(t.project ?? String(localized: "فارغ")).foregroundStyle(t.project == nil ? .secondary : .primary) }
                .menuStyle(.borderlessButton).fixedSize()
            }
            if let c = t.completedAt {
                GridRow {
                    Label("أُنجزت", systemImage: "checkmark").foregroundStyle(.secondary)
                    Text(relativeDay(c, time: true)).foregroundStyle(.secondary)
                }
            }
        }
        .font(.callout)
    }

    /// Link the task to a calendar event: an existing one, or a new one created for it.
    @ViewBuilder private func eventLink(_ t: TaskItem) -> some View {
        if let id = t.eventID, let e = calendar.store.event(withIdentifier: id) {
            HStack {
                Circle().fill(Color(cgColor: e.calendar.cgColor)).frame(width: 8, height: 8)
                Text("\(e.title ?? "") · \(relativeDay(e.startDate, time: true))–\(clockFormatter.string(from: e.endDate))").lineLimit(1)
                Button("فتح") { editingEvent = EventDraft(id: id, title: e.title ?? "", start: e.startDate, end: e.endDate, calendarID: e.calendar.calendarIdentifier, notes: e.notes ?? "") }
                Button { store.update(taskID) { $0.eventID = nil } } label: { Image(systemName: "link.badge.plus").symbolRenderingMode(.hierarchical) }
                    .help("إلغاء الربط")
            }
            .buttonStyle(.borderless)
        } else if calendar.authorized {
            Menu("ربط بحدث…") {
                Button("إنشاء حدث لهذه المهمة") { createEvent(t) }
                Divider()
                ForEach(upcomingEvents(), id: \.eventIdentifier) { e in
                    Button("\(e.title ?? "") · \(relativeDay(e.startDate, time: true))") { store.update(taskID) { $0.eventID = e.eventIdentifier } }
                }
            }
            .menuStyle(.borderlessButton).fixedSize()
        } else {
            Button("اسمح بالتقويم") { Task { await calendar.requestAccess() } }.buttonStyle(.link)
        }
    }

    private func upcomingEvents() -> [EKEvent] {
        let now = Date()
        let pred = calendar.store.predicateForEvents(withStart: now.addingTimeInterval(-86_400), end: now.addingTimeInterval(7 * 86_400), calendars: nil)
        return Array(calendar.store.events(matching: pred).filter { !$0.isAllDay && $0.url?.absoluteString.hasPrefix(CalendarSync.marker) != true }.prefix(25))
    }

    private func createEvent(_ t: TaskItem) {
        let e = EKEvent(eventStore: calendar.store)
        let start: Date = {
            if let d = t.due, t.dueHasTime { return d }
            let base = t.due.map { Calendar.current.startOfDay(for: $0).addingTimeInterval(9 * 3600) } ?? Date()
            return Date(timeIntervalSinceReferenceDate: (base.timeIntervalSinceReferenceDate / 1800).rounded(.up) * 1800)
        }()
        e.title = t.title.isEmpty ? String(localized: "مهمة") : t.title
        e.startDate = start; e.endDate = start.addingTimeInterval(3600)
        e.calendar = calendar.store.defaultCalendarForNewEvents
        do {
            try calendar.store.save(e, span: .thisEvent)
            store.update(taskID) { $0.eventID = e.eventIdentifier }
            editingEvent = EventDraft(id: e.eventIdentifier, title: e.title ?? "", start: e.startDate, end: e.endDate, calendarID: e.calendar.calendarIdentifier, notes: "")
        } catch {}
    }

    /// Ties tasks to focus: start a timed focus block and mark the task "In progress".
    private func focusRow(_ t: TaskItem) -> some View {
        HStack {
            Button {
                store.update(taskID) { $0.status = .inProgress }
                focus.startTitle = t.title
                focus.startTaskID = t.id
                focus.showStart = true
            } label: { Label("ابدأ جلسة تركيز على هذه المهمة", systemImage: "scope") }
            .buttonStyle(.bordered)
            Spacer()
        }
    }

    // MARK: Body blocks

    private func blocks(_ t: TaskItem) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(t.blocks) { b in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if b.kind == .check {
                        Toggle("", isOn: blockBind(b.id, \.checked)).toggleStyle(.checkbox).labelsHidden()
                    } else {
                        Image(systemName: "text.alignright").foregroundStyle(.tertiary).font(.caption)
                    }
                    TextField(b.kind == .check ? "بند" : "اكتب ملاحظة…", text: blockBind(b.id, \.text), axis: .vertical)
                        .textFieldStyle(.plain)
                        .strikethrough(b.kind == .check && b.checked, color: .secondary)
                        .foregroundStyle(b.kind == .check && b.checked ? .secondary : .primary)
                        .focused($focused, equals: b.id)
                        .onSubmit { insertAfter(b) }
                    Button { store.update(taskID) { $0.blocks.removeAll { $0.id == b.id } } } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).foregroundStyle(.tertiary).help("حذف السطر")
                }
                .contextMenu {
                    if b.kind == .check {
                        Button("تحويل إلى مهمة فرعية") { store.convertBlockToSubtask(taskID, block: b.id) }
                    }
                    Button("حذف السطر", role: .destructive) { store.update(taskID) { $0.blocks.removeAll { $0.id == b.id } } }
                }
            }
            HStack(spacing: 14) {
                Button { add(.check) } label: { Label("بند", systemImage: "checkmark.square") }
                Button { add(.text) } label: { Label("ملاحظة", systemImage: "text.alignright") }
            }
            .buttonStyle(.borderless).foregroundStyle(.secondary).font(.callout).padding(.top, 4)
        }
    }

    private func add(_ kind: TaskBlock.Kind) {
        let b = TaskBlock(kind: kind)
        store.update(taskID) { $0.blocks.append(b) }
        focused = b.id
    }

    /// Return in a checklist line adds the next line, like Notion.
    private func insertAfter(_ b: TaskBlock) {
        guard b.kind == .check else { return }
        let n = TaskBlock(kind: .check)
        store.update(taskID) { t in
            if let i = t.blocks.firstIndex(where: { $0.id == b.id }) { t.blocks.insert(n, at: i + 1) }
        }
        focused = n.id
    }

    private func bind<T>(_ kp: WritableKeyPath<TaskItem, T>) -> Binding<T> {
        Binding(get: { (task ?? TaskItem(title: ""))[keyPath: kp] }, set: { v in store.update(taskID) { $0[keyPath: kp] = v } })
    }

    private func blockBind<T>(_ id: UUID, _ kp: WritableKeyPath<TaskBlock, T>) -> Binding<T> {
        Binding(
            get: { (task?.blocks.first { $0.id == id } ?? TaskBlock(kind: .text))[keyPath: kp] },
            set: { v in store.update(taskID) { t in if let i = t.blocks.firstIndex(where: { $0.id == id }) { t.blocks[i][keyPath: kp] = v } } }
        )
    }
}
