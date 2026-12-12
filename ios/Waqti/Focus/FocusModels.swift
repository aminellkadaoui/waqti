import Foundation
import Observation

/// iPhone copy of the Mac's focus session types (Sources/Waqt/Focus/FocusModels.swift).
/// The stored fields and their names are the same, so sessions.json is read and written by both apps.
/// The iPhone cannot see other apps, so here a session is a timer + the person's own review;
/// work apps/sites/keywords are kept as they came from the Mac.

/// Same as Sources/Waqt/Blocking/BlockModels.swift (only what sessions.json needs).
struct BlockedApp: Codable, Hashable, Identifiable {
    var bundleID: String
    var name: String
    var id: String { bundleID }
}

struct FocusSession: Codable, Identifiable, Hashable {
    var id = UUID()
    var title: String
    var taskID: UUID? = nil
    var start: Date
    var plannedEnd: Date
    var endedAt: Date? = nil

    var workApps: [BlockedApp] = []
    var workSites: [String] = []
    var keywords: [String] = []
    var excludedSites: [String]? = nil
    var blockDistractions = true

    var rating: Int? = nil           // 1…5
    var distraction: Distraction? = nil
    var note: String = ""
    /// iPhone addition, for sync (optional: the Mac ignores it).
    var updatedAt: Date? = nil

    enum Distraction: String, Codable, CaseIterable { case none, little, lot
        var title: String { switch self { case .none: String(localized: "لا"); case .little: String(localized: "قليلًا"); case .lot: String(localized: "كثيرًا") } }
    }

    var end: Date { endedAt ?? plannedEnd }
    var isRunning: Bool { endedAt == nil && Date() < plannedEnd }
}

@Observable
final class FocusStore {
    var sessions: [FocusSession] = [] { didSet { save() } }
    var reviewing: FocusSession?
    var showStart = false
    var startTitle = ""
    var startTaskID: UUID?

    private let url: URL
    private var loading = false

    private(set) var lastLocalChange: Date {
        get { UserDefaults.standard.object(forKey: "sessionsLastLocalChange") as? Date ?? .distantPast }
        set { UserDefaults.standard.set(newValue, forKey: "sessionsLastLocalChange") }
    }
    var deletedIDs: Set<UUID> {
        get { Set((UserDefaults.standard.stringArray(forKey: "sessionsDeletedIDs") ?? []).compactMap(UUID.init)) }
        set { UserDefaults.standard.set(newValue.map(\.uuidString), forKey: "sessionsDeletedIDs") }
    }

    init(folder: URL = PrayerStore.defaultFolder) {
        url = folder.appendingPathComponent("sessions.json")
        loading = true
        if let d = try? Data(contentsOf: url), let s = try? JSONDecoder().decode([FocusSession].self, from: d) { sessions = s }
        loading = false
    }

    static func encode(_ s: [FocusSession]) -> Data? { try? JSONEncoder().encode(s) }

    private func save() {
        guard !loading else { return }
        lastLocalChange = Date()
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.encode(sessions)?.write(to: url, options: .atomic)
    }

    func replace(with s: [FocusSession]) {
        loading = true
        sessions = s
        loading = false
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Self.encode(sessions)?.write(to: url, options: .atomic)
    }

    var running: FocusSession? { sessions.last { $0.isRunning } }

    func start(title: String, minutes: Int) {
        if let r = running { finish(r.id) ; reviewing = nil }
        var s = FocusSession(title: title, taskID: startTaskID, start: Date(), plannedEnd: Date().addingTimeInterval(TimeInterval(minutes * 60)))
        // Start from the last session's work definition (filled on the Mac), like the Mac's start sheet.
        if let last = sessions.last { s.workApps = last.workApps; s.workSites = last.workSites; s.keywords = last.keywords }
        s.blockDistractions = false
        s.updatedAt = Date()
        sessions.append(s)
        startTitle = ""; startTaskID = nil
        Notifier.scheduleFocusEnd(s)
    }

    func finish(_ id: UUID) {
        guard let i = sessions.firstIndex(where: { $0.id == id }) else { return }
        if sessions[i].endedAt == nil {
            sessions[i].endedAt = min(Date(), sessions[i].plannedEnd)
            sessions[i].updatedAt = Date()
        }
        Notifier.cancelFocus()
        reviewing = sessions[i]
    }

    func saveReview(_ s: FocusSession) {
        var s = s
        s.updatedAt = Date()
        if let i = sessions.firstIndex(where: { $0.id == s.id }) { sessions[i] = s }
        reviewing = nil
    }

    func delete(_ id: UUID) {
        deletedIDs.insert(id)
        sessions.removeAll { $0.id == id }
    }

    /// A session that reached its end while the app was closed goes to review.
    func checkEnded() {
        if reviewing == nil, let s = sessions.last(where: { $0.endedAt == nil && Date() >= $0.plannedEnd }) { finish(s.id) }
    }
}
