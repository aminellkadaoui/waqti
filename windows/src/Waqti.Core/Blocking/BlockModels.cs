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
    /// <summary>«احظر الإنترنت كله إلا…»: every website is blocked except the Exceptions (Cold Turkey's "block the
    /// entire internet"). Optional, same key as the Mac. A site "*" in Sites means the same.</summary>
    [JsonPropertyName("blockAllWeb")] public bool? BlockAllWeb { get; set; }
    /// <summary>Words that block a page or a window whose title contains them (case-insensitive). Optional, same key as the Mac.</summary>
    public List<string>? Keywords { get; set; }
    /// <summary>Pages allowed only when opened from outside their site, e.g. "youtube.com/watch" (browser extension; optional).</summary>
    public List<string>? AllowFromOutside { get; set; }
    /// <summary>Sites whose recommendations the extension hides, e.g. "youtube.com" (optional).</summary>
    public List<string>? HideRecommendations { get; set; }
    /// <summary>The Mac's SF Symbol for the list's template card (doc.text, film, magnifyingglass, book…; optional).</summary>
    public string? Icon { get; set; }
    /// <summary>Keys written by a newer app that this one doesn't know: kept as they are when saving.</summary>
    [JsonExtensionData] public Dictionary<string, System.Text.Json.JsonElement>? Extra { get; set; }

    /// <summary>Same as BlockAllWeb (older name used by the screens).</summary>
    [JsonIgnore] public bool? BlockInternet { get => BlockAllWeb; set => BlockAllWeb = value; }

    /// <summary>The whole internet is blocked by this list.</summary>
    [JsonIgnore] public bool BlocksAllWeb => BlockAllWeb == true || Sites.Contains("*");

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
    /// <summary>«يبدأ بعد وقت معيّن»: with Always, the block waits until this time, then stays on (optional, Mac key).</summary>
    public DateTime? StartAt { get; set; }

    [JsonIgnore]
    public string Label => Mode switch
    {
        ScheduleMode.Always => StartAt is DateTime sa && sa > DateTime.Now ? L.T("يبدأ %@", BlockStatusText.When(sa, DateTime.Now)) : L.T("دائم"),
        ScheduleMode.Weekly => Slots.Count == 0 ? L.T("جدول أسبوعي فارغ") : L.T("جدول أسبوعي"),
        _ => CalendarIds.Count == 0 ? L.T("من التقويم: لم تختر تقويمًا") : L.T("من التقويم"),
    };

    /// <summary>Weekly slots stored per 15-minute cell; merge neighbours after painting.</summary>
    public static List<WeeklySlot> Merged(IEnumerable<WeekCell> cells) => Merged(cells, 15);

    /// <summary>Same, for a grid of another step (Cold Turkey's grid uses 30-minute cells: pass 30, and each cell
    /// covers [minute, minute + 30)).</summary>
    public static List<WeeklySlot> Merged(IEnumerable<WeekCell> cells, int step)
    {
        var set = cells.ToHashSet();
        var list = new List<WeeklySlot>();
        for (int day = 1; day <= 7; day++)
        {
            var mins = set.Where(c => c.Weekday == day).Select(c => c.Minute).OrderBy(m => m).ToList();
            int? start = null; int prev = -step;
            foreach (var m in mins)
            {
                if (start == null) start = m;
                else if (m != prev + step) { list.Add(new WeeklySlot { Weekday = day, Start = start.Value, End = prev + step }); start = m; }
                prev = m;
            }
            if (start != null) list.Add(new WeeklySlot { Weekday = day, Start = start.Value, End = prev + step });
        }
        return list;
    }

    /// <summary>The cells of a grid with this step that are fully inside the schedule.</summary>
    public HashSet<WeekCell> CellsOf(int step)
    {
        var fine = Cells;
        var set = new HashSet<WeekCell>();
        for (int d = 1; d <= 7; d++)
            for (int m = 0; m < 24 * 60; m += step)
            {
                bool all = true;
                for (int k = m; k < m + step && all; k += 15) all = fine.Contains(new WeekCell(d, k));
                if (all) set.Add(new WeekCell(d, m));
            }
        return set;
    }

    private static DateTime Quarter(DateTime t) => t.Date.AddMinutes((t.Hour * 60 + t.Minute) / 15 * 15);
    private static WeekCell CellAt(DateTime t) => new((int)t.DayOfWeek + 1, (t.Hour * 60 + t.Minute) / 15 * 15);

    /// <summary>End of the painted stretch running at `t` (null when `t` is outside it or the whole week is painted).</summary>
    public static DateTime? RunEnd(ISet<WeekCell> cells, DateTime t)
    {
        if (cells.Count == 0 || !cells.Contains(CellAt(t))) return null;
        var q = Quarter(t);
        for (int i = 0; i < 7 * 96; i++)
        {
            q = q.AddMinutes(15);
            if (!cells.Contains(CellAt(q))) return q;
        }
        return null;
    }

    /// <summary>Start of the next painted stretch after `t`.</summary>
    public static DateTime? NextStart(ISet<WeekCell> cells, DateTime t)
    {
        if (cells.Count == 0) return null;
        var q = Quarter(t);
        for (int i = 0; i < 7 * 96 + 1; i++)
        {
            q = q.AddMinutes(15);
            if (cells.Contains(CellAt(q))) return q;
        }
        return null;
    }

    [JsonIgnore]
    public HashSet<WeekCell> Cells
    {
        get
        {
            var set = new HashSet<WeekCell>();
            foreach (var s in Slots) for (int m = s.Start - s.Start % 15; m < s.End; m += 15) set.Add(new WeekCell(s.Weekday, m));
            return set;
        }
    }
}

