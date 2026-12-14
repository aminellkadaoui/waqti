// Waqti for the browser — background worker.
// Asks the Waqti app on this computer (127.0.0.1 only, never the internet) which page rules are on now,
// and keeps the answer in chrome.storage.local for the tabs. Nothing else is sent or stored.
const RULES_URL = 'http://127.0.0.1:47615/v1/rules';
// Only a count goes back: «one blocked page was opened» (for «محاولات اليوم»), never the address.
const BLOCKED_URL = 'http://127.0.0.1:47615/v1/blocked';
let lastFetch = 0;
let inflight = null;

async function refresh(force) {
  if (!force && Date.now() - lastFetch < 3000) return;
  if (inflight) return inflight;
  inflight = (async () => {
    let state;
    try {
      const ctl = new AbortController();
      const timer = setTimeout(() => ctl.abort(), 2500);
      const r = await fetch(RULES_URL, { cache: 'no-store', headers: { 'X-Waqti-Extension': '1' }, signal: ctl.signal });
      clearTimeout(timer);
      const j = await r.json();
      state = { connected: true, active: !!j.active, name: j.name || '', ends_at: j.ends_at || null, rules: j.rules || {} };
    } catch (e) {
      // Waqti is closed: nothing is blocked by the extension (the app's own blocking still works).
      state = { connected: false, active: false, name: '', ends_at: null, rules: {} };
    }
    lastFetch = Date.now();
    const old = (await chrome.storage.local.get('waqti')).waqti;
    if (JSON.stringify(old) !== JSON.stringify(state)) await chrome.storage.local.set({ waqti: state });
    await chrome.storage.local.set({ waqtiChecked: lastFetch });
  })();
  try { await inflight; } finally { inflight = null; }
}

function ensureAlarm() {
  chrome.alarms.get('poll', (a) => { if (!a) chrome.alarms.create('poll', { periodInMinutes: 0.5 }); });
}

chrome.runtime.onInstalled.addListener(() => { ensureAlarm(); refresh(true); });
chrome.runtime.onStartup.addListener(() => { ensureAlarm(); refresh(true); });
chrome.alarms.onAlarm.addListener(() => refresh(true));
// «Opened from outside», per tab: the first Instagram reel/post a tab lands on after being somewhere else
// (or nowhere: a new tab from an app or a message). Instagram sometimes reloads the page to move /reel/ID to
// /reels/ID, and that second load has an instagram.com referrer, so the page alone can't tell it came from a
// link. Only the tab's last address is kept (in memory for this browser session), never sent anywhere.
importScripts('rules.js');
const R = globalThis.WaqtiRules;
function isInstagram(u) { try { return /(^|\.)instagram\.com$/.test(new URL(u).hostname); } catch (e) { return false; } }
async function navigated(tabId, url) {
  const key = 'tab' + tabId;
  const t = (await chrome.storage.session.get(key))[key] || { last: '', alias: null };
  if (!isInstagram(t.last)) t.alias = isInstagram(url) && R && R.pageAlias ? R.pageAlias(url) : null;
  t.last = url;
  await chrome.storage.session.set({ [key]: t });
  return t.alias;
}
chrome.tabs && chrome.tabs.onRemoved && chrome.tabs.onRemoved.addListener((id) => chrome.storage.session.remove('tab' + id));

chrome.runtime.onMessage.addListener((msg, _sender, reply) => {
  if (msg && msg.t === 'nav' && _sender.tab) {
    navigated(_sender.tab.id, String(msg.url || '')).then((alias) => reply({ alias })).catch(() => reply({ alias: null }));
    return true;
  }
  if (msg && msg.t === 'blocked') {
    fetch(BLOCKED_URL, { cache: 'no-store', headers: { 'X-Waqti-Extension': '1' } }).catch(() => {});
    return false;
  }
  if (msg && msg.t === 'poll') {
    refresh(!!msg.force).then(() => reply({ ok: true }));
    return true;
  }
  return false;
});
ensureAlarm();
