using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Net.Sockets;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace Waqti.Core.Assistant;

/// <summary>A minimal MCP server (JSON-RPC 2.0 over stdio, newline-delimited) so Claude Desktop, Claude Code or any MCP
/// client controls Waqti from chat: `Waqti.exe --mcp`. Each tool call goes to the RUNNING Waqti through the local bridge;
/// when Waqti is closed, read-only tools run from the data files and actions say «open Waqti».</summary>
public static class McpServer
{
    public const string LatestVersion = "2025-06-18";
    public static readonly string[] SupportedVersions = { "2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05" };

    public const string Instructions =
        "Waqti (وقتي) is the user's local Windows app for tasks, focus sessions, website/app blocking, prayer times and time tracking. " +
        "Reply in the user's language (often Arabic). Before locking a block list or ending a session, tell the user what will happen. " +
        "A locked block list can only get stricter: never try to remove or loosen it. For «how do I…» questions call app_guide.";

    public sealed record Resource(string Uri, string Name, string Title, string Description, string Mime, Func<string> Text);

    public static readonly IReadOnlyList<Resource> Resources = new[]
    {
        new Resource("waqti://guide", "guide", "دليل وقتي · Waqti app map",
            "Every screen, feature and setting: where it is, what it does, how to use it (Arabic + English).", "text/markdown", AppGuide.Markdown),
        new Resource("waqti://tools", "tools", "أدوات وقتي · Waqti tools", "What each tool does and which ones change data.", "text/markdown",
            () => string.Join("\n", ToolCatalog.All.Select(t => $"- `{t.Name}` ({t.EffectName}): {t.En} / {t.Ar}"))),
    };

    /// <summary>JSON-RPC handling (pure: tested).</summary>
    public sealed class Handler
    {
        private readonly Func<string, JsonNode?, ToolResult> _call;
        private readonly string _version;

        public Handler(string version, Func<string, JsonNode?, ToolResult> call) { _version = version; _call = call; }

        /// <summary>One incoming line → the reply line (null for notifications and responses).</summary>
        public string? HandleLine(string line)
        {
            JsonNode? msg;
            try { msg = JsonNode.Parse(line); }
            catch { return J.Text(Error(null, -32700, "Parse error")); }
            if (msg is JsonArray batch)
            {
                var outs = batch.Select(HandleMessage).Where(x => x != null).ToList();
                return outs.Count == 0 ? null : J.Text(J.Arr(outs));
            }
            var r = HandleMessage(msg);
            return r == null ? null : J.Text(r);
        }

        public JsonNode? HandleMessage(JsonNode? m)
        {
            if (m is not JsonObject || m.Get("jsonrpc").Str() != "2.0") return Error(J.Clone(m.Get("id")), -32600, "Invalid Request");
            if (m.Get("method").Str() is not string method) return null;      // a response from the client
            var id = m.Get("id");
            if (id.IsNull()) return null;                                      // notification
            var p = m.Get("params") ?? new JsonObject();
            switch (method)
            {
                case "initialize":
                    var asked = p.Get("protocolVersion").Str() ?? LatestVersion;
                    var v = SupportedVersions.Contains(asked) ? asked : LatestVersion;
                    return Ok(id, J.Obj(("protocolVersion", v),
                        ("capabilities", J.Obj(("tools", J.Obj(("listChanged", false))), ("resources", J.Obj(("listChanged", false), ("subscribe", false))))),
                        ("serverInfo", J.Obj(("name", "waqti"), ("title", "وقتي · Waqti"), ("version", _version))),
                        ("instructions", Instructions)));
                case "ping": return Ok(id, new JsonObject());
                case "tools/list": return Ok(id, J.Obj(("tools", J.Arr(ToolCatalog.All.Select(t => (JsonNode?)t.Mcp)))));
                case "tools/call":
                    if (p.Get("name").Str() is not string name) return Error(J.Clone(id), -32602, "Missing tool name");
                    if (ToolCatalog.Spec(name) == null) return Error(J.Clone(id), -32602, $"Unknown tool: {name}");
                    var r = _call(name, p.Get("arguments") is JsonNode a ? J.Clone(a) : new JsonObject());
                    return Ok(id, J.Obj(("content", J.Arr(new JsonNode?[] { J.Obj(("type", "text"), ("text", J.Text(r.Value, pretty: true))) })), ("isError", r.IsError)));
                case "resources/list":
                    return Ok(id, J.Obj(("resources", J.Arr(Resources.Select(x => (JsonNode?)J.Obj(("uri", x.Uri), ("name", x.Name), ("title", x.Title),
                        ("description", x.Description), ("mimeType", x.Mime)))))));
                case "resources/templates/list": return Ok(id, J.Obj(("resourceTemplates", new JsonArray())));
                case "resources/read":
                    var uri = p.Get("uri").Str();
                    var res = Resources.FirstOrDefault(x => x.Uri == uri);
                    if (res == null) return Error(J.Clone(id), -32002, "Resource not found");
                    return Ok(id, J.Obj(("contents", J.Arr(new JsonNode?[] { J.Obj(("uri", res.Uri), ("mimeType", res.Mime), ("text", res.Text())) }))));
                case "prompts/list": return Ok(id, J.Obj(("prompts", new JsonArray())));
                case "logging/setLevel": return Ok(id, new JsonObject());
                default: return Error(J.Clone(id), -32601, $"Method not found: {method}");
            }
        }

