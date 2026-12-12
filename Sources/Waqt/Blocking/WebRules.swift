import Foundation

/// Page-level website rules, enforced by the browser extension (`browser-extension/rules.js`).
/// The JavaScript copy must decide exactly like this one: both run the shared cases in
/// `browser-extension/test/vectors.json` (WebRulesTests here, `node browser-extension/test/run.mjs` there).
///
/// A pattern is `host` (the whole site with its subdomains) or `host/path`:
/// - the path matches that page and everything under it (`instagram.com/reels` → `/reels`, `/reels/123/`);
/// - `*` is one path part with any name (`instagram.com/*` → any profile; `instagram.com/p/*` → any post);
/// - a final `$` means only that exact page (`instagram.com/$` → the home feed only).
/// Upper/lower case, `www.`, `https://`, the query and a final `/` are ignored.
///
/// The most specific matching rule wins (a named part counts 2, `*` counts 1, `$` adds 1, the whole site is 0).
/// On a tie, allow wins. So an allow rule always beats a block of the whole site.
///
/// `*` alone is every website («احظر الإنترنت كله إلا…»), at the same level as a whole site, so any allow wins.
/// `keywords` block a page whose address or tab title contains the word (a whole-site level block too).
enum WebRules {
    struct Pattern: Equatable {
        enum Part: Equatable { case name(String), any }
        var host: String
        /// nil = the whole site.
        var parts: [Part]?
        var exact = false

        var specificity: Int {
            (parts ?? []).reduce(0) { $0 + ($1 == .any ? 1 : 2) } + (exact ? 1 : 0)
        }
    }

    struct RuleSet: Codable, Equatable {
        var block: [String] = []
        var allow: [String] = []
        /// Allowed only when the page was opened from outside the site (a link from a message, another site…);
        /// blocked when reached from inside it (YouTube's next videos).
        var allowFromOutside: [String] = []
        /// Sites whose recommendations the extension hides (supported: youtube.com).
        var hideRecommendations: [String] = []
        /// Words: a page whose address or title contains one is blocked (unless an allow rule matches it).
        var keywords: [String] = []

        enum CodingKeys: String, CodingKey { case block, allow, keywords, allowFromOutside = "allow_from_outside", hideRecommendations = "hide_recommendations" }

        init(block: [String] = [], allow: [String] = [], allowFromOutside: [String] = [], hideRecommendations: [String] = [], keywords: [String] = []) {
            self.block = block; self.allow = allow; self.allowFromOutside = allowFromOutside; self.hideRecommendations = hideRecommendations
            self.keywords = keywords
        }

        /// Missing keys are empty lists.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            block = try c.decodeIfPresent([String].self, forKey: .block) ?? []
            allow = try c.decodeIfPresent([String].self, forKey: .allow) ?? []
            allowFromOutside = try c.decodeIfPresent([String].self, forKey: .allowFromOutside) ?? []
            hideRecommendations = try c.decodeIfPresent([String].self, forKey: .hideRecommendations) ?? []
            keywords = try c.decodeIfPresent([String].self, forKey: .keywords) ?? []
        }

