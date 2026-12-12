using System;
using System.Collections.Generic;
using System.Linq;
using System.Net.Http;
using System.Text.RegularExpressions;
using System.Threading.Tasks;

namespace Waqti.Core.Prayer;

/// <summary>Imports a month from a yabiladi.com prayer page (it publishes the Ministry of Habous times per city),
/// e.g. https://ar.yabiladi.com/prieres/details/…/city.html. The page is read on this PC; no server of ours.</summary>
public static class YabiladiImport
{
    public static bool IsSupported(string link)
    {
        if (!Uri.TryCreate(link.Trim(), UriKind.Absolute, out var u)) return false;
        return u.Host.EndsWith("yabiladi.com", StringComparison.OrdinalIgnoreCase) && u.AbsolutePath.Contains("/prieres/");
    }

    private static readonly HttpClient Http = CreateClient();
    private static HttpClient CreateClient()
    {
        var c = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd("Mozilla/5.0 (Windows NT 10.0; Win64; x64)");
        return c;
    }

    public static async Task<PrayerMonth> FetchAsync(string link)
    {
        var url = new Uri(link.Trim());
        var html = await Http.GetStringAsync(url).ConfigureAwait(false);
        var slug = System.IO.Path.GetFileNameWithoutExtension(url.AbsolutePath);
        var fallback = slug.Length > 0 ? char.ToUpperInvariant(slug[0]) + slug[1..] : slug;
        return Parse(html, CityName(html) ?? fallback);
    }

    private static readonly Regex RowRx = new("<tr[^>]*>(.*?)</tr>", RegexOptions.Singleline | RegexOptions.Compiled);
    private static readonly Regex CellRx = new("<t[dh][^>]*>(.*?)</t[dh]>", RegexOptions.Singleline | RegexOptions.Compiled);
    private static readonly Regex TagRx = new("<[^>]+>", RegexOptions.Compiled);
    private static readonly Regex DateRx = new("([0-9]{1,2})/([0-9]{1,2})", RegexOptions.Compiled);

    /// <summary>Rows "dd/mm" + five times (fajr, dhuhr, asr, maghrib, isha).</summary>
    public static PrayerMonth Parse(string html, string city, DateTime? today = null)
    {
        var now = today ?? DateTime.Now;
        int thisYear = now.Year, thisMonth = now.Month;
        var days = new Dictionary<string, PrayerDay>();
        foreach (Match row in RowRx.Matches(html))
        {
            var cells = CellRx.Matches(row.Groups[1].Value)
                .Select(m => TagRx.Replace(m.Groups[1].Value, " ").Trim()).ToList();
            if (cells.Count != 6) continue;
            var dm = DateRx.Match(cells[0]);
            if (!dm.Success) continue;
            int d = int.Parse(dm.Groups[1].Value), mo = int.Parse(dm.Groups[2].Value);
            var times = cells.Skip(1).Select(ClockTime.Parse).Where(t => t != null).Select(t => t!.Value).ToList();
            if (times.Count != 5) continue;
            // A December page showing January days → next year.
            int year = (thisMonth == 12 && mo == 1) ? thisYear + 1 : thisYear;
            var day = new PrayerDay
            {
                Year = year, Month = mo, Day = d,
                Times = new Dictionary<PrayerName, ClockTime>
                {
                    [PrayerName.Fajr] = times[0], [PrayerName.Dhuhr] = times[1], [PrayerName.Asr] = times[2],
                    [PrayerName.Maghrib] = times[3], [PrayerName.Isha] = times[4],
                },
            };
            days[day.Id] = day;
        }
        if (days.Count == 0) throw PrayerFile.NoDays();
        return new PrayerMonth
        {
            City = city,
            Source = "وزارة الأوقاف (عن yabiladi.com)",
            TimeZoneId = "Africa/Casablanca",
            Days = days.Values.OrderBy(x => x.Id, StringComparer.Ordinal).ToList(),
            ImportedAt = DateTime.Now,
        };
    }

    /// <summary>The page title holds the city name, e.g. "أوقات الصلاة حسب توقيت الرباط - المغرب".</summary>
    public static string? CityName(string html)
    {
        int a = html.IndexOf("<title>", StringComparison.Ordinal);
        if (a < 0) return null;
        int b = html.IndexOf("</title>", a + 7, StringComparison.Ordinal);
        if (b < 0) return null;
        var t = html[(a + 7)..b].Trim();
        foreach (var prefix in new[] { "أوقات الصلاة حسب توقيت ", "مواقيت الصلاة في ", "مواقيت الصلاة " })
        {
            if (!t.StartsWith(prefix, StringComparison.Ordinal)) continue;
            var rest = t[prefix.Length..];
            var cut = rest.IndexOfAny(new[] { '-', '|', '،', ',' });
            return (cut >= 0 ? rest[..cut] : rest).Trim();
        }
        return null;
    }
}
