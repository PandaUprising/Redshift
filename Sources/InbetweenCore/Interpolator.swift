import AVFoundation
import CoreMedia
import VideoToolbox

// MARK: - Options

public enum OutputCodec: String, CaseIterable {
    case hevc = "HEVC"
    case h264 = "H.264"
    case proRes422 = "ProRes 422"

    public var avCodec: AVVideoCodecType {
        switch self {
        case .hevc: return AVVideoCodecType.hevc
        case .h264: return AVVideoCodecType.h264
        case .proRes422: return AVVideoCodecType.proRes422
        }
    }
    public var acceptsQuality: Bool { self != .proRes422 }
    /// Default file extension for an output written with this codec.
    public var fileExtension: String { self == .h264 ? "mp4" : "mov" }
}

public struct InterpolationOptions {
    public var multiplier: Int = 2
    public var prioritizeQuality: Bool = true
    public var codec: OutputCodec = .hevc
    public var quality: Double = 0.85          // 0.4 ... 1.0, ignored for ProRes
    public var overwrite: Bool = false
    /// Super Resolution scale factor. 1 turns upscaling off.
    public var upscaleFactor: Int = 1

    public init(multiplier: Int = 2, prioritizeQuality: Bool = true,
                codec: OutputCodec = .hevc, quality: Double = 0.85,
                overwrite: Bool = false, upscaleFactor: Int = 1) {
        // The multiplier is checked by SourceProbe.validate; quality is clamped
        // here so an out-of-range AVQualityKey can never reach the writer.
        self.multiplier = multiplier
        self.prioritizeQuality = prioritizeQuality
        self.codec = codec
        self.quality = min(max(quality, Self.qualityRange.lowerBound), Self.qualityRange.upperBound)
        self.overwrite = overwrite
        self.upscaleFactor = upscaleFactor
    }

    /// The advertised presets; any integer in this range is accepted, so a
    /// custom factor such as 3× or 6× still works.
    public static let presetMultipliers = [2, 4, 8]
    public static let multiplierRange = 2...8
    public static let qualityRange = 0.4...1.0

    public var isPreset: Bool { Self.presetMultipliers.contains(multiplier) }
}

// MARK: - Report

public struct InterpolationReport {
    public init() {}
    public var sourceFrames: Int = 0
    public var outputFrames: Int = 0
    public var generatedFrames: Int = 0
    public var expectedFrames: Int = 0
    public var droppedFrames: Int = 0
    public var audioSamples: Int = 0
    public var outputSizeBytes: Int = 0
    public var outputWidth: Int = 0
    public var outputHeight: Int = 0
    public var durationSeconds: Double = 0
    public var elapsedSeconds: Double = 0
    public var warnings: [String] = []

    public var isClean: Bool { droppedFrames == 0 }
    public var headline: String {
        "\(sourceFrames) → \(outputFrames) frames" + (isClean ? "" : " · \(droppedFrames) dropped")
    }
}

// MARK: - Errors

public enum InterpolationError: LocalizedError {
    case unsupported
    case noVideoTrack
    case badConfiguration(String)
    case invalidInput(String)
    case writerFailed(String)
    case appendFailed(String)
    case cancelled
    case unsupportedUpscale
    case upscaleModelMissing

    public var message: String { errorDescription ?? "unknown error" }

    public var errorDescription: String? {
        switch self {
        case .unsupported: return "Frame-rate conversion isn't supported on this Mac."
        case .noVideoTrack: return "That file has no video track."
        case .badConfiguration(let m): return "Couldn't configure the processor: \(m)"
        case .invalidInput(let m): return "Can't process this file: \(m)"
        case .writerFailed(let m): return "Export failed: \(m)"
        case .appendFailed(let m): return "A frame was rejected by the writer: \(m)"
        case .cancelled: return "Interpolation cancelled."
        case .unsupportedUpscale: return "Super Resolution upscaling isn't supported on this Mac."
        case .upscaleModelMissing: return "The Super Resolution model isn't downloaded. Download it in the app first."
        }
    }
}

// MARK: - Engine

public final class Interpolator {
    public init() {}

