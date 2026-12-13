import Foundation
import Observation

/// The system part of website blocking. A small root service (launchd daemon) that runs this same
/// binary with `--blocker-daemon`. Every 2 seconds it reads the app's blocker-state.json and writes the
/// blocked sites into /etc/hosts between Waqt's markers, so every browser and app on the Mac is blocked.
/// It also turns off browsers' "Secure DNS", which would otherwise skip /etc/hosts.
/// Installing it needs the Mac's password once; macOS shows its own password dialog.
///
/// Anti-tamper (Cold Turkey-like): it keeps timed blocks and the freeze's end itself (guard.json), so
/// editing the app's files, quitting or killing Waqti, or changing the clock does not lift them; it
/// relaunches Waqti while a lock or a freeze is on; and `--blocker-clean` (uninstall) refuses while locked.
@Observable
final class BlockerService {
    static let label = "app.waqt.blocker"
    static let installDir = "/Library/Application Support/Waqt"
    static let binary = installDir + "/waqt-blocker"
    static let plistPath = "/Library/LaunchDaemons/\(label).plist"
    static let versionPath = installDir + "/daemon-version"
    /// The app version the service binary was copied from (`VERSION`). Missing = installed by Waqti 0.2.26 or older.
    static let appVersionPath = installDir + "/app-version"
    /// Bumped when the service's behaviour changes: an older copy asks to be updated (one password prompt).
    static let daemonVersion = 2

    var installed = FileManager.default.fileExists(atPath: plistPath)
    var installedVersion = BlockerService.readVersion()
    var installedAppVersion = BlockerService.readAppVersion()
    var message: String?
    /// The last install finished (password given, commands ran).
    var lastInstallOK = false
    var installing = false

    /// Installed, but an older copy of the service (older protections): replaced with one password prompt.
    var needsUpdate: Bool {
        installed && Self.isOutdated(daemon: installedVersion, app: installedAppVersion, currentApp: Self.appVersion)
    }

    /// This app's version (`VERSION`), the same as `Updater.currentVersion`.
    static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0.0.0" }

    /// Pure, for the tests.
    /// Only a change in the service itself (`daemonVersion`) asks for the password again: a plain app update
    /// keeps the installed service, so people aren't asked for their Mac password after every update.
    static func isOutdated(daemon: Int, app: String?, currentApp: String) -> Bool {
        // No app-version file = installed by Waqti 0.2.26 or older, before the anti-tamper service.
        daemon < daemonVersion || app.flatMap(SemVer.init) == nil
    }

    func refresh() {
        installed = FileManager.default.fileExists(atPath: Self.plistPath)
        installedVersion = Self.readVersion()
        installedAppVersion = Self.readAppVersion()
    }

