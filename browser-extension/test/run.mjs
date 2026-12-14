// node browser-extension/test/run.mjs — runs the shared rule cases against rules.js.
import { createRequire } from 'node:module';
import { readFileSync } from 'node:fs';
const require = createRequire(import.meta.url);
const R = require('../rules.js');
const v = JSON.parse(readFileSync(new URL('./vectors.json', import.meta.url), 'utf8'));
let fail = 0, n = 0;
for (const g of v.groups) {
  for (const c of g.cases) {
    n++;
    const d = R.decide(c.url, !!c.outside, g.rules, c.title);
    if (d.blocked !== c.blocked) { fail++; console.error(`FAIL [${g.name}] ${c.url} outside=${!!c.outside}: got blocked=${d.blocked}`); }
  }
}
if (!R.sameSite('m.youtube.com', 'www.youtube.com') || R.sameSite('google.com', 'youtube.com')) { fail++; console.error('FAIL sameSite'); }
if (!R.hideCSS('www.youtube.com', { hide_recommendations: ['youtube.com'] }).includes('#related')) { fail++; console.error('FAIL hideCSS'); }
if (R.pageAlias("https://www.instagram.com/reels/AbC/") !== R.pageAlias("https://www.instagram.com/someone/reel/AbC/") || R.pageAlias("https://www.instagram.com/reels/") !== null || R.pageAlias("https://youtube.com/watch?v=x") !== null) { fail++; console.error("FAIL pageAlias"); }
if (!R.outsideAddress("https://www.instagram.com/reels/AbC/").includes("/reel/abc/") || R.outsideAddress("https://www.instagram.com/reels/") !== "https://www.instagram.com/reels/") { fail++; console.error("FAIL outsideAddress"); }
console.log(`${n - fail + (fail ? 0 : 0)}/${n} cases ok${fail ? `, ${fail} failed` : ''}`);
process.exit(fail ? 1 : 0);
