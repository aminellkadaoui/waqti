using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using Waqti.Core;
using Waqti.Core.Blocking;
using Waqti.Core.Focus;
using Waqti.Core.Prayer;
using Xunit;

namespace Waqti.Tests;

/// <summary>Page rules: the same shared cases as WebRules.swift and the extension's rules.js.</summary>
public class WebRulesTests
{
    [Fact]
    public void SharedVectorsDecideLikeTheMacAndTheExtension()
    {
        using var doc = JsonDocument.Parse(Fixture.Read("web-rules-vectors.json"));
        int n = 0;
        foreach (var g in doc.RootElement.GetProperty("groups").EnumerateArray())
        {
            var r = g.GetProperty("rules");
            List<string> L_(string k) => r.TryGetProperty(k, out var a) ? a.EnumerateArray().Select(x => x.GetString()!).ToList() : new();
            var rules = new WebRules.RuleSet
            {
                Block = L_("block"), Allow = L_("allow"), AllowFromOutside = L_("allow_from_outside"),
                HideRecommendations = L_("hide_recommendations"), Keywords = L_("keywords"),
            };
            foreach (var c in g.GetProperty("cases").EnumerateArray())
            {
                var url = c.GetProperty("url").GetString()!;
                bool outside = c.TryGetProperty("outside", out var o) && o.GetBoolean();
                string? title = c.TryGetProperty("title", out var t) ? t.GetString() : null;
                bool blocked = WebRules.Decide(url, outside, rules, title) != null;
                Assert.True(c.GetProperty("blocked").GetBoolean() == blocked, $"{g.GetProperty("name").GetString()}: {url}");
                n++;
            }
        }
        Assert.True(n > 20);
    }

    [Fact]
    public void SitesWithAllowRulesStayOutOfTheHostsFile()
    {
        var s = new Settings();
        var dir = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        var e = new BlockEngine(s, dir);
        var b = BlockList.New("الدراسة");
        b.Enabled = true; b.Sites = new() { "instagram.com", "tiktok.com", "youtube.com/shorts" }; b.Exceptions = new() { "instagram.com/p/*" };
        e.Blocks.Add(b);
        e.Tick(DateTime.Now);
        var st = e.BuildState(DateTime.Now);
        Assert.Contains(st.Entries, x => x.Site == "tiktok.com");
        Assert.DoesNotContain(st.Entries, x => x.Site == "instagram.com");
        var payload = ExtensionBridgeProtocol.Build(e.Active, null);
        Assert.True(payload.Active);
        Assert.Contains("instagram.com/p/*", payload.Rules.Allow);
    }

    [Fact]
    public void BridgeRefusesOtherHostsAndOrigins()
    {
        ExtensionBridgeProtocol.Payload P() => new();
        var ok = new Dictionary<string, string> { ["host"] = "127.0.0.1:47615", ["origin"] = "chrome-extension://abc" };
        Assert.Equal(200, ExtensionBridgeProtocol.Handle("GET", "/v1/rules", ok, P).status);
        Assert.Equal(403, ExtensionBridgeProtocol.Handle("GET", "/v1/rules", new Dictionary<string, string> { ["host"] = "evil.example:47615" }, P).status);
        Assert.Equal(403, ExtensionBridgeProtocol.Handle("GET", "/v1/rules", new Dictionary<string, string> { ["host"] = "localhost:47615", ["origin"] = "https://example.com" }, P).status);
        Assert.Equal(404, ExtensionBridgeProtocol.Handle("POST", "/v1/rules", ok, P).status);
        // The Chrome Web Store build has its own id (unknown until approval): any extension origin may read.
        var store = new Dictionary<string, string> { ["host"] = "127.0.0.1:47615", ["origin"] = "chrome-extension://abcdefghijklmnopabcdefghijklmnop" };
        Assert.Equal(200, ExtensionBridgeProtocol.Handle("GET", "/v1/rules", store, P).status);
        Assert.Equal(200, ExtensionBridgeProtocol.Handle("GET", "/v1/rules", new Dictionary<string, string> { ["host"] = "localhost:47615", ["origin"] = "moz-extension://x" }, P).status);
        Assert.Equal(403, ExtensionBridgeProtocol.Handle("GET", "/v1/rules", new Dictionary<string, string> { ["host"] = "127.0.0.1:47615", ["origin"] = "null" }, P).status);
        Assert.Equal(403, ExtensionBridgeProtocol.Handle("GET", "/v1/rules", new Dictionary<string, string> { ["host"] = "127.0.0.1:47615", ["origin"] = "http://127.0.0.1:8080" }, P).status);
        Assert.Equal(404, ExtensionBridgeProtocol.Handle("DELETE", "/v1/rules", store, P).status);
        var json = ExtensionBridgeProtocol.Handle("GET", "/v1/rules", ok, P).body;
        using var d = JsonDocument.Parse(json);
        Assert.Equal("waqti", d.RootElement.GetProperty("app").GetString());
        Assert.False(d.RootElement.GetProperty("rules").TryGetProperty("keywords", out _));
    }
}

