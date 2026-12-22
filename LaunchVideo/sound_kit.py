"""sound_kit: original, sample-free score and foley for short launch films.

Everything is synthesized with numpy/scipy. Functions generate mono signals; `add` places them
on stereo buses (shape (2, n)) with equal-power pan. All helpers assume SR = 48000.
Copy next to your score.py and import:  `import sound_kit as S`  (or `from sound_kit import *`).

Minimal use
    music = np.zeros((2, N)); send = np.zeros((2, N)); fx = np.zeros((2, N))
    add(music, 0.0, ep(hz(65), 2.0), 0.2); add(send, 0.0, ep(hz(65), 2.0), 0.07)
    add(music, 0.0, kick(), 0.7)
    master(music, send, fx, "audio/score.wav", fade_out=1.6)
"""
from pathlib import Path

import numpy as np
from scipy.io import wavfile
from scipy.signal import butter, fftconvolve, sosfilt

SR = 48000
rng = np.random.default_rng(7)     # replace with sound_kit.rng = np.random.default_rng(seed) for a fixed take


def hz(m):
    """MIDI note number -> frequency in Hz (69 = A4 = 440 Hz)."""
    return 440.0 * 2 ** ((m - 69) / 12)


def bp(x, lo, hi, order=2):
    sos = butter(order, [lo / (SR / 2), hi / (SR / 2)], "band", output="sos")
    return sosfilt(sos, x)


def hp(x, f, order=2):
    sos = butter(order, f / (SR / 2), "high", output="sos")
    return sosfilt(sos, x)


def lp(x, f, order=2):
    sos = butter(order, f / (SR / 2), "low", output="sos")
    return sosfilt(sos, x)


def add(bus, t0, sig, gain=1.0, pan=0.0):
    """Place a mono signal on a stereo bus (shape (2, n)) at t0 seconds, equal-power pan -1..1."""
    i0 = int(round(t0 * SR))
    total = bus.shape[1]
    if i0 >= total:
        return
    if i0 < 0:
        sig = sig[-i0:]
        i0 = 0
    n = min(len(sig), total - i0)
    if n <= 0:
        return
    p = (pan + 1) * 0.25 * np.pi
    bus[0, i0:i0 + n] += sig[:n] * gain * np.cos(p)
    bus[1, i0:i0 + n] += sig[:n] * gain * np.sin(p)


def add_st(bus, t0, pair, gain=1.0):
    """Place a stereo pair (l, r) on a stereo bus at t0 seconds."""
    l, r = pair
    i0 = int(round(t0 * SR))
    total = bus.shape[1]
    if i0 >= total or i0 < 0:
        return
    n = min(len(l), total - i0)
    if n > 0:
        bus[0, i0:i0 + n] += l[:n] * gain
        bus[1, i0:i0 + n] += r[:n] * gain


def fade_tail(x, seconds=0.06):
    k = min(int(seconds * SR), len(x))
    x[-k:] *= np.linspace(1, 0, k) ** 1.5
    return x


# ---------------------------------------------------------------- instruments


def ep(freq, dur=1.4, bright=1.0, decay=0.9):
    """FM electric piano: soft attack, bell-like onset."""
    n = int(dur * SR)
    t = np.arange(n) / SR
    idx = 1.0 * bright * np.exp(-t / 0.09)
    mod = np.sin(2 * np.pi * 2.0 * freq * t)
    x = np.sin(2 * np.pi * freq * t + idx * mod)
    x += 0.22 * np.sin(2 * np.pi * 2 * freq * t + 0.4 * idx * np.sin(2 * np.pi * 4 * freq * t)) * np.exp(-t / 0.22)
    x += 0.07 * np.sin(2 * np.pi * 3 * freq * t) * np.exp(-t / 0.14)
    x *= np.minimum(1, t / 0.004) * np.exp(-t / decay)
    return fade_tail(x, 0.12)


def bell(freq, dur=2.0, shimmer=1.0):
    """Glassy chime; use for logos, colour changes and sparkles."""
    n = int(dur * SR)
    t = np.arange(n) / SR
    x = np.zeros(n)
    for ratio, level, tau in ((1.0, 1.0, 0.95), (2.76, 0.36 * shimmer, 0.42), (5.4, 0.16 * shimmer, 0.2), (8.93, 0.06 * shimmer, 0.1)):
        x += level * np.sin(2 * np.pi * freq * ratio * t + ratio) * np.exp(-t / tau)
    x *= np.minimum(1, t / 0.005)
    return fade_tail(x, 0.25)


