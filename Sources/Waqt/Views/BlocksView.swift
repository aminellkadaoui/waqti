import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Cold Turkey-style Blocks screen: a stats strip, then one card per block with a big switch and a live
/// status («مقفل حتى 18:00», «في استراحة 4 د», «يبدأ 21:00»). Every part of a card opens the block's
/// step editor on its step: ماذا تحظر · متى · الاستراحة · القفل. A second tab shows the lists as templates.
struct BlocksView: View {
    @Store private var engine: BlockEngine
    @Store private var service: BlockerService

    enum Tab: String, CaseIterable { case blocks, templates, freeze
        var title: String {
            switch self {
            case .blocks: String(localized: "المواقع والتطبيقات")
            case .templates: String(localized: "القوالب")
            case .freeze: String(localized: "تجميد الجهاز")
            }
        }
    }
    enum SheetKind: Identifiable {
        case editor(UUID, BlockEditorStep, isNew: Bool), unlock(UUID), wizard, extensionHelp
        var id: String { "\(self)" }
    }

    @State private var tab: Tab = CommandLine.arguments.contains("--blocks-freeze") ? .freeze
        : CommandLine.arguments.contains("--blocks-templates") ? .templates : .blocks
    @State private var sheet: SheetKind?
    @State private var alert: String?
    @State private var confirmRemoveService = false
    private let bridge = ExtensionBridge.shared

    /// Any list with page rules (and the extension never talked to the app): say how to install it.
    private var needsExtension: Bool {
        !bridge.installed && engine.presets.contains { $0.webRules.needsExtension }
    }

    var body: some View {
        VStack(spacing: 0) {
            if !service.installed { serviceBanner } else if service.needsUpdate { serviceUpdateBanner }
            if needsExtension && tab == .blocks && !showStartSteps { extensionBanner }
            switch tab {
            case .blocks: blockList
            case .templates:
                TemplatesPane(onEdit: { id in sheet = .editor(id, .what, isNew: false) }, onWizard: { sheet = .wizard },
                              onMessage: { alert = $0 })
            case .freeze: FreezePane()
            }
            Divider()
            footer
        }
        .toolbar {
            ToolbarItem(placement: .principal) {
                Picker("", selection: $tab) { ForEach(Tab.allCases, id: \.self) { Text($0.title) } }
                    .pickerStyle(.segmented).labelsHidden().frame(width: 400)
            }
            ToolbarItem(placement: .primaryAction) {
                Button { sheet = .wizard } label: { Label("أنشئ قائمة بمساعدة الذكاء الاصطناعي", systemImage: "sparkles") }
                    .help("أنشئ قائمة بمساعدة الذكاء الاصطناعي")
            }
            ToolbarItem(placement: .primaryAction) {
                Button { addBlock() } label: { Label("حظر جديد", systemImage: "plus") }
            }
        }
        .sheet(item: $sheet) { s in
            sheetView(s).environment(engine).environment(\.layoutDirection, AppLanguage.direction).allStores()
        }
        .task {
            // Hidden, with --snapshot: `--demo-preset` sample lists, `--open-block-editor <name>` (+ `--editor-tab 0…3`:
            // the step), `--open-block-wizard`, `--blocks-freeze` / `--blocks-templates` (those tabs).
            let a = CommandLine.arguments
            if AppDelegate.snapshotRun, a.contains("--demo-preset") { engine.addDemoPreset() }
            if let i = a.firstIndex(of: "--open-block-editor"), i + 1 < a.count,
               let b = engine.blocks.first(where: { $0.name == a[i + 1] }) ?? engine.presets.first {
                let t = a.firstIndex(of: "--editor-tab").flatMap { $0 + 1 < a.count ? Int(a[$0 + 1]) : nil }.flatMap(BlockEditorStep.init(rawValue:)) ?? .what
                sheet = .editor(b.id, t, isNew: false)
            }
            if a.contains("--open-block-wizard") { sheet = .wizard }
        }
        .alert(alert ?? "", isPresented: Binding(get: { alert != nil }, set: { if !$0 { alert = nil } })) { Button("حسنًا") {} }
        .confirmationDialog("حذف خدمة الحظر؟", isPresented: $confirmRemoveService) {
            Button("حذف الخدمة", role: .destructive) { service.uninstall() }
        } message: { Text("تتوقف المواقع عن الحظر في كل المتصفحات، ويبقى حظر التطبيقات فقط.") }
    }

    // MARK: List

