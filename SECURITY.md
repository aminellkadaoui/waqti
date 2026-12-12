# Security · الأمان

<div dir="rtl">

إذا وجدت ثغرة أمنية فلا تفتح بلاغًا عامًا. أبلغنا بشكل خاص عبر [Report a vulnerability](https://github.com/aminellkadaoui/waqti/security/advisories/new) في تبويب Security على GitHub.

</div>

Please **do not open a public issue** for security problems.

Report privately through GitHub private vulnerability reporting: [Security › Report a vulnerability](https://github.com/aminellkadaoui/waqti/security/advisories/new). Include the platform, version and steps to reproduce. You will get a reply within 7 days.

Areas that matter most:

- The macOS website-blocking service (`--blocker-daemon`), which runs as root via launchd and edits `/etc/hosts`.
- Parsing of imported files (prayer CSV, Notion CSV) and the fetched yabiladi page.
- Anything that could send local data off the device.

Only the latest release is supported.
