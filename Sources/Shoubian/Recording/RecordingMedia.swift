import AVFoundation
import Darwin
import Foundation

enum RecordingMode: String, Codable, CaseIterable, Identifiable {
    case display = "全屏", window = "窗口", region = "选区", audio = "仅录音"
    var id: Self { self }
}

enum RecordingFeed: String, CaseIterable {
    case video, system, mic
    var mediaType: AVMediaType { self == .video ? .video : .audio }
}

private struct RecordingPiece {
    static let fileKeys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
    let feed: RecordingFeed
    let offset: Int64
    let url: URL

    init?(_ url: URL) {
        guard url.pathExtension == "mov" else { return nil }
        let parts = url.deletingPathExtension().lastPathComponent.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 2, let feed = RecordingFeed(rawValue: String(parts[0])),
              let offset = Int64(parts[1]), offset >= 0 else { return nil }
        self.feed = feed
        self.offset = offset
        self.url = url
    }

    var hasContent: Bool {
        guard let values = try? url.resourceValues(forKeys: Self.fileKeys) else { return false }
        return values.isRegularFile == true && values.isSymbolicLink != true && (values.fileSize ?? 0) > 0
    }
}

struct RecordingProblem: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

struct RecordingDraft: Codable, Identifiable {
    let id: UUID
    let created: Date
    let mode: RecordingMode
    let systemSound: Bool
    let microphone: Bool
    var ext: String { mode == .audio ? "m4a" : "mp4" }
    var filename: String {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.dateFormat = "yyyyMMdd-HHmmss"
        return "Puar-" + stamp.string(from: created) + "." + ext
    }

    func directory(in root: URL) -> URL {
        root.appendingPathComponent(id.uuidString, isDirectory: true)
    }

    func create(in root: URL) throws {
        let folder = directory(in: root)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        try JSONEncoder().encode(self).write(to: folder.appendingPathComponent("session.json"), options: .atomic)
    }

    func isManifestOnly(in root: URL) -> Bool {
        (try? FileManager.default.contentsOfDirectory(atPath: directory(in: root).path)) == ["session.json"]
    }

    /// 仅用于判断能否恢复。没有媒体时也不擅自清理目录中的其他文件。
    func hasMedia(in root: URL) -> Bool {
        let files = try? FileManager.default.contentsOfDirectory(at: directory(in: root),
            includingPropertiesForKeys: Array(RecordingPiece.fileKeys))
        return files?.contains { RecordingPiece($0)?.hasContent == true } == true
    }

    private static func readManifest(in folder: URL) throws -> Self {
        let directory = try folder.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        let url = folder.appendingPathComponent("session.json")
        guard directory.isDirectory == true, directory.isSymbolicLink != true else {
            throw RecordingProblem("录制文件夹已变化，请重新打开。")
        }
        let manifest = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard manifest.isRegularFile == true, manifest.isSymbolicLink != true else {
            throw RecordingProblem("无法确认录制清单，请先检查原始片段。")
        }
        return try JSONDecoder().decode(Self.self, from: Data(contentsOf: url))
    }

    /// 导出成功、手动丢弃与空会话清理都只移除本次录制的片段和清单。
    func removeRecordingFiles(in root: URL, manifestOnly: Bool = false) throws {
        let folder = directory(in: root)
        let manifest = try Self.readManifest(in: folder)
        guard manifest.id == id, manifest.created == created else {
            throw RecordingProblem("录制清单已变化，请重新打开。")
        }
        let manager = FileManager.default
        if !manifestOnly {
            let files = try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(RecordingPiece.fileKeys))
            for url in files where RecordingPiece(url) != nil {
                let info = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
                guard info.isRegularFile == true, info.isSymbolicLink != true else { continue }
                try manager.removeItem(at: url)
            }
        }
        try manager.removeItem(at: folder.appendingPathComponent("session.json"))
        _ = rmdir(folder.path)
    }

    static func recover(in root: URL) -> [Self] {
        let dirs = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return dirs.compactMap { dir -> Self? in
            guard UUID(uuidString: dir.lastPathComponent) != nil,
                  let draft = try? Self.readManifest(in: dir),
                  draft.id.uuidString == dir.lastPathComponent, draft.hasMedia(in: root) else { return nil }
            return draft
        }.sorted { $0.created > $1.created }
    }
}

