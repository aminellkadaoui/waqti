import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Cold Turkey-style Blocks screen: one card per block that reads like a sentence
/// (name · switch / sites · schedule · break · lock · prayer), each part opens its own sheet.
struct BlocksView: View {
    @Environment(BlockEngine.self) private var engine
    @Environment(BlockerService.self) private var service

    enum Tab: String, CaseIterable { case blocks = "المواقع والتطبيقات", freeze = "تجميد الجهاز"
        var title: String { self == .blocks ? String(localized: "المواقع والتطبيقات") : String(localized: "تجميد الجهاز") }
    }
    enum SheetKind: Identifiable {
        case editor(UUID), schedule(UUID), lock(UUID), breaks(UUID), unlock(UUID), wizard, extensionHelp
        var id: String { "\(self)" }
    }

    @State private var tab: Tab = .blocks
    @State private var sheet: SheetKind?
    @State private var unlocked: Set<UUID> = []
    @State private var alert: String?
    private let bridge = ExtensionBridge.shared

    /// Any list with page rules (and the extension never talked to the app): say how to install it.
    private var needsExtension: Bool {
        !bridge.installed && engine.presets.contains { $0.webRules.needsExtension }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !service.installed { serviceBanner }
            if needsExtension && tab == .blocks { extensionBanner }
            switch tab {
            case .blocks: blockList
            case .freeze: FreezePane()
            }
            Divider()
            footer
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.title) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 280)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { sheet = .wizard } label: { Label("أنشئ قائمة بمساعدة الذكاء الاصطناعي", systemImage: "sparkles") }
                    .help("أنشئ قائمة بمساعدة الذكاء الاصطناعي")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { addBlock() } label: { Label("حظر جديد", systemImage: "plus") }
            }
        }
        .sheet(item: $sheet) { s in sheetView(s).environment(engine).environment(\.layoutDirection, AppLanguage.direction) }
        .task {
            // `--open-block-editor <name>` / `--open-block-wizard` (hidden, with --snapshot): open a sheet for screenshots.
            let a = CommandLine.arguments
            if AppDelegate.snapshotRun, a.contains("--demo-preset") { engine.addDemoPreset() }
            if let i = a.firstIndex(of: "--open-block-editor"), i + 1 < a.count, let b = engine.blocks.first(where: { $0.name == a[i + 1] }) ?? engine.presets.first { sheet = .editor(b.id) }
            if a.contains("--open-block-wizard") { sheet = .wizard }
        }
        .alert(alert ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) { Button("حسنًا") {} }
    }

    // MARK: List

    private var blockList: some View {
        ScrollView {
            VStack(spacing: 10) {
                if engine.blocks.isEmpty {
                    ContentUnavailableView {
                        Label("لا يوجد لديك أي حظر", systemImage: "hand.raised")
                    } description: {
                        Text("أنشئ أول حظر: ضع فيه المواقع والتطبيقات التي تشتّتك، وحدّد متى يعمل.")
                    } actions: {
                        Button("حظر جديد") { addBlock() }.buttonStyle(.borderedProminent)
                    }
                    .padding(.top, 40)
                }
                if !engine.blocks.isEmpty {
                    Text("كل قائمة تصلح أيضًا «قائمة حظر» لجلسة تركيز: اخترها عند بدء الجلسة، فتعمل طوال الجلسة فقط، حتى لو كانت مطفأة هنا.")
                        .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                }
                ForEach(sortedBlocks) { b in card(b) }
                if !engine.blocks.isEmpty {
                    Button { addBlock() } label: { Label("إضافة حظر جديد", systemImage: "plus.circle") }
                        .buttonStyle(.borderless).padding(.top, 4)
                }
            }
            .padding(16)
        }
    }

    /// Blocks that are on go to the top, like Cold Turkey.
    private var sortedBlocks: [BlockList] {
        engine.blocks.sorted { a, b in (a.enabled ? 0 : 1, a.name) < (b.enabled ? 0 : 1, b.name) }
    }

    private func card(_ b: BlockList) -> some View {
        let live = engine.active.contains { $0.id == b.id }
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(b.name).font(.headline)
                if live { Text("يعمل الآن").font(.caption.weight(.semibold)).padding(.horizontal, 7).padding(.vertical, 2).background(.green.opacity(0.2), in: Capsule()) }
                else if b.enabled { Text("في انتظار وقته").font(.caption).foregroundStyle(.secondary) }
                Spacer()
                if b.lock.kind != .none && b.enabled { Image(systemName: "lock.fill").foregroundStyle(.secondary).help(b.lock.label) }
                Toggle("", isOn: Binding(get: { b.enabled }, set: { setEnabled(b, $0) })).toggleStyle(.switch).labelsHidden()
            }
            HStack(spacing: 6) {
                chip("globe", whatLabel(b)) { open(.editor(b.id), b) }
                chip(b.schedule.mode == .calendar ? "calendar" : "clock", b.schedule.label) { open(.schedule(b.id), b) }
                chip("cup.and.saucer", b.breakRule.label) { open(.breaks(b.id), b) }
                chip(b.lock.kind == .none ? "lock.open" : "lock", b.lock.label) { open(.lock(b.id), b) }
                chip("moon.stars", b.prayerPauseMinutes > 0 ? String(localized: "يتوقف \(b.prayerPauseMinutes) د عند الأذان") : String(localized: "يستمر وقت الصلاة")) { open(.breaks(b.id), b) }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
        .overlay(alignment: .leading) {
            if b.enabled { Rectangle().fill(live ? Color.green : Color.secondary.opacity(0.4)).frame(width: 3).clipShape(RoundedRectangle(cornerRadius: 2)) }
        }
        .contextMenu {
            Button("تعديل الاسم والمحتوى…") { open(.editor(b.id), b) }
            Button("تصدير ملف…") { BlockListExport.save(b) }
            Button("نسخ") { var c = b; c.id = UUID(); c.name += String(localized: " (نسخة)"); c.enabled = false; c.lock = BlockLock(); engine.blocks.append(c) }
            Divider()
            Button("حذف", role: .destructive) {
                guard ensureEditable(b) else { return }
                engine.blocks.removeAll { $0.id == b.id }
            }
        }
    }

    private func chip(_ symbol: String, _ text: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(text, systemImage: symbol).font(.callout).lineLimit(1)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        }
        .buttonStyle(.plain)
    }

    private func whatLabel(_ b: BlockList) -> String {
        if b.sites.isEmpty && b.apps.isEmpty && b.exceptions.isEmpty { return String(localized: "فارغ: أضف مواقع وتطبيقات") }
        var parts: [String] = []
        if !b.sites.isEmpty { parts.append(String(localized: "\(b.sites.count) مواقع")) }
        let allows = b.exceptions.count + (b.allowFromOutside ?? []).count
        if allows > 0 { parts.append(String(localized: "\(allows) مسموح")) }
        if !b.apps.isEmpty { parts.append(String(localized: "\(b.apps.count) تطبيقات")) }
        return parts.joined(separator: " · ")
    }

    // MARK: Locks

    private func ensureEditable(_ b: BlockList) -> Bool {
        if unlocked.contains(b.id) { return true }
        switch engine.lockState(b) {
        case .free: return true
        case .needsText: sheet = .unlock(b.id); return false
        case .blocked(let why):
            if b.lock.kind == .delay && b.lock.unlockRequestedAt == nil {
                engine.requestDelayUnlock(b.id)
                alert = String(localized: "طلبت فتح القفل. يمكنك تعديل «\(b.name)» بعد \(b.lock.delayMinutes) دقيقة.")
            } else {
                alert = String(localized: "«\(b.name)» مقفل. \(why)")
            }
            return false
        }
    }

    private func open(_ s: SheetKind, _ b: BlockList) {
        // Adding things (stricter) is always allowed; the sheets check again before loosening.
        guard ensureEditable(b) else { return }
        sheet = s
    }

    private func setEnabled(_ b: BlockList, _ on: Bool) {
        guard let i = engine.blocks.firstIndex(where: { $0.id == b.id }) else { return }
        if on {
            engine.blocks[i].enabled = true
            if engine.blocks[i].lock.kind != .none { engine.blocks[i].lock.lockedAt = Date() }
        } else if ensureEditable(b) {
            engine.blocks[i].enabled = false
            engine.blocks[i].lock.unlockRequestedAt = nil
            unlocked.remove(b.id)
        }
    }

    private func addBlock() {
        var name = String(localized: "حظر جديد"), n = 2
        while engine.blocks.contains(where: { $0.name == name }) { name = String(localized: "حظر جديد \(n)"); n += 1 }
        let b = BlockList.new(name)
        engine.blocks.append(b)
        sheet = .editor(b.id)
    }

    @ViewBuilder
    private func sheetView(_ s: SheetKind) -> some View {
        switch s {
        case .editor(let id): BlockEditorSheet(blockID: id)
        case .schedule(let id): ScheduleSheet(blockID: id)
        case .lock(let id): LockSheet(blockID: id)
        case .breaks(let id): BreakSheet(blockID: id)
        case .unlock(let id): UnlockSheet(blockID: id) { unlocked.insert(id) }
        case .wizard: BlockListWizardSheet { id in DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { sheet = .editor(id) } }
        case .extensionHelp: ExtensionHelpSheet()
        }
    }

    // MARK: Banner + footer

    private var serviceBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
            Text("تُحظر التطبيقات الآن. أما المواقع فتحتاج إلى «خدمة الحظر»، ويطلب تثبيتها كلمة سر الماك مرة واحدة.")
            Spacer()
            Button("تثبيت خدمة الحظر") { service.install() }
        }
        .font(.callout).padding(10).background(.orange.opacity(0.12))
    }

    private var extensionBanner: some View {
        HStack {
            Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(.orange)
            Text("في قوائمك قواعد صفحات (مثل Reels)، وهي تحتاج إلى إضافة «وقتي» في المتصفح. بدونها لا تُحظر هذه الأقسام.")
            Spacer()
            Button("طريقة التثبيت") { sheet = .extensionHelp }
        }
        .font(.callout).padding(10).background(.orange.opacity(0.12))
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Label(service.installed ? "خدمة الحظر: مثبّتة" : "خدمة الحظر: غير مثبّتة",
                  systemImage: service.installed ? "checkmark.shield" : "xmark.shield")
                .foregroundStyle(service.installed ? .green : .orange)
            Label(engine.blocks.contains { $0.enabled && $0.lock.kind != .none } ? "يوجد قفل فعّال" : "لا يوجد قفل", systemImage: "lock")
                .foregroundStyle(.secondary)
            Spacer()
            Label(bridge.installed ? "إضافة المتصفح: متصلة" : "إضافة المتصفح: غير مثبّتة", systemImage: "puzzlepiece.extension")
                .foregroundStyle(bridge.installed ? .green : .secondary)
            Text("محاولات فتح المحظور اليوم: \(engine.attemptsToday)").foregroundStyle(.secondary)
            if let m = service.message { Text(m).foregroundStyle(.secondary) }
        }
        .font(.callout).padding(.horizontal, 16).padding(.vertical, 8)
    }
}

