using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.IO;
using System.IO.Compression;
using System.Linq;
using System.Net;
using System.Net.Http;
using System.Text.Json;
using System.Text.RegularExpressions;
using System.Threading.Tasks;
using Avalonia.Threading;
using Waqti.Core;

namespace Waqti.App.Platform;

/// <summary>What a release line is about, in the order shown (the Mac's NoteKind).</summary>
public enum NoteKind { New, Fixes, Improvements, Changes, Notes }

public sealed record NoteSection(NoteKind Kind, List<string> Items);
public sealed record NotesEntry(string Version, List<NoteSection> Sections);

/// <summary>A published GitHub release: tag, body and the Windows zip.</summary>
public sealed record Release(string Version, string Body, string? WindowsZip, string Page);

/// <summary>Release notes in the app's format (CLAUDE.md «Releasing»): Arabic, `---`, English; `## ✨ جديد` style
/// headings. A port of the Mac's ReleaseNotes.swift.</summary>
public static class ReleaseNotes
{
    public static string Title(NoteKind k) => k switch
    {
        NoteKind.New => L.T("ميزات جديدة"), NoteKind.Fixes => L.T("إصلاحات"), NoteKind.Improvements => L.T("تحسينات"),
        NoteKind.Changes => L.T("تغييرات"), _ => L.T("ملاحظات"),
    };

    public static string Emoji(NoteKind k) => k switch
    {
        NoteKind.New => "✨", NoteKind.Fixes => "🛠️", NoteKind.Improvements => "⚡", NoteKind.Changes => "🔁", _ => "📝",
    };

    private static bool IsRule(string line)
    {
        var t = line.Trim();
        if (t.Length < 3 || "-*_".IndexOf(t[0]) < 0) return false;
        return t.All(c => c == t[0] || c == ' ');
    }

    private static bool IsArabic(string s)
    {
        int ar = 0, latin = 0;
        foreach (var c in s)
        {
            if (c >= '؀' && c <= 'ۿ') ar++;
            else if ((c >= 'A' && c <= 'Z') || (c >= 'a' && c <= 'z')) latin++;
        }
        return ar > latin;
    }

    /// <summary>The part for the interface language: Arabic for Arabic, the other part otherwise.</summary>
    public static string LocalizedPart(string body, bool arabic)
    {
        var lines = body.Replace("\r\n", "\n").Split('\n');
        int i = Array.FindIndex(lines, IsRule);
        var parts = i < 0 ? new[] { body } : new[] { string.Join("\n", lines[..i]), string.Join("\n", lines[(i + 1)..]) };
        var ps = parts.Where(p => p.Trim().Length > 0).ToList();
        if (ps.Count <= 1) return ps.FirstOrDefault() ?? "";
        return ps.FirstOrDefault(p => IsArabic(p) == arabic) ?? ps[0];
    }

    private static NoteKind? KindOf(string heading)
    {
        if (heading.Contains('✨') || heading.Contains("🆕")) return NoteKind.New;
        if (heading.Contains("🛠") || heading.Contains("🐛") || heading.Contains("🐞") || heading.Contains("🔧")) return NoteKind.Fixes;
        if (heading.Contains('⚡') || heading.Contains("🚀")) return NoteKind.Improvements;
        if (heading.Contains("🔁") || heading.Contains("🔄")) return NoteKind.Changes;
        var norm = Regex.Replace(heading.ToLowerInvariant().Replace('إ', 'ا').Replace('أ', 'ا').Replace('آ', 'ا'), @"[^\p{L}\s]", " ");
        var words = norm.Split(' ', StringSplitOptions.RemoveEmptyEntries).ToHashSet();
        (NoteKind, string[])[] table =
        {
            (NoteKind.Fixes, new[] { "اصلاحات", "الاصلاحات", "اصلاح", "fixes", "fix", "fixed", "bugfixes", "bug" }),
            (NoteKind.Improvements, new[] { "تحسينات", "التحسينات", "تحسين", "improvements", "improvement", "improved" }),
            (NoteKind.Changes, new[] { "تغييرات", "التغييرات", "تغيير", "changes", "change", "changed" }),
            (NoteKind.New, new[] { "جديد", "الجديد", "جديدة", "new", "features", "feature", "added" }),
        };
        foreach (var (k, w) in table) if (w.Any(words.Contains)) return k;
        return null;
    }