public class BlockListFileTests
{
    public BlockListFileTests() => L.Load("ar");

    [Fact]
    public void ReadsAnAiReplyWithFencesAndKeepsTheFormat()
    {
        var reply = "Here you go:\n```json\n{\"format\":\"waqti-block-list\",\"version\":1,\"name\":\"الدراسة\",\"block\":[\"*\",\"https://www.Instagram.com/Reels/\",\"*.reddit.com\",\"bad site\"]," +
                    "\"allow\":[\"wikipedia.org\"],\"allow_from_outside\":[\"youtube.com/watch\"],\"keywords\":[\"games\",\"x\"],\"apps\":[{\"name\":\"Notes\"},{\"name\":\"Chat\",\"bundle_id\":\"chat.exe\"},{\"name\":\"Mac only\",\"bundle_id\":\"com.example.mac\"}]}\n```";
        var p = BlockListFile.Parse(reply, n => n == "Notes" ? "notes.exe" : null);
        Assert.Equal("الدراسة", p.List.Name);
        Assert.True(p.List.BlocksAllWeb);
        Assert.Equal(new[] { "instagram.com/reels", "reddit.com" }, p.List.Sites);
        Assert.Contains("bad site", p.SkippedRules);
        Assert.Contains("x", p.SkippedRules);
        Assert.Equal(new[] { "games" }, p.List.Keywords);
        Assert.Equal(new[] { "notes.exe", "chat.exe" }, p.List.Apps.Select(a => a.BundleId));
        Assert.Contains("Mac only", p.MissingApps);
        var back = BlockListFile.Parse(BlockListFile.Export(p.List));
        Assert.Equal(p.List.Sites, back.List.Sites);
        Assert.True(back.List.BlocksAllWeb);
    }

    [Fact]
    public void RefusesBadFiles()
    {
        Assert.Throws<BlockListFile.Failure>(() => BlockListFile.Parse("no json here"));
        Assert.Throws<BlockListFile.Failure>(() => BlockListFile.Parse("{\"format\":\"other\",\"name\":\"a\",\"block\":[\"a.com\"]}"));
        Assert.Throws<BlockListFile.Failure>(() => BlockListFile.Parse("{\"format\":\"waqti-block-list\",\"name\":\" \"}"));
        Assert.Throws<BlockListFile.Failure>(() => BlockListFile.Parse("{\"format\":\"waqti-block-list\",\"name\":\"a\"}"));
    }

    [Fact]
    public void CanonicalKeepsExactPages()
    {
        Assert.Equal("instagram.com/$", BlockListFile.Canonical("https://www.instagram.com/$"));
        Assert.Equal("youtube.com/shorts", BlockListFile.Canonical("YouTube.com/shorts/?x=1"));
        Assert.Null(BlockListFile.Canonical("nodot"));
    }

    [Fact]
    public void UploadingAnExistingNameKeepsScheduleAndLock()
    {
        var old = BlockList.New("الكتابة");
        old.Lock = new BlockLock { Kind = LockKind.Timer, Until = DateTime.Now.AddHours(1) };
        var lists = new List<BlockList> { old };
        var id = BlockListFile.Apply(BlockListFile.Parse("{\"format\":\"waqti-block-list\",\"name\":\"الكتابة\",\"block\":[\"x.com\"]}"), lists);
        Assert.Equal(old.Id, id);
        Assert.Single(lists);
        Assert.Equal(LockKind.Timer, lists[0].Lock.Kind);
        Assert.Equal(new[] { "x.com" }, lists[0].Sites);
    }
}

public class UnlockLockTests
{
    public UnlockLockTests() => L.Load("ar");

    [Fact]
    public void MathTemplatesAreRightAtEveryLevel()
    {
        var rnd = new Random(7);
        foreach (var level in Enum.GetValues<MathLevel>())
            foreach (var p in MathChallenge.Problems(level, 300, rnd))
            {
                Assert.Equal(p.Answer, MathChallenge.Evaluate(p.Text));
                Assert.True(MathChallenge.IsCorrect(p.Answer.ToString(), p));
            }
        Assert.Equal(1234, MathChallenge.Parse("١٢٣٤"));
        Assert.Equal(-5, MathChallenge.Parse(" −5 "));
        Assert.Null(MathChallenge.Parse("12a"));
    }