// MARK: - Freeze (Frozen Turkey)

struct FreezePane: View {
    @Environment(BlockEngine.self) private var engine
    @State private var minutes = 30
    @State private var confirm = false

    var body: some View {
        @Bindable var engine = engine
        Form {
            Section("جمّد الجهاز الآن") {
                Text("يغطي الشاشة كلها بعدّ تنازلي، ولا يمكنك استخدام الجهاز حتى ينتهي الوقت. مفيد عندما تريد إجبار نفسك على الابتعاد عن المكتب.")
                    .foregroundStyle(.secondary)
                Picker("المدة", selection: $minutes) {
                    ForEach([5, 10, 15, 30, 45, 60, 90, 120], id: \.self) { Text("\($0) دقيقة").tag($0) }
                }
                Button("جمّد الجهاز \(minutes) دقيقة") { confirm = true }.buttonStyle(.borderedProminent)
                if let u = engine.freezeUntil { Text("مجمّد حتى \(clockFormatter.string(from: u))") }
            }
            Section("عند الأذان") {
                Picker("جمّد الشاشة عند كل أذان", selection: $engine.prayerFreezeMinutes) {
                    Text("لا").tag(0)
                    ForEach([5, 10, 15, 20], id: \.self) { Text("\($0) دقائق").tag($0) }
                }
                Text("تُغطّى الشاشة عند وقت كل صلاة من ملف الأوقاف، لتقوم إلى الصلاة.").foregroundStyle(.secondary).font(.callout)
            }
        }
        .formStyle(.grouped)
        .confirmationDialog("تجميد الجهاز \(minutes) دقيقة؟", isPresented: $confirm) {
            Button("جمّد") { engine.freezeUntil = Date().addingTimeInterval(TimeInterval(minutes * 60)) }
        } message: { Text("لا يمكنك إيقافه قبل انتهاء الوقت.") }
    }
}