    /// AVAssetWriter quantises presentation timestamps onto this grid; see
    /// SourceProbe.writerGrid. Emitting on the same grid avoids the writer
    /// re-rounding our timestamps independently.
    private let grid: CMTimeScale = 600

    public func run(input: URL,
                    output: URL,
                    options: InterpolationOptions,
                    analysis knownAnalysis: SourceAnalysis? = nil,
                    progress: @escaping (Double) -> Void) async throws -> InterpolationReport {
        let started = Date()

        let doUpscale = options.upscaleFactor > 1
        let mult = options.multiplier >= 2 ? options.multiplier : 1
        let doFRC = mult >= 2

        if doFRC {
            guard VTFrameRateConversionConfiguration.isSupported else { throw InterpolationError.unsupported }
        }
        if !doFRC && !doUpscale {
            throw InterpolationError.invalidInput("Nothing to do: turn on interpolation or upscaling.")
        }

        // MARK: Source
        let asset = AVURLAsset(url: input)
        guard let vTrack = try await asset.loadTracks(withMediaType: .video).first else {
            throw InterpolationError.noVideoTrack
        }
        let aTrack = try await asset.loadTracks(withMediaType: .audio).first
        let size = try await vTrack.load(.naturalSize)
        let transform = try await vTrack.load(.preferredTransform)
        let duration = try await asset.load(.duration)
        let startTime = try await vTrack.load(.timeRange).start.seconds
        // Clips can start at a non-zero time. Shift the video timeline back to
        // zero so the writer session (which starts at zero) has no gap at the front.
        let offset = startTime.isFinite ? startTime : 0
        let width = Int(size.width.rounded()), height = Int(size.height.rounded())
        let scale = doUpscale ? options.upscaleFactor : 1
        let outputWidth = width * scale
        let outputHeight = height * scale

        // MARK: Validate before doing any work
        let analysis: SourceAnalysis
        if let knownAnalysis {
            analysis = knownAnalysis
        } else {
            analysis = try await SourceProbe.analyse(input)
        }
        let issues = SourceProbe.validate(analysis, multiplier: options.multiplier,
                                          codec: options.codec, upscaleFactor: options.upscaleFactor)
        let blockers = issues.filter { $0.severity == .blocker }.map { $0.message }
        if !blockers.isEmpty { throw InterpolationError.invalidInput(blockers.joined(separator: "\n")) }

        var report = InterpolationReport()
        report.durationSeconds = duration.seconds
        report.outputWidth = outputWidth
        report.outputHeight = outputHeight
        report.warnings = issues.filter { $0.severity == .warning }.map { $0.message }

        var pixelFormat: OSType = kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange

        // MARK: Super Resolution (optional, macOS 26+)
        var upscaleFrame: ((CVPixelBuffer, CMTime) async throws -> CVPixelBuffer)?
        var srProcessor: VTFrameProcessor?
        #if compiler(>=6.2)
        if doUpscale {
            guard #available(macOS 26.0, *) else { throw InterpolationError.unsupportedUpscale }
            guard let srConfig = VTSuperResolutionScalerConfiguration(
                frameWidth: width,
                frameHeight: height,
                scaleFactor: options.upscaleFactor,
                inputType: .video,
                usePrecomputedFlow: false,
                qualityPrioritization: .normal,
                revision: VTSuperResolutionScalerConfiguration.defaultRevision
            ) else {
                throw InterpolationError.badConfiguration("\(width)×\(height) can't be upscaled by \(options.upscaleFactor)×.")
            }
            guard srConfig.configurationModelStatus == .ready else {
                throw InterpolationError.upscaleModelMissing
            }
            let srFmtValue = srConfig.sourcePixelBufferAttributes[kCVPixelBufferPixelFormatTypeKey as String]
            pixelFormat = (srFmtValue as? [OSType])?.first ??
                          (srFmtValue as? OSType) ??
                          pixelFormat
            var srPoolOut: CVPixelBufferPool?
            let srStatus = CVPixelBufferPoolCreate(nil, nil, srConfig.destinationPixelBufferAttributes as CFDictionary, &srPoolOut)
            guard srStatus == kCVReturnSuccess, let srPool = srPoolOut else {
                throw InterpolationError.badConfiguration("Could not create an upscale pixel buffer pool.")
            }
            let processorSR = VTFrameProcessor()
            try processorSR.startSession(configuration: srConfig)
            srProcessor = processorSR
            var prevSrc: VTFrameProcessorFrame?
            var prevOut: VTFrameProcessorFrame?
            upscaleFrame = { buffer, time in
                guard let srcFrame = VTFrameProcessorFrame(buffer: buffer, presentationTimeStamp: time) else {
                    throw InterpolationError.badConfiguration("Could not describe a source frame for upscaling.")
                }
                var pb: CVPixelBuffer?
                let status = CVPixelBufferPoolCreatePixelBuffer(nil, srPool, &pb)
                guard status == kCVReturnSuccess, let outPB = pb,
                      let dstFrame = VTFrameProcessorFrame(buffer: outPB, presentationTimeStamp: time),
                      let params = VTSuperResolutionScalerParameters(
                        sourceFrame: srcFrame,
                        previousFrame: prevSrc,
                        previousOutputFrame: prevOut,
                        opticalFlow: nil,
                        submissionMode: prevSrc == nil ? .random : .sequential,
                        destinationFrame: dstFrame
                      ) else {
                    throw InterpolationError.badConfiguration("Could not build upscale parameters.")
                }
                try await processorSR.process(parameters: params)
                prevSrc = srcFrame
                prevOut = dstFrame
                return outPB
            }
        }
        #else
        if doUpscale { throw InterpolationError.unsupportedUpscale }
        #endif
        defer { srProcessor?.endSession() }

        // MARK: Frame Rate Conversion (optional)
        var frcProcessor: VTFrameProcessor?
        var frcPool: CVPixelBufferPool?
        if doFRC {
            guard let config = VTFrameRateConversionConfiguration(
                frameWidth: outputWidth,
                frameHeight: outputHeight,
                usePrecomputedFlow: false,
                qualityPrioritization: options.prioritizeQuality ? .quality : .normal,
                revision: VTFrameRateConversionConfiguration.defaultRevision
            ) else {
                throw InterpolationError.badConfiguration("\(outputWidth)×\(outputHeight) is outside the supported frame size range.")
            }
            let processor = VTFrameProcessor()
            try processor.startSession(configuration: config)
            frcProcessor = processor
            if !doUpscale {
                let attrs = config.sourcePixelBufferAttributes
                let fmtValue = attrs[kCVPixelBufferPixelFormatTypeKey as String]
                pixelFormat = (fmtValue as? [OSType])?.first ??
                              (fmtValue as? OSType) ??
                              pixelFormat
            }
            var poolOut: CVPixelBufferPool?
            let poolStatus = CVPixelBufferPoolCreate(nil, nil, config.destinationPixelBufferAttributes as CFDictionary, &poolOut)
            guard poolStatus == kCVReturnSuccess, let pool = poolOut else {
                throw InterpolationError.badConfiguration("Could not create a destination pixel buffer pool.")
            }
            frcPool = pool
        }
        defer { frcProcessor?.endSession() }

        // MARK: Output location
        if FileManager.default.fileExists(atPath: output.path) {
            if options.overwrite {
                try FileManager.default.removeItem(at: output)
            } else {
                throw InterpolationError.invalidInput("Output \(output.lastPathComponent) already exists. Delete it or choose another name.")
            }
        }
        let fileType: AVFileType = output.pathExtension.lowercased() == "mp4" ? .mp4 : .mov

        var activeWriter: AVAssetWriter?
        do {
            // MARK: Reader
            let reader = try AVAssetReader(asset: asset)
            let vOut = AVAssetReaderTrackOutput(track: vTrack,
                                               outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: pixelFormat])
            reader.add(vOut)

            var aOut: AVAssetReaderTrackOutput?
            if let aTrack {
                let o = AVAssetReaderTrackOutput(track: aTrack, outputSettings: nil) // pass-through
                reader.add(o)
                aOut = o
            }

            // MARK: Writer
            let writer = try AVAssetWriter(outputURL: output, fileType: fileType)
            activeWriter = writer

            var videoSettings: [String: Any] = [
                AVVideoCodecKey: options.codec.avCodec,
                AVVideoWidthKey: outputWidth,
                AVVideoHeightKey: outputHeight
            ]
            if options.codec.acceptsQuality {
                videoSettings[AVVideoCompressionPropertiesKey] = [AVVideoQualityKey: options.quality]
            }

            let vIn = AVAssetWriterInput(mediaType: .video, outputSettings: videoSettings)
            vIn.transform = transform
            vIn.expectsMediaDataInRealTime = false
            let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: vIn, sourcePixelBufferAttributes: nil)
            writer.add(vIn)

