// Waqti for the browser — runs in every page. Decides block/allow for the page's address with the
// rules from the app (rules.js), on load and on every address change of single-page sites
// (Instagram, YouTube change the address without loading a new page).
(() => {
  const R = globalThis.WaqtiRules;
  if (!R || !/^https?:$/.test(location.protocol)) return;

  // «Opened from outside»: this page was loaded with no referrer (a link from an app or a message,
  // the address bar) or from another site's link. Only that first address counts as outside;
  // moving on inside the site (YouTube's next video) does not.
  const key = (u) => {
    const alias = R.pageAlias ? R.pageAlias(u) : null;
    if (alias) return alias + '|';
    try {
      const x = new URL(u);
      return x.hostname.replace(/^www\./, '') + x.pathname.replace(/\/+$/, '') + '|' + (x.searchParams.get('v') || '');
    } catch (e) { return ''; }
  };
  let refHost = '';
  try { refHost = document.referrer ? new URL(document.referrer).hostname : ''; } catch (e) { refHost = ''; }
  const outsideKey = (!refHost || !R.sameSite(refHost, location.hostname)) ? key(location.href) : null;
  // The tab's own memory (background.js) catches a reel link whose page Instagram reloaded on itself.
  let tabAlias = null, tabReady = false;
  const fromTab = (u) => !!tabAlias && !!R.pageAlias && R.pageAlias(u) === tabAlias;
  const fromOutside = (u) => (outsideKey !== null && key(u) === outsideKey) || fromTab(u);
  // The address the page was opened at from outside. When the site rewrites it to another address of the
  // same page (Instagram: /reel/ID → /reels/ID), the decision keeps using the opened address, so a reel
  // sent as a link stays open while the next reel in the scroll is checked by its own address.
  const outsideURL = outsideKey !== null ? (R.outsideAddress ? R.outsideAddress(location.href) : location.href) : null;

  let state = null;
  let lastURL = '';
  let styleEl = null;
  let leaving = false;

  function setHideCSS(css) {
    if (css) {
      if (!styleEl) { styleEl = document.createElement('style'); styleEl.id = 'waqti-hide-recommendations'; }
      if (styleEl.textContent !== css) styleEl.textContent = css;
      if (!styleEl.isConnected) (document.head || document.documentElement).appendChild(styleEl);
    } else if (styleEl) {
      styleEl.remove();
    }
  }

  function apply() {
    if (leaving || !state || !tabReady) return;
    const rules = state.active ? state.rules : null;
    setHideCSS(rules ? R.hideCSS(location.hostname, rules) : '');
    if (!rules) return;
    const url = location.href;
    const outside = fromOutside(url);
    const opened = outsideKey !== null && key(url) === outsideKey ? outsideURL : (fromTab(url) && R.outsideAddress ? R.outsideAddress(url) : null);
    const d = R.decide(outside && opened ? opened : url, outside, rules, document.title);
    if (!d.blocked) return;
    leaving = true;
    try { chrome.runtime.sendMessage({ t: 'blocked' }, () => void chrome.runtime.lastError); } catch (e) { /* extension reloaded */ }
    try { document.querySelectorAll('video, audio').forEach((m) => m.pause()); } catch (e) { /* page not ready */ }
    const page = chrome.runtime.getURL('blocked.html') + '#' + encodeURIComponent(JSON.stringify({ u: url, r: d.rule, t: document.title }));
    location.replace(page);
  }

  // The address or the tab title changed (titles matter for keyword rules).
  let lastTitle = '';
  function check() {
    if (location.href === lastURL && document.title === lastTitle) return;
    if (location.href !== lastURL) { try { chrome.runtime.sendMessage({ t: 'nav', url: location.href }, () => void chrome.runtime.lastError); } catch (e) { /* extension reloaded */ } }
    lastURL = location.href;
    lastTitle = document.title;
    apply();
  }

  function poll() {
    try { chrome.runtime.sendMessage({ t: 'poll' }, () => void chrome.runtime.lastError); } catch (e) { /* extension reloaded */ }
  }

  try {
    chrome.storage.local.get('waqti', (o) => { state = (o && o.waqti) || null; lastURL = location.href; apply(); });
    chrome.storage.onChanged.addListener((changes, area) => {
      if (area === 'local' && changes.waqti) { state = changes.waqti.newValue || null; apply(); }
    });
  } catch (e) { return; }
  const ready = () => { if (!tabReady) { tabReady = true; apply(); } };
  try {
    chrome.runtime.sendMessage({ t: 'nav', url: location.href }, (r) => { void chrome.runtime.lastError; tabAlias = (r && r.alias) || null; ready(); });
  } catch (e) { ready(); }
  setTimeout(ready, 700);
  poll();
  setInterval(check, 400);
  setInterval(() => { if (document.visibilityState === 'visible') poll(); }, 5000);
  addEventListener('popstate', check);
  addEventListener('hashchange', check);
  document.addEventListener('DOMContentLoaded', () => { if (styleEl && !styleEl.isConnected) (document.head || document.documentElement).appendChild(styleEl); });
})();
