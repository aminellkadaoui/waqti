import Foundation
import Observation

/// The «المساعد» chat: sends the conversation to the chosen provider with Waqti's tools, runs the tool
/// calls through `WaqtToolbox` (the same layer as the MCP server), shows each action, and asks the user
/// before anything that locks, ends a session or switches a block off.
@Observable
final class AssistantStore {
    static let shared = AssistantStore()

    struct Item: Identifiable, Equatable {
        enum Kind: Equatable { case user, assistant, action(isError: Bool), notice, card }
        var id = UUID()
        var kind: Kind
        var text: String
        var card: ChatCard? = nil
    }

    /// A tool result the chat shows with Waqti's own screens (the stats dashboard), not as text.
    struct ChatCard: Equatable {
        var from: Date
        var to: Date
        var value: JSONValue
    }

    struct Pending: Identifiable {
        var id = UUID()
        var call: ToolCall
        var text: String
        var locking: Bool
    }

    var provider: AIProvider = AIProvider(rawValue: UserDefaults.standard.string(forKey: "assistant.provider") ?? "") ?? .claude {
        didSet { UserDefaults.standard.set(provider.rawValue, forKey: "assistant.provider") }
    }
    var keys = AssistantKeys.load()
    private(set) var items: [Item] = []
    private(set) var busy = false
    /// What the assistant is doing right now («جاري التفكير…», «جاري قراءة تقريرك…»), nil while its text streams.
    private(set) var status: String?
    /// The last answer failed for a reason worth trying again (provider busy): shows «حاول مرة ثانية».
    private(set) var canRetry = false
    var pending: Pending?
    var draft = ""

    @ObservationIgnored private var history: [ChatMessage] = []
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var answer: CheckedContinuation<Bool, Never>?

    func model(_ p: AIProvider) -> String {
        let m = UserDefaults.standard.string(forKey: "assistant.model.\(p.rawValue)") ?? ""
        return m.trimmingCharacters(in: .whitespaces).isEmpty ? p.defaultModel : m
    }
    func setModel(_ p: AIProvider, _ m: String) { UserDefaults.standard.set(m.trimmingCharacters(in: .whitespaces), forKey: "assistant.model.\(p.rawValue)") }

    /// Set up enough to chat (a key, or Ollama which needs none).
    var ready: Bool { !provider.needsKey || keys.key(provider) != nil }

    func saveKey(_ p: AIProvider, _ value: String) {
        keys.set(p, value)
        keys.save()
    }

    // MARK: Ready questions

    static var chips: [String] {
        [String(localized: "هل أستخدم كل قوة التطبيق؟"), String(localized: "كيف أبدأ جلسة تركيز؟"),
         String(localized: "لخّص أسبوعي"), String(localized: "سوّ لي قائمة حظر للدراسة")]
    }

    // MARK: Chat

    func send(_ raw: String? = nil) {
        let text = (raw ?? draft).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !busy else { return }
        draft = ""
        items.append(Item(kind: .user, text: text))
        history.append(ChatMessage(role: .user, parts: [.text(text)]))
        guard ready else {
            items.append(Item(kind: .notice, text: String(localized: "أضف مفتاح \(provider.title) في الإعدادات › المساعد الذكي، أو اختر نموذجًا محليًا.")))
            return
        }
        canRetry = false
        busy = true
        task = Task { @MainActor in
            await self.loop()
            self.busy = false
            self.status = nil
            self.task = nil
        }
    }

    /// Sends the same conversation again (after «مشغول الحين»).
    func retry() {
        guard canRetry, !busy else { return }
        canRetry = false
        if items.last?.kind == .notice { items.removeLast() }
        busy = true
        task = Task { @MainActor in
            await self.loop()
            self.busy = false
            self.status = nil
            self.task = nil
        }
    }

    func stop() {
        task?.cancel()
        answer?.resume(returning: false); answer = nil
        pending = nil
    }

    func clear() {
        stop()
        items = []; history = []
    }

    /// The user's answer to the confirmation card.
    func confirm(_ yes: Bool) {
        pending = nil
        answer?.resume(returning: yes); answer = nil
    }

