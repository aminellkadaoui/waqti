import Foundation

/// «ماذا فعلت أثناء غيابك؟» with several activities: the away period split into contiguous rows
/// (prayer, then rest, then food…), each with its own start and end inside the period.
struct AwayPlan: Equatable {
    struct Item: Identifiable, Equatable {
        var id = UUID()
        var name: String
        var start: Date
        var end: Date
        var note = ""
        /// The prayer occurrence this row is for (`PrayerStore.Occurrence.id`), if any.
        var prayerID: String?
        var duration: TimeInterval { end.timeIntervalSince(start) }
    }

    /// One saved manual entry.
    struct Entry: Equatable {
        var name: String
        var start: Date
        var end: Date
        var note: String
    }

    let period: AwayPeriod
    private(set) var items: [Item] = []
    /// Shortest a row can get when its edges are moved.
    static let minLength: TimeInterval = 60

    init(period: AwayPeriod) { self.period = period }

    func contains(_ name: String) -> Bool { items.contains { $0.name == name } }

    /// Adds an activity at the end and splits the whole period evenly again, in the order selected.
    mutating func add(_ name: String, prayerID: String? = nil) {
        guard !contains(name) else { return }
        items.append(Item(name: name, start: period.start, end: period.end, prayerID: prayerID))
        splitEvenly()
    }

    mutating func remove(_ name: String) {
        items.removeAll { $0.name == name }
        splitEvenly()
    }

    /// Selecting a chip again removes it.
    mutating func toggle(_ name: String, prayerID: String? = nil) {
        if contains(name) { remove(name) } else { add(name, prayerID: prayerID) }
    }

    mutating func setNote(_ note: String, for id: Item.ID) {
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].note = note }
    }

    /// Equal parts of the period, boundaries on whole minutes (the last row ends at the period's end).
    mutating func splitEvenly() {
        guard !items.isEmpty else { return }
        let total = period.end.timeIntervalSince(period.start)
        let n = items.count
        for i in items.indices {
            items[i].start = i == 0 ? period.start : items[i - 1].end
            items[i].end = i == n - 1 ? period.end : period.start.addingTimeInterval((total * Double(i + 1) / Double(n) / 60).rounded() * 60)
        }
    }

    /// Moves the start of row `i`. Row 0's start stays inside the period; other rows share the edge with the row before.
    mutating func setStart(_ i: Int, to date: Date) {
        guard items.indices.contains(i) else { return }
        let lo = i == 0 ? period.start : items[i - 1].start.addingTimeInterval(Self.minLength)
        let hi = items[i].end.addingTimeInterval(-Self.minLength)
        guard lo <= hi else { return }
        let d = min(max(date, lo), hi)
        items[i].start = d
        if i > 0 { items[i - 1].end = d }
    }

    /// Moves the end of row `i`. The last row's end stays inside the period; other rows share the edge with the row after.
    mutating func setEnd(_ i: Int, to date: Date) {
        guard items.indices.contains(i) else { return }
        let lo = items[i].start.addingTimeInterval(Self.minLength)
        let hi = i == items.count - 1 ? period.end : items[i + 1].end.addingTimeInterval(-Self.minLength)
        guard lo <= hi else { return }
        let d = min(max(date, lo), hi)
        items[i].end = d
        if i < items.count - 1 { items[i + 1].start = d }
    }

    /// ±5 min on a row: moves its end (taking from or giving to the next row); the last row moves its start instead.
    mutating func adjust(_ i: Int, by seconds: TimeInterval) {
        guard items.indices.contains(i) else { return }
        if i < items.count - 1 { setEnd(i, to: items[i].end.addingTimeInterval(seconds)) }
        else { setStart(i, to: items[i].start.addingTimeInterval(-seconds)) }
    }

    /// The entries «إضافة» saves: one per row, each with its own note and the shared note.
    /// Nothing selected: one entry for the whole period.
    func entries(sharedNote: String, fallbackName: String) -> [Entry] {
        let shared = sharedNote.trimmingCharacters(in: .whitespacesAndNewlines)
        func note(_ own: String) -> String {
            [own.trimmingCharacters(in: .whitespacesAndNewlines), shared].filter { !$0.isEmpty }.joined(separator: " · ")
        }
        if items.isEmpty { return [Entry(name: fallbackName, start: period.start, end: period.end, note: shared)] }
        return items.filter { $0.end > $0.start }.map { Entry(name: $0.name, start: $0.start, end: $0.end, note: note($0.note)) }
    }
}

extension ActivityEvent {
    /// What older versions wrote as the title of every hand-added entry (in the language of the time).
    static let legacyManualTitles: Set<String> = ["أُضيف يدويًا", "Added manually", "Ajouté manuellement", "Añadido manualmente"]

    /// The note of a hand-added away entry (stored in `title`); nil when there is none
    /// (old entries carry «أُضيف يدويًا» there instead of a note).
    var manualNote: String? {
        guard bundleID == ActivityLabels.manualBundle else { return nil }
        let t = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return t.isEmpty || Self.legacyManualTitles.contains(t) ? nil : t
    }
}
