using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using Waqti.Core;
using Waqti.Core.Assistant;
using Waqti.Core.Blocking;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Waqti.Core.Tasks;
using Xunit;

namespace Waqti.Tests;

public class AssistantTests : IDisposable
{
    private readonly string _dir = Path.Combine(Path.GetTempPath(), "waqti-assistant-" + Guid.NewGuid().ToString("N"));

    public AssistantTests()
    {
        L.Load("ar");
        Directory.CreateDirectory(_dir);
    }

    public void Dispose() { try { Directory.Delete(_dir, true); } catch { } }

    private (WaqtToolbox tools, BlockEngine engine) Live()
    {
        var settings = Settings.Load(_dir);
        var engine = new BlockEngine(settings, _dir);
        var t = new WaqtToolbox(true, new TaskStore(_dir), new FocusStore(_dir), new PrayerStore(_dir), new PrayerLogStore(_dir), settings, _dir)
        {
            Engine = engine,
            GetBlocks = () => engine.Blocks,
            SetBlocks = list => { engine.Blocks.Clear(); engine.Blocks.AddRange(list); engine.Save(); return engine.LastRefusal; },
            LockState = b => engine.EditCheck(b),
        };
        return (t, engine);
    }

    private static JsonNode Args(string json) => JsonNode.Parse(json)!;

    // MARK: Catalog

    [Fact]
    public void CatalogHasTheMacTools()
    {
        var names = ToolCatalog.All.Select(t => t.Name).ToList();
        Assert.Equal(20, names.Count);
        foreach (var n in new[] { "list_tasks", "get_task", "add_task", "complete_task", "list_block_lists", "list_block_templates", "create_block_list",
                     "update_block_list", "set_block_enabled", "get_focus_status", "start_focus_session", "pause_focus_session", "resume_focus_session",
                     "finish_focus_session", "prayer_times_today", "mark_prayer", "report", "calendar_events_today", "app_guide", "feature_usage_audit" })
            Assert.Contains(n, names);
        Assert.Equal(ToolEffect.Destructive, ToolCatalog.Spec("finish_focus_session")!.Effect);
        Assert.False(ToolCatalog.Spec("get_focus_status")!.Offline);
        Assert.True(ToolCatalog.Spec("list_tasks")!.Offline);
    }

    [Fact]
    public void ValidationChecksTypesEnumsRangesAndRequired()
    {
        var spec = ToolCatalog.Spec("start_focus_session")!;
        Assert.Empty(ToolCatalog.Validate(Args("""{"title":"كتابة","minutes":50}"""), spec));
        var p = ToolCatalog.Validate(Args("""{"minutes":0,"extra":1}"""), spec);
        Assert.Contains(p, x => x.Contains("title is required"));
        Assert.Contains(p, x => x.Contains("≥ 1"));
        Assert.Contains(p, x => x.Contains("extra is not a known argument"));
        Assert.Contains(ToolCatalog.Validate(Args("""{"prayer":"noon","status":"on_time"}"""), ToolCatalog.Spec("mark_prayer")!), x => x.Contains("must be one of"));
        Assert.Contains(ToolCatalog.Validate(Args("""{"list":"x","enabled":"yes"}"""), ToolCatalog.Spec("set_block_enabled")!), x => x.Contains("true or false"));
        Assert.Contains(ToolCatalog.Validate(Args("""{"list":"x","lock":{"minutes":5}}"""), ToolCatalog.Spec("update_block_list")!), x => x.Contains("lock.kind is required"));
    }

    // MARK: MCP

    private static McpServer.Handler Handler(Func<string, JsonNode?, ToolResult>? call = null) =>
        new("1.0.0", call ?? ((n, a) => new ToolResult { Value = J.Obj(("ok", n)), Summary = "ok" }));

    [Fact]
    public void McpInitializeAndToolsList()
    {
        var h = Handler();
        var init = JsonNode.Parse(h.HandleLine("""{"jsonrpc":"2.0","id":1,"method":"initialize","params":{"protocolVersion":"2024-11-05"}}""")!)!;
        Assert.Equal("2024-11-05", init["result"]!["protocolVersion"]!.GetValue<string>());
        Assert.Equal("waqti", init["result"]!["serverInfo"]!["name"]!.GetValue<string>());
        var unknown = JsonNode.Parse(h.HandleLine("""{"jsonrpc":"2.0","id":2,"method":"initialize","params":{"protocolVersion":"1999-01-01"}}""")!)!;
        Assert.Equal(McpServer.LatestVersion, unknown["result"]!["protocolVersion"]!.GetValue<string>());
        var list = JsonNode.Parse(h.HandleLine("""{"jsonrpc":"2.0","id":3,"method":"tools/list"}""")!)!;
        Assert.Equal(20, list["result"]!["tools"]!.AsArray().Count);
        Assert.Null(h.HandleLine("""{"jsonrpc":"2.0","method":"notifications/initialized"}"""));
        var res = JsonNode.Parse(h.HandleLine("""{"jsonrpc":"2.0","id":4,"method":"resources/read","params":{"uri":"waqti://guide"}}""")!)!;
        Assert.Contains("دليل وقتي", res["result"]!["contents"]![0]!["text"]!.GetValue<string>());
    }

