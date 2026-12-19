import XCTest
import AVFoundation
import CoreMedia
import VideoToolbox
import RedshiftCore

/*
  Two layers:

  1. Pure logic (validation, codecs, timing maths) - runs everywhere, instantly.
  2. End-to-end runs against small clips in Tests/Fixtures, produced by
     scripts/make_fixtures.sh (CI runs it before the suite). Hand-rolling the
     same clips with AVAssetWriter is unreliable - the writer's audio/video
     mux stalls - so ffmpeg is the generator of record. Missing fixtures make
     the end-to-end tests skip rather than fail.
     These are also skipped on machines whose VideoToolbox has no frame-rate
     conversion hardware (GitHub's macOS runners, for example).
*/
final class InterpolatorTests: XCTestCase {

    private var tempDir: URL!

    static let fixtures = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent()          // Tests/RedshiftTests
        .deletingLastPathComponent()          // Tests
        .appendingPathComponent("Fixtures")

    override func setUpWithError() throws {
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("redshift-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: Fixtures

    private func fixture(_ name: String) throws -> URL {
        let url = InterpolatorTests.fixtures.appendingPathComponent(name)
        guard FileManager.default.fileExists(atPath: url.path) else {
            throw XCTSkip("missing fixture \(name) - regenerate with scripts/make_fixtures.sh")
        }
        return url
    }

    private static var probeResult: Bool?

    /// Whether this machine can actually run VideoToolbox frame interpolation.
    private static func interpolationAvailable() async -> Bool {
        if let cached = probeResult { return cached }
        var ok = false
        if VTFrameRateConversionConfiguration.isSupported {
            do {
                let src = InterpolatorTests.fixtures.appendingPathComponent("clip_30_20.mov")
                let out = URL(fileURLWithPath: NSTemporaryDirectory())
                    .appendingPathComponent("probe-\(UUID().uuidString).mov")
                try? FileManager.default.removeItem(at: out)
                _ = try await Interpolator().run(input: src, output: out,
                                                 options: InterpolationOptions(multiplier: 2)) { _ in }
                ok = true
            } catch {
                ok = false
            }
        }
        probeResult = ok
        return ok
    }

    private func skipIfUnsupported() async throws {
        if await InterpolatorTests.interpolationAvailable() == false {
            throw XCTSkip("this machine has no frame-rate conversion hardware")
        }
    }

    func outName(_ input: URL, _ multiplier: Int, _ codec: OutputCodec = .hevc) -> URL {
        tempDir.appendingPathComponent("\(input.deletingPathExtension().lastPathComponent)-\(multiplier)x-\(codec.rawValue).mov")
    }

    func run(_ input: URL, multiplier: Int, codec: OutputCodec = .hevc) async throws -> InterpolationReport {
        let out = outName(input, multiplier, codec)
        try? FileManager.default.removeItem(at: out)
        return try await Interpolator().run(input: input, output: out,
                                           options: InterpolationOptions(multiplier: multiplier,
                                                                       prioritizeQuality: true,
                                                                       codec: codec,
                                                                       quality: 0.85)) { _ in }
    }

    func frameTimes(_ url: URL) throws -> [Double] {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track,
                                          outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(out)
        reader.startReading()
        var times: [Double] = []
        while let sb = out.copyNextSampleBuffer() {
            times.append(CMSampleBufferGetPresentationTimeStamp(sb).seconds)
        }
        return times
    }

    // MARK: Pure logic - no hardware, no fixtures

    private func analysis(fps: Double, width: Int = 320, height: Int = 240,
                          duration: Double = 2, audio: Bool = true) -> SourceAnalysis {
        SourceAnalysis(url: URL(fileURLWithPath: "x.mov"), name: "x.mov",
                       width: width, height: height, displayWidth: width, displayHeight: height,
                       fps: fps, duration: duration, codec: "HEVC", hasAudio: audio)
    }

    func testPresetMultipliersAreTwoFourEight() {
        XCTAssertEqual(InterpolationOptions.presetMultipliers, [2, 4, 8])
    }

    func testMultiplierRangeIsEnforced() {
        // The presets plus every custom factor in range are accepted.
        for m in [2, 3, 4, 5, 6, 7, 8] {
            XCTAssertTrue(SourceProbe.validate(analysis(fps: 30), multiplier: m, codec: .hevc)
                            .filter { $0.severity == .blocker }.isEmpty,
                          "\(m)x should be accepted")
        }
        for m in [1, 9, 0, -2] {
            XCTAssertTrue(SourceProbe.validate(analysis(fps: 30), multiplier: m, codec: .hevc)
                            .contains { $0.severity == .blocker && $0.message.contains("Speed-up factor") },
                          "\(m)x should be rejected")
        }
    }

    func testFrameSizeLimits() {
        let tiny = SourceProbe.validate(analysis(fps: 30, width: 8, height: 8), multiplier: 2, codec: .hevc)
        XCTAssertTrue(tiny.contains { $0.severity == .blocker && $0.message.contains("too small") })

        let huge = SourceProbe.validate(analysis(fps: 30, width: 10000, height: 10000), multiplier: 2, codec: .hevc)
        XCTAssertTrue(huge.contains { $0.severity == .blocker && $0.message.contains("exceeds") })

        let ok = SourceProbe.validate(analysis(fps: 30, width: 3840, height: 2160), multiplier: 2, codec: .hevc)
        XCTAssertFalse(ok.contains { $0.severity == .blocker })
    }

    func testUnevenGridWarnsButDoesNotBlock() {
        // 24 * 3 = 72 fps: 600 / 72 = 8.333 ticks per frame.
        let issues = SourceProbe.validate(analysis(fps: 24), multiplier: 3, codec: .hevc)
        XCTAssertTrue(issues.contains { $0.severity == .warning && $0.message.contains("600-tick") })
        XCTAssertFalse(issues.contains { $0.severity == .blocker })

        // 30 * 2 = 60 fps: exactly 10 ticks, no warning.
        let clean = SourceProbe.validate(analysis(fps: 30), multiplier: 2, codec: .hevc)
        XCTAssertFalse(clean.contains { $0.message.contains("600-tick") })
    }

    func testHighFrameRateWarns() {
        let issues = SourceProbe.validate(analysis(fps: 60), multiplier: 4, codec: .hevc)
        XCTAssertTrue(issues.contains { $0.severity == .warning && $0.message.contains("240 fps") },
                      "60 fps at 4x should warn about the 240 fps output")
    }

    func testMultiplierOneIsOnlyAllowedWithUpscaling() {
        let plain = SourceProbe.validate(analysis(fps: 30), multiplier: 1, codec: .hevc)
        XCTAssertTrue(plain.contains { $0.severity == .blocker && $0.message.contains("Speed-up factor") },
                      "1x should be rejected without upscaling")

        let withUpscale = SourceProbe.validate(analysis(fps: 30), multiplier: 1, codec: .hevc, upscaleFactor: 2)
        XCTAssertFalse(withUpscale.contains { $0.message.contains("Speed-up factor") },
                       "1x should be allowed with upscaling")
    }

    func testUpscaleInputLimitIsEnforced() {
        let big = SourceProbe.validate(analysis(fps: 30, width: 3840, height: 2160), multiplier: 2, codec: .hevc, upscaleFactor: 2)
        XCTAssertTrue(big.contains { $0.severity == .blocker && $0.message.contains("Upscaling works on clips up to") },
                      "4K input should be blocked when upscaling")

        let ok = SourceProbe.validate(analysis(fps: 30, width: 1920, height: 1080), multiplier: 2, codec: .hevc, upscaleFactor: 2)
        XCTAssertFalse(ok.contains { $0.message.contains("Upscaling works on clips up to") },
                       "1080p input is inside the upscale limit")
    }

    func testUpscaleWarnsAboutTime() {
        let issues = SourceProbe.validate(analysis(fps: 30, width: 1280, height: 720), multiplier: 2, codec: .hevc, upscaleFactor: 2)
        XCTAssertTrue(issues.contains { $0.severity == .warning && $0.message.contains("takes longer") },
                      "upscaling should warn that it takes longer")
    }

    func testPortraitUpscaleDimensions() {
        let portrait = SourceProbe.validate(analysis(fps: 30, width: 1080, height: 1920), multiplier: 2, codec: .hevc, upscaleFactor: 2)
        XCTAssertFalse(portrait.contains { $0.message.contains("Upscaling works on clips up to") },
                       "portrait 1080 × 1920 should be accepted")

        let tooBig = SourceProbe.validate(analysis(fps: 30, width: 1440, height: 2560), multiplier: 2, codec: .hevc, upscaleFactor: 2)
        XCTAssertTrue(tooBig.contains { $0.severity == .blocker && $0.message.contains("Upscaling works on clips up to") },
                      "a portrait clip over 1080p should be blocked")
    }

    func testUpscaleSupportMatchesMachine() {
        if UpscaleSupport.isSupported {
            XCTAssertFalse(UpscaleSupport.availableScaleFactors.isEmpty,
                           "a supported Mac should report at least one scale factor")
        } else {
            let issues = SourceProbe.validate(analysis(fps: 30), multiplier: 2, codec: .hevc, upscaleFactor: 2)
            XCTAssertTrue(issues.contains { $0.severity == .blocker && $0.message.contains("isn't supported") },
                          "an unsupported Mac should block upscaling")
        }
    }

    func testCodecNames() {
        XCTAssertEqual(SourceProbe.codecName(0x68766331), "HEVC")   // hvc1
        XCTAssertEqual(SourceProbe.codecName(0x61766331), "H.264")  // avc1
        XCTAssertEqual(SourceProbe.codecName(0x61706368), "ProRes") // apch
    }

    func testEstimatedFrames() {
        XCTAssertEqual(analysis(fps: 29.97, duration: 10).estimatedFrames, 300)
    }

    // MARK: End to end

    func testFrameCountIsExactAt2x() async throws {
        try await skipIfUnsupported()
        let r = try await run(try fixture("clip_30_60.mov"), multiplier: 2)
        XCTAssertEqual(r.sourceFrames, 60)
        XCTAssertEqual(r.outputFrames, 119, "2x of 60 frames is 60 + 59 interpolated")
        XCTAssertEqual(r.generatedFrames, 59)
        XCTAssertEqual(r.droppedFrames, 0, "frames were silently dropped")
    }

    func testFrameCountIsExactAtEverySupportedFactor() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_24_20.mov")
        for m in InterpolationOptions.multiplierRange {
            let expected = 20 + (m - 1) * 19
            let r = try await run(src, multiplier: m)
            XCTAssertEqual(r.sourceFrames, 20)
            XCTAssertEqual(r.outputFrames, expected,
                           "\(m)x produced \(r.outputFrames) frames, expected \(expected)")
            XCTAssertEqual(r.generatedFrames, (m - 1) * 19)
            XCTAssertEqual(r.droppedFrames, 0)
        }
    }

    func testTimestampsAreStrictlyIncreasing() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_24_40.mov")
        let r = try await run(src, multiplier: 3)
        let times = try frameTimes(outName(src, 3))

        XCTAssertEqual(times.count, r.outputFrames)
        for i in 1..<times.count {
            XCTAssertGreaterThan(times[i], times[i - 1], "timestamp did not advance at frame \(i)")
        }
        let idealStep = 1.0 / 72.0
        for i in 1..<times.count {
            XCTAssertLessThanOrEqual(abs(times[i] - times[i - 1] - idealStep), 2.0 / 600.0,
                                    "uneven frame spacing at frame \(i): \(times[i] - times[i - 1])s")
        }
        let drift = abs(times.last! - times.first! - idealStep * Double(times.count - 1))
        XCTAssertLessThanOrEqual(drift, 0.01, "cumulative timing drift too large: \(drift)s")
    }

