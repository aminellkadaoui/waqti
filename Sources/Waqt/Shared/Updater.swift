import AppKit
import Foundation
import Observation
import SwiftUI

// Update checks (recommended; forced only for a release marked `<!-- critical -->`). The only request is a plain GET of the public
// GitHub release list of aminellkadaoui/waqti (`releases?per_page=10`) with User-Agent "Waqti-Updater":
// no tracking, no identifiers, no extra data. The list gives the newest version and the notes of every
// version the user skipped. «تحديث الآن» downloads Waqti-macOS.zip from the release.

/// `1.2.3` / `v1.2.3` / `1.2` (missing parts are 0). A suffix like `-beta` is ignored.
struct SemVer: Comparable, Hashable, CustomStringConvertible {
    let major: Int, minor: Int, patch: Int

    init?(_ text: String) {
        var s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if s.hasPrefix("v") || s.hasPrefix("V") { s.removeFirst() }
        if let cut = s.firstIndex(where: { $0 == "-" || $0 == "+" }) { s = String(s[..<cut]) }
        let parts = s.split(separator: ".", omittingEmptySubsequences: false)
        guard (1...3).contains(parts.count) else { return nil }
        var n: [Int] = []
        for p in parts {
            guard let v = Int(p), v >= 0 else { return nil }
            n.append(v)
        }
        while n.count < 3 { n.append(0) }
        major = n[0]; minor = n[1]; patch = n[2]
    }

    static func < (a: SemVer, b: SemVer) -> Bool { (a.major, a.minor, a.patch) < (b.major, b.minor, b.patch) }
    var description: String { "\(major).\(minor).\(patch)" }
}

/// The parts of GitHub's `releases/latest` response the app uses.
struct GitHubRelease: Decodable, Equatable {
    struct Asset: Decodable, Equatable {
        let name: String
        let browserDownloadURL: URL
        let size: Int?
        enum CodingKeys: String, CodingKey { case name, size, browserDownloadURL = "browser_download_url" }
    }

    let tagName: String
    let name: String?
    let body: String?
    let htmlURL: URL
    let draft: Bool?
    let prerelease: Bool?
    let assets: [Asset]

    enum CodingKeys: String, CodingKey {
        case name, body, draft, prerelease, assets
        case tagName = "tag_name", htmlURL = "html_url"
    }

    static let macAssetName = "Waqti-macOS.zip"

    /// `v0.2.7` → `0.2.7`.
    var version: String { SemVer(tagName)?.description ?? tagName }

    /// The Mac zip: exactly `Waqti-macOS.zip`, else any `.zip` whose name mentions macOS.
    var macAsset: Asset? {
        assets.first { $0.name == Self.macAssetName }
            ?? assets.first { $0.name.lowercased().contains("macos") && $0.name.lowercased().hasSuffix(".zip") }
    }

    static func decode(_ data: Data) throws -> GitHubRelease { try JSONDecoder().decode(GitHubRelease.self, from: data) }
    static func decodeList(_ data: Data) throws -> [GitHubRelease] { try JSONDecoder().decode([GitHubRelease].self, from: data) }

    var isPublished: Bool { draft != true && prerelease != true }
}

/// Pure decisions, kept apart for the unit tests.
enum UpdateLogic {
    static func isNewer(_ remote: String, than current: String) -> Bool {
        guard let r = SemVer(remote), let c = SemVer(current) else { return false }
        return r > c
    }

    /// Offer `remote` when it is newer than the running version and the user did not skip it
    /// (skipping 1.2.0 hides 1.2.0 only; 1.2.1 is offered again).
    static func shouldOffer(remote: String, current: String, skipped: String?) -> Bool {
        guard isNewer(remote, than: current) else { return false }
        if let skipped, let s = SemVer(skipped), let r = SemVer(remote), r <= s { return false }
        return true
    }

    static func shouldOffer(_ release: GitHubRelease, current: String, skipped: String?) -> Bool {
        release.isPublished && release.macAsset != nil
            && shouldOffer(remote: release.version, current: current, skipped: skipped)
    }

    /// The newest published release that has a Mac zip (the list from GitHub is not always in version order).
    static func newest(_ releases: [GitHubRelease]) -> GitHubRelease? {
        releases.filter { $0.isPublished && $0.macAsset != nil && SemVer($0.tagName) != nil }
            .max { SemVer($0.tagName)! < SemVer($1.tagName)! }
    }

