import AppKit
import CryptoKit
import Foundation
import Observation
import SystemConfiguration

// iPhone sync through a folder the user picks (usually in iCloud Drive). The contract is ios/SYNC.md:
// tasks.json and sessions.json are merged both ways, summary.json and the prayer files go Mac → iPhone.
// No server, no account: iCloud Drive carries the files between the devices.

/// Item that can be merged between the Mac and the iPhone's copy (tasks, focus sessions).
protocol SyncItem: Identifiable, Codable, Equatable where ID == UUID {
    var updatedAt: Date? { get }
}

extension TaskItem: SyncItem {}
extension FocusSession: SyncItem {}

/// Three-way merge, the same rules as the iPhone (ios/Waqti/Sync/SyncMerge.swift, table in ios/SYNC.md).
/// `base` holds a fingerprint of each item as it was in the folder after the last sync, so we can tell
/// which side really changed it. An edit never loses to a delete; when both sides edited, the newer wins.
enum SyncMerge {
    static func fingerprint<T: Encodable>(_ item: T) -> String {
        let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys
        guard let d = try? enc.encode(item) else { return "" }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    /// Fingerprint of the item's content, without `updatedAt`.
    static func contentFingerprint<T: SyncItem>(_ item: T) -> String {
        guard var obj = (try? JSONSerialization.jsonObject(with: JSONEncoder().encode(item))) as? [String: Any] else { return fingerprint(item) }
        obj.removeValue(forKey: "updatedAt")
        guard let d = try? JSONSerialization.data(withJSONObject: obj, options: .sortedKeys) else { return "" }
        return SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
    }

    /// `local` = this Mac, `remote` = the folder's copy (written by the iPhone or by us last time).
    static func merge<T: SyncItem>(local: [T], localFileDate: Date,
                                   remote: [T], remoteFileDate: Date,
                                   base: [UUID: String], deletedHere: Set<UUID>) -> [T] {
        let remoteByID = Dictionary(remote.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let localIDs = Set(local.map(\.id))
        var out: [T] = []
        for l in local {
            let lf = contentFingerprint(l)
            let lChanged = base[l.id].map { $0 != lf } ?? true
            if let r = remoteByID[l.id] {
                let rf = contentFingerprint(r)
                if rf == lf { out.append(l.updatedAt != nil ? l : r); continue }
                let rChanged = base[r.id].map { $0 != rf } ?? true
                if lChanged && !rChanged { out.append(l); continue }
                if rChanged && !lChanged { out.append(r); continue }
                let lt = l.updatedAt ?? localFileDate
                let rt = r.updatedAt ?? remoteFileDate
                out.append(rt > lt ? r : l)
            } else if base[l.id] != nil && !lChanged {
                continue // deleted on the iPhone
            } else {
                out.append(l) // new here, or edited here (an edit beats a delete)
            }
        }
        for r in remote where !localIDs.contains(r.id) {
            if deletedHere.contains(r.id) { continue }
            if let b = base[r.id], b == contentFingerprint(r) { continue } // deleted on this Mac
            out.append(r) // new on the iPhone (or edited there after we deleted it)
        }
        return out
    }

    static func base<T: SyncItem>(of items: [T]) -> [UUID: String] {
        Dictionary(items.map { ($0.id, contentFingerprint($0)) }, uniquingKeysWith: { a, _ in a })
    }

    /// tasks.json: tasks merged item by item; projects and views from the side that changed last,
    /// keeping every project name present on either side.
    static func mergeTasks(local: TaskStore.File, localDate: Date, remote: TaskStore.File, remoteDate: Date,
                           base: [UUID: String], deletedHere: Set<UUID>) -> TaskStore.File {
        let tasks = merge(local: local.tasks, localFileDate: localDate, remote: remote.tasks, remoteFileDate: remoteDate,
                          base: base, deletedHere: deletedHere)
        let remoteNewer = remoteDate > localDate
        var out = TaskStore.File(tasks: tasks,
                                 projects: remoteNewer ? remote.projects : local.projects,
                                 views: remoteNewer ? remote.views : local.views)
        if out.views.isEmpty { out.views = local.views.isEmpty ? remote.views : local.views }
        for p in local.projects + remote.projects where !out.projects.contains(p) { out.projects.append(p) }
        return out
    }

    static func mergeSessions(local: [FocusSession], localDate: Date, remote: [FocusSession], remoteDate: Date,
                              base: [UUID: String], deletedHere: Set<UUID>) -> [FocusSession] {
        merge(local: local, localFileDate: localDate, remote: remote, remoteFileDate: remoteDate,
              base: base, deletedHere: deletedHere).sorted { $0.start < $1.start }
    }
}

/// summary.json: today's tracked time, read by the iPhone.
struct SyncSummary: Codable, Equatable {
    struct App: Codable, Equatable { var name: String; var bundleID: String; var seconds: Double }
    struct Site: Codable, Equatable { var domain: String; var seconds: Double }
    var version = 1
    var day: String
    var generatedAt = Date()
    var device: String?
    var total: Double
    var apps: [App]
    var sites: [Site]

    static func make(events: [ActivityEvent], day: Date, device: String?) -> SyncSummary {
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        return SyncSummary(day: f.string(from: day), device: device,
                           total: ActivitySummary.total(events),
                           apps: ActivitySummary.applications(events).prefix(20).map { .init(name: $0.title, bundleID: $0.bundleID ?? $0.id, seconds: $0.duration) },
                           sites: ActivitySummary.websites(events).prefix(20).map { .init(domain: $0.title, seconds: $0.duration) })
    }
}

/// «المزامنة مع الآيفون»: the folder, the timer, and the file work.
@Observable
final class SyncFolder {
    private(set) var folderURL: URL?
    private(set) var lastSync: Date? { didSet { UserDefaults.standard.set(lastSync, forKey: "sync.lastSync") } }
    private(set) var status: String?
    private(set) var busy = false
    /// «عبر شبكة Wi-Fi»: the local network sync (LANSyncServer.swift).
    let lan = LANSyncServer()

    @ObservationIgnored private weak var tasks: TaskStore?
    @ObservationIgnored private weak var focus: FocusStore?
    @ObservationIgnored private weak var tracker: ActivityTracker?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var soon: DispatchWorkItem?
    @ObservationIgnored private var pendingRounds = 0
    @ObservationIgnored private var started = false

    private let pathKey = "sync.folderPath"
    private let baseTasksKey = "sync.baseTasks", baseSessionsKey = "sync.baseSessions"
    static let interval: TimeInterval = 120

    /// ~/Library/Mobile Documents/com~apple~CloudDocs (iCloud Drive), if iCloud Drive is on.
    static var iCloudDrive: URL? {
        let u = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Mobile Documents/com~apple~CloudDocs", isDirectory: true)
        return FileManager.default.fileExists(atPath: u.path) ? u : nil
    }
    static var suggestedFolder: URL? { iCloudDrive?.appendingPathComponent("Waqti", isDirectory: true) }

    init() {
        lastSync = UserDefaults.standard.object(forKey: "sync.lastSync") as? Date
        if let p = UserDefaults.standard.string(forKey: pathKey) { folderURL = URL(fileURLWithPath: p, isDirectory: true) }
    }

    /// Short path for the settings: "iCloud Drive/Waqti" instead of the full Mobile Documents path.
    var displayPath: String {
        guard let u = folderURL else { return "" }
        if let drive = Self.iCloudDrive?.path, u.path.hasPrefix(drive) { return "iCloud Drive" + u.path.dropFirst(drive.count) }
        return (u.path as NSString).abbreviatingWithTildeInPath
    }

    // MARK: Start, folder choice

    func start(tasks: TaskStore, focus: FocusStore, log: PrayerLogStore, tracker: ActivityTracker) {
        guard !started else { return }
        lan.start(tasks: tasks, focus: focus, log: log, tracker: tracker)
        started = true
        self.tasks = tasks; self.focus = focus; self.tracker = tracker
        tasks.onLocalChange = { [weak self] in self?.syncSoon(after: 10) }
        focus.onLocalChange = { [weak self] in self?.syncSoon(after: 10) }
        timer = Timer.scheduledTimer(withTimeInterval: Self.interval, repeats: true) { [weak self] _ in self?.sync() }
        NotificationCenter.default.addObserver(forName: NSApplication.willTerminateNotification, object: nil, queue: .main) { [weak self] _ in self?.sync() }
        sync()
    }

    /// Uses iCloud Drive/Waqti, creating it if needed.
    func useSuggestedFolder() {
        guard let u = Self.suggestedFolder else { return }
        do {
            try FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
            setFolder(u)
        } catch {
            status = String(localized: "تعذّرت المزامنة: \(error.localizedDescription)")
        }
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.message = String(localized: "اختر المجلد الذي سيقرأ منه الآيفون (مثلًا iCloud Drive/Waqti).")
        panel.prompt = String(localized: "اختيار")
        panel.directoryURL = folderURL ?? Self.suggestedFolder ?? Self.iCloudDrive
        if panel.runModal() == .OK, let u = panel.url { setFolder(u) }
    }

    func setFolder(_ url: URL) {
        UserDefaults.standard.set(url.path, forKey: pathKey)
        folderURL = url
        // A new folder: forget what the old one contained.
        UserDefaults.standard.removeObject(forKey: baseTasksKey)
        UserDefaults.standard.removeObject(forKey: baseSessionsKey)
        lastSync = nil
        status = nil
        sync()
    }

    func unlink() {
        UserDefaults.standard.removeObject(forKey: pathKey)
        folderURL = nil; lastSync = nil; status = nil
    }

    func syncSoon(after seconds: TimeInterval) {
        soon?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.sync() }
        soon = w
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: w)
    }

