using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Waqti.Core.Prayer;

public enum PrayerAlert { Missing, EndingSoon }

/// <summary>Keeps imported months in prayer-months.json (same JSON as the Mac app). Local only, no server.</summary>
public sealed class PrayerStore
{
    public List<PrayerMonth> Months { get; private set; } = new();
    public event Action? Changed;
    public string? LastError { get; private set; }
    private readonly string _path;

    public PrayerStore(string? folder = null)
    {
        _path = Path.Combine(folder ?? Paths.Folder, "prayer-months.json");
        Load();
    }

    public void Load()
    {
        try { if (File.Exists(_path)) Months = Decode(File.ReadAllText(_path)); }
        catch { Months = new(); }
    }

    public void Save()
    {
        try { Paths.WriteAtomic(_path, Encode(Months)); LastError = null; } catch (Exception e) { LastError = e.Message; }
        Changed?.Invoke();
    }

    public PrayerMonth ImportFile(string path)
    {
        var month = PrayerFile.Parse(File.ReadAllText(path));
        Add(month);
        return month;
    }

    /// <summary>Adds a month; days already known are replaced by the new file (the newest sheet wins).</summary>
    public void Add(PrayerMonth month)
    {
        var ids = month.Days.Select(d => d.Id).ToHashSet();
        foreach (var m in Months) m.Days.RemoveAll(d => ids.Contains(d.Id));
        Months.RemoveAll(m => m.Days.Count == 0);
        Months.Add(month);
        Months = Months.OrderBy(m => m.Days.FirstOrDefault()?.Id ?? "", StringComparer.Ordinal).ToList();
        Save();
    }

    public void Remove(PrayerMonth month)
    {
        Months.RemoveAll(m => m.Id == month.Id);
        Save();
    }

    /// <summary>All prayer instants from the imported sheets, sorted.</summary>
    public List<PrayerOccurrence> Occurrences(bool includeSunrise = false)
    {
        var list = new List<PrayerOccurrence>();
        foreach (var m in Months)
            foreach (var d in m.Days)
                foreach (var p in PrayerNames.All)
                {
                    if (!includeSunrise && !p.IsPrayer()) continue;
                    var at = m.DateOf(p, d);
                    if (at != null) list.Add(new PrayerOccurrence(p, at.Value, m.City));
                }
        return list.OrderBy(o => o.Date).ToList();
    }

    public PrayerOccurrence? Next(DateTime? now = null)
    {
        var n = now ?? DateTime.Now;
        foreach (var o in Occurrences()) if (o.Date > n) return o;
        return null;
    }

    /// <summary>Automatic refresh state (not saved): drives the red «times run out soon» banner.</summary>
    public bool Refreshing { get; set; }
    public bool RefreshFailed { get; set; }
    public string? RefreshError { get; set; }

    /// <summary>True when an imported month has this day.</summary>
    public bool Covers(DateTime? date = null)
    {
        var id = (date ?? DateTime.Now).ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture);
        return Months.Any(m => m.Days.Any(d => d.Id == id));
    }

    /// <summary>Red banner: no times for today, or they end within 3 days and can't be refreshed automatically.</summary>
    public PrayerAlert? Alert(bool automatic, DateTime? nowOpt = null)
    {
        var now = nowOpt ?? DateTime.Now;
        if (!Covers(now)) return PrayerAlert.Missing;
        if (DaysCovered(now) <= 3 && (RefreshFailed || !automatic)) return PrayerAlert.EndingSoon;
        return null;
    }

    /// <summary>Days left before the imported times run out (to remind the user to import next month).</summary>
    public int DaysCovered(DateTime? now = null)
    {
        var occ = Occurrences();
        if (occ.Count == 0) return 0;
        return Math.Max(0, (int)(occ[^1].Date - (now ?? DateTime.Now)).TotalDays);
    }

    // MARK: JSON (Swift Codable layout: times is ["fajr", {"hour":6,"minute":38}, "sunrise", {...}, …])

    public static string Encode(List<PrayerMonth> months)
    {
        var arr = new JsonArray();
        foreach (var m in months)
        {
            var days = new JsonArray();
            foreach (var d in m.Days)
            {
                var times = new JsonArray();
                foreach (var p in PrayerNames.All)
                {
                    if (!d.Times.TryGetValue(p, out var t)) continue;
                    times.Add(p.Raw());
                    times.Add(new JsonObject { ["hour"] = t.Hour, ["minute"] = t.Minute });
                }
                days.Add(new JsonObject
                {
                    ["date"] = new JsonObject { ["year"] = d.Year, ["month"] = d.Month, ["day"] = d.Day },
                    ["times"] = times,
                });
            }
            arr.Add(new JsonObject
            {
                ["city"] = m.City, ["source"] = m.Source, ["timeZoneID"] = m.TimeZoneId,
                ["days"] = days, ["importedAt"] = AppleJson.ToReference(m.ImportedAt),
            });
        }
        using var ms = new MemoryStream();
        using (var w = new Utf8JsonWriter(ms, new JsonWriterOptions { Indented = true, Encoder = System.Text.Encodings.Web.JavaScriptEncoder.UnsafeRelaxedJsonEscaping }))
            arr.WriteTo(w);
        return System.Text.Encoding.UTF8.GetString(ms.ToArray());
    }

    public static List<PrayerMonth> Decode(string json)
    {
        var list = new List<PrayerMonth>();
        if (JsonNode.Parse(json) is not JsonArray arr) return list;
        foreach (var node in arr)
        {
            if (node is not JsonObject o) continue;
            var m = new PrayerMonth
            {
                City = (string?)o["city"] ?? "",
                Source = (string?)o["source"] ?? "",
                TimeZoneId = (string?)o["timeZoneID"] ?? "",
                ImportedAt = o["importedAt"] is JsonValue iv && iv.TryGetValue<double>(out var s) ? AppleJson.FromReference(s) : DateTime.Now,
            };
            if (o["days"] is JsonArray days)
                foreach (var dn in days)
                {
                    if (dn is not JsonObject dobj || dobj["date"] is not JsonObject date) continue;
                    var day = new PrayerDay { Year = (int?)date["year"] ?? 0, Month = (int?)date["month"] ?? 0, Day = (int?)date["day"] ?? 0 };
                    if (dobj["times"] is JsonArray ta)
                        for (int i = 0; i + 1 < ta.Count; i += 2)
                        {
                            var p = PrayerNames.FromRaw((string?)ta[i] ?? "");
                            if (p != null && ta[i + 1] is JsonObject t)
                                day.Times[p.Value] = new ClockTime((int?)t["hour"] ?? 0, (int?)t["minute"] ?? 0);
                        }
                    else if (dobj["times"] is JsonObject tobj)   // keyed form, in case a newer Swift writes it that way
                        foreach (var kv in tobj)
                        {
                            var p = PrayerNames.FromRaw(kv.Key);
                            if (p != null && kv.Value is JsonObject t)
                                day.Times[p.Value] = new ClockTime((int?)t["hour"] ?? 0, (int?)t["minute"] ?? 0);
                        }
                    m.Days.Add(day);
                }
            list.Add(m);
        }
        return list;
    }
}