    /// Every published release newer than the running version, newest first: their notes are shown together.
    static func newer(_ releases: [GitHubRelease], than current: String) -> [GitHubRelease] {
        releases.filter { $0.isPublished && isNewer($0.version, than: current) }
            .sorted { SemVer($0.tagName)! > SemVer($1.tagName)! }
    }

    /// The release of exactly this version («ما الجديد» after updating).
    static func release(_ releases: [GitHubRelease], version: String) -> GitHubRelease? {
        guard let v = SemVer(version) else { return nil }
        return releases.first { $0.isPublished && SemVer($0.tagName) == v }
    }

    /// «ما الجديد» once per new version. `seen` is the last version the user ran; a fresh install
    /// (not onboarded yet) shows nothing, an install from before this setting existed counts as an update.
    static func shouldShowWhatsNew(seen: String?, current: String, onboarded: Bool) -> Bool {
        guard let seen else { return onboarded }
        return isNewer(current, than: seen)
    }

    /// A release body that contains `<!-- critical -->` (any case, spaces inside allowed) is a required update:
    /// the popup hides «لاحقًا» and «تخطَّ هذه النسخة», and a skipped version is offered again.
    static func isCritical(_ body: String?) -> Bool {
        guard let body else { return false }
        return body.range(of: #"<!--\s*critical\s*-->"#, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Critical when any published release newer than the running version is marked critical
    /// (someone on 0.2.20 must still take 0.2.27 if 0.2.25 was critical).
    static func isCritical(_ releases: [GitHubRelease], current: String) -> Bool {
        newer(releases, than: current).contains { isCritical($0.body) }
    }

    /// The whole decision for one check: the release to offer (nil = nothing) and whether it is required.
    /// `skipped` is ignored for a critical update and for «تحقّق الآن» (`manual`).
    static func offer(_ releases: [GitHubRelease], current: String, skipped: String?, manual: Bool) -> (release: GitHubRelease, critical: Bool)? {
        guard let top = newest(releases) else { return nil }
        let critical = isCritical(releases, current: current)
        guard shouldOffer(top, current: current, skipped: manual || critical ? nil : skipped) else { return nil }
        return (top, critical)
    }
}

@Observable @MainActor
final class Updater {
    static let shared = Updater()

    nonisolated static let releasesURL = URL(string: "https://api.github.com/repos/aminellkadaoui/waqti/releases?per_page=10")!
    static let releasesPage = URL(string: "https://github.com/aminellkadaoui/waqti/releases/latest")!
    nonisolated static let bundleID = "app.waqt.mac"
    nonisolated static let userAgent = "Waqti-Updater"
    private static let autoKey = "updates.autoCheck", skippedKey = "updates.skippedVersion"
    private static let seenKey = "updates.lastSeenVersion"

    enum Phase: Equatable {
        case idle, checking, upToDate
        case downloading(Double)
        case installing
        /// Downloaded, but the app can't replace itself where it is: the new copy was shown in Finder.
        case manual(URL)
        case failed(String)
    }

    /// A newer release the user did not skip (shown as the blue banner).
    var available: GitHubRelease?
    /// A release newer than this one is marked `<!-- critical -->`: no «لاحقًا», no skip, the popup can't be dismissed.
    var critical = false
    /// Notes of every release newer than the running one (several when versions were skipped), newest first.
    var notes: [ReleaseNotesEntry] = []
    var showPopup = false

    /// «ما الجديد في وقتي X.Y.Z»: the notes of the running version.
    var whatsNew: ReleaseNotesEntry?
    var showWhatsNew = false
    var loadingWhatsNew = false
    var whatsNewError: String?
    var phase: Phase = .idle
    var lastChecked: Date?

    var autoCheck: Bool = UserDefaults.standard.object(forKey: Updater.autoKey) as? Bool ?? true {
        didSet { UserDefaults.standard.set(autoCheck, forKey: Self.autoKey) }
    }
    var skippedVersion: String? {
        get { UserDefaults.standard.string(forKey: Self.skippedKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.skippedKey) }
    }

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0"
    }

    private var started = false
    private var timer: Timer?

    private init() {
        // `--fake-update 9.9.9` (hidden): pretend that version is out, to look at the popup. No network.
        // `--fake-notes` (hidden) adds a categorized sample body, and a second skipped version to merge.
        // `--fake-whats-new` (hidden) shows «ما الجديد» for the running version with the sample notes.
        let a = CommandLine.arguments
        let sample = a.contains("--fake-notes")
        if let i = a.firstIndex(of: "--fake-update"), i + 1 < a.count {
            var r = Self.fakeRelease(a[i + 1], sample: sample)
            // `--fake-critical` (hidden): the same popup for a release marked `<!-- critical -->`.
            if a.contains("--fake-critical") { r = GitHubRelease(tagName: r.tagName, name: r.name, body: Self.criticalMarker + "\n" + (r.body ?? ""), htmlURL: r.htmlURL, draft: false, prerelease: false, assets: r.assets) }
            critical = UpdateLogic.isCritical(r.body)
            available = r
            var list = [r]
            if sample, let v = SemVer(a[i + 1]), v.patch > 0 {
                list.append(Self.fakeRelease("\(v.major).\(v.minor).\(v.patch - 1)", sample: true, older: true))
            }
            notes = ReleaseNotes.entries(UpdateLogic.newer(list, than: Self.currentVersion), languageCode: AppLanguage.code)
            showPopup = true
        }
        if a.contains("--fake-whats-new") {
            whatsNew = ReleaseNotes.entry(version: Self.currentVersion, body: Self.sampleBody, languageCode: AppLanguage.code)
            showWhatsNew = true
        }
    }

    static let criticalMarker = "<!-- critical -->"

    /// At launch: first check after 5 s, then every 6 hours (when the setting is on). «لاحقًا» only closes the
    /// popup: the next launch asks again.
    func start() {
        guard !started else { return }
        started = true
        guard !AppDelegate.snapshotRun, available == nil, whatsNew == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in
            Task { await self?.whatsNewAtLaunch() }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { [weak self] in
            Task { await self?.check(manual: false) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(manual: false) }
        }
    }

    /// `manual`: «تحقّق الآن» in Settings (shows the result, ignores the automatic setting).
    func check(manual: Bool) async {
        if !manual && !autoCheck { return }
        if case .downloading = phase { return }
        if phase == .installing || phase == .checking { return }
        phase = .checking
        do {
            let list = try await Self.fetchReleases()
            lastChecked = .now
            // «تحقّق الآن» shows a skipped version again (the user asked); so does a critical update.
            if let (release, required) = UpdateLogic.offer(list, current: Self.currentVersion, skipped: skippedVersion, manual: manual) {
                let isNew = available?.tagName != release.tagName || required != critical
                available = release
                critical = required
                notes = ReleaseNotes.entries(UpdateLogic.newer(list, than: Self.currentVersion), languageCode: AppLanguage.code)
                phase = .idle
                if isNew || manual { showPopup = true }
            } else {
                available = nil
                critical = false
                notes = []
                phase = manual ? .upToDate : .idle
            }
        } catch {
            phase = manual ? .failed(String(localized: "تعذّر الاتصال بـ GitHub. تحقّق من الإنترنت وحاول مرة أخرى.")) : .idle
        }
    }

    /// GET `releases?per_page=10` (the only API request the app makes).
    nonisolated static func fetchReleases() async throws -> [GitHubRelease] {
        var req = URLRequest(url: releasesURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
        req.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, resp) = try await session.data(for: req)
        guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
        return try GitHubRelease.decodeList(data)
    }

    // MARK: «ما الجديد»

    /// First launch of a new version: show its notes once. Offline: try again at the next launch.
    /// With automatic checks off, nothing is fetched (the button in Settings still works).
    private func whatsNewAtLaunch() async {
        let d = UserDefaults.standard, current = Self.currentVersion
        guard UpdateLogic.shouldShowWhatsNew(seen: d.string(forKey: Self.seenKey), current: current,
                                             onboarded: d.bool(forKey: "onboarded")) else {
            d.set(current, forKey: Self.seenKey); return
        }
        guard autoCheck else { d.set(current, forKey: Self.seenKey); return }
        guard let list = try? await Self.fetchReleases() else { return }
        d.set(current, forKey: Self.seenKey)
        guard let r = UpdateLogic.release(list, version: current) else { return }
        let e = ReleaseNotes.entry(version: r.version, body: r.body, languageCode: AppLanguage.code)
        guard !e.isEmpty, !showPopup else { return }
        whatsNew = e
        showWhatsNew = true
    }

    /// «ما الجديد» in Settings › التحديثات.
    func openWhatsNew() async {
        guard !loadingWhatsNew else { return }
        if whatsNew != nil { showWhatsNew = true; return }
        loadingWhatsNew = true
        whatsNewError = nil
        defer { loadingWhatsNew = false }
        do {
            let list = try await Self.fetchReleases()
            guard let r = UpdateLogic.release(list, version: Self.currentVersion) else {
                whatsNewError = String(localized: "لا توجد ملاحظات لهذا الإصدار على GitHub."); return
            }
            let e = ReleaseNotes.entry(version: r.version, body: r.body, languageCode: AppLanguage.code)
            guard !e.isEmpty else { whatsNewError = String(localized: "لا توجد ملاحظات لهذا الإصدار على GitHub."); return }
            whatsNew = e
            showWhatsNew = true
        } catch {
            whatsNewError = String(localized: "تعذّر الاتصال بـ GitHub. تحقّق من الإنترنت وحاول مرة أخرى.")
        }
    }

    var currentReleasePage: URL {
        URL(string: "https://github.com/aminellkadaoui/waqti/releases/tag/v\(Self.currentVersion)") ?? Self.releasesPage
    }

    /// Closes the popup for now; the next launch (or «عرض التحديث») shows it again. Not for a critical update.
    func later() { guard !critical else { return }; showPopup = false; if case .failed = phase { phase = .idle } }

    func skip() {
        guard !critical else { return }
        if let v = available?.version { skippedVersion = v }
        available = nil
        notes = []
        showPopup = false
        phase = .idle
    }

    func openReleasePage() { NSWorkspace.shared.open(available?.htmlURL ?? Self.releasesPage) }

    // MARK: Install

    func install() async {
        guard let release = available else { return }
        guard let asset = release.macAsset else {
            phase = .failed(String(localized: "لم نجد ملف الماك في هذا الإصدار.")); return
        }
        if AppDelegate.snapshotRun || CommandLine.arguments.contains("--fake-update") { phase = .downloading(0.42); return }
        phase = .downloading(0)
        let fm = FileManager.default
        let work = fm.temporaryDirectory.appendingPathComponent("Waqti-update-\(release.version)-\(UUID().uuidString.prefix(6))")
        do {
            try fm.createDirectory(at: work, withIntermediateDirectories: true)
            let zip = work.appendingPathComponent(GitHubRelease.macAssetName)
            do {
                try await Self.download(asset.browserDownloadURL, to: zip) { p in
                    Task { @MainActor in if case .downloading = self.phase { self.phase = .downloading(p) } }
                }
            } catch { throw UpdateError.download }
            phase = .installing
            let unpacked = work.appendingPathComponent("unpacked")
            guard Self.run("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path]) == 0 else { throw UpdateError.unzip }
            guard let newApp = Self.findApp(in: unpacked) else { throw UpdateError.unzip }
            guard let b = Bundle(url: newApp), b.bundleIdentifier == Self.bundleID,
                  let v = b.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String,
                  SemVer(v) == SemVer(release.version) else { throw UpdateError.mismatch }
            _ = Self.run("/usr/bin/xattr", ["-dr", "com.apple.quarantine", newApp.path])

            let current = Bundle.main.bundleURL
            guard Self.canReplace(current) else {
                phase = .manual(try Self.handOver(newApp, version: release.version))
                return
            }
            // Copy next to the running app first (same volume), then swap in one step.
            let staging = current.deletingLastPathComponent().appendingPathComponent(".Waqti-update-\(release.version).app")
            try? fm.removeItem(at: staging)
            guard Self.run("/usr/bin/ditto", [newApp.path, staging.path]) == 0 else { throw UpdateError.replace }
            do { _ = try fm.replaceItemAt(current, withItemAt: staging) }
            catch { try? fm.removeItem(at: staging); throw UpdateError.replace }
            try? fm.removeItem(at: work)
            relaunch(current)
        } catch let e as UpdateError {
            phase = .failed(e.message)
        } catch {
            phase = .failed(UpdateError.replace.message)
        }
    }

    /// A tiny detached shell waits for this process to end, then opens the new copy; the app really quits.
    private func relaunch(_ app: URL) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/sh")
        p.arguments = ["-c", "while kill -0 \"$2\" 2>/dev/null; do sleep 0.2; done; sleep 1; open -n \"$1\"",
                       "sh", app.path, String(ProcessInfo.processInfo.processIdentifier)]
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { phase = .failed(UpdateError.replace.message); return }
        AppDelegate.reallyQuit = true
        AppDelegate.relaunching = true
        NSApp.terminate(nil)
    }

    enum UpdateError: Error {
        case download, unzip, mismatch, replace
        var message: String {
            switch self {
            case .download: String(localized: "تعذّر تنزيل التحديث. تحقّق من الإنترنت وحاول مرة أخرى.")
            case .unzip: String(localized: "تعذّر فك ضغط ملف التحديث.")
            case .mismatch: String(localized: "الملف الذي نُزّل لا يطابق وقتي (المعرّف أو رقم الإصدار مختلف)، لذلك لم يُثبَّت.")
            case .replace: String(localized: "تعذّر استبدال التطبيق. يمكنك تثبيت الإصدار الجديد يدويًا من صفحة الإصدار.")
            }
        }
    }

    /// In place only for a real bundle in /Applications or ~/Applications that we may write to
    /// (not a translocated copy, not `swift run`).
    nonisolated static func canReplace(_ app: URL) -> Bool {
        let path = app.standardizedFileURL.path
        guard path.hasSuffix(".app"), !path.contains("/AppTranslocation/") else { return false }
        let parent = app.deletingLastPathComponent().standardizedFileURL.path
        let home = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Applications").path
        guard parent == "/Applications" || parent == home else { return false }
        return FileManager.default.isWritableFile(atPath: parent) && FileManager.default.isWritableFile(atPath: path)
    }

    /// Fallback: put the new copy in ~/Downloads/«Waqti X.Y.Z» and show it in Finder.
    private static func handOver(_ newApp: URL, version: String) throws -> URL {
        let fm = FileManager.default
        let base = fm.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? fm.temporaryDirectory
        let folder = base.appendingPathComponent("Waqti \(version)")
        try? fm.removeItem(at: folder)
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let dest = folder.appendingPathComponent("Waqti.app")
        guard run("/usr/bin/ditto", [newApp.path, dest.path]) == 0 else { throw UpdateError.replace }
        NSWorkspace.shared.activateFileViewerSelecting([dest])
        return dest
    }

    nonisolated static func findApp(in folder: URL) -> URL? {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return items.first { $0.lastPathComponent == "Waqti.app" } ?? items.first { $0.pathExtension == "app" }
    }

    @discardableResult
    nonisolated static func run(_ tool: String, _ args: [String]) -> Int32 {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: tool)
        p.arguments = args
        p.standardOutput = FileHandle.nullDevice; p.standardError = FileHandle.nullDevice
        do { try p.run() } catch { return -1 }
        p.waitUntilExit()
        return p.terminationStatus
    }