    private static func readAppVersion() -> String? {
        (try? String(contentsOfFile: appVersionPath, encoding: .utf8))?.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func readVersion() -> Int {
        (try? String(contentsOfFile: versionPath, encoding: .utf8)).flatMap { Int($0.trimmingCharacters(in: .whitespacesAndNewlines)) } ?? 1
    }

    func install() {
        guard let exe = Bundle.main.executableURL?.path else { return }
        let state = BlockEngine.stateURL.path
        let plist = """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
        <plist version="1.0"><dict>
          <key>Label</key><string>\(Self.label)</string>
          <key>ProgramArguments</key><array>
            <string>\(Self.binary)</string><string>--blocker-daemon</string>
            <string>--state</string><string>\(xmlEscape(state))</string>
          </array>
          <key>RunAtLoad</key><true/>
          <key>KeepAlive</key><true/>
        </dict></plist>
        """
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("\(Self.label).plist")
        do { try plist.write(to: tmp, atomically: true, encoding: .utf8) } catch { message = error.localizedDescription; return }
        let cmd = [
            "mkdir -p \(q(Self.installDir))",
            "cp \(q(exe)) \(q(Self.binary))",
            "chown root:wheel \(q(Self.binary)) && chmod 755 \(q(Self.binary))",
            "cp \(q(tmp.path)) \(q(Self.plistPath))",
            "chown root:wheel \(q(Self.plistPath)) && chmod 644 \(q(Self.plistPath))",
            "echo \(Self.daemonVersion) > \(q(Self.versionPath))",
            "echo \(q(Self.appVersion)) > \(q(Self.appVersionPath))",
            "launchctl bootout system/\(Self.label) 2>/dev/null; launchctl bootstrap system \(q(Self.plistPath))",
        ].joined(separator: " && ")
        runAsAdmin(cmd, done: String(localized: "تم تثبيت خدمة الحظر. تُحظر المواقع الآن في كل المتصفحات."))
    }

    /// Uninstall also clears Waqt's lines from /etc/hosts. The service refuses (and stays) while a lock is on.
    func uninstall() {
        let cmd = [
            "\(q(Self.binary)) --blocker-clean",
            "launchctl bootout system/\(Self.label) 2>/dev/null; rm -f \(q(Self.plistPath)) \(q(Self.binary)) \(q(Self.versionPath)) \(q(Self.appVersionPath))",
        ].joined(separator: " && ")
        runAsAdmin(cmd, done: String(localized: "تم حذف خدمة الحظر."))
    }

    @discardableResult
    private func runAsAdmin(_ shell: String, done: String) -> Bool {
        installing = true
        defer { installing = false }
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")
        var err: NSDictionary?
        script?.executeAndReturnError(&err)
        refresh()
        message = err == nil ? done : String(localized: "لم تكتمل العملية: \((err?[NSAppleScript.errorMessage] as? String) ?? String(localized: "أُلغيت"))")
        lastInstallOK = err == nil
        return err == nil
    }

    private func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private func xmlEscape(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
}

// MARK: - The daemon (runs as root)

enum BlockerDaemon {
    static let begin = "# >>> Waqt blocker (do not edit)"
    static let end = "# <<< Waqt blocker"
    static let stickyPath = BlockerService.installDir + "/sticky.json"
    static let guardPath = BlockerService.installDir + "/guard.json"

    /// What the service keeps besides the sites: the clock check, the freeze and how long Waqti must stay open.
    struct Guard: Codable, Equatable {
        var clock = ClockGuard()
        var freezeUntil: Date?
        var keepAppUntil: Date?
        var appPath: String?
    }

    /// Read by the app at launch: a freeze the service still holds (the file is readable by everyone).
    static func keptFreezeUntil(path: String = guardPath, now: Date = Date()) -> Date? {
        guard let g = loadGuard(path: path), let f = g.freezeUntil, g.clock.now(now) < f else { return nil }
        return f
    }

    /// Entry point for `Waqt --blocker-daemon --state <file> [--hosts <file>] [--once]`.
    static func run(arguments: [String]) -> Never {
        func arg(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        let statePath = arg("--state") ?? BlockEngine.stateURL.path
        let hostsPath = arg("--hosts") ?? "/etc/hosts"
        let once = arguments.contains("--once")
        let isRoot = getuid() == 0
        var lastSites: [String]? = nil
        var g = (isRoot ? loadGuard() : nil) ?? Guard()
        var savedGuard = g, savedAt = Date.distantPast
        repeat {
            // Real time: a clock moved forward (or back) does not end a lock early.
            g.clock.observe(wall: Date(), mono: ClockGuard.monotonic(), boot: ClockGuard.bootSession())
            let now = g.clock.now()
            var sticky = loadSticky(isRoot: isRoot).filter { $0.until.map { $0 > now } ?? false }
            var sites = Set<String>()
            if let d = FileManager.default.contents(atPath: statePath) {
                let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
                if let st = try? dec.decode(BlockerState.self, from: d) {
                    for e in st.entries {
                        sites.insert(e.site)
                        if let u = e.until, u > now, !sticky.contains(where: { $0.site == e.site && $0.until == u }) { sticky.append(e) }
                    }
                    // Only ever extended from the app's file: removing it from the file does not shorten it.
                    if let f = st.freezeUntil, f > now { g.freezeUntil = max(g.freezeUntil ?? f, f) }
                    if let k = st.keepAppUntil, k > now { g.keepAppUntil = max(g.keepAppUntil ?? k, k) }
                    if let p = st.appPath { g.appPath = p }
                }
            }
            if let f = g.freezeUntil, f <= now { g.freezeUntil = nil }
            if let k = g.keepAppUntil, k <= now { g.keepAppUntil = nil }
            if sticky.isEmpty && g.freezeUntil == nil && g.keepAppUntil == nil { g.clock.settle() }
            sticky.forEach { sites.insert($0.site) }
            if isRoot {
                saveSticky(sticky)
                var cmp = g; cmp.clock = savedGuard.clock
                if cmp != savedGuard || g.clock.skew != savedGuard.clock.skew || Date().timeIntervalSince(savedAt) > 30 {
                    saveGuard(g); savedGuard = g; savedAt = Date()
                }
                if [g.freezeUntil, g.keepAppUntil].contains(where: { ($0 ?? .distantPast) > now }) { ensureAppRunning(g.appPath) }
            }
            let list = sites.sorted()
            if list != lastSites {
                // Secure DNS off first, then the hosts file, then the DNS cache flushed (both take effect at once).
                if isRoot { setSecureDNS(off: !list.isEmpty) }
                if let current = try? String(contentsOfFile: hostsPath, encoding: .utf8) {
                    let next = renderHosts(current, sites: list)
                    if next != current { try? next.write(toFile: hostsPath, atomically: true, encoding: .utf8) }
                }
                if isRoot { flushDNS() }
                lastSites = list
            }
            if !once { Thread.sleep(forTimeInterval: 2) }
        } while !once
        exit(0)
    }

    /// Is anything locked now (a timed site, a freeze, a lock that keeps Waqti open)? Then uninstalling is refused.
    static func lockedNow(sticky: [BlockerState.Entry], guard g: Guard?, now wall: Date = Date()) -> Bool {
        let now = g?.clock.now(wall) ?? wall
        return sticky.contains { ($0.until ?? .distantPast) > now }
            || (g?.freezeUntil ?? .distantPast) > now || (g?.keepAppUntil ?? .distantPast) > now
    }

    static func clean(hostsPath: String = "/etc/hosts") -> Never {
        if getuid() == 0, lockedNow(sticky: loadSticky(isRoot: true), guard: loadGuard()) {
            FileHandle.standardError.write(Data(String(localized: "يوجد قفل فعّال: لا يمكن حذف خدمة الحظر قبل انتهائه.").utf8))
            exit(3)
        }
        if let current = try? String(contentsOfFile: hostsPath, encoding: .utf8) {
            try? renderHosts(current, sites: []).write(toFile: hostsPath, atomically: true, encoding: .utf8)
        }
        setSecureDNS(off: false)
        try? FileManager.default.removeItem(atPath: stickyPath)
        try? FileManager.default.removeItem(atPath: guardPath)
        flushDNS()
        exit(0)
    }

    /// Replaces Waqt's section of a hosts file. Only the host part of a rule goes in
    /// (youtube.com/shorts → youtube.com is NOT added: path rules need the browser extension).
    static func renderHosts(_ hosts: String, sites: [String]) -> String {
        var lines = hosts.components(separatedBy: "\n")
        if let b = lines.firstIndex(of: begin), let e = lines.firstIndex(of: end), e >= b {
            lines.removeSubrange(b...e)
        }
        while lines.last == "" { lines.removeLast() }
        let hostsOnly = sites.filter { !$0.contains("/") && $0 != WebRules.everything }
        guard !hostsOnly.isEmpty else { return lines.joined(separator: "\n") + "\n" }
        var block = [begin]
        for h in hostsOnly {
            for name in [h, "www." + h, "m." + h] {
                block.append("0.0.0.0 \(name)")
                block.append(":: \(name)")
            }
        }
        block.append(end)
        return (lines + [""] + block).joined(separator: "\n") + "\n"
    }

    private static func loadSticky(isRoot: Bool) -> [BlockerState.Entry] {
        guard isRoot, let d = FileManager.default.contents(atPath: stickyPath) else { return [] }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return (try? dec.decode([BlockerState.Entry].self, from: d)) ?? []
    }

    static func loadGuard(path: String = guardPath) -> Guard? {
        guard let d = FileManager.default.contents(atPath: path) else { return nil }
        let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
        return try? dec.decode(Guard.self, from: d)
    }

    private static func saveGuard(_ g: Guard) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        try? enc.encode(g).write(to: URL(fileURLWithPath: guardPath), options: .atomic)
    }

    /// Opens Waqti again in the logged-in user's session if it is not running (quit, Force Quit, killed).
    private static var lastLaunch = Date.distantPast
    private static func ensureAppRunning(_ path: String?) {
        guard let path, path.hasSuffix(".app"), FileManager.default.fileExists(atPath: path),
              Date().timeIntervalSince(lastLaunch) > 15 else { return }
        guard shell("/usr/bin/pgrep", ["-x", "Waqt"]) != 0 else { return }
        guard let uid = (try? FileManager.default.attributesOfItem(atPath: "/dev/console"))?[.ownerAccountID] as? NSNumber,
              uid.intValue != 0 else { return }  // nobody logged in
        lastLaunch = Date()
        shell("/bin/launchctl", ["asuser", uid.stringValue, "/usr/bin/open", path])
    }

    private static func saveSticky(_ s: [BlockerState.Entry]) {
        let enc = JSONEncoder(); enc.dateEncodingStrategy = .secondsSince1970
        try? enc.encode(s).write(to: URL(fileURLWithPath: stickyPath), options: .atomic)
    }

    private static func flushDNS() {
        shell("/usr/bin/dscacheutil", ["-flushcache"])
        shell("/usr/bin/killall", ["-HUP", "mDNSResponder"])
    }

    /// Chromium browsers read admin policies from /Library/Managed Preferences.
    /// DnsOverHttpsMode=off makes them use the system resolver, which honours /etc/hosts.
    /// Firefox reads the same folder with its own keys (DNSOverHTTPS, enterprise policies on).
    static let browsers = ["com.brave.Browser", "com.google.Chrome", "com.microsoft.Edge", "com.microsoft.edgemac",
                           "com.vivaldi.Vivaldi", "company.thebrowser.Browser", "org.chromium.Chromium"]
    static let firefox = "org.mozilla.firefox"

    /// The managed-preferences dictionary of one browser with secure DNS forced off (or Waqti's keys removed).
    static func secureDNSPolicy(_ dict: [String: Any], browser: String, off: Bool) -> [String: Any] {
        var d = dict
        if browser == firefox {
            if off { d["EnterprisePoliciesEnabled"] = true; d["DNSOverHTTPS"] = ["Enabled": false, "Locked": true] }
            else { d.removeValue(forKey: "DNSOverHTTPS"); if d.count == 1, d["EnterprisePoliciesEnabled"] != nil { d = [:] } }
        } else {
            if off { d["DnsOverHttpsMode"] = "off" } else { d.removeValue(forKey: "DnsOverHttpsMode") }
        }
        return d
    }

    private static func setSecureDNS(off: Bool) {
        let dir = "/Library/Managed Preferences"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for b in browsers + [firefox] {
            let path = "\(dir)/\(b).plist"
            let old = (NSDictionary(contentsOfFile: path) as? [String: Any]) ?? [:]
            let dict = secureDNSPolicy(old, browser: b, off: off)
            if NSDictionary(dictionary: dict).isEqual(to: old) { continue }
            if dict.isEmpty { try? FileManager.default.removeItem(atPath: path) }
            else { (dict as NSDictionary).write(toFile: path, atomically: true) }
        }
    }

    @discardableResult
    private static func shell(_ path: String, _ args: [String]) -> Int32 {
        let p = Process(); p.executableURL = URL(fileURLWithPath: path); p.arguments = args
        try? p.run(); p.waitUntilExit(); return p.terminationStatus
    }
}
