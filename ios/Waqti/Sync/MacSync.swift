import Foundation
import Observation

/// What the Mac writes into summary.json: today's tracked time (see ios/SYNC.md).
struct MacSummary: Codable, Equatable {
    struct App: Codable, Equatable, Identifiable { var name: String; var bundleID: String; var seconds: Double; var id: String { bundleID } }
    struct Site: Codable, Equatable, Identifiable { var domain: String; var seconds: Double; var id: String { domain } }
    var version: Int
    var day: String            // "2026-12-12", the Mac's local day
    var generatedAt: Date
    var device: String?
    var total: Double          // seconds
    var apps: [App]
    var sites: [Site]

    var isToday: Bool {
        let f = DateFormatter(); f.dateFormat = "yyyy-MM-dd"; f.locale = Locale(identifier: "en_US_POSIX")
        return day == f.string(from: Date())
    }
}

/// «من الماك»: free sync through a folder in iCloud Drive (no server). The user picks the folder once;
/// a security-scoped bookmark keeps access. Reads summary.json, merges tasks.json and sessions.json
/// both ways, and can import prayer-months.json / prayer-log.json.
@Observable
final class MacSync {
    var folderName: String?
    var summary: MacSummary?
    var lastSync: Date? { didSet { UserDefaults.standard.set(lastSync, forKey: "sync.lastSync") } }
    var status: String?
    var busy = false
    var hasPrayerMonths = false

    private var folderURL: URL?
    private let bookmarkKey = "sync.folderBookmark"
    /// «عبر شبكة Wi-Fi» (MacLink.swift).
    let link = MacLink()

    init() {
        lastSync = UserDefaults.standard.object(forKey: "sync.lastSync") as? Date
        resolveBookmark()
    }

    var isLinked: Bool { folderURL != nil }
    /// Linked by Wi-Fi or through the iCloud folder.
    var isConnected: Bool { isLinked || link.isPaired }

    /// Everything: the Wi-Fi link (if paired) and the iCloud folder (if chosen).
    @MainActor
    func syncAll(tasks: TaskStore, focus: FocusStore, log: PrayerLogStore) async {
        sync(tasks: tasks, focus: focus, log: log)
        guard link.isPaired else { return }
        await link.sync(tasks: tasks, focus: focus, log: log)
        if let s = link.summary, summary.map({ s.generatedAt >= $0.generatedAt }) ?? true { summary = s }
        if link.prayerMonths != nil { hasPrayerMonths = true }
    }

    // MARK: Folder

