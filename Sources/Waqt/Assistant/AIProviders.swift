import Foundation

/// The in-app assistant's providers. The user picks one and brings their own key (or a local Ollama
/// model). Nothing is sent anywhere until they set one up and write a message; the chat goes only
/// to the chosen provider. Keys live in `assistant-keys.json` (0600), never in logs.
enum AIProvider: String, CaseIterable, Identifiable {
    case claude, openai, gemini, ollama
    var id: String { rawValue }

    var title: String {
        switch self {
        case .claude: "Claude"
        case .openai: "ChatGPT"
        case .gemini: "Gemini"
        case .ollama: String(localized: "نموذج محلي (Ollama)")
        }
    }
    var defaultModel: String {
        switch self {
        case .claude: "claude-sonnet-5-5"
        case .openai: "gpt-5"
        case .gemini: "gemini-flash-latest"
        case .ollama: "qwen3"
        }
    }
    var needsKey: Bool { self != .ollama }
    /// Where to get a key (shown as a link).
    var keyPage: URL? {
        switch self {
        case .claude: URL(string: "https://console.anthropic.com/settings/keys")
        case .openai: URL(string: "https://platform.openai.com/api-keys")
        case .gemini: URL(string: "https://aistudio.google.com/apikey")
        case .ollama: URL(string: "https://ollama.com/download")
        }
    }
}

/// API keys in a private file (not the Keychain: the ad-hoc signed app would ask for the Mac password after every update).
struct AssistantKeys: Codable, Equatable {
    var claude: String? = nil
    var openai: String? = nil
    var gemini: String? = nil

    static var url: URL { PrayerStore.defaultFolder.appendingPathComponent("assistant-keys.json") }

    static func load(from url: URL = AssistantKeys.url) -> AssistantKeys {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(AssistantKeys.self, from: $0) } ?? AssistantKeys()
    }

    func save(to url: URL = AssistantKeys.url) {
        guard !AppDelegate.snapshotRun, let data = try? JSONEncoder().encode(self) else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: url)
        FileManager.default.createFile(atPath: url.path, contents: data, attributes: [.posixPermissions: 0o600])
        try? FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }

    func key(_ p: AIProvider) -> String? {
        let k: String?
        switch p { case .claude: k = claude; case .openai: k = openai; case .gemini: k = gemini; case .ollama: k = nil }
        return k.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    mutating func set(_ p: AIProvider, _ v: String?) {
        let v = v?.trimmingCharacters(in: .whitespacesAndNewlines)
        let k = (v?.isEmpty ?? true) ? nil : v
        switch p { case .claude: claude = k; case .openai: openai = k; case .gemini: gemini = k; case .ollama: break }
    }
}

// MARK: - Provider-neutral conversation

struct ToolCall: Equatable {
    var id: String
    var name: String
    var args: JSONValue
    /// Provider data to send back with the call (Gemini's thoughtSignature).
    var extra: JSONValue? = nil
}

struct ChatMessage: Equatable {
    enum Role { case user, assistant }
    enum Part: Equatable {
        case text(String)
        case toolCall(ToolCall)
        case toolResult(id: String, name: String, content: String, isError: Bool)
    }
    var role: Role
    var parts: [Part]
}

struct AIError: LocalizedError {
    var message: String
    /// HTTP status from the provider, when there was one (404 = model retired or misspelled).
    var status: Int? = nil
    var errorDescription: String? { message }
}

// MARK: - Requests and streaming

enum AIClient {
    /// One model turn: streams text through `onText` and returns the tool calls it asked for.
    static func turn(provider: AIProvider, model: String, key: String?, system: String, messages: [ChatMessage],
                     tools: [ToolSpec], onText: @escaping @MainActor (String) -> Void) async throws -> [ToolCall] {
        let req = try request(provider: provider, model: model, key: key, system: system, messages: messages, tools: tools)
        let (bytes, resp) = try await URLSession.shared.bytes(for: req)
        guard let http = resp as? HTTPURLResponse else { throw AIError(message: String(localized: "لا يوجد رد من المزوّد.")) }
        if http.statusCode != 200 {
            var body = ""
            for try await l in bytes.lines { body += l; if body.count > 4000 { break } }
            throw AIError(message: errorText(status: http.statusCode, body: body, provider: provider), status: modelGone(http.statusCode, body) ? 404 : http.statusCode)
        }
        var parser = StreamParser(provider: provider)
        for try await line in bytes.lines {
            try Task.checkCancellation()
            for t in try parser.feed(line) { await onText(t) }
        }
        return parser.finish()
    }