    [Fact]
    public void McpErrors()
    {
        var h = Handler();
        Assert.Equal(-32700, JsonNode.Parse(h.HandleLine("{not json")!)!["error"]!["code"]!.GetValue<int>());
        Assert.Equal(-32601, JsonNode.Parse(h.HandleLine("""{"jsonrpc":"2.0","id":1,"method":"nope"}""")!)!["error"]!["code"]!.GetValue<int>());
        Assert.Equal(-32602, JsonNode.Parse(h.HandleLine("""{"jsonrpc":"2.0","id":2,"method":"tools/call","params":{"name":"rm_rf"}}""")!)!["error"]!["code"]!.GetValue<int>());
        Assert.Equal(-32602, JsonNode.Parse(h.HandleLine("""{"jsonrpc":"2.0","id":3,"method":"tools/call","params":{}}""")!)!["error"]!["code"]!.GetValue<int>());
        Assert.Equal(-32600, JsonNode.Parse(h.HandleLine("""{"id":4,"method":"ping"}""")!)!["error"]!["code"]!.GetValue<int>());
        var failing = Handler((_, _) => ToolResult.Error("nope"));
        var r = JsonNode.Parse(failing.HandleLine("""{"jsonrpc":"2.0","id":5,"method":"tools/call","params":{"name":"list_tasks","arguments":{}}}""")!)!;
        Assert.True(r["result"]!["isError"]!.GetValue<bool>());
    }

    [Fact]
    public void BridgeRefusals()
    {
        var ok = new Dictionary<string, string> { ["host"] = "127.0.0.1:5000", ["authorization"] = "Bearer abc" };
        Assert.Null(AssistantBridge.Refusal("POST", "/v1/call", ok, "abc", 5000));
        Assert.Equal(401, AssistantBridge.Refusal("POST", "/v1/call", new Dictionary<string, string>(ok) { ["authorization"] = "Bearer abd" }, "abc", 5000));
        Assert.Equal(403, AssistantBridge.Refusal("POST", "/v1/call", new Dictionary<string, string>(ok) { ["host"] = "evil.com" }, "abc", 5000));
        Assert.Equal(403, AssistantBridge.Refusal("POST", "/v1/call", new Dictionary<string, string>(ok) { ["origin"] = "https://evil.com" }, "abc", 5000));
        Assert.Equal(404, AssistantBridge.Refusal("GET", "/v1/call", ok, "abc", 5000));
        var raw = System.Text.Encoding.UTF8.GetBytes("POST /v1/call HTTP/1.1\r\nHost: 127.0.0.1:1\r\nContent-Length: 2\r\n\r\n{}");
        var req = HttpLite.TryParse(raw)!;
        Assert.Equal("{}", req.Body);
        Assert.Equal("127.0.0.1:1", req.Headers["host"]);
        Assert.Null(HttpLite.TryParse(raw[..^1]));
    }

    [Fact]
    public void BridgeRoundTripOnLoopback()
    {
        using var bridge = new AssistantBridge((name, args) =>
            System.Threading.Tasks.Task.FromResult(new ToolResult { Value = J.Obj(("tool", name)), Summary = "s" }), _dir);
        bridge.Start();
        Assert.True(bridge.Port > 0);
        var info = BridgeClient.ReadInfo(_dir)!;
        Assert.Equal(bridge.Port, info.Port);
        Assert.Equal(64, info.Token.Length);
        var r = BridgeClient.Call("list_tasks", new JsonObject(), _dir);
        Assert.NotNull(r);
        Assert.Equal("list_tasks", r!.Value!["tool"]!.GetValue<string>());
        bridge.Dispose();
        Assert.Null(BridgeClient.ReadInfo(_dir));
    }

    // MARK: Lock safety

