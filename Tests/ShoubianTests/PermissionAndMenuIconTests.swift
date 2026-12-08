import AppKit
import SwiftUI
import XCTest
@testable import Shoubian

final class PermissionAndMenuIconTests: XCTestCase {
    @MainActor func testOpenPermissionPageTracksGrantAndRevocationWithoutReopening() async throws {
        _ = NSApplication.shared
        let panel = NSPanel(contentRect: NSRect(x: 10, y: 100, width: 480, height: 220),
                            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isReleasedWhenClosed = false
        defer { panel.close() }
        var actual = PermissionState(screen: true, microphone: .denied, accessibility: false)
        var samples = 0
        let view = NSHostingView(rootView: PermissionSettings(window: { [weak panel] in panel }, read: {
            samples += 1
            return actual
        }).padding().background(Color.white))
        panel.contentView = view
        panel.orderFrontRegardless()

        func nextFrame() async throws -> Data {
            let previous = samples
            let clock = ContinuousClock()
            let deadline = clock.now + .seconds(4)
            while samples == previous, clock.now < deadline {
                try await Task.sleep(for: .milliseconds(25))
            }
            XCTAssertGreaterThan(samples, previous)
            try await Task.sleep(for: .milliseconds(60))
            view.layoutSubtreeIfNeeded()
            let bitmap = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
            view.cacheDisplay(in: view.bounds, to: bitmap)
            return try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
        }
        let denied = try await nextFrame()
        actual.accessibility = true
        let granted = try await nextFrame()
        actual.accessibility = false
        let revoked = try await nextFrame()
        XCTAssertNotEqual(denied, granted)
        XCTAssertEqual(denied, revoked)
    }

    @MainActor func testMenuPaperHasTransparentBackgroundAndFoldContrastAtBothScales() throws {
        let paper = MenuBarIcon.paper
        XCTAssertTrue(paper.isTemplate)
        for scale in [1, 2] {
            let width = Int(paper.size.width) * scale, height = Int(paper.size.height) * scale
            let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: width,
                pixelsHigh: height, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true,
                isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            bitmap.size = paper.size
            NSGraphicsContext.saveGraphicsState()
            NSGraphicsContext.current = try XCTUnwrap(NSGraphicsContext(bitmapImageRep: bitmap))
            paper.draw(in: CGRect(origin: .zero, size: paper.size))
            NSGraphicsContext.restoreGraphicsState()
            let alphas = (0..<height).flatMap { y in (0..<width).compactMap { x in bitmap.colorAt(x: x, y: y)?.alphaComponent } }
            XCTAssertGreaterThan(alphas.filter { $0 > 0.95 }.count, 12 * scale * scale)
            XCTAssertGreaterThan(alphas.filter { (0.5...0.83).contains($0) }.count, 12 * scale * scale)
            XCTAssertGreaterThan(alphas.filter { $0 == 0 }.count, width * height / 3)
        }
    }
}
