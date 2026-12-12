using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading.Tasks;

namespace Waqti.Core.Prayer;

public enum PrayerSourceKind { Yabiladi, Aladhan, Muis, Jakim, Manual }

/// <summary>Where the prayer times come from (the Mac's PrayerSource). Saved in settings.json in the Swift Codable shape:
/// {"yabiladi":{"link":…}}, {"aladhan":{"city":…,"country":…,"method":…,"school":…}}, {"muis":{}}, {"jakim":{"zone":…}},
/// {"manual":{}}. Research and the reason for each country: docs/prayer-sources.md.</summary>
public sealed record PrayerSource(PrayerSourceKind Kind, string Link = "", string City = "", string Country = "", int Method = 3, int School = 0, string Zone = "")
{
    public static PrayerSource Yabiladi(string link) => new(PrayerSourceKind.Yabiladi, Link: link.Trim());
    public static PrayerSource Aladhan(string city, string country, int method, int school) => new(PrayerSourceKind.Aladhan, City: city.Trim(), Country: country, Method: method, School: school);
    public static readonly PrayerSource Muis = new(PrayerSourceKind.Muis);
    public static PrayerSource Jakim(string zone) => new(PrayerSourceKind.Jakim, Zone: zone);
    public static readonly PrayerSource Manual = new(PrayerSourceKind.Manual);

    public bool IsAutomatic => Kind != PrayerSourceKind.Manual;

    public string? CountryCode => Kind switch
    {
        PrayerSourceKind.Yabiladi => "MA",
        PrayerSourceKind.Aladhan => Country,
        PrayerSourceKind.Muis => "SG",
        PrayerSourceKind.Jakim => "MY",
        _ => null,
    };

    /// <summary>Shown under the setup and in the prayer screen header.</summary>
    public string Label => Kind switch
    {
        PrayerSourceKind.Yabiladi => L.T("المصدر: وزارة الأوقاف المغربية عبر yabiladi"),
        PrayerSourceKind.Muis => L.T("المصدر: المجلس الإسلامي في سنغافورة (MUIS) عبر data.gov.sg"),
        PrayerSourceKind.Jakim => L.T("المصدر: الجدول الرسمي لدائرة التنمية الإسلامية الماليزية (JAKIM) · المنطقة %@", Zone),
        PrayerSourceKind.Aladhan when !PrayerOfficial.IsSupported(Country) => L.T("المصدر: حساب تقريبي مؤقت من Aladhan، وليس جدول الوزارة"),
        PrayerSourceKind.Aladhan => L.T("المصدر: Aladhan · طريقة الحساب: %@", PrayerMethods.Name(Method)),
        _ => L.T("المصدر: ملف CSV مستورد يدويًا"),
    };

    public JsonObject ToJson() => Kind switch
    {
        PrayerSourceKind.Yabiladi => new JsonObject { ["yabiladi"] = new JsonObject { ["link"] = Link } },
        PrayerSourceKind.Aladhan => new JsonObject { ["aladhan"] = new JsonObject { ["city"] = City, ["country"] = Country, ["method"] = Method, ["school"] = School } },
        PrayerSourceKind.Muis => new JsonObject { ["muis"] = new JsonObject() },
        PrayerSourceKind.Jakim => new JsonObject { ["jakim"] = new JsonObject { ["zone"] = Zone } },
        _ => new JsonObject { ["manual"] = new JsonObject() },
    };

    public static PrayerSource? FromJson(JsonObject? o)
    {
        if (o == null || o.Count != 1) return null;
        try
        {
            var (key, value) = o.First();
            var v = value as JsonObject ?? new JsonObject();
            string S(string k) => v[k] is JsonValue x && x.TryGetValue<string>(out var s) ? s : "";
            int I(string k, int d) => v[k] is JsonValue x && x.TryGetValue<int>(out var n) ? n : d;
            return key switch
            {
                "yabiladi" => Yabiladi(S("link")),
                "aladhan" => Aladhan(S("city"), S("country"), I("method", 3), I("school", 0)),
                "muis" => Muis,
                "jakim" => Jakim(S("zone").Length > 0 ? S("zone") : JakimZones.DefaultZone),
                "manual" => Manual,
                _ => null,
            };
        }
        catch { return null; }
    }
}

