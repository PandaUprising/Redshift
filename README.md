# Inbetween

<p align="center">
  <img src="Icons/Inbetween.iconset/icon_256x256.png" alt="Inbetween icon" width="128" />
</p>

**Frame-rate interpolation for macOS, straight from the video chip.**

[![build](https://github.com/PandaUprising/InBetween/actions/workflows/build.yml/badge.svg)](https://github.com/PandaUprising/InBetween/actions/workflows/build.yml)

Inbetween smooths a clip into a higher frame rate (2×, 4× or 8× out of the box,
any factor from 2 to 8 if you type it in) using Apple's
VideoToolbox `VTFrameProcessor` frame-rate-conversion pipeline — the same
technology behind Final Cut Pro's frame interpolation. No model download, no
network access, no cloud: the work runs on the silicon.

There are two front ends over one shared engine — a SwiftUI app and a CLI for
batch jobs.

| | |
|---|---|
| **Platform** | macOS 15.4+, arm64 (Apple Silicon) |
| **Swift** | 6.0 toolchain, Swift 5 language mode |
| **Dependencies** | none beyond the macOS SDK (`ffmpeg` is optional, for the app icon) |
| **Licence** | MIT |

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
| `--output <file>` | Defaults to `<input>.<N>x.mov` |
| `--multiplier <N>` | Speed-up factor, 2–8. Presets are 2×, 4× and 8×. Default `2` |
| `--codec <hevc\|h264\|prores422>` | Default `hevc` |
| `--quality <0.4-1.0>` | HEVC/H.264 only. Default `0.85` |
| `--fast` | Trade quality for speed |
| `--overwrite` | Required to replace an existing output; otherwise the CLI refuses rather than silently clobbering it |
| `--list` | Print the analysis and exit — no work done |

Exit code is `0` when every file succeeded, `1` otherwise.

## Tests

```bash
swift test
```

The tests use the committed `.mov` files in `Tests/Fixtures` and drive the real
VideoToolbox pipeline. They check exact frame counts at every factor,
monotonically increasing timestamps, audio surviving the round trip, the
overwrite guard, and cancellation. If fixtures are missing, regenerate them
with `./scripts/make_fixtures.sh` (requires `ffmpeg`).

---

## Layout

```
Sources/InbetweenCore/     the engine — SourceProbe.swift (analysis + validation),
                           Interpolator.swift (the VideoToolbox pipeline)
Sources/Inbetween/         the SwiftUI app
Sources/InbetweenCLI/      the command-line front end
Tests/InbetweenTests/      the XCTest suite
Tests/Fixtures/            tiny .mov clips the suite runs against
Icons/                     the app icon and its iconset
build.sh                   compile + bundle into Inbetween.app
scripts/                   make_dmg.sh (packaging), make_release.py (releases),
                           make_fixtures.sh (regenerate the test clips)
```

## Releases

Nothing runs on a plain commit. The build is triggered by hand, from the
**Actions** tab (select *build* → **Run workflow**), or from the command line:

```bash
gh workflow run build.yml -f publish_release=false  # build only, no release
gh workflow run build.yml -f publish_release=true   # build + publish a release
```

The workflow runs the test suite, builds `Inbetween.app` with `build.sh`,
packages it as `Inbetween.dmg`, uploads the `.dmg` as an artifact, and - only
when `publish_release` is checked - publishes a release with a changelog
generated from the commits since the last release. Pushing a tag that starts
with `v` (e.g. `git tag v1.1 && git push --tags`) runs the same workflow and
publishes automatically.

Version numbers come from `VERSION` in `build.sh` for the first release
(`v1.0`); each later release with new commits bumps the patch number
automatically. Set `VERSION="1.1"` in `build.sh` when you want a minor bump.
To preview a release without publishing it:

```bash
python3 scripts/make_release.py --dmg Inbetween.dmg --dry-run
```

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

## Not yet

- Video tracks with variable frame rates are treated as their nominal rate.
- No Super Resolution or Motion Blur processors yet, although the same SDK
  exposes `VTFrameProcessorSuperResolutionScaler` and `VTFrameProcessorMotionBlur`.
- Not signed with a developer certificate, so Gatekeeper will complain if you
  share the built app.

## Licence

MIT — see [LICENSE](LICENSE).