    func testAudioTrackIsPreserved() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_30.mov")
        let r = try await run(src, multiplier: 2)
        XCTAssertGreaterThan(r.audioSamples, 0, "the audio track was not carried through")
        let asset = AVURLAsset(url: outName(src, 2))
        XCTAssertFalse(asset.tracks(withMediaType: .audio).isEmpty)
    }

    func testOutputWithoutAudioStillWorks() async throws {
        try await skipIfUnsupported()
        let r = try await run(try fixture("clip_30_30_silent.mov"), multiplier: 2)
        XCTAssertEqual(r.outputFrames, 59)
        XCTAssertEqual(r.audioSamples, 0)
    }

    func testH264OutputIsProduced() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_20.mov")
        let r = try await run(src, multiplier: 2, codec: .h264)
        XCTAssertGreaterThan(r.outputSizeBytes, 0)
        let asset = AVURLAsset(url: outName(src, 2, .h264))
        let formats = try await asset.tracks(withMediaType: .video).first!.load(.formatDescriptions)
        XCTAssertEqual(SourceProbe.codecName(CMFormatDescriptionGetMediaSubType(formats.first!)), "H.264")
    }

    func testRefusesToOverwrite() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_20.mov")
        let out = tempDir.appendingPathComponent("existing.mov")
        FileManager.default.createFile(atPath: out.path, contents: Data("existing".utf8))
        do {
            _ = try await Interpolator().run(input: src, output: out,
                                            options: InterpolationOptions(multiplier: 2)) { _ in }
            XCTFail("expected an overwrite error")
        } catch let e as InterpolationError {
            switch e {
            case .invalidInput(let m): XCTAssertTrue(m.contains("already exists"))
            default: XCTFail("wrong error: \(e)")
            }
        }
        XCTAssertNotNil(FileManager.default.contents(atPath: out.path), "the existing file was clobbered")
    }

    func testOverwriteFlagReplacesAnExistingFile() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_20.mov")
        let out = tempDir.appendingPathComponent("replaced.mov")
        FileManager.default.createFile(atPath: out.path, contents: Data("stale".utf8))
        let r = try await Interpolator().run(input: src, output: out,
                                            options: InterpolationOptions(multiplier: 2, overwrite: true)) { _ in }
        XCTAssertEqual(r.outputFrames, 39)
        XCTAssertGreaterThan(r.outputSizeBytes, 1000, "the stub file was not replaced by the real clip")
    }

    func testQualityIsClampedToTheLegalRange() {
        XCTAssertEqual(InterpolationOptions(quality: 2.0).quality, 1.0)
        XCTAssertEqual(InterpolationOptions(quality: 0.0).quality, 0.4)
        XCTAssertEqual(InterpolationOptions(quality: 0.7).quality, 0.7)
    }

    func testRejectsBadMultiplierThroughTheEngine() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_20.mov")
        do {
            _ = try await Interpolator().run(input: src,
                                            output: outName(src, 9),
                                            options: InterpolationOptions(multiplier: 9)) { _ in }
            XCTFail("expected validation to reject 9x")
        } catch let e as InterpolationError {
            if case .invalidInput = e { return }
            XCTFail("wrong error: \(e)")
        }
    }

    func testCancellationStopsTheJob() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_240_640.mov")
        let out = outName(src, 4)
        let task = Task { () -> Result<InterpolationReport, Error> in
            do {
                return .success(try await Interpolator().run(input: src, output: out,
                                                             options: InterpolationOptions(multiplier: 4)) { _ in })
            } catch {
                return .failure(error)
            }
        }
        try? await Task.sleep(for: .milliseconds(400))
        task.cancel()
        switch await task.value {
        case .success: XCTFail("cancellation did not stop the job")
        case .failure(let e):
            if let ie = e as? InterpolationError, case .cancelled = ie { return }
            XCTFail("wrong error after cancel: \(e)")
        }
    }

    func testUpscaleOnlyProducesBiggerFrames() async throws {
        try await skipIfUnsupported()
        guard UpscaleSupport.isSupported, let scale = UpscaleSupport.availableScaleFactors.first else {
            throw XCTSkip("this machine has no Super Resolution support")
        }
        let src = try fixture("clip_30_20.mov")
        guard UpscaleSupport.modelState(width: 320, height: 240, scaleFactor: scale) == .ready else {
            throw XCTSkip("Super Resolution model is not downloaded")
        }
        let out = tempDir.appendingPathComponent("upscaled-\(scale)x.mov")
        try? FileManager.default.removeItem(at: out)
        let r = try await Interpolator().run(input: src, output: out,
                                             options: InterpolationOptions(multiplier: 1,
                                                                           upscaleFactor: scale)) { _ in }
        XCTAssertEqual(r.sourceFrames, 20)
        XCTAssertEqual(r.outputFrames, 20, "upscale-only keeps the frame count")
        XCTAssertEqual(r.generatedFrames, 0)
        XCTAssertEqual(r.outputWidth, 320 * scale)
        XCTAssertEqual(r.outputHeight, 240 * scale)
        let a = try await SourceProbe.analyse(out)
        XCTAssertEqual(a.width, 320 * scale)
        XCTAssertEqual(a.height, 240 * scale)
    }

    // MARK: New features - pure logic

    func testTargetFrameRatePicksClosestMultiplier() {
        XCTAssertEqual(FrameRatePlan.multiplier(sourceFPS: 30, targetFPS: 60), 2)
        XCTAssertEqual(FrameRatePlan.multiplier(sourceFPS: 30, targetFPS: 120), 4)
        XCTAssertEqual(FrameRatePlan.multiplier(sourceFPS: 24, targetFPS: 120), 5)
        XCTAssertEqual(FrameRatePlan.multiplier(sourceFPS: 24, targetFPS: 60), 3)
        XCTAssertNil(FrameRatePlan.multiplier(sourceFPS: 60, targetFPS: 60), "a target at the source rate has nothing to add")
        XCTAssertNil(FrameRatePlan.multiplier(sourceFPS: 120, targetFPS: 60))
    }

    func testSpeedValidation() {
        let bad = SourceProbe.validate(analysis(fps: 30), multiplier: 2, codec: .hevc, speed: 3)
        XCTAssertTrue(bad.contains { $0.severity == .blocker && $0.message.contains("Speed 3.0×") })

        let slowNoInterp = SourceProbe.validate(analysis(fps: 30), multiplier: 1, codec: .hevc, speed: 0.5)
        XCTAssertTrue(slowNoInterp.contains { $0.severity == .blocker && $0.message.contains("Slow motion needs interpolation") })

        let slow = SourceProbe.validate(analysis(fps: 30), multiplier: 2, codec: .hevc, speed: 0.5)
        XCTAssertFalse(slow.contains { $0.severity == .blocker })
        XCTAssertTrue(slow.contains { $0.severity == .warning && $0.message.contains("skips audio") })

        // Time-lapse ignores the multiplier, so 1 is fine without upscaling.
        let lapse = SourceProbe.validate(analysis(fps: 30), multiplier: 1, codec: .hevc, speed: 2)
        XCTAssertFalse(lapse.contains { $0.severity == .blocker }, "time-lapse should work on its own")
        XCTAssertTrue(lapse.contains { $0.severity == .warning && $0.message.contains("Time-lapse") })
    }

    func testMotionBlurValidation() {
        let issues = SourceProbe.validate(analysis(fps: 30), multiplier: 2, codec: .hevc, motionBlur: true)
        if MotionBlurSupport.isSupported {
            XCTAssertFalse(issues.contains { $0.severity == .blocker })
        } else {
            XCTAssertTrue(issues.contains { $0.severity == .blocker && $0.message.contains("Motion blur") })
        }
    }

    func testSizeEstimateIsOrderedAndPositive() {
        let hevc = OutputSizeEstimate.estimateBytes(width: 1920, height: 1080, fps: 60, duration: 10,
                                                    codec: .hevc, quality: 0.85, hasAudio: true)
        let h264 = OutputSizeEstimate.estimateBytes(width: 1920, height: 1080, fps: 60, duration: 10,
                                                    codec: .h264, quality: 0.85, hasAudio: true)
        let proRes = OutputSizeEstimate.estimateBytes(width: 1920, height: 1080, fps: 60, duration: 10,
                                                      codec: .proRes422, quality: 0.85, hasAudio: true)
        XCTAssertGreaterThan(hevc, 1_000_000)
        XCTAssertGreaterThan(h264, hevc)
        XCTAssertGreaterThan(proRes, h264)
        XCTAssertEqual(OutputSizeEstimate.estimateBytes(width: 0, height: 1080, fps: 60, duration: 10,
                                                        codec: .hevc, quality: 0.85, hasAudio: false), 0)
        let silent = OutputSizeEstimate.estimateBytes(width: 640, height: 360, fps: 30, duration: 2,
                                                      codec: .hevc, quality: 0.85, hasAudio: false)
        let withAudio = OutputSizeEstimate.estimateBytes(width: 640, height: 360, fps: 30, duration: 2,
                                                         codec: .hevc, quality: 0.85, hasAudio: true)
        XCTAssertGreaterThan(withAudio, silent)
    }

    func testMachineCapabilitiesReflectSupport() {
        let caps = MachineCapabilities.current()
        XCTAssertEqual(caps.items.count, 4)
        let frc = caps.items.first { $0.title == "Frame interpolation" }
        XCTAssertEqual(frc?.available, VTFrameRateConversionConfiguration.isSupported)
        let sr = caps.items.first { $0.title == "Super Resolution" }
        XCTAssertEqual(sr?.available, UpscaleSupport.isSupported)
        let blur = caps.items.first { $0.title == "Motion blur" }
        XCTAssertEqual(blur?.available, MotionBlurSupport.isSupported)
        let always = caps.items.first { $0.title.hasPrefix("Queue") }
        XCTAssertEqual(always?.available, true)
        XCTAssertFalse(caps.osVersion.isEmpty)
    }

    func testUpdateVersionComparison() {
        XCTAssertTrue(UpdateVersion.isNewer("v1.4.0", than: "1.3.0"))
        XCTAssertFalse(UpdateVersion.isNewer("v1.3.0", than: "1.3.0"))
        XCTAssertFalse(UpdateVersion.isNewer("v1.2.1", than: "1.3.0"))
        XCTAssertTrue(UpdateVersion.isNewer("1.10.0", than: "1.9.9"))
    }

    // MARK: New features - end to end

    func testTimeLapseDropsFramesAndAudio() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_20.mov")
        let out = tempDir.appendingPathComponent("lapse.mov")
        try? FileManager.default.removeItem(at: out)
        let r = try await Interpolator().run(input: src, output: out,
                                             options: InterpolationOptions(multiplier: 1, speed: 2)) { _ in }
        XCTAssertEqual(r.sourceFrames, 10, "2× time-lapse keeps every second frame")
        XCTAssertEqual(r.outputFrames, 10)
        XCTAssertEqual(r.generatedFrames, 0)
        XCTAssertEqual(r.audioSamples, 0)
        XCTAssertFalse(r.audioCopied)
        XCTAssertEqual(r.durationSeconds, 20.0 / 30.0 / 2.0, accuracy: 0.05)
        XCTAssertTrue(r.warnings.contains { $0.contains("Time-lapse") })
    }

    func testSlowMotionStretchesDurationAndSkipsAudio() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_20.mov")
        let out = tempDir.appendingPathComponent("slow.mov")
        try? FileManager.default.removeItem(at: out)
        let r = try await Interpolator().run(input: src, output: out,
                                             options: InterpolationOptions(multiplier: 2, speed: 0.5)) { _ in }
        XCTAssertEqual(r.sourceFrames, 20)
        XCTAssertEqual(r.outputFrames, 39, "0.5× slow motion still interpolates to 2× frames")
        XCTAssertEqual(r.audioSamples, 0)
        XCTAssertEqual(r.speed, 0.5)
        XCTAssertEqual(r.durationSeconds, 2.0 * 20.0 / 30.0, accuracy: 0.05, "0.5× doubles the clip length")
        let times = try frameTimes(out)
        XCTAssertEqual(times.count, r.outputFrames)
        if let last = times.last {
            XCTAssertEqual(last, 19.0 / 30.0 * 2.0, accuracy: 0.05, "the last frame sits near the stretched end")
        }
    }

    func testAudioIsCopiedWithoutReEncode() async throws {
        try await skipIfUnsupported()
        let src = try fixture("clip_30_30.mov")
        let r = try await run(src, multiplier: 2)
        XCTAssertTrue(r.audioCopied, "audio should be copied, not re-encoded")
        let sourceAsset = AVURLAsset(url: src)
        let sourceTrack = try await sourceAsset.loadTracks(withMediaType: .audio).first!
        let sourceFormat = try await sourceTrack.load(.formatDescriptions).first
        let outputAsset = AVURLAsset(url: outName(src, 2))
        let outputTrack = try await outputAsset.loadTracks(withMediaType: .audio).first!
        let outputFormat = try await outputTrack.load(.formatDescriptions).first
        XCTAssertNotNil(sourceFormat)
        XCTAssertNotNil(outputFormat)
        XCTAssertEqual(CMFormatDescriptionGetMediaSubType(sourceFormat!),
                       CMFormatDescriptionGetMediaSubType(outputFormat!))
    }

    /// Samples the first decoded frame: the share of strongly-green pixels and
    /// the brightness variance. A solid or garbled green/black frame has a high
    /// green share and near-zero variance.
    private func firstFrameStats(_ url: URL) throws -> (greenShare: Double, variance: Double) {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .video).first else { return (1, 0) }
        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderTrackOutput(track: track,
                                          outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(out)
        reader.startReading()
        guard let sb = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) else { return (1, 0) }
        CVPixelBufferLockBaseAddress(pb, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pb, .readOnly) }
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        let bytesPerRow = CVPixelBufferGetBytesPerRow(pb)
        guard let raw = CVPixelBufferGetBaseAddress(pb) else { return (1, 0) }
        let base = raw.assumingMemoryBound(to: UInt8.self)
        var green = 0
        var total = 0
        var lums: [Double] = []
        let stepX = max(1, w / 64)
        let stepY = max(1, h / 64)
        for y in stride(from: 0, to: h, by: stepY) {
            for x in stride(from: 0, to: w, by: stepX) {
                let p = base + y * bytesPerRow + x * 4
                let b = Double(p[0]), g = Double(p[1]), r = Double(p[2])
                total += 1
                if g > 60 && g > r * 2.0 && g > b * 2.0 { green += 1 }
                lums.append(0.114 * b + 0.587 * g + 0.299 * r)
            }
        }
        let mean = lums.reduce(0, +) / Double(max(1, lums.count))
        let variance = lums.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(max(1, lums.count))
        return (total > 0 ? Double(green) / Double(total) : 1, variance)
    }

    func testUpscaleAndInterpolateProducesValidFrames() async throws {
        try await skipIfUnsupported()
        guard UpscaleSupport.isSupported, let scale = UpscaleSupport.availableScaleFactors.first else {
            throw XCTSkip("this machine has no Super Resolution support")
        }
        let src = try fixture("clip_30_20.mov")
        guard UpscaleSupport.modelState(width: 320, height: 240, scaleFactor: scale) == .ready else {
            throw XCTSkip("Super Resolution model is not downloaded")
        }
        let out = tempDir.appendingPathComponent("both-\(scale)x.mov")
        try? FileManager.default.removeItem(at: out)
        let r = try await Interpolator().run(input: src, output: out,
                                             options: InterpolationOptions(multiplier: 2,
                                                                           upscaleFactor: scale)) { _ in }
        let debug = r.debugLines.joined(separator: " | ")
        XCTAssertEqual(r.sourceFrames, 20, debug)
        XCTAssertEqual(r.outputFrames, 39, "upscale + interpolate should still produce 2× frames; \(debug)")
        XCTAssertEqual(r.outputWidth, 320 * scale, debug)
        XCTAssertEqual(r.outputHeight, 240 * scale, debug)
        let a = try await SourceProbe.analyse(out)
        XCTAssertEqual(a.width, 320 * scale, debug)
        XCTAssertEqual(a.height, 240 * scale, debug)
        let stats = try firstFrameStats(out)
        XCTAssertLessThan(stats.greenShare, 0.6, "output looks like a garbled green frame; \(debug)")
        XCTAssertGreaterThan(stats.variance, 20, "output frame is blank or black; \(debug)")
        // Check every frame, including the interpolated ones.
        let bad = try await OutputCheck.badFrames(url: out)
        let badList = bad.map {
            "frame \($0.index) green=\(String(format: "%.2f", $0.greenShare)) var=\(String(format: "%.1f", $0.variance)) mean=\(String(format: "%.1f", $0.mean))"
        }.joined(separator: "; ")
        XCTAssertTrue(bad.isEmpty, "frames look blank or garbled: \(badList); \(debug)")
    }

    func testMotionBlurKeepsFrameCount() async throws {
        try await skipIfUnsupported()
        guard MotionBlurSupport.isSupported else { throw XCTSkip("this Mac has no motion blur support") }
        let src = try fixture("clip_30_20.mov")
        let out = tempDir.appendingPathComponent("blur.mov")
        try? FileManager.default.removeItem(at: out)
        let r = try await Interpolator().run(input: src, output: out,
                                             options: InterpolationOptions(multiplier: 2, motionBlur: true,
                                                                           motionBlurStrength: 40)) { _ in }
        XCTAssertEqual(r.sourceFrames, 20)
        XCTAssertEqual(r.outputFrames, 39)
        XCTAssertTrue(r.motionBlurApplied)
        XCTAssertGreaterThan(r.outputSizeBytes, 1000)
    }
}
