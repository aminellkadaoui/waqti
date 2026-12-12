# وقتي للآيفون · Waqti for iPhone

The iPhone companion of [وقتي](../README.md), the free and open-source (MIT) macOS app.
Same look and the same words as the Mac app: Arabic, right to left, by default, with the same
language picker (العربية · English · Français · Español · تلقائي).

It is a personal / test app: there is no App Store version. You install it on your own iPhone from
Xcode with a free Apple ID.

## What it does

| Tab | |
|---|---|
| **المهام** | The Mac's Notion-like task database: the same saved views (tabs), List or Board, filter by status / due date / project, sort, search, «جديد» with the templates (الدراسة, الكتابة, البحث, العمل العميق), import from Notion (CSV). A task opens as a page: title, Status, Due date (with or without time), project, notes and a checklist (Return adds the next checklist line, swipe a line to delete it), «ابدأ جلسة تركيز على هذه المهمة». Stored as `tasks.json` in the same format as the Mac. |
| **الصلاة** | Import the month from your city's yabiladi link (same parser as the Mac; it refreshes itself near the end of the month) or from a CSV file (docs/prayer-file-format.md). Today's times with a countdown to the next prayer, the whole month, a notification **before** the adhan (the Mac's «الاستعداد قبل الأذان» minutes) and **at** the adhan with the time. «سجل الصلاة»: tap «صلّيت» / «لم أصلِّ» for each prayer, plus a weekly chart. |
| **التقويم** | Like Apple's Calendar: Day (24-hour timeline, week strip, swipe between days, red now-line, all-day row), Week (7 columns) and Month (scrolling months with event dots; tap a day to open it), «اليوم», «+». Every calendar on the phone through EventKit (iCloud, Google, Outlook… accounts added in iOS Settings), with «التقاويم» to show or hide each one. Tap an event to see, edit or delete it (title, place, time, calendar, alert). Prayers are drawn as blocks: getting ready before the adhan, then the on-time window, green / orange / red from «سجل الصلاة». `-WaqtiDemoCalendar -WaqtiTab calendar -WaqtiCalendarMode day|week|month` shows sample data in the simulator. |
| **التركيز** | Start a focus session (what you will work on + 25/50/90/120/180 minutes), a countdown ring, a notification when it ends, then the review (rating ★, «هل تشتّتّ؟», a note). History is `sessions.json`, same format as the Mac. |
| **من الماك** | Free sync with no server, over Wi-Fi (straight to the Mac on the same network, or over Tailscale) or through a folder in iCloud Drive: «وقتك على الماك اليوم» (total, top apps, top sites), tasks and sessions merged both ways, and the Mac's prayer months and prayer log. See [SYNC.md](SYNC.md). |

What it does **not** do: iOS does not let an ordinary app see or block other apps (that needs Apple's
Family Controls entitlement and a paid account), so there is no activity tracking or blocking on the
phone. The phone shows the Mac's tracking instead.

## Install on your iPhone (free Apple ID)

You need a Mac with Xcode (26 or newer; built and tested with Xcode 27.2), an iPhone on iOS 17 or newer, and a cable (the first time).

1. Open `ios/Waqti.xcodeproj` in Xcode.
2. Xcode › Settings › Accounts › «+» › Apple ID: sign in with your normal Apple ID (free).
3. Select the **Waqti** target › Signing & Capabilities:
   - Team: *Your Name (Personal Team)*.
   - Bundle Identifier: change `app.waqt.ios` to something unique to you, e.g. `app.waqt.ios.yourname`
     (a free team cannot use an id someone else already registered).
4. On the iPhone: Settings › Privacy & Security › **Developer Mode** › on (the iPhone restarts).
   The switch only appears after the iPhone has been connected to Xcode once.
5. Connect the iPhone, choose it as the run destination at the top of Xcode, press **Run** (⌘R).
6. The first time, iOS refuses to open the app: Settings › General › VPN & Device Management ›
   your Apple ID › **Trust**. Then open وقتي.

**The 7-day limit.** Apps signed with a free Apple ID expire after **7 days**: the icon stays but the
app will not open. Connect the iPhone and press Run in Xcode again (your data is kept, because the
app is updated, not reinstalled). A free account can also have at most 3 such apps on a device at a
time. A paid Apple Developer account (99 USD/year) signs for a year and allows TestFlight.

Build from the command line (no signing needed for the simulator):

```sh
xcodebuild -project ios/Waqti.xcodeproj -scheme Waqti \
  -destination 'platform=iOS Simulator,name=iPhone 17' build
```

## Sync setup (Mac ↔ iPhone)

### Over Wi-Fi (recommended: no cloud, no account)

1. On the Mac: Waqti › Settings › «المزامنة مع الآيفون» › «ربط آيفون». A QR code and a 6-digit code appear
   (valid 10 minutes, once). macOS may ask whether Waqti may accept incoming connections: choose Allow.
2. On the iPhone: tab «من الماك» › «اربط عبر Wi-Fi» › scan the QR code, or type the code. iOS asks
   for the camera (QR only) and for the local network (to find the Mac with Bonjour).
3. It syncs when the app opens and when you leave it, on pull-to-refresh, and with «زامن الآن».
   Edits made while the Mac is out of reach stay on the iPhone and are merged at the next sync.

Away from home: install the free Tailscale app on both devices with the same account. The QR code
carries the Mac's Tailscale address (100.x), and the iPhone tries it after Bonjour. You can also type
an address in «عنوان الماك» (host:port). Protocol and security: [SYNC.md](SYNC.md#wi-fi-sync).

### Or through iCloud Drive

1. On the Mac: Settings › «أو عبر iCloud Drive» › use `iCloud Drive/Waqti` (or pick a folder).
2. On the iPhone: tab «من الماك» › «اختر مجلد وقتي في iCloud Drive» › pick the same folder.
   iOS remembers the choice (security-scoped bookmark); you do this once.

This needs iCloud Drive on both devices and free iCloud storage: when iCloud is full, the files stop
uploading and the iPhone sees nothing. Use Wi-Fi sync then.

## Project layout

```
ios/
├── Waqti.xcodeproj           hand-written Xcode project (no XcodeGen), shared scheme "Waqti"
├── Waqti/                    the app's sources (a folder-synchronized group: new files are picked up)
│   ├── App/                  entry point, tabs
│   ├── Tasks/                TaskModels.swift (copy of the Mac's + updatedAt), list/board, task page
│   ├── Prayer/               prayer screen, «سجل الصلاة»
│   ├── Calendar/             EventKit store, day/week, event editor
│   ├── Focus/                FocusModels.swift (copy of the Mac's session type), timer, review
│   ├── Sync/                 «من الماك», folder bookmark, 3-way merge
│   ├── Settings/             language, notifications
│   ├── Shared/               AppLanguage, Typography, Notifier (iOS versions)
│   ├── Localization/         <lang>.lproj — generated, see below
│   └── Assets.xcassets       AppIcon (from Resources/Brand/icon.svg), AccentColor
├── scripts/
│   ├── build-strings.py      Mac Localizable.strings + iPhone-only strings → Waqti/Localization
│   ├── ios_strings.py        the iPhone-only strings in ar/en/fr/es
│   ├── icon-ios.svg          full-bleed version of the Mac icon
│   └── render.swift          renders icon-ios.svg to the 1024 px AppIcon PNG
├── SYNC.md                   the sync folder contract
└── README.md
```

Shared with the Mac app directly (compiled from `../Sources/Waqt/Prayer/`, no copy):
`PrayerModels.swift`, `PrayerFile.swift`, `YabiladiImport.swift`, `PrayerStore.swift`.
`TaskModels.swift` and the focus session types are copies (they live next to AppKit code on the Mac,
and the iPhone adds `updatedAt`); keep them in step when the Mac's formats change.

Translations: after the Mac's strings change, run `python3 ios/scripts/build-strings.py`.
New iPhone-only strings go in `ios/scripts/ios_strings.py`.

Icon: `swiftc ios/scripts/render.swift -o /tmp/render && /tmp/render ios/scripts/icon-ios.svg ios/Waqti/Assets.xcassets/AppIcon.appiconset/AppIcon-1024.png`.

## Privacy

Everything stays on the phone, plus the iCloud Drive folder you pick for sync. The only network
request is to the yabiladi page you paste, to read your city's prayer times. No server, no account,
no analytics.
