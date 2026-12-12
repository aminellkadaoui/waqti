using System;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using Waqti.Core.Prayer;

namespace Waqti.Core;

/// <summary>Prayer settings the Mac keeps in UserDefaults (prayerSource, prayerCountry, prayerCity, prayerLastFetch,
/// reminderLaunches), here in settings.json.</summary>
public sealed partial class Settings
{
    /// <summary>The prayer source, in the Mac's Codable shape ({"muis":{}}, {"jakim":{"zone":"…"}}…).</summary>
    public JsonObject? PrayerSource { get; set; }
    /// <summary>The country chosen in the setup (ISO code), kept even when the source is a file.</summary>
    public string? PrayerCountry { get; set; }
    public string? PrayerCity { get; set; }
    /// <summary>Last successful automatic fetch (at most one a day).</summary>
    public DateTime? PrayerLastFetch { get; set; }
    /// <summary>App opens, for the reminder card («تذكير») that moves one step per open.</summary>
    public int ReminderLaunches { get; set; }

    /// <summary>The saved source. Older settings had only a yabiladi link: it becomes the source.</summary>
    [JsonIgnore]
    public PrayerSource? CurrentPrayerSource
    {
        get
        {
            if (Prayer.PrayerSource.FromJson(PrayerSource) is { } s) return s;
            if (!string.IsNullOrWhiteSpace(YabiladiLink) && YabiladiImport.IsSupported(YabiladiLink)) return Prayer.PrayerSource.Yabiladi(YabiladiLink);
            return null;
        }
        set
        {
            PrayerSource = value?.ToJson();
            if (value is { Kind: PrayerSourceKind.Yabiladi } y) YabiladiLink = y.Link;
        }
    }
}