/// <summary>«تجميد الجهاز» plan: an optional weekly schedule and the programs that stay usable (freeze.json, the Mac's layout).</summary>
public sealed class FreezePlan
{
    public bool ScheduleOn { get; set; }
    public List<WeeklySlot> Slots { get; set; } = new();
    public List<BlockedApp> AllowedApps { get; set; } = new();

    [JsonIgnore] public HashSet<WeekCell> Cells => new BlockSchedule { Mode = ScheduleMode.Weekly, Slots = Slots }.Cells;

    /// <summary>End of the scheduled freeze running at `now`, if any.</summary>
    public DateTime? ScheduledEnd(DateTime now) => ScheduleOn ? BlockSchedule.RunEnd(Cells, now) : null;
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

/// <summary>The last six need an up-to-date app (docs/block-list-format.md); an app that doesn't know one treats the
/// block as locked until the challenge is met.</summary>
public enum LockKind { None, Timer, RandomText, Range, Delay, Restart, Math, OtherPassword, UsbKey, QrCode, Reason, Prayer }

public enum MathLevel { Easy, Medium, Hard }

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
    /// <summary>Windows start-up when locked (restart lock; optional, same key as the Mac). Unlike the boot time,
    /// setting the clock does not change it.</summary>
    public string? LockedBoot { get; set; }
    // Newer kinds: optional keys only, so older files still decode (same keys as the Mac).
    public MathLevel? MathLevel { get; set; }
    public int? MathCount { get; set; }
    /// <summary>otherPassword: PBKDF2-SHA256 (hex). The password itself is never kept.</summary>
    public string? PasswordHash { get; set; }
    public string? PasswordSalt { get; set; }
    public int? PasswordRounds { get; set; }
    /// <summary>usbKey: the USB serial number of the phone or stick, and its name for the screen.</summary>
    public string? UsbSerial { get; set; }
    public string? UsbName { get; set; }
    /// <summary>qrCode: random hex, printed as «waqti-unlock:&lt;token&gt;».</summary>
    public string? QrToken { get; set; }
    public int? ReasonWords { get; set; }
    [JsonExtensionData] public Dictionary<string, System.Text.Json.JsonElement>? Extra { get; set; }

    [JsonIgnore] public MathLevel Math => MathLevel ?? Blocking.MathLevel.Medium;
    [JsonIgnore] public int MathProblems => System.Math.Max(1, MathCount ?? 5);
    [JsonIgnore] public int MinWords => System.Math.Max(1, ReasonWords ?? 20);

    [JsonIgnore]
    public string Label => Kind switch
    {
        LockKind.None => L.T("بدون قفل"),
        LockKind.Timer => Until is DateTime u ? L.T("مقفل حتى %@", Short(u)) : L.T("مؤقت"),
        LockKind.RandomText => L.T("نص عشوائي من %lld حرف", TextLength),
        LockKind.Range => L.T("التعديل فقط %@–%@", Hm(RangeStart), Hm(RangeEnd)),
        LockKind.Delay => L.T("مهلة %lld د", DelayMinutes),
        LockKind.Restart => L.T("حتى إعادة التشغيل"),
        LockKind.Math => L.T("%lld مسائل %@", MathProblems, MathTitle(Math)),
        LockKind.OtherPassword => L.T("كلمة سرّ من شخص آخر"),
        LockKind.UsbKey => L.T("مفتاح USB: %@", UsbName ?? "USB"),
        LockKind.QrCode => L.T("رمز QR في غرفة أخرى"),
        LockKind.Reason => L.T("اكتب السبب (%lld كلمة)", MinWords),
        _ => L.T("حتى الصلاة القادمة"),
    };

    public static string Title(LockKind k) => k switch
    {
        LockKind.None => L.T("بدون قفل"),
        LockKind.Timer => L.T("مؤقت"),
        LockKind.RandomText => L.T("نص عشوائي"),
        LockKind.Range => L.T("فترة للتعديل"),
        LockKind.Delay => L.T("مهلة"),
        LockKind.Restart => L.T("حتى إعادة التشغيل"),
        LockKind.Math => L.T("مسائل حسابية"),
        LockKind.OtherPassword => L.T("كلمة سرّ من شخص آخر"),
        LockKind.UsbKey => L.T("الجوال مفتاحًا (USB)"),
        LockKind.QrCode => L.T("رمز QR في غرفة أخرى"),
        LockKind.Reason => L.T("اكتب لماذا تريد فتحه"),
        _ => L.T("حتى الصلاة القادمة"),
    };