    /// No cookies, no cache, no stored credentials.
    nonisolated static let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.httpAdditionalHeaders = ["User-Agent": userAgent]
        return URLSession(configuration: c)
    }()

    nonisolated static func download(_ url: URL, to dest: URL, progress: @escaping @Sendable (Double) -> Void) async throws {
        try await withCheckedThrowingContinuation { (cont: CheckedContinuation<Void, Error>) in
            let d = DownloadDelegate(dest: dest, progress: progress, done: { cont.resume(with: $0) })
            let c = URLSessionConfiguration.ephemeral
            c.httpAdditionalHeaders = ["User-Agent": userAgent]
            let s = URLSession(configuration: c, delegate: d, delegateQueue: nil)
            s.downloadTask(with: url).resume()
            s.finishTasksAndInvalidate()
        }
    }

    static func fakeRelease(_ version: String, sample: Bool = false, older: Bool = false) -> GitHubRelease {
        let plain = "- تحسينات في شاشة الصلاة.\n- إصلاح أخطاء صغيرة في التتبع.\n\n**Improvements** to the Prayer screen and small tracking fixes."
        return GitHubRelease(
            tagName: "v\(version)", name: "وقتي \(version)",
            body: sample ? (older ? sampleOlderBody : sampleBody) : plain,
            htmlURL: releasesPage, draft: false, prerelease: false,
            assets: [.init(name: GitHubRelease.macAssetName, browserDownloadURL: URL(string: "https://example.invalid/Waqti-macOS.zip")!, size: 3_800_000)])
    }

    /// Sample notes in the release format (for `--fake-notes` / `--fake-whats-new` snapshots only).
    static let sampleBody = """
    ## ✨ جديد
    - شاشة «ما الجديد» بعد كل تحديث.
    - ملخص ملوّن لأنواع التغييرات في نافذة التحديث.
    ## 🛠️ إصلاحات
    - إشعار الاستعداد لا يتكرر بعد الأذان.
    - الرسوم البيانية تظهر كاملة في الشاشات الصغيرة.
    - حفظ ترتيب المهام بعد إعادة التشغيل.
    ## ⚡ تحسينات
    - فتح شاشة الإحصائيات أسرع.
    ---
    ## ✨ New
    - A «What's new» screen after every update.
    - A coloured summary of the kinds of changes in the update popup.
    ## 🛠️ Fixes
    - The get-ready notice no longer repeats after the adhan.
    - Charts show in full on small screens.
    - Task order is kept after a restart.
    ## ⚡ Improvements
    - The Stats screen opens faster.
    """

    static let sampleOlderBody = """
    ## 🔁 تغييرات
    - زر «تحقّق الآن» انتقل إلى قسم التحديثات في الإعدادات.
    ---
    ## 🔁 Changes
    - «Check now» moved to the Updates section of Settings.
    """
}

