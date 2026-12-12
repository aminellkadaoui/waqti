import CryptoKit
import Network
import XCTest
@testable import Waqt

/// Wi-Fi sync (LANSyncWire.swift, LANSyncServer.swift): signing, pairing, merge through the endpoints,
/// and a real loopback listener.
final class LANSyncTests: XCTestCase {
    final class MemoryData: LANSyncData {
        var tasksFile = TaskStore.File(tasks: [], projects: [], views: [])
        var tasksChangedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var tasksDeleted: Set<UUID> = []
        func replaceTasks(_ f: TaskStore.File) { tasksFile = f }
        var sessions: [FocusSession] = []
        var sessionsChangedAt = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var sessionsDeleted: Set<UUID> = []
        func replaceSessions(_ s: [FocusSession]) { sessions = s }
        var log: [String: Bool] = ["fajr@1": true]
        var prayerLog: LANWire.PrayerLogPayload { .init(log: log, late: ["fajr@1"]) }
        func addPrayerMarks(_ marks: [String: Bool]) { for (k, v) in marks where log[k] == nil { log[k] = v } }
        func prayerMonthsData() -> Data? { Data("[]".utf8) }
        func summary() -> SyncSummary { SyncSummary(day: "2026-12-12", device: "Test Mac", total: 60, apps: [], sites: []) }
    }

    let secret = Data(repeating: 7, count: 32)
    var defaults: UserDefaults!

    override func setUp() {
        defaults = UserDefaults(suiteName: "waqti.lan.tests.\(UUID().uuidString)")
    }

    func task(_ title: String) -> TaskItem { TaskItem(title: title, createdAt: Date(timeIntervalSinceReferenceDate: 800_000_000)) }

    // MARK: HMAC and replay window

    func testSignatureVerifies() {
        let now = Date()
        let ts = Int(now.timeIntervalSince1970)
        let body = Data("hello".utf8)
        let sig = LANWire.sign(secret: secret, method: "PUT", path: "/v1/tasks", timestamp: ts, body: body)
        let g = LANWire.ReplayGuard()
        XCTAssertEqual(g.verify(secret: secret, method: "PUT", path: "/v1/tasks", timestamp: String(ts), signature: sig, body: body, now: now), .ok)
        // Same request again: refused.
        XCTAssertEqual(g.verify(secret: secret, method: "PUT", path: "/v1/tasks", timestamp: String(ts), signature: sig, body: body, now: now), .replay)
    }

    func testTamperedOrWrongSecretFails() {
        let now = Date(), ts = Int(now.timeIntervalSince1970)
        let sig = LANWire.sign(secret: secret, method: "PUT", path: "/v1/tasks", timestamp: ts, body: Data("a".utf8))
        let g = LANWire.ReplayGuard()
        XCTAssertEqual(g.verify(secret: secret, method: "PUT", path: "/v1/tasks", timestamp: String(ts), signature: sig, body: Data("b".utf8), now: now), .badSignature)
        XCTAssertEqual(g.verify(secret: secret, method: "GET", path: "/v1/tasks", timestamp: String(ts), signature: sig, body: Data("a".utf8), now: now), .badSignature)
        XCTAssertEqual(g.verify(secret: secret, method: "PUT", path: "/v1/sessions", timestamp: String(ts), signature: sig, body: Data("a".utf8), now: now), .badSignature)
        XCTAssertEqual(g.verify(secret: Data(repeating: 8, count: 32), method: "PUT", path: "/v1/tasks", timestamp: String(ts), signature: sig, body: Data("a".utf8), now: now), .badSignature)
        XCTAssertEqual(g.verify(secret: secret, method: "PUT", path: "/v1/tasks", timestamp: String(ts + 1), signature: sig, body: Data("a".utf8), now: now), .badSignature)
        XCTAssertEqual(g.verify(secret: secret, method: "PUT", path: "/v1/tasks", timestamp: nil, signature: sig, body: Data("a".utf8), now: now), .badSignature)
    }