// MARK: - Sheets

/// Common sheet frame: a question as title, content, "close without saving / save" footer.
struct BlockSheetFrame<Content: View>: View {
    let title: LocalizedStringKey
    var saveTitle: LocalizedStringKey = "حفظ"
    var canSave = true
    let onSave: () -> Void
    @ViewBuilder let content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 14) {
            Text(title).font(Typo.heading(20))
            content
            HStack {
                Button("إغلاق بدون حفظ") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                Button(saveTitle) { onSave(); dismiss() }.keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent).disabled(!canSave)
            }
        }
        .padding(20)
    }
}

struct BlockEditorSheet: View {
    @Environment(BlockEngine.self) private var engine
    let blockID: UUID
    @State private var draft = BlockList(name: "")
    @State private var tab = 0
    @State private var input = ""
    @State private var selection = Set<String>()
    @State private var loaded = false
    @State private var outsideOnly = false

    var body: some View {
        BlockSheetFrame(title: "ماذا يحظر «\(draft.name)»؟", onSave: save) {
            TextField("اسم الحظر", text: $draft.name).textFieldStyle(.roundedBorder).frame(maxWidth: 300)
            Picker("", selection: $tab) {
                Text("المواقع").tag(0); Text("الاستثناءات").tag(1); Text("قواعد جاهزة").tag(3); Text("التطبيقات").tag(2)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 420)
            switch tab {
            case 0, 1: sitesPane
            case 3: SiteRulesPane(draft: $draft)
            default: appsPane
            }
            if draft.webRules.needsExtension && !ExtensionBridge.shared.installed { ExtensionNotice() }
        }
        .frame(width: 660, height: 620)
        .onAppear {
            if !loaded, let b = engine.blocks.first(where: { $0.id == blockID }) { draft = b; loaded = true }
            let a = CommandLine.arguments  // `--editor-tab 3` (hidden, for screenshots)
            if let i = a.firstIndex(of: "--editor-tab"), i + 1 < a.count, let t = Int(a[i + 1]) { tab = t }
        }
    }

