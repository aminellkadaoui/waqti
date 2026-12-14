using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Focus;
using Waqti.Core.Tasks;
using Waqti.Core.Tracking;
using Xunit;

namespace Waqti.Tests;

public class BlockingTests
{
    public BlockingTests() => L.Load("ar");

    [Fact]
    public void HostsSectionAddedAndRemoved()
    {
        var baseText = "127.0.0.1 localhost\n";
        var on = HostsFile.Render(baseText, new[] { "youtube.com", "youtube.com/shorts" });
        Assert.Contains("0.0.0.0 youtube.com", on);
        Assert.Contains("0.0.0.0 www.youtube.com", on);
        Assert.Contains(":: m.youtube.com", on);
        Assert.DoesNotContain("shorts", on);
        Assert.StartsWith(baseText, on);
        Assert.Contains(HostsFile.Begin, on);
        Assert.Contains(HostsFile.End, on);
        Assert.Equal(baseText, HostsFile.Render(on, Array.Empty<string>()));
        Assert.Equal(on, HostsFile.Render(on, new[] { "youtube.com", "youtube.com/shorts" }));   // stable
    }

    [Fact]
    public void HostsKeepsWindowsLineEndings()
    {
        var baseText = "# Copyright (c) 1993-2009 Microsoft Corp.\r\n127.0.0.1 localhost\r\n";
        var on = HostsFile.RenderCrlf(baseText, new[] { "instagram.com" });
        Assert.StartsWith(baseText, on);
        Assert.DoesNotContain("\r\r", on);
        Assert.Equal(on.Split('\n').Length - 1, on.Split("\r\n").Length - 1);
        Assert.Equal(baseText, HostsFile.RenderCrlf(on, Array.Empty<string>()));
    }

    [Fact]
    public void SiteMatching()
    {
        Assert.True(Sites.Matches("youtube.com", "m.youtube.com", null));
        Assert.False(Sites.Matches("youtube.com", "notyoutube.com", null));
        Assert.True(Sites.Matches("youtube.com/shorts", "youtube.com", "https://www.youtube.com/shorts/abc"));
        Assert.False(Sites.Matches("youtube.com/shorts", "youtube.com", "https://www.youtube.com/watch?v=1"));
        Assert.False(Sites.Matches("youtube.com/shorts", "youtube.com", null));
    }

    [Fact]
    public void NormalizeSite()
    {
        Assert.Equal("youtube.com/shorts", Sites.Normalize("https://www.YouTube.com/shorts/"));
        Assert.Equal("instagram.com", Sites.Normalize("  instagram.com "));
        Assert.Null(Sites.Normalize("hello"));
        Assert.Null(Sites.Normalize("two words.com"));
    }

    [Fact]
    public void WeeklyMerge()
    {
        var cells = new[] { new WeekCell(2, 540), new WeekCell(2, 555), new WeekCell(2, 600) };
        var slots = BlockSchedule.Merged(cells);
        Assert.Equal(new[] { new WeeklySlot { Weekday = 2, Start = 540, End = 570 }, new WeeklySlot { Weekday = 2, Start = 600, End = 615 } }, slots);
        Assert.Equal(3, new BlockSchedule { Slots = slots }.Cells.Count);
    }

    [Fact]
    public void Locks()
    {
        var now = DateTime.Now;
        var l = new BlockLock { Kind = LockKind.Timer, Until = now.AddMinutes(10) };
        Assert.Equal(LockState.Blocked, LockCheck.Check(l, now).State);
        Assert.Equal(LockState.Free, LockCheck.Check(l, now.AddSeconds(601)).State);
        l = new BlockLock { Kind = LockKind.Restart, LockedAt = now };
        Assert.Equal(LockState.Blocked, LockCheck.Check(l, now, now.AddSeconds(-100)).State);
        Assert.Equal(LockState.Free, LockCheck.Check(l, now, now.AddSeconds(100)).State);
        l = new BlockLock { Kind = LockKind.Delay, DelayMinutes = 10, UnlockRequestedAt = now };
        Assert.Equal(LockState.Free, LockCheck.Check(l, now.AddSeconds(601)).State);
        Assert.Equal(LockState.Blocked, LockCheck.Check(l, now.AddSeconds(30)).State);
        l = new BlockLock { Kind = LockKind.RandomText, TextLength = 50 };
        var c = LockCheck.Check(l, now);
        Assert.Equal(LockState.NeedsText, c.State);
        Assert.Equal(50, c.TextLength);
        Assert.Equal(50, LockCheck.RandomText(50).Length);
        l = new BlockLock { Kind = LockKind.Range, RangeStart = 22 * 60, RangeEnd = 23 * 60 };
        Assert.Equal(LockState.Free, LockCheck.Check(l, DateTime.Today.AddHours(22.5)).State);
        Assert.Equal(LockState.Blocked, LockCheck.Check(l, DateTime.Today.AddHours(10)).State);
    }

