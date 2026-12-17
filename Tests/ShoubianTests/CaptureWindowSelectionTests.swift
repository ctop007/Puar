import AppKit
import XCTest
@testable import Shoubian

@MainActor
final class CaptureWindowSelectionTests: XCTestCase {
    private let front = CGRect(x: 110, y: 95, width: 185, height: 140)
    private let rear = CGRect(x: 55, y: 40, width: 240, height: 165)

    func testExternalDisplayClipsAndConvertsQuartzBoundsInFrontToBackOrder() {
        let display = CGRect(x: -1200, y: -200, width: 1200, height: 800)
        let candidates = [
            CGRect(x: -1270, y: -245, width: 220, height: 155),
            CGRect(x: -1100, y: 155, width: 250, height: 180),
            CGRect(x: -40, y: 510, width: 160, height: 180),
            CGRect(x: 40, y: 210, width: 100, height: 150)
        ]
        XCTAssertEqual(CaptureWindowFrames.local(candidates, on: display), [
            CGRect(x: 0, y: 690, width: 150, height: 110),
            CGRect(x: 100, y: 265, width: 250, height: 180),
            CGRect(x: 1160, y: 0, width: 40, height: 90)
        ])
    }

    private func fixture(direct: Bool = false) -> (NSPanel, RegionSelector) {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 640, height: 450)
        let image = NSImage(size: frame.size, flipped: false) { area in
            NSColor.white.setFill(); area.fill(); return true
        }
        let view = RegionSelector(frame: frame, backdrop: image, scale: 2, direct: direct, windowFrames: [front, rear])
        let window = NSPanel(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = view
        return (window, view)
    }

