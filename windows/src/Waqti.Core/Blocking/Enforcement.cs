using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Sockets;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Waqti.Core.Blocking;

// Pure rules behind Cold-Turkey-like enforcement. No Windows API here, so all of it is unit-tested;
// Waqti.App/Platform/Blocker.cs applies the decisions (hosts file, registry, firewall, processes).

/// <summary>The time locks are checked against. Moving the PC clock forward must not end a lock, so the service and
/// the app measure how far the wall clock jumped compared to the tick count (which a clock change does not move) and
/// subtract it.</summary>
public static class TrustedClock
{
    /// <summary>How far the wall clock was moved since the PC started (positive = forward).</summary>
    public static TimeSpan Skew { get; set; }
    public static DateTime Now => DateTime.Now - Skew;
    public static DateTime UtcNow => DateTime.UtcNow - Skew;
    /// <summary>When the PC started, on the trusted clock.</summary>
    public static DateTime BootTime(DateTime? trustedNow = null) =>
        (trustedNow ?? Now) - TimeSpan.FromMilliseconds(Environment.TickCount64);
}

/// <summary>Detects clock changes: between two observations the wall clock should advance as much as the tick count
/// (GetTickCount64 keeps counting during sleep). A difference above the tolerance is a manual change (or a big
/// time sync) and is added to the skew.</summary>
public sealed class ClockGuard
{
    public const double ToleranceSeconds = 90;
    public TimeSpan Skew { get; private set; }
    private DateTime? _lastUtc;
    private long _lastTick;

    public ClockGuard(TimeSpan initial = default) { Skew = initial; }

    /// <summary>Returns true when a jump was detected now.</summary>
    public bool Observe(DateTime utcNow, long tickMs)
    {
        bool jumped = false;
        if (_lastUtc is DateTime last)
        {
            double wall = (utcNow - last).TotalMilliseconds, mono = tickMs - _lastTick;
            double diff = wall - mono;
            if (Math.Abs(diff) > ToleranceSeconds * 1000) { Skew += TimeSpan.FromMilliseconds(diff); jumped = true; }
        }
        _lastUtc = utcNow;
        _lastTick = tickMs;
        return jumped;
    }
}

/// <summary>What a locked block may not lose. Making a block stricter (more sites or programs, a later timer, …) is
/// always allowed; anything that loosens it while the lock holds is refused and undone.</summary>
public static class LockGuard
{
    private static readonly StringComparer Ci = StringComparer.OrdinalIgnoreCase;

    public static bool IsLoosening(BlockList old, BlockList? next)
    {
        if (next == null) return true;                                    // deleted
        if (old.Enabled && !next.Enabled) return true;
        if (old.Sites.Except(next.Sites, Ci).Any()) return true;
        if (old.Apps.Select(a => a.BundleId).Except(next.Apps.Select(a => a.BundleId), Ci).Any()) return true;
        if (next.Exceptions.Except(old.Exceptions, Ci).Any()) return true;
        if ((next.AllowFromOutside ?? new()).Except(old.AllowFromOutside ?? new(), Ci).Any()) return true;
        if ((old.HideRecommendations ?? new()).Except(next.HideRecommendations ?? new(), Ci).Any()) return true;
        if (old.BlocksAllWeb && !next.BlocksAllWeb) return true;
        if ((old.Keywords ?? new()).Except(next.Keywords ?? new(), Ci).Any()) return true;
        if (next.PrayerPauseMinutes > old.PrayerPauseMinutes) return true;
        if (ScheduleLoosened(old.Schedule, next.Schedule)) return true;
        if (BreakLoosened(old.BreakRule, next.BreakRule)) return true;
        return LockLoosened(old.Lock, next.Lock);
    }