    [Fact]
    public void PasswordIsPbkdf2AndNeverStored()
    {
        var l = new BlockLock { Kind = LockKind.OtherPassword };
        LockPassword.Set("كلمة سر", l);
        Assert.Equal(64, l.PasswordHash!.Length);
        Assert.Equal(32, l.PasswordSalt!.Length);
        Assert.True(LockPassword.Verify("كلمة سر", l));
        Assert.False(LockPassword.Verify("كلمة", l));
        Assert.DoesNotContain("كلمة", JsonSerializer.Serialize(l, AppleJson.Options));
        Assert.False(LockPassword.Acceptable("abc", "abc"));
        Assert.True(LockPassword.Acceptable("abcd", "abcd"));
        // Known vector: PBKDF2-HMAC-SHA256("password", "salt", 1) (RFC 7914 style check).
        Assert.Equal("120fb6cffcf8b32c43e7225256c4f837a86548c92ccc35480805987cb70be17b",
            LockPassword.Hash("password", Hex.Of(System.Text.Encoding.ASCII.GetBytes("salt")), 1));
    }

    [Fact]
    public void ReasonCountsWordsOfTwoLettersInAnyScript()
    {
        Assert.Equal(5, ReasonCheck.Words("أريد أن أرى رسالة مهمة 5 a"));
        Assert.Equal(3, ReasonCheck.Words("I need it, really!"));
        Assert.True(ReasonCheck.Enough("one two three", 3));
    }

    [Fact]
    public void QrTokenMatchesInConstantTime()
    {
        var t = QrUnlock.NewToken();
        Assert.Equal(32, t.Length);
        Assert.True(QrUnlock.Matches(new BlockLock { Kind = LockKind.QrCode, QrToken = t }, t.ToUpperInvariant()));
        Assert.False(QrUnlock.Matches(new BlockLock { Kind = LockKind.QrCode, QrToken = t }, QrUnlock.NewToken()));
    }

    [Fact]
    public void PrayerLockOpensAfterTheNextPrayerIsMarked()
    {
        var at = new DateTime(2026, 12, 1, 12, 0, 0);
        var occ = new[] { ("dhuhr@1", at.AddHours(-1)), ("asr@1", at.AddHours(3)), ("maghrib@1", at.AddHours(5)) };
        Assert.False(PrayerUnlock.Satisfied(at, occ, new Dictionary<string, bool>()));
        Assert.False(PrayerUnlock.Satisfied(at, occ, new Dictionary<string, bool> { ["maghrib@1"] = true }));
        Assert.True(PrayerUnlock.Satisfied(at, occ, new Dictionary<string, bool> { ["asr@1"] = true }));
        Assert.Equal(LockState.Blocked, LockCheck.Check(new BlockLock { Kind = LockKind.Prayer }, at).State);
        Assert.Equal(LockState.Free, LockCheck.Check(new BlockLock { Kind = LockKind.Prayer }, at, prayerDone: true).State);
    }

    [Fact]
    public void ChallengeLocksStayLockedAndOnlyTighten()
    {
        foreach (var k in new[] { LockKind.Math, LockKind.OtherPassword, LockKind.UsbKey, LockKind.QrCode, LockKind.Reason })
            Assert.Equal(LockState.NeedsChallenge, LockCheck.Check(new BlockLock { Kind = k }).State);
        var o = BlockList.New("a"); o.Enabled = true; o.Lock = new BlockLock { Kind = LockKind.Math, MathLevel = MathLevel.Medium, MathCount = 5 };
        var harder = o.Clone(); harder.Lock.MathLevel = MathLevel.Hard; harder.Lock.MathCount = 8;
        var easier = o.Clone(); easier.Lock.MathLevel = MathLevel.Easy;
        Assert.Empty(LockGuard.Loosenings(o, harder));
        Assert.NotEmpty(LockGuard.Loosenings(o, easier));
        var r = BlockList.New("r"); r.Lock = new BlockLock { Kind = LockKind.Reason, ReasonWords = 20 };
        var fewer = r.Clone(); fewer.Lock.ReasonWords = 10;
        Assert.True(LockGuard.IsLoosening(r, fewer));
        var later = BlockList.New("s"); later.Schedule.StartAt = DateTime.Now.AddHours(1);
        var start = later.Clone(); start.Schedule.StartAt = DateTime.Now.AddHours(3);
        Assert.True(LockGuard.IsLoosening(later, start));
        var outside = o.Clone(); outside.AllowFromOutside = new() { "youtube.com/watch" };
        Assert.True(LockGuard.IsLoosening(o, outside));
    }

