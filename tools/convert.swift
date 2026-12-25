// Converts any video into the format macOS aerial wallpapers use, so the system wallpaper player accepts it:
// HEVC Main 10, 3840x2160, 240 fps, with five temporal levels, repeated to fill about five minutes.
//
// What the player (WallpaperExtensionKit) does, from its logs on macOS 27.3:
//   - it plays only the frames of temporal level <= 1, and steps up through levels 2, 3, 4 while it slows to a stop
//     on unlock ("RAMP-DOWN switch from level 1 to level 2 ..."). A file with no temporal levels fails there with
//     VideoSampleReadingErrors code 4 (noTemporalInfo) and the player stays dead.
//   - at the end of the file it restarts with a visible hiccup, so a short clip is repeated to five minutes.
//
// usage: convert <in> <out.mov> [playFps 60|30] [maxBytes] [targetSeconds] [clipSeconds]
import AVFoundation
import VideoToolbox

let args = CommandLine.arguments
guard args.count >= 3 else { print("usage: convert <in> <out.mov> [playFps 60|30] [maxBytes] [targetSeconds] [clipSeconds]"); exit(2) }
let inURL = URL(fileURLWithPath: args[1]), outURL = URL(fileURLWithPath: args[2])
let playFps = args.count > 3 ? Int(args[3]) ?? 60 : 60          // frames per second the player shows (levels 0 and 1)
let maxBytes = args.count > 4 ? Double(args[4]) ?? 600e6 : 600e6  // keep the file no larger than Apple's
let targetSeconds = args.count > 5 ? Double(args[5]) ?? 300 : 300
let maxSeconds = args.count > 6 ? Double(args[6]) ?? 0 : 0
let FPS: Int32 = 240
let env = ProcessInfo.processInfo.environment
let W = Int(env["WX_W"] ?? "") ?? 3840, H = Int(env["WX_H"] ?? "") ?? 2160