    /// <summary>Why saving `next` over a locked `old` would weaken it (empty = only stricter or equal), in the Mac's
    /// words (Tightening.loosenings).</summary>
    public static List<string> Loosenings(BlockList o, BlockList n)
    {
        var out_ = new List<string>();
        bool Removed(IEnumerable<string> a, IEnumerable<string> b) => a.Except(b, Ci).Any();
        if (Removed(o.Sites, n.Sites)) out_.Add(L.T("حذف مواقع من القائمة"));
        if (o.BlocksAllWeb && !n.BlocksAllWeb) out_.Add(L.T("إيقاف حظر الإنترنت كله"));
        if (Removed(o.Keywords ?? new(), n.Keywords ?? new())) out_.Add(L.T("حذف كلمات محظورة"));
        if (Removed(n.Exceptions, o.Exceptions) || Removed(n.AllowFromOutside ?? new(), o.AllowFromOutside ?? new())) out_.Add(L.T("إضافة استثناءات"));
        if (Removed(o.HideRecommendations ?? new(), n.HideRecommendations ?? new())) out_.Add(L.T("إظهار الاقتراحات من جديد"));
        if (Removed(o.Apps.Select(a => a.BundleId), n.Apps.Select(a => a.BundleId))) out_.Add(L.T("حذف تطبيقات"));
        if (ScheduleLoosened(o.Schedule, n.Schedule)) out_.Add(L.T("تقليل أوقات الجدول"));
        if (BreakLoosened(o.BreakRule, n.BreakRule) || n.PrayerPauseMinutes > o.PrayerPauseMinutes) out_.Add(L.T("زيادة الاستراحة"));
        if (LockLoosened(o.Lock, n.Lock)) out_.Add(L.T("تخفيف القفل"));
        return out_;
    }

    private static bool ScheduleLoosened(BlockSchedule a, BlockSchedule b)
    {
        if (b.Mode == ScheduleMode.Always)
        {
            // «يبدأ بعد وقت معيّن»: starting later than before is weaker.
            if (b.StartAt is not DateTime ns) return false;
            return !(a.Mode == ScheduleMode.Always && a.StartAt is DateTime os && ns <= os.AddSeconds(1));
        }
        if (a.Mode != b.Mode) return true;
        if (a.Mode == ScheduleMode.Weekly) return !a.Cells.IsSubsetOf(b.Cells);
        return a.CalendarIds.Except(b.CalendarIds).Any();
    }

    private static bool BreakLoosened(BreakRule a, BreakRule b)
    {
        if (b.Kind == BreakKind.None) return false;
        if (a.Kind != b.Kind) return true;
        if (a.Kind == BreakKind.Pomodoro)
            return b.RestMinutes > a.RestMinutes || b.WorkMinutes < a.WorkMinutes;
        return b.AllowanceMinutes > a.AllowanceMinutes;
    }

    private static bool LockLoosened(BlockLock a, BlockLock b)
    {
        if (a.Kind != b.Kind) return true;
        // Dates go through JSON (milliseconds): a difference under a second is not a change.
        static bool Earlier(DateTime? x, DateTime? y) => (x ?? DateTime.MinValue) < (y ?? DateTime.MinValue).AddSeconds(y == null ? 0 : -1);
        switch (a.Kind)
        {
            case LockKind.Timer: return Earlier(b.Until, a.Until);
            case LockKind.RandomText: return b.TextLength < a.TextLength;
            case LockKind.Range: return b.RangeStart != a.RangeStart || b.RangeEnd != a.RangeEnd;
            case LockKind.Delay:
                if (b.DelayMinutes < a.DelayMinutes) return true;
                // Asking to unlock (null → a time) is how the delay lock works; moving an existing request earlier is not.
                return a.UnlockRequestedAt != null && (b.UnlockRequestedAt == null || Earlier(b.UnlockRequestedAt, a.UnlockRequestedAt));
            case LockKind.Restart: return Earlier(b.LockedAt, a.LockedAt);
            case LockKind.Math: return (int)b.Math < (int)a.Math || b.MathProblems < a.MathProblems;
            case LockKind.OtherPassword: return b.PasswordHash != a.PasswordHash;
            case LockKind.UsbKey: return b.UsbSerial != a.UsbSerial;
            case LockKind.QrCode: return b.QrToken != a.QrToken;
            case LockKind.Reason: return b.MinWords < a.MinWords;
            default: return false;
        }
    }

