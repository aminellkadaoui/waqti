import CryptoKit
import Foundation
import Network

// Wire protocol of the Wi-Fi (local network) sync between the Mac and the iPhone. See ios/SYNC.md.
// This file is IDENTICAL in Sources/Waqt/Shared/ and ios/Waqti/Sync/ (a Mac unit test checks it).
// No server and no account: the iPhone talks straight to the Mac on the same network (or over a
// private overlay network such as Tailscale). Bodies are encrypted (ChaChaPoly) and every request
// and response is signed (HMAC-SHA256) with a secret that only the two paired devices know.

enum LANWire {
    static let serviceType = "_waqti._tcp"
    static let preferredPort: UInt16 = 52741
    /// Requests older or newer than this (clock difference) are refused.
    static let maxSkew: TimeInterval = 120
    static let maxBody = 32 << 20

    enum Header {
        static let device = "x-waqti-device"
        static let time = "x-waqti-time"
        static let signature = "x-waqti-signature"
    }

    enum Failure: Error, Equatable {
        case timeout, closed, badResponse, tooLarge
        case unauthorized      // 401: the Mac does not know this iPhone (any more) or the signature is wrong
        case status(Int)
    }

    // MARK: Pairing (QR code / 6-digit code)

    /// What the Mac's QR code holds: `waqti://pair?v=1&id=…&n=…&c=123456&p=52741&h=Mac.local,192.168.1.5,100.101.1.2`
    struct Pairing: Equatable {
        var macID: String
        var name: String
        var code: String
        var port: UInt16
        var hosts: [String]
    }

    static func qrString(_ p: Pairing) -> String {
        var c = URLComponents()
        c.scheme = "waqti"; c.host = "pair"
        c.queryItems = [.init(name: "v", value: "1"), .init(name: "id", value: p.macID), .init(name: "n", value: p.name),
                        .init(name: "c", value: p.code), .init(name: "p", value: String(p.port)),
                        .init(name: "h", value: p.hosts.joined(separator: ","))]
        return c.string ?? ""
    }

    static func parsePairing(_ s: String) -> Pairing? {
        guard let c = URLComponents(string: s.trimmingCharacters(in: .whitespacesAndNewlines)),
              c.scheme == "waqti", c.host == "pair" else { return nil }
        var q: [String: String] = [:]
        for i in c.queryItems ?? [] { q[i.name] = i.value ?? "" }
        guard let id = q["id"], !id.isEmpty, let code = q["c"], isCode(code),
              let p = q["p"].flatMap(UInt16.init), p > 0 else { return nil }
        let hosts = (q["h"] ?? "").split(separator: ",").map(String.init).filter { !$0.isEmpty }
        return Pairing(macID: id, name: q["n"] ?? "", code: code, port: p, hosts: hosts)
    }

    static func isCode(_ s: String) -> Bool { s.count == 6 && s.allSatisfy { $0.isASCII && $0.isNumber } }

    /// A random 6-digit code (SystemRandomNumberGenerator is cryptographically secure).
    static func newCode() -> String { String(format: "%06d", Int.random(in: 0..<1_000_000)) }

