"""Redshift launch film — 24.0 s, 1920x1080, 60 fps, drawn in code with Skia.

Run (from the LaunchVideo folder):
    python film.py still 2.6 8.0 12.5    # JPG stills in out/
    python film.py sheet 0.1 3.6 8.4 13.2 16.8 20.4
    python film.py photos                # clean stills for the README in stills/
    python film.py render                # out/picture.mp4 (H.264 CRF 19, bt709) via Cinetic stage.py
    python film.py final                 # mixes audio/score.wav -> Launch.mp4 at -14.5 LUFS

Visual rule: cyan star = frame before, orange star = frame after, white star = the new
frame made in between. Every shot repeats it. 100 BPM: beat 0.6 s, bar 2.4 s.
Six shots, 10 bars: cuts at 3.6, 8.4, 13.2, 16.8 and 20.4 s (every cut on a beat).

A drawn reconstruction, not a screen recording. The app window and the clip in the
viewport are redrawn/synthetic.
"""
import sys
from math import cos, sin, pi
from pathlib import Path

import cv2
import numpy as np
import skia as sk

HERE = Path(__file__).resolve().parent
if str(HERE) not in sys.path:
    sys.path.insert(0, str(HERE))

import skia_kit as K
from skia_kit import (W, H, WHITE, INK, CYAN, ORANGE, PURE_WHITE, draw_bg, glow, text, rrect, circle, linear,
                      soft_shadow, icon, cursor, ripple, progress_bar, span, c01, ease, ease_out, mix, mix_acc,
                      mix_rgb, grab, save_jpg, starfield, draw_star, draw_icon, line)

TOOLS_DIR = HERE / "tools" / "cinetic-studio"
if str(TOOLS_DIR) not in sys.path:
    sys.path.insert(0, str(TOOLS_DIR))

K.ASSETS = HERE / "assets"
OUT = HERE / "out"
STILLS = HERE / "stills"

SECONDS, FPS = 24.0, 60
F_TOTAL = int(round(SECONDS * FPS))
BEAT = 0.6
# six shots; every cut sits on a beat (1.2 s grid), 10 bars at 100 BPM
SHOT_T = [0.0, 3.6, 8.4, 13.2, 16.8, 20.4]      # title, ladder, app, blur+speed, CLI, end card
SHOT_DUR = [3.6, 4.8, 4.8, 3.6, 3.6, 3.6]
CUTS_T = SHOT_T
CUTS = [int(round(t * FPS)) for t in CUTS_T]
FADE_T0 = SECONDS - 0.95                         # 23.05: end card fades to black in 0.9 s

# photo flags (set by `photos`, documented in the README)
SILENT_COPY = False     # hide editorial headlines and captions
HIDE_CURSOR = False     # hide the pointer

# Accent palettes: one source of truth for room glow, stars and UI accents.
AC = {
    "space": {"primary": (86, 224, 244), "light": (186, 244, 255), "glow1": (36, 92, 210), "glow2": (104, 58, 198)},
    "ember": {"primary": (255, 138, 64), "light": (255, 194, 146), "glow1": (214, 84, 48), "glow2": (128, 56, 150)},
}
SWEEPS = [(3.6, "ember"), (8.4, "space"), (13.2, "ember"), (16.8, "space"), (20.4, "ember")]
SWEEP_DUR = 0.9


def accent(t):
    name = "space"
    for ts, nxt in SWEEPS:
        if t >= ts:
            if t < ts + SWEEP_DUR:
                return mix_acc(AC[name], AC[nxt], ease((t - ts) / SWEEP_DUR))
            name = nxt
    return AC[name]


def spring(x):
    x = c01(x)
    return 1 - (1 - x) ** 3 * cos(x * 5.6) * 0.82 if x < 1 else 1.0


def headline(c, s, alpha=1.0, y=92, size=46, weight=600, rise=0.0):
    if SILENT_COPY or alpha <= 0.004:
        return
    text(c, s, W / 2, y + rise, size, weight=weight, col=WHITE, alpha=alpha)


def head_arrive(lt):
    """Copy at a cut arrives formed: 55 % -> 100 % in 0.24 s."""
    p = span(lt, 0.0, 0.24)
    return mix(0.55, 1.0, p), 10.0 * (1 - p)


def caption(c, s, x, y, size, alpha=0.55, weight=500, align="c", tracking=0.0, col=WHITE):
    if SILENT_COPY or alpha <= 0.004:
        return
    text(c, s, x, y, size, weight=weight, col=col, alpha=alpha, align=align, tracking=tracking)


def beat_pulse(t, t0, tau=0.22):
    """1 at t0, falling to 0 over tau seconds (for small halos after an event)."""
    if t < t0:
        return 0.0
    return max(0.0, 1 - (t - t0) / tau)


# =================================================================== shot 1 (0.0-3.6): title lockup

SS_T0, SS_DUR = 1.40, 0.80              # shooting star 1.40 - 2.20 s
T_PULSE = 1.70                          # white star pulse + ring
T_BLOOM = 2.45                          # soft light bloom across the lockup


def draw_title(c, t, acc):
    lt = t - SHOT_T[0]
    draw_bg(c, acc, t, base=(8, 9, 18), strength=1.0, bg_image="backdrop_2x.png", bg_alpha=0.20)
    starfield(c, t, n=84, seed=11, avoid=lambda x, y: 240 < x < 1680 and 180 < y < 820)
    c.save()
    push = 1.0 + 0.030 * ease(c01(lt / SHOT_DUR[0]))
    c.translate(960, 480)
    c.scale(push, push)
    c.translate(-960, -480)

    # a shooting star crosses the sky during the hold (1.50 - 2.40 s)
    if SS_T0 - 0.02 <= lt <= SS_T0 + SS_DUR + 0.06:
        sp = ease(c01((lt - SS_T0) / SS_DUR))
        sx0, sy0 = mix(300, 820, sp), mix(120, 232, sp)
        ca = min(1.0, (lt - (SS_T0 - 0.02)) / 0.14) * min(1.0, (SS_T0 + SS_DUR + 0.06 - lt) / 0.20)
        tail = linear((sx0 - 120, sy0 - 34), (sx0, sy0), [(PURE_WHITE, 0.62 * ca, 0.0), (PURE_WHITE, 0.04 * ca, 1.0)])
        c.save()
        c.translate(sx0, sy0)
        c.rotate(16.0)
        rrect(c, -150, -3, 150, 6, 3, shader=tail)
        c.restore()
        glow(c, sx0, sy0, 70, PURE_WHITE, 0.42 * ca)
        draw_star(c, sx0, sy0, 11, PURE_WHITE, alpha=ca, halo=0.30, rot=-pi / 2 + 0.6)

    cy0 = 342.0
    cy = cy0 + 5.0 * sin(t * 2.5)
    slide = ease_out(c01(t / 0.5))
    cx_l = 960 - 208 - 46 * (1 - slide)
    cx_r = 960 + 212 + 50 * (1 - slide)
    rot_c = -pi / 2 + 0.06 * sin(t * 2.1 + 0.6)
    rot_o = -pi / 2 + 0.06 * sin(t * 1.9 + 2.1)
    rot_w = -pi / 2 + 0.07 * sin(t * 1.8)
    wave = sin(pi * c01((lt - T_PULSE) / 0.62)) if lt >= T_PULSE else 0.0
    bloom = sin(pi * c01((lt - T_BLOOM) / 0.70)) if lt >= T_BLOOM else 0.0
    # light trails
    for x0, x1, col, a in ((cx_l + 34, 960 - 60, CYAN, 0.55 * slide), (960 + 62, cx_r - 56, ORANGE, 0.55 * slide)):
        if x1 > x0 + 6:
            sh = linear((x0, cy), (x1, cy), [(col, a, 0.0), (col, 0.03, 1.0)])
            rrect(c, x0, cy - 4, x1 - x0, 8, 4, shader=sh)

    bt = c01((t + 0.06) / 0.5)
    sc = (0.74 + 0.26 * spring(bt)) * (1.0 + 0.055 * wave + 0.06 * bloom)
    burst = max(0.0, 1 - t / 0.75) ** 2
    glow(c, 960, cy, 360, PURE_WHITE, 0.22 + 0.26 * burst + 0.10 * wave)
    if bloom > 0.004:
        glow(c, 960, cy, 640, PURE_WHITE, 0.20 * bloom)
    glow(c, cx_l, cy, 190, CYAN, 0.24)
    glow(c, cx_r, cy, 240, ORANGE, 0.24)
    draw_star(c, cx_l, cy, 60, CYAN, halo=0.42, halo_col=CYAN, rot=rot_c, scale=1.0 + 0.10 * wave + 0.07 * bloom)
    draw_star(c, cx_r, cy, 96, ORANGE, halo=0.42, halo_col=ORANGE, rot=rot_o, scale=1.0 + 0.08 * wave + 0.07 * bloom)
    ripple(c, 960, cy0, c01(t / 0.55), PURE_WHITE, 40, 230, 0.45 * burst, 2.6)
    ripple(c, 960, cy0, c01((lt - T_PULSE) / 0.72), PURE_WHITE, 70, 250, 0.40, 2.0)
    ripple(c, 960, cy0, c01((lt - T_BLOOM) / 0.80), PURE_WHITE, 90, 320, 0.42, 2.2)
    draw_star(c, 960, cy, 104, PURE_WHITE, halo=0.36, scale=sc, core=PURE_WHITE, rot=rot_w)

    a0 = mix(0.40, 1.0, span(t, 0.0, 0.28))
    text(c, "Redshift", 960, 628 + (1 - span(t, 0.0, 0.28)) * 14, 120, weight=820, col=WHITE, alpha=a0, rounded=True)
    a1 = span(t, 0.32, 0.70)
    text(c, "Make any clip smoother.", 960, 716 + (1 - a1) * 10, 32, weight=500, col=WHITE, alpha=0.84 * a1)
    a2 = span(t, 0.62, 1.0)
    text(c, "MACOS 15.4+   ·   APPLE SILICON   ·   ON-DEVICE", 960, 778 + (1 - a2) * 8, 15, weight=650,
         col=WHITE, alpha=0.54 * a2, tracking=0.26)
    c.restore()


