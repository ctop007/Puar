import AppKit
import AVFoundation
import ScreenCaptureKit
import XCTest
@testable import Shoubian

final class RecordingHostTests: XCTestCase {
    @MainActor func testThirtyMinuteWindowAndInterruption() async throws {
        guard ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_HOST_SOAK"] == "1" else {
            throw XCTSkip("设置 SHOUBIAN_RECORDING_HOST_SOAK=1 可运行 30 分钟合成窗口录制。")
        }
        try await recordWindow(seconds: 1800, prefix: "soak")
    }

    @MainActor func testShortWindowAndInterruption() async throws {
        guard ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_HOST_SMOKE"] == "1" else {
            throw XCTSkip("设置 SHOUBIAN_RECORDING_HOST_SMOKE=1 可验证合成窗口实际录制和中断。")
        }
        try await recordWindow(seconds: 5, prefix: "window")
    }

    @MainActor private func recordWindow(seconds: Double, prefix: String) async throws {
        guard let folder = ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_EVIDENCE_DIR"] else { throw XCTSkip("需要指定录制证据目录。") }
        guard CGPreflightScreenCaptureAccess() else { throw XCTSkip("测试宿主没有屏幕录制授权。") }
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("shoubian-window-soak-" + UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: base) }
        let reportDir = URL(fileURLWithPath: folder)
        try fm.createDirectory(at: reportDir, withIntermediateDirectories: true)
        let appURL = base.appendingPathComponent("RecordingPattern.app")
        let contents = appURL.appendingPathComponent("Contents")
        let macos = contents.appendingPathComponent("MacOS")
        try fm.createDirectory(at: macos, withIntermediateDirectories: true)
        let plist: [String: Any] = ["CFBundleIdentifier": "com.shoubian.fixture.RecordingPattern." + UUID().uuidString, "CFBundleName": "Puar 录制测试图案",
            "CFBundleExecutable": "RecordingPattern", "CFBundlePackageType": "APPL", "LSUIElement": true]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0).write(to: contents.appendingPathComponent("Info.plist"))
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("RecordingHostFixture/Pattern.swift")
        try run("/usr/bin/xcrun", ["swiftc", "-swift-version", "5", "-parse-as-library", "-O", source.path, "-o", macos.appendingPathComponent("RecordingPattern").path])
        try run("/usr/bin/codesign", ["--force", "--sign", "-", appURL.path])
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.createsNewApplicationInstance = true
        config.arguments = prefix == "window" ? [base.path, "--click-target"] : [base.path]
        let helper = try await NSWorkspace.shared.openApplication(at: appURL, configuration: config)
        defer { if !helper.isTerminated { _ = helper.terminate() } }
        let marker = base.appendingPathComponent("window.json")
        for _ in 0..<80 where !fm.fileExists(atPath: marker.path) { try await Task.sleep(for: .milliseconds(100)) }
        let state = try JSONDecoder().decode([String: Int].self, from: Data(contentsOf: marker))
        let number = try XCTUnwrap(state["window"])
        XCTAssertEqual(state["pid"], Int(helper.processIdentifier))
        guard state["pid"] == Int(helper.processIdentifier), number > 0 else { throw RecordingProblem("无法验证测试窗口归属。") }
        if prefix == "window" {
            try await checkRegionCountdownAndSilentSave(window: CGWindowID(number), pid: helper.processIdentifier, base: base)
            try await checkLowDiskStopsAndRetainsWindow(number: CGWindowID(number), base: base, report: reportDir)
        }
        let draft = RecordingDraft(id: UUID(), created: Date(), mode: .window, systemSound: false, microphone: false)
        try draft.create(in: base)
        let sink = RecordingSink(directory: draft.directory(in: base))
        let stopNotice = SoakInterruption()
        let input = RecordingInput(sink: sink, meter: { _, _ in }, interrupted: { reason in stopNotice.set(reason) })
        let spec = RecordingScope(mode: .window, display: CGMainDisplayID(), region: nil, window: CGWindowID(number), systemSound: false, microphone: false, deviceID: nil)
        do {
            try await input.start(spec)
        } catch { await input.stop(); throw error }
        let start = ProcessInfo.processInfo.systemUptime
        var samples: [[String: Any]] = []
        var previous: Int64 = 0
        var lastSample = start
        while ProcessInfo.processInfo.systemUptime - start < seconds, stopNotice.value == nil {
            try await Task.sleep(for: .seconds(min(1, max(0.01, seconds - (ProcessInfo.processInfo.systemUptime - start)))))
            let now = ProcessInfo.processInfo.systemUptime
            if now - lastSample < min(30, seconds), now - start < seconds, stopNotice.value == nil { continue }
            lastSample = now
            let dir = draft.directory(in: base)
            let pieces = try fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey]).filter { $0.pathExtension == "mov" }
            let bytes = pieces.reduce(Int64.zero) { acc, url in acc + Int64((try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
            samples.append(["seconds": ProcessInfo.processInfo.systemUptime - start, "fragmentBytes": bytes, "newBytes": bytes - previous, "fragments": pieces.count])
            previous = bytes
            try JSONSerialization.data(withJSONObject: samples, options: [.prettyPrinted, .sortedKeys])
                .write(to: reportDir.appendingPathComponent(prefix + "-progress.json"), options: .atomic)
        }
        let elapsed = ProcessInfo.processInfo.systemUptime - start
        // Close the target process deliberately while capture is in progress.
        try Data().write(to: base.appendingPathComponent("exit"), options: .atomic)
        for _ in 0..<80 where stopNotice.value == nil { try await Task.sleep(for: .milliseconds(100)) }
        await input.stop()
        let saved = try await RecordingExport.save(draft, root: base, to: base.appendingPathComponent("soak.mp4"))
        if let keep = ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_KEEP_WINDOW_MP4"] {
            try fm.copyItem(at: saved.url, to: URL(fileURLWithPath: keep))
        }
        let asset = AVURLAsset(url: saved.url)
        let video = try await asset.loadTracks(withMediaType: .video)
        let audio = try await asset.loadTracks(withMediaType: .audio)
        XCTAssertTrue(audio.isEmpty)
        let track = try XCTUnwrap(video.first)
        let generator = AVAssetImageGenerator(asset: asset)
        let frame = try await generator.image(at: CMTime(seconds: max(0, saved.duration - 0.3), preferredTimescale: 600)).image
        XCTAssertGreaterThan(frame.width, 0)
        let reader = try AVAssetReader(asset: asset)
        let packets = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
        reader.add(packets)
        guard reader.startReading() else { throw reader.error! }
        var count = 0
        while let sample = packets.copyNextSampleBuffer() { count += sample.numSamples }
        guard reader.status == .completed else { throw reader.error ?? RecordingProblem("无法验证完整视频轨。") }
        let report: [String: Any] = ["scope": "仅测试窗口，256 × 144 pt，30 Hz 合成移动图案，系统声音与麦克风关闭",
            "elapsedWallSeconds": elapsed, "outputSeconds": saved.duration, "width": frame.width, "height": frame.height,
            "encodedSamples": count, "observedFPS": Double(count) / saved.duration, "nominalFPS": try await track.load(.nominalFrameRate),
            "isPlayable": try await asset.load(.isPlayable), "audioTracks": audio.count, "lastFrameDecoded": true,
            "skippedFragments": saved.skipped, "fragmentBytes": previous, "mp4Bytes": try saved.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0,
            "interruptionReported": stopNotice.value != nil, "interruption": stopNotice.value ?? "未收到系统中断通知"]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes])
            .write(to: reportDir.appendingPathComponent(prefix + "-result.json"), options: .atomic)
        let cadenceSource = source.deletingLastPathComponent().appendingPathComponent("Cadence.swift")
        let cadenceTool = base.appendingPathComponent("Cadence")
        try run("/usr/bin/xcrun", ["swiftc", "-swift-version", "5", "-parse-as-library", "-O", cadenceSource.path, "-o", cadenceTool.path])
        try run(cadenceTool.path, [saved.url.path, reportDir.appendingPathComponent(prefix + "-cadence.json").path])
        XCTAssertGreaterThanOrEqual(elapsed, seconds)
        XCTAssertEqual(saved.duration, elapsed, accuracy: 5)
        XCTAssertEqual(saved.skipped, 0)
        XCTAssertNotNil(stopNotice.value)
    }

    @MainActor private func checkRegionCountdownAndSilentSave(window: CGWindowID, pid: pid_t, base: URL) async throws {
        let primary = try XCTUnwrap(NSScreen.screens.first)
        var fixture: SCWindow?
        for _ in 0..<30 {
            let content = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            fixture = content.windows.first { $0.windowID == window && $0.owningApplication?.processID == pid }
            if fixture != nil { break }
            try await Task.sleep(for: .milliseconds(100))
        }
        let quartz = try XCTUnwrap(fixture, "测试窗口尚未出现在录制显示器上").frame
        let target = CGRect(x: quartz.minX, y: primary.frame.maxY - quartz.maxY,
                            width: quartz.width, height: quartz.height).insetBy(dx: 8, dy: 8)
        let screen = try XCTUnwrap(NSScreen.screens.first { $0.frame.contains(target) })
        let root = base.appendingPathComponent("fragments")
        let downloads = base.appendingPathComponent("Downloads")
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: false)
        let suite = "shoubian.region-smoke." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        prefs.set(false, forKey: "record.video.systemSound")
        prefs.set(false, forKey: "record.showCursor")
        let recorder = RecordingController(root: root, downloads: downloads, preferences: prefs)
        defer { recorder.shutdown(); prefs.removePersistentDomain(forName: suite) }
        func reach(_ stage: RecordingStage) async throws {
            for _ in 0..<250 where recorder.stage != stage { try await Task.sleep(for: .milliseconds(40)) }
            guard recorder.stage == stage else { throw RecordingProblem("录制状态为 \(recorder.stage)，预期 \(stage)。\(recorder.message ?? "")") }
        }
        let guideTitle = "录制范围"
        func visible(_ title: String) -> NSWindow? { NSApp.windows.first { $0.title == title && $0.isVisible } }
        var restored = false
        recorder.configureRecording(audio: false, selection: (screen, target)) { restored = true }
        try await reach(.countdown)
        XCTAssertEqual(recorder.remaining, 3)
        let countdown = try XCTUnwrap(visible(guideTitle) as? CapturePanel)
        countdown.cancelOperation(nil)
        try await reach(.setup)
        XCTAssertTrue(restored)
        XCTAssertNil(visible(guideTitle))
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

        let start = ProcessInfo.processInfo.systemUptime
        var digits = [Int]()
        let token = recorder.$remaining.sink { if $0 > 0 { digits.append($0) } }
        defer { token.cancel() }
        recorder.configureRecording(audio: false, selection: (screen, target))
        try await reach(.running)
        XCTAssertEqual(Array(digits.suffix(3)), [3, 2, 1])
        XCTAssertGreaterThanOrEqual(ProcessInfo.processInfo.systemUptime - start, 2.95)
        let border = try XCTUnwrap(visible(guideTitle))
        XCTAssertEqual(border.frame, target.integral)
        XCTAssertTrue(border.ignoresMouseEvents)
        let controls = try XCTUnwrap(visible("录屏"))
        XCTAssertFalse(controls.frame.intersects(target))
        let draft = try XCTUnwrap(recorder.selectedDraft)
        let original = Data("already in Downloads".utf8)
        let firstName = downloads.appendingPathComponent(draft.filename)
        try original.write(to: firstName)
        try await Task.sleep(for: .milliseconds(420))
        // Exercise the recorded click ring only inside the opaque, inert fixture.
        let point = CGPoint(x: quartz.maxX - 58, y: quartz.minY + 26)
        let canClick = CGPreflightPostEventAccess()
        if canClick {
            let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
            let front = windows.first {
                guard ($0[kCGWindowNumber as String] as? Int) != border.windowNumber,
                      let value = $0[kCGWindowBounds as String] as? NSDictionary else { return false }
                return CGRect(dictionaryRepresentation: value)?.contains(point) == true
            }
            let previous = CGEvent(source: nil)?.location
            let down = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point, mouseButton: .left))
            let up = try XCTUnwrap(CGEvent(mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point, mouseButton: .left))
            let unobscured = front?[kCGWindowNumber as String] as? CGWindowID == window
            func send(_ event: CGEvent) {
                if unobscured { event.post(tap: .cghidEventTap) }
                else { event.postToPid(pid) }
            }
            send(down)
            defer { send(up); if unobscured, let previous { CGWarpMouseCursorPosition(previous) } }
            try await Task.sleep(for: .milliseconds(280))
        }
        try await Task.sleep(for: .milliseconds(540))
        recorder.stop()
        XCTAssertNil(visible(guideTitle))
        XCTAssertNil(visible("录屏"))
        try await reach(.saved)
        XCTAssertNil(controls.attachedSheet)
        XCTAssertTrue(NSApp.windows.allSatisfy { !($0 is NSSavePanel && $0.isVisible) })
        let result = try XCTUnwrap(recorder.result)
        XCTAssertEqual(result.url.deletingLastPathComponent().standardizedFileURL.path, downloads.standardizedFileURL.path)
        XCTAssertNotEqual(result.url, firstName)
        XCTAssertEqual(try Data(contentsOf: firstName), original)
        let expected = RecordingScope.videoDimensions(target.size, scale: screen.backingScaleFactor)
        let asset = AVURLAsset(url: result.url)
        if let folder = ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_EVIDENCE_DIR"] {
            let copy = URL(fileURLWithPath: folder).appendingPathComponent("region.mp4")
            try Data(contentsOf: result.url).write(to: copy, options: .atomic)
        }
        let frame = try await AVAssetImageGenerator(asset: asset).image(at: .zero).image
        XCTAssertEqual(frame.width, expected.0)
        XCTAssertEqual(frame.height, expected.1)
        XCTAssertEqual(result.duration, canClick ? 1.24 : 0.96, accuracy: 0.5)
        XCTAssertTrue(RecordingDraft.recover(in: root).isEmpty)
    }

    @MainActor private func checkLowDiskStopsAndRetainsWindow(number: CGWindowID, base: URL, report: URL) async throws {
        let folder = base.appendingPathComponent("capacity-fixture")
        let threshold: Int64 = 64 * 1024 * 1024
        var bytes = threshold - 1
        let recorder = RecordingController(root: folder, availableBytes: { _ in bytes })
        defer { recorder.shutdown() }
        recorder.mode = .window; recorder.windowID = number
        recorder.systemSound = false; recorder.microphone = false
        func reach(_ stage: RecordingStage) async throws {
            for _ in 0..<180 where recorder.stage != stage { try await Task.sleep(for: .milliseconds(80)) }
            XCTAssertEqual(recorder.stage, stage, recorder.message ?? "")
            guard recorder.stage == stage else { throw RecordingProblem("录制控制器未到达待测状态。") }
        }
        recorder.start()
        try await reach(.setup)
        XCTAssertTrue(recorder.message?.contains("磁盘空间不足") == true)
        XCTAssertTrue(RecordingDraft.recover(in: folder).isEmpty)
        bytes = threshold
        recorder.start()
        try await reach(.running)
        try await Task.sleep(for: .milliseconds(600))
        recorder.pauseOrResume()
        try await reach(.paused)
        let frozen = recorder.seconds
        try await Task.sleep(for: .milliseconds(180))
        XCTAssertEqual(recorder.seconds, frozen, accuracy: 0.01)
        recorder.pauseOrResume()
        try await reach(.running)
        bytes = threshold - 1
        try await reach(.draft)
        XCTAssertTrue(recorder.message?.contains("磁盘空间不足") == true)
        let draft = try XCTUnwrap(recorder.selectedDraft)
        XCTAssertTrue(RecordingDraft.recover(in: folder).contains { $0.id == draft.id })
        let movie = try await RecordingExport.save(draft, root: folder, to: report.appendingPathComponent("low-space.mp4"))
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: movie.url))
        let frame = try await generator.image(at: .zero).image
        XCTAssertGreaterThan(frame.width, 0)
        let result: [String: Any] = ["capacityAtRefusalBytes":threshold-1, "capacityAtStartBytes":threshold,
            "source":"受控窗口，生产 ScreenCaptureKit 与录制控制器；注入剩余空间读数；两路声音均关闭",
            "startRefusedWithoutEmptyDraft":true, "pauseSeconds":frozen, "pausedTimerStable":true,
            "stoppedToRecoverableDraft":true, "decodedSeconds":movie.duration, "frameWidth":frame.width]
        try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted,.sortedKeys]).write(to: report.appendingPathComponent("low-space.json"))
        recorder.hide()
    }

    func testRecoveryAfterWriterProcessTerminates() async throws {
        guard ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_HOST_SMOKE"] == "1" else {
            throw XCTSkip("设置 SHOUBIAN_RECORDING_HOST_SMOKE=1 可验证录制进程异常退出恢复。")
        }
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent("shoubian-interrupt-" + UUID().uuidString)
        try fm.createDirectory(at: base, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: base) }
        let draft = RecordingDraft(id: UUID(), created: Date(), mode: .window, systemSound: false, microphone: false)
        try draft.create(in: base)
        let dir = draft.directory(in: base)
        let tests = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        let fixture = tests.appendingPathComponent("RecordingHostFixture/InterruptedWriter.swift")
        let media = tests.deletingLastPathComponent().appendingPathComponent("Sources/Shoubian/Recording/RecordingMedia.swift")
        let binary = base.appendingPathComponent("InterruptedWriter")
        try run("/usr/bin/xcrun", ["swiftc", "-O", "-swift-version", "5", "-parse-as-library", media.path, fixture.path, "-o", binary.path])
        let writer = Process()
        writer.executableURL = binary
        writer.arguments = [dir.path]
        try writer.run()
        defer { if writer.isRunning { writer.terminate(); writer.waitUntilExit() } }
        let ready = dir.appendingPathComponent("fixture-ready")
        for _ in 0..<160 where writer.isRunning && !fm.fileExists(atPath: ready.path) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertTrue(fm.fileExists(atPath: ready.path))
        guard writer.isRunning else { throw RecordingProblem("合成录制进程提前退出。") }
        writer.terminate()
        writer.waitUntilExit()
        let drafts = RecordingDraft.recover(in: base)
        XCTAssertEqual(drafts.map(\.id), [draft.id])
        let saved = try await RecordingExport.save(try XCTUnwrap(drafts.first), root: base, to: base.appendingPathComponent("recovered.mp4"))
        XCTAssertGreaterThan(saved.duration, 11.9)
        XCTAssertLessThan(saved.duration, 16.0)
        let asset = AVURLAsset(url: saved.url)
        let frame = try await AVAssetImageGenerator(asset: asset).image(at: CMTime(seconds: 11.8, preferredTimescale: 600)).image
        XCTAssertEqual(frame.width, 128); XCTAssertEqual(frame.height, 72)
        if let folder = ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_EVIDENCE_DIR"] {
            let report: [String: Any] = ["source": "独立进程中的生产 RecordingSink，纯合成蓝帧",
                "timeSentSeconds": 15.8, "closedGracefully": false, "terminationSignal": writer.terminationStatus,
                "recoveredSeconds": saved.duration, "unreadableFragments": saved.skipped, "frameDecodedAtSeconds": 11.8]
            let url = URL(fileURLWithPath: folder).appendingPathComponent("process-interruption.json")
            try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys]).write(to: url, options: .atomic)
        }
    }

    private func run(_ path: String, _ arguments: [String]) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: path)
        process.arguments = arguments
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw RecordingProblem("无法准备合成窗口。") }
    }
}

private final class SoakInterruption {
    private let lock = NSLock()
    private var reason: String?
    var value: String? { lock.withLock { reason } }
    func set(_ text: String) { lock.withLock { reason = text } }
}
