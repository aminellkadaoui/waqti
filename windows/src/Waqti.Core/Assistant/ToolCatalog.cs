using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Waqti.Core.Assistant;

/// <summary>Small helpers over System.Text.Json.Nodes, so tool code reads like the Mac's JSONValue.</summary>
public static class J
{
    public static readonly JsonSerializerOptions Compact = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping };
    public static readonly JsonSerializerOptions Pretty = new() { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping, WriteIndented = true };

    public static JsonObject Obj(params (string key, JsonNode? value)[] items)
    {
        var o = new JsonObject();
        foreach (var (k, v) in items) o[k] = v;
        return o;
    }

    public static JsonArray Arr(IEnumerable<JsonNode?> items)
    {
        var a = new JsonArray();
        foreach (var x in items) a.Add(x);
        return a;
    }

    public static JsonArray Strings(IEnumerable<string> items) => Arr(items.Select(s => (JsonNode?)JsonValue.Create(s)));

    public static JsonNode? Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return null;
        try { return JsonNode.Parse(text); } catch { return null; }
    }

    public static string Text(JsonNode? n, bool pretty = false) => n == null ? "null" : n.ToJsonString(pretty ? Pretty : Compact);

    public static JsonNode? Get(this JsonNode? n, string key) => n is JsonObject o && o.TryGetPropertyValue(key, out var v) ? v : null;

    public static string? Str(this JsonNode? n) =>
        n is JsonValue v && v.GetValueKind() == JsonValueKind.String && v.TryGetValue<string>(out var s) ? s : null;

    public static bool? Bool(this JsonNode? n) =>
        n is JsonValue v && v.GetValueKind() is JsonValueKind.True or JsonValueKind.False ? v.GetValueKind() == JsonValueKind.True : null;

    public static double? Num(this JsonNode? n)
    {
        if (n is not JsonValue v) return null;
        if (v.GetValueKind() == JsonValueKind.Number)
        {
            if (v.TryGetValue<double>(out var d0)) return d0;
            return double.TryParse(v.ToJsonString(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d1) ? d1 : null;
        }
        if (v.GetValueKind() == JsonValueKind.String && v.TryGetValue<string>(out var str) && double.TryParse(str.Trim(), NumberStyles.Float, CultureInfo.InvariantCulture, out var d)) return d;
        return null;
    }

    public static int? Int(this JsonNode? n) => n.Num() is double d && Math.Round(d) == d && Math.Abs(d) < 1e12 ? (int)d : null;

    public static JsonArray? Array(this JsonNode? n) => n as JsonArray;
    public static JsonObject? Object(this JsonNode? n) => n as JsonObject;
    public static bool IsNull(this JsonNode? n) => n == null || (n is JsonValue v && v.GetValueKind() == JsonValueKind.Null);

    /// <summary>"2026-12-12T14:05:00+01:00": local time with its offset (the Mac's ISO8601DateFormatter.local).</summary>
    public static JsonNode? Date(DateTime? d) => d is DateTime x ? JsonValue.Create(new DateTimeOffset(x.ToLocalTime()).ToString("yyyy-MM-dd'T'HH:mm:sszzz", CultureInfo.InvariantCulture)) : null;

    /// <summary>A deep copy (a node can have only one parent).</summary>
    public static JsonNode? Clone(JsonNode? n) => n == null ? null : JsonNode.Parse(n.ToJsonString());
}

public enum ToolEffect { Read, Write, Destructive }

public sealed class ToolSpec
{
    public string Name { get; init; } = "";
    public string En { get; init; } = "";
    public string Ar { get; init; } = "";
    public JsonObject Schema { get; init; } = new();
    public ToolEffect Effect { get; init; }

    /// <summary>Runs from the files when Waqti is closed (read-only tools only).</summary>
    public bool Offline => Effect == ToolEffect.Read && Name is not ("calendar_events_today" or "get_focus_status");
    public string Description => $"{En}\n{Ar}";
    public string EffectName => Effect switch { ToolEffect.Read => "read", ToolEffect.Write => "write", _ => "destructive" };

    public JsonObject Mcp => J.Obj(("name", Name), ("description", Description), ("inputSchema", J.Clone(Schema)),
        ("annotations", J.Obj(("readOnlyHint", Effect == ToolEffect.Read), ("destructiveHint", Effect == ToolEffect.Destructive),
            ("idempotentHint", Effect == ToolEffect.Read), ("openWorldHint", false))));
}

