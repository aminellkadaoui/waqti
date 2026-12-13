using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Net.Http;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Threading;
using System.Threading.Tasks;

namespace Waqti.Core.Assistant;

/// <summary>The in-app assistant's providers (the Mac's AIProvider). The user picks one and brings their own key (or a
/// local Ollama model). Nothing is sent anywhere until they set one up and write a message.</summary>
public enum AIProvider { Claude, OpenAI, Gemini, Ollama }

public static class AIProviders
{
    public static readonly AIProvider[] All = { AIProvider.Claude, AIProvider.OpenAI, AIProvider.Gemini, AIProvider.Ollama };

    public static string Raw(this AIProvider p) => p switch { AIProvider.Claude => "claude", AIProvider.OpenAI => "openai", AIProvider.Gemini => "gemini", _ => "ollama" };
    public static AIProvider? FromRaw(string? s) => All.Cast<AIProvider?>().FirstOrDefault(p => p!.Value.Raw() == s);

    public static string Title(this AIProvider p) => p switch
    {
        AIProvider.Claude => "Claude", AIProvider.OpenAI => "ChatGPT", AIProvider.Gemini => "Gemini", _ => L.T("نموذج محلي (Ollama)"),
    };

    public static string DefaultModel(this AIProvider p) => p switch
    {
        AIProvider.Claude => "claude-sonnet-5-5", AIProvider.OpenAI => "gpt-5", AIProvider.Gemini => "gemini-flash-latest", _ => "qwen3",
    };

    public static bool NeedsKey(this AIProvider p) => p != AIProvider.Ollama;

    public static string KeyPage(this AIProvider p) => p switch
    {
        AIProvider.Claude => "https://console.anthropic.com/settings/keys",
        AIProvider.OpenAI => "https://platform.openai.com/api-keys",
        AIProvider.Gemini => "https://aistudio.google.com/apikey",
        _ => "https://ollama.com/download",
    };
}

/// <summary>API keys in a private file in the data folder (assistant-keys.json), never logged or synced.</summary>
public sealed class AssistantKeys
{
    public string? Claude { get; set; }
    public string? Openai { get; set; }
    public string? Gemini { get; set; }

    /// <summary>Snapshot runs never write keys.</summary>
    public static bool ReadOnly { get; set; }
    private static readonly JsonSerializerOptions Opts = new() { PropertyNamingPolicy = JsonNamingPolicy.CamelCase, DefaultIgnoreCondition = System.Text.Json.Serialization.JsonIgnoreCondition.WhenWritingNull };

    public static string PathIn(string? folder = null) => System.IO.Path.Combine(folder ?? Paths.Folder, "assistant-keys.json");

    public static AssistantKeys Load(string? folder = null)
    {
        try { var p = PathIn(folder); return File.Exists(p) ? JsonSerializer.Deserialize<AssistantKeys>(File.ReadAllText(p), Opts) ?? new() : new(); }
        catch { return new(); }
    }

    public void Save(string? folder = null)
    {
        if (ReadOnly) return;
        try
        {
            var p = PathIn(folder);
            var json = JsonSerializer.Serialize(this, Opts);
            if (File.Exists(p)) File.Delete(p);
            if (OperatingSystem.IsWindows()) File.WriteAllText(p, json, new UTF8Encoding(false));
            else
            {
                using var fs = new FileStream(p, new FileStreamOptions { Mode = FileMode.CreateNew, Access = FileAccess.Write, UnixCreateMode = UnixFileMode.UserRead | UnixFileMode.UserWrite });
                fs.Write(Encoding.UTF8.GetBytes(json));
            }
        }
        catch { }
    }

    public string? Key(AIProvider p)
    {
        var k = p switch { AIProvider.Claude => Claude, AIProvider.OpenAI => Openai, AIProvider.Gemini => Gemini, _ => null };
        k = k?.Trim();
        return string.IsNullOrEmpty(k) ? null : k;
    }

    public void Set(AIProvider p, string? v)
    {
        var k = string.IsNullOrWhiteSpace(v) ? null : v.Trim();
        switch (p) { case AIProvider.Claude: Claude = k; break; case AIProvider.OpenAI: Openai = k; break; case AIProvider.Gemini: Gemini = k; break; }
    }
}

// MARK: Provider-neutral conversation

public sealed record ToolCall(string Id, string Name, JsonNode? Args, JsonNode? Extra = null);

