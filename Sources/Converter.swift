// Converts any video into the format macOS aerial wallpapers use, so the system wallpaper player accepts it:
// HEVC Main 10, 3840x2160, 240 fps, five temporal levels, repeated to fill about five minutes.
//
// What the system player (WallpaperExtensionKit) does, read from its logs on macOS 27.3:
//   - it shows only the frames of temporal level <= 1 and steps up through levels 2, 3, 4 while it slows to a stop
//     on unlock ("RAMP-DOWN switch from level 1 to level 2 ..."). A file with no temporal levels fails there with
//     VideoSampleReadingErrors code 4 (noTemporalInfo), and the player stays frozen or black afterwards.
//   - at the end of the file it restarts with a visible hiccup, so a short clip is repeated to five minutes.
import AVFoundation
import VideoToolbox
import AppKit

enum Fit: String, CaseIterable, Identifiable {
    case fill, fit, stretch
    var id: String { rawValue }
    var title: String { switch self { case .fill: "Fill"; case .fit: "Fit"; case .stretch: "Stretch" } }
    var videoGravity: AVLayerVideoGravity { switch self { case .fill: .resizeAspectFill; case .fit: .resizeAspect; case .stretch: .resize } }
    var contentsGravity: CALayerContentsGravity { switch self { case .fill: .resizeAspectFill; case .fit: .resizeAspect; case .stretch: .resize } }
}

struct WallError: LocalizedError {
    let text: String
    init(_ text: String) { self.text = text }
    var errorDescription: String? { text }
}

struct ConvertResult {
    let clipSeconds: Double    // length of one pass of the clip inside the output
    let totalSeconds: Double
}

enum Converter {
    static let fps: Int32 = 240
    static let width = 3840, height = 2160

    /// The part of the 3840x2160 picture a screen of this shape shows: the system fills the screen and crops the rest.
    static func visibleRect(screenAspect a: Double) -> CGRect {
        let W = Double(width), H = Double(height)
        if a < W / H { let w = H * a; return CGRect(x: (W - w) / 2, y: 0, width: w, height: H) }
        let h = W / a
        return CGRect(x: 0, y: (H - h) / 2, width: W, height: h)
    }

