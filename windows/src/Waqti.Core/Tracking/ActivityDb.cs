using System;
using System.Collections.Generic;
using System.IO;
using Microsoft.Data.Sqlite;

namespace Waqti.Core.Tracking;

/// <summary>One stretch of time spent in the same app + window (+ page, for browsers).
/// On Windows, BundleId holds the program's file name in lower case ("chrome.exe").</summary>
public sealed record ActivityEvent
{
    public long Id { get; init; }
    public DateTime Start { get; init; }
    public DateTime End { get; init; }
    public string BundleId { get; init; } = "";
    public string AppName { get; init; } = "";
    public string Title { get; init; } = "";
    public string? Url { get; init; }

    public TimeSpan Duration => End - Start;
    public double Seconds => (End - Start).TotalSeconds;

    /// <summary>"youtube.com" from the page URL, without "www.".</summary>
    public string? Domain => DomainOf(Url);

    public static string? DomainOf(string? url)
    {
        if (string.IsNullOrEmpty(url)) return null;
        if (!Uri.TryCreate(url, UriKind.Absolute, out var u) || string.IsNullOrEmpty(u.Host)) return null;
        var h = u.Host.ToLowerInvariant();
        return h.StartsWith("www.") ? h[4..] : h;
    }
}

/// <summary>Local SQLite file activity.sqlite, with exactly the Mac app's schema
/// (times are seconds since 1970, as REAL).</summary>
public sealed class ActivityDb : IDisposable
{
    private readonly SqliteConnection _db;
    private readonly object _lock = new();

    public static string DefaultPath => Paths.File("activity.sqlite");

    public ActivityDb(string? path = null)
    {
        var p = path ?? DefaultPath;
        Directory.CreateDirectory(Path.GetDirectoryName(p)!);
        _db = new SqliteConnection(new SqliteConnectionStringBuilder { DataSource = p }.ToString());
        _db.Open();
        Exec(@"PRAGMA journal_mode=WAL;
CREATE TABLE IF NOT EXISTS events(
  id INTEGER PRIMARY KEY AUTOINCREMENT,
  start REAL NOT NULL, end REAL NOT NULL,
  bundle TEXT NOT NULL, app TEXT NOT NULL, title TEXT NOT NULL, url TEXT);
CREATE INDEX IF NOT EXISTS events_start ON events(start);");
    }

    public void Dispose() { lock (_lock) _db.Dispose(); }

    private void Exec(string sql)
    {
        using var c = _db.CreateCommand();
        c.CommandText = sql;
        c.ExecuteNonQuery();
    }

    public long Insert(ActivityEvent e)
    {
        lock (_lock)
        {
            using var c = _db.CreateCommand();
            c.CommandText = "INSERT INTO events(start,end,bundle,app,title,url) VALUES($s,$e,$b,$a,$t,$u); SELECT last_insert_rowid();";
            c.Parameters.AddWithValue("$s", AppleJson.ToUnix(e.Start));
            c.Parameters.AddWithValue("$e", AppleJson.ToUnix(e.End));
            c.Parameters.AddWithValue("$b", e.BundleId);
            c.Parameters.AddWithValue("$a", e.AppName);
            c.Parameters.AddWithValue("$t", e.Title);
            c.Parameters.AddWithValue("$u", (object?)e.Url ?? DBNull.Value);
            return Convert.ToInt64(c.ExecuteScalar());
        }
    }

    public void Extend(long id, DateTime end)
    {
        lock (_lock)
        {
            using var c = _db.CreateCommand();
            c.CommandText = "UPDATE events SET end=$e WHERE id=$i";
            c.Parameters.AddWithValue("$e", AppleJson.ToUnix(end));
            c.Parameters.AddWithValue("$i", id);
            c.ExecuteNonQuery();
        }
    }

    /// <summary>Events overlapping [from, to), clipped to the range.</summary>
    public List<ActivityEvent> Events(DateTime from, DateTime to)
    {
        double f = AppleJson.ToUnix(from), t = AppleJson.ToUnix(to);
        var list = new List<ActivityEvent>();
        lock (_lock)
        {
            using var c = _db.CreateCommand();
            c.CommandText = "SELECT id,start,end,bundle,app,title,url FROM events WHERE end>$f AND start<$t ORDER BY start";
            c.Parameters.AddWithValue("$f", f);
            c.Parameters.AddWithValue("$t", t);
            using var r = c.ExecuteReader();
            while (r.Read())
            {
                list.Add(new ActivityEvent
                {
                    Id = r.GetInt64(0),
                    Start = AppleJson.FromUnix(Math.Max(r.GetDouble(1), f)),
                    End = AppleJson.FromUnix(Math.Min(r.GetDouble(2), t)),
                    BundleId = r.IsDBNull(3) ? "" : r.GetString(3),
                    AppName = r.IsDBNull(4) ? "" : r.GetString(4),
                    Title = r.IsDBNull(5) ? "" : r.GetString(5),
                    Url = r.IsDBNull(6) ? null : r.GetString(6),
                });
            }
        }
        return list;
    }
}
