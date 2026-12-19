import Foundation
import RedshiftCore

/*
  Redshift CLI — batch interpolation without the GUI.

    redshift-cli --input clip.mp4
    redshift-cli --input clip.mp4 --multiplier 3 --codec hevc --quality 0.9
    redshift-cli --input clip.mp4 --fps 60 --motion-blur
    redshift-cli --input clip.mp4 --speed 0.5
    redshift-cli --input clip.mp4 --speed 4
    redshift-cli --input clip.mp4 --output out.mov --fast --overwrite
    redshift-cli --list  clip.mp4            # analysis only, no work

  Exit codes: 0 all files succeeded, 1 a job failed, 2 bad arguments.
*/

let cliVersion = "1.3.0"

struct Args {
    var inputs: [String] = []
    var output: String?
    var multiplier = 2
    var codec: OutputCodec = .hevc
    var quality = 0.85
    var prioritizeQuality = true
    var overwrite = false
    var listOnly = false
    var upscale = 1
    var fps: Double?
    var speed = 1.0
    var motionBlur = false
    var blurStrength = 50
    var capabilities = false
    var debug = false
}

func die(_ message: String) -> Never {
    FileHandle.standardError.write("error: \(message)\n".data(using: .utf8)!)
    exit(2)
}

func usage() -> Never {
    print("""
    redshift-cli \(cliVersion) [options]

      --input <file>        repeatable; processes each file in turn
      --output <file>       default: <input>-<suffix>.mov (.mp4 for h264)
      --multiplier <N>      2, 4 or 8 (anything from 2 to 8 works); default 2.
                             Use 1 with --upscale for upscale-only runs.
      --fps <rate>          target output frame rate (for example 60 or 120)
      --speed <value>       0.5 or 0.25 for slow motion (needs interpolation);
                             2, 4 or 8 for time-lapse (drops frames, skips audio);
                             default 1
      --motion-blur         add motion blur to the output frames (macOS 26 SDK+)
      --blur-strength <N>   motion blur strength from 1 to 100; default 50
      --upscale <N>         Super Resolution scale factor (macOS 26+, needs the model).
                             Can be combined with --multiplier for both.
      --codec <hevc|h264|prores422>  default hevc
      --quality <0.4-1.0>  default 0.85 (HEVC/H.264 only)
      --fast                prioritise speed over quality
      --overwrite           allow clobbering an existing output
      --list                print analysis and exit
      --capabilities        print what this Mac supports and exit
      --debug               print pixel formats and pipeline details for the run
      --version             print the version and exit
    """)
    exit(0)
}

func speedLabel(_ s: Double) -> String {
    s == s.rounded() ? "\(Int(s))" : "\(s)"
}

func humanMB(_ bytes: Int) -> String {
    let mb = Double(bytes) / 1_048_576.0
    if mb < 0.1 && bytes > 0 { return "< 0.1 MB" }
    return mb >= 1024 ? String(format: "%.2f GB", mb / 1024.0) : String(format: "%.1f MB", mb)
}