    private func send(_ type: NSEvent.EventType, at point: CGPoint, to view: RegionSelector, count: Int = 1) throws {
        let window = try XCTUnwrap(view.window)
        let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
            eventNumber: 1, clickCount: count, pressure: 1))
        switch type {
        case .mouseMoved: view.mouseMoved(with: event)
        case .leftMouseDown: view.mouseDown(with: event)
        case .leftMouseDragged: view.mouseDragged(with: event)
        case .leftMouseUp: view.mouseUp(with: event)
        default: XCTFail("Unsupported test event")
        }
    }

    func testScreenshotAndRecordingDimFirstFrameAndLeaveSelectionClear() throws {
        for recording in [false, true] {
            let (window, screenshot) = fixture()
            defer { window.close() }
            let view = recording ? RegionSelector(frame: screenshot.bounds, backdrop: nil, scale: 2, direct: true) : screenshot
            window.contentView = view
            func sample() throws -> NSBitmapImageRep {
                let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 640, pixelsHigh: 450,
                    bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
                NSGraphicsContext.saveGraphicsState()
                defer { NSGraphicsContext.restoreGraphicsState() }
                NSGraphicsContext.current = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
                NSColor.white.setFill()
                view.bounds.fill()
                view.draw(view.bounds)
                return bitmap
            }
            let initial = try sample()
            let brightness = try XCTUnwrap(initial.colorAt(x: 320, y: 225)).redComponent
            XCTAssertEqual(brightness, 0.70, accuracy: 0.03)
            try send(.leftMouseDown, at: CGPoint(x: 200, y: 100), to: view)
            try send(.leftMouseDragged, at: CGPoint(x: 440, y: 350), to: view)
            let selected = try sample()
            XCTAssertEqual(try XCTUnwrap(selected.colorAt(x: 320, y: 225)).redComponent, 1, accuracy: 0.01)
            XCTAssertLessThan(try XCTUnwrap(selected.colorAt(x: 10, y: 10)).redComponent, brightness)
        }
    }

    func testHoverChangesWithFrontWindowAndClickCommitsToToolbarAndCopy() throws {
        let (window, view) = fixture()
        defer { window.close() }
        let overlap = CGPoint(x: 180, y: 150)
        let empty = CGPoint(x: 390, y: 370)
        try send(.mouseMoved, at: overlap, to: view)
        XCTAssertEqual(view.hoveredWindow, front)
        try send(.mouseMoved, at: rear.origin.offsetBy(dx: 8, dy: 8), to: view)
        XCTAssertEqual(view.hoveredWindow, rear)
        try send(.mouseMoved, at: empty, to: view)
        XCTAssertNil(view.hoveredWindow)
        XCTAssertTrue(view.selection.isEmpty)
        XCTAssertFalse(view.subviews.contains { $0 is RegionToolbar })
        try send(.leftMouseDown, at: empty, to: view)
        try send(.leftMouseUp, at: empty, to: view)
        XCTAssertTrue(view.selection.isEmpty)
        try send(.leftMouseDown, at: overlap, to: view)
        try send(.leftMouseUp, at: overlap.offsetBy(dx: 2, dy: 1), to: view)
        XCTAssertEqual(view.selection, front)
        XCTAssertNil(view.hoveredWindow)
        XCTAssertTrue(view.subviews.contains { $0 is RegionToolbar })
        var copied: CGRect?
        view.onSelect = { rect, action in
            XCTAssertEqual(action, .copy)
            copied = rect
        }
        try send(.leftMouseDown, at: overlap, to: view, count: 2)
        XCTAssertEqual(copied, front)
    }

    func testDragStartsAtMouseDownAndReversingDoesNotSnapBackToWindow() throws {
        let (window, view) = fixture()
        defer { window.close() }
        let start = CGPoint(x: 180, y: 150)
        let end = CGPoint(x: 430, y: 360)
        try send(.leftMouseDown, at: start, to: view)
        try send(.leftMouseDragged, at: end, to: view)
        XCTAssertNil(view.hoveredWindow)
        try send(.leftMouseUp, at: end, to: view)
        XCTAssertEqual(view.selection, CGRect(x: 180, y: 150, width: 250, height: 210))
        view.escape()
        try send(.mouseMoved, at: start, to: view)
        XCTAssertEqual(view.hoveredWindow, front)
        try send(.leftMouseDown, at: start, to: view)
        try send(.leftMouseDragged, at: end, to: view)
        try send(.leftMouseUp, at: start, to: view)
        XCTAssertTrue(view.selection.isEmpty)
        XCTAssertFalse(view.subviews.contains { $0 is RegionToolbar })
    }

    func testDirectRegionToolsKeepManualSelection() throws {
        let (window, view) = fixture(direct: true)
        defer { window.close() }
        let point = CGPoint(x: 180, y: 150)
        try send(.mouseMoved, at: point, to: view)
        try send(.leftMouseDown, at: point, to: view)
        try send(.leftMouseUp, at: point, to: view)
        XCTAssertNil(view.hoveredWindow)
        XCTAssertTrue(view.selection.isEmpty)
    }

    func testWindowServerDetectsOwnedOverlappingWindowsOnEveryDisplay() async throws {
        guard ProcessInfo.processInfo.environment["PUAR_VERIFY_WINDOW_PICK"] == "1" else {
            throw XCTSkip("Set PUAR_VERIFY_WINDOW_PICK=1 to exercise the current displays.")
        }
        _ = NSApplication.shared
        guard CGPreflightScreenCaptureAccess() else { throw XCTSkip("Screen capture requires prior permission on this host.") }
        let screens = NSScreen.screens
        XCTAssertFalse(screens.isEmpty)
        var fixtures: [NSPanel] = []
        let colors = [NSColor(srgbRed: 0.17, green: 0.35, blue: 0.80, alpha: 1),
                      NSColor(srgbRed: 0.66, green: 0.22, blue: 0.42, alpha: 1)]
        defer { fixtures.forEach { $0.close() } }
        for (index, screen) in screens.enumerated() {
            for rect in [rear, front] {
                let paper = NSPanel(contentRect: CGRect(origin: .zero, size: rect.size),
                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
                paper.isReleasedWhenClosed = false
                paper.hidesOnDeactivate = false
                paper.level = .floating
                paper.isOpaque = true
                paper.backgroundColor = rect == front ? colors[index % colors.count] : .systemOrange
                paper.setFrame(rect.offsetBy(dx: screen.frame.minX, dy: screen.frame.minY), display: true)
                paper.orderFrontRegardless()
                fixtures.append(paper)
            }
        }
        try await Task.sleep(for: .milliseconds(150))
        var referenceColors: [NSColor] = []
        for (index, screen) in screens.enumerated() {
            let native = try await ScreenSnapshot.take(try XCTUnwrap(screen.captureDisplayID))
            let paper = CaptureGeometry.pixelRect(front, displaySize: screen.frame.size,
                imageSize: CGSize(width: native.width, height: native.height))
            let center = CGRect(x: floor(paper.midX), y: floor(paper.midY), width: 1, height: 1)
            let pixel = try XCTUnwrap(native.cropping(to: center))
            let color = try XCTUnwrap(NSBitmapImageRep(cgImage: pixel).colorAt(x: 0, y: 0)?.usingColorSpace(.sRGB))
            if index.isMultiple(of: 2) { XCTAssertGreaterThan(color.blueComponent, color.redComponent) }
            else { XCTAssertGreaterThan(color.redComponent, color.blueComponent) }
            referenceColors.append(color)
        }
        let board = NSPasteboard.withUniqueName()
        let capture = CaptureController(pasteboard: board)
        defer { capture.shutdown(); board.releaseGlobally() }
        capture.startCapture()
        var panels: [CapturePanel] = []
        let deadline = ContinuousClock.now + .seconds(6)
        while ContinuousClock.now < deadline {
            panels = NSApp.windows.compactMap { $0 as? CapturePanel }.filter { $0.isVisible && $0.contentView is RegionSelector }
            if panels.count == screens.count { break }
            try await Task.sleep(for: .milliseconds(50))
        }
        XCTAssertEqual(panels.count, screens.count)
        for (index, screen) in screens.enumerated() {
            let window = try XCTUnwrap(panels.first { $0.frame == screen.frame })
            let view = try XCTUnwrap(window.contentView as? RegionSelector)
            let exposed = rear.origin.offsetBy(dx: 12, dy: 12)
            let overlap = CGPoint(x: 160, y: 155)
            try send(.mouseMoved, at: exposed, to: view)
            XCTAssertEqual(view.hoveredWindow, rear)
            try send(.mouseMoved, at: overlap, to: view)
            XCTAssertEqual(view.hoveredWindow, front)
            try send(.leftMouseDown, at: overlap, to: view)
            try send(.leftMouseUp, at: overlap, to: view)
            XCTAssertEqual(view.selection, front)
            XCTAssertTrue(panels.filter { $0 !== window }.allSatisfy { !$0.isVisible })
            let cropped = try XCTUnwrap(view.finalImage(in: view.selection))
            XCTAssertEqual(cropped.width, Int(front.width * view.scale))
            XCTAssertEqual(cropped.height, Int(front.height * view.scale))
            let sample = try XCTUnwrap(NSBitmapImageRep(cgImage: cropped)
                .colorAt(x: cropped.width / 2, y: cropped.height / 2)?.usingColorSpace(.sRGB))
            let expected = referenceColors[index]
            XCTAssertEqual(sample.redComponent, expected.redComponent, accuracy: 1 / 255)
            XCTAssertEqual(sample.greenComponent, expected.greenComponent, accuracy: 1 / 255)
            XCTAssertEqual(sample.blueComponent, expected.blueComponent, accuracy: 1 / 255)
            view.escape()
            XCTAssertTrue(panels.allSatisfy(\.isVisible))
            if index == screens.count - 1 {
                try send(.leftMouseDown, at: overlap, to: view)
                try send(.leftMouseUp, at: overlap, to: view)
                try send(.leftMouseDown, at: overlap, to: view, count: 2)
                XCTAssertFalse(panels.contains(where: \.isVisible))
                let png = try XCTUnwrap(board.data(forType: .png))
                let copied = try XCTUnwrap(NSBitmapImageRep(data: png))
                XCTAssertEqual(copied.pixelsWide, cropped.width)
                XCTAssertEqual(copied.pixelsHigh, cropped.height)
            }
        }
        print("WindowServer verified overlap, click, cropped pixels and reset across \(screens.count) displays.")
    }
}

private extension CGPoint {
    func offsetBy(dx: CGFloat, dy: CGFloat) -> CGPoint { CGPoint(x: x + dx, y: y + dy) }
}