/// 偏移量只计算实际录制时间。暂停时结束当前片段，
/// 恢复后的片段从同一时间戳接续，暂停时长不计入成片。
struct RecordingClock {
    private var start: Double?
    private var accrued = 0.0
    var running: Bool { start != nil }
    func elapsed(_ now: Double) -> Double { accrued + (start.map { max(0, now - $0) } ?? 0) }
    mutating func resume(_ now: Double) { if start == nil { start = now } }
    mutating func pause(_ now: Double) { accrued = elapsed(now); start = nil }
}

private final class RecordingTrackWriter {
    let writer: AVAssetWriter
    let input: AVAssetWriterInput
    let origin: CMTime
    let start: Double
    var lastTime: CMTime
    var lastFrame: CMSampleBuffer?

    init(sample: CMSampleBuffer, feed: RecordingFeed, start: Double, directory: URL) throws {
        self.start = start
        origin = sample.presentationTimeStamp
        lastTime = .invalid
        let name = String(format: "%@-%016lld.mov", feed.rawValue, Int64(start * 1_000_000))
        writer = try AVAssetWriter(outputURL: directory.appendingPathComponent(name), fileType: .mov)
        // 使用分片格式，进程意外退出后仍可能保留已写完的片段。
        writer.movieFragmentInterval = CMTime(seconds: 2, preferredTimescale: 600)
        let settings: [String: Any]
        if feed == .video, let pixels = sample.imageBuffer {
            settings = [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: CVPixelBufferGetWidth(pixels),
                        AVVideoHeightKey: CVPixelBufferGetHeight(pixels),
                        AVVideoCompressionPropertiesKey: [AVVideoMaxKeyFrameIntervalDurationKey: 2]]
        } else if let description = sample.formatDescription,
                  let format = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
            settings = [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48_000,
                        AVNumberOfChannelsKey: min(2, max(1, Int(format.mChannelsPerFrame))), AVEncoderBitRateKey: 128_000]
        } else { throw RecordingProblem("无法读取采集格式。") }
        input = AVAssetWriterInput(mediaType: feed.mediaType, outputSettings: settings, sourceFormatHint: sample.formatDescription)
        input.expectsMediaDataInRealTime = true
        guard writer.canAdd(input) else { throw RecordingProblem("此媒体格式无法编码。") }
        writer.add(input)
        guard writer.startWriting() else { throw writer.error ?? RecordingProblem("无法写入临时录制。") }
        writer.startSession(atSourceTime: origin)
    }

    func append(_ sample: CMSampleBuffer, feed: RecordingFeed) throws {
        guard writer.status == .writing else { throw writer.error ?? RecordingProblem("写入录制片段失败。") }
        let pts = sample.presentationTimeStamp
        guard !lastTime.isValid || pts > lastTime, input.isReadyForMoreMediaData else { return }
        guard input.append(sample) else { throw writer.error ?? RecordingProblem("录制数据写入失败。") }
        lastTime = pts
        if feed == .video { lastFrame = sample }
    }

    func finish(at time: Double, completion: @escaping (Error?) -> Void) {
        guard writer.status == .writing else { completion(writer.error); return }
        // 桌面静止时，ScreenCaptureKit 可能不再送来新帧。
        // 在录制结束时补写最后一帧，保留纯视频导出的实际时长。
        if let frame = lastFrame, lastTime.isValid {
            let end = origin + CMTime(seconds: max(0, time - start), preferredTimescale: 60_000)
            let last = end - CMTime(value: 1, timescale: 30)
            if last > lastTime, input.isReadyForMoreMediaData {
                var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: last, decodeTimeStamp: .invalid)
                var copy: CMSampleBuffer?
                if CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: frame, sampleTimingEntryCount: 1,
                                                         sampleTimingArray: &timing, sampleBufferOut: &copy) == noErr,
                   let copy { _ = input.append(copy) }
            }
            if end > lastTime { writer.endSession(atSourceTime: end) }
        }
        lastFrame = nil
        input.markAsFinished()
        writer.finishWriting { [writer] in completion(writer.error) }
    }
}

