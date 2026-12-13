using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net.Http;
using System.Net.Sockets;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;
using Waqti.Core.Blocking;

namespace Waqti.Core.Assistant;

/// <summary>The «المساعد» chat (the Mac's AssistantStore): sends the conversation to the chosen provider with Waqti's
/// tools, runs the tool calls through WaqtToolbox (the same layer as the MCP server), shows each action, and asks
/// before anything that locks, ends a session or switches a block off. Call it on the UI thread: its awaits come back
/// there, so `Changed` is always raised on the UI thread.</summary>
public sealed class AssistantStore
{
    public enum ItemKind { User, Assistant, Action, ActionError, Notice }
    public sealed class Item
    {
        public Guid Id { get; } = Guid.NewGuid();
        public ItemKind Kind { get; init; }
        public string Text { get; set; } = "";
    }
    public sealed record Pending(ToolCall Call, string Text, bool Locking);

    private readonly Settings _settings;
    public AssistantKeys Keys { get; private set; } = AssistantKeys.Load();
    public List<Item> Items { get; } = new();
    public bool Busy { get; private set; }
    public Pending? Waiting { get; private set; }
    public string Draft { get; set; } = "";
    /// <summary>Recent actions done through MCP (Claude Desktop / Claude Code).</summary>
    public List<string> McpActivity { get; } = new();
    public event Action? Changed;

    private readonly List<ChatMessage> _history = new();
    private CancellationTokenSource? _cts;
    private TaskCompletionSource<bool>? _answer;

    public AssistantStore(Settings settings) { _settings = settings; }

    public AIProvider Provider
    {
        get => AIProviders.FromRaw(_settings.AssistantProvider) ?? AIProvider.Claude;
        set { _settings.AssistantProvider = value.Raw(); _settings.Save(); Changed?.Invoke(); }
    }

    public string Model(AIProvider p) =>
        _settings.AssistantModels.TryGetValue(p.Raw(), out var m) && m.Trim().Length > 0 ? m.Trim() : p.DefaultModel();
    public string ModelSetting(AIProvider p) => _settings.AssistantModels.TryGetValue(p.Raw(), out var m) ? m : "";
    public void SetModel(AIProvider p, string m) { _settings.AssistantModels[p.Raw()] = m.Trim(); _settings.Save(); }

    /// <summary>Set up enough to chat (a key, or Ollama which needs none).</summary>
    public bool Ready => !Provider.NeedsKey() || Keys.Key(Provider) != null;

    public void SaveKey(AIProvider p, string value) { Keys.Set(p, value); Keys.Save(); Changed?.Invoke(); }

    public static IReadOnlyList<string> Chips => new[]
    {
        L.T("هل أستخدم كل قوة التطبيق؟"), L.T("كيف أبدأ جلسة تركيز؟"), L.T("لخّص أسبوعي"), L.T("سوّ لي قائمة حظر للدراسة"),
    };

    public void RecordMcp(string name, ToolResult r)
    {
        if (ToolCatalog.Spec(name)?.Effect == ToolEffect.Read && !r.IsError) return;
        McpActivity.Add(r.IsError ? r.ErrorText : r.Summary);
        if (McpActivity.Count > 30) McpActivity.RemoveRange(0, McpActivity.Count - 30);
        Changed?.Invoke();
    }

    // MARK: Chat

    public void Send(string? raw = null)
    {
        var text = (raw ?? Draft).Trim();
        if (text.Length == 0 || Busy) return;
        Draft = "";
        Items.Add(new Item { Kind = ItemKind.User, Text = text });
        _history.Add(new ChatMessage(ChatRole.User, new() { new ChatPart.Text(text) }));
        if (!Ready)
        {
            Items.Add(new Item { Kind = ItemKind.Notice, Text = L.T("أضف مفتاح %@ في الإعدادات › المساعد الذكي، أو اختر نموذجًا محليًا.", Provider.Title()) });
            Changed?.Invoke();
            return;
        }
        Busy = true;
        Changed?.Invoke();
        _cts = new CancellationTokenSource();
        _ = RunLoop(_cts.Token);
    }

    private async Task RunLoop(CancellationToken ct)
    {
        try { await Loop(ct); }
        catch (Exception e) when (e is not OperationCanceledException) { Items.Add(new Item { Kind = ItemKind.Notice, Text = e.Message }); }
        catch (OperationCanceledException) { }
        finally { Busy = false; _cts = null; Changed?.Invoke(); }
    }

