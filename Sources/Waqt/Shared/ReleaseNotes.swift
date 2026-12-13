import Foundation
import SwiftUI

// Release notes from GitHub, sorted into «جديد / إصلاحات / تحسينات / تغييرات» (anything else: «ملاحظات»).
// The release body is Arabic first, then `---`, then English (see «Releasing» in CLAUDE.md):
//
//   ## ✨ جديد
//   - …
//   ## 🛠️ إصلاحات
//   - …
//   ---
//   ## ✨ New
//   - …

/// What a release line is about. The order here is the order on screen.
enum NoteKind: Int, CaseIterable, Comparable, Sendable {
    case new, fixes, improvements, changes, notes

    static func < (a: NoteKind, b: NoteKind) -> Bool { a.rawValue < b.rawValue }

    var emoji: String {
        switch self {
        case .new: "✨"
        case .fixes: "🛠️"
        case .improvements: "⚡"
        case .changes: "🔁"
        case .notes: "📝"
        }
    }

    var title: String {
        switch self {
        case .new: String(localized: "ميزات جديدة")
        case .fixes: String(localized: "إصلاحات")
        case .improvements: String(localized: "تحسينات")
        case .changes: String(localized: "تغييرات")
        case .notes: String(localized: "ملاحظات")
        }
    }

    /// «2 جديد», «1 تحسين», «3 إصلاحات».
    func countLabel(_ n: Int) -> String {
        switch self {
        case .new: String(localized: "\(n) جديد")
        case .fixes: n == 1 ? String(localized: "\(n) إصلاح") : String(localized: "\(n) إصلاحات")
        case .improvements: n == 1 ? String(localized: "\(n) تحسين") : String(localized: "\(n) تحسينات")
        case .changes: n == 1 ? String(localized: "\(n) تغيير") : String(localized: "\(n) تغييرات")
        case .notes: n == 1 ? String(localized: "\(n) ملاحظة") : String(localized: "\(n) ملاحظات")
        }
    }

    /// New = blue (the accent), fixes = green, improvements = purple, changes = orange.
    var color: Color {
        switch self {
        case .new: Color(red: 0x0A / 255, green: 0x84 / 255, blue: 0xFF / 255)
        case .fixes: .green
        case .improvements: .purple
        case .changes: .orange
        case .notes: .secondary
        }
    }
}

struct NoteSection: Equatable, Sendable {
    var kind: NoteKind
    var items: [String]
}

/// The notes of one version, already in the interface language.
struct ReleaseNotesEntry: Equatable, Identifiable, Sendable {
    let version: String
    let sections: [NoteSection]
    var id: String { version }
    var isEmpty: Bool { sections.allSatisfy { $0.items.isEmpty } }
}

enum ReleaseNotes {
    // MARK: Language parts

    /// Splits the body at the first `---` line (also `***` / `___`): `[before, after]`, or `[body]`.
    static func parts(_ body: String) -> [String] {
        let lines = body.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard let i = lines.firstIndex(where: isRule) else { return [body] }
        return [lines[..<i].joined(separator: "\n"), lines[(i + 1)...].joined(separator: "\n")]
    }