    static func errorText(status: Int, body: String, provider: AIProvider) -> String {
        let msg = JSONValue.parse(body).flatMap { $0["error"]?["message"]?.string ?? $0["error"]?.string } ?? String(body.prefix(300))
        switch status {
        case 401, 403: return String(localized: "المفتاح غير صحيح أو لا يملك صلاحية. تحقق منه في الإعدادات › المساعد الذكي.") + " (\(msg))"
        case 404: return String(localized: "النموذج غير موجود عند المزوّد. غيّر اسم النموذج في الإعدادات.") + " (\(msg))"
        case 500, 502, 503, 504, 529: return String(localized: "\(provider.title) مشغول الآن. جرّب بعد دقيقة.") + " (\(msg))"
        case 429: return String(localized: "تجاوزت حد الاستخدام عند المزوّد أو نفد الرصيد. حاول لاحقًا.") + " (\(msg))"
        default: return "\(provider.title) \(status): \(msg)"
        }
    }

    static func request(provider: AIProvider, model: String, key: String?, system: String, messages: [ChatMessage], tools: [ToolSpec]) throws -> URLRequest {
        if provider.needsKey, key == nil { throw AIError(message: String(localized: "أضف مفتاح \(provider.title) في الإعدادات › المساعد الذكي.")) }
        var r: URLRequest
        let body: JSONValue
        switch provider {
        case .claude:
            r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/messages")!)
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = ["model": .string(model), "max_tokens": 4096, "stream": true, "system": .string(system),
                    "messages": .array(anthropicMessages(messages)),
                    "tools": .array(tools.map { ["name": .string($0.name), "description": .string($0.description), "input_schema": $0.schema] })]
        case .openai:
            r = URLRequest(url: URL(string: "https://api.openai.com/v1/chat/completions")!)
            r.setValue("Bearer \(key ?? "")", forHTTPHeaderField: "Authorization")
            body = ["model": .string(model), "stream": true,
                    "messages": .array([["role": "system", "content": .string(system)]] + openAIMessages(messages)),
                    "tools": .array(tools.map { ["type": "function", "function": ["name": .string($0.name), "description": .string($0.description), "parameters": $0.schema]] })]
        case .gemini:
            let m = model.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? model
            r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models/\(m):streamGenerateContent?alt=sse")!)
            r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
            body = ["systemInstruction": ["parts": [["text": .string(system)]]],
                    "contents": .array(geminiContents(messages)),
                    "tools": [["functionDeclarations": .array(tools.map(geminiDeclaration))]]]
        case .ollama:
            r = URLRequest(url: URL(string: "http://127.0.0.1:11434/api/chat")!)
            body = ["model": .string(model), "stream": true,
                    "messages": .array([["role": "system", "content": .string(system)]] + ollamaMessages(messages)),
                    "tools": .array(tools.map { ["type": "function", "function": ["name": .string($0.name), "description": .string($0.description), "parameters": $0.schema]] })]
        }
        r.httpMethod = "POST"
        r.timeoutInterval = 120
        r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        r.httpBody = body.data()
        return r
    }

    // MARK: Message formats

    static func anthropicMessages(_ ms: [ChatMessage]) -> [JSONValue] {
        ms.map { m in
            let blocks: [JSONValue] = m.parts.map { p in
                switch p {
                case .text(let t): return ["type": "text", "text": .string(t)]
                case .toolCall(let c): return ["type": "tool_use", "id": .string(c.id), "name": .string(c.name), "input": c.args.object == nil ? .object([:]) : c.args]
                case .toolResult(let id, _, let content, let err): return ["type": "tool_result", "tool_use_id": .string(id), "content": .string(content), "is_error": .bool(err)]
                }
            }
            return ["role": .string(m.role == .user ? "user" : "assistant"), "content": .array(blocks)]
        }
    }

