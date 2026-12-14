using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using Waqti.Core.Blocking;
using Waqti.Core.Calendar;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Waqti.Core.Tasks;
using Waqti.Core.Tracking;

namespace Waqti.Core.Assistant;

/// <summary>Runs the tools (the Mac's WaqtToolbox): live on the app's stores, or read-only on the data files when
/// Waqti is closed. Not thread-safe: the app calls it on the UI thread.</summary>
public sealed class WaqtToolbox
{
    /// <summary>The running app's toolbox (set at launch); used by the chat and the local bridge.</summary>
    public static WaqtToolbox? Live { get; set; }

    public bool IsLive { get; }
    public TaskStore Tasks { get; }
    public FocusStore Focus { get; }
    public PrayerStore Prayers { get; }
    public PrayerLogStore PrayerLog { get; }
    public Settings Settings { get; }
    public string Folder { get; }
    public BlockEngine? Engine { get; init; }
    public CalendarStore? Calendar { get; init; }
    /// <summary>Block lists: the engine's in the app, the file's when read-only.</summary>
    public Func<List<BlockList>> GetBlocks { get; init; } = () => new();
    /// <summary>Saves the lists (null = read-only). Returns a refusal message from the engine, or null.</summary>
    public Func<List<BlockList>, string?>? SetBlocks { get; init; }
    public Func<BlockList, LockCheck> LockState { get; init; } = b => b.Enabled ? LockCheck.Check(b.Lock) : LockCheck.Free;
    public Func<BlockList, string> BlockStatus { get; init; } = b => b.Enabled ? L.T("يعمل الآن") : L.T("متوقف");
    public Func<DateTime, DateTime, List<ActivityEvent>> Events { get; init; } = (_, _) => new();
    public Func<string, BlockedApp?> ResolveApp { get; init; } = BlockEdits.ExeOnly;
    public Func<DateTime> Now { get; init; } = () => DateTime.Now;
    /// <summary>Facts only the app knows (blocking service, browser extension).</summary>
    public static Func<bool>? ServiceInstalled { get; set; }
    public static Func<bool>? ExtensionConnected { get; set; }

    public WaqtToolbox(bool live, TaskStore tasks, FocusStore focus, PrayerStore prayers, PrayerLogStore log, Settings settings, string folder)
    {
        IsLive = live; Tasks = tasks; Focus = focus; Prayers = prayers; PrayerLog = log; Settings = settings; Folder = folder;
    }

    /// <summary>Read-only, from the data folder (Waqti is closed). Never writes.</summary>
    public static WaqtToolbox Files(string? folder = null)
    {
        var f = folder ?? Paths.Folder;
        var blocks = AppleJson.Load<List<BlockList>>(Path.Combine(f, "blocks.json")) ?? new();
        ActivityDb? db = null;
        try { if (File.Exists(Path.Combine(f, "activity.sqlite"))) db = new ActivityDb(Path.Combine(f, "activity.sqlite")); } catch { db = null; }
        return new WaqtToolbox(false, new TaskStore(f), new FocusStore(f), new PrayerStore(f), new PrayerLogStore(f), Settings.Load(f), f)
        {
            GetBlocks = () => blocks,
            Events = (a, b) => { try { return db?.Events(a, b) ?? new(); } catch { return new(); } },
        };
    }

    // MARK: Confirmation

    /// <summary>Actions that lock something, end a session or replace a running one: the in-app assistant asks first.</summary>
    public bool NeedsConfirmation(string name, JsonNode? args)
    {
        switch (name)
        {
            case "finish_focus_session":
            case "start_focus_session": return Focus.Running != null;
            case "create_block_list": return BlockEdits.IsLocking(args, null);
            case "update_block_list":
                BlockList? existing = null;
                try { existing = FindBlock(args.Get("list").Str() ?? ""); } catch { }
                return BlockEdits.IsLocking(args, existing);
            case "set_block_enabled":
                BlockList? b;
                try { b = FindBlock(args.Get("list").Str() ?? ""); } catch { return false; }
                return args.Get("enabled").Bool() == true ? b.Lock.Kind != LockKind.None : true;
            default: return false;
        }
    }

    // MARK: Run