    public void Stop()
    {
        _cts?.Cancel();
        _answer?.TrySetResult(false); _answer = null;
        Waiting = null;
        Changed?.Invoke();
    }

    public void Clear()
    {
        Stop();
        Items.Clear(); _history.Clear();
        Changed?.Invoke();
    }

    /// <summary>The user's answer to the confirmation card.</summary>
    public void Confirm(bool yes)
    {
        Waiting = null;
        _answer?.TrySetResult(yes); _answer = null;
        Changed?.Invoke();
    }

    private async Task Loop(CancellationToken ct)
    {
        var p = Provider; var model = Model(p); var key = Keys.Key(p);
        var switched = false;
        for (int round = 0; round < 10; round++)
        {
            if (ct.IsCancellationRequested) return;
            Item? textItem = null;
            var text = "";
            List<ToolCall> calls;
            try
            {
                calls = await AIClient.Turn(p, model, key, SystemPrompt(DateTime.Now), _history, ToolCatalog.All, piece =>
                {
                    text += piece;
                    if (textItem == null) { textItem = new Item { Kind = ItemKind.Assistant, Text = text }; Items.Add(textItem); }
                    else textItem.Text = text;
                    Changed?.Invoke();
                }, ct);
            }
            catch (OperationCanceledException) { return; }
            catch (HttpRequestException e) when (p == AIProvider.Ollama && e.InnerException is SocketException)
            {
                Items.Add(new Item { Kind = ItemKind.Notice, Text = L.T("لا يعمل Ollama على هذا الجهاز. ثبّته من ollama.com وشغّله، ثم نزّل نموذجًا مثل qwen3.") });
                return;
            }
            catch (HttpRequestException e) { Items.Add(new Item { Kind = ItemKind.Notice, Text = e.Message }); return; }
            catch (AIError e) when (!switched && p != AIProvider.Ollama && e.Status == 404)
            {
                // The provider retired this model: switch to its newest replacement from the key's own list and retry once.
                switched = true;
                var next = AIClient.Replacement(model, p, await AIClient.CloudModels(p, key));
                if (next == null || next == model) { Items.Add(new Item { Kind = ItemKind.Notice, Text = e.Message }); return; }
                if (textItem != null && text.Length == 0) Items.Remove(textItem);
                Items.Add(new Item { Kind = ItemKind.Notice, Text = L.T("النموذج %@ لم يعد متاحًا، فانتقلت تلقائيًا إلى %@.", model, next) });
                model = next;
                SetModel(p, next);
                Changed?.Invoke();
                continue;
            }
            catch (AIError e) { Items.Add(new Item { Kind = ItemKind.Notice, Text = e.Message }); return; }
            var valid = calls.Where(c => c.Name.Length > 0).ToList();
            var parts = new List<ChatPart>();
            if (text.Length > 0) parts.Add(new ChatPart.Text(text));
            parts.AddRange(valid.Select(c => (ChatPart)new ChatPart.Call(c)));
            if (parts.Count == 0) parts.Add(new ChatPart.Text("…"));
            _history.Add(new ChatMessage(ChatRole.Assistant, parts));
            if (valid.Count == 0) return;
            var results = new List<ChatPart>();
            foreach (var c in valid)
            {
                var r = await Run(c);
                results.Add(new ChatPart.Result(c.Id, c.Name, r.Text, r.IsError));
            }
            _history.Add(new ChatMessage(ChatRole.User, results));
        }
    }

    private async Task<ToolResult> Run(ToolCall c)
    {
        if (WaqtToolbox.Live is not WaqtToolbox tools) return ToolResult.Error("Waqti's data is not ready yet.");
        if (tools.NeedsConfirmation(c.Name, c.Args))
        {
            var (text, locking) = Describe(c, tools);
            _answer = new TaskCompletionSource<bool>();
            Waiting = new Pending(c, text, locking);
            Changed?.Invoke();
            var ok = await _answer.Task;
            if (!ok)
            {
                Items.Add(new Item { Kind = ItemKind.ActionError, Text = L.T("لم يُنفَّذ: %@", text) });
                Changed?.Invoke();
                return new ToolResult { Value = J.Obj(("declined", "The user said no. Don't do it; ask what they want instead. / رفض المستخدم.")), IsError = true };
            }
        }
        var r = tools.Call(c.Name, c.Args);
        Items.Add(new Item { Kind = r.IsError ? ItemKind.ActionError : ItemKind.Action, Text = r.IsError ? r.ErrorText : r.Summary });
        Changed?.Invoke();
        return r;
    }

