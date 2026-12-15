import Foundation
import Network
import Observation

/// The link to the browser extension (`browser-extension/`): a tiny read-only HTTP service on
/// 127.0.0.1 only (never the network), port 47615. The extension asks `GET /v1/rules` every few
/// seconds and gets the page rules of what is blocked right now. Nothing is sent to the app except
/// that request and `GET /v1/blocked` («a blocked page was opened», for the attempts count); no history, no addresses.
///
/// Why HTTP on localhost and not native messaging: native messaging needs a host manifest written
/// into every browser's profile folder with the extension's id, and an unpacked extension's id
/// changes with its folder. A loopback listener works the same for Brave, Chrome and Edge with no setup.
@Observable
final class ExtensionBridge {
    static let shared = ExtensionBridge()
    static let port: UInt16 = 47615

    /// The extension's id on the Chrome Web Store. Empty until the store approves it: then the install help
    /// shows the store link instead of the developer-mode steps. Fill this one constant (and Windows'
    /// `ExtensionBridge.StoreId`) after approval.
    static let storeID = "ojjlhpaaahnjpphjfcnhdeabfklbakbd"
    static var storeURL: URL? { storeID.isEmpty ? nil : URL(string: "https://chromewebstore.google.com/detail/\(storeID)") }

    /// Who may read the rules: the extension (any `chrome-extension://` id, so the store build, an unpacked
    /// copy and Edge/Brave all work; Firefox's `moz-extension://`) or a local tool that sends no Origin.
    /// Web pages always send their own Origin, so a site can never read the rules.
    static func allowedOrigin(_ origin: String?) -> Bool {
        guard let o = origin else { return true }
        return o.hasPrefix("chrome-extension://") || o.hasPrefix("moz-extension://")
    }

    /// Last time the extension asked for the rules (kept across launches).
    private(set) var lastSeen: Date? = UserDefaults.standard.object(forKey: "extensionLastSeen") as? Date
    /// The extension is installed if it talked to the app in the last 14 days.
    var installed: Bool { lastSeen.map { Date().timeIntervalSince($0) < 14 * 86_400 } ?? false }

    @ObservationIgnored private var listener: NWListener?
    @ObservationIgnored private let queue = DispatchQueue(label: "waqti.extension.bridge")
    @ObservationIgnored private weak var engine: BlockEngine?

    func start(engine: BlockEngine) {
        self.engine = engine
        guard listener == nil, !AppDelegate.snapshotRun else { return }
        Self.copyFolder()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        // Loopback only: other machines can never reach it.
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: NWEndpoint.Port(rawValue: Self.port)!)
        guard let l = try? NWListener(using: params) else { return }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self] st in
            if case .failed = st { DispatchQueue.main.async { self?.listener = nil } }
        }
        listener = l
        l.start(queue: queue)
    }

    // MARK: The extension's folder

    /// Where the user loads the extension from («تحميل غير مُعبّأ»): a stable copy outside the app,
    /// refreshed from the app bundle at launch so an app update also updates the extension files.
    static var folder: URL { PrayerStore.defaultFolder.appendingPathComponent("browser-extension", isDirectory: true) }

    @discardableResult
    static func copyFolder() -> URL? {
        guard let src = Bundle.main.url(forResource: "browser-extension", withExtension: nil) else { return nil }
        let fm = FileManager.default
        try? fm.createDirectory(at: folder.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.removeItem(at: folder)
        do { try fm.copyItem(at: src, to: folder) } catch { return nil }
        return folder
    }

    // MARK: Requests

    struct Payload: Codable, Equatable {
        var app = "waqti"
        var version = 1
        var active: Bool
        /// The block list's name, shown on the blocked page («هذا القسم محظور أثناء التركيز · الدراسة»).
        var name: String?
        /// Unix seconds; nil when the block has no end (a list that is always on).
        var endsAt: Double?
        var rules: WebRules.RuleSet
        enum CodingKeys: String, CodingKey { case app, version, active, name, endsAt = "ends_at", rules }
    }

    static func payload(active: [BlockList], sessionEndsAt: Date?, now: Date = Date()) -> Payload {
        let rules = active.reduce(into: WebRules.RuleSet()) { $0.merge($1.webRules) }
        let name = active.last?.name
        var ends: Date? = sessionEndsAt
        if ends == nil, let b = active.last, let off = UserDefaults.standard.object(forKey: "offAt-\(b.id.uuidString)") as? Date { ends = off }
        return Payload(active: !rules.isEmpty, name: name, endsAt: ends.map { $0.timeIntervalSince1970 }, rules: rules)
    }

    /// Answers one request. Pure enough to test: only the extension (or a tool without an Origin) may read.
    static func handle(method: String, path: String, headers: [String: String], payload: () -> Payload) -> (Int, Data) {
        let host = headers["host"] ?? ""
        guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else { return (403, Data()) }
        guard allowedOrigin(headers["origin"]) else { return (403, Data()) }
        guard method == "GET", path.hasPrefix("/v1/rules") || path.hasPrefix("/v1/blocked") else { return (404, Data()) }
        let enc = JSONEncoder(); enc.outputFormatting = .sortedKeys
        return (200, (try? enc.encode(payload())) ?? Data())
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 5) { c.cancel() }
        c.receive(minimumIncompleteLength: 1, maximumLength: 16 * 1024) { [weak self] data, _, _, _ in
            guard let self, let data, let msg = try? LANWire.parse(data) else { c.cancel(); return }
            let parts = msg.start.split(separator: " ")
            guard parts.count >= 2 else { c.cancel(); return }
            let method = String(parts[0]).uppercased(), path = String(parts[1])
            DispatchQueue.main.async {
                let (status, body) = Self.handle(method: method, path: path, headers: msg.headers) {
                    Self.payload(active: self.engine?.active ?? [], sessionEndsAt: self.engine?.sessionEndsAt)
                }
                if status == 200, msg.headers["x-waqti-extension"] != nil, path.hasPrefix("/v1/blocked") {
                    self.engine?.countAttempt()
                }
                if status == 200, msg.headers["x-waqti-extension"] != nil {
                    let now = Date()
                    if self.lastSeen.map({ now.timeIntervalSince($0) > 60 }) ?? true {
                        self.lastSeen = now
                        UserDefaults.standard.set(now, forKey: "extensionLastSeen")
                    }
                }
                let out = LANWire.serialize(start: "HTTP/1.1 \(status) \(LANWire.reason(status))",
                                            headers: ["content-type": "application/json", "cache-control": "no-store"], body: body)
                self.queue.async { c.send(content: out, completion: .contentProcessed { _ in c.cancel() }) }
            }
        }
    }
}
