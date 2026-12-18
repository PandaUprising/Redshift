import XCTest
import AVFoundation
import CoreMedia
import InbetweenCore

/*
  Every test drives the real VideoToolbox pipeline against a generated fixture,
  so a regression in frame counting or timing fails loudly instead of needing
  a human to watch a clip.
*/
final class InterpolatorTests: XCTestCase {

    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("inbetween-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    // MARK: Fixtures

    func makeFixture(name: String, width: Int = 320, height: Int = 240,
                     fps: Int = 30, frames: Int = 60, audio: Bool = true) async throws -> URL {
        let url = tempDir.appendingPathComponent(name)
        try? FileManager.default.removeItem(at: url)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)

        let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: width, AVVideoHeightKey: height
        ])
        vIn.expectsMediaDataInRealTime = false
        let attrs = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
        writer.add(vIn)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: attrs)

        var aIn: AVAssetWriterInput?
        if audio {
            aIn = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1
            ])
            aIn!.expectsMediaDataInRealTime = false
            writer.add(aIn!)
        }

        writer.startWriting()
        writer.startSession(atSourceTime: .zero)

        // The writer's queue fills up as it encodes; readiness returns once it
        // drains. Bounded so a stalled writer fails the test instead of hanging it.
        func pump(_ input: AVAssetWriterInput) -> Bool {
            var waited = 0.0
            while !input.isReadyForMoreMediaData {
                if waited > 60 { return false }
                Thread.sleep(forTimeInterval: 0.02)
                waited += 0.02
            }
            return true
        }

        if let aIn {
            for sb in try pcmSamples(seconds: max(1.0, Double(frames) / Double(fps))) {
                if !pump(aIn) { XCTFail("fixture writer stalled on the audio track"); break }
                aIn.append(sb)
            }
            aIn.markAsFinished()      // never leave an input unfinished: finishWriting() waits for it
        }

        for i in 0..<frames {
            if !pump(vIn) { XCTFail("fixture writer stalled on the video track"); break }
            var pb: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adaptor.pixelBufferPool!, &pb)
            adaptor.append(pb!, withPresentationTime: CMTimeMake(value: Int64(i), timescale: Int32(fps)))
        }
        vIn.markAsFinished()
        await writer.finishWriting()
        return url
    }

    /// A short 440 Hz tone, written as a WAV and read back through AVAssetReader so
    /// the audio tests have real sample buffers to follow through the pipeline.
    func pcmSamples(seconds: Double) throws -> [CMSampleBuffer] {
        let rate = 44100
        let count = Int(seconds * Double(rate))
        var wav = Data()
        func u32(_ v: UInt32) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 4)) }
        func u16(_ v: UInt16) { var x = v.littleEndian; wav.append(Data(bytes: &x, count: 2)) }

        wav.append("RIFF".data(using: .ascii)!)
        u32(36 + UInt32(count * 2))
        wav.append("WAVE".data(using: .ascii)!)
        wav.append("fmt ".data(using: .ascii)!)
        u32(16)
        u16(1)              // PCM
        u16(1)              // mono
        u32(UInt32(rate))
        u32(UInt32(rate * 2))
        u16(2)
        u16(16)
        wav.append("data".data(using: .ascii)!)
        u32(UInt32(count * 2))
        for i in 0..<count {
            let s = Int16(sin(2 * Double.pi * 440.0 * Double(i) / Double(rate)) * 20000)
            var x = s
            wav.append(Data(bytes: &x, count: 2))
        }

        let wavURL = tempDir.appendingPathComponent("tone.wav")
        try wav.write(to: wavURL)

        let asset = AVURLAsset(url: wavURL)
        guard let track = asset.tracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVLinearPCMBitDepthKey: 16,
            AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ])
        reader.add(output)
        reader.startReading()
        var buffers: [CMSampleBuffer] = []
        while let sb = output.copyNextSampleBuffer() { buffers.append(sb) }
        return buffers
    }

    func run(_ input: URL, multiplier: Int, codec: OutputCodec = .hevc) async throws -> InterpolationReport {
        let out = input.deletingPathExtension().appendingPathExtension("\(multiplier)x.mov")
        try? FileManager.default.removeItem(at: out)
        return try await Interpolator().run(input: input, output: out,
                                           options: InterpolationOptions(multiplier: multiplier,
                                                                       prioritizeQuality: true,
                                                                       codec: codec,
                                                                       quality: 0.85)) { _ in }
    }

    func outputOf(_ input: URL, _ multiplier: Int) -> URL {
        input.deletingPathExtension().appendingPathExtension("\(multiplier)x.mov")
    }

    /// Reads back the written file's frame timestamps.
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

    // MARK: Frame accounting

    func testFrameCountIsExactAt2x() async throws {
        let fixture = try await makeFixture(name: "a.mov", fps: 30, frames: 60)
        let r = try await run(fixture, multiplier: 2)
        XCTAssertEqual(r.sourceFrames, 60)
        XCTAssertEqual(r.outputFrames, 119)
        XCTAssertEqual(r.generatedFrames, 59)
        XCTAssertEqual(r.droppedFrames, 0, "frames were silently dropped")
    }

    func testFrameCountIsExactAt3xAnd4x() async throws {
        let fixture = try await makeFixture(name: "b.mov", fps: 30, frames: 40)
        let r3 = try await run(fixture, multiplier: 3)
        XCTAssertEqual(r3.outputFrames, 40 + 2 * 39)

        let r4 = try await run(fixture, multiplier: 4)
        XCTAssertEqual(r4.outputFrames, 40 + 3 * 39)
    }

    func testTimestampsAreStrictlyIncreasing() async throws {
        let fixture = try await makeFixture(name: "c.mov", fps: 24, frames: 40)   // 24fps is the awkward grid case
        let r = try await run(fixture, multiplier: 3)
        let times = try frameTimes(outputOf(fixture, 3))
        XCTAssertEqual(times.count, r.outputFrames)
        for i in 1..<times.count {
            XCTAssertGreaterThan(times[i], times[i - 1], "timestamp did not advance at frame \(i)")
        }
        let idealStep = 1.0 / (24.0 * 3)
        let drift = abs(times.last! - times.first! - idealStep * Double(times.count - 1))
        XCTAssertLessThanOrEqual(drift, 1.0 / 600.0, "cumulative timing drift too large: \(drift)s")
    }

    // MARK: Audio and codecs

    func testAudioTrackIsPreserved() async throws {
        let fixture = try await makeFixture(name: "withaudio.mov", fps: 30, frames: 30, audio: true)
        let r = try await run(fixture, multiplier: 2)
        XCTAssertGreaterThan(r.audioSamples, 0, "the audio track was not carried through")
        let asset = AVURLAsset(url: outputOf(fixture, 2))
        XCTAssertFalse(asset.tracks(withMediaType: .audio).isEmpty)
    }

    func testOutputWithoutAudioStillWorks() async throws {
        let fixture = try await makeFixture(name: "silent.mov", fps: 30, frames: 30, audio: false)
        let r = try await run(fixture, multiplier: 2)
        XCTAssertEqual(r.outputFrames, 59)
        XCTAssertEqual(r.audioSamples, 0)
    }

    func testH264OutputIsProduced() async throws {
        let fixture = try await makeFixture(name: "d.mov", fps: 30, frames: 30)
        let r = try await run(fixture, multiplier: 2, codec: .h264)
        XCTAssertGreaterThan(r.outputSizeBytes, 0)
        let asset = AVURLAsset(url: outputOf(fixture, 2))
        let track = asset.tracks(withMediaType: .video).first!
        let formats = try await track.load(.formatDescriptions)
        XCTAssertEqual(SourceProbe.codecName(CMFormatDescriptionGetMediaSubType(formats.first!)), "H.264")
    }

    // MARK: Guard rails

    func testRefusesToOverwrite() async throws {
        let fixture = try await makeFixture(name: "e.mov", fps: 30, frames: 20)
        let out = outputOf(fixture, 2)
        FileManager.default.createFile(atPath: out.path, contents: Data("existing".utf8))
        do {
            _ = try await Interpolator().run(input: fixture, output: out,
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

    func testRejectsBadMultiplier() async throws {
        let fixture = try await makeFixture(name: "f.mov", fps: 30, frames: 20)
        do {
            _ = try await Interpolator().run(input: fixture,
                                            output: outputOf(fixture, 9),
                                            options: InterpolationOptions(multiplier: 9)) { _ in }
            XCTFail("expected validation to reject 9x")
        } catch let e as InterpolationError {
            if case .invalidInput = e { return }
            XCTFail("wrong error: \(e)")
        }
    }

    func testCancellationStopsTheJob() async throws {
        let fixture = try await makeFixture(name: "g.mov", width: 640, height: 360, fps: 30, frames: 240)
        let task = Task { () -> Result<InterpolationReport, Error> in
            do {
                return .success(try await Interpolator().run(input: fixture,
                                                             output: outputOf(fixture, 4),
                                                             options: InterpolationOptions(multiplier: 4)) { _ in })
            } catch {
                return .failure(error)
            }
        }
        Thread.sleep(forTimeInterval: 0.4)
        task.cancel()
        switch await task.value {
        case .success: XCTFail("cancellation did not stop the job")
        case .failure(let e):
            if let ie = e as? InterpolationError, case .cancelled = ie { return }
            XCTFail("wrong error after cancel: \(e)")
        }
    }

    func testValidationWarnsOnUnevenGrid() async throws {
        let fixture = try await makeFixture(name: "h.mov", fps: 24, frames: 20)
        let a = try await SourceProbe.analyse(fixture)
        let issues = SourceProbe.validate(a, multiplier: 3, codec: .hevc)
        XCTAssertTrue(issues.contains { $0.severity == ValidationSeverity.warning && $0.message.contains("600-tick") },
                      "expected a timing warning for 72 fps output")
    }
}
