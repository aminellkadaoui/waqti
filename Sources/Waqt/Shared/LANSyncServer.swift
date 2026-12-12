import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import CryptoKit
import Foundation
import Network
import Observation
import Security
import SystemConfiguration

// Wi-Fi sync, Mac side: a tiny HTTP service on this Mac (Network.framework, Bonjour `_waqti._tcp`).
// Only paired iPhones can use it: every request is signed and encrypted with their own secret
// (LANSyncWire.swift). Nothing goes through a server; the data stays on the local network (or a
// private overlay network such as Tailscale that the user installed). Contract: ios/SYNC.md.

/// What the service reads and writes on this Mac (the real stores, or an in-memory copy in tests).
protocol LANSyncData: AnyObject {
    var tasksFile: TaskStore.File { get }
    var tasksChangedAt: Date { get }
    var tasksDeleted: Set<UUID> { get }
    func replaceTasks(_ f: TaskStore.File)
    var sessions: [FocusSession] { get }
    var sessionsChangedAt: Date { get }
    var sessionsDeleted: Set<UUID> { get }
    func replaceSessions(_ s: [FocusSession])
    var prayerLog: LANWire.PrayerLogPayload { get }
    func addPrayerMarks(_ marks: [String: Bool])
    func prayerMonthsData() -> Data?
    func summary() -> SyncSummary
}

/// Where each paired iPhone's secret is kept (the Keychain in the app, memory in tests).
protocol LANSecretStore: AnyObject {
    func secret(for id: String) -> Data?
    func setSecret(_ secret: Data?, for id: String)
}

final class MemorySecretStore: LANSecretStore {
    private var s: [String: Data] = [:]
    func secret(for id: String) -> Data? { s[id] }
    func setSecret(_ secret: Data?, for id: String) { s[id] = secret }
}

/// Generic passwords in the login keychain. Readable by any app of this user without a prompt:
/// the app is ad-hoc signed, so a stricter rule would ask for the password after every update.
final class KeychainSecretStore: LANSecretStore {
    private let service = "app.waqt.lan-sync"

    func secret(for id: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: id, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    func setSecret(_ secret: Data?, for id: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: id]
        SecItemDelete(q as CFDictionary)
        guard let secret else { return }
        var add = q
        add[kSecValueData as String] = secret
        add[kSecAttrLabel as String] = "Waqti · iPhone sync"
        if let a = (LegacyKeychain.self as KeychainAccessMaker.Type).anyAppAccess(label: "Waqti · iPhone sync") { add[kSecAttrAccess as String] = a }
        SecItemAdd(add as CFDictionary, nil)
    }
}

/// The paired iPhones' secrets in a file only this user can read (Application Support/Waqt/lan-secrets.json, 0600).
/// Not the Keychain: the app is ad-hoc signed, so macOS asked for the login password after every update.
/// A secret still in the Keychain from older versions is moved here once, then removed from the Keychain.
final class FileSecretStore: LANSecretStore {
    private let url: URL
    private var cache: [String: Data]
    private let legacy = KeychainSecretStore()

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Waqt")) {
        url = folder.appendingPathComponent("lan-secrets.json")
        let raw = (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([String: String].self, from: $0) } ?? [:]
        cache = raw.compactMapValues { Data(base64Encoded: $0) }
    }

    func secret(for id: String) -> Data? {
        if let s = cache[id] { return s }
        let migrated = UserDefaults.standard.bool(forKey: "lan.migrated.\(id)")
        guard !migrated else { return nil }
        UserDefaults.standard.set(true, forKey: "lan.migrated.\(id)")
        guard let s = legacy.secret(for: id) else { return nil }
        setSecret(s, for: id)
        legacy.setSecret(nil, for: id)
        return s
    }

    func setSecret(_ secret: Data?, for id: String) {
        cache[id] = secret
        UserDefaults.standard.set(true, forKey: "lan.migrated.\(id)")
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let data = (try? JSONEncoder().encode(cache.mapValues { $0.base64EncodedString() })) ?? Data()
        FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}

private protocol KeychainAccessMaker { static func anyAppAccess(label: String) -> SecAccess? }
private enum LegacyKeychain: KeychainAccessMaker {
    /// A nil trusted-application list = no confirmation prompt for this user's apps.
    @available(macOS, deprecated: 10.10)
    static func anyAppAccess(label: String) -> SecAccess? {
        var access: SecAccess?
        return SecAccessCreate(label as CFString, nil, &access) == errSecSuccess ? access : nil
    }
}