/// <summary>Countries whose ministry timetable is read automatically (docs/prayer-sources.md). Every other country
/// gets the guided monthly file (search → AI → upload).</summary>
public static class PrayerOfficial
{
    public static readonly HashSet<string> Supported = new() { "MA", "SG", "MY" };
    public static bool IsSupported(string? country) => country != null && Supported.Contains(country);
}

/// <summary>JAKIM prayer zones (from e-solat.gov.my). Place names stay as JAKIM writes them.</summary>
public static class JakimZones
{
    public static readonly (string code, string places)[] All =
    {
        ("JHR01", "Pulau Aur, Pulau Pemanggil"), ("JHR02", "Johor Bahru, Kota Tinggi, Mersing, Kulai"),
        ("JHR03", "Kluang, Pontian"), ("JHR04", "Batu Pahat, Muar, Segamat, Gemas Johor, Tangkak"),
        ("KDH01", "Kota Setar, Kubang Pasu, Pokok Sena"), ("KDH02", "Kuala Muda, Yan, Pendang"),
        ("KDH03", "Padang Terap, Sik"), ("KDH04", "Baling"), ("KDH05", "Bandar Baharu, Kulim"),
        ("KDH06", "Langkawi"), ("KDH07", "Puncak Gunung Jerai"),
        ("KTN01", "Kota Bharu, Bachok, Machang, Pasir Mas, Pasir Puteh, Tanah Merah, Tumpat, Kuala Krai, Mukim Chiku"),
        ("KTN02", "Gua Musang, Jeli, Lojing"), ("MLK01", "Melaka"),
        ("NGS01", "Tampin, Jempol"), ("NGS02", "Jelebu, Kuala Pilah, Rembau"), ("NGS03", "Port Dickson, Seremban"),
        ("PHG01", "Pulau Tioman"), ("PHG02", "Kuantan, Pekan, Muadzam Shah"),
        ("PHG03", "Jerantut, Temerloh, Maran, Bera, Chenor, Jengka"), ("PHG04", "Bentong, Lipis, Raub"),
        ("PHG05", "Genting Sempah, Janda Baik, Bukit Tinggi"), ("PHG06", "Cameron Highlands, Genting Highlands, Bukit Fraser"),
        ("PHG07", "Rompin, Endau, Pontian (Pahang)"), ("PLS01", "Kangar, Padang Besar, Arau"), ("PNG01", "Pulau Pinang"),
        ("PRK01", "Tapah, Slim River, Tanjung Malim"), ("PRK02", "Ipoh, Kuala Kangsar, Sg. Siput, Batu Gajah, Kampar"),
        ("PRK03", "Lenggong, Pengkalan Hulu, Grik"), ("PRK04", "Temengor, Belum"),
        ("PRK05", "Teluk Intan, Kg Gajah, Bagan Datuk, Seri Iskandar, Beruas, Parit, Lumut, Sitiawan, Pulau Pangkor"),
        ("PRK06", "Taiping, Selama, Bagan Serai, Parit Buntar"), ("PRK07", "Bukit Larut"),
        ("SBH01", "Sandakan (Timur), Bukit Garam, Semawang, Temanggong, Tambisan, Sukau"),
        ("SBH02", "Beluran, Telupid, Pinangah, Terusan, Kuamut, Sandakan (Barat)"),
        ("SBH03", "Lahad Datu, Silabukan, Kunak, Sahabat, Semporna, Tungku, Tawau (Timur)"),
        ("SBH04", "Tawau, Balong, Merotai, Kalabakan, Tawau (Barat)"), ("SBH05", "Kudat, Kota Marudu, Pitas, Pulau Banggi"),
        ("SBH06", "Gunung Kinabalu"), ("SBH07", "Kota Kinabalu, Ranau, Kota Belud, Tuaran, Penampang, Papar, Putatan"),
        ("SBH08", "Keningau, Pensiangan, Tambunan, Nabawan"),
        ("SBH09", "Beaufort, Kuala Penyu, Sipitang, Tenom, Long Pasia, Membakut, Weston"),
        ("SGR01", "Shah Alam, Petaling, Gombak, Sepang, Hulu Langat, Hulu Selangor"), ("SGR02", "Kuala Selangor, Sabak Bernam"),
        ("SGR03", "Klang, Kuala Langat"), ("SWK01", "Limbang, Lawas, Sundar, Trusan"), ("SWK02", "Miri, Niah, Bekenu, Sibuti, Marudi"),
        ("SWK03", "Bintulu, Pandan, Belaga, Suai, Tatau, Sebauh"),
        ("SWK04", "Sibu, Mukah, Dalat, Song, Igan, Oya, Balingian, Kanowit, Kapit"),
        ("SWK05", "Sarikei, Matu, Julau, Rajang, Daro, Bintangor, Belawai"),
        ("SWK06", "Sri Aman, Lubok Antu, Roban, Debak, Kabong, Lingga, Engkelili, Betong, Spaoh, Pusa, Saratok"),
        ("SWK07", "Serian, Simunjan, Samarahan, Sebuyau, Meludam"), ("SWK08", "Kuching, Bau, Lundu, Sematan"),
        ("SWK09", "Kampung Patarikan"), ("TRG01", "Kuala Terengganu, Marang, Kuala Nerus"), ("TRG02", "Besut, Setiu"),
        ("TRG03", "Hulu Terengganu"), ("TRG04", "Dungun, Kemaman"), ("WLY01", "Kuala Lumpur, Putrajaya"), ("WLY02", "Labuan"),
    };
    public const string DefaultZone = "WLY01";
    public static string Places(string code) => All.FirstOrDefault(z => z.code == code).places ?? code;
}

