#!/usr/bin/env python3
"""Lists app keys (from the *.stringsdata of the last `swift build`) that have text but no row in translations.py.
Writes them to untranslated-keys.txt (one JSON-quoted key per line) and prints the count."""
import glob, json, os, re, sys
HERE = os.path.dirname(os.path.abspath(__file__)); sys.path.insert(0, HERE)
from translations import T
ROOT = os.path.join(HERE, "..", "..")
files = glob.glob(os.path.join(ROOT, ".build/out/Intermediates.noindex/Waqt.build/Debug/Waqt-p.build/Objects-normal/arm64/*.stringsdata"))
if not files: sys.exit("No .stringsdata found: run `swift build` first.")
keys = set()
for f in files:
    for table in json.load(open(f, encoding="utf-8")).get("tables", {}).values():
        keys.update(e["key"] for e in table)
# Keys with no letters (pure placeholders/punctuation like "%@ · %@") need no translation.
missing = sorted(k for k in keys - {r[0] for r in T} if any(c.isalpha() for c in re.sub(r"%(\d+\$)?(lld|@)", "", k)))
with open(os.path.join(HERE, "untranslated-keys.txt"), "w", encoding="utf-8") as out:
    out.writelines(json.dumps(k, ensure_ascii=False) + "\n" for k in missing)
unused = len({r[0] for r in T} - keys)
print(f"{len(keys)} keys in app, {len(missing)} untranslated, {unused} rows not used by the app")
