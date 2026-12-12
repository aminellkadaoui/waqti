import Foundation

/// A block list as a file (`.json`), to make one with any AI outside the app, or to export and share it.
/// Format (documented in docs/block-list-format.md and inside the AI prompt):
///
///     {
///       "format": "waqti-block-list", "version": 1,
///       "name": "السكربتات",
///       "block": ["instagram.com/$", "instagram.com/reels", "youtube.com/shorts"],
///       "allow": ["instagram.com/*", "instagram.com/p/*"],
///       "allow_from_outside": ["youtube.com/watch"],
///       "hide_recommendations": ["youtube.com"],
///       "keywords": ["poker"],
///       "apps": [{"name": "Discord", "bundle_id": "com.hnc.Discord"}]
///     }
enum BlockListFile {
    static let format = "waqti-block-list"

    struct App: Codable, Equatable { var name: String; var bundleID: String?
        enum CodingKeys: String, CodingKey { case name, bundleID = "bundle_id" }
    }

    struct Contents: Codable, Equatable {
        var format: String? = BlockListFile.format
        var version: Int? = 1
        var name: String
        var block: [String]? = nil
        var allow: [String]? = nil
        var allowFromOutside: [String]? = nil
        var hideRecommendations: [String]? = nil
        var keywords: [String]? = nil
        var apps: [App]? = nil
        enum CodingKeys: String, CodingKey {
            case format, version, name, block, allow, apps, keywords
            case allowFromOutside = "allow_from_outside", hideRecommendations = "hide_recommendations"
        }
    }

    /// The result of reading a file: the list, ready to save, and what was left out.
    struct Parsed: Equatable {
        var list: BlockList
        /// Rules that are not valid addresses.
        var skippedRules: [String] = []
        /// Apps not found on this Mac.
        var missingApps: [String] = []
    }

    enum Failure: LocalizedError, Equatable {
        case notJSON, wrongFormat, noName, empty
        var errorDescription: String? {
            switch self {
            case .notJSON: String(localized: "الملف ليس JSON صالحًا. اطلب من الذكاء الاصطناعي أن يعطيك الملف فقط، دون أي كلام قبله أو بعده.")
            case .wrongFormat: String(localized: "هذا ليس ملف قائمة حظر من وقتي: يجب أن يحتوي على \"format\": \"waqti-block-list\".")
            case .noName: String(localized: "الملف بلا اسم: أضف \"name\" مثل \"السكربتات\".")
            case .empty: String(localized: "القائمة فارغة: لا مواقع ولا قواعد ولا تطبيقات.")
            }
        }
    }

