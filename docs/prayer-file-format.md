# Prayer file format

UTF-8 CSV. Optional `#` metadata lines, then a header, then one line per day.

```
# city: اسم المدينة
# month: 2026-12
# source: وزارة الأوقاف والشؤون الإسلامية
# timezone: Africa/Casablanca
date,fajr,sunrise,dhuhr,asr,maghrib,isha
2026-12-01,06:38,08:07,13:18,15:52,18:17,19:38
```

- `date`: Gregorian, `YYYY-MM-DD`.
- Times: 24-hour `HH:MM`. Arabic-Indic digits are accepted.
- `timezone`: an IANA name. If missing, the Mac's time zone is used.
- `month` (optional, informational): the month of the table, `YYYY-MM`. Unknown `#` lines are ignored.
- Pasted AI replies are accepted: ```` ``` ```` fence lines and sentences before the header are skipped. Day lines without the header are refused.
- If the table has no sunrise column, leave `sunrise` out of the header and the lines.
- A day's times must be in order (fajr < sunrise < … < isha). This catches `3:52` written instead of `15:52`.
- Importing a file whose days already exist replaces those days (the newest sheet wins).

Copy times from the official sheet exactly. Do not calculate or adjust them.

The app's guide (countries without an automatic official source) copies a prompt that asks any AI to produce exactly this format from a picture, PDF or link of the ministry table: `PrayerWizard.aiPrompt` in `Sources/Waqt/Prayer/PrayerWizard.swift`.
