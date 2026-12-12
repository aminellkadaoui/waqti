using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Text.Json.Serialization;

namespace Waqti.Core.Tasks;

/// <summary>Notion-style task database («المهام»), kept in tasks.json — the same file format as the Mac app.</summary>
public enum TaskItemStatus { NotStarted, InProgress, Postponed, Done }

public static class TaskStatuses
{
    public static readonly TaskItemStatus[] All = { TaskItemStatus.NotStarted, TaskItemStatus.InProgress, TaskItemStatus.Postponed, TaskItemStatus.Done };

    public static string Title(this TaskItemStatus s) => s switch
    {
        TaskItemStatus.NotStarted => "Not started",
        TaskItemStatus.InProgress => "In progress",
        TaskItemStatus.Postponed => "مؤجل",
        _ => "Done",
    };

    /// <summary>Same colours as the Notion database: grey, blue, red, green (macOS system colours, dark mode).</summary>
    public static string Color(this TaskItemStatus s) => s switch
    {
        TaskItemStatus.NotStarted => "#98989D",
        TaskItemStatus.InProgress => "#0A84FF",
        TaskItemStatus.Postponed => "#FF453A",
        _ => "#30D158",
    };

    public static bool IsOpen(this TaskItemStatus s) => s != TaskItemStatus.Done;
}

public enum BlockKindT { Text, Check }

public sealed class TaskBlock
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public BlockKindT Kind { get; set; }
    public string Text { get; set; } = "";
    public bool Checked { get; set; }
}

public sealed class TaskItem
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Title { get; set; } = "";
    public TaskItemStatus Status { get; set; } = TaskItemStatus.NotStarted;
    public DateTime? Due { get; set; }
    public bool DueHasTime { get; set; }
    public string? Project { get; set; }
    public List<TaskBlock> Blocks { get; set; } = new();
    public DateTime CreatedAt { get; set; } = DateTime.Now;
    public DateTime? CompletedAt { get; set; }
    /// <summary>When this task last changed (iPhone sync; optional, Mac key).</summary>
    public DateTime? UpdatedAt { get; set; }
    /// <summary>The calendar event this task is planned in (Mac key eventID).</summary>
    [JsonPropertyName("eventID")] public string? EventId { get; set; }
    /// <summary>The task this one is a sub-task of (Mac key parentID).</summary>
    [JsonPropertyName("parentID")] public Guid? ParentId { get; set; }
    /// <summary>Position among its parent's sub-tasks.</summary>
    public double? Order { get; set; }
    /// <summary>Keys from a newer app, kept when saving.</summary>
    [JsonExtensionData] public Dictionary<string, System.Text.Json.JsonElement>? Extra { get; set; }

    public (int done, int total)? ChecklistProgress
    {
        get
        {
            var checks = Blocks.Where(b => b.Kind == BlockKindT.Check && b.Text.Length > 0).ToList();
            return checks.Count == 0 ? null : (checks.Count(c => c.Checked), checks.Count);
        }
    }
}

public enum TaskLayout { List, Table, Board }
public enum DueFilter { Any, Today, Week, Overdue, None }
public enum SortKey { Created, Due, Title, Status }