private final class DownloadDelegate: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let dest: URL
    let progress: @Sendable (Double) -> Void
    var done: ((Result<Void, Error>) -> Void)?

    init(dest: URL, progress: @escaping @Sendable (Double) -> Void, done: @escaping (Result<Void, Error>) -> Void) {
        self.dest = dest; self.progress = progress; self.done = done
    }

    private func finish(_ r: Result<Void, Error>) { done?(r); done = nil }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
        guard totalBytesExpectedToWrite > 0 else { return }
        progress(Double(totalBytesWritten) / Double(totalBytesExpectedToWrite))
    }

    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
        guard (downloadTask.response as? HTTPURLResponse)?.statusCode == 200 else { finish(.failure(URLError(.badServerResponse))); return }
        do {
            try? FileManager.default.removeItem(at: dest)
            try FileManager.default.moveItem(at: location, to: dest)
            finish(.success(()))
        } catch { finish(.failure(error)) }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
        finish(error.map { .failure($0) } ?? .failure(URLError(.unknown)))
    }
}

// MARK: Views

/// The popup «تحديث جديد متاح»: «تحديث الآن» (default), «لاحقًا» and «تخطَّ هذه النسخة»; a critical
/// release shows «هذا تحديث ضروري» and only «تحديث الآن».
struct UpdatePopup: View {
    @Environment(\.closePopup) private var closePopup
    private var updater: Updater { .shared }

