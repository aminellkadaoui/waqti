import Foundation
import Observation

/// The system part of website blocking. A small root service (launchd daemon) that runs this same
/// binary with `--blocker-daemon`. Every 2 seconds it reads the app's blocker-state.json and writes the
/// blocked sites into /etc/hosts between Waqt's markers, so every browser and app on the Mac is blocked.
/// It also turns off browsers' "Secure DNS", which would otherwise skip /etc/hosts.
/// Installing it needs the Mac's password once; macOS shows its own password dialog.
@Observable
final class BlockerService {
    static let label = "app.waqt.blocker"
    static let installDir = "/Library/Application Support/Waqt"
    static let binary = installDir + "/waqt-blocker"
    static let plistPath = "/Library/LaunchDaemons/\(label).plist"

    var installed = FileManager.default.fileExists(atPath: plistPath)
    var message: String?

    func refresh() { installed = FileManager.default.fileExists(atPath: Self.plistPath) }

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
            "launchctl bootout system/\(Self.label) 2>/dev/null; launchctl bootstrap system \(q(Self.plistPath))",
        ].joined(separator: " && ")
        runAsAdmin(cmd, done: String(localized: "تم تثبيت خدمة الحظر. تُحظر المواقع الآن في كل المتصفحات."))
    }

    /// Uninstall also clears Waqt's lines from /etc/hosts.
    func uninstall() {
        let cmd = [
            "launchctl bootout system/\(Self.label) 2>/dev/null; rm -f \(q(Self.plistPath))",
            "\(q(Self.binary)) --blocker-clean; rm -f \(q(Self.binary))",
        ].joined(separator: "; ")
        runAsAdmin(cmd, done: String(localized: "تم حذف خدمة الحظر."))
    }

    private func runAsAdmin(_ shell: String, done: String) {
        let escaped = shell.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
        let script = NSAppleScript(source: "do shell script \"\(escaped)\" with administrator privileges")
        var err: NSDictionary?
        script?.executeAndReturnError(&err)
        refresh()
        message = err == nil ? done : String(localized: "لم تكتمل العملية: \((err?[NSAppleScript.errorMessage] as? String) ?? String(localized: "أُلغيت"))")
    }

    private func q(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
    private func xmlEscape(_ s: String) -> String { s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;") }
}

// MARK: - The daemon (runs as root)

enum BlockerDaemon {
    static let begin = "# >>> Waqt blocker (do not edit)"
    static let end = "# <<< Waqt blocker"
    static let stickyPath = BlockerService.installDir + "/sticky.json"

    /// Entry point for `Waqt --blocker-daemon --state <file> [--hosts <file>] [--once]`.
    static func run(arguments: [String]) -> Never {
        func arg(_ name: String) -> String? { arguments.firstIndex(of: name).flatMap { $0 + 1 < arguments.count ? arguments[$0 + 1] : nil } }
        let statePath = arg("--state") ?? BlockEngine.stateURL.path
        let hostsPath = arg("--hosts") ?? "/etc/hosts"
        let once = arguments.contains("--once")
        let isRoot = getuid() == 0
        var lastSites: [String]? = nil
        repeat {
            let now = Date()
            var sticky = loadSticky(isRoot: isRoot).filter { $0.until.map { $0 > now } ?? false }
            var sites = Set<String>()
            if let d = FileManager.default.contents(atPath: statePath) {
                let dec = JSONDecoder(); dec.dateDecodingStrategy = .secondsSince1970
                if let st = try? dec.decode(BlockerState.self, from: d) {
                    for e in st.entries {
                        sites.insert(e.site)
                        if let u = e.until, u > now, !sticky.contains(where: { $0.site == e.site && $0.until == u }) { sticky.append(e) }
                    }
                }
            }
            sticky.forEach { sites.insert($0.site) }
            if isRoot { saveSticky(sticky) }
            let list = sites.sorted()
            if list != lastSites {
                if let current = try? String(contentsOfFile: hostsPath, encoding: .utf8) {
                    let next = renderHosts(current, sites: list)
                    if next != current {
                        try? next.write(toFile: hostsPath, atomically: true, encoding: .utf8)
                        if isRoot { flushDNS() }
                    }
                }
                if isRoot { setSecureDNS(off: !list.isEmpty) }
                lastSites = list
            }
            if !once { Thread.sleep(forTimeInterval: 2) }
        } while !once
        exit(0)
    }

    static func clean(hostsPath: String = "/etc/hosts") -> Never {
        if let current = try? String(contentsOfFile: hostsPath, encoding: .utf8) {
            try? renderHosts(current, sites: []).write(toFile: hostsPath, atomically: true, encoding: .utf8)
        }
        setSecureDNS(off: false)
        try? FileManager.default.removeItem(atPath: stickyPath)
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
        let hostsOnly = sites.filter { !$0.contains("/") }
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
    private static let browsers = ["com.brave.Browser", "com.google.Chrome", "com.microsoft.Edge", "com.vivaldi.Vivaldi"]
    private static func setSecureDNS(off: Bool) {
        let dir = "/Library/Managed Preferences"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        for b in browsers {
            let path = "\(dir)/\(b).plist"
            var dict = (NSDictionary(contentsOfFile: path) as? [String: Any]) ?? [:]
            if off { dict["DnsOverHttpsMode"] = "off" } else { dict.removeValue(forKey: "DnsOverHttpsMode") }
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