/// <summary>A saved view, like a Notion database view tab.</summary>
public sealed class TaskViewConfig
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public TaskLayout Layout { get; set; } = TaskLayout.List;
    public HashSet<TaskItemStatus> Statuses { get; set; } = new(TaskStatuses.All);
    public string? Project { get; set; }
    public DueFilter Due { get; set; } = DueFilter.Any;
    public SortKey Sort { get; set; } = SortKey.Created;
    public bool Ascending { get; set; }

    public bool FilterActive => Statuses.Count != TaskStatuses.All.Length || Project != null || Due != DueFilter.Any;

    public List<TaskItem> Apply(IEnumerable<TaskItem> tasks, string search, DateTime? now = null) => Sorted(Filter(tasks, search, now));

    /// <summary>Tasks that match the filters and the search themselves (no sorting).</summary>
    public List<TaskItem> Filter(IEnumerable<TaskItem> tasks, string search, DateTime? now = null)
    {
        var n = now ?? DateTime.Now;
        var list = tasks.Where(t => Statuses.Contains(t.Status));
        if (Project != null) list = list.Where(t => t.Project == Project);
        var weekStart = n.Date.AddDays(-(int)n.DayOfWeek);
        list = Due switch
        {
            DueFilter.Today => list.Where(t => t.Due?.Date == n.Date),
            DueFilter.Week => list.Where(t => t.Due is DateTime d && d >= weekStart && d < weekStart.AddDays(7)),
            DueFilter.Overdue => list.Where(t => t.Status.IsOpen() && t.Due is DateTime d && d < n.Date),
            DueFilter.None => list.Where(t => t.Due == null),
            _ => list,
        };
        var q = search.Trim();
        if (q.Length > 0)
            list = list.Where(t => t.Title.Contains(q, StringComparison.CurrentCultureIgnoreCase) ||
                                   t.Blocks.Any(b => b.Text.Contains(q, StringComparison.CurrentCultureIgnoreCase)));
        return list.ToList();
    }

    /// <summary>Sort order of this view (stable, used inside each level of the tree too).</summary>
    public List<TaskItem> Sorted(IEnumerable<TaskItem> items)
    {
        Comparison<TaskItem> cmp = Sort switch
        {
            SortKey.Due => (a, b) => (a.Due ?? DateTime.MaxValue).CompareTo(b.Due ?? DateTime.MaxValue),
            SortKey.Title => (a, b) => string.Compare(a.Title, b.Title, CultureInfo.CurrentCulture, CompareOptions.IgnoreCase),
            SortKey.Status => (a, b) => ((int)a.Status).CompareTo((int)b.Status),
            _ => (a, b) => a.CreatedAt.CompareTo(b.CreatedAt),
        };
        var sorted = items.Select((t, i) => (t, i)).ToList();
        sorted.Sort((x, y) => { int c = cmp(x.t, y.t); if (!Ascending) c = -c; return c != 0 ? c : x.i.CompareTo(y.i); });
        return sorted.Select(x => x.t).ToList();
    }

    /// <summary>Rows for the list and table: sub-tasks indented under their parent, sorted inside each level. A sub-task
    /// that matches is shown under its parent; a parent shown only for its sub-tasks is dimmed.</summary>
    public List<TaskTreeRow> Tree(IReadOnlyList<TaskItem> tasks, string search, ISet<Guid> expanded, DateTime? now = null)
    {
        var h = new TaskHierarchy(tasks);
        var matched = Filter(tasks, search, now).Select(t => t.Id).ToHashSet();
        var visible = new HashSet<Guid>(matched);
        foreach (var id in matched) visible.UnionWith(h.Ancestors(id));
        bool searching = search.Trim().Length > 0;
        var out_ = new List<TaskTreeRow>();
        void Walk(IEnumerable<TaskItem> items, int depth)
        {
            foreach (var t in Sorted(items))
            {
                var all = h.Children(t.Id);
                var kids = all.Where(k => visible.Contains(k.Id)).ToList();
                bool dimmed = !matched.Contains(t.Id);
                bool open = kids.Count > 0 && (expanded.Contains(t.Id) || dimmed || searching);
                out_.Add(new TaskTreeRow(t, depth, dimmed, all.Count, all.Count(k => k.Status == TaskItemStatus.Done), kids.Count > 0, open));
                if (open) Walk(kids, depth + 1);
            }
        }
        Walk(tasks.Where(t => visible.Contains(t.Id) && h.Parent(t.Id) == null), 0);
        return out_;
    }
}

/// <summary>One row of the list/table tree.</summary>
public sealed record TaskTreeRow(TaskItem Task, int Depth, bool Dimmed, int ChildCount, int DoneCount, bool CanExpand, bool Expanded)
{
    public bool HasChildren => ChildCount > 0;
}

/// <summary>Parent/child links of a task list. A parent that no longer exists, or a loop (possible after a sync
/// between two devices), makes the task top-level, so nothing is ever hidden.</summary>
public sealed class TaskHierarchy
{
    private readonly Dictionary<Guid, TaskItem> _byId = new();
    private readonly Dictionary<Guid, List<TaskItem>> _kids = new();
    private readonly Dictionary<Guid, Guid> _parent = new();

