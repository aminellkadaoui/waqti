using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using Waqti.Core.Tracking;

namespace Waqti.Core.Blocking;

// The newer locks (LockKind Math…Prayer): pure rules shared with the Mac (Blocking/UnlockChallenges.swift),
// same formats so blocks.json moves between the two apps. Tested in UnlockTests.

public sealed record MathProblem(string Text, int Answer);

/// <summary>Built-in templates per level. Easy: add or subtract two 2-digit numbers. Medium: multiply two 2-digit
/// numbers, or add/subtract 3-digit ones. Hard: two steps ((a × b) ± c) or a division with a whole result.</summary>
public static class MathChallenge
{
    public static List<MathProblem> Problems(MathLevel level, int count, Random? rng = null)
    {
        var r = rng ?? Random.Shared;
        return Enumerable.Range(0, Math.Max(1, count)).Select(_ => Problem(level, r)).ToList();
    }

    public static MathProblem Problem(MathLevel level, Random r)
    {
        int N(int lo, int hi) => r.Next(lo, hi + 1);
        switch (level)
        {
            case MathLevel.Easy:
            {
                int a = N(10, 99), b = N(10, 99);
                if (r.Next(2) == 0) return new($"{a} + {b}", a + b);
                int x = Math.Max(a, b), y = Math.Min(a, b);
                return new($"{x} − {y}", x - y);
            }
            case MathLevel.Medium:
                switch (N(0, 2))
                {
                    case 0: { int a = N(12, 99), b = N(12, 99); return new($"{a} × {b}", a * b); }
                    case 1: { int a = N(100, 999), b = N(100, 999); return new($"{a} + {b}", a + b); }
                    default:
                    {
                        int a = N(100, 999), b = N(100, 999);
                        int x = Math.Max(a, b), y = Math.Min(a, b);
                        return new($"{x} − {y}", x - y);
                    }
                }
            default:
                switch (N(0, 2))
                {
                    case 0: { int a = N(12, 99), b = N(12, 99), c = N(100, Math.Min(999, a * b - 1)); return new($"({a} × {b}) − {c}", a * b - c); }
                    case 1: { int a = N(12, 99), b = N(12, 99), c = N(100, 999); return new($"({a} × {b}) + {c}", a * b + c); }
                    default: { int b = N(12, 29), q = N(12, 49); return new($"{b * q} ÷ {b}", q); }
                }
        }
    }

    /// <summary>Evaluates a problem's text (to check the templates): numbers, + − × ÷ and one pair of brackets.</summary>
    public static int? Evaluate(string text)
    {
        var parts = text.Replace("(", "").Replace(")", "").Split(' ', StringSplitOptions.RemoveEmptyEntries);
        if (parts.Length % 2 != 1 || !int.TryParse(parts[0], out var acc)) return null;
        for (int i = 1; i + 1 < parts.Length; i += 2)
        {
            if (!int.TryParse(parts[i + 1], out var v)) return null;
            switch (parts[i])
            {
                case "+": acc += v; break;
                case "−" or "-": acc -= v; break;
                case "×": acc *= v; break;
                case "÷": if (v == 0 || acc % v != 0) return null; acc /= v; break;
                default: return null;
            }
        }
        return acc;
    }

    /// <summary>The typed answer as a number: Western or Arabic-Indic digits, an optional minus sign, spaces ignored.</summary>
    public static int? Parse(string typed)
    {
        var sb = new StringBuilder();
        foreach (var ch in typed)
        {
            if (char.IsWhiteSpace(ch)) continue;
            if (char.IsDigit(ch)) sb.Append((int)char.GetNumericValue(ch));
            else if ((ch == '-' || ch == '−') && sb.Length == 0) sb.Append('-');
            else return null;
        }
        return int.TryParse(sb.ToString(), NumberStyles.AllowLeadingSign, CultureInfo.InvariantCulture, out var n) ? n : null;
    }

    public static bool IsCorrect(string typed, MathProblem p) => Parse(typed) == p.Answer;
}

/// <summary>Password from another person: PBKDF2-HMAC-SHA256 of the NFC-normalized UTF-8 password, 32 bytes, hex.</summary>
public static class LockPassword
{
    public const int Rounds = 150_000;
    public const int MinLength = 4;

    public static string Hash(string password, string saltHex, int rounds)
    {
        var pw = Encoding.UTF8.GetBytes(password.Normalize(NormalizationForm.FormC));
        var salt = Hex.Bytes(saltHex);
        return Hex.Of(Rfc2898DeriveBytes.Pbkdf2(pw, salt, Math.Max(1, rounds), HashAlgorithmName.SHA256, 32));
    }

