#!/usr/bin/env python3
"""Synthesises Waqti's own notification sounds (no recordings, no third-party audio: free to ship).

Writes Resources/Sounds/*.wav (44.1 kHz, 16-bit, mono). Run again after changing a recipe:
    python3 scripts/sounds/make-sounds.py
Each sound is a few soft bell tones: sine partials with a quick attack and an exponential decay.
"""
import math
import os
import struct
import wave

RATE = 44100
OUT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "..", "Resources", "Sounds")

# (ratio, relative level, decay seconds): a warm bell; the upper partials die out quickly.
BELL = [(1.0, 1.0, 1.0), (2.0, 0.35, 0.45), (3.0, 0.12, 0.25), (4.2, 0.05, 0.15)]


def tone(freq, start, dur, level, length, partials=BELL, decay_scale=1.0):
    """Returns (start sample, samples) of one bell note."""
    n = int(dur * RATE)
    out = []
    attack = int(0.006 * RATE)
    for i in range(n):
        t = i / RATE
        v = 0.0
        for ratio, lvl, dec in partials:
            v += lvl * math.exp(-t / (dec * decay_scale)) * math.sin(2 * math.pi * freq * ratio * t)
        env = min(1.0, i / attack) if attack else 1.0
        tail = min(1.0, (n - i) / (0.04 * RATE))  # 40 ms fade at the very end: no click
        out.append(v * env * tail * level)
    return int(start * RATE), out


def render(name, notes, length, peak_db):
    buf = [0.0] * int(length * RATE)
    for freq, start, dur, level, scale in notes:
        s, samples = tone(freq, start, dur, level, length, decay_scale=scale)
        for i, v in enumerate(samples):
            if s + i < len(buf):
                buf[s + i] += v
    peak = max(abs(v) for v in buf) or 1.0
    gain = (10 ** (peak_db / 20)) / peak
    os.makedirs(OUT, exist_ok=True)
    path = os.path.join(OUT, name + ".wav")
    with wave.open(path, "wb") as w:
        w.setnchannels(1)
        w.setsampwidth(2)
        w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(max(-1, min(1, v * gain)) * 32767)) for v in buf))
    print("wrote", os.path.relpath(path), f"{length:.1f}s")


# «جرس ناعم»: one soft bell (G5) with a quiet fifth above, for getting ready before the adhan.
render("waqti-soft-bell", [(783.99, 0.0, 1.6, 1.0, 1.0), (1174.66, 0.0, 1.2, 0.25, 0.7)], 1.7, -6)
# «تنبيه هادئ»: two short gentle notes going up (E6 → A6), for everyday notices.
render("waqti-calm", [(1318.51, 0.0, 0.5, 0.8, 0.35), (1760.0, 0.12, 0.6, 0.7, 0.4)], 0.75, -8)
# «نغمة الأذان القصيرة»: a calm rising three-note chime (D5 G5 B5), noticeable but not harsh.
render("waqti-adhan-chime", [(587.33, 0.0, 1.6, 1.0, 1.1), (783.99, 0.32, 1.6, 0.95, 1.1), (987.77, 0.64, 2.0, 0.9, 1.3)], 2.7, -3)
