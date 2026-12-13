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
