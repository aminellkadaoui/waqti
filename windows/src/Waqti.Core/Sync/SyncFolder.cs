using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Security.Cryptography;
using System.Text;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;
using Waqti.Core.Focus;
using Waqti.Core.Tasks;
using Waqti.Core.Tracking;

namespace Waqti.Core.Sync;

/// <summary>Three-way merge, the same rules as the Mac (Shared/SyncFolder.swift) and the iPhone (ios/SYNC.md).
/// `base` holds a fingerprint of each item as it was in the folder after the last sync, so we can tell which side
/// really changed it. An edit never loses to a delete; when both sides edited, the newer wins.</summary>
public static class SyncMerge
{
    /// <summary>SHA-256 of the item's JSON with sorted keys, without `updatedAt`.</summary>
    public static string ContentFingerprint<T>(T item)
    {
        var node = JsonSerializer.SerializeToNode(item, AppleJson.Options);
        if (node is JsonObject o) o.Remove("updatedAt");
        var canonical = Canonical(node);
        return Convert.ToHexString(SHA256.HashData(Encoding.UTF8.GetBytes(canonical))).ToLowerInvariant();
    }

    private static string Canonical(JsonNode? n)
    {
        switch (n)
        {
            case JsonObject o:
                return "{" + string.Join(",", o.OrderBy(p => p.Key, StringComparer.Ordinal).Select(p => JsonSerializer.Serialize(p.Key) + ":" + Canonical(p.Value))) + "}";
            case JsonArray a:
                return "[" + string.Join(",", a.Select(Canonical)) + "]";
            case null: return "null";
            case JsonValue v when v.TryGetValue<double>(out var d) && v.GetValueKind() == JsonValueKind.Number:
                // Dates are seconds as doubles: a round trip through a file may change the last digits.
                return Math.Round(d, 3).ToString("R", System.Globalization.CultureInfo.InvariantCulture);
            default: return n.ToJsonString();
        }
    }

    /// <summary>`local` = this PC, `remote` = the folder's copy (written by the iPhone or by us last time).</summary>
    public static List<T> Merge<T>(IReadOnlyList<T> local, DateTime localFileDate, IReadOnlyList<T> remote, DateTime remoteFileDate,
        IReadOnlyDictionary<Guid, string> baseFp, ISet<Guid> deletedHere, Func<T, Guid> id, Func<T, DateTime?> updated)
    {
        var remoteById = new Dictionary<Guid, T>();
        foreach (var r in remote) remoteById.TryAdd(id(r), r);
        var localIds = local.Select(id).ToHashSet();
        var out_ = new List<T>();
        foreach (var l in local)
        {
            var lid = id(l);
            var lf = ContentFingerprint(l);
            bool lChanged = !baseFp.TryGetValue(lid, out var lb) || lb != lf;
            if (remoteById.TryGetValue(lid, out var r))
            {
                var rf = ContentFingerprint(r);
                if (rf == lf) { out_.Add(updated(l) != null ? l : r); continue; }
                bool rChanged = !baseFp.TryGetValue(lid, out var rb) || rb != rf;
                if (lChanged && !rChanged) { out_.Add(l); continue; }
                if (rChanged && !lChanged) { out_.Add(r); continue; }
                var lt = updated(l) ?? localFileDate;
                var rt = updated(r) ?? remoteFileDate;
                out_.Add(rt > lt ? r : l);
            }
            else if (baseFp.ContainsKey(lid) && !lChanged) continue;   // deleted on the iPhone
            else out_.Add(l);                                            // new here, or edited here (an edit beats a delete)
        }
        foreach (var r in remote)
        {
            var rid = id(r);
            if (localIds.Contains(rid) || deletedHere.Contains(rid)) continue;
            if (baseFp.TryGetValue(rid, out var b) && b == ContentFingerprint(r)) continue;   // deleted on this PC
            out_.Add(r);
        }
        return out_;
    }

    public static Dictionary<Guid, string> Base<T>(IEnumerable<T> items, Func<T, Guid> id)
    {
        var d = new Dictionary<Guid, string>();
        foreach (var x in items) d.TryAdd(id(x), ContentFingerprint(x));
        return d;
    }

    /// <summary>tasks.json: tasks merged item by item; projects and views from the side that changed last, keeping
    /// every project name present on either side.</summary>
    public static TaskStore.FileModel MergeTasks(TaskStore.FileModel local, DateTime localDate, TaskStore.FileModel remote, DateTime remoteDate,
        IReadOnlyDictionary<Guid, string> baseFp, ISet<Guid> deletedHere)
    {
        var tasks = Merge(local.Tasks, localDate, remote.Tasks, remoteDate, baseFp, deletedHere, t => t.Id, t => t.UpdatedAt);
        bool remoteNewer = remoteDate > localDate;
        var out_ = new TaskStore.FileModel
        {
            Tasks = tasks,
            Projects = (remoteNewer ? remote.Projects : local.Projects).ToList(),
            Views = (remoteNewer ? remote.Views : local.Views).ToList(),
        };
        if (out_.Views.Count == 0) out_.Views = (local.Views.Count == 0 ? remote.Views : local.Views).ToList();
        foreach (var p in local.Projects.Concat(remote.Projects)) if (!out_.Projects.Contains(p)) out_.Projects.Add(p);
        return out_;
    }

