"""Original, sample-free score and foley for the Redshift launch film.

24.0 s, 48 kHz stereo, 100 BPM (beat 0.6 s, bar 2.4 s), F major.
Run:  python score.py      -> audio/score.wav
Everything is synthesized with sound_kit (numpy/scipy): no samples, no third-party music.

Structure (cuts at 3.6, 8.4, 13.2, 16.8 and 20.4 s; all on the beat grid, 10 bars)
  bars 0-3  (0.0-9.6 s)  warm pad, FM electric piano arpeggio, soft bass, brushed kit from 2.4 s
  bars 4-7  (9.6-19.2 s) lead melody enters at 13.2 s, shaker joins at 12.0 s
  20.4 s                 final F chord: bell arpeggio, kick, crash, long tail (fade 1.6 s)
Foley: chime + swoosh at every accent sweep, swell into every cut, ticks on UI presses.
"""
from pathlib import Path

import numpy as np

import sound_kit as S

S.rng = np.random.default_rng(4127)          # fixed take

HERE = Path(__file__).resolve().parent
SECONDS = 24.0
SR = S.SR
N = int(SECONDS * SR)
BEAT = 0.6
BAR = 2.4
FINAL_T = 20.4

music = np.zeros((2, N))
send = np.zeros((2, N))
fx = np.zeros((2, N))

CHORDS = {
    "F":  {"root": 41, "pad": [53, 57, 60, 65], "ep": [65, 69, 72, 77]},
    "Am": {"root": 45, "pad": [57, 60, 64, 69], "ep": [64, 69, 72, 76]},
    "Bb": {"root": 46, "pad": [58, 62, 65, 70], "ep": [65, 70, 74, 77]},
    "C":  {"root": 48, "pad": [60, 64, 67, 72], "ep": [64, 67, 72, 76]},
    "Dm": {"root": 50, "pad": [57, 62, 65, 69], "ep": [62, 65, 69, 74]},
}

# (start, chord, beats) — fills 0.0 .. 20.4 s
PROG = [
    (0.0, "F", 4),
    (2.4, "Am", 4),
    (4.8, "Bb", 4),
    (7.2, "C", 4),
    (9.6, "Dm", 4),
    (12.0, "Bb", 4),
    (14.4, "C", 4),
    (16.8, "Dm", 2),
    (18.0, "Bb", 2),
    (19.2, "C", 2),
]

# ------------------------------------------------------------------ pads, bass, EP comping

for start, name, beats in PROG:
    ch = CHORDS[name]
    dur = beats * BEAT
    p = S.pad([S.hz(m) for m in ch["pad"]], dur + 0.55)
    S.add_st(music, start, p, 0.105)
    S.add_st(send, start, p, 0.030)
    # bass: beat 1 and beat 3, plus a soft pickup before the next bar
    S.add(music, start, S.bass(S.hz(ch["root"]), 0.62), 0.36)
    if beats >= 4:
        S.add(music, start + 2 * BEAT, S.bass(S.hz(ch["root"]), 0.58), 0.30)
        S.add(music, start + 3.5 * BEAT, S.bass(S.hz(ch["root"]), 0.34), 0.20)
    # EP arpeggio in eighth notes
    pattern = [0, 1, 2, 3, 2, 1, 2, 1]
    n8 = beats * 2
    for i in range(n8):
        t0 = start + i * 0.3
        note = ch["ep"][pattern[i % len(pattern)]]
        vel = 0.125 if i % 2 == 0 else 0.095
        if i == 0:
            vel *= 1.25
        e = S.ep(S.hz(note), 1.25, bright=0.8, decay=0.75)
        S.add(music, t0, e, vel, pan=-0.22 if i % 2 == 0 else 0.22)
        S.add(send, t0, e, vel * 0.42, pan=0.1)

# final chord at 20.4
fch = CHORDS["F"]
p = S.pad([S.hz(m) for m in fch["pad"] + [72]], 3.6)
S.add_st(music, FINAL_T, p, 0.14)
S.add_st(send, FINAL_T, p, 0.045)
S.add(music, FINAL_T, S.bass(S.hz(41), 2.0), 0.40)
S.add(music, FINAL_T, S.ep(S.hz(65), 2.6, bright=0.9, decay=1.2), 0.16)
S.add(music, FINAL_T, S.ep(S.hz(72), 2.6, bright=0.9, decay=1.2), 0.12)
S.add(music, FINAL_T, S.ep(S.hz(77), 2.6, bright=0.9, decay=1.2), 0.10)