            var aIn: AVAssetWriterInput?
            if let aTrack {
                let fd = try await aTrack.load(.formatDescriptions).first
                let i = AVAssetWriterInput(mediaType: .audio, outputSettings: nil, sourceFormatHint: fd)
                i.expectsMediaDataInRealTime = false
                writer.add(i)
                aIn = i
            }

            guard reader.startReading() else { throw InterpolationError.writerFailed(reader.error?.localizedDescription ?? "reader") }
            guard writer.startWriting() else { throw InterpolationError.writerFailed(writer.error?.localizedDescription ?? "writer") }
            writer.startSession(atSourceTime: .zero)

            var lastTick: Int64 = -1

            /// Pure grid conversion - no side effects. Used for the frames handed to
            /// VideoToolbox, which only needs an accurate time, not an ordered one.
            func gridTime(_ seconds: Double) -> CMTime {
                CMTimeMake(value: Int64((seconds * Double(grid)).rounded(.toNearestOrAwayFromZero)), timescale: grid)
            }

            /// Writer timestamps: rounded to the grid *and* forced strictly increasing.
            /// Only the frames we actually append advance the cursor.
            func stamp(_ seconds: Double) -> CMTime {
                var tick = Int64((seconds * Double(grid)).rounded(.toNearestOrAwayFromZero))
                if tick < 0 { tick = 0 }
                if tick <= lastTick { tick = lastTick + 1 }
                lastTick = tick
                return CMTimeMake(value: tick, timescale: grid)
            }