/// <summary>Every country/region (ISO 3166-1 alpha-2), with names in the interface language.</summary>
public static class PrayerCountries
{
    public static readonly string[] Codes = (
        "AD AE AF AG AI AL AM AO AQ AR AS AT AU AW AX AZ BA BB BD BE BF BG BH BI BJ BL BM BN BO BQ BR BS BT BV BW BY BZ " +
        "CA CC CD CF CG CH CI CK CL CM CN CO CR CU CV CW CX CY CZ DE DJ DK DM DO DZ EC EE EG EH ER ES ET FI FJ FK FM FO FR " +
        "GA GB GD GE GF GG GH GI GL GM GN GP GQ GR GS GT GU GW GY HK HM HN HR HT HU ID IE IL IM IN IO IQ IR IS IT JE JM JO JP " +
        "KE KG KH KI KM KN KP KR KW KY KZ LA LB LC LI LK LR LS LT LU LV LY MA MC MD ME MF MG MH MK ML MM MN MO MP MQ MR MS MT " +
        "MU MV MW MX MY MZ NA NC NE NF NG NI NL NO NP NR NU NZ OM PA PE PF PG PH PK PL PM PN PR PS PT PW PY QA RE RO RS RU RW " +
        "SA SB SC SD SE SG SH SI SJ SK SL SM SN SO SR SS ST SV SX SY SZ TC TD TF TG TH TJ TK TL TM TN TO TR TT TV TW TZ UA UG " +
        "UM US UY UZ VA VC VE VG VI VN VU WF WS XK YE YT ZA ZM ZW").Split(' ');

    /// <summary>The country's name in the interface language (falls back to English, then the code).</summary>
    public static string Name(string code)
    {
        var saved = CultureInfo.CurrentUICulture;
        try
        {
            CultureInfo.CurrentUICulture = L.Culture;
            var r = new RegionInfo(code);
            var n = r.DisplayName;
            return string.IsNullOrWhiteSpace(n) ? code : n;
        }
        catch { return code; }
        finally { CultureInfo.CurrentUICulture = saved; }
    }

    public static string EnglishName(string code)
    {
        try { return new RegionInfo(code).EnglishName; } catch { return code; }
    }

    public static List<string> Sorted()
    {
        var cmp = StringComparer.Create(L.Culture, true);
        return Codes.OrderBy(Name, cmp).ToList();
    }

    /// <summary>Search in the interface language, in English and by code.</summary>
    public static bool Matches(string code, string query)
    {
        var q = query.Trim();
        if (q.Length == 0) return true;
        var ci = CultureInfo.InvariantCulture.CompareInfo;
        const CompareOptions o = CompareOptions.IgnoreCase | CompareOptions.IgnoreNonSpace;
        return ci.IndexOf(Name(code), q, o) >= 0 || ci.IndexOf(EnglishName(code), q, o) >= 0 || string.Equals(code, q, StringComparison.OrdinalIgnoreCase);
    }

