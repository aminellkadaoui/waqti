using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Waqti.Core;
using Waqti.Core.Calendar;
using Waqti.Core.Focus;
using Waqti.Core.Sync;
using Waqti.Core.Tasks;
using Xunit;

namespace Waqti.Tests;

public class SubtaskTests
{
    private static string Dir() => Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));

    [Fact]
    public void SubtasksKeepTheMacKeysAndOrder()
    {
        var dir = Dir();
        var s = new TaskStore(dir);
        var parent = s.Add("قراءة");
        var a = s.AddSubtask(parent, "الفصل الأول")!.Value;
        var b = s.AddSubtask(parent, "الفصل الثاني")!.Value;
        Assert.Equal(new[] { a, b }, s.Subtasks(parent).Select(t => t.Id));
        s.MoveSubtask(b, 0);
        Assert.Equal(new[] { b, a }, s.Subtasks(parent).Select(t => t.Id));
        var json = File.ReadAllText(Path.Combine(dir, "tasks.json"));
        Assert.Contains("\"parentID\"", json);
        Assert.Contains("\"order\"", json);
        Assert.Contains("\"updatedAt\"", json);
        var again = new TaskStore(dir);
        Assert.Equal(parent, again.Get(a)!.ParentId);
    }

    [Fact]
    public void LoopsAndMissingParentsBecomeTopLevel()
    {
        var x = new TaskItem { Title = "x" };
        var y = new TaskItem { Title = "y", ParentId = x.Id };
        x.ParentId = y.Id;                                   // a loop after a sync
        var z = new TaskItem { Title = "z", ParentId = Guid.NewGuid() };   // parent deleted elsewhere
        var h = new TaskHierarchy(new[] { x, y, z });
        Assert.Null(h.Parent(z.Id));
        Assert.True(h.Parent(x.Id) == null || h.Parent(y.Id) == null);
        var rows = new TaskViewConfig().Tree(new[] { x, y, z }, "", new HashSet<Guid>());
        Assert.Equal(3, rows.Count + rows.Where(r => !r.Expanded).Sum(r => r.ChildCount));
    }

    [Fact]
    public void TreeShowsParentOfAMatchDimmed()
    {
        var p = new TaskItem { Title = "مشروع" };
        var c = new TaskItem { Title = "قراءة المصادر", ParentId = p.Id };
        var rows = new TaskViewConfig().Tree(new[] { p, c }, "المصادر", new HashSet<Guid>());
        Assert.Equal(2, rows.Count);
        Assert.True(rows[0].Dimmed);
        Assert.Equal(1, rows[1].Depth);
    }

    [Fact]
    public void CannotNestUnderOwnSubtaskAndDeleteKeepsChildren()
    {
        var s = new TaskStore(Dir());
        var p = s.Add("أ");
        var c = s.AddSubtask(p, "ب")!.Value;
        Assert.False(s.CanNest(p, c));
        Assert.False(s.SetParent(p, c));
        var deleted = new List<Guid>();
        s.Deleted += ids => deleted.AddRange(ids);
        s.Delete(p, withSubtasks: false);
        Assert.Null(s.Get(c)!.ParentId);
        Assert.Equal(new[] { p }, deleted);
    }

    [Fact]
    public void ChecklistLineBecomesASubtask()
    {
        var s = new TaskStore(Dir());
        var id = s.Add("أ");
        var block = new TaskBlock { Kind = BlockKindT.Check, Text = "بند", Checked = true };
        s.Update(id, t => t.Blocks.Add(block));
        var sub = s.ConvertBlockToSubtask(id, block.Id)!.Value;
        Assert.Equal(TaskItemStatus.Done, s.Get(sub)!.Status);
        Assert.Empty(s.Get(id)!.Blocks);
        Assert.True(!s.AllSubtasksDone(id) || s.Get(id)!.Status.IsOpen());
    }

    [Fact]
    public void NotionCsvLinksSubItems()
    {
        var s = new TaskStore(Dir());
        var csv = "Task name,Status,Parent item\nمشروع,Not started,\nخطوة,Done,\"مشروع (https://www.notion.so/abc)\"\n";
        Assert.Equal(2, s.ImportNotionCsv(csv));
        var parent = s.Tasks.First(t => t.Title == "مشروع");
        Assert.Equal(parent.Id, s.Tasks.First(t => t.Title == "خطوة").ParentId);
    }

    [Fact]
    public void UnknownKeysSurviveASave()
    {
        var dir = Dir();
        Directory.CreateDirectory(dir);
        File.WriteAllText(Path.Combine(dir, "tasks.json"),
            "{\"tasks\":[{\"id\":\"" + Guid.NewGuid().ToString().ToUpperInvariant() + "\",\"title\":\"a\",\"status\":\"notStarted\",\"dueHasTime\":false,\"blocks\":[],\"createdAt\":700000000,\"futureKey\":42}],\"projects\":[],\"views\":[]}");
        var s = new TaskStore(dir);
        s.Save();
        Assert.Contains("futureKey", File.ReadAllText(Path.Combine(dir, "tasks.json")));
    }
}

