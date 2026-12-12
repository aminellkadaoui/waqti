# Architecture

Waqti is a local-only desktop app. This document describes the macOS app (the reference implementation). The Windows app (`windows/`, C# / Avalonia) and the iPhone companion (`ios/`) follow the same features and wording; see their own READMEs for their internals.

## Principles

- **Local only.** No server, no account, no telemetry, no AI inside the app. Network use is limited to prayer times (the yabiladi page the user chose, `api.aladhan.com`, `data.gov.sg`, `www.e-solat.gov.my`; see [prayer-sources.md](prayer-sources.md)) and favicons fetched from the sites themselves.
- **One binary, plain files.** A single Swift executable; data is JSON files plus one SQLite database in a folder the user can back up or delete.
- **Arabic first.** Arabic strings are the localization keys; layouts are right-to-left by default.
- **Apple frameworks only.** SwiftUI, AppKit, EventKit, Charts, system SQLite. No third-party packages.

## Process model

```
Waqt (user process)                        Waqt --blocker-daemon (root, launchd)
 ├─ SwiftUI window + menu bar extra          └─ every 2 s: read blocker-state.json
 ├─ ActivityTracker  (timer, 2 s)                 → write blocked sites between markers in /etc/hosts
 ├─ BlockEngine      (timer, 2 s)                 → keep timed entries in sticky.json
 ├─ FocusStore       (timer, 5 s)                 → turn off browsers' Secure DNS
 └─ prayer auto-refresh (every 3 h)
```

`Sources/Waqt/App/Entry.swift` decides the role from the arguments: `--blocker-daemon` runs the root service, `--blocker-clean` removes Waqt's lines from `/etc/hosts`, anything else starts `WaqtApp`. `Waqt --import file.csv` imports a prayer sheet at launch.

The daemon is installed by `BlockerService` (asks for the Mac password once through the system dialog) as `/Library/LaunchDaemons/app.waqt.blocker.plist`, with its binary copied to `/Library/Application Support/Waqt/waqt-blocker`. App blocking does not need it: `BlockEngine` terminates blocked apps from the user process.

## Modules (`Sources/Waqt/`)

| Folder | Responsibility | Main types |
|---|---|---|
| `App/` | Entry point, stores wiring, scenes | `Entry`, `WaqtApp` |
| `Tasks/` | Notion-style task database, views, CSV import | `TaskItem`, `TaskStatus`, `TaskViewConfig`, `TaskStore` |
| `Calendar/` | EventKit access; writes prayer events to the chosen calendar | `CalendarSync` |
| `Tracking/` | Activity sampling, storage, projects, stats, favicons | `ActivityTracker`, `ActivityDB`, `BrowserURL`, `FaviconCache` |
| `Focus/` | Focus sessions, on-task rules, site parts, work per calendar event, presets | `FocusSession`, `FocusRules`, `SiteFeatures`, `EventWork`, `WorkPreset` |
| `Blocking/` | Block lists, schedules, breaks, locks, enforcement, root service, freeze | `BlockList`, `BlockSchedule`, `BreakRule`, `BlockLock`, `BlockEngine`, `BlockerService`, `FreezeOverlay`, `WebRules`, `BlockListFile`, `ExtensionBridge` |
| `Prayer/` | Prayer months, sources (yabiladi, Aladhan, MUIS, CSV) and auto refresh, settings, prayer log | `PrayerStore`, `PrayerSource`, `PrayerFetch`, `PrayerAutoRefresh`, `PrayerFile`, `YabiladiImport`, `PrayerLogStore` |
| `Views/` | Screens; sidebar sections are defined in `MainView.swift` | `MainView`, `CalendarView`, `ActivitiesView`, `BlocksView`, `PrayerView`… |
| `Shared/` | Language and direction, notifications, typography, popups | `AppLanguage`, `Notifier` |

Stores are `@Observable` classes created in `WaqtApp` and passed through the SwiftUI environment. Each store loads its file on init and saves on change (`didSet`).

## How the features connect

- **Tracking → everything.** `ActivityTracker` samples every 2 s: frontmost app, window title (Accessibility), and for supported browsers (Safari, Chrome, Brave, Arc and other Chromium browsers) the current URL through AppleScript, if enabled. Identical consecutive samples are merged into one `events` row. No input for 5 minutes (configurable) counts as away; the “What did you do?” sheet lets the user label that time.
- **Focus.** `FocusRules.isOnTask` decides for each tracked event whether it is the session's work: a work app (and, if keywords are set, a keyword in the window title or URL) or a work site not in an excluded part (`SiteFeatures`, e.g. `instagram.com/reels`). The session report is computed from the tracked events; the user adds a rating, a distraction level and a note. `EventWork` attaches the same definition to a calendar event (one event or every event with the same title), which then behaves like a focus session.
- **Away time («ماذا فعلت أثناء غيابك؟»).** When the user comes back (idle past the away threshold, screen unlocked, or Mac/display awake again after an absence at least that long) and «اسألني عمّا فعلته عند عودتي» is on, `ActivityTracker.onCameBack` opens `AwayPanel`: a floating, non-activating window centred on the screen with the mouse (snapshot runs show the sheet in the main window instead; `--fake-away 45 [--fake-away-picks N]` fakes it). Several activities can be picked; `AwayPlan` splits the period evenly in the order picked and keeps rows contiguous and inside the period when edited. Each row is saved as one `waqt.manual` event: `app` = the activity, `title` = its note (row note · shared note, may be empty). Older entries have «أُضيف يدويًا» (or its en/fr/es translation) in `title`; `ActivityEvent.manualNote` reads those as no note. A prayer row inside that prayer's on-time window also marks it prayed in `PrayerLogStore` unless the user already marked it.
- **Wellbeing («العافية»).** `Tracking/Wellbeing.swift`, card `Views/WellbeingCard.swift` in Reports. Built only from tracker events and `waqt.manual` away entries (no HealthKit, nothing leaves the Mac). Away names are classified by `TimelineBand.awayKind` (prayer, food, sleep/nap, walk/sport, rest, other; Arabic words match anywhere, Latin words at a word start). A stretch at the computer ends at a real break: a logged away entry, or a gap of at least `5 min − away threshold` (the tracker records the idle tail before it notices you left; minimum 1 min). A day runs from «يبدأ يومي» to the same time next morning; late-night = computer time after the bedtime. Settings in `UserDefaults`: `wellbeing.bedtime` (minutes, default 23:00), `wellbeing.moveGoal` (30), `wellbeing.moveReminder` (off), `wellbeing.moveReminderMinutes` (90). The end-of-day report adds «حركة · أطول جلوس». Hidden snapshot flags: `--report-period day|week|…`, `--report-focus wellbeing`.
- **Blocking.** A block has sites, exceptions and apps; a schedule (`always`, `weekly` slots, or `calendar` = while an event is running in chosen calendars); a break rule (`none`, `pomodoro`, `allowance`); an optional prayer pause; and a lock (`none`, `timer`, `randomText`, `range`, `delay`, `restart`, and the newer `math`, `otherPassword`, `usbKey`, `qrCode`, `reason`, `prayer`: pure rules in `Blocking/UnlockChallenges.swift`, tested in `UnlockLockTests`, keys in [block-list-format.md](block-list-format.md)). The challenge locks are `LockCheck.needsChallenge` (locked until met, like `randomText`, so the daemon keeps Waqti open for them); a met challenge (typed text, math, the other person's password, a reason, the USB key plugged in, or the QR code posted by the paired iPhone through `POST /v1/unlock`) opens the block for 15 minutes (`BlockEngine.unlockedAt`, memory only). The prayer lock is `.free` once the prayer after `lockedAt` is marked prayed. The editor is one sheet with four steps (ماذا تحظر: sites and apps together · متى: always / weekly / calendar / «يبدأ بعد وقت معيّن» = `schedule.startAt` · الاستراحة · القفل: a card per lock), then a one-line summary (`BlockSummary`) and «حفظ»; the «القوالب» tab shows every list and the ready-made templates (`BlockTemplates`: السكربتات, المونتاج, البحث, الدراسة) as cards with «ابدأ 50 د» (quick focus with that list), «تعديل», «نسخة». `BlockEngine` computes the active blocks every 2 s, terminates blocked apps, and writes the blocked sites to `blocker-state.json` for the daemon. `FreezeOverlay` covers every screen with a countdown (manual freeze, scheduled freeze, or after each adhan if enabled).
- **Cold Turkey-like strictness** (`Blocking/BlockGuards.swift`, pure and tested in `BlockGuardsTests`). The Blocks screen shows a stats strip (blocked attempts today / last 7 days from `UserDefaults` `attempts-yyyy-MM-dd`, running, locked) and one card per block with a large switch and a live `BlockStatus` («مقفل حتى 18:00», «في استراحة 4 د», «يبدأ 21:00»). One step editor (see Blocking above): step 1 has the block list and exceptions side by side, ready lists, Instagram/YouTube chips, `blockAllWeb`, `keywords` and the apps; the weekly grid is 7×24 painted in 30-minute steps, stored as 15-minute `WeeklySlot`s. A locked block can only get stricter: `Tightening.loosenings` lists what a save would weaken and the save is refused. The random-text answer is a `TypeOnlyField` (no paste, drop or multi-character insertion, `UnlockTyping`). Locks and schedules use `ClockGuard` time: the wall clock is compared every tick with `CLOCK_MONOTONIC_RAW` (counts during sleep) and a jump over 90 s is kept as `skew` (UserDefaults `clockGuard`), cleared when nothing is locked; the restart lock compares `kern.bootsessionuuid` (`BlockLock.lockedBoot`). While a locked block is on or the Mac is frozen, ⌘Q / «إنهاء وقتي» is refused (`AppDelegate.applicationShouldTerminate`; log out, restart, shut down, updates and language relaunches still quit). A keyword also hides a non-browser window whose title contains it (Accessibility). The browser extension reports a blocked page with `GET /v1/blocked` (a count only).
- **Freeze («تجميد الجهاز», Frozen Turkey-like).** `FreezePlan` (`freeze.json`: `scheduleOn`, weekly `slots`, `allowedApps`) plus the manual `freezeUntil`; `BlockEngine.frozenUntil` is the running end. The cover offers the allowed apps: opening one steps the cover aside while it is in front; anything else brought forward is hidden and the cover returns.
- **Root service anti-tamper (daemon version 2, `daemon-version` file; an older install shows «تحديث الخدمة»).** `blocker-state.json` may carry `freezeUntil`, `keepAppUntil` (a lock's end, or a rolling 10-minute window for locks without an end) and `appPath`. The daemon keeps them in `/Library/Application Support/Waqt/guard.json` with its own `ClockGuard` (only ever extended from the app's file), relaunches Waqti in the console user's session (`launchctl asuser … open`) while one is in the future, expires sticky sites on real time, and `--blocker-clean` (uninstall) exits 3 while anything is locked. While anything is blocked it forces secure DNS off for Chrome, Brave, Edge, Vivaldi, Arc, Chromium (`DnsOverHttpsMode=off`) and Firefox (`DNSOverHTTPS {Enabled false, Locked true}`) in `/Library/Managed Preferences`, writes `/etc/hosts`, then flushes the DNS cache; the keys are removed when nothing is blocked.
- **Page rules and presets.** `BlockList.sites` holds blocked sites or pages, `exceptions` allowed pages, and the optional `allowFromOutside` (allowed only when opened from a link outside the site) and `hideRecommendations`. Pattern syntax and the most-specific-wins rule (tie → allow) live in `WebRules` and are mirrored by `browser-extension/rules.js`; both run `browser-extension/test/vectors.json`. Sites that have allow rules are left out of `/etc/hosts` so the extension can decide per page. The extension reads the active rules from `ExtensionBridge`, a read-only HTTP listener on `127.0.0.1:47615` (`GET /v1/rules`; requests with a non-extension `Origin` or another `Host` are refused). Any block list can be a session's «قائمة الحظر» (`FocusSession.presetID`, nil = all lists); the last list used for a title is kept in UserDefaults `presetForTitle` and reused for calendar-event sessions. `BlockListFile` reads/writes the `.json` list format (`docs/block-list-format.md`) and builds the AI prompt.
- **Prayer.** Months come automatically from the source the user set up (`PrayerSource`, saved as JSON in `UserDefaults` `prayerSource`; older installs with only `yabiladiLink` are read as a yabiladi source): Morocco = yabiladi city page (Ministry of Habous), Singapore = MUIS on data.gov.sg, Malaysia = JAKIM e-solat per prayer zone (`.jakim(zone)`), current + next month. Every other country has no official source the app can read: the setup shows a 3-step guide (Google search for the ministry's monthly table → copy a prompt for Claude/ChatGPT that outputs the app's CSV → upload or paste the file; `PrayerWizard`), and the source becomes `.manual`. An approximate Aladhan calculation (`.aladhan`, country's method) is an opt-in switch below the guide, and uploading an official file turns it off. The chosen country and city are kept in `UserDefaults` `prayerCountry` / `prayerCity` ([prayer-sources.md](prayer-sources.md)). `PrayerAutoRefresh` runs at launch and every 3 h (at most one fetch a day, `prayerLastFetch`). CSV files ([format](prayer-file-format.md)) remain as a manual fallback. All sources write the same `PrayerMonth` format. With no times for today, a red banner sits at the top of the main window and a popup opens at each launch; it also appears when the times end within 3 days and the refresh failed. `CalendarSync` writes one event per prayer, starting the preparation time (default 5 min) before the adhan; events are tagged with a `waqt://prayer/<day>/<prayer>` URL marker so they can be updated or removed. `BlockEngine` sends the “get ready” and adhan notifications. `Notifier` uses macOS notifications (`UNUserNotificationCenter`) when macOS allows them; otherwise, and always for the “get ready” notice, it shows Waqti's own stacked banners (`BannerCenter`/`BannerQueue`): the “get ready” notice stays until closed or until the adhan card (`PrayerNag`) replaces it, others stay 8 s (paused on hover), the same notice twice keeps one banner. Snapshot runs never notify. Logs: subsystem `app.waqt.mac`, category `notify`; `Waqt --test-notify` replays a sequence off screen and quits. Default sounds are Waqti's own (`Resources/Sounds/*.wav`, made by `scripts/sounds/make-sounds.py`). `PrayerLogStore` infers whether the user left the computer within the grace window after the adhan; the user can confirm or correct.

## Data files

All in `~/Library/Application Support/Waqt/` unless noted.

| File | Content | Format |
|---|---|---|
| `tasks.json` | Tasks and saved views. Sub-tasks: optional `parentID` (the parent task's id) and `order` (position among its siblings); older files without them still decode, and a missing parent or a loop makes the task top-level | JSON (`Codable`) |
| `blocks.json` | Block lists with schedule, break rule, lock | JSON |
| `unlock-reasons.json` | Reasons typed to open a «اكتب لماذا تريد فتحه» lock (`[{id, date, block, text}]`, «أسبابك السابقة») | JSON |
| `freeze.json` | «تجميد الجهاز» schedule and allowed apps (`FreezePlan`) | JSON |
| `blocker-state.json` | Sites the daemon must block now (`updated`, `entries[{site, until}]`). The Windows app adds optional keys the Mac ignores: `entries[].untilReboot` / `entries[].locked`, `apps[{exe, until, untilReboot, locked}]`, `internet{allow, until, untilReboot, locked}`, `freeze{until, title, allowed}` (see `windows/src/Waqti.Core/Blocking/Enforcement.cs`) | JSON, dates as seconds since 1970 |
| `sessions.json` | Focus sessions with their reviews; optional `pauses` (`[{start, end?, prayerID?}]`): prayer pauses, excluded from focus/distraction/away (`FocusSession.activeEvents`/`activeTime`, `PrayerPause` in `Focus/FocusModels.swift`). Older files without it still decode | JSON |
| `event-work.json` | Work definitions per calendar event or title | JSON |
| `activity-labels.json` | Labels set by hand while reviewing a period: `[{id, start, end, target (bundle ID, domain or null = everything), label: distraction/work, createdAt, note?}]`. `ActivityLabels.lookup` (event midpoint inside the range, target matches, newest wins) comes first in `FocusRules.isOnTask`, the Activities screen and the reports. Unknown or damaged entries are skipped one by one | JSON |
| `work-presets.json` | Saved “what counts as work” sets | JSON |
| `prayer-months.json` | Imported prayer days per city | JSON |
| `prayer-settings.json` | Per-prayer options (duration, calendar alert, show as busy) | JSON |
| `prayer-log.json` | Manual prayed / missed corrections, keyed by occurrence id | JSON |
| `prayer-late.json` | Occurrence ids the user marked «prayed late» (each is also `true` in `prayer-log.json`, which keeps its id → Bool format for the iPhone and Windows apps). Missing file = no late marks | JSON array of strings |
| `activity.sqlite` | Table `events(id, start, end, bundle, app, title, url)`, times as Unix seconds, WAL mode | SQLite |
| `favicons/<domain>.png` | Cached site icons | PNG |
| `/Library/Application Support/Waqt/sticky.json` | Timed blocks kept by the root daemon so they survive the app quitting | JSON |
| `/Library/Application Support/Waqt/guard.json` | Daemon's clock check, freeze end and keep-Waqti-open end | JSON |

Small preferences (language, idle threshold, preparation minutes, prayer source and yabiladi link, grace minutes…) are in `UserDefaults`.

**Compatibility rule:** new fields must be optional or have defaults so older files decode. Renaming or removing a field needs a migration.

**iPhone sync** (`Shared/SyncFolder.swift`, contract in `ios/SYNC.md`): the user picks a folder (suggested `iCloud Drive/Waqti`, path in `UserDefaults` `sync.folderPath`). On launch, every 2 minutes, 10 s after a local change and on quit, the Mac reads the folder's `tasks.json` / `sessions.json`, does a three-way merge with its own data (base fingerprints in `UserDefaults` `sync.baseTasks` / `sync.baseSessions`, deletions in `tasksDeletedIDs` / `sessionsDeletedIDs`), saves locally and writes the folder copy only if it differs. It also writes `summary.json` and copies `prayer-months.json` / `prayer-log.json`. `TaskItem` and `FocusSession` have an optional `updatedAt`. Files still in iCloud (placeholders) are downloaded first, never overwritten unread.

**Wi-Fi sync** (`Shared/LANSyncServer.swift`, `Shared/LANSyncWire.swift`, contract in `ios/SYNC.md` › Wi-Fi sync): an `NWListener` on all interfaces (port 52741 or any free port, Bonjour `_waqti._tcp`, TXT `id`) runs while «المزامنة عبر شبكة Wi-Fi» is on (`UserDefaults` `lan.enabled`, default on) and an iPhone is paired or being paired; never in snapshot runs. Pairing = 6-digit code + QR (Curve25519 key agreement salted with the code); each iPhone's secret is in the Keychain (`app.waqt.lan-sync`), the list in `lan.devices`, this Mac's id in `lan.macID`. Every request is HMAC-SHA256 signed (2-minute window, replays refused) and its body ChaChaPoly-encrypted. `PUT /v1/tasks|sessions` merges with `SyncMerge` against a per-iPhone base (`lan.base.<device>.<kind>`); `PUT /v1/prayer-log` adds the iPhone's marks the Mac lacks (`PrayerLogStore.addMissing`). `POST /v1/unlock` takes the token of a scanned «رمز QR» lock and opens that block (`BlockEngine.unlockWithQR`). Works over Tailscale too (the QR carries the 100.x address). Local network only: no internet, no server.

**Updates** (`Shared/Updater.swift`): 30 s after launch and every 12 h (`UserDefaults` `updates.autoCheck`, default on) the app GETs GitHub's `releases?per_page=10` (User-Agent `Waqti-Updater`, nothing else sent), takes the newest published release with a Mac zip and compares its tag with `CFBundleShortVersionString` (from `VERSION`). Release bodies are parsed by `ReleaseNotes` into جديد / إصلاحات / تحسينات / تغييرات (+ ملاحظات), in the interface language (Arabic part before `---`, English after); the popup shows a count summary and the notes of every release newer than the running one, grouped by version. On the first launch of a new version (`UserDefaults` `updates.lastSeenVersion`; missing + already onboarded counts as an update) the same list request gives «ما الجديد في وقتي X.Y.Z», shown once; offline it retries at the next launch, and with automatic checks off nothing is fetched. Settings › التحديثات has a «ما الجديد» button. A newer, non-skipped release (`updates.skippedVersion`) shows a non-blocking popup and a blue banner (sidebar, menu-bar card). «تحديث الآن» downloads `Waqti-macOS.zip` to a temp folder, unzips it with `ditto -x -k`, checks the bundle id `app.waqt.mac` and the version, then swaps the bundle in place with `FileManager.replaceItemAt` (only in `/Applications` or `~/Applications` when writable) and relaunches through a detached `/bin/sh` that waits for the old process. Otherwise the new copy goes to `~/Downloads/Waqti X.Y.Z/` and is shown in Finder. The zip keeps the ad-hoc signature with the fixed designated requirement, so permissions survive.

## Localization

- Keys are the Arabic source strings, generated by SwiftUI literals and `String(localized:)`.
- `scripts/localization/translations.py` holds every row `(ar, en, fr, es)`; `generate.py` writes `Resources/Localization/<lang>.lproj/Localizable.strings`; `check.py` compares against the keys of the last debug `swift build` and lists missing ones in `untranslated-keys.txt`.
- `AppLanguage` stores the user's choice in the app's `AppleLanguages` and relaunches; layout direction follows the active language.
- Translations resolve only from the `.app` bundle (`scripts/build-app.sh` copies the `.lproj` folders).

## Build and signing

`scripts/build-app.sh [release|debug]` runs `swift build`, assembles `build/Waqti.app` (binary, `Info.plist`, icons, localizations) and signs it ad hoc with a fixed designated requirement (`identifier "app.waqt.mac"`), so macOS keeps Calendar, Accessibility and Automation permissions across rebuilds. The app is not notarized.

## Permissions (macOS)

| Permission | Why |
|---|---|
| Calendars (full access) | Read events for the calendar view, calendar-driven blocking and event work; write prayer events and user edits |
| Accessibility | Read window titles of the frontmost app |
| Automation (per browser) | Read the current tab's URL for site tracking and focus rules |
| Notifications | Prayer, blocking and focus alerts |
| Administrator password (once) | Install the website-blocking daemon |

## Tests

`Tests/WaqtTests/`: `BlockingTests`, `FocusTests`, `PrayerFileTests`, `StatsTests`, `UnlockLockTests`. Run with `swift test`. Logic that decides something (schedules, locks, on-task rules, parsing) should be pure and covered by tests.