    // MARK: Sync

    /// Reads the folder, merges, writes locally and (only if different) into the folder.
    func sync() {
        guard let folder = folderURL, !busy, let tasks, let focus else { return }
        busy = true
        defer { busy = false }
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDir), isDir.boolValue else {
            status = String(localized: "المجلد غير موجود. اختره من جديد."); return
        }
        var waiting = false
        var problems: [String] = []
        // After a few rounds, a file that is downloaded but maybe not the latest version is used anyway.
        let acceptStale = pendingRounds >= 3
        do {
            switch try read(folder, "tasks.json", acceptStale: acceptStale) {
            case .pending: waiting = true
            case .missing:
                if let d = TaskStore.encode(tasks.file) { try write(folder, "tasks.json", d) }
                setBase(SyncMerge.base(of: tasks.file.tasks), baseTasksKey)
            case let .file(data, date):
                if let remote = try? JSONDecoder().decode(TaskStore.File.self, from: data) {
                    let local = tasks.file
                    let merged = SyncMerge.mergeTasks(local: local, localDate: tasks.lastLocalChange, remote: remote, remoteDate: date,
                                                      base: base(baseTasksKey), deletedHere: tasks.deletedIDs)
                    if merged != local { tasks.replace(with: merged) }
                    if merged != remote, let d = TaskStore.encode(merged) { try write(folder, "tasks.json", d) }
                    setBase(SyncMerge.base(of: merged.tasks), baseTasksKey)
                } else {
                    problems.append(String(localized: "الملف \("tasks.json") في المجلد غير مقروء، فلم يُكتب فوقه."))
                }
            }

            switch try read(folder, "sessions.json", acceptStale: acceptStale) {
            case .pending: waiting = true
            case .missing:
                if let d = FocusStore.encode(focus.sessions) { try write(folder, "sessions.json", d) }
                setBase(SyncMerge.base(of: focus.sessions), baseSessionsKey)
            case let .file(data, date):
                if let remote = try? JSONDecoder().decode([FocusSession].self, from: data) {
                    let local = focus.sessions
                    let merged = SyncMerge.mergeSessions(local: local, localDate: focus.lastLocalChange, remote: remote, remoteDate: date,
                                                         base: base(baseSessionsKey), deletedHere: focus.deletedIDs)
                    if merged != local { focus.replace(with: merged) }
                    if merged != remote, let d = FocusStore.encode(merged) { try write(folder, "sessions.json", d) }
                    setBase(SyncMerge.base(of: merged), baseSessionsKey)
                } else {
                    problems.append(String(localized: "الملف \("sessions.json") في المجلد غير مقروء، فلم يُكتب فوقه."))
                }
            }

            try writeSummary(folder)
            // Prayer times and log: copies of the Mac's files (the iPhone does not write them back).
            for name in ["prayer-months.json", "prayer-log.json"] {
                let src = PrayerStore.defaultFolder.appendingPathComponent(name)
                guard let d = try? Data(contentsOf: src) else { continue }
                if case let .file(old, _) = try read(folder, name, acceptStale: true), old == d { continue }
                try write(folder, name, d)
            }
        } catch {
            status = String(localized: "تعذّرت المزامنة: \(error.localizedDescription)")
            return
        }