    static func ffmpegPath() -> String? {
        ["/opt/homebrew/bin/ffmpeg", "/usr/local/bin/ffmpeg", "/usr/bin/ffmpeg"].first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    static func canRead(_ url: URL) async -> Bool {
        let asset = AVURLAsset(url: url)
        guard let tracks = try? await asset.loadTracks(withMediaType: .video), !tracks.isEmpty else { return false }
        return (try? await asset.load(.isPlayable)) ?? false
    }

    /// AVFoundation can't read some formats (WebM, MKV). ffmpeg, if installed, makes a high-quality HEVC copy.
    static func makeReadableCopy(of url: URL, to out: URL) async throws {
        guard let ffmpeg = ffmpegPath() else {
            throw WallError("macOS can't read this video format. Use an MP4 or MOV file, or install ffmpeg to convert it automatically.")
        }
        try? FileManager.default.removeItem(at: out)
        let p = Process()
        p.executableURL = URL(fileURLWithPath: ffmpeg)
        p.arguments = ["-hide_banner", "-loglevel", "error", "-y", "-i", url.path, "-an", "-c:v", "hevc_videotoolbox", "-profile:v", "main10",
                       "-pix_fmt", "p010le", "-tag:v", "hvc1", "-b:v", "45M", "-color_primaries", "bt709", "-color_trc", "bt709", "-colorspace", "bt709", out.path]
        let err = Pipe(); p.standardError = err; p.standardOutput = FileHandle.nullDevice
        try p.run()
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in p.terminationHandler = { _ in c.resume() } }
        if p.terminationStatus != 0 {
            let msg = String(data: err.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            throw WallError("Couldn't convert this video (ffmpeg): \(msg.suffix(200))")
        }
    }

    static func convert(input: URL, output: URL, fit: Fit, screenAspect: Double, maxBytes: Double, targetSeconds: Double = 300,
                        isCancelled: @escaping () -> Bool = { false }, progress: @escaping (Double) -> Void) async throws -> ConvertResult {
        let FPS = fps, W = width, H = height
        let asset = AVURLAsset(url: input)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw WallError("This file has no video in it.") }
        let assetDuration = try await asset.load(.duration)
        let duration = assetDuration.seconds
        guard duration.isFinite, duration > 0.3 else { throw WallError("This video is too short.") }
        let seconds = min(duration, targetSeconds)
        let loops = max(1, Int(targetSeconds / seconds))
        let bitrate = min(20_000_000, Int(maxBytes * 8 / (seconds * Double(loops)) * 0.90))   // the encoder overshoots its target a little

        // Scale and place the video inside the part of the picture the screen shows.
        let comp = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        let natural = comp.renderSize
        comp.renderSize = CGSize(width: W, height: H)
        let vis = visibleRect(screenAspect: screenAspect)
        var sx = vis.width / natural.width, sy = vis.height / natural.height
        switch fit {
        case .fill: sx = max(sx, sy); sy = sx
        case .fit: sx = min(sx, sy); sy = sx
        case .stretch: break
        }
        let pref = try await track.load(.preferredTransform)
        let t = pref.concatenating(CGAffineTransform(scaleX: sx, y: sy))
            .concatenating(CGAffineTransform(translationX: vis.midX - natural.width * sx / 2, y: vis.midY - natural.height * sy / 2))
        let inst = AVMutableVideoCompositionInstruction()
        inst.timeRange = CMTimeRange(start: .zero, duration: assetDuration)
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        layer.setTransform(t, at: .zero)
        inst.layerInstructions = [layer]
        comp.instructions = [inst]

        let reader = try AVAssetReader(asset: asset)
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange])
        out.videoComposition = comp
        reader.add(out)

        try? FileManager.default.removeItem(at: output)
        let writer = try AVAssetWriter(outputURL: output, fileType: .mov)
        // The hardware HEVC encoder is driven directly, because AVAssetWriter refuses the temporal-layer options.
        var sessionOut: VTCompressionSession?
        let spec: [CFString: Any] = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true]
        var st = VTCompressionSessionCreate(allocator: nil, width: Int32(W), height: Int32(H), codecType: kCMVideoCodecType_HEVC,
                                            encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                            outputCallback: nil, refcon: nil, compressionSessionOut: &sessionOut)
        guard st == 0, let session = sessionOut else { throw WallError("Couldn't start the video encoder (\(st)).") }
        defer { VTCompressionSessionInvalidate(session) }
        func set(_ k: CFString, _ v: Any) { VTSessionSetProperty(session, key: k, value: v as CFTypeRef) }
        set(kVTCompressionPropertyKey_RealTime, false)
        // Measured on an M-series MacBook Air: 1.8 times faster, with the same picture quality (SSIM 0.9903 against 0.9904).
        set(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, true)
        set(kVTCompressionPropertyKey_ProfileLevel, kVTProfileLevel_HEVC_Main10_AutoLevel)
        set(kVTCompressionPropertyKey_AllowFrameReordering, false)
        set(kVTCompressionPropertyKey_ExpectedFrameRate, FPS)
        set(kVTCompressionPropertyKey_MaxKeyFrameInterval, Int(FPS))            // one keyframe a second
        set(kVTCompressionPropertyKey_AverageBitRate, bitrate)
        set("NumberOfTemporalLayers" as CFString, 4)                               // the encoder's maximum: 30/60/120/240 fps
        set("BaseLayerFrameRate" as CFString, Double(FPS) / 8)
        set(kVTCompressionPropertyKey_ColorPrimaries, kCVImageBufferColorPrimaries_ITU_R_709_2)
        set(kVTCompressionPropertyKey_TransferFunction, kCVImageBufferTransferFunction_ITU_R_709_2)
        set(kVTCompressionPropertyKey_YCbCrMatrix, kCVImageBufferYCbCrMatrix_ITU_R_709_2)
        VTCompressionSessionPrepareToEncodeFrames(session)

        guard reader.startReading() else { throw WallError("Couldn't read this video: \(reader.error?.localizedDescription ?? "unknown error")") }
        var input: AVAssetWriterInput? = nil
        let lock = NSLock()
        var written: Int64 = 0, failed: String? = nil, sinceKey = 0
        var clip: [CMSampleBuffer] = []
        func setAttachment(_ d: CFMutableDictionary, _ k: CFString, _ v: AnyObject) {
            CFDictionarySetValue(d, Unmanaged.passUnretained(k).toOpaque(), Unmanaged.passUnretained(v).toOpaque())
        }
        func handle(_ sb: CMSampleBuffer) {
            lock.lock(); defer { lock.unlock() }
            if failed != nil { return }
            if input == nil {
                let i = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: CMSampleBufferGetFormatDescription(sb))
                i.expectsMediaDataInRealTime = false
                i.mediaTimeScale = CMTimeScale(FPS) * 1000
                writer.add(i)
                guard writer.startWriting() else { failed = writer.error?.localizedDescription ?? "writer"; return }
                writer.startSession(atSourceTime: .zero)
                input = i
            }
            // The encoder gives 4 levels in a pattern of 8 frames: e0 at 0 (30 fps), e1 at 4, e2 at 2 and 6, e3 at the odd
            // frames. Apple's files have 5 levels and the player shows levels 0 and 1, so the labels are remapped:
            //   keyframes -> 0;  the 60 fps frames (e0 + e1) -> 1;  e2 -> 2;  e3 -> 3 and 4 alternately.
            // Every label set stays decodable: a frame only ever depends on frames with the same or a lower label.
            if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
                let dict = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
                let a = dict as NSDictionary
                let info = NSMutableDictionary(dictionary: (a[kCMSampleAttachmentKey_HEVCTemporalLevelInfo] as? NSDictionary) ?? [:])
                let e = (info[kCMHEVCTemporalLevelInfoKey_TemporalLevel] as? Int) ?? 0
                let isSync = a[kCMSampleAttachmentKey_NotSync] == nil
                let i = Int(written % 8)
                if isSync { sinceKey = 0 } else { sinceKey += 1 }
                let lvl: Int, tsa: Bool
                if isSync { lvl = 0; tsa = false } else {
                    switch e {
                    case 0: lvl = 1; tsa = sinceKey == 8       // depends only on the keyframe
                    case 1: lvl = 1; tsa = sinceKey == 4
                    case 2: lvl = 2; tsa = true
                    default: lvl = (i % 4 == 1) ? 3 : 4; tsa = true
                    }
                }
                info[kCMHEVCTemporalLevelInfoKey_TemporalLevel] = lvl
                if let fd = CMSampleBufferGetFormatDescription(sb),
                   let atoms = CMFormatDescriptionGetExtension(fd, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? NSDictionary,
                   let hvcC = atoms["hvcC"] as? Data, hvcC.count > 12 {
                    info[kCMHEVCTemporalLevelInfoKey_ProfileSpace] = Int(hvcC[1] >> 6)
                    info[kCMHEVCTemporalLevelInfoKey_TierFlag] = Int((hvcC[1] >> 5) & 1)
                    info[kCMHEVCTemporalLevelInfoKey_ProfileIndex] = Int(hvcC[1] & 31)
                    info[kCMHEVCTemporalLevelInfoKey_ProfileCompatibilityFlags] = hvcC.subdata(in: 2..<6)
                    info[kCMHEVCTemporalLevelInfoKey_ConstraintIndicatorFlags] = hvcC.subdata(in: 6..<12)
                    info[kCMHEVCTemporalLevelInfoKey_LevelIndex] = Int(hvcC[12])
                }
                setAttachment(dict, kCMSampleAttachmentKey_HEVCTemporalLevelInfo, info)
                setAttachment(dict, kCMSampleAttachmentKey_HEVCTemporalSubLayerAccess, tsa ? kCFBooleanTrue : kCFBooleanFalse)
            }
            while !(input!.isReadyForMoreMediaData) { usleep(1000) }
            if !input!.append(sb) { failed = writer.error?.localizedDescription ?? "append"; return }
            if loops > 1 { clip.append(sb) }
            written += 1
        }

        // Each output frame n (at 1/240 s) shows the newest source frame whose time is <= n/240.
        var current: CVPixelBuffer? = nil, next: (CVPixelBuffer, Double)? = nil, n: Int64 = 0
        func pull() {
            if let sb = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) { next = (pb, CMSampleBufferGetPresentationTimeStamp(sb).seconds) } else { next = nil }
        }
        pull()
        let total = Int64(seconds * Double(FPS))
        while n < total {
            if lock.withLock({ failed }) != nil { break }
            if isCancelled() { writer.cancelWriting(); try? FileManager.default.removeItem(at: output); throw CancellationError() }
            let tOut = Double(n) / Double(FPS)
            while let nx = next, nx.1 <= tOut + 1e-6 { current = nx.0; pull() }
            if current == nil, let nx = next { current = nx.0 }
            guard let pb = current else { break }
            st = VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: CMTime(value: n, timescale: FPS), duration: CMTime(value: 1, timescale: FPS),
                                                 frameProperties: nil, infoFlagsOut: nil) { status, _, sb in
                if status == 0, let sb { handle(sb) } else if status != 0 { lock.withLock { failed = "encoder error \(status)" } }
            }
            if st != 0 { lock.withLock { failed = "encoder error \(st)" } }
            n += 1
            if n % 60 == 0 { progress(Double(n) / Double(total) * 0.96) }
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        if let failed { writer.cancelWriting(); throw WallError("Converting failed: \(failed)") }
        guard let input, written > 0 else { throw WallError("Converting failed: no frames were produced.") }

        // Repeat the encoded clip. Each pass starts on a keyframe, so the copies need no re-encoding.
        var totalOut = written
        if loops > 1 {
            for k in 1..<loops {
                for (idx, s) in clip.enumerated() {
                    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: FPS), presentationTimeStamp: CMTime(value: Int64(k) * written + Int64(idx), timescale: FPS), decodeTimeStamp: .invalid)
                    var copy: CMSampleBuffer?
                    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
                    while !input.isReadyForMoreMediaData { usleep(1000) }
                    guard let copy, input.append(copy) else { writer.cancelWriting(); throw WallError("Converting failed while repeating the clip.") }
                    totalOut += 1
                }
                progress(0.96 + 0.04 * Double(k) / Double(loops))
            }
        }
        clip.removeAll()
        input.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: totalOut, timescale: FPS))
        await writer.finishWriting()
        guard writer.status == .completed else { throw WallError("Converting failed: \(writer.error?.localizedDescription ?? "unknown error")") }
        progress(1)
        return ConvertResult(clipSeconds: Double(written) / Double(FPS), totalSeconds: Double(totalOut) / Double(FPS))
    }
}
