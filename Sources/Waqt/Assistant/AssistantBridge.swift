import Foundation
import Network
import Observation
import Security

/// The running app's end of the MCP channel: a tiny HTTP listener on 127.0.0.1 only (a random free
/// port, never the network) that runs tool calls from `Waqt --mcp`. Each launch makes a new random
/// token; port + token go to `mcp-bridge.json` (0600, only this user can read it). Requests need
/// `Authorization: Bearer <token>`, the right Host, and no browser Origin.
final class AssistantBridge {
    static let shared = AssistantBridge()

    private var listener: NWListener?
    private let queue = DispatchQueue(label: "waqti.assistant.bridge")
    private(set) var token = AssistantBridge.newToken()
    private(set) var port: UInt16?

    static func newToken() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    func start() {
        guard listener == nil, !AppDelegate.snapshotRun else { return }
        let params = NWParameters.tcp
        params.requiredInterfaceType = .loopback
        params.requiredLocalEndpoint = NWEndpoint.hostPort(host: .ipv4(.loopback), port: .any)
        guard let l = try? NWListener(using: params) else { return }
        l.newConnectionHandler = { [weak self] c in self?.accept(c) }
        l.stateUpdateHandler = { [weak self, weak l] st in
            switch st {
            case .ready:
                if let p = l?.port?.rawValue { DispatchQueue.main.async { self?.publish(port: p) } }
            case .failed:
                DispatchQueue.main.async { self?.listener = nil }
            default: break
            }
        }
        listener = l
        l.start(queue: queue)
    }

    private func publish(port: UInt16) {
        self.port = port
        let info = BridgeClient.Info(port: port, token: token, pid: getpid())
        guard let data = try? JSONEncoder().encode(info) else { return }
        let url = BridgeClient.infoURL
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
    }

    // MARK: Requests

    /// Pure check of one request (tested): status code, or nil when it may run.
    static func refusal(method: String, path: String, headers: [String: String], token: String, port: UInt16) -> Int? {
        let host = headers["host"] ?? ""
        guard host == "127.0.0.1:\(port)" || host == "localhost:\(port)" else { return 403 }
        guard headers["origin"] == nil else { return 403 }
        guard method == "POST", path == "/v1/call" else { return 404 }
        guard let auth = headers["authorization"], auth.hasPrefix("Bearer "), constantTimeEqual(String(auth.dropFirst(7)), token) else { return 401 }
        return nil
    }

    static func constantTimeEqual(_ a: String, _ b: String) -> Bool {
        let x = Array(a.utf8), y = Array(b.utf8)
        guard x.count == y.count else { return false }
        return zip(x, y).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
    }

    private func accept(_ c: NWConnection) {
        c.start(queue: queue)
        queue.asyncAfter(deadline: .now() + 30) { c.cancel() }
        receive(c, buffer: Data())
    }

    private func receive(_ c: NWConnection, buffer: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, done, error in
            guard let self else { c.cancel(); return }
            var buf = buffer
            if let data { buf.append(data) }
            guard buf.count < 4 << 20 else { c.cancel(); return }
            let msg: LANWire.Message?
            do { msg = try LANWire.parse(buf) } catch { c.cancel(); return }
            guard let msg else {
                if done || error != nil { c.cancel() } else { self.receive(c, buffer: buf) }
                return
            }
            self.respond(c, msg)
        }
    }

    private func respond(_ c: NWConnection, _ msg: LANWire.Message) {
        let parts = msg.start.split(separator: " ")
        guard parts.count >= 2, let port else { c.cancel(); return }
        let method = String(parts[0]).uppercased(), path = String(parts[1])
        if let status = Self.refusal(method: method, path: path, headers: msg.headers, token: token, port: port) {
            send(c, status, Data())
            return
        }
        guard let body = JSONValue.parse(msg.body), let name = body["name"]?.string else { send(c, 400, Data()); return }
        let args = body["arguments"] ?? .object([:])
        DispatchQueue.main.async {
            let r = WaqtToolbox.live?.call(name, args) ?? .error("Waqti is still starting. Try again in a few seconds.")
            let out: JSONValue = ["result": r.value, "isError": .bool(r.isError), "summary": .string(r.summary)]
            AssistantActivity.shared.record(source: .mcp, name: name, result: r)
            self.send(c, 200, out.data())
        }
    }

    private func send(_ c: NWConnection, _ status: Int, _ body: Data) {
        let out = LANWire.serialize(start: "HTTP/1.1 \(status) \(LANWire.reason(status))",
                                    headers: ["content-type": "application/json", "cache-control": "no-store"], body: body)
        queue.async { c.send(content: out, completion: .contentProcessed { _ in c.cancel() }) }
    }
}

/// Recent actions done through MCP (Claude Desktop / Claude Code), shown in the assistant screen.
@Observable
final class AssistantActivity {
    static let shared = AssistantActivity()
    enum Source { case mcp, chat }
    struct Entry: Identifiable { var id = UUID(); var at = Date(); var source: Source; var name: String; var summary: String; var isError: Bool }
    private(set) var entries: [Entry] = []

    func record(source: Source, name: String, result: ToolResult) {
        guard ToolCatalog.spec(name)?.effect != .read || result.isError else { return }
        entries.append(Entry(source: source, name: name, summary: result.summary, isError: result.isError))
        if entries.count > 30 { entries.removeFirst(entries.count - 30) }
    }
}