# ------------------------------------------------------------------ lead melody (enters at 13.2 s)

LEAD = [
    (13.2, 70), (13.8, 72), (14.4, 74), (15.0, 72), (15.6, 69),
    (16.2, 72), (16.8, 74), (17.4, 77),
    (18.0, 74), (18.6, 72),
    (19.2, 70), (19.8, 72),
]
for t0, note in LEAD:
    l = S.lead(S.hz(note), 0.78)
    S.add(music, t0, l, 0.135, pan=0.08)
    S.add(send, t0, l, 0.075, pan=0.0)

# ------------------------------------------------------------------ kit

def add_kit_bar(start, heavy=False):
    # kick on beats 1 and 3, soft pickup on the "and" of 4
    for off, g in ((0.0, 0.58), (1.2, 0.48), (2.1, 0.24)):
        k = S.kick()
        S.add(music, start + off, k, g)
    # rim on beats 2 and 4
    for off, g in ((0.6, 0.22), (1.8, 0.24)):
        r = S.rim()
        S.add(music, start + off, r, g, pan=0.16)
        S.add(send, start + off, r, g * 0.30, pan=0.16)
    # hats on eighths (lighter on off-beats)
    for i in range(8):
        h = S.hat(power=1.0 if i % 2 == 0 else 0.72)
        S.add(music, start + i * 0.3, h, 0.13 if i % 2 == 0 else 0.10, pan=-0.28)
    if heavy:
        for i in range(16):
            sh = S.shaker(power=1.0 if i % 4 == 0 else 0.68)
            S.add(music, start + i * 0.15, sh, 0.11, pan=0.34)


# intro: light pulse only (shaker), kit joins at 2.4 s
for i in range(12):
    sh = S.shaker(power=0.9 if i % 2 == 0 else 0.6)
    S.add(music, i * 0.3, sh, 0.075, pan=0.34)

BAR_STARTS = [2.4, 4.8, 7.2, 9.6, 12.0, 14.4, 16.8]
for b in BAR_STARTS:
    add_kit_bar(b, heavy=(b >= 12.0))

# two-beat push into the final chord (19.2 -> 20.4 s)
S.add(music, 19.2, S.kick(), 0.52)
S.add(music, 19.8, S.kick(), 0.46)
for off in (0.3, 0.9):
    r = S.rim()
    S.add(music, 19.2 + off, r, 0.20, pan=0.16)
    S.add(send, 19.2 + off, r, 0.06, pan=0.16)
for j, off in enumerate((0.0, 0.3, 0.6, 0.9)):
    S.add(music, 19.2 + off, S.hat(power=1.0 if j % 2 == 0 else 0.72), 0.12 if j % 2 == 0 else 0.09, pan=-0.28)
for j in range(8):
    S.add(music, 19.2 + j * 0.15, S.shaker(power=1.0 if j % 4 == 0 else 0.68), 0.10, pan=0.34)

# final chord hit: kick + crash, bell arpeggio
S.add(music, FINAL_T, S.kick(), 0.62)
cr = S.crash(1.0, dur=2.6)
S.add(send, FINAL_T, cr, 0.42, pan=0.0)
S.add(music, FINAL_T, cr, 0.16, pan=0.0)
for i, note in enumerate((77, 81, 84, 89)):
    b = S.bell(S.hz(note), 2.6, shimmer=0.9)
    pan = -0.3 + 0.2 * i
    S.add(music, FINAL_T + i * 0.3, b, 0.155 - 0.02 * i, pan=pan)
    S.add(send, FINAL_T + i * 0.3, b, 0.11 - 0.015 * i, pan=pan)

# opening bell so the very first frame has sparkle
for t0, note, g in ((0.0, 77, 0.16), (0.3, 84, 0.085)):
    b = S.bell(S.hz(note), 1.8, shimmer=0.8)
    S.add(music, t0, b, g, pan=-0.15)
    S.add(send, t0, b, g * 0.7, pan=-0.15)

# ------------------------------------------------------------------ foley: sweeps, cuts, UI

