using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Text.Json.Nodes;
using Waqti.Core.Blocking;

namespace Waqti.Core.Assistant;

/// <summary>Creating and changing block lists from the assistant / MCP tools (the Mac's BlockEdits). Pure, so the lock
/// rules are tested: a locked block only gets stricter (LockGuard), and is never switched off from a tool.</summary>
public static class BlockEdits
{
    public sealed class Refused : Exception { public Refused(string message) : base(message) { } }

    public static readonly Dictionary<string, LockKind> LockKinds = new()
    {
        ["none"] = LockKind.None, ["timer"] = LockKind.Timer, ["random_text"] = LockKind.RandomText,
        ["range"] = LockKind.Range, ["delay"] = LockKind.Delay, ["restart"] = LockKind.Restart,
    };
    public static readonly Dictionary<string, BreakKind> BreakKinds = new() { ["none"] = BreakKind.None, ["pomodoro"] = BreakKind.Pomodoro, ["allowance"] = BreakKind.Allowance };
    public static readonly Dictionary<string, ScheduleMode> ScheduleModes = new() { ["always"] = ScheduleMode.Always, ["weekly"] = ScheduleMode.Weekly, ["calendar"] = ScheduleMode.Calendar };
    public static readonly Dictionary<string, int> Weekdays = new() { ["sun"] = 1, ["mon"] = 2, ["tue"] = 3, ["wed"] = 4, ["thu"] = 5, ["fri"] = 6, ["sat"] = 7 };

    /// <summary>"telegram.exe" as is; anything else is not found (the app resolves names from its own lists).</summary>
    public static BlockedApp? ExeOnly(string s)
    {
        var t = s.Trim();
        if (!t.EndsWith(".exe", StringComparison.OrdinalIgnoreCase) || t.Contains('\\') || t.Contains('/')) return null;
        var id = t.ToLowerInvariant();
        return new BlockedApp { BundleId = id, Name = System.IO.Path.GetFileNameWithoutExtension(t) };
    }

    /// <summary>Applies the tool arguments to a copy of `baseList`.</summary>
    public static BlockList Apply(JsonNode? a, BlockList baseList, DateTime now, Func<string, BlockedApp?>? resolveApp = null)
    {
        resolveApp ??= ExeOnly;
        var b = baseList.Clone();
        if (a.Get("name").Str()?.Trim() is { Length: > 0 } n) b.Name = n;

        List<string>? SitesOf(string key)
        {
            if (a.Get(key).Array() is not JsonArray list) return null;
            var r = new List<string>();
            foreach (var v in list)
            {
                if (v.Str() is not string s) continue;
                r.Add(Sites.Normalize(s) ?? throw new Refused($"«{s}» is not a site or page address (e.g. instagram.com or youtube.com/shorts). / ليس عنوان موقع صالحًا."));
            }
            return r;
        }
        static List<string> Merge(List<string> current, List<string>? set, List<string>? add, List<string>? remove)
        {
            var out_ = (set ?? current).ToList();
            foreach (var s in add ?? new()) if (!out_.Contains(s)) out_.Add(s);
            if (remove != null) out_.RemoveAll(remove.Contains);
            return out_;
        }
        b.Sites = Merge(b.Sites, SitesOf("sites"), SitesOf("add_sites"), SitesOf("remove_sites"));
        b.Exceptions = Merge(b.Exceptions, SitesOf("exceptions"), SitesOf("add_exceptions"), SitesOf("remove_exceptions"));
        List<string>? Words(string k) => a.Get(k).Array()?.Select(x => x.Str()?.Trim().ToLowerInvariant()).Where(x => !string.IsNullOrEmpty(x)).Select(x => x!).ToList();
        var kw = Merge(b.Keywords ?? new(), Words("keywords"), Words("add_keywords"), Words("remove_keywords"));
        b.Keywords = kw.Count == 0 ? null : kw;
        if (a.Get("block_all_web").Bool() is bool all) b.BlockAllWeb = all ? true : null;

        List<BlockedApp>? AppsOf(string key)
        {
            if (a.Get(key).Array() is not JsonArray list) return null;
            var r = new List<BlockedApp>();
            foreach (var v in list)
            {
                var s = v.Str()?.Trim();
                if (string.IsNullOrEmpty(s)) continue;
                r.Add(resolveApp(s) ?? throw new Refused($"App «{s}» not found on this PC. Use its name as shown in the Start menu or its program file (e.g. discord.exe). / لم أجد التطبيق."));
            }
            return r;
        }
        if (AppsOf("apps") is { } set) b.Apps = set;
        foreach (var app in AppsOf("add_apps") ?? new())
            if (!b.Apps.Any(x => string.Equals(x.BundleId, app.BundleId, StringComparison.OrdinalIgnoreCase))) b.Apps.Add(app);
        if (AppsOf("remove_apps") is { } rem) b.Apps.RemoveAll(x => rem.Any(r => string.Equals(r.BundleId, x.BundleId, StringComparison.OrdinalIgnoreCase)));

        if (a.Get("schedule") is JsonObject sch) b.Schedule = Schedule(sch, b.Schedule);
        if (a.Get("break") is JsonObject br) b.BreakRule = BreakRuleOf(br, b.BreakRule);
        if (a.Get("prayer_pause_minutes").Int() is int p) b.PrayerPauseMinutes = Math.Clamp(p, 0, 60);
        if (a.Get("lock") is JsonObject l)
        {
            var next = Lock(l, now);
            if (!SameLock(next, b.Lock))
            {
                b.Lock = next;
                b.Lock.LockedAt = now;
                b.Lock.LockedBoot = LockCheck.BootSession() is { Length: > 0 } boot ? boot : null;
                b.Lock.UnlockRequestedAt = null;
            }
        }
        return b;
    }

