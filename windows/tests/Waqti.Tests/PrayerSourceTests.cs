using System;
using System.IO;
using System.Linq;
using System.Text.Json.Nodes;
using Waqti.Core;
using Waqti.Core.Prayer;
using Waqti.Core.Tracking;
using Xunit;

namespace Waqti.Tests;

/// <summary>Prayer sources (the Mac's PrayerSource / PrayerFetch / PrayerAutoRefresh / PrayerWizard), late marks, the
/// red banner and the reminder card. Samples are small hand-written responses, never fetched.</summary>
public class PrayerSourceTests
{
    private static string TempDir() => Path.Combine(Path.GetTempPath(), "waqti-prayer-" + Guid.NewGuid().ToString("N"));

    [Fact]
    public void SourceJsonHasTheSwiftShapeAndRoundTrips()
    {
        var a = PrayerSource.Aladhan("مثال", "FR", 12, 0);
        var json = a.ToJson();
        Assert.Equal("مثال", (string?)json["aladhan"]?["city"]);
        Assert.Equal(12, (int?)json["aladhan"]?["method"]);
        Assert.Equal(a, PrayerSource.FromJson(json));
        Assert.Equal(PrayerSource.Muis, PrayerSource.FromJson(JsonNode.Parse("{\"muis\":{}}") as JsonObject));
        Assert.Equal("SGR01", PrayerSource.FromJson(JsonNode.Parse("{\"jakim\":{\"zone\":\"SGR01\"}}") as JsonObject)!.Zone);
        Assert.Equal(PrayerSourceKind.Manual, PrayerSource.FromJson(JsonNode.Parse("{\"manual\":{}}") as JsonObject)!.Kind);
        Assert.Null(PrayerSource.FromJson(JsonNode.Parse("{\"unknown\":{}}") as JsonObject));
        Assert.False(PrayerSource.Manual.IsAutomatic);
        Assert.Equal("MY", PrayerSource.Jakim("WLY01").CountryCode);
    }

    [Fact]
    public void OlderSettingsWithOnlyALinkBecomeAYabiladiSource()
    {
        var dir = TempDir();
        Directory.CreateDirectory(dir);
        var s = Settings.Load(dir);
        Assert.Null(s.CurrentPrayerSource);
        s.YabiladiLink = "https://ar.yabiladi.com/prieres/details/1/example.html";
        Assert.Equal(PrayerSourceKind.Yabiladi, s.CurrentPrayerSource!.Kind);
        s.CurrentPrayerSource = PrayerSource.Muis;
        s.Save();
        var again = Settings.Load(dir);
        Assert.Equal(PrayerSourceKind.Muis, again.CurrentPrayerSource!.Kind);
        Assert.DoesNotContain("currentPrayerSource", File.ReadAllText(Path.Combine(dir, "settings.json")));
    }

    [Fact]
    public void OfficialMethodsPerCountry()
    {
        Assert.Equal(21, PrayerMethods.Official("MA"));
        Assert.Equal(4, PrayerMethods.Official("SA"));
        Assert.Equal(3, PrayerMethods.Official("ZZ"));
        Assert.Equal(1, PrayerMethods.School("PK"));
        Assert.Equal(0, PrayerMethods.School("EG"));
        Assert.True(PrayerOfficial.IsSupported("SG"));
        Assert.False(PrayerOfficial.IsSupported("EG"));
        Assert.Contains("MA", PrayerCountries.Codes);
        Assert.True(PrayerCountries.Matches("FR", "fra"));
        Assert.True(PrayerCountries.Matches("FR", "fr"));
    }