    private var blockList: some View {
        // Re-read the live statuses every 15 s even when nothing else changes.
        TimelineView(.periodic(from: .now, by: 15)) { _ in
            ScrollView {
                VStack(spacing: 10) {
                    if showStartSteps { startSteps }
                    statsStrip
                    if !engine.blocks.isEmpty {
                        Text("كل قائمة تصلح أيضًا «قائمة حظر» لجلسة تركيز: اخترها عند بدء الجلسة، فتعمل طوال الجلسة فقط، حتى لو كانت مطفأة هنا.")
                            .font(.callout).foregroundStyle(.secondary).frame(maxWidth: .infinity, alignment: .leading)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    ForEach(sortedBlocks) { b in card(b) }
                    if !engine.blocks.isEmpty {
                        Button { addBlock() } label: { Label("إضافة حظر جديد", systemImage: "plus.circle") }
                            .buttonStyle(.borderless).padding(.top, 4)
                    }
                }
                .padding(16)
            }
            .defaultScrollAnchor(.top)
        }
    }

    // MARK: Stats strip

    private var statsStrip: some View {
        let cal = Calendar.current
        let week = (0..<7).reduce(0) { sum, d in
            sum + UserDefaults.standard.integer(forKey: "attempts-\(BlockEngine.dayKey(cal.date(byAdding: .day, value: -d, to: .now) ?? .now))")
        }
        let live = engine.blocks.filter { engine.status($0).isLive }.count
        let locked = engine.blocks.filter { engine.lockState($0) != .free }.count
        return HStack(spacing: 10) {
            stat("hand.raised.fill", engine.attemptsToday, "محاولات محظورة اليوم")
            stat("calendar", max(week, engine.attemptsToday), "آخر 7 أيام")
            stat("bolt.fill", live, "يعمل الآن")
            stat("lock.fill", locked, "مقفل")
        }
    }

    private func stat(_ symbol: String, _ value: Int, _ label: LocalizedStringKey) -> some View {
        HStack(spacing: 10) {
            Image(systemName: symbol).font(.title3).foregroundStyle(.secondary).frame(width: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: "\(value)").font(.title2.weight(.semibold)).monospacedDigit()
                Text(label).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
        .frame(maxWidth: .infinity)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    // MARK: Cards

    /// Blocks that are on go to the top, like Cold Turkey.
    private var sortedBlocks: [BlockList] {
        engine.blocks.sorted { a, b in (a.enabled ? 0 : 1, a.name) < (b.enabled ? 0 : 1, b.name) }
    }

    private func statusColor(_ s: BlockStatus) -> Color {
        switch s {
        case .on: .green
        case .onBreak, .allowance, .prayerPause: .accentColor
        case .off, .startsAt, .waiting: .secondary
        }
    }

    private func card(_ b: BlockList) -> some View {
        let st = engine.status(b)
        let lockedNow = engine.lockState(b) != .free
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.name).font(.title3.weight(.semibold)).lineLimit(1)
                    HStack(spacing: 6) {
                        Circle().fill(statusColor(st)).frame(width: 7, height: 7)
                        Text(st.text(now: engine.trustedNow)).font(.callout).foregroundStyle(st.isLive ? .primary : .secondary).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                if lockedNow {
                    Image(systemName: "lock.fill").foregroundStyle(.orange).help(Text(verbatim: b.lock.label))
                }
                Toggle("", isOn: Binding(get: { b.enabled }, set: { setEnabled(b, $0) }))
                    .toggleStyle(.switch).controlSize(.large).labelsHidden()
                    .help(b.enabled ? "أوقف الحظر" : "شغّل الحظر")
            }
            FlowLayout(spacing: 6) {
                chip("globe", whatLabel(b)) { sheet = .editor(b.id, .what, isNew: false) }
                chip(b.apps.isEmpty ? "app.dashed" : "app.badge", b.apps.isEmpty ? String(localized: "بدون تطبيقات") : String(localized: "\(b.apps.count) تطبيقات")) { sheet = .editor(b.id, .what, isNew: false) }
                chip(b.schedule.mode == .calendar ? "calendar" : "clock", BlockSummary.when(b.schedule)) { sheet = .editor(b.id, .when, isNew: false) }
                chip("cup.and.saucer", b.breakRule.label) { sheet = .editor(b.id, .breaks, isNew: false) }
                chip(b.lock.kind == .none ? "lock.open" : BlockLock.symbol(b.lock.kind), b.lock.label) { sheet = .editor(b.id, .lock, isNew: false) }
                if b.prayerPauseMinutes > 0 {
                    chip("moon.stars", String(localized: "يتوقف \(b.prayerPauseMinutes) د عند الأذان")) { sheet = .editor(b.id, .breaks, isNew: false) }
                }
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
        .overlay(alignment: .leading) {
            if b.enabled { Rectangle().fill(statusColor(st)).frame(width: 3).clipShape(RoundedRectangle(cornerRadius: 2)) }
        }
        .contextMenu {
            Button("تعديل…") { sheet = .editor(b.id, .what, isNew: false) }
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
        var parts: [String] = []
        if b.blockAllWeb ?? false { parts.append(String(localized: "الإنترنت كله")) }
        if !b.sites.isEmpty { parts.append(String(localized: "\(b.sites.count) مواقع")) }
        let allows = b.exceptions.count + (b.allowFromOutside ?? []).count
        if allows > 0 { parts.append(String(localized: "\(allows) مسموح")) }
        if let k = b.keywords, !k.isEmpty { parts.append(String(localized: "\(k.count) كلمات")) }
        return parts.isEmpty ? String(localized: "بدون مواقع") : parts.joined(separator: " · ")
    }

    // MARK: Locks

    private func ensureEditable(_ b: BlockList) -> Bool {
        if engine.isUnlocked(b.id) { return true }
        switch engine.lockState(b) {
        case .free: return true
        case .needsText: sheet = .unlock(b.id); return false
        case .needsChallenge(let k):
            switch k {
            case .usbKey:
                if USBKeys.isConnected(b.lock.usbSerial) { engine.grantUnlock(b.id); return true }
                alert = String(localized: "«\(b.name)» مقفل. وصّل «\(b.lock.usbName ?? "USB")» بالكمبيوتر بكيبل USB، ثم حاول مرة أخرى.")
            case .qrCode:
                alert = String(localized: "«\(b.name)» مقفل. امسح رمز QR الذي ألصقته بتطبيق وقتي في الآيفون («من الماك» › «افتح قفل الحظر»)، فيُفتح هنا مباشرة.")
            default: sheet = .unlock(b.id)
            }
            return false
        case .blocked(let why):
            if b.lock.kind == .delay && b.lock.unlockRequestedAt == nil {
                engine.requestDelayUnlock(b.id)
                alert = String(localized: "طلبت فتح القفل. يمكنك تعديل «\(b.name)» بعد \(b.lock.delayMinutes) دقيقة.")
            } else if b.lock.kind == .prayer, let t = engine.prayerTarget(b.lock) {
                alert = String(localized: "«\(b.name)» مقفل حتى تسجّل أنك صلّيت \(t.prayer.localizedName) (\(BlockStatus.when(t.date, now: Date()))) في سجل الصلاة.")
            } else {
                alert = String(localized: "«\(b.name)» مقفل. \(why)")
            }
            return false
        }
    }

    private func setEnabled(_ b: BlockList, _ on: Bool) {
        guard let i = engine.blocks.firstIndex(where: { $0.id == b.id }) else { return }
        if on {
            engine.blocks[i].enabled = true
            if engine.blocks[i].lock.kind != .none {
                engine.blocks[i].lock.lockedAt = Date()
                engine.blocks[i].lock.lockedBoot = ClockGuard.bootSession()
            }
        } else if ensureEditable(b) {
            engine.blocks[i].enabled = false
            engine.blocks[i].lock.unlockRequestedAt = nil
            engine.revokeUnlock(b.id)
        }
    }

    private func addBlock() {
        var name = String(localized: "حظر جديد"), n = 2
        while engine.blocks.contains(where: { $0.name == name }) { name = String(localized: "حظر جديد \(n)"); n += 1 }
        let b = BlockList.new(name)
        engine.blocks.append(b)
        sheet = .editor(b.id, .what, isNew: true)
    }

    @ViewBuilder
    private func sheetView(_ s: SheetKind) -> some View {
        switch s {
        case .editor(let id, let t, let isNew):
            BlockEditorSheet(blockID: id, startStep: t, isNew: isNew, unlocked: engine.isUnlocked(id)) {
                // A locked block: open its lock first (the editor closes, the challenge opens).
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    if let b = engine.blocks.first(where: { $0.id == id }), ensureEditable(b) { sheet = .editor(id, t, isNew: false) }
                }
            }
        case .unlock(let id): UnlockSheet(blockID: id) { engine.grantUnlock(id) }
        case .wizard: BlockListWizardSheet { id in DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { sheet = .editor(id, .what, isNew: false) } }
        case .extensionHelp: ExtensionHelpSheet()
        }
    }

    // MARK: Banners + footer

    private var serviceBanner: some View {
        HStack {
            Image(systemName: "exclamationmark.shield.fill").foregroundStyle(.orange)
            Text("تُحظر التطبيقات الآن. أما المواقع فتحتاج إلى «خدمة الحظر»، ويطلب تثبيتها كلمة سر الماك مرة واحدة.")
                .layoutPriority(1)
            Spacer()
            Button("تثبيت خدمة الحظر") { service.install() }.fixedSize()
        }
        .font(.callout).padding(10).background(.orange.opacity(0.12))
    }

    private var serviceUpdateBanner: some View {
        HStack {
            Image(systemName: "arrow.triangle.2.circlepath").foregroundStyle(.orange)
            Text("«خدمة الحظر» أقدم من هذا الإصدار من وقتي. حدّثها لتبقى المواقع محظورة كما يجب (كلمة سر الجهاز مرة واحدة).")
                .layoutPriority(1)
            Spacer()
            Button("تحديث الخدمة") { service.install() }.fixedSize()
        }
        .font(.callout).padding(10).background(.orange.opacity(0.12))
    }

    // MARK: Getting started

    /// First the browser extension (from the Chrome Web Store), then the first block. Shown until both are done.
    /// `--fake-start-steps` (hidden, with --snapshot): show the card as if the extension were not installed yet.
    private var extensionOn: Bool { bridge.installed && !CommandLine.arguments.contains("--fake-start-steps") }
    private var showStartSteps: Bool { !extensionOn || engine.blocks.isEmpty }

    private var startSteps: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("ابدأ الحظر في خطوتين").font(Typo.heading(18))
            startStep(1, done: extensionOn,
                      title: String(localized: "ثبّت إضافة «وقتي» في المتصفح"),
                      detail: String(localized: "مجانية من متجر Chrome، وتعمل في Chrome وBrave وEdge. بها يُحظر المحتوى داخل المواقع (مثل Reels وShorts)، وتعمل على هذا الجهاز فقط.")) {
                HStack(spacing: 8) {
                    if let store = ExtensionBridge.storeURL {
                        Button { NSWorkspace.shared.open(store) } label: { Label("تثبيت الإضافة من متجر Chrome", systemImage: "puzzlepiece.extension") }
                            .buttonStyle(.borderedProminent)
                    }
                    Button("طريقة التثبيت") { sheet = .extensionHelp }
                }
            }
            startStep(2, done: !engine.blocks.isEmpty,
                      title: String(localized: "أنشئ حظرًا جديدًا"),
                      detail: String(localized: "ضع فيه المواقع والتطبيقات التي تشتّتك، وحدّد متى يعمل.")) {
                HStack(spacing: 8) {
                    Button { addBlock() } label: { Label("حظر جديد", systemImage: "plus") }
                        .buttonStyle(.borderedProminent).disabled(!engine.blocks.isEmpty)
                    Button { sheet = .wizard } label: { Label("أنشئ قائمة بمساعدة الذكاء الاصطناعي", systemImage: "sparkles") }
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.accentColor.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
        .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Color.accentColor.opacity(0.2)))
    }

    private func startStep<C: View>(_ n: Int, done: Bool, title: String, detail: String, @ViewBuilder _ actions: () -> C) -> some View {
        HStack(alignment: .top, spacing: 12) {
            ZStack {
                Circle().fill(done ? Color.green.opacity(0.2) : Color.accentColor.opacity(0.2)).frame(width: 26, height: 26)
                if done { Image(systemName: "checkmark").font(.callout.bold()).foregroundStyle(.green) }
                else { Text(verbatim: "\(n)").font(.callout.bold()) }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: title).font(.headline).foregroundStyle(done ? .secondary : .primary)
                if !done {
                    Text(verbatim: detail).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    actions()
                }
            }
            Spacer(minLength: 0)
        }
    }

    private var extensionBanner: some View {
        HStack {
            Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(.orange)
            Text("في قوائمك قواعد صفحات (مثل Reels)، وهي تحتاج إلى إضافة «وقتي» في المتصفح. بدونها لا تُحظر هذه الأقسام.")
                .layoutPriority(1)
            Spacer()
            Button("طريقة التثبيت") { sheet = .extensionHelp }.fixedSize()
        }
        .font(.callout).padding(10).background(.orange.opacity(0.12))
    }

    private var footer: some View {
        HStack(spacing: 14) {
            Label(service.installed ? "خدمة الحظر: مثبّتة" : "خدمة الحظر: غير مثبّتة",
                  systemImage: service.installed ? "checkmark.shield" : "xmark.shield")
                .foregroundStyle(service.installed ? .green : .orange)
            if service.installed {
                Button("حذف الخدمة…") {
                    if engine.hasActiveLock { alert = String(localized: "يوجد قفل فعّال: لا يمكن حذف خدمة الحظر قبل انتهائه.") }
                    else { confirmRemoveService = true }
                }
                .buttonStyle(.link).foregroundStyle(.secondary)
            }
            Spacer()
            Label(bridge.installed ? "إضافة المتصفح: متصلة" : "إضافة المتصفح: غير مثبّتة", systemImage: "puzzlepiece.extension")
                .foregroundStyle(bridge.installed ? .green : .secondary)
            if let m = service.message { Text(m).foregroundStyle(.secondary).lineLimit(1) }
        }
        .font(.callout).padding(.horizontal, 16).padding(.vertical, 8)
    }
}

// MARK: - Freeze (Frozen Turkey-like)

struct FreezePane: View {
    @Store private var engine: BlockEngine
    @State private var minutes = 30
    @State private var confirm = false
    @State private var cells = Set<WeekCell>()
    @State private var loaded = false

