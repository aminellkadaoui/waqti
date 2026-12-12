using System;
using System.IO;
using System.Linq;
using Waqti.Core;
using Waqti.Core.Calendar;
using Waqti.Core.Prayer;
using Xunit;

namespace Waqti.Tests;

internal static class Fixture
{
    public static string Path(string name) => System.IO.Path.Combine(AppContext.BaseDirectory, "fixtures", name);
    public static string Read(string name) => File.ReadAllText(Path(name));
}

public class PrayerFileTests
{
    public PrayerFileTests() => L.Load("ar");

    [Fact]
    public void ParsesTheSampleMonth()
    {
        var m = PrayerFile.Parse(Fixture.Read("example-december-2026.csv"));
        Assert.Equal("مثال", m.City);
        Assert.Equal("Africa/Casablanca", m.TimeZoneId);
        Assert.Equal(31, m.Days.Count);
        var first = m.Days[0];
        Assert.Equal("2026-12-01", first.Id);
        Assert.Equal(new ClockTime(6, 30), first.Time(PrayerName.Fajr));
        Assert.Equal(new ClockTime(15, 48), first.Time(PrayerName.Asr));
    }

    [Fact]
    public void AcceptsArabicDigitsBomAndCrlf()
    {
        var text = "﻿# city: مثال\r\ndate,fajr,sunrise,dhuhr,asr,maghrib,isha\r\n٢٠٢٦-١٢-٠١,٠٦:٣٨,08:07,13h18,15:52,18:17,19:38\r\n";
        var m = PrayerFile.Parse(text);
        Assert.Equal("مثال", m.City);
        Assert.Single(m.Days);
        Assert.Equal("2026-12-01", m.Days[0].Id);
        Assert.Equal(new ClockTime(6, 38), m.Days[0].Time(PrayerName.Fajr));
        Assert.Equal(new ClockTime(13, 18), m.Days[0].Time(PrayerName.Dhuhr));
    }

    [Fact]
    public void RejectsTwelveHourTimes()
    {
        var text = "date,fajr,sunrise,dhuhr,asr,maghrib,isha\n2026-12-01,06:38,08:07,13:18,3:52,18:17,19:38\n";
        var e = Assert.Throws<PrayerParseException>(() => PrayerFile.Parse(text));
        Assert.Contains("2", e.Message);   // line number
    }

    [Fact]
    public void RejectsMissingHeaderAndEmptyFiles()
    {
        Assert.Throws<PrayerParseException>(() => PrayerFile.Parse("2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38"));
        Assert.Throws<PrayerParseException>(() => PrayerFile.Parse("  \n \n"));
        Assert.Throws<PrayerParseException>(() => PrayerFile.Parse("date,fajr,sunrise,dhuhr,asr,maghrib,isha\n"));
    }

    [Fact]
    public void NewestSheetWinsAndStoreRoundTripsTheMacJson()
    {
        var dir = System.IO.Path.Combine(System.IO.Path.GetTempPath(), "waqti-test-" + Guid.NewGuid().ToString("N"));
        Directory.CreateDirectory(dir);
        var store = new PrayerStore(dir);
        store.Add(PrayerFile.Parse("date,fajr,dhuhr\n2026-12-01,06:00,13:00\n2026-12-02,06:01,13:00\n"));
        store.Add(PrayerFile.Parse("# city: B\ndate,fajr,dhuhr\n2026-12-02,06:05,13:05\n"));
        Assert.Null(store.LastError);
        Assert.Equal(2, store.Months.Count);
        Assert.Equal(new ClockTime(6, 5), store.Months.SelectMany(m => m.Days).Single(d => d.Id == "2026-12-02").Time(PrayerName.Fajr));
        var json = File.ReadAllText(System.IO.Path.Combine(dir, "prayer-months.json"));
        Assert.Contains("\"timeZoneID\"", json);
        Assert.Contains("\"fajr\"", json);
        var again = new PrayerStore(dir);
        Assert.Equal(2, again.Months.Sum(m => m.Days.Count));
        Assert.Equal(new ClockTime(13, 5), again.Months.Last().Days[0].Time(PrayerName.Dhuhr));
    }

    [Fact]
    public void ReadsTheSwiftUnkeyedTimesLayout()
    {
        // Swift's JSONEncoder writes a [Prayer: ClockTime] dictionary as an array of alternating keys and values.
        var json = "[{\"city\":\"مثال\",\"source\":\"\",\"timeZoneID\":\"Africa/Casablanca\",\"importedAt\":786000000," +
                   "\"days\":[{\"date\":{\"year\":2026,\"month\":12,\"day\":1},\"times\":[\"fajr\",{\"hour\":6,\"minute\":38},\"isha\",{\"hour\":19,\"minute\":38}]}]}]";
        var months = PrayerStore.Decode(json);
        Assert.Single(months);
        Assert.Equal(new ClockTime(19, 38), months[0].Days[0].Time(PrayerName.Isha));
    }