    private static bool SameLock(BlockLock x, BlockLock y) =>
        x.Kind == y.Kind && x.Until == y.Until && x.TextLength == y.TextLength && x.RangeStart == y.RangeStart && x.RangeEnd == y.RangeEnd && x.DelayMinutes == y.DelayMinutes;

    public static BlockSchedule Schedule(JsonObject s, BlockSchedule baseSchedule)
    {
        var out_ = new BlockSchedule { Mode = baseSchedule.Mode, Slots = baseSchedule.Slots.ToList(), CalendarIds = baseSchedule.CalendarIds.ToList(), StartAt = baseSchedule.StartAt };
        if (s.Get("mode").Str() is string m)
        {
            if (!ScheduleModes.TryGetValue(m, out var mode)) throw new Refused("schedule.mode must be always, weekly or calendar.");
            out_.Mode = mode;
        }
        if (s.Get("slots").Array() is JsonArray slots)
        {
            var cells = new HashSet<WeekCell>();
            foreach (var slot in slots)
            {
                if (Minutes(slot.Get("start").Str()) is not int start || Minutes(slot.Get("end").Str(), allow24: true) is not int end || end <= start)
                    throw new Refused("Each slot needs start and end as \"HH:mm\" with end after start (\"24:00\" = midnight).");
                var days = new List<int>();
                foreach (var d in slot.Get("days").Array() ?? new JsonArray())
                {
                    if (d.Int() is int n && n >= 1 && n <= 7) days.Add(n);
                    else if (d.Str() is string ds && ds.Length >= 3 && Weekdays.TryGetValue(ds[..3].ToLowerInvariant(), out var w)) days.Add(w);
                    else throw new Refused("slot.days: use sun, mon, tue, wed, thu, fri, sat (or 1 = Sunday … 7 = Saturday).");
                }
                foreach (var day in days.Count == 0 ? Enumerable.Range(1, 7) : days)
                    for (int q = start / 15 * 15; q < end; q += 15) cells.Add(new WeekCell(day, q));
            }
            out_.Slots = BlockSchedule.Merged(cells);
            if (s.Get("mode") == null) out_.Mode = ScheduleMode.Weekly;
        }
        if (s.Get("calendar_ids").Array() is JsonArray ids) out_.CalendarIds = ids.Select(x => x.Str()).OfType<string>().ToList();
        return out_;
    }

    public static BreakRule BreakRuleOf(JsonObject r, BreakRule baseRule)
    {
        var out_ = new BreakRule { Kind = baseRule.Kind, WorkMinutes = baseRule.WorkMinutes, RestMinutes = baseRule.RestMinutes, AllowanceMinutes = baseRule.AllowanceMinutes };
        if (r.Get("kind").Str() is string k)
        {
            if (!BreakKinds.TryGetValue(k, out var kind)) throw new Refused("break.kind must be none, pomodoro or allowance.");
            out_.Kind = kind;
        }
        if (r.Get("work_minutes").Int() is int w) out_.WorkMinutes = Math.Clamp(w, 5, 240);
        if (r.Get("rest_minutes").Int() is int rr) out_.RestMinutes = Math.Clamp(rr, 1, 120);
        if (r.Get("allowance_minutes").Int() is int al) out_.AllowanceMinutes = Math.Clamp(al, 0, 600);
        return out_;
    }