    public TaskHierarchy(IEnumerable<TaskItem> tasks)
    {
        var list = tasks.ToList();
        foreach (var t in list) _byId.TryAdd(t.Id, t);
        foreach (var t in list)
        {
            if (t.ParentId is not Guid p || !_byId.ContainsKey(p) || p == t.Id) continue;
            var seen = new HashSet<Guid> { t.Id };
            Guid? cur = p; bool ok = true;
            while (cur is Guid c)
            {
                if (!seen.Add(c)) { ok = false; break; }
                cur = _byId.TryGetValue(c, out var ct) && ct.ParentId is Guid cp && _byId.ContainsKey(cp) ? cp : null;
            }
            if (ok) _parent[t.Id] = p;
        }
        foreach (var t in list) if (_parent.TryGetValue(t.Id, out var p)) { if (!_kids.TryGetValue(p, out var l)) _kids[p] = l = new(); l.Add(t); }
        foreach (var k in _kids.Keys.ToList())
            _kids[k] = _kids[k].Select((t, i) => (t, i)).OrderBy(x => x.t.Order ?? x.i).ThenBy(x => x.i).Select(x => x.t).ToList();
    }

    public Guid? Parent(Guid id) => _parent.TryGetValue(id, out var p) ? p : null;
    /// <summary>Direct sub-tasks, in their saved order.</summary>
    public List<TaskItem> Children(Guid id) => _kids.TryGetValue(id, out var l) ? l : new();
    public List<Guid> Ancestors(Guid id)
    {
        var out_ = new List<Guid>();
        Guid? cur = Parent(id);
        while (cur is Guid c && !out_.Contains(c)) { out_.Add(c); cur = Parent(c); }
        return out_;
    }
    public List<Guid> Descendants(Guid id)
    {
        var out_ = new List<Guid>();
        var stack = new Stack<Guid>(); stack.Push(id);
        while (stack.Count > 0) foreach (var k in Children(stack.Pop())) if (!out_.Contains(k.Id)) { out_.Add(k.Id); stack.Push(k.Id); }
        return out_;
    }
    public TaskItem? Task(Guid id) => _byId.TryGetValue(id, out var t) ? t : null;
}

public sealed class TaskTemplate
{
    public string Name { get; init; } = "";
    public List<TaskBlock> Blocks { get; init; } = new();

    public static IReadOnlyList<TaskTemplate> All => new[]
    {
        new TaskTemplate { Name = L.T("الدراسة"), Blocks = { T(L.T("الدرس")), C(), C(), C() } },
        new TaskTemplate { Name = L.T("الكتابة"), Blocks = { T(L.T("الفكرة")), T(L.T("المسودة")), C(), C() } },
        new TaskTemplate { Name = L.T("البحث"), Blocks = { T(L.T("السؤال")), T(L.T("المصادر")), C() } },
        new TaskTemplate { Name = L.T("العمل العميق"), Blocks = { T(L.T("الهدف")), C(), C() } },
    };

    private static TaskBlock T(string s) => new() { Kind = BlockKindT.Text, Text = s };
    private static TaskBlock C() => new() { Kind = BlockKindT.Check };
}

public sealed class TaskStore
{
    public List<TaskItem> Tasks { get; private set; } = new();
    public List<string> Projects { get; set; } = new() { L.T("العمل"), L.T("الدراسة"), L.T("شخصي") };
    public List<TaskViewConfig> Views { get; set; } = DefaultViews();
    public event Action? Changed;
    /// <summary>A change made here (not a sync result): the sync folder syncs soon after.</summary>
    public event Action? LocalChange;
    /// <summary>Tasks deleted here, so a sync doesn't bring them back from the iPhone's copy.</summary>
    public event Action<IReadOnlyCollection<Guid>>? Deleted;
    private readonly string _path;

