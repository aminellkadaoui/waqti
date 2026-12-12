import SwiftUI

/// A task opened as a page, like Notion: big title, properties, then notes and checklist.
/// Changes save as you type.
struct TaskDetailView: View {
    @Environment(TaskStore.self) private var store
    @Environment(FocusStore.self) private var focus
    @Environment(\.dismiss) private var dismiss
    let taskID: UUID
    @FocusState private var focused: UUID?
    @State private var confirmDelete = false

    private var task: TaskItem? { store.tasks.first { $0.id == taskID } }

    var body: some View {
        if let t = task {
            Form {
                Section {
                    TextField("بدون عنوان", text: bind(\.title), axis: .vertical)
                        .font(Typo.heading(26))
                }
                properties(t)
                Section {
                    Button {
                        store.update(taskID) { $0.status = .inProgress }
                        focus.startTitle = t.title
                        focus.startTaskID = t.id
                        focus.showStart = true
                    } label: { Label("ابدأ جلسة تركيز على هذه المهمة", systemImage: "scope") }
                }
                blocks(t)
                Section {
                    Button("حذف المهمة", role: .destructive) { confirmDelete = true }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("حذف المهمة", isPresented: $confirmDelete) {
                Button("حذف", role: .destructive) { store.delete(taskID); dismiss() }
            }
        } else {
            ContentUnavailableView("لا توجد مهام هنا", systemImage: "checklist")
        }
    }

    // MARK: Properties

    private func properties(_ t: TaskItem) -> some View {
        Section {
            HStack {
                Label("Status", systemImage: "circle.dashed").foregroundStyle(.secondary)
                Spacer()
                Menu {
                    ForEach(TaskStatus.allCases) { s in Button(s.title) { store.update(taskID) { $0.status = s } } }
                } label: { StatusPill(status: t.status) }
            }
            if t.due != nil {
                DatePicker(selection: Binding(get: { t.due ?? .now }, set: { d in store.update(taskID) { $0.due = d } }),
                           displayedComponents: t.dueHasTime ? [.date, .hourAndMinute] : [.date]) {
                    Label("Due date", systemImage: "calendar").foregroundStyle(.secondary)
                }
                Toggle("وقت", isOn: bind(\.dueHasTime))
                Button("مسح الموعد", role: .destructive) { store.update(taskID) { $0.due = nil } }
            } else {
                HStack {
                    Label("Due date", systemImage: "calendar").foregroundStyle(.secondary)
                    Spacer()
                    Button("فارغ") { store.update(taskID) { $0.due = Calendar.current.startOfDay(for: .now) } }
                        .foregroundStyle(.secondary)
                }
            }
            HStack {
                Label("المشروع", systemImage: "folder").foregroundStyle(.secondary)
                Spacer()
                Menu {
                    Button("بدون") { store.update(taskID) { $0.project = nil } }
                    ForEach(store.projects, id: \.self) { p in Button(p) { store.update(taskID) { $0.project = p } } }
                } label: { Text(t.project ?? String(localized: "فارغ")).foregroundStyle(t.project == nil ? .secondary : .primary) }
            }
            if let c = t.completedAt {
                HStack {
                    Label("أُنجزت", systemImage: "checkmark").foregroundStyle(.secondary)
                    Spacer()
                    Text(relativeDay(c, time: true)).foregroundStyle(.secondary)
                }
            }
        }
    }

    // MARK: Body blocks

    private func blocks(_ t: TaskItem) -> some View {
        Section {
            ForEach(t.blocks) { b in
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    if b.kind == .check {
                        Button { store.update(taskID) { t in if let i = t.blocks.firstIndex(where: { $0.id == b.id }) { t.blocks[i].checked.toggle() } } } label: {
                            Image(systemName: b.checked ? "checkmark.square.fill" : "square")
                                .foregroundStyle(b.checked ? .green : .secondary)
                        }
                        .buttonStyle(.plain)
                    } else {
                        Image(systemName: "text.alignright").foregroundStyle(.tertiary).font(.caption)
                    }
                    // Checklist lines are single-line so Return adds the next line (like Notion); notes wrap.
                    TextField(b.kind == .check ? "مهمة فرعية" : "اكتب ملاحظة…", text: blockBind(b.id, \.text), axis: b.kind == .check ? .horizontal : .vertical)
                        .submitLabel(b.kind == .check ? .next : .return)
                        .strikethrough(b.kind == .check && b.checked, color: .secondary)
                        .foregroundStyle(b.kind == .check && b.checked ? .secondary : .primary)
                        .focused($focused, equals: b.id)
                        .onSubmit { insertAfter(b) }
                }
            }
            .onDelete { idx in
                let ids = idx.map { t.blocks[$0].id }
                store.update(taskID) { $0.blocks.removeAll { ids.contains($0.id) } }
            }
            HStack(spacing: 18) {
                Button { add(.check) } label: { Label("مهمة فرعية", systemImage: "checkmark.square") }
                Button { add(.text) } label: { Label("ملاحظة", systemImage: "text.alignright") }
            }
            .buttonStyle(.borderless).font(.callout)
        } header: {
            if let p = t.checklistProgress { Text(verbatim: "☑ \(p.done)/\(p.total)") }
        }
    }

    private func add(_ kind: TaskBlock.Kind) {
        let b = TaskBlock(kind: kind)
        store.update(taskID) { $0.blocks.append(b) }
        focused = b.id
    }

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