struct LANDevice: Codable, Identifiable, Equatable {
    var id: String
    var name: String
    var pairedAt: Date
    var lastSync: Date?
}

/// Request handling, without any networking (unit-tested directly and through a loopback listener).
final class LANSyncService {
    struct Response { var status: Int; var headers: [String: String] = [:]; var body = Data() }

    let macID: String
    var name: String
    var port: UInt16 = LANWire.preferredPort
    var hosts: () -> [String] = { [] }
    let secrets: LANSecretStore
    let defaults: UserDefaults
    weak var data: LANSyncData?
    private(set) var devices: [LANDevice] { didSet { saveDevices() } }
    /// The code on screen while «ربط آيفون» is open; nil = pairing closed.
    private(set) var pairingCode: String?
    private var failedAttempts = 0
    private let replay = LANWire.ReplayGuard()
    var onChange: (() -> Void)?
    /// `POST /v1/unlock` («رمز QR في غرفة أخرى»): opens the block whose QR token the iPhone scanned.
    var unlock: (String) -> LANWire.UnlockResponse = { token in
        BlockEngine.current?.unlockWithQR(token) ?? LANWire.UnlockResponse(result: "unknown")
    }

    init(macID: String, name: String, secrets: LANSecretStore, defaults: UserDefaults) {
        self.macID = macID; self.name = name; self.secrets = secrets; self.defaults = defaults
        if let d = defaults.data(forKey: "lan.devices"), let list = try? JSONDecoder().decode([LANDevice].self, from: d) {
            devices = list.filter { secrets.secret(for: $0.id) != nil }
        } else { devices = [] }
    }

    private func saveDevices() {
        if let d = try? JSONEncoder().encode(devices) { defaults.set(d, forKey: "lan.devices") }
    }

    func openPairing() { pairingCode = LANWire.newCode(); failedAttempts = 0; onChange?() }
    func closePairing() { pairingCode = nil; onChange?() }

    func unpair(_ id: String) {
        devices.removeAll { $0.id == id }
        secrets.setSecret(nil, for: id)
        for k in ["tasks", "sessions"] { defaults.removeObject(forKey: "lan.base.\(id).\(k)") }
        onChange?()
    }

    var info: LANWire.Info { LANWire.Info(macID: macID, name: name, port: port, hosts: hosts()) }

    // MARK: Requests

    func handle(method: String, path: String, headers: [String: String], body: Data, now: Date = Date()) -> Response {
        let path = path.split(separator: "?").first.map(String.init) ?? path
        if method == "POST" && path == "/v1/pair" { return pair(body, now: now) }
        guard let id = headers[LANWire.Header.device], let secret = secrets.secret(for: id),
              let i = devices.firstIndex(where: { $0.id == id }) else { return Response(status: 401) }
        let sig = headers[LANWire.Header.signature] ?? ""
        guard replay.verify(secret: secret, method: method, path: path, timestamp: headers[LANWire.Header.time],
                            signature: sig, body: body, now: now) == .ok else { return Response(status: 401) }
        let plain: Data
        do { plain = try LANWire.open(body, secret: secret) } catch { return Response(status: 401) }
        devices[i].lastSync = now
        let (status, out) = route(method, path, plain, device: id)
        if method == "DELETE" && path == "/v1/pair" && status == 200 {
            unpair(id)
        } else { onChange?() }
        let sealed = (try? LANWire.seal(out, secret: secret)) ?? Data()
        return Response(status: status,
                        headers: [LANWire.Header.signature: LANWire.signResponse(secret: secret, status: status, requestSignature: sig, body: sealed),
                                  "content-type": "application/octet-stream"],
                        body: sealed)
    }