    /// <summary>The block to keep after a refused change: the locked version, plus anything stricter that was added
    /// (new sites, programs, keywords) and a delay-unlock request.</summary>
    public static BlockList Restore(BlockList old, BlockList? attempted)
    {
        var r = old.Clone();
        if (attempted == null) return r;
        foreach (var s in attempted.Sites.Where(s => !r.Sites.Contains(s, Ci))) r.Sites.Add(s);
        foreach (var a in attempted.Apps.Where(a => !r.Apps.Any(x => Ci.Equals(x.BundleId, a.BundleId)))) r.Apps.Add(a);
        if (attempted.HideRecommendations != null)
        {
            r.HideRecommendations ??= new();
            foreach (var x in attempted.HideRecommendations.Where(x => !r.HideRecommendations.Contains(x, Ci))) r.HideRecommendations.Add(x);
        }
        if (attempted.BlocksAllWeb && !r.BlocksAllWeb) r.BlockAllWeb = true;
        if (attempted.Keywords != null)
        {
            r.Keywords ??= new();
            foreach (var k in attempted.Keywords.Where(k => !r.Keywords.Contains(k, Ci))) r.Keywords.Add(k);
        }
        if (r.Lock.Kind == LockKind.Delay && r.Lock.UnlockRequestedAt == null && attempted.Lock.Kind == LockKind.Delay)
            r.Lock.UnlockRequestedAt = attempted.Lock.UnlockRequestedAt;
        return r;
    }
}

/// <summary>The random-text unlock: the text must be typed, never copied or pasted.</summary>
public static class LockText
{
    /// <summary>Zero-width space: invisible, lets long text wrap, and makes a copied text never match.</summary>
    public const char Breaker = '\u200B';

    /// <summary>The text to show on screen (a zero-width space between every two characters).</summary>
    public static string Display(string target) => string.Join(Breaker, target.ToCharArray());

    /// <summary>Exact match; a copy of the displayed text contains zero-width spaces and fails.</summary>
    public static bool Matches(string typed, string target) => typed == target;

    /// <summary>True for a change one key press can make (one character added, or characters deleted). False for a
    /// paste, a drop or an autocomplete that inserts several characters at once: the view should undo it.</summary>
    public static bool IsTypedEdit(string before, string after)
    {
        if (after.Contains(Breaker)) return false;
        return after.Length - before.Length <= 1;
    }
}

/// <summary>Which running programs a blocked program rule matches. On Windows a program's id is its file name in
/// lower case ("discord.exe"); a full path matches only that file. A renamed copy is still caught through the file's
/// original name (version resource).</summary>
public static class AppRules
{
    /// <summary>Never closed, whatever the rules say (closing them would break Windows or Waqti).</summary>
    public static readonly HashSet<string> Protected = new(StringComparer.OrdinalIgnoreCase)
    {
        "system", "registry", "idle", "smss.exe", "csrss.exe", "wininit.exe", "winlogon.exe", "services.exe", "lsass.exe",
        "lsaiso.exe", "svchost.exe", "dwm.exe", "explorer.exe", "fontdrvhost.exe", "sihost.exe", "ctfmon.exe",
        "conhost.exe", "taskhostw.exe", "runtimebroker.exe", "applicationframehost.exe", "shellexperiencehost.exe",
        "startmenuexperiencehost.exe", "searchhost.exe", "searchui.exe", "logonui.exe", "lockapp.exe", "audiodg.exe",
        "spoolsv.exe", "msmpeng.exe", "securityhealthservice.exe", "smartscreen.exe", "dllhost.exe", "wudfhost.exe",
        "waqti.exe", "waqti-blocker.exe",
    };