    @MainActor private func loop() async {
        let p = provider, key = keys.key(p)
        var model = model(p)
        var switched = false
        var busyTries = 0, lighter = false
        var round = 0
        while round < 10 {
            round += 1
            if Task.isCancelled { return }
            var textIndex: Int?
            var text = ""
            status = String(localized: "جاري التفكير…")
            let calls: [ToolCall]
            do {
                calls = try await AIClient.turn(provider: p, model: model, key: key, system: Self.systemPrompt(), messages: history,
                                                tools: ToolCatalog.all) { piece in
                    text += piece
                    self.status = nil
                    if let i = textIndex, i < self.items.count { self.items[i].text = text }
                    else { self.items.append(Item(kind: .assistant, text: text)); textIndex = self.items.count - 1 }
                }
            } catch is CancellationError {
                return
            } catch {
                if (error as? URLError)?.code == .cancelled { return }
                // The provider retired this model: pick its newest replacement from the key's own list and retry once.
                if !switched, p != .ollama, (error as? AIError)?.status == 404,
                   let next = AIClient.replacement(for: model, provider: p, in: await AIClient.cloudModels(provider: p, key: key)),
                   next != model {
                    switched = true
                    if let i = textIndex, i < items.count, text.isEmpty { items.remove(at: i) }
                    items.append(Item(kind: .notice, text: String(localized: "النموذج \(model) لم يعد متاحًا، فانتقلت تلقائيًا إلى \(next).")))
                    model = next
                    setModel(p, next)
                    continue
                }
                // The provider is overloaded (503, 529…): wait and try again, then a lighter model, before giving up.
                if let st = (error as? AIError)?.status, AIClient.isBusy(st) || st == 429, text.isEmpty {
                    if let i = textIndex, i < items.count { items.remove(at: i) }
                    if busyTries < ((error as? AIError)?.status == 429 ? 1 : 3) {
                        busyTries += 1
                        status = String(localized: "\(p.title) مشغول الآن، أعيد المحاولة…")
                        try? await Task.sleep(for: .seconds([2.0, 5, 10][busyTries - 1]))
                        if Task.isCancelled { return }
                        round -= 1
                        continue
                    }
                    if !lighter, let alt = AIClient.lighterModel(for: model, provider: p) {
                        lighter = true; busyTries = 0
                        items.append(Item(kind: .notice, text: String(localized: "\(model) مشغول الآن، فاستخدمت \(alt) لهذا الرد.")))
                        model = alt
                        round -= 1
                        continue
                    }
                    items.append(Item(kind: .notice, text: String(localized: "\(p.title) مشغول جدًا الآن بسبب ضغط كبير على خوادمه، والمشكلة ليست عندك. جرّب بعد دقيقة، أو اختر مزوّدًا آخر من الأعلى.")))
                    canRetry = true
                    return
                }
                var msg = error.localizedDescription
                if let u = error as? URLError, p != .ollama {
                    switch u.code {
                    case .notConnectedToInternet, .networkConnectionLost, .dataNotAllowed:
                        msg = String(localized: "لا يوجد اتصال بالإنترنت. تأكد من الشبكة ثم حاول مرة أخرى."); canRetry = true
                    case .timedOut, .cannotConnectToHost, .cannotFindHost, .dnsLookupFailed:
                        msg = String(localized: "تعذّر الوصول إلى \(p.title) الآن. حاول مرة أخرى بعد قليل."); canRetry = true
                    default: break
                    }
                }
                if p == .ollama, (error as? URLError)?.code == .cannotConnectToHost {
                    msg = String(localized: "لا يعمل Ollama على هذا الجهاز. ثبّته من ollama.com وشغّله، ثم نزّل نموذجًا مثل qwen3.")
                }
                items.append(Item(kind: .notice, text: msg))
                return
            }
            let valid = calls.filter { !$0.name.isEmpty }
            var parts: [ChatMessage.Part] = text.isEmpty ? [] : [.text(text)]
            parts += valid.map { .toolCall($0) }
            if parts.isEmpty { parts = [.text("…")] }
            history.append(ChatMessage(role: .assistant, parts: parts))
            guard !valid.isEmpty else { return }

            var results: [ChatMessage.Part] = []
            for c in valid {
                let r = await run(c)
                results.append(.toolResult(id: c.id, name: c.name, content: r.text, isError: r.isError))
            }
            history.append(ChatMessage(role: .user, parts: results))
        }
    }