    [Fact]
    public void AladhanInstantsAreWrittenInTheCityTimeZone()
    {
        var json = """
        {"code":200,"data":[
         {"timings":{"Fajr":"2026-12-01T05:10:00+00:00","Sunrise":"2026-12-01T07:00:00+00:00","Dhuhr":"2026-12-01T11:40:00+00:00",
                     "Asr":"2026-12-01T14:10:00+00:00","Maghrib":"2026-12-01T16:00:00+00:00","Isha":"2026-12-01T17:40:00+00:00"},
          "date":{"gregorian":{"date":"01-12-2026"}},"meta":{"timezone":"Europe/Paris"}},
         {"timings":{"Fajr":"06:11 (CET)","Sunrise":"08:01","Dhuhr":"12:41","Asr":"15:11","Maghrib":"17:01","Isha":"18:41"},
          "date":{"gregorian":{"date":"02-12-2026"}},"meta":{"timezone":"Europe/Paris"}}
        ]}
        """;
        var m = PrayerFetch.ParseAladhan(json, "مثال", 12);
        Assert.Equal(2, m.Days.Count);
        Assert.Equal(new ClockTime(6, 10), m.Days[0].Time(PrayerName.Fajr));     // +1 h in Paris in December
        Assert.Equal(new ClockTime(18, 40), m.Days[0].Time(PrayerName.Isha));
        Assert.Equal(new ClockTime(6, 11), m.Days[1].Time(PrayerName.Fajr));     // plain "HH:MM (zone)" form
        Assert.Equal("Aladhan (method 12)", m.Source);
        Assert.Equal("2026-12-01", m.Days[0].Id);
    }

    [Fact]
    public void AladhanErrorsAreReadable()
    {
        Assert.Throws<PrayerFetchException>(() => PrayerFetch.ParseAladhan("""{"code":400,"data":"Unable to geocode address."}""", "x", 3));
        Assert.Throws<PrayerFetchException>(() => PrayerFetch.ParseAladhan("""{"code":200,"data":[]}""", "x", 3));
        Assert.Throws<PrayerFetchException>(() => PrayerFetch.ParseAladhan("not json", "x", 3));
    }

    [Fact]
    public void MuisKeepsTheCurrentAndNextMonth()
    {
        var json = """
        {"result":{"records":[
          {"Date":"2027-01-01","Subuh":"5:40","Syuruk":"7:05","Zohor":"13:08","Asar":"16:31","Maghrib":"19:09","Isyak":"20:23"},
          {"Date":"2026-12-02","Subuh":"5:31","Syuruk":"6:54","Zohor":"12:57","Asar":"16:20","Maghrib":"18:57","Isyak":"20:11"},
          {"Date":"2026-12-01","Subuh":"5:30","Syuruk":"6:53","Zohor":"12:56","Asar":"16:19","Maghrib":"18:56","Isyak":"20:10"},
          {"Date":"2026-10-01","Subuh":"5:30","Syuruk":"6:53","Zohor":"12:56","Asar":"16:19","Maghrib":"18:56","Isyak":"20:10"},
          {"Date":"2026-12-03","Subuh":"5:31"}
        ]}}
        """;
        var months = PrayerFetch.ParseMuis(json, new DateTime(2026, 12, 12));
        Assert.Equal(2, months.Count);
        Assert.Equal(new[] { "2026-12-01", "2026-12-02" }, months[0].Days.Select(d => d.Id));
        Assert.Equal(new ClockTime(5, 30), months[0].Days[0].Time(PrayerName.Fajr));
        Assert.Equal("Asia/Singapore", months[0].TimeZoneId);
        Assert.Equal("2027-01-01", months[1].Days[0].Id);
    }

    [Fact]
    public void JakimReadsMalayMonthNames()
    {
        var json = """
        {"prayerTime":[
          {"date":"01-Dis-2026","fajr":"05:52:00","syuruk":"07:03:00","dhuhr":"13:05:00","asr":"16:27:00","maghrib":"19:02:00","isha":"20:16:00"},
          {"date":"02-Dis-2026","fajr":"05:52:00","syuruk":"07:04:00","dhuhr":"13:05:00","asr":"16:28:00","maghrib":"19:02:00","isha":"20:17:00"},
          {"date":"01-Jan-2027","fajr":"06:00:00","syuruk":"07:15:00","dhuhr":"13:15:00","asr":"16:39:00","maghrib":"19:13:00","isha":"20:28:00"}
        ]}
        """;
        var months = PrayerFetch.ParseJakim(json, "WLY01", new DateTime(2026, 12, 12));
        Assert.Equal(2, months.Count);
        Assert.Equal("Kuala Lumpur", months[0].City);
        Assert.Equal("JAKIM e-solat (WLY01)", months[0].Source);
        Assert.Equal(new ClockTime(5, 52), months[0].Days[0].Time(PrayerName.Fajr));
        Assert.Equal(12, months[0].Days[0].Month);
        Assert.Throws<PrayerFetchException>(() => PrayerFetch.ParseJakim("""{"status":"NO_RECORD!"}""", "WLY01"));
        Assert.Equal("datestart=2026-12-01&dateend=2027-01-31", PrayerFetch.JakimRange(new DateTime(2026, 12, 12)));
        Assert.Contains("zone=WLY01", PrayerFetch.JakimUrl("WLY01"));
    }