        /// `keywords` is left out when empty, so the extension's payload stays as before.
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(block, forKey: .block); try c.encode(allow, forKey: .allow)
            try c.encode(allowFromOutside, forKey: .allowFromOutside); try c.encode(hideRecommendations, forKey: .hideRecommendations)
            if !keywords.isEmpty { try c.encode(keywords, forKey: .keywords) }
        }

        var isEmpty: Bool { block.isEmpty && allow.isEmpty && allowFromOutside.isEmpty && hideRecommendations.isEmpty && keywords.isEmpty }

        /// Rules that need the browser extension (anything more than a whole site).
        var needsExtension: Bool {
            !allow.isEmpty || !allowFromOutside.isEmpty || !hideRecommendations.isEmpty || !keywords.isEmpty
                || block.contains { $0.contains("/") || $0 == WebRules.everything }
        }

        mutating func merge(_ o: RuleSet) {
            func add(_ a: inout [String], _ b: [String]) { for x in b where !a.contains(x) { a.append(x) } }
            add(&block, o.block); add(&allow, o.allow); add(&allowFromOutside, o.allowFromOutside); add(&hideRecommendations, o.hideRecommendations)
            add(&keywords, o.keywords)
        }
    }

    enum Decision: Equatable {
        case allow
        /// The rule that blocked the page.
        case block(String)
        var isBlocked: Bool { if case .block = self { return true }; return false }
    }

    // MARK: Parsing

    /// The «every website» rule.
    static let everything = "*"

    static func parse(_ raw: String) -> Pattern? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if s == everything { return Pattern(host: everything, parts: nil) }
        for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        if let q = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<q]) }
        let slash = s.firstIndex(of: "/")
        let host = String(slash.map { s[..<$0] } ?? Substring(s))
        guard !host.isEmpty, host.contains("."), !host.contains(" "), !host.contains("*") else { return nil }
        guard let slash else { return Pattern(host: host, parts: nil) }
        var path = String(s[s.index(after: slash)...])
        var exact = false
        if path.hasSuffix("$") { exact = true; path.removeLast() }
        let parts = path.split(separator: "/").map { $0 == "*" ? Pattern.Part.any : .name(String($0)) }
        if parts.isEmpty && !exact { return Pattern(host: host, parts: nil) }
        return Pattern(host: host, parts: parts, exact: exact)
    }

    /// Host and path parts of a page address (lower case, without www.).
    static func split(url: String) -> (host: String, parts: [String])? {
        guard let u = URL(string: url), var host = u.host?.lowercased() else { return nil }
        if host.hasPrefix("www.") { host.removeFirst(4) }
        let parts = u.path.lowercased().split(separator: "/").map(String.init)
        return (host, parts)
    }

    static func matches(_ p: Pattern, host: String, parts: [String]) -> Bool {
        guard p.host == everything || host == p.host || host.hasSuffix("." + p.host) else { return false }
        guard let pp = p.parts else { return true }
        if p.exact ? parts.count != pp.count : parts.count < pp.count { return false }
        for (i, part) in pp.enumerated() {
            if case .name(let n) = part, parts[i] != n { return false }
        }
        return true
    }

    // MARK: Deciding

    /// Normalised keyword (lower case, trimmed); nil when too short to be safe (under 2 letters).
    static func keyword(_ raw: String) -> String? {
        let k = raw.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "*")).lowercased()
        return k.count >= 2 ? k : nil
    }

    /// The first keyword found in the text (an address or a title), case-insensitive.
    static func keywordHit(_ text: String, keywords: [String]) -> String? {
        let t = text.lowercased()
        return keywords.first { k in keyword(k).map { t.contains($0) } ?? false }
    }

    static func decide(url: String, fromOutside: Bool, rules: RuleSet, title: String? = nil) -> Decision {
        guard let (host, parts) = split(url: url) else { return .allow }
        // (specificity, allows, rule)
        var best: (Int, Bool, String)?
        func consider(_ list: [String], allows: (String) -> Bool) {
            for r in list {
                guard let p = parse(r), matches(p, host: host, parts: parts) else { continue }
                let c = (p.specificity, allows(r), r)
                if let b = best {
                    if c.0 > b.0 || (c.0 == b.0 && c.1 && !b.1) { best = c }
                } else { best = c }
            }
        }
        consider(rules.block) { _ in false }
        consider(rules.allow) { _ in true }
        consider(rules.allowFromOutside) { _ in fromOutside }
        // A keyword counts like a whole-site block (0): any allow rule for the page wins over it.
        let decoded = url.removingPercentEncoding ?? url
        if best == nil, let k = keywordHit(decoded, keywords: rules.keywords) ?? title.flatMap({ keywordHit($0, keywords: rules.keywords) }) {
            best = (0, false, k)
        }
        guard let b = best, !b.1 else { return .allow }
        return .block(b.2)
    }

    /// Sites that the system service must NOT block as a whole: they have allow rules, so only the
    /// extension can tell the allowed pages from the blocked ones.
    static func hostsWithAllowRules(_ r: RuleSet) -> Set<String> {
        Set((r.allow + r.allowFromOutside).compactMap { parse($0)?.host }.filter { $0 != everything })
    }

    /// Does a whole-site entry (e.g. "instagram.com") belong to a host that has allow rules?
    static func keepsOpenForExtension(_ site: String, hosts: Set<String>) -> Bool {
        guard let h = parse(site)?.host else { return false }
        return hosts.contains { h == $0 || h.hasSuffix("." + $0) || $0.hasSuffix("." + h) }
    }
}

// MARK: - Ready-made rules per site

/// One ready-made rule shown as a chip in the block-list editor.
struct RuleChip: Identifiable, Hashable {
    enum Kind: String { case block, allow, outside, hide }
    var kind: Kind
    var pattern: String
    var title: String
    var id: String { kind.rawValue + "|" + pattern }
}

