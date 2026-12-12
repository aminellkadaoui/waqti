import AppKit
import SwiftUI

/// Sidebar › «المساعد»: chat with the chosen AI provider, which uses Waqti's tools.
struct AssistantView: View {
    @State private var store = AssistantStore.shared
    @State private var activity = AssistantActivity.shared

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 10) {
                        if store.items.isEmpty { welcome }
                        ForEach(store.items) { item in row(item).id(item.id) }
                        if store.busy, store.pending == nil {
                            ProgressView().controlSize(.small).padding(.vertical, 4)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: store.items) { withAnimation { proxy.scrollTo("bottom", anchor: .bottom) } }
            }
            if let p = store.pending { confirmCard(p) }
            if !store.items.isEmpty, !store.busy, store.pending == nil { chips.padding(.horizontal, 16).padding(.bottom, 6) }
            input
        }
        .navigationTitle("المساعد")
        .task { if CommandLine.arguments.contains("--fake-chat") { store.loadSample() } }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Menu {
                Picker("المزوّد", selection: $store.provider) {
                    ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.inline)
            } label: { Text(verbatim: store.provider.title) }
            .frame(width: 190)
            Text(verbatim: store.model(store.provider)).font(.callout.monospaced()).foregroundStyle(.secondary)
            Spacer()
            if !activity.entries.isEmpty {
                Menu {
                    ForEach(activity.entries.reversed()) { e in Text(verbatim: e.summary) }
                } label: { Label("ما فعله Claude من خارج وقتي", systemImage: "point.3.connected.trianglepath.dotted") }
                .fixedSize()
            }
            Button { store.clear() } label: { Label("محادثة جديدة", systemImage: "square.and.pencil") }
                .disabled(store.items.isEmpty)
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
    }

    @ViewBuilder private var welcome: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label("اطلب من المساعد ما تريد في وقتي", systemImage: "bubble.left.and.text.bubble.right")
                .font(.title3.weight(.semibold))
            Text("يضيف المهام، ويبدأ جلسات التركيز، وينشئ قوائم الحظر، ويقرأ تقاريرك ومواقيت الصلاة. يعرض كل خطوة يقوم بها، ويسألك قبل أي قفل أو إنهاء.")
                .foregroundStyle(.secondary)
            if !store.ready { AssistantSetupCard() }
            chips
            Text("تُرسَل المحادثة فقط إلى المزوّد الذي تختاره، أو لا تخرج من جهازك مع Ollama.")
                .font(.caption).foregroundStyle(.secondary)
        }
        .padding(.bottom, 8)
    }

    private var chips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AssistantStore.chips, id: \.self) { q in
                    Button { store.send(q) } label: {
                        Text(verbatim: q).padding(.horizontal, 10).padding(.vertical, 5)
                            .background(.quaternary, in: Capsule())
                    }
                    .buttonStyle(.plain)
                    .disabled(store.busy)
                }
            }
        }
    }

    @ViewBuilder private func row(_ item: AssistantStore.Item) -> some View {
        switch item.kind {
        case .user:
            HStack {
                Spacer(minLength: 60)
                Text(verbatim: item.text).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.85), in: RoundedRectangle(cornerRadius: 12))
                    .foregroundStyle(.white)
            }
        case .assistant:
            HStack {
                Text(Self.markdown(item.text)).textSelection(.enabled)
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.quaternary.opacity(0.6), in: RoundedRectangle(cornerRadius: 12))
                Spacer(minLength: 60)
            }
        case .action(let isError):
            Label { Text(verbatim: item.text) } icon: {
                Image(systemName: isError ? "exclamationmark.triangle" : "checkmark.circle").foregroundStyle(isError ? .orange : .green)
            }
            .font(.callout).foregroundStyle(.secondary)
        case .notice:
            Label { Text(verbatim: item.text) } icon: { Image(systemName: "info.circle").foregroundStyle(.orange) }
                .font(.callout)
                .padding(10).background(.orange.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func confirmCard(_ p: AssistantStore.Pending) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Label("يريد المساعد أن يقوم بهذا:", systemImage: p.locking ? "lock" : "questionmark.circle").font(.headline)
            Text(verbatim: p.text)
            if p.locking {
                Text("بعد القفل لا يمكن تخفيف القائمة أو إيقافها قبل انتهائه.").font(.callout).foregroundStyle(.secondary)
            }
            HStack {
                Button("نفّذ") { store.confirm(true) }.keyboardShortcut(.defaultAction)
                Button("لا") { store.confirm(false) }.keyboardShortcut(.cancelAction)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 12))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private var input: some View {
        HStack(alignment: .bottom, spacing: 8) {
            TextField("اكتب طلبك… مثل: ابدأ جلسة سكربتات 50 دقيقة", text: $store.draft, axis: .vertical)
                .textFieldStyle(.plain)
                .lineLimit(1...6)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 10))
                .onSubmit { store.send() }
            if store.busy {
                Button { store.stop() } label: { Image(systemName: "stop.circle.fill").font(.title2) }
                    .buttonStyle(.plain).help(Text("إيقاف"))
            } else {
                Button { store.send() } label: { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .buttonStyle(.plain).foregroundStyle(Color.accentColor)
                    .disabled(store.draft.trimmingCharacters(in: .whitespaces).isEmpty)
                    .help(Text("إرسال"))
            }
        }
        .padding(.horizontal, 16).padding(.vertical, 10)
        .overlay(alignment: .top) { Divider() }
    }

    static func markdown(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// Provider, key and model, in the chat (when not set up yet) and in Settings.
struct AssistantSetupCard: View {
    @State private var store = AssistantStore.shared
    @State private var key = ""
    @State private var model = ""
    @State private var ollamaModels: [String] = []
    @State private var saved = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("المزوّد", selection: $store.provider) {
                ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
            }
            .pickerStyle(.segmented)
            if store.provider.needsKey {
                HStack {
                    SecureField(store.keys.key(store.provider) == nil ? String(localized: "الصق مفتاح API هنا") : String(localized: "المفتاح محفوظ · الصق مفتاحًا جديدًا لتغييره"), text: $key)
                        .textFieldStyle(.roundedBorder)
                    Button("حفظ") { store.saveKey(store.provider, key); key = ""; saved = true }
                        .disabled(key.trimmingCharacters(in: .whitespaces).isEmpty)
                    if store.keys.key(store.provider) != nil {
                        Button("حذف المفتاح", role: .destructive) { store.saveKey(store.provider, ""); saved = false }
                    }
                }
                HStack(spacing: 4) {
                    Text("المفتاح يُحفظ في ملف على جهازك فقط، ولا يظهر في السجلات. التكلفة على حسابك عند المزوّد.")
                        .font(.callout).foregroundStyle(.secondary)
                    if let u = store.provider.keyPage { Link("احصل على مفتاح", destination: u).font(.callout) }
                }
            } else {
                HStack(spacing: 4) {
                    Text("مجاني ويعمل بدون إنترنت: ثبّت Ollama، ثم نزّل نموذجًا يدعم الأدوات، مثل: ollama pull qwen3")
                        .font(.callout).foregroundStyle(.secondary).textSelection(.enabled)
                    if let u = store.provider.keyPage { Link("تنزيل Ollama", destination: u).font(.callout) }
                }
            }
            HStack {
                TextField("النموذج", text: $model, prompt: Text(verbatim: store.provider.defaultModel))
                    .textFieldStyle(.roundedBorder).frame(maxWidth: 260)
                    .onSubmit { store.setModel(store.provider, model) }
                    .onChange(of: model) { store.setModel(store.provider, model) }
                if store.provider == .ollama {
                    if !ollamaModels.isEmpty {
                        Menu("نماذجك") { ForEach(ollamaModels, id: \.self) { m in Button(m) { model = m } } }.fixedSize()
                    }
                    Button("تحديث القائمة") { Task { ollamaModels = await AIClient.ollamaModels() } }
                }
            }
            if saved { Text("حُفظ المفتاح.").font(.callout).foregroundStyle(.green) }
        }
        .onAppear { loadModel() }
        .onChange(of: store.provider) { loadModel(); saved = false }
    }

    private func loadModel() {
        let m = UserDefaults.standard.string(forKey: "assistant.model.\(store.provider.rawValue)") ?? ""
        model = m
    }
}