    public static List<FocusSession> MergeSessions(IReadOnlyList<FocusSession> local, DateTime localDate, IReadOnlyList<FocusSession> remote, DateTime remoteDate,
        IReadOnlyDictionary<Guid, string> baseFp, ISet<Guid> deletedHere) =>
        Merge(local, localDate, remote, remoteDate, baseFp, deletedHere, s => s.Id, s => s.UpdatedAt).OrderBy(s => s.Start).ToList();

    public static string Json<T>(T value) => JsonSerializer.Serialize(value, AppleJson.Options);
}

/// <summary>summary.json: today's tracked time, read by the iPhone (Mac layout).</summary>
public sealed class SyncSummary
{
    public sealed class App
    {
        public string Name { get; set; } = "";
        [JsonPropertyName("bundleID")] public string BundleId { get; set; } = "";
        public double Seconds { get; set; }
    }
    public sealed class Site
    {
        public string Domain { get; set; } = "";
        public double Seconds { get; set; }
    }
    public int Version { get; set; } = 1;
    public string Day { get; set; } = "";
    public DateTime GeneratedAt { get; set; } = DateTime.Now;
    public string? Device { get; set; }
    public double Total { get; set; }
    public List<App> Apps { get; set; } = new();
    public List<Site> Sites { get; set; } = new();

    public static SyncSummary Make(IReadOnlyList<ActivityEvent> events, DateTime day, string? device) => new()
    {
        Day = day.ToString("yyyy-MM-dd", System.Globalization.CultureInfo.InvariantCulture),
        Device = device,
        Total = ActivitySummary.Total(events),
        Apps = ActivitySummary.Applications(events).Take(20).Select(r => new App { Name = r.Title, BundleId = r.BundleId ?? r.Id, Seconds = r.Seconds }).ToList(),
        Sites = ActivitySummary.Websites(events).Take(20).Select(r => new Site { Domain = r.Title, Seconds = r.Seconds }).ToList(),
    };
}

/// <summary>«المزامنة مع الآيفون»: reads the chosen folder (iCloud Drive, OneDrive…), merges, writes locally and (only
/// if different) into the folder. No server: the cloud drive carries the files between the devices.</summary>
public sealed class SyncFolder
{
    private readonly Settings _settings;
    private readonly TaskStore _tasks;
    private readonly FocusStore _focus;
    private readonly Func<DateTime, DateTime, IReadOnlyList<ActivityEvent>> _events;
    private readonly string _dataFolder;
    public string? Status { get; private set; }
    public bool Busy { get; private set; }
    /// <summary>True while a sync result is written into the stores (not a local change).</summary>
    public bool Applying { get; private set; }

    public SyncFolder(Settings settings, TaskStore tasks, FocusStore focus, Func<DateTime, DateTime, IReadOnlyList<ActivityEvent>> events, string? dataFolder = null)
    {
        _settings = settings; _tasks = tasks; _focus = focus; _events = events; _dataFolder = dataFolder ?? Paths.Folder;
    }

    public string? FolderPath => _settings.SyncFolderPath;

