import AppKit
import QuartzCore
import ScreenCaptureKit
import XCTest
@testable import Shoubian

@MainActor
final class CaptureWindowServerTests: XCTestCase {
    func testOriginalRegionOnEveryDisplayUsingOnlyOwnedWindows() async throws {
        guard let path = ProcessInfo.processInfo.environment["SHOUBIAN_D05_WINDOWSERVER"] else {
            throw XCTSkip("通过 script/verify_translation_windows.sh 运行仅含自有窗口的系统合成验收。")
        }
        guard CGPreflightScreenCaptureAccess() else { throw XCTSkip("XCTest 宿主没有既有录屏授权。") }
        let output = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        let screens = NSScreen.screens
        XCTAssertFalse(screens.isEmpty)
        var reports: [[String: Any]] = []
        for (index, screen) in screens.enumerated() {
            reports.append(try await verify(screen, index: index, output: output))
        }
        let report: [String: Any] = [
            "scope": "WindowServer / ScreenCaptureKit display plus explicit own-window whitelist, opaque synthetic paper, local window events",
            "hostPID": ProcessInfo.processInfo.processIdentifier, "screenCapturePreflight": true,
            "language": "40 lines of synthetic Chinese passed through same-language production overlay",
            "vision": "production Vision OCR on the captured synthetic Chinese and English paper",
            "screens": reports, "desktopOrOtherAppWindowsCaptured": false, "cursorIncluded": false
        ]
        try JSONSerialization.data(withJSONObject: report, options: [.prettyPrinted, .sortedKeys])
            .write(to: output.appendingPathComponent("windowserver.json"), options: .atomic)
    }