/// Settings › «المساعد الذكي».
struct AssistantSettings: View {
    @State private var confirmDesktop = false
    @State private var status: String?
    @State private var desktopLinked = ClaudeConnect.desktopLinked()
    @State private var copied = false

    var body: some View {
        Text("مساعد داخل وقتي ينفّذ طلباتك من المحادثة (الشريط الجانبي › المساعد). اختر المزوّد:")
            .foregroundStyle(.secondary)
        AssistantSetupCard()
        VStack(alignment: .leading, spacing: 8) {
            Text("التحكم بوقتي من Claude").font(.headline)
            Text("خادم MCP محلي: يتكلم Claude مع وقتي على جهازك فقط. اطلب منه مثلًا: «ابدأ جلسة سكربتات 50 دقيقة واحظر إنستغرام».")
                .foregroundStyle(.secondary)
            HStack {
                Button(desktopLinked ? "أعد الربط بـ Claude Desktop" : "اربط بـ Claude Desktop") { confirmDesktop = true }
                if desktopLinked { Label("مربوط", systemImage: "checkmark.circle.fill").foregroundStyle(.green) }
            }
            Text("اربط بـ Claude Code: انسخ هذا الأمر والصقه في الطرفية.").font(.callout)
            HStack {
                Text(verbatim: ClaudeConnect.codeCommand).font(.callout.monospaced()).textSelection(.enabled)
                    .lineLimit(2).padding(6).background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 6))
                Button(copied ? "نُسخ" : "نسخ") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(ClaudeConnect.codeCommand, forType: .string)
                    copied = true
                }
            }
            if let s = status { Text(verbatim: s).font(.callout).foregroundStyle(.secondary) }
        }
        .padding(.top, 4)
        .alert("ربط وقتي بـ Claude Desktop؟", isPresented: $confirmDesktop) {
            Button("اربط") {
                do {
                    try ClaudeConnect.linkDesktop()
                    desktopLinked = true
                    status = String(localized: "تم. أغلق Claude Desktop وافتحه من جديد، وستجد أدوات وقتي فيه.")
                } catch { status = error.localizedDescription }
            }
            Button("إلغاء", role: .cancel) {}
        } message: {
            Text("سيضيف وقتي سطر «waqti» إلى ملف إعدادات Claude Desktop (claude_desktop_config.json) ويحتفظ بباقي الإعدادات ونسخة احتياطية.")
        }
    }
}