public enum ChatRole { User, Assistant }

public abstract record ChatPart
{
    public sealed record Text(string Value) : ChatPart;
    public sealed record Call(ToolCall Tool) : ChatPart;
    public sealed record Result(string Id, string Name, string Content, bool IsError) : ChatPart;
}

public sealed record ChatMessage(ChatRole Role, List<ChatPart> Parts);

public sealed class AIError : Exception
{
    /// <summary>HTTP status from the provider, when there was one (404 = model retired or misspelled).</summary>
    public int? Status { get; }
    public AIError(string message, int? status = null) : base(message) { Status = status; }
}

/// <summary>Requests and streaming (the Mac's AIClient).</summary>
public static class AIClient
{
    private static readonly HttpClient Http = new() { Timeout = TimeSpan.FromSeconds(180) };

    public sealed record Req(string Url, Dictionary<string, string> Headers, JsonObject Body);

    /// <summary>One model turn: streams text through `onText` and returns the tool calls it asked for.</summary>
    public static async Task<List<ToolCall>> Turn(AIProvider provider, string model, string? key, string system, IReadOnlyList<ChatMessage> messages,
        IReadOnlyList<ToolSpec> tools, Action<string> onText, CancellationToken ct)
    {
        var r = Request(provider, model, key, system, messages, tools);
        using var msg = new HttpRequestMessage(HttpMethod.Post, r.Url) { Content = new StringContent(J.Text(r.Body), Encoding.UTF8, "application/json") };
        foreach (var (k, v) in r.Headers) msg.Headers.TryAddWithoutValidation(k, v);
        using var resp = await Http.SendAsync(msg, HttpCompletionOption.ResponseHeadersRead, ct);
        using var stream = await resp.Content.ReadAsStreamAsync(ct);
        using var reader = new StreamReader(stream, Encoding.UTF8);
        if ((int)resp.StatusCode != 200)
        {
            var body = new StringBuilder();
            string? l;
            while ((l = await reader.ReadLineAsync(ct)) != null && body.Length < 4000) body.Append(l);
            throw new AIError(ErrorText((int)resp.StatusCode, body.ToString(), provider), ModelGone((int)resp.StatusCode, body.ToString()) ? 404 : (int)resp.StatusCode);
        }
        var parser = new StreamParser(provider);
        string? line;
        while ((line = await reader.ReadLineAsync(ct)) != null)
        {
            ct.ThrowIfCancellationRequested();
            foreach (var t in parser.Feed(line)) onText(t);
        }
        return parser.Finish();
    }

    public static string ErrorText(int status, string body, AIProvider provider)
    {
        var v = J.Parse(body);
        var msg = v.Get("error").Get("message").Str() ?? v.Get("error").Str() ?? (body.Length > 300 ? body[..300] : body);
        return status switch
        {
            401 or 403 => L.T("المفتاح غير صحيح أو لا يملك صلاحية. تحقق منه في الإعدادات › المساعد الذكي.") + $" ({msg})",
            404 => L.T("النموذج غير موجود عند المزوّد. غيّر اسم النموذج في الإعدادات.") + $" ({msg})",
            500 or 502 or 503 or 504 or 529 => L.T("%@ مشغول الآن. جرّب بعد دقيقة.", provider.Title()) + $" ({msg})",
            429 => L.T("تجاوزت حد الاستخدام عند المزوّد أو نفد الرصيد. حاول لاحقًا.") + $" ({msg})",
            _ => $"{provider.Title()} {status}: {msg}",
        };
    }

    private static JsonArray FunctionTools(IReadOnlyList<ToolSpec> tools) =>
        J.Arr(tools.Select(t => (JsonNode?)J.Obj(("type", "function"), ("function", J.Obj(("name", t.Name), ("description", t.Description), ("parameters", J.Clone(t.Schema)))))));

