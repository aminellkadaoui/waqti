using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Waqti.Core.Prayer;

/// <summary>A short Qur'an verse or a hadith from Sahih al-Bukhari / Sahih Muslim, shown on the Prayer screen (the
/// Mac's Reminder). The texts come from the Mac app's Resources/Reminders/reminders.json, never edited here.</summary>
public sealed class Reminder
{
    [JsonPropertyName("id")] public string Id { get; set; } = "";
    [JsonPropertyName("kind")] public string Kind { get; set; } = "quran";
    [JsonPropertyName("ar")] public string Ar { get; set; } = "";
    [JsonPropertyName("refAr")] public string RefAr { get; set; } = "";
    /// <summary>Verbatim English (Saheeh International / sunnah.com). Other languages show the Arabic.</summary>
    [JsonPropertyName("en")] public string? En { get; set; }
    [JsonPropertyName("refEn")] public string? RefEn { get; set; }

    public string Text => L.Code == "en" ? En ?? Ar : Ar;
    public string Reference => L.Code == "en" && En != null ? RefEn ?? RefAr : RefAr;
    public bool IsArabic => Text == Ar;

    /// <summary>A Qur'an verse between ﴿ ﴾, its pause marks (U+06D6–06DC) kept on the line of the word before them.</summary>
    public string Display
    {
        get
        {
            if (!IsArabic) return Text;
            var t = Text;
            for (int m = 0x06D6; m <= 0x06DC; m++) t = t.Replace(" " + (char)m, " " + (char)m);
            return Kind == "quran" ? "﴿" + t + "﴾" : t;
        }
    }

    private static List<Reminder>? _all;
    public static IReadOnlyList<Reminder> All => _all ??= Load();

    private static List<Reminder> Load()
    {
        try
        {
            using var s = typeof(Reminder).Assembly.GetManifestResourceStream("Waqti.Reminders.json");
            if (s == null) return new();
            using var r = new StreamReader(s);
            return JsonSerializer.Deserialize<List<Reminder>>(r.ReadToEnd()) ?? new();
        }
        catch { return new(); }
    }

    private static List<Reminder>? _order;
    /// <summary>The same mixed order on every PC (fixed seed), so a verse doesn't come back for a long while.</summary>
    public static IReadOnlyList<Reminder> Order => _order ??= Shuffle(All, 0x5741_5154_4932UL);

    public static List<Reminder> Shuffle(IReadOnlyList<Reminder> items, ulong seed)
    {
        var list = items.ToList();
        var state = seed;
        ulong Next()
        {
            state += 0x9E37_79B9_7F4A_7C15UL;
            var z = state;
            z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9UL;
            z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EBUL;
            return z ^ (z >> 31);
        }
        for (int i = list.Count - 1; i > 0; i--)
        {
            int j = (int)(Next() % (ulong)(i + 1));
            (list[i], list[j]) = (list[j], list[i]);
        }
        return list;
    }

    /// <summary>One step per hour and one per app open.</summary>
    public static int Index(DateTime date, int launches, int offset, int count)
    {
        if (count <= 0) return 0;
        var hours = (long)Math.Floor((date.ToUniversalTime() - DateTime.UnixEpoch).TotalHours);
        var i = (int)((hours + launches + offset) % count);
        return i < 0 ? i + count : i;
    }
}
