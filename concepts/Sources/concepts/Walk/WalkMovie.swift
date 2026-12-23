import AVFoundation
import Metal
import simd

/// Records the scripted walk, with sound, so it can be watched on a phone.
func walkMovie(_ r: WalkRenderer, world: BeachWorld, scale: Float, to url: URL) {
    let W = min(width, 1920) & ~1, H = (W * height / width) & ~1, length = seconds > 0 ? seconds : 26, fps = 60
    try? FileManager.default.removeItem(at: url)
    guard let writer = try? AVAssetWriter(outputURL: url, fileType: .mp4) else { fail("Cannot write \(url.path)") }
    let color = [AVVideoColorPrimariesKey: AVVideoColorPrimaries_P3_D65, AVVideoTransferFunctionKey: AVVideoTransferFunction_ITU_R_709_2, AVVideoYCbCrMatrixKey: AVVideoYCbCrMatrix_ITU_R_709_2]
    let video = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.hevc, AVVideoWidthKey: W, AVVideoHeightKey: H, AVVideoColorPropertiesKey: color, AVVideoCompressionPropertiesKey: [AVVideoAverageBitRateKey: 8_000_000]])
    let audio = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000, AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: 160_000])
    let pixels = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: video, sourcePixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: W, kCVPixelBufferHeightKey as String: H])
    video.expectsMediaDataInRealTime = true; audio.expectsMediaDataInRealTime = true      // otherwise each waits for the other
    writer.add(video); writer.add(audio); writer.startWriting(); writer.startSession(atSourceTime: .zero)
    var asbd = AudioStreamBasicDescription(mSampleRate: 48_000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked, mBytesPerPacket: 8, mFramesPerPacket: 1, mBytesPerFrame: 8, mChannelsPerFrame: 2, mBitsPerChannel: 32, mReserved: 0)
    var format: CMAudioFormatDescription?; CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    let curve = (0...4096).map { UInt8(min(255, 255 * powf(Float($0) / 4096, 1 / 1.961) + 0.5)) }
    func ready(_ i: AVAssetWriterInput) { var n = 0; while !i.isReadyForMoreMediaData { usleep(1000); n += 1; if n > 10_000 || writer.status == .failed { fail("Movie writer stopped: \(String(describing: writer.error))") } } }

    let walker = Walker(world: world, ground: r.ground), sound = Ambience(), dt: Float = 1 / Float(fps), n = 48_000 / fps
    let target = r.target(W, H); r.resize(W, H, scale: scale); r.cut()
    var px = [Float16](repeating: 0, count: W * H * 4), heard = 0
    for k in 0..<(length * fps) {
        if k > 90 { walker.autopilot(dt); walker.run = false; if walker.leg < 5 { walker.run = true } }      // a moment to take in the view
        walker.update(dt); let cam = walker.camera(dt); r.life?.update(dt, player: cam.eye); for p in r.people { p.update(dt, player: cam.eye) }
        r.draw(cam, time: Float(k) * dt, into: target)
        target.getBytes(&px, bytesPerRow: W * 8, from: MTLRegionMake2D(0, 0, W, H), mipmapLevel: 0)
        ready(video); var pb: CVPixelBuffer?; CVPixelBufferPoolCreatePixelBuffer(nil, pixels.pixelBufferPool!, &pb); let b = pb!
        for (a, v) in [(kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_P3_D65), (kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2), (kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2)] { CVBufferSetAttachment(b, a, v, .shouldPropagate) }
        CVPixelBufferLockBaseAddress(b, []); let row = CVPixelBufferGetBytesPerRow(b)
        nonisolated(unsafe) let dst = CVPixelBufferGetBaseAddress(b)!.assumingMemoryBound(to: UInt8.self)
        px.withUnsafeBufferPointer { s in nonisolated(unsafe) let s = s.baseAddress!
            DispatchQueue.concurrentPerform(iterations: H) { y in for x in 0..<W { let i = (y * W + x) * 4, o = y * row + x * 4
                for c in 0..<3 { dst[o + 2 - c] = curve[Int(max(0, min(1, Float(s[i + c]))) * 4096)] }; dst[o + 3] = 255 } }
        }
        CVPixelBufferUnlockBaseAddress(b, []); pixels.append(b, withPresentationTime: CMTime(value: CMTimeValue(k), timescale: CMTimeScale(fps)))

        let p = V2(cam.eye.x, cam.eye.z); if k % 12 == 0 { sound.listen(at: p, ground: r.ground) }
        if heard != walker.steps { heard = walker.steps; sound.step(wet: walker.wet) }
        var l = [Float](repeating: 0, count: n), q = l; sound.fill(&l, &q, n); let mixed = (0..<n * 2).map { $0 % 2 == 0 ? l[$0 / 2] : q[$0 / 2] }
        var block: CMBlockBuffer?, sb: CMSampleBuffer?
        CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: n * 8, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: n * 8, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
        CMBlockBufferReplaceDataBytes(with: mixed, blockBuffer: block!, offsetIntoDestination: 0, dataLength: n * 8)
        CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: n, presentationTimeStamp: CMTime(value: CMTimeValue(k * n), timescale: 48_000), packetDescriptions: nil, sampleBufferOut: &sb)
        ready(audio); audio.append(sb!)
    }
    video.markAsFinished(); audio.markAsFinished()
    let done = DispatchSemaphore(value: 0); writer.finishWriting { done.signal() }; done.wait()
    guard writer.status == .completed else { fail("Movie failed: \(String(describing: writer.error))") }
    print("  \(url.lastPathComponent): \(W) x \(H), \(length) seconds")
}