    public static List<NoteSection> Parse(string text)
    {
        var items = new Dictionary<NoteKind, List<string>>();
        var kind = NoteKind.Notes;
        // HTML comments (`<!-- critical -->`) are markers for the app, not notes.
        foreach (var raw in UpdateLogic.StripComments(text).Replace("\r\n", "\n").Split('\n'))
        {
            var line = raw.Trim();
            if (line.Length == 0 || IsRule(line)) continue;
            if (line.StartsWith('#'))
            {
                var h = line.TrimStart('#');
                kind = KindOf(h) ?? NoteKind.Notes;
                continue;
            }
            if (line.StartsWith("- ") || line.StartsWith("* ") || line.StartsWith("• ")) line = line[2..].Trim();
            if (line.Length == 0) continue;
            if (!items.TryGetValue(kind, out var list)) items[kind] = list = new();
            list.Add(line);
        }
        return Enum.GetValues<NoteKind>().Where(items.ContainsKey).Select(k => new NoteSection(k, items[k])).ToList();
    }

    public static NotesEntry Entry(Release r) => new(r.Version, Parse(LocalizedPart(r.Body, L.IsRightToLeft)));
}

/// <summary>In-app updates (the Mac's Updater): asks GitHub for the latest releases at start (after 8 s) and every 6 hours
/// (a plain GET, no data about the user), shows «تحديث جديد متاح», and «تحديث الآن» downloads
/// Waqti-Windows-x64.zip, swaps the running Waqti.exe (renamed to Waqti.old.exe, which Windows allows while it
/// runs) and starts the new one. The data folder is never touched.</summary>
public sealed class Updater
{
    public static Updater Shared { get; } = new();
    public const string ReleasesUrl = "https://api.github.com/repos/aminellkadaoui/waqti/releases?per_page=10";
    public const string ReleasesPage = "https://github.com/aminellkadaoui/waqti/releases/latest";
    public const string AssetName = "Waqti-Windows-x64.zip";
    public const string AfterUpdateArg = "--after-update";

    public enum Phase { Idle, Checking, UpToDate, Downloading, Installing, Failed }

    public Phase State { get; private set; } = Phase.Idle;
    public string? Error { get; private set; }
    public double Progress { get; private set; }
    public Release? Available { get; private set; }
    /// <summary>A release newer than this one is marked `&lt;!-- critical --&gt;`: no «لاحقًا», no skip, the popup can't be
    /// closed by clicking outside or Esc.</summary>
    public bool Critical { get; private set; }
    /// <summary>Raised on the UI thread when a new (or required) update was found: the window shows «تحديث جديد متاح».</summary>
    public event Action? ShowUpdate;
    /// <summary>Notes of every release newer than this one, newest first.</summary>
    public List<NotesEntry> Notes { get; private set; } = new();
    public DateTime? LastChecked { get; private set; }
    public event Action? Changed;

    private DispatcherTimer? _timer;
    private static readonly HttpClient Http = CreateClient();

    private static HttpClient CreateClient()
    {
        var h = new HttpClient { Timeout = TimeSpan.FromSeconds(60) };
        h.DefaultRequestHeaders.UserAgent.ParseAdd("Waqti-Updater");
        h.DefaultRequestHeaders.Accept.ParseAdd("application/vnd.github+json");
        return h;
    }

    /// <summary>"0.2.21" from the assembly version (set from the repository's VERSION file at build time).</summary>
    public static string CurrentVersion
    {
        get
        {
            var v = typeof(Updater).Assembly.GetName().Version;
            return v == null ? "0.0.0" : $"{v.Major}.{Math.Max(0, v.Minor)}.{Math.Max(0, v.Build)}";
        }
    }

    public static int[] Parse(string v)
    {
        var parts = v.Trim().TrimStart('v', 'V').Split('.', '-', '+');
        var n = new int[3];
        for (int i = 0; i < 3 && i < parts.Length; i++) int.TryParse(parts[i], out n[i]);
        return n;
    }

    public static bool IsNewer(string remote, string current)
    {
        var a = Parse(remote); var b = Parse(current);
        for (int i = 0; i < 3; i++) if (a[i] != b[i]) return a[i] > b[i];
        return false;
    }

    /// <summary>Removes the copy left by the last update, then checks now and every 6 hours.</summary>
    public void Start()
    {
        CleanOldCopy();
        if (_timer != null) return;
        _timer = new DispatcherTimer { Interval = TimeSpan.FromHours(6) };
        _timer.Tick += (_, _) => { if (AppState.Shared.Settings.UpdatesAutoCheck) _ = Check(manual: false); };
        _timer.Start();
        DispatcherTimer.RunOnce(() => { if (AppState.Shared.Settings.UpdatesAutoCheck) _ = Check(manual: false); }, TimeSpan.FromSeconds(8));
        DispatcherTimer.RunOnce(() => _ = WhatsNewAtLaunch(), TimeSpan.FromSeconds(12));
    }

