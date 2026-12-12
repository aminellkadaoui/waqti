using System;
using System.Collections.Generic;
using System.Linq;
using System.Text.Json.Serialization;

namespace Waqti.Core.Blocking;

/// <summary>Page-level website rules, enforced by the browser extension (browser-extension/rules.js). A copy of the
/// Mac's WebRules.swift: all three run browser-extension/test/vectors.json (WebRulesTests).
///
/// A pattern is `host` (the whole site with its subdomains) or `host/path`: the path matches that page and everything
/// under it; `*` is one path part with any name; a final `$` means only that exact page. Case, `www.`, `https://`, the
/// query and a final `/` are ignored. The most specific matching rule wins (a named part counts 2, `*` 1, `$` adds 1,
/// the whole site 0); on a tie, allow wins. `*` alone is every website. Keywords block a page whose address or title
/// contains them, at whole-site level.</summary>
public static class WebRules
{
    public const string Everything = "*";

    public sealed record Pattern(string Host, IReadOnlyList<string?>? Parts, bool Exact = false)
    {
        /// <summary>null part = `*`.</summary>
        public int Specificity => (Parts ?? Array.Empty<string?>()).Sum(p => p == null ? 1 : 2) + (Exact ? 1 : 0);
    }

    public sealed class RuleSet
    {
        [JsonPropertyName("block")] public List<string> Block { get; set; } = new();
        [JsonPropertyName("allow")] public List<string> Allow { get; set; } = new();
        [JsonPropertyName("allow_from_outside")] public List<string> AllowFromOutside { get; set; } = new();
        [JsonPropertyName("hide_recommendations")] public List<string> HideRecommendations { get; set; } = new();
        /// <summary>Left out of the JSON when empty, like the Mac.</summary>
        [JsonPropertyName("keywords"), JsonIgnore(Condition = JsonIgnoreCondition.WhenWritingNull)]
        public List<string>? KeywordsJson { get => Keywords.Count > 0 ? Keywords : null; set => Keywords = value ?? new(); }
        [JsonIgnore] public List<string> Keywords { get; set; } = new();

        [JsonIgnore] public bool IsEmpty => Block.Count == 0 && Allow.Count == 0 && AllowFromOutside.Count == 0 && HideRecommendations.Count == 0 && Keywords.Count == 0;

        /// <summary>Rules that need the browser extension (anything more than a whole site).</summary>
        [JsonIgnore]
        public bool NeedsExtension => Allow.Count > 0 || AllowFromOutside.Count > 0 || HideRecommendations.Count > 0 || Keywords.Count > 0
                                      || Block.Any(b => b.Contains('/') || b == Everything);

        public void Merge(RuleSet o)
        {
            static void Add(List<string> a, IEnumerable<string> b) { foreach (var x in b) if (!a.Contains(x)) a.Add(x); }
            Add(Block, o.Block); Add(Allow, o.Allow); Add(AllowFromOutside, o.AllowFromOutside); Add(HideRecommendations, o.HideRecommendations);
            Add(Keywords, o.Keywords);
        }
    }

    /// <summary>null = allowed; else the rule that blocked the page.</summary>
    public static string? Decide(string url, bool fromOutside, RuleSet rules, string? title = null)
    {
        if (Split(url) is not var (host, parts)) return null;
        (int spec, bool allows, string rule)? best = null;
        void Consider(IEnumerable<string> list, Func<string, bool> allows)
        {
            foreach (var r in list)
            {
                if (Parse(r) is not Pattern p || !Matches(p, host, parts)) continue;
                var c = (p.Specificity, allows(r), r);
                if (best is not { } b || c.Item1 > b.spec || (c.Item1 == b.spec && c.Item2 && !b.allows)) best = c;
            }
        }
        Consider(rules.Block, _ => false);
        Consider(rules.Allow, _ => true);
        Consider(rules.AllowFromOutside, _ => fromOutside);
        if (best == null)
        {
            string decoded;
            try { decoded = Uri.UnescapeDataString(url); } catch { decoded = url; }
            var k = KeywordHit(decoded, rules.Keywords) ?? (title != null ? KeywordHit(title, rules.Keywords) : null);
            if (k != null) best = (0, false, k);
        }
        return best is { allows: false } x ? x.rule : null;
    }

