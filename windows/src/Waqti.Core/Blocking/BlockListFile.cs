using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Encodings.Web;
using System.Text.Json;
using System.Text.Json.Serialization;

namespace Waqti.Core.Blocking;

/// <summary>A block list as a file (.json), to make one with any AI outside the app, or to export and share it.
/// Same format as the Mac (docs/block-list-format.md, Blocking/BlockListFile.swift).</summary>
public static class BlockListFile
{
    public const string FormatName = "waqti-block-list";

    public sealed class AppEntry
    {
        [JsonPropertyName("name")] public string Name { get; set; } = "";
        [JsonPropertyName("bundle_id"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public string? BundleId { get; set; }
    }

    public sealed class Contents
    {
        [JsonPropertyName("format")] public string? Format { get; set; } = FormatName;
        [JsonPropertyName("version")] public int? Version { get; set; } = 1;
        [JsonPropertyName("name")] public string? Name { get; set; }
        [JsonPropertyName("block")] public List<string>? Block { get; set; }
        [JsonPropertyName("allow")] public List<string>? Allow { get; set; }
        [JsonPropertyName("allow_from_outside")] public List<string>? AllowFromOutside { get; set; }
        [JsonPropertyName("hide_recommendations")] public List<string>? HideRecommendations { get; set; }
        [JsonPropertyName("keywords")] public List<string>? Keywords { get; set; }
        [JsonPropertyName("apps")] public List<AppEntry>? Apps { get; set; }
    }

    public sealed class Parsed
    {
        public BlockList List { get; set; } = new();
        public List<string> SkippedRules { get; } = new();
        public List<string> MissingApps { get; } = new();
    }

    public sealed class Failure : Exception
    {
        public Failure(string message) : base(message) { }
        public static Failure NotJson => new(L.T("الملف ليس JSON صالحًا. اطلب من الذكاء الاصطناعي أن يعطيك الملف فقط، دون أي كلام قبله أو بعده."));
        public static Failure WrongFormat => new(L.T("هذا ليس ملف قائمة حظر من وقتي: يجب أن يحتوي على \"format\": \"waqti-block-list\"."));
        public static Failure NoName => new(L.T("الملف بلا اسم: أضف \"name\" مثل \"الدراسة\"."));
        public static Failure Empty => new(L.T("القائمة فارغة: لا مواقع ولا قواعد ولا تطبيقات."));
    }

    private static readonly JsonSerializerOptions Read = new() { PropertyNameCaseInsensitive = false, ReadCommentHandling = JsonCommentHandling.Skip, AllowTrailingCommas = true };
    private static readonly JsonSerializerOptions Write = new()
    {
        WriteIndented = true, DefaultIgnoreCondition = JsonIgnoreCondition.WhenWritingNull, Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping,
    };

    /// <summary>Reads the file or a pasted reply. Code fences and text around the JSON are ignored.
    /// `findApp` turns a program name into its id ("discord.exe"), or null when it isn't installed.</summary>
    public static Parsed Parse(string text, Func<string, string?>? findApp = null)
    {
        int start = text.IndexOf('{'), end = text.LastIndexOf('}');
        if (start < 0 || end <= start) throw Failure.NotJson;
        Contents? c;
        try { c = JsonSerializer.Deserialize<Contents>(text.Substring(start, end - start + 1), Read); }
        catch { throw Failure.NotJson; }
        if (c == null) throw Failure.NotJson;
        if (c.Format != null && c.Format != FormatName) throw Failure.WrongFormat;
        var name = (c.Name ?? "").Trim();
        if (name.Length == 0) throw Failure.NoName;
        var p = new Parsed { List = BlockList.New(name) };
        List<string> Clean(IEnumerable<string>? list)
        {
            var r = new List<string>();
            foreach (var raw in list ?? Enumerable.Empty<string>())
            {
                if (Canonical(raw) is string s && WebRules.Parse(s) != null) { if (!r.Contains(s)) r.Add(s); }
                else p.SkippedRules.Add(raw);
            }
            return r;
        }
        if ((c.Block ?? new()).Any(b => b.Trim() == WebRules.Everything)) p.List.BlockAllWeb = true;
        p.List.Sites = Clean(c.Block?.Where(b => b.Trim() != WebRules.Everything));
        var words = new List<string>();
        foreach (var k in c.Keywords ?? new())
        {
            if (WebRules.Keyword(k) is string w) { if (!words.Contains(w)) words.Add(w); }
            else p.SkippedRules.Add(k);
        }
        p.List.Keywords = words.Count == 0 ? null : words;
        p.List.Exceptions = Clean(c.Allow);
        var outside = Clean(c.AllowFromOutside);
        var hide = Clean(c.HideRecommendations);
        p.List.AllowFromOutside = outside.Count == 0 ? null : outside;
        p.List.HideRecommendations = hide.Count == 0 ? null : hide;
        foreach (var a in c.Apps ?? new())
        {
            var n = (a.Name ?? "").Trim();
            var id = (a.BundleId ?? "").Trim();
            // A Mac bundle id (com.hnc.Discord) means nothing on Windows: look the program up by name instead.
            if (id.EndsWith(".exe", StringComparison.OrdinalIgnoreCase))
            {
                id = id.ToLowerInvariant();
                if (!p.List.Apps.Any(x => x.BundleId == id)) p.List.Apps.Add(new BlockedApp { BundleId = id, Name = n.Length > 0 ? n : id });
            }
            else if (findApp?.Invoke(n) is string found)
            {
                if (!p.List.Apps.Any(x => x.BundleId == found)) p.List.Apps.Add(new BlockedApp { BundleId = found, Name = n });
            }
            else if (n.Length > 0) p.MissingApps.Add(n);
        }
        if (WebRules.Of(p.List).IsEmpty && p.List.Apps.Count == 0) throw Failure.Empty;
        return p;
    }

    /// <summary>"https://www.Instagram.com/Reels/" → "instagram.com/reels"; keeps `*` and a final `$`.</summary>
    public static string? Canonical(string raw)
    {
        var s = raw.Trim().ToLowerInvariant();
        foreach (var pre in new[] { "https://", "http://" }) if (s.StartsWith(pre, StringComparison.Ordinal)) s = s[pre.Length..];
        if (s.StartsWith("www.", StringComparison.Ordinal)) s = s[4..];
        if (s.StartsWith("*.", StringComparison.Ordinal)) s = s[2..];
        var q = s.IndexOfAny(new[] { '?', '#' });
        if (q >= 0) s = s[..q];
        bool exact = s.EndsWith('$');
        if (exact) s = s[..^1];
        while (s.EndsWith('/') && !(exact && s.Count(ch => ch == '/') == 1)) s = s[..^1];
        if (exact && !s.Contains('/')) s += "/";
        if (s.Length == 0 || s.Contains(' ') || !s.Contains('.')) return null;
        return exact ? s + "$" : s;
    }

    /// <summary>The list as a file (same format), for «تصدير ملف…».</summary>
    public static string Export(BlockList b)
    {
        var c = new Contents
        {
            Name = b.Name,
            Block = (b.BlocksAllWeb ? new List<string> { WebRules.Everything } : new List<string>()).Concat(b.Sites.Where(s => s != WebRules.Everything)).ToList(),
            Allow = b.Exceptions.Count == 0 ? null : b.Exceptions.ToList(),
            AllowFromOutside = b.AllowFromOutside, HideRecommendations = b.HideRecommendations,
            Keywords = (b.Keywords ?? new()).Count == 0 ? null : b.Keywords,
            Apps = b.Apps.Count == 0 ? null : b.Apps.Select(a => new AppEntry { Name = a.Name, BundleId = a.BundleId }).ToList(),
        };
        return JsonSerializer.Serialize(c, Write);
    }

    /// <summary>Adds the list, or replaces the one with the same name (keeping its schedule, break and lock).
    /// A locked list with that name only gets the additions (LockGuard decides at save).</summary>
    public static Guid Apply(Parsed p, List<BlockList> lists)
    {
        var i = lists.FindIndex(x => x.Name == p.List.Name && !BlockList.IsQuickFocus(x));
        if (i >= 0)
        {
            var l = lists[i];
            l.Sites = p.List.Sites; l.Exceptions = p.List.Exceptions;
            l.AllowFromOutside = p.List.AllowFromOutside; l.HideRecommendations = p.List.HideRecommendations;
            l.Apps = p.List.Apps; l.Keywords = p.List.Keywords; l.BlockAllWeb = p.List.BlockAllWeb;
            return l.Id;
        }
        lists.Add(p.List);
        return p.List.Id;
    }

    /// <summary>What the user pastes into Claude, ChatGPT or any AI: the AI interviews them, then writes the file.</summary>
    public static string AiPrompt(string language)
    {
        var lang = language switch { "ar" => "العربية الفصحى البسيطة", "en" => "English", "fr" => "français", "es" => "español", _ => "العربية" };
        return $$"""
        You will help me build a website/app block list for my focus app «وقتي» (Waqti). Talk to me in {{lang}}, short and friendly, one question at a time.

        1. Interview me first. Ask, one by one:
           - What task will I do in the focus sessions that use this list? (This becomes the list's name, e.g. «الدراسة» or «البحث».)
           - Which websites do I NEED for this task, and which exact parts of them? (e.g. Instagram profiles of creators for research, a YouTube video someone sent me.)
           - Which websites or parts distract me? (e.g. the Instagram feed and Reels tab, YouTube home, Shorts, recommendations.)
           - Which Windows programs distract me during this task? (e.g. Discord, WhatsApp, Telegram, games.)
           - Any exceptions: accounts, channels or pages that must stay open?
           Suggest sensible defaults for popular sites, and confirm with me before writing the file.

        2. Then reply with ONLY one JSON file (no other text), in exactly this format:

        {
          "format": "waqti-block-list",
          "version": 1,
          "name": "اسم القائمة",
          "block": ["instagram.com/$", "instagram.com/reels", "instagram.com/stories", "instagram.com/direct", "instagram.com/explore", "youtube.com/$", "youtube.com/shorts", "youtube.com/feed", "tiktok.com"],
          "allow": ["instagram.com/*", "instagram.com/reel/*", "instagram.com/p/*"],
          "allow_from_outside": ["youtube.com/watch"],
          "hide_recommendations": ["youtube.com"],
          "apps": [{"name": "Discord", "bundle_id": "discord.exe"}, {"name": "WhatsApp"}]
        }

        Rules for the addresses (block, allow, allow_from_outside):
        - "site.com" = the whole site and its subdomains.
        - "site.com/path" = that page and everything under it ("instagram.com/reels" also covers "/reels/123/").
        - "*" = exactly one path part with any name ("instagram.com/*" = any profile page; "instagram.com/p/*" = any post).
        - A final "$" = only that exact page ("instagram.com/$" = the home feed only, "youtube.com/$" = YouTube home only).
        - No "https://", no "www.", no query strings. Lower case.
        - The most specific rule wins; on a tie, "allow" wins. So "allow" can open parts of a blocked site, and a named path in "block" ("instagram.com/reels") beats the wildcard "allow" ("instagram.com/*").
        - "allow_from_outside": pages allowed only when opened from a link outside that site (a message, another site), and blocked when reached from inside it (e.g. YouTube's next suggested video).
        - "hide_recommendations": sites whose suggested-content areas are hidden. Supported: "youtube.com".
        - "keywords": words that block any page whose address or tab title contains them, and any program window whose title contains them (e.g. "poker"). Use whole words, at least 2 letters.
        - "*" alone in "block" blocks the whole internet; then "allow" lists the only sites that stay open.
        - To allow only some accounts or channels, block the whole site and allow each one: "block": ["instagram.com"], "allow": ["instagram.com/natgeo", "instagram.com/p/*"]; YouTube channels are "youtube.com/@name".
        - "apps": Windows programs to close during the session. "name" is the program's name as in the Start menu; add "bundle_id" only if you are sure of its program file name (e.g. "discord.exe").
        - Leave out any key that has nothing in it, except "format", "version" and "name".
        - If I ask for changes later, reply again with the whole corrected file only.
        """;
    }
}

/// <summary>What the browser extension reads from GET /v1/rules (the Mac's ExtensionBridge.Payload), and the
/// request rules: loopback Host only, no Origin other than an extension's.</summary>
public static class ExtensionBridgeProtocol
{
    public const int Port = 47615;