            /// Appends a video frame. While the writer's video queue is full, audio
            /// keeps flowing so the writer can interleave and drain. Without that a
            /// full video queue would block forever waiting for audio that never comes.
            func append(_ buffer: CVPixelBuffer, at seconds: Double) throws {
                var waited = 0.0
                while !vIn.isReadyForMoreMediaData {
                    if Task.isCancelled { throw InterpolationError.cancelled }
                    try pumpAudio()
                    Thread.sleep(forTimeInterval: 0.005)
                    waited += 0.005
                    if waited > 30 {
                        throw InterpolationError.writerFailed("the writer stopped accepting frames after 30 s")
                    }
                }
                if !adaptor.append(buffer, withPresentationTime: stamp(seconds)) {
                    throw InterpolationError.appendFailed("the writer rejected a frame at \(seconds)s")
                }
                report.outputFrames += 1
            }

            // MARK: Video + audio
            let phases: [Double] = doFRC ? (1..<mult).map { Double($0) / Double(mult) } : []
            var previous: (buffer: CVPixelBuffer, seconds: Double)?
            var sourceFrames = 0
            let expectedSource = max(1, analysis.estimatedFrames)

            // Read audio and video together. Audio is pumped whenever its input is
            // ready, including while video waits for space in the writer, so the
            // writer can always interleave and drain both tracks.
            var pendingVideo: CMSampleBuffer? = vOut.copyNextSampleBuffer()
            var audioFinished = (aOut == nil || aIn == nil)
            var audioBroken = (aOut == nil || aIn == nil)

            func pumpAudio() throws {
                guard let aOut, let aIn, !audioFinished, !audioBroken else { return }
                while aIn.isReadyForMoreMediaData {
                    guard let sb = aOut.copyNextSampleBuffer() else {
                        audioFinished = true
                        return
                    }
                    if aIn.append(sb) {
                        report.audioSamples += 1
                    } else {
                        report.warnings.append("Audio track could not be written; it was skipped.")
                        audioBroken = true
                        return
                    }
                }
            }