# =================================================================== shot 2 (3.6-8.4): the frame ladder

LADDER_DUR = 4.8
T_STEP = 4.0                           # 7.60 s: custom stepper lands, white stars wave
LADDER_T = [0.0, 0.80, 2.30]           # 3.6, 4.4, 5.9 s: 2x -> 4x -> 8x
LADDER_NW = [1, 3, 7]                  # white stars between cyan and orange
LADDER_FACTOR = ["2×", "4×", "8×"]
LADDER_FPS = ["24 fps  →  48 fps", "24 fps  →  96 fps", "24 fps  →  192 fps"]
LADDER_WR = [96.0, 62.0, 36.0]
LADDER_STEP = [184.0, 92.0, 100.0]
LADDER_EX = [184.0, 276.0, 420.0]      # endpoint offset from centre
LADDER_SLOTS = [{3}, {1, 3, 5}, {0, 1, 2, 3, 4, 5, 6}]   # which slot indices hold white stars


def white_slot(stage, slot):
    """(relative x, radius) of a white star slot in a stage, or None."""
    if slot not in LADDER_SLOTS[stage]:
        return None
    nw = LADDER_NW[stage]
    order = sorted(LADDER_SLOTS[stage]).index(slot)
    step = LADDER_STEP[stage]
    return (order - (nw - 1) / 2.0) * step, LADDER_WR[stage]


def draw_ladder(c, t, acc):
    lt = t - SHOT_T[1]
    draw_bg(c, acc, t, base=(9, 9, 18), strength=1.0, bg_image="backdrop_4x.png", bg_alpha=0.14)
    starfield(c, t, n=72, seed=23, alpha=0.75, avoid=lambda x, y: 200 < x < 1720 and 280 < y < 880)
    ha, hr = head_arrive(lt)
    headline(c, "Every frame in between.", alpha=ha, y=92, rise=hr)

    # active stage and transition progress
    k = 0 if lt < LADDER_T[1] else (1 if lt < LADDER_T[2] else 2)
    prev = max(k - 1, 0)
    t0 = LADDER_T[k]
    p = 1.0 if k == 0 else ease(c01((lt - t0) / 0.36))
    ex = mix(LADDER_EX[prev], LADDER_EX[k], p)

    cy = 420
    c.save()
    push = 1.0 + 0.022 * ease(c01(lt / LADDER_DUR))
    c.translate(960, 520)
    c.scale(push, push)
    c.translate(-960, -520)

    left_x, right_x = 960 - ex, 960 + ex
    # film-strip light line behind the stars
    sh = linear((left_x, cy), (right_x, cy), [(CYAN, 0.42, 0.0), (PURE_WHITE, 0.20, 0.5), (ORANGE, 0.42, 1.0)])
    rrect(c, left_x, cy - 1.6, max(2, right_x - left_x), 3.2, 1.6, shader=sh)

    # white stars
    if k > 0 and p < 1.0:
        out_a = 1 - ease(c01((lt - t0) / 0.16))
        for slot in range(7):
            ws = white_slot(prev, slot)
            if ws is None:
                continue
            glow(c, 960 + ws[0], cy, ws[1] * 2.2, PURE_WHITE, 0.22 * out_a)
            draw_star(c, 960 + ws[0], cy, ws[1], PURE_WHITE, alpha=out_a, scale=max(0.05, out_a))
    if k > 0:
        for j, slot in enumerate(sorted(LADDER_SLOTS[k])):
            ws = white_slot(k, slot)
            if ws is None:
                continue
            pop_t = c01((lt - t0 - 0.05 - 0.035 * j) / 0.36)
            sc = spring(pop_t)
            if sc <= 0.02:
                continue
            sc *= 1.0 + 0.045 * sin(lt * 4.0 + j * 0.75)          # gentle breathing
            wv = sin(pi * c01((lt - T_STEP - 0.05 * j) / 0.36)) if lt >= T_STEP else 0.0
            sc *= 1.0 + 0.20 * wv                                  # wave when the stepper lands
            x = 960 + ws[0]
            glow(c, x, cy, ws[1] * 2.5, PURE_WHITE, (0.26 + 0.22 * wv) * min(1.0, sc))
            draw_star(c, x, cy, ws[1], PURE_WHITE, halo=0.22, scale=sc, rot=-pi / 2 + 0.30 * wv * sin(lt * 9.0 + j))
            rp = c01((lt - t0 - 0.05 - 0.035 * j) / 0.42)
            ripple(c, x, cy, rp, PURE_WHITE, ws[1] * 0.8, ws[1] * 2.1, 0.5, 2.4)
            if wv > 0.01:
                ripple(c, x, cy, c01((lt - T_STEP - 0.05 * j) / 0.46), PURE_WHITE, ws[1] * 0.8, ws[1] * 2.4, 0.45, 2.2)
    else:
        ws = white_slot(0, 3)
        wv0 = sin(pi * c01((lt - T_STEP) / 0.36)) if lt >= T_STEP else 0.0
        sc0 = (0.86 + 0.14 * spring(c01((lt + 0.08) / 0.4))) * (1.0 + 0.045 * sin(lt * 4.0)) * (1.0 + 0.20 * wv0)
        draw_star(c, 960 + ws[0], cy, ws[1], PURE_WHITE, halo=0.30 + 0.2 * wv0, scale=sc0, core=PURE_WHITE)

    # endpoint stars
    e_sc = 1.0 + 0.035 * sin(lt * 4.6)
    wv_e = sin(pi * c01((lt - T_STEP) / 0.40)) if lt >= T_STEP else 0.0
    glow(c, left_x, cy, 200, CYAN, 0.22)
    glow(c, right_x, cy, 250, ORANGE, 0.22)
    draw_star(c, left_x, cy, 58, CYAN, halo=0.40, halo_col=CYAN, scale=e_sc * (1.0 + 0.10 * wv_e),
              rot=-pi / 2 + 0.05 * sin(lt * 2.7))
    draw_star(c, right_x, cy, 88, ORANGE, halo=0.40, halo_col=ORANGE, scale=e_sc * (1.0 + 0.09 * wv_e),
              rot=-pi / 2 + 0.05 * sin(lt * 2.4 + 1.3))

    # factor readout crossfades on each stage change
    fade = 1.0 if k == 0 else ease(c01((lt - t0) / 0.26))
    step_in = ease_out(c01((lt - T_STEP) / 0.32))
    readout_out = 1 - c01((lt - T_STEP) / 0.2)

    def factor_block(idx, a, dy=0.0):
        if a <= 0.004:
            return
        text(c, LADDER_FACTOR[idx], 960, 694 + dy, 122, weight=820, col=WHITE, alpha=a, rounded=True)
        text(c, LADDER_FPS[idx], 960, 788 + dy, 30, weight=500, col=WHITE, alpha=0.78 * a)

    if readout_out > 0:
        if k > 0 and fade < 1.0:
            factor_block(prev, 1 - fade, dy=-8 * fade)
        factor_block(k, fade * readout_out, dy=(1 - fade) * 8)

    # stepper pill: "any factor from 2 to 8"
    if step_in > 0.004:
        py = 694
        px, pw, ph = 960 - 178, 356, 94
        sc = 0.86 + 0.14 * spring(c01((lt - T_STEP) / 0.36))
        c.save()
        c.translate(960, py)
        c.scale(sc, sc)
        c.translate(-960, -py)
        rrect(c, px, py - ph / 2, pw, ph, 47, fill=(255, 255, 255), alpha=0.07 * step_in)
        rrect(c, px, py - ph / 2, pw, ph, 47, stroke=acc["primary"], alpha=0.55 * step_in, sw=2.0)
        text(c, "−", px + 54, py - 3, 46, weight=500, col=WHITE, alpha=0.72 * step_in)
        text(c, "+", px + pw - 54, py - 3, 46, weight=500, col=WHITE, alpha=0.72 * step_in)
        text(c, "6×", 960, py - 2, 52, weight=820, col=WHITE, alpha=step_in, rounded=True)
        c.restore()
        caption(c, "ANY FACTOR FROM 2 TO 8", 960, 792 + (1 - step_in) * 8, 16, alpha=0.60 * step_in, weight=650,
                tracking=0.24)
    c.restore()


