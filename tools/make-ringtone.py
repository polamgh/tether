#!/usr/bin/env python3
"""Writes AzadiLink's own ringtone (ios/Tether/Resources/Ringtone.m4a): an original melody on a synthesised marimba.
No samples and no one else's tune, so there is nothing to license. Needs macOS (afconvert)."""
import math, os, struct, subprocess, tempfile, wave

RATE = 44100
STEP = 0.135                      # one eighth note, seconds
OUT = os.path.join(os.path.dirname(__file__), "..", "ios", "Tether", "Resources", "Ringtone.m4a")
# (step, MIDI note, loudness): a rising call, its answer, a rest; then once more with another ending.
TUNE = [(0, 74, .8), (1, 78, .6), (3, 81, .9), (4, 79, .6), (6, 83, 1), (7, 81, .7), (9, 78, .8), (10, 81, .6), (12, 76, .9),
        (16, 74, .8), (17, 78, .6), (19, 81, .9), (20, 86, .8), (22, 85, 1), (23, 81, .7), (25, 83, .8), (26, 79, .6), (28, 81, .9)]
BASS = [(0, 50, .7), (3, 57, .5), (6, 55, .7), (9, 62, .5), (12, 57, .7), (16, 47, .7), (19, 54, .5), (22, 57, .7), (25, 55, .5), (28, 50, .7)]
LENGTH = int(RATE * STEP * 38)    # with a breath before it repeats

mix = [0.0] * LENGTH


def bar(step, note, gain):
    """One struck bar: the fundamental and the two high partials a marimba bar is tuned to, each dying faster."""
    f = 440 * 2 ** ((note - 69) / 12)
    ring = 0.55 * (440 / f) ** 0.5
    start = int(step * STEP * RATE)
    for i in range(min(int(RATE * 1.6), LENGTH - start)):
        t = i / RATE
        attack = min(1, t / 0.002)
        s = math.exp(-t / ring) * math.sin(2 * math.pi * f * t)
        if f * 3.93 < 16000: s += 0.28 * math.exp(-t / (ring * .28)) * math.sin(2 * math.pi * f * 3.93 * t)
        if f * 9.2 < 16000: s += 0.08 * math.exp(-t / (ring * .1)) * math.sin(2 * math.pi * f * 9.2 * t)
        mix[start + i] += gain * attack * s


for n in TUNE: bar(*n)
for s, n, g in BASS: bar(s, n, g * .55)
# A little room: three short echoes.
dry = mix[:]
for ms, g in ((31, .18), (53, .13), (89, .09)):
    d = RATE * ms // 1000
    for i in range(d, LENGTH): mix[i] += g * dry[i - d]
fade = RATE // 20
for i in range(fade): mix[LENGTH - 1 - i] *= i / fade
peak = max(map(abs, mix))

with tempfile.TemporaryDirectory() as d:
    wav = os.path.join(d, "r.wav")
    with wave.open(wav, "wb") as w:
        w.setnchannels(1); w.setsampwidth(2); w.setframerate(RATE)
        w.writeframes(b"".join(struct.pack("<h", int(x / peak * 29000)) for x in mix))
    subprocess.run(["afconvert", "-f", "m4af", "-d", "aac", "-b", "96000", wav, OUT], check=True)
print("wrote", os.path.normpath(OUT))