    private static string TempDir()
    {
        var d = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(d);
        return d;
    }

    [Fact]
    public void PomodoroBreak()
    {
        var dir = TempDir();
        var engine = new BlockEngine(Settings.Load(dir), dir);
        var b = BlockList.New("x");
        b.Enabled = true;
        b.BreakRule = new BreakRule { Kind = BreakKind.Pomodoro, WorkMinutes = 45, RestMinutes = 15 };
        var day = DateTime.Today;
        Assert.False(engine.InBreak(b, day.AddMinutes(30)));
        Assert.True(engine.InBreak(b, day.AddMinutes(50)));
        Assert.False(engine.InBreak(b, day.AddMinutes(61)));
    }

    [Fact]
    public void WeeklyScheduleAndPrayerPause()
    {
        var dir = TempDir();
        var engine = new BlockEngine(Settings.Load(dir), dir);
        var monday = DateTime.Today.AddDays(((int)DayOfWeek.Monday - (int)DateTime.Today.DayOfWeek + 7) % 7);
        var b = BlockList.New("w");
        b.Enabled = true;
        b.Schedule = new BlockSchedule { Mode = ScheduleMode.Weekly, Slots = { new WeeklySlot { Weekday = 2, Start = 9 * 60, End = 12 * 60 } } };
        Assert.True(engine.IsOn(b, monday.AddHours(10)));
        Assert.False(engine.IsOn(b, monday.AddHours(13)));
        b.PrayerPauseMinutes = 15;
        var adhan = monday.AddHours(10);
        engine.Prayers = () => new[] { new Waqti.Core.Prayer.PrayerOccurrence(Waqti.Core.Prayer.PrayerName.Dhuhr, adhan, "x") };
        Assert.False(engine.IsOn(b, adhan.AddMinutes(5)));
        Assert.True(engine.IsOn(b, adhan.AddMinutes(20)));
    }

    [Fact]
    public void BlocksJsonUsesTheMacLayout()
    {
        var b = BlockList.New("Social");
        b.Apps.Add(new BlockedApp { BundleId = "discord.exe", Name = "Discord" });
        b.Lock = new BlockLock { Kind = LockKind.RandomText };
        b.Schedule.CalendarIds.Add("abc");
        var json = JsonSerializer.Serialize(new List<BlockList> { b }, AppleJson.Options);
        Assert.Contains("\"bundleID\":\"discord.exe\"", json);
        Assert.Contains("\"calendarIDs\":[\"abc\"]", json);
        Assert.Contains("\"kind\":\"randomText\"", json);
        Assert.Contains("\"mode\":\"always\"", json);
        Assert.Contains(b.Id.ToString().ToUpperInvariant(), json);
        Assert.DoesNotContain("\"until\"", json);   // nil keys are left out, like Swift
        var back = JsonSerializer.Deserialize<List<BlockList>>(json, AppleJson.Options)!;
        Assert.Equal("discord.exe", back[0].Apps[0].BundleId);
    }

    [Fact]
    public void BlockerStateUsesUnixSeconds()
    {
        var st = new BlockerState { Updated = DateTime.UnixEpoch.AddSeconds(100).ToLocalTime(), Entries = { new BlockerState.Entry { Site = "x.com" } } };
        var text = st.Serialize();
        Assert.Contains("\"updated\":100", text);
        Assert.Equal("x.com", BlockerState.Parse(text)!.Entries[0].Site);
    }
}

public class TaskTests
{
    public TaskTests() => L.Load("ar");