# =================================================================== shot 3 (8.4-13.2): the app

WX, WY, WW, WH = 320, 150, 1280, 772
SIDEBAR_W = 318
SX0, SX1 = WX + 28, WX + SIDEBAR_W - 28       # 348 .. 610
VIEW_X, VIEW_Y, VIEW_W, VIEW_H = 664, 236, 884, 497

APP_DUR = 4.8
T_DROP = 0.40          # 8.80 clip lands in the queue
T_TILE = 1.50          # 9.90 the 4x tile is pressed
T_GO = 3.00            # 11.40 Interpolate is pressed
T_RUN = 0.85           # 0.85 s interpolation run
T_DONE = T_GO + 0.10 + T_RUN   # 12.35 result is ready (within the run timing below)
COMET_T0 = SHOT_T[2] + 0.05    # 8.45: comet starts crossing the viewport
COMET_DUR = T_DONE - 0.10      # 3.85 s travel, arrives as the wipe finishes


def _ui_label(c, s, x, y, alpha=0.45):
    text(c, s, x, y, 12, weight=650, col=WHITE, alpha=alpha, tracking=0.16, align="l")


def _clip_path(u, tq=None):
    """Comet path inside the viewport for progress u in 0..1 (x in local view coords, y)."""
    x = mix(96, VIEW_W - 96, u)
    y = VIEW_H * 0.60 - 84 * sin(u * pi)
    return x, y


def _draw_clip_content(c, t, quantized, half_rect, view_rect):
    """Synthetic star-comet clip. quantized=True steps time at 24 fps (the original)."""
    hx0, hy0, hw, hh = half_rect
    vx, vy, vw, vh = view_rect
    c.save()
    outer = sk.Path()
    outer.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(vx, vy, vw, vh), 14, 14))
    c.clipPath(outer, True)
    c.clipRect(sk.Rect.MakeXYWH(hx0, hy0, hw, hh), True)
    # night gradient across the full viewport (same in both halves)
    c.drawPaint(sk.Paint(Shader=linear((vx, vy), (vx + vw * 0.85, vy + vh),
                                       [((12, 16, 42), 1.0, 0.0), ((22, 18, 52), 1.0, 0.55), ((42, 20, 40), 1.0, 1.0)])))
    # still stars inside the clip
    xs, ys, rs, ph, sp, base = K._star_table(71, 46, int(vw), int(vh))
    for i in range(46):
        circle(c, vx + xs[i], vy + ys[i], rs[i], fill=(212, 226, 255), alpha=base[i] * 0.7)
    fps_q = 24.0

    def u_at(tt, quant):
        if quant:
            tq = np.floor(tt * fps_q) / fps_q
            return c01((tq - COMET_T0) / COMET_DUR)
        return c01((tt - COMET_T0) / COMET_DUR)

    def star_at(u):
        lx, ly = _clip_path(c01(u))
        return vx + lx, vy + ly

    # trail: the original steps in 1/24 s jumps, the result follows the smooth curve
    n_ghosts = 15
    hue = (255, 240, 224)
    for k in range(n_ghosts, 0, -1):
        if quantized:
            u_k = u_at(t - k * 0.020, True)
            a = (1 - k / (n_ghosts + 1)) ** 1.6 * 0.40
        else:
            u_k = u_at(t, False) - k * 0.0085
            a = (1 - k / (n_ghosts + 1)) ** 1.6 * 0.30
        gx, gy = star_at(u_k)
        circle(c, gx, gy, 19 - k * 0.55, fill=hue, alpha=a)
    sx, sy = star_at(u_at(t, quantized))
    glow(c, sx, sy, 120, PURE_WHITE, 0.30)
    draw_star(c, sx, sy, 26, PURE_WHITE, halo=0.30, core=PURE_WHITE)
    c.restore()


