import CryptoKit
import Foundation
import Network
import Observation
import Security
import UIKit

/// «عبر شبكة Wi-Fi»: the iPhone talks straight to Waqti on the Mac (same network, or a private
/// overlay network such as Tailscale). No server, no account. Wire protocol: LANSyncWire.swift,
/// contract: ios/SYNC.md. Local edits are always saved on the iPhone first and merged at the next
/// successful sync.
@Observable
final class MacLink {
    private(set) var macID: String? { didSet { UserDefaults.standard.set(macID, forKey: "lan.macID") } }
    private(set) var macName: String? { didSet { UserDefaults.standard.set(macName, forKey: "lan.macName") } }
    private(set) var hosts: [String] { didSet { UserDefaults.standard.set(hosts, forKey: "lan.hosts") } }
    private(set) var port: UInt16 { didSet { UserDefaults.standard.set(Int(port), forKey: "lan.port") } }
    /// «عنوان الماك» typed by the user (host:port), tried after Bonjour.
    var manualAddress: String { didSet { UserDefaults.standard.set(manualAddress, forKey: "lan.manualAddress") } }
    private(set) var lastSync: Date? { didSet { UserDefaults.standard.set(lastSync, forKey: "lan.lastSync") } }
    private(set) var status: String?
    /// The last attempt did not find the Mac.
    private(set) var unreachable = false
    private(set) var busy = false
    private(set) var summary: MacSummary?
    private(set) var prayerMonths: Data?

    @ObservationIgnored private let deviceID: String
    @ObservationIgnored private var endpoint: NWEndpoint?

    init() {
        let d = UserDefaults.standard
        macID = d.string(forKey: "lan.macID")
        macName = d.string(forKey: "lan.macName")
        hosts = d.stringArray(forKey: "lan.hosts") ?? []
        port = UInt16(clamping: d.integer(forKey: "lan.port")) == 0 ? LANWire.preferredPort : UInt16(clamping: d.integer(forKey: "lan.port"))
        manualAddress = d.string(forKey: "lan.manualAddress") ?? ""
        lastSync = d.object(forKey: "lan.lastSync") as? Date
        deviceID = d.string(forKey: "lan.deviceID") ?? { let n = UUID().uuidString; d.set(n, forKey: "lan.deviceID"); return n }()
    }

    var isPaired: Bool { macID.flatMap(Keychain.secret) != nil }

    /// Edits made on this iPhone since the last sync with the Mac.
    func hasPendingChanges(tasks: TaskStore, focus: FocusStore) -> Bool {
        max(tasks.lastLocalChange, focus.lastLocalChange) > (lastSync ?? .distantPast)
    }

    // MARK: Pairing

    enum PairError: Error { case notFound, wrongCode, failed }

    /// Pairs with the Mac that shows `code` (from its QR code, or typed). Tries Bonjour, then the QR's addresses.
    @MainActor
    func pair(code: String, qr: LANWire.Pairing?) async -> PairError? {
        busy = true
        defer { busy = false }
        var list = await Self.browse(macID: qr?.macID, timeout: qr == nil ? 4 : 2.5)
        if let qr { list += qr.hosts.compactMap { Self.hostPort($0, qr.port) } }
        if let a = LANWire.parseAddress(manualAddress), let e = Self.hostPort(a.host, a.port) { list.append(e) }
        guard !list.isEmpty else { return .notFound }
        let key = Curve25519.KeyAgreement.PrivateKey()
        let req = LANWire.PairRequest(deviceID: deviceID, deviceName: UIDevice.current.name, publicKey: key.publicKey.rawRepresentation,
                                      proof: LANWire.codeProof(code: code, publicKey: key.publicKey.rawRepresentation, deviceID: deviceID))
        guard let body = try? JSONEncoder().encode(req) else { return .failed }
        var reached = false
        for e in list {
            guard let r = try? await LANWire.send(to: e, method: "POST", path: "/v1/pair", headers: ["content-type": "application/json"],
                                                  body: body, timeout: 4) else { continue }
            reached = true
            guard r.status == 200, let resp = try? JSONDecoder().decode(LANWire.PairResponse.self, from: r.body),
                  let secret = try? LANWire.sharedSecret(key, peer: resp.publicKey, code: code),
                  LANWire.equalHex(resp.confirm, LANWire.pairConfirm(secret: secret, deviceID: deviceID)) else { continue }
            if let old = macID { Keychain.set(nil, for: old) }
            Keychain.set(secret, for: resp.macID)
            macID = resp.macID; macName = resp.macName; hosts = resp.hosts; port = resp.port
            endpoint = e
            status = nil; unreachable = false; lastSync = nil
            return nil
        }
        return reached ? .wrongCode : .notFound
    }