    private var list: Binding<[String]> { tab == 0 ? $draft.sites : $draft.exceptions }

    private var sitesPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField(tab == 0 ? "اكتب موقعًا واضغط Enter، مثل instagram.com أو youtube.com/shorts" : "موقع يبقى مفتوحًا، مثل youtube.com/@channel",
                          text: $input)
                    .textFieldStyle(.roundedBorder).onSubmit(add)
                Button("إضافة", action: add)
                if tab == 0 {
                    Menu("استيراد") {
                        ForEach(SiteCategories.all, id: \.0) { cat in
                            Button(cat.0) { for s in cat.1 where !draft.sites.contains(s) { draft.sites.append(s) } }
                        }
                    }
                    .fixedSize()
                }
            }
            if tab == 1 {
                Toggle("فقط إذا فُتحت الصفحة من رابط خارج الموقع (مثل فيديو YouTube أرسله لك أحد)", isOn: $outsideOnly).font(.callout)
            }
            List(selection: $selection) {
                ForEach(list.wrappedValue, id: \.self) { s in
                    Label { Text(verbatim: s) } icon: { Image(systemName: s.contains("/") ? "link" : "globe") }
                }
                if tab == 1 {
                    ForEach(draft.allowFromOutside ?? [], id: \.self) { s in
                        Label { Text(verbatim: s) + Text("  · ") + Text("من رابط خارجي فقط").foregroundStyle(.secondary) } icon: { Image(systemName: "arrow.up.forward.square") }
                    }
                }
            }
            .onDeleteCommand(perform: removeSelected)
            .frame(minHeight: 220)
            HStack {
                Button("حذف المحدد", action: removeSelected).disabled(selection.isEmpty)
                Spacer()
                Text(tab == 0 ? "الموقع وحده يُحظر بكل صفحاته. المسار (مثل youtube.com/shorts) و* (أي اسم) و$ (هذه الصفحة فقط) تحتاج إلى إضافة المتصفح." : "المسموح يغلب المحظور. يعمل مع إضافة المتصفح.")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var appsPane: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("إضافة تطبيق…", action: pickApps)
                Spacer()
                Text("يُغلق التطبيق المحظور بمجرد فتحه.").font(.caption).foregroundStyle(.secondary)
            }
            List(draft.apps, selection: $selection) { a in
                HStack {
                    if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: a.bundleID) {
                        Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: 18, height: 18)
                    }
                    Text(a.name)
                }
                .tag(a.bundleID)
            }
            .onDeleteCommand { draft.apps.removeAll { selection.contains($0.bundleID) } }
            .frame(minHeight: 260)
            Button("حذف المحدد") { draft.apps.removeAll { selection.contains($0.bundleID) } }.disabled(selection.isEmpty)
        }
    }

    private func add() {
        for part in input.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" }) {
            guard let s = BlockListFile.canonical(String(part)), WebRules.parse(s) != nil else { continue }
            if tab == 1 && outsideOnly {
                var a = draft.allowFromOutside ?? []
                if !a.contains(s) { a.append(s) }
                draft.allowFromOutside = a
            } else if !list.wrappedValue.contains(s) { list.wrappedValue.append(s) }
        }
        input = ""
    }

    private func removeSelected() {
        list.wrappedValue.removeAll { selection.contains($0) }
        if tab == 1, let a = draft.allowFromOutside {
            let rest = a.filter { !selection.contains($0) }
            draft.allowFromOutside = rest.isEmpty ? nil : rest
        }
        selection = []
    }

    private func pickApps() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        guard p.runModal() == .OK else { return }
        for url in p.urls {
            guard let b = Bundle(url: url), let id = b.bundleIdentifier, !draft.apps.contains(where: { $0.bundleID == id }) else { continue }
            let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
            draft.apps.append(BlockedApp(bundleID: id, name: name))
        }
    }

    private func save() {
        guard let i = engine.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        if draft.name.trimmingCharacters(in: .whitespaces).isEmpty { draft.name = String(localized: "حظر") }
        engine.blocks[i] = draft
    }
}