    // MARK: «ما الجديد»

    /// <summary>The notes of the running version, once fetched.</summary>
    public NotesEntry? WhatsNew { get; private set; }
    public bool LoadingWhatsNew { get; private set; }
    public string? WhatsNewError { get; private set; }
    /// <summary>Raised on the UI thread when «ما الجديد» should be shown.</summary>
    public event Action? ShowWhatsNew;

    /// <summary>«ما الجديد» once per new version. `seen` is the last version the user ran; a fresh install (not
    /// onboarded yet) shows nothing, an install from before this setting existed counts as an update.</summary>
    public static bool ShouldShowWhatsNew(string? seen, string current, bool onboarded) => UpdateLogic.ShouldShowWhatsNew(seen, current, onboarded);

    /// <summary>The release of exactly this version.</summary>
    public static Release? ReleaseFor(IEnumerable<Release> releases, string version)
    {
        var v = Parse(version);
        return releases.FirstOrDefault(r => Parse(r.Version).SequenceEqual(v));
    }

    private static async Task<List<Release>> FetchReleases()
    {
        using var resp = await Http.GetAsync(ReleasesUrl);
        resp.EnsureSuccessStatusCode();
        return ParseReleases(await resp.Content.ReadAsStringAsync());
    }

    /// <summary>First launch of a new version: show its notes once. Offline: try again at the next launch. With automatic
    /// checks off, nothing is fetched (the button in Settings still works).</summary>
    public async Task WhatsNewAtLaunch()
    {
        var st = AppState.Shared.Settings;
        var current = CurrentVersion;
        if (!ShouldShowWhatsNew(st.UpdatesLastSeenVersion, current, st.Onboarded) || !st.UpdatesAutoCheck)
        {
            st.UpdatesLastSeenVersion = current; st.Save(); return;
        }
        List<Release> list;
        try { list = await FetchReleases(); } catch { return; }
        st.UpdatesLastSeenVersion = current; st.Save();
        if (ReleaseFor(list, current) is not Release r) return;
        var e = ReleaseNotes.Entry(r);
        if (e.Sections.Count == 0 || Available != null) return;
        WhatsNew = e;
        Dispatcher.UIThread.Post(() => ShowWhatsNew?.Invoke());
    }

    /// <summary>«ما الجديد» in Settings › التحديثات.</summary>
    public async Task OpenWhatsNew()
    {
        if (LoadingWhatsNew) return;
        if (WhatsNew != null) { ShowWhatsNew?.Invoke(); return; }
        LoadingWhatsNew = true; WhatsNewError = null; Notify();
        try
        {
            var list = await FetchReleases();
            var e = ReleaseFor(list, CurrentVersion) is Release r ? ReleaseNotes.Entry(r) : null;
            if (e == null || e.Sections.Count == 0) WhatsNewError = L.T("لا توجد ملاحظات لهذا الإصدار على GitHub.");
            else { WhatsNew = e; Dispatcher.UIThread.Post(() => ShowWhatsNew?.Invoke()); }
        }
        catch { WhatsNewError = L.T("تعذّر الاتصال بـ GitHub. تحقّق من الإنترنت وحاول مرة أخرى."); }
        LoadingWhatsNew = false;
        Notify();
    }

    public string CurrentReleasePage => $"https://github.com/aminellkadaoui/waqti/releases/tag/v{CurrentVersion}";

    /// <summary>Hidden `--fake-whats-new` (with --snapshot): the «ما الجديد» popup with the sample notes.</summary>
    public void FakeWhatsNew()
    {
        var body = "## ✨ جديد\n- شاشة «ما الجديد» بعد كل تحديث.\n## 🛠️ إصلاحات\n- إشعار الاستعداد لا يتكرر بعد الأذان.\n## ⚡ تحسينات\n- فتح شاشة الإحصائيات أسرع.\n---\n## ✨ New\n- A «What's new» screen after every update.\n## 🛠️ Fixes\n- The get-ready notice no longer repeats after the adhan.\n## ⚡ Improvements\n- The Stats screen opens faster.";
        WhatsNew = ReleaseNotes.Entry(new Release(CurrentVersion, body, null, ReleasesPage));
    }

