import AppKit
import SwiftUI
import Vision
import XCTest
@testable import Shoubian

final class RecordingLayoutTests: XCTestCase {
    @MainActor func testLargeSelectionKeepsStartAndCancelReachableOverFloatingWindows() async throws {
        _ = NSApplication.shared
        let capture = CaptureController()
        let suite = "shoubian.recording.large." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        prefs.set(false, forKey: "record.video.systemSound")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let recorder = RecordingController(root: root, preferences: prefs)
        recorder.chooseRegion = capture.chooseRecordingRegion
        recorder.cancelRegion = capture.cancelRecordingRegion
        defer {
            recorder.shutdown()
            capture.cancelRecordingRegion()
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        let screen = try XCTUnwrap(NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main)
        let fixture = NSPanel(contentRect: screen.frame, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        fixture.isReleasedWhenClosed = false
        fixture.backgroundColor = .darkGray
        fixture.level = .modalPanel
        fixture.orderFrontRegardless()
        defer { fixture.close() }
        var cancelled = false
        recorder.configureRecording(audio: false) { cancelled = true }
        let picker = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.contentView is RegionSelector })
        let selector = try XCTUnwrap(picker.contentView as? RegionSelector)
        let inset: CGFloat = 3
        let start = CGPoint(x: inset, y: inset)
        let end = CGPoint(x: picker.frame.width - inset, y: picker.frame.height - inset)
        func event(_ type: NSEvent.EventType, _ point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                              windowNumber: picker.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        selector.mouseDown(with: try event(.leftMouseDown, start))
        selector.mouseDragged(with: try event(.leftMouseDragged, end))
        selector.mouseUp(with: try event(.leftMouseUp, end))
        let panel = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "录屏" })
        XCTAssertEqual(panel.frame.width, 434, accuracy: 1)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(screen.visibleFrame.contains(panel.frame), "\(screen.visibleFrame) / \(panel.frame)")
        XCTAssertGreaterThan(try XCTUnwrap(recorder.region).width, screen.frame.width * 0.9)
        let view = try XCTUnwrap(panel.contentView)
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        let words = VNRecognizeTextRequest()
        words.recognitionLevel = .accurate
        words.recognitionLanguages = ["zh-Hans", "en-US"]
        try VNImageRequestHandler(cgImage: XCTUnwrap(image.cgImage)).perform([words])
        let startLabel = try XCTUnwrap(words.results?.first {
            $0.topCandidates(1).first?.string.replacingOccurrences(of: " ", with: "").contains("开始录屏") == true
        }, "面板应实际绘制开始录屏按钮").boundingBox
        let startPoint = CGPoint(x: startLabel.midX * panel.frame.width, y: startLabel.midY * panel.frame.height)
        let cancelPoint = CGPoint(x: panel.frame.width - 25, y: panel.frame.height - 27)
        func assertReachable(_ point: CGPoint) {
            let global = panel.convertPoint(toScreen: point)
            XCTAssertEqual(NSWindow.windowNumber(at: global, belowWindowWithWindowNumber: 0), panel.windowNumber,
                           "按钮 \(global)，面板 \(panel.frame)")
            XCTAssertNotNil(view.hitTest(point))
        }
        func click(_ point: CGPoint) throws {
            assertReachable(point)
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                panel.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: panel.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1)))
            }
        }
        assertReachable(startPoint)
        if let path = ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_LAYOUT_EVIDENCE"] {
            let directory = URL(fileURLWithPath: path)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:]))
                .write(to: directory.appendingPathComponent("large-selection-setup.png"))
        }
        try click(cancelPoint)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertTrue(cancelled)
        XCTAssertFalse(panel.isVisible)
        for display in NSScreen.screens {
            recorder.chooseRegion = { $0(display, display.frame) }
            recorder.configureRecording(audio: false)
            try await Task.sleep(for: .milliseconds(120))
            XCTAssertTrue(display.visibleFrame.contains(panel.frame))
            assertReachable(startPoint)
            assertReachable(cancelPoint)
            recorder.hide()
        }
        if CGPreflightScreenCaptureAccess() {
            recorder.chooseRegion = { $0(screen, screen.frame) }
            recorder.configureRecording(audio: false)
            try await Task.sleep(for: .milliseconds(120))
            try click(startPoint)
            for _ in 0..<30 where recorder.stage != .countdown { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertEqual(recorder.stage, .countdown)
            let guide = try XCTUnwrap(NSApp.windows.first { $0.isVisible && $0.title == "录制范围" })
            guide.cancelOperation(nil)
            for _ in 0..<30 where recorder.isRecording { try await Task.sleep(for: .milliseconds(20)) }
            XCTAssertFalse(recorder.isRecording)
        }
    }

    @MainActor func testControlsStayWithinAllScreenEdgesAndOffsetDisplays() {
        let origins = [CGPoint.zero, CGPoint(x: -1600, y: -300), CGPoint(x: 650, y: 900)]
        for origin in origins {
            let screen = CGRect(origin: origin, size: CGSize(width: 1600, height: 900))
            let visible = CGRect(x: screen.minX + 64, y: screen.minY + 48, width: screen.width - 64, height: screen.height - 76)
            let corners = [CGPoint(x: visible.minX, y: visible.minY), CGPoint(x: visible.maxX - 180, y: visible.minY),
                           CGPoint(x: visible.minX, y: visible.maxY - 120), CGPoint(x: visible.maxX - 180, y: visible.maxY - 120)]
            let regions = [screen, screen.insetBy(dx: 3, dy: 3)] + corners.map { CGRect(origin: $0, size: CGSize(width: 180, height: 120)) }
            for size in [CGSize(width: 434, height: 165), CGSize(width: 252, height: 42)] {
                for region in regions {
                    let frame = RecordingGuide.controlsFrame(size: size, target: region, visible: visible)
                    XCTAssertEqual(frame.size, size)
                    XCTAssertTrue(visible.contains(frame))
                }
            }
        }
    }

    @MainActor func testBothLaunchersSelectFirstAndCancelBackToTheCaller() throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let box = CGRect(x: screen.frame.midX - 220, y: screen.frame.midY, width: 440, height: 180)
        let suite = "shoubian.recording.flow." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let model = RecordingController(root: root, preferences: prefs)
        defer { model.shutdown(); prefs.removePersistentDomain(forName: suite) }
        var selectCalls = 0
        var select: ((NSScreen?, CGRect?) -> Void)?
        model.chooseRegion = {
            selectCalls += 1
            select = $0
        }

        // 录屏需要先划屏框选区域，再弹出录屏面板。
        func controls(_ title: String) -> NSWindow? { NSApp.windows.first { $0.isVisible && $0.title == title } }
        var videoCancelled = false
        model.configureRecording(audio: false) { videoCancelled = true }
        XCTAssertEqual(selectCalls, 1)
        XCTAssertNil(controls("录屏"))
        try XCTUnwrap(select)(screen, box)
        XCTAssertEqual(model.mode, .region)
        XCTAssertEqual(model.region, RecordingScope.localRegion(box, screen: screen.frame))
        let videoPanel = try XCTUnwrap(controls("录屏"))
        XCTAssertLessThan(videoPanel.frame.maxY, box.minY)
        model.hide()
        XCTAssertTrue(videoCancelled)
        XCTAssertNil(controls("录屏"))
        XCTAssertFalse(NSApp.windows.contains { $0.isVisible && $0.title == "录制范围" })

        // 录音不应触发划屏选区，应直接弹出录音控制面板且不显示全屏录制范围遮罩。
        var audioCancelled = false
        model.configureRecording(audio: true) { audioCancelled = true }
        XCTAssertEqual(selectCalls, 1, "录音不应调用划屏选区")
        XCTAssertEqual(model.mode, .audio)
        XCTAssertNil(model.region)
        XCTAssertNotNil(controls("录音"))
        XCTAssertFalse(NSApp.windows.contains { $0.isVisible && $0.title == "录制范围" })
        model.microphone = false; model.systemSound = false; model.start()
        XCTAssertEqual(model.message, "请至少选择一个音源。")
        model.hide()
        XCTAssertTrue(audioCancelled)
        XCTAssertNil(controls("录音"))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
    }

    @MainActor func testAudioShortcutStopsDuringCountdownWithoutRegionPicker() async throws {
        let suite = "shoubian.recording.shortcut." + UUID().uuidString
        let prefs = try XCTUnwrap(UserDefaults(suiteName: suite))
        prefs.set(false, forKey: "record.audio.systemSound")
        prefs.set(false, forKey: "record.audio.microphone")
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let downloads = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: downloads, withIntermediateDirectories: true)
        let model = RecordingController(root: root, downloads: downloads, preferences: prefs)
        defer {
            model.shutdown()
            prefs.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
            try? FileManager.default.removeItem(at: downloads)
        }
        var regionCalled = false
        model.chooseRegion = { _ in regionCalled = true }
        model.configureRecording(audio: true)
        XCTAssertFalse(regionCalled)
        XCTAssertEqual(model.mode, .audio)
        XCTAssertEqual(model.defaultSaveFolder, downloads.path)
        model.hide()
    }

    /// The input picker, permission recovery actions, and primary button should all be readable.
    /// The test renders its own native view offscreen and never opens a recording device.
    @MainActor func testNativeRecordingControlsRemainVisibleWithPermissionMessageAndRecoveredDraft() async throws {
        let directory = ProcessInfo.processInfo.environment["SHOUBIAN_RECORDING_LAYOUT_EVIDENCE"].map { URL(fileURLWithPath: $0) }
        if let directory { try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true) }
        _ = NSApplication.shared
        let bounds = CGRect(x: 0, y: 0, width: 434, height: 240)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
            let model = RecordingController(root: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString))
            model.mode = .region
            model.region = CGRect(x: 0, y: 0, width: 512, height: 320)
            model.microphone = true
            model.systemSound = true

            let window = NSWindow(contentRect: bounds, styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            defer { window.close() }
            window.appearance = NSAppearance(named: appearance)
            let view = NSHostingView(rootView: RecordingView(model: model).background(Color(nsColor: .windowBackgroundColor)))
            window.contentView = view
            window.setContentSize(bounds.size)

            for state in ["setup", "mic-permission", "screen-permission", "audio", "recovery"] {
                let expected: [String]
                switch state {
                case "mic-permission":
                    model.permission = "mic"
                    model.message = "需要麦克风权限才能采集输入声音。"
                    expected = ["关闭麦克风", "开始录屏"]
                case "screen-permission":
                    model.permission = "screen"
                    model.message = "需要屏幕录制权限才能采集画面或系统声音。"
                    expected = ["改为仅麦克风录音", "开始录屏"]
                case "recovery":
                    let date = Date(timeIntervalSince1970: 1_795_000_000)
                    model.openDraft(RecordingDraft(id: UUID(), created: date, mode: .window, systemSound: false, microphone: false))
                    model.message = "屏幕采集已中断，已保留收到的片段。"
                    expected = ["未保存", "稍后处理", "选择保存位置"]
                case "audio":
                    model.permission = nil; model.message = nil; model.mode = .audio
                    expected = ["麦克风", "倒计时", "系统声音", "开始录音"]
                default:
                    expected = ["系统声音", "点击效果", "开始录屏"]
                }
                for _ in 0..<4 {
                    view.layoutSubtreeIfNeeded()
                    view.displayIfNeeded()
                    try await Task.sleep(for: .milliseconds(20))
                }
                XCTAssertFalse(window.isVisible)
                let expectedWidth: CGFloat = state == "recovery" ? 370 : state == "audio" ? 330 : 434
                XCTAssertEqual(view.bounds.width, expectedWidth, accuracy: 1)
                let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
                view.cacheDisplay(in: view.bounds, to: image)
                if let directory {
                    let png = try XCTUnwrap(image.representation(using: .png, properties: [:]))
                    try png.write(to: directory.appendingPathComponent(state + "-" + name + ".png"), options: .atomic)
                }
                let text = try Self.recognizeChinese(XCTUnwrap(image.cgImage))
                for phrase in expected { XCTAssertTrue(text.contains(phrase), "\(state) \(name) · \(text)") }
            }
        }
    }

    private static func recognizeChinese(_ image: CGImage) throws -> String {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = ["zh-Hans", "en-US"]
        try VNImageRequestHandler(cgImage: image).perform([request])
        return (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }
            .joined().replacingOccurrences(of: " ", with: "")
    }
}
