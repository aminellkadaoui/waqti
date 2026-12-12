# Waqti for Windows · وقتي لويندوز

The Windows version of Waqti: the same screens, wording and behaviour as the Mac app (sidebar on the right in
Arabic), built with **C# / .NET 8 / Avalonia UI 11**. Free and open source (MIT), no server, no account.

## Build and run

You need the [.NET 8 SDK](https://dotnet.microsoft.com/download/dotnet/8.0) (`dotnet --version` → 8.0.x).

**On Windows**

```powershell
cd windows
dotnet test tests/Waqti.Tests/Waqti.Tests.csproj
dotnet run --project src/Waqti.App -f net8.0-windows
# one self-contained Waqti.exe, like the CI artifact:
dotnet publish src/Waqti.App -c Release -f net8.0-windows -r win-x64 --self-contained `
  -p:PublishSingleFile=true -p:IncludeNativeLibrariesForSelfExtract=true -p:EnableCompressionInSingleFile=true -o publish
```

**Preview the interface on macOS** (same UI; tracking, blocking and browser addresses are Windows-only)

```bash
cd windows
dotnet run --project src/Waqti.App        # only net8.0 is built on a Mac
```

Screenshots without a window (no Dock icon, nothing on screen, then it quits):
`dotnet run --project src/Waqti.App -- --snapshot out.png --section prayer --theme light` (sections: tasks, activities,
sessions, stats, reports, blocks, schedule, prayer, settings; `--lang en`, `--tab 0…4` / `--page 1` for the Blocks
editor tabs / freeze page, `--fake-update 9.9.9 [--update-popup]`), or every section in one run:
`--snapshot-all <folder> --prefix win --theme dark`. Compare with the Mac app's own `--snapshot`.

The preview keeps its data in `~/Library/Application Support/Waqt-Windows-Preview`, never in the Mac app's folder.
Set `WAQTI_DATA=/some/folder` to use another folder.

**CI**: `.github/workflows/windows.yml` (windows-latest) checks the strings, restores, builds, runs the unit tests,
publishes `Waqti.exe` and uploads **Waqti-Windows-x64.zip**; on a `v*` tag it is attached to the GitHub Release.
`.github/workflows/macos.yml` does the same for the Mac app (**Waqti-macOS.zip**).

The exe is not code-signed: Windows SmartScreen shows “Windows protected your PC” the first time → *More info* →
*Run anyway*.

## Architecture

```
windows/
  src/Waqti.Core/     net8.0 — no UI, no Windows API: models, file formats, parsers, rules (unit-tested anywhere)
    Prayer/           CSV sheet (docs/prayer-file-format.md), yabiladi.com import, store, prayer log
    Tracking/         activity.sqlite (same schema as the Mac ActivityDB), summaries, stats, reports (CSV/HTML)
    Blocking/         block lists, schedules, breaks, locks, hosts-file section, blocker-state.json
    Tasks/            tasks.json (Notion-like database), Notion CSV import
    Focus/            focus sessions, focus report
    Calendar/         iCal (ICS) feeds through Ical.Net, projects from calendars
    L.cs, Strings/    interface strings (JSON generated from the Mac app's Localizable.strings)
    Json.cs           JSON exactly as Swift's JSONEncoder writes it
  src/Waqti.App/      Avalonia app. net8.0-windows (real app) + net8.0 (UI preview on any OS)
    Platform/         Win32 foreground window + idle, UI Automation browser address, program icons and favicons,
                      blocker service (scheduled task) + daemon, toasts, freeze overlay
    Views/            one file per screen, built in C# (no XAML), RTL-aware
    Ui.cs             macOS-dark colours and the small building blocks (cards, pills, segmented pickers…)
  tests/Waqti.Tests/  xUnit: prayer CSV, yabiladi page (saved fixture), ICS, hosts rendering, site matching,
                      locks, schedules, JSON layouts, SQLite schema, focus report, string formatting
  tools/              strings_to_json.py (+ windows_strings.py for Windows-only strings)
```

**Data folder**: `%APPDATA%\Waqt` with the Mac app's file names: `tasks.json`, `blocks.json`, `sessions.json`,
`prayer-months.json`, `prayer-log.json`, `activity.sqlite`, `blocker-state.json`, plus `settings.json`
(what the Mac keeps in UserDefaults), `calendars\*.ics`, `icons\`, `favicons\`. The JSON files use the Mac layout
(camelCase keys, upper-case UUIDs, dates in seconds since 2001, Swift's `[key, value, …]` dictionary arrays), so a
file copied from the Mac opens here and the other way round. On Windows, an app's id (`bundle` in SQLite,
`bundleID` in JSON) is its program file name in lower case, e.g. `chrome.exe`.

**Strings**: the keys are the Mac app's Arabic source strings with Swift placeholders (`%@`, `%lld`, `%1$@`).
After changing the Mac strings run `python3 windows/tools/strings_to_json.py` (and `--check` to list keys used in
C# that have no translation; CI fails on those). Translations that say “Mac” become “PC”. The language can be
changed in Settings and applies at once (the window rebuilds and flips direction).

## What is done (v1)

| Area | Windows v1 |
|---|---|
| Shell | Sidebar with the Mac sections (المهام · التتبع · التحكم · المشاريع · الإعدادات), right-to-left in Arabic, ar/en/fr/es, dark theme like macOS dark, popups that scale in, first-run steps, tray icon with the next-prayer countdown (tooltip + first menu line), focus/quick-block/open/quit menu; closing the window keeps Waqti running in the tray; single instance |
| Prayer | CSV import (file picker or drag-and-drop), yabiladi.com city link (saved, auto-refreshed like the Mac), month table, countdown, coverage warning, copy-the-prompt routine, prayer log (on time / late / stayed, confirm or correct, week bars), alerts before and at the adhan, prayer pause for blocks, freeze screen at the adhan; **prayer reminder that nags** (always-on-top card in the bottom-right corner with «صلّيت» / «أنا ذاهب الآن» / «ذكّرني بعد قليل», ✕ shrinks it to a pill, red «متأخر m:ss» counter, back every 5 minutes until «صلّيت» or the end of the grace window, then logged as not prayed unless tracking saw a prayer-length break; «أنا ذاهب الآن» watches keyboard/mouse idle by GetLastInputInfo: still active after 90 s → the card returns, idle ≥ 120 s then back → prayed on time + «تقبّل الله»; resumes after a restart inside the window) |
| Tracking | Foreground window every 2 s (GetForegroundWindow, GetWindowText, process path → name and icon; Store apps resolved through ApplicationFrameHost), browser address from the address bar by UI Automation (Chrome, Edge, Brave, Vivaldi, Opera, Firefox), idle by GetLastInputInfo (a video keeping the display on is not “away”), same heartbeat merging and SQLite schema as the Mac; «ماذا فعلت أثناء غيابك؟» when you come back |
| Activities | Day navigator, timeline band (app lane, calendar lane, prayer lines, now line, hover bubble, click for details, drag to select), unified outline / by category / chronological, filter by project (iCal calendar) from the sidebar with today's totals |
| Tasks | List / table / board, view tabs (add, change layout, delete), filter (status, due, project), sort, search, templates, Notion CSV import, side peek with title, due date (+time), status, project, notes and checklist (Return adds the next line), focus session from a task and the activity during it |
| Blocking | Block lists with sites (+ import categories), exceptions, programs (from recent activity or an .exe); always / weekly (paint 15-minute cells, add a time range, copy Sunday) / calendar (iCal feeds) schedules; Pomodoro and allowance breaks; prayer pause; locks: timer, random text (no paste), range, delay, restart; quick focus; freeze the PC; blocked programs are closed by file name; websites through the blocker service |
| Blocking service | `Waqti.exe --blocker-install` (one UAC prompt) copies itself to `C:\Program Files\Waqti\waqti-blocker.exe` and registers the scheduled task `Waqti\Blocker` (SYSTEM, at start-up and every 5 minutes if it stopped, no time limit, restarts on failure). The task runs `--blocker-daemon`: every 2 s it reads `blocker-state.json` and enforces it like Cold Turkey's service: sites (+ `www.`, `m.`, `mobile.`, IPv4 and IPv6) between `# >>> Waqt blocker (do not edit)` and `# <<< Waqt blocker` in the hosts file (re-applied if an antivirus resets it, then `ipconfig /flushdns`); browsers' encrypted DNS off by policy while something is blocked (Chrome, Edge, Brave, Vivaldi `DnsOverHttpsMode=off`, Firefox `DNSOverHTTPS` Enabled=0 Locked=1; previous values are put back); «block the whole internet» as a Windows Firewall rule that leaves only the exceptions, the local network and DNS; blocked programs closed (file name, full path or renamed copy); the PC freeze shown in the user's session and started again if killed (Task Manager is closed while frozen). Locked things are kept in `C:\ProgramData\Waqti\sticky.json` (timer: until its end; restart lock: until Windows restarts; other locks: while locked), so quitting Waqti or deleting its files doesn't lift them; moving the clock doesn't either (clock jumps are measured against the tick count). Removing the service is refused while a lock or freeze holds. Diagnostics: `C:\ProgramData\Waqti\blocker.log` (256 KB, rotated) and `heartbeat.json` (the app shows «working / stopped / needs an update» from it and asks to reinstall). |
| Sounds | Settings › «الأصوات»: a sound for the adhan, before the adhan and other notices (Windows sounds from `C:\Windows\Media`, or none), your own adhan file (copied to `sounds\adhan.<ext>` in the data folder, plays in full through the Windows Media Player engine and stops on «صلّيت»), presets (الافتراضي، أذان كامل، تنبيه قوي، هادئ، بلا صوت), listen / stop, «استعادة الافتراضي» |
| Start with Windows | `HKCU\…\CurrentVersion\Run\Waqti` = `"Waqti.exe" --background` (tray only), turned on once on the first run, switch in Settings; closing the window keeps Waqti in the tray |
| Calendar | Paste Google's “secret address in iCal format” (or any ICS / webcal link); week view (Sunday on the right in Arabic) with recurring events, all-day strip, click for details and what you did on the PC; prayer times and weekly block hours on top; refresh every 15 minutes; each calendar is a project. **Read-only for now — the UI says so.** |
| Focus sessions | Start (title, duration, project keywords, work apps and sites, block distractions), running session blocks everything else, review at the end (focus %, work, distraction, longest streak, where the time went, “it was work”, rating, distraction, note), history table |
| Stats | Period picker with presets, total and per day, busiest days and hours, longest session, planned vs actual (iCal), app count, time per app per hour/day (stacked), app and site donuts with lists |
| Look | Light or dark follows Windows (Mica behind the window on Windows 11), the Mac's colours and chart palette (`Ui.cs`), macOS-style switches, segmented pickers, sidebar selection and prayer countdown at the sidebar's foot |
| Updates | Settings › «التحديثات» and a sidebar card: checks GitHub releases at start and every 6 hours, shows the categorized notes, «تحديث الآن» downloads `Waqti-Windows-x64.zip`, swaps `Waqti.exe` (old copy renamed `Waqti.old.exe`, deleted at the next start) and restarts; offers «حدّث خدمة الحظر» when the service copy is older (`Platform/Updater.cs`). The exe's version comes from the repository's `VERSION` file |
| Reports | Day / week / month / quarter / year with previous/next, KPIs with change vs the previous period, device vs focus chart, top apps / sites / projects, export CSV (Excel-friendly) or HTML |

## Added for parity with the Mac (this round)

| Area | Windows |
|---|---|
| Blocking | Cards with a live status and chips, stats strip, the 4-step editor (ماذا تحظر · متى · الاستراحة · القفل, with «يبدأ بعد وقت معيّن»), Instagram/YouTube rule chips, «القوالب» (template cards: «ابدأ 50 د», «تعديل», «نسخة»), AI block-list file import / export (`docs/block-list-format.md`), installed-programs picker (Uninstall registry keys + Start-menu shortcuts) |
| Locks | All 12 Mac locks: math, another person's password (PBKDF2-SHA256), USB key (SetupAPI device serial), reason (+ `unlock-reasons.json`, «أسبابك السابقة»), until the next prayer; a met challenge opens the block for 15 minutes; locked blocks only get stricter (`LockGuard.Loosenings`) |
| Browser extension | Read-only listener on `127.0.0.1:47615` (`GET /v1/rules`, `/v1/blocked`, same payload as `ExtensionBridge.swift`); the extension's files are embedded in the exe and written to `%APPDATA%\Waqt\browser-extension`; sites with allow rules stay out of the hosts file |
| Focus | Block list per session (`presetID`, remembered per title), prayer pause at the get-ready time (`pauses`, excluded from stats), «ستقاطعها صلاة…» warning with «اجعلها تنتهي قبل الصلاة», resume card after the prayer, quick focus pauses for prayer too, distraction warnings |
| Assistant | In-app chat (Claude, ChatGPT, Gemini, Ollama), the same tools as the Mac, `Waqti.exe --mcp` (stdio), Settings › «المساعد الذكي» › «اربط بـ Claude Desktop» |
| Prayer | MUIS, JAKIM, Aladhan and manual sources with the guided monthly file, auto refresh, red banner, late marks, reminder card |
| Tracking / reports | Hand labels (`activity-labels.json`), away entries with several activities, Wellbeing card, chart hover cards inside the plot, custom report, progress score and trends, end-of-day report, plan slips |
| Tasks / sync | Sub-tasks, task ↔ event link, work presets, work per calendar event (+ sessions started by events), iPhone sync folder, «ما الجديد» |

Files written by a newer app keep their unknown keys (`[JsonExtensionData]`), and a data file that can't be read is
copied to `<name>.damaged-<time>` before anything new is written.

## Not done yet (known gaps)

- **Calendar write / two-way sync**: iCal links are read-only, so events can't be created or edited here and prayer
  times are not written into a calendar (`prayer-settings.json` event options).
- **Wi-Fi sync with the iPhone** (`LANSyncServer`): needs X25519 key agreement, a QR-code image and Bonjour, which
  .NET 8 doesn't ship. So the «رمز QR في غرفة أخرى» lock can't be chosen on Windows; a block locked that way (a
  blocks.json copied from the Mac) stays locked here.
- **Board drag-and-drop**: cards move between columns with right-click › status.
- **Notifications** are Waqti's own small windows in the screen corner, not Windows toast notifications
  (those need a packaged app identity).
- **Freeze** covers every screen and keeps itself on top, but Ctrl+Alt+Del / the Windows key can still reach
  the system — Windows does not let a normal app block them.
- **Icons**: line icons drawn in the app (`Sym.cs`, Lucide shapes, ISC) stand in for SF Symbols; program icons and favicons are real.
- Not code-signed; no installer (a single exe in a zip).
- The adhan file needs Windows Media Player's engine (missing on Windows “N” editions unless the Media Feature Pack is installed); Windows sounds play without it.

## Windows Defender and the hosts file

Windows Defender watches the hosts file. It is known to flag edits that **redirect well-known domains**
(e.g. Microsoft or security sites) as `SettingsModifier:Win32/HostsFileHijack`, and it may then reset the file.
Waqti only adds `0.0.0.0` / `::` lines for the sites you block, inside its own marked section, which is the
pattern parental-control and focus tools use — but if you block a domain Defender cares about, it may still warn
or quarantine the change. If that happens: Windows Security › Virus & threat protection › Protection history →
*Allow on device*, or remove that site from the block. Some third-party antiviruses lock the hosts file; the
blocker retries every 2 seconds and keeps the file's read-only attribute as it was.

Also: browsers that use their own encrypted DNS can skip the hosts file. The service turns it off by policy for
Chrome, Edge, Brave, Vivaldi and Firefox while a block is on (Firefox reads policies when it starts). A tab that was
already open on a site may keep working until it is reloaded (the browser keeps its connection); page rules,
keywords in page addresses and exceptions need the browser extension.
