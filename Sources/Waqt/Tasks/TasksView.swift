import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// «المهام»: a Notion-like database page. Title, view tabs, Filter / Sort / Search / New,
/// then the rows as List, Table or Board. A click opens the task in a side peek.
struct TasksView: View {
    @Environment(TaskStore.self) private var store
    @State private var viewID: UUID?
    @State private var search = ""
    @State private var searching = false
    @State private var opened: UUID?
    @State private var showFilter = false
    @State private var showSort = false
    @State private var renaming: UUID?
    /// Parents opened in the list/table (remembered per task).
    @State private var expanded: Set<UUID> = Set((UserDefaults.standard.stringArray(forKey: "tasksExpanded") ?? []).compactMap(UUID.init))
    @State private var nesting: TaskRef?
    @State private var deleting: UUID?

    private var config: TaskViewConfig { store.views.first { $0.id == viewID } ?? store.views.first ?? TaskViewConfig(name: String(localized: "الكل")) }
    private var rows: [TaskItem] { config.apply(store.tasks, search: search) }
    private var treeRows: [TaskTreeRow] { config.tree(store.tasks, search: search, expanded: expanded) }

    var body: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 0) {
                header
                viewTabs
                Divider()
                content.frame(maxHeight: .infinity)
            }
            .frame(minWidth: 380, maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            if let id = opened, store.tasks.contains(where: { $0.id == id }) {
                Divider()
                TaskDetailView(taskID: id, close: { opened = nil }, open: { opened = $0 })
                    .id(id)
                    .frame(width: 420)
                    .transition(.move(edge: .leading))
            }
        }
        .animation(.easeOut(duration: 0.18), value: opened)
        .onAppear { if viewID == nil { viewID = store.views.first?.id } }
        .onChange(of: expanded) { _, v in UserDefaults.standard.set(v.map(\.uuidString), forKey: "tasksExpanded") }
        .sheet(item: $nesting) { r in ParentPicker(taskID: r.id).environment(store).allStores() }
        .deleteTaskDialog($deleting) { id in if opened == id { opened = nil } }
    }

    // MARK: Header (page title like a Notion page)

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: "checklist").font(.system(size: 26)).foregroundStyle(.blue)
            Text("المهام").screenTitle()
            Spacer()
            Text("\(store.tasks.filter { $0.status.isOpen }.count) مفتوحة · \(store.tasks.filter { $0.status == .done }.count) منجزة")
                .foregroundStyle(.secondary).font(.callout)
        }
        .padding(.horizontal, 20).padding(.top, 16).padding(.bottom, 8)
    }

    // MARK: View tabs + toolbar

    private var viewTabs: some View {
        HStack(spacing: 4) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    ForEach(store.views) { v in tab(v) }
                    Menu {
                        ForEach(TaskViewConfig.Layout.allCases, id: \.self) { l in
                            Button(layoutName(l)) {
                                let v = TaskViewConfig(name: layoutName(l), layout: l)
                                store.views.append(v); viewID = v.id
                            }
                        }
                    } label: { Image(systemName: "plus") }
                    .menuStyle(.borderlessButton).fixedSize().help("عرض جديد")
                }
            }
            Spacer(minLength: 8)
            Button { showFilter.toggle() } label: { Label("تصفية", systemImage: "line.3.horizontal.decrease") }
                .buttonStyle(.borderless)
                .foregroundStyle(filterActive ? Color.blue : Color.secondary)
                .popover(isPresented: $showFilter, arrowEdge: .bottom) { FilterPopover(viewID: config.id).environment(store).allStores() }
            Button { showSort.toggle() } label: { Label("ترتيب", systemImage: "arrow.up.arrow.down") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .popover(isPresented: $showSort, arrowEdge: .bottom) { SortPopover(viewID: config.id).environment(store).allStores() }
            if searching {
                TextField("بحث", text: $search).textFieldStyle(.roundedBorder).frame(width: 160)
                    .onExitCommand { search = ""; searching = false }
            } else {
                Button { searching = true } label: { Image(systemName: "magnifyingglass") }.buttonStyle(.borderless).foregroundStyle(.secondary)
            }
            newButton
        }
        .padding(.horizontal, 16).padding(.vertical, 6)
    }

    private var filterActive: Bool { config.statuses.count != TaskStatus.allCases.count || config.project != nil || config.due != .any }

    private func tab(_ v: TaskViewConfig) -> some View {
        let on = v.id == config.id
        return Button { viewID = v.id } label: {
            Label(v.name, systemImage: layoutIcon(v.layout))
                .padding(.horizontal, 9).padding(.vertical, 4)
                .background(on ? Color.primary.opacity(0.08) : .clear, in: RoundedRectangle(cornerRadius: 6))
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

    private var newButton: some View {
        HStack(spacing: 0) {
            Button("جديد") { opened = store.add() }
                .buttonStyle(.borderedProminent).controlSize(.small)
            Menu {
                Section("القوالب") {
                    ForEach(TaskTemplate.all) { t in Button(t.name) { opened = store.add(template: t) } }
                }
                Divider()
                Button("استيراد من Notion (CSV)…", action: importCSV)
            } label: { Image(systemName: "chevron.down") }
            .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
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
        } else {
            switch config.layout {
            case .list: listLayout
            case .table: tableLayout
            case .board: boardLayout
            }
        }
    }

    private var listLayout: some View {
        List(treeRows) { r in
            let t = r.task
            HStack(spacing: 8) {
                disclosure(r)
                StatusDot(status: t.status) { s in store.update(t.id) { $0.status = s } }
                Text(t.title.isEmpty ? String(localized: "بدون عنوان") : t.title)
                    .foregroundStyle(t.title.isEmpty ? .secondary : .primary)
                    .strikethrough(t.status == .done, color: .secondary)
                if r.hasChildren { SubtaskCount(done: r.doneCount, total: r.childCount) }
                if let p = t.checklistProgress { Text("\(p.done)/\(p.total)").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if let pr = t.project { Text(pr).font(.caption).foregroundStyle(.secondary) }
                if let d = t.due { DueLabel(date: d, time: t.dueHasTime, open: t.status.isOpen) }
                StatusPill(status: t.status)
            }
            .padding(.leading, CGFloat(r.depth) * 22)
            .opacity(r.dimmed ? 0.45 : 1)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onTapGesture { opened = t.id }
            .contextMenu { rowMenu(t) }
            .listRowBackground(opened == t.id ? Color.accentColor.opacity(0.12) : Color.clear)
        }
        .listStyle(.inset)
    }

    /// Chevron on the start side; empty space of the same width keeps titles aligned.
    @ViewBuilder private func disclosure(_ r: TaskTreeRow) -> some View {
        if r.canExpand {
            Button {
                if expanded.contains(r.id) || r.expanded { expanded.remove(r.id) } else { expanded.insert(r.id) }
            } label: {
                Image(systemName: r.expanded ? "chevron.down" : "chevron.forward")
                    .font(.system(size: 10, weight: .semibold)).foregroundStyle(.secondary)
                    .frame(width: 14, height: 14).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(r.expanded ? "إخفاء المهام الفرعية" : "إظهار المهام الفرعية")
        } else {
            Color.clear.frame(width: 14, height: 14)
        }
    }

    @ViewBuilder private func rowMenu(_ t: TaskItem) -> some View {
        Button("فتح") { opened = t.id }
        Button("إضافة مهمة فرعية") {
            if let id = store.addSubtask(to: t.id) { expanded.insert(t.id); opened = id }
        }
        Divider()
        Button("تحويل إلى مهمة فرعية…") { nesting = TaskRef(id: t.id) }
        if t.parentID != nil {
            Button("فصلها عن المهمة الرئيسية") { store.setParent(t.id, to: nil) }
        }
        Divider()
        Button("حذف المهمة", role: .destructive) { deleting = t.id }
    }

    private var tableLayout: some View {
        Table(treeRows, selection: Binding(get: { opened }, set: { opened = $0 })) {
            TableColumn("اسم المهمة") { r in
                HStack(spacing: 6) {
                    disclosure(r)
                    Text(r.task.title.isEmpty ? String(localized: "بدون عنوان") : r.task.title)
                    if r.hasChildren { SubtaskCount(done: r.doneCount, total: r.childCount) }
                }
                .padding(.leading, CGFloat(r.depth) * 18)
                .opacity(r.dimmed ? 0.45 : 1)
            }.width(min: 180, ideal: 280)
            TableColumn("Due date") { r in if let d = r.task.due { DueLabel(date: d, time: r.task.dueHasTime, open: r.task.status.isOpen) } }.width(min: 90, ideal: 110)
            TableColumn("Status") { r in StatusPill(status: r.task.status) }.width(min: 90, ideal: 110)
            TableColumn("المشروع") { r in Text(r.task.project ?? "").foregroundStyle(.secondary) }.width(min: 80, ideal: 120)
        }
        .contextMenu(forSelectionType: UUID.self) { ids in
            if let id = ids.first, let t = store.tasks.first(where: { $0.id == id }) { rowMenu(t) }
        }
    }

    private var boardLayout: some View {
        ScrollView([.horizontal, .vertical]) {
            HStack(alignment: .top, spacing: 12) {
                ForEach(TaskStatus.allCases.filter { config.statuses.contains($0) }) { s in
                    let col = rows.filter { $0.status == s }
                    VStack(alignment: .leading, spacing: 8) {
                        HStack { StatusPill(status: s); Text("\(col.count)").foregroundStyle(.secondary) }
                        ForEach(col) { t in
                            VStack(alignment: .leading, spacing: 4) {
                                if let pid = t.parentID, let parent = store.tasks.first(where: { $0.id == pid }) {
                                    Text("↳ \(parent.title.isEmpty ? String(localized: "بدون عنوان") : parent.title)")
                                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                                }
                                Text(t.title.isEmpty ? String(localized: "بدون عنوان") : t.title).fontWeight(.medium)
                                HStack {
                                    if let d = t.due { DueLabel(date: d, time: t.dueHasTime, open: t.status.isOpen) }
                                    if let p = store.subtaskProgress(t.id) { SubtaskCount(done: p.done, total: p.total) }
                                    if let p = t.checklistProgress { Text("☑ \(p.done)/\(p.total)").font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.background, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(opened == t.id ? Color.accentColor : Color.primary.opacity(0.08)))
                            .onTapGesture { opened = t.id }
                            .contextMenu { rowMenu(t) }
                            .draggable(t.id.uuidString)
                        }
                        Button { let id = store.add(status: s); opened = id } label: { Label("جديد", systemImage: "plus") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .frame(width: 250, alignment: .topLeading)
                    .background(s.color.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
                    .dropDestination(for: String.self) { items, _ in
                        for i in items { if let id = UUID(uuidString: i) { store.update(id) { $0.status = s } } }
                        return true
                    }
                }
            }
            .padding(16)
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

    private func importCSV() {
        let p = NSOpenPanel(); p.allowedContentTypes = [.commaSeparatedText]
        guard p.runModal() == .OK, let u = p.url, let s = try? String(contentsOf: u, encoding: .utf8) else { return }
        _ = store.importNotionCSV(s)
    }
}

// MARK: - Small pieces

struct TaskRef: Identifiable { let id: UUID }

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
        .help("المهام الفرعية المنجزة")
    }
}

/// «تحويل إلى مهمة فرعية…»: pick the task it goes under (not itself, not one of its own sub-tasks).
struct ParentPicker: View {
    @Environment(TaskStore.self) private var store
    @Environment(\.dismiss) private var dismiss
    let taskID: UUID
    @State private var query = ""

    var body: some View {
        let candidates = store.tasks.filter { store.canNest(taskID, under: $0.id) && $0.id != store.tasks.first { $0.id == taskID }?.parentID }
            .filter { query.isEmpty || $0.title.localizedCaseInsensitiveContains(query) }
            .sorted { ($0.status.isOpen ? 0 : 1, $1.createdAt) < ($1.status.isOpen ? 0 : 1, $0.createdAt) }
        VStack(alignment: .leading, spacing: 10) {
            Text("تحويل إلى مهمة فرعية").font(.headline)
            Text("اختر المهمة الرئيسية:").foregroundStyle(.secondary).font(.callout)
            TextField("بحث", text: $query).textFieldStyle(.roundedBorder)
            List(candidates) { t in
                Button {
                    store.setParent(taskID, to: t.id); dismiss()
                } label: {
                    HStack {
                        Circle().fill(t.status.color).frame(width: 7, height: 7)
                        Text(t.title.isEmpty ? String(localized: "بدون عنوان") : t.title).lineLimit(1)
                        Spacer()
                        if let p = t.project { Text(p).font(.caption).foregroundStyle(.secondary) }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .listStyle(.inset)
            .overlay { if candidates.isEmpty { Text("لا توجد نتائج").foregroundStyle(.secondary) } }
            HStack { Spacer(); Button("إلغاء") { dismiss() }.keyboardShortcut(.cancelAction) }
        }
        .padding(16)
        .frame(width: 380, height: 440)
        .environment(\.layoutDirection, AppLanguage.direction)
    }
}

extension View {
    /// Deletes the task in `id`. If it has sub-tasks, asks whether to delete them too or keep them as top-level tasks.
    func deleteTaskDialog(_ id: Binding<UUID?>, deleted: @escaping (UUID) -> Void = { _ in }) -> some View {
        modifier(DeleteTaskDialog(id: id, deleted: deleted))
    }
}

private struct DeleteTaskDialog: ViewModifier {
    @Environment(TaskStore.self) private var store
    @Binding var id: UUID?
    let deleted: (UUID) -> Void

    func body(content: Content) -> some View {
        let count = id.map { store.hierarchy.descendants(of: $0).count } ?? 0
        content
            .onChange(of: id) { _, v in
                if let v, store.hierarchy.descendants(of: v).isEmpty { store.delete(v); deleted(v); id = nil }
            }
            .confirmationDialog("حذف المهمة", isPresented: Binding(get: { id != nil && count > 0 }, set: { if !$0 { id = nil } })) {
                Button("حذف المهمة ومهامها الفرعية", role: .destructive) {
                    if let v = id { store.delete(v, withSubtasks: true); deleted(v) }; id = nil
                }
                Button("حذفها وإبقاء المهام الفرعية") {
                    if let v = id { store.delete(v, withSubtasks: false); deleted(v) }; id = nil
                }
                Button("إلغاء", role: .cancel) { id = nil }
            } message: {
                Text("لهذه المهمة \(count) مهام فرعية. هل تحذفها أيضًا أم تبقيها مهامًا رئيسية؟")
            }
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

/// Click to mark done / not done; menu for the other states.
struct StatusDot: View {
    let status: TaskStatus
    let set: (TaskStatus) -> Void
    var body: some View {
        Button { set(status == .done ? .notStarted : .done) } label: {
            Image(systemName: status == .done ? "checkmark.circle.fill" : (status == .inProgress ? "circle.lefthalf.filled" : "circle"))
                .foregroundStyle(status == .done ? .green : status.color)
                .font(.system(size: 15))
        }
        .buttonStyle(.plain)
        .help(status == .done ? "إعادة فتح المهمة" : "تم الإنجاز")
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

struct FilterPopover: View {
    @Environment(TaskStore.self) private var store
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
                    Picker("", selection: $store.views[i].due) {
                        Text("أي وقت").tag(TaskViewConfig.DueFilter.any)
                        Text("اليوم").tag(TaskViewConfig.DueFilter.today)
                        Text("هذا الأسبوع").tag(TaskViewConfig.DueFilter.week)
                        Text("متأخرة").tag(TaskViewConfig.DueFilter.overdue)
                        Text("بدون موعد").tag(TaskViewConfig.DueFilter.none)
                    }.labelsHidden()
                }
                Section("المشروع") {
                    Picker("", selection: $store.views[i].project) {
                        Text("كل المشاريع").tag(String?.none)
                        ForEach(store.projects, id: \.self) { Text($0).tag(Optional($0)) }
                    }.labelsHidden()
                }
                Button("مسح التصفية") { store.views[i].statuses = Set(TaskStatus.allCases); store.views[i].due = .any; store.views[i].project = nil }
            }
            .formStyle(.grouped).frame(width: 280, height: 420)
            .environment(\.layoutDirection, AppLanguage.direction)
        }
    }
}

struct SortPopover: View {
    @Environment(TaskStore.self) private var store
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
            .formStyle(.grouped).frame(width: 280)
            .environment(\.layoutDirection, AppLanguage.direction)
        }
    }
}
