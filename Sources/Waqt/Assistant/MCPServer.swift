import Foundation

/// A minimal MCP server (Model Context Protocol, JSON-RPC 2.0 over stdio, newline-delimited) so
/// Claude Desktop, Claude Code or any MCP client controls Waqti from chat:
///
///     /Applications/Waqti.app/Contents/MacOS/Waqt --mcp
///
/// The process does not start the app UI. Each tool call goes to the RUNNING Waqti through
/// `AssistantBridge` (127.0.0.1, random port, random token in a 0600 file): the app owns all data.
/// When Waqti is closed, read-only tools run from the data files and actions say «open Waqti».
enum MCPServer {
    static let latestVersion = "2025-06-18"
    static let supportedVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]

    static let instructions = """
    Waqti (وقتي) is the user's local Mac app for tasks, focus sessions, website/app blocking, prayer times and time tracking. \
    Reply in the user's language (often Arabic). Before locking a block list or ending a session, tell the user what will happen. \
    A locked block list can only get stricter: never try to remove or loosen it. For «how do I…» questions call app_guide.
    """

    // MARK: JSON-RPC handling (pure: tested in AssistantTests)

    final class Handler {
        /// Runs a tool (live app, or files when the app is closed).
        var call: (String, JSONValue) -> ToolResult
        var version: String

        init(version: String = Handler.appVersion, call: @escaping (String, JSONValue) -> ToolResult) {
            self.version = version; self.call = call
        }

        static var appVersion: String { Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "dev" }

        /// One incoming line → the reply line (nil for notifications and responses).
        func handle(line: String) -> String? {
            guard let msg = JSONValue.parse(line) else { return reply(id: .null, error: (-32700, "Parse error")) }
            if let batch = msg.array {
                let out = batch.compactMap { handle(message: $0) }
                return out.isEmpty ? nil : JSONValue.array(out).text()
            }
            return handle(message: msg)?.text()
        }

        func handle(message m: JSONValue) -> JSONValue? {
            guard m.object != nil, m["jsonrpc"]?.string == "2.0" else {
                return response(id: m["id"] ?? .null, error: (-32600, "Invalid Request"))
            }
            guard let method = m["method"]?.string else { return nil }   // a response from the client: ignore
            let id = m["id"]
            let params = m["params"] ?? .object([:])
            guard let id, !id.isNull else { return nil }                // notification (initialized, cancelled…)
            switch method {
            case "initialize":
                let asked = params["protocolVersion"]?.string ?? latestVersion
                let v = supportedVersions.contains(asked) ? asked : latestVersion
                return response(id: id, result: [
                    "protocolVersion": .string(v),
                    "capabilities": ["tools": ["listChanged": false], "resources": ["listChanged": false, "subscribe": false]],
                    "serverInfo": ["name": "waqti", "title": "وقتي · Waqti", "version": .string(version)],
                    "instructions": .string(instructions),
                ])
            case "ping":
                return response(id: id, result: .object([:]))
            case "tools/list":
                return response(id: id, result: ["tools": .array(ToolCatalog.all.map(\.mcp))])
            case "tools/call":
                guard let name = params["name"]?.string else { return response(id: id, error: (-32602, "Missing tool name")) }
                guard ToolCatalog.spec(name) != nil else { return response(id: id, error: (-32602, "Unknown tool: \(name)")) }
                let r = call(name, params["arguments"] ?? .object([:]))
                return response(id: id, result: ["content": [["type": "text", "text": .string(r.value.text(pretty: true))]], "isError": .bool(r.isError)])
            case "resources/list":
                return response(id: id, result: ["resources": .array(Self.resources.map { ["uri": .string($0.uri), "name": .string($0.name), "title": .string($0.title), "description": .string($0.description), "mimeType": .string($0.mime)] })])
            case "resources/templates/list":
                return response(id: id, result: ["resourceTemplates": []])
            case "resources/read":
                guard let uri = params["uri"]?.string, let r = Self.resources.first(where: { $0.uri == uri }) else {
                    return response(id: id, error: (-32002, "Resource not found"))
                }
                return response(id: id, result: ["contents": [["uri": .string(r.uri), "mimeType": .string(r.mime), "text": .string(r.text())]]])
            case "prompts/list":
                return response(id: id, result: ["prompts": []])
            case "logging/setLevel":
                return response(id: id, result: .object([:]))
            default:
                return response(id: id, error: (-32601, "Method not found: \(method)"))
            }
        }

        private func response(id: JSONValue, result: JSONValue) -> JSONValue { ["jsonrpc": "2.0", "id": id, "result": result] }
        private func response(id: JSONValue, error: (Int, String)) -> JSONValue {
            ["jsonrpc": "2.0", "id": id, "error": ["code": .num(error.0), "message": .string(error.1)]]
        }
        private func reply(id: JSONValue, error: (Int, String)) -> String { response(id: id, error: error).text() }

        struct Resource { var uri, name, title, description, mime: String; var text: () -> String }
        static let resources: [Resource] = [
            Resource(uri: "waqti://guide", name: "guide", title: "دليل وقتي · Waqti app map",
                     description: "Every screen, feature and setting: where it is, what it does, how to use it (Arabic + English).",
                     mime: "text/markdown", text: { AppGuide.markdown() }),
            Resource(uri: "waqti://tools", name: "tools", title: "أدوات وقتي · Waqti tools",
                     description: "What each tool does and which ones change data.", mime: "text/markdown",
                     text: { ToolCatalog.all.map { "- `\($0.name)` (\($0.effect.rawValue)): \($0.en) / \($0.ar)" }.joined(separator: "\n") }),
        ]
    }

    // MARK: stdio

    /// `Waqt --mcp`: serve until stdin closes. Never returns.
    static func runStdio() -> Never {
        setvbuf(stdout, nil, _IOLBF, 0)
        let router = Router()
        let handler = Handler { name, args in router.call(name, args) }
        while let line = readLine(strippingNewline: true) {
            guard !line.trimmingCharacters(in: .whitespaces).isEmpty, let out = handler.handle(line: line) else { continue }
            FileHandle.standardOutput.write(Data((out + "\n").utf8))
        }
        exit(0)
    }

    /// Sends each call to the running app; falls back to the files for read-only tools.
    final class Router {
        private lazy var files = WaqtToolbox.files()

        func call(_ name: String, _ args: JSONValue) -> ToolResult {
            if let spec = ToolCatalog.spec(name) {
                let problems = ToolCatalog.validate(args.object == nil ? .object([:]) : args, for: spec)
                if !problems.isEmpty { return .error("Invalid arguments: " + problems.joined(separator: "; ")) }
            }
            if let r = BridgeClient.call(name, args) { return r }
            guard let spec = ToolCatalog.spec(name), spec.offline else {
                return .error("Waqti is not open. Ask the user to open Waqti (وقتي) and try again; reading tasks, block lists, prayer times and reports works without it. / وقتي غير مفتوح: افتحه ثم أعد المحاولة.")
            }
            var r = files.call(name, args)
            if !r.isError, case .object(var o) = r.value {
                o["note"] = "Waqti is closed: read from its saved files. / من الملفات المحفوظة (وقتي مغلق)."
                r.value = .object(o)
            }
            return r
        }
    }
}

