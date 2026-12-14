import AppKit
import SwiftUI
import UniformTypeIdentifiers

// Block lists as presets («قائمة الحظر» of a focus session), page rules, the browser extension,
// and making a list with any AI (same pattern as the prayer file: copy a prompt, upload the file).

/// «قائمة الحظر»: which block list a session or quick focus uses (nil = all lists together).
struct PresetPicker: View {
    @Environment(BlockEngine.self) private var engine
    @Binding var selection: UUID?
    var compact = false

    var body: some View {
        Picker(selection: $selection) {
            Text("كل القوائم").tag(UUID?.none)
            if !engine.presets.isEmpty { Divider() }
            ForEach(engine.presets) { b in Text(verbatim: b.name).tag(Optional(b.id)) }
        } label: {
            if compact { Label("قائمة الحظر", systemImage: "hand.raised") } else { Text("قائمة الحظر") }
        }
        .help("ما يُحظر أثناء هذه الجلسة فقط. «كل القوائم» يجمع كل قوائم الحظر.")
    }
}

// MARK: - Ready-made page rules

/// Chips per site (Instagram, YouTube): tap to switch a rule on or off. Accounts/channels can be added.
struct SiteRulesPane: View {
    @Binding var draft: BlockList
    @State private var accounts: [String: String] = [:]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("اختر ما يُحظر وما يبقى مفتوحًا من كل موقع. الأخضر مسموح، والأحمر محظور. القاعدة الأدق تغلب، وعند التساوي يغلب المسموح.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                ForEach(SiteRuleChips.all) { site in siteBox(site) }
            }
            .padding(.vertical, 4)
        }
    }

    private func siteBox(_ site: SiteRuleChips.Site) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                SiteIcon(domain: site.host, size: 16)
                Text(verbatim: site.name).font(.headline)
                Spacer()
                Button("الإعداد المقترح") { for c in SiteRuleChips.defaults(site) { draft.set(c, on: true) } }
                    .controlSize(.small)
                Button("مسح") { for c in site.chips { draft.set(c, on: false) } }.controlSize(.small)
            }
            FlowLayout(spacing: 6) {
                ForEach(site.chips) { c in chip(c) }
            }
            if let make = site.accountPattern {
                HStack {
                    TextField(site.accountPrompt, text: Binding(get: { accounts[site.host] ?? "" }, set: { accounts[site.host] = $0 }))
                        .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                        .onSubmit { addAccount(site, make) }
                    Button("اسمح به") { addAccount(site, make) }.controlSize(.small)
                }
                let extra = draft.exceptions.filter { e in e.hasPrefix(site.host + "/") && !site.chips.contains { $0.pattern == e } }
                if !extra.isEmpty {
                    FlowLayout(spacing: 6) {
                        ForEach(extra, id: \.self) { e in
                            Button { draft.exceptions.removeAll { $0 == e } } label: {
                                HStack(spacing: 4) { Text(verbatim: shortLink(e)).lineLimit(1).environment(\.layoutDirection, .leftToRight).help(e); Image(systemName: "xmark").font(.caption2) }
                                    .font(.callout).padding(.horizontal, 8).padding(.vertical, 3)
                                    .background(Color.green.opacity(0.2), in: Capsule())
                            }
                            .buttonStyle(.plain).help("إزالة")
                        }
                    }
                }
            }
        }
        .padding(12)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    private func chip(_ c: RuleChip) -> some View {
        let on = draft.has(c)
        let color: Color = c.kind == .block ? .red : c.kind == .hide ? .purple : .green
        let symbol = switch c.kind {
        case .block: "nosign"
        case .allow: "checkmark.circle"
        case .outside: "link"
        case .hide: "eye.slash"
        }
        return Button { draft.set(c, on: !on) } label: {
            HStack(spacing: 5) {
                Image(systemName: on ? symbol : "plus").font(.caption.bold())
                Text(verbatim: c.title).lineLimit(1)
            }
            .font(.callout)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .foregroundStyle(on ? Color.primary : .secondary)
            .background(on ? color.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
            .overlay(Capsule().strokeBorder(on ? color.opacity(0.5) : .clear))
        }
        .buttonStyle(.plain)
        .help(Text(verbatim: c.pattern))
    }

    private func addAccount(_ site: SiteRuleChips.Site, _ make: (String) -> String) {
        let raw = (accounts[site.host] ?? "").trimmingCharacters(in: .whitespaces)
        for part in raw.split(whereSeparator: { $0 == "," || $0 == " " || $0 == "،" }) {
            var n = String(part).lowercased()
            if let s = BlockListFile.canonical(n), s.hasPrefix(site.host + "/") { n = String(s.dropFirst(site.host.count + 1)) }
            n = n.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
            guard !n.isEmpty, !n.contains("/") else { continue }
            let p = make(n)
            if !draft.exceptions.contains(p) { draft.exceptions.append(p) }
        }
        accounts[site.host] = ""
    }
}