enum SiteRuleChips {
    struct Site: Identifiable {
        var id: String { host }
        var host: String
        var name: String
        var chips: [RuleChip]
        /// «حسابات/قنوات محددة»: allow rule for one account (nil = not offered).
        var accountPattern: ((String) -> String)?
        var accountPrompt: String
    }

    static var all: [Site] {
        [
            Site(host: "instagram.com", name: "Instagram", chips: [
                RuleChip(kind: .block, pattern: "instagram.com/$", title: String(localized: "الصفحة الرئيسية (الفيد)")),
                RuleChip(kind: .block, pattern: "instagram.com/reels", title: String(localized: "تبويب Reels")),
                RuleChip(kind: .block, pattern: "instagram.com/stories", title: String(localized: "القصص")),
                RuleChip(kind: .block, pattern: "instagram.com/direct", title: String(localized: "الرسائل")),
                RuleChip(kind: .block, pattern: "instagram.com/explore", title: String(localized: "استكشاف")),
                RuleChip(kind: .allow, pattern: "instagram.com/*", title: String(localized: "صفحات الحسابات")),
                RuleChip(kind: .allow, pattern: "instagram.com/reel/*", title: String(localized: "Reel مفتوح من رابط")),
                RuleChip(kind: .allow, pattern: "instagram.com/p/*", title: String(localized: "منشور مفتوح من رابط")),
                RuleChip(kind: .block, pattern: "instagram.com", title: String(localized: "كل ما عدا المسموح")),
            ], accountPattern: { "instagram.com/" + $0 }, accountPrompt: String(localized: "حساب مسموح، مثل natgeo")),
            Site(host: "youtube.com", name: "YouTube", chips: [
                RuleChip(kind: .block, pattern: "youtube.com/$", title: String(localized: "الصفحة الرئيسية")),
                RuleChip(kind: .block, pattern: "youtube.com/shorts", title: String(localized: "Shorts")),
                RuleChip(kind: .block, pattern: "youtube.com/feed", title: String(localized: "الاشتراكات والسجل (feed)")),
                RuleChip(kind: .hide, pattern: "youtube.com", title: String(localized: "إخفاء الاقتراحات بجانب الفيديو وفي نهايته")),
                RuleChip(kind: .outside, pattern: "youtube.com/watch", title: String(localized: "الفيديو فقط إذا فُتح من رابط خارج YouTube")),
                RuleChip(kind: .block, pattern: "youtube.com", title: String(localized: "كل ما عدا المسموح")),
            ], accountPattern: { "youtube.com/@" + $0.trimmingCharacters(in: CharacterSet(charactersIn: "@")) },
                 accountPrompt: String(localized: "قناة مسموحة، مثل @veritasium")),
        ]
    }

    /// The chips that make the owner's default setup for a site (everything but «كل ما عدا المسموح»).
    static func defaults(_ s: Site) -> [RuleChip] { s.chips.filter { !($0.kind == .block && !$0.pattern.contains("/")) } }
}

extension BlockList {
    /// The page rules of this list, as the extension reads them.
    var webRules: WebRules.RuleSet {
        WebRules.RuleSet(block: (blockAllWeb ?? false) ? [WebRules.everything] + sites : sites, allow: exceptions,
                         allowFromOutside: allowFromOutside ?? [], hideRecommendations: hideRecommendations ?? [], keywords: keywords ?? [])
    }

    func has(_ c: RuleChip) -> Bool {
        switch c.kind {
        case .block: sites.contains(c.pattern)
        case .allow: exceptions.contains(c.pattern)
        case .outside: (allowFromOutside ?? []).contains(c.pattern)
        case .hide: (hideRecommendations ?? []).contains(c.pattern)
        }
    }

    mutating func set(_ c: RuleChip, on: Bool) {
        func edit(_ a: inout [String]) { if on { if !a.contains(c.pattern) { a.append(c.pattern) } } else { a.removeAll { $0 == c.pattern } } }
        switch c.kind {
        case .block: edit(&sites)
        case .allow: edit(&exceptions)
        case .outside: var a = allowFromOutside ?? []; edit(&a); allowFromOutside = a.isEmpty ? nil : a
        case .hide: var a = hideRecommendations ?? []; edit(&a); hideRecommendations = a.isEmpty ? nil : a
        }
    }
}
