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
                        if store.busy, store.pending == nil, let st = store.status {
                            ThinkingLine(status: st).id("thinking")
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }
                    .padding(16)
                    .frame(maxWidth: 760)
                    .frame(maxWidth: .infinity)
                }
                .onChange(of: store.items) {
                    // `--chat-top` (hidden, with --snapshot): stay at the top to check the first card.
                    guard !CommandLine.arguments.contains("--chat-top") else { return }
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
                .onChange(of: store.status) {
                    guard !CommandLine.arguments.contains("--chat-top") else { return }
                    withAnimation { proxy.scrollTo("bottom", anchor: .bottom) }
                }
            }
            if let p = store.pending { confirmCard(p) }
            if store.canRetry, !store.busy {
                Button { store.retry() } label: { Label("حاول مرة أخرى", systemImage: "arrow.clockwise") }
                    .controlSize(.large).padding(.bottom, 6)
            }
            if !store.items.isEmpty, !store.busy, store.pending == nil { chips.padding(.horizontal, 16).padding(.bottom, 6) }
            input
        }
        .navigationTitle("المساعد")
        .task {
            if CommandLine.arguments.contains("--fake-chat-report") { store.loadReportSample() }
            else if CommandLine.arguments.contains("--fake-chat") { store.loadSample() }
        }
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
            ChatMarkdown(text: item.text)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
        case .card:
            if let c = item.card { ReportCard(card: c, title: item.text) }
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
            TextField("اكتب طلبك… مثل: ابدأ جلسة مذاكرة 50 دقيقة", text: $store.draft, axis: .vertical)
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

// MARK: - Answer formatting

/// The assistant's Markdown as real blocks: headings, paragraphs, bullet and numbered lists, quotes, code
/// and simple tables. Arabic lines keep a right-to-left base direction even when they start with an English
/// name («Brave Browser: 4 ساعات»), so numbers and words stay in reading order.
struct ChatMarkdown: View {
    let text: String