/// The MCP process's side of the local channel to the running app.
enum BridgeClient {
    struct Info: Codable { var port: UInt16; var token: String; var pid: Int32? }

    static var infoURL: URL { PrayerStore.defaultFolder.appendingPathComponent("mcp-bridge.json") }

    static func info() -> Info? {
        (try? Data(contentsOf: infoURL)).flatMap { try? JSONDecoder().decode(Info.self, from: $0) }
    }

    /// nil = Waqti is not running (no file, or nothing answers).
    static func call(_ name: String, _ args: JSONValue, timeout: TimeInterval = 20) -> ToolResult? {
        guard let i = info(), let url = URL(string: "http://127.0.0.1:\(i.port)/v1/call") else { return nil }
        if let pid = i.pid, kill(pid, 0) != 0, errno == ESRCH { return nil }
        var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        req.httpMethod = "POST"
        req.setValue("Bearer \(i.token)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = JSONValue.object(["name": .string(name), "arguments": args]).data()
        let done = DispatchSemaphore(value: 0)
        var out: ToolResult?
        let config = URLSessionConfiguration.ephemeral
        config.connectionProxyDictionary = [:]
        URLSession(configuration: config).dataTask(with: req) { data, resp, _ in
            defer { done.signal() }
            guard let http = resp as? HTTPURLResponse, http.statusCode == 200, let data, let v = JSONValue.parse(data) else { return }
            out = ToolResult(value: v["result"] ?? .null, isError: v["isError"]?.bool ?? false, summary: v["summary"]?.string ?? "")
        }.resume()
        _ = done.wait(timeout: .now() + timeout + 1)
        return out
    }
}