def draw_app(c, t, acc):
    lt = t - SHOT_T[2]
    draw_bg(c, acc, t, base=(8, 9, 18), strength=0.95, bg_image="backdrop_2x.png", bg_alpha=0.12)
    starfield(c, t, n=64, seed=37, alpha=0.6, avoid=lambda x, y: 220 < x < 1700 and 110 < y < 960)
    ha, hr = head_arrive(lt)
    headline(c, "Drop a clip. Pick a factor. Done.", alpha=ha, y=90, rise=hr)

    # ---------------- window frame
    c.save()
    pin = ease_out(c01(lt / 0.45))
    c.translate(0, (1 - pin) * 14)
    push = 1.0 + 0.022 * ease(c01(lt / APP_DUR))
    c.translate(WX + WW / 2, WY + WH / 2)
    c.scale(push, push)
    c.translate(-(WX + WW / 2), -(WY + WH / 2))
    soft_shadow(c, WX + WW / 2, WY + WH / 2 + 36, WW * 0.52, WH * 0.54, 0.5)
    glow(c, WX + WW / 2, WY + WH / 2, 760, acc["primary"], 0.10)
    rrect(c, WX, WY, WW, WH, 26, fill=(17, 18, 29), alpha=0.96)
    rrect(c, WX, WY, WW, WH, 26, stroke=(255, 255, 255), alpha=0.14, sw=1.5)

    # title bar
    for i, col in enumerate(((255, 95, 87), (254, 188, 46), (40, 200, 64))):
        circle(c, WX + 28 + i * 22, WY + 24, 6.5, fill=col, alpha=0.92)
    text(c, "Redshift", WX + WW / 2, WY + 24, 17, weight=600, col=WHITE, alpha=0.6)
    line(c, WX, WY + 46, WX + WW, WY + 46, WHITE, 0.08, 1.2, cap="butt")
    line(c, WX + SIDEBAR_W, WY + 46, WX + SIDEBAR_W, WY + WH, WHITE, 0.08, 1.2, cap="butt")

    # ---------------- sidebar
    # This Mac chip
    _ui_label(c, "THIS MAC", SX0, 222)
    rrect(c, SX0, 234, SX1 - SX0, 38, 11, fill=acc["primary"], alpha=0.10)
    rrect(c, SX0, 234, SX1 - SX0, 38, 11, stroke=acc["primary"], alpha=0.32, sw=1.2)
    circle(c, SX0 + 18, 253, 4.5, fill=acc["primary"], alpha=0.95)
    text(c, "Interpolation & blur ready", SX0 + 32, 253, 14, weight=600, col=WHITE, alpha=0.86, align="l")

    # Clips
    _ui_label(c, "CLIPS", SX0, 302)
    drop_a = 1 - span(lt, T_DROP, T_DROP + 0.20)
    row_a = span(lt, T_DROP, T_DROP + 0.20)
    if drop_a > 0.004:
        # dashed empty drop zone
        rect = (SX0, 314, SX1 - SX0, 64)
        c.save()
        p = sk.Paint(AntiAlias=True, Color=K.skcol(acc["primary"], 0.55 * drop_a),
                     Style=sk.Paint.kStroke_Style, StrokeWidth=1.6)
        p.setPathEffect(sk.DashPathEffect.Make([7.0, 6.0], 0.0))
        path = sk.Path()
        path.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(*rect), 12, 12))
        c.drawPath(path, p)
        c.restore()
        text(c, "Drop clips here", SX0 + (SX1 - SX0) / 2, 346, 15, weight=500, col=WHITE, alpha=0.55 * drop_a)
    if row_a > 0.004:
        c.save()
        c.translate((1 - row_a) * 14, 0)
        rrect(c, SX0, 314, SX1 - SX0, 64, 12, fill=(255, 255, 255), alpha=0.065 * row_a)
        rrect(c, SX0, 314, SX1 - SX0, 64, 12, stroke=(255, 255, 255), alpha=0.14 * row_a, sw=1.2)
        # thumbnail: tiny star poster
        rrect(c, SX0 + 8, 324, 60, 44, 7, fill=(24, 24, 50), alpha=row_a)
        draw_star(c, SX0 + 22, 346, 8, CYAN, alpha=row_a)
        draw_star(c, SX0 + 38, 346, 11, PURE_WHITE, alpha=row_a)
        draw_star(c, SX0 + 53, 346, 9, ORANGE, alpha=row_a)
        text(c, "stars_24fps.mp4", SX0 + 80, 337, 15, weight=600, col=WHITE, alpha=0.95 * row_a, align="l")
        text(c, "24 fps · 6 s · 1080p", SX0 + 80, 359, 13, weight=500, col=WHITE, alpha=0.52 * row_a, align="l")
        c.restore()

    # Interpolation tiles
    _ui_label(c, "INTERPOLATION", SX0, 408)
    TW, TH, TG = 82, 74, 8
    tile_y = 420
    tile_cx = []
    selected = 1 if lt >= T_TILE else 0
    press_t = beat_pulse(lt, T_TILE, 0.18)
    for i, lab in enumerate(("2×", "4×", "8×")):
        tx = SX0 + i * (TW + TG)
        tcx, tcy = tx + TW / 2, tile_y + TH / 2
        tile_cx.append(tcx)
        sel = 1.0 if i == selected else 0.0
        if i == selected and lt >= T_TILE and lt < T_TILE + 0.24:
            sel = ease(c01((lt - T_TILE) / 0.24))
        hover = 1.0 if i == 1 else 0.0
        hover_a = hover * span(lt, T_TILE - 0.36, T_TILE - 0.24) * (1 - span(lt, T_TILE - 0.02, T_TILE + 0.08))
        sc = 1.0 - 0.05 * (press_t if i == 1 else 0.0)
        c.save()
        c.translate(tcx, tcy)
        c.scale(sc, sc)
        c.translate(-tcx, -tcy)
        if sel > 0.004:
            rrect(c, tx, tile_y, TW, TH, 14, shader=linear((tx, tile_y), (tx + TW, tile_y + TH),
                                                          [(acc["light"], 0.95 * sel, 0.0), (acc["primary"], 0.95 * sel, 1.0)]))
            rrect(c, tx, tile_y, TW, TH, 14, fill=(255, 255, 255), alpha=0.93 * (1 - sel))
        if sel < 0.996:
            rrect(c, tx, tile_y, TW, TH, 14, fill=(255, 255, 255), alpha=0.07 * (1 - sel))
        rrect(c, tx, tile_y, TW, TH, 14, stroke=(255, 255, 255), alpha=0.10 + 0.4 * hover_a, sw=1.4 + 0.8 * hover_a)
        col = mix_rgb(WHITE, INK, sel)
        text(c, lab, tcx, tcy - 1, 25, weight=650, col=col, alpha=0.86 + 0.14 * sel)
        c.restore()
    # output line under tiles
    out_new = ease(c01((lt - T_TILE) / 0.26))
    if out_new < 1:
        text(c, "Output 24 → 48 fps", WX + SIDEBAR_W / 2, 522 - 5 * 0, 14, weight=500, col=WHITE, alpha=0.66 * (1 - out_new))
    if out_new > 0:
        text(c, "Output 24 → 96 fps", WX + SIDEBAR_W / 2, 522 + (1 - out_new) * 5, 14, weight=600, col=acc["light"],
             alpha=0.95 * out_new)

    # Motion blur row
    _ui_label(c, "MOTION BLUR", SX0, 564)
    text(c, "Motion Blur", SX0, 590, 15, weight=500, col=WHITE, alpha=0.86, align="l")
    sw_x, sw_y, sw_w, sw_h = SX1 - 44, 577, 44, 26
    rrect(c, sw_x, sw_y, sw_w, sw_h, 13, fill=acc["primary"], alpha=0.88)
    circle(c, sw_x + sw_w - 13, sw_y + 13, 9.5, fill=PURE_WHITE, alpha=0.96)
    line(c, SX0, 618, SX1, 618, WHITE, 0.08, 1.2, cap="butt")

    # Save to
    _ui_label(c, "SAVE TO", SX0, 642)
    name_a = ease(c01((lt - T_TILE) / 0.26))
    if name_a < 1:
        text(c, "stars_24fps_2x.mov", SX0, 668, 14, weight=500, col=WHITE, alpha=0.66 * (1 - name_a), align="l")
    if name_a > 0:
        text(c, "stars_24fps_4x.mov", SX0, 668, 14, weight=500, col=WHITE, alpha=0.66 * name_a, align="l")
    text(c, "Same folder · HEVC · audio copied", SX0, 692, 13, weight=500, col=WHITE, alpha=0.48, align="l")

    # Interpolate button
    bx, by, bw, bh = SX0, 812, SX1 - SX0, 58
    bcx, bcy = bx + bw / 2, by + bh / 2
    go_click = beat_pulse(lt, T_GO, 0.20)
    running = T_GO <= lt < T_DONE
    done = lt >= T_DONE
    prog = ease(c01((lt - T_GO - 0.08) / T_RUN))
    hover_go = span(lt, T_GO - 0.34, T_GO - 0.20) * (1 - span(lt, T_GO - 0.02, T_GO + 0.08))
    c.save()
    bsc = 1.0 - 0.04 * go_click
    c.translate(bcx, bcy)
    c.scale(bsc, bsc)
    c.translate(-bcx, -bcy)
    if running:
        rrect(c, bx, by, bw, bh, 16, fill=(255, 255, 255), alpha=0.08)
        c.save()
        clip = sk.Path()
        clip.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(bx, by, bw, bh), 16, 16))
        c.clipPath(clip, True)
        rrect(c, bx, by, bw * prog, bh, 16, fill=acc["primary"], alpha=0.55)
        c.restore()
        text(c, f"Interpolating… {int(round(prog * 100))}%", bcx, bcy - 1, 18, weight=600, col=WHITE, alpha=0.96)
    elif done:
        rrect(c, bx, by, bw, bh, 16, shader=linear((bx, by), (bx + bw, by + bh),
                                                   [(acc["light"], 0.96, 0.0), (acc["primary"], 0.96, 1.0)]))
        icon(c, "check", bcx - 76, bcy, 22, INK, 0.95, sw=0.2)
        text(c, "Done · 96 fps", bcx + 10, bcy - 1, 19, weight=650, col=INK, alpha=0.98)
    else:
        rrect(c, bx, by, bw, bh, 16, shader=linear((bx, by), (bx + bw, by + bh),
                                                   [(acc["light"], 0.96, 0.0), (acc["primary"], 0.96, 1.0)]))
        rrect(c, bx, by, bw, bh, 16, stroke=PURE_WHITE, alpha=0.5 * hover_go, sw=2.0)
        text(c, "Interpolate", bcx, bcy - 1, 20, weight=700, col=INK, alpha=0.98)
    c.restore()

    # ---------------- canvas viewport
    wipe_frac = mix(0.22, 0.66, ease(c01((lt - T_GO - 0.08) / T_RUN)))
    wipe_x = VIEW_X + VIEW_W * wipe_frac
    view_rect = (VIEW_X, VIEW_Y, VIEW_W, VIEW_H)
    # clipped halves: left quantized (original 24 fps), right smooth (interpolated)
    left_rect = (VIEW_X, VIEW_Y, wipe_x - VIEW_X, VIEW_H)
    right_rect = (wipe_x, VIEW_Y, VIEW_X + VIEW_W - wipe_x, VIEW_H)
    _draw_clip_content(c, t, True, left_rect, view_rect)
    _draw_clip_content(c, t, False, right_rect, view_rect)
    # border
    rr = sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(*view_rect), 14, 14)
    c.drawRRect(rr, sk.Paint(AntiAlias=True, Color=K.skcol(WHITE, 0.16), Style=sk.Paint.kStroke_Style, StrokeWidth=1.5))
    # wipe divider + handle
    line(c, wipe_x, VIEW_Y + 14, wipe_x, VIEW_Y + VIEW_H - 14, PURE_WHITE, 0.92, 2.6)
    glow(c, wipe_x, VIEW_Y + VIEW_H / 2, 90, PURE_WHITE, 0.25)
    circle(c, wipe_x, VIEW_Y + VIEW_H / 2, 21, fill=(22, 22, 34), alpha=0.92)
    circle(c, wipe_x, VIEW_Y + VIEW_H / 2, 21, stroke=PURE_WHITE, alpha=0.85, sw=2.0)
    icon(c, "prev", wipe_x - 6, VIEW_Y + VIEW_H / 2, 12, PURE_WHITE, 0.85)
    icon(c, "next", wipe_x + 7, VIEW_Y + VIEW_H / 2, 12, PURE_WHITE, 0.85)
    # gentle accent flash over the preview when 4x is picked and when the run is done
    tile_flash = sin(pi * c01((lt - T_TILE) / 0.45)) if lt >= T_TILE else 0.0
    done_flash = sin(pi * c01((lt - T_DONE) / 0.45)) if lt >= T_DONE else 0.0
    pv_flash = max(0.22 * tile_flash, 0.20 * done_flash)
    if pv_flash > 0.004:
        glow(c, VIEW_X + VIEW_W / 2, VIEW_Y + VIEW_H / 2, 560, acc["primary"], pv_flash)
    # labels
    ly_l = VIEW_Y + 30
    lw = 86
    rrect(c, VIEW_X + 16, ly_l - 15, lw, 30, 15, fill=(10, 11, 20), alpha=0.62)
    text(c, "Original", VIEW_X + 16 + lw / 2, ly_l, 14, weight=600, col=WHITE, alpha=0.9)
    done_a = span(lt, T_DONE, T_DONE + 0.22)
    done_pop = 0.92 + 0.08 * spring(c01((lt - T_DONE) / 0.34))
    rw = mix(106, 190, done_a)
    rx0 = VIEW_X + VIEW_W - 16 - rw
    c.save()
    c.translate(rx0 + rw / 2, ly_l)
    c.scale(mix(1.0, done_pop, done_a), mix(1.0, done_pop, done_a))
    c.translate(-(rx0 + rw / 2), -ly_l)
    if done_a > 0.004:
        rrect(c, rx0, ly_l - 15, rw, 30, 15, shader=linear((rx0, ly_l), (rx0 + rw, ly_l),
                                                          [(acc["light"], 0.95 * done_a, 0.0), (acc["primary"], 0.95 * done_a, 1.0)]))
    rrect(c, rx0, ly_l - 15, rw, 30, 15, fill=(10, 11, 20), alpha=0.62 * (1 - done_a))
    if done_a < 1:
        text(c, "Interpolated", VIEW_X + VIEW_W - 16 - 53, ly_l, 14, weight=600, col=WHITE, alpha=0.9 * (1 - done_a))
    if done_a > 0:
        text(c, "Interpolated · 96 fps", rx0 + rw / 2, ly_l, 14, weight=650, col=INK, alpha=0.96 * done_a)
    c.restore()

    # floating transport bar
    tcx, tcy = VIEW_X + VIEW_W / 2, 792
    rrect(c, tcx - 200, tcy - 24, 400, 48, 24, fill=(255, 255, 255), alpha=0.07)
    rrect(c, tcx - 200, tcy - 24, 400, 48, 24, stroke=(255, 255, 255), alpha=0.14, sw=1.2)
    icon(c, "prev", tcx - 158, tcy, 15, PURE_WHITE, 0.82)
    icon(c, "play", tcx - 112, tcy, 17, PURE_WHITE, 0.95)
    icon(c, "next", tcx - 66, tcy, 15, PURE_WHITE, 0.82)
    u_play = c01((t - COMET_T0) / COMET_DUR)
    progress_bar(c, tcx + 60, tcy, 110, u_play, acc["primary"], alpha=0.95, knob=5.0, height=4.0)

    # result line under the viewport
    if lt < T_DONE:
        text(c, "Original 24 fps  ·  Output 96 fps", VIEW_X + VIEW_W / 2, 872, 16, weight=500, col=WHITE, alpha=0.45)
    else:
        ra = span(lt, T_DONE, T_DONE + 0.24)
        text(c, "Result  ·  24 → 96 frames  ·  96 fps  ·  audio copied", VIEW_X + VIEW_W / 2, 872 + (1 - ra) * 6, 17,
             weight=600, col=WHITE, alpha=0.78 * ra)

    # ---------------- cursor
    if not HIDE_CURSOR:
        ca = 0.95
        cs = 1.2
        if lt < T_DROP + 0.34:
            q = ease_out(c01(lt / (T_DROP + 0.04)))
            px, py = mix(1090, 479, q), mix(690, 350, q)
            # the clip being dragged to the queue
            ga = 1 - ease(c01((lt - T_DROP + 0.06) / 0.08))
            if ga > 0.004:
                gsc = mix(1.0, 0.84, ease(c01(lt / T_DROP)))
                gcx, gcy = px + 118, py + 6
                c.save()
                c.translate(gcx, gcy)
                c.scale(gsc, gsc)
                c.translate(-gcx, -gcy)
                soft_shadow(c, gcx, gcy + 16, 130, 40, 0.4 * ga)
                rrect(c, gcx - 112, gcy - 30, 224, 60, 14, fill=(22, 23, 38), alpha=0.95 * ga)
                rrect(c, gcx - 112, gcy - 30, 224, 60, 14, stroke=acc["primary"], alpha=0.7 * ga, sw=1.8)
                rrect(c, gcx - 102, gcy - 21, 58, 42, 8, fill=(26, 26, 54), alpha=ga)
                draw_star(c, gcx - 89, gcy, 8, CYAN, alpha=ga)
                draw_star(c, gcx - 73, gcy, 11, PURE_WHITE, alpha=ga)
                draw_star(c, gcx - 58, gcy, 9, ORANGE, alpha=ga)
                text(c, "stars_24fps.mp4", gcx - 34, gcy - 7, 15, weight=600, col=WHITE, alpha=0.95 * ga, align="l")
                text(c, "Drop to add", gcx - 34, gcy + 13, 13, weight=500, col=acc["light"], alpha=0.8 * ga, align="l")
                c.restore()
        elif lt < T_TILE + 0.24:
            q = ease(c01((lt - (T_DROP + 0.34)) / 0.45))
            px, py = mix(479, tile_cx[1] - 2, q), mix(350, tile_y + TH / 2 - 2, q)
            hover_go = beat_pulse(lt, T_TILE, 0.2)
            cs = 1.2 - 0.16 * hover_go
        elif lt < T_GO - 0.28:
            q = ease(c01((lt - (T_TILE + 0.24)) / (T_GO - 0.28 - T_TILE - 0.24)))
            px, py = mix(tile_cx[1] - 2, bcx - 4, q), mix(tile_y + TH / 2 - 2, bcy - 2, q)
            cs = 1.2 - 0.18 * beat_pulse(lt, T_GO, 0.2)
        else:
            q = ease_out(c01((lt - (T_GO - 0.28)) / 0.5))
            px, py = mix(bcx - 4, bcx + 14, q), mix(bcy - 2, bcy + 12, q)
            cs = 1.2 - 0.18 * beat_pulse(lt, T_GO, 0.2)
        cursor(c, px, py, cs, ca)
        ripple(c, 479, 350, c01((lt - T_DROP) / 0.46), acc["light"], 12, 120, 0.55, 2.6)
        ripple(c, tile_cx[1], tile_y + TH / 2, c01((lt - T_TILE) / 0.42), acc["light"], 10, 58, 0.6, 2.4)
        ripple(c, bcx, bcy, c01((lt - T_GO) / 0.44), acc["light"], 10, 64, 0.65, 2.6)
    c.restore()