    /// <summary>The PC's region, else Morocco (the Mac's default, the app's first users).</summary>
    public static string RegionDefault
    {
        get
        {
            try { var r = RegionInfo.CurrentRegion.TwoLetterISORegionName.ToUpperInvariant(); if (Codes.Contains(r)) return r; } catch { }
            return "MA";
        }
    }
}

/// <summary>Aladhan calculation methods (ids from https://api.aladhan.com/v1/methods).</summary>
public static class PrayerMethods
{
    public static readonly int[] All = { 3, 2, 1, 4, 5, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17, 18, 19, 20, 21, 22, 23, 0 };

    /// <summary>The method the country's own ministry uses (or the closest one Aladhan has).</summary>
    public static int Official(string country) => country switch
    {
        "MA" => 21, "DZ" => 19, "TN" => 18, "SA" or "YE" => 4,
        "EG" or "SD" or "LY" or "SY" or "LB" or "IQ" or "PS" => 5,
        "AE" => 16, "KW" => 9, "QA" => 10, "BH" or "OM" => 8, "JO" => 23, "TR" => 13,
        "MY" or "BN" => 17, "ID" => 20, "SG" => 11, "FR" => 12, "RU" => 14, "PT" => 22, "IR" => 7,
        "PK" or "IN" or "BD" or "AF" => 1, "US" or "CA" => 2, _ => 3,
    };

    /// <summary>Asr: 1 = Hanafi (later Asr), official in South Asia; 0 = the standard.</summary>
    public static int School(string country) => country is "PK" or "IN" or "BD" or "AF" ? 1 : 0;

    public static string Name(int id) => id switch
    {
        0 => L.T("الشيعة الإثنا عشرية (قم)"),
        1 => L.T("جامعة العلوم الإسلامية، كراتشي"),
        2 => L.T("الجمعية الإسلامية لأمريكا الشمالية (ISNA)"),
        3 => L.T("رابطة العالم الإسلامي"),
        4 => L.T("أم القرى، مكة المكرمة"),
        5 => L.T("الهيئة المصرية العامة للمساحة"),
        7 => L.T("معهد الجيوفيزياء، جامعة طهران"),
        8 => L.T("منطقة الخليج"),
        9 => L.T("الكويت"),
        10 => L.T("قطر"),
        11 => L.T("المجلس الإسلامي في سنغافورة (MUIS)"),
        12 => L.T("اتحاد المنظمات الإسلامية في فرنسا (UOIF)"),
        13 => L.T("رئاسة الشؤون الدينية التركية (Diyanet)"),
        14 => L.T("الإدارة الدينية لمسلمي روسيا"),
        15 => L.T("لجنة رؤية الهلال (Moonsighting)"),
        16 => L.T("دبي (الإمارات)"),
        17 => L.T("دائرة التنمية الإسلامية الماليزية (JAKIM)"),
        18 => L.T("تونس"),
        19 => L.T("الجزائر"),
        20 => L.T("وزارة الشؤون الدينية الإندونيسية (Kemenag)"),
        21 => L.T("وزارة الأوقاف المغربية"),
        22 => L.T("الجالية الإسلامية في لشبونة"),
        23 => L.T("وزارة الأوقاف الأردنية"),
        _ => id.ToString(CultureInfo.InvariantCulture),
    };
}

public sealed class PrayerFetchException : Exception
{
    public PrayerFetchException(string message) : base(message) { }
    public static PrayerFetchException CityNotFound() => new(L.T("لم أجد هذه المدينة. اكتب اسمها كما يُكتب في بلدك أو بالإنجليزية."));
    public static PrayerFetchException NoDays() => new(L.T("لم يُرجع المصدر أي يوم."));
}

/// <summary>Fetching and parsing the official sources (the Mac's PrayerFetch). Parsers are pure and tested.</summary>
public static class PrayerFetch
{
    private static readonly HttpClient Http = CreateClient();
    private static HttpClient CreateClient()
    {
        var c = new HttpClient { Timeout = TimeSpan.FromSeconds(30) };
        c.DefaultRequestHeaders.UserAgent.ParseAdd("Waqti (Windows)");
        return c;
    }

