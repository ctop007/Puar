import AVFoundation

/// Child process for the crash-recovery test. It deliberately leaves the current
/// writer open until the parent terminates it. Only synthesized blue frames enter it.
@main
enum InterruptedWriter {
    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let sink = RecordingSink(directory: directory)
        sink.resume(100)
        var pixel: CVPixelBuffer?
        let attrs = [kCVPixelBufferIOSurfacePropertiesKey: [:] as [String: Any]] as CFDictionary
        guard CVPixelBufferCreate(nil, 128, 72, kCVPixelFormatType_32BGRA, attrs, &pixel) == noErr, let pixel else { exit(2) }
        CVPixelBufferLockBaseAddress(pixel, [])
        if let address = CVPixelBufferGetBaseAddress(pixel) {
            let buffer = address.assumingMemoryBound(to: UInt32.self)
            for index in 0..<(CVPixelBufferGetBytesPerRow(pixel) * 72 / 4) { buffer[index] = 0xFF172BC8 }
        }
        CVPixelBufferUnlockBaseAddress(pixel, [])
        var format: CMVideoFormatDescription?
        guard CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pixel, formatDescriptionOut: &format) == noErr, let format else { exit(3) }
        sink.onError = { _ in exit(4) }
        for i in 0..<158 {
            let seconds = 100 + Double(i) / 10
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 10),
                                           presentationTimeStamp: CMTime(seconds: seconds, preferredTimescale: 60_000), decodeTimeStamp: .invalid)
            var sample: CMSampleBuffer?
            guard CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pixel, formatDescription: format,
                                                           sampleTiming: &timing, sampleBufferOut: &sample) == noErr, let sample else { exit(5) }
            sink.append(sample, feed: .video, now: seconds)
            Thread.sleep(forTimeInterval: 0.015)
        }
        try Data().write(to: directory.appendingPathComponent("fixture-ready"), options: .atomic)
        withExtendedLifetime(sink) { Thread.sleep(forTimeInterval: 25) }
    }
}
