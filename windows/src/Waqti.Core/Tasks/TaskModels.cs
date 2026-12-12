using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;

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

    public List<TaskItem> Apply(IEnumerable<TaskItem> tasks, string search, DateTime? now = null)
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
        var arr = list.ToList();
        Comparison<TaskItem> cmp = Sort switch
        {
            SortKey.Due => (a, b) => (a.Due ?? DateTime.MaxValue).CompareTo(b.Due ?? DateTime.MaxValue),
            SortKey.Title => (a, b) => string.Compare(a.Title, b.Title, CultureInfo.CurrentCulture, CompareOptions.IgnoreCase),
            SortKey.Status => (a, b) => ((int)a.Status).CompareTo((int)b.Status),
            _ => (a, b) => a.CreatedAt.CompareTo(b.CreatedAt),
        };
        // Stable sort, like Swift's sort(by:) for the cases that matter here.
        var sorted = arr.Select((t, i) => (t, i)).ToList();
        sorted.Sort((x, y) => { int c = cmp(x.t, y.t); if (!Ascending) c = -c; return c != 0 ? c : x.i.CompareTo(y.i); });
        return sorted.Select(x => x.t).ToList();
    }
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

    public TaskStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "tasks.json");
        var f = AppleJson.Load<FileModel>(_path);
        if (f != null)
        {
            Tasks = f.Tasks;
            Projects = f.Projects;
            Views = f.Views.Count == 0 ? DefaultViews() : f.Views;
        }
    }

    public void Save()
    {
        AppleJson.Save(_path, new FileModel { Tasks = Tasks, Projects = Projects, Views = Views }, pretty: true);
        Changed?.Invoke();
    }

    public Guid Add(string title = "", TaskTemplate? template = null, TaskItemStatus status = TaskItemStatus.NotStarted)
    {
        var t = new TaskItem
        {
            Title = title.Length == 0 ? template?.Name ?? "" : title,
            Status = status,
            Blocks = template?.Blocks.Select(b => new TaskBlock { Kind = b.Kind, Text = b.Text, Checked = b.Checked }).ToList() ?? new(),
        };
        Tasks.Add(t);
        Save();
        return t.Id;
    }

    public TaskItem? Get(Guid id) => Tasks.FirstOrDefault(t => t.Id == id);

    public void Update(Guid id, Action<TaskItem> change, bool save = true)
    {
        var t = Get(id);
        if (t == null) return;
        var was = t.Status;
        change(t);
        if (t.Status == TaskItemStatus.Done && was != TaskItemStatus.Done) t.CompletedAt = DateTime.Now;
        if (t.Status != TaskItemStatus.Done) t.CompletedAt = null;
        if (save) Save();
    }

    public void Remove(Guid id) { Tasks.RemoveAll(t => t.Id == id); Save(); }

    /// <summary>Imports a Notion database export (CSV with "Task name", "Status", "Due date" columns).</summary>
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
        int n = 0;
        foreach (var r in rows.Skip(1))
        {
            if (r.Count <= ti || r[ti.Value].Length == 0) continue;
            var t = new TaskItem { Title = r[ti.Value] };
            if (si != null && r.Count > si) t.Status = TaskStatuses.All.FirstOrDefault(s => s.Title() == r[si.Value]);
            if (di != null && r.Count > di && r[di.Value].Length > 0)
            {
                var raw = r[di.Value].Split('(')[0].Trim();
                if (DateTime.TryParseExact(raw, "MMMM d, yyyy", CultureInfo.GetCultureInfo("en-US"), DateTimeStyles.None, out var d)) t.Due = d;
            }
            Tasks.Add(t); n++;
        }
        Save();
        return n;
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
}