    private func route(_ method: String, _ path: String, _ body: Data, device: String) -> (Int, Data) {
        guard let data else { return (503, Data()) }
        let enc = JSONEncoder(), dec = JSONDecoder()
        func ok<T: Encodable>(_ v: T) -> (Int, Data) { ((try? enc.encode(v)).map { (200, $0) }) ?? (500, Data()) }
        switch (method, path) {
        case ("GET", "/v1/info"): return ok(info)
        case ("DELETE", "/v1/pair"): return (200, Data())
        case ("GET", "/v1/summary"): return ok(data.summary())
        case ("GET", "/v1/prayer-months"): return (200, data.prayerMonthsData() ?? Data("[]".utf8))
        case ("GET", "/v1/prayer-log"): return ok(data.prayerLog)
        case ("PUT", "/v1/prayer-log"):
            guard let p = try? dec.decode(LANWire.PrayerLogPayload.self, from: body) else { return (400, Data()) }
            data.addPrayerMarks(p.log)
            return ok(data.prayerLog)
        case ("GET", "/v1/tasks"):
            return ok(LANWire.Envelope(data: data.tasksFile, changedAt: data.tasksChangedAt, deleted: Array(data.tasksDeleted)))
        case ("PUT", "/v1/tasks"):
            guard let env = try? dec.decode(LANWire.Envelope<TaskStore.File>.self, from: body) else { return (400, Data()) }
            return ok(mergeTasks(env, device: device, data))
        case ("POST", "/v1/unlock"):
            guard let r = try? dec.decode(LANWire.UnlockRequest.self, from: body) else { return (400, Data()) }
            return ok(unlock(r.token))
        case ("GET", "/v1/sessions"):
            return ok(LANWire.Envelope(data: data.sessions, changedAt: data.sessionsChangedAt, deleted: Array(data.sessionsDeleted)))
        case ("PUT", "/v1/sessions"):
            guard let env = try? dec.decode(LANWire.Envelope<[FocusSession]>.self, from: body) else { return (400, Data()) }
            return ok(mergeSessions(env, device: device, data))
        default: return (404, Data())
        }
    }

    /// The iPhone sends its whole list; we merge it with ours exactly like the folder sync, using the
    /// state after the last exchange with THIS iPhone as the base, save, and send the result back.
    func mergeTasks(_ env: LANWire.Envelope<TaskStore.File>, device: String, _ data: LANSyncData) -> LANWire.Envelope<TaskStore.File> {
        let base = base(device, "tasks")
        let local = data.tasksFile
        var merged = SyncMerge.mergeTasks(local: local, localDate: data.tasksChangedAt, remote: env.data, remoteDate: env.changedAt,
                                          base: base, deletedHere: data.tasksDeleted)
        merged.tasks = Self.dropRemoteTombstones(merged.tasks, remote: env.data.tasks, deleted: env.deleted, base: base)
        if merged != local { data.replaceTasks(merged) }
        setBase(SyncMerge.base(of: merged.tasks), device, "tasks")
        return LANWire.Envelope(data: merged, changedAt: data.tasksChangedAt, deleted: Array(data.tasksDeleted))
    }

    func mergeSessions(_ env: LANWire.Envelope<[FocusSession]>, device: String, _ data: LANSyncData) -> LANWire.Envelope<[FocusSession]> {
        let base = base(device, "sessions")
        let local = data.sessions
        var merged = SyncMerge.mergeSessions(local: local, localDate: data.sessionsChangedAt, remote: env.data, remoteDate: env.changedAt,
                                             base: base, deletedHere: data.sessionsDeleted)
        merged = Self.dropRemoteTombstones(merged, remote: env.data, deleted: env.deleted, base: base)
        if merged != local { data.replaceSessions(merged) }
        setBase(SyncMerge.base(of: merged), device, "sessions")
        return LANWire.Envelope(data: merged, changedAt: data.sessionsChangedAt, deleted: Array(data.sessionsDeleted))
    }

    /// An item only on this Mac, never exchanged with this iPhone, that the iPhone deleted on purpose
    /// (for example through the iCloud folder before pairing): it stays deleted.
    static func dropRemoteTombstones<T: SyncItem>(_ items: [T], remote: [T], deleted: [UUID]?, base: [UUID: String]) -> [T] {
        guard let deleted, !deleted.isEmpty else { return items }
        let gone = Set(deleted), remoteIDs = Set(remote.map(\.id))
        return items.filter { !(gone.contains($0.id) && !remoteIDs.contains($0.id) && base[$0.id] == nil) }
    }

    private func base(_ device: String, _ kind: String) -> [UUID: String] {
        let d = defaults.dictionary(forKey: "lan.base.\(device).\(kind)") as? [String: String] ?? [:]
        return Dictionary(d.compactMap { k, v in UUID(uuidString: k).map { ($0, v) } }, uniquingKeysWith: { a, _ in a })
    }

