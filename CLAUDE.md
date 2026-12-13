# Guidance for AI coding agents (Claude Code, Codex, Cursor…)

`CLAUDE.md` and `AGENTS.md` have the same content. If you change one, copy it to the other.

## What this project is

Waqti («وقتي») is a free, open-source (MIT), **local-only** app: tasks (Notion-like database), the user's real calendar (two-way through the system calendar), automatic time tracking, focus sessions with an end-of-session review, website/app blocking, and prayer times from the country's official timetable (automatic for Morocco: Ministry of Habous via a yabiladi city link; Singapore: MUIS open data; Malaysia: JAKIM e-solat. Other countries: a guided monthly file — search the ministry table, turn it into the app's CSV with any AI outside the app, upload it — with an optional approximate Aladhan calculation; see `docs/prayer-sources.md`). Interface languages: Arabic (default, source), English, French, Spanish.

## Hard rules

- **Never add a server, an account, telemetry/analytics, ads, or AI/LLM calls inside the app** (one owner-approved exception: the opt-in assistant, see below). The only allowed network use is fetching prayer times (the yabiladi page the user chose, `api.aladhan.com`, `data.gov.sg`, `www.e-solat.gov.my`; no API keys) and site favicons from the sites themselves, plus update checks only (`Sources/Waqt/Shared/Updater.swift`): a plain GET of `api.github.com/repos/aminellkadaoui/waqti/releases?per_page=10` (User-Agent `Waqti-Updater`, no other data; used for the update check and «ما الجديد») and, when the user taps «تحديث الآن», the release zip from `github.com` / `objects.githubusercontent.com`. The Wi-Fi sync with the iPhone (`Shared/LANSyncServer.swift`, `ios/SYNC.md`) is also allowed: **local network only** (Bonjour `_waqti._tcp`, a listener on this Mac, or a private overlay network such as Tailscale that the user installed), paired devices only, signed and encrypted, never the internet or a server of ours. The browser extension (`browser-extension/`) talks only to the app's read-only listener on `127.0.0.1:47615` (`Blocking/ExtensionBridge.swift`), never the internet. The assistant (`Sources/Waqt/Assistant/`, owner-approved) is the only AI exception: it is off until the user picks a provider and adds **their own** key (kept in `assistant-keys.json`, 0600, never logged or synced), and then sends the chat only to the provider they chose (`api.anthropic.com`, `api.openai.com`, `generativelanguage.googleapis.com`) or to Ollama on `127.0.0.1:11434`. The MCP server (`Waqt --mcp`) talks to the running app only over `127.0.0.1` with a per-launch token (`mcp-bridge.json`, 0600). Both use one tool layer (`WaqtTools.swift`): a locked block can never be loosened from it. Anything else needs an issue and the owner's approval first.
- **Keep the UX identical across platforms** (macOS, Windows, iPhone): same sections, same wording, same order, same behaviour. A change on one platform is incomplete until the other platforms have it or an issue tracks it.
- **Arabic is the source language.** Wording is simple Modern Standard Arabic (not dialect), short and clear. Product terms that users know in English (Pomodoro, Reels, Notion, CSV…) stay in English.
- **Right-to-left first.** Every screen must work in RTL (Arabic) and LTR (en/fr/es). Use leading/trailing, never left/right.
- **Visual style:** dark macOS-like look, blue accent `#0A84FF`, system fonts, simple and clean. No glow, no gradients on UI chrome, no new colours without a reason.
- Do not change data file names or formats without a migration that reads the old format (users have real data). Document changes in `docs/ARCHITECTURE.md`.
- Do not add third-party dependencies without asking. The macOS app uses only Apple frameworks (SwiftUI, AppKit, EventKit, system SQLite).
- Small, focused changes. Don't reformat files you didn't otherwise change.

## Project map

| Path | What |
|---|---|
| `Package.swift` | Swift package: executable `Waqt` (macOS 14+, Swift 6 tools, v5 language mode) + `WaqtTests` |
| `Sources/Waqt/App/` | `Entry.swift` (one binary: app, or `--blocker-daemon` root service), `WaqtApp.swift` (stores, scenes) |
| `Sources/Waqt/Tasks/` | Task database: models, list/table/board views, detail page, Notion CSV import |
| `Sources/Waqt/Calendar/` | `CalendarSync.swift`: EventKit access, writes prayer events |
| `Sources/Waqt/Tracking/` | `ActivityTracker` (frontmost app, window title via Accessibility, browser URL via AppleScript, idle), `ActivityDB` (SQLite), projects, stats, favicons |
| `Sources/Waqt/Focus/` | Focus sessions, rules for "is this on task", site parts (`SiteFeatures`), event work, work presets |
| `Sources/Waqt/Blocking/` | Block lists, schedules, breaks, locks (`BlockModels`), `BlockEngine`, root `BlockerService` (/etc/hosts), `FreezeOverlay` |
| `Sources/Waqt/Prayer/` | Prayer models, sources (`PrayerSource`: yabiladi, MUIS, JAKIM, Aladhan, manual) + auto refresh, CSV file import, the guided monthly file (`PrayerWizard`), prayer log |
| `Sources/Waqt/Views/` | All screens (sidebar sections in `MainView.swift`), onboarding, permissions, menu bar |
| `Sources/Waqt/Shared/` | `AppLanguage` (language choice, RTL), notifications, typography, popups |
| `Sources/Waqt/Assistant/` | MCP server (`Waqt --mcp`), local bridge, shared tool layer, app guide, feature audit, AI providers (chat in `Views/AssistantView.swift`) |
| `Tests/WaqtTests/` | XCTest: blocking, focus, prayer file, stats |
| `Resources/` | `Info.plist`, app icon, `Brand/` (icon/logo SVGs), `Localization/<lang>.lproj`, notification icons |
| `scripts/build-app.sh` | Builds and ad-hoc signs `build/Waqti.app` |
| `scripts/localization/` | `translations.py` (all strings), `generate.py`, `check.py` |
| `docs/` | `ARCHITECTURE.md`, `prayer-file-format.md`, `prayer-sources.md` |
| `browser-extension/` | Manifest V3 extension (Brave/Chrome/Edge) for page-level blocking; `rules.js` must match `WebRules.swift` (`node browser-extension/test/run.mjs`) |
| `site/` | Landing page for GitHub Pages (single `index.html`, ar/en) |
| `windows/` | Windows app (C# / Avalonia, in progress). See `windows/README.md` |
| `ios/` | iPhone companion (test build). See `ios/README.md` |

Ignored/local only: `.build/`, `build/`, `docs/research/`, `prayer-files/`.

## Build and test (macOS)

```bash
swift build                        # debug build (also needed by check.py)
swift test                         # all unit tests
./scripts/build-app.sh release     # build/Waqti.app, ad-hoc signed
open build/Waqti.app
```

## Versions and releases (Releasing)

- The version lives in one place: `VERSION` (e.g. `0.2.7`). `scripts/build-app.sh` writes it into `CFBundleShortVersionString` and `CFBundleVersion`; don't edit those in `Resources/Info.plist`.
- **Bump `VERSION` before every release, and the tag must equal it** (`v` + `VERSION`, e.g. `v0.2.7`), with the Mac asset named `Waqti-macOS.zip`. The in-app updater compares the tag with the running version and refuses a zip whose bundle version differs from the tag.
- `--fake-update 9.9.9` (hidden) shows the update popup without network, e.g. with `--snapshot file.png`. Add `--fake-notes` for a categorized sample body (plus a skipped 9.9.8 to show merged notes); `--fake-whats-new` shows the «ما الجديد في وقتي X.Y.Z» popup with the same sample.

### Release notes format (required)

The app parses the release body (`Sources/Waqt/Shared/ReleaseNotes.swift`) into coloured groups with a count summary, so every release body uses these sections: **Arabic first, then a `---` line, then English**. Each section is a bullet list (`- `); leave out sections with nothing in them. Allowed headings, in this order:

| Arabic | English | Shown as |
|---|---|---|
| `## ✨ جديد` | `## ✨ New` | new feature (blue) |
| `## 🛠️ إصلاحات` | `## 🛠️ Fixes` | bug fix (green) |
| `## ⚡ تحسينات` | `## ⚡ Improvements` | improvement (purple) |
| `## 🔁 تغييرات` | `## 🔁 Changes` | change in behaviour (orange) |

**Required update:** put `<!-- critical -->` at the end of the first heading (`## ✨ جديد <!-- critical -->`): the apps then hide «لاحقًا» / «تخطَّ هذه النسخة» and say «هذا تحديث ضروري» (older versions just ignore it). Use it only for real breakage. Any other heading or text goes to «ملاحظات» (Notes). Arabic UI shows the Arabic part; en/fr/es show the English part (fallback: whichever exists). When the user skipped versions, the popup merges the notes of every release newer than theirs, newest first. Write only what really changed (from the commits), short, one line per item, same items in both languages.

Example (`gh release create vX.Y.Z … --title "وقتي X.Y.Z · Waqti X.Y.Z" --notes-file notes.md`):

```markdown
## ✨ جديد
- شاشة «ما الجديد» بعد كل تحديث.
## 🛠️ إصلاحات
- إشعار الاستعداد لا يتكرر بعد الأذان.
## ⚡ تحسينات
- فتح شاشة الإحصائيات أسرع.
---
## ✨ New
- A «What's new» screen after every update.
## 🛠️ Fixes
- The get-ready notice no longer repeats after the adhan.
## ⚡ Improvements
- The Stats screen opens faster.
```

Strings only resolve to translations inside the `.app` bundle; `swift run` shows the Arabic source.
`Waqt --import file.csv` imports a prayer CSV from the command line.

Windows and iPhone: follow `windows/README.md` and `ios/README.md`.

## Localization workflow

1. Write UI text in Arabic in Swift: SwiftUI literals (`Text("…")`, `Button("…")`) or `String(localized: "…")` for strings built in code. Never hard-code English or concatenate translated fragments; use interpolation so the key gets `%@` / `%lld`.
2. Add a row to `scripts/localization/translations.py`: `(arabic_key, en, fr, es)`. Use positional placeholders (`%1$@`, `%2$lld`) when the order changes.
3. `python3 scripts/localization/generate.py` writes `Resources/Localization/*.lproj/Localizable.strings` (generated, do not edit by hand).
4. `swift build && python3 scripts/localization/check.py` must report **0 untranslated**.
5. A new language also needs its code in `generate.py`, `AppLanguage.supported`, `scripts/build-app.sh` and `CFBundleLocalizations` in `Resources/Info.plist`.

## Data (macOS)

Everything is in `~/Library/Application Support/Waqt/` (see `docs/ARCHITECTURE.md` for details):
`tasks.json`, `blocks.json`, `blocker-state.json`, `sessions.json`, `event-work.json`, `activity-labels.json`, `work-presets.json`, `prayer-months.json`, `prayer-settings.json`, `prayer-log.json`, `activity.sqlite`, `favicons/`. Small settings are in `UserDefaults`. The root blocker keeps `sticky.json` in `/Library/Application Support/Waqt/`.

JSON files are written with `JSONEncoder` from `Codable` structs. When adding a field, make it optional or give it a default so older files still decode.

## Before opening a PR

- [ ] `swift build` has no new warnings, `swift test` passes.
- [ ] `python3 scripts/localization/check.py` reports 0 untranslated.
- [ ] Checked the change in Arabic (RTL) and one LTR language in the built `.app`.
- [ ] No network, telemetry or AI added; no new dependency.
- [ ] Data format changes are backward compatible and documented.
- [ ] Other platforms updated, or an issue opened for them.
- [ ] Never commit personal data (real `prayer-files/`, exports, screenshots with private calendars).