// MARK: - Browser extension

/// Shown where page rules are edited when the extension has not talked to the app yet.
struct ExtensionNotice: View {
    @State private var showHelp = false
    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Image(systemName: "puzzlepiece.extension.fill").foregroundStyle(.orange)
            Text("قواعد الصفحات (مثل Reels أو الصفحة الرئيسية) تحتاج إلى إضافة «وقتي» في المتصفح. بدونها لا تعمل، ولا يُحظر الموقع كاملًا ما دام فيه شيء مسموح.")
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button("طريقة التثبيت") { showHelp = true }
        }
        .font(.callout)
        .padding(10)
        .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 8))
        .sheet(isPresented: $showHelp) { ExtensionHelpSheet().environment(\.layoutDirection, AppLanguage.direction).allStores() }
    }
}

struct ExtensionHelpSheet: View {
    @Environment(\.dismiss) private var dismiss
    @State private var copied: String?
    private let bridge = ExtensionBridge.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("تثبيت إضافة المتصفح").font(Typo.heading(20))
            Text("إضافة مجانية تعمل على هذا الجهاز فقط: تقرأ قواعد الحظر من وقتي عبر 127.0.0.1، ولا ترسل أي شيء إلى الإنترنت. تعمل في Brave وChrome وEdge.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Image(systemName: bridge.installed ? "checkmark.circle.fill" : "circle.dashed").foregroundStyle(bridge.installed ? .green : .secondary)
                Text(bridge.installed ? "الإضافة متصلة بوقتي." : "الإضافة غير متصلة بعد.")
            }
            if let store = ExtensionBridge.storeURL {
                step(1, String(localized: "افتح صفحة «وقتي» في Chrome Web Store (تعمل في Chrome وBrave وEdge).")) {
                    Button("افتح متجر Chrome") { NSWorkspace.shared.open(store) }.buttonStyle(.borderedProminent)
                }
                step(2, String(localized: "اضغط «إضافة إلى Chrome» (Add to Chrome) ثم «إضافة الإضافة».")) { EmptyView() }
                step(3, String(localized: "أبقِ وقتي مفتوحًا. تتحدّث الإضافة وحدها من المتجر.")) { EmptyView() }
            } else {
                devSteps
            }
            HStack {
                Spacer()
                Button("تم") { dismiss() }.buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 560)
    }

    /// Until the store approves the extension (`ExtensionBridge.storeID` empty): load it unpacked.
    @ViewBuilder private var devSteps: some View {
            step(1, String(localized: "أظهر مجلد الإضافة في Finder.")) {
                Button("أظهر مجلد الإضافة") {
                    if let u = ExtensionBridge.copyFolder() ?? (FileManager.default.fileExists(atPath: ExtensionBridge.folder.path) ? ExtensionBridge.folder : nil) {
                        NSWorkspace.shared.activateFileViewerSelecting([u])
                    }
                }
            }
            step(2, String(localized: "افتح صفحة الإضافات في متصفحك: الصق العنوان في شريط العناوين.")) {
                HStack {
                    ForEach(["brave://extensions", "chrome://extensions", "edge://extensions"], id: \.self) { a in
                        Button { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(a, forType: .string); copied = a } label: {
                            Label { Text(verbatim: a) } icon: { Image(systemName: copied == a ? "checkmark" : "doc.on.doc") }
                        }
                        .controlSize(.small)
                    }
                }
                .environment(\.layoutDirection, .leftToRight)
            }
            step(3, String(localized: "فعّل «وضع المطوّر» (Developer mode) أعلى الصفحة.")) { EmptyView() }
            step(4, String(localized: "اضغط «تحميل غير مُعبّأ» (Load unpacked) واختر مجلد browser-extension الذي فتحته في الخطوة 1.")) { EmptyView() }
            step(5, String(localized: "أبقِ وقتي مفتوحًا. بعد كل تحديث لوقتي اضغط زر إعادة التحميل ↻ على بطاقة الإضافة.")) { EmptyView() }
    }

    private func step<C: View>(_ n: Int, _ text: String, @ViewBuilder _ extra: () -> C) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(verbatim: "\(n)").font(.callout.bold()).frame(width: 22, height: 22).background(Color.accentColor.opacity(0.2), in: Circle())
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: text).fixedSize(horizontal: false, vertical: true)
                extra()
            }
        }
    }
}