    public ToolResult Call(string name, JsonNode? args)
    {
        if (ToolCatalog.Spec(name) is not ToolSpec spec) return ToolResult.Error($"Unknown tool {name}.");
        var a = args as JsonObject ?? new JsonObject();
        var problems = ToolCatalog.Validate(a, spec);
        if (problems.Count > 0) return ToolResult.Error("Invalid arguments: " + string.Join("; ", problems));
        if (!IsLive && spec.Effect != ToolEffect.Read)
            return ToolResult.Error("Waqti is not open, so it can't do this now. Ask the user to open Waqti (وقتي), then try again. / وقتي غير مفتوح: افتحه ثم أعد المحاولة.");
        try { return Run(name, a); }
        catch (BlockEdits.Refused r) { return ToolResult.Error(r.Message); }
        catch (Exception e) { return ToolResult.Error(e.Message); }
    }

    private static ToolResult R(JsonNode? value, string summary) => new() { Value = value, Summary = summary };

    private ToolResult Run(string name, JsonObject a)
    {
        switch (name)
        {
            case "list_tasks": return ListTasks(a);
            case "get_task": { var t = FindTask(a.Get("task").Str() ?? ""); return R(TaskJson(t, true), L.T("فتح المهمة «%@»", t.Title)); }
            case "add_task": return AddTask(a);
            case "complete_task": return CompleteTask(a);
            case "list_block_lists":
                return R(J.Obj(("block_lists", J.Arr(GetBlocks().Where(b => !BlockList.IsQuickFocus(b) || b.Enabled).Select(b => (JsonNode?)BlockJson(b))))), L.T("قرأ قوائم الحظر"));
            case "list_block_templates":
                return R(J.Obj(("templates", J.Arr(SiteCategories.All.Select(c => (JsonNode?)J.Obj(("name", c.name), ("sites", J.Strings(c.sites)))))),
                    ("page_rules_examples", J.Strings(new[] { "instagram.com/reels", "instagram.com/explore", "youtube.com/shorts", "youtube.com (hide recommendations needs the extension)" }))),
                    L.T("قرأ القوائم الجاهزة"));
            case "create_block_list": return CreateBlock(a);
            case "update_block_list": return UpdateBlock(a);
            case "set_block_enabled": return SetEnabled(a);
            case "get_focus_status":
                return Focus.Running is FocusSession s
                    ? R(J.Obj(("running", true), ("session", SessionJson(s))), L.T("قرأ الجلسة الجارية"))
                    : R(J.Obj(("running", false)), L.T("لا توجد جلسة جارية"));
            case "start_focus_session": return StartSession(a);
            case "pause_focus_session": return PauseSession();
            case "resume_focus_session": return ResumeSession();
            case "finish_focus_session": return FinishSession();
            case "prayer_times_today": return PrayerTimes(a);
            case "mark_prayer": return MarkPrayer(a);
            case "report": return Report(a);
            case "calendar_events_today": return CalendarEvents(a);
            case "app_guide": return R(AppGuide.Answer(a.Get("question").Str() ?? ""), L.T("بحث في دليل وقتي"));
            case "feature_usage_audit":
                return R(FeatureAudit.Result(AuditFacts.Gather(this)), L.T("فحص استخدامك لميزات وقتي"));
            default: return ToolResult.Error($"Unknown tool {name}.");
        }
    }

    // MARK: Tasks

    public static string StatusName(TaskItemStatus s) => s switch
    {
        TaskItemStatus.NotStarted => "not_started", TaskItemStatus.InProgress => "in_progress", TaskItemStatus.Postponed => "postponed", _ => "done",
    };

