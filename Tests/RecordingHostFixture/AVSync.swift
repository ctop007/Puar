import AVFoundation
import Foundation

/// Real-time synthetic media source. No capture session or device is opened.
@main
enum AVSync {
    static let rate = 48_000
    static let fps = 30
    static let samplesPerFrame = rate / fps

    static func image(red: Bool) throws -> CMSampleBuffer {
        var pixel: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary
        guard CVPixelBufferCreate(nil, 128, 72, kCVPixelFormatType_32BGRA, attrs, &pixel) == noErr, let pixel else {
            throw RecordingProblem("无法建立合成画面")
        }
        CVPixelBufferLockBaseAddress(pixel, [])
        guard let address = CVPixelBufferGetBaseAddress(pixel) else { throw RecordingProblem("无法写入像素") }
        let buffer = address.assumingMemoryBound(to: UInt32.self)
        let count = CVPixelBufferGetBytesPerRow(pixel) * CVPixelBufferGetHeight(pixel) / 4
        for index in 0..<count { buffer[index] = red ? 0xFFF02010 : 0xFF1020F0 }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        var format: CMVideoFormatDescription?
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(fps)), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixel, formatDescriptionOut: &format) == noErr,
              let format, CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixel, formatDescription: format,
                                                                   sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else {
            throw RecordingProblem("无法合成视频样本")
        }
        return sample
    }

    // All tones are multiples of 30 Hz. Each block contains whole cycles.
    static func tone(_ frequency: Double) throws -> CMSampleBuffer {
        let size = MemoryLayout<Int16>.size
        let count = samplesPerFrame
        var stream = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked, mBytesPerPacket: UInt32(size),
            mFramesPerPacket: 1, mBytesPerFrame: UInt32(size), mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        var block: CMBlockBuffer?
        guard CMAudioFormatDescriptionCreate(allocator: nil, asbd: &stream, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                             magicCookie: nil, extensions: nil, formatDescriptionOut: &format) == noErr,
              CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * size,
                blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: count * size, flags: 0, blockBufferOut: &block) == noErr,
              let block else { throw RecordingProblem("无法分配合成音频") }
        let pcm = (0..<count).map { Int16(8_000 * sin(2 * .pi * frequency * Double($0) / Double(rate))) }
        let copied = pcm.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: $0.count) }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(rate)), presentationTimeStamp: .zero, decodeTimeStamp: .invalid)
        var byteCount = size
        var sample: CMSampleBuffer?
        guard copied == noErr, CMSampleBufferCreateReady(allocator: nil, dataBuffer: block, formatDescription: format, sampleCount: count,
               sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &byteCount, sampleBufferOut: &sample) == noErr,
               let sample else { throw RecordingProblem("无法合成音频样本") }
        return sample
    }

    static func stamp(_ sample: CMSampleBuffer, at pts: CMTime, scale: Int) throws -> CMSampleBuffer {
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(scale)), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
        var result: CMSampleBuffer?
        guard CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: sample, sampleTimingEntryCount: 1,
                sampleTimingArray: &timing, sampleBufferOut: &result) == noErr, let result else { throw RecordingProblem("无法设置时间戳") }
        return result
    }

    static func writeJSON(_ values: [String: Any], to file: URL) throws {
        try JSONSerialization.data(withJSONObject: values, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]).write(to: file, options: .atomic)
    }

    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 3, let seconds = Int(args[2]), (8...1800).contains(seconds) else {
            throw RecordingProblem("用法：avsync 输出目录 实际采集秒数（8–1800）")
        }
        let output = URL(fileURLWithPath: args[1], isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: output, withIntermediateDirectories: true)
        let scratch = fm.temporaryDirectory.appendingPathComponent("shoubian-avsync-" + UUID().uuidString)
        let draft = RecordingDraft(id: UUID(), created: Date(), mode: .window, systemSound: true, microphone: true)
        try draft.create(in: scratch)
        let directory = draft.directory(in: scratch)
        let sink = RecordingSink(directory: directory)
        sink.onError = { error in
            FileHandle.standardError.write(Data(("录制写入失败 " + error.localizedDescription + "\n").utf8))
            exit(1)
        }
        let video = try [image(red: false), image(red: true)]
        let system = try [tone(450), tone(900)]
        let mic = try [tone(990), tone(1500)]
        let markers = [2, seconds / 2, seconds - 2]
        let frames = markers.map { $0 * fps }
        let start = ProcessInfo.processInfo.systemUptime
        let origin = CMTime(seconds: start, preferredTimescale: 240_000)
        var maxLag = 0.0
        var lateFrames = 0
        sink.resume(origin.seconds)
        for tick in 0..<(seconds * fps) {
            let pts = origin + CMTime(value: Int64(tick), timescale: Int32(fps))
            try await wait(until: pts.seconds)
            let now = ProcessInfo.processInfo.systemUptime
            maxLag = max(maxLag, now - pts.seconds)
            if now - pts.seconds > 1.0 / Double(fps) { lateFrames += 1 }
            let mark = frames.contains { tick >= $0 && tick < $0 + fps / 2 } ? 1 : 0
            try autoreleasepool {
                sink.append(try stamp(video[mark], at: pts, scale: fps), feed: .video, now: now)
                sink.append(try stamp(system[mark], at: pts, scale: rate), feed: .system, now: now)
                sink.append(try stamp(mic[mark], at: pts, scale: rate), feed: .mic, now: now)
            }
            if tick % (30 * fps) == 0 {
                try writeJSON(["secondsWritten": tick / fps, "targetSeconds": seconds, "startTime": draft.created.timeIntervalSince1970],
                              to: output.appendingPathComponent("progress.json"))
            }
        }
        try await wait(until: origin.seconds + Double(seconds))
        sink.pause(origin.seconds + Double(seconds))
        let captureWall = ProcessInfo.processInfo.systemUptime - start
        await sink.wait()
        let fragments = try fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.fileSizeKey]).filter { $0.pathExtension == "mov" }
        let bytes = try fragments.reduce(0) { try $0 + ($1.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0) }
        let file = output.appendingPathComponent("synthetic-sync.mp4")
        let result = try await RecordingExport.save(draft, root: scratch, to: file)
        let asset = AVURLAsset(url: file)
        let report: [String: Any] = ["captureWallSeconds": captureWall, "mediaDurationSeconds": result.duration, "targetSeconds": seconds,
            "isPlayable": try await asset.load(.isPlayable), "source": "仅生成色块和两路 PCM，共用单调时钟，零采集设备",
            "markersSeconds": markers, "systemHz": [450,900], "micHz": [990,1500], "requestedFPS": fps,
            "worstInputSchedulingLagMS": maxLag * 1000, "scheduledMoreThanOneFrameLate": lateFrames, "framesSubmitted": seconds * fps,
            "movFragments": fragments.count, "fragmentBytes": bytes, "skippedFragments": result.skipped, "missingAudio": result.missingAudio,
            "outputBytes": try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0, "OS": ProcessInfo.processInfo.operatingSystemVersionString]
        try writeJSON(report, to: output.appendingPathComponent("capture.json"))
        try writeJSON(["secondsWritten": seconds, "targetSeconds": seconds, "startTime": draft.created.timeIntervalSince1970],
                      to: output.appendingPathComponent("progress.json"))
        try fm.removeItem(at: scratch)
    }

    static func wait(until target: Double) async throws {
        let remaining = target - ProcessInfo.processInfo.systemUptime
        if remaining > 0 { try await Task.sleep(nanoseconds: UInt64(remaining * 1_000_000_000)) }
    }
}