    /// <summary>The HTTP request for one turn (pure: tested).</summary>
    public static Req Request(AIProvider provider, string model, string? key, string system, IReadOnlyList<ChatMessage> messages, IReadOnlyList<ToolSpec> tools)
    {
        if (provider.NeedsKey() && key == null) throw new AIError(L.T("أضف مفتاح %@ في الإعدادات › المساعد الذكي.", provider.Title()));
        switch (provider)
        {
            case AIProvider.Claude:
                return new Req("https://api.anthropic.com/v1/messages", new() { ["x-api-key"] = key!, ["anthropic-version"] = "2023-06-01" },
                    J.Obj(("model", model), ("max_tokens", 4096), ("stream", true), ("system", system), ("messages", J.Arr(AnthropicMessages(messages))),
                        ("tools", J.Arr(tools.Select(t => (JsonNode?)J.Obj(("name", t.Name), ("description", t.Description), ("input_schema", J.Clone(t.Schema))))))));
            case AIProvider.OpenAI:
                return new Req("https://api.openai.com/v1/chat/completions", new() { ["Authorization"] = "Bearer " + key },
                    J.Obj(("model", model), ("stream", true),
                        ("messages", J.Arr(new JsonNode?[] { J.Obj(("role", "system"), ("content", system)) }.Concat(OpenAIMessages(messages)))),
                        ("tools", FunctionTools(tools))));
            case AIProvider.Gemini:
                return new Req($"https://generativelanguage.googleapis.com/v1beta/models/{Uri.EscapeDataString(model)}:streamGenerateContent?alt=sse",
                    new() { ["x-goog-api-key"] = key! },
                    J.Obj(("systemInstruction", J.Obj(("parts", J.Arr(new JsonNode?[] { J.Obj(("text", system)) })))),
                        ("contents", J.Arr(GeminiContents(messages))),
                        ("tools", J.Arr(new JsonNode?[] { J.Obj(("functionDeclarations", J.Arr(tools.Select(t => (JsonNode?)GeminiDeclaration(t))))) }))));
            default:
                return new Req("http://127.0.0.1:11434/api/chat", new(),
                    J.Obj(("model", model), ("stream", true),
                        ("messages", J.Arr(new JsonNode?[] { J.Obj(("role", "system"), ("content", system)) }.Concat(OllamaMessages(messages)))),
                        ("tools", FunctionTools(tools))));
        }
    }

    private static string TextOf(ChatMessage m) => string.Join("\n", m.Parts.OfType<ChatPart.Text>().Select(t => t.Value));
    private static JsonNode ArgsObj(JsonNode? a) => a is JsonObject ? J.Clone(a)! : new JsonObject();

    public static IEnumerable<JsonNode?> AnthropicMessages(IReadOnlyList<ChatMessage> ms) => ms.Select(m => (JsonNode?)J.Obj(
        ("role", m.Role == ChatRole.User ? "user" : "assistant"),
        ("content", J.Arr(m.Parts.Select(p => (JsonNode?)(p switch
        {
            ChatPart.Text t => J.Obj(("type", "text"), ("text", t.Value)),
            ChatPart.Call c => J.Obj(("type", "tool_use"), ("id", c.Tool.Id), ("name", c.Tool.Name), ("input", ArgsObj(c.Tool.Args))),
            ChatPart.Result r => J.Obj(("type", "tool_result"), ("tool_use_id", r.Id), ("content", r.Content), ("is_error", r.IsError)),
            _ => new JsonObject(),
        }))))));

    public static IEnumerable<JsonNode?> OpenAIMessages(IReadOnlyList<ChatMessage> ms)
    {
        foreach (var m in ms)
        {
            var text = TextOf(m);
            if (m.Role == ChatRole.Assistant)
            {
                var calls = m.Parts.OfType<ChatPart.Call>().Select(c => (JsonNode?)J.Obj(("id", c.Tool.Id), ("type", "function"),
                    ("function", J.Obj(("name", c.Tool.Name), ("arguments", J.Text(ArgsObj(c.Tool.Args))))))).ToList();
                var o = J.Obj(("role", "assistant"), ("content", text.Length == 0 ? null : JsonValue.Create(text)));
                if (calls.Count > 0) o["tool_calls"] = J.Arr(calls);
                yield return o;
            }
            else
            {
                foreach (var r in m.Parts.OfType<ChatPart.Result>()) yield return J.Obj(("role", "tool"), ("tool_call_id", r.Id), ("content", r.Content));
                if (text.Length > 0) yield return J.Obj(("role", "user"), ("content", text));
            }
        }
    }