struct ScheduleSheet: View {
    @Environment(BlockEngine.self) private var engine
    @Environment(CalendarSync.self) private var calendar
    @Environment(PrayerStore.self) private var prayers
    let blockID: UUID
    @State private var draft = BlockSchedule()
    @State private var cells = Set<WeekCell>()
    @State private var name = ""
    @State private var loaded = false

    var body: some View {
        BlockSheetFrame(title: "متى يعمل حظر «\(name)»؟", onSave: save) {
            Picker("", selection: $draft.mode) {
                Text("دائم").tag(BlockSchedule.Mode.always)
                Text("جدول أسبوعي").tag(BlockSchedule.Mode.weekly)
                Text("من التقويم").tag(BlockSchedule.Mode.calendar)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 340)
            switch draft.mode {
            case .always:
                ContentUnavailableView("يعمل طوال مدة تفعيله", systemImage: "infinity",
                                       description: Text("من لحظة تشغيله حتى تُوقفه (إن سمح القفل بذلك)."))
            case .weekly:
                Text("اسحب على الشبكة لتلوين أوقات الحظر، واسحب على الملوّن لمسحه. الخانات الباهتة حظر آخر، والخط البرتقالي وقت الصلاة.")
                    .font(.callout).foregroundStyle(.secondary)
                WeekGridView(cells: cells, ghosts: ghosts, prayerLines: prayerLines, editable: true, hourH: 15) { cells = $0 }
                addRow
                HStack {
                    Button("نسخ الأحد إلى كل الأيام") {
                        let sunday = cells.filter { $0.weekday == 1 }
                        cells = Set((1...7).flatMap { d in sunday.map { WeekCell(weekday: d, minute: $0.minute) } })
                    }
                    Button("نسخ الأحد إلى أيام الأسبوع (دون الجمعة والسبت)") {
                        let sunday = cells.filter { $0.weekday == 1 }
                        cells = cells.filter { $0.weekday == 6 || $0.weekday == 7 }
                            .union((1...5).flatMap { d in sunday.map { WeekCell(weekday: d, minute: $0.minute) } })
                    }
                    Spacer()
                    Button("مسح الكل") { cells = [] }
                }
                .font(.callout)
            case .calendar:
                calendarPicker
            }
        }
        .frame(width: 760, height: 640)
        .onAppear {
            guard !loaded, let b = engine.blocks.first(where: { $0.id == blockID }) else { return }
            draft = b.schedule; cells = b.schedule.cells; name = b.name; loaded = true
        }
    }