    /// <summary>The current month and the next one (as far as the source has them).</summary>
    public static async Task<List<PrayerMonth>> MonthsAsync(PrayerSource source, DateTime? nowOpt = null)
    {
        var now = nowOpt ?? DateTime.Now;
        switch (source.Kind)
        {
            case PrayerSourceKind.Yabiladi:
                if (!YabiladiImport.IsSupported(source.Link)) throw PrayerFetchException.CityNotFound();
                return new List<PrayerMonth> { await YabiladiImport.FetchAsync(source.Link).ConfigureAwait(false) };
            case PrayerSourceKind.Aladhan:
            {
                var result = new List<PrayerMonth>();
                var months = MonthsAhead(now);
                for (int i = 0; i < months.Count; i++)
                {
                    try
                    {
                        var data = await Http.GetStringAsync(AladhanUrl(source.City, source.Country, source.Method, source.School, months[i].year, months[i].month)).ConfigureAwait(false);
                        result.Add(ParseAladhan(data, source.City, source.Method, now));
                    }
                    catch when (i > 0) { }   // the next month is a bonus
                }
                return result;
            }
            case PrayerSourceKind.Muis:
            {
                var data = await Http.GetStringAsync(MuisUrl).ConfigureAwait(false);
                var result = ParseMuis(data, now);
                // A new year's timetable is published late: fill the missing month with Aladhan's MUIS method.
                var have = result.Select(m => m.Days.FirstOrDefault()).Where(d => d != null).Select(d => $"{d!.Year}-{d.Month}").ToHashSet();
                foreach (var ym in MonthsAhead(now).Where(ym => !have.Contains($"{ym.year}-{ym.month}")))
                {
                    try
                    {
                        var d = await Http.GetStringAsync(AladhanUrl("Singapore", "SG", 11, 0, ym.year, ym.month)).ConfigureAwait(false);
                        result.Add(ParseAladhan(d, L.T("سنغافورة"), 11, now));
                    }
                    catch { }
                }
                if (result.Count == 0) throw PrayerFetchException.NoDays();
                return result;
            }
            case PrayerSourceKind.Jakim:
            {
                using var req = new HttpRequestMessage(HttpMethod.Post, JakimUrl(source.Zone))
                {
                    Content = new StringContent(JakimRange(now), Encoding.UTF8, "application/x-www-form-urlencoded"),
                };
                using var resp = await Http.SendAsync(req).ConfigureAwait(false);
                var data = await resp.Content.ReadAsStringAsync().ConfigureAwait(false);
                var result = ParseJakim(data, source.Zone, now);
                if (result.Count == 0) throw PrayerFetchException.NoDays();
                return result;
            }
            default:
                return new List<PrayerMonth>();
        }
    }

    public static List<(int year, int month)> MonthsAhead(DateTime now)
    {
        var next = now.AddMonths(1);
        return new() { (now.Year, now.Month), (next.Year, next.Month) };
    }

    public static string JakimUrl(string zone) =>
        "https://www.e-solat.gov.my/index.php?r=esolatApi/takwimsolat&period=duration&zone=" + Uri.EscapeDataString(zone);

    public static string JakimRange(DateTime now)
    {
        var m = MonthsAhead(now);
        int last = DateTime.DaysInMonth(m[1].year, m[1].month);
        return string.Format(CultureInfo.InvariantCulture, "datestart={0:0000}-{1:00}-01&dateend={2:0000}-{3:00}-{4:00}", m[0].year, m[0].month, m[1].year, m[1].month, last);
    }

    public static string AladhanUrl(string city, string country, int method, int school, int year, int month) =>
        $"https://api.aladhan.com/v1/calendarByCity/{year}/{month}?city={Uri.EscapeDataString(city)}&country={Uri.EscapeDataString(country)}" +
        $"&method={method}&school={school}&iso8601=true";

    /// <summary>MUIS consolidated timetable (official, Open Data Licence). Newest days first.</summary>
    public const string MuisUrl = "https://data.gov.sg/api/action/datastore_search?resource_id=d_a6a206cba471fe04b62dd886ef5eaf22&limit=120&sort=Date%20desc";

    private static TimeZoneInfo? Zone(string id)
    {
        try { return TimeZoneInfo.FindSystemTimeZoneById(id); } catch { return null; }
    }