    private static PrayerStore StoreWith(DateTime from, int days)
    {
        var dir = TempDir();
        var st = new PrayerStore(dir);
        var m = new PrayerMonth { City = "مثال", TimeZoneId = "" };
        for (int i = 0; i < days; i++)
        {
            var d = from.AddDays(i);
            var day = new PrayerDay { Year = d.Year, Month = d.Month, Day = d.Day };
            foreach (var p in PrayerNames.All) day.Times[p] = new ClockTime(5 + (int)p * 3, 0);
            m.Days.Add(day);
        }
        if (days > 0) st.Add(m);
        return st;
    }

    [Fact]
    public void AutoRefreshRunsAtMostOnceADayAndOnlyWhenNeeded()
    {
        var now = new DateTime(2026, 12, 12, 10, 0, 0);
        var full = StoreWith(now.Date.AddDays(-11), 40);
        var empty = StoreWith(now.Date, 0);
        var muis = PrayerSource.Muis;
        Assert.False(PrayerAutoRefresh.Needed(null, empty, null, nowOpt: now));
        Assert.False(PrayerAutoRefresh.Needed(PrayerSource.Manual, empty, null, nowOpt: now));
        Assert.True(PrayerAutoRefresh.Needed(muis, empty, null, nowOpt: now));
        Assert.True(PrayerAutoRefresh.Needed(muis, empty, now.Date, nowOpt: now));          // fetched today but today is missing
        Assert.False(PrayerAutoRefresh.Needed(muis, full, now.Date, nowOpt: now));         // fetched today and covered
        Assert.False(PrayerAutoRefresh.Needed(muis, full, now.Date.AddDays(-1), nowOpt: now)); // 28 days left
        Assert.True(PrayerAutoRefresh.Needed(muis, full, now.Date, force: true, nowOpt: now));
        var y = PrayerSource.Yabiladi("https://ar.yabiladi.com/prieres/details/1/example.html");
        Assert.False(PrayerAutoRefresh.Needed(y, full, now.Date.AddDays(-1), nowOpt: now)); // yabiladi: plenty left, mid-month
        Assert.True(PrayerAutoRefresh.Needed(y, full, now.Date.AddDays(-1), nowOpt: new DateTime(2027, 1, 18)));
    }

    [Fact]
    public void RedBannerWhenTimesAreMissingOrEndingWithoutRefresh()
    {
        var now = new DateTime(2026, 12, 12, 10, 0, 0);
        Assert.Equal(PrayerAlert.Missing, StoreWith(now.Date, 0).Alert(true, now));
        var short_ = StoreWith(now.Date, 3);
        Assert.Equal(PrayerAlert.EndingSoon, short_.Alert(false, now));
        Assert.Null(short_.Alert(true, now));
        short_.RefreshFailed = true;
        Assert.Equal(PrayerAlert.EndingSoon, short_.Alert(true, now));
        Assert.Null(StoreWith(now.Date, 20).Alert(false, now));
    }

    [Fact]
    public void WizardQueryLinkAndPromptAreGeneric()
    {
        L.Load("ar");
        var q = PrayerWizard.SearchQuery("  مثال  ", "بلد");
        Assert.Equal("مواقيت الصلاة الشهرية مثال بلد وزارة الأوقاف", q);
        Assert.StartsWith("https://www.google.com/search?q=", PrayerWizard.SearchUrl(q));
        Assert.DoesNotContain(" ", PrayerWizard.SearchUrl(q));
        var p = PrayerWizard.AiPrompt("", "بلد", new DateTime(2027, 2, 5), "Europe/Paris");
        Assert.Contains("# month: 2027-02", p);
        Assert.Contains("# timezone: Europe/Paris", p);
        Assert.Contains("# city: اسم المدينة", p);
        Assert.Contains("2027-02-01,06:38", p);
        // The example line of the prompt is a valid file for the app.
        var csv = string.Join("\n", p.Split('\n').Select(l => l.Trim()).Where(l => l.StartsWith("#") || l.StartsWith("date,") || l.StartsWith("2027-02-01")));
        Assert.Single(PrayerFile.Parse(csv.Replace("# city: اسم المدينة", "# city: مثال")).Days);
    }