    @State private var addDay = 0          // 0 = every day, 8 = Sunday–Thursday, else weekday 1…7
    @State private var addFrom = Calendar.current.startOfDay(for: .now).addingTimeInterval(9 * 3600)
    @State private var addTo = Calendar.current.startOfDay(for: .now).addingTimeInterval(12 * 3600)

    /// Typing a time range, for people who prefer it to dragging.
    private var addRow: some View {
        HStack {
            Picker("أضف وقتًا", selection: $addDay) {
                Text("كل يوم").tag(0)
                Text("الأحد–الخميس").tag(8)
                ForEach(1...7, id: \.self) { Text(WeekGridView.days[$0 - 1]).tag($0) }
            }
            .frame(width: 200)
            DatePicker("من", selection: $addFrom, displayedComponents: .hourAndMinute)
            DatePicker("إلى", selection: $addTo, displayedComponents: .hourAndMinute)
            Button("إضافة") {
                let c = Calendar.current
                let a = (c.component(.hour, from: addFrom) * 60 + c.component(.minute, from: addFrom)) / 15 * 15
                let b = (c.component(.hour, from: addTo) * 60 + c.component(.minute, from: addTo)) / 15 * 15
                let days = addDay == 0 ? Array(1...7) : addDay == 8 ? Array(1...5) : [addDay]
                for d in days { for m in stride(from: a, to: b > a ? b : 1440, by: 15) { cells.insert(WeekCell(weekday: d, minute: m)) } }
            }
        }
        .font(.callout)
    }

    private var ghosts: [(cells: Set<WeekCell>, color: Color)] {
        engine.blocks.filter { $0.id != blockID && $0.enabled && $0.schedule.mode == .weekly }.map { ($0.schedule.cells, Color.secondary) }
    }

    private var prayerLines: [(name: String, minute: Int)] {
        let cal = Calendar.current
        return prayers.occurrences().filter { cal.isDateInToday($0.date) }.map {
            ($0.prayer.localizedName, cal.component(.hour, from: $0.date) * 60 + cal.component(.minute, from: $0.date))
        }
    }