    /// <summary>iCloud Drive for Windows (%USERPROFILE%\iCloudDrive), if it is installed.</summary>
    public static string? ICloudDrive
    {
        get
        {
            var p = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.UserProfile), "iCloudDrive");
            return Directory.Exists(p) ? p : null;
        }
    }

    public static string? SuggestedFolder => ICloudDrive is string d ? Path.Combine(d, "Waqti") : null;

    public void SetFolder(string path)
    {
        _settings.SyncFolderPath = path;
        // A new folder: forget what the old one contained.
        _settings.SyncBaseTasks = new();
        _settings.SyncBaseSessions = new();
        _settings.SyncLastSync = null;
        _settings.Save();
        Status = null;
        Sync();
    }

    public void Unlink()
    {
        _settings.SyncFolderPath = null;
        _settings.SyncLastSync = null;
        _settings.Save();
        Status = null;
    }

    private static Dictionary<Guid, string> ToBase(Dictionary<string, string> d)
    {
        var r = new Dictionary<Guid, string>();
        foreach (var (k, v) in d) if (Guid.TryParse(k, out var g)) r[g] = v;
        return r;
    }

    private static Dictionary<string, string> FromBase(Dictionary<Guid, string> d) =>
        d.ToDictionary(p => p.Key.ToString("D").ToUpperInvariant(), p => p.Value);

    private static HashSet<Guid> Ids(IEnumerable<string> list) => list.Select(s => Guid.TryParse(s, out var g) ? g : Guid.Empty).Where(g => g != Guid.Empty).ToHashSet();

    private static DateTime FileDate(string path) { try { return File.GetLastWriteTime(path); } catch { return DateTime.MinValue; } }

    private static string? ReadText(string path)
    {
        if (!File.Exists(path)) return null;
        return File.ReadAllText(path, Encoding.UTF8);
    }

    private static void Write(string folder, string name, string text) => Paths.WriteAtomic(Path.Combine(folder, name), text);

    /// <summary>Reads the folder, merges, writes locally and (only if different) into the folder.</summary>
    public void Sync()
    {
        var folder = _settings.SyncFolderPath;
        if (string.IsNullOrEmpty(folder) || Busy) return;
        Busy = true;
        var problems = new List<string>();
        try
        {
            if (!Directory.Exists(folder)) { Status = L.T("المجلد غير موجود. اختره من جديد."); return; }

            // tasks.json
            var tPath = Path.Combine(folder, "tasks.json");
            var tText = ReadText(tPath);
            var local = _tasks.File_;
            if (tText == null)
            {
                Write(folder, "tasks.json", JsonSerializer.Serialize(local, AppleJson.Pretty));
                _settings.SyncBaseTasks = FromBase(SyncMerge.Base(local.Tasks, t => t.Id));
            }
            else
            {
                TaskStore.FileModel? remote = null;
                try { remote = JsonSerializer.Deserialize<TaskStore.FileModel>(tText, AppleJson.Options); } catch { }
                if (remote == null) problems.Add(L.T("الملف %@ في المجلد غير مقروء، فلم يُكتب فوقه.", "tasks.json"));
                else
                {
                    remote.Tasks ??= new(); remote.Projects ??= new(); remote.Views ??= new();
                    var merged = SyncMerge.MergeTasks(local, _settings.TasksLastLocalChange ?? FileDate(_tasks.FilePath), remote, FileDate(tPath),
                        ToBase(_settings.SyncBaseTasks), Ids(_settings.TasksDeletedIds));
                    var mergedJson = SyncMerge.Json(merged);
                    if (mergedJson != SyncMerge.Json(local)) { Applying = true; try { _tasks.Replace(merged); } finally { Applying = false; } }
                    if (mergedJson != SyncMerge.Json(remote)) Write(folder, "tasks.json", JsonSerializer.Serialize(merged, AppleJson.Pretty));
                    _settings.SyncBaseTasks = FromBase(SyncMerge.Base(merged.Tasks, t => t.Id));
                }
            }

            // sessions.json
            var sPath = Path.Combine(folder, "sessions.json");
            var sText = ReadText(sPath);
            var sessions = _focus.Sessions.ToList();
            if (sText == null)
            {
                Write(folder, "sessions.json", SyncMerge.Json(sessions));
                _settings.SyncBaseSessions = FromBase(SyncMerge.Base(sessions, s => s.Id));
            }
            else
            {
                List<FocusSession>? remote = null;
                try { remote = JsonSerializer.Deserialize<List<FocusSession>>(sText, AppleJson.Options); } catch { }
                if (remote == null) problems.Add(L.T("الملف %@ في المجلد غير مقروء، فلم يُكتب فوقه.", "sessions.json"));
                else
                {
                    var merged = SyncMerge.MergeSessions(sessions, _settings.SessionsLastLocalChange ?? FileDate(Path.Combine(_dataFolder, "sessions.json")),
                        remote, FileDate(sPath), ToBase(_settings.SyncBaseSessions), Ids(_settings.SessionsDeletedIds));
                    var mergedJson = SyncMerge.Json(merged);
                    if (mergedJson != SyncMerge.Json(sessions))
                    {
                        Applying = true;
                        try { _focus.Sessions.Clear(); _focus.Sessions.AddRange(merged); _focus.Save(); }
                        finally { Applying = false; }
                    }
                    if (mergedJson != SyncMerge.Json(remote)) Write(folder, "sessions.json", mergedJson);
                    _settings.SyncBaseSessions = FromBase(SyncMerge.Base(merged, s => s.Id));
                }
            }

            // summary.json, and copies of the prayer files (the iPhone does not write them back).
            var day = DateTime.Today;
            Write(folder, "summary.json", JsonSerializer.Serialize(SyncSummary.Make(_events(day, DateTime.Now), day, Environment.MachineName), AppleJson.Options));
            foreach (var name in new[] { "prayer-months.json", "prayer-log.json" })
            {
                var src = Path.Combine(_dataFolder, name);
                if (!File.Exists(src)) continue;
                var d = File.ReadAllText(src);
                var dest = Path.Combine(folder, name);
                if (File.Exists(dest) && File.ReadAllText(dest) == d) continue;
                Write(folder, name, d);
            }
            _settings.SyncLastSync = DateTime.Now;
            Status = problems.Count == 0 ? null : string.Join("\n", problems);
        }
        catch (Exception e)
        {
            Status = L.T("تعذّرت المزامنة: %@", e.Message);
        }
        finally
        {
            Busy = false;
            _settings.Save();
        }
    }
}
