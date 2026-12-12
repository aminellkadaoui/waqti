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

    /// <summary>Replaces Waqti's section of a hosts file ("\n" line endings). Only the host part of a rule goes in
    /// (youtube.com/shorts adds nothing: path rules need a browser extension).</summary>
    public static string Render(string hosts, IEnumerable<string> sites)
    {
        var lines = hosts.Split('\n').ToList();
        int b = lines.IndexOf(Begin), e = lines.IndexOf(End);
        if (b >= 0 && e >= b) lines.RemoveRange(b, e - b + 1);
        while (lines.Count > 0 && lines[^1] == "") lines.RemoveAt(lines.Count - 1);
        var hostsOnly = sites.Where(s => !s.Contains('/')).ToList();
        if (hostsOnly.Count == 0) return string.Join("\n", lines) + "\n";
        var block = new List<string> { Begin };
        foreach (var h in hostsOnly)
            foreach (var name in new[] { h, "www." + h, "m." + h })
            {
                block.Add("0.0.0.0 " + name);
                block.Add(":: " + name);
            }
        block.Add(End);
        lines.Add("");
        lines.AddRange(block);
        return string.Join("\n", lines) + "\n";
    }

    /// <summary>Windows keeps CRLF in the hosts file; render with "\n" and convert back.</summary>
    public static string RenderCrlf(string hosts, IEnumerable<string> sites)
    {
        var lf = hosts.Replace("\r\n", "\n");
        return Render(lf, sites).Replace("\n", "\r\n");
    }
}

/// <summary>File shared between the app (writes) and the elevated blocker task (reads): blocker-state.json.
/// Dates are seconds since 1970, as in the Mac app.</summary>
public sealed class BlockerState
{
    public sealed class Entry
    {
        public string Site { get; set; } = "";
        [JsonConverter(typeof(UnixDateConverter))] public DateTime? Until { get; set; }
    }

    [JsonConverter(typeof(UnixDateConverter))] public DateTime? Updated { get; set; }
    public List<Entry> Entries { get; set; } = new();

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