    static func openAIMessages(_ ms: [ChatMessage]) -> [JSONValue] {
        var out: [JSONValue] = []
        for m in ms {
            let text = m.parts.compactMap { if case .text(let t) = $0 { t } else { nil } }.joined(separator: "\n")
            if m.role == .assistant {
                let calls: [JSONValue] = m.parts.compactMap {
                    guard case .toolCall(let c) = $0 else { return nil }
                    return ["id": .string(c.id), "type": "function", "function": ["name": .string(c.name), "arguments": .string(c.args.text())]]
                }
                var o: [String: JSONValue] = ["role": "assistant", "content": text.isEmpty ? .null : .string(text)]
                if !calls.isEmpty { o["tool_calls"] = .array(calls) }
                out.append(.object(o))
            } else {
                for p in m.parts { if case .toolResult(let id, _, let content, _) = p { out.append(["role": "tool", "tool_call_id": .string(id), "content": .string(content)]) } }
                if !text.isEmpty { out.append(["role": "user", "content": .string(text)]) }
            }
        }
        return out
    }

    static func ollamaMessages(_ ms: [ChatMessage]) -> [JSONValue] {
        var out: [JSONValue] = []
        for m in ms {
            let text = m.parts.compactMap { if case .text(let t) = $0 { t } else { nil } }.joined(separator: "\n")
            if m.role == .assistant {
                let calls: [JSONValue] = m.parts.compactMap {
                    guard case .toolCall(let c) = $0 else { return nil }
                    return ["function": ["name": .string(c.name), "arguments": c.args.object == nil ? .object([:]) : c.args]]
                }
                var o: [String: JSONValue] = ["role": "assistant", "content": .string(text)]
                if !calls.isEmpty { o["tool_calls"] = .array(calls) }
                out.append(.object(o))
            } else {
                for p in m.parts { if case .toolResult(_, let name, let content, _) = p { out.append(["role": "tool", "tool_name": .string(name), "content": .string(content)]) } }
                if !text.isEmpty { out.append(["role": "user", "content": .string(text)]) }
            }
        }
        return out
    }

    static func geminiContents(_ ms: [ChatMessage]) -> [JSONValue] {
        ms.map { m in
            let parts: [JSONValue] = m.parts.map { p in
                switch p {
                case .text(let t): return ["text": .string(t)]
                case .toolCall(let c):
                    var o: [String: JSONValue] = ["functionCall": ["name": .string(c.name), "args": c.args.object == nil ? .object([:]) : c.args]]
                    if let sig = c.extra?["thoughtSignature"] { o["thoughtSignature"] = sig }
                    return .object(o)
                case .toolResult(_, let name, let content, _):
                    return ["functionResponse": ["name": .string(name), "response": ["result": JSONValue.parse(content) ?? .string(content)]]]
                }
            }
            return ["role": .string(m.role == .user ? "user" : "model"), "parts": .array(parts)]
        }
    }

    /// Gemini accepts an OpenAPI subset: no-argument tools leave `parameters` out.
    static func geminiDeclaration(_ t: ToolSpec) -> JSONValue {
        var o: [String: JSONValue] = ["name": .string(t.name), "description": .string(t.description)]
        if let props = t.schema["properties"]?.object, !props.isEmpty { o["parameters"] = t.schema }
        return .object(o)
    }

    /// Overloaded or briefly down: worth waiting and trying again.
    static func isBusy(_ status: Int) -> Bool { [500, 502, 503, 504, 529].contains(status) }

    /// A smaller model of the same provider that is usually free when the main one is overloaded.
    static func lighterModel(for model: String, provider: AIProvider) -> String? {
        let m = model.lowercased()
        switch provider {
        case .gemini: return m.contains("lite") ? nil : "gemini-flash-lite-latest"
        case .claude: return m.contains("haiku") ? nil : "claude-haiku-5-5"
        case .openai: return m.contains("mini") ? nil : "gpt-5-mini"
        case .ollama: return nil
        }
    }

    /// The provider says this model no longer exists (404, or Gemini's 400 "no longer available").
    static func modelGone(_ status: Int, _ body: String) -> Bool {
        if status == 404 { return true }
        let b = body.lowercased()
        return status == 400 && (b.contains("no longer available") || b.contains("not found") || b.contains("does not exist"))
    }