    [Fact]
    public void TasksJsonMatchesTheMacFormat()
    {
        var dir = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        var store = new TaskStore(dir);
        var id = store.Add("قراءة", TaskTemplate.All[0]);
        store.Update(id, t => { t.Status = TaskItemStatus.Done; t.Due = new DateTime(2001, 1, 2, 0, 0, 0, DateTimeKind.Utc).ToLocalTime(); });
        var json = File.ReadAllText(Path.Combine(dir, "tasks.json"));
        using var doc = JsonDocument.Parse(json);
        var t0 = doc.RootElement.GetProperty("tasks")[0];
        Assert.Equal("done", t0.GetProperty("status").GetString());
        Assert.Equal(86400, t0.GetProperty("due").GetDouble(), 3);      // seconds since 2001-01-01 UTC
        Assert.Equal(id.ToString().ToUpperInvariant(), t0.GetProperty("id").GetString());
        Assert.True(t0.TryGetProperty("completedAt", out _));
        Assert.False(t0.TryGetProperty("project", out _));
        Assert.Equal("check", t0.GetProperty("blocks")[2].GetProperty("kind").GetString());
        var view = doc.RootElement.GetProperty("views")[0];
        Assert.Equal(JsonValueKind.Array, view.GetProperty("statuses").ValueKind);
        Assert.Equal("list", view.GetProperty("layout").GetString());

        var again = new TaskStore(dir);
        Assert.Equal(TaskItemStatus.Done, again.Get(id)!.Status);
        Assert.Equal(4, again.Get(id)!.Blocks.Count);
    }

    [Fact]
    public void ViewFilterAndSort()
    {
        var tasks = new List<TaskItem>
        {
            new() { Title = "b", Status = TaskItemStatus.Done, CreatedAt = DateTime.Now.AddMinutes(-3) },
            new() { Title = "a", Status = TaskItemStatus.NotStarted, Due = DateTime.Today, CreatedAt = DateTime.Now.AddMinutes(-2), Project = "العمل" },
            new() { Title = "c", Status = TaskItemStatus.InProgress, Due = DateTime.Today.AddDays(-3), CreatedAt = DateTime.Now.AddMinutes(-1), Blocks = { new TaskBlock { Text = "إبرة" } } },
        };
        var open = new TaskViewConfig { Statuses = new() { TaskItemStatus.NotStarted, TaskItemStatus.InProgress } };
        Assert.Equal(new[] { "c", "a" }, open.Apply(tasks, "").Select(t => t.Title));   // newest first
        Assert.Equal(new[] { "c" }, new TaskViewConfig { Due = DueFilter.Overdue }.Apply(tasks, "").Select(t => t.Title));
        Assert.Equal(new[] { "a" }, new TaskViewConfig { Due = DueFilter.Today }.Apply(tasks, "").Select(t => t.Title));
        Assert.Equal(new[] { "a" }, new TaskViewConfig { Project = "العمل" }.Apply(tasks, "").Select(t => t.Title));
        Assert.Equal(new[] { "c" }, new TaskViewConfig().Apply(tasks, "إبرة").Select(t => t.Title));
        Assert.Equal(new[] { "a", "b", "c" }, new TaskViewConfig { Sort = SortKey.Title, Ascending = true }.Apply(tasks, "").Select(t => t.Title));
    }

    [Fact]
    public void NotionCsvImport()
    {
        var dir = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        var store = new TaskStore(dir);
        int n = store.ImportNotionCsv("﻿Task name,Status,Due date\n\"Edit, then export\",Done,\"December 3, 2026\"\nScript,In progress,\n");
        Assert.Equal(2, n);
        var t = store.Tasks.Single(x => x.Title == "Edit, then export");
        Assert.Equal(TaskItemStatus.Done, t.Status);
        Assert.Equal(new DateTime(2026, 12, 3), t.Due);
    }
}

public class TrackingTests
{
    public TrackingTests() => L.Load("ar");

    private static ActivityEvent Ev(string bundle, DateTime s, double minutes, string? url = null, string title = "") =>
        new() { BundleId = bundle, AppName = bundle, Start = s, End = s.AddMinutes(minutes), Url = url, Title = title };

