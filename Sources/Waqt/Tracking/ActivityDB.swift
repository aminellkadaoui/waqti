import Foundation
import SQLite3

/// One stretch of time spent in the same app + window (+ page, for browsers).
struct ActivityEvent: Identifiable, Hashable {
    var id: Int64
    var start: Date
    var end: Date
    var bundleID: String
    var appName: String
    var title: String
    var url: String?

    var duration: TimeInterval { end.timeIntervalSince(start) }

    /// "youtube.com" from the page URL, without "www.".
    var domain: String? {
        guard let url, let host = URL(string: url)?.host() else { return nil }
        return host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
    }
}

/// Local SQLite file in ~/Library/Application Support/Waqt/activity.sqlite. Uses the system SQLite, no dependency.
final class ActivityDB {
    private var db: OpaquePointer?
    private let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

    init(url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        guard sqlite3_open(url.path, &db) == SQLITE_OK else { throw Self.error(db) }
        try exec("""
        PRAGMA journal_mode=WAL;
        CREATE TABLE IF NOT EXISTS events(
          id INTEGER PRIMARY KEY AUTOINCREMENT,
          start REAL NOT NULL, end REAL NOT NULL,
          bundle TEXT NOT NULL, app TEXT NOT NULL, title TEXT NOT NULL, url TEXT);
        CREATE INDEX IF NOT EXISTS events_start ON events(start);
        """)
    }

    deinit { sqlite3_close(db) }

    static var defaultURL: URL { PrayerStore.defaultFolder.appendingPathComponent("activity.sqlite") }

    private static func error(_ db: OpaquePointer?) -> NSError {
        NSError(domain: "Waqt.SQLite", code: 1, userInfo: [NSLocalizedDescriptionKey: String(cString: sqlite3_errmsg(db))])
    }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else { throw Self.error(db) }
    }

    private func prepare(_ sql: String) throws -> OpaquePointer? {
        var st: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &st, nil) == SQLITE_OK else { throw Self.error(db) }
        return st
    }

    @discardableResult
    func insert(_ e: ActivityEvent) throws -> Int64 {
        let st = try prepare("INSERT INTO events(start,end,bundle,app,title,url) VALUES(?,?,?,?,?,?)")
        defer { sqlite3_finalize(st) }
        sqlite3_bind_double(st, 1, e.start.timeIntervalSince1970)
        sqlite3_bind_double(st, 2, e.end.timeIntervalSince1970)
        sqlite3_bind_text(st, 3, e.bundleID, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(st, 4, e.appName, -1, SQLITE_TRANSIENT)
        sqlite3_bind_text(st, 5, e.title, -1, SQLITE_TRANSIENT)
        if let u = e.url { sqlite3_bind_text(st, 6, u, -1, SQLITE_TRANSIENT) } else { sqlite3_bind_null(st, 6) }
        guard sqlite3_step(st) == SQLITE_DONE else { throw Self.error(db) }
        return sqlite3_last_insert_rowid(db)
    }

    func extend(id: Int64, to end: Date) throws {
        let st = try prepare("UPDATE events SET end=? WHERE id=?")
        defer { sqlite3_finalize(st) }
        sqlite3_bind_double(st, 1, end.timeIntervalSince1970)
        sqlite3_bind_int64(st, 2, id)
        guard sqlite3_step(st) == SQLITE_DONE else { throw Self.error(db) }
    }

    /// Events overlapping [from, to), clipped to the range.
    func events(from: Date, to: Date) throws -> [ActivityEvent] {
        let st = try prepare("SELECT id,start,end,bundle,app,title,url FROM events WHERE end>? AND start<? ORDER BY start")
        defer { sqlite3_finalize(st) }
        sqlite3_bind_double(st, 1, from.timeIntervalSince1970)
        sqlite3_bind_double(st, 2, to.timeIntervalSince1970)
        var out: [ActivityEvent] = []
        while sqlite3_step(st) == SQLITE_ROW {
            func text(_ i: Int32) -> String { sqlite3_column_text(st, i).map { String(cString: $0) } ?? "" }
            let s = max(sqlite3_column_double(st, 1), from.timeIntervalSince1970)
            let e = min(sqlite3_column_double(st, 2), to.timeIntervalSince1970)
            out.append(ActivityEvent(id: sqlite3_column_int64(st, 0),
                                     start: Date(timeIntervalSince1970: s), end: Date(timeIntervalSince1970: e),
                                     bundleID: text(3), appName: text(4), title: text(5),
                                     url: sqlite3_column_type(st, 6) == SQLITE_NULL ? nil : text(6)))
        }
        return out
    }
}