    /// <summary>Fills the lock with a new salt and the hash of `password` (the password itself is not kept).</summary>
    public static void Set(string password, BlockLock l)
    {
        var salt = Hex.Of(RandomNumberGenerator.GetBytes(16));
        l.PasswordSalt = salt;
        l.PasswordRounds = Rounds;
        l.PasswordHash = Hash(password, salt, Rounds);
    }

    public static bool Verify(string password, BlockLock l)
    {
        if (password.Length == 0 || string.IsNullOrEmpty(l.PasswordHash) || l.PasswordSalt == null) return false;
        return Hex.EqualConstantTime(Hash(password, l.PasswordSalt, l.PasswordRounds ?? Rounds), l.PasswordHash);
    }

    /// <summary>Typed twice by the other person: both the same and long enough.</summary>
    public static bool Acceptable(string a, string b) => a == b && new StringInfo(a).LengthInTextElements >= MinLength;
}

public static class Hex
{
    public static string Of(byte[] b) => Convert.ToHexString(b).ToLowerInvariant();

    public static byte[] Bytes(string hex)
    {
        var out_ = new List<byte>();
        for (int i = 0; i + 1 < hex.Length; i += 2)
            if (byte.TryParse(hex.AsSpan(i, 2), NumberStyles.HexNumber, CultureInfo.InvariantCulture, out var b)) out_.Add(b);
        return out_.ToArray();
    }

    public static bool EqualConstantTime(string a, string b)
    {
        var x = Encoding.ASCII.GetBytes(a.ToLowerInvariant());
        var y = Encoding.ASCII.GetBytes(b.ToLowerInvariant());
        return x.Length == y.Length && CryptographicOperations.FixedTimeEquals(x, y);
    }
}

/// <summary>QR code in another room: the paired iPhone scans «waqti-unlock:&lt;token&gt;» and posts it.</summary>
public static class QrUnlock
{
    public static string NewToken() => Hex.Of(RandomNumberGenerator.GetBytes(16));
    public static string Payload(string token) => "waqti-unlock:" + token;

    public static bool Matches(BlockLock l, string token) =>
        l.Kind == LockKind.QrCode && !string.IsNullOrEmpty(l.QrToken) && l.QrToken.Length == token.Length && Hex.EqualConstantTime(l.QrToken, token);
}

/// <summary>«اكتب لماذا تريد فتحه»: words with at least 2 letters, in any script.</summary>
public static class ReasonCheck
{
    public static int Words(string text)
    {
        int n = 0;
        var word = new StringBuilder();
        void Flush() { if (word.ToString().Count(char.IsLetter) >= 2) n++; word.Clear(); }
        foreach (var ch in text)
        {
            if (char.IsWhiteSpace(ch) || (char.IsPunctuation(ch) && ch != '\'') || char.IsSymbol(ch)) Flush();
            else word.Append(ch);
        }
        Flush();
        return n;
    }

    public static bool Enough(string text, int min) => Words(text) >= min;
}

/// <summary>One reason typed to open a lock, kept in unlock-reasons.json («أسبابك السابقة»).</summary>
public sealed class UnlockReason
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public DateTime Date { get; set; }
    public string Block { get; set; } = "";
    public string Text { get; set; } = "";
}

public static class ReasonLog
{
    public static string PathIn(string? folder = null) => System.IO.Path.Combine(folder ?? Paths.Folder, "unlock-reasons.json");

    public static List<UnlockReason> Load(string? folder = null) => AppleJson.Load<List<UnlockReason>>(PathIn(folder)) ?? new();

    public static void Append(UnlockReason r, string? folder = null)
    {
        var all = Load(folder);
        all.Add(r);
        AppleJson.Save(PathIn(folder), all);
    }
}

/// <summary>Until the next prayer: opens once the first prayer (not sunrise) after the lock started is marked prayed.</summary>
public static class PrayerUnlock
{
    public static (string id, DateTime date)? Target(DateTime lockedAt, IEnumerable<(string id, DateTime date)> occurrences)
    {
        var after = occurrences.Where(o => o.date > lockedAt).OrderBy(o => o.date).ToList();
        return after.Count > 0 ? after[0] : null;
    }

    public static bool Satisfied(DateTime? lockedAt, IEnumerable<(string id, DateTime date)> occurrences, IReadOnlyDictionary<string, bool> marks)
    {
        if (lockedAt is not DateTime at || Target(at, occurrences) is not { } t) return false;
        return marks.TryGetValue(t.id, out var v) && v;
    }
}