# =================================================================== shot 4 (13.2-16.8): motion blur + slow motion

BLUR_DUR = 3.6
T_SWITCH = 0.75        # 13.95 motion blur switched on
T_DRAG0, T_DRAG1 = 1.10, 1.75    # 14.30 - 14.95 strength dragged 20 -> 62
T_SPEED = 2.20         # 15.40 0.5x selected


def draw_blur_speed(c, t, acc):
    lt = t - SHOT_T[3]
    draw_bg(c, acc, t, base=(9, 9, 18), strength=1.0, bg_image="backdrop_4x.png", bg_alpha=0.13)
    starfield(c, t, n=66, seed=41, alpha=0.65, avoid=lambda x, y: 140 < x < 1790 and 180 < y < 930)
    ha, hr = head_arrive(lt)
    headline(c, "Motion blur. Slow motion.", alpha=ha, y=90, rise=hr)

    lx, ly, lw, lh = 150, 204, 770, 700
    rx = 1000
    ccx = lx + lw / 2

    # ---------------- cards
    for x in (lx, rx):
        soft_shadow(c, x + lw / 2, ly + lh / 2 + 34, lw * 0.56, lh * 0.52, 0.45)
        rrect(c, x, ly, lw, lh, 30, fill=(16, 17, 28), alpha=0.92)
        rrect(c, x, ly, lw, lh, 30, stroke=(255, 255, 255), alpha=0.12, sw=1.5)

    # ---------------- left: motion blur
    _ui_label(c, "MOTION BLUR", lx + 44, ly + 56, alpha=0.55)
    px, py, pw, ph = lx + 44, ly + 88, lw - 88, 300
    on_amt = span(lt, T_SWITCH, T_SWITCH + 0.22)
    e_s = ease(c01((lt - T_DRAG0) / (T_DRAG1 - T_DRAG0)))
    s_val = mix(0.20, 0.62, e_s)                 # strength used by the preview
    strength = int(round(mix(20, 62, e_s)))

    c.save()
    clip = sk.Path()
    clip.addRRect(sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(px, py, pw, ph), 18, 18))
    c.clipPath(clip, True)
    c.drawPaint(sk.Paint(Shader=linear((px, py), (px + pw * 1.1, py + ph),
                                       [((11, 14, 36), 1.0, 0.0), ((22, 17, 46), 1.0, 0.55), ((42, 20, 38), 1.0, 1.0)])))
    xs, ys, rs, phs, sps, base = K._star_table(83, 34, int(pw), int(ph))
    for i in range(34):
        circle(c, px + xs[i], py + ys[i], rs[i], fill=(212, 226, 255), alpha=base[i] * 0.75)
    # the comet: oscillates gently along an arc
    tau = 0.50 + 0.22 * sin((t - SHOT_T[3]) * 1.25)
    span_tau = mix(0.030, 0.36, s_val * on_amt)          # trail length in tau units
    n_g = int(round(mix(1, 15, on_amt)))                 # ghost count
    if on_amt > 0.01 and n_g > 1:
        for k in range(n_g, 0, -1):
            tk = tau - span_tau * k / n_g
            gx = px + mix(90, pw - 90, tk)
            gy = py + ph * 0.56 - 76 * sin(tk * pi)
            a = (1 - k / (n_g + 1)) ** 1.5 * 0.62 * on_amt
            circle(c, gx, gy, 17 - k * 0.35, fill=(255, 238, 222), alpha=a)
        # soft smear between the ghosts
        for k in range(n_g, 0, -1):
            tk = tau - span_tau * (k - 0.5) / n_g
            gx = px + mix(90, pw - 90, tk)
            gy = py + ph * 0.56 - 76 * sin(tk * pi)
            circle(c, gx, gy + 1.5, 20, fill=(255, 230, 214), alpha=0.05 * on_amt)
    hx = px + mix(90, pw - 90, tau)
    hy = py + ph * 0.56 - 76 * sin(tau * pi)
    glow(c, hx, hy, 130, PURE_WHITE, 0.30)
    draw_star(c, hx, hy, 25, PURE_WHITE, halo=0.28, core=PURE_WHITE)
    c.restore()
    # preview border
    rr = sk.RRect.MakeRectXY(sk.Rect.MakeXYWH(px, py, pw, ph), 18, 18)
    c.drawRRect(rr, sk.Paint(AntiAlias=True, Color=K.skcol(WHITE, 0.12), Style=sk.Paint.kStroke_Style, StrokeWidth=1.4))

    # switch row
    sw_cy = ly + 438
    text(c, "Motion Blur", lx + 44, sw_cy - 1, 27, weight=600, col=WHITE, alpha=0.95, align="l")
    sw_x, sw_y, sw_w, sw_h = lx + lw - 44 - 68, sw_cy - 18, 68, 36
    rrect(c, sw_x, sw_y, sw_w, sw_h, 18, fill=mix_rgb((255, 255, 255), acc["primary"], on_amt), alpha=mix(0.16, 0.95, on_amt))
    if on_amt > 0.02:
        glow(c, sw_x + sw_w / 2, sw_cy, 70, acc["primary"], 0.30 * on_amt)
    circle(c, sw_x + 18 + 32 * on_amt, sw_cy, 14, fill=PURE_WHITE, alpha=0.97)

    # slider
    sl_x0, sl_x1, sl_y = lx + 44, lx + lw - 44, ly + 540
    text(c, "Strength", sl_x0, sl_y - 46, 18, weight=500, col=WHITE, alpha=0.62, align="l")
    text(c, str(strength), sl_x1, sl_y - 46, 23, weight=650, col=WHITE, alpha=mix(0.55, 0.96, on_amt), align="r")
    rrect(c, sl_x0, sl_y - 4, sl_x1 - sl_x0, 8, 4, fill=(255, 255, 255), alpha=0.13)
    kx = sl_x0 + (sl_x1 - sl_x0) * s_val
    fill_w = kx - sl_x0
    if fill_w > 2:
        rrect(c, sl_x0, sl_y - 4, fill_w, 8, 4, fill=acc["primary"], alpha=mix(0.45, 0.95, on_amt))
    dragging = T_DRAG0 <= lt <= T_DRAG1
    circle(c, kx, sl_y, 22 if dragging else 25, fill=acc["primary"], alpha=0.18 * mix(0.5, 1.0, on_amt))
    circle(c, kx, sl_y, 13.5 if dragging else 12.5, fill=PURE_WHITE, alpha=mix(0.72, 1.0, on_amt))
    caption(c, "Softer motion, on every output frame.", ccx, ly + 628, 19, alpha=0.50)

    # ---------------- right: speed
    _ui_label(c, "SPEED", rx + 44, ly + 56, alpha=0.55)
    seg_x, seg_y, seg_w, seg_h = rx + 44, ly + 88, lw - 88, 68
    seg_w3 = seg_w / 3.0
    rrect(c, seg_x, seg_y, seg_w, seg_h, 20, fill=(255, 255, 255), alpha=0.06)
    rrect(c, seg_x, seg_y, seg_w, seg_h, 20, stroke=(255, 255, 255), alpha=0.09, sw=1.2)
    sel_p = ease(c01((lt - T_SPEED) / 0.24))
    pill_x = seg_x + 6 + sel_p * seg_w3
    rrect(c, pill_x, seg_y + 6, seg_w3 - 12, seg_h - 12, 15, fill=acc["primary"], alpha=0.95)
    labels = ["1×", "0.5×", "0.25×"]
    for i, lab in enumerate(labels):
        a_sel = max(0.0, 1.0 - abs(sel_p - i))
        col = mix_rgb((238, 235, 232), INK, a_sel)
        text(c, lab, seg_x + seg_w3 * (i + 0.5), seg_y + seg_h / 2 - 1, 25, weight=650, col=col, alpha=0.76 + 0.22 * a_sel)

    # duration
    rc = rx + lw / 2
    _ui_label_center = lambda s, x, y, a: text(c, s, x, y, 15, weight=650, col=WHITE, alpha=a, tracking=0.16)
    _ui_label_center("DURATION", rc, ly + 214, 0.5)
    sel_t = ease(c01((lt - T_SPEED) / 0.28))
    if sel_t < 1:
        text(c, "00:06", rc, ly + 300 - 10 * sel_t, 106, weight=820, col=WHITE, alpha=0.96 * (1 - sel_t), rounded=True)
    if sel_t > 0:
        text(c, "00:12", rc, ly + 300 + 10 * (1 - sel_t), 106, weight=820, col=WHITE, alpha=0.96 * sel_t, rounded=True)

    # bars
    b_x0 = rx + 170
    b1_y, b2_y = ly + 432, ly + 482
    text(c, "Original", rx + 44, b1_y, 17, weight=500, col=WHITE, alpha=0.62, align="l")
    text(c, "Result", rx + 44, b2_y, 17, weight=500, col=WHITE, alpha=0.62, align="l")
    rrect(c, b_x0, b1_y - 6, 260, 12, 6, fill=(255, 255, 255), alpha=0.28)
    res_w = mix(260, 520, sel_t)
    rrect(c, b_x0, b2_y - 6, 260, 12, 6, fill=(255, 255, 255), alpha=0.08)
    rrect(c, b_x0, b2_y - 6, res_w, 12, 6, fill=acc["primary"], alpha=0.92)
    glow(c, b_x0 + res_w, b2_y, 46, acc["primary"], 0.35)

    # captions
    if sel_t < 1:
        caption(c, "Normal speed · 1×", rc, ly + 560, 22, alpha=0.60 * (1 - sel_t), weight=500)
    if sel_t > 0:
        caption(c, "Slow motion · 0.5× · interpolated", rc, ly + 560 + (1 - sel_t) * 6, 22, alpha=0.78 * sel_t, weight=500)
    caption(c, "Time-lapse drops frames at 2× · 4× · 8×", rc, ly + 606, 17, alpha=0.45)

    # ---------------- cursor
    if not HIDE_CURSOR:
        cs = 1.2
        if lt < T_SWITCH:
            q = ease_out(c01((lt - 0.06) / 0.52))
            px_c, py_c = mix(690, sw_x + 36, q), mix(760, sw_cy, q)
            cs = 1.2 - 0.16 * beat_pulse(lt, T_SWITCH, 0.2)
        elif lt < T_DRAG0:
            q = ease(c01((lt - T_SWITCH - 0.02) / (T_DRAG0 - T_SWITCH - 0.04)))
            px_c, py_c = mix(sw_x + 36, sl_x0 + (sl_x1 - sl_x0) * 0.20, q), mix(sw_cy, sl_y, q)
        elif lt <= T_DRAG1:
            px_c, py_c = kx, sl_y
            cs = 0.94
        elif lt < T_SPEED + 0.12:
            q = ease(c01((lt - T_DRAG1 - 0.02) / 0.30))
            px_c, py_c = mix(kx, seg_x + seg_w3 * 1.5, q), mix(sl_y, seg_y + seg_h / 2, q)
            cs = 1.2 - 0.16 * beat_pulse(lt, T_SPEED, 0.2) - 0.06 * (1 - span(lt, T_DRAG1, T_DRAG1 + 0.15))
        else:
            px_c, py_c = seg_x + seg_w3 * 1.5, seg_y + seg_h / 2
            cs = 1.2 - 0.16 * beat_pulse(lt, T_SPEED, 0.2)
        cursor(c, px_c, py_c, cs, 0.95)
        ripple(c, sw_x + 36, sw_cy, c01((lt - T_SWITCH) / 0.42), acc["light"], 10, 54, 0.6, 2.4)
        ripple(c, seg_x + seg_w3 * 1.5, seg_y + seg_h / 2, c01((lt - T_SPEED) / 0.42), acc["light"], 10, 58, 0.6, 2.4)