    /// <summary>Aladhan calendarByCity JSON → one month. Times are read as exact instants (iso8601=true) and written
    /// as wall-clock times in the city's time zone, so a wrong offset on the server side doesn't shift them.</summary>
    public static PrayerMonth ParseAladhan(string json, string city, int method, DateTime? nowOpt = null)
    {
        JsonNode? root;
        try { root = JsonNode.Parse(json); } catch { throw PrayerFetchException.NoDays(); }
        if (root?["data"] is JsonValue msgNode && msgNode.TryGetValue<string>(out var msg))
            throw msg.Contains("geocode", StringComparison.OrdinalIgnoreCase) ? PrayerFetchException.CityNotFound() : new PrayerFetchException(msg);
        if (root?["data"] is not JsonArray items || items.Count == 0) throw PrayerFetchException.NoDays();
        var tzId = (string?)items[0]?["meta"]?["timezone"] ?? TimeZoneInfo.Local.Id;
        var tz = Zone(tzId);
        var keys = new (string key, PrayerName p)[] { ("Fajr", PrayerName.Fajr), ("Sunrise", PrayerName.Sunrise), ("Dhuhr", PrayerName.Dhuhr), ("Asr", PrayerName.Asr), ("Maghrib", PrayerName.Maghrib), ("Isha", PrayerName.Isha) };
        var days = new List<PrayerDay>();
        foreach (var item in items)
        {
            if (item?["timings"] is not JsonObject timings || (string?)item["date"]?["gregorian"]?["date"] is not string greg) continue;
            var dmy = greg.Split('-').Select(x => int.TryParse(x, NumberStyles.None, CultureInfo.InvariantCulture, out var n) ? n : -1).ToArray();
            if (dmy.Length != 3 || dmy.Any(n => n < 0)) continue;
            var day = new PrayerDay { Year = dmy[2], Month = dmy[1], Day = dmy[0] };
            foreach (var (key, p) in keys)
            {
                if ((string?)timings[key] is not string raw) continue;
                if (DateTimeOffset.TryParse(raw, CultureInfo.InvariantCulture, DateTimeStyles.None, out var instant) && raw.Contains('T'))
                {
                    var wall = tz != null ? TimeZoneInfo.ConvertTime(instant, tz) : instant;
                    day.Times[p] = new ClockTime(wall.Hour, wall.Minute);
                }
                else if (ClockTime.Parse(raw.Length >= 5 ? raw[..5] : raw) is ClockTime t) day.Times[p] = t;
            }
            if (day.Times.Count == keys.Length) days.Add(day);
        }
        if (days.Count == 0) throw PrayerFetchException.NoDays();
        return new PrayerMonth
        {
            City = city, Source = $"Aladhan (method {method})", TimeZoneId = tz?.Id ?? tzId,
            Days = days.OrderBy(d => d.Id, StringComparer.Ordinal).ToList(), ImportedAt = nowOpt ?? DateTime.Now,
        };
    }

    /// <summary>data.gov.sg datastore JSON → the current and next month.</summary>
    public static List<PrayerMonth> ParseMuis(string json, DateTime? nowOpt = null)
    {
        var now = nowOpt ?? DateTime.Now;
        JsonNode? root;
        try { root = JsonNode.Parse(json); } catch { throw PrayerFetchException.NoDays(); }
        if (root?["result"]?["records"] is not JsonArray records) throw PrayerFetchException.NoDays();
        var wanted = MonthsAhead(now).Select(m => $"{m.year}-{m.month}").ToHashSet();
        var cols = new (string key, PrayerName p)[] { ("Subuh", PrayerName.Fajr), ("Syuruk", PrayerName.Sunrise), ("Zohor", PrayerName.Dhuhr), ("Asar", PrayerName.Asr), ("Maghrib", PrayerName.Maghrib), ("Isyak", PrayerName.Isha) };
        var byMonth = new Dictionary<string, List<PrayerDay>>();
        foreach (var r in records)
        {
            if ((string?)r?["Date"] is not string date) continue;
            var ymd = date.Split('-').Select(x => int.TryParse(x, NumberStyles.None, CultureInfo.InvariantCulture, out var n) ? n : -1).ToArray();
            if (ymd.Length != 3 || ymd.Any(n => n < 0) || !wanted.Contains($"{ymd[0]}-{ymd[1]}")) continue;
            var day = new PrayerDay { Year = ymd[0], Month = ymd[1], Day = ymd[2] };
            foreach (var (k, p) in cols) if ((string?)r[k] is string s && ClockTime.Parse(s) is ClockTime t) day.Times[p] = t;
            if (day.Times.Count != cols.Length) continue;
            var key = $"{ymd[0]}-{ymd[1]}";
            if (!byMonth.TryGetValue(key, out var list)) byMonth[key] = list = new();
            list.Add(day);
        }
        return byMonth.Values.Select(days => new PrayerMonth
        {
            City = L.T("سنغافورة"), Source = "MUIS (data.gov.sg)", TimeZoneId = "Asia/Singapore",
            Days = days.OrderBy(d => d.Id, StringComparer.Ordinal).ToList(), ImportedAt = now,
        }).OrderBy(m => m.Days.FirstOrDefault()?.Id ?? "", StringComparer.Ordinal).ToList();
    }

