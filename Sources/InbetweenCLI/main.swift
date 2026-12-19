import Foundation
import InbetweenCore

/*
  Inbetween CLI — batch interpolation without the GUI.

    inbetween-cli --input clip.mp4
    inbetween-cli --input clip.mp4 --multiplier 3 --codec hevc --quality 0.9
    inbetween-cli --input clip.mp4 --output out.mov --fast --overwrite
    inbetween-cli --list  clip.mp4            # analysis only, no work

  Exit codes: 0 all files succeeded, 1 a job failed, 2 bad arguments.
*/

let cliVersion = "1.0"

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
}

func die(_ message: String) -> Never {
    FileHandle.standardError.write("error: \(message)\n".data(using: .utf8)!)
    exit(2)
}

func usage() -> Never {
    print("""
    inbetween-cli \(cliVersion) [options]

      --input <file>        repeatable; processes each file in turn
      --output <file>       default: <input>.<N>x.mov (.mp4 for h264)
      --multiplier <N>      2, 4 or 8 (anything from 2 to 8 works); default 2.
                             Use 1 with --upscale for upscale-only runs.
      --upscale <N>         Super Resolution scale factor (macOS 26+, needs the model).
                             Can be combined with --multiplier for both.
      --codec <hevc|h264|prores422>  default hevc
      --quality <0.4-1.0>  default 0.85 (HEVC/H.264 only)
      --fast                prioritise speed over quality
      --overwrite           allow clobbering an existing output
      --list                print analysis and exit
      --version             print the version and exit
    """)
    exit(0)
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
            die("\(token) must be an integer from \(InterpolationOptions.multiplierRange.lowerBound) to \(InterpolationOptions.multiplierRange.upperBound) (1 only with --upscale)")
        }
        args.multiplier = m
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
    case "--version", "-v":
        print(cliVersion)
        exit(0)
    case "--help", "-h": usage()
    default:
        // Bare paths are accepted as inputs, so `inbetween-cli clip.mp4` works.
        if !token.hasPrefix("-") { args.inputs.append(token) }
        else { die("unknown option '\(token)'") }
    }
    i += 1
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
    }
    let issues = SourceProbe.validate(analysis, multiplier: args.multiplier, codec: args.codec,
                                      upscaleFactor: args.upscale)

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

    // Same naming rule as the GUI: h264 defaults to .mp4, other codecs to .mov.
    // Name the default output after the mode: 2x, up2x, or up2x-4x.
    let stem = inputURL.deletingPathExtension().lastPathComponent
    let suffix: String
    if args.upscale > 1 && args.multiplier >= 2 {
        suffix = "up\(args.upscale)x-\(args.multiplier)x"
    } else if args.upscale > 1 {
        suffix = "up\(args.upscale)x"
    } else {
        suffix = "\(args.multiplier)x"
    }
    let outputURL = args.output.map { URL(fileURLWithPath: $0) }
        ?? inputURL.deletingPathExtension().appendingPathExtension("\(stem)-\(suffix).\(args.codec.fileExtension)")

    if args.overwrite { try? FileManager.default.removeItem(at: outputURL) }

    let options = InterpolationOptions(multiplier: args.multiplier,
                                       prioritizeQuality: args.prioritizeQuality,
                                       codec: args.codec,
                                       quality: args.quality,
                                       overwrite: args.overwrite,
                                       upscaleFactor: args.upscale)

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
        print("\n\(report.headline) at \(report.outputWidth)×\(report.outputHeight), \(analysis.fps * Double(args.multiplier)) fps in \(String(format: "%.1f", report.elapsedSeconds)) s  → \(outputURL.path)")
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