# =================================================================== shot 5 (16.8-20.4): on-device + CLI

TYPE_T0, TYPE_DUR = 0.15, 0.80          # 16.95 - 17.75 typing
OUT_T = [1.30, 1.65, 2.00]              # 18.10, 18.45, 18.80 output lines
ROW_T = [0.0, 0.72, 1.42]               # 16.8, 17.52, 18.22 reason rows
TOOL_T = 1.95                           # 18.75 VideoToolbox line
PROMPT_T0 = 2.35                        # 19.15 fresh prompt

CMD = "redshift stars_24fps.mp4 --factor 4 --blur 60"


def draw_offline(c, t, acc):
    lt = t - SHOT_T[4]
    draw_bg(c, acc, t, base=(8, 9, 18), strength=1.0, bg_image="backdrop_8x.png", bg_alpha=0.12)
    starfield(c, t, n=66, seed=47, alpha=0.62, avoid=lambda x, y: 140 < x < 1800 and 110 < y < 900)
    ha, hr = head_arrive(lt)
    headline(c, "On-device. No network.", alpha=ha, y=90, rise=hr)

    # ---------------- terminal
    tx, ty, tw, th = 150, 210, 900, 640
    soft_shadow(c, tx + tw / 2, ty + th / 2 + 34, tw * 0.54, th * 0.54, 0.48)
    rrect(c, tx, ty, tw, th, 22, fill=(11, 12, 21), alpha=0.95)
    rrect(c, tx, ty, tw, th, 22, stroke=(255, 255, 255), alpha=0.13, sw=1.5)
    for i, col in enumerate(((255, 95, 87), (254, 188, 46), (40, 200, 64))):
        circle(c, tx + 34 + i * 22, ty + 27, 6.5, fill=col, alpha=0.9)
    text(c, "redshift — zsh", tx + tw / 2, ty + 27, 16, weight=500, col=WHITE, alpha=0.5)
    line(c, tx, ty + 54, tx + tw, ty + 54, WHITE, 0.08, 1.2, cap="butt")
    line_flash = 0.0
    for t_line in OUT_T:
        if lt >= t_line:
            line_flash = max(line_flash, sin(pi * c01((lt - t_line) / 0.30)))
    if line_flash > 0.004:
        glow(c, tx + tw / 2, ty + th / 2, 600, acc["primary"], 0.20 * line_flash)

    mx = tx + 44
    y0 = ty + 130
    lh = 58
    fs = 24
    # prompt + typing command
    text(c, "$", mx, y0, fs, col=acc["primary"], alpha=0.95, mono=True, align="l")
    cmd_w_full = K.text_width(CMD, fs, 500, False, 0.0, True)
    n_typed = int(round(len(CMD) * c01((lt - TYPE_T0) / TYPE_DUR)))
    typed = CMD[:n_typed]
    cmd_x = mx + 34
    text(c, typed, cmd_x, y0, fs, weight=500, col=WHITE, alpha=0.94, mono=True, align="l")
    typing = TYPE_T0 <= lt < TYPE_T0 + TYPE_DUR
    # block cursor on line 0 while typing, then new prompt cursor on the last line
    tw_typed = K.text_width(typed, fs, 500, False, 0.0, True)
    if typing or (lt < OUT_T[0] + 0.10 and lt >= TYPE_T0 + TYPE_DUR and (t * 2) % 1 < 0.55):
        rrect(c, cmd_x + tw_typed + 6, y0 - 15, 12, 30, 2, fill=acc["primary"], alpha=0.85 if typing else 0.55)

    # output lines arrive on the beat (18.10, 18.45, 18.80 s)
    for idx, (t_line, s_line, pre, pcol, ac) in enumerate((
        (OUT_T[0], "stars_24fps_4x.mov", "→", acc["primary"], 0.92),
        (OUT_T[1], "24 → 96 fps · HEVC · audio copied", None, None, 0.72),
        (OUT_T[2], "motion blur 60 · on-device · 8.2 s", None, None, 0.56),
    ), start=1):
        a = span(lt, t_line, t_line + 0.24)
        if a > 0.004:
            yy = y0 + lh * idx + (1 - a) * 10
            x = mx
            if pre:
                w = text(c, pre, x, yy, fs, col=acc["primary"], alpha=0.92 * a, mono=True, align="l")
                x += w + 14
            text(c, s_line, x, yy, fs, weight=500, col=WHITE, alpha=ac * a, mono=True, align="l")

    # fresh prompt + blinking cursor
    p_a = span(lt, PROMPT_T0, PROMPT_T0 + 0.23)
    if p_a > 0.004:
        py = y0 + lh * 4
        text(c, "$", mx, py, fs, col=acc["primary"], alpha=0.95 * p_a, mono=True, align="l")
        blink = 0.85 if ((t * 2.2) % 1 < 0.58) else 0.18
        rrect(c, mx + 32, py - 15, 12, 30, 2, fill=acc["light"], alpha=blink * p_a)

    # ---------------- right: three reasons
    rows = [
        ("lock", "No upload", "Files never leave your Mac."),
        ("sparkle", "No download", "Interpolation ships with macOS."),
        ("queue", "App + CLI", "One engine, two front ends."),
    ]
    ix, icx = 1136, 1168
    ic_y = [350, 520, 690]
    for i, (ic_name, title, sub) in enumerate(rows):
        rt = ROW_T[i]
        if i == 0:
            a = mix(0.45, 1.0, span(lt, rt, rt + 0.26))
            slide = 1 - span(lt, rt, rt + 0.26)
            flash = 0.0
        else:
            a = span(lt, rt, rt + 0.36)
            slide = 1 - ease_out(c01((lt - rt) / 0.36))
            flash = sin(pi * c01((lt - rt) / 0.50)) if lt > rt else 0.0
        dx = slide * 76
        yy = ic_y[i]
        c.save()
        c.translate(dx, 0)
        glow(c, ix + 32, yy, 130, acc["primary"], (0.10 + 0.34 * flash) * a)
        rrect(c, ix, yy - 32, 64, 64, 19, fill=acc["primary"], alpha=(0.14 + 0.20 * flash) * a)
        rrect(c, ix, yy - 32, 64, 64, 19, stroke=acc["primary"], alpha=(0.42 + 0.5 * flash) * a, sw=1.5 + 0.8 * flash)
        icon(c, ic_name, icx, yy, 30 + 4 * flash, acc["light"], 0.95 * a, sw=0.16)
        text(c, title, ix + 92, yy - 13, 30, weight=650, col=WHITE, alpha=0.96 * a, align="l")
        text(c, sub, ix + 92, yy + 21, 19, weight=500, col=WHITE, alpha=0.58 * a, align="l")
        c.restore()
    a4 = span(lt, TOOL_T, TOOL_T + 0.28)
    text(c, "VideoToolbox VTFrameProcessor", ix + 4, 800, 18, weight=650, col=acc["light"], alpha=0.78 * a4, align="l",
         tracking=0.02)
    caption(c, "Everything runs on Apple silicon.", ix + 4, 832, 17, alpha=0.45 * a4, align="l")