    public static List<TaskViewConfig> DefaultViews() => new()
    {
        new TaskViewConfig { Name = L.T("لم تُنجز بعد"), Statuses = new() { TaskItemStatus.NotStarted, TaskItemStatus.InProgress } },
        new TaskViewConfig { Name = "To Do", Sort = SortKey.Status, Ascending = true },
        new TaskViewConfig { Name = "Done", Statuses = new() { TaskItemStatus.Done } },
        new TaskViewConfig { Name = L.T("اللوحة"), Layout = TaskLayout.Board },
    };

    public sealed class FileModel
    {
        public List<TaskItem> Tasks { get; set; } = new();
        public List<string> Projects { get; set; } = new();
        public List<TaskViewConfig> Views { get; set; } = new();
    }

    public string FilePath => _path;

    public TaskStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "tasks.json");
        var f = AppleJson.Load<FileModel>(_path);
        if (f == null && File.Exists(_path)) Focus.Backup.KeepDamaged(_path);
        if (f != null)
        {
            Tasks = f.Tasks ?? new();
            Projects = f.Projects ?? new();
            Views = f.Views == null || f.Views.Count == 0 ? DefaultViews() : f.Views;
        }
    }

    public FileModel File_ => new() { Tasks = Tasks, Projects = Projects, Views = Views };

    public void Save()
    {
        AppleJson.Save(_path, File_, pretty: true);
        Changed?.Invoke();
        LocalChange?.Invoke();
    }

    /// <summary>Replaces everything with the result of a sync, in one save (not counted as a local change).</summary>
    public void Replace(FileModel f)
    {
        Tasks = f.Tasks;
        Projects = f.Projects;
        Views = f.Views.Count == 0 ? DefaultViews() : f.Views;
        AppleJson.Save(_path, File_, pretty: true);
        Changed?.Invoke();
    }

    public Guid Add(string title = "", TaskTemplate? template = null, TaskItemStatus status = TaskItemStatus.NotStarted)
    {
        var t = new TaskItem
        {
            Title = title.Length == 0 ? template?.Name ?? "" : title,
            Status = status,
            Blocks = template?.Blocks.Select(b => new TaskBlock { Kind = b.Kind, Text = b.Text, Checked = b.Checked }).ToList() ?? new(),
            UpdatedAt = DateTime.Now,
        };
        if (status == TaskItemStatus.Done) t.CompletedAt = DateTime.Now;
        Tasks.Add(t);
        Save();
        return t.Id;
    }

    public TaskItem? Get(Guid id) => Tasks.FirstOrDefault(t => t.Id == id);

    private static string Snapshot(TaskItem t) => System.Text.Json.JsonSerializer.Serialize(t, AppleJson.Options);

    public void Update(Guid id, Action<TaskItem> change, bool save = true)
    {
        var t = Get(id);
        if (t == null) return;
        var before = Snapshot(t);
        var was = t.Status;
        change(t);
        if (t.Status == TaskItemStatus.Done && was != TaskItemStatus.Done) t.CompletedAt = DateTime.Now;
        if (t.Status != TaskItemStatus.Done) t.CompletedAt = null;
        if (Snapshot(t) == before) return;
        t.UpdatedAt = DateTime.Now;
        if (save) Save();
    }

    /// <summary>Deletes a task. Its sub-tasks are deleted too (`withSubtasks`) or kept as top-level tasks.</summary>
    public void Delete(Guid id, bool withSubtasks = false)
    {
        var h = Hierarchy;
        var gone = new HashSet<Guid> { id };
        if (withSubtasks) gone.UnionWith(h.Descendants(id));
        Tasks.RemoveAll(t => gone.Contains(t.Id));
        var now = DateTime.Now;
        foreach (var t in Tasks.Where(t => t.ParentId is Guid p && gone.Contains(p))) { t.ParentId = null; t.Order = null; t.UpdatedAt = now; }
        Deleted?.Invoke(gone);
        Save();
    }

    public void Remove(Guid id) => Delete(id);

    // MARK: Sub-tasks

    public TaskHierarchy Hierarchy => new(Tasks);
    public List<TaskItem> Subtasks(Guid id) => Hierarchy.Children(id);

    public (int done, int total)? SubtaskProgress(Guid id)
    {
        var k = Subtasks(id);
        return k.Count == 0 ? null : (k.Count(x => x.Status == TaskItemStatus.Done), k.Count);
    }

    /// <summary>True when the task has sub-tasks, all done, and is itself still open.</summary>
    public bool AllSubtasksDone(Guid id) =>
        Get(id) is { } t && t.Status.IsOpen() && SubtaskProgress(id) is { } p && p.done == p.total;

    /// <summary>Whether `id` may become a sub-task of `parent` (not itself, not one of its own sub-tasks).</summary>
    public bool CanNest(Guid id, Guid parent) => id != parent && Get(parent) != null && !Hierarchy.Descendants(id).Contains(parent);

    /// <summary>Adds a sub-task at the end of the parent's list; it takes the parent's project.</summary>
    public Guid? AddSubtask(Guid parent, string title = "", TaskItemStatus status = TaskItemStatus.NotStarted)
    {
        if (Get(parent) is not { } p) return null;
        var t = new TaskItem { Title = title, Status = status, Project = p.Project, ParentId = parent, Order = NextOrder(parent), UpdatedAt = DateTime.Now };
        if (status == TaskItemStatus.Done) t.CompletedAt = DateTime.Now;
        Tasks.Add(t);
        Save();
        return t.Id;
    }

    /// <summary>Makes `id` a sub-task of `parent`, or a top-level task with null. Refuses loops.</summary>
    public bool SetParent(Guid id, Guid? parent)
    {
        if (parent is Guid p)
        {
            if (!CanNest(id, p)) return false;
            var o = NextOrder(p);
            Update(id, x => { x.ParentId = p; x.Order = o; });
        }
        else Update(id, x => { x.ParentId = null; x.Order = null; });
        return true;
    }

    /// <summary>Moves a sub-task to `index` among its parent's sub-tasks.</summary>
    public void MoveSubtask(Guid id, int index)
    {
        if (Hierarchy.Parent(id) is not Guid p) return;
        var ids = Subtasks(p).Select(x => x.Id).ToList();
        int from = ids.IndexOf(id);
        if (from < 0) return;
        ids.RemoveAt(from);
        ids.Insert(Math.Max(0, Math.Min(index, ids.Count)), id);
        for (int i = 0; i < ids.Count; i++) { var o = (double)i; Update(ids[i], x => x.Order = o, save: false); }
        Save();
    }

    /// <summary>Turns a checklist line into a real sub-task (same text, done if it was ticked).</summary>
    public Guid? ConvertBlockToSubtask(Guid taskId, Guid block)
    {
        if (Get(taskId)?.Blocks.FirstOrDefault(b => b.Id == block) is not { } b) return null;
        var id = AddSubtask(taskId, b.Text, b.Checked ? TaskItemStatus.Done : TaskItemStatus.NotStarted);
        Update(taskId, x => x.Blocks.RemoveAll(y => y.Id == block));
        return id;
    }

    private double NextOrder(Guid parent)
    {
        var k = Subtasks(parent);
        return (k.Select((t, i) => t.Order ?? i).DefaultIfEmpty(-1).Max()) + 1;
    }

    /// <summary>Imports a Notion database export (CSV with "Task name", "Status", "Due date" columns, and the
    /// "Parent item" / "Sub-items" relations for sub-tasks).</summary>
    public int ImportNotionCsv(string text)
    {
        var rows = Csv.Parse(text);
        if (rows.Count == 0) return 0;
        var header = rows[0];
        int? Col(params string[] names)
        {
            for (int i = 0; i < header.Count; i++)
                if (names.Any(n => string.Equals(header[i].Trim(), n, StringComparison.OrdinalIgnoreCase))) return i;
            return null;
        }
        var ti = Col("Task name", "Name", "الاسم", "المهمة");
        if (ti == null) return 0;
        var si = Col("Status", "الحالة");
        var di = Col("Due date", "Due", "التاريخ");
        var pi = Col("Parent item", "Parent task", "المهمة الرئيسية");
        var ci = Col("Sub-items", "Sub-tasks", "المهام الفرعية");
        var added = new List<TaskItem>();
        var links = new List<(string child, string parent)>();
        foreach (var r in rows.Skip(1))
        {
            if (r.Count <= ti || r[ti.Value].Length == 0) continue;
            var t = new TaskItem { Title = r[ti.Value], UpdatedAt = DateTime.Now };
            if (si != null && r.Count > si) t.Status = TaskStatuses.All.FirstOrDefault(s => s.Title() == r[si.Value]);
            if (di != null && r.Count > di && r[di.Value].Length > 0)
            {
                var raw = r[di.Value].Split('(')[0].Trim();
                if (DateTime.TryParseExact(raw, "MMMM d, yyyy", CultureInfo.GetCultureInfo("en-US"), DateTimeStyles.None, out var d)) t.Due = d;
            }
            if (t.Status == TaskItemStatus.Done) t.CompletedAt = t.UpdatedAt;
            if (pi != null && r.Count > pi && Csv.RelationTitles(r[pi.Value]).FirstOrDefault() is string p) links.Add((t.Title, p));
            if (ci != null && r.Count > ci) foreach (var c in Csv.RelationTitles(r[ci.Value])) links.Add((c, t.Title));
            added.Add(t);
        }
        var byTitle = new Dictionary<string, Guid>();
        foreach (var t in added) byTitle.TryAdd(t.Title, t.Id);
        var parentOf = new Dictionary<Guid, Guid>();
        foreach (var (child, parent) in links)
        {
            if (!byTitle.TryGetValue(child, out var c) || !byTitle.TryGetValue(parent, out var p) || c == p || parentOf.ContainsKey(c)) continue;
            Guid? up = p; bool loop = false;
            while (up is Guid u) { if (u == c) { loop = true; break; } up = parentOf.TryGetValue(u, out var nx) ? nx : null; }
            if (!loop) parentOf[c] = p;
        }
        var order = new Dictionary<Guid, double>();
        foreach (var t in added)
            if (parentOf.TryGetValue(t.Id, out var p))
            {
                t.ParentId = p;
                t.Order = order.GetValueOrDefault(p);
                order[p] = t.Order.Value + 1;
            }
        Tasks.AddRange(added);
        Save();
        return added.Count;
    }
}

