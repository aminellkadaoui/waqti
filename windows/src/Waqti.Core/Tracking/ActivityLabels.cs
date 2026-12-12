using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Text.Json;
using System.Text.Json.Nodes;
using System.Text.Json.Serialization;

namespace Waqti.Core.Tracking;

public enum LabelKind { Distraction, Work }

/// <summary>A label the person puts on a stretch of time while reviewing it: «this site between 11:00 and 12:00 was a
/// distraction» (or work). It applies to that time only. `Target` is a program id or a site domain; null = everything
/// used in that time. Same layout as the Mac's activity-labels.json.</summary>
public sealed class ActivityLabel
{
    public Guid Id { get; set; } = Guid.NewGuid();
    public DateTime Start { get; set; }
    public DateTime End { get; set; }
    public string? Target { get; set; }
    public LabelKind Label { get; set; }
    public DateTime CreatedAt { get; set; } = DateTime.Now;
    public string? Note { get; set; }

    /// <summary>Does this label speak about this piece of activity's program or site?</summary>
    public bool Matches(ActivityEvent e)
    {
        if (string.IsNullOrEmpty(Target)) return true;
        if (string.Equals(e.BundleId, Target, StringComparison.OrdinalIgnoreCase)) return true;
        return e.Domain is string d && (d == Target || d.EndsWith("." + Target, StringComparison.Ordinal));
    }

    public ActivityLabel Copy() => (ActivityLabel)MemberwiseClone();
}

/// <summary>A piece of time to label: one program or site (or everything, Target null) between two times. Exact spans
/// come from blocks the person selected: clearing them removes any label over that time.</summary>
public sealed record LabelSpan(string? Target, DateTime Start, DateTime End, bool Exact = false)
{
    /// <summary>Selected timeline blocks → one span per program/site, neighbouring pieces merged.</summary>
    public static List<LabelSpan> From(IEnumerable<ActivityEvent> events)
    {
        var real = events.Where(e => e.BundleId != ActivityLabels.ManualBundle && e.End > e.Start);
        var outList = new List<LabelSpan>();
        foreach (var g in real.GroupBy(e => e.Domain ?? e.BundleId))
        {
            LabelSpan? cur = null;
            foreach (var e in g.OrderBy(e => e.Start))
            {
                if (cur != null && (e.Start - cur.End).TotalSeconds <= 5) cur = cur with { End = e.End > cur.End ? e.End : cur.End };
                else { if (cur != null) outList.Add(cur); cur = new LabelSpan(g.Key, e.Start, e.End, true); }
            }
            if (cur != null) outList.Add(cur);
        }
        return outList.OrderBy(s => s.Start).ToList();
    }
}

/// <summary>Labels set by hand while reviewing a period (activity-labels.json). They come first everywhere distraction
/// is decided: FocusRules.IsOnTask, the Activities screen and the reports.</summary>
public sealed class ActivityLabels
{
    public const string ManualBundle = "waqt.manual";

    private static ActivityLabels? _shared;
    /// <summary>The app's labels. Unit tests never read the person's real file.</summary>
    public static ActivityLabels Shared
    {
        get => _shared ??= InTests ? new ActivityLabels((string?)null) : new ActivityLabels(Path.Combine(Paths.Folder, "activity-labels.json"));
        set => _shared = value;
    }

    private static bool InTests => AppDomain.CurrentDomain.GetAssemblies().Any(a => a.GetName().Name?.StartsWith("xunit", StringComparison.OrdinalIgnoreCase) == true);

    public List<ActivityLabel> Entries { get; private set; } = new();
    /// <summary>Bumped on every change, so screens can recompute their numbers.</summary>
    public int Revision { get; private set; }
    public event Action? Changed;
    private readonly string? _path;

    /// <summary>`path` null = in memory only (tests).</summary>
    public ActivityLabels(string? path)
    {
        _path = path;
        try { if (path != null && File.Exists(path)) Entries = Decode(File.ReadAllText(path)); } catch { }
    }

    /// <summary>Reads the file entry by entry: one damaged or unknown entry does not lose the others.</summary>
    public static List<ActivityLabel> Decode(string json)
    {
        var list = new List<ActivityLabel>();
        JsonArray? arr;
        try { arr = JsonNode.Parse(json) as JsonArray; } catch { return list; }
        if (arr == null) return list;
        foreach (var n in arr)
        {
            try
            {
                if (n is not JsonObject o || o["start"] == null || o["end"] == null || o["label"] == null) continue;
                var l = n.Deserialize<ActivityLabel>(AppleJson.Options);
                if (l == null) continue;
                if (o["createdAt"] == null) l.CreatedAt = l.Start;
                if (o["id"] == null) l.Id = Guid.NewGuid();
                list.Add(l);
            }
            catch { }
        }
        return list;
    }

    private void Save()
    {
        Revision++;
        if (_path != null)
            try { Paths.WriteAtomic(_path, JsonSerializer.Serialize(Entries, AppleJson.Pretty)); } catch { }
        Changed?.Invoke();
    }

    // MARK: Lookup (the one place every screen asks)