    [Fact]
    public void LateMarksUseTheMacFiles()
    {
        var dir = TempDir();
        var log = new PrayerLogStore(dir);
        var occ = new PrayerOccurrence(PrayerName.Asr, new DateTime(2026, 12, 1, 15, 52, 0), "مثال");
        log.Set(occ, PrayerMark.Late);
        Assert.Equal("[\"" + occ.Id + "\"]", File.ReadAllText(Path.Combine(dir, "prayer-late.json")));
        Assert.Contains("true", File.ReadAllText(Path.Combine(dir, "prayer-log.json")));
        var again = new PrayerLogStore(dir);
        Assert.Equal(PrayerMark.Late, again.MarkFor(occ.Id));
        var c = again.Check(occ, Array.Empty<ActivityEvent>(), 60, occ.Date.AddHours(5));
        Assert.Equal(PrayerMark.Late, c.Shown);
        again.Set(occ, PrayerMark.OnTime);
        Assert.Equal("[]", File.ReadAllText(Path.Combine(dir, "prayer-late.json")));
        again.Set(occ, (PrayerMark?)null);
        Assert.Null(again.MarkFor(occ.Id));
        // A late mark without "true" in prayer-log.json is ignored.
        File.WriteAllText(Path.Combine(dir, "prayer-late.json"), "[\"" + occ.Id + "\"]");
        Assert.Null(new PrayerLogStore(dir).MarkFor(occ.Id));
    }

    [Fact]
    public void AHandAddedPrayerEntryCountsAsLeavingToPray()
    {
        var log = new PrayerLogStore(TempDir());
        var adhan = new DateTime(2026, 12, 1, 13, 0, 0);
        var occ = new PrayerOccurrence(PrayerName.Dhuhr, adhan, "مثال");
        var work = new ActivityEvent { Start = adhan.AddMinutes(-30), End = adhan.AddMinutes(60), BundleId = "notepad.exe", AppName = "Notepad" };
        var prayer = new ActivityEvent { Start = adhan.AddMinutes(10), End = adhan.AddMinutes(25), BundleId = "waqt.manual", AppName = "صلاة الظهر" };
        var c = log.Check(occ, new[] { work, prayer }, 60, adhan.AddHours(3));
        Assert.Equal(CheckStatus.OnTime, c.Status);
        Assert.Equal(600, c.Delay);
        Assert.True(PrayerLogStore.IsPrayerEntry(prayer with { AppName = "Prayer" }));
        Assert.False(PrayerLogStore.IsPrayerEntry(prayer with { AppName = "Lunch" }));
        Assert.Equal(CheckStatus.Stayed, log.Check(occ, new[] { work with { End = adhan.AddHours(3) } }, 60, adhan.AddHours(3)).Status);
    }

    [Fact]
    public void RemindersLoadAndRotate()
    {
        Assert.NotEmpty(Reminder.All);
        Assert.Equal(Reminder.All.Count, Reminder.Order.Count);
        Assert.Equal(Reminder.Order.Select(r => r.Id), Reminder.Shuffle(Reminder.All, 0x5741_5154_4932UL).Select(r => r.Id));
        int n = Reminder.Order.Count;
        var t = new DateTime(2026, 12, 1, 10, 0, 0, DateTimeKind.Utc);
        var i = Reminder.Index(t, 3, 0, n);
        Assert.InRange(i, 0, n - 1);
        Assert.Equal((i + 1) % n, Reminder.Index(t.AddHours(1), 3, 0, n));
        Assert.Equal((i + 1) % n, Reminder.Index(t, 4, 0, n));
        Assert.InRange(Reminder.Index(t, 0, -1000, n), 0, n - 1);
        var q = Reminder.All.First(r => r.Kind == "quran");
        L.Load("ar");
        Assert.StartsWith("﴿", q.Display);
    }
}