    private func resolveBookmark() {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return }
        var stale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [], relativeTo: nil, bookmarkDataIsStale: &stale) else {
            status = String(localized: "تعذّر الوصول إلى المجلد. اختره من جديد."); return
        }
        folderURL = url
        folderName = url.lastPathComponent
        if stale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let fresh = try? url.bookmarkData() { UserDefaults.standard.set(fresh, forKey: bookmarkKey) }
        }
    }

    func setFolder(_ url: URL) {
        guard url.startAccessingSecurityScopedResource() else { status = String(localized: "تعذّر الوصول إلى المجلد. اختره من جديد."); return }
        defer { url.stopAccessingSecurityScopedResource() }
        do {
            let data = try url.bookmarkData()
            UserDefaults.standard.set(data, forKey: bookmarkKey)
            folderURL = url
            folderName = url.lastPathComponent
            // A new folder: forget what the old one contained.
            for k in ["sync.baseTasks", "sync.baseSessions"] { UserDefaults.standard.removeObject(forKey: k) }
            lastSync = nil
            status = nil
        } catch {
            status = error.localizedDescription
        }
    }

    func unlink() {
        UserDefaults.standard.removeObject(forKey: bookmarkKey)
        folderURL = nil; folderName = nil; lastSync = nil
        if !link.isPaired { summary = nil; hasPrayerMonths = false }
    }

    // MARK: Sync

    func sync(tasks: TaskStore, focus: FocusStore, log: PrayerLogStore) {
        guard let folder = folderURL, !busy else { return }
        busy = true
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() }; busy = false }
        do {
            // Summary (read only)
            if let (d, _) = try read(folder, "summary.json") {
                summary = try JSONDecoder().decode(MacSummary.self, from: d)
            }
            try syncTasks(folder, tasks)
            try syncSessions(folder, focus)
            if let (d, _) = try read(folder, "prayer-log.json"), let m = try? JSONDecoder().decode([String: Bool].self, from: d) {
                log.merge(m)
            }
            hasPrayerMonths = (try? read(folder, "prayer-months.json")) != nil
            lastSync = Date()
            status = nil
        } catch {
            status = String(localized: "تعذّرت المزامنة: \(error.localizedDescription)")
        }
    }

    /// Fingerprints of the items as they were in the folder after the last sync (for the 3-way merge).
    private func base(_ key: String) -> [UUID: String] {
        let d = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return Dictionary(d.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
    }
    private func setBase(_ b: [UUID: String], _ key: String) {
        UserDefaults.standard.set(Dictionary(b.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { a, _ in a }), forKey: key)
    }

    private func syncTasks(_ folder: URL, _ store: TaskStore) throws {
        let local = store.file
        guard let (data, date) = try read(folder, "tasks.json") else {
            // Nothing on the Mac side yet: write ours.
            if let d = TaskStore.encode(local) { try write(folder, "tasks.json", d) }
            setBase(SyncMerge.base(of: local.tasks), "sync.baseTasks")
            return
        }
        let remote = try JSONDecoder().decode(TaskStore.File.self, from: data)
        let r = SyncMerge.merge(local: local.tasks, localFileDate: store.lastLocalChange,
                                remote: remote.tasks, remoteFileDate: date,
                                base: base("sync.baseTasks"), deletedHere: store.deletedIDs)
        // Projects and views come from whichever side changed last.
        let remoteNewer = date > store.lastLocalChange
        var merged = TaskStore.File(tasks: r.items,
                                    projects: remoteNewer ? remote.projects : local.projects,
                                    views: remoteNewer ? remote.views : local.views)
        for p in local.projects + remote.projects where !merged.projects.contains(p) { merged.projects.append(p) }
        if merged.tasks != local.tasks || merged.projects != local.projects || merged.views != local.views { store.replace(with: merged) }
        if merged.tasks != remote.tasks || merged.projects != remote.projects || merged.views != remote.views,
           let d = TaskStore.encode(merged) { try write(folder, "tasks.json", d) }
        setBase(SyncMerge.base(of: merged.tasks), "sync.baseTasks")
    }

    private func syncSessions(_ folder: URL, _ store: FocusStore) throws {
        let local = store.sessions
        guard let (data, date) = try read(folder, "sessions.json") else {
            if let d = FocusStore.encode(local) { try write(folder, "sessions.json", d) }
            setBase(SyncMerge.base(of: local), "sync.baseSessions")
            return
        }
        let remote = try JSONDecoder().decode([FocusSession].self, from: data)
        let r = SyncMerge.merge(local: local, localFileDate: store.lastLocalChange,
                                remote: remote, remoteFileDate: date,
                                base: base("sync.baseSessions"), deletedHere: store.deletedIDs)
        let merged = r.items.sorted { $0.start < $1.start }
        if merged != local { store.replace(with: merged) }
        if merged != remote, let d = FocusStore.encode(merged) { try write(folder, "sessions.json", d) }
        setBase(SyncMerge.base(of: merged), "sync.baseSessions")
    }

    /// Imports the Mac's prayer months (the newest sheet wins day by day, as on the Mac).
    func importPrayerMonths(into prayers: PrayerStore) -> Int {
        if link.prayerMonths != nil { return link.importPrayerMonths(into: prayers) }
        guard let folder = folderURL else { return 0 }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        guard let (d, _) = try? read(folder, "prayer-months.json"),
              let months = try? JSONDecoder().decode([PrayerMonth].self, from: d) else { return 0 }
        for m in months { prayers.add(m) }
        return months.count
    }

    // MARK: Coordinated file access (iCloud Drive may still be downloading a file)

    private func read(_ folder: URL, _ name: String) throws -> (Data, Date)? {
        let url = folder.appendingPathComponent(name)
        try? FileManager.default.startDownloadingUbiquitousItem(at: url)
        var result: (Data, Date)?
        var coordError: NSError?
        var readError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            guard FileManager.default.fileExists(atPath: u.path) else { return }
            do {
                let d = try Data(contentsOf: u)
                let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                result = (d, date)
            } catch { readError = error }
        }
        if let e = coordError {
            if e.domain == NSCocoaErrorDomain && (e.code == NSFileReadNoSuchFileError || e.code == NSFileNoSuchFileError) { return nil }
            throw e
        }
        if let readError { throw readError }
        return result
    }

    private func write(_ folder: URL, _ name: String, _ data: Data) throws {
        let url = folder.appendingPathComponent(name)
        var coordError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { u in
            do { try data.write(to: u, options: .atomic) } catch { writeError = error }
        }
        if let e = coordError { throw e }
        if let writeError { throw writeError }
    }
}