    var body: some View {
        @Bindable var engine = engine
        Form {
            Section("جمّد الجهاز الآن") {
                Text("يغطي الشاشة كلها بعدّ تنازلي، فلا تستخدم الجهاز حتى ينتهي الوقت، إلا التطبيقات المسموحة أدناه. لا يوقفه إنهاء وقتي ولا إغلاقه بالقوة ولا تغيير الساعة.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Picker("المدة", selection: $minutes) {
                    ForEach([5, 10, 15, 30, 45, 60, 90, 120, 180, 240], id: \.self) { Text("\($0) دقيقة").tag($0) }
                }
                HStack {
                    Button("جمّد الجهاز \(minutes) دقيقة") { confirm = true }.buttonStyle(.borderedProminent)
                    if let u = engine.frozenUntil { Text("مجمّد حتى \(clockFormatter.string(from: u))").foregroundStyle(.secondary) }
                }
            }
            Section("جدول التجميد") {
                Toggle("جمّد الجهاز تلقائيًا في هذه الأوقات", isOn: Binding(get: { engine.freezePlan.scheduleOn }, set: { on in
                    // Turning a running scheduled freeze off would end it early: not while frozen.
                    if !on && engine.frozenUntil != nil { return }
                    engine.freezePlan.scheduleOn = on
                }))
                Text("اسحب على الشبكة لتلوين أوقات التجميد (كل خانة نصف ساعة)، واسحب على الملوّن لمسحه.")
                    .font(.callout).foregroundStyle(.secondary)
                WeekGridView(cells: cells, cellColor: .accentColor, editable: engine.frozenUntil == nil, hourH: 11, step: 30) { new in
                    cells = new
                    engine.freezePlan.slots = BlockSchedule.merged(new)
                }
                .opacity(engine.freezePlan.scheduleOn ? 1 : 0.5)
            }
            Section("مسموح أثناء التجميد") {
                if engine.freezePlan.allowedApps.isEmpty {
                    Text("لا شيء: الشاشة مغطاة بالكامل.").foregroundStyle(.secondary)
                }
                ForEach(engine.freezePlan.allowedApps) { a in
                    HStack {
                        AppIconView(bundleID: a.bundleID)
                        Text(a.name)
                        Spacer()
                        Button { engine.freezePlan.allowedApps.removeAll { $0.bundleID == a.bundleID } } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(engine.frozenUntil != nil).help("إزالة")
                    }
                }
                Button("إضافة تطبيق مسموح…") {
                    for a in pickApps() where !engine.freezePlan.allowedApps.contains(where: { $0.bundleID == a.bundleID }) { engine.freezePlan.allowedApps.append(a) }
                }
                Text("مثل تطبيق الملاحظات أو القرآن. تفتحه من شاشة التجميد، وإذا انتقلت إلى غيره تعود الشاشة فورًا.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
        .onAppear { if !loaded { cells = engine.freezePlan.cells; loaded = true } }
        .confirmationDialog("تجميد الجهاز \(minutes) دقيقة؟", isPresented: $confirm) {
            Button("جمّد") { engine.freezeUntil = engine.trustedNow.addingTimeInterval(TimeInterval(minutes * 60)) }
        } message: { Text("لا يمكنك إيقافه قبل انتهاء الوقت.") }
    }
}

/// Choose apps in /Applications (the open panel), as block entries.
func pickApps() -> [BlockedApp] {
    let p = NSOpenPanel()
    p.directoryURL = URL(fileURLWithPath: "/Applications")
    p.allowedContentTypes = [.application]
    p.allowsMultipleSelection = true
    guard p.runModal() == .OK else { return [] }
    return p.urls.compactMap { url in
        guard let id = Bundle(url: url)?.bundleIdentifier else { return nil }
        return BlockedApp(bundleID: id, name: FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: ""))
    }
}

// MARK: - Editor (one sheet, four steps)

enum BlockEditorStep: Int, CaseIterable, Identifiable {
    case what, when, breaks, lock
    var id: Int { rawValue }
    var title: String {
        switch self {
        case .what: String(localized: "ماذا تحظر")
        case .when: String(localized: "متى")
        case .breaks: String(localized: "الاستراحة")
        case .lock: String(localized: "القفل")
        }
    }
}

/// One sheet with four steps: 1 ماذا تحظر (sites and apps together), 2 متى, 3 الاستراحة, 4 القفل, then a
/// one-line summary and «حفظ». A new block goes step by step; an existing one can jump to any step.
struct BlockEditorSheet: View {
    @Store private var engine: BlockEngine
    @Store private var calendar: CalendarSync
    @Store private var prayers: PrayerStore
    @Environment(\.dismiss) private var dismiss
    let blockID: UUID
    var startStep: BlockEditorStep = .what
    /// A block just created: Back/Next through the steps.
    var isNew = false
    /// The lock was opened in this visit: everything may be changed.
    var unlocked = false
    /// Locked block: open its lock (the editor closes, the challenge opens).
    var onRequestUnlock: () -> Void = {}

    @State private var draft = BlockList(name: "")
    @State private var original = BlockList(name: "")
    @State private var step: BlockEditorStep = .what
    @State private var reached: BlockEditorStep = .what
    @State private var cells = Set<WeekCell>()
    @State private var loaded = false
    @State private var locked = false
    @State private var refusal: [String] = []
    @State private var problem: String?
    @State private var blockInput = ""
    @State private var allowInput = ""
    @State private var keywordInput = ""
    @State private var outsideOnly = false
    @State private var showRules = false

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 12) {
                TextField("اسم الحظر", text: $draft.name).textFieldStyle(.roundedBorder).font(.title3).frame(maxWidth: 260)
                Spacer(minLength: 8)
                stepBar
            }
            if locked { lockedBanner }
            ScrollView {
                Group {
                    switch step {
                    case .what: whatStep
                    case .when: scheduleTab
                    case .breaks: breaksTab
                    case .lock: LockStep(lock: $draft.lock, original: original.lock, locked: locked, blockName: draft.name)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
                .padding(.horizontal, 2)
            }
            if !refusal.isEmpty {
                Label("الحظر مقفل، فلا يُحفظ ما يخفّفه: \(refusal.joined(separator: "، ")).", systemImage: "lock.fill")
                    .font(.callout).foregroundStyle(.orange).frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let problem {
                Label(problem, systemImage: "exclamationmark.circle").font(.callout).foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if step == .lock || !isNew {
                Label { Text(verbatim: BlockSummary.line(draft, cells: cells)) } icon: { Image(systemName: "text.alignleft") }
                    .font(.callout).lineLimit(1).truncationMode(.tail)
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 8))
            }
            HStack {
                Button("إغلاق بدون حفظ") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if step != .what {
                    Button("السابق") { go(BlockEditorStep(rawValue: step.rawValue - 1) ?? .what) }
                }
                if step != .lock {
                    if isNew {
                        Button("التالي") { go(BlockEditorStep(rawValue: step.rawValue + 1) ?? .lock) }
                            .keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                    } else {
                        Button("التالي") { go(BlockEditorStep(rawValue: step.rawValue + 1) ?? .lock) }
                    }
                }
                if step == .lock || !isNew {
                    Button("حفظ", action: save).keyboardShortcut(.defaultAction).buttonStyle(.borderedProminent)
                }
            }
        }
        .padding(20)
        .frame(width: 820, height: 720)
        .onAppear(perform: load)
    }

    private func go(_ s: BlockEditorStep) {
        step = s
        if s.rawValue > reached.rawValue { reached = s }
    }

    /// ① ماذا تحظر ── ② متى ── ③ الاستراحة ── ④ القفل
    private var stepBar: some View {
        HStack(spacing: 6) {
            ForEach(BlockEditorStep.allCases) { s in
                if s != .what { Rectangle().fill(.quaternary).frame(width: 14, height: 1) }
                let current = s == step, done = s.rawValue < step.rawValue
                let canJump = !isNew || s.rawValue <= reached.rawValue
                Button { go(s) } label: {
                    HStack(spacing: 5) {
                        ZStack {
                            Circle().fill(current ? Color.accentColor : done ? Color.accentColor.opacity(0.25) : Color.primary.opacity(0.08))
                            if done { Image(systemName: "checkmark").font(.caption2.bold()) }
                            else { Text(verbatim: "\(s.rawValue + 1)").font(.caption.bold()).foregroundStyle(current ? .white : .secondary) }
                        }
                        .frame(width: 20, height: 20)
                        Text(s.title).font(.callout.weight(current ? .semibold : .regular))
                            .foregroundStyle(current ? .primary : .secondary).lineLimit(1).fixedSize()
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!canJump)
            }
        }
    }

    private func load() {
        guard !loaded, let b = engine.blocks.first(where: { $0.id == blockID }) else { return }
        draft = b; original = b; cells = b.schedule.cells; step = startStep; reached = isNew ? startStep : .lock; loaded = true
        locked = !unlocked && engine.lockState(b) != .free
    }

    // MARK: Locked

    private var lockedBanner: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "lock.fill").foregroundStyle(.orange)
            Text("هذا الحظر مقفل (\(original.lock.label)). يمكنك أن تضيف مواقع وتطبيقات وأوقاتًا، لكن لا يمكنك الحذف أو التخفيف حتى يُفتح القفل.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            switch engine.lockState(original) {
            case .needsText: Button("اكتب النص لفتح القفل") { dismiss(); onRequestUnlock() }
            case .needsChallenge: Button("افتح القفل") { dismiss(); onRequestUnlock() }
            default:
                if original.lock.kind == .delay && original.lock.unlockRequestedAt == nil {
                    Button("اطلب فتح القفل") { engine.requestDelayUnlock(blockID); original.lock.unlockRequestedAt = Date() }
                }
            }
        }
        .font(.callout).padding(10)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
    }