    enum Block: Equatable {
        case heading(Int, String)
        case paragraph(String)
        case bullet(Int, String)
        case numbered(Int, String, String)
        case quote(String)
        case code(String)
        case table([[String]])
        case rule
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(Array(Self.blocks(text).enumerated()), id: \.offset) { _, b in view(b) }
        }
        .textSelection(.enabled)
    }

    @ViewBuilder private func view(_ b: Block) -> some View {
        switch b {
        case .heading(let level, let t):
            Text(Self.inline(t)).font(level <= 1 ? Typo.heading(20) : level == 2 ? Typo.heading(17) : .headline)
                .padding(.top, 4)
        case .paragraph(let t):
            Text(Self.inline(t)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
        case .bullet(let depth, let t):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: depth == 0 ? "•" : "◦").foregroundStyle(.secondary)
                Text(Self.inline(t)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 18)
        case .numbered(let depth, let n, let t):
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: n).monospacedDigit().foregroundStyle(.secondary).frame(minWidth: 18, alignment: .leading)
                Text(Self.inline(t)).lineSpacing(3).fixedSize(horizontal: false, vertical: true)
            }
            .padding(.leading, CGFloat(depth) * 18)
        case .quote(let t):
            HStack(spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(.tertiary).frame(width: 3)
                Text(Self.inline(t)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        case .code(let t):
            Text(verbatim: t).font(.callout.monospaced())
                .environment(\.layoutDirection, .leftToRight)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(10)
                .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        case .table(let rows):
            Grid(alignment: .leading, horizontalSpacing: 14, verticalSpacing: 6) {
                ForEach(Array(rows.enumerated()), id: \.offset) { i, r in
                    GridRow {
                        ForEach(Array(r.enumerated()), id: \.offset) { _, c in
                            Text(Self.inline(c)).fontWeight(i == 0 ? .semibold : .regular)
                        }
                    }
                    if i == 0 { Divider().gridCellUnsizedAxes(.horizontal) }
                }
            }
            .padding(10)
            .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 8))
        case .rule:
            Divider().padding(.vertical, 2)
        }
    }

    /// Inline Markdown (bold, italic, code, links); RTL mark first when the line has Arabic in it.
    static func inline(_ s: String) -> AttributedString {
        let rtl = s.unicodeScalars.contains { (0x0600...0x06FF).contains($0.value) || (0x0750...0x077F).contains($0.value) }
        let src = (rtl ? "\u{200F}" : "") + s
        return (try? AttributedString(markdown: src, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(src)
    }

    /// Splits the text into blocks (pure: tested).
    static func blocks(_ text: String) -> [Block] {
        var out: [Block] = []
        var para: [String] = []
        var table: [[String]] = []
        var code: [String]?
        func flushPara() { if !para.isEmpty { out.append(.paragraph(para.joined(separator: "\n"))); para = [] } }
        func flushTable() { if !table.isEmpty { out.append(.table(table)); table = [] } }
        for raw in text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("```") {
                if let c = code { out.append(.code(c.joined(separator: "\n"))); code = nil } else { flushPara(); flushTable(); code = [] }
                continue
            }
            if code != nil { code?.append(raw); continue }
            if line.hasPrefix("|"), line.hasSuffix("|"), line.count > 1 {
                flushPara()
                let cells = line.dropFirst().dropLast().split(separator: "|", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
                if !cells.allSatisfy({ $0.allSatisfy { "-: ".contains($0) } }) { table.append(cells) }
                continue
            }
            flushTable()
            if line.isEmpty { flushPara(); continue }
            let indent = raw.prefix { $0 == " " || $0 == "\t" }.reduce(0) { $0 + ($1 == "\t" ? 4 : 1) }
            let depth = min(3, indent / 2)
            if let m = line.firstMatch(of: #/^(#{1,6})\s+(.+)$/#) {
                flushPara(); out.append(.heading(m.1.count, String(m.2).trimmingCharacters(in: CharacterSet(charactersIn: "# ")))); continue
            }
            if line.wholeMatch(of: #/^([-*_]\s*){3,}$/#) != nil { flushPara(); out.append(.rule); continue }
            if let m = line.firstMatch(of: #/^[-*•+]\s+(.+)$/#) { flushPara(); out.append(.bullet(depth, String(m.1))); continue }
            if let m = line.firstMatch(of: #/^(\d{1,3})[.)]\s+(.+)$/#) { flushPara(); out.append(.numbered(depth, "\(m.1).", String(m.2))); continue }
            if let m = line.firstMatch(of: #/^>\s?(.*)$/#) { flushPara(); out.append(.quote(String(m.1))); continue }
            para.append(line)
        }
        if let c = code { out.append(.code(c.joined(separator: "\n"))) }
        flushPara(); flushTable()
        return out
    }
}

// MARK: - Thinking line

/// «جاري التفكير…» with a light sweeping across the words, like the big chat apps, so a slow reply never
/// looks frozen. A long plain wait moves through a few phrases.
struct ThinkingLine: View {
    let status: String
    @State private var since = Date()

    private static let waiting = [String(localized: "جاري التفكير…"), String(localized: "أراجع بياناتك…"), String(localized: "أجهّز الرد…")]

    var body: some View {
        TimelineView(.animation) { ctx in
            let t = ctx.date.timeIntervalSince(since)
            let phrase = status == Self.waiting[0] ? Self.waiting[min(Self.waiting.count - 1, Int(t / 4))] : status
            let phase = CGFloat(t.truncatingRemainder(dividingBy: 1.6) / 1.6)
            HStack(spacing: 8) {
                Image(systemName: "sparkle")
                    .foregroundStyle(Color.accentColor)
                    .scaleEffect(0.85 + 0.15 * CGFloat(sin(t * 3)))
                Text(verbatim: phrase)
                    .foregroundStyle(.secondary)
                    .overlay {
                        LinearGradient(stops: [.init(color: .clear, location: max(0, phase * 1.6 - 0.5)),
                                               .init(color: .primary.opacity(0.9), location: max(0, min(1, phase * 1.6 - 0.25))),
                                               .init(color: .clear, location: min(1, phase * 1.6))],
                                       startPoint: .trailing, endPoint: .leading)
                            .mask(Text(verbatim: phrase))
                    }
                    .contentTransition(.opacity)
            }
            .font(.callout)
        }
        .padding(.vertical, 4)
        .onChange(of: status) { since = Date() }
    }
}

// MARK: - Report card

/// The «report» tool result as Waqti's own screens: the session/prayer/task numbers on top, then the
/// statistics dashboard itself (same tiles, charts and app/site lists) for that period.
struct ReportCard: View {
    let card: AssistantStore.ChatCard
    let title: String
    @State private var open = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Button { withAnimation(.timingCurve(0.75, 0, 0.25, 1, duration: 0.35)) { open.toggle() } } label: {
                HStack {
                    Label(title, systemImage: "chart.bar.xaxis").font(.headline)
                    Text(verbatim: period).font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: "chevron.down").rotationEffect(.degrees(open ? 0 : 90)).foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                    GridRow {
                        StatsTile(title: "جلسات التركيز") {
                            Text(verbatim: "\(v("focus_sessions"))").font(.system(size: 30, weight: .semibold)).monospacedDigit()
                            Text(verbatim: durationText(Double(v("focus_minutes")) * 60)).foregroundStyle(.secondary)
                        }
                        StatsTile(title: "نسبة التركيز") {
                            if let p = card.value["focus_percent"]?.int {
                                Text(Double(p) / 100, format: .percent.precision(.fractionLength(0)))
                                    .font(.system(size: 30, weight: .semibold)).monospacedDigit()
                                Text("تشتت \(durationText(Double(v("distraction_minutes_in_sessions")) * 60))").foregroundStyle(.secondary)
                            } else { StatsTileEmpty(text: "لا جلسات بعد") }
                        }
                        StatsTile(title: "الصلاة في وقتها") {
                            let pr = card.value["prayers"]
                            Text(verbatim: "\(pr?["on_time"]?.int ?? 0)/\(pr?["total"]?.int ?? 0)")
                                .font(.system(size: 30, weight: .semibold)).monospacedDigit()
                            Text("صُلّيت \(pr?["prayed"]?.int ?? 0)").foregroundStyle(.secondary)
                        }
                        StatsTile(title: "مهام منجزة") {
                            let done = card.value["tasks_done"]?.array?.compactMap(\.string) ?? []
                            Text(verbatim: "\(done.count)").font(.system(size: 30, weight: .semibold)).monospacedDigit()
                            ForEach(done.prefix(3), id: \.self) { Text(verbatim: $0).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                        }
                    }
                }
                StatsView(embeddedRange: DateInterval(start: card.from, end: max(card.to, card.from.addingTimeInterval(60))))
            }
        }
        .padding(14)
        .background(.quaternary.opacity(0.2), in: RoundedRectangle(cornerRadius: 14))
        .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(.quaternary))
    }

    private func v(_ k: String) -> Int { card.value[k]?.int ?? 0 }

    private var period: String {
        let f = DateFormatter(); f.locale = AppLanguage.locale; f.dateFormat = "d MMM"
        return Calendar.current.isDate(card.from, inSameDayAs: card.to) ? f.string(from: card.from) : "\(f.string(from: card.from)) – \(f.string(from: card.to))"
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
            Text("خادم MCP محلي: يتكلم Claude مع وقتي على جهازك فقط. اطلب منه مثلًا: «ابدأ جلسة مذاكرة 50 دقيقة واحظر إنستغرام».")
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