    var body: some View {
        let r = updater.available
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 28)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("تحديث جديد متاح").font(Typo.heading(20))
                    Text("وقتي \(r?.version ?? "") · الإصدار الحالي: \(Updater.currentVersion)").font(.caption).foregroundStyle(.secondary)
                }
            }
            if updater.critical {
                Label("هذا تحديث ضروري. ثبّته الآن ليستمر وقتي في العمل كما يجب. بياناتك تبقى كما هي.", systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            } else {
                Text("ليس إلزاميًا، لكنه يمنحك تجربة أفضل. بياناتك تبقى كما هي.").foregroundStyle(.secondary)
            }
            if !entries.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text("ما الجديد").font(.headline)
                    ReleaseNotesBox(entries: entries)
                }
            }
            status
            HStack {
                if !updater.critical {
                    Button("تخطَّ هذه النسخة") { updater.skip(); closePopup?() }.disabled(busy)
                }
                Spacer()
                if !updater.critical {
                    Button("لاحقًا") { updater.later(); closePopup?() }.keyboardShortcut(.cancelAction).disabled(busy)
                }
                Button("تحديث الآن") { Task { await updater.install() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(busy)
            }
        }
        .padding(22)
        .frame(width: 480)
    }

    /// Notes of all versions newer than this one; the release alone when the list is missing.
    private var entries: [ReleaseNotesEntry] {
        if !updater.notes.isEmpty { return updater.notes }
        guard let r = updater.available else { return [] }
        let e = ReleaseNotes.entry(version: r.version, body: r.body, languageCode: AppLanguage.code)
        return e.isEmpty ? [] : [e]
    }

    private var busy: Bool {
        switch updater.phase {
        case .downloading, .installing: true
        default: false
        }
    }

    @ViewBuilder private var status: some View {
        switch updater.phase {
        case .downloading(let p):
            VStack(alignment: .leading, spacing: 4) {
                ProgressView(value: p)
                Text("جارٍ التنزيل… \(Int(p * 100))٪").font(.caption).foregroundStyle(.secondary).monospacedDigit()
            }
        case .installing:
            HStack(spacing: 8) { ProgressView().controlSize(.small); Text("جارٍ التثبيت…").foregroundStyle(.secondary) }
        case .manual:
            VStack(alignment: .leading, spacing: 6) {
                Text("لا يستطيع وقتي تحديث نفسه في مكانه الحالي. فتحنا لك المجلد الذي فيه الإصدار الجديد: انقل Waqti.app إلى مجلد التطبيقات (Applications) واستبدل القديم، ثم افتحه.")
                    .fixedSize(horizontal: false, vertical: true)
                Button("افتح صفحة الإصدار") { updater.openReleasePage() }.buttonStyle(.link)
            }
        case .failed(let msg):
            VStack(alignment: .leading, spacing: 6) {
                Text(msg).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                Button("افتح صفحة الإصدار") { updater.openReleasePage() }.buttonStyle(.link)
            }
        default:
            EmptyView()
        }
    }

}

