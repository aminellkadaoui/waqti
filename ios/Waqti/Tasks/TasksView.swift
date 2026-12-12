import SwiftUI
import UniformTypeIdentifiers

/// «المهام»: the Mac's Notion-like database on the phone. View tabs (the same saved views),
/// filter, sort, search, New + templates, List or Board. Tap a task to open its page.
struct TasksView: View {
    @Environment(TaskStore.self) private var store
    @State private var viewID: UUID?
    @State private var search = ""
    @State private var path: [UUID] = []
    @State private var showFilter = false
    @State private var showSort = false
    @State private var importing = false

    private var config: TaskViewConfig { store.views.first { $0.id == viewID } ?? store.views.first ?? TaskViewConfig(name: String(localized: "الكل")) }
    private var rows: [TaskItem] { config.apply(store.tasks, search: search) }
    /// List rows: sub-tasks indented under their parent (all open on the phone).
    private var treeRows: [TaskTreeRow] { config.tree(store.tasks, search: search, expanded: Set(store.tasks.compactMap(\.parentID))) }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                viewTabs
                content.frame(maxHeight: .infinity)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("المهام")
            .searchable(text: $search, prompt: Text("بحث"))
            .toolbar {
                ToolbarItem(placement: .topBarLeading) { SettingsButton() }
                ToolbarItemGroup(placement: .primaryAction) {
                    Button { showFilter = true } label: { Label("تصفية", systemImage: "line.3.horizontal.decrease") }
                        .tint(filterActive ? .blue : .secondary)
                    Button { showSort = true } label: { Label("ترتيب", systemImage: "arrow.up.arrow.down") }
                    newMenu
                }
            }
            .navigationDestination(for: UUID.self) { id in TaskDetailView(taskID: id) }
            .sheet(isPresented: $showFilter) { NavigationStack { FilterSheet(viewID: config.id) }.presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showSort) { NavigationStack { SortSheet(viewID: config.id) }.presentationDetents([.medium]) }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText]) { r in
                if case .success(let u) = r {
                    let a = u.startAccessingSecurityScopedResource()
                    defer { if a { u.stopAccessingSecurityScopedResource() } }
                    if let s = try? String(contentsOf: u, encoding: .utf8) { _ = store.importNotionCSV(s) }
                }
            }
            .onAppear { if viewID == nil { viewID = store.views.first?.id } }
        }
    }

    // MARK: View tabs

    private var viewTabs: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("\(store.tasks.filter { $0.status.isOpen }.count) مفتوحة · \(store.tasks.filter { $0.status == .done }.count) منجزة")
                .foregroundStyle(.secondary).font(.callout).padding(.horizontal)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    ForEach(store.views) { v in tab(v) }
                    Menu {
                        ForEach(TaskViewConfig.Layout.allCases, id: \.self) { l in
                            Button(layoutName(l)) {
                                let v = TaskViewConfig(name: layoutName(l), layout: l)
                                store.views.append(v); viewID = v.id
                            }
                        }
                    } label: { Image(systemName: "plus").padding(8) }
                }
                .padding(.horizontal)
            }
        }
        .padding(.vertical, 6)
    }

    private var filterActive: Bool { config.statuses.count != TaskStatus.allCases.count || config.project != nil || config.due != .any }

    private func tab(_ v: TaskViewConfig) -> some View {
        let on = v.id == config.id
        return Button { viewID = v.id } label: {
            Label(v.name, systemImage: layoutIcon(v.layout))
                .padding(.horizontal, 10).padding(.vertical, 6)
                .background(on ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 8))
                .fontWeight(on ? .semibold : .regular)
        }
        .buttonStyle(.plain)
        .contextMenu {
            ForEach(TaskViewConfig.Layout.allCases, id: \.self) { l in
                Button("اعرضه كـ\(layoutName(l))") { mutateView(v.id) { $0.layout = l } }
            }
            Divider()
            Button("حذف العرض", role: .destructive) {
                guard store.views.count > 1 else { return }
                store.views.removeAll { $0.id == v.id }; viewID = store.views.first?.id
            }
        }
    }

    private var newMenu: some View {
        Menu {
            Button { path.append(store.add()) } label: { Label("جديد", systemImage: "plus") }
            Section("القوالب") {
                ForEach(TaskTemplate.all) { t in Button(t.name) { path.append(store.add(template: t)) } }
            }
            Divider()
            Button("استيراد من Notion (CSV)…") { importing = true }
        } label: {
            Label("جديد", systemImage: "plus.circle.fill")
        } primaryAction: {
            path.append(store.add())
        }
    }

    // MARK: Content

    @ViewBuilder private var content: some View {
        if rows.isEmpty {
            ContentUnavailableView {
                Label(search.isEmpty ? "لا توجد مهام هنا" : "لا توجد نتائج", systemImage: "checklist")
            } description: {
                Text(search.isEmpty ? "اضغط «جديد» لإضافة مهمة، أو غيّر التصفية." : "جرّب كلمة أخرى.")
            }
        } else if config.layout == .board {
            boardLayout
        } else {
            listLayout
        }
    }

    private var listLayout: some View {
        List {
            ForEach(treeRows) { r in
                let t = r.task
                NavigationLink(value: t.id) { TaskRow(task: t, depth: r.depth, dimmed: r.dimmed) }
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { store.delete(t.id) } label: { Label("حذف", systemImage: "trash") }
                    }
                    .swipeActions(edge: .leading) {
                        Button { store.update(t.id) { $0.status = t.status == .done ? .notStarted : .done } } label: {
                            Label("تم الإنجاز", systemImage: "checkmark")
                        }.tint(.green)
                    }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var boardLayout: some View {
        ScrollView(.horizontal) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(TaskStatus.allCases.filter { config.statuses.contains($0) }) { s in
                    let col = rows.filter { $0.status == s }
                    ScrollView {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack { StatusPill(status: s); Text(verbatim: "\(col.count)").foregroundStyle(.secondary) }
                            ForEach(col) { t in
                                NavigationLink(value: t.id) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        if let pid = t.parentID, let parent = store.tasks.first(where: { $0.id == pid }) {
                                            Text("↳ \(parent.title.isEmpty ? String(localized: "بدون عنوان") : parent.title)")
                                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                        }
                                        Text(t.title.isEmpty ? String(localized: "بدون عنوان") : t.title).fontWeight(.medium)
                                            .multilineTextAlignment(.leading)
                                        HStack {
                                            if let d = t.due { DueLabel(date: d, time: t.dueHasTime, open: t.status.isOpen) }
                                            if let p = t.checklistProgress { Text(verbatim: "☑ \(p.done)/\(p.total)").font(.caption).foregroundStyle(.secondary) }
                                        }
                                    }
                                    .padding(10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 8))
                                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.08)))
                                }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    ForEach(TaskStatus.allCases) { st in Button(st.title) { store.update(t.id) { $0.status = st } } }
                                }
                                .draggable(t.id.uuidString)
                            }
                            Button { path.append(store.add(status: s)) } label: { Label("جديد", systemImage: "plus") }
                                .foregroundStyle(.secondary)
                        }
                        .padding(10)
                    }
                    .frame(width: 270)
                    .background(s.color.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                    .dropDestination(for: String.self) { items, _ in
                        for i in items { if let id = UUID(uuidString: i) { store.update(id) { $0.status = s } } }
                        return true
                    }
                }
            }
            .padding()
        }
    }

    // MARK: Helpers

    private func mutateView(_ id: UUID, _ change: (inout TaskViewConfig) -> Void) {
        guard let i = store.views.firstIndex(where: { $0.id == id }) else { return }
        change(&store.views[i])
    }

    private func layoutName(_ l: TaskViewConfig.Layout) -> String {
        switch l { case .list: String(localized: "قائمة"); case .table: String(localized: "جدول"); case .board: String(localized: "لوحة") }
    }
    private func layoutIcon(_ l: TaskViewConfig.Layout) -> String {
        switch l { case .list: "list.bullet"; case .table: "tablecells"; case .board: "rectangle.split.3x1" }
    }
}