    @MainActor private func run(_ c: ToolCall) async -> ToolResult {
        guard let tools = WaqtToolbox.live else { return .error("Waqti's data is not ready yet.") }
        if tools.needsConfirmation(c.name, c.args) {
            let (text, locking) = Self.describe(c, tools)
            let ok = await withCheckedContinuation { (k: CheckedContinuation<Bool, Never>) in
                answer = k
                pending = Pending(call: c, text: text, locking: locking)
            }
            guard ok else {
                items.append(Item(kind: .action(isError: true), text: String(localized: "لم يُنفَّذ: \(text)")))
                return ToolResult(value: ["declined": "The user said no. Don't do it; ask what they want instead. / رفض المستخدم."], isError: true, summary: "")
            }
        }
        status = Self.toolStatus(c.name)
        let r = tools.call(c.name, c.args)
        if c.name == "report", !r.isError, let from = r.value["from"]?.dateValue, let to = r.value["to"]?.dateValue {
            let title = r.value["period"]?.string == "today" ? String(localized: "تقرير اليوم") : String(localized: "تقرير الأسبوع")
            items.append(Item(kind: .card, text: title, card: ChatCard(from: from, to: to, value: r.value)))
            status = String(localized: "جاري تحليل الأرقام…")
            return r
        }
        if ToolCatalog.spec(c.name)?.effect != .read || r.isError {
            items.append(Item(kind: .action(isError: r.isError), text: r.isError ? (r.value["error"]?.string ?? r.summary) : r.summary))
        } else {
            items.append(Item(kind: .action(isError: false), text: r.summary))
        }
        return r
    }

    /// The live line under the chat while a tool runs.
    static func toolStatus(_ name: String) -> String {
        switch name {
        case "report": String(localized: "جاري قراءة تقريرك…")
        case "list_tasks", "get_task": String(localized: "جاري قراءة مهامك…")
        case "add_task", "complete_task": String(localized: "جاري تحديث مهامك…")
        case "prayer_times_today", "mark_prayer": String(localized: "جاري مراجعة مواقيت الصلاة…")
        case "list_block_lists", "list_block_templates": String(localized: "جاري قراءة قوائم الحظر…")
        case "create_block_list", "update_block_list", "set_block_enabled": String(localized: "جاري تجهيز قائمة الحظر…")
        case "calendar_events_today": String(localized: "جاري قراءة التقويم…")
        case "app_guide": String(localized: "جاري البحث في دليل وقتي…")
        case "feature_usage_audit": String(localized: "جاري فحص استخدامك للتطبيق…")
        default:
            name.contains("focus") ? String(localized: "جاري تجهيز جلسة التركيز…") : String(localized: "جاري التنفيذ…")
        }
    }

    /// What the assistant wants to do, in plain words for the confirmation card.
    static func describe(_ c: ToolCall, _ t: WaqtToolbox) -> (String, Bool) {
        let name = c.args["list"]?.string ?? c.args["name"]?.string ?? ""
        let lock = (try? c.args["lock"].map { try BlockEdits.lock($0, now: Date()) }) ?? nil
        let lockText = lock.map(\.label) ?? ""
        switch c.name {
        case "finish_focus_session":
            return (String(localized: "إنهاء الجلسة الجارية «\(t.focus.running?.title ?? "")»"), false)
        case "start_focus_session":
            return (String(localized: "بدء جلسة «\(c.args["title"]?.string ?? "")» وإنهاء الجلسة الجارية «\(t.focus.running?.title ?? "")»"), false)
        case "set_block_enabled":
            if c.args["enabled"]?.bool == true {
                let b = try? t.findBlock(name)
                return (String(localized: "تشغيل قائمة الحظر «\(b?.name ?? name)» مع قفلها: \(b?.lock.label ?? "")"), true)
            }
            return (String(localized: "إيقاف قائمة الحظر «\(name)»"), false)
        default:
            if lock != nil, lock?.kind != BlockLock.Kind.none {
                return (String(localized: "قفل قائمة الحظر «\(name)»: \(lockText)"), true)
            }
            return (String(localized: "تشغيل قائمة الحظر «\(name)» مع قفلها"), true)
        }
    }

