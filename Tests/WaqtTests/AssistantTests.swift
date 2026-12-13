import XCTest
@testable import Waqt

/// The MCP server (JSON-RPC), tool argument checks, lock safety, the feature audit and the provider streams.
final class AssistantTests: XCTestCase {
    var folder: URL!

    override func setUp() {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("waqt-assistant-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: folder) }

    /// A toolbox on temp files with block lists kept in memory.
    func toolbox(blocks: [BlockList] = [], now: Date = Date()) -> (WaqtToolbox, () -> [BlockList]) {
        var lists = blocks
        let t = WaqtToolbox(live: true, tasks: TaskStore(folder: folder), focus: FocusStore(folder: folder),
                            prayers: PrayerStore(folder: folder), prayerLog: PrayerLogStore(folder: folder),
                            getBlocks: { lists }, setBlocks: { lists = $0 },
                            lockState: { b in b.enabled ? LockCheck.check(b.lock, now: now) : .free },
                            blockStatus: { _ in "" }, events: { _, _ in [] })
        t.resolveApp = BlockEdits.bundleIDOnly
        t.now = { now }
        return (t, { lists })
    }

    func lockedList(now: Date = Date()) -> BlockList {
        var b = BlockList.new("Work")
        b.sites = ["instagram.com", "youtube.com"]
        b.exceptions = ["instagram.com/natgeo"]
        b.enabled = true
        b.lock.kind = .timer; b.lock.until = now.addingTimeInterval(3600); b.lock.lockedAt = now
        return b
    }

    // MARK: JSON-RPC

    func handler(_ call: @escaping (String, JSONValue) -> ToolResult = { n, _ in ToolResult(value: ["ran": .string(n)], summary: "") }) -> MCPServer.Handler {
        MCPServer.Handler(version: "1.0", call: call)
    }

    func reply(_ h: MCPServer.Handler, _ line: String) -> JSONValue? { h.handle(line: line).flatMap { JSONValue.parse($0) } }

    func testInitializeNegotiatesVersion() {
        let h = handler()
        let r = reply(h, #"{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2025-06-18","capabilities":{},"clientInfo":{"name":"t","version":"1"}}}"#)
        XCTAssertEqual(r?["id"], 1)
        XCTAssertEqual(r?["result"]?["protocolVersion"]?.string, "2025-06-18")
        XCTAssertEqual(r?["result"]?["serverInfo"]?["name"]?.string, "waqti")
        XCTAssertNotNil(r?["result"]?["capabilities"]?["tools"])
        let old = reply(h, #"{"jsonrpc":"2.0","id":"a","method":"initialize","params":{"protocolVersion":"1999-01-01"}}"#)
        XCTAssertEqual(old?["id"]?.string, "a")
        XCTAssertEqual(old?["result"]?["protocolVersion"]?.string, MCPServer.latestVersion)
    }

    func testNotificationsGetNoReply() {
        XCTAssertNil(handler().handle(line: #"{"jsonrpc":"2.0","method":"notifications/initialized"}"#))
    }

    func testToolsList() {
        let r = reply(handler(), #"{"jsonrpc":"2.0","id":2,"method":"tools/list"}"#)
        let tools = r?["result"]?["tools"]?.array ?? []
        XCTAssertEqual(tools.count, ToolCatalog.all.count)
        for t in tools {
            XCTAssertNotNil(t["name"]?.string)
            XCTAssertEqual(t["inputSchema"]?["type"]?.string, "object")
            XCTAssertFalse(t["description"]?.string?.isEmpty ?? true)
        }
        let names = Set(tools.compactMap { $0["name"]?.string })
        for n in ["add_task", "complete_task", "create_block_list", "update_block_list", "start_focus_session", "prayer_times_today",
                  "mark_prayer", "report", "calendar_events_today", "app_guide", "feature_usage_audit"] {
            XCTAssertTrue(names.contains(n), n)
        }
        XCTAssertEqual(tools.first { $0["name"]?.string == "list_tasks" }?["annotations"]?["readOnlyHint"], true)
    }

    func testToolsCall() {
        var got: (String, JSONValue)?
        let h = handler { n, a in got = (n, a); return ToolResult(value: ["ok": true], summary: "") }
        let r = reply(h, #"{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{"name":"report","arguments":{"period":"week"}}}"#)
        XCTAssertEqual(got?.0, "report")
        XCTAssertEqual(got?.1["period"]?.string, "week")
        XCTAssertEqual(r?["result"]?["isError"], false)
        XCTAssertEqual(r?["result"]?["content"]?.array?.first?["type"]?.string, "text")
        let err = reply(h, #"{"jsonrpc":"2.0","id":4,"method":"tools/call","params":{"name":"rm_rf","arguments":{}}}"#)
        XCTAssertEqual(err?["error"]?["code"]?.int, -32602)
    }

    func testErrors() {
        let h = handler()
        XCTAssertEqual(reply(h, "{not json")?["error"]?["code"]?.int, -32700)
        XCTAssertEqual(reply(h, #"{"jsonrpc":"2.0","id":5,"method":"nope"}"#)?["error"]?["code"]?.int, -32601)
        XCTAssertEqual(reply(h, #"{"id":6,"method":"ping"}"#)?["error"]?["code"]?.int, -32600)
        XCTAssertEqual(reply(h, #"{"jsonrpc":"2.0","id":7,"method":"ping"}"#)?["result"], .object([:]))
    }

    func testGuideResource() {
        let h = handler()
        let list = reply(h, #"{"jsonrpc":"2.0","id":8,"method":"resources/list"}"#)
        XCTAssertTrue(list?["result"]?["resources"]?.array?.contains { $0["uri"]?.string == "waqti://guide" } ?? false)
        let read = reply(h, #"{"jsonrpc":"2.0","id":9,"method":"resources/read","params":{"uri":"waqti://guide"}}"#)
        XCTAssertTrue(read?["result"]?["contents"]?.array?.first?["text"]?.string?.contains("الحظر") ?? false)
        XCTAssertEqual(reply(h, #"{"jsonrpc":"2.0","id":10,"method":"resources/read","params":{"uri":"waqti://x"}}"#)?["error"]?["code"]?.int, -32002)
    }

    // MARK: Argument checks

    func testValidation() {
        let add = ToolCatalog.spec("add_task")!
        XCTAssertTrue(ToolCatalog.validate(["title": "Script"], for: add).isEmpty)
        XCTAssertFalse(ToolCatalog.validate([:], for: add).isEmpty)                         // required
        XCTAssertFalse(ToolCatalog.validate(["title": "  "], for: add).isEmpty)             // blank
        XCTAssertFalse(ToolCatalog.validate(["title": 5], for: add).isEmpty)                // type
        XCTAssertFalse(ToolCatalog.validate(["title": "a", "status": "done"], for: add).isEmpty) // enum
        XCTAssertFalse(ToolCatalog.validate(["title": "a", "colour": "red"], for: add).isEmpty)  // unknown
        let start = ToolCatalog.spec("start_focus_session")!
        XCTAssertFalse(ToolCatalog.validate(["title": "x", "minutes": 0], for: start).isEmpty)  // range
        XCTAssertFalse(ToolCatalog.validate(["title": "x", "minutes": .number(2.5)], for: start).isEmpty)
        XCTAssertTrue(ToolCatalog.validate(["title": "x", "minutes": 50], for: start).isEmpty)
        let create = ToolCatalog.spec("create_block_list")!
        XCTAssertFalse(ToolCatalog.validate(["name": "x", "lock": ["kind": "forever"]], for: create).isEmpty)
        XCTAssertFalse(ToolCatalog.validate(["name": "x", "add_sites": "instagram.com"], for: create).isEmpty)
    }

    func testInvalidArgumentsNeverRun() {
        let (t, lists) = toolbox()
        let r = t.call("create_block_list", ["name": "x", "sites": "not-an-array"])
        XCTAssertTrue(r.isError)
        XCTAssertTrue(lists().isEmpty)
    }

    // MARK: Lock safety

    func testLockedListOnlyGetsStricter() {
        let now = Date()
        let b = lockedList(now: now)
        let (t, lists) = toolbox(blocks: [b], now: now)
        // Adding is fine.
        let add = t.call("update_block_list", ["list": "Work", "add_sites": ["tiktok.com"]])
        XCTAssertFalse(add.isError, add.text)
        XCTAssertTrue(lists()[0].sites.contains("tiktok.com"))
        // Removing a site, adding an exception, dropping the lock or a shorter timer: refused, nothing saved.
        for args: JSONValue in [["list": "Work", "remove_sites": ["instagram.com"]],
                                ["list": "Work", "add_exceptions": ["youtube.com/watch"]],
                                ["list": "Work", "lock": ["kind": "none"]],
                                ["list": "Work", "lock": ["kind": "timer", "minutes": 5]],
                                ["list": "Work", "schedule": ["mode": "weekly", "slots": [["start": "09:00", "end": "10:00"]]]],
                                ["list": "Work", "break": ["kind": "allowance", "allowance_minutes": 60]]] {
            let before = lists()
            let r = t.call("update_block_list", args)
            XCTAssertTrue(r.isError, args.text())
            XCTAssertEqual(lists(), before, args.text())
        }
        // Switching it off: refused. On: fine.
        XCTAssertTrue(t.call("set_block_enabled", ["list": "Work", "enabled": false]).isError)
        XCTAssertTrue(lists()[0].enabled)
    }

    func testRandomTextLockCannotBeSwitchedOffByTool() {
        var b = lockedList()
        b.lock = BlockLock(); b.lock.kind = .randomText
        let (t, lists) = toolbox(blocks: [b])
        XCTAssertTrue(t.call("set_block_enabled", ["list": "Work", "enabled": false]).isError)
        XCTAssertTrue(t.call("update_block_list", ["list": "Work", "remove_sites": ["youtube.com"]]).isError)
        XCTAssertTrue(lists()[0].enabled)
    }

    func testUnlockedListCanChangeFreely() {
        var b = lockedList(); b.lock = BlockLock()
        let (t, lists) = toolbox(blocks: [b])
        XCTAssertFalse(t.call("update_block_list", ["list": "Work", "remove_sites": ["instagram.com"]]).isError)
        XCTAssertEqual(lists()[0].sites, ["youtube.com"])
        XCTAssertFalse(t.call("set_block_enabled", ["list": "Work", "enabled": false]).isError)
        XCTAssertFalse(lists()[0].enabled)
    }

    func testCreateBlockListWithScheduleAndLock() {
        let now = Date()
        let (t, lists) = toolbox(now: now)
        let r = t.call("create_block_list", ["name": "الدراسة", "sites": ["https://www.Instagram.com/reels/", "tiktok.com"],
                                             "exceptions": ["instagram.com/natgeo"], "apps": ["com.apple.Music"],
                                             "schedule": ["slots": [["days": ["sun", "mon"], "start": "09:00", "end": "12:30"]]],
                                             "lock": ["kind": "timer", "minutes": 60], "enabled": true])
        XCTAssertFalse(r.isError, r.text)
        let b = lists()[0]
        XCTAssertEqual(b.sites, ["instagram.com/reels", "tiktok.com"])
        XCTAssertEqual(b.apps.map(\.bundleID), ["com.apple.Music"])
        XCTAssertEqual(b.schedule.mode, .weekly)
        XCTAssertEqual(b.schedule.slots, [WeeklySlot(weekday: 1, start: 540, end: 750), WeeklySlot(weekday: 2, start: 540, end: 750)])
        XCTAssertEqual(b.lock.kind, .timer)
        XCTAssertEqual(b.lock.until!.timeIntervalSince(now), 3600, accuracy: 1)
        XCTAssertTrue(b.enabled)
        XCTAssertTrue(t.call("create_block_list", ["name": "الدراسة"]).isError)   // duplicate name
        XCTAssertTrue(t.call("create_block_list", ["name": "x", "sites": ["not a site"]]).isError)
    }

    func testLockingNeedsConfirmation() {
        let (t, _) = toolbox(blocks: [lockedList()])
        XCTAssertTrue(t.needsConfirmation("create_block_list", ["name": "a", "lock": ["kind": "timer"]]))
        XCTAssertFalse(t.needsConfirmation("create_block_list", ["name": "a", "sites": ["x.com"]]))
        XCTAssertTrue(t.needsConfirmation("set_block_enabled", ["list": "Work", "enabled": true]))
        XCTAssertTrue(t.needsConfirmation("set_block_enabled", ["list": "Work", "enabled": false]))
        XCTAssertFalse(t.needsConfirmation("add_task", ["title": "a"]))
    }

    // MARK: Tasks, sessions, read-only mode

    func testTasks() {
        let (t, _) = toolbox()
        XCTAssertFalse(t.call("add_task", ["title": "Weekly report", "due": "2026-12-20", "project": "Work", "notes": "intro first"]).isError)
        let list = t.call("list_tasks", [:])
        XCTAssertEqual(list.value["count"]?.int, 1)
        XCTAssertEqual(list.value["tasks"]?.array?.first?["due"]?.string, "2026-12-20")
        XCTAssertFalse(t.call("complete_task", ["task": "weekly report"]).isError)
        XCTAssertEqual(t.tasks.tasks.first?.status, .done)
        XCTAssertNotNil(t.tasks.tasks.first?.completedAt)
        XCTAssertTrue(t.call("complete_task", ["task": "nothing like this"]).isError)
    }

    func testFocusSessionLifecycle() {
        var b = BlockList.new("الدراسة"); b.sites = ["x.com"]
        let (t, _) = toolbox(blocks: [b])
        XCTAssertFalse(t.call("start_focus_session", ["title": "مذاكرة", "minutes": 50, "block_list": "الدراسة"]).isError)
        XCTAssertEqual(t.focus.running?.presetID, b.id)
        XCTAssertFalse(t.call("pause_focus_session", [:]).isError)
        XCTAssertTrue(t.focus.running?.isPaused ?? false)
        XCTAssertFalse(t.call("resume_focus_session", [:]).isError)
        XCTAssertTrue(t.needsConfirmation("finish_focus_session", [:]))
        XCTAssertFalse(t.call("finish_focus_session", [:]).isError)
        XCTAssertNil(t.focus.running)
        XCTAssertTrue(t.call("start_focus_session", ["title": "x", "minutes": 5, "block_list": "missing"]).isError)
    }

    func testReadOnlyToolboxRefusesActions() {
        let t = WaqtToolbox.files(folder: folder)
        XCTAssertTrue(t.call("add_task", ["title": "x"]).isError)
        XCTAssertFalse(t.call("list_tasks", [:]).isError)
        XCTAssertFalse(t.call("list_block_lists", [:]).isError)
        XCTAssertTrue(t.tasks.tasks.isEmpty)
    }

    // MARK: Feature audit

    func testAuditListsUnusedWithHowTo() {
        let none = FeatureAudit.run(AuditFacts())
        XCTAssertEqual(none.filter(\.used).count, 0)
        XCTAssertTrue(none.allSatisfy { !$0.howAr.isEmpty && !$0.howEn.isEmpty })
        var f = AuditFacts()
        f.prayerSourceSet = true; f.prayerDaysLeft = 10
        f.blockLists = 2; f.focusSessionsThisWeek = 3; f.tasks = 5; f.extensionConnected = true
        let items = Dictionary(uniqueKeysWithValues: FeatureAudit.run(f).map { ($0.id, $0.used) })
        XCTAssertEqual(items["prayer_source"], true)
        XCTAssertEqual(items["block_lists"], true)
        XCTAssertEqual(items["focus_sessions"], true)
        XCTAssertEqual(items["extension"], true)
        XCTAssertEqual(items["blocking_service"], false)
        XCTAssertEqual(items["iphone_sync"], false)
        // Prayer source set but the times ran out counts as not set up.
        f.prayerDaysLeft = 0
        XCTAssertEqual(FeatureAudit.run(f).first { $0.id == "prayer_source" }?.used, false)
        let r = FeatureAudit.result(f)
        XCTAssertEqual(r["total"]?.int, FeatureAudit.run(f).count)
        XCTAssertEqual((r["unused"]?.array?.count ?? 0) + (r["used_count"]?.int ?? 0), r["total"]?.int)
    }

    // MARK: Guide, bridge, Claude Desktop config

    func testGuideSearch() {
        XCTAssertEqual(AppGuide.search("كيف أحظر الريلز في إنستغرام؟").first.map { ["block_sites", "blocks", "extension"].contains($0.id) }, true)
        XCTAssertEqual(AppGuide.search("كيف أبدأ جلسة تركيز؟").first?.id, "sessions")
        XCTAssertEqual(AppGuide.search("iPhone sync").first?.id, "iphone")
        XCTAssertTrue(AppGuide.markdown().contains("Where:"))
    }

    func testBridgeRefusesStrangers() {
        let ok = ["host": "127.0.0.1:5000", "authorization": "Bearer abc"]
        XCTAssertNil(AssistantBridge.refusal(method: "POST", path: "/v1/call", headers: ok, token: "abc", port: 5000))
        XCTAssertEqual(AssistantBridge.refusal(method: "POST", path: "/v1/call", headers: ["host": "127.0.0.1:5000", "authorization": "Bearer abd"], token: "abc", port: 5000), 401)
        XCTAssertEqual(AssistantBridge.refusal(method: "POST", path: "/v1/call", headers: ["host": "127.0.0.1:5000"], token: "abc", port: 5000), 401)
        XCTAssertEqual(AssistantBridge.refusal(method: "POST", path: "/v1/call", headers: ["host": "evil.com:5000", "authorization": "Bearer abc"], token: "abc", port: 5000), 403)
        XCTAssertEqual(AssistantBridge.refusal(method: "POST", path: "/v1/call", headers: ok.merging(["origin": "https://evil.com"]) { a, _ in a }, token: "abc", port: 5000), 403)
        XCTAssertEqual(AssistantBridge.refusal(method: "GET", path: "/v1/call", headers: ok, token: "abc", port: 5000), 404)
    }

    func testClaudeDesktopConfigMerge() throws {
        let existing = Data(#"{"mcpServers":{"other":{"command":"x"}},"theme":"dark"}"#.utf8)
        let out = try JSONSerialization.jsonObject(with: ClaudeConnect.merged(existing, path: "/Applications/Waqti.app/Contents/MacOS/Waqt")) as! [String: Any]
        let servers = out["mcpServers"] as! [String: Any]
        XCTAssertNotNil(servers["other"])
        XCTAssertEqual((servers["waqti"] as! [String: Any])["args"] as? [String], ["--mcp"])
        XCTAssertEqual(out["theme"] as? String, "dark")
        XCTAssertNoThrow(try ClaudeConnect.merged(nil, path: "/x"))
        XCTAssertThrowsError(try ClaudeConnect.merged(Data("{oops".utf8), path: "/x"))
    }

    func testKeysFileIsPrivate() throws {
        let url = folder.appendingPathComponent("keys.json")
        var k = AssistantKeys(); k.set(.claude, "  sk-test  ")
        k.save(to: url)
        XCTAssertEqual(AssistantKeys.load(from: url).key(.claude), "sk-test")
        let perms = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        XCTAssertEqual(perms, 0o600)
    }

    // MARK: Provider streams

    func testClaudeStreamWithToolUse() throws {
        var p = StreamParser(provider: .claude)
        var text = ""
        for l in [#"event: content_block_start"#,
                  #"data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}"#,
                  #"data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"حسنًا"}}"#,
                  #"data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"tu_1","name":"add_task","input":{}}}"#,
                  #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"title\":"}}"#,
                  #"data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"مذاكرة\"}"}}"#,
                  #"data: {"type":"content_block_stop","index":1}"#] {
            text += try p.feed(l).joined()
        }
        let calls = p.finish()
        XCTAssertEqual(text, "حسنًا")
        XCTAssertEqual(calls, [ToolCall(id: "tu_1", name: "add_task", args: ["title": "مذاكرة"])])
        var e = StreamParser(provider: .claude)
        XCTAssertThrowsError(try e.feed(#"data: {"type":"error","error":{"type":"overloaded_error","message":"Overloaded"}}"#))
    }

    func testOpenAIAndOllamaStreams() throws {
        var o = StreamParser(provider: .openai)
        _ = try o.feed(#"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"c1","function":{"name":"report","arguments":"{\"per"}}]}}]}"#)
        _ = try o.feed(#"data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"iod\":\"week\"}"}}]}}]}"#)
        _ = try o.feed("data: [DONE]")
        XCTAssertEqual(o.finish(), [ToolCall(id: "c1", name: "report", args: ["period": "week"])])
        var l = StreamParser(provider: .ollama)
        XCTAssertEqual(try l.feed(#"{"message":{"role":"assistant","content":"مرحبًا"},"done":false}"#), ["مرحبًا"])
        _ = try l.feed(#"{"message":{"role":"assistant","content":"","tool_calls":[{"function":{"name":"get_focus_status","arguments":{}}}]},"done":true}"#)
        XCTAssertEqual(l.finish().map(\.name), ["get_focus_status"])
    }

    func testProviderMessageFormats() {
        let call = ToolCall(id: "t1", name: "add_task", args: ["title": "x"], extra: ["thoughtSignature": "sig"])
        let ms = [ChatMessage(role: .user, parts: [.text("hi")]),
                  ChatMessage(role: .assistant, parts: [.text("ok"), .toolCall(call)]),
                  ChatMessage(role: .user, parts: [.toolResult(id: "t1", name: "add_task", content: #"{"ok":true}"#, isError: false)])]
        let a = AIClient.anthropicMessages(ms)
        XCTAssertEqual(a[2]["content"]?.array?.first?["tool_use_id"]?.string, "t1")
        let o = AIClient.openAIMessages(ms)
        XCTAssertEqual(o[1]["tool_calls"]?.array?.first?["function"]?["arguments"]?.string, #"{"title":"x"}"#)
        XCTAssertEqual(o[2]["role"]?.string, "tool")
        let g = AIClient.geminiContents(ms)
        XCTAssertEqual(g[1]["role"]?.string, "model")
        XCTAssertEqual(g[1]["parts"]?.array?[1]["thoughtSignature"]?.string, "sig")
        XCTAssertNil(AIClient.geminiDeclaration(ToolCatalog.spec("get_focus_status")!)["parameters"])
        XCTAssertThrowsError(try AIClient.request(provider: .claude, model: "m", key: nil, system: "", messages: ms, tools: []))
    }

    func testRetiredModelReplacement() {
        let gemini = ["gemini-2.0-flash-001", "gemini-3.5-flash", "gemini-3.5-flash-lite", "gemini-3.5-pro", "gemini-flash-latest",
                      "gemini-3.5-flash-preview-tts", "text-embedding-004", "gemma-3-27b-it"]
        XCTAssertEqual(AIClient.replacement(for: "gemini-2.5-flash", provider: .gemini, in: gemini), "gemini-flash-latest")
        XCTAssertEqual(AIClient.replacement(for: "gemini-2.5-flash", provider: .gemini, in: gemini.filter { !$0.contains("latest") }), "gemini-3.5-flash")
        XCTAssertEqual(AIClient.replacement(for: "gemini-2.5-flash-lite", provider: .gemini, in: gemini), "gemini-3.5-flash-lite")
        XCTAssertEqual(AIClient.replacement(for: "gemini-2.5-pro", provider: .gemini, in: gemini), "gemini-3.5-pro")
        let openai = ["gpt-4o", "gpt-4o-2024-08-06", "gpt-5", "gpt-5.5", "gpt-5.5-mini", "gpt-realtime", "dall-e-3", "whisper-1"]
        XCTAssertEqual(AIClient.replacement(for: "gpt-5", provider: .openai, in: openai), "gpt-5.5")
        XCTAssertEqual(AIClient.replacement(for: "gpt-5-mini", provider: .openai, in: openai), "gpt-5.5-mini")
        let claude = ["claude-sonnet-4-5-20250929", "claude-sonnet-5-5", "claude-haiku-5-5", "claude-opus-5-5"]
        XCTAssertEqual(AIClient.replacement(for: "claude-sonnet-4", provider: .claude, in: claude), "claude-sonnet-5-5")
        XCTAssertNil(AIClient.replacement(for: "x", provider: .gemini, in: []))
        XCTAssertTrue(AIClient.modelGone(400, #"{"error":{"message":"This model models/gemini-2.5-flash is no longer available to new users."}}"#))
        XCTAssertFalse(AIClient.modelGone(400, #"{"error":{"message":"Invalid JSON"}}"#))
    }

    func testChatMarkdownBlocks() {
        let b = ChatMarkdown.blocks("### عنوان\nسطر أول\nسطر ثان\n\n* نقطة\n  - فرعية\n1. Brave: 4 ساعات\n---\n> نصيحة\n| أ | ب |\n|---|---|\n| 1 | 2 |\n```\ncode\n```")
        XCTAssertEqual(b, [.heading(3, "عنوان"), .paragraph("سطر أول\nسطر ثان"), .bullet(0, "نقطة"), .bullet(1, "فرعية"),
                           .numbered(0, "1.", "Brave: 4 ساعات"), .rule, .quote("نصيحة"), .table([["أ", "ب"], ["1", "2"]]), .code("code")])
        XCTAssertTrue(String(ChatMarkdown.inline("Brave: 4 ساعات").characters).hasPrefix("\u{200F}"))
        XCTAssertFalse(String(ChatMarkdown.inline("Brave only").characters).hasPrefix("\u{200F}"))
        XCTAssertEqual(AssistantStore.toolStatus("report"), String(localized: "جاري قراءة تقريرك…"))
    }

    func testShortLink() {
        XCTAssertEqual(shortLink("https://www.youtube.com/"), "youtube.com")
        let s = shortLink("https://app.notion.com/p/02-d783448bb20d82b584bf81f3feacaf2atab")
        XCTAssertLessThanOrEqual(s.count, 34)
        XCTAssertTrue(s.hasPrefix("app.notion.com/") && s.contains("…") && s.hasSuffix("atab"))
    }

    func testBusyProvider() {
        XCTAssertTrue(AIClient.isBusy(503)); XCTAssertTrue(AIClient.isBusy(529)); XCTAssertFalse(AIClient.isBusy(429))
        XCTAssertEqual(AIClient.lighterModel(for: "gemini-flash-latest", provider: .gemini), "gemini-flash-lite-latest")
        XCTAssertNil(AIClient.lighterModel(for: "gemini-flash-lite-latest", provider: .gemini))
        XCTAssertNil(AIClient.lighterModel(for: "qwen3", provider: .ollama))
    }

    func testChipLabel() {
        XCTAssertEqual(chipLabel("Xcode"), "Xcode")
        let c = chipLabel("https://app.notion.com/p/02-d783448bb20d82b584bf81f3feacaf2atab(4) 02 | Notion")
        XCTAssertTrue(c.hasPrefix("app.notion.com/") && c.count <= 34, c)
    }
}
