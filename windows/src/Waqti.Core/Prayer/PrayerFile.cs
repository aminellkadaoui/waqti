using System;
using System.Collections.Generic;
using System.Globalization;
using System.Linq;

namespace Waqti.Core.Prayer;

public sealed class PrayerParseException : Exception
{
    public PrayerParseException(string message) : base(message) { }
}

/// <summary>Reads the monthly prayer file (.csv). Format: docs/prayer-file-format.md
/// <code>
/// # city: الرباط
/// # source: وزارة الأوقاف والشؤون الإسلامية
/// # timezone: Africa/Casablanca
/// date,fajr,sunrise,dhuhr,asr,maghrib,isha
/// 2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38
/// </code></summary>
public static class PrayerFile
{
    public static PrayerParseException Empty() => new(L.T("الملف فارغ."));
    public static PrayerParseException MissingHeader() => new(L.T("لم أجد سطر العناوين: date,fajr,sunrise,dhuhr,asr,maghrib,isha"));
    public static PrayerParseException NoDays() => new(L.T("لا يحتوي الملف على أي يوم."));
    public static PrayerParseException BadLine(int n, string why) => new(L.T("السطر %lld: %@", n, why));

    public static readonly PrayerName[] Columns = PrayerNames.All;

    public static PrayerMonth Parse(string text, DateTime? now = null)
    {
        var lines = text.Replace("\r\n", "\n").Replace("\r", "\n").Replace("﻿", "")
            .Split('\n').Select(l => l.Trim()).ToList();
        if (!lines.Any(l => l.Length > 0)) throw Empty();

        var meta = new Dictionary<string, string>();
        List<string>? header = null;
        var days = new List<PrayerDay>();

        for (int i = 0; i < lines.Count; i++)
        {
            int n = i + 1;
            var line = lines[i];
            if (line.Length == 0) continue;
            if (line.StartsWith('#'))
            {
                var body = line[1..].Trim();
                int colon = body.IndexOf(':');
                if (colon >= 0) meta[body[..colon].Trim().ToLowerInvariant()] = body[(colon + 1)..].Trim();
                continue;
            }
            var cells = line.Split(',').Select(c => c.Trim()).ToList();
            if (header == null)
            {
                var lower = cells.Select(c => c.ToLowerInvariant()).ToList();
                if (lower.FirstOrDefault() != "date") throw MissingHeader();
                header = lower;
                continue;
            }
            if (cells.Count < header.Count)
                throw BadLine(n, L.T("فيه %lld خانات بدل %lld.", cells.Count, header.Count));
            var dateParts = ClockTime.WesternDigits(cells[0]).Split('-')
                .Select(p => int.TryParse(p, NumberStyles.None, CultureInfo.InvariantCulture, out var v) ? (int?)v : null)
                .Where(v => v != null).Select(v => v!.Value).ToList();
            if (dateParts.Count != 3) throw BadLine(n, L.T("يجب أن يكون التاريخ بصيغة YYYY-MM-DD."));
            var times = new Dictionary<PrayerName, ClockTime>();
            foreach (var p in Columns)
            {
                int idx = header.IndexOf(p.Raw());
                if (idx < 0) continue;
                var t = ClockTime.Parse(cells[idx]);
                if (t == null) throw BadLine(n, L.T("وقت %@ «%@» غير مكتوب بشكل صحيح (HH:MM).", p.LocalizedName(), cells[idx]));
                times[p] = t.Value;
            }
            var ordered = Columns.Where(times.ContainsKey).Select(p => times[p]).ToList();
            for (int k = 1; k < ordered.Count; k++)
                if (ordered[k].Minutes < ordered[k - 1].Minutes)
                    throw BadLine(n, L.T("الأوقات ليست مرتبة. تأكد أن العصر والمغرب والعشاء بنظام 24 ساعة (15:52 وليس 3:52)."));
            days.Add(new PrayerDay { Year = dateParts[0], Month = dateParts[1], Day = dateParts[2], Times = times });
        }
        if (header == null) throw MissingHeader();
        if (days.Count == 0) throw NoDays();

        string tz = TimeZoneInfo.Local.Id;
        if (meta.TryGetValue("timezone", out var tzName))
            try { TimeZoneInfo.FindSystemTimeZoneById(tzName); tz = tzName; } catch { }
        return new PrayerMonth
        {
            City = meta.TryGetValue("city", out var city) ? city : L.T("مدينتي"),
            Source = meta.TryGetValue("source", out var src) ? src : "",
            TimeZoneId = tz,
            Days = days.OrderBy(d => d.Id, StringComparer.Ordinal).ToList(),
            ImportedAt = now ?? DateTime.Now,
        };
    }

    /// <summary>Text the user pastes into Claude (or any assistant) together with the Habous sheet.</summary>
    public static string AssistantPrompt => L.T("حوّل جدول مواقيت الصلاة المرفق (من وزارة الأوقاف) إلى ملف CSV بهذا الشكل بالضبط، دون أي كلام آخر:\n\n# city: اسم المدينة\n# source: وزارة الأوقاف والشؤون الإسلامية\n# timezone: Africa/Casablanca\ndate,fajr,sunrise,dhuhr,asr,maghrib,isha\n2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38\n\nالقواعد:\n- سطر لكل يوم من الشهر، والتاريخ ميلادي بصيغة YYYY-MM-DD.\n- الأوقات بنظام 24 ساعة (العصر 15:52 وليس 3:52)، وبالأرقام 0-9.\n- انقل الأوقات من الجدول حرفيًا دون أي حساب أو تعديل.\n- الشروق = عمود «الشروق».");
}