// MARK: - Making a list with AI, import and export

struct BlockListWizardSheet: View {
    @Environment(BlockEngine.self) private var engine
    @Environment(\.dismiss) private var dismiss
    var onCreated: (UUID) -> Void = { _ in }
    @State private var copied = false
    @State private var dropTargeted = false
    @State private var parsed: BlockListFile.Parsed?
    @State private var error: String?
    @State private var fileName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("أنشئ قائمة بمساعدة الذكاء الاصطناعي").font(Typo.heading(20))
            Text("انسخ البرومبت والصقه في Claude أو ChatGPT أو أي ذكاء اصطناعي. سيسألك عن مهمتك وما تحتاجه وما يشتّتك، ثم يعطيك ملفًا واحدًا ترفعه هنا. لا يتصل وقتي بأي ذكاء اصطناعي.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text("1 · انسخ البرومبت").font(.headline)
                    HStack(spacing: 10) {
                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(BlockListFile.aiPrompt(), forType: .string)
                            copied = true
                        } label: { Label(copied ? "تم نسخ البرومبت" : "نسخ البرومبت", systemImage: copied ? "checkmark" : "doc.on.doc") }
                            .buttonStyle(.borderedProminent)
                        Button("فتح Claude") { NSWorkspace.shared.open(PrayerWizard.claudeURL) }
                        Button("فتح ChatGPT") { NSWorkspace.shared.open(PrayerWizard.chatGPTURL) }
                    }
                    DisclosureGroup("عرض البرومبت") {
                        ScrollView {
                            Text(verbatim: BlockListFile.aiPrompt()).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .frame(height: 110)
                        .environment(\.layoutDirection, .leftToRight)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            GroupBox {
                VStack(alignment: .leading, spacing: 8) {
                    Text("2 · ارفع الملف").font(.headline)
                    dropZone
                    result
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(4)
            }
            HStack {
                Button("إغلاق") { dismiss() }.keyboardShortcut(.cancelAction)
                Spacer()
                if let p = parsed {
                    let exists = engine.blocks.contains { $0.name == p.list.name && !BlockList.isQuickFocus($0) }
                    Button(exists ? "تحديث «\(p.list.name)»" : "إنشاء «\(p.list.name)»") {
                        let id = BlockListFile.apply(p, to: &engine.blocks)
                        dismiss()
                        onCreated(id)
                    }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(22)
        .frame(width: 620)
    }

    private var dropZone: some View {
        VStack(spacing: 8) {
            Image(systemName: "arrow.down.doc").font(.system(size: 20)).foregroundStyle(.secondary)
            Text("اسحب ملف .json وأفلته هنا").foregroundStyle(.secondary)
            HStack {
                Button("ارفع الملف…") { choose() }.buttonStyle(.borderedProminent)
                Button("لصق الرد من الحافظة") { read(NSPasteboard.general.string(forType: .string) ?? "", file: nil) }
            }
        }
        .frame(maxWidth: .infinity, minHeight: 100)
        .background(dropTargeted ? Color.accentColor.opacity(0.12) : Color.secondary.opacity(0.06), in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.5), style: StrokeStyle(lineWidth: 1.5, dash: [6])))
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            guard let p = providers.first else { return false }
            _ = p.loadObject(ofClass: URL.self) { url, _ in if let url { DispatchQueue.main.async { readFile(url) } } }
            return true
        }
    }

    @ViewBuilder private var result: some View {
        if let p = parsed {
            BlockListPreview(parsed: p)
        } else if let error {
            VStack(alignment: .leading, spacing: 4) {
                Label("لم يُقبل الملف", systemImage: "xmark.octagon.fill").foregroundStyle(.red).fontWeight(.semibold)
                if let fileName { Text(verbatim: fileName).font(.callout.monospaced()).foregroundStyle(.secondary) }
                Text(verbatim: error).fixedSize(horizontal: false, vertical: true)
                Text("انسخ هذه الرسالة إلى الذكاء الاصطناعي واطلب منه تصحيح الملف، ثم ارفعه مرة أخرى.").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func choose() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [.json, .plainText]
        guard p.runModal() == .OK, let url = p.url else { return }
        readFile(url)
    }

    private func readFile(_ url: URL) {
        let text = (try? String(contentsOf: url, encoding: .utf8)) ?? ""
        read(text, file: url.lastPathComponent)
    }

    private func read(_ text: String, file: String?) {
        fileName = file
        do { parsed = try BlockListFile.parse(text); error = nil }
        catch { parsed = nil; self.error = error.localizedDescription }
    }
}

/// What a file will create: name, counts, the rules, and what was left out.
struct BlockListPreview: View {
    let parsed: BlockListFile.Parsed
    var body: some View {
        let l = parsed.list
        VStack(alignment: .leading, spacing: 6) {
            Label("«\(l.name)»: \(l.sites.count) محظور · \(l.exceptions.count + (l.allowFromOutside ?? []).count) مسموح · \(l.apps.count) تطبيقات",
                  systemImage: "checkmark.circle.fill").foregroundStyle(.green).fontWeight(.semibold)
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(l.sites, id: \.self) { row("nosign", .red, $0) }
                    ForEach(l.exceptions, id: \.self) { row("checkmark.circle", .green, $0) }
                    ForEach(l.allowFromOutside ?? [], id: \.self) { row("link", .green, $0) }
                    ForEach(l.hideRecommendations ?? [], id: \.self) { row("eye.slash", .purple, $0) }
                    ForEach(l.apps) { row("app", .orange, $0.name) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 130)
            if !parsed.skippedRules.isEmpty {
                Text("تُركت قواعد غير صالحة: \(parsed.skippedRules.joined(separator: "، "))").font(.callout).foregroundStyle(.orange)
            }
            if !parsed.missingApps.isEmpty {
                Text("تطبيقات غير موجودة على هذا الجهاز: \(parsed.missingApps.joined(separator: "، "))").font(.callout).foregroundStyle(.orange)
            }
        }
    }

    private func row(_ symbol: String, _ color: Color, _ text: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: symbol).foregroundStyle(color).frame(width: 16)
            Text(verbatim: text).font(.callout.monospaced())
        }
    }
}

enum BlockListExport {
    /// «تصدير…»: saves the list as the same .json file the AI makes.
    static func save(_ b: BlockList) {
        let p = NSSavePanel()
        p.allowedContentTypes = [.json]
        p.nameFieldStringValue = b.name + ".json"
        guard p.runModal() == .OK, let url = p.url else { return }
        try? BlockListFile.export(b).write(to: url, options: .atomic)
    }
}

// MARK: - Templates

/// Ready-made lists («الكتابة», «العمل العميق», «البحث», «الدراسة»). Using one adds it as a normal list.
enum BlockTemplates {
    struct Template: Identifiable {
        var id: String { name }
        var name: String
        var icon: String
        var list: BlockList
    }

