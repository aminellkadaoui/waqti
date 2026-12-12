import Foundation
import Observation

/// Parts of big sites that can be work or distraction separately
/// (e.g. Instagram profiles and search are work, Reels and the feed are not).
/// A part is stored as "site/path"; "site/$" means the home page (the feed) only.
enum SiteFeatures {
    struct Feature: Identifiable, Hashable { var name: String; var path: String; var id: String { path } }

    static let catalog: [String: [Feature]] = [
        "instagram.com": [.init(name: String(localized: "الصفحة الرئيسية (الفيد)"), path: "$"), .init(name: "Reels", path: "reels"),
                          .init(name: String(localized: "الرسائل"), path: "direct"), .init(name: String(localized: "الاستكشاف"), path: "explore"),
                          .init(name: String(localized: "القصص"), path: "stories")],
        "youtube.com": [.init(name: String(localized: "الصفحة الرئيسية"), path: "$"), .init(name: "Shorts", path: "shorts"),
                        .init(name: String(localized: "الفيديوهات"), path: "watch"), .init(name: String(localized: "البحث"), path: "results"),
                        .init(name: String(localized: "الاشتراكات"), path: "feed")],
        "facebook.com": [.init(name: String(localized: "الصفحة الرئيسية (الفيد)"), path: "$"), .init(name: "Reels", path: "reel"),
                         .init(name: "Watch", path: "watch"), .init(name: String(localized: "الرسائل"), path: "messages"),
                         .init(name: "Marketplace", path: "marketplace")],
        "x.com": [.init(name: String(localized: "الصفحة الرئيسية"), path: "home"), .init(name: String(localized: "الاستكشاف"), path: "explore"),
                  .init(name: String(localized: "الرسائل"), path: "messages"), .init(name: String(localized: "الإشعارات"), path: "notifications")],
        "tiktok.com": [.init(name: String(localized: "لك (For You)"), path: "$"), .init(name: String(localized: "المتابَعون"), path: "following"),
                       .init(name: String(localized: "البحث"), path: "search"), .init(name: String(localized: "الرسائل"), path: "messages")],
    ]

    static func features(for site: String) -> [Feature] { catalog[String(site.split(separator: "/").first ?? "")] ?? [] }

    /// Is this page one of the excluded parts?
    static func isExcluded(_ excluded: [String], domain: String, url: String?) -> Bool {
        guard !excluded.isEmpty, let url, let u = URL(string: url) else { return false }
        let path = u.path.lowercased()
        for e in excluded {
            let parts = e.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2, domain == parts[0] || domain.hasSuffix("." + parts[0]) else { continue }
            if parts[1] == "$" { if path.isEmpty || path == "/" { return true } }
            else if path.hasPrefix("/" + parts[1]) { return true }
        }
        return false
    }
}

/// A saved set of what is work («كتابة السكربت»، «مونتاج الفيديو»…), reused in events and sessions.
struct WorkPreset: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var apps: [BlockedApp]
    var sites: [String]
    var excluded: [String]
    var keywords: String
}

@Observable
final class WorkPresetStore {
    var presets: [WorkPreset] = [] { didSet { save() } }
    private let url = PrayerStore.defaultFolder.appendingPathComponent("work-presets.json")
    init() {
        if let d = try? Data(contentsOf: url), let p = try? JSONDecoder().decode([WorkPreset].self, from: d) { presets = p }
    }
    private func save() {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(presets).write(to: url, options: .atomic)
    }
}