    /// The part for the interface: the Arabic one for Arabic, the other one for en/fr/es.
    /// Falls back to whatever part has text.
    static func localizedPart(_ body: String, languageCode: String) -> String {
        let ps = parts(body).filter { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        guard ps.count > 1 else { return ps.first ?? "" }
        let wantArabic = languageCode == "ar"
        return ps.first { isArabic($0) == wantArabic } ?? ps[0]
    }

    /// More Arabic letters than Latin ones.
    static func isArabic(_ s: String) -> Bool {
        var ar = 0, latin = 0
        for u in s.unicodeScalars {
            if (0x0600...0x06FF).contains(u.value) || (0x0750...0x077F).contains(u.value) { ar += 1 }
            else if (0x41...0x5A).contains(u.value) || (0x61...0x7A).contains(u.value) { latin += 1 }
        }
        return ar > latin
    }

    // MARK: Parsing

    /// Sections in the fixed order (new, fixes, improvements, changes, notes), empty ones dropped,
    /// the same heading twice merged.
    static func parse(_ text: String) -> [NoteSection] {
        var items: [NoteKind: [String]] = [:]
        var kind = NoteKind.notes
        var lastKind: NoteKind?
        // HTML comments (`<!-- critical -->`) are markers for the app, not notes.
        let clean = text.replacingOccurrences(of: #"<!--[\s\S]*?-->"#, with: "", options: .regularExpression)
        for raw in clean.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty || isRule(line) { continue }
            if let h = heading(line) {
                kind = h
                lastKind = nil
                continue
            }
            if let b = bulletText(line) {
                if !b.isEmpty { items[kind, default: []].append(b); lastKind = kind }
                continue
            }
            // An indented line right after a bullet continues it; any other text is its own line.
            if raw.hasPrefix("  ") || raw.hasPrefix("\t"), let k = lastKind, var list = items[k], !list.isEmpty {
                list[list.count - 1] += " " + line
                items[k] = list
            } else {
                items[kind, default: []].append(line)
                lastKind = kind
            }
        }
        return NoteKind.allCases.compactMap { k in
            guard let list = items[k], !list.isEmpty else { return nil }
            return NoteSection(kind: k, items: list)
        }
    }

    /// One release, in the interface language.
    static func entry(version: String, body: String?, languageCode: String) -> ReleaseNotesEntry {
        ReleaseNotesEntry(version: version, sections: parse(localizedPart(body ?? "", languageCode: languageCode)))
    }

    /// Several releases (newest first), each kept apart under its version.
    static func entries(_ releases: [GitHubRelease], languageCode: String) -> [ReleaseNotesEntry] {
        releases.map { entry(version: $0.version, body: $0.body, languageCode: languageCode) }.filter { !$0.isEmpty }
    }

    /// Totals for the summary row, in the fixed order: [(kind, count)].
    static func counts(_ entries: [ReleaseNotesEntry]) -> [(kind: NoteKind, count: Int)] {
        var c: [NoteKind: Int] = [:]
        for e in entries { for s in e.sections { c[s.kind, default: 0] += s.items.count } }
        return NoteKind.allCases.compactMap { k in c[k].map { (k, $0) } }
    }

    // MARK: Line kinds

    static func isRule(_ line: String) -> Bool {
        let t = line.trimmingCharacters(in: .whitespaces)
        guard t.count >= 3, let f = t.first, "-*_".contains(f) else { return false }
        return t.allSatisfy { $0 == f || $0 == " " }
    }

    /// `## ✨ جديد` → `.new`. A bold-only line (`**الجديد**`) counts only when it names a known group.
    static func heading(_ line: String) -> NoteKind? {
        if line.hasPrefix("#") {
            let text = line.drop { $0 == "#" }
            guard text.isEmpty || text.first == " " else { return nil }
            return kind(of: String(text)) ?? .notes
        }
        for m in ["**", "__"] where line.count > 4 {
            var t = line
            if t.hasSuffix(":") || t.hasSuffix("：") { t.removeLast() }
            if t.hasPrefix(m), t.hasSuffix(m) {
                let inner = t.dropFirst(2).dropLast(2)
                if !inner.contains("*"), let k = kind(of: String(inner)) { return k }
            }
        }
        return nil
    }

    /// The group a heading names (emoji or word, Arabic or English), or nil.
    static func kind(of heading: String) -> NoteKind? {
        if heading.contains("✨") || heading.contains("🆕") { return .new }
        if heading.contains("🛠") || heading.contains("🐛") || heading.contains("🐞") || heading.contains("🔧") { return .fixes }
        if heading.contains("⚡") || heading.contains("🚀") { return .improvements }
        if heading.contains("🔁") || heading.contains("🔄") { return .changes }
        let words = Set(normalized(heading).split(separator: " ").map(String.init))
        let table: [(NoteKind, [String])] = [
            (.fixes, ["اصلاحات", "الاصلاحات", "اصلاح", "fixes", "fix", "fixed", "bugfixes", "bug"]),
            (.improvements, ["تحسينات", "التحسينات", "تحسين", "improvements", "improvement", "improved"]),
            (.changes, ["تغييرات", "التغييرات", "تغيير", "changes", "change", "changed"]),
            (.new, ["جديد", "الجديد", "جديدة", "new", "features", "feature", "added"]),
        ]
        return table.first { !words.isDisjoint(with: $0.1) }?.0
    }

    /// Letters and spaces only, lowercased, Arabic hamza forms unified (إصلاحات → اصلاحات), no diacritics.
    static func normalized(_ s: String) -> String {
        var out = ""
        for ch in s.lowercased().replacingOccurrences(of: "’", with: "'") {
            switch ch {
            case "إ", "أ", "آ": out.append("ا")
            case _ where ch.unicodeScalars.allSatisfy({ (0x064B...0x065F).contains($0.value) || $0.value == 0x0640 }): continue
            case _ where ch.isLetter: out.append(ch)
            default: out.append(" ")
            }
        }
        return out.split(separator: " ").joined(separator: " ")
    }

    /// `- x`, `* x`, `+ x`, `• x`, `– x`, `1. x`, `1) x` → `x`.
    static func bulletText(_ line: String) -> String? {
        for m in ["- ", "* ", "+ ", "• ", "– ", "— "] where line.hasPrefix(m) {
            return String(line.dropFirst(m.count)).trimmingCharacters(in: .whitespaces)
        }
        if line == "-" || line == "*" || line == "•" { return "" }
        let digits = line.prefix { $0.isASCII && $0.isNumber }
        if !digits.isEmpty, digits.count <= 3 {
            let rest = line.dropFirst(digits.count)
            if rest.hasPrefix(". ") || rest.hasPrefix(") ") { return String(rest.dropFirst(2)).trimmingCharacters(in: .whitespaces) }
        }
        return nil
    }
}

// MARK: Views

/// «✨ 2 جديد · 🛠️ 3 إصلاحات · ⚡ 1 تحسين» as coloured pills.
struct ReleaseNotesSummary: View {
    let entries: [ReleaseNotesEntry]

