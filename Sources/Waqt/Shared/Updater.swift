import AppKit
import Foundation
import Observation
import SwiftUI

// Update checks (recommended, never forced). The only request is a plain GET of the public
// GitHub "latest release" of aminellkadaoui/waqti with User-Agent "Waqti-Updater": no tracking,
// no identifiers, no extra data. «تحديث الآن» downloads Waqti-macOS.zip from the release.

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
        release.draft != true && release.prerelease != true && release.macAsset != nil
            && shouldOffer(remote: release.version, current: current, skipped: skipped)
    }
}

@Observable @MainActor
final class Updater {
    static let shared = Updater()

    static let latestURL = URL(string: "https://api.github.com/repos/aminellkadaoui/waqti/releases/latest")!
    static let releasesPage = URL(string: "https://github.com/aminellkadaoui/waqti/releases/latest")!
    nonisolated static let bundleID = "app.waqt.mac"
    nonisolated static let userAgent = "Waqti-Updater"
    private static let autoKey = "updates.autoCheck", skippedKey = "updates.skippedVersion"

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
    var showPopup = false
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
        let a = CommandLine.arguments
        if let i = a.firstIndex(of: "--fake-update"), i + 1 < a.count {
            available = Self.fakeRelease(a[i + 1])
            showPopup = true
        }
    }

    /// At launch: first check after 30 s, then every 12 hours (when the setting is on).
    func start() {
        guard !started else { return }
        started = true
        guard !AppDelegate.snapshotRun, available == nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            Task { await self?.check(manual: false) }
        }
        timer = Timer.scheduledTimer(withTimeInterval: 12 * 3600, repeats: true) { [weak self] _ in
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
            var req = URLRequest(url: Self.latestURL, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 30)
            req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
            req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
            let (data, resp) = try await Self.session.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            let release = try GitHubRelease.decode(data)
            lastChecked = .now
            // «تحقّق الآن» shows a skipped version again (the user asked).
            if UpdateLogic.shouldOffer(release, current: Self.currentVersion, skipped: manual ? nil : skippedVersion) {
                let isNew = available?.tagName != release.tagName
                available = release
                phase = .idle
                if isNew || manual { showPopup = true }
            } else {
                available = nil
                phase = manual ? .upToDate : .idle
            }
        } catch {
            phase = manual ? .failed(String(localized: "تعذّر الاتصال بـ GitHub. تحقّق من الإنترنت وحاول مرة أخرى.")) : .idle
        }
    }

    func later() { showPopup = false; if case .failed = phase { phase = .idle } }

    func skip() {
        if let v = available?.version { skippedVersion = v }
        available = nil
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

    static func fakeRelease(_ version: String) -> GitHubRelease {
        GitHubRelease(
            tagName: "v\(version)", name: "وقتي \(version)",
            body: "- تحسينات في شاشة الصلاة.\n- إصلاح أخطاء صغيرة في التتبع.\n\n**Improvements** to the Prayer screen and small tracking fixes.",
            htmlURL: releasesPage, draft: false, prerelease: false,
            assets: [.init(name: GitHubRelease.macAssetName, browserDownloadURL: URL(string: "https://example.invalid/Waqti-macOS.zip")!, size: 3_800_000)])
    }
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

/// The popup: friendly, never forced.
struct UpdatePopup: View {
    @Environment(\.closePopup) private var closePopup
    private var updater: Updater { .shared }

    var body: some View {
        let r = updater.available
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "arrow.down.circle.fill").font(.system(size: 28)).foregroundStyle(Color.accentColor)
                VStack(alignment: .leading, spacing: 2) {
                    Text("تحديث جديد متاح: وقتي \(r?.version ?? "")").font(Typo.heading(20))
                    Text("الإصدار الحالي: \(Updater.currentVersion)").font(.caption).foregroundStyle(.secondary)
                }
            }
            Text("ليس إلزاميًا، لكنه يمنحك تجربة أفضل.").foregroundStyle(.secondary)
            if let body = r?.body?.trimmingCharacters(in: .whitespacesAndNewlines), !body.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("ما الجديد").font(.headline)
                    // Short notes take only their height; long ones scroll inside 180 pt.
                    Group {
                        if body.count <= 420 && body.split(separator: "\n", omittingEmptySubsequences: false).count <= 8 {
                            notesText(body).fixedSize(horizontal: false, vertical: true)
                        } else {
                            ScrollView { notesText(body) }.frame(height: 180)
                        }
                    }
                    .padding(10)
                    .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                }
            }
            status
            HStack {
                Button("تخطّي هذا الإصدار") { updater.skip(); closePopup?() }.disabled(busy)
                Spacer()
                Button("لاحقًا") { updater.later(); closePopup?() }.keyboardShortcut(.cancelAction).disabled(busy)
                Button("تحديث الآن") { Task { await updater.install() } }
                    .buttonStyle(.borderedProminent).keyboardShortcut(.defaultAction).disabled(busy)
            }
        }
        .padding(22)
        .frame(width: 480)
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

    private func notesText(_ body: String) -> some View {
        Text(Self.notes(body)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Release notes from GitHub: Markdown when it parses, else plain text.
    static func notes(_ s: String) -> AttributedString {
        (try? AttributedString(markdown: s, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))) ?? AttributedString(s)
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
            if updater.available != nil { Button("عرض التحديث") { updater.showPopup = true } }
        }
        switch updater.phase {
        case .upToDate: Text("لديك أحدث إصدار.").foregroundStyle(.secondary)
        case .failed(let msg): Text(msg).foregroundStyle(.orange)
        default: EmptyView()
        }
        Text("يسأل وقتي GitHub عن آخر إصدار عند التشغيل ثم كل 12 ساعة، دون إرسال أي بيانات عنك.")
            .foregroundStyle(.secondary)
    }
}