let sem = DispatchSemaphore(value: 0)
Task {
    do {
        let asset = AVURLAsset(url: inURL)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { fatalError("no video track") }
        let duration = try await asset.load(.duration).seconds
        let seconds = min(maxSeconds > 0 ? min(maxSeconds, duration) : duration, targetSeconds)
        let loops = max(1, Int(targetSeconds / seconds))
        let bitrate = min(20_000_000, Int(maxBytes * 8 / (seconds * Double(loops)) * 0.97))
        print("clip \(String(format: "%.2f", seconds)) s x \(loops) loops, \(bitrate / 1000) kbit/s, player shows \(playFps) fps")
        let reader = try AVAssetReader(asset: asset)
        let fmt = kCVPixelFormatType_420YpCbCr10BiPlanarVideoRange
        // a video composition scales and letterboxes/crops to 3840x2160 and applies the track's rotation
        let comp = try await AVMutableVideoComposition.videoComposition(withPropertiesOf: asset)
        let natural = comp.renderSize
        comp.renderSize = CGSize(width: W, height: H)
        let scale = max(CGFloat(W) / natural.width, CGFloat(H) / natural.height)   // fill, crop the overflow
        let inst = AVMutableVideoCompositionInstruction()
        inst.timeRange = CMTimeRange(start: .zero, duration: try await asset.load(.duration))
        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: track)
        let pref = try await track.load(.preferredTransform)
        let t = pref.concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: (CGFloat(W) - natural.width * scale) / 2, y: (CGFloat(H) - natural.height * scale) / 2))
        layer.setTransform(t, at: .zero)
        inst.layerInstructions = [layer]
        comp.instructions = [inst]
        let out = AVAssetReaderVideoCompositionOutput(videoTracks: [track], videoSettings: [kCVPixelBufferPixelFormatTypeKey as String: fmt])
        out.videoComposition = comp
        reader.add(out)

        try? FileManager.default.removeItem(at: outURL)
        let writer = try AVAssetWriter(outputURL: outURL, fileType: .mov)
        // The hardware HEVC encoder is driven directly, because AVAssetWriter refuses the temporal-layer options.
        var session: VTCompressionSession?
        let spec: [CFString: Any] = [kVTVideoEncoderSpecification_EnableHardwareAcceleratedVideoEncoder: true]
        var st = VTCompressionSessionCreate(allocator: nil, width: Int32(W), height: Int32(H), codecType: kCMVideoCodecType_HEVC,
                                            encoderSpecification: spec as CFDictionary, imageBufferAttributes: nil, compressedDataAllocator: nil,
                                            outputCallback: nil, refcon: nil, compressionSessionOut: &session)
        guard st == 0, let session else { fatalError("encoder create \(st)") }
        func set(_ k: CFString, _ v: Any) { let r = VTSessionSetProperty(session, key: k, value: v as CFTypeRef); if r != 0 { print("  property \(k) -> \(r)") } }
        set(kVTCompressionPropertyKey_RealTime, false)
        if env["WX_SPEED"] == "1" { set(kVTCompressionPropertyKey_PrioritizeEncodingSpeedOverQuality, true) }
        if env["WX_POWER"] == "1" { set(kVTCompressionPropertyKey_MaximizePowerEfficiency, false) }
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

        guard reader.startReading() else { fatalError("reader: \(String(describing: reader.error))") }
        var input: AVAssetWriterInput? = nil
        let lock = NSLock(); var written: Int64 = 0, levels: [Int: Int] = [:], failed: String? = nil, oddKeys = 0, sinceKey = 0
        var clip: [CMSampleBuffer] = []
        func setAttachment(_ d: CFMutableDictionary, _ k: CFString, _ v: AnyObject) { CFDictionarySetValue(d, Unmanaged.passUnretained(k).toOpaque(), Unmanaged.passUnretained(v).toOpaque()) }
        func handle(_ sb: CMSampleBuffer) {
            lock.lock(); defer { lock.unlock() }
            if input == nil {
                let i = AVAssetWriterInput(mediaType: .video, outputSettings: nil, sourceFormatHint: CMSampleBufferGetFormatDescription(sb))
                i.expectsMediaDataInRealTime = false; i.mediaTimeScale = CMTimeScale(FPS) * 1000
                writer.add(i)
                guard writer.startWriting() else { failed = "writer: \(String(describing: writer.error))"; return }
                writer.startSession(atSourceTime: .zero); input = i
            }
            // The encoder gives 4 levels in a pattern of 8 frames: e0 at 0 (30 fps), e1 at 4, e2 at 2 and 6, e3 at the odd
            // frames. Apple's files have 5 levels and the player shows levels 0 and 1, so the labels are remapped:
            //   keyframes -> 0;  the frames to show (60 fps: e0+e1, or 30 fps: e0) -> 1;  the rest -> 2, 3, 4.
            // Every label set stays decodable: a frame only ever depends on frames with the same or a lower label.
            if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
                let dict = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
                let a = dict as NSDictionary
                let info = NSMutableDictionary(dictionary: (a[kCMSampleAttachmentKey_HEVCTemporalLevelInfo] as? NSDictionary) ?? [:])
                let e = (info[kCMHEVCTemporalLevelInfoKey_TemporalLevel] as? Int) ?? 0
                let isSync = a[kCMSampleAttachmentKey_NotSync] == nil
                let i = Int(written % 8)
                if isSync { if i != 0 { oddKeys += 1 }; sinceKey = 0 } else { sinceKey += 1 }
                var lvl: Int, tsa: Bool
                if isSync { lvl = 0; tsa = false }
                else if playFps >= 60 {
                    switch e {
                    case 0: lvl = 1; tsa = sinceKey == 8           // depends only on the keyframe
                    case 1: lvl = 1; tsa = sinceKey == 4
                    case 2: lvl = 2; tsa = true
                    default: lvl = (i % 4 == 1) ? 3 : 4; tsa = true
                    }
                } else {
                    lvl = e == 0 ? 1 : e + 1; tsa = e == 0 ? sinceKey == 8 : true
                }
                info[kCMHEVCTemporalLevelInfoKey_TemporalLevel] = lvl
                if let hvcC = ((CMFormatDescriptionGetExtension(CMSampleBufferGetFormatDescription(sb)!, extensionKey: kCMFormatDescriptionExtension_SampleDescriptionExtensionAtoms) as? NSDictionary)?["hvcC"] as? Data), hvcC.count > 12 {
                    info[kCMHEVCTemporalLevelInfoKey_ProfileSpace] = Int(hvcC[1] >> 6); info[kCMHEVCTemporalLevelInfoKey_TierFlag] = Int((hvcC[1] >> 5) & 1)
                    info[kCMHEVCTemporalLevelInfoKey_ProfileIndex] = Int(hvcC[1] & 31); info[kCMHEVCTemporalLevelInfoKey_ProfileCompatibilityFlags] = hvcC.subdata(in: 2..<6)
                    info[kCMHEVCTemporalLevelInfoKey_ConstraintIndicatorFlags] = hvcC.subdata(in: 6..<12); info[kCMHEVCTemporalLevelInfoKey_LevelIndex] = Int(hvcC[12])
                }
                setAttachment(dict, kCMSampleAttachmentKey_HEVCTemporalLevelInfo, info)
                setAttachment(dict, kCMSampleAttachmentKey_HEVCTemporalSubLayerAccess, tsa ? kCFBooleanTrue : kCFBooleanFalse)
                levels[lvl, default: 0] += 1
                if written < 10 { print("   sample \(written) encoder level \(e) -> \(lvl) tsa \(tsa) sync \(isSync) bytes \(CMSampleBufferGetTotalSampleSize(sb))") }
            }
            while !(input!.isReadyForMoreMediaData) { usleep(1000) }
            if !input!.append(sb) { failed = "append: \(String(describing: writer.error))" }
            if loops > 1 { clip.append(sb) }
            written += 1
        }

        // Each output frame n (at 1/FPS) shows the newest source frame whose time is <= n/FPS.
        var current: CVPixelBuffer? = nil, next: (CVPixelBuffer, Double)? = nil, n: Int64 = 0
        func pull() { if let sb = out.copyNextSampleBuffer(), let pb = CMSampleBufferGetImageBuffer(sb) { next = (pb, CMSampleBufferGetPresentationTimeStamp(sb).seconds) } else { next = nil } }
        pull()
        let total = Int64(seconds * Double(FPS)); let started = Date()
        while n < total, failed == nil {
            let tOut = Double(n) / Double(FPS)
            while let nx = next, nx.1 <= tOut + 1e-6 { current = nx.0; pull() }
            if current == nil, let nx = next { current = nx.0 }
            guard let pb = current else { break }
            st = VTCompressionSessionEncodeFrame(session, imageBuffer: pb, presentationTimeStamp: CMTime(value: n, timescale: FPS), duration: CMTime(value: 1, timescale: FPS),
                                                 frameProperties: nil, infoFlagsOut: nil) { status, _, sb in
                if status == 0, let sb { handle(sb) } else if status != 0 { failed = "encode status \(status)" }
            }
            if st != 0 { failed = "encode call \(st)" }
            n += 1
            if n % 1200 == 0 { print("  \(n)/\(total) frames, \(Int(Double(n) / Date().timeIntervalSince(started))) fps"); fflush(stdout) }
        }
        VTCompressionSessionCompleteFrames(session, untilPresentationTimeStamp: .invalid)
        VTCompressionSessionInvalidate(session)
        if let failed { print("FAILED \(failed)") }
        // Repeat the encoded clip. Each pass starts on a keyframe, so the copies need no re-encoding.
        var totalOut = written
        if failed == nil, loops > 1, let input {
            for k in 1..<loops {
                for (idx, s) in clip.enumerated() {
                    var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: FPS), presentationTimeStamp: CMTime(value: Int64(k) * written + Int64(idx), timescale: FPS), decodeTimeStamp: .invalid)
                    var copy: CMSampleBuffer?
                    CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: s, sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleBufferOut: &copy)
                    while !input.isReadyForMoreMediaData { usleep(1000) }
                    if let copy, input.append(copy) { totalOut += 1 } else { print("FAILED loop append \(String(describing: writer.error))"); break }
                }
            }
        }
        input?.markAsFinished()
        writer.endSession(atSourceTime: CMTime(value: totalOut, timescale: FPS))
        await writer.finishWriting()
        print("wrote \(totalOut) frames (\(written) encoded) in \(String(format: "%.1f", Date().timeIntervalSince(started))) s; frames per level in one pass \(levels.sorted { $0.key < $1.key }); keyframes off the 8-frame grid: \(oddKeys); status \(writer.status.rawValue) \(String(describing: writer.error))")
    } catch { print("ERROR \(error)") }
    sem.signal()
}
sem.wait()
