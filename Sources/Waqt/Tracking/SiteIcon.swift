import AppKit
import SwiftUI

/// Website logos (favicons), fetched straight from each site — the same icon its browser tab shows —
/// and kept on disk in ~/Library/Application Support/Waqt/favicons. No third-party icon service.
actor FaviconCache {
    static let shared = FaviconCache()
    private var memory: [String: NSImage] = [:]
    private var failed: Set<String> = []
    private let folder = PrayerStore.defaultFolder.appendingPathComponent("favicons", isDirectory: true)

    func icon(for rawDomain: String) async -> NSImage? {
        // Only a bare host ("youtube.com"): a path, a space or an odd character must never reach URL(string:).
        let domain = Self.host(rawDomain)
        guard !domain.isEmpty else { return nil }
        if let m = memory[domain] { return m }
        if failed.contains(domain) { return nil }
        let file = folder.appendingPathComponent(domain + ".png")
        if let img = NSImage(contentsOf: file) { memory[domain] = img; return img }
        for url in await candidates(domain) {
            guard let (data, resp) = try? await URLSession.shared.data(from: url),
                  (resp as? HTTPURLResponse)?.statusCode == 200, let img = NSImage(data: data), img.size.width >= 8 else { continue }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            if let tiff = img.tiffRepresentation, let rep = NSBitmapImageRep(data: tiff), let png = rep.representation(using: .png, properties: [:]) {
                try? png.write(to: file)
            }
            memory[domain] = img
            return img
        }
        failed.insert(domain)
        return nil
    }

    /// The page's own <link rel="icon">, then apple-touch-icon, then /favicon.ico.
    private func candidates(_ domain: String) async -> [URL] {
        var out: [URL] = []
        if let home = URL(string: "https://\(domain)/"), let (data, _) = try? await URLSession.shared.data(from: home) {
            let html = String(decoding: data.prefix(200_000), as: UTF8.self)
            if let rx = try? NSRegularExpression(pattern: "<link[^>]+rel=[\"'][^\"']*icon[^\"']*[\"'][^>]*>", options: .caseInsensitive) {
                for m in rx.matches(in: html, range: NSRange(html.startIndex..., in: html)) {
                    guard let r = Range(m.range, in: html) else { continue }
                    let tag = String(html[r])
                    if let h = tag.range(of: "href=[\"']([^\"']+)[\"']", options: .regularExpression) {
                        let raw = tag[h].dropFirst(6).dropLast()
                        if let u = URL(string: String(raw), relativeTo: home)?.absoluteURL, !u.absoluteString.hasSuffix(".svg") { out.append(u) }
                    }
                }
            }
        }
        if let u = URL(string: "https://\(domain)/apple-touch-icon.png") { out.append(u) }
        if let u = URL(string: "https://\(domain)/favicon.ico") { out.append(u) }
        return out
    }

    /// "https://www.YouTube.com/shorts x" -> "www.youtube.com"; anything that is not a plain host -> "".
    static func host(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let r = s.range(of: "://") { s = String(s[r.upperBound...]) }
        s = String(s.prefix { $0 != "/" && $0 != "?" && $0 != "#" && $0 != ":" })
        let ok = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyz0123456789.-")
        guard !s.isEmpty, s.unicodeScalars.allSatisfy({ ok.contains($0) }), URL(string: "https://\(s)/") != nil else { return "" }
        return s
    }
}

struct SiteIcon: View {
    let domain: String
    var size: CGFloat = 16
    @State private var image: NSImage?
    var body: some View {
        Group {
            if let image { Image(nsImage: image).resizable().interpolation(.high) }
            else { Image(systemName: "globe").resizable().foregroundStyle(.secondary).padding(1) }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.22))
        .task(id: domain) { image = await FaviconCache.shared.icon(for: domain) }
    }
}

struct AppIcon: View {
    let bundleID: String
    var size: CGFloat = 16
    var body: some View {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            Image(nsImage: NSWorkspace.shared.icon(forFile: url.path)).resizable().frame(width: size, height: size)
        } else {
            Image(systemName: "app").resizable().foregroundStyle(.secondary).frame(width: size, height: size)
        }
    }
}

/// "YouTube - Google Chrome" → "YouTube": drop the browser's name from tab titles.
func cleanWindowTitle(_ t: String, app: String) -> String {
    for sep in [" - ", " — ", " – "] {
        for suffix in [app, "Brave", "Google Chrome", "Safari", "Microsoft Edge", "Arc"] where t.hasSuffix(sep + suffix) {
            return String(t.dropLast((sep + suffix).count))
        }
    }
    return t
}
