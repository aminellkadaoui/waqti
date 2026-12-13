import Foundation

/// A link short enough for a chip: no scheme or «www.», and anything long cut in the middle
/// («app.notion.com/p/02-d78…f2atab»), so the chip's ✕ always stays on screen. The full link goes in the tooltip.
func shortLink(_ s: String, max: Int = 34) -> String {
    var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
    for p in ["https://", "http://"] where t.lowercased().hasPrefix(p) { t = String(t.dropFirst(p.count)) }
    if t.lowercased().hasPrefix("www.") { t = String(t.dropFirst(4)) }
    if t.hasSuffix("/") { t = String(t.dropLast()) }
    guard t.count > max else { return t }
    let host = String(t.split(separator: "/").first ?? Substring(t))
    if host.count >= max - 4 { return String(host.prefix(max - 1)) + "…" }
    let room = max - host.count - 2
    let rest = String(t.dropFirst(host.count + 1))
    let head = rest.prefix(room / 2), tail = rest.suffix(room - room / 2)
    return host + "/" + head + "…" + tail
}

/// A chip's label for an activity title: a title that is (or starts with) a link shows the short link,
/// so a chip never grows wider than the window («https://app.notion.com/p/02-d78…(4) 02 | Notion» → «app.notion.com/p/02…»).
func chipLabel(_ title: String, max: Int = 34) -> String {
    let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
    if let r = t.range(of: "://") ?? (t.hasPrefix("www.") ? t.startIndex..<t.startIndex : nil) {
        let start = t[..<r.lowerBound].lastIndex(of: " ").map { t.index(after: $0) } ?? t.startIndex
        let url = t[start...].split(separator: " ").first.map(String.init) ?? t
        return shortLink(url, max: max)
    }
    return t.count > max + 8 ? String(t.prefix(max + 7)) + "…" : t
}