    // MARK: ① What: sites and apps together

    private var whatStep: some View {
        VStack(alignment: .leading, spacing: 14) {
            sitesTab
            appsBox
        }
    }

    // MARK: Sites

    private var sitesTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Toggle("احظر الإنترنت كله إلا الاستثناءات", isOn: Binding(get: { draft.blockAllWeb ?? false }, set: { draft.blockAllWeb = $0 ? true : nil }))
                    .toggleStyle(.switch)
                Spacer()
                Menu("قوائم جاهزة") {
                    ForEach(SiteCategories.all, id: \.0) { cat in
                        Button(cat.0) { for s in cat.1 where !draft.sites.contains(s) { draft.sites.append(s) } }
                    }
                }
                .fixedSize()
                Button("قواعد Instagram وYouTube…") { showRules = true }
                    .popover(isPresented: $showRules) {
                        SiteRulesPane(draft: $draft).padding(14).frame(width: 580, height: 480)
                            .environment(\.layoutDirection, AppLanguage.direction)
                            .allStores()
                    }
            }
            HStack(alignment: .top, spacing: 12) {
                column(title: (draft.blockAllWeb ?? false) ? "محظور أيضًا" : "المحظور", symbol: "nosign", color: .red,
                       prompt: "instagram.com أو youtube.com/shorts", input: $blockInput, add: addBlocked) {
                    if draft.blockAllWeb ?? false {
                        Label { Text("كل المواقع") } icon: { Image(systemName: "network") }.foregroundStyle(.secondary)
                    }
                    ForEach(draft.sites, id: \.self) { s in
                        row(s, symbol: s.contains("/") ? "link" : "globe", removable: !locked) { draft.sites.removeAll { $0 == s } }
                    }
                }
                column(title: "الاستثناءات (مسموح)", symbol: "checkmark.circle", color: .green,
                       prompt: "youtube.com/@channel", input: $allowInput, add: addAllowed) {
                    ForEach(draft.exceptions, id: \.self) { s in
                        row(s, symbol: s.contains("/") ? "link" : "globe", removable: true) { draft.exceptions.removeAll { $0 == s } }
                    }
                    ForEach(draft.allowFromOutside ?? [], id: \.self) { s in
                        row(s, symbol: "arrow.up.forward.square", note: String(localized: "من رابط خارجي فقط"), removable: true) {
                            let rest = (draft.allowFromOutside ?? []).filter { $0 != s }
                            draft.allowFromOutside = rest.isEmpty ? nil : rest
                        }
                    }
                }
            }
            Toggle("الاستثناء الجديد يُسمح فقط إذا فُتح من رابط خارج الموقع (مثل فيديو YouTube أرسله لك أحد)", isOn: $outsideOnly)
                .font(.callout)
            keywordsBox
            // String, not a literal: the * signs must not be read as Markdown italics.
            Text(String(localized: "الموقع وحده (instagram.com) يُحظر بكل صفحاته وفروعه، ومثله *.instagram.com. وفي المسار: * أي اسم (instagram.com/p/*)، و$ هذه الصفحة فقط (youtube.com/$). المسموح يغلب المحظور. قواعد الصفحات والكلمات والإنترنت كله تحتاج إلى إضافة المتصفح."))
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if draft.webRules.needsExtension && !ExtensionBridge.shared.installed { ExtensionNotice() }
        }
    }

    private func column<Rows: View>(title: LocalizedStringKey, symbol: String, color: Color, prompt: LocalizedStringKey,
                                    input: Binding<String>, add: @escaping () -> Void, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol).font(.headline).foregroundStyle(color)
            HStack {
                TextField(prompt, text: input).textFieldStyle(.roundedBorder).onSubmit(add)
                Button("إضافة", action: add)
            }
            List { rows() }
                .frame(height: 170)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        }
        .frame(maxWidth: .infinity)
    }

    private func row(_ s: String, symbol: String, note: String? = nil, removable: Bool, remove: @escaping () -> Void) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(.secondary).frame(width: 16)
            Text(verbatim: shortLink(s, max: 48)).lineLimit(1).truncationMode(.middle).environment(\.layoutDirection, .leftToRight).help(s)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
            Spacer(minLength: 4)
            Button(action: remove) { Image(systemName: "xmark.circle.fill") }
                .buttonStyle(.borderless).foregroundStyle(.secondary).disabled(!removable)
                .help(removable ? "إزالة" : "مقفل: لا يمكن الحذف")
        }
    }

    private var keywordsBox: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("كلمات محظورة", systemImage: "textformat").font(.headline)
            Text("تُحظر أي صفحة في عنوانها أو اسم تبويبها هذه الكلمة، وتُخفى أي نافذة تطبيق في عنوانها.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("كلمة، مثل poker", text: $keywordInput).textFieldStyle(.roundedBorder).frame(maxWidth: 260).onSubmit(addKeyword)
                Button("إضافة", action: addKeyword)
            }
            if let words = draft.keywords, !words.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(words, id: \.self) { w in
                        HStack(spacing: 4) {
                            Text(verbatim: shortLink(w)).lineLimit(1).help(w)
                            Button { let r = words.filter { $0 != w }; draft.keywords = r.isEmpty ? nil : r } label: { Image(systemName: "xmark").font(.caption2) }
                                .buttonStyle(.plain).disabled(locked).help(locked ? "مقفل: لا يمكن الحذف" : "إزالة")
                        }
                        .font(.callout).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.red.opacity(0.16), in: Capsule())
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    /// Splits typed text into rules.
    private func tokens(_ raw: String) -> [String] {
        raw.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "\n" || $0 == "،" }).map(String.init)
    }

    /// `*word*` or a word without a dot goes to the keywords; `*` alone blocks the whole internet.
    private func addBlocked() {
        for t in tokens(blockInput) {
            if t == WebRules.everything { draft.blockAllWeb = true; continue }
            if (t.hasPrefix("*") && t.hasSuffix("*") && t.count > 2) || !t.contains(".") { addWord(t); continue }
            guard let s = BlockListFile.canonical(t), WebRules.parse(s) != nil, !draft.sites.contains(s) else { continue }
            draft.sites.append(s)
        }
        blockInput = ""
    }

    private func addAllowed() {
        for t in tokens(allowInput) {
            guard let s = BlockListFile.canonical(t), WebRules.parse(s) != nil else { continue }
            if outsideOnly {
                var a = draft.allowFromOutside ?? []
                if !a.contains(s) { a.append(s) }
                draft.allowFromOutside = a
            } else if !draft.exceptions.contains(s) { draft.exceptions.append(s) }
        }
        allowInput = ""
    }

    private func addKeyword() {
        for t in tokens(keywordInput) { addWord(t) }
        keywordInput = ""
    }

    private func addWord(_ t: String) {
        guard let w = WebRules.keyword(t) else { return }
        var k = draft.keywords ?? []
        if !k.contains(w) { k.append(w) }
        draft.keywords = k
    }

    // MARK: Apps

    private var appsBox: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Label("التطبيقات", systemImage: "app.badge").font(.headline).foregroundStyle(.orange)
                Spacer()
                Button("إضافة تطبيق…") {
                    for a in pickApps() where !draft.apps.contains(where: { $0.bundleID == a.bundleID }) { draft.apps.append(a) }
                }
                Menu("من التطبيقات المفتوحة") {
                    ForEach(runningApps, id: \.bundleID) { a in
                        Button(a.name) { if !draft.apps.contains(where: { $0.bundleID == a.bundleID }) { draft.apps.append(a) } }
                    }
                }
                .fixedSize()
            }
            if draft.apps.isEmpty {
                Text("لا تطبيقات بعد.").foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(draft.apps) { a in
                        HStack(spacing: 5) {
                            AppIconView(bundleID: a.bundleID)
                            Text(a.name).lineLimit(1)
                            Button { draft.apps.removeAll { $0.bundleID == a.bundleID } } label: { Image(systemName: "xmark").font(.caption2) }
                                .buttonStyle(.plain).disabled(locked).help(locked ? "مقفل: لا يمكن الحذف" : "إزالة")
                        }
                        .font(.callout).padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Color.orange.opacity(0.14), in: Capsule())
                    }
                }
            }
            Text("يُغلق التطبيق المحظور بمجرد فتحه. والكلمات المحظورة تُخفي أيضًا أي نافذة في عنوانها هذه الكلمة، وهذا يحتاج إلى إذن «تسهيلات الاستخدام».")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
    }

    private var runningApps: [BlockedApp] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular && $0.bundleIdentifier != Bundle.main.bundleIdentifier }
            .compactMap { a in a.bundleIdentifier.map { BlockedApp(bundleID: $0, name: a.localizedName ?? $0) } }
            .sorted { $0.name < $1.name }
    }

    // MARK: ② When

    private enum WhenMode: Hashable { case always, weekly, calendar, later }

    private var whenMode: Binding<WhenMode> {
        Binding(get: {
            switch draft.schedule.mode {
            case .always: draft.schedule.startAt == nil ? .always : .later
            case .weekly: .weekly
            case .calendar: .calendar
            }
        }, set: { m in
            switch m {
            case .always: draft.schedule.mode = .always; draft.schedule.startAt = nil
            case .weekly: draft.schedule.mode = .weekly; draft.schedule.startAt = nil
            case .calendar: draft.schedule.mode = .calendar; draft.schedule.startAt = nil
            case .later:
                draft.schedule.mode = .always
                if draft.schedule.startAt == nil { draft.schedule.startAt = Date().addingTimeInterval(30 * 60) }
            }
        })
    }

    private var scheduleTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: whenMode) {
                Text("دائم").tag(WhenMode.always)
                Text("جدول أسبوعي").tag(WhenMode.weekly)
                Text("من التقويم").tag(WhenMode.calendar)
                Text("يبدأ بعد وقت معيّن").tag(WhenMode.later)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 480)
            switch whenMode.wrappedValue {
            case .always:
                // Not ContentUnavailableView: inside the editor's ScrollView it made a layout cycle that froze the app.
                VStack(spacing: 8) {
                    Image(systemName: "infinity").font(.system(size: 34, weight: .light)).foregroundStyle(.secondary)
                    Text("يعمل طوال مدة تفعيله").font(.title3.weight(.semibold))
                    Text("من لحظة تشغيله حتى تُوقفه (إن سمح القفل بذلك).").font(.callout).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40)
            case .later: laterBox
            case .weekly:
                Text("اسحب على الشبكة لتلوين أوقات الحظر (كل خانة نصف ساعة)، واسحب على الملوّن لمسحه. الخانات الباهتة حظر آخر، والخط البرتقالي وقت الصلاة.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                WeekGridView(cells: cells, ghosts: ghosts, prayerLines: prayerLines, editable: true, hourH: 14, step: 30) { cells = $0 }
                addRow
                HStack {
                    Button("نسخ الأحد إلى كل الأيام") {
                        let sunday = cells.filter { $0.weekday == 1 }
                        cells = cells.union((1...7).flatMap { d in sunday.map { WeekCell(weekday: d, minute: $0.minute) } })
                    }
                    Button("نسخ الأحد إلى أيام الأسبوع (دون الجمعة والسبت)") {
                        let sunday = cells.filter { $0.weekday == 1 }
                        cells = cells.union((1...5).flatMap { d in sunday.map { WeekCell(weekday: d, minute: $0.minute) } })
                    }
                    Spacer()
                    Button("مسح الكل") { cells = [] }.disabled(locked)
                }
                .font(.callout)
            case .calendar:
                calendarPicker
            }
        }
    }

    /// «يبدأ بعد وقت معيّن»: waits until a time, then stays on like «دائم».
    private var laterBox: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("يبقى الحظر منتظرًا حتى هذا الوقت، ثم يعمل دائمًا حتى تُوقفه.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("يبدأ في")
                let at = Binding(get: { draft.schedule.startAt ?? Date() }, set: { draft.schedule.startAt = $0 })
                DatePicker("يبدأ في", selection: at, in: Date()..., displayedComponents: .date).labelsHidden().fixedSize()
                DatePicker("يبدأ في", selection: at, in: Date()..., displayedComponents: .hourAndMinute).labelsHidden().fixedSize()
                Spacer()
            }
            HStack {
                ForEach([15, 30, 60, 120], id: \.self) { m in
                    Button(m < 60 ? String(localized: "بعد \(m) د") : String(localized: "بعد \(m / 60) س")) {
                        draft.schedule.startAt = Date().addingTimeInterval(TimeInterval(m * 60))
                    }
                }
            }
        }
        .padding(.vertical, 10)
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
            .frame(maxWidth: .infinity).padding(.top, 30)
        } else {
            Text("يعمل الحظر ما دام هناك حدث جارٍ في التقاويم التي تختارها، وينتهي بانتهاء الحدث. وإذا أجّلت الحدث، يتأجل الحظر معه.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            List(calendar.store.calendars(for: .event), id: \.calendarIdentifier) { c in
                Toggle(isOn: Binding(
                    get: { draft.schedule.calendarIDs.contains(c.calendarIdentifier) },
                    set: { on in
                        if on { draft.schedule.calendarIDs.append(c.calendarIdentifier) } else { draft.schedule.calendarIDs.removeAll { $0 == c.calendarIdentifier } }
                    })) {
                    HStack {
                        Circle().fill(Color(cgColor: c.cgColor)).frame(width: 10, height: 10)
                        Text(c.title)
                        Text(c.source.title).foregroundStyle(.secondary)
                    }
                }
            }
            .frame(height: 320)
        }
    }

    // MARK: Breaks

    private var breaksTab: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $draft.breakRule.kind) {
                Text("بدون").tag(BreakRule.Kind.none)
                Text("بومودورو").tag(BreakRule.Kind.pomodoro)
                Text("وقت مسموح").tag(BreakRule.Kind.allowance)
            }
            .pickerStyle(.segmented).labelsHidden().frame(width: 320)
            Form {
                switch draft.breakRule.kind {
                case .none: Text("يعمل الحظر دون توقف طوال وقته.").foregroundStyle(.secondary)
                case .pomodoro:
                    Stepper("عمل \(draft.breakRule.workMinutes) دقيقة", value: $draft.breakRule.workMinutes, in: 5...180, step: 5)
                    Stepper("استراحة \(draft.breakRule.restMinutes) دقيقة", value: $draft.breakRule.restMinutes, in: 1...60)
                    Text("يبدأ بالعمل. يتوقف الحظر أثناء الاستراحة، ثم يعود تلقائيًا. ترى على البطاقة كم بقي من الاستراحة.").foregroundStyle(.secondary)
                case .allowance:
                    Stepper("مسموح \(draft.breakRule.allowanceMinutes) دقيقة في اليوم", value: $draft.breakRule.allowanceMinutes, in: 5...240, step: 5)
                    Text("يمكنك استخدام المحظور حتى تنتهي الدقائق، ثم يُحظر حتى نهاية اليوم.").foregroundStyle(.secondary)
                }
                Section("وقت الصلاة") {
                    Picker("عند الأذان", selection: $draft.prayerPauseMinutes) {
                        Text("يستمر الحظر").tag(0)
                        ForEach([5, 10, 15, 20, 30], id: \.self) { Text("يتوقف \($0) دقائق").tag($0) }
                    }
                }
            }
            .formStyle(.grouped)
            .frame(height: 300)
            if locked { Text("الحظر مقفل: يمكنك تقصير الاستراحة أو إلغاؤها، لا إطالتها.").font(.callout).foregroundStyle(.secondary) }
        }
    }

    // MARK: Save

    private func save() {
        guard let i = engine.blocks.firstIndex(where: { $0.id == blockID }) else { dismiss(); return }
        var n = draft
        if n.name.trimmingCharacters(in: .whitespaces).isEmpty { n.name = String(localized: "حظر") }
        n.schedule.slots = BlockSchedule.merged(cells)
        if n.lock.kind == .timer && n.lock.until == nil { n.lock.until = Date().addingTimeInterval(3600) }
        if let p = LockStep.problem(n.lock, prayers: prayers) { problem = p; step = .lock; return }
        problem = nil
        if n.lock != original.lock {
            n.lock.lockedAt = Date(); n.lock.lockedBoot = ClockGuard.bootSession(); n.lock.unlockRequestedAt = nil
        }
        if locked {
            let why = Tightening.loosenings(from: original, to: n)
            guard why.isEmpty else { refusal = why; return }
        }
        n.enabled = engine.blocks[i].enabled
        engine.blocks[i] = n
        dismiss()
    }
}