    public static void CleanOldCopy()
    {
        try
        {
            if (Environment.ProcessPath is string exe && Path.GetDirectoryName(exe) is string dir)
            {
                var old = Path.Combine(dir, Path.GetFileNameWithoutExtension(exe) + ".old.exe");
                if (File.Exists(old)) File.Delete(old);
            }
        }
        catch { }
    }

    private void Notify() => Dispatcher.UIThread.Post(() => Changed?.Invoke());

    public async Task Check(bool manual)
    {
        if (State is Phase.Checking or Phase.Downloading or Phase.Installing) return;
        State = Phase.Checking; Error = null; Notify();
        try
        {
            using var resp = await Http.GetAsync(ReleasesUrl);
            if (resp.StatusCode is HttpStatusCode.Forbidden or HttpStatusCode.TooManyRequests)
            {
                // GitHub allows 60 unauthenticated requests an hour; the next timer tick tries again.
                State = manual ? Phase.Failed : Phase.Idle;
                Error = L.T("طلبات كثيرة إلى GitHub الآن. حاول بعد قليل.");
                Notify();
                return;
            }
            resp.EnsureSuccessStatusCode();
            var releases = ParseReleases(await resp.Content.ReadAsStringAsync());
            var current = CurrentVersion;
            var newer = releases.Where(r => IsNewer(r.Version, current)).OrderByDescending(r => r.Version, Comparer<string>.Create((a, b) => IsNewer(a, b) ? 1 : IsNewer(b, a) ? -1 : 0)).ToList();
            LastChecked = DateTime.Now;
            var skipped = AppState.Shared.Settings.UpdatesSkippedVersion;
            // «تحقّق الآن» shows a skipped version again (the user asked); so does a critical update.
            var offer = UpdateLogic.Offer(releases, r => r.Version, r => r.Body, r => r.WindowsZip != null, current, skipped, manual);
            if (offer is { } o)
            {
                var (top, critical) = o;
                bool isNew = Available?.Version != top.Version || Critical != critical;
                Available = top;
                Critical = critical;
                Notes = newer.Select(ReleaseNotes.Entry).Where(e => e.Sections.Count > 0).ToList();
                State = Phase.Idle;
                // At every launch (Available starts empty) and for «تحقّق الآن»: the popup. «لاحقًا» only closes it.
                if (isNew || manual) Dispatcher.UIThread.Post(() => ShowUpdate?.Invoke());
            }
            else
            {
                Available = null; Critical = false; Notes = new();
                State = Phase.UpToDate;
            }
        }
        catch
        {
            State = manual ? Phase.Failed : Phase.Idle;
            Error = L.T("تعذّر الاتصال بـ GitHub. تحقّق من الإنترنت وحاول مرة أخرى.");
        }
        Notify();
    }

    public static List<Release> ParseReleases(string json)
    {
        var list = new List<Release>();
        using var doc = JsonDocument.Parse(json);
        foreach (var r in doc.RootElement.EnumerateArray())
        {
            if (r.TryGetProperty("draft", out var d) && d.ValueKind == JsonValueKind.True) continue;
            if (r.TryGetProperty("prerelease", out var p) && p.ValueKind == JsonValueKind.True) continue;
            var tag = r.GetProperty("tag_name").GetString() ?? "";
            var body = r.TryGetProperty("body", out var b) ? b.GetString() ?? "" : "";
            var page = r.TryGetProperty("html_url", out var h) ? h.GetString() ?? ReleasesPage : ReleasesPage;
            string? zip = null;
            if (r.TryGetProperty("assets", out var assets))
                foreach (var a in assets.EnumerateArray())
                    if (a.GetProperty("name").GetString() == AssetName) zip = a.GetProperty("browser_download_url").GetString();
            var n = Parse(tag);
            list.Add(new Release($"{n[0]}.{n[1]}.{n[2]}", body, zip, page));
        }
        return list;
    }

    /// <summary>Hidden `--fake-update 9.9.9` (with --snapshot): shows an update without the network.</summary>
    public void Fake(string version)
    {
        var body = "## ✨ جديد\n- شاشة «ما الجديد» بعد كل تحديث.\n## 🛠️ إصلاحات\n- إشعار الاستعداد لا يتكرر بعد الأذان.\n## ⚡ تحسينات\n- فتح شاشة الإحصائيات أسرع.\n---\n## ✨ New\n- A «What's new» screen after every update.\n## 🛠️ Fixes\n- The get-ready notice no longer repeats after the adhan.\n## ⚡ Improvements\n- The Stats screen opens faster.";
        // `--fake-critical` (hidden): the same popup for a release marked `<!-- critical -->`.
        if (Environment.GetCommandLineArgs().Contains("--fake-critical")) body = "<!-- critical -->\n" + body;
        Available = new Release(version, body, "https://example.invalid/" + AssetName, ReleasesPage);
        Critical = UpdateLogic.IsCritical(body);
        Notes = new() { ReleaseNotes.Entry(Available) };
    }

