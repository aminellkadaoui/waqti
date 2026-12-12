using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Serialization;
using Waqti.Core.Tracking;

namespace Waqti.Core.Blocking;

/// <summary>A block list, like a Cold Turkey "block": what is blocked, when, with which break and which lock.
/// Saved in blocks.json with the Mac app's JSON layout.</summary>
public sealed class BlockList
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public string Name { get; set; } = "";
    public bool Enabled { get; set; }
    public List<string> Sites { get; set; } = new();
    public List<string> Exceptions { get; set; } = new();
    public List<BlockedApp> Apps { get; set; } = new();
    public BlockSchedule Schedule { get; set; } = new();
    public BreakRule BreakRule { get; set; } = new();
    public BlockLock Lock { get; set; } = new();
    /// <summary>Minutes the block pauses at each adhan (0 = keeps blocking).</summary>
    public int PrayerPauseMinutes { get; set; }

    public static BlockList New(string name) => new() { Name = name };

    public BlockList Clone() => System.Text.Json.JsonSerializer.Deserialize<BlockList>(
        System.Text.Json.JsonSerializer.Serialize(this, AppleJson.Options), AppleJson.Options)!;

    /// <summary>Name of the quick-focus block in the current language. Older names in other languages still match.</summary>
    public static string QuickFocusName => L.T("تركيز سريع");
    public static bool IsQuickFocus(BlockList b) =>
        b.Name == QuickFocusName || new[] { "تركيز سريع", "Quick focus", "Concentration rapide", "Enfoque rápido" }.Contains(b.Name);
}

/// <summary>An app to close. On Windows the id is the program file name in lower case ("discord.exe").</summary>
public sealed class BlockedApp
{
    [JsonPropertyName("bundleID")] public string BundleId { get; set; } = "";
    public string Name { get; set; } = "";
}

public sealed class WeeklySlot
{
    /// <summary>1 = Sunday … 7 = Saturday (Swift's Calendar weekday).</summary>
    public int Weekday { get; set; }
    /// <summary>Minutes from midnight, multiples of 15.</summary>
    public int Start { get; set; }
    public int End { get; set; }
    public bool Contains(int weekday, int minute) => weekday == Weekday && minute >= Start && minute < End;
    public override bool Equals(object? o) => o is WeeklySlot s && s.Weekday == Weekday && s.Start == Start && s.End == End;
    public override int GetHashCode() => HashCode.Combine(Weekday, Start, End);
}

public readonly record struct WeekCell(int Weekday, int Minute);

public enum ScheduleMode { Always, Weekly, Calendar }

public sealed class BlockSchedule
{
    public ScheduleMode Mode { get; set; } = ScheduleMode.Always;
    public List<WeeklySlot> Slots { get; set; } = new();
    /// <summary>Calendars whose events switch the block on. On Windows: ids of the iCal feeds you added.</summary>
    [JsonPropertyName("calendarIDs")] public List<string> CalendarIds { get; set; } = new();

    [JsonIgnore]
    public string Label => Mode switch
    {
        ScheduleMode.Always => L.T("دائم"),
        ScheduleMode.Weekly => Slots.Count == 0 ? L.T("جدول أسبوعي فارغ") : L.T("جدول أسبوعي"),
        _ => CalendarIds.Count == 0 ? L.T("من التقويم: لم تختر تقويمًا") : L.T("من التقويم"),
    };

    /// <summary>Weekly slots stored per 15-minute cell; merge neighbours after painting.</summary>
    public static List<WeeklySlot> Merged(IEnumerable<WeekCell> cells)
    {
        var set = cells.ToHashSet();
        var list = new List<WeeklySlot>();
        for (int day = 1; day <= 7; day++)
        {
            var mins = set.Where(c => c.Weekday == day).Select(c => c.Minute).OrderBy(m => m).ToList();
            int? start = null; int prev = -15;
            foreach (var m in mins)
            {
                if (start == null) start = m;
                else if (m != prev + 15) { list.Add(new WeeklySlot { Weekday = day, Start = start.Value, End = prev + 15 }); start = m; }
                prev = m;
            }
            if (start != null) list.Add(new WeeklySlot { Weekday = day, Start = start.Value, End = prev + 15 });
        }
        return list;
    }

    [JsonIgnore]
    public HashSet<WeekCell> Cells
    {
        get
        {
            var set = new HashSet<WeekCell>();
            foreach (var s in Slots) for (int m = s.Start; m < s.End; m += 15) set.Add(new WeekCell(s.Weekday, m));
            return set;
        }
    }
}

public enum BreakKind { None, Pomodoro, Allowance }

public sealed class BreakRule
{
    public BreakKind Kind { get; set; } = BreakKind.None;
    public int WorkMinutes { get; set; } = 45;
    public int RestMinutes { get; set; } = 10;
    /// <summary>Allowance: minutes per day you may still use the blocked items.</summary>
    public int AllowanceMinutes { get; set; } = 30;

    [JsonIgnore]
    public string Label => Kind switch
    {
        BreakKind.None => L.T("بدون استراحة"),
        BreakKind.Pomodoro => L.T("بومودورو %lld/%lld", WorkMinutes, RestMinutes),
        _ => L.T("مسموح %lld د في اليوم", AllowanceMinutes),
    };
}

public enum LockKind { None, Timer, RandomText, Range, Delay, Restart }

public sealed class BlockLock
{
    public LockKind Kind { get; set; } = LockKind.None;
    public DateTime? Until { get; set; }
    public int TextLength { get; set; } = 100;
    public int RangeStart { get; set; } = 22 * 60;
    public int RangeEnd { get; set; } = 23 * 60;
    public int DelayMinutes { get; set; } = 30;
    public DateTime? UnlockRequestedAt { get; set; }
    public DateTime? LockedAt { get; set; }