    public static BlockLock Lock(JsonNode l, DateTime now)
    {
        if (l.Get("kind").Str() is not string k || !LockKinds.TryGetValue(k, out var kind))
            throw new Refused("lock.kind must be none, timer, random_text, range, delay or restart.");
        var out_ = new BlockLock { Kind = kind };
        switch (kind)
        {
            case LockKind.Timer:
                if (l.Get("until").Str() is string u && ParseDate(u) is DateTime d) out_.Until = d;
                else out_.Until = now.AddMinutes(Math.Max(1, l.Get("minutes").Int() ?? 60));
                if (out_.Until <= now) throw new Refused("lock.until must be in the future.");
                break;
            case LockKind.RandomText: out_.TextLength = Math.Clamp(l.Get("text_length").Int() ?? 100, 20, 1000); break;
            case LockKind.Range:
                if (Minutes(l.Get("range_start").Str()) is not int s || Minutes(l.Get("range_end").Str(), allow24: true) is not int e)
                    throw new Refused("A range lock needs range_start and range_end as \"HH:mm\".");
                out_.RangeStart = s; out_.RangeEnd = e;
                break;
            case LockKind.Delay: out_.DelayMinutes = Math.Clamp(l.Get("delay_minutes").Int() ?? 30, 1, 24 * 60); break;
        }
        return out_;
    }

    /// <summary>Refuses a change that would weaken a block that is locked right now.</summary>
    public static void CheckSafe(BlockList old, BlockList next, LockCheck state)
    {
        if (state.State == LockState.Free) return;
        if (LockGuard.IsLoosening(old, next))
            throw new Refused($"«{old.Name}» is locked: a locked block can only get stricter (adding is fine; removing or loosening is refused). / القائمة مقفلة: يمكن تشديدها فقط، لا تخفيفها.");
    }

    /// <summary>Switching on is always allowed; switching a locked block off never is (from a tool).</summary>
    public static void CheckSwitch(BlockList b, bool on, LockCheck state)
    {
        if (on || !b.Enabled || state.State == LockState.Free) return;
        if (state.State == LockState.Blocked)
            throw new Refused($"«{b.Name}» is locked and can't be switched off now. {state.Reason} / القائمة مقفلة ولا يمكن إيقافها الآن.");
        throw new Refused($"«{b.Name}» is locked: only the user can unlock it, by hand in Waqti › Blocks. / القائمة مقفلة: يفتحها المستخدم بنفسه من شاشة الحظر.");
    }

    /// <summary>True when the arguments would lock something or switch a locked list on (the assistant asks first).</summary>
    public static bool IsLocking(JsonNode? a, BlockList? existing)
    {
        if (a.Get("lock").Get("kind").Str() is string k && k != "none") return true;
        return a.Get("enabled").Bool() == true && (existing?.Lock.Kind ?? LockKind.None) != LockKind.None;
    }

    /// <summary>"21:30" → 1290. `allow24`: "24:00" = 1440.</summary>
    public static int? Minutes(string? s, bool allow24 = false)
    {
        if (s == null) return null;
        var p = s.Split(':');
        if (p.Length != 2 || !int.TryParse(p[0].Trim(), out var h) || !int.TryParse(p[1].Trim(), out var m) || m < 0 || m > 59) return null;
        if (allow24 && h == 24 && m == 0) return 1440;
        if (h < 0 || h > 23) return null;
        return h * 60 + m;
    }

    /// <summary>ISO date-time ("2026-12-12T18:00:00+01:00", "2026-12-12T18:00") or a date ("2026-12-12"), local time.</summary>
    public static DateTime? ParseDate(string s)
    {
        s = s.Trim();
        if ((s.EndsWith("Z") || System.Text.RegularExpressions.Regex.IsMatch(s, @"[+-]\d\d:?\d\d$")) &&
            DateTimeOffset.TryParse(s, CultureInfo.InvariantCulture, DateTimeStyles.None, out var o)) return o.LocalDateTime;
        foreach (var f in new[] { "yyyy-MM-dd'T'HH:mm:ss", "yyyy-MM-dd'T'HH:mm", "yyyy-MM-dd HH:mm", "yyyy-MM-dd" })
            if (DateTime.TryParseExact(s, f, CultureInfo.InvariantCulture, DateTimeStyles.AssumeLocal, out var d)) return d;
        return null;
    }

    /// <summary>"randomText" → "random_text" (the tools' spelling of every lock kind).</summary>
    public static string LockName(LockKind k)
    {
        var raw = k.ToString();
        var sb = new System.Text.StringBuilder();
        for (int i = 0; i < raw.Length; i++)
        {
            var c = raw[i];
            if (char.IsUpper(c)) { if (i > 0) sb.Append('_'); sb.Append(char.ToLowerInvariant(c)); } else sb.Append(c);
        }
        return sb.ToString();
    }
}
