import AVFoundation
import AppKit
import XCTest
@testable import Shoubian

final class RecordingTests: XCTestCase {
    private var root: URL!
    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("shoubian-recording-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
    }
    override func tearDownWithError() throws { try FileManager.default.removeItem(at: root) }

    func testDisplayLocalRegionClipsAndFlipsOnSecondaryScreen() {
        let screen = CGRect(x: -1280, y: -200, width: 1280, height: 800)
        let region = RecordingScope.localRegion(CGRect(x: -1400, y: -150, width: 540, height: 220), screen: screen)
        XCTAssertEqual(region, CGRect(x: 0, y: 530, width: 420, height: 220))
        let size = RecordingScope.videoDimensions(region.size, scale: 2)
        XCTAssertEqual(size.0, 840); XCTAssertEqual(size.1, 440)
    }

    func testControlPanelUsesSideSpaceOrMenuWhenRegionSpansHeight() throws {
        let visible = CGRect(x: -1280, y: -180, width: 1280, height: 760)
        let size = CGSize(width: 448, height: 171)
        let target = CGRect(x: -1150, y: -175, width: 500, height: 750)
        let frame = try XCTUnwrap(RecordingScope.controlFrame(size: size, near: target, in: visible))
        XCTAssertGreaterThan(frame.minX, target.maxX)
        XCTAssertTrue(visible.contains(frame))
        XCTAssertNil(RecordingScope.controlFrame(size: size, near: visible, in: visible))
    }

    func testPlaybackAfterPauseAndRecoveryFromCorruptTail() async throws {
        let draft = RecordingDraft(id: UUID(), created: Date(), mode: .display, systemSound: true, microphone: true)
        try draft.create(in: root)
        let folder = draft.directory(in: root)
        let sink = RecordingSink(directory: folder)
        var failure: Error?
        sink.onError = { failure = $0 }
        for (i, wall) in [10.0, 15.5].enumerated() {
            sink.resume(wall)
            for tick in 0..<8 {
                let sampleTime = wall + Double(tick) / 10
                // Distinct pixels and tones identify the media on each side of the pause.
                if tick % 2 == 0 { sink.append(try video(at: sampleTime, red: i == 1), feed: .video, now: sampleTime) }
                sink.append(try audio(at: sampleTime, hz: i == 0 ? 440 : 880, gain: 0.30), feed: .system, now: sampleTime)
                sink.append(try audio(at: sampleTime, hz: 960, gain: 0.18), feed: .mic, now: sampleTime)
                try await Task.sleep(nanoseconds: 4_000_000)
            }
            sink.pause(wall + 0.8)
            await sink.wait()
        }
        if let failure { throw failure }
        XCTAssertEqual(RecordingDraft.recover(in: root).map(\.id), [draft.id])
        try Data([0, 1, 2]).write(to: folder.appendingPathComponent("video-0000000002000000.mov"))
        let result = try await RecordingExport.save(draft, root: root, to: root.appendingPathComponent("recovered.mp4"))
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.size, CGSize(width: 128, height: 72))
        XCTAssertEqual(result.duration, 1.6, accuracy: 0.16)
        let asset = AVURLAsset(url: result.url)
        let image = AVAssetImageGenerator(asset: asset)
        image.requestedTimeToleranceAfter = .zero
        image.requestedTimeToleranceBefore = CMTime(seconds: 0.25, preferredTimescale: 600)
        for (time, red) in [(0.4, false), (1.2, true)] {
            let frame = try await image.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            var bytes: [UInt8] = [0, 0, 0, 0]
            let context = CGContext(data: &bytes, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            context.draw(frame, in: CGRect(x: 0, y: 0, width: 1, height: 1))
            XCTAssertTrue(red ? bytes[0] > bytes[2] + 50 : bytes[2] > bytes[0] + 50)
        }
        let decoded = try await decodeAudio(asset)
        XCTAssertGreaterThan(tone(440, samples: decoded), 0.03)
        XCTAssertGreaterThan(tone(960, samples: decoded), 0.02)
        XCTAssertGreaterThan(tone(880, samples: decoded, start: 48_000), 0.03)
        let audioSwitch = try XCTUnwrap(stride(from: 31_200, through: 45_600, by: 120).first { index in
            tone(880, samples: decoded, start: index, count: 1200) > tone(440, samples: decoded, start: index, count: 1200)
        })
        let audioTime = Double(audioSwitch + 600) / 48_000
        let videoTime = try await firstRedTime(asset)
        XCTAssertEqual(audioTime, videoTime, accuracy: 0.045)
        try await copyEvidence(result, asset: asset, checks: [
            "系统音变调秒": audioTime, "蓝画面转红秒": videoTime, "音画切换差毫秒": abs(audioTime - videoTime) * 1000,
            "画面": "解码 0.4 秒和 1.2 秒的帧，分别为蓝色和红色",
            "系统音Hz": [440, 880], "麦克风Hz": [960], "暂停秒数": 4.7,
            "恢复": "末尾另附一个损坏的视频片段，导出保留两个有效片段"
        ])
    }