/// Writing the MCP entry for Claude Desktop, and the command for Claude Code.
enum ClaudeConnect {
    /// This binary (inside the installed app): `…/Waqti.app/Contents/MacOS/Waqt`.
    static var binaryPath: String {
        let p = Bundle.main.executablePath ?? "/Applications/Waqti.app/Contents/MacOS/Waqt"
        return p.contains(".app/") ? p : "/Applications/Waqti.app/Contents/MacOS/Waqt"
    }

    static var codeCommand: String {
        let p = binaryPath.contains(" ") ? "\"\(binaryPath)\"" : binaryPath
        return "claude mcp add --scope user waqti -- \(p) --mcp"
    }

    static var desktopConfigURL: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support/Claude/claude_desktop_config.json")
    }

    struct Failure: LocalizedError { var errorDescription: String? }

    /// Adds or replaces `mcpServers.waqti` and keeps everything else (pure: tested).
    static func merged(_ existing: Data?, path: String) throws -> Data {
        var root: [String: Any] = [:]
        if let d = existing, !d.isEmpty, !(String(data: d, encoding: .utf8) ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            guard let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else {
                throw Failure(errorDescription: String(localized: "ملف إعدادات Claude Desktop غير صالح، فلم يُغيَّر. أصلحه ثم حاول مجددًا."))
            }
            root = o
        }
        var servers = root["mcpServers"] as? [String: Any] ?? [:]
        servers["waqti"] = ["command": path, "args": ["--mcp"]]
        root["mcpServers"] = servers
        return try JSONSerialization.data(withJSONObject: root, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
    }

    static func linkDesktop() throws {
        let url = desktopConfigURL
        let old = try? Data(contentsOf: url)
        let new = try merged(old, path: binaryPath)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        if let old { try? old.write(to: url.appendingPathExtension("waqti-backup"), options: .atomic) }
        try new.write(to: url, options: .atomic)
    }

    static func desktopLinked() -> Bool {
        guard let d = try? Data(contentsOf: desktopConfigURL),
              let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any],
              let s = o["mcpServers"] as? [String: Any] else { return false }
        return s["waqti"] != nil
    }
}
