import AppKit
import AVFoundation
import ScreenCaptureKit

struct RecordingScope {
    let mode: RecordingMode
    let display: CGDirectDisplayID
    let region: CGRect?  // 使用显示器内的逻辑点坐标，原点在左上角。
    let window: CGWindowID?
    let systemSound: Bool
    let microphone: Bool
    let deviceID: String?
    var showClicks = true
    var showCursor = true

    var needsScreen: Bool { mode != .audio || systemSound }
    static func localRegion(_ global: CGRect, screen: CGRect) -> CGRect {
        let clipped = global.standardized.intersection(screen)
        guard !clipped.isNull else { return .zero }
        return CGRect(x: clipped.minX - screen.minX, y: screen.maxY - clipped.maxY, width: clipped.width, height: clipped.height)
    }
    static func controlFrame(size: CGSize, near target: CGRect, in visible: CGRect) -> CGRect? {
        guard size.width <= visible.width, size.height <= visible.height else { return nil }
        let x = min(max(target.maxX - size.width, visible.minX), visible.maxX - size.width)
        let y = min(max(target.maxY - size.height, visible.minY), visible.maxY - size.height)
        let origins = [CGPoint(x: x, y: target.minY - size.height - 8), CGPoint(x: x, y: target.maxY + 8),
                       CGPoint(x: target.maxX + 8, y: y), CGPoint(x: target.minX - size.width - 8, y: y)]
        return origins.lazy.map { CGRect(origin: $0, size: size) }.first { visible.contains($0) && !$0.intersects(target) }
    }
    static func videoDimensions(_ size: CGSize, scale: CGFloat) -> (Int, Int) {
        // 受支持的 Mac 上，H.264 编码器要求宽高为偶数。
        // 超宽屏和缩放的 Retina 屏幕还需限制在 4096 × 4096 的编码范围内。
        let ratio = min(scale, 4096 / max(1, max(size.width, size.height)))
        return (max(2, Int(size.width * ratio) / 2 * 2), max(2, Int(size.height * ratio) / 2 * 2))
    }
}

