(() => {
  const t = (k, s) => chrome.i18n.getMessage(k, s) || k;
  document.documentElement.dir = chrome.i18n.getMessage('@@bidi_dir') || 'ltr';
  const $ = (id) => document.getElementById(id);
  $('privacy').textContent = t('privacy');
  function render(s) {
    s = s || {};
    $('dot').className = 'dot' + (s.connected ? ' on' : '');
    $('status').textContent = s.connected ? t('popupConnected') : t('popupNotConnected');
    if (!s.connected) { $('detail').textContent = t('popupOpenApp'); return; }
    if (!s.active) { $('detail').textContent = t('popupNoBlock'); return; }
    const r = s.rules || {};
    const n = (r.block || []).length + (r.allow || []).length + (r.allow_from_outside || []).length;
    $('detail').textContent = t('popupActive', [s.name || '', String(n)]);
  }
  chrome.storage.local.get('waqti', (o) => render(o.waqti));
  chrome.storage.onChanged.addListener((c, a) => { if (a === 'local' && c.waqti) render(c.waqti.newValue); });
  chrome.runtime.sendMessage({ t: 'poll', force: true }, () => void chrome.runtime.lastError);
})();
