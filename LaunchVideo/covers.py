"""Artwork for the Redshift launch film, drawn in code into assets/.

Run:  python covers.py

Outputs:
  assets/cover_2x.png, cover_4x.png, cover_8x.png   1024 x 1024 star posters
  assets/backdrop_2x.png, backdrop_4x.png, ...       960 x 540 blurred backdrops
  assets/backdrop_icon.png                           960 x 540 blurred icon glow
  assets/redshift_icon.png                           copy of the real app icon (Icons/icon_1024.png)

The posters repeat the film's rule: a cyan frame (before), an orange frame
(after), and white frames born in between. 2x has one white star, 4x has three,
8x has seven. Everything here is original vector artwork.
"""
from math import pi, cos, sin
from pathlib import Path

import cv2
import numpy as np
import skia as sk

import skia_kit as K
from skia_kit import CYAN, ORANGE, PURE_WHITE, WHITE

HERE = Path(__file__).resolve().parent
K.ASSETS = HERE / "assets"
REPO_ICON = HERE.parent / "Icons" / "icon_1024.png"
S = 1024


def snap(surf):
    data = surf.makeImageSnapshot().toarray(colorType=sk.kRGBA_8888_ColorType, alphaType=sk.kPremul_AlphaType)
    return cv2.cvtColor(data, cv2.COLOR_RGBA2RGB)


def save_png(path, rgb):
    Path(path).parent.mkdir(parents=True, exist_ok=True)
    cv2.imwrite(str(path), cv2.cvtColor(rgb, cv2.COLOR_RGB2BGR))


def draw_cover(nw):
    """One 1024 square poster with `nw` white in-between stars (2x = 1, 4x = 3, 8x = 7)."""
    surf = sk.Surface(S, S)
    c = surf.getCanvas()
    c.clear(K.skcol((9, 11, 26)))
    shader = K.linear((0, 0), (S, S), [((12, 16, 40), 1.0, 0.0), ((24, 16, 46), 1.0, 0.5), ((40, 16, 32), 1.0, 1.0)])
    c.drawPaint(sk.Paint(Shader=shader))
    K.glow(c, 190, 210, 640, (40, 110, 230), 0.34)
    K.glow(c, 860, 780, 700, (120, 50, 190), 0.30)
    K.glow(c, 512, 512, 520, K.ORANGE, 0.10)

    # star specks
    rng = np.random.default_rng(5)
    for i in range(120):
        x, y = rng.uniform(0, S), rng.uniform(0, S)
        r = rng.uniform(0.8, 2.6)
        a = rng.uniform(0.18, 0.6)
        K.circle(c, x, y, r, fill=(215, 228, 255), alpha=a)
        if i % 11 == 0:
            K.glow(c, x, y, r * 10, (200, 220, 255), 0.18)

    y = S / 2
    if nw == 7:
        left, right, r_cyan, r_orange, wr = 512 - 272, 512 + 272, 60.0, 90.0, 27.0
    else:
        left, right, r_cyan, r_orange = 512 - 252, 512 + 252, 74.0, 114.0
        step = (right - left) / (nw + 1)
        wr = 116.0 if nw == 1 else max(26.0, 0.50 * step - 4.0)
    step = (right - left) / (nw + 1)
    # positions and radii
    xs = [left] + [left + step * (i + 1) for i in range(nw)] + [right]
    radii = [r_cyan] + [wr] * nw + [r_orange]
    cols = [CYAN] + [PURE_WHITE] * nw + [ORANGE]
    whalo = {1: 0.42, 3: 0.16, 7: 0.08}[nw]
    halos = [0.55] + [whalo] * nw + [0.55]

    # light trails: cyan -> first white, last white -> orange (kept short so stars stay crisp)
    pairs = [(0, 1), (len(xs) - 2, len(xs) - 1)]
    for i, j in pairs:
        x0, x1 = xs[i] + radii[i] * (0.35 if i == 0 else 0.9), xs[j] - radii[j] * (0.9 if j == len(xs) - 1 else 0.35)
        if x1 <= x0 + 6:
            continue
        sh = K.linear((x0, y), (x1, y), [(cols[i], 0.55, 0.0), (cols[i], 0.04, 1.0)])
        K.rrect(c, x0, y - 3.5, x1 - x0, 7, 3.5, shader=sh)

    for x, r, col, halo in zip(xs, radii, cols, halos):
        core = PURE_WHITE if nw == 1 and col is PURE_WHITE else None
        K.draw_star(c, x, y, r, col, halo=halo, core=core)

    # soft foreground vignette
    K.vignette(c, 0.5, cx=512, cy=512, inner=420, outer=1000)
    return snap(surf)


def make_backdrop(rgb1024, sigma=30, gain=0.62):
    crop = rgb1024[(S - 576) // 2:(S + 576) // 2, :, :]            # 1024 x 576 centre crop
    small = cv2.resize(crop, (960, 540), interpolation=cv2.INTER_AREA)
    blur = cv2.GaussianBlur(small, (0, 0), sigma)
    return np.clip(blur.astype(np.float32) * gain, 0, 255).astype(np.uint8)


def make_icon_backdrop():
    rgb = np.zeros((540, 960, 3), np.float32)
    rgb[:] = (12, 14, 30)
    icon = cv2.imread(str(K.ASSETS / "redshift_icon.png"), cv2.IMREAD_UNCHANGED)
    if icon is not None and icon.shape[2] == 4:
        icon = cv2.cvtColor(icon, cv2.COLOR_BGRA2RGBA)
        ih = 520
        iw = int(icon.shape[1] * ih / icon.shape[0])
        ic = cv2.resize(icon, (iw, ih), interpolation=cv2.INTER_AREA).astype(np.float32)
        x0, y0 = (960 - iw) // 2, (540 - ih) // 2
        a = ic[:, :, 3:4] / 255.0
        x1, y1 = min(960, x0 + iw), min(540, y0 + ih)
        sub = ic[: y1 - y0, : x1 - x0, :3]
        rgb[y0:y1, x0:x1] = rgb[y0:y1, x0:x1] * (1 - a[: y1 - y0, : x1 - x0]) + sub * a[: y1 - y0, : x1 - x0]
    blur = cv2.GaussianBlur(rgb, (0, 0), 42)
    return np.clip(blur * 0.68, 0, 255).astype(np.uint8)


def main():
    K.ASSETS.mkdir(parents=True, exist_ok=True)
    # real app icon (copy so the film folder is self-contained)
    if REPO_ICON.exists():
        icon = cv2.imread(str(REPO_ICON), cv2.IMREAD_UNCHANGED)
        cv2.imwrite(str(K.ASSETS / "redshift_icon.png"), icon)
    for factor, nw in ((2, 1), (4, 3), (8, 7)):
        cover = draw_cover(nw)
        save_png(K.ASSETS / f"cover_{factor}x.png", cover)
        save_png(K.ASSETS / f"backdrop_{factor}x.png", make_backdrop(cover))
        print("cover", factor, "x", cover.shape)
    save_png(K.ASSETS / "backdrop_icon.png", make_icon_backdrop())
    print("backdrop_icon", "done")


if __name__ == "__main__":
    main()