        private static JsonObject Ok(JsonNode? id, JsonNode result) => J.Obj(("jsonrpc", "2.0"), ("id", J.Clone(id)), ("result", result));
        private static JsonObject Error(JsonNode? id, int code, string message) =>
            J.Obj(("jsonrpc", "2.0"), ("id", id), ("error", J.Obj(("code", code), ("message", message))));
    }

    /// <summary>Sends each call to the running app; falls back to the files for read-only tools.</summary>
    public sealed class Router
    {
        private WaqtToolbox? _files;
        private readonly string? _folder;
        public Router(string? folder = null) { _folder = folder; }

        public ToolResult Call(string name, JsonNode? args)
        {
            if (ToolCatalog.Spec(name) is ToolSpec spec)
            {
                var problems = ToolCatalog.Validate(args as JsonObject ?? new JsonObject(), spec);
                if (problems.Count > 0) return ToolResult.Error("Invalid arguments: " + string.Join("; ", problems));
            }
            if (BridgeClient.Call(name, args, _folder) is ToolResult live) return live;
            if (ToolCatalog.Spec(name) is not { Offline: true })
                return ToolResult.Error("Waqti is not open. Ask the user to open Waqti (وقتي) and try again; reading tasks, block lists, prayer times and reports works without it. / وقتي غير مفتوح: افتحه ثم أعد المحاولة.");
            _files ??= WaqtToolbox.Files(_folder);
            var r = _files.Call(name, args);
            if (!r.IsError && r.Value is JsonObject o) o["note"] = "Waqti is closed: read from its saved files. / من الملفات المحفوظة (وقتي مغلق).";
            return r;
        }
    }

    /// <summary>`Waqti.exe --mcp`: serve until stdin closes.</summary>
    public static int RunStdio(string version, string? folder = null)
    {
        var router = new Router(folder);
        var handler = new Handler(version, router.Call);
        var stdin = new StreamReader(Console.OpenStandardInput(), new UTF8Encoding(false));
        var stdout = new StreamWriter(Console.OpenStandardOutput(), new UTF8Encoding(false)) { AutoFlush = true, NewLine = "\n" };
        string? line;
        while ((line = stdin.ReadLine()) != null)
        {
            if (line.Trim().Length == 0) continue;
            string? out_;
            try { out_ = handler.HandleLine(line); }
            catch (Exception e) { out_ = J.Text(J.Obj(("jsonrpc", "2.0"), ("id", null), ("error", J.Obj(("code", -32603), ("message", e.Message))))); }
            if (out_ != null) stdout.WriteLine(out_);
        }
        return 0;
    }
}

/// <summary>The MCP process's side of the local channel to the running app.</summary>
public static class BridgeClient
{
    public sealed class Info
    {
        public int Port { get; set; }
        public string Token { get; set; } = "";
        public int? Pid { get; set; }
    }

    public static string InfoPath(string? folder = null) => Path.Combine(folder ?? Paths.Folder, "mcp-bridge.json");