# =================================================================== shot 6 (20.4-24.0): end card


def draw_end(c, t, acc):
    lt = t - SHOT_T[5]
    draw_bg(c, acc, t, base=(9, 8, 17), strength=1.05, bg_image="backdrop_icon.png", bg_alpha=0.30)
    starfield(c, t, n=84, seed=31, alpha=0.65, avoid=lambda x, y: 480 < x < 1440 and 120 < y < 860)
    c.save()
    push = 1.0 + 0.02 * ease(c01(lt / 3.3))
    c.translate(960, 520)
    c.scale(push, push)
    c.translate(-960, -520)

    icy = 330
    burst = max(0.0, 1 - lt / 0.9) ** 2
    glow(c, 960, icy, 420, acc["primary"], 0.20 + 0.26 * burst)
    soft_shadow(c, 960, icy + 150, 190, 46, 0.5)
    draw_icon(c, 960, icy, 230, 1.0)

    # sparkles burst outward from the icon on the final chord
    if lt < 0.95:
        p = ease_out(c01(lt / 0.75))
        al = (1 - c01(lt / 0.9)) ** 1.2
        for j, (ang, d0, d1, r) in enumerate(((-2.55, 140, 250, 12), (-0.62, 150, 262, 14), (0.42, 142, 246, 10),
                                              (2.58, 148, 252, 11), (-1.5, 160, 240, 9), (1.35, 156, 248, 10))):
            dist = mix(d0, d1, p)
            sx, sy = 960 + cos(ang) * dist, icy + sin(ang) * dist
            draw_star(c, sx, sy, r, PURE_WHITE, alpha=0.85 * al, halo=0.35, halo_col=acc["light"])

    text(c, "Redshift", 960, 566, 122, weight=820, col=WHITE, alpha=1.0, rounded=True)
    a1 = mix(0.28, 1.0, span(lt, 0.10, 0.42))
    text(c, "Make any clip smoother.", 960, 654 + (1 - span(lt, 0.10, 0.42)) * 10, 32, weight=500, col=WHITE, alpha=0.84 * a1)
    a2 = span(lt, 0.34, 0.68)
    text(c, "FREE FOR NONCOMMERCIAL USE   ·   macOS 15.4+   ·   APPLE SILICON", 960, 722 + (1 - a2) * 8, 16,
         weight=650, col=WHITE, alpha=0.56 * a2, tracking=0.22)
    a3 = span(lt, 0.50, 0.86)
    text(c, "github.com/PandaUprising/Redshift", 960, 780 + (1 - a3) * 8, 26, weight=600, col=acc["light"],
         alpha=0.92 * a3)
    c.restore()


