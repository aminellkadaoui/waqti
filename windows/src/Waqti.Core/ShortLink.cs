using System;
using System.Linq;

namespace Waqti.Core;

/// <summary>A link short enough for a chip: no scheme or «www.», and anything long cut in the middle
/// («app.notion.com/p/02-d78…f2atab»), so the chip's ✕ always stays on screen (the Mac's shortLink).</summary>
public static class ShortLink
{
    public static string Of(string s, int max = 34)
    {
        var t = s.Trim();
        foreach (var p in new[] { "https://", "http://" })
            if (t.StartsWith(p, StringComparison.OrdinalIgnoreCase)) t = t[p.Length..];
        if (t.StartsWith("www.", StringComparison.OrdinalIgnoreCase)) t = t[4..];
        if (t.EndsWith('/')) t = t[..^1];
        if (t.Length <= max) return t;
        var host = t.Split('/')[0];
        if (host.Length >= max - 4) return host[..(max - 1)] + "…";
        var room = max - host.Length - 2;
        var rest = t[(host.Length + 1)..];
        var headLen = Math.Min(rest.Length, room / 2);
        var tailLen = Math.Min(rest.Length - headLen, room - room / 2);
        return host + "/" + rest[..headLen] + "…" + rest[^tailLen..];
    }

    /// <summary>A chip's label for an activity title: a title that is (or starts with) a link shows the short link.</summary>
    public static string Chip(string title, int max = 34)
    {
        var t = title.Trim();
        var i = t.IndexOf("://", StringComparison.Ordinal);
        if (i < 0 && t.StartsWith("www.", StringComparison.OrdinalIgnoreCase)) i = 0;
        if (i >= 0)
        {
            var start = t.LastIndexOf(' ', Math.Max(0, i - 1)) + 1;
            if (i == 0) start = 0;
            var url = t[start..].Split(' ')[0];
            return Of(url, max);
        }
        return t.Length > max + 8 ? t[..(max + 7)] + "…" : t;
    }
}