    [Fact]
    public void NewLockKeysRoundTripTheMacJson()
    {
        var json = "{\"id\":\"6F9619FF-8B86-D011-B42D-00C04FC964FF\",\"name\":\"a\",\"enabled\":true,\"sites\":[],\"exceptions\":[],\"apps\":[]," +
                   "\"schedule\":{\"mode\":\"always\",\"slots\":[],\"calendarIDs\":[],\"startAt\":800000000},\"breakRule\":{\"kind\":\"none\",\"workMinutes\":45,\"restMinutes\":10,\"allowanceMinutes\":30}," +
                   "\"lock\":{\"kind\":\"usbKey\",\"textLength\":100,\"rangeStart\":1320,\"rangeEnd\":1380,\"delayMinutes\":30,\"usbSerial\":\"ABC123\",\"usbName\":\"Phone\",\"futureKey\":1}," +
                   "\"prayerPauseMinutes\":0,\"icon\":\"book\",\"allowFromOutside\":[\"youtube.com/watch\"],\"somethingNew\":[1,2]}";
        var b = JsonSerializer.Deserialize<BlockList>(json, AppleJson.Options)!;
        Assert.Equal(LockKind.UsbKey, b.Lock.Kind);
        Assert.Equal("ABC123", b.Lock.UsbSerial);
        Assert.NotNull(b.Schedule.StartAt);
        var back = JsonSerializer.Serialize(b, AppleJson.Options);
        Assert.Contains("\"somethingNew\":[1,2]", back);
        Assert.Contains("\"futureKey\":1", back);
        Assert.Contains("\"kind\":\"usbKey\"", back);
        Assert.Contains("\"icon\":\"book\"", back);
    }

    [Fact]
    public void PlatformParsersReadUsbIdsAndUninstallIcons()
    {
        Assert.Equal("00008030ABC", PlatformParsing.UsbSerial(@"USB\VID_05AC&PID_12A8\00008030ABC"));
        Assert.Null(PlatformParsing.UsbSerial(@"USB\VID_8087&PID_0029\5&1A2B&0&3"));
        Assert.Equal(@"C:\Program Files\App\app.exe", PlatformParsing.ExeFromIcon("\"C:\\Program Files\\App\\app.exe\",0"));
        Assert.Null(PlatformParsing.ExeFromIcon(@"C:\App\icon.ico"));
    }

    [Fact]
    public void SummaryReadsLikeTheMac()
    {
        var b = BlockList.New("a"); b.Sites = new() { "a.com", "b.com" }; b.Apps = new() { new BlockedApp { BundleId = "x.exe", Name = "X" } };
        b.Schedule = new BlockSchedule { Mode = ScheduleMode.Weekly, Slots = Enumerable.Range(1, 7).Select(d => new WeeklySlot { Weekday = d, Start = 540, End = 720 }).ToList() };
        Assert.Equal("يحظر 2 مواقع و1 تطبيقات · كل يوم 09:00–12:00 · بدون قفل", BlockSummary.Line(b));
        Assert.Equal(4, BlockTemplates.All.Count);
    }
}

public class FocusPrayerPauseTests
{
    private static PrayerOccurrence Asr(DateTime at) => new(PrayerName.Asr, at, "مثال");

    [Fact]
    public void SessionPausesAtGetReadyAndResumesWithTheTimeLeft()
    {
        var start = new DateTime(2026, 12, 1, 14, 0, 0);
        var s = new FocusSession { Title = "قراءة", Start = start, PlannedEnd = start.AddMinutes(90) };
        var asr = Asr(start.AddMinutes(60));
        Assert.Null(PrayerPause.Due(s, new[] { asr }, start.AddMinutes(30), 60, 5));
        var due = PrayerPause.Due(s, new[] { asr }, start.AddMinutes(56), 60, 5);
        Assert.NotNull(due);
        PrayerPause.Pause(s, PrayerPause.PrepTime(asr, 5), asr.Id);
        Assert.True(s.IsPaused);
        Assert.Equal(TimeSpan.FromMinutes(35), s.Remaining(start.AddMinutes(80)));
        Assert.Null(PrayerPause.Due(s, new[] { asr }, start.AddMinutes(57), 60, 5));
        PrayerPause.Resume(s, start.AddMinutes(75));
        Assert.Equal(start.AddMinutes(110), s.PlannedEnd);
        Assert.Equal(TimeSpan.FromMinutes(90), s.ActiveTime(now: start.AddMinutes(200)));
        Assert.Null(PrayerPause.Due(s, new[] { asr }, start.AddMinutes(76), 60, 5));
    }