    private func verify(_ screen: NSScreen, index: Int, output: URL) async throws -> [String: Any] {
        let size = CGSize(width: 440, height: 260)
        let area = screen.visibleFrame
        let paperFrame = CGRect(x: floor(area.minX + 44), y: floor(area.minY + 40), width: size.width, height: size.height)
        let paper = NSPanel(contentRect: CGRect(origin: .zero, size: size), styleMask: [.borderless, .nonactivatingPanel],
                            backing: .buffered, defer: false, screen: screen)
        paper.isOpaque = true
        paper.backgroundColor = .white
        paper.hasShadow = false
        paper.ignoresMouseEvents = true
        paper.isReleasedWhenClosed = false
        paper.hidesOnDeactivate = false
        paper.level = .floating
        paper.contentView = SyntheticPaper(frame: CGRect(origin: .zero, size: size))
        paper.setFrame(paperFrame, display: true)
        paper.orderFrontRegardless()
        defer { paper.close() }
        XCTAssertEqual(paper.screen?.frame, screen.frame)
        XCTAssertEqual(paper.frame, paperFrame)
        XCTAssertFalse(paper.isKeyWindow)

        let displayID = try XCTUnwrap(screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber).uint32Value
        let localCrop = CGRect(x: paperFrame.minX - screen.frame.minX, y: screen.frame.maxY - paperFrame.maxY,
                               width: size.width, height: size.height)
        let scale = screen.backingScaleFactor
        let fractional = ProcessInfo.processInfo.environment["SHOUBIAN_HALF_POINT"] == "1"
        let offset: CGFloat = fractional ? 0.5 : 0
        let selectionView = RegionSelector(frame: CGRect(origin: .zero, size: size), backdrop: nil, scale: scale, direct: true)
        let gestureWindow = NSPanel(contentRect: paperFrame, styleMask: .borderless, backing: .buffered, defer: true)
        gestureWindow.isReleasedWhenClosed = false; gestureWindow.contentView = selectionView
        defer { gestureWindow.close() }
        let expected = CGRect(x: 62+offset, y: 52+offset, width: 242, height: 133)
        var dragged: CGRect?
        selectionView.onSelect = { rect, _ in dragged = rect }
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseDragged, .leftMouseUp] {
            let point = type == .leftMouseDown ? expected.origin : CGPoint(x: expected.maxX, y: expected.maxY)
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                windowNumber: gestureWindow.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: selectionView.mouseDown(with: event)
            case .leftMouseDragged: selectionView.mouseDragged(with: event)
            default: selectionView.mouseUp(with: event)
            }
        }
        let localSelection = try XCTUnwrap(dragged)
        XCTAssertEqual(localSelection, expected)
        let globalSelection = localSelection.offsetBy(dx: paperFrame.minX, dy: paperFrame.minY)
        // The native image has top-to-bottom pixel rows, while AppKit window coordinates grow upwards.
        let pixelSelection = CGRect(x: localSelection.minX * scale, y: (size.height - localSelection.maxY) * scale,
                                    width: localSelection.width * scale, height: localSelection.height * scale)
        let before = try await screenshot(displayID, crop: localCrop, scale: scale, windows: [paper])
        let recognized = try await CaptureOCR.recognize(before).map(\.text).joined(separator: " ").lowercased()
        guard recognized.contains("quiet garden"), recognized.contains("shore"),
              recognized.replacingOccurrences(of: " ", with: "").contains("海岸观察") else { throw Failure("合成纸张的中英文 Vision 识别未通过") }
        let control = CaptureController()
        defer { control.shutdown() }
        let crop = try XCTUnwrap(before.cropping(to: pixelSelection))
        let session = DesktopTranslation(image: crop)
        let paragraph = (1...40).map { "第\($0)行  潮水从海边慢慢退去。" }.joined(separator: "\n")
        session.translation.run([OCRBlock(text: paragraph, rect: CGRect(x: 0.03, y: 0.015, width: 0.94, height: 0.9))],
                                source: .chinese, target: .chinese)
        let overlay = control.presentTranslation(session, in: globalSelection, orderFront: false)
        // Route fixture events locally. A person using the desktop can click through the temporary windows.
        overlay.ignoresMouseEvents = true
        overlay.orderFrontRegardless()
        XCTAssertFalse(overlay.isKeyWindow)
        XCTAssertEqual(overlay.screen?.frame, screen.frame)
        if !fractional { XCTAssertEqual(overlay.frame, globalSelection) }
        let scroll = try await scroller(overlay.contentView, minimumHeight: localSelection.height * 3)
        let opened = try await screenshot(displayID, crop: localCrop, scale: scale, windows: [paper, overlay])
        let openDelta = try differences(before, opened, inside: pixelSelection)
        if fractional {
            let measure: [String: Any] = ["selectionFromMouseEvents": NSStringFromRect(globalSelection), "window": NSStringFromRect(overlay.frame),
                "scale": scale, "openChangedOutside": openDelta.outside, "openChangedInside": openDelta.inside]
            try JSONSerialization.data(withJSONObject: measure, options: [.prettyPrinted, .sortedKeys]).write(to: output.appendingPathComponent("fractional-display-\(index).json"))
        }
        guard openDelta.outside == 0, openDelta.inside > Int(pixelSelection.width * pixelSelection.height * 0.8) else {
            throw Failure("第 \(index + 1) 屏打开浮层后选区内变化 \(openDelta.inside)，选区外 \(openDelta.outside)")
        }
        scroll.contentView.scroll(to: CGPoint(x: 0, y: 150))
        scroll.reflectScrolledClipView(scroll.contentView)
        XCTAssertGreaterThan(scroll.contentView.bounds.minY, 100)
        if !fractional { XCTAssertEqual(overlay.frame, globalSelection) }
        let scrolled = try await screenshot(displayID, crop: localCrop, scale: scale, windows: [paper, overlay])
        let scrollDelta = try differences(opened, scrolled, inside: pixelSelection)
        guard scrollDelta.outside == 0, scrollDelta.inside > 100 else {
            throw Failure("第 \(index + 1) 屏滚动后选区内变化 \(scrollDelta.inside)，选区外 \(scrollDelta.outside)")
        }
        let overlayID = CGWindowID(overlay.windowNumber)
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            overlay.sendEvent(try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: 2, y: 37), modifierFlags: [],
                timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: overlay.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        }
        XCTAssertFalse(overlay.isVisible)
        XCTAssertNil(overlay.contentView)
        let closed = try await screenshot(displayID, crop: localCrop, scale: scale, windows: [paper], absent: [overlayID])
        let clickDelta = try differences(before, closed, inside: pixelSelection)
        XCTAssertEqual(clickDelta.inside + clickDelta.outside, 0)
        let again = DesktopTranslation(image: crop)
        again.translation.run([OCRBlock(text: paragraph, rect: CGRect(x: 0.03, y: 0.015, width: 0.94, height: 0.9))], source: .chinese, target: .chinese)
        let second = control.presentTranslation(again, in: globalSelection, orderFront: false)
        second.ignoresMouseEvents = true
        second.orderFrontRegardless()
        let secondID = CGWindowID(second.windowNumber)
        let reopened = try await screenshot(displayID, crop: localCrop, scale: scale, windows: [paper, second])
        let reopenDelta = try differences(before, reopened, inside: pixelSelection)
        XCTAssertEqual(reopenDelta.outside, 0)
        XCTAssertGreaterThan(reopenDelta.inside, Int(pixelSelection.width * pixelSelection.height * 0.8))
        let escape = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: second.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}", isARepeat: false, keyCode: 53))
        XCTAssertTrue(second.performKeyEquivalent(with: escape))
        XCTAssertFalse(second.isVisible)
        let escaped = try await screenshot(displayID, crop: localCrop, scale: scale, windows: [paper], absent: [secondID])
        let escapeDelta = try differences(before, escaped, inside: pixelSelection)
        XCTAssertEqual(escapeDelta.inside + escapeDelta.outside, 0)
        XCTAssertFalse(paper.isKeyWindow)
        if index == 0 {
            for (name, image) in [("paper", before), ("overlay", opened), ("scrolled", scrolled)] {
                try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]))
                    .write(to: output.appendingPathComponent("windowserver-\(name).png"), options: .atomic)
            }
        }
        return ["displayID": displayID, "screen": NSStringFromRect(screen.frame), "scale": scale,
                "paperWindowID": paper.windowNumber, "firstOverlayWindowID": overlayID, "secondOverlayWindowID": secondID,
                "sourceRectDisplayPoints": NSStringFromRect(localCrop), "selectionScreenPoints": NSStringFromRect(globalSelection),
                "pixelSize": [before.width, before.height], "openChangedInside": openDelta.inside, "openChangedOutside": openDelta.outside,
                "scrollChangedInside": scrollDelta.inside, "scrollChangedOutside": scrollDelta.outside,
                "afterClickChanged": clickDelta.inside + clickDelta.outside, "afterEscapeChanged": escapeDelta.inside + escapeDelta.outside,
                "syntheticEnglishRecognized": true, "syntheticChineseRecognized": true,
                "overlayBecameKey": overlay.isKeyWindow || second.isKeyWindow]
    }

    /// The sole screenshot path. Resolve a concrete display and validate every included window before capture.
    private func screenshot(_ displayID: CGDirectDisplayID, crop: CGRect, scale: CGFloat, windows: [NSWindow],
                            absent: Set<CGWindowID> = []) async throws -> CGImage {
        guard !windows.isEmpty, windows.count <= 2, windows.allSatisfy({ $0.windowNumber > 0 && $0.isVisible }) else {
            throw Failure("自有窗口白名单为空或包含不可见窗口")
        }
        for window in windows { window.contentView?.layoutSubtreeIfNeeded(); window.displayIfNeeded() }
        CATransaction.flush()
        try await Task.sleep(for: .milliseconds(100))
        let ids = Set(windows.map { CGWindowID($0.windowNumber) })
        let pid = ProcessInfo.processInfo.processIdentifier
        let deadline = Date().addingTimeInterval(3)
        while Date() < deadline {
            let metadata = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
            let display = try XCTUnwrap(metadata.displays.first { $0.displayID == displayID })
            let owned = metadata.windows.filter { $0.owningApplication?.processID == pid && $0.isOnScreen }
            let selected = owned.filter { ids.contains($0.windowID) }
            if Set(selected.map(\.windowID)) != ids || !absent.isDisjoint(with: owned.map(\.windowID)) {
                try await Task.sleep(for: .milliseconds(45)); continue
            }
            guard CGRect(origin: .zero, size: display.frame.size).contains(crop),
                  crop.size == CGSize(width: 440, height: 260) else { throw Failure("纸张裁剪区域无效") }
            let filter = SCContentFilter(display: display, including: selected)
            filter.includeMenuBar = false
            if #available(macOS 15.2, *) {
                guard Set(filter.includedWindows.map(\.windowID)) == ids else { throw Failure("过滤器窗口与白名单不一致") }
            }
            let config = SCStreamConfiguration()
            config.sourceRect = crop
            config.width = Int(crop.width * scale)
            config.height = Int(crop.height * scale)
            config.showsCursor = false
            config.showMouseClicks = false
            config.includeChildWindows = false
            config.capturesAudio = false
            config.captureMicrophone = false
            let result = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
            guard result.width == config.width, result.height == config.height else { throw Failure("截图尺寸错误") }
            return result
        }
        throw Failure("窗口服务器未在期限内发布预期的自有窗口")
    }

    private func scroller(_ root: NSView?, minimumHeight: CGFloat) async throws -> NSScrollView {
        func find(_ view: NSView) -> NSScrollView? {
            if let target = view as? NSScrollView, (target.documentView?.bounds.height ?? 0) > minimumHeight { return target }
            return view.subviews.lazy.compactMap { find($0) }.first
        }
        let view = try XCTUnwrap(root)
        for _ in 0..<80 {
            view.layoutSubtreeIfNeeded()
            if let scroll = find(view) { return scroll }
            try await Task.sleep(for: .milliseconds(25))
        }
        throw Failure("40 行样本未形成选区内滚动")
    }

    private func differences(_ a: CGImage, _ b: CGImage, inside area: CGRect) throws -> (inside: Int, outside: Int) {
        guard a.width == b.width, a.height == b.height else { throw Failure("比较图像尺寸不同") }
        func raster(_ image: CGImage) throws -> [UInt32] {
            var pixels = [UInt32](repeating: 0, count: image.width * image.height)
            try pixels.withUnsafeMutableBytes {
                let ctx = try XCTUnwrap(CGContext(data: $0.baseAddress, width: image.width, height: image.height,
                    bitsPerComponent: 8, bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
                ctx.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            return pixels
        }
        let left = try raster(a), right = try raster(b)
        var inside = 0, outside = 0
        for i in left.indices where left[i] != right[i] {
            if area.contains(CGPoint(x: Double(i % a.width) + 0.5, y: Double(i / a.width) + 0.5)) { inside += 1 }
            else { outside += 1 }
        }
        return (inside, outside)
    }

    private struct Failure: LocalizedError {
        let errorDescription: String?
        init(_ message: String) { errorDescription = message }
    }
}