public class SyncMergeTests
{
    private static TaskItem T(string title, DateTime? updated = null) => new() { Title = title, UpdatedAt = updated };

    private static List<TaskItem> Merge(List<TaskItem> local, List<TaskItem> remote, Dictionary<Guid, string> b, HashSet<Guid>? deleted = null) =>
        SyncMerge.Merge(local, DateTime.Now, remote, DateTime.Now, b, deleted ?? new(), t => t.Id, t => t.UpdatedAt);

    [Fact]
    public void FingerprintIgnoresUpdatedAt()
    {
        var a = T("قراءة", DateTime.Now);
        var json = JsonSerializer.Serialize(a, AppleJson.Options);
        var b = JsonSerializer.Deserialize<TaskItem>(json, AppleJson.Options)!;
        b.UpdatedAt = DateTime.Now.AddHours(1);
        Assert.Equal(SyncMerge.ContentFingerprint(a), SyncMerge.ContentFingerprint(b));
    }

    [Fact]
    public void OneSideChangedWins()
    {
        var a = T("قراءة");
        var baseFp = SyncMerge.Base(new[] { a }, t => t.Id);
        var remote = JsonSerializer.Deserialize<TaskItem>(JsonSerializer.Serialize(a, AppleJson.Options), AppleJson.Options)!;
        remote.Title = "قراءة الكتاب";
        var r = Merge(new() { a }, new() { remote }, baseFp);
        Assert.Equal("قراءة الكتاب", Assert.Single(r).Title);
    }

    [Fact]
    public void BothChangedNewerWins()
    {
        var a = T("رياضة");
        var baseFp = SyncMerge.Base(new[] { a }, t => t.Id);
        var local = JsonSerializer.Deserialize<TaskItem>(JsonSerializer.Serialize(a, AppleJson.Options), AppleJson.Options)!;
        var remote = JsonSerializer.Deserialize<TaskItem>(JsonSerializer.Serialize(a, AppleJson.Options), AppleJson.Options)!;
        local.Title = "هنا"; local.UpdatedAt = DateTime.Now.AddMinutes(-5);
        remote.Title = "هناك"; remote.UpdatedAt = DateTime.Now;
        Assert.Equal("هناك", Assert.Single(Merge(new() { local }, new() { remote }, baseFp)).Title);
    }

    [Fact]
    public void DeletesAndEdits()
    {
        var kept = T("اجتماع الفريق");
        var goneRemote = T("قراءة");
        var baseFp = SyncMerge.Base(new[] { kept, goneRemote }, t => t.Id);
        // Deleted on the iPhone and unchanged here: gone.
        var r = Merge(new() { kept, goneRemote }, new() { kept }, baseFp);
        Assert.Single(r);
        // Deleted here: the folder copy doesn't bring it back.
        var r2 = Merge(new() { kept }, new() { kept, goneRemote }, baseFp, new() { goneRemote.Id });
        Assert.Single(r2);
        // New on the iPhone: added.
        var fresh = T("رياضة");
        Assert.Equal(2, Merge(new() { kept }, new() { kept, fresh }, baseFp).Count);
    }

    [Fact]
    public void FolderSyncWritesAndReadsBack()
    {
        var data = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        var folder = Path.Combine(data, "cloud");
        Directory.CreateDirectory(folder);
        var settings = Settings.Load(data);
        var tasks = new TaskStore(data);
        var focus = new FocusStore(data);
        tasks.Add("قراءة");
        var sync = new SyncFolder(settings, tasks, focus, (_, _) => new List<Waqti.Core.Tracking.ActivityEvent>(), data);
        sync.SetFolder(folder);
        Assert.Null(sync.Status);
        Assert.True(File.Exists(Path.Combine(folder, "tasks.json")));
        Assert.True(File.Exists(Path.Combine(folder, "sessions.json")));
        Assert.True(File.Exists(Path.Combine(folder, "summary.json")));
        // The iPhone adds a task in the folder.
        var remote = JsonSerializer.Deserialize<TaskStore.FileModel>(File.ReadAllText(Path.Combine(folder, "tasks.json")), AppleJson.Options)!;
        remote.Tasks.Add(new TaskItem { Title = "رياضة", UpdatedAt = DateTime.Now });
        File.WriteAllText(Path.Combine(folder, "tasks.json"), JsonSerializer.Serialize(remote, AppleJson.Options));
        sync.Sync();
        Assert.Contains(tasks.Tasks, t => t.Title == "رياضة");
        Assert.NotNull(settings.SyncLastSync);
    }

