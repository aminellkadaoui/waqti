using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Waqti.Core;
using Waqti.Core.Focus;
using Waqti.Core.Blocking;
using Waqti.Core.Tracking;
using Xunit;

namespace Waqti.Tests;

public class TrackingParityTests
{
    private static readonly DateTime T0 = new(2026, 3, 2, 9, 0, 0);

    private static ActivityEvent Ev(string bundle, DateTime start, double minutes, string? url = null, string title = "", string? app = null) =>
        new() { BundleId = bundle, AppName = app ?? bundle, Start = start, End = start.AddMinutes(minutes), Url = url, Title = title };

    private static ActivityEvent Manual(string name, DateTime start, double minutes, string note = "") =>
        new() { BundleId = ActivityLabels.ManualBundle, AppName = name, Start = start, End = start.AddMinutes(minutes), Title = note };

    // MARK: Labels

    [Fact]
    public void LabelLookupNewestWinsAndManualIsNeverLabelled()
    {
        var labels = new ActivityLabels((string?)null);
        var e = Ev("reader.exe", T0, 20);
        labels.Set(LabelKind.Distraction, new[] { new LabelSpan("reader.exe", T0, T0.AddHours(1)) }, now: T0);
        labels.Set(LabelKind.Work, new[] { new LabelSpan(null, T0, T0.AddMinutes(30)) }, now: T0.AddMinutes(1));
        Assert.Equal(LabelKind.Work, labels.Label(e));
        Assert.Null(labels.Label(Manual("مشي", T0, 10)));
        // A site label matches its subdomains, not another program.
        labels.Set(LabelKind.Distraction, new[] { new LabelSpan("example.com", T0.AddHours(2), T0.AddHours(3)) }, now: T0.AddMinutes(2));
        Assert.Equal(LabelKind.Distraction, labels.Label(Ev("browser.exe", T0.AddHours(2), 5, "https://www.news.example.com/a")));
        Assert.Null(labels.Label(Ev("writer.exe", T0.AddHours(2), 5)));
    }

    [Fact]
    public void ClearCutsLongerLabelsAndKeepsOutsideTime()
    {
        var labels = new ActivityLabels((string?)null);
        labels.Set(LabelKind.Distraction, new[] { new LabelSpan("a.exe", T0, T0.AddHours(2)) });
        labels.Clear(new[] { new LabelSpan("a.exe", T0.AddMinutes(30), T0.AddMinutes(60), true) });
        Assert.Equal(2, labels.Entries.Count);
        Assert.Contains(labels.Entries, l => l.Start == T0 && l.End == T0.AddMinutes(30));
        Assert.Contains(labels.Entries, l => l.Start == T0.AddMinutes(60) && l.End == T0.AddHours(2));
    }