    private func setBase(_ b: [UUID: String], _ device: String, _ kind: String) {
        defaults.set(Dictionary(b.map { ($0.key.uuidString, $0.value) }, uniquingKeysWith: { a, _ in a }), forKey: "lan.base.\(device).\(kind)")
    }

    // MARK: Pairing

    private func pair(_ body: Data, now: Date) -> Response {
        guard let code = pairingCode else { return Response(status: 403) }
        guard let req = try? JSONDecoder().decode(LANWire.PairRequest.self, from: body), !req.deviceID.isEmpty else { return Response(status: 400) }
        guard LANWire.equalHex(LANWire.codeProof(code: code, publicKey: req.publicKey, deviceID: req.deviceID), req.proof) else {
            failedAttempts += 1
            // Too many wrong codes: show a new one, so guessing does not work.
            if failedAttempts >= 5 { openPairing() }
            return Response(status: 403)
        }
        let mine = Curve25519.KeyAgreement.PrivateKey()
        guard let secret = try? LANWire.sharedSecret(mine, peer: req.publicKey, code: code) else { return Response(status: 400) }
        secrets.setSecret(secret, for: req.deviceID)
        devices.removeAll { $0.id == req.deviceID }
        devices.append(LANDevice(id: req.deviceID, name: String(req.deviceName.prefix(60)), pairedAt: now, lastSync: nil))
        for k in ["tasks", "sessions"] { defaults.removeObject(forKey: "lan.base.\(req.deviceID).\(k)") }
        pairingCode = nil
        onChange?()
        let r = LANWire.PairResponse(macID: macID, macName: name, publicKey: mine.publicKey.rawRepresentation, port: port,
                                     hosts: hosts(), confirm: LANWire.pairConfirm(secret: secret, deviceID: req.deviceID))
        return Response(status: 200, headers: ["content-type": "application/json"], body: (try? JSONEncoder().encode(r)) ?? Data())
    }
}

/// One-request-per-connection HTTP listener. Requests are handled on the main queue.
final class LANHTTPServer {
    typealias Handler = (_ method: String, _ path: String, _ headers: [String: String], _ body: Data) -> LANSyncService.Response
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "waqti.lan.server")
    private let handler: Handler
    var onState: ((NWListener.State, UInt16?) -> Void)?

    init(handler: @escaping Handler) { self.handler = handler }

    var port: UInt16? { listener?.port?.rawValue }

    /// Listens on every interface (Wi-Fi, Ethernet, Tailscale's utun…). `service` = Bonjour advert.
    func start(port: UInt16?, service: NWListener.Service?) throws {
        stop()
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let l = try port.flatMap(NWEndpoint.Port.init(rawValue:)).map { try NWListener(using: params, on: $0) } ?? NWListener(using: params)
        l.service = service
        l.stateUpdateHandler = { [weak self, weak l] st in
            DispatchQueue.main.async { self?.onState?(st, l?.port?.rawValue) }
        }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        listener = l
        l.start(queue: queue)
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 15) { c.cancel() }
        read(c, Data())
    }

    private func read(_ c: NWConnection, _ buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, done, error in
            guard let self else { c.cancel(); return }
            var b = buffer
            if let data { b.append(data) }
            let msg: LANWire.Message?
            do { msg = try LANWire.parse(b) } catch { self.reply(c, LANSyncService.Response(status: 413)); return }
            if let m = msg {
                let parts = m.start.split(separator: " ")
                guard parts.count >= 2 else { self.reply(c, LANSyncService.Response(status: 400)); return }
                let method = String(parts[0]).uppercased(), path = String(parts[1])
                DispatchQueue.main.async {
                    let r = self.handler(method, path, m.headers, m.body)
                    self.queue.async { self.reply(c, r) }
                }
                return
            }
            if done || error != nil { c.cancel(); return }
            self.read(c, b)
        }
    }

    private func reply(_ c: NWConnection, _ r: LANSyncService.Response) {
        let out = LANWire.serialize(start: "HTTP/1.1 \(r.status) \(LANWire.reason(r.status))", headers: r.headers, body: r.body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }
}

/// The app's stores, as seen by the Wi-Fi sync.
final class AppLANData: LANSyncData {
    let tasks: TaskStore, focus: FocusStore, log: PrayerLogStore
    weak var tracker: ActivityTracker?

