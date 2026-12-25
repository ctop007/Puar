import AppKit
import XCTest
@testable import Shoubian

@MainActor
final class RegionToolbarTests: XCTestCase {
    func testPixelNudgeAndEscapeProtectAnnotations() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 620, height: 340)
        let selector = RegionSelector(frame: frame, backdrop: nil, scale: 2, direct: false)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = selector
        defer { window.close() }
        let context = try XCTUnwrap(CGContext(data: nil, width: 600, height: 300, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        selector.snapshotForSelection = { RegionSnapshot(image: image, frame: $0) }
        func drag(_ view: NSView, from: CGPoint, to: CGPoint) throws {
            for (type, point) in [(NSEvent.EventType.leftMouseDown, from), (.leftMouseDragged, to), (.leftMouseUp, to)] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                    modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1))
                switch type {
                case .leftMouseDown: view.mouseDown(with: event)
                case .leftMouseDragged: view.mouseDragged(with: event)
                default: view.mouseUp(with: event)
                }
            }
        }
        func key(_ code: UInt16, shift: Bool = false, repeated: Bool = false) throws -> NSEvent {
            try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: shift ? [.shift] : [],
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: "", charactersIgnoringModifiers: "",
                isARepeat: repeated, keyCode: code))
        }
        try drag(selector, from: .zero, to: CGPoint(x: 300, y: 150))
        selector.keyDown(with: try key(123))
        XCTAssertEqual(selector.selection.minX, 0)
        selector.keyDown(with: try key(124))
        selector.keyDown(with: try key(126, shift: true))
        XCTAssertEqual(selector.selection.origin, CGPoint(x: 0.5, y: 5))

        let bar = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionToolbar }.first)
        let buttons = bar.subviews.compactMap { $0 as? RegionToolButton }
        try XCTUnwrap(buttons.first { $0.item == .annotate }).performClick(nil)
        let canvas = try XCTUnwrap(selector.canvas)
        try drag(canvas, from: CGPoint(x: 14, y: 14), to: CGPoint(x: 66, y: 66))
        let original = try XCTUnwrap(canvas.marks.first)
        canvas.keyDown(with: try key(124))
        canvas.keyDown(with: try key(124, repeated: true))
        XCTAssertEqual(canvas.marks.first?.a.x, original.a.x + 1)
        canvas.undoMark()
        XCTAssertEqual(canvas.marks.first, original)
        XCTAssertEqual(selector.selection.origin, CGPoint(x: 0.5, y: 5))
        try XCTUnwrap(buttons.first { $0.item == .text }).performClick(nil)
        let point = CGPoint(x: 140, y: 89)
        try drag(canvas, from: point, to: point)
        let editor = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextView }.first)
        editor.insertText("保留文字", replacementRange: editor.selectedRange())
        var cancelled = false, recorded = false
        selector.onCancel = { cancelled = true }
        selector.onSelect = { _, action in recorded = action == .record }
        for action in [RegionAction.cancel, .redraw, .scrollCapture, .record] {
            try XCTUnwrap(buttons.first { $0.item == action }).performClick(nil)
            XCTAssertFalse(cancelled)
            XCTAssertFalse(recorded)
            XCTAssertEqual(selector.canvas?.marks.last?.text, "保留文字")
        }
        try XCTUnwrap(buttons.first { $0.item == .record }).performClick(nil)
        XCTAssertTrue(recorded)
        try XCTUnwrap(buttons.first { $0.item == .cancel }).performClick(nil)
        XCTAssertFalse(cancelled)
        try XCTUnwrap(buttons.first { $0.item == .cancel }).performClick(nil)
        XCTAssertTrue(cancelled)
        let blank = CGPoint(x: 255, y: 126)
        try drag(canvas, from: blank, to: blank)
        XCTAssertTrue(canvas.isEditingText)
        selector.escape()
        XCTAssertFalse(canvas.isEditingText)
        XCTAssertEqual(canvas.marks.last?.text, "保留文字")
        selector.escape()
        XCTAssertEqual(selector.canvas?.marks.first, original)
        XCTAssertEqual(selector.canvas?.marks.last?.text, "保留文字")
        selector.escape()
        XCTAssertNil(selector.canvas)
        XCTAssertTrue(selector.selection.isEmpty)
    }

    func testRedactionBlocksShortcutsAndBeginningANewStrokeInvalidatesTextExtraction() async throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 660, height: 380)
        let selector = RegionSelector(frame: frame, backdrop: nil, scale: 1, direct: false)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = selector
        defer { window.close() }
        let context = try XCTUnwrap(CGContext(data: nil, width: 320, height: 160, bitsPerComponent: 8,
            bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        selector.snapshotForSelection = { RegionSnapshot(image: image, frame: $0) }
        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        selector.mouseDown(with: try event(.leftMouseDown, at: .zero))
        selector.mouseDragged(with: try event(.leftMouseDragged, at: CGPoint(x: 320, y: 160)))
        selector.mouseUp(with: try event(.leftMouseUp, at: CGPoint(x: 320, y: 160)))
        let bar = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionToolbar }.first)
        func button(_ action: RegionAction) throws -> RegionToolButton {
            try XCTUnwrap(bar.subviews.compactMap { $0 as? RegionToolButton }.first { $0.item == action })
        }
        try button(.redact).performClick(nil)
        let canvas = try XCTUnwrap(selector.canvas)
        let palette = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionStylePalette }.first)
        let auto = try XCTUnwrap(palette.subviews.compactMap { $0 as? NSButton }.first { $0.title == "一键打码" })
        let lines = [OCRBlock(text: "user@example.test", rect: CGRect(x: 0.12, y: 0.22, width: 0.45, height: 0.2))]
        canvas.recognizeLines = { _ in lines }
        selector.onSelect = { _, _ in XCTFail("识别完成之前不能输出或离开选区") }
        auto.performClick(nil)
        XCTAssertTrue(canvas.isRedacting)
        XCTAssertNil(selector.finalImage())
        for action in [RegionAction.copy, .pin, .share, .save, .translate, .record, .scrollCapture, .extract] {
            XCTAssertFalse(try button(action).isEnabled)
        }
        for (code, key) in [(8, "c"), (1, "s"), (36, "\r")] {
            let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: code == 36 ? [] : .command,
                timestamp: 0, windowNumber: window.windowNumber, context: nil, characters: key, charactersIgnoringModifiers: key,
                isARepeat: false, keyCode: UInt16(code)))
            if code == 36 { selector.keyDown(with: event) }
            else { XCTAssertTrue(selector.performKeyEquivalent(with: event)) }
        }
        let deadline = ContinuousClock.now + .seconds(2)
        while canvas.isRedacting, .now < deadline { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertEqual(canvas.marks.map(\.tool), [.redact])
        XCTAssertTrue(try button(.copy).isEnabled)
        XCTAssertNotNil(selector.finalImage())
        selector.onExtractedText = { _, _ in XCTFail("旧的取字结果不能打断新的标注") }
        try button(.text).performClick(nil)
        try button(.extract).performClick(nil)
        canvas.mouseDown(with: try event(.leftMouseDown, at: CGPoint(x: 158, y: 44)))
        XCTAssertTrue(canvas.isEditingText)
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertTrue(canvas.isEditingText)
    }

    func testToolbarActionsAndEightResizeHandles() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 620, height: 340)
        let selector = RegionSelector(frame: frame, backdrop: nil, scale: 2, direct: false)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = selector
        defer { window.close() }
        var crop: CGRect?
        var action: RegionAction?
        selector.onSelect = { crop = $0; action = $1 }

        func drag(_ start: CGPoint, _ end: CGPoint) throws {
            for (type, point) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
                switch type {
                case .leftMouseDown: selector.mouseDown(with: event)
                case .leftMouseDragged: selector.mouseDragged(with: event)
                default: selector.mouseUp(with: event)
                }
            }
        }
        func buttons() throws -> [NSButton] {
            let bar = try XCTUnwrap(selector.subviews.first { $0.accessibilityRole() == .toolbar })
            XCTAssertTrue(selector.bounds.contains(bar.frame))
            let items = bar.subviews.compactMap { $0 as? NSButton }
            for button in items {
                XCTAssertTrue(bar.bounds.contains(button.frame))
                XCTAssertEqual(button.imagePosition, .imageOnly)
                XCTAssertNotNil(button.image, button.title)
                XCTAssertNotNil(button.accessibilityLabel(), button.title)
            }
            return items
        }

        let origin = CGPoint(x: 165, y: 82), opposite = CGPoint(x: 510, y: 262)
        try drag(origin, opposite)
        let original = CaptureGeometry.box(origin, opposite)
        let sizeLabel = try XCTUnwrap(selector.subviews.flatMap(\.subviews).compactMap { $0 as? NSTextField }
            .first { $0.stringValue == "690 × 360" })
        let badge = try XCTUnwrap(sizeLabel.superview)
        XCTAssertGreaterThan(badge.frame.minY, original.maxY)
        XCTAssertNil(badge.hitTest(badge.frame.origin))
        let bitmap = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 690, pixelsHigh: 360,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        let source = try XCTUnwrap(bitmap.cgImage)
        selector.snapshotForSelection = { RegionSnapshot(image: source, frame: $0) }
        for tool in [RegionAction.annotate, .oval, .stamp, .arrow, .pen, .highlighter, .text, .redact, .counter, .select] {
            try XCTUnwrap(buttons().first { $0.title == tool.rawValue }).performClick(nil)
            XCTAssertEqual(selector.canvas?.tool, tool.tool)
            XCTAssertEqual(selector.canvas?.frame, original)
            XCTAssertNil(action)
            if tool == .highlighter {
                let button = try XCTUnwrap(buttons().first { $0.title == "高亮" })
                XCTAssertEqual(button.accessibilityLabel(), "高亮荧光笔")
                XCTAssertEqual(button.state, .on)
                XCTAssertEqual(tool.symbol, "highlighter")
                let palette = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionStylePalette }.first)
                XCTAssertEqual(palette.subviews.compactMap { ($0 as? NSButton)?.title },
                               ["小", "中", "大"] + AnnotationStyle.colors.map { $0.0 })
            }
        }
        for output in [RegionAction.translate, .scrollCapture, .record, .pin, .copy] {
            try XCTUnwrap(buttons().first { $0.title == output.rawValue }).performClick(nil)
            XCTAssertEqual(crop, original)
            XCTAssertEqual(action, output)
        }
        for y in -1...1 {
            for x in -1...1 where x != 0 || y != 0 {
                selector.escape()
                try drag(origin, opposite)
                let grip = CGPoint(x: original.midX + CGFloat(x) * original.width / 2,
                                   y: original.midY + CGFloat(y) * original.height / 2)
                let dx = CGFloat(x) * 15, dy = CGFloat(y) * 12
                // 斜拖边线时，对边位置和垂直方向的尺寸保持不变。
                try drag(grip, CGPoint(x: grip.x + (x == 0 ? 8 : dx), y: grip.y + (y == 0 ? 9 : dy)))
                try XCTUnwrap(buttons().first { $0.title == "复制" }).performClick(nil)
                XCTAssertEqual(crop, CGRect(x: original.minX + min(0, dx), y: original.minY + min(0, dy),
                                            width: original.width + abs(dx), height: original.height + abs(dy)))
            }
        }
        selector.escape()
        selector.translationEnabled = { false }
        try drag(.zero, CGPoint(x: 25, y: 18))
        XCTAssertFalse(try buttons().contains { $0.title == "翻译" })
        selector.escape()
        // 仅主工具栏放得下在选区上方时，展开样式栏不能让主工具栏位移。
        try drag(.zero, CGPoint(x: frame.maxX, y: frame.maxY - 68))
        let bar = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionToolbar }.first)
        let firstPosition = bar.frame
        try XCTUnwrap(buttons().first { $0.title == "椭圆" }).performClick(nil)
        let palette = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionStylePalette }.first)
        XCTAssertEqual(bar.frame, firstPosition)
        XCTAssertTrue(selector.bounds.contains(palette.frame))
        XCTAssertFalse(palette.frame.intersects(bar.frame))
        selector.escape()
        try drag(.zero, CGPoint(x: frame.maxX, y: frame.maxY))
        XCTAssertEqual(sizeLabel.stringValue, "1240 × 680")
        XCTAssertTrue(selector.bounds.contains(badge.frame))
        let fullScreenBar = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionToolbar }.first)
        XCTAssertFalse(badge.frame.intersects(fullScreenBar.frame))
        XCTAssertEqual(Set(try buttons().map(\.title)), Set([RegionAction.annotate, .oval, .stamp, .counter, .arrow, .pen, .highlighter, .text, .redact, .select, .extract,
            .scrollCapture, .record, .pin, .redraw, .undo, .redo, .save, .share, .cancel, .copy].map(\.rawValue)))
        selector.escape()
        selector.recordingEnabled = { false }
        try drag(origin, opposite)
        XCTAssertFalse(try buttons().contains { $0.title == "录屏" })
    }

    func testToolbarIsCompactAndShowsHoverFeatureTooltip() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 1200, height: 600)
        let selector = RegionSelector(frame: frame, backdrop: nil, scale: 2, direct: false)
        let window = NSWindow(contentRect: frame, styleMask: .borderless, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        window.contentView = selector
        defer { window.close() }

        let start = CGPoint(x: 200, y: 180), end = CGPoint(x: 920, y: 520)
        for (type, point) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] {
            let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
            switch type {
            case .leftMouseDown: selector.mouseDown(with: event)
            case .leftMouseDragged: selector.mouseDragged(with: event)
            default: selector.mouseUp(with: event)
            }
        }

        let bar = try XCTUnwrap(selector.subviews.compactMap { $0 as? RegionToolbar }.first)
        // 验证紧凑工具栏的宽高已显著收敛，不再显得臃肿。
        XCTAssertLessThanOrEqual(bar.frame.height, 36)
        XCTAssertLessThanOrEqual(bar.frame.width, 720)

        let translateButton = try XCTUnwrap(bar.subviews.compactMap { $0 as? RegionToolButton }.first { $0.item == .translate })
        let enterEvent = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseEntered, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, trackingNumber: 0, userData: nil))
        translateButton.mouseEntered(with: enterEvent)

        let tip = try XCTUnwrap(selector.subviews.compactMap { $0 as? CaptureHoverTip }.first)
        XCTAssertFalse(tip.isHidden)
        XCTAssertEqual(tip.label.stringValue, "截屏翻译")
        XCTAssertTrue(selector.bounds.contains(tip.frame))
        XCTAssertFalse(tip.frame.intersects(bar.frame))

        let exitEvent = try XCTUnwrap(NSEvent.enterExitEvent(with: .mouseExited, location: .zero, modifierFlags: [],
            timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 2, trackingNumber: 0, userData: nil))
        translateButton.mouseExited(with: exitEvent)
        XCTAssertTrue(tip.isHidden)
    }
}