/// «ما الجديد في وقتي X.Y.Z»: once after an update, or from Settings › التحديثات.
struct WhatsNewPopup: View {
    @Environment(\.closePopup) private var closePopup
    private var updater: Updater { .shared }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "sparkles").font(.system(size: 26)).foregroundStyle(Color.accentColor)
                Text("ما الجديد في وقتي \(updater.whatsNew?.version ?? Updater.currentVersion)").font(Typo.heading(20))
            }
            if let e = updater.whatsNew { ReleaseNotesBox(entries: [e], maxHeight: 340) }
            HStack {
                Button("افتح صفحة الإصدار") { NSWorkspace.shared.open(updater.currentReleasePage) }.buttonStyle(.link)
                Spacer()
                Button("حسنًا") { closePopup?() }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction)
            }
        }
        .padding(22)
        .frame(width: 480)
    }
}

/// The small blue banner (sidebar and menu-bar card). Tapping it opens the popup.
struct UpdateBanner: View {
    var onOpen: () -> Void = { Updater.shared.showPopup = true }
    private var updater: Updater { .shared }

    var body: some View {
        if let r = updater.available {
            Button(action: onOpen) {
                HStack(spacing: 8) {
                    Image(systemName: "arrow.down.circle.fill")
                    Text("تحديث جديد متاح: وقتي \(r.version)").font(.callout.weight(.medium)).lineLimit(2)
                    Spacer(minLength: 0)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 10).padding(.vertical, 8)
                .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 8))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("ليس إلزاميًا، لكنه يمنحك تجربة أفضل.")
        }
    }
}