public sealed class ToolResult
{
    public JsonNode? Value { get; set; }
    public bool IsError { get; set; }
    /// <summary>One line for the chat («أُضيفت مهمة: …»), in the interface language.</summary>
    public string Summary { get; set; } = "";

    public static ToolResult Error(string message) => new() { Value = J.Obj(("error", message)), IsError = true, Summary = message };
    public string Text => J.Text(Value);
    public string ErrorText => Value.Get("error").Str() ?? Summary;
}

/// <summary>Every tool, described once (same names, schemas and effects as the Mac's ToolCatalog).</summary>
public static class ToolCatalog
{
    private static JsonObject Obj(JsonObject props, params string[] required)
    {
        var o = J.Obj(("type", "object"), ("properties", props));
        if (required.Length > 0) o["required"] = J.Strings(required);
        return o;
    }
    private static JsonObject Props(params (string, JsonNode)[] p) => J.Obj(p.Select(x => (x.Item1, (JsonNode?)x.Item2)).ToArray());
    private static JsonObject Str(string d, params string[] values)
    {
        var o = J.Obj(("type", "string"), ("description", d));
        if (values.Length > 0) o["enum"] = J.Strings(values);
        return o;
    }
    private static JsonObject Int(string d, int min, int max) => J.Obj(("type", "integer"), ("description", d), ("minimum", min), ("maximum", max));
    private static JsonObject Bool(string d) => J.Obj(("type", "boolean"), ("description", d));
    private static JsonObject Strings(string d) => J.Obj(("type", "array"), ("description", d), ("items", J.Obj(("type", "string"))));

    private static (string, JsonNode)[] BlockFields() => new (string, JsonNode)[]
    {
        ("name", Str("List name, e.g. «السكربتات»")),
        ("sites", Strings("Replace the blocked sites/pages, e.g. instagram.com, youtube.com/shorts")),
        ("add_sites", Strings("Sites or pages to add to the block")),
        ("remove_sites", Strings("Sites to remove (refused while locked)")),
        ("exceptions", Strings("Replace the allowed pages inside blocked sites, e.g. instagram.com/natgeo")),
        ("add_exceptions", Strings("Allowed pages to add (refused while locked)")),
        ("remove_exceptions", Strings("Allowed pages to remove")),
        ("apps", Strings("Replace the blocked apps: program names as in the Start menu (e.g. Telegram) or program files (telegram.exe)")),
        ("add_apps", Strings("Apps to add")),
        ("remove_apps", Strings("Apps to remove (refused while locked)")),
        ("keywords", Strings("Replace blocked words (any page or window title containing them)")),
        ("add_keywords", Strings("Blocked words to add")),
        ("block_all_web", Bool("Block the whole web except the exceptions")),
        ("schedule", Obj(Props(
            ("mode", Str("always, weekly (time slots) or calendar (during events of calendar_ids)", "always", "weekly", "calendar")),
            ("slots", J.Obj(("type", "array"), ("description", "Weekly slots"), ("items", Obj(Props(
                ("days", Strings("sun, mon, tue, wed, thu, fri, sat (empty = every day)")),
                ("start", Str("HH:mm")), ("end", Str("HH:mm (24:00 = midnight)"))), "start", "end")))),
            ("calendar_ids", Strings("Calendar identifiers for calendar mode"))))),
        ("break", Obj(Props(
            ("kind", Str("none, pomodoro or allowance (minutes allowed per day)", "none", "pomodoro", "allowance")),
            ("work_minutes", Int("Pomodoro work minutes", 5, 240)), ("rest_minutes", Int("Pomodoro break minutes", 1, 120)),
            ("allowance_minutes", Int("Allowed minutes per day", 0, 600))))),
        ("prayer_pause_minutes", Int("Minutes the block pauses at each adhan (0 = keeps blocking)", 0, 60)),
        ("lock", Obj(Props(
            ("kind", Str("none, timer, random_text, range, delay or restart", "none", "timer", "random_text", "range", "delay", "restart")),
            ("minutes", Int("timer: locked for this many minutes from now", 1, 60 * 24 * 30)),
            ("until", Str("timer: ISO date-time the lock ends")),
            ("text_length", Int("random_text: characters to type", 20, 1000)),
            ("range_start", Str("range: edits allowed from HH:mm")), ("range_end", Str("range: until HH:mm")),
            ("delay_minutes", Int("delay: minutes after asking to unlock", 1, 1440))), "kind")),
    };

