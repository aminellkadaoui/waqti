# Block list file (`.json`)

Used by «أنشئ قائمة بمساعدة الذكاء الاصطناعي» (upload) and «تصدير ملف…» (export). Read by `Sources/Waqt/Blocking/BlockListFile.swift`.

```json
{
  "format": "waqti-block-list",
  "version": 1,
  "name": "السكربتات",
  "block": ["instagram.com/$", "instagram.com/reels", "youtube.com/shorts", "tiktok.com"],
  "allow": ["instagram.com/*", "instagram.com/p/*"],
  "allow_from_outside": ["youtube.com/watch"],
  "hide_recommendations": ["youtube.com"],
  "apps": [{"name": "Discord", "bundle_id": "com.hnc.Discord"}, {"name": "WhatsApp"}]
}
```

- `format`, `name` are required; every other key is optional. Text around the JSON and ``` fences are ignored.
- Addresses: `site.com` = whole site and subdomains; `site.com/path` = that page and everything under it; `*` = one path part with any name; a final `$` = only that exact page. Scheme, `www.`, query and case are ignored.
- The most specific matching rule wins (named part 2, `*` 1, `$` +1, whole site 0); on a tie, allow wins.
- `allow_from_outside`: allowed only when the page was opened from a link outside the site (or typed), blocked when reached from inside it.
- `hide_recommendations`: supported for `youtube.com` (sidebar, end screen, Shorts shelves, home grid).
- `apps`: `bundle_id` is optional; without it the app is looked up by name in `/Applications`, `/System/Applications`, `~/Applications`. Apps not found are listed and skipped.
- Uploading a list whose name already exists updates its sites, rules and apps and keeps its schedule, break and lock.