    public void Skip()
    {
        if (Available == null || Critical) return;
        AppState.Shared.Settings.UpdatesSkippedVersion = Available.Version;
        AppState.Shared.Settings.Save();
        Available = null;
        Notify();
    }

    /// <summary>Downloads the zip, checks the exe's version, swaps it in and restarts Waqti.</summary>
    public async Task Install()
    {
        var r = Available;
        if (r?.WindowsZip == null || State is Phase.Downloading or Phase.Installing) return;
        if (!OperatingSystem.IsWindows() || Environment.ProcessPath is not string exe) { OpenPage(); return; }
        State = Phase.Downloading; Progress = 0; Error = null; Notify();
        var dir = Path.Combine(Path.GetTempPath(), "Waqti-update-" + r.Version);
        try
        {
            if (Directory.Exists(dir)) Directory.Delete(dir, true);
            Directory.CreateDirectory(dir);
            var zip = Path.Combine(dir, AssetName);
            using (var resp = await Http.GetAsync(r.WindowsZip, HttpCompletionOption.ResponseHeadersRead))
            {
                resp.EnsureSuccessStatusCode();
                var total = resp.Content.Headers.ContentLength ?? 0;
                await using var src = await resp.Content.ReadAsStreamAsync();
                await using var dst = File.Create(zip);
                var buf = new byte[81920];
                long done = 0; int n;
                while ((n = await src.ReadAsync(buf)) > 0)
                {
                    await dst.WriteAsync(buf.AsMemory(0, n));
                    done += n;
                    if (total > 0) { Progress = (double)done / total; Notify(); }
                }
            }
            State = Phase.Installing; Notify();
            var fresh = Path.Combine(dir, "Waqti.exe");
            using (var archive = ZipFile.OpenRead(zip))
            {
                var entry = archive.Entries.FirstOrDefault(e => e.Name.Equals("Waqti.exe", StringComparison.OrdinalIgnoreCase))
                    ?? throw new InvalidDataException("no exe");
                entry.ExtractToFile(fresh, true);
            }
            var ver = FileVersionInfo.GetVersionInfo(fresh).ProductVersion ?? "";
            if (!ver.StartsWith(r.Version, StringComparison.Ordinal)) throw new InvalidDataException("version");
            var old = Path.Combine(Path.GetDirectoryName(exe)!, Path.GetFileNameWithoutExtension(exe) + ".old.exe");
            if (File.Exists(old)) File.Delete(old);
            File.Move(exe, old);
            try { File.Move(fresh, exe); }
            catch { File.Move(old, exe); throw; }
            // The new copy waits for this one to exit (single-instance lock), then opens its window.
            Process.Start(new ProcessStartInfo(exe, AfterUpdateArg) { UseShellExecute = false, WorkingDirectory = Path.GetDirectoryName(exe)! });
            Dispatcher.UIThread.Post(App.Quit);
        }
        catch (InvalidDataException)
        {
            State = Phase.Failed;
            Error = L.T("الملف الذي نُزّل لا يطابق وقتي (المعرّف أو رقم الإصدار مختلف)، لذلك لم يُثبَّت.");
        }
        catch (HttpRequestException)
        {
            State = Phase.Failed;
            Error = L.T("تعذّر تنزيل التحديث. تحقّق من الإنترنت وحاول مرة أخرى.");
        }
        catch
        {
            State = Phase.Failed;
            Error = L.T("تعذّر استبدال التطبيق. يمكنك تثبيت الإصدار الجديد يدويًا من صفحة الإصدار.");
        }
        Notify();
    }

    public void OpenPage()
    {
        try { Process.Start(new ProcessStartInfo(Available?.Page ?? ReleasesPage) { UseShellExecute = true }); } catch { }
    }

    /// <summary>The blocking service copy in Program Files is older than this app (after an update): it needs one
    /// more UAC prompt to be replaced.</summary>
    public static bool ServiceOutdated()
    {
        try
        {
            if (!OperatingSystem.IsWindows() || !File.Exists(BlockerService.Binary)) return false;
            var v = FileVersionInfo.GetVersionInfo(BlockerService.Binary).ProductVersion ?? "0.0.0";
            return IsNewer(CurrentVersion, v);
        }
        catch { return false; }
    }
}