/// <summary>Live status of a block, as the Mac cards show it («مقفل حتى 18:00», «في استراحة 4 د», «يبدأ 21:00»).</summary>
public static class BlockStatusText
{
    public static int Minutes(TimeSpan t) => Math.Max(1, (int)Math.Ceiling(t.TotalMinutes));

    /// <summary>"18:00" today, "الأحد 18:00" on another day.</summary>
    public static string When(DateTime d, DateTime now) =>
        d.Date == now.Date ? Format.Clock(d) : $"{L.Culture.DateTimeFormat.GetDayName(d.DayOfWeek)} {Format.Clock(d)}";
}

/// <summary>«يحظر 8 مواقع وتطبيقين · كل يوم 09:00–12:00 · مفتاح USB: iPhone»</summary>
public static class BlockSummary
{
    public static string Line(BlockList b)
    {
        var parts = new List<string> { What(b), When(b.Schedule) };
        if (b.BreakRule.Kind != BreakKind.None) parts.Add(b.BreakRule.Label);
        parts.Add(b.Lock.Label);
        return string.Join(" · ", parts);
    }

    public static string What(BlockList b)
    {
        int sites = b.Sites.Count(s => s != "*"), apps = b.Apps.Count;
        if (b.BlocksAllWeb) return apps > 0 ? L.T("يحظر الإنترنت كله و%lld تطبيقات", apps) : L.T("يحظر الإنترنت كله");
        return (sites, apps) switch
        {
            (0, 0) => L.T("لا يحظر شيئًا بعد"),
            (_, 0) => L.T("يحظر %lld مواقع", sites),
            (0, _) => L.T("يحظر %lld تطبيقات", apps),
            _ => L.T("يحظر %lld مواقع و%lld تطبيقات", sites, apps),
        };
    }

    /// <summary>«كل يوم 09:00–12:00» when every day has the same single stretch, else the schedule's label.</summary>
    public static string When(BlockSchedule s)
    {
        if (s.Mode != ScheduleMode.Weekly || s.Slots.Count != 7 || s.Slots.Select(x => x.Weekday).Distinct().Count() != 7) return s.Label;
        var f = s.Slots[0];
        if (!s.Slots.All(x => x.Start == f.Start && x.End == f.End)) return s.Label;
        return L.T("كل يوم %@–%@", BlockLock.Hm(f.Start), BlockLock.Hm(f.End % 1440));
    }
}

/// <summary>Ready-made lists for the «القوالب» tab (the Mac's BlockTemplates), with Windows program names.</summary>
public static class BlockTemplates
{
    public sealed record Template(string Name, string Icon, BlockList List);

    private static List<BlockedApp> Chat() => new()
    {
        new BlockedApp { BundleId = "whatsapp.exe", Name = "WhatsApp" },
        new BlockedApp { BundleId = "telegram.exe", Name = "Telegram" },
        new BlockedApp { BundleId = "discord.exe", Name = "Discord" },
    };

    private static void PageRules(BlockList b)
    {
        foreach (var site in SiteRuleChips.All) foreach (var c in SiteRuleChips.Defaults(site)) b.Set(c, true);
    }

    public static IReadOnlyList<Template> All
    {
        get
        {
            Template Make(string name, string icon, Action<BlockList> edit)
            {
                var b = BlockList.New(name); b.Icon = icon; edit(b);
                return new Template(name, icon, b);
            }
            var social = new[] { "tiktok.com", "x.com", "facebook.com", "snapchat.com", "reddit.com", "threads.net" };
            return new[]
            {
                Make(L.T("الكتابة"), "doc.text", b => { PageRules(b); b.Sites.AddRange(social); }),
                Make(L.T("العمل العميق"), "brain", b => { PageRules(b); b.Sites.AddRange(social.Concat(new[] { "netflix.com", "twitch.tv" })); b.Apps = Chat(); }),
                Make(L.T("البحث"), "magnifyingglass", b => { PageRules(b); b.Sites.AddRange(social.Concat(new[] { "netflix.com", "twitch.tv", "amazon.com", "aliexpress.com" })); }),
                Make(L.T("الدراسة"), "book", b =>
                {
                    b.BlockAllWeb = true;
                    b.Exceptions = new() { "wikipedia.org", "khanacademy.org", "docs.google.com", "drive.google.com", "scholar.google.com", "translate.google.com" };
                    b.Apps = Chat(); b.Apps.Add(new BlockedApp { BundleId = "steam.exe", Name = "Steam" });
                }),
            };
        }
    }
}
