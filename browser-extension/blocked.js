// The calm page shown instead of a blocked page: which list blocks it and how long is left.
(() => {
  const t = (k, s) => chrome.i18n.getMessage(k, s) || k;
  document.documentElement.dir = chrome.i18n.getMessage('@@bidi_dir') || 'ltr';
  document.documentElement.lang = chrome.i18n.getUILanguage();
  let info = {};
  try { info = JSON.parse(decodeURIComponent(location.hash.slice(1))); } catch (e) { info = {}; }
  const $ = (id) => document.getElementById(id);
  $('title').textContent = t('blockedTitle');
  $('calm').textContent = t('blockedCalm');
  $('back').textContent = t('back');
  $('open').textContent = t('openNow');
  $('endedText').textContent = t('ended');
  if (info.u) { try { const u = new URL(info.u); $('addr').textContent = u.hostname.replace(/^www\./, '') + u.pathname; } catch (e) { /* bad link */ } }
  $('back').onclick = () => { if (history.length > 1) history.back(); else location.replace('about:blank'); };
  $('open').onclick = () => { if (info.u) location.replace(info.u); };

  let state = null;
  function render() {
    const s = state || {};
    $('name').textContent = s.name || '';
    $('sep').hidden = !s.name;
    const stillBlocked = s.active && info.u && WaqtiRules.decide(info.u, false, s.rules, info.t).blocked;
    $('ended').hidden = !!stillBlocked || !info.u;
    $('calm').hidden = !stillBlocked;
    const left = s.ends_at ? Math.max(0, Math.round(s.ends_at - Date.now() / 1000)) : null;
    $('time').hidden = !stillBlocked || left === null;
    $('left').hidden = $('time').hidden;
    if (left !== null) {
      const h = Math.floor(left / 3600), m = Math.floor((left % 3600) / 60), sec = left % 60;
      $('time').textContent = (h ? h + ':' + String(m).padStart(2, '0') : String(m)) + ':' + String(sec).padStart(2, '0');
      $('left').textContent = t('remaining');
    }
  }
  chrome.storage.local.get('waqti', (o) => { state = o.waqti || null; render(); });
  chrome.storage.onChanged.addListener((c, area) => { if (area === 'local' && c.waqti) { state = c.waqti.newValue; render(); } });
  setInterval(render, 1000);
  setInterval(() => chrome.runtime.sendMessage({ t: 'poll' }, () => void chrome.runtime.lastError), 5000);
})();