    [Fact]
    public void DatabaseHasTheMacSchemaAndClipsRanges()
    {
        var path = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"), "activity.sqlite");
        using (var db = new ActivityDb(path))
        {
            var t0 = new DateTime(2026, 12, 12, 10, 0, 0, DateTimeKind.Local);
            var id = db.Insert(Ev("chrome.exe", t0, 1, "https://www.youtube.com/watch?v=1", "YouTube - Google Chrome"));
            db.Extend(id, t0.AddMinutes(30));
            var list = db.Events(t0.AddMinutes(10), t0.AddHours(1));
            Assert.Single(list);
            Assert.Equal(t0.AddMinutes(10), list[0].Start);
            Assert.Equal(t0.AddMinutes(30), list[0].End);
            Assert.Equal("youtube.com", list[0].Domain);
        }
        using var conn = new Microsoft.Data.Sqlite.SqliteConnection("Data Source=" + path);
        conn.Open();
        using var cmd = conn.CreateCommand();
        cmd.CommandText = "SELECT group_concat(name) FROM pragma_table_info('events')";
        Assert.Equal("id,start,end,bundle,app,title,url", cmd.ExecuteScalar() as string);
    }

    [Fact]
    public void SummariesAndDurations()
    {
        var t = DateTime.Today.AddHours(9);
        var evs = new List<ActivityEvent>
        {
            Ev("chrome.exe", t, 30, "https://youtube.com/x"),
            Ev("chrome.exe", t.AddMinutes(30), 2, "https://x.com/y"),
            Ev("code.exe", t.AddMinutes(32), 60, title: "Program.cs"),
        };
        var u = ActivitySummary.Unified(evs);
        Assert.Equal("code.exe", u[0].BundleId);
        Assert.Equal(2, ActivitySummary.Websites(evs).Count);
        Assert.Equal(2, ActivitySummary.Chronological(evs).Count);
        Assert.Equal("1س 32د", Format.Duration(92 * 60));
        Assert.Equal("<1د", Format.Duration(20));
        Assert.Equal("1:05", Format.Countdown(t, t.AddMinutes(65)));
        Assert.Equal("YouTube", Format.CleanWindowTitle("YouTube - Google Chrome", "Google Chrome"));
        var longest = Stats.LongestSession(evs)!.Value;
        Assert.Equal("code.exe", longest.BundleId);
        Assert.Equal(1, Stats.DayCount(DateTime.Today, DateTime.Today.AddDays(1)));
        Assert.Equal(7, Stats.DayCount(DateTime.Today.AddDays(-6), DateTime.Today.AddDays(1)));
    }

    [Fact]
    public void FocusReportCountsWorkAndDistraction()
    {
        var t = DateTime.Today.AddHours(9);
        var s = new FocusSession
        {
            Title = "العمل", Start = t, PlannedEnd = t.AddHours(1),
            WorkApps = { new BlockedApp { BundleId = "writer.exe" } }, Keywords = { "التقرير" }, WorkSites = { "instagram.com" },
            ExcludedSites = new() { "instagram.com/reels" },
        };
        var evs = new List<ActivityEvent>
        {
            Ev("writer.exe", t, 20, title: "التقرير.docx"),
            Ev("writer.exe", t.AddMinutes(20), 10, title: "other.prproj"),
            Ev("chrome.exe", t.AddMinutes(30), 5, "https://www.instagram.com/someone"),
            Ev("chrome.exe", t.AddMinutes(35), 5, "https://www.instagram.com/reels/abc"),
        };
        var r = FocusRules.Report(s, evs);
        Assert.Equal(25 * 60, r.OnTask, 3);
        Assert.Equal(5 * 60, r.OffTask, 3);       // only the excluded reels page is a distraction
        Assert.Equal(10 * 60, r.OtherWork, 3);    // another project in a work app: not this work, not a distraction
        Assert.Equal(20 * 60, r.Away, 3);
        Assert.Equal(83, r.FocusPercent);
    }

    [Fact]
    public void LocalizationFormatsAppleStrings()
    {
        Assert.Equal("a 5 b x", L.Format("a %lld b %@", 5, "x"));
        Assert.Equal("x then 5", L.Format("%2$@ then %1$lld", 5, "x"));
        Assert.Equal("50%", L.Format("%lld%%", 50));
        L.Load("en");
        Assert.Equal("5h 12m", Format.Duration(312 * 60));
        Assert.Equal("Line 3: oops", L.T("السطر %lld: %@", 3, "oops"));
        L.Load("ar");
        Assert.Equal("السطر 3: oops", L.T("السطر %lld: %@", 3, "oops"));
        Assert.Equal("مفتاح غير موجود", L.T("مفتاح غير موجود"));
    }
}