            while pendingVideo != nil || !audioFinished {
                if Task.isCancelled { throw InterpolationError.cancelled }
                try pumpAudio()

                guard let sb = pendingVideo else {
                    if audioFinished || audioBroken { break }
                    Thread.sleep(forTimeInterval: 0.005)
                    continue
                }
                pendingVideo = nil
                guard let current = CMSampleBufferGetImageBuffer(sb) else {
                    pendingVideo = vOut.copyNextSampleBuffer()
                    continue
                }
                let seconds = max(0, CMSampleBufferGetPresentationTimeStamp(sb).seconds - offset)
                sourceFrames += 1

                // Stage 1: super resolution turns the source frame into a bigger one.
                var frameBuffer = current
                if let upscaleFrame {
                    frameBuffer = try await upscaleFrame(frameBuffer, gridTime(seconds))
                }

                // Stage 2: frame-rate conversion (or just emit the frame).
                if let prev = previous, doFRC, let oc = frcProcessor, let opool = frcPool {
                    try append(prev.buffer, at: prev.seconds)

                    let delta = max(0, seconds - prev.seconds)
                    var destFrames: [VTFrameProcessorFrame] = []
                    for phase in phases {
                        var pb: CVPixelBuffer?
                        let status = CVPixelBufferPoolCreatePixelBuffer(nil, opool, &pb)
                        guard status == kCVReturnSuccess, let pb,
                              let f = VTFrameProcessorFrame(buffer: pb,
                                                            presentationTimeStamp: gridTime(prev.seconds + delta * phase)) else {
                            throw InterpolationError.badConfiguration("Could not allocate an interpolated frame.")
                        }
                        destFrames.append(f)
                    }

                    guard let srcFrame = VTFrameProcessorFrame(buffer: prev.buffer, presentationTimeStamp: gridTime(prev.seconds)),
                          let nextFrame = VTFrameProcessorFrame(buffer: frameBuffer, presentationTimeStamp: gridTime(seconds)) else {
                        throw InterpolationError.badConfiguration("Could not describe a source frame.")
                    }

                    guard let params = VTFrameRateConversionParameters(
                        sourceFrame: srcFrame,
                        nextFrame: nextFrame,
                        opticalFlow: nil,
                        interpolationPhase: phases.map { Float($0) },
                        submissionMode: .sequential,
                        destinationFrames: destFrames
                    ) else {
                        throw InterpolationError.badConfiguration("Could not build conversion parameters.")
                    }

                    try await oc.process(parameters: params)

                    for (i, f) in destFrames.enumerated() {
                        try append(f.buffer, at: prev.seconds + delta * phases[i])
                    }
                } else if let prev = previous {
                    try append(prev.buffer, at: prev.seconds)
                }

                previous = (frameBuffer, seconds)
                progress(min(1, Double(sourceFrames) / Double(expectedSource)))
                pendingVideo = vOut.copyNextSampleBuffer()
            }

            if let last = previous { try append(last.buffer, at: last.seconds) }
            vIn.markAsFinished()

            // Drain any audio left after the last video frame. Video is marked
            // finished first so the writer no longer waits for it.
            var audioWait = 0.0
            while !audioFinished && !audioBroken {
                if Task.isCancelled { throw InterpolationError.cancelled }
                try pumpAudio()
                if audioFinished || audioBroken { break }
                Thread.sleep(forTimeInterval: 0.005)
                audioWait += 0.005
                if audioWait > 30 {
                    throw InterpolationError.writerFailed("the writer stopped accepting audio after 30 s")
                }
            }
            aIn?.markAsFinished()
            report.sourceFrames = sourceFrames
            report.expectedFrames = sourceFrames + (mult - 1) * max(0, sourceFrames - 1)
            report.generatedFrames = report.outputFrames - sourceFrames
            report.droppedFrames = max(0, report.expectedFrames - report.outputFrames)

            await writer.finishWriting()
            if writer.status != .completed {
                throw InterpolationError.writerFailed(writer.error?.localizedDescription ?? "unknown")
            }
        } catch {
            // Cancelled or failed: stop the writer and remove the partial file.
            activeWriter?.cancelWriting()
            try? FileManager.default.removeItem(at: output)
            throw error
        }

        report.elapsedSeconds = Date().timeIntervalSince(started)
        report.outputSizeBytes = (try? FileManager.default.attributesOfItem(atPath: output.path)[.size] as? Int) ?? 0
        progress(1)
        return report
    }
}
