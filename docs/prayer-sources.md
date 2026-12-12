# Prayer time sources

Goal: prayer times arrive automatically for any country, as close as possible to the official timetable of the country's ministry (awqaf / religious affairs), with no monthly manual work. No API keys and no server of ours. Manual CSV import ([format](prayer-file-format.md)) stays as a fallback.

Checked live on 2026-12-12.

## What the app uses

| Source (`PrayerSource`) | Countries | Why |
|---|---|---|
| `.yabiladi(link)` | Morocco | yabiladi.com republishes the Ministry of Habous sheet per city. These are the official times, copied as they are. Unchanged from earlier versions. |
| `.muis` | Singapore | MUIS publishes its official timetable as open data on data.gov.sg (dataset `d_a6a206cba471fe04b62dd886ef5eaf22`, *Muslim Prayer Timetable (consolidated)*, Open Data Licence, no key needed). If a new year is not published yet, the missing month comes from Aladhan method 11 (MUIS) and is replaced once MUIS publishes it. |
| `.aladhan(city, country, method, school)` | Everyone else | [Aladhan API](https://aladhan.com/prayer-times-api) `GET /v1/calendarByCity/{year}/{month}?city=&country=&method=&school=&iso8601=true`, free, no key. The app asks for the current and the next month. |
| `.manual` | Anyone | CSV files only (no automatic refresh). |

`iso8601=true` returns every time as an exact instant (`2026-12-01T06:10:00+01:00`). The app keeps the instant and writes the wall-clock time in the city's time zone (from `meta.timezone`, using macOS's time zone data). This matters: for `Africa/Casablanca` Aladhan currently labels times `+00` while Morocco is on `+01`; reading the instant avoids an hour's error.

Refresh (`PrayerAutoRefresh.run`, at launch and every 3 h from the menu bar label): at most once a day; yabiladi when fewer than 7 days are left or the month changed (as before); Aladhan/MUIS when fewer than 25 days are left or today is missing. A failed refresh is retried 3 h later and, if the times end within 3 days, the red banner appears.

## Official method per country (Aladhan ids)

Method ids verified against `https://api.aladhan.com/v1/methods` (2026-12-12). `PrayerMethods.official(for:)`; the user can override it.

| Country | Method | Id | Notes |
|---|---|---|---|
| Morocco | Morocco (Fajr 19°, Isha 17°) | 21 | Not used: yabiladi/Habous instead. |
| Algeria | Algeria (18° / 17°) | 19 | Ministry of Religious Affairs publishes PDFs/pages, no API. |
| Tunisia | Tunisia (18° / 18°) | 18 | No API found. |
| Saudi Arabia, Yemen | Umm al-Qura (18.5°, Isha 90 min) | 4 | Umm al-Qura is itself a computed calendar; method 4 is it. Ramadan Isha +30 min is not applied. |
| Egypt, Sudan, Libya, Syria, Lebanon, Iraq, Palestine | Egyptian General Authority of Survey (19.5° / 17.5°) | 5 | Official for Egypt; common practice elsewhere (approximation). |
| UAE | Dubai (18.2° / 18.2°, "experimental") | 16 | IACAD/Awqaf publish no public API. |
| Kuwait | Kuwait (18° / 17.5°) | 9 | |
| Qatar | Qatar (18°, Isha 90 min) | 10 | |
| Bahrain, Oman | Gulf region (19.5°, Isha 90 min) | 8 | Approximation. |
| Jordan | Ministry of Awqaf Jordan (18°, Maghrib +5 min, 18°) | 23 | |
| Turkey | Diyanet ("experimental", 18° / 17°) | 13 | See Diyanet below. |
| Malaysia, Brunei | JAKIM (20° / 18°) | 17 | See JAKIM below. |
| Indonesia | Kemenag (20° / 18°) | 20 | Kemenag (bimasislam) has no public API. |
| Singapore | MUIS | 11 | Only used to fill gaps; official data from data.gov.sg. |
| France | UOIF (12° / 12°) | 12 | |
| Russia | Spiritual Administration of Muslims of Russia | 14 | |
| Portugal | Comunidade Islâmica de Lisboa | 22 | |
| Iran | University of Tehran | 7 | |
| Pakistan, India, Bangladesh, Afghanistan | Karachi (18° / 18°) + Hanafi Asr (`school=1`) | 1 | |
| USA, Canada | ISNA (15° / 15°) | 2 | |
| Any other country | Muslim World League (18° / 17°) | 3 | |

## How close Aladhan is (1 Dec 2026, Aladhan vs official)

| City | Fajr | Sunrise | Dhuhr | Asr | Maghrib | Isha |
|---|---|---|---|---|---|---|
| Singapore, MUIS (data.gov.sg) | 05:30 | 06:53 | 12:56 | 16:19 | 18:56 | 20:10 |
| Singapore, Aladhan 11 | 05:29 | 06:52 | 12:53 | 16:18 | 18:55 | 20:09 |
| Kuala Lumpur, JAKIM e-solat (WLY01) | 05:52 | 07:03 | 13:05 | 16:27 | 19:02 | 20:16 |
| Kuala Lumpur, Aladhan 17 | 05:41 | 07:03 | 13:02 | 16:26 | 19:01 | 20:15 |

Most official timetables add a few minutes of *ihtiyat* (precaution) that a pure calculation does not, so Aladhan is usually within 1–3 minutes. Malaysia's Fajr differs by 11 minutes (JAKIM's current tables match about 18°–19°, not 20°), so a direct JAKIM source is the most useful next step.

## Official sources checked but not used (yet)

- **Malaysia, JAKIM e-solat** — `https://www.e-solat.gov.my/index.php?r=esolatApi/takwimsolat&period=month&zone=WLY01` answers without a key (checked: JSON `prayerTime[]` with fajr…isha). Not implemented: undocumented endpoint, and it needs JAKIM zone codes (about 60, e.g. `SGR01`, `WLY01`) instead of a city, so the setup would need a zone list. Good candidate for a `.jakim(zone)` source.
- **Turkey, Diyanet Awqat Salah API** (`awqatsalah.diyanet.gov.tr`) — official, but needs a registered account (email + password → token) and serves about one month ahead. Not usable without per-user credentials. Third-party mirrors (e.g. ezanvakti) exist but are not official.
- **Indonesia, Kemenag** (bimasislam.kemenag.go.id) — web pages only; community APIs (myquran) are unofficial.
- **UAE (IACAD / Awqaf), Saudi Arabia, Egypt, Algeria, Tunisia, Jordan, Kuwait, Qatar** — timetables as web pages or PDFs, no public machine-readable API found. Aladhan with the country's method is used.

## Network use

The app only contacts: the yabiladi page the user chose, `api.aladhan.com`, `data.gov.sg` (Singapore), and site favicons. It sends the city and country the user typed and nothing else (no identifiers, no API key).