var args = Args()
let raw = Array(CommandLine.arguments.dropFirst())
var i = 0
while i < raw.count {
    let token = raw[i]
    func next() -> String {
        i += 1
        if i >= raw.count { die("\(token) needs a value") }
        return raw[i]
    }
    switch token {
    case "--input", "-i": args.inputs.append(next())
    case "--output", "-o": args.output = next()
    case "--multiplier", "-m":
        guard let m = Int(next()), m >= 1, m <= InterpolationOptions.multiplierRange.upperBound else {
            die("\(token) must be an integer from \(InterpolationOptions.multiplierRange.lowerBound) to \(InterpolationOptions.multiplierRange.upperBound) (1 only with --upscale or --speed above 1)")
        }
        args.multiplier = m
    case "--fps":
        guard let f = Double(next()), f > 0 else { die("\(token) must be a positive frame rate such as 60") }
        args.fps = f
    case "--speed":
        guard let s = Double(next()), InterpolationOptions.speeds.contains(where: { abs($0 - s) < 0.0001 }) else {
            die("\(token) must be 0.25, 0.5, 1, 2, 4 or 8")
        }
        args.speed = s
    case "--motion-blur": args.motionBlur = true
    case "--blur-strength":
        guard let b = Int(next()), b >= 1, b <= 100 else { die("\(token) must be an integer from 1 to 100") }
        args.blurStrength = b
    case "--upscale", "-u":
        guard let u = Int(next()), u >= 2, u <= 8 else {
            die("\(token) must be an integer from 2 to 8")
        }
        args.upscale = u
    case "--codec", "-c":
        let v = next().lowercased()
        if v == "prores422" || v == "prores" { args.codec = .proRes422 }
        else if v == "hevc" { args.codec = .hevc }
        else if v == "h264" { args.codec = .h264 }
        else { die("unknown codec '\(v)'") }
    case "--quality", "-q":
        guard let q = Double(next()), InterpolationOptions.qualityRange.contains(q) else {
            die("--quality must be a number from \(InterpolationOptions.qualityRange.lowerBound) to \(InterpolationOptions.qualityRange.upperBound)")
        }
        args.quality = q
    case "--fast": args.prioritizeQuality = false
    case "--overwrite": args.overwrite = true
    case "--list": args.listOnly = true
    case "--capabilities": args.capabilities = true
    case "--debug": args.debug = true
    case "--version", "-v":
        print(cliVersion)
        exit(0)
    case "--help", "-h": usage()
    default:
        // Bare paths are accepted as inputs, so `redshift-cli clip.mp4` works.
        if !token.hasPrefix("-") { args.inputs.append(token) }
        else { die("unknown option '\(token)'") }
    }
    i += 1
}

if args.capabilities {
    let caps = MachineCapabilities.current()
    print("Redshift \(cliVersion) on \(caps.osVersion)")
    for item in caps.items {
        print("  [\(item.available ? "yes" : "no ")] \(item.title): \(item.detail)")
    }
    exit(0)
}

if args.inputs.isEmpty { usage() }

var failures = 0