    /// Reads the file or a pasted reply. Code fences and text around the JSON are ignored.
    /// `findApp` turns an app name into its bundle id (the app's folders on this Mac).
    static func parse(_ text: String, findApp: (String) -> String? = BlockListFile.findInstalledApp) throws -> Parsed {
        guard let start = text.firstIndex(of: "{"), let end = text.lastIndex(of: "}"), start < end,
              let data = String(text[start...end]).data(using: .utf8) else { throw Failure.notJSON }
        let c: Contents
        do { c = try JSONDecoder().decode(Contents.self, from: data) } catch { throw Failure.notJSON }
        guard c.format == nil || c.format == format else { throw Failure.wrongFormat }
        let name = c.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Failure.noName }
        var out = Parsed(list: BlockList.new(name))
        func clean(_ list: [String]?) -> [String] {
            var r: [String] = []
            for raw in list ?? [] {
                let s = canonical(raw)
                if let s, WebRules.parse(s) != nil { if !r.contains(s) { r.append(s) } } else { out.skippedRules.append(raw) }
            }
            return r
        }
        // "*" in block = the whole internet («احظر الإنترنت كله إلا…»), kept as a flag on the list.
        if (c.block ?? []).contains(where: { $0.trimmingCharacters(in: .whitespaces) == WebRules.everything }) { out.list.blockAllWeb = true }
        out.list.sites = clean(c.block?.filter { $0.trimmingCharacters(in: .whitespaces) != WebRules.everything })
        var words: [String] = []
        for k in c.keywords ?? [] { if let w = WebRules.keyword(k) { if !words.contains(w) { words.append(w) } } else { out.skippedRules.append(k) } }
        out.list.keywords = words.isEmpty ? nil : words
        out.list.exceptions = clean(c.allow)
        let outside = clean(c.allowFromOutside), hide = clean(c.hideRecommendations)
        out.list.allowFromOutside = outside.isEmpty ? nil : outside
        out.list.hideRecommendations = hide.isEmpty ? nil : hide
        for a in c.apps ?? [] {
            let n = a.name.trimmingCharacters(in: .whitespaces)
            if let id = a.bundleID?.trimmingCharacters(in: .whitespaces), !id.isEmpty {
                if !out.list.apps.contains(where: { $0.bundleID == id }) { out.list.apps.append(BlockedApp(bundleID: id, name: n.isEmpty ? id : n)) }
            } else if let id = findApp(n) {
                if !out.list.apps.contains(where: { $0.bundleID == id }) { out.list.apps.append(BlockedApp(bundleID: id, name: n)) }
            } else if !n.isEmpty { out.missingApps.append(n) }
        }
        guard !out.list.webRules.isEmpty || !out.list.apps.isEmpty else { throw Failure.empty }
        return out
    }

    /// "https://www.Instagram.com/Reels/" → "instagram.com/reels"; keeps `*` and a final `$`.
    static func canonical(_ raw: String) -> String? {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        for p in ["https://", "http://"] where s.hasPrefix(p) { s.removeFirst(p.count) }
        if s.hasPrefix("www.") { s.removeFirst(4) }
        // "*.site.com" (Cold Turkey style) = the site and its subdomains, which "site.com" already means.
        if s.hasPrefix("*.") { s.removeFirst(2) }
        if let q = s.firstIndex(where: { $0 == "?" || $0 == "#" }) { s = String(s[..<q]) }
        let exact = s.hasSuffix("$")
        if exact { s.removeLast() }
        while s.hasSuffix("/") && !(exact && s.filter { $0 == "/" }.count == 1) { s.removeLast() }
        if exact && !s.contains("/") { s += "/" }
        guard !s.isEmpty, !s.contains(" "), s.contains(".") else { return nil }
        return exact ? s + "$" : s
    }

    /// The list as a file (same format), for «تصدير».
    static func export(_ b: BlockList) -> Data {
        let c = Contents(name: b.name, block: ((b.blockAllWeb ?? false) ? [WebRules.everything] : []) + b.sites,
                         allow: b.exceptions.isEmpty ? nil : b.exceptions,
                         allowFromOutside: b.allowFromOutside, hideRecommendations: b.hideRecommendations,
                         keywords: (b.keywords ?? []).isEmpty ? nil : b.keywords,
                         apps: b.apps.isEmpty ? nil : b.apps.map { App(name: $0.name, bundleID: $0.bundleID) })
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return (try? enc.encode(c)) ?? Data()
    }

    /// Looks for "<name>.app" in the usual app folders and returns its bundle id.
    static func findInstalledApp(_ name: String) -> String? {
        let n = name.trimmingCharacters(in: .whitespaces).lowercased()
        guard !n.isEmpty else { return nil }
        let dirs = ["/Applications", "/System/Applications", NSHomeDirectory() + "/Applications", "/Applications/Utilities"]
        for d in dirs {
            guard let items = try? FileManager.default.contentsOfDirectory(atPath: d) else { continue }
            if let hit = items.first(where: { $0.lowercased() == n + ".app" }),
               let id = Bundle(path: d + "/" + hit)?.bundleIdentifier { return id }
        }
        return nil
    }

    /// Adds the list, or replaces the one with the same name (keeping its schedule, break and lock).
    static func apply(_ p: Parsed, to lists: inout [BlockList]) -> UUID {
        if let i = lists.firstIndex(where: { $0.name == p.list.name && !BlockList.isQuickFocus($0) }) {
            lists[i].sites = p.list.sites; lists[i].exceptions = p.list.exceptions
            lists[i].allowFromOutside = p.list.allowFromOutside; lists[i].hideRecommendations = p.list.hideRecommendations
            lists[i].apps = p.list.apps
            lists[i].keywords = p.list.keywords; lists[i].blockAllWeb = p.list.blockAllWeb
            return lists[i].id
        }
        lists.append(p.list)
        return p.list.id
    }

    // MARK: AI prompt

    /// What the user pastes into Claude, ChatGPT or any AI: the AI interviews them, then writes the file.
    static func aiPrompt(language: String = AppLanguage.code) -> String {
        let lang = ["ar": "العربية الفصحى البسيطة", "en": "English", "fr": "français", "es": "español"][language] ?? "العربية"
        return """
        You will help me build a website/app block list for my focus app «وقتي» (Waqti). Talk to me in \(lang), short and friendly, one question at a time.

        1. Interview me first. Ask, one by one:
           - What task will I do in the focus sessions that use this list? (This becomes the list's name, e.g. «السكربتات» or «البحث».)
           - Which websites do I NEED for this task, and which exact parts of them? (e.g. Instagram profiles of creators for research, a YouTube video someone sent me.)
           - Which websites or parts distract me? (e.g. the Instagram feed and Reels tab, YouTube home, Shorts, recommendations.)
           - Which Mac apps distract me during this task? (e.g. Discord, WhatsApp, Telegram, games.)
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
          "apps": [{"name": "Discord", "bundle_id": "com.hnc.Discord"}, {"name": "WhatsApp"}]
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
        - "keywords": words that block any page whose address or tab title contains them, and any app window whose title contains them (e.g. "poker"). Use whole words, at least 2 letters.
        - "*" alone in "block" blocks the whole internet; then "allow" lists the only sites that stay open.
        - To allow only some accounts or channels, block the whole site and allow each one: "block": ["instagram.com"], "allow": ["instagram.com/natgeo", "instagram.com/p/*"]; YouTube channels are "youtube.com/@name".
        - "apps": Mac apps to close during the session. "name" is the app's name as in the Applications folder; add "bundle_id" only if you are sure of it.
        - Leave out any key that has nothing in it, except "format", "version" and "name".
        - If I ask for changes later, reply again with the whole corrected file only.
        """
    }
}