def pad(freqs, dur, width=1.0):
    """Warm, slow stereo pad from detuned additive sines. Returns (l, r)."""
    n = int(dur * SR)
    t = np.arange(n) / SR
    l = np.zeros(n)
    r = np.zeros(n)
    for f in freqs:
        for idx, det in enumerate((-0.0045, 0.0045)):
            ff = f * (1 + det * width)
            ph = rng.uniform(0, 2 * np.pi)
            x = np.zeros(n)
            for h, a in ((1, 1.0), (2, 0.38), (3, 0.18), (4, 0.08), (5, 0.04)):
                x += a * np.sin(2 * np.pi * ff * h * t + ph * h)
            x *= 0.8 + 0.2 * np.sin(2 * np.pi * rng.uniform(0.12, 0.3) * t + rng.uniform(0, 6))
            if idx == 0:
                l += x * 0.6
                r += x * 0.3
            else:
                l += x * 0.3
                r += x * 0.6
    att = int(0.5 * SR)
    rel = int(0.75 * SR)
    e = np.ones(n)
    e[:att] = np.linspace(0, 1, att) ** 1.6
    e[-rel:] *= np.linspace(1, 0, rel) ** 1.6
    trem = 1 + 0.05 * np.sin(2 * np.pi * 0.19 * t)
    return bp(l * e * trem, 150, 2100), bp(r * e * trem, 150, 2100)


def bass(freq, dur=0.8, drive=1.25):
    n = int(dur * SR)
    t = np.arange(n) / SR
    x = np.sin(2 * np.pi * freq * t) + 0.34 * np.sin(2 * np.pi * 2 * freq * t) * np.exp(-t / 0.22)
    x += 0.14 * np.sin(2 * np.pi * 3 * freq * t) * np.exp(-t / 0.12)
    e = np.minimum(1, t / 0.008) * (0.55 + 0.45 * np.exp(-t / 0.3))
    x = np.tanh(x * e * drive) / np.tanh(drive)
    return fade_tail(x, 0.05)


def lead(freq, dur=0.7):
    n = int(dur * SR)
    t = np.arange(n) / SR
    vib = 1 + 0.0038 * np.sin(2 * np.pi * 5.1 * t) * np.minimum(1, t / 0.22)
    ph = 2 * np.pi * np.cumsum(freq * vib) / SR
    x = np.sin(ph) + 0.2 * np.sin(2 * ph) + 0.07 * np.sin(3 * ph)
    e = np.minimum(1, t / 0.03) * np.exp(-t / 0.6)
    return fade_tail(x * e, 0.09)


def kick(power=1.0):
    n = int(0.34 * SR)
    t = np.arange(n) / SR
    f = 43 + 85 * np.exp(-t / 0.032)
    ph = 2 * np.pi * np.cumsum(f) / SR
    x = np.sin(ph) * np.exp(-t / 0.14)
    x += 0.22 * rng.standard_normal(n) * np.exp(-t / 0.003)
    return np.tanh(x * 1.5) * 0.72 * power


def rim(power=1.0):
    """Rim click: the backbeat of a soft, brushed kit."""
    n = int(0.2 * SR)
    t = np.arange(n) / SR
    nz = bp(rng.standard_normal(n), 1100, 4200, 2) * np.exp(-t / 0.032)
    tone = np.sin(2 * np.pi * 188 * t) * np.exp(-t / 0.045) * 0.55
    return (nz * 0.85 + tone) * 0.7 * power


def hat(power=1.0, tau=0.026):
    n = int(0.1 * SR)
    t = np.arange(n) / SR
    return hp(rng.standard_normal(n), 7200, 2) * np.exp(-t / tau) * 0.55 * power


def shaker(power=1.0):
    n = int(0.075 * SR)
    t = np.arange(n) / SR
    return bp(rng.standard_normal(n), 4500, 9500, 2) * np.minimum(1, t / 0.014) * np.exp(-t / 0.02) * 0.5 * power


def crash(power=1.0, dur=1.6):
    n = int(dur * SR)
    t = np.arange(n) / SR
    return hp(rng.standard_normal(n), 4200, 2) * np.exp(-t / 0.45) * 0.38 * power


def swell(dur, f_hi=4200, f_lo=400, power=2.4, peak=1.0):
    """Noise riser that lands on its end: start it (dur) before a cut."""
    n = int(dur * SR)
    u = np.arange(n) / n
    nz = rng.standard_normal(n)
    lo = bp(nz, f_lo, f_lo * 3, 1)
    hi = bp(nz, f_hi * 0.45, f_hi, 1)
    x = lo * (1 - u) + hi * u
    e = u ** power
    e[-int(0.012 * n):] *= np.linspace(1, 0, int(0.012 * n))
    return x * e * peak