for path in args.inputs {
    let inputURL = URL(fileURLWithPath: path)
    if !FileManager.default.fileExists(atPath: inputURL.path) {
        print("error: no such file: \(path)")
        failures += 1
        continue
    }

    let analysis: SourceAnalysis
    do {
        analysis = try await SourceProbe.analyse(inputURL)
    } catch let e as InterpolationError {
        print("error: \(inputURL.lastPathComponent): \(e.message)")
        failures += 1
        continue
    } catch {
        print("error: \(inputURL.lastPathComponent): \(error.localizedDescription)")
        failures += 1
        continue
    }

    // Resolve the interpolation factor: a target frame rate beats --multiplier.
    var multiplier = args.multiplier
    if let fps = args.fps {
        guard let m = FrameRatePlan.multiplier(sourceFPS: analysis.fps, targetFPS: fps) else {
            print("error: \(analysis.name): \(Int(fps.rounded())) fps is not above the source rate of \(Int(analysis.fps.rounded())) fps")
            failures += 1
            continue
        }
        multiplier = m
    }
    let speed = args.speed
    let timeLapse = speed > 1.0001
    let slowMotion = speed < 0.9999
    // Time-lapse drops frames, so it never interpolates.
    let engineMultiplier = timeLapse ? 1 : multiplier

    let issues = SourceProbe.validate(analysis, multiplier: engineMultiplier, codec: args.codec,
                                      upscaleFactor: args.upscale, speed: speed,
                                      motionBlur: args.motionBlur)

    print("\(analysis.name)  \(analysis.summary)  \(analysis.estimatedFrames) frames\(analysis.hasAudio ? "" : "  (no audio)")")
    for issue in issues {
        print("  [\(issue.severity == .blocker ? "BLOCKER" : "warning")] \(issue.message)")
    }
    if args.listOnly {
        if issues.contains(where: { $0.severity == .blocker }) { failures += 1 }
        continue
    }
    if let blocker = issues.first(where: { $0.severity == .blocker }) {
        print("error: \(blocker.message)")
        failures += 1
        continue
    }

    // Same naming rule as the GUI: <stem>-<up2x?><fps|2x|slow0.5x|lapse2x>.<ext>.
    let stem = inputURL.deletingPathExtension().lastPathComponent
    var parts: [String] = []
    if args.upscale > 1 { parts.append("up\(args.upscale)x") }
    if timeLapse {
        parts.append("lapse\(Int(speed.rounded()))x")
    } else if slowMotion {
        parts.append("slow\(speedLabel(speed))x")
    } else if let fps = args.fps {
        parts.append("\(Int(fps.rounded()))fps")
    } else if engineMultiplier > 1 {
        parts.append("\(engineMultiplier)x")
    }
    let suffix = parts.joined(separator: "-")
    let defaultName = suffix.isEmpty ? stem : "\(stem)-\(suffix)"
    let outputURL = args.output.map { URL(fileURLWithPath: $0) }
        ?? inputURL.deletingLastPathComponent()
            .appendingPathComponent("\(defaultName).\(args.codec.fileExtension)")

    // Size estimate before doing any work.
    let stride = timeLapse ? max(1.0, speed.rounded()) : 1.0
    let outFrames = Double(analysis.estimatedFrames) * Double(engineMultiplier) / stride
    let estFPS = analysis.duration > 0 ? outFrames / analysis.duration : 0
    let outW = analysis.displayWidth * args.upscale
    let outH = analysis.displayHeight * args.upscale
    let estimate = OutputSizeEstimate.estimateBytes(
        width: outW, height: outH, fps: estFPS, duration: analysis.duration,
        codec: args.codec, quality: args.quality, hasAudio: analysis.hasAudio,
        copiesAudio: abs(speed - 1) < 0.0001)
    print("  output: \(outW)×\(outH), \(outFrames.rounded()) frames, estimated \(humanMB(estimate))")

    if args.overwrite { try? FileManager.default.removeItem(at: outputURL) }

    let options = InterpolationOptions(multiplier: engineMultiplier,
                                       prioritizeQuality: args.prioritizeQuality,
                                       codec: args.codec,
                                       quality: args.quality,
                                       overwrite: args.overwrite,
                                       upscaleFactor: args.upscale,
                                       motionBlur: args.motionBlur,
                                       motionBlurStrength: args.blurStrength,
                                       speed: speed)

    var lastShown = -1
    do {
        let report = try await Interpolator().run(input: inputURL, output: outputURL,
                                                  options: options, analysis: analysis) { p in
            let pct = Int(p * 100)
            if pct != lastShown {
                lastShown = pct
                print(String(format: "\rworking… %3d%%", pct), terminator: "")
            }
        }
        let outSeconds = report.durationSeconds > 0 ? Double(report.outputFrames) / report.durationSeconds : 0
        print("\n\(report.headline) at \(report.outputWidth)×\(report.outputHeight), \(Int(outSeconds.rounded())) fps in \(String(format: "%.1f", report.elapsedSeconds)) s  → \(outputURL.path)")
        if report.audioCopied { print("audio: copied without re-encode") }
        if report.motionBlurApplied { print("motion blur: on") }
        if args.debug { for line in report.debugLines { print("debug: \(line)") } }
        if report.droppedFrames > 0 { print("warning: \(report.droppedFrames) frames dropped") }
        for w in report.warnings { print("note: \(w)") }
    } catch let e as InterpolationError {
        print("\nerror: \(e.message)")
        failures += 1
    } catch {
        print("\nerror: \(error.localizedDescription)")
        failures += 1
    }
}

exit(failures == 0 ? 0 : 1)