    /// <summary>Programs that could end a freeze; closed by the service while the PC is frozen.</summary>
    public static readonly string[] FreezeEscapeTools =
    {
        "taskmgr.exe", "procexp.exe", "procexp64.exe", "processhacker.exe", "systeminformer.exe", "resmon.exe", "perfmon.exe",
    };

    /// <summary>"C:\\Apps\\Discord.exe" → "discord.exe"; "discord" → "discord.exe".</summary>
    public static string Id(string exeOrPath)
    {
        var s = (exeOrPath ?? "").Trim().Trim('"');
        var name = s.Contains('\\') || s.Contains('/') ? s[(s.LastIndexOfAny(new[] { '\\', '/' }) + 1)..] : s;
        name = name.ToLowerInvariant();
        if (name.Length > 0 && !name.EndsWith(".exe", StringComparison.Ordinal) && !name.Contains('.')) name += ".exe";
        return name;
    }

    public static bool IsProtected(string exeOrPath) => Protected.Contains(Id(exeOrPath));

    /// <param name="rule">The blocked program: file name or full path.</param>
    /// <param name="processName">Process.ProcessName (no extension).</param>
    /// <param name="path">Full path of the running file, when known.</param>
    /// <param name="originalName">The file's original name from its version resource, when known.</param>
    public static bool Matches(string rule, string processName, string? path, string? originalName)
    {
        var r = Id(rule);
        if (r.Length == 0 || Protected.Contains(r)) return false;
        bool ruleIsPath = rule.Contains('\\') || rule.Contains('/');
        if (ruleIsPath)
            return path != null && string.Equals(rule.Trim().Trim('"').Replace('/', '\\'), path.Replace('/', '\\'), StringComparison.OrdinalIgnoreCase)
                   || OriginalMatches(r, path, originalName);
        if (path != null && IsProtected(path)) return false;
        if (Id(processName) == r) return true;
        if (path != null && Id(path) == r) return true;
        return OriginalMatches(r, path, originalName);
    }

    private static bool OriginalMatches(string ruleId, string? path, string? originalName)
    {
        if (string.IsNullOrWhiteSpace(originalName)) return false;
        if (path != null && IsProtected(path)) return false;
        var o = Id(originalName);
        // A ".exe" original name only: some files report "Foo.dll" or a product name there.
        return o.EndsWith(".exe", StringComparison.Ordinal) && o == ruleId;
    }
}

/// <summary>Browser policies the service sets while something is blocked, so browsers use the system resolver (which
/// reads the hosts file) instead of their own encrypted DNS. Each value's previous content is remembered and put back
/// when nothing is blocked any more, so an administrator's own policies survive.</summary>
public static class BrowserPolicies
{
    public sealed record Value(string Key, string Name, object Data)
    {
        public string Id => Key + "\\" + Name;
    }

    public static readonly IReadOnlyList<Value> WhileBlocking = new[]
    {
        new Value(@"SOFTWARE\Policies\Google\Chrome", "DnsOverHttpsMode", "off"),
        new Value(@"SOFTWARE\Policies\Microsoft\Edge", "DnsOverHttpsMode", "off"),
        new Value(@"SOFTWARE\Policies\BraveSoftware\Brave", "DnsOverHttpsMode", "off"),
        new Value(@"SOFTWARE\Policies\Vivaldi", "DnsOverHttpsMode", "off"),
        new Value(@"SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS", "Enabled", 0),
        new Value(@"SOFTWARE\Policies\Mozilla\Firefox\DNSOverHTTPS", "Locked", 1),
    };

    /// <summary>Policies are on while any site is blocked, the internet is blocked, or the PC is frozen.</summary>
    public static bool ShouldApply(int sites, bool internet) => sites > 0 || internet;

    public enum Action { Set, Restore, Delete }
    public sealed record Step(Action Do, Value Value, object? Previous);