    private static let chat = [BlockedApp(bundleID: "net.whatsapp.WhatsApp", name: "WhatsApp"),
                               BlockedApp(bundleID: "ru.keepcoder.Telegram", name: "Telegram"),
                               BlockedApp(bundleID: "com.hnc.Discord", name: "Discord")]

    private static func pageRules(_ b: inout BlockList) {
        for site in SiteRuleChips.all { for c in SiteRuleChips.defaults(site) { b.set(c, on: true) } }
    }

    static var all: [Template] {
        func make(_ name: String, _ icon: String, _ edit: (inout BlockList) -> Void) -> Template {
            var b = BlockList.new(name); b.icon = icon; edit(&b)
            return Template(name: name, icon: icon, list: b)
        }
        let social = ["tiktok.com", "x.com", "facebook.com", "snapchat.com", "reddit.com", "threads.net"]
        return [
            make(String(localized: "الكتابة"), "doc.text") { b in
                pageRules(&b); b.sites += social
            },
            make(String(localized: "العمل العميق"), "brain.head.profile") { b in
                pageRules(&b); b.sites += social + ["netflix.com", "twitch.tv"]; b.apps = chat
            },
            make(String(localized: "البحث"), "magnifyingglass") { b in
                pageRules(&b); b.sites += social + ["netflix.com", "twitch.tv", "amazon.com", "aliexpress.com"]
            },
            make(String(localized: "الدراسة"), "book") { b in
                b.blockAllWeb = true
                b.exceptions = ["wikipedia.org", "khanacademy.org", "docs.google.com", "drive.google.com", "scholar.google.com", "translate.google.com"]
                b.apps = chat + [BlockedApp(bundleID: "com.valvesoftware.steam", name: "Steam")]
            },
        ]
    }
}

/// «القوالب»: every list as a card (icon, what it blocks at a glance, «ابدأ 50 د», «تعديل», «نسخة»),
/// then the ready-made templates not added yet, and making a list with AI.
struct TemplatesPane: View {
    @Environment(BlockEngine.self) private var engine
    var onEdit: (UUID) -> Void
    var onWizard: () -> Void
    var onMessage: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 300), spacing: 12, alignment: .top)]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack(alignment: .firstTextBaseline) {
                    Text("اختر قائمة وابدأ التركيز بضغطة، أو اخترها عند بدء جلسة تركيز. القالب قائمة حظر عادية: عدّلها كما تشاء.")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 10)
                    Button { onWizard() } label: { Label("أنشئ قائمة بمساعدة الذكاء الاصطناعي", systemImage: "sparkles") }
                        .fixedSize()
                }
                if !engine.presets.isEmpty {
                    Text("قوائمك").font(.headline)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(engine.presets) { b in card(b, template: nil) }
                    }
                }
                let ready = BlockTemplates.all.filter { t in !engine.presets.contains { $0.name == t.name } }
                if !ready.isEmpty {
                    Text("قوالب جاهزة").font(.headline).padding(.top, 4)
                    LazyVGrid(columns: columns, alignment: .leading, spacing: 12) {
                        ForEach(ready) { t in card(t.list, template: t) }
                    }
                }
            }
            .padding(16)
        }
        .defaultScrollAnchor(.top)
    }

    private func card(_ b: BlockList, template: BlockTemplates.Template?) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: b.icon ?? "hand.raised").font(.title3).foregroundStyle(Color.accentColor)
                    .frame(width: 36, height: 36).background(Color.accentColor.opacity(0.14), in: RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: b.name).font(.headline).lineLimit(1)
                    Text(verbatim: BlockSummary.what(b)).font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                if template != nil {
                    Text("جاهز").font(.caption).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                }
            }
            FlowLayout(spacing: 5) {
                ForEach(glance(b), id: \.self) { g in
                    Text(verbatim: g).font(.caption).lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(.quaternary.opacity(0.6), in: Capsule())
                        .environment(\.layoutDirection, .leftToRight)
                }
            }
            HStack(spacing: 8) {
                Button { start(b, template) } label: { Label("ابدأ 50 د", systemImage: "play.fill") }
                    .buttonStyle(.borderedProminent)
                Button("تعديل") { onEdit(add(b, template)) }
                Button("نسخة") { copy(b) }
                Spacer(minLength: 0)
            }
            .controlSize(.small)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 12))
    }

    /// What the list blocks, at a glance: up to 5 items, then «+N».
    private func glance(_ b: BlockList) -> [String] {
        var items: [String] = []
        if b.blockAllWeb ?? false { items.append(String(localized: "الإنترنت كله")) }
        items += b.sites.map { $0.hasSuffix("/$") ? String($0.dropLast(2)) : $0 }
        items += b.apps.map(\.name)
        if !b.exceptions.isEmpty { items.append(String(localized: "\(b.exceptions.count) مسموح")) }
        let shown = Array(items.prefix(5))
        // U+2066…U+2069 keep «+N» in this order in right-to-left text.
        return items.count > 5 ? shown + ["\u{2066}+\(items.count - 5)\u{2069}"] : shown
    }

    /// A template becomes a real list the first time it is used.
    private func add(_ b: BlockList, _ t: BlockTemplates.Template?) -> UUID {
        guard t != nil else { return b.id }
        if let same = engine.presets.first(where: { $0.name == b.name }) { return same.id }
        var n = b; n.id = UUID()
        engine.blocks.append(n)
        return n.id
    }

    private func start(_ b: BlockList, _ t: BlockTemplates.Template?) {
        let id = add(b, t)
        engine.startQuickFocus(minutes: 50, preset: id)
        onMessage(String(localized: "بدأ تركيز 50 دقيقة بقائمة «\(b.name)»."))
    }

    private func copy(_ b: BlockList) {
        var c = b; c.id = UUID(); c.enabled = false; c.lock = BlockLock()
        var name = b.name + String(localized: " (نسخة)"), n = 2
        while engine.blocks.contains(where: { $0.name == name }) { name = b.name + String(localized: " (نسخة \(n))"); n += 1 }
        c.name = name
        engine.blocks.append(c)
        onEdit(c.id)
    }
}
