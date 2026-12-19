<div align="center">

<img src="Icons/Redshift.iconset/icon_256x256.png" alt="Redshift icon" width="112" />

# Redshift

**Frame-rate interpolation and ML upscaling for macOS, straight from the video chip.**

[![Build](https://github.com/PandaUprising/Redshift/actions/workflows/build.yml/badge.svg)](https://github.com/PandaUprising/Redshift/actions/workflows/build.yml)
[![Release](https://img.shields.io/github/v/release/PandaUprising/Redshift?display_name=tag)](https://github.com/PandaUprising/Redshift/releases)
[![Downloads](https://img.shields.io/github/downloads/PandaUprising/Redshift/total)](https://github.com/PandaUprising/Redshift/releases)
![macOS 15.4+](https://img.shields.io/badge/macOS-15.4%2B-000000?logo=apple)
![Apple Silicon](https://img.shields.io/badge/arch-arm64-3b6f9f)
![Swift 6](https://img.shields.io/badge/Swift-6-f05732?logo=swift&logoColor=white)
![Tests](https://img.shields.io/badge/tests-35-4b8b74)
[![Licence](https://img.shields.io/badge/licence-MIT-blue)](LICENSE)

</div>

Redshift makes a clip smoother, sharper, or both:

- **Smooth** — frame interpolation to 2×, 4× or 8× from the presets, or any
  factor from 2 to 8.
- **Sharpen** — ML Super Resolution upscaling for clips up to 1080p, landscape
  (1920 × 1080) or portrait (1080 × 1920), at 2× or 4× (macOS 26+ and a one-time
  Apple model download).
- **Both** — upscale first, then interpolate.

On top of that:

- **Motion blur** — optional VideoToolbox motion blur on the output frames,
  with a strength slider from 1 to 100.
- **Target frame rate** — pick 60 or 120 fps and Redshift works out the
  closest interpolation factor.
- **Speed** — slow motion at 0.5× or 0.25× (interpolated), or time-lapse at
  2×, 4× or 8× (drops frames).
- **Batch queue** — drop several clips, set one recipe, run them in order.
- **Presets** — save and recall mode, factor, codec, motion blur and speed.
- **Audio copy** — the audio track is copied as-is when the speed is 1×, with
  no re-encode.

It uses Apple's VideoToolbox `VTFrameProcessor` pipeline, the same technology
behind Final Cut Pro's frame interpolation. Everything runs on the silicon.
Interpolation needs no download and no network. Super Resolution downloads its
model once from Apple, with your permission.

One engine, two front ends — a SwiftUI app and a CLI for batch jobs.

| | |
|---|---|
| **Platform** | macOS 15.4+ on Apple Silicon |
| **Toolchain** | Swift 6, Swift 5 language mode |
| **Dependencies** | none beyond the macOS SDK (`ffmpeg` is optional, for test fixtures) |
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
git clone https://github.com/PandaUprising/Redshift.git
cd Redshift
./build.sh
open Redshift.app
```

`build.sh` compiles the package in release mode and wraps the binary into a
double-clickable `Redshift.app` bundle.

> **First launch:** the build is not signed with an Apple developer
> certificate, so Gatekeeper will ask you to confirm. Right-click → **Open**,
> or run `xattr -dr com.apple.quarantine Redshift.app`.

---

## The app

Drop one or more clips on the window, pick a mode, and press **Interpolate**.
The output keeps the source codec and container by default, at high quality.
The queue runs clip by clip, with a notification and Dock badge progress when
a run ends.

### Modes

| Mode | What it does |
|---|---|
| **Smooth** | Frame interpolation only, at the factor you pick |
| **Sharpen** | ML upscale only, 2× or 4× (up to 1080p, landscape or portrait; macOS 26+) |
| **Both** | Upscale first, then interpolate the bigger frames |

The window has two parts:

### Sidebar

- **This Mac** — a short checklist of what the machine supports: frame
  interpolation, Super Resolution (with the offered factors), motion blur, and
  the always-on features, with the macOS version. Unsupported items have a note
  on what is needed.
- **Clips** — the queue. Each row has a thumbnail, name, status and progress,
  with a remove button. Click a row to select it; drop more files or use **+**
  to add. Chips under the list show the selected clip's resolution, frame rate,
  duration, codec and audio. Finished clips can be cleared in one click.
- **Presets** — a menu to apply, delete or save the current recipe. Presets are
  stored locally and survive restarts.
- **Mode** — Smooth, Sharpen or Both.
- **Interpolation** — a speed menu, then either factor tiles (2×, 4×, 8× plus a
  custom stepper) or a **60 fps / 120 fps** target that picks the closest
  factor. A live line shows the output frame rate, or the new duration for slow
  motion. Hidden in Sharpen.
- **Motion Blur** — a switch and a strength slider. Disabled with a note when
  the Mac does not support the motion blur processor.
- **Super Resolution** — scale tiles, the new output size, and the model card.
  If the model is missing, a **Download model** button shows its progress.
- **Output** — follows the source file by default (HEVC, H.264 or ProRes), with
  a menu if you want a different codec. Below it, a rough output size estimate
  and a note that audio is copied without re-encode. Warnings show under it.
- **Save to** — the destination folder, the final file name, and an overwrite
  switch. Use **Choose…** to pick another folder.
- **Result** — after a run, the frame counts, output fps, duration, speed,
  motion blur, audio status, time taken, file size, any warnings, a
  "Pipeline details" section (pixel formats and conversions), and buttons
  for **Save a copy…** and **Show in Finder**.
- **Interpolate** — fixed at the bottom, with a progress bar and **Cancel**
  while a run is going.

When a newer GitHub release exists, a banner at the top of the sidebar links
to it. **Redshift → Check for Updates…** runs the check on demand.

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
| Check for Updates… | Redshift menu |

---

## The CLI

Useful for batch jobs, or when you want the result without opening a window:

```bash
swift build -c release

.build/release/redshift-cli --list clip.mp4
.build/release/redshift-cli --input clip.mp4 --output clip_3x.mov --multiplier 3
.build/release/redshift-cli --input clip.mp4 --fps 60 --motion-blur
.build/release/redshift-cli --input clip.mp4 --speed 0.5            # slow motion
.build/release/redshift-cli --input clip.mp4 --speed 4              # time-lapse
.build/release/redshift-cli --input clip.mp4 --codec h264 --quality 0.9 --fast
.build/release/redshift-cli --input a.mp4 --input b.mp4 --multiplier 2   # batch
```

| Option | Meaning |
|---|---|
| `--input <file>` | Repeatable. Bare paths also work: `redshift-cli clip.mp4` |
| `--output <file>` | Defaults to `<input>-<suffix>.mov` (or `.mp4` for H.264), where suffix is e.g. `2x`, `60fps`, `up2x-2x`, `slow0.5x` or `lapse2x` |
| `--multiplier <N>` | Speed-up factor, 2–8. Presets are 2×, 4× and 8×. Default `2`. Use `1` with `--upscale` for upscale only |
| `--fps <rate>` | Target output frame rate (for example `60` or `120`); overrides `--multiplier` with the closest factor |
| `--speed <value>` | `0.5` or `0.25` for slow motion (needs interpolation); `2`, `4` or `8` for time-lapse (drops frames, ignores `--multiplier`); default `1` |
| `--motion-blur` | Add motion blur to the output frames (macOS 26 SDK+; fails cleanly on Macs that lack support) |
| `--blur-strength <N>` | Motion blur strength from 1 to 100. Default `50` |
| `--upscale <N>` | Super Resolution scale factor (macOS 26+, model must already be downloaded) |
| `--codec <hevc\|h264\|prores422>` | Default `hevc` |
| `--quality <0.4–1.0>` | HEVC/H.264 only. Default `0.85` |
| `--fast` | Trade quality for speed |
| `--overwrite` | Replace an existing output; without it the CLI refuses |
| `--list` | Print the analysis and exit, without doing work |
| `--capabilities` | Print what this Mac supports (interpolation, Super Resolution, motion blur) and exit |
| `--debug` | Print pipeline details after a run: pixel formats, conversion target, how many frames were converted and a pixel sample from each stage |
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
   source frames. Time-lapse keeps every Nth source frame instead and skips
   interpolation; slow motion stretches the output timestamps.
      Super Resolution and frame-rate conversion each need frames in their own
   buffer layout (stride, padding, IOSurface backing). Every reader frame is
   copied with a `VTPixelTransferSession` into the upscaler's source pool
   before the model reads it, and each upscaled frame is copied into the
   frame-rate converter's source pool first. A frame in the wrong layout can
   make a model return empty or invalid (`NaN`) pixels.
3. **Blur (optional)** — when motion blur is on, the output frames pass through
   `VTMotionBlurConfiguration` with one frame of look-ahead and look-behind.
4. **Write** — the output frames plus the original audio track are muxed out
   with `AVAssetWriter` as HEVC, H.264 or ProRes. Audio is copied as-is (no
   re-encode) when the speed is 1×; speed changes skip audio with a warning.

Progress is reported per frame, so the sidebar shows a live bar and the CLI
prints each step.

---

## Tests

```bash
./scripts/make_fixtures.sh    # needs ffmpeg; FFMPEG=/path/to/ffmpeg works too
swift test
```

Thirty-five tests, in two layers:

1. **Pure logic** — validation rules, codec settings, frame-count maths,
   target frame rate choices, speed and motion blur validation, size-estimate
   ordering, machine capability reporting and update version comparison. Runs
   anywhere, instantly.
2. **End-to-end** — drives the real VideoToolbox pipeline against tiny clips in
   `Tests/Fixtures/`, checking exact frame counts at every factor, strictly
   increasing timestamps, audio surviving the round trip and being copied
   without re-encode, time-lapse frame dropping, slow-motion duration, a
   combined upscale + interpolate run that checks the frames are not garbled
   green/black, the overwrite guard, and cancellation. The Super Resolution and motion blur
   end-to-end tests run only when the Mac supports them (and, for upscaling,
   when the model is already downloaded); they never download anything.

The fixture clips are generated instead of committed: CI runs the generator
before `swift test`, and you can regenerate them yourself with
`./scripts/make_fixtures.sh`. On a machine with no frame-rate-conversion
hardware (GitHub's macOS runners, for example) — or with the clips missing —
the end-to-end tests skip instead of failing.

---

## Project layout

```
Sources/RedshiftCore/     the engine
  SourceProbe.swift        analysis + validation
  Interpolator.swift       the VideoToolbox pipeline (upscale, blur, interpolate, speed)
  Upscaler.swift           Super Resolution support and model download
  Features.swift           target-fps plan, size estimate, motion blur stage, version check
Sources/Redshift/         the SwiftUI app
  App.swift                window, toolbar, menus, drops
  SidebarView.swift        clip queue, presets, settings, result, run button
  CanvasView.swift         preview stage, transport, player sync
  Model.swift              app state, queue runner, presets, Dock/notifications, updates
  Design.swift             glass surfaces and small controls
  Playback.swift           player and wipe views
Sources/RedshiftCLI/      the command-line front end
Tests/RedshiftTests/      the XCTest suite
Tests/Fixtures/            tiny clips the suite runs against (generated)
Icons/                     the app icon and its iconset
build.sh                   compile + bundle into Redshift.app
VERSION                    current version number
scripts/                   make_dmg.sh, make_release.py, make_fixtures.sh
```

---

## Releases

Releases are manual — nothing builds on a plain commit:

```bash
gh workflow run build.yml -f publish_release=false                          # build only, no release
gh workflow run build.yml -f publish_release=true -f release_type=patch    # bug fixes:      x.x.1
gh workflow run build.yml -f publish_release=true -f release_type=minor    # small features: x.1.x
gh workflow run build.yml -f publish_release=true -f release_type=major    # large features: 1.x.x
```

Or from the **Actions** tab: *build* → **Run workflow** and pick the release
type. Pushing a tag that starts with `v` (`git tag v1.4.0 && git push --tags`)
runs the same workflow and publishes that exact version.

| `release_type` | Use it for | From `v1.3.2` |
|---|---|---|
| `patch` (default) | Bug fixes and other small changes | `v1.3.3` |
| `minor` | Slightly larger updates: UI work, new small features | `v1.4.0` |
| `major` | Large features, overhauls | `v2.0.0` |
| `auto` | Use the `VERSION` file when it is higher than a patch bump, else patch | `VERSION=1.4.0` → `v1.4.0` |

The workflow generates the fixtures, runs the tests, builds `Redshift.app`,
packages `Redshift.dmg`, uploads it as an artifact, and — only when
`publish_release` is set — publishes a release with a changelog generated from
the commits since the last release. When a release will be published, the
chosen version is written into `VERSION` before the build, so the app's
**Check for Updates…** matches the release tag. A build-only run uses the
`VERSION` already in the repo.

Preview a release without publishing it:

```bash
python3 scripts/make_release.py --bump minor --dmg Redshift.dmg --dry-run
python3 scripts/make_release.py --tag v1.4.0 --dmg Redshift.dmg --dry-run
```

Without `--bump` or `--tag`, the script uses `auto`: the higher of a patch bump
on the last tag and the `VERSION` file. The app's **Check for Updates…**
compares the `VERSION` embedded in the build with the latest GitHub release
tag.

---

## Things worth knowing about the output

**Timestamp quantisation.** `AVAssetWriter` quantises frame timestamps to a
600-tick grid. When the target frame rate does not divide evenly into 600
(24 fps at 3× = 72 fps, for example), frame spacing alternates between two
ticks — the average is correct, but the interval is not perfectly even.
Redshift warns you about this up front for the clip you picked.

**Frame-count contract.** The processor emits
`source + (multiplier − 1) × (source − 1)` frames. A single-frame clip produces
no interpolated frames.

**Slow motion and time-lapse.** At 0.5× or 0.25×, the frame timestamps are
stretched and interpolation fills the gaps; audio is skipped. At 2×, 4× or 8×
time-lapse, every Nth source frame is kept, the timeline is shortened, audio is
skipped and the interpolation factor is ignored.

**Size estimate.** The figure shown before a run comes from pixels, frame rate
and codec (a bits-per-pixel model). It is a rough guide, not a guarantee;
depending on the clip, actual sizes often differ by 20–40%.

**Limits the engine checks.** Anything over 7680 px on either axis is rejected
(measured: 7680×4320 accepted, 10000×10000 rejected). Outputs above 120 fps are
allowed but warned about, since most players and editors cap at 60 fps.

---

## Known limits

- Video tracks with variable frame rates are treated as their nominal rate.
- Motion blur needs the macOS 26 SDK (Xcode 26) and a Mac that reports
  `VTMotionBlurConfiguration.isSupported`; elsewhere the switch is disabled.
- Slow motion and time-lapse skip audio. Only normal speed copies audio.
- The update check needs network access to the GitHub API and the repository
  named `Redshift`; it fails silently when offline.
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