    /// Forgets the Mac (and tells it, if it can be reached).
    @MainActor
    func unpair() async {
        if let id = macID, let secret = Keychain.secret(id), let e = endpoint {
            _ = try? await LANWire.call(e, secret: secret, deviceID: deviceID, method: "DELETE", path: "/v1/pair", timeout: 3)
        }
        if let id = macID { Keychain.set(nil, for: id) }
        macID = nil; macName = nil; hosts = []; endpoint = nil
        summary = nil; prayerMonths = nil; lastSync = nil; status = nil; unreachable = false
    }

    // MARK: Sync

    @MainActor
    func sync(tasks: TaskStore, focus: FocusStore, log: PrayerLogStore) async {
        guard !busy, let id = macID, let secret = Keychain.secret(id) else { return }
        busy = true
        defer { busy = false }
        guard let e = await reach(id: id, secret: secret) else {
            unreachable = true
            status = String(localized: "الماك غير متاح على هذه الشبكة")
            return
        }
        unreachable = false
        do {
            let enc = JSONEncoder(), dec = JSONDecoder()
            func call(_ method: String, _ path: String, _ body: Data = Data()) async throws -> Data {
                try await LANWire.call(e, secret: secret, deviceID: deviceID, method: method, path: path, body: body)
            }

            // Tasks: send ours, the Mac merges (with its base for this iPhone) and returns the result.
            let sentTasks = tasks.file, sentTaskDeletes = tasks.deletedIDs
            let t = try dec.decode(LANWire.Envelope<TaskStore.File>.self, from: try await call("PUT", "/v1/tasks",
                try enc.encode(LANWire.Envelope(data: sentTasks, changedAt: tasks.lastLocalChange, deleted: Array(sentTaskDeletes)))))
            // Edits made here while the request was on its way win over the answer.
            let now = tasks.file
            let mergedTasks = SyncMerge.merge(local: now.tasks, localFileDate: tasks.lastLocalChange, remote: t.data.tasks, remoteFileDate: t.changedAt,
                                              base: SyncMerge.base(of: sentTasks.tasks), deletedHere: tasks.deletedIDs.subtracting(sentTaskDeletes)).items
            let changedHere = now.projects != sentTasks.projects || now.views != sentTasks.views
            var file = TaskStore.File(tasks: mergedTasks, projects: changedHere ? now.projects : t.data.projects,
                                      views: changedHere ? now.views : t.data.views)
            if file.views.isEmpty { file.views = now.views }
            if file.tasks != now.tasks || file.projects != now.projects || file.views != now.views { tasks.replace(with: file) }

            let sentSessions = focus.sessions, sentSessionDeletes = focus.deletedIDs
            let s = try dec.decode(LANWire.Envelope<[FocusSession]>.self, from: try await call("PUT", "/v1/sessions",
                try enc.encode(LANWire.Envelope(data: sentSessions, changedAt: focus.lastLocalChange, deleted: Array(sentSessionDeletes)))))
            let mergedSessions = SyncMerge.merge(local: focus.sessions, localFileDate: focus.lastLocalChange, remote: s.data, remoteFileDate: s.changedAt,
                                                 base: SyncMerge.base(of: sentSessions), deletedHere: focus.deletedIDs.subtracting(sentSessionDeletes))
                .items.sorted { $0.start < $1.start }
            if mergedSessions != focus.sessions { focus.replace(with: mergedSessions) }

            // Prayer marks: each side adds the marks it does not have (its own marks win).
            let p = try dec.decode(LANWire.PrayerLogPayload.self, from: try await call("PUT", "/v1/prayer-log",
                try enc.encode(LANWire.PrayerLogPayload(log: log.manual, late: nil))))
            log.merge(p.log, late: p.late)

            summary = try? dec.decode(MacSummary.self, from: try await call("GET", "/v1/summary"))
            let months = try await call("GET", "/v1/prayer-months")
            prayerMonths = ((try? dec.decode([PrayerMonth].self, from: months))?.isEmpty == false) ? months : nil

            lastSync = Date()
            status = nil
        } catch LANWire.Failure.unauthorized {
            status = String(localized: "ألغى الماك الربط مع هذا الآيفون. اربطه من جديد.")
        } catch {
            unreachable = true
            status = String(localized: "تعذّرت المزامنة: \(error.localizedDescription)")
        }
    }

    enum UnlockOutcome: Equatable { case unlocked(String), notLocked(String), unknown, notReachable, notPaired }

