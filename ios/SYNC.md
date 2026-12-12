# Waqti sync folder (Mac ↔ iPhone)

Free, no server, no account. The Mac app writes its data into a folder the user picks in
**iCloud Drive**, and the iPhone app reads it from there (and writes tasks and sessions back).
iCloud Drive carries the files between devices. Neither app needs an iCloud entitlement or a paid
developer account: both use a folder the user picks (security-scoped bookmark).

This document is the contract the Mac side must implement. The iPhone side is in
`ios/Waqti/Sync/` (`MacSync.swift`, `SyncMerge.swift`).

## Folder layout

The user picks any folder; the suggested one is `iCloud Drive/Waqti/`
(on the Mac: `~/Library/Mobile Documents/com~apple~CloudDocs/Waqti/`).

```
Waqti/
├── summary.json         Mac → iPhone   today's tracked time (read only on the iPhone)
├── tasks.json           Mac ↔ iPhone   same format as ~/Library/Application Support/Waqt/tasks.json
├── sessions.json        Mac ↔ iPhone   same format as ~/Library/Application Support/Waqt/sessions.json
├── prayer-months.json   Mac → iPhone   same format as …/Waqt/prayer-months.json (optional)
└── prayer-log.json      Mac → iPhone   same format as …/Waqt/prayer-log.json (optional)
```

Missing files are fine: the iPhone skips them. If `tasks.json` or `sessions.json` is missing, the
iPhone writes its own copy there.

## Common rules

- UTF-8 JSON written with Swift's `JSONEncoder()` **default date strategy**: dates are numbers,
  seconds since 2001-01-01 00:00:00 UTC (`Date.timeIntervalSinceReferenceDate`). This is what the
  Mac already writes in Application Support, so the existing `Codable` types work unchanged.
- Write atomically (`.atomic`), ideally through `NSFileCoordinator(writingItemAt:options: .forReplacing)`.
- Read through `NSFileCoordinator` too (iCloud may still be downloading the file); call
  `FileManager.startDownloadingUbiquitousItem(at:)` first.
- Never delete the folder or files the other side wrote.

## summary.json (Mac writes, iPhone reads)

Rewrite it every few minutes while tracking (e.g. every 5 min and when the app quits).

```json
{
  "version": 1,
  "day": "2026-12-12",
  "generatedAt": 787228800.0,
  "device": "MacBook Pro",
  "total": 18420,
  "apps": [
    { "name": "Adobe Premiere Pro 2026", "bundleID": "com.adobe.PremierePro.26", "seconds": 9600 },
    { "name": "Safari", "bundleID": "com.apple.Safari", "seconds": 4200 }
  ],
  "sites": [
    { "domain": "youtube.com", "seconds": 2100 },
    { "domain": "notion.so", "seconds": 900 }
  ]
}
```

| field | meaning |
|---|---|
| `version` | `1` |
| `day` | the Mac's local day, `yyyy-MM-dd` (en_US_POSIX). The iPhone only shows the totals when this is today. |
| `generatedAt` | when the file was written (default `Date` encoding). |
| `device` | optional, `Host.current().localizedName`. |
| `total` | seconds tracked today = `ActivitySummary.total(events)` from start of day to now. |
| `apps` | `ActivitySummary.applications(events)` sorted by time, top 20: `name` = app name, `bundleID`, `seconds`. |
| `sites` | `ActivitySummary.websites(events)` top 20: `domain`, `seconds`. |

Suggested Mac code:

```swift
struct SyncSummary: Codable {
    struct App: Codable { var name: String; var bundleID: String; var seconds: Double }
    struct Site: Codable { var domain: String; var seconds: Double }
    var version = 1, day: String, generatedAt = Date(), device: String?
    var total: Double, apps: [App], sites: [Site]
}
let day = Calendar.current.startOfDay(for: .now)
let evs = (try? tracker.db?.events(from: day, to: .now)) ?? []
let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
let s = SyncSummary(day: f.string(from: day), device: Host.current().localizedName,
                    total: ActivitySummary.total(evs),
                    apps: ActivitySummary.applications(evs).prefix(20).map { .init(name: $0.title, bundleID: $0.bundleID ?? $0.id, seconds: $0.duration) },
                    sites: ActivitySummary.websites(evs).prefix(20).map { .init(domain: $0.title, seconds: $0.duration) })
try JSONEncoder().encode(s).write(to: folder.appendingPathComponent("summary.json"), options: .atomic)
```