/// <summary>Small RFC-4180 CSV reader (quoted fields, commas and new lines inside quotes).</summary>
public static class Csv
{
    public static List<List<string>> Parse(string s)
    {
        var rows = new List<List<string>>();
        var row = new List<string>();
        var field = new System.Text.StringBuilder();
        bool quoted = false;
        s = s.Replace("﻿", "");
        for (int i = 0; i < s.Length; i++)
        {
            char c = s[i];
            if (quoted)
            {
                if (c == '"')
                {
                    if (i + 1 < s.Length && s[i + 1] == '"') { field.Append('"'); i++; }
                    else quoted = false;
                }
                else field.Append(c);
            }
            else if (c == '"') quoted = true;
            else if (c == ',') { row.Add(field.ToString()); field.Clear(); }
            else if (c == '\n') { row.Add(field.ToString()); rows.Add(row); row = new(); field.Clear(); }
            else if (c != '\r') field.Append(c);
        }
        if (field.Length > 0 || row.Count > 0) { row.Add(field.ToString()); rows.Add(row); }
        return rows;
    }

    /// <summary>Titles in a Notion relation cell: "Title (https://www.notion.so/…), Other (https://…)", or plain "A, B".</summary>
    public static List<string> RelationTitles(string cell)
    {
        var s = cell.Trim();
        if (s.Length == 0) return new();
        var re = new System.Text.RegularExpressions.Regex(@"\s*(.+?)\s*\((?:https?://|www\.notion)[^)]*\)\s*(?:,|$)");
        var found = re.Matches(s).Select(m => m.Groups[1].Value).ToList();
        if (found.Count > 0) return found.Select(f => { try { return Uri.UnescapeDataString(f); } catch { return f; } }).ToList();
        return s.Split(',').Select(x => x.Trim()).Where(x => x.Length > 0).ToList();
    }
}
