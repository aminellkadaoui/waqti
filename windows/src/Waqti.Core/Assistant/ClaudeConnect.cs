using System;
using System.IO;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;

namespace Waqti.Core.Assistant;

/// <summary>Writing the MCP entry for Claude Desktop (%APPDATA%\Claude\claude_desktop_config.json), and the command for
/// Claude Code. Only on the user's click, after a confirmation.</summary>
public static class ClaudeConnect
{
    public sealed class Failure : Exception { public Failure(string m) : base(m) { } }

    public static string DesktopConfigPath =>
        Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData), "Claude", "claude_desktop_config.json");

    public static string CodeCommand(string exe) => $"claude mcp add --scope user waqti -- \"{exe}\" --mcp";

    /// <summary>Adds or replaces mcpServers.waqti and keeps everything else (pure: tested). Throws on invalid JSON.</summary>
    public static string Merged(string? existing, string exePath)
    {
        JsonObject root = new();
        if (!string.IsNullOrWhiteSpace(existing))
        {
            JsonNode? n;
            try { n = JsonNode.Parse(existing, documentOptions: new JsonDocumentOptions { CommentHandling = JsonCommentHandling.Skip, AllowTrailingCommas = true }); }
            catch { n = null; }
            root = n as JsonObject ?? throw new Failure(L.T("ملف إعدادات Claude Desktop غير صالح، فلم يُغيَّر. أصلحه ثم حاول مجددًا."));
        }
        if (root["mcpServers"] is not JsonObject servers)
        {
            servers = new JsonObject();
            root["mcpServers"] = servers;
        }
        servers["waqti"] = J.Obj(("command", exePath), ("args", J.Strings(new[] { "--mcp" })));
        return root.ToJsonString(J.Pretty);
    }

    /// <summary>Writes the config (backup of the old file first). Throws Failure with a message for the user.</summary>
    public static void LinkDesktop(string exePath, string? configPath = null)
    {
        var path = configPath ?? DesktopConfigPath;
        string? old = File.Exists(path) ? File.ReadAllText(path) : null;
        var next = Merged(old, exePath);
        Directory.CreateDirectory(Path.GetDirectoryName(path)!);
        if (old != null) File.WriteAllText(path + ".waqti-backup", old, new UTF8Encoding(false));
        Paths.WriteAtomic(path, next);
    }

    public static bool DesktopLinked(string? configPath = null)
    {
        try
        {
            var p = configPath ?? DesktopConfigPath;
            return File.Exists(p) && JsonNode.Parse(File.ReadAllText(p))?["mcpServers"]?["waqti"] != null;
        }
        catch { return false; }
    }
}