/// Settings › «التحديثات».
struct UpdateSettings: View {
    private var updater: Updater { .shared }

    var body: some View {
        @Bindable var u = Updater.shared
        LabeledContent("الإصدار الحالي") { Text(Updater.currentVersion).monospacedDigit() }
        Toggle("التحقق من التحديثات تلقائيًا", isOn: $u.autoCheck)
        HStack {
            Button("تحقّق الآن") { Task { await updater.check(manual: true) } }
                .disabled(updater.phase == .checking)
            if updater.phase == .checking { ProgressView().controlSize(.small) }
            Spacer()
            if updater.loadingWhatsNew { ProgressView().controlSize(.small) }
            Button("ما الجديد") { Task { await updater.openWhatsNew() } }.disabled(updater.loadingWhatsNew)
            if updater.available != nil { Button("عرض التحديث") { updater.showPopup = true } }
        }
        if let err = updater.whatsNewError { Text(err).foregroundStyle(.orange) }
        switch updater.phase {
        case .upToDate: Text("لديك أحدث إصدار.").foregroundStyle(.secondary)
        case .failed(let msg): Text(msg).foregroundStyle(.orange)
        default: EmptyView()
        }
        Text("يسأل وقتي GitHub عن آخر إصدار عند التشغيل ثم كل 6 ساعات، دون إرسال أي بيانات عنك.")
            .foregroundStyle(.secondary)
    }
}