    public static IEnumerable<JsonNode?> OllamaMessages(IReadOnlyList<ChatMessage> ms)
    {
        foreach (var m in ms)
        {
            var text = TextOf(m);
            if (m.Role == ChatRole.Assistant)
            {
                var calls = m.Parts.OfType<ChatPart.Call>().Select(c => (JsonNode?)J.Obj(("function", J.Obj(("name", c.Tool.Name), ("arguments", ArgsObj(c.Tool.Args)))))).ToList();
                var o = J.Obj(("role", "assistant"), ("content", text));
                if (calls.Count > 0) o["tool_calls"] = J.Arr(calls);
                yield return o;
            }
            else
            {
                foreach (var r in m.Parts.OfType<ChatPart.Result>()) yield return J.Obj(("role", "tool"), ("tool_name", r.Name), ("content", r.Content));
                if (text.Length > 0) yield return J.Obj(("role", "user"), ("content", text));
            }
        }
    }

    public static IEnumerable<JsonNode?> GeminiContents(IReadOnlyList<ChatMessage> ms) => ms.Select(m => (JsonNode?)J.Obj(
        ("role", m.Role == ChatRole.User ? "user" : "model"),
        ("parts", J.Arr(m.Parts.Select(p => (JsonNode?)(p switch
        {
            ChatPart.Text t => J.Obj(("text", t.Value)),
            ChatPart.Call c => GeminiCall(c.Tool),
            ChatPart.Result r => J.Obj(("functionResponse", J.Obj(("name", r.Name), ("response", J.Obj(("result", J.Parse(r.Content) ?? JsonValue.Create(r.Content))))))),
            _ => new JsonObject(),
        }))))));

    private static JsonObject GeminiCall(ToolCall c)
    {
        var o = J.Obj(("functionCall", J.Obj(("name", c.Name), ("args", ArgsObj(c.Args)))));
        if (c.Extra.Get("thoughtSignature") is JsonNode sig) o["thoughtSignature"] = J.Clone(sig);
        return o;
    }

    /// <summary>Gemini accepts an OpenAPI subset: no-argument tools leave `parameters` out.</summary>
    public static JsonObject GeminiDeclaration(ToolSpec t)
    {
        var o = J.Obj(("name", t.Name), ("description", t.Description));
        if (t.Schema.Get("properties") is JsonObject props && props.Count > 0) o["parameters"] = J.Clone(t.Schema);
        return o;
    }

    /// <summary>Overloaded or briefly down: worth waiting and trying again.</summary>
    public static bool IsBusy(int status) => status is 500 or 502 or 503 or 504 or 529;

    /// <summary>A smaller model of the same provider that is usually free when the main one is overloaded.</summary>
    public static string? LighterModel(string model, AIProvider provider)
    {
        var m = model.ToLowerInvariant();
        return provider switch
        {
            AIProvider.Gemini => m.Contains("lite") ? null : "gemini-flash-lite-latest",
            AIProvider.Claude => m.Contains("haiku") ? null : "claude-haiku-5-5",
            AIProvider.OpenAI => m.Contains("mini") ? null : "gpt-5-mini",
            _ => null,
        };
    }

    /// <summary>The provider says this model no longer exists (404, or Gemini's 400 "no longer available").</summary>
    public static bool ModelGone(int status, string body)
    {
        if (status == 404) return true;
        var b = body.ToLowerInvariant();
        return status == 400 && (b.Contains("no longer available") || b.Contains("not found") || b.Contains("does not exist"));
    }

    /// <summary>The models this key can use, as the provider lists them (empty when it can't be read).</summary>
    public static async Task<List<string>> CloudModels(AIProvider provider, string? key)
    {
        if (provider == AIProvider.Ollama) return await OllamaModels();
        if (key == null) return new();
        try
        {
            var (url, headers) = provider switch
            {
                AIProvider.Claude => ("https://api.anthropic.com/v1/models?limit=100", new[] { ("x-api-key", key), ("anthropic-version", "2023-06-01") }),
                AIProvider.OpenAI => ("https://api.openai.com/v1/models", new[] { ("Authorization", "Bearer " + key) }),
                _ => ("https://generativelanguage.googleapis.com/v1beta/models?pageSize=200", new[] { ("x-goog-api-key", key) }),
            };
            using var msg = new HttpRequestMessage(HttpMethod.Get, url);
            foreach (var (k, v) in headers) msg.Headers.TryAddWithoutValidation(k, v);
            using var c = new HttpClient { Timeout = TimeSpan.FromSeconds(15) };
            using var resp = await c.SendAsync(msg);
            if ((int)resp.StatusCode != 200) return new();
            var j = J.Parse(await resp.Content.ReadAsStringAsync());
            if (provider == AIProvider.Gemini)
                return j.Get("models").Array()?.Where(m => m.Get("supportedGenerationMethods").Array() is not JsonArray a || a.Any(x => x.Str() == "generateContent"))
                    .Select(m => m.Get("name").Str()).OfType<string>().Select(n => n.StartsWith("models/") ? n[7..] : n).ToList() ?? new();
            return j.Get("data").Array()?.Select(m => m.Get("id").Str()).OfType<string>().ToList() ?? new();
        }
        catch { return new(); }
    }