SWEEPS = [(3.6, 77), (8.4, 84), (13.2, 77), (16.8, 84), (20.4, 89)]
for ts, note in SWEEPS:
    sw = S.swoosh(0.64)
    S.add(fx, ts - 0.28, sw, 0.15, pan=-0.1 if note == 77 else 0.12)
    ch = S.bell(S.hz(note), 1.6, shimmer=0.75)
    S.add(fx, ts, ch, 0.12, pan=0.1)
    S.add(send, ts, ch, 0.05, pan=0.1)

# risers into every cut after the opening
for ts in (3.6, 8.4, 13.2, 16.8, 20.4):
    dur = 0.46 if ts == 3.6 else 0.62
    s = S.swell(dur, peak=1.0)
    S.add(fx, ts - dur, s, 0.105, pan=0.0)
    S.add(send, ts - dur, s, 0.03, pan=0.0)

# UI ticks (times match film.py)
def tick(t0, gain=0.22, freq=2600, dur=0.06):
    S.add(fx, t0, S.tick(freq=freq, dur=dur), gain, pan=0.05)


# title: shooting star glint (1.40), white-star pulse (1.70) and light bloom (2.45)
tick(1.40, 0.045, 3400, 0.04)
tick(1.70, 0.06, 3200, 0.04)
gl_title = S.bell(S.hz(84), 1.2, shimmer=0.7)
S.add(fx, 1.70, gl_title, 0.06, pan=-0.2)
S.add(send, 1.70, gl_title, 0.03, pan=-0.2)
tick(2.45, 0.05, 3000, 0.04)
gl_bloom = S.bell(S.hz(81), 1.2, shimmer=0.7)
S.add(fx, 2.45, gl_bloom, 0.05, pan=0.2)
S.add(send, 2.45, gl_bloom, 0.025, pan=0.2)

# ladder: stepper lands, white stars wave (7.60)
tick(7.60, 0.12, 2500)
gl_step = S.bell(S.hz(81), 1.3, shimmer=0.8)
S.add(fx, 7.60, gl_step, 0.075, pan=0.15)
S.add(send, 7.60, gl_step, 0.035, pan=0.15)

# app shot: clip lands 8.80, tile hover 9.56, 4x tile press 9.90, Interpolate 11.40,
# wipe sweep 11.48-12.33, done 12.35
tick(8.80, 0.20, 2300)
S.add(fx, 8.80, S.needle_drop(1.0), 0.16)   # soft thump with the drop
tick(9.56, 0.08, 3000, 0.04)
tick(9.90, 0.24, 2900)
tick(11.40, 0.26, 2500)
sw_wipe = S.swoosh(0.72, f_hi=4600, f_lo=600)
S.add(fx, 11.62, sw_wipe, 0.10, pan=0.0)
tick(12.35, 0.14, 3200)                      # done
dn = S.bell(S.hz(81), 1.3, shimmer=0.85)     # small completion chime
S.add(fx, 12.35, dn, 0.13, pan=0.18)
S.add(send, 12.35, dn, 0.05, pan=0.18)

# motion blur + slow motion: switch 13.95, strength drag 14.45-14.93, 0.5x 15.40
tick(13.95, 0.22, 2700)
for t0 in (14.45, 14.63, 14.80, 14.93):
    tick(t0, 0.075, 2200, 0.035)
tick(15.40, 0.24, 2800)
sl = S.bell(S.hz(84), 1.2, shimmer=0.8)
S.add(fx, 15.40, sl, 0.085, pan=-0.18)
S.add(send, 15.40, sl, 0.035, pan=-0.18)

# CLI shot: typing 17.12 / 17.35 / 17.58; reason rows 17.52 and 18.22;
# output lines 18.10 / 18.45 / 18.80; VideoToolbox line 18.88
for t0 in (17.12, 17.35, 17.58):
    tick(t0, 0.06, 2100, 0.035)
tick(17.52, 0.085, 1700, 0.05)               # "No download" row enters
tick(18.22, 0.10, 1800, 0.05)                # "App + CLI" row enters
for t0, g in ((18.10, 0.11), (18.45, 0.10), (18.80, 0.11)):
    tick(t0, g, 1900, 0.05)                  # output lines arrive
tick(18.88, 0.06, 2000, 0.04)                # VideoToolbox line

# ------------------------------------------------------------------ master

out = HERE / "audio" / "score.wav"
S.master(music, send, fx, str(out), fade_out=1.6, peak=0.86, drive=0.78)
print(out)
