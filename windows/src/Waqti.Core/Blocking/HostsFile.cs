using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Waqti.Core.Blocking;

/// <summary>Waqti's section of the hosts file. Same markers as the Mac version, so a hosts file
/// edited by either app is recognised.</summary>
public static class HostsFile
{
    public const string Begin = "# >>> Waqt blocker (do not edit)";
    public const string End = "# <<< Waqt blocker";

    public static string WindowsPath =>
        System.IO.Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.System), "drivers", "etc", "hosts");

    /// <summary>Name prefixes added for every blocked host: the site, its www., m. and mobile. names.</summary>
    public static readonly string[] Prefixes = { "", "www.", "m.", "mobile." };

    /// <summary>Host names the hosts file can block for one rule. Only whole sites go in: a page rule
    /// (youtube.com/shorts) or a wildcard in the middle (reddit.*) needs the browser extension. "*.reddit.com" blocks
    /// reddit.com and its usual names. Anything that is not a clean host name is refused, so a rule can never inject
    /// its own line into the hosts file. Arabic or other non-ASCII names are written in punycode.</summary>
    public static IReadOnlyList<string> HostNames(string site)
    {
        var s = (site ?? "").Trim().ToLowerInvariant();
        foreach (var p in new[] { "https://", "http://" }) if (s.StartsWith(p, StringComparison.Ordinal)) s = s[p.Length..];
        if (s.StartsWith("*.", StringComparison.Ordinal)) s = s[2..];
        if (s.StartsWith("www.", StringComparison.Ordinal)) s = s[4..];
        while (s.EndsWith('/')) s = s[..^1];
        if (s.Length == 0 || s.Contains('/') || s.Contains('*')) return Array.Empty<string>();
        if (s.Any(c => c > 127))
        {
            try { s = new System.Globalization.IdnMapping().GetAscii(s); } catch { return Array.Empty<string>(); }
        }
        if (!IsHostName(s)) return Array.Empty<string>();
        return Prefixes.Select(p => p + s).Where(n => n.Length <= 253).Distinct().ToList();
    }

    private static bool IsHostName(string s)
    {
        if (s.Length is < 3 or > 253 || !s.Contains('.')) return false;
        foreach (var label in s.Split('.'))
        {
            if (label.Length is 0 or > 63 || label[0] == '-' || label[^1] == '-') return false;
            if (!label.All(c => c is >= 'a' and <= 'z' or >= '0' and <= '9' or '-' or '_')) return false;
        }
        return true;
    }

    /// <summary>Replaces Waqti's section of a hosts file ("\n" line endings): an IPv4 (0.0.0.0) and an IPv6 (::) line
    /// for every name of every whole-site rule.</summary>
    public static string Render(string hosts, IEnumerable<string> sites)
    {
        var lines = hosts.Split('\n').ToList();
        int b = lines.IndexOf(Begin), e = lines.IndexOf(End);
        if (b >= 0 && e >= b) lines.RemoveRange(b, e - b + 1);
        while (lines.Count > 0 && lines[^1] == "") lines.RemoveAt(lines.Count - 1);
        var names = sites.SelectMany(HostNames).Distinct().ToList();
        if (names.Count == 0) return string.Join("\n", lines) + "\n";
        var block = new List<string> { Begin };
        foreach (var name in names)
        {
            block.Add("0.0.0.0 " + name);
            block.Add(":: " + name);
        }
        block.Add(End);
        lines.Add("");
        lines.AddRange(block);
        return string.Join("\n", lines) + "\n";
    }

    /// <summary>True when the file already has exactly the section Render would write (the daemon re-applies it
    /// when an antivirus or another program reset the file).</summary>
    public static bool IsApplied(string hosts, IEnumerable<string> sites)
    {
        var lf = hosts.Replace("\r\n", "\n");
        return Render(lf, sites) == (lf.EndsWith('\n') ? lf : lf + "\n");
    }

    /// <summary>Windows keeps CRLF in the hosts file; render with "\n" and convert back.</summary>
    public static string RenderCrlf(string hosts, IEnumerable<string> sites)
    {
        var lf = hosts.Replace("\r\n", "\n");
        return Render(lf, sites).Replace("\n", "\r\n");
    }
}

/// <summary>File shared between the app (writes) and the elevated blocker task (reads): blocker-state.json.
/// Dates are seconds since 1970, as in the Mac app. The Mac reads only `updated` and `entries[].site/until`; the other
/// fields are optional additions of the Windows service (the Mac ignores unknown keys), so the file stays compatible.</summary>
public sealed class BlockerState
{
    /// <summary>Bumped when the service must be reinstalled to understand the file (shown as «outdated» in the app).</summary>
    public const int Protocol = 2;

    /// <summary>How long the service must keep something blocked by itself, even if the app quits or this file is
    /// deleted: until a time (timer lock), until the PC restarts, or while the lock holds.</summary>
    public interface IHold
    {
        DateTime? Until { get; set; }
        bool? UntilReboot { get; set; }
        bool? Locked { get; set; }
    }

    public sealed class Entry : IHold
    {
        public string Site { get; set; } = "";
        [JsonConverter(typeof(UnixDateConverter))] public DateTime? Until { get; set; }
        public bool? UntilReboot { get; set; }
        public bool? Locked { get; set; }
    }

    /// <summary>A program to close: file name in lower case ("discord.exe") or a full path.</summary>
    public sealed class AppEntry : IHold
    {
        public string Exe { get; set; } = "";
        [JsonConverter(typeof(UnixDateConverter))] public DateTime? Until { get; set; }
        public bool? UntilReboot { get; set; }
        public bool? Locked { get; set; }
    }

    /// <summary>Block the whole internet except these sites (Windows Firewall rule written by the service).</summary>
    public sealed class InternetEntry : IHold
    {
        public List<string> Allow { get; set; } = new();
        [JsonConverter(typeof(UnixDateConverter))] public DateTime? Until { get; set; }
        public bool? UntilReboot { get; set; }
        public bool? Locked { get; set; }
    }

    /// <summary>«تجميد الجهاز»: full-screen cover until a time; only the allowed programs can be used.</summary>
    public sealed class FreezeEntry
    {
        [JsonConverter(typeof(UnixDateConverter))] public DateTime? Until { get; set; }
        public string Title { get; set; } = "";
        public List<string> Allowed { get; set; } = new();
    }

    [JsonConverter(typeof(UnixDateConverter))] public DateTime? Updated { get; set; }
    public List<Entry> Entries { get; set; } = new();
    public List<AppEntry>? Apps { get; set; }
    public InternetEntry? Internet { get; set; }
    public FreezeEntry? Freeze { get; set; }

    public static readonly JsonSerializerOptions Json = new()
    {
        PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
        DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
    };

    public string Serialize() => JsonSerializer.Serialize(this, Json);
    public static BlockerState? Parse(string s) { try { return JsonSerializer.Deserialize<BlockerState>(s, Json); } catch { return null; } }
}

public sealed class UnixDateConverter : JsonConverter<DateTime?>
{
    public override DateTime? Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
        => reader.TokenType == JsonTokenType.Null ? null : AppleJson.FromUnix(reader.GetDouble());

    public override void Write(Utf8JsonWriter writer, DateTime? value, JsonSerializerOptions options)
    {
        if (value is DateTime d) writer.WriteNumberValue(Math.Round(AppleJson.ToUnix(d), 3));
        else writer.WriteNullValue();
    }
}
