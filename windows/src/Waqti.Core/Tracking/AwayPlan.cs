using System;
using System.Collections.Generic;
using System.Linq;

namespace Waqti.Core.Tracking;

/// <summary>What a hand-added away entry was, from its name (the Mac's TimelineBand.Kind).</summary>
public enum AwayKind { Prayer, Movement, Rest, Sleep, Food, OtherAway, Distraction }

public static class AwayKinds
{
    /// <summary>Arabic words match anywhere (they take prefixes: ال، و، بـ); Latin words match the start of a word,
    /// so «brunch» is not a run and «snap» is not a nap.</summary>
    public static AwayKind Of(string name)
    {
        var t = name.ToLowerInvariant();
        var words = new List<string>();
        var cur = new System.Text.StringBuilder();
        foreach (var ch in t) { if (char.IsLetter(ch)) cur.Append(ch); else if (cur.Length > 0) { words.Add(cur.ToString()); cur.Clear(); } }
        if (cur.Length > 0) words.Add(cur.ToString());
        bool Has(string[] arabic, string[] latin) =>
            arabic.Any(a => t.Contains(a, StringComparison.Ordinal)) || latin.Any(k => words.Any(w => w.StartsWith(k, StringComparison.Ordinal)));
        if (Has(new[] { "صلا", "وضوء" }, new[] { "pray", "salat", "rezar", "prière", "priere", "oración", "oracion" })) return AwayKind.Prayer;
        if (Has(new[] { "طعام", "أكل", "اكل", "غداء", "عشاء", "فطور", "سحور", "إفطار" },
                new[] { "food", "lunch", "dinner", "breakfast", "brunch", "meal", "eat", "restaurant", "repas", "déjeuner", "dîner", "manger", "comida", "almuerzo", "cena", "desayuno", "comer" })) return AwayKind.Food;
        if (Has(new[] { "نوم", "قيلول", "نمت", "غفوة" }, new[] { "sleep", "nap", "sieste", "dormir", "sommeil", "siesta", "sueño" })) return AwayKind.Sleep;
        if (Has(new[] { "مشي", "تمشى", "رياض", "جري", "ركض", "تمرين", "نادي", "جيم", "سباح", "دراج", "يوغا" },
                new[] { "walk", "sport", "gym", "run", "jog", "exercise", "workout", "swim", "bike", "cycling", "yoga", "hike",
                        "marche", "promenade", "courir", "footing", "entraînement", "natation", "vélo",
                        "caminar", "caminata", "paseo", "correr", "deporte", "ejercicio", "gimnasio", "natación", "bici" })) return AwayKind.Movement;
        if (Has(new[] { "استراح", "راحة" }, new[] { "rest", "break", "pause", "descanso", "repos" })) return AwayKind.Rest;
        return AwayKind.OtherAway;
    }

    public static string Title(AwayKind k) => k switch
    {
        AwayKind.Prayer => L.T("صلاة"), AwayKind.Movement => L.T("مشي/رياضة"), AwayKind.Rest => L.T("راحة"), AwayKind.Sleep => L.T("نوم/قيلولة"),
        AwayKind.Food => L.T("طعام"), AwayKind.OtherAway => L.T("نشاط بعيدًا عن الجهاز"), _ => L.T("تشتت"),
    };

    /// <summary>macOS system colours (dark) for each kind: orange, green, teal, indigo, yellow, purple, red.</summary>
    public static string Hex(AwayKind k) => k switch
    {
        AwayKind.Prayer => "#FF9F0A", AwayKind.Movement => "#30D158", AwayKind.Rest => "#40C8E0", AwayKind.Sleep => "#5E5CE6",
        AwayKind.Food => "#FFD60A", AwayKind.OtherAway => "#BF5AF2", _ => "#FF453A",
    };
}

public sealed record AwayPeriodSpan(DateTime Start, DateTime End);

/// <summary>«ماذا فعلت أثناء غيابك؟» with several activities: the away period split into contiguous rows (prayer, then
/// rest, then food…), each with its own start and end inside the period. Port of AwayPlan.swift.</summary>
public sealed class AwayPlan
{
    public sealed class Item
    {
        public Guid Id { get; } = Guid.NewGuid();
        public string Name { get; init; } = "";
        public DateTime Start { get; set; }
        public DateTime End { get; set; }
        public string Note { get; set; } = "";
        /// <summary>The prayer occurrence this row is for, if any.</summary>
        public string? PrayerId { get; init; }
        public double Seconds => (End - Start).TotalSeconds;
    }

