#!/usr/bin/env python3
"""Builds ios/Waqti/Localization/<lang>.lproj/{Localizable,InfoPlist}.strings.

Localizable.strings = the Mac app's file (Resources/Localization/<lang>.lproj) + the iPhone-only
strings from ios_strings.py (keys the Mac file already has are not repeated).
Run it again whenever the Mac translations change:  python3 ios/scripts/build-strings.py
"""
import os
import re
import sys

HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, HERE)
from ios_strings import STRINGS, INFOPLIST  # noqa: E402

IOS = os.path.dirname(HERE)
MAC = os.path.join(os.path.dirname(IOS), "Resources", "Localization")
OUT = os.path.join(IOS, "Waqti", "Localization")
LANGS = ["ar", "en", "fr", "es"]


def esc(s):
    return s.replace("\\", "\\\\").replace('"', '\\"').replace("\n", "\\n")


def keys_of(text):
    return {m.replace('\\"', '"').replace("\\n", "\n").replace("\\\\", "\\")
            for m in re.findall(r'^"((?:[^"\\]|\\.)*)"\s*=', text, re.M)}


for lang in LANGS:
    mac = open(os.path.join(MAC, f"{lang}.lproj", "Localizable.strings"), encoding="utf-8").read()
    have = keys_of(mac)
    lines = [mac.rstrip("\n"), "", "/* iPhone app (ios/scripts/ios_strings.py) */"]
    for key in sorted(STRINGS):
        if key in have:
            continue
        value = key if lang == "ar" else STRINGS[key][lang]
        if lang == "ar":
            # Positional format keys keep their order in Arabic too.
            value = key
        lines.append(f'"{esc(key)}" = "{esc(value)}";')
    d = os.path.join(OUT, f"{lang}.lproj")
    os.makedirs(d, exist_ok=True)
    open(os.path.join(d, "Localizable.strings"), "w", encoding="utf-8").write("\n".join(lines) + "\n")
    info = "\n".join(f'"{k}" = "{esc(v)}";' for k, v in INFOPLIST[lang].items())
    open(os.path.join(d, "InfoPlist.strings"), "w", encoding="utf-8").write(info + "\n")
    print(lang, "ok")