    public static Info? ReadInfo(string? folder = null)
    {
        try
        {
            var p = InfoPath(folder);
            return File.Exists(p) ? JsonSerializer.Deserialize<Info>(File.ReadAllText(p), new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.CamelCase }) : null;
        }
        catch { return null; }
    }

    /// <summary>null = Waqti is not running (no file, or nothing answers).</summary>
    public static ToolResult? Call(string name, JsonNode? args, string? folder = null, int timeoutSeconds = 20)
    {
        if (ReadInfo(folder) is not Info i || i.Port <= 0 || i.Token.Length == 0) return null;
        if (i.Pid is int pid)
        {
            try { using var p = Process.GetProcessById(pid); if (p.HasExited) return null; }
            catch (ArgumentException) { return null; }
            catch { }
        }
        try
        {
            using var http = new HttpClient(new HttpClientHandler { UseProxy = false }) { Timeout = TimeSpan.FromSeconds(timeoutSeconds) };
            using var req = new HttpRequestMessage(HttpMethod.Post, $"http://127.0.0.1:{i.Port}/v1/call");
            req.Headers.TryAddWithoutValidation("Authorization", "Bearer " + i.Token);
            req.Content = new StringContent(J.Text(J.Obj(("name", name), ("arguments", J.Clone(args) ?? new JsonObject()))), Encoding.UTF8, "application/json");
            using var resp = http.Send(req);
            if (resp.StatusCode != HttpStatusCode.OK) return null;
            using var reader = new StreamReader(resp.Content.ReadAsStream());
            var v = J.Parse(reader.ReadToEnd());
            if (v == null) return null;
            return new ToolResult { Value = J.Clone(v.Get("result")), IsError = v.Get("isError").Bool() ?? false, Summary = v.Get("summary").Str() ?? "" };
        }
        catch { return null; }
    }
}

/// <summary>The running app's end of the MCP channel: an HTTP listener on 127.0.0.1 only (a random free port) that runs
/// tool calls from `Waqti.exe --mcp`. Each launch makes a new random token; port + token + pid go to mcp-bridge.json in
/// the data folder (%APPDATA% is private to the user on Windows; 0600 elsewhere). Requests need
/// `Authorization: Bearer &lt;token&gt;`, the right Host, and no browser Origin.</summary>
public sealed class AssistantBridge : IDisposable
{
    private readonly Func<string, JsonNode?, Task<ToolResult>> _run;
    private readonly string _folder;
    private TcpListener? _listener;
    private CancellationTokenSource? _cts;
    public string Token { get; } = NewToken();
    public int Port { get; private set; }

    /// <summary>`run` is called on a background thread; it must hop to the UI thread itself.</summary>
    public AssistantBridge(Func<string, JsonNode?, Task<ToolResult>> run, string? folder = null)
    {
        _run = run;
        _folder = folder ?? Paths.Folder;
    }

    public static string NewToken() => Convert.ToHexString(RandomNumberGenerator.GetBytes(32)).ToLowerInvariant();

    public void Start()
    {
        if (_listener != null) return;
        try
        {
            _listener = new TcpListener(IPAddress.Loopback, 0);
            _listener.Start();
            Port = ((IPEndPoint)_listener.LocalEndpoint).Port;
            Publish();
            _cts = new CancellationTokenSource();
            var token = _cts.Token;
            _ = Task.Run(() => AcceptLoop(token));
        }
        catch { _listener = null; }
    }