    /// The models this key can use, as the provider lists them (empty when it can't be read).
    static func cloudModels(provider: AIProvider, key: String?) async -> [String] {
        guard let key else { return [] }
        var r: URLRequest
        switch provider {
        case .claude:
            r = URLRequest(url: URL(string: "https://api.anthropic.com/v1/models?limit=100")!)
            r.setValue(key, forHTTPHeaderField: "x-api-key")
            r.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        case .openai:
            r = URLRequest(url: URL(string: "https://api.openai.com/v1/models")!)
            r.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        case .gemini:
            r = URLRequest(url: URL(string: "https://generativelanguage.googleapis.com/v1beta/models?pageSize=200")!)
            r.setValue(key, forHTTPHeaderField: "x-goog-api-key")
        case .ollama: return await ollamaModels()
        }
        r.timeoutInterval = 15
        guard let (data, resp) = try? await URLSession.shared.data(for: r), (resp as? HTTPURLResponse)?.statusCode == 200,
              let v = JSONValue.parse(data) else { return [] }
        switch provider {
        case .gemini:
            return v["models"]?.array?.compactMap { m -> String? in
                guard let n = m["name"]?.string,
                      m["supportedGenerationMethods"]?.array?.contains(where: { $0.string == "generateContent" }) ?? true else { return nil }
                return n.hasPrefix("models/") ? String(n.dropFirst(7)) : n
            } ?? []
        default:
            return v["data"]?.array?.compactMap { $0["id"]?.string } ?? []
        }
    }

    /// The best chat model in a provider's list to replace a retired one: the newest of the same kind
    /// (flash, sonnet, mini…), skipping previews, audio, image and embedding models.
    static func replacement(for old: String, provider: AIProvider, in list: [String]) -> String? {
        let skip = ["preview", "exp", "tts", "image", "embed", "audio", "live", "realtime", "transcribe", "search",
                    "vision", "instruct", "moderation", "dall", "whisper", "codex", "computer", "aqa", "gemma", "learnlm", "robotics"]
        let usable = list.filter { m in
            let l = m.lowercased()
            let fam: Bool
            switch provider {
            case .claude: fam = l.hasPrefix("claude-")
            case .openai: fam = l.hasPrefix("gpt-") || l.range(of: #"^o\d"#, options: .regularExpression) != nil
            case .gemini: fam = l.hasPrefix("gemini-")
            case .ollama: fam = true
            }
            // dated or numbered snapshots (gpt-…-2024-08-06, gemini-…-001) are left to the alias
            let snapshot = provider != .claude && l.range(of: #"-\d{3,}"#, options: .regularExpression) != nil
            return fam && !snapshot && !skip.contains { l.contains($0) }
        }
        guard !usable.isEmpty else { return nil }
        let o = old.lowercased()
        let kinds = ["flash-lite", "flash", "pro", "haiku", "sonnet", "opus", "nano", "mini"]
        let kind = kinds.first { o.contains($0) }
        let same = usable.filter { m in
            let l = m.lowercased()
            guard let kind else { return true }
            // "flash" must not pick "flash-lite"
            if kind == "flash" { return l.contains("flash") && !l.contains("lite") }
            if kind == "mini" { return l.contains("mini") }
            return l.contains(kind)
        }
        let pool = same.isEmpty ? usable : same
        // newest = highest version numbers; aliases like "latest" win
        func key(_ m: String) -> [Int] {
            if m.contains("latest") { return [9999] }
            return m.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }.filter { $0 < 1000 }
        }
        return pool.max { a, b in key(a).lexicographicallyPrecedes(key(b)) || (key(a) == key(b) && a.count > b.count) }
    }

    /// Installed Ollama models (local, no internet).
    static func ollamaModels() async -> [String] {
        guard let url = URL(string: "http://127.0.0.1:11434/api/tags"),
              let (data, _) = try? await URLSession.shared.data(from: url), let v = JSONValue.parse(data) else { return [] }
        return v["models"]?.array?.compactMap { $0["name"]?.string } ?? []
    }
}

/// Reads one provider's stream line by line (SSE "data: …" lines, or Ollama's JSON lines).
struct StreamParser {
    let provider: AIProvider
    private var calls: [Int: (id: String, name: String, json: String, extra: JSONValue?)] = [:]
    private var done: [ToolCall] = []
    private var counter = 0