/// 除 wait() 外，各方法均在样本队列上调用。
final class RecordingSink {
    let directory: URL
    private var tracks: [RecordingFeed: RecordingTrackWriter] = [:]
    private let finishing = DispatchGroup()
    private var clock = RecordingClock()
    private var failed = false
    var onError: ((Error) -> Void)?

    init(directory: URL) { self.directory = directory }
    func resume(_ now: Double = ProcessInfo.processInfo.systemUptime) { clock.resume(now) }
    func append(_ sample: CMSampleBuffer, feed: RecordingFeed, now: Double = ProcessInfo.processInfo.systemUptime) {
        guard clock.running, !failed, sample.isValid, sample.dataReadiness == .ready, sample.presentationTimeStamp.isNumeric else { return }
        // 屏幕画面和系统声音通常共用主机时钟，应按各自的呈现时间戳对齐，
        // 避免两条回调的到达延迟影响同步。
        let pts = sample.presentationTimeStamp.seconds
        let time = clock.elapsed(abs(pts - now) <= 2 ? pts : now)
        do {
            if let current = tracks[feed], time - current.start >= 12 {
                finish(current, at: time)
                tracks.removeValue(forKey: feed)
            }
            if tracks[feed] == nil {
                tracks[feed] = try RecordingTrackWriter(sample: sample, feed: feed, start: time, directory: directory)
            }
            try tracks[feed]?.append(sample, feed: feed)
        } catch {
            failed = true
            onError?(error)
        }
    }
    func pause(_ now: Double = ProcessInfo.processInfo.systemUptime) {
        let time = clock.elapsed(now)
        clock.pause(now)
        for writer in tracks.values { finish(writer, at: time) }
        tracks.removeAll()
    }
    private func finish(_ track: RecordingTrackWriter, at time: Double) {
        finishing.enter()
        let report = onError
        track.finish(at: time) { [finishing] error in
            if let error { report?(error) }
            finishing.leave()
        }
    }
    func wait() async {
        await withCheckedContinuation { continuation in
            finishing.notify(queue: .global()) { continuation.resume() }
        }
    }
}

struct RecordingResult {
    let url: URL
    let duration: Double
    let size: CGSize?
    let skipped: Int
    let missingAudio: [String]
}