    var body: some View {
        HStack(spacing: 6) {
            ForEach(ReleaseNotes.counts(entries), id: \.kind) { c in
                Text(verbatim: "\(c.kind.emoji) \(c.kind.countLabel(c.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(c.kind.color)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(c.kind.color.opacity(0.16), in: Capsule())
            }
        }
    }
}

/// The grouped lists: a coloured label per group, then its lines. With several versions, each has its own title.
struct ReleaseNotesList: View {
    let entries: [ReleaseNotesEntry]
    var showVersions: Bool { entries.count > 1 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            ForEach(entries) { e in
                VStack(alignment: .leading, spacing: 10) {
                    if showVersions {
                        Text("وقتي \(e.version)").font(.headline)
                    }
                    ForEach(e.sections, id: \.kind) { s in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(verbatim: "\(s.kind.emoji) \(s.kind.title)")
                                .font(.caption.weight(.bold))
                                .foregroundStyle(s.kind.color)
                                .padding(.horizontal, 8).padding(.vertical, 2)
                                .background(s.kind.color.opacity(0.16), in: Capsule())
                            ForEach(Array(s.items.enumerated()), id: \.offset) { _, item in
                                HStack(alignment: .firstTextBaseline, spacing: 6) {
                                    Circle().fill(s.kind.color).frame(width: 5, height: 5).alignmentGuide(.firstTextBaseline) { $0[.bottom] + 1 }
                                    Text(Self.inline(item)).fixedSize(horizontal: false, vertical: true)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                    }
                }
            }
        }
        .textSelection(.enabled)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Bold, links and code inside a line; plain text when it doesn't parse.
    static func inline(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
    }
}

/// Summary + lists in a box; short notes take their height, long ones scroll.
struct ReleaseNotesBox: View {
    let entries: [ReleaseNotesEntry]
    var maxHeight: CGFloat = 280
    @State private var contentHeight: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ReleaseNotesSummary(entries: entries)
            ScrollView {
                ReleaseNotesList(entries: entries)
                    .padding(.trailing, contentHeight > maxHeight ? 8 : 0)
                    .background(GeometryReader { g in
                        Color.clear.preference(key: NotesHeightKey.self, value: g.size.height)
                    })
            }
            .scrollDisabled(contentHeight <= maxHeight)
            .frame(height: min(max(contentHeight, 1), maxHeight))
            .onPreferenceChange(NotesHeightKey.self) { contentHeight = $0 }
            .padding(12)
            .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
        }
    }
}

private struct NotesHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