    [Fact]
    public void PrayerInstantUsesTheSheetTimeZone()
    {
        var m = PrayerFile.Parse("# timezone: Africa/Casablanca\ndate,fajr\n2026-12-01,06:38\n");
        var at = m.DateOf(PrayerName.Fajr, m.Days[0])!.Value;
        var casa = TimeZoneInfo.FindSystemTimeZoneById("Africa/Casablanca");
        var wall = TimeZoneInfo.ConvertTime(at, casa);
        Assert.Equal(6, wall.Hour);
        Assert.Equal(38, wall.Minute);
    }
}

public class YabiladiTests
{
    public YabiladiTests() => L.Load("ar");

    [Fact]
    public void ParsesTheSavedNadorPage()
    {
        var html = Fixture.Read("yabiladi-nador.html");
        Assert.Equal("الناظور", YabiladiImport.CityName(html));
        var m = YabiladiImport.Parse(html, YabiladiImport.CityName(html)!, new DateTime(2026, 12, 12));
        Assert.Equal("الناظور", m.City);
        Assert.Equal("Africa/Casablanca", m.TimeZoneId);
        Assert.Equal(21, m.Days.Count);
        var day = m.Days.Single(d => d.Id == "2026-12-12");
        Assert.Equal(new ClockTime(12, 11), day.Time(PrayerName.Dhuhr));
        Assert.Equal(new ClockTime(5, 35), day.Time(PrayerName.Fajr));
        Assert.Null(day.Time(PrayerName.Sunrise));
        Assert.Equal("2026-12-31", m.Days.Last().Id);
    }

    [Fact]
    public void JanuaryRowsOnADecemberPageAreNextYear()
    {
        var html = "<table><tr><td>الجمعة 1/1</td><td>06:40</td><td>13:20</td><td>15:55</td><td>18:20</td><td>19:40</td></tr></table>";
        var m = YabiladiImport.Parse(html, "x", new DateTime(2026, 12, 30));
        Assert.Equal("2027-01-01", m.Days[0].Id);
    }

    [Fact]
    public void OnlyYabiladiPrayerLinksAreSupported()
    {
        Assert.True(YabiladiImport.IsSupported("https://ar.yabiladi.com/prieres/details/91/nador.html"));
        Assert.False(YabiladiImport.IsSupported("https://example.com/prieres/x"));
        Assert.False(YabiladiImport.IsSupported("not a link"));
    }

    [Fact]
    public void PageWithoutRowsThrows()
    {
        Assert.Throws<PrayerParseException>(() => YabiladiImport.Parse("<html></html>", "x"));
    }
}

public class IcsTests
{
    [Fact]
    public void ParsesEventsRecurrencesAndAllDay()
    {
        var ics = Fixture.Read("calendar.ics");
        Assert.Equal("Work", IcsCalendar.CalendarName(ics));
        var from = new DateTime(2026, 12, 13, 0, 0, 0, DateTimeKind.Local);
        var week = IcsCalendar.Parse(ics, "f1", from, from.AddDays(7));
        var once = week.Single(e => e.Title == "Team meeting");
        Assert.Equal(new DateTime(2026, 12, 14, 9, 0, 0, DateTimeKind.Utc), once.Start.ToUniversalTime());
        Assert.Equal(TimeSpan.FromMinutes(90), once.End - once.Start);
        Assert.Equal("Room 1", once.Location);
        Assert.False(once.AllDay);
        Assert.Single(week, e => e.Title == "Weekly review");
        var allDay = week.Single(e => e.AllDay);
        Assert.Equal(new DateTime(2026, 12, 16), allDay.Start.Date);
        Assert.All(week, e => Assert.Equal("f1", e.FeedId));

        var month = IcsCalendar.Parse(ics, "f1", new DateTime(2026, 12, 1), new DateTime(2027, 1, 1));
        Assert.Equal(4, month.Count(e => e.Title == "Weekly review"));
    }

    [Fact]
    public void WebcalLinksBecomeHttps()
    {
        Assert.Equal("https://p01-caldav.icloud.com/x.ics", IcsCalendar.NormalizeUrl(" webcal://p01-caldav.icloud.com/x.ics "));
    }
}