    /// <summary>The best chat model in a provider's list to replace a retired one: the newest of the same kind
    /// (flash, sonnet, mini…), skipping previews, audio, image and embedding models. Pure: tested.</summary>
    public static string? Replacement(string old, AIProvider provider, IEnumerable<string> list)
    {
        string[] skip = { "preview", "exp", "tts", "image", "embed", "audio", "live", "realtime", "transcribe", "search",
                          "vision", "instruct", "moderation", "dall", "whisper", "codex", "computer", "aqa", "gemma", "learnlm", "robotics" };
        var usable = list.Where(m =>
        {
            var l = m.ToLowerInvariant();
            var fam = provider switch
            {
                AIProvider.Claude => l.StartsWith("claude-"),
                AIProvider.OpenAI => l.StartsWith("gpt-") || System.Text.RegularExpressions.Regex.IsMatch(l, @"^o\d"),
                AIProvider.Gemini => l.StartsWith("gemini-"),
                _ => true,
            };
            var snapshot = provider != AIProvider.Claude && System.Text.RegularExpressions.Regex.IsMatch(l, @"-\d{3,}");
            return fam && !snapshot && !skip.Any(l.Contains);
        }).ToList();
        if (usable.Count == 0) return null;
        var o = old.ToLowerInvariant();
        var kind = new[] { "flash-lite", "flash", "pro", "haiku", "sonnet", "opus", "nano", "mini" }.FirstOrDefault(o.Contains);
        var same = usable.Where(m =>
        {
            var l = m.ToLowerInvariant();
            if (kind == null) return true;
            if (kind == "flash") return l.Contains("flash") && !l.Contains("lite");
            return l.Contains(kind);
        }).ToList();
        var pool = same.Count > 0 ? same : usable;
        static int[] Key(string m) => m.Contains("latest") ? new[] { 9999 }
            : System.Text.RegularExpressions.Regex.Matches(m, @"\d+").Select(x => int.TryParse(x.Value, out var n) ? n : 0).Where(n => n < 1000).ToArray();
        static int Cmp(int[] a, int[] b)
        {
            for (int i = 0; i < Math.Min(a.Length, b.Length); i++) if (a[i] != b[i]) return a[i].CompareTo(b[i]);
            return a.Length.CompareTo(b.Length);
        }
        var best = pool[0];
        foreach (var m in pool.Skip(1))
        {
            var c = Cmp(Key(m), Key(best));
            if (c > 0 || (c == 0 && m.Length < best.Length)) best = m;
        }
        return best;
    }

    /// <summary>Installed Ollama models (local, no internet).</summary>
    public static async Task<List<string>> OllamaModels()
    {
        try
        {
            using var c = new HttpClient { Timeout = TimeSpan.FromSeconds(5) };
            var v = J.Parse(await c.GetStringAsync("http://127.0.0.1:11434/api/tags"));
            return v.Get("models").Array()?.Select(m => m.Get("name").Str()).OfType<string>().ToList() ?? new();
        }
        catch { return new(); }
    }
}

/// <summary>Reads one provider's stream line by line (SSE "data: …" lines, or Ollama's JSON lines). Pure: tested.</summary>
public sealed class StreamParser
{
    private readonly AIProvider _provider;
    private readonly SortedDictionary<int, (string id, string name, StringBuilder json, JsonNode? extra)> _calls = new();
    private readonly List<ToolCall> _done = new();
    private int _counter;

    public StreamParser(AIProvider provider) { _provider = provider; }