    private static ToolSpec T(string name, string en, string ar, JsonObject schema, ToolEffect e) => new() { Name = name, En = en, Ar = ar, Schema = schema, Effect = e };

    public static readonly IReadOnlyList<ToolSpec> All = new[]
    {
        T("list_tasks", "List the user's tasks (Notion-like database).", "عرض المهام.",
            Obj(Props(("status", Str("open (default), done or all", "open", "done", "all")), ("search", Str("Words in the title")), ("project", Str("Project name")),
                ("due", Str("any (default), today, week, overdue", "any", "today", "week", "overdue")), ("limit", Int("Max tasks (default 30)", 1, 200)))), ToolEffect.Read),
        T("get_task", "One task with its notes, checklist and sub-tasks.", "تفاصيل مهمة واحدة.",
            Obj(Props(("task", Str("Task id or exact title"))), "task"), ToolEffect.Read),
        T("add_task", "Add a task.", "إضافة مهمة.",
            Obj(Props(("title", Str("Task title")), ("due", Str("Due date YYYY-MM-DD or ISO date-time")), ("project", Str("Project name")),
                ("notes", Str("Text for the task page")), ("status", Str("not_started (default), in_progress, postponed", "not_started", "in_progress", "postponed")),
                ("parent", Str("Parent task id or title (makes it a sub-task)"))), "title"), ToolEffect.Write),
        T("complete_task", "Mark a task as done.", "إنجاز مهمة (Done).",
            Obj(Props(("task", Str("Task id or exact title"))), "task"), ToolEffect.Write),
        T("list_block_lists", "Block lists with sites, exceptions, apps, schedule, break, lock and live status.", "قوائم الحظر وحالتها.",
            Obj(new JsonObject()), ToolEffect.Read),
        T("list_block_templates", "Ready-made site lists (social media, video, news, games, shopping) to build block lists from.", "القوائم الجاهزة للحظر.",
            Obj(new JsonObject()), ToolEffect.Read),
        T("create_block_list", "Create a block list. Locks and enabling with a lock are strict: confirm with the user first.", "إنشاء قائمة حظر.",
            Obj(Props(BlockFields().Append(("enabled", (JsonNode)Bool("Switch it on now (default false)"))).ToArray()), "name"), ToolEffect.Write),
        T("update_block_list", "Change a block list. A locked list can only get stricter (adding is fine; removing or loosening is refused).", "تعديل قائمة حظر (المقفلة تُشدَّد فقط).",
            Obj(Props(BlockFields().Append(("list", (JsonNode)Str("Block list id or name"))).ToArray()), "list"), ToolEffect.Write),
        T("set_block_enabled", "Switch a block list on or off. A locked list can't be switched off.", "تشغيل قائمة حظر أو إيقافها.",
            Obj(Props(("list", Str("Block list id or name")), ("enabled", Bool("true = on, false = off"))), "list", "enabled"), ToolEffect.Write),
        T("get_focus_status", "The running focus session (title, time left, paused, block list), if any.", "الجلسة الجارية.",
            Obj(new JsonObject()), ToolEffect.Read),
        T("start_focus_session", "Start a focus session that blocks distractions with a block list (ends the running one).", "بدء جلسة تركيز.",
            Obj(Props(("title", Str("What the user will work on")), ("minutes", Int("Length in minutes", 1, 600)),
                ("block_list", Str("Block list id or name; \"all\" = every list (default); \"none\" = don't block")),
                ("task", Str("Task id or title this session is for"))), "title", "minutes"), ToolEffect.Write),
        T("pause_focus_session", "Pause the running session (time left is kept, blocking stops).", "إيقاف الجلسة مؤقتًا.", Obj(new JsonObject()), ToolEffect.Write),
        T("resume_focus_session", "Resume a paused session.", "استئناف الجلسة.", Obj(new JsonObject()), ToolEffect.Write),
        T("finish_focus_session", "End the running session now (opens its review in Waqti).", "إنهاء الجلسة.", Obj(new JsonObject()), ToolEffect.Destructive),
        T("prayer_times_today", "Prayer times for a day with each prayer's status (prayed on time, late, missed, upcoming) and the next prayer.", "مواقيت الصلاة وحالتها.",
            Obj(Props(("date", Str("YYYY-MM-DD (default today)")))), ToolEffect.Read),
        T("mark_prayer", "Mark a prayer as prayed on time, late or missed (or clear the mark).", "تسجيل صلاة.",
            Obj(Props(("prayer", Str("fajr, dhuhr, asr, maghrib or isha", "fajr", "dhuhr", "asr", "maghrib", "isha")),
                ("status", Str("on_time, late, missed or clear", "on_time", "late", "missed", "clear")),
                ("date", Str("YYYY-MM-DD (default today)"))), "prayer", "status"), ToolEffect.Write),
        T("report", "Focus report for today or the last 7 days: device time, focus %, distraction time, sessions, top apps and sites, tasks done, prayers.", "تقرير اليوم أو الأسبوع.",
            Obj(Props(("period", Str("today (default) or week", "today", "week")))), ToolEffect.Read),
        T("calendar_events_today", "Calendar events for a day (needs Waqti open and a calendar added by its iCal link).", "أحداث التقويم اليوم.",
            Obj(Props(("date", Str("YYYY-MM-DD (default today)")))), ToolEffect.Read),
        T("app_guide", "How to do something in Waqti: where each screen, feature and setting is and how to use it.", "دليل وقتي: كيف أسوي…",
            Obj(Props(("question", Str("The user's question, e.g. «كيف أحظر الريلز؟»"))), "question"), ToolEffect.Read),
        T("feature_usage_audit", "Which Waqti features are set up and used, and a one-line how-to for each unused one.", "هل أستخدم كل قوة التطبيق؟",
            Obj(new JsonObject()), ToolEffect.Read),
    };

