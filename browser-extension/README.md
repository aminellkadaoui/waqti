# Waqti · page blocking extension (Brave, Chrome, Edge)

Blocks **parts** of websites during Waqti focus sessions — Instagram's feed, Reels tab, stories, messages and Explore; YouTube's home, Shorts and feed; YouTube suggestions — while keeping what you need open (profiles, a post or reel opened from a link, a YouTube video someone sent you).

- Free, open source, **local only**: it reads the current rules from the Waqti app on the same computer (Mac or Windows) at `http://127.0.0.1:47615/v1/rules`. It sends nothing anywhere and keeps no history. Privacy policy: https://aminellkadaoui.github.io/waqti/privacy.html
- Works on single-page sites: every address change (Instagram, YouTube) is checked, not only page loads.
- A blocked page is replaced by a calm Waqti page: «هذا القسم محظور أثناء التركيز · <list>» with the time left.
- If Waqti is closed, the extension blocks nothing (Waqti's own app and site blocking work without it).

## Install from the Chrome Web Store

**https://chromewebstore.google.com/detail/ojjlhpaaahnjpphjfcnhdeabfklbakbd** — works in Chrome, Brave and Edge.
In the app, **الحظر** starts with «ابدأ الحظر في خطوتين»: 1) install this extension, 2) create a block.
The id lives in one constant per app — `ExtensionBridge.storeID` (`Sources/Waqt/Blocking/ExtensionBridge.swift`) and
`ExtensionBridgeProtocol.StoreId` (`windows/src/Waqti.Core/Blocking/BlockListFile.cs`).
The app's listener accepts any `chrome-extension://` origin (read-only, loopback only), so the store build, an unpacked
copy and Edge/Brave all connect without pairing.

Store package: only the files the browser loads (no `test/`, no README):

```bash
cd browser-extension && zip -r -X ../waqti-extension-$(node -p "require('./manifest.json').version").zip \
  manifest.json background.js content.js rules.js blocked.html blocked.js popup.html popup.js page.css icons _locales
```

## Install (unpacked, developer mode — for development)

1. In Waqti: **الحظر › طريقة التثبيت › أظهر مجلد الإضافة** (the folder is `~/Library/Application Support/Waqt/browser-extension`; you can also use the `Waqti-browser-extension.zip` of a release, unzipped).
2. Open `brave://extensions` (Chrome: `chrome://extensions`, Edge: `edge://extensions`).
3. Turn on **Developer mode** (top right).
4. Click **Load unpacked** and choose the `browser-extension` folder.
5. Keep Waqti open. After a Waqti update, press the reload button ↻ on the extension's card.

The extension's popup shows whether it is connected to Waqti and which list is on.

## Rules

Same syntax as `docs/block-list-format.md`. `rules.js` must decide exactly like `Sources/Waqt/Blocking/WebRules.swift`; both run `test/vectors.json`:

```bash
node browser-extension/test/run.mjs
swift test --filter WebRulesTests
```

## Files

| File | What |
|---|---|
| `manifest.json` | Manifest V3; permissions: `storage` (last rules), `alarms` (poll every 30 s), host `127.0.0.1:47615` (the local app only); content script on `http(s)://*/*` (decides per page) |
| `background.js` | Fetches the rules from Waqti (every 30 s and on page activity), keeps them in `chrome.storage.local` |
| `content.js` | Decides block/allow on load and on every address change; «opened from outside» = no referrer or another site's referrer |
| `rules.js` | Pattern matching (shared with the app's tests) and the YouTube hide CSS |
| `blocked.html/js` | The calm blocked page |
| `popup.html/js` | Connection status |
| `_locales/` | Arabic (default), English, French, Spanish |
