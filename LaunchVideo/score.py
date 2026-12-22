"""Original, sample-free score and foley for the Redshift launch film.

18.0 s, 48 kHz stereo, 100 BPM (beat 0.6 s, bar 2.4 s), F major.
Run:  python score.py      -> audio/score.wav
Everything is synthesized with sound_kit (numpy/scipy): no samples, no third-party music.

Structure
  bars 0-3  (0.0-9.6 s)  warm pad, FM electric piano arpeggio, soft bass, brushed kit from 2.4 s
  bars 4-6  (9.6-15.0 s) lead melody enters, shaker joins
  15.0 s                 final F chord: bell arpeggio, kick, crash, long tail (fade 1.6 s)
Foley: chime + swoosh at every accent sweep, swell into every cut, ticks on UI presses.
"""
from pathlib import Path

import numpy as np

import sound_kit as S

S.rng = np.random.default_rng(4127)          # fixed take

HERE = Path(__file__).resolve().parent
SECONDS = 18.0
SR = S.SR
N = int(SECONDS * SR)
BEAT = 0.6
BAR = 2.4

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

# (start, chord, beats) — fills 0.0 .. 15.0 s
PROG = [
    (0.0, "F", 4),
    (2.4, "Am", 4),
    (4.8, "Bb", 4),
    (7.2, "C", 4),
    (9.6, "Dm", 4),
    (12.0, "Bb", 4),
    (14.4, "C", 1),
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

# final chord at 15.0
fch = CHORDS["F"]
p = S.pad([S.hz(m) for m in fch["pad"] + [72]], 3.1)
S.add_st(music, 15.0, p, 0.14)
S.add_st(send, 15.0, p, 0.045)
S.add(music, 15.0, S.bass(S.hz(41), 1.7), 0.40)
S.add(music, 15.0, S.ep(S.hz(65), 2.2, bright=0.9, decay=1.2), 0.16)
S.add(music, 15.0, S.ep(S.hz(72), 2.2, bright=0.9, decay=1.2), 0.12)
S.add(music, 15.0, S.ep(S.hz(77), 2.2, bright=0.9, decay=1.2), 0.10)

# ------------------------------------------------------------------ lead melody (enters at 9.6 s, beat 16)

LEAD = [
    (9.6, 69), (10.2, 72), (10.8, 74), (11.4, 72),
    (12.0, 70), (12.6, 69), (13.2, 67), (13.8, 69), (14.4, 72),
]
for t0, note in LEAD:
    l = S.lead(S.hz(note), 0.72)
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
for i in range(8):
    sh = S.shaker(power=0.9 if i % 2 == 0 else 0.6)
    S.add(music, i * 0.3, sh, 0.075, pan=0.34)

BAR_STARTS = [2.4, 4.8, 7.2, 9.6, 12.0, 14.4]
for i, b in enumerate(BAR_STARTS):
    if b == 14.4:
        # one-beat push into the final chord
        S.add(music, b, S.kick(), 0.46)
        r = S.rim()
        S.add(music, b + 0.3, r, 0.20, pan=0.16)
        for j in range(2):
            S.add(music, b + j * 0.3, S.hat(), 0.11, pan=-0.28)
        continue
    add_kit_bar(b, heavy=(b >= 9.6))

# final chord hit: kick + crash, bell arpeggio
S.add(music, 15.0, S.kick(), 0.62)
cr = S.crash(1.0, dur=2.0)
S.add(send, 15.0, cr, 0.42, pan=0.0)
S.add(music, 15.0, cr, 0.16, pan=0.0)
for i, note in enumerate((77, 81, 84, 89)):
    b = S.bell(S.hz(note), 2.2, shimmer=0.9)
    pan = -0.3 + 0.2 * i
    S.add(music, 15.0 + i * 0.3, b, 0.155 - 0.02 * i, pan=pan)
    S.add(send, 15.0 + i * 0.3, b, 0.11 - 0.015 * i, pan=pan)

# opening bell so the very first frame has sparkle
for t0, note, g in ((0.0, 77, 0.16), (0.3, 84, 0.085)):
    b = S.bell(S.hz(note), 1.8, shimmer=0.8)
    S.add(music, t0, b, g, pan=-0.15)
    S.add(send, t0, b, g * 0.7, pan=-0.15)

# ------------------------------------------------------------------ foley: sweeps, cuts, UI

SWEEPS = [(2.4, 77), (6.0, 84), (9.6, 77), (12.6, 84), (15.0, 89)]
for ts, note in SWEEPS:
    sw = S.swoosh(0.60)
    S.add(fx, ts - 0.26, sw, 0.15, pan=-0.1 if note == 77 else 0.12)
    ch = S.bell(S.hz(note), 1.6, shimmer=0.75)
    S.add(fx, ts, ch, 0.12, pan=0.1)
    S.add(send, ts, ch, 0.05, pan=0.1)

# risers into every cut after the opening
for ts in (2.4, 6.0, 9.6, 12.6, 15.0):
    dur = 0.55 if ts != 2.4 else 0.42
    s = S.swell(dur, peak=1.0)
    S.add(fx, ts - dur, s, 0.105, pan=0.0)
    S.add(send, ts - dur, s, 0.03, pan=0.0)

# UI ticks (times match film.py)
def tick(t0, gain=0.22, freq=2600, dur=0.06):
    S.add(fx, t0, S.tick(freq=freq, dur=dur), gain, pan=0.05)


# title glint + ladder wave + wipe sweep + staggered reason rows
tick(1.20, 0.055, 3200, 0.04)               # shooting star + star pulse in the title
gl_title = S.bell(S.hz(84), 1.2, shimmer=0.7)
S.add(fx, 1.20, gl_title, 0.06, pan=-0.2)
S.add(send, 1.20, gl_title, 0.03, pan=-0.2)
tick(5.40, 0.12, 2500)                      # stepper lands, white stars wave
gl_step = S.bell(S.hz(81), 1.3, shimmer=0.8)
S.add(fx, 5.40, gl_step, 0.075, pan=0.15)
S.add(send, 5.40, gl_step, 0.035, pan=0.15)
sw_wipe = S.swoosh(0.56, f_hi=4600, f_lo=600)
S.add(fx, 8.48, sw_wipe, 0.10, pan=0.0)
tick(13.24, 0.085, 1700, 0.05)              # "No download" row enters
tick(13.86, 0.10, 1800, 0.05)               # "App + CLI" row enters
tick(14.32, 0.06, 2000, 0.04)               # VideoToolbox line

tick(6.30, 0.20, 2300)                      # clip lands in the queue
S.add(fx, 6.30, S.needle_drop(1.0), 0.16)   # soft thump with the drop
tick(6.90, 0.08, 3000, 0.04)                # tile hover
tick(7.20, 0.24, 2900)                      # 4x tile press
tick(8.40, 0.26, 2500)                      # Interpolate press
tick(9.20, 0.14, 3200)                      # done
dn = S.bell(S.hz(81), 1.3, shimmer=0.85)    # small completion chime
S.add(fx, 9.20, dn, 0.13, pan=0.18)
S.add(send, 9.20, dn, 0.05, pan=0.18)

tick(10.20, 0.22, 2700)                     # motion blur switch
for t0 in (10.62, 10.78, 10.94, 11.05):     # strength drag
    tick(t0, 0.075, 2200, 0.035)
tick(11.40, 0.24, 2800)                     # 0.5x selected
sl = S.bell(S.hz(84), 1.2, shimmer=0.8)
S.add(fx, 11.40, sl, 0.085, pan=-0.18)
S.add(send, 11.40, sl, 0.035, pan=-0.18)

for t0 in (12.82, 13.02, 13.22):            # terminal typing (three soft ticks)
    tick(t0, 0.06, 2100, 0.035)
for t0, g in ((13.80, 0.11), (14.10, 0.10), (14.40, 0.11)):
    tick(t0, g, 1900, 0.05)                 # output lines arrive

# ------------------------------------------------------------------ master

out = HERE / "audio" / "score.wav"
S.master(music, send, fx, str(out), fade_out=1.6, peak=0.86, drive=0.78)
print(out)