    public static ToolSpec? Spec(string name) => All.FirstOrDefault(t => t.Name == name);

    /// <summary>Checks the arguments against the tool's schema: required keys, types, enums and ranges (empty = valid).</summary>
    public static List<string> Validate(JsonNode? args, ToolSpec spec)
    {
        var out_ = new List<string>();
        Check(args ?? new JsonObject(), spec.Schema, "arguments", out_);
        return out_;
    }

    private static void Check(JsonNode? v, JsonNode schema, string path, List<string> out_)
    {
        switch (schema.Get("type").Str())
        {
            case "object":
                if (v is not JsonObject o) { out_.Add($"{path} must be an object"); return; }
                foreach (var r in schema.Get("required").Array()?.Select(x => x.Str()).OfType<string>() ?? Enumerable.Empty<string>())
                {
                    var x = o.Get(r);
                    if (x.IsNull() || (x.Str() is string s && s.Trim().Length == 0)) out_.Add($"{path}.{r} is required");
                }
                var props = schema.Get("properties").Object();
                foreach (var (k, val) in o)
                {
                    if (val.IsNull()) continue;
                    if (props == null || !props.TryGetPropertyValue(k, out var p) || p == null) { out_.Add($"{path}.{k} is not a known argument"); continue; }
                    Check(val, p, $"{path}.{k}", out_);
                }
                break;
            case "array":
                if (v is not JsonArray a) { out_.Add($"{path} must be an array"); return; }
                if (schema.Get("items") is JsonNode items) for (int i = 0; i < a.Count; i++) Check(a[i], items, $"{path}[{i}]", out_);
                break;
            case "string":
                if (v.Str() is not string str) { out_.Add($"{path} must be a string"); return; }
                if (schema.Get("enum").Array() is JsonArray e)
                {
                    var allowed = e.Select(x => x.Str()).OfType<string>().ToList();
                    if (!allowed.Contains(str)) out_.Add($"{path} must be one of {string.Join(", ", allowed)}");
                }
                break;
            case "integer":
                if (v.Int() is not int n) { out_.Add($"{path} must be a whole number"); return; }
                if (schema.Get("minimum").Int() is int lo && n < lo) out_.Add($"{path} must be ≥ {lo}");
                if (schema.Get("maximum").Int() is int hi && n > hi) out_.Add($"{path} must be ≤ {hi}");
                break;
            case "boolean":
                if (v.Bool() == null) out_.Add($"{path} must be true or false");
                break;
        }
    }
}
