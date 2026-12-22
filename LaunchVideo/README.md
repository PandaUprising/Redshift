# Redshift launch film

A 24-second launch film and seven still images for Redshift, drawn and scored entirely
from code. 1920×1080, 60 fps, H.264 with stereo AAC sound.

**Watch:** [Launch.mp4](Launch.mp4) — on GitHub it also plays inline in the root [README](../README.md#launch-film).

This is a **drawn reconstruction**, not a screen recording. The app window, the controls
and the clip in the viewport are redrawn in Skia. No live app capture, no real user
footage, no stock assets.

## The idea

**Visual rule:** a cyan star is the frame before, an orange star is the frame after, and
a white star is the new frame made in between. Every shot repeats it: one white star for
2×, three for 4×, seven for 8×.

- **One sentence:** Redshift makes any clip smoother, on your Mac, with no network.
- **Music:** 100 BPM (beat 0.6 s, bar 2.4 s), F major, 10 bars. Every cut lands on a beat
  (1.2 s grid): 3.6, 8.4, 13.2, 16.8 and 20.4 s.
- **One accent palette** drives the room glow, the stars and the UI: cyan/blue/violet
  ("space") and orange/red/violet ("ember"). It sweeps after each cut (0.9 s).
- **End card:** icon, name, "Make any clip smoother.", the noncommercial licence line and
  the GitHub URL.

## Shot table

| Time (s) | Beats | Shot | On-screen copy | Events |
|---|---|---|---|---|
| 0.0–3.6 | 1–6 | Title: three stars bob and breathe; a shooting star crosses the sky; white star springs in | **Redshift** / "Make any clip smoother." / "MACOS 15.4+ · APPLE SILICON · ON-DEVICE" | Lockup on the downbeat; 1.40–2.20 shooting star; 1.70 star pulse + ring; 2.45 soft light bloom |
| 3.6–8.4 | 7–14 | Frame ladder: 3 → 5 → 9 stars, gentle breathing, wave when the stepper lands | "Every frame in between." / "2× · 4× · 8×" / "24 fps → 48 · 96 · 192 fps" / stepper "6×" / "ANY FACTOR FROM 2 TO 8" | 4.4 s 4×; 5.9 s 8×; 7.6 s custom stepper + star wave |
| 8.4–13.2 | 15–22 | Drawn app window: clip card is dragged in and dropped, 4× tile pressed, Interpolate pressed, the wipe sweeps 22 % → 66 % to reveal the result | "Drop a clip. Pick a factor. Done." / "Done · 96 fps" / "Interpolated · 96 fps" / "Result · 24 → 96 frames · 96 fps · audio copied" | 8.4–8.8 drag card; 8.8 drop; 9.9 tile press + preview flash; 11.4 Interpolate; 11.48–12.33 run + wipe sweep; 12.35 done + result flash |
| 13.2–16.8 | 23–28 | Two cards: Motion Blur switch + Strength slider, Speed segments + duration | "Motion blur. Slow motion." / "Motion Blur" / "Strength 20 → 62" / "1× · 0.5× · 0.25×" / "00:06 → 00:12" | 13.95 switch on; 14.3–14.95 drag; 15.4 0.5× |
| 16.8–20.4 | 29–34 | Terminal types the CLI command, output lines arrive; the three reasons slide in on the right one by one | "On-device. No network." / `$ redshift stars_24fps.mp4 --factor 4 --blur 60` / "No upload · No download · App + CLI" | 16.95–17.75 typing; 17.52 and 18.22 reason rows; 18.1, 18.45, 18.8 output lines, each with a glow pulse on the terminal; 18.75 VideoToolbox line; 19.15 prompt |
| 20.4–24.0 | 35–40 | End card: icon with sparkle burst | **Redshift** / "Make any clip smoother." / "FREE FOR NONCOMMERCIAL USE · macOS 15.4+ · APPLE SILICON" / "github.com/PandaUprising/Redshift" | Final chord, bell arpeggio, kick and crash at 20.4; fade out 23.05–23.95 |

Each cut arrives formed: the first frame after a cut is already 55–100 % composed, and
headlines settle from 55 % to 100 % opacity in 0.24 s. Quiet holds use a slow push-in
(scale 1.0 → 1.014–1.02). To keep no hold longer than ~2.5 s, three small light events
were added in the 24 s cut: a soft white bloom on the title lockup (2.45 s), an accent
flash over the app preview when 4× is picked (9.9 s) and when the run is done (12.35 s),
and a short glow pulse on the terminal as each output line lands (18.1, 18.45 and
18.8 s).

## Still images

Saved by `python film.py photos` into `stills/`. Feature stills use the module flags
`SILENT_COPY = True` and `HIDE_CURSOR = True` (no headline, no pointer). The hero and
end card keep their copy.

| File | Time in film | Shows |
|---|---|---|
| [01-hero.jpg](stills/01-hero.jpg) | 3.30 s | Title lockup with copy |
| [02-interpolation.jpg](stills/02-interpolation.jpg) | 8.05 s | The 8× frame ladder with the custom stepper |
| [03-app.jpg](stills/03-app.jpg) | 12.95 s | Finished run: 4×, wipe, "Done · 96 fps" |
| [04-motion-blur.jpg](stills/04-motion-blur.jpg) | 15.13 s | Motion Blur on, Strength 62, soft trail |
| [05-slow-motion.jpg](stills/05-slow-motion.jpg) | 16.15 s | Slow motion 0.5×, 00:06 → 00:12 |
| [06-cli.jpg](stills/06-cli.jpg) | 19.52 s | CLI run and the three on-device reasons |
| [07-end-card.jpg](stills/07-end-card.jpg) | 21.70 s | End card with licence line and URL |

## What is real and what is drawn

- **Real:** the Redshift icon (`assets/redshift_icon.png`, copied from `Icons/icon_1024.png`),
  the product name, the feature set, the CLI style and the licence line.
- **Drawn reconstruction:** the app window and every control in it. It follows the real
  sidebar layout (This Mac, Clips, Interpolation tiles, Motion Blur, Save to, Interpolate)
  and the canvas wipe, but it is an illustration. Check it against the app before you
  publish it as UI.
- **Synthetic demo clip:** the comet in the viewport is generated in code. The left side
  of the wipe steps at 24 fps; the right side moves smoothly. Both are drawn by the same
  function with a different time step.
- **Demo values:** `stars_24fps.mp4`, "8.2 s", "00:06 → 00:12" and the button/percent
  counters are illustrative. The feature names and limits (2×–8×, 60/120 fps targets,
  motion blur strength 1–100, 0.5×/0.25× slow motion, 2×–8× time-lapse) match the app.
- **Original score:** synthesized from scratch with `sound_kit` (numpy/scipy). No samples,
  no third-party music.

## Files

```
LaunchVideo/
  Launch.mp4              final film (24.0 s, 1080p60, H.264 + AAC)
  film.py                 scene drawing, shots, stills, photos, render/final commands
  covers.py               draws assets/: cover_2x/4x/8x.png, blurred backdrops, icon copy
  score.py                writes audio/score.wav (100 BPM, F major, foley on UI events)
  skia_kit.py             Skia drawing helpers (launch-film kit + local additions)
  sound_kit.py            synth instruments, foley, reverb + master (launch-film kit)
  assets/                 generated artwork for the film (PNG)
  audio/score.wav         48 kHz stereo float WAV, 24.0 s
  stills/                 seven 1920×1080 JPG stills for the README
  tools/cinetic-studio/   stage.py, tempo.py, study.py, review.py from Cinetic Studio v3 (MIT)
```

## Rebuild

Needs Python 3.10+ with `numpy scipy skia-python uharfbuzz opencv-python-headless`, plus
`ffmpeg`/`ffprobe` on `PATH`.

Fonts are **not** in the repo. On macOS the scripts use the system SF Pro and SF Pro
Rounded variable fonts (`/System/Library/Fonts/SFNS*.ttf`). On Linux, put the static
SF Pro OTFs and `JetBrainsMono-Regular.ttf` in a folder and point
`REDSHIFT_FILM_FONTS` at it (default `/tmp/fonts`). If SF Pro is missing, `text()` falls
back to whatever static files it finds there.

```sh
cd LaunchVideo
python covers.py                 # regenerate assets/ (needs ../Icons/icon_1024.png for the icon copy)
python score.py                  # regenerate audio/score.wav
python film.py sheet 0.1 3.6 8.4 13.2 16.8 20.4  # quick contact sheet in out/
python film.py still 12.5 19.5  # full-size stills in out/
python film.py photos            # README stills in stills/
python film.py render            # out/picture.mp4 (H.264 CRF 19, 1080p60, bt709)
python film.py final             # Launch.mp4 (mux + loudness to -14.5 LUFS)
ffmpeg -hide_banner -nostats -i Launch.mp4 -filter_complex ebur128=peak=true -f null -
python tools/cinetic-studio/tempo.py Launch.mp4 --out out/pace.json --tail 1.2
```

`film.py render` is resumable: parts are cached under `out/parts/` and keyed by the
content of `film.py`, `skia_kit.py`, `covers.py` and `assets/*.png`.

## Cinetic Studio credit

`tools/cinetic-studio/` contains `stage.py` (encoder, finishing and loudness),
`tempo.py`, `study.py` and `review.py` from
[Cinetic Studio v3](https://github.com/Leonxlnx/cinetic), MIT licence, Copyright (c)
2026 Leonxlnx. See `tools/cinetic-studio/LICENSE.txt`. The rest of the film code is
original to this repository.

## Limits of this build

- Built on Linux in a cloud workspace with 2 CPU cores. It was **not** watched as motion
  and **not** listened to on speakers. Checks were: stills decoded from the stills and
  film, frame and stream probes via ffprobe, loudness and true-peak numbers via `ebur128`,
  and the `tempo.py` pace report.
- The SF Pro fonts were loaded from a local copy for rendering only and are not
  committed.
- Checks that passed on the final file: 1920×1080, 60/1 fps, 1440 frames, H.264 High
  yuv420p bt709, AAC stereo 48 kHz, 24.000 s, 8.6 MB (CRF 19 video, 320 kbps AAC);
  −14.5 LUFS integrated, true peak −2.0 dBFS; `tempo.py` longest quiet run 2.3 s
  (limit ~2.5 s; next longest 1.6 s, the rest 1.5 s or less); audio non-silent from
  0.0 s, ticks at the press times, tail fades to silence.
- CRF 19 keeps the file at 8.2 MiB, under GitHub's 10 MB limit for inline video
  attachments. The root README embeds the uploaded copy
  (`user-attachments/assets/e18445aa-b386-4015-8a60-2b24d1013c81`); that upload cannot
  be deleted, so only upload a new cut when the film changes. The earlier 18 s cut
  (`user-attachments/assets/b09021f6-c085-4506-8b7d-3589cfa1d237`) stays in the
  attachment store and is no longer referenced.
- Colour, copy sizes and spacing were tuned against stills at 1920×1080, not on a
  reference display.
- The end card fades to black over 23.05–23.95 s; audio fades over the last 1.6 s.
