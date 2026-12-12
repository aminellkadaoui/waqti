using System;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Waqti.Core;

/// <summary>JSON exactly as the Mac app's Swift JSONEncoder writes it, so tasks.json, blocks.json and
/// sessions.json can move between the two apps: camelCase keys, enums as their raw string, UUIDs in
/// upper case, dates as seconds since 2001-01-01 UTC (Foundation's reference date), nil keys left out.</summary>
public static class AppleJson
{
    public static readonly DateTime ReferenceDate = new(2001, 1, 1, 0, 0, 0, DateTimeKind.Utc);

    public static double ToReference(DateTime d) => (d.ToUniversalTime() - ReferenceDate).TotalSeconds;
    public static DateTime FromReference(double s) => ReferenceDate.AddSeconds(s).ToLocalTime();

    public static double ToUnix(DateTime d) => (d.ToUniversalTime() - DateTime.UnixEpoch).TotalSeconds;
    public static DateTime FromUnix(double s) => DateTime.UnixEpoch.AddSeconds(s).ToLocalTime();

    public static readonly JsonSerializerOptions Options = Create(false);
    public static readonly JsonSerializerOptions Pretty = Create(true);

    private static JsonSerializerOptions Create(bool indented)
    {
        var o = new JsonSerializerOptions
        {
            PropertyNamingPolicy = JsonNamingPolicy.CamelCase,
            DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull,
            WriteIndented = indented,
            Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
        };
        o.Converters.Add(new ReferenceDateConverter());
        o.Converters.Add(new UpperGuidConverter());
        o.Converters.Add(new JsonStringEnumConverter(JsonNamingPolicy.CamelCase));
        return o;
    }

    public static T? Load<T>(string path) where T : class
    {
        try
        {
            if (!System.IO.File.Exists(path)) return null;
            var text = System.IO.File.ReadAllText(path);
            if (string.IsNullOrWhiteSpace(text)) return null;
            try { return JsonSerializer.Deserialize<T>(text, Options); }
            catch (JsonException)
            {
                // Damaged, or written by a newer app in a shape this one can't read: keep it aside before the app
                // writes a fresh file over it, so nothing is lost silently.
                Focus.Backup.KeepDamaged(path);
                return null;
            }
        }
        catch { return null; }
    }

    public static void Save<T>(string path, T value, bool pretty = false)
    {
        try { Paths.WriteAtomic(path, JsonSerializer.Serialize(value, pretty ? Pretty : Options)); }
        catch { /* best effort, like `try?` in the Mac app */ }
    }
}

public sealed class ReferenceDateConverter : JsonConverter<DateTime>
{
    public override DateTime Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
        => reader.TokenType == JsonTokenType.Number
            ? AppleJson.FromReference(reader.GetDouble())
            : DateTime.Parse(reader.GetString() ?? "", System.Globalization.CultureInfo.InvariantCulture);

    public override void Write(Utf8JsonWriter writer, DateTime value, JsonSerializerOptions options)
        => writer.WriteNumberValue(AppleJson.ToReference(value));
}

public sealed class UpperGuidConverter : JsonConverter<Guid>
{
    public override Guid Read(ref Utf8JsonReader reader, Type typeToConvert, JsonSerializerOptions options)
        => Guid.Parse(reader.GetString() ?? "");

    public override void Write(Utf8JsonWriter writer, Guid value, JsonSerializerOptions options)
        => writer.WriteStringValue(value.ToString("D").ToUpperInvariant());
}