    /// <param name="on">Policies wanted now.</param>
    /// <param name="current">Current registry content per Value.Id (null = missing).</param>
    /// <param name="owned">Values Waqti changed, with what was there before (null = nothing). Updated in place.</param>
    public static List<Step> Plan(bool on, IReadOnlyDictionary<string, object?> current, Dictionary<string, object?> owned)
    {
        var steps = new List<Step>();
        foreach (var v in WhileBlocking)
        {
            current.TryGetValue(v.Id, out var cur);
            if (on)
            {
                if (Equals(Normalize(cur), Normalize(v.Data))) continue;
                if (!owned.ContainsKey(v.Id)) owned[v.Id] = cur;
                steps.Add(new Step(Action.Set, v, cur));
            }
            else if (owned.TryGetValue(v.Id, out var prev))
            {
                owned.Remove(v.Id);
                // Someone else changed it since: leave their value.
                if (!Equals(Normalize(cur), Normalize(v.Data))) continue;
                steps.Add(prev == null ? new Step(Action.Delete, v, null) : new Step(Action.Restore, v, prev));
            }
        }
        return steps;
    }

    private static object? Normalize(object? o) => o switch
    {
        null => null,
        int i => (long)i,
        long l => l,
        JsonElement { ValueKind: JsonValueKind.Number } j => j.GetInt64(),
        JsonElement { ValueKind: JsonValueKind.String } j => j.GetString(),
        _ => o.ToString(),
    };
}

/// <summary>«حظر الإنترنت كله»: one Windows Firewall outbound block rule whose remote addresses are every public
/// address except the allowed sites (and the local network, loopback and the PC's DNS servers).</summary>
public static class InternetRanges
{
    private static readonly (string from, string to)[] KeepV4 =
    {
        ("0.0.0.0", "0.255.255.255"), ("10.0.0.0", "10.255.255.255"), ("100.64.0.0", "100.127.255.255"),
        ("127.0.0.0", "127.255.255.255"), ("169.254.0.0", "169.254.255.255"), ("172.16.0.0", "172.31.255.255"),
        ("192.168.0.0", "192.168.255.255"), ("224.0.0.0", "255.255.255.255"),
    };

    private static readonly (string from, string to)[] KeepV6 =
    {
        ("::", "::1"), ("fc00::", "fdff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"),
        ("fe80::", "febf:ffff:ffff:ffff:ffff:ffff:ffff:ffff"), ("ff00::", "ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff"),
    };

    /// <summary>Ranges ("a-b") to block for IPv4.</summary>
    public static List<string> BlockV4(IEnumerable<IPAddress> allowed)
    {
        var keep = KeepV4.Select(k => (V4(IPAddress.Parse(k.from)), V4(IPAddress.Parse(k.to))))
            .Concat(allowed.Where(a => a.AddressFamily == AddressFamily.InterNetwork).Select(a => (V4(a), V4(a))));
        return Complement(keep.Select(k => ((UInt128)k.Item1, (UInt128)k.Item2)), uint.MaxValue)
            .Select(r => $"{FromV4((uint)r.a)}-{FromV4((uint)r.b)}").ToList();
    }

    /// <summary>Ranges ("a-b") to block for IPv6.</summary>
    public static List<string> BlockV6(IEnumerable<IPAddress> allowed)
    {
        var keep = KeepV6.Select(k => (V6(IPAddress.Parse(k.from)), V6(IPAddress.Parse(k.to))))
            .Concat(allowed.Where(a => a.AddressFamily == AddressFamily.InterNetworkV6).Select(a => (V6(a), V6(a))));
        return Complement(keep, UInt128.MaxValue).Select(r => $"{FromV6(r.a)}-{FromV6(r.b)}").ToList();
    }

