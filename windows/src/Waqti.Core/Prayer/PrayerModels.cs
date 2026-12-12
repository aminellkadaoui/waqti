using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace Waqti.Core.Prayer;

/// <summary>The six daily times printed on the Moroccan Ministry of Habous monthly sheet.</summary>
public enum PrayerName { Fajr, Sunrise, Dhuhr, Asr, Maghrib, Isha }

public static class PrayerNames
{
    public static readonly PrayerName[] All = { PrayerName.Fajr, PrayerName.Sunrise, PrayerName.Dhuhr, PrayerName.Asr, PrayerName.Maghrib, PrayerName.Isha };

    public static string Raw(this PrayerName p) => p switch
    {
        PrayerName.Fajr => "fajr", PrayerName.Sunrise => "sunrise", PrayerName.Dhuhr => "dhuhr",
        PrayerName.Asr => "asr", PrayerName.Maghrib => "maghrib", _ => "isha",
    };

    public static PrayerName? FromRaw(string s) => All.Cast<PrayerName?>().FirstOrDefault(p => p!.Value.Raw() == s);

    public static string LocalizedName(this PrayerName p) => p switch
    {
        PrayerName.Fajr => L.T("الفجر"), PrayerName.Sunrise => L.T("الشروق"), PrayerName.Dhuhr => L.T("الظهر"),
        PrayerName.Asr => L.T("العصر"), PrayerName.Maghrib => L.T("المغرب"), _ => L.T("العشاء"),
    };

    /// <summary>Sunrise is a time, not a prayer.</summary>
    public static bool IsPrayer(this PrayerName p) => p != PrayerName.Sunrise;
}

/// <summary>Wall-clock time as printed on the sheet ("13:18").</summary>
public readonly record struct ClockTime(int Hour, int Minute) : IComparable<ClockTime>
{
    public int Minutes => Hour * 60 + Minute;
    public string Text => $"{Hour:00}:{Minute:00}";
    public int CompareTo(ClockTime other) => Minutes.CompareTo(other.Minutes);
    public override string ToString() => Text;

    /// <summary>"13:18", "13h18", Arabic-Indic digits accepted.</summary>
    public static ClockTime? Parse(string text)
    {
        var parts = text.Trim().Replace("h", ":").Split(':');
        if (parts.Length != 2) return null;
        if (!int.TryParse(WesternDigits(parts[0]).Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var h)) return null;
        if (!int.TryParse(WesternDigits(parts[1]).Trim(), NumberStyles.None, CultureInfo.InvariantCulture, out var m)) return null;
        if (h < 0 || h > 23 || m < 0 || m > 59) return null;
        return new ClockTime(h, m);
    }

    /// <summary>Accepts Arabic-Indic digits too (٠١٢٣…), as copied from Arabic PDFs.</summary>
    public static string WesternDigits(string s)
    {
        var chars = s.ToCharArray();
        for (int i = 0; i < chars.Length; i++)
        {
            char c = chars[i];
            if (c >= '٠' && c <= '٩') chars[i] = (char)('0' + (c - '٠'));
            else if (c >= '۰' && c <= '۹') chars[i] = (char)('0' + (c - '۰'));
        }
        return new string(chars);
    }
}

public sealed class PrayerDay
{
    public int Year { get; set; }
    public int Month { get; set; }
    public int Day { get; set; }
    public Dictionary<PrayerName, ClockTime> Times { get; set; } = new();

    public string Id => $"{Year:0000}-{Month:00}-{Day:00}";
    public ClockTime? Time(PrayerName p) => Times.TryGetValue(p, out var t) ? t : null;
    public DateTime Date => new(Year, Month, Day);
}

/// <summary>One imported monthly sheet.</summary>
public sealed class PrayerMonth
{
    public string City { get; set; } = "";
    public string Source { get; set; } = "";
    public string TimeZoneId { get; set; } = "";
    public List<PrayerDay> Days { get; set; } = new();
    public DateTime ImportedAt { get; set; } = DateTime.Now;

    public string Id => $"{City}|{Days.FirstOrDefault()?.Id ?? ""}";

    public string Title
    {
        get
        {
            var first = Days.FirstOrDefault();
            return first == null ? City : $"{City} · {MonthName(first.Month)} {first.Year}";
        }
    }

    /// <summary>Moroccan month names in Arabic (as on the Habous sheet); the culture's names otherwise.</summary>
    public static string MonthName(int m)
    {
        if (m < 1 || m > 12) return m.ToString(CultureInfo.InvariantCulture);
        if (L.IsRightToLeft) return MoroccanMonths[m - 1];
        var name = L.Culture.DateTimeFormat.MonthNames[m - 1];
        return name.Length > 0 ? char.ToUpper(name[0], L.Culture) + name[1..] : name;
    }

    public static readonly string[] MoroccanMonths =
        { "يناير", "فبراير", "مارس", "أبريل", "ماي", "يونيو", "يوليوز", "غشت", "شتنبر", "أكتوبر", "نونبر", "دجنبر" };

    public TimeZoneInfo TimeZone
    {
        get
        {
            if (!string.IsNullOrEmpty(TimeZoneId))
                try { return TimeZoneInfo.FindSystemTimeZoneById(TimeZoneId); } catch { }
            return TimeZoneInfo.Local;
        }
    }

    /// <summary>Exact instant of a prayer on a day, in the sheet's time zone, returned as local time.</summary>
    public DateTime? DateOf(PrayerName p, PrayerDay d)
    {
        var t = d.Time(p);
        if (t == null) return null;
        var wall = new DateTime(d.Year, d.Month, d.Day, t.Value.Hour, t.Value.Minute, 0, DateTimeKind.Unspecified);
        try { return TimeZoneInfo.ConvertTimeToUtc(wall, TimeZone).ToLocalTime(); }
        catch { return DateTime.SpecifyKind(wall, DateTimeKind.Local); }
    }
}

public readonly record struct PrayerOccurrence(PrayerName Prayer, DateTime Date, string City)
{
    /// <summary>Same id as the Mac app ("fajr@1764570000.0"), so prayer-log.json is shared.</summary>
    public string Id
    {
        get
        {
            var s = AppleJson.ToUnix(Date).ToString("R", CultureInfo.InvariantCulture);
            if (!s.Contains('.') && !s.Contains('E')) s += ".0";
            return $"{Prayer.Raw()}@{s}";
        }
    }
}
