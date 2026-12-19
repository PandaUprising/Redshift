# Inbetween

<p align="center">
  <img src="Icons/Inbetween.iconset/icon_256x256.png" alt="Inbetween icon" width="112" />
</p>

<p align="center"><strong>Frame-rate interpolation for macOS, straight from the video chip.</strong></p>

<p align="center">
  <a href="https://github.com/PandaUprising/InBetween/actions/workflows/build.yml">
    <img src="https://github.com/PandaUprising/InBetween/actions/workflows/build.yml/badge.svg" alt="build status" />
  </a>
  <a href="https://github.com/PandaUprising/InBetween/releases">
    <img src="https://img.shields.io/github/release/PandaUprising/InBetween.svg" alt="latest release" />
  </a>
  <a href="https://github.com/PandaUprising/InBetween/releases">
    <img src="https://img.shields.io/github/downloads/PandaUprising/InBetween/total.svg" alt="downloads" />
  </a>
  <img src="https://img.shields.io/badge/macOS-15.4%2B-d04848.svg" alt="macOS 15.4+" />
  <img src="https://img.shields.io/badge/arch-arm64-3b6f9f.svg" alt="Apple Silicon" />
  <img src="https://img.shields.io/badge/Swift-6.0-f05732.svg" alt="Swift 6" />
  <img src="https://img.shields.io/badge/tests-18-4b8b74.svg" alt="18 tests" />
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/licence-MIT-blue.svg" alt="MIT licence" />
  </a>
</p>

Inbetween smooths a clip into a higher frame rate — **2×, 4× or 8×** out of the
box, or any factor from 2 to 8 if you type it in — using Apple's VideoToolbox
`VTFrameProcessor` frame-rate-conversion pipeline, the same technology behind
Final Cut Pro's frame interpolation. No model download, no network, no cloud:
the work runs on the silicon.

One engine, two front ends — a SwiftUI app and a CLI for batch jobs.

| | |
|---|---|
| **Platform** | macOS 15.4+, arm64 (Apple Silicon) |
| **Toolchain** | Swift 6.0, Swift 5 language mode |
| **Dependencies** | none beyond the macOS SDK (`ffmpeg` is optional, for the app icon) |
| **Licence** | MIT |

**Contents**

- [Quick start](#quick-start)
- [How it works](#how-it-works)
- [The GUI](#the-gui)
- [The CLI](#the-cli)
- [Tests](#tests)
- [Layout](#layout)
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

> [!NOTE]
> The build is not signed with an Apple developer certificate, so Gatekeeper
> will ask you to confirm the first launch: right-click → **Open**, or
> `xattr -dr com.apple.quarantine Inbetween.app`.

---

## How it works

1. **Probe** — the source is read with `AVAssetReader`: track dimensions, frame
   rate, duration, codec. `SourceProbe` flags anything the pipeline can't
   handle (no video track, out-of-range frame size, a factor outside 2–8)
   *before* any work starts.
2. **Convert** — frames stream through
   `VTFrameRateConversionConfiguration`, which emits `multiplier − 1`
   interpolated frames between each pair of source frames.
3. **Write** — the interpolated frames plus the original audio track are muxed
   out with `AVAssetWriter` as HEVC, H.264 or ProRes.

Progress is reported per frame, so the GUI shows a live bar and the CLI prints
each step.

---

## The GUI

Drop a clip, pick a speed-up factor, choose a codec and quality, and press
**Interpolate**. Three tabs:

- **Setup** — the source card (resolution, frame rate, duration, codec), any
  warnings the engine picked up, the interpolation settings, and the run button.
- **Preview** — original and result in one viewport with a draggable wipe, or
  side by side in split mode. Before a result exists, the whole frame shows the
  original so you can watch the clip in full.
- **Output** — the finished file, the frame counts and timings from the run, and
  a folder picker to save the result somewhere other than next to the source.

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
| `--multiplier <N>` | Speed-up factor, 2–8. Presets are 2×, 4× and 8×. Default `2` |
| `--codec <hevc\|h264\|prores422>` | Default `hevc` |
| `--quality <0.4–1.0>` | HEVC/H.264 only. Default `0.85` |
| `--fast` | Trade quality for speed |
| `--overwrite` | Required to replace an existing output; otherwise the CLI refuses rather than silently clobbering it |
| `--list` | Print the analysis and exit — no work done |

Exit code is `0` when every file succeeded, `1` when a job failed, and `2` for bad arguments. `--version` prints the version.

---

## Tests

```bash
./scripts/make_fixtures.sh    # needs ffmpeg; FFMPEG=/path/to/ffmpeg works too
swift test
```

Eighteen tests, in two layers:

1. **Pure logic** — validation rules, codec settings, the frame-count maths.
   Runs anywhere, instantly.
2. **End-to-end** — drives the real VideoToolbox pipeline against tiny clips in
   `Tests/Fixtures/`, checking exact frame counts at every factor, monotonically
   increasing timestamps, audio surviving the round trip, the overwrite guard,
   and cancellation.

The fixture clips are generated rather than committed: CI runs the generator
before `swift test`, and you can regenerate them yourself with
`./scripts/make_fixtures.sh` (requires `ffmpeg`). On a machine with no
frame-rate-conversion hardware (GitHub's macOS runners, for instance) — or with
the clips missing — the end-to-end tests skip instead of failing.

---

## Layout

```
Sources/InbetweenCore/     the engine — SourceProbe.swift (analysis + validation),
                           Interpolator.swift (the VideoToolbox pipeline)
Sources/Inbetween/         the SwiftUI app
Sources/InbetweenCLI/      the command-line front end
Tests/InbetweenTests/      the XCTest suite
Tests/Fixtures/            tiny .mov clips the suite runs against (generated,
                           not committed)
Icons/                     the app icon and its iconset
build.sh                   compile + bundle into Inbetween.app
scripts/                   make_dmg.sh (packaging), make_release.py (releases),
                           make_fixtures.sh (regenerate the test clips)
```

---

## Releases

Nothing builds on a plain commit — the workflow is manual:

```bash
gh workflow run build.yml -f publish_release=false  # build only, no release
gh workflow run build.yml -f publish_release=true   # build + publish a release
```

or from the **Actions** tab: *build* → **Run workflow**.

The workflow generates the fixtures, runs the test suite, builds
`Inbetween.app` with `build.sh`, packages it as `Inbetween.dmg`, uploads the
`.dmg` as a build artifact, and — only when `publish_release` is checked —
publishes a release with a changelog generated from the commits since the last
release. Pushing a tag that starts with `v` (`git tag v1.2 && git push --tags`)
runs the same workflow and publishes automatically.

> [!TIP]
> Preview a release without publishing it:
> `python3 scripts/make_release.py --dmg Inbetween.dmg --dry-run`

Version numbers come from the `VERSION` file for the first release
(`v1.0`); each later release with new commits bumps the patch number
automatically. Edit `VERSION` (for example to `1.1`) when you want a minor bump.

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
- No Super Resolution or Motion Blur processors yet, although the same SDK
  exposes `VTFrameProcessorSuperResolutionScaler` and `VTFrameProcessorMotionBlur`.
- Not signed with a developer certificate, so Gatekeeper will complain if you
  share the built app.

---

## Licence

MIT — see [LICENSE](LICENSE).