    private static IEnumerable<(UInt128 a, UInt128 b)> Complement(IEnumerable<(UInt128 a, UInt128 b)> keep, UInt128 max)
    {
        UInt128 next = 0;
        bool done = false;
        foreach (var (a, b) in keep.OrderBy(k => k.a))
        {
            if (done) yield break;
            if (a > next) yield return (next, a - 1);
            if (b >= next)
            {
                if (b == max) { done = true; continue; }
                next = b + 1;
            }
        }
        if (!done) yield return (next, max);
    }

    private static uint V4(IPAddress a) { var b = a.GetAddressBytes(); return (uint)(b[0] << 24 | b[1] << 16 | b[2] << 8 | b[3]); }
    private static string FromV4(uint v) => $"{v >> 24}.{(v >> 16) & 255}.{(v >> 8) & 255}.{v & 255}";

    private static UInt128 V6(IPAddress a)
    {
        UInt128 v = 0;
        foreach (var b in a.GetAddressBytes()) v = (v << 8) | b;
        return v;
    }

    private static string FromV6(UInt128 v)
    {
        var bytes = new byte[16];
        for (int i = 15; i >= 0; i--) { bytes[i] = (byte)(v & 0xFF); v >>= 8; }
        return new IPAddress(bytes).ToString();
    }
}

/// <summary>What the service keeps blocked by itself (C:\ProgramData\Waqti\sticky.json), and the merge of that with
/// the app's blocker-state.json. This is how quitting Waqti, deleting its files or editing them doesn't lift a lock.</summary>
public sealed class DaemonMemory
{
    public sealed class Held
    {
        /// <summary>"site", "app", "internet" or "freeze".</summary>
        public string Kind { get; set; } = "";
        public string Value { get; set; } = "";
        [JsonConverter(typeof(UnixDateConverter))] public DateTime? Until { get; set; }
        public bool UntilReboot { get; set; }
        public bool Locked { get; set; }
        public string? Boot { get; set; }
        public List<string>? Allow { get; set; }
        public string? Title { get; set; }
    }

    public List<Held> Holds { get; set; } = new();
    public string? Boot { get; set; }
    public double SkewSeconds { get; set; }
    /// <summary>Browser policy values Waqti changed, with their previous content (null = missing).</summary>
    public Dictionary<string, object?> Policies { get; set; } = new();

    public string Serialize() => JsonSerializer.Serialize(this, BlockerState.Json);

    /// <summary>Reads the new format, or the 0.2.x one (a plain list of site entries with an end time).</summary>
    public static DaemonMemory Parse(string? text)
    {
        if (string.IsNullOrWhiteSpace(text)) return new();
        try
        {
            if (text.TrimStart().StartsWith('['))
            {
                var old = JsonSerializer.Deserialize<List<BlockerState.Entry>>(text, BlockerState.Json) ?? new();
                return new DaemonMemory { Holds = old.Select(e => new Held { Kind = "site", Value = e.Site, Until = e.Until }).ToList() };
            }
            return JsonSerializer.Deserialize<DaemonMemory>(text, BlockerState.Json) ?? new();
        }
        catch { return new(); }
    }
}

/// <summary>What the service enforces right now.</summary>
public sealed class Enforced
{
    public SortedSet<string> Sites { get; } = new(StringComparer.Ordinal);
    public SortedSet<string> Apps { get; } = new(StringComparer.OrdinalIgnoreCase);
    public bool Internet { get; set; }
    public SortedSet<string> InternetAllow { get; } = new(StringComparer.OrdinalIgnoreCase);
    public DateTime? FreezeUntil { get; set; }
    public string FreezeTitle { get; set; } = "";
    public SortedSet<string> FreezeAllowed { get; } = new(StringComparer.OrdinalIgnoreCase);

    public string Key => string.Join("|", Sites) + "#" + string.Join("|", Apps) + "#" + Internet + string.Join("|", InternetAllow)
                         + "#" + FreezeUntil?.Ticks + string.Join("|", FreezeAllowed);
}

