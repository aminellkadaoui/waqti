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

    private var config: TaskViewConfig { store.views.first { $0.id == viewID } ?? store.views.first ?? TaskViewConfig(name: String(localized: "الكل")) }
    private var rows: [TaskItem] { config.apply(store.tasks, search: search) }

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
                TaskDetailView(taskID: id) { opened = nil }
                    .frame(width: 420)
                    .transition(.move(edge: .leading))
            }
        }
        .animation(.easeOut(duration: 0.18), value: opened)
        .onAppear { if viewID == nil { viewID = store.views.first?.id } }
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
                .popover(isPresented: $showFilter, arrowEdge: .bottom) { FilterPopover(viewID: config.id).environment(store) }
            Button { showSort.toggle() } label: { Label("ترتيب", systemImage: "arrow.up.arrow.down") }
                .buttonStyle(.borderless).foregroundStyle(.secondary)
                .popover(isPresented: $showSort, arrowEdge: .bottom) { SortPopover(viewID: config.id).environment(store) }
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
        List(rows) { t in
            HStack(spacing: 10) {
                StatusDot(status: t.status) { s in store.update(t.id) { $0.status = s } }
                Text(t.title.isEmpty ? String(localized: "بدون عنوان") : t.title)
                    .foregroundStyle(t.title.isEmpty ? .secondary : .primary)
                    .strikethrough(t.status == .done, color: .secondary)
                if let p = t.checklistProgress { Text("\(p.done)/\(p.total)").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if let pr = t.project { Text(pr).font(.caption).foregroundStyle(.secondary) }
                if let d = t.due { DueLabel(date: d, time: t.dueHasTime, open: t.status.isOpen) }
                StatusPill(status: t.status)
            }
            .padding(.vertical, 3)
            .contentShape(Rectangle())
            .onTapGesture { opened = t.id }
            .listRowBackground(opened == t.id ? Color.accentColor.opacity(0.12) : Color.clear)
        }
        .listStyle(.inset)
    }

    private var tableLayout: some View {
        Table(rows, selection: Binding(get: { opened }, set: { opened = $0 })) {
            TableColumn("اسم المهمة") { t in Text(t.title.isEmpty ? String(localized: "بدون عنوان") : t.title) }.width(min: 180, ideal: 280)
            TableColumn("Due date") { t in if let d = t.due { DueLabel(date: d, time: t.dueHasTime, open: t.status.isOpen) } }.width(min: 90, ideal: 110)
            TableColumn("Status") { t in StatusPill(status: t.status) }.width(min: 90, ideal: 110)
            TableColumn("المشروع") { t in Text(t.project ?? "").foregroundStyle(.secondary) }.width(min: 80, ideal: 120)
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
                                Text(t.title.isEmpty ? String(localized: "بدون عنوان") : t.title).fontWeight(.medium)
                                HStack {
                                    if let d = t.due { DueLabel(date: d, time: t.dueHasTime, open: t.status.isOpen) }
                                    if let p = t.checklistProgress { Text("☑ \(p.done)/\(p.total)").font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(.background, in: RoundedRectangle(cornerRadius: 8))
                            .overlay(RoundedRectangle(cornerRadius: 8).stroke(opened == t.id ? Color.accentColor : Color.primary.opacity(0.08)))
                            .onTapGesture { opened = t.id }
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