## tasks.json and sessions.json (both sides read, merge and write)

Formats are exactly the Mac's:

- `tasks.json` = `TaskStore.File` → `{ "tasks": [TaskItem], "projects": [String], "views": [TaskViewConfig] }`
  (pretty-printed, like the Mac).
- `sessions.json` = `[FocusSession]`.

**One optional field is added to each item: `updatedAt`** (a `Date`, when the item last changed).
The Mac's current decoder ignores it, so nothing breaks. The Mac should add it to its models
(`var updatedAt: Date? = nil` in `TaskItem` and `FocusSession`), set it in `TaskStore.update`,
`TaskStore.add`, `FocusStore.finish/saveReview`, and keep it when re-saving; otherwise
the iPhone falls back to whole-file times for items the Mac changed.

Tasks also carry the optional sub-task fields `parentID` (UUID of the parent task) and `order`
(position among the parent's sub-tasks). They are part of the item, so the merge keeps them; a
`parentID` pointing to a missing task, or a loop made by edits on both sides, shows the task at the top level.

### Merge (the iPhone does this; the Mac should do the same)

Each side keeps a **base**: for every item id, a fingerprint of the item as it was in the folder
after the last successful sync (the iPhone uses SHA-256 of the item's JSON with sorted keys and
without `updatedAt`). Then, per item id:

| local | folder | result |
|---|---|---|
| present | present, same content | keep |
| changed since base | unchanged since base | **local** wins |
| unchanged since base | changed since base | **folder** wins |
| changed | changed (or no base) | newer wins: `updatedAt` if present, else the whole file's time (folder: file modification date; local: last local change) |
| present, new (not in base) | absent | keep (new here) |
| present, unchanged since base | absent | drop (deleted on the other side) |
| present, changed since base | absent | keep (an edit beats a delete) |
| absent | present, in base and unchanged | stay deleted (deleted here) |
| absent | present, deleted here explicitly (tombstone) | stay deleted |
| absent | present, new | add |

`projects` and `views` (in tasks.json) are taken from whichever side changed last (whole-file time),
and any project name present on either side is kept.

After merging: save locally, write the folder copy **only if it differs**, and store the new base.

A Mac that only overwrites `tasks.json`/`sessions.json` without reading them first would erase
changes made on the iPhone. **The Mac must read and merge before writing.**

Suggested moments on the Mac: when the app starts, every few minutes, and after a local change
(debounced ~10 s).

## prayer-months.json / prayer-log.json (optional, Mac → iPhone)

Copies of the Mac's files, same format (`[PrayerMonth]` and `[String: Bool]`).
- The iPhone offers «استورد مواقيت الصلاة من الماك», which adds the months (`PrayerStore.add`, the newest
  sheet wins day by day).
- The iPhone merges `prayer-log.json` marks it does not have yet (its own marks win). The keys are
  `PrayerStore.Occurrence.id` (`"<prayer>@<unix time>"`), identical on both devices.
- The iPhone does not write these two files back (its own prayer log stays local for now).

## Setting it up

1. Mac: choose the folder (e.g. Settings › «المزامنة مع الآيفون» › pick `iCloud Drive/Waqti`) and keep
   a security-scoped bookmark (`url.bookmarkData(options: .withSecurityScope)`, if the app is sandboxed).
2. iPhone: «من الماك» › «اختر مجلد وقتي في iCloud Drive» › pick the same folder.
3. The iPhone syncs when the app opens, when it goes to the background, on pull-to-refresh and
   with «زامن الآن».