    [JsonIgnore]
    public string Label => Kind switch
    {
        LockKind.None => L.T("بدون قفل"),
        LockKind.Timer => Until is DateTime u ? L.T("مقفل حتى %@", Short(u)) : L.T("مؤقت"),
        LockKind.RandomText => L.T("نص عشوائي من %lld حرف", TextLength),
        LockKind.Range => L.T("التعديل فقط %@–%@", Hm(RangeStart), Hm(RangeEnd)),
        LockKind.Delay => L.T("مهلة %lld د", DelayMinutes),
        _ => L.T("حتى إعادة التشغيل"),
    };

    public static string Hm(int m) => $"{m / 60:00}:{m % 60:00}";
    /// <summary>"EEE HH:mm"</summary>
    public static string Short(DateTime d) => $"{L.Culture.DateTimeFormat.GetAbbreviatedDayName(d.DayOfWeek)} {Format.Clock(d)}";
}

public enum LockState { Free, NeedsText, Blocked }

/// <summary>Can the user change or switch off this block right now?</summary>
public readonly record struct LockCheck(LockState State, int TextLength = 0, string Reason = "")
{
    public static readonly LockCheck Free = new(LockState.Free);

    public static LockCheck Check(BlockLock l, DateTime? now = null, DateTime? bootTime = null)
    {
        var n = now ?? DateTime.Now;
        switch (l.Kind)
        {
            case LockKind.None: return Free;
            case LockKind.Timer:
                if (l.Until is not DateTime u || n >= u) return Free;
                return new LockCheck(LockState.Blocked, Reason: L.T("مقفل حتى %@.", BlockLock.Short(u)));
            case LockKind.RandomText: return new LockCheck(LockState.NeedsText, l.TextLength);
            case LockKind.Range:
                int m = n.Hour * 60 + n.Minute;
                bool inside = l.RangeStart <= l.RangeEnd ? (m >= l.RangeStart && m < l.RangeEnd) : (m >= l.RangeStart || m < l.RangeEnd);
                return inside ? Free : new LockCheck(LockState.Blocked, Reason: L.T("يمكنك التعديل فقط بين %@ و%@.", BlockLock.Hm(l.RangeStart), BlockLock.Hm(l.RangeEnd)));
            case LockKind.Delay:
                if (l.UnlockRequestedAt is not DateTime r) return new LockCheck(LockState.Blocked, Reason: L.T("اطلب فتح القفل، وسيُفتح بعد %lld دقيقة.", l.DelayMinutes));
                var ready = r.AddMinutes(l.DelayMinutes);
                return n >= ready ? Free : new LockCheck(LockState.Blocked, Reason: L.T("يُفتح القفل %@.", BlockLock.Short(ready)));
            default:
                if (l.LockedAt is not DateTime at) return Free;
                return (bootTime ?? BootTime()) > at ? Free : new LockCheck(LockState.Blocked, Reason: L.T("لا يُفتح القفل إلا بعد إعادة تشغيل الجهاز."));
        }
    }

    public static DateTime BootTime() => DateTime.Now - TimeSpan.FromMilliseconds(Environment.TickCount64);

    public static string RandomText(int n)
    {
        const string chars = "abcdefghijkmnpqrstuvwxyzABCDEFGHJKLMNPQRSTUVWXYZ23456789";
        var rnd = Random.Shared;
        return new string(Enumerable.Range(0, n).Select(_ => chars[rnd.Next(chars.Length)]).ToArray());
    }
}

/// <summary>Ready-made site lists for the Import menu.</summary>
public static class SiteCategories
{
    public static IReadOnlyList<(string name, string[] sites)> All => new List<(string, string[])>
    {
        (L.T("التواصل الاجتماعي"), new[] { "instagram.com", "facebook.com", "x.com", "twitter.com", "tiktok.com", "snapchat.com", "reddit.com", "threads.net", "pinterest.com", "linkedin.com" }),
        (L.T("فيديو"), new[] { "youtube.com", "netflix.com", "twitch.tv", "primevideo.com", "disneyplus.com", "shahid.mbc.net", "vimeo.com" }),
        (L.T("أخبار"), new[] { "news.google.com", "cnn.com", "bbc.com", "aljazeera.net", "hespress.com", "le360.ma" }),
        (L.T("ألعاب"), new[] { "store.steampowered.com", "epicgames.com", "roblox.com", "chess.com", "miniclip.com" }),
        (L.T("تسوّق"), new[] { "amazon.com", "aliexpress.com", "temu.com", "shein.com", "jumia.ma", "avito.ma" }),
    };
}

public static class Sites
{
    /// <summary>"https://www.YouTube.com/shorts/" → "youtube.com/shorts"</summary>
    public static string? Normalize(string raw)
    {
        var s = raw.Trim().ToLowerInvariant();
        foreach (var p in new[] { "https://", "http://" }) if (s.StartsWith(p)) s = s[p.Length..];
        if (s.StartsWith("www.")) s = s[4..];
        while (s.EndsWith("/")) s = s[..^1];
        if (s.Length == 0 || s.Contains(' ') || !s.Contains('.')) return null;
        return s;
    }

    /// <summary>youtube.com blocks youtube.com and its subdomains; youtube.com/shorts only that path (needs the page URL).</summary>
    public static bool Matches(string rule, string domain, string? url)
    {
        var parts = rule.Split('/', 2);
        var host = parts[0];
        if (!(domain == host || domain.EndsWith("." + host))) return false;
        if (parts.Length < 2) return true;
        if (url == null || !Uri.TryCreate(url, UriKind.Absolute, out var u)) return false;
        return u.AbsolutePath.ToLowerInvariant().StartsWith("/" + parts[1]);
    }
}