    /// "host:port" typed by the user (IPv4, name, or [IPv6]:port). Port defaults to `preferredPort`.
    static func parseAddress(_ s: String) -> (host: String, port: UInt16)? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty, !t.contains(" ") else { return nil }
        if t.hasPrefix("["), let end = t.firstIndex(of: "]") {
            let host = String(t[t.index(after: t.startIndex)..<end])
            let rest = t[t.index(after: end)...]
            if rest.isEmpty { return (host, preferredPort) }
            guard rest.hasPrefix(":"), let p = UInt16(rest.dropFirst()), p > 0 else { return nil }
            return (host, p)
        }
        let parts = t.split(separator: ":", omittingEmptySubsequences: false)
        if parts.count == 1 { return (t, preferredPort) }
        if parts.count == 2, !parts[0].isEmpty, let p = UInt16(parts[1]), p > 0 { return (String(parts[0]), p) }
        return nil
    }

    struct PairRequest: Codable {
        var deviceID: String
        var deviceName: String
        var publicKey: Data
        var proof: String
    }

    struct PairResponse: Codable {
        var macID: String
        var macName: String
        var publicKey: Data
        var port: UInt16
        var hosts: [String]
        var confirm: String
    }

    /// Proves the iPhone knows the code shown on the Mac, without sending it.
    static func codeProof(code: String, publicKey: Data, deviceID: String) -> String {
        let key = SymmetricKey(data: SHA256.hash(data: Data("waqti-pair-v1|\(code)".utf8)))
        return hex(HMAC<SHA256>.authenticationCode(for: publicKey + Data(deviceID.utf8), using: key))
    }

    /// Both sides get the same 32-byte secret: Curve25519 key agreement, salted with the pairing code.
    static func sharedSecret(_ mine: Curve25519.KeyAgreement.PrivateKey, peer: Data, code: String) throws -> Data {
        let other = try Curve25519.KeyAgreement.PublicKey(rawRepresentation: peer)
        let shared = try mine.sharedSecretFromKeyAgreement(with: other)
        let key = shared.hkdfDerivedSymmetricKey(using: SHA256.self, salt: Data(code.utf8),
                                                 sharedInfo: Data("waqti-lan-sync-v1".utf8), outputByteCount: 32)
        return key.withUnsafeBytes { Data($0) }
    }

    /// The Mac's answer proves it derived the same secret.
    static func pairConfirm(secret: Data, deviceID: String) -> String {
        hex(HMAC<SHA256>.authenticationCode(for: Data("pair-ok|\(deviceID)".utf8), using: macKey(secret)))
    }

    // MARK: Signing and encryption

    static func macKey(_ secret: Data) -> SymmetricKey { derive(secret, "mac") }
    static func encKey(_ secret: Data) -> SymmetricKey { derive(secret, "enc") }

    private static func derive(_ secret: Data, _ info: String) -> SymmetricKey {
        HKDF<SHA256>.deriveKey(inputKeyMaterial: SymmetricKey(data: secret), info: Data("waqti-\(info)".utf8), outputByteCount: 32)
    }

    /// HMAC-SHA256 over method + path + timestamp + body (the body as sent, i.e. encrypted).
    static func sign(secret: Data, method: String, path: String, timestamp: Int, body: Data) -> String {
        let msg = Data("\(method.uppercased())\n\(path)\n\(timestamp)\n".utf8) + body
        return hex(HMAC<SHA256>.authenticationCode(for: msg, using: macKey(secret)))
    }

    /// The response is tied to the request it answers.
    static func signResponse(secret: Data, status: Int, requestSignature: String, body: Data) -> String {
        let msg = Data("response\n\(status)\n\(requestSignature)\n".utf8) + body
        return hex(HMAC<SHA256>.authenticationCode(for: msg, using: macKey(secret)))
    }

    static func seal(_ plain: Data, secret: Data) throws -> Data {
        if plain.isEmpty { return Data() }
        return try ChaChaPoly.seal(plain, using: encKey(secret)).combined
    }

    static func open(_ data: Data, secret: Data) throws -> Data {
        if data.isEmpty { return Data() }
        return try ChaChaPoly.open(ChaChaPoly.SealedBox(combined: data), using: encKey(secret))
    }

    static func equalHex(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        var diff: UInt8 = 0
        for i in 0..<x.count { diff |= x[i] ^ y[i] }
        return diff == 0
    }

    static func hex<S: Sequence>(_ bytes: S) -> String where S.Element == UInt8 { bytes.map { String(format: "%02x", $0) }.joined() }

    enum Auth: Equatable { case ok, badSignature, clockSkew, replay }

    /// Remembers recent signatures, so a request copied off the network cannot be sent again.
    final class ReplayGuard {
        private var seen: [String: Date] = [:]
        private let lock = NSLock()

        func verify(secret: Data, method: String, path: String, timestamp: String?, signature: String?,
                    body: Data, now: Date = Date()) -> Auth {
            guard let ts = timestamp.flatMap(Int.init), let sig = signature else { return .badSignature }
            guard equalHex(LANWire.sign(secret: secret, method: method, path: path, timestamp: ts, body: body), sig) else { return .badSignature }
            guard abs(now.timeIntervalSince1970 - Double(ts)) <= LANWire.maxSkew else { return .clockSkew }
            lock.lock(); defer { lock.unlock() }
            seen = seen.filter { now.timeIntervalSince($0.value) <= 2 * LANWire.maxSkew }
            if seen[sig] != nil { return .replay }
            seen[sig] = now
            return .ok
        }
    }

    // MARK: Payloads

    /// A list (tasks file or sessions) with the time it last changed on the sender, and its deletions.
    struct Envelope<T: Codable>: Codable {
        var data: T
        var changedAt: Date
        var deleted: [UUID]?
    }

    struct Info: Codable, Equatable {
        var version = 1
        var macID: String
        var name: String
        var port: UInt16
        var hosts: [String]
    }

    struct PrayerLogPayload: Codable, Equatable {
        var log: [String: Bool]
        var late: [String]?
    }

    /// «رمز QR في غرفة أخرى»: the token printed as a QR code, sent by the iPhone to `POST /v1/unlock`.
    struct UnlockRequest: Codable, Equatable { var token: String }
    /// `result`: "unlocked" (a locked block now opens, its name in `block`), "notLocked" (the code is right
    /// but its block is not locked now) or "unknown" (no block has this code).
    struct UnlockResponse: Codable, Equatable {
        var result: String
        var block: String?
    }

    static let unlockPrefix = "waqti-unlock:"
    static func unlockQR(_ token: String) -> String { unlockPrefix + token }
    /// The token in a scanned unlock QR code, nil for any other text.
    static func parseUnlockQR(_ s: String) -> String? {
        let t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        guard t.hasPrefix(unlockPrefix) else { return nil }
        let token = String(t.dropFirst(unlockPrefix.count)).lowercased()
        guard (16...128).contains(token.count), token.allSatisfy({ $0.isHexDigit && $0.isASCII }) else { return nil }
        return token
    }

    // MARK: Minimal HTTP/1.1 (one request per connection)

    struct Message {
        var start: String              // "PUT /v1/tasks HTTP/1.1" or "HTTP/1.1 200 OK"
        var headers: [String: String]  // lower-cased names
        var body: Data
    }

    /// Parses a complete message from `buffer`, or nil if more bytes are needed.
    static func parse(_ buffer: Data) throws -> Message? {
        guard let end = buffer.range(of: Data("\r\n\r\n".utf8)) else {
            if buffer.count > 64 * 1024 { throw Failure.tooLarge }
            return nil
        }
        guard let head = String(data: buffer[buffer.startIndex..<end.lowerBound], encoding: .utf8) else { throw Failure.badResponse }
        var lines = head.components(separatedBy: "\r\n")
        let start = lines.removeFirst()
        var headers: [String: String] = [:]
        for l in lines {
            guard let i = l.firstIndex(of: ":") else { continue }
            headers[l[..<i].trimmingCharacters(in: .whitespaces).lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        let length = Int(headers["content-length"] ?? "0") ?? 0
        guard length >= 0, length <= maxBody else { throw Failure.tooLarge }
        let bodyStart = end.upperBound
        guard buffer.distance(from: bodyStart, to: buffer.endIndex) >= length else { return nil }
        let body = Data(buffer[bodyStart..<buffer.index(bodyStart, offsetBy: length)])
        return Message(start: start, headers: headers, body: body)
    }

    static func serialize(start: String, headers: [String: String], body: Data) -> Data {
        var h = "\(start)\r\n"
        for (k, v) in headers.sorted(by: { $0.key < $1.key }) { h += "\(k): \(v)\r\n" }
        h += "content-length: \(body.count)\r\nconnection: close\r\n\r\n"
        return Data(h.utf8) + body
    }

    static func reason(_ status: Int) -> String {
        switch status {
        case 200: return "OK"
        case 400: return "Bad Request"
        case 401: return "Unauthorized"
        case 403: return "Forbidden"
        case 404: return "Not Found"
        case 413: return "Payload Too Large"
        default: return "Error"
        }
    }

    // MARK: Client

    /// Sends one request over a fresh TCP connection (to a Bonjour service or host:port).
    static func send(to endpoint: NWEndpoint, method: String, path: String, headers: [String: String] = [:],
                     body: Data = Data(), timeout: TimeInterval = 8) async throws -> (status: Int, headers: [String: String], body: Data) {
        let conn = NWConnection(to: endpoint, using: .tcp)
        let queue = DispatchQueue(label: "waqti.lan.client")
        let once = Once()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(status: Int, headers: [String: String], body: Data), Error>) in
                func finish(_ r: Result<(status: Int, headers: [String: String], body: Data), Error>) {
                    guard once.claim() else { return }
                    conn.cancel()
                    cont.resume(with: r)
                }
                var buffer = Data()
                func receive() {
                    conn.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { data, _, done, error in
                        if let data { buffer.append(data) }
                        do {
                            if let m = try parse(buffer) {
                                let parts = m.start.split(separator: " ")
                                guard parts.count >= 2, let st = Int(parts[1]) else { finish(.failure(Failure.badResponse)); return }
                                finish(.success((st, m.headers, m.body))); return
                            }
                        } catch { finish(.failure(error)); return }
                        if let error { finish(.failure(error)); return }
                        if done { finish(.failure(Failure.closed)); return }
                        receive()
                    }
                }
                conn.stateUpdateHandler = { state in
                    switch state {
                    case .ready:
                        let req = serialize(start: "\(method) \(path) HTTP/1.1", headers: headers.merging(["host": "waqti"]) { a, _ in a }, body: body)
                        conn.send(content: req, completion: .contentProcessed { e in if let e { finish(.failure(e)) } })
                        receive()
                    case .failed(let e): finish(.failure(e))
                    case .waiting(let e):
                        // No route (Mac asleep, other network): give up quickly instead of waiting.
                        finish(.failure(e))
                    case .cancelled: finish(.failure(Failure.closed))
                    default: break
                    }
                }
                conn.start(queue: queue)
                queue.asyncAfter(deadline: .now() + timeout) { finish(.failure(Failure.timeout)) }
            }
        } onCancel: { conn.cancel() }
    }

    /// A signed, encrypted request; returns the decrypted response body after checking its signature.
    static func call(_ endpoint: NWEndpoint, secret: Data, deviceID: String, method: String, path: String,
                     body plain: Data = Data(), timeout: TimeInterval = 8, now: Date = Date()) async throws -> Data {
        let body = try seal(plain, secret: secret)
        let ts = Int(now.timeIntervalSince1970)
        let sig = sign(secret: secret, method: method, path: path, timestamp: ts, body: body)
        let r = try await send(to: endpoint, method: method, path: path,
                               headers: [Header.device: deviceID, Header.time: String(ts), Header.signature: sig,
                                         "content-type": "application/octet-stream"],
                               body: body, timeout: timeout)
        if r.status == 401 { throw Failure.unauthorized }
        guard let rs = r.headers[Header.signature],
              equalHex(signResponse(secret: secret, status: r.status, requestSignature: sig, body: r.body), rs) else {
            throw r.status == 200 ? Failure.badResponse : Failure.status(r.status)
        }
        guard r.status == 200 else { throw Failure.status(r.status) }
        return try open(r.body, secret: secret)
    }

    final class Once {
        private var done = false
        private let lock = NSLock()
        func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
    }
}