public static class DaemonMerge
{
    /// <param name="memory">What the service held so far; updated in place.</param>
    /// <param name="state">The app's file, or null when it is missing or unreadable.</param>
    /// <param name="now">Trusted time.</param>
    /// <param name="bootId">Identity of the current Windows start-up.</param>
    public static Enforced Merge(DaemonMemory memory, BlockerState? state, DateTime now, string bootId)
    {
        // 1. Forget what has ended: a time that passed, or "until restart" from an earlier start-up.
        memory.Holds.RemoveAll(h =>
            (h.Until is DateTime u && u <= now) ||
            (h.UntilReboot && h.Boot != bootId) ||
            (h.Until == null && !h.UntilReboot && !h.Locked));
        if (state != null)
        {
            // 2. Locks without an end ("while locked": random text, delay, range) last as long as the app's file lists
            //    them; the app removes them only after the unlock. A missing file keeps them.
            memory.Holds.RemoveAll(h => h.Locked && h.Until == null && !h.UntilReboot && !Listed(state, h));
            foreach (var e in state.Entries) Hold(memory, "site", e.Site, e, bootId, now);
            foreach (var a in state.Apps ?? new()) Hold(memory, "app", AppKey(a.Exe), a, bootId, now);
            if (state.Internet is { } i)
            {
                var h = Hold(memory, "internet", "", i, bootId, now);
                if (h != null) h.Allow = i.Allow.ToList();
            }
            if (state.Freeze is { Until: DateTime fu } f && fu > now)
            {
                memory.Holds.RemoveAll(h => h.Kind == "freeze" && h.Until < fu);
                if (!memory.Holds.Any(h => h.Kind == "freeze"))
                    memory.Holds.Add(new DaemonMemory.Held { Kind = "freeze", Until = fu, Allow = f.Allowed.ToList(), Title = f.Title });
            }
        }

        var r = new Enforced();
        if (state != null)
        {
            foreach (var e in state.Entries) r.Sites.Add(e.Site);
            foreach (var a in state.Apps ?? new()) r.Apps.Add(AppKey(a.Exe));
            if (state.Internet is { } i) { r.Internet = true; foreach (var s in i.Allow) r.InternetAllow.Add(s); }
        }
        foreach (var h in memory.Holds)
        {
            switch (h.Kind)
            {
                case "site": r.Sites.Add(h.Value); break;
                case "app": r.Apps.Add(h.Value); break;
                case "internet":
                    // Allowed sites can only shrink while the internet block is held.
                    if (!r.Internet) foreach (var s in h.Allow ?? new()) r.InternetAllow.Add(s);
                    else if (h.Allow != null) r.InternetAllow.IntersectWith(h.Allow);
                    r.Internet = true;
                    break;
                case "freeze":
                    if (r.FreezeUntil == null || h.Until > r.FreezeUntil)
                    {
                        r.FreezeUntil = h.Until;
                        r.FreezeTitle = h.Title ?? "";
                        r.FreezeAllowed.Clear();
                        foreach (var a in h.Allow ?? new()) r.FreezeAllowed.Add(a);
                    }
                    break;
            }
        }
        return r;
    }

    private static string AppKey(string exe) => exe.Contains('\\') || exe.Contains('/') ? exe.Trim('"') : AppRules.Id(exe);

    private static bool Listed(BlockerState st, DaemonMemory.Held h) => h.Kind switch
    {
        "site" => st.Entries.Any(e => e.Site == h.Value && e.Locked == true),
        "app" => (st.Apps ?? new()).Any(a => string.Equals(AppKey(a.Exe), h.Value, StringComparison.OrdinalIgnoreCase) && a.Locked == true),
        "internet" => st.Internet?.Locked == true,
        _ => true,
    };