    /// «افتح قفل الحظر»: sends the token of a scanned «رمز QR» lock to the paired Mac (`POST /v1/unlock`).
    @MainActor
    func unlock(token: String) async -> UnlockOutcome {
        guard let id = macID, let secret = Keychain.secret(id) else { return .notPaired }
        busy = true
        defer { busy = false }
        guard let e = await reach(id: id, secret: secret) else { unreachable = true; return .notReachable }
        unreachable = false
        do {
            let body = try JSONEncoder().encode(LANWire.UnlockRequest(token: token))
            let d = try await LANWire.call(e, secret: secret, deviceID: deviceID, method: "POST", path: "/v1/unlock", body: body)
            let r = try JSONDecoder().decode(LANWire.UnlockResponse.self, from: d)
            switch r.result {
            case "unlocked": return .unlocked(r.block ?? "")
            case "notLocked": return .notLocked(r.block ?? "")
            default: return .unknown
            }
        } catch LANWire.Failure.unauthorized {
            return .notPaired
        } catch {
            return .notReachable
        }
    }

    /// Imports the Mac's prayer months (the newest sheet wins day by day, as on the Mac).
    func importPrayerMonths(into prayers: PrayerStore) -> Int {
        guard let d = prayerMonths, let months = try? JSONDecoder().decode([PrayerMonth].self, from: d) else { return 0 }
        for m in months { prayers.add(m) }
        return months.count
    }

    /// Finds the Mac: Bonjour first, then «عنوان الماك», then the addresses it gave us (home network,
    /// Tailscale…). The first one that answers a signed /v1/info wins.
    @MainActor
    private func reach(id: String, secret: Data) async -> NWEndpoint? {
        var list: [NWEndpoint] = []
        if let e = endpoint { list.append(e) }
        list += await Self.browse(macID: id, timeout: 2)
        if let a = LANWire.parseAddress(manualAddress), let e = Self.hostPort(a.host, a.port) { list.append(e) }
        list += hosts.compactMap { Self.hostPort($0, port) }
        for e in list {
            do {
                let d = try await LANWire.call(e, secret: secret, deviceID: deviceID, method: "GET", path: "/v1/info", timeout: 3)
                if let info = try? JSONDecoder().decode(LANWire.Info.self, from: d), info.macID == id {
                    macName = info.name; hosts = info.hosts; port = info.port
                    endpoint = e
                    return e
                }
            } catch LANWire.Failure.unauthorized {
                status = String(localized: "ألغى الماك الربط مع هذا الآيفون. اربطه من جديد.")
                continue
            } catch { continue }
        }
        endpoint = nil
        return nil
    }

    private static func hostPort(_ host: String, _ port: UInt16) -> NWEndpoint? {
        guard !host.isEmpty, let p = NWEndpoint.Port(rawValue: port) else { return nil }
        return .hostPort(host: NWEndpoint.Host(host), port: p)
    }

    /// Bonjour services `_waqti._tcp` on this network; only the one with TXT `id` = `macID` when given.
    static func browse(macID: String?, timeout: TimeInterval) async -> [NWEndpoint] {
        let b = NWBrowser(for: .bonjourWithTXTRecord(type: LANWire.serviceType, domain: nil), using: .tcp)
        let queue = DispatchQueue(label: "waqti.lan.browse")
        let once = LANWire.Once()
        return await withCheckedContinuation { (cont: CheckedContinuation<[NWEndpoint], Never>) in
            var found: [NWEndpoint] = []
            func finish() {
                guard once.claim() else { return }
                b.cancel()
                cont.resume(returning: found)
            }
            b.browseResultsChangedHandler = { results, _ in
                found = results.compactMap { r -> NWEndpoint? in
                    if let macID {
                        guard case let .bonjour(txt) = r.metadata, txt["id"] == macID else { return nil }
                    }
                    return r.endpoint
                }
                if macID != nil && !found.isEmpty { finish() }
            }
            b.stateUpdateHandler = { st in
                if case .failed = st { finish() }
            }
            b.start(queue: queue)
            queue.asyncAfter(deadline: .now() + timeout) { finish() }
        }
    }
}

/// The shared secret for each paired Mac, in the iPhone's Keychain.
enum Keychain {
    private static let service = "app.waqt.lan-sync"

    static func secret(_ account: String) -> Data? {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service,
                                kSecAttrAccount as String: account, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        return SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess ? out as? Data : nil
    }

    static func set(_ secret: Data?, for account: String) {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
        SecItemDelete(q as CFDictionary)
        guard let secret else { return }
        var add = q
        add[kSecValueData as String] = secret
        // Readable after the first unlock, so the sync can finish when the app goes to the background.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(add as CFDictionary, nil)
    }
}