def swoosh(dur, f_hi=5200, f_lo=500):
    """Bell-shaped pass-by whoosh for a change inside a shot (colour sweep, track change)."""
    n = int(dur * SR)
    u = np.arange(n) / n
    nz = rng.standard_normal(n)
    lo = bp(nz, f_lo, f_lo * 3, 1)
    hi = bp(nz, f_hi * 0.45, f_hi, 1)
    x = lo * np.cos(u * np.pi / 2) ** 2 + hi * np.sin(u * np.pi / 2) ** 2
    return x * np.sin(u * np.pi) ** 1.7


def tick(freq=2600, dur=0.06, body=620, bright=1.0):
    """Short UI click for presses, taps and hovers."""
    n = int(dur * SR)
    t = np.arange(n) / SR
    nz = bp(rng.standard_normal(n), freq * 0.7, freq * 1.9, 1) * np.exp(-t / 0.004) * 0.8 * bright
    tone = np.sin(2 * np.pi * body * t) * np.exp(-t / 0.012) * 0.5
    return nz + tone


def needle_drop(weight=1.0):
    n = int(0.3 * SR)
    t = np.arange(n) / SR
    thump = np.sin(2 * np.pi * (70 + 60 * np.exp(-t / 0.02)) * t) * np.exp(-t / 0.055)
    nz = bp(rng.standard_normal(n), 900, 5000, 1) * np.exp(-t / 0.012) * 0.35
    return (thump * 0.9 + nz) * weight


def crackle_bed(dur, pops_per_second=8.0):
    """Stereo vinyl crackle: sparse pops + low hiss, shape (2, n)."""
    n = int(dur * SR)
    out = np.zeros((2, n))
    for _ in range(int(dur * pops_per_second)):
        t0 = rng.uniform(0.0, dur - 0.05)
        ln = int(rng.integers(24, 130))
        pop = rng.standard_normal(ln) * np.exp(-np.arange(ln) / rng.uniform(7, 26))
        pop = bp(pop, 1400, 7000, 1) * rng.uniform(0.1, 0.5)
        pan = rng.uniform(-0.6, 0.6)
        i0 = int(t0 * SR)
        p = (pan + 1) * 0.25 * np.pi
        out[0, i0:i0 + ln] += pop * np.cos(p)
        out[1, i0:i0 + ln] += pop * np.sin(p)
    hiss = np.stack([bp(rng.standard_normal(n), 1600, 6200, 1), bp(rng.standard_normal(n), 1600, 6200, 1)])
    return out * 0.5 + hiss * 0.035


# ---------------------------------------------------------------- reverb + master


def master(music, send, fx, out_wav, fade_out=1.6, peak=0.89, drive=1.25, highpass=28):
    """Reverb on the send bus (room IR), sum with music and fx, soft-knee limit, fades, write 48 kHz WAV.

    music, send, fx: float stereo buses of shape (2, n). Target about -15 dBFS RMS before stage.finish;
    stage.finish then sets final loudness (-14.5 LUFS is a good target for web and social).
    """
    n = music.shape[1]
    dur = n / SR
    irn = int(1.9 * SR)
    ti = np.arange(irn) / SR
    ir = rng.standard_normal((2, irn)) * np.exp(-ti / 0.42)
    ir[0] = lp(hp(ir[0], 320), 6200)
    ir[1] = lp(hp(ir[1], 320), 6200)
    ir[:, :int(0.014 * SR)] = 0
    ir /= np.sqrt((ir ** 2).sum(axis=1, keepdims=True))
    wet = np.stack([fftconvolve(send[0], ir[0])[:n], fftconvolve(send[1], ir[1])[:n]]) * 0.55
    mix = music + wet + fx
    for ch in range(2):
        mix[ch] = hp(mix[ch], highpass, 2)
    pk = np.abs(mix).max()
    if pk <= 0:
        raise ValueError("silent mix")
    mix = np.tanh(mix / pk * drive) / np.tanh(drive) * peak
    k = int(0.02 * SR)
    mix[:, :k] *= np.linspace(0, 1, k)
    fo = int(fade_out * SR)
    mix[:, -fo:] *= np.linspace(1, 0, fo) ** 1.3
    Path(out_wav).parent.mkdir(parents=True, exist_ok=True)
    wavfile.write(str(out_wav), SR, mix.T.astype("f4"))
    rms = np.sqrt((mix ** 2).mean())
    print(f"peak {np.abs(mix).max():.3f}  rms {20 * np.log10(rms):.1f} dBFS  seconds {dur:.2f}")
    return mix