# =================================================================== scene + CLI


def scene(t, frame):
    c = K.surface().getCanvas()
    c.save()
    c.resetMatrix()
    acc = accent(t)
    if t < SHOT_T[1]:
        draw_title(c, t, acc)
    elif t < SHOT_T[2]:
        draw_ladder(c, t, acc)
    elif t < SHOT_T[3]:
        draw_app(c, t, acc)
    elif t < SHOT_T[4]:
        draw_blur_speed(c, t, acc)
    elif t < SHOT_T[5]:
        draw_offline(c, t, acc)
    else:
        draw_end(c, t, acc)
    c.restore()
    rgb = grab()
    if t > FADE_T0:
        k = 1 - ease(c01((t - FADE_T0) / 0.9))
        rgb = (rgb.astype(np.float32) * k).astype(np.uint8)
    return rgb


def render_frame(frame):
    return scene(frame / FPS, frame)


def cmd_still(times):
    OUT.mkdir(exist_ok=True)
    for t in times:
        rgb = render_frame(int(round(t * FPS)))
        path = OUT / f"still_{t:05.2f}.jpg"
        save_jpg(path, rgb)
        print(path, rgb.shape)


def cmd_sheet(times, name="sheet.jpg", cols=3):
    OUT.mkdir(exist_ok=True)
    tiles = []
    for t in times:
        small = cv2.resize(render_frame(int(round(t * FPS))), (640, 360), interpolation=cv2.INTER_AREA)
        cv2.putText(small, f"{t:.2f}", (8, 22), cv2.FONT_HERSHEY_SIMPLEX, 0.6, (255, 255, 255), 2)
        tiles.append(small)
    while len(tiles) % cols:
        tiles.append(np.zeros_like(tiles[0]))
    sheet = np.vstack([np.hstack(tiles[i:i + cols]) for i in range(0, len(tiles), cols)])
    path = OUT / name
    save_jpg(path, sheet)
    print(path, sheet.shape)


PHOTOS = [
    ("01-hero.jpg", 3.30, False, False),          # title, after the bloom, before the cut
    ("02-interpolation.jpg", 8.05, True, True),   # ladder, stepper + 8x
    ("03-app.jpg", 12.95, True, True),            # app, Done state, after the result flash
    ("04-motion-blur.jpg", 15.13, True, True),    # blur on, Strength 62, still 1x
    ("05-slow-motion.jpg", 16.15, True, True),    # 0.5x, 00:06 -> 00:12
    ("06-cli.jpg", 19.52, True, True),            # CLI output + reasons + prompt
    ("07-end-card.jpg", 21.70, False, False),     # end card
]


def cmd_photos():
    global SILENT_COPY, HIDE_CURSOR
    STILLS.mkdir(exist_ok=True)
    for name, t, silent, hide in PHOTOS:
        SILENT_COPY, HIDE_CURSOR = silent, hide
        rgb = render_frame(int(round(t * FPS)))
        save_jpg(STILLS / name, rgb)
        print(STILLS / name, rgb.shape)
    SILENT_COPY, HIDE_CURSOR = False, False


def _inputs():
    files = [HERE / "film.py", HERE / "skia_kit.py", HERE / "covers.py"]
    files += sorted((HERE / "assets").glob("*.png"))
    return [str(p) for p in files]


def cmd_render():
    import stage as st
    OUT.mkdir(exist_ok=True)
    out = OUT / "picture.mp4"
    if out.exists():
        out.unlink()
    st.render(scene, str(out), SECONDS, fps=FPS, samples=1, threads=2, cuts=CUTS, crf=19,
              cache=str(OUT / "parts"), inputs=_inputs(), revision="take-1")
    print(out)


def cmd_final():
    import stage as st
    out = HERE / "Launch.mp4"
    if out.exists():
        out.unlink()
    st.finish(str(OUT / "picture.mp4"), str(out), SECONDS, FPS, bed=(str(HERE / "audio" / "score.wav"), 0.0), lufs=-14.5)
    print(out)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "sheet"
    if cmd == "still":
        cmd_still([float(x) for x in sys.argv[2:]])
    elif cmd == "sheet":
        cmd_sheet([float(x) for x in sys.argv[2:]])
    elif cmd == "photos":
        cmd_photos()
    elif cmd == "render":
        cmd_render()
    elif cmd == "final":
        cmd_final()