    public sealed record Entry(string Name, DateTime Start, DateTime End, string Note);

    public DateTime PeriodStart { get; }
    public DateTime PeriodEnd { get; }
    public List<Item> Items { get; } = new();
    /// <summary>Shortest a row can get when its edges are moved.</summary>
    public static readonly TimeSpan MinLength = TimeSpan.FromSeconds(60);

    public AwayPlan(DateTime start, DateTime end) { PeriodStart = start; PeriodEnd = end; }

    public bool Contains(string name) => Items.Any(i => i.Name == name);

    /// <summary>Adds an activity at the end and splits the whole period evenly again, in the order selected.</summary>
    public void Add(string name, string? prayerId = null)
    {
        if (Contains(name)) return;
        Items.Add(new Item { Name = name, Start = PeriodStart, End = PeriodEnd, PrayerId = prayerId });
        SplitEvenly();
    }

    public void Remove(string name)
    {
        Items.RemoveAll(i => i.Name == name);
        SplitEvenly();
    }

    public void Toggle(string name, string? prayerId = null)
    {
        if (Contains(name)) Remove(name); else Add(name, prayerId);
    }

    /// <summary>Equal parts of the period, boundaries on whole minutes (the last row ends at the period's end).</summary>
    public void SplitEvenly()
    {
        if (Items.Count == 0) return;
        double total = (PeriodEnd - PeriodStart).TotalSeconds;
        int n = Items.Count;
        for (int i = 0; i < n; i++)
        {
            Items[i].Start = i == 0 ? PeriodStart : Items[i - 1].End;
            Items[i].End = i == n - 1 ? PeriodEnd : PeriodStart.AddSeconds(Math.Round(total * (i + 1) / n / 60, MidpointRounding.AwayFromZero) * 60);
        }
    }

    private static DateTime Clamp(DateTime d, DateTime lo, DateTime hi) => d < lo ? lo : d > hi ? hi : d;

    /// <summary>Moves the start of row `i`. Row 0's start stays inside the period; other rows share the edge with the row before.</summary>
    public void SetStart(int i, DateTime date)
    {
        if (i < 0 || i >= Items.Count) return;
        var lo = i == 0 ? PeriodStart : Items[i - 1].Start + MinLength;
        var hi = Items[i].End - MinLength;
        if (lo > hi) return;
        var d = Clamp(date, lo, hi);
        Items[i].Start = d;
        if (i > 0) Items[i - 1].End = d;
    }

    /// <summary>Moves the end of row `i`. The last row's end stays inside the period; other rows share the edge with the row after.</summary>
    public void SetEnd(int i, DateTime date)
    {
        if (i < 0 || i >= Items.Count) return;
        var lo = Items[i].Start + MinLength;
        var hi = i == Items.Count - 1 ? PeriodEnd : Items[i + 1].End - MinLength;
        if (lo > hi) return;
        var d = Clamp(date, lo, hi);
        Items[i].End = d;
        if (i < Items.Count - 1) Items[i + 1].Start = d;
    }

    /// <summary>±5 min on a row: moves its end (taking from or giving to the next row); the last row moves its start instead.</summary>
    public void Adjust(int i, double seconds)
    {
        if (i < 0 || i >= Items.Count) return;
        if (i < Items.Count - 1) SetEnd(i, Items[i].End.AddSeconds(seconds));
        else SetStart(i, Items[i].Start.AddSeconds(-seconds));
    }

    /// <summary>The entries «إضافة» saves: one per row, each with its own note and the shared note. Nothing selected:
    /// one entry for the whole period.</summary>
    public List<Entry> Entries(string sharedNote, string fallbackName)
    {
        var shared = sharedNote.Trim();
        string Note(string own) => string.Join(" · ", new[] { own.Trim(), shared }.Where(s => s.Length > 0));
        if (Items.Count == 0) return new() { new Entry(fallbackName, PeriodStart, PeriodEnd, shared) };
        return Items.Where(i => i.End > i.Start).Select(i => new Entry(i.Name, i.Start, i.End, Note(i.Note))).ToList();
    }
}