    private void Publish()
    {
        try
        {
            var path = BridgeClient.InfoPath(_folder);
            var json = JsonSerializer.Serialize(new BridgeClient.Info { Port = Port, Token = Token, Pid = Environment.ProcessId },
                new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.CamelCase });
            Directory.CreateDirectory(_folder);
            if (File.Exists(path)) File.Delete(path);
            if (!OperatingSystem.IsWindows())
            {
                using var fs = new FileStream(path, new FileStreamOptions { Mode = FileMode.CreateNew, Access = FileAccess.Write, UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite });
                fs.Write(Encoding.UTF8.GetBytes(json));
            }
            else File.WriteAllText(path, json, new UTF8Encoding(false));
        }
        catch { }
    }

    /// <summary>Pure check of one request (tested): a status code, or null when it may run.</summary>
    public static int? Refusal(string method, string path, IReadOnlyDictionary<string, string> headers, string token, int port)
    {
        var host = headers.TryGetValue("host", out var h) ? h : "";
        if (host != $"127.0.0.1:{port}" && host != $"localhost:{port}") return 403;
        if (headers.ContainsKey("origin")) return 403;
        if (method != "POST" || path != "/v1/call") return 404;
        if (!headers.TryGetValue("authorization", out var auth) || !auth.StartsWith("Bearer ", StringComparison.Ordinal)) return 401;
        var a = Encoding.UTF8.GetBytes(auth[7..]);
        var b = Encoding.UTF8.GetBytes(token);
        return a.Length == b.Length && CryptographicOperations.FixedTimeEquals(a, b) ? null : 401;
    }

    private async Task AcceptLoop(CancellationToken ct)
    {
        while (!ct.IsCancellationRequested && _listener != null)
        {
            TcpClient client;
            try { client = await _listener.AcceptTcpClientAsync(ct); }
            catch { break; }
            _ = Task.Run(() => Serve(client, ct));
        }
    }

    private async Task Serve(TcpClient client, CancellationToken ct)
    {
        using var _ = client;
        try
        {
            using var timeout = CancellationTokenSource.CreateLinkedTokenSource(ct);
            timeout.CancelAfter(TimeSpan.FromSeconds(30));
            var stream = client.GetStream();
            var req = await HttpLite.ReadRequest(stream, 4 << 20, timeout.Token);
            if (req == null) return;
            if (Refusal(req.Method, req.Path, req.Headers, Token, Port) is int status) { await HttpLite.Write(stream, status, "", timeout.Token); return; }
            var body = J.Parse(req.Body);
            if (body.Get("name").Str() is not string name) { await HttpLite.Write(stream, 400, "", timeout.Token); return; }
            ToolResult r;
            try { r = await _run(name, J.Clone(body.Get("arguments")) ?? new JsonObject()); }
            catch (Exception e) { r = ToolResult.Error(e.Message); }
            await HttpLite.Write(stream, 200, J.Text(J.Obj(("result", J.Clone(r.Value)), ("isError", r.IsError), ("summary", r.Summary))), timeout.Token);
        }
        catch { }
    }

    public void Dispose()
    {
        try { _cts?.Cancel(); _listener?.Stop(); } catch { }
        _listener = null;
        try
        {
            // Leave no stale token behind (only if the file is still ours).
            if (BridgeClient.ReadInfo(_folder) is { } i && i.Token == Token) File.Delete(BridgeClient.InfoPath(_folder));
        }
        catch { }
    }
}

/// <summary>Just enough HTTP/1.1 for the loopback listeners: one request per connection.</summary>
public static class HttpLite
{
    public sealed record Request(string Method, string Path, Dictionary<string, string> Headers, string Body);

    public static async Task<Request?> ReadRequest(Stream s, int maxBytes, CancellationToken ct)
    {
        var buf = new MemoryStream();
        var chunk = new byte[16 * 1024];
        while (buf.Length < maxBytes)
        {
            int n = await s.ReadAsync(chunk, ct);
            if (n <= 0) break;
            buf.Write(chunk, 0, n);
            if (TryParse(buf.ToArray()) is Request r) return r;
        }
        return TryParse(buf.ToArray());
    }

    /// <summary>A complete request from these bytes, or null when more are needed.</summary>
    public static Request? TryParse(byte[] data)
    {
        int end = IndexOf(data, "\r\n\r\n"u8.ToArray());
        if (end < 0) return null;
        var head = Encoding.ASCII.GetString(data, 0, end).Split("\r\n");
        var start = head[0].Split(' ');
        if (start.Length < 2) return null;
        var headers = new Dictionary<string, string>(StringComparer.Ordinal);
        foreach (var l in head.Skip(1))
        {
            int c = l.IndexOf(':');
            if (c > 0) headers[l[..c].Trim().ToLowerInvariant()] = l[(c + 1)..].Trim();
        }
        int len = headers.TryGetValue("content-length", out var cl) && int.TryParse(cl, out var x) ? x : 0;
        if (data.Length - (end + 4) < len) return null;
        return new Request(start[0].ToUpperInvariant(), start[1], headers, Encoding.UTF8.GetString(data, end + 4, len));
    }

    private static int IndexOf(byte[] a, byte[] p)
    {
        for (int i = 0; i + p.Length <= a.Length; i++)
        {
            int j = 0;
            while (j < p.Length && a[i + j] == p[j]) j++;
            if (j == p.Length) return i;
        }
        return -1;
    }

    public static async Task Write(Stream s, int status, string body, CancellationToken ct)
    {
        var bytes = Encoding.UTF8.GetBytes(body);
        var reason = status switch { 200 => "OK", 400 => "Bad Request", 401 => "Unauthorized", 403 => "Forbidden", 404 => "Not Found", _ => "Error" };
        var head = $"HTTP/1.1 {status} {reason}\r\ncontent-type: application/json\r\ncache-control: no-store\r\ncontent-length: {bytes.Length}\r\nconnection: close\r\n\r\n";
        await s.WriteAsync(Encoding.ASCII.GetBytes(head), ct);
        await s.WriteAsync(bytes, ct);
        await s.FlushAsync(ct);
    }
}
