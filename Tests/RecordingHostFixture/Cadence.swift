import AVFoundation

/// Decode the synthetic moving bar. Its horizontal position is wall-clock tick modulo 220.
/// This measures omitted pattern updates end to end, including the producer's drawing timer.
@main
enum Cadence {
    static func main() async throws {
        let asset = AVURLAsset(url: URL(fileURLWithPath: CommandLine.arguments[1]))
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { exit(2) }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA])
        reader.add(output)
        guard reader.startReading() else { throw reader.error! }
        var previous: (Int, Double)?
        var frames = 0, found = 0, duplicated = 0, skipped = 0, unknown = 0
        var elapsedTicks = 0, largestGap = 0
        var deltasMS: [Double] = [], lastPTS: Double?
        while let sample = output.copyNextSampleBuffer() {
            frames += 1
            let pts = sample.presentationTimeStamp.seconds
            if let lastPTS { deltasMS.append((pts - lastPTS) * 1000) }
            lastPTS = pts
            guard let pixel = sample.imageBuffer, let position = barPosition(pixel) else { continue }
            found += 1
            let time = sample.presentationTimeStamp.seconds
            if let (last, stamp) = previous {
                var steps = (position - last + 220) % 220
                let expected = max(0, Int(((time - stamp) * 30).rounded()))
                steps += max(0, Int((Double(expected - steps) / 220).rounded())) * 220
                if abs(steps - expected) >= 100 { unknown += 1 }
                else {
                    elapsedTicks += steps
                    if steps == 0 { duplicated += 1 }
                    else { skipped += steps - 1; largestGap = max(largestGap, steps - 1) }
                }
            }
            previous = (position, time)
        }
        guard reader.status == .completed else { throw reader.error ?? NSError(domain: "Cadence", code: 1) }
        guard found > 1 else { throw NSError(domain: "Cadence", code: 2) }
        deltasMS.sort()
        func percentile(_ p: Double) -> Double {
            guard !deltasMS.isEmpty else { return 0 }
            return deltasMS[max(0, Int(ceil(Double(deltasMS.count) * p)) - 1)]
        }
        let duration = try await asset.load(.duration).seconds
        let fps = Double(frames) / duration
        var report: [String: Any] = ["decodedFrames": frames, "framesWithPattern": found, "patternTicksBetweenFirstAndLast": elapsedTicks,
            "presentationIntervalsMS": ["sampleCount": deltasMS.count, "min": deltasMS.first ?? 0, "median": percentile(0.5),
                "p95": percentile(0.95), "p99": percentile(0.99), "max": deltasMS.last ?? 0,
                "over50ms": deltasMS.filter { $0 > 50 }.count, "over100ms": deltasMS.filter { $0 > 100 }.count],
            "totalMediaSeconds": duration, "actualAverageFPS": fps, "targetFPS": 30, "targetMinusActualFPS": 30 - fps,
            "duplicatePatternFrames": duplicated, "omittedPatternUpdates": skipped, "largestConsecutiveOmission": largestGap,
            "ambiguousTransitions": unknown, "omissionPercent": 100 * Double(skipped) / Double(max(1, elapsedTicks)),
            "meaning": "逐帧解码绿色条的位置，累计图案生成、系统采集和编码全链路遗漏的 30 Hz 时间格。画面渲染本身也可能跳过时间格。"]
        if let ffprobe = ["/opt/homebrew/bin/ffprobe", "/usr/local/bin/ffprobe"].first(where: { FileManager.default.isExecutableFile(atPath: $0) }) {
            let tool = Process(), pipe = Pipe()
            tool.executableURL = URL(fileURLWithPath: ffprobe)
            tool.arguments = ["-v", "error", "-select_streams", "v:0", "-count_frames", "-show_entries",
                "stream=codec_name,width,height,nb_read_frames,nb_frames,r_frame_rate,avg_frame_rate,duration:format=duration,size", "-of", "json", CommandLine.arguments[1]]
            tool.standardOutput = pipe
            try tool.run()
            let bytes = pipe.fileHandleForReading.readDataToEndOfFile()
            tool.waitUntilExit()
            guard tool.terminationStatus == 0, let probe = try JSONSerialization.jsonObject(with: bytes) as? [String: Any],
                  let streams = probe["streams"] as? [[String: Any]], let text = streams.first?["nb_read_frames"] as? String,
                  let decoded = Int(text) else {
                throw NSError(domain: "Cadence", code: 3, userInfo: [NSLocalizedDescriptionKey: "无法读取 ffprobe 的逐帧统计。"])
            }
            report["ffprobe"] = probe
            report["ffprobeFrameCountMatchesAVReader"] = decoded == frames
            report["ffprobeMinusAVReaderFrames"] = decoded - frames
        }
        let dest = URL(fileURLWithPath: CommandLine.arguments[2])
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: dest, options: .atomic)
    }

    static func barPosition(_ pixel: CVPixelBuffer) -> Int? {
        CVPixelBufferLockBaseAddress(pixel, .readOnly)
        defer { CVPixelBufferUnlockBaseAddress(pixel, .readOnly) }
        guard let base = CVPixelBufferGetBaseAddress(pixel) else { return nil }
        let width = CVPixelBufferGetWidth(pixel), height = CVPixelBufferGetHeight(pixel)
        // This row crosses the opaque bar while avoiding the text.
        let row = base.advanced(by: height * 5 / 9 * CVPixelBufferGetBytesPerRow(pixel)).assumingMemoryBound(to: UInt8.self)
        var first: Int?, last = 0
        for x in 0..<width {
            let p = row.advanced(by: 4 * x)
            if p[1] > 135, Int(p[1]) - Int(p[2]) > 65 {
                if first == nil { first = x }
                last = x
            }
        }
        guard let first, last - first > width / 14 else { return nil }
        return max(0, min(219, Int((Double(first) * 256 / Double(width)).rounded())))
    }
}