    /// <summary>The extension's id on the Chrome Web Store. Empty until the store approves it: then the install help
    /// shows the store link instead of the developer-mode steps. Fill this one constant (and the Mac's
    /// `ExtensionBridge.storeID`) after approval.</summary>
    public const string StoreId = "ojjlhpaaahnjpphjfcnhdeabfklbakbd";
    public static string? StoreUrl => StoreId.Length == 0 ? null : "https://chromewebstore.google.com/detail/" + StoreId;

    /// <summary>Who may read the rules: the extension (any `chrome-extension://` id, so the store build, an unpacked copy
    /// and Edge/Brave all work; Firefox's `moz-extension://`) or a local tool that sends no Origin. Web pages always
    /// send their own Origin, so a site can never read the rules.</summary>
    public static bool AllowedOrigin(string? origin) =>
        origin == null || origin.StartsWith("chrome-extension://", StringComparison.Ordinal) || origin.StartsWith("moz-extension://", StringComparison.Ordinal);

    public sealed class Payload
    {
        [JsonPropertyName("active")] public bool Active { get; set; }
        [JsonPropertyName("app")] public string App { get; set; } = "waqti";
        [JsonPropertyName("ends_at"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public double? EndsAt { get; set; }
        [JsonPropertyName("name"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)] public string? Name { get; set; }
        [JsonPropertyName("rules")] public WebRules.RuleSet Rules { get; set; } = new();
        [JsonPropertyName("version")] public int Version { get; set; } = 1;
    }

    public static Payload Build(IEnumerable<BlockList> active, DateTime? endsAt)
    {
        var list = active.ToList();
        var rules = new WebRules.RuleSet();
        foreach (var b in list) rules.Merge(WebRules.Of(b));
        return new Payload
        {
            Active = !rules.IsEmpty, Name = list.LastOrDefault()?.Name, Rules = rules,
            EndsAt = endsAt is DateTime e ? (e.ToUniversalTime() - DateTime.UnixEpoch).TotalSeconds : null,
        };
    }

    public static string Serialize(Payload p) => JsonSerializer.Serialize(p, new JsonSerializerOptions { Encoder = JavaScriptEncoder.UnsafeRelaxedJsonEscaping });

    /// <summary>Answers one request: (status, body). Only the extension (or a tool without an Origin) may read.</summary>
    public static (int status, string body) Handle(string method, string path, IReadOnlyDictionary<string, string> headers, Func<Payload> payload)
    {
        var host = headers.TryGetValue("host", out var h) ? h : "";
        if (host != $"127.0.0.1:{Port}" && host != $"localhost:{Port}") return (403, "");
        if (!AllowedOrigin(headers.TryGetValue("origin", out var o) ? o : null)) return (403, "");
        if (method != "GET" || !(path.StartsWith("/v1/rules", StringComparison.Ordinal) || path.StartsWith("/v1/blocked", StringComparison.Ordinal))) return (404, "");
        return (200, Serialize(payload()));
    }
}
