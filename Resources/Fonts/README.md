> Note: Thmanyah Sans and Thmanyah Serif Display (خط ثمانية) belong to Thmanyah; check their redistribution terms before the public release (owner to confirm).

Files copied into `Waqti.app/Contents/Resources` by `scripts/build-app.sh` and registered for the app's process at launch (`BrandFonts.register()` in `Sources/Waqt/Shared/Reminders.swift`, `CTFontManagerRegisterFontsForURL`, process scope):

- `thmanyahserifdisplay-Medium.otf`: the verse / hadith text of the reminder on the Prayer screen, with OpenType swashes (`swsh`) on.
- `thmanyahsans-Regular.otf`: the reference line under it (no swashes).

Without them (e.g. `swift run`) the reminder falls back to the system font.