    [Fact]
    public void UnreadableFolderFileIsNotOverwritten()
    {
        var data = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        var folder = Path.Combine(data, "cloud");
        Directory.CreateDirectory(folder);
        File.WriteAllText(Path.Combine(folder, "tasks.json"), "{ not json");
        var settings = Settings.Load(data);
        var sync = new SyncFolder(settings, new TaskStore(data), new FocusStore(data), (_, _) => new List<Waqti.Core.Tracking.ActivityEvent>(), data);
        sync.SetFolder(folder);
        Assert.NotNull(sync.Status);
        Assert.Equal("{ not json", File.ReadAllText(Path.Combine(folder, "tasks.json")));
    }
}

public class EventWorkTests
{
    private static CalEvent Ev(string title, DateTime start, DateTime end, string uid = "u1") => new("feed", title, start, end, false, null, uid);

    [Fact]
    public void RuleForPrefersThisEventThenTitle()
    {
        var dir = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        var store = new EventWorkStore(dir);
        var e = Ev("اجتماع الفريق", DateTime.Now.AddMinutes(-5), DateTime.Now.AddMinutes(30));
        store.Set(new EventWork { Key = EventWork.KeyFor(e, EventWorkScope.SameTitle), Scope = EventWorkScope.SameTitle, Keywords = { "خطة" } });
        Assert.Equal("خطة", store.RuleFor(e)!.Keywords[0]);
        store.Set(new EventWork { Key = EventWork.KeyFor(e, EventWorkScope.ThisEvent), Scope = EventWorkScope.ThisEvent, Keywords = { "محضر" } });
        Assert.Equal("محضر", store.RuleFor(e)!.Keywords[0]);
        Assert.Contains("\"scope\":\"thisEvent\"", File.ReadAllText(Path.Combine(dir, "event-work.json")));
        // Empty rules are not kept.
        store.Set(new EventWork { Key = "title:x" });
        Assert.DoesNotContain(store.Rules, r => r.Key == "title:x");
    }

    [Fact]
    public void AnEventStartsOneSessionOnce()
    {
        var store = new EventWorkStore(Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N")));
        var now = DateTime.Now;
        var e = Ev("قراءة", now.AddMinutes(-10), now.AddMinutes(20));
        store.Set(new EventWork { Key = EventWork.KeyFor(e, EventWorkScope.SameTitle), WorkSites = { "wikipedia.org" }, BlockDistractions = true });
        var s = store.SessionToStart(new[] { e }, false, now);
        Assert.NotNull(s);
        Assert.Equal("قراءة", s!.Title);
        Assert.Equal(e.End, s.PlannedEnd);
        Assert.True(s.Start >= now.AddSeconds(-61));
        Assert.Null(store.SessionToStart(new[] { e }, false, now));
        Assert.Null(store.SessionToStart(new[] { Ev("قراءة", now.AddMinutes(-1), now.AddMinutes(9), "u2") }, true, now));
    }

    [Fact]
    public void WorkPresetsRoundTrip()
    {
        var dir = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        var p = new WorkPresetStore(dir);
        p.Put(new WorkPreset { Name = "الكتابة", Sites = { "docs.google.com" }, Keywords = "التقرير" });
        p.Put(new WorkPreset { Name = "الكتابة", Sites = { "wikipedia.org" } });
        var again = new WorkPresetStore(dir);
        Assert.Equal("wikipedia.org", Assert.Single(again.Presets).Sites[0]);
    }
}

public class WhatsNewTests
{
    [Fact]
    public void ShownOncePerNewVersion()
    {
        Assert.False(UpdateLogic.ShouldShowWhatsNew(null, "1.2.0", onboarded: false));
        Assert.True(UpdateLogic.ShouldShowWhatsNew(null, "1.2.0", onboarded: true));
        Assert.True(UpdateLogic.ShouldShowWhatsNew("1.1.9", "1.2.0", onboarded: true));
        Assert.False(UpdateLogic.ShouldShowWhatsNew("1.2.0", "1.2.0", onboarded: true));
        Assert.True(UpdateLogic.IsNewer("v0.2.10", "0.2.9"));
    }
}
