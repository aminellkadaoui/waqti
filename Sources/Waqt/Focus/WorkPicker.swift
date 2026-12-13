import UniformTypeIdentifiers
import AppKit
import SwiftUI

/// Choose what is "work": recent apps as chips; a browser chip has an arrow that opens its open
/// tabs and the sites recently used in it, so you pick exactly which sites are work; plus a field
/// to add any link.
struct WorkPicker: View {
    @Binding var apps: [BlockedApp]
    @Binding var sites: [String]
    @Binding var excluded: [String]
    @Binding var keywords: String
    @Environment(WorkPresetStore.self) private var presets
    @State private var openSite: String?
    @State private var naming = false
    @State private var presetName = ""
    @Environment(ActivityTracker.self) private var tracker
    @State private var recentApps: [ActivityRow] = []
    @State private var events: [ActivityEvent] = []
    @State private var openBrowser: String?
    @State private var tabs: [(title: String, url: String)] = []
    @State private var link = ""
    /// Apps added by name or from the list (not in the recent ones).
    @State private var extraApps: [ActivityRow] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            presetBar
            FlowLayout(spacing: 6) {
                ForEach(recentApps) { r in appChip(r) }
            }
            if let b = openBrowser { browserPanel(b) }
            if !sites.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(sites, id: \.self) { s in
                        HStack(spacing: 4) {
                            SiteIcon(domain: siteHost(s), size: 14)
                            Text(verbatim: shortLink(s)).lineLimit(1).truncationMode(.middle)
                                .environment(\.layoutDirection, .leftToRight).help(s)
                            if !SiteFeatures.features(for: s).isEmpty {
                                Button { resign(); openSite = openSite == s ? nil : s } label: {
                                    Image(systemName: openSite == s ? "chevron.up" : "chevron.down").font(.caption2.bold())
                                }
                                .buttonStyle(.plain).help("اختر الأجزاء التي تستخدمها من هذا الموقع")
                            }
                            Button { sites.removeAll { $0 == s } } label: { Image(systemName: "xmark").font(.caption2.bold()) }.buttonStyle(.plain)
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(Color.accentColor.opacity(0.22), in: Capsule())
                    }
                }
            }
            if let site = openSite, sites.contains(site) { featurePanel(site) }
            HStack {
                TextField("أضف تطبيقًا أو موقعًا", text: $link, prompt: Text("Pages أو instagram.com أو youtube.com/@channel")).onSubmit(addLink)
                Button("إضافة", action: addLink)
                Button("اختر تطبيقًا…", action: pickApps)
            }
            if !extraApps.isEmpty {
                FlowLayout(spacing: 6) { ForEach(extraApps) { r in appChip(r) } }
            }
        }
        .onAppear(perform: load)
    }

    private func appChip(_ r: ActivityRow) -> some View {
        let id = r.bundleID ?? r.id
        let on = apps.contains { $0.bundleID == id }
        let browser = BrowserURL.isBrowser(id)
        return HStack(spacing: 0) {
            Button {
                resign()
                if on { apps.removeAll { $0.bundleID == id } } else { apps.append(BlockedApp(bundleID: id, name: r.title)) }
            } label: {
                HStack(spacing: 5) {
                    AppIcon(bundleID: id, size: 14)
                    Text(verbatim: chipLabel(r.title)).lineLimit(1).help(r.title)
                    if on { Image(systemName: "checkmark").font(.caption.bold()) }
                }
                .padding(.leading, 8).padding(.trailing, browser ? 4 : 8).padding(.vertical, 4)
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture(count: 2).onEnded { if browser { toggle(id) } })
            if browser {
                Button { toggle(id) } label: {
                    Image(systemName: openBrowser == id ? "chevron.up" : "chevron.down").font(.caption.bold())
                        .padding(.horizontal, 6).padding(.vertical, 4)
                }
                .buttonStyle(.plain)
                .help("اختر التبويبات والمواقع التي تعمل عليها في هذا المتصفح")
            }
        }
        .background(on ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
    }

    /// Which parts of a site are work in this time: unticked parts count as distraction.
    private func featurePanel(_ site: String) -> some View {
        let host = siteHost(site)
        return VStack(alignment: .leading, spacing: 6) {
            Text("ما الذي تستخدمه من \(host)؟").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            ForEach(SiteFeatures.features(for: host)) { f in
                let key = host + "/" + f.path
                Toggle(f.name, isOn: Binding(get: { !excluded.contains(key) }, set: { on in
                    resign()
                    if on { excluded.removeAll { $0 == key } } else if !excluded.contains(key) { excluded.append(key) }
                }))
                .toggleStyle(.checkbox)
            }
            Text("الملفات الشخصية والصفحات الأخرى تبقى محسوبة عملًا. ما تُلغي تحديده يُحسب تشتتًا.").font(.caption).foregroundStyle(.secondary)
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    /// Saved selections («الكتابة»، «البحث») to reuse.
    private var presetBar: some View {
        HStack(spacing: 8) {
            Menu {
                if presets.presets.isEmpty { Text("لا توجد قوالب بعد") }
                ForEach(presets.presets) { p in
                    Button(p.name) {
                        apps = p.apps; sites = p.sites; excluded = p.excluded; keywords = p.keywords
                    }
                }
                if !presets.presets.isEmpty {
                    Divider()
                    Menu("حذف قالب") {
                        ForEach(presets.presets) { p in Button(p.name, role: .destructive) { presets.presets.removeAll { $0.id == p.id } } }
                    }
                }
            } label: { Label("القوالب", systemImage: "square.stack") }
            .fixedSize()
            if naming {
                TextField("اسم القالب", text: $presetName, prompt: Text("مثال: الكتابة")).frame(maxWidth: 220).onSubmit(savePreset)
                Button("حفظ", action: savePreset).disabled(presetName.trimmingCharacters(in: .whitespaces).isEmpty)
                Button("إلغاء") { naming = false }
            } else {
                Button { naming = true } label: { Label("حفظ كقالب", systemImage: "plus.square.on.square") }
                    .disabled(apps.isEmpty && sites.isEmpty)
            }
            Spacer()
        }
        .buttonStyle(.borderless)
    }

    private func savePreset() {
        let name = presetName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        presets.presets.removeAll { $0.name == name }
        presets.presets.append(WorkPreset(name: name, apps: apps, sites: sites, excluded: excluded, keywords: keywords))
        presetName = ""; naming = false
    }

    private func browserPanel(_ b: String) -> some View {
        let recent = Dictionary(grouping: events.filter { $0.bundleID == b && $0.domain != nil }) { $0.domain! }
            .map { ($0.key, ActivitySummary.total($0.value)) }.sorted { $0.1 > $1.1 }.prefix(12)
        return VStack(alignment: .leading, spacing: 8) {
            Text("التبويبات المفتوحة الآن").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            if tabs.isEmpty {
                Text("لا توجد تبويبات مفتوحة، أو لم يُسمح بقراءة المتصفح بعد.").font(.caption).foregroundStyle(.secondary)
            }
            ForEach(Array(tabs.prefix(15).enumerated()), id: \.offset) { _, t in
                let key = normalizeSite(t.url).map { siteKey($0) } ?? t.url
                Toggle(isOn: siteBinding(key)) {
                    HStack(spacing: 6) {
                        SiteIcon(domain: siteHost(key), size: 16)
                        Text(t.title == t.url ? siteHost(key) : t.title).lineLimit(1).truncationMode(.tail).help(t.url)
                        Spacer(minLength: 6)
                        Text(siteHost(key)).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                }
                .toggleStyle(.checkbox)
            }
            Text("مواقع استخدمتها فيه مؤخرًا").font(.caption.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 4)
            FlowLayout(spacing: 6) {
                ForEach(Array(recent), id: \.0) { d, t in
                    let on = sites.contains(d)
                    Button { resign(); if on { sites.removeAll { $0 == d } } else { sites.append(d) } } label: {
                        HStack(spacing: 4) {
                            SiteIcon(domain: d, size: 14); Text(verbatim: shortLink(d)).lineLimit(1).help(d); Text(durationText(t)).font(.caption).foregroundStyle(.secondary)
                            if on { Image(systemName: "checkmark").font(.caption.bold()) }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 4)
                        .background(on ? Color.accentColor.opacity(0.22) : Color.primary.opacity(0.06), in: Capsule())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(10)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 10))
    }

    /// A tab is kept as its site (youtube.com) — or the full path for a specific page/channel.
    private func siteKey(_ normalized: String) -> String {
        let parts = normalized.split(separator: "/")
        guard let host = parts.first else { return normalized }
        // youtube.com/@channel or a specific path stays as is; plain pages keep only the site.
        if parts.count > 1, parts[1].hasPrefix("@") { return host + "/" + parts[1] }
        return String(host)
    }

    private func siteHost(_ s: String) -> String { String(s.split(separator: "/").first ?? Substring(s)) }

    private func siteBinding(_ key: String) -> Binding<Bool> {
        Binding(get: { sites.contains(key) }, set: { on in resign(); if on { if !sites.contains(key) { sites.append(key) } } else { sites.removeAll { $0 == key } } })
    }

    private func toggle(_ b: String) {
        resign()
        if openBrowser == b { openBrowser = nil; return }
        openBrowser = b
        tabs = BrowserURL.openTabs(bundleID: b)
    }

    /// A name without a dot is an app ("Pages", "Notes"); anything with a dot is a site or link.
    private func addLink() {
        let text = link.trimmingCharacters(in: .whitespaces)
        defer { link = "" }
        guard !text.isEmpty else { return }
        if !text.contains("."), let app = findApp(text) { addApp(app); return }
        if let s = normalizeSite(text), !sites.contains(s) { sites.append(s) }
    }

    private func findApp(_ name: String) -> URL? {
        let dirs = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications", "/Applications/Utilities"]
        for d in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: d) else { continue }
            if let hit = items.first(where: { $0.hasSuffix(".app") && $0.localizedCaseInsensitiveContains(name) }) {
                return URL(fileURLWithPath: d).appendingPathComponent(hit)
            }
        }
        return nil
    }

    private func pickApps() {
        let p = NSOpenPanel()
        p.directoryURL = URL(fileURLWithPath: "/Applications")
        p.allowedContentTypes = [.application]
        p.allowsMultipleSelection = true
        if p.runModal() == .OK { p.urls.forEach(addApp) }
    }

    private func addApp(_ url: URL) {
        guard let id = Bundle(url: url)?.bundleIdentifier else { return }
        let name = FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        if !apps.contains(where: { $0.bundleID == id }) { apps.append(BlockedApp(bundleID: id, name: name)) }
        if !recentApps.contains(where: { $0.bundleID == id }) && !extraApps.contains(where: { $0.bundleID == id }) {
            extraApps.append(ActivityRow(id: id, title: name, duration: 0, bundleID: id, kind: .app))
        }
    }

    private func load() {
        let since = Calendar.current.date(byAdding: .day, value: -7, to: .now)!
        events = (try? tracker.db?.events(from: since, to: .now)) ?? []
        recentApps = Array(ActivitySummary.userApplications(events).prefix(12))
    }

    private func resign() { NSApp.keyWindow?.makeFirstResponder(nil) }
}