struct TaskRow: View {
    @Environment(TaskStore.self) private var store
    let task: TaskItem
    var depth = 0
    var dimmed = false
    var body: some View {
        let t = task
        HStack(spacing: 10) {
            StatusDot(status: t.status) { s in store.update(t.id) { $0.status = s } }
            VStack(alignment: .leading, spacing: 3) {
                Text(t.title.isEmpty ? String(localized: "بدون عنوان") : t.title)
                    .foregroundStyle(t.title.isEmpty ? .secondary : .primary)
                    .strikethrough(t.status == .done, color: .secondary)
                HStack(spacing: 8) {
                    StatusPill(status: t.status)
                    if let d = t.due { DueLabel(date: d, time: t.dueHasTime, open: t.status.isOpen) }
                    if let p = store.subtaskProgress(t.id) { SubtaskCount(done: p.done, total: p.total) }
                    if let p = t.checklistProgress { Text(verbatim: "\(p.done)/\(p.total)").font(.caption).foregroundStyle(.secondary) }
                    if let pr = t.project { Text(pr).font(.caption).foregroundStyle(.secondary) }
                }
            }
        }
        .padding(.leading, CGFloat(depth) * 20)
        .opacity(dimmed ? 0.45 : 1)
        .padding(.vertical, 2)
    }
}