    [Fact]
    public void LockedListOnlyGetsStricter()
    {
        var (t, engine) = Live();
        var b = BlockList.New("الدراسة");
        b.Sites = new() { "instagram.com", "tiktok.com" };
        engine.Blocks.Add(b);
        engine.Save();
        Assert.False(t.Call("set_block_enabled", Args("""{"list":"الدراسة","enabled":true}""")).IsError);
        var lockR = t.Call("update_block_list", Args("""{"list":"الدراسة","lock":{"kind":"timer","minutes":120}}"""));
        Assert.False(lockR.IsError, lockR.Text);
        Assert.NotEqual(LockState.Free, engine.EditCheck(engine.Blocks[0]).State);

        var remove = t.Call("update_block_list", Args("""{"list":"الدراسة","remove_sites":["tiktok.com"]}"""));
        Assert.True(remove.IsError);
        Assert.Contains("tiktok.com", engine.Blocks[0].Sites);
        var shorter = t.Call("update_block_list", Args("""{"list":"الدراسة","lock":{"kind":"timer","minutes":5}}"""));
        Assert.True(shorter.IsError);
        var off = t.Call("set_block_enabled", Args("""{"list":"الدراسة","enabled":false}"""));
        Assert.True(off.IsError);
        Assert.True(engine.Blocks[0].Enabled);
        var add = t.Call("update_block_list", Args("""{"list":"الدراسة","add_sites":["x.com"]}"""));
        Assert.False(add.IsError, add.Text);
        Assert.Contains("x.com", engine.Blocks[0].Sites);
        Assert.True(t.NeedsConfirmation("update_block_list", Args("""{"list":"الدراسة","lock":{"kind":"delay"}}""")));
        Assert.True(t.NeedsConfirmation("set_block_enabled", Args("""{"list":"الدراسة","enabled":false}""")));
    }

    [Fact]
    public void ReadOnlyToolboxRefusesActions()
    {
        var files = WaqtToolbox.Files(_dir);
        var r = files.Call("add_task", Args("""{"title":"x"}"""));
        Assert.True(r.IsError);
        Assert.Contains("not open", r.Text);
        Assert.False(files.Call("list_tasks", new JsonObject()).IsError);
    }

    [Fact]
    public void TasksAndSessions()
    {
        var (t, _) = Live();
        var added = t.Call("add_task", Args("""{"title":"مراجعة الفصل","due":"2030-01-02","project":"دراسة"}"""));
        Assert.False(added.IsError, added.Text);
        Assert.Equal("2030-01-02", added.Value!["added"]!["due"]!.GetValue<string>());
        Assert.False(t.Call("complete_task", Args("""{"task":"مراجعة الفصل"}""")).IsError);
        Assert.Equal(TaskItemStatus.Done, t.Tasks.Tasks.Single().Status);
        Assert.False(t.Call("start_focus_session", Args("""{"title":"كتابة","minutes":30,"block_list":"none"}""")).IsError);
        Assert.True(t.Call("pause_focus_session", new JsonObject()).Value!["paused"]!["paused"]!.GetValue<bool>());
        Assert.False(t.Call("resume_focus_session", new JsonObject()).IsError);
        Assert.False(t.Call("finish_focus_session", new JsonObject()).IsError);
        Assert.Null(t.Focus.Running);
    }

    [Fact]
    public void BlockEditsParsing()
    {
        Assert.Equal(1290, BlockEdits.Minutes("21:30"));
        Assert.Equal(1440, BlockEdits.Minutes("24:00", allow24: true));
        Assert.Null(BlockEdits.Minutes("24:00"));
        Assert.Equal("random_text", BlockEdits.LockName(LockKind.RandomText));
        Assert.Equal("other_password", BlockEdits.LockName(LockKind.OtherPassword));
        var s = BlockEdits.Schedule((JsonObject)Args("""{"slots":[{"days":["sun","mon"],"start":"09:00","end":"10:30"}]}"""), new BlockSchedule());
        Assert.Equal(ScheduleMode.Weekly, s.Mode);
        Assert.Equal(2, s.Slots.Count);
        Assert.Equal(9 * 60, s.Slots[0].Start);
        Assert.Throws<BlockEdits.Refused>(() => BlockEdits.Apply(Args("""{"sites":["not a site"]}"""), BlockList.New("x"), DateTime.Now));
        Assert.Throws<BlockEdits.Refused>(() => BlockEdits.Apply(Args("""{"apps":["Telegram"]}"""), BlockList.New("x"), DateTime.Now));
        Assert.Equal("telegram.exe", BlockEdits.Apply(Args("""{"apps":["Telegram.exe"]}"""), BlockList.New("x"), DateTime.Now).Apps[0].BundleId);
    }