        if waiting {
            pendingRounds += 1
            status = String(localized: "بعض الملفات ما زالت تُنزَّل من iCloud. ستُعاد المزامنة بعد قليل.")
            syncSoon(after: 15)
            return
        }
        pendingRounds = 0
        lastSync = Date()
        status = problems.isEmpty ? nil : problems.joined(separator: "\n")
    }

    private func writeSummary(_ folder: URL) throws {
        let day = Calendar.current.startOfDay(for: Date())
        let events = (try? tracker?.db?.events(from: day, to: Date())) ?? []
        let s = SyncSummary.make(events: events, day: day, device: Self.deviceName)
        try write(folder, "summary.json", try JSONEncoder().encode(s))
    }

    /// The Mac's name from System Settings › Sharing (fast, unlike Host.current()).
    private static let deviceName: String? = SCDynamicStoreCopyComputerName(nil, nil) as String?

    private func base(_ key: String) -> [UUID: String] {
        let d = UserDefaults.standard.dictionary(forKey: key) as? [String: String] ?? [:]
        return Dictionary(d.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
    }

    private func setBase(_ b: [UUID: String], _ key: String) {
        UserDefaults.standard.set(Dictionary(b.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { a, _ in a }), forKey: key)
    }

    // MARK: Coordinated file access (iCloud Drive may not have downloaded a file yet)

    enum ReadResult { case missing, pending, file(Data, Date) }

    /// A file still in the cloud (an `.name.icloud` placeholder, or a dataless file) is asked for and
    /// reported as `.pending`, so we never write over the iPhone's copy before reading it.
    func read(_ folder: URL, _ name: String, acceptStale: Bool) throws -> ReadResult {
        let fm = FileManager.default
        let url = folder.appendingPathComponent(name)
        if !fm.fileExists(atPath: url.path) {
            let placeholder = folder.appendingPathComponent("." + name + ".icloud")
            guard fm.fileExists(atPath: placeholder.path) else { return .missing }
            try? fm.startDownloadingUbiquitousItem(at: url)
            return .pending
        }
        let v = try? url.resourceValues(forKeys: [.isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        if v?.isUbiquitousItem == true, let st = v?.ubiquitousItemDownloadingStatus, st != .current {
            try? fm.startDownloadingUbiquitousItem(at: url)
            if st == .notDownloaded || !acceptStale { return .pending }
        }
        var result: ReadResult = .missing
        var coordError: NSError?
        var readError: Error?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordError) { u in
            do {
                let d = try Data(contentsOf: u)
                let date = (try? u.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                result = .file(d, date)
            } catch { readError = error }
        }
        if let e = coordError {
            if e.domain == NSCocoaErrorDomain && (e.code == NSFileReadNoSuchFileError || e.code == NSFileNoSuchFileError) { return .missing }
            throw e
        }
        if let readError { throw readError }
        return result
    }

    func write(_ folder: URL, _ name: String, _ data: Data) throws {
        let url = folder.appendingPathComponent(name)
        var coordError: NSError?
        var writeError: Error?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordError) { u in
            do { try data.write(to: u, options: .atomic) } catch { writeError = error }
        }
        if let coordError { throw coordError }
        if let writeError { throw writeError }
    }
}