    /// <summary>What the assistant wants to do, in plain words for the confirmation card.</summary>
    public static (string text, bool locking) Describe(ToolCall c, WaqtToolbox t)
    {
        var name = c.Args.Get("list").Str() ?? c.Args.Get("name").Str() ?? "";
        BlockLock? lk = null;
        try { if (c.Args.Get("lock") is JsonNode l) lk = BlockEdits.Lock(l, DateTime.Now); } catch { }
        switch (c.Name)
        {
            case "finish_focus_session": return (L.T("إنهاء الجلسة الجارية «%@»", t.Focus.Running?.Title ?? ""), false);
            case "start_focus_session": return (L.T("بدء جلسة «%@» وإنهاء الجلسة الجارية «%@»", c.Args.Get("title").Str() ?? "", t.Focus.Running?.Title ?? ""), false);
            case "set_block_enabled":
                if (c.Args.Get("enabled").Bool() == true)
                {
                    BlockList? b = null;
                    try { b = t.FindBlock(name); } catch { }
                    return (L.T("تشغيل قائمة الحظر «%@» مع قفلها: %@", b?.Name ?? name, b?.Lock.Label ?? ""), true);
                }
                return (L.T("إيقاف قائمة الحظر «%@»", name), false);
            default:
                if (lk != null && lk.Kind != LockKind.None) return (L.T("قفل قائمة الحظر «%@»: %@", name, lk.Label), true);
                return (L.T("تشغيل قائمة الحظر «%@» مع قفلها", name), true);
        }
    }

    public static string SystemPrompt(DateTime now) =>
        $"You are «المساعد», the assistant inside Waqti (وقتي), a local Windows app for tasks, focus sessions, website/app blocking, prayer times and time tracking.\n" +
        $"Now: {now.ToString("dddd yyyy-MM-dd HH:mm", CultureInfo.InvariantCulture)} ({TimeZoneInfo.Local.Id}). Interface language: {L.Code}.\n" +
        "Rules:\n" +
        "- Answer in the user's language; default to simple Modern Standard Arabic. Be short and clear. Product names (Pomodoro, Reels, Notion…) stay in English.\n" +
        "- Use the tools to read and change Waqti's data. Never invent data: call a tool. Each action you take is shown to the user.\n" +
        "- The app asks the user to confirm locks, ending a session and switching blocks off; just call the tool.\n" +
        "- A locked block list can only get stricter. Never try to remove, loosen or switch off a locked list; explain that only the user can unlock it in Waqti › Blocks.\n" +
        "- For «how do I…» questions use the guide below (or app_guide) and say where the button is.\n" +
        "- «هل أستخدم كل قوة التطبيق؟» → call feature_usage_audit and list what's unused with one how-to line each.\n" +
        "- A block list for a kind of work (e.g. «الدراسة» for studying): block distracting sites and apps, allow what the work needs; don't lock unless asked.\n" +
        "- Programs on Windows are identified by their program file name, e.g. discord.exe.\n" +
        "Waqti guide:\n" + AppGuide.Compact();

    /// <summary>`--fake-chat` (hidden, with --snapshot): a sample conversation to check the layout.</summary>
    public void LoadSample()
    {
        Items.Clear();
        Items.Add(new Item { Kind = ItemKind.User, Text = L.T("سوّ لي قائمة حظر للدراسة") });
        Items.Add(new Item { Kind = ItemKind.Action, Text = L.T("قرأ القوائم الجاهزة") });
        Items.Add(new Item { Kind = ItemKind.Action, Text = L.T("أنشأ قائمة الحظر «%@»", "الدراسة") });
        Items.Add(new Item { Kind = ItemKind.Assistant, Text = "أنشأت قائمة «الدراسة»: تحظر instagram.com وtiktok.com وyoutube.com/shorts، وتسمح بـ wikipedia.org. هل تريد أن أبدأ جلسة تركيز 50 دقيقة بها؟" });
        Items.Add(new Item { Kind = ItemKind.User, Text = "نعم، واقفلها ساعة" });
        Waiting = new Pending(new ToolCall("x", "update_block_list", new JsonObject()), L.T("قفل قائمة الحظر «%@»: %@", "الدراسة", L.T("مقفل حتى %@", "18:00")), true);
    }
}