    /// <summary>Text pieces found in this line.</summary>
    public List<string> Feed(string raw)
    {
        var line = raw.Trim();
        if (_provider != AIProvider.Ollama)
        {
            if (!line.StartsWith("data:", StringComparison.Ordinal)) return new();
            line = line[5..].Trim();
            if (line == "[DONE]") return new();
        }
        if (line.Length == 0 || J.Parse(line) is not JsonNode v) return new();
        if (v.Get("error") is JsonNode e) throw new AIError(e.Get("message").Str() ?? e.Str() ?? line);
        return _provider switch
        {
            AIProvider.Claude => Claude(v),
            AIProvider.OpenAI => OpenAI(v),
            AIProvider.Gemini => Gemini(v),
            _ => Ollama(v),
        };
    }

    public List<ToolCall> Finish()
    {
        foreach (var i in _calls.Keys.ToList()) Flush(i);
        return _done;
    }

    private void Flush(int i)
    {
        if (!_calls.Remove(i, out var c) || c.name.Length == 0) return;
        var j = c.json.ToString();
        var args = j.Trim().Length == 0 ? new JsonObject() : J.Parse(j) ?? new JsonObject();
        _done.Add(new ToolCall(c.id.Length == 0 ? NewId() : c.id, c.name, args, c.extra));
    }

    private string NewId() { _counter++; return $"call_{_counter}_{Guid.NewGuid().ToString("N")[..8]}"; }

    private List<string> Claude(JsonNode v)
    {
        int i = v.Get("index").Int() ?? 0;
        switch (v.Get("type").Str())
        {
            case "content_block_start":
                var b = v.Get("content_block");
                if (b.Get("type").Str() == "tool_use") _calls[i] = (b.Get("id").Str() ?? "", b.Get("name").Str() ?? "", new StringBuilder(), null);
                if (b.Get("text").Str() is { Length: > 0 } t0) return new() { t0 };
                break;
            case "content_block_delta":
                var d = v.Get("delta");
                if (d.Get("type").Str() == "text_delta" && d.Get("text").Str() is string t) return new() { t };
                if (d.Get("type").Str() == "input_json_delta" && d.Get("partial_json").Str() is string pj && _calls.TryGetValue(i, out var c)) c.json.Append(pj);
                break;
            case "content_block_stop": Flush(i); break;
        }
        return new();
    }

    private List<string> OpenAI(JsonNode v)
    {
        var d = v.Get("choices").Array()?.FirstOrDefault().Get("delta");
        if (d == null) return new();
        foreach (var c in d.Get("tool_calls").Array() ?? new JsonArray())
        {
            int i = c.Get("index").Int() ?? 0;
            var cur = _calls.TryGetValue(i, out var x) ? x : ("", "", new StringBuilder(), null);
            if (c.Get("id").Str() is string id) cur.Item1 = id;
            if (c.Get("function").Get("name").Str() is string n) cur.Item2 += n;
            if (c.Get("function").Get("arguments").Str() is string a) cur.Item3.Append(a);
            _calls[i] = cur;
        }
        return d.Get("content").Str() is { Length: > 0 } t ? new() { t } : new();
    }

    private List<string> Gemini(JsonNode v)
    {
        var out_ = new List<string>();
        foreach (var p in v.Get("candidates").Array()?.FirstOrDefault().Get("content").Get("parts").Array() ?? new JsonArray())
        {
            if (p.Get("thought").Bool() == true) continue;
            if (p.Get("text").Str() is { Length: > 0 } t) out_.Add(t);
            if (p.Get("functionCall") is JsonNode f)
            {
                var extra = p.Get("thoughtSignature") is JsonNode sig ? J.Obj(("thoughtSignature", J.Clone(sig))) : null;
                _done.Add(new ToolCall(f.Get("id").Str() ?? NewId(), f.Get("name").Str() ?? "", J.Clone(f.Get("args")) ?? new JsonObject(), extra));
            }
        }
        return out_;
    }

    private List<string> Ollama(JsonNode v)
    {
        var m = v.Get("message");
        foreach (var c in m.Get("tool_calls").Array() ?? new JsonArray())
        {
            var args = c.Get("function").Get("arguments");
            JsonNode a = args.Str() is string s ? J.Parse(s) ?? new JsonObject() : J.Clone(args) ?? new JsonObject();
            _done.Add(new ToolCall(NewId(), c.Get("function").Get("name").Str() ?? "", a));
        }
        return m.Get("content").Str() is { Length: > 0 } t ? new() { t } : new();
    }
}
