import AppKit
import ScreenCaptureKit
import SwiftUI
import XCTest
@testable import Shoubian

@MainActor
final class CaptureRoundTwoTests: XCTestCase {
    private var evidence: URL? {
        ProcessInfo.processInfo.environment["SHOUBIAN_CAPTURE_ROUND"].map { URL(fileURLWithPath: $0, isDirectory: true) }
    }

    func testStaggeredNarrowColumnsStaySideBySide() async throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 90, y: 120, width: 270, height: 155)
        let boxes = [
            OCRBlock(text: String(repeating: "海边的小路很安静。", count: 10), rect: CGRect(x: 0.04, y: 0.06, width: 0.22, height: 0.10)),
            OCRBlock(text: "右栏从这里开始", rect: CGRect(x: 0.34, y: 0.33, width: 0.62, height: 0.10)),
        ]
        let controller = CaptureController(translationClient: { throw TranslationError.missingKey }), session = DesktopTranslation(image: try SyntheticPaper.blankImage())
        defer { controller.shutdown() }
        session.translation.run(boxes, source: .chinese, target: .chinese)
        let panel = controller.presentTranslation(session, in: frame, orderFront: false)
        let view = try XCTUnwrap(panel.contentView)
        var document: TranslatedDocument?
        for _ in 0..<60 {
            view.layoutSubtreeIfNeeded()
            document = Self.descendants(view).compactMap { $0 as? TranslatedDocument }.first
            if document?.placements.count == 2 { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let placed = try XCTUnwrap(document).placements
        XCTAssertEqual(placed.count, 2)
        guard placed.count == 2 else { return }
        if let evidence {
            try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
            try snapshot(view, at: evidence.appendingPathComponent("staggered-columns.png"))
            let geometry = placed.map { ["x": $0.frame.minX, "y": $0.frame.minY, "width": $0.frame.width, "height": $0.frame.height] }
            try JSONEncoder().encode(geometry).write(to: evidence.appendingPathComponent("columns.json"))
        }
        XCTAssertLessThanOrEqual(placed[0].frame.maxX + 6, placed[1].frame.minX)
        XCTAssertEqual(placed[1].frame.minY, frame.height * boxes[1].rect.minY, accuracy: 1)
    }

    func testArabicOverlayDrawsShortTextAgainstRightEdgeOfColumn() async throws {
        _ = NSApplication.shared
        let controller = CaptureController(translationClient: { throw TranslationError.missingKey }), session = DesktopTranslation(image: try SyntheticPaper.blankImage())
        defer { controller.shutdown() }
        let text = "بحر"
        session.target = .arabic
        session.translation.run([OCRBlock(text: text, rect: CGRect(x: 0.04, y: 0.08, width: 0.88, height: 0.30))], source: .arabic, target: .arabic)
        let panel = controller.presentTranslation(session, in: CGRect(x: 80, y: 100, width: 220, height: 72), orderFront: false)
        let view = try XCTUnwrap(panel.contentView)
        var doc: TranslatedDocument?
        for _ in 0..<60 {
            view.layoutSubtreeIfNeeded()
            doc = Self.descendants(view).compactMap { $0 as? TranslatedDocument }.first
            if doc?.placements.first?.text == text { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertTrue(try XCTUnwrap(doc).rtl)
        view.displayIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        var left = rep.pixelsWide, count = 0
        for y in 0..<rep.pixelsHigh {
            for x in 0..<rep.pixelsWide {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB), color.alphaComponent > 0.6,
                      color.redComponent < 0.35, color.greenComponent < 0.35, color.blueComponent < 0.35 else { continue }
                count += 1; left = min(left, x)
            }
        }
        XCTAssertGreaterThan(count, 20)
        XCTAssertGreaterThan(left, rep.pixelsWide * 2 / 3)
        if let evidence {
            try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
            try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: evidence.appendingPathComponent("rtl.png"))
        }
    }

    func testTextClickKeepsFieldUntilTypingFinishes() throws {
        _ = NSApplication.shared
        let size = CGSize(width: 440, height: 260)
        let paper = SyntheticPaper(frame: CGRect(origin: .zero, size: size))
        let bitmap = try XCTUnwrap(paper.bitmapImageRepForCachingDisplay(in: paper.bounds))
        paper.cacheDisplay(in: paper.bounds, to: bitmap)
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let canvas = MarkCanvas(RegionSnapshot(image: try XCTUnwrap(bitmap.cgImage), frame: paper.bounds), inline: true, defaults: defaults)
        let window = NSWindow(contentRect: paper.bounds, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.contentView = canvas
        defer { window.close() }
        canvas.tool = .text
        let point = CGPoint(x: 180, y: 144)
        func event(_ type: NSEvent.EventType, at point: CGPoint) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: 1,
                windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1))
        }
        let previousCursor = NSCursor.current
        defer { previousCursor.set() }
        canvas.mouseMoved(with: try event(.mouseMoved, at: point))
        XCTAssertEqual(NSCursor.current, .iBeam)
        canvas.mouseDown(with: try event(.leftMouseDown, at: point))
        canvas.mouseUp(with: try event(.leftMouseUp, at: point))
        if let evidence {
            try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
            try snapshot(canvas, at: evidence.appendingPathComponent("text-entry.png"))
        }
        let editor = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextView }.first)
        let start = editor.frame
        let placeholder = NSRange(location: NSNotFound, length: 0)
        editor.setMarkedText("chao", selectedRange: NSRange(location: 4, length: 0), replacementRange: placeholder)
        XCTAssertTrue(editor.hasMarkedText())
        XCTAssertGreaterThan(editor.frame.width, start.width)
        XCTAssertEqual(editor.frame.minX, start.minX)
        XCTAssertEqual(editor.frame.maxY, start.maxY)
        editor.insertText("潮水", replacementRange: editor.markedRange())
        let firstLine = editor.frame
        let sentence = "自然展开，直到选区边缘才换行。"
        editor.insertText(sentence, replacementRange: placeholder)
        XCTAssertEqual(editor.frame.minX, start.minX)
        XCTAssertEqual(editor.frame.maxY, start.maxY)
        XCTAssertGreaterThan(editor.frame.height, firstLine.height)
        XCTAssertLessThanOrEqual(editor.frame.maxX, canvas.bounds.maxX)
        XCTAssertEqual(editor.bounds.minX, 0)
        func redPixels(_ rep: NSBitmapImageRep) -> Set<Int> {
            var result: Set<Int> = []
            for y in 0..<rep.pixelsHigh {
                for x in 0..<rep.pixelsWide {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB),
                          color.redComponent - color.greenComponent > 0.35 else { continue }
                    result.insert(y * rep.pixelsWide + x)
                }
            }
            return result
        }
        let live = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
        canvas.cacheDisplay(in: canvas.bounds, to: live)
        window.makeFirstResponder(canvas)
        XCTAssertEqual(canvas.marks.map(\.text), ["潮水" + sentence])
        let output = NSBitmapImageRep(cgImage: try XCTUnwrap(canvas.flattened()))
        if let evidence {
            try live.representation(using: .png, properties: [:])?.write(to: evidence.appendingPathComponent("typing-live.png"))
            try output.representation(using: .png, properties: [:])?.write(to: evidence.appendingPathComponent("typing-export.png"))
        }
        let liveInk = redPixels(live), exportedInk = redPixels(output)
        XCTAssertGreaterThan(exportedInk.count, 150)
        XCTAssertGreaterThan(Double(liveInk.intersection(exportedInk).count) / Double(max(1, exportedInk.count)), 0.9)
        canvas.undoMark(); XCTAssertTrue(canvas.marks.isEmpty)
        canvas.redoMark(); XCTAssertEqual(canvas.marks.first?.text, "潮水" + sentence)

        let rect = try XCTUnwrap(canvas.marks.first?.rect)
        let middle = CGPoint(x: rect.midX, y: rect.midY), end = CGPoint(x: rect.midX - 36, y: rect.midY + 20)
        canvas.mouseMoved(with: try event(.mouseMoved, at: middle))
        XCTAssertEqual(NSCursor.current, .openHand)
        canvas.mouseDown(with: try event(.leftMouseDown, at: middle))
        canvas.mouseDragged(with: try event(.leftMouseDragged, at: end))
        XCTAssertEqual(NSCursor.current, .closedHand)
        canvas.mouseUp(with: try event(.leftMouseUp, at: end))
        XCTAssertEqual(NSCursor.current, .openHand)
        let moved = try XCTUnwrap(canvas.marks.first?.rect)
        XCTAssertEqual(moved, rect.offsetBy(dx: -36, dy: 20))
        canvas.mouseMoved(with: try event(.mouseMoved, at: moved.origin))
        XCTAssertEqual(NSCursor.current, .crosshair)
    }

    func testTextBackgroundMatchesExportAndCanBeUndoneSeparatelyFromTyping() throws {
        _ = NSApplication.shared
        let frame = CGRect(x: 0, y: 0, width: 240, height: 120)
        let paper = NSImage(size: frame.size, flipped: false) { rect in NSColor.black.setFill(); rect.fill(); return true }
        let snapshot = RegionSnapshot(image: try XCTUnwrap(paper.cgImage(forProposedRect: nil, context: nil, hints: nil)), frame: frame)
        let suite = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let canvas = MarkCanvas(snapshot, inline: true, defaults: defaults)
        let window = NSWindow(contentRect: frame, styleMask: .titled, backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false; window.contentView = canvas
        defer { window.close() }
        canvas.tool = .text
        let palette = RegionStylePalette(canvas: canvas, availableWidth: frame.width) { $0.apply(to: canvas) {} }
        let buttons = palette.subviews.compactMap { $0 as? NSButton }
        XCTAssertTrue(buttons.allSatisfy { palette.bounds.contains($0.frame) })
        XCTAssertEqual(palette.material.dividers.count, 2)
        XCTAssertEqual(buttons.first { $0.title == "白色背景" }?.state, .on)

        canvas.mouseDown(with: try XCTUnwrap(NSEvent.mouseEvent(with: .leftMouseDown, location: CGPoint(x: 30, y: 90),
            modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber, context: nil, eventNumber: 1, clickCount: 1, pressure: 1)))
        let editor = try XCTUnwrap(window.firstResponder as? NSTextView)
        let label = "左　　　右"
        editor.insertText(label, replacementRange: editor.selectedRange())
        // 取两字中间的空白像素，只比较背景。
        let center = CGPoint(x: editor.frame.midX, y: editor.frame.midY)
        func brightness(_ rep: NSBitmapImageRep) throws -> CGFloat {
            let x = Int(center.x / frame.width * CGFloat(rep.pixelsWide))
            let y = Int((1 - center.y / frame.height) * CGFloat(rep.pixelsHigh))
            return try XCTUnwrap(rep.colorAt(x: x, y: y)?.usingColorSpace(.sRGB)).redComponent
        }
        func liveBrightness() throws -> CGFloat {
            let rep = try XCTUnwrap(canvas.bitmapImageRepForCachingDisplay(in: canvas.bounds))
            canvas.cacheDisplay(in: canvas.bounds, to: rep)
            return try brightness(rep)
        }
        let white = try liveBrightness()
        XCTAssertGreaterThan(white, 0.85)
        try XCTUnwrap(buttons.first { $0.title == "无背景" }).performClick(nil)
        XCTAssertTrue(window.firstResponder === editor)
        let clear = try liveBrightness()
        XCTAssertLessThan(clear, 0.01)
        canvas.undoMark()
        XCTAssertTrue(window.firstResponder === editor)
        XCTAssertEqual(try liveBrightness(), white)
        XCTAssertEqual(try brightness(NSBitmapImageRep(cgImage: XCTUnwrap(canvas.flattened()))), white, accuracy: 1 / 255)
        canvas.redoMark()
        XCTAssertEqual(try brightness(NSBitmapImageRep(cgImage: XCTUnwrap(canvas.flattened()))), clear, accuracy: 1 / 255)
        canvas.undoMark()
        XCTAssertEqual(canvas.marks.map(\.text), [label])
        XCTAssertEqual(try brightness(NSBitmapImageRep(cgImage: XCTUnwrap(canvas.flattened()))), white, accuracy: 1 / 255)
        let reopened = MarkCanvas(snapshot, defaults: defaults)
        reopened.tool = .text
        XCTAssertNil(reopened.style.textBackground)
    }

    func testFractionalOverlayRespectsEverySelectedRetinaPixel() throws {
        _ = NSApplication.shared
        let selected = CGRect(x: 150.5, y: 120.5, width: 140, height: 61)
        let controller = CaptureController(translationClient: { throw TranslationError.missingKey }), session = DesktopTranslation(image: try SyntheticPaper.blankImage())
        defer { controller.shutdown() }
        let panel = controller.presentTranslation(session, in: selected, orderFront: false)
        let view = try XCTUnwrap(panel.contentView)
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        let rep = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / panel.frame.width
        guard scale == 2 else { throw XCTSkip("半点边界需 2× 原生窗口") }
        let union = selected.union(panel.frame).integral
        var spilled = 0, missing = 0
        for y in 0..<Int(union.height * scale) {
            for x in 0..<Int(union.width * scale) {
                let point = CGPoint(x: union.minX + (CGFloat(x) + 0.5)/scale, y: union.maxY - (CGFloat(y) + 0.5)/scale)
                let px = Int(floor((point.x-panel.frame.minX)*scale)), py = Int(floor((panel.frame.maxY-point.y)*scale))
                let painted = px >= 0 && py >= 0 && px < rep.pixelsWide && py < rep.pixelsHigh && (rep.colorAt(x: px, y: py)?.alphaComponent ?? 0) > 0.5
                if painted && !selected.contains(point) { spilled += 1 }
                if !painted && selected.contains(point) { missing += 1 }
            }
        }
        if let evidence {
            try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
            let result: [String: Any] = ["spilledPixels": spilled, "missingPixels": missing, "selection": NSStringFromRect(selected), "window": NSStringFromRect(panel.frame), "scale": scale]
            try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: evidence.appendingPathComponent("fractional.json"))
        }
        XCTAssertEqual(spilled, 0); XCTAssertEqual(missing, 0)
    }

    func testLanguageManagerReadsConfiguredEnglishTarget() {
        let key = "capture.translation.target", defaults = UserDefaults.standard
        let old = defaults.volatileDomain(forName: UserDefaults.argumentDomain)
        defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
        defaults.setVolatileDomain(old.merging([key: "en"]) { _, new in new }, forName: UserDefaults.argumentDomain)
        defer {
            defaults.removeVolatileDomain(forName: UserDefaults.argumentDomain)
            defaults.setVolatileDomain(old, forName: UserDefaults.argumentDomain)
        }
        XCTAssertEqual(TextTranslator.configuredTarget, .english)
        XCTAssertEqual(TextTranslator.preferredTarget(for: .japanese), .english)
    }

    func testOpeningLanguageManagerKeepsTranslatedDraftAndReturnsOnlyWhenClosed() async throws {
        guard ProcessInfo.processInfo.environment["SHOUBIAN_CAPTURE_LIVE"] == "1" else {
            throw XCTSkip("需独占桌面测试窗口")
        }
        _ = NSApplication.shared
        let controller = CaptureController(translationClient: { throw TranslationError.missingKey })
        defer { controller.shutdown() }
        var returned = 0
        controller.translateText("潮水", onReturn: { returned += 1 })
        let document = try XCTUnwrap(NSApp.windows.first { $0.title == "文本翻译" && $0.isVisible })
        let root = try XCTUnwrap(document.contentView)
        var input: NSTextView?
        for _ in 0..<60 {
            root.layoutSubtreeIfNeeded()
            input = Self.descendants(root).compactMap { $0 as? NSTextView }.first { $0.isEditable }
            if input != nil { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        let field = try XCTUnwrap(input)
        XCTAssertTrue(document.makeFirstResponder(field))
        let draft = "合成草稿：潮水从海边慢慢退去。"
        field.selectAll(nil)
        field.insertText(draft, replacementRange: field.selectedRange())
        XCTAssertEqual(field.string, draft)
        controller.showLanguages()
        let languages = try XCTUnwrap(NSApp.windows.first { $0.title == "翻译设置" && $0.isVisible })
        if let evidence {
            try FileManager.default.createDirectory(at: evidence, withIntermediateDirectories: true)
            let result: [String: Any] = ["draftWindowStillVisible": document.isVisible, "clipboardReturnCount": returned,
                "languageManagerVisible": languages.isVisible, "typedText": draft]
            try JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys]).write(to: evidence.appendingPathComponent("language-window.json"))
        }
        XCTAssertTrue(document.isVisible)
        XCTAssertEqual(returned, 0)
        if let evidence {
            languages.setContentSize(CGSize(width: 510, height: 246))
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                languages.appearance = NSAppearance(named: appearance)
                try await snapshotWindow(languages, at: evidence.appendingPathComponent("languages-" + suffix + ".png"))
            }
        }
        controller.showLanguages()
        let managers = NSApp.windows.filter { $0.title == "翻译设置" && $0.isVisible }
        XCTAssertEqual(managers.count, 1)
        XCTAssertTrue(managers.first === languages)
        managers.first?.performClose(nil)
        guard document.isVisible else { return }
        controller.closeCaptureTools()
        XCTAssertTrue(document.isVisible)
        let dismiss = Timer(timeInterval: 0.1, repeats: true) { timer in
            MainActor.assumeIsolated {
                guard let modal = NSApp.modalWindow, let root = modal.contentView else { return }
                let button = Self.descendants(root).compactMap { $0 as? NSButton }.first { $0.title == "继续编辑" }
                timer.invalidate()
                if let button { button.performClick(nil) }
                else { XCTFail("找不到继续编辑"); NSApp.abortModal() }
            }
        }
        RunLoop.main.add(dismiss, forMode: .modalPanel)
        defer { dismiss.invalidate() }
        XCTAssertFalse(controller.requestCloseTranslationTools())
        XCTAssertTrue(document.isVisible)
        XCTAssertEqual(field.string, draft)
        document.performClose(nil)
        XCTAssertEqual(returned, 1)
    }

    func testSelectorToAnnotationPinAndTranslation() async throws {
        guard ProcessInfo.processInfo.environment["SHOUBIAN_CAPTURE_LIVE"] == "1" else {
            throw XCTSkip("需独占桌面测试窗口")
        }
        _ = NSApplication.shared
        let priorPolicy = NSApp.activationPolicy()
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        defer { NSApp.setActivationPolicy(priorPolicy) }
        let screen = try XCTUnwrap(NSScreen.screens.last)
        let area = screen.visibleFrame
        let display = CGRect(x: floor(area.midX - 220), y: floor(area.midY - 130), width: 440, height: 260)
        let paper = SyntheticPaper(frame: CGRect(origin: .zero, size: display.size))
        let bitmap = try XCTUnwrap(paper.bitmapImageRepForCachingDisplay(in: paper.bounds))
        paper.cacheDisplay(in: paper.bounds, to: bitmap)
        let source = try XCTUnwrap(bitmap.cgImage)
        let controller = CaptureController(translationClient: { throw TranslationError.missingKey })
        defer { controller.shutdown() }
        var steps: [String] = []
        func record(_ action: String) throws {
            steps.append(action)
            if let evidence { try JSONEncoder().encode(steps).write(to: evidence.appendingPathComponent("annotation-steps.json"), options: .atomic) }
        }
        func openSelector() throws -> (CapturePanel, RegionSelector) {
            let panel = controller.showSelector(on: screen, frame: display, image: source, direct: false)
            return (panel, try XCTUnwrap(panel.contentView as? RegionSelector))
        }
        func drag(_ view: NSView, from start: CGPoint, to end: CGPoint) throws {
            let window = try XCTUnwrap(view.window)
            let root = try XCTUnwrap(window.contentView)
            root.layoutSubtreeIfNeeded()
            let hit = root.hitTest(root.convert(start, from: view))
            XCTAssertTrue(hit === view || hit?.isDescendant(of: view) == true,
                "拖动起点 \(start) 命中 \(String(describing: hit))，预期 \(type(of: view))。画布内的按钮不应截获这次拖动。")
            for (type, point) in [(NSEvent.EventType.leftMouseDown, start), (.leftMouseDragged, end), (.leftMouseUp, end)] {
                let e = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil), modifierFlags: [],
                    timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                    eventNumber: 1, clickCount: 1, pressure: 1))
                switch type {
                case .leftMouseDown: view.mouseDown(with: e)
                case .leftMouseDragged: view.mouseDragged(with: e)
                default: view.mouseUp(with: e)
                }
            }
        }
        func button(_ title: String, in view: NSView) throws -> NSButton {
            try XCTUnwrap(Self.descendants(view).compactMap { $0 as? NSButton }.first { $0.title == title }, title)
        }
        let (_, second) = try openSelector()
        try drag(second, from: CGPoint(x: 30, y: 45), to: CGPoint(x: 390, y: 233))
        try button("贴图", in: second).performClick(nil)
        let pin = try XCTUnwrap(NSApp.windows.first { $0.title == "贴图 1" && $0.isVisible })
        let picture = try XCTUnwrap((pin.contentView as? PinSurface)?.picture)
        let menu = try XCTUnwrap(picture.menu)
        let opacity = try XCTUnwrap(menu.item(withTitle: "更多操作")?.submenu?.item(withTitle: "不透明度")?.submenu)
        opacity.performActionForItem(at: opacity.indexOfItem(withTitle: "25%"))
        XCTAssertEqual(picture.alphaValue, 0.25); XCTAssertEqual(pin.screen?.frame, screen.frame)
        menu.performActionForItem(at: menu.indexOfItem(withTitle: "关闭贴图")); XCTAssertFalse(pin.isVisible)
        try record("选区按钮建立副屏贴图，25% 后关闭")
        let (_, third) = try openSelector()
        try drag(third, from: CGPoint(x: 30, y: 45), to: CGPoint(x: 390, y: 233))
        try button("翻译", in: third).performClick(nil)
        let overlay = try XCTUnwrap(NSApp.windows.compactMap { $0 as? CapturePanel }.first { $0.isVisible && $0.onContentClick != nil })
        XCTAssertEqual(overlay.frame, CGRect(x: display.minX+30, y: display.minY+45, width: 360, height: 188))
        overlay.cancelOperation(nil); XCTAssertFalse(overlay.isVisible)
        let (again, _) = try openSelector(); again.cancelOperation(nil); XCTAssertFalse(again.isVisible)
        try record("截图选区进入原位翻译，取消后重开")
        let (first, selector) = try openSelector()
        try drag(selector, from: CGPoint(x: 18, y: 20), to: CGPoint(x: 19, y: 21))
        XCTAssertFalse(Self.descendants(selector).contains { $0 is NSButton })
        try drag(selector, from: CGPoint(x: 390, y: 233), to: CGPoint(x: 30, y: 45))
        try button("重选", in: selector).performClick(nil)
        XCTAssertFalse(Self.descendants(selector).contains { $0 is NSButton })
        try drag(selector, from: CGPoint(x: 390, y: 233), to: CGPoint(x: 30, y: 45))
        try button("标注", in: selector).performClick(nil)
        XCTAssertTrue(first.isVisible)
        let editor = first, root = selector
        let canvas = try XCTUnwrap(selector.canvas)
        XCTAssertTrue(canvas.window === first)
        XCTAssertEqual(canvas.frame, CGRect(x: 30, y: 45, width: 360, height: 188))
        try drag(canvas, from: CGPoint(x: canvas.bounds.midX-40, y: canvas.bounds.midY-35), to: CGPoint(x: canvas.bounds.midX+50, y: canvas.bounds.midY+30))
        XCTAssertTrue(canvas.canUndo)
        try record("原选区内拖动矩形")
        var undo = try button("撤销", in: root), redo = try button("重做", in: root)
        XCTAssertEqual(undo.accessibilityLabel(), "撤销")
        XCTAssertEqual(redo.accessibilityLabel(), "重做")
        XCTAssertEqual(canvas.accessibilityLabel(), "标注画布")
        undo.performClick(nil); XCTAssertTrue(canvas.marks.isEmpty)
        redo.performClick(nil); XCTAssertEqual(canvas.marks.count, 1)
        let privateBoard = NSPasteboard.withUniqueName(); defer { privateBoard.releaseGlobally() }
        XCTAssertTrue(CaptureController.copy(try XCTUnwrap(canvas.flattened()), to: privateBoard))
        let copy = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(privateBoard.data(forType: .png))))
        XCTAssertEqual(copy.pixelsWide, Int(360 * CGFloat(source.width) / 440))
        try record("撤销和重做，读回 PNG 像素尺寸")
        func select(_ tool: AnnotationTool) throws {
            try button(tool.rawValue, in: root).performClick(nil)
            XCTAssertEqual(canvas.tool, tool)
            XCTAssertTrue(selector.canvas === canvas)
            undo = try button("撤销", in: root)
            redo = try button("重做", in: root)
        }
        try select(.select)
        let middle = CGPoint(x: canvas.bounds.midX, y: canvas.bounds.midY)
        let original = try XCTUnwrap(canvas.marks.first)
        try drag(canvas, from: middle, to: CGPoint(x: middle.x + 14, y: middle.y + 8))
        let moved = try XCTUnwrap(canvas.marks.first)
        XCTAssertEqual(moved.id, original.id)
        XCTAssertGreaterThan(moved.a.x, original.a.x)
        XCTAssertGreaterThan(moved.a.y, original.a.y)
        XCTAssertEqual(moved.rect.width, original.rect.width, accuracy: 0.01)
        let handle = CGPoint(x: middle.x + 64, y: middle.y + 38)
        try drag(canvas, from: handle, to: CGPoint(x: handle.x + 16, y: handle.y - 10))
        let resized = try XCTUnwrap(canvas.marks.first)
        XCTAssertEqual(resized.a, moved.a)
        XCTAssertGreaterThan(resized.b.x, moved.b.x)
        XCTAssertLessThan(resized.b.y, moved.b.y)
        undo.performClick(nil); XCTAssertEqual(canvas.marks, [moved])
        redo.performClick(nil); XCTAssertEqual(canvas.marks, [resized])
        try record("选择矩形后拖动整体，再拖右上手柄，撤销/重做均保留另一端位置")
        try select(.redact)
        try drag(canvas, from: CGPoint(x: 252, y: 155), to: CGPoint(x: 10, y: 135))
        if let evidence {
            try await snapshotWindow(editor, at: evidence.appendingPathComponent("inline-mosaic.png"))
        }
        try select(.text)
        try drag(canvas, from: CGPoint(x: canvas.bounds.midX-20, y: canvas.bounds.midY), to: CGPoint(x: canvas.bounds.midX-20, y: canvas.bounds.midY))
        let fieldEditor = try XCTUnwrap(canvas.subviews.compactMap { $0 as? NSTextView }.first)
        fieldEditor.insertText("海边的合成标注", replacementRange: fieldEditor.selectedRange())
        editor.makeFirstResponder(canvas); canvas.finishText()
        XCTAssertEqual(canvas.marks.map(\.tool), [.box, .redact, .text])
        try select(.oval)
        try select(.select)
        let textBox = try XCTUnwrap(canvas.marks.last?.rect)
        let textCenter = CGPoint(x: textBox.midX, y: textBox.midY)
        try drag(canvas, from: textCenter, to: textCenter)
        let background = try XCTUnwrap(AnnotationStyle.textBackgrounds.first { $0.1 == canvas.marks.last?.backgroundColor })
        XCTAssertEqual(try button(background.1 == nil ? background.0 : background.0 + "背景", in: root).state, .on)
        try select(.text)
        for (name, appearance) in [("light", NSAppearance.Name.aqua), ("dark", NSAppearance.Name.darkAqua)] {
            editor.appearance = NSAppearance(named: appearance)
            root.layoutSubtreeIfNeeded()
            let save = try button("存为 PNG…", in: root)
            XCTAssertFalse(save.isHiddenOrHasHiddenAncestor)
            XCTAssertTrue(root.bounds.contains(save.convert(save.bounds, to: root)))
            if let evidence { try await snapshotWindow(editor, at: evidence.appendingPathComponent("annotation-min-" + name + ".png")) }
        }
        try button("存为 PNG…", in: root).performClick(nil)
        for _ in 0..<80 where editor.attachedSheet == nil { try await Task.sleep(for: .milliseconds(25)) }
        let panel = try XCTUnwrap(editor.attachedSheet as? NSSavePanel)
        panel.cancel(nil)
        for _ in 0..<80 where selector.saving { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertTrue(editor.isVisible)
        XCTAssertEqual(canvas.marks.count, 3)
        let output = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".png")
        defer { try? FileManager.default.removeItem(at: output) }
        let annotated = try XCTUnwrap(canvas.flattened())
        try await CapturePNG.write(annotated, to: output)
        let saved = try XCTUnwrap(NSBitmapImageRep(data: Data(contentsOf: output)))
        XCTAssertEqual(saved.pixelsWide, copy.pixelsWide)
        try button("贴图", in: root).performClick(nil)
        XCTAssertFalse(first.isVisible)
        let pinned = try XCTUnwrap(controller.pins.pins.last)
        XCTAssertEqual(pinned.window.frame.origin, CGPoint(x: display.minX + 30, y: display.minY + 45))
        try record("原位取消保存后保留标注，可导出 PNG 并贴图")

    }

    func testNamedClipboardVariantsAndBlankOCR() async throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 200, height: 80, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(gray: 1, alpha: 1)); context.fill(CGRect(x: 0, y: 0, width: 200, height: 80))
        let desktop = DesktopTranslation(image: try XCTUnwrap(context.makeImage()))
        desktop.retry()
        for _ in 0..<200 where desktop.translation.phase == .recognizing { try await Task.sleep(for: .milliseconds(25)) }
        XCTAssertEqual(desktop.translation.phase, .failed("没有识别到文字"))
        desktop.cancel()
        guard ProcessInfo.processInfo.environment["SHOUBIAN_CAPTURE_LIVE"] == "1" else { return }
        let controller = CaptureController(translationClient: { throw TranslationError.missingKey }), board = NSPasteboard.withUniqueName()
        defer { controller.shutdown(); board.releaseGlobally() }
        let changeCount = NSPasteboard.general.changeCount
        func open() throws -> (NSWindow, TextTranslator) {
            controller.translateClipboard(board)
            let win = try XCTUnwrap(NSApp.windows.first { $0.title == "文本翻译" && $0.isVisible })
            let host = try XCTUnwrap(win.contentView as? NSHostingView<TextTranslationView>)
            return (win, host.rootView.editor)
        }
        let (emptyWin, empty) = try open()
        XCTAssertFalse(empty.valid); XCTAssertEqual(empty.notice, "输入或粘贴要翻译的文字。")
        if let evidence {
            emptyWin.appearance = NSAppearance(named: .aqua)
            emptyWin.setContentSize(CGSize(width: 440, height: 320))
            try await snapshotWindow(emptyWin, at: evidence.appendingPathComponent("text-empty-light.png"))
        }
        emptyWin.close()
        board.clearContents(); board.setData(Data([1,2,3]), forType: .png)
        let (imageWin, image) = try open()
        XCTAssertTrue(image.input.isEmpty); XCTAssertTrue(image.notice.contains("没有纯文本")); imageWin.close()
        board.clearContents(); board.setString("合成的过滤用文本", forType: .string)
        board.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        let (maskedWin, masked) = try open()
        XCTAssertTrue(masked.input.isEmpty); XCTAssertTrue(masked.notice.contains("受保护")); maskedWin.close()
        let long = String(repeating: "合成原文。", count: 2100)
        board.clearContents(); board.setString(long, forType: .string)
        let (longWin, longEditor) = try open()
        XCTAssertEqual(longEditor.input, long); XCTAssertFalse(longEditor.valid)
        if let evidence {
            longWin.setContentSize(CGSize(width: 440, height: 320))
            for (suffix, appearance) in [("light", NSAppearance.Name.aqua), ("dark", .darkAqua)] {
                longWin.appearance = NSAppearance(named: appearance)
                try await snapshotWindow(longWin, at: evidence.appendingPathComponent("text-long-" + suffix + ".png"))
            }
        }
        longEditor.input = "海边"; longEditor.source = .chinese; longEditor.target = .chinese; longEditor.run()
        XCTAssertEqual(longEditor.model.output.first?.text, "海边")
        longWin.close(); XCTAssertEqual(NSPasteboard.general.changeCount, changeCount)
    }

    private static func descendants(_ view: NSView) -> [NSView] {
        view.subviews.flatMap { [$0] + Self.descendants($0) }
    }

    private func snapshotWindow(_ window: NSWindow, at url: URL) async throws {
        window.displayIfNeeded()
        try await Task.sleep(for: .milliseconds(150))
        let metadata = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
        let owned = try XCTUnwrap(metadata.windows.first { $0.windowID == CGWindowID(window.windowNumber) && $0.owningApplication?.processID == ProcessInfo.processInfo.processIdentifier })
        let filter = SCContentFilter(desktopIndependentWindow: owned)
        let config = SCStreamConfiguration()
        config.showsCursor = false; config.ignoreShadowsSingleWindow = true; config.includeChildWindows = false
        config.width = Int(window.frame.width * window.backingScaleFactor)
        config.height = Int(window.frame.height * window.backingScaleFactor)
        let image = try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: config)
        try XCTUnwrap(NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])).write(to: url)
    }

    private func snapshot(_ view: NSView, at url: URL) throws {
        view.layoutSubtreeIfNeeded(); view.displayIfNeeded()
        let image = try XCTUnwrap(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: image)
        try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
    }
}
