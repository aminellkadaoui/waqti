#!/usr/bin/env python3
"""Converts the Mac app's interface strings into JSON for the Windows app.

Reads   Resources/Localization/<lang>.lproj/Localizable.strings   (keys = Arabic source strings, Swift placeholders)
plus    windows/tools/windows_strings.py                          (strings only the Windows app uses, and Windows
                                                                    wording for keys whose Mac translation says "Mac")
Writes  windows/src/Waqti.Core/Strings/<lang>.json                 (embedded in Waqti.Core, read by L.cs)

Run it again whenever the Mac strings change:   python3 windows/tools/strings_to_json.py
Add --check to also list L.T("…") keys used in the C# code that have no translation."""
import json, os, re, sys

HERE = os.path.dirname(os.path.abspath(__file__))
WIN = os.path.dirname(HERE)
ROOT = os.path.dirname(WIN)
SRC = os.path.join(ROOT, "Resources", "Localization")
OUT = os.path.join(WIN, "src", "Waqti.Core", "Strings")
LANGS = ["ar", "en", "fr", "es"]

sys.path.insert(0, HERE)
from windows_strings import EXTRA, OVERRIDE  # noqa: E402
import glob, importlib  # noqa: E402

# More Windows-only rows can live in windows_strings_<area>.py files (each defines EXTRA).
for _p in sorted(glob.glob(os.path.join(HERE, "windows_strings_*.py"))):
    EXTRA = EXTRA + importlib.import_module(os.path.basename(_p)[:-3]).EXTRA

MAC = re.compile(r"\bMac\b")
LINE = re.compile(r'^\s*"((?:[^"\\]|\\.)*)"\s*=\s*"((?:[^"\\]|\\.)*)"\s*;\s*$')


def unescape(s):
    out, i = [], 0
    while i < len(s):
        c = s[i]
        if c == "\\" and i + 1 < len(s):
            n = s[i + 1]
            out.append({"n": "\n", "t": "\t", "r": "\r", '"': '"', "\\": "\\"}.get(n, n))
            i += 2
        else:
            out.append(c)
            i += 1
    return "".join(out)


def read_strings(path):
    table = {}
    with open(path, encoding="utf-8") as f:
        for line in f:
            m = LINE.match(line)
            if m:
                table[unescape(m.group(1))] = unescape(m.group(2))
    return table


def main():
    os.makedirs(OUT, exist_ok=True)
    tables = {}
    for i, lang in enumerate(LANGS):
        t = read_strings(os.path.join(SRC, f"{lang}.lproj", "Localizable.strings"))
        if lang != "ar":
            # The Mac translations say "Mac" for "the computer" (الجهاز): on Windows it is a PC.
            t = {k: MAC.sub("PC", v) for k, v in t.items()}
        for row in EXTRA:
            t[row[0]] = row[0] if lang == "ar" else row[i]
        for key, values in OVERRIDE.items():
            if lang != "ar" and key in t:
                t[key] = values[i - 1]
        tables[lang] = t
        with open(os.path.join(OUT, f"{lang}.json"), "w", encoding="utf-8") as f:
            json.dump(dict(sorted(t.items())), f, ensure_ascii=False, indent=0)
            f.write("\n")
        print(f"{lang}: {len(t)} strings")

    if "--check" in sys.argv:
        used = set()
        rx = re.compile(r'L\.T\(\s*"((?:[^"\\]|\\.)*)"')
        for d, _, files in os.walk(os.path.join(WIN, "src")):
            for fn in files:
                if fn.endswith(".cs"):
                    with open(os.path.join(d, fn), encoding="utf-8") as f:
                        for m in rx.finditer(f.read()):
                            used.add(bytes(m.group(1), "utf-8").decode("unicode_escape").encode("latin-1").decode("utf-8"))
        missing = sorted(k for k in used if k not in tables["en"])
        print(f"\n{len(used)} keys used in C#, {len(missing)} without a translation:")
        for k in missing:
            print("  " + k.replace("\n", "\\n"))
        return 1 if missing else 0
    return 0


if __name__ == "__main__":
    sys.exit(main())