    private static DaemonMemory.Held? Hold(DaemonMemory m, string kind, string value, BlockerState.IHold e, string bootId, DateTime now)
    {
        bool timed = e.Until is DateTime u && u > now;
        bool reboot = e.UntilReboot == true, locked = e.Locked == true;
        if (!timed && !reboot && !locked) return null;
        var h = m.Holds.FirstOrDefault(x => x.Kind == kind && string.Equals(x.Value, value, StringComparison.OrdinalIgnoreCase));
        if (h == null) { h = new DaemonMemory.Held { Kind = kind, Value = value }; m.Holds.Add(h); }
        // A hold only gets stronger: a later end, "until restart", or "while locked".
        if (timed && (h.Until == null || e.Until > h.Until)) h.Until = e.Until;
        if (reboot && !h.UntilReboot) { h.UntilReboot = true; h.Boot = bootId; }
        if (locked) h.Locked = true;
        return h;
    }
}

/// <summary>Written by the service every few seconds (C:\ProgramData\Waqti\heartbeat.json, readable by every user) so
/// the app can tell «working» from «stopped», and learns which programs the service closed.</summary>
public sealed class BlockerHeartbeat
{
    public sealed class Kill
    {
        public string Exe { get; set; } = "";
        [JsonConverter(typeof(UnixDateConverter))] public DateTime? At { get; set; }
    }

    public int Protocol { get; set; }
    [JsonConverter(typeof(UnixDateConverter))] public DateTime? At { get; set; }
    public double SkewSeconds { get; set; }
    public string? StatePath { get; set; }
    public bool StateFound { get; set; }
    public int Sites { get; set; }
    public int Apps { get; set; }
    public bool Internet { get; set; }
    [JsonConverter(typeof(UnixDateConverter))] public DateTime? FreezeUntil { get; set; }
    public int HostsRepairs { get; set; }
    public string? LastError { get; set; }
    public List<Kill> Kills { get; set; } = new();

    public string Serialize() => JsonSerializer.Serialize(this, BlockerState.Json);
    public static BlockerHeartbeat? Parse(string? s) { try { return s == null ? null : JsonSerializer.Deserialize<BlockerHeartbeat>(s, BlockerState.Json); } catch { return null; } }
}

public enum ServiceHealth
{
    /// <summary>Not installed: websites are not blocked, and nothing holds when Waqti quits.</summary>
    NotInstalled,
    /// <summary>Installed and running.</summary>
    Working,
    /// <summary>Installed but not running (task deleted or stopped): reinstall.</summary>
    Stale,
    /// <summary>An older service that doesn't know the new features: reinstall.</summary>
    Outdated,
}

public static class ServiceStatus
{
    public const double StaleAfterSeconds = 30;

    public static ServiceHealth Evaluate(bool binaryExists, bool running, BlockerHeartbeat? hb, DateTime utcNow)
    {
        if (!binaryExists) return ServiceHealth.NotInstalled;
        if (hb == null) return running ? ServiceHealth.Outdated : ServiceHealth.Stale;
        if (hb.Protocol < BlockerState.Protocol) return ServiceHealth.Outdated;
        if (hb.At is not DateTime at) return ServiceHealth.Stale;
        var age = (utcNow - at.ToUniversalTime()).TotalSeconds;
        return age > StaleAfterSeconds && !running ? ServiceHealth.Stale : ServiceHealth.Working;
    }
}

/// <summary>Command-line values that survive bad quoting: `--state C:\Users\Sam Lee\…\blocker-state.json` split by
/// PowerShell into several arguments is joined back, and `--state=…` works too.</summary>
public static class Args
{
    public static string? Value(string[] args, string name)
    {
        for (int i = 0; i < args.Length; i++)
        {
            if (args[i].StartsWith(name + "=", StringComparison.Ordinal)) return Clean(args[i][(name.Length + 1)..]);
            if (args[i] != name) continue;
            var parts = new List<string>();
            for (int k = i + 1; k < args.Length && !args[k].StartsWith("--", StringComparison.Ordinal); k++) parts.Add(args[k]);
            return parts.Count == 0 ? null : Clean(string.Join(" ", parts));
        }
        return null;
    }

    private static string Clean(string s) => s.Trim().Trim('"', '\'').Trim();
}
