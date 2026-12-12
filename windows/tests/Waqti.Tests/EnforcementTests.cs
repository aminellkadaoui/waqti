using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using Waqti.Core;
using Waqti.Core.Blocking;
using Xunit;

namespace Waqti.Tests;

/// <summary>Cold-Turkey-like enforcement: hosts names, locks that can't be loosened, what the service holds,
/// browser policies, the internet firewall ranges, clock changes, program matching.</summary>
public class EnforcementTests
{
    public EnforcementTests() { L.Load("ar"); TrustedClock.Skew = TimeSpan.Zero; LockCheck.BootSession = () => ""; }

    private static string TempDir()
    {
        var d = Path.Combine(Path.GetTempPath(), "waqti-tests-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(d);
        return d;
    }

    // MARK: hosts

    [Fact]
    public void HostNamesHaveVariantsAndRefuseWhatHostsCantBlock()
    {
        Assert.Equal(new[] { "youtube.com", "www.youtube.com", "m.youtube.com", "mobile.youtube.com" }, HostsFile.HostNames("https://www.YouTube.com/"));
        Assert.Equal("reddit.com", HostsFile.HostNames("*.reddit.com")[0]);
        Assert.Empty(HostsFile.HostNames("youtube.com/shorts"));   // page rule: browser extension
        Assert.Empty(HostsFile.HostNames("reddit.*"));
        Assert.Empty(HostsFile.HostNames("*"));
        Assert.Empty(HostsFile.HostNames("x.com\n1.2.3.4 bank.com"));   // never injects a line
        Assert.Empty(HostsFile.HostNames("bad host.com"));
        Assert.Equal("xn--mgbh0fb.xn--kgbechtv", HostsFile.HostNames("مثال.إختبار")[0]);
    }

    [Fact]
    public void HostsSectionHasIpv4AndIpv6AndIsDetectedWhenReset()
    {
        var baseText = "127.0.0.1 localhost\r\n";
        var on = HostsFile.RenderCrlf(baseText, new[] { "instagram.com" });
        Assert.Contains("0.0.0.0 instagram.com\r\n", on);
        Assert.Contains(":: instagram.com\r\n", on);
        Assert.Contains(":: mobile.instagram.com\r\n", on);
        Assert.True(HostsFile.IsApplied(on, new[] { "instagram.com" }));
        Assert.False(HostsFile.IsApplied(baseText, new[] { "instagram.com" }));   // reset by an antivirus
        Assert.True(HostsFile.IsApplied(baseText, Array.Empty<string>()));
    }

    // MARK: locks can't be loosened

    private static BlockList Locked(LockKind kind = LockKind.Timer)
    {
        var b = BlockList.New("x");
        b.Enabled = true;
        b.Sites = new() { "youtube.com", "x.com" };
        b.Apps = new() { new BlockedApp { BundleId = "discord.exe", Name = "Discord" } };
        b.Lock = new BlockLock { Kind = kind, Until = DateTime.Now.AddHours(1), LockedAt = DateTime.Now, TextLength = 50, DelayMinutes = 30 };
        return b;
    }

    [Fact]
    public void LoosenAndTighten()
    {
        var o = Locked();
        Assert.True(LockGuard.IsLoosening(o, null));
        var n = o.Clone(); n.Enabled = false; Assert.True(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.Sites.Remove("x.com"); Assert.True(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.Apps.Clear(); Assert.True(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.Exceptions.Add("youtube.com/watch"); Assert.True(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.Lock.Until = o.Lock.Until!.Value.AddMinutes(-5); Assert.True(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.Lock.Kind = LockKind.None; Assert.True(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.BreakRule = new BreakRule { Kind = BreakKind.Pomodoro }; Assert.True(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.Schedule = new BlockSchedule { Mode = ScheduleMode.Weekly }; Assert.True(LockGuard.IsLoosening(o, n));
        // Stricter is fine.
        n = o.Clone(); n.Sites.Add("tiktok.com"); Assert.False(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.Lock.Until = o.Lock.Until!.Value.AddHours(1); Assert.False(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.Keywords = new() { "shorts" }; Assert.False(LockGuard.IsLoosening(o, n));
        n = o.Clone(); n.BlockAllWeb = true; Assert.False(LockGuard.IsLoosening(o, n));
        var all = o.Clone(); all.BlockAllWeb = true;
        n = all.Clone(); n.BlockAllWeb = null; Assert.True(LockGuard.IsLoosening(all, n));
        // Delay: asking to unlock is allowed, moving the request earlier is not.
        var d = Locked(LockKind.Delay);
        n = d.Clone(); n.Lock.UnlockRequestedAt = DateTime.Now; Assert.False(LockGuard.IsLoosening(d, n));
        var asked = n.Clone(); var earlier = n.Clone(); earlier.Lock.UnlockRequestedAt = DateTime.Now.AddHours(-1);
        Assert.True(LockGuard.IsLoosening(asked, earlier));
    }

    [Fact]
    public void EngineUndoesChangesToLockedBlocks()
    {
        var dir = TempDir();
        var engine = new BlockEngine(Settings.Load(dir), dir);
        var b = Locked();
        engine.Blocks.Add(b);
        engine.Save();
        // Deleting through the list directly (as an old screen would) is undone.
        engine.Blocks.Clear();
        engine.Save();
        Assert.Single(engine.Blocks);
        Assert.NotNull(engine.LastRefusal);
        // Switching off is refused, adding a site is kept.
        Assert.Equal(LockState.Blocked, engine.TrySetEnabled(b.Id, false).State);
        engine.Blocks[0].Sites.Add("tiktok.com");
        engine.Blocks[0].Sites.Remove("youtube.com");
        engine.Save();
        Assert.Contains("tiktok.com", engine.Blocks[0].Sites);
        Assert.Contains("youtube.com", engine.Blocks[0].Sites);
        Assert.Equal(LockState.Blocked, engine.TryDelete(b.Id).State);
        Assert.True(engine.AnyLockActive);
        // Reloaded from disk: still there.
        Assert.Single(new BlockEngine(Settings.Load(dir), dir).Blocks);
    }

    [Fact]
    public void RandomTextUnlockAllowsChanges()
    {
        var dir = TempDir();
        var engine = new BlockEngine(Settings.Load(dir), dir);
        var b = Locked(LockKind.RandomText);
        engine.Blocks.Add(b);
        engine.Save();
        Assert.Equal(LockState.NeedsText, engine.TryDelete(b.Id).State);
        engine.MarkUnlocked(b.Id);
        Assert.Equal(LockState.Free, engine.TryDelete(b.Id).State);
        Assert.Empty(engine.Blocks);
    }

    [Fact]
    public void ClockChangeDoesNotOpenATimerLock()
    {
        var l = new BlockLock { Kind = LockKind.Timer, Until = DateTime.Now.AddHours(1) };
        Assert.Equal(LockState.Blocked, LockCheck.Check(l).State);
        // The clock was moved 2 hours forward: the trusted clock takes it out.
        var g = new ClockGuard();
        var t0 = DateTime.UtcNow;
        g.Observe(t0, 1_000_000);
        Assert.False(g.Observe(t0.AddSeconds(2), 1_002_000));
        Assert.True(g.Observe(t0.AddHours(2).AddSeconds(4), 1_004_000));
        Assert.InRange(g.Skew.TotalMinutes, 119.9, 120.1);
        TrustedClock.Skew = g.Skew;
        Assert.Equal(LockState.Blocked, LockCheck.Check(l, DateTime.Now + TimeSpan.FromHours(2) - TrustedClock.Skew).State);
        Assert.Equal(LockState.Blocked, LockCheck.Check(l).State);
    }

    [Fact]
    public void RestartLockUsesTheStartUpId()
    {
        var l = new BlockLock { Kind = LockKind.Restart, LockedAt = DateTime.Now, LockedBoot = "b7" };
        LockCheck.BootSession = () => "b7";
        Assert.Equal(LockState.Blocked, LockCheck.Check(l, bootTime: DateTime.Now.AddHours(1)).State);   // clock tricks don't matter
        LockCheck.BootSession = () => "b8";
        Assert.Equal(LockState.Free, LockCheck.Check(l).State);
    }

    [Fact]
    public void RandomTextCannotBeCopiedOrPasted()
    {
        var t = "abcDEF23";
        var shown = LockText.Display(t);
        Assert.Equal(t.Length * 2 - 1, shown.Length);
        Assert.False(LockText.Matches(shown, t));
        Assert.True(LockText.Matches(t, t));
        Assert.True(LockText.IsTypedEdit("ab", "abc"));
        Assert.True(LockText.IsTypedEdit("abc", "a"));
        Assert.False(LockText.IsTypedEdit("", t));          // pasted
        Assert.False(LockText.IsTypedEdit("a", "a\u200Bb"));
    }

    // MARK: what the service enforces

    [Fact]
    public void StateCarriesHowLongTheServiceHoldsIt()
    {
        var dir = TempDir();
        var engine = new BlockEngine(Settings.Load(dir), dir);
        var timer = Locked();
        var text = Locked(LockKind.RandomText); text.Sites = new() { "reddit.com" }; text.Apps = new();
        var free = BlockList.New("f"); free.Enabled = true; free.Sites = new() { "news.com", "*" }; free.Exceptions = new() { "wikipedia.org" };
        engine.Blocks.AddRange(new[] { timer, text, free });
        engine.Tick(DateTime.Now);
        var st = engine.BuildState(DateTime.Now);
        Assert.NotNull(st.Entries.Single(e => e.Site == "youtube.com").Until);
        Assert.True(st.Entries.Single(e => e.Site == "reddit.com").Locked);
        var news = st.Entries.Single(e => e.Site == "news.com");
        Assert.Null(news.Until); Assert.Null(news.Locked);
        Assert.DoesNotContain(st.Entries, e => e.Site == "*");
        Assert.Equal("discord.exe", st.Apps!.Single().Exe);
        Assert.Equal(new[] { "wikipedia.org" }, st.Internet!.Allow);
        // The Mac reads only site/until: the file still parses as the old layout.
        var parsed = BlockerState.Parse(File.ReadAllText(Path.Combine(dir, "blocker-state.json")))!;
        Assert.Equal(4, parsed.Entries.Count);
    }

    private static BlockerState State(params BlockerState.Entry[] e) => new() { Updated = DateTime.Now, Entries = e.ToList() };

    [Fact]
    public void ServiceKeepsLockedThingsWhenTheAppQuitsOrTheFileIsDeleted()
    {
        var now = DateTime.Now;
        var m = new DaemonMemory();
        var st = State(new BlockerState.Entry { Site = "a.com", Until = now.AddHours(1) },
                       new BlockerState.Entry { Site = "b.com", Locked = true },
                       new BlockerState.Entry { Site = "c.com", UntilReboot = true },
                       new BlockerState.Entry { Site = "d.com" });
        st.Apps = new() { new BlockerState.AppEntry { Exe = "Discord.exe", Locked = true } };
        st.Freeze = new BlockerState.FreezeEntry { Until = now.AddMinutes(30), Title = "t" };
        var e = DaemonMerge.Merge(m, st, now, "b1");
        Assert.Equal(new[] { "a.com", "b.com", "c.com", "d.com" }, e.Sites);
        Assert.Contains("discord.exe", e.Apps);
        Assert.NotNull(e.FreezeUntil);

        // File deleted / unreadable: everything locked stays, the unlocked site goes.
        e = DaemonMerge.Merge(m, null, now.AddMinutes(1), "b1");
        Assert.Equal(new[] { "a.com", "b.com", "c.com" }, e.Sites);
        Assert.Contains("discord.exe", e.Apps);
        Assert.NotNull(e.FreezeUntil);

        // The app unlocked b.com (random text typed) and wrote a file without it: released. Timer and freeze stay.
        e = DaemonMerge.Merge(m, State(), now.AddMinutes(2), "b1");
        Assert.Equal(new[] { "a.com", "c.com" }, e.Sites);
        Assert.Empty(e.Apps);

        // After a restart: "until restart" ends; after the timer: everything ends.
        e = DaemonMerge.Merge(m, State(), now.AddMinutes(3), "b2");
        Assert.Equal(new[] { "a.com" }, e.Sites);
        e = DaemonMerge.Merge(m, State(), now.AddHours(2), "b2");
        Assert.Empty(e.Sites);
        Assert.Null(e.FreezeUntil);

        // Old sticky.json (0.2.x: a plain list) still loads.
        var old = DaemonMemory.Parse("[{\"site\":\"x.com\",\"until\":" + (DateTimeOffset.UtcNow.ToUnixTimeSeconds() + 600) + "}]");
        Assert.Equal("x.com", DaemonMerge.Merge(old, null, DateTime.Now, "b1").Sites.Single());
    }

    [Fact]
    public void AHeldTimerCanOnlyGetLonger()
    {
        var now = DateTime.Now;
        var m = new DaemonMemory();
        DaemonMerge.Merge(m, State(new BlockerState.Entry { Site = "a.com", Until = now.AddHours(2) }), now, "b");
        // The file is edited to end earlier: the service keeps the later end.
        DaemonMerge.Merge(m, State(new BlockerState.Entry { Site = "a.com", Until = now.AddMinutes(1) }), now, "b");
        Assert.Contains("a.com", DaemonMerge.Merge(m, State(), now.AddMinutes(30), "b").Sites);
    }

    // MARK: browser policies

    [Fact]
    public void PoliciesAreSetThenPutBack()
    {
        var owned = new Dictionary<string, object?>();
        var cur = new Dictionary<string, object?>();
        Assert.False(BrowserPolicies.ShouldApply(0, false));
        Assert.True(BrowserPolicies.ShouldApply(0, true));
        var chrome = BrowserPolicies.WhileBlocking[0].Id;
        cur[chrome] = "secure";   // an administrator's own value
        var on = BrowserPolicies.Plan(true, cur, owned);
        Assert.Equal(BrowserPolicies.WhileBlocking.Count, on.Count);
        Assert.All(on, s => Assert.Equal(BrowserPolicies.Action.Set, s.Do));
        // Applied: nothing more to do.
        foreach (var v in BrowserPolicies.WhileBlocking) cur[v.Id] = v.Data;
        Assert.Empty(BrowserPolicies.Plan(true, cur, owned));
        // Off: the admin's value comes back, the rest is deleted.
        var off = BrowserPolicies.Plan(false, cur, owned);
        Assert.Equal(BrowserPolicies.Action.Restore, off.Single(s => s.Value.Id == chrome).Do);
        Assert.Equal("secure", off.Single(s => s.Value.Id == chrome).Previous);
        Assert.All(off.Where(s => s.Value.Id != chrome), s => Assert.Equal(BrowserPolicies.Action.Delete, s.Do));
        Assert.Empty(owned);
        Assert.Contains(BrowserPolicies.WhileBlocking, v => v.Key.Contains("Mozilla") && v.Name == "Enabled");
    }

    // MARK: whole internet

    [Fact]
    public void InternetRangesSkipAllowedAndLocalAddresses()
    {
        var allowed = new[] { IPAddress.Parse("93.184.216.34"), IPAddress.Parse("2606:2800:220:1::1") };
        var v4 = InternetRanges.BlockV4(allowed);
        bool Covered(List<string> ranges, string ip) => ranges.Any(r =>
        {
            var p = r.Split('-');
            var a = IPAddress.Parse(p[0]).GetAddressBytes(); var b = IPAddress.Parse(p[1]).GetAddressBytes(); var x = IPAddress.Parse(ip).GetAddressBytes();
            return Cmp(a, x) <= 0 && Cmp(x, b) <= 0;
        });
        Assert.True(Covered(v4, "8.8.8.8"));
        Assert.True(Covered(v4, "93.184.216.33"));
        Assert.True(Covered(v4, "93.184.216.35"));
        Assert.False(Covered(v4, "93.184.216.34"));
        Assert.False(Covered(v4, "192.168.1.10"));
        Assert.False(Covered(v4, "127.0.0.1"));
        Assert.False(Covered(v4, "10.2.3.4"));
        var v6 = InternetRanges.BlockV6(allowed);
        Assert.True(Covered(v6, "2001:4860:4860::8888"));
        Assert.False(Covered(v6, "2606:2800:220:1::1"));
        Assert.False(Covered(v6, "::1"));
        Assert.False(Covered(v6, "fe80::1"));
    }

    private static int Cmp(byte[] a, byte[] b)
    {
        for (int i = 0; i < a.Length; i++) if (a[i] != b[i]) return a[i].CompareTo(b[i]);
        return 0;
    }

    // MARK: programs

    [Fact]
    public void ProgramMatching()
    {
        Assert.Equal("discord.exe", AppRules.Id(@"C:\Users\x\AppData\Local\Discord\app-1\Discord.exe"));
        Assert.Equal("discord.exe", AppRules.Id("Discord"));
        Assert.True(AppRules.Matches("discord.exe", "Discord", @"C:\x\Discord.exe", null));
        Assert.True(AppRules.Matches("discord.exe", "chat", @"C:\x\chat.exe", "Discord.exe"));          // renamed copy
        Assert.True(AppRules.Matches(@"C:\Games\game.exe", "game", @"c:\games\GAME.exe", null));         // full path
        Assert.False(AppRules.Matches(@"C:\Games\game.exe", "game", @"D:\other\game.exe", null));
        Assert.False(AppRules.Matches("explorer.exe", "explorer", @"C:\Windows\explorer.exe", null));    // never closed
        Assert.False(AppRules.Matches("discord.exe", "svchost", @"C:\Windows\System32\svchost.exe", "Discord.exe"));
        Assert.False(AppRules.Matches("spotify.exe", "x", @"C:\x.exe", "Spotify.dll"));
    }

    [Fact]
    public void KeywordsMatchTitles()
    {
        var dir = TempDir();
        var engine = new BlockEngine(Settings.Load(dir), dir);
        var b = BlockList.New("k"); b.Enabled = true; b.Keywords = new() { "Shorts" };
        engine.Blocks.Add(b);
        engine.Tick(DateTime.Now);
        Assert.Equal("Shorts", engine.KeywordIn("Funny shorts - YouTube")!.Value.keyword);
        Assert.Null(engine.KeywordIn("Inbox - Gmail"));
    }

    // MARK: service status, arguments, freeze plan, grid

    [Fact]
    public void ServiceHealthFromHeartbeat()
    {
        var now = DateTime.UtcNow;
        var hb = new BlockerHeartbeat { Protocol = BlockerState.Protocol, At = DateTime.Now };
        Assert.Equal(ServiceHealth.NotInstalled, ServiceStatus.Evaluate(false, false, null, now));
        Assert.Equal(ServiceHealth.Working, ServiceStatus.Evaluate(true, true, hb, now));
        Assert.Equal(ServiceHealth.Stale, ServiceStatus.Evaluate(true, false, hb, now.AddMinutes(5)));   // task deleted
        Assert.Equal(ServiceHealth.Outdated, ServiceStatus.Evaluate(true, true, null, now));             // 0.2.x service
        Assert.Equal(ServiceHealth.Outdated, ServiceStatus.Evaluate(true, true, new BlockerHeartbeat { Protocol = 1, At = DateTime.Now }, now));
        var back = BlockerHeartbeat.Parse(hb.Serialize())!;
        Assert.Equal(BlockerState.Protocol, back.Protocol);
    }

    [Fact]
    public void ArgumentsSurviveBadQuoting()
    {
        Assert.Equal(@"C:\Users\سارة أحمد\AppData\Roaming\Waqt\blocker-state.json",
            Args.Value(new[] { "--blocker-install", "--state", @"C:\Users\سارة", @"أحمد\AppData\Roaming\Waqt\blocker-state.json" }, "--state"));
        Assert.Equal(@"C:\a b\s.json", Args.Value(new[] { "--state=\"C:\\a b\\s.json\"" }, "--state"));
        Assert.Equal("x", Args.Value(new[] { "--state", "x", "--once" }, "--state"));
        Assert.Null(Args.Value(new[] { "--state" }, "--state"));
    }

    [Fact]
    public void ScheduledFreezeAndHalfHourGrid()
    {
        var sunday = DateTime.Today.AddDays(-(int)DateTime.Today.DayOfWeek);
        var plan = new FreezePlan { ScheduleOn = true, Slots = { new WeeklySlot { Weekday = 1, Start = 22 * 60, End = 23 * 60 } } };
        Assert.Equal(sunday.AddHours(23), plan.ScheduledEnd(sunday.AddHours(22).AddMinutes(10)));
        Assert.Null(plan.ScheduledEnd(sunday.AddHours(21)));
        plan.ScheduleOn = false;
        Assert.Null(plan.ScheduledEnd(sunday.AddHours(22).AddMinutes(10)));
        // A 30-minute grid: two painted cells make one slot.
        var slots = BlockSchedule.Merged(new[] { new WeekCell(2, 540), new WeekCell(2, 570) }, 30);
        Assert.Equal(540, slots.Single().Start);
        Assert.Equal(600, slots.Single().End);
        var s = new BlockSchedule { Mode = ScheduleMode.Weekly, Slots = slots };
        Assert.Equal(2, s.CellsOf(30).Count);
        Assert.Equal(4, s.Cells.Count);
    }
}