    // MARK: Audit and guide

    [Fact]
    public void AuditListsUnusedFeatures()
    {
        var none = FeatureAudit.Result(new AuditFacts());
        Assert.Equal(0, none["used_count"]!.GetValue<int>());
        var some = FeatureAudit.Result(new AuditFacts { TrackingOn = true, BlockLists = 2, Tasks = 3 });
        Assert.Equal(3, some["used_count"]!.GetValue<int>());
        Assert.DoesNotContain(some["unused"]!.AsArray(), x => x!["id"]!.GetValue<string>() == "tracking");
        var (t, _) = Live();
        Assert.False(t.Call("feature_usage_audit", new JsonObject()).IsError);
    }

    [Fact]
    public void GuideFindsBlocking()
    {
        var hits = AppGuide.Search("كيف أحظر الريلز؟");
        Assert.Contains(hits, h => h.Id is "block_sites" or "blocks" or "extension");
        Assert.DoesNotContain("~/Library", AppGuide.Markdown());
    }

    // MARK: Provider streams

    [Fact]
    public void ClaudeStream()
    {
        var p = new StreamParser(AIProvider.Claude);
        var text = new List<string>();
        foreach (var l in new[]
        {
            "event: content_block_start",
            """data: {"type":"content_block_start","index":0,"content_block":{"type":"text","text":""}}""",
            """data: {"type":"content_block_delta","index":0,"delta":{"type":"text_delta","text":"مرحبًا"}}""",
            """data: {"type":"content_block_stop","index":0}""",
            """data: {"type":"content_block_start","index":1,"content_block":{"type":"tool_use","id":"toolu_1","name":"list_tasks","input":{}}}""",
            """data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"{\"status\":"}}""",
            """data: {"type":"content_block_delta","index":1,"delta":{"type":"input_json_delta","partial_json":"\"open\"}"}}""",
            """data: {"type":"content_block_stop","index":1}""",
        }) text.AddRange(p.Feed(l));
        var calls = p.Finish();
        Assert.Equal("مرحبًا", string.Concat(text));
        Assert.Single(calls);
        Assert.Equal("toolu_1", calls[0].Id);
        Assert.Equal("open", calls[0].Args!["status"]!.GetValue<string>());
        Assert.Throws<AIError>(() => new StreamParser(AIProvider.Claude).Feed("""data: {"type":"error","error":{"message":"overloaded"}}"""));
    }

    [Fact]
    public void OpenAIStream()
    {
        var p = new StreamParser(AIProvider.OpenAI);
        var text = new List<string>();
        foreach (var l in new[]
        {
            """data: {"choices":[{"delta":{"content":"Hi"}}]}""",
            """data: {"choices":[{"delta":{"tool_calls":[{"index":0,"id":"call_a","function":{"name":"report","arguments":""}}]}}]}""",
            """data: {"choices":[{"delta":{"tool_calls":[{"index":0,"function":{"arguments":"{\"period\":\"week\"}"}}]}}]}""",
            "data: [DONE]",
        }) text.AddRange(p.Feed(l));
        var calls = p.Finish();
        Assert.Equal("Hi", string.Concat(text));
        Assert.Equal("report", calls.Single().Name);
        Assert.Equal("week", calls[0].Args!["period"]!.GetValue<string>());
    }

    [Fact]
    public void GeminiStreamKeepsThoughtSignature()
    {
        var p = new StreamParser(AIProvider.Gemini);
        var t = p.Feed("""data: {"candidates":[{"content":{"parts":[{"text":"plan","thought":true},{"text":"Done"},{"functionCall":{"name":"get_focus_status","args":{}},"thoughtSignature":"sig123"}]}}]}""");
        Assert.Equal(new[] { "Done" }, t);
        var calls = p.Finish();
        Assert.Equal("sig123", calls.Single().Extra!["thoughtSignature"]!.GetValue<string>());
        var contents = AIClient.GeminiContents(new[] { new ChatMessage(ChatRole.Assistant, new() { new ChatPart.Call(calls[0]) }) }).ToList();
        Assert.Equal("sig123", contents[0]!["parts"]![0]!["thoughtSignature"]!.GetValue<string>());
        Assert.False(AIClient.GeminiDeclaration(ToolCatalog.Spec("get_focus_status")!).ContainsKey("parameters"));
    }

    [Fact]
    public void OllamaStream()
    {
        var p = new StreamParser(AIProvider.Ollama);
        var t = p.Feed("""{"message":{"role":"assistant","content":"OK","tool_calls":[{"function":{"name":"list_tasks","arguments":{"limit":5}}}]},"done":false}""");
        Assert.Equal(new[] { "OK" }, t);
        Assert.Equal(5, p.Finish().Single().Args!["limit"]!.GetValue<int>());
    }