    [Fact]
    public void CrossingWarnsAndEndingWhilePausedEndsAtThePause()
    {
        var now = new DateTime(2026, 12, 1, 14, 0, 0);
        var asr = Asr(now.AddMinutes(40));
        Assert.Equal(asr, PrayerPause.Crossing(now, now.AddMinutes(50), new[] { asr }, 5));
        Assert.Null(PrayerPause.Crossing(now, now.AddMinutes(30), new[] { asr }, 5));
        Assert.Equal(35, PrayerPause.MinutesBefore(asr, now, 5));
        var s = new FocusSession { Title = "قراءة", Start = now, PlannedEnd = now.AddMinutes(50) };
        PrayerPause.Pause(s, now.AddMinutes(35), asr.Id);
        PrayerPause.EndWhilePaused(s);
        Assert.Equal(now.AddMinutes(35), s.EndedAt);
        Assert.Null(s.Pauses);
    }

    [Fact]
    public void PausedTimeIsNotFocusOrDistraction()
    {
        var start = new DateTime(2026, 12, 1, 14, 0, 0);
        var s = new FocusSession { Title = "قراءة", Start = start, PlannedEnd = start.AddMinutes(60), EndedAt = start.AddMinutes(60),
            WorkApps = { new BlockedApp { BundleId = "reader.exe" } },
            Pauses = new() { new FocusSession.Pause { Start = start.AddMinutes(20), End = start.AddMinutes(40), PrayerId = "asr@1" } } };
        var ev = new Waqti.Core.Tracking.ActivityEvent { Start = start, End = start.AddMinutes(60), BundleId = "reader.exe", AppName = "Reader", Title = "" };
        var r = FocusRules.Report(s, new[] { ev });
        Assert.Equal(40 * 60, r.OnTask, 0);
        Assert.Equal(0, r.Away, 0);
    }

    [Fact]
    public void SessionsJsonKeepsPresetPausesAndUnknownKeys()
    {
        var json = "[{\"id\":\"6F9619FF-8B86-D011-B42D-00C04FC964FF\",\"title\":\"قراءة\",\"start\":800000000,\"plannedEnd\":800003600,\"workApps\":[],\"workSites\":[],\"keywords\":[]," +
                   "\"blockDistractions\":true,\"note\":\"\",\"presetID\":\"7F9619FF-8B86-D011-B42D-00C04FC964FF\",\"pauses\":[{\"start\":800001000,\"end\":800001600,\"prayerID\":\"asr@1\"}],\"updatedAt\":800000100,\"later\":true}]";
        var list = JsonSerializer.Deserialize<List<FocusSession>>(json, AppleJson.Options)!;
        Assert.NotNull(list[0].PresetId);
        Assert.Single(list[0].Pauses!);
        var back = JsonSerializer.Serialize(list, AppleJson.Options);
        Assert.Contains("\"presetID\":\"7F9619FF-8B86-D011-B42D-00C04FC964FF\"", back);
        Assert.Contains("\"prayerID\":\"asr@1\"", back);
        Assert.Contains("\"later\":true", back);
    }

    [Fact]
    public void SessionBlockUsesItsListOnly()
    {
        var dir = Path.Combine(Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        var e = new BlockEngine(new Settings(), dir);
        var a = BlockList.New("الدراسة"); a.Sites = new() { "a.com" };
        var b = BlockList.New("الكتابة"); b.Sites = new() { "b.com" }; b.Exceptions = new() { "b.com/docs" };
        e.Blocks.AddRange(new[] { a, b });
        var one = e.Contents(b.Id);
        Assert.Equal(new[] { "b.com" }, one.Sites);
        Assert.Equal(new[] { "b.com/docs" }, one.Exceptions);
        Assert.Equal(new[] { "a.com", "b.com" }, e.Contents(null).Sites.OrderBy(x => x));
        var f = new FocusStore(dir);
        f.Start(new FocusSession { Title = "x", Start = DateTime.Now, PlannedEnd = DateTime.Now.AddMinutes(30), PresetId = a.Id, WorkSites = { "a.com" } });
        var sb = f.Tick(e)!;
        Assert.Empty(sb.Sites);
    }
}
