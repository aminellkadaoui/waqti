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
  "keywords": ["poker"],
  "apps": [{"name": "Discord", "bundle_id": "com.hnc.Discord"}, {"name": "WhatsApp"}]
}
```

- `format`, `name` are required; every other key is optional. Text around the JSON and ``` fences are ignored.
- Addresses: `site.com` = whole site and subdomains; `site.com/path` = that page and everything under it; `*` = one path part with any name; a final `$` = only that exact page. Scheme, `www.`, query and case are ignored.
- The most specific matching rule wins (named part 2, `*` 1, `$` +1, whole site 0); on a tie, allow wins.
- `allow_from_outside`: allowed only when the page was opened from a link outside the site (or typed), blocked when reached from inside it.
- `hide_recommendations`: supported for `youtube.com` (sidebar, end screen, Shorts shelves, home grid).
- `keywords` (optional): words of 2+ letters; a page whose address or tab title contains one is blocked (at whole-site level, so any `allow` rule for that page wins), and on the Mac a non-browser window whose title contains one is hidden.
- `"*"` alone in `block` = the whole internet; `allow` then lists the only sites that stay open. In `blocks.json` this is the optional `blockAllWeb: true` flag (not a `sites` entry), so apps that ignore it never write `*` to a hosts file.
- `*.site.com` is read as `site.com` (a site always includes its subdomains).
- `apps`: `bundle_id` is optional; without it the app is looked up by name in `/Applications`, `/System/Applications`, `~/Applications`. Apps not found are listed and skipped.
- Uploading a list whose name already exists updates its sites, rules and apps and keeps its schedule, break and lock.

## Locks and schedule in `blocks.json` (for the Windows app)

The `.json` list file above never carries a lock. The app's own `blocks.json` (`[BlockList]`) does, in `lock` and `schedule`. Newer keys are all **optional**; an app that doesn't know them keeps working with the old ones.

`schedule.startAt` (optional, seconds since 2001 as `JSONEncoder` writes `Date`): «يبدأ بعد وقت معيّن». With `mode: "always"`, the block waits until this time, then stays on. Older apps start the block at once (stricter).

`lock.kind` may now also be one of these six values. An app that doesn't support one must treat the block as **locked until the challenge is met** (like `randomText`), never as unlocked:

| `kind` | Optional keys | Opens when |
|---|---|---|
| `math` | `mathLevel` (`easy` / `medium` / `hard`, default `medium`), `mathCount` (default 5) | the user solves `mathCount` problems in a row; any mistake starts again with new problems; no paste. Easy: `a ± b`, 2-digit. Medium: `a × b` (12–99) or `a ± b` 3-digit. Hard: `(a × b) ± c` or `a ÷ b` with a whole result |
| `otherPassword` | `passwordHash` (hex), `passwordSalt` (hex, 16 bytes), `passwordRounds` (150000) | someone types the password set by another person: PBKDF2-HMAC-SHA256 of the NFC-normalized UTF-8 password, 32 bytes, compared in constant time. The password itself is never stored |
| `usbKey` | `usbSerial`, `usbName` | the USB device with that serial number (the user's phone or any USB stick) is connected (Mac: IOKit `USB Serial Number`) |
| `qrCode` | `qrToken` (32 hex characters) | the paired iPhone scans the printed QR code `waqti-unlock:<qrToken>` and sends `POST /v1/unlock` (`ios/SYNC.md`); the block opens for 15 minutes |
| `reason` | `reasonWords` (default 20) | the user types a reason of at least `reasonWords` words (2+ letters each), no paste; each reason is appended to `unlock-reasons.json` (`[{id, date, block, text}]`), shown as «أسبابك السابقة» |
| `prayer` | — | the first prayer (not sunrise) after `lockedAt` is marked prayed (`true`) in `prayer-log.json` |

`icon` (optional) on a list: the SF Symbol of its template card (`doc.text`, `film`, `magnifyingglass`, `book`…); other platforms may ignore it.

A locked block may only get stricter (`Tightening`): a harder math level or more problems, more words, the same password / USB serial / QR token, and an earlier (never later) `startAt`.