    /// <summary>One plain sentence per lock, for its card.</summary>
    public static string CardLine(LockKind k) => k switch
    {
        LockKind.None => L.T("تستطيع إيقافه أو تعديله متى شئت."),
        LockKind.Timer => L.T("لا يُفتح قبل الوقت الذي تختاره، حتى لو غيّرت الساعة."),
        LockKind.RandomText => L.T("تكتب نصًا عشوائيًا طويلًا بيدك، بلا نسخ ولصق."),
        LockKind.Range => L.T("التعديل مسموح فقط في ساعات تختارها."),
        LockKind.Delay => L.T("تطلب الفتح، فيُفتح بعد مدة تختارها."),
        LockKind.Restart => L.T("لا يُفتح إلا بعد إعادة تشغيل الجهاز."),
        LockKind.Math => L.T("تحل مسائل حسابية، وأي خطأ يعيدك إلى البداية."),
        LockKind.OtherPassword => L.T("يكتب شخص آخر كلمة سرّ لا تعرفها، ويكتبها لك عند الفتح."),
        LockKind.UsbKey => L.T("لا يُفتح إلا وجوالك أو فلاشتك موصولة بالكيبل."),
        LockKind.QrCode => L.T("تمسح رمزًا ألصقته بعيدًا بتطبيق وقتي في الآيفون."),
        LockKind.Reason => L.T("تكتب سبب الفتح، وتُحفظ أسبابك لتقرأها لاحقًا."),
        _ => L.T("لا يُفتح حتى تسجّل أنك صلّيت الصلاة القادمة."),
    };

    /// <summary>Line icon (Sym.cs) for each lock card.</summary>
    public static string Glyph(LockKind k) => k switch
    {
        LockKind.None => "lock.open", LockKind.Timer => "clock", LockKind.RandomText => "text", LockKind.Range => "calendar",
        LockKind.Delay => "hourglass", LockKind.Restart => "power", LockKind.Math => "plusminus", LockKind.OtherPassword => "person2",
        LockKind.UsbKey => "usb", LockKind.QrCode => "qrcode", LockKind.Reason => "pencil", _ => "moon",
    };

    public static string MathTitle(MathLevel m) => m switch
    {
        Blocking.MathLevel.Easy => L.T("سهلة"), Blocking.MathLevel.Medium => L.T("متوسطة"), _ => L.T("صعبة"),
    };

    /// <summary>The locks whose challenge a person types or plugs in to open (locked until met).</summary>
    public static bool IsChallenge(LockKind k) => k is LockKind.Math or LockKind.OtherPassword or LockKind.UsbKey or LockKind.QrCode or LockKind.Reason;

    public static string Hm(int m) => $"{m / 60:00}:{m % 60:00}";
    /// <summary>"EEE HH:mm"</summary>
    public static string Short(DateTime d) => $"{L.Culture.DateTimeFormat.GetAbbreviatedDayName(d.DayOfWeek)} {Format.Clock(d)}";
}

public enum LockState { Free, NeedsText, Blocked, NeedsChallenge }

/// <summary>Can the user change or switch off this block right now?</summary>
public readonly record struct LockCheck(LockState State, int TextLength = 0, string Reason = "", LockKind Challenge = LockKind.None)
{
    public static readonly LockCheck Free = new(LockState.Free);

    /// <summary>Without a time, uses the trusted clock (a clock change doesn't open a lock). `prayerDone`: for the
    /// prayer lock, the prayer after LockedAt is marked prayed (PrayerUnlock).</summary>
    public static LockCheck Check(BlockLock l, DateTime? now = null, DateTime? bootTime = null, bool prayerDone = false)
    {
        var n = now ?? TrustedClock.Now;
        switch (l.Kind)
        {
            case LockKind.Math or LockKind.OtherPassword or LockKind.UsbKey or LockKind.QrCode or LockKind.Reason:
                return new LockCheck(LockState.NeedsChallenge, Reason: L.T("مقفل"), Challenge: l.Kind);
            case LockKind.Prayer:
                return prayerDone ? Free : new LockCheck(LockState.Blocked, Reason: L.T("يُفتح بعد أن تسجّل أنك صلّيت الصلاة القادمة."));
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
            case LockKind.Restart:
                if (!string.IsNullOrEmpty(l.LockedBoot) && BootSession() is { Length: > 0 } session)
                    return l.LockedBoot != session ? Free : new LockCheck(LockState.Blocked, Reason: L.T("لا يُفتح القفل إلا بعد إعادة تشغيل الجهاز."));
                if (l.LockedAt is not DateTime at) return Free;
                return (bootTime ?? BootTime()) > at ? Free : new LockCheck(LockState.Blocked, Reason: L.T("لا يُفتح القفل إلا بعد إعادة تشغيل الجهاز."));
            default:
                // A kind from a newer app: locked until its challenge is met, never open (docs/block-list-format.md).
                return new LockCheck(LockState.Blocked, Reason: L.T("مقفل"));
        }
    }

    public static DateTime BootTime() => TrustedClock.BootTime();

    /// <summary>Identity of the current Windows start-up ("" = unknown). Set by the Windows layer.</summary>
    public static Func<string> BootSession { get; set; } = () => "";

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
