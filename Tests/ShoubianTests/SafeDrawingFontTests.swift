import AppKit
import ObjectiveC
import XCTest
@testable import Shoubian

final class SafeDrawingFontTests: XCTestCase {
    private func withNilMonospacedSystemFont<T>(_ body: () throws -> T) rethrows -> T {
        SafeDrawingFont.clearCache()
        defer { SafeDrawingFont.clearCache() }
        let selector = #selector(NSFont.monospacedSystemFont(ofSize:weight:))
        guard let meta: AnyClass = object_getClass(NSFont.self),
              let method = class_getInstanceMethod(meta, selector) else {
            return try body()
        }
        let original = method_getImplementation(method)
        let nilBlock: @convention(block) (AnyObject, CGFloat, NSFont.Weight) -> AnyObject? = { _, _, _ in nil }
        method_setImplementation(method, imp_implementationWithBlock(nilBlock))
        defer { method_setImplementation(method, original) }
        return try body()
    }

    func testMonospacedFontFallsBackWhenSystemFactoryReturnsNil() throws {
        let fallback = withNilMonospacedSystemFont {
            SafeDrawingFont.monospacedSystem(ofSize: 9.5, weight: .regular)
        }
        XCTAssertNotNil(fallback)

        // 恢复系统实现后应重新拿到首选等宽系统字体并命中缓存。
        let first = try XCTUnwrap(SafeDrawingFont.monospacedSystem(ofSize: 9.5, weight: .regular))
        let second = try XCTUnwrap(SafeDrawingFont.monospacedSystem(ofSize: 9.5, weight: .regular))
        XCTAssertTrue(first === second)
    }

    func testAttributesOmitNilFontAndDrawSafely() {
        let attrs = SafeDrawingFont.attributes(font: nil, foregroundColor: NSColor(white: 0.86, alpha: 1))
        XCTAssertNil(attrs[.font])
        XCTAssertNotNil(attrs[.foregroundColor])

        let image = NSImage(size: NSSize(width: 160, height: 48))
        image.lockFocus()
        ("(1234, 567)" as NSString).draw(at: CGPoint(x: 9, y: 5), withAttributes: attrs)
        image.unlockFocus()
    }

    @MainActor
    func testPixelLoupeDrawsWithoutCrashWhenMonospacedFontReturnsNil() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 320, height: 240)
        guard let ctx = CGContext(
            data: nil, width: 640, height: 480, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGBitmapInfo.byteOrder32Big.rawValue | CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            XCTFail("无法创建测试位图")
            return
        }
        ctx.setFillColor(NSColor(srgbRed: 0.2, green: 0.6, blue: 0.4, alpha: 1).cgColor)
        ctx.fill(CGRect(x: 0, y: 0, width: 640, height: 480))
        let cgImage = try XCTUnwrap(ctx.makeImage())
        let backdrop = NSImage(cgImage: cgImage, size: frame.size)

        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        let selector = RegionSelector(frame: frame, backdrop: backdrop, scale: 2, direct: false)
        window.contentView = selector
        window.orderFront(nil)
        defer { window.orderOut(nil); window.close() }

        try withNilMonospacedSystemFont {
            let move = try XCTUnwrap(NSEvent.mouseEvent(
                with: .mouseMoved, location: CGPoint(x: 120, y: 110), modifierFlags: [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil,
                eventNumber: 1, clickCount: 0, pressure: 0
            ))
            selector.mouseMoved(with: move)

            let loupe = try XCTUnwrap(selector.subviews.first { $0 is NSVisualEffectView })
            XCTAssertFalse(loupe.isHidden)
            let rep = try XCTUnwrap(loupe.bitmapImageRepForCachingDisplay(in: loupe.bounds))
            loupe.cacheDisplay(in: loupe.bounds, to: rep)
        }
    }
}
