<div align="center">

<img src="Icons/Inbetween.iconset/icon_256x256.png" alt="Inbetween icon" width="112" />

# Inbetween

**Frame-rate interpolation for macOS, straight from the video chip.**

[![Build](https://github.com/PandaUprising/InBetween/actions/workflows/build.yml/badge.svg)](https://github.com/PandaUprising/InBetween/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/PandaUprising/InBetween?display_name=tag)](https://github.com/PandaUprising/InBetween/releases)
[![Downloads](https://img.shields.io/github/downloads/PandaUprising/InBetween/total)](https://github.com/PandaUprising/InBetween/releases)
![macOS 15.4+](https://img.shields.io/badge/macOS-15.4%2B-000000?logo=apple)
![Apple Silicon](https://img.shields.io/badge/arch-arm64-3b6f9f)
![Swift 6](https://img.shields.io/badge/Swift-6-f05732?logo=swift&logoColor=white)
![Tests](https://img.shields.io/badge/tests-24-4b8b74)
[![Licence](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

</div>

Inbetween makes a clip smoother, sharper, or both:

- **Smooth** — frame interpolation to 2×, 4× or 8× from the presets, or any
  factor from 2 to 8.
- **Sharpen** — ML Super Resolution upscaling for clips up to 1080p, landscape
  (1920 × 1080) or portrait (1080 × 1920), at 2× or 4× (macOS 26+ and a one-time
  Apple model download).
- **Both** — upscale first, then interpolate.

It uses Apple's VideoToolbox `VTFrameProcessor` pipeline, the same technology
behind Final Cut Pro's frame interpolation. Everything runs on the silicon.
Interpolation needs no download and no network. Super Resolution downloads its
model once from Apple, with your permission.

One engine, two front ends — a SwiftUI app and a CLI for batch jobs.

| | |
|---|---|
| **Platform** | macOS 15.4+ on Apple Silicon |
| **Toolchain** | Swift 6, Swift 5 language mode |
| **Dependencies** | none beyond the macOS SDK (`ffmpeg` is optional, for the app icon) |
| **Licence** | MIT |

## Contents

- [Quick start](#quick-start)
- [The app](#the-app)
- [The CLI](#the-cli)
- [How it works](#how-it-works)
- [Tests](#tests)
- [Project layout](#project-layout)
- [Releases](#releases)
- [Things worth knowing about the output](#things-worth-knowing-about-the-output)
- [Known limits](#known-limits)

---

## Quick start

```bash
git clone https://github.com/PandaUprising/InBetween.git
cd InBetween
./build.sh
open Inbetween.app
```

`build.sh` compiles the package in release mode and wraps the binary into a
double-clickable `Inbetween.app` bundle.

> **First launch:** the build is not signed with an Apple developer
> certificate, so Gatekeeper will ask you to confirm. Right-click → **Open**,
> or run `xattr -dr com.apple.quarantine Inbetween.app`.

---

## The app

Drop a clip on the window, pick a mode, and press **Interpolate**. The output
keeps the source codec and container by default, at high quality.

### Modes

| Mode | What it does |
|---|---|
| **Smooth** | Frame interpolation only, at the factor you pick |
| **Sharpen** | ML upscale only, 2× or 4× (up to 1080p, landscape or portrait; macOS 26+) |
| **Both** | Upscale first, then interpolate the bigger frames |

The window has two parts:

### Sidebar

- **Source card** — a thumbnail frame, the file name, and glass chips for
  resolution, frame rate, duration, codec and audio.
- **Mode** — Smooth, Sharpen or Both.
- **Factor** — large tiles for 2×, 4× and 8×, plus a stepper for any factor
  from 2 to 8. A live line shows the output frame rate. Hidden in Sharpen.
- **Super Resolution** — scale tiles, the new output size, and the model card.
  If the model is missing, a **Download model** button shows its progress.
- **Output** — follows the source file by default (HEVC, H.264 or ProRes), with
  a menu if you want a different codec. Warnings show right under it.
- **Save to** — the destination folder, the final file name, and an overwrite
  switch. Use **Choose…** to pick another folder.
- **Result** — after a run, the frame counts, output fps, time taken, file size,
  any warnings, and buttons for **Save a copy…** and **Show in Finder**.
- **Interpolate** — fixed at the bottom, with a progress bar and **Cancel**
  while a run is going.

### Canvas

- The original clip before a run, then the result in the same viewport.
- A draggable **wipe** between original and result, or **split** mode to see
  both side by side.
- A floating glass transport bar with frame back, play/pause, frame forward,
  a scrub slider, and **loop**.

### Shortcuts

| Action | Shortcut |
|---|---|
| Open a video | `⌘O` |
| Interpolate | `⌘R` |
| Cancel a run | `⌘.` |
| Show result in Finder | `⇧⌘R` |
| Play / pause | `Space` |

---

## The CLI

Useful for batch jobs, or when you want the result without opening a window:

```bash
swift build -c release

.build/release/inbetween-cli --list clip.mp4
.build/release/inbetween-cli --input clip.mp4 --output clip_3x.mov --multiplier 3
.build/release/inbetween-cli --input clip.mp4 --codec h264 --quality 0.9 --fast
.build/release/inbetween-cli --input a.mp4 --input b.mp4 --multiplier 2   # batch
```

| Option | Meaning |
|---|---|
| `--input <file>` | Repeatable. Bare paths also work: `inbetween-cli clip.mp4` |
| `--output <file>` | Defaults to `<input>.<N>x.mov`, or `.mp4` for H.264 |
| `--multiplier <N>` | Speed-up factor, 2–8. Presets are 2×, 4× and 8×. Default `2`. Use `1` with `--upscale` for upscale only |
| `--upscale <N>` | Super Resolution scale factor (macOS 26+, model must already be downloaded) |
| `--codec <hevc\|h264\|prores422>` | Default `hevc` |
| `--quality <0.4–1.0>` | HEVC/H.264 only. Default `0.85` |
| `--fast` | Trade quality for speed |
| `--overwrite` | Replace an existing output; without it the CLI refuses |
| `--list` | Print the analysis and exit, without doing work |
| `--version` | Print the version and exit |

Exit codes: `0` when every file succeeded, `1` when a job failed, `2` for bad
arguments.

---

## How it works

1. **Probe** — the source is read with `AVAssetReader`: track dimensions, frame
   rate, duration, codec. `SourceProbe` flags anything the pipeline cannot
   handle (no video track, out-of-range frame size, a factor outside 2–8)
   *before* any work starts.
2. **Convert** — frames stream through `VTFrameRateConversionConfiguration`,
   which emits `multiplier − 1` interpolated frames between each pair of
   source frames.
3. **Write** — the interpolated frames plus the original audio track are muxed
   out with `AVAssetWriter` as HEVC, H.264 or ProRes.

Progress is reported per frame, so the sidebar shows a live bar and the CLI
prints each step.

---

## Tests

```bash
./scripts/make_fixtures.sh    # needs ffmpeg; FFMPEG=/path/to/ffmpeg works too
swift test
```

Twenty-four tests, in two layers:

1. **Pure logic** — validation rules, codec settings, the frame-count maths.
   Runs anywhere, instantly.
2. **End-to-end** — drives the real VideoToolbox pipeline against tiny clips in
   `Tests/Fixtures/`, checking exact frame counts at every factor, strictly
   increasing timestamps, audio surviving the round trip, the overwrite guard,
   and cancellation. The Super Resolution end-to-end test runs only when the
   Mac supports upscaling and the model is already downloaded; it never
   downloads anything.

The fixture clips are generated instead of committed: CI runs the generator
before `swift test`, and you can regenerate them yourself with
`./scripts/make_fixtures.sh`. On a machine with no frame-rate-conversion
hardware (GitHub's macOS runners, for example) — or with the clips missing —
the end-to-end tests skip instead of failing.

---

## Project layout

```
Sources/InbetweenCore/     the engine
  SourceProbe.swift        analysis + validation
  Interpolator.swift       the VideoToolbox pipeline (upscale, interpolate, or both)
  Upscaler.swift           Super Resolution support and model download
Sources/Inbetween/         the SwiftUI app
  App.swift                window, toolbar, menus
  SidebarView.swift        source card, settings, result, run button
  CanvasView.swift         preview stage, transport, player sync
  Model.swift              app state
  Design.swift             glass surfaces and small controls
  Playback.swift           player and wipe views
Sources/InbetweenCLI/      the command-line front end
Tests/InbetweenTests/      the XCTest suite
Tests/Fixtures/            tiny clips the suite runs against (generated)
Icons/                     the app icon and its iconset
build.sh                   compile + bundle into Inbetween.app
VERSION                    current version number
scripts/                   make_dmg.sh, make_release.py, make_fixtures.sh
```

---

## Releases

Releases are manual — nothing builds on a plain commit:

```bash
gh workflow run build.yml -f publish_release=false  # build only, no release
gh workflow run build.yml -f publish_release=true   # build + publish a release
```

Or from the **Actions** tab: *build* → **Run workflow**. Pushing a tag that
starts with `v` (`git tag v1.2 && git push --tags`) runs the same workflow and
publishes automatically.

The workflow generates the fixtures, runs the tests, builds `Inbetween.app`,
packages `Inbetween.dmg`, uploads it as an artifact, and — only when
`publish_release` is set — publishes a release with a changelog generated from
the commits since the last release.

Preview a release without publishing it:

```bash
python3 scripts/make_release.py --dmg Inbetween.dmg --dry-run
```

Version numbers come from the `VERSION` file for the first release (`v1.0`);
each later release with new commits bumps the patch number automatically. Edit
`VERSION` (for example to `1.1`) when you want a minor bump.

---

## Things worth knowing about the output

**Timestamp quantisation.** `AVAssetWriter` quantises frame timestamps to a
600-tick grid. When the target frame rate does not divide evenly into 600
(24 fps at 3× = 72 fps, for example), frame spacing alternates between two
ticks — the average is correct, but the interval is not perfectly even.
Inbetween warns you about this up front for the clip you picked.

**Frame-count contract.** The processor emits
`source + (multiplier − 1) × (source − 1)` frames. A single-frame clip produces
no interpolated frames.

**Limits the engine checks.** Anything over 7680 px on either axis is rejected
(measured: 7680×4320 accepted, 10000×10000 rejected). Outputs above 120 fps are
allowed but warned about, since most players and editors cap at 60 fps.

---

## Known limits

- Video tracks with variable frame rates are treated as their nominal rate.
- No Motion Blur processor yet, although the same SDK exposes
  `VTMotionBlurConfiguration`.
- Super Resolution needs macOS 26 or later, Apple Silicon, clips up to 1080p
  (landscape 1920 × 1080, or portrait 1080 × 1920 which is rotated during
  upscaling), and a one-time model download. The CLI fails with a clear
  message if the model is missing; download it in the app first.
- Both 2× and 4× are always offered. If the Mac's hardware only supports one
  of them natively, the other is made with a second pass or a high-quality
  resize, which takes a little longer.
- Not signed with a developer certificate, so Gatekeeper will complain if you
  share the built app.
- Liquid Glass surfaces need macOS 26 or later. On older macOS versions the app
  uses a close material fallback.

---

## Licence

MIT — see [LICENSE](LICENSE).