    public static Pattern? Parse(string raw)
    {
        var s = raw.Trim().ToLowerInvariant();
        if (s == Everything) return new Pattern(Everything, null);
        foreach (var p in new[] { "https://", "http://" }) if (s.StartsWith(p, StringComparison.Ordinal)) s = s[p.Length..];
        if (s.StartsWith("www.", StringComparison.Ordinal)) s = s[4..];
        var q = s.IndexOfAny(new[] { '?', '#' });
        if (q >= 0) s = s[..q];
        var slash = s.IndexOf('/');
        var host = slash >= 0 ? s[..slash] : s;
        if (host.Length == 0 || !host.Contains('.') || host.Contains(' ') || host.Contains('*')) return null;
        if (slash < 0) return new Pattern(host, null);
        var path = s[(slash + 1)..];
        bool exact = false;
        if (path.EndsWith('$')) { exact = true; path = path[..^1]; }
        var parts = path.Split('/', StringSplitOptions.RemoveEmptyEntries).Select(x => x == "*" ? null : x).ToList();
        if (parts.Count == 0 && !exact) return new Pattern(host, null);
        return new Pattern(host, parts, exact);
    }

    /// <summary>Host and path parts of a page address (lower case, without www.).</summary>
    public static (string host, string[] parts)? Split(string url)
    {
        if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || string.IsNullOrEmpty(u.Host)) return null;
        var host = u.Host.ToLowerInvariant();
        if (host.StartsWith("www.", StringComparison.Ordinal)) host = host[4..];
        var parts = u.AbsolutePath.ToLowerInvariant().Split('/', StringSplitOptions.RemoveEmptyEntries);
        // Swift's URL.path is percent-decoded.
        for (int i = 0; i < parts.Length; i++) { try { parts[i] = Uri.UnescapeDataString(parts[i]); } catch { } }
        return (host, parts);
    }

    public static bool Matches(Pattern p, string host, string[] parts)
    {
        if (!(p.Host == Everything || host == p.Host || host.EndsWith("." + p.Host, StringComparison.Ordinal))) return false;
        if (p.Parts == null) return true;
        if (p.Exact ? parts.Length != p.Parts.Count : parts.Length < p.Parts.Count) return false;
        for (int i = 0; i < p.Parts.Count; i++) if (p.Parts[i] is string n && parts[i] != n) return false;
        return true;
    }

    /// <summary>Normalised keyword (lower case, trimmed); null when under 2 letters.</summary>
    public static string? Keyword(string raw)
    {
        var k = raw.Trim().Trim('*').ToLowerInvariant();
        return k.Length >= 2 ? k : null;
    }

    public static string? KeywordHit(string text, IEnumerable<string> keywords)
    {
        var t = text.ToLowerInvariant();
        return keywords.FirstOrDefault(k => Keyword(k) is string w && t.Contains(w, StringComparison.Ordinal));
    }

    /// <summary>Sites the system service must NOT block as a whole: they have allow rules, so only the extension can
    /// tell the allowed pages from the blocked ones.</summary>
    public static HashSet<string> HostsWithAllowRules(RuleSet r) =>
        r.Allow.Concat(r.AllowFromOutside).Select(Parse).Where(p => p != null && p.Host != Everything).Select(p => p!.Host).ToHashSet();

    public static bool KeepsOpenForExtension(string site, ISet<string> hosts)
    {
        if (Parse(site)?.Host is not string h) return false;
        return hosts.Any(x => h == x || h.EndsWith("." + x, StringComparison.Ordinal) || x.EndsWith("." + h, StringComparison.Ordinal));
    }

    /// <summary>The page rules of a list, as the extension reads them.</summary>
    public static RuleSet Of(BlockList b) => new()
    {
        Block = b.BlocksAllWeb ? new[] { Everything }.Concat(b.Sites.Where(s => s != Everything)).ToList() : b.Sites.ToList(),
        Allow = b.Exceptions.ToList(),
        AllowFromOutside = b.AllowFromOutside?.ToList() ?? new(),
        HideRecommendations = b.HideRecommendations?.ToList() ?? new(),
        Keywords = b.Keywords?.ToList() ?? new(),
    };
}

