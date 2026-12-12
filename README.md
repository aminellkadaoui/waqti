<div align="center">

<img src="Resources/Brand/icon.svg" width="128" alt="Waqti icon">

# وقتي · Waqti

**مهامك وتقويمك ووقتك وتركيزك ومواقيت صلاتك في تطبيق واحد. كل شيء يبقى على جهازك.**

**Your tasks, calendar, time, focus and prayer times in one app. Everything stays on your device.**

[العربية](#العربية) · [English](#english)

</div>

---

<div dir="rtl">

## العربية

### ما هو وقتي؟

وقتي تطبيق مجاني ومفتوح المصدر (رخصة MIT) يعمل على جهازك فقط: لا خادم، ولا حساب، ولا ذكاء اصطناعي داخل التطبيق. يجمع في مكان واحد:

- **المهام**: قاعدة بيانات على طريقة Notion، بعرض قائمة أو جدول أو لوحة، مع تصفية وترتيب وبحث وقوالب، وصفحة جانبية لكل مهمة فيها نص وقائمة تحقق، واستيراد من ملف CSV صادر من Notion.
- **التقويم**: تقاويمك الحقيقية من تقويم النظام في الاتجاهين (عرض أسبوعي، وإنشاء الأحداث وتعديلها وحذفها)، وفوقها الصلوات وأوقات الحظر.
- **حظر دقيق للصفحات وقوائم حظر لكل جلسة:** احظر Reels والصفحة الرئيسية في Instagram أو Shorts في YouTube، واترك الحسابات والروابط المرسلة مفتوحة. اختر «قائمة الحظر» عند بدء كل جلسة، أو أنشئها بمساعدة أي ذكاء اصطناعي. يحتاج إلى [إضافة المتصفح](browser-extension/README.md) (Brave/Chrome/Edge: `brave://extensions` › Developer mode › Load unpacked).
- **تتبّع الوقت تلقائيًا**: التطبيق الذي أمامك، وعنوان النافذة، والموقع في المتصفح مع أيقونته، وأوقات الابتعاد عن الجهاز. مع مشاريع من تقاويمك، وسؤال «ماذا فعلت؟» عند العودة، وإحصائيات وتقارير قابلة للتصدير (CSV وHTML).
- **جلسات التركيز**: أنت تحدد ما يُعدّ عملًا في كل جلسة: تطبيقات، ومواقع، وأجزاء من المواقع (بحث إنستغرام عمل، وReels ليست عملًا)، وكلمات مشروعك. وفي النهاية مراجعة قصيرة. ويمكن ربط ذلك بأحداث التقويم.
- **حظر المواقع والتطبيقات**: قوائم حظر تعمل دائمًا أو بجدول أسبوعي أو خلال أحداث التقويم، مع استراحات (بومودورو أو وقت مسموح)، وإيقاف وقت الصلاة، وستة أنواع من الأقفال، وتجميد الشاشة.
- **مواقيت الصلاة**: المواقيت الرسمية لوزارة الأوقاف والشؤون الإسلامية المغربية من رابط مدينتك على yabiladi، تُحدَّث تلقائيًا، وتظهر في التقويم وقتًا للاستعداد ثم وقتًا للصلاة، مع تنبيهات وسجل للصلاة. ويمكن أيضًا استيراد ملف CSV ([صيغة الملف](docs/prayer-file-format.md)).

### لقطات الشاشة

> ستُضاف قريبًا في `docs/screenshots/`:

- [ ] المهام (عرض اللوحة)
- [ ] التقويم الأسبوعي مع الصلوات
- [ ] النشاطات (تتبّع الوقت)
- [ ] جلسة تركيز ومراجعتها
- [ ] الحظر وأنواع الأقفال
- [ ] الصلاة وسجلها

### التنزيل

| المنصة | الرابط | الحالة |
|---|---|---|
| macOS 14 أو أحدث | [Waqti-macOS.zip](https://github.com/aminellkadaoui/waqti/releases/latest/download/Waqti-macOS.zip) | يعمل |
| Windows x64 | [Waqti-Windows-x64.zip](https://github.com/aminellkadaoui/waqti/releases/latest/download/Waqti-Windows-x64.zip) | قيد التطوير |
| iPhone (تطبيق مرافق) | [ابنِه من الشيفرة](ios/README.md) | نسخة تجريبية |

**أول تشغيل على الماك:** التطبيق غير موثّق (notarized) لدى Apple. انقر عليه بالزر الأيمن ثم اختر **فتح**.
**أول تشغيل على ويندوز:** إذا ظهرت نافذة SmartScreen، اضغط **More info** ثم **Run anyway**.

### البناء من الشيفرة

**macOS** (يتطلب macOS 14 وأدوات Xcode لسطر الأوامر، Swift 6، دون حساب مطوّر مدفوع):

```bash
swift test
./scripts/build-app.sh release
open build/Waqti.app
```

**Windows**: راجع [windows/README.md](windows/README.md).
**iPhone**: راجع [ios/README.md](ios/README.md).

### الخصوصية

- كل البيانات ملفات على جهازك (على الماك في `~/Library/Application Support/Waqt`).
- لا خادم، ولا حساب، ولا إحصاءات استخدام، ولا ذكاء اصطناعي داخل التطبيق.
- الاتصال الوحيد بالإنترنت: جلب صفحة مواقيت مدينتك من yabiladi، وأيقونات المواقع من المواقع نفسها.
- حظر المواقع على الماك يستخدم خدمة نظام صغيرة تكتب في `/etc/hosts`، وتُثبَّت بكلمة سر الجهاز مرة واحدة.

### اللغات

العربية (الأساس)، والإنجليزية، والفرنسية، والإسبانية.

**إضافة لغة أو تصحيح ترجمة:**

1. أضف عمودًا للغة (أو صحّح النص) في `scripts/localization/translations.py`. المفاتيح هي النصوص العربية كما في الشيفرة.
2. شغّل `python3 scripts/localization/generate.py` لكتابة ملفات `Resources/Localization/<lang>.lproj/Localizable.strings`.
3. شغّل `swift build` ثم `python3 scripts/localization/check.py` للتأكد من أن لا نص بلا ترجمة.
4. للغة جديدة: أضف رمزها أيضًا في `generate.py` و`AppLanguage.swift` و`scripts/build-app.sh` و`CFBundleLocalizations` في `Resources/Info.plist`.

### خارطة الطريق

تتحدد الأولويات بآراء المستخدمين. أرسل اقتراحك أو صوّت على البلاغات الموجودة في [Issues](https://github.com/aminellkadaoui/waqti/issues). ومن الأعمال الجارية: نسخة ويندوز، والتطبيق المرافق للآيفون، وإضافة للمتصفح لحظر أجزاء من المواقع.

### المساهمة

نرحّب بالمساهمات: إصلاح الأخطاء، والترجمة، والمزايا. اقرأ [CONTRIBUTING.md](CONTRIBUTING.md). المستودع مجهّز لوكلاء البرمجة مثل Claude Code عبر [CLAUDE.md](CLAUDE.md) و[AGENTS.md](AGENTS.md).

### رأيك

افتح [بلاغًا على GitHub](https://github.com/aminellkadaoui/waqti/issues/new/choose) واختر «رأيك» أو «خطأ» أو «اقتراح ميزة».

### الرخصة

MIT. راجع [LICENSE](LICENSE).

</div>

---

## English

### What is Waqti?

Waqti («وقتي», “my time”) is a free, open-source (MIT) app that runs only on your device: no server, no account, no AI inside the app. It brings together:

- **Tasks**: a Notion-style database with list, table and board views, filters, sorting, search, templates, a side-peek page per task with notes and a checklist, and import from a Notion CSV export.
- **Calendar**: your real calendars through the system calendar, both ways (week view; create, edit and delete events), with prayers and blocking times on top.
- **Page-level blocking and per-session block lists:** block Instagram's feed and Reels tab or YouTube Shorts while profiles and links people send you stay open. Pick the «Block list» when you start each session, or make one with any AI. Needs the [browser extension](browser-extension/README.md) (Brave/Chrome/Edge: `brave://extensions` › Developer mode › Load unpacked).
- **Automatic time tracking**: the app in front of you, the window title, the browser site with its favicon, and time away from the computer. Projects from your calendars, a “What did you do?” prompt when you return, and stats and reports you can export (CSV and HTML).
- **Focus sessions**: you define what counts as work in each session: apps, sites, parts of sites (Instagram search is work, Reels is not) and project keywords. A short review closes the session. Work definitions can be attached to calendar events.
- **Website and app blocking**: block lists that run always, on a weekly schedule or during calendar events, with breaks (Pomodoro or a daily allowance), a pause at prayer time, six lock types and a freeze screen.
- **Prayer times**: the official times of Morocco’s Ministry of Habous and Islamic Affairs, from your city’s yabiladi link, refreshed automatically, shown in the calendar as get-ready time followed by prayer time, with notifications and a prayer log. A CSV file can also be imported ([file format](docs/prayer-file-format.md)).

### Screenshots

> Coming soon in `docs/screenshots/`:

- [ ] Tasks (board view)
- [ ] Week calendar with prayers
- [ ] Activities (time tracking)
- [ ] A focus session and its review
- [ ] Blocking and lock types
- [ ] Prayer and the prayer log

### Download

| Platform | Link | State |
|---|---|---|
| macOS 14 or later | [Waqti-macOS.zip](https://github.com/aminellkadaoui/waqti/releases/latest/download/Waqti-macOS.zip) | working |
| Windows x64 | [Waqti-Windows-x64.zip](https://github.com/aminellkadaoui/waqti/releases/latest/download/Waqti-Windows-x64.zip) | in progress |
| iPhone (companion) | [build from source](ios/README.md) | test build |

**First launch on macOS:** the app is not notarized. Right-click it and choose **Open**.
**First launch on Windows:** if SmartScreen appears, click **More info**, then **Run anyway**.

### Build from source

**macOS** (macOS 14+, Xcode command-line tools, Swift 6; no paid developer account):

```bash
swift test
./scripts/build-app.sh release
open build/Waqti.app
```

**Windows**: see [windows/README.md](windows/README.md).
**iPhone**: see [ios/README.md](ios/README.md).

### Privacy

- All data is files on your device (on the Mac: `~/Library/Application Support/Waqt`).
- No server, no account, no analytics, no AI inside the app.
- The only network use: fetching your city’s prayer-times page from yabiladi, and site favicons from the sites themselves.
- Website blocking on the Mac uses a small system service that writes `/etc/hosts`; installing it asks for your Mac password once.

### Languages

Arabic (source), English, French and Spanish.

**Add a language or fix a translation:**

1. Add a column for the language (or fix the text) in `scripts/localization/translations.py`. Keys are the Arabic strings exactly as they appear in the code.
2. Run `python3 scripts/localization/generate.py` to write `Resources/Localization/<lang>.lproj/Localizable.strings`.
3. Run `swift build`, then `python3 scripts/localization/check.py` to confirm no string is left untranslated.
4. For a new language, also add its code in `generate.py`, `AppLanguage.swift`, `scripts/build-app.sh` and `CFBundleLocalizations` in `Resources/Info.plist`.

### Roadmap

Priorities are set by user feedback. Send ideas or upvote existing ones in [Issues](https://github.com/aminellkadaoui/waqti/issues). Work in progress: the Windows app, the iPhone companion, and a browser extension for blocking parts of sites.

### Contributing

Bug fixes, translations and features are welcome. Read [CONTRIBUTING.md](CONTRIBUTING.md). The repository is set up for coding agents such as Claude Code through [CLAUDE.md](CLAUDE.md) and [AGENTS.md](AGENTS.md).

### Feedback

Open a [GitHub issue](https://github.com/aminellkadaoui/waqti/issues/new/choose) and pick Feedback, Bug or Feature request.

### License

MIT. See [LICENSE](LICENSE).
