import Foundation
import InbetweenCore

/*
  Inbetween CLI — batch interpolation without the GUI.

    inbetween-cli --input clip.mp4
    inbetween-cli --input clip.mp4 --multiplier 3 --codec hevc --quality 0.9
    inbetween-cli --input clip.mp4 --output out.mov --fast --overwrite
    inbetween-cli --list  clip.mp4            # analysis only, no work
*/

struct Args {
    var inputs: [String] = []
    var output: String?
    var multiplier = 2
    var codec: OutputCodec = .hevc
    var quality = 0.85
    var prioritizeQuality = true
    var overwrite = false
    var listOnly = false
}

func die(_ message: String) -> Never {
    FileHandle.standardError.write("error: \(message)\n".data(using: .utf8)!)
    exit(1)
}

func usage() -> Never {
    print("""
    inbetween-cli [options]

      --input <file>        repeatable; processes each file in turn
      --output <file>       default: <input>.<N>x.mov
      --multiplier <N>      2, 4 or 8 (anything from 2 to 8 works); default 2
      --codec <hevc|h264|prores422>  default hevc
      --quality <0.4-1.0>  default 0.85 (HEVC/H.264 only)
      --fast                prioritise speed over quality
      --overwrite           allow clobbering an existing output
      --list                print analysis and exit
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
        guard let m = Int(next()), InterpolationOptions.multiplierRange.contains(m) else {
            die("\(token) must be an integer from \(InterpolationOptions.multiplierRange.lowerBound) to \(InterpolationOptions.multiplierRange.upperBound)")
        }
        args.multiplier = m
    case "--codec", "-c":
        let v = next().lowercased()
        if v == "prores422" || v == "prores" { args.codec = .proRes422 }
        else if v == "hevc" { args.codec = .hevc }
        else if v == "h264" { args.codec = .h264 }
        else { die("unknown codec '\(v)'") }
    case "--quality", "-q": args.quality = Double(next()) ?? 0.85
    case "--fast": args.prioritizeQuality = false
    case "--overwrite": args.overwrite = true
    case "--list": args.listOnly = true
    case "--help", "-h": usage()
    default:
        // Bare paths are accepted as inputs, so `inbetween-cli clip.mp4` works.
        if !token.hasPrefix("-") { args.inputs.append(token) }
        else { die("unknown option '\(token)'") }
    }
    i += 1
}

var failures = 0

for path in args.inputs {
    let inputURL = URL(fileURLWithPath: path)
    if !FileManager.default.fileExists(atPath: inputURL.path) {
        print("error: no such file: \(path)")
        failures += 1
        continue
    }

    let analysis = try await SourceProbe.analyse(inputURL)
    let issues = SourceProbe.validate(analysis, multiplier: args.multiplier, codec: args.codec)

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

    let outputURL = args.output.map { URL(fileURLWithPath: $0) }
        ?? inputURL.deletingPathExtension().appendingPathExtension("\(args.multiplier)x.mov")

    if args.overwrite { try? FileManager.default.removeItem(at: outputURL) }

    let options = InterpolationOptions(multiplier: args.multiplier,
                                       prioritizeQuality: args.prioritizeQuality,
                                       codec: args.codec,
                                       quality: args.quality,
                                       overwrite: args.overwrite)

    var lastShown = -1
    do {
        let report = try await Interpolator().run(input: inputURL, output: outputURL, options: options) { p in
            let pct = Int(p * 100)
            if pct != lastShown {
                lastShown = pct
                print(String(format: "\rworking… %3d%%", pct), terminator: "")
            }
        }
        print("\n\(report.headline) at \(analysis.fps * Double(args.multiplier)) fps in \(String(format: "%.1f", report.elapsedSeconds)) s  → \(outputURL.path)")
        if report.droppedFrames > 0 { print("warning: \(report.droppedFrames) frames dropped") }
        for w in report.warnings { print("note: \(w)") }
    } catch let e as InterpolationError {
        print("\nerror: \(e.message)")
        failures += 1
    }
}

exit(failures == 0 ? 0 : 1)