/// 录制控制器串行执行生命周期操作，音视频采集会话状态归 captureQueue 管理，
/// 样本与编码器状态归 queue 管理。
final class RecordingInput: NSObject, @unchecked Sendable, SCStreamOutput, SCStreamDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    private let queue = DispatchQueue(label: "shoubian.recording.samples", qos: .userInitiated)
    private let captureQueue = DispatchQueue(label: "shoubian.recording.microphone")
    private var stream: SCStream?
    private var microphoneSession: AVCaptureSession?
    private var notificationTokens: [NSObjectProtocol] = []
    private let sink: RecordingSink?
    private var meterTimes: [RecordingFeed: Double] = [:]
    private var accepting = true
    private var heartbeat: DispatchSourceTimer?
    private var unavailableSince: Double?
    private var lastVideo: (frame: CMSampleBuffer, received: Double)?
    let meter: (RecordingFeed, Double) -> Void
    let interrupted: (String) -> Void

    init(sink: RecordingSink?, meter: @escaping (RecordingFeed, Double) -> Void,
         interrupted: @escaping (String) -> Void) {
        self.sink = sink
        self.meter = meter
        self.interrupted = interrupted
        super.init()
        sink?.onError = { error in interrupted("写入中断：" + error.localizedDescription) }
    }

    static func selectedMicrophone(_ id: String) throws -> AVCaptureDevice {
        guard let device = AVCaptureDevice(uniqueID: id), device.isConnected, device.hasMediaType(.audio) else {
            throw RecordingProblem("所选麦克风已断开，请重新选择输入设备。")
        }
        return device
    }

    func start(_ scope: RecordingScope) async throws {
        if scope.needsScreen {
            if scope.microphone, let id = scope.deviceID { _ = try Self.selectedMicrophone(id) }
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let filter: SCContentFilter
            if scope.mode == .window {
                guard let target = content.windows.first(where: { $0.windowID == scope.window && $0.owningApplication?.processID != getpid() }) else {
                    throw RecordingProblem("所选窗口已关闭，请重新选择。")
                }
                filter = SCContentFilter(desktopIndependentWindow: target)
            } else {
                guard let display = content.displays.first(where: { $0.displayID == scope.display }) else {
                    throw RecordingProblem("显示器已断开，请重新选择。")
                }
                let selfApps = content.applications.filter { $0.processID == getpid() }
                filter = SCContentFilter(display: display, excludingApplications: selfApps, exceptingWindows: [])
            }
            let config = SCStreamConfiguration()
            var rect = filter.contentRect
            if scope.mode == .region {
                let bounds = CGRect(origin: .zero, size: filter.contentRect.size)
                guard let selected = scope.region, selected.width >= 2, selected.height >= 2, bounds.contains(selected) else { throw RecordingProblem("请重新框选录制范围。") }
                config.sourceRect = selected
                rect = selected
            }
            let (width, height) = RecordingScope.videoDimensions(rect.size, scale: CGFloat(filter.pointPixelScale))
            config.width = scope.mode == .audio ? 2 : width
            config.height = scope.mode == .audio ? 2 : height
            config.minimumFrameInterval = CMTime(value: 1, timescale: scope.mode == .audio ? 1 : 30)
            config.pixelFormat = kCVPixelFormatType_32BGRA
            config.showsCursor = scope.mode != .audio && scope.showCursor
            config.showMouseClicks = scope.mode != .audio && scope.showClicks
            config.queueDepth = 4
            config.capturesAudio = scope.systemSound
            config.excludesCurrentProcessAudio = true
            config.channelCount = 2
            config.sampleRate = 48_000
            config.captureMicrophone = scope.microphone
            config.microphoneCaptureDeviceID = scope.deviceID
            let stream = SCStream(filter: filter, configuration: config, delegate: self)
            if scope.mode != .audio { try stream.addStreamOutput(self, type: .screen, sampleHandlerQueue: queue) }
            if scope.systemSound { try stream.addStreamOutput(self, type: .audio, sampleHandlerQueue: queue) }
            if scope.microphone { try stream.addStreamOutput(self, type: .microphone, sampleHandlerQueue: queue) }
            self.stream = stream
            queue.sync { sink?.resume() }
            try await stream.startCapture()
            if scope.mode != .audio { queue.sync { beginStaticFrameHeartbeat() } }
        } else {
            guard scope.microphone else { throw RecordingProblem("请至少选择一个音源。") }
            try await startMicrophone(deviceID: scope.deviceID)
        }
    }

    private func startMicrophone(deviceID: String?) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            captureQueue.async { [self] in
                do {
                    let session = AVCaptureSession()
                    let device: AVCaptureDevice?
                    if let deviceID {
                        device = try Self.selectedMicrophone(deviceID)
                    } else { device = AVCaptureDevice.default(for: .audio) }
                    guard let device else { throw RecordingProblem("没有可用的麦克风。") }
                    let input = try AVCaptureDeviceInput(device: device)
                    let output = AVCaptureAudioDataOutput()
                    output.audioSettings = [AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMIsFloatKey: true, AVLinearPCMBitDepthKey: 32]
                    guard session.canAddInput(input), session.canAddOutput(output) else { throw RecordingProblem("无法打开所选麦克风。") }
                    session.addInput(input)
                    session.addOutput(output)
                    output.setSampleBufferDelegate(self, queue: queue)
                    let center = NotificationCenter.default
                    for name in [AVCaptureSession.runtimeErrorNotification, AVCaptureSession.wasInterruptedNotification, AVCaptureDevice.wasDisconnectedNotification] {
                        notificationTokens.append(center.addObserver(forName: name, object: name == AVCaptureDevice.wasDisconnectedNotification ? device : session, queue: nil) { [weak self] _ in
                            self?.interrupted("麦克风采集已中断。")
                        })
                    }
                    microphoneSession = session
                    queue.sync { sink?.resume() }
                    session.startRunning()
                    guard session.isRunning else { throw RecordingProblem("麦克风未能启动。") }
                    continuation.resume()
                } catch { continuation.resume(throwing: error) }
            }
        }
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        queue.async { [self] in
            guard accepting else { return }
            accepting = false
            heartbeat?.cancel(); heartbeat = nil
            lastVideo = nil
            sink?.pause()
            interrupted("屏幕采集已中断：" + error.localizedDescription)
        }
    }
    func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
        guard accepting else { return }
        switch type {
        case .screen:
            guard let metadata = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
                  let raw = metadata.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
            if status == .blank || status == .suspended {
                // 启动或切换桌面空间时，共享窗口可能短暂停止供帧。
                // 立即丢弃不可用的画面和声音，仅在来源持续不可用
                // 或流代理报告已停止时结束会话。
                if unavailableSince == nil {
                    unavailableSince = ProcessInfo.processInfo.systemUptime
                    sink?.pause()
                }
                lastVideo = nil
                return
            }
            guard status == .complete, sample.imageBuffer != nil else { return }
            if unavailableSince != nil {
                unavailableSince = nil
                sink?.resume()
            }
            lastVideo = (sample, ProcessInfo.processInfo.systemUptime)
            sink?.append(sample, feed: .video)
        case .audio: acceptAudio(sample, feed: .system)
        case .microphone: acceptAudio(sample, feed: .mic)
        @unknown default: break
        }
    }

    func captureOutput(_ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard accepting else { return }
        acceptAudio(sample, feed: .mic)
    }
    private func acceptAudio(_ sample: CMSampleBuffer, feed: RecordingFeed) {
        guard unavailableSince == nil else { return }
        sink?.append(sample, feed: feed)
        let now = ProcessInfo.processInfo.systemUptime
        guard now - (meterTimes[feed] ?? 0) > 0.08 else { return }
        meterTimes[feed] = now
        guard let format = sample.formatDescription.flatMap(CMAudioFormatDescriptionGetStreamBasicDescription)?.pointee,
              format.mFormatID == kAudioFormatLinearPCM else { return }
        let power = try? sample.withAudioBufferList { list, _ -> Double in
            var peak = 0.0
            for buffer in list {
                guard let bytes = buffer.mData else { continue }
                if format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 {
                    let floats = bytes.assumingMemoryBound(to: Float.self)
                    for i in stride(from: 0, to: Int(buffer.mDataByteSize) / 4, by: 4) { peak = max(peak, Double(abs(floats[i]))) }
                } else if format.mBitsPerChannel == 16 {
                    let ints = bytes.assumingMemoryBound(to: Int16.self)
                    for i in stride(from: 0, to: Int(buffer.mDataByteSize) / 2, by: 4) { peak = max(peak, abs(Double(ints[i])) / 32768) }
                }
            }
            return min(1, max(0, (20 * log10(max(peak, 0.001)) + 60) / 60))
        }
        if let power { meter(feed, power) }
    }
    private func beginStaticFrameHeartbeat() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 1, repeating: 1)
        timer.setEventHandler { [weak self] in
            guard let self, accepting else { return }
            let now = ProcessInfo.processInfo.systemUptime
            if let since = unavailableSince, now - since >= 8 {
                accepting = false
                interrupted("屏幕画面持续不可用，已保留收到的片段。")
                return
            }
            guard let lastVideo else { return }
            let gap = now - lastVideo.received
            guard gap >= 1 else { return }
            // 桌面画面静止时也要写入检查点，以便进程崩溃后恢复。
            let pts = lastVideo.frame.presentationTimeStamp + CMTime(seconds: gap, preferredTimescale: 60_000)
            var timing = CMSampleTimingInfo(duration: CMTime(value: 1, timescale: 30), presentationTimeStamp: pts, decodeTimeStamp: .invalid)
            var frame: CMSampleBuffer?
            if CMSampleBufferCreateCopyWithNewTiming(allocator: nil, sampleBuffer: lastVideo.frame, sampleTimingEntryCount: 1,
                                                     sampleTimingArray: &timing, sampleBufferOut: &frame) == noErr, let frame {
                sink?.append(frame, feed: .video, now: now)
            }
        }
        heartbeat = timer
        timer.resume()
    }
    func stop() async {
        queue.sync {
            accepting = false
            heartbeat?.cancel(); heartbeat = nil
            lastVideo = nil
            sink?.pause()
        }
        if let stream { try? await stream.stopCapture(); self.stream = nil }
        await withCheckedContinuation { continuation in
            captureQueue.async { [self] in
                for token in notificationTokens { NotificationCenter.default.removeObserver(token) }
                notificationTokens.removeAll()
                microphoneSession?.stopRunning()
                microphoneSession = nil
                continuation.resume()
            }
        }
        await sink?.wait()
    }
}