    private JsonObject TaskJson(TaskItem t, bool full = false)
    {
        var o = J.Obj(("id", t.Id.ToString("D").ToUpperInvariant()), ("title", t.Title), ("status", StatusName(t.Status)));
        if (t.Due is DateTime d) o["due"] = t.DueHasTime ? J.Date(d) : d.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture);
        if (t.Project != null) o["project"] = t.Project;
        if (t.ParentId is Guid pid) o["parent_id"] = pid.ToString("D").ToUpperInvariant();
        if (full)
        {
            var notes = string.Join("\n", t.Blocks.Select(b => b.Kind == BlockKindT.Check ? $"[{(b.Checked ? "x" : " ")}] {b.Text}" : b.Text));
            if (notes.Length > 0) o["notes"] = notes;
            o["subtasks"] = J.Arr(Tasks.Subtasks(t.Id).Select(k => (JsonNode?)TaskJson(k)));
            o["created"] = J.Date(t.CreatedAt);
            if (t.CompletedAt is DateTime c) o["completed"] = J.Date(c);
        }
        return o;
    }

    private ToolResult ListTasks(JsonObject a)
    {
        var status = a.Get("status").Str() ?? "open";
        var search = (a.Get("search").Str() ?? "").ToLowerInvariant();
        var today = Now().Date;
        IEnumerable<TaskItem> list = Tasks.Tasks.Where(t => status switch { "done" => t.Status == TaskItemStatus.Done, "all" => true, _ => t.Status.IsOpen() });
        if (search.Length > 0) list = list.Where(t => t.Title.ToLowerInvariant().Contains(search));
        if (a.Get("project").Str() is { Length: > 0 } p) list = list.Where(t => string.Equals(t.Project, p, StringComparison.OrdinalIgnoreCase));
        list = (a.Get("due").Str() ?? "any") switch
        {
            "today" => list.Where(t => t.Due?.Date == today),
            "week" => list.Where(t => t.Due is DateTime d && d >= today && d < today.AddDays(7)),
            "overdue" => list.Where(t => t.Status.IsOpen() && t.Due is DateTime d && d < today),
            _ => list,
        };
        var sorted = list.OrderBy(t => t.Due ?? DateTime.MaxValue).ThenBy(t => t.CreatedAt).ToList();
        var limit = a.Get("limit").Int() ?? 30;
        return R(J.Obj(("count", sorted.Count), ("tasks", J.Arr(sorted.Take(limit).Select(t => (JsonNode?)TaskJson(t))))), L.T("قرأ %lld مهمة", sorted.Count));
    }

    public TaskItem FindTask(string key)
    {
        var k = key.Trim();
        if (Guid.TryParse(k, out var id) && Tasks.Tasks.FirstOrDefault(t => t.Id == id) is TaskItem byId) return byId;
        var exact = Tasks.Tasks.Where(t => string.Equals(t.Title, k, StringComparison.OrdinalIgnoreCase)).ToList();
        if (exact.Count == 1) return exact[0];
        var open = exact.Where(t => t.Status.IsOpen()).ToList();
        if (open.Count == 1) return open[0];
        var partial = Tasks.Tasks.Where(t => t.Status.IsOpen() && t.Title.Contains(k, StringComparison.CurrentCultureIgnoreCase)).ToList();
        if (exact.Count == 0 && partial.Count == 1) return partial[0];
        var candidates = (exact.Count == 0 ? partial : exact).Take(8).Select(t => $"{t.Title} ({t.Id.ToString("D").ToUpperInvariant()})").ToList();
        throw new BlockEdits.Refused(candidates.Count == 0 ? $"No task matches «{k}». / لا توجد مهمة بهذا الاسم."
            : $"Several tasks match «{k}»: {string.Join("; ", candidates)}. Use the id.");
    }

    private ToolResult AddTask(JsonObject a)
    {
        var title = (a.Get("title").Str() ?? "").Trim();
        var status = (a.Get("status").Str() ?? "") switch { "in_progress" => TaskItemStatus.InProgress, "postponed" => TaskItemStatus.Postponed, _ => TaskItemStatus.NotStarted };
        DateTime? due = null; bool hasTime = false;
        if (a.Get("due").Str() is { Length: > 0 } ds)
        {
            due = BlockEdits.ParseDate(ds) ?? throw new BlockEdits.Refused("due must be YYYY-MM-DD or an ISO date-time.");
            hasTime = ds.Contains('T') || ds.Contains(' ');
        }
        var parent = a.Get("parent").Str() is { Length: > 0 } ps ? FindTask(ps) : null;
        Guid id;
        if (parent != null) id = Tasks.AddSubtask(parent.Id, title, status) ?? throw new BlockEdits.Refused("Parent task not found.");
        else id = Tasks.Add(title, status: status);
        var project = a.Get("project").Str();
        var notes = a.Get("notes").Str();
        Tasks.Update(id, t =>
        {
            t.Due = due; t.DueHasTime = hasTime;
            if (!string.IsNullOrEmpty(project)) t.Project = project;
            if (!string.IsNullOrEmpty(notes)) t.Blocks = new() { new TaskBlock { Kind = BlockKindT.Text, Text = notes } };
        });
        if (!string.IsNullOrEmpty(project) && !Tasks.Projects.Contains(project)) { Tasks.Projects.Add(project); Tasks.Save(); }
        var added = Tasks.Get(id)!;
        return R(J.Obj(("added", TaskJson(added))), L.T("أضاف مهمة: %@", title));
    }

    private ToolResult CompleteTask(JsonObject a)
    {
        var t = FindTask(a.Get("task").Str() ?? "");
        Tasks.Update(t.Id, x => { x.Status = TaskItemStatus.Done; x.CompletedAt ??= DateTime.Now; });
        return R(J.Obj(("done", TaskJson(Tasks.Get(t.Id) ?? t))), L.T("أنجز المهمة: %@", t.Title));
    }

    // MARK: Blocks

    private JsonObject BlockJson(BlockList b)
    {
        var o = J.Obj(("id", b.Id.ToString("D").ToUpperInvariant()), ("name", b.Name), ("enabled", b.Enabled), ("status", BlockStatus(b)),
            ("locked_now", LockState(b).State != Blocking.LockState.Free), ("sites", J.Strings(b.Sites)), ("exceptions", J.Strings(b.Exceptions)),
            ("apps", J.Strings(b.Apps.Select(x => x.Name))), ("schedule", b.Schedule.Mode.ToString().ToLowerInvariant()),
            ("schedule_label", b.Schedule.Label), ("break", b.BreakRule.Label), ("lock", BlockEdits.LockName(b.Lock.Kind)), ("lock_label", b.Lock.Label));
        if (b.Keywords is { Count: > 0 } k) o["keywords"] = J.Strings(k);
        if (b.BlockAllWeb == true) o["block_all_web"] = true;
        if (b.PrayerPauseMinutes > 0) o["prayer_pause_minutes"] = b.PrayerPauseMinutes;
        if (b.Schedule.Mode == ScheduleMode.Weekly)
        {
            var names = new[] { "", "sun", "mon", "tue", "wed", "thu", "fri", "sat" };
            o["slots"] = J.Arr(b.Schedule.Slots.Select(s => (JsonNode?)J.Obj(("day", names[Math.Clamp(s.Weekday, 1, 7)]),
                ("start", BlockLock.Hm(s.Start)), ("end", s.End == 1440 ? "24:00" : BlockLock.Hm(s.End)))));
        }
        return o;
    }

    public BlockList FindBlock(string key)
    {
        var k = key.Trim();
        var all = GetBlocks();
        if (Guid.TryParse(k, out var id) && all.FirstOrDefault(b => b.Id == id) is BlockList byId) return byId;
        var m = all.Where(b => string.Equals(b.Name, k, StringComparison.OrdinalIgnoreCase)).ToList();
        if (m.Count == 1) return m[0];
        var names = all.Where(b => !BlockList.IsQuickFocus(b)).Select(b => b.Name);
        throw new BlockEdits.Refused(m.Count == 0 ? $"No block list named «{k}». Lists: {string.Join("، ", names)}. / لا توجد قائمة بهذا الاسم."
            : $"Several lists are named «{k}»: use the id.");
    }

    private void Store(BlockList b)
    {
        if (SetBlocks == null) throw new BlockEdits.Refused("Read-only: open Waqti first.");
        var all = GetBlocks().Select(x => x.Id == b.Id ? b : x).ToList();
        if (!all.Any(x => x.Id == b.Id)) all.Add(b);
        if (SetBlocks(all) is string refusal) throw new BlockEdits.Refused(refusal);
    }

    private void StartLock(BlockList b)
    {
        if (b.Lock.Kind == LockKind.None) return;
        b.Lock.LockedAt = Now();
        b.Lock.LockedBoot = LockCheck.BootSession() is { Length: > 0 } s ? s : null;
    }

    private ToolResult CreateBlock(JsonObject a)
    {
        var name = (a.Get("name").Str() ?? "").Trim();
        if (GetBlocks().Any(b => string.Equals(b.Name, name, StringComparison.OrdinalIgnoreCase)))
            throw new BlockEdits.Refused($"A block list named «{name}» already exists: use update_block_list. / توجد قائمة بهذا الاسم.");
        var b = BlockEdits.Apply(a, BlockList.New(name), Now(), ResolveApp);
        if (a.Get("enabled").Bool() == true) { b.Enabled = true; StartLock(b); }
        Store(b);
        return R(J.Obj(("created", BlockJson(b))), L.T("أنشأ قائمة الحظر «%@»", b.Name));
    }

    private ToolResult UpdateBlock(JsonObject a)
    {
        var old = FindBlock(a.Get("list").Str() ?? "");
        var n = BlockEdits.Apply(a, old, Now(), ResolveApp);
        n.Enabled = old.Enabled;
        BlockEdits.CheckSafe(old, n, LockState(old));
        Store(n);
        return R(J.Obj(("updated", BlockJson(n))), L.T("عدّل قائمة الحظر «%@»", n.Name));
    }

    private ToolResult SetEnabled(JsonObject a)
    {
        var b = FindBlock(a.Get("list").Str() ?? "").Clone();
        var on = a.Get("enabled").Bool() ?? false;
        BlockEdits.CheckSwitch(b, on, LockState(FindBlock(b.Id.ToString())));
        if (on) { b.Enabled = true; StartLock(b); }
        else { b.Enabled = false; b.Lock.UnlockRequestedAt = null; }
        Store(b);
        return R(J.Obj(("block_list", BlockJson(b))), on ? L.T("شغّل الحظر «%@»", b.Name) : L.T("أوقف الحظر «%@»", b.Name));
    }

    // MARK: Focus

    private JsonObject SessionJson(FocusSession s)
    {
        var list = s.BlockDistractions ? (s.PresetId is Guid id ? GetBlocks().FirstOrDefault(b => b.Id == id)?.Name ?? "all" : "all") : "none";
        return J.Obj(("id", s.Id.ToString("D").ToUpperInvariant()), ("title", s.Title), ("started", J.Date(s.Start)), ("ends", J.Date(s.PlannedEnd)),
            ("minutes_left", (int)Math.Ceiling(s.Remaining(Now()).TotalMinutes)), ("paused", s.IsPaused), ("block_list", list));
    }

    private ToolResult StartSession(JsonObject a)
    {
        var title = (a.Get("title").Str() ?? "").Trim();
        var minutes = a.Get("minutes").Int() ?? 25;
        var listKey = a.Get("block_list").Str() ?? "all";
        bool block = !string.Equals(listKey, "none", StringComparison.OrdinalIgnoreCase);
        Guid? preset = null;
        if (block && listKey.Trim().Length > 0 && !string.Equals(listKey, "all", StringComparison.OrdinalIgnoreCase)) preset = FindBlock(listKey).Id;
        var task = a.Get("task").Str() is string tk ? FindTask(tk) : null;
        var start = Now();
        var s = new FocusSession { Title = title, TaskId = task?.Id, Start = start, PlannedEnd = start.AddMinutes(minutes), BlockDistractions = block, PresetId = preset };
        Focus.Start(s);
        return R(J.Obj(("started", SessionJson(Focus.Running ?? s))), L.T("بدأ جلسة «%@» لمدة %lld دقيقة", title, minutes));
    }

    private ToolResult PauseSession()
    {
        var s = Focus.Running ?? throw new BlockEdits.Refused("No session is running. / لا توجد جلسة جارية.");
        if (s.IsPaused) throw new BlockEdits.Refused("The session is already paused.");
        Focus.Pause(s.Id, DateTime.Now);
        return R(J.Obj(("paused", SessionJson(Focus.Running ?? s))), L.T("أوقف الجلسة مؤقتًا"));
    }

    private ToolResult ResumeSession()
    {
        if (Focus.Running is not FocusSession s || !s.IsPaused) throw new BlockEdits.Refused("No paused session. / لا توجد جلسة متوقفة.");
        Focus.Resume(s.Id);
        return R(J.Obj(("resumed", SessionJson(Focus.Running ?? s))), L.T("استأنف الجلسة"));
    }

    private ToolResult FinishSession()
    {
        var s = Focus.Running ?? throw new BlockEdits.Refused("No session is running. / لا توجد جلسة جارية.");
        Focus.Finish(s.Id);
        return R(J.Obj(("finished", s.Title)), L.T("أنهى الجلسة «%@»", s.Title));
    }

    // MARK: Prayer

    private DateTime DayArg(JsonObject a)
    {
        if (a.Get("date").Str() is not { Length: > 0 } s) return Now().Date;
        return DateTime.TryParseExact(s, "yyyy-MM-dd", CultureInfo.InvariantCulture, DateTimeStyles.None, out var d) ? d : throw new BlockEdits.Refused("date must be YYYY-MM-DD.");
    }

    private ToolResult PrayerTimes(JsonObject a)
    {
        var day = DayArg(a);
        var occ = Prayers.Occurrences(includeSunrise: true).Where(o => o.Date.Date == day).ToList();
        if (occ.Count == 0)
            return R(J.Obj(("date", day.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)), ("times", new JsonArray()),
                ("note", "No prayer times for this day. The user can set them up in Waqti › Prayer. / لا توجد مواقيت لهذا اليوم.")), L.T("لا توجد مواقيت لهذا اليوم"));
        var evs = Events(day, day.AddDays(1).AddHours(2));
        var t = Now();
        var late = LateMarks();
        var list = occ.Select(o =>
        {
            var x = J.Obj(("prayer", o.Prayer.Raw()), ("name", o.Prayer.LocalizedName()), ("time", Format.Clock(o.Date)));
            if (o.Prayer.IsPrayer())
            {
                var c = PrayerLog.Check(o, evs, Settings.PrayerGrace, t);
                string st = o.Date > t ? "upcoming"
                    : c.Manual == true ? (late.Contains(o.Id) ? "prayed_late" : "prayed_on_time")
                    : c.Manual == false ? "missed"
                    : c.Status switch { CheckStatus.OnTime => "prayed_on_time", CheckStatus.Late => "prayed_late", CheckStatus.Stayed => "missed", _ => "unknown" };
                x["status"] = st;
                x["confirmed_by_user"] = c.Manual != null;
            }
            return (JsonNode?)x;
        });
        var out_ = J.Obj(("date", day.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)), ("city", occ[0].City), ("times", J.Arr(list)));
        if (Prayers.Next(t) is PrayerOccurrence n)
            out_["next"] = J.Obj(("prayer", n.Prayer.LocalizedName()), ("at", Format.Clock(n.Date)), ("minutes_left", (int)(n.Date - t).TotalMinutes));
        return R(out_, L.T("قرأ مواقيت الصلاة"));
    }

    private string LatePath => Path.Combine(Folder, "prayer-late.json");

    /// <summary>prayer-late.json (Mac): ids marked «prayed late»; each is also true in prayer-log.json.</summary>
    private HashSet<string> LateMarks()
    {
        try { return File.Exists(LatePath) ? JsonSerializer.Deserialize<HashSet<string>>(File.ReadAllText(LatePath)) ?? new() : new(); }
        catch { return new(); }
    }

    private ToolResult MarkPrayer(JsonObject a)
    {
        var day = DayArg(a);
        if (PrayerNames.FromRaw(a.Get("prayer").Str() ?? "") is not PrayerName p || !p.IsPrayer()) throw new BlockEdits.Refused("Unknown prayer.");
        var found = Prayers.Occurrences().Where(o => o.Prayer == p && o.Date.Date == day).ToList();
        if (found.Count == 0) throw new BlockEdits.Refused("No time for this prayer on that day. / لا يوجد وقت لهذه الصلاة في ذلك اليوم.");
        var o = found[0];
        if (o.Date > Now()) throw new BlockEdits.Refused("This prayer's time hasn't come yet. / لم يدخل وقت هذه الصلاة بعد.");
        var status = a.Get("status").Str() ?? "";
        bool? prayed = status switch { "on_time" or "late" => true, "missed" => false, _ => null };
        PrayerLog.Set(o, prayed);
        var late = LateMarks();
        bool changed = status == "late" ? late.Add(o.Id) : late.Remove(o.Id);
        if (changed) { try { Paths.WriteAtomic(LatePath, JsonSerializer.Serialize(late.OrderBy(x => x, StringComparer.Ordinal))); } catch { } }
        var summary = status switch
        {
            "on_time" => L.T("سجّل صلاة %@ في وقتها", p.LocalizedName()),
            "late" => L.T("سجّل صلاة %@ متأخرة", p.LocalizedName()),
            "missed" => L.T("سجّل أن صلاة %@ فاتت", p.LocalizedName()),
            _ => L.T("مسح تسجيل صلاة %@", p.LocalizedName()),
        };
        return R(J.Obj(("prayer", p.Raw()), ("date", day.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)), ("status", status)), summary);
    }

    // MARK: Reports

    private ToolResult Report(JsonObject a)
    {
        var t = Now();
        bool week = a.Get("period").Str() == "week";
        var today = WorkDay.Label(t);   // the day begins after Fajr (WorkDay), not at midnight
        var from = WorkDay.Boundary(week ? today.AddDays(-6) : today);
        var evs = Events(from, t);
        double on = 0, off = 0;
        var sessions = Focus.Sessions.Where(s => s.Start >= from && s.Start < t).ToList();
        foreach (var s in sessions)
        {
            var r = FocusRules.Report(s, evs.Where(e => e.End > s.Start && e.Start < s.End));
            on += r.OnTask; off += r.OffTask;
        }
        static int Min(double x) => (int)Math.Round(x / 60);
        static JsonArray Rows(List<ActivityRow> r) => J.Arr(r.Take(6).Select(x => (JsonNode?)J.Obj(("name", x.Title), ("minutes", Min(x.Seconds)))));
        var done = Tasks.Tasks.Where(x => x.CompletedAt is DateTime c && c >= from && c < t).Take(15).Select(x => x.Title);
        var occ = Prayers.Occurrences().Where(o => o.Date >= from && o.Date <= t).ToList();
        var checks = occ.Select(o => PrayerLog.Check(o, evs, Settings.PrayerGrace, t)).ToList();
        var human = evs.Where(e => e.BundleId != "waqt.manual").ToList();
        var out_ = J.Obj(("period", week ? "last 7 days" : "today"), ("from", J.Date(from)), ("to", J.Date(t)),
            ("device_minutes", Min(ActivitySummary.Total(human))), ("focus_sessions", sessions.Count),
            ("focus_minutes", Min(on)), ("distraction_minutes_in_sessions", Min(off)),
            ("top_apps", Rows(ActivitySummary.Applications(human))), ("top_sites", Rows(ActivitySummary.Websites(human))),
            ("tasks_done", J.Strings(done)),
            ("prayers", J.Obj(("total", checks.Count), ("prayed", checks.Count(c => c.Prayed == true)),
                ("on_time", checks.Count(c => c.Manual == true ? !LateMarks().Contains(c.Occurrence.Id) : c.Status == CheckStatus.OnTime)))));
        if (on + off > 0) out_["focus_percent"] = (int)Math.Round(on / (on + off) * 100);
        if (sessions.Count > 0)
            out_["sessions"] = J.Arr(sessions.TakeLast(10).Select(s => (JsonNode?)J.Obj(("title", s.Title), ("start", J.Date(s.Start)),
                ("minutes", Min(s.ActiveTime(now: t).TotalSeconds)), ("rating", s.Rating is int r ? JsonValue.Create(r) : null))));
        return R(out_, week ? L.T("قرأ تقرير الأسبوع") : L.T("قرأ تقرير اليوم"));
    }

    // MARK: Calendar

    private ToolResult CalendarEvents(JsonObject a)
    {
        if (Calendar == null) throw new BlockEdits.Refused("Calendar events need Waqti open. / افتح وقتي أولًا.");
        if (!Calendar.HasFeeds) throw new BlockEdits.Refused("No calendar is added yet. The user can add one by its iCal link in Waqti › Calendar. / لا يوجد تقويم مضاف.");
        var day = DayArg(a);
        var evs = Calendar.Events(day, day.AddDays(1)).OrderBy(e => e.Start).ToList();
        var list = evs.Select(e =>
        {
            var o = J.Obj(("title", e.Title), ("calendar", Calendar.Feed(e.FeedId)?.Name ?? ""), ("all_day", e.AllDay));
            if (!e.AllDay) { o["start"] = Format.Clock(e.Start); o["end"] = Format.Clock(e.End); }
            return (JsonNode?)o;
        });
        return R(J.Obj(("date", day.ToString("yyyy-MM-dd", CultureInfo.InvariantCulture)), ("events", J.Arr(list))), L.T("قرأ أحداث التقويم"));
    }
}