    private static readonly Dictionary<string, int> MalayMonths = new()
    {
        ["jan"] = 1, ["feb"] = 2, ["mac"] = 3, ["mar"] = 3, ["apr"] = 4, ["mei"] = 5, ["may"] = 5, ["jun"] = 6, ["jul"] = 7,
        ["ogo"] = 8, ["aug"] = 8, ["sep"] = 9, ["okt"] = 10, ["oct"] = 10, ["nov"] = 11, ["dis"] = 12, ["dec"] = 12,
    };

    /// <summary>e-solat JSON (prayerTime[], dates like 01-Dis-2026, Malay month names) → one month per month.</summary>
    public static List<PrayerMonth> ParseJakim(string json, string zone, DateTime? nowOpt = null)
    {
        var now = nowOpt ?? DateTime.Now;
        JsonNode? root;
        try { root = JsonNode.Parse(json); } catch { throw PrayerFetchException.NoDays(); }
        if (root?["prayerTime"] is not JsonArray items) throw new PrayerFetchException(L.T("لم يُرجع موقع JAKIM مواقيت لهذه المنطقة."));
        var cols = new (string key, PrayerName p)[] { ("fajr", PrayerName.Fajr), ("syuruk", PrayerName.Sunrise), ("dhuhr", PrayerName.Dhuhr), ("asr", PrayerName.Asr), ("maghrib", PrayerName.Maghrib), ("isha", PrayerName.Isha) };
        var byMonth = new Dictionary<string, List<PrayerDay>>();
        foreach (var item in items)
        {
            if ((string?)item?["date"] is not string raw) continue;
            var parts = raw.Split('-');
            if (parts.Length != 3 || !int.TryParse(parts[0], out var d) || !int.TryParse(parts[2], out var y)) continue;
            var mk = parts[1].Length >= 3 ? parts[1][..3].ToLowerInvariant() : parts[1].ToLowerInvariant();
            if (!MalayMonths.TryGetValue(mk, out var m)) continue;
            var day = new PrayerDay { Year = y, Month = m, Day = d };
            foreach (var (k, p) in cols)
                if ((string?)item[k] is string s && ClockTime.Parse(s.Length >= 5 ? s[..5] : s) is ClockTime t) day.Times[p] = t;
            if (day.Times.Count != cols.Length) continue;
            var key = $"{y}-{m}";
            if (!byMonth.TryGetValue(key, out var list)) byMonth[key] = list = new();
            list.Add(day);
        }
        var city = JakimZones.Places(zone).Split(',')[0].Trim();
        return byMonth.Values.Select(days => new PrayerMonth
        {
            City = city, Source = $"JAKIM e-solat ({zone})", TimeZoneId = "Asia/Kuala_Lumpur",
            Days = days.OrderBy(x => x.Id, StringComparer.Ordinal).ToList(), ImportedAt = now,
        }).OrderBy(x => x.Days.FirstOrDefault()?.Id ?? "", StringComparer.Ordinal).ToList();
    }
}

/// <summary>Keeps the times up to date without any button (at launch and every 3 hours). Pure decision here; the app
/// runs the fetch and applies the result on the UI thread.</summary>
public static class PrayerAutoRefresh
{
    /// <summary>Should the source be fetched now? At most once a day; yabiladi when fewer than 7 days are left or the
    /// month just changed; the others when fewer than 25 days are left or today is missing.</summary>
    public static bool Needed(PrayerSource? source, PrayerStore prayers, DateTime? lastFetch, bool force = false, DateTime? nowOpt = null)
    {
        if (source == null || !source.IsAutomatic) return false;
        if (force) return true;
        var now = nowOpt ?? DateTime.Now;
        var today = now.Date;
        if (lastFetch?.Date == today && prayers.Covers(now)) return false;
        return source.Kind == PrayerSourceKind.Yabiladi
            ? prayers.DaysCovered(now) < 7 || prayers.Next(now) == null || today.Day <= 2
            : prayers.DaysCovered(now) < 25 || !prayers.Covers(now);
    }
}