    [Fact]
    public void LabelsFileMatchesTheMacLayoutAndSkipsDamagedEntries()
    {
        var dir = Path.Combine(Path.GetTempPath(), "waqti-labels-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        var path = Path.Combine(dir, "activity-labels.json");
        var labels = new ActivityLabels(path);
        labels.Set(LabelKind.Work, new[] { new LabelSpan("example.com", T0, T0.AddHours(1)) }, "قراءة");
        using (var doc = JsonDocument.Parse(File.ReadAllText(path)))
        {
            var o = doc.RootElement[0];
            Assert.Equal("work", o.GetProperty("label").GetString());
            Assert.Equal(JsonValueKind.Number, o.GetProperty("start").ValueKind);   // seconds since 2001, like Swift
            Assert.Equal("قراءة", o.GetProperty("note").GetString());
        }
        var mixed = "[{\"start\":794000000,\"end\":794003600,\"label\":\"distraction\",\"target\":null},{\"start\":\"bad\"},{\"label\":\"unknown\",\"start\":1,\"end\":2}]";
        var list = ActivityLabels.Decode(mixed);
        Assert.Single(list);
        Assert.Equal(LabelKind.Distraction, list[0].Label);
        Assert.Equal(list[0].Start, list[0].CreatedAt);
    }

    [Fact]
    public void LabelSpansMergeNeighbouringPiecesPerTarget()
    {
        var spans = LabelSpan.From(new[]
        {
            Ev("a.exe", T0, 5), Ev("a.exe", T0.AddMinutes(5).AddSeconds(3), 5), Ev("b.exe", T0.AddMinutes(20), 5), Manual("طعام", T0, 30),
        });
        Assert.Equal(2, spans.Count);
        Assert.Equal(T0.AddMinutes(10).AddSeconds(3), spans.First(s => s.Target == "a.exe").End);
        Assert.All(spans, s => Assert.True(s.Exact));
    }

    [Fact]
    public void FocusRulesAskTheLabelsFirst()
    {
        // An odd date, so other tests running at the same time never meet this label.
        var T9 = new DateTime(2031, 7, 7, 3, 0, 0);
        var before = ActivityLabels.Shared;
        try
        {
            var labels = new ActivityLabels((string?)null);
            ActivityLabels.Shared = labels;
            var s = new FocusSession { Title = "قراءة", Start = T9, PlannedEnd = T9.AddHours(1), WorkApps = { new BlockedApp { BundleId = "reader.exe" } } };
            var e = Ev("reader.exe", T9, 10);
            Assert.True(FocusRules.IsOnTask(e, s));
            labels.Set(LabelKind.Distraction, new[] { new LabelSpan(null, T9, T9.AddHours(1)) });
            Assert.False(FocusRules.IsOnTask(e, s));
        }
        finally { ActivityLabels.Shared = before; }
    }

    // MARK: Away plan

    [Fact]
    public void AwayPlanSplitsEvenlyOnWholeMinutesAndStaysContiguous()
    {
        var p = new AwayPlan(T0, T0.AddMinutes(50));
        p.Add("صلاة");
        p.Add("طعام");
        p.Add("مشي");
        Assert.Equal(3, p.Items.Count);
        Assert.Equal(T0.AddMinutes(17), p.Items[0].End);   // 50/3 = 16.67 → 17
        Assert.Equal(T0.AddMinutes(33), p.Items[1].End);
        Assert.Equal(T0.AddMinutes(50), p.Items[2].End);
        for (int i = 1; i < 3; i++) Assert.Equal(p.Items[i - 1].End, p.Items[i].Start);
        p.Adjust(0, 300);
        Assert.Equal(T0.AddMinutes(22), p.Items[0].End);
        Assert.Equal(T0.AddMinutes(22), p.Items[1].Start);
        // The last row moves its start; edges never cross (minimum 1 minute).
        p.SetEnd(1, T0.AddHours(5));
        Assert.Equal(T0.AddMinutes(49), p.Items[1].End);
        p.Toggle("طعام");
        Assert.Equal(2, p.Items.Count);
        Assert.Equal(T0.AddMinutes(25), p.Items[0].End);
    }

    [Fact]
    public void AwayPlanEntriesJoinNotesAndFallBackToOneEntry()
    {
        var empty = new AwayPlan(T0, T0.AddMinutes(30));
        var one = Assert.Single(empty.Entries(" مكالمة ", "بعيد عن الجهاز"));
        Assert.Equal("بعيد عن الجهاز", one.Name);
        Assert.Equal("مكالمة", one.Note);
        var p = new AwayPlan(T0, T0.AddMinutes(30));
        p.Add("قراءة");
        p.Items[0].Note = "فصل";
        Assert.Equal("فصل · مكالمة", p.Entries("مكالمة", "x")[0].Note);
    }

    [Theory]
    [InlineData("صلاة العصر", AwayKind.Prayer)]
    [InlineData("الغداء", AwayKind.Food)]
    [InlineData("brunch", AwayKind.Food)]
    [InlineData("Morning run", AwayKind.Movement)]
    [InlineData("رياضة", AwayKind.Movement)]
    [InlineData("snap", AwayKind.OtherAway)]
    [InlineData("قيلولة", AwayKind.Sleep)]
    [InlineData("استراحة", AwayKind.Rest)]
    [InlineData("اجتماع الفريق", AwayKind.OtherAway)]
    public void AwayKindsMatchTheMac(string name, AwayKind kind) => Assert.Equal(kind, AwayKinds.Of(name));

    [Fact]
    public void ManualNoteIgnoresLegacyTitles()
    {
        Assert.Null(Manual("مشي", T0, 5, "أُضيف يدويًا").ManualNote());
        Assert.Equal("مع صديق", Manual("مشي", T0, 5, "مع صديق").ManualNote());
        Assert.Null(Ev("a.exe", T0, 5, title: "x").ManualNote());
    }

    // MARK: Wellbeing

    [Fact]
    public void StretchesBreakOnRealBreaksAndLoggedAbsences()
    {
        var evs = new List<ActivityEvent>
        {
            Ev("a.exe", T0, 60), Ev("a.exe", T0.AddMinutes(62), 30),        // 2-minute gap: same stretch
            Ev("a.exe", T0.AddMinutes(100), 20),                             // 8-minute gap: a break
            Ev("a.exe", T0.AddMinutes(121), 20), Manual("مشي", T0.AddMinutes(120), 1),
        };
        var s = Wellbeing.Stretches(evs);
        Assert.Equal(3, s.Count);
        Assert.Equal(92, s[0].Seconds / 60, 3);
        // The idle credit shortens the gap that counts as a break (never under 1 minute).
        Assert.Equal(4, Wellbeing.Stretches(evs, idleCredit: 5 * 60 - 60).Count);
    }

    [Fact]
    public void DayCountsMovementMealsPrayersAndLateNight()
    {
        var day = T0.Date;
        var evs = new List<ActivityEvent>
        {
            Ev("a.exe", day.AddHours(10), 120),
            Manual("مشي", day.AddHours(12), 25), Manual("الغداء", day.AddHours(13), 30), Manual("صلاة الظهر", day.AddHours(13.5), 10),
            Ev("a.exe", day.AddHours(23).AddMinutes(30), 60),                // after bedtime, and past midnight (still this day)
            Ev("a.exe", day.AddHours(30), 30),                               // next day's morning (after 06:00)
        };
        var d = Wellbeing.DayOf(day, evs, dayStart: 6 * 60, bedtime: 23 * 60);
        Assert.Equal(25 * 60, d.Movement, 3);
        Assert.Equal(1, d.Meals);
        Assert.Equal(1, d.Prayers);
        Assert.Equal(60 * 60, d.LateNight, 3);
        Assert.Equal(180 * 60, d.Screen, 3);
        var lines = Wellbeing.Insights(new[] { d }, goal: 30 * 60, bedtime: 23 * 60);
        Assert.Equal(3, lines.Count);
        Assert.NotNull(Wellbeing.ReportLine(d));
    }

    // MARK: Reports

    [Fact]
    public void ScoreWeighsFocusPrayersAndPresence()
    {
        Assert.Null(ReportMath.Score(new List<ReportBucket>()));
        var b = new List<ReportBucket> { new() { Focus = 3600, Distraction = 3600, PrayersOnTime = 4, PrayersTotal = 5, Away = 0 } };
        // 0.5·0.5 + 0.3·0.8 + 0.2·1 = 0.69
        Assert.Equal(69, ReportMath.Score(b));
        // Only prayers known: that part alone.
        Assert.Equal(80, ReportMath.Score(new List<ReportBucket> { new() { PrayersOnTime = 4, PrayersTotal = 5 } }));
    }

    [Fact]
    public void TrendsAndThinnedLabels()
    {
        Assert.Equal(("▲50%", true), ReportMath.Trend(3, 2, false));
        Assert.Equal(("▲50%", false), ReportMath.Trend(3, 2, true));
        Assert.Null(ReportMath.Trend(3, 0, false));
        Assert.Equal(7, ReportMath.Thinned(7, 10).Count);
        var t = ReportMath.Thinned(31, 10);
        Assert.Contains(0, t);
        Assert.True(t.Count <= 10);
    }

    [Fact]
    public void ReportDueOnceInsideTheWindow()
    {
        var sent = new List<string>();
        Assert.False(ReportMath.ReportDue(T0.Date.AddHours(20).AddMinutes(59), 21 * 60, sent));
        Assert.True(ReportMath.ReportDue(T0.Date.AddHours(21).AddMinutes(10), 21 * 60, sent));
        sent.Add(T0.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture));
        Assert.False(ReportMath.ReportDue(T0.Date.AddHours(21).AddMinutes(10), 21 * 60, sent));
        Assert.False(ReportMath.ReportDue(T0.Date.AddHours(21).AddMinutes(30), 21 * 60, new List<string>()));
    }