    init(provider: AIProvider) { self.provider = provider }

    /// Text pieces found in this line.
    mutating func feed(_ raw: String) throws -> [String] {
        var line = raw.trimmingCharacters(in: .whitespaces)
        if provider != .ollama {
            guard line.hasPrefix("data:") else { return [] }
            line = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            if line == "[DONE]" { return [] }
        }
        guard !line.isEmpty, let v = JSONValue.parse(line) else { return [] }
        if let e = v["error"] { throw AIError(message: e["message"]?.string ?? e.string ?? line) }
        switch provider {
        case .claude: return claude(v)
        case .openai: return openai(v)
        case .gemini: return gemini(v)
        case .ollama: return ollama(v)
        }
    }

    mutating func finish() -> [ToolCall] {
        for i in calls.keys.sorted() { flush(i) }
        return done
    }

    private mutating func flush(_ i: Int) {
        guard let c = calls.removeValue(forKey: i), !c.name.isEmpty else { return }
        let args = c.json.trimmingCharacters(in: .whitespaces).isEmpty ? JSONValue.object([:]) : (JSONValue.parse(c.json) ?? .object([:]))
        done.append(ToolCall(id: c.id.isEmpty ? newID() : c.id, name: c.name, args: args, extra: c.extra))
    }

    private mutating func newID() -> String { counter += 1; return "call_\(counter)_\(UUID().uuidString.prefix(8))" }

    private mutating func claude(_ v: JSONValue) -> [String] {
        let i = v["index"]?.int ?? 0
        switch v["type"]?.string {
        case "content_block_start":
            if let b = v["content_block"], b["type"]?.string == "tool_use" {
                calls[i] = (b["id"]?.string ?? "", b["name"]?.string ?? "", "", nil)
            }
            if let t = v["content_block"]?["text"]?.string, !t.isEmpty { return [t] }
        case "content_block_delta":
            let d = v["delta"]
            if d?["type"]?.string == "text_delta", let t = d?["text"]?.string { return [t] }
            if d?["type"]?.string == "input_json_delta", let j = d?["partial_json"]?.string { calls[i]?.json += j }
        case "content_block_stop": flush(i)
        default: break
        }
        return []
    }

    private mutating func openai(_ v: JSONValue) -> [String] {
        guard let d = v["choices"]?.array?.first?["delta"] else { return [] }
        for c in d["tool_calls"]?.array ?? [] {
            let i = c["index"]?.int ?? 0
            var cur = calls[i] ?? ("", "", "", nil)
            if let id = c["id"]?.string { cur.id = id }
            if let n = c["function"]?["name"]?.string { cur.name += n }
            if let a = c["function"]?["arguments"]?.string { cur.json += a }
            calls[i] = cur
        }
        if let t = d["content"]?.string, !t.isEmpty { return [t] }
        return []
    }

    private mutating func gemini(_ v: JSONValue) -> [String] {
        var out: [String] = []
        for p in v["candidates"]?.array?.first?["content"]?["parts"]?.array ?? [] {
            if p["thought"]?.bool == true { continue }
            if let t = p["text"]?.string, !t.isEmpty { out.append(t) }
            if let f = p["functionCall"] {
                let extra: JSONValue? = p["thoughtSignature"].map { ["thoughtSignature": $0] }
                done.append(ToolCall(id: f["id"]?.string ?? newID(), name: f["name"]?.string ?? "", args: f["args"] ?? .object([:]), extra: extra))
            }
        }
        return out
    }

    private mutating func ollama(_ v: JSONValue) -> [String] {
        let m = v["message"]
        for c in m?["tool_calls"]?.array ?? [] {
            var args = c["function"]?["arguments"] ?? .object([:])
            if let s = args.string { args = JSONValue.parse(s) ?? .object([:]) }
            done.append(ToolCall(id: newID(), name: c["function"]?["name"]?.string ?? "", args: args))
        }
        if let t = m?["content"]?.string, !t.isEmpty { return [t] }
        return []
    }
}