    init(tasks: TaskStore, focus: FocusStore, log: PrayerLogStore, tracker: ActivityTracker) {
        self.tasks = tasks; self.focus = focus; self.log = log; self.tracker = tracker
    }

    var tasksFile: TaskStore.File { tasks.file }
    var tasksChangedAt: Date { tasks.lastLocalChange }
    var tasksDeleted: Set<UUID> { tasks.deletedIDs }
    func replaceTasks(_ f: TaskStore.File) { tasks.replace(with: f) }
    var sessions: [FocusSession] { focus.sessions }
    var sessionsChangedAt: Date { focus.lastLocalChange }
    var sessionsDeleted: Set<UUID> { focus.deletedIDs }
    func replaceSessions(_ s: [FocusSession]) { focus.replace(with: s) }
    var prayerLog: LANWire.PrayerLogPayload { LANWire.PrayerLogPayload(log: log.manual, late: log.late.sorted()) }
    func addPrayerMarks(_ marks: [String: Bool]) { log.addMissing(marks) }
    func prayerMonthsData() -> Data? { try? Data(contentsOf: PrayerStore.defaultFolder.appendingPathComponent("prayer-months.json")) }
    func summary() -> SyncSummary {
        let day = Calendar.current.startOfDay(for: Date())
        let events = (try? tracker?.db?.events(from: day, to: Date())) ?? []
        return SyncSummary.make(events: events, day: day, device: LANSyncServer.computerName)
    }
}

/// Settings › «المزامنة مع الآيفون» › «عبر شبكة Wi-Fi».
@Observable
final class LANSyncServer {
    var enabled: Bool = UserDefaults.standard.object(forKey: "lan.enabled") as? Bool ?? true {
        didSet { UserDefaults.standard.set(enabled, forKey: "lan.enabled"); update() }
    }
    private(set) var devices: [LANDevice] = []
    private(set) var pairingCode: String?
    private(set) var port: UInt16?
    private(set) var problem: String?
    private(set) var hosts: [String] = []

    @ObservationIgnored let service: LANSyncService
    @ObservationIgnored private var server: LANHTTPServer?
    @ObservationIgnored private var data: AppLANData?
    @ObservationIgnored private var triedAnyPort = false
    @ObservationIgnored private var pairingTimer: Timer?

    static var computerName: String { SCDynamicStoreCopyComputerName(nil, nil) as String? ?? Host.current().localizedName ?? "Mac" }

    init() {
        let d = UserDefaults.standard
        let id = d.string(forKey: "lan.macID") ?? { let n = UUID().uuidString; d.set(n, forKey: "lan.macID"); return n }()
        // A snapshot run (hidden second copy) never reads the keychain: a keychain prompt would block it.
        let secrets: LANSecretStore = AppDelegate.snapshotRun ? MemorySecretStore() : FileSecretStore()
        service = LANSyncService(macID: id, name: Self.computerName, secrets: secrets, defaults: d)
        service.hosts = { Self.localHosts() }
        devices = service.devices
        service.onChange = { [weak self] in self?.refresh() }
    }

    func start(tasks: TaskStore, focus: FocusStore, log: PrayerLogStore, tracker: ActivityTracker) {
        guard data == nil else { return }
        data = AppLANData(tasks: tasks, focus: focus, log: log, tracker: tracker)
        service.data = data
        update()
    }

    private func refresh() {
        devices = service.devices
        pairingCode = service.pairingCode
        if pairingCode == nil { pairingTimer?.invalidate() }
        update()
    }

    /// The QR code's text: the Mac's id, name, code, port and every address the iPhone may reach.
    var pairingPayload: String? {
        guard let code = pairingCode, let port else { return nil }
        return LANWire.qrString(LANWire.Pairing(macID: service.macID, name: service.name, code: code, port: port, hosts: hosts))
    }

    func beginPairing() {
        hosts = Self.localHosts()
        service.openPairing()
        // The code is valid for 10 minutes.
        pairingTimer?.invalidate()
        pairingTimer = Timer.scheduledTimer(withTimeInterval: 600, repeats: false) { [weak self] _ in self?.service.closePairing() }
    }

    func endPairing() { service.closePairing() }
    func unpair(_ d: LANDevice) { service.unpair(d.id) }

