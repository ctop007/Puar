import AVFoundation
import Foundation

/// Measures both frequency changes in the exported mixed audio against decoded frame timestamps.
@main
enum SyncMarkers {
    static let rate = 48_000, span = 1600, step = 120

    struct Measurement: Codable {
        let sourceMarkerSeconds: Double
        let redFramePTS: Double
        let systemChangePTS: Double
        let micChangePTS: Double
        var systemMinusVideoMS: Double { (systemChangePTS - redFramePTS) * 1000 }
        var micMinusVideoMS: Double { (micChangePTS - redFramePTS) * 1000 }
        var json: [String: Double] { [
            "sourceMarkerSeconds": sourceMarkerSeconds, "redFramePTS": redFramePTS,
            "systemChangePTS": systemChangePTS, "micChangePTS": micChangePTS,
            "systemMinusVideoMS": systemMinusVideoMS, "micMinusVideoMS": micMinusVideoMS
        ] }
    }

    static func main() async throws {
        guard let source = CommandLine.arguments.dropFirst().first else {
            throw RecordingProblem("用法：sync-markers 含 capture.json 和 synthetic-sync.mp4 的目录")
        }
        let directory = URL(fileURLWithPath: source)
        let values = try JSONSerialization.jsonObject(with: Data(contentsOf: directory.appendingPathComponent("capture.json"))) as? [String: Any]
        guard let targets = values?["markersSeconds"] as? [Double], targets.count == 3 else { throw RecordingProblem("缺少同步标记") }
        let file = directory.appendingPathComponent("synthetic-sync.mp4")
        let asset = AVURLAsset(url: file)
        let vTracks = try await asset.loadTracks(withMediaType: .video)
        let aTracks = try await asset.loadTracks(withMediaType: .audio)
        guard vTracks.count == 1, aTracks.count == 1 else { throw RecordingProblem("导出轨道数量不符") }
        var markers: [Measurement] = []
        for target in targets {
            let range = CMTimeRange(start: CMTime(seconds: target - 0.6, preferredTimescale: Int32(rate)),
                                    duration: CMTime(seconds: 1.1, preferredTimescale: Int32(rate)))
            let red = try readRed(asset, track: vTracks[0], range: range)
            let (origin, samples) = try readPCM(asset, track: aTracks[0], range: range)
            let system = try crossing(samples, before: 450, after: 900) + origin
            let mic = try crossing(samples, before: 990, after: 1500) + origin
            markers.append(Measurement(sourceMarkerSeconds: target, redFramePTS: red, systemChangePTS: system, micChangePTS: mic))
        }
        let first = markers[0], last = markers[2]
        let report: [String: Any] = ["systemDriftFirstToLastMS": last.systemMinusVideoMS - first.systemMinusVideoMS,
            "micDriftFirstToLastMS": last.micMinusVideoMS - first.micMinusVideoMS,
            "largestAbsoluteOffsetMS": markers.flatMap { [abs($0.systemMinusVideoMS), abs($0.micMinusVideoMS)] }.max() ?? 0,
            "markers": markers.map { $0.json }, "videoFramePeriodMS": 1000 / 30.0,
            "audioDetectionStepMS": 1000 * Double(step) / Double(rate), "audioDetectionWindowMS": 1000 * Double(span) / Double(rate),
            "method": "AVAssetReader 读取 BGRA 显示帧和 48 kHz 浮点 PCM，从蓝转红及两对音调能量交叉测量正负偏移。首尾偏移相减得到累计漂移。",
            "scope": "同一单调时钟合成三路输入，覆盖实时生产写入、分段、混音、导出和播放解码。外接设备采集时钟需要单独测量。"]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: directory.appendingPathComponent("sync-markers.json"), options: .atomic)
    }

    static func readRed(_ asset: AVAsset, track: AVAssetTrack, range: CMTimeRange) throws -> Double {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? RecordingProblem("无法开始解码画面") }
        defer { reader.cancelReading() }
        var sawBlue = false
        while let sample = output.copyNextSampleBuffer(), let pixel = sample.imageBuffer {
            CVPixelBufferLockBaseAddress(pixel, .readOnly)
            let p = CVPixelBufferGetBaseAddress(pixel)!.assumingMemoryBound(to: UInt8.self)
            let red = Int(p[2]) - Int(p[0]) > 50
            let blue = Int(p[0]) - Int(p[2]) > 50
            CVPixelBufferUnlockBaseAddress(pixel, .readOnly)
            if red && sawBlue { return sample.presentationTimeStamp.seconds }
            if blue { sawBlue = true }
        }
        throw reader.error ?? RecordingProblem("未找到从蓝变红的时间")
    }

    static func readPCM(_ asset: AVAsset, track: AVAssetTrack, range: CMTimeRange) throws -> (Double, [Float]) {
        let reader = try AVAssetReader(asset: asset)
        reader.timeRange = range
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate,
                AVNumberOfChannelsKey: 1, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? RecordingProblem("无法开始解码混音") }
        var data: [Float] = [], origin: Double?
        while let sample = output.copyNextSampleBuffer() {
            if origin == nil { origin = sample.presentationTimeStamp.seconds }
            let expected = origin! + Double(data.count) / Double(rate)
            guard abs(expected - sample.presentationTimeStamp.seconds) < 0.0002 else { throw RecordingProblem("解码窗口内的声音时间戳不连续") }
            try sample.withAudioBufferList { buffers, _ in
                guard let entry = buffers.first, let bytes = entry.mData else { return }
                data.append(contentsOf: UnsafeBufferPointer(start: bytes.assumingMemoryBound(to: Float.self), count: Int(entry.mDataByteSize) / 4))
            }
        }
        guard reader.status == .completed, let origin else { throw reader.error ?? RecordingProblem("无法读出混音") }
        return (origin, data)
    }

    static func crossing(_ samples: [Float], before: Double, after: Double) throws -> Double {
        guard samples.count > span else { throw RecordingProblem("音频窗口过短") }
        let baseline = basis(before), marker = basis(after)
        var sawBase = false
        for start in stride(from: 0, through: samples.count - span, by: step) {
            let old = amplitude(samples, start: start, basis: baseline)
            let new = amplitude(samples, start: start, basis: marker)
            if old > 0.04 && old > new * 2 { sawBase = true }
            if sawBase && new >= old && new > 0.04 { return Double(start + span / 2) / Double(rate) }
        }
        throw RecordingProblem("没有找到指定音源的音调变化")
    }

    static func basis(_ hz: Double) -> [(Double, Double)] {
        (0..<span).map { index in
            let angle = 2 * .pi * hz * Double(index) / Double(rate)
            return (cos(angle), sin(angle))
        }
    }

    static func amplitude(_ samples: [Float], start: Int, basis: [(Double, Double)]) -> Double {
        var real = 0.0, imaginary = 0.0
        for i in basis.indices {
            let value = Double(samples[start + i])
            real += value * basis[i].0
            imaginary += value * basis[i].1
        }
        return 2 * hypot(real, imaginary) / Double(span)
    }
}