/// <summary>One ready-made rule shown as a chip in the block-list editor.</summary>
public sealed record RuleChip(RuleChipKind Kind, string Pattern, string Title);

public enum RuleChipKind { Block, Allow, Outside, Hide }

public static class SiteRuleChips
{
    public sealed record Site(string Host, string Name, IReadOnlyList<RuleChip> Chips, Func<string, string> AccountPattern, string AccountPrompt);

    public static IReadOnlyList<Site> All => new[]
    {
        new Site("instagram.com", "Instagram", new[]
        {
            new RuleChip(RuleChipKind.Block, "instagram.com/$", L.T("الصفحة الرئيسية (الفيد)")),
            new RuleChip(RuleChipKind.Block, "instagram.com/reels", L.T("تبويب Reels")),
            new RuleChip(RuleChipKind.Block, "instagram.com/stories", L.T("القصص")),
            new RuleChip(RuleChipKind.Block, "instagram.com/direct", L.T("الرسائل")),
            new RuleChip(RuleChipKind.Block, "instagram.com/explore", L.T("استكشاف")),
            new RuleChip(RuleChipKind.Allow, "instagram.com/*", L.T("صفحات الحسابات")),
            new RuleChip(RuleChipKind.Allow, "instagram.com/reel/*", L.T("Reel مفتوح من رابط")),
            new RuleChip(RuleChipKind.Allow, "instagram.com/p/*", L.T("منشور مفتوح من رابط")),
            new RuleChip(RuleChipKind.Block, "instagram.com", L.T("كل ما عدا المسموح")),
        }, a => "instagram.com/" + a.Trim(), L.T("حساب مسموح، مثل natgeo")),
        new Site("youtube.com", "YouTube", new[]
        {
            new RuleChip(RuleChipKind.Block, "youtube.com/$", L.T("الصفحة الرئيسية")),
            new RuleChip(RuleChipKind.Block, "youtube.com/shorts", L.T("Shorts")),
            new RuleChip(RuleChipKind.Block, "youtube.com/feed", L.T("الاشتراكات والسجل (feed)")),
            new RuleChip(RuleChipKind.Hide, "youtube.com", L.T("إخفاء الاقتراحات بجانب الفيديو وفي نهايته")),
            new RuleChip(RuleChipKind.Outside, "youtube.com/watch", L.T("الفيديو فقط إذا فُتح من رابط خارج YouTube")),
            new RuleChip(RuleChipKind.Block, "youtube.com", L.T("كل ما عدا المسموح")),
        }, a => "youtube.com/@" + a.Trim().Trim('@'), L.T("قناة مسموحة، مثل @veritasium")),
    };

    /// <summary>The chips that make the default setup for a site (everything but «كل ما عدا المسموح»).</summary>
    public static IEnumerable<RuleChip> Defaults(Site s) => s.Chips.Where(c => !(c.Kind == RuleChipKind.Block && !c.Pattern.Contains('/')));

    public static bool Has(this BlockList b, RuleChip c) => c.Kind switch
    {
        RuleChipKind.Block => b.Sites.Contains(c.Pattern),
        RuleChipKind.Allow => b.Exceptions.Contains(c.Pattern),
        RuleChipKind.Outside => (b.AllowFromOutside ?? new()).Contains(c.Pattern),
        _ => (b.HideRecommendations ?? new()).Contains(c.Pattern),
    };

    public static void Set(this BlockList b, RuleChip c, bool on)
    {
        void Edit(List<string> a) { if (on) { if (!a.Contains(c.Pattern)) a.Add(c.Pattern); } else a.RemoveAll(x => x == c.Pattern); }
        switch (c.Kind)
        {
            case RuleChipKind.Block: Edit(b.Sites); break;
            case RuleChipKind.Allow: Edit(b.Exceptions); break;
            case RuleChipKind.Outside: { var a = b.AllowFromOutside ?? new(); Edit(a); b.AllowFromOutside = a.Count == 0 ? null : a; break; }
            default: { var a = b.HideRecommendations ?? new(); Edit(a); b.HideRecommendations = a.Count == 0 ? null : a; break; }
        }
    }
}
