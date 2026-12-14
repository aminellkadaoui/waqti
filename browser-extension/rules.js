// Waqti page rules. Must decide exactly like Sources/Waqt/Blocking/WebRules.swift:
// both run the shared cases in test/vectors.json (swift test / node test/run.mjs).
//
// Pattern: "host" (whole site + subdomains) or "host/path":
//   path = that page and everything under it; "*" = one path part; final "$" = that exact page only.
// The most specific matching rule wins (named part 2, "*" 1, "$" +1, whole site 0); on a tie, allow wins.
// "*" alone = every website (whole-site level). keywords: a page whose address or title contains one is
// blocked at whole-site level, so any allow rule for that page wins.
(function (root) {
  'use strict';

  function parse(raw) {
    var s = String(raw || '').trim().toLowerCase();
    if (s === '*') return { host: '*', parts: null, exact: false };
    if (s.indexOf('https://') === 0) s = s.slice(8);
    else if (s.indexOf('http://') === 0) s = s.slice(7);
    if (s.indexOf('www.') === 0) s = s.slice(4);
    var q = s.search(/[?#]/);
    if (q >= 0) s = s.slice(0, q);
    var slash = s.indexOf('/');
    var host = slash >= 0 ? s.slice(0, slash) : s;
    if (!host || host.indexOf('.') < 0 || host.indexOf(' ') >= 0 || host.indexOf('*') >= 0) return null;
    if (slash < 0) return { host: host, parts: null, exact: false };
    var path = s.slice(slash + 1);
    var exact = false;
    if (path.slice(-1) === '$') { exact = true; path = path.slice(0, -1); }
    var parts = path.split('/').filter(function (p) { return p.length > 0; });
    if (parts.length === 0 && !exact) return { host: host, parts: null, exact: false };
    return { host: host, parts: parts, exact: exact };
  }

  function specificity(p) {
    var n = 0;
    (p.parts || []).forEach(function (x) { n += x === '*' ? 1 : 2; });
    return n + (p.exact ? 1 : 0);
  }

  function split(url) {
    var u;
    try { u = new URL(url); } catch (e) { return null; }
    if (!u.hostname) return null;
    var host = u.hostname.toLowerCase();
    if (host.indexOf('www.') === 0) host = host.slice(4);
    var parts = u.pathname.toLowerCase().split('/').filter(function (p) { return p.length > 0; });
    return { host: host, parts: parts };
  }

  function hostMatches(h, ruleHost) {
    return ruleHost === '*' || h === ruleHost || h.slice(-(ruleHost.length + 1)) === '.' + ruleHost;
  }

  function matches(p, host, parts) {
    if (!hostMatches(host, p.host)) return false;
    if (!p.parts) return true;
    if (p.exact ? parts.length !== p.parts.length : parts.length < p.parts.length) return false;
    for (var i = 0; i < p.parts.length; i++) {
      if (p.parts[i] !== '*' && p.parts[i] !== parts[i]) return false;
    }
    return true;
  }

  function keyword(raw) {
    var k = String(raw || '').trim().replace(/^\*+|\*+$/g, '').toLowerCase();
    return k.length >= 2 ? k : null;
  }

  function keywordHit(text, list) {
    var t = String(text || '').toLowerCase();
    for (var i = 0; i < (list || []).length; i++) {
      var k = keyword(list[i]);
      if (k && t.indexOf(k) >= 0) return list[i];
    }
    return null;
  }

  /// rules: {block, allow, allow_from_outside, hide_recommendations, keywords}. Returns {blocked, rule}.
  function decide(url, fromOutside, rules, title) {
    var at = split(url);
    if (!at || !rules) return { blocked: false, rule: null };
    var best = null;
    function consider(list, allows) {
      (list || []).forEach(function (r) {
        var p = parse(r);
        if (!p || !matches(p, at.host, at.parts)) return;
        var c = { score: specificity(p), allows: allows, rule: r };
        if (!best || c.score > best.score || (c.score === best.score && c.allows && !best.allows)) best = c;
      });
    }
    consider(rules.block, false);
    consider(rules.allow, true);
    consider(rules.allow_from_outside, !!fromOutside);
    if (!best) {
      var decoded = url;
      try { decoded = decodeURIComponent(url); } catch (e) { decoded = url; }
      var k = keywordHit(decoded, rules.keywords) || (title ? keywordHit(title, rules.keywords) : null);
      if (k) best = { score: 0, allows: false, rule: k };
    }
    if (!best || best.allows) return { blocked: false, rule: null };
    return { blocked: true, rule: best.rule };
  }

  /// Same site (for "opened from outside"): m.youtube.com and youtube.com are one site.
  function sameSite(a, b) {
    function base(h) { return String(h || '').toLowerCase().replace(/^www\./, '').split('.').slice(-2).join('.'); }
    return base(a) === base(b);
  }

  /// CSS that hides recommendations, per supported site.
  var HIDE_CSS = {
    'youtube.com': [
      '#related', 'ytd-watch-next-secondary-results-renderer', '.ytp-endscreen-content', '.ytp-ce-element',
      '.ytp-autonav-endscreen-countdown-overlay', '.html5-endscreen', '.ytp-endscreen-previous', '.ytp-endscreen-next',
      'ytd-reel-shelf-renderer', 'ytd-rich-section-renderer', 'ytd-browse[page-subtype="home"] ytd-rich-grid-renderer',
      'ytd-shorts', '#shorts-container'
    ].join(',\n') + ' { display: none !important; }'
  };

  function hideCSS(host, rules) {
    var out = [];
    var h = String(host || '').toLowerCase().replace(/^www\./, '');
    (rules && rules.hide_recommendations || []).forEach(function (r) {
      var p = parse(r);
      if (p && hostMatches(h, p.host) && HIDE_CSS[p.host]) out.push(HIDE_CSS[p.host]);
    });
    return out.join('\n');
  }

  /// One page, several addresses: Instagram shows a post/reel at /reel/ID, /reels/ID, /p/ID or /user/reel/ID
  /// (a logged-in browser moves /reel/ID to /reels/ID right after it opens). Returns "instagram.com/post/ID"
  /// for those, else null. Used to keep «opened from outside» on the same post when the site rewrites its address.
  function pageAlias(url) {
    var at = split(url);
    if (!at || !hostMatches(at.host, 'instagram.com')) return null;
    var p = at.parts, kinds = { reel: 1, reels: 1, p: 1, tv: 1 };
    if (p.length >= 2 && kinds[p[0]]) return 'instagram.com/post/' + p[1];
    if (p.length >= 3 && kinds[p[1]]) return 'instagram.com/post/' + p[2];
    return null;
  }

  /// The address a page opened from outside is judged by: Instagram's /reels/ID (the Reels tab showing one reel,
  /// where a logged-in browser lands even from a /reel/ID link) counts as that reel's own page /reel/ID.
  function outsideAddress(url) {
    var at = split(url);
    if (!at || !hostMatches(at.host, 'instagram.com') || at.parts.length < 2 || at.parts[0] !== 'reels') return url;
    return 'https://www.instagram.com/reel/' + at.parts[1] + '/';
  }

  var api = { parse: parse, specificity: specificity, matches: matches, decide: decide, sameSite: sameSite, hideCSS: hideCSS, pageAlias: pageAlias, outsideAddress: outsideAddress };
  root.WaqtiRules = api;
  if (typeof module !== 'undefined' && module.exports) module.exports = api;
})(typeof globalThis !== 'undefined' ? globalThis : this);