/// <summary>The guided monthly file for countries without an official source the app can read: 1. search the
/// ministry's monthly table, 2. turn it into the app's CSV with any AI, 3. upload it. Nothing here contacts a server:
/// the links only open in the browser.</summary>
public static class PrayerWizard
{
    public const string ClaudeUrl = "https://claude.ai/new";
    public const string ChatGptUrl = "https://chatgpt.com/";

    /// <summary>«مواقيت الصلاة الشهرية {city} {country} وزارة الأوقاف» in the interface language, extra spaces removed.</summary>
    public static string SearchQuery(string city, string countryName)
    {
        var q = L.T("مواقيت الصلاة الشهرية %@ %@ وزارة الأوقاف", city.Trim(), countryName);
        q = q.Replace("⁨", "").Replace("⁩", "");
        return string.Join(' ', q.Split(' ', StringSplitOptions.RemoveEmptyEntries));
    }

    /// <summary>A Google search for the query and nothing else.</summary>
    public static string SearchUrl(string query) => "https://www.google.com/search?q=" + Uri.EscapeDataString(query);

    /// <summary>What the user pastes into Claude, ChatGPT or any AI together with the official table
    /// (Arabic with an English line, and the exact format of docs/prayer-file-format.md).</summary>
    public static string AiPrompt(string city, string countryName, DateTime? month = null, string? timeZoneId = null)
    {
        var c = city.Trim();
        var cityLine = c.Length == 0 ? "اسم المدينة" : c;
        var place = c.Length == 0 ? countryName : $"{c}، {countryName}";
        var m = month ?? DateTime.Now;
        var ym = m.ToString("yyyy-MM", CultureInfo.InvariantCulture);
        var tz = timeZoneId ?? IanaLocalZone();
        return $"""
        اقرأ جدول مواقيت الصلاة الرسمي المرفق (صورة أو ملف PDF أو رابط) لـ{place}، وحوّله إلى ملف CSV بهذا الشكل بالضبط، دون أي كلام قبله أو بعده، ودون علامات ```.
        Read the attached official monthly prayer timetable (image, PDF or link) and reply with ONLY the CSV below, in exactly this format, with no other text and no code fences.

        # city: {cityLine}
        # month: {ym}
        # source: اسم الجهة الرسمية التي أصدرت الجدول
        # timezone: {tz}
        date,fajr,sunrise,dhuhr,asr,maghrib,isha
        {ym}-01,06:38,08:07,13:18,15:52,18:17,19:38

        القواعد:
        - سطر واحد لكل يوم من أيام الشهر في الجدول، بالترتيب، ابتداءً من سطر العناوين أعلاه.
        - التاريخ ميلادي بصيغة YYYY-MM-DD. إذا كان الجدول بالتاريخ الهجري فاكتب التاريخ الميلادي المقابل له.
        - الأوقات بنظام 24 ساعة HH:MM (العصر 15:52 وليس 3:52)، وبالأرقام 0-9 فقط.
        - sunrise هو عمود «الشروق». إذا لم يكن في الجدول عمود للشروق، فاحذف sunrise من سطر العناوين ومن كل سطر.
        - انقل الأوقات من الجدول حرفيًا، دون أي حساب أو تعديل أو تقريب.
        - السطر الأول في المثال للتوضيح فقط: استبدله بأوقات الجدول.
        - إذا لم تستطع قراءة الجدول بوضوح، فقل ذلك بدل أن تخمّن.
        """;
    }

    /// <summary>The PC's time zone as an IANA id (Windows ids are converted), like the Mac's TimeZone.current.identifier.</summary>
    public static string IanaLocalZone()
    {
        var id = TimeZoneInfo.Local.Id;
        if (id.Contains('/')) return id;
        try { if (TimeZoneInfo.TryConvertWindowsIdToIanaId(id, out var iana) && iana != null) return iana; } catch { }
        return id;
    }
}