    [Fact]
    public void RequestsNeedAKeyExceptOllama()
    {
        var msgs = new[] { new ChatMessage(ChatRole.User, new() { new ChatPart.Text("hi") }) };
        Assert.Throws<AIError>(() => AIClient.Request(AIProvider.Claude, "m", null, "sys", msgs, ToolCatalog.All));
        var r = AIClient.Request(AIProvider.Ollama, "qwen3", null, "sys", msgs, ToolCatalog.All);
        Assert.StartsWith("http://127.0.0.1:11434/", r.Url);
        var c = AIClient.Request(AIProvider.Claude, "claude-sonnet-5-5", "k", "sys", msgs, ToolCatalog.All);
        Assert.Equal("k", c.Headers["x-api-key"]);
        Assert.Equal(20, c.Body["tools"]!.AsArray().Count);
    }

    // MARK: Claude Desktop

    [Fact]
    public void ClaudeDesktopConfigMerge()
    {
        var merged = JsonNode.Parse(ClaudeConnect.Merged("""{"theme":"dark","mcpServers":{"other":{"command":"x"}}}""", @"C:\Apps\Waqti.exe"))!;
        Assert.Equal("dark", merged["theme"]!.GetValue<string>());
        Assert.NotNull(merged["mcpServers"]!["other"]);
        Assert.Equal(@"C:\Apps\Waqti.exe", merged["mcpServers"]!["waqti"]!["command"]!.GetValue<string>());
        Assert.Equal("--mcp", merged["mcpServers"]!["waqti"]!["args"]![0]!.GetValue<string>());
        Assert.NotNull(JsonNode.Parse(ClaudeConnect.Merged(null, "w.exe"))!["mcpServers"]!["waqti"]);
        Assert.Throws<ClaudeConnect.Failure>(() => ClaudeConnect.Merged("{ broken", "w.exe"));
        Assert.Throws<ClaudeConnect.Failure>(() => ClaudeConnect.Merged("[1,2]", "w.exe"));

        var path = Path.Combine(_dir, "Claude", "claude_desktop_config.json");
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        File.WriteAllText(path, """{"keep":1}""");
        ClaudeConnect.LinkDesktop("w.exe", path);
        Assert.True(File.Exists(path + ".waqti-backup"));
        Assert.True(ClaudeConnect.DesktopLinked(path));
        File.WriteAllText(path, "{ broken");
        Assert.Throws<ClaudeConnect.Failure>(() => ClaudeConnect.LinkDesktop("w.exe", path));
        Assert.Equal("{ broken", File.ReadAllText(path));
    }

    [Fact]
    public void RetiredModelReplacement()
    {
        var gemini = new[] { "gemini-2.0-flash-001", "gemini-3.5-flash", "gemini-3.5-flash-lite", "gemini-3.5-pro", "gemini-flash-latest",
                             "gemini-3.5-flash-preview-tts", "text-embedding-004", "gemma-3-27b-it" };
        Assert.Equal("gemini-flash-latest", AIClient.Replacement("gemini-2.5-flash", AIProvider.Gemini, gemini));
        Assert.Equal("gemini-3.5-flash", AIClient.Replacement("gemini-2.5-flash", AIProvider.Gemini, gemini.Where(m => !m.Contains("latest"))));
        Assert.Equal("gemini-3.5-flash-lite", AIClient.Replacement("gemini-2.5-flash-lite", AIProvider.Gemini, gemini));
        var openai = new[] { "gpt-4o", "gpt-4o-2024-08-06", "gpt-5", "gpt-5.5", "gpt-5.5-mini", "gpt-realtime", "dall-e-3", "whisper-1" };
        Assert.Equal("gpt-5.5", AIClient.Replacement("gpt-5", AIProvider.OpenAI, openai));
        Assert.Equal("claude-sonnet-5-5", AIClient.Replacement("claude-sonnet-4", AIProvider.Claude, new[] { "claude-sonnet-4-5-20250929", "claude-sonnet-5-5", "claude-haiku-5-5" }));
        Assert.Null(AIClient.Replacement("x", AIProvider.Gemini, Array.Empty<string>()));
        Assert.True(AIClient.ModelGone(400, "{\"error\":{\"message\":\"This model is no longer available to new users.\"}}"));
        Assert.False(AIClient.ModelGone(400, "{\"error\":{\"message\":\"Invalid JSON\"}}"));
    }
}