// MARK: - Small pieces (same as the Mac)

/// Small «2/5» next to a parent task: sub-tasks done / all.
struct SubtaskCount: View {
    let done: Int
    let total: Int
    var body: some View {
        HStack(spacing: 3) {
            Image(systemName: "list.bullet.indent")
            Text(verbatim: "\(done)/\(total)").monospacedDigit()
        }
        .font(.caption).foregroundStyle(done == total ? .green : .secondary)
    }
}

struct StatusPill: View {
    let status: TaskStatus
    var body: some View {
        HStack(spacing: 5) {
            Circle().fill(status.color).frame(width: 7, height: 7)
            Text(status.title).font(.caption.weight(.medium))
        }
        .padding(.horizontal, 8).padding(.vertical, 2)
        .background(status.color.opacity(0.16), in: Capsule())
    }
}

struct StatusDot: View {
    let status: TaskStatus
    let set: (TaskStatus) -> Void
    var body: some View {
        Button { set(status == .done ? .notStarted : .done) } label: {
            Image(systemName: status == .done ? "checkmark.circle.fill" : (status == .inProgress ? "circle.lefthalf.filled" : "circle"))
                .foregroundStyle(status == .done ? .green : status.color)
                .font(.system(size: 22))
        }
        .buttonStyle(.plain)
    }
}

struct DueLabel: View {
    let date: Date
    let time: Bool
    let open: Bool
    var body: some View {
        let overdue = open && date < Calendar.current.startOfDay(for: .now)
        Text(relativeDay(date, time: time)).font(.caption).monospacedDigit()
            .foregroundStyle(overdue ? .red : .secondary)
    }
}

struct FilterSheet: View {
    @Environment(TaskStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let viewID: UUID
    var body: some View {
        if let i = store.views.firstIndex(where: { $0.id == viewID }) {
            @Bindable var store = store
            Form {
                Section("الحالة") {
                    ForEach(TaskStatus.allCases) { s in
                        Toggle(isOn: Binding(get: { store.views[i].statuses.contains(s) },
                                             set: { on in if on { store.views[i].statuses.insert(s) } else { store.views[i].statuses.remove(s) } })) {
                            StatusPill(status: s)
                        }
                    }
                }
                Section("الموعد") {
                    Picker("الموعد", selection: $store.views[i].due) {
                        Text("أي وقت").tag(TaskViewConfig.DueFilter.any)
                        Text("اليوم").tag(TaskViewConfig.DueFilter.today)
                        Text("هذا الأسبوع").tag(TaskViewConfig.DueFilter.week)
                        Text("متأخرة").tag(TaskViewConfig.DueFilter.overdue)
                        Text("بدون موعد").tag(TaskViewConfig.DueFilter.none)
                    }
                }
                Section("المشروع") {
                    Picker("المشروع", selection: $store.views[i].project) {
                        Text("كل المشاريع").tag(String?.none)
                        ForEach(store.projects, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                }
                Button("مسح التصفية") { store.views[i].statuses = Set(TaskStatus.allCases); store.views[i].due = .any; store.views[i].project = nil }
            }
            .navigationTitle("تصفية").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
            .environment(\.layoutDirection, AppLanguage.direction)
        }
    }
}

struct SortSheet: View {
    @Environment(TaskStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let viewID: UUID
    var body: some View {
        if let i = store.views.firstIndex(where: { $0.id == viewID }) {
            @Bindable var store = store
            Form {
                Picker("الترتيب حسب", selection: $store.views[i].sort) {
                    Text("تاريخ الإضافة").tag(TaskViewConfig.SortKey.created)
                    Text("الموعد").tag(TaskViewConfig.SortKey.due)
                    Text("الاسم").tag(TaskViewConfig.SortKey.title)
                    Text("الحالة").tag(TaskViewConfig.SortKey.status)
                }
                Picker("الاتجاه", selection: $store.views[i].ascending) {
                    Text("تصاعدي").tag(true); Text("تنازلي").tag(false)
                }.pickerStyle(.segmented)
            }
            .navigationTitle("ترتيب").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("تم") { dismiss() } } }
            .environment(\.layoutDirection, AppLanguage.direction)
        }
    }
}