/// «يحظر 8 مواقع وتطبيقين · كل يوم 09:00–12:00 · مفتاح USB: iPhone»
enum BlockSummary {
    static func line(_ b: BlockList, cells: Set<WeekCell>? = nil) -> String {
        var parts: [String] = [what(b)]
        var s = b.schedule
        if let cells { s.slots = BlockSchedule.merged(cells) }
        parts.append(when(s))
        if b.breakRule.kind != .none { parts.append(b.breakRule.label) }
        parts.append(b.lock.label)
        return parts.joined(separator: " · ")
    }

    static func what(_ b: BlockList) -> String {
        let sites = b.sites.count, apps = b.apps.count
        if b.blockAllWeb ?? false {
            return apps > 0 ? String(localized: "يحظر الإنترنت كله و\(apps) تطبيقات") : String(localized: "يحظر الإنترنت كله")
        }
        switch (sites, apps) {
        case (0, 0): return String(localized: "لا يحظر شيئًا بعد")
        case (_, 0): return String(localized: "يحظر \(sites) مواقع")
        case (0, _): return String(localized: "يحظر \(apps) تطبيقات")
        default: return String(localized: "يحظر \(sites) مواقع و\(apps) تطبيقات")
        }
    }

    /// «كل يوم 09:00–12:00» when every day has the same single stretch, else the schedule's label.
    static func when(_ s: BlockSchedule) -> String {
        guard s.mode == .weekly, s.slots.count == 7, Set(s.slots.map(\.weekday)).count == 7,
              let f = s.slots.first, s.slots.allSatisfy({ $0.start == f.start && $0.end == f.end }) else { return s.label }
        return String(localized: "كل يوم \(BlockLock.hm(f.start))–\(BlockLock.hm(f.end % 1440))")
    }
}