    [Fact]
    public void RawReportMergesConsecutivePiecesAndHidesShortOnes()
    {
        var evs = new[] { Ev("a.exe", T0, 5, title: "x"), Ev("a.exe", T0.AddMinutes(5).AddSeconds(20), 5, title: "x"), Ev("b.exe", T0.AddMinutes(11), 0.5) };
        var raw = Report.Raw(evs, includeShort: false);
        Assert.Single(raw);
        Assert.Equal(600, raw[0].Seconds, 3);
        Assert.Equal(2, Report.Raw(evs, includeShort: true).Count);
        Assert.Equal("09:00–09:10", Report.Timespan(raw[0]));
    }

    [Fact]
    public void PlanSlipsRecordEventsMovedAfterTheirStart()
    {
        var store = new PlanSlipStore(null);
        var start = T0;
        var plan = new[] { new PlanSlipStore.PlannedEvent("cal|1", "قراءة", start, start.AddHours(1)) };
        IReadOnlyList<ActivityEvent> Act(DateTime a, DateTime b) => new[] { Ev("browser.exe", a, 20, "https://example.com/x") };
        Assert.Empty(store.Scan(plan, Act, start.AddMinutes(-30)));                     // first sight: a snapshot
        Assert.Empty(store.Scan(plan, Act, start.AddMinutes(10)));                      // unchanged
        var moved = new[] { new PlanSlipStore.PlannedEvent("cal|1", "قراءة", start.AddHours(3), start.AddHours(4)) };
        var slip = Assert.Single(store.Scan(moved, Act, start.AddMinutes(20)));
        Assert.Equal(start, slip.OriginalStart);
        Assert.Equal(20 * 60, slip.DeviceTime, 3);
        Assert.Contains("example.com", slip.Instead);
        Assert.Empty(store.Scan(moved, Act, start.AddMinutes(25)));
        Assert.Single(store.Between(start.Date, start.Date.AddDays(1)));
    }

    [Fact]
    public void SummaryLineHasTheMacParts()
    {
        var line = ReportMath.SummaryLine(3 * 3600, 3000, 1000, 2, 4, 5, 1, null, "Reader");
        Assert.Contains("75", line);
        Assert.Contains("4/5", line);
        Assert.Contains("Reader", line);
    }
}