enum RecordingExport {
    /// 先在目标文件旁写入临时文件，待成片能打开且通过校验后再移至目标路径。
    /// 导出失败时保留用户原有的文件。
    static func save(_ draft: RecordingDraft, root: URL, to destination: URL, uniqueName: Bool = false) async throws -> RecordingResult {
        let fm = FileManager.default
        let files = try fm.contentsOfDirectory(at: draft.directory(in: root), includingPropertiesForKeys: nil)
        let pieces = files.compactMap(RecordingPiece.init).sorted { $0.offset < $1.offset }
        let composition = AVMutableComposition()
        var skipped = 0
        var recorded = Set<RecordingFeed>()
        var audioInputs: [AVMutableCompositionTrack] = []
        var videoSize: CGSize?
        var firstMediaTime: CMTime?
        for feed in RecordingFeed.allCases {
            let series = pieces.filter { $0.feed == feed }
            guard !series.isEmpty, let output = composition.addMutableTrack(withMediaType: feed.mediaType, preferredTrackID: kCMPersistentTrackID_Invalid) else { continue }
            var inserted = false
            for (index, piece) in series.enumerated() {
                guard piece.hasContent else { skipped += 1; continue }
                do {
                    let asset = AVURLAsset(url: piece.url)
                    guard let track = try await asset.loadTracks(withMediaType: feed.mediaType).first else { throw RecordingProblem("片段没有可读音轨或画面。") }
                    var range = try await track.load(.timeRange)
                    let pos = CMTime(value: piece.offset, timescale: 1_000_000)
                    if index + 1 < series.count {
                        // AAC 编码预填充和末尾静帧可能与下一片段重叠。
                        range.duration = min(range.duration, CMTime(value: series[index + 1].offset - piece.offset, timescale: 1_000_000))
                    }
                    guard range.duration.isNumeric, range.duration > .zero else { throw RecordingProblem("片段没有有效时长。") }
                    try output.insertTimeRange(range, of: track, at: pos)
                    firstMediaTime = min(firstMediaTime ?? pos, pos)
                    if feed == .video { videoSize = try await track.load(.naturalSize) }
                    inserted = true
                } catch { skipped += 1 }
            }
            if !inserted { composition.removeTrack(output) }
            else {
                recorded.insert(feed)
                if feed.mediaType == .audio { audioInputs.append(output) }
            }
        }
        guard draft.mode == .audio ? !audioInputs.isEmpty : videoSize != nil else {
            throw RecordingProblem("没有可封装的完整片段。临时文件已保留。")
        }
        // 采集流可能延迟数帧才送出首个样本。只裁去所有轨道共有的起始空档，
        // 以保留音画之间的相对时序。
        if let firstMediaTime, firstMediaTime > .zero {
            composition.removeTimeRange(CMTimeRange(start: .zero, duration: firstMediaTime))
        }
        let type: AVFileType = draft.mode == .audio ? .m4a : .mp4
        let preset = draft.mode == .audio ? AVAssetExportPresetAppleM4A : AVAssetExportPresetHighestQuality
        guard let exporter = AVAssetExportSession(asset: composition, presetName: preset) else { throw RecordingProblem("无法建立媒体导出会话。") }
        if audioInputs.count > 1 {
            let mix = AVMutableAudioMix()
            mix.inputParameters = audioInputs.map { track in
                let input = AVMutableAudioMixInputParameters(track: track)
                input.setVolume(0.7, at: .zero)
                return input
            }
            exporter.audioMix = mix
        }
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".shoubian-" + UUID().uuidString + "." + draft.ext)
        defer { try? fm.removeItem(at: temp) }
        try await exporter.export(to: temp, as: type)
        let asset = AVURLAsset(url: temp)
        let playable = try await asset.load(.isPlayable)
        let duration = try await asset.load(.duration).seconds
        guard playable, duration.isFinite, duration > 0 else { throw RecordingProblem("文件未通过播放检查。临时录制已保留。") }
        let published: URL
        if uniqueName {
            published = try publishUniquely(temp, at: destination)
        } else {
            if fm.fileExists(atPath: destination.path) { _ = try fm.replaceItemAt(destination, withItemAt: temp) }
            else { try fm.moveItem(at: temp, to: destination) }
            published = destination
        }
        var missing: [String] = []
        if draft.systemSound && !recorded.contains(.system) { missing.append("系统声音") }
        if draft.microphone && !recorded.contains(.mic) { missing.append("麦克风") }
        return RecordingResult(url: published, duration: duration, size: videoSize, skipped: skipped, missingAudio: missing)
    }

    private static func publishUniquely(_ temporary: URL, at destination: URL) throws -> URL {
        let stem = destination.deletingPathExtension()
        var candidate = destination
        var suffix = 2
        while true {
            if renamex_np(temporary.path, candidate.path, UInt32(RENAME_EXCL)) == 0 { return candidate }
            let code = errno
            if code == ENOTSUP || code == EINVAL {
                do { try FileManager.default.moveItem(at: temporary, to: candidate); return candidate }
                catch let error as CocoaError where error.code == .fileWriteFileExists {}
            } else if code != EEXIST { throw POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO) }
            candidate = stem.deletingLastPathComponent()
                .appendingPathComponent("\(stem.lastPathComponent)_\(suffix)").appendingPathExtension(destination.pathExtension)
            suffix += 1
        }
    }
}