    func testClockSkewWindow() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let g = LANWire.ReplayGuard()
        for (offset, expected) in [(-119, LANWire.Auth.ok), (119, .ok), (-121, .clockSkew), (121, .clockSkew), (-3600, .clockSkew)] {
            let ts = Int(now.timeIntervalSince1970) + offset
            let sig = LANWire.sign(secret: secret, method: "GET", path: "/v1/info", timestamp: ts, body: Data())
            XCTAssertEqual(g.verify(secret: secret, method: "GET", path: "/v1/info", timestamp: String(ts), signature: sig, body: Data(), now: now), expected, "offset \(offset)")
        }
    }

    func testSealOpen() throws {
        let plain = Data("مهامي".utf8)
        let sealed = try LANWire.seal(plain, secret: secret)
        XCTAssertNotEqual(sealed, plain)
        XCTAssertEqual(try LANWire.open(sealed, secret: secret), plain)
        XCTAssertThrowsError(try LANWire.open(sealed, secret: Data(repeating: 1, count: 32)))
        var bad = sealed; bad[bad.count - 1] ^= 1
        XCTAssertThrowsError(try LANWire.open(bad, secret: secret))
    }

    // MARK: Pairing payload

    func testQRPayloadRoundTrip() {
        let p = LANWire.Pairing(macID: UUID().uuidString, name: "ماك المكتب & Co", code: "042917", port: 52741,
                                hosts: ["Mac.local", "192.168.1.20", "100.101.2.3"])
        let s = LANWire.qrString(p)
        XCTAssertTrue(s.hasPrefix("waqti://pair?"))
        XCTAssertEqual(LANWire.parsePairing(s), p)
        XCTAssertNil(LANWire.parsePairing("https://example.com"))
        XCTAssertNil(LANWire.parsePairing(s.replacingOccurrences(of: "c=042917", with: "c=42917")))
        XCTAssertNil(LANWire.parsePairing("waqti://pair?id=x&c=123456"))  // no port
    }

    func testCodesAndAddresses() {
        for _ in 0..<50 { XCTAssertTrue(LANWire.isCode(LANWire.newCode())) }
        XCTAssertFalse(LANWire.isCode("12345a"))
        XCTAssertTrue(LANWire.parseAddress("100.64.1.2:6000")! == ("100.64.1.2", 6000))
        XCTAssertTrue(LANWire.parseAddress(" mac.local ")! == ("mac.local", LANWire.preferredPort))
        XCTAssertTrue(LANWire.parseAddress("[fe80::1]:80")! == ("fe80::1", 80))
        XCTAssertNil(LANWire.parseAddress("a:b:c"))
        XCTAssertNil(LANWire.parseAddress("host:0"))
        XCTAssertTrue(LANSyncServer.isTailscale("100.100.1.1"))
        XCTAssertFalse(LANSyncServer.isTailscale("100.1.1.1"))
        XCTAssertEqual(LANSyncServer.orderedAddresses(["100.90.0.1", "8.8.8.8", "192.168.1.5", "10.0.0.2"]),
                       ["192.168.1.5", "10.0.0.2", "100.90.0.1", "8.8.8.8"])
    }

    // MARK: Pairing through the service

    func pairedService(_ data: MemoryData) throws -> (LANSyncService, String, Data) {
        let s = LANSyncService(macID: "MAC", name: "Test Mac", secrets: MemorySecretStore(), defaults: defaults)
        s.data = data
        XCTAssertEqual(pairRequest(s, code: "000000").status, 403)  // pairing not open
        s.openPairing()
        let code = try XCTUnwrap(s.pairingCode)
        let key = Curve25519.KeyAgreement.PrivateKey()
        let req = LANWire.PairRequest(deviceID: "PHONE", deviceName: "iPhone", publicKey: key.publicKey.rawRepresentation,
                                      proof: LANWire.codeProof(code: code, publicKey: key.publicKey.rawRepresentation, deviceID: "PHONE"))
        let r = s.handle(method: "POST", path: "/v1/pair", headers: [:], body: try JSONEncoder().encode(req))
        XCTAssertEqual(r.status, 200)
        let resp = try JSONDecoder().decode(LANWire.PairResponse.self, from: r.body)
        let secret = try LANWire.sharedSecret(key, peer: resp.publicKey, code: code)
        XCTAssertEqual(resp.confirm, LANWire.pairConfirm(secret: secret, deviceID: "PHONE"))
        XCTAssertEqual(s.devices.map(\.id), ["PHONE"])
        XCTAssertNil(s.pairingCode, "a code works once")
        return (s, "PHONE", secret)
    }

    func pairRequest(_ s: LANSyncService, code: String) -> LANSyncService.Response {
        let key = Curve25519.KeyAgreement.PrivateKey()
        let req = LANWire.PairRequest(deviceID: "X", deviceName: "x", publicKey: key.publicKey.rawRepresentation,
                                      proof: LANWire.codeProof(code: code, publicKey: key.publicKey.rawRepresentation, deviceID: "X"))
        return s.handle(method: "POST", path: "/v1/pair", headers: [:], body: (try? JSONEncoder().encode(req)) ?? Data())
    }

    func testWrongCodesRenewTheCode() throws {
        let s = LANSyncService(macID: "MAC", name: "Mac", secrets: MemorySecretStore(), defaults: defaults)
        s.openPairing()
        let first = try XCTUnwrap(s.pairingCode)
        let wrong = first == "111111" ? "222222" : "111111"
        for _ in 0..<5 { XCTAssertEqual(pairRequest(s, code: wrong).status, 403) }
        XCTAssertNotNil(s.pairingCode)
        XCTAssertTrue(s.devices.isEmpty)
    }

    /// Sends a signed, encrypted request straight to the service (no network).
    func call(_ s: LANSyncService, _ secret: Data, _ method: String, _ path: String, _ plain: Data = Data(),
              device: String = "PHONE") throws -> (Int, Data) {
        let body = try LANWire.seal(plain, secret: secret)
        let ts = Int(Date().timeIntervalSince1970)
        let sig = LANWire.sign(secret: secret, method: method, path: path, timestamp: ts, body: body)
        let r = s.handle(method: method, path: path, headers: [LANWire.Header.device: device, LANWire.Header.time: String(ts),
                                                               LANWire.Header.signature: sig], body: body)
        guard r.status != 401 else { return (401, Data()) }
        XCTAssertEqual(r.headers[LANWire.Header.signature], LANWire.signResponse(secret: secret, status: r.status, requestSignature: sig, body: r.body))
        return (r.status, try LANWire.open(r.body, secret: secret))
    }

    func testUnknownDeviceOrWrongSecretIsRefused() throws {
        let data = MemoryData()
        let (s, _, secret) = try pairedService(data)
        XCTAssertEqual(try call(s, secret, "GET", "/v1/info", device: "OTHER").0, 401)
        XCTAssertEqual(try call(s, Data(repeating: 9, count: 32), "GET", "/v1/info").0, 401)
        XCTAssertEqual(s.handle(method: "GET", path: "/v1/info", headers: [:], body: Data()).status, 401)
        XCTAssertEqual(try call(s, secret, "GET", "/v1/info").0, 200)
        withExtendedLifetime(data) {}
    }

    func testUnlockEndpoint() throws {
        let data = MemoryData()
        let (s, _, secret) = try pairedService(data)
        var got: [String] = []
        s.unlock = { token in got.append(token); return LANWire.UnlockResponse(result: token == "ab12" ? "unlocked" : "unknown", block: "X") }
        let (status, out) = try call(s, secret, "POST", "/v1/unlock", try JSONEncoder().encode(LANWire.UnlockRequest(token: "ab12")))
        XCTAssertEqual(status, 200)
        XCTAssertEqual(try JSONDecoder().decode(LANWire.UnlockResponse.self, from: out), LANWire.UnlockResponse(result: "unlocked", block: "X"))
        XCTAssertEqual(try call(s, secret, "POST", "/v1/unlock", Data("{}".utf8)).0, 400)
        // Not paired: refused before it reaches the blocks.
        XCTAssertEqual(try call(s, Data(repeating: 7, count: 32), "POST", "/v1/unlock", try JSONEncoder().encode(LANWire.UnlockRequest(token: "ab12"))).0, 401)
        XCTAssertEqual(got, ["ab12"])
        withExtendedLifetime(data) {}
    }

    // MARK: Merge round-trip through the endpoints

    func testTasksMergeRoundTrip() throws {
        let data = MemoryData()
        let a = task("A"), b = task("B"), c = task("C")
        data.tasksFile = TaskStore.File(tasks: [a, b, c], projects: ["Work"], views: [])
        let (s, _, secret) = try pairedService(data)

        // First exchange: the iPhone has nothing yet and gets the Mac's tasks.
        let empty = LANWire.Envelope(data: TaskStore.File(tasks: [], projects: [], views: []), changedAt: .distantPast, deleted: [])
        var (st, out) = try call(s, secret, "PUT", "/v1/tasks", try JSONEncoder().encode(empty))
        XCTAssertEqual(st, 200)
        var got = try JSONDecoder().decode(LANWire.Envelope<TaskStore.File>.self, from: out)
        XCTAssertEqual(Set(got.data.tasks.map(\.title)), ["A", "B", "C"])

        // The iPhone edits A, deletes B and adds D; meanwhile the Mac edits C and adds E.
        var phone = got.data
        phone.tasks[phone.tasks.firstIndex { $0.id == a.id }!].title = "A (iPhone)"
        phone.tasks[phone.tasks.firstIndex { $0.id == a.id }!].updatedAt = Date()
        phone.tasks.removeAll { $0.id == b.id }
        phone.tasks.append(task("D"))
        data.tasksFile.tasks[2].title = "C (Mac)"
        data.tasksFile.tasks.append(task("E"))

        (st, out) = try call(s, secret, "PUT", "/v1/tasks", try JSONEncoder().encode(
            LANWire.Envelope(data: phone, changedAt: Date(), deleted: [b.id])))
        XCTAssertEqual(st, 200)
        got = try JSONDecoder().decode(LANWire.Envelope<TaskStore.File>.self, from: out)
        let expected: Set = ["A (iPhone)", "C (Mac)", "D", "E"]
        XCTAssertEqual(Set(got.data.tasks.map(\.title)), expected)
        XCTAssertEqual(Set(data.tasksFile.tasks.map(\.title)), expected, "saved on the Mac")
        XCTAssertEqual(data.tasksFile.projects, ["Work"])

        // GET returns the same.
        (st, out) = try call(s, secret, "GET", "/v1/tasks")
        XCTAssertEqual(Set(try JSONDecoder().decode(LANWire.Envelope<TaskStore.File>.self, from: out).data.tasks.map(\.title)), expected)
    }

    func testSessionsPrayerAndSummary() throws {
        let data = MemoryData()
        let (s, _, secret) = try pairedService(data)
        let session = FocusSession(title: "Read", start: Date(timeIntervalSinceReferenceDate: 800_000_000), plannedEnd: Date(timeIntervalSinceReferenceDate: 800_001_500))
        var (st, out) = try call(s, secret, "PUT", "/v1/sessions", try JSONEncoder().encode(
            LANWire.Envelope(data: [session], changedAt: Date(), deleted: nil)))
        XCTAssertEqual(st, 200)
        XCTAssertEqual(try JSONDecoder().decode(LANWire.Envelope<[FocusSession]>.self, from: out).data.map(\.id), [session.id])
        XCTAssertEqual(data.sessions.map(\.id), [session.id])

        (st, out) = try call(s, secret, "PUT", "/v1/prayer-log", try JSONEncoder().encode(
            LANWire.PrayerLogPayload(log: ["fajr@1": false, "dhuhr@2": true], late: nil)))
        let log = try JSONDecoder().decode(LANWire.PrayerLogPayload.self, from: out)
        XCTAssertEqual(log.log, ["fajr@1": true, "dhuhr@2": true], "the Mac's own marks win")
        XCTAssertEqual(log.late, ["fajr@1"])

        (st, out) = try call(s, secret, "GET", "/v1/summary")
        XCTAssertEqual(try JSONDecoder().decode(SyncSummary.self, from: out).total, 60)
        XCTAssertEqual(try call(s, secret, "GET", "/v1/prayer-months").1, Data("[]".utf8))
        XCTAssertEqual(try call(s, secret, "GET", "/v1/nothing").0, 404)

        // The iPhone unpairs itself.
        XCTAssertEqual(try call(s, secret, "DELETE", "/v1/pair").0, 200)
        XCTAssertTrue(s.devices.isEmpty)
        XCTAssertEqual(try call(s, secret, "GET", "/v1/info").0, 401)
    }

    // MARK: Loopback: a real listener, reached with URLSession and with the iPhone's client

    func testLoopbackListener() async throws {
        let data = MemoryData()
        data.tasksFile = TaskStore.File(tasks: [task("Loop")], projects: [], views: [])
        let (s, device, secret) = try pairedService(data)
        let server = LANHTTPServer { m, p, h, b in s.handle(method: m, path: p, headers: h, body: b) }
        let ready = expectation(description: "listening")
        var port: UInt16 = 0
        server.onState = { st, p in if case .ready = st, let p { port = p; ready.fulfill() } }
        try server.start(port: nil, service: nil)
        await fulfillment(of: [ready], timeout: 5)
        defer { server.stop() }

        // Unsigned request with URLSession: refused.
        let (_, resp) = try await URLSession.shared.data(from: URL(string: "http://127.0.0.1:\(port)/v1/info")!)
        XCTAssertEqual((resp as? HTTPURLResponse)?.statusCode, 401)

        let endpoint = NWEndpoint.hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!)
        let info = try JSONDecoder().decode(LANWire.Info.self, from: try await LANWire.call(endpoint, secret: secret, deviceID: device, method: "GET", path: "/v1/info"))
        XCTAssertEqual(info.macID, "MAC")
        let tasks = try JSONDecoder().decode(LANWire.Envelope<TaskStore.File>.self,
                                             from: try await LANWire.call(endpoint, secret: secret, deviceID: device, method: "GET", path: "/v1/tasks"))
        XCTAssertEqual(tasks.data.tasks.map(\.title), ["Loop"])
        do {
            _ = try await LANWire.call(endpoint, secret: Data(repeating: 3, count: 32), deviceID: device, method: "GET", path: "/v1/info")
            XCTFail("wrong secret must fail")
        } catch { XCTAssertEqual(error as? LANWire.Failure, .unauthorized) }
    }

    // MARK: Same wire file on both platforms

    func testWireFileIsIdenticalOnTheIPhone() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let mac = try String(contentsOf: root.appendingPathComponent("Sources/Waqt/Shared/LANSyncWire.swift"), encoding: .utf8)
        let ios = try String(contentsOf: root.appendingPathComponent("ios/Waqti/Sync/LANSyncWire.swift"), encoding: .utf8)
        XCTAssertEqual(mac, ios, "copy Sources/Waqt/Shared/LANSyncWire.swift to ios/Waqti/Sync/")
    }
}
