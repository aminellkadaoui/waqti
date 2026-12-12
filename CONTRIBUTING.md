# Contributing to Waqti · المساهمة في وقتي

<div dir="rtl">

شكرًا لاهتمامك. كل مساهمة مرحّب بها: بلاغ عن خطأ، أو ترجمة، أو تحسين نص، أو ميزة.

- **بلاغ أو اقتراح:** افتح [Issue](https://github.com/aminellkadaoui/waqti/issues/new/choose) واختر النموذج المناسب.
- **تعديل في الشيفرة:** انسخ المستودع (Fork)، وأنشئ فرعًا، واجعل التعديل صغيرًا، وشغّل الاختبارات، ثم افتح طلب دمج (Pull Request).
- **الترجمة:** عدّل `scripts/localization/translations.py` فقط، ثم شغّل `generate.py` و`check.py`.

القواعد الأساسية: لا خادم، ولا حساب، ولا تتبّع، ولا ذكاء اصطناعي داخل التطبيق. وتجربة الاستخدام واحدة على كل المنصات. والنصوص العربية بلغة فصحى بسيطة.

</div>

Thanks for your interest. Bug reports, translations, wording fixes and features are all welcome.

## Ground rules

Read [CLAUDE.md](CLAUDE.md) (same as [AGENTS.md](AGENTS.md)). The short version:

- **Local only.** No server, no account, no telemetry, no AI inside the app.
- **Same UX on every platform** (macOS, Windows, iPhone).
- **Arabic first:** simple Modern Standard Arabic, right-to-left layouts that also work left-to-right.
- **Clean, dark, blue accent (`#0A84FF`)**, no flashy effects.
- **Never break users' data:** file formats stay backward compatible.

## Getting started (macOS)

Requirements: macOS 14+, Xcode command-line tools (Swift 6). No paid Apple developer account.

```bash
git clone https://github.com/<you>/waqti
cd waqti
swift build
swift test
./scripts/build-app.sh release
open build/Waqti.app
```

Windows: [windows/README.md](windows/README.md). iPhone: [ios/README.md](ios/README.md).

## Workflow

1. Open or comment on an issue first for anything bigger than a small fix, so work isn't duplicated.
2. Fork, then create a branch: `fix/short-name`, `feat/short-name` or `i18n/lang`.
3. Keep the pull request focused on one change. Match the surrounding code style.
4. Run the checks below, then open a pull request and fill in the template.

### Checks before a pull request

```bash
swift build
swift test
python3 scripts/localization/check.py   # must report 0 untranslated
```

Then open the built app and look at your change in Arabic (RTL) and in one left-to-right language.

## Translations

All interface text lives in `scripts/localization/translations.py`. Each row is `(arabic_key, english, french, spanish)`; the key is the Arabic text exactly as written in the Swift code.

```bash
python3 scripts/localization/generate.py   # writes Resources/Localization/*.lproj
swift build
python3 scripts/localization/check.py      # lists anything missing
```

Adding a new language? Add a column to every row, then its code in `generate.py`, `Sources/Waqt/Shared/AppLanguage.swift`, `scripts/build-app.sh` and `CFBundleLocalizations` in `Resources/Info.plist`. Mention in the PR whether a native speaker reviewed it.

## Working with Claude Code or another coding agent

The repository is ready for AI coding agents: `CLAUDE.md` / `AGENTS.md` describe the project map, commands and rules. You are responsible for what you submit: read the diff, run the checks, and test the app yourself. Pull requests that add servers, telemetry or AI features inside the app will be closed.

## Reporting security issues

Do not open a public issue. See [SECURITY.md](SECURITY.md).

## Code of conduct

By taking part you agree to the [Code of Conduct](CODE_OF_CONDUCT.md).

## License

Contributions are released under the [MIT License](LICENSE), like the rest of the project.