    /// Listens only when it is useful: Wi-Fi sync on, and an iPhone paired or being paired.
    private func update() {
        let want = enabled && data != nil && !AppDelegate.snapshotRun && (!service.devices.isEmpty || service.pairingCode != nil)
        if !want {
            if server != nil { server?.stop(); server = nil; port = nil }
            return
        }
        guard server == nil else { return }
        listen(port: LANWire.preferredPort)
    }

    private func listen(port wanted: UInt16?) {
        let s = LANHTTPServer { [weak self] m, p, h, b in
            self?.service.handle(method: m, path: p, headers: h, body: b) ?? LANSyncService.Response(status: 503)
        }
        s.onState = { [weak self, weak s] st, p in
            guard let self, let s, self.server === s else { return }
            switch st {
            case .ready:
                self.port = p; self.problem = nil
                if let p { self.service.port = p }
                self.hosts = Self.localHosts()
            case .failed(let e):
                s.stop(); self.server = nil; self.port = nil
                // The usual port is taken: use any free port (Bonjour still finds us).
                if wanted != nil && !self.triedAnyPort { self.triedAnyPort = true; self.listen(port: nil); return }
                self.problem = String(localized: "تعذّر تشغيل المزامنة عبر Wi-Fi: \(e.localizedDescription)")
            default: break
            }
        }
        let txt = NWTXTRecord(["id": service.macID, "v": "1"])
        do {
            try s.start(port: wanted, service: NWListener.Service(name: service.name, type: LANWire.serviceType, domain: nil, txtRecord: txt))
            server = s
        } catch {
            if wanted != nil && !triedAnyPort { triedAnyPort = true; listen(port: nil); return }
            problem = String(localized: "تعذّر تشغيل المزامنة عبر Wi-Fi: \(error.localizedDescription)")
        }
    }

    /// `Name.local`, then the IPv4 addresses of the network interfaces: home network first,
    /// then Tailscale (100.64.0.0/10), then the rest. No loopback or link-local addresses.
    static func localHosts() -> [String] {
        var out: [String] = []
        if let h = SCDynamicStoreCopyLocalHostName(nil) as String?, !h.isEmpty { out.append(h + ".local") }
        out += orderedAddresses(interfaceAddresses())
        return out
    }

    static func orderedAddresses(_ addrs: [String]) -> [String] {
        func rank(_ a: String) -> Int {
            let p = a.split(separator: ".").compactMap { Int($0) }
            guard p.count == 4 else { return 9 }
            if p[0] == 192 && p[1] == 168 || p[0] == 10 || p[0] == 172 && (16...31).contains(p[1]) { return 0 }
            if isTailscale(a) { return 1 }
            return 2
        }
        var seen = Set<String>()
        return addrs.filter { seen.insert($0).inserted }.enumerated()
            .sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// 100.64.0.0/10, the range Tailscale (and other carrier-grade NAT) uses.
    static func isTailscale(_ a: String) -> Bool {
        let p = a.split(separator: ".").compactMap { Int($0) }
        return p.count == 4 && p[0] == 100 && (64...127).contains(p[1])
    }

    private static func interfaceAddresses() -> [String] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0, let first = list else { return [] }
        defer { freeifaddrs(list) }
        var out: [String] = []
        for p in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let i = p.pointee
            guard let sa = i.ifa_addr, sa.pointee.sa_family == UInt8(AF_INET),
                  (Int32(i.ifa_flags) & IFF_UP) != 0, (Int32(i.ifa_flags) & IFF_LOOPBACK) == 0 else { continue }
            var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
            guard getnameinfo(sa, socklen_t(sa.pointee.sa_len), &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST) == 0 else { continue }
            let a = String(cString: host)
            if a.hasPrefix("169.254.") { continue }
            out.append(a)
        }
        return out
    }

    /// A QR code picture for the settings (sharp pixels).
    static func qrImage(_ text: String, size: CGFloat = 180) -> NSImage? {
        let f = CIFilter.qrCodeGenerator()
        f.message = Data(text.utf8)
        f.correctionLevel = "M"
        guard let ci = f.outputImage else { return nil }
        let scale = max(1, floor(size / ci.extent.width))
        let scaled = ci.transformed(by: CGAffineTransform(scaleX: scale, y: scale))
        guard let cg = CIContext().createCGImage(scaled, from: scaled.extent) else { return nil }
        return NSImage(cgImage: cg, size: NSSize(width: scaled.extent.width, height: scaled.extent.height))
    }
}