    @ViewBuilder private var calendarPicker: some View {
        if !calendar.authorized {
            VStack(spacing: 10) {
                Text("يحتاج وقتي إلى إذن التقويم لمعرفة أوقات أحداثك.")
                Button("السماح بالوصول إلى التقويم") { Task { await calendar.requestAccess() } }
            }
            .frame(maxHeight: .infinity)
        } else {
            Text("يعمل الحظر ما دام هناك حدث جارٍ في التقاويم التي تختارها، وينتهي بانتهاء الحدث. وإذا أجّلت الحدث، يتأجل الحظر معه.")
                .font(.callout).foregroundStyle(.secondary)
            List(calendar.store.calendars(for: .event), id: \.calendarIdentifier) { c in
                Toggle(isOn: Binding(
                    get: { draft.calendarIDs.contains(c.calendarIdentifier) },
                    set: { on in
                        if on { draft.calendarIDs.append(c.calendarIdentifier) } else { draft.calendarIDs.removeAll { $0 == c.calendarIdentifier } }
                    })) {
                    HStack {
                        Circle().fill(Color(cgColor: c.cgColor)).frame(width: 10, height: 10)
                        Text(c.title)
                        Text(c.source.title).foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func save() {
        guard let i = engine.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        draft.slots = BlockSchedule.merged(cells)
        engine.blocks[i].schedule = draft
    }
}

struct BreakSheet: View {
    @Environment(BlockEngine.self) private var engine
    let blockID: UUID
    @State private var draft = BreakRule()
    @State private var prayerPause = 0
    @State private var name = ""
    @State private var loaded = false

    var body: some View {
        BlockSheetFrame(title: "اختر استراحة «\(name)»", onSave: save) {
            Picker("", selection: $draft.kind) {
                Text("بدون").tag(BreakRule.Kind.none)
                Text("بومودورو").tag(BreakRule.Kind.pomodoro)
                Text("وقت مسموح").tag(BreakRule.Kind.allowance)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 320)
            Form {
                switch draft.kind {
                case .none: Text("يعمل الحظر دون توقف طوال وقته.").foregroundStyle(.secondary)
                case .pomodoro:
                    Stepper("عمل \(draft.workMinutes) دقيقة", value: $draft.workMinutes, in: 5...180, step: 5)
                    Stepper("استراحة \(draft.restMinutes) دقيقة", value: $draft.restMinutes, in: 1...60)
                    Text("يبدأ بالعمل. يتوقف الحظر أثناء الاستراحة، ثم يعود تلقائيًا.").foregroundStyle(.secondary)
                case .allowance:
                    Stepper("مسموح \(draft.allowanceMinutes) دقيقة في اليوم", value: $draft.allowanceMinutes, in: 5...240, step: 5)
                    Text("يمكنك استخدام المحظور حتى تنتهي الدقائق، ثم يُحظر حتى نهاية اليوم.").foregroundStyle(.secondary)
                }
                Section("وقت الصلاة") {
                    Picker("عند الأذان", selection: $prayerPause) {
                        Text("يستمر الحظر").tag(0)
                        ForEach([5, 10, 15, 20, 30], id: \.self) { Text("يتوقف \($0) دقائق").tag($0) }
                    }
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 480, height: 420)
        .onAppear {
            guard !loaded, let b = engine.blocks.first(where: { $0.id == blockID }) else { return }
            draft = b.breakRule; prayerPause = b.prayerPauseMinutes; name = b.name; loaded = true
        }
    }

    private func save() {
        guard let i = engine.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        engine.blocks[i].breakRule = draft
        engine.blocks[i].prayerPauseMinutes = prayerPause
    }
}

struct LockSheet: View {
    @Environment(BlockEngine.self) private var engine
    let blockID: UUID
    @State private var draft = BlockLock()
    @State private var name = ""
    @State private var loaded = false
    @State private var confirm = false
    @State private var rangeStart = Date()
    @State private var rangeEnd = Date()

    var body: some View {
        BlockSheetFrame(title: "اختر قفل «\(name)»", saveTitle: draft.kind == .none ? "حفظ" : "قفل", onSave: save) {
            Picker("", selection: $draft.kind) {
                Text("بدون").tag(BlockLock.Kind.none)
                Text("مؤقت").tag(BlockLock.Kind.timer)
                Text("نص عشوائي").tag(BlockLock.Kind.randomText)
                Text("فترة").tag(BlockLock.Kind.range)
                Text("مهلة").tag(BlockLock.Kind.delay)
                Text("إعادة تشغيل").tag(BlockLock.Kind.restart)
            }
            .pickerStyle(.segmented).labelsHidden()
            Form {
                switch draft.kind {
                case .none:
                    Text("يمكنك إيقاف الحظر أو تعديله في أي وقت.").foregroundStyle(.secondary)
                case .timer:
                    DatePicker("مقفل حتى", selection: Binding(get: { draft.until ?? Date().addingTimeInterval(3600) }, set: { draft.until = $0 }), in: Date()...)
                    Text("لا يمكنك إيقافه أو تعديله قبل هذا الوقت. وتبقى المواقع محظورة عبر خدمة الحظر حتى لو حذفت التطبيق.").foregroundStyle(.secondary)
                case .randomText:
                    Stepper("\(draft.textLength) حرف", value: $draft.textLength, in: 10...999, step: 10)
                    Text("لإيقافه أو تعديله، يجب أن تكتب \(draft.textLength) حرفًا عشوائيًا دون خطأ.").foregroundStyle(.secondary)
                case .range:
                    DatePicker("من", selection: $rangeStart, displayedComponents: .hourAndMinute)
                    DatePicker("إلى", selection: $rangeEnd, displayedComponents: .hourAndMinute)
                    Text("التعديل مسموح فقط بين هاتين الساعتين.").foregroundStyle(.secondary)
                case .delay:
                    Stepper("\(draft.delayMinutes) دقيقة", value: $draft.delayMinutes, in: 1...1440, step: 5)
                    Text("تطلب فتح القفل، فيصبح متاحًا بعد هذه المدة. وغالبًا تزول الرغبة قبلها.").foregroundStyle(.secondary)
                case .restart:
                    Text("لا يُفتح القفل إلا بعد إعادة تشغيل الجهاز.").foregroundStyle(.secondary)
                }
            }
            .formStyle(.grouped)
        }
        .frame(width: 600, height: 380)
        .onAppear {
            guard !loaded, let b = engine.blocks.first(where: { $0.id == blockID }) else { return }
            draft = b.lock; name = b.name; loaded = true
            let day = Calendar.current.startOfDay(for: .now)
            rangeStart = day.addingTimeInterval(TimeInterval(draft.rangeStart * 60))
            rangeEnd = day.addingTimeInterval(TimeInterval(draft.rangeEnd * 60))
        }
    }

    private func save() {
        guard let i = engine.blocks.firstIndex(where: { $0.id == blockID }) else { return }
        let c = Calendar.current
        draft.rangeStart = c.component(.hour, from: rangeStart) * 60 + c.component(.minute, from: rangeStart)
        draft.rangeEnd = c.component(.hour, from: rangeEnd) * 60 + c.component(.minute, from: rangeEnd)
        if draft.kind == .timer && draft.until == nil { draft.until = Date().addingTimeInterval(3600) }
        draft.lockedAt = Date()
        draft.unlockRequestedAt = nil
        engine.blocks[i].lock = draft
    }
}

/// Random-text challenge before a locked block can be changed.
struct UnlockSheet: View {
    @Environment(BlockEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    let blockID: UUID
    let onUnlock: () -> Void
    @State private var target = ""
    @State private var typed = ""

    var body: some View {
        VStack(spacing: 12) {
            Text("اكتب النص كما هو تمامًا لفتح القفل").font(Typo.heading(18))
            Text(target).font(.system(.body, design: .monospaced)).textSelection(.disabled)
                .padding(10).frame(maxWidth: .infinity).background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
                .environment(\.layoutDirection, .leftToRight)
            TextEditor(text: $typed).font(.system(.body, design: .monospaced)).frame(height: 90)
                .environment(\.layoutDirection, .leftToRight)
            Text(verbatim: "\(typed.count) / \(target.count)").foregroundStyle(.secondary).monospacedDigit()
            HStack {
                Button("إلغاء") { dismiss() }
                Spacer()
                Button("فتح") { onUnlock(); dismiss() }.buttonStyle(.borderedProminent).disabled(typed != target)
            }
        }
        .padding(20)
        .frame(width: 560)
        .onAppear {
            let n = engine.blocks.first { $0.id == blockID }?.lock.textLength ?? 100
            target = LockCheck.randomText(n)
        }
    }
}