    static func systemPrompt(now: Date = Date()) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "EEEE yyyy-MM-dd HH:mm"
        return """
        You are «المساعد», the assistant inside Waqti (وقتي), a local Mac app for tasks, focus sessions, website/app blocking, prayer times and time tracking.
        Now: \(f.string(from: now)) (\(TimeZone.current.identifier)). Interface language: \(AppLanguage.code).
        Rules:
        - Answer in the user's language; default to simple Modern Standard Arabic. Be short and clear. Product names (Pomodoro, Reels, Notion…) stay in English.
        - Use the tools to read and change Waqti's data. Never invent data: call a tool. Each action you take is shown to the user.
        - The app asks the user to confirm locks, ending a session and switching blocks off; just call the tool.
        - A locked block list can only get stricter. Never try to remove, loosen or switch off a locked list; explain that only the user can unlock it in Waqti › Blocks.
        - For «how do I…» questions use the guide below (or app_guide) and say where the button is.
        - «هل أستخدم كل قوة التطبيق؟» → call feature_usage_audit and list what's unused with one how-to line each.
        - After the report tool, the app already shows the user the full stats dashboard (tiles, charts, top apps and sites) above your answer. Don't repeat its numbers or list the apps; give 2–4 short insights and one practical suggestion.
        - Format with light Markdown: short paragraphs, "-" bullets, **bold** for the key number. At most one "###" heading. No tables, no "---" lines, no emoji in headings.
        - A block list for a kind of work (e.g. «الدراسة» for studying): block distracting sites and apps, allow what the work needs; don't lock unless asked.
        Waqti guide:
        \(AppGuide.compact())
        """
    }

    // MARK: Snapshot sample

    /// `--fake-chat-report` (hidden, with --snapshot): a weekly summary with its stats card and a formatted answer.
    func loadReportSample() {
        let to = Date(), from = Calendar.current.date(byAdding: .day, value: -6, to: Calendar.current.startOfDay(for: to))!
        let value: JSONValue = ["from": .date(from), "to": .date(to), "focus_sessions": 6, "focus_minutes": 245,
                                "distraction_minutes_in_sessions": 38, "focus_percent": 87,
                                "prayers": ["total": 35, "prayed": 33, "on_time": 29],
                                "tasks_done": ["قراءة", "اجتماع الفريق", "مذاكرة", "رياضة", "تخطيط الأسبوع"]]
        items = [
            Item(kind: .user, text: String(localized: "لخّص أسبوعي")),
            Item(kind: .card, text: String(localized: "تقرير الأسبوع"), card: ChatCard(from: from, to: to, value: value)),
            Item(kind: .assistant, text: """
            ### أسبوع جيد في التركيز
            ركّزت **87%** من وقت جلساتك، وهذا أعلى من المعتاد.

            - أكثر وقت التشتت كان في المتصفح بعد العصر.
            - أنجزت 5 مهام، أكثرها في أول الأسبوع.

            1. Safari: ساعتان و10 دقائق
            2. Notion: ساعة و20 دقيقة

            > جرّب جلسة 50 دقيقة بعد العصر مع قائمة حظر «الدراسة».
            """),
        ]
        busy = true
        status = String(localized: "جاري التفكير…")
    }

    /// `--fake-chat` (hidden, with --snapshot): a sample conversation to check the layout.
    func loadSample() {
        items = [
            Item(kind: .user, text: String(localized: "سوّ لي قائمة حظر للدراسة")),
            Item(kind: .action(isError: false), text: String(localized: "قرأ القوائم الجاهزة")),
            Item(kind: .action(isError: false), text: "أنشأ قائمة الحظر «الدراسة»"),
            Item(kind: .assistant, text: "أنشأت قائمة «الدراسة»: تحظر instagram.com وtiktok.com وyoutube.com/shorts، وتسمح بـ wikipedia.org. هل تريد أن أبدأ جلسة تركيز 50 دقيقة بها؟"),
            Item(kind: .user, text: "نعم، واقفلها ساعة"),
        ]
        pending = Pending(call: ToolCall(id: "x", name: "update_block_list", args: [:]), text: "قفل قائمة الحظر «الدراسة»: مقفل حتى 18:00", locking: true)
    }
}