    /// <summary>The label for this piece of activity: entries whose time holds the event's midpoint and whose target
    /// matches its program or site; the newest wins. Time added by hand while away is never labelled.</summary>
    public static ActivityLabel? Lookup(ActivityEvent e, IReadOnlyList<ActivityLabel> entries)
    {
        if (e.BundleId == ManualBundle || entries.Count == 0) return null;
        var mid = e.Start.AddSeconds((e.End - e.Start).TotalSeconds / 2);
        ActivityLabel? best = null;
        foreach (var l in entries)
            if (mid >= l.Start && mid < l.End && l.Matches(e) && (best == null || l.CreatedAt >= best.CreatedAt)) best = l;
        return best;
    }

    public ActivityLabel? Entry(ActivityEvent e) => Lookup(e, Entries);
    public LabelKind? Label(ActivityEvent e) => Entry(e)?.Label;

    /// <summary>The day's labels, oldest first.</summary>
    public List<ActivityLabel> EntriesBetween(DateTime from, DateTime to) =>
        Entries.Where(l => l.End > from && l.Start < to).OrderBy(l => l.Start).ToList();

    // MARK: Changes

    /// <summary>Labels each span; older labels of the same target that lie fully inside it are replaced.</summary>
    public void Set(LabelKind kind, IEnumerable<LabelSpan> spans, string? note = null, DateTime? now = null)
    {
        var list = spans.ToList();
        if (list.Count == 0) return;
        var n = note?.Trim();
        foreach (var s in list.Where(s => s.End > s.Start))
        {
            Entries.RemoveAll(l => l.Target == s.Target && l.Start >= s.Start && l.End <= s.End);
            Entries.Add(new ActivityLabel
            {
                Start = s.Start, End = s.End, Target = s.Target, Label = kind, CreatedAt = now ?? DateTime.Now,
                Note = string.IsNullOrEmpty(n) ? null : n,
            });
        }
        Save();
    }

    /// <summary>Removes labels over these spans. Longer labels are cut, so the time outside keeps its label. An exact
    /// span clears every label there; otherwise only labels of the same target.</summary>
    public void Clear(IEnumerable<LabelSpan> spans)
    {
        bool changed = false;
        foreach (var s in spans.Where(s => s.End > s.Start))
        {
            var outList = new List<ActivityLabel>();
            foreach (var l in Entries)
            {
                if (!(l.End > s.Start && l.Start < s.End && (s.Exact || l.Target == s.Target))) { outList.Add(l); continue; }
                changed = true;
                if (l.Start < s.Start) { var a = l.Copy(); a.Id = Guid.NewGuid(); a.End = s.Start; outList.Add(a); }
                if (l.End > s.End) { var b = l.Copy(); b.Id = Guid.NewGuid(); b.Start = s.End; outList.Add(b); }
            }
            Entries = outList;
        }
        if (changed) Save();
    }

    /// <summary>Writes a note on the labels over these spans; spans with no label yet get `kind`.</summary>
    public void SetNote(string note, IEnumerable<LabelSpan> spans, LabelKind kind)
    {
        var n = note.Trim();
        var missing = new List<LabelSpan>();
        foreach (var s in spans)
        {
            var hits = Entries.Where(l => l.End > s.Start && l.Start < s.End && (s.Exact || l.Target == s.Target)).ToList();
            if (hits.Count == 0) missing.Add(s);
            foreach (var l in hits) { l.Note = n.Length == 0 ? null : n; l.Label = kind; }
        }
        if (missing.Count == 0) Save(); else Set(kind, missing, n);
    }

    public void Remove(Guid id)
    {
        Entries.RemoveAll(l => l.Id == id);
        Save();
    }

    /// <summary>The label shared by all these spans' time, if they all have the same one.</summary>
    public LabelKind? Current(IEnumerable<LabelSpan> spans)
    {
        var all = spans.Select(s =>
        {
            var mid = s.Start.AddSeconds((s.End - s.Start).TotalSeconds / 2);
            return Entries.Where(l => mid >= l.Start && mid < l.End && (s.Target == null ? l.Target == null : (l.Target == null || l.Target == s.Target)))
                .OrderByDescending(l => l.CreatedAt).Select(l => (LabelKind?)l.Label).FirstOrDefault();
        }).ToList();
        if (all.Count == 0 || all[0] is not LabelKind first || all.Any(x => x != first)) return null;
        return first;
    }

    /// <summary>The note of a label over these spans, if any.</summary>
    public string? NoteFor(IEnumerable<LabelSpan> spans) =>
        spans.Select(s => Entries.FirstOrDefault(l => l.End > s.Start && l.Start < s.End && l.Target == s.Target)?.Note).FirstOrDefault(n => n != null);
}

public static class ManualEntries
{
    /// <summary>What older versions wrote as the title of every hand-added entry (in the language of the time).</summary>
    public static readonly HashSet<string> LegacyTitles = new() { "أُضيف يدويًا", "Added manually", "Ajouté manuellement", "Añadido manualmente" };

    /// <summary>The note of a hand-added away entry (stored in Title); null when there is none.</summary>
    public static string? ManualNote(this ActivityEvent e)
    {
        if (e.BundleId != ActivityLabels.ManualBundle) return null;
        var t = e.Title.Trim();
        return t.Length == 0 || LegacyTitles.Contains(t) ? null : t;
    }
}