    @MainActor func testManualExportFailureCanRetryAndClearsTerminationWork() async throws {
        _ = NSApplication.shared
        let draft = RecordingDraft(id: UUID(), created: Date(), mode: .audio, systemSound: false, microphone: true)
        try draft.create(in: root)
        let unrelated = draft.directory(in: root).appendingPathComponent("note.txt")
        try Data("keep".utf8).write(to: unrelated)
        let sink = RecordingSink(directory: draft.directory(in: root))
        sink.resume(8)
        for i in 0..<6 {
            let pts = 8 + Double(i) / 10
            sink.append(try audio(at: pts, hz: 550, gain: 0.3), feed: .mic, now: pts)
            try await Task.sleep(for: .milliseconds(4))
        }
        sink.pause(8.6)
        await sink.wait()
        let recorder = RecordingController(root: root)
        defer { recorder.shutdown() }
        func waitForExport() async throws {
            let deadline = ContinuousClock.now + .seconds(12)
            while recorder.stage == .saving && ContinuousClock.now < deadline { try await Task.sleep(for: .milliseconds(15)) }
            XCTAssertFalse(recorder.hasActiveTerminationWork)
        }
        recorder.openDraft(draft)
        recorder.saveDraft(to: root.appendingPathComponent("missing/audio.m4a"))
        XCTAssertEqual(recorder.stage, .saving)
        XCTAssertTrue(recorder.hasActiveTerminationWork)
        XCTAssertFalse(recorder.canDisable)
        try await waitForExport()
        XCTAssertEqual(recorder.stage, .draft)
        XCTAssertTrue(recorder.canDisable)
        XCTAssertTrue(recorder.message?.contains("已保留") == true)
        XCTAssertEqual(recorder.pending.first?.id, draft.id)
        let url = root.appendingPathComponent("saved.m4a")
        recorder.saveDraft(to: url)
        try await waitForExport()
        XCTAssertEqual(recorder.stage, .saved)
        XCTAssertTrue(recorder.pending.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: url.path))
        XCTAssertEqual(try Data(contentsOf: unrelated), Data("keep".utf8))
        let confirmation = try XCTUnwrap(NSApp.windows.first { $0.title == "录制已保存" && $0.isVisible })
        XCTAssertFalse(confirmation.ignoresMouseEvents)
        recorder.hide()
        XCTAssertFalse(confirmation.isVisible)
    }

    func testAudioOnlyIsPlayableAndFailedSaveCanRetry() async throws {
        let draft = RecordingDraft(id: UUID(), created: Date(), mode: .audio, systemSound: false, microphone: true)
        try draft.create(in: root)
        let sink = RecordingSink(directory: draft.directory(in: root))
        sink.resume(8)
        for i in 0..<6 {
            let pts = 8 + Double(i) / 10
            sink.append(try audio(at: pts, hz: 700, gain: 0.4), feed: .mic, now: pts)
            try await Task.sleep(nanoseconds: 3_000_000)
        }
        sink.pause(8.6)
        await sink.wait()
        do {
            _ = try await RecordingExport.save(draft, root: root, to: root.appendingPathComponent("missing/audio.m4a"))
            XCTFail("失效目标应当返回错误")
        } catch {}
        XCTAssertEqual(RecordingDraft.recover(in: root).map(\.id), [draft.id])
        let result = try await RecordingExport.save(draft, root: root, to: root.appendingPathComponent("audio.m4a"))
        XCTAssertNil(result.size)
        XCTAssertEqual(result.duration, 0.6, accuracy: 0.1)
        let asset = AVURLAsset(url: result.url)
        let videos = try await asset.loadTracks(withMediaType: .video)
        XCTAssertTrue(videos.isEmpty)
        let decoded = try await decodeAudio(asset)
        XCTAssertGreaterThan(tone(700, samples: decoded), 0.1)
        let automatic = root.appendingPathComponent(draft.filename)
        let original = Data("existing file".utf8)
        try original.write(to: automatic)
        async let first = RecordingExport.save(draft, root: root, to: automatic, uniqueName: true)
        async let second = RecordingExport.save(draft, root: root, to: automatic, uniqueName: true)
        let concurrent = try await [first.url, second.url]
        let stem = automatic.deletingPathExtension().lastPathComponent
        XCTAssertEqual(Set(concurrent.map(\.lastPathComponent)), ["\(stem)_2.m4a", "\(stem)_3.m4a"])
        XCTAssertEqual(try Data(contentsOf: automatic), original)
        try await copyEvidence(result, asset: asset, checks: [
            "音源频率Hz": [700], "重试": "故意存到不存在的目录后，重新选择路径并成功解码"
        ])
    }

    private func copyEvidence(_ result: RecordingResult, asset: AVAsset, checks: [String: Any]) async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_EVIDENCE_DIR"] else { return }
        let folder = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("synthetic." + result.url.pathExtension)
        try Data(contentsOf: result.url).write(to: file, options: .atomic)
        var tracks: [[String: Any]] = []
        for track in try await asset.load(.tracks) {
            let format = try await track.load(.formatDescriptions).first
            let fourCC = format.map { CMFormatDescriptionGetMediaSubType($0) } ?? 0
            let bytes = [24, 16, 8, 0].map { UInt8((fourCC >> $0) & 255) }
            tracks.append(["type": track.mediaType.rawValue, "codec": String(decoding: bytes, as: UTF8.self)])
        }
        let report: [String: Any] = ["file": file.lastPathComponent, "OS": ProcessInfo.processInfo.operatingSystemVersionString,
            "source": "合成样本 → RecordingSink → RecordingExport → AVFoundation 解码检查",
            "durationSeconds": result.duration, "tracks": tracks, "isPlayable": try await asset.load(.isPlayable),
            "bytes": try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
            "verified": checks, "skippedCorruptSegments": result.skipped]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: folder.appendingPathComponent(file.lastPathComponent + ".json"), options: .atomic)
        let host: [String: Any] = ["process": "SwiftPM XCTest", "preflightScreenCapture": CGPreflightScreenCaptureAccess(),
            "microphoneAuthorization": AVCaptureDevice.authorizationStatus(for: .audio).rawValue,
            "requestedNewPermissions": false]
        try JSONSerialization.data(withJSONObject: host, options: [.prettyPrinted, .sortedKeys])
            .write(to: folder.appendingPathComponent("host-permission.json"), options: .atomic)
    }

    private func video(at time: Double, red: Bool) throws -> CMSampleBuffer {
        var pixels: CVPixelBuffer?
        let attributes = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary
        XCTAssertEqual(CVPixelBufferCreate(nil, 128, 72, kCVPixelFormatType_32BGRA, attributes, &pixels), 0)
        let frame = try XCTUnwrap(pixels)
        CVPixelBufferLockBaseAddress(frame, [])
        let base = try XCTUnwrap(CVPixelBufferGetBaseAddress(frame))
        for row in 0..<72 {
            let out = base.advanced(by: row * CVPixelBufferGetBytesPerRow(frame)).assumingMemoryBound(to: UInt32.self)
            for col in 0..<128 { out[col] = red ? 0xFFF02010 : 0xFF1020F0 }
        }
        CVPixelBufferUnlockBaseAddress(frame, [])
        var format: CMVideoFormatDescription?
        XCTAssertEqual(CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: frame, formatDescriptionOut: &format), 0)
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: CMTime(seconds: time, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
        var sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: frame, formatDescription: try XCTUnwrap(format), sampleTiming: &timing, sampleBufferOut: &sample), 0)
        return try XCTUnwrap(sample)
    }

    private func audio(at time: Double, hz: Double, gain: Double) throws -> CMSampleBuffer {
        let rate = 48_000, count = 4_800
        var stream = AudioStreamBasicDescription(mSampleRate: Double(rate), mFormatID: kAudioFormatLinearPCM,
                                                 mFormatFlags: kLinearPCMFormatFlagIsSignedInteger | kAudioFormatFlagIsPacked,
                                                 mBytesPerPacket: 2, mFramesPerPacket: 1, mBytesPerFrame: 2, mChannelsPerFrame: 1, mBitsPerChannel: 16, mReserved: 0)
        var format: CMAudioFormatDescription?
        XCTAssertEqual(CMAudioFormatDescriptionCreate(allocator: nil, asbd: &stream, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format), 0)
        var block: CMBlockBuffer?
        XCTAssertEqual(CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: count * 2, blockAllocator: nil, customBlockSource: nil, offsetToData: 0, dataLength: count * 2, flags: 0, blockBufferOut: &block), 0)
        let bytes = (0..<count).map { Int16(sin(2 * Double.pi * hz * Double($0) / Double(rate)) * gain * 32_767) }
        let buffer = try XCTUnwrap(block)
        bytes.withUnsafeBytes { data in XCTAssertEqual(CMBlockBufferReplaceDataBytes(with: data.baseAddress!, blockBuffer: buffer, offsetIntoDestination: 0, dataLength: data.count), 0) }
        var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: Int32(rate)), presentationTimeStamp: CMTime(seconds: time, preferredTimescale: Int32(rate)), decodeTimeStamp: .invalid)
        var size = 2, sample: CMSampleBuffer?
        XCTAssertEqual(CMSampleBufferCreateReady(allocator: nil, dataBuffer: buffer, formatDescription: format, sampleCount: count,
                                                  sampleTimingEntryCount: 1, sampleTimingArray: &timing, sampleSizeEntryCount: 1, sampleSizeArray: &size, sampleBufferOut: &sample), 0)
        return try XCTUnwrap(sample)
    }

    private func decodeAudio(_ asset: AVAsset) async throws -> [Float] {
        let tracks = try await asset.loadTracks(withMediaType: .audio)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first),
                                              outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48_000,
                                                               AVNumberOfChannelsKey: 1, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32])
        reader.add(output)
        guard reader.startReading() else { throw reader.error! }
        var data: [Float] = []
        while let sample = output.copyNextSampleBuffer() {
            try sample.withAudioBufferList { list, _ in
                if let first = list.first, let ptr = first.mData {
                    data.append(contentsOf: UnsafeBufferPointer(start: ptr.assumingMemoryBound(to: Float.self), count: Int(first.mDataByteSize) / 4))
                }
            }
        }
        XCTAssertEqual(reader.status, .completed)
        return data
    }
    private func firstRedTime(_ asset: AVAsset) async throws -> Double {
        let tracks = try await asset.loadTracks(withMediaType: .video)
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: try XCTUnwrap(tracks.first), outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading() else { throw reader.error! }
        defer { reader.cancelReading() }
        while let sample = output.copyNextSampleBuffer(), let image = sample.imageBuffer {
            CVPixelBufferLockBaseAddress(image, .readOnly)
            let pixel = CVPixelBufferGetBaseAddress(image)!.assumingMemoryBound(to: UInt8.self)
            let red = Int(pixel[2]) > Int(pixel[0]) + 50
            CVPixelBufferUnlockBaseAddress(image, .readOnly)
            if red { return sample.presentationTimeStamp.seconds }
        }
        throw RecordingProblem("没有解码出预期的红色帧。")
    }
    private func tone(_ hz: Double, samples: [Float], start: Int = 4800, count: Int = 4800) -> Double {
        guard samples.count >= start + count else { return 0 }
        var real = 0.0, imag = 0.0
        for (i, value) in samples[start..<(start + count)].enumerated() {
            let angle = 2 * Double.pi * hz * Double(i) / 48_000
            real += Double(value) * cos(angle); imag += Double(value) * sin(angle)
        }
        return 2 * hypot(real, imag) / Double(count)
    }
}
