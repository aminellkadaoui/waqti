import Foundation
import Observation

/// Per-prayer calendar options (what the event looks like).
struct PrayerEventOptions: Codable, Hashable {
    var enabled: Bool
    var durationMinutes: Int
    var alertMinutesBefore: Int?   // nil = no alert
}

struct PrayerSettings: Codable, Hashable {
    var options: [String: PrayerEventOptions] = Dictionary(uniqueKeysWithValues: Prayer.allCases.map {
        ($0.rawValue, PrayerEventOptions(enabled: $0.isPrayer, durationMinutes: $0 == .sunrise ? 5 : 20, alertMinutesBefore: $0.isPrayer ? 5 : nil))
    })
    var calendarID: String? = nil
    var markBusy: Bool = true

    func options(for p: Prayer) -> PrayerEventOptions {
        options[p.rawValue] ?? PrayerEventOptions(enabled: p.isPrayer, durationMinutes: 20, alertMinutesBefore: 5)
    }
}

/// Keeps imported months and prayer settings in ~/Library/Application Support/Waqt. Local only, no server.
@Observable
final class PrayerStore {
    var months: [PrayerMonth] = [] { didSet { if feedsWorkDay { feedWorkDay() } } }
    /// Only the app's own store sets where the day begins (WorkDay); test and helper stores don't.
    @ObservationIgnored var feedsWorkDay = false { didSet { if feedsWorkDay { feedWorkDay() } } }
    func feedWorkDay() { WorkDay.setFajr(occurrences().filter { $0.prayer == .fajr }.map(\.date)) }
    var settings = PrayerSettings() { didSet { save() } }
    var lastError: String?
    /// Automatic refresh state (not saved): drives the red «times run out soon» banner.
    var refreshing = false
    var refreshFailed = false

    private let folder: URL

    init(folder: URL = PrayerStore.defaultFolder) {
        self.folder = folder
        load()
    }

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Waqt", isDirectory: true)
    }

    private var monthsURL: URL { folder.appendingPathComponent("prayer-months.json") }
    private var settingsURL: URL { folder.appendingPathComponent("prayer-settings.json") }

    func load() {
        let dec = JSONDecoder()
        if let d = try? Data(contentsOf: monthsURL), let m = try? dec.decode([PrayerMonth].self, from: d) { months = m }
        if let d = try? Data(contentsOf: settingsURL), let s = try? dec.decode(PrayerSettings.self, from: d) { settings = s }
    }

    func save() {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let enc = JSONEncoder(); enc.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? enc.encode(months).write(to: monthsURL, options: .atomic)
        try? enc.encode(settings).write(to: settingsURL, options: .atomic)
    }

    /// Adds a month; days already known are replaced by the new file (the newest sheet wins).
    @discardableResult
    func importFile(_ url: URL) throws -> PrayerMonth {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        let text = try String(contentsOf: url, encoding: .utf8)
        let month = try PrayerFile.parse(text)
        add(month)
        return month
    }

    func add(_ month: PrayerMonth) {
        let newIDs = Set(month.days.map(\.id))
        for i in months.indices { months[i].days.removeAll { newIDs.contains($0.id) } }
        months.removeAll { $0.days.isEmpty }
        months.append(month)
        months.sort { ($0.days.first?.id ?? "") < ($1.days.first?.id ?? "") }
        save()
    }

    func remove(_ month: PrayerMonth) {
        months.removeAll { $0.id == month.id }
        save()
    }

    // MARK: Lookups

    struct Occurrence: Identifiable, Hashable {
        var prayer: Prayer
        var date: Date
        var city: String
        var id: String { "\(prayer.rawValue)@\(date.timeIntervalSince1970)" }
    }

    /// All prayer instants from the imported sheets, sorted.
    func occurrences(includeSunrise: Bool = false) -> [Occurrence] {
        months.flatMap { m in
            m.days.flatMap { d in
                Prayer.allCases.filter { includeSunrise || $0.isPrayer }.compactMap { p in
                    m.date(of: p, on: d).map { Occurrence(prayer: p, date: $0, city: m.city) }
                }
            }
        }.sorted { $0.date < $1.date }
    }

    func next(after now: Date = Date()) -> Occurrence? {
        occurrences().first { $0.date > now }
    }

    /// True when an imported month has this day.
    func covers(_ date: Date = Date()) -> Bool {
        let id = PrayerDay(date: Calendar.current.dateComponents([.year, .month, .day], from: date), times: [:]).id
        return months.contains { $0.days.contains { $0.id == id } }
    }

    enum Alert { case missing, endingSoon }

    /// Red banner: no times for today, or they end within 3 days and cannot be refreshed automatically.
    func alert(now: Date = Date()) -> Alert? {
        if !covers(now) { return .missing }
        #if os(macOS)
        let automatic = PrayerSource.current?.isAutomatic == true
        #else
        let automatic = false // PrayerSource.swift is Mac-only; the iPhone shares this file
        #endif
        if daysCovered(from: now) <= 3, refreshFailed || !automatic { return .endingSoon }
        return nil
    }

    /// Days left before the imported times run out (to remind the user to import next month).
    func daysCovered(from now: Date = Date()) -> Int {
        guard let last = occurrences().last?.date else { return 0 }
        return max(0, Calendar.current.dateComponents([.day], from: now, to: last).day ?? 0)
    }
}
